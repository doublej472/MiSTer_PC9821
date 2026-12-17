#!/usr/bin/env python3
"""adpcmb_decode - build ADPCMB's ADPCM-B stream, check an ADPCMB transcript, read its recording.

ADPCMB (tools/hwprobe/adpcmb/adpcmb.s) runs the scripts its seg_list names, one slot each: the
2756 Hz PCM marker, a silence, two passes of the tests and their references, an FM and an
ADPCM-B reference. Every write is logged with its ARTIC time from the slot start, and each
ADPCM-B feed with its byte count and first and last write, so every window below is placed from
the logged times, not from the table.

USAGE
  adpcmb_decode.py --gen OUT.bin              write the ADPCM-B stream the probe embeds
  adpcmb_decode.py --check ADPCMB.TXT         the transcript against the probe's scripts
  adpcmb_decode.py ADPCMB.TXT RECORDING       per-segment levels, the select-000 table, the verdicts
  adpcmb_decode.py --selftest                 synthetic transcripts and recordings of four models

THE STREAM. An 866.67 Hz sine (16 samples a period at delta-N 0x4000: the FM sample rate
7.9872 MHz / 144 times 0x4000 / 65536 = 13866.67 Hz, ymfm ymfm_adpcm.cpp adpcm_b_channel::clock)
at half the decoder's range, 1.6 s, encoded greedily with the ADPCM-B decoder's own arithmetic
(ymfm adpcm_b_channel::clock: delta = (2 * (n & 7) + 1) * step / 8, the step scaled by 57 57 57
57 77 102 128 153 / 64 and held in 127..24576), high nibble first. The level it should play at
against the FM reference is computed from the same arithmetic: the junction adds the ADPCM-B as
(output * level) >> 9 and an FM carrier as its 14-bit operator output >> 1 (ymfm ymfm_opn.cpp
ym2608 `m_adpcm_b.output(m_last_fm, 1)` and `m_fm.output(m_last_fm.clear(), 1, ...)`), a TL-0
carrier peaking at 8168 (the exponent table's (1018 | 0x400) << 2), and the output interpolates
linearly between decoded samples (ymfm adpcm_b_channel::output), a sinc^2(f / fs) droop.

THE QUESTIONS AND THEIR SEGMENTS
  A   aref against fmref (each pass): the ADPCM-B's level against the FM's; `dac` within 1.5 dB
      of the arithmetic above, `none` when no 866.67 Hz tone stands 15 dB over the floor. The
      feed's pace: bytes per second between the first and the last write, against 6933.3
      (`paced` within 2 %, `fast` above 1.5 times: BRDY did not pace the writes). A pass whose
      feed is not `paced` reads `void` for the level, and the select-000 table is void: the
      bytes did not reach the chip at its rate, so the 866.67 Hz band measures no decoded tone.
  S   astep 01-0F against the two nearest arefs: the select-000 table, against the FM's law on
      this board (docs/probes/PCMVOL2-steps-XE10-B1.txt, the L/R mean) and the core's law
      (src/pc9821/audio/pc9821_snd86_analog.sv opna_gain): `fm-law`, `untouched` or `other`.
  G   g_close: channel 4 keyed open, closed mid-note, reopened: while closed it `continues` or is
      `silent`, after reopening it `sounds` or stays `silent`. g_keyc: keyed (0x28) while
      closed: sounds while closed or not, sounds after opening or not. g_xw: channel 4's
      operator-1 TL <- 7F written closed through 0x18C/0x18E: `drop` (plays as g_on) or
      `stored` (silent).
  L   l_off / l_on: the LFO voice (0xB4 = F7, operator 1 AM on) with 0x22 = 00 / 0D, the steady
      and the modulated references. l_store: 0x22 <- 0D written closed, played open: `stored`
      (modulated) or `drop` (steady). l_closed: 0x22 = 0D written open, played closed:
      `present` or `absent`. Modulated: the AM depth (the 10 ms RMS envelope's 95th over 5th
      percentile) at least 3 dB, or the 440.104 Hz carrier at least 3 dB under the band RMS
      (vibrato spreads it); steady: under 1.5 dB and within 1 dB.

LEVELS. The recording is band-limited to 20 Hz-20 kHz first (the whole take, in the frequency
domain), so the line out's sub-20 Hz shift at an 0xA460 or 0xA466 write does not read as signal.
A tone's level is the flat-top single-frequency projection: the FM at 440.104 Hz over its key
+0.15..+0.85 s (or the named window), the ADPCM-B at 866.67 Hz over its first write +0.15..
+1.55 s (or to its last write, if the feed ended sooner).
"""

import functools
import math
import re
import subprocess
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
SRC = HERE / "adpcmb.s"
ARTIC_HZ = 307200.0
PCM_RATE = 44100.0
MARK_HZ = PCM_RATE * 16 / 256
FM_HZ = 440.104
OPNA_CLK = 7987200.0
DELTA_N = 0x4000
AD_FS = OPNA_CLK / 144 * DELTA_N / 65536
AD_PERIOD = 16
AD_HZ = AD_FS / AD_PERIOD
AD_AMP = 16384
AD_SAMPLES = 22192
AD_BPS = AD_FS / 2
AD_WIN = (0.15, 1.55)
FM_WIN = (0.15, 0.85)
L_WIN = (0.15, 0.95)
FLATTOP = (0.21557895, 0.41663158, 0.277263158, 0.083578947, 0.006947368)
BAND = (20.0, 20000.0)
FM_CARRIER = 8168
STEP_MIN, STEP_MAX = 127, 24576
STEP_SCALE = (57, 57, 57, 57, 77, 102, 128, 153)
LFO_HZ = 9.63
# select 000 on this board's FM (docs/probes/PCMVOL2-steps-XE10-B1.txt, the FM L/R mean) and the
# core's law (src/pc9821/audio/pc9821_snd86_analog.sv opna_gain), attenuation 1-F
LAW_B1 = [None, -0.912, -2.106, -3.599, -5.392, -7.516, -9.959, -12.667, -15.605, -18.702, -21.962,
          -25.316, -28.730, -37.389, -65.584, -85.961]
LAW_CORE = [None, -0.913, -2.064, -3.500, -5.280, -7.376, -9.721, -12.317, -15.235, -18.309, -21.450,
            -24.691, -28.075, -36.407, -63.942, -88.653]

DROP_SET = set(range(0x10, 0x20)) | {0x29, 0xB4, 0xB5, 0xB6, 0xB7}
ALL_OFF = [("W", 0x28, 0x00), ("W", 0x28, 0x04), ("W", 0x07, 0xBF), ("W", 0x08, 0x00),
           ("W", 0x09, 0x00), ("W", 0x0A, 0x00), ("W", 0x10, 0xFF), ("W", 0x27, 0x00),
           ("W", 0x22, 0x00), ("W", 0x29, 0x00)]
LINES_ZERO = [("P", 0xA466, s << 5) for s in range(8)]
AD_SETUP = [("X", r, v) for r, v in ((0x00, 0x01), (0x00, 0x00), (0x10, 0x80), (0x10, 0x00), (0x01, 0xC0),
                                      (0x02, 0x00), (0x03, 0x00), (0x04, 0xFF), (0x05, 0xFF), (0x0C, 0xFF),
                                      (0x0D, 0xFF), (0x09, 0x00), (0x0A, 0x40), (0x0B, 0xFF), (0x00, 0x80))]
AD_STOP = [("X", 0x00, 0x01), ("X", 0x00, 0x00)]


def ticks(ms):
    return ms * 3072 // 10


# ---------------------------------------------------------------- the ADPCM-B stream

