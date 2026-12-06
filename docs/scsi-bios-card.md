# The SCSI-BIOS disk card (design B)

A specification for a hard-disk expansion card with its own option ROM: our own Apache-licensed
ROM, built in the tree and shipped as its own file `games/PC9821/boot1.rom` (the user's pack is
not changed), and a minimal core-side
interface on the existing SD block path. It is NOT an emulation of a SCSI controller chip: the
guest sees the PC-98 SCSI BIOS interface (INT 1Bh, DA/UA 20h-27h and A0h-A7h) and nothing below
it. The second half specifies a "game library" disk built on the same card. Nothing here is
implemented; the work is todo items 296 (the card) and 297 (the library).

The name: the card answers the SCSI **BIOS** interface but has no SCSI bus, so a document named
after SCSI alone would promise a controller model this design deliberately does not build.

Goals:

- DOS and games through the BIOS: INT 1Bh on the SCSI device addresses, booting from the card.
- Windows 95 in MS-DOS compatibility mode (real-mode INT 1Bh; there is no protected-mode driver
  for an interface no real card has).
- Disks beyond the IDE path's limit (65535 cylinders x 8 x 17, about 4.25 GiB:
  `docs/user/images.md:131` `up to 65535, ~4.25 GiB`).

Evidence for each fact is cited inline. The reference our ROM replicates is a real SCSI card's
BIOS, captured on a second machine (a PC-9821Ra43 with a SCSI card); until that capture exists,
NP2kai's SCSI BIOS model is the stand-in and every fact taken from it alone is marked.

## 1. The PC-98 SCSI BIOS interface the ROM provides

### 1.1 How the Xe10 BIOS finds and calls option ROMs

Read from the user's Xe10 main BIOS (`BANK7.BIN`, the 0xF8000 window; offsets are file offsets):

- **The scan covers 0xD0000-0xDFFFF only, in 4 KiB slots.** `BANK7@0x7FCE-0x7FDA` sets
  BX = 0x04D0, CX = 16 and the segment word `[0:04AE]` = 0xD000; each pass steps the segment by
  0x100 (`BANK7@0x7F4F`, `@0x7F72`, `@0x7FA4`). 0xC0000-0xCFFFF is not scanned, so the -86's
  SOUND.ROM at 0xCC000 is not a BIOS-initialised ROM, and a card ROM must sit in the D segment.
- **Four passes, four entry points.** Pass 1 (`BANK7@0x7F24-0x7F57`) sets `[0:04AC]` = 0x000C and,
  for every slot whose word at +9 reads 0xAA55 twice and whose slot byte `[0:04D0+n]` is still
  0, far-calls segment:000C with BX = 0x04D0+n. Passes 2 and 3 (`BANK7@0x7F58-0x7F7A`) call
  +0x0F and +0x12 for each slot whose slot byte has bit 6 set. Pass 4 (`BANK7@0x7F7B-0x7FBA`) is
  the boot pass: +0x15 with AL = the boot device code, taken from memory switch 5's high nibble
  (`[A000:3FF2]`; 1 when the nibble is 0) and stepped up to 0x0F around the BIOS's own boot attempt.
  The calls go through a helper in the lower BIOS (`F560:001E`, `BIOS.ROM@0xD946-0xD980`) that
  passes ES:DI = F560:0390 and, when a per-slot byte at 1F00:0FF0+n is set, CX/DX values; what
  those carry is not known (UNVERIFIED) and our ROM ignores them.
- **The header shape** is the one the Xe10's own IDE option ROM has, captured on the machine:
  `docs/probes/D8BANK-XE10.TXT:4` `CB 90 90 CB 90 90 CB 90 90 55 AA 2A E9 9C 00 E9` and
  `docs/probes/D8BANK-XE10.TXT:5` `DB 00 CB 90 90 EB 6D 90 E9 F3 00`: three RETF stubs, 55 AA at
  +9, a byte at +0x0B, then jumps at +0x0C, +0x0F, +0x15 and +0x18 (+0x12 a RETF). NP2kai's
  stand-in SCSI ROM has the same shape with 02 at +0x0B (NP2kai `cbus/scsibios.res:2-4`). The scan
  reads only the word at +9 (`BANK7@0x7F31`); what +0x0B means is UNVERIFIED (2A on the IDE ROM,
  00 in the BANK0 image `0x063C` = 3 shows).
