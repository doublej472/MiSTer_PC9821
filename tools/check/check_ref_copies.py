#!/usr/bin/env python3
"""Hold the frozen equivalence references in tests/pc9821/ to the revision each was copied from.

A FROZEN copy must carry exactly the code of its source file at its revision: comments, whitespace
and string-literal text may differ, the module name is renamed, nothing else. A LOCKSTEP copy is
mirrored by hand and is only listed so every *_ref.sv is accounted for. A missing revision is a
loud SKIP (exit 2), never a pass.

Usage:
  tools/check/check_ref_copies.py              compare every frozen copy with its revision
  tools/check/check_ref_copies.py --selftest   a planted code edit must fail, a comment/message edit pass

Exit 0 = every frozen copy matches, 1 = a copy differs (or a reference is unlisted),
2 = a revision is missing (SKIP).
"""
from __future__ import annotations

import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
TB = "tests/pc9821"

FROZEN = {
    "pc9821_gvram_arb_ref.sv": ("3b134fe4", "src/pc9821/core/pc9821_gvram_arb.sv",
                                {"pc9821_gvram_arb": "pc9821_gvram_arb_ref"}),
    "pc9821_pegc_storebuf_ref.sv": ("7c421753^", "src/pc9821/core/pc9821_pegc_storebuf.sv",
                                    {"pc9821_pegc_storebuf": "pc9821_pegc_storebuf_ref"}),
    "pc9821_gfx_palette_ref.sv": ("8c2bb1f2", "src/pc9821/video/pc9821_gfx_palette.sv",
                                  {"pc9821_gfx_palette": "pc9821_gfx_palette_ref"}),
    "pc9821_egc_par.sv": ("81c98be5^", "src/pc9821/core/pc9821_egc.sv",
                          {"pc9821_egc": "pc9821_egc_par"},
                          [r"\bpackage\s+pc9821_egc_pkg\b.*?\bendpackage\b"]),
    "jt12_div_ref.v": ("c3f565ea3", "src/opna/jt12/hdl/jt12_div.v",
                       {"jt12_div": "tb_ref_jt12_div_upstream"}),
    "jt12_rst_ref.v": ("c3f565ea3", "src/opna/jt12/hdl/jt12_rst.v",
                       {"jt12_rst": "tb_ref_jt12_rst_upstream"}),
}

LOCKSTEP = {
    "pc9821_pic_ref.sv": "tb_pc9821_pic_equiv",
    "pc9821_crtc_ref.sv": "tb_pc9821_crtc_geom_equiv",
    "pc9821_gdc2_ref.sv": "tb_pc9821_gdc2_equiv",
    "pc9821_fdd_media_ref.sv": "tb_pc9821_fdd_media_equiv",
    "pc9821_atapi_ref.sv": "tb_pc9821_atapi_equiv",
    "pc9821_pcm86_ref.sv": "tb_pc9821_pcm86_equiv",
    "pc9821_pegc_ref.sv": "tb_pc9821_pegc_equiv",
    "pc9821_hdd_image_ref.sv": "tb_pc9821_hdd_image_equiv",
    "pc9821_block_share_ref.sv": "tb_pc9821_block_cap_equiv",
}

MODELS = {"pc9821_egc_ref.sv", "pc9821_grcg_ref.sv"}


def code(text: str, renames: dict[str, str] | None = None) -> list[str]:
    """The text's code as tokens: comments dropped, string literals emptied, layout ignored,
    and each `module <old>` declaration renamed."""
    tok = re.compile(r'"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', re.S)
    text = tok.sub(lambda m: '""' if m.group(0).startswith('"') else
                   "\n" * m.group(0).count("\n"), text)
    for old, new in (renames or {}).items():
        text = re.sub(r"\bmodule(\s+)%s\b" % re.escape(old), r"module\g<1>%s" % new, text)
    return re.findall(r'""|[\w$\'`]+|\S', text)


def git_show(rev: str, path: str) -> str | None:
    r = subprocess.run(["git", "show", f"{rev}:{path}"], cwd=ROOT, capture_output=True, text=True)
    return None if r.returncode else r.stdout


