"""PCMST: 86-PCM status, the odd byte, a start on an empty FIFO (todo/audio/pcm86-status.md, its "Xe10 test").

(a) LATG is captured (docs/probes/XUNI-XE10-PCMST.TXT) and needs only the core's run; PCMOVF on the core likewise.
This script takes the Xe10 halves of FILLF, ODD and ES.

  FILLF  for 0xA46A = 00, 10, .. F0 (bits 6:4 the format), 3 trials: stopped and reset, one byte at a time to
         0xA46C; after each, 0xA466 straight away (pcmw's st=) and 5 us later. The first n (1-8) whose settled
         bit 6 (empty) reads 0 is the format's bytes per frame as the empty flag counts them. Silent.
  ODD    E0 (8-bit, left), 0xA466 A4: 4096 bytes of 40 played to empty at rate 0 (the RAM holds 40), a reset,
         k bytes of C0 (k = 1 2 3 4 5 7), a wait of 0, 1 ms, 100 ms or 1 s, then a start at rate 7 (242 us a
         sample: each byte is ten samples of the recording) and at rate 0. Each position plays C0 (stored, -0.5)
         or 40 (stale, +0.5): 40 at position k-1 means the board writes its RAM in pairs. B0 (16-bit stereo) with
         k = 5 7 9 11 at waits 0 and 100 ms. SINGLE: E0 at rate 7 started on 2 bytes of C0, then 16 single bytes
         of C0 1 ms apart while it plays.
  ES     32768 bytes of 00 played first, so a wrapped count plays silence. Then starts on an empty FIFO: 16 in E0
         and B0 at rate 0, 12 in E0 and 16 in B0 at rate 6, 8 each in B0 with n = 1, 2, 3 bytes first; each logs
         0xA466 (bit 0, the sample clock) before the start and the time to bit 6 (empty) after it: a wrap plays
         65536 bytes. SWEEP: B0 at rate 6, the start written d us after a rising edge of bit 0, d = 0..180 in 10 us
         steps (interrupts off for the edge and the delay). THR: E0 with the threshold at 128 bytes (0xA46A <- 00
         under 0xA468 bit 5), 127 bytes written, started with bit 5 set: 0xA468 and 0xA466 traced back to back for
         1500 rounds, so bit 4 is timed against the start write and the first bit 0 edge; 4 trials at rates 7, 6.
"""
import snd86lib as L

ROW = "PCMST"
TITLE = "86-PCM: FILLF (empty flag per format), ODD (the odd byte), ES (starts on an empty FIFO), THR"
RECORD = True
MIN_ATT = 4
SECONDS = 240
ATT = 4


def fill_play(s, nbytes, val, fmt):
    """nbytes of val played to empty at rate 0 (the RAM then holds them), then stopped and reset"""
    s.pcm_setup(fmt, 0, ATT)
    s.op("pcmsrc", "bytes", nbytes, L.h(val))
    s.op("pcmfill")
    s.pcm_start(0)
    s.op("pcmdrain", 3000000)
    s.op("pcmsrc", "none")


def odd_trial(s, fmt, rate, k, wait_us, tag):
    fill_play(s, 4096, 0x40, fmt)
    s.pcm_stop(rate)
    s.out(0xA46A, fmt)
    s.op("pcmw", k, "0xC0")
    if wait_us:
        s.delay(wait_us)
    s.note(f"start {tag}")
    s.pcm_start(rate)
    s.wait(0xA466, 0x40, 0x40, 300000, "EMPTY")
    s.delay(30000)
    s.pcm_stop(rate)
    s.delay(60000)


