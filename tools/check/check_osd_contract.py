#!/usr/bin/env python3
"""The OSD's option strings and the RTL that decodes them are one contract, stated twice.

z486_mister.sv's CONF_STR, pc9821_osd.sv's position -> code map and pc9821_ram_cfg.sv's code -> bytes
table are parsed and compared; every expected value is read from the RTL, so a change to one fails
until the others move with it. Checks:

  1  every CONF_STR field naming status bits is parsed (scoped to the `localparam CONF_STR` block)
  2  every declared `O` field's bits are read by the core
  3  that read reaches a consumer: a module-port read is read inside the module declaring the port
  4  no two declared fields (or a field and an `R`/`T` action) share a bit, none on a retired bit
  5  position 0 is the registered default (FIELD_DEFAULT; docs/dev/policies.md, "Defaults favour running
     software"); a new field with no entry fails
  6  the option count fits the field's width, every label is non-empty, and the RAM Size list, the
     position -> code map and the code -> bytes table agree
  7  `P{n}` sub-page tags agree with the pages: every page used is declared, every declared page
     is used, and a tag written after the field it scopes is rejected
  8  the root menu's layout is ROOT_LAYOUT's; each drive has one Mount, and no Eject trigger
     (Main_MiSTer unmounts a slot itself; a trigger in the core leaves the image's name on its line)
  9  each Mount entry offers the image formats its drive reads and none it cannot, by Main_MiSTer's
     pattern match (MOUNT_EXTS, MOUNT_READS, MOUNT_HIDES)
 10  the Audio page: every level field wired into pc9821_osd's level ports is filed under it, in
     order, with all eight positions and a label naming the gain code level_code maps it to

It does not require every status bit the RTL reads to be declared (the gameport controls and the
hot-swap flag are deliberately not), nor police the framework's reserved bits ([3:1], [4]).

Exit 0 when the contract holds; non-zero, naming the disagreement, when it does not.

Usage:
  tools/check/check_osd_contract.py             check the tree; exit 1 on any violation
  tools/check/check_osd_contract.py --selftest  plant each class of violation in memory and
                                          require every one to be rejected
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOP = ROOT / "z486_mister.sv"
OSD = ROOT / "src/pc9821/core/pc9821_osd.sv"
SYSTEM = ROOT / "src/pc9821/core/pc9821_system.sv"
RAM_CFG = ROOT / "src/pc9821/core/pc9821_ram_cfg.sv"
CRTC = ROOT / "src/pc9821/core/pc9821_text_mem.sv"
THROTTLE = ROOT / "src/pc9821/core/pc9821_cpu_throttle.sv"
IOBUS = ROOT / "src/pc9821/core/pc9821_iobus_store.sv"

RTL_DIRS = (ROOT / "src", ROOT / "sys")

FIELD_DEFAULT: dict[str, tuple[str, str]] = {
    "O[63:61]": (
        "16M",
        "the project's default and the machine's usable size: a 1 MB guest cannot run the "
        "Xe10 BIOS at all (a card booted that way freezes)",
    ),
    "O[32]": (
        "2.5 MHz",
        "the MEASURED PC-9821Xe10 port-0x31 strap 0xF3, whose bit 7 SET the BIOS reads as "
        "the 2.5 MHz GDC clock (docs/probes/PORTS.TXT `0031` = 0xF3; BIOS.ROM@0xFD93C copies "
        "it into work-area 0x54D bit 5, and the display-mode setter derives the games' bit 2 "
        "from that), so a config-less card answers the captured machine's clock",
    ),
    "O[17:14]": (
        "Full",
        "the CPU at the profile's own clk_sys rate, ungated: position 0 makes pc9821_cpu_throttle's "
        "cpu_ce constant 1, so a config-less card runs the cycle-identical full-speed core the "
        "boot golden and Dhrystone are pinned on",
    ),
    "O[79]": (
        "Fast",
        "not a machine strap but how long the core makes an I/O port access take: Fast, the "
        "shortest wait the bus allows (every class but the 8253 write at the FSM floor), runs "
        "the most software and is the table the boot golden and Dhrystone are pinned on; Xe10, "
        "the measured machine's per-class times (docs/probes/XE10T-XE10.TXT /IO), is the "
        "opt-in for software that times itself by its port accesses ("
        "todo/capture-pending/xe10-io-timing-egc.md: a runtime choice by exception to the compile-time-knob rule)",
    ),
    "O[68]": (
        "25",
        "the MEASURED PC-9821Xe10 port-0x31 byte 0xF3 (docs/probes/MEMSW.TXT `0031=F3`) has "
        "bit 3 clear, which the BIOS's POST CRT-mode call reads as 25 lines (BANK7@0x5952-0x5968; "
        "NP2kai bios/bios.c bios_screeninit `al += (pccore.dipsw[1] & 0x08) >> 3;`), and 25 "
        "lines is SETUP's factory value (record row 2 0x8C, BANK3@0x09F0)",
    ),
    "O[69]": (
        "Initialise",
        "the MEASURED port-0x31 byte 0xF3 has bit 4 SET, the memory-switch init switch at "
        "initialise (MAME pc9801.cpp DSW2 SW2:5 \"Memory Switch Init\"), and the measured "
        "0x871E = 0x3E has bit 5 set (docs/probes/PORTS.TXT:258), SETUP's factory value",
    ),
    "O[102:100]": (
        "Joypad",
        "the first MiSTer controller drives the PC-98 joypad (D-pad and Button 1/2), matching the "
        "hardware before controller presets existed; Keypad, Arrows, Mouse and Remapped remap it "
        "for controller-only play or loaded .kmp remappings",
    ),
    "O[115:114]": (
        "Normal",
        "synthetic mouse cursor speed in Controller=Mouse mode: position 0 matches the core's "
        "default normal step (3 px digital, 1x analog) so a config-less card keeps the existing "
        "Mouse preset speed; Slow (1) and Fast (2) match the .kmp web configurator's mouse_speed",
    ),
    "O[23:22]": (
        "Original",
        "the machine's own raster, unstretched - the picture a real monitor shows",
    ),
    "O[81:80]": (
        "Native 24kHz",
        "the machine's own 24.8 kHz raster on the analog port, as the PC-9821's monitor connector "
        "carries it (pc9821_crtc's SYNC-block raster); doubling or TV conversion is a choice the "
        "user's display makes (MiSTer.ini forced_scandoubler=1 turns the doubler on from Native)",
    ),
    "O[52]": (
        "Black lines",
        "the machine's own picture: with MODE FF1 bit 4 set (OUT 68h,09h) the odd raster of a 200-line mode is black "
        "(undoc98 io_disp.txt 0068h); Doubled is a display preference like NP2kai's skipline",
    ),
    "O[83:82]": (
        "None",
        "the machine draws no scanlines: the darkening is a display effect on the doubled picture",
    ),
    "O[105:104]": (
        "Off",
        "raw 480i passes every source line unchanged, keeping HDMI weave and 15 kHz RGB sharp; "
        "Low ([1,1]/2) and High ([1,2,1]/4) are opt-in vertical deflicker filters for 480i CRTs",
    ),
    "O[109:106]": (
        "0",
        "centred 15 kHz active start (ACT_PX0 = 118, HBP 4.86 us, HFP 2.11 us); signed 2-px "
        "offsets (-12..+16 px) adjust CRT horizontal centring without touching NTSC colourburst "
        "or HSYNC",
    ),
    "O[113:110]": (
        "0",
        "centred 15 kHz VSYNC (VBP 15 field lines); signed field-line offsets (-8..+7, positive "
        "moves the picture down) adjust CRT vertical centring without affecting DE or HDMI framing",
    ),
    "O[46:45]": (
        "Normal",
        "1:1 scaling: the machine's own pixel count, the framework's only neutral option",
    ),
    "O[67]": (
        "CD-ROM",
        "the stock CD-equipped Xe10's layout and NP2kai's default: the hard disk on the first "
        "IDE connector (bank 0) and the CD-ROM on the second (bank 1), so a config-less card "
        "keeps the drive NEC's own CD drivers look for (NECCD.SYS/NECCDD.SYS talk to bank 1's "
        "master only); HDD2 puts a second hard disk there instead",
    ),
    "O[66:64]": (
        "0 dB",
        "not a machine setting but the user's CD-DA level, like the volume wheel on a real CD "
        "drive (the drive's line level against the FM is uncaptured, todo/storage/cdrom-unverified.md): 0 dB is "
        "unity, the level the CD-DA channel shipped at before "
        "the field existed - the clipping that had prompted a -6 dB default was a wrong-rail "
        "clamp in the output FIR (tb_pc9821_audio_out_sat), not a level problem. NP2kai's "
        "default CD-DA level stays a step of the list: davolume 128 of 255 (sdl/ini.c:704, "
        "applied as davolume/255 in cbus/ideio.c:1738-1740), 20*log10(128/255) = -5.99 dB",
    ),
    "O[98:97]": (
        "0 dB",
        "not a machine setting but the user's level for the core's whole output: 0 dB puts the "
        "mix's unity at the 16-bit output word's full scale, so every source at its own 0 dB plays "
        "at unity, as the other levels' 0 dB promise; -6 and -12 dB give a loud mix room below the "
        "output word's one clamp",
    ),
    "O[75:73]": (
        "0 dB",
        "not a machine setting but the user's level for the PC-9801-86 board as a whole: the "
        "board has no volume of its own that the guest does not set (the 86-PCM's 0xA466 and "
        "the YM2608's registers stay the guest's, upstream). 0 dB is unity, the level the board "
        "reached the mix at before the field existed, so a config-less card and a config saved "
        "before the Audio page sound as they did",
    ),
    "O[85]": (
        "On",
        "a Pi that answers on the user port is the synth the owner attached; with none attached "
        "the entries are hidden and the MIDI card follows UART mode alone",
    ),
    "O[88:86]": (
        "0 dB",
        "the Pi's I2S line at unity, as ao486_MiSTer mixes it (ao486.sv `mt32_i2s_l, mt32_i2s_r` "
        "into its volume block)",
    ),
    "O[89]": (
        "Munt",
        "an MT-32 synth: the MPU-PC98II's PC-98 titles write MT-32 / CM-32L data; ao486_MiSTer's "
        "default request (mt32_mode_req 0 = 0xA1)",
    ),
    "O[91:90]": (
        "MT-32 v1",
        "ao486_MiSTer's default Munt ROM request (mt32_rom_req 0)",
    ),
    "O[94:92]": (
        "0",
        "the first SoundFont on the Pi, ao486_MiSTer's default (mt32_sf_req 0)",
    ),
    "O[96:95]": (
        "No",
        "ao486_MiSTer's default for its MT32-pi \"Show Info\" field (status[42:41] position 0): no "
        "popup and no display overlay over the guest's picture",
    ),
    "O[84]": (
        "PC-9801-86",
        "the PC-9821Xe10's own sound board (its SOUND.ROM is in the BIOS dumps, and the "
        "machine's 0xA460 reads the -86 ID 0x40, docs/probes/KIT1-XE10-CFG0.TXT `PORT A460=40 40`), which far more software "
        "drives than the Speak Board (todo/audio/speak-board.md: four titles known to use the latter); the "
        "boot golden and every -86 bench are pinned on it",
    ),
    "O[78:76]": (
        "0 dB",
        "not a machine setting but the user's beeper level, on top of the 0x871E BEEPER VOLUME "
        "ladder the guest sets (NP2kai sound/beepg.c:113-114, linear in the code). 0 dB is "
        "unity, the ladder exactly as it sounded before the field existed",
    ),
    "O[72:71]": (
        "Auto (1M)",
        "docs/dev/policies.md \"Defaults favour running "
        "software\": auto (1M) runs the most software - the drives start as 1 MB drives and "
        "POST also sets up the 640 KB interface, which some 2DD boot disks' IPLs use and which "
        "the fixed 1M leaves unset (BANK7@0x7CAE), so they stay black at 1M. It seeds 0x861E = "
        "0xF7 and 0x00BE reads FB after POST (docs/probes/XE10CFG-XE10-CFGF3.TXT, "
        "FDMODE-XE10-FDMF3.TXT), the behaviour of the earlier FDD mode field's Auto default. "
        "SETUP's factory value and the measured Xe10's is 1M (0x861E = 0x76), position 1",
    ),
    "O[42:40]": (
        "Auto",
        "the MEASURED PC-9821Xe10 memory-switch byte 0xA3FF2 = 0x01 carries nibble 0, and "
        "the authentic BIOS's own boot helper treats that as its `jz` class - keep the mode "
        "the FDC controller reports (BANK7@0x598C-0x5999: `mov bx,0xa000 / mov es,bx / mov "
        "ah,[es:0x3ff2] / and ah,0xF0 / jz`), which is what a config-less card must boot. "
        "The field moved here from O[34:33] when the list grew past three entries (the "
        "2-bit field could not hold seven options and widening in place would have stolen "
        "the (now-removed) Base memory field's bit 35); a saved config stores 0 at these "
        "bits, so an old setting "
        "falls back to this entry - the measured machine - instead of re-mapping to another "
        "one, which is the same shape as an undriven port",
    ),
}


# O[42:40] Boot order: high nibble of memory-switch cell 0xA3FF2. Positions 0..2: BANK7@0x5991-0x59A9,
# NP2kai bios.c:254. Positions 3..6: NP2kai bios1b.c:883-926 (0x60 MO, 0xa0 SASI 1, 0xb0 SASI 2, 0xc0 SCSI);
# the Xe10 bootstrap passes the nibble in AL: BANK7@0x7F7B-0x7FBA, BIOS.ROM@0xF700C-0xF7046, BANK3@0x07E5-0x0841.
# O[72:71] Floppy mode: SETUP item table BANK3@0x20A5 (0 640K, 1 auto (640K), 2 1M, 3 auto (1M)), docs/dev/bios-setup.md;
# the Xe10 holds F7 / 76 / 75 / F4: docs/probes/XE10CFG-XE10-CFGF3/CFG0/CFGF1/CFGF0.TXT.
FLOPPY_MODE: dict[str, int] = {"Auto (1M)": 3, "1M": 2, "Auto (640K)": 1, "640K": 0}

FDD_NIBBLE: dict[str, int] = {
    "Auto": 0x0, "640K": 0x2, "1M": 0x4, "MO": 0x6, "SASI1": 0xa, "SASI2": 0xb, "SCSI": 0xc,
}

def cd_volume_label_code(label: str) -> int | None:
    """'-6 dB' -> 28, '0 dB' -> 31, 'Off' -> 0; None for a label that names no gain step."""
    if label == "Off":
        return 0
    m = re.fullmatch(r"(-?)(\d+) dB", label)
    if not m:
        return None
    n = int(m.group(2))
    if (m.group(1) == "" and n != 0) or n % 2 or n > 60:
        return None
    return 31 - n // 2


DIP_PAGE = 1
DIP_PORTS = ("gdc_clock_5m", "text_lines_20", "msw_keep",
             "floppy_mode", "boot_order_sel")

AUDIO_PAGE = 2
AUDIO_PAGE_TITLE = "Audio"
AUDIO_PORTS = ("snd86_level_code", "beep_level_code", "cd_volume_code", "mt32_level_code")
AUDIO_ORDER = ["O[84]", "O[98:97]", "O[75:73]", "O[78:76]", "O[66:64]?", "O[85]", "O[88:86]", "O[89]", "O[91:90]", "O[94:92]", "O[96:95]"]
# Output level position k selects pc9821_audio_volume's product slice k bits higher: 2^-k, -6.02k dB.
OUT_LEVEL_FIELD = "O[98:97]"
OUT_LEVEL_OPTIONS = ["0 dB", "-6 dB", "-12 dB"]
AUDIO_LABELS = {"O[75:73]": "Board level", "O[78:76]": "Beeper", "O[66:64]": "CD audio", "O[88:86]": "MT32-pi level"}

RETIRED_BITS: dict[int, str] = {
    3: "Enter BIOS setup (hold HELP)",
    **dict.fromkeys(range(28, 32), "Machine, the port 0x00F0 strap"),
    38: "FDD mode, Auto/Fixed (0x00BE bit 2, now part of Floppy mode)",
}

# Main_MiSTer draws a page title as the OSD side stripe, cut at OSDHEIGHT-8 pixels: a 16-row OSD shows at most
# 111 condensed pixels of title.
DIP_PAGE_TITLE = "DIP Switch"
DIP_PAGE_NOTE = "Takes effect at next reset"

problems: list[str] = []


def note(msg: str) -> None:
    problems.append(msg)



def slurp(path: Path) -> str | None:
    """The file's text, or None. A missing file is a failure, never a silent pass."""
    try:
        return path.read_text(errors="replace")
    except OSError:
        return None


