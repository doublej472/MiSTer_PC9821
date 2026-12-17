#!/usr/bin/env python3
"""check_interlacer_ring.py -- prove, by induction over the REAL pc9821_interlacer (properties and
a source raster pasted into a copy; the 43-line ring kept as an SMT array), that the ring never
hands the reader a pixel the writer has not stored, nor one it has already overwritten, and that
the output field parity alternates.

The source is the CRTC's 24 kHz raster as pc9821_crtc builds it from a SYNC block, after the
crossing FIFO (one source dot per `vce`, the 32-of-75 pattern pc9821_video_out reads with, as
tools/formal/check_video_fifo_inv.py proves): HT x VT dots a frame (HT = 8 x C/R, VT lines), DE on dots
0..HA-1 of lines 0..VA-1, and of lines VA..NV-1 while the graphics window is on (free per dot),
VSYNC low on free dots after the last DE (at least one a frame), and nothing else. The geometry is
constant per run and chosen freely inside the envelope a --raster names:

  nominal   HT 848, VT 440, HA 640, VA 400 (the BIOS 24 kHz SYNC, NP2kai defsyncm24, the raster the
            converter is built for); NV, the window, VSYNC placement, the 75-clock phase free.
  retimed   HA 640, VA 400; HT any multiple of 8 in 720..896 and VT any of 401..575 (crtc_x /
            crtc_y's clamps): the same picture with other porches.
  legal     every geometry crtc_x/crtc_y/crtc_hact/crtc_vact can produce at 24 kHz.

Before a free moment `go` every input is free (the interlacer's state when the 15 kHz output is
selected is any it can reach); from `go` the raster runs from any position. The claims hold for
every field read after the first frame start (`ev` at a frame's first DE) after `go`:

 ring     every picture read (`ph == 0 && pic_now`) is in a field begun after the latest `ev`, and
          its count R since that field's VSYNC is below the writes W since `ev` (the sample was
          stored) and W <= R + DEPTH (it was not overwritten): the r-th pixel of a field is the
          r-th stored pixel of the newest source frame.
 parity   a field reads the lines of the other parity: `f_now != wpar` at every picture read.
 alternate every output VSYNC (o_vs falling) carries the other `field` value than the last one
          (from power-up, every input free before `go`).

The induction runs in layers (LAYERS below): each lemma (structure, sync, source, output, writer,
reader) and each claim is its own yosys-smtbmc run at depth 2, the lemmas it lists assumed and
itself asserted; the dependency order has no cycle, so every assumed lemma is proven on its own.
The lemmas are closed forms: the output position is the ev position plus T clk (mod the 1 749 000
clk of two fields), 75 (D - 1) + vacc = vacc_ev + 32 T for the D dots since ev, the writes W a
function of the source position, the reads R one of the output position.

`nominal` must PROVE; `retimed` and `legal` report what holds (the design note in
docs/dev/video-clock.md: a raster other than 848 x 440 gives a wrong picture).

--selftest plants defects that must each make the nominal proof FAIL (by a lemma or the claim);
--prop a,b runs only those layers; --sat uses yosys' own SAT instead of yosys-smtbmc.

  python3 tools/formal/check_interlacer_ring.py [--raster nominal|retimed|legal] [--ht LO,HI] [--vt LO,HI]
                                         [--prop L,..] [--selftest]

--ht / --vt narrow (or widen) the chosen envelope's line length (dots) or frame height (lines).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import smtbmc_formal as sf  # noqa: E402

INTERLACER = "src/pc9821/video/pc9821_interlacer.sv"
DEPTH = 2
TIMEOUT = 3600

RASTERS = {
    #           HT lo, hi    HA lo, hi    VT lo, hi    VA lo, hi
    "nominal": ((848, 848), (640, 640), (440, 440), (400, 400)),
    "retimed": ((720, 896), (640, 640), (401, 575), (400, 400)),
    "legal":   ((720, 896), (16, 888), (400, 575), (1, 574)),
}

PROP = r"""
  // ---- check_interlacer_ring.py (pasted into a copy; never in the tree) ----
  localparam integer F_HT0 = %(HT0)d, F_HT1 = %(HT1)d, F_HA0 = %(HA0)d, F_HA1 = %(HA1)d;
  localparam integer F_VT0 = %(VT0)d, F_VT1 = %(VT1)d, F_VA0 = %(VA0)d, F_VA1 = %(VA1)d;
  localparam integer F_FR  = 4 * ((LINE_LAST + 1) * (LN_LAST + 1) + (L277_LAST - LINE_LAST) + (L555_LAST - LINE_LAST));
  localparam integer F_PIX = PIC_W * PIC_LINES;
  // The source geometry, constant per run.
