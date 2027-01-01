#!/usr/bin/env python3
"""check_rtl_boilerplate.py -- enforce uniform timescale, default_nettype, and synthesis fence hygiene.

Checks every non-vendored RTL file (`z486_mister.sv` and `src/**/*.{sv,v,svh}`, excluding vendored
`src/z486/`, upstream `src/opna/` other than `src/opna/pc9821_opna.sv`, and `*_ref.sv`):

1. Declares `` `timescale 1ns / 1ps `` (exact unit/precision).
2. Declares `` `default_nettype none `` before the first `module` or `package`.
3. Restores `` `default_nettype wire `` after the last `endmodule` or `endpackage`.
4. Never writes bare `translate_off` or `translate_on` in prose comments outside exact
   `// synthesis translate_off` / `// synthesis translate_on` directives.

Usage:
  python3 tools/check/check_rtl_boilerplate.py
  python3 tools/check/check_rtl_boilerplate.py --selftest
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

TS_RE = re.compile(r"^\s*`timescale\s+(.+?)\s*$", re.M)
DN_RE = re.compile(r"^\s*`default_nettype\s+(\w+)\s*$", re.M)
FIRST_DECL_RE = re.compile(r"^\s*(?:module|package)\s+[A-Za-z_]\w*", re.M)
LAST_END_RE = re.compile(r"^\s*(?:endmodule|endpackage)\b", re.M)
BARE_TRANSLATE_RE = re.compile(r"//[^\n]*\btranslate_(?:off|on)\b")
VALID_SYNTH_FENCE_RE = re.compile(r"^\s*//\s*synthesis\s+translate_(?:off|on)\s*$")


def iter_rtl_files(root: Path = ROOT) -> list[Path]:
    files: list[Path] = []
    top = root / "z486_mister.sv"
    if top.is_file():
        files.append(top)
    src = root / "src"
    if src.is_dir():
        for p in sorted(src.rglob("*")):
            if not p.is_file() or p.suffix not in (".sv", ".v", ".svh"):
                continue
            rel = p.relative_to(root).as_posix()
            if rel.startswith("src/z486/"):
                continue
            if rel.startswith("src/opna/") and rel != "src/opna/pc9821_opna.sv":
                continue
            if rel.endswith("_ref.sv"):
                continue
            files.append(p)
    return files


def check_text(path_label: str, text: str) -> list[str]:
    findings: list[str] = []

    ts_matches = TS_RE.findall(text)
    if not ts_matches:
        findings.append(f"{path_label}: missing `timescale 1ns / 1ps")
    else:
        for t in ts_matches:
            if t != "1ns / 1ps":
                findings.append(f"{path_label}: `timescale is `{t}`, want `1ns / 1ps`")

    dn_matches = list(DN_RE.finditer(text))
    dn_vals = [m.group(1) for m in dn_matches]
    if not dn_vals:
        findings.append(f"{path_label}: missing `default_nettype none / wire pair")
    else:
        if dn_vals[0] != "none":
            findings.append(f"{path_label}: first `default_nettype is `{dn_vals[0]}`, want `none`")
        if dn_vals[-1] != "wire":
            findings.append(f"{path_label}: last `default_nettype is `{dn_vals[-1]}`, want `wire`")
        first_decl = FIRST_DECL_RE.search(text)
        if first_decl and dn_vals[0] == "none" and dn_matches[0].start() > first_decl.start():
            findings.append(f"{path_label}: `default_nettype none appears after first module/package")
        end_matches = list(LAST_END_RE.finditer(text))
        if end_matches and dn_vals[-1] == "wire" and dn_matches[-1].start() < end_matches[-1].start():
            findings.append(f"{path_label}: trailing `default_nettype wire appears before last endmodule/endpackage")

    for lineno, line in enumerate(text.splitlines(), 1):
        if BARE_TRANSLATE_RE.search(line) and not VALID_SYNTH_FENCE_RE.match(line):
            findings.append(
                f"{path_label}:{lineno}: bare translate_off/translate_on in comment "
                "(use `// synthesis translate_off` / `// synthesis translate_on` for fences and "
                "`sim-only` in prose)"
            )

    return findings


def run_selftest() -> int:
    good = (
        "`timescale 1ns / 1ps\n"
        "`default_nettype none\n"
        "module ok (input wire clk);\n"
        "  // synthesis translate_off\n"
        "  initial $display(\"ok\");\n"
        "  // synthesis translate_on\n"
        "endmodule\n"
        "`default_nettype wire\n"
    )
    cases = [
        ("clean file", good, 0),
        ("missing timescale", good.replace("`timescale 1ns / 1ps\n", ""), 1),
        ("wrong timescale", good.replace("1ns / 1ps", "1ns / 1ns"), 1),
        ("missing default_nettype none", good.replace("`default_nettype none\n", ""), 1),
        ("missing trailing default_nettype wire", good.replace("`default_nettype wire\n", ""), 1),
        ("none after module", "`timescale 1ns / 1ps\nmodule m; endmodule\n`default_nettype none\n`default_nettype wire\n", 1),
        ("wire before endmodule", "`timescale 1ns / 1ps\n`default_nettype none\nmodule m;\n`default_nettype wire\nendmodule\n", 1),
        ("bare translate_off prose", good.replace("module ok", "// enforced by translate_off $fatal\nmodule ok"), 1),
    ]
    bad = 0
    for name, src, want_n in cases:
        got = check_text(f"<test:{name}>", src)
        ok = (len(got) == want_n) if want_n == 0 else (len(got) >= want_n)
        if not ok:
            print(f"SELFTEST FAIL [{name}]: want {want_n} findings, got {got}", file=sys.stderr)
            bad += 1
    if bad:
        return 1
    print(f"RTL BOILERPLATE SELFTEST: PASS ({len(cases)} cases)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--selftest", action="store_true", help="run planted unit tests")
    args = ap.parse_args()
    if args.selftest:
        return run_selftest()

    files = iter_rtl_files(ROOT)
    findings: list[str] = []
    for f in files:
        rel = f.relative_to(ROOT).as_posix()
        findings.extend(check_text(rel, f.read_text(errors="replace")))

    if findings:
        for item in findings:
            print(item, file=sys.stderr)
        print(f"RTL BOILERPLATE: FAIL ({len(findings)} finding(s) in {len(files)} files)", file=sys.stderr)
        return 1
    print(f"RTL BOILERPLATE: PASS ({len(files)} non-vendored RTL files)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
