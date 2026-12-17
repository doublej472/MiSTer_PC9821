#!/usr/bin/env python3
"""check_cdc_vpll_req.py -- the video PLL controller's mode request across clk_sys -> CLK_50M
(docs/dev/clock-domains.md P1): the REAL pc9821_vpll_ctl on a copy, its two requests driven exactly as
z486_mister.sv drives them (core_31k a clk_sys register; want_15k the top's own decode of the OSD
field status[81:80], its text pasted from z486_mister.sv), both clocks free (tools/formal/cdc_formal.py),
and the combinational decode sampled while its field may be changing: the value c15_s[0] loads is
the decode of any bitwise mix of the field's old and new value, as a glitch on the decode's
output wire allows. k-induction from the power-up state, at every (VIDEO_DBL_EN, VIDEO_TV_EN)
profile pair, with the field taking the three values CONF_STR_VIDEO offers (0, 1, 2).

  Q1  video_tv_on never glitches: every sample c15_s[0] takes is the decode of the field's old or
      of its new value.
  Q2  the decoded request (want_c31, want_c15) always names the mode of a source pair held at one
      instant, PROVIDED core_31k and the field never change on the same clk_sys edge.
  Q3  the same without that proviso, and of the mode the controller programs (vclk_31/vclk_15,
      loaded from want_c31/want_c15 at S_IDLE): RECORDED COUNTEREXAMPLES. The two requests are
      two independent 2FF chains, so when core_31k and the field change on one clk_sys edge
      within the setup/hold window of a CLK_50M edge, one chain can resolve new and the other old
      for one CLK_50M clock; the decode of such a pair can name a third mode (e.g. 15 kHz -> 31 kHz
      shows the 24 kHz request for a clock). The controller's STABLE filter keeps it from being
      programmed unless the source changes again exactly at the end of a stability window, or the
      controller is in its !known state (after the watchdog), which programs without the filter.

STABLE, SETTLE, TIMEOUT and RST_CLKS are reduced (4, 2, 12, 2) so the counters stay small: Q1 and
Q2 read none of them, and Q3's counterexample is the same sequence at any STABLE (the source
changes once, then twice within one clk_sys edge STABLE + 1 CLK_50M clocks later).

  python3 tools/formal/check_cdc_vpll_req.py [--selftest]
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cdc_formal as cf  # noqa: E402

VPLL = "src/pc9821/video/pc9821_vpll_ctl.sv"
PKG = "src/pc9821/video/pc9821_vclk_pkg.sv"
TOP = "z486_mister.sv"
DEPTH = int(os.environ.get("CDC_DEPTH", "8"))
BASE_Q3 = int(os.environ.get("CDC_BASE_Q3", "40"))
DECODE = ["localparam [1:0] VIDEO_SEL_TV  = VIDEO_DBL_EN ? 2'd2 : 2'd1;",
          "wire [1:0] video_sel = status[81:80];",
          "wire       video_tv_on  = VIDEO_TV_EN && video_sel == VIDEO_SEL_TV;"]


def decode_text():
    """The top's decode lines, verbatim, each found exactly once."""
    src = cf.read(TOP)
    for ln in DECODE:
        if src.count(ln) != 1:
            sys.exit("check_cdc_vpll_req: %s no longer holds exactly one %r" % (TOP, ln))
    return "\n".join(DECODE) + "\n"


PORT = "\toutput wire        busy\n);"
PROPS = r"""
  // ---- check_cdc_vpll_req.py (pasted into a copy; never in the tree) ----
  // the source pairs this clock's edge could have seen cleanly (fv_a at the previous step, fv_b
  // at the one before), carried down beside c31_s/c15_s
  reg [1:0] fv_a0 = 2'b00, fv_b0 = 2'b00, fv_a1 = 2'b00, fv_b1 = 2'b00;
  always @(posedge clk) begin fv_a0 <= fv_a; fv_b0 <= fv_b; fv_a1 <= fv_a0; fv_b1 <= fv_b0; end
  wire [1:0] fv_dec_a = {fv_a1[1], fv_a1[0] & ~fv_a1[1]};
  wire [1:0] fv_dec_b = {fv_b1[1], fv_b1[0] & ~fv_b1[1]};
  always @* begin
`ifdef FV_Q2
`ifdef FV_ONE_AT_A_TIME
    // support (true only with the proviso): each stage's pair is one the sources held
    assert ({c31_s[0], c15_s[0]} == fv_a0 || {c31_s[0], c15_s[0]} == fv_b0);
    assert ({c31_s[1], c15_s[1]} == fv_a1 || {c31_s[1], c15_s[1]} == fv_b1);
`endif
    // the decoded request names the mode of a source pair held at one instant
    assert ({want_c31, want_c15} == fv_dec_a || {want_c31, want_c15} == fv_dec_b);
`endif
`ifdef FV_Q3
    // the mode programmed at S_IDLE is the decode of a source pair held at one instant
    if (state == S_IDLE && !(waiting && wd == WD_MAX) &&
        (!known || (differs && stable_n == STABLE[$clog2(STABLE+2)-1:0])))
      assert ({want_c31, want_c15} == fv_dec_a || {want_c31, want_c15} == fv_dec_b);
`endif
  end
"""

