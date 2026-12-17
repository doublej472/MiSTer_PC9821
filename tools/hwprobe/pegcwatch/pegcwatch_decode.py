#!/usr/bin/env python3
"""pegcwatch_decode.py - read a PEGCWATCH capture into the PEGC-scope verdict.

Usage:
    python3 tools/hwprobe/pegcwatch/pegcwatch_decode.py PEGC.TXT [PEGC2.TXT ...]
    python3 tools/hwprobe/pegcwatch/pegcwatch_decode.py --rows PEGC.TXT   (every row, raw)
    python3 tools/hwprobe/pegcwatch/pegcwatch_decode.py --selftest

PEGCWATCH (tools/hwprobe/pegcwatch/pegcwatch.s) runs a child under chained
hooks and prints the PEGC state it left behind. The question it was built for:
does DOOM's `pc9821.drv` use PEGC's 256-colour mode, and through the BIOS or its
own port writes?

THE ROW SET, and what each one is evidence for:

  BASE / POST   the 8-byte PEGC state before the hooks and again after the child
                returned and the vectors were restored. `A0A` is 0x9A0 index 0x0A
                = the analog-256 / PEGC mode bit; `P6A` is port 0x6A read back
                (the Xe10 reads 00 in every mode, docs/probes/KIT1-XE10-PEGCRD.TXT,
                so it witnesses nothing there); `W54D` is the BIOS/GDC graphics
                work byte; A04/A08/A0D/A03/M68 are the surrounding mode bits.
  MODE n T=...  one row per SAMPLED change of (P6A, A0A, A04, W54D), stamped with
                the ARTIC tick of the sample that saw it (not of the change).
  I18 n ...     one INT 18h call: the registers, then PRE6A/PREA0A and
                POST6A/POSTA0A around the chained BIOS handler. A row whose
                PRE/POST differ is the BIOS performing that transition.
  PLREG ADDR=   one per sampled register, with LAST and NZ (seen non-zero), read
                only while the PEGC MMIO view is on.
  SAMP          coverage: samples taken (N), per source (N08 = IRQ0, N0A = VSYNC,
                N1C = calls of the BIOS timer service INT 1Ch), samples with the
                view on, the first tick the 256-colour bit was seen, the INT 18h
                counts.
  HOOK / VEC    the as-found and restored vectors; RUN is the loader's CF/AX;
                FAIL/NOFAIL the self-check.
  BEGIN / END   the capture's frame and the probe version V.

V=1 CAPTURES (docs/probes/PEGC.TXT). The V=1 probe never filled BASE, printed the
last INT 18h call's scratch as POST, kept its INT 18h counters through the
caller's DS (so I18=0000 says nothing), sampled only when software called INT 1Ch,
and printed HOOK/VEC rows without the PEGCWATCH prefix. This decoder reads a V=1
capture's BASE/POST and I18 counters as not measured, and takes the mode only from
its MODE rows.

THE VERDICT:

  A0A=01 in a MODE row (or a V>=2 POST) -> PEGC 256-colour WAS entered.
  no sample saw it                     -> NOT SEEN, as good as the coverage; a
                                           run with no sample and no INT 18h call
                                           is NO OBSERVATION (exit 2).
  The plane engine is NOT decided here: 0xE0100-0xE019F read 00 after stores on
  the Xe10 (docs/probes/XAUTO2-XE10-PEGCR.TXT, the DUMP rows), so a PLREG NZ=0
  row is the same whether or not a driver programmed the engine. A PLREG NZ=1 on
  an engine register is still printed (a machine where they do read back).
  0E0004/0E0006, the PPM bank selects, do hold what is written
  (docs/probes/DMAROUTE-XE10.TXT case P4); a non-zero one is window paging, but
  one read of 01 does not show who wrote it.

Nothing here talks to hardware; it is a pure text parser.
"""

from __future__ import annotations

import argparse
import re
import sys

ARTIC_HZ = 307_200.0

