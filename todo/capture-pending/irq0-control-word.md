# IRQ0 and a channel-0 control word with the request pending.

- Status: **WORK**
- Theme: capture-pending

The core drops a latched IRQ0 at every fall of PIT OUT0, masked or not (`docs/probes/IRQWD.TXT`;
`docs/probes/XE10T-XE10-AUDIT.TXT:147`, `IRQ0WD_U first=1 samples=98048 ones=49125 rises=30 falls=30`). NP2kai
clears the request on any channel-0 write to 0x77, a latch included (`io/pit.c:470-471`), and on a completed
count load (:378). Might and Magic III depends on this: its tick writes `out 77h,20h / out 71h,80h`, and a
request left pending loops it (`tb_pc9821_pit_irq_reprogram`).

Kit 13 (`XE10S /PITX`, row IRQ0CW, IMR bit 0 clear, IF = 0) measures it, and the core's run gives the same row
(`docs/probes/KIT13-XE10-PITX.TXT:44`, `X PITX IRQ0CW pre=01 a=00 b=00 c=01 dpre=01 d=01`;
`docs/probes/core/KIT13-CORE-9511e55a0-s3-PITX.TXT:44`):

- **A** = 0: in mode 3 with the request pending, control 30h (OUT falls) clears it.
- **B** = 0 after the count 1000h; **C** = 1 at its terminal count.
- **D** = 1: with OUT high, control 36h (no fall) leaves it pending, unlike NP2kai.

No kit 14 row is needed.

**Done when:** `tb_pc9821_pit_irq_reprogram` asserts A-D with these values and cites the row.
