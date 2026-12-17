#!/usr/bin/env python3
"""Load a core over and over on a MiSTer and check that every load starts the scaler and can still
take a screenshot.

The "scaler wedge" (docs/dev/mister-testing.md, Screenshots) is a card state in which the scaler's frame
buffer is written out of step: the f2sdram port the scaler writes through stores each burst's data
k 16-byte beats early, so the frame header that belongs at the base of the buffer (byte 0 = 01,
ascal.vhd's header layout) lands k beats before the end of the frame, and `echo screenshot >
/dev/MiSTer_cmd` writes nothing, for any core including Menu, until the card is reset. This tool
counts loads-to-wedge per build: it deploys one or more RBFs under zreg names, loads them in
interleaved blocks through their own MGLs and judges each load twice:

- the onset check (--onset SECONDS, default 8; 0 turns it off): the load is issued by a read-only
  sampler on the card that reads the header (devmem) about every 80 ms for SECONDS. The load is
  `ok` when, over the window's last second, every sample carries the header (bytes 0-1 `01 01`, a
  consistent geometry) and its frame counter (ascal.vhd: byte 5 bits 7-5) moves; `wedge` when
  the header is missing there; `frozen` when it is present but the counter does not move (no new
  frame). On a wedge the tool reads the first 2 MiB of the buffer (/dev/mem, read-only) and finds
  k: the header copy sits at frame_end - 16 k, frame_end = header size + height x line length;
- the screenshot check: after --wait seconds it asks for a screenshot and checks that a new file
  appeared.

On a wedge (onset `wedge` or no screenshot) it collects what the card can tell (the header, k,
dmesg, Main's own log with --debug-log, Main's threads, a frame from a local HDMI capture device)
and, with --reboot-on-wedge, reboots the card, proves a Menu screenshot works again and carries on.

  python3 tools/mister/mister_load_loop.py --host root@MiSTer \\
      --build A=path/a.rbf --build B=path/b.rbf --loads 40 --block 5 --wait 25 \\
      --hdd-from /media/fat/games/PC9821/<your-image>.img --reboot-on-wedge \\
      --capture-dev /dev/video0 --go

Without --go it prints the plan and touches nothing. With --go it takes the card's zreg lock
(the same /tmp/zreg.lock tools/mister/mister_regress.py uses), uses only names containing "zreg", and in a
finally removes every file it created, loads --final-mgl and releases the lock. Each screenshot it
caused is fetched into --out and deleted on the card right away; a screenshot is the run's only when
it is new, stamped at or after the request, and named after what the run loaded
(<stamp>-<pack>.png for a zreg build, <stamp>-screen.png for Menu). --reboot-on-wedge reboots the
card: use it only on a card you may reboot (a wedge that survives an ssh reboot needs a power cycle).

MiSTer.ini is never changed (docs/dev/mister-testing.md, rules). --debug-log only collects Main's
/tmp/debug.txt, which exists when the card's owner has set debug=2; without it there is no log.

Output (--out, default .build/mister-load-loop/<time>): log.txt, loads.csv (one row per load),
summary.txt (per build: loads, wedges, black loads, onset verdicts, loads-to-wedge), onset/ (each
load's raw header samples), wedge-NN/ (the characterisation), shots/.

Each core load's screenshot is classified: wedge (no screenshot file), fetch-fail (a screenshot
appeared but could not be copied back: the load is not judged), black (a file whose frame has no
content: brightest pixel <= 8, or one flat colour - the core never put video on the scaler) or ok.
A wedge (by either check), an onset `frozen`, a black load or a fetch-fail fails that build
(summary lines WEDGE-FAIL, ONSET-FAIL, BLACK-FAIL, FETCH-FAIL; exit status 1): the load screen's
gate is 0 wedges, and a just-loaded core shows the BIOS boot screen well inside --wait, so a healthy
build is never black at the screenshot. loads.csv's `result` is the screenshot verdict
(ok/wedge/fetch-fail/black), `onset` the onset verdict (ok/wedge/frozen, `none` when not checked or
no sample came back) and `k` the measured beat offset (empty when not measured).
Menu-core screenshots are not classified (a Menu frame may legitimately be dark).
"""
import argparse
import csv
import os
import re
import shlex
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "mister"))
from mister_regress import (CORE, GAMES, LOCK, MENU, SETNAME, SHOT_TS, TAG, Mister,  # noqa: E402
                            frame_stats, is_black, own_shot, take_lock)

SHOT_ROOT = "/media/fat/screenshots"
INI_BAK = f"/media/fat/MiSTer.ini.{TAG}-bak"
DBG = "/tmp/debug.txt"                       # Main_MiSTer cfg.cpp: debug=2 writes stdout here ("w")
DBG_KEEP = f"/media/fat/{TAG}-dbg"           # rotated copies survive Main's restart on each load
SCALER_BASE = 0x20000000                     # Main_MiSTer scaler.h MISTER_SCALER_BASEADDR


def remote_rbf(label):
    return f"/media/fat/_Computer/{CORE}-{TAG}{label}.rbf"


def remote_mgl(label):
    return f"/media/fat/{TAG.upper()}{label}.mgl"


def remote_hdd():
    return f"{GAMES}/{TAG}-loop-hdd.img"


def mgl_text(label, hdd=None, pack="pc98pack-xe10.bin"):
    lines = ["<mistergamedescription>", f"\t<rbf>_Computer/{CORE}-{TAG}{label}</rbf>",
             f"\t<setname>{SETNAME}</setname>"]
    if hdd:
        lines.append(f'\t<file delay="1" type="s" index="0" path="{hdd}"/>')
    lines.append(f'\t<file delay="1" type="f" index="0" path="{pack}"/>')
    lines.append("</mistergamedescription>")
    return "\n".join(lines) + "\n"


def parse_build(spec):
    """LABEL=PATH -> (label, Path). A label is short and alphanumeric (it becomes part of a name).
    PATH `menu` is the card's own Menu core and `card:/media/fat/_Computer/X.rbf` (or .mgl) a core already
    on the card: nothing is deployed for either, they are controls that contain no core of ours."""
    if "=" not in spec:
        raise argparse.ArgumentTypeError(f"--build wants LABEL=PATH, got {spec!r}")
    label, path = spec.split("=", 1)
    if not re.fullmatch(r"[A-Za-z0-9]{1,8}", label):
        raise argparse.ArgumentTypeError(f"label {label!r}: 1-8 letters/digits")
    if path.lower() == "menu":
        return label, MENU_BUILD
    if path.startswith("card:"):
        return label, path
    return label, Path(path)


MENU_BUILD = "menu"


def on_card(path):
    return path == MENU_BUILD or (isinstance(path, str) and path.startswith("card:"))


def load_target(label, builds):
    p = builds[label]
    if p == MENU_BUILD:
        return MENU
    if on_card(p):
        return p[len("card:"):]
    return remote_mgl(label)


