"""BUSYBITS: bits 6-2 of a 0x188 read after the -86 answers FF, and BUSY over a window after a data write
(todo/audio/opna-busy-write-loss.md, its open point 4; point 2, the first read after power-on, is ASFOUND; point 3,
the handler status, needs an interrupt handler and is left to todo/audio/ym2608-read-map.md). Silent.

Bits 6-2 of 0x188 are those of the last byte read through 0x18A/0x18C/0x18E (docs/dev/pc9821-port-status.md).

  FFR  extension closed (0xA460 <- 00). For each select S of 00 07 0E 0F 10 11 18 22 29 30 B4 FF: first a known
       byte, SSG register 0B written A5 (or 5A, alternating) and read through 0x18A, then 0x188 twice (bits 6-2
       = 24 or 58 when they follow it); then 0x188 <- S, 0x18A read, 0x188 twice. The second pair shows whether
       the S read's byte (FF: 7C) replaced the known one.
  FFO  the same with the extension open (0xA460 <- 01).
  EXR  extension open: the known byte, then 0x18C <- S for S of 00 01 08 0E 10 29, 0x18E read, 0x188 and 0x18C
       read twice each.
  BSY  BUSY after one data write: interrupts off, 0x188 <- 30 (FM channel 1 slot 1 DT/MUL, TL 7F: silent),
       0x18A <- v, then 0x188 read 400 times back to back with the ARTIC around them; 16 trials. Then 16 where the
       next data write follows the first clear read (B2B) and the reads run after it; 8 after an address write
       alone. The log keeps each change of 0x188 with its read index; the ARTIC span gives the time per read.
  L3   extension open, 0x100 = 00: 0x108 <- W, then three 0x18E reads of select 08, for W = 5A, 00, FF (the die
       answers from one latch that a 0x108 write loads, YM2608-LLE fmopna_impl.c:4011-4022).
  MSK  0x18C read twice after 0x110 <- 1C (EOS, BRDY and ZERO masked), then after 0x110 <- 00.

The set-up fixes the state the rows read: the ADPCM-B unit reset and idle (0x100 <- 01, 00), its flags reset and
unmasked (0x110 <- 80, 00: BRDY then reads set at idle), and 0x108 <- FF.
"""
import snd86lib as L

ROW = "BUSYBITS"
TITLE = "0x188 bits 6-2 after FF reads with the extension closed and open; BUSY over 400 reads after a data write"
RECORD = False
MIN_ATT = 15
SECONDS = 8
SELS = (0x00, 0x07, 0x0E, 0x0F, 0x10, 0x11, 0x18, 0x22, 0x29, 0x30, 0xB4, 0xFF)
XSELS = (0x00, 0x01, 0x08, 0x0E, 0x10, 0x29)


def known(s, k):
    v = 0xA5 if k % 2 == 0 else 0x5A
    s.opn(0x0B, v)
    s.busywait()
    s.out(0x188, 0x0B)
    s.inp(0x18A)
    s.inp(0x188)
    s.inp(0x188)


def build():
    s = L.Script(TITLE, record=False)
    s.ssg_off()
    s.fm_voice(0, 1040, 4, tl=(0x7F, 0x7F, 0x7F, 0x7F))
    s.out(0xA460, 0x01)
    for r, v in ((0x00, 0x01), (0x00, 0x00), (0x10, 0x80), (0x10, 0x00), (0x08, 0xFF)):
        s.opx(r, v)
    for tag, ext in (("FFR", 0x00), ("FFO", 0x01)):
        s.case(tag)
        s.out(0xA460, ext)
        for k, sel in enumerate(SELS):
            s.note(f"sel {sel:02X}")
            known(s, k)
            s.busywait()
            s.out(0x188, sel)
            s.inp(0x18A)
            s.inp(0x188)
            s.inp(0x188)
    s.out(0xA460, 0x01)
    s.case("EXR")
    for k, sel in enumerate(XSELS):
        s.note(f"xsel {sel:02X}")
        known(s, k)
        s.busywait()
        s.out(0x18C, sel)
        s.inp(0x18E)
        for _ in range(2):
            s.inp(0x188)
            s.inp(0x18C)
    s.case("BSY")
    for k in range(16):
        s.note(f"bsy {k}")
        s.busywait()
        s.op("cli")
        s.out(0x188, 0x30)
        s.out(0x18A, k & 0x0F)
        s.op("trace", 400, L.h(0x188))
        s.op("sti")
    s.case("B2B")
    for k in range(16):
        s.note(f"b2b {k}")
        s.busywait()
        s.op("cli")
        s.out(0x188, 0x30)
        s.out(0x18A, k & 0x0F)
        s.wait(0x188, 0x80, 0x00, 2000, "first-clear")
        s.out(0x18A, (k + 1) & 0x0F)
        s.op("trace", 400, L.h(0x188))
        s.op("sti")
    s.case("ADDR")
    for k in range(8):
        s.note(f"addr {k}")
        s.busywait()
        s.op("cli")
        s.out(0x188, 0x30)
        s.op("trace", 100, L.h(0x188))
        s.op("sti")
    s.case("L3")
    for v in (0x5A, 0x00, 0xFF):
        s.note(f"w {v:02X}")
        s.opx(0x08, v)
        s.busywait()
        s.out(0x18C, 0x08)
        for _ in range(3):
            s.inp(0x18E)
    s.case("MSK")
    for v in (0x1C, 0x00):
        s.note(f"m {v:02X}")
        s.opx(0x10, v)
        s.busywait()
        s.inp(0x18C)
        s.inp(0x18C)
    return s


