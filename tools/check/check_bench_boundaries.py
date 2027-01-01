#!/usr/bin/env python3
"""check_bench_boundaries.py -- enforce pure black-box testbench boundaries on RTL modules.

Every testbench under tests/pc9821/tb_*.sv must interact with design RTL strictly through
public module ports, never by peeking or poking internal RTL nets/registers hierarchically
(`dut.internal_reg`, `force dut.sig = ...`).

Scope-accurate static scan:
  - `design_mods`: modules defined in z486_mister.sv and src/**/*.{sv,v} (excluding
    src/z486/tests/**), plus thin DUT wrapper modules tests/pc9821/*_{dut,harness}.sv.
  - Excludes golden reference models (*_ref.sv), simulation memory/BFM models
    (sdram_backend_model, xsds_128mbyte_sdram_model, z486_stub, z486_bfm), local bench
    structs, package references (`pkg::sym`), and SV method calls (`.push_back()`, `.size()`).
  - Instantiation maps are scoped strictly per `module ... endmodule` block so multi-module
    benches (e.g. tb_pc9821_sysclk_invariance.sv) never collide on common instance names.
  - Recursively scans `include "*.svh"` helper files included by a bench.

Shrink-only ratchet against tools/check/check_bench_boundaries_allowlist.json:
  1. Any bench not in the allowlist fails immediately on any peek or poke.
  2. Any allowlisted bench fails if it adds a new peek/poke path or promotes a peek to a poke.
  3. Stale entries (paths already fixed and no longer present) fail until pruned via `--prune`.
  4. `--check-empty` requires 0 peeking benches, 0 pokes, and an empty allowlist.

Usage:
  python3 tools/check/check_bench_boundaries.py                # verify against ratchet allowlist
  python3 tools/check/check_bench_boundaries.py --prune        # shrink allowlist (never adds)
  python3 tools/check/check_bench_boundaries.py --check-empty  # require 0 peeks, 0 pokes
  python3 tools/check/check_bench_boundaries.py --summary      # print per-module breakdown
  python3 tools/check/check_bench_boundaries.py --selftest     # run planted parser/ratchet tests
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TB_DIR = ROOT / "tests/pc9821"
ALLOWLIST_PATH = ROOT / "tools/check/check_bench_boundaries_allowlist.json"

SV_KEYWORDS = frozenset({
    "if", "else", "for", "while", "do", "case", "casex", "casez", "begin", "end",
    "function", "task", "module", "endmodule", "generate", "endgenerate", "always",
    "always_ff", "always_comb", "always_latch", "initial", "assign", "wire", "reg",
    "logic", "bit", "byte", "int", "integer", "real", "realtime", "string", "typedef",
    "struct", "enum", "union", "package", "endpackage", "interface", "endinterface",
    "class", "endclass", "parameter", "localparam", "input", "output", "inout",
    "return", "repeat", "forever", "fork", "join", "disable", "wait", "force", "release",
})


def strip_code(text: str) -> str:
    """Blank comments and string literals while preserving exact newlines and offsets."""
    return re.sub(
        r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"',
        lambda m: re.sub(r"[^\n]", " ", m.group(0)),
        text,
        flags=re.S,
    )


def collect_design_modules(root: Path = ROOT) -> set[str]:
    """Collect all RTL module names from z486_mister.sv, src/**, and tests/pc9821/*_dut.sv."""
    mods: set[str] = set()
    files: list[Path] = []
    top = root / "z486_mister.sv"
    if top.is_file():
        files.append(top)
    src_dir = root / "src"
    if src_dir.is_dir():
        for ext in ("*.sv", "*.v"):
            for p in src_dir.rglob(ext):
                rel = p.relative_to(root).as_posix()
                if rel.startswith("src/z486/tests/"):
                    continue
                files.append(p)
    tb_dir = root / "tests/pc9821"
    if tb_dir.is_dir():
        for pat in ("*_dut.sv", "*_harness.sv"):
            for p in tb_dir.glob(pat):
                files.append(p)
    mod_re = re.compile(r"\bmodule\s+(?:automatic\s+|static\s+)?([A-Za-z_]\w*)\b")
    for f in files:
        txt = strip_code(f.read_text(errors="replace"))
        for m in mod_re.finditer(txt):
            mods.add(m.group(1))
    return mods


def _skip_balanced(text: str, open_idx: int, open_ch: str = "(", close_ch: str = ")") -> int:
    """Return index immediately after matching close_ch, or len(text)."""
    depth = 0
    for i in range(open_idx, len(text)):
        c = text[i]
        if c == open_ch:
            depth += 1
        elif c == close_ch:
            depth -= 1
            if depth == 0:
                return i + 1
    return len(text)


def _split_module_scopes(clean_text: str) -> list[tuple[str, str]]:
    """Split stripped SV text into (module_name, module_body) pairs."""
    scopes: list[tuple[str, str]] = []
    pos = 0
    mod_re = re.compile(r"\bmodule\s+(?:automatic\s+|static\s+)?([A-Za-z_]\w*)\b")
    end_re = re.compile(r"\bendmodule\b")
    while True:
        m = mod_re.search(clean_text, pos)
        if not m:
            break
        em = end_re.search(clean_text, m.end())
        if not em:
            scopes.append((m.group(1), clean_text[m.end():]))
            break
        scopes.append((m.group(1), clean_text[m.end():em.start()]))
        pos = em.end()
    return scopes


def _find_instances(scope_body: str, target_mods: set[str]) -> dict[str, str]:
    """Return {inst_name: mod_name} for instantiations of target_mods in one module scope."""
    inst_map: dict[str, str] = {}
    if not target_mods:
        return inst_map
    # Walk candidate identifier tokens; fast filter via target_mods membership.
    tok_re = re.compile(r"(?<![A-Za-z0-9_.$`:])([A-Za-z_]\w*)\b")
    n = len(scope_body)
    for m in tok_re.finditer(scope_body):
        mod = m.group(1)
        if mod not in target_mods:
            continue
        i = m.end()
        # Skip whitespace
        while i < n and scope_body[i].isspace():
            i += 1
        # Optional parameter override #(...)
        if i < n and scope_body[i] == "#":
            i += 1
            while i < n and scope_body[i].isspace():
                i += 1
            if i >= n or scope_body[i] != "(":
                continue
            i = _skip_balanced(scope_body, i, "(", ")")
            while i < n and scope_body[i].isspace():
                i += 1
        # Instance name
        im = re.match(r"([A-Za-z_]\w*)\b", scope_body[i:])
        if not im:
            continue
        inst = im.group(1)
        if inst in SV_KEYWORDS:
            continue
        j = i + im.end()
        while j < n and scope_body[j].isspace():
            j += 1
        # Optional unpacked instance array [N-1:0]
        if j < n and scope_body[j] == "[":
            j = _skip_balanced(scope_body, j, "[", "]")
            while j < n and scope_body[j].isspace():
                j += 1
        if j < n and scope_body[j] == "(":
            inst_map[inst] = mod
    return inst_map


def _find_block_labels(scope_body: str) -> set[str]:
    """Return named `begin : <label>` block labels in one module scope."""
    labels: set[str] = set()
    for m in re.finditer(r"\bbegin\s*:\s*([A-Za-z_]\w*)\b", scope_body):
        lbl = m.group(1)
        if lbl not in SV_KEYWORDS:
            labels.add(lbl)
    return labels


def _parse_hier_segments(body: str, root_name: str, root_end: int) -> tuple[list[str], int]:
    """Parse `.seg` hierarchical suffix starting at root_end, skipping optional `[idx]` selects.

    Returns (segments_list_including_root, final_ident_end_offset).
    """
    segs = [root_name]
    n = len(body)
    i = root_end
    last_ident_end = root_end
    while i < n:
        j = i
        while j < n and body[j].isspace():
            j += 1
        while j < n and body[j] == "[":
            j = _skip_balanced(body, j, "[", "]")
            while j < n and body[j].isspace():
                j += 1
        if j < n and body[j] == ".":
            j += 1
            while j < n and body[j].isspace():
                j += 1
            im = re.match(r"([A-Za-z_]\w*)\b", body[j:])
            if not im:
                break
            segs.append(im.group(1))
            i = j + im.end()
            last_ident_end = i
        else:
            break
    return segs, last_ident_end


def _is_poke(scope_body: str, start: int, end: int) -> bool:
    """Classify whether hierarchical ref scope_body[start:end] is written/forced/released."""
    # Look backward to the start of the current statement/clause.
    stmt_start = max(
        scope_body.rfind(";", 0, start),
        scope_body.rfind("\n", 0, start),
    )
    prefix = scope_body[stmt_start + 1:start]
    # Target of force/release/assign (must not already have '=' before our ref).
    if re.search(r"\b(?:force|release|assign)\b", prefix) and "=" not in prefix:
        return True
    # Also handle multi-line `force\n  dut.x = 1;`
    wide_start = scope_body.rfind(";", 0, start)
    wide_prefix = scope_body[wide_start + 1:start]
    if re.search(r"\b(?:force|release)\b", wide_prefix) and "=" not in wide_prefix:
        return True

    # Look forward past optional bit/array selects [ ... ] for an assignment operator.
    i = end
    n = len(scope_body)
    while i < n:
        while i < n and scope_body[i].isspace():
            i += 1
        if i < n and scope_body[i] == "[":
            i = _skip_balanced(scope_body, i, "[", "]")
        else:
            break
    tail = scope_body[i:i + 4]
    if re.match(r"^(?:<=|=(?!=)|\+=|-=|\+\+|--)", tail):
        return True
    return False


def _expand_local_includes(raw_text: str, base_dir: Path, seen: set[Path] | None = None) -> str:
    """Inline `include "*.svh"` files from base_dir (ignoring huge vector tables cleanly)."""
    if seen is None:
        seen = set()
    inc_re = re.compile(r'^\s*`include\s+"([^"]+\.svh)"', re.M)

    def repl(m: re.Match[str]) -> str:
        name = m.group(1)
        p = (base_dir / name).resolve()
        if p in seen or not p.is_file():
            return ""
        # Vector lookup tables are pure parameter/array data; skip files >200 KB for speed.
        if p.stat().st_size > 200_000:
            return ""
        seen.add(p)
        return _expand_local_includes(p.read_text(errors="replace"), p.parent, seen)

    return inc_re.sub(repl, raw_text)


def scan_bench_text(
    raw_text: str,
    design_mods: set[str],
    base_dir: Path | None = None,
) -> tuple[set[str], set[str]]:
    """Scan one bench source and return (peeks, pokes) as canonical '<mod>:<inst>.<path>' sets.

    Note: a path classified as a poke is recorded in `pokes` (and NOT duplicated in `peeks`,
    unless it is ALSO read elsewhere — actually keeping `peeks` = read-only refs and `pokes` =
    written/forced refs, where any path that is both read and written lives in `pokes` only if
    we want disjoint sets, OR `peeks` holds all reads and `pokes` holds all writes. Here we keep
    them cleanly disjoint: `pokes` = paths ever written/forced/released, `peeks` = read-only paths,
    so promoting a read-only peek to a poke is always caught!).
    """
    if base_dir is not None:
        raw_text = _expand_local_includes(raw_text, base_dir)
    clean = strip_code(raw_text)
    scopes = _split_module_scopes(clean)
    local_mods = {name for name, _ in scopes}
    known_mods = design_mods | local_mods
    inst_maps: dict[str, dict[str, str]] = {}
    block_labels: dict[str, set[str]] = {}
    for mod_name, body in scopes:
        imap = _find_instances(body, known_mods)
        inst_maps[mod_name] = imap
        block_labels[mod_name] = _find_block_labels(body) - set(imap)

    all_refs: set[str] = set()
    poke_refs: set[str] = set()

    for scope_name, body in scopes:
        roots = set(inst_maps.get(scope_name, ())) | block_labels.get(scope_name, set())
        if not roots:
            continue
        root_alt = "|".join(re.escape(k) for k in sorted(roots, key=len, reverse=True))
        root_re = re.compile(rf"(?<![A-Za-z0-9_.$`:])({root_alt})\b")
        pos = 0
        while pos < len(body):
            hm = root_re.search(body, pos)
            if not hm:
                break
            root_name = hm.group(1)
            segs, end_pos = _parse_hier_segments(body, root_name, hm.end())
            pos = end_pos
            if len(segs) < 2:
                continue
            # Ignore SV method calls like q.push_back(...) or s.len().
            j = end_pos
            while j < len(body) and body[j].isspace():
                j += 1
            if j < len(body) and body[j] == "(":
                continue

            # Walk nested wrapper instances / named generate blocks until an RTL module is entered.
            cur_mod = scope_name
            visited: set[tuple[str, int]] = set()
            hit_mod: str | None = None
            for idx, seg in enumerate(segs[:-1]):
                if (cur_mod, idx) in visited:
                    break
                visited.add((cur_mod, idx))
                cmap = inst_maps.get(cur_mod, {})
                if seg in cmap:
                    nxt = cmap[seg]
                    if nxt in design_mods:
                        hit_mod = nxt
                        break
                    if nxt in local_mods:
                        cur_mod = nxt
                        continue
                    break
                if seg in block_labels.get(cur_mod, set()):
                    continue
                break

            if hit_mod is None:
                continue
            key = f"{hit_mod}:{'.'.join(segs)}"
            all_refs.add(key)
            if _is_poke(body, hm.start(), end_pos):
                poke_refs.add(key)

    peek_refs = all_refs - poke_refs
    return peek_refs, poke_refs


def scan_tree(root: Path = ROOT) -> dict[str, dict[str, list[str]]]:
    """Scan all tests/pc9821/tb_*.sv files and return non-empty {bench: {peeks, pokes}}."""
    design_mods = collect_design_modules(root)
    tb_dir = root / "tests/pc9821"
    out: dict[str, dict[str, list[str]]] = {}
    for bf in sorted(tb_dir.glob("tb_*.sv")):
        peeks, pokes = scan_bench_text(bf.read_text(errors="replace"), design_mods, base_dir=tb_dir)
        if peeks or pokes:
            out[bf.name] = {
                "peeks": sorted(peeks),
                "pokes": sorted(pokes),
            }
    return out


def check_against_allowlist(
    found: dict[str, dict[str, list[str]]],
    allowlist: dict[str, dict[str, list[str]]],
) -> tuple[list[str], list[str]]:
    """Compare scan results against shrink-only allowlist.

    Returns (regressions, stale_entries).
    """
    regressions: list[str] = []
    stale: list[str] = []

    for bench, data in sorted(found.items()):
        f_peeks = set(data.get("peeks", []))
        f_pokes = set(data.get("pokes", []))
        if bench not in allowlist:
            for p in sorted(f_pokes):
                regressions.append(f"{bench}: unallowlisted RTL POKE '{p}' (clean bench regressed)")
            for p in sorted(f_peeks):
                regressions.append(f"{bench}: unallowlisted RTL PEEK '{p}' (clean bench regressed)")
            continue
        a_peeks = set(allowlist[bench].get("peeks", []))
        a_pokes = set(allowlist[bench].get("pokes", []))
        for p in sorted(f_pokes - a_pokes):
            if p in a_peeks:
                regressions.append(f"{bench}: RTL PEEK '{p}' promoted to POKE")
            else:
                regressions.append(f"{bench}: new RTL POKE '{p}' not in allowlist")
        for p in sorted(f_peeks - a_peeks - a_pokes):
            regressions.append(f"{bench}: new RTL PEEK '{p}' not in allowlist")
        for p in sorted(a_pokes - f_pokes):
            # Note: demoting a poke to a peek still makes the poke stale.
            stale.append(f"{bench}: stale POKE '{p}'")
        for p in sorted(a_peeks - f_peeks - f_pokes):
            stale.append(f"{bench}: stale PEEK '{p}'")

    for bench in sorted(set(allowlist) - set(found)):
        stale.append(f"{bench}: bench is now clean black-box (remove from allowlist)")

    return regressions, stale


def prune_allowlist(
    found: dict[str, dict[str, list[str]]],
    allowlist: dict[str, dict[str, list[str]]],
) -> dict[str, dict[str, list[str]]]:
    """Return shrunk allowlist keeping only entries still present in `found` (never adds)."""
    pruned: dict[str, dict[str, list[str]]] = {}
    for bench, a_data in sorted(allowlist.items()):
        if bench not in found:
            continue
        f_peeks = set(found[bench].get("peeks", []))
        f_pokes = set(found[bench].get("pokes", []))
        a_peeks = set(a_data.get("peeks", []))
        a_pokes = set(a_data.get("pokes", []))
        # Keep intersection only (if a poke was demoted to peek, it shrinks cleanly to peek).
        new_pokes = sorted(a_pokes & f_pokes)
        new_peeks = sorted((a_peeks | (a_pokes - f_pokes)) & f_peeks)
        if new_peeks or new_pokes:
            pruned[bench] = {"peeks": new_peeks, "pokes": new_pokes}
    return pruned


def run_selftest() -> int:
    """Plant all 7 parser edge cases and 4 ratchet rules, verifying exact catch/ignore behavior."""
    design_mods = {"pc9821_kbd", "pc9821_pit", "pc9821_system"}

    # (a) True peek
    peeks, pokes = scan_bench_text(
        """
        module tb_a;
          pc9821_kbd #(.SYS_CLOCK_HZ(50_000_000)) dut (.clk(clk));
          wire x = dut.rx_cnt;
        endmodule
        """,
        design_mods,
    )
    assert peeks == {"pc9821_kbd:dut.rx_cnt"} and not pokes, f"case a failed: {peeks} {pokes}"

    # (b) True force poke + NBA poke + release poke
    peeks, pokes = scan_bench_text(
        """
        module tb_b;
          pc9821_system dut (.clk(clk));
          initial begin
            force dut.z_valid = 1'b1;
            release dut.z_ready;
            dut.sub.reg_q <= 8'hAA;
          end
        endmodule
        """,
        design_mods,
    )
    assert not peeks and pokes == {
        "pc9821_system:dut.z_valid",
        "pc9821_system:dut.z_ready",
        "pc9821_system:dut.sub.reg_q",
    }, f"case b failed: {peeks} {pokes}"

    # (c) Multi-module scoped `dut`: one scope instantiates a model, another instantiates RTL
    peeks, pokes = scan_bench_text(
        """
        module helper_model;
          sdram_backend_model dut (.clk(clk));
          wire y = dut.internal_cnt;
        endmodule
        module tb_c;
          pc9821_pit dut (.clk(clk));
          wire z = dut.ch0_cnt;
        endmodule
        """,
        design_mods,
    )
    assert peeks == {"pc9821_pit:dut.ch0_cnt"} and not pokes, f"case c failed: {peeks} {pokes}"

    # (d) SV queue/string methods ignored even on same-named local variable or method syntax
    peeks, pokes = scan_bench_text(
        """
        module tb_d;
          int q[$];
          string s;
          pc9821_kbd dut (.clk(clk));
          initial begin
            q.push_back(1);
            if (q.size() == 0 || s.len() == 0 || s.substr(0, 1) == "") ;
            dut.helper_task(1);
          end
        endmodule
        """,
        design_mods,
    )
    assert not peeks and not pokes, f"case d failed: {peeks} {pokes}"

    # (e) Package reference ignored
    peeks, pokes = scan_bench_text(
        """
        module tb_e;
          pc9821_kbd dut (.clk(clk));
          localparam int X = pc9821_ports_pkg::HX_0041;
        endmodule
        """,
        design_mods,
    )
    assert not peeks and not pokes, f"case e failed: {peeks} {pokes}"

    # (f) Local bench struct ignored
    peeks, pokes = scan_bench_text(
        """
        module tb_f;
          typedef struct { int state; } item_t;
          item_t item;
          pc9821_kbd dut (.clk(clk));
          initial item.state = 3;
        endmodule
        """,
        design_mods,
    )
    assert not peeks and not pokes, f"case f failed: {peeks} {pokes}"

    # (g) Golden *_ref model peek ignored
    peeks, pokes = scan_bench_text(
        """
        module tb_g;
          pc9821_kbd_ref ref0 (.clk(clk));
          pc9821_kbd dut (.clk(clk));
          wire [7:0] r = ref0.rx_cnt;
        endmodule
        """,
        design_mods,
    )
    assert not peeks and not pokes, f"case g failed: {peeks} {pokes}"

    # (h) Nested wrapper peek & poke caught; wrapper's own local signal ignored
    peeks, pokes = scan_bench_text(
        """
        module probe_inner;
          pc9821_kbd dut (.clk(clk));
          wire done = 1'b1;
        endmodule
        module probe_outer;
          probe_inner mid ();
        endmodule
        module tb_h;
          probe_outer wrap ();
          wire ok = wrap.mid.done;
          wire x = wrap.mid.dut.rx_cnt;
          initial begin
            force wrap.mid.dut.state_q = 2'd0;
          end
        endmodule
        """,
        design_mods,
    )
    assert peeks == {"pc9821_kbd:wrap.mid.dut.rx_cnt"} and pokes == {
        "pc9821_kbd:wrap.mid.dut.state_q"
    }, f"case h failed: {peeks} {pokes}"

    # (i) Named generate block + array index nested peek caught
    peeks, pokes = scan_bench_text(
        """
        module tb_i;
          genvar g;
          generate for (g = 0; g < 2; g = g + 1) begin : g_lane
            pc9821_pit u_pit (.clk(clk));
          end endgenerate
          wire y = g_lane[0].u_pit.ch0_cnt;
        endmodule
        """,
        design_mods,
    )
    assert peeks == {"pc9821_pit:g_lane.u_pit.ch0_cnt"} and not pokes, f"case i failed: {peeks} {pokes}"

    # Ratchet rules 1-4
    allow = {"tb_x.sv": {"peeks": ["pc9821_kbd:dut.a"], "pokes": []}}
    # Rule 1: unallowlisted bench regresses
    reg, st = check_against_allowlist({"tb_clean.sv": {"peeks": ["pc9821_kbd:dut.b"], "pokes": []}}, allow)
    assert any("tb_clean.sv" in r for r in reg), f"rule 1 failed: {reg}"
    # Rule 2a: allowlisted bench adds new path
    reg, st = check_against_allowlist(
        {"tb_x.sv": {"peeks": ["pc9821_kbd:dut.a", "pc9821_kbd:dut.b"], "pokes": []}}, allow
    )
    assert any("new RTL PEEK" in r for r in reg), f"rule 2a failed: {reg}"
    # Rule 2b: allowlisted peek promoted to poke
    reg, st = check_against_allowlist(
        {"tb_x.sv": {"peeks": [], "pokes": ["pc9821_kbd:dut.a"]}}, allow
    )
    assert any("promoted to POKE" in r for r in reg), f"rule 2b failed: {reg}"
    # Rule 3: stale entry fails
    reg, st = check_against_allowlist({}, allow)
    assert not reg and any("tb_x.sv" in s for s in st), f"rule 3 failed: {reg} {st}"

    print("BENCH BOUNDARIES SELFTEST: PASS (9 parser cases + 4 ratchet rules)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Check testbench black-box boundary ratchet.")
    ap.add_argument("--selftest", action="store_true", help="Run planted parser and ratchet self-tests")
    ap.add_argument("--prune", action="store_true", help="Remove stale entries from allowlist (never adds)")
    ap.add_argument("--check-empty", action="store_true", help="Require 0 peeks, 0 pokes, empty allowlist")
    ap.add_argument("--summary", action="store_true", help="Print per-module peek/poke summary")
    ap.add_argument("--init-allowlist", action="store_true", help="Create initial allowlist (fails if exists)")
    args = ap.parse_args()

    if args.selftest:
        rc = run_selftest()
        if rc != 0 or not (args.check_empty or args.summary or args.prune or args.init_allowlist):
            return rc

    found = scan_tree(ROOT)
    total_benches = len(list(TB_DIR.glob("tb_*.sv")))
    n_peeking = len(found)
    n_poking = sum(1 for v in found.values() if v["pokes"])
    n_peek_refs = sum(len(v["peeks"]) for v in found.values())
    n_poke_refs = sum(len(v["pokes"]) for v in found.values())

    if args.summary:
        by_mod: dict[str, dict[str, int]] = {}
        for bench, data in found.items():
            seen_mods_peek = set()
            seen_mods_poke = set()
            for p in data["peeks"]:
                m = p.split(":", 1)[0]
                seen_mods_peek.add(m)
                by_mod.setdefault(m, {"benches": 0, "poke_benches": 0, "refs": 0})["refs"] += 1
            for p in data["pokes"]:
                m = p.split(":", 1)[0]
                seen_mods_poke.add(m)
                by_mod.setdefault(m, {"benches": 0, "poke_benches": 0, "refs": 0})["refs"] += 1
            for m in seen_mods_peek | seen_mods_poke:
                by_mod[m]["benches"] += 1
            for m in seen_mods_poke:
                by_mod[m]["poke_benches"] += 1
        print(
            f"BENCH BOUNDARIES SUMMARY: {total_benches - n_peeking}/{total_benches} clean | "
            f"{n_peeking} peeking ({n_poking} poking) | {n_peek_refs} peek refs, {n_poke_refs} poke refs"
        )
        for mod, st in sorted(by_mod.items(), key=lambda kv: (-kv[1]["benches"], -kv[1]["refs"], kv[0])):
            print(f"  {mod:32s} benches={st['benches']:3d}  poking={st['poke_benches']:2d}  refs={st['refs']:4d}")
        return 0

    if args.init_allowlist:
        if ALLOWLIST_PATH.exists():
            print(f"ERROR: {ALLOWLIST_PATH} already exists; refusing to overwrite (shrink-only ratchet)", file=sys.stderr)
            return 1
        ALLOWLIST_PATH.write_text(json.dumps(found, indent=2, sort_keys=True) + "\n")
        print(
            f"Initialized {ALLOWLIST_PATH.relative_to(ROOT)}: "
            f"{n_peeking}/{total_benches} benches ({n_poking} poking, {n_peek_refs} peeks, {n_poke_refs} pokes)"
        )
        return 0

    if args.check_empty:
        allow_empty = not ALLOWLIST_PATH.exists() or len(json.loads(ALLOWLIST_PATH.read_text())) == 0
        if not found and allow_empty:
            print(f"BENCH BOUNDARIES: PASS ({total_benches}/{total_benches} pure black-box, 0 peeks, 0 pokes)")
            return 0
        for bench, data in sorted(found.items()):
            for p in data["pokes"]:
                print(f"  POKE {bench}: {p}", file=sys.stderr)
            for p in data["peeks"]:
                print(f"  PEEK {bench}: {p}", file=sys.stderr)
        print(
            f"BENCH BOUNDARIES: FAIL (--check-empty requires 0 peeks/pokes; "
            f"found {n_peeking} benches, {n_peek_refs} peeks, {n_poke_refs} pokes)",
            file=sys.stderr,
        )
        return 1

    if not ALLOWLIST_PATH.exists():
        print(f"ERROR: missing {ALLOWLIST_PATH.relative_to(ROOT)}", file=sys.stderr)
        return 1
    allowlist = json.loads(ALLOWLIST_PATH.read_text())

    regressions, stale = check_against_allowlist(found, allowlist)
    if args.prune:
        if regressions:
            for r in regressions:
                print(f"REGRESSION: {r}", file=sys.stderr)
            print("BENCH BOUNDARIES PRUNE: FAIL - fix regressions before pruning", file=sys.stderr)
            return 1
        pruned = prune_allowlist(found, allowlist)
        ALLOWLIST_PATH.write_text(json.dumps(pruned, indent=2, sort_keys=True) + "\n")
        print(
            f"BENCH BOUNDARIES PRUNE: OK - allowlist shrunk to {len(pruned)} benches "
            f"({sum(len(v['peeks']) for v in pruned.values())} peeks, "
            f"{sum(len(v['pokes']) for v in pruned.values())} pokes)"
        )
        return 0

    if regressions or stale:
        for r in regressions:
            print(f"REGRESSION: {r}", file=sys.stderr)
        for s in stale:
            print(f"STALE: {s}", file=sys.stderr)
        if stale and not regressions:
            print(
                "Run `python3 tools/check/check_bench_boundaries.py --prune` to shrink the allowlist.",
                file=sys.stderr,
            )
        print(
            f"BENCH BOUNDARIES: FAIL ({len(regressions)} regression(s), {len(stale)} stale allowlist entry(s))",
            file=sys.stderr,
        )
        return 1

    print(
        f"BENCH BOUNDARIES: PASS ({total_benches - n_peeking}/{total_benches} clean black-box; "
        f"ratchet allowlist: {n_peeking} benches, {n_poking} poking, {n_peek_refs} peeks, {n_poke_refs} pokes)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
