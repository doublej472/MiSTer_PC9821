#!/usr/bin/env python3
"""check_mpu_contracts.py -- prove the MPU-PC98II's interface ranges and queue invariants on both sides.

pc9821_mpu declares what it accepts (SYS_CLOCK_MIN_HZ, PORT_DATA/PORT_CMD, TIMEBASE_MIN/MAX, the queue
depths; a translate_off assertion holds every bench to them). yosys proofs over the REAL source text
(spans pasted into harnesses, the producer's expression read from the RTL):

 1. response queue (induction): rq_push is guarded by !rq_full, rq_pop by !rq_empty, so rq_cnt <= RQ_DEPTH
    and rq_wr - rq_rd == rq_cnt (mod RQ_DEPTH) for every free producer term.
 2. transmit queue (induction): the four tx_push terms are each guarded by tx_room, so tx_cnt <= TX_DEPTH,
    tx_wr - tx_rd == tx_cnt (mod TX_DEPTH), and burst_end <= tx_cnt (host_cnt never wraps).
 3. framer positions (induction): msg_pos <= 2 and, while sending, snd_pos < snd_len <= 3, so
    msg_buf[msg_pos] and snd_buf[snd_pos] stay inside their three bytes; every other assignment of
    msg_pos is the constant 0 (text check).
 4. internal clock (induction): with timebase in TIMEBASE_MIN..MAX (the only writers are the reset value
    and 0xC2-0xC8, text check), tick_l <= 16256, tick_acc < TICK_K and tick_acc + tick_l fits TICK_W bits,
    at SYS_CLOCK_HZ = SYS_CLOCK_MIN_HZ and the shipped clocks.
 5. producer decode: pc9821_device_select's mpu_cs implies addr is PORT_DATA or PORT_CMD; the iobus drives
    device_io_wr and device_io_rd exclusively.
 6. uart_tx_V2's divider TX_CLK_MAX >= 1 at SYS_CLOCK_MIN_HZ.
 7. pc9821_mt32pi_link: info stays 1..12 for every pi_mode/pi_rom/pi_sf, the LCD hold counter stays
    <= LCD_HOLD, and pi_stb is a one-cycle strobe.

--selftest plants a violation per proof; each must make that proof FAIL.

  python3 tools/formal/check_mpu_contracts.py [--selftest]   (exit 0 = proven, 1 = a proof failed)
"""
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MPU = "src/pc9821/core/pc9821_mpu.sv"
SEL = "src/pc9821/core/pc9821_device_select.sv"
IOB = "src/pc9821/core/pc9821_iobus.sv"
UART = "src/common/uart_tx_V2.v"
LINK = "src/pc9821/audio/pc9821_mt32pi_link.sv"
CLOCKS = (62_500, 2_000_000, 50_000_000, 90_000_000)


class Drift(Exception):
    pass


def line(text, pat):
    """The one source line matching regex pat (stripped)."""
    hits = [ln.strip() for ln in text.splitlines() if re.search(pat, ln)]
    if len(hits) != 1:
        raise Drift("expected one line for /%s/, found %d" % (pat, len(hits)))
    return hits[0]


def span(text, start, end):
    """Lines from the first containing `start` through the next containing `end` (inclusive)."""
    lines = text.splitlines()
    a = next((i for i, ln in enumerate(lines) if start in ln), None)
    if a is None:
        raise Drift("span start not found: " + start)
    b = next((i for i in range(a, len(lines)) if end in lines[i]), None)
    if b is None:
        raise Drift("span end not found: " + end)
    return "\n".join(lines[a:b + 1])


def nomem(block):
    return "\n".join(ln for ln in block.splitlines() if "rq[" not in ln and "txq[" not in ln and "tx_byte <=" not in ln)


def yosys(text, prove, tag):
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        open(os.path.join(tmp, "h.sv"), "w").write(text)
        r = subprocess.run(["yosys", "-p", "read_verilog -sv h.sv; hierarchy -top h; proc; flatten; opt; memory_map; opt; " + prove],
                           cwd=tmp, capture_output=True, text=True)
    ok = "SUCCESS!" in r.stdout and r.returncode == 0
    return ok, "" if ok else (tag + "\n" + r.stdout[-1200:] + r.stderr[-600:])


