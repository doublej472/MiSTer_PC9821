#!/usr/bin/env python3
"""Generate the keyboard table of docs/user/input.md from pc9821_kbd.sv's translate(), so the two cannot drift.

Sources: PC_KEYS (the set-2 code Main_MiSTer input.cpp ev2ps2[] sends per PC key) and PC98_KEYS (NP2kai
keystat.tbl key numbers; symbols per the BIOS key table, unshifted / shifted). --check also holds that
every code translate() and translate_shift() map is a PC key this table knows.

Usage:
  tools/gen/gen_keymap_table.py           rewrite docs/user/input.md's block
  tools/gen/gen_keymap_table.py --check   exit 1 when the block or PC_KEYS disagree
  tools/gen/gen_keymap_table.py --print   print the block
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
KBD = ROOT / "src/pc9821/input/pc9821_kbd.sv"
DOC = ROOT / "docs/user/input.md"
BEGIN, END = "<!-- keymap:begin -->", "<!-- keymap:end -->"

# PC-98 key number -> the name shown (NP2kai keystat.tbl names; the symbol keys show what the BIOS
# key table gives unshifted and shifted, NP2kai bios/keytable.res = the Xe10 table at BANK7 0x632B).
PC98_KEYS = {
    0x00: "ESC", 0x0B: "`-` `=`", 0x0C: "`^` `` ` ``", 0x0D: "`¥` `|` (`¥` is the `\\` of DOS paths)",
    0x0E: "BS", 0x0F: "TAB", 0x1A: "`@` `~`", 0x1B: "`[` `{`", 0x1C: "RETURN", 0x26: "`;` `+`",
    0x27: "`:` `*`", 0x28: "`]` `}`", 0x30: "`,` `<`", 0x31: "`.` `>`", 0x32: "`/` `?`",
    0x33: "RO: Shift gives `_`", 0x34: "SPACE", 0x35: "XFER", 0x36: "ROLL UP", 0x37: "ROLL DOWN",
    0x38: "INS", 0x39: "DEL", 0x3A: "up", 0x3B: "left", 0x3C: "right", 0x3D: "down",
    0x3E: "HOME/CLR", 0x3F: "HELP", 0x40: "keypad `-`", 0x41: "keypad `/`", 0x45: "keypad `*`",
    0x49: "keypad `+`", 0x4D: "keypad `=`", 0x4F: "keypad `,`", 0x50: "keypad `.`",
    0x51: "NFER", 0x52: "VF1", 0x53: "VF2", 0x54: "VF3", 0x55: "VF4", 0x56: "VF5",
    0x60: "STOP", 0x61: "COPY", 0x70: "SHIFT", 0x71: "CAPS", 0x72: "KANA", 0x73: "GRPH",
    0x74: "CTRL", 0x77: "left Windows", 0x78: "right Windows", 0x79: "APP",
}
for _i, _c in enumerate("1234567890"):
    PC98_KEYS[0x01 + _i] = _c
for _row, _base in (("QWERTYUIOP", 0x10), ("ASDFGHJKL", 0x1D), ("ZXCVBNM", 0x29)):
    for _i, _c in enumerate(_row):
        PC98_KEYS[_base + _i] = _c
for _i in range(10):
    PC98_KEYS[0x62 + _i] = "f･%d" % (_i + 1)
for _code, _n in ((0x42, 7), (0x43, 8), (0x44, 9), (0x46, 4), (0x47, 5), (0x48, 6), (0x4A, 1),
                  (0x4B, 2), (0x4C, 3), (0x4E, 0)):
    PC98_KEYS[_code] = "keypad %d" % _n

# Set-2 codes as Main_MiSTer input.cpp ev2ps2[] sends them (hps_io normalizes Pause to E0 0x77, PrintScreen to E0 0x7C).
PC_KEYS: list[tuple[tuple[bool, int], str, str | None]] = [
    ((False, 0x76), "Esc", "ESC"),
    ((False, 0x0E), "`` ` ``", None),
    ((False, 0x4E), "`-`", "`-` `=`"),
    ((False, 0x55), "`=`", None),
    ((False, 0x6A), "JIS `¥`", None),
    ((False, 0x66), "Backspace", "BS"),
    ((False, 0x0D), "Tab", "TAB"),
    ((False, 0x54), "`[`", "`[` `{`"),
    ((False, 0x5B), "`]`", "`]` `}`"),
    ((False, 0x5D), "`\\`", None),
    ((False, 0x5A), "Enter", "RETURN"),
    ((False, 0x58), "Caps Lock", "CAPS"),
    ((False, 0x4C), "`;`", "`;` `+`"),
    ((False, 0x52), "`'`", None),
    ((False, 0x12), "left Shift", "SHIFT"),
    ((False, 0x59), "right Shift", "SHIFT"),
    ((False, 0x41), "`,`", "`,` `<`"),
    ((False, 0x49), "`.`", "`.` `>`"),
    ((False, 0x4A), "`/`", "`/` `?`"),
    ((False, 0x61), "ISO key left of Z", None),
    ((False, 0x51), "JIS `ろ`", None),
    ((False, 0x14), "left Ctrl", "CTRL"),
    ((True, 0x1F), "left Windows", "left Windows"),
    ((False, 0x11), "left Alt", None),
    ((False, 0x67), "JIS 無変換", None),
    ((False, 0x29), "Space", "SPACE"),
    ((False, 0x64), "JIS 変換", None),
    ((False, 0x13), "JIS カタカナ/ひらがな", None),
    ((True, 0x11), "right Alt", None),
    ((True, 0x27), "right Windows", "right Windows"),
    ((True, 0x2F), "Menu", None),
    ((True, 0x14), "right Ctrl", None),
    ((False, 0x78), "F11", None),
    ((False, 0x07), "F12 (opens the MiSTer menu)", None),
    ((True, 0x7C), "Print Screen", None),
    ((False, 0x7E), "Scroll Lock", None),
    ((True, 0x77), "Pause", None),
    ((True, 0x70), "Insert", "INS"),
    ((True, 0x71), "Delete", "DEL"),
    ((True, 0x6C), "Home", None),
    ((True, 0x69), "End", None),
    ((True, 0x7D), "Page Up", None),
    ((True, 0x7A), "Page Down", None),
    ((True, 0x75), "up", "up"),
    ((True, 0x6B), "left", "left"),
    ((True, 0x74), "right", "right"),
    ((True, 0x72), "down", "down"),
    ((False, 0x77), "Num Lock", None),
    ((True, 0x4A), "keypad `/`", "keypad `/`"),
    ((False, 0x7C), "keypad `*`", "keypad `*`"),
    ((False, 0x7B), "keypad `-`", "keypad `-`"),
    ((False, 0x79), "keypad `+`", "keypad `+`"),
    ((True, 0x5A), "keypad Enter", "RETURN"),
    ((False, 0x71), "keypad `.`", "keypad `.`"),
]
for _c, _code in zip("1234567890", (0x16, 0x1E, 0x26, 0x25, 0x2E, 0x36, 0x3D, 0x3E, 0x46, 0x45)):
    PC_KEYS.append(((False, _code), _c, _c))
for _c, _code in zip("QWERTYUIOPASDFGHJKLZXCVBNM",
                     (0x15, 0x1D, 0x24, 0x2D, 0x2C, 0x35, 0x3C, 0x43, 0x44, 0x4D, 0x1C, 0x1B, 0x23,
                      0x2B, 0x34, 0x33, 0x3B, 0x42, 0x4B, 0x1A, 0x22, 0x21, 0x2A, 0x32, 0x31, 0x3A)):
    PC_KEYS.append(((False, _code), _c, _c))
for _n, _code in enumerate((0x05, 0x06, 0x04, 0x0C, 0x03, 0x0B, 0x83, 0x0A, 0x01, 0x09), 1):
    PC_KEYS.append(((False, _code), "F%d" % _n, "f･%d" % _n))
for _n, _code in ((0, 0x70), (1, 0x69), (2, 0x72), (3, 0x7A), (4, 0x6B), (5, 0x73), (6, 0x74),
                  (7, 0x6C), (8, 0x75), (9, 0x7D)):
    PC_KEYS.append(((False, _code), "keypad %d" % _n, "keypad %d" % _n))

SUMMARY = "Any key not listed: letters, digits, `[` `]`, F1-F10, Esc, Enter, Shift, arrows, keypad"


def parse_translate(text: str) -> dict[tuple[bool, int], int]:
    """translate() -> {(ext, set2): pc98}; unmapped codes are absent."""
    body = text[text.index("function automatic [7:0] translate("):]
    body = body[:body.index("endfunction")]
    code = re.sub(r"//[^\n]*", "", body)
    shape = re.fullmatch(r"(?s).*?\bif\s*\(\s*extended\s*\)\s*begin\s*case\s*\(\s*set2\s*\)"
                         r"(?P<ext>(?:(?!\bcase\b|\bendcase\b).)*)\bendcase\s*"
                         r"end\s+else\s+begin\s*case\s*\(\s*set2\s*\)"
                         r"(?P<base>(?:(?!\bcase\b|\bendcase\b).)*)\bendcase\s*end\s*end\s*", code)
    if shape is None:
        raise SystemExit("gen_keymap_table: translate() is not `if (extended) begin case (set2) "
                         "... endcase end else begin case (set2) ... endcase end`; update "
                         "parse_translate() for its new shape")
    ext_part, base_part = shape.group("ext"), shape.group("base")
    table: dict[tuple[bool, int], int] = {}
    row = re.compile(r"^\s*((?:8'h[0-9A-Fa-f]{2},\s*)*8'h[0-9A-Fa-f]{2}):\s*translate\s*=\s*"
                     r"8'h([0-9A-Fa-f]{2})\s*;", re.M)
    for ext, part in ((True, ext_part), (False, base_part)):
        for m in row.finditer(part):
            v = int(m.group(2), 16)
            for k in re.findall(r"8'h([0-9A-Fa-f]{2})", m.group(1)):
                if v != 0xFF:
                    table[(ext, int(k, 16))] = v
    return table


def parse_translate_shift(text: str, base: dict[tuple[bool, int], int]) -> dict[tuple[bool, int], int]:
    """translate_shift() -> {(ext, set2): pc98} built on top of base."""
    shift = dict(base)
    body = text[text.index("function automatic [7:0] translate_shift("):]
    body = body[:body.index("endfunction")]
    code = re.sub(r"//[^\n]*", "", body)
    row = re.compile(r"^\s*((?:8'h[0-9A-Fa-f]{2},\s*)*8'h[0-9A-Fa-f]{2}):\s*translate_shift\s*=\s*"
                     r"8'h([0-9A-Fa-f]{2})\s*;", re.M)
    for m in row.finditer(code):
        v = int(m.group(2), 16)
        for k in re.findall(r"8'h([0-9A-Fa-f]{2})", m.group(1)):
            if v == 0xFF:
                shift.pop((False, int(k, 16)), None)
            else:
                shift[(False, int(k, 16))] = v
    return shift


def name(code: int | None) -> str:
    """The table cell for a PC-98 key: a `|` is escaped so it does not end the markdown cell."""
    if code is None:
        return "nothing"
    return PC98_KEYS.get(code, f"unknown {code:02X}").replace("|", "\\|")


def build(table: dict[tuple[bool, int], int]) -> tuple[str, list[str]]:
    problems: list[str] = []
    known = {k for k, _, _ in PC_KEYS}
    for k, v in sorted(table.items()):
        if v not in PC98_KEYS:
            problems.append(f"translate() maps set-2 {'E0 ' if k[0] else ''}{k[1]:02X} "
                            f"to PC-98 {v:02X}, which PC98_KEYS does not name")
    for k in sorted(set(table) - known):
        problems.append(f"translate() maps set-2 {'E0 ' if k[0] else ''}{k[1]:02X}, "
                        "which PC_KEYS does not name: add the key to the table")
    rows = []
    for key, label, same in PC_KEYS:
        pc98 = table.get(key)
        if same is not None:
            if pc98 is not None and PC98_KEYS.get(pc98) == same:
                continue
            problems.append(f"{label}: marked as giving {same!r} but gives {name(pc98)!r}")
        rows.append(f"| {label} | {name(pc98)} |")
    reached = set(table.values())
    missing = [PC98_KEYS[c] for c in sorted(PC98_KEYS) if c not in reached]
    lines = [
        BEGIN,
        "<!-- generated by tools/gen/gen_keymap_table.py from pc9821_kbd.sv; do not edit by hand -->",
        "",
        "| PC key | PC-98 key |",
        "|---|---|",
        f"| {SUMMARY} | the same key |",
        *rows,
        "",
        "No PC key gives " + ", ".join(missing) + ".",
        END,
    ]
    return "\n".join(lines), problems


def main(argv: list[str]) -> int:
    text = KBD.read_text()
    table = parse_translate(text)
    shift_table = parse_translate_shift(text, table)
    block, problems = build(table)
    known = {k for k, _, _ in PC_KEYS}
    for k, v in sorted(shift_table.items()):
        if v not in PC98_KEYS:
            problems.append(f"translate_shift() maps {k} to unknown PC-98 {v:02X}")
        if k not in known:
            problems.append(f"translate_shift() maps unknown PC key {k}")
    if "--print" in argv:
        print(block)
        return 0
    doc = DOC.read_text()
    if BEGIN not in doc or END not in doc:
        problems.append(f"docs/user/input.md has no {BEGIN} ... {END} block")
        new = doc
    else:
        head, rest = doc.split(BEGIN, 1)
        new = head + block + rest.split(END, 1)[1]
    if "--check" in argv:
        if new != doc:
            problems.append("docs/user/input.md's keyboard table is stale: run tools/gen/gen_keymap_table.py")
        for p in problems:
            print("FAIL:", p)
        print("KEYMAP TABLE: " + ("FAIL" if problems else "PASS (input.md table and PC_KEYS agree with translate())"))
        return 1 if problems else 0
    if problems:
        for p in problems:
            print("FAIL:", p)
        return 1
    if new != doc:
        DOC.write_text(new)
        print("wrote docs/user/input.md's keyboard table")
    else:
        print("docs/user/input.md's keyboard table is current")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
