#!/usr/bin/env python3
"""Run one snd86 script on the reference Xe10, record its line out, and write the capture and its decode.

    python3 tools/xe10/snd86/snd86run.py --list
    python3 tools/xe10/snd86/snd86run.py NAME --print          the script snd86 will run
    python3 tools/xe10/snd86/snd86run.py NAME --dry-run        snd86 -n on this computer (no machine, no audio)
    python3 tools/xe10/snd86/snd86run.py NAME                  the run on the machine
    python3 tools/xe10/snd86/snd86run.py --selftest            this runner's checks and snd86's stops (no machine)

NAME is a module in tools/xe10/snd86/scripts/ (its file name without .py). A run: build snd86 (static i386, the
image's musl toolchain), copy it and the script to the machine's /tmp/snd86 (the binary only when its hash
changed), start the recording (a script with RECORD) and wait until the recorder's status names its file, run
`snd86 [-f] -a MIN_ATT` in one SSH session, stop the recording (in a `finally`, so an error or ^C stops it too),
wait until the recorder's status says the input no longer records, take its audio out of the recording into a
WAV, then write docs/probes/LNX-XE10-SND-<ROW>.TXT and decode it (tools/xe10/snd86/snd86_audio.py) into
docs/probes/LNX-XE10-SND-<ROW>-decode.txt. The recording is never read while the recorder may still write it:
when the status does not settle, the run keeps no audio.

A run is complete when snd86 ends with `E rc=0` and the recording (if any) settled. An incomplete run never
replaces a complete capture: it goes to LNX-XE10-SND-<ROW>-INCOMPLETE.TXT instead.

Environment:
    XE10_SSH          the SSH destination of the machine (required unless --dry-run)
    XE10_SSH_OPTS     extra ssh options (a ControlMaster set saves the 486 a login per call)
    XE10_REC_START    shell command that starts the line-out recording into the directory {dir}
                      (quadmage: `qmctl record <N> {dir}` on the capture host)
    XE10_REC_STOP     shell command that stops it (`qmctl stop <N>`)
    XE10_REC_STATUS   shell command that prints the recorder's status (`qmctl status`): one line per input,
                      `in<N>: recording <file> ...` or `in<N>: not recording ...`
    XE10_REC_INPUT    the input number N of the machine's line out in that status
    XE10_REC_ROOT     where recordings are made, as this computer sees it; a run records into {root}/snd86/<ROW>-<stamp>
    XE10_REC_DIR_REMOTE  the same directory as the recorder's host names it, if different ({dir} then uses it)
    XE10_WAV_DIR      where the WAV taken out of the recording is kept (never in the repo)
    SND86_CC          the i386 musl gcc (default: the image tree's Buildroot toolchain)
Recorded scripts need the XE10_REC_* and XE10_WAV_DIR settings; --audio FILE instead takes a recording made some
other way (for example a qemu -audiodev wav file) after the run, and --no-record runs without one.
"""

import argparse
import datetime
import glob
import hashlib
import os
import re
import shlex
import subprocess
import sys
import time
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
SCRIPTS = os.path.join(HERE, "scripts")
BUILD = os.path.join(REPO, ".build", "snd86")
SRC = os.path.join(HERE, "snd86.c")
CC_DEFAULT = "i386-buildroot-linux-musl-gcc"
REMOTE = "/tmp/snd86"
VERSION = 1
sys.path.insert(0, HERE)
import snd86_audio  # noqa: E402


def sha(data, n=16):
    return hashlib.sha256(data if isinstance(data, bytes) else data.encode()).hexdigest()[:n]


def file_sha(path, n=16):
    with open(path, "rb") as f:
        return sha(f.read(), n)


def build():
    exe = os.path.join(BUILD, "snd86")
    os.makedirs(BUILD, exist_ok=True)
    if os.path.exists(exe) and os.path.getmtime(exe) > os.path.getmtime(SRC):
        return exe
    cc = os.environ.get("SND86_CC", CC_DEFAULT)
    try:
        r = subprocess.run([cc, "-static", "-Os", "-march=i486", "-Wall", "-Wextra", "-Werror", "-o", exe, SRC, "-lm"],
                           capture_output=True, text=True)
    except FileNotFoundError:
        sys.exit(f"snd86 compiler not found: {cc} (set SND86_CC)")
    if r.returncode:
        sys.exit("snd86 build failed:\n" + r.stdout + r.stderr)
    return exe


