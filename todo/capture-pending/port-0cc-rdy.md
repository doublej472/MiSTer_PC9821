# Port 0xCC bit 4 (the drive's RDY) in the 640K interface mode.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core
reads bit 4 as the RDY of the drive the controller's last command addressed, for one uPD765A
drive poll (1.024 ms, `POLL_FDC_CLKS = 8192` at 8 MHz) after that command, and 0 otherwise:
`pc9821_fdc.sv` `sel_rdy = (sel_cnt != 0) && drv_equipped[sel_u] && drv_media[sel_u]`, `sel_set`
on the first parameter byte of any command but SPECIFY, the count held while the controller is
busy. The BIOS reads 0xCC straight after a SENSE DRIVE STATUS of the unit (BANK7@0x7E67-0x7E7E)
and, with the 640K AI off (Floppy mode Auto's interface toggle), fails every read AH=60h on a
clear bit (BANK7@0x7525-0x7535); the core's rule is what lets 2DD boot disks run at Auto (commit
2030f7307, Romancia). References disagree: NP2kai `fdc_i94` (`io/fdc.c:1152-1166`) sets 0x10 on
EVERY 0xCC read, with no drive, motor or timing term; MAME `pc9801.cpp:575-586` ORs
`fdc_drive_ready_r` (`:137-143`: the ready line of EITHER of the two drives, not the addressed
one) into bit 4 and sets bit 5; undoc98 `io_fdd.txt` (I/O 0094h/00CCh read) names bit 4 RDY. The
machine: `docs/probes/FDMODE-XE10-FDMF0.TXT` and `-FDMF1.TXT` read `PORT 00CC=64` (bit 4 clear)
at the DOS prompt with a disk in drive 0, so no steady-state RDY; those reads are not timed
against a command, so the window, the selected-drive rule and the motor's part are inference. No
capture of 0xCC straight after a command exists. **Done when:** a probe row reads 0xCC in 640K
mode straight after a SENSE DRIVE STATUS of a drive with and without a disk, with the motor on
and off, and again over the next 20 ms, and `pc9821_fdc.sv`'s `sel_rdy` and
`tb_pc9821_fdc_2dd_bank`'s `selected_rdy` check (expected 74 after SDS of unit 0 with media, 64
for the empty unit 1, 64 one poll later and after a reset) follow the rows; the bench's expected
values come from the row, the fail-first mutant being the NP2kai rule (bit 4 always set) or a
window of another length. The probe exists: `XE10T /FDC2 /M640`
(`tools/hwprobe/xe10t/sec_fdc2.inc` `f2_sds640`, `tools/hwprobe/xe10t/README.md`), run with
SETUP's floppy disk mode at 640K and a disk in drive 0 (unit 1 empty). Per unit (DA 90, 91) and
per motor state (0xCC <- 08, then 00, as BANK7@0x74E7 / @0x7EF6) it sends SENSE DRIVE STATUS
through 0xC8/0xCA, reads 0xCC at once after the ST3 byte and logs every change for 20 ms with
ARTIC stamps (3.255 us ticks), as `X FDC2 M640 da= motor= st3= msr_end= cc=<value>:<\tick>,...`.
The core's run is `docs/probes/core/XE10T-FDC2-CORE-M640.TXT` (da=90 `cc=74:1,64:316`, da=91
`cc=64:1`, identical with the motor off). Reading the Xe10 row: `74` then `64` at ~315 ticks (about
1 ms) for the disk unit and `64` throughout for the empty unit = the core as is; bit 4 set for
the empty unit too = MAME's either-drive rule (make `sel_rdy` ignore `sel_u`); bit 4 held longer
or until the next command = a level, not a poll window (change the window and `POLL_CYCLES`);
bit 4 differing with the motor off = a motor term (MAME's `mon_w` split), add it; `64` straight
after SDS even for the disk unit = bit 4 is not RDY there, and the BIOS read path must then be
re-derived (BANK7@0x7E67-0x7E7E) before `sel_rdy` is removed.

Which latch 0x04BE bit 4 and 0xCC follow needs a row added to the same `/FDC2` section.
`tb_pc9821_fdc_2dd_bank` and `pc9821_fdc.sv` (`A_REG144`, `{3'b111, chgreg[0], ...}`) make them
follow the interface strap (0x00BE bit 0, written by `out 0xBE`), not the 640K-mode DIP (0x00BE
bit 3, read-only: 0 in both 640K modes, 1 in the 1M modes, `docs/dev/bios-setup.md` Floppy disk mode
row). In every capture the two move together (`FDMF0` BE=F4 04BE=EE, `FDMF1` F0/EE, `FDM0`
FD/FE, `FDMF3` FB/FE, `FDMODE-XE10.TXT` FF/FE), so the separation is inference; NP2kai's
`fdc_i4be` (`io/fdc.c:1216-1222`) is a constant FE and gates the windows on `chgreg` bit 0
(`:1155`), with bit 3 of 0xBE a constant (`:1196-1203`), so it gives no answer. The extension
(not yet in `sec_fdc2.inc`; `fdmode.s` only reads 0xBE): in a 640K-mode run (bit 3 = 0), save
0xBE, `out 0xBE,0x01`, read 0xBE, 0x04BE, 0x94, 0xCC, 0x90, 0xC8; in a 1M-mode run (bit 3 = 1),
`out 0xBE,0x00` and read the same; restore 0xBE and the 0x05D7 hand-back as the section does.
Results: 04BE bit 4 and the 0x90/0xCC windows following the written bit 0 with bit 3 unchanged =
the core; following bit 3 (or 0xBE bit 3 changing with the write) = the core's strap latch is
the wrong source, rework `A_REG144` and the window gate. **Also done when:** these rows exist on
the Xe10 and the core, and the bench follows them (or labels the NP2kai rule as a compatibility
choice).

The same `/M640` run answers the 640 KB FDC interrupt's masked request. `pc9821_interrupts.sv`
keeps IRQ10 (slave IR2) a pure edge latch because it is not measured (`docs/dev/interrupts.md`),
while IRQ11 (the 1 MB FDC) drops a request raised and lowered while masked
(`docs/probes/XE10T-XE10-FDC.TXT` `irq11_taken=0`). If the 640 KB line behaves like IRQ11 on the
machine, a 640 KB-mode driver that masks IR10, runs a command and unmasks takes a stale
interrupt on the core. Only the core's RST640 row exists
(`docs/probes/core/XE10T-FDC2-CORE-M640.TXT`: `irr_pre=10 ... irr_end=14`, one rise at
t_irq_art=315); the probe's RST640 row (0xCC <- 98, ten 0x5F, 0x18 with IR10 and IR11 masked,
then the slave IRR and a second SENSE INTERRUPT STATUS) is the test. **Also done when:** the
Xe10's RST640 row is captured, and then either IRQ10 is added to the slave's withdraw masks with
a fail-first bench quoting the row (expected `irr_end` from the Xe10), or the edge latch is
confirmed and the comment cites the capture.

