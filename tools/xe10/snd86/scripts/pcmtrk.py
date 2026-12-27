"""PCMTRK: the 86-PCM FIFO and its interrupt flag at the edges a music driver meets at a track change
(todo/audio/pcm86-lost-event-wedge.md, todo/audio/pcm86-status.md).

The core's drain once stopped for good at a track change in th05's Music Room. The Xe10 cannot show that fault,
which is internal to the core, but it shows what the board does at each edge such a driver crosses, so the
core's run of this script (snd86core.py --diff) and its recording can be held against it. The interrupt is
never taken (IRQ12 stays masked, snd86.c): the driver's handler is a poll of 0xA468 bit 4.

0xA468 (NP2kai cbus/pcm86io.c pcm86_oa468, pcm86_ia468): bit 7 play, bit 5 the FIFO interrupt enable, a write
with bit 4 clear clears the flag, bit 3 a FIFO reset, bits 2:0 the rate; a read shows the flag in bit 4. A 0xA46A
write with 0xA468 bit 5 set is the threshold ((v + 1) x 128 bytes), else the format. 0xA466 reads bit 7 full,
bit 6 empty, bit 5 set after a wrap, bit 0 the sample clock (docs/probes/LNX-XE10-SND-PCMST-decode.txt).

Every case plays 16-bit stereo (0xA46A B0) at 0xA466 A4 with the threshold at 0x1F (4096 bytes) unless named.
Tone A is 1000 Hz, tone B 1500 Hz, both -12 dBFS.

  THR_Rr     r = 2 and 4. Feeding off; prefill to full, start with bit 5 set; 24 rounds of: wait for bit 4,
             0xA466, the acknowledge (0xA468 <- A0|r), 0xA468 again (does the flag set again at once while the
             count is still at or below the threshold?), 4096 bytes of tone A, 0xA468 and 0xA466. The recording
             must hold tone A without a gap.
  HOLD       start on a full FIFO; at 100 ms 0xA468 <- 20|r (play off, data kept); 0xA466 and 0xA468 watched
             for 200 ms; then 0xA468 <- A0|r and played to the end. Is the data kept and resumed, does the sample
             clock run while stopped?
  RSTPLAY    start on a full FIFO; at 100 ms 0xA468 <- A8|r then A0|r (a reset with play on); 0xA466 watched
             for 100 ms, then tone B fed to the end. Does the reset empty the FIFO while playing, and is a lap of
             the RAM played (bit 5) before tone B?
  EMPTYd     d = 0, 20 and 200 ms: 4096 bytes of tone A, started, then 0xA466 bit 6 (empty) awaited with play
             still on; after d, 16384 bytes of tone B written with no stop and no reset, then played out. When
             is tone B heard after its first write, and is stale RAM heard first? This is the edge where a driver
             that fell behind writes again.
  TRKc       the change from tone A to tone B as a driver makes it, with the FIFO at c: FULL (just refilled), THR
             (at the flag), DRY (empty for 50 ms, play on). Tone A threshold-paced for 300 ms, then 0xA468 <-
             20|r, 28|r, 20|r, 00|r (stop, reset, the format window), 0xA46A <- B0, 0xA468 <- 20|r, 0xA46A <- 1F,
             0xA466 <- A4, tone B to full, 0xA468 <- A0|r, then threshold-paced to the end of tone B. Each step's
             0xA466 and 0xA468 are logged; the recording gives tone B's onset after the start write and any tone
             A heard after the stop.
  EDGE_THR   threshold + 512 bytes written, started with bit 5 set: 0xA468 and 0xA466 traced back to back for
             4000 rounds: bit 4 against the bytes played.
  EDGE_EMPTY 1024 bytes written, started: 0xA468 and 0xA466 traced for 4000 rounds across the empty edge (bit 6,
             and bit 5 if it wraps), then stopped.
  FULLW      rate 4, a full FIFO, playing: 64 single writes of tone A's next bytes 50 us apart, each with the
             0xA466 read the tool makes after it (pcmw st=): the full bit against writes past full.
"""
import re

import snd86lib as L

