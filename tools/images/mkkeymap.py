#!/usr/bin/env python3
"""Compile a text keymap specification into a 1280-byte 2-layer PC9821 .kmp binary file.

The default Layer 0 (Base) and Layer 1 (Shift / embedded numpad) PS/2 tables are read straight
from src/pc9821/input/pc9821_kbd.sv (via tools/gen/gen_keymap_table.py), so the baseline always
matches the core.

.kmp binary layout (1280 bytes = 0x500, loaded via OSD "Load Keymap" or MGL <file type="f" index="1">):
  0x000..0x1FF  Layer 0 (Base)  PS/2 LUT ({extended, set2[7:0]} -> target byte)
  0x200..0x3FF  Layer 1 (Shift) PS/2 LUT ({extended, set2[7:0]} -> target byte)
  0x400..0x40F  Layer 0 JOY1  (0..13: R,L,D,U, B1..B10; 14..15 reserved 0xFF)
  0x410..0x41F  Layer 0 JOY2
  0x420..0x42F  Layer 0 JOY3
  0x430..0x43F  Layer 0 JOY4
  0x440..0x44F  Layer 0 MOUSE (0..2: L,R,M; 3..4: B4,B5; 5..6: WHEEL_UP,WHEEL_DOWN;
                               7..10: MOVE_R,MOVE_L,MOVE_D,MOVE_U; 11..15 reserved 0xFF)
  0x450..0x49F  Layer 1 JOY1..JOY4 & MOUSE (same 80-byte layout)
  0x4A0..0x4A1  chord_mod (u16 LE): [8:0] = {ext, set2}, [9] = enable (default 0x0314 = enabled + RCtrl)
  0x4A2..0x4A3  chord_key (u16 LE): [8:0] = {ext, set2} (default 0x004A = '/')
  0x4A4..0x4A5  flags (u16 LE):
                  [1:0] joy1_stick (0=gameport, 1=digital, 2=mouse)
                  [3:2] joy2_stick (0=gameport, 1=digital, 2=mouse)
                  [5:4] mouse_speed (0=normal, 1=slow, 2=fast)
                  [6]   mouse_move (0=mouse passthrough, 1=remap to MOVE_R/L/D/U)
                  [7]   shift_default (0=Base at load, 1=Shift active at load)
                  [8]   shift_toast (0="Numpad: On/Off", 1="Shift layer: On/Off")
  0x4A6..0x4FF  Reserved (0x00)

Target byte encoding (shared across ALL inputs):
  0x00..0x7F    PC-98 scan code (NP2kai keystat.tbl)
  0x80..0x87    Game Port 1: JOY1_RIGHT..JOY1_UP, JOY1_B1..JOY1_B4 (JOY_* aliases JOY1_*)
  0x88..0x8D    Game Port 2: JOY2_RIGHT..JOY2_UP, JOY2_B1..JOY2_B2
  0x90..0x92    PC-98 bus mouse buttons: MOUSE_L, MOUSE_R, MOUSE_M
  0x94..0x97    PC-98 bus mouse movement: MOUSE_RIGHT, MOUSE_LEFT, MOUSE_DOWN, MOUSE_UP
  0xA0..0xA1    Unified mode shift: TOGGLE_SHIFT (alias TOGGLE_NUMPAD), HOLD_SHIFT (alias HOLD_NUMPAD)
  0xFF          NONE (unmapped)

Rule syntax (one rule per line; '#' starts a comment):
  PS2:<key>             = <target>   # Base layer PS/2 key
  SHIFT:PS2:<key>       = <target>   # Shift layer PS/2 key (ALT:PS2: alias)
  JOY1:<src>..JOY4:<src>= <target>   # Base layer controller 1..4 (JOY: aliases JOY1:)
  SHIFT:JOY1:<src>      = <target>   # Shift layer controller 1..4
  MOUSE:<src>           = <target>   # Base layer mouse (L,R,M,B4,B5,WHEEL_UP,WHEEL_DOWN,MOVE_R/L/D/U)
  SHIFT:MOUSE:<src>     = <target>   # Shift layer mouse
  SHIFT_BASE            = copy       # Reset Shift layer to a copy of current Base layer
  FLAG:shift_chord      = RCTRL + SLASH | <MOD> + <KEY> | none
  FLAG:shift_default    = off|on
  FLAG:shift_toast      = numpad|shift
  FLAG:joy1_stick       = gameport|digital|mouse
  FLAG:joy2_stick       = gameport|digital|mouse
  FLAG:mouse_speed      = normal|slow|fast
  FLAG:mouse_move       = mouse|remap

Usage:
  python3 tools/images/mkkeymap.py config.txt -o out.kmp
  python3 tools/images/mkkeymap.py --preset jis -o jis.kmp
  python3 tools/images/mkkeymap.py --print-preset touhou3-2p > th3.txt
  python3 tools/images/mkkeymap.py --list-keys
  python3 tools/images/mkkeymap.py --dump out.kmp
  python3 tools/images/mkkeymap.py --selftest
"""