def modules():
    return sorted(os.path.splitext(os.path.basename(p))[0] for p in glob.glob(os.path.join(SCRIPTS, "*.py"))
                  if not os.path.basename(p).startswith("_"))


def load(name):
    path = name if name.endswith(".py") else os.path.join(SCRIPTS, name + ".py")
    if not os.path.exists(path):
        sys.exit(f"no script {name} (--list)")
    return snd86_audio.load_module(path), path


def ssh(cmd, stdin=None, timeout=None, check=True):
    dest = os.environ.get("XE10_SSH")
    if not dest:
        sys.exit("XE10_SSH is not set")
    argv = ["ssh", "-o", "BatchMode=yes"] + shlex.split(os.environ.get("XE10_SSH_OPTS", "")) + [dest, cmd]
    r = subprocess.run(argv, input=stdin, capture_output=True, timeout=timeout)
    if check and r.returncode:
        sys.exit(f"ssh {cmd!r}: rc={r.returncode}\n{r.stderr.decode(errors='replace')}")
    return r


def push(exe, script_text, row):
    with open(exe, "rb") as f:
        binary = f.read()
    want = hashlib.md5(binary).hexdigest()
    have = ssh(f"mkdir -p {REMOTE} && md5sum {REMOTE}/snd86 2>/dev/null || true").stdout.decode().split()
    if not have or have[0] != want:
        ssh(f"cat > {REMOTE}/snd86.new && chmod 755 {REMOTE}/snd86.new && mv {REMOTE}/snd86.new {REMOTE}/snd86",
            stdin=binary, timeout=300)
    ssh(f"cat > {REMOTE}/{row}.snd", stdin=script_text.encode(), timeout=120)


def mkvs(d):
    return sorted(glob.glob(os.path.join(d, "*.mkv")))


def rec_status(env=os.environ):
    """the recorder's status line of the recorded input, or None when the status cannot be read"""
    try:
        r = subprocess.run(env["XE10_REC_STATUS"], shell=True, capture_output=True, text=True, timeout=30)
    except subprocess.TimeoutExpired:
        return None
    tag = f"in{env['XE10_REC_INPUT']}:"
    for line in r.stdout.splitlines():
        if line.startswith(tag):
            return line
    return None


def recording(line):
    """the file a status line says the input records into, else None"""
    if not line or " not recording" in line:
        return None
    m = re.match(r"in\d+: recording (\S+)", line)
    return m.group(1) if m and not m.group(1).startswith("(") else None


def wait_recording(timeout=20.0, env=os.environ):
    """True once the status names a file the input records into (no file is read)"""
    t0 = time.time()
    while time.time() - t0 < timeout:
        if recording(rec_status(env)):
            return True
        time.sleep(0.5)
    return False


def wait_settled(timeout=60.0, env=os.environ):
    """True once the status says the input no longer records: its files are closed"""
    t0 = time.time()
    while time.time() - t0 < timeout:
        line = rec_status(env)
        if line and " not recording" in line:
            return True
        time.sleep(0.5)
    return False


def drops(line):
    """the recorder's audio drop and gap counts from a status line"""
    m = re.search(r"audio (\d+) dropped / (\d+) gaps", line or "")
    return f"{m.group(1)}/{m.group(2)}" if m else "-"


def complete_capture(path):
    """a capture whose snd86 run ended with E rc=0 and whose recording (if any) settled"""
    if not os.path.exists(path):
        return False
    with open(path) as f:
        lines = f.read().splitlines()
    return (bool(lines) and lines[-1] == "END:RUN rc=0" and any(l.startswith("E rc=0 ") for l in lines)
            and not any(l.startswith("I audio NOT-SETTLED") for l in lines))