def adpcm_step(acc, step, n):
    """One nibble through the ADPCM-B decoder (ymfm adpcm_b_channel::clock)."""
    d = (2 * (n & 7) + 1) * step // 8
    acc = max(-32768, min(32767, acc - d if n & 8 else acc + d))
    return acc, max(STEP_MIN, min(STEP_MAX, step * STEP_SCALE[n & 7] // 64))


@functools.lru_cache(maxsize=None)
def stream():
    """(the bytes the probe embeds, the samples they decode to)."""
    acc, step, nib, dec = 0, STEP_MIN, [], []
    for k in range(AD_SAMPLES):
        want = AD_AMP * math.sin(2 * math.pi * k / AD_PERIOD)
        n = min(range(16), key=lambda c: (abs(adpcm_step(acc, step, c)[0] - want), c))
        acc, step = adpcm_step(acc, step, n)
        nib.append(n)
        dec.append(acc)
    return bytes((nib[i] << 4) | nib[i + 1] for i in range(0, len(nib), 2)), np.array(dec, float)


@functools.lru_cache(maxsize=None)
def adpcm_fm_db():
    """The ADPCM-B's level against the FM reference the chip's arithmetic gives, dB."""
    _b, dec = stream()
    a0, a1 = int(AD_WIN[0] * AD_FS), int(AD_WIN[1] * AD_FS)
    k = np.arange(a0, a1)
    amp = 2 * abs(np.dot(dec[a0:a1], np.exp(-2j * np.pi * k / AD_PERIOD))) / (a1 - a0)
    droop = (math.sin(math.pi / AD_PERIOD) / (math.pi / AD_PERIOD)) ** 2
    return 20 * math.log10(amp * 255 / 256 / 2 * droop / (FM_CARRIER / 2))


# ---------------------------------------------------------------- the probe's scripts

MACROS = {
    "OPEN_EXT": [("OPP", ["0x01"])],
    "CLOSE_EXT": [("OPW", ["0x0B", "0x00"]), ("OPP", ["0x00"])],
    "HEAD": [("OPEN_EXT", []), ("OPSUB", ["0", "0"])],
}


def num(s):
    return int(s.strip(), 0)


def expand(name, args):
    if name in MACROS:
        out = []
        for n, a in MACROS[name]:
            out += expand(n, a)
        return out
    if name == "TAIL":
        return [("at", ticks(int(args[0])))] + expand("OPEN_EXT", []) + expand("OPSUB", ["0", "0"]) + [("end",)]
    if name == "OPW":
        return [("w", "W", num(args[0]), num(args[1]))]
    if name == "OPX":
        return [("w", "X", num(args[0]), num(args[1]))]
    if name == "OPP":
        return [("w", "P", 0xA460, num(args[0]))]
    if name == "OPV":
        return [("w", "P", 0xA466, num(args[0]))]
    if name == "OPSLOT":
        return [("slot", int(args[0]) * 30720)]
    if name == "OPAT":
        return [("at", ticks(int(args[0])))]
    if name == "OPDLY":
        return [("dly", ticks(int(args[0])))]
    if name == "OPSUB":
        return [("sub", int(args[0], 0), int(args[1], 0))]
    if name == "OPEND":
        return [("end",)]
    raise ValueError(f"unknown script op {name}")


def code_lines(src):
    for line in Path(src).read_text().splitlines():
        yield re.sub(r"/\*.*?\*/", "", line).strip()


def load_table(src=SRC):
    """{script name: [ops]} and the run: [(script name, number, parameter)] in order."""
    scripts, cur, on, inc = {}, None, False, False
    for code in code_lines(src):
        if inc:                       # a comment continued from the line before
            inc = "*/" not in code
            continue
        if "/*" in code:
            code, inc = code.split("/*")[0].strip(), True
        if code == "scripts:":
            on = True
            continue
        if code == "scripts_end:":
            break
        if not on or not code:
            continue
        m = re.fullmatch(r"(scr_\w+):", code)
        if m:
            cur = m.group(1)[4:]
            scripts[cur] = []
            continue
        parts = code.split(None, 1)
        args = [a.strip() for a in parts[1].split(",")] if len(parts) > 1 else []
        scripts[cur] += expand(parts[0], args)
    macros, body, after = {}, None, False
    lines, where = [], None
    for code in code_lines(src):
        if code == "scripts_end:":
            after = True
            continue
        if not after:
            continue
        m = re.fullmatch(r"\.macro\s+(\w+)\s*(\w*)", code)
        if m:
            body = macros[m.group(1)] = (m.group(2), [])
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
        if where is not None and code:
            lines.append(code)
    return scripts, run_lines(lines, macros, {})


def run_lines(lines, macros, env):
    out = []
    for code in lines:
        for k, v in env.items():
            code = code.replace("\\" + k, v)
        parts = code.split(None, 1)
        if parts[0] in macros:
            arg, body = macros[parts[0]]
            out += run_lines(body, macros, {arg: parts[1].strip()} if arg else {})
            continue
        m = re.fullmatch(r"\.word\s+scr_(\w+)", code)
        if m:
            out.append([m.group(1), None, None])
        m = re.fullmatch(r"\.byte\s+(\w+),\s*(\w+)", code)
        if m and out:
            out[-1][1:] = [int(m.group(1), 0), int(m.group(2), 0)]
    return [tuple(r) for r in out]


def slot_of(ops):
    return next(op[1] for op in ops if op[0] == "slot")


def script_writes(ops, fmt, par):
    """The writes a script logs, each with its timing rule: (type, reg, val, at, dly)."""
    out, at, dly = [], None, None
    for op in ops:
        if op[0] == "at":
            at = op[1]
        elif op[0] == "dly":
            dly = op[1]
        elif op[0] in ("w", "sub"):
            if op[0] == "w":
                ws = [(op[1], op[2], par if (op[2] == 0xA466 and op[3] == 0xFF) else op[3])]
            else:
                ws = {0: ALL_OFF, 1: fm_prog(0, op[2]), 2: fm_prog(1, op[2]), 3: pcm_mark(fmt),
                      4: AD_SETUP, 5: AD_STOP}[op[1]]
            for k, w in enumerate(ws):
                out.append((w[0], w[1], w[2], at if k == 0 else None, dly if k == 0 else None))
                at = dly = None
    return out


def fm_prog(bank, pan):
    b = "X" if bank else "W"

    def q(r, v):
        return [(b, r + 4 * k, v) for k in range(4)]
    return ([("W", 0x27, 0), ("W", 0x28, 4 * bank)] + q(0x30, 1) +
            [(b, 0x40, 0x00), (b, 0x44, 0x7F), (b, 0x48, 0x7F), (b, 0x4C, 0x7F)] + q(0x50, 0x1F) +
            q(0x60, 0) + q(0x70, 0) + q(0x80, 0x0F) + q(0x90, 0) +
            [(b, 0xB0, 0x07), (b, 0xB4, pan), (b, 0xA0, 0x08), (b, 0xA4, 0x2A), (b, 0xA0, 0x08)])


def pcm_mark(fmt):
    return [("P", 0xA468, 0), ("P", 0xA468, 8), ("P", 0xA468, 0), ("P", 0xA46A, fmt),
            ("P", 0xA466, 0xA0), ("P", 0xA468, 0x80), ("P", 0xA468, 0), ("P", 0xA468, 8),
            ("P", 0xA468, 0)]


def restore_writes(setup):
    return ([("P", 0xA460, 1)] + ALL_OFF + AD_STOP + [("X", 0x10, 0x80), ("P", 0xA468, 0), ("P", 0xA468, 8),
                                                      ("P", 0xA468, 0), ("P", 0xA46A, int(setup.get("a46a", "00"), 16)),
                                                      ("P", 0xA468, int(setup.get("a468", "00"), 16))]
            + LINES_ZERO + [("P", 0xA460, int(setup.get("a460", "00"), 16) & 3)])


# ---------------------------------------------------------------- the transcript

SEG_RE = re.compile(r"^SEG ([0-9A-F]{2}) t=([0-9A-F]{8}) s=([0-9A-F]{2}) p=([0-9A-F]{2})$")
WX_RE = re.compile(r"^  ([WX]) ([0-9A-F]{2}) ([0-9A-F]{2}) @([0-9A-F]{6})$")
P_RE = re.compile(r"^  P ([0-9A-F]{4}) ([0-9A-F]{2}) @([0-9A-F]{6})$")
PCM_RE = re.compile(r"^  PCM frames=([0-9A-F]{6}) empty=([0-9A-F]{6}) drain=([0-9A-F]{6})$")
AD_RE = re.compile(r"^  ADPCM bytes=([0-9A-F]{4}) late=([0-9A-F]{4}) polls=([0-9A-F]{8}) t0=([0-9A-F]{6}) "
                   r"t1=([0-9A-F]{6}) st0=([0-9A-F]{2}) st1=([0-9A-F]{2}) end=([0-9A-F]{2}) stall=([0-9A-F]{2})$")
END_RE = re.compile(r"^  ENDSEG art=([0-9A-F]{6}) bio=([0-9A-F]{4})$")


def bio_note(text):
    """A note when every ENDSEG's bio field is 0000: the 0040:006C word is the IBM-PC BIOS tick
    count, which the PC-98 BIOS does not keep, so the field checks nothing (None otherwise)."""
    bios = [int(m.group(2), 16) for m in (END_RE.match(ln.rstrip("\r")) for ln in text.splitlines()) if m]
    if bios and not any(bios):
        return (f"NOTE: all {len(bios)} ENDSEG bio fields read 0000 (the IBM-PC tick word at 0040:006C, "
                "not a PC-98 counter): the slot length is checked against the ARTIC alone")
    return None
AD_KEYS = ("bytes", "late", "polls", "t0", "t1", "st0", "st1", "end", "stall")


def parse(text):
    d = dict(setup=None, setup_w=[], segs=[], restore_w=[], restore=None, done=False, lost=0)
    sect, cur = None, None
    for raw in text.splitlines():
        line = raw.rstrip("\r")
        if line.startswith("BEGIN:"):
            sect = line[6:]
            continue
        if line == "ADPCMB DONE":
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
                       p=int(m.group(4), 16), w=[], pcm=None, ad=None, end=None)
            d["segs"].append(cur)
            continue
        w = None
        m = WX_RE.match(line)
        if m:
            w = (m.group(1), int(m.group(2), 16), int(m.group(3), 16), int(m.group(4), 16))
        m = P_RE.match(line)
        if m:
            w = ("P", int(m.group(1), 16), int(m.group(2), 16), int(m.group(3), 16))
        if w:
            {"SETUP": d["setup_w"], "RESTORE": d["restore_w"]}.get(
                sect, cur["w"] if cur is not None else d["setup_w"]).append(w)
        m = PCM_RE.match(line)
        if m and cur is not None:
            cur["pcm"] = [int(g, 16) for g in m.groups()]
        m = AD_RE.match(line)
        if m and cur is not None:
            cur["ad"] = dict(zip(AD_KEYS, (int(g, 16) for g in m.groups())))
        m = END_RE.match(line)
        if m and cur is not None:
            cur["end"] = int(m.group(1), 16)
    return d


def feed_notes(d, run):
    """What each ADPCM-B feed says about the chip's pace (a measurement, not a defect)."""
    notes = []
    for i, (s, (name, _sid, _par)) in enumerate(zip(d["segs"], run)):
        ad = s.get("ad")
        if not ad:
            continue
        rate = (ad["bytes"] - 1) / max((ad["t1"] - ad["t0"]) / ARTIC_HZ, 1e-9)
        notes.append(dict(i=i, name=name, rate=rate, **ad))
    return notes


def check(text, src=SRC):
    scripts, run = load_table(src)
    d = parse(text)
    nbytes = len(stream()[0])
    bad = []
    if not d["done"]:
        bad.append("no ADPCMB DONE line")
    if d["setup"] is None:
        return bad + ["no SETUP line"]
    if d["lost"]:
        bad.append(f"{d['lost']} LOGLOST lines: the write log overflowed")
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
        want = script_writes(ops, fmt, par)
        got = s["w"]
        if [w[:3] for w in got] != [w[:3] for w in want]:
            k = next((k for k, (a, b) in enumerate(zip(got, want)) if a[:3] != b[:3]),
                     min(len(got), len(want)))
            bad.append(f"{tag}: write {k} is {got[k][:3] if k < len(got) else None}, the script says "
                       f"{want[k][:3] if k < len(want) else None}")
            continue
        for k, (g, w) in enumerate(zip(got, want)):
            if k and g[3] < got[k - 1][3]:
                bad.append(f"{tag}: write {k} is logged before the one ahead of it")
            if w[3] is not None and not w[3] <= g[3] <= w[3] + 1536:
                bad.append(f"{tag}: write {k} at {g[3] / ARTIC_HZ * 1000:.1f} ms, due at "
                           f"{w[3] / ARTIC_HZ * 1000:.1f} ms")
            if w[4] is not None and not w[4] <= g[3] - got[k - 1][3] <= w[4] + 1536:
                bad.append(f"{tag}: write {k} {(g[3] - got[k - 1][3]) / ARTIC_HZ * 1000:.2f} ms after "
                           f"the one before, the script waits {w[4] / ARTIC_HZ * 1000:.2f} ms")
        feeds = any(op[:2] == ("sub", 4) for op in ops)
        ad = s["ad"]
        if feeds and ad is None:
            bad.append(f"{tag}: no ADPCM line")
        elif feeds:
            start = next(g[3] for g in got if g[:3] == ("X", 0x00, 0x80))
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
            elif ad["late"] >= ad["bytes"] or ad["polls"] < ad["bytes"]:
                bad.append(f"{tag}: late={ad['late']} polls={ad['polls']} for {ad['bytes']} bytes")
        elif ad is not None:
            bad.append(f"{tag}: an ADPCM line in a script that does not feed")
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
    if [w[:3] for w in d["restore_w"]] != restore_writes(d["setup"]):
        bad.append("RESTORE writes are not the probe's put-back sequence")
    imr = d["restore"]
    if imr is None or imr.split("=")[1].split()[:1] != imr.split("=")[1].split()[1:2]:
        bad.append(f"the IMR replay is missing or did not read back: {imr}")
    return bad


# ---------------------------------------------------------------- the recording

def load(path):
    p = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries",
                        "stream=sample_rate,channels", "-of", "csv=p=0", path],
                       capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit(f"ffprobe failed on {path}")
    sr, ch = (int(v) for v in p.stdout.strip().split(",")[:2])
    if ch != 2:
        sys.exit(f"{path}: {ch} channels; the measurement needs the stereo line out")
    p = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-acodec", "pcm_f32le", "-"],
                       capture_output=True)
    if p.returncode != 0:
        sys.exit(f"ffmpeg failed on {path}")
    return np.frombuffer(p.stdout, dtype="<f4").reshape(-1, 2).T.astype(np.float64), sr


