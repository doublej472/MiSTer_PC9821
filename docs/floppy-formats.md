# Floppy image formats: what the core reads and what tools/fdconv.py converts

The reference behind `tools/fdconv.py` and `src/pc9821/storage/pc9821_fdd_media.sv`. The user's
view is [`user/images.md`](user/images.md) ("Formats").

## What the core reads

D88; raw images whose file size picks the layout; and an FDI whose header is a whole number of
512-byte blocks and whose sectors are 256, 512 or 1024 bytes on a 2DD/2HD/1.44 MB type. Every
other FDI, and everything else, is converted by `fdconv.py` (an FDI the core mounts converts too).
The converter recognises the input from the file's contents, never its name. Each reader follows
NP2kai's (the project's software reference).

## Reader layouts

**VIRTUAL98 FDD** (`.fdd` with a header; NP2kai `diskimage/fd/fdd_vfdd.c` `fdd_set_vfdd`, layout
`fdd_head_vfdd.h`). verID "VFD1.00" or "VFD1.01" (8 bytes, NUL-terminated), memo[128],
write_protect (LE16), spdrv (LE16), dmy[80] = 220 bytes; then `_VFDD_ID id[160][26]`, 12 bytes
each: C H R N D DDAM flMF flHD and dataPoint (LE32). Entry [t][i] is slot i of physical track
t = cylinder x 2 + head (`fdd_read_vfdd` seeks `trk = (fdc.treg[fdc.us] << 1) + fdc.hd` and
searches id[trk][i].R); C = 0xFF is no sector. A dataPoint of 0 or 0xFFFFFFFF means a sector
filled with its D byte (`FillMemory(fdc.buf, secsize, ...D)`); otherwise 128 << N bytes are read
from it. The medium is 2HD when id[0][0].flHD is set, 1.44 MB (rpm 1) when id[0][17] has flMF == 1
and flHD == 1, else 2DD. The special-read data of spdrv is not used by NP2kai's reader either and
is not carried.

**FDI** (Anex86; NP2kai `diskimage/fd/fdd_xdf.c` `fdd_set_fdi`). A 32-byte header of LE32 fields:
dummy, fddtype, headersize, fddsize, sectorsize, sectors, surfaces, cylinders. NP2kai accepts a
power-of-two sector size of 128..16384, 1..255 sectors, surfaces == 2, 1..127 cylinders, and a file
of exactly headersize + the data. The data is raw, cylinder by cylinder, head 0 then 1, sectors
1..n. fddtype & 0xF0: 0x10/0x70/0xF0 2DD, 0x30/0xB0 1.44 MB, 0x50/0xD0 2D, 0x90 2HD.

**NFD r0** (T98-Next; NP2kai `diskimage/fd/fdd_nfd.c` `fdd_set_nfd`, layout `fdd_head_nfd.h`).
"T98FDDIMAGE.R0\0", comment[0x100], dwHeadSize (LE32 at 0x110), flProtect (0x114), byHead (0x115,
1 or 2), then `NFD_SECT_ID si[163][26]` at 0x120, 16 bytes each: C H R N flMFM flDDAM byStatus ST0
ST1 ST2 byPDA. Slot [t][i] is physical track t = C x 2 + H (the reader's
"NFDのトラック番号はC/Hの物理スロット"); C = 0xFF is no sector. The data starts at dwHeadSize and
runs through the table in order, 128 << N bytes per present sector.

**NFD r1.** "T98FDDIMAGE.R1\0", the same first 0x116 bytes, dwTrackHead[164] at 0x120 (the file
offset of each physical track's info, 0 = no track), dwAddInfo at 0x3B0 (must be 0). At a track's
offset: wSector, wDiag (LE16, a 16-byte NFD_TRACK_ID1), then wSector 16-byte NFD_SECT_ID1 (C H R N
flMFM flDDAM byStatus ST0 ST1 ST2 byRetry byPDA) and wDiag 16-byte NFD_DIAG_ID1 (Cmd C H R N
byStatus ST0 ST1 ST2 byRetry dwDataLen byPDA). The data starts at dwHeadSize; tracks follow in the
order of their info offsets (the reader sorts them: "データ部はトラック情報がヘッダに格納された物理順に並ぶ");
within a track each sector holds (byRetry + 1) copies of 128 << N bytes, then each special-read
entry (byRetry + 1) copies of dwDataLen bytes.

**D88** (also accepted, to make a raw .hdm of a plain D88; NP2kai `fdd/d88head.h` and
`diskimage/fd/fdd_head_d88.h`). A 0x2B0-byte header: name[17], reserved[9], protect (0x1A, bit 4),
fd_type (0x1B: 0x00 2D, 0x10 2DD, 0x20 2HD; the core also takes 0x30 as 2HD, which NP2kai rejects), fd_size (LE32 0x1C), trackp[164] (LE32 0x20, 0 = no
track, index C x 2 + H); each track a run of a 16-byte `_D88SEC` (c h r n, sectors LE16, mfm_flg
0x00 MFM / 0x40 FM, del_flg 0x10 deleted, stat, 5 reserved, rpm_flg at +13, size LE16 at +14) and
its data.

## What a D88 can hold

Per sector: its ID (C H R N), MFM/FM, the deleted mark, the BIOS result code (stat, which NP2kai's
D88 read returns as the result: `fdd_read_d88` `fddlasterror = p->stat;`, as its NFD read returns
byStatus: `fdd_read_nfd` `fddlasterror = id->byStatus;`), and one copy of the data, in the track's
own sector order. One medium per disk. A 1.44 MB disk is written as fd_type 0x21 with rpm_flg 1 in
every sector: NP2kai's `rpmcheck` (`fdd_d88.c`) accepts a 2HD sector at rpm 1 only when the type's
minor nibble is non-zero and the sector's rpm_flg is 1.
A disk of 2HD sectors that differ in rpm (an NFD whose PDAs mix 0x90 and 0x30) is written as
type 0x21 with each sector's own rpm_flg. A track of more than 40 sectors is written with a
message: NP2kai's D88 reader scans only the first 40 (`fdd_d88.c`, `for (sec=0; sec<40; )`). A raw
.hdm carries no write-protect flag, which the converter says; a 2D disk converts with a message
that the core reads cylinder 0 only.

Not representable, so dropped (a conversion that would drop any of it is refused unless
`--lossy` is given, and the message lists what): an NFD r1 sector's retry copies (byRetry > 0,
weak-bit protection: only the first copy is kept), its special-read entries (wDiag > 0), the
ST0/ST1/ST2 bytes of a sector whose status is not 0 (the status itself is kept), sectors of a
second medium on one disk, and tracks past the D88's 164.