def schedule(labels, loads, block):
    """Interleaved blocks: block loads of each label in turn until each label has `loads`."""
    left = {lb: loads for lb in labels}
    seq = []
    while any(left.values()):
        for lb in labels:
            n = min(block, left[lb])
            seq += [lb] * n
            left[lb] -= n
    return seq


def parse_header(words):
    """Four devmem 32-bit reads (little-endian) of the scaler header -> (bytes, dict)."""
    b = b"".join(int(w, 16).to_bytes(4, "little") for w in words)
    # scaler.cpp: magic buffer[0]==1 && buffer[1]==1, then header/width/height/line/output size
    info = {"magic_ok": b[0] == 1 and b[1] == 1, "header": b[2] << 8 | b[3],
            "width": b[6] << 8 | b[7], "height": b[8] << 8 | b[9], "line": b[10] << 8 | b[11],
            "out_w": b[12] << 8 | b[13], "out_h": b[14] << 8 | b[15]}
    return b, info


def header_fields(b):
    """16 header bytes -> the fields ascal.vhd writes (big-endian), or None when they are not a
    plausible header: type 1, pixel format 0-2, a non-zero header size that is a whole number of
    16-byte beats, a non-zero geometry and a line length that is a whole number of bursts."""
    if len(b) < 16 or b[0] != 1 or b[1] > 2:
        return None
    hs, w, h, line = (b[2] << 8 | b[3]) & 0xFFF, (b[6] << 8 | b[7]) & 0xFFF, (b[8] << 8 | b[9]) & 0xFFF, b[10] << 8 | b[11]
    if not hs or hs % 16 or not w or not h or not line or line % hs:
        return None
    # ascal.vhd: bytes 5:4 attributes, b7-5 frame counter
    return {"hsize": hs, "width": w, "height": h, "line": line, "count": b[5] >> 5,
            "frame_end": hs + h * line}


ONSET_TAIL = 1.0         # seconds at the end of the window the verdict reads
ONSET_SAMPLE = re.compile(r"^(\d+\.\d+)((?: 0x[0-9A-Fa-f]{8}){4})$")


def onset_script(target, seconds):
    """The card-side sampler: note the uptime, load `target`, then read the four header words
    (devmem, read-only) with an uptime stamp until `seconds` have passed."""
    rd = " ".join(f"$(devmem {SCALER_BASE + 4 * i:#x} 32)" for i in range(4))
    return ("up() { cut -d' ' -f1 /proc/uptime; }; s=$(up); echo \"load $s\"; "
            f"echo 'load_core {target}' > /dev/MiSTer_cmd; "
            f"e=$(awk -v s=$s 'BEGIN{{print s+{float(seconds)}}}'); "
            "while n=$(up); awk -v n=$n -v e=$e 'BEGIN{exit !(n<=e)}'; do "
            f"echo \"$n {rd}\"; done; echo \"end $(up)\"")


def parse_onset(text):
    """The sampler's output -> [(seconds since the load, 16 header bytes)]."""
    t0, out = None, []
    for ln in text.splitlines():
        ln = ln.strip()
        if ln.startswith("load "):
            t0 = float(ln.split()[1])
            continue
        mo = ONSET_SAMPLE.match(ln)
        if mo and t0 is not None:
            b = b"".join(int(w, 16).to_bytes(4, "little") for w in mo.group(2).split())
            out.append((float(mo.group(1)) - t0, b))
    return out


def onset_verdict(samples, tail=ONSET_TAIL):
    """-> (verdict, detail). Reads the samples of the window's last `tail` seconds: `ok` when every
    one is a header of one geometry and the frame counter takes at least two values, `wedge` when
    any is not a header, `frozen` when all are but the counter never moves, `none` without samples."""
    if not samples:
        return "none", "no samples"
    end = samples[-1][0]
    last = [b for t, b in samples if t >= end - tail]
    f = [header_fields(b) for b in last]
    when = next((t for t, b in samples if header_fields(b) is None), None)
    if any(x is None for x in f):
        return "wedge", (f"{sum(x is None for x in f)}/{len(f)} samples in the last {tail:g} s carry no header "
                         f"(first at +{when:.2f} s; last {last[-1].hex(' ')})")
    geo = {(x["hsize"], x["width"], x["height"], x["line"]) for x in f}
    counts = {x["count"] for x in f}
    if len(geo) > 1:
        return "wedge", f"the header geometry changes between samples: {sorted(geo)}"
    if len(counts) < 2:
        return "frozen", f"header {f[-1]['width']}x{f[-1]['height']} present, frame counter stays {f[-1]['count']}"
    return "ok", f"header {f[-1]['width']}x{f[-1]['height']}, frame counter moves ({len(f)} samples)"


DUMP_BYTES = 2 << 20     # the buffer's first 2 MiB: every frame this core and Menu write fits


def dump_cmd(base, size):
    """A read-only dump of physical memory to stdout. The buffer lies above the kernel's mem= limit,
    where read() of /dev/mem fails (dd: Bad address) and a read-only mmap does not."""
    return ("python3 -c 'import mmap,os,sys; f=os.open(\"/dev/mem\",os.O_RDONLY|os.O_SYNC); "
            f"m=mmap.mmap(f,{size},mmap.MAP_SHARED,mmap.PROT_READ,offset={base}); "
            f"sys.stdout.buffer.write(m[:{size}])'")


def find_k(dump, max_k=256):
    """A dump of the buffer from its base -> (k, offset, fields): the lowest-addressed header whose
    own geometry puts it 16 k bytes before its frame's end (k = 0: the header is at the base, the
    port is in step), or None when no header fits."""
    for pos in range(0, len(dump) - 15, 16):
        f = header_fields(dump[pos:pos + 16])
        if f is None:
            continue
        if pos == 0:
            return 0, 0, f
        d = f["frame_end"] - pos
        if d % 16 == 0 and 0 < d // 16 <= max_k:
            return d // 16, pos, f
    return None


def new_files(before, after):
    return sorted(set(after) - set(before))


# Main_MiSTer names a screenshot <YYYYMMDD_HHMMSS>-<stem>.png: the stem is the last file loaded through the ROM loader, `screen` when none was.
MENU_STEMS = {"screen"}


def load_stems(label, builds, pack):
    """The stems a screenshot of this load may carry; None (any stem, the stamp still bounds it)
    for a core already on the card, whose naming this tool does not know."""
    p = builds[label]
    if p == MENU_BUILD:
        return MENU_STEMS
    if on_card(p):
        return None
    return {Path(pack).stem, f"{CORE}-{TAG}{label}", "screen"}


def own_shot_path(path, stems, since):
    """A screenshot this run caused: SHOT_ROOT/<core dir>/<own_shot name>."""
    pp = Path(path)
    return str(pp.parent.parent) == SHOT_ROOT and own_shot(pp.name, stems, since)