def strip_comments(text: str) -> str:
    """Comments removed, newlines kept so a reader's line still means the same line."""
    text = re.sub(r"/\*[\s\S]*?\*/", lambda m: "\n" * m.group(0).count("\n"), text)
    return re.sub(r"//[^\n]*", "", text)



ENTRY = re.compile(r'"([^"]*)"')
BRACKETED = re.compile(r"^([A-Za-z])\[(\d+)(?::(\d+))?\]$")
DIGITS = re.compile(r"^([A-Za-z])(\d+)$")
BARE = re.compile(r"^([A-Za-z]|j[np])$")

PAGE_PREFIX = re.compile(r"^P(\d+)")
MASK_PREFIX = re.compile(r"^(?:[HhDd][0-9A-Za-z])+(?=[A-Za-z])")
PAGE_TAG = re.compile(r"P(\d+)")
# Framework: the `P{n}` tag precedes the option/file letter ("d5P1o2" is right, "P1d5o2" is not; Template.sv "d0P1F1,BIN;").
KIND_LETTERS = "OTRSFIJVH"

# Framework spelling: a bracketed `O[63:61]` is bits 61..63; an unbracketed one is per-digit and a lowercase letter adds 32 (`oDE` = bits 45,46).
BIT_KINDS = "ORT"


class Field:
    def __init__(self, spec: str, kind: str, bits: set[int], width_hi: int | None,
                 label: str, options: list[str], page: int | None = None) -> None:
        self.spec = spec
        self.kind = kind
        self.bits = bits
        self.hi = width_hi
        self.label = label
        self.options = options
        self.page = page

    @property
    def bitspec(self) -> str:
        """The spec without its page tag: what names the STATUS BITS, e.g. `O[32]`."""
        return PAGE_PREFIX.sub("", self.spec, count=1)

    @property
    def is_option(self) -> bool:
        return self.kind.upper() == "O"

    @property
    def name(self) -> str:
        """The field as CONF_STR spells it, which is how the messages name it."""
        return self.spec

    def lo_hi(self) -> tuple[int, int]:
        return min(self.bits), max(self.bits)


CONF_BLOCK = re.compile(r"localparam\s+CONF_STR\s*=\s*\{(.*?)\n[ \t]*\};", re.S)


STRING_PARAM = re.compile(r'^\s*localparam\s+(\w+)\s*=\s*"([^"]*)"\s*;', re.M)
NOT_ENTRIES = {"CONF_STR_HEADER"}


def conf_str_region(text: str) -> str:
    """The CONF_STR literal's own text - the block the framework reads."""
    m = CONF_BLOCK.search(text)
    region = m.group(1) if m else text
    region = strip_comments(region)
    params = {k: v for k, v in STRING_PARAM.findall(strip_comments(text))}

    def splice(mm: re.Match) -> str:
        name = mm.group(1)
        if name in NOT_ENTRIES or name not in params:
            return mm.group(0)
        entries = [e for e in params[name].split(";") if e]
        return "".join(f'"{e};",' for e in entries)

    return re.sub(r"(?m)^\s*([A-Z_][A-Z0-9_]*)\s*,", splice, region)


UNREADABLE_HINT = (
    " Use the bracketed spelling (O[63:61]), the plain digit spelling (O12), a page "
    "definition (P1,Title), a page separator (P1-), or a page tag that comes first "
    "(P1O[63:61]) - a spec this check cannot read is a field it stops covering."
)


