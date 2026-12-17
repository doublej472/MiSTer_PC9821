#!/usr/bin/env python3
"""adpcmb2_decode - check an ADPCMB2 transcript, state the BRDY rule, judge the feeds from the recording.

ADPCMB2 (tools/hwprobe/adpcmb2/adpcmb2.s) runs the scripts its seg_list names, one slot each:
the 2756 Hz PCM marker, a silence, the BRDY segments (b_idle, b_write), one pass of references
and select-000 steps per paced feed (TIMED, RESET-AFTER, RESET-BEFORE), kit 11's BRDY feed once
as the control, and the BRDY segments again. Every write and every logged 0x18C read carries
its ARTIC time from the slot start, so every window is placed from the logged times. The stream
is kit 11's (tools/hwprobe/adpcmb/adpcmb_decode.py --gen: 866.67 Hz, 1.6 s, delta-N 0x4000).

USAGE
  adpcmb2_decode.py --check ADPCMB2.TXT      the transcript against the scripts, the BRDY rule, the feeds' pace
  adpcmb2_decode.py ADPCMB2.TXT RECORDING    the above, per-segment levels, each feed's tone, level and select 000
  adpcmb2_decode.py --selftest               synthetic runs of three chips: latched, ymfm, unfed

THE BRDY RULE (from the transcript alone). A data write CLEARS BRDY when the first read after
most b_write writes (tags 11-16; BRDY set before them, tag 10) finds it clear. A flag reset
(0x110 <- 80) CLEARS it when the first read after it during playback finds it clear (tag 07 and
tags 31-34). The unit's PERIOD is fitted to the times BRDY was found again over the cons steps
(B lines: reset only, write then reset, reset then write); BRDY is SET BY THE TAKE when a flag
reset clears it and it comes back on its own, at the period (within 10 % of 576/13 ticks = one
byte at 6933.3 bytes/s). The rule: `latched` (set at START and by each take, cleared by the flag
reset only), `ymfm` (cleared by a data write, set by the take, the flag reset leaves it:
ymfm ymfm_adpcm.cpp adpcm_b_channel::write and request_data), `pending` (neither a data write
nor a flag reset alone clears it, a flag reset after a data write does: the write-then-reset
steps wait for the take, at the period), `level` (nothing clears it: set throughout), or `other`. The mask (0x110 bit 3): `hides` (no BRDY under it, set on unmasking),
`blocks` (no BRDY under it nor on unmasking) or `none` (BRDY shows under it).

THE FEEDS. Each feed's pace is its bytes per second between its first and last write, against
6933.3 (`paced` within 2 %, `fast` above 1.5 times, `slow` under 0.9 times). Its tone is judged
on its references (aref): the 866.67 Hz tone against everything else from 100 Hz to 6 kHz (under
the ADPCM-B's 6933 Hz Nyquist, so the hold or interpolation images do not count): `valid` at
20 dB or more (the stream decodes to 30.1 dB), `garbled` under 10 dB, `marginal` between, `none`
when neither the tone stands 15 dB over the floor at 866.67 Hz nor the band 10 dB over its floor.
On a valid feed: the ADPCM-B's level against the FM reference of its pass, next to the chip's
arithmetic (+5.92 dB, adpcmb_decode.adpcm_fm_db), and the select-000 table (each step against its
two nearest references) beside this board's FM law (docs/probes/PCMVOL2-steps-XE10-B1.txt) and
the core's (src/pc9821/audio/pc9821_snd86_analog.sv opna_gain), as kit 11's decoder prints them.
"""

import copy
import math
import re
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "adpcmb"))
import adpcmb_decode as k11  # noqa: E402

SRC = HERE / "adpcmb2.s"
ARTIC_HZ = k11.ARTIC_HZ
AD_BPS = k11.AD_BPS
AD_HZ = k11.AD_HZ
FM_HZ = k11.FM_HZ
BYTE_T = 576 / 13
PURITY_BAND = (100.0, 6000.0)
PURITY_VALID, PURITY_GARBLED = 20.0, 10.0
FEEDS = {0: "BRDY", 1: "TIMED", 2: "RESET-AFTER", 3: "RESET-BEFORE"}
SCRIPT_IDS = {"mark": 0, "floor": 1, "fmref": 2, "aref": 3, "astep": 4, "fm08": 5, "b_idle": 6, "b_write": 7,
              "tcal": 8}
LAW_B1, LAW_CORE = k11.LAW_B1, k11.LAW_CORE
ALL_OFF, LINES_ZERO, AD_STOP = k11.ALL_OFF, k11.LINES_ZERO, k11.AD_STOP
AD_SETUP = k11.AD_SETUP[:-1] + [("X", 0x08, 0x08), ("X", 0x00, 0x80)]
AD_INIT = AD_SETUP[:AD_SETUP.index(("X", 0x0B, 0xFF))]
PRE, POST = 16, 1


def feed_bytes():
    """What every feed writes: PRE bytes 08, the stream, POST bytes 08 (adpcmb2.s ad_data)."""
    return bytes([0x08] * PRE) + k11.stream()[0] + bytes([0x08] * POST)


def ticks(ms):
    return ms * 3072 // 10


# ---------------------------------------------------------------- the probe's scripts

def num(s):
    s = s.strip()
    if not re.fullmatch(r"[0-9A-Fa-fxX<>|&()+\-* ]+", s):
        raise ValueError(f"not a number: {s!r}")
    return int(eval(s, {"__builtins__": {}}))  # noqa: S307 - digits and operators only


def equs(src=SRC):
    out = {}
    for line in Path(src).read_text().splitlines():
        m = re.match(r"\s*\.equ\s+(\w+),\s*(\w+)", line)
        if m:
            out[m.group(1)] = int(m.group(2), 0)
    return out


def code_lines(src):
    inc = False
    for line in Path(src).read_text().splitlines():
        line = re.sub(r"/\*.*?\*/", "", line)
        if inc:
            if "*/" not in line:
                continue
            line, inc = line.split("*/", 1)[1], False
        if "/*" in line:
            line, inc = line.split("/*")[0], True
        yield line.strip()


def expand(name, args):
    if name == "OPEN_EXT":
        return [("w", "P", 0xA460, 0x01)]
    if name == "HEAD":
        return expand("OPEN_EXT", []) + [("sub", 0, 0)]
    if name == "TAIL":
        return [("at", ticks(num(args[0])))] + expand("HEAD", []) + [("end",)]
    simple = {
        "OPW": lambda: [("w", "W", num(args[0]), num(args[1]))],
        "OPX": lambda: [("w", "X", num(args[0]), num(args[1]))],
        "OPP": lambda: [("w", "P", 0xA460, num(args[0]))],
        "OPV": lambda: [("w", "P", 0xA466, num(args[0]))],
        "OPSLOT": lambda: [("slot", num(args[0]) * 30720)],
        "OPAT": lambda: [("at", ticks(num(args[0])))],
        "OPSUB": lambda: [("sub", num(args[0]), num(args[1]))],
        "OPRD": lambda: [("rd", num(args[0]))],
        "OPWATCH": lambda: [("watch", num(args[0]), num(args[1]))],
        "OPSAMP": lambda: [("samp", num(args[0]))],
        "OPCONS": lambda: [("cons", num(args[0]), num(args[1]))],
        "OPCLI": lambda: [("cli",)],
        "OPSTI": lambda: [("sti",)],
        "OPEND": lambda: [("end",)],
    }
    if name not in simple:
        raise ValueError(f"unknown script op {name}")
    return simple[name]()


def run_lines(lines, macros, env):
    out = []
    for code in lines:
        for k, v in env.items():
            code = code.replace("\\" + k, f"({v})")
        parts = code.split(None, 1)
        if parts[0] in macros:
            names, body = macros[parts[0]]
            vals = [a.strip() for a in parts[1].split(",")] if len(parts) > 1 else []
            out += run_lines(body, macros, dict(zip(names, vals)))
            continue
        m = re.fullmatch(r"\.word\s+scr_(\w+)", code)
        if m:
            out.append([m.group(1), None, None])
            continue
        m = re.fullmatch(r"\.byte\s+(.+)", code)
        if m and out:
            a = [num(v) for v in m.group(1).split(",")]
            out[-1][1:] = a
    return [tuple(r) for r in out]


def load_table(src=SRC):
    """{script name: [ops]}, the run [(script name, number, parameter)] and samp_tab."""
    scripts, cur, on = {}, None, False
    macros, body, after, lines, where, samp = {}, None, False, [], None, None
    lines_all = list(code_lines(src))
    for i, code in enumerate(lines_all):
        if code == "samp_tab:":
            samp = [int(v, 0) for v in lines_all[i + 1].split(None, 1)[1].split(",")]
        if code == "scripts:":
            on = True
            continue
        if code == "scripts_end:":
            on, after = False, True
            continue
        if on and code:
            m = re.fullmatch(r"(scr_\w+):", code)
            if m:
                cur = m.group(1)[4:]
                scripts[cur] = []
                continue
            parts = code.split(None, 1)
            args = [a.strip() for a in parts[1].split(",")] if len(parts) > 1 else []
            scripts[cur] += expand(parts[0], args)
            continue
        if not after or not code:
            continue
        m = re.fullmatch(r"\.macro\s+(\w+)\s*(.*)", code)
        if m:
            body = macros[m.group(1)] = ([a.strip() for a in m.group(2).split(",") if a.strip()], [])
            continue
        if code == ".endm":
            body = None
            continue
        if body is not None:
            body[1].append(code)
            continue
        if code == "seg_list:":
            where = lines
            continue
        if code == "seg_list_end:":
            break
        if where is not None:
            lines.append(code)
    return scripts, run_lines(lines, macros, {}), samp


def slot_of(ops):
    return next(op[1] for op in ops if op[0] == "slot")


