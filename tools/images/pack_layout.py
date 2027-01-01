#!/usr/bin/env python3
"""The PC-98 firmware pack: its layout, its one directory, and reading it back.

The layout table (REGIONS, `--list`) is the one definition of the 1 MiB pack that
pc9821_rom_loader.sv ingests; build_pack.py, check_pack.py and extract() all follow it.

The 0xF8000 window is built from BANK7.BIN, not the BIOS.ROM top: BANK7.BIN@0x0E90 is 0x00
and BIOS.ROM@0x10E90 is 0x04, and only BANK7's byte makes the ITF's ROM-sum test (word sums
into two 8-bit accumulators, BANK4@0x194-0x1C4) come out zero; extract() does not repair it.

The SOUND.ROM region's 0xFF fill is the machine's "no -86 fitted" answer: docs/probes/SHADOW.TXT:150-199.

The Speak Board's option ROM is two 8 KiB EPROMs interleaved by byte, ic22 the even bytes and ic21
the odd ones (MAME src/devices/bus/pc98_cbus/speakboard.cpp: `ROM_LOAD16_BYTE( "spb lh5764
ic22_green.bin",   0x0000, 0x2000, ...)`, `ROM_LOAD16_BYTE( "spb lh5764 ic21_pink.bin",    0x0001, ...)`).
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path

PACK_SIZE = 0x100000
BANK_SIZE = 0x8000
BIOS_SIZE = 0x18000
IDE_SIZE = 0x2000
IDE_SLOT = 0x8000
ANK_SOURCE = 0x800
ANK_SIZE = 0x1000
FONT_OFFSET = 0x80000
FONT_SIZE = 0x46800
RHYTHM_OFFSET = 0x49000
RHYTHM_SIZE = 0x2000
SOUND_OFFSET = 0xC6800
SOUND_SIZE = 0x4000
SOUND_NAME = "SOUND.ROM"
SPEAK_OFFSET = 0xCC000
SPEAK_SIZE = 0x4000
SPEAK_HALF = 0x2000
SPEAK_NAME = "SPEAKBOARD.ROM"
BANK7_KNOWN_DIVERGENCE = 0x0E90

ITF_BANK = 4
IDE_BANK = 3
BANK_OFFSET = {0: 0x31000, 1: 0x39000, 2: 0x41000, 3: 0x70000,
               4: 0x00000, 5: 0x10000, 6: 0x18000, 7: 0x20000}

BIOS_ENTRY_VECTOR = bytes.fromhex("ea000080fd")
BIOS_ENTRY_OFFSET = 0x17FF0

RHYTHM_NAME = "OPNA_ADPCM.ROM"


@dataclass(frozen=True)
class Region:
    """One contiguous run of pack bytes, and what fills it.

    `note` is empty for every region whose placement is obvious from the table, and carries
    the reason when the region has a property a reader could not derive -- the IDE slot's
    two windows, for instance. `--list` prints them, so a fact that explains the layout has
    a home in the tool that owns the layout rather than in prose beside it.

    `optional` marks a region whose 0xFF fill is a valid pack STATE (a fitted device's ROM
    image not supplied: the window reads 0xFF, the machine's own "no card fitted" answer),
    so check_pack warns on the filler where it fails every other region's.
    """

    offset: int
    size: int
    what: str
    source: str
    note: tuple[str, ...] = ()
    optional: bool = False

    @property
    def end(self) -> int:
        return self.offset + self.size


REGIONS: tuple[Region, ...] = (
    Region(0x00000, 0x8000, "ITF slot, bank 4 (the reset vector)", "BANK4.BIN"),
    Region(0x10000, 0x10000, "main BIOS, lower 64 KiB", "BIOS.ROM[0x0000:0x10000]"),
    Region(0x20000, 0x8000, "main BIOS top = the 0xF8000 window, bank 7", "BANK7.BIN"),
    Region(0x30000, 0x1000, "ANK 8x16 window", "FONT.ROM[0x800:0x1800]"),
    Region(0x31000, 0x8000, "extended ROM bank 0", "BANK0.BIN"),
    Region(0x39000, 0x8000, "extended ROM bank 1", "BANK1.BIN"),
    Region(0x41000, 0x8000, "extended ROM bank 2", "BANK2.BIN"),
    Region(0x49000, 0x2000, "YM2608 ADPCM-A rhythm ROM", "--rhythm image; a zero-filled region is NOT silent"),
    Region(0x70000, 0x8000, "IDE option-ROM slot, bank 3", "BANK3.BIN",
           note=("The IDE slot serves BOTH windows, which is why it may be 32 KiB: the",
                 "0xD8000 option-ROM window reads the slot from offset 0 (8 KiB, the value",
                 "of the reset bank the BIOS scans) and the 0xF8000 bank-3 window reads all",
                 "32 KiB (which is how the authentic ITF reaches its own option ROM at",
                 "F800:2000). An 8 KiB image is accepted and the rest is left as padding.")),
    Region(0x80000, 0x46800, "character generator, the whole FONT.ROM", "FONT.ROM"),
    Region(SOUND_OFFSET, SOUND_SIZE, "PC-9801-86 SOUND.ROM window (0xCC000-0xCFFFF)",
           "SOUND.ROM", optional=True,
           note=("The fitted PC-9801-86's 16 KiB option ROM, served read-only at",
                 "0xCC000-0xCFFFF. Without the image the window reads 0xFF,",
                 "the machine's answer when no -86 is fitted, so the fill is a state rather",
                 "than a missing input (see the module docstring).")),
    Region(SPEAK_OFFSET, SPEAK_SIZE, "Speak Board option ROM (0xCC000-0xCFFFF)",
           SPEAK_NAME, optional=True,
           note=("The Speak Board's 16 KiB option ROM, served read-only in the same",
                 "0xCC000-0xCFFFF window while the OSD's Sound board is the Speak Board",
                 "(the -86's SOUND.ROM is not shown then). Without SPEAKBOARD.ROM,",
                 "build_pack.py copies SOUND.ROM into this slot when SOUND.ROM is",
                 "supplied (matching NP2kai's fallback); if neither is supplied the",
                 "window reads 0xFF. build_pack.py --speak-rom takes the 16 KiB image",
                 "or the two 8 KiB EPROM dumps (even bytes first), see the module docstring.")),
)

EXTRACTS: tuple[tuple[str, tuple[tuple[int, int], ...]], ...] = tuple(
    (f"BANK{index}.BIN", ((BANK_OFFSET[index], BANK_SIZE),)) for index in range(8)
) + (
    ("BIOS.ROM", ((0x10000, 0x10000), (0x20000, 0x8000))),
    ("FONT.ROM", ((FONT_OFFSET, FONT_SIZE),)),
)


def mem_regions(with_banks: bool) -> tuple[tuple[int, int], ...]:
    """The byte ranges the `.mem` mirror covers, which is what build_pack wrote.

    Without the eight banks the extended area and most of the option-ROM slot are 0xFF
    filler, and the loader writes only what it was given -- so the mirror is narrower
    there, and a fixed list would make the benches simulate a different pack.
    """
    common = ((0x00000, 0x08000), (0x10000, 0x28000), (0x30000, 0x31000))
    tail = ((RHYTHM_OFFSET, RHYTHM_OFFSET + RHYTHM_SIZE),)
    font = ((FONT_OFFSET, FONT_OFFSET + FONT_SIZE),)
    sound = ((SOUND_OFFSET, SOUND_OFFSET + SOUND_SIZE), (SPEAK_OFFSET, SPEAK_OFFSET + SPEAK_SIZE))
    if with_banks:
        return common + ((0x31000, 0x49000),) + tail + ((0x70000, 0x78000),) + font + sound
    return common + tail + ((0x70000, 0x72000),) + font + sound




def exact(path: Path, size: int, label: str) -> bytes:
    data = path.read_bytes()
    if len(data) != size:
        raise SystemExit(f"{label}: {path} is {len(data)} bytes, expected {size}")
    return data


@dataclass(frozen=True)
class Dumps:
    """One machine's ROM images, as files or as directories of files."""

    itf: Path
    bios: Path
    ide: Path
    font: Path
    banks: Path | None = None

    def bank_paths(self) -> list[Path] | None:
        """BANK0..BANK7.BIN in the banks directory, matched case-insensitively.

        discover() accepts any case, so every reader of the banks resolves the names the
        same way instead of re-opening a literal upper-case name (which a case-sensitive
        filesystem does not have).
        """
        if self.banks is None:
            return None
        found = {entry.name.upper(): entry for entry in self.banks.iterdir()}
        paths = []
        for index in range(8):
            path = found.get(f"BANK{index}.BIN")
            if path is None:
                raise SystemExit(f"--banks: {self.banks} has no BANK{index}.BIN")
            paths.append(path)
        return paths

    @staticmethod
    def discover(directory: Path) -> "Dumps":
        """One dump directory: BANK0..BANK7.BIN, BIOS.ROM, FONT.ROM.

        The ITF and the IDE option ROM are not extra inputs -- they are BANK4.BIN and
        BANK3.BIN, already in that directory. Names are matched case-insensitively,
        because dump tools disagree about case and a user should not have to.
        """
        if not directory.is_dir():
            raise SystemExit(f"--dumps: {directory} is not a directory")
        found = {entry.name.upper(): entry for entry in directory.iterdir()}

        def need(name: str) -> Path:
            path = found.get(name.upper())
            if path is None:
                raise SystemExit(
                    f"--dumps: {directory} has no {name}. It needs BANK0.BIN.."
                    f"BANK7.BIN, BIOS.ROM and FONT.ROM from one machine."
                )
            return path

        for index in range(8):
            need(f"BANK{index}.BIN")
        return Dumps(itf=need("BANK4.BIN"), bios=need("BIOS.ROM"),
                     ide=need("BANK3.BIN"), font=need("FONT.ROM"), banks=directory)


def parse_mif(text: str, path: Path) -> bytes:
    """A Quartus .mif holding the packed 8 KiB rhythm image.

    Accepts the shape PC88_MiSTer ships (`WIDTH`/`DEPTH`/`ADDRESS_RADIX`/`DATA_RADIX`,
    then `addr : value;` or `[a..b] : value;` entries). A `WIDTH != 8` file is rejected
    with the reason: the six per-instrument files are `WIDTH=4` nibble streams, not this
    ROM, and their counts (894/1284/11902/772/1284/260 = 16,396 nibbles = 8,198 bytes) do
    not concatenate to 8,192 -- repacking them wrongly would misplace every instrument
    after the first.
    """
    def field(name: str) -> str | None:
        match = re.search(rf"^\s*{name}\s*=\s*(\w+)\s*;", text, re.M | re.I)
        return match.group(1).upper() if match else None

    width = int(field("WIDTH") or 0)
    depth = int(field("DEPTH") or 0)
    if width != 8 or depth != RHYTHM_SIZE:
        raise SystemExit(
            f"rhythm: {path} is a MIF with WIDTH={width} DEPTH={depth}; the "
            f"rhythm ROM is the PACKED WIDTH=8 DEPTH={RHYTHM_SIZE} image. A "
            "WIDTH=4 file is one of the six per-instrument nibble streams and "
            "cannot be concatenated into this ROM (see the module docstring)."
        )
    radix = {"HEX": 16, "BIN": 2, "OCT": 8, "DEC": 10, "DECIMAL": 10, "UNS": 10}
    try:
        addr_base = radix[field("ADDRESS_RADIX") or "HEX"]
        data_base = radix[field("DATA_RADIX") or "HEX"]
    except KeyError as exc:
        raise SystemExit(f"rhythm: {path}: unsupported radix {exc.args[0]}")

    body = re.search(r"CONTENT\s+BEGIN(.*?)\bEND\s*;", text, re.S | re.I)
    if body is None:
        raise SystemExit(f"rhythm: {path}: no CONTENT BEGIN ... END; block")
    image = bytearray(RHYTHM_SIZE)
    written = bytearray(RHYTHM_SIZE)
    for statement in body.group(1).split(";"):
        if ":" not in statement:
            continue
        where, value = statement.split(":", 1)
        value = value.strip().split()[0]
        where = where.strip()
        span = re.fullmatch(r"\[\s*(\w+)\s*\.\.\s*(\w+)\s*\]", where)
        if span:
            first, last = (int(span.group(1), addr_base), int(span.group(2), addr_base))
        else:
            first = last = int(where, addr_base)
        data = int(value, data_base)
        for address in range(first, last + 1):
            if address >= RHYTHM_SIZE:
                raise SystemExit(f"rhythm: {path}: entry 0x{address:04X} is past the ROM")
            image[address] = data & 0xFF
            written[address] = 1
    if not all(written):
        missing = written.find(0)
        raise SystemExit(f"rhythm: {path}: address 0x{missing:04X} is not given")
    return bytes(image)


def find_rhythm(directory: Path) -> Path | None:
    """The rhythm image inside a --dumps directory, if the user put one there.

    The directory already holds every other runtime ROM, so a present
    OPNA_ADPCM.ROM is the image the pack should carry; leaving it unused is the way a
    zero-filled rhythm region shipped and became the percussion pop heard on hardware. Matching is
    case-insensitive, as for the other dump names.
    """
    return _find_named(directory, RHYTHM_NAME)


def find_sound(directory: Path) -> Path | None:
    """The PC-9801-86's SOUND.ROM inside a --dumps directory, if the user put one there.

    Same discovery as the rhythm image ("beside OPNA_ADPCM.ROM"): the
    directory already holds every other runtime ROM, and a full dump set carries
    SOUND.ROM beside them.
    """
    return _find_named(directory, SOUND_NAME)


def find_speak(directory: Path) -> Path | None:
    """The Speak Board's SPEAKBOARD.ROM inside a --dumps directory, if the user put one there."""
    return _find_named(directory, SPEAK_NAME)


def load_speak(paths: list[Path]) -> bytes:
    """The 16 KiB Speak Board image: one 16 KiB file, or the two 8 KiB EPROMs (even, odd)."""
    if len(paths) == 1:
        return exact(paths[0], SPEAK_SIZE, "Speak Board ROM")
    if len(paths) != 2:
        raise SystemExit("--speak-rom takes one 16 KiB image or two 8 KiB EPROM dumps "
                         "(ic22 even bytes, then ic21 odd bytes)")
    even = exact(paths[0], SPEAK_HALF, "Speak Board ROM (even bytes, ic22)")
    odd = exact(paths[1], SPEAK_HALF, "Speak Board ROM (odd bytes, ic21)")
    image = bytearray(SPEAK_SIZE)
    image[0::2] = even
    image[1::2] = odd
    return bytes(image)


def _find_named(directory: Path, name: str) -> Path | None:
    if not directory.is_dir():
        return None
    found = {entry.name.upper(): entry for entry in directory.iterdir()}
    path = found.get(name.upper())
    return path if path is not None and path.is_file() else None


def load_rhythm(path: Path) -> bytes:
    """The packed 8 KiB rhythm image, as a raw .bin or a Quartus .mif."""
    data = path.read_bytes()
    try:
        text = data.decode("ascii")
    except UnicodeDecodeError:
        text = None
    if text is not None and re.search(r"^\s*(DEPTH|WIDTH|ADDRESS_RADIX|CONTENT)\b",
                                      text, re.M):
        return parse_mif(text, path)
    if len(data) != RHYTHM_SIZE:
        raise SystemExit(
            f"rhythm: {path} is {len(data)} bytes, expected {RHYTHM_SIZE} -- the "
            "packed YM2608 ADPCM-A image (byte N is ROM address N). A .mif of "
            "WIDTH=8 DEPTH=8192 is also accepted."
        )
    return data




def build(dumps: Dumps, rhythm: Path | None = None,
          sound: Path | None = None,
          speak: list[Path] | None = None) -> tuple[bytes, list[str]]:
    """The 1 MiB pack, and the advisory notes the caller should print.

    The notes name every place the supplied images disagree with each other, because
    each one is a real property of the pack rather than a complaint: bank 4 IS the ITF
    image, and bank 7 is what the 0xF8000 window holds.
    """
    notes: list[str] = []
    itf = exact(dumps.itf, BANK_SIZE, "ITF")
    bios = exact(dumps.bios, BIOS_SIZE, "BIOS")
    ide = dumps.ide.read_bytes()
    if len(ide) not in (IDE_SIZE, IDE_SLOT):
        raise SystemExit(f"IDE: {dumps.ide} is {len(ide)} bytes, expected "
                         f"{IDE_SIZE} or {IDE_SLOT}")
    ide = ide.ljust(IDE_SLOT, b"\xff")   # an 8 KiB image pads the rest of the slot
    font = exact(dumps.font, FONT_SIZE, "font")

    banks = None
    if dumps.banks is not None:
        banks = [exact(path, BANK_SIZE, f"BANK{i}")
                 for i, path in enumerate(dumps.bank_paths())]

    pack = bytearray([0xFF]) * PACK_SIZE
    pack[0x00000:0x08000] = itf
    pack[0x10000:0x20000] = bios[0x00000:0x10000]
    # Bank roles (qemu-pc98 enum): 0 PCI, 1 APIC, 2 BASIC, 3 IDE option ROM, 4 ITF, 5..7 main BIOS.
    pack[0x20000:0x28000] = banks[7] if banks is not None else bios[0x10000:0x18000]
    pack[0x30000:0x31000] = font[ANK_SOURCE:ANK_SOURCE + ANK_SIZE]
    pack[RHYTHM_OFFSET:RHYTHM_OFFSET + RHYTHM_SIZE] = \
        load_rhythm(rhythm) if rhythm is not None else bytes(RHYTHM_SIZE)
    if sound is not None:
        pack[SOUND_OFFSET:SOUND_OFFSET + SOUND_SIZE] = \
            exact(sound, SOUND_SIZE, "SOUND.ROM")
    if speak:
        pack[SPEAK_OFFSET:SPEAK_OFFSET + SPEAK_SIZE] = load_speak(speak)
    elif sound is not None:
        # NP2kai sound/soundrom.c soundrom_load: SOUNDSPB.ROM, else SOUND.ROM, at the board's window.
        pack[SPEAK_OFFSET:SPEAK_OFFSET + SPEAK_SIZE] = \
            pack[SOUND_OFFSET:SOUND_OFFSET + SOUND_SIZE]
        notes.append("note: no Speak Board ROM: with the Speak Board selected the "
                     "0xCC000-0xCFFFF window serves SOUND.ROM, as NP2kai does")
    pack[FONT_OFFSET:FONT_OFFSET + FONT_SIZE] = font
    pack[0x70000:0x78000] = ide

    if banks is not None:
        if banks[ITF_BANK] != itf:
            notes.append("note: bank 4 is the --itf image, not the supplied BANK4")
        if banks[5] != bios[0x00000:0x08000] or banks[6] != bios[0x08000:0x10000]:
            notes.append("note: BANK5/BANK6 do not match the BIOS halves given as BIOS.ROM")
        if banks[7] != bios[0x10000:0x18000]:
            differing = [i for i in range(BANK_SIZE)
                         if banks[7][i] != bios[0x10000 + i]]
            if differing == [BANK7_KNOWN_DIVERGENCE]:
                notes.append("note: bank 7 is BANK7.BIN; it and "
                             "BIOS.ROM[0x10000:0x18000] differ only at 0x0E90 (the "
                             "0xF8E90 equipment latch), where BANK7's byte keeps the "
                             "0xF8000 window's 8-bit sum zero")
            else:
                notes.append(f"note: BANK7 differs from BIOS.ROM[0x10000:0x18000] in "
                             f"{len(differing)} bytes; the 0xF8000 window still comes "
                             "from BANK7.BIN")
        for bank, offset in ((0, 0x31000), (1, 0x39000), (2, 0x41000)):
            pack[offset:offset + 0x8000] = banks[bank]
        pack[0x70000:0x78000] = banks[IDE_BANK]   # the whole option-ROM window

    problems = vector_problems(bytes(pack))
    if problems:
        raise SystemExit("pack: " + "; ".join(problems))
    return bytes(pack), notes


def vector_problems(pack: bytes) -> list[str]:
    """The reset and entry vectors a pack must carry. No dumps needed.

    check_pack.py runs this on a pack alone, which is what makes a pack verifiable from
    the card without shipping the dumps to it.
    """
    problems = []
    reset = pack[0x7FF0:0x7FF5]
    if (reset[0] != 0xEA or reset[3:5] != b"\x00\xF8"
            or int.from_bytes(reset[1:3], "little") >= BANK_SIZE):
        problems.append(f"ITF reset vector at 0x7FF0 is {reset.hex()}, not a valid "
                        "jump into F800:0000-7FFF")
    entry = pack[0x20000 + BIOS_ENTRY_OFFSET - 0x10000:
                 0x20000 + BIOS_ENTRY_OFFSET - 0x10000 + 5]
    if entry != BIOS_ENTRY_VECTOR:
        problems.append(f"main-BIOS entry vector is {entry.hex()}, expected "
                        f"{BIOS_ENTRY_VECTOR.hex()}")
    return problems




def extract(pack: bytes, out_dir: Path) -> list[tuple[Path, str]]:
    """Write a pack's regions back out as the files a dump set has.

    This is what makes a pack self-sufficient: a test holding only the pack can obtain
    whatever it needs, so no test has to ask for four separate ROM paths.

    Returns (path, note) pairs. The note is non-empty when the file is NOT the original
    dump byte for byte -- BIOS.ROM's top half is the bank-7 slot, so it carries BANK7's
    byte at 0x10E90. Repairing that byte here would be inventing data, so it is named
    instead.
    """
    if len(pack) != PACK_SIZE:
        raise SystemExit(f"extract: pack is {len(pack)} bytes, expected {PACK_SIZE}")
    out_dir.mkdir(parents=True, exist_ok=True)
    written: list[tuple[Path, str]] = []
    for name, ranges in EXTRACTS:
        data = b"".join(pack[start:start + length] for start, length in ranges)
        path = out_dir / name
        path.write_bytes(data)
        note = ""
        if name == "BIOS.ROM":
            note = ("its top half is the pack's bank-7 slot, so byte 0x10E90 is "
                    f"BANK7.BIN's 0x{bank_top_byte(pack):02X}, not an original "
                    "BIOS.ROM's 0x04")
        written.append((path, note))
    rhythm = pack[RHYTHM_OFFSET:RHYTHM_OFFSET + RHYTHM_SIZE]
    if any(rhythm):
        path = out_dir / RHYTHM_NAME
        path.write_bytes(rhythm)
        written.append((path, ""))
    sound = pack[SOUND_OFFSET:SOUND_OFFSET + SOUND_SIZE]
    if any(byte != 0xFF for byte in sound):
        path = out_dir / SOUND_NAME
        path.write_bytes(sound)
        written.append((path, ""))
    speak = pack[SPEAK_OFFSET:SPEAK_OFFSET + SPEAK_SIZE]
    if any(byte != 0xFF for byte in speak):
        path = out_dir / SPEAK_NAME
        path.write_bytes(speak)
        written.append((path, ""))
    return written


def bank_top_byte(pack: bytes) -> int:
    """The byte the 0xF8000 window carries at the documented divergence."""
    return pack[0x20000 + BANK7_KNOWN_DIVERGENCE]




def layout_table() -> str:
    """The layout as text, from REGIONS rather than from prose beside it."""
    lines = [f"PC-98 firmware pack layout ({PACK_SIZE} bytes = "
             f"0x{PACK_SIZE:X})", "",
             f"  {'offset':<10}{'size':<10}{'region':<46}source"]
    for region in REGIONS:
        lines.append(f"  +0x{region.offset:05X}  0x{region.size:05X}   "
                     f"{region.what:<46}{region.source}")
    for region in REGIONS:
        if not region.note:
            continue
        lines.append("")
        lines.append(f"  {region.what} (+0x{region.offset:05X}):")
        lines.extend(f"    {line}" for line in region.note)
    lines.append("")
    lines.append("  Extract any of it with:  build_pack.py --pack PACK --extract DIR")
    lines.append("  Files written:           "
                 + ", ".join(name for name, _ in EXTRACTS)
                 + f", {RHYTHM_NAME} (if set), {SOUND_NAME} (if set), {SPEAK_NAME} (if set)")
    return "\n".join(lines)
