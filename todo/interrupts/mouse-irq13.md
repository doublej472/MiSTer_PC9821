# Bus-mouse IRQ13: the line is a level with short dips, on a free-running timer.

- Status: **VERIFIED (HW)**
- Theme: interrupts

`pc9821_mouse.sv` raises a one-cycle pulse per tick of its own timer while the interrupt is enabled, restarts
the timer when the enable rises, and takes the rate from 0xBFDB, after NP2kai and MAME. Every mouse driver in the
game list (QMOUSE, MOUSE.COM) paces on IRQ13.

**Measured** (`XE16P /MOUSEI`, IRQ13 masked, IF = 0, slave IRR bit 5 sampled with ARTIC times):

- The rate matches: rising edges 2558-2560 ARTIC ticks apart at 0xBFDB = 0 (120 Hz,
  `docs/probes/D3-XE10-MOUI.TXT:33`), 5120 at 1, 10240 at 2, 20480 at 3 (`:35`, `:39`, `:43`).
- The line is a level, not a pulse: it is high (`l0=20`) and falls for 2 ticks (6.5 us) at each tick, then rises
  again (`e=2000,2002,4560,4562`, `:33`). Edge-triggered, the IRR re-latches on each rise.
- The timer free-runs: the first rise after the enable comes at a random phase (1074, 2000, 5107, 5611 ticks,
  `:31`-`:37`), and the line stays high across a 20 ms disable (`l0=20`).
- A 0x7FD9 read does not clear the request (`X MOUSEI RD a=B0 pa=E1 b=B0 c=B0`, `:47`).

The core gives one rise and then a latched IRR with no edges (`docs/probes/core/D3-CORE-rc17-s5-MOUI.TXT:27`,
`X MOUSEI R0 l0=00 n=1 e=2558`). The model the rows
ask for: a free-running timer from reset at the 0xBFDB rate; while enabled, at each tick the line drops for
`SYS_CLOCK_HZ * 2 / 307200` clocks and returns high; low out of reset; the slave's `WD_MASK` gains bit 5. Not done
in this lane: `tb_pc9821_mouse` section 6 and `tb_pc9821_mouse_system` assert the pulse model and need rewriting.
Still unmeasured: the level before the first enable after power-up (the first row starts with `l0=00`), and
whether INT# set drops the line.

**Xe10 test:** `XE16P /MOUSEI` (`tools/hwprobe/xe10t/sec_k16p.inc`, rows `R0`-`R3` and `RD`): IRQ13 masked, IF = 0; for each 0xBFDB value, sample slave
IRR bit 5 for 100 ms after the enable write (rises, falls, ARTIC times); then read 0x7FD9 with a request
pending and read the IRR again.

**Done when:** `pc9821_mouse` follows the rows above, with a fail-first bench that asserts the rate, the dip
length, the free-running phase and the read that leaves the request; and a row settles the INT#-set level.