def items(ops, fmt, par):
    """What a script logs, in order: ('w', type, reg, val, at) and the read groups."""
    out, at = [], None
    for op in ops:
        if op[0] == "at":
            at = op[1]
        elif op[0] == "w":
            val = (par & 15) if (op[2] == 0xA466 and op[3] == 0xFF) else op[3]
            out.append(("w", op[1], op[2], val, at))
            at = None
        elif op[0] == "sub":
            ws = {0: ALL_OFF, 1: k11.fm_prog(0, op[2]), 3: k11.pcm_mark(fmt), 4: AD_SETUP, 5: AD_STOP,
                  6: AD_INIT + [("X", 0x0B, op[2])], 7: []}[op[1]]
            for k, w in enumerate(ws):
                out.append(("w",) + w + (at if k == 0 else None,))
            at = None
        elif op[0] in ("rd", "watch", "samp", "cons"):
            out.append(op)
    return out


# ---------------------------------------------------------------- the transcript

SEG_RE = k11.SEG_RE
WX_RE = re.compile(r"^  ([WXR]) ([0-9A-F]{2}) ([0-9A-F]{2}) @([0-9A-F]{6})$")
P_RE = re.compile(r"^  ([PB]) ([0-9A-F]{4}) ([0-9A-F]{2}) @([0-9A-F]{6})$")
PCM_RE = k11.PCM_RE
AD_RE = re.compile(r"^  ADPCM m=([0-9A-F]{2}) bytes=([0-9A-F]{4}) rdy=([0-9A-F]{4}) polls=([0-9A-F]{8}) "
                   r"tmo=([0-9A-F]{4}) busy=([0-9A-F]{4}) lock=([0-9A-F]{4}) t0=([0-9A-F]{6}) t1=([0-9A-F]{6}) "
                   r"st0=([0-9A-F]{2}) st1=([0-9A-F]{2}) end=([0-9A-F]{2}) stall=([0-9A-F]{2})$")
AD_KEYS = ("m", "bytes", "rdy", "polls", "tmo", "busy", "lock", "t0", "t1", "st0", "st1", "end", "stall")
END_RE = k11.END_RE
bio_note = k11.bio_note
TC_RE = re.compile(r"^  TCAL n=([0-9A-F]{4}) span=([0-9A-F]{6}) min=([0-9A-F]{4}) max=([0-9A-F]{4}) "
                   r"per=([0-9A-F]{8}) use=([0-9A-F]{2})$")
TC_KEYS = ("n", "span", "min", "max", "per", "use")
DONE = "ADPCMB2 DONE"


def parse(text):
    d = dict(setup=None, setup_w=[], segs=[], restore_w=[], restore=None, done=False, lost=0)
    sect, cur = None, None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if line.startswith("BEGIN:"):
            sect = line[6:]
            continue
        if line == DONE:
            d["done"] = True
        if line.startswith("SETUP "):
            d["setup"] = dict(re.findall(r"([a-z0-9-]+(?:\(sel FF\))?)=([0-9A-F]{2})", line))
        if line.startswith("RESTORE imr(saved,now)="):
            d["restore"] = line
        if line.startswith("  LOGLOST"):
            d["lost"] += 1
        m = SEG_RE.match(line)
        if m:
            cur = dict(n=int(m.group(1), 16), t=int(m.group(2), 16), s=int(m.group(3), 16),
                       p=int(m.group(4), 16), log=[], w=[], pcm=None, ad=None, tcal=None, end=None)
            d["segs"].append(cur)
            continue
        e = None
        m = WX_RE.match(line) or P_RE.match(line)
        if m:
            e = (m.group(1), int(m.group(2), 16), int(m.group(3), 16), int(m.group(4), 16))
        if e:
            if sect in ("SETUP", "RESTORE") or cur is None:
                if e[0] in "WXP":
                    (d["restore_w"] if sect == "RESTORE" else d["setup_w"]).append(e)
            else:
                cur["log"].append(e)
                if e[0] in "WXP":
                    cur["w"].append(e)
        m = PCM_RE.match(line)
        if m and cur is not None:
            cur["pcm"] = [int(g, 16) for g in m.groups()]
        m = AD_RE.match(line)
        if m and cur is not None:
            cur["ad"] = dict(zip(AD_KEYS, (int(g, 16) for g in m.groups())))
        m = TC_RE.match(line)
        if m and cur is not None:
            cur["tcal"] = dict(zip(TC_KEYS, (int(g, 16) for g in m.groups())))
        m = END_RE.match(line)
        if m and cur is not None:
            cur["end"] = int(m.group(1), 16)
    return d


def walk(seg, want, samp, eq):
    """Hold a segment's log to the script's items: [problems], {group index: [entries]}."""
    log, bad, groups, k = seg["log"], [], {}, 0
    last_w = None
    for gi, it in enumerate(want):
        if it[0] == "w":
            e = log[k] if k < len(log) else None
            if e is None or e[:3] != it[1:4]:
                return bad + [f"log entry {k} is {e[:3] if e else None}, the script says {it[1:4]}"], groups
            if it[4] is not None and not it[4] <= e[3] <= it[4] + 1536:
                bad.append(f"{it[1:4]} at {e[3] / ARTIC_HZ * 1000:.1f} ms, due at {it[4] / ARTIC_HZ * 1000:.1f} ms")
            last_w = e
            k += 1
            continue
        got = []
        if it[0] == "rd":
            got = log[k:k + 1]
            if len(got) != 1 or got[0][:2] != ("R", it[1]):
                return bad + [f"log entry {k}: no read tagged {it[1]:02X}"], groups
        elif it[0] == "samp":
            got = log[k:k + len(samp)]
            if len(got) != len(samp) or any(e[:2] != ("R", it[1]) for e in got):
                return bad + [f"log entry {k}: not {len(samp)} reads tagged {it[1]:02X}"], groups
            for e, dl in zip(got, samp):
                if last_w is None or e[3] < last_w[3] + dl:
                    bad.append(f"a read tagged {it[1]:02X} at {e[3]:06X} is before its delay {dl}")
        elif it[0] == "watch":
            j = k
            while j < len(log) and log[j][:2] == ("R", it[1]):
                j += 1
            got = log[k:j + 1]
            if j == k or j >= len(log) or log[j][:2] != ("R", it[1] | 0x80):
                return bad + [f"log entry {k}: the watch tagged {it[1]:02X} has no first read or no end"], groups
            if j - k - 1 > eq["WATCH_CHG"]:
                bad.append(f"the watch tagged {it[1]:02X} logs {j - k - 1} changes")
            vals = [e[2] for e in got[:-1]]
            if any(a == b for a, b in zip(vals, vals[1:])) or got[-1][2] != vals[-1]:
                bad.append(f"the watch tagged {it[1]:02X}: a change that is not one, or an end that is not the last")
            if got[-1][3] - got[0][3] < it[2] - 8:
                bad.append(f"the watch tagged {it[1]:02X} lasted {got[-1][3] - got[0][3]} ticks of {it[2]}")
        elif it[0] == "cons":
            got = log[k:k + it[2]]
            if len(got) != it[2] or any(e[0] != "B" for e in got):
                return bad + [f"log entry {k}: not {it[2]} cons steps (mode {it[1]})"], groups
            for e in got:
                if e[1] != 0xFFFF and (e[1] > eq["CONS_TMO"] + 16 or (e[2] & 0x88) != 0x08):
                    bad.append(f"a cons step {e[1]:04X} {e[2]:02X}: neither a timeout nor BRDY with BUSY clear")
        groups[gi] = (k, got)
        k += len(got)
        if got and any(b[3] < a[3] for a, b in zip(got, got[1:])):
            bad.append(f"the reads tagged {it[1]:02X} go back in time")
    if k != len(log):
        bad.append(f"{len(log) - k} log entries after the script's last")
    return bad, groups