ROW = "PCMTRK"
TITLE = "86-PCM at a driver's track change: the flag under threshold refills, stop, reset, empty and full edges"
RECORD = True
MIN_ATT = 4
SECONDS = 120
ATT = 4
FMT = L.F16ST
THR = 0x1F                       # (0x1F + 1) x 128 = 4096 bytes
THR_BYTES = (THR + 1) * 128
A_HZ, B_HZ = 1000, 1500


def setup(s, rate, thr=THR, fmt=FMT):
    """stopped and reset, the format, the threshold under bit 5, the volume; bit 5 left set"""
    s.pcm_stop(rate)
    s.out(0xA46A, fmt)
    s.out(0xA468, 0x20 | rate)
    s.out(0xA46A, thr)
    s.pcm_vol(ATT)


def src(s, hz, ms, rate):
    s.pcm_sine(hz, -12, ms, FMT, rate)


def stop(s, rate):
    s.pcm_stop(rate)
    s.op("pcmsrc", "none")
    s.op("feed", "on")


def paced(s, rate, rounds, tag):
    """the driver's loop: flag, acknowledge, refill one threshold's worth"""
    for k in range(rounds):
        s.wait(0xA468, 0x10, 0x10, 2000000, f"{tag}_F{k}")
        s.inp(0xA466)
        s.out(0xA468, 0xA0 | rate)
        s.inp(0xA468)
        s.op("pcmfill", THR_BYTES)
        s.inp(0xA468)
        s.inp(0xA466)