def build():
    s = L.Script(TITLE)
    s.silence()
    s.op("onto", "cont")
    # FILLF
    s.case("FILLF")
    for v in range(0x00, 0x100, 0x10):
        for t in range(3):
            s.note(f"fillf {v:02X} {t}")
            s.pcm_stop(0)
            s.out(0xA46A, v)
            for n in range(1, 9):
                s.op("pcmw", 1, "0x00")
                s.delay(5)
                s.inp(0xA466)
    s.pcm_stop(0)
    s.out(0xA46A, L.F8L)
    # ODD
    for rate in (7, 0):
        for k in (1, 2, 3, 4, 5, 7):
            s.case(f"ODD_E0_R{rate}_K{k}")
            for w in (0, 1000, 100000, 1000000):
                odd_trial(s, L.F8L, rate, k, w, f"E0 r{rate} k{k} w{w}")
    for k in (5, 7, 9, 11):
        s.case(f"ODD_B0_R7_K{k}")
        for w in (0, 100000):
            odd_trial(s, L.F16ST, 7, k, w, f"B0 r7 k{k} w{w}")
    s.case("SINGLE")
    fill_play(s, 4096, 0x40, L.F8L)
    s.pcm_stop(7)
    s.out(0xA46A, L.F8L)
    s.op("pcmw", 2, "0xC0")
    s.note("start single")
    s.pcm_start(7)
    for _ in range(16):
        s.delay(1000)
        s.op("pcmw", 1, "0xC0")
    s.delay(30000)
    s.pcm_stop(7)
    # ES
    s.case("ES_ZERO")
    fill_play(s, 32768, 0x00, L.F8L)
    s.pcm_stop(0)
    for fmt, rate, n, trials, tmo in ((L.F8L, 0, 0, 16, 2500000), (L.F16ST, 0, 0, 16, 1000000),
                                      (L.F8L, 6, 0, 12, 13000000), (L.F16ST, 6, 0, 16, 4000000),
                                      (L.F16ST, 0, 1, 8, 1000000), (L.F16ST, 0, 2, 8, 1000000),
                                      (L.F16ST, 0, 3, 8, 1000000)):
        s.case(f"ES_{fmt:02X}_R{rate}_N{n}")
        for t in range(trials):
            s.pcm_stop(rate)
            s.out(0xA46A, fmt)
            if n:
                s.op("pcmw", n, "0x00")
            s.inp(0xA466)
            s.pcm_start(rate)
            s.wait(0xA466, 0x40, 0x40, tmo, "EMPTY")
            s.pcm_stop(rate)
    s.case("SWEEP")
    for d in range(0, 190, 10):
        s.note(f"sweep {d}")
        s.pcm_stop(6)
        s.out(0xA46A, L.F16ST)
        s.op("cli")
        s.wait(0xA466, 0x01, 0x00, 1000, "LOW")
        s.wait(0xA466, 0x01, 0x01, 1000, "RISE")
        if d:
            s.delay(d)
        s.pcm_start(6)
        s.op("sti")
        s.wait(0xA466, 0x40, 0x40, 4000000, "EMPTY")
        s.pcm_stop(6)
    s.case("THR")
    for rate in (7, 6):
        for t in range(4):
            s.note(f"thr r{rate} {t}")
            s.pcm_stop(rate)
            s.out(0xA468, 0x20 | rate)
            s.out(0xA46A, 0x00)
            s.out(0xA468, rate)
            s.out(0xA46A, L.F8L)
            s.op("pcmw", 127, "0x00")
            s.inp(0xA466)
            s.inp(0xA468)
            s.op("cli")
            s.out(0xA468, 0xA0 | rate)
            s.op("trace", 1500, L.h(0xA468), L.h(0xA466))
            s.op("sti")
            s.out(0xA468, rate)
            s.pcm_stop(rate)
    s.pcm_stop(0)
    return s


