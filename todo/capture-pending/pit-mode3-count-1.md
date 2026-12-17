# PIT mode 3 with a count of 1.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The Intel 8254 datasheet gives 2 as the smallest mode-3 count. `pc9821_pit.sv` runs a count of 1 as
65536 on all three channels, from two references: MAME `src/devices/machine/pit8253.cpp`
`load_count` (mode 3: `newcount = 0;`, "What happens here was determined experimentally", on a part
it does not name) and NP2kai `io/pit.c` (`setsystimerevent`, `setbeepevent`, `setrs232cevent`:
`cnt = pccore.multiple << 16;`). They differ beside it, and the core's choices there are equally
uncaptured: mode 2 with a count of 1 is 2 in MAME, 65536 in NP2kai and a constant-low OUT here;
channel-0 counts 2 to 8 (and channel-1 count 2) are 65536 in NP2kai ("根拠なし", no basis given) and
themselves in MAME and here. Affected: a PC-98 game sets channel 0 to mode 3 with a count of 1 and
paces its main loop on INT 08h, so it needs the 26.7 ms tick; on channel 1 a program that parks the
beeper at a count of 1 gets a 37.5 Hz square wave instead of an inaudible one. **Xe10 test:** XE10T
`/IRQS`, beside `qs_pm3` (`tools/hwprobe/xe10t/sec_irqs.inc:215` `qs_pm3:`), with IF = 0 and channel
0 restored before `sti`. PM3C1: control 0x36, count 1; log twelve latched counts, the 0xE2 read-back
status, and the ARTIC time of four OUT0 changes (status bit 7) with a 100 ms bound; a channel that
toggles every PIT clock shows as latched counts that never leave 0 and 1. PM3L1: the same with
control 0x16 and the one byte 1. PM2C1: control 0x34, count 1. PM3C2: control 0x36, count 2. Run the
same binary on the core first and commit both captures. **Done when:** the rows are committed and
`tb_pc9821_pit`'s count-1 cases take their expected values from them, with fail-first cases for any
row the PIT does not follow.
