#!/usr/bin/env python3
"""pegcrd_decode.py - decode a PEGCRD capture: does the machine return the byte?

Usage:
    python3 tools/hwprobe/pegcrd/pegcrd_decode.py PEGCRD.TXT

PEGCRD (tools/hwprobe/pegcrd/pegcrd.s) writes a six-entry palette pattern in the
16-colour analogue mode and in the PEGC 256-colour mode, then reads each entry
back through 0xAA/0xAC/0xAE. One row per entry:

    16  ENTRY=01 WROTE_R=12 G=34 B=56 READ_R=02 G=04 B=06
    256 ENTRY=01 ...

The question this capture settled (docs/probes/PEGCRD-XE10.TXT): in 256-colour mode does
0xAA/0xAC/0xAE return the byte written (NP2kai and this core) or 0 (MAME)?
The decoder classifies every row and prints the verdict:

    byte      all three channels read back exactly as written
    zero      all three read 0            -> the 3-M10K mirror can be deleted
    nibble    the low four bits survive   -> a 4-bit DAC register, not the byte
    other     anything else (printed as-is)

The 16-colour rows are the control: that path's mirror is the one already used
by the core's 16-entry readback, so the 256-colour answer is read beside it.
Each `16`/`256` row reads its entry straight after writing it, so it shows what a
read returns, not how many entries are stored. The index width comes only from
the marker rows: ALIAS16 (16-colour) and ALIAS256 (256-colour: markers at 0A, 05
and 15 written before the pattern, then 0A, 05, 15, 01, 5A, A5 read after the last
write). For ALIAS256 the decoder names the storage the rows fit:

    256-entry table   every row returns its own bytes
    16-entry table    0A returns 5A's bytes, 05 and 15 return A5's (index & 15)
    last-write latch  every row returns A5's bytes (the last write)

A capture without ALIAS256 rows (docs/probes/PEGCRD-XE10.TXT,
KIT1-XE10-PEGCRD.TXT) does not measure the 256-colour index width or storage.

The port order is PC-98's: 0xA8 = index, 0xAA = green, 0xAC = red, 0xAE = blue.
WROTE_R is the byte written to 0xAC, WROTE_G to 0xAA, WROTE_B to 0xAE; READ_*
is the same port read back. The mode rows print 0x6A and the 0x9A0 query bits
(0x04 = 16-colour, 0x08 = FF2 write enable, 0x0A = GDCANALOG_256, 0x07 = EGC).

Nothing here talks to hardware; it is a pure text parser.
"""

from __future__ import annotations

import re
import sys

ROW = re.compile(
    r"^(16|256|ALIAS16|ALIAS256)\s+ENTRY=([0-9A-F]{2})\s+"
    r"WROTE_R=([0-9A-F]{2})\s+(?:WROTE_)?G=([0-9A-F]{2})\s+(?:WROTE_)?B=([0-9A-F]{2})\s+"
    r"READ_R=([0-9A-F]{2})\s+(?:READ_)?G=([0-9A-F]{2})\s+(?:READ_)?B=([0-9A-F]{2})\s*$")
MODE = re.compile(
    r"^MODE 6A=([0-9A-F]{2})\s+9A0_04=([0-9A-F]{2})\s+9A0_07=([0-9A-F]{2})\s+"
    r"9A0_08=([0-9A-F]{2})\s+9A0_0A=([0-9A-F]{2})\s*$")


def classify(w, r):
    if r == (0, 0, 0):
        return "zero"
    if r == w:
        return "byte"
    if r == tuple(x & 0x0F for x in w):
        return "nibble"
    return "other"


ALIAS_SOURCE = {0x0A: 0x5A, 0x05: 0xA5}
# ALIAS256 rows: entry -> the entry whose write lands on it at index & 15
ALIAS256_MASKED = {0x0A: 0x5A, 0x05: 0xA5, 0x15: 0xA5, 0x01: 0x01, 0x5A: 0x5A, 0xA5: 0xA5}
LAST_WRITE = 0xA5


def storage256(rows):
    """Classify ALIAS256 rows [(entry, wrote, read, kind)] -> a storage name."""
    if not rows:
        return None
    wrote = {e: w for e, w, _, _ in rows}
    if all(r == w for _, w, r, _ in rows):
        return "256-entry table (every row returns its own bytes)"
    if LAST_WRITE in wrote and all(r == wrote[LAST_WRITE] for _, _, r, _ in rows):
        return "last-write latch (every row returns the last write's bytes)"
    if all(ALIAS256_MASKED.get(e) in wrote and r == wrote[ALIAS256_MASKED[e]]
           for e, _, r, _ in rows):
        return "16-entry table at index & 15"
    return "none of the three models"