IND = "sat -tempinduct -prove ok 1 -set-init-zero -seq 1 -maxsteps 6 -verify"
COMB = "sat -prove ok 1 -verify"


def hex_port(mpu, name):
    m = re.search(r"%s\s*=\s*16'h([0-9A-Fa-f]+)" % name, mpu)
    if not m:
        raise Drift("localparam " + name)
    return m.group(1).upper()


def h_rq(mpu):
    g = re.search(r"wire\s+rq_push\s*=\s*\((.*)\)\s*&&\s*!rq_full;", mpu)
    pop = re.search(r"wire\s+rq_pop\s*=\s*dat_rd\s*&&\s*!rq_empty;", mpu)
    if not g or not pop:
        raise Drift("rq_push/rq_pop no longer guarded as `(..) && !rq_full` / `dat_rd && !rq_empty`")
    if not re.search(r"localparam integer RQ_DEPTH\s*=\s*128;", mpu):
        raise Drift("RQ_DEPTH is no longer 128 (NP2kai MPU98_RECVBUFS)")
    case = nomem(span(mpu, "case ({rq_push, rq_pop})", "endcase"))
    return f"""
module h(input clk, input push_req, input dat_rd, output ok);
{line(mpu, r"localparam integer RQ_DEPTH")}
{line(mpu, r"localparam integer RQ_AW")}
{line(mpu, r"reg\s+\[RQ_AW-1:0\] rq_wr;")}
{line(mpu, r"reg\s+\[RQ_AW-1:0\] rq_rd;")}
{line(mpu, r"reg\s+\[RQ_AW:0\]\s+rq_cnt;")}
{line(mpu, r"wire rq_empty")}
{line(mpu, r"wire rq_full")}
wire rq_push = push_req && !rq_full;
wire rq_pop = dat_rd && !rq_empty;
always @(posedge clk) begin
{case}
end
assign ok = (rq_cnt <= RQ_DEPTH) && (rq_wr - rq_rd == rq_cnt[RQ_AW-1:0]);
endmodule
"""


def h_tx(mpu):
    for t in ("burst_on && tx_room", "!burst_on && snd_on && tx_room", "!burst_on && !snd_on && seq_out && tx_room",
              "!burst_on && !snd_on && !seq_out && pend_valid && tx_room"):
        if t + ";" not in mpu:
            raise Drift("tx_push term lost its tx_room guard: " + t)
    if not re.search(r"localparam integer TX_DEPTH\s*=\s*32;", mpu):
        raise Drift("TX_DEPTH is no longer 32 (the harness's 5-bit pointers)")
    case = nomem(span(mpu, "case ({tx_push, tx_pop})", "endcase"))
    burst = span(mpu, "if (tx_push_burst)                   burst_end", "else if (tx_pop && burst_end")
    return f"""
module h(input clk, input burst_on, input snd_on, input seq_out, input pend_valid, input line_busy, output ok);
{line(mpu, r"localparam integer TX_DEPTH")}
reg [4:0] tx_wr = 0;
reg [4:0] tx_rd = 0;
reg [5:0] tx_cnt = 0;
reg tx_go = 0;
reg [5:0] burst_end = 0;
{line(mpu, r"wire tx_empty")}
{line(mpu, r"wire tx_room")}
{line(mpu, r"wire\s+tx_push_burst")}
{line(mpu, r"wire\s+tx_push_snd")}
{line(mpu, r"wire\s+tx_push_seq")}
{line(mpu, r"wire\s+tx_push_pend")}
{line(mpu, r"wire\s+tx_push\s+=")}
{line(mpu, r"wire\s+tx_pop\s+=")}
always @(posedge clk) begin
{burst}
{case}
{line(mpu, r"if \(tx_go && !line_busy && !tx_pop\)")}
end
assign ok = (tx_cnt <= TX_DEPTH) && (tx_wr - tx_rd == tx_cnt[4:0]) && (burst_end <= tx_cnt);
endmodule
"""


