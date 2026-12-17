#!/usr/bin/env python3
"""check_cd_phase_range.py -- prove pc9821_audio_interp's CD-phase contract on both sides.

pc9821_audio_interp accepts cd_cnt < CD_WRAP (its declared range; a simulation assertion holds
every bench to it). Two yosys SAT proofs over the REAL source text (pasted into harnesses):

 1. INDUCTION: src/soc/cdda.v's 44.1 kHz divider at CLK_AUDIO 24.576 MHz (the divider's own
    localparams, registers and update, every input free) keeps DIV_CNT < CD_WRAP in every cycle.
 2. For every cd_cnt < CD_WRAP and either cd_tog, the interpolator's phase product cd_mul
    (cd_acc * 52429, 34 bits) stays below 2^32, so its mu slice cd_mul[31:18] drops no bit.

--selftest plants a divider that can reach DIV_WRAP, a CD_WRAP one past the divider's, and a
larger phase constant; each must make a proof FAIL.

  python3 tools/formal/check_cd_phase_range.py [--selftest]   (exit 0 = proven, 1 = a proof failed)
"""
import os
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CDDA = "src/soc/cdda.v"
INTERP = "src/pc9821/audio/pc9821_audio_interp.sv"

# (file, first line containing, last line containing) pasted in order.
CDDA_SPANS = [
    ("function automatic integer gcd(", "localparam [CNT_W-1:0] DIV_WRAP_V = DIV_WRAP;"),
    ("reg         clk_44100 = 0;", "reg  [CNT_W-1:0] clk_44100_cnt = 0;"),
    ("wire [CNT_W-1:0] clk_44100_cnt_next", "wire [CNT_W-1:0] clk_44100_cnt_next"),
]
CDDA_ALWAYS = ("\tclk_44100_cnt <= clk_44100_cnt_next;", "\t\tclk_44100_cnt <= clk_44100_cnt_next - DIV_WRAP_V;")
INTERP_SPAN = ("localparam [16:0] CD_WRAP", "wire [33:0] cd_mul")


def span(text, start, end):
    lines = text.splitlines()
    a = next(i for i, ln in enumerate(lines) if start in ln)
    b = next(i for i in range(a, len(lines)) if end in lines[i])
    return "\n".join(lines[a:b + 1])


def induct_harness(cdda, interp):
    body = "\n".join(span(cdda, a, b) for a, b in CDDA_SPANS)
    upd = span(cdda, *CDDA_ALWAYS) + "\n\tend"
    return f"""
module h(input clk, output ok);
localparam CLK_AUDIO_RATE = 24576000;
{body}
always @(posedge clk) begin
{upd}
end
wire        cd_tog = clk_44100;
wire [15:0] cd_cnt = clk_44100_cnt[15:0];
{span(interp, *INTERP_SPAN)}
assign ok = (CNT_W <= 16) && ({{1'b0, clk_44100_cnt}} < {{1'b0, CD_WRAP}});
endmodule
"""


def comb_harness(interp):
    # cd_mul reads cd_acc_q, the register cd_acc loads every cycle: here cd_acc_q is cd_acc itself.
    if "        cd_acc_q <= cd_acc;\n" not in interp:
        sys.exit("check_cd_phase_range: pc9821_audio_interp no longer loads cd_acc_q <= cd_acc")
    text = span(interp, *INTERP_SPAN)
    reg = "reg  [16:0] cd_acc_q = 17'd0;"
    if text.count(reg) != 1:
        sys.exit("check_cd_phase_range: cd_acc_q's declaration moved; re-point the harness")
    text = text.replace(reg, "wire [16:0] cd_acc_q = cd_acc;")
    return f"""
module h(input cd_tog, input [15:0] cd_cnt, output bad);
{text}
assign bad = ({{1'b0, cd_cnt}} < CD_WRAP) && (cd_mul[33:32] != 2'b00);
endmodule
"""


def yosys(text, prove):
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        open(os.path.join(tmp, "h.sv"), "w").write(text)
        r = subprocess.run(["yosys", "-p", "read_verilog -sv h.sv; hierarchy -top h; proc; flatten; opt; " + prove],
                           cwd=tmp, capture_output=True, text=True)
    if "SUCCESS!" in r.stdout and r.returncode == 0:
        return True, ""
    if "failed" in r.stdout.lower() or r.returncode:
        return False, (r.stdout[-1500:] + r.stderr[-800:])
    return False, r.stdout[-1500:]


def prove(cdda, interp):
    ok1, log1 = yosys(induct_harness(cdda, interp),
                      "sat -tempinduct -prove ok 1 -set-init-zero -seq 1 -maxsteps 4 -verify")
    ok2, log2 = yosys(comb_harness(interp), "sat -prove bad 0 -verify")
    return ok1, ok2, log1 + log2


def main():
    cdda = open(os.path.join(REPO, CDDA)).read()
    interp = open(os.path.join(REPO, INTERP)).read()
    ok1, ok2, log = prove(cdda, interp)
    print("cdda divider keeps DIV_CNT < pc9821_audio_interp's CD_WRAP (induction): %s" % ("PROVEN" if ok1 else "FAILED"))
    print("pc9821_audio_interp: cd_mul < 2^32 for every cd_cnt < CD_WRAP: %s" % ("PROVEN" if ok2 else "FAILED"))
    if not (ok1 and ok2):
        print(log)
    bad = not (ok1 and ok2)
    if "--selftest" in sys.argv:
        plants = [
            ("cdda: the wrap compare >", CDDA, "if (clk_44100_cnt_next >= DIV_WRAP_V) begin", "if (clk_44100_cnt_next > DIV_WRAP_V) begin"),
            ("interp: CD_WRAP 40961", INTERP, "localparam [16:0] CD_WRAP = 17'd40960;", "localparam [16:0] CD_WRAP = 17'd40961;"),
            ("interp: phase constant 52430", INTERP, "cd_acc_q * 17'd52429", "cd_acc_q * 17'd52430"),
        ]
        for name, f, a, b in plants:
            c, i = cdda, interp
            if f == CDDA:
                assert c.count(a) == 1, name
                c = c.replace(a, b)
            else:
                assert i.count(a) == 1, name
                i = i.replace(a, b)
            p1, p2, _ = prove(c, i)
            caught = not (p1 and p2)
            print("  plant %s: %s" % ("caught" if caught else "NOT caught", name))
            bad |= not caught
        print("check_cd_phase_range: selftest %s" % ("FAIL" if bad else "PASS"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
