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
track's own order. NP2kai returns stat as the read's result, as it does byStatus for an NFD. A disk
has one medium.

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
- an NFD r1 track's special-read entries;
- the ST0/ST1/ST2 bytes of a sector whose status is not 0 (the status itself is kept);
- sectors of a second medium on one disk;
- tracks past the D88's 164.