def check(text, src=SRC):
    scripts, run, samp = load_table(src)
    eq = equs(src)
    d = parse(text)
    nbytes = len(feed_bytes())
    bad = []
    if not d["done"]:
        bad.append(f"no {DONE} line")
    if d["setup"] is None:
        return bad + ["no SETUP line"]
    if d["lost"]:
        bad.append(f"{d['lost']} LOGLOST lines: the log overflowed")
    fmt = int(d["setup"].get("fmt", "00"), 16)
    if [w[:3] for w in d["setup_w"]] != LINES_ZERO + ALL_OFF:
        bad.append("SETUP writes are not every 0xA466 line at 0 and every source off")
    segs = d["segs"]
    if len(segs) != len(run):
        bad.append(f"{len(segs)} segments, seg_list has {len(run)}")
    for i, (s, (name, sid, par)) in enumerate(zip(segs, run)):
        tag = f"SEG {i:02X} ({name})"
        if s["n"] != i or s["s"] != sid or s["p"] != par:
            bad.append(f"{tag}: numbered {s['n']:02X} s={s['s']:02X} p={s['p']:02X}, expected {i:02X} "
                       f"s={sid:02X} p={par:02X}")
        ops = scripts[name]
        slot = slot_of(ops)
        b, _g = walk(s, items(ops, fmt, par), samp, eq)
        bad += [f"{tag}: {x}" for x in b]
        if any(b2[3] < a[3] for a, b2 in zip(s["log"], s["log"][1:])):
            bad.append(f"{tag}: the log goes back in time")
        feeds = any(op[:2] == ("sub", 4) for op in ops)
        ad = s["ad"]
        if feeds and ad is None:
            bad.append(f"{tag}: no ADPCM line")
        elif feeds:
            start = next((g[3] for g in s["w"] if g[:3] == ("X", 0x00, 0x80)), 0)
            if ad["m"] != par >> 4:
                bad.append(f"{tag}: ADPCM m={ad['m']:02X}, the parameter names feed {par >> 4}")
            if ad["bytes"] == 0:
                if ad["stall"] != 1:
                    bad.append(f"{tag}: no byte written and no BRDY stall")
            elif not 1 <= ad["bytes"] <= nbytes:
                bad.append(f"{tag}: ADPCM bytes={ad['bytes']}, the stream has {nbytes}")
            elif not start <= ad["t0"] <= ad["t1"] < slot:
                bad.append(f"{tag}: the feed's t0/t1 ({ad['t0']:06X}/{ad['t1']:06X}) are not after the START "
                           f"write ({start:06X}) and inside the slot")
            elif ad["bytes"] < nbytes and ad["stall"] == 0:
                bad.append(f"{tag}: the feed stopped at {ad['bytes']} of {nbytes} bytes with no stall")
            elif (ad["rdy"] > ad["bytes"] or ad["polls"] < ad["bytes"] or ad["tmo"] > ad["bytes"]
                  or ad["busy"] > ad["bytes"]):
                bad.append(f"{tag}: rdy={ad['rdy']} polls={ad['polls']} tmo={ad['tmo']} busy={ad['busy']} for "
                           f"{ad['bytes']} bytes")
            elif ad["lock"] != 0xFFFF and (ad["m"] != 1 or ad["lock"] > eq["AD_TMO"] + 16):
                bad.append(f"{tag}: lock={ad['lock']:04X} for feed {ad['m']}")
        elif ad is not None:
            bad.append(f"{tag}: an ADPCM line in a script that does not feed")
        tc = s["tcal"]
        if any(op[:2] == ("sub", 7) for op in ops):
            if tc is None:
                bad.append(f"{tag}: no TCAL line")
            elif tc["n"] > eq["TC_N"] or tc["use"] not in (0, 1) or (tc["n"] and tc["min"] > tc["max"]):
                bad.append(f"{tag}: TCAL n={tc['n']} min={tc['min']} max={tc['max']} use={tc['use']}")
            elif tc["use"] and (tc["n"] != eq["TC_N"] or tc["per"] != tc["span"] * 8
                                or abs(tc["per"] / eq["AD_PER_NOM"] - 1) > 0.003):
                bad.append(f"{tag}: TCAL per={tc['per']:08X} is not the measured span's (use=01)")
            elif not tc["use"] and tc["per"] != eq["AD_PER_NOM"]:
                bad.append(f"{tag}: TCAL per={tc['per']:08X} is not the nominal period (use=00)")
        elif tc is not None:
            bad.append(f"{tag}: a TCAL line outside tcal")
        if s["end"] is None:
            bad.append(f"{tag}: no ENDSEG line")
            continue
        if not slot <= s["end"] <= slot + 15360:
            bad.append(f"{tag}: the slot is {s['end'] / ARTIC_HZ:.3f} s, designed {slot / ARTIC_HZ:.3f} s")
        if i + 1 < len(segs):
            gap = segs[i + 1]["t"] - s["t"] - s["end"]
            if not 0 <= gap < 30720:
                bad.append(f"{tag}: the next segment starts {gap / ARTIC_HZ * 1000:.1f} ms after ENDSEG")
        if name == "mark":
            if s["pcm"] is None or s["pcm"][1] != 0 or s["pcm"][2] == 0xFFFFFF:
                bad.append(f"{tag}: the marker's PCM feed underran or never drained: {s['pcm']}")
    if [w[:3] for w in d["restore_w"]] != k11.restore_writes(d["setup"]):
        bad.append("RESTORE writes are not the probe's put-back sequence")
    imr = d["restore"]
    if imr is None or imr.split("=")[1].split()[:1] != imr.split("=")[1].split()[1:2]:
        bad.append(f"the IMR replay is missing or did not read back: {imr}")
    return bad


# ---------------------------------------------------------------- the BRDY rule

def brdy(v):
    return bool(v & 0x08)


def fit_period(seen):
    """The take period from the times BRDY was found (ticks): (period, n intervals) or None."""
    if len(seen) < 4:
        return None
    iv = np.diff(seen)
    p0 = float(np.median(iv))
    if p0 <= 0:
        return None
    k = np.concatenate(([0], np.cumsum(np.maximum(1, np.round(iv / p0)))))
    slope = float(np.polyfit(k, seen, 1)[0])
    return slope, len(iv)


def first_set(entries, t_ref):
    """Ticks from t_ref to the first entry with BRDY set (None if none)."""
    return next((e[3] - t_ref for e in entries if brdy(e[2])), None)


def brdy_occurrence(si, so, samp, scripts, fmt):
    """The facts one b_idle (si) and b_write (so) pair logs."""
    eq = equs()
    f = {}
    for seg, name in ((si, "b_idle"), (so, "b_write")):
        want = items(scripts[name], fmt, 0)
        _b, g = walk(seg, want, samp, eq)
        tags, cons, prev_w = {}, [], {}
        for gi, it in enumerate(want):
            if it[0] == "w" or gi not in g:
                continue
            idx, ents = g[gi]
            w = next((e for e in reversed(seg["log"][:idx]) if e[0] in "WXP"), None)
            if it[0] == "cons":
                cons.append((it[1], ents))
            else:
                tags[it[1]] = ents
                prev_w[it[1]] = w
        f[name] = dict(tags=tags, cons=cons, prev_w=prev_w)
    t, pw = {**f["b_idle"]["tags"], **f["b_write"]["tags"]}, {**f["b_idle"]["prev_w"], **f["b_write"]["prev_w"]}
    cons = {m: e for m, e in f["b_idle"]["cons"] + f["b_write"]["cons"]}

    def first(tag):
        return t[tag][0][2] if t.get(tag) else None

    def back(tag):
        w = pw.get(tag)
        return first_set(t[tag], w[3]) if w and t.get(tag) else None

    out = dict(raw=t, cons=cons, prev_w=pw)
    out["idle"] = first(0x01)
    out["idle_reset_first"] = first(0x03)
    out["idle_reset_back"] = back(0x03)
    out["mask_idle_any"] = any(brdy(e[2]) for e in t.get(0x04, [])[:-1])
    out["unmask_idle"] = first(0x05)
    out["start"] = first(0x06)
    out["play_reset_first"] = first(0x07)
    out["play_reset_back"] = back(0x07)
    out["mask_play_any"] = any(brdy(e[2]) for e in t.get(0x08, [])[:-1])
    out["unmask_play"] = first(0x09)
    out["stop"] = first(0x0A)
    out["stop_reset_first"] = first(0x0B)
    out["pre_write"] = t[0x10][-1][2] if t.get(0x10) else None
    out["after_write"] = [(first(g), back(g)) for g in range(0x11, 0x17)]
    out["after_write_reset"] = [(first(g), back(g)) for g in range(0x21, 0x25)]
    out["after_reset"] = [(first(g), back(g)) for g in range(0x31, 0x35)]
    out["after_reset_write"] = [(first(g), back(g)) for g in range(0x41, 0x45)]
    per = {}
    for m, ents in cons.items():
        seen = [e[3] for e in ents if e[1] != 0xFFFF]
        dl = [e[1] for e in ents if e[1] != 0xFFFF]
        per[m] = dict(n=len(ents), tmo=sum(1 for e in ents if e[1] == 0xFFFF), delta=dl,
                      fit=fit_period(seen) if len(seen) >= 4 else None)
    out["per"] = per
    return out


CONS_NAMES = {0: "flag reset, then write", 1: "write, then flag reset", 2: "flag reset only", 3: "write only"}


def waited(o):
    """{cons mode: True when its steps waited for BRDY}: a median to BRDY a quarter byte over the
    quickest step of any mode (a step that found BRDY already set waits only for BUSY)."""
    dls = [x for p in o["per"].values() for x in p["delta"]]
    quick = min(dls) if dls else 0
    return {m: bool(p["delta"]) and (p["tmo"] > 0 or float(np.median(p["delta"])) > quick + BYTE_T / 4)
            for m, p in o["per"].items()}


def brdy_rule(o):
    """(the rule's facts, the rule's name) from one occurrence. A data write clears BRDY when the
    write-only cons steps wait for it, the flag reset when the reset-only steps do; the first reads
    after the single writes and resets must agree (some clear, or none). `pending`: neither alone
    clears it, a flag reset after a data write does (the write-then-reset steps wait for the take,
    some first reads after tags 21-24 are clear); `level`: nothing clears it."""
    r = {}
    wt = waited(o)
    r["start_sets"] = o["start"] is not None and brdy(o["start"])
    r["write_clears"] = wt.get(3, False)
    r["reset_clears"] = wt.get(2, False)
    r["write_reset_clears"] = wt.get(1, False)
    wr = [a for a, _b in o["after_write_reset"] if a is not None]
    r["write_reset_reads"] = (sum(1 for v in wr if not brdy(v)), len(wr))
    writes = [a for a, _b in o["after_write"] if a is not None]
    resets = [a for a, _b in o["after_reset"] if a is not None] + (
        [o["play_reset_first"]] if o["play_reset_first"] is not None else [])
    r["write_reads"] = (sum(1 for v in writes if not brdy(v)), len(writes))
    r["reset_reads"] = (sum(1 for v in resets if not brdy(v)), len(resets))
    r["agree"] = ((r["write_reads"][0] > 0) == r["write_clears"] and (r["reset_reads"][0] > 0) == r["reset_clears"]
                  and o["pre_write"] is not None and brdy(o["pre_write"]))
    fits = [p["fit"][0] for m, p in o["per"].items() if p["fit"] and p["tmo"] == 0 and wt.get(m)]
    r["period"] = float(np.median(fits)) if fits else None
    r["take_sets"] = r["period"] is not None and abs(r["period"] / BYTE_T - 1) <= 0.10
    if o["mask_play_any"]:
        r["mask"] = "none"
    elif o["unmask_play"] is not None and brdy(o["unmask_play"]):
        r["mask"] = "hides"
    else:
        r["mask"] = "blocks"
    if not r["agree"]:
        name = "other"
    elif r["reset_clears"] and not r["write_clears"] and r["take_sets"]:
        name = "latched"
    elif r["write_clears"] and not r["reset_clears"] and r["take_sets"]:
        name = "ymfm"
    elif not r["write_clears"] and not r["reset_clears"] and r["write_reset_clears"]:
        name = "pending" if r["take_sets"] and r["write_reset_reads"][0] > 0 else "other"
    elif not r["write_clears"] and not r["reset_clears"]:
        name = "level"
    else:
        name = "other"
    return r, name