%(DECL)s  always @* begin
    assume (f_HT >= 10'(F_HT0) && f_HT <= 10'(F_HT1) && f_HT[2:0] == 3'd0);
    assume (f_HA >= 10'(F_HA0) && f_HA <= 10'(F_HA1) && f_HA <= f_HT - 10'd8 && f_HA[2:0] == 3'd0);
    assume (f_VT >= 10'(F_VT0) && f_VT <= 10'(F_VT1));
    assume (f_VA >= 10'(F_VA0) && f_VA <= 10'(F_VA1) && f_VA < f_VT);
    assume (f_NV >= f_VA && f_NV < f_VT);
  end
  // The dot enable: pc9821_video_out's 15 kHz read pattern.
  reg  [6:0] f_vacc;
  wire [7:0] f_vsum = {1'b0, f_vacc} + 8'd32;
  wire       f_vce  = f_vsum >= 8'd75;
  wire [6:0] f_vacc_n = f_vce ? 7'(f_vsum - 8'd75) : f_vsum[6:0];
  // Before go every input is free; from go the raster drives them.
  (* anyseq *) reg f_go_in, f_gx, f_vsx;
  reg f_go = 1'b0;
  reg [9:0] f_h, f_v;
  wire f_atend = (f_v == 10'd0) && (f_h == 10'd0);
  wire f_hend  = (f_h == f_HT - 10'd1);
  wire f_last  = f_hend && (f_v == f_VT - 10'd1);
  wire f_de    = (f_h < f_HA) && ((f_v < f_VA) || ((f_v < f_NV) && f_gx));
  wire f_vswin = (f_v > f_NV - 10'd1) || ((f_v == f_NV - 10'd1) && (f_h >= f_HA));
  wire f_vsl   = f_vsx && f_vswin;
  reg  f_vsf = 1'b0;
  always @* if (f_go) begin
    assume (ce == f_vce);
    assume (de_in == f_de);
    assume (vs_in == !f_vsl);
    if (ce && f_last) assume (f_vsf || f_vsl);
  end
  always @* if ($initstate) assume (f_h < f_HT && f_v < f_VT && f_vacc < 7'd75);
  always @(posedge clk) begin
    f_vacc <= f_vacc_n;
    f_go   <= f_go | f_go_in;
    if (f_go && ce) begin
      f_h   <= f_hend ? 10'd0 : f_h + 10'd1;
      f_v   <= f_hend ? (f_last ? 10'd0 : f_v + 10'd1) : f_v;
      f_vsf <= f_last ? 1'b0 : (f_vsf | f_vsl);
    end
  end
  // Since the latest ev: started (it fell on a frame's first dot after go), its field flag, clk,
  // the accumulator after it, writes, VSYNC dots, and whether a VSYNC read began a field.
  reg        f_st = 1'b0, f_fp = 1'b0, f_vsev = 1'b0, f_fr = 1'b0;
  reg [20:0] f_T = '0;
  reg [6:0]  f_va = '0;
  reg [19:0] f_W = '0;
  reg [17:0] f_R = '0;
  reg [4:0]  f_Wq = '0;
  reg [3:0]  f_Rq = '0;   // ring wraps since ev / since the field's VSYNC
  always @(posedge clk) begin
    if (ev) begin
      f_st <= f_go && f_atend;  f_fp <= f_now;  f_T <= '0;  f_va <= f_vacc_n;
      f_W <= {19'd0, we};  f_Wq <= '0;  f_vsev <= 1'b0;  f_fr <= 1'b0;
    end else begin
      if (!(&f_T)) f_T <= f_T + 1'd1;
      f_W <= f_W + {19'd0, we};
      if (we && waddr == AW'(DEPTH - 1)) f_Wq <= f_Wq + 5'd1;
      if (ce && !vs_in) f_vsev <= 1'b1;
      if (ph == 2'd0 && vs_now) f_fr <= 1'b1;
    end
    if (ph == 2'd0) begin
      f_R  <= vs_now ? '0 : pic_now ? f_R + 1'd1 : f_R;
      f_Rq <= vs_now ? '0 : (pic_now && raddr == AW'(DEPTH - 1)) ? f_Rq + 4'd1 : f_Rq;
    end
  end
  // Field alternation, from power-up.
  reg f_lf = 1'b0, f_hv = 1'b0, f_jp = 1'b0;
  always @(posedge clk) begin
    if (ph == 2'd0 && vs_now && o_vs) begin f_lf <= f_now; f_hv <= 1'b1; end
    f_jp <= ev ? 1'b1 : (ph == 2'd0) ? 1'b0 : f_jp;
  end

  // Closed forms.
  function automatic [31:0] f_O(input [9:0] l, input [9:0] p, input [1:0] q);
    f_O = 32'(4 * (LINE_LAST + 1)) * l + ((l > F1_LN - 10'd1) ? 32'(4 * (L277_LAST - LINE_LAST)) : 32'd0)
        + ((l > 10'd555) ? 32'(4 * (L555_LAST - LINE_LAST)) : 32'd0) + 32'd4 * p + q;
  endfunction
  wire [31:0] f_Oev  = f_fp ? f_O(EV1_LN, EV1_PX, EV_PH) : f_O(EV0_LN, EV0_PX, EV_PH);
  wire [31:0] f_Osum = f_Oev + f_T;
  wire [31:0] f_Onow = f_O(ln, lp, ph);
  wire [31:0] f_Fnext = f_fp ? 32'(F_FR) : f_O(F1_LN, F1_PX, 2'd0);
  wire [9:0]  f_ve   = f_atend ? f_VT : f_v;
  wire [31:0] f_D    = {22'd0, f_ve} * {22'd0, f_HT} + {22'd0, f_h};
  function automatic [31:0] f_nl(input [9:0] v, input p);
    f_nl = p ? {23'd0, v[9:1]} : 32'({1'b0, v} + 11'd1) >> 1;
  endfunction
  wire [31:0] f_hmin = (f_h < f_HA) ? {22'd0, f_h} : {22'd0, f_HA};
  wire [31:0] f_Wcl  = {22'd0, f_HA} * f_nl(f_ve, f_fp) + ((f_ve[0] == f_fp) ? f_hmin : 32'd0);
  wire [31:0] f_WVA  = {22'd0, f_HA} * f_nl(f_VA, f_fp);
  wire [9:0]  f_fl   = f_now ? ln - F1_LN : ln;
  wire [31:0] f_cols = (lp < ACT_PX0) ? 32'd0 : (lp >= ACT_PX1) ? 32'(PIC_W)
                     : {22'd0, lp - ACT_PX0} + ((ph != 2'd0) ? 32'd1 : 32'd0);
  wire [31:0] f_Rcl  = ((f_Onow == 32'd0) || (f_Onow == f_O(F1_LN, F1_PX, 2'd0))) ? 32'(F_PIX)
                     : (f_fl < PIC_LN0) ? 32'd0 : (f_fl >= PIC_LN0 + PIC_LINES) ? 32'(F_PIX)
                     : 32'(PIC_W) * {22'd0, f_fl - PIC_LN0} + f_cols;
  wire        f_rd   = (ph == 2'd0) && pic_now;
%(CHECKS)s"""

# The invariants, in layers. Each layer is proven by its own induction with the layers it names
# assumed (each of those proven on its own first), so a lemma never assumes itself. `KW` is
# `assert` in the layer being proven and `assume` where it is a proven lemma.
LAYERS = {
    "structure": ([], """
    KW (ln <= LN_LAST && lp <= last_px);
    KW (f_vacc < 7'd75);
    KW (f_h < f_HT && f_v < f_VT);
    KW (waddr < AW'(DEPTH) && raddr < AW'(DEPTH));
    if (f_atend) KW (!f_vsf);
    if (!f_go) KW (!f_st);
    if (f_hv && !(ph == 2'd0 && vs_now && o_vs)) KW (f_lf == f_now);
    if (f_jp) KW (((ln == EV0_LN && lp - EV0_PX == {9'd0, ph == 2'd0})
                  || (ln == EV1_LN && lp - EV1_PX == {9'd0, ph == 2'd0})) && !vs_now);
    if (ph != 2'd0 && !f_jp) KW (o_vs == !vs_now);
"""),
    "alternate": (["structure"], """
    if (f_hv && ph == 2'd0 && vs_now && o_vs) KW (f_now != f_lf);
"""),
    "sync": (["structure"], """
    if (f_st) begin
      KW (wpar == f_fp);
      KW (armed == f_vsev);
      if (f_vsev) KW (f_vswin || f_atend);
      if (f_atend) KW (f_vsev);
      if (!f_atend) KW (f_vsf == f_vsev);
      if (f_h == 10'd0) KW (!de_q);
    end
"""),
    "source": (["structure", "sync"], """
    if (f_st) begin
      KW (f_D >= 32'd1);
      KW (32'd75 * (f_D - 32'd1) + {25'd0, f_vacc} == {25'd0, f_va} + 32'd32 * {11'd0, f_T});
    end
"""),
    "output": (["structure", "sync", "source"], """
    if (f_st) begin
      KW (f_T < 21'(F_FR));
      KW (f_Onow == ((f_Osum >= 32'(F_FR)) ? f_Osum - 32'(F_FR) : f_Osum));
    end
"""),
    "writer": (["structure", "sync", "source"], """
    if (f_st) begin
      KW ({12'd0, f_W} == {17'd0, waddr} + 32'(DEPTH) * {27'd0, f_Wq});
      KW (f_Wq <= 5'd19);
      if ((f_ve < f_VA) || (f_ve == f_VA && f_h == 10'd0)) begin
        KW ({12'd0, f_W} == f_Wcl);
        if (f_h != 10'd0) KW (ypar == f_ve[0] && de_q == (f_h - 10'd1 < f_HA));
        else KW (ypar == !f_ve[0]);
      end else begin
        KW ({12'd0, f_W} >= f_WVA);
        KW ({12'd0, f_W} <= f_WVA + {22'd0, f_HA} * {22'd0, f_ve - f_VA} + f_hmin);
        if (de_q) KW (f_h - 10'd1 < f_HA);
      end
    end
"""),
    "reader": (["structure", "sync", "source", "output"], """
    KW ({14'd0, f_R} == {17'd0, raddr} + 32'(DEPTH) * {28'd0, f_Rq});
    KW (f_Rq <= 4'd4);
    KW ({14'd0, f_R} <= f_Rcl);
    if (f_st) begin
      KW (f_fr == (f_T >= f_Fnext - f_Oev + 32'd1));
      if (f_fr) KW ({14'd0, f_R} == f_Rcl);
    end
"""),
    "ring": (["structure", "sync", "source", "output", "writer", "reader"], """
    if (f_st && f_rd) KW (f_fr && ({14'd0, f_R} < {12'd0, f_W}) && ({12'd0, f_W} <= {14'd0, f_R} + 32'(DEPTH)));
"""),
    "parity": (["structure", "sync", "source", "output", "reader"], """
    if (f_st && f_rd) KW (f_fr && f_now != wpar);
"""),
}
LEMMAS = ("structure", "sync", "source", "output", "writer", "reader")
CLAIMS = ("ring", "parity", "alternate")


def checks(which):
    out = ["  always @* begin"]
    for lay in LAYERS[which][0]:
        out.append("    // lemma %s (proven by its own run)" % lay + LAYERS[lay][1].replace("KW (", "assume ("))
    out.append("    // proven here: %s" % which + LAYERS[which][1].replace("KW (", "assert ("))
    out.append("  end\n")
    return "\n".join(out)


PLANTS = [
    # a 42-line ring (docs/dev/video-clock.md: no margin)
    ("ring", "localparam integer NLINES = 43;", "localparam integer NLINES = 42;"),
    # the output re-phased 8 lines later: the field's reads overtake the writer
    ("ring", "localparam [9:0] EV0_LN = 10'd262", "localparam [9:0] EV0_LN = 10'd270"),
    # the writer not restarted by a frame's first DE
    ("ring", "wire [AW-1:0] wa = ev ? '0 : waddr;", "wire [AW-1:0] wa = waddr;"),
    # the wrong source parity stored
    ("parity", "wire wpar_n  = ev ? f_now : wpar;", "wire wpar_n  = ev ? ~f_now : wpar;"),
    # the second field never flagged
    ("alternate", "wire f_now  = (ln > F1_LN) || (ln == F1_LN && lp >= F1_PX);",
     "wire f_now  = (ln > LN_LAST) || (ln == F1_LN && lp >= F1_PX);"),
]


RAM_DROP = [
    "\tif (we) mem_lo[wa] <= b_in[1:0];\n",
    "\tif (ph == 2'd0) q_lo <= mem_lo[raddr];\n",
    "\t\tif (we) mem_hi[wa] <= {r_in, g_in, b_in[3:2]};\n",
    "\t\tif (ph == 2'd0) mq <= mem_hi[raddr];\n",
]
PKG = "src/pc9821/video/pc9821_vclk_pkg.sv"


def sources(raster, which, plants=()):
    (ht0, ht1), (ha0, ha1), (vt0, vt1), (va0, va1) = RASTERS[raster]
    # The ring's data never reaches a property: its RAMs are stubbed (the addresses stay). The
    # module as instanced without POOL (the flat ring); the address logic is the same with it.
    src = sf.module_text(INTERLACER, plants, drop=RAM_DROP)
    decl = ""
    for nm, (lo, hi) in (("f_HT", (ht0, ht1)), ("f_HA", (ha0, ha1)), ("f_VT", (vt0, vt1)),
                         ("f_VA", (va0, va1)), ("f_NV", (None, 0))):
        # a one-value range is a constant, so the solver multiplies by constants
        decl += ("  wire [9:0] %s = 10'd%d;\n" % (nm, lo) if lo == hi else
                 "  (* anyconst *) reg [9:0] %s;\n" % nm)
    prop = PROP % {"CHECKS": checks(which), "DECL": decl, "HT0": ht0, "HT1": ht1, "HA0": ha0, "HA1": ha1,
                   "VT0": vt0, "VT1": vt1, "VA0": va0, "VA1": va1}
    pkg = open(os.path.join(sf.REPO, PKG)).read()
    # yosys takes the package import at file scope only
    src = sf.replace_once(src, "import pc9821_vclk_pkg::*;\n", "", "import")
    return pkg + "\nimport pc9821_vclk_pkg::*;\n" + sf.paste(src, prop, "pc9821_interlacer")


def prove(raster, which, plant=None):
    text = sources(raster, which, [plant] if plant else [])
    if "--sat" in sys.argv:
        return sf.run_sat(text, "pc9821_interlacer", DEPTH, "interlacer %s %s" % (raster, which))
    return sf.run(text, "pc9821_interlacer", DEPTH, "interlacer %s %s" % (raster, which),
                  timeout=TIMEOUT)


CEX = ["f_HT", "f_HA", "f_VT", "f_VA", "f_NV", "f_fp", "f_T", "f_v", "f_h", "f_W", "f_R", "ln",
       "lp", "ph", "f_fr", "wpar", "f_vacc"]


def cex(res):
    v = sf.vcd_values(res["vcd"], CEX)
    n = len(v.get("ln", []))
    return "\n".join("    step %d: " % i + " ".join("%s=%d" % (k, v[k][i]) for k in CEX if k in v)
                     for i in range(n))


def main():
    raster = "nominal"
    if "--raster" in sys.argv:
        raster = sys.argv[sys.argv.index("--raster") + 1]
    for opt, i in (("--ht", 0), ("--vt", 2)):
        if opt in sys.argv:
            lo, hi = (int(x) for x in sys.argv[sys.argv.index(opt) + 1].split(","))
            env = list(RASTERS[raster])
            env[i] = (lo, hi)
            raster = raster + " %s %d..%d" % (opt[2:].upper(), lo, hi)
            RASTERS[raster] = tuple(env)
    layers = LEMMAS + CLAIMS
    if "--prop" in sys.argv:
        layers = tuple(sys.argv[sys.argv.index("--prop") + 1].split(","))
    bad = 0
    for which in layers:
        r = prove(raster, which)
        kind = "lemma" if which in LEMMAS else "claim"
        print("interlacer %s %s %-9s: %s [%s]" % (raster, kind, which,
                                                  "PROVEN" if r["ok"] else r["step"], sf.fmt(r)))
        if not r["ok"]:
            print("\n".join("    failed: " + a for a in r["failed"]))
            print(cex(r) if r["vcd"] else r["log"][-1500:])
            bad += not raster.startswith(("retimed", "legal"))
    if "--selftest" in sys.argv:
        for which, a, b in PLANTS:
            caught = False
            for lay in LAYERS[which][0] + [which]:
                if not prove("nominal", lay, (a, b))["ok"]:
                    caught = lay
                    break
            print("  plant (%s) %s: %s" % (which, ("caught by " + caught) if caught else "NOT caught",
                                          b.strip()[:70]))
            bad += not caught
        print("check_interlacer_ring: selftest %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
