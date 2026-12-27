#!/usr/bin/env python3
"""Run one snd86 script on the core in simulation (tests/pc9821/tb_pc9821_snd86_script), decode it, and compare it
with an Xe10 capture of the same script.

    python3 tools/xe10/snd86/snd86core.py NAME                  run the script on the core, write the capture, decode
    python3 tools/xe10/snd86/snd86core.py NAME --diff XE10.TXT  the same, then compare it with the Xe10's capture
    python3 tools/xe10/snd86/snd86core.py --diff XE10.TXT CORE.TXT   compare two captures already made
    python3 tools/xe10/snd86/snd86core.py --list                the scripts, with their simulated run times

NAME is a module in tools/xe10/snd86/scripts/. The bench runs snd86.c itself (built against the simulated ports, see
tests/pc9821/tb_pc9821_snd86_script.cpp), so the log has the Xe10's format. Its WAV is the core's line out at 48 kHz.
The capture, LNX-CORE-SND-<ROW>.TXT, its WAV and its decode go to .build/snd86core/<ROW>-<stamp>/ (--out-dir), never
to docs/probes: a core run is not evidence about the machine.

The rhythm ROM is the 8 KiB at 0x49000 of the firmware pack (PC98_PACK, default build/pc98pack.bin; `make pack
PC98_DUMPS=<dir>`). A pack whose region is all zeros is refused: a zero ROM turns every drum into a sawtooth.

The simulation runs about 65 times slower than the machine (SECONDS in each script is the machine's time): a 25 s
script takes about half an hour. Run it inside `nice -n 19 systemd-run --user --scope -q -p MemoryMax=16G
-p MemorySwapMax=0`.

--diff compares, case by case, every register read in the logs exactly (in, inw, opnr, opxr; a wait's outcome and
last value; the as-found line), and every value of the two decodes with the tolerances below.
"""

import argparse
import datetime
import hashlib
import importlib.util
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, HERE)
import snd86_audio  # noqa: E402
import snd86run  # noqa: E402

BENCH = "snd86_script"
TB = os.path.join(REPO, "tests", "pc9821", f"tb_pc9821_{BENCH}.sv")
BUILD = os.path.join(REPO, ".build", "snd86core")
OBJ = os.path.join(BUILD, "obj")
EXE = os.path.join(OBJ, f"Vtb_pc9821_{BENCH}")
RHYTHM_OFFSET, RHYTHM_BYTES = 0x49000, 0x2000      # tools/images/build_pack.py RHYTHM_OFFSET / RHYTHM_SIZE
SIM_SLOWDOWN = 65                                    # wall seconds per machine second, measured on this bench
VERSION = 1

# --diff tolerances (defaults; each has an option)
TOL = {"level_db": 0.5, "pitch_ppm": 500.0, "time_rel": 0.02, "time_abs": 2.0, "ratio": 0.02}


def sha(data, n=16):
    return hashlib.sha256(data if isinstance(data, bytes) else data.encode()).hexdigest()[:n]


def file_sha(path, n=16):
    with open(path, "rb") as f:
        return sha(f.read(), n)


# ---- the rhythm ROM ----

def rhythm_hex(pack, out):
    """the pack's rhythm region as 4096 little-endian words for $readmemh; refuses a missing pack or a zero region"""
    if not os.path.exists(pack):
        sys.exit(f"no firmware pack at {pack}: build one with `make pack PC98_DUMPS=<dir>` or set PC98_PACK")
    with open(pack, "rb") as f:
        data = f.read()
    region = data[RHYTHM_OFFSET:RHYTHM_OFFSET + RHYTHM_BYTES]
    if len(region) != RHYTHM_BYTES:
        sys.exit(f"{pack}: {len(data)} bytes, too short for the rhythm region at 0x{RHYTHM_OFFSET:X}")
    if not any(region):
        sys.exit(f"{pack}: the rhythm region (0x{RHYTHM_OFFSET:X}, OPNA_ADPCM.ROM) is all zeros, which turns every "
                 "drum into a sawtooth: rebuild the pack with the YM2608 rhythm ROM (`make pack PC98_DUMPS=<dir>`)")
    with open(out, "w") as f:
        for i in range(0, RHYTHM_BYTES, 2):
            f.write(f"{region[i] | (region[i + 1] << 8):04x}\n")
    return sha(region)


# ---- the bench ----

