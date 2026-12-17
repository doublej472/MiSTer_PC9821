#!/usr/bin/env python3
"""check_seq_equiv.py -- prove a module's rewrite cycle-identical to an earlier revision of it.

For a zero-cycle restructuring the rewritten module keeps the same registers, so yosys's equivalence
flow matches them and proves every register input and every output equal in every reachable state:

  equiv_make old new; equiv_simple -seq N; equiv_induct -seq N; equiv_status -assert

The old text is `git show REV:FILE`, renamed; the new text is the working tree's. "Unproven" cells
fail. `--plant OLD=>NEW` mutates the NEW text first and the run must then FAIL. --selftest proves
the GRCG/arbiter pair and the GVRAM line counter, each with its plants (PAIR_PLANTS, GV_PLANTS),
and the recorded pair cuts (PAIR_HISTORY).

  python3 tools/formal/check_seq_equiv.py --old REV src/pc9821/<path>.sv
  python3 tools/formal/check_seq_equiv.py --selftest
  python3 tools/formal/check_seq_equiv.py --pair --old REV     the GRCG + GVRAM arbiter pair as
                                    pc9821_memory_subsystem wires them (tools/equiv/grcg_arb_pair.sv),
                                    plus prove_gmem_mask and prove_share_flags
  python3 tools/formal/check_seq_equiv.py --proof all          the recorded area cuts in PROOFS, with plants
  python3 tools/formal/check_seq_equiv.py --gvline             prove_gvline, with its plants

prove() options: --old-add/--new-add paste text into each copy (a `(* keep *)` wire of one name on
both sides is a paired cell, i.e. an induction invariant); --blacklist; --with reads submodules both
sides share; --new REV takes the new side from a revision; gate= is an instantiator's input
contract; cut= makes every instance of the listed submodules a cut point; both_subst= writes a
contract on an internal net into both copies.
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

PAIR_FILES = ("src/pc9821/video/pc9821_grcg.sv", "src/pc9821/core/pc9821_gvram_arb.sv")
PAIR_WRAP = "tools/equiv/grcg_arb_pair.sv"
PAIR_REV = "03af76b2"
PAIR_HISTORY = [
    ("beed96c3", "6b457f7f"),
    ("f630a944", "f630a944~1"),
    ("5fa57b14", "5fa57b14~1"),
    ("9411b20c", "4668e797"),
    ("84edaf6a", "84edaf6a~1"),
    ("bf12f667", "6b457f7f"),
]
PAIR_INV_SUBST = [
    ("src/pc9821/core/pc9821_gvram_arb.sv", None,
     [("wire  [7:0] x_gr_d_m   = x_wdata[{m_lane[1:0], 3'b000} +: 8];",
       "wire  [7:0] x_gr_d_m   = x_wdata[{x_lane[1:0], 3'b000} +: 8];")]),
    ("src/pc9821/core/pc9821_gvram_arb.sv", "c_line_ready_q",
     [("((cs == C_RESP) && !c_line_mode && !(rd_hold && !c_write_q)) ||",
       "((cs == C_RESP) && !(rd_hold && !c_write_q)) ||"),
      ("((cs == C_RESP) && !c_line_mode) ||", "(cs == C_RESP) ||")]),
    ("src/pc9821/core/pc9821_gvram_arb.sv", "c_line_ready_q",
     [("c_store_ready_q || c_line_ready_q) :", "c_store_ready_q) :")]),
]
PAIR_PLANTS = [
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "cpu_din_datmid[w_first_cap[1:0]]", "cpu_din_datmid[w_first_hold[1:0]]"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "(cap_arm ? (|lane_live_cap) : (|lane_live_hold))", "(|lane_live_hold)"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "      wire        a_rmw    = CAP ? grcg_cl_cap_rmw    : grcg_cl_hold_rmw;",
     "      wire        a_rmw    = grcg_cl_hold_rmw;"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "    gma_din  = grcg_cl_cap ? (grcg_cl_cap_burst ? (grcg_cl_cap_pair_high ? pq[3].p_din : pq[2].p_din) : pq[1].p_din) : pq[0].p_din;",
     "    gma_din  = grcg_cl_cap ? (grcg_cl_cap_burst ? (grcg_cl_cap_pair_high ? pq[3].p_din : pq[2].p_din) : pq[0].p_din) : pq[1].p_din;"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "(grcg_cl_cap_pair_high ? pq[3].p_addr : pq[2].p_addr)", "(grcg_cl_cap_pair_high ? pq[2].p_addr : pq[3].p_addr)"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "CAP ? (BURST ? 32'hFFFF_FFFF : cpu_din)", "CAP ? 32'hFFFF_FFFF"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "wire  [7:0] x_ef_byte_nog = x_wdata[{x_lane_nog, 3'b000} +: 8];",
     "wire  [7:0] x_ef_byte_nog = x_wdata[7:0];"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "wire        x_gr_merge = cc_owns_grcg && xg_merge;", "wire        x_gr_merge = xg_merge;"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "wire        x_walk_first = cc_owns_grcg ? xg_walk_first : x_walk_first_ng;",
     "wire        x_walk_first = xg_walk_first;"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "wire  [2:0] x_first_hng = first_live(c_be);", "wire  [2:0] x_first_hng = first_live(cpu_be);"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "wire [15:0] x_ef_addr = {x_base, x_walk_act ? x_lane[1:0] : x_addr[1:0]};",
     "wire [15:0] x_ef_addr = {x_addr[15:2], x_walk_act ? x_lane[1:0] : x_addr[1:0]};"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "p_din  = (x_burst_fits && !x_lane_many) ? x_wdata2 : x_ef_data;", "p_din  = x_wdata2;"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "cc_owns_grcg  ? grcg_cpu_ready : egc_cpu_ready;", "cc_owns_grcg  ? egc_cpu_ready : grcg_cpu_ready;"),
    ("src/pc9821/core/pc9821_gvram_arb.sv",
     "~(xg_rmw_hold ? lane_datum0_hold : 4'd0);", "4'hF;"),
    ("src/pc9821/video/pc9821_grcg.sv",
     "tdw_burst && pair_high ? 2'b10 : 2'b00};",
     "1'b0 ? 2'b10 : 2'b00};"),
]


OPT_INPUTS = [("arb", "timing_xe10", 1), ("arb", "gfx_scan_on", 1), ("arb", "xe10_mode", 2)]
OPT_LINKS = [("arb", "grcg_rd_hold", "grcg", "rd_hold", 1), ("grcg", "cl_arm", "arb", "grcg_cl_arm", 1)]
# yosys takes a package import at file scope only.
XPKG = "src/pc9821/core/pc9821_xe10_timing_pkg.sv"
XIMP = "  import pc9821_xe10_timing_pkg::*;\n"


def has_port(text, direction, name):
    return re.search(r"\b%s\s+(wire|reg)?\s*(\[[^\]]*\]\s*)?%s\b" % (direction, name), text) is not None


def pair_opt(mine, other):
    """The OPT_* marker texts for one side: MINE and OTHER map 'arb'/'grcg' to the module texts."""
    o = {"IN": [], "ARB": [], "GRCG": [], "WIRES": []}
    for mod, name, w in OPT_INPUTS:
        if not has_port(mine[mod], "input", name):
            continue
        key = mod.upper()
        if has_port(other[mod], "input", name):
            o["IN"].append("    input  wire [%d:0] opt_%s," % (w - 1, name))
            o[key].append("      .%s(opt_%s)," % (name, name))
        else:
            o[key].append("      .%s(%d'd0)," % (name, w))
    for smod, sname, dmod, dname, w in OPT_LINKS:
        if not has_port(mine[dmod], "input", dname):
            continue
        o["WIRES"].append("  wire [%d:0] opt_%s;" % (w - 1, sname))
        o[dmod.upper()].append("      .%s(opt_%s)," % (dname, sname))
        if has_port(mine[smod], "output", sname):
            o[smod.upper()].append("      .%s(opt_%s)," % (sname, sname))
        else:
            o["WIRES"].append("  assign opt_%s = %d'd0;" % (sname, w))
    return o


def pair_wrapper(old, ph=True, side=None, dz=True, lw=True, opt=None):
    """The wrapper text for one side: PAIR_OLD sections kept for the old side, the others for new."""
    out, keep, stack = [], True, []
    for line in open(os.path.join(REPO, PAIR_WRAP)).read().splitlines():
        t = line.strip()
        if t == "`ifdef PAIR_OLD":
            stack.append(keep); keep = keep and old; continue
        if t == "`ifndef PAIR_OLD":
            stack.append(keep); keep = keep and not old; continue
        if t == "`else":
            outer = stack[-1]; keep = outer and not keep if outer else False; continue
        if t == "`endif":
            keep = stack.pop(); continue
        m = re.fullmatch(r"/\*OPT_(\w+)\*/", t)
        if m:
            if keep:
                out.extend((opt or {}).get(m.group(1), []))
            continue
        if keep and (ph or "/*PH*/" not in line) and (dz or "/*DZ*/" not in line) \
                and (lw or "/*LW*/" not in line) and (not lw or "/*LD*/" not in line):
            out.append(line)
    side = side or ("old" if old else "new")
    return ("\n".join(out).replace("PAIR_MOD", "eqv_" + side)
            .replace("GRCG_MOD", side + "_grcg").replace("ARB_MOD", side + "_arb"))


def prove_pair(rev, plant=None, seq=2, new_rev=None):
    """The pair at REV (old) against the working tree, or against NEW_REV when given (new)."""
    def show(r, rel):
        x = subprocess.run(["git", "show", "%s:%s" % (r, rel)], cwd=REPO, capture_output=True, text=True)
        if x.returncode:
            sys.exit("git show failed: " + x.stderr)
        return x.stdout
    raw = {"old": {rel: show(rev, rel) for rel in PAIR_FILES},
           "new": {rel: (show(new_rev, rel) if new_rev else open(os.path.join(REPO, rel)).read())
                   for rel in PAIR_FILES}}
    old_text = raw["old"]
    oarb = old_text[PAIR_FILES[1]]
    has_ph = "grcg_cl_cap_pair_high" in oarb
    has_dz = "cpu_din_z" in oarb
    has_lw = "cpu_line_word_valid" in oarb
    has_taps = "grcg_cl_cap_burst" in oarb
    mods = {s: {"grcg": raw[s][PAIR_FILES[0]], "arb": raw[s][PAIR_FILES[1]]} for s in raw}
    texts = {}
    for side in ("old", "new"):
        parts = []
        for rel in PAIR_FILES:
            t = raw[side][rel]
            if side == "new":
                for srel, step, alts in PAIR_INV_SUBST:
                    mark = step or alts[0][0]
                    if srel == rel and mark in t and mark not in old_text.get(rel, ""):
                        hit = [(a, b) for a, b in alts if t.count(a) == 1]
                        if len(hit) != 1 or any(t.count(a) > 1 for a, _ in alts):
                            sys.exit("invariant substitution: exactly one anchor must occur, once: %s"
                                     % " | ".join(a for a, _ in alts))
                        t = t.replace(*hit[0])
                if plant and plant[0] == rel:
                    if t.count(plant[1]) != 1:
                        sys.exit("plant anchor must occur exactly once: %s" % plant[1])
                    t = t.replace(plant[1], plant[2])
            if XIMP in t:
                pkg = show(rev if side == "old" else new_rev, XPKG) if (side == "old" or new_rev) \
                    else open(os.path.join(REPO, XPKG)).read()
                t = (pkg + "\n" + XIMP.strip() + "\n" + t.replace(XIMP, "")).replace(
                    "pc9821_xe10_timing_pkg", side + "_xe10_timing_pkg")
            name = module_name(t)
            short = "grcg" if "grcg" in name else "arb"
            parts.append(t.replace("module %s" % name, "module %s_%s" % (side, short), 1))
        other = "new" if side == "old" else "old"
        parts.append(pair_wrapper(side == "old" and not has_taps, side != "old" or has_ph, side,
                                  side != "old" or has_dz, side != "old" or has_lw,
                                  pair_opt(mods[side], mods[other])))
        texts[side] = "\n".join(parts)
    with tempfile.TemporaryDirectory() as tmp:
        for side, t in texts.items():
            open(os.path.join(tmp, side + ".sv"), "w").write(t)
        open(os.path.join(tmp, "black.txt"), "w").write("".join(
            "\\u_arb.pq[%d].%s\n" % (k, n) for k in range(4) for n in ("p_addr", "p_din", "p_be"))
            + "".join("\\%s\n" % n for n in ("gma_addr_raw", "gma_din_raw", "gma_be_raw", "u_arb.gma_addr",
                                                "u_arb.gma_din", "u_arb.gma_be")))
        script = ("read_verilog -sv old.sv; read_verilog -sv new.sv; proc; opt_clean; "
                  "memory; flatten; hierarchy -check; "
                  "equiv_make -blacklist black.txt eqv_old eqv_new eq; hierarchy -top eq; "
                  "equiv_simple -seq %d; equiv_induct -seq %d; equiv_status -assert" % (seq, seq))
        r = subprocess.run(["yosys", "-p", script], cwd=tmp, capture_output=True, text=True)
    ok = r.returncode == 0 and "Equivalence successfully proven!" in r.stdout
    summary = [ln.strip() for ln in r.stdout.splitlines() if "are proven" in ln]
    return ok, (summary[-1] if summary else r.stdout[-1500:] + r.stderr[-800:])


SHARE = "src/pc9821/core/pc9821_gvram_share.sv"
SHARE_PROP = """
  // ---- check_seq_equiv.py (pasted into a copy; never in the tree) ----
  always @* begin
    assert (gvr_din_z == {(gvr_din[31:24] == 8'h00), (gvr_din[23:16] == 8'h00),
                          (gvr_din[15:8] == 8'h00), (gvr_din[7:0] == 8'h00)});
    assert (gvr_din_f == {(gvr_din[31:24] == 8'hFF), (gvr_din[23:16] == 8'hFF),
                          (gvr_din[15:8] == 8'hFF), (gvr_din[7:0] == 8'hFF)});
  end
