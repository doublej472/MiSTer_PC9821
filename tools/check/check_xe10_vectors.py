#!/usr/bin/env python3
"""Check that tests/pc9821/xe10_lnx_core_vectors.svh matches PC9821_docs captures.

Resolves the companion PC9821_docs checkout via $PC9821_DOCS (default ../PC9821_docs). When
absent, prints a loud SKIP and exits 2 (never 0). When present, runs
`$PC9821_DOCS/tools/xe10/xe10core.py --selftest --check` against this core checkout.

Usage:
    python3 tools/check/check_xe10_vectors.py [--docs DIR] [--selftest]

Exit 0 = vectors are up to date, 1 = stale or check error, 2 = companion docs repo absent (SKIP).
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path


def core_root() -> Path:
    return Path(__file__).resolve().parents[2]


def resolve_docs(core: Path, override: str | None) -> Path:
    if override:
        return Path(override).resolve()
    env = os.environ.get("PC9821_DOCS", "").strip()
    if env:
        return Path(env).resolve()
    return (core.parent / "PC9821_docs").resolve()


def run_check(core: Path, docs: Path, svh: Path | None = None) -> int:
    tool = docs / "tools" / "xe10" / "xe10core.py"
    if not tool.is_file():
        print(
            f"XE10 VECTORS: SKIP - {tool} not found "
            "(set PC9821_DOCS to the PC9821_docs checkout)"
        )
        return 2

    cmd = [sys.executable, str(tool), "--selftest", "--check"]
    if svh is not None:
        cmd += ["--svh", str(svh)]
    env = dict(os.environ)
    env["PC9821_CORE"] = str(core)
    env["PC9821_DOCS"] = str(docs)
    proc = subprocess.run(cmd, env=env, capture_output=True, text=True)
    if proc.returncode == 0:
        print("XE10 VECTORS: PASS (xe10_lnx_core_vectors.svh matches PC9821_docs captures)")
        return 0
    detail = (proc.stderr or proc.stdout).strip()
    print(f"XE10 VECTORS: FAIL ({detail or f'exit {proc.returncode}'})")
    return 1


def selftest(core: Path) -> int:
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        missing = Path(tmp) / "no-such-docs"
        rc = run_check(core, missing)
        if rc != 2:
            failures.append(f"missing docs returned {rc}, expected 2 (SKIP)")
        fake_docs = Path(tmp) / "fake_docs"
        tool = fake_docs / "tools" / "xe10" / "xe10core.py"
        tool.parent.mkdir(parents=True)
        tool.write_text("import sys\nsys.exit('stale vector file')\n", encoding="utf-8")
        rc = run_check(core, fake_docs)
        if rc != 1:
            failures.append(f"stale tool returned {rc}, expected 1 (FAIL)")
        tool.write_text("import sys\nsys.exit(0)\n", encoding="utf-8")
        rc = run_check(core, fake_docs)
        if rc != 0:
            failures.append(f"fresh tool returned {rc}, expected 0 (PASS)")
    if failures:
        for msg in failures:
            print("FAIL:", msg)
        return 1
    print("check_xe10_vectors selftest: PASS")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument("--docs", help="path to PC9821_docs checkout (default $PC9821_DOCS or ../PC9821_docs)")
    ap.add_argument("--core", help="path to PC9821_z486_MiSTer checkout (default inferred from script path)")
    ap.add_argument("--svh", help="override target xe10_lnx_core_vectors.svh path")
    ap.add_argument("--selftest", action="store_true", help="verify SKIP/FAIL/PASS exit codes")
    args = ap.parse_args()

    core = Path(args.core).resolve() if args.core else core_root()
    if args.selftest:
        return selftest(core)
    docs = resolve_docs(core, args.docs)
    svh = Path(args.svh).resolve() if args.svh else None
    return run_check(core, docs, svh=svh)


if __name__ == "__main__":
    sys.exit(main())