def selftest_capture(alias_reads):
    """A PEGCRD capture whose two ALIAS16 rows read back alias_reads[0x0A] / [0x05]."""
    def rd(e):
        return "READ_R=%02X G=%02X B=%02X" % alias_reads[e]
    return "\n".join([
        "BEGIN:PEGCRD",
        "MODE 6A=00 9A0_04=01 9A0_07=00 9A0_08=00 9A0_0A=00",
        "16  ENTRY=5A WROTE_R=11 G=22 B=33 READ_R=01 G=02 B=03",
        "16  ENTRY=A5 WROTE_R=44 G=55 B=66 READ_R=04 G=05 B=06",
        "ALIAS16 ENTRY=0A WROTE_R=07 G=08 B=09 " + rd(0x0A),
        "ALIAS16 ENTRY=05 WROTE_R=0D G=0E B=0C " + rd(0x05),
        "END:PEGCRD", ""])


def alias256_capture(model):
    """ALIAS256 rows as a 256-entry table, a 16-entry table or a latch would read them."""
    wrote = {0x0A: (0x07, 0x08, 0x09), 0x05: (0x0D, 0x0E, 0x0C), 0x15: (0x31, 0x32, 0x33),
             0x01: (0x12, 0x34, 0x56), 0x5A: (0x11, 0x22, 0x33), 0xA5: (0x44, 0x55, 0x66)}
    out = []
    for e, w in wrote.items():
        r = {"full": w, "latch": wrote[0xA5], "masked": wrote[ALIAS256_MASKED[e]]}[model]
        out.append("ALIAS256 ENTRY=%02X WROTE_R=%02X G=%02X B=%02X READ_R=%02X G=%02X B=%02X"
                   % ((e,) + w + r))
    return out


def selftest() -> int:
    import contextlib
    import io
    import os
    import tempfile
    fails = 0
    base256 = ["BEGIN:PEGCRD", "MODE 6A=00 9A0_04=00 9A0_07=00 9A0_08=01 9A0_0A=01",
               "256 ENTRY=5A WROTE_R=11 G=22 B=33 READ_R=11 G=22 B=33",
               "256 ENTRY=A5 WROTE_R=44 G=55 B=66 READ_R=44 G=55 B=66"]
    cases = [(base256 + ["END:PEGCRD", ""], "storage NOT measured", "full 8-bit"),
             (base256 + alias256_capture("full") + ["END:PEGCRD", ""],
              "STORAGE: 256-entry table", "latch"),
             (base256 + alias256_capture("latch") + ["END:PEGCRD", ""],
              "STORAGE: last-write latch", "256-entry table ("),
             (base256 + alias256_capture("masked") + ["END:PEGCRD", ""],
              "STORAGE: 16-entry table", "latch (")]
    for lines, want, other in cases:
        with tempfile.NamedTemporaryFile("w", suffix=".TXT", delete=False) as f:
            f.write("\n".join(lines))
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            rc = main(["x", f.name])
        os.unlink(f.name)
        ok = rc == 0 and want in buf.getvalue() and other not in buf.getvalue()
        print(f'{"PASS" if ok else "FAIL"} 256: {want}')
        fails += 0 if ok else 1
    four_bit = selftest_capture({0x0A: (0x01, 0x02, 0x03), 0x05: (0x04, 0x05, 0x06)})
    eight_bit = selftest_capture({0x0A: (0x07, 0x08, 0x09), 0x05: (0x0D, 0x0E, 0x0C)})
    for text, want, other in ((four_bit, "VERDICT: 4-bit index", "VERDICT: 8-bit index"),
                              (eight_bit, "VERDICT: 8-bit index", "VERDICT: 4-bit index")):
        with tempfile.NamedTemporaryFile("w", suffix=".TXT", delete=False) as f:
            f.write(text)
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            rc = main(["x", f.name])
        os.unlink(f.name)
        ok = rc == 0 and want in buf.getvalue() and other not in buf.getvalue()
        print(f'{"PASS" if ok else "FAIL"} {want}')
        fails += 0 if ok else 1
    print(f'{"PASS" if not fails else "FAIL"}: pegcrd_decode selftest ({fails} failing)')
    return 1 if fails else 0