KINDS = ("BEGIN", "USAGE", "BASE", "POST", "CMD", "HOOK", "MEM", "MODE", "MODES",
         "I18", "PLANE", "PLREG", "SAMP", "RUN", "VEC", "NOFAIL", "FAIL",
         "WARN", "END")
KIND_WORD = re.compile(r"^[A-Z0-9]+$")

# 0x9A0 index -> what the bit means (NP2kai io/gdc.c gdc_i9a0).
A9A0 = {
    "A0A": "0x9A0 idx 0x0A = analog-256 (the PEGC/256-colour mode bit)",
    "A04": "0x9A0 idx 0x04 = mode2 bit 0 (the analog-16 select)",
    "A08": "0x9A0 idx 0x08 = mode2 bit 3 (PEGC register write enable)",
    "A0D": "0x9A0 idx 0x0D = GDCANALOG_256E",
    "A03": "0x9A0 idx 0x03 = mode1 bit 7 (DISP)",
    "P6A": "port 0x6A = the extended-video mode f/f (NP2kai gdc_i6a -> mode2)",
    "W54D": "0000:054D = the BIOS/GDC graphics work byte (bit 7 = the PEGC select)",
    "M68": "port 0x68 = MODE FF1",
}

WINDOW_GROUP = {
    0x0004: "PPM bank A8 (0xA8000-0xAFFFF) - window paging, the cheap half",
    0x0006: "PPM bank B0 (0xB0000-0xB7FFF) - window paging, the cheap half",
    0x0104: "PLANE ENGINE plane access / write mask",
    0x0108: "PLANE ENGINE ROP low",
    0x0109: "PLANE ENGINE ROP high",
    0x010C: "PLANE ENGINE pixel mask",
    0x0110: "PLANE ENGINE block length",
    0x0112: "PLANE ENGINE read/write bit shift",
    0x0114: "PLANE ENGINE palette compare 1",
    0x0118: "PLANE ENGINE palette compare 2",
}
ENGINE_OFFSETS = {0x0104, 0x0108, 0x0109, 0x010C, 0x0110, 0x0112, 0x0114, 0x0118}
WINDOW_OFFSETS = {0x0004, 0x0006}
assert ENGINE_OFFSETS | WINDOW_OFFSETS == set(WINDOW_GROUP)

ROW = re.compile(r"^PEGCWATCH\s+(\S+)\s*(.*)$")
KV = re.compile(r"([A-Z0-9_]+)=(\S+)")


ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b[@-Z\\-_]")


def clean(s: str) -> str:
    """Strip the console's escape and overstrike noise from a row's payload.

    The capture is a DOS console redirect, so a row can carry ANSI sequences and `\b` overstriking
    (`file` calls the real DOOM capture "ASCII text, with escape sequences, with overstriking").
    Before this, one leaked `[` landed in the CMD row's TAIL and the child's name read as
    `doom.exe  tail: [`.
    """
    s = ANSI.sub("", s)
    out: list[str] = []
    for ch in s:
        if ch == "\x08":
            if out:
                out.pop()
            continue
        out.append(ch)
    return "".join(out)


class Capture:
    def __init__(self, path: str, text: str):
        self.path = path
        self.text = text
        self.rows: list[tuple[str, dict[str, str], str]] = []
        # V=1 printed HOOK/VEC rows bare and VEC rows with no line end, so a row
        # also starts at a bare "HOOK VEC=" / "VEC VEC=".
        for part in re.split(r"PEGCWATCH\s+|(?=\b(?:HOOK|VEC) VEC=)", text)[1:]:
            seg = clean(part.split("\n", 1)[0].split("\r", 1)[0]).strip()
            if not seg:
                continue
            kind = seg.split()[0]
            rest = seg[len(kind):].strip()
            self.rows.append((kind, dict(KV.findall(rest)), rest))
        self.kinds = [k for k, _, _ in self.rows]

    def of(self, kind: str):
        return [(kv, rest) for k, kv, rest in self.rows if k == kind]

    def one(self, kind: str):
        rows = self.of(kind)
        return rows[0][0] if rows else {}

    @property
    def complete(self) -> bool:
        return "END" in self.kinds and "BEGIN" in self.kinds

    @property
    def version(self) -> int:
        v = self.one("BEGIN").get("V", "1")
        return int(v) if v.isdigit() else 1