def analyse(ctx):
    import re
    import numpy as np
    for cid, name, _ in ctx.cases:
        evs = ctx.case_events(cid)
        if name == "FILLF":
            cur, rows = None, {}
            for e in evs:
                if e.op == "note" and e.rest.startswith("fillf"):
                    cur = tuple(e.rest.split()[1:3])
                    rows[cur] = []
                elif e.op == "in" and cur:
                    rows[cur].append(int(e.rest.split()[1][1:], 16))
            per = {}
            for (v, t), st in rows.items():
                n = next((i + 1 for i, x in enumerate(st) if not x & 0x40), None)
                per.setdefault(v, []).append(n)
            for v in sorted(per):
                ctx.p(f"PCMST FILLF a46a={v} first_not_empty_n={','.join(str(n) for n in per[v])}")
        elif name.startswith("ES_") or name == "SWEEP":
            waits = [e for e in evs if e.op == "wait" and e.rest.split()[-1] == "EMPTY"]
            pre = [int(e.rest.split()[1][1:], 16) for e in evs if e.op == "in"]
            ticks = [int(e.kv["ticks"]) for e in waits]
            tmo = sum(1 for e in waits if "TIMEOUT" in e.rest)
            m = re.match(r"ES_(..)_R(\d)_N(\d)", name)
            rate = int(m.group(2)) if m else 6
            fmt = int(m.group(1), 16) if m else 0xB0
            bpf = L.FMT_BPF[(fmt >> 4) & 7]
            wrap_ticks = 65536 / bpf / L.PCM_RATES[rate] * 307200
            wraps = [i for i, t in enumerate(ticks) if t > wrap_ticks * 0.5]
            ctx.p(f"PCMST {name} trials={len(ticks)} ticks={','.join(map(str, ticks))} timeouts={tmo} "
                  f"wraps={len(wraps)} (a wrap: ~{wrap_ticks:.0f} ticks)"
                  + (f" bit0_before={''.join(str(p & 1) for p in pre)} bit0_of_wraps="
                     f"{''.join(str(pre[i] & 1) for i in wraps if i < len(pre))}" if pre else ""))
            if name == "SWEEP":
                ds = [int(e.rest.split()[1]) for e in evs if e.op == "note" and e.rest.startswith("sweep")]
                ctx.p("PCMST SWEEP d_us:wrap " + " ".join(f"{d}:{'W' if t > wrap_ticks * 0.5 else '-'}"
                                                         for d, t in zip(ds, ticks)))
        elif name == "THR":
            for e in evs:
                if e.op != "trace":
                    continue
                m = re.search(r"rounds=(\d+) ticks=(\d+) .*\| A468 (.*) \| A466 (.*)$", e.rest)
                if not m:
                    continue
                n, ticks = int(m.group(1)), int(m.group(2))
                usr = ticks / 0.3072 / n
                a468 = [(int(i), int(v, 16)) for i, v in (t.split(":") for t in m.group(3).split())]
                a466 = [(int(i), int(v, 16)) for i, v in (t.split(":") for t in m.group(4).split())]
                b4 = next((i for i, v in a468 if v & 0x10), None)
                e0 = next((i for (i, v), (_, pv) in zip(a466[1:], a466) if (v & 1) != (pv & 1)), None)
                ctx.p(f"PCMST THR us_per_round={usr:.2f} bit4_at_us={'-' if b4 is None else f'{b4 * usr:.1f}'} "
                      f"first_bit0_edge_us={'-' if e0 is None else f'{e0 * usr:.1f}'} a468={m.group(3)}")
    if ctx.x is None:
        return
    # ODD: the level steps around each start, as runs of a steady level (fraction of full scale) and length
    for e in ctx.events("note"):
        if not e.rest.startswith("start "):
            continue
        tag = e.rest[6:]
        cid = max((c for c, _, t in ctx.cases if t <= e.t), default=None)
        x = ctx.seg(e.t - 8000, e.t + 20000, cid).mean(axis=1)
        if len(x) < 100:
            continue
        span = float(np.max(x) - np.min(x))
        if span < 1e-3:
            ctx.p(f"PCMST ODD {tag.replace(' ', '_')} flat")
            continue
        edges = [0] + [i for i in range(1, len(x)) if abs(x[i] - x[i - 1]) > 0.15 * span] + [len(x)]
        steps = []
        for a, b in zip(edges, edges[1:]):
            if b - a < 1:
                continue
            lv = float(np.median(x[a:b]))
            us = (b - a) / ctx.fs * 1e6
            if steps and abs(steps[-1][0] - lv) < 0.1 * span:
                steps[-1][1] += us
            else:
                steps.append([lv, us])
        ctx.p(f"PCMST ODD {tag.replace(' ', '_')} steps=" + ",".join(f"{lv:+.2f}:{us:.0f}" for lv, us in steps[:12]))
