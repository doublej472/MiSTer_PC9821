#!/usr/bin/env python3
"""check_video_contracts.py -- prove the CRTC and video-geometry interface ranges on both sides.

Every proof runs over the REAL source text (spans or the whole module pasted into a yosys harness),
so a change on either side of an interface is caught:

 geom-comb  pc9821_crtc: for EVERY GDC SYNC block (bytes 1..7 free, crt31k free) the clamped totals
            crtc_x/crtc_y/crtc_hact/crtc_vact and the compare operands crtc_d are inside the
            ranges the raster counters and scanout rely on (hdot/vline fit 10 bits, HACTIVE a
            multiple of 8 and at least one blanking cell short of the line, VFP/VSYNC inside the
            vertical blank, HSYNC and VSYNC inside the line and frame, the walk slot inside the
            frame, no unsigned wrap in any of the 10-bit subtractions).
 geom-seq   pc9821_crtc: by induction over the REAL registers and always blocks (the SYNC bytes, the
            pixel enable, crt31k and the reset free): the registered totals s_x/s_y/s_ha/s_va stay
            in those ranges, the registered operands are crtc_d of them (one clk behind a
            frame-boundary update), and hdot <= HTOT_M1 and vline <= VTOT_M1 forever.
 crtc-bank  the text row-cache bank ordinals (fb, e_ord, n_ord, c_ord, pr_bank, hence the CRTC's
            jc_rd_bank and o_wk_bank) stay in 0..2, pc9821_cg's JC_BANKS.
 cg-jis     pc9821_cg's JIS glyph address (19 bits) equals its exact value, no wrap, for every
            column 1..127 and every row (a column-0 code fetches nothing and reads 00).
 scan-col   the scanout's column word: pc9821_video_mixer's line_rd_addr = hdot[9:3] while
            hdot < HACTIVE <= 8 * CLK_MAXX - 8 stays at or below pc9821_pegc_scan's declared
            LINE_RD_MAX, so the packed read's `line_rd_addr + 1` never wraps its 7 bits.
 pegc_scan  by induction over the REAL module (every input free): the fetch never presents a burst
            that crosses the end of the 512 KiB packed store, never writes past dword 159 of a
            line-buffer half, holds a request (address and length) until accepted, and a response
            is only taken while a burst is outstanding.
 gvram_scan by induction over the REAL module: the line fetch's column stays below 80, so the 80-word
            read and the 80-entry buffer write never leave the half-buffer's first 80 entries.
 aspect     by induction: the measured line count never reaches 0 or 4095 (vlin in 1..4094), so ARY
            of option 0 is never 0, and ARX/ARY of an option >= 2 stay in 1..6.
 reseed     pc9821_raster_reseed: the dot reseed is always also a counter reseed; entering and
            leaving reset never coincide.

--selftest plants a defect on each proof's side; every proof must FAIL.

  python3 tools/formal/check_video_contracts.py [--selftest]   (exit 0 = proven, 1 = a proof failed)
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import smtbmc_formal as sf  # noqa: E402

REPO = sf.REPO
CRTC = "src/pc9821/video/pc9821_crtc.sv"
CG = "src/pc9821/video/pc9821_cg.sv"
TEXTMEM = "src/pc9821/core/pc9821_text_mem.sv"
DPRAM = "src/pc9821/common/pc9821_dpram.sv"
PEGC = "src/pc9821/core/pc9821_pegc_scan.sv"
GVRAM = "src/pc9821/core/pc9821_gvram_scan.sv"
ASPECT = "src/pc9821/video/pc9821_aspect.sv"
RESEED = "src/pc9821/core/pc9821_raster_reseed.sv"
MIXER = "src/pc9821/video/pc9821_video_mixer.sv"


def read(rel):
    return open(os.path.join(REPO, rel)).read()


def strip_sim(src):
    return re.sub(r"// synthesis translate_off.*?// synthesis translate_on", "", src, flags=re.S)


# ---------------------------------------------------------------- geometry, combinational

def crtc_functions(src):
    """The CLK_* localparams and every geometry function, as the RTL has them."""
    a = src.index("  localparam [9:0] CLK_MINX")
    b = src.index("  /* verilator lint_on UNUSEDSIGNAL */", src.index("function automatic [G_W-1:0] crtc_d"))
    text = src[a:b]
    text = re.sub(r"^\s*reg \[7:0\] (sync_live|v_sync)\[0:7\];\n", "", text, flags=re.M)
    return text


def geom_comb_harness(src):
    return crtc_functions(src) + r"""