def main(argv):
    if argv[1:] == ["--selftest"]:
        return selftest()
    if len(argv) != 2:
        print(__doc__)
        return 2
    text = open(argv[1], "rb").read().decode("ascii", "replace")
    modes = []
    rows = {"16": [], "256": [], "ALIAS16": [], "ALIAS256": []}
    for line in text.splitlines():
        m = MODE.match(line)
        if m:
            modes.append(tuple(int(x, 16) for x in m.groups()))
            continue
        m = ROW.match(line)
        if m:
            mode, entry = m.group(1), int(m.group(2), 16)
            w = tuple(int(m.group(i), 16) for i in (3, 4, 5))
            r = tuple(int(m.group(i), 16) for i in (6, 7, 8))
            rows[mode].append((entry, w, r, classify(w, r)))

    if not rows["16"] and not rows["256"]:
        print("no PEGCRD rows found (is this the right capture?)")
        return 1

    print("mode rows (0x6A, then the 0x9A0 query: 04=16col 07=EGC "
          "08=write-enable 0A=GDCANALOG_256)")
    for t in modes:
        print(f"  6A={t[0]:02X}  9A0_04={t[1]:02X} 9A0_07={t[2]:02X} "
              f"9A0_08={t[3]:02X} 9A0_0A={t[4]:02X}")

    for mode in ("16", "256"):
        if not rows[mode]:
            continue
        title = "16-colour analogue" if mode == "16" else "PEGC 256-colour"
        print(f"\n== {title} ==")
        for entry, w, r, kind in rows[mode]:
            print(f"  entry {entry:02X}  wrote R={w[0]:02X} G={w[1]:02X} "
                  f"B={w[2]:02X}  read R={r[0]:02X} G={r[1]:02X} B={r[2]:02X}  {kind}")
        counts = {}
        for _, _, _, kind in rows[mode]:
            counts[kind] = counts.get(kind, 0) + 1
        print("  summary: " + ", ".join(f"{k}={v}" for k, v in sorted(counts.items())))
        if mode == "16":
            print("  (the 16-entry table indexes 0xA8 with palnum & 15: the 5A and A5 "
                  "rows land on entries 0A and 05, so their readback is the alias's, "
                  "not their own; the ALIAS16 rows are the index-width test.)")

    print("\n== verdict ==")
    last = {}
    for t in modes:
        if t[1]:
            last["16"] = t
        if t[4]:
            last["256"] = t
    if rows["16"] and "16" not in last:
        print("  16-colour: the 0x9A0 index-0x04 query never read 1 - the mode "
              "did not take, so those rows do not answer the readback.")
    if rows["256"] and "256" not in last:
        print("  256-colour: the 0x9A0 index-0x0A query never read 1 - the 256 "
              "mode did not take, so those rows do NOT answer the 256-colour readback question.")
    for mode in ("16", "256"):
        if not rows[mode]:
            continue
        considered = [r for r in rows[mode] if r[1] != (0, 0, 0)]
        if mode == "16":
            considered = [r for r in considered if r[0] < 0x10]
        if not considered:
            considered = rows[mode]
        kinds = {kind for _, _, _, kind in considered}
        if kinds == {"byte"}:
            print(f"  {mode}: every channel reads back the byte written "
                  f"({len(considered)} in-range entries).")
        elif kinds == {"zero"}:
            print(f"  {mode}: every channel reads 0 "
                  f"({len(considered)} entries).")
        else:
            print(f"  {mode}: mixed readback {sorted(kinds)} - inspect the rows.")
    if rows["256"]:
        kinds = {kind for _, w, _, kind in rows["256"] if w != (0, 0, 0)}
        if kinds == {"byte"}:
            print("  256-colour: a read returns the byte just written (not MAME's 0).")
        elif kinds == {"zero"}:
            print("  256-colour: the machine answers 0 (MAME's model).")
        else:
            print("  256-colour: not a clean byte-or-zero answer; the printed "
                  "rows are the new evidence.")
        st = storage256(rows["ALIAS256"])
        if st is None:
            print("  256-colour index width and storage NOT measured: each 256 row reads")
            print("  the entry just written, which a 256-entry table, a 16-entry table at")
            print("  index & 15 and a last-write latch all return (no ALIAS256 rows).")
        else:
            print("\n== the 256-colour 0xA8 index width and storage (ALIAS256) ==")
            for entry, w, r, _ in rows["ALIAS256"]:
                print(f"  entry {entry:02X}: last wrote {w[0]:02X} {w[1]:02X} {w[2]:02X}, "
                      f"read {r[0]:02X} {r[1]:02X} {r[2]:02X}")
            print(f"  STORAGE: {st}")
    if rows["ALIAS16"]:
        print("\n== the 16-colour 0xA8 index width (ALIAS16) ==")
        pat = {e: w for e, w, _, _ in rows["16"]}
        verdicts = []
        for entry, w, r, _ in rows["ALIAS16"]:
            src = pat.get(ALIAS_SOURCE.get(entry, -1))
            alias = tuple(x & 0x0F for x in src) if src else None
            if r == tuple(x & 0x0F for x in w):
                v = "marker kept -> 8-bit index"
            elif alias is not None and r == alias:
                v = "overwritten by the aliased write -> 4-bit index (pc9821_gfx_palette's palnum & 15)"
            else:
                v = "neither"
            verdicts.append(v.split(" -> ")[-1] if "->" in v else v)
            print(f"  entry {entry:02X}: marker {w[0]:02X} {w[1]:02X} {w[2]:02X}, read {r[0]:02X} {r[1]:02X} {r[2]:02X}: {v}")
        if len(set(verdicts)) == 1:
            print(f"  VERDICT: {verdicts[0]}")
    if "END:PEGCRD" not in text:
        print("\n** capture has no END:PEGCRD: a mode section did not finish **")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