def conf_str_fields(text: str) -> tuple[list[Field], list[str], dict[int, str]]:
    """Every bit-naming CONF_STR field, the messages for what it could not read, and pages."""
    fields: list[Field] = []
    unreadable: list[str] = []
    pages: dict[int, str] = {}
    referenced: dict[int, str] = {}
    for m in ENTRY.finditer(text):
        body = m.group(1)
        if "," not in body:
            continue
        spec, rest = body.split(",", 1)
        spec = spec.strip().rstrip(";")
        # Hide/disable prefixes (H/h/D/d + a menu-mask digit) come before the page tag: Main_MiSTer
        # menu.cpp:1101 `while ((p[0] == 'H' || p[0] == 'D' || p[0] == 'h' || p[0] == 'd') && strlen(p) > 2)`.
        spec = MASK_PREFIX.sub("", spec)
        if not spec:
            continue
        parts = [p.strip() for p in rest.split(",")]
        label = parts[0] if parts else ""
        options = parts[1:]

        page: int | None = None
        first_kind = min((spec.index(c) for c in KIND_LETTERS if c in spec), default=None)
        for tag in PAGE_TAG.finditer(spec):
            if first_kind is not None and tag.start() > first_kind:
                unreadable.append(
                    f'CONF_STR entry "{spec}": the P{tag.group(1)} page tag comes AFTER the '
                    f"{spec[first_kind]} field it scopes. The framework reads the tag first, "
                    f"so write P{tag.group(1)}{spec[:tag.start()]}{spec[tag.end():]}"
                )
                break
        pm = PAGE_PREFIX.match(spec)
        if pm:
            page = int(pm.group(1))
            spec = spec[pm.end():]
            if page < 1:
                unreadable.append(
                    f'CONF_STR entry "{spec}": page 0 is the ROOT menu, not a sub-page, so '
                    "a field tagged P0 would be filed under a page the framework never "
                    "opens. Drop the tag to leave the entry in the root menu"
                )
                continue
            if not spec:
                if not label:
                    unreadable.append(
                        f'"P{page}" declares sub-page {page} with no title, so the '
                        f"framework has nothing to name it: use P{page},Title"
                    )
                    continue
                pages[page] = label
                continue
            if spec == "-":
                referenced[page] = label
                continue

        km = re.match(r"^([A-Za-z])", spec)
        if km and km.group(1).upper() not in BIT_KINDS and (BRACKETED.match(spec) or DIGITS.match(spec)):
            continue
        bm = BRACKETED.match(spec)
        if bm:
            kind = bm.group(1)
            hi = int(bm.group(2))
            lo = int(bm.group(3)) if bm.group(3) else hi
            fields.append(Field(spec, kind, set(range(min(hi, lo), max(hi, lo) + 1)),
                                max(hi, lo), label, options, page))
        elif (dm := DIGITS.match(spec)):
            kind = dm.group(1)
            offset = 32 if kind.islower() else 0
            bits = {int(d) + offset for d in dm.group(2)}
            fields.append(Field(spec, kind, bits, max(bits), label, options, page))
        elif BARE.match(spec):
            continue
        else:
            unreadable.append(
                f'CONF_STR entry "{(("P%d" % page) if page else "") + spec},..." names '
                "status bits, a page, or a page tag in a form this check cannot read, so "
                "its field would be covered by nothing." + UNREADABLE_HINT
            )
        if page is not None:
            referenced[page] = label

    for number, _label in referenced.items():
        if number not in pages:
            unreadable.append(
                f"CONF_STR: a field or separator is tagged onto sub-page {number}, but no "
                f'"P{number},Title;" entry declares that page, so its contents would be '
                "filed under a sub-page the user never sees"
            )
    for number, title in pages.items():
        if number not in referenced:
            unreadable.append(
                f'CONF_STR: sub-page {number} ("{title.strip(chr(59))}") is declared but '
                "nothing is filed under it, so the user gets an empty sub-page"
            )
    return fields, unreadable, pages


def status_reads(text: str) -> list[tuple[set[int], str, str | None]]:
    """Every `status[...]` read in comment-stripped RTL."""
    out: list[tuple[set[int], str, str | None]] = []
    for m in re.finditer(r"status\[(\d+)(?:\s*:\s*(\d+))?\]", text):
        hi = int(m.group(1))
        lo = int(m.group(2)) if m.group(2) else hi
        line_start = text.rfind("\n", 0, m.start()) + 1
        prefix = text[line_start:m.start()]
        pm = re.search(r"\.\s*([A-Za-z_]\w*)\s*\(\s*$", prefix)
        out.append((set(range(min(hi, lo), max(hi, lo) + 1)), prefix.strip(),
                    pm.group(1) if pm else None))
    return out


def osd_status_reads(osd_code: str) -> list[tuple[set[int], str, str | None]]:
    """Every `status[...]` decode in pc9821_osd.sv mapped to the output port it drives."""
    out: list[tuple[set[int], str, str | None]] = []
    for m in re.finditer(r"\bassign\s+([A-Za-z_]\w*)\s*=\s*([^;]+);", osd_code):
        port, rhs = m.group(1), m.group(2)
        for sm in re.finditer(r"status\[(\d+)(?:\s*:\s*(\d+))?\]", rhs):
            hi = int(sm.group(1))
            lo = int(sm.group(2)) if sm.group(2) else hi
            out.append((set(range(min(hi, lo), max(hi, lo) + 1)),
                        f"assign {port} = {rhs.strip()}", port))
    for m in re.finditer(r"\bcase\s*\(\s*status\[(\d+)(?:\s*:\s*(\d+))?\]\s*\)(.*?)\bendcase\b",
                         osd_code, re.S):
        hi = int(m.group(1))
        lo = int(m.group(2)) if m.group(2) else hi
        lhs = re.search(r":\s*([A-Za-z_]\w*)\s*=", m.group(3))
        port = lhs.group(1) if lhs else None
        out.append((set(range(min(hi, lo), max(hi, lo) + 1)),
                    f"case (status[{hi}:{lo}])" if m.group(2) else f"case (status[{hi}])",
                    port))
    return out


def osd_instance_wiring(top_code: str) -> tuple[bool, dict[str, str], tuple[int, int] | None]:
    """Parse pc9821_osd's instance in z486_mister.sv: (has_status_conn, {port: expr}, span)."""
    m = re.search(r"\bpc9821_osd\b(?:\s*#\s*\([^;]*?\))?\s+[A-Za-z_]\w*\s*\(", top_code, re.S)
    if not m:
        return False, {}, None
    open_p = m.end() - 1
    close_p = match_paren(top_code, open_p)
    body = top_code[open_p + 1:close_p]
    wiring: dict[str, str] = {}
    i = 0
    while i < len(body):
        pm = re.search(r"\.\s*([A-Za-z_]\w*)\s*\(", body[i:])
        if not pm:
            break
        port = pm.group(1)
        po = i + pm.end() - 1
        pc = match_paren(body, po)
        wiring[port] = body[po + 1:pc].strip()
        i = pc + 1
    has_status = wiring.get("status") == "status"
    return has_status, wiring, (m.start(), close_p + 1)


def top_net_uses(top_code: str, osd_span: tuple[int, int] | None, net: str) -> tuple[bool, list[tuple[str, str]]]:
    """Whether `net` is read in z486_mister.sv outside u_osd and wire decls, plus [(mod, port)] bindings."""
    without_osd = (top_code[:osd_span[0]] + " " * (osd_span[1] - osd_span[0]) + top_code[osd_span[1]:]
                   if osd_span else top_code)
    # Strip plain `wire [..] net;` / `wire [..] a, net, b;` declarations (no `=`).
    no_decls = re.sub(r"\bwire\b[^;=]*;", "", without_osd)
    used = re.search(r"(?<![.\w])" + re.escape(net) + r"(?!\w)", no_decls) is not None
    # Collect submodule port connections `.child_port( ... net ... )` with enclosing module name.
    bindings: list[tuple[str, str]] = []
    reserved = {"module", "if", "else", "case", "for", "while", "always", "assign",
                "function", "task", "generate", "begin", "pc9821_osd", "input", "output",
                "inout", "wire", "reg", "logic", "localparam", "parameter"}
    for m in re.finditer(r"\b([A-Za-z_]\w*)\b", without_osd):
        mod = m.group(1)
        if mod in reserved:
            continue
        k = m.end()
        while k < len(without_osd) and without_osd[k] in " \t\r\n":
            k += 1
        if k < len(without_osd) and without_osd[k] == "#":
            k += 1
            while k < len(without_osd) and without_osd[k] in " \t\r\n":
                k += 1
            if k >= len(without_osd) or without_osd[k] != "(":
                continue
            k = match_paren(without_osd, k) + 1
            while k < len(without_osd) and without_osd[k] in " \t\r\n":
                k += 1
        im = re.match(r"([A-Za-z_]\w*)\s*\(", without_osd[k:])
        if not im or im.group(1) in reserved:
            continue
        open_p = k + im.end() - 1
        close_p = match_paren(without_osd, open_p)
        body = without_osd[open_p + 1:close_p]
        if "." not in body or net not in body:
            continue
        j = 0
        while j < len(body):
            pm = re.search(r"\.\s*([A-Za-z_]\w*)\s*\(", body[j:])
            if not pm:
                break
            cport = pm.group(1)
            po = j + pm.end() - 1
            pc = match_paren(body, po)
            expr = body[po + 1:pc]
            if re.search(r"(?<![.\w])" + re.escape(net) + r"(?!\w)", expr):
                bindings.append((mod, cport))
            j = pc + 1
    return used, bindings


def module_reads_port(mod: str, port: str, sources: list[tuple[str, str]]) -> bool | None:
    """True if `mod` declares `port` and reads it in its body, False if it ignores it, None if mod not found."""
    decl_pat = re.compile(r"\b" + re.escape(port) + r"\b")
    use_pat = re.compile(r"(?<![.\w])" + re.escape(port) + r"(?!\w)")
    for _path, text in sources:
        if mod not in text:
            continue
        for name, ports, body in module_bodies(strip_comments(text)):
            if name != mod:
                continue
            if not decl_pat.search(ports):
                continue
            return use_pat.search(body) is not None
    return None



def match_paren(text: str, open_paren: int) -> int:
    """The index of the `)` that closes the `(` at open_paren, or len(text)."""
    depth = 0
    i = open_paren
    while i < len(text):
        if text[i] == "(":
            depth += 1
        elif text[i] == ")":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return len(text)


def module_bodies(text: str) -> list[tuple[str, str, str]]:
    """(name, port-list text, body text) for every module in a file."""
    out: list[tuple[str, str, str]] = []
    for m in re.finditer(r"\bmodule\s+(\w+)", text):
        i = m.end()
        hash_pos = text.find("#", i)
        open_paren = text.find("(", i)
        if open_paren < 0:
            continue
        if 0 <= hash_pos < open_paren:
            open_paren = text.find("(", match_paren(text, open_paren) + 1)
            if open_paren < 0:
                continue
        close = match_paren(text, open_paren)
        endmodule = text.find("endmodule", close)
        body_end = endmodule if endmodule > 0 else len(text)
        out.append((m.group(1), text[open_paren:close + 1], text[close + 1:body_end]))
    return out


def rtl_sources() -> list[tuple[str, str]]:
    """Every RTL file this check can follow a port into: (path, text)."""
    out: list[tuple[str, str]] = []
    for directory in RTL_DIRS:
        if not directory.is_dir():
            continue
        for path in sorted(directory.rglob("*.sv")):
            text = slurp(path)
            if text is not None:
                out.append((str(path), text))
    return out


def port_consumers(port: str, sources: list[tuple[str, str]]) -> list[str]:
    """The modules that both declare `port` and read it in their body."""
    found: list[str] = []
    pat = re.compile(r"\b" + re.escape(port) + r"\b")
    for _path, text in sources:
        if port not in text:
            continue
        for name, ports, body in module_bodies(strip_comments(text)):
            if pat.search(ports) and pat.search(body):
                found.append(name)
    return found