from __future__ import annotations

import argparse
import importlib.util
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
KMP_SIZE = 1280

TARGET_CODES: dict[str, int] = {
    "ESC": 0x00, "MINUS": 0x0B, "CARET": 0x0C, "YEN": 0x0D, "BS": 0x0E, "BACKSPACE": 0x0E,
    "TAB": 0x0F, "AT": 0x1A, "LBRACKET": 0x1B, "RETURN": 0x1C, "ENTER": 0x1C,
    "SEMICOLON": 0x26, "COLON": 0x27, "RBRACKET": 0x28, "COMMA": 0x30, "PERIOD": 0x31,
    "SLASH": 0x32, "RO": 0x33, "SPACE": 0x34, "XFER": 0x35, "ROLLUP": 0x36, "ROLLDOWN": 0x37,
    "INS": 0x38, "DEL": 0x39, "UP": 0x3A, "LEFT": 0x3B, "RIGHT": 0x3C, "DOWN": 0x3D,
    "HOME": 0x3E, "CLR": 0x3E, "HOMECLR": 0x3E, "HELP": 0x3F,
    "KPMINUS": 0x40, "KPSLASH": 0x41, "KP7": 0x42, "KP8": 0x43, "KP9": 0x44, "KPSTAR": 0x45,
    "KP4": 0x46, "KP5": 0x47, "KP6": 0x48, "KPPLUS": 0x49, "KP1": 0x4A, "KP2": 0x4B,
    "KP3": 0x4C, "KPEQUAL": 0x4D, "KP0": 0x4E, "KPCOMMA": 0x4F, "KPDOT": 0x50,
    "NFER": 0x51, "VF1": 0x52, "VF2": 0x53, "VF3": 0x54, "VF4": 0x55, "VF5": 0x56,
    "STOP": 0x60, "COPY": 0x61,
    "SHIFT": 0x70, "CAPS": 0x71, "KANA": 0x72, "GRPH": 0x73, "CTRL": 0x74,
    "LWIN": 0x77, "RWIN": 0x78, "APP": 0x79,
    "JOY1_RIGHT": 0x80, "JOY1_LEFT": 0x81, "JOY1_DOWN": 0x82, "JOY1_UP": 0x83,
    "JOY1_B1": 0x84, "JOY1_B2": 0x85, "JOY1_B3": 0x86, "JOY1_B4": 0x87,
    "JOY_RIGHT": 0x80, "JOY_LEFT": 0x81, "JOY_DOWN": 0x82, "JOY_UP": 0x83,
    "JOY_B1": 0x84, "JOY_B2": 0x85, "JOY_B3": 0x86, "JOY_B4": 0x87,
    "JOY2_RIGHT": 0x88, "JOY2_LEFT": 0x89, "JOY2_DOWN": 0x8A, "JOY2_UP": 0x8B,
    "JOY2_B1": 0x8C, "JOY2_B2": 0x8D,
    "MOUSE_L": 0x90, "MOUSE_LEFT": 0x90, "MOUSE_R": 0x91, "MOUSE_RIGHT_BTN": 0x91,
    "MOUSE_M": 0x92, "MOUSE_MIDDLE": 0x92,
    "MOUSE_RIGHT": 0x94, "MOUSE_LEFT_MOVE": 0x95, "MOUSE_DOWN": 0x96, "MOUSE_UP": 0x97,
    "MOUSE_MOVE_RIGHT": 0x94, "MOUSE_MOVE_LEFT": 0x95, "MOUSE_MOVE_DOWN": 0x96, "MOUSE_MOVE_UP": 0x97,
    "TOGGLE_SHIFT": 0xA0, "HOLD_SHIFT": 0xA1,
    "TOGGLE_NUMPAD": 0xA0, "HOLD_NUMPAD": 0xA1, "FN_NUMPAD": 0xA1,
    "NONE": 0xFF, "UNMAPPED": 0xFF,
}
for _i, _c in enumerate("1234567890"):
    TARGET_CODES[_c] = 0x01 + _i
for _row, _base in (("QWERTYUIOP", 0x10), ("ASDFGHJKL", 0x1D), ("ZXCVBNM", 0x29)):
    for _i, _c in enumerate(_row):
        TARGET_CODES[_c] = _base + _i
for _i in range(10):
    TARGET_CODES[f"F{_i + 1}"] = 0x62 + _i

