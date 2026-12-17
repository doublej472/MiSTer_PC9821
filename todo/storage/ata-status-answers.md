# ATA status answers: the READ NATIVE MAX rewrite, SET MULTIPLE 1, the spec-derived readings and SRST.

- Status: **CAPTURE-PENDING**
- Theme: storage

**CAPTURE-PENDING** / **UNVERIFIED (INFERRED)**. The busy status, the out-of-range
READ SECTORS, SET FEATURES AA, the generic abort's 0x51, the absent device 1's task file and a
command written while a READ is busy follow the Xe10 (`tb_pc9821_ata_ideki`). Open parts: (a)
READ NATIVE MAX (0xF8). `pc9821_ata.sv` answers `8'hF8: abort_measured(4'd9);` (ERROR 04, STATUS
51, Sector Count and Number forced to 01/01, cylinder and drive/head kept). The capture
`docs/probes/XE10Z-XE10.TXT:218-219` (`NMX F8 dh=E0 ... sc_sn_cl_ch_dh= 01 01 09 00 E0 st=51`)
measures SC=01; `xe10z.s` `nmx_one` writes no SC/SN/CL before F8 (the registers hold what the
preceding IDENTIFY left), so SN 01 may be the BIOS's value and the SN rewrite is inferred from
the A1 row (`XE10Y-XE10-K3M.TXT:43`). NP2kai loads the count instead
(`cbus/ideio.c:1162-1173`, `sn = totals & 0xff`), so it cannot settle it. The `F8SN` row
(`tools/hwprobe/xe10t/sec_idek.inc:1100-1114` `mov si, offset nk_t_f8`, SC=5A SN=A5 CL=3C
preloaded, then `regs=` 0x0642-0x064C) is in the binary, but the Xe10 run's copy of it was
lost in the damaged sector (`todo/storage/xe10n-idek.md`; `docs/probes/XAUTO-XE10-IDEK.TXT` ends before it). SC/SN
after the other aborts (B0, 00, EF AA, C6) are unlogged; E4 is not an abort on the Xe10 (the
core completes it, `tb_pc9821_ata_ideki` ABT_E4). Software: none known (no PC-98 driver issues
0xF8). (b) SET MULTIPLE (0xC6). The capture `XAUTO-XE10-IDEK.TXT:59-68` (SETMULT)
shows the Xe10's CF accepting n=1 (`st=50 err=00 w59=0101`) and aborting
n=2,3,4,8,16,32,64,128,255 (`st=51 err=04 w59=0100`); its IDENTIFY word 47 is 0x0001. The core
accepts exactly 2/4/8/16/32/64/128 (NP2kai's list, `ideio.c` case 0xC6; `pc9821_ata.sv` `8'hC6`)
and aborts n=1, which the machine accepts; its word 47 is 0 and word 59 is 0. n=0 was not
probed. Software: a driver that sets 1 sector per block would see an abort (none known).
**Owner decision for (b):** whether the core's disk answers as the Xe10's CF card (accept n=1,
abort 2-128 as captured) or as a generic hard disk (NP2kai's list). Accepting n=1 is safe for
any driver; aborting 2..128 is not, since drivers written for hard disks set those. A capture of
the attached device (the CF card, the CDU76E CD drive) is evidence for that device, not for
the platform, which is the general rule this decision would set. (c)
DEVICE RESET (0x08) on the CD's bank. The Xe10 capture
`docs/probes/KIT1-XE10-IDEPROBE.TXT:94-95` (bank 1, the ATAPI drive: IDENTIFY row
`0648=14 064A=EB`) reads after EXECUTE DEVICE DIAGNOSTIC `status = 00, ERROR = 01` (as the core:
`tb_pc9821_atapi`) and after 0x08 `status = 80 ; ERROR(0642) = 80`: the probe polls `loop` x
65535 for BSY clear
(`tools/hwprobe/ideprobe/ideprobe.s:1111-1125` `mov al, 0x08 /* DEVICE RESET */`), so BSY was
still set when the poll gave up (about 0.1 s, inferred) and the ERROR read was taken under BSY.
The core (`pc9821_atapi.sv` `8'h08`) answers 00/01 at once (`tb_pc9821_atapi` C2: `ERROR 0x01`,
`STATUS 0x00`), NP2kai ORs 0x80 into ERROR when device 1 is absent (`ideio.c:845-858`, 0x81).
The HDD bank's 0x08 is the CF's `51/04` (`IDE.TXT:343`, kept). No capture holds the CD's status
and ERROR once BSY clears, nor the task file or the interrupt after it. (d) Taken from a spec or
a reading, not the machine: IDENTIFY word 1 and word 54 clamp at 0xFFFF (`pc9821_ata.sv`
`default_cylinders <= (|div_quotient_next[31:16]) ? 16'hFFFF : ...`, `tb_pc9821_ata_idcyl`).
NP2kai clamps word 54 at 0xFFFF (`ideio.c:159`) and copies word 1 from the image (`ideio.c:92`).
The Xe10's CF reports word 54 = 0xE259 = 57945 (> 16383, = capacity/136) and word 1 = 0x1E8A
(7818 = capacity/1008): the machine does not cap word 54 at 16383 and no capture reaches a word
1 above it, so ATA/ATAPI-6's 16383 cap for word 1 (not fetched; cite the clause before relying
on it) is untested. On an image of 2^28 sectors or more a command reaching LBA 0x0FFFFFFF is
refused (`tb_pc9821_ata_range`): an inference from IDENTIFY words 60/61 that NP2kai does not
make; the out-of-range READ MULTIPLE and write commands keep ERROR 04 (only READ SECTORS was
probed); the task file after an IDNF, the data port 0x0640 and a command written during a
write's or an IDENTIFY's busy are unmeasured. A READ SECTORS that starts inside the image but
runs past its end aborts up front with ERROR 04
(`pc9821_ata.sv:608-609` `else if (!range_ok)`); only a start past the end is measured (IDNF,
the `RNX_*` rows), and READ MULTIPLE has no IDNF arm at all
(`pc9821_ata.sv:624` `8'hC4: begin  // READ MULTIPLE`): XE10N `/IDEKI` straddle rows (a run
from the last sector, and the same for READ MULTIPLE) settle both. (e) SRST held after a drained block.
`pc9821_ata.sv` (the 0x074C write) sets `status_reg <= ATA_ST_BSY; xfer_state <= X_DRAIN;` when
a block is in flight and `status_reg <= 8'd0;` when not; the drain's completion
(`if (xfer_state == X_DRAIN && block_done)`) ends with
`status_reg <= device_present ? ATA_READY : 8'd0;` without testing `soft_reset`, so a driver
still holding SRST reads 0x50 where the no-block path reads 0x00. NP2kai: while SRST is held
both drives' status and error are 0, nothing changes until the clear edge, which runs drvreset
and sets DRDY|DSC, ERROR 01 (`ideio.c:1275-1296`, `ideio.c:356-374`). The Xe10 has never been
probed with SRST (the BIOS writes the pair, `BANK3@0xF9135-0xF9140`; XE10N `/IDEKI` never writes
it, `sec_idekirq.inc:26-27` `cleared by writing 0x00, the value the BIOS`). ATA reads BSY during
SRST (spec, not fetched). Software: the BIOS's SRST pair after an interrupted transfer; a driver
that polls between the two writes. **Xe10 test (attended on a scratch CF; no media writes).**
(1) Run `XE10N /IDEK` (K8.2) for the existing `F8SN` row: with 0x0642-0x064C preloaded SC=5A
SN=A5 CL=3C and drive/head 0xE0, F8 gives `regs=` as ERR SC SN CL CH DH ST. SN=01 means the
rewrite is measured; SN=A5 means the Xe10 leaves SN and the core's SN rewrite goes (SC then
needs the same read); SC=5A means neither is rewritten. `todo/storage/xe10n-idek.md` limits the run (the SHAPE rows
damaged a DOS write): run it attended with the file on a scratch CF, or photograph the screen.
(2) Extend `ideprobe` section DIAG
(`ideprobe.s:1067` `section: DIAG - EXECUTE DEVICE DIAGNOSTIC 0x90`): after 0x08 on bank 1, poll
0x074C (not 0x064E, which acks) with ARTIC timestamps until BSY clears, cap about 31 s; record
the time to clear, then 0x064E, 0x0642, 0x0644-0x064C, 0x0433 and whether IRQ9/IR bit 1 rose
(IRQ9 masked). Results: ERROR 01 at STATUS 00 or 50 settles `tb_pc9821_atapi` C2 up to a BSY
delay; 81 follows NP2kai; the ERROR read under BSY of `80` becomes noise and the core keeps its
answer; a time over 1 ms means the core adds a BSY window. Repeat on bank 0 (the CF) with 0x08
to confirm `51/04`. (3) A new `SRST` row beside `F8SN` in `sec_idek.inc` (K8.2, IRQ9 masked, the
BIOS's own pair): (i) idle: `out 0x74C,0x06`, read 0x074C/0x064E and 0x0642-0x064C on ARTIC
ticks for 5 ms, then `out 0x74C,0x00` (assert with 0x06, deassert with 0x00, the BIOS's own
pair) (`BANK3@0xF9135`, `0xF9140`), poll to non-BSY and read the task file (core:
01/01/01/00/00, ERROR 01); (ii) in flight: READ SECTORS 8 (CHS or LBA as `BSYn_PPP`),
`out 0x74C,0x06` at the first 0xD0/0x58, the same reads through the drain, then deassert and
read; abandon the DRQ without reading data. Results: held STATUS 0x80 on both means BSY is the
machine's answer and both of the core's paths change; 0x00 on both is NP2kai's and the drain
completion changes; 0x00 idle vs 0x50 after the drain is the core's state and is then a machine
fact. **Done when:** (a) the F8SN capture lands in `docs/probes/` and the F8 benches and their
comments (`tb_pc9821_ata_conform`) cite it (SN/SC rewrite measured, or changed to the measured
answer with a fail-first bench; until then they call it inferred); (b) SET MULTIPLE 1 is
accepted (STATUS 0x50, ERROR 0) with a fail-first case in `tb_pc9821_ata_ideki` from
`XAUTO-XE10-IDEK.TXT:59`, n=0 probed or listed unmeasured, and the READ/WRITE MULTIPLE default
(`set_multiple <= 8'd128` at reset) checked against word 59 = 0x0101; (c) the CD's DEVICE RESET
answer follows the ideprobe capture of step 2 with `tb_pc9821_atapi` C2 changed first
(fail-first), or the core keeps 00/01 with the capture cited; (d) the word 1 clamp and 2^28
refusal each carry a cited source in `tb_pc9821_ata_idcyl`/`tb_pc9821_ata_range` or are removed,
and an out-of-range READ MULTIPLE and write command are probed or listed unmeasured; (e) the
status during a held SRST follows the step 3 capture (NP2kai's 0 if the machine is not probed)
in both the no-block and the drain-completion path, with a fail-first case in
`tb_pc9821_ata_srst_race` that holds SRST through the drain and reads 0x064E, or the difference
is shown unreachable; the straddle rows' answers are asserted in `tb_pc9821_ata_ideki`.