def capture_path(path, complete):
    """where a run's capture goes: an incomplete run never replaces a complete capture"""
    if complete or not complete_capture(path):
        return path
    return path[:-4] + "-INCOMPLETE.TXT"


def extract(files, out):
    """the audio of each recording file, in order, as one WAV at the recording's rate in 24 bits"""
    parts = []
    for i, f in enumerate(files):
        p = out + f".part{i}.wav"
        r = subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", f, "-map", "0:a", "-c:a", "pcm_s24le", p],
                           capture_output=True, text=True)
        if r.returncode:
            sys.exit(f"ffmpeg {f}: {r.stderr}")
        parts.append(p)
    params, frames = None, []
    for p in parts:
        with wave.open(p, "rb") as w:
            params = params or w.getparams()
            frames.append(w.readframes(w.getnframes()))
        os.remove(p)
    with wave.open(out, "wb") as w:
        w.setparams(params)
        for fr in frames:
            w.writeframes(fr)
    return out


def write_capture(path, mod, mod_path, row, text, run_lines, rc, host, audio=None, extra=()):
    lines = [f"LNX-XE10-SND v{VERSION} row={row} script={os.path.relpath(mod_path, REPO)} "
             f"script_sha={sha(text)} module_sha={file_sha(mod_path)} tool_sha={file_sha(SRC)} "
             f"runner_sha={file_sha(__file__)} host={host} "
             f"date={datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%MZ')}",
             f"I title {mod.TITLE}"]
    if audio:
        lines.append("I audio " + " ".join(f"{k}={v}" for k, v in audio.items()) + " (not committed)")
    lines += list(extra)
    sl = text.rstrip("\n").split("\n")
    lines.append(f"BEGIN:SCRIPT n={len(sl)}")
    lines += [f"S {i:04d} {s}" for i, s in enumerate(sl, 1)]
    lines.append("END:SCRIPT")
    lines.append("BEGIN:RUN")
    lines += run_lines
    lines.append(f"END:RUN rc={rc}")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    return path


def audio_info(wav_path, files=None):
    with wave.open(wav_path, "rb") as w:
        secs = w.getnframes() / w.getframerate()
        info = {"wav": wav_path, "sha256": file_sha(wav_path, 64), "bytes": os.path.getsize(wav_path),
                "rate": w.getframerate(), "seconds": f"{secs:.1f}"}
    if files:
        info["files"] = len(files)
    return info


SELFTEST_TIME = """title the drain's time stop: a FIFO that never plays out
out 0xA468 0x08
out 0xA468 0x00
out 0xA46A 0x30
pcmsrc bytes 1000 0 0 0 0
pcmfill
pcmdrain 3000000
"""

SELFTEST_UNDERRUN = """title an underrun: feeding stops for 100 ms while the PCM plays
out 0xA468 0x08
out 0xA468 0x00
out 0xA46A 0x30
pcmsrc sine 1000 -6 500 0x30 0
pcmfill 4000
out 0xA468 0x80
delay 10000
feed off
delay 100000
feed on
pcmdrain 3000000
"""