def is_wedge(row):
    """A load wedged the card: no screenshot came back, or the onset check found no header."""
    return row["result"] == "wedge" or row.get("onset") == "wedge"


def summarize(rows, labels):
    """Per label: loads, wedges and the loads-to-wedge counts (loads of that label since the last
    reboot/start, and loads of any label since the last reboot/start, at each wedge)."""
    out = {lb: {"loads": 0, "wedges": 0, "black": 0, "fetch_fail": 0, "onset_wedge": 0, "onset_frozen": 0,
                "to_wedge_own": [], "to_wedge_any": []}
           for lb in labels}
    own = {lb: 0 for lb in labels}
    anyc = 0
    for r in rows:
        lb = r["label"]
        if lb not in out:
            continue
        out[lb]["loads"] += 1
        out[lb]["black"] += r["result"] == "black"
        out[lb]["fetch_fail"] += r["result"] == "fetch-fail"
        out[lb]["onset_wedge"] += r.get("onset") == "wedge"
        out[lb]["onset_frozen"] += r.get("onset") == "frozen"
        own[lb] += 1
        anyc += 1
        if is_wedge(r):
            out[lb]["wedges"] += 1
            out[lb]["to_wedge_own"].append(own[lb])
            out[lb]["to_wedge_any"].append(anyc)
            own = {k: 0 for k in own}
            anyc = 0
    return out


def classify(paths):
    """Local screenshot files of one core load -> (result, pmax, pmean). No file: wedge. A file is black
    when every decodable frame is; an undecodable file counts ok (it is not evidence of black)."""
    if not paths:
        return "wedge", "", ""
    st = [frame_stats(p) for p in paths]
    known = [x for x in st if x is not None]
    pmax = max((x[1] for x in known), default="")
    pmean = f"{max(x[2] for x in known):.2f}" if known else ""
    return ("black" if known and all(is_black(x) for x in known) else "ok"), pmax, pmean


def black_failures(s):
    return {lb: d["black"] for lb, d in s.items() if d["black"]}


def load_failures(s):
    """The builds the run fails -> {label: why}: any wedge (the load screen's gate is 0 wedges), any
    onset with a frozen frame counter, any black frame, any load whose screenshot could not be
    fetched (that load was not judged)."""
    out = {}
    for lb, d in s.items():
        why = [f"{d[k]} {name}" for k, name in (("wedges", "wedge(s)"), ("onset_frozen", "frozen onset(s)"),
                                                ("black", "black frame(s)"),
                                                ("fetch_fail", "screenshot(s) not fetched")) if d[k]]
        if why:
            out[lb] = ", ".join(why)
    return out


def summary_text(rows, labels, builds):
    s = summarize(rows, labels)
    lines = []
    for lb in labels:
        d = s[lb]
        lines.append(f"{lb}: {builds.get(lb, '')}")
        lines.append(f"  loads={d['loads']} wedges={d['wedges']} onset-wedge={d['onset_wedge']} "
                     f"onset-frozen={d['onset_frozen']} black={d['black']} fetch-fail={d['fetch_fail']} "
                     f"loads-to-wedge (this build since reboot)={d['to_wedge_own']} "
                     f"(any build since reboot)={d['to_wedge_any']}")
        if d["black"]:
            lines.append(f"  BLACK-FAIL: {d['black']} of {d['loads']} loads produced a frame with no content")
        if d["wedges"]:
            lines.append(f"  WEDGE-FAIL: {d['wedges']} of {d['loads']} loads wedged the card "
                         f"({d['onset_wedge']} by the onset check)")
        if d["onset_frozen"]:
            lines.append(f"  ONSET-FAIL: {d['onset_frozen']} of {d['loads']} loads left the frame counter frozen")
        if d["fetch_fail"]:
            lines.append(f"  FETCH-FAIL: {d['fetch_fail']} of {d['loads']} loads' screenshots could not be fetched "
                         f"(not judged)")
    return "\n".join(lines) + "\n"


class Card(Mister):
    def read_bytes(self, cmd, timeout=120):
        """A read-only command's raw stdout (the DDR dump); b"" on a dry run or a failure."""
        self.plan.append(("ssh", cmd))
        if self.dry:
            return b""
        r = subprocess.run(self.auth + ["ssh"] + self.opts + [self.host, cmd], env=self.env,
                           capture_output=True, timeout=timeout)
        return r.stdout


