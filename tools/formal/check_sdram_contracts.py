#!/usr/bin/env python3
"""check_sdram_contracts.py -- prove the SDRAM requester family's declared ranges, reading both
sides from the RTL text.

 1. pc9821_cpu_bus_bridge: its response FIFO never holds more than RESP_DEPTH beats and its
    pointers always match its count, under the module's own declared input range (the simulation
    assertion "a fifth response beat while four wait" is the ASSUME). Yosys induction on the real
    module text.
 2. pc9821_sdram_dps: for every input sequence its counter never leaves 0..TIMEOUT (0..FLT_LEAD-1 in
    S_FLT) with the defaults the file declares, so the TW-bit counter never wraps. Induction.
 3. split_sdram_backend: the burst clamp is the identity on 0..MEM_BURST_MAX and never exceeds 15
    (sdram.v's 4-bit burst_cnt), for every 8-bit mem*_burstcount; all four ports carry the same
    clamp text. SAT on the real expressions.
 4. The address contract: every backend address lies below pack_base + 2 * PACK_BYTES (the loader
    window, the font, the EMS/shadow/PEGC windows all splice {pack_hi or pack_hi+1, 20 bits}), and
    that bound is inside the controller's capacity for every sdram_size the top level can report
    (pack_base from size_code_bytes(ram_size_max), z486_mister.sv's ram_size_max). The guest RAM
    below pack_base is bounded by size_code_bytes' monotonicity. SAT on the real functions.

--selftest plants one violation per proof (a deeper FIFO count, a skewed pointer, an underflowing
pop, a TIMEOUT-wrapping counter, a clamp that passes 16, a 4 MiB window, a 16 MiB pack for a
32 MiB module, a CAP_* edit in sdram.v, a widened sound window) and requires each to make a proof FAIL.

  python3 tools/formal/check_sdram_contracts.py [--selftest]   (exit 0 = proven, 1 = a proof failed)
"""
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BRIDGE = "src/pc9821/core/pc9821_cpu_bus_bridge.sv"
DPS = "src/pc9821/core/pc9821_sdram_dps.sv"
SPLIT = "src/memory/split_sdram_backend.sv"
SDRAM = "src/memory/sdram.v"
SYSTEM = "src/pc9821/core/pc9821_system.sv"
TOP = "z486_mister.sv"
SUBSYS = "src/pc9821/core/pc9821_memory_subsystem.sv"
MMAP = "src/pc9821/core/pc9821_memory_map.sv"
ADPCMB = "src/pc9821/audio/pc9821_adpcmb_ram.sv"


def rd(path):
    with open(os.path.join(REPO, path)) as f:
        return f.read()


def die(msg):
    sys.exit("check_sdram_contracts: " + msg)


def yosys(text, script):
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        with open(os.path.join(tmp, "h.sv"), "w") as f:
            f.write(text)
        r = subprocess.run(["yosys", "-p", "read_verilog -formal -sv h.sv; hierarchy -top h; proc; flatten; memory_map; opt; chformal -lower; " + script],
                           cwd=tmp, capture_output=True, text=True)
    if "SUCCESS!" in r.stdout and r.returncode == 0:
        return True, ""
    return False, r.stdout[-1500:] + r.stderr[-800:]


def need(text, pat, what):
    m = re.search(pat, text, re.S)
    if not m:
        die("%s: pattern not found (%s); re-point the harness" % (what, pat))
    return m


# ---------------------------------------------------------------- 1. the bus bridge FIFO
def bridge_proof(src):
    depth = int(need(src, r"localparam integer RESP_DEPTH = (\d+);", "RESP_DEPTH").group(1))
    need(src, r"reg \[31:0\] fifo_q \[0:3\];", "fifo array")
    need(src, r"reg \[1:0\]\s+rd_ptr, wr_ptr;", "pointer widths")
    need(src, r"reg \[2:0\]\s+count;", "count width")
    need(src, r"reset_n && push && !pop && count == 3'\(RESP_DEPTH\)", "the declared-range assertion")
    if src.count("endmodule") != 1:
        die("bridge: expected one module")
    props = """
// the simulation assertion's range, as the environment assumption
always @* begin
    // ASSUMES the producer-side range the simulation assertion checks; this proves the FIFO is
    // self-consistent under it, not that the producer never pushes into a full FIFO
    assume (!(reset_n && push && !pop && count == 3'(RESP_DEPTH)));
    assert (count <= 3'd4);
    assert ((wr_ptr - rd_ptr) == count[1:0]);
end
endmodule
"""
    text = src.replace("endmodule", props).replace("module pc9821_cpu_bus_bridge", "module h")
    return yosys(text, "sat -tempinduct -prove-asserts -set-assumes -set-init-zero -seq 1 -maxsteps 6 -verify")


