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
(`KIT2-XE10-AUDIT2.TXT:27-41`). A line that has had no enabled tick is low
(the first window, `cfg=FF mode=N first=0`).

**Pulse width: 1889 ns.** The CALW rows (`KIT13-XE10-AUDIT2.TXT:31-49`) sample the masked IRR 131072
times in 38040 ARTIC ticks, 944.7 ns a sample, and every one of the 18 pulses is exactly two samples low.
A pulse of w samples gives floor(w) or floor(w)+1 low samples at a random phase, so 18 of 18 at two puts
w within 2 +- 0.15 (95%): 1748-2031 ns. The core uses 2 x 944.7 ns, in ns, and
`tb_pc9821_calendar_xe10` holds it to that band.

**The tick is free-running.** A write to 0x128 does not restart it. The first fall after a write comes
inside one period, at a different phase each time (`KIT2-XE10-AUDIT2.TXT:31-41`,
`tb_pc9821_calendar_tick_phase`). Clearing bit 7 and setting it again loses no fall either
(`XAUTO2-XE10-IRQS.TXT:50-60`).

**Bit 7 clear or rate 2 leaves the line high.** After a fall, `0x128 <- 00`, `01`, `03` or `02` keeps the line
high with no edge for 100 ms (`KIT14-XE10-CALC.TXT` C rows, `l0=1 nr=0 nf=0`). Setting bit 7 again brings the
next fall on a 1/64 s step of the running chain: every 32 Hz and 16 Hz first fall lands a whole number of 4800-tick
periods after the 64 Hz one (`w2f=` 2882, 427, 5228, 12484).

A clear and rewrite back to back 0-7.5 ms after a fall does the same: the write-to-fall time plus the offset is
4800 ticks at rate 1 and 14400 at rate 3 (`KIT15-XE10-CALC2.TXT:27`, `:29`; `tb_pc9821_calendar_tick_phase`). A row
that follows another rate lands where that rate's chain phase left it, a whole number of 4800-tick periods away
(`XAUTO2-XE10-IRQS.TXT:50-60` 9598, `KIT14-XE10-CALC.TXT` CALPH 19200). The write comes about 10 us after the fall,
not inside the 1.9 us low pulse.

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

Kit 14's /CALS2 measures every field (`KIT14-XE10-CALS2.TXT`, 91 sets). The rule the core applies:

- A units digit with bits 3 and 1 set (A, B, E, F) clears. C and D load, and a units digit counts on until
  bits 3 and 1 are both set, so 1C counts to 1D and then 20.
- Seconds carry the cleared units into the tens. Seconds and minute tens keep three bits, and 6 or 7 clears;
  the seconds carry that into the minute, keeping their units (65 reads 05, minute 30 becomes 31).
- Other fields carry nothing. Hour tens keep two bits; tens 2 or 3 with units bit 2 set clears the hour
  (24-27, 2C-2F, 34-37, 3C-3F read 00; 28, 29, 30-33, 38, 39 load).
- A day units digit with bits 3 and 1 set keeps bit 0 (1B reads 11, 1E reads 10). Day tens are kept.
- Month D and F read 1; month 0 and E load. The weekday keeps three bits, and 7 clears.
- Both year digits clear at bits 3 and 1 (A0, B0, E0, F0 read 00; C0, D0 load).
- A day at or past its month's length rolls to 01 at the next midnight (`:239`, `:241`).

**A set of any length loads the shift register.** In the serial command mode DATA passes the 4-bit command
register before it enters the 48-bit shift register (MAME `upd1990a.cpp` `clk_w`), and TIME SET loads the shift
register whatever the bit count, with the folds above. A 48-bit set's opcode clocks push its last four bits in. A
40-bit set lands one byte up, the SHIFT opcode's 1 in the seconds' tens and the register's previous bits 47:44 in
their units: 30 45 12 15 63 reads 10 30 05 12 15 63 after a read (`LNX-XE10-CAL40.TXT` S40 cases), 11 after BASE
and 19 after a top byte of 98 (`KIT15-XE10-CALS3.TXT:28-32`). A 1-bit set after BASE shifts the register by five
(`LNX-XE10-CAL40.TXT` S1 cases: 00 00 00 08 85 88 for a 1, 08 in the year for a 0).

**A set restarts the second but not its 64 Hz stage.** The second is 64 periods of a 64 Hz stage. A set clears
the count of periods and leaves the stage running, so the first second after a set is short by the stage's phase
at the set, under 1/64 s (4800 ARTIC ticks). All 28 reads taken 1.1 s apart after a set moved exactly one second
(`XE10Z-XE10.TXT:234-247`). Kit 14's TICK row times the first second after six sets: five take 306953-307061
ARTIC ticks and one 302758 (`KIT14-XE10-CALS2.TXT`). Kit 15's TICK16 sets a whole number of 1/16 s after a
seconds change, so at the same phase of the stage, and every first second is 306994-307123 ticks
(`KIT15-XE10-CALS3.TXT:38`).

**DATA OUT in REGISTER HOLD is a 1 Hz wave** (port 0x33 bit 0, `D3-XE10-CALH.TXT:32-36`). It is low for the first
half of each second and rises half a second after the seconds change: 153504 ticks after a change seen with no set
(CDN). After a TIME SET the first rise comes 149551 and 151143 ticks after the set (CDS, CDW; `KIT15-XE10-CALS3.TXT`
CDAT 149447), half a second less the 64 Hz stage's phase, then an edge every 153632-153636 ticks. No capture samples
DATA OUT in TIME READ; the core puts the same wave there, as MAME does (`upd1990a.cpp` MODE_TIME_READ), and 0
outside a shift in the other modes (`tb_pc9821_calendar_cdat_hold`).

**Serial opcodes 4-B move IRQ15.** With 0x128 = 80, opcodes 5, 6 and 7 raise the sampled falls in 100 ms from 6 to
26, 197 and 396 (256, 2048 and 4096 Hz, undersampled), and 8-B stop them (`KIT14-XE10-CALS2.TXT` OP rows): the
line follows the chip's TP output. The core keeps 64 Hz for every opcode
(`todo/interrupts/upd4990a-tp-opcodes.md`).
