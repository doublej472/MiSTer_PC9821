# Floppy image formats: what the core reads and what tools/images/fdconv.py converts

The byte layouts behind `tools/images/fdconv.py` and `src/pc9821/storage/pc9821_fdd_media.sv`, and what
a conversion to D88 loses. The user's view is [`user/images.md`](../user/images.md) ("Formats").

## What the core reads

- D88.
- Raw images. The file size picks the layout.
- An FDI whose header is a whole number of 512-byte blocks, with 256-, 512- or 1024-byte sectors, on a
  2DD, 2HD or 1.44 MB type.

`fdconv.py` converts everything else, and also an FDI the core mounts. It recognises the input by
content, never by name. Each reader follows NP2kai's.

## FORMAT TRACK on each image

The controller takes four ID bytes per sector over DMA on every image, as the Xe10 does
(`docs/probes/XAUTO2-XE10-FDW.TXT` FMT74H0 `dmacnt=FFFF`), and fills each sector with D.

| image | what is stored | refused with IC0, NW |
|---|---|---|
| D88 | the track is rebuilt in place: each ID's own C, H, R, N in the given order, so interleave, repeated or foreign IDs read back | the new track is larger than the track's extent in the file, the track has no pointer or shares its data with another, SC = 0, or the mode is not the disk's density |
| raw, FDI | sectors 1 to SC of the track in file order; the IDs are dropped, as in NP2kai | N, the 2HD/2DD mode or the rate differ from the image's layout |

- A raw track keeps its old bytes past SC, and a FORMAT with more sectors than the track holds stops at the
  track's end and answers normally.
- A track's extent runs from its pointer to the next higher track pointer, or to fd_size for the last
  track, as NP2kai's nexttrackptr (`diskimage/fd/fdd_d88.c`). Bytes past the track's sectors are room a new
  layout can use.
