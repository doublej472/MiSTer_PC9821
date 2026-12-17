# uPD4990A TIME SET: the folds no capture row measures.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The chip loads
every set and folds a digit past its counter's end at once
(`XE10Z /CAL`, `docs/probes/XE10Z-XE10.TXT:234-247`; `tb_pc9821_calendar_timeset`). The core's
fold (`src/pc9821/rtc/pc9821_calendar.sv:153-169` `wire [7:0] ts_sec_b = in_sreg[7:0];`):
seconds units >= A carry into the tens and zero (`ts_sec_uc`), tens >= 6 force 59 and preload
the 1 Hz divider (`ts_sec_tc`); minute, hour, day and year units >= A become 0 (`ts_units`);
minute tens >= 6 clear the tens; hour >= 24 becomes 00; month >= 13 becomes 1; weekday >= 7
becomes 0; year tens >= A clear the tens; the day and month are otherwise loaded as sent (month
0 included, `XE10Z` row `set=003012150320`). Only the XE10Z rows measure these, each at one
value: the seconds' units at A and F (carrying), the day's units at A (not carrying), minute 60,
hour 24, month 13, year A0, weekday 7. Everything else is inferred from them and open: units
B..E in every field and A..F outside the seconds and the day; minute tens 7..F; hours 25..3F
(and the hour's units past 9); month 14..15; weekday 8..F; the year's units A..F; seconds tens
6/7 loaded directly (carry a minute or not); and how a folded day 00, day 32..39 or month 0
counts on (`days_in_month` falls to 31 for an unknown month,
`pc9821_calendar.sv:92-106` `function [7:0] days_in_month(input [7:0] m,`; `day_roll` is
`c_day >= days_in_month`, `:141` `wire day_roll = hour_roll && (c_day >=`). The set restarting
the second (first tick one second after it) is inferred from 28 reads 1.1 s apart that each
moved exactly one second, not timed directly. No reference models any of it: NP2kai `calendar.c`
has only the host-sync `calendar_set` (`:214`), and MAME's `upd1990a.cpp` MODE_TIME_SET (`:246`)
is the 1990A and loads the shift register unfolded, so the Xe10 is the only source. Affected
software: none known (a driver sets a valid time); the risk is a BIOS or SETUP path that sends
an out-of-range digit. A short set is a second open case: the core loads only a full 48-bit
shift (`ts_load`, `pc9821_calendar.sv:170-171` `(in_bits == 6'd48);`), so the 1990A-style
40-bit TIME SET (no year) loads nothing on the core; whether the 4990A loads the 40 bits it has
is not measured (a CALSET row with a 40-bit set settles it, plan C `/CAL`). Probe: `XE10M /CALSET` (`tools/hwprobe/xe10t/sec_calset.inc`; pattern
table `qc_pat`, hours `qc_hrs`; wire order sec min hour day month|wday year; each FOLD row sets
BASE 10:00:00 10 Oct 2010, then the pattern, reads r0 at once and r1 1.1 s later). It already
sets seconds units B-E, minute tens 7-F, hours 25-3F, month E-F, weekday 8-F, year tens B-F and
units A-F. Its TICK row times the ARTIC from a set to the first change. Both Xe10 runs skipped it (`docs/probes/XAUTO2-XE10-CALSET.TXT`, SKIP `reason=cal_invalid`): the Xe10's battery is dead and
`qc_valid` (`sec_calset.inc:366` `qc_valid:`, refusal at `:669` `mov si, offset qc_bad`) refuses
an invalid as-found date, so no row ran. **Done when:** (a) CALSET runs on the machine with a
dead battery: add a mode (e.g. `/CALSET FORCE`) that skips `qc_valid`, takes a fixed valid T0
(e.g. 2010-10-10 00:00:00) and restores that at exit (the restore path `qc_exit`, `:727`,
already sets T0 + elapsed), or the clock is first set valid in the Xe10's SETUP; (b) `qc_pat`
gains the rows it lacks: the minute, hour, day and month units B..E; day 00 and 32..39; month 0;
seconds tens 6 and 7. The day and month rows set 23:59:59 so r1 (1.1 s later) shows how the
folded value counts on (the form of the XE10Z rows `set=585923...`); a day-00 or month-0 row is
also read after a further second or two so the roll to day 1 is seen; (c) the same binary runs
on the core and the Xe10, captures committed under `docs/probes/` (core copy under
`docs/probes/core/`); (d) `pc9821_calendar.sv` follows each read, with
`tb_pc9821_calendar_timeset` rows whose expected r0/r1 are quoted from the capture (as the XE10Z
rows at `tb_pc9821_calendar_timeset.sv:155` `XE10Z /CAL rows P0..P13` are). A row whose capture
agrees with the current fold is a pin and is proven able to fail with `tools/testing/mutate_bench.py`; a
row where it disagrees fails before the fix and passes after. Reading the result: r0 = the
folded value loaded; r1 = whether it counted on one second; a TICK row of about one second
confirms the restart, a shorter or longer first interval means the core's divider preload
(`ts_sec_tc ? HZ_DIV_MAX : 0`, `:198`) needs the measured phase.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://renesas.com/en/document/dst/upd4990a-data-sheet: uPD4990A datasheet (Renesas copy): Register Hold and Time Read modes make DATA OUT output a 1 Hz signal.