def brdy_section(d, run, samp, scripts):
    """Every BRDY occurrence's facts and rule; prints them; returns the rule (or DISAGREE)."""
    fmt = int(d["setup"].get("fmt", "00"), 16) if d["setup"] else 0
    segs = list(zip(d["segs"], run))
    occ = []
    for i, (s, (name, _sid, _p)) in enumerate(segs):
        if name == "b_idle" and i + 1 < len(segs) and segs[i + 1][1][0] == "b_write":
            occ.append((i, brdy_occurrence(s, segs[i + 1][0], samp, scripts, fmt)))
    rules = []
    print("\n## BRDY (0x18C bit 3), from the logged reads; ticks are ARTIC (307200 Hz), one byte = "
          f"{BYTE_T:.2f} ticks = {BYTE_T / ARTIC_HZ * 1e6:.1f} us")
    for i, o in occ:
        r, name = brdy_rule(o)
        rules.append((name, r))
        h = lambda v: "--" if v is None else f"{v:02X}"  # noqa: E731
        bk = lambda v: "never" if v is None else f"{v} ticks"  # noqa: E731
        print(f"   SEG {i:02X}-{i + 1:02X}:")
        print(f"      idle (START clear) after the set-up {h(o['idle'])}; flag reset: first read {h(o['idle_reset_first'])}, "
              f"BRDY back after {bk(o['idle_reset_back'])}; masked {'shows BRDY' if o['mask_idle_any'] else 'no BRDY'}, "
              f"unmasked {h(o['unmask_idle'])}")
        print(f"      START: first read {h(o['start'])}; flag reset in playback: first read {h(o['play_reset_first'])}, "
              f"BRDY back after {bk(o['play_reset_back'])}; masked {'shows BRDY' if o['mask_play_any'] else 'no BRDY'}, "
              f"unmasked {h(o['unmask_play'])}; stopped (0x100 = 00) {h(o['stop'])}, then a flag reset {h(o['stop_reset_first'])}")
        print(f"      before the writes {h(o['pre_write'])}; after each data write (first read, BRDY at): "
              + ", ".join(f"{h(a)}/{bk(b)}" for a, b in o["after_write"]))
        print("      write then flag reset: " + ", ".join(f"{h(a)}/{bk(b)}" for a, b in o["after_write_reset"])
              + "; flag reset: " + ", ".join(f"{h(a)}/{bk(b)}" for a, b in o["after_reset"])
              + "; then the write: " + ", ".join(f"{h(a)}/{bk(b)}" for a, b in o["after_reset_write"]))
        wt = waited(o)
        for m, p in sorted(o["per"].items()):
            dl = p["delta"]
            fit = (f"period {p['fit'][0]:.2f} ticks ({ARTIC_HZ / p['fit'][0]:.1f}/s) over {p['fit'][1]} intervals"
                   if p["fit"] else "no period")
            print(f"      cons {CONS_NAMES[m]}: {p['n']} steps ({'waited' if wt.get(m) else 'BRDY already set'}), "
                  f"{p['tmo']} timed out; to BRDY "
                  + (f"{min(dl)}-{max(dl)} ticks, median {float(np.median(dl)):.0f}" if dl else "--") + f"; {fit}")
        per = f"{r['period']:.2f} ticks = {r['period'] / ARTIC_HZ * 1e6:.1f} us ({ARTIC_HZ / r['period']:.1f} bytes/s)" \
            if r["period"] else "none"
        print(f"      rule: {name}. START sets BRDY: {'yes' if r['start_sets'] else 'no'}; a data write clears it: "
              f"{'yes' if r['write_clears'] else 'no'} (first read clear after {r['write_reads'][0]} of "
              f"{r['write_reads'][1]} single writes); the flag reset clears it: {'yes' if r['reset_clears'] else 'no'} "
              f"(after {r['reset_reads'][0]} of {r['reset_reads'][1]} resets); a write then the flag reset "
              f"clears it: {'yes' if r['write_reset_clears'] else 'no'} (after {r['write_reset_reads'][0]} of "
              f"{r['write_reset_reads'][1]})"
              f"{'' if r['agree'] else ' - THE SINGLE READS DISAGREE WITH THE CONS STEPS'}; "
              f"set again by the take: {'yes' if r['take_sets'] else 'no'} (period {per}, against {BYTE_T:.2f}); "
              f"mask: {r['mask']}")
    names = {n for n, _r in rules}
    rule = names.pop() if len(names) == 1 else ("none" if not names else "DISAGREE")
    print(f"   the BRDY rule: {rule}")
    return rule, rules


# ---------------------------------------------------------------- the feeds

def feed_stats(d, run):
    out = {}
    for s, (name, _sid, par) in zip(d["segs"], run):
        ad = s.get("ad")
        if not ad:
            continue
        rate = (ad["bytes"] - 1) / max((ad["t1"] - ad["t0"]) / ARTIC_HZ, 1e-9) if ad["bytes"] > 1 else 0.0
        out.setdefault(par >> 4, []).append(dict(ad, rate=rate, name=name, step=par & 15))
    return out


def pace_class(rates, stalls):
    if stalls:
        return "stall"
    if not rates:
        return "none"
    r = float(np.median(rates))
    if abs(r / AD_BPS - 1) <= 0.02:
        return "paced"
    if r > 1.5 * AD_BPS:
        return "fast"
    if r < 0.9 * AD_BPS:
        return "slow"
    return "other"


def tcal_of(d):
    return next((s["tcal"] for s in d["segs"] if s.get("tcal")), None)


def lock_on_first_poll(fs):
    """How many TIMED feeds locked on their first 0x18C read: the lock loop is the one poll that
    is not a byte's, so polls = bytes + 1 means BRDY was already set and no take was waited for."""
    return sum(1 for q in fs if q["lock"] != 0xFFFF and q["polls"] == q["bytes"] + 1)


def feeds_section(d, run):
    eq = equs()
    tc = tcal_of(d)
    print("\n## Timer A against the ARTIC (tcal)")
    if tc is None:
        print("   no TCAL line")
    elif tc["n"] == 0:
        print("   no Timer A flag: TIMED ran on the nominal period")
    else:
        per = tc["span"] * 8 / 65536
        print(f"   {tc['n']} periods over {tc['span']} ticks (intervals {tc['min']}-{tc['max']}): one byte = {per:.4f} "
              f"ticks, {ARTIC_HZ / per:.2f} bytes/s; the chip's clock against the ARTIC "
              f"{(eq['AD_PER_NOM'] / (tc['span'] * 8) - 1) * 1e6:+.0f} ppm; TIMED used "
              + ("this period" if tc["use"] else f"the nominal {eq['AD_PER_NOM'] / 65536:.4f} ticks (outside 0.3 %)"))
    print("\n## the feeds (each ADPCM line; pace = bytes/s between the first and last write, against "
          f"{AD_BPS:.1f})")
    paces = {}
    for m, fs in sorted(feed_stats(d, run).items()):
        rates = [q["rate"] for q in fs if q["bytes"] > 1]
        stalls = sum(1 for q in fs if q["stall"])
        paces[m] = pace_class(rates, stalls)
        tot = sum(q["bytes"] for q in fs)
        locks = [q["lock"] for q in fs if q["lock"] != 0xFFFF]
        first = lock_on_first_poll(fs)
        print(f"   {FEEDS[m]:<13} {len(fs)} feeds, {min(rates) if rates else 0:.1f}-{max(rates) if rates else 0:.1f} "
              f"bytes/s ({paces[m]}); BRDY found set {sum(q['rdy'] for q in fs)} of {tot} writes; "
              f"timed out/late {sum(q['tmo'] for q in fs)}; BUSY at the write {sum(q['busy'] for q in fs)}; "
              f"{stalls} stalled; polls/byte {sum(q['polls'] for q in fs) / max(tot, 1):.1f}"
              + (f"; lock {min(locks)}-{max(locks)} ticks ({len(locks)} of {len(fs)})" if m == 1 and locks else "")
              + (f"; NO TAKE SEEN: {first} of {len(locks)} locks fired on the first poll (polls = bytes + 1), "
                 "so the lock is the probe's own latency after the reset, not a BRDY a take set" if m == 1 and first else ""))
    return paces


# ---------------------------------------------------------------- the recording

ALIGN = ("fmref", "fm08")


def align(d, run, x, sr):
    """The recording time of ARTIC second s is a + b * s (kit 11's align, on fmref and fm08)."""
    env, n = k11.envelope(x, sr)
    loud = env.max()
    mark = next(t for ty, r, v, t in k11.events(d["segs"][0]) if ty == "P" and r == 0xA468 and v == 0x80)
    t, first = 0.0, None
    while first is None:
        o = k11.onset(env, n, sr, t, len(env) * n / sr, loud * 0.1)
        if o is None:
            sys.exit("SEG 00's 2756 Hz marker not found in the recording")
        if max(k11.tone(x[c], sr, o + 0.1, o + 0.6, k11.MARK_HZ) for c in (0, 1)) > 0.5 * loud:
            first = o
        t = o + 0.2
    pts = [(mark, first)]
    a, b = first - mark, 1.0
    for s, (name, _sid, _par) in zip(d["segs"], run):
        if name not in ALIGN:
            continue
        k = k11.key_on(s)
        guess = a + b * k
        o = k11.onset(env, n, sr, guess - 0.15, guess + 0.15, loud * 0.01)
        if o is None:
            continue
        pts.append((k, o))
        ts, os_ = np.array(pts).T
        if len(pts) > 2:
            b, a = np.polyfit(ts, os_, 1)
        else:
            a = os_[-1] - b * ts[-1]
    ts, os_ = np.array(pts).T
    return a, b, len(pts), float(np.max(np.abs(os_ - (a + b * ts))))


