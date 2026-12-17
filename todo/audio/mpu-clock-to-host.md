# MPU-PC98 clock-to-host: where the 4-phase dither stands at each 0xE7 row.

- Status: **NEEDS RE-VERIFICATION**
- Theme: audio

**NEEDS RE-VERIFICATION** (the core's run). The dither is 4-phase on the card (the probe XE10Z's MPU
section: every dithered row of `docs/probes/XE10Z-XE10.TXT:224-230` is a rotation of NP2kai's
hclk_step1 row) and `pc9821_mpu.sv` runs it (`tb_pc9821_mpu_hclk`). Its ORIGIN is open: the six
dithered rows start at rotations 0, 1|3, 3, 3, 0|2, 2, so neither 0xE7 nor 0x95 restarts it, and
the core keeps NP2kai's counter (one phase per interval, reset only at power-on, kept across
0xE7/0x95/0xFF), whose rotation from row to row (with the core's immediate 0x95 tick) is not the
card's. XE10M `/MPU2`'s DITH rows (`tools/hwprobe/xe10t/sec_mpu2.inc`: E7 05, 0x95 after an
idle, 16 FD intervals) ran on the Xe10 (`docs/probes/XAUTO2-XE10-MPU2.TXT:47-57`, run 1
`XAUTO-XE10-MPU2.TXT`; decoder `tools/hwprobe/xe10t/xe10t_decode.py` `mpu2`): the machine's
rotation after a reset is 0, then -1, 0, 0, -1 for idles of 0/7/13/50 ms and 0 after a second
reset, identical in both runs. The core's run was SKIP `no_card` (the MPU was not enabled in the
OSD).
The rotation is not a function of the idle alone: DITH rows 0 and 1 run the identical sequence
(idle 0) yet read rotations 0 and 1, so state carries from the previous row (a phase that
advances per emitted FD would). `sec_mpu2.inc`'s `qm_cmd` discards the FD bytes that arrive
before the ACK, the data that would show it; the next run prints the discarded FDs per row, the
time from the 0x95 write to the first FD and from the previous 0x94, and repeats the idle-0 row
two or three times.
The DITH rows now log `fd_pre`, `fd_post`, `first` and `gap` and add i=6/7
(`tools/hwprobe/xe10t/sec_mpu2.inc`); the next XE10M `/MPU2` run, core first, carries them.
**Done when:** XE10M `/MPU2` is run on the core with the MPU on, that capture is in
`docs/probes/core/`, and the core's phase rule follows the machine's rotations with a fail-first
bench.