def check(top_text: str, osd_text: str, ram_cfg_text: str,
          sources: list[tuple[str, str]], crtc_text: str = "",
          iobus_text: str = "") -> dict[str, str]:
    """Run every check against the three texts; return the PASS summary lines."""
    summary: dict[str, str] = {}
    top_code = strip_comments(top_text)
    osd_code = strip_comments(osd_text)
    has_osd_status, osd_wiring, osd_span = osd_instance_wiring(top_code)
    if not has_osd_status:
        note("z486_mister.sv does not connect pc9821_osd's `.status(status)` port")
    top_raw_reads = status_reads(top_code)
    if top_raw_reads:
        note(f"z486_mister.sv reads raw status[...] directly ({len(top_raw_reads)} slice(s)); "
             "all status[] decoding must be centralized in pc9821_osd.sv")
    reads = osd_status_reads(osd_code)
    read_bits: set[int] = set()
    for bits, _prefix, _port in reads:
        read_bits |= bits

    conf_text = conf_str_region(top_text)
    fields, unreadable, pages = conf_str_fields(conf_text)
    for message in unreadable:
        note(message)
    option_fields = [f for f in fields if f.is_option]
    action_fields = [f for f in fields if not f.is_option]

    if not option_fields:
        note("z486_mister.sv declares no O[...] option field at all")

    for f in fields:
        width = len(f.bits)
        if len(f.options) > 2 ** width:
            note(
                f"{f.spec} ({f.label}) is {width} bit(s), so it can select at most "
                f"{2 ** width} option(s), but its CONF_STR entry offers {len(f.options)}"
            )

    for f in option_fields:
        if not f.label:
            note(f"{f.spec} has no label in CONF_STR")
        missing = sorted(f.bits - read_bits)
        if missing:
            note(
                f"{f.spec} ({f.label}) is declared in CONF_STR but pc9821_osd.sv reads "
                f"nothing at status{missing}: the field is wired to nothing, so the "
                "user can select an option that does nothing"
            )
        for bits, prefix, osd_port in reads:
            if osd_port is None or not (bits & f.bits):
                continue
            net = osd_wiring.get(osd_port, "")
            if not net:
                note(
                    f"{f.spec} ({f.label}) decodes to pc9821_osd.`{osd_port}` (`{prefix}`), "
                    f"but z486_mister.sv leaves `.{osd_port}` unconnected"
                )
                continue
            used, bindings = top_net_uses(top_code, osd_span, net)
            if not used:
                note(
                    f"{f.spec} ({f.label}) reaches pc9821_osd.`{osd_port}` -> `{net}`, "
                    "which is never read in z486_mister.sv"
                )
                continue
            for mod, cport in bindings:
                r = module_reads_port(mod, cport, sources)
                if r is False:
                    note(
                        f"{f.spec} ({f.label}) reaches `{mod}.{cport}` via `{net}`, "
                        f"and `{mod}` never reads `{cport}` in its body"
                    )

    for f in fields:
        for bit in sorted(f.bits & set(RETIRED_BITS)):
            note(
                f"{f.spec} ({f.label}) declares status[{bit}], which carried "
                f"\"{RETIRED_BITS[bit]}\": a saved config may still hold the old field's "
                "value there, so the bit stays unused"
            )

    for i, a in enumerate(option_fields):
        for b in option_fields[i + 1:]:
            shared = sorted(a.bits & b.bits)
            if shared:
                note(
                    f"CONF_STR fields {a.spec} ({a.label}) and {b.spec} ({b.label}) "
                    f"share status{shared}: one option write moves the other field, and "
                    "which one the user selected stops meaning anything"
                )
    for a in option_fields:
        for b in action_fields:
            shared = sorted(a.bits & b.bits)
            if shared:
                note(
                    f"CONF_STR option field {a.spec} ({a.label}) shares status{shared} "
                    f"with the action field {b.spec} ({b.label}): an action pulse would "
                    "be read as a stored option value"
                )

    default_summary: list[str] = []
    for f in option_fields:
        entry = FIELD_DEFAULT.get(f.bitspec)
        if entry is None:
            note(
                f"{f.bitspec} ({f.label}) has no default in FIELD_DEFAULT: position 0 is "
                "what a card with no config file passes, so its machine value has to be "
                "stated with its reference before this gate can cover the field"
            )
            continue
        want, why = entry
        if not f.options:
            note(f"{f.spec} ({f.label}) offers no options, so position 0 is undefined")
            continue
        if f.options[0].strip() != want:
            note(
                f"{f.spec} ({f.label}) position 0 is {f.options[0]!r}, want {want!r} "
                f"({why})"
            )
        if len(f.options) < 2:
            note(f"{f.spec} ({f.label}) offers {len(f.options)} option(s), so it cannot "
                 "be selected at all")
        default_summary.append(f"{f.spec} = {f.options[0]}")
    summary["defaults"] = ", ".join(default_summary)

    dip_members: list[str] = []
    for bits, _prefix, port in reads:
        if port is None or port not in DIP_PORTS:
            continue
        for f in fields:
            if not (bits & f.bits):
                continue
            dip_members.append(f.spec)
            if f.page != DIP_PAGE:
                note(
                    f"{f.spec} ({f.label}) is wired to the DIP sub-page's `{port}` port but "
                    f"is filed in {'the root menu' if f.page is None else f'P{f.page}'}: the "
                    f"menu's contract is that all DIP/configuration handling lives in the "
                    f"P{DIP_PAGE} sub-page"
                )
    summary["dip"] = ", ".join(sorted(set(dip_members))) if dip_members else "(none)"

    title = pages.get(DIP_PAGE, "").rstrip(";").strip()
    if title != DIP_PAGE_TITLE:
        note(f"the P{DIP_PAGE} page is titled {title!r}, want {DIP_PAGE_TITLE!r}: "
             "the page's side-stripe title shows at most ~111 condensed pixels (a longer one is "
             "cut off on a card), so the reset warning lives in the page's note row instead")
    page_entries = [m.group(1) for m in ENTRY.finditer(conf_text)
                    if (pm := PAGE_PREFIX.match(m.group(1))) and int(pm.group(1)) == DIP_PAGE
                    and m.group(1)[pm.end():pm.end() + 1] != ","]
    first = page_entries[0].rstrip(";").strip() if page_entries else ""
    want_note = f"P{DIP_PAGE}-,{DIP_PAGE_NOTE}"
    if first != want_note:
        note(f"the P{DIP_PAGE} page's first row is {first!r}, want {want_note!r}: every field "
             "on it applies only at the next reset, and the note row is where the user sees that")
    summary["labels"] = f"P{DIP_PAGE} {title!r} note {DIP_PAGE_NOTE!r}"

    def switch_table(name: str) -> tuple[dict[int, int], int | None]:
        """{position: code} from pc9821_text_mem.sv's `<name>` case arms, plus the default's code."""
        arms = {int(m.group(1)): int(m.group(2)) for m in re.finditer(
            r"\d+'d(\d+):\s*" + name + r"\s*=\s*\d+'d(\d+);", crtc_text)}
        dm = re.search(r"default:\s*" + name + r"\s*=\s*\d+'d(\d+);", crtc_text)
        return arms, (int(dm.group(1)) if dm else None)

    def field_width(bitspec: str) -> int | None:
        for f in fields:
            if f.bitspec == bitspec:
                return len(f.bits)
        return None

    fdd_options = conf_str_options(conf_text, "O[42:40]")
    fdd_summary = "?"
    if fdd_options is None:
        note("z486_mister.sv has no CONF_STR entry for O[42:40] (Boot order)")
    else:
        arms, dflt = switch_table("msw_fdd_nib")
        width = field_width("O[42:40]")
        if not arms:
            note("pc9821_text_mem.sv has no 'msw_fdd_nib = N'dM' case arms")
        elif width is not None and len(arms) > 2 ** width:
            note(f"pc9821_text_mem.sv maps {len(arms)} FDD positions, more than the field's "
                 f"{2 ** width}")
        elif dflt is None:
            note("pc9821_text_mem.sv's msw_fdd_nib has no `default:` arm, so a position the "
                 "CONF_STR list does not offer maps to nothing")
        else:
            measured = FDD_NIBBLE.get(fdd_options[0].strip())
            for pos, word in enumerate(fdd_options):
                code = arms.get(pos, dflt)
                want = FDD_NIBBLE.get(word.strip())
                if want is None:
                    note(
                        f'Boot order position {pos}: option "{word}" is not one of the named '
                        f"values {sorted(FDD_NIBBLE)} - positions 0-2 are the classes the "
                        "authentic BIOS's boot helper distinguishes (BANK7@0x599B/0x59A0 "
                        "compares 0x20/0x40, `jz`/`jnz` keeps otherwise) and 3-6 are NP2kai "
                        "bios1b.c:883-926's boot-device codes (0x60/0xa0/0xb0/0xc0), so any "
                        "other label would encode a switch position no reference names"
                    )
                elif code != want:
                    note(
                        f'Boot order position {pos}: the CONF_STR list in z486_mister.sv says '
                        f'"{word}" (nibble 0x{want:x}), but pc9821_text_mem.sv maps that position '
                        f"to 0x{code:x} - the position->code table and the label have drifted "
                        "apart, and the code is what the BIOS reads out of 0xA3FF2"
                    )
            if measured is not None and dflt != measured:
                note(
                    f"pc9821_text_mem.sv's msw_fdd_nib `default:` arm is {dflt}, want "
                    f"{measured} (the measured nibble, entry 0): a position the list does not "
                    "offer must describe the captured machine, not another one"
                )
            for pos in range(2 ** width if width else 0):
                if pos < len(fdd_options) or pos not in arms or measured is None:
                    continue
                if arms[pos] != measured:
                    note(
                        f"Boot order position {pos} is not offered by the CONF_STR list but "
                        f"pc9821_text_mem.sv maps it to nibble 0x{arms[pos]:x}, want the measured "
                        f"0x{measured:x}"
                    )
            fdd_summary = ", ".join(f"{w}->0x{arms.get(p, dflt):x}"
                                    for p, w in enumerate(fdd_options))
    summary["fdd"] = fdd_summary

    fm_options = conf_str_options(conf_text, "O[72:71]")
    fm_summary = "?"
    if fm_options is None:
        note("z486_mister.sv has no CONF_STR entry for O[72:71] (Floppy mode)")
    else:
        arms = {int(m.group(1)): int(m.group(2)) for m in re.finditer(
            r"2'd(\d):\s*fdmode_setup\s*=\s*2'd(\d);", iobus_text)}
        dm = re.search(r"default:\s*fdmode_setup\s*=\s*2'd(\d);", iobus_text)
        if dm:
            for pos in range(4):
                arms.setdefault(pos, int(dm.group(1)))
        if len(fm_options) != 4:
            note(f"O[72:71] (Floppy mode) offers {len(fm_options)} options, want SETUP's four")
        if sorted(arms) != [0, 1, 2, 3]:
            note("pc9821_iobus_store.sv has no complete `2'dN: fdmode_setup = 2'dM;` table "
                 "(with a `default:`)")
        else:
            for pos, word in enumerate(fm_options):
                want = FLOPPY_MODE.get(word.strip())
                if want is None:
                    note(f'Floppy mode position {pos}: option "{word}" is not one of SETUP\'s '
                         f"items {sorted(FLOPPY_MODE)}")
                elif arms[pos] != want:
                    note(f'Floppy mode position {pos}: the CONF_STR list says "{word}" (SETUP '
                         f"value {want}), but pc9821_iobus_store.sv maps that position to {arms[pos]}"
                         " - the 0x861E bits the firmware reads")
            fm_summary = ", ".join(f"{w}->{arms[p]}" for p, w in enumerate(fm_options))
    summary["floppy"] = fm_summary

    audio_members: list[str] = []
    for bits, _prefix, port in reads:
        if port is None or port not in AUDIO_PORTS:
            continue
        for f in fields:
            if not (bits & f.bits):
                continue
            audio_members.append(f.bitspec)
            if f.page != AUDIO_PAGE:
                note(f"{f.spec} ({f.label}) is wired to the Audio page's `{port}` port but is "
                     f"filed in {'the root menu' if f.page is None else f'P{f.page}'}: every "
                     f"audio level lives on the P{AUDIO_PAGE} {AUDIO_PAGE_TITLE!r} page")
    atitle = pages.get(AUDIO_PAGE, "").rstrip(";").strip()
    if atitle != AUDIO_PAGE_TITLE:
        note(f"the P{AUDIO_PAGE} page is titled {atitle!r}, want {AUDIO_PAGE_TITLE!r}")
    on_page = [f.bitspec for f in fields if f.page == AUDIO_PAGE]
    present = set(on_page)
    want_order = [e.rstrip("?") for e in AUDIO_ORDER
                  if not e.endswith("?") or e.rstrip("?") in present]
    if on_page != want_order:
        note(f"the P{AUDIO_PAGE} {AUDIO_PAGE_TITLE!r} page holds {on_page}, want {want_order} "
             "(the page's order: the sound board and its level, Beeper, then CD audio with the CD "
             "drive's player)")
    ol = conf_str_options(conf_text, OUT_LEVEL_FIELD)
    if ol is None:
        note(f"z486_mister.sv has no CONF_STR entry for {OUT_LEVEL_FIELD} (Output level)")
    elif [o.strip().rstrip(";").strip() for o in ol] != OUT_LEVEL_OPTIONS:
        note(f"{OUT_LEVEL_FIELD} (Output level) offers {ol}, want {OUT_LEVEL_OPTIONS}: position k is "
             "the 2^-k step pc9821_audio_volume's out_level selects")
    out_level_net = osd_wiring.get("out_level", "")
    out_level_ok = (
        re.search(r"\bassign\s+out_level\s*=\s*status\[98:97\]\s*;", osd_code) is not None
        and bool(out_level_net)
        and re.search(
            r"\bpc9821_audio_mix\s+u_audio_mix\s*\((?:(?!\);).)*?\.out_level\s*\(\s*"
            + re.escape(out_level_net) + r"\s*\)",
            top_code, re.S,
        ) is not None
    )
    if not out_level_ok:
        note(f"pc9821_audio_mix's out_level is not wired to status[98:97] via pc9821_osd ({OUT_LEVEL_FIELD})")
    arms = {int(m.group(1)): int(m.group(2)) for m in re.finditer(
        r"3'd(\d):\s*level_code\s*=\s*5'd(\d+);", osd_text)}
    dm = re.search(r"default:\s*level_code\s*=\s*5'd(\d+);", osd_text)
    dflt = int(dm.group(1)) if dm else None
    if not arms or dflt is None:
        note("pc9821_osd.sv has no `3'dN: level_code = 5'dM;` arms with a `default:`")
    audio_summary: list[str] = []
    for f in fields:
        if f.page != AUDIO_PAGE or f.bitspec not in AUDIO_LABELS:
            continue
        name = AUDIO_LABELS[f.bitspec]
        if f.label != name:
            note(f"{f.spec} is labelled {f.label!r}, want {name!r}")
        opts = [o.strip().rstrip(";").strip() for o in f.options]
        if len(opts) != 8:
            note(f"{f.spec} ({f.label}) offers {len(opts)} options, want all 8 positions of "
                 "the 3-bit field labelled")
        if arms and dflt is not None:
            for pos, word in enumerate(opts):
                want = cd_volume_label_code(word)
                code = arms.get(pos, dflt)
                if want is None:
                    note(f'{f.label} position {pos}: option "{word}" names no gain step '
                         "(want \"Off\" or \"-N dB\" with N even, 0..60)")
                elif code != want:
                    note(f'{f.label} position {pos}: the CONF_STR list says "{word}" '
                         f"(gain code {want}), but pc9821_osd.sv maps that position to {code}")
            audio_summary.append(f"{f.label}: " + ", ".join(
                f"{w}->{arms.get(p, dflt)}" for p, w in enumerate(opts)))
    summary["audio"] = (f"P{AUDIO_PAGE} {atitle!r} " + "; ".join(audio_summary)
                        + f" (wired: {', '.join(audio_members) or 'none'})")

    drives_summary = check_drives(conf_text, top_code, fields)
    summary["drives"] = drives_summary

    summary["layout"] = check_layout(conf_text)

    summary["mount_exts"] = check_mount_exts(conf_text)

    page_summary: list[str] = []
    for number in sorted(pages):
        members = [f for f in fields if f.page == number]
        page_summary.append(
            f"P{number} {pages[number]!r}: " + ", ".join(f.spec for f in members)
        )
    root = [f.spec for f in fields if f.page is None]
    summary["pages"] = "; ".join(page_summary) if page_summary else "(none)"
    summary["root"] = ", ".join(root)

    ram_options = conf_str_options(conf_text, "O[63:61]")

    if ram_options is None:
        note("z486_mister.sv has no CONF_STR entry for O[63:61] (RAM Size)")

    pos_to_code: dict[int, int] = {}
    for m in re.finditer(r"3'd(\d):\s*ram_size_code\s*=\s*3'd(\d);", osd_text):
        pos_to_code[int(m.group(1))] = int(m.group(2))

    default_m = re.search(r"default:\s*ram_size_code\s*=\s*3'd(\d);", osd_text)
    if default_m:
        uncovered = [p for p in range(8) if p not in pos_to_code]
        if len(uncovered) == 1:
            pos_to_code[uncovered[0]] = int(default_m.group(1))
        elif len(uncovered) > 1:
            note(
                "pc9821_osd.sv leaves positions "
                f"{uncovered} to a single `default` arm, so one width of osd_ram_size "
                "cannot be told from another"
            )

    if not pos_to_code:
        note("pc9821_osd.sv has no 'ram_size_code = 3'dN' case arms")
    if set(pos_to_code) != set(range(8)) and pos_to_code:
        note(f"pc9821_osd.sv maps {sorted(pos_to_code)}, want positions 0..7")


    code_to_bytes: dict[int, int] = {}
    for m in re.finditer(
        r"3'd(\d):\s*(?:guest_ram_bytes|size_code_bytes)\s*=\s*32'h([0-9a-fA-F_]+)\s*;",
        ram_cfg_text,
    ):
        code_to_bytes[int(m.group(1))] = int(m.group(2).replace("_", ""), 16)

    if not code_to_bytes:
        note("pc9821_ram_cfg.sv has no 'guest_ram_bytes/size_code_bytes = 32'h...' case arms")
    if set(code_to_bytes) != set(range(8)) and code_to_bytes:
        note(f"pc9821_ram_cfg.sv maps {sorted(code_to_bytes)}, want codes 0..7")

    if ram_options is not None and pos_to_code and code_to_bytes:
        if len(ram_options) != len(pos_to_code):
            note(
                f"CONF_STR offers {len(ram_options)} RAM sizes but the module maps "
                f"{len(pos_to_code)} positions"
            )
        else:
            for pos, word in enumerate(ram_options):
                want_mib = mib_of(word)
                if want_mib is None:
                    note(f'RAM Size position {pos}: option "{word}" is not a size label')
                    continue
                code = pos_to_code.get(pos)
                if code is None:
                    note(f"RAM Size position {pos} has no mapping in pc9821_osd.sv")
                    continue
                got = code_to_bytes.get(code)
                if got is None:
                    note(f"pc9821_ram_cfg.sv has no entry for size code {code}")
                    continue
                want = want_mib << 20
                if got != want:
                    note(
                        f'RAM Size position {pos}: the CONF_STR list in z486_mister.sv says '
                        f'"{word}" ({want_mib} MiB), but the position maps to size code {code} '
                        f"in pc9821_osd.sv and pc9821_ram_cfg.sv says that code is "
                        f"{got >> 20} MiB ({got} bytes)"
                    )

        if ram_options:
            default0 = mib_of(ram_options[0])
            if default0 == 1:
                note(
                    "RAM Size position 0 is 1M: a card with no config file boots a 1 MB "
                    "guest, which cannot run the Xe10 BIOS at all (the card "
                    "freezes)"
                )
            elif default0 != 16:
                note(f"RAM Size position 0 is {ram_options[0]}, want 16M (the project's default)")

    summary["ram"] = ", ".join(ram_options) if ram_options else "?"
    summary["mapping"] = (
        f"{len(pos_to_code)} positions -> size codes, each label's size == "
        "pc9821_ram_cfg.sv's bytes for that code"
    )
    summary["speed"] = check_cpu_speed(conf_text, top_code, osd_code, osd_wiring, sources)
    summary["fields"] = ", ".join(f"{f.spec} {f.label}" for f in option_fields)
    summary["actions"] = ", ".join(
        f"{f.spec} {f.label}" for f in action_fields if f.options or f.label
    )
    return summary


