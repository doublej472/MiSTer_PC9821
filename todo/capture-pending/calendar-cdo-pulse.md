# Calendar CDO: the low pulse's width.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`pc9821_calendar.sv` sizes the
CDO low pulse at "1-2 ARTIC ticks" from CALIRR (`// Low pulse of 1-2 ARTIC ticks: docs/probes/KIT2-XE10-AUDIT2.TXT:27-41.`,
`docs/dev/calendar.md`, `tb_pc9821_calendar`), but that figure is the sampler's floor: the edge
times come from an ARTIC read inside `a2_edge` after the edge is seen (`sec_audit2.inc`), the
sample counts give one low sample per pulse, and in mode R the sampler's blind gaps miss
whole pulses (cfg=81 R records two falls where three fit the window). The pulse may be well
under 1 us. Affected: software sampling the CDO line (none known). **Xe10 test:** a tight IRR
sampling loop with no calls between samples, PIT-latched start and end, counting consecutive
zero samples per pulse, on the core and the Xe10. `/AUDIT2` now has a CALW row
(`sec_audit2.inc`) that measures the width; it waits for a capture, core first.
**Done when:** the width is that row's
(zero samples times the measured sample time) and the calendar's pulse follows it, fail-first.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- datasheet, https://renesas.com/en/document/dst/upd4990a-data-sheet: uPD4990A datasheet (Renesas copy): Register Hold and Time Read modes make DATA OUT output a 1 Hz signal.