- A saved disk's density does not change (the owner's decision). A D88 FORMAT is taken only in the disk's
  own mode: 2DD on fd_type 0x00 and 0x10, 2HD at 360 rpm on a type with minor 0 (0x20, 0x30), and 2HD at
  300 rpm (1.44 MB) on a type with a minor (0x21). Any other mode answers IC0, NW. Any layout inside the
  density is taken when it fits the track's extent. NP2kai formats in any mode and then refuses the disk
  in the other one (`fdd_diskaccess_d88`). The Xe10 formats 2DD on 2HD media on the same cylinders and the
  track then reads only in 2DD mode (`docs/probes/FD2DD-XE10.TXT`); a D88 has no per-track density, so the
  core keeps the refusal (the owner's decision, [`known-differences.md`](known-differences.md)).
- A protected medium (D88 header bit 4 or a read-only mount) answers IC0, NW and takes no byte.
- Neither image grows.

### Room for a new layout

The largest track a FORMAT writes is 10,560 bytes: records are added while the track stays under NP2kai's
`D88TRACKMAX` of 10,600 bytes (`fdd_d88.c:709`), and 20 x (16 + 512) is the largest such track. The bound is
the same on every medium. Common layouts, each a record of 16 + the sector size:

| medium | layout | bytes |
|---|---|---|
| 2HD | 8 x 1024 / 9 x 1024 / 10 x 1024 | 8,320 / 9,360 / 10,400 |
| 2HD | 15 x 512 / 18 x 512 (1.44 MB) / 20 x 512 | 7,920 / 9,504 / 10,560 |
| 2HD | 26 x 256 | 7,072 |
| 2DD | 8 x 512 / 9 x 512 / 10 x 512 | 4,224 / 4,752 / 5,280 |
| 2DD | 16 x 256 / 5 x 1024 | 4,352 / 5,200 |

`fdconv.py --new` gives every D88 track an extent of 10,560 bytes, so any FORMAT the core takes fits (2HD
1,626,928 bytes, 2DD and 1.44 MB 1,690,288; `--tight` gives each track only its own layout). `fdconv.py
--repad IN OUT` copies a D88 with the same room. Each track's old extent is copied byte for byte and zeros
follow, up to 10,560 bytes, so a larger track keeps its size. The header keeps every byte but fd_size and the
track table (`--writable` also clears the protect bit). Absent tracks stay absent, and tracks that share a
pointer still share it. 164 tracks with room take 1,732,528 bytes, under the 2,000,000 the core mounts. When
oversized tracks would push the file past that, the room is lowered to the most that fits, and the tool names
the largest layout above that still fits. Data that runs past a track's extent, a track pointer inside the
header, or a file over 2,000,000 bytes is refused.

## Reader layouts

In all of them a track number is cylinder x 2 + head, 128 << N is the sector size, and LE16/LE32 are
little-endian.

### VIRTUAL98 FDD

A `.fdd` with a header (NP2kai `fdd_vfdd.c`, `fdd_head_vfdd.h`).

| offset | field |
|---|---|
| 0 | "VFD1.00" or "VFD1.01", 8 bytes, NUL-terminated |
| 8 | memo, 128 bytes |
| 136 | write_protect, LE16 |
| 138 | spdrv, LE16 |
| 140 | dummy, 80 bytes |
| 220 | `_VFDD_ID id[160][26]`, 12 bytes each: C H R N D DDAM flMF flHD, dataPoint LE32 |

- Entry [t][i] is slot i of track t. C = 0xFF means no sector.
- dataPoint is the data's file offset. 0 or 0xFFFFFFFF means a sector filled with its D byte.
- The medium is 2HD when id[0][0].flHD is set, 1.44 MB when id[0][17] has flMF = 1 and flHD = 1, else
  2DD.
- The special-read data of spdrv is not carried. NP2kai's reader does not use it either.

### FDI

Anex86 (NP2kai `fdd_xdf.c`). The header is 32 bytes of LE32 fields: dummy, fddtype, headersize,
fddsize, sectorsize, sectors, surfaces, cylinders.

- NP2kai accepts a power-of-two sector size of 128..16384, 1..255 sectors, 2 surfaces, 1..127
  cylinders, and a file of exactly headersize plus the data.
- The data is raw: by cylinder, head 0 then 1, sectors 1..n.

| fddtype & 0xF0 | medium |
|---|---|
| 0x10, 0x70, 0xF0 | 2DD |
| 0x30, 0xB0 | 1.44 MB |
| 0x50, 0xD0 | 2D |
| 0x90 | 2HD |

### NFD r0

T98-Next (NP2kai `fdd_nfd.c`, `fdd_head_nfd.h`).

| offset | field |
|---|---|
| 0 | "T98FDDIMAGE.R0\0" |
| 0x110 | dwHeadSize, LE32: where the data starts |
| 0x114 | flProtect |
| 0x115 | byHead, 1 or 2 |
| 0x120 | `NFD_SECT_ID si[163][26]`, 16 bytes each: C H R N flMFM flDDAM byStatus ST0 ST1 ST2 byPDA |

C = 0xFF means no sector. The data runs through the table in order, 128 << N bytes per present sector.

### NFD r1

"T98FDDIMAGE.R1\0", then the same first 0x116 bytes as r0.

| offset | field |
|---|---|
| 0x120 | dwTrackHead[164]: the file offset of each track's info, 0 = no track |
| 0x3B0 | dwAddInfo, must be 0 |

At a track's offset:

1. a 16-byte `NFD_TRACK_ID1`: wSector and wDiag, LE16;
2. wSector 16-byte `NFD_SECT_ID1`: C H R N flMFM flDDAM byStatus ST0 ST1 ST2 byRetry byPDA;
3. wDiag 16-byte `NFD_DIAG_ID1`: Cmd C H R N byStatus ST0 ST1 ST2 byRetry dwDataLen byPDA.

The data starts at dwHeadSize, with tracks in the order of their info offsets. Within a track each
sector holds byRetry + 1 copies of its bytes. Then each special-read entry holds byRetry + 1 copies of
dwDataLen bytes.

### D88

Also accepted as input, to make a raw `.hdm` of a plain D88 (NP2kai `fdd/d88head.h`). The header is
0x2B0 bytes.

| offset | field |
|---|---|
| 0 | name, 17 bytes, then 9 reserved |
| 0x1A | protect, bit 4 |
| 0x1B | fd_type: 0x00 2D, 0x10 2DD, 0x20 2HD. The core also takes 0x30 as 2HD; NP2kai rejects it |
| 0x1C | fd_size, LE32 |
| 0x20 | trackp[164], LE32, 0 = no track |

A track is a run of 16-byte `_D88SEC` headers, each followed by its data:

| offset | field |
|---|---|
| 0 | C H R N |
| 4 | sectors, LE16 |
| 6 | mfm_flg: 0x00 MFM, 0x40 FM |
| 7 | del_flg: 0x10 deleted |
| 8 | stat |
| 13 | rpm_flg |
| 14 | size, LE16 |

## What a D88 can hold

Each sector keeps its ID, MFM/FM, deleted mark, result code (stat) and one copy of the data, in the
track's own order. A disk has one medium.

stat is the BIOS's INT 1Bh answer to the dumper's read (NP2kai bios/bios1b.c:521 `ret_ah =
fddlasterror`). The core's controller answers a data read of such a sector as MAME's uPD765 does
(upd765.cpp read_data_continue, read_track_continue), and as the Xe10 does where it was measured
(`docs/probes/XAUTO2-XE10-FDW.TXT`, rows XR_R6 to XRIDS):

| stat | the read | ST0 / ST1 / ST2 |
|---|---|---|
| 0xB0 data CRC | moves the sector, then ends; READ DIAGNOSTIC goes on | 40 / 20 / 20 |
| 0xA0 ID CRC | ends at once, moves nothing; READ DIAGNOSTIC moves it and goes on | 40 / 20 / 00 |
| 0xC0 no data | ends after two index pulses | 40 / 04 / 00 |
| 0xE0 no ID mark | ends after two index pulses | 40 / 01 / 00 |
| 0xF0 no data mark | ends at once, moves nothing | 40 / 01 / 01 |
| 0x10, or del_flg set | moves the sector; READ DATA ends there with SK clear and skips it unread with SK set; READ DIAGNOSTIC goes on | 00 / 00 / 40 |

READ DELETED DATA reverses the deleted case. A data command reads the cylinder the last SEEK or RECALIBRATE left
the head on and never moves it to its C (`docs/probes/XE10FD-XE10-F2A.TXT` rows RCCSEL_A to RCCSEL_C). A
search that fails after passing a header of another cylinder adds ST2 WC (0x10), or BC (0x02) alone for a header
with C = 0xFF; a search that meets no header of the command's density answers ST1 MA (01). READ DIAGNOSTIC reads the track's sectors in their order from the
first, whatever R says, counts them against EOT past the track's last, skips and counts a deleted one under SK,
steps R and sets ST1 ND once an ID differs from the expected one (`docs/probes/XE10FD-XE10-FDW.TXT`, rows
XRTK_R3 to NOIDRD78). An FM FORMAT writes its sectors with mfm_flg 0x40. READ ID answers each
header's own C, H, R and N. A sector's data is read only up to its size. WRITE DATA and WRITE DELETED
DATA rewrite the header's del_flg (0x00 or 0x10) and drop a stat of 0x10, 0xB0 or 0xF0.

How the converter writes the special cases:

- **1.44 MB:** fd_type 0x21 with rpm_flg 1 in every sector. NP2kai accepts nothing else.
- **Sectors of mixed rpm** (an NFD whose PDAs mix 0x90 and 0x30): type 0x21, each sector with its own
  rpm_flg.
- **More than 40 sectors on a track:** written with a message, because NP2kai scans only the first 40.
- **Raw `.hdm`:** carries no write-protect flag, and the converter says so.
- **2D disk:** converted with a message that the core reads cylinder 0 only.

A D88 cannot hold the following. A conversion that would drop any of it is refused unless `--lossy` is
given, and the message lists what goes:

- an NFD r1 sector's retry copies (weak-bit protection): only the first is kept;
- an NFD r1 track's special-read entries, except two kinds. A read of a sector the track lists, with
  the same status and data, adds nothing. A read of an ID the track does not list (a hidden sector)
  becomes a sector with its status and data, when its copies agree, its ST1/ST2 are the ones the
  core gives its command for that status, and it is not a READ DIAGNOSTIC that found no ID. An entry
  records no mark: the sector takes the one its command reads, or the other when ST2 CM is set, and a
  status 0x10 that reports only that CM is written as 0;
- the ST0/ST1/ST2 bytes of a sector whose status is not 0, unless its ST1/ST2 are the ones the core
  gives for that status (the status itself is kept);
- sectors of a second medium on one disk;
- tracks past the D88's 164.
