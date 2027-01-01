#!/usr/bin/env python3
"""mister_regress.py - the automated hardware regression run on a MiSTer.

WHY. The Policenauts intro stall was hard-disk corruption caused by CD-DA traffic on a shared
hps_io word bus. It was found through a game symptom after a day of tracing. This runner is the
repeatable form of that investigation: deploy a test RBF under test names, boot a COPY of the
user's disk, drive the guest by keyboard/mouse, watch the screen, read the integrity probe's
own output out of the disk copy, and delete everything it created.

THE SCRIPTED SET (--items, default all)
  probe        INTEG.COM (tools/hwprobe/integ): verify the HDD / floppy / CD files against manifests
               made on the host from the same images, plus the write/read-back, no CD-DA
  probe-cda    the same WHILE CD-DA plays (INTEG P ... INTEG S; needs --cd and MSCDEX in the guest)
  doom         DOOM's start       }  the game items run a command list from the scenarios file
  th05         Touhou 5's start   }  (--scenarios; tools/mister/regress_scenarios.example.json is the
  rusty        Rusty's start      }  shape), take a screenshot every N seconds and check
  policenauts  the Policenauts intro, to the logo
  flamezap     Flame Zapper Kotsujin's attract/play (EGC-heavy sprite blits; EMS profile)
  cpusuite     CPUSUITE.COM (tools/hwprobe/cpusuite): z486's own self-checking test programs, run from
               DOS on the core (a CPU-correctness stress test for clocks past timing closure); boots
               the CONFIG.SYS profile 0 (noemm: HIMEM, no EMM386) unless the scenarios file says
               otherwise. ~1.5 min including the boot (256 programs in under 30 s); --cpusuite-passes N
               loops the pack for a longer stress run
  boot-loop    loads the core once, then --boot-count N boots in all (the load's own included) through
               the OSD's 'Reset and close OSD', each boot checked as below. Not in the default set (it
               needs --osd-reset-downs and --osd-verify); the release card run uses it with N >= 6
  speeds       loads the core once per OSD CPU Speed in --speeds (default 33, 25 and 16 MHz), each time with
               that setting written into the card's PC9821.CFG before the load (backed up first and
               restored after, also when the item fails), checks that each load booted the hard
               disk, and then MEASURES the speed in the guest: SPEED.COM (tools/hwprobe/speed; profile 0,
               no EMM386, as cpusuite) writes ZSPD<n>.TXT, whose LOOP row (dec/jnz, interrupts off,
               ARTIC-timed) gives each load's speed. PASS needs every capture complete, the speeds
               strictly ordered as the settings are, and each rated speed relative to the fastest
               within 10% of the nominal rate ratio (src/pc9821/core/pc9821_cpu_throttle.sv rate_khz()); a booted
               load whose setting did not take effect FAILs. A reduced speed gates the CPU's clock,
               which Full never exercises: a placement whose clock-gate enable path was too long
               booted at Full and never below it (docs/dev/clock-domains.md, "The enable into the
               clock-control block"), so the release card run includes it
  crt31k       CRT31K.COM (tools/hwprobe/crt31k): times the 24 kHz raster, switches to the 31 kHz dot clock
               (0x09A8 bit 0 + the BIOS 31 kHz master SYNC), times it, restores; screenshots every 3 s
               show the switch on HDMI. Not in the default set (run it with --items crt31k)
  BOOT CHECK   every item first proves the BIOS booted the hard disk: the copy's AUTOEXEC.BAT starts
               with a line appending a row to ZREGBOOT.TXT (as does every SELSYS 'REM .BAT' section of
               its CONFIG.SYS, since SELSYS rewrites AUTOEXEC.BAT at boot; an image where no boot can run
               the line is refused before the card is touched), and that file must hold exactly one row per
               boot since the core load (read out of the copy after the boot wait, then polled up to
               --boot-check-timeout s). Otherwise the item FAILs at once ('BIOS did not boot the hard
               disk') with a screenshot, and nothing of the item is typed. --no-boot-check turns it off.
  PASS CHECKS  probe items: every INTEG_*.TXT ends 'INTEG END FAILS=0000', INTEG_OK.TXT exists, and
               for probe-cda the PLAY row says 'PLAY OK' (a probe that could not play audio proved nothing
               about CD-DA).  Game items: the screen is not frozen (frame-diff between consecutive
               screenshots), and a known frame is reached (downscaled difference to a reference image).
               crt31k: CRT31K.TXT reaches END:CRT31K with no TIMEOUT, 0x09A8 reads 01 after the set and is
               restored, and the 31 kHz dot clock (calibrated by the run's own 24 kHz rows, as
               crt31k_decode.py does) is within 10 ppm of the Xe10's 25 168 031 Hz (docs/probes/CRT31K.TXT).
               cpusuite: CPUSUITE.TXT ends 'CPUSUITE END ... FAIL=0', ran every program the pack holds
               (its build/manifest.json) on every pass, and each one has a PASS row; a run that stops
               early names the program it stopped in (the harness commits each name before running it).

EXIT STATUS. 0 only when every requested item (--items, or the default plan) PASSed: a FAIL, an
item that ended SKIP or SKIP-FRAME (it proved nothing), or a plan in which nothing ran exits 1, and
the lines after the summary table name each. A plan-only run (no --go) reports its DRY items as 0
and its SKIPs as 1, so a plan that cannot prove an item says so before the card is touched.

NOTHING OF THE USER'S IS EVER COMMITTED. The images are arguments; reference frames live in --refs
(a directory of the user's choosing, outside any commit); the patched image copies live under
the run's --out directory (default .build/mister-regress/, git-ignored) and on the MiSTer only for
the run.

THE MiSTer IS SHARED. Without --go this prints the plan and touches nothing. With --go it takes a lock
(/tmp/zreg.lock on the MiSTer; an existing lock aborts the run and says who holds it,
or with --lock-wait S waits that long for it; only the lock's holder ever cleans up), uses only names
that contain 'zreg', and a `finally` removes every file it created and verifies the removal. The one
exception is the speeds item, which writes the card's config file (/media/fat/config/PC9821.CFG) for
its loads: it refuses to start while a backup from an earlier run is on the card, backs the file up
to PC9821.CFG.zreg-bak, restores it and checks the restored file's sha256 against the original's,
failing the item (and keeping the backup) when they differ; the cleanup reports a backup left behind.

    # plan only
    tools/mister/mister_regress.py --rbf out.rbf --hdd-image <your-disk>.img --cd GAME.pcd --cd-drive E:
    # run it
    tools/mister/mister_regress.py --go --rbf out.rbf --hdd-image <your-disk>.img --fdd0 A.hdm --cd GAME.pcd \
        --cd-drive E: --scenarios my_scenarios.json --refs ~/regress-refs --items probe,probe-cda,policenauts
    # record the known frames from a good build instead of checking them
    tools/mister/mister_regress.py --go ... --items policenauts --record-refs

    tools/mister/mister_regress.py --selftest      # hardware-free: frame-diff, parsing, plan, image patching
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DOCS_ROOT = Path(os.environ.get("PC9821_DOCS", str(ROOT.parent / "PC9821_docs")))


def _integ_dir() -> Path:
    return DOCS_ROOT / "tools/hwprobe/integ"


def _have_integ_tools() -> bool:
    d = _integ_dir()
    return (d / "fatimg.py").is_file() and (d / "integ_manifest.py").is_file()


def _load_fatimg():
    d = _integ_dir()
    if not (d / "fatimg.py").is_file():
        print(f"SKIP: fatimg.py not found under {d} (set PC9821_DOCS to the PC9821_docs checkout)")
        raise SystemExit(2)
    if str(d) not in sys.path:
        sys.path.insert(0, str(d))
    import fatimg  # noqa: E402
    return fatimg


def _load_integ_manifest():
    d = _integ_dir()
    if not (d / "integ_manifest.py").is_file():
        print(f"SKIP: integ_manifest.py not found under {d} (set PC9821_DOCS to the PC9821_docs checkout)")
        raise SystemExit(2)
    if str(d) not in sys.path:
        sys.path.insert(0, str(d))
    import integ_manifest as im  # noqa: E402
    return im

TAG = "zreg"
CORE = "PC9821Z486"
SETNAME = "PC9821"
GAMES = "/media/fat/games/PC9821"
REMOTE_TMP = f"/tmp/{TAG}"
LOCK = f"/tmp/{TAG}.lock"
REMOTE_RBF = f"/media/fat/_Computer/{CORE}-{TAG}.rbf"
REMOTE_MGL = f"/media/fat/{TAG.upper()}.mgl"
SHOTS = f"/media/fat/screenshots/{SETNAME}"
MENU = "/media/fat/menu.rbf"

ITEMS = ("boot-loop", "speeds", "keymap", "probe", "probe-cda", "doom", "th05", "rusty", "policenauts", "flamezap",
         "cpusuite", "crt31k")
DEFAULT_ITEMS = tuple(i for i in ITEMS if i not in ("crt31k", "boot-loop"))
BOOT_MARK = "ZREGBOOT.TXT"
BOOT_ROW = "ZREGBOOT"
BOOT_LINE = f"@ECHO {BOOT_ROW}>>\\{BOOT_MARK}\r\n".encode()
BOOT_POLL_S = 5
SHOT_SETTLE_S = 3
# Linux key codes for the OSD (input-event-codes.h): F12 opens the OSD, Down, Enter, Esc
KEY_F12, KEY_DOWN, KEY_ENTER, KEY_ESC = 88, 108, 28, 1
OSD_RESET_ROW = "Reset and close OSD"
SPEED_LSB, SPEED_WIDTH = 14, 4
# CPU clock-edge rate per speed position, kHz: src/pc9821/core/pc9821_cpu_throttle.sv rate_khz() (0, Full, is ungated).
SPEED_KHZ = {1: 33000, 2: 25000, 3: 16000, 4: 12000, 5: 8000, 6: 6000, 7: 4000, 8: 3000, 9: 2000,
             10: 1500, 11: 1000, 12: 750, 13: 500}
SPEED_LABELS = {0: "Full", **{p: f"{k / 1000:g} MHz" for p, k in SPEED_KHZ.items()}}
SPEED = DOCS_ROOT / "tools/hwprobe/speed"
SPEED_BAND = 0.10
SPEED_CAPTURE = "ZSPD{k}.TXT"
SPEED_POLL_S = 15
SPEED_TIMEOUT_S = 300       # SPEED takes ~20 s with interrupts off at the Xe10's speed; 16 MHz is slower
CARD_CFG = f"/media/fat/config/{SETNAME}.CFG"
CARD_CFG_BAK = f"{CARD_CFG}.{TAG}-bak"
CPUSUITE = DOCS_ROOT / "tools/hwprobe/cpusuite"
CRT31K = DOCS_ROOT / "tools/hwprobe/crt31k"
CRT31K_CAPTURE_HZ = 25_168_031     # docs/probes/CRT31K.TXT, calibrated (crt31k_decode.py)
GAME_ITEMS = ("keymap", "doom", "th05", "rusty", "policenauts", "flamezap")

STATIC_DIFF = 0.2          # mean abs diff (0-255) below which two screenshots are 'the same frame'
THUMB = (80, 50)


BLACK_MAX = 8              # a frame whose brightest sample is at or below this (0-255) has no content


def _png_samples(data: bytes):
    """Stdlib decode of an 8-bit, non-interlaced PNG -> (samples bytes, channels) with alpha dropped,
    or None when the PNG is another kind (the caller then tries PIL)."""
    import zlib
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    pos, idat, plte, hdr = 8, [], None, None
    while pos + 8 <= len(data):
        ln, typ = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if typ == b"IHDR":
            hdr = struct.unpack(">IIBBBBB", body)
        elif typ == b"PLTE":
            plte = body
        elif typ == b"IDAT":
            idat.append(body)
        elif typ == b"IEND":
            break
    if not hdr:
        return None
    w, h, depth, ctype, _, _, interlace = hdr
    chans = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}.get(ctype)
    if depth != 8 or interlace or chans is None or (ctype == 3 and not plte):
        return None
    raw = zlib.decompress(b"".join(idat))
    stride = w * chans
    prev = bytearray(stride)
    out = bytearray()
    i = 0
    for _ in range(h):
        f = raw[i]
        line = bytearray(raw[i + 1:i + 1 + stride])
        i += 1 + stride
        if f == 1:
            for x in range(chans, stride):
                line[x] = (line[x] + line[x - chans]) & 255
        elif f == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif f == 3:
            for x in range(stride):
                a = line[x - chans] if x >= chans else 0
                line[x] = (line[x] + ((a + prev[x]) >> 1)) & 255
        elif f == 4:
            for x in range(stride):
                a = line[x - chans] if x >= chans else 0
                b = prev[x]
                c = prev[x - chans] if x >= chans else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        elif f != 0:
            return None
        out += line
        prev = line
    if ctype == 3:
        return bytes(plte[3 * v + k] for v in out for k in range(3) if 3 * v + k < len(plte)), 3
    if ctype in (4, 6):
        keep = chans - 1
        return bytes(v for j, v in enumerate(out) if j % chans < keep), keep
    return bytes(out), chans


def frame_stats(path):
    """(min, max, mean) over every colour sample of a screenshot, or None when it cannot be decoded.
    Stdlib first (the tools must run wherever python3 does), PIL for PNGs the decoder declines."""
    path = Path(path)
    try:
        dec = _png_samples(path.read_bytes())
    except Exception:
        dec = None
    if dec is not None:
        smp = dec[0]
        return (min(smp), max(smp), sum(smp) / len(smp)) if smp else None
    try:
        from PIL import Image, ImageStat
        im = Image.open(path).convert("RGB")
        lo, hi = zip(*im.getextrema())
        return min(lo), max(hi), sum(ImageStat.Stat(im).mean) / 3
    except Exception:
        return None


def is_black(stats) -> bool:
    """No content: the brightest sample is at most BLACK_MAX, or the frame is one flat colour."""
    return stats is not None and (stats[1] <= BLACK_MAX or stats[0] == stats[1])


def check_content(paths):
    """A screenshot sequence whose every frame is blank (no video ever reached the scaler) fails,
    whatever else it satisfies: a static black screen is 'not frozen' only vacuously."""
    st = [frame_stats(p) for p in paths]
    known = [x for x in st if x is not None]
    if not known:
        return False, "content check failed (no screenshots decodable)"
    nb = sum(1 for x in known if is_black(x))
    ok = nb < len(known)
    return ok, f"{len(known) - nb}/{len(known)} frames have content (max pixel {max(x[1] for x in known)})"


def thumb(path):
    from PIL import Image
    return Image.open(path).convert("L").resize(THUMB)


def mean_abs_diff(a, b) -> float:
    from PIL import ImageChops, ImageStat
    return ImageStat.Stat(ImageChops.difference(a, b)).mean[0]


def frame_diffs(paths):
    """Mean abs difference between consecutive screenshots (same measure as the pn-stall grid)."""
    ts = [thumb(p) for p in paths]
    return [mean_abs_diff(ts[i - 1], ts[i]) for i in range(1, len(ts))]


def longest_static_run(diffs, gaps=None) -> float:
    """Longest run of consecutive near-identical screenshot pairs: in INTERVALS, or in seconds
    when gaps (the time between each pair, same length as diffs) is given."""
    best = cur = 0
    for i, d in enumerate(diffs):
        cur = cur + (1 if gaps is None else gaps[i]) if d < STATIC_DIFF else 0
        best = max(best, cur)
    return best


def check_motion(paths, max_static_s: float, every_s: float, min_changes: int, times=None):
    """times: each shot's time in seconds (shot_times); without it the shots are every_s apart."""
    diffs = frame_diffs(paths)
    if times is not None:
        run = longest_static_run(diffs, [times[i] - times[i - 1] for i in range(1, len(times))])
    else:
        run = longest_static_run(diffs) * every_s
    changes = sum(1 for d in diffs if d >= STATIC_DIFF)
    ok = run <= max_static_s and changes >= min_changes
    return ok, f"{len(paths)} shots, {changes} changes, longest static run {run:.0f}s (limit {max_static_s:.0f}s, need {min_changes} changes)"


def check_known_frame(paths, ref_path, max_diff: float, every_s: float, not_before_s: float = 0.0,
                      until_s: float | None = None, times=None):
    """PASS when ANY shot taken in [not_before_s, until_s] is within max_diff of the reference
    (the best of them is reported). times: each shot's time (shot_times), else i * every_s.
    A transient frame (an intro scene a second or two long) needs shots dense enough to land on
    it whatever the launch jitter: the scenario's `dense` windows supply them."""
    ref = thumb(ref_path)
    best = (1e9, -1)
    for i, p in enumerate(paths):
        t = times[i] if times is not None else i * every_s
        if t < not_before_s or (until_s is not None and t > until_s):
            continue
        d = mean_abs_diff(thumb(p), ref)
        best = min(best, (d, i))
    if best[1] < 0:
        return False, f"no screenshot inside the allowed window for {Path(ref_path).name}"
    t = times[best[1]] if times is not None else best[1] * every_s
    win = f", window {not_before_s:g}-{until_s:g}s" if until_s is not None else ""
    return best[0] <= max_diff, f"closest to {Path(ref_path).name}: shot {best[1]} (~{t:.0f}s{win}), diff {best[0]:.2f} (limit {max_diff})"