# ---------------------------------------------------------------- 2. the dps counters
def dps_proof(src):
    p = {k: int(need(src, r"parameter(?: integer)?\s+(?:\[4:0\]\s+)?%s\s*=\s*(\d+)" % k, k).group(1))
         for k in ("MIN_EN", "TIMEOUT", "FLT_LEAD")}
    if src.count("endmodule") != 1:
        die("dps: expected one module")
    props = """
always @* begin
    assert (cnt <= TW'(TIMEOUT));
    assert (state != S_FLT || cnt <= TW'(FLT_LEAD - 1));
    // a counting state that reaches TIMEOUT leaves the state (the counter never wraps through it)
    assert (!((pstate == S_EN || pstate == S_WAIT) && pcnt == TW'(TIMEOUT) && state == pstate));
end
reg [1:0]    pstate = 2'd0;
reg [TW-1:0] pcnt   = '0;
always @(posedge clk) begin pstate <= state; pcnt <= cnt; end
endmodule
"""
    text = src.replace("endmodule", props).replace("module pc9821_sdram_dps", "module h")
    ok, log = yosys(text, "sat -tempinduct -prove-asserts -set-init-zero -seq 1 -maxsteps 4 -verify")
    rng = 1 <= p["MIN_EN"] and p["MIN_EN"] - 1 <= p["TIMEOUT"] and 1 <= p["FLT_LEAD"] <= p["TIMEOUT"] + 1
    return ok and rng, log + ("" if rng else "defaults outside the declared parameter range %r" % p)


# ---------------------------------------------------------------- 3. the burst clamp
def clamp_proof(split, sdram, subsys):
    mx = need(split, r"localparam \[7:0\] MEM_BURST_MAX = 8'd(\d+);", "MEM_BURST_MAX").group(1)
    need(sdram, r"input\s+\[3:0\]\s+burst_cnt0,", "sdram burst_cnt0 width")
    # the fixed bursts the requesters present (the font reader's 8; the PEGC scan's burst_len is 4 bits) fit
    font = int(need(subsys, r"FONT_BURST_WORDS = 4'd(\d+);", "FONT_BURST_WORDS").group(1))
    if font > int(mx):
        return False, "FONT_BURST_WORDS %d exceeds MEM_BURST_MAX %s" % (font, mx)
    exprs = [need(split, r"\.burst_cnt%d\(([^\n]*)\),\n" % i, "burst_cnt%d clamp" % i).group(1) for i in range(4)]
    norm = {re.sub(r"mem\d_", "mem_", e) for e in exprs}
    if len(norm) != 1:
        return False, "the four burst clamps differ: %r" % norm
    e = exprs[0].replace("mem0_burstcount", "bc")
    text = f"""
module h(input [7:0] bc, output bad);
localparam [7:0] MEM_BURST_MAX = 8'd{mx};
wire [3:0] burst_cnt0 = {e};
assign bad = (MEM_BURST_MAX > 8'd15) || (burst_cnt0 > 4'd15)
          || ((bc <= MEM_BURST_MAX) && ({{4'd0, burst_cnt0}} != bc))
          || ((bc > MEM_BURST_MAX) && ({{4'd0, burst_cnt0}} != MEM_BURST_MAX));
endmodule
"""
    return yosys(text, "sat -prove bad 0 -verify")


