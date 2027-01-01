#!/usr/bin/env python3
"""Hold src/opna/ and its pinned upstream together (the vendor-diff gate).

docs/dev/opna-vendoring.md pins PC88_MiSTer `rtl/sound/` at one commit and says every file of
jt12/, jt49/ and jtopna.v is a byte-identical copy of it except the files with documented, marked
local changes (LOCAL_FILES below; the doc states their count).  This check proves that against a real checkout:

  * the files that differ from upstream are EXACTLY the recorded list (LOCAL_FILES below);
  * every one of them carries a `LOCAL CHANGE`/`LOCAL FIX`/`LOCAL PATCH` marker (a delta that is
    not marked in-file is a defect), and is named in docs/dev/opna-vendoring.md;
  * no vendored file is absent from upstream (an unrecorded addition inside the vendored trees);
  * the checkout's HEAD is the commit docs/dev/opna-vendoring.md pins.

The baseline is a PC88_MiSTer checkout at the pinned commit, from --upstream or $OPNA_UPSTREAM.
Without one the script prints a loud SKIP and exits 2 - never a pass.  --selftest plants a delta
in an unlisted file, an unmarked delta in a listed file, a stale list entry and a foreign file in
temp copies and requires each to be named; it needs no checkout (the tree is its own baseline).

Exit 0 = agrees, 1 = a difference, 2 = the check could not run (SKIP).
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

PINNED_COMMIT = "09e56f54b6d36b23a154fd3390d3f36160fce661"
LOCAL_FILES = frozenset({
    "jtopna.v",
    "jt12/hdl/jt08.v",  # LOCAL CHANGE: prescaler (mask_div 0), 20-bit junction, SSG law, flag-reset seam; LOCAL PATCH: cen_nx, rst_nx
    "jt12/hdl/jt12_top.v",  # LOCAL CHANGE: 20-bit junction, flag-reset seam (0x29 IRQ enables at the write too), ADPCM-B RAM ready, 0x27 enable and the IRQ line (XAUTO2 OPNIRQ); LOCAL PATCH: cen_nx, rst_nx
    "jt12/hdl/jt08_acc.v",  # LOCAL CHANGE: 20-bit junction, ADPCM terms one cen after their slot (prescaler)
    "jt12/hdl/adpcm/jt08_adpcm_drvA.v",
    "jt12/hdl/adpcm/jt08_adpcm_acc.v",
    "jt12/hdl/jt12_timers.v",
    "jt12/hdl/jt12_mmr.v",  # LOCAL FIX: SSG strobe, ADPCM-B limit reset, CH3 F-number latch; LOCAL CHANGE: flag-reset seam, SCH, prescaler stop; LOCAL PATCH: cen_nx
    "jt12/hdl/jt12_div.v",  # LOCAL PATCH: rising-edge enables; LOCAL CHANGE: prescaler stop (select 1)
    "jt12/hdl/jt12_rst.v",
    "jt12/hdl/adpcm/jt08_adpcm_drvB.v",  # LOCAL FIX: BRDY after a flag reset (XE10T /OPNA2, XAUTO2 OPNK), fetch after the address moves, start latched at every 0x100 write; LOCAL CHANGE: RAM ready, CPU-fed ADPCM-B (ADPCMB2)
    "jt12/hdl/jt12_lfo.v",  # LOCAL FIX: LFO rate (XAUTO2 AUDENV)
    "jt12/hdl/jt12_eg.v",  # LOCAL CHANGE: inverted reset shift chains (area, altshift_taps)
    "jt12/hdl/jt12_eg_final.v",  # LOCAL FIX: LFO AM polarity (XAUTO2 AUDENV OAMK)
    "jt12/hdl/adpcm/jt08_adpcm_gain.v",  # LOCAL FIX: rhythm mute at 63
    "jt12/hdl/adpcm/jt10_adpcmb.v",  # LOCAL FIX: ADPCM-B delta kept whole
    "jt49/hdl/jt49_exp.v",  # LOCAL CHANGE: YM2608 SSG law (table 5)
})
VENDORED = ("jt12", "jt49", "jtopna.v")
MARKER_RE = re.compile(r"LOCAL[- ](CHANGE|FIX|PATCH)", re.I)
SOUND = Path("rtl") / "sound"


def repo_root() -> Path:
    return Path(__file__).resolve().parents[2]


def walk(base: Path) -> dict[str, Path]:
    out: dict[str, Path] = {}
    for top in VENDORED:
        p = base / top
        if p.is_file():
            out[top] = p
        elif p.is_dir():
            for q in sorted(p.rglob("*")):
                if q.is_file() and "__pycache__" not in q.parts:
                    out[str(q.relative_to(base))] = q
    return out


def pinned_commit(doc: Path | None) -> str | None:
    if doc is None or not doc.is_file():
        return PINNED_COMMIT
    m = re.search(r"commit\s+`([0-9a-f]{40})`", doc.read_text(encoding="utf-8"))
    return m.group(1) if m else None


def compare(up_base: Path, tree: Path, doc: Path | None, local: frozenset[str]) -> list[str]:
    up, ven = walk(up_base), walk(tree)
    scope = doc.read_text(encoding="utf-8") if (doc is not None and doc.is_file()) else None
    problems: list[str] = []
    differing = {f for f in ven.keys() & up.keys() if ven[f].read_bytes() != up[f].read_bytes()}
    for f in sorted(differing - local):
        problems.append(f"UNRECORDED delta: {f} differs from upstream and is not on the recorded list")
    for f in sorted(local - differing):
        problems.append(f"STALE list entry: {f} is recorded as modified but equals upstream (or is absent)")
    for f in sorted(ven.keys() - up.keys()):
        problems.append(f"FOREIGN file: {f} is inside a vendored tree but not in upstream")
    for f in sorted(local & differing):
        text = ven[f].read_text(encoding="utf-8", errors="replace")
        if not MARKER_RE.search(text):
            problems.append(f"UNMARKED delta: {f} differs from upstream but carries no LOCAL CHANGE/FIX/PATCH marker or cross-reference")
        if scope is not None and f not in scope and Path(f).name not in scope:
            problems.append(f"UNDOCUMENTED: {f} is not named in {doc.name}")
    if scope is not None:
        n = len(local)
        words = {10: "ten", 11: "eleven", 12: "twelve", 13: "thirteen", 14: "fourteen", 15: "fifteen", 16: "sixteen",
                 17: "seventeen", 18: "eighteen", 19: "nineteen", 20: "twenty"}
        if f"**{words.get(n, n)}** files" not in scope:
            problems.append(f"{doc.name} does not state the recorded count ({words.get(n, n)}) of modified files")
    return problems


def selftest(tree: Path, doc: Path | None) -> int:
    fails = 0
    if doc is None:
        print("  selftest note: opna-vendoring.md absent - checking embedded LOCAL_FILES manifest + synthetic doc")
    with tempfile.TemporaryDirectory(prefix="opna-selftest-") as tmp:
        tmp = Path(tmp)
        base = tmp / "up"
        shutil.copytree(tree, base)
        local = frozenset(LOCAL_FILES)
        for f in local:
            p = base / f
            p.write_bytes(p.read_bytes() + b"\n// upstream\n")
        probs = compare(base, tree, doc, local)
        if probs:
            print("  selftest control: clean tree reported problems:", *probs, sep="\n    "); fails += 1
        else:
            print("  selftest control: recorded list over a clean copy -> passes")

        def case(name: str, up_edit, tree_rel: str | None, tree_edit, expect: str, lst=local, case_doc=doc):
            nonlocal fails
            u, t = tmp / f"u-{name}", tmp / f"t-{name}"
            shutil.copytree(base, u); shutil.copytree(tree, t)
            up_edit(u); tree_edit(t)
            got = compare(u, t, case_doc, lst)
            if any(expect in g for g in got):
                print(f"  selftest {name}: caught ({expect})")
            else:
                print(f"  selftest {name}: FAILED to catch ({expect}); got {got}"); fails += 1

        unlisted = "jt12/hdl/jt12_pm.v"
        if not (tree / unlisted).exists():
            unlisted = next(f for f in walk(tree) if f not in local and f.endswith(".v"))
        nop = lambda d: None
        case("A-unrecorded-delta", nop, unlisted,
             lambda d: (d / unlisted).write_bytes((d / unlisted).read_bytes() + b"\n// x\n"), "UNRECORDED delta")
        case("B-unmarked-delta", nop, None,
             lambda d: (d / "jt49/hdl/jt49_exp.v").write_text(
                 MARKER_RE.sub("NOTE", (d / "jt49/hdl/jt49_exp.v").read_text(encoding="utf-8")) + "\n// y\n",
                 encoding="utf-8"), "UNMARKED delta")
        case("C-stale-entry", lambda d: (d / "jt49/hdl/jt49_exp.v").write_bytes(
                 (tree / "jt49/hdl/jt49_exp.v").read_bytes()), None, nop, "STALE list entry")
        case("D-foreign-file", nop, None,
             lambda d: (d / "jt12/hdl/foreign_extra.v").write_text("module x; endmodule\n"), "FOREIGN file")
        syn_doc = tmp / "opna-vendoring.md"
        syn_doc.write_text(f"commit `{PINNED_COMMIT}`\n**sixteen** files\n" + "\n".join(sorted(local)) + "\n",
                           encoding="utf-8")
        case("E-doc-count-mismatch", nop, None, nop, "does not state the recorded count", case_doc=syn_doc)
    return 1 if fails else 0


def main() -> int:
    root = repo_root()
    docs_root = Path(os.environ.get("PC9821_DOCS", str(root.parent / "PC9821_docs")))
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--tree", default=str(root / "src" / "opna"))
    ap.add_argument("--doc", default=None,
                    help="optional docs/dev/opna-vendoring.md for cross-check (default: $PC9821_DOCS/docs/dev/opna-vendoring.md if present)")
    ap.add_argument("--upstream", default=os.environ.get("OPNA_UPSTREAM"),
                    help="PC88_MiSTer checkout at the pinned commit (or $OPNA_UPSTREAM)")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    tree = Path(a.tree)
    if a.doc is not None:
        doc_cand = Path(a.doc)
        if not doc_cand.is_file():
            print(f"OPNA VENDOR DIFF: SKIP - doc not found at {doc_cand}")
            return 2
        doc: Path | None = doc_cand
    else:
        default_doc = docs_root / "docs/dev/opna-vendoring.md"
        doc = default_doc if default_doc.is_file() else None
    if a.selftest:
        rc = selftest(tree, doc)
        print("OPNA VENDOR DIFF SELFTEST:", "PASS" if rc == 0 else "FAIL")
        return rc
    if not a.upstream or not Path(a.upstream).is_dir():
        print("OPNA VENDOR DIFF: SKIP - no PC88_MiSTer checkout (--upstream DIR or $OPNA_UPSTREAM at the"
              f" pinned commit {PINNED_COMMIT[:12]}); nothing was checked")
        return 2
    up = Path(a.upstream)
    pin = pinned_commit(doc)
    if not pin:
        print(f"OPNA VENDOR DIFF: FAIL - no pinned commit found in {doc}")
        return 1
    head = subprocess.run(["git", "-C", str(up), "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    if head != pin:
        print(f"OPNA VENDOR DIFF: FAIL - checkout HEAD {head or '?'} is not the pinned {pin}")
        return 1
    problems = compare(up / SOUND, tree, doc, LOCAL_FILES)
    for p in problems:
        print("  FAIL", p)
    print(f"OPNA VENDOR DIFF: {'FAIL - %d problem(s)' % len(problems) if problems else 'PASS - exactly the %d recorded files differ, all marked' % len(LOCAL_FILES)}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
