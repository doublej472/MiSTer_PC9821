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
contract on an internal net into both copies; old_subst= rewrites the old copy (ties off an input the
new side drops); async_ff= models asynchronous resets (async2sync); inline= appends a submodule file to
each copy, so both_subst can edit it; drop= removes helper modules the parameters leave unused; pkg= pastes
each listed package (at REV for the old copy) at file scope in place of the module's import of it;
strip_init drops the `initial begin ... end` blocks (an induction proof never reads power-up values).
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
    ("20d70ab39", "20d70ab39~1"),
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
    raw = {side: {rel: at_rate(t) for rel, t in files.items()} for side, files in raw.items()}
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
    (GV_SYS, "    if (rst_q[R_GVLINE] || !cpu_run) begin\n      gvram_h_count <= 10'd0;",
     "    if (rst_q[R_GVLINE]) begin\n      gvram_h_count <= 10'd0;"),
    (GV_RESEED, "    run_r <= cpu_run_ld && (run_r || fe_first);", "    run_r <= cpu_run_ld;",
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


RATE_HZ = "50_000_000"


def at_rate(text):
    """SYS_CLOCK_HZ has no usable default (0): give the copy RATE_HZ, the default of older revisions."""
    return re.sub(r"(\bparameter\b[^;,)]*\bSYS_CLOCK_HZ\s*=\s*)(?:32'd)?0\b", r"\g<1>" + RATE_HZ, text)


def pp_sv(text):
    """Rewrite an initialized `automatic reg` declaration into a declaration plus an assignment (Yosys 0.66 rejects the initialized form inside a block)."""
    return re.sub(r'automatic(\s+reg(?:\s*\[[^\]]*\])?\s+)(\w+)\s*=\s*([^;]*);',
                  r'automatic\1\2;\n            \2 = \3;', at_rate(text))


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
          both_subst=(), gate_vec=(), drop=(), old_subst=(), async_ff=False, inline=(), pkg=(), strip_init=False):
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
        k = re.search(r"^endmodule\b", t[t.index("module %s" % name):], re.M).start() + t.index("module %s" % name)
        return t[:k] + extra + "\n" + t[k:]

    def own(t, side):
        """Each copy keeps its own version of a helper module the file defines."""
        for m in drop:
            t = re.sub(r"^module\s+%s\b.*?^endmodule\b" % m, "", t, flags=re.M | re.S)
        for m in re.findall(r"^module\s+(\w+)", t, re.M):
            if not m.startswith("eqv_"):
                t = re.sub(r"\b%s\b" % m, m + side, t)
        return t
    for x, y in new_subst:
        if new.count(x) != 1:
            sys.exit("new_subst anchor must occur exactly once: %s" % x)
        new = new.replace(x, y)
    old_text = old.stdout
    for x, y in old_subst:
        if old_text.count(x) != 1:
            sys.exit("old_subst anchor must occur exactly once: %s" % x)
        old_text = old_text.replace(x, y)
    for f in inline:
        extra = "\n" + open(os.path.join(REPO, f)).read()
        old_text, new = old_text + extra, new + extra
    if strip_init:
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import iobus_formal
        old_text, new = iobus_formal.strip_initial(old_text), iobus_formal.strip_initial(new)
    for f in pkg:
        pn = os.path.basename(f).rsplit(".", 1)[0]
        imp = "  import %s::*;\n" % pn
        if old_text.count(imp) != 1 or new.count(imp) != 1:
            sys.exit("pkg: each copy must import %s once" % pn)
        po = subprocess.run(["git", "show", "%s:%s" % (rev, f)], cwd=REPO, capture_output=True, text=True,
                            check=True).stdout
        pw = (subprocess.run(["git", "show", "%s:%s" % (new_rev, f)], cwd=REPO, capture_output=True, text=True,
                             check=True).stdout if new_rev else open(os.path.join(REPO, f)).read())
        old_text = (po + "\nimport %s::*;\n" % pn + old_text.replace(imp, "")).replace(pn, pn + "_o")
        new = (pw + "\nimport %s::*;\n" % pn + new.replace(imp, "")).replace(pn, pn + "_n")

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
    old_t = env(add(both(stage(pp_sv(old_text))), old_add)).replace("module %s" % name, "module eqv_old", 1)
    new_t = env(add(both(pp_sv(new)), new_add)).replace("module %s" % name, "module eqv_new", 1)
    old_t, new_t = own(old_t, "_o"), own(new_t, "_n")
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
        # async2sync: equiv's SAT has no model for an asynchronous-reset flip-flop ($adff).
        script = ("read_verilog -sv old.sv new.sv %s; %s%sproc; %sopt_clean; memory; flatten; memory; %s%s"
                  "equiv_make %seqv_old eqv_new eq; hierarchy -top eq; "
                  "equiv_simple -seq %d; equiv_induct -seq %d; equiv_status -assert"
                  % (" ".join(wnames), cp, "hierarchy; " if wnames else "", "async2sync; " if async_ff else "",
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
# jt08_adpcm_cnt with its clr port driving jt10_adpcm, as jt08_adpcm_drvA.v wires them (data left free).
# pq_rs counts enables since a reset; the stale clr5 is masked for the one enable it sits in each stage.
CNT_ADD = ("reg [1:0] pq_rs; always @(posedge clk or negedge rst_n) if (!rst_n) pq_rs <= 2'd0; "
           "else if (cen && (pq_rs != 2'd3)) pq_rs <= pq_rs + 2'd1; "
           "wire dz0, dz1, dz2; jt10_adpcm u_dec(.rst_n(rst_n), .clk(clk), .cen(cen), .data(dec_data), "
           ".chon(decon), .clr(clr), .pcm(dec_pcm), .pq_z0(dz0), .pq_z1(dz1), .pq_z2(dz2)); "
           "(* keep *) wire pq_c5 = (pq_rs == 2'd0) ? 1'b0 : clr5; "
           "(* keep *) wire pq_c6 = (pq_rs == 2'd1) ? 1'b0 : clr6; "
           "(* keep *) wire pq_c1 = (pq_rs == 2'd2) ? 1'b0 : clr1; ")
CNT_OPTS = dict(
    async_ff=True, inline=("src/opna/jt12/hdl/adpcm/jt10_adpcm.v",),
    with_files=("src/opna/jt12/hdl/adpcm/jt10_adpcma_lut.v",),
    both_subst=(("    output            clr,      // inform the decoder that a new section begins\n",
                 "    input      [ 3:0] dec_data,\n    output signed [15:0] dec_pcm,\n"),
                ("assign clr      = clr1;", "wire   clr      = clr1;"),
                ("    output signed [15:0] pcm\n);", "    output signed [15:0] pcm,\n    output pq_z0, pq_z1, pq_z2\n);"),
                ("endmodule // jt10_adpcm ",
                 "assign pq_z0 = (x5 == 0) && (x6 == 0) && (step5 == 0) && (step6 == 0);\n"
                 "assign pq_z1 = (x6 == 0) && (x1 == 0) && (step6 == 0) && (step1 == 0);\n"
                 "assign pq_z2 = (x1 == 0) && (step1 == 0);\nendmodule ")),
    blacklist=("clr5", "clr6", "clr1", "clr", "u_dec.clr"),
    old_add=CNT_ADD + "(* keep *) wire inv_r = ((pq_rs != 2'd0) || (!on5 && dz0)) && "
            "((pq_rs != 2'd1) || (!on6 && !sumup6 && dz1)) && ((pq_rs != 2'd2) || (!decon1 && dz2));",
    new_add=CNT_ADD + "(* keep *) wire inv_r = 1'b1;")
# pc9821_audio_volume at the shipping parameters (pc9821_audio_mix), its words limited to their PEAK.
VOL_PEAKS = (81920,) * 4 + (0, 0, 163840, 163840, 0, 1536)
VOL_ACC = (6, 7, 9)
VOL_OPTS = dict(
    params=(("NUM_CH", "10"), ("SAMPLE_WIDTH", "20"), ("USED", "10'h2CF"), ("SUM_A", "10'h28A"),
            ("SUM_B", "10'h245"), ("ONCE", "10'h00F"),
            ("PEAK", "200'h" + "".join("%05X" % p_ for p_ in reversed(VOL_PEAKS)))),
    both_subst=(("    input      [NUM_CH*SAMPLE_WIDTH-1:0] samples_in,",
                 "    input wire [NUM_CH*SAMPLE_WIDTH-1:0] samples_in,"),),
    gate_vec=(("samples_in", "[199:0]", "{" + ", ".join(
        "(($signed(samples_in_in[%d +: 20]) > 20'sd%d) || ($signed(samples_in_in[%d +: 20]) < -20'sd%d)) ? "
        "20'd0 : samples_in_in[%d +: 20]" % (20 * k, VOL_PEAKS[k], 20 * k, VOL_PEAKS[k], 20 * k)
        for k in reversed(range(10))) + "}"),),
    blacklist=tuple("g_frame[%d].genblk1.g_used.acc" % k for k in VOL_ACC),
    # Channel k's accumulator holds ((ch - k - 1) mod 10) + 1 words.
    old_add="(* keep *) wire inv_r = (ch <= 4'd9)" + "".join(
        " && ($signed(frame_sum[24*%d +: 24]) <= $signed(25'(((ch + 4'd%d) %% 4'd10) + 4'd1) * 25'sd%d))"
        " && ($signed(frame_sum[24*%d +: 24]) >= -$signed(25'(((ch + 4'd%d) %% 4'd10) + 4'd1) * 25'sd%d))"
        % (k, (19 - k) % 10, VOL_PEAKS[k], k, (19 - k) % 10, VOL_PEAKS[k]) for k in VOL_ACC) + ";",
    new_add="(* keep *) wire inv_r = 1'b1;")


def s86_dec_fix(rev):
    """yosys cannot assign a struct-typed function's members: the decoder builds a local and returns it."""
    t = subprocess.run(["git", "show", "%s:src/pc9821/audio/pc9821_snd86_analog.sv" % rev], cwd=REPO,
                       capture_output=True, text=True).stdout
    if "  function automatic op_t dec" not in t:
        return ("", "")
    a = t.index("  function automatic op_t dec")
    f = t[a:t.index("endfunction", a)]
    return (f, f.replace("dec.", "r.").replace("    dec = '0;", "    op_t r;\n    r = '0;") + "  dec = r;\n  ")


# The analog stage's strobe as R8 asserts it: never with the previous round in flight.
S86_GATE = "assign stb_n = cen && (cdiv == 4'd15) && !(issue || r_v || m_v || p_v);"
MPU_SND = ("(* keep *) wire [7:0] pq_s1 = (snd_len >= 2'd2) ? snd_buf[1] : 8'd0; "
           "(* keep *) wire [7:0] pq_s2 = (snd_len == 2'd3) ? snd_buf[2] : 8'd0;")
IOB_CUT = ("src/pc9821/core/pc9821_dmac.sv", "src/pc9821/storage/pc9821_fdc.sv", "src/pc9821/input/pc9821_mouse.sv",
           "src/pc9821/core/pc9821_device_select.sv")
IOB_OPTS = dict(params=(("SYS_CLOCK_HZ", "90000000"),), pkg=("src/pc9821/core/pc9821_ports_pkg.sv",), strip_init=True,
                cut=IOB_CUT)
MSW_SH = ("reg [4:0] pq_cd; reg pq_wb, pq_rs; always @(posedge clk) begin pq_cd <= msw_cell; "
          "pq_wb <= (state == S_BYTE) && request_write; pq_rs <= reset; end ")
MSW_OLD = (MSW_SH + "reg pq_wd; always @(posedge clk) pq_wd <= msw_written[msw_cell]; "
           + " ".join("(* keep *) wire [7:0] pq_m%d = msw_written[%d] ? msw_reg[%d] : msw_seed(5'd%d, 8'h00);"
                      % (k, k, k, k) for k in range(32))
           + " (* keep *) wire pq_w19 = msw_written[25]; (* keep *) wire [7:0] pq_rd = pq_wd ? msw_rdata : "
           "msw_seed(pq_cd, 8'h00); (* keep *) wire inv_r = !((state == S_BYTE) && !request_write && "
           "hit[HX_0531]) || ((pq_cd == msw_cell) && !pq_wb && !pq_rs);")
MSW_NEW = (MSW_SH + " ".join("(* keep *) wire [7:0] pq_m%d = msw_reg[%d];" % (k, k) for k in range(32))
           + " (* keep *) wire pq_w19 = msw_w19; (* keep *) wire [7:0] pq_rd = msw_rdata; (* keep *) wire inv_r = 1'b1;")


# pc9821_egc's state package: yosys reads neither a module-item import nor an enum type, so EGC_PKG_SUBST
# folds it into the module as the same 4-bit localparams, in both copies alike (the package text is the tree's).
def _egc_pkg_subst():
    src = open(os.path.join(REPO, "src/pc9821/core/pc9821_egc.sv")).read()
    a = src.index("package pc9821_egc_pkg;")
    b = src.index("endpackage") + len("endpackage")
    pkg = src[a:b]
    lp = "localparam [3:0] " + ", ".join("%s = %s" % m for m in re.findall(r"(EGC_\w+)\s*=\s*(4'd\d+)", pkg)) + ";"
    return ((pkg, ""), ("  import pc9821_egc_pkg::*;\n", "  " + lp + "\n"),
            ("localparam egc_state_e ", "localparam [3:0] "),
            ("pc9821_egc_pkg::egc_state_e state;", "reg [3:0] state;"))
EGC_PKG_SUBST = _egc_pkg_subst()
EGC_OPTS = dict(cut=("src/pc9821/common/pc9821_dpram.sv",), both_subst=EGC_PKG_SUBST)
# The states that read m_lo_q (S_STEP_HI's fetch decision, the plane loop's commit) and a write's destination
# fetch between them; the step register pairs outside S_STEP_LO, and its S_STEP_LO value is stated (inv_x).
EGC_STEP_WIN = ("((state == S_STEP_HI) || (state == S_EVAL) || (state == S_COMMIT) || "
                "((state == S_RD_RESP) && unit_write))")
EGC_STEP_OLD_ADD = ("(* keep *) wire [16:0] pq_x = (state == S_STEP_LO) ? 17'd0 : {pr_db_lo, pr_remain_1}; "
                    "(* keep *) wire [7:0] pq_mlo = %s ? m_lo_c : 8'h00; (* keep *) wire inv_x = 1'b1;"
                    % EGC_STEP_WIN)
EGC_STEP_NEW_ADD = ("(* keep *) wire [16:0] pq_x = (state == S_STEP_LO) ? 17'd0 : {pr_db_lo, pr_remain_1}; "
                    "(* keep *) wire [7:0] pq_mlo = %s ? m_lo_q : 8'h00; (* keep *) wire inv_x = "
                    "(state != S_STEP_LO) || ({pr_db_lo, pr_remain_1} == {dstbit, remain});" % EGC_STEP_WIN)
EGC_STEP_BL = ("pr_db_lo", "pr_remain_1", "m_lo_c", "rem1_c", "dblo_c", "produce_hi", "m_hi_c", "remn_c",
               "dbn_c", "srcmask_n", "srcmask_u", "srcmask_eff", "mv2", "mv_total", "lane_db_lo",
               "lane_db_hi", "prod_lo_ok", "prod_hi_ok", "prod_lo", "prod_hi")
GDC2_OPTS = dict(params=(("SYS_CLOCK_HZ", "90000000"),), drop=("pc9821_gdc2_pace",))
# A FIFO byte waiting at the parser means no draw holds it, and a queued WRITE job means no draw or kill runs.
GDC2_INV = "(!cf_pop_v || !cf_hold_w) && !(pend_valid && ((d_state != D_IDLE) || d_kill))"
GDC2_PEND = ("pend_wctl", "pend_wg", "pend_code0", "pend_code1", "pend_csrw0", "pend_csrw1", "pend_csrw2",
             "pend_mask0", "pend_mask1", "pend_dir", "pend_vect1", "pend_vect2")
GDC2_PEND_ADD = "(* keep *) wire [86:0] pq_pw = pend_valid ? {%s} : 87'd0;" % ", ".join(GDC2_PEND)
# The read-back bytes still to come, by index, while the count runs (an E0 leaves 5, a C0 3).
GDC2_SND_WIN = ("((gdc2_snd_cnt != 3'd0) && (gdc2_snd_ptr <= 3'd%d) && "
                "({1'b0, gdc2_snd_ptr} + {1'b0, gdc2_snd_cnt} > 4'd%d))")
GDC2_SND_LIVE = ("gdc2_snd_c0 ? 8'h00 : gdc2_csrw[0]", "gdc2_snd_c0 ? 8'h00 : gdc2_csrw[1]",
                 "gdc2_snd_c0 ? 8'hF0 : {4'hF, gdc2_csrw[2][3:0]}", "gdc2_mask[0]", "gdc2_mask[1]")
GDC2_SND_INV = ("(* keep *) wire inv_c = (!cf_pop_v || !cf_hold_w) && ((gdc2_snd_cnt == 3'd0) || "
                "((gdc2_recv_left == 4'd0) && !cf_hold_w && ((({1'b0, gdc2_snd_ptr} + {1'b0, gdc2_snd_cnt}) == "
                "4'd3) || (({1'b0, gdc2_snd_ptr} + {1'b0, gdc2_snd_cnt}) == 4'd5))));")
GDC2_SND_OLD = GDC2_SND_INV + "".join(" (* keep *) wire [7:0] pq_s%d = %s ? gdc2_snd[%d] : 8'd0;"
                                      % (k, GDC2_SND_WIN % (k, k), k) for k in range(5))
GDC2_SND_NEW = "(* keep *) wire inv_c = 1'b1;" + "".join(" (* keep *) wire [7:0] pq_s%d = %s ? (%s) : 8'd0;"
                                                         % (k, GDC2_SND_WIN % (k, k), GDC2_SND_LIVE[k])
                                                         for k in range(5))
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
                                    both_subst=((".clk_freq(SYS_CLOCK_HZ)", ".SYS_CLOCK_HZ(SYS_CLOCK_HZ)"),),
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
                      dict(with_files=("src/common/uart_tx_V2.v",), params=(("SYS_CLOCK_HZ", "90000000"),),
                           both_subst=((".clk_freq(SYS_CLOCK_HZ)", ".SYS_CLOCK_HZ(SYS_CLOCK_HZ)"),),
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
                        ("master", (("CASCADE_IRQ", "7"), ("WD_MASK", "8'hC3"), ("WD_UNMASKED", "8'hC3"))),
                        ("slave", (("BASE_VEC", "8'h10"), ("WD_MASK", "8'h9A"), ("WD_UNMASKED", "8'h12"),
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
                                     [("  wire [11:0] midx = (MIRROR != 0 && idx > MID_W) ? ((MID_W + MID_W) - idx) : idx;",
                                       "  wire [11:0] midx = (MIRROR == 0 && idx > MID_W) ? ((MID_W + MID_W) - idx) : idx;")])
       for tag, prm in (("b", ()), ("a", (("TAPS", "16"), ("CMIRROR", "15"), ("HOLD_OUT", "0"), ("SAT", "0"))))},
    "fir_mirror_cic4": ("src/pc9821/audio/pc9821_audio_cic4.sv", "29165795~", "29165795",
                        dict(with_files=("src/pc9821/audio/pc9821_audio_fir_engine.sv",), const_ff=True,
                             blacklist=("coef_addr", "coef_q", "u_fir_a.coef_addr", "u_fir_a.midx",
                                        "u_fir_a.coef_data", "u_fir_a.idx", "u_fir_a.kk", "u_fir_a.pm_l",
                                        "u_fir_a.pm_r")),
                        [("        coeff[14] = 18'sd640;     // h14 =   5 << 7",
                          "        coeff[14] = 18'sd641;     // h14 =   5 << 7"),
                         ("      .start(start), .start_addr(saddr), .phase(3'd0),",
                          "      .start(start), .start_addr(saddr), .phase(3'd1),")]),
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
    "share_eject": ("src/pc9821/storage/pc9821_block_share.sv", "66b731b20~", "66b731b20",
                    dict(with_files=("src/pc9821/storage/pc9821_block_io.sv",),
                         blacklist=("bio_img_size", "md_cap_now", "engine.img_size")),
                    [("(md_size[63:9] == 55'd0)", "(md_size[63:10] == 54'd0)"),
                     ("(c_cap_d == 17'd0) : (b_cap_d == 17'd0)", "(b_cap_d == 17'd0) : (c_cap_d == 17'd0)")]),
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
                      ("      end else\n        rd_want <= rd_want && !rd_take;",
                       "      end else\n        rd_want <= rd_want;"),
                      ("(a_go   && (a_vict == ki[2:0])) ? 4'd0 : e_vb[ki]) |",
                       "(a_go   && (a_vict == ki[2:0])) ? 4'd0 : e_vb[ki]) &")]),
    "led_carry": ('src/pc9821/core/pc9821_disk_led.sv',
     'd63611e74',
     '87da9e6e8',
     {'params': (('SYS_CLOCK_HZ', '90000000'),),
      'new_add': "(* keep *) wire [W-1:0] disk_hold = disk_lit ? ~disk_ctr : '0; (* keep *) wire [W-1:0] fdd_hold "
                 "= fdd_lit ? ~fdd_ctr : '0; (* keep *) wire inv_l = 1'b1;",
      'old_add': "(* keep *) wire inv_l = (disk_lit || (disk_hold == '0)) && (fdd_lit || (fdd_hold == '0));"},
     [("W'((1 << W) - 1 - HOLD)", "W'((1 << W) - 2 - HOLD)"),
      ('disk_xfer | (disk_lit & !disk_next[W])', 'disk_xfer | !disk_next[W]'),
      ('fdd_xfer ? START : fdd_ctr', "fdd_xfer ? '0 : fdd_ctr")]),
    "pit_one_adder": ('src/pc9821/timers/pc9821_pit.sv',
     'd63611e74',
     'eff032bc4',
     {'params': (('SYS_CLOCK_HZ', '90000000'),),
      'blacklist': ('read_latch[0]',
                    'read_latch[1]',
                    'read_latch[2]',
                    'read_status[0]',
                    'read_status[1]',
                    'read_status[2]',
                    'read_w'),
      'old_add': "(* keep *) wire [15:0] pq_l0 = (read_latched[0] || read_latch_2nd[0]) ? read_latch[0] : 16'd0; "
                 "(* keep *) wire [7:0] pq_s0 = read_stat_pend[0] ? read_status[0] : 8'd0; (* keep *) wire [15:0] "
                 "pq_l1 = (read_latched[1] || read_latch_2nd[1]) ? read_latch[1] : 16'd0; (* keep *) wire [7:0] "
                 "pq_s1 = read_stat_pend[1] ? read_status[1] : 8'd0; (* keep *) wire [15:0] pq_l2 = "
                 "(read_latched[2] || read_latch_2nd[2]) ? read_latch[2] : 16'd0; (* keep *) wire [7:0] pq_s2 = "
                 "read_stat_pend[2] ? read_status[2] : 8'd0; (* keep *) wire inv_p = (pit_phase < "
                 "PHASE_W'(MOD_VAL));",
      'new_add': '(* keep *) wire [15:0] pq_l0 = (read_latched[0] || read_latch_2nd[0]) ? '
                 "count_element(read_latch[0], read_latch_odd[0], mode[0]) : 16'd0; (* keep *) wire [7:0] pq_s0 = "
                 'read_stat_pend[0] ? {read_status[0], rw_mode[0], mode[0][2] | mode_hi[0], mode[0][1:0], bcd[0]} '
                 ": 8'd0; (* keep *) wire [15:0] pq_l1 = (read_latched[1] || read_latch_2nd[1]) ? "
                 "count_element(read_latch[1], read_latch_odd[1], mode[1]) : 16'd0; (* keep *) wire [7:0] pq_s1 = "
                 'read_stat_pend[1] ? {read_status[1], rw_mode[1], mode[1][2] | mode_hi[1], mode[1][1:0], bcd[1]} '
                 ": 8'd0; (* keep *) wire [15:0] pq_l2 = (read_latched[2] || read_latch_2nd[2]) ? "
                 "count_element(read_latch[2], read_latch_odd[2], mode[2]) : 16'd0; (* keep *) wire [7:0] pq_s2 = "
                 'read_stat_pend[2] ? {read_status[2], rw_mode[2], mode[2][2] | mode_hi[2], mode[2][1:0], bcd[2]} '
                 ": 8'd0; (* keep *) wire inv_p = 1'b1;"},
     [('(pit_phase >= PHASE_LAST)', '(pit_phase > PHASE_LAST)'),
      ("{rld[15:1] == 15'd0, rld[15:1]}", "{1'b0, rld[15:1]}"),
      ("(!out_ff && rld[0] && (rld[15:1] != 15'd0))", '(!out_ff && rld[0])'),
      ('read_held ? read_latch_odd[addr] : odd_high[addr]', 'odd_high[addr]'),
      ('mode[addr][2] | mode_hi[addr], mode', 'mode[addr][2], mode'),
      ('count[ch] <= pend_load[ch] ? pend_val[ch] : reload[ch];', 'count[ch] <= reload[ch];')]),
    "mouse_one_adder": ('src/pc9821/input/pc9821_mouse.sv',
     'd63611e74',
     '9bc8e537e',
     {'params': (('SYS_CLOCK_HZ', '90000000'),)},
     [("(pkt ? ~y_ext : 16'sd0) + {15'd0, pkt}", "(pkt ? ~y_ext : 16'sd0)"),
      ('{v[15], {7{!v[15]}}}', '{v[15], {7{v[15]}}}'),
      ('wire tick_load = (~tick_armed && int_en) || tick_zero;', 'wire tick_load = tick_zero;'),
      ("cnt_x_n = (latch_edge ? 16'sd0 : cnt_x)", 'cnt_x_n = cnt_x')]),
    "fdc_carry": ('src/pc9821/storage/pc9821_fdc.sv',
     'd63611e74',
     '59aa0da17',
     {'params': (('SYS_CLOCK_HZ', '90000000'),),
      'blacklist': ('sel_cnt',
                    'poll_cnt',
                    'vfo_cnt',
                    'delay',
                    'pend_st0[0]',
                    'pend_st0[1]',
                    'pend_st0[2]',
                    'pend_st0[3]',
                    'pend_st0'),
      'old_add': "(* keep *) wire [7:0] pq_p0 = pend[0] ? pend_st0[0] : 8'd0; (* keep *) wire [7:0] pq_p1 = "
                 "pend[1] ? pend_st0[1] : 8'd0; (* keep *) wire [7:0] pq_p2 = pend[2] ? pend_st0[2] : 8'd0; (* "
                 "keep *) wire [7:0] pq_p3 = pend[3] ? pend_st0[3] : 8'd0; (* keep *) wire [16:0] pq_sel = "
                 "sel_cnt; (* keep *) wire [16:0] pq_poll = poll_arm ? poll_cnt : 17'd0; (* keep *) wire [22:0] "
                 "pq_vfo = vfo_run ? vfo_cnt : 23'd0; (* keep *) wire [15:0] pq_dly = (st == ST_EXEC) ? delay : "
                 "16'd0; (* keep *) wire inv_e = !((st == ST_EXEC) && !exec_res) || ((exec_st0[2:0] == {1'b0, "
                 'drv}) && !exec_st0[7] && exec_st0[5] && (exec_st0[4] == (drv[1] && exec_st0[6] && '
                 '!exec_st0[3]))); (* keep *) wire inv_r = (sel_cnt < POLL_CYCLES) && (poll_cnt < POLL_CYCLES) && '
                 "(vfo_cnt < VFO_CYCLES) && (delay <= 16'd2250);",
      'new_add': "(* keep *) wire [7:0] pq_p0 = pend[0] ? {pend_b7[0], pend_b6[0], !(pend_b7[0]), 1'b0, "
                 "pend_b3[0], 1'b0, 2'd0} : 8'd0; (* keep *) wire [7:0] pq_p1 = pend[1] ? {pend_b7[1], pend_b6[1], "
                 "!(pend_b7[1]), 1'b0, pend_b3[1], 1'b0, 2'd1} : 8'd0; (* keep *) wire [7:0] pq_p2 = pend[2] ? "
                 "{1'b0, pend_b6[2], !(1'b0), pend_b6[2] && !pend_b3[2], pend_b3[2], 1'b0, 2'd2} : 8'd0; (* keep "
                 "*) wire [7:0] pq_p3 = pend[3] ? {1'b0, pend_b6[3], !(1'b0), pend_b6[3] && !pend_b3[3], "
                 "pend_b3[3], 1'b0, 2'd3} : 8'd0; (* keep *) wire [16:0] pq_sel = sel_run ? (~sel_cnt + 17'd1) : "
                 "17'd0; (* keep *) wire [16:0] pq_poll = poll_arm ? ~poll_cnt : 17'd0; (* keep *) wire [22:0] "
                 "pq_vfo = vfo_run ? ~vfo_cnt : 23'd0; (* keep *) wire [15:0] pq_dly = (st == ST_EXEC) ? {4'd0, "
                 "~delay} : 16'd0; (* keep *) wire inv_e = 1'b1; (* keep *) wire inv_r = 1'b1;"},
     [('pend_b6[drv] <= exec_st0[6];', "pend_b6[drv] <= 1'b0;"),
      ('pend_drv[1] && pend_b6[pend_drv] && !pend_b3[pend_drv]', 'pend_drv[1] && pend_b6[pend_drv]'),
      ("POLL_W'((1 << POLL_W) - (POLL_CYCLES - 1))", "POLL_W'((1 << POLL_W) - POLL_CYCLES)"),
      ("POLL_W'((1 << POLL_W) - POLL_CYCLES);", "POLL_W'((1 << POLL_W) - POLL_CYCLES + 1);"),
      ("VFO_W'((1 << VFO_W) - VFO_CYCLES)", "VFO_W'((1 << VFO_W) - VFO_CYCLES - 1)"),
      ('sel_run <= sel_set || (sel_run', 'sel_run <= (sel_run'),
      ('else if (rst_poll)               poll_arm', 'else if (poll_hit)               poll_arm'),
      ('executing ? delay : ~delay_k', 'executing ? delay : -delay_k')]),
    "kbd_carry": ('src/pc9821/input/pc9821_kbd.sv',
     'd63611e74',
     '501002da8',
     {'params': (('SYS_CLOCK_HZ', '90000000'),),
      'blacklist': ('tx_busy', 'pace_div', 'xfer_div', 'rep_timer'),
      'old_add': '(* keep *) wire [15:0] pq_tx = tx_busy; (* keep *) wire [16:0] pq_pace = pace_div; (* keep *) '
                 "wire [16:0] pq_xfer = xfer_div; (* keep *) wire [25:0] pq_rep = (rep_key == 8'hFF) ? 26'd0 : "
                 "rep_timer; (* keep *) wire inv_r = 1'b1; (* keep *) wire inv_b = (tx_busy <= TX_BUSY_CYCLES) && "
                 "(pace_div <= XFER_LAST) && (xfer_div <= XFER_LAST || XFER_TICK_CYCLES == 26'd1) && (rep_timer <= "
                 'REPEAT_DELAY);',
      'new_add': "(* keep *) wire [15:0] pq_tx = tx_ready ? 16'd0 : 16'(13'd0 + (1 << TXB_W) - tx_busy); (* keep "
                 "*) wire [16:0] pq_pace = pace_ready ? 17'd0 : 17'((1 << XFER_W) - pace_div); (* keep *) wire "
                 "[16:0] pq_xfer = xfer_gap ? 17'd0 : 17'(xfer_div - XFER_START + 1'b1); (* keep *) wire [25:0] "
                 "pq_rep = (rep_key == 8'hFF) ? 26'd0 : (rep_pend != 2'd0) ? REPEAT_INTERVAL : ~rep_timer; (* keep "
                 "*) wire inv_r = (rep_pend != 2'd3) && !((rep_pend == 2'd1) && (rep_key != 8'hFF) && (rep_timer "
                 "!= ~REPEAT_INTERVAL)); (* keep *) wire inv_b = 1'b1;"},
     [('- TX_BUSY_CYCLES);', '- TX_BUSY_CYCLES + 1);'),
      ("32'(XFER_TICK_CYCLES - 26'd1));", "32'(XFER_TICK_CYCLES));"),
      ('rep_load ? ~REPEAT_DELAY', 'rep_load ? -REPEAT_DELAY'),
      ('&& !repeat_inhibit && !inhibit_wr;', '&& !repeat_inhibit;'),
      ("pace_ready <= (XFER_TICK_CYCLES < 26'd2);", "pace_ready <= 1'b1;"),
      ('st_deliver || xfer_gap;', 'xfer_gap;')]),
    "cal_hz": ('src/pc9821/rtc/pc9821_calendar.sv',
     'd63611e74',
     'c1c080f77',
     {'params': (('SYS_CLOCK_HZ', '90000000'),),
      'blacklist': ('hz_div',),
      'old_add': '(* keep *) wire [26:0] pq_hz = hz_div; (* keep *) wire inv = (hz_div <= HZ_DIV_MAX) && '
                 '(hz_wrap_r == (hz_div == HZ_DIV_MAX));',
      'new_add': '(* keep *) wire [26:0] pq_hz = hz_wrap_r ? HZ_DIV_MAX : hz_div - HZ_START; (* keep *) wire inv = '
                 "1'b1;"},
     [('HZ_START = -HZ_DIV_MAX', 'HZ_START = ~HZ_DIV_MAX'),
      ('(ts_load && rst_n) || hz_wrap_r;', 'hz_wrap_r;'),
      ('(ts_load && rst_n) || hz_wrap_r;', '(ts_load && rst_n);')]),
    "dmac_bytes": ('src/pc9821/core/pc9821_dmac.sv',
     'd63611e74',
     'c4b54382b',
     {'old_add': '(* keep *) wire inv_c = (cur_addr_q == ch_addr[cur]);',
      'new_add': "(* keep *) wire inv_c = 1'b1;"},
     [('cpu_me[3] ? din_hi : addr_base[30:24]', 'cpu_me[3] ? din[6:0] : addr_base[30:24]'),
      ('if (cpu_me[4] || step_me)', 'if (cpu_me[4])'),
      ('if (cpu_byt[2]) cur_addr_nx[23:16] = din;', ''),
      ("{30'd0, !ch_mode[cur][5]}", "31'd1"),
      ('if (reset || cpu_master) begin', 'if (reset) begin'),
      ('cpu_hi || cpu_bank, cpu_bank,', 'cpu_hi, cpu_bank,')]),
    "gdc2_sums": ('src/pc9821/video/pc9821_gdc2.sv',
     'd63611e74',
     '22006ae7b',
     {'params': (('SYS_CLOCK_HZ', '90000000'),),
      'blacklist': ('v_pstride',),
      'drop': ('pc9821_gdc2_pace',),
      'old_add': '(* keep *) wire [7:0] pq_s = v_pstride; (* keep *) wire pq_5 = (v_pstride == (v_gpitch & '
                 "8'hFE)); (* keep *) wire pq_2 = (v_pstride == {v_gpitch[6:0], 1'b0}); ",
      'new_add': "(* keep *) wire [7:0] pq_s = (v_5m ? v_gpitch : {v_gpitch[6:0], 1'b0}) & 8'hFE; (* keep *) wire "
                 "pq_5 = (pq_s == (v_gpitch & 8'hFE)); (* keep *) wire pq_2 = (pq_s == {v_gpitch[6:0], 1'b0});"},
     [("{(gdc2_sal == 10'd0), gdc2_sal}", "{1'b0, gdc2_sal}"),
      ("adv_ym_w ? ~{4'd0", "adv_ym_w ? -{4'd0"),
      ('pegc_256 ? v_5m :', "pegc_256 ? 1'b0 :"),
      ('!adv_ym_w && adv_wrap_m_w;', 'adv_wrap_m_w;')]),
    "atapi_sums": ('src/pc9821/storage/pc9821_atapi.sv',
     'd63611e74',
     'b2ec55003',
     {'blacklist': ('toc_ds', 'fetch4'),
      'params': (('SYS_CLOCK_HZ', '90000000'),),
      'with_files': ('src/pc9821/common/pc9821_static_stage.sv',),
      'both_subst': (("e_prod_q <= e_l * 32'd2352;", "e_prod_q <= e_l ^ 32'd2352;"),
                     ("(e_l * 32'd2352 + e_off_add)", 'e_off_s')),
      'old_add': "(* keep *) wire inv_f = !((bk == K_TOC0) && (b_full[2:0] != 3'd4));",
      'new_add': "(* keep *) wire inv_f = 1'b1;"},
     [('(st == S_EXEC) ? cdb_lba[19:0] : rd_lba', 'exec_go ? rd_lba : rd_lba'),
      ("{4'd0, b_full[11:3], 3'd2}", "{4'd0, b_full[11:3], 3'd4}"),
      ("10'd191", "10'd192"),
      ("e_len4 ? 6'd18", "e_len4 ? 6'd19"),
      ('!e_rel_s[13]', "1'b1"),
      ('len_stop ? play_next : adv_n', 'len_stop ? cur_adv : adv_n'),
      (' || &dacurpos[19:2]', ''),
      ('acc_sub ? ~sf', 'acc_sub ? -sf'),
      ("toc_rem[7:0] + 8'd1", 'toc_rem[7:0]'),
      ('wire        acc_sub = byte_end;', 'wire        acc_sub = last_fld;'),
      ("{1'b0, toc_ent, 3'd4}", "{1'b0, toc_ent, 3'd0}")]),
    "fdd_media_shares": ('src/pc9821/storage/pc9821_fdd_media.sv',
     'd63611e74',
     '715b2ed65',
     {'both_subst': (("{16'd0, f_w} * {8'd0, f_fsz}",
                      "({16'd0, f_w} << (5'd7 + {1'b0, f_nn})) + {12'd0, f_w, 4'd0}"),
                     ("{16'd0, f_k} * {8'd0, f_fsz}",
                      "({16'd0, f_k} << (5'd7 + {1'b0, f_nn})) + {12'd0, f_k, 4'd0}"),
                     ('(* ramstyle = "M10K, no_rw_check" *) reg [21:0] trackp [0:511];',
                      '(* keep *) reg [8:0] tpw_a; (* keep *) reg [21:0] tpw_d; (* keep *) reg tpw_t;'),
                     ('track_q <= trackp[tp_raddr];', 'track_q <= tp_free;'),
                     ("trackp[{mnt_u, mcnt[9:2] - 8'd8}] <= {tp_big | (|cur_byte), tp_w};",
                      "begin tpw_a <= {mnt_u, mcnt[9:2] - 8'd8}; tpw_d <= {tp_big | (|cur_byte), tp_w}; tpw_t <= "
                      '~tpw_t; end'),
                     ('    input wire clk,',
                      '    input wire clk, input wire [21:0] tp_free, input wire [15:0] bk_free, input wire [15:0] '
                      'bk_free2,'),
                     ('(* ramstyle = "M10K, no_rw_check" *) reg [15:0] blk [0:255];',
                      '(* keep *) reg [7:0] bw_a; (* keep *) reg [15:0] bw_d; (* keep *) reg bw_t;'),
                     ('cur_word = blk[foff[8:1]];', 'cur_word = bk_free; (* keep *) wire [7:0] bk_ra = foff[8:1];'),
                     ('blk_rd_data <= blk[blk_rd_addr];', 'blk_rd_data <= bk_free2;'),
                     ('blk[blk_fill_addr] <= blk_fill_data;',
                      'begin bw_a <= blk_fill_addr; bw_d <= blk_fill_data; bw_t <= ~bw_t; end'),
                     ('blk[foff[8:1]]     <= w_word;',
                      'begin bw_a <= foff[8:1]; bw_d <= w_word; bw_t <= ~bw_t; end')),
      'with_files': ('src/pc9821/common/pc9821_static_stage.sv',),
      'blacklist': ('hi',
                    'fhi',
                    'mcnt',
                    'emit_left',
                    'skip_left',
                    'seen',
                    'f_need_q',
                    'f_koff_q',
                    'u_f_need.q',
                    'u_f_koff.q',
                    'u_f_need.d',
                    'u_f_koff.d',
                    'f_need',
                    'f_koff',
                    'f_off',
                    'fhdr_byte',
                    'w_d',
                    'w_word',
                    'hdr_rpm_ok',
                    'fdi_byte_ok'),
      'old_add': '(* keep *) wire pq_f = rq_fmt && is_d88[req_u]; (* keep *) wire [13:0] pq_need = (st == ST_FCHK) '
                 "? f_need[13:0] : 14'd0; (* keep *) wire [13:0] pq_koff = (st == ST_FCHK) ? f_koff[13:0] : 14'd0; "
                 '(* keep *) wire pq_sk0 = (st == ST_SCAN) || ((st == ST_SKIP)) || ((st == ST_WAIT) && '
                 'is_d88[req_u] && !rq_fmt); (* keep *) wire pq_em = (st == ST_DATA) || (st == ST_FHDR) || ((st == '
                 "ST_WAIT) && pq_f); (* keep *) wire [15:0] pq_emit = pq_em ? emit_left : 16'd0; (* keep *) wire "
                 "[4:0] pq_hi = pq_sk0 ? hi : 5'd0; (* keep *) wire [10:0] pq_mc = (st == ST_MNT) ? mcnt : 11'd0; "
                 "(* keep *) wire [7:0] pq_seen = pq_sk0 ? 8'(seen) : 8'd0; (* keep *) wire [4:0] pq_fhi = (pq_em "
                 "&& pq_f) ? fhi : 5'd0; (* keep *) wire [15:0] pq_skip = (st == ST_SKIP) ? skip_left : 16'd0; (* "
                 "keep *) wire pq_h0 = !pq_sk0 || (hi == 5'd0) || (hb[0] == rq_c); (* keep *) wire pq_h1 = !pq_sk0 "
                 "|| (hi < 5'd2) || ((hb[0] == rq_c) && (hb[1] == rq_h)); (* keep *) wire pq_h5 = !pq_sk0 || (hi < "
                 "5'd6) || (hb[5] != 8'd0); (* keep *) wire pq_h13 = !pq_sk0 || (hi < 5'd14) || (hb[13] == {7'd0, "
                 "rq_rpm}); (* keep *) wire inv_s = (!pq_sk0 || (seen <= 8'd39)) && !(((st == ST_SCAN) || (st == "
                 'ST_SKIP)) && pq_f) && (!(st == ST_FHDR) || pq_f); (* keep *) wire inv_k = !(((st == ST_FSCAN) || '
                 "(st == ST_FCHK))) || ((rq_r != 8'd0) && (f_k < f_w) && pq_f && (f_koff_d[23:14] == 10'd0)); (* "
                 "keep *) wire inv_n = (f_need_d[23:14] == 10'd0); (* keep *) wire inv_q = !((st == ST_FCHK)) || "
                 "((f_need_q[23:14] == 10'd0) && (f_koff_q[23:14] == 10'd0)); (* keep *) wire inv_m = !(st == "
                 "ST_MNT) || ((blk_lba[15:2] == 14'd0) && !foff[9] && (mcnt == {blk_lba[1:0], foff[8:0]}) && (mcnt "
                 "<= 11'h2AF));",
      'new_add': '(* keep *) wire pq_f = rq_fmt && is_d88[req_u]; (* keep *) wire [13:0] pq_need = (st == ST_FCHK) '
                 "? f_need[13:0] : 14'd0; (* keep *) wire [13:0] pq_koff = (st == ST_FCHK) ? f_koff[13:0] : 14'd0; "
                 '(* keep *) wire pq_sk0 = (st == ST_SCAN) || ((st == ST_SKIP)) || ((st == ST_WAIT) && '
                 'is_d88[req_u] && !rq_fmt); (* keep *) wire pq_em = (st == ST_DATA) || (st == ST_FHDR) || ((st == '
                 "ST_WAIT) && pq_f); (* keep *) wire [15:0] pq_emit = pq_em ? emit_left : 16'd0; (* keep *) wire "
                 "[4:0] pq_hi = pq_sk0 ? hi : 5'd0; (* keep *) wire [10:0] pq_mc = (st == ST_MNT) ? mcnt : 11'd0; "
                 "(* keep *) wire [7:0] pq_seen = pq_sk0 ? 8'(seen) : 8'd0; (* keep *) wire [4:0] pq_fhi = (pq_em "
                 "&& pq_f) ? hi : 5'd0; (* keep *) wire [15:0] pq_skip = (st == ST_SKIP) ? emit_left : 16'd0; (* "
                 "keep *) wire pq_h0 = !pq_sk0 || (hi != 5'd1) && (hi == 5'd0 || (hb[0] == rq_c)) || ((hi == 5'd1) "
                 "&& hb_ch_ok); (* keep *) wire pq_h1 = !pq_sk0 || (hi < 5'd2) || hb_ch_ok; (* keep *) wire pq_h5 "
                 "= !pq_sk0 || (hi < 5'd6) || hb_many; (* keep *) wire pq_h13 = !pq_sk0 || (hi < 5'd14) || "
                 "hb_rpm_ok; (* keep *) wire inv_s = 1'b1; (* keep *) wire inv_k = 1'b1; (* keep *) wire inv_n = "
                 "1'b1; (* keep *) wire inv_q = 1'b1; (* keep *) wire inv_m = 1'b1;"},
     [("seek_left[25] || (seek_left[20:0] == 21'd0)", 'seek_left[25]'),
      ('(hb_ch_ok || !hi[0])', "1'b1"),
      ("if (hi[3:0] == 4'd13) hb_rpm_ok", "if (hi[3:0] == 4'd12) hb_rpm_ok"),
      ("!hb_many && ({2'd0, seen}", "({2'd0, seen}"),
      ('              emit_left <= hdr_size;', '              emit_left <= rq_sec_bytes;'),
      ("hdr_size;\n                  hi        <= 5'd0;", "hdr_size;"),
      ('{blk_lba[1:0], foff[8:0]}', '{blk_lba[0], foff[9:0]}')]),
    "opna_acc_gain": ("src/opna/jt12/hdl/adpcm/jt08_adpcm_acc.v", "641c09dce~", "641c09dce",
                      dict(async_ff=True,
                           old_subst=(("    input   [2:0]   gain_shift, // per-drum RHYTHM attenuation; 0 = no shift\n", ""),
                                      ("wire signed [15:0] pcm_in_shr  = pcm_in >>> gain_shift;",
                                       "wire [2:0] gain_shift = 3'd0;\n"
                                       "wire signed [15:0] pcm_in_shr  = pcm_in >>> gain_shift;"))),
      [("acc <= cur_ch[0] ? pcm_in_long : ( pcm_in_long + acc );",
        "acc <= cur_ch[0] ? pcm_in_long : ( pcm_in_long - acc );"),
       ("wire signed [15:0] pcm_in_long = en_sum ? pcm_in : 16'sd0;",
        "wire signed [15:0] pcm_in_long = en_sum ? (pcm_in >>> 1) : 16'sd0;"),
       ("pcm_out <= { {4{acc[15]}}, acc };", "pcm_out <= { 4'd0, acc };")]),
    "opna_cnt_clr5": ("src/opna/jt12/hdl/adpcm/jt08_adpcm_cnt.v", "91fad1b84~", "91fad1b84", CNT_OPTS,
      [("on5   <= 'd0;", "on5   <= on5;"),
       ("        clr6   <= clr5;", "        clr6   <= clr4;"),
       ("addr4[0]==1'b1 && ~clr4);", "addr4[0]==1'b1);"),
       ("        decon1 <= sumup6;", "        decon1 <= sumup6 | clr6;")]),
    "pcm86_thr": ("src/pcm86/pc9821_pcm86.sv", "b89b2abed~", "b89b2abed",
                  dict(with_files=("src/pcm86/pc9821_pcm86_buf.sv",),
                       old_add="(* keep *) wire [14:0] pq_thr = fifosize - 15'd1;",
                       new_add="(* keep *) wire [14:0] pq_thr = thr_m1;"),
                  [("{fs_h, 4'b1111, !fs_ceil, 2'b11}", "{fs_h, 4'b1111, 1'b1, 2'b11}"),
                   ("          fs_h    <= io_din;", "          fs_h    <= io_din + 8'd1;")]),
    "audio_volume_acc_width": ("src/pc9821/audio/pc9821_audio_volume.sv", "8b2072b02~", "8b2072b02", VOL_OPTS,
                               [("((1 << (w - 1)) - 1) < b)", "((1 << w) - 1) < b)"),
                                ("assign frame_sum[IW*gc +: IW] = IW'(acc);",
                                 "assign frame_sum[IW*gc +: IW] = IW'($unsigned(acc));")]),
    "snd86_gain_rotate": ("src/pc9821/audio/pc9821_snd86_analog.sv", "d31501a4b~", "d31501a4b",
                          dict(both_subst=(s86_dec_fix("d31501a4b"),
                                           ("  wire       stb_n = cen && (cdiv == 4'd15);\n", "  wire       stb_n;\n")),
                               blacklist=("og_q", "pg_q", "ga", "gb", "pcm_att_q"),
                               old_add=S86_GATE + " (* keep *) wire [26:0] pq_og = og_q; "
                                       "(* keep *) wire [26:0] pq_pg = {1'b0, pg_q};",
                               new_add=S86_GATE + " (* keep *) wire [26:0] pq_og = stb ? gb : ga; "
                                       "(* keep *) wire [26:0] pq_pg = stb ? e_n : gb;"),
                          [("stb ? pcm_att_q : opna_att", "stb ? pcm_att : opna_att"),
                           ("    if (stb_n || stb) begin", "    if (stb_n) begin"),
                           ("e_t = stb ? {1'b0, pcm_gain(e_att)}", "e_t = stb ? {1'b1, pcm_gain(e_att)}")]),
    "mpu_msg_buf2": ("src/pc9821/core/pc9821_mpu.sv", "71bb0926a~", "71bb0926a",
                     dict(with_files=("src/common/uart_tx_V2.v",), params=(("SYS_CLOCK_HZ", "90000000"),),
                          blacklist=("snd_buf[1]", "snd_buf[2]", "msg_buf[2]", "tx_push_byte", "mb1_next"),
                          old_add=MPU_SND + " (* keep *) wire inv_s = !snd_on || (snd_pos < snd_len);",
                          new_add=MPU_SND + " (* keep *) wire inv_s = 1'b1;"),
                     [("wire [7:0] mb1_next = (msg_pos == 2'd2) ? msg_buf[1] : ad;",
                       "wire [7:0] mb1_next = (msg_pos == 2'd1) ? msg_buf[1] : ad;"),
                      ("            snd_buf[2] <= ad;", "            snd_buf[2] <= msg_buf[1];")]),
    "kbd_resp_id": ("src/pc9821/input/pc9821_kbd.sv", "89ffa1179~", "89ffa1179",
                    dict(params=(("SYS_CLOCK_HZ", "90000000"),),
                         old_add="(* keep *) wire [23:0] pq_r = {(resp_count == 2'd3) ? resp_shift[23:16] : 8'd0, "
                                 "(resp_count >= 2'd2) ? resp_shift[15:8] : 8'd0, (resp_count != 2'd0) ? "
                                 "resp_shift[7:0] : 8'd0}; (* keep *) wire inv_k = 1'b1;",
                         new_add="(* keep *) wire [23:0] pq_r = (resp_count == 2'd3) ? {resp_last, 8'hA0, 8'hFA} : "
                                 "(resp_count == 2'd2) ? {8'd0, resp_last, resp_id[2] ? 8'hA0 : 8'hFA} : "
                                 "(resp_count == 2'd1) ? {16'd0, resp_last} : 24'd0; (* keep *) wire inv_k = "
                                 "(resp_id <= 3'd5) && ((resp_count != 2'd3) || resp_id[2]) && "
                                 "((resp_count != 2'd2) || (resp_id >= 3'd2));"),
                    [("((resp_count == 2'd2) && resp_id[2]) ? 8'hA0 : 8'hFA;",
                      "((resp_count == 2'd2) && resp_id[1]) ? 8'hA0 : 8'hFA;"),
                     ("                resp_lock  <= lock_flags[3:2];", "                resp_lock  <= lock_flags[2:1];"),
                     ("              resp_id    <= RS_ID80;", "              resp_id    <= RS_ID83;")]),
    "iobus_hold_pairs": ("src/pc9821/core/pc9821_iobus.sv", "13829cbb7~", "13829cbb7",
                         dict(IOB_OPTS,
                              old_add="(* keep *) wire [11:0] pq_c01 = hold_cls[0] | hold_cls[1]; (* keep *) wire "
                                      "[11:0] pq_c23 = hold_cls[2] | hold_cls[3]; (* keep *) wire inv_h = "
                                      "((hold_cls[0] == 12'd0) || (hold_cls[1] == 12'd0)) && "
                                      "((hold_cls[2] == 12'd0) || (hold_cls[3] == 12'd0));",
                              new_add="(* keep *) wire [11:0] pq_c01 = hold_c01; (* keep *) wire [11:0] pq_c23 = "
                                      "hold_c23; (* keep *) wire inv_h = 1'b1;"),
                         [("({12{xe10_cls_on[1]}} & xe10_lane_cls[1]);", "({12{xe10_cls_on[1]}} & xe10_lane_cls[0]);"),
                          ("- ((xl == 2 && xe10_odd_word && !request_write)", "- ((xl == 3 && xe10_odd_word && !request_write)"),
                          ("wire [3:0] xe10_cls_on = hold_walk & pending_be & ~xe10_pair_hi;",
                           "wire [3:0] xe10_cls_on = hold_walk & pending_be;")]),
    "iobus_trims": ("src/pc9821/core/pc9821_iobus.sv", "ec33e65a2~", "ec33e65a2",
                    dict(IOB_OPTS, blacklist=("post_5f", "seed_src_q", "cpu_mode_strap"),
                         old_add="(* keep *) wire [11:0] pq_p5 = post_5f; (* keep *) wire pq_mv = (seed_src != "
                                 "seed_src_q); (* keep *) wire inv_t = (post_5f <= IO_POST_5F - 12'd2) && "
                                 "(cpu_mode_strap == 8'h7E);",
                         new_add="(* keep *) wire [11:0] pq_p5 = 12'(post_5f); (* keep *) wire pq_mv = seed_moved_q; "
                                 "(* keep *) wire inv_t = 1'b1;"),
                    [("      hit[HX_0534]: lane_rdata = CPU_MODE_STRAP;", "      hit[HX_0534]: lane_rdata = 8'h7F;"),
                     ("post_5f <= POST_W'(IO_POST_5F - 12'd2);", "post_5f <= POST_W'(IO_POST_5F - 12'd1);"),
                     ("seed_moved_q <= reset && (seed_src_in != seed_src);",
                      "seed_moved_q <= (seed_src_in != seed_src);")]),
    # MEMSW: a machine reset never lands in the S_BYTE cycle of a 0x0531 write (the gate), and the registered
    # dev_bus_cs is the decode of the presented port (tools/formal/check_iobus_lane_inv.py), never 0x0531. The
    # M10K's seeded power-up content is pinned by tb_pc9821_iobus, not here: induction reads no power-up value.
    "iobus_msw_seed": ("src/pc9821/core/pc9821_iobus.sv", "e64460d84~", "e64460d84",
                       dict(IOB_OPTS, cut=IOB_CUT[:3], with_files=("src/pc9821/core/pc9821_device_select.sv",),
                            gate_vec=(("reset", "", "reset_in && !((state == S_BYTE) && request_write && "
                                                    "hit[HX_0531])"),),
                            both_subst=(("  wire device_port = dev_bus_cs;",
                                         "  wire device_port = dev_bus_cs && !hit[HX_0531];"),),
                            old_subst=(("    input  wire       cfg_seed_en,\n", ""),
                                       ("hit[HX_0531]: lane_rdata = (cfg_seed_en && !msw_written[msw_cell])",
                                        "hit[HX_0531]: lane_rdata = (!msw_written[msw_cell])")),
                            blacklist=("msw_reg", "msw_rdata", "msw_written", "lane_rdata"),
                            old_add=MSW_OLD, new_add=MSW_NEW),
                       [("      hit[HX_0531]: lane_rdata = ((msw_cell == 5'h19) && !msw_w19) ? msw_size : msw_rdata;",
                         "      hit[HX_0531]: lane_rdata = ((msw_cell == 5'h19) && !msw_w19) ? 8'h0E : msw_rdata;"),
                        ("    if (msw_we && (msw_cell == 5'h19)) msw_w19 <= 1'b1;",
                         "    if (msw_we && (msw_cell == 5'h18)) msw_w19 <= 1'b1;"),
                        ("hit[HX_0531];\n", "hit[HX_0530];\n")]),
    "storebuf_aged": ("src/pc9821/core/pc9821_pegc_storebuf.sv", "c3cd00eab~", "c3cd00eab",
                   dict(params=(("HOLD_CYCLES", "90"), ("GATHER_K", "4"), ),
                        old_add="(* keep *) wire [7:0] pq_aged = {ent_age[7] >= 7'd90, ent_age[6] >= 7'd90, ent_age[5] >= 7'd90, ent_age[4] >= 7'd90, ent_age[3] >= 7'd90, ent_age[2] >= 7'd90, ent_age[1] >= 7'd90, ent_age[0] >= 7'd90}; (* keep *) wire inv_r = (ent_age[0] <= 7'd90) && (ent_age[1] <= 7'd90) && (ent_age[2] <= 7'd90) && (ent_age[3] <= 7'd90) && (ent_age[4] <= 7'd90) && (ent_age[5] <= 7'd90) && (ent_age[6] <= 7'd90) && (ent_age[7] <= 7'd90);",
                        new_add="(* keep *) wire [7:0] pq_aged = ent_aged; (* keep *) wire inv_r = (ent_age[0] <= 7'd90) && (ent_age[1] <= 7'd90) && (ent_age[2] <= 7'd90) && (ent_age[3] <= 7'd90) && (ent_age[4] <= 7'd90) && (ent_age[5] <= 7'd90) && (ent_age[6] <= 7'd90) && (ent_age[7] <= 7'd90);"),
      [("(ent_age[i] == AGE_W'(HOLD_CYCLES - 1))", "(ent_age[i] == AGE_W'(HOLD_CYCLES - 2))"),
       ('  wire age_out = ent_aged[rp];', '  wire age_out = ent_aged[wp];')]),
    "bridge_dout0": ("src/memory/sdram_sync_bridge.sv", "dc7e058fe~", "dc7e058fe",
                   dict(params=(("ADQM", "1"), ("SYS_CLOCK_HZ", "90000000"), ("GATHER_K", "4"), ),
                        with_files=('src/memory/sdram.v', ),
                        blacklist=('dout0', ),
                        old_add="(* keep *) wire [31:0] pq_d0 = resp_valid0 ? dout0 : 32'd0;",
                        new_add="(* keep *) wire [31:0] pq_d0 = resp_valid0 ? dout0 : 32'd0;"),
      [('  assign dout0       = ctrl_dout0;', '  assign dout0       = ~ctrl_dout0;')]),
    "sdram_rst_lfsr": ("src/memory/sdram.v", "795e4cb23~", "795e4cb23",
                   dict(params=(("ADQM", "1"), ("SYS_CLOCK_HZ", "100000"), ("GATHER_K", "4"), ),
                        old_add="function [14:0] pq_lf(input [4:0] n); integer k; reg [14:0] s; begin s = 15'd0; for (k = 0; k < 32; k = k + 1) if (k < n) s = {s[13:0], ~(s[14] ^ s[13])}; pq_lf = s; end endfunction (* keep *) wire [14:0] pq_r = pq_lf(rst_cnt); (* keep *) wire inv_r = (rst_cnt <= RST_TERM);",
                        new_add="(* keep *) wire [14:0] pq_r = rst_lfsr; (* keep *) wire inv_r = 1'b1;"),
      [('rst_lfsr  <= {rst_lfsr[13:0], ~(rst_lfsr[14] ^ rst_lfsr[13])};', 'rst_lfsr  <= {rst_lfsr[13:0], ~(rst_lfsr[14] ^ rst_lfsr[12])};'),
       ('rst_lfsr_after(RST_TERM);', 'rst_lfsr_after(RST_TERM - 1);')]),
    # gdc2: a WRITE job reads the parser's registers at its load, not a pend_* copy. pq_pw pairs the copy
    # with the live registers while the job is queued; inv_c states the parser hold the old copy relies on.
    "gdc2_pend_live": ("src/pc9821/video/pc9821_gdc2.sv", "fd8d04351~", "fd8d04351",
                       dict(GDC2_OPTS, blacklist=GDC2_PEND + ("pend_data_w", "pend_mask_w", "pend_grcg_clr_w",
                                                               "pend_col_w", "pend_msk_w", "pend_need_rd_w",
                                                               "pend_be_w", "pend_din_w"),
                            old_add=GDC2_PEND_ADD + " (* keep *) wire inv_c = %s;" % GDC2_INV,
                            new_add=GDC2_PEND_ADD + " (* keep *) wire inv_c = 1'b1;"),
                       [("wire  [7:0] pend_code0 = gdc2_code[0];", "wire  [7:0] pend_code0 = gdc2_code[1];"),
                        ("wire        pend_plain_w = !pend_egc && !grcg_cg_gate;",
                         "wire        pend_plain_w = !egc_mem_gate && !grcg_cg_gate;"),
                        ("wire  [6:0] pend_vect2 = gdc2_vect[2][6:0];", "wire  [6:0] pend_vect2 = gdc2_vect[3][6:0];")]),
    # gdc2: CSRR/LPEN bytes read live. pq_s<k> pairs each snapshot byte still to be read with its live source.
    "gdc2_snd_live": ("src/pc9821/video/pc9821_gdc2.sv", "4fc99fd19~", "4fc99fd19",
                      dict(GDC2_OPTS, blacklist=("gdc2_snd_w",), old_add=GDC2_SND_OLD, new_add=GDC2_SND_NEW),
                      [("            gdc2_snd_c0  <= 1'b1;", "            gdc2_snd_c0  <= 1'b0;"),
                       ("3'd2:    gdc2_snd_w = gdc2_snd_c0 ? 8'hF0 : {4'hF, gdc2_csrw[2][3:0]};",
                        "3'd2:    gdc2_snd_w = gdc2_snd_c0 ? 8'hF0 : {4'hF, gdc2_csrw[2][7:4]};"),
                       ("3'd3:    gdc2_snd_w = gdc2_mask[0];", "3'd3:    gdc2_snd_w = gdc2_mask[1];")]),
    # gdc2: d_left at 14 bits. inv_d: a WRITE job's count has bits 15:14 clear (figure states excluded).
    "gdc2_dleft14": ("src/pc9821/video/pc9821_gdc2.sv", "01b19a716~", "01b19a716",
                     dict(GDC2_OPTS, blacklist=("d_left",),
                          old_add="(* keep *) wire [13:0] pq_dl = d_left[13:0]; (* keep *) wire inv_d = d_fig || "
                                  "(d_state == D_IDLE) || ((d_left[15:14] == 2'd0) && (d_state != D_FSTEP) && "
                                  "(d_state != D_FADV));",
                          new_add="(* keep *) wire [13:0] pq_dl = d_left; (* keep *) wire inv_d = 1'b1;"),
                     [("if (d_left == 14'd0) begin", "if (d_left == 14'd1) begin"),
                      ("wire        f_pix_last_w = (d_left == 14'd1);",
                       "wire        f_pix_last_w = (d_left[12:0] == 13'd1);")]),
    # egc: feed_lo, eq_b[7:0] and pick_b[7:0] from the byte-lane select. inv_w: a word unit is on lane 0 or 2.
    "egc_feed_lo": ("src/pc9821/core/pc9821_egc.sv", "e3536f2fa~", "e3536f2fa",
                    dict(EGC_OPTS, old_add="(* keep *) wire inv_w = !unit_word || (unit_lane == 4'd0) || "
                                           "(unit_lane == 4'd2);",
                         new_add="(* keep *) wire inv_w = 1'b1;"),
                    [("assign feed_lo[gp] = unit_write ? cpu_byte : quad_byte[gp];",
                      "assign feed_lo[gp] = unit_write ? cpu_word[7:0] : quad_byte[gp];"),
                     ("~(dq_b ^ fgc_b[7:0])};", "~(dq_w[7:0] ^ fgc_b[15:8])};"),
                     ("{unit_word ? dq_w[15:8] : 8'h00, dq_b}", "{unit_word ? dq_w[15:8] : 8'h00, dq_w[7:0]}")]),
    # egc: the two produce steps on one mask_step (the step register and m_lo_q); see EGC_STEP_*.
    "egc_mask_step": ("src/pc9821/core/pc9821_egc.sv", "23144bfe8~", "23144bfe8",
                      dict(EGC_OPTS, blacklist=EGC_STEP_BL, old_add=EGC_STEP_OLD_ADD, new_add=EGC_STEP_NEW_ADD),
                      [("        pr_remain_1 <= remain;\n", "        pr_remain_1 <= remain - 13'd1;\n"),
                       ("{m_lo_q, m_hi_c} : {m_hi_c, m_lo_q};", "{m_lo_c, m_hi_c} : {m_hi_c, m_lo_q};"),
                       ("  wire [3:0]  dblo_c  = produce_gated ? pr_db_lo : step_c[3:0];",
                        "  wire [3:0]  dblo_c  = produce_gated ? 4'd0 : step_c[3:0];"),
                       ("(unit_ext ? {m_lo_q, srcmask[7:0]}", "(unit_ext ? {m_lo_c, srcmask[7:0]}"),
                       ("        m_lo_q      <= m_lo_c;", "        m_lo_q      <= step_c[24:17];")]),
    # crtc: one cell index and incrementer for col40 and col80 (col40 wraps at 6 bits).
    "crtc_cell_index": ("src/pc9821/video/pc9821_crtc.sv", "a2ddb9083~", "a2ddb9083",
                        dict(with_files=CRTC_WITH),
                        [("{cell_n[6] && !v_col40, cell_n[5:0]}", "cell_n"),
                         ("(v_col40 ? {9'd0, f_c[5:0], 1'b0} : {9'd0, f_c})", "(v_col40 ? {9'd0, f_c} : {9'd0, f_c})")]),
}