def purity(xp, sr, lo, hi):
    """(the 866.67 Hz tone over everything else in PURITY_BAND, dB; the band RMS, dBFS), L/R mean."""
    pu, br = [], []
    for c in (0, 1):
        amp = k11.tone(xp[c], sr, lo, hi, AD_HZ)
        r = k11.rms(xp[c], sr, lo, hi)
        res = math.sqrt(max(r * r - amp * amp / 2, 1e-24))
        pu.append(k11.db(amp / math.sqrt(2)) - k11.db(res))
        br.append(k11.db(r))
    return float(np.mean(pu)), k11.pmean(*br)


def measure(d, run, x, sr):
    a, b, npts, resid = align(d, run, x, sr)
    xp = k11.bandlimit(x, sr, PURITY_BAND)
    x = k11.bandlimit(x, sr)

    def lv(t0, t1, f):
        lo, hi = a + b * t0, a + b * t1
        return [k11.db(k11.tone(x[c], sr, lo, hi, f)) for c in (0, 1)]

    rows = []
    for i, (s, (name, _sid, par)) in enumerate(zip(d["segs"], run)):
        row = dict(i=i, name=name, par=par, feed=par >> 4, seg=s)
        t0 = s["t"] / ARTIC_HZ
        if name == "floor":
            lo, hi = a + b * (t0 + 0.15), a + b * (t0 + 1.15)
            row["band"] = [k11.db(k11.rms(x[c], sr, lo, hi)) for c in (0, 1)]
            row["pband"] = k11.pmean(*(k11.db(k11.rms(xp[c], sr, lo, hi)) for c in (0, 1)))
            row["fm"] = lv(t0 + 0.15, t0 + 0.85, FM_HZ)
            row["ad"] = lv(t0 + 0.15, t0 + 1.15, AD_HZ)
        elif name in ("fmref", "fm08"):
            k = k11.key_on(s)
            row["L"], row["R"] = lv(k + k11.FM_WIN[0], k + k11.FM_WIN[1], FM_HZ)
        elif name in ("aref", "astep"):
            t = k11.ad_t0(s)
            if t is not None:
                t1 = (s["t"] + s["ad"]["t1"]) / ARTIC_HZ
                p, q = t + k11.AD_WIN[0], max(t + 0.35, min(t + k11.AD_WIN[1], t1))
                row["L"], row["R"] = lv(p, q, AD_HZ)
                row["pur"], row["pb"] = purity(xp, sr, a + b * p, a + b * q)
        rows.append(row)
    return dict(rows=rows, a=a, b=b, ppm=(b - 1) * 1e6, npts=npts, resid=resid)


def floors(rows):
    fl = [r for r in rows if r["name"] == "floor"]
    return dict(band=k11.pmean(*(max(r["band"][c] for r in fl) for c in (0, 1))),
                fm=max(max(r["fm"]) for r in fl), ad=max(max(r["ad"]) for r in fl),
                pband=max(r["pband"] for r in fl))


def tone_class(refs, fl):
    if not refs:
        return "none", "no reference"
    lev = max(k11.pmean(r["L"], r["R"]) for r in refs)
    pb = max(r["pb"] for r in refs)
    pu = float(np.median([r["pur"] for r in refs]))
    why = (f"tone {lev:.1f} dBFS (floor {fl['ad']:.1f}), 100 Hz-6 kHz {pb:.1f} dBFS (floor {fl['pband']:.1f}), "
           f"tone over the rest {pu:+.1f} dB (median of {len(refs)})")
    if lev <= fl["ad"] + 15 and pb <= fl["pband"] + 10:
        return "none", why
    if pu >= PURITY_VALID:
        return "valid", why
    if pu < PURITY_GARBLED:
        return "garbled", why
    return "marginal", why


def sel000(rows, feed, fl):
    seq = [r for r in rows if r["feed"] == feed and r["name"] in ("aref", "astep") and "L" in r]
    refs = [r for r in seq if r["name"] == "aref" and max(r["L"], r["R"]) > fl["ad"] + 15]
    out = {}
    for r in seq:
        if r["name"] != "astep":
            continue
        near = [q for q in refs if q["i"] < r["i"]][-1:] + [q for q in refs if q["i"] > r["i"]][:1]
        if not near:
            continue
        L = r["L"] - float(np.mean([q["L"] for q in near]))
        R = r["R"] - float(np.mean([q["R"] for q in near]))
        out[r["par"] & 15] = dict(L=L, R=R, model=(L + R) / 2, tol=abs(L - R) / 2, n=1,
                                  margin=min(r["L"], r["R"]) - fl["ad"])
    return out


def sel000_verdict(tab):
    if not tab:
        return "none", "no ADPCM-B tone"
    law = all(abs(c["model"] - LAW_B1[v]) <= max(0.5, 3 * c["tol"]) for v, c in tab.items() if v <= 0x0D)
    law = law and all(c["model"] <= LAW_B1[0x0D] or c["margin"] < 10 for v, c in tab.items() if v >= 0x0E)
    flat = all(abs(c["model"]) <= 0.5 for c in tab.values())
    worst = max((abs(c["model"] - LAW_B1[v]) for v, c in tab.items() if v <= 0x0D), default=0.0)
    return ("fm-law" if law else "untouched" if flat else "other",
            f"01-0D within {worst:.2f} dB of the board's FM law; widest step "
            f"{max(abs(c['model']) for c in tab.values()):.1f} dB")


def verdicts(m, d, run, rule, paces):
    rows = m["rows"]
    fl = floors(rows)
    v, why, tabs = dict(rule=rule), dict(rule="the BRDY section"), {}
    for f in FEEDS:
        v[f"p{f}"], why[f"p{f}"] = paces.get(f, "none"), "the feeds section"
        refs = [r for r in rows if r["feed"] == f and r["name"] == "aref" and "L" in r]
        v[f"t{f}"], why[f"t{f}"] = tone_class(refs, fl)
    want = k11.adpcm_fm_db()
    levs, sels = [], []
    for f in FEEDS:
        if v[f"t{f}"] != "valid" or f == 0 and any(v[f"t{g}"] == "valid" for g in (1, 2, 3)):
            continue
        refs = [r for r in rows if r["feed"] == f and r["name"] == "aref" and "L" in r]
        fm = next((r for r in rows if r["feed"] == f and r["name"] == "fmref"), None)
        if fm is None:
            continue
        aL, aR = k11.pmean(*(r["L"] for r in refs)), k11.pmean(*(r["R"] for r in refs))
        diff = ((aL - fm["L"]) + (aR - fm["R"])) / 2
        levs.append(("dac" if abs(diff - want) <= 1.5 else "other",
                     f"{FEEDS[f]}: ADPCM-B L {aL:.2f} R {aR:.2f}, FM L {fm['L']:.2f} R {fm['R']:.2f} dBFS: "
                     f"{diff:+.2f} dB, the arithmetic {want:+.2f}"))
        tabs[f] = sel000(rows, f, fl)
        if any(r["feed"] == f and r["name"] == "astep" for r in rows):
            sels.append((f,) + sel000_verdict(tabs[f]))
    names = {x[0] for x in levs}
    v["adlev"] = "none" if not levs else (names.pop() if len(names) == 1 else "FEEDS DISAGREE")
    why["adlev"] = "; ".join(x[1] for x in levs) or "no valid feed"
    names = {x[1] for x in sels}
    v["sel000"] = "none" if not sels else (names.pop() if len(names) == 1 else "FEEDS DISAGREE")
    why["sel000"] = "; ".join(f"{FEEDS[f]} {s} ({w})" for f, s, w in sels) or "no valid feed"
    return v, why, tabs, fl


QUESTIONS = [("rule", "the BRDY rule")] + [(f"p{f}", f"{FEEDS[f]} feed: pace") for f in FEEDS] + \
    [(f"t{f}", f"{FEEDS[f]} feed: the tone") for f in FEEDS] + \
    [("adlev", "the ADPCM-B level against the FM (valid feeds)"), ("sel000", "select 000 on the ADPCM-B (valid feeds)")]

# What each chip predicts. LATCHED (the hypothesis kit 11 leaves): BRDY set at START and by each
# take, cleared only by the flag reset; the unit takes its one-byte latch every byte period, so
# the BRDY feed writes too fast and plays noise, and every paced feed plays the tone. YMFM
# (ymfm_adpcm.cpp): a data write clears BRDY, the take sets it, the flag reset leaves it; every
# feed plays. UNFED (a chip that takes no CPU byte and holds BRDY set in playback): BRDY set
# throughout, no tone from any feed.
MODELS = {
    "latched": dict(rule="latched", p0="fast", p1="paced", p2="paced", p3="paced", t0="garbled", t1="valid",
                    t2="valid", t3="valid", adlev="dac", sel000="fm-law"),
    "ymfm": dict(rule="ymfm", p0="paced", p1="paced", p2="paced", p3="paced", t0="valid", t1="valid",
                 t2="valid", t3="valid", adlev="dac", sel000="fm-law"),
    "unfed": dict(rule="level", p0="fast", p1="paced", p2="fast", p3="fast", t0="none", t1="none", t2="none",
                 t3="none", adlev="none", sel000="none"),
}


def mismatches(v, model):
    return [k for k, want in MODELS[model].items() if v.get(k) != want]