- **The slot byte is the claim.** The IDE ROM's +0x0C entry (`BANK3@0x00AB-0x00B9`) writes EA,
  AA, AA, AA to `[BX]..[BX+3]`, claiming its four slots (the ROM and its work RAM, 0xD8000-
  0xDBFFF); the machine's work area shows exactly that after boot:
  `docs/probes/PORTS.TXT:18` `EA AA AA AA` (bytes 0x4D8-0x4DB). NP2kai's stand-in writes C2, 82
  (`cbus/scsibios.res:6`, `mov word [bx],82C2h`). Bit 6 asks for passes 2-4 (`BANK7@0x7F69`); the
  other bits are UNVERIFIED (INFERRED: bit 7 claimed). Our ROM claims its three slots C2 82 82.

### 1.2 How INT 1Bh reaches a card ROM

The Xe10's INT 1Bh entry (`BANK7@0x7282-0x72AB`): `sti; cld`, push DS, SI, DI, ES, BP, DX, CX,
BX, AX, BP = SP, DS = 0, index the 16-byte table at `0:04B0` by DA's high nibble (`xlat`), and if
the byte is non-zero far-jump to that byte:00 (the segment's high byte) at offset 0x0018 with
AX = segment, BX = 0x04B0. Zero falls through to the BIOS's own floppy code. NP2kai models the same
dispatch, with the same push order (NP2kai `bios/bios1b.c:1011-1039`).

The ROM's INT 1Bh handler therefore reads the caller's registers from the frame at SS:BP (AX at
+0, BX +2, CX +4, DX +6, BP +8, ES +0xA, DI +0xC, SI +0xE, DS +0x10, then IP, CS, FLAGS at +0x16),
writes its results into that frame, and returns with the nine POPs and IRET (NP2kai's stand-in
does exactly that, `cbus/scsibios.res:8-11`; NP2kai `bios/sxsibios.c:680-712` loads and stores the
same frame, FLAGS at +0x16). The return convention: AH = status, CF set when AH >= 0x20
(NP2kai `bios/sxsibios.c:755-760`).

On the Xe10 as found, the table holds D8 for DA 0x0x and 0x8x (the IDE ROM) and 00 for the SCSI
nibbles: `docs/probes/PORTS.TXT:15` `18 00 00 D8 D8` (0x4AC-0x4B0) and
`docs/probes/PORTS.TXT:16` `D8 00 00 00` (0x4B8-0x4BB). Our ROM's pass-2 entry (+0x0F) writes its
segment's high byte to 0x4B2 (DA 2x) and 0x4BA (DA Ax), and runs its own initialisation, as
NP2kai's stand-in does (`cbus/scsibios.res:6-7`: 0x4B2, 0x4BA, 0x4BC, then INT 1Bh AX = 0320h).
DA Cx (direct SCSI commands, 0x4BC) is left to phase 4 (section 1.5).

### 1.3 DA/UA, functions and registers

The device address: high nibble 2 or A = SCSI hard disk, low three bits = SCSI ID (UA) 0-6.
NP2kai addresses the unit by the whole AL (`bios/sxsibios.c:614`) and its initialise scans IDs
0-3 (`bios/sxsibios.c:537`). Bit 7 selects the address form: set (DA Ax) = cylinder in CX, head
in DH, sector in DL; clear (DA 2x) = a relative sector number in DL:CX (24 bits), widened to DX:CX
when the disk has more than 0xFFFFFF sectors (NP2kai `bios/sxsibios.c:36-59`; the 32-bit form is
NP2kai's own, marked for large disks, and CAPTURE-PENDING on a real card). Transfers: BX = byte
count (0 = 64 KiB), ES:BP = buffer (NP2kai `bios/sxsibios.c:114-120`).

The functions (AH low nibble; NP2kai's table, `bios/sxsibios.c:589-605`):

| AH | function | NP2kai's answer |
|---|---|---|
| x1 | verify | success, nothing read |
| x3 | initialise | rebuilds 0:0482 and 0:0460-047F from the attached units (`:530-547`) |
| x4 | sense | 04: status; 24: store CX/DH/DL/BX into the unit's 0:0460 entry; 44: BX = 1 or 2; 84: DL sectors, DH heads, CX cylinders, BX sector length (`:549-570`) |
| x5 | write | BX bytes from ES:BP at the address |
| x6 | read | BX bytes to ES:BP |
| x7, xF | retract | success |
| xA | set sector length | success if BH's length (128 << (BH & 3)) is the disk's |
| xC | alternate-track info | CX = 0 |
| xD | format | the whole disk (AH bit 7) or one track; our ROM refuses it |
| x0, x2, x8, x9, xB, xE | - | status 0x40 |

Statuses NP2kai returns: 0x00 success, 0x40 failure (`bios/sxsibios.c:354-359`), 0x60 no such
unit (`:611-617`), 0xD0 address past the end (`:46-48`, `:63-65`). The real card's codes, the AH
high-bit variants, which registers are preserved, and the timing are CAPTURE-PENDING (section 4).

### 1.4 The BIOS work area a SCSI BIOS keeps

| bytes | what | source |
|---|---|---|
| 0:0482 | SCSI equipment: bit n = ID n present | NP2kai `bios/biosmem.h:12`, `bios/sxsibios.c:535-544`; 00 on the Xe10 as found (`docs/probes/PORTS.TXT:12` `D3 62 00 00 0E`, 0x480-0x484) |
| 0:0460-047F | per ID, 4 bytes: sectors; heads (high nibble = cylinder bits 15-12 when cylinders >= 4096); a word: cylinder bits 11-0, bit 12/13 512/1024-byte sectors, bit 14 cylinders >= 4096, bit 15 set by the initialise | NP2kai `bios/sxsibios.c:503-528`; all 00 on the Xe10 (`docs/probes/PORTS.TXT:12` `00 00 00 00 00 00 00 00 D3`, 0x478-0x47F, and the two rows before it) |
| 0:0483 | the last direct-command (DA Cx) result | NP2kai `cbus/scsicmd.c:198-230` |
| 0:04B0+n | the INT 1Bh ROM table, by DA high nibble | `BANK7@0x7293-0x72AB` |
| 0:04D0-04DF | the option-ROM slot claims | `BANK7@0x7FCE` |
| 0:0584 | the boot DA; a SCSI boot writes A0+ID | NP2kai `bios/biosmem.h:28`, `cbus/scsibios.res:13` (`or al,80h; mov [0584],al`); 80 on the Xe10 booted from IDE (`docs/probes/PORTS.TXT:28` "CB 00 00 00 00 00 00 00 80") |

The ROM keeps its own state (the unit table, retry counters) in scratch registers of the
interface page (section 3), so it takes no conventional memory.

### 1.5 Booting

Pass 4 calls +0x15 with AL = the boot device code. NP2kai's stand-in boots when AL = 0x0C: it
reads 1 KiB from sector 0 of DA 20h to 1FC0:0000, writes A0h to 0:0584 and far-calls 1FC0:0000
(`cbus/scsibios.res:11-14`); NP2kai's own boot table names 0x0C SCSI (`bios/bios1b.c:902-909`) and
the memory-switch nibble 0xC0 SCSI (`bios/bios1b.c:944-947`). The OSD's **Boot order** already
offers `SCSI` (`docs/user/options.md:48` "nothing (no SCSI board)") as the only boot device;
under `Auto` the codes step upward, so an IDE disk (0x0A and 0x0B in NP2kai's table,
`bios/bios1b.c:886-901`) boots before the card. Our ROM
boots the lowest present ID whose sector 0 reads, and refuses a disk with nothing in sector 0.

**Direct SCSI commands (DA Cx)** are NP2kai's `scsicmd_bios` (select, transfer, status, message
in: `cbus/scsicmd.c:183-277`). Phase 1 answers DA Cx with an error. NEC's FORMAT or Windows 95's
setup may issue INQUIRY or MODE SENSE through it (MAME's -55 notes its BIOS reading the
inquiry's vendor field: `src/devices/bus/pc98_cbus/pc9801_55.cpp:14`); if the capture shows they
do, phase 4 answers that subset (INQUIRY, TEST UNIT READY, READ CAPACITY, MODE SENSE pages 3/4).

### 1.6 Geometry, addressing and size limits

The interface serves 512-byte sectors at a 32-bit LBA. For AH = 84h the ROM reports 512-byte
sectors, 8 heads and 32 sectors per track, and cylinders = capacity / 256 (capped at 65535); the
geometry a real card reports for a given capacity is CAPTURE-PENDING, and the ROM follows it.

| layer | limit | cause |
|---|---|---|
| the SD path | 2 TiB | 32-bit LBA of 512-byte blocks (`sys/hps_io.sv:162` `sd_lba[VDNUM]`; the share saturates a larger size, `src/pc9821/storage/pc9821_block_share.sv:129` `32'hFFFFFFFF`) |
| the SD card's file system | 4 GiB per image on FAT32 | `docs/user/images.md:25` "An image over 4 GiB needs an exFAT SD card" |
| INT 1Bh relative address (DA 2x) | 2^24 sectors = **8 GiB** | DL:CX is 24 bits (NP2kai `bios/sxsibios.c:58`); NP2kai's DX:CX widening is its own, and whether a real card or NEC DOS uses one is CAPTURE-PENDING |
| INT 1Bh CHS (DA Ax) | 65535 x 15 x 255 sectors, about 119 GiB | CX 16 bits, the work area's 4-bit head field (NP2kai `bios/sxsibios.c:512-516`, `:560`) |
| the PC-98 partition table | 65536 cylinders x the BIOS's heads x sectors (8 GiB at 8 x 32) | 16-bit cylinder in each start/end entry (`tools/pc98_hdd_convert.py:16` "+4 IPL sector/head/cylinder(16)") |
| NEC MS-DOS FAT16 | per partition, UNVERIFIED (no in-tree reference) | FAT16's cluster count and NEC's 1024-byte logical sector |
| Windows 95 OSR2 FAT32 | partition type 0xE1 (`tools/pc98_hdd_convert.py:16` "0xE1 FAT32"); the FAT itself is not the limit here | |

**The binding limit is 8 GiB per disk**: the 24-bit relative sector number DOS and the IPL use
(the IPL reads by relative sector number:
`tools/pc98_hdd_convert.py:13` "reads by relative sector number"),
and the partition table at the reported 8 x 32 geometry agrees. That is about twice the
IDE path. More needs either 1024-byte sectors (16 GiB at 24 bits, if NEC DOS accepts them on a
SCSI disk: UNVERIFIED) or a wider form only our own software would use. Several IDs, one SD
image each, multiply it.

## 2. The option-ROM window

What 0xC0000-0xDFFFF holds on the Xe10 and in this core:

| range | the machine | the core |
|---|---|---|
| 0xC0000-0xCBFFF | reads FF (`docs/probes/SHADOW.TXT:150` `REGION C0000..D7FFF`) | absent area (`src/pc9821/core/pc9821_memory_map.sv:149` "Absent ROM area 0xC0000-0xD7FFF reads FF") |
| 0xCC000-0xCFFFF | the -86 SOUND.ROM (`docs/probes/SHADOW.TXT:175` `+C000: 06 1E 56 57`) | served from the pack (`pc9821_memory_map.sv:150` "-86 SOUND.ROM window 0xCC000-0xCFFFF"); with the Speak Board selected the same window serves its ROM, `SPEAKBOARD.ROM` at pack 0xCC000-0xCFFFF |
| 0xD0000-0xD7FFF | reads FF (`docs/probes/SHADOW.TXT:199` `ffblocks=0028`) | absent area |
| 0xD8000-0xD9FFF | the IDE option ROM, banked by 0x063C | `pc9821_memory_map.sv:128` "0x063C bits 1-0 = 1/3 show 16 KiB halves of BANK0.BIN at D8000" |
| 0xDA000-0xDBFFF | the IDE ROM's work RAM, gated by 0x1E8E | `pc9821_memory_map.sv:152` "0x1E8E-gated IDE work RAM 0xDA000-0xDBFFF" |
| 0xDC000-0xDFFFF | reads FF (`docs/probes/SHADOW.TXT:213` `ffblocks=000C`) | `pc9821_memory_map.sv:155` "0xDC000-0xDFFFF reads FF in both gate states" |

The ITF is in the 0xF8000 window and claims nothing here. A real -55 SCSI card's ROM defaults to
a 4 KiB window at 0xDC000 (MAME `src/devices/bus/pc98_cbus/pc9801_55.cpp:168-169`); NP2kai puts
its SCSI ROM at 0xD2000 (NP2kai `cbus/scsiio.c:716`, `:734`).

**The window chosen: 0xD0000-0xD2FFF, BIOS slots 0-2.** 0xD0000-0xD1FFF is the 8 KiB ROM (read
only, from `boot1.rom`), 0xD2000-0xD2FFF the interface page. Reasons: the range is measured empty on
the machine, so nothing real can collide; it is the first range the scan reaches; it stays clear
of the IDE ROM's banked window and gate and of the 0xDC000 tail (where a -55 would sit if one were
ever modelled); and the whole area is already uncached for the CPU
(`src/z486/cache_unit.sv:28` "Device aperture (PC-98: A0000-FFFFF)", enabled by
`src/z486/z486_pc98_preset.svh:23` `APERTURE_ENABLE (1'b1)`), so the page needs no CPU change.
The base is a compile-time parameter (any three free slots), not a runtime switch.

The ROM is its own file, `games/PC9821/boot1.rom`, not part of the pack, so the pack
is not modified. Main_MiSTer loads `boot1.rom` from the core's
folder at every core start, after `boot0.rom`, as download index `1 << 6` = 0x40
(Main_MiSTer `user_io.cpp:1695-1699` `sprintf(mainpath, "%s/boot%d.rom", home, i);`
`user_io_file_tx(mainpath, i << 6);`). The core writes that download to the ROM's 8 KiB at
0xD0000 in the SDRAM region the pack's ROM windows are served from (pack offset 0xD0000 is free in
the current layout, `tools/pack_layout.py:24` `PACK_SIZE = 0x100000`, whose Speak Board ROM
region ends at pack 0xD0000), so a pack download never covers it and the
pack file is unchanged. Without `boot1.rom` the window reads FFh and the BIOS finds no card. The
image is ours (Apache-2.0), so the release ships it; its NASM source and a committed byte array
are in the tree, and a `--check` rebuilds the bytes from the source and compares them.

## 3. The core-side interface

**Memory-mapped, PIO, no interrupt, no DMA.** I/O ports were the alternative; they were set aside
because no port sweep of a candidate block exists for the Xe10 and a port block is open to other
software's port probes, while 0xD2000 is measured empty and lies in a ROM slot the BIOS has
claimed for the card.

The page, 4 KiB at 0xD2000 (byte, word and dword access; offsets from 0xD2000):

| offset | register | |
|---|---|---|
| 0x000 | ID, 4 bytes `Z98D`, read only | never FF, never 55 AA at +9, so neither the scan nor a UMB probe mistakes the page |
| 0x004 | version, capabilities | |
| 0x008 | STATUS: BUSY, ERR, DONE, MOUNTED, READONLY, CHANGED, ARMED | |
| 0x009 | ERROR: out of range, not mounted, read-only, SD error | |
| 0x00C | UNIT (phase 1: 0 only) | |
| 0x010 | LBA, 32 bits; 0x014 LBA high, reads 0 | |
| 0x01C | CAPACITY in sectors, 32 bits; 0x020 high, reads 0 | |
| 0x024 | COMMAND: A5 arms, then 01 READ, 02 WRITE or 04 acknowledge CHANGED; any other byte disarms | NP2kai's own storage port uses the same arm-then-go shape (NP2kai `cbus/scsiio.c:677-690`): a stray store cannot start a transfer |
| 0x040-0x05F | the library window (section 5), phase 2 | |
| 0x080-0x0FF | ROM scratch, plain registers | |
| 0x200-0x3FF | the 512-byte sector buffer | READ fills it, WRITE drains it |

The ROM's read loop per sector: store LBA, arm, READ, poll STATUS, `rep movsd` 128 dwords to
ES:BP. Sequential sectors hit the block engine's prefetch window
(`pc9821_block_io.sv:6` `parameter BURST_SECTORS = 8`), so a multi-sector call is not one SD
round trip per sector. Each command byte is a single-cycle event and follows the discipline
([`single-cycle-event-discipline.md`](single-cycle-event-discipline.md)).

**The SD path.** A third requester on `pc9821_block_share`
(`src/pc9821/storage/pc9821_block_share.sv:1` "One HPS block engine shared by the hard disks"),
with its own `hps_io` slot: `S5` after the CD at index 4, `HPS_VDNUM` 5 -> 6
(`z486_mister.sv:159` `localparam HPS_VDNUM = 5;`; `hps_io` takes up to ten,
`sys/hps_io.sv:27` `VDNUM 1..10`). The slot takes raw images only (`.img`; a fixed VHD's footer
sits past the data, so it works as raw); HDI parsing stays with the IDE path's `pc9821_hdd_image`. Its capacity and read-only latches are
the IDE unit's (32-bit sectors). Mounting or ejecting it restarts the machine, as for an IDE disk
(`docs/user/images.md:24` "Mounting or ejecting a hard disk restarts the machine"), because the
POST builds 0:0482 and the ROM table once. The remount rules of item 283, and the share's withdrawal of a write still queued when
its drive is remounted, apply to the new requester from the start.

**Area estimate** (readings, not a fit). One base-profile fit uses 39,788 of
41,910 ALMs and 515 of 553 M10Ks; in it `pc9821_block_share` is 327 ALMs (125 of its own, 202 the
engine), `pc9821_hdd_image` 364 and `pc9821_ata` 1,084 with one M10K sector buffer. Phase 1:

| part | ALMs | M10K |
|---|---|---|
| the third requester in the share (pending request, owner select 2 -> 3 ways, capacity/read-only latch) | 120-180 | 0 |
| the page: registers, command FSM, buffer port | 150-250 | 1 (512 B, as the ATA's) |
| memory-map routes (the ROM window loaded from `boot1.rom`, the page; the index-0x40 download) | 30-60 | 0 |
| the sixth `hps_io` slot | 30-60 | 0 |
| **total** | **330-550** | **1** |

A separate `pc9821_block_io` instance instead of the shared engine is simpler and independent
but costs about 200 ALMs and 4 M10Ks more; the card shares the engine. At 95 % ALM use the fit, not this table, decides
(the timing rules in [`fitting.md`](fitting.md)).

## 4. What the Ra43 capture must provide

The reference card's BIOS defines the INT 1Bh answers. The Ra43 is a different machine (PCI, its
own main BIOS), so its capture settles the card's INT 1Bh semantics only; how our ROM is found and
called follows the Xe10's code (section 1.1). The kit follows
[`tools/hwprobe/README.md`](../tools/hwprobe/README.md): a new `scsirom` probe, the same binary on
the core (with our ROM) and on the Ra43, raw captures under `docs/probes/`. The ROM image itself
is the card maker's code and is never committed; only the facts read from it are.

1. **Identify the card.** Photographs of both sides; board name and part number; bus (C-bus or
   PCI); the SCSI chip's marking; DIP or jumper settings (ROM address, IRQ, DMA, host ID); the
   attached disk's model and capacity; the Ra43's BIOS version.
2. **The work area at the DOS prompt** (read only): 0:0460-0:048F, 0:04B0-0:04BF, 0:04D0-0:04DF,
   0:055C-0:055D, 0:0584, the INT 1Bh vector.
3. **Dump the ROM** from the segment at 0x4B2/0x4BA over the slots the table claims; a card that
   banks its ROM (the -55 class banks a 4 KiB window by register, MAME
   `src/devices/bus/pc98_cbus/pc9801_55.cpp:237-240`) needs its bank walk, card-specific once the
   card is known. Print the size and SHA-256.
4. **INT 1Bh answers**, every register and CF/ZF in and out, for DA 20h-27h and A0h-A7h (present
   and absent IDs): AH = 03 (the work area after), 04, 44, 84; 01; 06 at sector 0, 1, the last
   sector and one past it, in both address forms, with BX = 0, 512, 513 and a buffer crossing a
   64 KiB boundary; 07, 0F, 0A with each BH; 0C; the undefined AH values; the AH bit-7 and bit-4-6
   variants of read and sense. Writes (05) only behind `/WR`, on a scratch sector, read back and
   restored. Format (0D) is never run.
5. **DA Cx**, behind an opt-in flag and read-only: whether it answers, and INQUIRY, TEST UNIT
   READY, READ CAPACITY and MODE SENSE pages 3/4 through the sequence NP2kai models
   (`cbus/scsicmd.c:205-264`).
6. **Boot**: the boot device code the ROM's +0x15 accepts, 0:0584 after a SCSI boot, the order
   with a bootable IDE disk too, and the boot under each SETUP boot-device choice.
7. **Limits and timing**: the geometry the BIOS reports for the attached disk; whether it takes
   DX in the relative form; time for 1 and 64 sectors (ARTIC).
8. **Software**: which calls NEC FORMAT makes when it initialises a SCSI disk (an INT 1Bh log from
   a TSR, or from NP2kai with the same ROM); whether Windows 95 on the Ra43 loads a
   protected-mode driver for the card, and with it disabled runs the disk in compatibility mode.

**Resolving differences.** Where the Ra43 capture and NP2kai disagree, the capture wins (AGENTS.md
evidence order). An answer that is the card maker's own extension, not the SCSI BIOS interface, is
recorded and left out. Where the Ra43 machine and the Xe10 differ (scan, work area), the Xe10's
code wins, because our ROM runs under it. Each kept difference is a DIVERGE row in the ROM's bench.

## 5. The game-library disk

One large image on the card holds our boot loader, a menu, and every game's original disk image.
Choosing a game makes the core present that game's image on the drive its MGL uses, then restarts
the machine, so the game boots as from its own MGL.

**The MGL set** (the card layout: MGLs at the top, images under `games/PC9821/autolaunch/`): 181
launchers (169 at the top level, 12 English
ones), each loading one file with `<file delay="1" type="s" index="N" path="autolaunch/..."/>`:
133 `.hdi` and 3 `.img` hard disks on index 0, 24 `.d88` and 21 `.hdm` floppies on index 1,
2.6 GB in all. Every HDI has a 4096-byte header, 512-byte sectors, 8 heads and 17 sectors (the
layout the IDE BIOS boots), and the three raw images are whole 8 x 17 cylinders; the largest disk
is 512 MiB.

**Why the game disk stays on IDE.** A game's HDD image was made for the IDE BIOS: its IPL may
read fixed CHS addresses through INT 1Bh (the converter refuses such disks for that reason,
`tools/pc98_hdd_convert.py:49` "a game's own IPL that reads fixed"), its DOS was installed on an
8 x 17 geometry, and some programs reach the IDE ports. Presented as a SCSI disk it would not boot
"exactly as from its MGL". So the card serves only the container; the window makes **IDE unit 0**
read and write a sub-range of the container.

**The window** (page offsets 0x040-0x05F): BASE (sector), SIZE (sectors), TARGET (none, IDE unit
0, later floppy drive 0 or 1), APPLY (arm-then-go). Applying makes the target's requests go to the
card's slot at LBA + BASE, bounded by SIZE, and raises the same mount event a real mount raises
with the image's byte size, so `pc9821_hdd_image` parses the stored HDI header exactly as for its
own slot. That module already adds a per-image sector offset
(`pc9821_hdd_image.sv:172` `wire [31:0] hdr_secs`); the window is that offset plus BASE and a
slot select. The mount event takes the existing disk-change restart, which is required anyway: the IDE ROM finds its drives
only at POST.

**Reset behaviour.** The window survives the guest's own resets (the 0x534 reboot, `out 0xF0`, a
game's restart), so a game that reboots stays itself. It is cleared by the OSD reset, a core load,
and any mount or eject on the card's slot (the OSD reset returns to the menu;
there is no separate "reset game" entry); then the IDE drive is empty, `Auto` boot falls through
to the card (code 0x0C), and the menu returns. The library MGL loads only the container (index 5)
and leaves index 0 empty; with an IDE disk mounted it would boot first.

