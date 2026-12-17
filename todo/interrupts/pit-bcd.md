# PIT BCD counting.

- Status: **UNVERIFIED (INFERRED)**
- Theme: interrupts

A mode word with bit 0 set is stored and read
back by the status command (`bcd[ch] <= din[0];`), but the counter always counts in binary
(`src/pc9821/timers/pc9821_pit.sv:116-136` `function automatic [15:0] pit_tick_next(`, which
decrements binary and
wraps 0 to FFFF), so a BCD count of 1000 runs 0x1000 = 4096 clocks instead of 1000. The 8254
datasheet counts BCD down from 9999; NP2kai does not model BCD either. Software: none known
(DOS and the BIOS program binary counts). **Xe10 test:** an `/IRQS` BCD row: channel 0
mode 2 BCD with count 1000, timed in ARTIC ticks, and the count read back during the run.
**Done when:** the row is committed, and the PIT counts BCD as captured with a fail-first case
(expected period and read-back from the row).