PS2_SOURCES: dict[str, tuple[bool, int]] = {
    "ESC": (False, 0x76), "GRAVE": (False, 0x0E), "BACKTICK": (False, 0x0E),
    "MINUS": (False, 0x4E), "EQUAL": (False, 0x55), "JIS_YEN": (False, 0x6A),
    "BS": (False, 0x66), "BACKSPACE": (False, 0x66), "TAB": (False, 0x0D),
    "LBRACKET": (False, 0x54), "RBRACKET": (False, 0x5B), "BACKSLASH": (False, 0x5D),
    "ENTER": (False, 0x5A), "RETURN": (False, 0x5A), "CAPSLOCK": (False, 0x58), "CAPS": (False, 0x58),
    "SEMICOLON": (False, 0x4C), "QUOTE": (False, 0x52), "APOSTROPHE": (False, 0x52),
    "LSHIFT": (False, 0x12), "RSHIFT": (False, 0x59),
    "COMMA": (False, 0x41), "PERIOD": (False, 0x49), "SLASH": (False, 0x4A),
    "ISO_BS": (False, 0x61), "JIS_RO": (False, 0x51),
    "LCTRL": (False, 0x14), "RCTRL": (True, 0x14),
    "LWIN": (True, 0x1F), "RWIN": (True, 0x27),
    "LALT": (False, 0x11), "RALT": (True, 0x11),
    "JIS_NFER": (False, 0x67), "JIS_XFER": (False, 0x64), "JIS_KANA": (False, 0x13),
    "SPACE": (False, 0x29), "MENU": (True, 0x2F),
    "F11": (False, 0x78), "F12": (False, 0x07),
    "PRTSCR": (True, 0x7C), "PRINTSCREEN": (True, 0x7C),
    "SCROLLLOCK": (False, 0x7E), "PAUSE": (True, 0x77),
    "INS": (True, 0x70), "INSERT": (True, 0x70), "DEL": (True, 0x71), "DELETE": (True, 0x71),
    "HOME": (True, 0x6C), "END": (True, 0x69),
    "PGUP": (True, 0x7D), "PAGEUP": (True, 0x7D), "PGDN": (True, 0x7A), "PAGEDOWN": (True, 0x7A),
    "UP": (True, 0x75), "LEFT": (True, 0x6B), "RIGHT": (True, 0x74), "DOWN": (True, 0x72),
    "NUMLOCK": (False, 0x77),
    "KPSLASH": (True, 0x4A), "KPSTAR": (False, 0x7C), "KPMINUS": (False, 0x7B),
    "KPPLUS": (False, 0x79), "KPENTER": (True, 0x5A), "KPDOT": (False, 0x71),
}
for _c, _code in zip("1234567890", (0x16, 0x1E, 0x26, 0x25, 0x2E, 0x36, 0x3D, 0x3E, 0x46, 0x45)):
    PS2_SOURCES[_c] = (False, _code)
for _c, _code in zip("QWERTYUIOPASDFGHJKLZXCVBNM",
                     (0x15, 0x1D, 0x24, 0x2D, 0x2C, 0x35, 0x3C, 0x43, 0x44, 0x4D,
                      0x1C, 0x1B, 0x23, 0x2B, 0x34, 0x33, 0x3B, 0x42, 0x4B,
                      0x1A, 0x22, 0x21, 0x2A, 0x32, 0x31, 0x3A)):
    PS2_SOURCES[_c] = (False, _code)
for _n, _code in enumerate((0x05, 0x06, 0x04, 0x0C, 0x03, 0x0B, 0x83, 0x0A, 0x01, 0x09), 1):
    PS2_SOURCES[f"F{_n}"] = (False, _code)
for _n, _code in ((0, 0x70), (1, 0x69), (2, 0x72), (3, 0x7A), (4, 0x6B),
                  (5, 0x73), (6, 0x74), (7, 0x6C), (8, 0x75), (9, 0x7D)):
    PS2_SOURCES[f"KP{_n}"] = (False, _code)

JOY_SOURCES: dict[str, int] = {
    "RIGHT": 0, "LEFT": 1, "DOWN": 2, "UP": 3,
    "A": 4, "B": 5, "X": 6, "Y": 7, "L": 8, "R": 9,
    "SELECT": 10, "START": 11, "L2": 12, "R2": 13,
    "L1": 8, "R1": 9,
    "B1": 4, "B2": 5, "B3": 6, "B4": 7, "B5": 8, "B6": 9,
    "B7": 10, "B8": 11, "B9": 12, "B10": 13,
}

MOUSE_SOURCES: dict[str, int] = {
    "L": 0, "LEFT": 0, "R": 1, "RIGHT": 1, "M": 2, "MIDDLE": 2,
    "B4": 3, "BACK": 3, "B5": 4, "FORWARD": 4,
    "WHEEL_UP": 5, "WHEEL_DOWN": 6,
    "MOVE_R": 7, "MOVE_RIGHT": 7, "MOVE_L": 8, "MOVE_LEFT": 8,
    "MOVE_D": 9, "MOVE_DOWN": 9, "MOVE_U": 10, "MOVE_UP": 10,
}

DEFAULT_JOY1 = [
    0x80, 0x81, 0x82, 0x83, 0x84, 0x85,
    0x34, 0x70, 0x29, 0x2A, 0x00, 0x1C, 0x90, 0x91,
]
DEFAULT_JOY2 = [0x88, 0x89, 0x8A, 0x8B, 0x8C, 0x8D]