# ---------------------------------------------------------------- 4. the address contract
def addr_proof(system, top, subsys, mmap, sdram, adpcmb):
    fn = need(system, r"(function automatic \[31:0\] size_code_bytes.*?endfunction)", "size_code_bytes").group(1)
    dec = need(top, r"(wire \[1:0\] detected_ram_size = [^;]*;)", "detected_ram_size").group(1)
    rmax = need(top, r"(wire \[2:0\] ram_size_max = [^;]*;)", "ram_size_max").group(1)
    pack_bytes = int(need(subsys, r"PACK_BYTES = 27'h(\w+)", "PACK_BYTES").group(1).replace("_", ""), 16)
    offs = [int(m.replace("_", ""), 16) for m in re.findall(r"pack_base \+ PACK_BYTES \+ 32'h([0-9A-Fa-f_]+);", subsys)]
    if len(offs) != 3:
        die("expected the EMS, shadow and PEGC bases (3 'pack_base + PACK_BYTES + off' lines), got %d" % len(offs))
    # every mem_addr alternative splices a {*_hi, 20 bits}: the high part is pack_hi or (pack+PACK_BYTES)'s
    alts = need(mmap, r"assign mem_addr = (.*?);\n", "memory_map mem_addr").group(1)
    his = set(re.findall(r"\{(\w+),", alts))
    if not his <= {"pack_hi", "peg_hi", "ems_hi", "hi_fw"}:
        die("memory_map mem_addr splices a high part the proof does not know: %r" % sorted(his))
    need(mmap, r"wire \[31:20\] peg_hi  = peg_base\[31:20\];", "peg_hi")
    need(mmap, r"wire \[31:20\] ems_hi  = ems_page_base\[31:20\];", "ems_hi")
    need(mmap, r"wire \[31:20\] shd_hi  = fw_shadow_base\[31:20\];", "shd_hi")
    need(mmap, r"wire \[31:20\] hi_fw\s+= fw_shadow_access \? shd_hi : pack_hi;", "hi_fw")
    snd = int(need(system, r"SND_BUF_OFFSET = 32'h([0-9A-Fa-f_]+);", "SND_BUF_OFFSET").group(1).replace("_", ""), 16)
    # the sound board's region is 1 << (the Speak Board RAM's buf_base split) bytes at SND_BUF_OFFSET
    snd_bits = int(need(adpcmb, r"sdram_addr = \{buf_base\[31:(\d+)\]", "adpcmb sdram_addr").group(1))
    snd_end = snd + (1 << snd_bits)
    caps = [int(need(sdram, r"localparam \[27:0\] CAP_%s = 28'h([0-9A-Fa-f_]+);" % n, "CAP_" + n).group(1).replace("_", ""), 16)
            for n in ("32M", "64M", "128M")]
    span = max(2 * pack_bytes, snd_end)
    body = "\n".join(fn.splitlines())
    text = f"""
module h(input [1:0] sdram_sz, input [2:0] sel_a, input [2:0] sel_b, output bad);
{body}
{dec.replace("sdram_sz[1:0]", "sdram_sz")}
{rmax}
wire [31:0] pack_base = size_code_bytes(ram_size_max);
wire [31:0] cap = (detected_ram_size == 2'd3) ? 32'd{caps[2]} : (detected_ram_size == 2'd2) ? 32'd{caps[1]} : 32'd{caps[0]};
wire [31:0] top_end = pack_base + 32'd{span};
// the three windows' bases keep pack_hi + 1 as their high part (the splice's carry-free premise)
wire [31:0] b0 = pack_base + 32'd{pack_bytes} + 32'd{offs[0]};
wire [31:0] b1 = pack_base + 32'd{pack_bytes} + 32'd{offs[1]};
wire [31:0] b2 = pack_base + 32'd{pack_bytes} + 32'd{offs[2]};
wire hi_ok = (b0[31:20] == pack_base[31:20] + 12'd1) && (b1[31:20] == pack_base[31:20] + 12'd1)
          && (b2[31:20] == pack_base[31:20] + 12'd1);
// guest RAM sits below pack_base: size_code_bytes is monotone, so a clamped selection cannot pass it
wire ram_ok = (sel_a > sel_b) || (size_code_bytes(sel_a) <= size_code_bytes(sel_b));
assign bad = (top_end > cap) || (top_end < pack_base) || !hi_ok || !ram_ok
          || (pack_base[19:0] != 20'd0);
endmodule
"""
    return yosys(text, "sat -prove bad 0 -verify")


def run_all():
    bridge = rd(BRIDGE)
    dps = rd(DPS)
    split = rd(SPLIT)
    sdram = rd(SDRAM)
    system = rd(SYSTEM)
    top = rd(TOP)
    subsys = rd(SUBSYS)
    mmap = rd(MMAP)
    adpcmb = rd(ADPCMB)
    r = [
        ("pc9821_cpu_bus_bridge: response FIFO count <= RESP_DEPTH, pointers match count (induction)", bridge_proof(bridge)),
        ("pc9821_sdram_dps: counter within 0..TIMEOUT / FLT_LEAD-1 for every input (induction)", dps_proof(dps)),
        ("split_sdram_backend: burst clamp identity on 0..MEM_BURST_MAX, <= 15 (SAT)", clamp_proof(split, sdram, subsys)),
        ("backend addresses < pack_base + span <= SDRAM capacity at every sdram_size (SAT)", addr_proof(system, top, subsys, mmap, sdram, adpcmb)),
    ]
    bad = False
    for name, (ok, log) in r:
        print("%s: %s" % (name, "PROVEN" if ok else "FAILED"))
        if not ok:
            print(log)
            bad = True
    return bad