def bandlimit(x, sr, band=BAND):
    """The take through 20 Hz-20 kHz, flat between them, with raised-cosine skirts down to 10 Hz
    and up to 22 kHz."""
    n = x.shape[1]
    f = np.fft.rfftfreq(n, 1.0 / sr)
    lo, hi = band
    h = np.clip((f - lo / 2) / (lo / 2), 0, 1)
    h = np.where(f > hi, np.clip(1 - (f - hi) / 2000.0, 0, 1), h)
    h = 0.5 - 0.5 * np.cos(np.pi * h)
    return np.fft.irfft(np.fft.rfft(x, axis=1) * h, n=n, axis=1)


def db(v):
    return 20.0 * math.log10(max(float(v), 1e-12))


def rms(x, sr, a, b):
    seg = x[max(0, int(round(a * sr))):max(0, int(round(b * sr)))]
    return float(np.sqrt(np.mean(seg ** 2))) if len(seg) else 0.0


def tone(x, sr, a, b, f):
    seg = x[int(round(a * sr)):int(round(b * sr))]
    n = len(seg)
    k = np.arange(n)
    w = sum(c * (-1) ** j * np.cos(2 * np.pi * j * k / (n - 1)) for j, c in enumerate(FLATTOP))
    ph = 2 * np.pi * f * k / sr
    return 2.0 * math.hypot(np.dot(seg * w, np.cos(ph)), np.dot(seg * w, np.sin(ph))) / np.sum(w)