HARNESS = r"""
module fv_top;
  localparam VIDEO_DBL_EN = 1'b`FV_DBL;
  localparam VIDEO_TV_EN  = 1'b`FV_TV;
  (* anyseq *) reg clk_sys, clk_50, c31_d, pll_locked, mgmt_waitrequest;
  (* anyseq *) reg [1:0] sel_d;
  // the two sources, clk_sys registers
  reg core_31k = 1'b0;
  reg [1:0] sel = 2'd0;
  always @(posedge clk_sys) begin core_31k <= c31_d; sel <= sel_d; end
  always @* assume (sel_d != 2'd3 && sel != 2'd3);
`ifdef FV_ONE_AT_A_TIME
  always @* assume (!(c31_d != core_31k && sel_d != sel));
`endif
  // the CLK_50M edge's sample of each request: the value at the previous step or the one before
  // (a metastable first stage), and the decode of any bitwise mix of the field (a glitch)
  reg core_31k_p = 1'b0;
  reg [1:0] sel_p = 2'd0;
  always @($global_clock) begin core_31k_p <= core_31k; sel_p <= sel; end
  (* anyseq *) reg m31;
  (* anyseq *) reg [1:0] msel;
  wire want_31k = core_31k ^ (m31 & (core_31k ^ core_31k_p));
  wire [81:0] status = {sel ^ (msel & (sel ^ sel_p)), 80'd0};
`include "fv_decode.vh"
  wire [81:0] status_now = {sel, 80'd0};
  wire [81:0] status_old = {sel_p, 80'd0};
  wire tv_now = VIDEO_TV_EN && status_now[81:80] == VIDEO_SEL_TV;
  wire tv_old = VIDEO_TV_EN && status_old[81:80] == VIDEO_SEL_TV;
  pc9821_vpll_ctl #(.SETTLE(2), .STABLE(4), .TIMEOUT(12), .RST_CLKS(2)) dut (
    .clk(clk_50), .want_31k(want_31k), .want_15k(video_tv_on), .pll_locked(pll_locked),
    .mgmt_waitrequest(mgmt_waitrequest), .mgmt_write(), .mgmt_address(), .mgmt_writedata(),
    .pll_rst(), .vclk_31(), .vclk_15(), .busy(), .fv_a({core_31k, tv_now}), .fv_b({core_31k_p, tv_old}));
  // Q1: each sample of want_15k is the decode of the field's old or new value
  reg c50_q = 1'b0;
  always @($global_clock) c50_q <= clk_50;
  reg q1_ok = 1'b1;
  always @(posedge clk_50) q1_ok <= (video_tv_on == tv_now) || (video_tv_on == tv_old);
  always @* assert (q1_ok);
endmodule
"""


def texts(dbl=1, tv=1, q2=False, q3=False, one=False):
    v = cf.read(VPLL)
    imp = "import pc9821_vclk_pkg::*;\n"
    v = imp + cf.edit(v, imp, "", VPLL)
    v = cf.edit(v, PORT, "\toutput wire        busy,\n\tinput wire [1:0] fv_a, fv_b\n);", VPLL)
    v = cf.before_endmodule(v, PROPS)
    hdr = "`define FV_DBL %d\n`define FV_TV %d\n" % (dbl, tv)
    hdr += ("`define FV_Q2\n" if q2 else "") + ("`define FV_Q3\n" if q3 else "")
    hdr += "`define FV_ONE_AT_A_TIME\n" if one else ""
    return {"pkg": cf.read(PKG), "vpll": hdr + v, "top": hdr + HARNESS.replace('`include "fv_decode.vh"\n', decode_text())}


def prove(plant=None, base=None, **kw):
    t = texts(**kw)
    if plant:
        t = cf.plant(t, plant[1:])
    return cf.prove(t, "fv_top", DEPTH, base=base, keep=os.path.join(cf.REPO, ".build", "cdc_vpll_req", "cex.vcd"))


PLANTS = [
    ("the field decoded as 'not native' (two values decode high: a 1 <-> 2 step can glitch)", "top",
     "wire       video_tv_on  = VIDEO_TV_EN && video_sel == VIDEO_SEL_TV;",
     "wire       video_tv_on  = VIDEO_TV_EN && video_sel != 2'd0;"),
]

SHOW = ["clk_sys", "clk_50", "core_31k", "sel", "want_31k",
        "video_tv_on", "dut.c31_s", "dut.c15_s", "dut.fv_a1", "dut.fv_b1", "dut.state",
        "dut.stable_n", "dut.vclk_31_r", "dut.vclk_15_r"]


def main():
    proofs = []
    for dbl in (1, 0):
        for tv in (1, 0):
            proofs.append(("vpll Q1 (VIDEO_DBL_EN %d, VIDEO_TV_EN %d)" % (dbl, tv),
                           (lambda dbl=dbl, tv=tv: prove(dbl=dbl, tv=tv))))
    proofs.append(("vpll Q2, the sources never change on one clk_sys edge", lambda: prove(q2=True, one=True)))
    xfail = [("vpll Q2 without the proviso", lambda: prove(q2=True),
              "both requests change on one clk_sys edge; the two 2FF chains resolve apart"),
             ("vpll Q3, the programmed mode", lambda: prove(q3=True, base=BASE_Q3),
              "a double change at the end of a STABLE window is programmed")]
    plants = [(p[0], (lambda p=p: prove(p))) for p in PLANTS]
    plants.append(("the 31 kHz request loses its precedence over the 15 kHz one",
                   lambda: prove(("", "vpll", "wire want_c15 = c15_s[1] & ~c31_s[1];", "wire want_c15 = c15_s[1];"),
                                 q2=True, one=True)))
    sys.exit(cf.run_main("check_cdc_vpll_req", proofs, plants, sys.argv, xfail=xfail, show=SHOW))


if __name__ == "__main__":
    main()
