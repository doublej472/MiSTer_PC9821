"""PCMREC: the -86's record mode (0xA468 bit 6) and 0xA66E (todo/audio/pcm86-record-mute.md, its stage PCMREC).

undoc98 io_sound.txt: 0xA468 bit 6 = 1 records, 0xA466 bit 5 is the overflow while recording, 0xA66E bit 0 = 1
mutes the output. MAME pc9801_86.cpp stops playback in record mode (:471) and mutes only the PCM with 0xA66E bit 0,
which reads back (:339-346). NP2kai models neither. Nothing is plugged into the line in: the input is silence.

  IDLE   0xA468 <- 00, 08, 00; 0xA466, 0xA468, 0xA46C read eight times (step 1).
  REC7, REC2, REC0  stopped and reset, 0xA468 <- E0|rate (start, record, interrupt enable), 0xA46A <- 3F (the
         threshold, 8192 bytes, under bit 5); for 1 s 0xA466, 0xA468 and the slave 8259's IRR (0x08 after OCW3
         0A; bit 4 is IRQ12, masked) every 1 ms, logged as changes; then 0xA46C read 64 times (step 2).
  OVF    rate 7, record without the interrupt (0xA468 <- C7), 0xA46C not read for 4.5 s (65536 bytes of 16-bit
         stereo take 4.0 s): 0xA466 and 0xA468 every 50 ms; then 0xA46C 16 times (step 3).
  TOGGLE a 1000 Hz sine at -12 dBFS, B0, rate 2, A4: at 0.7 s 0xA468 <- C2 (record set) for 100 ms with the feed
         off, then 82 again; 0xA466 read through it (step 4).
  A66E   0xA66E read four times; then 00, 01, 02, FF, 00 written, each read four times 1 ms apart and held 0.6 s
         (the last 1.0 s), while the PCM (689 Hz, -6 dBFS, B0, rate 0, A4) and FM channel 1 (440.1 Hz, TL 10)
         play: which source goes silent, the read-back, the unmute ramp (step 5).
"""
import snd86lib as L

ROW = "PCMREC"
TITLE = "86-PCM record mode (0xA468 bit 6): flags, IRR, 0xA46C, overflow, a toggle in playback; 0xA66E"
RECORD = True
MIN_ATT = 4
SECONDS = 45


def build():
    s = L.Script(TITLE)
    s.silence()
    s.op("onto", "cont")
    s.case("IDLE")
    for v in (0x00, 0x08, 0x00):
        s.out(0xA468, v)
    for _ in range(8):
        for p in (0xA466, 0xA468, 0xA46C):
            s.inp(p)
    for rate in (7, 2, 0):
        s.case(f"REC{rate}")
        s.out(0x08, 0x0A)               # OCW3: 0x08 reads the IRR (Linux arch/x86/kernel/i8259.c:143 "back to the IRR register")
        s.pcm_stop(rate)
        s.out(0xA46A, L.F16ST)
        s.out(0xA468, 0xE0 | rate)
        s.out(0xA46A, 0x3F)
        s.op("watch", 1000, 1000, L.h(0xA466), L.h(0xA468), L.h(0x08))
        for _ in range(64):
            s.inp(0xA46C)
        s.out(0xA468, rate)
        s.pcm_stop(rate)
    s.case("OVF")
    s.pcm_stop(7)
    s.out(0xA46A, L.F16ST)
    s.out(0xA468, 0xC7)
    s.op("watch", 50000, 90, L.h(0xA466), L.h(0xA468))
    for _ in range(16):
        s.inp(0xA46C)
    s.inp(0xA466)
    s.pcm_stop(7)
    s.inp(0xA466)
    s.case("TOGGLE")
    s.pcm_setup(L.F16ST, 2, 4)
    s.pcm_sine(1000, -12, 2000, L.F16ST, 2)
    s.op("pcmfill")
    s.row("TOGGLE_A")
    s.op("anchor")
    s.pcm_start(2)
    s.op("at", 700000)
    s.endrow("TOGGLE_A")
    s.op("feed", "off")
    s.note("record on")
    s.out(0xA468, 0xC2)
    s.op("watch", 5000, 20, L.h(0xA466), L.h(0xA468))
    s.out(0xA468, 0x82)
    s.note("record off")
    s.op("feed", "on")
    s.row("TOGGLE_C")
    s.op("pcmdrain", 3000000)
    s.endrow("TOGGLE_C")
    s.pcm_stop(2)
    s.op("pcmsrc", "none")
    s.case("A66E")
    for _ in range(4):
        s.inp(0xA66E)
    s.fm_voice(0, 1040, 4, tl=(0x10, 0x7F, 0x7F, 0x7F))
    s.key(0, 0x1)
    s.pcm_setup(L.F16ST, 0, 4)
    s.pcm_sine(44100 / 64, -6, 5200, L.F16ST, 0)
    s.op("pcmfill")
    s.op("anchor")
    s.pcm_start(0)
    s.op("at", 300000)
    t = 300
    for v, hold in ((0x00, 600), (0x01, 600), (0x02, 600), (0xFF, 600), (0x00, 1000)):
        s.note(f"a66e {v:02X}")
        s.row(f"A66E_{v:02X}_{t}")
        s.out(0xA66E, v)
        for _ in range(4):
            s.inp(0xA66E)
            s.delay(1000)
        t += hold
        s.op("at", t * 1000)
        s.endrow(f"A66E_{v:02X}_{t - hold}")
    s.op("pcmdrain", 3000000)
    s.keyoff(0)
    s.pcm_stop(0)
    s.op("pcmsrc", "none")
    s.out(0xA66E, 0x00)
    return s