"""
SHARE_PLANTS = [
    ("  assign gvr_din_z      = gdc_own_q ? vq_din_z : bytes_00(cpu_din);",
     "  assign gvr_din_z      = gdc_own_q ? bytes_00(cpu_din) : bytes_00(cpu_din);"),
    ("  assign gvr_din_f      = gdc_own_q ? vq_din_f : bytes_ff(cpu_din);",
     "  assign gvr_din_f      = gdc_own_q ? vq_din_f : bytes_00(cpu_din);"),
    ("      vq_din_z      <= bytes_00(gdc_din);", "      vq_din_z      <= bytes_00(cpu_din);"),
]


def prove_share_flags(plant=None):
    """The share's datum flags are the bytes of its gvr_din in every state."""
    t = open(os.path.join(REPO, SHARE)).read()
    if plant:
        if t.count(plant[0]) != 1:
            sys.exit("plant anchor must occur exactly once: %s" % plant[0])
        t = t.replace(plant[0], plant[1])
    while "// synthesis translate_off" in t:
        a = t.index("// synthesis translate_off")
        t = t[:a] + t[t.index("// synthesis translate_on", a) + len("// synthesis translate_on"):]
    k = t.rindex("endmodule")
    t = t[:k] + SHARE_PROP + t[k:]
    with tempfile.TemporaryDirectory() as tmp:
        open(os.path.join(tmp, "share.sv"), "w").write(t)
        r = subprocess.run(["yosys", "-q", "-p", "read_verilog -sv -formal share.sv; proc; "
                            "chformal -lower; flatten; opt_clean; dffunmap; sat -tempinduct -prove-asserts "
                            "-set-init-zero -verify"],
                           cwd=tmp, capture_output=True, text=True)
    return r.returncode == 0, (r.stdout + r.stderr)[-1500:]


GMEM = "src/pc9821/core/pc9821_gvram_mem.sv"
GMEM_NAMES = ["mem0", "mem1", "mem2", "mem3", "wr_any", "lane_we", "a_dout", "b_rd", "rdw_hit_q",
              "rdw_din_q", "rdw_be_q", "rdw_hit", "b_dout", "a_addr", "a_din", "a_be", "a_we"]
GMEM_PLANTS = [
    ("  wire        wr_any  = a_we;", "  wire        wr_any  = 1'b1;"),
    ("  wire rdw_hit = a_we && (a_addr == b_addr);", "  wire rdw_hit = (a_addr == b_addr);"),
]



def prove_gmem_mask(plant=None):
    """The masked-port lemma on the real pc9821_gvram_mem: a_addr observed only under a_en, a_din/a_be only under a_en && a_we."""
    t = open(os.path.join(REPO, GMEM)).read()
    if plant:
        if t.count(plant[0]) != 1:
            sys.exit("plant anchor must occur exactly once: %s" % plant[0])
        t = t.replace(plant[0], plant[1])
    body = t[t.index(");", t.index("module pc9821_gvram_mem")) + 2:t.rindex("endmodule")]
    body = body.replace("[0:65535]", "[0:3]")

    def copy(x):
        b = body
        for n in GMEM_NAMES:
            b = re.sub(r"\b%s\b" % n, "%s_%s" % (x, n), b)
        return b
    mems = "".join("    assert (A_mem%d[%d] == B_mem%d[%d]);\n" % (m, i, m, i)
                   for m in range(4) for i in range(4))
    top = ("module gm_prod(input wire clk, input wire a_en, input wire [1:0] aA, input wire [1:0] aB,\n"
           "  input wire [31:0] dA, input wire [31:0] dB, input wire [3:0] beA, input wire [3:0] beB,\n"
           "  input wire weA, input wire weB, input wire [1:0] bb, input wire b_en);\n"
           "  wire [15:0] A_a_addr = {14'd0, aA}; wire [15:0] B_a_addr = {14'd0, aB};\n"
           "  wire [15:0] b_addr = {14'd0, bb};\n"
           "  wire [31:0] A_a_din = dA; wire [31:0] B_a_din = dB;\n"
           "  wire [3:0] A_a_be = beA; wire [3:0] B_a_be = beB;\n"
           "  wire A_a_we = weA; wire B_a_we = weB;\n"
           "  reg [31:0] A_a_dout, B_a_dout; wire [31:0] A_b_dout, B_b_dout;\n"
           "  reg en_q = 1'b0; always @(posedge clk) en_q <= a_en;\n"
           + copy("A") + copy("B") +
           "  always @* begin\n"
           "    assume (!a_en || aA == aB);\n"
           "    assume (!a_en || weA == weB);\n"
           "    assume (!(a_en && weA) || (dA == dB && beA == beB));\n"
           "    assume (!weA || a_en);\n"
           "    assume (!weB || a_en);\n"
           "    assert (!en_q || (A_a_dout == B_a_dout));\n"
           "    assert (A_b_dout == B_b_dout);\n"
           "    assert (A_b_rd == B_b_rd);\n"
           "    assert (A_rdw_hit_q == B_rdw_hit_q);\n"
           "    assert (!A_rdw_hit_q || (A_rdw_din_q == B_rdw_din_q && A_rdw_be_q == B_rdw_be_q));\n"
           + mems + "  end\nendmodule\n")
    with tempfile.TemporaryDirectory() as tmp:
        open(os.path.join(tmp, "gm.sv"), "w").write(top)
        r = subprocess.run(["yosys", "-q", "-p", "read_verilog -sv -formal gm.sv; hierarchy -top gm_prod; "
                            "proc; chformal -lower; memory; flatten; opt_clean; sat -tempinduct -prove-asserts "
                            "-set-assumes -set-init-zero -verify"],
                           cwd=tmp, capture_output=True, text=True)
    return r.returncode == 0, (r.stdout + r.stderr)[-1500:]