def shot_schedule(s: dict):
    """The times (s after the steps) at which a game item takes its screenshots: every
    `shot_every` up to `run`, and inside each `dense` window {from_s, to_s, every_s} every
    every_s instead (a transient known frame needs dense shots to be caught reliably)."""
    every = s.get("shot_every", 15)
    run = s.get("run", 180)
    times = [every * k for k in range(1, int(run // every) + 1)]
    for w in s.get("dense") or []:
        lo, hi, st = float(w["from_s"]), float(w["to_s"]), float(w.get("every_s", 1))
        if st <= 0 or hi < lo:
            raise SystemExit(f"scenario: bad dense window {w}")
        times = [t for t in times if not lo <= t <= hi]
        k = 0
        while lo + k * st <= hi + 1e-9:
            times.append(round(lo + k * st, 3))
            k += 1
    return sorted(set(times))


SHOT_TS = "%Y%m%d_%H%M%S"


def shot_times(paths, card_t0: str, fallback):
    """Each shot's time in seconds after card_t0 (the card's `date +%Y%m%d_%H%M%S` when the shot
    loop began), from the timestamp Main_MiSTer puts in the name; the fallback (the schedule)
    when a stamp is unreadable."""
    import datetime
    try:
        t0 = datetime.datetime.strptime(card_t0, SHOT_TS)
        return [(datetime.datetime.strptime(Path(p).name[:15], SHOT_TS) - t0).total_seconds() for p in paths]
    except (ValueError, TypeError):
        return list(fallback[:len(paths)]) + [fallback[-1] if fallback else 0.0] * max(0, len(paths) - len(fallback))


def parse_integ(text: str) -> dict:
    """One INTEG capture -> {'fails': int|None, 'bad': [rows], 'play': row|None, 'files': n}."""
    fails = None
    m = re.findall(r"INTEG END FAILS=([0-9A-F]{4})", text)
    if m:
        fails = int(m[-1], 16)
    return {
        "fails": fails,
        "bad": [l.strip() for l in text.splitlines() if l.startswith("BAD ") or l.startswith("WFAIL") or " OPENFAIL" in l
                or " READFAIL" in l or "MANIFEST" in l],
        "play": next((l.strip() for l in text.splitlines() if l.startswith("PLAY ")), None),
        "files": text.count("\nFILE ") + text.count("\nWFILE "),
    }


def judge_probe(captures: dict, expect: list, want_play: bool):
    """captures: {'INTEG_C.TXT': text|None}. expect: the capture names that must exist and pass."""
    problems = []
    if captures.get("INTEG_OK.TXT") is None:
        problems.append("INTEG_OK.TXT missing: the run did not finish")
    for name in expect:
        t = captures.get(name)
        if t is None:
            problems.append(f"{name} missing")
            continue
        r = parse_integ(t)
        if r["fails"] is None:
            problems.append(f"{name}: no 'INTEG END' row (the probe died)")
        elif r["fails"] != 0:
            problems.append(f"{name}: FAILS={r['fails']:04X}: " + " | ".join(r["bad"][:3]))
    if want_play:
        t = captures.get("INTEG_P.TXT")
        r = parse_integ(t) if t else None
        if not r or not r["play"] or not r["play"].startswith("PLAY OK"):
            problems.append("INTEG_P.TXT: CD-DA was not playing (" + (r["play"] if r and r["play"] else "no PLAY row") + ")")
    return (not problems), ("; ".join(problems) if problems else "all INTEG captures FAILS=0000")


def parse_cpusuite(text: str) -> dict:
    """CPUSUITE.TXT -> {'begin': (programs, passes)|None, 'rows': [(name, verdict, detail)],
    'pending': name|None (the program the run stopped in), 'end': {PASSES,RUN,PASS,FAIL,SKIP}|None,
    'cpu': {field: value}|None (the CPU row), 'skipped': [name] (/SKIP rows)}.
    A file a resumed run appended to (/FROM, /SKIP, /A) holds several BEGIN/CPU/END rows: the
    last of each wins; the rows of every run are kept."""
    r = {"begin": None, "rows": [], "pending": None, "end": None, "cpu": None, "skipped": []}
    for line in text.replace("\r", "").split("\n"):
        m = re.match(r"CPUSUITE BEGIN V1 PROGRAMS=(\d+) PASSES=(\d+)", line)
        if m:
            r["begin"] = (int(m.group(1)), int(m.group(2)))
            continue
        m = re.match(r"CPUSUITE END PASSES=(\d+) RUN=(\d+) PASS=(\d+) FAIL=(\d+)(?: SKIP=(\d+))?", line)
        if m:
            r["end"] = dict(zip(("PASSES", "RUN", "PASS", "FAIL", "SKIP"), (int(g or 0) for g in m.groups())))
            continue
        if line.startswith("CPUSUITE CPU"):
            r["cpu"] = dict(f.split("=", 1) for f in line.split()[2:] if "=" in f)
            continue
        m = re.match(r"(\S+) SKIP$", line)
        if m:
            r["skipped"].append(m.group(1))
            continue
        m = re.match(r"(\S+) (PASS|FAIL)\b ?(.*)", line)
        if m:
            r["rows"].append((m.group(1), m.group(2), m.group(3).strip()))
        elif line.strip():
            r["pending"] = line.split()[0]     # a name with no verdict: the run stopped there
    return r


def judge_cpusuite(text, expect: list, passes: int):
    """-> (ok, detail). expect: the program names the pack holds (its manifest)."""
    if text is None:
        return False, "CPUSUITE.TXT missing: the harness did not start (no XMS? EMM386 loaded? see the screenshot)"
    r = parse_cpusuite(text)
    fails = [f"{n} ({d or v})" for n, v, d in r["rows"] if v != "PASS"]
    problems = []
    if r["end"] is None:
        where = f"stopped in {r['pending']}" if r["pending"] else "no END row"
        problems.append(f"did not finish: {where} after {len(r['rows'])} results (a hang: the machine did not come back)")
    else:
        want = len(expect) * passes
        if r["end"]["RUN"] != want or r["end"]["PASSES"] != passes:
            problems.append(f"ran {r['end']['RUN']} programs in {r['end']['PASSES']} passes, want {want} in {passes}")
        if r["end"]["FAIL"] != 0:
            problems.append(f"FAIL={r['end']['FAIL']}")
    counts = {}
    for n, v, _ in r["rows"]:
        if v == "PASS":
            counts[n] = counts.get(n, 0) + 1
    missing = [n for n in expect if counts.get(n, 0) < passes]
    if r["end"] is not None and missing:
        problems.append(f"{len(missing)} programs without a PASS on every pass (first: {missing[0]})")
    if fails:
        problems.append(f"{len(fails)} failed: " + ", ".join(fails[:12]) + (" ..." if len(fails) > 12 else ""))
    npass = sum(1 for _, v, _ in r["rows"] if v == "PASS")
    if problems:
        return False, f"{npass}/{len(r['rows'])} rows PASS; " + "; ".join(problems)
    return True, f"{npass}/{len(r['rows'])} PASS ({len(expect)} programs x {passes} pass{'es' if passes > 1 else ''})"


def cpusuite_files() -> tuple[dict, list]:
    """Build CPUSUITE.COM and its pack (make; the pack is generated from src/z486/tests/programs)
    -> ({DOS name: bytes}, the program names the pack holds)."""
    subprocess.run(["make", "-C", str(DOCS_ROOT / "tools/hwprobe"), f"CORE_ROOT={ROOT}", "cpusuite"], check=True)
    man = json.loads((CPUSUITE / "build/manifest.json").read_text())
    return ({"CPUSUITE.COM": (CPUSUITE / "cpusuite.com").read_bytes(),
             "CPUSUITE.BIN": (CPUSUITE / "build/CPUSUITE.BIN").read_bytes()}, man["run"])


def speed_files() -> dict:
    """Build SPEED.COM (make) -> {DOS name: bytes}."""
    subprocess.run(["make", "-C", str(DOCS_ROOT / "tools/hwprobe"), f"CORE_ROOT={ROOT}", "speed/speed.com"], check=True)
    return {"SPEED.COM": (SPEED / "speed.com").read_bytes()}


def judge_speeds(runs):
    """runs: [(OSD position, SPEED capture text or None)] in load order -> (ok, detail).

    Each capture must be complete and problem-free (speed_decode.Capture.problems: END:SPEED, the
    Dhrystone validation, the ARTIC against the PIT) and carry the LOOP row. The measured speed of a
    load is 1 / LOOP's ns per iteration. PASS needs: the speeds strictly ordered as the settings
    are (Full above every rated one, a higher rate strictly faster), and every rated load's speed
    relative to the fastest rated load within SPEED_BAND of the nominal rate ratio."""
    sys.path.insert(0, str(SPEED))
    import speed_decode
    problems, meas = [], []
    for pos, text in runs:
        name = SPEED_LABELS.get(pos, f"position {pos}")
        if not text:
            problems.append(f"{name}: no SPEED capture")
            continue
        c = speed_decode.Capture(text, name)
        p = c.problems()
        if "LOOP" not in c.rows:
            p.append("no LOOP row")
        if p:
            problems.append(f"{name}: " + "; ".join(p))
            continue
        meas.append((pos, name, SPEED_KHZ.get(pos), c.ns("LOOP"), c.dps().get("DHRY100000")))
    if problems:
        return False, "; ".join(problems)
    if len({pos for pos, *_ in meas}) != len(meas):
        return False, "a speed was measured twice (--speeds lists a position more than once)"
    rated = [m for m in meas if m[2]]
    ref = max(rated, key=lambda m: m[2]) if rated else None
    rows = []
    for pos, name, khz, ns, dps in meas:
        row = f"{name}: LOOP {ns:.2f} ns/iter"
        if ref and khz:
            row += f" = {ref[2] / 1000 * ref[3] / ns:.2f} MHz measured"
        if dps:
            row += f", {dps:.0f} Dhrystone/s"
        rows.append(row)
    order = sorted(meas, key=lambda m: -(m[2] or float("inf")))      # Full first, then by rate
    for hi, lo in zip(order, order[1:]):
        if not lo[3] > hi[3]:
            problems.append(f"{lo[1]} is not slower than {hi[1]} (LOOP {lo[3]:.2f} vs {hi[3]:.2f} "
                            f"ns/iter): the CPU Speed setting did not take effect")
    for pos, name, khz, ns, _ in rated:
        if ref is None or pos == ref[0]:
            continue
        want, got = khz / ref[2], ref[3] / ns
        if abs(got / want - 1) > SPEED_BAND:
            problems.append(f"{name} runs at x{got:.3f} of {ref[1]}, nominal x{want:.3f} "
                            f"(outside +-{SPEED_BAND:.0%})")
    detail = "; ".join(rows)
    return (not problems), "; ".join(problems + [detail])


def crt31k_files() -> dict:
    """Build CRT31K.COM (make) -> {DOS name: bytes}."""
    subprocess.run(["make", "-C", str(DOCS_ROOT / "tools/hwprobe"), "crt31k/crt31k.com"], check=True)
    return {"CRT31K.COM": (CRT31K / "crt31k.com").read_bytes()}


def judge_crt31k(text):
    """CRT31K.TXT -> (ok, detail): the run finished and restored 0x09A8, and the 31 kHz dot clock
    (calibrated by the same run's 24 kHz rows) is the Xe10's within 10 ppm."""
    if not text or "END:CRT31K" not in text:
        return False, "no END:CRT31K row (the probe did not finish; see the screenshots)"
    if not (CRT31K / "crt31k_decode.py").is_file():
        return False, f"crt31k_decode.py not found under {CRT31K} (set PC9821_DOCS)"
    if str(CRT31K) not in sys.path:
        sys.path.insert(0, str(CRT31K))
    import crt31k_decode
    artic, modes = crt31k_decode.decode(text)
    problems = []
    if "TIMEOUT" in text:
        problems.append("a run TIMED OUT (no VSYNC edge)")
    if "after_set31=01" not in text:
        problems.append("0x09A8 does not read 01 after the set")
    m = re.search(r"RESTORE 09A8 was=(\w\w) now=(\w\w)", text)
    if not m or m.group(1) != m.group(2):
        problems.append("0x09A8 not restored")
    dot = {}
    for md in modes:
        if md["runs"]:
            dot[md["name"]] = sum(artic * n / t * md["v"] * md["h"] for n, t in md["runs"]) / len(md["runs"])
    d24 = next((v for k, v in dot.items() if k.startswith("24K")), None)
    d31 = next((v for k, v in dot.items() if k.startswith("31K")), None)
    if d24 is None or d31 is None:
        return False, "; ".join(problems + ["no 24K or 31K rows"])
    cal = crt31k_decode.NOMINAL_24K_DOT / d24
    ppm = (d31 * cal - CRT31K_CAPTURE_HZ) / CRT31K_CAPTURE_HZ * 1e6
    detail = f"31 kHz dot {d31 * cal:.0f} Hz calibrated ({d31:.0f} raw), {ppm:+.2f} ppm from the Xe10's {CRT31K_CAPTURE_HZ}"
    if not -10.0 < ppm < 10.0:
        problems.append("the 31 kHz dot clock is not the Xe10's")
    return (not problems), "; ".join(problems + [detail])


def load_scenarios(path):
    sc = json.load(open(path))
    for k in GAME_ITEMS:
        if k in sc:
            s = sc[k]
            for step in s.get("steps", []):
                if step[0] not in ("type", "wait", "click", "key"):
                    raise SystemExit(f"scenario {k}: unknown step {step!r}")
    return sc


def set_default_profile(config_sys: bytes, n: int) -> bytes:
    """Rewrite SELSYS's `REM DEFAULTn` line (CRLF kept; every other byte untouched)."""
    new, k = re.subn(rb"(?m)^REM DEFAULT\d+(\r?)$", lambda m: b"REM DEFAULT%d%s" % (n, m.group(1)), config_sys, count=1)
    if k != 1:
        raise SystemExit("CONFIG.SYS has no 'REM DEFAULTn' line to rewrite")
    return new


def mark_autoexec(autoexec: bytes | None) -> bytes:
    """AUTOEXEC.BAT for the image COPY with BOOT_LINE first (every other byte kept; a disk with no
    AUTOEXEC.BAT gets one holding only the line). Each boot that runs the hard disk's AUTOEXEC.BAT
    appends one BOOT_ROW to BOOT_MARK on the hard disk."""
    body = autoexec or b""
    if body.startswith(BOOT_LINE):
        return body
    return BOOT_LINE + body


# SELSYS.EXE v2.20 (KMe; its manual SELSYS22.DOC on the regression image, sections 2 and 3) is a
# CONFIG.SYS device driver that chooses one of several profiles at boot. "REM .SYS [title]" opens a
# profile's CONFIG.SYS body and "REM .BAT" its AUTOEXEC.BAT body, each running to the next
# "REM .<anything>" line (case does not matter). It writes the chosen .BAT body out as AUTOEXEC.BAT on
# every boot ("AUTOEXEC.BAT はいつも上書きします", it always overwrites AUTOEXEC.BAT) unless given -s
# or -b, and with .SYS profiles but no .BAT body it asks whether to keep or erase AUTOEXEC.BAT.
SELSYS_DEVICE = re.compile(rb"(?mi)^[ \t]*DEVICE(?:HIGH)?[ \t]*=[ \t]*\S*SELSYS\.EXE\b([^\r\n]*)")
SELSYS_BAT = re.compile(rb"(?mi)^[ \t]*REM[ \t]+\.BAT\b[^\r\n]*(\r?\n|\Z)")
SELSYS_SYS = re.compile(rb"(?mi)^[ \t]*REM[ \t]+\.SYS\b")


def mark_selsys(config_sys: bytes) -> tuple[bytes, int]:
    """CONFIG.SYS for the image COPY with BOOT_LINE as the first line of every SELSYS `REM .BAT`
    body (every other byte kept; a body that already starts with it is left alone) -> (bytes, the
    number of .BAT bodies). The SELSYS profile that boots then writes an AUTOEXEC.BAT that starts
    with the line."""
    out, last, n = [], 0, 0
    for m in SELSYS_BAT.finditer(config_sys):
        n += 1
        end = m.end()
        out.append(config_sys[last:end])
        if not m.group(1):                       # a REM .BAT on the file's last line, no line end
            out.append(b"\r\n")
        if not config_sys.startswith(BOOT_LINE, end):
            out.append(BOOT_LINE)
        last = end
    out.append(config_sys[last:])
    return b"".join(out), n


def boot_check_files(autoexec: bytes | None, config_sys: bytes | None) -> dict:
    """The files the boot check rewrites in the image COPY: AUTOEXEC.BAT always, and CONFIG.SYS when
    it loads SELSYS (each `REM .BAT` body marked). SystemExit when no boot can run the line: SELSYS
    is loaded with .SYS profiles but no .BAT body and no -s/-b (it then asks at boot whether to keep
    or erase AUTOEXEC.BAT), so a check would fail on a good boot."""
    files = {"AUTOEXEC.BAT": mark_autoexec(autoexec)}
    dev = SELSYS_DEVICE.search(config_sys or b"")
    if not dev:
        return files
    marked, n = mark_selsys(config_sys)
    if n:
        files["CONFIG.SYS"] = marked
        return files
    keeps = re.search(rb"(?i)(?:^|\s)[-/][a-z]*[sb]", dev.group(1))    # -s / -b: AUTOEXEC.BAT left as it is
    if SELSYS_SYS.search(config_sys) and not keeps:
        raise SystemExit("the boot check cannot work on this image: CONFIG.SYS loads SELSYS, which rewrites "
                         "AUTOEXEC.BAT at every boot, but has no 'REM .BAT' section to put the marker in, "
                         "so neither AUTOEXEC.BAT nor a section can carry it. Add a 'REM .BAT' section "
                         "to each profile, or give --no-boot-check (the items then cannot tell a BIOS "
                         "that did not boot the disk)")
    return files


def count_boots(text: str | None) -> int:
    """The BOOT_ROW rows in BOOT_MARK: how many boots ran the hard disk's AUTOEXEC.BAT."""
    return sum(1 for l in (text or "").replace("\r", "").split("\n") if l.strip() == BOOT_ROW)


def judge_boot(text: str | None, want: int, waited_s: float, of: int = 1):
    """-> (ok, detail). want: the boots since the core load (the load's own boot is 1). Fewer rows
    than want is the BIOS failure the guard exists for (the 639674f3 'insert a system disk'
    prompt); more rows is a machine that restarted by itself, also a failure."""
    n = count_boots(text)
    which = f"boot {want} of {of}" if of > 1 else "the boot after the core load"
    if n == want:
        return True, f"DOS ran the hard disk's AUTOEXEC.BAT on {which}"
    if n < want:
        return False, (f"BIOS did not boot the hard disk: the hard disk's AUTOEXEC.BAT did not run on {which} "
                       f"within {waited_s:.0f}s ({BOOT_MARK} has {n} row{'s' if n != 1 else ''}, want {want}); "
                       f"see the screenshot (the BIOS system-disk prompt, or a reset that did not happen)")
    return False, f"the machine restarted by itself: {BOOT_MARK} has {n} rows after {which}, want {want}"


def item_needs(item, sc, a=None):
    """None if the item is runnable, else the reason it is not (a SKIP, not a pass)."""
    if item == "boot-loop" and a is not None:
        if a.no_boot_check:
            return "needs the boot check (--no-boot-check given)"
        if a.boot_count < 2:
            return "--boot-count must be at least 2 (the load's boot and one reset)"
        if a.osd_reset_downs is None:
            return ("needs --osd-reset-downs N (Down presses from the main page's top row to "
                    "'Reset and close OSD' on this build, counted once on an HDMI capture)")
        if not a.osd_verify:
            return ("needs --osd-verify CMD|counted (the highlighted OSD row is verified before every "
                    "Enter, docs/dev/mister-testing.md)")
    if item == "speeds" and a is not None:
        if a.no_boot_check:
            return "needs the boot check (--no-boot-check given): a load that did not boot is the failure"
        if not a.speeds:
            return "--speeds is empty"
        if len(set(a.speeds)) < 2 or len(set(a.speeds)) != len(a.speeds):
            return ("--speeds needs two or more different positions (the measured speeds are judged "
                    "against each other)")
        unknown = [p for p in a.speeds if p not in SPEED_LABELS]
        if unknown:
            return f"--speeds: unknown CPU Speed position(s) {unknown} (0..13)"
    if item in GAME_ITEMS:
        if item not in sc:
            return f"no '{item}' entry in the scenarios file"
        for step in sc[item].get("steps", []):
            if any(str(x).startswith("?") for x in step[1:]):
                return f"'{item}' still has a '?' placeholder command (the scenarios file must supply it)"
    return None



def container_skip(path: Path) -> int:
    """Bytes of container header before the disk data: an HDI/FDI image's HeaderSize, else 0.

    The core recognises an HDI by content too (pc9821_hdd_image.sv), because hps_io gives it
    a size and a pulse, never a name. This mirrors that validation so the runner can patch and
    read the guest's files through the header: reserved 0, HeaderSize [32, 1 MiB] and a whole
    sector, 512 bytes/sector, and each geometry field inside NP2kai's bounds (fdd/sxsihdd.c:
    0 < sectors, heads < 256, 0 < cylinders < 65536). DataSize and the file size are not
    checked, as NP2kai does not check them. Anything else is a raw image and its data starts
    at 0, which is what the core does with it.
    """
    try:
        with open(path, "rb") as f:
            h = f.read(32)
    except OSError:
        return 0
    if len(h) < 32:
        return 0
    rsv, _ftype, hs, _ds, bps, spt, heads, cyls = struct.unpack("<8I", h)
    if rsv or not (32 <= hs <= (1 << 20)) or hs % 512 or bps != 512:
        return 0
    if not (0 < spt < 256 and 0 < heads < 256 and 0 < cyls < 65536):
        return 0
    return hs


def manifest_for(img: Path, drive: str, kind: str, select: dict) -> str:
    fatimg = _load_fatimg()
    im = _load_integ_manifest()
    with open(img, "rb") as f:
        if kind == "cd":
            fs = fatimg.Iso(f, select.get("layout", "iso"))
            read = lambda e: fs.read(e.start, min(e.size, select["max_bytes"]))
        else:
            fs = fatimg.Fat(f, fatimg.locate_volume(f, select.get("partition"), select.get("offset"), select.get("skip", 0)))
            read = lambda e: fs.read_file(e, select["max_bytes"])
        ents = [e for e in fs.walk() if e.size > 0 and e.path.isascii()]   # Shift-JIS names cannot be typed into a manifest
        ex = {x.upper() for x in select.get("exclude") or ()}
        ents = [e for e in ents if e.path.upper() not in ex]
        if select.get("under"):
            u = select["under"].upper().strip("\\/") + "\\"
            ents = [e for e in ents if e.path.upper().startswith(u)]
        ents = sorted(ents, key=lambda e: -e.size)[: select["largest"]]
        if not ents:
            raise SystemExit(f"{img}: no files selected for {drive}")
        return im.manifest_text(((e.path, read(e)) for e in ents), drive)


def patch_hdd(src: Path, dst: Path, files: dict, partition, offset, skip):
    """Copy the image and put the probe's files in its root. A COPY only."""
    fatimg = _load_fatimg()
    shutil.copyfile(src, dst)
    with open(dst, "r+b") as f:
        fs = fatimg.Fat(f, fatimg.locate_volume(f, partition, offset, skip))
        for name, data in files.items():
            fs.put(name, data)


def bat_text(manifests: dict) -> bytes:
    """RUNINTEG.BAT for exactly the drives this run has manifests for (CRLF). Same shape as the
    shipped tools/hwprobe/integ/RUNINTEG.BAT, which hard-codes C:/A:/E:."""
    L = ["@ECHO OFF", 'IF "%1"=="/PLAY" INTEG P > INTEG_P.TXT']
    for drive in manifests:
        L.append(f"INTEG V {drive[0]}_INTEG.MAN > INTEG_{drive[0]}.TXT")
    hdd = next(iter(manifests))               # the first manifest is the hard disk's
    L.append(f"INTEG W {hdd} /K:512 > INTEG_W{hdd[0]}.TXT")
    if "A:" in manifests and hdd != "A:":
        L.append("INTEG W A: /K:256 > INTEG_WA.TXT")
    L += ['IF "%1"=="/PLAY" INTEG S >> INTEG_P.TXT', "ECHO done > INTEG_OK.TXT"]
    return ("\r\n".join(L) + "\r\n").encode()


def probe_files(manifests: dict) -> dict:
    com = DOCS_ROOT / "tools/hwprobe/integ/integ.com"
    if not com.exists():
        subprocess.run(["make", "-C", str(DOCS_ROOT / "tools/hwprobe"), "integ/integ.com"], check=True)
    files = {"INTEG.COM": com.read_bytes(), "RUNINTEG.BAT": bat_text(manifests)}
    for drive, text in manifests.items():
        files[f"{drive[0]}_INTEG.MAN"] = text.encode()
    return files


def expected_captures(manifests: dict, want_play: bool):
    exp = []
    for drive in manifests:
        exp.append(f"INTEG_{drive[0]}.TXT")
    exp.append(f"INTEG_W{next(iter(manifests))[0]}.TXT")
    if "A:" in manifests and next(iter(manifests)) != "A:":
        exp.append("INTEG_WA.TXT")
    return exp


def mgl_text(hdd=None, fdd0=None, fdd1=None, cd=None, pack="pc98pack-xe10.bin", hdd2=None) -> str:
    """The same shape tools/mister/mister_load.sh writes; an S entry's index is the hps_io slot
    (S0 HDD, S1/S2 FDD1/FDD2, S3 HDD2 - IDE bank 1's master when the OSD says so - S4 the CD)."""
    lines = ["<mistergamedescription>", f"\t<rbf>_Computer/{CORE}-{TAG}</rbf>", f"\t<setname>{SETNAME}</setname>"]
    for idx, p in ((0, hdd), (1, fdd0), (2, fdd1), (3, hdd2), (4, cd)):
        if p:
            lines.append(f'\t<file delay="1" type="s" index="{idx}" path="{p}"/>')
    lines.append(f'\t<file delay="1" type="f" index="0" path="{pack}"/>')
    lines.append("</mistergamedescription>")
    return "\n".join(lines) + "\n"


class Mister:
    def __init__(self, host, password, dry):
        self.host = host if "@" in host else f"root@{host}"
        self.dry = dry
        self.env = dict(os.environ, SSHPASS=password) if password else dict(os.environ)
        self.auth = ["sshpass", "-e"] if password else []
        self.opts = ["-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
                     "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=10"]
        self.created = []          # remote paths, for the cleanup verification
        self.plan = []
        self.uart_pids = []        # the ttyS1 readers this run started (only these are killed)
        self.shot_stems = set()    # the screenshot name stems this run's files carry

    def sh(self, cmd, check=True, timeout=600):
        self.plan.append(("ssh", cmd))
        if self.dry:
            return ""
        r = subprocess.run(self.auth + ["ssh"] + self.opts + [self.host, cmd], env=self.env,
                           capture_output=True, text=True, timeout=timeout)
        if check and r.returncode != 0:
            raise RuntimeError(f"ssh failed ({r.returncode}): {cmd}\n{r.stderr.strip()}")
        return r.stdout

    def put(self, local, remote):
        if TAG not in remote.lower():
            raise AssertionError(f"refusing to write outside the {TAG} namespace: {remote}")
        self.plan.append(("scp-put", f"{local} -> {remote}"))
        self.created.append(remote)
        if not self.dry:
            subprocess.run(self.auth + ["scp", "-O"] + self.opts + [str(local), f"{self.host}:{remote}"],
                           env=self.env, check=True)

    def get(self, remote, local):
        self.plan.append(("scp-get", f"{remote} -> {local}"))
        if not self.dry:
            subprocess.run(self.auth + ["scp", "-O"] + self.opts + [f"{self.host}:{remote}", str(local)],
                           env=self.env, check=True)

    def write(self, text, remote):
        with tempfile.NamedTemporaryFile("w", delete=False) as t:
            t.write(text)
        try:
            self.put(t.name, remote)
        finally:
            os.unlink(t.name)


def host_slug(host: str) -> str:
    """A filesystem-safe name for an ssh destination (used in per-run local paths)."""
    h = host.split("@", 1)[-1]
    return "".join(c if c.isalnum() or c in "-_." else "_" for c in h) or "host"


def take_lock(m: Mister, wait_s: int, say, poll_s: float = 30) -> str:
    """Take the card's lock, waiting up to wait_s seconds for another holder. Returns "got" or
    "held: <owner>" (the caller refuses on the latter)."""
    deadline = time.time() + wait_s
    tries = int(60 / poll_s) if 0 < poll_s < 1 else 1
    owner = f"{os.uname().nodename} pid {os.getpid()} {time.ctime()}"
    while True:
        held = m.sh(f"g=0; t=0; while [ $t -lt {tries} ]; do if mkdir {LOCK} 2>/dev/null; then g=1; break; fi; "
                    f"t=$((t+1)); [ $t -lt {tries} ] && sleep {poll_s}; done; "
                    f"if [ $g = 1 ]; then echo '{owner}' > {LOCK}/owner; echo got; "
                    f"else echo held: $(cat {LOCK}/owner 2>/dev/null); fi", check=False, timeout=120).strip()
        if held.startswith("got") or time.time() >= deadline:
            return held
        say(f"locked by another run ({held}); waiting")
        time.sleep(poll_s)


def log(out, msg):
    line = f"[{time.strftime('%H:%M:%S')}] {msg}"
    print(line, flush=True)
    with open(out / "log.txt", "a") as f:
        f.write(line + "\n")


def shot_stems(a) -> set:
    """The name stems this run's screenshots can carry. Main_MiSTer names a screenshot
    <YYYYMMDD_HHMMSS>-<stem>.png after the last file loaded through the core's ROM loader: the
    pack, which this run's MGL loads last (every regression capture so far is
    `..-pc98pack-xe10.png`), or the core's own name when nothing was loaded."""
    return {Path(a.pack).stem, f"{CORE}-{TAG}"}


def own_shot(name: str, stems, since: str) -> bool:
    """A screenshot this run caused: named <stamp>-<one of stems>.png with a stamp at or after
    `since` (the card's clock when the item began). Anything else in SHOTS is someone else's.
    stems None accepts any stem (a core whose naming is unknown; the stamp still bounds it)."""
    m = re.fullmatch(r"(\d{8}_\d{6})-(.+)\.png", name)
    return bool(m and (stems is None or m.group(2) in stems) and (not since or m.group(1) >= since))


def card_now(m: Mister) -> str:
    return m.sh(f"date +{SHOT_TS}", check=False).strip()


def collect_shots(m: Mister, a, before: set, since: str, itemdir: Path):
    """Fetch this item's own new screenshots (own_shot), record them for the cleanup, and
    return their local paths in time order. Other files in SHOTS are left alone."""
    stems = shot_stems(a)
    m.shot_stems |= stems
    out = []
    for f in sorted(set(m.sh(f"ls {SHOTS} 2>/dev/null || true").split()) - before):
        if not own_shot(f, stems, since):
            continue
        m.get(f"{SHOTS}/{f}", itemdir / f)
        m.created.append(f"{SHOTS}/{f}")          # a screenshot the run made: removed in cleanup
        out.append(itemdir / f)
    return out


def start_uart(m: Mister):
    """Start this run's ttyS1 reader and record its PID (the sh exec's into cat, so $! is cat)."""
    pid = m.sh("stty -F /dev/ttyS1 115200 raw -echo; rm -f /tmp/zreg/uart.bin; "
               "nohup sh -c 'exec cat /dev/ttyS1 > /tmp/zreg/uart.bin' </dev/null >/dev/null 2>&1 & echo $!").strip()
    if pid.isdigit():
        m.uart_pids.append(int(pid))


def stop_uart(m: Mister):
    """Kill only the readers this run started, and only while each PID is still a cat on ttyS1
    (a PID reused by another process is left alone)."""
    for pid in m.uart_pids:
        m.sh(f"[ \"$(cat /proc/{pid}/comm 2>/dev/null)\" = cat ] && ls -l /proc/{pid}/fd 2>/dev/null "
             f"| grep -q ttyS1 && kill {pid}", check=False)
    m.uart_pids = []


def cat_cmd(a, hskip: int, name: str) -> str:
    """Read one capture file out of the card-side image copy (an HDI's header is skipped)."""
    return (f"python3 {REMOTE_TMP}/integ_manifest.py --image {GAMES}/{TAG}-hdd.img "
            f"{'--partition %d ' % a.partition if a.partition is not None else ''}"
            f"{'--skip %d ' % hskip if hskip else ''}--cat {name} 2>/dev/null")


def boot_guard(m: Mister, a, hskip: int, want: int, of: int = 1, waited: float = 0):
    """Wait (up to --boot-check-timeout s past the boot wait, `waited` s) for the hard disk's
    AUTOEXEC.BAT to have run `want` times since the core load -> (ok, detail). Polls the image copy."""
    if m.dry:
        m.sh(cat_cmd(a, hskip, BOOT_MARK), check=False)
        return True, "dry run"
    t0 = time.time()
    while True:
        text = m.sh(cat_cmd(a, hskip, BOOT_MARK), check=False) or None
        ok, detail = judge_boot(text, want, waited + time.time() - t0, of)
        if ok or count_boots(text) > want or time.time() - t0 >= a.boot_check_timeout:
            return ok, detail
        time.sleep(BOOT_POLL_S)


def osd_keys(m: Mister, keys: str):
    """Key presses for Main_MiSTer's OSD, through ztype's raw-code escapes (slower than typing:
    the OSD drops presses that come too close together)."""
    m.sh(f"python3 {REMOTE_TMP}/ztype.py --hold 80 --gap 150 {shlex.quote(keys)}")


def osd_reset(m: Mister, a, boot: int, itemdir: Path, out: Path):
    """Open the OSD, move to OSD_RESET_ROW, have the row verified, press Enter -> (ok, detail).
    The OSD opens on the main page's top row after a core load or this row's own reset (the page
    the OSD last showed, at row 0, as seen on the cards), so the row is --osd-reset-downs Down
    presses away. The OSD is
    not in a screenshot: --osd-verify CMD checks the highlighted row (on an HDMI capture) before
    every Enter, and 'counted' records that the count was verified on a capture for this RBF."""
    osd_keys(m, f"~k{KEY_F12};~w1500;" + f"~k{KEY_DOWN};" * a.osd_reset_downs + "~w800;")
    if a.osd_verify == "counted":
        log(out, f"boot-loop: boot {boot}: '{OSD_RESET_ROW}' is {a.osd_reset_downs} Downs "
                 f"(counted on a capture for this RBF, not re-checked)")
    elif not m.dry:
        env = dict(os.environ, ZREG_OSD_ROW=OSD_RESET_ROW, ZREG_OSD_DOWNS=str(a.osd_reset_downs),
                   ZREG_BOOT=str(boot), ZREG_HOST=m.host, ZREG_OUT=str(itemdir))
        try:
            r = subprocess.run(a.osd_verify, shell=True, env=env, timeout=120)
            verified = r.returncode == 0
        except subprocess.TimeoutExpired:
            verified = False
        if not verified:
            osd_keys(m, f"~k{KEY_ESC};~w300;~k{KEY_ESC};")
            return False, (f"boot {boot}: --osd-verify did not confirm '{OSD_RESET_ROW}' after "
                           f"{a.osd_reset_downs} Downs; Enter NOT pressed, the OSD was closed")
    osd_keys(m, f"~k{KEY_ENTER};")
    return True, ""


def cfg_set_speed(m: Mister, pos: int):
    """Write OSD CPU Speed list position `pos` into the card's config file (status bits 17:14)."""
    m.sh(f"python3 - {CARD_CFG} {pos} {SPEED_LSB} {SPEED_WIDTH} <<'PY'\n"
         "import os, sys\n"
         "p, pos, lsb, w = sys.argv[1], *map(int, sys.argv[2:])\n"
         "b = bytearray(open(p, 'rb').read()) if os.path.exists(p) else bytearray(16)\n"
         "for i in range(w):\n"
         "    n = lsb + i\n"
         "    while len(b) <= n // 8: b.append(0)\n"
         "    b[n // 8] = (b[n // 8] & ~(1 << (n % 8))) | (((pos >> i) & 1) << (n % 8))\n"
         "open(p, 'wb').write(bytes(b))\n"
         "PY")


def speed_capture(m: Mister, a, hskip, k: int, itemdir: Path):
    """Run SPEED.COM in the guest (at the DOS prompt the boot check found) into SPEED_CAPTURE k and
    poll the image copy until it ends -> the capture text, or None."""
    cap = SPEED_CAPTURE.format(k=k)
    for line in ("cd \\\n", f"SPEED > {cap}\n"):    # SPEED writes its capture in the cwd
        m.sh(f"python3 {REMOTE_TMP}/ztype.py {shlex.quote(line)}")
    t0 = time.time()
    text = None
    while True:
        time.sleep(0 if m.dry else SPEED_POLL_S)
        text = m.sh(cat_cmd(a, hskip, cap), check=False) or None
        if m.dry or (text and "END:SPEED" in text) or time.time() - t0 > SPEED_TIMEOUT_S:
            break
    if text:
        (itemdir / cap).write_text(text)
    return text


def cfg_sum(m: Mister) -> str:
    out = m.sh(f"sha256sum {CARD_CFG} 2>/dev/null", check=False).split()
    return out[0] if out else ""


def restore_cfg(m: Mister, had: bool, orig: str):
    """Put the card's config file back as the speeds item found it -> (ok, why). The backup is
    removed only once the restored file reads back with the original's sha256."""
    if had:
        m.sh(f"cp {CARD_CFG_BAK} {CARD_CFG} && sync", check=False)
        now = cfg_sum(m)
        if m.dry or (now and now == orig):
            m.sh(f"rm -f {CARD_CFG_BAK} && sync", check=False)
            return True, ""
        return False, (f"{CARD_CFG} NOT restored (sha256 {now or 'unreadable'}, was {orig}); the original "
                       f"is still in {CARD_CFG_BAK}: put it back by hand")
    m.sh(f"rm -f {CARD_CFG}; sync", check=False)
    if m.sh(f"test -e {CARD_CFG} && echo there", check=False).strip():
        return False, f"{CARD_CFG} was absent before the speeds item and is still there: remove it by hand"
    return True, ""


def speeds_item(m: Mister, a, hskip, boot, itemdir, out, stopped):
    """One core load per --speeds position, the setting written into the card's config first; each
    load must boot the hard disk (the image copy gets one more boot row per load), and then SPEED.COM
    measures the CPU's speed in the guest -> (verdict, detail, collected: stopped() already took the
    screenshots and the UART). The measured speeds are judged against each other (judge_speeds)."""
    sel = a.speeds
    runs = []
    if m.sh(f"test -e {CARD_CFG_BAK} && echo there", check=False).strip():
        return "FAIL", (f"{CARD_CFG_BAK} is already on the card (an earlier speeds run did not restore "
                        f"it): the item did not touch {CARD_CFG}. Put the backup back by hand "
                        f"(cp {CARD_CFG_BAK} {CARD_CFG} && rm {CARD_CFG_BAK}) and run again"), False
    had = m.sh(f"test -f {CARD_CFG} && echo yes", check=False).strip() == "yes"
    orig = cfg_sum(m) if had else ""
    if had and not orig and not m.dry:
        return "FAIL", f"{CARD_CFG} cannot be read (no sha256): the item did not touch it", False
    if had:
        m.sh(f"cp {CARD_CFG} {CARD_CFG_BAK}")
    failed = None
    try:
        for k, pos in enumerate(sel, 1):
            name = SPEED_LABELS.get(pos, f"position {pos}")
            cfg_set_speed(m, pos)
            log(out, f"speeds: load {k} of {len(sel)}: CPU Speed {name} (position {pos})")
            m.sh(f"echo 'load_core {REMOTE_MGL}' > /dev/MiSTer_cmd")
            time.sleep(0 if m.dry else boot)
            ok, d = boot_guard(m, a, hskip, k, len(sel), boot)
            m.sh("echo screenshot > /dev/MiSTer_cmd", check=False)
            if not ok:
                failed = stopped(f"CPU Speed {name}: {d}") + (True,)
                break
            log(out, f"speeds: CPU Speed {name}: {d}")
            text = speed_capture(m, a, hskip, k, itemdir)
            m.sh("echo screenshot > /dev/MiSTer_cmd", check=False)
            if not m.dry and not (text and "END:SPEED" in text):
                failed = stopped(f"CPU Speed {name}: SPEED.COM did not finish within {SPEED_TIMEOUT_S}s "
                                 f"({SPEED_CAPTURE.format(k=k)} {'incomplete' if text else 'absent'}); "
                                 f"see the screenshots") + (True,)
                break
            runs.append((pos, text))
            log(out, f"speeds: CPU Speed {name}: SPEED captured")
    finally:
        restored, why = restore_cfg(m, had, orig)
        if not restored:
            log(out, f"speeds: {why}")
    if not restored:
        return "FAIL", (failed[1] + "; " if failed else "") + why, bool(failed and failed[2])
    if failed:
        return failed
    time.sleep(0 if m.dry else SHOT_SETTLE_S)
    if m.dry:
        return "DRY", "dry run", False
    ok, detail = judge_speeds(runs)
    return ("PASS" if ok else "FAIL"), detail, False


def run_item(m: Mister, item, a, sc, prep, out):
    """Boot the core on a fresh image copy, drive it, collect. Returns (verdict, detail). A
    ttyS1 reader the item started is stopped however the item ends (its capture fetched when it can be)."""
    try:
        return _run_item(m, item, a, sc, prep, out)
    finally:
        if m.uart_pids:
            try:
                m.get(f"{REMOTE_TMP}/uart.bin", out / item / "uart.bin")
            except Exception:
                pass
            stop_uart(m)


def _run_item(m: Mister, item, a, sc, prep, out):
    hskip = prep.get("skip", 0)          # an HDI container's front header, for the guest-side reads
    itemdir = out / item
    itemdir.mkdir(parents=True, exist_ok=True)
    m.sh(f"cp {GAMES}/{TAG}-hdd.base {GAMES}/{TAG}-hdd.img")
    m.created.append(f"{GAMES}/{TAG}-hdd.img")
    for n, base in (("fdd0", prep.get("fdd0")), ("fdd1", prep.get("fdd1"))):
        if base:
            m.sh(f"cp {GAMES}/{TAG}-{n}.base {GAMES}/{TAG}-{n}.img")
            m.created.append(f"{GAMES}/{TAG}-{n}.img")
    cfg = (sc.get(item, {}) if sc else {}).get("config_default")
    if cfg is None and item in ("cpusuite", "speeds") and re.search(rb"(?m)^REM DEFAULT\d+\r?$",
                                                                   prep["config_sys"]):
        cfg = 0          # the programs enter protected mode themselves: no EMM386 (profile 0, noemm)
    if cfg is not None:
        local = itemdir / "CONFIG.SYS"
        local.write_bytes(set_default_profile(prep["config_sys"], cfg))
        m.put(local, f"{REMOTE_TMP}/CONFIG.{item}")
        m.sh(f"python3 {REMOTE_TMP}/fatimg.py {GAMES}/{TAG}-hdd.img "
             f"{'--partition %d ' % a.partition if a.partition is not None else ''}"
             f"{'--skip %d ' % hskip if hskip else ''}--put CONFIG.SYS {REMOTE_TMP}/CONFIG.{item}")
    mgl = mgl_text(f"{TAG}-hdd.img", f"{TAG}-fdd0.img" if prep.get("fdd0") else None,
                   f"{TAG}-fdd1.img" if prep.get("fdd1") else None,
                   f"{TAG}-cd.img" if prep.get("cd") else None, a.pack)
    m.write(mgl, REMOTE_MGL)
    since = card_now(m)
    before = set(m.sh(f"ls {SHOTS} 2>/dev/null || true").split())
    if a.uart:
        start_uart(m)
    boot = (sc.get(item, {}).get("boot_wait") if sc else None) or a.boot_wait

    def stopped(why):
        m.sh("echo screenshot > /dev/MiSTer_cmd", check=False)
        time.sleep(0 if m.dry else SHOT_SETTLE_S)
        collect_shots(m, a, before, since, itemdir)
        if a.uart:
            m.get(f"{REMOTE_TMP}/uart.bin", itemdir / "uart.bin")
            stop_uart(m)
        return "FAIL", why

    if item == "speeds":
        verdict, detail, collected = speeds_item(m, a, hskip, boot, itemdir, out, stopped)
        if collected:
            return verdict, detail
        collect_shots(m, a, before, since, itemdir)
        if a.uart:
            m.get(f"{REMOTE_TMP}/uart.bin", itemdir / "uart.bin")
            stop_uart(m)
        return verdict, detail
    log(out, f"{item}: load_core")
    m.sh(f"echo 'load_core {REMOTE_MGL}' > /dev/MiSTer_cmd")
    time.sleep(0 if m.dry else boot)
    verdict, detail = "PASS", ""

    def type_(s):
        m.sh(f"python3 {REMOTE_TMP}/ztype.py {shlex.quote(s)}")

    nboot = a.boot_count if item == "boot-loop" else 1
    if not a.no_boot_check:
        ok, d = boot_guard(m, a, hskip, 1, nboot, boot)
        if not ok:
            return stopped(d)
        log(out, f"{item}: {d}")

    if item == "boot-loop":
        for k in range(2, nboot + 1):
            m.sh("echo screenshot > /dev/MiSTer_cmd", check=False)   # the DOS prompt before reset k
            ok, d = osd_reset(m, a, k, itemdir, out)
            if not ok:
                return stopped(d)
            log(out, f"{item}: boot {k} of {nboot}: OSD reset")
            time.sleep(0 if m.dry else boot)
            ok, d = boot_guard(m, a, hskip, k, nboot, boot)
            if not ok:
                return stopped(d)
            log(out, f"{item}: {d}")
        m.sh("echo screenshot > /dev/MiSTer_cmd", check=False)
        time.sleep(0 if m.dry else SHOT_SETTLE_S)
        collect_shots(m, a, before, since, itemdir)
        verdict = "DRY" if m.dry else "PASS"
        detail = "dry run" if m.dry else (f"{nboot} boots (the core load and {nboot - 1} OSD resets) "
                                          f"each ran the hard disk's AUTOEXEC.BAT; look at the screenshots")
    elif item in ("probe", "probe-cda"):
        type_("cd \\\n")
        type_("RUNINTEG /PLAY\n" if item == "probe-cda" else "RUNINTEG\n")
        deadline = time.time() + a.probe_timeout
        exp = expected_captures(prep["manifests"], item == "probe-cda")
        cdcap = f"INTEG_{a.cd_drive[0].upper()}.TXT" if a.cd else None
        names = ["INTEG_OK.TXT"] + exp + (["INTEG_P.TXT"] if item == "probe-cda" else [])   # written last, so read first
        if item == "probe-cda" and cdcap in exp:
            # While CD-DA plays NECCD.SYS fails data reads: MS-DOS CD-ROM Extensions 2.1 driver spec.
            exp = [e for e in exp if e != cdcap]
        caps = {}
        while True:
            time.sleep(0 if m.dry else 20)
            m.sh("echo screenshot > /dev/MiSTer_cmd")      # what the guest shows while INTEG runs (a hang is visible)
            caps = {}
            for n in names:
                t = m.sh(cat_cmd(a, hskip, n), check=False)
                caps[n] = t or None
            if m.dry or caps.get("INTEG_OK.TXT") or time.time() > deadline:
                break
        for n, t in caps.items():
            if t:
                (itemdir / n).write_text(t)
        if not m.dry:
            collect_shots(m, a, before, since, itemdir)
        ok, detail = judge_probe(caps, exp, item == "probe-cda") if not m.dry else (True, "dry run")
        if item == "probe-cda" and not m.dry and cdcap and caps.get(cdcap):
            r = parse_integ(caps[cdcap])
            detail += (f"; CD verify under CD-DA (informational - NECCD.SYS refuses data reads while audio plays, "
                       f"as the MSCDEX driver spec requires): FAILS={r['fails']}, " + ((r['bad'][0] if r['bad'] else 'no rows')))
        verdict = "DRY" if m.dry else ("PASS" if ok else "FAIL")
    elif item == "crt31k":
        type_("cd \\\n")
        type_("CRT31K > CRT31K.TXT\n")
        t0 = time.time()
        text = None
        while True:
            time.sleep(0 if m.dry else 3)
            m.sh("echo screenshot > /dev/MiSTer_cmd")     # the 24 -> 31 -> 24 kHz switches on HDMI
            if time.time() - t0 > 25 or m.dry:
                text = m.sh(cat_cmd(a, hskip, "CRT31K.TXT"), check=False) or None
                if m.dry or (text and "END:CRT31K" in text) or time.time() - t0 > 90:
                    break
        if text:
            (itemdir / "CRT31K.TXT").write_text(text)
        if not m.dry:
            collect_shots(m, a, before, since, itemdir)
        ok, detail = judge_crt31k(text) if not m.dry else (True, "dry run")
        verdict = "DRY" if m.dry else ("PASS" if ok else "FAIL")
    elif item == "cpusuite":
        type_("cd \\\n")
        type_("CPUSUITE\n" if a.cpusuite_passes == 1 else f"CPUSUITE /P{a.cpusuite_passes}\n")
        t0 = time.time()
        deadline = t0 + a.cpusuite_timeout
        text = None
        while True:
            time.sleep(0 if m.dry else 15)
            m.sh("echo screenshot > /dev/MiSTer_cmd")
            text = m.sh(cat_cmd(a, hskip, "CPUSUITE.TXT"), check=False) or None
            if m.dry or (text and "CPUSUITE END" in text) or time.time() > deadline or \
                    (not text and time.time() - t0 > 90):
                break
        if text:
            (itemdir / "CPUSUITE.TXT").write_text(text)
        if not m.dry:
            collect_shots(m, a, before, since, itemdir)
        ok, detail = judge_cpusuite(text, prep["cpusuite"], a.cpusuite_passes) if not m.dry else (True, "dry run")
        verdict = "DRY" if m.dry else ("PASS" if ok else "FAIL")
    else:
        s = sc[item]
        every = s.get("shot_every", 15)
        sched = shot_schedule(s)
        for step in s["steps"]:
            op = step[0]
            if op == "type":
                type_(step[1])
            elif op == "wait":
                time.sleep(0 if m.dry else float(step[1]))
            elif op == "click":
                m.sh(f"python3 {REMOTE_TMP}/zclick.py " + " ".join(str(x) for x in step[1:]))
            elif op == "key":
                type_(f"~k{int(step[1])};")
        n = len(sched)
        card_t0 = card_now(m)
        t0 = time.time()
        for t in sched:          # an absolute schedule: ssh latency does not accumulate
            time.sleep(0 if m.dry else max(0.0, t0 + t - time.time()))
            m.sh("echo screenshot > /dev/MiSTer_cmd")
        time.sleep(0 if m.dry else 3)
        shots = collect_shots(m, a, before, since, itemdir)
        if m.dry:
            return "DRY", "dry run"
        times = shot_times(shots, card_t0, sched)
        if len(shots) < max(3, n // 2):
            return "FAIL", f"only {len(shots)} screenshots came back of {n} requested"
        ok1, d1 = check_motion(shots, s.get("max_static_s", 60), every, s.get("min_changes", 3), times)
        detail = d1
        if not ok1:
            verdict = "FAIL"
        okc, dc = check_content(shots)
        if not okc:
            verdict = "FAIL"
            detail += f"; BLACK: {dc}"
        refs = list(s.get("known_frames") or []) + ([s["known_frame"]] if s.get("known_frame") else [])
        for ref in refs:
            refp = Path(a.refs or ".") / ref["ref"]
            if a.record_refs:
                by = ref.get("by_s", s.get("run", 180))
                idx = min(range(len(shots)), key=lambda i: abs(times[i] - by))
                Path(a.refs).mkdir(parents=True, exist_ok=True)
                shutil.copyfile(shots[idx], refp)
                detail += f"; RECORDED {refp.name} from shot {idx} (look at it before trusting it)"
            elif not refp.exists():
                detail += f"; known frame SKIPPED: {refp} does not exist (--record-refs from a good build)"
                if verdict == "PASS":
                    verdict = "SKIP-FRAME"
            else:
                ok2, d2 = check_known_frame(shots, refp, ref.get("max_diff", 12.0), every,
                                            ref.get("not_before_s", 0), ref.get("until_s"), times)
                detail += "; " + d2
                if not ok2:
                    verdict = "FAIL"
    if a.uart:
        m.get(f"{REMOTE_TMP}/uart.bin", itemdir / "uart.bin")
        stop_uart(m)
    return verdict, detail


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--rbf", help="the test RBF")
    ap.add_argument("--hdd-image", help="your HDD image (host path; a COPY is patched and uploaded)")
    ap.add_argument("--partition", type=int, default=None, help="MBR partition holding the DOS volume (default: auto - a bare volume, else partition 0)")
    ap.add_argument("--hdd-drive", default="C:", help="the letter the guest gives the HDD (a disk that boots as A: needs --hdd-drive A:)")
    ap.add_argument("--hdd-under", help="restrict the HDD manifest to a directory (e.g. GAMES\\DOOM)")
    ap.add_argument("--hdd-largest", type=int, default=8)
    ap.add_argument("--fdd0", help="a floppy image (raw; mounted as drive A:)")
    ap.add_argument("--fdd1", help="a second floppy image (drive B:)")
    ap.add_argument("--cd", help="a CD image (iso/pcd/raw) mounted on hps_io slot 4")
    ap.add_argument("--cd-layout", choices=("iso", "pcd", "raw"), default="pcd")
    ap.add_argument("--cd-drive", default="E:", help="the letter MSCDEX gives the CD in the guest")
    ap.add_argument("--max-bytes", type=int, default=2 << 20, help="bytes checked per file")
    ap.add_argument("--pack", default="pc98pack-xe10.bin", help="the pack already on the MiSTer (games/PC9821/)")
    ap.add_argument("--items", default=",".join(DEFAULT_ITEMS), help=f"comma list (default {','.join(DEFAULT_ITEMS)})")
    ap.add_argument("--scenarios", help="JSON: per game item boot_wait/steps/run/checks")
    ap.add_argument("--refs", help="directory of known-frame reference PNGs (yours; never committed)")
    ap.add_argument("--record-refs", action="store_true", help="write the known frames instead of checking them")
    ap.add_argument("--uart", action="store_true", help="capture /dev/ttyS1 (trace builds)")
    ap.add_argument("--boot-wait", type=int, default=40, help="seconds from load_core to the DOS prompt")
    ap.add_argument("--probe-timeout", type=int, default=900)
    ap.add_argument("--cpusuite-passes", type=int, default=1, help="cpusuite: run the whole pack N times (CPUSUITE /P:N)")
    ap.add_argument("--cpusuite-timeout", type=int, default=600,
                    help="cpusuite: seconds from typing CPUSUITE to giving up on its END row")
    ap.add_argument("--boot-check-timeout", type=int, default=60, metavar="SECONDS",
                    help="the boot check: how long past the boot wait to wait for the hard disk's AUTOEXEC.BAT "
                         "to have run (default 60)")
    ap.add_argument("--no-boot-check", action="store_true",
                    help="do not patch AUTOEXEC.BAT or check that each boot ran it (a disk whose shell skips "
                         "AUTOEXEC.BAT; the items then cannot tell a BIOS that did not boot the disk)")
    ap.add_argument("--speeds", type=lambda v: [int(x) for x in v.split(",") if x.strip()],
                    default=[1, 2, 3], metavar="P,P,...",
                    help="speeds: OSD CPU Speed list positions, one core load each (default 1,2,3 = "
                         "33, 25 and 16 MHz; 5 = 8 MHz)")
    ap.add_argument("--boot-count", type=int, default=6, metavar="N",
                    help="boot-loop: boots in all, the core load's included (N-1 OSD resets; default 6)")
    ap.add_argument("--osd-reset-downs", type=int, metavar="N",
                    help="boot-loop: Down presses from the OSD main page's top row to 'Reset and close OSD' "
                         "on this build (it depends on the build profile; count it on an HDMI capture)")
    ap.add_argument("--osd-verify", metavar="CMD|counted",
                    help="boot-loop: a host command run after the Downs and before each Enter; exit 0 means the "
                         "highlighted row is 'Reset and close OSD' (env ZREG_OSD_ROW, ZREG_OSD_DOWNS, ZREG_BOOT, "
                         "ZREG_HOST, ZREG_OUT). 'counted': the count was verified on a capture for this RBF")
    ap.add_argument("--host", default=os.environ.get("MISTER_HOST", "root@MiSTer"),
                    help="ssh destination (default $MISTER_HOST, else root@MiSTer)")
    ap.add_argument("--password", default=os.environ.get("MISTER_PASS", "1"),
                    help="password auth via sshpass (default $MISTER_PASS, else 1 - the stock MiSTer "
                         "root password; an empty value uses ssh keys)")
    ap.add_argument("--out", help="results directory (default .build/mister-regress/<time>)")
    ap.add_argument("--lock-wait", type=int, default=0, metavar="SECONDS",
                    help="wait up to this long for another run's lock on the card (default: refuse)")
    ap.add_argument("--lock-poll", type=float, default=30, metavar="SECONDS",
                    help="how often --lock-wait asks for the lock (default 30; a back-to-back loop on the card "
                         "re-takes it within seconds of releasing it)")
    ap.add_argument("--go", action="store_true", help="actually touch the MiSTer (otherwise: print the plan)")
    ap.add_argument("--keep", action="store_true",
                    help="do not clean up (debugging); the card's lock is kept too, so later runs "
                         f"wait on it until it is removed by hand (rm -rf {LOCK})")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args(argv)
    if a.selftest:
        return selftest()
    if not (a.rbf and a.hdd_image):
        ap.error("--rbf and --hdd-image are required")
    if a.record_refs and not a.refs:
        ap.error("--record-refs writes the known frames into --refs DIR: give --refs")
    if a.fdd0 and a.hdd_drive.upper() == "A:":
        ap.error("the HDD is drive A: here, which the floppy would also be; no floppy with --hdd-drive A:")
    items = [i for i in a.items.split(",") if i]
    for i in items:
        if i not in ITEMS:
            ap.error(f"unknown item {i}")
    sc = load_scenarios(a.scenarios) if a.scenarios else {}
    out = Path(a.out) if a.out else ROOT / ".build/mister-regress" / (
        f"{time.strftime('%Y%m%d-%H%M%S')}-{host_slug(a.host)}-{os.getpid()}")
    out.mkdir(parents=True, exist_ok=True)

    fatimg = _load_fatimg()
    _load_integ_manifest()
    skip = container_skip(Path(a.hdd_image))
    if skip:
        log(out, f"{a.hdd_image}: HDI container, data starts at {skip} bytes")
    sel = {"largest": a.hdd_largest, "max_bytes": a.max_bytes, "under": a.hdd_under,
           "partition": a.partition, "skip": skip}
    with open(a.hdd_image, "rb") as f:
        fs = fatimg.Fat(f, fatimg.locate_volume(f, a.partition, None, skip))
        rd = lambda n: fs.read_file(fs.find(n), 1 << 20) if fs.find(n) else None
        ae, cfg_sys = rd("AUTOEXEC.BAT"), rd("CONFIG.SYS")
    boot_files = {} if a.no_boot_check else boot_check_files(ae, cfg_sys)
    if "CONFIG.SYS" in boot_files:
        log(out, f"boot check: CONFIG.SYS loads SELSYS; the marker line goes into its "
                 f"{mark_selsys(cfg_sys)[1]} 'REM .BAT' section(s) as well as AUTOEXEC.BAT")
        cfg_sys = boot_files["CONFIG.SYS"]       # a per-item profile (set_default_profile) keeps the marks
    if boot_files:
        sel["exclude"] = sorted(boot_files)
    manifests = {a.hdd_drive.upper(): manifest_for(Path(a.hdd_image), a.hdd_drive.upper(), "fat", sel)}
    if a.fdd0:
        manifests["A:"] = manifest_for(Path(a.fdd0), "A:", "fat", {"largest": 99, "max_bytes": a.max_bytes})
    if a.cd:
        manifests[a.cd_drive.upper()] = manifest_for(
            Path(a.cd), a.cd_drive.upper(), "cd", {"largest": 6, "max_bytes": a.max_bytes, "layout": a.cd_layout})
    patched = out / "hdd.patched.img"
    files = probe_files(manifests)
    cpus_names = []
    if "cpusuite" in items:
        cf, cpus_names = cpusuite_files()
        files.update(cf)
    if "crt31k" in items:
        files.update(crt31k_files())
    if "speeds" in items:
        files.update(speed_files())
    files.update(boot_files)
    if a.go:
        log(out, f"patching a COPY of {a.hdd_image} -> {patched}")
        patch_hdd(Path(a.hdd_image), patched, files, a.partition, None, skip)
    else:
        log(out, f"(dry run) would patch a COPY of {a.hdd_image} -> {patched} with {sorted(files)}")
    prep = {"config_sys": cfg_sys or b"", "manifests": manifests, "cd": bool(a.cd), "fdd0": bool(a.fdd0), "fdd1": bool(a.fdd1),
            "cpusuite": cpus_names, "skip": skip}

    runnable, skipped = [], []
    for it in items:
        why = None
        if it == "probe-cda" and not a.cd:
            why = "needs --cd"
        why = why or item_needs(it, sc, a)
        (skipped if why else runnable).append((it, why))
    log(out, "plan: run " + (", ".join(i for i, _ in runnable) or "nothing") +
        ("; skip " + "; ".join(f"{i} ({w})" for i, w in skipped) if skipped else ""))
    m = Mister(a.host, a.password, dry=not a.go)
    results = {i: ("SKIP", w) for i, w in skipped}

    locked = False
    try:
        if a.go:
            held = take_lock(m, a.lock_wait, lambda msg: log(out, msg), a.lock_poll)
            if not held.startswith("got"):
                raise SystemExit(f"the MiSTer is locked by another run ({held}); not touching it")
            locked = True
            busy = m.sh("ls /dev/MiSTer_cmd >/dev/null 2>&1 && echo ok", check=False).strip()
            if busy != "ok":
                raise SystemExit("/dev/MiSTer_cmd missing: is Main_MiSTer running?")
        m.sh(f"mkdir -p {REMOTE_TMP} {GAMES} /media/fat/_Computer")
        for f in ("ztype.py", "zclick.py"):
            m.put(ROOT / "tools/mister" / f, f"{REMOTE_TMP}/{f}")
        for f in ("fatimg.py", "integ_manifest.py"):
            m.put(DOCS_ROOT / "tools/hwprobe/integ" / f, f"{REMOTE_TMP}/{f}")
        m.put(a.rbf, REMOTE_RBF)
        m.put(patched, f"{GAMES}/{TAG}-hdd.base")
        if a.fdd0:
            m.put(a.fdd0, f"{GAMES}/{TAG}-fdd0.base")
        if a.fdd1:
            m.put(a.fdd1, f"{GAMES}/{TAG}-fdd1.base")
        if a.cd:
            m.put(a.cd, f"{GAMES}/{TAG}-cd.img")
        for it, _ in runnable:
            try:
                results[it] = run_item(m, it, a, sc, prep, out)
            except Exception as e:                       # one item's failure must not skip the cleanup
                results[it] = ("FAIL", f"runner error: {e}")
            log(out, f"{it}: {results[it][0]} - {results[it][1]}")
    finally:
        if a.go and locked and not a.keep:
            leftovers = cleanup(m, out)
            if leftovers:
                results["cleanup"] = ("FAIL", "left on the MiSTer: " + ", ".join(leftovers))
        if a.go and locked and not a.keep:
            m.sh(f"rm -rf {LOCK}", check=False)
        if not a.go:
            (out / "plan.txt").write_text("\n".join(f"{k}: {v}" for k, v in m.plan) + "\n")
            print(f"\ndry run: {len(m.plan)} remote actions listed in {out / 'plan.txt'}; nothing was touched (add --go)")
    (out / "results.json").write_text(json.dumps(results, indent=1))
    print("\n== mister_regress ==")
    for k, (v, d) in results.items():
        print(f"{v:10s} {k:12s} {d}")
    code, why = exit_status(results, items)
    for line in why:
        print(line)
    return code


NOT_PROVED = ("SKIP", "SKIP-FRAME")


def exit_status(results: dict, items: list) -> tuple[int, list]:
    """(exit code, the lines saying why) for a finished run. 1 when anything FAILed, when an item the
    run was asked for (--items, or the default plan) ended SKIP or SKIP-FRAME, or when nothing was
    run at all: a skipped item proved nothing, and a run whose exit code is read (the release
    checklist, a script) must not report it as a pass. 0 otherwise. The table above is unchanged."""
    why = []
    bad = [k for k, (v, _) in results.items() if v == "FAIL"]
    if bad:
        why.append("EXIT 1: FAILED: " + ", ".join(bad))
    unproved = [k for k in items if k in results and results[k][0] in NOT_PROVED]
    if unproved:
        why.append("EXIT 1: requested but NOT PROVED (" + "/".join(NOT_PROVED) + "): "
                   + ", ".join(f"{k} ({results[k][0]}: {results[k][1]})" for k in unproved))
    if not items or all(k in results and results[k][0] in NOT_PROVED for k in items):
        why.append("EXIT 1: no requested item was run")
    return (1 if why else 0), why


def cleanup(m: Mister, out: Path):
    """Remove everything the run created and VERIFY it is gone. Returns what is still there."""
    log(out, "cleanup")
    stop_uart(m)
    m.sh(f"echo 'load_core {MENU}' > /dev/MiSTer_cmd", check=False)
    paths = sorted(set(m.created))
    for p in paths:
        if not (TAG in Path(p).name.lower() or p.startswith(REMOTE_TMP + "/") or (
                str(Path(p).parent) == SHOTS and own_shot(Path(p).name, m.shot_stems, ""))):
            raise AssertionError(f"cleanup refuses to remove a file it does not own: {p}")
    m.sh("rm -f " + " ".join(shlex.quote(p) for p in paths) + f" {REMOTE_MGL}", check=False)
    m.sh(f"rm -rf {REMOTE_TMP}", check=False)
    left = []
    for p in paths + [REMOTE_MGL, REMOTE_TMP]:
        if m.sh(f"test -e {shlex.quote(p)} && echo there", check=False).strip():
            left.append(p)
    if m.sh(f"test -e {CARD_CFG_BAK} && echo there", check=False).strip():
        left.append(f"{CARD_CFG_BAK} (the card's own {SETNAME}.CFG, saved by the speeds item: put it back)")
    return left


def selftest() -> int:
    try:
        from PIL import Image, ImageDraw
    except ImportError as e:
        print(f"SKIP: needs {e.name}")
        return 2
    rc = 0

    def check(c, what):
        nonlocal rc
        print(("ok:   " if c else "FAIL: ") + what)
        rc |= 0 if c else 1

    sel_cs = (b"DEVICE=A:\\TOOLS\\SELSYS\\SELSYS.EXE -k -m\r\nREM DEFAULT3\r\nREM WAIT5\r\n\r\n"
              b"REM .SYS [noemm - no EMM386]\r\nFILES=30\r\nSHELL=\\COMMAND.COM /P\r\n"
              b"REM .BAT\r\n@ECHO OFF\r\nPATH A:\\DOS;A:\\\r\n"
              b"REM .SYS [himem]\r\nDEVICE=A:\\DOS\\HIMEM.SYS\r\n"
              b"rem .bat\r\n@ECHO OFF\r\n"
              b"REM .SYS [full]\r\nDOS=HIGH,UMB\r\n"
              b"REM .BAT\r\n@ECHO OFF\r\nCD \\FILMTN\r\nFILMTNH\r\nREM .\r\n")
    want_cs = (b"DEVICE=A:\\TOOLS\\SELSYS\\SELSYS.EXE -k -m\r\nREM DEFAULT3\r\nREM WAIT5\r\n\r\n"
               b"REM .SYS [noemm - no EMM386]\r\nFILES=30\r\nSHELL=\\COMMAND.COM /P\r\n"
               b"REM .BAT\r\n" + BOOT_LINE + b"@ECHO OFF\r\nPATH A:\\DOS;A:\\\r\n"
               b"REM .SYS [himem]\r\nDEVICE=A:\\DOS\\HIMEM.SYS\r\n"
               b"rem .bat\r\n" + BOOT_LINE + b"@ECHO OFF\r\n"
               b"REM .SYS [full]\r\nDOS=HIGH,UMB\r\n"
               b"REM .BAT\r\n" + BOOT_LINE + b"@ECHO OFF\r\nCD \\FILMTN\r\nFILMTNH\r\nREM .\r\n")
    no_bat = b"DEVICE=A:\\SELSYS.EXE -k\r\nREM .SYS [a]\r\nFILES=30\r\nREM .SYS [b]\r\nFILES=20\r\n"

    with tempfile.TemporaryDirectory() as d:
        d = Path(d)

        def shot(i, kind):
            im = Image.new("RGB", (640, 400), (10, 10, 10))
            dr = ImageDraw.Draw(im)
            if kind == "moving":
                dr.rectangle([i * 17 % 600, 50, i * 17 % 600 + 30, 90], fill=(255, 255, 255))
            elif kind == "logo":
                dr.rectangle([100, 100, 540, 300], fill=(200, 30, 30))
            p = d / f"2026{i:04d}.png"
            im.save(p)
            return p

        moving = [shot(i, "moving") for i in range(12)]
        ok, msg = check_motion(moving, 60, 15, 3)
        check(ok, f"a moving sequence is not frozen ({msg})")
        frozen = [shot(100, "frozen")] * 12
        ok, msg = check_motion(frozen, 60, 15, 3)
        check(not ok, f"an identical-shot sequence IS frozen ({msg})")
        stall = moving[:4] + [moving[3]] * 8
        ok, msg = check_motion(stall, 60, 15, 3)
        check(not ok, f"a stall after motion is caught ({msg})")
        ok, msg = check_motion(stall, 150, 15, 3)
        check(ok, "the same stall passes with a longer allowance (the limit is per scenario)")
        blk = Image.new("RGB", (640, 400), (0, 0, 0))
        blk.save(d / "blk.png")
        check(not check_content([d / "blk.png"] * 12)[0], "an all-black sequence fails the content check")
        check(check_content([d / "blk.png", moving[0]])[0] and check_content(moving)[0],
              "a sequence with content passes the content check")
        flat = Image.new("RGB", (64, 40), (90, 90, 90))
        flat.save(d / "flat.png")
        check(is_black(frame_stats(d / "flat.png")), "a single-colour frame counts as blank")
        pal = Image.new("P", (16, 16)); pal.putpalette([0, 0, 0, 200, 0, 0] + [0] * 750); pal.putpixel((3, 3), 1)
        pal.save(d / "pal.png")
        check(frame_stats(d / "pal.png")[1] == 200, "a palette PNG decodes")
        ref = shot(200, "logo")
        ok, msg = check_known_frame(moving + [ref], ref, 12.0, 15)
        check(ok, f"the known frame is found among the shots ({msg})")
        ok, msg = check_known_frame(moving, ref, 12.0, 15)
        check(not ok, f"a sequence without it is rejected ({msg})")

        good = "INTEG BEGIN V1\r\nFILE C:\\A SIZE=1 CRC=1 WANT=1 BADBLK=00000000 OK\r\nINTEG END FAILS=0000\r\n"
        bad = ("INTEG BEGIN V1\r\nBAD  C:\\A OFF=00004200 BLK=00000021 GOT=1 WANT=2 DATA=00\r\n"
               "FILE C:\\A SIZE=1 CRC=1 WANT=1 BADBLK=00000001 FAIL\r\nINTEG END FAILS=0001\r\n")
        names = ["INTEG_C.TXT", "INTEG_WC.TXT"]
        caps = {"INTEG_C.TXT": good, "INTEG_WC.TXT": good, "INTEG_OK.TXT": "done"}
        check(judge_probe(caps, names, False)[0], "judge: clean captures pass")
        caps2 = dict(caps, **{"INTEG_C.TXT": bad})
        ok, msg = judge_probe(caps2, names, False)
        check(not ok and "OFF=00004200" in msg, f"judge: a BAD row fails the run and names the offset ({msg})")
        check(not judge_probe(dict(caps, **{"INTEG_OK.TXT": None}), names, False)[0], "judge: a run with no INTEG_OK.TXT fails")
        check(not judge_probe(dict(caps, **{"INTEG_WC.TXT": "INTEG BEGIN V1\r\n"}), names, False)[0], "judge: a capture with no END row (probe died) fails")
        capsp = dict(caps, **{"INTEG_P.TXT": "PLAY NOMSCDEX\r\n"})
        check(not judge_probe(capsp, names, True)[0], "judge: CD-DA that never played fails the cda item")
        capsp = dict(caps, **{"INTEG_P.TXT": "PLAY OK DRV=04 TRACK=02 START=00051000 SECTORS=00000100\r\nINTEG END FAILS=0000\r\n"})
        check(judge_probe(capsp, names, True)[0], "judge: CD-DA playing passes")


        raw = d / "raw.img"
        payload = bytes((i * 3 + 7) & 0xFF for i in range(512 * 17 * 2 * 1))
        raw.write_bytes(payload)
        check(container_skip(raw) == 0, "container: a raw image with no header has no skip")
        hdr = bytearray(4096)
        struct.pack_into("<8I", hdr, 0, 0, 0, 4096, len(payload), 512, 17, 2, 1)
        hdi = d / "good.hdi"
        hdi.write_bytes(bytes(hdr) + payload)
        check(container_skip(hdi) == 4096, "container: a valid HDI reports its HeaderSize")
        bad = bytearray(hdr)
        struct.pack_into("<I", bad, 0, 1)
        (d / "rsv.hdi").write_bytes(bytes(bad) + payload)
        check(container_skip(d / "rsv.hdi") == 0, "container: reserved != 0 falls back to raw")
        bad = bytearray(hdr)
        struct.pack_into("<I", bad, 8, 4097)
        (d / "odd.hdi").write_bytes(bytes(bad) + payload)
        check(container_skip(d / "odd.hdi") == 0, "container: a HeaderSize that is not whole sectors falls back")
        bad = bytearray(hdr)
        struct.pack_into("<I", bad, 12, len(payload) + 512)
        (d / "size.hdi").write_bytes(bytes(bad) + payload)
        check(container_skip(d / "size.hdi") == 4096, "container: a DataSize that disagrees is still an HDI (NP2kai)")
        bad = bytearray(hdr)
        struct.pack_into("<I", bad, 28, 2)
        (d / "geom.hdi").write_bytes(bytes(bad) + payload)
        check(container_skip(d / "geom.hdi") == 4096, "container: a geometry that disagrees with DataSize is still an HDI (NP2kai)")
        bad = bytearray(hdr)
        struct.pack_into("<I", bad, 24, 0)
        (d / "heads0.hdi").write_bytes(bytes(bad) + payload)
        check(container_skip(d / "heads0.hdi") == 0, "container: a zero geometry field falls back")
        ok_txt = ("CPUSUITE BEGIN V1 PROGRAMS=2 PASSES=1\r\naaa PASS\r\nbbb PASS triple fault\r\n"
                  "CPUSUITE END PASSES=1 RUN=2 PASS=2 FAIL=0\r\n")
        check(judge_cpusuite(ok_txt, ["aaa", "bbb"], 1)[0], "cpusuite: every program PASS and the END row passes")
        bad_txt = ok_txt.replace("bbb PASS triple fault", "bbb FAIL verdict=FF").replace("PASS=2 FAIL=0", "PASS=1 FAIL=1")
        ok, msg = judge_cpusuite(bad_txt, ["aaa", "bbb"], 1)
        check(not ok and "bbb (verdict=FF)" in msg, f"cpusuite: a FAIL row fails the item and names it ({msg})")
        hang = "CPUSUITE BEGIN V1 PROGRAMS=2 PASSES=1\r\naaa PASS\r\nbbb "
        ok, msg = judge_cpusuite(hang, ["aaa", "bbb"], 1)
        check(not ok and "stopped in bbb" in msg, f"cpusuite: a run that hangs names the program it hung in ({msg})")
        short = ok_txt.replace("RUN=2", "RUN=1")
        check(not judge_cpusuite(short, ["aaa", "bbb"], 1)[0], "cpusuite: an END row with too few programs fails")
        check(not judge_cpusuite(ok_txt, ["aaa", "bbb", "ccc"], 1)[0], "cpusuite: a program of the pack with no row fails")
        two = ("CPUSUITE BEGIN V1 PROGRAMS=1 PASSES=2\r\naaa PASS\r\naaa PASS\r\nCPUSUITE END PASSES=2 RUN=2 PASS=2 FAIL=0\r\n")
        check(judge_cpusuite(two, ["aaa"], 2)[0] and not judge_cpusuite(two, ["aaa"], 3)[0], "cpusuite: passes are counted")
        check(not judge_cpusuite(None, ["aaa"], 1)[0], "cpusuite: no result file fails")
        cpu = ("CPUSUITE BEGIN V1 PROGRAMS=2 PASSES=1\r\nCPUSUITE CPU ac=1 cpuid=none bda486=0420 detail=dma "
               "resetdx=00000420\r\naaa PASS\r\nbbb FAIL verdict=FF data=00000001 eax=000000FF\r\n"
               "CPUSUITE END PASSES=1 RUN=2 PASS=1 FAIL=1\r\n")
        r = parse_cpusuite(cpu)
        check(r["cpu"] == {"ac": "1", "cpuid": "none", "bda486": "0420", "detail": "dma", "resetdx": "00000420"}
              and r["pending"] is None and r["end"]["SKIP"] == 0
              and r["rows"][1] == ("bbb", "FAIL", "verdict=FF data=00000001 eax=000000FF"),
              "cpusuite: the CPU row and a FAIL row's detail parse")
        check(judge_cpusuite(cpu.replace("bbb FAIL verdict=FF data=00000001 eax=000000FF", "bbb PASS")
                             .replace("PASS=1 FAIL=1", "PASS=2 FAIL=0"), ["aaa", "bbb"], 1)[0],
              "cpusuite: the CPU row does not disturb the verdict")
        resumed = (hang + "\r\nCPUSUITE BEGIN V1 PROGRAMS=2 PASSES=1 FROM=bbb\r\n"
                   "CPUSUITE CPU ac=1 cpuid=none bda486=0420 detail=dma resetdx=00000420\r\nbbb SKIP\r\n"
                   "CPUSUITE END PASSES=1 RUN=0 PASS=0 FAIL=0 SKIP=1\r\n")
        r = parse_cpusuite(resumed)
        check(r["skipped"] == ["bbb"] and r["end"] == {"PASSES": 1, "RUN": 0, "PASS": 0, "FAIL": 0, "SKIP": 1}
              and r["rows"] == [("aaa", "PASS", "")] and r["begin"] == (2, 1),
              "cpusuite: a resumed file (appended, /FROM + /SKIP) keeps the first run's rows and reads SKIP=")
        check(not judge_cpusuite(resumed, ["aaa", "bbb"], 1)[0], "cpusuite: a run that skipped a program does not pass")
        check("cpusuite" in DEFAULT_ITEMS, "cpusuite: in the default set")
        docs_missing = []
        crt31k_cap = DOCS_ROOT / "docs/probes/CRT31K.TXT"
        if crt31k_cap.is_file() and (CRT31K / "crt31k_decode.py").is_file():
            cap = crt31k_cap.read_text()
            ok, msg = judge_crt31k(cap)
            check(ok, f"crt31k: the Xe10's own capture passes ({msg})")
            old = cap.replace("ticks=306930", "ticks=366433")      # 31K rows at the 24 kHz dot clock
            check(not judge_crt31k(old)[0], "crt31k: a 31 kHz run at the 24 kHz dot clock fails")
            check(not judge_crt31k(cap.replace("END:CRT31K", ""))[0], "crt31k: an unfinished run fails")
            check(not judge_crt31k(cap.replace("now=00", "now=01"))[0], "crt31k: an unrestored 0x09A8 fails")
        else:
            docs_missing.append("CRT31K.TXT/crt31k_decode.py")
            print(f"SKIP: CRT31K capture/decoder not found under {DOCS_ROOT} (set PC9821_DOCS): "
                  "the crt31k cases did not run")
        check("crt31k" not in DEFAULT_ITEMS, "crt31k: not in the default set")

        cs = b"DEVICE=X\r\nREM DEFAULT3\r\nREM WAIT5\r\n"
        check(set_default_profile(cs, 0) == b"DEVICE=X\r\nREM DEFAULT0\r\nREM WAIT5\r\n", "config: DEFAULTn rewritten, CRLF and every other byte kept")
        try:
            set_default_profile(b"nothing\r\n", 0)
            check(False, "config: a CONFIG.SYS without the line is refused")
        except SystemExit:
            check(True, "config: a CONFIG.SYS without the line is refused")
        sc = {"doom": {"steps": [["type", "?"]]}, "th05": {"steps": [["type", "th5\n"]]}}
        check(item_needs("doom", sc) is not None, "scenario: a '?' placeholder is a SKIP, not a pass")
        check(item_needs("th05", sc) is None and item_needs("rusty", sc) is not None, "scenario: filled items run, absent ones skip")

        mtools = all(shutil.which(t) for t in ("mformat", "mcopy"))
        have_integ = _have_integ_tools()
        if not mtools:
            print("SKIP: mtools (mformat, mcopy) not installed: the image-patch, manifest and SELSYS cases did not run")
        if not have_integ:
            docs_missing.append("fatimg/integ_manifest")
            print(f"SKIP: fatimg/integ_manifest not found under {_integ_dir()} (set PC9821_DOCS): "
                  "the image-patch, manifest and SELSYS cases did not run")
        if mtools and have_integ:
            fatimg = _load_fatimg()
            img = d / "disk.img"
            subprocess.run(["mformat", "-C", "-i", str(img), "-t", "400", "-h", "4", "-s", "32", "::"], check=True, capture_output=True)
            src = d / "game.bin"
            src.write_bytes(os.urandom(70_000))
            subprocess.run(["mcopy", "-i", str(img), str(src), "::GAME.BIN"], check=True, capture_output=True)
            orig = img.read_bytes()
            man = {"C:": manifest_for(img, "C:", "fat", {"largest": 4, "max_bytes": 1 << 20, "under": None, "partition": None})}
            files = probe_files(man)
            cp = d / "copy.img"
            patch_hdd(img, cp, files, None, None, 0)
            check(img.read_bytes() == orig, "patch: the ORIGINAL image is byte-identical after patching")
            with open(cp, "rb") as f:
                fs = fatimg.Fat(f, 0)
                got = {n: fs.cat(n) for n in files}
            check(got == files, "patch: every probe file reads back from the copy")
            fsck = shutil.which("fsck.fat")
            if fsck:
                check(subprocess.run([fsck, "-n", str(cp)], capture_output=True).returncode == 0, "patch: fsck.fat accepts the patched copy")
            check("F 00011170" in man["C:"] and "C:\\GAME.BIN" in man["C:"], "manifest: the file, its size and drive")
            ae = d / "AUTOEXEC.BAT"
            ae.write_bytes(b"@ECHO OFF\r\n" * 4000)       # the largest file on this volume
            subprocess.run(["mcopy", "-i", str(img), str(ae), "::AUTOEXEC.BAT"], check=True, capture_output=True)
            sel_x = {"largest": 4, "max_bytes": 1 << 20, "under": None, "partition": None}
            check("AUTOEXEC.BAT" in manifest_for(img, "C:", "fat", sel_x)
                  and "AUTOEXEC.BAT" not in manifest_for(img, "C:", "fat", dict(sel_x, exclude=["AUTOEXEC.BAT"])),
                  "manifest: the boot check's AUTOEXEC.BAT (rewritten in the copy) is left out of the probe's manifest")
            cfg = d / "CONFIG.SYS"
            cfg.write_bytes(sel_cs)
            subprocess.run(["mcopy", "-o", "-i", str(img), str(cfg), "::CONFIG.SYS"], check=True, capture_output=True)
            orig = img.read_bytes()
            with open(img, "rb") as f:
                fs = fatimg.Fat(f, 0)
                bfs = boot_check_files(fs.cat("AUTOEXEC.BAT"), fs.cat("CONFIG.SYS"))
            patch_hdd(img, cp, bfs, None, None, 0)
            with open(cp, "rb") as f:
                fs = fatimg.Fat(f, 0)
                got = {n: fs.cat(n) for n in bfs}
            check(img.read_bytes() == orig and got["CONFIG.SYS"] == want_cs and got["AUTOEXEC.BAT"].startswith(BOOT_LINE),
                  "patch: a SELSYS disk's copy carries the marked CONFIG.SYS and AUTOEXEC.BAT; the original is untouched")
            cfg.write_bytes(no_bat)
            subprocess.run(["mcopy", "-o", "-i", str(img), str(cfg), "::CONFIG.SYS"], check=True, capture_output=True)
            rbf = d / "x.rbf"
            rbf.write_bytes(b"")
            try:
                main(["--rbf", str(rbf), "--hdd-image", str(img), "--out", str(d / "nobat"), "--items", "probe"])
                check(False, "plan: a disk the boot check cannot mark stops the run")
            except SystemExit as e:
                check("cannot work on this image" in str(e) and not (d / "nobat" / "plan.txt").exists(),
                      "plan: a disk the boot check cannot mark stops the run before the plan, saying why")

        m = Mister("nowhere", "x", dry=True)
        mgl = mgl_text("zreg-hdd.img", "zreg-fdd0.img", None, "zreg-cd.img")
        check('index="0" path="zreg-hdd.img"' in mgl and 'index="4" path="zreg-cd.img"' in mgl and 'index="1"' in mgl,
              "mgl: HDD slot 0, FDD0 slot 1, CD slot 4, pack last")
        check(mgl.rstrip().endswith("</mistergamedescription>") and mgl.index('type="f"') > mgl.index('index="4"'), "mgl: the pack entry is last (images mount before the CPU runs)")
        try:
            m.put("x", "/media/fat/_Computer/PC9821Z486.rbf")
            check(False, "put: refuses a path outside the test namespace")
        except AssertionError:
            check(True, "put: refuses a path outside the test namespace (a real, non-test RBF)")
        m.put("x", REMOTE_RBF)
        check(all(TAG in r.lower() for _, r in [(k, v.split("-> ")[-1]) for k, v in m.plan if k == "scp-put"]), "plan: every uploaded name carries the test tag")
        m2 = Mister("nowhere", "x", dry=True)
        m2.put("x", REMOTE_RBF)
        m2.created.append(f"{GAMES}/{TAG}-hdd.img")
        cleanup(m2, Path(tempfile.mkdtemp()))
        rm = [v for k, v in m2.plan if k == "ssh" and v.startswith("rm -f")][0]
        check(REMOTE_RBF in rm and f"{GAMES}/{TAG}-hdd.img" in rm and REMOTE_MGL in rm, "cleanup: removes the RBF, the image copy and the MGL")
        check(not any("pidof" in v or ("kill" in v and "/proc/" not in v) for k, v in m2.plan if k == "ssh"),
              "cleanup: kills no ttyS1 reader it did not start (no pidof sweep)")
        m2.uart_pids = [4242]
        stop_uart(m2)
        kills = [v for k, v in m2.plan if k == "ssh" and "kill" in v]
        check(len(kills) == 1 and "kill 4242" in kills[0] and "/proc/4242/comm" in kills[0] and m2.uart_pids == []
              and "pidof" not in kills[0],
              "uart: only the recorded reader PID is killed, after checking it is still a cat on ttyS1")
        m3 = Mister("nowhere", "x", dry=True)
        m3.shot_stems = {"pc98pack-xe10"}
        m3.created.append(f"{SHOTS}/20261031_023224-OtherCore.png")
        try:
            cleanup(m3, Path(tempfile.mkdtemp()))
            check(False, "cleanup: refuses to remove a screenshot that is not this run's")
        except AssertionError:
            check(True, "cleanup: refuses to remove a screenshot that is not this run's")
        m3.created = [f"{SHOTS}/20261031_023224-pc98pack-xe10.png"]
        cleanup(m3, Path(tempfile.mkdtemp()))
        check(any(f"{SHOTS}/20261031_023224-pc98pack-xe10.png" in v for k, v in m3.plan if v.startswith("rm -f")),
              "cleanup: removes this run's own screenshot")

        an = argparse.Namespace(pack="pc98pack-xe10.bin", partition=None)
        st = shot_stems(an)
        check(own_shot("20261031_023224-pc98pack-xe10.png", st, "20261031_023200"),
              "shots: a new shot named after the pack this run loaded, after the item began, is the run's")
        check(not own_shot("20261031_023124-pc98pack-xe10.png", st, "20261031_023200"),
              "shots: a shot stamped before the item began is not the run's")
        check(not own_shot("20261031_023224-SomeImage.png", st, "20261031_023200")
              and not own_shot("20261031_023224-pc98pack-xe10.png.bak", st, "")
              and not own_shot("notes.txt", st, ""),
              "shots: another core's or another file's screenshot is never the run's")

        class ListingMister(Mister):
            """A card whose SHOTS listing is fixed; fetches are recorded, nothing is run."""
            def __init__(self, listing):
                super().__init__("nowhere", "x", dry=True)
                self.listing = listing

            def sh(self, cmd, check=True, timeout=600):
                self.plan.append(("ssh", cmd))
                return " ".join(self.listing) if cmd.startswith(f"ls {SHOTS}") else ""

        lm = ListingMister(["20261031_020000-pc98pack-xe10.png", "20261031_023224-pc98pack-xe10.png",
                            "20261031_023225-SomeGame.png", "20261031_023226-pc98pack-xe10.png"])
        got = collect_shots(lm, an, {"20261031_020000-pc98pack-xe10.png"}, "20261031_023200", d)
        check([p.name for p in got] == ["20261031_023224-pc98pack-xe10.png", "20261031_023226-pc98pack-xe10.png"]
              and lm.created == [f"{SHOTS}/{p.name}" for p in got],
              "shots: only the run's own new screenshots are fetched and marked for removal")

        mc = Mister("nowhere", "x", dry=True)
        mc.created = [REMOTE_RBF, f"{GAMES}/{TAG}-hdd.img"]
        check(cleanup(mc, d) == [], "cleanup: a dry card reports nothing left")
        cmds = [v for k, v in mc.plan if k == "ssh"]
        menu = [i for i, v in enumerate(cmds) if v == f"echo 'load_core {MENU}' > /dev/MiSTer_cmd"]
        rm = [i for i, v in enumerate(cmds) if v.startswith("rm -f ") and REMOTE_RBF in v]
        check(menu and rm and menu[0] < rm[0], "cleanup: loads the Menu core, then removes the test core's files")

        for item in ("probe", "crt31k", "cpusuite"):
            mi = Mister("nowhere", "x", dry=True)
            ai = argparse.Namespace(partition=None, pack="pc98pack-xe10.bin", uart=False, boot_wait=0,
                                    cpusuite_passes=1, cpusuite_timeout=1, probe_timeout=1, cd=None,
                                    cd_drive="E:", no_boot_check=False, boot_check_timeout=0, boot_count=6)
            prep_i = {"skip": 4096, "config_sys": b"REM DEFAULT3\r\n", "cpusuite": ["aaa"],
                      "manifests": {"C:": "x"}}
            run_item(mi, item, ai, {}, prep_i, d)
            cats = [v for k, v in mi.plan if k == "ssh" and "integ_manifest.py" in v and "--cat" in v]
            check(cats and all("--skip 4096 " in v for v in cats),
                  f"{item}: every capture read of an HDI image copy passes --skip 4096 ({len(cats)} reads)")
            ai.partition = 1
            check("--partition 1 --skip 4096 --cat X" in cat_cmd(ai, 4096, "X") and "--skip" not in cat_cmd(ai, 0, "X"),
                  f"{item}: cat_cmd carries --partition and --skip only when set")

        sc_fz = {"shot_every": 3, "run": 30, "dense": [{"from_s": 4, "to_s": 10, "every_s": 1}]}
        sched = shot_schedule(sc_fz)
        check(sched == [3, 4, 5, 6, 7, 8, 9, 10, 12, 15, 18, 21, 24, 27, 30],
              f"schedule: every 3 s, every 1 s inside the dense window ({sched})")
        check(shot_schedule({"shot_every": 10, "run": 30}) == [10, 20, 30], "schedule: no dense window, the old grid")
        check(shot_times([d / "20261031_023230-p.png", d / "20261031_023301-p.png"], "20261031_023224", [3, 6]) == [6.0, 37.0],
              "shot times come from the card's stamps, not the request order")
        check(shot_times([d / "x.png"], "", [3, 6]) == [3], "shot times fall back to the schedule without stamps")
        ref2 = shot(300, "logo")
        seq = [shot(400 + i, "moving") for i in range(len(sched))]
        seq_times = list(sched)
        seq[sched.index(7)] = ref2
        grid_only = [p for p, t in zip(seq, seq_times) if t % 3 == 0]
        grid_t = [t for t in seq_times if t % 3 == 0]
        check(not check_known_frame(grid_only, ref2, 5.0, 3, 4, 20, grid_t)[0],
              "known frame: a transient frame between 3 s shots is missed by the grid alone")
        ok, msg = check_known_frame(seq, ref2, 5.0, 3, 4, 20, seq_times)
        check(ok, f"known frame: the dense window catches it on ANY shot in the window ({msg})")
        check(not check_known_frame(seq, ref2, 5.0, 3, 8, 20, seq_times)[0],
              "known frame: a match outside [not_before_s, until_s] does not count")
        frozen2 = [seq[0]] * len(seq)
        check(not check_known_frame(frozen2, ref2, 5.0, 3, 4, 20, seq_times)[0] and
              not check_motion(frozen2, 6, 3, 3, seq_times)[0],
              "known frame: a frozen intro fails both the frame and the motion check")
        check(not check_known_frame([d / "blk.png"] * len(seq), ref2, 5.0, 3, 4, 20, seq_times)[0],
              "known frame: a black intro fails")
        stall_t = [0, 1, 2, 3, 4, 5, 6, 30]
        check(check_motion([seq[0]] * 7 + [seq[1]], 6, 3, 1, stall_t)[0] and
              not check_motion([seq[0]] * 8, 6, 3, 1, stall_t)[0],
              "motion: a static run is measured in the shots' real seconds, dense shots included")

    check(mark_autoexec(b"@ECHO OFF\r\nPATH A:\\DOS\r\n") == BOOT_LINE + b"@ECHO OFF\r\nPATH A:\\DOS\r\n"
          and mark_autoexec(None) == BOOT_LINE and mark_autoexec(BOOT_LINE + b"X") == BOOT_LINE + b"X",
          "boot check: AUTOEXEC.BAT gets the marker line first, every other byte kept, once")
    check(BOOT_LINE == b"@ECHO ZREGBOOT>>\\ZREGBOOT.TXT\r\n", "boot check: the marker line appends to the boot drive's root")
    bf = boot_check_files(b"@ECHO OFF\r\n", sel_cs)
    check(sorted(bf) == ["AUTOEXEC.BAT", "CONFIG.SYS"] and bf["CONFIG.SYS"] == want_cs
          and bf["AUTOEXEC.BAT"] == BOOT_LINE + b"@ECHO OFF\r\n",
          "boot check: SELSYS CONFIG.SYS gets the marker first in each of its 3 REM .BAT sections (any case), "
          "CRLF and every other byte kept, and AUTOEXEC.BAT is marked too")
    check(mark_selsys(want_cs) == (want_cs, 3), "boot check: marking a marked SELSYS CONFIG.SYS changes nothing")
    check(set_default_profile(bf["CONFIG.SYS"], 0).count(BOOT_LINE) == 3,
          "boot check: a per-item SELSYS profile (REM DEFAULTn) keeps every marked section")
    check(mark_selsys(b"DEVICE=SELSYS.EXE\r\nREM .BAT")[0] == b"DEVICE=SELSYS.EXE\r\nREM .BAT\r\n" + BOOT_LINE,
          "boot check: a REM .BAT on the last line without a line end gets one before the marker")
    plain = b"FILES=30\r\nREM DEVICE=A:\\SELSYS.EXE\r\nREM .BAT\r\n"
    check(boot_check_files(None, plain) == {"AUTOEXEC.BAT": BOOT_LINE}
          and boot_check_files(None, None) == {"AUTOEXEC.BAT": BOOT_LINE},
          "boot check: a CONFIG.SYS that does not load SELSYS (or none) is left alone; AUTOEXEC.BAT only")
    try:
        boot_check_files(b"@ECHO OFF\r\n", no_bat)
        check(False, "boot check: SELSYS with .SYS profiles and no REM .BAT section is refused")
    except SystemExit as e:
        check("cannot work on this image" in str(e) and "--no-boot-check" in str(e),
              f"boot check: SELSYS with .SYS profiles and no REM .BAT section is refused, saying so ({e})")
    check(boot_check_files(None, no_bat.replace(b"-k", b"-k -s")) == {"AUTOEXEC.BAT": BOOT_LINE},
          "boot check: SELSYS -s (AUTOEXEC.BAT left alone) needs AUTOEXEC.BAT only")
    rows = lambda n: "ZREGBOOT \r\n" * n
    check(count_boots(rows(3)) == 3 and count_boots(None) == 0 and count_boots("ECHO is off\r\n") == 0,
          "boot check: the rows DOS's ECHO wrote are counted, nothing else")
    ok, msg = judge_boot(None, 1, 40)
    check(not ok and msg.startswith("BIOS did not boot the hard disk"), f"boot check: no marker fails, saying so ({msg})")
    check(judge_boot(rows(1), 1, 40)[0] and judge_boot(rows(4), 4, 40, 6)[0], "boot check: one row per boot passes")
    ok, msg = judge_boot(rows(2), 3, 40, 6)
    check(not ok and "boot 3 of 6" in msg and "has 2 rows" in msg, f"boot check: a missed boot in a loop names it ({msg})")
    ok, msg = judge_boot(rows(2), 1, 40)
    check(not ok and "restarted by itself" in msg, f"boot check: an extra boot fails ({msg})")

    class Card(Mister):
        """A card that boots `load_ok` on the core load and resets[i] on the i-th OSD Enter."""
        def __init__(self, load_ok=True, resets=(), boots_on_load=1):
            super().__init__("nowhere", "x", dry=False)
            self.load_ok, self.resets, self.boots_on_load = load_ok, list(resets), boots_on_load
            self.boots, self.typed = 0, []

        def sh(self, cmd, check=True, timeout=600):
            self.plan.append(("ssh", cmd))
            if "load_core" in cmd:
                self.boots = self.boots_on_load if self.load_ok else 0
            elif "ztype.py" in cmd:
                keys = shlex.split(cmd)[-1]
                self.typed.append(keys)
                if keys == f"~k{KEY_ENTER};" and self.resets.pop(0):
                    self.boots += 1
            elif f"--cat {BOOT_MARK}" in cmd:
                return rows(self.boots)
            return ""

        def put(self, local, remote):
            self.created.append(remote)

        def get(self, remote, local):
            pass

    global SHOT_SETTLE_S, SPEED_POLL_S, SPEED_TIMEOUT_S
    settle, SHOT_SETTLE_S = SHOT_SETTLE_S, 0
    spoll, SPEED_POLL_S = SPEED_POLL_S, 0
    stime, SPEED_TIMEOUT_S = SPEED_TIMEOUT_S, 0
    sys.path.insert(0, str(SPEED))
    import speed_decode

    def speed_capture_text(khz):
        """speed_decode's synthetic capture with its LOOP row as a CPU at `khz` would time it
        (100 ns per iteration at 33 MHz)."""
        art = round(122880 * 33000 / khz)
        return speed_decode.SELFTEST.replace("ROW LOOP n=4000000 bytes=0 art=122880 t=122880,122881,122882",
                                             f"ROW LOOP n=4000000 bytes=0 art={art} t={art},{art},{art}")
    try:
        def ns(**kw):
            base = dict(partition=None, pack="pc98pack-xe10.bin", uart=False, boot_wait=0, cpusuite_passes=1,
                        cpusuite_timeout=1, probe_timeout=1, cd=None, cd_drive="E:", no_boot_check=False,
                        boot_check_timeout=0, boot_count=6, osd_reset_downs=22, osd_verify="true", refs=None,
                        record_refs=False, speeds=[1, 2, 3])
            base.update(kw)
            return argparse.Namespace(**base)
        prep_b = {"skip": 0, "config_sys": b"", "cpusuite": ["aaa"], "manifests": {"A:": "x"}}
        with tempfile.TemporaryDirectory() as bd:
            bd = Path(bd)
            for item, sc_b in (("probe", {}), ("keymap", {"keymap": {"steps": [["type", "dir\n"]], "run": 30}}),
                               ("cpusuite", {})):
                c = Card(load_ok=False)
                t0 = time.time()
                v, msg = run_item(c, item, ns(), sc_b, prep_b, bd)
                check(v == "FAIL" and msg.startswith("BIOS did not boot the hard disk") and not c.typed
                      and time.time() - t0 < 5 and any("screenshot" in x for _, x in c.plan),
                      f"{item}: a load that did not boot the hard disk fails at once, nothing typed, a screenshot taken ({msg})")
            c = Card()
            v, msg = run_item(c, "keymap", ns(), {"keymap": {"steps": [["type", "dir\n"]], "run": 0}}, prep_b, bd)
            check(c.typed == ["dir\n"], "keymap: a load that booted the hard disk goes on to the item's steps")
            v, msg = run_item(Card(boots_on_load=2), "probe", ns(), {}, prep_b, bd)
            check(v == "FAIL" and "restarted by itself" in msg, f"probe: two boots after one load fail ({msg})")
            c = Card(resets=[True] * 5)
            v, msg = run_item(c, "boot-loop", ns(), {}, prep_b, bd)
            enters = [k for k in c.typed if k == f"~k{KEY_ENTER};"]
            navs = [k for k in c.typed if k.startswith(f"~k{KEY_F12};")]
            check(v == "PASS" and len(enters) == 5 and len(navs) == 5 and c.boots == 6
                  and all(k.count(f"~k{KEY_DOWN};") == 22 for k in navs)
                  and all(c.typed[i + 1] == f"~k{KEY_ENTER};" for i, k in enumerate(c.typed) if k in navs),
                  f"boot-loop: 6 boots = the load + 5 OSD resets, each F12 + 22 Downs, verified, then Enter ({msg})")
            c = Card(resets=[True, False, True, True, True])
            v, msg = run_item(c, "boot-loop", ns(), {}, prep_b, bd)
            check(v == "FAIL" and "boot 3 of 6" in msg and len([k for k in c.typed if k == f"~k{KEY_ENTER};"]) == 2,
                  f"boot-loop: a later boot that misses the hard disk fails the loop there ({msg})")
            v, msg = run_item(Card(load_ok=False), "boot-loop", ns(), {}, prep_b, bd)
            check(v == "FAIL" and "boot 1 of 6" in msg, f"boot-loop: the load's own boot is counted ({msg})")
            c = Card(resets=[True] * 5)
            v, msg = run_item(c, "boot-loop", ns(osd_verify="false"), {}, prep_b, bd)
            check(v == "FAIL" and "Enter NOT pressed" in msg and f"~k{KEY_ENTER};" not in c.typed
                  and any(k.startswith(f"~k{KEY_ESC};") for k in c.typed),
                  f"boot-loop: an OSD row the verifier does not confirm gets no Enter; the OSD is closed ({msg})")
            c = Card(resets=[True] * 5)
            check(run_item(c, "boot-loop", ns(osd_verify="counted"), {}, prep_b, bd)[0] == "PASS",
                  "boot-loop: --osd-verify counted presses Enter after the counted Downs")
            class SpeedCard(Card):
                """`runs_at` {position: kHz the CPU really runs at} overrides the nominal rate (a
                setting that did not take effect); `no_end` positions never finish SPEED."""
                def __init__(self, bad_pos=None, runs_at=None, no_end=()):
                    super().__init__()
                    self.bad_pos, self.pos, self.loads = bad_pos, None, 0
                    self.runs_at, self.no_end, self.captures = runs_at or {}, no_end, {}
                def sh(self, cmd, check=True, timeout=600):
                    if cmd.startswith(f"python3 - {CARD_CFG} "):
                        self.pos = int(cmd.split()[3])
                    m_ = re.search(r"SPEED > (ZSPD\d+\.TXT)", cmd)
                    if "ztype.py" in cmd and m_:
                        khz = self.runs_at.get(self.pos, SPEED_KHZ.get(self.pos, 90000))
                        text = speed_capture_text(khz)
                        self.captures[m_.group(1)] = (text.replace("END:SPEED", "")
                                                      if self.pos in self.no_end else text)
                    m_ = re.search(r"--cat (ZSPD\d+\.TXT)", cmd)
                    if m_:
                        self.plan.append(("ssh", cmd))
                        return self.captures.get(m_.group(1), "")
                    if "load_core" in cmd:
                        self.plan.append(("ssh", cmd))
                        self.loads += 1
                        self.boots += 0 if self.pos == self.bad_pos else 1
                        return ""
                    if "test -f" in cmd and CARD_CFG in cmd:
                        self.plan.append(("ssh", cmd))
                        return "yes\n"
                    if cmd.startswith(f"sha256sum {CARD_CFG}"):
                        self.plan.append(("ssh", cmd))
                        return f"{'c' * 64}  {CARD_CFG}\n"
                    return super().sh(cmd, check, timeout)
            c = SpeedCard()
            v, msg = run_item(c, "speeds", ns(), {}, prep_b, bd)
            cmds = [x for _, x in c.plan]
            check(v == "PASS" and c.loads == 3 and c.boots == 3
                  and all(f"{n}: LOOP" in msg for n in ("33 MHz", "25 MHz", "16 MHz"))
                  and "25.00 MHz measured" in msg and "16.00 MHz measured" in msg
                  and sorted(c.captures) == ["ZSPD1.TXT", "ZSPD2.TXT", "ZSPD3.TXT"]
                  and sum(x.startswith(f"python3 - {CARD_CFG} ") for x in cmds) == 3
                  and cmds.index(f"cp {CARD_CFG} {CARD_CFG_BAK}") < min(i for i, x in enumerate(cmds) if "load_core" in x)
                  and max(i for i, x in enumerate(cmds) if x.startswith(f"cp {CARD_CFG_BAK} {CARD_CFG}"))
                  > max(i for i, x in enumerate(cmds) if "load_core" in x),
                  f"speeds: three loads at 33/25/16 MHz, each booting, the config backed up before and restored after ({msg})")
            c = SpeedCard(bad_pos=2)
            v, msg = run_item(c, "speeds", ns(), {}, prep_b, bd)
            cmds = [x for _, x in c.plan]
            check(v == "FAIL" and "CPU Speed 25 MHz" in msg and "BIOS did not boot" in msg and c.loads == 2
                  and any(x.startswith(f"cp {CARD_CFG_BAK} {CARD_CFG}") for x in cmds),
                  f"speeds: a speed whose load does not boot fails there, naming it, config restored ({msg})")
            for runs_at, why in (({2: 33000}, "is not slower than 33 MHz"),        # 25 MHz ignored
                                 ({1: 90000, 2: 90000, 3: 90000}, "is not slower"),  # all at Full
                                 ({3: 12000}, "16 MHz runs at x0.364")):          # wrong step
                v, msg = run_item(SpeedCard(runs_at=runs_at), "speeds", ns(), {}, prep_b, bd)
                check(v == "FAIL" and why in msg,
                      f"speeds: a CPU Speed that did not take effect as set fails ({runs_at}: {msg})")
            v, msg = run_item(SpeedCard(runs_at={2: 24000}), "speeds", ns(), {}, prep_b, bd)
            check(v == "PASS", f"speeds: a measured rate within the band passes ({msg})")
            v, msg = run_item(SpeedCard(no_end=(3,)), "speeds", ns(), {}, prep_b, bd)
            check(v == "FAIL" and "CPU Speed 16 MHz: SPEED.COM did not finish" in msg,
                  f"speeds: a SPEED run that does not finish fails, naming the speed ({msg})")
            class CfgCard(SpeedCard):
                """`bak` a backup already on the card; `sums` the PC9821.CFG sha256 each read returns."""
                def __init__(self, bak=False, sums=("a" * 64,)):
                    super().__init__()
                    self.bak, self.sums = bak, list(sums)
                def sh(self, cmd, check=True, timeout=600):
                    if cmd.startswith(f"test -e {CARD_CFG_BAK}"):
                        self.plan.append(("ssh", cmd))
                        return "there\n" if self.bak else ""
                    if cmd.startswith(f"sha256sum {CARD_CFG}"):
                        self.plan.append(("ssh", cmd))
                        return f"{self.sums.pop(0) if len(self.sums) > 1 else self.sums[0]}  {CARD_CFG}\n"
                    return super().sh(cmd, check, timeout)
            c = CfgCard(bak=True)
            v, msg = run_item(c, "speeds", ns(), {}, prep_b, bd)
            cmds = [x for _, x in c.plan]
            check(v == "FAIL" and CARD_CFG_BAK in msg and c.loads == 0
                  and not any(x.startswith(f"cp {CARD_CFG} ") or x.startswith(f"python3 - {CARD_CFG} ") for x in cmds),
                  f"speeds: a backup left by an earlier run stops the item before the config is copied or written ({msg})")
            c = CfgCard(sums=("a" * 64, "b" * 64))
            v, msg = run_item(c, "speeds", ns(), {}, prep_b, bd)
            cmds = [x for _, x in c.plan]
            check(v == "FAIL" and "NOT restored" in msg and not any(f"rm -f {CARD_CFG_BAK}" in x for x in cmds),
                  f"speeds: a restore that does not read back as the original fails the item and keeps the backup ({msg})")
            c = CfgCard()
            v, msg = run_item(c, "speeds", ns(), {}, prep_b, bd)
            cmds = [x for _, x in c.plan]
            check(v == "PASS" and any(f"rm -f {CARD_CFG_BAK}" in x for x in cmds),
                  f"speeds: a restore that reads back as the original passes and drops the backup ({msg})")
            mb = Mister("nowhere", "x", dry=True)
            mb.sh = lambda cmd, check=True, timeout=600: "there\n" if CARD_CFG_BAK in cmd and "test -e" in cmd else ""
            check(any(CARD_CFG_BAK in x for x in cleanup(mb, Path(tempfile.mkdtemp()))),
                  "cleanup: a PC9821.CFG backup still on the card is reported as left behind")

            class UartCard(Card):
                def sh(self, cmd, check=True, timeout=600):
                    if "nohup" in cmd and "ttyS1" in cmd:
                        self.plan.append(("ssh", cmd))
                        return "4242\n"
                    if self.boom and "ztype.py" in cmd:
                        raise RuntimeError("ssh failed")
                    return super().sh(cmd, check, timeout)
            for boom in (False, True):
                c = UartCard()
                c.boom = boom
                try:
                    v, msg = run_item(c, "keymap", ns(uart=True), {"keymap": {"steps": [["type", "dir\n"]], "run": 0}},
                                      prep_b, bd)
                except RuntimeError as e:
                    v, msg = "raised", str(e)
                check(c.uart_pids == [] and any("kill 4242" in x for _, x in c.plan),
                      f"uart: the reader is stopped when a game item ends early ({'a runner error' if boom else msg})")
            ok, msg = judge_speeds([(1, speed_capture_text(33000)), (0, speed_capture_text(90000))])
            check(ok, f"speeds: Full above a rated speed passes ({msg})")
            ok, msg = judge_speeds([(1, speed_capture_text(33000)), (0, speed_capture_text(33000))])
            check(not ok and "is not slower than Full" in msg, f"speeds: Full no faster than 33 MHz fails ({msg})")
            ok, msg = judge_speeds([(1, speed_capture_text(33000).replace(
                "result=00000000 fault=0 dps=50000 PASS", "result=D0000006 fault=0 dps=50000 FAIL", 1)),
                (2, speed_capture_text(25000))])
            check(not ok and "33 MHz: DHRY" in msg, f"speeds: a capture with a failed Dhrystone fails ({msg})")
            check(item_needs("speeds", {}, ns(speeds=[1])) is not None
                  and item_needs("speeds", {}, ns(speeds=[1, 1])) is not None
                  and item_needs("speeds", {}, ns(speeds=[1, 14])) is not None
                  and item_needs("speeds", {}, ns()) is None,
                  "speeds: needs two or more different known positions")
            r_ok = {"probe": ("PASS", ""), "doom": ("PASS", "")}
            check(exit_status(r_ok, ["probe", "doom"])[0] == 0, "exit: every requested item passed -> 0")
            code, why = exit_status({"probe": ("PASS", ""), "doom": ("SKIP", "no 'doom' entry")}, ["probe", "doom"])
            check(code == 1 and "doom (SKIP" in why[0], f"exit: a requested item that SKIPped -> 1, named ({why})")
            code, why = exit_status({"th05": ("SKIP-FRAME", "no ref")}, ["th05"])
            check(code == 1 and any("th05 (SKIP-FRAME" in w for w in why) and any("no requested item" in w for w in why),
                  f"exit: SKIP-FRAME is not a pass, and an all-skipped plan fails ({why})")
            check(exit_status({"probe": ("FAIL", "x")}, ["probe"])[0] == 1, "exit: a FAIL -> 1")
            check(exit_status({"probe": ("DRY", "dry run")}, ["probe"])[0] == 0, "exit: a dry run's plan -> 0")
            c = Card(load_ok=False)
            v, msg = run_item(c, "keymap", ns(no_boot_check=True), {"keymap": {"steps": [["type", "dir\n"]], "run": 0}},
                              prep_b, bd)
            check("BIOS did not boot" not in msg and c.typed == ["dir\n"], "boot check: --no-boot-check skips it")
    finally:
        SHOT_SETTLE_S = settle
        SPEED_POLL_S = spoll
        SPEED_TIMEOUT_S = stime
    check(item_needs("boot-loop", {}, ns()) is None and "--osd-reset-downs" in item_needs("boot-loop", {}, ns(osd_reset_downs=None))
          and "--osd-verify" in item_needs("boot-loop", {}, ns(osd_verify=None))
          and item_needs("boot-loop", {}, ns(boot_count=1)) is not None,
          "boot-loop: runs only with the row count and its verification (else a SKIP, never a pass)")
    check("boot-loop" in ITEMS and "boot-loop" not in DEFAULT_ITEMS, "boot-loop: opt-in, not in the default set")
    check(host_slug("root@my-card.lan") == "my-card.lan" and host_slug("a b") == "a_b",
          "host_slug: the user@ prefix is dropped and unsafe characters replaced")
    t0 = time.time()
    got = take_lock(Mister("nowhere", "x", dry=True), 0, lambda msg: None)
    check(not got.startswith("got") and time.time() - t0 < 5, "lock: wait 0 on a lock that is not granted returns at once")
    if rc == 0 and (not mtools or docs_missing):
        needs = []
        if not mtools:
            needs.append("mtools")
        if docs_missing:
            needs.append(f"PC9821_DOCS ({', '.join(docs_missing)})")
        print(f"SKIP: every case that ran passed, but skipped cases need {' and '.join(needs)} (exit 2)")
        return 2
    print("PASS" if rc == 0 else "FAIL")
    return rc


if __name__ == "__main__":
    sys.exit(main())