**Saves.** A game writes into its own region in place, as it writes its own image under its MGL.
The tool extracts any image back out (byte-identical to the stored file plus the game's writes),
and can keep a pristine copy per game for a reset of that game (doubling the space it takes).

**The container** (all ours, Apache):

| sectors | what |
|---|---|
| 0 | our IPL (the card ROM loads sectors 0-1, 1 KiB, to 1FC0:0000) |
| 1 | a PC-98 partition table naming one non-DOS partition over the whole image, so DOS and FORMAT leave it alone |
| 2-255 | the menu program |
| 256-2047 | the directory: a header and one record per entry (type, BASE, SIZE, format, the MGL path and file name, titles in ASCII and Shift-JIS, CRC-32 of the stored image, flags) |
| from 1 MiB | each image stored verbatim (HDI with its header, D88, HDM), each on a 1 MiB boundary |

The full set is about 2.9 GB with alignment, under FAT32's 4 GiB file limit.

**The menu** runs in text mode from INT 18h and the text RAM: the text RAM takes JIS codes and the
character generator draws them, so Japanese titles cost no font in the container. Titles come
from the MGL names; Japanese titles from an optional table the tool reads (it does not invent
them). Keys: cursor and page, first-letter jump, a language toggle, Enter to boot.

**The tool**, a new `pc98_library.py` in `tools/` (like `tools/pc98_hdd_convert.py`; runs on a
computer, never modifies its inputs): `build MGLDIR OUT.img [--titles FILE] [--pristine]`, `list`,
`extract`, `reset IMG ENTRY`, `--selftest`. It reads each MGL, resolves the path against the set's
`games/PC9821/` folder, classifies by index and by content (the core's own HDI, D88 and raw-size
rules), refuses CD (index 4) entries and multi-file entries with a message, and embeds the IPL and
menu, assembled from their sources under `firmware/`.

**Floppy games** (45 of 181), three options:

| option | cost | faithful? |
|---|---|---|
| F1: the same window on floppy drive 0 (the floppy requester's slot select and a 32-bit BASE on its 16-bit LBA, the mount event for `pc9821_fdd_media`) | RTL, about 150-250 ALMs | yes: the FDC and the BIOS see the game's own image; `Auto` boots floppies first |
| F2: the menu loads the boot sector and hooks INT 1Bh for DA 90h onto the container | ROM/tool only | no: games that program the FDC directly (loaders, protection) fail, and the hook costs memory |
| F3: floppy titles keep their own MGLs | none | yes |

F1 is the plan (phase 3), F3 until then. A game with several floppies also needs a way to change
disks from the menu or the OSD; that is part of phase 3.

**Phases**

| phase | what | RTL | ROM | tool |
|---|---|---|---|---|
| 0 | the Ra43 capture (section 4) | - | - | the `scsirom` probe |
| 1 | the card: page, requester, slot S5, ROM v1 (initialise, sense, read, write, verify, boot), the `boot1.rom` download | yes | yes | the ROM generator and its `--check` |
| 2 | the library for hard-disk games: window registers and IDE redirect, IPL, menu, container | about 80-150 ALMs | IPL, menu | `pc98_library.py` |
| 3 | floppy games (F1), disk change | about 150-250 ALMs | menu | `pc98_library.py` |
| 4 | DA Cx subset, more IDs and slots, anything past 8 GiB the capture allows | per need | yes | - |

## 6. Risks and open questions

Tags as in [`todo/README.md`](../todo/README.md).

- **The card's INT 1Bh answers**: address forms, statuses, register preservation, timing, the
  geometry it reports. CAPTURE-PENDING (section 4).
- **DA Cx**: whether NEC FORMAT or Windows 95 setup needs direct SCSI commands. CAPTURE-PENDING.
  Until then the tool can ship a pre-partitioned, pre-formatted blank disk, so FORMAT is not
  needed to start.
- **Memory managers**: whether NEC EMM386 `/UMB` and VEM486 `/U` leave 0xD0000-0xD2FFF alone with
  the card present (today that range reads FF on the core, so they may already map UMBs there).
  UNVERIFIED; checked on a card in phase 1, with the exclusion switch documented if needed.
- **Windows 95 compatibility mode** on a disk no protected-mode driver claims. UNVERIFIED.
- **The option-ROM header byte at +0x0B and the slot-byte bits other than 6.** UNVERIFIED
  (INFERRED from the scan code, which reads neither).
- **FAT16 partition size under NEC MS-DOS on the card.** UNVERIFIED (no in-tree reference).
- **The 8 GiB ceiling** holds unless the capture shows a wider form. CAPTURE-PENDING.
- **Area and timing** at 95 % ALM use: the estimate is a reading. NEEDS RE-VERIFICATION by a fit.
- **The Xe10 boot menu with up to 16 partitions.** UNVERIFIED (INFERRED). Nothing in
  `docs/probes/` or [`bios-setup.md`](bios-setup.md) captures such a menu, and a search of the
  Xe10 ROM banks for partition words in Shift-JIS finds only SETUP's boot-device texts. What the
  tree does know: the partition table in sector 1 holds 16 entries on 512-byte media
  (`tools/pc98_hdd_convert.py:18` "16 on 512-byte media"), and NEC disks carry a boot-menu loader
  at byte 1024 (`tools/pc98_hdd_convert.py:21` "the NEC boot-menu loader"), i.e. disk code, so
  the menu is most likely that loader's and not the ROM's. A
  screenshot of the menu with the INT 1Bh reads logged under it would settle it. It does not bind
  the library, whose own IPL lists every entry; a loader on a SCSI disk works through the card if
  it takes its DA from 0:0584.
- **Design**: the OSD reset returns to the menu (section 5); the card shares
  the one block engine as a third requester (section 3); the ROM, IPL and menu are committed as
  generated byte arrays with a `--check` against their NASM sources, and the card's ROM ships as
  `boot1.rom`, so the pack is not changed and building one needs no assembler.