THROTTLE_ARM = re.compile(r"4'd(\d+)\s*:\s*rate_khz\s*=\s*(\d+)\s*;")
SPEED_LABEL = re.compile(r"^(\d+(?:\.\d+)?) MHz$")


def check_cpu_speed(conf_text: str, top_code: str, osd_code: str,
                    osd_wiring: dict[str, str], sources: list[tuple[str, str]]) -> str:
    """The CPU Speed labels against pc9821_cpu_throttle's rate table; return the summary line."""
    wire = re.search(r"\bassign\s+cpu_speed_sel\s*=\s*status\[(\d+)\s*:\s*(\d+)\]\s*;", osd_code)
    if not wire:
        note("pc9821_osd.sv does not decode cpu_speed_sel from a status[hi:lo] field")
        return "?"
    speed_net = osd_wiring.get("cpu_speed_sel", "")
    core_ok = bool(speed_net) and re.search(
        r"\bpc9821_system\b(?:\s*#\s*\([^;]*?\))?\s+core\s*\((?:(?!\);).)*?\.cpu_speed_sel\s*\(\s*"
        + re.escape(speed_net) + r"\s*\)",
        top_code, re.S,
    ) is not None
    if not core_ok:
        note("z486_mister.sv does not connect pc9821_osd.cpu_speed_sel to core.cpu_speed_sel")
        return "?"
    field = f"O[{wire.group(1)}:{wire.group(2)}]"
    options = conf_str_options(conf_text, field)
    if options is None:
        note(f"z486_mister.sv wires .cpu_speed_sel to {field} but CONF_STR has no entry for it")
        return "?"
    throttle = next((text for path, text in sources if path == str(THROTTLE)), None)
    if throttle is None:
        note(f"cannot read {THROTTLE.relative_to(ROOT)}: the CPU Speed labels have no rate table")
        return "?"
    arms = {int(pos): int(khz) for pos, khz in THROTTLE_ARM.findall(strip_comments(throttle))}
    if not arms:
        note("pc9821_cpu_throttle.sv's rate_khz() has no `4'dN: rate_khz = K;` arm this check can read")
        return "?"
    if options[0] != "Full":
        note(f'CPU Speed position 0 is "{options[0]}"; it must be Full (rate_khz 0, cpu_ce '
             "constant 1)")
    if 0 in arms:
        note("pc9821_cpu_throttle.sv gives position 0 a rate; position 0 must be full speed")
    for pos, label in enumerate(options[1:], start=1):
        m = SPEED_LABEL.match(label)
        if not m:
            note(f'CPU Speed position {pos} label "{label}" is not a plain "<rate> MHz"')
            continue
        khz = round(float(m.group(1)) * 1000)
        if pos not in arms:
            note(f'CPU Speed position {pos} "{label}" has no rate_khz arm: it would run at '
                 "full speed")
        elif arms[pos] != khz:
            note(f'CPU Speed position {pos} is labelled "{label}" but pc9821_cpu_throttle runs it at '
                 f"{arms[pos]} kHz")
    for pos in sorted(arms):
        if pos >= len(options):
            note(f"pc9821_cpu_throttle.sv's rate_khz arm {pos} ({arms[pos]} kHz) has no CPU Speed label")
    return f"{field} ({len(options)} positions, every label == rate_khz)"