PRESETS: dict[str, str] = {
    "default": "",
    "jis": """
        # Physical JIS 106/109 keyboard layout (keeps built-in Right Ctrl + / numpad on Shift layer).
        PS2:GRAVE           = NONE
        PS2:LBRACKET        = AT
        PS2:RBRACKET        = LBRACKET
        PS2:BACKSLASH       = RBRACKET
        SHIFT:PS2:GRAVE     = NONE
        SHIFT:PS2:LBRACKET  = AT
        SHIFT:PS2:RBRACKET  = LBRACKET
        SHIFT:PS2:BACKSLASH = RBRACKET
    """,
    "arrows-keypad": """
        # Map the arrow and navigation cluster to the PC-98 numeric keypad (including diagonals).
        PS2:UP    = KP8
        PS2:DOWN  = KP2
        PS2:LEFT  = KP4
        PS2:RIGHT = KP6
        PS2:HOME  = KP7
        PS2:PGUP  = KP9
        PS2:END   = KP1
        PS2:PGDN  = KP3
        PS2:INS   = KP0
        PS2:DEL   = KPDOT
    """,
    "60pct": """
        # 60% keyboards (no F11/F12, Pause, End, or numpad):
        # Hold CapsLock for the right-hand numpad (or press Right Ctrl + / to latch it).
        PS2:CAPSLOCK = HOLD_SHIFT
        PS2:RWIN     = HELP
        PS2:MENU     = STOP
        PS2:LWIN     = COPY
        PS2:RALT     = XFER
        PS2:LALT     = NFER
    """,
    "tkl-numpad": """
        # Tenkeyless keyboards: ScrollLock toggles the right-hand numpad (alongside Right Ctrl + /),
        # and starts with the numpad Shift layer active on load.
        PS2:SCROLLLOCK     = TOGGLE_SHIFT
        FLAG:shift_chord   = RCTRL + SLASH
        FLAG:shift_default = on
        FLAG:shift_toast   = numpad
    """,
    "wasd-keypad": """
        # Action/RPG games that move with the 8-way PC-98 numeric keypad (Q/W/E/A/S/D/Z/C + Space).
        PS2:W     = KP8
        PS2:S     = KP2
        PS2:A     = KP4
        PS2:D     = KP6
        PS2:Q     = KP7
        PS2:E     = KP9
        PS2:Z     = KP1
        PS2:C     = KP3
        PS2:SPACE = KP5
    """,
    "mouse-left": """
        # Swap physical left and right mouse buttons for left-handed play.
        MOUSE:L       = MOUSE_R
        MOUSE:R       = MOUSE_L
        SHIFT:MOUSE:L = MOUSE_R
        SHIFT:MOUSE:R = MOUSE_L
    """,
    "mouse-wheel": """
        # Map mouse scroll wheel to ROLL UP / ROLL DOWN and side buttons to ESC / RETURN.
        MOUSE:WHEEL_UP   = ROLLUP
        MOUSE:WHEEL_DOWN = ROLLDOWN
        MOUSE:B4         = ESC
        MOUSE:B5         = RETURN
    """,
    "controller-only": """
        # Controller-only ADV/SLG/action hybrid: stick moves mouse, D-pad is keypad 2/4/6/8.
        # Set Controller = Remapped in the core OSD after loading this .kmp.
        JOY1:UP     = KP8
        JOY1:DOWN   = KP2
        JOY1:LEFT   = KP4
        JOY1:RIGHT  = KP6
        JOY1:A      = RETURN
        JOY1:B      = ESC
        JOY1:X      = SPACE
        JOY1:Y      = SHIFT
        JOY1:L      = Z
        JOY1:R      = X
        JOY1:SELECT = HELP
        JOY1:START  = RETURN
        JOY1:L2     = MOUSE_L
        JOY1:R2     = HOLD_SHIFT
        SHIFT:JOY1:UP    = MOUSE_MOVE_UP
        SHIFT:JOY1:DOWN  = MOUSE_MOVE_DOWN
        SHIFT:JOY1:LEFT  = MOUSE_MOVE_LEFT
        SHIFT:JOY1:RIGHT = MOUSE_MOVE_RIGHT
        SHIFT:JOY1:A     = F1
        SHIFT:JOY1:B     = F2
        SHIFT:JOY1:X     = STOP
        FLAG:joy1_stick  = mouse
        FLAG:mouse_speed = normal
        FLAG:shift_toast = shift
    """,
    "touhou3-2p": """
        # Two-player single-keyboard games (e.g. Touhou 3 Yumejikuu) on two MiSTer controllers.
        # Set Controller = Remapped in the core OSD after loading this .kmp.
        # Player 1 (Controller 1 -> PC-98 1P keys: Keypad 8/2/4/6 + Z/X)
        JOY1:UP     = KP8
        JOY1:DOWN   = KP2
        JOY1:LEFT   = KP4
        JOY1:RIGHT  = KP6
        JOY1:A      = Z
        JOY1:B      = X
        JOY1:START  = RETURN
        JOY1:SELECT = ESC
        # Player 2 (Controller 2 -> PC-98 2P keys: R/F/D/G + Q/W)
        JOY2:UP     = R
        JOY2:DOWN   = F
        JOY2:LEFT   = D
        JOY2:RIGHT  = G
        JOY2:A      = Q
        JOY2:B      = W
        JOY2:START  = SPACE
        JOY2:SELECT = ESC
        FLAG:joy1_stick = digital
        FLAG:joy2_stick = digital
    """,
}