def envelope(x, sr, ms=5.0):
    """5 ms RMS of the take less its causal 10 ms running mean."""
    L = int(sr * 0.010)
    c = np.cumsum(np.pad(x, ((0, 0), (L, 0))), axis=1)
    x = x - (c[:, L:] - c[:, :-L]) / L
    n = int(sr * ms / 1000)
    m = len(x[0]) // n
    return np.sqrt((x[:, :m * n].reshape(2, m, n) ** 2).mean(axis=2)).max(axis=0), n


def onset(env, n, sr, a, b, thr):
    i0, i1 = max(0, int(a * sr / n)), min(len(env), int(b * sr / n))
    hit = np.nonzero(env[i0:i1] > thr)[0]
    return None if len(hit) == 0 else (i0 + hit[0]) * n / sr


def events(seg):
    """The segment's writes as (type, reg, val, seconds from the run start)."""
    return [(w[0], w[1], w[2], (seg["t"] + w[3]) / ARTIC_HZ) for w in seg["w"]]


def key_on(seg):
    return next(t for ty, r, v, t in events(seg) if ty == "W" and r == 0x28 and v in (0xF0, 0xF4))


def key_off(seg):
    k = key_on(seg)
    return next(t for ty, r, v, t in events(seg) if ty == "W" and r == 0x28 and v in (0x00, 0x04) and t > k)


def a460(seg, v):
    return [t for ty, r, val, t in events(seg) if ty == "P" and r == 0xA460 and val == v]


def ad_t0(seg):
    return None if not seg["ad"] or not seg["ad"]["bytes"] else (seg["t"] + seg["ad"]["t0"]) / ARTIC_HZ


ALIGN = ("fmref", "g_on", "l_off")


def align(d, run, x, sr):
    """The recording time of ARTIC second s is a + b * s."""
    env, n = envelope(x, sr)
    loud = env.max()
    mark = next(t for ty, r, v, t in events(d["segs"][0]) if ty == "P" and r == 0xA468 and v == 0x80)
    t, first = 0.0, None
    while first is None:
        o = onset(env, n, sr, t, len(env) * n / sr, loud * 0.1)
        if o is None:
            sys.exit("SEG 00's 2756 Hz marker not found in the recording")
        if max(tone(x[c], sr, o + 0.1, o + 0.6, MARK_HZ) for c in (0, 1)) > 0.5 * loud:
            first = o
        t = o + 0.2
    pts = [(mark, first)]
    a, b = first - mark, 1.0
    for s, (name, _sid, _par) in zip(d["segs"], run):
        if name not in ALIGN:
            continue
        k = key_on(s)
        guess = a + b * k
        o = onset(env, n, sr, guess - 0.15, guess + 0.15, loud * 0.01)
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