MENU_ENTRY = re.compile(r'"([^"]*)"')


def check_drives(conf_text: str, top_code: str, fields: list[Field]) -> str:
    """Check 8's Mount half (the module docstring's list); return its summary line."""
    mounts: dict[str, int] = {}
    for m in MENU_ENTRY.finditer(conf_text):
        body = m.group(1).rstrip(";")
        parts = [p.strip() for p in body.split(",")]
        sm = re.fullmatch(r"S(\d+)", parts[0])
        if sm and len(parts) >= 3:
            label = parts[2]
            if not label.startswith("Mount "):
                note(f'CONF_STR image slot "{body}": its label must be "Mount <drive>" (the '
                     "project's OSD layout)")
                continue
            drive = label[len("Mount "):].strip()
            if drive in mounts:
                note(f'CONF_STR offers "Mount {drive}" twice (slots {mounts[drive]} and '
                     f"{sm.group(1)})")
            mounts[drive] = int(sm.group(1))
    for f in fields:
        label = f.label.rstrip(";").strip()
        if f.kind in "TR" and label.startswith("Eject"):
            note(f'CONF_STR offers "{label}" ({f.spec}): Main_MiSTer keeps the image\'s name on the '
                 "Mount line after a trigger in the core; a slot is unmounted from its file list")
    if not re.search(r"\.eject_req\s*\(\s*\{HPS_VDNUM\{1'b0\}\}\s*\)", top_code):
        note("z486_mister.sv drives pc9821_mount_eject's eject_req: no OSD entry requests an eject")
    by_slot = sorted(mounts.items(), key=lambda kv: kv[1])
    return ", ".join(f"S{slot} {d}" for d, slot in by_slot)


ROOT_LAYOUT: list[list[str]] = [
    ["F0"],
    ["S0", "S3", "S4?", "S1", "S2"],
    ["O[67]?", "O[63:61]", "O[17:14]", "O[79]", "O[102:100]", "O[115:114]", "F1", "T[103]"],
    ["P1", "P2"],
    ["O[23:22]", "O[46:45]", "O[81:80]?", "O[83:82]?", "O[105:104]?", "O[109:106]?", "O[113:110]?", "O[52]"],
    ["T[0]", "R[0]", "J", "V"],
]


MOUNT_EXTS: dict[str, str] = {
    "S0": "IMGHDIVHD",
    "S3": "IMGHDIVHD",
    "S1": "D?8?8D?D?XDF",
    "S2": "D?8?8D?D?XDF",
    "S4": "ISOPCDBIN",
}
# The extensions each drive's loader reads by content (docs/user/images.md, Formats), and names its
# browser must not list because the drive cannot read them (NFD: converted by tools/images/fdconv.py).
FLOPPY_READS = ("D88", "D98", "88D", "98D", "HDM", "FDD", "FDI", "XDF")
FLOPPY_HIDES = ("NFD",)
MOUNT_READS: dict[str, tuple[str, ...]] = {
    "S0": ("IMG", "HDI", "VHD"),
    "S3": ("IMG", "HDI", "VHD"),
    "S1": FLOPPY_READS,
    "S2": FLOPPY_READS,
    "S4": ("ISO", "PCD", "BIN"),
}
MOUNT_HIDES: dict[str, tuple[str, ...]] = {"S1": FLOPPY_HIDES, "S2": FLOPPY_HIDES}
# Main_MiSTer menu.cpp `static char fs_pFileExt[13]` takes an F/S extension list: more than 12 characters overruns it.
MOUNT_EXT_MAX = 12


def ext_listed(pattern: str, ext: str) -> bool:
    """Main_MiSTer file_io.cpp ScanDirectory: 3-character patterns, `?` any one character, `*` the rest."""
    for i in range(0, len(pattern), 3):
        e = pattern[i:i + 3].rstrip(" ")
        found = True
        for j in range(4):
            ec = e[j] if j < len(e) else ""
            fc = ext[j] if j < len(ext) else ""
            if ec == "*":
                break
            if ec == "?" and fc:
                continue
            if ec.lower() != fc.lower():
                found = False
            if not ec or not found:
                break
        if found:
            return True
    return False


def check_mount_exts(conf_text: str) -> str:
    """Check 9: each image slot offers MOUNT_EXTS' extensions; return the summary."""
    seen = []
    for m in re.finditer(r'([FS]C?\d),([A-Z0-9 ?*]*),', conf_text):
        if len(m.group(2)) > MOUNT_EXT_MAX:
            note(f"the {m.group(1)} entry's extension list {m.group(2)!r} is longer than "
                 f"{MOUNT_EXT_MAX} characters (Main_MiSTer's fs_pFileExt[13])")
    for m in re.finditer(r'(S\d),([A-Z0-9 ?*]*),Mount ', conf_text):
        slot, exts = m.group(1), m.group(2)
        want = MOUNT_EXTS.get(slot)
        if want is None:
            continue
        seen.append(f"{slot}={exts}")
        if exts != want:
            note(f"the {slot} Mount entry offers {exts!r}, want {want!r} (MOUNT_EXTS: a format "
                 "the core reads must be one the file browser shows)")
        for ext in MOUNT_READS.get(slot, ()):
            if not ext_listed(exts, ext):
                note(f"the {slot} Mount entry {exts!r} does not list .{ext.lower()}, a format its "
                     "drive reads (MOUNT_READS)")
        for ext in MOUNT_HIDES.get(slot, ()):
            if ext_listed(exts, ext):
                note(f"the {slot} Mount entry {exts!r} lists .{ext.lower()}, which its drive "
                     "cannot read (MOUNT_HIDES)")
    return " ".join(seen)


def root_groups(conf_text: str) -> list[list[str]]:
    """The root menu as groups of entry specs, split at `-` separators (empty groups dropped)."""
    groups: list[list[str]] = [[]]
    for m in MENU_ENTRY.finditer(conf_text):
        spec = m.group(1).split(",", 1)[0].rstrip(";").strip()
        spec = MASK_PREFIX.sub("", spec)
        if spec == "-":
            groups.append([])
            continue
        pm = PAGE_PREFIX.match(spec)
        if pm and spec[pm.end():]:
            continue
        groups[-1].append(spec)
    return [g for g in groups if g]


def check_layout(conf_text: str) -> str:
    """Check 8: the root menu's groups and their order are ROOT_LAYOUT's; return the summary."""
    named = {e.rstrip("?") for g in ROOT_LAYOUT for e in g}
    actual = [[s for s in g if s in named] for g in root_groups(conf_text)]
    actual = [g for g in actual if g]
    present = {s for g in actual for s in g}
    want = [[e.rstrip("?") for e in g if not e.endswith("?") or e.rstrip("?") in present]
            for g in ROOT_LAYOUT]
    want = [g for g in want if g]

    def show(groups: list[list[str]]) -> str:
        return " | ".join(" ".join(g) for g in groups)

    if actual != want:
        note("CONF_STR's root menu is not the contracted layout (ROOT_LAYOUT: the ROM pack "
             "first, then each drive's Mount - HDD, HDD2, CD-ROM, FDD1, FDD2 - then IDE "
             "bank 1, RAM Size, CPU Speed, CPU IO port timing, Controller and Keymap, the DIP Switch and Audio pages, video, Reset; `|` is a separator): "
             f"it reads {show(actual)}, want {show(want)}")
    return show(actual)


def conf_str_options(text: str, bits: str) -> list[str] | None:
    """Return the option words of the CONF_STR entry for a bit field like 'O[63:61]'."""
    m = re.search(r'"(?:[HhDd][0-9A-Za-z])*(?:P\d+)?' + re.escape(bits) + r',([^;"]*);"', text)
    if not m:
        return None
    fields = [f.strip() for f in m.group(1).split(",")]
    return fields[1:]


def mib_of(word: str) -> int | None:
    """'16M' -> 16. Returns None when the option is not a size label."""
    m = re.fullmatch(r"(\d+)M", word)
    return int(m.group(1)) if m else None



def report(summary: dict[str, str]) -> None:
    print("OSD CONTRACT CHECK: PASS")
    print(f"  O fields        {summary['fields']}")
    print(f"  RAM Size list   {summary['ram']}")
    print(f"  CPU Speed       {summary['speed']}  (labels against pc9821_cpu_throttle.sv)")
    print(f"  position 0      {summary['defaults']}  (each against FIELD_DEFAULT's reference)")
    print(f"  drives          {summary['drives']}  (one Mount per slot, no Eject trigger)")
    print(f"  layout          {summary['layout']}  (the root menu's groups, ROOT_LAYOUT)")
    print(f"  root menu       {summary['root']}")
    print(f"  sub-pages       {summary['pages']}")
    print(f"  DIP page        P{DIP_PAGE} holds {summary['dip']} (every field wired to a DIP port)")
    print(f"  labels          {summary['labels']}  (DIP_PAGE_TITLE, DIP_PAGE_NOTE)")
    print(f"  switch values   Boot order {summary['fdd']} (label -> the nibble the cell takes)")
    print(f"  Floppy mode     {summary['floppy']} (label -> SETUP's 0x861E value)")
    print(f"  Audio page      {summary['audio']} (label -> pc9821_audio_volume gain code)")
    print(f"  mapping         {summary['mapping']}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--selftest", action="store_true",
                        help="reject planted violations in memory")
    args = parser.parse_args()

    if args.selftest:
        return selftest()

    texts = []
    for path in (TOP, OSD, RAM_CFG, CRTC, IOBUS):
        text = slurp(path)
        if text is None:
            print(f"OSD CONTRACT CHECK: FAIL -- cannot read {path}")
            return 1
        texts.append(text)

    top, osd, ram_cfg, crtc, iobus = texts
    summary = check(top, osd, ram_cfg, rtl_sources(), crtc, iobus)
    if problems:
        print("OSD CONTRACT CHECK: FAIL")
        for p in problems:
            print(f"  - {p}")
        return 1
    report(summary)
    return 0