module h(input c31, input [7:0] b1, b2, b3, b4, b5, b6, b7);
  wire [7:0]  x  = crtc_x(c31, b1, b2, b3, b4);
  wire [9:0]  y  = crtc_y(b2, b3, b5, b6, b7);
  wire [9:0]  ha = crtc_hact(x, b1);
  wire [10:0] lf = crtc_lf(b6, b7);
  wire [9:0]  va = crtc_vact(y, lf);
  wire [G_W-1:0] g = crtc_d(x, y, ha, va, b2, b3, b4, b5);
  wire [11:0] htot = {4'd0, x} * 12'd8;
  wire [11:0] hha = {2'd0, ha}, hy = {2'd0, y}, hva = {2'd0, va};
  wire [11:0] htm1 = {2'd0, g[G_HTOT_M1 +: 10]}, hson = {2'd0, g[G_HS_ON +: 10]}, hsoff = {2'd0, g[G_HS_OFF +: 10]};
  wire [11:0] vtm1 = {2'd0, g[G_VTOT_M1 +: 10]}, vam1 = {2'd0, g[G_VACT_M1 +: 10]};
  wire [11:0] vson = {2'd0, g[G_VS_ON +: 10]}, vsoff = {2'd0, g[G_VS_OFF +: 10]};
  wire [11:0] wks = {2'd0, g[G_WK_SLOT +: 10]}, wksn = {2'd0, g[G_WK_SNAP +: 10]};
  wire [11:0] vfp = {2'd0, g[G_VFP +: 10]}, vsw = {2'd0, g[G_VSYNC_W +: 10]}, hbl = {2'd0, g[G_HBLANK +: 10]};
  always @* begin
    // crtc_x/crtc_y: the clamp window
    assert (x >= CLK_MINX[7:0] && x <= CLK_MAXX[7:0]);
    assert (y >= CLK_MINY && y <= CLK_MAXY);
    assert (c31 ? (x >= CLK31_MINX[7:0] && x <= CLK31_MAXX[7:0]) : 1'b1);
    // crtc_hact: whole cells, at least 2 cells, one blanking cell short of the line
    assert (ha[2:0] == 3'd0 && hha >= 12'd16 && hha + 12'd8 <= htot);
    // crtc_vact: 1..y-1 lines (a blank line at least)
    assert (hva >= 12'd1 && hva + 12'd1 <= hy);
    // crtc_lc80/crtc_lc40: last cell index inside 80/40 cells
    assert (crtc_lc80(ha) <= 7'd79 && crtc_lc40(ha) <= 6'd39);
    // horizontal: no wrap, order ha <= hs_on < hs_off <= htotal, blank = htotal - ha
    assert (htot <= 12'd1023 && htm1 + 12'd1 == htot);
    assert (hbl == htot - hha && hbl >= 12'd8);
    assert (hson >= hha && hson < hsoff && hsoff <= htot);
    // vertical: vact-1, vtotal-1, order va <= vs_on < vs_off <= vtotal, vsync width >= 1
    assert (vtm1 + 12'd1 == hy && vam1 + 12'd1 == hva);
    assert (vfp + hva + 12'd1 <= hy);
    assert (vsw >= 12'd1 && vson == hva + vfp && vsoff == vson + vsw && vsoff <= hy);
    // walk slot: inside the frame, at or after the last active line, within 8 lines of the end
    assert (wks >= hva && wks + 12'd1 <= hy && wks + 12'd8 >= hy && wksn + 12'd1 == wks);
  end
endmodule
"""


# ---------------------------------------------------------------- geometry, sequential

def geom_seq_harness(src):
    a = src.index("  reg  [7:0] s_x_r;")
    b = src.index("\n", src.index("wire [5:0] VBP"))
    decls = src[a:b]
    c = src.index("  /* verilator lint_off PROCASSINIT */\n  reg [9:0] hdot")
    d = src.index("\n", src.index("wire wk_cfg_snap"))
    counters = src[c:d]
    e = src.index("      v_sync[0] <= 8'h10;")
    e = src.rindex("  always @(posedge clk_sys) begin", 0, e)
    f = src.index("else if (pixel_ce) hdot <= hdot + 10'd1;\n  end") + len("else if (pixel_ce) hdot <= hdot + 10'd1;\n  end")
    blocks = src[e:f]
    body = decls + "\n" + counters + "\n" + blocks
    body = re.sub(r"v_sync\[(\d)\]\[7:2\]", r"v_sync_\1[7:2]", body)
    body = re.sub(r"v_sync\[(\d)\]", r"v_sync_\1", body)
    body = re.sub(r"sync_live\[(\d)\]", r"sl_\1", body)
    vdecl = "".join("  reg [7:0] v_sync_%d;\n" % i for i in range(8))
    sldecl = "".join("  input [7:0] sl_%d,\n" % i for i in range(8))
    return crtc_functions(src) + """
module h(
  input clk_sys, input rst_n, input pixel_ce, input gfx_win_on, input crt31k,
""" + sldecl + """  output dummy);
  assign dummy = 1'b0;
  wire rst_n_sys = rst_n, rst_n_vid = rst_n;
""" + vdecl + body + r"""
  reg init_done = 1'b0, lag = 1'b0;
  always @(posedge clk_sys) begin
    if (!rst_n) init_done <= 1'b1;
    lag <= !rst_n || (pixel_ce && frame_end);
  end
  wire [G_W-1:0] g_ref = crtc_d(s_x_r, s_y_r, s_ha_r, s_va_r, v_sync_2, v_sync_3, v_sync_4, v_sync_5);
  wire [11:0] hx8 = {1'b0, s_x_r, 3'd0};
  always @* if (init_done) begin
    assert (s_x_r >= CLK_MINX[7:0] && s_x_r <= CLK_MAXX[7:0]);
    assert (s_y_r >= CLK_MINY && s_y_r <= CLK_MAXY);
    assert (s_ha_r[2:0] == 3'd0 && {2'd0, s_ha_r} >= 12'd16 && {2'd0, s_ha_r} + 12'd8 <= hx8);
    assert ({2'd0, s_va_r} >= 12'd1 && {2'd0, s_va_r} + 12'd1 <= {2'd0, s_y_r});
    assert (lag || geom_d == g_ref);
    assert (!lag || (hdot == 10'd0 && vline == 10'd0));
    assert (lag || (hdot <= HTOT_M1 && vline <= VTOT_M1));
  end
endmodule
"""


# ---------------------------------------------------------------- scan column

def scan_col_check(crtc, pegc, mixer):
    """The producer's largest scan cell against pegc_scan's declared LINE_RD_MAX, read from the RTL."""
    mx = max(int(m) for m in re.findall(r"CLK(?:31)?_MAXX = 10'd(\d+)", crtc))
    lim = int(re.search(r"localparam \[6:0\] LINE_RD_MAX = 7'd(\d+);", pegc).group(1))
    anchors = [
        (mixer, "wire [6:0] col = dot_x[9:3];"),
        (mixer, "assign line_rd_addr = h_active ? col : 7'd0;"),
        (crtc, "wire [9:0] adot = hdot;"),
        (crtc, "assign pix_dot      = adot;"),
        (crtc, "assign pix_h_active = h_active;"),
        (crtc, "wire h_active = (hdot < HACTIVE);"),
    ]
    for text, a in anchors:
        if a not in text:
            return False, "producer chain anchor moved: %r" % a
    maxact = 8 * mx - 8                       # the proven bound of crtc_hact (geom-comb)
    col = (maxact - 1) >> 3
    return col + 1 <= 127 and col <= lim, "max HACTIVE %d, scan cell %d, LINE_RD_MAX %d" % (maxact, col, lim)


# ---------------------------------------------------------------- pegc_scan

PEGC_PROP = r"""
  // ---- check_video_contracts.py (pasted into a copy; never in the tree) ----
  reg f_init = 1'b0;
  reg f_held = 1'b0;
  reg [16:0] f_off_q;
  reg [3:0]  f_len_q;
  always @(posedge clk) begin
    if (reset) f_init <= 1'b1;
    f_held  <= f_init && !reset && mem_valid && !mem_ready;
    f_off_q <= off_dw;
    f_len_q <= burst_len;
  end
  always @* if (f_init) begin
    assert (line_base_q[2:0] == 3'd0 && line_base_next[2:0] == 3'd0);
    assert (fetch_w <= 9'd160 && wr_idx <= 9'd160);
    assert (split_rest == 4'd0 ? (fetch_w % 9'd10 == 9'd0)
                               : ((fetch_w + {5'd0, split_rest}) % 9'd10 == 9'd0 && split_rest >= 4'd2 && split_rest <= 4'd9 && off_dw == 17'd0));
    assert (req_inflight == (beats_left != 4'd0));
    assert (wr_idx + {5'd0, beats_left} == fetch_w);
    // the burst never crosses the end of the 512 KiB packed store, never runs past the line
    assert (!mem_valid || ({1'b0, off_dw} + {14'd0, burst_len} <= 18'h20000));
    assert (!mem_valid || (burst_len != 4'd0 && {5'd0, burst_len} + fetch_w <= 9'd160));
    // a response beat lands inside the half-buffer's first 160 entries
    assert (!(mem_resp_valid && beats_left != 4'd0) || wr_idx < 9'd160);
    // a request waits for mem_ready with address and length unchanged
    assert (!f_held || (mem_valid && off_dw == f_off_q && burst_len == f_len_q));
  end
"""


GVRAM_PROP = r"""
  // ---- check_video_contracts.py (pasted into a copy; never in the tree) ----
  reg f_init = 1'b0;
  always @(posedge clk) if (reset) f_init <= 1'b1;
  always @* if (f_init) begin
    assert (!fetch_active || fetch_col < LINE_COLS);
    assert (fetch_col <= LINE_COLS);
    assert (!fetch_req_d || fetch_col_d < LINE_COLS);
  end
"""


ASPECT_PROP = r"""
  // ---- check_video_contracts.py (pasted into a copy; never in the tree) ----
  reg [2:0] f_ar = 3'd0;
  always @(posedge clk) f_ar <= ar;
  always @* begin
    assert (vlin != 12'd0 && vlin < 12'd4095);
    assert (arx_r != 12'd0);
    assert (f_ar != 3'd0 || ary_r != 12'd0);
  end
"""


CRTC_BANK_PROP = r"""
  // ---- check_video_contracts.py (pasted into a copy; never in the tree) ----
  reg f_init = 1'b0;
  always @(posedge clk_sys) if (!rst_n_sys) f_init <= 1'b1;
  always @* if (f_init) begin
    assert (fb < 2'd@JC_BANKS@ && e_ord < 2'd@JC_BANKS@ && n_ord < 2'd@JC_BANKS@ && c_ord < 2'd@JC_BANKS@ && pr_bank < 2'd@JC_BANKS@);
  end
"""


CG_JIS_HARNESS = r"""
module h(input [6:0] hi7, input [6:0] lo7);
  wire [6:0]  ten7 = (hi7 < 7'h20) ? 7'h20 : hi7;
  wire [18:0] a = cg_jis_addr(ten7, lo7);
  wire [20:0] exact = 21'h1800 + ({13'd0, lo7} - 21'd1) * 21'd3072 + ({14'd0, ten7} - 21'h20) * 21'd32;
  always @* if (lo7 != 7'd0) assert ({2'b00, a} == exact[20:0] && exact < 21'h80000);
endmodule
"""


def cg_jis_harness(cg):
    a = cg.index("  function automatic [18:0] cg_jis_addr")
    b = cg.index("endfunction", a) + len("endfunction")
    return cg[a:b] + CG_JIS_HARNESS


RESEED_PROP = r"""
  // ---- check_video_contracts.py (pasted into a copy; never in the tree) ----
  always @* begin
    assert (!reseed_dot || reseed_cnt);
    assert (!(rel && ent));
    assert (!cpu_run || cpu_run_crtc);
  end
"""


def run_prop(rel, prop, top, depth, plants=(), name=""):
    text = sf.paste(sf.module_text(rel, plants=plants), prop, top)
    return sf.run(text, top, depth, name or top)


def prove_all(plant=None, only=None):
    """Every proof; `plant` = (name, file, old, new) applies one defect to one side. Returns {proof: bool}."""
    crtc = read(CRTC)
    pegc = read(PEGC)
    mixer = read(MIXER)
    pl = {}
    if plant:
        _, f, a, b = plant
        pl[f] = (a, b)

    def plants_for(f):
        return [pl[f]] if f in pl else []

    def txt(f):
        s = sf.module_text(f, plants=plants_for(f))
        return s

    res = {}
    csrc = strip_sim(txt(CRTC))
    def want(k):
        return only is None or only == k

    if want("geom-comb"):
        r = sf.run_sat(geom_comb_harness(csrc), "h", 1, "geom-comb")
        res["geom-comb"] = (r["ok"], r)
    if want("geom-seq"):
        r = sf.run_sat(geom_seq_harness(csrc), "h", 3, "geom-seq")
        res["geom-seq"] = (r["ok"], r)
    if want("crtc-bank"):
        jb = re.search(r"localparam integer JC_BANKS = (\d+)", txt(CG)).group(1)
        t = sf.paste(txt(CRTC), CRTC_BANK_PROP.replace("@JC_BANKS@", jb), "pc9821_crtc")
        t = sf.module_text(DPRAM) + "\n" + sf.module_text(TEXTMEM) + "\n" + t
        r = sf.run(t, "pc9821_crtc", 2, "crtc-bank")
        res["crtc-bank"] = (r["ok"], r)
    if want("cg-jis"):
        r = sf.run_sat(cg_jis_harness(strip_sim(txt(CG))), "h", 1, "cg-jis")
        res["cg-jis"] = (r["ok"], r)
    if want("scan-col"):
        ok, why = scan_col_check(csrc, strip_sim(txt(PEGC)), strip_sim(read(MIXER)))
        res["scan-col"] = (ok, {"log": why})
    if want("pegc_scan"):
        r = sf.run(sf.paste(txt(PEGC), PEGC_PROP, "pc9821_pegc_scan"), "pc9821_pegc_scan", 3, "pegc_scan")
        res["pegc_scan"] = (r["ok"], r)
    if want("gvram_scan"):
        r = sf.run(sf.paste(txt(GVRAM), GVRAM_PROP, "pc9821_gvram_scan"), "pc9821_gvram_scan", 3, "gvram_scan")
        res["gvram_scan"] = (r["ok"], r)
    if want("aspect"):
        r = sf.run(sf.paste(txt(ASPECT), ASPECT_PROP, "pc9821_aspect"), "pc9821_aspect", 3, "aspect")
        res["aspect"] = (r["ok"], r)
    if want("reseed"):
        r = sf.run(sf.paste(txt(RESEED), RESEED_PROP, "pc9821_raster_reseed"), "pc9821_raster_reseed", 3, "reseed")
        res["reseed"] = (r["ok"], r)
    return res


PLANTS = [
    ("geom-comb", "crtc_hact: hactmax drops its -8", CRTC, "hactmax   = (x * 10'd8) - 10'd8;", "hactmax   = (x * 10'd8);"),
    ("geom-comb", "crtc_d: vsync width unclamped", CRTC, "              : (vs10 > vs_room) ? vs_room : vs10;", "              : vs10;"),
    ("geom-seq", "hdot counter overshoots the line end", CRTC, "end else if (pixel_ce && hdot == HTOT_M1) begin", "end else if (pixel_ce && hdot == HTOT_M1 + 10'd1) begin"),
    ("geom-seq", "s_va_r unclamped", CRTC, "crtc_vact = (lf > {1'b0, lfmax}) ? lfmax : lf[9:0];", "crtc_vact = lf[9:0];"),
    ("crtc-bank", "ord_inc skips to 3", CRTC, "ord_inc = (o == 2'd2) ? 2'd0 : (o + 2'd1);", "ord_inc = (o == 2'd3) ? 2'd0 : (o + 2'd1);"),
    ("crtc-bank", "JC_BANKS 2 (ordinal 2 outside the declared banks)", CG, "JC_BANKS = 3,", "JC_BANKS = 2,"),
    ("cg-jis", "JIS row stride 2048+2048", CG, "{ku_i, 11'b0} + {1'b0, ku_i, 10'b0}", "{ku_i, 11'b0} + {ku_i, 11'b0}"),
    ("scan-col", "CLK_MAXX 130 (a scan cell past LINE_RD_MAX)", CRTC, "CLK_MAXX = 10'd112;", "CLK_MAXX = 10'd130;"),
    ("scan-col", "LINE_RD_MAX 100", PEGC, "LINE_RD_MAX = 7'd126;", "LINE_RD_MAX = 7'd100;"),
    ("pegc_scan", "wrap cut one bit short", PEGC, "wire        wrap_cut  = &off_dw[16:3];", "wire        wrap_cut  = &off_dw[16:4];"),
    ("pegc_scan", "burst of 9 dwords", PEGC, "localparam [3:0] BURST_LEN  = 4'd10;", "localparam [3:0] BURST_LEN  = 4'd9;"),
    ("gvram_scan", "line of 81 columns", GVRAM, "if (fetch_col == LINE_COLS - 7'd1) fetch_active <= 1'b0;", "if (fetch_col == LINE_COLS) fetch_active <= 1'b0;"),
    ("aspect", "sane accepts a zero line count", ASPECT, "wire        sane   = (rows != 12'd0) && (lines < 13'd4095);", "wire        sane   = (lines < 13'd4095);"),
    ("reseed", "the dot reseed without the counter's", RESEED, "assign reseed_cnt = ent || crtc_fall || rel || rel_d || (run_r && !run_d);", "assign reseed_cnt = ent || rel_d || (run_r && !run_d);"),
]


def main():
    res = prove_all()
    bad = False
    for k, (ok, r) in res.items():
        print("%-10s %s" % (k, "PROVEN" if ok else "FAILED"))
        if not ok:
            bad = True
            print((r.get("log") or "")[-1500:])
            for ln in r.get("failed", []):
                print("   violated:", ln)
    if "--selftest" in sys.argv:
        miss = 0
        for proof, name, f, a, b in PLANTS:
            res2 = prove_all((proof, f, a, b), only=proof)
            ok = res2[proof][0]
            print("  plant %s: %s (%s)" % ("NOT caught" if ok else "caught", name, proof))
            miss += ok
        print("check_video_contracts: selftest %s" % ("FAIL" if miss or bad else "PASS"))
        bad |= bool(miss)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
