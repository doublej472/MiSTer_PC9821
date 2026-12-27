# A second hard disk on IDE bank 1.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The OSD's "IDE bank 1" field puts a second disk on bank 1's master in place of the CD-ROM
(`docs/dev/pc9821-port-status.md`, "IDE layout"; `tb_pc9821_ide_bank1_hdd`). How the machine handles two disks
is known only from the disassembly of its IDE ROM: each master found sets a bit in 0x05BA
(BANK3@0x0A0A-0x0A96), disks are numbered in slot order (@0x0DC0-0x0DFB), so the second is DA/UA 81 and DOS
gives it the next letters. The user guides say this. The measured machine has one disk, on bank 0
(`docs/probes/XAUTO2-XE10-IDEKI.TXT:27`). Port 0xF0 reads 89 with two disks on the core and E9 with none.
Nothing shows the BIOS registering two disks on the core either.

Also unmeasured: Windows 95 and Linux/98 using both banks at once, which the shared engine serializes (T76).
Linux/98's `pc98ide` writes 0 to 0x0432 and identifies bank 0 only, so whether it sees a bank-1 CD is open.
NEC's CD drivers look at bank 1's master only, so the CD is lost while the second disk is selected.

**Xe10 test** (a second ATA disk or CF card, both laid out 8 heads x 17 sectors): a read-only `/HDD2` section
in `xe10cfg`, run after a power-on and before `/IDE2`, core first with `IDE bank 1 = HDD2`:

1. Port 0xF0; BDA 0x0457, 0x055C-0x055D, 0x05BA.
2. INT 1Bh AH=04 with AL = 80, 81 and 82 (82 must fail); log AH, BX, CX, DX.
3. 0x0432 <- 00, then 01, then 00: at each, read 0x0640-0x064E and 0x074C, all of IDENTIFY DEVICE, and 0x0433
   before and after.
4. From DOS, the drive count, the letters and each disk's partitions, with disk A alone and then with both.

In the same setup run `ideprobe`, the rows of `todo/storage/ide-bank-select.md`, and Linux/98.

**Done when:** the capture is committed and compared with the core's; `tb_pc9821_userdisk`
(`+HDD2_FILE=<image> +IDE_BANK1_HDD`) shows both disks registered with the captured cells and DOS giving the
second one a letter; Windows 95 and Linux/98 have been run on the core with two disks; and the user guides
match.
