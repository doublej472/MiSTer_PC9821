# Ready change on a floppy insert with the motor stopped.

- Status: **CAPTURE-PENDING**
- Theme: storage

**CAPTURE-PENDING** for the insert
with the motor stopped and for the motor-on measurement. At POST the Xe10 BIOS writes 0xBE <- 07
(EMTON set), so 0x94 bit 3 drives the floppy motor, and its IRQ11 handler counts [0x0485] down
once per VFO-timer interrupt (0x94 <- 0D, 0C) and stops the motor (0x94 <- 00) when it reaches
zero, 150 interrupts (13.6 s) after the last INT 1Bh command (the core's trace, sections A and
C; the probe's `bda0485=6D` there is 150 less the 41 interrupts served since; the Xe10's /FDPORT
start reads `bda0485=73`, so it runs the same countdown, while the XAUTO captures do not time
its interrupts). The core follows NP2kai's drive model (`ai_gate` in `pc9821_fdc.sv`, NP2kai
diskdrv.c): with EMTON set and the motor off, an insert raises no ready-change interrupt until
the motor bit rises, while an eject still reports C9. In the RTL:
`wire ai_gate = !chgreg[2] || ctrlreg[3];` gates `ai_ready` into `rdy_ai`, and `dor_ai`
announces the held ready at the 0x94 bit-3 rise
(`src/pc9821/storage/pc9821_fdc.sv:250-252,353` `wire ai_gate = !chgreg[2] || ctrlreg[3];`); the
source is NP2kai `fdd/diskdrv.c:239` (`if ((!(fdc.chgreg & 4)) || (fdc.ctrlreg & 0x08))`) and
the motor-rise announcement in `io/fdc.c:1106-1115` (`fdc_o94`, `fdc.chgreg & 4`, every
`fdd_diskready` drive gets AI|drv). NP2kai is the only source for the gate; no capture shows
what a real drive does with an insert while the motor is stopped (the Xe10's /FDPORT row MC4
only measures the motor-on rise, and `XE10T-XE10-FDC2A/B.TXT` ran with the drives empty).
Software affected: a game that polls the BIOS result byte for the insert (Burai Part 2, drive 2:
`docs/user/compatibility.md` says to mount within about 10 s of the prompt) misses a disk
mounted after the motor stopped; no other title is known. If the Xe10 does raise IR11 at the
insert, the core's behaviour is wrong for that game and for any BIOS disk-change poll. The
motor-on ready interrupt: the Xe10 raises IR11 95-534 us after 0x94 <- 08 with 0x00BE bit 2 set
(XE10N v1 /FDPORT MC4, two runs: 29 and 164 ARTIC ticks, `irr_on=18`;
`docs/probes/XAUTO-XE10-FDPORT.TXT`, `XAUTO2-XE10-FDPORT.TXT`). The core raises it in the 10 us
tick of the 0x94 <- 08 write (`docs/probes/core/FDCT-CORE-e21f550a-FDPORT-dbgfdc.txt`, section
B: the line stays high, with no record lost, until the probe's SENSE INTERRUPT STATUS a second
later, C0 then 80; `tb_pc9821_fdc_motor_ready`), 95-534 us sooner than the Xe10. That is the
maintainer's decision: matching the Xe10 adds guest-visible latency, so `pc9821_fdc.sv` keeps
the immediate interrupt. The core's v1 MC4 rows (0.71 s, 15 ms, 0.33 s and 0.44 s, the last two
with two rises) are the probe's IRR sampler: with IR11 masked and its input held high,
`pc9821_pic.sv` keeps IRR bit 3 set, so v1 read it as 0 only when an interrupt handler wrote
OCW3 0x0B between `nx_sirr`'s OCW3 0x0A and its read, which turned the read into the ISR. XE10N
v2 (`tools/hwprobe/xe10t/sec_ncom.inc`) takes every slave and master OCW3-then-read pair under
cli, so a rise it counts is a real 0-to-1 of the IRR bit, and its motor-on watch counts against
the IRR sampled just before the write (`tools/hwprobe/xe10t/sec_fdport.inc`), so a rise already
in place at its first sample counts. On the core v2 reads MC4 `rises_on=1 t_ir11=5` and
`t_ir11=4` with `irr_on=18` in two runs (`docs/probes/core/XAUTO-CORE-FDPORT-v2.TXT`): the time
of the watch loop's first sample. **Xe10 test (new attended section `/FDINS` in XE10N, next to
`/FDPORT`; no such section exists: `sec_fdport.inc` reads no media and `/FDW` needs a scratch
disk; the harness has no operator prompt, so the section prints a banner and waits a fixed
window per step):** reuse `fp_mc`'s setup and `fp_watch` (slave IRR bits 3 and 2 with IR11/IR10
masked, rises counted and the first timed, as `/FDPORT`), with the BIOS owning the motor (0x0480
bit 4), then for b = 4 (EMTON, the BIOS setting) and then b = 0 (control: NP2kai's ungated
case): (1) 0x00BE <- 03|b; drive 2 (unit 1) holds a disk; 0x94 <- 08, drain SENSE INTERRUPT
STATUS to 0x80, 0x94 <- 00, wait 1 s so the motor is off; (2) banner "EJECT drive 2": watch 15
s, record the IRR rise time, MSR (0x90), SENSE INTERRUPT STATUS until 0x80 (expect C9 as the
core has), SENSE DEVICE STATUS ST3 of unit 1 (RDY bit), and 0x00CC; (3) banner "INSERT a 2HD
disk in drive 2": the same 15 s watch and records, and repeat the SIS and ST3 reads at 1 s and 5
s after the IRR rise or, if none rose, at the window's end; (4) 0x94 <- 08 (motor on) with the
same watch: record the IR11 rise time and SIS (C0|u/80). Run the SAME binary on the core first
(the operator mounts through the OSD at the banner), then on the Xe10, raw captures committed
under `docs/probes/` and decoded in `xe10t_decode.py` (with a selftest row). Results: (a) at
step 3 with b=4 no IR11 and SIS = 80, then the rise and C0|u at step 4: the Xe10 gates as NP2kai
and the core is right (the item closes; `docs/user/compatibility.md`'s Burai note states the
measured behaviour); (b) IR11 and SIS = C0|u (or C8|u first, then C0|u after the drive turns
ready) at step 3 with b=4: the machine does not gate; the core's `ai_gate`/`dor_ai` go away and
the ready change raises at insert whatever 0xBE bit 2 and 0x94 bit 3 say, and the Burai note is
deleted; (c) the insert answers differ in code or timing from the b=0 control: copy both, with
the delay of the ready after the insert (DISK_DELAY = 20 frames is NP2kai's own value, not
measured), into the bench. If the Xe10's drive 2 cannot be ejected by the operator (the
machine's removable-drive arrangement is not documented in the repository), run it on drive 1
and say so. **Done when:** that capture exists, and `pc9821_fdc.sv` and the compatibility note
follow the insert answer, with the gate cases of `tests/pc9821/tb_pc9821_fdc_ready_change.sv`
(the 0xBE bit 2 set, motor off, insert, no interrupt cases) changed to fail on the old gate and
pass on the new, expected values taken from the capture rows, never from the RTL.
