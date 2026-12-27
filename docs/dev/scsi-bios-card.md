# The SCSI-BIOS disk card (design B)

A specification for a hard-disk expansion card with its own option ROM, and for a "game library" disk
built on it. **Nothing here is implemented.** The plan is [section 7](#7-roadmap) and the work item is
`todo/storage/hdd-card-option-rom.md`.

The card answers the PC-98 SCSI **BIOS** interface: INT 1Bh on device addresses 20h-27h and A0h-A7h. It
is not an emulation of a SCSI controller chip, and the guest sees nothing below the BIOS calls.

**Goals**

- DOS and games through INT 1Bh, and booting from the card.
- Windows 95 in MS-DOS compatibility mode. No protected-mode driver exists for this interface.
- Disks larger than the IDE path's limit of about 4.25 GiB.

**The design in short**

| part | choice |
|---|---|
| option ROM | our own code, 8 KiB at 0xD0000, shipped as `games/PC9821/boot1.rom`; the user's pack does not change |
| interface | a 4 KiB memory-mapped register page at 0xD2000; no interrupt, no DMA |
| SD path | a third requester on `pc9821_block_share`, with its own `hps_io` slot |
| size limit | 8 GiB per disk |
| open | how a real SCSI card answers INT 1Bh; it waits on a capture ([section 4](#4-what-the-ra43-capture-must-provide)) |

**Evidence tags.** The reference is a real SCSI card's BIOS, to be captured on a PC-9821Ra43. Until then
NP2kai's SCSI BIOS model stands in. CAPTURE-PENDING marks what the capture must settle. UNVERIFIED marks
what nothing in the tree shows. `BANK3`, `BANK7` and `BIOS.ROM` are the user's Xe10 ROM dumps, with file
offsets.

## 1. The PC-98 SCSI BIOS interface the ROM provides

### 1.1 How the Xe10 BIOS finds and calls option ROMs

**The scan covers 0xD0000-0xDFFFF only, in 4 KiB slots** (`BANK7@0x7FCE-0x7FDA`). A card ROM must sit in
that segment; 0xC0000-0xCFFFF is not scanned.

**There are four passes.** `n` is the slot number and `[0:04D0+n]` its slot byte.

| pass | calls | for which slots |
|---|---|---|
| 1 (`BANK7@0x7F24-0x7F57`) | segment:000C, BX = 0x04D0+n | word at +9 reads 0xAA55 twice and the slot byte is still 0 |
| 2 and 3 (`BANK7@0x7F58-0x7F7A`) | +0x0F, then +0x12 | slot byte has bit 6 set |
| 4, boot (`BANK7@0x7F7B-0x7FBA`) | +0x15, AL = boot device code | slot byte has bit 6 set |

- The boot device code is memory switch 5's high nibble (`[A000:3FF2]`), or 1 when that is 0. It steps up
  to 0x0F around the BIOS's own boot attempt.
- The calls go through `F560:001E` (`BIOS.ROM@0xD946-0xD980`), which may pass values in CX and DX. Their
  meaning is UNVERIFIED, so our ROM ignores them.

**The header** has the shape of the Xe10's own IDE option ROM (`docs/probes/D8BANK-XE10.TXT:4`
`CB 90 90 CB 90 90 CB 90 90 55 AA 2A E9 9C 00 E9` and the next row):

| offset | content |
|---|---|
| +0x00, +0x03, +0x06 | RETF stubs |
| +0x09 | 55 AA, the only thing the scan reads |
| +0x0B | one byte, meaning UNVERIFIED (2A on the IDE ROM, 02 on NP2kai's stand-in) |
| +0x0C, +0x0F, +0x15, +0x18 | jumps |
| +0x12 | RETF |

**The slot byte is the claim.** The IDE ROM's +0x0C entry writes EA AA AA AA and so claims its four slots
(`docs/probes/PORTS.TXT:18` `EA AA AA AA`). Bit 6 asks for passes 2-4. The other bits are UNVERIFIED;
bit 7 is inferred to mean "claimed". Our ROM claims its three slots with C2 82 82.

### 1.2 How INT 1Bh reaches a card ROM

The Xe10's INT 1Bh entry is `BANK7@0x7282-0x72AB`:

1. It pushes DS, SI, DI, ES, BP, DX, CX, BX and AX, and sets BP = SP and DS = 0.
2. It looks up the device address's high nibble in the 16-byte table at 0:04B0.
3. A non-zero byte is the high byte of a ROM segment. It far-jumps there at offset 0x0018, with
   AX = segment and BX = 0x04B0. Zero means the BIOS's own floppy code.

Our handler reads the caller's registers from the frame at SS:BP:

| AX | BX | CX | DX | BP | ES | DI | SI | DS | IP, CS, FLAGS |
|---|---|---|---|---|---|---|---|---|---|
| +0 | +2 | +4 | +6 | +8 | +0xA | +0xC | +0xE | +0x10 | FLAGS at +0x16 |

It writes the results into that frame and returns with nine POPs and an IRET. AH = status, and CF is set
when AH >= 0x20. NP2kai does the same (`bios/sxsibios.c`, `cbus/scsibios.res`).

**Hooking.** On the Xe10 the table holds D8 for the IDE addresses and 00 for the SCSI ones
(`docs/probes/PORTS.TXT:15` `18 00 00 D8 D8`). Our pass-2 entry (+0x0F) writes its segment's high byte to
0:04B2 (DA 2x) and 0:04BA (DA Ax), then runs its own initialisation. DA Cx (0:04BC) waits for phase 4.

### 1.3 DA/UA, functions and registers

**Device address.** The high nibble 2 or A means SCSI hard disk. The low three bits are the SCSI ID, 0-6.
Bit 7 selects the address form:

| form | address |
|---|---|
| DA Ax (bit 7 set) | cylinder CX, head DH, sector DL |
| DA 2x (bit 7 clear) | relative sector number in DL:CX, 24 bits |

NP2kai widens the relative form to DX:CX on disks over 0xFFFFFF sectors. That is its own extension,
CAPTURE-PENDING on a real card. Transfers take BX = byte count (0 = 64 KiB) and ES:BP = buffer.

**Functions**, by AH's low nibble (NP2kai `bios/sxsibios.c`):

| AH | function | NP2kai's answer |
|---|---|---|
| x1 | verify | success, nothing read |
| x3 | initialise | rebuilds 0:0482 and 0:0460-047F from the attached units |
| x4 | sense | see below |
| x5 | write | BX bytes from ES:BP |
| x6 | read | BX bytes to ES:BP |
| x7, xF | retract | success |
| xA | set sector length | success if BH's length, 128 << (BH & 3), is the disk's |
| xC | alternate-track info | CX = 0 |
| xD | format | whole disk (AH bit 7) or one track; **our ROM refuses it** |
| others | - | status 0x40 |

The sense variants:

- 04: status.
- 24: stores CX/DH/DL/BX into the unit's 0:0460 entry.
- 44: BX = 1 or 2.
- 84: DL sectors, DH heads, CX cylinders, BX sector length.

| status | meaning |
|---|---|
| 0x00 | success |
| 0x40 | failure |
| 0x60 | no such unit |
| 0xD0 | address past the end |

CAPTURE-PENDING: the real card's status codes, the AH high-bit variants, which registers are preserved,
and the timing.

### 1.4 The BIOS work area a SCSI BIOS keeps

| bytes | what | source |
|---|---|---|
| 0:0460-047F | 4 bytes per ID, below | NP2kai `bios/sxsibios.c`; all 00 on the Xe10 |
| 0:0482 | bit n = ID n present | NP2kai `bios/biosmem.h`; 00 on the Xe10 |
| 0:0483 | last direct-command (DA Cx) result | NP2kai `cbus/scsicmd.c` |
| 0:04B0+n | the INT 1Bh ROM table, by DA high nibble | `BANK7@0x7293-0x72AB` |
| 0:04D0-04DF | option-ROM slot claims | `BANK7@0x7FCE` |
| 0:0584 | the boot DA; a SCSI boot writes A0h+ID | NP2kai; 80 on the Xe10 booted from IDE |

Each 0:0460 entry holds:

- byte 0: sectors per track;
- byte 1: heads, with cylinder bits 15-12 in the high nibble when there are 4096 cylinders or more;
- a word: cylinder bits 11-0; bits 12 and 13 for 512- and 1024-byte sectors; bit 14 for 4096 cylinders
  or more; bit 15 set by the initialise.

The ROM keeps its own state in scratch registers of the interface page, so it takes no conventional
memory.

### 1.5 Booting

Pass 4 calls +0x15 with the boot device code. The ROM boots when AL = 0x0C, NP2kai's code for SCSI:

1. Take the lowest present ID whose sector 0 reads. Refuse a disk with nothing in sector 0.
2. Read 1 KiB from sector 0 to 1FC0:0000.
3. Write A0h + ID to 0:0584.
4. Far-call 1FC0:0000.

The OSD's **Boot order** already offers `SCSI`. Under `Auto` the codes step upward, so an IDE disk
(0x0A, 0x0B) boots before the card.

**Direct SCSI commands (DA Cx).** Phase 1 answers them with an error. NEC's FORMAT or Windows 95's setup
may need INQUIRY or MODE SENSE. If the capture shows they do, phase 4 answers INQUIRY, TEST UNIT READY,
READ CAPACITY and MODE SENSE pages 3/4.

### 1.6 Geometry, addressing and size limits

The card serves 512-byte sectors at a 32-bit LBA. For AH = 84h the ROM reports 8 heads, 32 sectors per
track and capacity / 256 cylinders, capped at 65535. The geometry a real card reports is
CAPTURE-PENDING, and the ROM follows it.

**The binding limit is 8 GiB per disk**, from the 24-bit relative sector number that DOS and the IPL use.

| layer | limit |
|---|---|
| SD path | 2 TiB (32-bit LBA) |
| SD card's file system | 4 GiB per image on FAT32; larger needs exFAT |
| INT 1Bh relative address (DA 2x) | **8 GiB** (2^24 sectors) |
| INT 1Bh CHS (DA Ax) | about 119 GiB (65535 x 15 x 255 sectors) |
| PC-98 partition table | 8 GiB at 8 x 32 (16-bit cylinders) |
| NEC MS-DOS FAT16 partition | UNVERIFIED |
| Windows 95 OSR2 FAT32 (type 0xE1) | not a limit here |

More needs 1024-byte sectors, if NEC DOS accepts them on a SCSI disk (UNVERIFIED), or a wider form that
only our own software would use. Several IDs, one image each, multiply the total.

## 2. The option-ROM window

**The window is 0xD0000-0xD2FFF, slots 0-2:** the 8 KiB ROM, read only, then the 4 KiB interface page at
0xD2000. The base is a compile-time parameter, not a runtime switch.

| range | on the Xe10 | in the core |
|---|---|---|
| 0xC0000-0xCBFFF | reads FF | absent area |
| 0xCC000-0xCFFFF | the 86 board's SOUND.ROM | from the pack (or the Speak Board's ROM) |
| 0xD0000-0xD7FFF | reads FF (`docs/probes/KIT13-XE10-SHADOW.TXT:200` `ffblocks=0028`) | absent area |
| 0xD8000-0xD9FFF | IDE option ROM, banked by 0x063C | the same |
| 0xDA000-0xDBFFF | the IDE ROM's work RAM, gated by 0x1E8E | the same |
| 0xDC000-0xDFFFF | reads FF | reads FF |

Why there:

- The range is measured empty on the machine, and the scan reaches it first.
- It stays clear of the IDE ROM's window and of 0xDC000, where a real -55 SCSI card's ROM defaults.
- The CPU already treats the whole area as uncached, so the page needs no CPU change.

**Loading the ROM.** Main_MiSTer loads `boot1.rom` from the core's folder at every core start, after
`boot0.rom`, as download index 0x40. This comes from Main_MiSTer's `user_io.cpp` and has not been checked
against a local source; confirm it first.

- **Do not store the ROM at pack offset 0xD0000.** A pack download writes the whole 1 MiB
  (`PACK_BYTES`), so reloading the pack from the OSD would overwrite it with FF.
- Give it a post-pack SDRAM region of its own, clear of `ems_page_base` (+0x48000), `fw_shadow_base`
  (+0x58000) and `peg_base` (+0x80000) in `pc9821_memory_subsystem.sv`. The memory map serves it at
  0xD0000-0xD1FFF.
- Without `boot1.rom` the window reads FF and the BIOS finds no card.

The ROM is Apache-2.0 and ships with the release. Its NASM source and a committed byte array are in the
tree, and a `--check` rebuilds and compares them, so a build needs no assembler.

## 3. The core-side interface

The interface is memory-mapped and polled. I/O ports were rejected because no capture shows a free port
block on the Xe10, and other software probes ports.

The page at 0xD2000 takes byte, word and dword accesses:

| offset | register |
|---|---|
| 0x000 | ID, 4 bytes `Z98D`, read only. Never FF, never 55 AA at +9 |
| 0x004 | version, capabilities |
| 0x008 | STATUS: BUSY, ERR, DONE, MOUNTED, READONLY, CHANGED, ARMED |
| 0x009 | ERROR: out of range, not mounted, read-only, SD error |
| 0x00C | UNIT (phase 1: 0 only) |
| 0x010 / 0x014 | LBA, 32 bits / LBA high, reads 0 |
| 0x01C / 0x020 | CAPACITY in sectors, 32 bits / high, reads 0 |
| 0x024 | COMMAND, below |
| 0x040-0x05F | the library window ([section 5](#5-the-game-library-disk)), phase 2 |
| 0x080-0x0FF | ROM scratch, plain registers |
| 0x200-0x3FF | the 512-byte sector buffer |

**COMMAND.** A5 arms. Then 01 is READ, 02 is WRITE and 04 acknowledges CHANGED. Any other byte disarms, so
a stray store cannot start a transfer. Each command byte is a single-cycle event and follows
[the discipline](single-cycle-event-discipline.md).

**Reading a sector.** The ROM stores the LBA, arms, issues READ, polls STATUS and copies 128 dwords to
ES:BP. Sequential sectors hit the block engine's prefetch window.

**The SD path.**

- The requester gets `hps_io` slot `S5`, so `HPS_VDNUM` goes from 5 to 6.
- The slot takes raw images (`.img`). HDI parsing stays on the IDE path.
- Mounting or ejecting restarts the machine, as for an IDE disk, because POST builds the drive tables
  once.
- The remount rules of `todo/storage/ata-mount-change.md` apply from the start, and so does the share's
  withdrawal of a write still queued when its drive is remounted.

**Area estimate**, not a fit. A base-profile fit uses 39,788 of 41,910 ALMs and 515 of 553 M10K.

| phase 1 part | ALMs | M10K |
|---|---|---|
| third requester in the share | 120-180 | 0 |
| the page: registers, command FSM, buffer port | 150-250 | 1 |
| memory-map routes and the download | 30-60 | 0 |
| sixth `hps_io` slot | 30-60 | 0 |
| **total** | **330-550** | **1** |

A separate block engine would cost about 200 ALMs and 4 M10K more, so the card shares the existing one.
At 95 % ALM use only a fit decides ([`fitting.md`](fitting.md)).

## 4. What the Ra43 capture must provide

The capture settles how a real card answers INT 1Bh, and nothing else. The Ra43 is a different machine,
so the scan and call path come from the Xe10's code (section 1.1).

Write a new `scsirom` probe following [`tools/hwprobe/README.md`](../../tools/hwprobe/README.md). Run the
same binary on the core with our ROM first, then on the Ra43. Raw captures go under `docs/probes/`. The
card's ROM image is never committed, only facts read from it.

1. **Identify the card.** Photographs of both sides; board name and part number; C-bus or PCI; the SCSI
   chip's marking; switch settings (ROM address, IRQ, DMA, host ID); the disk's model and capacity; the
   Ra43's BIOS version.
2. **Work area at the DOS prompt**, read only: 0:0460-048F, 0:04B0-04BF, 0:04D0-04DF, 0:055C-055D, 0:0584
   and the INT 1Bh vector.
3. **Dump the ROM** from the segment at 0:04B2/0:04BA over the slots the table claims. Print its size and
   SHA-256. A card that banks its ROM needs its own bank walk.
4. **INT 1Bh answers**, with every register and CF/ZF in and out, for DA 20h-27h and A0h-A7h, present and
   absent IDs:
   - AH = 03 (and the work area after), 04, 24, 44, 84, 01, 07, 0F, 0A with each BH, 0C, and the
     undefined AH values;
   - 06 at sector 0, 1, the last and one past it, in both address forms, with BX = 0, 512 and 513, and a
     buffer that crosses a 64 KiB boundary;
   - the AH bit-7 and bit-4-6 variants of read and sense;
   - writes (05) only behind `/WR`, on a scratch sector, read back and restored;
   - format (0D) is never run.
5. **DA Cx**, read-only and behind an opt-in flag: whether it answers, and INQUIRY, TEST UNIT READY, READ
   CAPACITY and MODE SENSE pages 3/4, in the sequence NP2kai models.
6. **Boot**: the device code +0x15 accepts, 0:0584 after a SCSI boot, the order with a bootable IDE disk
   present, and the boot under each SETUP boot-device choice.
7. **Limits and timing**: the geometry reported for the attached disk; whether DX is honoured in the
   relative form, which decides the 8 GiB ceiling; the time for 1 and 64 sectors.
8. **Software**: which calls NEC FORMAT makes when it initialises a SCSI disk (a logging TSR, or NP2kai
   with the same ROM); whether Windows 95 loads a protected-mode driver for the card, and whether it runs
   the disk in compatibility mode with that driver disabled.

**Resolving differences.**

- The capture wins over NP2kai.
- A card maker's own extension is recorded and left out.
- For the scan and the work area, the Xe10's code wins over the Ra43's.
- Each kept difference is a DIVERGE row in the ROM's bench.

## 5. The game-library disk

One large image on the card holds our boot loader, a menu and every game's original disk image. Choosing
a game makes the core present that image on the drive the game expects, then restarts the machine. The
game boots as it does from its own MGL (MiSTer's launcher file).

**The set to cover** is 181 launchers: 136 hard-disk images and 45 floppy images, 2.6 GB in all. The
largest disk is 512 MiB. Every hard disk has the 8 x 17 geometry the IDE BIOS boots.

**The game disk stays on IDE.** A game's image was made for the IDE BIOS: its IPL may read fixed CHS
addresses, its DOS was installed on 8 x 17, and some programs use the IDE ports. As a SCSI disk it would
not boot unchanged. So the card serves only the container, and **IDE unit 0** reads and writes a part of
it.

**The window** (page offsets 0x040-0x05F):

| register | meaning |
|---|---|
| BASE | first sector in the container |
| SIZE | sectors |
| TARGET | none, IDE unit 0, later floppy drive 0 or 1 |
| APPLY | arm-then-go, as COMMAND |

Applying sends the target's requests to the card's slot at LBA + BASE, bounded by SIZE. It also raises a
normal mount event with the image's byte size. `pc9821_hdd_image` then parses the stored HDI header as it
does for its own slot, and the usual disk-change restart follows.

**Reset behaviour.**

- The window survives the guest's own resets, so a game that reboots stays itself.
- The OSD reset, a core load, or a mount or eject on the card's slot clears it. The IDE drive is then
  empty, `Auto` boot falls through to the card and the menu returns.
- The library MGL loads only the container (index 5). A mounted IDE disk would boot first.

**Saves** go into the game's own region in place. The tool can extract any image, and can keep a pristine
copy of each game for a reset, which doubles the space.

**The container:**

| sectors | what |
|---|---|
| 0 | our IPL; the card ROM loads sectors 0-1 to 1FC0:0000 |
| 1 | a partition table naming one non-DOS partition over the whole image, so DOS and FORMAT leave it alone |
| 2-255 | the menu program |
| 256-2047 | the directory, one record per entry |
| from 1 MiB | each image stored verbatim, on a 1 MiB boundary |

A directory record holds the type, BASE, SIZE, format, MGL path and file name, titles in ASCII and
Shift-JIS, the stored image's CRC-32 and flags. The full set is about 2.9 GB, under FAT32's file limit.

**The menu** runs in text mode. The text RAM takes JIS codes, so Japanese titles need no font. Titles come
from the MGL names, and Japanese ones from an optional table. Keys: cursor and page, first-letter jump, a
language toggle, Enter to boot.

**The tool** is a new `pc98_library.py` in `tools/`. It runs on a computer and never modifies its inputs:
`build MGLDIR OUT.img [--titles FILE] [--pristine]`, `list`, `extract`, `reset IMG ENTRY`, `--selftest`.

- It resolves each MGL's path against the set's `games/PC9821/` folder and classifies it by index and
  content.
- It refuses CD and multi-file entries with a message.
- It embeds the IPL and menu, assembled from sources under `firmware/`.

**Floppy games**, 45 of the 181:

| option | cost | faithful? |
|---|---|---|
| F1: the same window on floppy drive 0 | about 150-250 ALMs | yes |
| F2: the menu hooks INT 1Bh for DA 90h onto the container | ROM and tool only | no: games that program the FDC directly fail |
| F3: floppy titles keep their own MGLs | none | yes |

F1 is the plan, in phase 3, with F3 until then. Phase 3 also needs a way to change disks for games with
several floppies.

## 6. Risks and open questions

Tags as in [`todo/README.md`](../../todo/README.md).

| question | status |
|---|---|
| The card's INT 1Bh answers, and whether a form wider than 8 GiB exists | CAPTURE-PENDING |
| Whether NEC FORMAT or Windows 95 setup needs DA Cx | CAPTURE-PENDING; until then the tool can ship a formatted blank disk |
| Whether NEC EMM386 `/UMB` and VEM486 `/U` leave 0xD0000-0xD2FFF alone | UNVERIFIED; check on a card in phase 1, document the exclusion switch if needed |
| Windows 95 compatibility mode on a disk no driver claims | UNVERIFIED |
| The header byte at +0x0B, the slot-byte bits other than 6, and CX/DX from `F560:001E` | UNVERIFIED; keep them out of the ROM as fact |
| FAT16 partition size under NEC MS-DOS | UNVERIFIED |
| Area and timing at 95 % ALM use | NEEDS RE-VERIFICATION by a fit |
| Whether the boot menu for up to 16 partitions belongs to the disk or the ROM | UNVERIFIED, below |

**The partition boot menu** is most likely disk code, the NEC loader at byte 1024, not the ROM's. No
capture shows such a menu. A screenshot with the INT 1Bh reads logged under it would settle it. The
library does not depend on it, because its own IPL lists every entry. A disk's own loader works through
the card if it takes its device address from 0:0584.

## 7. Roadmap

| phase | what | RTL | ROM | tool |
|---|---|---|---|---|
| 0 | the Ra43 capture (section 4) | - | - | the `scsirom` probe |
| 1 | the card: page, requester, slot S5, ROM, `boot1.rom` download | yes | initialise, sense, read, write, verify, boot | ROM generator and `--check` |
| 2 | the library for hard-disk games | about 80-150 ALMs | IPL, menu | `pc98_library.py` |
| 3 | floppy games (F1), disk change | about 150-250 ALMs | menu | `pc98_library.py` |
| 4 | DA Cx subset, more IDs, anything past 8 GiB the capture allows | as needed | yes | - |

### 7.1 The card

**Done when** all of these hold:

- The section 4 capture is in `docs/probes/`.
- The ROM (NASM source, committed byte array, `--check`), the page and the requester are built, with
  fail-first benches:
  - (a) The memory map serves the ROM at 0xD0000 from `boot1.rom`, with 0xAA55 at +9, and FF without it.
    The page at 0xD2000 answers `Z98D`. A stray store does not start a transfer.
  - (b) The requester shares the block engine with IDE, CD and FDC without starving or corrupting any,
    remount withdrawal included.
  - (c) A real-mode harness runs the +0x0C entry: slot bytes C2 82 82 at 0:04D0, and 0:04B2 and 0:04BA
    set. It then runs INT 1Bh AH = 04, 84, 06, 05 and 01, checking statuses, registers and the 0:0482
    and 0:0460 contents, boundary sectors and both address forms. Expected values are the capture's, or
    NP2kai's where the capture is silent, marked as such.
  - (d) The +0x15 boot with AL = 0x0C reads sector 0 to 1FC0:0000 and writes 0:0584.
- A fit clears the timing gates ([`fitting.md`](fitting.md)).
- On a MiSTer: NEC MS-DOS partitions, formats and boots a disk on the card. Windows 95 runs it in MS-DOS
  compatibility mode. EMM386 and VEM486 leave 0xD0000-0xD2FFF alone, or the exclusion switch is
  documented. A disk over 4.25 GiB is used to its end, 8 GiB per disk unless the capture shows a wider
  address.
- The user guides describe it: `docs/user/options.md` (**Boot order** `SCSI`), `images.md` and
  `hardware.md`.

### 7.2 The game-library disk and its boot menu

This follows the card. **Done when** all of these hold:

- The window is built for IDE, then for floppy, with fail-first benches.
- The tool passes its `--selftest`.
- On a MiSTer, a container of the full set boots a sample of hard-disk and floppy titles from the menu. A
  game's save survives a return to the menu. The OSD reset returns to the menu.