def build(jobs):
    """the bench as tools/bench.py builds it (its manifest's sources), optimised, into .build/snd86core/obj"""
    spec = importlib.util.spec_from_file_location("bench", os.path.join(REPO, "tools", "bench.py"))
    bench = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(bench)
    _marker, _claim, files = bench.load_manifest()[BENCH]
    os.makedirs(OBJ, exist_ok=True)
    argv = ["verilator", "--binary", "--timing", "-j", str(jobs), "-O3", "-CFLAGS", "-O2",
            *bench.VERILATOR_WARN_FLAGS, "-Isrc/z486", "-Isrc/z486/x87", "-Itests/pc9821",
            "--top-module", f"tb_pc9821_{BENCH}", "--Mdir", os.path.relpath(OBJ, REPO), *files,
            os.path.relpath(TB, REPO)]
    log = os.path.join(BUILD, "build.log")
    with open(log, "w") as f:
        r = subprocess.run(argv, cwd=REPO, stdout=f, stderr=subprocess.STDOUT)
    if r.returncode:
        sys.exit(f"the bench build failed (see {log})")
    return EXE


def run_bench(text, row, out_dir, pack, flags, io, out_level, tail_ms):
    os.makedirs(out_dir, exist_ok=True)
    script = os.path.join(out_dir, f"{row}.snd")
    with open(script, "w") as f:
        f.write(text)
    rom = os.path.join(out_dir, "rhythm.hex")
    rom_sha = rhythm_hex(pack, rom)
    log = os.path.join(out_dir, f"{row}.log")
    wav = os.path.join(out_dir, f"LNX-CORE-SND-{row}.wav")
    argv = [EXE, f"+SCRIPT={script}", f"+LOG={log}", f"+WAV={wav}", f"+RHYTHM={rom}",
            f"+FIRST={1 if '-f' in flags else 0}", f"+MINATT={flags[flags.index('-a') + 1]}",
            f"+XE10IO={1 if io == 'xe10' else 0}", f"+OUTLEVEL={out_level}", f"+TAIL_MS={tail_ms}"]
    t0 = time.time()
    r = subprocess.run(argv, cwd=out_dir, capture_output=True, text=True)
    dt = time.time() - t0
    with open(os.path.join(out_dir, "bench.out"), "w") as f:
        f.write(r.stdout + r.stderr)
    if r.returncode or not os.path.exists(log):
        sys.exit(f"the bench failed (rc={r.returncode}, see {out_dir}/bench.out)")
    with open(log) as f:
        run_lines = f.read().splitlines()
    rc = next((int(m.group(1)) for l in run_lines for m in [re.match(r"E rc=(\d+)", l)] if m), -1)
    return run_lines, rc, wav, dt, rom_sha


def git_rev():
    r = subprocess.run(["git", "describe", "--always", "--dirty"], cwd=REPO, capture_output=True, text=True)
    return r.stdout.strip() or "-"


def write_capture(path, mod, mod_path, row, text, run_lines, rc, audio, core):
    lines = [f"LNX-CORE-SND v{VERSION} row={row} script={os.path.relpath(mod_path, REPO)} "
             f"script_sha={sha(text)} module_sha={file_sha(mod_path)} "
             f"tool_sha={file_sha(os.path.join(HERE, 'snd86.c'))} bench_sha={file_sha(TB)} rtl={git_rev()} host=core "
             f"date={datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%MZ')}",
             f"I title {mod.TITLE}",
             "I core " + " ".join(f"{k}={v}" for k, v in core.items()) + " (a core run: not evidence about the Xe10)",
             "I audio " + " ".join(f"{k}={v}" for k, v in audio.items()) + " (not committed)"]
    sl = text.rstrip("\n").split("\n")
    lines.append(f"BEGIN:SCRIPT n={len(sl)}")
    lines += [f"S {i:04d} {s}" for i, s in enumerate(sl, 1)]
    lines.append("END:SCRIPT")
    lines.append("BEGIN:RUN")
    lines += run_lines
    lines.append(f"END:RUN rc={rc}")
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")


# ---- the comparison ----

READ_OPS = ("in", "inw", "opnr", "opxr", "wait")
ARTIC_PORTS = {"005C", "005D", "005E", "005F"}


def log_reads(raw):
    """{case: [(key, text)]}: each read of the log, keyed by its script line and its count on that line"""
    out, seen, case = {}, {}, "start"
    for l in raw:
        if l.startswith("H found"):
            out.setdefault("found", []).append(("found", re.sub(r"\bimr_s=\S+ ", "", l)))
        if not l.startswith("L "):
            continue
        e = snd86_audio.Ev(l)
        if e.op == "note" and e.rest.startswith("case "):
            case = e.rest.split(" ", 2)[2] if len(e.rest.split(" ", 2)) > 2 else e.rest
            continue
        if e.op not in READ_OPS:
            continue
        p = e.rest.split()
        if e.op in ("in", "inw") and p[0].upper().zfill(4) in ARTIC_PORTS:
            continue
        if e.op == "wait":
            val = f"wait {p[0]} {p[1]} v={e.kv.get('v', '?')}" + (f" {p[-1]}" if not p[-1].startswith("v=") else "")
        else:
            val = f"{e.op} {' '.join(p)}"
        n = seen.get(e.line, 0)
        seen[e.line] = n + 1
        out.setdefault(case, []).append((f"L{e.line:04d}#{n}", val))
    return out