def analyse(ctx):
    import re
    for cid, name, _ in ctx.cases:
        evs = ctx.case_events(cid)
        if name in ("FFR", "FFO", "EXR"):
            cur, vals = None, []
            for e in evs:
                if e.op == "note" and (e.rest.startswith("sel ") or e.rest.startswith("xsel ")):
                    if cur:
                        _emit(ctx, name, cur, vals)
                    cur, vals = e.rest.split()[1], []
                elif e.op == "in" and cur:
                    vals.append((e.rest.split()[0], e.rest.split()[1][1:]))
            if cur:
                _emit(ctx, name, cur, vals)
        elif name in ("L3", "MSK"):
            cur, vals = None, []
            for e in list(evs) + [None]:
                if e is None or (e.op == "note" and e.rest[:2] in ("w ", "m ")):
                    if cur:
                        key, port = ("w", "18E") if name == "L3" else ("m", "18C")
                        ctx.p(f"BUSYBITS {name} {key}={cur} {port}={','.join(vals)}")
                    if e is not None:
                        cur, vals = e.rest.split()[1], []
                elif e.op == "in" and cur:
                    vals.append(e.rest.split()[1][1:])
        elif name in ("BSY", "B2B", "ADDR"):
            spans, nus = [], []
            for e in evs:
                if e.op != "trace":
                    continue
                m = re.search(r"rounds=(\d+) ticks=(\d+) ns=(\d+) \| 0188 (.*)$", e.rest)
                if not m:
                    continue
                n, ticks = int(m.group(1)), int(m.group(2))
                us_per = ticks / 0.3072 / n
                ch = [(int(i), int(v, 16)) for i, v in (t.split(":") for t in m.group(4).split())]
                busy = []
                for (i, v), nxt in zip(ch, ch[1:] + [(n, None)]):
                    if v & 0x80:
                        busy.append((round(i * us_per, 1), round(nxt[0] * us_per, 1)))
                nus.append(us_per)
                spans.append(busy)
                ctx.p(f"BUSYBITS {name} us_per_read={us_per:.3f} busy_us={';'.join(f'{a}-{b}' for a, b in busy) or 'none'}"
                      f" changes={m.group(4)}")
            if spans:
                rer = sum(1 for b in spans if len(b) >= 2 or (b and b[0][0] > 2.0))
                ctx.p(f"BUSYBITS {name} SUMMARY trials={len(spans)} busy_after_a_clear_read={rer} "
                      f"us_per_read_med={sorted(nus)[len(nus) // 2]:.3f}")


def _emit(ctx, case, sel, vals):
    """the known byte's two status reads, then the selected read and its two status reads"""
    def b62(v):
        return f"{int(v, 16) & 0x7C:02X}"
    if case == "EXR" and len(vals) >= 8:
        kb, k1, k2, x, s1, e1, s2, e2 = (v for _, v in vals[:8])
        ctx.p(f"BUSYBITS EXR xsel={sel} known={kb} st={k1},{k2} b62={b62(k1)} | 18E={x} st188={s1},{s2} "
              f"b62={b62(s1)} st18C={e1},{e2} latched={'yes' if b62(s1) == f'{int(x, 16) & 0x7C:02X}' else 'no'}")
    elif len(vals) >= 6:
        kb, k1, k2, x, s1, s2 = (v for _, v in vals[:6])
        ctx.p(f"BUSYBITS {case} sel={sel} known={kb} st={k1},{k2} b62={b62(k1)} | 18A={x} st={s1},{s2} "
              f"b62={b62(s1)} latched={'yes' if b62(s1) == f'{int(x, 16) & 0x7C:02X}' and b62(s1) != b62(k1) else 'no' if b62(s1) == b62(k1) else '?'}")
