# Ready change on a floppy insert with the motor stopped.

- Status: **CAPTURE-PENDING**
- Theme: storage

With EMTON set (0xBE bit 2, the BIOS's setting) and the motor off, an insert raises no interrupt on the core
until the motor bit (0x94 bit 3) rises; an eject reports C9 at once. Only NP2kai says so
(`fdd/diskdrv.c:239`, `io/fdc.c:1106-1115`). The BIOS stops the motor 150 timer interrupts (13.6 s) after the
last INT 1Bh. Affected: Burai Part 2 polls the BIOS's result byte for the insert and misses a disk mounted
after that; `docs/user/compatibility.md` says to mount within about 10 s.

**Measured, and the maintainer's decision:** on the motor bit's rise the Xe10 raises IR11 after 95-534 us (29
and 164 ARTIC ticks, MC4 in `docs/probes/XAUTO-XE10-FDPORT.TXT` and `docs/probes/XAUTO2-XE10-FDPORT.TXT`); the
core does at once (`t_ir11=5` and `4`, the probe's first sample, `docs/probes/core/XAUTO-CORE-FDPORT-v2.TXT`).
Matching it adds guest-visible latency, so the core keeps the immediate interrupt.

**Xe10 test:** an attended section `/FDINS` in XE10N beside `/FDPORT` (`tools/hwprobe/xe10t/sec_fdport.inc`,
with `fp_mc` and `fp_watch`), core first. For b = 4 (EMTON) and b = 0:

1. 0xBE <- 03|b, a disk in drive 2, 0x94 <- 08, drain SENSE INTERRUPT STATUS, 0x94 <- 00, wait 1 s.
2. Banner EJECT: watch 15 s; log the IRR rise time, MSR, SENSE INTERRUPT STATUS until 80, ST3 and 0xCC.
3. Banner INSERT a 2HD disk: the same, with the status read again 1 s and 5 s after the rise.
4. 0x94 <- 08: the rise time and status.

No IR11 in step 3 with b = 4, then C0|u in step 4: the core is right. IR11 in step 3: the gate (`ai_gate`,
`dor_ai`) goes, and so does the Burai note.

**Done when:** the capture is committed, and `pc9821_fdc.sv`, the compatibility note and the gate cases of
`tb_pc9821_fdc_ready_change` follow it, fail-first.