def classify(key):
    k = key.lower()
    if re.search(r"ppm", k):
        return "ppm"
    if re.search(r"ratio|^ta$|^eos$|^brdy$", k):
        return "ratio"
    if re.search(r"(^|_)(db|dbfs)($|_)|^l$|^r$|peak|^h\d$|^fund|^tone$|^pcm$|^fm$|(^|_)re_|level|energy|gain", k):
        return "level"
    if re.search(r"(^f$|^f[lr]$|hz|^meas$|^nominal$|freq|centroid)", k):
        return "pitch"
    if re.search(r"us|tick|_ms|ms_|_s$|^dur|period|onset|time", k):
        return "time"
    return "exact"


def nums(v):
    out = []
    for x in v.split(","):
        x = x.rstrip("!").split("/")[0]
        try:
            out.append(float(x))
        except ValueError:
            return None
    return out


def within(kind, a, b, tol):
    if kind == "level":
        return abs(a - b) <= tol["level_db"], f"{b - a:+.2f} dB"
    if kind == "ppm":
        return abs(a - b) <= tol["pitch_ppm"], f"{b - a:+.0f} ppm"
    if kind == "pitch":
        d = (b / a - 1) * 1e6 if a else float("inf")
        return abs(d) <= tol["pitch_ppm"], f"{d:+.0f} ppm"
    if kind == "ratio":
        return abs(a - b) <= tol["ratio"], f"{b - a:+.3f}"
    if kind == "time":
        lim = max(tol["time_abs"], abs(a) * tol["time_rel"])
        return abs(a - b) <= lim, f"{b - a:+g} ({(b / a - 1) * 100 if a else 0:+.1f}%)"
    return a == b, f"{a:g} -> {b:g}"


def decode_kv(line):
    """(key, {name: value}) of a decode line: the key is the words before the first name=value"""
    words = line.split()
    key = []
    for w in words:
        if "=" in w:
            break
        key.append(w)
    kv = re.findall(r"([A-Za-z_][\w]*)=(\S+)", line)
    return " ".join(key), kv


def show(path):
    p = os.path.abspath(path)
    return os.path.relpath(p, REPO) if p.startswith(REPO + os.sep) else p


def compare(xe10, core, tol, wav_x=None, wav_c=None):
    hx, _, rx = snd86_audio.parse_capture(xe10)
    hc, _, rc_ = snd86_audio.parse_capture(core)
    out = [f"# snd86core.py --diff {show(xe10)} {show(core)}",
           f"# tolerances: level {tol['level_db']} dB, pitch {tol['pitch_ppm']:g} ppm, time {tol['time_rel'] * 100:g}% "
           f"(at least {tol['time_abs']:g}), ratio {tol['ratio']}; reads exact"]
    if hx.get("script_sha") != hc.get("script_sha"):
        out.append(f"WARN the scripts differ: script_sha {hx.get('script_sha')} (Xe10) {hc.get('script_sha')} (core)")
    bad = 0
    # register reads, per case
    lx, lc = log_reads(rx), log_reads(rc_)
    cases = list(dict.fromkeys(list(lx) + list(lc)))
    for case in cases:
        a, b = dict(lx.get(case, [])), dict(lc.get(case, []))
        keys = list(dict.fromkeys(list(a) + list(b)))
        diff = [(k, a.get(k, "-"), b.get(k, "-")) for k in keys if a.get(k) != b.get(k)]
        bad += len(diff)
        out.append(f"READS {case} n={len(keys)} differ={len(diff)}")
        for k, va, vb in diff[:20]:
            out.append(f"  {k} xe10: {va} | core: {vb}")
        if len(diff) > 20:
            out.append(f"  ... {len(diff) - 20} more")
    # the decodes
    dx = snd86_audio.decode(xe10, wav_x)
    dc = snd86_audio.decode(core, wav_c)
    mx, mc = {}, {}
    for d, m in ((dx, mx), (dc, mc)):
        for l in d:
            if l.startswith("#") or l.startswith("ALIGN"):
                continue
            k, kv = decode_kv(l)
            m.setdefault(k, []).append(kv)
    for l in dx + dc:
        if l.startswith("ALIGN"):
            out.append(("XE10 " if l in dx else "CORE ") + l)
    for key in list(dict.fromkeys(list(mx) + list(mc))):
        if key not in mx or key not in mc:
            out.append(f"ONLY-{'XE10' if key in mx else 'CORE'} {key}")
            continue
        for i, (kva, kvb) in enumerate(zip(mx[key], mc[key])):
            # pair the values by name and occurrence (a line may repeat a name, as PRESC's n= does)
            seen, pos = {}, {}
            for j, (name, _v) in enumerate(kvb):
                pos.setdefault(name, []).append(j)
            res = []
            for name, va in kva:
                k = seen.get(name, 0)
                seen[name] = k + 1
                if k >= len(pos.get(name, [])):
                    continue
                vb = kvb[pos[name][k]][1]
                kind = classify(name)
                na, nb = nums(va), nums(vb)
                if na is None or nb is None or len(na) != len(nb):
                    ok, txt = va == vb, f"{va} -> {vb}"
                else:
                    ok, txt = True, []
                    for x, y in zip(na, nb):
                        o, t = within(kind, x, y, tol)
                        ok &= o
                        txt.append(t)
                    txt = ", ".join(txt)
                if not ok:
                    bad += 1
                res.append(f"{'' if ok else '!'}{name}[{kind}] {va} | {vb} ({txt})")
            out.append(f"ROW {key}{f' #{i}' if len(mx[key]) > 1 else ''}: " + "; ".join(res))
    out.append(f"DIFF {'SAME' if bad == 0 else 'DIFFERS'} outside_tolerance={bad}")
    return out, bad


