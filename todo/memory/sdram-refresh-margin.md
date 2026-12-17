# SDRAM: the refresh margin is two clocks short of a split 15-dword read.

- Status: **WORK**
- Theme: memory

`REFRESH_DELAY` (`sdram.v`, the "Refresh period" note) is meant to keep every pin-to-pin AUTO
REFRESH interval within tREFI (64 ms / 8192 = 7812.5 ns, 703.125 clocks at 90 MHz). A 15-dword
READ whose first row holds one dword, accepted in the cycle `refresh_cnt == REFRESH_CYCLES`,
puts the next REFRESH 705 clocks (7834 ns) after the last; accepted one or two clocks earlier,
704 and 703 clocks (measured at 90 MHz on the strict chip model, which warns `AUTO REFRESH
interval 7833.960 ns exceeds tREFI target 7800.000 ns`). `refresh_cnt` is free running, so the
average interval stays `REFRESH_CYCLES + 1` (662 clocks) and the 8192-per-64-ms rule holds; only
the per-interval target the note states is missed. **Done when:** the margin counts the split
read's full accept-to-IDLE length (a bench on the strict model at the worst accept cycle, failing
first), or the note states the tolerance it relies on.