class Loop:
    def __init__(self, a, m: Mister, out: Path):
        self.a, self.m, self.out = a, m, out
        self.rows = []
        self.created_shots = []
        self.wedges = 0
        self.load_no = 0

    def log(self, msg):
        line = f"[{time.strftime('%H:%M:%S')}] {msg}"
        print(line, flush=True)
        with open(self.out / "log.txt", "a") as f:
            f.write(line + "\n")

    def shots(self):
        return [p for p in self.m.sh(f"find {SHOT_ROOT} -type f 2>/dev/null", check=False).split("\n") if p]

    def try_shot(self, timeout, stems=None):
        """Ask for a screenshot; return the new file paths this request caused (own_shot_path:
        stamped at or after the request, named after `stems`; empty: none within timeout)."""
        since = self.m.sh(f"date +{SHOT_TS}", check=False).strip()
        before = self.shots()
        self.m.sh("echo screenshot > /dev/MiSTer_cmd")
        t0 = time.time()
        while time.time() - t0 < timeout:
            time.sleep(1)
            got = [p for p in new_files(before, self.shots()) if own_shot_path(p, stems, since)]
            if got:
                time.sleep(1)      # Main_MiSTer writes the PNG asynchronously; let it finish
                return got
        return []

    def keep_shots(self, paths, tag):
        d = self.out / "shots"
        d.mkdir(exist_ok=True)
        local = []
        for p in paths:
            if not own_shot_path(p, None, ""):
                raise AssertionError(f"not one of this run's screenshots: {p}")
            self.created_shots.append(p)
            try:
                self.m.get(p, d / f"{tag}-{Path(p).name}")
                local.append(d / f"{tag}-{Path(p).name}")
            except subprocess.CalledProcessError:
                self.log(f"could not fetch {p}")
            self.m.sh(f"rm -f {shlex.quote(p)}", check=False)
        return local

    def main_cmdline(self):
        return self.m.sh("p=$(pidof MiSTer); [ -n \"$p\" ] && tr '\\0' ' ' < /proc/$p/cmdline", check=False).strip()

    def header(self):
        words = self.m.sh(" ; ".join(f"devmem {SCALER_BASE + 4 * i:#x} 32" for i in range(4)), check=False).split()
        try:
            return parse_header(words)
        except (ValueError, IndexError):
            return b"", {"raw": words}

    def load_onset(self, target, tag):
        """Load `target` through the card-side sampler; keep its raw output -> (verdict, detail, seconds)."""
        secs = min(self.a.onset, self.a.wait)
        t0 = time.time()
        text = self.m.sh(onset_script(target, secs), check=False, timeout=secs + 60)
        d = self.out / "onset"
        d.mkdir(exist_ok=True)
        (d / f"{tag}.txt").write_text(text)
        v, why = onset_verdict(parse_onset(text))
        return v, why, time.time() - t0

    def measure_k(self):
        """The buffer's beat offset from a read-only dump of its first DUMP_BYTES -> (k or None, text)."""
        dump = self.m.read_bytes(dump_cmd(SCALER_BASE, DUMP_BYTES))
        if len(dump) != DUMP_BYTES:
            return None, f"dump: {len(dump)} of {DUMP_BYTES} bytes"
        r = find_k(dump)
        if r is None:
            return None, "no header anywhere in the dump"
        k, pos, f = r
        return k, (f"k={k}: header {f['width']}x{f['height']} at +{pos:#x}, frame end +{f['frame_end']:#x}")

    def rotate_dbg(self):
        """Keep the last two loads' /tmp/debug.txt (Main_MiSTer writes it only when the card's own
        MiSTer.ini has debug=2; this tool never changes MiSTer.ini)."""
        if self.a.debug_log:
            self.m.sh(f"mkdir -p {DBG_KEEP}; mv -f {DBG_KEEP}/prev1.txt {DBG_KEEP}/prev2.txt 2>/dev/null; "
                      f"cp -f {DBG} {DBG_KEEP}/prev1.txt 2>/dev/null; true", check=False)

    def grab(self, path):
        dev = self.a.capture_dev
        if not dev or self.m.dry:
            return "no capture device"
        busy = subprocess.run(["fuser", dev], capture_output=True, text=True)
        if busy.stdout.strip():
            return f"{dev} busy ({busy.stdout.strip()}), not grabbed"
        r = subprocess.run(["timeout", "25", "ffmpeg", "-loglevel", "error", "-f", "v4l2", "-i", dev,
                            "-vf", r"select=gte(n\,45)", "-frames:v", "1", "-y", str(path)],
                           capture_output=True, text=True)
        return f"grab rc={r.returncode} {r.stderr.strip()[:200]}"

    def menu_check(self, tag, wait=12):
        self.m.sh(f"echo 'load_core {MENU}' > /dev/MiSTer_cmd")
        time.sleep(wait)
        got = self.try_shot(self.a.shot_timeout, MENU_STEMS)
        self.keep_shots(got, tag)
        return bool(got)

    def characterise(self, n, label, ktext="", onset=""):
        d = self.out / f"wedge-{n:02d}"
        d.mkdir(exist_ok=True)
        m = self.m
        hb, hinfo = self.header()
        rep = [f"load {self.load_no} build {label} at {time.ctime()}",
               f"scaler header bytes: {hb.hex(' ')}", f"scaler header: {hinfo}",
               f"onset: {onset}", f"beat offset: {ktext}",
               f"Main cmdline: {self.main_cmdline()}",
               "uptime: " + m.sh("uptime", check=False).strip()]
        # read-only: the HPS SDRAM controller's FPGA-port configuration and port-reset registers
        # (Cyclone V HPS TRM sdr.ctrlgrp: portcfg 0x7C, fpgaportrst 0x80 at 0xFFC25000) - the
        # f2sdram ports the scaler's frame buffer is written through
        rep.append("sdr ctrlgrp portcfg/fpgaportrst: " + m.sh(
            "devmem 0xFFC2507C 32; devmem 0xFFC25080 32", check=False).replace("\n", " "))
        rep.append("threads:\n" + m.sh(
            "p=$(pidof MiSTer); for t in /proc/$p/task/*; do echo \"$t $(cat $t/comm) "
            "$(cut -d' ' -f3 $t/stat) wchan=$(cat $t/wchan)\"; done", check=False))
        (d / "dmesg.txt").write_text(m.sh("dmesg | tail -80", check=False))
        (d / "free.txt").write_text(m.sh("free; cat /proc/loadavg; ps", check=False))
        if self.a.debug_log:
            for src, dst in ((DBG, "debug-now.txt"), (f"{DBG_KEEP}/prev1.txt", "debug-prev1.txt"),
                             (f"{DBG_KEEP}/prev2.txt", "debug-prev2.txt")):
                (d / dst).write_text(m.sh(f"cat {src} 2>/dev/null", check=False))
        rep.append("capture (wedged core): " + self.grab(d / "hdmi-core.png"))
        menu_ok = self.menu_check(f"wedge{n:02d}-menu")
        rep.append(f"Menu screenshot after the wedge: {'OK' if menu_ok else 'NONE'}")
        hb2, hinfo2 = self.header()
        rep.append(f"scaler header on Menu: {hb2.hex(' ')} {hinfo2}")
        rep.append("capture (Menu): " + self.grab(d / "hdmi-menu.png"))
        if self.a.debug_log:
            (d / "debug-menu.txt").write_text(m.sh(f"cat {DBG} 2>/dev/null", check=False))
        (d / "report.txt").write_text("\n".join(rep) + "\n")
        self.log(f"wedge {n}: " + " | ".join(rep[:4]))
        return menu_ok

    def reboot(self):
        self.log("rebooting the card")
        self.m.sh("sync; (sleep 1; reboot) >/dev/null 2>&1 &", check=False, timeout=30)
        time.sleep(45)
        t0 = time.time()
        while time.time() - t0 < 300:
            try:
                if self.m.sh("echo up", check=False, timeout=20).strip() == "up":
                    break
            except subprocess.TimeoutExpired:
                pass
            time.sleep(10)
        else:
            raise SystemExit("the card did not come back within 5 min of the reboot")
        held = take_lock(self.m, 0, self.log)
        if not held.startswith("got"):
            raise SystemExit(f"after the reboot the lock is held by another run ({held})")
        time.sleep(20)
        ok = self.menu_check("reboot-menu", wait=5)
        self.log(f"after reboot: Menu screenshot {'OK' if ok else 'NONE'}")
        if not ok:
            raise SystemExit("Menu screenshot fails after a reboot: the card needs a power cycle")

    def record(self, w, csvf, n, lb, prev, result, pmax, pmean, got, up, main, onset="none", k=""):
        hb, _ = self.header()
        row = {"n": n, "time": time.strftime("%H:%M:%S"), "label": lb, "prev": prev,
               "result": result, "shot": " ".join(Path(p).name for p in got),
               "uptime": up, "main": main, "header": hb.hex(), "pmax": pmax, "pmean": pmean,
               "onset": onset, "k": "" if k is None else k}
        self.rows.append(row)
        w.writerow(row)
        csvf.flush()
        self.log(f"load {n} {lb}: {row['result']} {row['shot']} (max {pmax} mean {pmean}) onset {onset}"
                 f"{'' if row['k'] == '' else ' k=' + str(row['k'])} (uptime {up}s)")

    def after_wedge(self, lb, ktext="", onset=""):
        """Characterise and (with --reboot-on-wedge) reboot; False = stop the run."""
        self.wedges += 1
        self.characterise(self.wedges, lb, ktext, onset)
        if not self.a.reboot_on_wedge:
            self.log("wedge and no --reboot-on-wedge: stopping")
            return False
        self.reboot()
        return True

    def run(self, builds):
        a, m = self.a, self.m
        seq = schedule(list(builds), a.loads, a.block)
        self.log(f"schedule ({len(seq)} loads): {''.join(seq) if all(len(x) == 1 for x in seq) else seq}")
        csvf = open(self.out / "loads.csv", "a", newline="")
        w = csv.DictWriter(csvf, fieldnames=["n", "time", "label", "prev", "result", "shot", "uptime", "main", "header",
                                             "pmax", "pmean", "onset", "k"])
        w.writeheader()
        prev = "?"
        try:
            for lb in seq:
                self.load_no += 1
                n = self.load_no
                up = m.sh("cut -d' ' -f1 /proc/uptime", check=False).strip()
                self.rotate_dbg()
                if a.menu_every and n % a.menu_every == 0:
                    got = self.menu_check(f"{n:03d}-menu", wait=10)
                    self.log(f"load {n}: Menu interlude screenshot {'OK' if got else 'NONE'}")
                    if not got:
                        self.record(w, csvf, n, "menu", prev, "wedge", "", "", [], up, self.main_cmdline())
                        if not self.after_wedge("menu"):
                            break
                    prev = "menu"
                onset, owhy, spent = "none", "onset check off", 0.0
                if a.onset > 0:
                    onset, owhy, spent = self.load_onset(load_target(lb, builds), f"{n:03d}-{lb}")
                    self.log(f"load {n} {lb}: onset {onset}: {owhy}")
                else:
                    m.sh(f"echo 'load_core {load_target(lb, builds)}' > /dev/MiSTer_cmd")
                time.sleep(max(0.0, a.wait - spent))
                main = self.main_cmdline()
                stems = load_stems(lb, builds, a.pack)
                got = self.try_shot(a.shot_timeout, stems)
                if not got:
                    time.sleep(5)
                    got = self.try_shot(a.shot_timeout, stems)
                local = [p for p in self.keep_shots(got, f"{n:03d}-{lb}") if p.is_file() and p.stat().st_size]
                if not got:
                    result, pmax, pmean = "wedge", "", ""
                elif not local:
                    result, pmax, pmean = "fetch-fail", "", ""
                else:
                    result, pmax, pmean = classify(local)
                k, ktext = None, ""
                if not got or onset == "wedge":
                    k, ktext = self.measure_k()
                    self.log(f"load {n} {lb}: beat offset {ktext}")
                self.record(w, csvf, n, lb, prev, result, pmax, pmean, got, up, main, onset, k)
                prev = lb
                if not got or onset == "wedge":
                    if not self.after_wedge(lb, ktext, f"{onset}: {owhy}"):
                        break
                    prev = "reboot"
                if (self.out / "STOP").exists():
                    self.log("STOP file found: stopping")
                    break
        finally:
            csvf.close()
            (self.out / "summary.txt").write_text(summary_text(self.rows, list(builds),
                                                               {k: str(v) for k, v in builds.items()}))