# ---- main ----

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("name", nargs="?", help="a script in tools/xe10/snd86/scripts/")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--diff", nargs="+", metavar="CAPTURE",
                    help="the Xe10's capture (with NAME: compare the run with it), or XE10.TXT CORE.TXT")
    ap.add_argument("--xe10-wav", help="the Xe10 capture's WAV, if not where its header says")
    ap.add_argument("--core-wav", help="the core capture's WAV, if not where its header says")
    ap.add_argument("--pack", default=os.environ.get("PC98_PACK", os.path.join(REPO, "build", "pc98pack.bin")))
    ap.add_argument("--io", choices=("xe10", "fast"), default="xe10", help="OSD CPU IO port timing (default xe10)")
    ap.add_argument("--out-level", type=int, default=0, choices=(0, 1, 2), help="OSD Output level 0/-6/-12 dB")
    ap.add_argument("--tail-ms", type=int, default=500, help="line out recorded after the script")
    ap.add_argument("--out-dir", help="default .build/snd86core/<ROW>-<stamp>")
    ap.add_argument("--no-build", action="store_true", help="use the bench already built")
    ap.add_argument("--jobs", type=int, default=4)
    for k, v in TOL.items():
        ap.add_argument("--tol-" + k.replace("_", "-"), type=float, default=v)
    a = ap.parse_args()
    tol = {k: getattr(a, "tol_" + k) for k in TOL}
    if a.list:
        for n in snd86run.modules():
            m, _ = snd86run.load(n)
            print(f"{n:14s} SND-{m.ROW:9s} {m.SECONDS:4d} s on the machine, ~{m.SECONDS * SIM_SLOWDOWN / 60:4.0f} min "
                  f"simulated  {m.TITLE}")
        return 0
    if not a.name:
        if a.diff and len(a.diff) == 2:
            lines, bad = compare(a.diff[0], a.diff[1], tol, a.xe10_wav, a.core_wav)
            print("\n".join(lines))
            return 1 if bad else 0
        ap.error("a script name, --list, or --diff XE10.TXT CORE.TXT")
    mod, mod_path = snd86run.load(a.name)
    text = mod.build().text()
    row = mod.ROW
    flags = (["-f"] if getattr(mod, "FIRST", False) else []) + ["-a", str(mod.MIN_ATT)]
    if not (a.no_build and os.path.exists(EXE)):
        build(a.jobs)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    out_dir = os.path.abspath(a.out_dir or os.path.join(BUILD, f"{row}-{stamp}"))
    run_lines, rc, wav, dt, rom_sha = run_bench(text, row, out_dir, a.pack, flags, a.io, a.out_level, a.tail_ms)
    audio = snd86run.audio_info(wav)
    core = {"io_timing": a.io, "out_level": ["0dB", "-6dB", "-12dB"][a.out_level], "board_level": "0dB",
            "rhythm_sha": rom_sha, "wall_s": f"{dt:.0f}"}
    cap = os.path.join(out_dir, f"LNX-CORE-SND-{row}.TXT")
    write_capture(cap, mod, mod_path, row, text, run_lines, rc, audio, core)
    lines = snd86_audio.decode(cap)
    dec = cap[:-4] + "-decode.txt"
    with open(dec, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"{cap} rc={rc} {dt:.0f} s wall for {audio['seconds']} s")
    print(dec)
    if a.diff:
        dlines, bad = compare(a.diff[0], cap, tol, a.xe10_wav)
        dpath = cap[:-4] + "-diff.txt"
        with open(dpath, "w") as f:
            f.write("\n".join(dlines) + "\n")
        print(dpath, "SAME" if bad == 0 else f"{bad} outside tolerance")
    return rc


if __name__ == "__main__":
    sys.exit(main())