def lfo_shape(x, sr, lo, hi):
    """(AM depth dB, the carrier against the band RMS dB) over [lo, hi] s of the recording, L+R."""
    am, cr = [], []
    for c in (0, 1):
        seg = x[c, int(round(lo * sr)):int(round(hi * sr))]
        n = int(sr * 0.010)
        fr = np.sqrt((seg[:len(seg) // n * n].reshape(-1, n) ** 2).mean(axis=1))
        p5, p95 = np.percentile(fr, 5), np.percentile(fr, 95)
        am.append(db(p95) - db(p5))
        cr.append(db(tone(x[c], sr, lo, hi, FM_HZ)) - db(math.sqrt(2) * rms(x[c], sr, lo, hi)))
    return float(np.mean(am)), float(np.mean(cr))


def measure(d, run, x, sr):
    a, b, npts, resid = align(d, run, x, sr)
    x = bandlimit(x, sr)

    def lv(t0, t1, f):
        lo, hi = a + b * t0, a + b * t1
        return [db(tone(x[c], sr, lo, hi, f)) for c in (0, 1)]

    rows = []
    for i, (s, (name, _sid, par)) in enumerate(zip(d["segs"], run)):
        row = dict(i=i, name=name, par=par, seg=s)
        t0 = s["t"] / ARTIC_HZ
        if name == "floor":
            lo, hi = a + b * (t0 + 0.15), a + b * (t0 + 1.15)
            row["band"] = [db(rms(x[c], sr, lo, hi)) for c in (0, 1)]
            row["fm"] = lv(t0 + 0.15, t0 + 0.85, FM_HZ)
            row["ad"] = lv(t0 + 0.15, t0 + 1.15, AD_HZ)
        elif name in ("fmref", "fm08", "g_on", "g_xw"):
            k = key_on(s)
            row["L"], row["R"] = lv(k + FM_WIN[0], k + FM_WIN[1], FM_HZ)
        elif name in ("aref", "astep"):
            t = ad_t0(s)
            if t is not None:
                t1 = (s["t"] + s["ad"]["t1"]) / ARTIC_HZ
                row["L"], row["R"] = lv(t + AD_WIN[0], max(t + 0.35, min(t + AD_WIN[1], t1)), AD_HZ)
        elif name in ("g_close", "g_keyc"):
            k, off = key_on(s), key_off(s)
            c = [t for t in a460(s, 0x00) if t < off]
            o = [t for t in a460(s, 0x01) if c and c[0] < t < off]
            win = ({"open": (k + 0.15, c[0] - 0.01), "closed": (c[0] + 0.02, o[0] - 0.01),
                    "reopen": (o[0] + 0.02, off - 0.01)} if name == "g_close" else
                   {"closed": (k + 0.15, o[0] - 0.01), "reopen": (o[0] + 0.02, off - 0.01)})
            row["win"] = {w: (lv(p, q, FM_HZ), p - k, q - k) for w, (p, q) in win.items()}
        elif name.startswith("l_"):
            k = key_on(s)
            row["L"], row["R"] = lv(k + L_WIN[0], k + L_WIN[1], FM_HZ)
            row["am"], row["cr"] = lfo_shape(x, sr, a + b * (k + L_WIN[0]), a + b * (k + L_WIN[1]))
        rows.append(row)
    return dict(rows=rows, a=a, b=b, ppm=(b - 1) * 1e6, npts=npts, resid=resid)


def pmean(*v):
    return 10 * math.log10(np.mean([10 ** (u / 10) for u in v]))


def rel_class(level, ref, floor):
    if level <= floor + 6 or level - ref <= -35:
        return "silent"
    return "same" if level - ref >= -6 else "partial"


def lfo_class(r):
    if r["am"] >= 3 or r["cr"] <= -3:
        return "lfo"
    return "steady" if r["am"] < 1.5 and r["cr"] > -1 else "unclear"


def passes_of(rows):
    out, cur = [], None
    for r in rows:
        if r["name"] == "fmref" and r["i"] < len(rows) - 2:
            cur = {}
            out.append(cur)
        if cur is not None:
            cur.setdefault(r["name"], []).append(r)
    return out


def floors(rows):
    fl = [r for r in rows if r["name"] == "floor"]
    return dict(band=pmean(*(max(r["band"][c] for r in fl) for c in (0, 1))),
                fm=max(max(r["fm"]) for r in fl), ad=max(max(r["ad"]) for r in fl))


def verdicts(m, d, run):
    """One verdict dict per pass, with the numbers behind each."""
    rows = m["rows"]
    fl = floors(rows)
    want = adpcm_fm_db()
    out = []
    for p in passes_of(rows):
        v, why = {}, {}
        g = lambda n, k=0: p[n][k]  # noqa: E731
        fm = g("fmref")
        arefs = [r for r in p["aref"] if "L" in r]
        if arefs:
            aL, aR = pmean(*(r["L"] for r in arefs)), pmean(*(r["R"] for r in arefs))
            diff = ((aL - fm["L"]) + (aR - fm["R"])) / 2
            if max(aL, aR) <= fl["ad"] + 15:
                v["adlev"] = "none"
            else:
                v["adlev"] = "dac" if abs(diff - want) <= 1.5 else "other"
            why["adlev"] = (f"ADPCM-B L {aL:.2f} R {aR:.2f}, FM L {fm['L']:.2f} R {fm['R']:.2f} dBFS: "
                            f"{diff:+.2f} dB, the arithmetic {want:+.2f} (floor at 866.67 Hz {fl['ad']:.1f})")
        else:
            v["adlev"], why["adlev"] = "none", "no ADPCM line"
        rates = [s["ad"] for r in p["aref"] + p["astep"] for s in [r["seg"]] if s["ad"] and s["ad"]["bytes"] > 1]
        stalls = sum(1 for r in p["aref"] + p["astep"] if r["seg"]["ad"] and r["seg"]["ad"]["stall"])
        rate = np.median([(q["bytes"] - 1) / max((q["t1"] - q["t0"]) / ARTIC_HZ, 1e-9) for q in rates]) if rates else 0
        late = sum(q["late"] for q in rates)
        tot = sum(q["bytes"] for q in rates)
        if stalls:
            v["pace"] = "stall"
        elif not rates:
            v["pace"] = "none"
        elif abs(rate / AD_BPS - 1) <= 0.02:
            v["pace"] = "paced"
        elif rate > 1.5 * AD_BPS:
            v["pace"] = "fast"
        else:
            v["pace"] = "other"
        why["pace"] = (f"median {rate:.1f} bytes/s against {AD_BPS:.1f}, {late} of {tot} writes late, "
                       f"{stalls} feeds stalled")
        if v["pace"] != "paced":
            why["adlev"] = f"void: the feed was {v['pace']}, not paced ({why['adlev']})"
            v["adlev"] = "void"
        on = g("g_on")
        ref = pmean(on["L"], on["R"])

        def cls(w, row):
            lev = pmean(*row["win"][w][0])
            return rel_class(lev, ref, fl["fm"]), f"{lev - ref:+.1f} dB against g_on ({lev:.1f} dBFS)"
        r = g("g_close")
        c, wc = cls("closed", r)
        v["g_closed"] = {"same": "continues", "silent": "silent"}.get(c, "partial")
        c, wr = cls("reopen", r)
        v["g_reopen"] = {"same": "sounds", "silent": "silent"}.get(c, "partial")
        why["g_closed"], why["g_reopen"] = wc, wr
        r = g("g_keyc")
        c, wc = cls("closed", r)
        v["k_closed"] = {"same": "sounds", "silent": "silent"}.get(c, "partial")
        c, wr = cls("reopen", r)
        v["k_open"] = {"same": "sounds", "silent": "silent"}.get(c, "partial")
        why["k_closed"], why["k_open"] = wc, wr
        r = g("g_xw")
        lev = pmean(r["L"], r["R"])
        v["xw"] = {"same": "drop", "silent": "stored"}.get(rel_class(lev, ref, fl["fm"]), "partial")
        why["xw"] = f"{lev - ref:+.1f} dB against g_on ({lev:.1f} dBFS)"
        lc = {n: lfo_class(g(n)) for n in ("l_off", "l_on", "l_store", "l_closed")}
        shape = "; ".join(f"{n} AM {g(n)['am']:.1f} dB, carrier {g(n)['cr']:+.1f} dB ({lc[n]})"
                          for n in ("l_off", "l_on", "l_store", "l_closed"))
        good = lc["l_off"] == "steady" and lc["l_on"] == "lfo"
        v["l_store"] = ({"lfo": "stored", "steady": "drop"}.get(lc["l_store"], "unclear") if good
                        else "no-reference")
        v["l_closed"] = ({"lfo": "present", "steady": "absent"}.get(lc["l_closed"], "unclear") if good
                         else "no-reference")
        why["l_store"] = why["l_closed"] = shape
        out.append((v, why))
    return out, fl


def sel000(m):
    """The select-000 table: {v: cell} over both passes, each step against its nearest arefs."""
    rows = m["rows"]
    fl = floors(rows)
    acc = {}
    for p in passes_of(rows):
        seq = [r for r in rows if r in sum(p.values(), [])]
        refs = [r for r in seq if r["name"] == "aref" and "L" in r and max(r["L"], r["R"]) > fl["ad"] + 15]
        for r in seq:
            if r["name"] != "astep" or "L" not in r:
                continue
            before = [q for q in refs if q["i"] < r["i"]]
            after = [q for q in refs if q["i"] > r["i"]]
            near = before[-1:] + after[:1]
            if not near:
                continue
            c = acc.setdefault(r["par"] & 15, dict(L=[], R=[], absL=[], absR=[]))
            for ch in "LR":
                c[ch].append(r[ch] - float(np.mean([q[ch] for q in near])))
                c["abs" + ch].append(r[ch])
    out = {}
    for v, s in acc.items():
        L, R = float(np.mean(s["L"])), float(np.mean(s["R"]))
        sd = max([float(np.std(s[ch], ddof=1)) for ch in "LR" if len(s[ch]) > 1] or [0.0])
        out[v] = dict(L=L, R=R, model=(L + R) / 2, tol=max(abs(L - R) / 2, sd), n=len(s["L"]),
                      margin=min(min(s["absL"]), min(s["absR"])) - fl["ad"])
    return out


def sel000_verdict(tab, adlev):
    if "void" in adlev:
        return "void", "a pass's feed was not paced: the table measures no decoded tone"
    if not tab or all(a == "none" for a in adlev):
        return "none", "no ADPCM-B tone"
    law = all(abs(c["model"] - LAW_B1[v]) <= max(0.5, 3 * c["tol"]) for v, c in tab.items() if v <= 0x0D)
    law = law and all(c["model"] <= LAW_B1[0x0D] or c["margin"] < 10 for v, c in tab.items() if v >= 0x0E)
    flat = all(abs(c["model"]) <= 0.5 for c in tab.values())
    worst = max(abs(c["model"] - LAW_B1[v]) for v, c in tab.items() if v <= 0x0D)
    return ("fm-law" if law else "untouched" if flat else "other",
            f"01-0D within {worst:.2f} dB of the board's FM law; widest step {max(abs(c['model']) for c in tab.values()):.1f} dB")


QUESTIONS = [
    ("adlev", "A  ADPCM-B level against the FM (both full volume)"),
    ("pace", "A  the feed's pace (BRDY)"),
    ("g_closed", "G  channel 4 sounding at the close, while closed"),
    ("g_reopen", "G  ... after reopening"),
    ("k_closed", "G  channel 4 keyed (0x28 <- F4) while closed, while closed"),
    ("k_open", "G  ... after opening"),
    ("xw", "G  channel 4 TL (0x140) written closed through 0x18C/0x18E"),
    ("l_store", "L  0x22 <- 0D written closed, played open"),
    ("l_closed", "L  the LFO played closed (0x22 written open)"),
]

# What each model predicts. UNFED: a chip that takes no CPU-fed ADPCM-B byte and holds BRDY set,
# so the feed runs unpaced and its level is void, channels 4-6 muted while closed, 0x28 and 0x22
# taken closed, 0x18C/0x18E closed dropped. MUTE: UNFED's closed rules, with a CPU-fed ADPCM-B
# that plays paced on the FM's select-000 law. GATE: the board only drops writes (kit
# 10's rule extended): channel 4 plays on while closed, 0x22 is dropped like 0xB4. SPLIT: the
# ADPCM-B outside select 000, channels 4-6 keyed off at the close and keyless while closed, the
# extended bank written closed, 0x22 dropped and no LFO while closed.
MODELS = {
    "unfed": dict(adlev="void", pace="fast", sel000="void", g_closed="silent", g_reopen="sounds",
                 k_closed="silent", k_open="sounds", xw="drop", l_store="stored", l_closed="present"),
    "mute": dict(adlev="dac", pace="paced", sel000="fm-law", g_closed="silent", g_reopen="sounds",
                 k_closed="silent", k_open="sounds", xw="drop", l_store="stored", l_closed="present"),
    "gate": dict(adlev="dac", pace="paced", sel000="fm-law", g_closed="continues", g_reopen="sounds",
                 k_closed="sounds", k_open="sounds", xw="drop", l_store="drop", l_closed="present"),
    "split": dict(adlev="dac", pace="paced", sel000="untouched", g_closed="silent", g_reopen="silent",
                  k_closed="silent", k_open="silent", xw="stored", l_store="drop", l_closed="absent"),
}


def mismatches(v, model):
    return [k for k, want in MODELS[model].items() if v.get(k) != want]


def report(d, run, x, sr, name):
    m = measure(d, run, x, sr)
    print(f"## {name}")
    print(f"   alignment: {m['npts']} onsets, recorder clock {m['ppm']:+.0f} ppm against the ARTIC, "
          f"worst onset residual {m['resid'] * 1000:.1f} ms; band {BAND[0]:.0f} Hz-{BAND[1] / 1000:.0f} kHz")
    print(f"\n## per segment (dBFS; FM at {FM_HZ} Hz, ADPCM-B at {AD_HZ:.2f} Hz)")
    for r in m["rows"]:
        s = r["seg"]
        tag = f"   SEG {r['i']:02X} {r['name']:<9}" + (f"{r['par']:02X} " if r["name"] == "astep" else "   ")
        if r["name"] == "floor":
            print(tag + f"band L {r['band'][0]:7.2f} R {r['band'][1]:7.2f}  at 440 L {r['fm'][0]:7.2f} "
                  f"R {r['fm'][1]:7.2f}  at 867 L {r['ad'][0]:7.2f} R {r['ad'][1]:7.2f}")
        elif "win" in r:
            print(tag + "  ".join(f"{w} [{p * 1000:.0f},{q * 1000:.0f}] ms L {lv[0]:7.2f} R {lv[1]:7.2f}"
                                  for w, (lv, p, q) in r["win"].items()))
        elif "am" in r:
            print(tag + f"L {r['L']:8.2f}  R {r['R']:8.2f}  AM {r['am']:5.1f} dB  carrier {r['cr']:+6.1f} dB")
        elif "L" in r:
            extra = ""
            if s["ad"]:
                q = s["ad"]
                extra = (f"  {q['bytes']} bytes {(q['bytes'] - 1) / max((q['t1'] - q['t0']) / ARTIC_HZ, 1e-9):7.1f}/s "
                         f"late {q['late']} st0 {q['st0']:02X} st1 {q['st1']:02X} end {q['end']:02X} stall {q['stall']}")
            print(tag + f"L {r['L']:8.2f}  R {r['R']:8.2f}" + extra)
        else:
            print(tag)
    vs, fl = verdicts(m, d, run)
    print(f"\n   floor: band RMS {fl['band']:.1f} dBFS; at 440 Hz {fl['fm']:.1f}, at 866.67 Hz {fl['ad']:.1f} dBFS")
    tab = sel000(m)
    sv, swhy = sel000_verdict(tab, [v["adlev"] for v, _w in vs])
    print("\n## select 000 (0xA466 <- 0v) on the ADPCM-B, against its own references, dB")
    print("   model = the L/R mean; tol = the larger of half |L-R| and the two passes' sd; margin = over the "
          "silence floor at 866.67 Hz; B1 FM = this board's FM (PCMVOL2-steps-XE10-B1.txt); core = opna_gain")
    print(f"{'byte':<6}{'L':>9}{'R':>9}{'model':>9}{'tol':>7}{'n':>3}{'margin':>8}{'B1 FM':>9}{'d':>8}{'core':>9}")
    if sv == "void":
        print("   -- VOID (" + swhy + ")")
        tab = {}
    elif not tab:
        print("   -- (no ADPCM-B reference stands 15 dB over the floor at 866.67 Hz)")
    for v in range(1, 16):
        c = tab.get(v)
        if c is None:
            if tab:
                print(f"0{v:X}    " + "--")
            continue
        print(f"0{v:X}    {c['L']:+9.3f}{c['R']:+9.3f}{c['model']:+9.3f}{c['tol']:7.3f}{c['n']:3d}{c['margin']:8.1f}"
              f"{LAW_B1[v]:+9.3f}{c['model'] - LAW_B1[v]:+8.3f}{LAW_CORE[v]:+9.3f}")
    fm08 = [r for r in m["rows"] if r["name"] == "fm08"]
    fmr = [r for r in m["rows"] if r["name"] == "fmref"]
    if fm08 and fmr:
        dd = [pmean(r["L"], r["R"]) - pmean(fmr[k]["L"], fmr[k]["R"]) for k, r in enumerate(fm08)]
        print(f"   the FM at 08 in this run: " + ", ".join(f"{x:+.3f}" for x in dd) + f" dB (B1 FM {LAW_B1[8]:+.3f})")
    print(f"   verdict: {sv} ({swhy})")
    print("\n## verdicts, per pass")
    for key, label in QUESTIONS:
        agree = len({v[key] for v, _w in vs}) == 1
        print(f"   {label}: " + (vs[0][0][key] if agree else "PASSES DISAGREE"))
        for i, (v, why) in enumerate(vs):
            print(f"      pass {i + 1}: {v[key]} ({why[key]})")
    print("\n## the models")
    for model in MODELS:
        mm = sorted({k for v, _w in vs for k in mismatches(dict(v, sel000=sv), model)})
        print(f"   {model}: " + ("every verdict matches" if not mm else "differs at " + ", ".join(mm)))
    return vs, sv


# ---------------------------------------------------------------- selftest

def synth_transcript(scripts, run, model="mute", a460=0x40, fmt=0xB0):
    def fmt_w(w, t):
        return (f"  P {w[1]:04X} {w[2]:02X} @{t:06X}" if w[0] == "P" else f"  {w[0]} {w[1]:02X} {w[2]:02X} @{t:06X}")
    nbytes = len(stream()[0])
    L = ["ADPCMB v1", "BEGIN:SETUP",
         f"SETUP chip-id(sel FF)=01 a460={a460:02X} a466=40 a468=00 a46a={fmt:02X} fmt={fmt:02X}"]
    L += [fmt_w(w, 100 + 12 * k) for k, w in enumerate(LINES_ZERO + ALL_OFF)]
    L += ["END:SETUP", "BEGIN:SEGMENTS"]
    T = 0
    for i, (name, sid, par) in enumerate(run):
        ops = scripts[name]
        slot = slot_of(ops)
        L.append(f"SEG {i:02X} t={T:08X} s={sid:02X} p={par:02X}")
        t, prev, ad = 900, None, None
        for w in script_writes(ops, fmt, par):
            if w[3] is not None:
                t = max(t, w[3] + 3)
            if w[4] is not None:
                t = prev + w[4] + 9
            if name == "mark" and w[:3] == ("P", 0xA468, 0x80):
                t += 9000
            if name == "mark" and w[:3] == ("P", 0xA468, 0) and prev is not None and prev > 9000:
                t = max(t, 399400)
            L.append(fmt_w(w, t))
            prev = t
            t += 12
            if w[:3] == ("X", 0x00, 0x80):
                t0 = t + 40
                t1 = t0 + (int((nbytes - 1) * ARTIC_HZ / 200000) if model == "unfed" else
                           int(round((nbytes - 1) / AD_BPS * ARTIC_HZ)))
                ad = (f"  ADPCM bytes={nbytes:04X} late={(nbytes - 1 if model == 'unfed' else 0):04X} "
                      f"polls={nbytes * (2 if model == 'unfed' else 40):08X} t0={t0:06X} t1={t1:06X} st0=08 "
                      f"st1={'08' if model == 'unfed' else '00'} end={'08' if model == 'unfed' else '0C'} stall=00")
                t = t1 + 20
        if name == "mark":
            L.append("  PCM frames=00B000 empty=000000 drain=0618A0")
        if ad:
            L.append(ad)
        end = slot + 5 + i % 7
        L.append(f"  ENDSEG art={end:06X} bio=0000")
        T += end + 2500
    L += ["END:SEGMENTS", "BEGIN:RESTORE"]
    setup = dict(a460=f"{a460:02X}", a468="00", a46a=f"{fmt:02X}")
    L += [fmt_w(w, 50 + 12 * k) for k, w in enumerate(restore_writes(setup))]
    L += [f"RESTORE imr(saved,now)=7F 7F a460={a460 & 3:02X} a468=00 a46a={fmt:02X}", "END:RESTORE", "ADPCMB DONE"]
    return "\r\n".join(L) + "\r\n"


FM_G = 10 ** (-18.2 / 20)


def synth_recording(d, model, sr=48000, ppm=-250.0, start=2.3, seed=7):
    """A line-out recording of the transcript on a chip that follows `model` (MODELS)."""
    want = MODELS[model]
    rng = np.random.default_rng(seed)
    ev = sorted((e for s in d["segs"] for e in events(s)), key=lambda e: e[3])
    ads = [(ad_t0(s), s["ad"]["bytes"]) for s in d["segs"] if s["ad"]]
    n = int((start + (ev[-1][3] + 2.5) * (1 + ppm * 1e-6)) * sr)
    x = np.zeros((2, n))

    def at(t):
        return min(n, int(round((start + t * (1 + ppm * 1e-6)) * sr)))

    def law(att):
        if att == 0:
            return 1.0
        return 10 ** (LAW_B1[att] / 20)

    st = dict(open=False, att=0, r29=0, r22=0, b4=0xC0, tl4=0, key1=False, key4=False, lfo1=False)
    spans, cur = [], {}

    def out_state():
        """Each source's (frequency, gL, gR, lfo) now."""
        o = {}
        g = law(st["att"])
        if st["key1"]:
            gl = FM_G * g
            lfo = st["lfo1"] and (st["open"] or want["l_closed"] == "present")
            o["ch1"] = (FM_HZ, gl if st["b4"] & 0x80 else 0, gl if st["b4"] & 0x40 else 0, lfo)
        if st["key4"] and not st["tl4"]:
            audible = st["open"] or want["g_closed"] == "continues"
            if audible:
                o["ch4"] = (FM_HZ, FM_G * g, FM_G * g, False)
        for t0, nb in ads:
            if t0 <= st["now"] < t0 + nb / AD_BPS and want["adlev"] == "dac":
                ga = FM_G * 10 ** (adpcm_fm_db() / 20) * (g if want["sel000"] == "fm-law" else 1.0)
                o["adpcm"] = (AD_HZ, ga, ga, False)
        return o

    def settle(t):
        st["now"] = t
        new = out_state()
        for k in set(cur) | set(new):
            if cur.get(k, (None,))[0:4] != new.get(k, (None,))[0:4]:
                if k in cur:
                    spans.append((k,) + cur[k][:4] + (cur[k][4], t))
                    del cur[k]
                if k in new:
                    cur[k] = new[k] + (t,)

    times = sorted({e[3] for e in ev} | {t for t0, nb in ads for t in (t0, t0 + nb / AD_BPS)})
    evi = 0
    for t in times:
        while evi < len(ev) and ev[evi][3] <= t:
            ty, reg, val, _t = ev[evi]
            evi += 1
            if ty == "P" and reg == 0xA468 and val == 0x80:
                spans.append(("mark", MARK_HZ, 10 ** (-3 / 20), 10 ** (-3 / 20), False, t, t + 1.0))
            if ty == "P" and reg == 0xA460:
                was = st["open"]
                st["open"] = bool(val & 1)
                if was and not st["open"] and want["g_reopen"] == "silent":
                    st["key4"] = False
                continue
            if ty == "P" and reg == 0xA466 and val >> 5 == 0:
                st["att"] = val & 15
                continue
            if ty == "X":
                if not st["open"] and want["xw"] == "drop":
                    continue
                if reg == 0x40:
                    st["tl4"] = val
                continue
            if ty != "W":
                continue
            if not st["open"] and (reg in DROP_SET or (reg == 0x22 and want["l_store"] == "drop")):
                continue
            if reg == 0x22:
                st["r22"] = val
            elif reg == 0x29:
                st["r29"] = val
            elif reg == 0xB4:
                st["b4"] = val
            elif reg == 0x28:
                ch = val & 7
                if not st["r29"] & 0x80:
                    ch &= 3
                if ch == 4:
                    if val & 0xF0 and not st["open"] and want["k_open"] == "silent":
                        continue
                    st["key4"] = bool(val & 0xF0)
                elif ch == 0:
                    st["key1"] = bool(val & 0xF0)
                    st["lfo1"] = bool(st["r22"] & 8) and st["b4"] & 0x37 == 0x37
        settle(t)
    for k, c in cur.items():
        spans.append((k,) + c[:4] + (c[4], ev[-1][3] + 2.0))
    for k, f, gL, gR, lfo, t0, t1 in spans:
        i0, i1 = at(t0), at(t1)
        tt = np.arange(i1 - i0) / sr
        if lfo:
            ph = 2 * np.pi * f * tt + (f * (2 ** (80 / 1200) - 1) / LFO_HZ) * np.sin(2 * np.pi * LFO_HZ * tt)
            amp = 10 ** (-11.8 / 20 * (1 + np.sin(2 * np.pi * LFO_HZ * tt + 1.0)) / 2)
            sig = amp * np.sin(ph + 0.4)
        else:
            sig = np.sin(2 * np.pi * f * tt + 0.4)
        x[0, i0:i1] += gL * sig
        x[1, i0:i1] += gR * sig
    # a sub-20 Hz shift at every 0xA460 and 0xA466 write (a slow -40 dBFS bump), then the floor
    for ty, reg, _v, t in ev:
        if ty == "P" and reg in (0xA460, 0xA466):
            i0 = at(t)
            tt = np.arange(min(int(1.5 * sr), n - i0)) / sr
            x[:, i0:i0 + len(tt)] += 0.01 * np.where(tt < 0.1, (1 - np.cos(np.pi * tt / 0.1)) / 2,
                                                       np.exp(-(tt - 0.1) / 0.4))
    x += 10 ** (-100 / 20) * rng.standard_normal(x.shape)
    return x, sr


def selftest():
    fails = []
    scripts, run = load_table()
    if len(run) != 68 or run[0][0] != "mark" or run[-1][0] != "aref":
        fails.append(f"seg_list: {len(run)} segments, from {run[0]} to {run[-1]}")
    steps = sorted(p for n, _s, p in run if n == "astep")
    if steps != sorted(list(range(1, 16)) * 2):
        fails.append(f"select-000 steps: {steps}")
    for need in ("g_close", "g_keyc", "g_xw", "l_store", "l_closed", "fm08"):
        if sum(1 for n, _s, _p in run if n == need) != 2:
            fails.append(f"{need} does not run once in each pass")
    secs = sum(slot_of(scripts[n]) for n, _s, _p in run) / ARTIC_HZ
    if not 110 <= secs <= 150:
        fails.append(f"the run lasts {secs:.1f} s")
    b = stream()[0]
    if len(b) != AD_SAMPLES // 2 or abs(adpcm_fm_db() - 5.9) > 0.3:
        fails.append(f"the stream: {len(b)} bytes, {adpcm_fm_db():+.2f} dB against the FM")
    good = synth_transcript(scripts, run)
    if check(good):
        fails.append("check() rejects a well-formed transcript: " + "; ".join(check(good)[:3]))
    if check(synth_transcript(scripts, run, "unfed")):
        fails.append("check() rejects an unpaced feed: " + "; ".join(check(synth_transcript(scripts, run, "unfed"))[:3]))
    first_close = good.index("  P A460 00", good.index("BEGIN:SEGMENTS"))
    never = re.sub(r"ADPCM bytes=2B58 late=0000 polls=([0-9A-F]{8}) t0=[0-9A-F]{6} t1=[0-9A-F]{6} st0=08 st1=00 end=0C stall=00",
                   "ADPCM bytes=0000 late=0000 polls=\\1 t0=FFFFFF t1=FFFFFF st0=00 st1=00 end=00 stall=01", good)
    if never == good or check(never):
        fails.append("check() rejects a feed that never saw BRDY: " + "; ".join(check(never)[:3]))
    for name, mut in (
            ("no DONE line", lambda s: s.replace("ADPCMB DONE", "")),
            ("a wrong select-000 step", lambda s: s.replace("  P A466 07", "  P A466 08", 1)),
            ("a missing close", lambda s: s[:first_close] + s[first_close:].replace("  P A460 00 ", "  P A460 01 ", 1)),
            ("a late write", lambda s: re.sub(r"(  W 28 F4 @)([0-9A-F]{6})", lambda mm: mm.group(1) + f"{int(mm.group(2), 16) + 3000:06X}", s, count=1)),
            ("a log overflow", lambda s: s.replace("  ENDSEG", "  LOGLOST 0001\r\n  ENDSEG", 1)),
            ("0xA460 not put back", lambda s: s.replace("  P A460 00 @", "  P A460 02 @", s.count("  P A460 00 @"))),
            ("an underrun", lambda s: s.replace("empty=000000", "empty=000003")),
            ("a missing ADPCM line", lambda s: re.sub(r"  ADPCM [^\r]*\r\n", "", s, count=1)),
            ("a short feed with no stall", lambda s: s.replace("ADPCM bytes=2B58", "ADPCM bytes=2000", 1)),
            ("no byte and no stall", lambda s: never.replace("stall=01", "stall=00", 1))):
        if not check(mut(good)):
            fails.append(f"check() accepts {name}")
    results = {}
    for model in MODELS:
        d = parse(synth_transcript(scripts, run, model))
        x, sr = synth_recording(d, model)
        m = measure(d, run, x, sr)
        if abs(m["ppm"] + 250) > 25 or m["resid"] > 0.006:
            fails.append(f"{model}: recorder clock {m['ppm']:+.1f} ppm (planted -250), worst residual {m['resid'] * 1000:.1f} ms")
        vs, fl = verdicts(m, d, run)
        if fl["band"] > -80:
            fails.append(f"{model}: the band-limited floor reads {fl['band']:.1f} dBFS (the sub-20 Hz bump leaks)")
        if len(vs) != 2:
            fails.append(f"{model}: {len(vs)} passes found, the run has 2")
        tab = sel000(m)
        sv, swhy = sel000_verdict(tab, [v["adlev"] for v, _w in vs])
        if MODELS[model]["sel000"] == "fm-law":
            for v, c in tab.items():
                if abs(c["model"] - LAW_B1[v]) > (0.05 if v < 14 else 1.0):
                    fails.append(f"{model} select 000 0{v:X}: {c['model']:+.3f}, planted {LAW_B1[v]:+.3f}")
        for i, (v, why) in enumerate(vs):
            mm = mismatches(dict(v, sel000=sv), model)
            if mm:
                fails.append(f"{model} pass {i + 1}: classified wrongly at " +
                             ", ".join(f"{k}={dict(v, sel000=sv)[k]} ({dict(why, sel000=swhy)[k]})" for k in mm))
        results[model] = [dict(v, sel000=sv) for v, _w in vs]
    for model, vs in results.items():
        for other in MODELS:
            if other != model and not any(mismatches(v, other) for v in vs):
                fails.append(f"a {model} recording also passes as the {other} model")
    for f in fails:
        print("SELFTEST FAIL: " + f)
    print("selftest: " + ("FAIL" if fails else "PASS"))
    return 1 if fails else 0


def main(argv):
    if argv[:1] == ["--selftest"]:
        return selftest()
    if argv[:1] == ["--gen"] and len(argv) == 2:
        Path(argv[1]).write_bytes(stream()[0])
        return 0
    if argv[:1] == ["--check"] and len(argv) == 2:
        text = Path(argv[1]).read_bytes().decode("ascii", "replace")
        bad = check(text)
        for b in bad:
            print("CHECK FAIL: " + b)
        if bio_note(text):
            print(bio_note(text))
        d = parse(text)
        _s, run = load_table()
        notes = feed_notes(d, run)
        if notes:
            rates = [q["rate"] for q in notes]
            print(f"ADPCM-B feeds: {len(notes)}, {min(rates):.1f}-{max(rates):.1f} bytes/s (delta-N 0x4000: "
                  f"{AD_BPS:.1f}), late {sum(q['late'] for q in notes)} of {sum(q['bytes'] for q in notes)}, "
                  f"stalled {sum(1 for q in notes if q['stall'])}")
        print(f"{len(d['segs'])} segments: " + ("FAIL" if bad else "the transcript matches the scripts"))
        return 1 if bad else 0
    if len(argv) == 2:
        text = Path(argv[0]).read_bytes().decode("ascii", "replace")
        bad = check(text)
        for b in bad:
            print("CHECK FAIL: " + b)
        if bio_note(text):
            print(bio_note(text))
        _scripts, run = load_table()
        x, sr = load(argv[1])
        report(parse(text), run, x, sr, Path(argv[1]).name)
        return 1 if bad else 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
