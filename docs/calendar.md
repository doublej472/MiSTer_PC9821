# Calendar (uPD4990A at port 0x20, tick at 0x128): the Xe10 captures

The evidence behind `src/pc9821/rtc/pc9821_calendar.sv`. Captures are in `docs/probes/`; ARTIC
ticks are the machine's 307.2 kHz counter.

## Tick: rates, line shape, free-running chain

**Rates and the request.** `XE10T-XE10-AUDIT.TXT` CAL rows (INT 17h counted over 0.5 s, the
handler reading 0x128 (R) or never (N)): one request per tick whether or not 0x128 is read -
0x81 R16/N16, 0x80 R32/N32, 0x83 R9/N8 - so rate 1 = 32 Hz, 0 = 64 Hz, 3 = 16 Hz, and the request
falls by itself before the next tick. 0x82 stops the tick (R0/N0, reads back 82, no tick flag).
Bit 7 clear disables the interrupt but not the tick: 0x00/0x01 deliver nothing and read back
10/11 (tick flag set). Bit 4 is the tick flag, cleared by a read: as found 91 then 81 (`CAL128
v=91`, `RESTORE P128_TICK was=91 now=81`); N rows read 91/90/93 after the window, R rows 81/80/83.

**Line shape.** `KIT2-XE10-AUDIT2.TXT:27-41`: the masked slave IRR bit 7 (follows the line,
WD_MASK) sampled for 100 ms at 0x128 = as found, 81, 80, 83, with and without a 0x128 read at
every rise, is high for 97784-97791 of 97792 samples and low for 1-2 ARTIC ticks (3.3-6.5 us)
once per period (`cfg=81 mode=N e=-5311,+5312,-14912,+14913`; 9600 ticks = 31.25 ms apart; 4800 at
80, 19200 at 83); the same with reads (`cfg=81 mode=R ones=97790`). Each row writes then reads
0x128 before sampling and the line is already high at the first sample (`first=1`). Only the
first window (the tick left off by the earlier section) started low and rose at the first tick
(`cfg=FF mode=N first=0 e=+9462`), so a line that has had no enabled tick is low. The undoc98 /
NP2kai rule that a read lowers the request (`io_cal.txt` I/O 0128h; NP2kai `upd4990_i128`
`pic_resetirq(15)`) is not the machine. The machine's backup battery was dead for the run, which
costs the calendar its time across power-off, not its running count (1 s/s in the session; the
four rates' periods agree). Inferred, not measured: with bit 7 clear or rate 2 (off) no interrupt
comes (`XE10T-XE10-AUDIT.TXT` `cfg=01 n=0`) and the line is held low.

**The tick is free-running.** /AUDIT2 takes its time origin just after each row's 0x128 write
and read (`tools/hwprobe/xe10t/sec_audit2.inc` `a2_calirr`); the first fall comes inside one
period every time, at a different phase: after <- 81 at 5311 and 8013 ARTIC ticks (period 9600),
after <- 80 at 609 and 3366 (4800), after <- 83 at 14994 and 17858 (19200)
(`KIT2-XE10-AUDIT2.TXT:31-41`: `cfg=81 mode=N e=-5311`, `mode=R e=-8013`, `cfg=80 e=-609` /
`-3366`, `cfg=83 e=-14994` / `-17858`). A restart at the write would put each a whole period out
(tb_pc9821_calendar_tick_phase). The three rates are modelled as taps of one chain (a 1/64 s
divider and two binary stages); the 1/32 s and 1/16 s alignment is not measured (the captures
never relate two rows' phases).

**Low pulse.** The core's 5 us low pulse sits within the 1-2 ARTIC ticks the machine's line stays
low (`e=-8013,+8015,-17615,+17616` for `cfg=81 mode=R`).

## TIMESET load folds and the set restarting the second

The chip loads what it is sent and refuses nothing; a digit past its counter's end is folded at
once, before any second ticks. `XE10Z-XE10.TXT:234-247` (`CAL set=... r0=... r1=... r2=...`; r0
read at once, r1/r2 about 1.1 s and 2.2 s later; wire order sec, min, hour, day,
month|weekday, year):

| set | result | row |
|---|---|---|
| sec 5A | 00, and the minute 30 -> 31 | `:235 set=5A3012156320 r0=003112156320` |
| sec 3F | 40, then 41, 42 | `:236 set=3F3012156320 r0=403012156320` |
| min 60 | 00, hour not carried | `:237 set=586012156320 r0=580012156320` |
| hour 24 | 00, day not carried | `:238 set=585924156320 r0=585900156320` |
| day 32, day 00 | loaded as sent | `:239 r0=585923326320`, `:240 r0=003012006320` |
| day 2A | 20, tens not carried | `:243 set=5859232A6320 r0=585923206320` |
| month D | 1 | `:244 set=00301215D320 r0=003012151320`; month 0 as sent (`:245`) |
| year A0 | 00 | `:246 set=0030121563A0 r0=003012156300` |
| weekday 7 | 0 | `:247 set=003012156720 r0=003012156020` |

Seconds are a ripple: a units digit past 9 clears and carries into the tens, tens past 5 clear and
carry into the minute; every other field's fold clears without a carry. Inferred from one row
each, not measured: units A..F clear (seen at A and F in the seconds, A in the day), minute tens
6..F clear (seen at 6), hour >= 24 clears (seen at 24), month >= 13 is 1 (seen at 13), weekday
>= 7 is 0 (seen at 7), year tens A..F clear (seen at A); day tens kept (item 201). Later carries
are the 1 Hz count's: a day at or past its month's length rolls to 01 (day 32 in June, `:239
r2=000000017420`; Feb 30 2020, `:241`). NP2kai's TIMESET loads nothing (`io/upd4990.c` `case
0x02`: `regsft = 0`); the capture outranks it.

**A set restarts the second.** On the Xe10 all 28 reads taken 1.1 s apart after a set moved
exactly one second (`XE10Z-XE10.TXT:234-247`, r0 -> r1 -> r2); a divider left running steps two
in about one interval in ten (the core's own run that left it running:
`docs/probes/core/XE10Z-CORE-rs-8b71a248-s6.TXT`, 3 of 28). Inferred from those reads, not
measured directly.
