"""SSGSEL: does a 0x18C select leave the SSG's own register select alone?

On the die only a base-bank select changes the SSG's select (YM2608-LLE fmopna_impl.c:301 `chip->ssg_write0 =
writeaddr && !chip->input.a1;`), so after 0x188 <- R, 0x18C <- X, a 0x18A write still reaches SSG register R.
The Xe10 takes the write in every case (docs/probes/LNX-XE10-SND-SSGSEL-decode.txt), and so does the core.
Silent: the SSG volumes stay 0 and register 7 at 3F; the registers used are tone and envelope periods.

Per case, registers 00-0D are read before and after, so a write that lands elsewhere shows too:
  BASE    0x188 <- R, 0x18A <- A5 (the control: every model takes it)
  EXT30   0x188 <- R, 0x18C <- 30, 0x18A <- A5 (the todo's sequence)
  EXT05   0x188 <- R, 0x18C <- 05, 0x18A <- A5 (an extended select inside the SSG range)
  EXTD    0x188 <- R, 0x18C <- 30, 0x18E <- 00, 0x18A <- A5 (an extended data write between)
  CLOSED  EXT30 with 0xA460 bit 0 clear (the board drops 0x18C writes, docs/dev/pc9821-port-status.md)
for R = 0B (envelope period, fine) and 02 (channel B tone period, fine). Each register is set to 5A first.
"""
import snd86lib as L

ROW = "SSGSEL"
TITLE = "an extended select (0x18C) between an SSG select and its 0x18A data write"
RECORD = False
MIN_ATT = 15
SECONDS = 5
SEQ = {
    "BASE": [],
    "EXT30": [("out", 0x18C, 0x30)],
    "EXT05": [("out", 0x18C, 0x05)],
    "EXTD": [("out", 0x18C, 0x30), ("busy",), ("out", 0x18E, 0x00)],
    "CLOSED": [("out", 0x18C, 0x30)],
}


def build():
    s = L.Script(TITLE, record=False)
    s.ssg_off()
    for r in (0x0B, 0x02):
        for name, seq in SEQ.items():
            s.case(f"{name}_{r:02X}")
            s.out(0xA460, 0x00 if name == "CLOSED" else 0x01)
            s.opn(r, 0x5A)
            for k in range(14):
                s.opnr(k)
            s.busywait()
            s.out(0x188, r)
            for st in seq:
                if st[0] == "busy":
                    s.busywait()
                else:
                    s.out(st[1], st[2])
            s.busywait()
            s.out(0x18A, 0xA5)
            s.busywait()
            for k in range(14):
                s.opnr(k)
            s.out(0xA460, 0x01)
    return s


def analyse(ctx):
    for cid, name, _ in ctx.cases:
        rd = [(int(e.rest.split()[0], 16), e.rest.split()[1][1:]) for e in ctx.case_events(cid, "opnr")]
        before, after = dict(rd[:14]), dict(rd[14:28])
        reg = int(name.split("_")[1], 16)
        moved = [f"{k:02X}:{before[k]}->{after[k]}" for k in range(14) if before.get(k) != after.get(k)]
        v = after.get(reg)
        verdict = "reached" if v == "A5" else "dropped" if v == "5A" else "other"
        ctx.p(f"SSGSEL {name} r{reg:02X}={v} {verdict} changed={','.join(moved) or 'none'}")