def setup(lp: Loop, builds):
    a, m = lp.a, lp.m
    m.sh(f"echo 'load_core {MENU}' > /dev/MiSTer_cmd")
    time.sleep(8)
    got = lp.try_shot(a.shot_timeout, MENU_STEMS)
    lp.keep_shots(got, "000-start-menu")
    if not got:
        raise SystemExit("the card is wedged before the run (no Menu screenshot): reboot it first")
    lp.log("start: Menu screenshot OK")
    for lb, path in builds.items():
        if not on_card(path):
            m.put(path, remote_rbf(lb))
    hdd = None
    if a.hdd_from:
        m.sh(f"cp {shlex.quote(a.hdd_from)} {remote_hdd()}", timeout=1200)
        m.created.append(remote_hdd())
        hdd = Path(remote_hdd()).name
    for lb in builds:
        if not on_card(builds[lb]):
            m.write(mgl_text(lb, hdd, a.pack), remote_mgl(lb))
    if m.sh(f"[ -e {INI_BAK} ] && echo there", check=False).strip():
        lp.log(f"WARNING: {INI_BAK} exists (left by an earlier version of this tool, which edited "
               "MiSTer.ini for --debug-log): MiSTer.ini may still say debug=2. This tool does not touch "
               "either file; compare them and restore MiSTer.ini by hand.")
    if a.debug_log:
        if not m.sh("grep -q '^debug=2' /media/fat/MiSTer.ini && echo on", check=False).strip():
            lp.log("--debug-log: the card's MiSTer.ini does not set debug=2, so Main writes no "
                   "/tmp/debug.txt; MiSTer.ini is not changed, no log will be collected")


def own_lock(owner_text):
    """The lock file's owner line is ours (take_lock writes '<node> pid <pid> <time>')."""
    return f"{os.uname().nodename} pid {os.getpid()} " in owner_text + " "


def cleanup(lp: Loop, builds):
    a, m = lp.a, lp.m
    mine = own_lock(m.sh(f"cat {LOCK}/owner 2>/dev/null", check=False))
    if not mine:
        lp.log("cleanup: the lock is not ours (lost across a reboot): leaving the card's core and lock alone")
    else:
        m.sh(f"echo 'load_core {MENU}' > /dev/MiSTer_cmd", check=False)
        time.sleep(6)
    paths = [remote_rbf(lb) for lb in builds] + [remote_mgl(lb) for lb in builds] + [remote_hdd()]
    for p in lp.created_shots:
        if not own_shot_path(p, None, ""):
            raise AssertionError(f"cleanup refuses to remove a screenshot it did not cause: {p}")
    m.sh("rm -f " + " ".join(shlex.quote(p) for p in paths + lp.created_shots) + f"; rm -rf {DBG_KEEP}", check=False)
    left = m.sh("for p in " + " ".join(shlex.quote(p) for p in paths + lp.created_shots + [DBG_KEEP])
                + "; do [ -e \"$p\" ] && echo \"$p\"; done; true", check=False).split()
    lp.log("cleanup: " + ("all removed" if not left else f"LEFT ON CARD: {left}"))
    if mine:
        if a.final_mgl:
            m.sh(f"echo 'load_core {a.final_mgl}' > /dev/MiSTer_cmd", check=False)
        m.sh(f"rm -rf {LOCK}", check=False)


