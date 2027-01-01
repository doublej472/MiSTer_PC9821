#!/usr/bin/env python3
"""check_reset_tree.py -- statically verify pc9821_reset_tree fan-out wiring and reset domains.

Verifies the structural reset-tree invariants across:
  1. src/pc9821/core/pc9821_reset_tree.sv
     - 1-stage registered fan-out (`always @(posedge clk) q_r <= {N{reset}};`),
       powering up in reset (`{N{1'b1}}`) with `preserve` / `DONT_MERGE_REGISTER`.
  2. src/pc9821/core/pc9821_system.sv
     - Contiguous `R_*` indices `0..R_N-1`, `pc9821_reset_tree #(.N(R_N)) u_reset_tree` fed
       from raw `reset` (never another copy), every `R_*` consumer wired to its assigned
       registered copy with its required reset-domain qualifier, and no submodule receiving
       raw `reset` except `u_reset_tree`, `memory` (own reset tree), and `u_raster_reseed`
       (which pairs raw `reset` with `rst_q[R_DOT]` to detect edges).
  3. src/pc9821/core/pc9821_memory_subsystem.sv
     - Contiguous `M_*` indices `0..M_N-1`, `pc9821_reset_tree #(.N(M_N)) u_reset_tree` fed
       from raw `reset`, every `M_*` consumer wired to its assigned registered copy with its
       required reset-domain qualifier (e.g. `loader` gated by `&& !pack_load_hold_r`,
       `open_bus` gated by `|| !cpu_run || !cpu_reset_n`), and no submodule other than
       `u_reset_tree` receiving raw `reset`.
  4. z486_mister.sv
     - Contiguous `T_*` indices `0..T_N-1`, `pc9821_reset_tree #(.N(T_N)) u_reset_tree` fed
       from `reset_sync_r[2]`, `warm_reset` on SDRAM gated by `rst_top[T_SDRAM] && !pack_load_hold`,
       and top-level UART/trace/info consumers wired to their registered `rst_top[T_*]` copies.

Usage:
  python3 tools/check/check_reset_tree.py            # verify repository files
  python3 tools/check/check_reset_tree.py --selftest # plant defects; every defect must be caught
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def strip_comments(text: str) -> str:
    return re.sub(r"//[^\n]*|/\*.*?\*/", lambda m: re.sub(r"[^\n]", " ", m.group(0)), text, flags=re.S)


def _skip_balanced(text: str, idx: int, open_ch: str = "(", close_ch: str = ")") -> int:
    depth = 0
    for i in range(idx, len(text)):
        if text[i] == open_ch:
            depth += 1
        elif text[i] == close_ch:
            depth -= 1
            if depth == 0:
                return i + 1
    return len(text)


def norm_expr(expr: str) -> str:
    return re.sub(r"\s+", " ", expr.strip())


def parse_localparams(clean: str, prefix: str) -> tuple[dict[str, int], int | None, list[str]]:
    errs: list[str] = []
    entries: dict[str, int] = {}
    count_val: int | None = None
    pat = re.compile(rf"\blocalparam\s+int\s+({prefix}[A-Z0-9_]+)\s*=\s*(\d+)\s*;")
    for m in pat.finditer(clean):
        name, val = m.group(1), int(m.group(2))
        if name == f"{prefix}N":
            count_val = val
        else:
            if name in entries:
                errs.append(f"duplicate localparam {name}")
            entries[name] = val
    if count_val is None:
        errs.append(f"missing {prefix}N localparam")
        return entries, None, errs
    vals = sorted(entries.values())
    expected = list(range(count_val))
    if vals != expected:
        errs.append(f"{prefix}* indices {vals} do not form contiguous 0..{count_val - 1}")
    return entries, count_val, errs


def parse_instances(clean: str) -> dict[str, tuple[str, dict[str, str]]]:
    """Return {inst_name: (mod_name, {port: expr})} for module instantiations."""
    out: dict[str, tuple[str, dict[str, str]]] = {}
    inst_re = re.compile(
        r"(?<![A-Za-z0-9_.$])([A-Za-z_]\w*)\s*(?:#\s*\(|\s+)([A-Za-z_]\w*)?"
    )
    keywords = {
        "module", "endmodule", "function", "endfunction", "task", "endtask",
        "always", "always_ff", "always_comb", "initial", "generate", "endgenerate",
        "if", "else", "for", "while", "case", "begin", "end", "wire", "reg", "logic",
        "localparam", "parameter", "input", "output", "inout", "assign", "typedef",
        "return", "import", "package",
    }
    n = len(clean)
    pos = 0
    while pos < n:
        m = re.search(r"\b([A-Za-z_]\w*)\b", clean[pos:])
        if not m:
            break
        mod = m.group(1)
        i = pos + m.end()
        pos = i
        if mod in keywords:
            continue
        while i < n and clean[i].isspace():
            i += 1
        if i < n and clean[i] == "#":
            i += 1
            while i < n and clean[i].isspace():
                i += 1
            if i >= n or clean[i] != "(":
                continue
            i = _skip_balanced(clean, i, "(", ")")
            while i < n and clean[i].isspace():
                i += 1
        im = re.match(r"([A-Za-z_]\w*)\b", clean[i:])
        if not im:
            continue
        inst = im.group(1)
        if inst in keywords:
            continue
        j = i + im.end()
        while j < n and clean[j].isspace():
            j += 1
        if j >= n or clean[j] != "(":
            continue
        end_paren = _skip_balanced(clean, j, "(", ")")
        k = end_paren
        while k < n and clean[k].isspace():
            k += 1
        if k >= n or clean[k] != ";":
            continue
        body = clean[j + 1:end_paren - 1]
        ports: dict[str, str] = {}
        p = 0
        bn = len(body)
        while p < bn:
            pm = re.search(r"\.([A-Za-z_]\w*)\s*\(", body[p:])
            if not pm:
                break
            pname = pm.group(1)
            open_p = p + pm.end() - 1
            close_p = _skip_balanced(body, open_p, "(", ")")
            ports[pname] = norm_expr(body[open_p + 1:close_p - 1])
            p = close_p
        if ports:
            out[inst] = (mod, ports)
        pos = k + 1
    return out


def check_reset_tree_rtl(text: str) -> list[str]:
    clean = strip_comments(text)
    errs: list[str] = []
    if "DONT_MERGE_REGISTER" not in text or "preserve" not in text:
        errs.append("pc9821_reset_tree.sv: missing preserve / DONT_MERGE_REGISTER synthesis attribute")
    if not re.search(r"\breg\s*\[\s*N\s*-\s*1\s*:\s*0\s*\]\s*q_r\s*=\s*\{\s*N\s*\{\s*1'b1\s*\}\s*\}\s*;", clean):
        errs.append("pc9821_reset_tree.sv: q_r must power up to {N{1'b1}}")
    if not re.search(r"\balways\s*@\s*\(\s*posedge\s+clk\s*\)\s*q_r\s*<=\s*\{\s*N\s*\{\s*reset\s*\}\s*\}\s*;", clean):
        errs.append("pc9821_reset_tree.sv: q_r must be 1-stage registered from reset on posedge clk")
    if not re.search(r"\bassign\s+q\s*=\s*q_r\s*;", clean):
        errs.append("pc9821_reset_tree.sv: output q must be driven directly by registered q_r")
    return errs


def _check_raw_reset_leak(
    fname: str,
    insts: dict[str, tuple[str, dict[str, str]]],
    raw_ident: str,
    allowed_raw: set[str],
) -> list[str]:
    errs: list[str] = []
    raw_re = re.compile(rf"(?<![A-Za-z0-9_.]){re.escape(raw_ident)}(?![A-Za-z0-9_])")
    for inst, (mod, ports) in insts.items():
        if inst in allowed_raw:
            continue
        for pname, expr in ports.items():
            if not re.search(r"(?:^|_)(?:reset|rst)(?:_|$)", pname):
                continue
            if raw_re.search(expr):
                errs.append(f"{fname}: instance '{inst}' ({mod}) port .{pname}({expr}) reads raw '{raw_ident}'")
    return errs


def check_system_sv(text: str) -> list[str]:
    clean = strip_comments(text)
    errs: list[str] = []
    entries, count_val, p_errs = parse_localparams(clean, "R_")
    errs.extend(f"pc9821_system.sv: {e}" for e in p_errs)
    insts = parse_instances(clean)

    # Reset tree instance itself must take raw reset.
    rt = insts.get("u_reset_tree")
    if not rt or rt[0] != "pc9821_reset_tree":
        errs.append("pc9821_system.sv: missing pc9821_reset_tree u_reset_tree instance")
    else:
        if rt[1].get("reset") != "reset":
            errs.append(f"pc9821_system.sv: u_reset_tree .reset({rt[1].get('reset')}) must be raw 'reset'")
        if rt[1].get("q") != "rst_q":
            errs.append(f"pc9821_system.sv: u_reset_tree .q({rt[1].get('q')}) must drive 'rst_q'")

    # No raw reset leaks except u_reset_tree, memory (own tree), and u_raster_reseed (edge detector).
    errs.extend(_check_raw_reset_leak("pc9821_system.sv", insts, "reset", {"u_reset_tree", "memory", "u_raster_reseed"}))

    # Verify required wire aliases for derived resets.
    wire_defs = {
        "rst_glue":      "rst_q[R_GLUE]",
        "rst_dbg":       "rst_q[R_DBG]",
        "cal_rst":       "rst_q[R_CAL] || !cpu_run",
        "ata_rst_n":     "!(rst_q[R_ATA] || !cpu_run || soft_reboot)",
        "atapi_rst_n":   "!(rst_q[R_ATAPI] || !cpu_run || soft_reboot)",
        "rst_n_sys_egcg": "!(rst_q[R_EGCG] || !cpu_run)",
        "rst_n_sys_crtc": "!(rst_q[R_CRTC] || !cpu_run_crtc)",
        "rst_n_sys_gdc2": "!(rst_q[R_GDC2] || !cpu_run)",
        "rst_n_sys_cg":  "!(rst_q[R_CG] || !cpu_run)",
        "rst_n_sys_dbg": "!(rst_q[R_DBG] || !cpu_run)",
    }
    for wname, want in wire_defs.items():
        wm = re.search(rf"\bwire\s+{wname}\s*=\s*([^;]+);", clean)
        if not wm:
            errs.append(f"pc9821_system.sv: missing wire definition '{wname}'")
        elif norm_expr(wm.group(1)) != want:
            errs.append(f"pc9821_system.sv: wire {wname} = '{norm_expr(wm.group(1))}', want '{want}'")

    # Verify every submodule consumer's reset port expression.
    expected_ports: list[tuple[str, str, str]] = [
        ("u_ram_cfg",        "reset",      "rst_glue"),
        ("cpu_reset_gate",   "reset",      "rst_q[R_GATE]"),
        ("u_cpu_resp_mux",   "reset",      "rst_glue"),
        ("iobus",            "reset",      "rst_q[R_IOBUS] || !cpu_run"),
        ("u_legacy",         "reset",      "rst_q[R_LEGACY] || !cpu_run"),
        ("u_gvram_line_tick","reset",      "rst_q[R_GVLINE]"),
        ("memory",           "reset",      "reset"),
        ("u_sdph",           "reset",      "rst_q[R_SDPH]"),
        ("u_mpu",            "reset",      "rst_q[R_MPU] || !cpu_run || !mpu_present_r"),
        ("u_rtc_load",       "cal_rst",    "cal_rst"),
        ("calendar",         "rst_n",      "!cal_rst"),
        ("rhythm_loader",    "reset",      "rst_q[R_RHY]"),
        ("sound",            "reset",      "rst_q[R_OPNA] || !cpu_run || soft_reboot"),
        ("input_remap",      "reset",      "rst_q[R_KBD] || !cpu_run"),
        ("gameport",         "reset",      "rst_q[R_GAME] || !cpu_run"),
        ("spb_ram",          "reset",      "rst_q[R_OPNA] || !cpu_run || !board_spb"),
        ("u_pcm_mem",        "reset",      "rst_q[R_PCM] || !cpu_run || board_spb"),
        ("pcm86",            "reset",      "rst_q[R_PCM] || !cpu_run || board_spb"),
        ("int5_share",       "reset",      "rst_q[R_INT5] || !cpu_run"),
        ("ide_irq_share",    "reset",      "rst_q[R_IDE9] || !cpu_run"),
        ("interrupts",       "reset_n",    "!(rst_q[R_INTR] || !cpu_run)"),
        ("keyboard",         "rst_n",      "!(rst_q[R_KBD] || !cpu_run)"),
        ("ata",              "rst_n",      "ata_rst_n"),
        ("hdd_image",        "rst_n",      "!rst_q[R_HDDI]"),
        ("atapi",            "rst_n",      "atapi_rst_n"),
        ("disk_led",         "reset",      "rst_q[R_LED]"),
        ("block_share",      "rst_n",      "!rst_q[R_BSH]"),
        ("fdd_media",        "reset",      "rst_q[R_FDD] || !cpu_run"),
        ("u_raster_reseed",  "rst_q",      "rst_q[R_DOT]"),
        ("u_egc_mem_gate",   "reset",      "!rst_n_sys_egcg"),
        ("u_crtc",           "rst_n_sys",  "rst_n_sys_crtc"),
        ("u_crtc",           "rst_n_vid",  "rst_n_vid"),
        ("u_gdc2",           "rst_n_sys",  "rst_n_sys_gdc2"),
        ("u_cg",             "rst_n_sys",  "rst_n_sys_cg"),
        ("dot_ce",           "reset",      "dot_reseed"),
        ("u_dbg_telemetry",  "rst_dbg",    "rst_dbg"),
        ("u_dbg_telemetry",  "rst_n_sys_dbg", "rst_n_sys_dbg"),
    ]
    for inst, pname, want in expected_ports:
        if inst not in insts:
            errs.append(f"pc9821_system.sv: missing expected instance '{inst}'")
            continue
        got = insts[inst][1].get(pname)
        if got != want:
            errs.append(f"pc9821_system.sv: {inst}.{pname} = '{got}', want '{want}'")

    # Every R_* copy must be referenced at least once.
    for rname in sorted(entries):
        if not re.search(rf"\brst_q\s*\[\s*{re.escape(rname)}\s*\]", clean):
            errs.append(f"pc9821_system.sv: unused reset-tree copy rst_q[{rname}]")
    return errs


def check_memory_subsystem_sv(text: str) -> list[str]:
    clean = strip_comments(text)
    errs: list[str] = []
    entries, _count_val, p_errs = parse_localparams(clean, "M_")
    errs.extend(f"pc9821_memory_subsystem.sv: {e}" for e in p_errs)
    insts = parse_instances(clean)

    rt = insts.get("u_reset_tree")
    if not rt or rt[0] != "pc9821_reset_tree":
        errs.append("pc9821_memory_subsystem.sv: missing pc9821_reset_tree u_reset_tree instance")
    else:
        if rt[1].get("reset") != "reset":
            errs.append(f"pc9821_memory_subsystem.sv: u_reset_tree .reset({rt[1].get('reset')}) must be raw 'reset'")
        if rt[1].get("q") != "rst_q":
            errs.append(f"pc9821_memory_subsystem.sv: u_reset_tree .q({rt[1].get('q')}) must drive 'rst_q'")

    errs.extend(_check_raw_reset_leak("pc9821_memory_subsystem.sv", insts, "reset", {"u_reset_tree"}))

    expected_ports: list[tuple[str, str, str]] = [
        ("loader",          "reset",     "rst_q[M_LOAD] && !pack_load_hold_r"),
        ("u_window",        "reset",     "rst_q[M_WIN] || !cpu_run"),
        ("u_dma_route",     "reset",     "rst_q[M_DMA]"),
        ("u_font_fetch",    "reset",     "rst_q[M_DMA]"),
        ("open_bus",        "reset",     "rst_q[M_OPEN] || !cpu_run || !cpu_reset_n"),
        ("u_pegc_arb",      "reset",     "rst_q[M_PEGC] || !cpu_run"),
        ("u_gvram_cluster", "rst_vis",   "rst_q[M_VIS] || !cpu_run"),
        ("u_gvram_cluster", "rst_share", "rst_q[M_SHARE] || !cpu_run"),
        ("u_gvram_cluster", "rst_arb",   "rst_q[M_ARB] || !cpu_run"),
        ("u_gvram_cluster", "rst_pscan", "rst_q[M_PSCAN] || !cpu_run"),
        ("u_gvram_cluster", "rst_gscan", "rst_q[M_GSCAN] || !cpu_run"),
        ("u_gvram_cluster", "rst_grcg",  "rst_q[M_GRCG] || !cpu_run"),
        ("u_gvram_cluster", "rst_egc",   "rst_q[M_EGC] || !cpu_run"),
        ("u_pegc_pace",     "reset",     "rst_q[M_PACE] || !cpu_run"),
        ("u_storebuf",      "reset",     "rst_q[M_SBUF] || !cpu_run"),
        ("u_resp_queue",    "reset",     "rst_q[M_ROUTE]"),
    ]
    for inst, pname, want in expected_ports:
        if inst not in insts:
            errs.append(f"pc9821_memory_subsystem.sv: missing expected instance '{inst}'")
            continue
        got = insts[inst][1].get(pname)
        if got != want:
            errs.append(f"pc9821_memory_subsystem.sv: {inst}.{pname} = '{got}', want '{want}'")

    for mname in sorted(entries):
        if not re.search(rf"\brst_q\s*\[\s*{re.escape(mname)}\s*\]", clean):
            errs.append(f"pc9821_memory_subsystem.sv: unused reset-tree copy rst_q[{mname}]")
    return errs


def check_mister_top_sv(text: str) -> list[str]:
    clean = strip_comments(text)
    errs: list[str] = []
    entries, _count_val, p_errs = parse_localparams(clean, "T_")
    errs.extend(f"z486_mister.sv: {e}" for e in p_errs)
    insts = parse_instances(clean)

    rt = insts.get("u_reset_tree")
    if not rt or rt[0] != "pc9821_reset_tree":
        errs.append("z486_mister.sv: missing pc9821_reset_tree u_reset_tree instance")
    else:
        if rt[1].get("reset") != "reset_sync_r[2]":
            errs.append(f"z486_mister.sv: u_reset_tree .reset({rt[1].get('reset')}) must be 'reset_sync_r[2]'")
        if rt[1].get("q") != "rst_top":
            errs.append(f"z486_mister.sv: u_reset_tree .q({rt[1].get('q')}) must drive 'rst_top'")

    # Check top-level SDRAM backend warm_reset & cold reset, info_arb, and pc9821_system.
    sdram_insts = [(k, v) for k, v in insts.items() if v[0] == "sdram_backend"]
    if not sdram_insts:
        errs.append("z486_mister.sv: missing sdram_backend instance")
    else:
        sname, (_, sports) = sdram_insts[0]
        if sports.get("warm_reset") != "rst_top[T_SDRAM] && !pack_load_hold":
            errs.append(f"z486_mister.sv: {sname}.warm_reset = '{sports.get('warm_reset')}', want 'rst_top[T_SDRAM] && !pack_load_hold'")
        if sports.get("reset") != "clk_lost_r[2]":
            errs.append(f"z486_mister.sv: {sname}.reset = '{sports.get('reset')}', want 'clk_lost_r[2]'")

    sys_insts = [(k, v) for k, v in insts.items() if v[0] == "pc9821_system"]
    if not sys_insts:
        errs.append("z486_mister.sv: missing pc9821_system instance")
    else:
        sname, (_, sports) = sys_insts[0]
        if sports.get("reset") != "reset_sync_r[2]":
            errs.append(f"z486_mister.sv: {sname}.reset = '{sports.get('reset')}', want 'reset_sync_r[2]'")

    if "u_info_arb" not in insts or insts["u_info_arb"][1].get("reset") != "rst_top[T_UART]":
        errs.append("z486_mister.sv: u_info_arb.reset must be 'rst_top[T_UART]'")

    for tname in sorted(entries):
        if not re.search(rf"\brst_top\s*\[\s*{re.escape(tname)}\s*\]", clean):
            errs.append(f"z486_mister.sv: unused reset-tree copy rst_top[{tname}]")
    return errs


def check_all(root: Path = ROOT) -> list[str]:
    rt_src = (root / "src/pc9821/core/pc9821_reset_tree.sv").read_text(errors="replace")
    sys_src = (root / "src/pc9821/core/pc9821_system.sv").read_text(errors="replace")
    mem_src = (root / "src/pc9821/core/pc9821_memory_subsystem.sv").read_text(errors="replace")
    top_src = (root / "z486_mister.sv").read_text(errors="replace")
    errs: list[str] = []
    errs.extend(check_reset_tree_rtl(rt_src))
    errs.extend(check_system_sv(sys_src))
    errs.extend(check_memory_subsystem_sv(mem_src))
    errs.extend(check_mister_top_sv(top_src))
    return errs


def run_selftest() -> int:
    rt_src = (ROOT / "src/pc9821/core/pc9821_reset_tree.sv").read_text(errors="replace")
    sys_src = (ROOT / "src/pc9821/core/pc9821_system.sv").read_text(errors="replace")
    mem_src = (ROOT / "src/pc9821/core/pc9821_memory_subsystem.sv").read_text(errors="replace")
    top_src = (ROOT / "z486_mister.sv").read_text(errors="replace")

    # Baseline must pass cleanly.
    base_errs = check_all(ROOT)
    assert not base_errs, f"baseline failed: {base_errs}"

    # 1. Unregistered reset tree
    assert check_reset_tree_rtl(rt_src.replace("always @(posedge clk) q_r <= {N{reset}};", "assign q_r = {N{reset}};")), \
        "missed unregistered pc9821_reset_tree"
    # 2. Power-up 0 instead of 1
    assert check_reset_tree_rtl(rt_src.replace("{N{1'b1}}", "{N{1'b0}}")), \
        "missed power-up 0 in pc9821_reset_tree"
    # 3. Submodule in pc9821_system put back on raw reset
    assert check_system_sv(sys_src.replace(".reset(rst_q[R_IOBUS] || !cpu_run)", ".reset(reset || !cpu_run)")), \
        "missed raw reset on iobus"
    # 4. Reset tree fed from another copy
    assert check_system_sv(sys_src.replace(
        "pc9821_reset_tree #(.N(R_N)) u_reset_tree (.clk(clk_sys), .reset(reset), .q(rst_q));",
        "pc9821_reset_tree #(.N(R_N)) u_reset_tree (.clk(clk_sys), .reset(rst_q[0]), .q(rst_q));"
    )), "missed chained u_reset_tree in pc9821_system"
    # 5. Missing soft_reboot on ATA
    assert check_system_sv(sys_src.replace("!(rst_q[R_ATA]   || !cpu_run || soft_reboot)", "!(rst_q[R_ATA] || !cpu_run)")), \
        "missed dropped soft_reboot on ATA"
    # 6. Missing pack_load_hold_r on rom_loader in memory_subsystem
    assert check_memory_subsystem_sv(mem_src.replace("rst_q[M_LOAD] && !pack_load_hold_r", "rst_q[M_LOAD]")), \
        "missed dropped pack_load_hold_r on rom_loader"
    # 7. Raw reset leak in memory_subsystem
    assert check_memory_subsystem_sv(mem_src.replace(".reset(rst_q[M_WIN] || !cpu_run)", ".reset(reset || !cpu_run)")), \
        "missed raw reset on u_window"
    # 8. Missing pack_load_hold on SDRAM warm_reset in z486_mister.sv
    assert check_mister_top_sv(top_src.replace("rst_top[T_SDRAM] && !pack_load_hold", "rst_top[T_SDRAM]")), \
        "missed dropped pack_load_hold on SDRAM warm_reset"

    print("RESET TREE CHECKER SELFTEST: PASS (8 planted defects caught)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Static reset-tree fan-out and domain checker.")
    ap.add_argument("--selftest", action="store_true", help="Run planted-defect self-tests")
    args = ap.parse_args()
    if args.selftest:
        return run_selftest()
    errs = check_all(ROOT)
    if errs:
        for e in errs:
            print(f"ERROR: {e}", file=sys.stderr)
        print(f"RESET TREE CHECK: FAIL ({len(errs)} error(s))", file=sys.stderr)
        return 1
    print("RESET TREE CHECK: PASS (pc9821_reset_tree + pc9821_system + pc9821_memory_subsystem + z486_mister)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