def load_base_tables() -> tuple[dict[tuple[bool, int], int], dict[tuple[bool, int], int]]:
    spec = importlib.util.spec_from_file_location(
        "gen_keymap_table", ROOT / "tools/gen/gen_keymap_table.py"
    )
    mod = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(mod)
    kbd_text = (ROOT / "src/pc9821/input/pc9821_kbd.sv").read_text()
    base = mod.parse_translate(kbd_text)
    shift = mod.parse_translate_shift(kbd_text, base)
    return base, shift


def parse_target(tok: str) -> int:
    t = tok.strip().upper()
    if t in TARGET_CODES:
        return TARGET_CODES[t]
    if t.startswith("0X"):
        v = int(t, 16)
        if 0 <= v <= 0xFF:
            return v
    raise ValueError(f"unknown target {tok!r} (expected a PC-98 key name, JOY1_*/JOY2_*, MOUSE_*, TOGGLE_SHIFT/HOLD_SHIFT, NONE, or 0xNN)")


def parse_ps2_source(tok: str) -> tuple[bool, int]:
    t = tok.strip().upper()
    if t in PS2_SOURCES:
        return PS2_SOURCES[t]
    if t.startswith("E0:"):
        v = int(t[3:], 16)
        if 0 <= v <= 0xFF:
            return (True, v)
    if t.startswith("0X"):
        v = int(t, 16)
        if 0 <= v <= 0xFF:
            return (False, v)
    raise ValueError(f"unknown PS/2 key {tok!r} (expected a key name, 0xNN, or E0:NN)")


def build_default_kmp() -> bytearray:
    buf = bytearray([0xFF] * KMP_SIZE)
    base, shift = load_base_tables()
    for (ext, set2), pc98 in base.items():
        buf[(256 if ext else 0) + set2] = pc98
    for (ext, set2), pc98 in shift.items():
        buf[512 + (256 if ext else 0) + set2] = pc98
    for lay_off in (0x400, 0x450):
        for i, code in enumerate(DEFAULT_JOY1):
            buf[lay_off + i] = code
        for i, code in enumerate(DEFAULT_JOY2):
            buf[lay_off + 0x10 + i] = code
        buf[lay_off + 0x40] = 0x90
        buf[lay_off + 0x41] = 0x91
        buf[lay_off + 0x42] = 0x92
    for i in range(0x4A0, KMP_SIZE):
        buf[i] = 0x00
    struct.pack_into("<HHH", buf, 0x4A0, 0x0314, 0x004A, 0x0000)
    return buf


def parse_bool(val: str, lineno: int, raw: str) -> bool:
    if val in ("1", "on", "true", "yes"):
        return True
    if val in ("0", "off", "false", "no"):
        return False
    raise ValueError(f"line {lineno}: invalid bool {raw!r}")