**The Xe10 run that is owed is `XE10G /M640`** (`tools/hwprobe/xe10t/sec_m640.inc`, image from
`tools/hwprobe/xe10auto/mkauto.py --xuni2`), not `/FDC2 /M640`: on the machine that command path never
completed a SENSE DRIVE STATUS in 640K mode (`docs/probes/XUNI-XE10-FDC2M.TXT`, every row st3=FF
msr_end=00, p00CC=64 p0090=FF). `XE10G /M640` resets through 0xCC first, keeps IR10 and IR11 masked and
names the byte a failed command stopped at; on the core it completes for both units at 0xCC = 18, 10,
08 and 00 (`docs/probes/core/XUNI2-CORE-ccfd6d047s1-M640.TXT`: unit 0 `cc=74:0,64:310`, unit 1
`cc=64:0`). Until it runs `sel_rdy` stays as it is; the reference book below predicts a level (bit 4
set while the selected drive is ready).

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_fdd.txt: Two sources define 0x94/0xCC bit 4 as the FDD's RDY pin STATE, not a one-poll-window strobe.
- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/index.html: Reference tools: the full text set UNDOCUMENTED 9801/9821 Vol.2 (Kodaka/Kono, 1994-97, hosted by the publisher) is available as plain text at https://www.webtech.co.jp/company/doc/undocumented_mem/<name>.txt (CP932): io_pic, io_dma, io_cal, io_kb, io_syste, io_disp, io_tcu, io_tstmp, io_prn, io_rs, ...
