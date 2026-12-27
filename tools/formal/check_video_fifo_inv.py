#!/usr/bin/env python3
"""check_video_fifo_inv.py -- prove, by induction over the REAL pc9821_video_out crossing FIFO
(properties pasted into a copy; TV_EN 1, the 15 kHz path; DBL_EN 0 and the interlacer a stub, the
converters downstream of `f_*` being outside this proof), that the 15 kHz read pacing consumes the
source dot rate exactly and the FIFO's fill stays bounded forever.

The two clocks are one global step each: in every step a clk_vid edge happens or not (`f_v`, free)
and a clk_sys edge with the dot enable happens or not (`ce`, free). The rate assumption is the one
the PLL settings make exact (CLK_VIDEO = VCE15_DEN/VCE15_NUM x the dot clock, from the same 50 MHz
reference: tools/fit/profile_gen.py's VCE15 check): E = NUM x (clk_vid edges) - DEN x (writes) stays in
a window [0, K] of width K, K/DEN dots of phase wander (the dot enable's one-clk_sys jitter, at
most 63/75 dot at the 25 MHz clk_sys floor, plus one clk_vid and one dot of quantisation, needs
K >= 170). `vclk_15` is held high (the 15 kHz setting, the video PLL locked); `vid_rst` (the
flush), `dbl_on`, `vclk_31`, `prog_on` and the pixel data are free.

 pattern  Every 75 consecutive clk_vid edges carry exactly 32 read enables (`vce`), and over any
          n edges the count is within one of 32n/75 (75 x count + vacc == vacc0 + 32n, exact).
 fifo     Once primed, until the next flush: no underflow and no recentre ever fires (`fifo_ev`
          only marks a flush); every read takes an entry that was written (fill >= 1), not
          overwritten (fill <= 16), and whose value the read register `q` holds; and the level
          the reader sees stays inside [1, 12] forever: 75 x level + B2 - vacc is constant from
          the priming on (the level invariant; B2 is E plus the writes still in the
          synchroniser, so 75 x fill + E - vacc is constant too).

--selftest plants defects that must each make a proof FAIL; --k K sets the window width.

  python3 tools/formal/check_video_fifo_inv.py [--selftest] [--k K]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import smtbmc_formal as sf  # noqa: E402

VOUT = "src/pc9821/video/pc9821_video_out.sv"
DEPTH = 12
K_DEFAULT = 170

STUB = r"""
module pc9821_interlacer #(parameter bit POOL = 1'b0) (
	input clk, input ce, input prog, input [1:0] deflicker, input [3:0] h_off, input [3:0] v_off, input [3:0] r_in, input [3:0] g_in, input [3:0] b_in, input vs_in,
	input de_in, output ce_out, output [7:0] r_out, output [7:0] g_out, output [7:0] b_out,
	output hs_out, output vs_out, output de_out, output field, output prog_out,
	input pool_own, input pool_we, input [10:0] pool_waddr, input [26:0] pool_wdata,
	input [10:0] pool_raddr, output [26:0] pool_q
);
	assign {ce_out, r_out, g_out, b_out, hs_out, vs_out, de_out, field, prog_out, pool_q} = '0;
