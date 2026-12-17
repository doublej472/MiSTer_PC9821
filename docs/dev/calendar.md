# Calendar (uPD4990A at port 0x20, tick at 0x128): the Xe10 captures

How the clock chip and its interval interrupt behave on the Xe10, and what
`src/pc9821/rtc/pc9821_calendar.sv` must keep. Capture names are files in `docs/probes/`. An ARTIC
tick is one count of the machine's 307.2 kHz counter, 3.26 us.

## Tick: rates, line shape, free-running chain

The calendar raises IRQ15 at a rate set by port 0x128.

| 0x128 | effect |
|---|---|
| bits 1:0 = 0, 1, 3 | 64, 32, 16 Hz |
| bits 1:0 = 2 | tick off, no tick flag |
| bit 7 | 1 = interrupt enabled; 0 = no interrupt, but the tick flag still sets |
| bit 4, read | tick flag, cleared by a read |

**One request per tick, whether or not 0x128 is read** (`XE10T-XE10-AUDIT.TXT` CAL rows). The request
falls by itself before the next tick. A read does not lower it, although NP2kai and undoc98 say so.

**Line shape.** The line is high except for one short low pulse per period
(`KIT2-XE10-AUDIT2.TXT:27-41`). The capture reads the pulse as 1-2 ARTIC ticks (3.3-6.5 us), and the
core uses 5 us. That width is the sampler's floor, so the real pulse may be shorter
(`todo/capture-pending/calendar-cdo-pulse.md`). A line that has had no enabled tick is low
(the first window, `cfg=FF mode=N first=0`).

**The tick is free-running.** A write to 0x128 does not restart it. The first fall after a write comes
inside one period, at a different phase each time (`KIT2-XE10-AUDIT2.TXT:31-41`,
`tb_pc9821_calendar_tick_phase`).

Not measured:

- The line is held low while bit 7 is clear or the rate is 2. This is inferred from no interrupt
  coming (`todo/capture-pending/irq15-line-masked.md`).
- The three rates are taps of one divider chain, so their relative phase is the model's.

## TIMESET load folds and the set restarting the second

The chip refuses nothing. A digit past its counter's end is folded at once, before any second ticks.
The rows are `XE10Z-XE10.TXT:234-247`; NP2kai's TIMESET loads nothing, and the capture outranks it.

| sent | reads back | row |
|---|---|---|
| second 5A | 00, and the minute 30 becomes 31 | `:235` |
| second 3F | 40 | `:236` |
| minute 60 | 00, hour not carried | `:237` |
| hour 24 | 00, day not carried | `:238` |
| day 32, day 00 | as sent | `:239`, `:240` |
| day 2A | 20, tens not carried | `:243` |
| month D | 1; month 0 stays as sent | `:244`, `:245` |
| year A0 | 00 | `:246` |
| weekday 7 | 0 | `:247` |

The rule the core applies:

- Seconds ripple. A units digit past 9 clears and carries into the tens; tens past 5 clear and carry
  into the minute.
- Every other field clears without a carry: units A..F, minute tens 6..F, hour 24 and up, weekday 7
  and up, year tens A..F. Month 13 and up becomes 1. Day tens are kept.
- A day at or past its month's length rolls to 01 at the next midnight (`:239`, `:241`).

Each fold is seen at one or two values only and inferred for the rest
(`todo/capture-pending/upd4990a-time-set.md`).

**A set restarts the second.** All 28 reads taken 1.1 s apart after a set moved exactly one second
(`XE10Z-XE10.TXT:234-247`). A divider left running sometimes steps two. This is inferred from those
reads, not measured directly.