def selftest() -> int:
    """Plant one defect per class this gate claims to catch; each must be rejected."""
    texts = {}
    for key, path in (("top", TOP), ("osd", OSD), ("system", SYSTEM), ("ram_cfg", RAM_CFG),
                      ("crtc", CRTC), ("throttle", THROTTLE), ("iobus", IOBUS)):
        text = slurp(path)
        if text is None:
            print(f"OSD CONTRACT SELFTEST: FAIL -- cannot read {path}")
            return 1
        texts[key] = text

    global problems
    problems = []
    sources = rtl_sources()
    paths = {"top": str(TOP), "osd": str(OSD), "system": str(SYSTEM), "ram_cfg": str(RAM_CFG),
             "crtc": str(CRTC), "throttle": str(THROTTLE), "iobus": str(IOBUS)}

    def run(mutated: dict[str, str]) -> None:
        """Check every text with each one standing in for its own file."""
        global problems
        problems = []
        here = [(path, mutated[key] if path == paths[key] else text)
                for key, _ in paths.items()
                for path, text in sources if path == paths[key]]
        rest = [(path, text) for path, text in sources if path not in paths.values()]
        check(mutated["top"], mutated["osd"], mutated["ram_cfg"], here + rest,
              mutated["crtc"], mutated["iobus"])

    run(texts)
    if problems:
        print("OSD CONTRACT SELFTEST: FAIL -- the honest source does not pass:")
        for p in problems:
            print(f"  - {p}")
        return 1

    cdvol_entry = "P2O[66:64],CD audio,0 dB,-2 dB,-4 dB,-6 dB,-8 dB,-10 dB,-12 dB,Off;"
    cdvol_root = cdvol_entry[2:]
    bank1_entry = "O[67],IDE bank 1,CD-ROM,HDD2;"
    hdd2 = "S3,IMGHDIVHD,Mount HDD2;"
    cd_line = '"' + hdd2 + 'S4,ISOPCDBIN,Mount CD-ROM;"'
    nocd_line = '"' + hdd2 + '"'
    bank_line = '"-;' + bank1_entry + '"'
    nobank_line = '"-;"'
    vol_line = '"' + cdvol_entry + '-;"'
    novol_line = '"-;"'

    def menu(line: str, bline: str, vline: str) -> str:
        top = texts["top"]
        for name, value in (("CONF_STR_CD", line), ("CONF_STR_BANK1", bline),
                            ("CONF_STR_CD_VOL", vline)):
            top = re.sub(r'(?m)^([ \t]*localparam\s+' + name + r'\s*=\s*)"[^"]*"',
                         lambda m, v=value: m.group(1) + v, top, count=1)
        return top

    variants = {}
    for tag, line, bline, vline in (("cd", cd_line, bank_line, vol_line),
                                    ("cddata", cd_line, bank_line, novol_line),
                                    ("nocd", nocd_line, nobank_line, novol_line)):
        top = menu(line, bline, vline)
        if top.count(f"CONF_STR_CD = {line};") != 1 \
                or top.count(f"CONF_STR_BANK1 = {bline};") != 1 \
                or top.count(f"CONF_STR_CD_VOL = {vline};") != 1:
            print(f"OSD CONTRACT SELFTEST: FAIL -- could not build the {tag} menu in memory")
            return 1
        variants[tag] = dict(texts, top=top)
        run(variants[tag])
        if problems:
            print(f"OSD CONTRACT SELFTEST: FAIL -- the honest {tag} menu does not pass:")
            for p in problems:
                print(f"  - {p}")
            return 1

    scale_line = '"O[46:45],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer;",'
    text_line = '"P1O[68],Text lines,25,20;"'
    page_line = '"P1,DIP Switch;"'
    audio_page = '"P2,Audio;"'
    pk86_line = '"P2O[75:73],Board level,0 dB,-2 dB,-4 dB,-6 dB,-8 dB,-10 dB,-12 dB,Off;"'
    beep_line = '"P2O[78:76],Beeper,0 dB,-2 dB,-4 dB,-6 dB,-8 dB,-10 dB,-12 dB,Off;"'
    note_line = '"P1-,Takes effect at next reset;"'
    cases: list[tuple[str, str, tuple]] = [
        ("the RAM Size default is 1M again", "top",
         ('"O[63:61],RAM Size,16M,', '"O[63:61],RAM Size,1M,')),
        ("a selected field is never read by the RTL", "osd",
         ("assign text_lines_20    = status[68];", "assign text_lines_20    = 1'b0;")),
        ("a field is wired to a port its module ignores", "system",
         (".text_lines_20(text_lines_20),", ".text_lines_20(1'b0),")),
        ("a raw status[] slice bypasses pc9821_osd in z486_mister.sv", "top",
         (".gfx_line_double     (gfx_line_double),", ".gfx_line_double     (status[52]),")),
        ("two declared fields share a bit", "top",
         ('"P1O[42:40],Boot order,', '"P1O[46:44],Boot order,')),
        ("an option field shares a bit with an action field", "top",
         ('"R[0],Reset and close OSD;"',
          '"R[0],Reset and close OSD;"\n      "P1O[0],Sharpen,Off,On;"')),
        ("a field's position 0 is not the machine's", "top",
         (text_line, '"P1O[68],Text lines,20,25;"')),
        ("an option list longer than its field is wide", "top",
         (text_line, '"P1O[68],Text lines,25,20,30;"')),
        ("a new option field with no measured default", "top",
         (scale_line, scale_line + '\n      "O[5],Teleport,Off,On;",')),
        ("the RAM size table drifts a code", "osd",
         ("3'd0:    ram_size_code = 3'd4;", "3'd0:    ram_size_code = 3'd5;")),
        ("the DIP page's title grows past what the side stripe shows", "top",
         (page_line, '"P1,DIP Switch (reset to apply);"')),
        ("the DIP page loses its reset-warning note row", "top",
         (note_line, '"P1-;"')),
        ("the DIP page's reset-warning note is not its first row", "top",
         ((note_line + ',\n', ''),
          (text_line + ',',
           text_line + ',\n\t' + note_line + ','))),
        ("a status-bit field is written in a form the parser cannot read", "top",
         ('"O[17:14],CPU Speed,', '"O(17:14),CPU Speed,')),
        ("an option is filed under a sub-page nothing declares", "top",
         ('"P1O[32],GDC Clock,2.5 MHz,5 MHz;"', '"P3O[32],GDC Clock,2.5 MHz,5 MHz;"')),
        ("a page tag comes after the field it scopes", "top",
         ('"P1O[32],GDC Clock,2.5 MHz,5 MHz;"', '"O[32]P1,GDC Clock,2.5 MHz,5 MHz;"')),
        ("a declared sub-page holds nothing", "top",
         (text_line, text_line + '\n      "P3,Empty Page;"')),
        ("a page definition loses its title", "top",
         (page_line, '"P1,"')),
        ("a page tag names the root menu", "top",
         ('"P1O[32],GDC Clock,2.5 MHz,5 MHz;"', '"P0O[32],GDC Clock,2.5 MHz,5 MHz;"')),
        ("a DIP field is moved out of the DIP sub-page", "top",
         ('"P1O[42:40],Boot order,Auto,640K,1M,MO,SASI1,SASI2,SCSI;"',
          '"O[42:40],Boot order,Auto,640K,1M,MO,SASI1,SASI2,SCSI;"')),
        ("a retired status bit carries a field again", "top",
         (text_line, '"P1O[3],Text lines,25,20;"')),
        ("a SETUP item is moved out of the DIP sub-page", "top",
         ('"P1O[69],Memory switch,Initialise,Keep;"', '"O[69],Memory switch,Initialise,Keep;"')),
        ("the Memory switch item's default is not the measured Initialise", "top",
         ('"P1O[69],Memory switch,Initialise,Keep;"', '"P1O[69],Memory switch,Keep,Initialise;"')),
        ("the retired FDD mode switch comes back on status[38]", "top",
         ('"P1O[72:71],Floppy mode,Auto (1M),1M,Auto (640K),640K;",',
          '"P1O[72:71],Floppy mode,Auto (1M),1M,Auto (640K),640K;",\n      "P1O[38],FDD mode,Auto,Fixed;",')),
        ("the Floppy mode field is moved out of the DIP sub-page", "top",
         ('"P1O[72:71],Floppy mode,', '"O[72:71],Floppy mode,')),
        ("the Floppy mode default is not Auto (1M)", "top",
         ('Floppy mode,Auto (1M),1M,Auto (640K),640K;', 'Floppy mode,1M,Auto (1M),Auto (640K),640K;')),
        ("two Floppy mode labels are swapped", "top",
         ('Floppy mode,Auto (1M),1M,Auto (640K),640K;', 'Floppy mode,Auto (1M),Auto (640K),1M,640K;')),
        ("the Floppy mode position->value table drifts", "iobus",
         ("2'd2:    fdmode_setup = 2'd1;", "2'd2:    fdmode_setup = 2'd0;")),
        ("the Floppy mode field sits on the retired status[3]", "top",
         ('"P1O[72:71],Floppy mode,', '"P1O[3:2],Floppy mode,')),
        ("the Boot order list's labels are swapped", "top",
         ('"P1O[42:40],Boot order,Auto,640K,1M,MO,SASI1,SASI2,SCSI;"',
          '"P1O[42:40],Boot order,640K,Auto,1M,MO,SASI1,SASI2,SCSI;"')),
        ("the Boot order position->code table drifts", "crtc",
         ("3'd1:    msw_fdd_nib = 4'd2;", "3'd1:    msw_fdd_nib = 4'd4;")),
        ("a boot-device position's code drifts", "crtc",
         ("3'd4:    msw_fdd_nib = 4'd10;", "3'd4:    msw_fdd_nib = 4'd6;")),
        ("an FDD position the list does not offer stops describing the machine", "crtc",
         ("3'd7:    msw_fdd_nib = 4'd0;", "3'd7:    msw_fdd_nib = 4'd2;")),
        ("a drive's Eject trigger is back under its Mount", "top",
         ('"S1,D?8?8D?D?XDF,Mount FDD1;",', '"S1,D?8?8D?D?XDF,Mount FDD1;",\n      "T[9],Eject FDD1;",')),
        ("two CPU Speed labels are swapped", "top",
         ("8 MHz,6 MHz,", "6 MHz,8 MHz,")),
        ("the CPU Speed field's position 0 is a rate", "top",
         ("CPU Speed,Full,33 MHz,", "CPU Speed,33 MHz,Full,")),
        ("a CPU Speed label past the rate table", "top",
         ("0.75 MHz,0.5 MHz;", "0.75 MHz,0.5 MHz,0.25 MHz;")),
        ("pc9821_cpu_throttle's rate table moves under the labels", "throttle",
         ("4'd5:    rate_khz = 8000;", "4'd5:    rate_khz = 10000;")),
        ("pc9821_cpu_throttle grows an arm the OSD cannot reach", "throttle",
         ("default: rate_khz = 0;", "4'd14:   rate_khz = 250;\n        default: rate_khz = 0;")),
        ("the CPU Speed selector is wired to nothing", "top",
         (".cpu_speed_sel       (cpu_speed_sel),", ".cpu_speed_sel       (4'd0),")),
        ("an eject request is driven without an OSD entry", "top",
         (".eject_req   ({HPS_VDNUM{1'b0}}),", ".eject_req   (status[11:7]),")),
        ("an image slot's label is not Mount <drive>", "top",
         ('"S1,D?8?8D?D?XDF,Mount FDD1;",', '"S1,D?8?8D?D?XDF,FDD1;",')),
        ("the HDD Mount hides HDI and VHD images", "top",
         ('"S0,IMGHDIVHD,Mount HDD;",', '"S0,IMG,Mount HDD;",')),
        ("a floppy Mount hides FDI images", "top",
         ('"S1,D?8?8D?D?XDF,Mount FDD1;",', '"S1,D?8?8DHDMXDF,Mount FDD1;",')),
        ("a floppy Mount hides .d98 images", "top",
         ('"S2,D?8?8D?D?XDF,Mount FDD2;",', '"S2,D88?8D?D?XDF,Mount FDD2;",')),
        ("a floppy Mount lists NFD images the drive cannot read", "top",
         ('"S1,D?8?8D?D?XDF,Mount FDD1;",', '"S1,D?8??D?D?XDF,Mount FDD1;",')),
        ("a floppy Mount's extension list overruns fs_pFileExt", "top",
         ('"S1,D?8?8D?D?XDF,Mount FDD1;",', '"S1,D?8?8D?D?XDF2HD,Mount FDD1;",')),
        ("a CD build's Mount drops PCD images", "top-cd",
         (cd_line, cd_line.replace("ISOPCD", "ISO"))),
        ("FDD2 is listed above FDD1", "top",
         (('      "S2,D?8?8D?D?XDF,Mount FDD2;",\n', ''),
          ('      "S1,D?8?8D?D?XDF,Mount FDD1;",', '      "S2,D?8?8D?D?XDF,Mount FDD2;",\n      "S1,D?8?8D?D?XDF,Mount FDD1;",'))),
        ("the ROM pack's load is back at the bottom", "top",
         (('      "F0,ROMBIN,Load BIOS ROM;",\n      "-;",\n', ''),
          ('"R[0],Reset and close OSD;",', '"R[0],Reset and close OSD;",\n      "-;",\n      "F0,ROMBIN,Load BIOS ROM;",'))),
        ("the floppies are listed above the hard disk", "top",
         (('      "S1,D?8?8D?D?XDF,Mount FDD1;",\n', ''),
          ('      "S0,IMGHDIVHD,Mount HDD;",',
           '      "S1,D?8?8D?D?XDF,Mount FDD1;",\n      "S0,IMGHDIVHD,Mount HDD;",'))),
        ("RAM Size and CPU Speed are split by a separator", "top",
         ('"O[17:14],CPU Speed,', '"-;",\n      "O[17:14],CPU Speed,')),
        ("the DIP Switch page moves above the drives", "top",
         (('      "P1,DIP Switch;",\n', ''),
          ('      "S0,IMGHDIVHD,Mount HDD;",',
           '      "P1,DIP Switch;",\n      "-;",\n      "S0,IMGHDIVHD,Mount HDD;",'))),
        ("a CD build lists the CD-ROM after the floppies", "top-cd",
         ((cd_line, nocd_line),
          ('"S2,D?8?8D?D?XDF,Mount FDD2;",', '"S2,D?8?8D?D?XDF,Mount FDD2;",\n      "S4,ISOPCDBIN,Mount CD-ROM;",'))),
        ("the CD audio field is back inside the drives' section", "top-cd",
         ((cd_line, cd_line[:-1] + cdvol_root + '"'), (vol_line, novol_line))),
        ("the CD audio field is back on the main page below RAM Size", "top-cd",
         ((vol_line, novol_line),
          ('"O[63:61],RAM Size,16M,32M,64M,96M,1M,2M,4M,8M;",',
           '"O[63:61],RAM Size,16M,32M,64M,96M,1M,2M,4M,8M;",\n      "' + cdvol_root + '",'))),
        ("the CD audio field's default is NP2kai's -6 dB, not the owner's 0 dB", "top-cd",
         (vol_line, vol_line.replace("0 dB,-2 dB,-4 dB,-6 dB,",
                                     "-6 dB,-2 dB,-4 dB,0 dB,"))),
        ("an audio level label misnames its gain code", "osd",
         ("3'd6:    level_code = 5'd25;", "3'd6:    level_code = 5'd24;")),
        ("the CD audio field offers fewer positions than its field holds", "top-cd",
         (vol_line, vol_line.replace(",-12 dB,Off;", ",-12 dB;"))),
        ("the CD audio field sits above the PC-9801-86 level on the Audio page", "top-cd",
         ((vol_line, novol_line),
          (pk86_line, '"' + cdvol_entry + '",\n\t' + pk86_line))),
        ("the Output level's labels are swapped", "top",
         ('"P2O[98:97],Output level,0 dB,-6 dB,-12 dB;"', '"P2O[98:97],Output level,-6 dB,0 dB,-12 dB;"')),
        ("the Output level's last step names -9 dB", "top",
         ('"P2O[98:97],Output level,0 dB,-6 dB,-12 dB;"', '"P2O[98:97],Output level,0 dB,-6 dB,-9 dB;"')),
        ("the Output level is wired to nothing", "top",
         (".out_level   (out_level),", ".out_level   (2'd0),")),
        ("the Output level moves below the Beeper", "top",
         (('      "P2O[98:97],Output level,0 dB,-6 dB,-12 dB;",\n', ''),
          (beep_line + ',', beep_line + ',\n      "P2O[98:97],Output level,0 dB,-6 dB,-12 dB;",'))),
        ("the Audio page is retitled", "top",
         (audio_page, '"P2,Sound;"')),
        ("the Audio page's title grows past what the side stripe shows", "top",
         (audio_page, '"P2,Audio levels (per source, 2 dB);"')),
        ("the PC-9801-86 level is moved onto the main page", "top",
         (pk86_line, pk86_line.replace('"P2O[75:73]', '"O[75:73]'))),
        ("the Beeper level is filed under the DIP Switch page", "top",
         (beep_line, beep_line.replace('"P2O[78:76]', '"P1O[78:76]'))),
        ("the Beeper comes before the PC-9801-86 on the Audio page", "top",
         ((beep_line + ',\n', ''), (pk86_line + ',', beep_line + ',\n\t' + pk86_line + ','))),
        ("the Beeper level's default is not 0 dB", "top",
         (beep_line, beep_line.replace("Beeper,0 dB,-2 dB,", "Beeper,-2 dB,0 dB,"))),
        ("two PC-9801-86 labels are swapped", "top",
         (pk86_line, pk86_line.replace("-2 dB,-4 dB,", "-4 dB,-2 dB,"))),
        ("the PC-9801-86 level loses its Off position", "top",
         (pk86_line, pk86_line.replace(",-12 dB,Off;", ",-12 dB;"))),
        ("the PC-9801-86 level is relabelled", "top",
         (pk86_line, pk86_line.replace("Board level,", "FM,"))),
        ("the Beeper level is wired to nothing", "top",
         (".beep_level_code (beep_level_code),", ".beep_level_code (),")),
        ("the Beeper level's decode is a constant", "osd",
         ("assign beep_level_code  = level_code(status[78:76]);", "assign beep_level_code  = 5'd31;")),
        ("the sound board field moves below the levels on the Audio page", "top",
         (('"P2O[84],Sound board,PC-9801-86,Speak Board;",\n', ''),
          (beep_line + ',', beep_line + ',\n      "P2O[84],Sound board,PC-9801-86,Speak Board;",'))),
        ("the sound board's default is the Speak Board", "top",
         ('"P2O[84],Sound board,PC-9801-86,Speak Board;"', '"P2O[84],Sound board,Speak Board,PC-9801-86;"')),
        ("the sound board field is wired to nothing", "top",
         (".sound_board_spb     (sound_spb),", ".sound_board_spb     (1'b0),")),
        ("the PC-9801-86 level overlaps the Floppy mode field's bits", "top",
         (pk86_line, pk86_line.replace("O[75:73]", "O[72:70]"))),
        ("the CD-ROM's Eject trigger is back", "top-cd",
         (cd_line, cd_line[:-1] + 'T[11],Eject CD-ROM;"')),
        ("HDD2's Mount hides HDI and VHD images", "top-cd",
         (cd_line, cd_line.replace("S3,IMGHDIVHD,", "S3,IMG,"))),
        ("HDD2 is listed after the CD-ROM", "top-cd",
         (cd_line, '"S4,ISOPCDBIN,Mount CD-ROM;' + hdd2 + '"')),
        ("the IDE bank 1 field's default is HDD2, not the stock CD-ROM", "top-cd",
         (bank_line, bank_line.replace("CD-ROM,HDD2;", "HDD2,CD-ROM;"))),
        ("the IDE bank 1 field sits inside the drives' section", "top-cd",
         ((cd_line, cd_line[:-1] + bank1_entry + '"'), (bank_line, nobank_line))),
        ("the Mouse speed field's default is not Normal", "top",
         ('"h5O[115:114],Mouse speed,Normal,Slow,Fast;"', '"h5O[115:114],Mouse speed,Slow,Normal,Fast;"')),
        ("the Mouse speed field is wired to nothing", "top",
         (".input_mouse_speed   (input_mouse_speed),", ".input_mouse_speed   (2'd0),")),
    ]

    accepted = []
    for name, key, edit in cases:
        key, _, tag = key.partition("-")
        base = variants[tag] if tag else texts
        edits = edit if isinstance(edit[0], tuple) else (edit,)
        source = base[key]
        for old, new in edits:
            if source.count(old) != 1:
                break
            source = source.replace(old, new)
        else:
            old = None
        if old is not None:
            accepted.append((name, f"the mutation does not apply to {key} ({old!r})"))
            continue
        mutated = dict(base)
        mutated[key] = source
        run(mutated)
        if not problems:
            accepted.append((name, "the planted defect was NOT rejected"))
        else:
            print(f"  rejected  {name}: {problems[0]}")

    if accepted:
        print("OSD CONTRACT SELFTEST: FAIL")
        for name, why in accepted:
            print(f"  - {name}: {why}")
        return 1
    print(f"OSD CONTRACT SELFTEST: PASS ({len(cases)} planted defects rejected, "
          "honest source and its CD, data-only CD and --no-cdrom menus clean)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