endmodule
"""

PROP = r"""
  // ---- check_video_fifo_inv.py (pasted into a copy; never in the tree) ----
  localparam integer F_K = %(K)d, F_CL = %(CL)d, F_CH = %(CH)d, F_DM = %(DM)d;
  always @* assume (vclk_15);
  // A step with neither edge changes nothing, so none is modelled (k-induction then sees edges).
  always @* assume (f_v || ce);
  // The rate window: E = NUM x clk_vid edges - DEN x writes, in [0, K].
  reg  [15:0] f_E;
  wire [15:0] f_En = f_E + (f_v ? 16'(VCE15_NUM) : 16'd0) - (ce ? 16'(VCE15_DEN) : 16'd0);
  always @* assume (f_E <= 16'(F_K));
  // Writes since the last clk_vid edge (d1) and in the interval before it (d2), and E + DEN x
  // those writes (B1, B2): E's value at those edges plus NUM per edge.
  reg  [4:0]  f_d1 = 5'd0, f_d2 = 5'd0;
  reg  [15:0] f_B1, f_B2;
  always @* if ($initstate) assume (f_B1 == f_E && f_B2 == f_E);
  reg  [1:0]  f_ve = 2'd0;
  always @(posedge clk_vid) begin
    f_E <= f_En;
    if (f_v) begin
      f_d1 <= {4'd0, ce};  f_d2 <= f_d1;
      f_B1 <= f_E + 16'(VCE15_NUM);  f_B2 <= f_B1 + 16'(VCE15_NUM);
      if (f_ve != 2'd2) f_ve <= f_ve + 2'd1;
    end else f_d1 <= f_d1 + {4'd0, ce};
  end
  // pattern: from a free anchor, n edges and c read enables: DEN c + vacc == vacc0 + NUM n.
  (* anyseq *) reg f_anc;
  reg  [6:0] f_n = 7'd0, f_c = 7'd0, f_a0 = 7'd0, f_az = 7'd0;
  wire [6:0] f_vacc_n = vce15 ? 7'(vsum - 8'(VCE15_DEN)) : vsum[6:0];
  always @(posedge clk_vid) begin
    if (f_anc) begin f_n <= 7'd0; f_c <= 7'd0; f_a0 <= f_v ? f_vacc_n : vacc; end
    else if (f_v && f_n != 7'(VCE15_DEN)) begin
      f_n <= f_n + 7'd1; f_c <= f_c + {6'd0, vce15}; f_az <= f_vacc_n;
    end
  end
  // fifo: the fill, and the level invariant's constant DEN x level + B2 - vacc, latched at the
  // priming edge (the next-state values: the priming edge does not read).
  wire [AW:0] f_fill = wptr - rptr;
  wire [AW:0] f_lvl_n = wbin_nx - rptr_n;
  wire [AW:0] wbin_nx = gray2bin(wg_s1);
  wire [15:0] f_lin = 16'(VCE15_DEN) * {11'd0, level} + f_B2 - {9'd0, vacc};
  reg  [15:0] f_C = 16'd0;
  always @(posedge clk_vid)
    if (f_v && !primed && primed_n)
      f_C <= 16'(VCE15_DEN) * {11'd0, f_lvl_n} + f_B1 + 16'(VCE15_NUM) - {9'd0, f_vacc_n};
  always @* begin
    // pattern
    assert (vacc < 7'(VCE15_DEN));
    assert (f_n <= 7'(VCE15_DEN) && f_c <= f_n && f_a0 < 7'(VCE15_DEN));
    if (f_n != 7'(VCE15_DEN)) assert (16'(VCE15_DEN) * {9'd0, f_c} + {9'd0, vacc} == {9'd0, f_a0} + 16'(VCE15_NUM) * {9'd0, f_n});
    if (f_n == 7'(VCE15_DEN)) assert (16'(VCE15_DEN) * {9'd0, f_c} + {9'd0, f_az} == {9'd0, f_a0} + 16'(VCE15_NUM) * {9'd0, f_n});
    if (f_n == 7'(VCE15_DEN)) assert (f_c == 7'(VCE15_NUM) && f_az == f_a0 && f_az < 7'(VCE15_DEN));
    // fifo: the crossing
    assert (wgray == bin2gray(wptr));
    assert (wptr - gray2bin(wg_s1) == f_d1);
    assert (gray2bin(wg_s1) - gray2bin(wg_s2) == f_d2);
    assert (f_E + 16'(VCE15_DEN) * {11'd0, f_d1} == f_B1);
    assert (f_E + 16'(VCE15_DEN) * ({11'd0, f_d1} + {11'd0, f_d2}) == f_B2);
    assert (f_B1 >= 16'(VCE15_NUM) || f_ve == 2'd0);
    assert (f_B2 >= 16'(2 * VCE15_NUM) || f_ve != 2'd2);
    assert (f_B1 <= 16'(F_K + VCE15_NUM) && f_B2 <= 16'(F_K + 2 * VCE15_NUM));
    if (f_ve != 2'd0) assert (lv_s1[3]);
    if (f_ve == 2'd2) assert (lv_s2[3]);
    assert (f_ve != 2'd3);
    if (f_ve != 2'd2) assert (!primed && wg_s2 == '0 && rptr == '0);
    if (f_ve == 2'd0) assert (wg_s1 == '0);
    assert (level == f_fill - f_d1 - f_d2);
    // fifo: the level invariant and what it buys
    if (primed) begin
      assert (f_C >= 16'(F_CL) && f_C <= 16'(F_CH));
      assert (f_lin == f_C);
      assert (level >= 5'd1 && level <= 5'(PRIME + PRIME / 2));
      assert (f_fill >= 5'd1 && f_fill <= 5'd15);
      assert (q == mem[rptr[AW-1:0]]);
      if (f_v && !flush) assert (!recentre && !(vce && level == '0));
    end else begin
      assert (level < 5'(PRIME + F_DM));
    end
    if (f_v && take) assert (f_fill >= 5'd1 && f_fill <= 5'd16 && q == mem[rptr[AW-1:0]]);
  end
"""

GATE_VID = "always @(posedge clk_vid) begin"
SYS = "always @(posedge clk_sys) begin"


def sources(k, plants=()):
    src = sf.module_text(VOUT, plants)
    src = sf.replace_once(src, "parameter bit     DBL_EN     = 1'b1", "parameter bit     DBL_EN     = 1'b0",
                          "DBL_EN")
    # yosys reads no `return` in a function: the same value through the function's name.
    src = sf.replace_once(src, "    return b ^ (b >> 1);", "    bin2gray = b ^ (b >> 1);", "bin2gray")
    src = sf.replace_once(src, "    return b;\n", "    gray2bin = b;\n", "gray2bin")
    if src.count(GATE_VID) < 4:
        sys.exit("expected the clk_vid blocks of pc9821_video_out")
    src = src.replace(GATE_VID, "always @(posedge clk_vid) if (f_v) begin")
    src = sf.replace_once(src, SYS, "always @(posedge clk_vid) begin", "clk_sys block")
    src = sf.replace_once(src, "  import pc9821_vclk_pkg::*;\n", "(* anyseq *) reg f_v;\n", "import")
    pkg = open(os.path.join(sf.REPO, "src/pc9821/video/pc9821_vclk_pkg.sv")).read()
    cl, ch = c_bounds(k)
    return pkg + "\nimport pc9821_vclk_pkg::*;\n" + sf.paste(src, PROP % {"K": k, "CL": cl, "CH": ch, "DM": (k + 32) // 75}) + STUB


def c_bounds(k):
    """The range of DEN x fill + E - vacc over the primed states (the level invariant's constant),
    from an explicit walk of the FIFO's control at the abstraction this proof uses (pointers
    relative to rptr, the two synchroniser stages, primed, vacc, E; every step a clk_vid edge or
    not, a write or not, a flush or not). The walk only picks the constants; the SAT proof checks
    that they are inductive and cover the priming."""
    num, den, prime, half = 32, 75, 8, 4
    start = [(0, 0, 0, 0, 0, e) for e in range(k + 1)]
    seen, todo, cs = set(start), list(start), set()
    while todo:
        a, b1, b2, p, vacc, e = todo.pop()
        if p:
            cs.add(den * a + e - vacc)
        for v in (0, 1):
            for c in (0, 1):
                for fl in ((0, 1) if v else (0,)):
                    en = e + num * v - den * c
                    if not 0 <= en <= k:
                        continue
                    na, nb1, nb2, np_, nv = a, b1, b2, p, vacc
                    if v:
                        vce = vacc + num >= den
                        rec = p and b2 > prime + half
                        d = b2 if fl else b2 - prime if rec else int(p and vce and b2 != 0)
                        np_ = 0 if fl else int(b2 >= prime) if not p else int(not (vce and b2 == 0))
                        na, nb1, nb2 = a - d, a - d, b1 - d
                        nv = vacc + num - den if vce else vacc + num
                    na += c
                    st = (na, nb1, nb2, np_, nv, en)
                    if st not in seen and -16 <= na <= 32:
                        seen.add(st)
                        todo.append(st)
    return min(cs), max(cs)


PLANTS = [
    # the 15 kHz enable one read in 76, not 75: the fill drifts
    ("wire vce15 = vsum >= ($clog2(VCE15_DEN)+1)'(VCE15_DEN);",
     "wire vce15 = vsum >= ($clog2(VCE15_DEN)+1)'(VCE15_DEN + 1);"),
    # one synchroniser stage: a read can meet an entry still being written
    ("wire [AW:0] wbin  = gray2bin(wg_s2);", "wire [AW:0] wbin  = gray2bin(wg_s1) + 1'd1;"),
    # binary, not Gray, across the crossing
    ("wgray <= bin2gray(wptr + 1'd1);", "wgray <= wptr + 1'd1;"),
    # primed at a shallower level
    ("(!primed) ? (level >= (AW+1)'(PRIME)) :", "(!primed) ? (level >= (AW+1)'(2)) :"),
]


def prove(k=K_DEFAULT, plant=None):
    return sf.run(sources(k, [plant] if plant else []), "pc9821_video_out", DEPTH, "video_fifo")


def main():
    k = K_DEFAULT
    if "--k" in sys.argv:
        k = int(sys.argv[sys.argv.index("--k") + 1])
    r = prove(k)
    print("video_out 15 kHz: 32 reads per 75 clk_vid; once primed the FIFO level stays in [1, 12], "
          "no underflow/recentre/overwrite, K = %d: %s [%s]" % (k,
                                                            "PROVEN" if r["ok"] else "FAILED",
                                                            sf.fmt(r)))
    bad = 0 if r["ok"] else 1
    if not r["ok"]:
        print("\n".join("    failed: " + a for a in r["failed"]) or r["log"][-3000:])
    if "--selftest" in sys.argv:
        for p in PLANTS:
            pr = prove(k, p)
            caught = not pr["ok"]
            print("  plant %s: %s" % ("caught" if caught else "NOT caught", p[1].strip()[:70]))
            bad += not caught
        print("check_video_fifo_inv: selftest %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