def report(d, run, samp, scripts, x, sr, name):
    rule, _r = brdy_section(d, run, samp, scripts)
    paces = feeds_section(d, run)
    m = measure(d, run, x, sr)
    print(f"\n## {name}")
    print(f"   alignment: {m['npts']} onsets, recorder clock {m['ppm']:+.0f} ppm against the ARTIC, "
          f"worst onset residual {m['resid'] * 1000:.1f} ms")
    print(f"\n## per segment (dBFS; FM at {FM_HZ} Hz, ADPCM-B at {AD_HZ:.2f} Hz; pur = the tone over the rest "
          f"of {PURITY_BAND[0]:.0f} Hz-{PURITY_BAND[1] / 1000:.0f} kHz)")
    for r in m["rows"]:
        s = r["seg"]
        tag = f"   SEG {r['i']:02X} {r['name']:<8}" + (f"{r['par']:02X} " if r["name"] in ("aref", "astep", "fmref", "fm08") else "   ")
        if r["name"] == "floor":
            print(tag + f"band L {r['band'][0]:7.2f} R {r['band'][1]:7.2f}  100-6k {r['pband']:7.2f}  at 440 L "
                  f"{r['fm'][0]:7.2f} R {r['fm'][1]:7.2f}  at 867 L {r['ad'][0]:7.2f} R {r['ad'][1]:7.2f}")
        elif "L" in r:
            extra = ""
            if s["ad"]:
                q = s["ad"]
                rate = (q["bytes"] - 1) / max((q["t1"] - q["t0"]) / ARTIC_HZ, 1e-9)
                extra = (f"  pur {r['pur']:+6.1f}  {FEEDS[q['m']]} {q['bytes']} bytes {rate:7.1f}/s rdy {q['rdy']} "
                         f"tmo {q['tmo']} stall {q['stall']}")
            print(tag + f"L {r['L']:8.2f}  R {r['R']:8.2f}" + extra)
        else:
            print(tag)
    v, why, tabs, fl = verdicts(m, d, run, rule, paces)
    print(f"\n   floor: band RMS {fl['band']:.1f} dBFS, 100 Hz-6 kHz {fl['pband']:.1f}; at 440 Hz {fl['fm']:.1f}, "
          f"at 866.67 Hz {fl['ad']:.1f} dBFS")
    for f, tab in tabs.items():
        print(f"\n## select 000 (0xA466 <- 0v) on the ADPCM-B, {FEEDS[f]} feed, against its own references, dB")
        print("   model = the L/R mean; tol = half |L-R| (one pass); margin = over the silence floor at 866.67 Hz; "
              "B1 FM = this board's FM (PCMVOL2-steps-XE10-B1.txt); core = opna_gain")
        print(f"{'byte':<6}{'L':>9}{'R':>9}{'model':>9}{'tol':>7}{'n':>3}{'margin':>8}{'B1 FM':>9}{'d':>8}{'core':>9}")
        for st in range(1, 16):
            c = tab.get(st)
            if c is None:
                print(f"0{st:X}    --")
                continue
            print(f"0{st:X}    {c['L']:+9.3f}{c['R']:+9.3f}{c['model']:+9.3f}{c['tol']:7.3f}{c['n']:3d}{c['margin']:8.1f}"
                  f"{LAW_B1[st]:+9.3f}{c['model'] - LAW_B1[st]:+8.3f}{LAW_CORE[st]:+9.3f}")
    fm08 = [r for r in m["rows"] if r["name"] == "fm08"]
    if fm08:
        dd = []
        for r in fm08:
            ref = next(q for q in m["rows"] if q["name"] == "fmref" and q["feed"] == r["feed"])
            dd.append(k11.pmean(r["L"], r["R"]) - k11.pmean(ref["L"], ref["R"]))
        print("   the FM at 08 in this run: " + ", ".join(f"{u:+.3f}" for u in dd) + f" dB (B1 FM {LAW_B1[8]:+.3f})")
    print("\n## verdicts")
    for key, label in QUESTIONS:
        print(f"   {label}: {v[key]} ({why[key]})")
    print("\n## the models")
    for model in MODELS:
        mm = mismatches(v, model)
        print(f"   {model}: " + ("every verdict matches" if not mm else "differs at " + ", ".join(mm)))
    return v


# ---------------------------------------------------------------- selftest: a chip and the probe

T_OUT, T_IN, T_ART, T_IO, T_BUSY = 0.3, 0.5, 1.0, 2.5, 8.3


class Chip:
    """The ADPCM-B's flags in CPU mode, in ARTIC ticks from the segment start."""

    def __init__(self, model, ppm=20.0, off=17.3):
        self.model, self.period, self.off = model, BYTE_T / (1 + ppm * 1e-6), off
        self.started, self.hold, self.brdy, self.mask, self.latch = False, False, True, 0, 0
        self.busy_until, self.next_take, self.idle_set, self.taken = -1.0, None, None, []

    def advance(self, t):
        while self.started and self.next_take <= t:
            tt = self.next_take
            if self.model == "latched":
                self.taken.append((tt, self.latch))
            elif self.model == "ymfm":
                self.taken.append((tt, None if self.brdy else self.latch))
            self.brdy = True
            self.next_take += self.period
        if self.idle_set is not None and self.idle_set <= t and not self.started and not self.hold:
            self.brdy, self.idle_set = True, None

    def next_event(self, t):
        ev = [e for e in (self.busy_until, self.next_take if self.started else None, self.idle_set)
              if e is not None and e > t]
        return min(ev) if ev else math.inf

    def status(self, t):
        self.advance(t)
        v = 0x80 if t < self.busy_until else 0
        v |= 0x20 if self.started else 0
        v |= 0x08 if self.brdy and not self.mask & 8 else 0
        return v

    def busy(self, t):
        self.busy_until = t + T_BUSY

    def write(self, t, reg, val):
        self.advance(t)
        self.busy(t)
        if reg == 0x00:
            self.brdy = True
            if val & 1:
                self.started, self.hold = False, True
            elif val & 0x80:
                self.started, self.hold, self.next_take = True, False, t + self.off
            else:
                self.started, self.hold = False, False
        elif reg == 0x08:
            self.latch = val
            if self.model == "ymfm" and self.started:
                self.brdy = False
        elif reg == 0x10:
            if not val & 0x80:
                self.mask = val & 0x1F
            elif self.model != "ymfm" and not (self.model == "unfed" and self.started):
                self.brdy = False
                if not self.started and not self.hold:
                    self.idle_set = t + 8.0