# lane/ar-st area cuts. FDD_MODEL is fdd_media_shares' memory model (both_subst) and submodules.
FDD_MODEL = dict(both_subst=PROOFS["fdd_media_shares"][3]["both_subst"],
                 with_files=PROOFS["fdd_media_shares"][3]["with_files"])
FDD_SCAN = "((st == ST_WAIT) || (st == ST_SCAN) || (st == ST_SKIP))"
FDD_MNT = "(((st == ST_MNT) && (mcnt >= 11'h024)) || (st == ST_PARSE))"
FDD_D88V = ("(* keep *) wire pq_q = (st == ST_PARSE) ? d88_looks_valid_q : 1'b0; "
            "(* keep *) wire pq_d = %s ? d88_looks_valid : 1'b0; " % FDD_MNT)
FDD_D88V_BL = ("d88_looks_valid", "d88_looks_valid_q", "u_d88_valid.q", "u_d88_valid.d", "u_d88_valid.tap",
               "u_d88_valid.tap[0]", "u_d88_valid.tap[1]", "u_d88_valid.g_stage[0].r")
FDD_INV = ["(st != ST_SKIP) || (hi == 5'd0)", "(st != ST_WAIT) || (hi == 5'd0)",
           "!((st == ST_FSCAN) || (st == ST_FCHK) || (st == ST_FHDR)) || rq_fmt"]