GV_SYS = "src/pc9821/core/pc9821_system.sv"
GV_CRTC = "src/pc9821/video/pc9821_crtc.sv"
GV_RESEED = "src/pc9821/core/pc9821_raster_reseed.sv"
GV_GUARDS = [
    (GV_CRTC, "    end else if (pixel_ce && frame_end) begin\n      v_sync[0] <= sync_live[0];"),
    (GV_CRTC, "      s_x_r  <= 8'd106;\n"),
    (GV_CRTC, "      geom_d <= crtc_d(8'd106, 10'd440,"),
    (GV_CRTC, "      geom_d <= crtc_d(s_x_r, s_y_r, s_ha_r, s_va_r, v_sync[2], v_sync[3], v_sync[4], v_sync[5]);"),
    (GV_CRTC, "                hactive + hfp + hsync_w, hactive + hfp, htotal - 10'd1};"),
    (GV_CRTC, "  wire [9:0] HTOT_M1  = geom_d[G_HTOT_M1 +: 10];"),
    (GV_CRTC, "  wire frame_end = (vline == VTOT_M1) && (hdot == HTOT_M1);"),
    (GV_SYS, "wire rst_n_vid = !cpu_run_reseed;"),
    (GV_SYS, "wire rst_n_sys_crtc = !(rst_q[R_CRTC] || !cpu_run_crtc);"),
    (GV_SYS, ".o_htot_m1(crtc_o_htot_m1),"),
]
GV_PLANTS = [
    (GV_SYS, "wire      gvram_at_last = (gvram_h_count == crtc_o_htot_m1);",
     "wire      gvram_at_last = (gvram_h_count == crtc_o_htot_m1 + 10'd1);"),
    (GV_SYS, "  if (rst_q[R_GVLINE] || !cpu_run) begin\n    gvram_h_count <= 10'd0;",
     "  if (rst_q[R_GVLINE]) begin\n    gvram_h_count <= 10'd0;"),
    (GV_RESEED, "\trun_r <= cpu_run_ld && (run_r || fe_first);", "\trun_r <= cpu_run_ld;",
     "assign reseed_cnt = ent || crtc_fall || rel || rel_d || (run_r && !run_d);",
     "assign reseed_cnt = ent || crtc_fall || rel || rel_d;"),
]


def gv_cut(text, start, end):
    a = text.index(start)
    return text[a:text.index(end, a) + len(end)]


def prove_gvline(plant=None):
    src = {r: open(os.path.join(REPO, r)).read() for r in (GV_SYS, GV_CRTC, GV_RESEED)}
    for r, g in GV_GUARDS:
        if src[r].count(g) != 1:
            sys.exit("gvline: the text the proof models is gone: %s" % g)
    if plant:
        for x, y in zip(plant[1::2], plant[2::2]):
            if src[plant[0]].count(x) != 1:
                sys.exit("plant anchor must occur exactly once: %s" % x)
            src[plant[0]] = src[plant[0]].replace(x, y)
    cnt = gv_cut(src[GV_SYS], "reg [9:0] gvram_h_count;", "wire gvram_scan_line_tick = gvram_at_last & ~gvram_h_last;")
    ras = gv_cut(src[GV_CRTC], "  always @(posedge clk_sys) begin\n    if (!rst_n_vid) begin",
                 "    end else if (pixel_ce) hdot <= hdot + 10'd1;\n  end")
    top = ("module gv_prod(input wire clk, input wire reset, input wire cpu_run_ld, input wire pixel_ce,\n"
           "  input wire fe_in, input wire [7:0] x_in);\n"
           "  wire clk_sys = clk;\n"
           "  reg rq_n; always @(posedge clk) rq_n <= !reset; wire rq = !rq_n;\n"
           "  localparam int R_GVLINE = 0; wire [0:0] rst_q = rq;\n"
           "  wire cpu_run, cpu_run_crtc, cpu_run_reseed, dot_reseed;\n"
           "  wire frame_end;\n"
           "  pc9821_raster_reseed u_rr (.clk(clk), .reset(reset), .rst_q(rq), .cpu_run_ld(cpu_run_ld),\n"
           "    .frame_end(frame_end), .cpu_run(cpu_run), .cpu_run_crtc(cpu_run_crtc),\n"
           "    .reseed_cnt(cpu_run_reseed), .reseed_dot(dot_reseed));\n"
           "  wire rst_n_vid = !cpu_run_reseed;\n"
           "  wire rst_n_sys = !(rq || !cpu_run_crtc);\n"
           "  reg [7:0] s_x_r; reg [9:0] HTOT_M1;\n"
           "  reg [9:0] hdot, vline;\n"
           "  assign frame_end = fe_in && (hdot == HTOT_M1);\n"
           "  always @(posedge clk) begin\n"
           "    if (!rst_n_sys) s_x_r <= 8'd106; else if (pixel_ce && frame_end) s_x_r <= x_in;\n"
           "    HTOT_M1 <= !rst_n_sys ? 10'd847 : {s_x_r, 3'b000} - 10'd1;\n"
           "  end\n"
           + ras + "\n"
           "  wire [9:0] crtc_o_htot_m1 = HTOT_M1;\n"
           + cnt + "\n"
           "  // the previous form: the live HTOTAL - 1\n"
           "  wire [9:0] crtc_o_htotal = {s_x_r, 3'b000};\n"
           "  reg [9:0] o_count; reg o_last;\n"
           "  wire o_at_last = (o_count == (crtc_o_htotal - 10'd1));\n"
           "  always @(posedge clk) begin\n"
           "    if (rq || !cpu_run) begin o_count <= 10'd0; o_last <= 1'b0; end\n"
           "    else begin o_last <= o_at_last; if (pixel_ce) o_count <= o_at_last ? 10'd0 : o_count + 10'd1; end\n"
           "  end\n"
           "  wire o_tick = o_at_last & ~o_last;\n"
           "  reg started; always @(posedge clk) started <= 1'b1;\n"
           "  always @* begin\n"
           "    assume (x_in >= 8'd1 && x_in <= 8'd112);\n"
           "    assert (gvram_h_count == o_count && gvram_h_last == o_last);\n"
           "    if (started) assert (gvram_at_last == o_at_last && gvram_scan_line_tick == o_tick);\n"
           "    if (started) assert (HTOT_M1 == {s_x_r, 3'b000} - 10'd1 || (hdot == 10'd0 && gvram_h_count <= 10'd1));\n"
           "    if (started && rst_n_sys) assert (s_x_r >= 8'd1 && s_x_r <= 8'd112);\n"
           "    if (started && !rq && cpu_run) assert (gvram_h_count == hdot || gvram_h_count == hdot + 10'd1\n"
           "        || (gvram_h_count == 10'd0 && hdot == HTOT_M1));\n"
           "  end\nendmodule\n")
    with tempfile.TemporaryDirectory() as tmp:
        open(os.path.join(tmp, "rr.sv"), "w").write(src[GV_RESEED])
        open(os.path.join(tmp, "gv.sv"), "w").write(top)
        r = subprocess.run(["yosys", "-q", "-p", "read_verilog -sv -formal rr.sv gv.sv; hierarchy -top gv_prod; "
                            "proc; chformal -lower; flatten; opt_clean; sat -tempinduct -prove-asserts "
                            "-set-assumes -set-init-zero -seq 1 -maxsteps 12 -verify"],
                           cwd=tmp, capture_output=True, text=True)
    return r.returncode == 0, (r.stdout + r.stderr)[-2500:]


def module_name(text):
    for line in text.splitlines():
        s = line.strip()
        if s.startswith("module "):
            return s.split()[1].split("(")[0].split("#")[0].strip()
    sys.exit("no module declaration found")


def pp_sv(text):
    """Rewrite an initialized `automatic reg` declaration into a declaration plus an assignment (Yosys 0.66 rejects the initialized form inside a block)."""
    return re.sub(r'automatic(\s+reg(?:\s*\[[^\]]*\])?\s+)(\w+)\s*=\s*([^;]*);',
                  r'automatic\1\2;\n            \2 = \3;', text)


def bb_stub(path):
    """The port list of the module in PATH as an empty (* blackbox *) module, header parameters kept."""
    t = re.sub(r"/\*.*?\*/", "", re.sub(r"//[^\n]*", "", open(os.path.join(REPO, path)).read()), flags=re.S)
    k = t.index("module ")
    j = k + re.match(r"module\s+\w+\s*", t[k:]).end()

    def close(j):
        j, d = t.index("(", j), 0
        while True:
            d += {"(": 1, ")": -1}.get(t[j], 0)
            j += 1
            if d == 0:
                return j
    if t[j] == "#":
        j = close(j)
    return "(* blackbox *)\n" + t[k:close(j)] + ";\nendmodule\n"


def ports_end(t, name):
    """The index just past the `);` closing module NAME's port list (comments skipped, so a `);` or
    an unbalanced parenthesis in a port's comment does not end it early)."""
    i, d = t.index("module %s" % name), 0
    while True:
        if t.startswith("//", i):
            i = t.index("\n", i)
        elif t.startswith("/*", i):
            i = t.index("*/", i) + 2
        else:
            c_ = t[i]
            if c_ == "(":
                d += 1
            elif c_ == ")":
                d -= 1
                if d == 0:
                    j = t.index(";", i)
                    if t[i + 1:j].strip() == "":
                        return j + 1
            i += 1