class Probe:
    """ADPCMB2's scripts run against a Chip: the transcript lines of one segment."""

    def __init__(self, model, samp, eq, cache):
        self.model, self.samp, self.eq, self.cache = model, samp, eq, cache

    def seg(self, ops, fmt, par):
        self.chip, self.t, self.log, self.sel, self.ad, self.pcm = Chip(self.model), 900.0, [], 0, None, None
        self.tcal = None
        self.last = 0
        self.par = par
        for op in ops:
            getattr(self, "op_" + op[0])(*op[1:]) if hasattr(self, "op_" + op[0]) else None
        return self.log, self.ad, self.pcm or self.tcal, self.chip.taken

    def stamp(self, ty, a, b):
        self.log.append((ty, a, b, int(self.t)))
        self.last = int(self.t)
        self.t += T_ART

    def wait_busy(self):
        if self.t < self.chip.busy_until:
            self.t = self.chip.busy_until + T_IN
        self.t += T_IN

    def xsel(self, reg):
        self.sel = reg
        self.t += T_OUT
        self.wait_busy()

    def xout(self, val):
        self.chip.write(self.t, self.sel, val)
        self.t += T_OUT

    def write(self, ty, reg, val, logged=True):
        if ty == "P":
            self.t += T_OUT
            self.stamp("P", reg, val)
            return
        self.xsel(reg)
        self.t += T_IO
        if ty == "X":
            self.xout(val)
        else:
            self.chip.busy(self.t)
            self.t += T_OUT
        if logged:
            self.stamp(ty, reg, val)
        self.wait_busy()
        self.t += T_IO

    def op_at(self, at):
        self.t = max(self.t, at)

    def op_w(self, ty, reg, val):
        self.write(ty, reg, (self.par & 15) if (reg == 0xA466 and val == 0xFF) else val)

    def op_sub(self, n, arg):
        if n == 7:
            self.op_tcal()
            return
        if n == 3:
            for k, w in enumerate(k11.pcm_mark(self.fmt)):
                if w == ("P", 0xA468, 0x80):
                    self.t += 9000
                if k == 6:
                    self.t = max(self.t, 399400)
                self.write(*w)
            self.pcm = "  PCM frames=00B000 empty=000000 drain=0618A0"
            return
        ws = {0: ALL_OFF, 1: k11.fm_prog(0, arg), 4: AD_SETUP, 5: AD_STOP, 6: AD_INIT + [("X", 0x0B, arg)]}[n]
        if n == 5:
            self.ad_end = self.chip.status(self.t)
            if self.ad:
                self.ad = self.ad.replace("end=@@", f"end={self.ad_end:02X}")
        for w in ws:
            self.write(*w)
        if n == 4:
            self.feed()

    def op_tcal(self):
        tp = 128 * self.chip.period
        n = self.eq["TC_N"]
        span = int(n * tp + 0.7)
        per = span * 8
        use = abs(per / self.eq["AD_PER_NOM"] - 1) <= 0.003
        self.per = per if use else self.eq["AD_PER_NOM"]
        self.tcal = (f"  TCAL n={n:04X} span={span:06X} min={int(tp):04X} max={int(tp) + 1:04X} "
                     f"per={self.per:08X} use={int(use):02X}")
        self.t += (n + 1) * tp

    def op_rd(self, g):
        self.stamp("R", g, self.chip.status(self.t))

    def op_watch(self, g, n):
        t0 = self.t
        v = self.chip.status(self.t)
        self.stamp("R", g, v)
        k = 0
        while self.t - t0 < n:
            ev = min(self.chip.next_event(self.t), t0 + n)
            self.t = max(self.t + 1.5, ev + 0.01)
            w = self.chip.status(self.t)
            if w != v:
                v = w
                if k < self.eq["WATCH_CHG"]:
                    k += 1
                    self.stamp("R", g, v)
        self.stamp("R", g | 0x80, v)

    def op_samp(self, g):
        ref = self.last
        for dl in self.samp:
            self.t = max(self.t, ref + dl + 0.01)
            self.stamp("R", g, self.chip.status(self.t))

    def poll(self, ok, limit, per):
        """Poll 0x18C every `per` ticks until ok(status) or the time `limit`: (status, polls, saw)."""
        polls, saw = 0, set()
        while True:
            v = self.chip.status(self.t)
            polls += 1
            saw.add(v)
            if ok(v) or self.t >= limit:
                return v, polls, saw
            ev = min(self.chip.next_event(self.t), limit)
            steps = max(1, math.ceil((ev - self.t) / per))
            self.t += steps * per
            polls += steps - 1

    def op_cons(self, mode, n):
        for _ in range(n):
            seq = {0: [(0x10, 0x80), (0x08, 0x08)], 1: [(0x08, 0x08), (0x10, 0x80)], 2: [(0x10, 0x80)],
                   3: [(0x08, 0x08)]}[mode]
            for reg, val in seq:
                self.xsel(reg)
                self.xout(val)
                ref = self.t
                self.t += T_ART
                self.wait_busy()
            v, _p, _s = self.poll(lambda s: not s & 0x80 and s & 8, ref + self.eq["CONS_TMO"], 2.0)
            dl = int(self.t - ref)
            self.log.append(("B", 0xFFFF if not (not v & 0x80 and v & 8) else dl, v, int(self.t)))
            self.last = int(self.t)
            self.t += T_ART

    def feed(self):
        mode = self.par >> 4
        key = (mode, round(self.t, 3), self.per)
        if key not in self.cache:
            self.cache[key] = self.run_feed(mode)
        st, chip, t = self.cache[key]
        self.chip, self.t = copy.deepcopy(chip), t
        self.ad = ("  ADPCM m={m:02X} bytes={bytes:04X} rdy={rdy:04X} polls={polls:08X} tmo={tmo:04X} busy={busy:04X} "
                   "lock={lock:04X} t0={t0:06X} t1={t1:06X} st0={st0:02X} st1={st1:02X} end=@@ stall={stall:02X}"
                   ).format(**st)

    def run_feed(self, mode):
        data = feed_bytes()
        nbytes = len(data)
        dl = self.eq["AD_DEADLINE"]
        st = dict(m=mode, bytes=0, rdy=0, polls=0, tmo=0, busy=0, lock=0xFFFF, t0=0xFFFFFF, t1=0xFFFFFF,
                  st0=self.chip.status(self.t), st1=0, stall=0)
        self.t += T_IN
        if mode == 1:
            self.xsel(0x08)
            self.xout(0x08)
            self.t += T_ART
            self.wait_busy()
            self.xsel(0x10)
            self.xout(0x80)
            ref = self.t
            self.wait_busy()
            v, p, _s = self.poll(lambda s: not s & 0x80 and s & 8, ref + self.eq["AD_TMO"], 1.5)
            st["polls"] += p
            if not v & 0x80 and v & 8:
                st["lock"] = int(self.t - ref)
            base = self.t + self.eq["AD_HALF"]
            self.xsel(0x08)
            for k in range(nbytes):
                due = base + ((k + 1) * self.per >> 16)
                self.t = max(self.t + T_ART, due)
                if self.t - due > self.eq["AD_HALF"]:
                    st["tmo"] += 1
                v = self.chip.status(self.t)
                st["polls"] += 1
                st["busy"] += bool(v & 0x80)
                st["rdy"] += bool(v & 8)
                self.t += T_IN
                self.xout(data[k])
                st["bytes"] += 1
                self.t += T_ART
                st["t0"] = int(self.t) if k == 0 else st["t0"]
                st["t1"] = int(self.t)
                if self.t >= dl:
                    st["stall"] = 2 if k + 1 < nbytes else 0
                    break
        else:
            self.xsel(0x08)
            for k in range(nbytes):
                tw = self.t
                per = T_IN + (T_ART if mode else 0.05)
                lim = min(dl, tw + self.eq["AD_TMO"]) if mode else dl
                v, p, saw = self.poll(lambda s: not s & 0x80 and s & 8, lim, per)
                st["polls"] += p
                if not (not v & 0x80 and v & 8):
                    if self.t >= dl:
                        st["stall"] = 1
                        break
                    st["tmo"] += 1
                elif k and not any(not s & 0x80 and not s & 8 for s in saw):
                    st["rdy"] += 1
                st["busy"] += bool(v & 0x80)
                if mode == 3:
                    self.xsel(0x10)
                    self.xout(0x80)
                    self.t += T_ART
                    self.wait_busy()
                    self.xsel(0x08)
                self.xout(data[k])
                st["bytes"] += 1
                self.t += T_ART
                st["t0"] = int(self.t) if k == 0 else st["t0"]
                st["t1"] = int(self.t)
                if mode == 2:
                    self.wait_busy()
                    self.xsel(0x10)
                    self.xout(0x80)
                    self.t += T_ART
                    self.wait_busy()
                    self.xsel(0x08)
                if st["t1"] >= dl:
                    st["stall"] = 2 if k + 1 < nbytes else 0
                    break
        st["st1"] = self.chip.status(self.t)
        return st, copy.deepcopy(self.chip), self.t


def synth_transcript(model, src=SRC, a460=0x40, fmt=0xB0, cache=None):
    """ADPCMB2's transcript on a chip that follows `model`; also {segment: the bytes the chip took}."""
    scripts, run, samp = load_table(src)
    eq = equs(src)
    cache = {} if cache is None else cache
    pr = Probe(model, samp, eq, cache)
    pr.fmt, pr.per = fmt, eq["AD_PER_NOM"]

    def fmt_w(e):
        if e[0] in "PB":
            return f"  {e[0]} {e[1]:04X} {e[2]:02X} @{e[3]:06X}"
        return f"  {e[0]} {e[1]:02X} {e[2]:02X} @{e[3]:06X}"
    L = ["ADPCMB2 v1", "BEGIN:SETUP",
         f"SETUP chip-id(sel FF)=01 a460={a460:02X} a466=40 a468=00 a46a={fmt:02X} fmt={fmt:02X}"]
    L += [fmt_w((w[0], w[1], w[2], 100 + 12 * k)) for k, w in enumerate(LINES_ZERO + ALL_OFF)]
    L += ["END:SETUP", "BEGIN:SEGMENTS"]
    T, taken = 0, {}
    for i, (name, sid, par) in enumerate(run):
        ops = scripts[name]
        slot = slot_of(ops)
        L.append(f"SEG {i:02X} t={T:08X} s={sid:02X} p={par:02X}")
        log, ad, pcm, tk = pr.seg(ops, fmt, par)
        if pcm:
            L.append(pcm)
        L += [fmt_w(e) for e in log]
        if ad:
            L.append(ad)
            taken[i] = tk
        end = slot + 5 + i % 7
        L.append(f"  ENDSEG art={end:06X} bio=0000")
        T += end + 2500
    L += ["END:SEGMENTS", "BEGIN:RESTORE"]
    setup = dict(a460=f"{a460:02X}", a468="00", a46a=f"{fmt:02X}")
    L += [fmt_w((w[0], w[1], w[2], 50 + 12 * k)) for k, w in enumerate(k11.restore_writes(setup))]
    L += [f"RESTORE imr(saved,now)=7F 7F a460={a460 & 3:02X} a468=00 a46a={fmt:02X}", "END:RESTORE", DONE]
    return "\r\n".join(L) + "\r\n", taken


FM_G = 10 ** (-18.2 / 20)
AD_SCALE = FM_G * (255 / 256 / 2) / (k11.FM_CARRIER / 2)


def decode_takes(tk, period):
    """The decoder's output samples (time in ticks, value) from the bytes a chip took (None: none)."""
    acc, step, ts, vs = 0, k11.STEP_MIN, [], []
    for t, b in tk:
        if b is None:
            continue
        for j, nib in enumerate((b >> 4, b & 15)):
            acc, step = k11.adpcm_step(acc, step, nib)
            ts.append(t + j * period / 2)
            vs.append(acc)
    return np.array(ts), np.array(vs, float)


def synth_recording(d, taken, model, law="fm-law", sr=48000, ppm=-250.0, start=2.3, seed=7):
    rng = np.random.default_rng(seed)
    ev = sorted((e for s in d["segs"] for e in k11.events(s)), key=lambda e: e[3])
    n = int((start + (ev[-1][3] + 2.5) * (1 + ppm * 1e-6)) * sr)
    x = np.zeros((2, n))

    def at(t):
        return min(n, int(round((start + t * (1 + ppm * 1e-6)) * sr)))

    def gain(att):
        return 1.0 if att == 0 or law == "untouched" else 10 ** (LAW_B1[att] / 20)
    att, keyed = 0, None
    for ty, reg, val, t in ev:
        if ty == "P" and reg == 0xA468 and val == 0x80:
            i0, i1 = at(t), at(t + 1.0)
            x[:, i0:i1] += 10 ** (-3 / 20) * np.sin(2 * np.pi * k11.MARK_HZ * np.arange(i1 - i0) / sr)
        if ty == "P" and reg == 0xA466 and val >> 5 == 0:
            att = val & 15
        if ty == "W" and reg == 0x28 and val == 0xF0:
            keyed = (t, att)
        if ty == "W" and reg == 0x28 and val == 0x00 and keyed:
            i0, i1 = at(keyed[0]), at(t)
            g = FM_G * (10 ** (LAW_B1[keyed[1]] / 20) if keyed[1] else 1.0)
            x[:, i0:i1] += g * np.sin(2 * np.pi * FM_HZ * np.arange(i1 - i0) / sr + 0.4)
            keyed = None
    period = BYTE_T / (1 + 20e-6)
    for i, tk in taken.items():
        s = d["segs"][i]
        ts, vs = decode_takes(tk, period)
        if not len(ts):
            continue
        stop = max(w[3] for w in s["w"] if w[:3] == ("X", 0x00, 0x01))
        keep = ts < stop
        ts, vs = (s["t"] + ts[keep]) / ARTIC_HZ, vs[keep]
        i0, i1 = at(ts[0]), at(ts[-1])
        tt = (np.arange(i0, i1) / sr - start) / (1 + ppm * 1e-6)
        stepv = (s["p"] & 15) if s["s"] == SCRIPT_IDS["astep"] else 0
        x[:, i0:i1] += AD_SCALE * gain(stepv) * np.interp(tt, ts, vs)
    for ty, reg, _v, t in ev:
        if ty == "P" and reg in (0xA460, 0xA466):
            i0 = at(t)
            tt = np.arange(min(int(1.5 * sr), n - i0)) / sr
            x[:, i0:i0 + len(tt)] += 0.01 * np.where(tt < 0.1, (1 - np.cos(np.pi * tt / 0.1)) / 2,
                                                       np.exp(-(tt - 0.1) / 0.4))
    x += 10 ** (-100 / 20) * rng.standard_normal(x.shape)
    return x, sr