FDD_INV_OLD = "".join("(* keep *) wire inv_%d = %s; " % (k, x) for k, x in enumerate(FDD_INV))
FDD_INV_NEW = "".join("(* keep *) wire inv_%d = 1'b1; " % k for k in range(len(FDD_INV)))
# pc9821_fdc samples hdr_c/h/r/n/sects only at `x_isid ? media_hdrv : m_rdy`: READ ID's hdrv (ahdrv with rq_hdr),
# and media_ord's compare while ST_DATA serves the byte. The proof observes them there.
FDD_HDR_OUT = ("(* keep *) wire [39:0] pq_o = (ahdrv && rq_hdr && (st == ST_READY)) ? "
               "{hdr_c, hdr_h, hdr_r, hdr_n, hdr_sects} : (((st == ST_WAIT) || (st == ST_DATA)) && rq_ord) ? "
               "{hdr_c, hdr_h, hdr_r, hdr_n, 8'd0} : 40'd0; ")
FDD_EM = ("(st == ST_SKIP) || (st == ST_DATA) || (st == ST_FHDR) || ((st == ST_WAIT) && rq_fmt && "
          "is_d88[req_u])")
PROOFS.update({
    "fdd_hdr_direct": ("src/pc9821/storage/pc9821_fdd_media.sv", "dc79283c3~", "dc79283c3",
        dict(FDD_MODEL,
             blacklist=("hdr_c", "hdr_h", "hdr_r", "hdr_n", "hdr_sects", "emit_left", "hdr_size", "scan_file_want",
                        "scan_file_ok"),
             old_add=("".join("(* keep *) wire [7:0] pq_b%d = (%s && (hi > 5'd%d)) ? hb[%d] : 8'd0; "
                              % (k, FDD_SCAN, k, k) for k in range(5))
                      + "(* keep *) wire [15:0] pq_e = (%s) ? emit_left : (st == ST_SCAN) ? (hi[4] ? "
                        "{hb[15], hb[14]} : (hi == 5'd15) ? {8'd0, hb[14]} : 16'd0) : 16'd0; " % FDD_EM
                      + FDD_HDR_OUT + FDD_INV_OLD
                      + "(* keep *) wire inv_h = !(ahdrv && rq_hdr) || (st == ST_READY); (* keep *) wire inv_w = "
                        "!(rq_hdr && rq_wr) && (!rq_fmt || rq_wr) && !(rq_ord && (rq_hdr || rq_wr)); "
                        "(* keep *) wire pq_h6 = hb[6][6]; (* keep *) wire [7:0] pq_h7 = hb[7]; "
                        "(* keep *) wire [7:0] pq_h8 = hb[8];"),
             new_add=("".join("(* keep *) wire [7:0] pq_b%d = (%s && (hi > 5'd%d)) ? %s : 8'd0; "
                              % (k, FDD_SCAN, k, x)
                              for k, x in enumerate(("hdr_c", "hdr_h", "hdr_r", "hdr_n", "hdr_sects")))
                      + "(* keep *) wire [15:0] pq_e = (%s) ? emit_left : (st == ST_SCAN) ? (hi[4] ? emit_left : "
                        "(hi == 5'd15) ? {8'd0, emit_left[7:0]} : 16'd0) : 16'd0; " % FDD_EM
                      + FDD_HDR_OUT + FDD_INV_NEW
                      + "(* keep *) wire inv_h = 1'b1; (* keep *) wire inv_w = 1'b1; (* keep *) wire pq_h6 = hb6; "
                        "(* keep *) wire [7:0] pq_h7 = hb7; (* keep *) wire [7:0] pq_h8 = hb8;")),
        [("4'd3:  hdr_n           <= cur_byte;", "4'd5:  hdr_n           <= cur_byte;"),
         ("4'd15: emit_left[15:8] <= cur_byte;", "4'd13: emit_left[15:8] <= cur_byte;"),
         ("if (hdr_c != rq_c)", "if (hdr_h != rq_c)")]),
    "fdd_tp0_flag": ("src/pc9821/storage/pc9821_fdd_media.sv", "8e96ab9ea~", "8e96ab9ea",
        dict(FDD_MODEL, blacklist=FDD_D88V_BL,
             old_add=("(* keep *) wire pq_t = %s ? ((tp0 != 22'd0) && !tp0[21] && (tp0[20:0] < walk_fdsz[20:0])) "
                      ": 1'b0; " % FDD_MNT) + FDD_D88V,
             new_add="(* keep *) wire pq_t = %s ? tp0_ok : 1'b0; " % FDD_MNT + FDD_D88V),
        [("(tp_w < walk_fdsz[20:0])", "(tp_w <= walk_fdsz[20:0])"),
         ("tp0_ok <= !tp_big && !(|cur_byte)", "tp0_ok <= !tp_big")]),
    "fdd_status_flags": ("src/pc9821/storage/pc9821_fdd_media.sv", "3dade7e78~", "3dade7e78",
        dict(FDD_MODEL, blacklist=FDD_D88V_BL + ("d88_major_ok",),
             old_add=("(* keep *) wire pq_7 = (%s && (hi > 5'd7)) ? (hb7 != 8'h00) : 1'b0; "
                      "(* keep *) wire [5:0] pq_8 = (%s && (hi > 5'd8)) ? {hb8 == 8'h10, hb8 == 8'hB0, hb8 == 8'hA0, "
                      "(hb8 == 8'hC0) || (hb8 == 8'hE0) || (hb8 == 8'hF0), (hb8 == 8'hE0) ? 2'd2 : (hb8 == 8'hF0) ? "
                      "2'd3 : 2'd0} : 6'd0; (* keep *) wire [2:0] pq_f = (((st == ST_MNT) && (mcnt >= 11'h01C)) || "
                      "(st == ST_PARSE)) ? {fd_type[7:6] == 2'd0, fd_type[7:5] == 3'd0, fd_type[3:0] != 4'd0} : "
                      "3'd0; " % (FDD_SCAN, FDD_SCAN)) + FDD_INV_OLD + FDD_D88V,
             new_add=("(* keep *) wire pq_7 = (%s && (hi > 5'd7)) ? hb7_nz : 1'b0; "
                      "(* keep *) wire [5:0] pq_8 = (%s && (hi > 5'd8)) ? {hb8_10, hb8_b0, hb8_a0, hb8_bad, hb8_ie} : "
                      "6'd0; (* keep *) wire [2:0] pq_f = (((st == ST_MNT) && (mcnt >= 11'h01C)) || "
                      "(st == ST_PARSE)) ? {ft_major_ok, ft_2dd, ft_minor} : 3'd0; " % (FDD_SCAN, FDD_SCAN))
                     + FDD_INV_NEW + FDD_D88V),
        [("hb8_ie  <= (cur_byte == 8'hE0) ? 2'd2 : (cur_byte == 8'hF0) ? 2'd3 : 2'd0;",
          "hb8_ie  <= (cur_byte == 8'hE0) ? 2'd3 : (cur_byte == 8'hF0) ? 2'd2 : 2'd0;"),
         ("ft_2dd      <= (cur_byte[7:5] == 3'd0);", "ft_2dd      <= (cur_byte[7:6] == 2'd0);")]),
    "fdd_scan_counter": ("src/pc9821/storage/pc9821_fdd_media.sv", "6eedbdf33~", "6eedbdf33",
        dict(FDD_MODEL, blacklist=("fs_i", "seen"),
             old_add=("(* keep *) wire [7:0] pq_fs = (st == ST_FSCAN) ? fs_i : 8'd0; (* keep *) wire [5:0] pq_s = "
                      "(((st == ST_WAIT) && !rq_fmt) || (st == ST_SCAN) || (st == ST_SKIP)) ? seen : 6'd0; "
                      "(* keep *) wire inv_f = !(((st == ST_SCAN) || (st == ST_SKIP)) && rq_fmt) && "
                      "(!((st == ST_FSCAN) || (st == ST_FCHK) || (st == ST_FHDR)) || rq_fmt);"),
             new_add=("(* keep *) wire [7:0] pq_fs = (st == ST_FSCAN) ? fs_i : 8'd0; (* keep *) wire [5:0] pq_s = "
                      "(((st == ST_WAIT) && !rq_fmt) || (st == ST_SCAN) || (st == ST_SKIP)) ? seen : 6'd0; "
                      "(* keep *) wire inv_f = 1'b1;")),
        [("fs_i     <= 8'd0;\n              hi       <= 5'd0;", "hi       <= 5'd0;")]),
    # pc9821_hdd_image writes out_lba/out_unit only with !probe_busy && !ata_inflight, which a request sets and only
    # its a_req_done clears; the share's assertion checks the contract in every system bench. Here the contract is
    # an environment register that holds the inputs while a_pend.
    "share_req_hold": ("src/pc9821/storage/pc9821_block_share.sv", "5a3157c27~", "5a3157c27",
        dict(with_files=("src/pc9821/storage/pc9821_block_io.sv",), blacklist=("grant_sel",),
             both_subst=(("    input  wire [31:0] a_req_lba,\n", "    input  wire [31:0] a_req_lba_in,\n"),
                         ("    input  wire        a_req_unit,\n", "    input  wire        a_req_unit_in,\n"),
                         ("  reg        a_pend;\n", ""),
                         ("  wire [1:0] eng_sel ",
                          "  reg        a_pend;\n  reg [32:0] e_q;\n"
                          "  wire [31:0] a_req_lba  = a_pend ? e_q[31:0] : a_req_lba_in;\n"
                          "  wire        a_req_unit = a_pend ? e_q[32] : a_req_unit_in;\n"
                          "  always @(posedge clk) if ((a_req_read || a_req_write) && !a_pend) "
                          "e_q <= {a_req_unit_in, a_req_lba_in};\n  wire [1:0] eng_sel ")),
             old_add="(* keep *) wire [32:0] pq_l = a_pend ? {a_pend_unit, a_pend_lba} : 33'd0;",
             new_add="(* keep *) wire [32:0] pq_l = a_pend ? e_q : 33'd0;"),
        [("{16'd0, b_pend_lba} : a_req_lba;", "{16'd0, b_pend_lba} : a_req_lba_in;"),
         ("(a_pend && a_pend_write && a_mnt_take)", "(a_pend && a_mnt_take)")]),
    "share_ext_mounted": ("src/pc9821/storage/pc9821_block_share.sv", "196059f2d~", "196059f2d",
        dict(with_files=("src/pc9821/storage/pc9821_block_io.sv",),
             blacklist=("engine.mounted_w", "engine.ext_mounted")),
        [(".ext_mounted(1'b1)", ".ext_mounted(1'b0)")]),
    "ata_block_mask": ("src/pc9821/storage/pc9821_ata.sv", "f33c57dca~", "f33c57dca",
        dict(with_files=("src/pc9821/common/pc9821_static_stage.sv",), blacklist=("block_pos", "write_pos_next"),
             old_add=("(* keep *) wire [6:0] pq_m = 7'(block_size - 8'd1); (* keep *) wire [6:0] pq_p = "
                      "block_pos[6:0]; (* keep *) wire [6:0] pq_s = 7'(set_multiple - 8'd1); (* keep *) wire [6:0] "
                      "pq_i = 7'(idle_set_multiple - 8'd1); (* keep *) wire inv_p = "
                      + " && ".join("(%s)" % " || ".join("(%s == 8'd%d)" % (x, 1 << b) for b in range(8))
                                    for x in ("block_size", "set_multiple", "idle_set_multiple"))
                      + " && (block_pos < block_size);"),
             new_add=("(* keep *) wire [6:0] pq_m = block_mask; (* keep *) wire [6:0] pq_p = block_pos; "
                      "(* keep *) wire [6:0] pq_s = set_multiple_m; (* keep *) wire [6:0] pq_i = "
                      "idle_set_multiple_m; (* keep *) wire inv_p = 1'b1;")),
        [("(pos + 7'd1) & mask", "(pos + 7'd1) & {mask[6:1], 1'b1}"),
         ("set_multiple_m <= sector_count[6:0] - 7'd1;", "set_multiple_m <= sector_count[6:0];")]),
    "ata_stride12": ("src/pc9821/storage/pc9821_ata.sv", "a072e7bbb~", "a072e7bbb",
        dict(with_files=("src/pc9821/common/pc9821_static_stage.sv",),
             blacklist=("idp_stride", "pio_byte", "div_divisor"),
             both_subst=(("cylinder_low} * idp_stride) +", "cylinder_low} ^ {16'd0, idp_stride[11:0]}) +"),),
             old_add=("(* keep *) wire [11:0] pq_st = idp_stride[11:0]; (* keep *) wire [7:0] pq_pw = "
                      "pio_byte[8:1]; (* keep *) wire inv_s = (idp_stride[15:12] == 4'd0) && (idp_stride != 16'd0) "
                      "&& (idp_sectors != 8'd0) && (idle_idp_sectors != 8'd0) && !pio_byte[0];"),
             new_add=("(* keep *) wire [11:0] pq_st = idp_stride; (* keep *) wire [7:0] pq_pw = pio_widx; "
                      "(* keep *) wire inv_s = 1'b1;")),
        [("16'(-{4'd0, idp_stride})", "16'(~{4'd0, idp_stride})"),
         ("{4'd0, idp_stride - 12'd1,", "{4'd0, idp_stride,")]),
    "atapi_bcd_narrow": ("src/pc9821/storage/pc9821_atapi.sv", "45692648f~", "45692648f",
        dict(params=(("SYS_CLOCK_HZ", "90000000"),), with_files=("src/pc9821/common/pc9821_static_stage.sv",),
             blacklist=("cv_sb", "cv_fb", "cv_sf", "cv_ff"),
             old_add=("(* keep *) wire inv_c = (!(cv_busy && cv_ph) || ((7'd75 * {1'b0, cv_s} + {7'd0, cv_x}) < "
                      "28'd4500)) && (!(cv_busy && !cv_ph) || (cv_s == 6'd0)) && (cv_x[20:13] == 8'd0 || "
                      "!(cv_busy && cv_ph));"),
             new_add="(* keep *) wire inv_c = 1'b1;"),
        [("(v >= 6'd50) ? 4'd5", "(v >= 6'd51) ? 4'd5"), ("t = (v >= 7'd70) ? 4'd7", "t = (v >= 7'd71) ? 4'd7")]),
})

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