def hexint(d: dict, key: str, default=None):
    v = d.get(key)
    if v is None:
        return default
    try:
        return int(v, 16)
    except ValueError:
        return default


def artic_ns(t: int) -> float:
    return t * 1e9 / ARTIC_HZ


def cap_state(kv: dict) -> dict[str, int]:
    return {k: hexint(kv, k, 0) for k in ("P6A", "A0A", "A04", "A08", "A0D", "A03", "W54D", "M68")}


def fmt_state(s: dict[str, int]) -> str:
    return " ".join(f"{k}={s[k]:02X}" for k in ("P6A", "A0A", "A04", "A08", "A0D", "A03", "W54D", "M68"))


def report(cap: Capture, show_rows: bool) -> int:
    print(f"=== PEGCWATCH capture: {cap.path}  (probe V={cap.version})")
    v1 = cap.version < 2
    cmd = cap.one("CMD")
    if cmd:
        print(f"    child: {cmd.get('NAME', '?')}  tail: {cmd.get('TAIL', '[]')}")
    base = cap.one("BASE")
    post = cap.one("POST")
    modes = [kv for kv, _ in cap.of("MODE")]
    i18 = [kv for kv, _ in cap.of("I18")]
    plreg = [kv for kv, _ in cap.of("PLREG")]
    samp = cap.one("SAMP")
    plane = cap.one("PLANE")
    run = cap.one("RUN")

    if show_rows:
        for line in cap.text.splitlines():
            if line.strip().startswith("PEGCWATCH"):
                print(f"    {line.strip()}")

    print()
    print("STATE")
    for label, kv in (("BASE", base), ("POST", post)):
        if kv:
            note = ("   (V=1: NOT A MEASUREMENT - " +
                    ("the buffer was never filled)" if label == "BASE"
                     else "the last INT 18h call's scratch, or zeros)")) if v1 else ""
            print(f"  {label} T={kv.get('T', '?')}  {fmt_state(cap_state(kv))}{note}")

    # Times: the ARTIC is a 24-bit counter (wraps every 54.6 s), so a T is read
    # as a delta modulo 2^24 from the first stamp of the run.
    t_ref = hexint(base, "T") if base else None
    if t_ref is None and modes:
        t_ref = hexint(modes[0], "T", 0)

    def rel_ms(t: int) -> str:
        if t_ref is None:
            return "?"
        return f"+{artic_ns((t - t_ref) & 0xFFFFFF) / 1e6:.2f} ms"

    print()
    print("TRANSITIONS SAMPLED (MODE rows; T = the sample that saw the change, "
          "ms from " + ("BASE" if base else "the first MODE row") + ", modulo 2^24 ticks)")
    if not modes:
        print("  (none: the sampled tuple never changed, or nothing was sampled)")
    for i, kv in enumerate(modes):
        t = hexint(kv, "T", 0)
        note = ""
        if hexint(kv, "A0A", 0) & 1:
            note = "  <- analog-256 SET"
        if hexint(kv, "W54D", 0) & 0x80:
            note += "  <- work byte 0x54D bit 7 set (the firmware's PEGC select)"
        print(f"  MODE {i} T={t:06X} ({rel_ms(t)})  "
              f"P6A={kv.get('P6A')} A0A={kv.get('A0A')} A04={kv.get('A04')} "
              f"W54D={kv.get('W54D')}{note}")

    print()
    if v1:
        print(f"INT 18h CALLS: {len(i18)} recorded; the V=1 counters "
              f"(I18={samp.get('I18', '?')}) were kept in the caller's DS: NOT A COUNT")
    else:
        print(f"INT 18h CALLS (the BIOS graphics entry): {len(i18)} recorded, "
              f"{samp.get('I18', '0')} delivered")
    bios_caused = 0
    for i, kv in enumerate(i18):
        pre_a = hexint(kv, "PREA0A", 0)
        post_a = hexint(kv, "POSTA0A", 0)
        ax = hexint(kv, "AX", 0)
        flag = ""
        if pre_a != post_a:
            flag = "  <- THIS CALL CHANGED THE 256-COLOUR BIT"
            bios_caused += 1
        elif hexint(kv, "PRE6A", 0) != hexint(kv, "POST6A", 0):
            flag = "  <- this call changed port 0x6A"
        print(f"  I18 {i} AX={ax:04X} (AH={ax >> 8:02X} AL={ax & 0xFF:02X}) "
              f"BX={kv.get('BX')} CX={kv.get('CX')} DX={kv.get('DX')} "
              f"PRE(6A={kv.get('PRE6A')},A0A={kv.get('PREA0A')}) "
              f"POST(6A={kv.get('POST6A')},A0A={kv.get('POSTA0A')}){flag}")

    print()
    viewon = hexint(samp, "VIEWON", 0)
    print(f"PLANE/PPM REGISTER SAMPLE (VIEWON={viewon} of "
          f"N={hexint(samp, 'N', 0)} samples, NOP={plane.get('NOP', '?')})")
    if plane:
        print(f"  ever-non-zero bitmask NZ={plane.get('NZ')}")
    nz_rows: list[tuple[int, int, int]] = []
    for kv in plreg:
        addr = hexint(kv, "ADDR")
        last = hexint(kv, "LAST")
        nz = hexint(kv, "NZ")
        if addr is None or last is None or nz is None:
            print(f"  (a PLREG row could not be read - torn or noisy: {kv})")
            continue
        off = addr & 0xFFFF
        grp = WINDOW_GROUP.get(off, "?")
        mark = ""
        if nz and off in ENGINE_OFFSETS:
            mark = "   <== engine register read non-zero"
        elif nz and off in WINDOW_OFFSETS:
            mark = "   <== bank select read non-zero (one read; not who wrote it)"
        elif nz:
            mark = "   <== UNCLASSIFIED offset (neither the engine nor the window registers)"
        if nz:
            nz_rows.append((off, last, nz))
        print(f"  0E{off:04X}  LAST={last:02X}  NZ={nz}  {grp}{mark}")

    print()
    if samp:
        m256t = samp.get("MODE256T", "FFFFFFFF")
        t_txt = "never" if m256t.upper().startswith("FFFFFF") else f"tick {m256t}"
        src = ""
        if "N08" in samp:
            src = (f" (IRQ0 INT 08h={hexint(samp, 'N08', 0)} VSYNC INT 0Ah="
                   f"{hexint(samp, 'N0A', 0)} INT 1Ch calls={hexint(samp, 'N1C', 0)})")
        elif v1:
            src = " (V=1: INT 1Ch calls only - the BIOS timer service, not a periodic tick)"
        print(f"COVERAGE: samples={samp.get('N')}{src} viewON={samp.get('VIEWON')} "
              f"first-256-colour={t_txt}")
        if not v1:
            print(f"          I18={samp.get('I18')} I18kept={samp.get('I18KEPT')} "
                  f"I18dropped={samp.get('I18DROP')} I18nested-passed={samp.get('I18REC')}")
    if run:
        print(f"LOADER: CF={run.get('CF')} AX={run.get('AX')}"
              + ("   (CF=01 = DOS refused the load; AX is DOS's error)"
                 if run.get("CF") == "01" else ""))
    vecs = cap.of("VEC")
    unrestored = [rest for _, rest in vecs if "BAD" in rest]
    if unrestored:
        print("!! VECTOR NOT RESTORED: " + "; ".join(unrestored))
    unknown = sorted({k for k in cap.kinds if KIND_WORD.match(k) and k not in KINDS})
    if unknown:
        print("!! row kind(s) this decoder does not know: " + ", ".join(unknown))
    if "FAIL" in cap.kinds:
        print(f"!! self-check FAIL present: {cap.of('FAIL')}")
    if not cap.complete:
        print("!! TORN CAPTURE: no PEGCWATCH END row - the wrapper or the child died.")
        print("   Everything up to the last row is still evidence; re-run UNREDIRECTED")
        print("   to see which row stopped it (the child's own screen is its own).")

    print()
    a0a_seen = any(hexint(kv, "A0A", 0) & 1 for kv in modes)
    if not v1 and post and (cap_state(post)["A0A"] & 1):
        a0a_seen = True
    mode256 = bool(a0a_seen) or m256_seen(samp)

    print("VERDICT")
    if not cap.complete:
        print("  INCOMPLETE - the capture has no END row; re-run before reading this.")
        return 2

    if "CMD" not in cap.kinds:
        print("  CALIBRATION capture: no child was run, so there is no PEGC verdict in it.")
        if v1:
            print("  V=1: its BASE row was never filled, so it calibrates nothing; re-run")
            print("  with a V=2 binary.")
            return 2
        print("  The BASE row is the DOS-prompt state the readback rows are checked")
        print("  against: expect A0A=00 and P6A=00 at a freshly booted prompt.")
        return 0

    if not mode256:
        n = hexint(samp, "N", 0)
        print("  PEGC 256-colour was NOT SEEN by this run (no sample saw A0A set"
              + (")." if v1 else ", and POST reads it clear)."))
        print(f"  That is only as good as the coverage: {n} sample(s). Check COVERAGE and")
        print("  LOADER above before believing it.")
        if n <= 1 and not i18:
            print("  NO OBSERVATION: no INT 18h call was recorded and the sampler ran")
            print("  at most once.")
            return 2
        return 0

    print("  PEGC 256-colour WAS entered (analog-256 seen set).")
    if bios_caused:
        print(f"  ... and the BIOS did it: {bios_caused} INT 18h row(s) show PRE/POST")
        print("      straddling the transition, so that AH is the route (see the rows).")
    elif v1:
        print("  ... route unknown: the V=1 INT 18h hook recorded through the caller's DS,")
        print("      so no I18 row does not mean no INT 18h call.")
    else:
        print("  ... no recorded INT 18h call changed the bit: the driver's own port")
        print("      writes (or an unrecorded nested call, I18REC) set it.")
    grp_engine = [o for o, _, _ in nz_rows if o in ENGINE_OFFSETS]
    if grp_engine:
        print("  An engine register read back NON-ZERO: "
              + ", ".join(f"0E{o:04X}" for o in grp_engine))
        print("  (the Xe10 reads that block as 00; this machine does not - compare first).")
    else:
        print("  PLANE ENGINE: NOT DECIDABLE by read-back - 0xE0100-0xE019F read 00 after")
        print("  stores on the Xe10 (XAUTO2-XE10-PEGCR.TXT), so NZ=0 is the same whether")
        print("  or not the driver programmed it.")
    return 0