def prove(rel, rev, plant=None, seq=2, with_files=(), old_add="", new_add="", blacklist=(), new_rev=None,
          gate=(), new_subst=(), abstract_mul=False, old_stage=None, params=(), const_ff=False, cut=(),
          both_subst=(), gate_vec=()):
    old = subprocess.run(["git", "show", "%s:%s" % (rev, rel)], cwd=REPO,
                         capture_output=True, text=True)
    if old.returncode:
        sys.exit("git show failed: " + old.stderr)
    if new_rev:
        new = subprocess.run(["git", "show", "%s:%s" % (new_rev, rel)], cwd=REPO,
                             capture_output=True, text=True, check=True).stdout
    else:
        new = open(os.path.join(REPO, rel)).read()
    if plant:
        a, b = plant
        if new.count(a) != 1:
            sys.exit("plant anchor must occur exactly once: %s" % a)
        new = new.replace(a, b)
    name = module_name(new)

    def add(t, extra):
        if not extra:
            return t
        k = t.rindex("endmodule")
        return t[:k] + extra + "\n" + t[k:]
    for x, y in new_subst:
        if new.count(x) != 1:
            sys.exit("new_subst anchor must occur exactly once: %s" % x)
        new = new.replace(x, y)

    def env(t):
        for port, guard in gate:
            t, n = re.subn(r"(input\s+wire\s+)%s\b" % port, r"\1%s_in" % port, t, count=1)
            if n != 1:
                sys.exit("gate: input port %s not found" % port)
        if gate:
            k = t.index(");", t.index("module %s" % name)) + 2
            t = t[:k] + "".join("\n  wire %s = %s_in && (%s);" % (p_, p_, g) for p_, g in gate) + t[k:]
        for port, w_, e_ in gate_vec:
            t, n = re.subn(r"(input\s+wire\s+(?:\[[^\]]*\]\s*)?)%s\b" % port, r"\1%s_in" % port, t, count=1)
            if n != 1:
                sys.exit("gate_vec: input port %s not found" % port)
        if gate_vec:
            k = ports_end(t, name)
            t = t[:k] + "".join("\n  wire %s %s = %s;" % (w_, p_, e_) for p_, w_, e_ in gate_vec) + t[k:]
        return t
    def stage(t):
        if not old_stage:
            return t
        decl, names, keep = old_stage
        k = t.index(");", t.index("module %s" % name)) + 2
        body = t[k:].split("\n")
        for i, ln in enumerate(body):
            if any(x in ln for x in keep):
                continue
            for n_, st in names:
                body[i] = re.sub(r"\b%s\b" % n_, st, body[i])
        return t[:k] + "\n" + decl + "\n".join(body)
    def both(t):
        for x, y in both_subst:
            if t.count(x) != 1:
                sys.exit("both_subst anchor must occur exactly once: %s" % x)
            t = t.replace(x, y)
        return t
    old_t = env(add(both(stage(pp_sv(old.stdout))), old_add)).replace("module %s" % name, "module eqv_old", 1)
    new_t = env(add(both(pp_sv(new)), new_add)).replace("module %s" % name, "module eqv_new", 1)
    stubs = "".join(bb_stub(f) for f in cut)
    if cut:
        # yosys equiv_make names an unpaired wire <name>_gold / <name>_gate.
        ren = lambda s: re.sub(r"\b(\w+)_(gate|gold)\b", r"\1_\2x", s)
        old_t, new_t, stubs = ren(old_t), ren(new_t), ren(stubs)
    if abstract_mul:
        nold, nnew = len(re.findall(r"\} \* \{", old_t)), len(re.findall(r"\} \* \{", new_t))
        if nold == 0 or nold != nnew:
            sys.exit("abstract_mul: the copies must hold the same number (>0) of products: %d vs %d"
                     % (nold, nnew))
        old_t = re.sub(r"\} \* \{", "} ^ {", old_t)
        new_t = re.sub(r"\} \* \{", "} ^ {", new_t)
    with tempfile.TemporaryDirectory() as tmp:
        open(os.path.join(tmp, "old.sv"), "w").write(old_t)
        open(os.path.join(tmp, "new.sv"), "w").write(new_t)
        wnames = []
        for i, w in enumerate(with_files):
            wn = "with%d.sv" % i
            open(os.path.join(tmp, wn), "w").write(pp_sv(open(os.path.join(REPO, w)).read()))
            wnames.append(wn)
        if cut:
            open(os.path.join(tmp, "stubs.sv"), "w").write(stubs)
            wnames.append("stubs.sv")
        bl = ""
        if blacklist:
            open(os.path.join(tmp, "black.txt"), "w").write("".join("%s\n" % n for n in blacklist))
            bl = "-blacklist black.txt "
        # `memory`, not `memory -nomap`: equiv's SAT has no model for a $mem cell ("No SAT model available").
        # `hierarchy` first derives each parameterised instance, else a submodule is flattened at its default widths.
        cp = "".join("chparam -set %s %s eqv_old eqv_new; " % (n_, v_) for n_, v_ in params)
        # opt_dff -sat folds the flip-flops that only ever hold their power-up value.
        cf = "opt -sat; opt -sat; " if const_ff else ""
        script = ("read_verilog -sv old.sv new.sv %s; %s%sproc; opt_clean; memory; flatten; memory; %s%s"
                  "equiv_make %seqv_old eqv_new eq; hierarchy -top eq; "
                  "equiv_simple -seq %d; equiv_induct -seq %d; equiv_status -assert"
                  % (" ".join(wnames), cp, "hierarchy; " if wnames else "",
                     "expose -evert eqv_old/t:pc9821_* eqv_new/t:pc9821_*; " if cut else "", cf, bl, seq, seq))
        r = subprocess.run(["yosys", "-p", script], cwd=tmp, capture_output=True, text=True)
    ok = r.returncode == 0 and "Equivalence successfully proven!" in r.stdout
    summary = [ln.strip() for ln in r.stdout.splitlines() if "are proven" in ln]
    unproven = [ln.strip() for ln in r.stdout.splitlines() if "Unproven $equiv" in ln]
    return ok, ((summary[-1] if summary else r.stdout[-1500:] + r.stderr[-800:])
                + "".join("\n  " + u for u in unproven[:12]))


DPRAM4 = "tools/equiv/seq/dpram4.sv"
CRTC_WITH = ("src/pc9821/core/pc9821_text_mem.sv", DPRAM4)
HDD_OLD_ADD = ("(* keep *) wire [40:0] pq_slo = size_q[40:0]; (* keep *) wire pq_shi = |size_q[63:41]; (* keep *) wire pq_r0 = (hdr_word[0] == 16'd0); (* keep *) wire pq_r1 = (hdr_word[1] == 16'd0); (* keep *) wire [20:0] pq_hs = {hdr_word[5][4:0], hdr_word[4]}; (* keep *) wire pq_hshz = (hdr_word[5][15:5] == 11'd0); (* keep *) wire [31:0] pq_ds = {hdr_word[7], hdr_word[6]}; (* keep *) wire pq_b8 = (hdr_word[8] == 16'd512); (* keep *) wire pq_b9 = (hdr_word[9] == 16'd0); (* keep *) wire [7:0] pq_spt = hdr_word[10][7:0]; (* keep *) wire pq_spth = (hdr_word[10][15:8] == 8'd0); (* keep *) wire pq_s11 = (hdr_word[11] == 16'd0); (* keep *) wire [7:0] pq_hd = hdr_word[12][7:0]; (* keep *) wire pq_hdh = (hdr_word[12][15:8] == 8'd0); (* keep *) wire pq_h13 = (hdr_word[13] == 16'd0); (* keep *) wire [15:0] pq_cy = hdr_word[14]; (* keep *) wire pq_cyh = (hdr_word[15] == 16'd0); (* keep *) wire [3:0] pq_ck = {vhd_word[3] == 16'h7869, vhd_word[2] == 16'h7463, vhd_word[1] == 16'h656E, vhd_word[0] == 16'h6F63}; (* keep *) wire [3:0] pq_dof = {vhd_word[11] == 16'hFFFF, vhd_word[10] == 16'hFFFF, vhd_word[9] == 16'hFFFF, vhd_word[8] == 16'hFFFF}; (* keep *) wire pq_c24 = (vhd_word[24] == 16'd0); (* keep *) wire [6:0] pq_c25h = bswap16(vhd_word[25]) >> 9; (* keep *) wire [40:0] pq_clo = {vhd_word[25][0], vhd_word[25][15:8], vhd_word[26][7:0], vhd_word[26][15:8], vhd_word[27][7:0], vhd_word[27][15:8]}; (* keep *) wire pq_t30 = (vhd_word[30] == 16'd0); (* keep *) wire pq_t31 = (bswap16(vhd_word[31]) == 16'd2); (* keep *) wire [15:0] pq_cs32 = vhd_word[32]; (* keep *) wire [15:0] pq_cs33 = vhd_word[33];")
HDD_NEW_ADD = ('(* keep *) wire [40:0] pq_slo = size_lo; (* keep *) wire pq_shi = size_hi; (* keep *) wire pq_r0 = h_res0_z; (* keep *) wire pq_r1 = h_res1_z; (* keep *) wire [20:0] pq_hs = h_hsize; (* keep *) wire pq_hshz = h_hsize_hi_z; (* keep *) wire [31:0] pq_ds = h_datasz; (* keep *) wire pq_b8 = h_bps_lo_512; (* keep *) wire pq_b9 = h_bps_hi_z; (* keep *) wire [7:0] pq_spt = h_spt; (* keep *) wire pq_spth = h_spt_hi_z; (* keep *) wire pq_s11 = h_spt_w11_z; (* keep *) wire [7:0] pq_hd = h_heads; (* keep *) wire pq_hdh = h_heads_hi_z; (* keep *) wire pq_h13 = h_heads_w13_z; (* keep *) wire [15:0] pq_cy = h_cyls; (* keep *) wire pq_cyh = h_cyls_hi_z; (* keep *) wire [3:0] pq_ck = v_cookie_w; (* keep *) wire [3:0] pq_dof = v_dof_w; (* keep *) wire pq_c24 = v_cur_w24_z; (* keep *) wire [6:0] pq_c25h = v_cur_w25_hi; (* keep *) wire [40:0] pq_clo = v_cur_lo; (* keep *) wire pq_t30 = v_type_hi_z; (* keep *) wire pq_t31 = v_type_lo_2; (* keep *) wire [15:0] pq_cs32 = v_csum_w32; (* keep *) wire [15:0] pq_cs33 = v_csum_w33;')
HPS_STAGE = ("  reg hs_ack = 1'b0, hs_wr = 1'b0;\n  reg [12:0] hs_addr = 13'd0;\n  reg [15:0] hs_dout = 16'd0;\n"
             "  always @(posedge clk) begin hs_ack <= sd_ack; hs_wr <= sd_buff_wr; "
             "hs_addr <= sd_buff_addr; hs_dout <= sd_buff_dout; end\n")
HPS_NAMES = (("sd_ack", "hs_ack"), ("sd_buff_wr", "hs_wr"), ("sd_buff_addr", "hs_addr"),
             ("sd_buff_dout", "hs_dout"))