def build():
    s = L.Script(TITLE)
    s.silence()
    s.op("onto", "cont")

    for rate in (2, 4):
        nm = f"THR_R{rate}"
        s.case(nm)
        setup(s, rate)
        src(s, A_HZ, 4000, rate)
        s.op("feed", "off")
        s.op("pcmfill")
        s.row(nm)
        s.out(0xA468, 0xA0 | rate)
        paced(s, rate, 24, nm)
        s.endrow(nm)
        stop(s, rate)

    rate = 2
    s.case("HOLD")
    setup(s, rate)
    src(s, A_HZ, 1500, rate)
    s.op("feed", "off")
    s.op("pcmfill")
    s.row("HOLD_A")
    s.op("anchor")
    s.out(0xA468, 0xA0 | rate)
    s.op("at", 100000)
    s.endrow("HOLD_A")
    s.out(0xA468, 0x20 | rate)
    s.inp(0xA466)
    s.inp(0xA468)
    s.op("watch", 1000, 200, "0xA466", "0xA468")
    s.op("feed", "on")
    s.row("HOLD_B")
    s.out(0xA468, 0xA0 | rate)
    s.inp(0xA466)
    s.op("pcmdrain", 3000000)
    s.endrow("HOLD_B")
    stop(s, rate)

    s.case("RSTPLAY")
    setup(s, rate)
    src(s, A_HZ, 1000, rate)
    s.op("feed", "off")
    s.op("pcmfill")
    s.row("RSTPLAY_A")
    s.op("anchor")
    s.out(0xA468, 0xA0 | rate)
    s.op("at", 100000)
    s.endrow("RSTPLAY_A")
    s.out(0xA468, 0xA8 | rate)
    s.out(0xA468, 0xA0 | rate)
    s.inp(0xA466)
    s.inp(0xA468)
    s.op("watch", 1000, 100, "0xA466", "0xA468")
    src(s, B_HZ, 1000, rate)
    s.op("feed", "on")
    s.row("RSTPLAY_B")
    s.op("pcmdrain", 3000000)
    s.endrow("RSTPLAY_B")
    stop(s, rate)

    for d in (0, 20000, 200000):
        nm = f"EMPTY{d // 1000}"
        s.case(nm)
        setup(s, rate)
        src(s, A_HZ, 4096 * 1000 // 88200 + 1, rate)
        s.op("feed", "off")
        s.op("pcmfill", 4096)
        s.out(0xA468, 0xA0 | rate)
        s.wait(0xA466, 0x40, 0x40, 1000000, f"{nm}_EMPTY")
        s.inp(0xA468)
        if d:
            s.op("watch", 1000, d // 1000, "0xA466", "0xA468")
        src(s, B_HZ, 16384 * 1000 // 88200, rate)
        s.op("feed", "off")
        s.row(nm + "_B")
        s.note(f"{nm} write")
        s.op("pcmfill", 16384)
        s.inp(0xA466)
        s.inp(0xA468)
        s.op("watch", 1000, 400, "0xA466", "0xA468")
        s.endrow(nm + "_B")
        stop(s, rate)

    for where in ("FULL", "THR", "DRY"):
        nm = f"TRK{where}"
        s.case(nm)
        setup(s, rate)
        src(s, A_HZ, 3000, rate)
        s.op("feed", "off")
        s.op("pcmfill")
        s.row(nm + "_A")
        s.out(0xA468, 0xA0 | rate)
        paced(s, rate, 6, nm)
        if where == "FULL":
            s.op("pcmfill")
        elif where == "DRY":
            s.wait(0xA466, 0x40, 0x40, 1000000, f"{nm}_EMPTY")
            s.delay(50000)
        else:
            s.wait(0xA468, 0x10, 0x10, 2000000, f"{nm}_FT")
        s.endrow(nm + "_A")
        s.inp(0xA466)
        s.inp(0xA468)
        s.note(f"{nm} stop")
        for v in (0x20, 0x28, 0x20, 0x00):
            s.out(0xA468, v | rate)
            s.inp(0xA466)
            s.inp(0xA468)
        s.out(0xA46A, FMT)
        s.out(0xA468, 0x20 | rate)
        s.out(0xA46A, THR)
        s.pcm_vol(ATT)
        src(s, B_HZ, 1500, rate)
        s.op("feed", "off")
        s.op("pcmfill")
        s.row(nm + "_B")
        s.note(f"{nm} start")
        s.out(0xA468, 0xA0 | rate)
        s.inp(0xA466)
        s.inp(0xA468)
        paced(s, rate, 6, nm + "B")
        s.op("feed", "on")
        s.op("pcmdrain", 3000000)
        s.endrow(nm + "_B")
        stop(s, rate)

    s.case("EDGE_THR")
    setup(s, rate)
    src(s, A_HZ, 100, rate)
    s.op("feed", "off")
    s.op("pcmfill", THR_BYTES + 512)
    s.inp(0xA468)
    s.out(0xA468, 0xA0 | rate)
    s.op("trace", 4000, "0xA468", "0xA466")
    stop(s, rate)

    s.case("EDGE_EMPTY")
    setup(s, rate)
    src(s, A_HZ, 100, rate)
    s.op("feed", "off")
    s.op("pcmfill", 1024)
    s.out(0xA468, 0xA0 | rate)
    s.op("trace", 4000, "0xA468", "0xA466")
    stop(s, rate)

    rate = 4
    s.case("FULLW")
    setup(s, rate)
    src(s, A_HZ, 2000, rate)
    s.op("feed", "off")
    s.op("pcmfill")
    s.out(0xA468, 0xA0 | rate)
    s.delay(20000)
    for _ in range(64):
        s.op("pcmfill", 1)
        s.inp(0xA466)
        s.delay(50)
    stop(s, rate)
    return s


# ---- the decode ----

def _flag_rounds(ctx, cid, tag):
    """per paced round: the wait's poll time, 0xA468 straight after the acknowledge, after the refill"""
    ev = ctx.case_events(cid)
    out = []
    for i, e in enumerate(ev):
        if e.op == "wait" and e.rest.split()[-1].startswith(tag + "_F"):
            ins = [x for x in ev[i + 1:i + 8] if x.op == "in"]
            vals = [x.rest.split()[1].lstrip("=") for x in ins]
            out.append((e.kv.get("us", "?"), "ok" in e.rest.split()[1:2], vals))
    return out


def onset(ctx, cid, t_us, hz, span_ms=600, thr_db=-30.0):
    """ms from the log time t_us to the first 2 ms window where the band at hz is within thr_db of its peak"""
    import numpy as np
    import snd86_audio as A
    x = ctx.seg(t_us, t_us + span_ms * 1000, cid)
    if len(x) < 512:
        return None
    env = A.envelope(x.mean(axis=1), ctx.fs, hz, 2.0)
    top = float(np.max(env))
    if top <= 0:
        return None
    hit = np.flatnonzero(env >= top * 10 ** (thr_db / 20))
    return None if not len(hit) else 1000.0 * hit[0] / ctx.fs


def analyse(ctx):
    for cid, name, _ in ctx.cases:
        ev = ctx.case_events(cid)
        if name.startswith("THR_") or name.startswith("TRK"):
            for tag in ((name, name + "B") if name.startswith("TRK") else (name,)):
                rs = _flag_rounds(ctx, cid, tag)
                if rs:
                    ctx.p(f"PCMTRK {tag} rounds={len(rs)} timeouts={sum(1 for r in rs if not r[1])} "
                          + " ".join(f"{us}us:{'/'.join(v)}" for us, _, v in rs))
        for e in ev:
            if e.op in ("watch", "trace"):
                ctx.p(f"PCMTRK {name} L{e.line} {e.op} {e.rest[:400]}")
            elif e.op == "wait" and not re.search(r"_F\d+$", e.rest.split()[-1]):
                ctx.p(f"PCMTRK {name} L{e.line} wait {e.rest}")
            elif e.op == "pcmdrain":
                ctx.p(f"PCMTRK {name} L{e.line} pcmdrain {e.rest}")
        if name.startswith("TRK") or name == "RSTPLAY":
            seq = [f"{x.rest.split()[0]}{x.rest.split()[1]}" for x in ev if x.op in ("out", "in")
                   and x.rest.split()[0].upper() in ("A466", "A468")]
            ctx.p(f"PCMTRK {name} ports " + " ".join(seq[:80]))
        if name == "FULLW":
            st = [x.kv.get("st", "?") for x in ev if x.op == "pcmfill"]
            ctx.p(f"PCMTRK FULLW st " + " ".join(st))
    if ctx.x is None:
        return
    for cid, name, _ in ctx.cases:
        notes = {x.rest: x.t for x in ctx.case_events(cid, "note")}
        if name.startswith("EMPTY") and f"{name} write" in notes:
            on = onset(ctx, cid, notes[f"{name} write"], B_HZ)
            stale = None
            sp = ctx.row_span(name + "_B")
            if sp:
                import snd86_audio as A
                x = ctx.seg(notes[f"{name} write"], notes[f"{name} write"] + 50000, cid)
                if len(x) > 512:
                    stale = A.tone(x.mean(axis=1), ctx.fs, A_HZ)[1]
            ctx.p(f"PCMTRK {name} toneB_onset_ms={on if on is None else round(on, 1)} "
                  f"toneA_first50ms_dBFS={stale if stale is None else round(stale, 1)}")
        if name.startswith("TRK") and f"{name} start" in notes:
            on = onset(ctx, cid, notes[f"{name} start"], B_HZ)
            ctx.p(f"PCMTRK {name} toneB_onset_ms={on if on is None else round(on, 1)}")
        for ph in ("A", "B"):
            lv = ctx.level_row(f"{name}_{ph}", A_HZ if ph == "A" else B_HZ, settle_ms=20, trim_ms=20)
            if lv:
                ctx.p(f"PCMTRK {name}_{ph} L={lv['L']:.1f} R={lv['R']:.1f} f={lv['fL']:.0f} rails={lv['rails']}")
        lv = ctx.level_row(name, A_HZ, settle_ms=50, trim_ms=50)
        if lv:
            ctx.p(f"PCMTRK {name} L={lv['L']:.1f} R={lv['R']:.1f} f={lv['fL']:.0f} rails={lv['rails']}")
        if name.startswith("THR_") and ctx.row_span(name):
            import numpy as np
            import snd86_audio as A
            c, t0, t1 = ctx.row_span(name)
            x = ctx.seg(t0 + 20000, t1 - 20000, c).mean(axis=1)
            if len(x) > 1024:
                env = A.envelope(x, ctx.fs, A_HZ, 2.0)
                gaps = A.runs(env < np.median(env) * 0.3)
                ctx.p(f"PCMTRK {name} gaps={len(gaps)} longest_ms="
                      f"{max(((b - a) * 1000.0 / ctx.fs for a, b in gaps), default=0):.1f}")