def differences(ref_text: str, src_text: str, renames: dict[str, str]) -> list[str]:
    """The first few differing token runs, with context (empty = the copy is the source)."""
    import difflib
    a, b = code(src_text, renames), code(ref_text)
    out = []
    for op, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
        if op != "equal":
            ctx = " ".join(a[max(0, i1 - 6):i1])
            out.append(f"after `{ctx}`: source `{' '.join(a[i1:i2])}` / copy `{' '.join(b[j1:j2])}`")
    return out[:6]


def check() -> int:
    bad, skip = [], []
    on_disk = ({p.name for p in (ROOT / TB).glob("pc9821_*_ref.sv")}
               | {p.name for p in (ROOT / TB).glob("jt12_*_ref.v")}
               | {"pc9821_egc_par.sv"})
    for name in sorted(on_disk - set(FROZEN) - set(LOCKSTEP) - MODELS):
        bad.append(f"{name}: not listed as FROZEN, LOCKSTEP or a model in this tool")
    for name in sorted((set(FROZEN) | set(LOCKSTEP) | MODELS) - on_disk):
        bad.append(f"{name}: listed here, but there is no {TB}/{name}")
    for name, (rev, path, renames, *omit) in sorted(FROZEN.items()):
        if name not in on_disk:
            continue
        src = git_show(rev, path)
        if src is None:
            skip.append(f"{name}: revision {rev}:{path} is not in this clone")
            continue
        for rx in (omit[0] if omit else []):
            src, n = re.subn(rx, "", src, count=1, flags=re.S)
            if n != 1:
                bad.append(f"{name}: the omitted part {rx!r} is not in {rev}:{path}")
        diff = differences((ROOT / TB / name).read_text(), src, renames)
        if diff:
            bad.append(f"{name}: its code is not {rev}:{path}'s:\n      " + "\n      ".join(diff))
        else:
            print(f"  {name}: the code of {rev}:{path}")
    for name, bench in sorted(LOCKSTEP.items()):
        if not (ROOT / TB / f"{bench}.sv").is_file():
            bad.append(f"{name}: its lockstep bench {bench} does not exist")
        print(f"  {name}: lockstep (mirrored edits allowed; {bench} keeps the pair equal)")
    for b in bad:
        print("FAIL:", b)
    if bad:
        print(f"REF COPIES: FAIL ({len(bad)} problem(s))")
        return 1
    if skip:
        for s in skip:
            print("SKIP:", s)
        print("REF COPIES: SKIP (the history the frozen copies are compared with is absent: NOT a pass)")
        return 2
    print(f"REF COPIES: PASS ({len(FROZEN)} frozen copies match their revisions, "
          f"{len(LOCKSTEP)} lockstep, {len(MODELS)} models)")
    return 0


def selftest() -> int:
    src = ('module m #(parameter W = 4) (input wire [W-1:0] a, output wire y);\n'
           '  // the reduction\n  assign y = &a;\n'
           '  initial if (W < 1) $error("m: W must be positive");\nendmodule\n')
    ren = {"m": "m_ref"}
    copy = src.replace("module m ", "module m_ref ")
    cases = [
        ("the copy itself", copy, False),
        ("a comment edited", copy.replace("// the reduction", "// AND of every bit"), False),
        ("a message reworded", copy.replace("m: W must", "m_ref: W must"), False),
        ("re-wrapped whitespace", copy.replace("assign y = &a;", "assign y =\n    &a;"), False),
        ("a code edit", copy.replace("&a", "|a"), True),
        ("a dropped statement", copy.replace("  assign y = &a;\n", ""), True),
        ("code hidden in a comment", copy.replace("  assign y = &a;", "  // assign y = &a;"), True),
    ]
    fails = []
    for label, text, want_diff in cases:
        if bool(differences(text, src, ren)) != want_diff:
            fails.append(f"{label}: {'not caught' if want_diff else 'refused'}")
    if fails:
        print("REF COPIES SELFTEST: FAIL")
        for f in fails:
            print("  -", f)
        return 1
    print(f"REF COPIES SELFTEST: PASS ({len(cases)} plants)")
    return check()


if __name__ == "__main__":
    sys.exit(selftest() if "--selftest" in sys.argv else check())