def apply_rules(buf: bytearray, text: str) -> None:
    stick_map = {"gameport": 0, "digital": 1, "mouse": 2}
    spd_map = {"normal": 0, "slow": 1, "fast": 2}
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        if "=" not in line:
            raise ValueError(f"line {lineno}: expected 'SRC = TARGET', got {raw!r}")
        lhs, rhs = (p.strip() for p in line.split("=", 1))
        if lhs.upper() == "SHIFT_BASE":
            if rhs.lower() != "copy":
                raise ValueError(f"line {lineno}: SHIFT_BASE only supports 'copy'")
            buf[0x200:0x400] = buf[0x000:0x200]
            buf[0x450:0x4A0] = buf[0x400:0x450]
            continue
        if ":" not in lhs:
            raise ValueError(f"line {lineno}: expected 'KIND:NAME = TARGET', got {raw!r}")
        parts = [p.strip() for p in lhs.split(":")]
        layer = 0
        if parts[0].upper() in ("SHIFT", "ALT"):
            if len(parts) < 3:
                raise ValueError(f"line {lineno}: expected 'SHIFT:KIND:NAME = TARGET', got {raw!r}")
            layer = 1
            parts = parts[1:]
        kind_u = parts[0].upper()
        name = ":".join(parts[1:])
        if kind_u == "PS2":
            ext, set2 = parse_ps2_source(name)
            tgt = parse_target(rhs)
            idx = (256 if ext else 0) + set2
            buf[(512 if layer else 0) + idx] = tgt
            if layer == 0 and tgt in (0xA0, 0xA1):
                buf[512 + idx] = tgt
        elif kind_u in ("JOY", "JOY1", "JOY2", "JOY3", "JOY4"):
            ctrl = 0 if kind_u in ("JOY", "JOY1") else int(kind_u[3]) - 1
            key = name.upper()
            if key not in JOY_SOURCES:
                raise ValueError(f"line {lineno}: unknown {kind_u} source {name!r} (valid: {sorted(JOY_SOURCES)})")
            tgt = parse_target(rhs)
            off = ctrl * 0x10 + JOY_SOURCES[key]
            buf[(0x450 if layer else 0x400) + off] = tgt
            if layer == 0 and tgt in (0xA0, 0xA1):
                buf[0x450 + off] = tgt
        elif kind_u == "MOUSE":
            key = name.upper()
            if key not in MOUSE_SOURCES:
                raise ValueError(f"line {lineno}: unknown MOUSE source {name!r} (valid: {sorted(MOUSE_SOURCES)})")
            tgt = parse_target(rhs)
            off = MOUSE_SOURCES[key]
            buf[(0x490 if layer else 0x440) + off] = tgt
            if layer == 0 and tgt in (0xA0, 0xA1):
                buf[0x490 + off] = tgt
        elif kind_u == "FLAG" and layer == 0:
            flag = name.lower()
            val = rhs.lower()
            cmod, ckey, flags = struct.unpack_from("<HHH", buf, 0x4A0)
            if flag == "shift_chord":
                if val in ("none", "off", "disable", "disabled"):
                    cmod = 0
                    ckey = 0
                else:
                    if "+" not in rhs:
                        raise ValueError(f"line {lineno}: shift_chord must be '<MOD> + <KEY>' or 'none'")
                    m_tok, k_tok = (p.strip() for p in rhs.split("+", 1))
                    me, mc = parse_ps2_source(m_tok)
                    ke, kc = parse_ps2_source(k_tok)
                    m_id = (256 if me else 0) + mc
                    k_id = (256 if ke else 0) + kc
                    if m_id == k_id:
                        raise ValueError(f"line {lineno}: shift_chord modifier and key must be different")
                    cmod = 0x200 | m_id
                    ckey = k_id
            elif flag == "shift_default":
                flags = (flags | 0x0080) if parse_bool(val, lineno, rhs) else (flags & ~0x0080)
            elif flag == "shift_toast":
                if val == "numpad":
                    flags &= ~0x0100
                elif val in ("shift", "layer"):
                    flags |= 0x0100
                else:
                    raise ValueError(f"line {lineno}: shift_toast must be numpad or shift")
            elif flag == "joy1_stick":
                if val not in stick_map:
                    raise ValueError(f"line {lineno}: joy1_stick must be gameport, digital, or mouse")
                flags = (flags & ~0x0003) | stick_map[val]
            elif flag == "joy2_stick":
                if val not in stick_map:
                    raise ValueError(f"line {lineno}: joy2_stick must be gameport, digital, or mouse")
                flags = (flags & ~0x000C) | (stick_map[val] << 2)
            elif flag == "mouse_speed":
                if val not in spd_map:
                    raise ValueError(f"line {lineno}: mouse_speed must be normal, slow, or fast")
                flags = (flags & ~0x0030) | (spd_map[val] << 4)
            elif flag == "mouse_move":
                if val in ("mouse", "passthrough"):
                    flags &= ~0x0040
                elif val in ("remap", "digital"):
                    flags |= 0x0040
                else:
                    raise ValueError(f"line {lineno}: mouse_move must be mouse or remap")
            else:
                raise ValueError(f"line {lineno}: unknown FLAG {name!r}")
            struct.pack_into("<HHH", buf, 0x4A0, cmod, ckey, flags)
        else:
            raise ValueError(f"line {lineno}: unknown rule kind {lhs!r}")