FIR_OLD_ADD = " ".join("(* keep *) wire [31:0] pq_m%d = {ram_r[%d], ram_l[%d]};" % (k, k, k) for k in range(32))
FIR_NEW_ADD = " ".join("(* keep *) wire [31:0] pq_m%d = ram[%d];" % (k, k) for k in range(32))
DMAC_OLD_ADD = " ".join("(* keep *) wire [39:0] pq_o%d = {org_c1[%d], org_c0[%d], org_a2[%d], org_a1[%d], "
                        "org_a0[%d]};" % ((k,) * 6) for k in range(4)) + " (* keep *) wire [39:0] pq_q = org_q;"
DMAC_NEW_ADD = " ".join("(* keep *) wire [39:0] pq_o%d = {org_c1[%d], org_lo[%d]};" % (k, k, k)
                        for k in range(4)) + " (* keep *) wire [39:0] pq_q = org_q;"
MS_CUT = tuple("src/pc9821/%s.sv" % m for m in (
    "core/pc9821_reset_tree", "core/pc9821_rom_loader", "core/pc9821_window_responder",
    "core/pc9821_memory_map", "core/pc9821_open_bus", "video/pc9821_pegc", "core/pc9821_gvram_mem",
    "core/pc9821_gvram_share", "core/pc9821_gvram_arb", "core/pc9821_pegc_scan",
    "core/pc9821_gvram_scan", "video/pc9821_grcg", "core/pc9821_egc", "core/pc9821_pegc_xe10_pace",
    "core/pc9821_pegc_storebuf"))
RT_LIVE = " ".join("(* keep *) wire rt_l%d = (2'(2'd%d - rt_rd[1:0]) < (rt_wr - rt_rd));" % (k, k)
                   for k in range(4))
RT_BC = " assign mem_burstcount = (!mem_write && (mem_bc_raw > 8'd4)) ? 8'd4 : mem_bc_raw;"
RT_OLD_ADD = (RT_LIVE + " (* keep *) wire [7:0] rl_v = rt_left; "
              + " ".join("(* keep *) wire [7:0] rb%d_v = rt_l%d ? rt_beats[%d] : 8'd0;" % (k, k, k)
                         for k in range(4))
              + " (* keep *) wire inv_r = (rt_left <= 8'd4) && "
              + " && ".join("(!rt_l%d || (rt_beats[%d] <= 8'd4))" % (k, k) for k in range(4))
              + "; (* keep *) wire inv_h = 1'b1;" + RT_BC)
RT_NEW_ADD = (RT_LIVE + " (* keep *) wire [7:0] rl_v = {5'd0, rt_left}; "
              + " ".join("(* keep *) wire [7:0] rb%d_v = rt_l%d ? {5'd0, rt_beats[%d]} : 8'd0;" % (k, k, k)
                         for k in range(4))
              + " (* keep *) wire inv_r = 1'b1; (* keep *) wire inv_h = (head_cpu_r == (!rt_empty && "
              "!rt_head_dma));" + RT_BC)