def selftest():
    """the recorder protocol, the incomplete-capture guard and snd86's time stop and underrun log (snd86 -n)"""
    import tempfile
    bad = []

    def check(cond, what):
        print(("ok   " if cond else "FAIL ") + what)
        if not cond:
            bad.append(what)

    st = ("in3: recording /data/x/20261221-in3-1920x1080p-56Hz.mkv for 0:00:02; 1920x1080p; 192000 Hz; 10 frames, "
          "0 missed, 0 duplicate, 0 not recorded, 0 not encoded, 0 incomplete, 0 invalid times, audio 2 dropped / 1 gaps")
    check(recording(st) == "/data/x/20261221-in3-1920x1080p-56Hz.mkv", "status: the file being recorded")
    check(recording("in3: recording (no file: no signal); none") is None, "status: armed without a file")
    check(recording("in3: not recording; 1920x1080p") is None, "status: not recording")
    check(drops(st) == "2/1", "status: audio drops and gaps")
    with tempfile.TemporaryDirectory() as d:
        stf = os.path.join(d, "status")
        env = {"XE10_REC_STATUS": f"cat {shlex.quote(stf)}", "XE10_REC_INPUT": "3"}
        with open(stf, "w") as f:
            f.write("in2: not recording\n" + st + "\n")
        check(wait_recording(2, env), "wait_recording: sees the input's file")
        check(not wait_settled(1.2, env), "wait_settled: not settled while it records")
        with open(stf, "w") as f:
            f.write("in3: not recording; 1920x1080p\n")
        check(wait_settled(2, env), "wait_settled: settled once it stops")
        cap = os.path.join(d, "LNX-XE10-SND-T.TXT")
        check(capture_path(cap, False) == cap, "guard: no capture yet, an incomplete run takes the name")
        with open(cap, "w") as f:
            f.write("BEGIN:RUN\nE rc=0 ok t=1\nEND:RUN rc=0\n")
        check(complete_capture(cap), "guard: a complete capture")
        check(capture_path(cap, False).endswith("-INCOMPLETE.TXT"), "guard: an incomplete run is suffixed")
        check(capture_path(cap, True) == cap, "guard: a complete run replaces it")
        with open(cap, "w") as f:
            f.write("BEGIN:RUN\nE rc=2 timeout t=1\nEND:RUN rc=2\n")
        check(capture_path(cap, False) == cap, "guard: an incomplete capture may be replaced")
        exe = build()
        for name, text, want in (("time", SELFTEST_TIME, r" pcmdrain time .* time=\d+"),
                                 ("underrun", SELFTEST_UNDERRUN, r" underrun done=")):
            sp = os.path.join(d, name + ".snd")
            with open(sp, "w") as f:
                f.write(text)
            r = subprocess.run([exe, "-n", sp], capture_output=True, text=True, timeout=60)
            check(r.returncode == 0 and re.search(want, r.stdout) is not None, f"snd86 -n: {name}")
        check("underruns=1 " in r.stdout and "cli=none" in r.stdout, "snd86 -n: the cleanup counts it")
    print("snd86run selftest: " + ("PASS" if not bad else f"FAIL ({len(bad)})"))
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("name", nargs="?")
    ap.add_argument("--list", action="store_true", help="the scripts, their rows, run times and recordings")
    ap.add_argument("--print", action="store_true", help="print the script and stop")
    ap.add_argument("--dry-run", action="store_true", help="snd86 -n on this computer")
    ap.add_argument("--no-record", action="store_true", help="run a recorded script without the recording")
    ap.add_argument("--audio", help="a recording made some other way, attached after the run")
    ap.add_argument("--out", help="capture path (default docs/probes/LNX-XE10-SND-<ROW>.TXT)")
    ap.add_argument("--no-decode", action="store_true")
    ap.add_argument("--host", default="xe10", help="the host tag in the capture header")
    ap.add_argument("--selftest", action="store_true", help="the runner's checks and snd86's stops, no machine")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if a.list:
        tot = 0
        for n in modules():
            m, _ = load(n)
            tot += m.SECONDS
            print(f"{n:14s} SND-{m.ROW:9s} {m.SECONDS:4d} s  {'rec ' if m.RECORD else 'silent'}"
                  f"{' first' if getattr(m, 'FIRST', False) else ''}  a>={m.MIN_ATT}  {m.TITLE}")
        print(f"{'':14s} {'':13s} {tot:4d} s in all")
        return 0
    if not a.name:
        ap.error("a script name, or --list")
    mod, mod_path = load(a.name)
    text = mod.build().text()
    row = mod.ROW
    if a.print:
        sys.stdout.write(text)
        return 0
    exe = build()
    flags = (["-f"] if getattr(mod, "FIRST", False) else []) + ["-a", str(mod.MIN_ATT)]
    if a.dry_run:
        d = os.path.join(BUILD, row)
        os.makedirs(d, exist_ok=True)
        sp = os.path.join(d, f"{row}.snd")
        with open(sp, "w") as f:
            f.write(text)
        r = subprocess.run([exe, "-n"] + flags + [sp], capture_output=True, text=True,
                           timeout=mod.SECONDS * 4 + 120)
        out = a.out or os.path.join(d, f"LNX-DRY-SND-{row}.TXT")
        write_capture(out, mod, mod_path, row, text, r.stdout.splitlines() + r.stderr.splitlines(), r.returncode,
                      "dry")
        print(out, f"rc={r.returncode}")
        return r.returncode
    record = mod.RECORD and not a.no_record and not a.audio
    if record:
        need = [k for k in ("XE10_REC_START", "XE10_REC_STOP", "XE10_REC_STATUS", "XE10_REC_INPUT", "XE10_REC_ROOT",
                            "XE10_WAV_DIR") if not os.environ.get(k)]
        if need:
            sys.exit(f"{row} records the line out: set {', '.join(need)} (or --no-record / --audio)")
    push(exe, text, row)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    rec_dir = None
    extra, settled = [], True
    rc, run_lines, dt = None, [], 0.0
    started = False
    try:
        if record:
            rec_dir = os.path.join(os.environ["XE10_REC_ROOT"], "snd86", f"{row}-{stamp}")
            remote_dir = os.environ.get("XE10_REC_DIR_REMOTE", os.environ["XE10_REC_ROOT"])
            remote_dir = os.path.join(remote_dir, "snd86", f"{row}-{stamp}")
            cmd = os.environ["XE10_REC_START"].format(dir=shlex.quote(remote_dir))
            started = True
            r = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=60)
            if r.returncode:
                sys.exit(f"recording start failed ({r.returncode}): {r.stderr}")
            if not wait_recording():
                sys.exit(f"the recorder's status names no file for input {os.environ['XE10_REC_INPUT']}: nothing run")
            extra.append(f"I rec start {rec_status()}")
            time.sleep(1.5)
        t0 = time.time()
        try:
            r = ssh(f"{REMOTE}/snd86 {' '.join(flags)} {REMOTE}/{row}.snd", timeout=mod.SECONDS * 4 + 300,
                    check=False)
            rc = r.returncode
            run_lines = r.stdout.decode(errors="replace").splitlines() + \
                [f"X stderr {l}" for l in r.stderr.decode(errors="replace").splitlines()]
        except subprocess.TimeoutExpired as e:
            rc = -1
            run_lines = (e.stdout or b"").decode(errors="replace").splitlines() + ["X timeout: the SSH session"]
        except KeyboardInterrupt:
            rc = -2
            run_lines = ["X interrupted"]
        dt = time.time() - t0
        if record:
            time.sleep(1.5)
    finally:
        if started:
            line = rec_status()
            subprocess.run(os.environ["XE10_REC_STOP"], shell=True, timeout=60)
            settled = wait_settled()
            extra.append(f"I rec end {line} drops={drops(line)}")
    audio = None
    if record and not settled:
        extra.append(f"I audio NOT-SETTLED: the recorder still records input {os.environ['XE10_REC_INPUT']}; "
                     f"nothing read from {rec_dir}")
    elif record:
        files = mkvs(rec_dir)
        os.makedirs(os.environ["XE10_WAV_DIR"], exist_ok=True)
        wav = extract(files, os.path.join(os.environ["XE10_WAV_DIR"], f"LNX-XE10-SND-{row}-{stamp}.wav"))
        audio = audio_info(wav, files)
        audio["rec"] = rec_dir
    elif a.audio:
        audio = audio_info(a.audio)
    ok = rc == 0 and any(l.startswith("E rc=0 ") for l in run_lines) and settled
    out = capture_path(a.out or os.path.join(REPO, "docs", "probes", f"LNX-XE10-SND-{row}.TXT"), ok)
    write_capture(out, mod, mod_path, row, text, run_lines, rc, a.host, audio, extra)
    print(f"{out} rc={rc} {dt:.0f} s" + ("" if ok else " INCOMPLETE"))
    if not a.no_decode and (audio is not None or not record):
        lines = snd86_audio.decode(out)
        dec = out[:-4] + "-decode.txt"
        with open(dec, "w") as f:
            f.write("\n".join(lines) + "\n")
        print(dec)
    return 0 if ok else (rc or 1)


if __name__ == "__main__":
    sys.exit(main())
