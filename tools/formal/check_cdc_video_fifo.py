#!/usr/bin/env python3
"""check_cdc_video_fifo.py -- prove the clk_sys -> clk_vid dot FIFO of the REAL
pc9821_video_out (docs/dev/clock-domains.md V1/V2) with both clocks free (tools/formal/cdc_formal.py: any
ratio, simultaneous edges, a metastable first stage resolving each Gray bit either way), by
k-induction from the power-up state.

  G0  every value the first stage wg_s1 loads is a code wgray held (the one before the sampling
      edge or the one before that), never a mix of two: the Gray code's one-bit steps.
  G1  wgray == bin2gray(wptr), and wgray changes at most one bit per step (one per write).
  G2  the synchronised pointers (gray2bin of wg_s1, wg_s2) are each a value wptr held at their
      sampling edge or one write before it, so at most 1 and 3 writes behind wptr.
  E1  the reader's level (wbin - rptr) never exceeds the true occupancy (wptr - rptr): a word is
      never read before it is written (empty is never wrong).
  D1  every word taken (`take`) is exactly the next word written after the last one taken:
      none lost, duplicated or stale (each written word carries its sequence number; the FIFO
      never looks at the data, so by data independence this covers every data stream).
  D2  rptr only moves forward, never past the synchronised write pointer, and moves by other
      than one take only on a flush or a re-centre (the cases fifo_ev reports).
  F1  the true occupancy exceeds the 16-entry depth only while a re-centre is due, by one word,
      the oldest, which that re-centre skips (full is never wrong: no word the reader will take
      is overwritten); the level is at most 9 unprimed and 14 primed.

D1, D2, E1, F1 and G2 rest on the one rate fact the FIFO has no back-pressure for: at most one
write between two clk_vid edges (the write side is the dot clock, at most 25.2 MHz; CLK_VIDEO is
twice the dot clock, or 75/32 of the 24 kHz one in the 15 kHz setting, docs/dev/clock-domains.md). The
read enable's form (every other clock, or 32 of 75) and vid_rst/vclk_15/vclk_31/dbl_on are free,
so the 15 kHz pattern, every mode switch and every relock flush are traces of the proof. G0 and G1
are proven a second time with no rate assumption at all (any write rate).

The proof is k-induction of depth DEPTH (4 steps) after a 4-step base case from the power-up
values, with DBL_EN = 0 (the line doubler and the interlacer are port stubs: neither feeds back).

  python3 tools/formal/check_cdc_video_fifo.py [--selftest] [--any-rate]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cdc_formal as cf  # noqa: E402

VOUT = "src/pc9821/video/pc9821_video_out.sv"
PKG = "src/pc9821/video/pc9821_vclk_pkg.sv"
STUBS = [("src/pc9821/video/pc9821_interlacer.sv", "pc9821_interlacer"),
         ("src/pc9821/video/pc9821_line_doubler.sv", "pc9821_line_doubler")]
DEPTH = int(os.environ.get("CDC_DEPTH", "4"))

META_DECL = "reg  [AW:0]   wgray = '0;\n"
META_SYNC = "    wg_s1 <= wgray;\n"

PROPS = r"""
  // ---- check_cdc_video_fifo.py (pasted into a copy; never in the tree) ----
  always @($global_clock) fv_wgray_prev <= wgray;
  reg [7:0]  fv_wabs = 8'd0, fv_rabs = 8'd0, fv_wabs_vid = 8'd0, fv_wabs_vid2 = 8'd0;
  reg [15:0] fv_written = 16'd0;
  always @(posedge clk_sys) if (ce) begin
    fv_wabs <= fv_wabs + 8'd1;
    fv_written[wptr[AW-1:0]] <= 1'b1;
  end
  always @(posedge clk_vid) begin
    fv_rabs     <= fv_rabs + {3'd0, rptr_n - rptr};
    fv_wabs_vid <= fv_wabs;
    fv_wabs_vid2 <= fv_wabs_vid;
  end
  // data independence: each written word carries its own sequence number
  always @* assume ({vs_in, hs_in, de_in, r_in, g_in} == 19'd0 && b_in == fv_wabs);
`ifdef FV_RATE
  // the write side's dot rate: at most one write between two clk_vid edges
  always @* assume ((fv_wabs - fv_wabs_vid) <= 8'd1);
`endif
  wire [AW:0] fv_wb1 = gray2bin(wg_s1);
  wire [AW:0] fv_d   = wgray ^ fv_wgray_prev;
  // G0: what the first stage loaded is a code wgray held (never a mix of two codes)
  reg fv_s1_ok = 1'b1;
  wire [AW:0] fv_s1_d = wgray ^ (fv_meta & (wgray ^ fv_wgray_prev));
  always @(posedge clk_vid) fv_s1_ok <= (fv_s1_d == wgray) || (fv_s1_d == fv_wgray_prev);
  always @* begin
    // G1
    assert (wgray == bin2gray(wptr));
    assert ((fv_d & (fv_d - 1'd1)) == '0);
    assert (fv_s1_ok);
    assert (wptr == fv_wabs[AW:0]);
    assert (rptr == fv_rabs[AW:0]);
    assert (vacc < VCE15_DEN);
  end
`ifdef FV_RATE
  always @* begin
    // G2, and its support: each stage holds the pointer of its sampling edge or the one before
    assert ((fv_wabs_vid - fv_wabs_vid2) <= 8'd1);
    assert ((fv_wabs_vid[AW:0] - fv_wb1) <= (AW+1)'(1));
    assert ((fv_wabs_vid2[AW:0] - wbin) <= (AW+1)'(1));
    assert ((wptr - fv_wb1) <= (AW+1)'(FV_W1));
    assert ((fv_wb1 - wbin) <= (AW+1)'(FV_W1));
    assert ((wptr - wbin) <= (AW+1)'(FV_W2));
    // E1
    assert (level <= wptr - rptr);
    // D2
    assert ((rptr_n - rptr) <= level);
    if (primed && !flush && !recentre) assert ((rptr_n - rptr) == {{AW{1'b0}}, take});
  end
  // F1, D1 and their inductive support: every slot holds the sequence number of its last write,
  // the live window [rabs, wabs) is written, and q is the word at rptr.
  always @* begin
    assert ((fv_wabs - fv_rabs) <= 8'd16 || recentre);
    assert ((fv_wabs - fv_rabs) <= 8'd17);
    assert ((fv_wabs - fv_rabs) == {3'd0, wptr - rptr});
    if (!primed) assert (level <= (AW+1)'(FV_UNPRIMED));
    if (primed) assert (level <= (AW+1)'(FV_PRIMED));
    if (primed && level != '0) assert (q[7:0] == fv_rabs);
    if (take) assert (q[7:0] == fv_rabs);
    if (fv_wabs != fv_rabs) assert (fv_written[rptr[AW-1:0]]);
  end
  for (genvar s = 0; s < 16; s++) begin : fv_slot
    always @* begin
      if (fv_written[s]) assert (mem[s][7:0] == fv_wabs - 8'd1 - {4'd0, wptr[AW-1:0] - 4'd1 - 4'(s)});
      if ({4'd0, 4'(s) - rptr[AW-1:0]} < (fv_wabs - fv_rabs)) assert (fv_written[s]);
    end
  end
`endif
"""

HARNESS = r"""
module fv_top;
  (* anyseq *) reg clk_sys, clk_vid, ce, dbl_on, vclk_31, vclk_15, vid_rst, hs_in, vs_in, de_in;
  (* anyseq *) reg [7:0] r_in, g_in, b_in;
  pc9821_video_out #(.DBL_EN(1'b0), .TV_EN(1'b1)) dut (
    .clk_sys(clk_sys), .ce(ce), .r_in(r_in), .g_in(g_in), .b_in(b_in), .hs_in(hs_in), .vs_in(vs_in),
    .de_in(de_in), .dbl_on(dbl_on), .clk_vid(clk_vid), .vclk_31(vclk_31), .vclk_15(vclk_15),
    .vid_rst(vid_rst), .clk_video(), .ce_out(), .r_out(), .g_out(), .b_out(), .hs_out(), .vs_out(),
    .de_out(), .dbl_active(), .il_active(), .il_field(), .vmode_31(), .fifo_ev());
endmodule
"""


def texts(rate=True, w1=2, w2=3):
    v = cf.read(VOUT)
    v = cf.edit(v, META_DECL, META_DECL + "(* anyseq *) reg [AW:0] fv_meta;\nreg [AW:0] fv_wgray_prev = '0;\n", VOUT)
    v = cf.edit(v, META_SYNC, "    wg_s1 <= wgray ^ (fv_meta & (wgray ^ fv_wgray_prev));\n", VOUT)
    # yosys's parser takes a package import at file scope but not as a module item
    imp = "import pc9821_vclk_pkg::*;\n"
    v = imp + cf.edit(v, imp, "", VOUT)
    # ... nor a function's `return`: the assignment to the function name it means
    v = cf.edit(v, "    return b ^ (b >> 1);", "    bin2gray = b ^ (b >> 1);", VOUT)
    v = cf.edit(v, "    return b;\n  endfunction", "    gray2bin = b;\n  endfunction", VOUT)
    hdr = "`define FV_RATE\n" if rate else ""
    hdr += "`define FV_W1 %d\n`define FV_W2 %d\n`define FV_UNPRIMED 9\n`define FV_PRIMED 14\n" % (w1, w2)
    v = cf.before_endmodule(v, PROPS.replace("FV_W1", "`FV_W1").replace("FV_W2", "`FV_W2").replace("FV_UNPRIMED", "`FV_UNPRIMED").replace("FV_PRIMED", "`FV_PRIMED"))
    stubs = "".join(cf.port_stub(rel, name) for rel, name in STUBS)
    return {"pkg": cf.read(PKG), "vout": hdr + v, "stubs": stubs, "top": HARNESS}


# Realistic defects of the class: a binary pointer across the crossing, a pointer published
# before its word, a re-centre with the wrong sign, a re-centre too late to stop an
# overrun, a reader that takes on an empty FIFO, and a read port one word behind.
PLANTS = [
    ("binary pointer crosses (no Gray code)", "vout",
     "      wgray <= bin2gray(wptr + 1'd1);", "      wgray <= wptr + 1'd1;"),
    ("pointer published a word ahead of its data", "vout",
     "      wgray <= bin2gray(wptr + 1'd1);", "      wgray <= bin2gray(wptr + 2'd2);"),
    ("re-centre with the wrong sign (wbin + PRIME)", "vout",
     "recentre ? wbin - (AW+1)'(PRIME) :", "recentre ? wbin + (AW+1)'(PRIME) :"),
    ("re-centre only above 15", "vout",
     "(level > (AW+1)'(PRIME + PRIME / 2))", "(level > (AW+1)'(PRIME + PRIME - 1))"),
    ("take without the level test", "vout",
     "wire        take  = primed & vce & (level != '0);", "wire        take  = primed & vce;"),
    ("q read from rptr, not rptr_n", "vout",
     "    q      <= mem[rptr_n[AW-1:0]];", "    q      <= mem[rptr[AW-1:0]];"),
]


def prove(rate=True, plant=None):
    t = texts(rate)
    if plant:
        t = cf.plant(t, plant[1:])
    return cf.prove(t, "fv_top", DEPTH, keep=os.path.join(cf.REPO, ".build", "cdc_video_fifo", "cex.vcd"))


def main():
    proofs = [("video FIFO G0/G1, any write rate", lambda: prove(False))]
    if "--any-rate" not in sys.argv:
        proofs.append(("video FIFO G0-G2, E1, D1, D2, F1, <= 1 write per clk_vid edge", lambda: prove(True)))
    plants = [(p[0], (lambda p=p: prove(True, p))) for p in PLANTS]
    sys.exit(cf.run_main("check_cdc_video_fifo", proofs, plants, sys.argv))


if __name__ == "__main__":
    main()
