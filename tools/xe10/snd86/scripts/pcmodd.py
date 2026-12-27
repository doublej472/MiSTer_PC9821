"""PCMODD: the 86-PCM's odd byte and the bytes past full, told apart through an AC-coupled path
(todo/audio/pcm86-status.md (b), its "Xe10 test").

PCMST's ODD rows marked stale and new bytes by a DC level (40 against C0) and decoded as steps near 0
(docs/probes/LNX-XE10-SND-PCMST-decode.txt ODD). Here the stale RAM holds a square wave, so the path's baseline is
its mid level, and each written byte has the opposite level to the stale byte at its position: a position that
plays the written value is the inverse of the square there, a stale one follows it. 8-bit 0x40 is +0.5 and 0xC0
-0.5; 16-bit 0x4040 and 0xC0C0 are +-0.5 whatever the byte order.

  ODD_E0_Kk  E0 (8-bit, left), 0xA466 A4: 4096 bytes of a square, 22 bytes of 40 then 22 of C0 (1002 Hz at rate 0),
             played to empty at rate 0, so the RAM holds it; stopped and reset; k bytes of C0 (the inverse of the
             first half wave), k = 1 2 3 4 5 7; a wait of 0 or 100 ms; started at rate 7 (242 us a byte) to empty,
             then 30 ms, stopped. Position k-1 playing +0.5 means it did not reach the RAM.
  ODD_B0_Kk  B0 (16-bit stereo), the square 32 bytes of 40 then 32 of C0 (8 frames a half), k = 5 7 9 11 bytes
             of C0, waits 0 and 100 ms, started at rate 7.
  FULLD_Dd   B0: stopped and reset; 32768 bytes of the inverse square (32 of C0, 32 of 40) written to full, then
             d more bytes of 40, d = 0 1 2 3 5, two trials each; started at rate 7. Under a ring of 32 KiB the d
             bytes land on positions 0..d-1 (C0 there), which the first frame plays: L is bytes 0-1, R bytes 2-3.
             d = 1 sets L of frame 0 if the byte is stored; d = 3, R of frame 0 if a lone byte past full is.
"""
import snd86lib as L

ROW = "PCMODD"
TITLE = "86-PCM: the odd byte and the bytes past full, against a stale square wave (AC-coupled path)"
RECORD = True
MIN_ATT = 4
SECONDS = 150
ATT = 4
SQ8 = ["0x40"] * 22 + ["0xC0"] * 22
SQ16 = ["0x40"] * 32 + ["0xC0"] * 32
INV16 = ["0xC0"] * 32 + ["0x40"] * 32


def stale(s, fmt, pattern):
    """a square played to empty at rate 0: the RAM then holds it"""
    s.pcm_setup(fmt, 0, ATT)
    s.op("pcmsrc", "bytes", 4096, *pattern)
    s.op("pcmfill")
    s.pcm_start(0)
    s.op("pcmdrain", 3000000)
    s.op("pcmsrc", "none")


def play(s, rate, tag, tmo=3000000):
    s.note(f"start {tag}")
    s.pcm_start(rate)
    s.wait(0xA466, 0x40, 0x40, tmo, "EMPTY")
    s.delay(30000)
    s.pcm_stop(rate)
    s.delay(60000)


def build():
    s = L.Script(TITLE)
    s.silence()
    s.op("onto", "cont")
    for k in (1, 2, 3, 4, 5, 7):
        s.case(f"ODD_E0_K{k}")
        for w in (0, 100000):
            stale(s, L.F8L, SQ8)
            s.pcm_stop(7)
            s.out(0xA46A, L.F8L)
            s.op("pcmw", k, "0xC0")
            if w:
                s.delay(w)
            play(s, 7, f"E0 r7 k{k} w{w}")
    for k in (5, 7, 9, 11):
        s.case(f"ODD_B0_K{k}")
        for w in (0, 100000):
            stale(s, L.F16ST, SQ16)
            s.pcm_stop(7)
            s.out(0xA46A, L.F16ST)
            s.op("pcmw", k, "0xC0")
            if w:
                s.delay(w)
            play(s, 7, f"B0 r7 k{k} w{w}")
    for d in (0, 1, 2, 3, 5):
        s.case(f"FULLD_D{d}")
        for t in range(2):
            s.pcm_setup(L.F16ST, 7, ATT)
            s.op("pcmsrc", "bytes", 32768, *INV16)
            s.op("feed", "off")
            s.op("pcmfill", 32768)
            s.inp(0xA466)
            if d:
                s.op("pcmw", d, "0x40")
            s.inp(0xA466)
            s.op("pcmsrc", "none")
            s.op("feed", "on")
            play(s, 7, f"FULLD d{d} t{t}", 4000000)
    return s


def analyse(ctx):
    import numpy as np
    for cid, name, _ in ctx.cases:
        if name.startswith("FULLD"):
            st = [e.kv.get("st", e.rest.split()[1][1:] if e.op == "in" else "?")
                  for e in ctx.case_events(cid) if e.op in ("pcmw", "in", "pcmfill")]
            ctx.p(f"PCMODD {name} status " + " ".join(st))
        waits = [e for e in ctx.case_events(cid, "wait")]
        ctx.p(f"PCMODD {name} empty_us=" + ",".join(e.kv.get("us", "?") + ("T" if "TIMEOUT" in e.rest else "")
                                                     for e in waits))
    if ctx.x is None:
        return
    for e in ctx.events("note"):
        if not e.rest.startswith("start "):
            continue
        tag = e.rest[6:].replace(" ", "_")
        cid = max((c for c, _, t in ctx.cases if t <= e.t), default=None)
        x = ctx.seg(e.t - 4000, e.t + 12000, cid)
        if len(x) < 100:
            continue
        for ch, nm in ((0, "L"), (1, "R")):
            y = x[:, ch]
            span = float(np.max(y) - np.min(y))
            if span < 1e-3:
                ctx.p(f"PCMODD {tag} {nm} flat")
                continue
            edges = [0] + [i for i in range(1, len(y)) if abs(y[i] - y[i - 1]) > 0.15 * span] + [len(y)]
            steps = []
            for a, b in zip(edges, edges[1:]):
                if b - a < 1:
                    continue
                lv = float(np.median(y[a:b]))
                us = (b - a) / ctx.fs * 1e6
                if steps and abs(steps[-1][0] - lv) < 0.1 * span:
                    steps[-1][1] += us
                else:
                    steps.append([lv, us])
            ctx.p(f"PCMODD {tag} {nm} steps=" + ",".join(f"{lv:+.2f}:{us:.0f}" for lv, us in steps[:14]))
