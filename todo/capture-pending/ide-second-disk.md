# A second hard disk on IDE bank 1.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

**Core now:** the OSD's "IDE bank 1"
field (`status[67]`, CD builds; latched at the platform reset in `pc9821_system`'s
`ide_bank1_hdd_eff`) puts a second hard disk (hps_io slot 3, "Mount HDD2") on bank 1's master
(IDE unit 2) in place of the CD-ROM; slot 0's disk is always bank 0's master. A build without
the CD has no field and takes the second disk whenever one is mounted
(`docs/dev/pc9821-port-status.md` "IDE layout"). Port 0xF0 bit 5 is bank 0's drive-present line and
bit 6 bank 1's (active low): the strap reads `0x89` with two disks and `0xE9` with neither
(`tb_pc9821_ide_layout`, `tb_pc9821_ide_bank1_hdd`). The guest-side registration is READ FROM
THE XE10 IDE ROM DISASSEMBLY ONLY: BANK3@0x0A0A IDENTIFYs each master its bitmap
(BANK4@0x19DF-0x19F2, `0x457`) holds, `or [0x5ba],1<<slot` at @0x0A96, disks numbered in slot
order at @0x0DC0-0x0DFB, so the second disk is DA/UA 0x81 behind bank 0's 0x80 and DOS (INT 1Bh,
DISK_EQUIP 0x55D) gives its partitions the next letters. The user guides state this
(`docs/user/images.md` "A second hard disk"; `docs/user/troubleshooting.md`: a disk not laid out
8 heads x 17 sectors is listed by the BIOS but an invalid drive in DOS). The 8 x 17 point has
one machine fact behind it: the BIOS translates the Xe10's CF card as 8 heads x 17 sectors
(`docs/probes/XE10Y-XE10-PKAB_AB.TXT` row, K3M2 note in `docs/probes/README.md`); that is bank
0's disk on the measured machine, not a second disk. **Evidence now:** `tb_pc9821_ide_bank1_hdd`
(the bank-1 ATA signature, IDENTIFY/READ/WRITE reaching slot 3 only, per-bank task file and
nIEN, 0x0433 bit 1, eject, F0 bit 6) is a bench of OUR OWN decode, not hardware. No bench,
capture or regression log shows the BIOS registering two disks (0x55D, 0x5BA, 0x457 on the core)
or DOS assigning the letter; the Xe10 has never been captured with a disk on each connector (its
one disk, the CF card, answers on bank 00: `docs/probes/XAUTO2-XE10-IDEKI.TXT:27`
`X IDEKI ID bank=00`, `KIT2-XE10-IDE2.TXT:26` `w=00 n=1 ran=1` against :24 `w=01 n=0 ran=0`;
the other bank holds the ATAPI CD, and every XE10T ID row reads `port_f0=89`). Also unmeasured: how a protected-mode driver (Windows
95's, Linux/98's) uses both banks at once, which the shared transfer engine serializes
(`docs/dev/trade-candidates.md` T76); the same setup runs `todo/storage/ide-bank-select.md`'s rows and its `0x0433: bank 1's
interrupt bit` row. The same session also boots Linux/98 on the Xe10 as found: its `pc98ide`
driver writes `0` to `0x432` and identifies units on bank 0 only; the core's disk is bank 0's
master in every build (fixed layout; `tb_pc9821_ata_linux_probe`), so it finds the disk,
and the Xe10's CF card is on bank 00 too, so Linux/98 should find it there; the open question
is whether it sees the bank-1 CD; `ideprobe` runs in the same setup. **Affected software:** DOS with a
second disk (letters, the BIOS list), Windows 95 and Linux/98 with two disks; NEC's CD drivers
(`NECCD.SYS`, `NECCDD.SYS`) look at bank 1's master only, so the CD is unavailable with the
second disk selected. None known broken. **Xe10 test (not yet run; needs a second ATA disk or CF
on the connector the first does not use, both with a DOS-readable 8 x 17 layout; the machine's
own CF stays as is).** No existing probe reads these cells: `xe10cfg`
(`tools/hwprobe/xe10cfg/xe10cfg.s`) reads BDA 0x055D only in its byte list (line 912) and has
`/IDE`, `/IDE2` for the bank registers; none reads 0x457 or 0x5BA (XE10T's ID section prints 0xF0 as `port_f0=`). Add a read-only `/HDD2`
section to `xe10cfg` (same BEGIN/END style, decode in `xe10cfg_decode.py`), run after a power-on
with the disks fitted, before `/IDE2` (which writes 0x0432 and restores it):
1. read port 0xF0 (the connector strap), then BDA 0x0457, 0x055C-0x055D, 0x05BA (as found, no
   write);
2. INT 1Bh AH=04 (SENSE) with AL=0x80 and AL=0x81 (record AH, BX, CX, DX per the BIOS reply),
   then AL=0x82 (must fail); the DA/UA list is what the ROM numbered;
3. `0x0432` <- 00 then 01 (each restored to 00); at each, read 0x0640-0x064E and 0x074C, send
   IDENTIFY DEVICE (0xEC) with DH bit 4 = 0 and read all 256 words (as `ideprobe` IDENTIFY does:
   words 1/3/6 CHS, 49, 60/61, 53), then a status read for the 0x0433 value before and after;
4. from DOS, count the drives (INT 21h AH=19h/0Eh return) and record the letters and the
   partition list of each disk (`DIR` of the letters, or INT 21h AX=4409h per drive), run twice:
   disk A alone on the first connector, then A plus B. Record: F0, 0x457, 0x55D, 0x5BA, the INT
   1Bh answers, both IDENTIFY blocks, the letters. Then run the SAME binary on the core with
   `IDE bank 1 = HDD2` and a second image and diff the rows (`tools/hwprobe/README.md`: core
   first, then the machine, captures to `docs/probes/`). Reading the outcomes: 0x55D bit 1 /
   0x5BA bit and DA 0x81 present on the machine -> the disassembly reading is right, compare the
   cells with the core and fix any difference; DA 0x81 absent although IDENTIFY answers on the
   second connector -> the ROM registers differently (bitmap or slot rule) and the docs/guide
   statements change; F0 differs from `0x89` -> the strap model is wrong; the second disk is
   listed but the letter missing with the same 8 x 17 layout -> the guide's letter claim is
   wrong; the bank-1 IDENTIFY differs from slot-0's by more than the capacity words ->
   `pc9821_ata`'s per-bank context is wrong. **Done when:** `tb_pc9821_userdisk` (an integrated
   tier outside the battery: `+HDD2_FILE=<image> +IDE_BANK1_HDD`,
   `bash tests/pc9821/run_userdisk.sh`, a user DOS image) shows 0x55D/0x5BA/0x457 with both
   disks registered and DOS giving the second disk a letter, with the expected cells taken from
   the Xe10 capture above (a bench that fails if the ROM's registration is not seen); the Xe10
   capture is in `docs/probes/` and compared with the core's; and Windows 95 and Linux/98 are
   run on the core with two disks and checked by eye.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_ide.txt: io_ide.txt (target includes PC-9821Xe10, 3.5" IDE up to 2 drives) documents: 0x0430 and 0x0432 = 'IDE bank switch', R/W byte;