PROOFS = {
    "loader_splice": ("src/pc9821/core/pc9821_rom_loader.sv", "0b3ef566~", "0b3ef566",
                      dict(gate_vec=(("pack_base", "[31:0]", "{pack_base_in[31:20], 20'd0}"),
                                     ("shadow_base", "[31:0]", "{shadow_base_in[31:15], 15'd0}")),
                           blacklist=("tee_addr",),
                           old_add="(* keep *) wire [31:0] tee_v = tee_needed ? tee_addr : 32'd0;",
                           new_add="(* keep *) wire [31:0] tee_v = tee_needed ? tee_addr : 32'd0;"),
                      [("mem_addr <= {pack_base[31:20], stage_off[19:0]};",
                        "mem_addr <= {pack_base[31:19], stage_off[18:0]};"),
                       ("tee_addr   <= {shadow_base[31:15], stage_off[14:0]};",
                        "tee_addr   <= {shadow_base[31:16], stage_off[15:0]};")]),
    "ms_ank_mib": ("src/pc9821/core/pc9821_memory_subsystem.sv", "0b3ef566~", "0b3ef566",
                   dict(cut=MS_CUT, gate_vec=(("pack_base", "[31:0]", "{pack_base_in[31:20], 20'd0}"),)),
                   [("(load_addr[19:12] == 8'h30)", "(load_addr[18:12] == 7'h30)"),
                    ("(load_addr[31:20] == pack_base[31:20]) && ", ""),
                    ("{7'd0, load_addr[11:1]}", "{7'd0, load_addr[12:2]}")]),
    "ms_rt_head": ("src/pc9821/core/pc9821_memory_subsystem.sv", "1bf0ccab~", "1bf0ccab",
                   dict(cut=MS_CUT, blacklist=("rt_left",) + tuple("rt_beats[%d]" % k for k in range(4)),
                        both_subst=(("  assign mem_burstcount = owner_is_load ? load_burstcount :",
                                     "  wire [7:0] mem_bc_raw = owner_is_load ? load_burstcount :"),),
                        old_add=RT_OLD_ADD, new_add=RT_NEW_ADD),
                   [("(read_accept && (rt_wr[1:0] == rt_rd_nx[1:0]))", "(read_accept && (rt_wr[1:0] == rt_rd[1:0]))"),
                    ("      head_cpu_r <= (rt_wr_nx != rt_rd_nx) && !rt_dma_nx;",
                     "      head_cpu_r <= (rt_wr_nx != rt_rd_nx) && !rt_dma[rt_rd_nx[1:0]];"),
                    ("  wire [2:0] rt_wr_nx   = read_accept ? (rt_wr + 3'd1) : rt_wr;",
                     "  wire [2:0] rt_wr_nx   = (read_accept && !owner_is_dma) ? (rt_wr + 3'd1) : rt_wr;"),
                    ("(rt_left != 3'd0) && head_done;", "(rt_left != 3'd0);"),
                    ("? 3'd1 : mem_burstcount[2:0];", "? 3'd1 : {1'b0, mem_burstcount[1:0]};")]),
    "share_vq_load": ("src/pc9821/core/pc9821_gvram_share.sv", "eaa0e359~", "eaa0e359",
                      dict(blacklist=tuple(n.strip() for n in "vq_write, vq_route_egc, vq_route_grcg, vq_page, vq_plane, vq_offset, vq_din, vq_din_z, vq_din_f, vq_be".split(",")),
                           old_add="(* keep *) wire [64:0] vq_obs = gdc_own_q ? {vq_write, vq_route_egc, vq_route_grcg, vq_page, vq_plane, vq_offset, vq_din, vq_din_z, vq_din_f, vq_be} : 65'd0;",
                           new_add="(* keep *) wire [64:0] vq_obs = gdc_own_q ? {vq_write, vq_route_egc, vq_route_grcg, vq_page, vq_plane, vq_offset, vq_din, vq_din_z, vq_din_f, vq_be} : 65'd0;"),
                      [("    if (!gdc_own_q) begin", "    if (1'b1) begin"),
                       ("      vq_offset     <= gdc_offset;", "      vq_offset     <= gdc_offset ^ 15'd1;")]),
    "scan_fetch_off": ("src/pc9821/core/pc9821_gvram_scan.sv", "93d16d0d~", "93d16d0d",
                       dict(blacklist=("line_base_q", "fetch_off_q"),
                            old_add="(* keep *) wire [14:0] off_v = line_base_q + {8'd0, fetch_col}; "
                                    "(* keep *) wire inv_s = !fetch_active || (fetch_col < 7'd80);",
                            new_add="(* keep *) wire [14:0] off_v = fetch_off_q; (* keep *) wire inv_s = 1'b1;"),
                       [("        fetch_off_q <= fetch_off_q + 15'd1;", "        fetch_off_q <= fetch_off_q + 15'd2;"),
                        ("        if (fetch_col == LINE_COLS - 7'd1) fetch_active <= 1'b0;",
                         "        if (fetch_col == LINE_COLS) fetch_active <= 1'b0;"),
                        ("  wire fetch_req = fetch_active && !scan_tick;",
                         "  wire fetch_req = fetch_active && !scan_tick && !scan_arm;")]),
    "dmac_cur_addr": ("src/pc9821/core/pc9821_dmac.sv", "d7d1e37b~", "d7d1e37b",
                      dict(old_add="(* keep *) wire inv_d = 1'b1;",
                           new_add="(* keep *) wire inv_d = (cur_addr_q == ch_addr[cur]);"),
                      [("      cur_addr_nx[30:24] = 7'd0;", "      ;"),
                       ("    else if (cpu_master)", "    else if (1'b0)"),
                       ("  wire [1:0] cur_nx = (state == S_IDLE && any_want) ? (want[0] ? 2'd0 : want[1] ? 2'd1 :",
                        "  wire [1:0] cur_nx = (state == S_IDLE && any_want) ? (want[1] ? 2'd1 : want[0] ? 2'd0 :"),
                       ("      cur_addr_nx = addr_hit ? addr_cpu_val : addr_base;    // cur_nx == cur here",
                        "      cur_addr_nx = addr_base;")]),
    "dmac_addr_base": ("src/pc9821/core/pc9821_dmac.sv", "b61f5ba0~", "b61f5ba0",
                       dict(old_add="(* keep *) wire inv_d = (cur_addr_q == ch_addr[cur]);",
                            new_add="(* keep *) wire inv_d = 1'b1;"),
                       [("                        : (ch_mode[cur][5] ? (cur_addr_q - 31'd1)",
                         "                        : (ch_mode[cur][5] ? (cur_addr_q - 31'd2)"),
                        ("                                           : (cur_addr_q + 31'd1));",
                         "                                           : (cur_addr_q + {30'd0, !cur[0]}));"),
                        ("      cur_addr_nx[30:24] = 7'd0;", "      ;")]),
    **{"mpu_hclk_eq_%s" % tag: ("src/pc9821/core/pc9821_mpu.sv", "ce8c458a~", "ce8c458a",
                               dict(with_files=("src/common/uart_tx_V2.v",), params=(("SYS_CLOCK_HZ", hz),),
                                    old_add="(* keep *) wire inv_h = (hclk_sub < HCLK_STEP_CYCLES) && "
                                            "(hclk_quarter != 7'd0) && (hclk_quarter <= 7'd64) && "
                                            "(!hclk_on || (hclk_tick < hclk_step_eff));",
                                    new_add="(* keep *) wire inv_h = 1'b1;"),
                               [("  wire hclk_sub_last = (hclk_sub == HCLK_STEP_CYCLES - 20'd1);",
                                 "  wire hclk_sub_last = (hclk_sub == HCLK_STEP_CYCLES - 20'd2);"),
                                ("(hclk_tick + 7'd1 == hclk_step_eff);", "(hclk_tick == hclk_step_eff);"),
                                ("        hclk_tick    <= 7'd0;\n        // The dither phase runs on",
                                 "        // The dither phase runs on")])
       for tag, hz in (("90m", "90000000"), ("50m", "50000000"))},
    "mpu_tx_narrow": ("src/pc9821/core/pc9821_mpu.sv", "89908e941~", "89908e941",
                      dict(with_files=("src/common/uart_tx_V2.v",),
                           blacklist=("tx_wr", "tx_rd", "tx_cnt", "burst_end", "host_cnt"),
                           old_add="(* keep *) wire [4:0] pq_tw = tx_wr[4:0]; (* keep *) wire [4:0] pq_tr = tx_rd[4:0]; "
                                   "(* keep *) wire [5:0] pq_tc = tx_cnt[5:0]; (* keep *) wire [5:0] pq_be = burst_end[5:0]; "
                                   "(* keep *) wire inv_t = (tx_cnt <= 7'd32) && (burst_end <= tx_cnt);",
                           new_add="(* keep *) wire [4:0] pq_tw = tx_wr; (* keep *) wire [4:0] pq_tr = tx_rd; "
                                   "(* keep *) wire [5:0] pq_tc = tx_cnt; (* keep *) wire [5:0] pq_be = burst_end; "
                                   "(* keep *) wire inv_t = 1'b1;"),
                      [("(host_cnt >= 6'd16)", "(host_cnt >= 6'd17)"),
                       ("wire tx_room  = (tx_cnt != TX_DEPTH[5:0]);", "wire tx_room  = (tx_cnt != 6'd31);"),
                       ("burst_end <= tx_cnt + 6'd1 - {5'd0, tx_pop};", "burst_end <= tx_cnt + 6'd2 - {5'd0, tx_pop};"),
                       ("wire [5:0] host_cnt = tx_cnt - burst_end;", "wire [5:0] host_cnt = tx_cnt - burst_end - 6'd1;")]),
    # shadow_base is pack_base + 0x15_8000 and pack_base one of size_code_bytes(ram_size_max), held for a download.
    **{"loader_tee_%s" % tag: ("src/pc9821/core/pc9821_rom_loader.sv", "a79275b6d~", "a79275b6d",
                               dict(gate_vec=(("shadow_base", "[31:0]", sb),), blacklist=("tee_addr",),
                                    old_add="(* keep *) wire inv_t = !((state == S_PACK) || (state == S_GAP)) || "
                                            "!tee_needed || (tee_addr == {shadow_base[31:15], mem_addr[14:0]});",
                                    new_add="(* keep *) wire inv_t = 1'b1;"),
                               [("mem_addr  <= {shadow_base[31:15], mem_addr[14:0]};",
                                 "mem_addr  <= {shadow_base[31:16], mem_addr[15:0]};"),
                                ("mem_addr  <= {shadow_base[31:15], mem_addr[14:0]};",
                                 "mem_addr  <= {shadow_base[31:15], 15'd0};")])
       for tag, sb in (("16m", "32'h0115_8000"), ("32m", "32'h0215_8000"), ("96m", "32'h0615_8000"))},
    **{"calendar_regs_%s" % tag: ("src/pc9821/rtc/pc9821_calendar.sv", "e34ec3cf~", "e34ec3cf",
                                  dict(params=(("SYS_CLOCK_HZ", hz),), blacklist=("tick_div", "tick_low"),
                                       old_add="(* keep *) wire inv_c = (tick_div <= 23'(TICK64_N - 1)) && "
                                               "(tick_low <= 16'(TICK_LOW_N)); (* keep *) wire [22:0] td_v = "
                                               "tick_div; (* keep *) wire [15:0] tl_v = tick_low; "
                                               "(* keep *) wire inv_r = 1'b1;",
                                       new_add="(* keep *) wire inv_c = 1'b1; (* keep *) wire [22:0] td_v = "
                                               "23'(tick_div); (* keep *) wire [15:0] tl_v = 16'(tick_low); "
                                               "(* keep *) wire inv_r = (tick_step_r == (tick_div == "
                                               "TICK_W'(TICK64_N - 1))) && (hz_wrap_r == (hz_div == HZ_DIV_MAX));"),
                                  [("      tick_step_r <= !tick_step && (tick_div == TICK_W'(TICK64_N - 2));",
                                    "      tick_step_r <= !tick_step && (tick_div == TICK_W'(TICK64_N - 3));"),
                                   ("      hz_wrap_r <= rtc_load ? 1'b0 : ts_load ? ts_sec_tc :",
                                    "      hz_wrap_r <= rtc_load ? 1'b0 : ts_load ? 1'b0 :"),
                                   ("  localparam integer TICK_W = (TICK64_N > 1) ? $clog2(TICK64_N) : 1;",
                                    "  localparam integer TICK_W = (TICK64_N > 1) ? $clog2(TICK64_N) - 1 : 1;"),
                                   ("(tick_low != '0) ? (tick_low - TICK_LOW_W'(1)) : '0;",
                                    "(tick_low != '0) ? (tick_low - TICK_LOW_W'(1)) : TICK_LOW_W'(1);")])
       for tag, hz in (("90m", "90000000"), ("50m", "50000000"))},
    **{"pic_onehot_%s" % tag: ("src/pc9821/interrupts/pc9821_pic.sv", "54366a79~", "54366a79",
                              dict(params=prm,
                                   new_subst=(("    output wire       int_hi7,\n", ""),
                                              ("  assign int_hi7 = highest_oh[7];", "  wire hi7_w = highest_oh[7];")),
                                   old_add="(* keep *) wire hi7_v = (highest == 3'd7) && highest_valid; "
                                           "(* keep *) wire hi7_x = (highest == 3'd7);",
                                   new_add="(* keep *) wire hi7_v = hi7_w; (* keep *) wire hi7_x = hi7_w;"),
                              [("  wire    [7:0] pend_ge_oh  = pend_ge & (~pend_ge + 8'd1);",
                                "  wire    [7:0] pend_ge_oh  = pend_ge & ~(pend_ge - 8'd2);"),
                               ("    highest_oh    = (|pend_ge) ? pend_ge_oh : pend_all_oh;",
                                "    highest_oh    = (|pending) ? pend_ge_oh : pend_all_oh;"),
                               ("highest_oh[7] | highest_oh[6] | highest_oh[3] | highest_oh[2],",
                                "highest_oh[7] | highest_oh[6] | highest_oh[3] | highest_oh[1],"),
                               ("            if (highest_oh[k]) isr[k] <= 1'b1;", "            if (highest_oh[k]) isr <= isr | highest_oh;")])
       for tag, prm in (("default", ()),
                        ("master", (("CASCADE_IRQ", "7"), ("WD_MASK", "8'hC3"), ("WD_UNMASKED", "8'h83"))),
                        ("slave", (("BASE_VEC", "8'h10"), ("WD_MASK", "8'h9A"), ("WD_UNMASKED", "8'h10"),
                                   ("WD_FILTER", "8'h10"))))},
    "pic_hi7_cascade": ("src/pc9821/interrupts/pc9821_interrupts.sv", "54366a79~", "54366a79",
                        dict(with_files=("src/pc9821/interrupts/pc9821_pic.sv", "src/pc9821/timers/pc9821_pit.sv",
                                         "src/pc9821/interrupts/pc9821_inta_bridge.sv")),
                        [("  wire cascade_ack = pic_ack && master_hi7;",
                          "  wire cascade_ack = pic_ack && master_irq[2] && master_irq[1];")]),
    **{"mouse_pm1_%s" % tag: ("src/pc9821/input/pc9821_mouse.sv", "562742e0~", "562742e0",
                             dict(params=(("SYS_CLOCK_HZ", hz),)),
                             [("  localparam [31:0] PM1_2 = (TICKS_120HZ << 2) - 32'd1;",
                               "  localparam [31:0] PM1_2 = (TICKS_120HZ << 2) - 32'd2;"),
                              ("                                      (timing == 2'd1) ? PM1_1[MOUSE_TICK_W-1:0] :",
                               "                                      (timing == 2'd1) ? PM1_3[MOUSE_TICK_W-1:0] :")])
       for tag, hz in (("90m", "90000000"), ("50m", "50000000"), ("120m", "120000000"))},
    **{"fir_mirror_engine_%s" % tag: ("src/pc9821/audio/pc9821_audio_fir_engine.sv", "29165795~", "29165795",
                                     dict(params=prm, old_add=FIR_NEW_ADD, new_add=FIR_NEW_ADD),
                                     [("    wire [11:0] midx = (MIRROR != 0 && idx > MID_W) ? ((MID_W + MID_W) - idx) : idx;",
                                       "    wire [11:0] midx = (MIRROR == 0 && idx > MID_W) ? ((MID_W + MID_W) - idx) : idx;")])
       for tag, prm in (("b", ()), ("a", (("TAPS", "16"), ("CMIRROR", "15"), ("HOLD_OUT", "0"), ("SAT", "0"))))},
    "fir_mirror_cic4": ("src/pc9821/audio/pc9821_audio_cic4.sv", "29165795~", "29165795",
                        dict(with_files=("src/pc9821/audio/pc9821_audio_fir_engine.sv",), const_ff=True,
                             blacklist=("coef_addr", "coef_q", "u_fir_a.coef_addr", "u_fir_a.midx",
                                        "u_fir_a.coef_data", "u_fir_a.idx", "u_fir_a.kk", "u_fir_a.pm_l",
                                        "u_fir_a.pm_r")),
                        [("        coeff[14] = 18'sd640;     // h14 =   5 << 7",
                          "        coeff[14] = 18'sd641;     // h14 =   5 << 7"),
                         ("        .start(start), .start_addr(saddr), .phase(3'd0),",
                          "        .start(start), .start_addr(saddr), .phase(3'd1),")]),
    "atapi_hps_stage": ("src/pc9821/storage/pc9821_atapi.sv", "65bc7dfe~", "65bc7dfe",
                        dict(with_files=("src/pc9821/common/pc9821_static_stage.sv",),
                             old_stage=(HPS_STAGE, HPS_NAMES, ())),
                        [("  wire e_done = (e_st == E_STREAM) && !hs_ack;",
                          "  wire e_done = (e_st == E_STREAM) && !sd_ack;"),
                         ("      E_WAIT: if (hs_ack) begin sd_rd <= 1'b0; e_st <= E_STREAM; end",
                          "      E_WAIT: if (sd_ack) begin sd_rd <= 1'b0; e_st <= E_STREAM; end"),
                         ("  wire [12:0] e_rel = hs_addr - {4'd0, e_w0};",
                          "  wire [12:0] e_rel = sd_buff_addr - {4'd0, e_w0};")]),
    "block_io_hps_stage": ("src/pc9821/storage/pc9821_block_io.sv", "acc0ffbf~", "acc0ffbf",
                           dict(old_stage=(HPS_STAGE, HPS_NAMES, ("assign buf_rd_addr = sd_buff_addr[7:0];",))),
                           [("  wire fetch_ack_done = fetch_active && (fetch_st == F_ACKED) && !hs_ack;",
                             "  wire fetch_ack_done = fetch_active && (fetch_st == F_ACKED) && !sd_ack;"),
                            ("  assign buf_data = (serve_st == S_REPLAY) ? cache_q : hs_dout;",
                             "  assign buf_data = (serve_st == S_REPLAY) ? cache_q : sd_buff_dout;"),
                            ("  assign buf_rd_addr = sd_buff_addr[7:0];", "  assign buf_rd_addr = hs_addr[7:0];")]),
    "storebuf_pair_facts": ("src/pc9821/core/pc9821_pegc_storebuf.sv", "c1d3cf97~", "c1d3cf97", dict(),
                            [("    nx_fresh_i <= 3'(wp - 3'd1);", "    nx_fresh_i <= wp;"),
                             ("  wire        fresh_adj = ({1'b0, last_addr} == ({1'b0, prev_addr} + 18'd1));   // 18 bits, as at the allocation",
                              "  wire        fresh_adj = (last_addr == (prev_addr + 17'd1));"),
                             ("    nx_fresh   <= !reset && alloc_now;", "    nx_fresh   <= alloc_now;"),
                             ("  wire        fresh_sm  = (last_addr[16:8] == prev_addr[16:8]);",
                              "  wire        fresh_sm  = (last_addr[16:9] == prev_addr[16:9]);")]),
    "pcm86_rdptr": ("src/pcm86/pc9821_pcm86.sv", "849c0e0a~", "849c0e0a",
                    dict(with_files=("src/pcm86/pc9821_pcm86_buf.sv",)),
                    [("wire [14:0] rdptr = wrptr - count[14:0];",
                      "wire [14:0] rdptr = wrptr - count[14:0] - {14'd0, count[15]};")]),
    "calendar_tick": ("src/pc9821/rtc/pc9821_calendar.sv", "38cc050c~", "38cc050c",
                      dict(old_add="(* keep *) wire inv_tick = (tick_div <= tick_period);",
                           new_add="(* keep *) wire inv_tick = 1'b1;"),
                      [("end else if (tick_div == tick_period) begin",
                        "end else if (tick_div == (tick_period ^ 23'd2)) begin")]),
    "kbd_div_width": ("src/pc9821/input/pc9821_kbd.sv", "616d0fc5~", "616d0fc5",
                      dict(blacklist=("xfer_div", "pace_div"),
                           old_add="(* keep *) wire inv_k = (xfer_div <= XFER_TICK_CYCLES - 26'd1) && "
                                   "(pace_div <= XFER_TICK_CYCLES - 26'd1); (* keep *) wire [25:0] xd_v = "
                                   "xfer_div; (* keep *) wire [25:0] pd_v = pace_div;",
                           new_add="(* keep *) wire inv_k = 1'b1; (* keep *) wire [25:0] xd_v = "
                                   "{{(26-XFER_W){1'b0}}, xfer_div}; (* keep *) wire [25:0] pd_v = "
                                   "{{(26-XFER_W){1'b0}}, pace_div};"),
                      [("deliver_key    ? XFER_LAST :", "deliver_key    ? (XFER_LAST - XFER_ONE) :"),
                       ("(xfer_div == XFER_LAST) ? '0", "(xfer_div == (XFER_LAST - XFER_ONE)) ? '0")]),
    "window_or": ("src/pc9821/core/pc9821_window_responder.sv", "5313c45d~", "5313c45d",
                  dict(blacklist=("base_addr", "byte_index"),
                       old_add="(* keep *) wire inv_w = (base_addr[1:0] == 2'b00) && (!line_request || "
                               "base_addr[3:2] == 2'b00) && ((state == S_IDLE) || (state == S_HOLD) || (state == "
                               "S_DMA_WAIT) || (state == S_DMA_CAPTURE) || ((byte_count == "
                               "(line_request ? 5'd16 : 5'd4)) && (byte_index < byte_count))) && "
                               "(line_request || byte_index[4:2] == 3'd0); (* keep *) wire [13:0] ba_v = "
                               "base_addr; (* keep *) wire [4:0] bi_v = byte_index;",
                       new_add="(* keep *) wire inv_w = 1'b1; (* keep *) wire [13:0] ba_v = "
                               "{base_addr, 2'b00}; (* keep *) wire [4:0] bi_v = {1'b0, byte_index};"),
                  [("line_request ? (byte_index == 4'hF)", "line_request ? (byte_index == 4'hB)")]),
    "ata_block_lba": ("src/pc9821/storage/pc9821_ata.sv", "475f1d07~", "475f1d07",
                      dict(blacklist=("block_lba",),
                           old_add="(* keep *) wire [31:0] lba_q = (block_read || block_write) ? block_lba : 32'd0;",
                           new_add="(* keep *) wire [31:0] lba_q = (block_read || block_write) ? block_lba : 32'd0;"),
                      [("lba_plus1     <= 1'b1;   // block_lba = (current_lba + 1) + 1",
                        "lba_plus1     <= 1'b0;"),
                       ("lba_plus1   <= 1'b0;   // block_lba = current_lba", "lba_plus1   <= 1'b1;")]),
    "block_io_serial": ("src/pc9821/storage/pc9821_block_io.sv", "a288f1bc~", "a288f1bc",
                        dict(gate=(("req_read", "!busy"), ("req_write", "!busy")),
                             new_subst=(("parameter SERIAL_REQ = 0", "parameter SERIAL_REQ = 1"),),
                             old_add="(* keep *) wire inv_sw = (serve_st != S_WAIT);",
                             new_add="(* keep *) wire inv_sw = 1'b1;"),
                        [("wire        req_past_end  = room33[32] || (room33[31:0] == 32'd0);",
                          "wire        req_past_end  = room33[32];"),
                         ("wire [31:0] room          = room33[31:0];",
                          "wire [31:0] room          = room33[31:0] - 32'd1;")]),
    "crtc_csrr": ("src/pc9821/video/pc9821_crtc.sv", "56baf0cf~", "56baf0cf",
                  dict(with_files=CRTC_WITH,
                       old_add="(* keep *) wire inv_q = (!cmd_active || cur_cmd == 8'h06 || cur_cmd == 8'h47 || "
                               "cur_cmd == 8'h49 || cur_cmd == 8'h4B) && ((gdc_snd_cnt == 3'd0) || ((cur_cmd == "
                               "8'hE0) && (gdc_snd[0] == csr_ead[0]) && (gdc_snd[1] == csr_ead[1]) && (gdc_snd[2] "
                               "== (csr_ead2 & 8'h03)) && (gdc_snd[3] == 8'h00) && (gdc_snd[4] == 8'h00) && "
                               "(gdc_snd_ptr + gdc_snd_cnt == 3'd5) && (gdc_snd_ptr <= 3'd4)) || ((cur_cmd == "
                               "8'hC0) && (gdc_snd[0] == 8'h00) && (gdc_snd[1] == 8'h00) && (gdc_snd[2] == 8'h00) "
                               "&& (gdc_snd_ptr + gdc_snd_cnt == 3'd3) && (gdc_snd_ptr <= 3'd2))); (* keep *) wire "
                               "[2:0] k_v = (cur_cmd == 8'h47) ? 3'd0 : (cur_cmd == 8'h49) ? 3'd1 : (cur_cmd == "
                               "8'h4B) ? 3'd2 : (cur_cmd == 8'h06) ? 3'd3 : (cur_cmd == 8'hE0) ? 3'd4 : 3'd5;",
                       new_add="(* keep *) wire inv_q = 1'b1; (* keep *) wire [2:0] k_v = cur_k;"),
                  [("(gdc_snd_ptr == 3'd2) ? (csr_ead2 & 8'h03)", "(gdc_snd_ptr == 3'd2) ? (csr_ead2 & 8'h07)"),
                   ("(cur_k == 3'd1 || cur_k == 3'd2) ? 3'd3 : 3'd1", "(cur_k == 3'd1) ? 3'd3 : 3'd1")]),
    "crtc_epoch": ("src/pc9821/video/pc9821_crtc.sv", "bfa2502f~", "bfa2502f",
                   dict(with_files=CRTC_WITH, blacklist=("cfg_epoch", "cfg_epoch_snap"),
                        old_add="(* keep *) wire [7:0] ep_d = cfg_epoch - cfg_epoch_snap; (* keep *) wire inv_e "
                                "= ((cfg_ack == cfg_ack_sync[0]) || (ep_d <= 8'd1)) && ((cfg_ack_sync[0] == "
                                "cfg_ack_sync[1]) || (ep_d <= 8'd2)) && ((cfg_ack_sync[1] == cfg_ack_seen) || "
                                "(ep_d <= 8'd3)); (* keep *) wire [1:0] ep_v = cfg_epoch[1:0]; (* keep *) wire "
                                "[1:0] sn_v = cfg_epoch_snap[1:0];",
                        new_add="(* keep *) wire inv_e = 1'b1; (* keep *) wire [1:0] ep_v = cfg_epoch; "
                                "(* keep *) wire [1:0] sn_v = cfg_epoch_snap;"),
                   [("else if (cfg_ack_edge && (cfg_epoch == cfg_epoch_snap)) cfg_dirty <= 1'b0;",
                     "else if (cfg_ack_edge && (cfg_epoch[0] == cfg_epoch_snap[0])) cfg_dirty <= 1'b0;")]),
    "hdd_fields": ("src/pc9821/storage/pc9821_hdd_image.sv", "c4e84041~", "c4e84041",
                   dict(abstract_mul=True, old_add=HDD_OLD_ADD, new_add=HDD_NEW_ADD),
                   [("8'd8:  h_bps_lo_512  <= (a_buf_data == 16'd512);",
                     "8'd8:  h_bps_lo_512  <= (a_buf_data == 16'd256);"),
                    ("(v_cur_lo[8:0] == 9'd0) && (v_cur_lo != 41'd0) && vhd_cur_hi_z &&",
                     "(v_cur_lo[8:0] == 9'd0) && vhd_cur_hi_z &&"),
                    ("wire hdr_total_ok  = !size_hi && (size_lo[40:33] == 8'd0) &&",
                     "wire hdr_total_ok  = !size_hi && (size_lo[40:34] == 7'd0) &&")]),
    "fir_hist_pack": ("src/pc9821/audio/pc9821_audio_fir_engine.sv", "c2f5158e~", "c2f5158e",
                      dict(old_add=FIR_OLD_ADD, new_add=FIR_NEW_ADD),
                      [("ram[wr_addr] <= {wr_r, wr_l};", "ram[wr_addr] <= {wr_l, wr_r};"),
                       ("{q_r, q_l} <= ram[tap_addr];", "{q_l, q_r} <= ram[tap_addr];")]),
    "dmac_org_pack": ("src/pc9821/core/pc9821_dmac.sv", "c2f5158e~", "c2f5158e",
                      dict(old_add=DMAC_OLD_ADD, new_add=DMAC_NEW_ADD,
                           blacklist=("org_qa0", "org_qa1", "org_qa2", "org_qc0", "org_qlo")),
                      [("if (org_wl[2]) org_lo[org_wa][2] <= din;", "if (org_wl[2]) org_lo[org_wa][3] <= din;"),
                       ("    org_qlo <= org_lo[cur];", "    org_qlo <= org_lo[org_wa];")]),
    # mem2reg on both copies: a $mem and a register list differ only on an out-of-range f_ent
    # (6, 7), which the old copy's induction cannot exclude.
    "spb_ram_next": ("src/pc9821/audio/pc9821_adpcmb_ram.sv", "ebe03086~", "ebe03086",
                     dict(both_subst=(("reg  [3:0] e_vb  [0:NE];", "(* mem2reg *) reg  [3:0] e_vb  [0:NE];"),)),
                     [("(e_d[ki] && !(wb_go && (wb_idx == ki[2:0])));",
                       "e_d[ki]) && !(wb_go && (wb_idx == ki[2:0]));"),
                      ("strobe ? ((kr == 4) || ((kr != 1) && kv[kr])) :", "strobe ? ((kr == 4) || kv[kr]) :"),
                      ("wt_v <= w_set || (wt_v && f_resp);", "wt_v <= w_set;"),
                      ("            end else\n                rd_want <= rd_want && !rd_take;",
                       "            end else\n                rd_want <= rd_want;"),
                      ("(a_go   && (a_vict == ki[2:0])) ? 4'd0 : e_vb[ki]) |",
                       "(a_go   && (a_vict == ki[2:0])) ? 4'd0 : e_vb[ki]) &")]),
}