def h_frame(mpu):
    asg = re.findall(r"msg_pos\s*<=\s*([^;]+);", mpu)
    if any(a.strip() not in ("2'd0", "d_idx + 2'd1") for a in asg):
        raise Drift("msg_pos has a writer other than 0 and d_idx + 1: %r" % sorted(set(asg)))
    push = span(mpu, "if (snd_on && tx_push_snd) begin", "      end")
    fr = span(mpu, "if ((d_len != 2'd0) && d_done) begin", "msg_pos <= d_idx + 2'd1;") + "\n          end"
    fr = "\n".join(ln for ln in fr.splitlines() if "snd_buf[" not in ln)
    return f"""
module h(input clk, input tx_push_snd, input framing, input [7:0] ad, input [7:0] a_rstat, input [1:0] msg_len, output ok);
{span(mpu, "function automatic [1:0] short_len", "endfunction")}
reg [1:0] msg_pos = 0;
reg [1:0] snd_pos = 0;
reg [1:0] snd_len = 0;
reg snd_on = 0;
{span(mpu, "wire       d_is_status", "wire       d_done")}
always @(posedge clk) begin
{push}
if (framing) begin
{fr}
end
end
assign ok = (msg_pos <= 2) && (!snd_on || (snd_pos <= 2 && snd_pos < snd_len));
endmodule
"""


def h_tick(mpu, hz):
    tb = re.findall(r"timebase\s*<=\s*([^;]+);", mpu)
    if sorted(set(tb)) != ["4'd5", "ex_c[3:0]"]:
        raise Drift("timebase writers changed: %r" % sorted(set(tb)))
    if "8'hC2, 8'hC3, 8'hC4, 8'hC5, 8'hC6, 8'hC7, 8'hC8: timebase <= ex_c[3:0];" not in mpu:
        raise Drift("timebase's 0xC2-0xC8 case changed")
    m = re.search(r"TIMEBASE_MIN\s*=\s*4'd(\d+),\s*TIMEBASE_MAX\s*=\s*4'd(\d+)", mpu)
    if not m:
        raise Drift("TIMEBASE_MIN/MAX not found")
    tb_min, tb_max = int(m.group(1)), int(m.group(2))
    if (tb_min, tb_max) != (2, 8):
        raise Drift("TIMEBASE_MIN/MAX moved to %d..%d (tick_l bound 16256 assumes 2..8 set by 0xC2-0xC8)" % (tb_min, tb_max))
    return f"""
module h(input clk, input [7:0] tempo, input [7:0] reltempo, input [2:0] tb_raw, input fskreso, input tick_on, output ok);
localparam integer SYS_CLOCK_HZ = {hz};
{line(mpu, r"localparam \[39:0\] TICK_K")}
{line(mpu, r"localparam integer TICK_W")}
wire [3:0] timebase = 4'd{tb_min} + 4'(tb_raw % 3'd{tb_max - tb_min + 1});
reg [13:0] tick_l = 14'd1000;
reg [TICK_W-1:0] tick_acc = 0;
{span(mpu, "wire [15:0] tempo_prod", "wire [13:0] tick_l_next")}
{line(mpu, r"wire \[TICK_W-1:0\] tick_sum")}
wire tick = tick_on && (40'(tick_sum) >= TICK_K);
always @(posedge clk) begin
{line(mpu, r"if \(!tick_on \|\| tick\) tick_l <=")}
{line(mpu, r"tick_acc <= !tick_on")}
end
wire [39:0] true_sum = 40'(tick_acc) + 40'(tick_l);
assign ok = (tick_l <= 14'd16256) && (40'(tick_acc) < TICK_K) && (true_sum < (40'd1 << TICK_W));
endmodule
"""