def m256_seen(samp: dict) -> bool:
    t = samp.get("MODE256T")
    return bool(t) and not t.upper().startswith("FFFFFF")


def _run(text: str) -> tuple[int, str]:
    import contextlib
    import io
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        rc = report(Capture("<selftest>", text), False)
    return rc, buf.getvalue()


def selftest() -> int:
    """Synthetic captures in the V=1 and V=2 row formats."""
    plregs = "".join(f"PEGCWATCH PLREG ADDR=0E{o:04X} LAST=00 NZ=0\r\n"
                     for o in sorted(WINDOW_GROUP))
    v1 = ("PEGCWATCH BEGIN V=1\r\n"
          "PEGCWATCH BASE T=00F4B565 P6A=00 A0A=00 A04=00 A08=00 A0D=00 W54D=00 M68=00 A03=00\r\n"
          "PEGCWATCH CMD NAME=doom.exe TAIL=[ ]\r\n"
          "HOOK VEC=18 OLD=FD80:0ABD NEW=083F:057F\r\n"
          "VEC VEC=18 OLD=FD80:0ABD BACK=FD80:0ABD OKVEC VEC=1C OLD=FD80:0500 "
          "BACK=1234:0000 BAD (NOT RESTORED)PEGCWATCH POST T=00A3E457 P6A=00 A0A=00 "
          "A04=00 A08=00 A0D=00 W54D=00 M68=00 A03=00\r\n"
          "PEGCWATCH MODE N=0000 T=00A2D595 P6A=00 A0A=01 A04=00 W54D=D8\r\n"
          "PEGCWATCH PLANE VIEWON=0001 NZ=0000 NOP=00\r\n" + plregs +
          "PEGCWATCH SAMP N=0002 VIEWON=0001 MODE256T=00A2D593 I18=0000 I18KEPT=0000 "
          "I18DROP=0000 I18REC=0000\r\n"
          "PEGCWATCH RUN CF=00 AX=3E01\r\nPEGCWATCH NOFAIL\r\nPEGCWATCH END V=1\r\n")
    v2 = ("PEGCWATCH BEGIN V=2\r\n"
          "PEGCWATCH BASE T=00FFFF00 P6A=00 A0A=00 A04=00 A08=00 A0D=00 W54D=00 M68=18 A03=00\r\n"
          "PEGCWATCH CMD NAME=x.exe TAIL=[ ]\r\n"
          "PEGCWATCH VEC VEC=18 OLD=FD80:0ABD BACK=FD80:0ABD OK\r\n"
          "PEGCWATCH POST T=00000400 P6A=00 A0A=01 A04=00 A08=00 A0D=00 W54D=80 M68=18 A03=00\r\n"
          "PEGCWATCH MODE N=0000 T=00000100 P6A=00 A0A=01 A04=00 W54D=80\r\n"
          "PEGCWATCH PLANE VIEWON=0010 NZ=0000 NOP=00\r\n" + plregs +
          "PEGCWATCH SAMP N=0040 N08=0000 N0A=0030 N1C=0010 VIEWON=0010 MODE256T=00000100 "
          "I18=0000 I18KEPT=0000 I18DROP=0000 I18REC=0000\r\n"
          "PEGCWATCH RUN CF=00 AX=0000\r\nPEGCWATCH NOFAIL\r\nPEGCWATCH END V=2\r\n")
    fails = []
    rc, out = _run(v1)
    if "VECTOR NOT RESTORED" not in out:
        fails.append("v1: a bare 'VEC VEC=... BAD' row is not seen")
    if "NOT A MEASUREMENT" not in out:
        fails.append("v1: BASE/POST read as measurements")
    if "NOT A COUNT" not in out:
        fails.append("v1: the caller-DS I18 counters read as a count")
    if "WAS entered" not in out or "DISPLAY HALF ONLY" in out:
        fails.append("v1: verdict reads the engine from NZ=0")
    rc, out = _run(v2)
    if "+1.67 ms" not in out:
        fails.append("v2: MODE T not taken modulo 2^24 from BASE (expect +512 ticks = 1.67 ms)")
    if "NOT DECIDABLE" not in out or rc != 0:
        fails.append(f"v2: engine verdict not refused (rc={rc})")
    if "VSYNC INT 0Ah=48" not in out:
        fails.append("v2: per-source sample counts not printed")
    for f in fails:
        print("FAIL:", f)
    print("pegcwatch_decode selftest:", "FAIL" if fails else "PASS")
    return 1 if fails else 0


def main() -> int:
    if "--selftest" in sys.argv[1:]:
        return selftest()
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("captures", nargs="+")
    ap.add_argument("--rows", action="store_true",
                    help="print every PEGCWATCH row raw, in order, as well as the table")
    args = ap.parse_args()
    rc = 0
    for path in args.captures:
        try:
            text = open(path, "r", encoding="latin-1").read()
        except OSError as exc:
            print(f"!! cannot read {path}: {exc}")
            rc = max(rc, 2)
            continue
        result = report(Capture(path, text), args.rows)
        rc = max(rc, result)
    return rc


if __name__ == "__main__":
    sys.exit(main())