def run_recorded(names, plants=True):
    bad = 0
    for n in names:
        rel, ro, rn, opts, pl = PROOFS[n]
        ok, msg = prove(rel, ro, None, 2, new_rev=rn, **opts)
        print("%-16s %s vs %s: %s (%s)" % (n, rn, ro, "PROVEN" if ok else "NOT proven", msg))
        bad += not ok
        for a_, b_ in (pl if plants else []):
            pok, _ = prove(rel, ro, (a_, b_), 2, new_rev=rn, **opts)
            print("  plant %-60s %s" % (b_.strip()[:60], "NOT caught" if pok else "caught"))
            bad += pok
    return bad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("file", nargs="?")
    ap.add_argument("--old", default="bf1b6650")
    ap.add_argument("--plant", help="OLD=>NEW text mutation of the new file (must FAIL)")
    ap.add_argument("--seq", type=int, default=2)
    ap.add_argument("--proof", action="append", default=[],
                    help="run a recorded proof and its plants (a PROOFS name, or `all`)")
    ap.add_argument("--new", dest="new_rev", help="the new side from this revision (default: the working tree)")
    ap.add_argument("--with", dest="with_files", action="append", default=[],
                    help="a submodule file both revisions instantiate (repo-relative; repeatable)")
    ap.add_argument("--old-add", default="", help="text (or @FILE) pasted before the old copy's endmodule")
    ap.add_argument("--new-add", default="", help="text (or @FILE) pasted before the new copy's endmodule")
    ap.add_argument("--blacklist", action="append", default=[],
                    help="a signal name equiv_make must not pair (repeatable)")
    ap.add_argument("--abstract-mul", action="store_true",
                    help="replace every {..} * {..} product by {..} ^ {..} in both copies (see prove())")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--gvline", action="store_true",
                    help="prove pc9821_system's GVRAM line counter on the CRTC's HTOT_M1 (prove_gvline) and its plants")
    ap.add_argument("--pair", action="store_true",
                    help="prove the GRCG + arbiter pair (tools/equiv/grcg_arb_pair.sv) at --old")
    a = ap.parse_args()
    if a.proof:
        names = sorted(PROOFS) if "all" in a.proof else a.proof
        bad = run_recorded(names)
        print("check_seq_equiv: recorded proofs %s" % ("FAIL" if bad else "PASS"))
        sys.exit(1 if bad else 0)
    if a.gvline:
        ok, msg = prove_gvline()
        print("check_seq_equiv: the GVRAM line counter on HTOT_M1 == on HTOTAL - 1: %s"
              % ("PROVEN" if ok else "NOT proven\n" + msg))
        bad = not ok
        for pl in GV_PLANTS:
            pok, _ = prove_gvline(pl)
            print("  plant %-60s %s" % (" ".join(pl[2].split())[:60], "NOT caught" if pok else "caught"))
            bad += pok
        sys.exit(1 if bad else 0)
    if a.pair:
        rev = a.old if a.old != "bf1b6650" else PAIR_REV
        ok, msg = prove_pair(rev, seq=a.seq, new_rev=a.new_rev)
        print("check_seq_equiv: grcg+arb pair %s vs %s: %s (%s)" % (a.new_rev or "(working tree)", rev,
                                                                   "PROVEN" if ok else "NOT proven", msg))
        bad = not ok
        gok, gmsg = prove_gmem_mask()
        print("check_seq_equiv: pc9821_gvram_mem observes port A only through the masked view: %s"
              % ("PROVEN" if gok else "NOT proven\n" + gmsg))
        bad += not gok
        sok, smsg = prove_share_flags()
        print("check_seq_equiv: the share's datum flags == the bytes of its gvr_din: %s"
              % ("PROVEN" if sok else "NOT proven\n" + smsg))
        bad += not sok
        if a.selftest:
            for pl in PAIR_PLANTS:
                pok, _ = prove_pair(rev, pl, a.seq, a.new_rev)
                print("  plant %-60s %s" % (pl[2].strip()[:60], "NOT caught" if pok else "caught"))
                bad += pok
            for pl in GMEM_PLANTS:
                pok, _ = prove_gmem_mask(pl)
                print("  plant %-60s %s" % (pl[1].strip()[:60], "NOT caught" if pok else "caught"))
                bad += pok
            for pl in SHARE_PLANTS:
                pok, _ = prove_share_flags(pl)
                print("  plant %-60s %s" % (pl[1].strip()[:60], "NOT caught" if pok else "caught"))
                bad += pok
        sys.exit(1 if bad else 0)
    if a.selftest:
        bad = 0
        ok, msg = prove_pair(PAIR_REV, seq=a.seq)
        print("%-45s %s  %s" % ("grcg+arb pair vs " + PAIR_REV, "PROVEN" if ok else "FAILED", msg))
        bad += not ok
        for pl in PAIR_PLANTS:
            pok, _ = prove_pair(PAIR_REV, pl, a.seq)
            print("  plant %-60s %s" % (pl[2].strip()[:60], "NOT caught" if pok else "caught"))
            bad += pok
        ok, msg = prove_gvline()
        print("%-45s %s" % ("gvram line counter on HTOT_M1", "PROVEN" if ok else "FAILED\n" + msg))
        bad += not ok
        for pl in GV_PLANTS:
            pok, _ = prove_gvline(pl)
            print("  plant %-60s %s" % (" ".join(pl[2].split())[:60], "NOT caught" if pok else "caught"))
            bad += pok
        for nrev, orev in PAIR_HISTORY:
            ok, msg = prove_pair(orev, seq=a.seq, new_rev=nrev)
            print("%-45s %s  %s" % ("grcg+arb pair %s vs %s" % (nrev, orev), "PROVEN" if ok else "FAILED", msg))
            bad += not ok
        print("check_seq_equiv: selftest %s" % ("FAIL" if bad else "PASS"))
        sys.exit(1 if bad else 0)
    if not a.file:
        ap.error("a FILE (repo-relative) or --selftest is required")
    plant = tuple(a.plant.split("=>", 1)) if a.plant else None
    def txt(v):
        return open(v[1:]).read() if v.startswith("@") else v
    ok, msg = prove(a.file, a.old, plant, a.seq, a.with_files, txt(a.old_add), txt(a.new_add),
                    a.blacklist, a.new_rev, abstract_mul=a.abstract_mul)
    print("check_seq_equiv: %s vs %s: %s (%s)" % (a.file, a.old, "PROVEN" if ok else "NOT proven", msg))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