def selftest():
    fails = 0

    def check(c, what):
        nonlocal fails
        print(("ok   " if c else "FAIL ") + what)
        fails += not c

    check(schedule(["A", "B"], 3, 2) == ["A", "A", "B", "B", "A", "B"], "schedule: blocks interleave, remainder last")
    check(schedule(["A"], 2, 5) == ["A", "A"], "schedule: one build")
    check(parse_build("A=x.rbf") == ("A", Path("x.rbf")), "build: LABEL=PATH")
    check(parse_build("M=menu") == ("M", MENU_BUILD) and load_target("M", {"M": MENU_BUILD}) == MENU
          and load_target("A", {"A": Path("x")}) == remote_mgl("A"), "build: M=menu loads the card's Menu, nothing deployed")
    _, cp = parse_build("S=card:/media/fat/_Computer/ao486.rbf")
    check(on_card(cp) and load_target("S", {"S": cp}) == "/media/fat/_Computer/ao486.rbf",
          "build: card:PATH loads a core already on the card, nothing deployed")
    for bad in ("x.rbf", "A-1=x", "=x"):
        try:
            parse_build(bad)
            check(False, f"build: {bad!r} refused")
        except argparse.ArgumentTypeError:
            check(True, f"build: {bad!r} refused")
    b, h = parse_header(["0x00010101", "0x80029000", "0x00089001", "0x3804A005"])
    check(h["magic_ok"] and h["width"] == 640 and h["height"] == 400 and h["header"] == 256, "header: magic and 640x400")
    _, h = parse_header(["0x00000000", "0x0", "0x0", "0x0"])
    check(not h["magic_ok"], "header: a zero header is not the magic")
    check(new_files(["/a", "/b"], ["/a", "/b", "/c"]) == ["/c"], "shots: the new file is found")
    check(new_files(["/a"], ["/a"]) == [], "shots: none new")
    sr = SHOT_ROOT
    st = load_stems("A", {"A": Path("x.rbf")}, "pc98pack-xe10.bin")
    check(own_shot_path(f"{sr}/PC9821/20261031_014823-pc98pack-xe10.png", st, "20261031_014820"),
          "shots: a new shot named after the pack, stamped after the request, is the run's")
    check(not own_shot_path(f"{sr}/PC9821/20261031_014810-pc98pack-xe10.png", st, "20261031_014820"),
          "shots: a shot stamped before the request is not the run's")
    check(not own_shot_path(f"{sr}/SNES/20261031_014823-Some Game.png", st, "20261031_014820")
          and not own_shot_path(f"{sr}/20261031_014823-pc98pack-xe10.png", st, "")
          and not own_shot_path(f"{sr}/PC9821/sub/20261031_014823-pc98pack-xe10.png", st, "")
          and not own_shot_path(f"{sr}/PC9821/notes.txt", None, ""),
          "shots: another core's file, a file outside a core directory or a non-screenshot is never the run's")
    check(own_shot_path(f"{sr}/Menu/20261031_014838-screen.png", MENU_STEMS, "20261031_014830")
          and not own_shot_path(f"{sr}/Menu/20261031_014838-pc98pack-xe10.png", MENU_STEMS, ""),
          "shots: a Menu shot is <stamp>-screen.png")
    check(load_stems("S", {"S": "card:/media/fat/_Computer/ao486.rbf"}, "p.bin") is None
          and own_shot_path(f"{sr}/AO486/20261031_014838-anything.png", None, "20261031_014830"),
          "shots: a card core's shot is bounded by its stamp only")
    mgl = mgl_text("A", "zreg-loop-hdd.img")
    check(f"_Computer/{CORE}-{TAG}A</rbf>" in mgl and 'index="0" path="zreg-loop-hdd.img"' in mgl
          and mgl.rstrip().endswith("</mistergamedescription>"), "mgl: zreg rbf, HDD slot 0")
    check(all(TAG in p.lower() for p in (remote_rbf("A"), remote_mgl("B"), remote_hdd(), DBG_KEEP)),
          "names: every remote file this tool creates contains zreg")
    rows = [{"label": l, "result": r} for l, r in
            [("A", "ok"), ("A", "ok"), ("B", "ok"), ("A", "wedge"), ("B", "ok"), ("B", "wedge"), ("A", "ok")]]
    s = summarize(rows, ["A", "B"])
    check(s["A"] == {"loads": 4, "wedges": 1, "black": 0, "fetch_fail": 0, "onset_wedge": 0, "onset_frozen": 0,
                       "to_wedge_own": [3], "to_wedge_any": [4]}, "summary: A to-wedge counts")
    check(s["B"] == {"loads": 3, "wedges": 1, "black": 0, "fetch_fail": 0, "onset_wedge": 0, "onset_frozen": 0,
                       "to_wedge_own": [2], "to_wedge_any": [2]}, "summary: counts reset at a wedge")
    import zlib
    import struct as st

    def png(w, h, px):
        def chunk(t, b):
            return st.pack(">I", len(b)) + t + b + st.pack(">I", zlib.crc32(t + b))
        raw = b"".join(b"\x00" + b"".join(bytes(px(x, y)) for x in range(w)) for y in range(h))
        return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", st.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        (td / "black.png").write_bytes(png(8, 4, lambda x, y: (0, 0, 0)))
        (td / "dim.png").write_bytes(png(8, 4, lambda x, y: (3, 2, 1)))
        (td / "flat.png").write_bytes(png(8, 4, lambda x, y: (90, 90, 90)))
        (td / "content.png").write_bytes(png(8, 4, lambda x, y: (255, 255, 255) if (x, y) == (2, 1) else (0, 0, 0)))
        (td / "junk.png").write_bytes(b"not a png")
        check(classify([td / "black.png"])[0] == "black", "classify: an all-zero frame is black")
        check(classify([td / "dim.png"])[0] == "black", "classify: a frame at or below the threshold is black")
        check(classify([td / "flat.png"])[0] == "black", "classify: one flat colour is black")
        r, mx, _ = classify([td / "content.png"])
        check(r == "ok" and mx == 255, "classify: a mostly-black frame with a bright pixel is ok (the control's real shape)")
        check(classify([])[0] == "wedge", "classify: no file is a wedge")
        check(classify([td / "junk.png"])[0] == "ok", "classify: an undecodable file is not called black")
        check(classify([td / "black.png", td / "content.png"])[0] == "ok", "classify: black only when every file is")
    rows = [{"label": "X", "result": "black"}, {"label": "X", "result": "ok"}, {"label": "G", "result": "ok"}]
    sm = summarize(rows, ["X", "G"])
    check(black_failures(sm) == {"X": 1} and "BLACK-FAIL" in summary_text(rows, ["X", "G"], {}),
          "summary: one black load fails build X and not G")
    m = Mister("nowhere", "x", dry=True)
    try:
        m.put("/dev/null", "/media/fat/_Computer/PC9821Z486.rbf")
        check(False, "names: a put outside zreg is refused")
    except AssertionError:
        check(True, "names: a put outside zreg is refused")
    class FakeCard(Card):
        def __init__(self):
            super().__init__("nowhere", "x", dry=True)
            self.files = [f"{SHOT_ROOT}/PC9821/20261030_120000-pc98pack-xe10.png"]

        def sh(self, cmd, check=True, timeout=600):
            self.plan.append(("ssh", cmd))
            if cmd.startswith("date"):
                return "20261031_000000\n"
            if cmd.startswith("echo screenshot"):
                self.files += [f"{SHOT_ROOT}/Menu/20261031_000001-screen.png",
                               f"{SHOT_ROOT}/Menu/20261031_000001-OwnerShot.png"]
            if cmd.startswith("find "):
                return "\n".join(self.files)
            return ""

        def get(self, remote, local):
            self.plan.append(("scp-get", remote))

    fc = FakeCard()
    la = argparse.Namespace(shot_timeout=3, debug_log=True, hdd_from=None, pack="pc98pack-xe10.bin",
                            final_mgl="", reboot_on_wedge=False, capture_dev=None)
    with tempfile.TemporaryDirectory() as td2:
        lp = Loop(la, fc, Path(td2))
        real_sleep = time.sleep
        time.sleep = lambda s: None
        try:
            setup(lp, {"A": MENU_BUILD})
            cleanup(lp, {"A": MENU_BUILD})
        finally:
            time.sleep = real_sleep
    cmds = [v for k, v in fc.plan if k == "ssh"]
    writes_ini = [c for c in cmds if "MiSTer.ini" in c and re.search(r"sed -i|cp |mv |>|tee", c)]
    check(not writes_ini, f"debug-log: MiSTer.ini is never written ({writes_ini})")
    check(lp.created_shots == [f"{SHOT_ROOT}/Menu/20261031_000001-screen.png"]
          and not any("OwnerShot" in v for _, v in fc.plan),
          "shots: only the run's own new screenshot is fetched and deleted, not another one taken meanwhile")
    class NoFetchCard(FakeCard):
        """A card whose screenshot appears but cannot be copied back."""
        def __init__(self):
            super().__init__()
            self.files = []

        def sh(self, cmd, check=True, timeout=600):
            if cmd.startswith("echo screenshot"):
                self.plan.append(("ssh", cmd))
                self.files.append(f"{SHOT_ROOT}/PC9821/20261031_000001-pc98pack-xe10.png")
                return ""
            return super().sh(cmd, check, timeout)

        def get(self, remote, local):
            raise subprocess.CalledProcessError(1, ["scp", remote])

    la2 = argparse.Namespace(**dict(vars(la), loads=1, block=1, menu_every=0, wait=0, onset=0))
    with tempfile.TemporaryDirectory() as td3:
        lp = Loop(la2, NoFetchCard(), Path(td3))
        real_sleep = time.sleep
        time.sleep = lambda s: None
        try:
            lp.run({"A": Path("a.rbf")})
        finally:
            time.sleep = real_sleep
    sm = summarize(lp.rows, ["A"])
    check([r["result"] for r in lp.rows] == ["fetch-fail"] and sm["A"]["wedges"] == 0 and lp.wedges == 0,
          f"classify: a screenshot that appeared but could not be fetched is a fetch-fail, not a wedge ({lp.rows})")
    rows = [{"label": "A", "result": "ok"}, {"label": "B", "result": "wedge"}, {"label": "C", "result": "fetch-fail"},
            {"label": "D", "result": "ok"}]
    bad = load_failures(summarize(rows, ["A", "B", "C", "D"]))
    check(set(bad) == {"B", "C"} and "wedge" in bad["B"] and "fetch" in bad["C"],
          f"exit: a build with a wedge or an unfetched screenshot fails the run, as a black frame does ({bad})")
    # onset: the header words a healthy and a wedged load produce on the card (the wedged one's
    # zeros are a black frame's pixel data stored where the header belongs)
    hw = ["0x00010101", "0x8002{:X}000", "0x00089001", "0x3804C006"]

    def hwords(c):
        return " ".join(w.format(c << 1 | 1) if "{" in w else w for w in hw)

    def sampler(states):
        return "load 100.00\n" + "".join(f"{100 + t:.2f} {ws}\n" for t, ws in states) + "end 108.10\n"
    old = [(i * 0.08, hwords(i % 8)) for i in range(3)] + [(0.3 + i * 0.08, hwords(2)) for i in range(30)]
    good = old + [(2.8 + i * 0.08, hwords(i % 8)) for i in range(66)]
    zero = " ".join(["0x00000000"] * 4)
    wedged = old + [(2.8 + i * 0.08, zero) for i in range(66)]
    frozen = old + [(2.8 + i * 0.08, hwords(5)) for i in range(66)]
    check(onset_verdict(parse_onset(sampler(good)))[0] == "ok", "onset: a header whose counter moves after the load is ok")
    v, why = onset_verdict(parse_onset(sampler(wedged)))
    check(v == "wedge" and "+2.80 s" in why, f"onset: a header gone once the new core runs is a wedge, stamped ({why})")
    check(onset_verdict(parse_onset(sampler(frozen)))[0] == "frozen", "onset: a header whose counter stops is frozen")
    check(onset_verdict(parse_onset(sampler(old)))[0] == "frozen",
          "onset: the old core's header held through the reload is not a pass")
    flip = good + [(8.1, hwords(1).replace("0x00089001", "0x00068001"))]
    check(onset_verdict(parse_onset(sampler(flip)))[0] == "wedge", "onset: a header whose geometry changes is not ok")
    check(onset_verdict(parse_onset(""))[0] == "none" and onset_verdict(parse_onset("load 1.0\n0.5 0x1\n"))[0] == "none",
          "onset: no samples (a dry run, a dead sampler) is none, never ok")
    sc = onset_script("/media/fat/ZREGA.mgl", 8)
    check(sc.count("load_core /media/fat/ZREGA.mgl") == 1
          and all(len(x.split()) == 3 for x in re.findall(r"devmem [^)]*", sc)),
          "onset: the sampler loads the target once and only READS devmem (no value argument)")
    dc = dump_cmd(SCALER_BASE, DUMP_BYTES)
    check("O_RDONLY" in dc and "PROT_READ" in dc and "O_RDWR" not in dc and "PROT_WRITE" not in dc
          and f"offset={SCALER_BASE}" in dc, "k: the dump maps the buffer read-only")

    def dump(geom, pos, size=DUMP_BYTES):
        hs, w, h, line = geom
        b = bytearray(size)
        b[pos:pos + 16] = bytes([1, 0, hs >> 8, hs & 255, 0, 0x30, w >> 8, w & 255, h >> 8, h & 255,
                                 line >> 8, line & 255, 0x0B, 0x40, 0x06, 0xC8])
        return b
    pc98, menu = (256, 640, 400, 2048), (2048, 640, 240, 2048)
    check(find_k(dump(pc98, 0))[0] == 0, "k: a header at the base is k=0")
    check(find_k(dump(pc98, 0xC8100 - 13 * 16))[:2] == (13, 0xC8030), "k: the header at frame end - 13 beats is k=13")
    d = dump(menu, 0x78800 - 4 * 16)
    d[0xC80C0:0xC80D0] = dump(pc98, 0xC80C0)[0xC80C0:0xC80D0]
    check(find_k(d)[:2] == (4, 0x787C0), "k: the current core's header wins over an older core's left beyond its frame")
    check(find_k(bytes(DUMP_BYTES)) is None and find_k(dump(pc98, 0x40000)) is None,
          "k: no header, or one too far from its frame end, gives no k")
    check(header_fields(bytes(dump(pc98, 0)[:16]))["count"] == 1 and header_fields(bytes(16)) is None,
          "header: the frame counter is byte 5 bits 7-5; zeros are no header")

    class WedgeCard(FakeCard):
        """A card whose load starts no header but whose screenshot still appears."""
        def __init__(self):
            super().__init__()
            self.files = []

        def sh(self, cmd, check=True, timeout=600):
            if "load_core" in cmd and "devmem" in cmd:
                self.plan.append(("ssh", cmd))
                return sampler(wedged)
            if cmd.startswith("echo screenshot"):
                self.plan.append(("ssh", cmd))
                self.files.append(f"{SHOT_ROOT}/PC9821/20261031_000001-pc98pack-xe10.png")
                return ""
            return super().sh(cmd, check, timeout)

        def read_bytes(self, cmd, timeout=120):
            self.plan.append(("ssh", cmd))
            return bytes(dump(pc98, 0xC8100 - 4 * 16))

        def get(self, remote, local):
            Path(local).write_bytes(b"x")

    la3 = argparse.Namespace(**dict(vars(la2), onset=8, wait=25))
    wc = WedgeCard()
    with tempfile.TemporaryDirectory() as td4:
        lp = Loop(la3, wc, Path(td4))
        real_sleep = time.sleep
        time.sleep = lambda s: None
        try:
            lp.run({"A": Path("a.rbf")})
        finally:
            time.sleep = real_sleep
        rep_txt = (Path(td4) / "wedge-01" / "report.txt").read_text()
    sm = summarize(lp.rows, ["A"])
    check([(r["onset"], r["k"]) for r in lp.rows] == [("wedge", 4)] and sm["A"]["wedges"] == 1
          and "A" in load_failures(sm) and "k=4" in rep_txt,
          f"run: an onset wedge with a screenshot still fails the build, is characterised and records k ({lp.rows})")
    check(not any("load_core /media/fat/ZREGA.mgl" in c and "devmem" not in c for k_, c in wc.plan if k_ == "ssh"),
          "run: with the onset check on, the sampler is the only load of the build")
    sm = summarize([{"label": "A", "result": "ok", "onset": "frozen"}], ["A"])
    check(load_failures(sm) == {"A": "1 frozen onset(s)"} and "ONSET-FAIL" in summary_text(
        [{"label": "A", "result": "ok", "onset": "frozen"}], ["A"], {}), "exit: a frozen onset fails the build")
    me = f"{os.uname().nodename} pid {os.getpid()} Wed Oct 21 09:54:59 2026"
    check(own_lock(me) and not own_lock(me.replace(f"pid {os.getpid()} ", f"pid {os.getpid()}1 "))
          and not own_lock(""), "lock: only our own owner line is ours (pid 12 is not pid 123)")
    print("SELFTEST", "PASS" if not fails else f"FAIL ({fails})")
    return 1 if fails else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--host", default=os.environ.get("MISTER_HOST", "root@MiSTer"))
    ap.add_argument("--password", default=os.environ.get("MISTER_PASS", "1"))
    ap.add_argument("--build", action="append", type=parse_build, default=[], metavar="LABEL=RBF")
    ap.add_argument("--loads", type=int, default=40, help="loads per build (default 40)")
    ap.add_argument("--block", type=int, default=5, help="consecutive loads of one build (default 5)")
    ap.add_argument("--wait", type=float, default=25, help="seconds from load to screenshot (default 25)")
    ap.add_argument("--onset", type=float, default=8,
                    help="seconds of header sampling from the load (default 8, capped at --wait; 0 = no onset check)")
    ap.add_argument("--shot-timeout", type=float, default=10, help="seconds to wait for the file (default 10)")
    ap.add_argument("--menu-every", type=int, default=0, help="load Menu (and check a screenshot) before every Nth load")
    ap.add_argument("--hdd-from", help="card path of an HDD image to COPY to a zreg name and mount (default: none)")
    ap.add_argument("--pack", default="pc98pack-xe10.bin")
    ap.add_argument("--debug-log", action="store_true",
                    help="collect Main's /tmp/debug.txt on a wedge; it exists only when the card's own MiSTer.ini "
                         "has debug=2 (this tool never changes MiSTer.ini)")
    ap.add_argument("--capture-dev", help="local V4L2 HDMI capture device to grab a frame from on a wedge")
    ap.add_argument("--reboot-on-wedge", action="store_true", help="reboot the card after a wedge and continue")
    ap.add_argument("--final-mgl", default=f"/media/fat/{CORE}.mgl", help="loaded at the end ('' = none)")
    ap.add_argument("--out", type=Path)
    ap.add_argument("--go", action="store_true")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if not a.build:
        ap.error("at least one --build LABEL=RBF")
    builds = dict(a.build)
    if len(builds) != len(a.build):
        ap.error("duplicate build label")
    for lb, p in builds.items():
        if not on_card(p) and not p.is_file():
            ap.error(f"{lb}: no such RBF {p}")
    out = a.out or ROOT / ".build/mister-load-loop" / time.strftime("%Y%m%d-%H%M%S")
    out.mkdir(parents=True, exist_ok=True)
    m = Card(a.host, a.password, dry=not a.go)
    lp = Loop(a, m, out)
    if not a.go:
        print(f"plan for {m.host}: {len(schedule(list(builds), a.loads, a.block))} loads, "
              f"order {''.join(schedule(list(builds), a.loads, a.block))}")
        for lb, p in builds.items():
            print(f"  {lb}: {p} -> {remote_rbf(lb)} via {remote_mgl(lb)}")
        print("dry run: nothing touched (add --go)")
        return 0
    held = take_lock(m, 0, lp.log)
    if not held.startswith("got"):
        raise SystemExit(f"the MiSTer is locked by another run ({held}); not touching it")
    try:
        setup(lp, builds)
        lp.run(builds)
    finally:
        cleanup(lp, builds)
        print((out / "summary.txt").read_text() if (out / "summary.txt").exists() else "")
        lp.log(f"output: {out}")
    bad = load_failures(summarize(lp.rows, list(builds)))
    if bad:
        print(f"FAIL: {bad}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