def h_decode(mpu, sel):
    cs = re.search(r"assign mpu_cs = MPU_EN && \((.*)\);", sel)
    if not cs:
        raise Drift("mpu_cs decode moved")
    d, c = hex_port(mpu, "PORT_DATA"), hex_port(mpu, "PORT_CMD")
    return f"""
module h(input [15:0] addr, input MPU_EN, output ok);
wire mpu_cs = MPU_EN && ({cs.group(1)});
assign ok = !mpu_cs || (addr == 16'h{d}) || (addr == 16'h{c});
endmodule
"""


def h_excl(iob):
    wr = line(iob, r"assign device_io_wr =")
    rd = line(iob, r"assign device_io_rd =")
    body = (wr + "\n" + rd).replace("(state == S_BYTE)", "s_byte").replace("assign ", "wire ")
    return f"""
module h(input s_byte, input request_write, input device_port, input device_wr_wait, output ok);
{body.replace("wire device_io_wr", "wire device_io_wr").replace("wire device_io_rd", "wire device_io_rd")}
assign ok = !(device_io_wr && device_io_rd);
endmodule
"""


def h_info(link):
    return f"""
module h(input [7:0] pi_mode, input [7:0] pi_rom, input [7:0] pi_sf, output ok);
{span(link, "wire [3:0] info_audio", "4'd12;")}
assign ok = (info_audio >= 4'd1) && (info_audio <= 4'd12);
endmodule
"""


def h_hold(link):
    return f"""
module h(input clk, input update_ev, output ok);
localparam integer SYS_CLOCK_HZ = 90_000_000;
{line(link, r"localparam integer LCD_HOLD")}
{line(link, r"localparam integer HOLD_W")}
reg [HOLD_W-1:0] hold = '0;
always @(posedge clk)
    {line(link, r"hold\s+<= update_ev")}
assign ok = (hold <= LCD_HOLD);
endmodule
"""


def h_stb(link):
    return f"""
module h(input clk, input bclk_rise, input ws_pin, output ok);
reg ws_old = 0, ws_next = 0, stb = 0, stb_q = 0;
always @(posedge clk) begin
    {line(link, r"if \(bclk_rise\) ws_old <= ws_pin;")}
    {line(link, r"ws_next\s+<= !ws_next")}
    {line(link, r"stb\s+<= ws_next && !ws_pin;")}
    stb_q <= stb;
end
assign ok = !(stb && stb_q);
endmodule
"""