def dump_kmp(data: bytes) -> str:
    if len(data) != KMP_SIZE:
        raise ValueError(f"expected {KMP_SIZE} bytes, got {len(data)}")
    base = build_default_kmp()
    rev_tgt: dict[int, str] = {}
    for k, v in TARGET_CODES.items():
        rev_tgt.setdefault(v, k)
    rev_ps2: dict[tuple[bool, int], str] = {}
    for k, v in PS2_SOURCES.items():
        rev_ps2.setdefault(v, k)
    lines = []
    for lay_off, prefix in ((0, "PS2"), (512, "SHIFT:PS2")):
        for idx in range(512):
            if data[lay_off + idx] != base[lay_off + idx]:
                ext = bool(idx & 256)
                code = idx & 0xFF
                src = rev_ps2.get((ext, code), f"E0:{code:02X}" if ext else f"0x{code:02X}")
                tgt = rev_tgt.get(data[lay_off + idx], f"0x{data[lay_off + idx]:02X}")
                lines.append(f"{prefix}:{src} = {tgt}")
    joy_names = ["RIGHT", "LEFT", "DOWN", "UP", "A", "B", "X", "Y", "L", "R", "SELECT", "START", "L2", "R2"]
    mouse_names = ["L", "R", "M", "B4", "B5", "WHEEL_UP", "WHEEL_DOWN",
                   "MOVE_R", "MOVE_L", "MOVE_D", "MOVE_U"]
    for lay_off, prefix in ((0x400, ""), (0x450, "SHIFT:")):
        for ctrl in range(4):
            for i, nm in enumerate(joy_names):
                v = data[lay_off + ctrl * 0x10 + i]
                if v != base[lay_off + ctrl * 0x10 + i]:
                    lines.append(f"{prefix}JOY{ctrl + 1}:{nm} = {rev_tgt.get(v, f'0x{v:02X}')}")
        for i, nm in enumerate(mouse_names):
            v = data[lay_off + 0x40 + i]
            if v != base[lay_off + 0x40 + i]:
                lines.append(f"{prefix}MOUSE:{nm} = {rev_tgt.get(v, f'0x{v:02X}')}")
    cmod, ckey, flags = struct.unpack_from("<HHH", data, 0x4A0)
    if cmod & 0x200:
        ms = rev_ps2.get((bool(cmod & 0x100), cmod & 0xFF),
                         f"E0:{cmod & 0xFF:02X}" if (cmod & 0x100) else f"0x{cmod & 0xFF:02X}")
        ks = rev_ps2.get((bool(ckey & 0x100), ckey & 0xFF),
                         f"E0:{ckey & 0xFF:02X}" if (ckey & 0x100) else f"0x{ckey & 0xFF:02X}")
        lines.append(f"FLAG:shift_chord = {ms} + {ks}")
    else:
        lines.append("FLAG:shift_chord = none")
    stk = {0: "gameport", 1: "digital", 2: "mouse"}
    spd = {0: "normal", 1: "slow", 2: "fast"}
    lines.append(f"FLAG:joy1_stick = {stk.get(flags & 3, 'gameport')}")
    lines.append(f"FLAG:joy2_stick = {stk.get((flags >> 2) & 3, 'gameport')}")
    lines.append(f"FLAG:mouse_speed = {spd.get((flags >> 4) & 3, 'normal')}")
    lines.append(f"FLAG:mouse_move = {'remap' if flags & 0x40 else 'mouse'}")
    lines.append(f"FLAG:shift_default = {'on' if flags & 0x80 else 'off'}")
    lines.append(f"FLAG:shift_toast = {'shift' if flags & 0x100 else 'numpad'}")
    return "\n".join(lines)


def format_key_list() -> str:
    pc98 = sorted({k for k, v in TARGET_CODES.items() if v < 0x80})
    virt = sorted({k for k, v in TARGET_CODES.items() if 0x80 <= v < 0xA0})
    layer = sorted({k for k, v in TARGET_CODES.items() if 0xA0 <= v < 0xFF})
    return "\n".join([
        "PS2:<key> / SHIFT:PS2:<key> sources (or raw 0xNN / E0:NN):",
        "  " + " ".join(sorted(PS2_SOURCES)),
        "",
        "JOY1:<src>..JOY4:<src> / SHIFT:JOYn:<src> sources (active when Controller = Remapped):",
        "  " + " ".join(sorted(JOY_SOURCES)),
        "",
        "MOUSE:<src> / SHIFT:MOUSE:<src> sources:",
        "  " + " ".join(sorted(MOUSE_SOURCES)),
        "",
        "Targets (PC-98 keys; also raw 0x00..0x7F or NONE):",
        "  " + " ".join(pc98),
        "",
        "Targets (Game Port 1 & 2, PC-98 mouse buttons & movement):",
        "  " + " ".join(virt),
        "",
        "Targets (unified mode-shift controls; usable on PS2, JOY1-4, or MOUSE):",
        "  " + " ".join(layer),
        "",
        "Flags:",
        "  FLAG:shift_chord   = <MOD> + <KEY> | none   (default: RCTRL + SLASH)",
        "  FLAG:shift_default = off|on                 (Shift layer active at load)",
        "  FLAG:shift_toast   = numpad|shift           (OSD toast label)",
        "  FLAG:joy1_stick    = gameport|digital|mouse",
        "  FLAG:joy2_stick    = gameport|digital|mouse",
        "  FLAG:mouse_speed   = normal|slow|fast",
        "  FLAG:mouse_move    = mouse|remap",
        "",
        "Built-in presets (--preset NAME / --print-preset NAME):",
        "  " + " ".join(sorted(PRESETS)),
    ])


