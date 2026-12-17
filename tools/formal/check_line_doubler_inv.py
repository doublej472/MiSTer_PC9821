#!/usr/bin/env python3
"""check_line_doubler_inv.py -- prove, by induction over the REAL pc9821_line_doubler (properties
pasted into a copy, SLOT_AW 10 as built, the 2 x 1024-sample RAM kept as an SMT array), every input
free in every cycle except `ce2`, held high as pc9821_video_out's only instance ties it:

 safety   For every line of at most SLOT_SAMPLES samples, the replay is that line's samples
          0..L-1 then 0..L-1 again, in order: the sample in the output register two clk after the
          reader issues index j is the one the writer stored as sample j of the line just ended
          (one tracked index k, free and constant, stands for every index). So no read meets an
          unwritten slot entry or one rewritten since. Then the replay holds sample L-1.
 overflow A line longer than SLOT_SAMPLES is never doubled (`doubling` low for the next line).
 fit      A line of at most SLOT_SAMPLES samples is doubled when `en` is high at its end.

--selftest plants defects that must each make a proof FAIL, among them an overflow flag raised on
the write of sample SLOT_SAMPLES-1, so a line of exactly 1024 samples passes through native.

  python3 tools/formal/check_line_doubler_inv.py [--selftest]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import smtbmc_formal as sf  # noqa: E402

DOUBLER = "src/pc9821/video/pc9821_line_doubler.sv"
DEPTH = 4

PROP = r"""
  // ---- check_line_doubler_inv.py (pasted into a copy; never in the tree) ----
  always @* assume (ce2);
  localparam integer CW = SLOT_AW + 2;
  (* anyconst *) reg [SLOT_AW-1:0] f_k;
  wire [CW-1:0] f_kk = {2'b00, f_k};
  wire [DW-1:0] f_word = {vs_in, hs_in, de_in, r_in, g_in, b_in};
  function automatic [CW-1:0] f_inc(input [CW-1:0] a);
    f_inc = (&a) ? a : a + 1'd1;
  endfunction
  // Writer reference: f_wcnt samples of the current line stored so far; f_cur is its sample k.
  reg [CW-1:0] f_wcnt = '0, f_len = '0;
  reg [DW-1:0] f_cur, f_prev;
  reg          f_rv = 1'b0;
  wire [CW-1:0] f_sidx = line_ref ? '0 : f_wcnt;
  always @(posedge clk) if (ce) begin
    if (f_sidx == f_kk) f_cur <= f_word;
    f_wcnt <= line_ref ? CW'(1) : f_inc(f_wcnt);
    if (line_ref) begin
      f_len  <= f_wcnt;
      f_prev <= f_cur;
      f_rv   <= 1'b1;
    end
  end
  // Reader reference: index issued j clk after a line's end is j, j - L, then L - 1 held.
  reg [CW:0]   f_jc = '0;
  wire [CW:0]  f_j  = line_ref ? '0 : f_jc;
  wire [CW-1:0] f_L = line_ref ? f_wcnt : f_len;
  wire [CW:0]  f_L1 = {1'b0, f_L};
  wire [CW:0]  f_e  = (f_j < f_L1) ? f_j : (f_j < {f_L1[CW-1:0], 1'b0}) ? f_j - f_L1 : f_L1 - 1'd1;
  wire         f_rvn = f_rv | line_ref;
  wire         f_hit = f_rvn && (f_e == {1'b0, f_kk}) && (f_kk < f_L) && (f_L <= CW'(SLOT_SAMPLES));
  wire [DW-1:0] f_exp = line_ref ? f_cur : f_prev;
  reg          f_c1 = 1'b0, f_c2 = 1'b0;
  reg [DW-1:0] f_v1, f_v2;
  reg          f_lr = 1'b0, f_en = 1'b0;
  reg [CW-1:0] f_lL = '0;
  always @(posedge clk) begin
    f_jc <= line_ref ? (CW+1)'(1) : !f_rv ? '0 : ((&f_jc) ? f_jc : f_jc + 1'd1);
    f_c1 <= f_hit;  f_v1 <= f_exp;
    f_c2 <= f_c1;   f_v2 <= f_v1;
    f_lr <= line_ref; f_en <= en; f_lL <= f_wcnt;
  end
  // The properties.
  always @* begin
`ifdef CHK_SAFETY
    if (f_c2) assert ({d_hs, d_de, d_r, d_g, d_b} == f_v2[DW-2:0]);
`endif
`ifdef CHK_OVERFLOW
    if (f_lr && (f_lL > CW'(SLOT_SAMPLES))) assert (!active);
`endif
`ifdef CHK_FIT
    if (f_lr && f_en && (f_lL <= CW'(SLOT_SAMPLES))) assert (active);
`endif
  end
  // Helper invariants (each proven with the rest).
  wire [CW:0]  f_jm = f_jc - 1'd1;
  wire [CW:0]  f_Lp = {1'b0, f_len};
  wire [CW:0]  f_em = (f_jm < f_Lp) ? f_jm : (f_jm < {f_Lp[CW-1:0], 1'b0}) ? f_jm - f_Lp : f_Lp - 1'd1;
  always @* begin
    assert (wptr == ((f_wcnt >= CW'(SLOT_SAMPLES)) ? (SLOT_AW+1)'(SLOT_SAMPLES) : f_wcnt[SLOT_AW:0]));
    assert (wovf == (f_wcnt > CW'(SLOT_SAMPLES)));
    if ((f_kk < f_wcnt) && ((f_kk != '0) || (f_wcnt <= CW'(SLOT_SAMPLES))))
      assert (g_mem.mem[{wslot, f_k}] == f_cur);
    if (f_rv) begin
      assert (rslot == ~wslot);
      assert (f_jc != '0);
      assert (rlen == ((f_len >= CW'(SLOT_SAMPLES)) ? (SLOT_AW+1)'(SLOT_SAMPLES) : f_len[SLOT_AW:0]));
      if ((f_kk < f_len) && (f_len <= CW'(SLOT_SAMPLES))) assert (g_mem.mem[{rslot, f_k}] == f_prev);
      if ((f_len != '0) && (f_len <= CW'(SLOT_SAMPLES))) begin
        assert ({1'b0, rptr} == f_em[SLOT_AW:0]);
        assert (rcopy == (f_jc > f_Lp));
        assert (q == g_mem.mem[{rslot, rptr}]);
      end
    end else begin
      assert (f_jc == '0);
    end
    if (f_c1) assert (q == f_v1);
  end
"""

PROPS = {
    "safety": ("CHK_SAFETY", "a line of <= 1024 samples replays as samples 0..L-1 twice, every one "
               "the sample stored for its index (no unwritten or overwritten read)"),
    "overflow": ("CHK_OVERFLOW", "a line longer than 1024 samples is never doubled"),
    "fit": ("CHK_FIT", "a line of <= 1024 samples is doubled when en is high at its end"),
}

PLANTS = [
    ("safety", "rptr_inc == rlen", "rptr_inc == rlen + 1'd1"),
    ("safety", "wptr  <= line_ref ? (SLOT_AW+1)'(1)", "wptr  <= line_ref ? (SLOT_AW+1)'(0)"),
    ("safety", "wire              rslot_n  = line_ref ? wslot : rslot;",
     "wire              rslot_n  = line_ref ? ~wslot : rslot;"),
    ("safety", "r_last   ? (rcopy ? rptr : '0)", "r_last   ? '0"),
    ("overflow", "wire             line_fits  = ~wovf;", "wire             line_fits  = 1'b1;"),
    ("fit", "wire             line_fits  = ~wovf;", "wire             line_fits  = ~wovf & ~wptr[0];"),
    ("fit", "wovf  <= line_ref ? 1'b0 : (wovf | w_full);",
     "wovf  <= line_ref ? 1'b0 : (wovf | (wptr == (SLOT_AW+1)'(SLOT_SAMPLES - 1)));"),
]


def prove(which, plant=None):
    src = sf.module_text(DOUBLER, [plant] if plant else [])
    text = "`define %s\n" % PROPS[which][0] + sf.paste(src, PROP)
    return sf.run(text, "pc9821_line_doubler", DEPTH, "line_doubler " + which)


def main():
    bad = 0
    proven = {}
    for which in ("safety", "overflow", "fit"):
        r = prove(which)
        ok = proven[which] = r["ok"]
        print("line_doubler %-8s %s: %s [%s]" % (which, PROPS[which][1], "PROVEN" if ok else "FAILED",
                                                 sf.fmt(r)))
        if not ok:
            print(r["log"][-3000:])
            bad += 1
    if "--selftest" in sys.argv:
        for which, a, b in PLANTS:
            if not proven[which]:
                print("  plant (%s) skipped: the unplanted proof already fails" % which)
                continue
            r = prove(which, (a, b))
            caught = not r["ok"]
            print("  plant (%s) %s: %s" % (which, "caught" if caught else "NOT caught", b.strip()[:70]))
            bad += not caught
        print("check_line_doubler_inv: selftest %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