def selftest():
    bridge, dps = rd(BRIDGE), rd(DPS)
    split, sdram = rd(SPLIT), rd(SDRAM)
    system, top, subsys, mmap = rd(SYSTEM), rd(TOP), rd(SUBSYS), rd(MMAP)
    adpcmb = rd(ADPCMB)

    def sub(text, a, b, name):
        if text.count(a) != 1:
            die("selftest plant %s: anchor not unique/found: %r" % (name, a))
        return text.replace(a, b)

    plants = [
        ("bridge: RESP_DEPTH 5", lambda: bridge_proof(sub(bridge, "RESP_DEPTH = 4;", "RESP_DEPTH = 5;", "bridge depth"))),
        ("bridge: write pointer steps by 2", lambda: bridge_proof(sub(bridge, "if (push) wr_ptr <= wr_ptr + 2'd1;", "if (push) wr_ptr <= wr_ptr + 2'd2;", "bridge ptr"))),
        ("bridge: pop without a beat", lambda: bridge_proof(sub(bridge, "wire       pop  = cpu_ce && !fifo_empty;", "wire       pop  = cpu_ce;", "bridge pop"))),
        ("dps: S_EN never times out", lambda: dps_proof(sub(dps, "end else if (cnt == TW'(TIMEOUT)) begin\n          phase_en_q <= 1'b0;\n          fault_q <= 1'b1;", "end else if (1'b0) begin\n          phase_en_q <= 1'b0;\n          fault_q <= 1'b1;", "dps timeout"))),
        ("dps: S_FLT lead off by one", lambda: dps_proof(sub(dps, "if (cnt == TW'(FLT_LEAD - 1)) begin", "if (cnt == TW'(FLT_LEAD)) begin", "dps lead"))),
        ("clamp: MEM_BURST_MAX 16", lambda: clamp_proof(sub(split, "MEM_BURST_MAX = 8'd15;", "MEM_BURST_MAX = 8'd16;", "clamp max"), sdram, subsys)),
        ("clamp: port 2 clamps at 8", lambda: clamp_proof(sub(split, ".burst_cnt2(mem2_burstcount > MEM_BURST_MAX ? MEM_BURST_MAX[3:0] : mem2_burstcount[3:0]),", ".burst_cnt2(mem2_burstcount > 8'd8 ? 4'd8 : mem2_burstcount[3:0]),", "clamp p2"), sdram, subsys)),
        ("clamp: MEM_BURST_MAX 7 under the font's 8", lambda: clamp_proof(sub(split, "MEM_BURST_MAX = 8'd15;", "MEM_BURST_MAX = 8'd7;", "clamp max7"), sdram, subsys)),
        ("addr: PACK_BYTES 4 MiB", lambda: addr_proof(system, top, sub(subsys, "PACK_BYTES = 27'h010_0000", "PACK_BYTES = 27'h040_0000", "pack bytes"), mmap, sdram, adpcmb)),
        ("addr: ram_size_max 7 at 32 MiB", lambda: addr_proof(system, sub(top, "wire [2:0] ram_size_max = detected_ram_size == 2'd1 ? 3'd4 :", "wire [2:0] ram_size_max = detected_ram_size == 2'd1 ? 3'd6 :", "ram max"), subsys, mmap, sdram, adpcmb)),
        ("addr: size_code_bytes not monotone", lambda: addr_proof(sub(system, "3'd2:    size_code_bytes = 32'h0040_0000;", "3'd2:    size_code_bytes = 32'h0002_0000;", "monotone"), top, subsys, mmap, sdram, adpcmb)),
        ("addr: CAP_128M edited to 64 MiB in sdram.v", lambda: addr_proof(system, top, subsys, mmap, sub(sdram, "CAP_128M = 28'h800_0000;", "CAP_128M = 28'h400_0000;", "cap"), adpcmb)),
        ("addr: sound RAM window widened to 64 MiB", lambda: addr_proof(system, top, subsys, mmap, sdram, sub(adpcmb, "{buf_base[31:18], sd_word, 2'b00}", "{buf_base[31:26], sd_word, 2'b00}", "snd window"))),
    ]
    bad = False
    for name, fn in plants:
        ok, _ = fn()
        caught = not ok
        print("  plant %s: %s" % ("caught" if caught else "NOT caught", name))
        bad |= not caught
    print("check_sdram_contracts: selftest %s" % ("FAIL" if bad else "PASS"))
    return bad


def main():
    bad = run_all()
    if "--selftest" in sys.argv:
        bad |= selftest()
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