def _condense(rest):
    """a watch line with 0xA466 bit 0 (the sample clock) masked and repeats dropped"""
    parts = rest.split(" | ")
    out = [parts[0]]
    for p in parts[1:]:
        f = p.split()
        port, ch = f[0], [x.split(":") for x in f[1:]]
        mask = 0xFE if port == "A466" else 0xFF
        keep, last = [], None
        for t, v in ch:
            m = int(v, 16) & mask
            if m != last:
                keep.append(f"{t}:{m:02X}")
                last = m
        out.append(f"{port}{'&FE' if mask == 0xFE else ''} " + " ".join(keep) + f" ({len(ch)} changes)")
    return " | ".join(out)


def analyse(ctx):
    import snd86_audio as A
    for cid, name, _ in ctx.cases:
        evs = ctx.case_events(cid)
        ins = [(e.rest.split()[0], e.rest.split()[1][1:]) for e in evs if e.op == "in"]
        if name == "IDLE":
            ctx.p("PCMREC IDLE " + " ".join(f"{p[1:]}={v}" for p, v in ins))
        for e in evs:
            if e.op == "watch":
                ctx.p(f"PCMREC {name} watch {_condense(e.rest)}")
        if name.startswith("REC") or name == "OVF":
            a46c = [v for p, v in ins if p == "A46C"]
            ctx.p(f"PCMREC {name} a46c={''.join(a46c)} other_reads={','.join(f'{p}={v}' for p, v in ins if p != 'A46C')}")
        if name == "A66E":
            ctx.p("PCMREC A66E reads " + ",".join(v for _, v in ins))
    if ctx.x is None:
        return
    for nm, cid, t0, t1 in ctx.rows:
        x = ctx.seg(t0 + 30000, t1 - 30000, cid)
        if len(x) < 2048:
            continue
        m = x.mean(axis=1)
        if nm.startswith("A66E"):
            _, p = A.tone(m, ctx.fs, 44100 / 64)
            _, f = A.tone(m, ctx.fs, L.fm_hz(1040, 4))
            n = int(0.05 * ctx.fs)
            ramp = [A.tone(m[i:i + n], ctx.fs, 44100 / 64)[1] for i in range(0, min(len(m), 10 * n) - n + 1, n)]
            ctx.p(f"PCMREC {nm} pcm={p:.2f} fm={f:.2f} pcm_50ms_steps={','.join(f'{v:.1f}' for v in ramp)}")
        else:
            _, lv = A.tone(m, ctx.fs, 1000.0)
            ctx.p(f"PCMREC {nm} tone={lv:.2f}")
    sp = ctx.row_span("TOGGLE_A")
    if sp:
        cid, t0, t1 = sp
        x = ctx.seg(t1 - 50000, t1 + 300000, cid).mean(axis=1)
        e = A.envelope(x, ctx.fs, 1000.0, 2.0)
        n = int(0.01 * ctx.fs)
        ctx.p("PCMREC TOGGLE env_10ms_dbfs=" + ",".join(f"{20 * __import__('math').log10(max(float(e[i:i + n].mean()), 1e-9)):.0f}"
                                                         for i in range(0, len(e) - n, n)))