def uart_ok(mpu, uart):
    m = re.search(r"localparam TX_CLK_MAX = \(SYS_CLOCK_HZ / uart_freq\)-1;", uart)
    mn = int(re.search(r"SYS_CLOCK_MIN_HZ = ([\d_]+)", mpu).group(1).replace("_", ""))
    f = int(re.search(r"\.uart_freq\((\d+)\)", mpu).group(1))
    return bool(m) and (mn // f - 1 >= 1)


def prove(mpu, sel, iob, uart, link):
    res = []
    def add(name, ok_log):
        res.append((name, ok_log[0], ok_log[1]))
    add("response queue: count <= 128, wr - rd == count (induction)", yosys(h_rq(mpu), IND, "rq"))
    add("transmit queue: count <= 32, wr - rd == count, burst_end <= count (induction)", yosys(h_tx(mpu), IND, "tx"))
    add("framer: msg_pos <= 2, snd_pos < snd_len <= 3 while sending (induction)", yosys(h_frame(mpu), IND, "frame"))
    for hz in CLOCKS:
        add("internal clock at %d Hz: tick_l <= 16256, tick_acc < TICK_K, sum fits TICK_W (induction)" % hz,
            yosys(h_tick(mpu, hz), IND, "tick%d" % hz))
    add("pc9821_device_select: mpu_cs implies addr in {PORT_DATA, PORT_CMD}", yosys(h_decode(mpu, sel), COMB, "decode"))
    add("pc9821_iobus: device_io_wr and device_io_rd are exclusive", yosys(h_excl(iob), COMB, "excl"))
    add("uart_tx_V2 divider >= 1 at SYS_CLOCK_MIN_HZ", (uart_ok(mpu, uart), "uart divider"))
    add("mt32pi_link: info in 1..12 for every pi_mode/pi_rom/pi_sf", yosys(h_info(link), COMB, "info"))
    add("mt32pi_link: LCD hold counter <= LCD_HOLD (induction)", yosys(h_hold(link), IND, "hold"))
    add("mt32pi_link: pi_stb is a one-cycle strobe (induction)", yosys(h_stb(link), IND, "stb"))
    return res


def load():
    r = lambda p: open(os.path.join(REPO, p)).read()
    return r(MPU), r(SEL), r(IOB), r(UART), r(LINK)


def run(files):
    try:
        return prove(*files)
    except Drift as e:
        return [("source drift: %s" % e, False, str(e))]


def main():
    files = load()
    res = run(files)
    for name, ok, log in res:
        print("%s: %s" % (name, "PROVEN" if ok else "FAILED"))
        if not ok:
            print(log)
    bad = any(not ok for _, ok, _ in res)
    if "--selftest" in sys.argv:
        names = ("mpu", "sel", "iob", "uart", "link")
        plants = [
            ("rq_push loses its !rq_full guard", 0, "&& !rq_full;", ";", "response queue"),
            ("tx_push_snd loses its tx_room guard", 0, "!burst_on && snd_on && tx_room;", "!burst_on && snd_on;", "transmit queue"),
            ("burst_end counts one too many", 0, "burst_end <= tx_cnt + 6'd1 - {5'd0, tx_pop};", "burst_end <= tx_cnt + 6'd2 - {5'd0, tx_pop};", "transmit queue"),
            ("snd stop compare >", 0, "if (snd_pos + 2'd1 >= snd_len) snd_on", "if (snd_pos + 2'd1 > snd_len) snd_on", "framer"),
            ("timebase accepts 0xC9", 0, "8'hC8: timebase <= ex_c[3:0];", "8'hC8, 8'hC9: timebase <= ex_c[3:0];", "internal clock"),
            ("tick width far too narrow", 0, "$clog2(SYS_CLOCK_HZ * 5 + 16384) + 1;", "$clog2(SYS_CLOCK_HZ);", "internal clock"),
            ("RQ_DEPTH 256", 0, "localparam integer RQ_DEPTH = 128;", "localparam integer RQ_DEPTH = 256;", "response queue"),
            ("TIMEBASE_MAX 9", 0, "TIMEBASE_MAX = 4'd8", "TIMEBASE_MAX = 4'd9", "internal clock"),
            ("mpu_cs adds E0D4", 1, "(addr == 16'hE0D2))", "(addr == 16'hE0D2) || (addr == 16'hE0D4))", "device_select"),
            ("device_io_rd loses !request_write", 2, "assign device_io_rd = (state == S_BYTE) && !request_write && device_port;",
             "assign device_io_rd = (state == S_BYTE) && device_port;", "iobus"),
            ("info base 6", 4, "4'd1 + {1'b0, pi_sf[2:0]}", "4'd6 + {1'b0, pi_sf[2:0]}", "mt32pi_link: info"),
            ("hold reloads 2x", 4, "hold        <= update_ev ? HOLD_W'(LCD_HOLD)", "hold        <= update_ev ? HOLD_W'(LCD_HOLD + 1)", "LCD hold"),
            ("stb not gated by ws_next", 4, "stb      <= ws_next && !ws_pin;", "stb      <= !ws_pin;", "one-cycle"),
        ]
        for name, idx, a, b, key in plants:
            f = list(files)
            if f[idx].count(a) != 1:
                print("  plant %s: pattern not found exactly once" % name)
                bad = True
                continue
            f[idx] = f[idx].replace(a, b)
            r = run(tuple(f))
            caught = any((not ok) and key.lower() in n.lower() for n, ok, _ in r) or any(n.startswith("source drift") for n, ok, _ in r)
            print("  plant %s: %s" % ("caught" if caught else "NOT caught", name))
            bad |= not caught
        print("check_mpu_contracts: selftest %s" % ("FAIL" if bad else "PASS"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