def quiet(fn, *a):
    import contextlib
    import io
    with contextlib.redirect_stdout(io.StringIO()):
        return fn(*a)


def selftest():
    fails = []
    scripts, run, samp = load_table()
    eq = equs()
    if eq["AD_PER_NOM"] != round(BYTE_T * 65536) or eq["TC_N"] * 128 * 8 != 65536:
        fails.append(f"AD_PER_NOM {eq['AD_PER_NOM']} is not 576/13 ticks in 1/65536, or TC_N periods are not span * 8")
    names = [r[0] for r in run]
    if (len(run) != 81 or names[0] != "mark" or names[-2:] != ["b_idle", "b_write"] or names.count("b_idle") != 2
            or names.count("tcal") != 1 or names.index("tcal") > names.index("aref")):
        fails.append(f"seg_list: {len(run)} segments, {names[:4]} .. {names[-3:]}")
    for f in (1, 2, 3):
        steps = sorted(p & 15 for n, _s, p in run if n == "astep" and p >> 4 == f)
        if steps != list(range(1, 16)) or sum(1 for n, _s, p in run if n == "aref" and p >> 4 == f) != 6:
            fails.append(f"feed {f}: steps {steps}")
        if [n for n, _s, p in run if p >> 4 == f and n in ("fmref", "fm08")] != ["fmref", "fm08"]:
            fails.append(f"feed {f}: no fmref and fm08 of its own")
    if [(n, p) for n, _s, p in run if p >> 4 == 0 and n in ("aref", "astep", "fmref")] != [("fmref", 0), ("aref", 0)]:
        fails.append("the BRDY feed control is not one fmref and one aref")
    secs = sum(slot_of(scripts[n]) for n, _s, _p in run) / ARTIC_HZ
    if not 120 <= secs <= 180:
        fails.append(f"the run lasts {secs:.1f} s")
    if samp is None or samp[-1] < 3.9 * BYTE_T or samp[0] != 0:
        fails.append(f"samp_tab {samp} does not span four byte periods from the write")
    _b, dec = k11.stream()
    y = dec[2000:20000] - dec[2000:20000].mean()
    a = 2 * abs(np.dot(y, np.exp(-2j * np.pi * np.arange(len(y)) / 16))) / len(y)
    pur = k11.db(a / math.sqrt(2)) - k11.db(math.sqrt(np.mean(y ** 2) - a * a / 2))
    if not PURITY_VALID + 5 <= pur:
        fails.append(f"the stream decodes to {pur:.1f} dB tone over the rest, too close to the valid threshold")
    if sel000_verdict({v: dict(model=0.1, tol=0.05, margin=60) for v in range(1, 16)})[0] != "untouched" or \
            sel000_verdict({v: dict(model=LAW_B1[v], tol=0.05, margin=60) for v in range(1, 16)})[0] != "fm-law":
        fails.append("sel000_verdict does not tell the FM law from an untouched ADPCM-B")
    probes = Path(__file__).resolve().parents[3] / "docs" / "probes"
    for cap, want in (("ADPCMB2-XE10.TXT", "pending"), ("core/ADPCMB2-CORE-d4f06ba2-s1.TXT", "level")):
        if (probes / cap).exists():
            dc = parse((probes / cap).read_bytes().decode("ascii", "replace"))
            rule, _r = quiet(brdy_section, dc, run, samp, scripts)
            if rule != want:
                fails.append(f"docs/probes/{cap}: the BRDY rule reads {rule}, its write-then-reset steps say {want}")
            fs = feed_stats(dc, run).get(1, [])
            if cap.startswith("ADPCMB2") and lock_on_first_poll(fs) != len(fs):
                fails.append(f"docs/probes/{cap}: {lock_on_first_poll(fs)} of {len(fs)} TIMED locks on the first poll")
    results = {}
    for model in MODELS:
        text, taken = synth_transcript(model)
        bad = check(text)
        if bad:
            fails.append(f"check() rejects the {model} transcript: " + "; ".join(bad[:3]))
        d = parse(text)
        rule, _r = quiet(brdy_section, d, run, samp, scripts)
        if rule != MODELS[model]["rule"]:
            fails.append(f"{model}: the BRDY rule reads {rule}")
        if model == "latched":
            for mut, what in (
                    (lambda s: s.replace(DONE, ""), "no DONE line"),
                    (lambda s: s.replace("  P A466 07", "  P A466 08", 1), "a wrong select-000 step"),
                    (lambda s: re.sub(r"(  W 28 F0 @)([0-9A-F]{6})",
                                      lambda mm: mm.group(1) + f"{int(mm.group(2), 16) + 3000:06X}", s, count=1),
                     "a late write"),
                    (lambda s: s.replace("  ENDSEG", "  LOGLOST 0001\r\n  ENDSEG", 1), "a log overflow"),
                    (lambda s: s.replace("empty=000000", "empty=000003"), "an underrun"),
                    (lambda s: re.sub(r"  ADPCM [^\r]*\r\n", "", s, count=1), "a missing ADPCM line"),
                    (lambda s: s.replace("ADPCM m=01 bytes=", "ADPCM m=02 bytes=", 1), "a wrong feed"),
                    (lambda s: s.replace(f"ADPCM m=02 bytes={len(feed_bytes()):04X}", "ADPCM m=02 bytes=2000", 1),
                     "a short feed with no stall"),
                    (lambda s: re.sub(r"  R 05 ([0-9A-F]{2}) @[0-9A-F]{6}\r\n", "", s, count=1), "a missing read"),
                    (lambda s: re.sub(r"(  R 82 [0-9A-F]{2} @[0-9A-F]{6}\r\n)", r"\1\1", s, count=1),
                     "a doubled watch end"),
                    (lambda s: re.sub(r"  B [0-9A-F]{4} [0-9A-F]{2} @[0-9A-F]{6}\r\n", "", s, count=1),
                     "a missing cons step"),
                    (lambda s: re.sub(r"  B 00([0-9A-F]{2}) ([0-9A-F]{2})", r"  B 0FFF \2", s, count=1),
                     "a cons step past its timeout"),
                    (lambda s: re.sub(r"(  TCAL [^\r]* per=)([0-9A-F]{8})", lambda mm: mm.group(1) + "002C4E00", s),
                     "a TCAL period that is not its span's"),
                    (lambda s: re.sub(r"  TCAL [^\r]*\r\n", "", s), "a missing TCAL line")):
                if mut(text) == text or not check(mut(text)):
                    fails.append(f"check() accepts {what}")
        paces = quiet(feeds_section, d, run)
        x, sr = synth_recording(d, taken, model)
        m = measure(d, run, x, sr)
        if abs(m["ppm"] + 250) > 25 or m["resid"] > 0.006:
            fails.append(f"{model}: recorder clock {m['ppm']:+.1f} ppm (planted -250), residual {m['resid'] * 1000:.1f} ms")
        v, why, tabs, fl = verdicts(m, d, run, rule, paces)
        if fl["band"] > -80:
            fails.append(f"{model}: the band-limited floor reads {fl['band']:.1f} dBFS")
        for f, tab in tabs.items():
            for st, c in tab.items():
                if st < 14 and abs(c["model"] - LAW_B1[st]) > 0.1:
                    fails.append(f"{model} {FEEDS[f]} select 000 0{st:X}: {c['model']:+.3f}, planted {LAW_B1[st]:+.3f}")
        mm = mismatches(v, model)
        if mm:
            fails.append(f"{model}: classified wrongly at " + ", ".join(f"{k}={v[k]} ({why[k]})" for k in mm))
        results[model] = v
        print(f"selftest: {model}: rule {v['rule']}; " + ", ".join(f"{FEEDS[f]} {v[f'p{f}']}/{v[f't{f}']}" for f in FEEDS)
              + f"; level {v['adlev']}; select 000 {v['sel000']}")
    for model, v in results.items():
        for other in MODELS:
            if other != model and not mismatches(v, other):
                fails.append(f"a {model} run also passes as the {other} model")
    for f in fails:
        print("SELFTEST FAIL: " + f)
    print("selftest: " + ("FAIL" if fails else "PASS"))
    return 1 if fails else 0


def main(argv):
    if argv[:1] == ["--selftest"]:
        return selftest()
    if argv[:1] == ["--check"] and len(argv) == 2 or len(argv) == 2 and not argv[0].startswith("-"):
        path = argv[1] if argv[0] == "--check" else argv[0]
        text = Path(path).read_bytes().decode("ascii", "replace")
        bad = check(text)
        for b in bad:
            print("CHECK FAIL: " + b)
        if bio_note(text):
            print(bio_note(text))
        d = parse(text)
        scripts, run, samp = load_table()
        print(f"{len(d['segs'])} segments: " + ("FAIL" if bad else "the transcript matches the scripts"))
        if argv[0] == "--check":
            if len(d["segs"]) == len(run) and d["setup"]:
                brdy_section(d, run, samp, scripts)
                feeds_section(d, run)
            return 1 if bad else 0
        x, sr = k11.load(argv[1])
        report(d, run, samp, scripts, x, sr, Path(argv[1]).name)
        return 1 if bad else 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