def selftest() -> int:
    base = build_default_kmp()
    assert len(base) == KMP_SIZE
    assert base[0x5D] == 0x0D          # Base backslash -> YEN
    assert base[512 + 0x3C] == 0x46    # Shift U -> KP4 (default embedded numpad)
    assert list(base[0x440:0x443]) == [0x90, 0x91, 0x92]
    assert struct.unpack_from("<HHH", base, 0x4A0) == (0x0314, 0x004A, 0x0000)

    buf = bytearray(base)
    apply_rules(buf, """
        PS2:CapsLock = HOLD_SHIFT
        PS2:ScrollLock = TOGGLE_SHIFT
        SHIFT:PS2:U = F1
        JOY1:Up = HELP
        JOY2:Up = R
        JOY3:A = SPACE
        JOY4:B = ESC
        SHIFT:JOY1:A = MOUSE_MOVE_UP
        JOY1:R2 = HOLD_SHIFT
        MOUSE:Right = ESC
        MOUSE:WHEEL_UP = ROLLUP
        MOUSE:MOVE_R = RIGHT
        FLAG:shift_chord = LALT + SPACE
        FLAG:joy1_stick = mouse
        FLAG:joy2_stick = digital
        FLAG:mouse_speed = slow
        FLAG:mouse_move = remap
        FLAG:shift_default = on
        FLAG:shift_toast = shift
    """)
    assert buf[0x58] == 0xA1
    assert buf[0x7E] == 0xA0
    assert buf[512 + 0x3C] == 0x62
    assert buf[0x403] == 0x3F
    assert buf[0x413] == 0x13
    assert buf[0x424] == 0x34
    assert buf[0x435] == 0x00
    assert buf[0x454] == 0x97
    assert buf[0x40D] == 0xA1
    assert buf[0x441] == 0x00
    assert buf[0x445] == 0x36
    assert buf[0x447] == 0x3C
    assert struct.unpack_from("<HHH", buf, 0x4A0) == (0x0211, 0x0029, 0x01D6)

    for pname, prules in PRESETS.items():
        pbuf = build_default_kmp()
        apply_rules(pbuf, prules)
        assert len(pbuf) == KMP_SIZE, pname

    dumped = dump_kmp(bytes(buf))
    assert "MOUSE:R = ESC" in dumped and "JOY2:UP = R" in dumped
    assert "JOY3:A = SPACE" in dumped and "JOY1:R2 = HOLD_SHIFT" in dumped
    assert "FLAG:shift_chord = LALT + SPACE" in dumped
    assert "FLAG:mouse_move = remap" in dumped and "FLAG:shift_toast = shift" in dumped

    ext_buf = build_default_kmp()
    apply_rules(ext_buf, "FLAG:shift_chord = E0:21 + E0:22\n")
    ext_dump = dump_kmp(bytes(ext_buf))
    assert "FLAG:shift_chord = E0:21 + E0:22" in ext_dump, ext_dump
    ext_rt = build_default_kmp()
    apply_rules(ext_rt, ext_dump)
    assert ext_rt == ext_buf

    raw_buf = build_default_kmp()
    apply_rules(raw_buf, "FLAG:shift_chord = 0x08 + E0:22\n")
    raw_dump = dump_kmp(bytes(raw_buf))
    assert "FLAG:shift_chord = 0x08 + E0:22" in raw_dump, raw_dump
    raw_rt = build_default_kmp()
    apply_rules(raw_rt, raw_dump)
    assert raw_rt == raw_buf

    for bad in ("PS2:NO_SUCH_KEY = A", "JOY1:B99 = A", "JOY5:B1 = A", "MOUSE:X = A",
                "PS2:A = NO_SUCH_TARGET", "FLAG:bogus = on", "FLAG:shift_chord = LALT + LALT"):
        try:
            apply_rules(bytearray(base), bad)
        except ValueError:
            pass
        else:
            raise AssertionError(f"invalid rule was accepted: {bad}")

    import contextlib
    import io
    err = io.StringIO()
    with contextlib.redirect_stderr(err):
        rc = main(["--dump", "/nonexistent_mkkeymap_selftest.kmp"])
    assert rc == 1 and "error:" in err.getvalue(), (rc, err.getvalue())

    print("MKKEYMAP SELFTEST: PASS")
    return 0


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("input", nargs="?", type=Path, help="text keymap file")
    ap.add_argument("-o", "--output", type=Path, help="output .kmp binary path")
    ap.add_argument("--preset", choices=sorted(PRESETS), help="start from a built-in preset")
    ap.add_argument("--print-preset", choices=sorted(PRESETS), help="print a built-in preset as editable text")
    ap.add_argument("--list-keys", action="store_true", help="list all valid source, target, flag, and preset names")
    ap.add_argument("--dump", type=Path, help="decode an existing .kmp file")
    ap.add_argument("--selftest", action="store_true", help="run self-tests")
    args = ap.parse_args(argv)

    if args.selftest:
        return selftest()
    if args.list_keys:
        print(format_key_list())
        return 0
    if args.print_preset:
        txt = PRESETS[args.print_preset].strip("\n")
        print("\n".join(line.lstrip() for line in txt.splitlines()) if txt else "# default built-in table")
        return 0
    try:
        if args.dump:
            print(dump_kmp(args.dump.read_bytes()))
            return 0
        if not args.output:
            ap.error("-o/--output is required")

        buf = build_default_kmp()
        if args.preset:
            apply_rules(buf, PRESETS[args.preset])
        if args.input:
            apply_rules(buf, args.input.read_text())
        args.output.write_bytes(buf)
        print(f"wrote {len(buf)} bytes to {args.output}")
        return 0
    except (OSError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
