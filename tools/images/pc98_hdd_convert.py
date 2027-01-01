#!/usr/bin/env python3
"""Convert a PC-98 hard-disk image (SASI 256-byte or IDE 512-byte, any geometry) into an
image the core's IDE BIOS boots: 512-byte sectors, 8 heads x 17 sectors per track.

The ROM IDE BIOS addresses the disk as 8 heads x 17 sectors, 512-byte sectors (NP2kai
cbus/ideio.c: `if (sxsi->surfaces != 8 || sxsi->sectors != 17) {` turns it off otherwise).

WHAT A PC-98 DISK HOLDS (verified on NEC MS-DOS 5.0/6.2 images; the IPL and boot-sector
roles below are read from their code, which this tool never copies into itself):

  byte 0       the IPL ("IPL1" at +4), 256 bytes of code; 55 AA at +0xFE (and at +0x1FE on
               512-byte media). It asks the BIOS for the sector length (INT 1Bh AH=84h) and
               reads by relative sector number, so the same code runs on both sector sizes.
  sector 1     the partition table: 32-byte entries (FreeBSD sys/diskpc98.h `struct
               pc98_partition`): +0 mid (bit 7 bootable), +1 sid (bit 7 active; 0x81 FAT12,
               0x91/0xA1 FAT16, 0xE1 FAT32), +4 IPL sector/head/cylinder(16), +8 start
               sector/head/cylinder(16), +12 end sector/head/cylinder(16), +16 name. One
               sector of it: 8 entries on 256-byte media, 16 on 512-byte media. NEC FDISK
               starts and ends partitions on cylinder boundaries and writes the end as
               (cylinder, 0, 0) with the cylinder INCLUSIVE.
  byte 1024    the NEC boot-menu loader (the IPL reads 0x1C00 bytes from relative sector
               4 on 256-byte media or 2 on 512-byte media, i.e. byte 1024 either way).
  partition    a FAT boot sector whose BPB carries bytes per LOGICAL sector (1024 on NEC
               DOS hard disks), sectors/track, heads and hidden sectors = the partition's
               start in PHYSICAL sectors; NEC's boot code also keeps, after the DOS 4 BPB,
               +0x3E u32 partition start (physical sectors), +0x42 u16 data-area offset
               (physical sectors), +0x44 u16 physical sector length; it reads IO.SYS by
               relative sector number from those three.

Because the FAT logical sector (1024 bytes) is a multiple of both physical sizes, the
filesystem itself does not change: the partition is copied byte for byte. Only the
addresses around it are rewritten:

  - the target geometry is 8 heads x 17 sectors x 512 bytes (--heads/--spt override);
  - each partition is placed at the first cylinder of the new geometry at or after its old
    byte offset (and after the previous one); its span is rounded up to whole cylinders;
  - the partition table moves to sector 1 of the new sector size, with every start/end/IPL
    CHS rewritten in the new geometry (end written in the source's convention);
  - each FAT boot sector gets the new sectors/track, heads and hidden sectors, and, where
    the NEC fields hold the values described above, the new +0x3E/+0x42/+0x44;
  - the IPL sector gets 55 AA at +0x1FE; the loader bytes from 1024 up to the first
    partition are copied at the same byte offsets.

LIMITS. A filesystem whose logical sector is smaller than 512 bytes cannot sit on 512-byte
media unchanged (reported, not converted). A FAT32 partition (sid 0xE1, or a BPB whose 16-bit
sectors-per-FAT is 0 with a 32-bit count at +0x24) is refused before anything is written: its
BPB and NEC fields sit at other offsets and the verifier reads only FAT12/16 (no FAT32
partition occurs in a survey of 1679 PC-98 HDI/NHD images, all FAT12/16). A non-FAT partition
is relocated unpatched (a warning names it). A disk with no NEC partition table (a game's own IPL that reads fixed
CHS addresses through INT 1Bh) is refused, since nothing says where its data must go.

SAFETY. The output is written to a temporary file in DST's directory, read back and verified,
and only then renamed to DST (os.replace); a failed conversion or verify leaves nothing under
DST's name and an existing DST untouched. DST may not be SRC or a link to it, even with --force.

COPYRIGHT. No NEC code is embedded: the IPL, loader and boot sectors come from the input
image, or (--ipl-from) from a user-supplied donor image with 512-byte sectors.

A BLANK DISK (--new SIZE DST). Writes an empty disk in the layout above: 512-byte sectors, 8
heads x 17 sectors, so its size is a whole number of 69,632-byte cylinders. SIZE is megabytes
(`40`, `40M`, `40MB`) or cylinders (`600c`, `600cyl`). Megabytes become cylinders by NP2kai's
own rule for a new IDE disk in this layout (fdd/newdisk.c hddsize2CHS: `*C = size;` with
`size = (FILELEN)hddsizeMB * 15;`, `*H = 8;`, `*S = 17;`, `*SS = 512;`), so `40` is 600
cylinders (41,779,200 bytes). The limits:
  - at least 1 MB (15 cylinders), NP2kai's lower bound (newdisk.c: `(hddsize < 1)` is refused);
  - at most 65,535 cylinders (4,563,333,120 bytes). The cylinder is a 16-bit number at every
    level the disk is addressed through: the ATA task file (cylinder low/high registers), the
    IDENTIFY current-cylinders word 54, which the core saturates at 0xFFFF
    (src/pc9821/storage/pc9821_ata.sv `current_cylinders <= (|div_quotient_next[31:16]) ?
    16'hFFFF`), and the BIOS disk call's 16-bit cylinder (NP2kai's 8x17 rule stops at 4351 MB
    = 65,265 cylinders for the same reason: `if(hddsizeMB <= 4351){`). The machine's own
    drive is 57,945 cylinders in this layout (docs/probes/IDE.TXT, IDENTIFY w54=E259). A
    megabyte SIZE is held to NP2kai's 4351.
The disk is all zeros: no IPL and no partition table. The BIOS does not boot from it (it starts
the floppy instead); NEC MS-DOS's FORMAT, run from a DOS boot floppy, partitions it, formats
it and writes the system. An image over 4 GiB - 1 byte (more than 61,680 cylinders) does not
fit on a FAT32-formatted SD card (exFAT holds it); the tool says so. A `.hdi` DST gets the
4096-byte HDI header, any other name a raw image. An HDI holds at most 61,680 cylinders
(4112 MB): its DataSize field is 32 bits, so a larger `.hdi` is refused (a raw image holds it). The image is written to a temporary file
beside DST and renamed only when complete; an existing DST is refused without --force. The
zeros are not held in memory (the file is extended, not written byte by byte), so any size
runs in a few MB of RAM.

Usage:
  tools/images/pc98_hdd_convert.py --new 500 BLANK.img     # a blank 500 MB disk (7500 cylinders)
  tools/images/pc98_hdd_convert.py --new 1000c BLANK.img   # a blank 1000-cylinder disk
  tools/images/pc98_hdd_convert.py SRC.hdi DST.hdi        # convert (DST .hdi -> HDI, else raw)
  tools/images/pc98_hdd_convert.py SRC DST --ipl-from DONOR.hdi
  tools/images/pc98_hdd_convert.py --info IMG [IMG...]    # header, partition table, BPBs
  tools/images/pc98_hdd_convert.py --survey IMG [IMG...]  # one classification line per image
  tools/images/pc98_hdd_convert.py --verify SRC DST       # every file in every FAT partition matches
                                                   # (a raw DST: 512-byte sectors, --heads x --spt)
  tools/images/pc98_hdd_convert.py --selftest             # synthetic SASI/IDE images round-trip

Inputs: HDI (Anex86/NP2), NHD (T98-NEXT), or a raw image with --src-geometry SS,H,S. An
HDI's header may be any size of at least 32 bytes (its own +8 field); an HDI output always has
the 4096-byte header, so SRC.hdi -> DST.hdi also turns an HDI whose header is not whole 512-byte
sectors (which the core does not read) into one it does, with the files unchanged.
Python 3.9 compatible.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import struct
import sys
import tempfile

HDI_HEADER = 4096
NHD_SIG = b"T98HDDIMAGE.R0\x00"

FAT_SIDS = {0x81: "FAT12", 0x91: "FAT16", 0xA1: "FAT16L", 0xE1: "FAT32"}


class ConvertError(Exception):
    pass



class Image:
    """A disk image's data area plus its geometry."""

    def __init__(self, data, ss, heads, spt, cyls, fmt, hddtype=0):
        self.data = data
        self.ss = ss
        self.heads = heads
        self.spt = spt
        self.cyls = cyls
        self.fmt = fmt
        self.hddtype = hddtype

    @property
    def cyl_bytes(self):
        return self.heads * self.spt * self.ss

    def chs_to_lba(self, c, h, s):
        return (c * self.heads + h) * self.spt + s


def load_image(path, src_geometry=None):
    with open(path, "rb") as f:
        raw = f.read()
    if raw[:15] == NHD_SIG:
        if len(raw) < 0x11E:
            raise ConvertError("%s: truncated NHD header (%d bytes)" % (path, len(raw)))
        hsize, cyls = struct.unpack_from("<II", raw, 0x110)
        heads, spt, ss = struct.unpack_from("<HHH", raw, 0x118)
        if hsize < 0x11E or hsize > len(raw):
            raise ConvertError("%s: invalid NHD header size %d (file %d bytes)"
                               % (path, hsize, len(raw)))
        if ss <= 0 or heads <= 0 or spt <= 0:
            raise ConvertError("%s: invalid NHD geometry %d/%d/%d" % (path, ss, heads, spt))
        return Image(raw[hsize:], ss, heads, spt, cyls, "nhd")
    if src_geometry is None and len(raw) > HDI_HEADER and raw[:4] == b"\0\0\0\0":
        (_, hddtype, hsize, dsize, ss, spt, heads, cyls) = struct.unpack_from("<8I", raw, 0)
        if hsize >= 32 and ss in (256, 512, 1024) and 0 < heads < 256 and 0 < spt < 256:
            if hsize + dsize > len(raw):
                raise ConvertError("%s: truncated HDI image (header %d + data %d > file %d bytes)"
                                   % (path, hsize, dsize, len(raw)))
            return Image(raw[hsize:hsize + dsize], ss, heads, spt, cyls, "hdi", hddtype)
    if src_geometry is None:
        raise ConvertError("%s: not an HDI/NHD image; give --src-geometry SS,HEADS,SPT for "
                           "a raw image" % path)
    ss, heads, spt = src_geometry
    if ss <= 0 or heads <= 0 or spt <= 0:
        raise ConvertError("%s: --src-geometry values must be positive (got %d,%d,%d)"
                           % (path, ss, heads, spt))
    return Image(raw, ss, heads, spt, len(raw) // (ss * heads * spt), "raw")


# HDI DataSize (+0x0C) is 32 bits: NP2kai fdd/sxsihdd.h `UINT8 hddsize[4];`.
HDI_DATA_MAX = 2 ** 32 - 1


def hdi_header(datasize, ss, spt, heads, cyls):
    if datasize > HDI_DATA_MAX:
        raise ConvertError("an HDI holds at most %d data bytes (its DataSize field is 32 bits; "
                           "%d cylinders of 8 x 17 x 512): this disk is %d bytes. Write a raw "
                           "image instead (a name not ending in .hdi, or --format raw)"
                           % (HDI_DATA_MAX, HDI_MAX_CYLS, datasize))
    hdr = struct.pack("<8I", 0, 0, HDI_HEADER, datasize, ss, spt, heads, cyls)
    return hdr + b"\0" * (HDI_HEADER - len(hdr))



class Part:
    def __init__(self, idx, raw):
        self.idx = idx
        self.raw = bytes(raw)
        (self.mid, self.sid, _, _, self.ipl_s, self.ipl_h, self.ipl_c,
         self.s_s, self.s_h, self.s_c, self.e_s, self.e_h, self.e_c) = \
            struct.unpack_from("<BBBBBBHBBHBBH", raw, 0)
        self.name = raw[16:32].rstrip(b"\0 ").decode("shift_jis", "replace")

    @property
    def empty(self):
        return self.mid == 0 and self.sid == 0

    def nec_end(self):
        return self.e_h == 0 and self.e_s == 0


def read_ptable(img):
    """Entries of the sector-1 partition table (one sector: 8 or 16 entries)."""
    n = min(img.ss, 512) // 32
    base = img.ss
    out = []
    for i in range(n):
        p = Part(i, img.data[base + 32 * i: base + 32 * i + 32])
        if not p.empty:
            out.append(p)
    return out


def part_extent(img, p):
    """(start byte, end byte exclusive) of a partition in its own geometry."""
    start = img.chs_to_lba(p.s_c, p.s_h, p.s_s) * img.ss
    if p.nec_end():
        end = (p.e_c + 1) * img.cyl_bytes
    else:
        end = (img.chs_to_lba(p.e_c, p.e_h, p.e_s) + 1) * img.ss
    return start, min(end, len(img.data))


class BPB:
    def __init__(self, sec):
        self.ok = False
        if len(sec) < 0x40:
            return
        self.jmp = sec[0]
        (self.bps, self.spc, self.rsv, self.nfat, self.rootent, self.tot16, self.media,
         self.spf, self.spt, self.heads, self.hidden) = struct.unpack_from("<HBHBHHBHHHI", sec, 11)
        self.tot32 = struct.unpack_from("<I", sec, 0x20)[0]
        self.oem = sec[3:11].decode("ascii", "replace")
        self.extsig = sec[0x26]
        self.sec = bytes(sec[:0x48])
        self.nec_start, self.nec_data, self.nec_ss = struct.unpack_from("<IHH", sec, 0x3E)
        jump_ok = sec[0] == 0xE9 or (sec[0] == 0xEB and sec[2] == 0x90)
        shape_ok = (jump_ok and self.bps in (128, 256, 512, 1024, 2048) and self.spc
                    and self.spc & (self.spc - 1) == 0 and self.nfat in (1, 2)
                    and self.rsv >= 1)
        self.ok = bool(shape_ok and self.spf > 0)
        # FAT32: Microsoft FAT spec, BPB_FATSz16 = 0, BPB_FATSz32 at +0x24, root entries 0.
        self.spf32 = struct.unpack_from("<I", sec, 0x24)[0]
        self.fat32 = bool(shape_ok and self.spf == 0 and self.spf32 > 0 and self.rootent == 0)

    @property
    def total(self):
        return self.tot16 or self.tot32

    @property
    def jump_target(self):
        """Offset the boot sector's first instruction jumps to (where its code starts)."""
        if self.sec[0] == 0xEB:
            return self.sec[1] + 2
        return (struct.unpack_from("<H", self.sec, 1)[0] + 3) & 0xFFFF

    def data_start(self):
        """Byte offset of the data area from the boot sector."""
        root = (self.rootent * 32 + self.bps - 1) // self.bps
        return (self.rsv + self.nfat * self.spf + root) * self.bps

    def nec_offset(self, ss, start_lba):
        """Where NEC's boot code keeps (u32 partition start, u16 data-area offset, u16
        sector length), all in physical sectors: +0x3E after a DOS 4+ BPB (NEC DOS 5.0/6.2),
        +0x18 in NEC DOS 3.3, whose BPB stops at sectors-per-FAT and whose boot code reads
        the root directory from (+0x18) + 1 + 2 * sectors-per-FAT. None when neither holds
        values consistent with this partition."""
        for off in (0x3E, 0x18):
            st, data, pss = struct.unpack_from("<IHH", self.sec, off)
            if pss == ss and st == start_lba and data * ss == self.data_start():
                return off
        return None

    def nec_fields(self, ss, start_lba):
        return self.nec_offset(ss, start_lba) is not None

    def fs_bytes(self):
        return self.total * self.bps



class Fat:
    """A minimal FAT12/16 reader over a partition's bytes (for --verify and the selftest)."""

    def __init__(self, buf):
        self.buf = buf
        b = BPB(buf[:512])
        if not b.ok:
            raise ConvertError("no FAT BPB")
        self.b = b
        self.fat_off = b.rsv * b.bps
        self.root_off = (b.rsv + b.nfat * b.spf) * b.bps
        self.data_off = b.data_start()
        self.clus = b.spc * b.bps
        nclus = (b.total * b.bps - self.data_off) // self.clus
        self.fat16 = nclus >= 4085

    def next(self, c):
        if self.fat16:
            v = struct.unpack_from("<H", self.buf, self.fat_off + 2 * c)[0]
            return None if v >= 0xFFF8 else v
        o = self.fat_off + c * 3 // 2
        v = struct.unpack_from("<H", self.buf, o)[0]
        v = v >> 4 if c & 1 else v & 0xFFF
        return None if v >= 0xFF8 else v

    def chain(self, c):
        out, seen = bytearray(), set()
        while c is not None and 2 <= c and c not in seen:
            seen.add(c)
            o = self.data_off + (c - 2) * self.clus
            out += self.buf[o:o + self.clus]
            c = self.next(c)
        return bytes(out)

    def entries(self, raw):
        for i in range(0, len(raw) - 31, 32):
            e = raw[i:i + 32]
            if e[0] == 0:
                break
            if e[0] == 0xE5 or e[11] == 0x0F or e[11] & 0x08:
                continue
            name = e[0:8].rstrip(b" ")
            ext = e[8:11].rstrip(b" ")
            if name in (b".", b".."):
                continue
            if name[:1] == b"\x05":
                name = b"\xe5" + name[1:]
            full = (name + (b"." + ext if ext else b"")).decode("shift_jis", "replace")
            yield full, e[11], struct.unpack_from("<H", e, 26)[0], struct.unpack_from("<I", e, 28)[0]

    def walk(self):
        """{path: sha1 or '<dir>'} for every file and directory."""
        out = {}
        root = self.buf[self.root_off:self.data_off]
        stack = [("", root)]
        depth = 0
        while stack and depth < 100000:
            depth += 1
            prefix, raw = stack.pop()
            for name, attr, clus, size in self.entries(raw):
                path = prefix + "/" + name
                if attr & 0x10:
                    out[path] = "<dir>"
                    if clus >= 2:
                        stack.append((path, self.chain(clus)))
                else:
                    data = self.chain(clus)[:size] if clus >= 2 else b""
                    out[path] = hashlib.sha1(data).hexdigest() + ":%d" % size
        return out



def classify(img):
    """(class, notes) for one image, without converting it."""
    notes = []
    d = img.data
    if len(d) < 2 * img.ss:
        return "empty", notes
    if img.ss == 512 and img.heads == 8 and img.spt == 17:
        geo = "native"
    else:
        geo = "convert"
    ipl = d[4:8] == b"IPL1"
    parts = read_ptable(img)
    if not parts:
        return ("no-ptable" + ("" if ipl else "-noipl")), notes
    kinds = []
    for p in parts:
        start, end = part_extent(img, p)
        if start < img.ss * 2 or start >= len(d):
            kinds.append("badchs")
            continue
        b = BPB(d[start:start + 512])
        if b.fat32 or is_fat32_sid(p.sid):
            kinds.append("fat32")
            continue
        if not b.ok:
            kinds.append("nonfat(sid=%02x)" % p.sid)
            continue
        if b.bps < 512:
            kinds.append("bps%d" % b.bps)
        else:
            off = b.nec_offset(img.ss, start // img.ss)
            if off == 0x18:
                kinds.append("fat+nec33")
            elif b.hidden * img.ss != start:
                kinds.append("hidden-mismatch")
            else:
                kinds.append("fat" + ("+nec" if off else "") + ":" + b.oem.strip())
    notes.append(",".join(kinds))
    if any(k.startswith(("badchs", "bps", "fat32")) for k in kinds):
        return geo + "-blocked", notes
    if not any(k.startswith("fat") for k in kinds):
        return geo + "-nonfat", notes
    return geo + ("-ok" if ipl else "-noipl"), notes


def info(path, args):
    img = load_image(path, args.src_geometry)
    print("%s: %s, %d-byte sectors, %d heads x %d sectors x %d cylinders (%d bytes data)%s"
          % (path, img.fmt.upper(), img.ss, img.heads, img.spt, img.cyls, len(img.data),
             ", hddtype %d" % img.hddtype if img.fmt == "hdi" else ""))
    d = img.data
    print("  IPL: %s, 55AA@0x%X: %s" % ("IPL1" if d[4:8] == b"IPL1" else repr(d[:8]),
                                     img.ss - 2, d[img.ss - 2:img.ss] == b"\x55\xaa"))
    for p in read_ptable(img):
        start, end = part_extent(img, p)
        print("  part %d: mid=%02X sid=%02X %-6s start C%d/H%d/S%d end C%d/H%d/S%d ipl C%d/H%d/S%d"
              " bytes 0x%X-0x%X '%s'" % (p.idx, p.mid, p.sid, FAT_SIDS.get(p.sid & 0xF1, "?"),
                                         p.s_c, p.s_h, p.s_s, p.e_c, p.e_h, p.e_s,
                                         p.ipl_c, p.ipl_h, p.ipl_s, start, end, p.name))
        b = BPB(d[start:start + 512])
        if b.fat32:
            print("    FAT32 BPB (sectors per FAT %d): not supported by the converter" % b.spf32)
            continue
        if not b.ok:
            print("    no FAT BPB")
            continue
        print("    BPB '%s' bps=%d spc=%d rsv=%d fats=%d root=%d total=%d spf=%d spt=%d heads=%d"
              " hidden=%d  NEC +3E=%d +42=%d +44=%d (%s)  fs bytes 0x%X"
              % (b.oem, b.bps, b.spc, b.rsv, b.nfat, b.rootent, b.total, b.spf, b.spt,
                 b.heads, b.hidden, b.nec_start, b.nec_data, b.nec_ss,
                 "matches" if b.nec_fields(img.ss, start // img.ss) else "not NEC layout",
                 b.fs_bytes()))
    cls, notes = classify(img)
    print("  class: %s %s" % (cls, " ".join(notes)))



def is_fat32_sid(sid):
    """0xE1 (bit 7 = active) is FAT32 in the PC-98 system id (FreeBSD diskpc98.h list above)."""
    return sid & 0x7F == 0x61


def chs_of(lba, heads, spt):
    c, r = divmod(lba, heads * spt)
    h, s = divmod(r, spt)
    return c, h, s


def convert(img, heads=8, spt=17, donor=None, log=print):
    ss = 512
    cylb = heads * spt * ss
    if img.ss not in (256, 512):
        raise ConvertError("source sector length %d is not 256 or 512" % img.ss)
    if img.data[4:8] != b"IPL1" and donor is None:
        log("warning: no NEC IPL signature at byte 4; the IPL is copied as-is")
    parts = read_ptable(img)
    if not parts:
        raise ConvertError("no partition table in sector 1: nothing says where the data goes")
    plan = []
    for p in sorted(parts, key=lambda q: part_extent(img, q)[0]):
        start, end = part_extent(img, p)
        if start < 2 * img.ss or start >= len(img.data) or end <= start:
            raise ConvertError("partition %d: start/end CHS outside the image" % p.idx)
        b = BPB(img.data[start:start + 512])
        if b.fat32 or is_fat32_sid(p.sid):
            raise ConvertError("partition %d (sid %02X, '%s') is FAT32: not supported (its BPB "
                               "and NEC fields are not patched and its files cannot be "
                               "verified); nothing was written" % (p.idx, p.sid, p.name))
        if b.ok:
            if b.bps < ss or b.bps % ss:
                raise ConvertError("partition %d: FAT logical sector %d bytes cannot sit on "
                                   "512-byte media unchanged" % (p.idx, b.bps))
            if b.fs_bytes() > end - start:
                log("warning: partition %d: FAT claims 0x%X bytes, partition holds 0x%X"
                    % (p.idx, b.fs_bytes(), end - start))
        else:
            log("warning: partition %d (sid %02X, '%s') has no FAT BPB: relocated byte for byte, "
                "its contents are not patched" % (p.idx, p.sid, p.name))
        plan.append((p, start, end, b))

    out_parts = []
    next_cyl = 1
    for p, start, end, b in plan:
        ncyl0 = max(next_cyl, -(-start // cylb))
        span = -(-(end - start) // cylb)
        out_parts.append((p, start, end, b, ncyl0, span))
        next_cyl = ncyl0 + span
    total_cyls = next_cyl
    out = bytearray(total_cyls * cylb)

    first_src = plan[0][1]
    if donor is not None:
        if donor.ss != 512:
            raise ConvertError("--ipl-from: the donor must have 512-byte sectors")
        dfirst = min([part_extent(donor, q)[0] for q in read_ptable(donor)] or [len(donor.data)])
        out[0:512] = donor.data[0:512]
        lim = min(dfirst, out_parts[0][4] * cylb)
        out[1024:lim] = donor.data[1024:lim]
    else:
        out[0:img.ss] = img.data[0:img.ss]
        out[1024:first_src] = img.data[1024:first_src]
    out[510:512] = b"\x55\xaa"
    out[512:1024] = b"\0" * 512

    for slot, (p, start, end, b, ncyl0, span) in enumerate(out_parts):
        nstart = ncyl0 * cylb
        out[nstart:nstart + (end - start)] = img.data[start:end]
        nlba = nstart // ss
        e = bytearray(p.raw)
        sc, sh, s_s = chs_of(nlba, heads, spt)
        if p.nec_end():
            ec, eh, es = ncyl0 + span - 1, 0, 0
        else:
            ec, eh, es = chs_of(nlba + span * heads * spt - 1, heads, spt)
        ipl_old = img.chs_to_lba(p.ipl_c, p.ipl_h, p.ipl_s) * img.ss
        if (p.ipl_c, p.ipl_h, p.ipl_s) == (p.s_c, p.s_h, p.s_s):
            ic, ih, is_ = sc, sh, s_s
        elif start <= ipl_old < end:
            ic, ih, is_ = chs_of((nstart + ipl_old - start) // ss, heads, spt)
        else:
            ic, ih, is_ = p.ipl_c, p.ipl_h, p.ipl_s
            log("warning: partition %d: IPL address outside the partition, left as-is" % p.idx)
        struct.pack_into("<BBHBBHBBH", e, 4, is_, ih, ic, s_s, sh, sc, es, eh, ec)
        out[512 + 32 * slot:512 + 32 * slot + 32] = e
        if b.ok:
            bs = bytearray(out[nstart:nstart + 512])
            old_lba = start // img.ss
            nec = b.nec_offset(img.ss, old_lba)
            if nec != 0x18 and b.jump_target >= 0x1E:
                # a DOS 3.3-style BPB ends before +0x18; only a longer one has geometry
                if b.hidden != old_lba:
                    log("warning: partition %d: BPB hidden sectors %d != partition start %d; "
                        "rewritten to the new start" % (p.idx, b.hidden, old_lba))
                struct.pack_into("<HH", bs, 0x18, spt, heads)
                if b.jump_target > 0x1E or b.extsig == 0x29:
                    struct.pack_into("<I", bs, 0x1C, nlba)
                else:
                    struct.pack_into("<H", bs, 0x1C, nlba)
            if nec is not None:
                struct.pack_into("<IHH", bs, nec, nlba, b.data_start() // ss, ss)
            else:
                log("note: partition %d: boot sector has no NEC +3E/+42/+44 fields (OEM '%s'); "
                    "only the BPB is rewritten" % (p.idx, b.oem))
            out[nstart:nstart + 512] = bs
        log("partition %d '%s': bytes 0x%X-0x%X -> cylinder %d..%d (LBA %d), %s"
            % (p.idx, p.name, start, end, ncyl0, ncyl0 + span - 1, nlba,
               ("FAT bps %d" % b.bps) if b.ok else "not FAT"))
    return Image(bytes(out), ss, heads, spt, total_cyls, "hdi")


def write_image(img, path, fmt):
    with open(path, "wb") as f:
        if fmt == "hdi":
            f.write(hdi_header(len(img.data), img.ss, img.spt, img.heads, img.cyls))
        f.write(img.data)
        f.flush()
        os.fsync(f.fileno())


def same_file(a, b):
    try:
        return os.path.samefile(a, b)
    except OSError:
        return False


def write_verified(src, dst_img, dst_path, fmt, log=print):
    """Write dst_img to a temporary file beside dst_path, read it back, verify it against
    src, and only then rename it to dst_path. True on success; on any failure nothing is left
    under dst_path's name (an existing dst_path is untouched) and the temporary is removed."""
    d = os.path.dirname(os.path.abspath(dst_path))
    fd, tmp = tempfile.mkstemp(prefix="." + os.path.basename(dst_path) + ".", suffix=".part",
                               dir=d)
    os.close(fd)
    umask = os.umask(0)
    os.umask(umask)
    try:
        os.chmod(tmp, 0o666 & ~umask)
        write_image(dst_img, tmp, fmt)
        back = load_image(tmp, None if fmt == "hdi" else (512, dst_img.heads, dst_img.spt))
        if back.data != dst_img.data:
            log("ERROR: the temporary output does not read back as written")
            return False
        if not verify(src, back, log=log):
            return False
        os.replace(tmp, dst_path)
        tmp = None
        return True
    finally:
        if tmp is not None and os.path.exists(tmp):
            os.unlink(tmp)


def fat_listing(img):
    """{(partition rank, path): digest} over every FAT partition, and {(rank, ""): kind} for every
    partition in the table, so an empty or non-FAT partition is still compared.

    The rank is the partition's position by start byte among every partition in the table:
    convert() writes the partitions in that order (its table slots follow it), so a partition
    has the same rank in SRC and DST. The 16-byte name is not an identity - PC-98 DOS tools
    default several partitions to one name, and keying by it let one partition's files
    overwrite another's, so corruption in the first was masked by the second's copy."""
    out = {}
    parts = sorted(read_ptable(img), key=lambda q: part_extent(img, q)[0])
    for rank, p in enumerate(parts):
        start, end = part_extent(img, p)
        b = BPB(img.data[start:start + 512])
        out[(rank, "")] = "FAT" if b.ok else "not FAT"
        if not b.ok:
            continue
        for k, v in Fat(img.data[start:end]).walk().items():
            out[(rank, k)] = v
    return out


def verify(src, dst, log=print):
    a, b = fat_listing(src), fat_listing(dst)
    bad = [k for k in sorted(set(a) | set(b)) if a.get(k) != b.get(k)]
    for k in bad[:20]:
        log("MISMATCH partition %d:%s %s != %s" % (k[0], k[1], a.get(k), b.get(k)))
    log("verify: %d partitions, %d files, %d mismatches"
        % (sum(k[1] == "" for k in a), sum(k[1] != "" for k in a), len(bad)))
    return not bad



def build_fat(bps, spc, files, total, rootent=64, media=0xF8):
    """A FAT12 filesystem image (bytes) holding `files` {name: bytes} in its root."""
    rsv, nfat = 1, 2
    nclus_guess = total // spc
    spf = -(-((nclus_guess + 2) * 3 // 2 + 1) // bps)
    buf = bytearray(total * bps)
    bs = bytearray(512)
    bs[0:3] = b"\xEB\x45\x90"
    bs[3:11] = b"SELFTEST"
    struct.pack_into("<HBHBHHBHHHI", bs, 11, bps, spc, rsv, nfat, rootent, total, media, spf,
                     17, 4, 0)
    bs[0x26] = 0x29
    bs[0x36:0x3E] = b"FAT12   "
    bs[0x1FE:0x200] = b"\x55\xaa"
    buf[0:512] = bs
    fat = bytearray(spf * bps)
    fat[0:3] = bytes([media, 0xFF, 0xFF])
    root_off = (rsv + nfat * spf) * bps
    data_off = root_off + -(-(rootent * 32) // bps) * bps
    clus = spc * bps
    nextc = 2
    for i, (name, data) in enumerate(sorted(files.items())):
        n = max(1, -(-len(data) // clus))
        first = nextc if data else 0
        for k in range(n if data else 0):
            c = nextc + k
            v = 0xFFF if k == n - 1 else c + 1
            o = c * 3 // 2
            cur = struct.unpack_from("<H", fat, o)[0]
            cur = (cur & 0x000F) | (v << 4) if c & 1 else (cur & 0xF000) | v
            struct.pack_into("<H", fat, o, cur)
        off = data_off + (nextc - 2) * clus
        buf[off:off + len(data)] = data
        if data:
            nextc += n
        stem, _, ext = name.partition(".")
        ent = stem.ljust(8).encode() + ext.ljust(3).encode() + bytes([0x20]) + b"\0" * 14
        ent += struct.pack("<HI", first, len(data))
        buf[root_off + 32 * i:root_off + 32 * i + 32] = ent
    for k in range(nfat):
        buf[(rsv + k * spf) * bps:(rsv + (k + 1) * spf) * bps] = fat
    return bytes(buf), (data_off)


def build_disk(ss, heads, spt, cyls, parts_spec):
    """A synthetic PC-98 disk: fake IPL, partition table, NEC-style boot fields."""
    cylb = heads * spt * ss
    d = bytearray(cyls * cylb)
    d[0:4] = b"\xEB\x0A\x90\x90"
    d[4:8] = b"IPL1"
    d[ss - 2:ss] = b"\x55\xaa"
    d[1024:1024 + 16] = b"LOADER-SENTINEL!"
    for i, spec in enumerate(parts_spec):
        c0, c1, fsbytes, name, nec_end = spec[:5]
        dos33 = len(spec) > 5 and spec[5]
        start = c0 * cylb
        e = struct.pack("<BBBBBBHBBH", 0xA1, 0x81, 0, 0, 0, 0, c0, 0, 0, c0)
        if nec_end:
            e += struct.pack("<BBH", 0, 0, c1)
        else:
            e += struct.pack("<BBH", spt - 1, heads - 1, c1)
        e += name.ljust(16).encode()
        d[ss + 32 * i:ss + 32 * i + 32] = e
        d[start:start + len(fsbytes)] = fsbytes
        lba = start // ss
        b = BPB(d[start:start + 512])
        if dos33:
            # NEC DOS 3.3 layout: BPB ends at sectors-per-FAT, NEC trio at +0x18
            d[start:start + 3] = b"\xEB\x1F\x90"
            d[start + 0x18:start + 0x48] = b"\0" * 0x30
            struct.pack_into("<IHH", d, start + 0x18, lba, b.data_start() // ss, ss)
        else:
            struct.pack_into("<HHI", d, start + 0x18, spt, heads, lba)
            struct.pack_into("<IHH", d, start + 0x3E, lba, b.data_start() // ss, ss)
    return Image(bytes(d), ss, heads, spt, cyls, "hdi")



NEW_HEADS, NEW_SPT, NEW_SS = 8, 17, 512
NEW_CYL_BYTES = NEW_HEADS * NEW_SPT * NEW_SS        # 69,632
NEW_CYLS_PER_MB = 15        # NP2kai fdd/newdisk.c hddsize2CHS: `size = (FILELEN)hddsizeMB * 15;`
NEW_MIN_MB, NEW_MAX_MB = 1, 4351                    # newdisk.c: `(hddsize < 1)`, `<= 4351`
NEW_MIN_CYLS, NEW_MAX_CYLS = NEW_MIN_MB * NEW_CYLS_PER_MB, 65535   # the 16-bit cylinder
FAT32_FILE_MAX = 2 ** 32 - 1
HDI_MAX_CYLS = HDI_DATA_MAX // NEW_CYL_BYTES         # 61,680 (4,294,901,760 bytes)


def parse_new_size(text):
    """SIZE -> cylinders. `N`, `NM`, `NMB` are megabytes (x15 cylinders, NP2kai's rule);
    `Nc`, `Ncyl` are cylinders. Raises ConvertError outside the limits."""
    t = text.strip().lower()
    for suffix, unit in (("cyl", "c"), ("c", "c"), ("mb", "m"), ("m", "m"), ("", "m")):
        if t.endswith(suffix) and t[:len(t) - len(suffix)].isdigit():
            n = int(t[:len(t) - len(suffix)])
            break
    else:
        raise ConvertError("SIZE %r: give megabytes (500, 500M) or cylinders (7500c)" % text)
    if unit == "m":
        if not NEW_MIN_MB <= n <= NEW_MAX_MB:
            raise ConvertError("SIZE %s: %d MB is outside %d..%d MB (%d..%d cylinders in "
                               "megabytes; give cylinders, up to %d, for a larger disk)"
                               % (text, n, NEW_MIN_MB, NEW_MAX_MB, NEW_MIN_CYLS,
                                  NEW_MAX_MB * NEW_CYLS_PER_MB, NEW_MAX_CYLS))
        return n * NEW_CYLS_PER_MB
    if not NEW_MIN_CYLS <= n <= NEW_MAX_CYLS:
        raise ConvertError("SIZE %s: %d cylinders is outside %d..%d (8 heads x 17 sectors x "
                           "512 bytes per cylinder; the cylinder number is 16 bits)"
                           % (text, n, NEW_MIN_CYLS, NEW_MAX_CYLS))
    return n


def new_disk(cyls, dst_path, fmt, force=False, log=print):
    """Write an all-zero disk of `cyls` 8x17x512 cylinders to dst_path (raw or HDI). The data
    is made by extending the file (truncate), so no image-sized buffer exists. Written to a
    temporary beside dst_path and renamed only when complete and the right size."""
    if os.path.isdir(dst_path):
        raise ConvertError("%s is a directory" % dst_path)
    if os.path.lexists(dst_path) and not force:
        raise ConvertError("%s exists (--force to overwrite)" % dst_path)
    data_bytes = cyls * NEW_CYL_BYTES
    header = hdi_header(data_bytes, NEW_SS, NEW_SPT, NEW_HEADS, cyls) if fmt == "hdi" else b""
    total = len(header) + data_bytes
    d = os.path.dirname(os.path.abspath(dst_path))
    fd, tmp = tempfile.mkstemp(prefix="." + os.path.basename(dst_path) + ".", suffix=".part",
                               dir=d)
    umask = os.umask(0)
    os.umask(umask)
    try:
        os.chmod(tmp, 0o666 & ~umask)
        with os.fdopen(fd, "wb") as f:
            fd = None
            f.write(header)
            f.truncate(total)
            f.flush()
            os.fsync(f.fileno())
        if os.path.getsize(tmp) != total:
            raise ConvertError("the new image is %d bytes, not %d" % (os.path.getsize(tmp), total))
        os.replace(tmp, dst_path)
        tmp = None
    except OSError as e:
        raise ConvertError("writing %s: %s" % (dst_path, e))
    finally:
        if fd is not None:
            os.close(fd)
        if tmp is not None and os.path.exists(tmp):
            os.unlink(tmp)
    log("wrote %s: blank %s disk, 512-byte sectors, %d heads x %d sectors x %d cylinders, "
        "%d bytes (%.1f MiB)" % (dst_path, fmt.upper(), NEW_HEADS, NEW_SPT, cyls, total,
                                 total / 1048576.0))
    if total > FAT32_FILE_MAX:
        log("note: this file is larger than 4 GiB - 1 byte; it fits on an exFAT SD card, "
            "not on a FAT32 one")
    return total


def selftest_new(quiet):
    """--new: SIZE parsing and its limits, the exact size and zero contents of raw and HDI
    output, that the image reads back in the core's layout, and the safe-output rules."""
    fails = []
    want = {"1": 15, "40": 600, "40M": 600, "40mb": 600, "4351": 65265, "15c": 15,
            "600cyl": 600, "65535c": 65535, " 500 ": 7500}
    for text, cyls in want.items():
        try:
            got = parse_new_size(text)
            if got != cyls:
                fails.append("--new SIZE %r: %d cylinders, want %d" % (text, got, cyls))
        except ConvertError as e:
            fails.append("--new SIZE %r refused: %s" % (text, e))
    for text in ("0", "4352", "14c", "65536c", "", "M", "1.5", "-5", "40k", "0x10"):
        try:
            parse_new_size(text)
            fails.append("--new SIZE %r was not refused" % text)
        except ConvertError:
            pass
    with tempfile.TemporaryDirectory() as td:
        for name, fmt in (("blank.img", "raw"), ("blank.hdi", "hdi")):
            dp = os.path.join(td, name)
            if main_quiet(["--new", "2", dp]) != 0:
                fails.append("--new 2 %s: failed" % name)
                continue
            with open(dp, "rb") as f:
                raw = f.read()
            hdr = HDI_HEADER if fmt == "hdi" else 0
            if len(raw) != hdr + 30 * 69632:
                fails.append("--new 2 %s: %d bytes, want %d" % (name, len(raw), hdr + 30 * 69632))
            if raw[hdr:].count(0) != len(raw) - hdr:
                fails.append("--new %s: the disk is not all zeros" % name)
            img = load_image(dp, None if fmt == "hdi" else (512, 8, 17))
            if (img.ss, img.heads, img.spt, img.cyls, len(img.data)) != (512, 8, 17, 30,
                                                                         30 * 69632):
                fails.append("--new %s: reads back as %d/%d/%d x %d" % (name, img.ss, img.heads,
                                                                       img.spt, img.cyls))
            if fmt == "hdi" and struct.unpack_from("<8I", raw, 0) != (0, 0, 4096, 30 * 69632,
                                                                      512, 17, 8, 30):
                fails.append("--new blank.hdi: HDI header fields")
        dp = os.path.join(td, "blank.img")
        if main_quiet(["--new", "1", dp]) == 0:
            fails.append("--new over an existing file: not refused")
        if os.path.getsize(dp) != 30 * 69632:
            fails.append("--new over an existing file: the file was changed")
        if main_quiet(["--new", "1", dp, "--force"]) != 0 or os.path.getsize(dp) != 15 * 69632:
            fails.append("--new --force: the file was not replaced")
        if main_quiet(["--new", "1", td]) == 0:
            fails.append("--new onto a directory: not refused")
        if main_quiet(["--new", "4352", os.path.join(td, "big.img")]) == 0:
            fails.append("--new 4352: not refused")
        if main_quiet(["--new", "1", os.path.join(td, "geo.img"), "--heads", "16"]) == 0:
            fails.append("--new with --heads 16: not refused")
        try:
            hdi_header(HDI_MAX_CYLS * NEW_CYL_BYTES, 512, 17, 8, HDI_MAX_CYLS)
        except (ConvertError, struct.error, NameError) as e:
            fails.append("HDI header of 61,680 cylinders refused: %s" % e)
        for size in ("61681c", "4351"):
            try:
                rc = main_quiet(["--new", size, os.path.join(td, "big.hdi")])
            except Exception as e:      # noqa: BLE001 - the failure this case exists to catch
                rc = None
                fails.append("--new %s big.hdi: uncaught %s: %s" % (size, type(e).__name__, e))
            if rc == 0:
                fails.append("--new %s big.hdi: not refused" % size)
        try:
            hdi_header((HDI_MAX_CYLS + 1) * NEW_CYL_BYTES, 512, 17, 8, HDI_MAX_CYLS + 1)
            fails.append("HDI header of 61,681 cylinders: not refused")
        except ConvertError:
            pass
        except (struct.error, NameError) as e:
            fails.append("HDI header of 61,681 cylinders: %s, not a ConvertError" % e)
        if sorted(os.listdir(td)) != ["blank.hdi", "blank.img"]:
            fails.append("--new: unexpected files left: %s" % sorted(os.listdir(td)))
    return fails


def selftest():
    fails = []
    quiet = lambda *a: None

    def check(cond, msg):
        if not cond:
            fails.append(msg)

    payload = {"IO.SYS": bytes(range(256)) * 37, "MSDOS.SYS": b"kernel" * 900,
               "GAME.EXE": os.urandom(70000), "EMPTY.TXT": b""}
    cases = [
        ("SASI 4h/33s", 256, 4, 33, 40, [(1, 30, "DOS", True), (31, 39, "DATA", True)]),
        ("SASI 8h/33s", 256, 8, 33, 30, [(1, 29, "DOS", True)]),
        ("SASI 6h/33s", 256, 6, 33, 30, [(1, 29, "DOS", False)]),
        ("IDE 4h/17s", 512, 4, 17, 60, [(1, 59, "DOS", True)]),
        ("IDE 8h/17s", 512, 8, 17, 30, [(1, 29, "DOS", True)]),
        ("SASI DOS3.3", 256, 4, 33, 40, [(1, 39, "DOS33", True, True)]),
        ("IDE DOS3.3", 512, 4, 17, 60, [(1, 59, "DOS33", True, True)]),
    ]
    for label, ss, h, s, cyls, specs in cases:
        built = []
        for c0, c1, name, nec_end, *dos33 in specs:
            nbytes = (c1 - c0 + 1) * h * s * ss
            fs, _ = build_fat(1024, 4, payload, nbytes // 1024 - 3)
            built.append((c0, c1, fs, name, nec_end, bool(dos33)))
        src = build_disk(ss, h, s, cyls, built)
        dst = convert(src, log=quiet)
        check(dst.ss == 512 and dst.heads == 8 and dst.spt == 17, label + ": geometry")
        check(dst.data[4:8] == b"IPL1" and dst.data[510:512] == b"\x55\xaa", label + ": IPL")
        check(dst.data[1024:1040] == b"LOADER-SENTINEL!", label + ": loader bytes")
        check(verify(src, dst, log=quiet), label + ": files differ after conversion")
        dparts = read_ptable(dst)
        check(len(dparts) == len(specs), label + ": partition count")
        prev_end = 0
        for p in dparts:
            start, end = part_extent(dst, p)
            check(start % dst.cyl_bytes == 0, label + ": partition not cylinder-aligned")
            check(start >= prev_end, label + ": partitions overlap")
            prev_end = end
            b = BPB(dst.data[start:start + 512])
            off = b.nec_offset(512, start // 512)
            if p.name.startswith("DOS33"):
                check(off == 0x18, label + ": NEC 3.3 +18/+1C/+1E")
            else:
                check(b.ok and b.spt == 17 and b.heads == 8, label + ": BPB geometry")
                check(b.hidden == start // 512, label + ": BPB hidden sectors")
                check(off == 0x3E, label + ": NEC +3E/+42/+44")
            check(classify(dst)[0] == "native-ok", label + ": converted image classifies native")
        again = convert(dst, log=quiet)
        check(again.data == dst.data, label + ": second conversion is not a no-op")
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, "x.hdi")
            write_image(dst, p, "hdi")
            back = load_image(p)
            check(back.data == dst.data and back.cyls == dst.cyls, label + ": HDI round trip")
    fs, _ = build_fat(1024, 4, payload, 100)
    src = build_disk(256, 4, 33, 40, [(1, 30, fs, "DOS", True)])
    dst = bytearray(convert(src, log=quiet).data)
    start = part_extent(Image(bytes(dst), 512, 8, 17, 0, "raw"), read_ptable(
        Image(bytes(dst), 512, 8, 17, 0, "raw"))[0])[0]
    dst[start + 0x400 * 50] ^= 0xFF          # inside a file's data
    check(not verify(src, Image(bytes(dst), 512, 8, 17, 0, "hdi"), log=quiet),
          "planted data corruption not detected")
    small, _ = build_fat(256, 4, payload, 1500)
    try:
        convert(build_disk(256, 4, 33, 40, [(1, 30, small, "OLD", True)]), log=quiet)
        fails.append("bps-256 filesystem was not refused")
    except ConvertError:
        pass
    try:
        convert(Image(b"\0" * 65536, 256, 4, 33, 2, "raw"), log=quiet)
        fails.append("image without a partition table was not refused")
    except ConvertError:
        pass
    fails += selftest_fat32(payload, quiet) + selftest_safe_output(payload)
    fails += selftest_short_header(payload)
    fails += selftest_verify_keys(payload, quiet)
    fails += selftest_no_files(quiet)
    fails += selftest_new(quiet)
    fails += selftest_invalid_inputs()
    for f in fails:
        print("FAIL: " + f)
    print("selftest: %s (%d layouts, FAT32 refusal, safe output, blank disk)"
          % ("PASS" if not fails else "FAIL", len(cases)))
    return 1 if fails else 0


def selftest_no_files(quiet):
    """A disk whose FAT partition holds no files, or whose only partition is not FAT, converts
    (nothing to compare is not a mismatch), and a partition lost from the table still fails."""
    fails = []
    empty, _ = build_fat(1024, 4, {}, 30 * 4 * 33 * 256 // 1024 - 3)
    for label, fat in (("an empty FAT partition", True), ("a non-FAT partition", False)):
        src = build_disk(256, 4, 33, 40, [(1, 30, empty, "DOS", True)])
        if not fat:
            d = bytearray(src.data)
            d[4 * 33 * 256:4 * 33 * 256 + 4096] = b"\x5a" * 4096
            src = Image(bytes(d), 256, 4, 33, 40, "hdi")
        with tempfile.TemporaryDirectory() as td:
            sp, dp = os.path.join(td, "src.hdi"), os.path.join(td, "out.hdi")
            write_image(src, sp, "hdi")
            if main_quiet([sp, dp]) != 0 or not os.path.exists(dp):
                fails.append("%s: the conversion was refused as a verify mismatch" % label)
    src = build_disk(256, 4, 33, 40, [(1, 30, empty, "DOS", True)])
    dst = bytearray(convert(src, log=quiet).data)
    dst[512:1024] = bytes(512)                     # the partition table gone
    if verify(src, Image(bytes(dst), 512, 8, 17, 0, "hdi"), log=quiet):
        fails.append("an empty FAT partition missing from the converted table still verifies")
    return fails


def selftest_verify_keys(payload, quiet):
    """verify() tells partitions apart by position, not by their 16-byte name (two partitions
    named alike, as PC-98 DOS tools default them, must not mask each other), and --verify reads
    a raw DST, the converter's default output, in the geometry it was written in."""
    fails = []
    specs = []
    for c0, c1 in ((1, 15), (16, 30)):
        fs, _ = build_fat(1024, 4, payload, (c1 - c0 + 1) * 4 * 33 * 256 // 1024 - 3)
        specs.append((c0, c1, fs, "MS-DOS", True))
    src = build_disk(256, 4, 33, 40, specs)
    dst = convert(src, log=quiet)
    if not verify(src, dst, log=quiet):
        fails.append("two same-named partitions: a faithful conversion does not verify")
    bad = bytearray(dst.data)
    first = min(part_extent(dst, p)[0] for p in read_ptable(dst))
    bad[first + 0x400 * 50] ^= 0xFF          # a file in the FIRST of the two, same path in both
    if verify(src, Image(bytes(bad), 512, dst.heads, dst.spt, dst.cyls, "raw"), log=quiet):
        fails.append("two same-named partitions: corruption in the first is masked by the "
                     "second's copy of the same path")
    with tempfile.TemporaryDirectory() as td:
        sp, dp = os.path.join(td, "src.hdi"), os.path.join(td, "out.img")
        write_image(src, sp, "hdi")
        with open(os.devnull, "w") as null:
            saved, sys.stdout = sys.stdout, null
            try:
                made = main([sp, dp])
                checked = main(["--verify", sp, dp]) if made == 0 else None
            finally:
                sys.stdout = saved
        if made != 0:
            fails.append("--verify keys: converting to a raw DST failed")
        elif checked != 0:
            fails.append("--verify SRC.hdi OUT.img: a raw DST written by this tool does not "
                         "verify (exit %r)" % checked)
    return fails


def selftest_short_header(payload):
    """An HDI whose header is not whole 512-byte sectors (a 32-byte one: hsize = 32 at +8)
    is read, and SRC.hdi -> DST.hdi rewrites it with the 4096-byte header; a disk already in
    the target geometry keeps its data area byte for byte."""
    fails = []
    for label, ss, h, s, cyls in (("IDE 8h/17s", 512, 8, 17, 30), ("SASI 4h/33s", 256, 4, 33, 40)):
        nbytes = (cyls - 1) * h * s * ss
        fs, _ = build_fat(1024, 4, payload, nbytes // 1024 - 3)
        src = build_disk(ss, h, s, cyls, [(1, cyls - 1, fs, "DOS", True)])
        with tempfile.TemporaryDirectory() as td:
            sp, dp = os.path.join(td, "short.hdi"), os.path.join(td, "out.hdi")
            with open(sp, "wb") as f:
                f.write(struct.pack("<8I", 0, 0, 32, len(src.data), ss, s, h, cyls) + src.data)
            try:
                if load_image(sp).data != src.data:
                    fails.append(label + ": a 32-byte-header HDI does not read as its data")
            except ConvertError as e:
                fails.append(label + ": a 32-byte-header HDI is not read: %s" % e)
                continue
            if main_quiet([sp, dp]) != 0:
                fails.append(label + ": a 32-byte-header HDI did not convert")
                continue
            with open(dp, "rb") as f:
                out = f.read()
            if struct.unpack_from("<I", out, 8)[0] != HDI_HEADER or len(out) % 512:
                fails.append(label + ": the output header is not %d bytes" % HDI_HEADER)
            if (ss, h, s) == (512, 8, 17) and out[HDI_HEADER:] != src.data:
                fails.append(label + ": an 8h/17s disk's data area changed")
            if not verify(src, load_image(dp), log=lambda *a: None):
                fails.append(label + ": the files differ after the header rewrite")
    return fails


def as_fat32(disk, idx):
    """Turn partition idx of a synthetic disk into a FAT32-shaped one: sid 0xE1, BPB
    sectors-per-FAT 0 with a 32-bit count at +0x24, no fixed root directory."""
    d = bytearray(disk.data)
    d[disk.ss + 32 * idx + 1] = 0xE1
    p = read_ptable(Image(bytes(d), disk.ss, disk.heads, disk.spt, disk.cyls, "raw"))[idx]
    start = part_extent(disk, p)[0]
    spf = struct.unpack_from("<H", d, start + 0x16)[0]
    struct.pack_into("<H", d, start + 0x11, 0)          # BPB_RootEntCnt
    struct.pack_into("<H", d, start + 0x16, 0)          # BPB_FATSz16
    struct.pack_into("<I", d, start + 0x24, spf)        # BPB_FATSz32
    return Image(bytes(d), disk.ss, disk.heads, disk.spt, disk.cyls, disk.fmt)


def selftest_fat32(payload, quiet):
    """FAT32 is refused before anything is written, alone or beside a FAT16 partition, and
    detected from the BPB alone (sid left at 0x81) as well as from the sid."""
    fails = []
    fs, _ = build_fat(1024, 4, payload, 100)
    cases = {
        "FAT32-only": (build_disk(256, 4, 33, 40, [(1, 30, fs, "W98", True)]), [0]),
        "FAT16 + FAT32": (build_disk(256, 4, 33, 40, [(1, 20, fs, "DOS", True),
                                                      (21, 39, fs, "W98", True)]), [1]),
    }
    for label, (disk, idx) in cases.items():
        f32 = disk
        for i in idx:
            f32 = as_fat32(f32, i)
        try:
            convert(f32, log=quiet)
            fails.append(label + ": FAT32 partition was not refused")
        except ConvertError as e:
            if "FAT32" not in str(e):
                fails.append(label + ": refused for the wrong reason: %s" % e)
        if not classify(f32)[0].endswith("-blocked"):
            fails.append(label + ": FAT32 does not classify as blocked")
    # BPB shape alone (sid still 0x81)
    d = bytearray(as_fat32(cases["FAT32-only"][0], 0).data)
    d[256 + 1] = 0x81
    b_only = Image(bytes(d), 256, 4, 33, 40, "hdi")
    if not BPB(b_only.data[part_extent(b_only, read_ptable(b_only)[0])[0]:][:512]).fat32:
        fails.append("FAT32 BPB (spf16 0, spf32 > 0) not detected")
    try:
        convert(b_only, log=quiet)
        fails.append("FAT32 BPB under a FAT12/16 sid was not refused")
    except ConvertError:
        pass
    with tempfile.TemporaryDirectory() as td:
        sp, dp = os.path.join(td, "f32.hdi"), os.path.join(td, "out.hdi")
        write_image(as_fat32(cases["FAT16 + FAT32"][0], 1), sp, "hdi")
        if main_quiet([sp, dp]) == 0 or os.listdir(td) != ["f32.hdi"]:
            fails.append("CLI: a FAT16 + FAT32 image left output %s" % sorted(os.listdir(td)))
    return fails


def main_quiet(argv):
    import contextlib
    import io
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        return main(argv)


def selftest_safe_output(payload):
    """The CLI never destroys its input: DST == SRC (also via a link, also with --force) is
    refused with SRC intact; a failed verify leaves nothing under DST's name and an existing
    DST untouched; a success leaves exactly DST, no temporary."""
    global verify
    fails = []
    fs, _ = build_fat(1024, 4, payload, 100)
    disk = build_disk(256, 4, 33, 40, [(1, 30, fs, "DOS", True)])
    with tempfile.TemporaryDirectory() as td:
        sp = os.path.join(td, "src.hdi")
        write_image(disk, sp, "hdi")
        with open(sp, "rb") as f:
            orig = f.read()

        def src_intact(label):
            with open(sp, "rb") as f:
                if f.read() != orig:
                    fails.append(label + ": the source was modified")

        for argv, label in (([sp, sp, "--force"], "DST == SRC --force"),
                            ([sp, os.path.join(td, ".", "src.hdi"), "--force"], "DST == ./SRC")):
            if main_quiet(argv) == 0:
                fails.append(label + ": not refused")
            src_intact(label)
        ln = os.path.join(td, "link.hdi")
        try:
            os.symlink(sp, ln)
            if main_quiet([sp, ln, "--force"]) == 0:
                fails.append("DST symlink to SRC --force: not refused")
            src_intact("DST symlink to SRC")
            os.unlink(ln)
        except (OSError, NotImplementedError):
            pass
        try:
            os.link(sp, ln)
        except OSError:
            pass
        else:
            if main_quiet([sp, ln, "--force"]) == 0:
                fails.append("DST hard link to SRC --force: not refused")
            src_intact("DST hard link to SRC")
            os.unlink(ln)
        real_verify = verify
        verify = lambda a, b, log=print: False
        try:
            dp = os.path.join(td, "new.img")
            if main_quiet([sp, dp]) == 0:
                fails.append("failed verify: exit 0")
            if os.path.exists(dp):
                fails.append("failed verify: output left under DST's name")
            old = os.path.join(td, "old.img")
            with open(old, "wb") as f:
                f.write(b"previous contents")
            main_quiet([sp, old, "--force"])
            with open(old, "rb") as f:
                if f.read() != b"previous contents":
                    fails.append("failed verify: an existing DST was replaced")
        finally:
            verify = real_verify
        if sorted(os.listdir(td)) != ["old.img", "src.hdi"]:
            fails.append("failed verify: temporaries left: %s" % sorted(os.listdir(td)))
        for name, extra in (("ok.hdi", []), ("old.img", ["--force"])):
            dp = os.path.join(td, name)
            if main_quiet([sp, dp] + extra) != 0:
                fails.append("%s: conversion failed" % name)
                continue
            back = load_image(dp, None if name.endswith(".hdi") else (512, 8, 17))
            if not verify(disk, back, log=lambda *a: None):
                fails.append("%s: written image does not verify" % name)
        if sorted(os.listdir(td)) != ["ok.hdi", "old.img", "src.hdi"]:
            fails.append("success: unexpected files: %s" % sorted(os.listdir(td)))
        src_intact("all runs")
    return fails



def selftest_invalid_inputs():
    """Zero geometry, truncated NHD/HDI headers, and missing input files return clean errors."""
    fails = []
    with tempfile.TemporaryDirectory() as td:
        empty = os.path.join(td, "empty.img")
        with open(empty, "wb") as f:
            f.write(b"")
        if main_quiet(["--src-geometry", "0,0,0", "--info", empty]) != 1:
            fails.append("--src-geometry 0,0,0 did not exit 1")
        if main_quiet(["--info", os.path.join(td, "nonexistent.hdi")]) != 1:
            fails.append("missing input file did not exit 1")
        bad_nhd = os.path.join(td, "trunc.nhd")
        with open(bad_nhd, "wb") as f:
            f.write(NHD_SIG + b"\0" * 16)
        if main_quiet(["--info", bad_nhd]) != 1:
            fails.append("truncated NHD header did not exit 1")
        zero_nhd = os.path.join(td, "zero.nhd")
        hdr = bytearray(0x200)
        hdr[:15] = NHD_SIG
        struct.pack_into("<II", hdr, 0x110, 0x200, 10)
        struct.pack_into("<HHH", hdr, 0x118, 0, 17, 512)
        with open(zero_nhd, "wb") as f:
            f.write(bytes(hdr))
        if main_quiet(["--info", zero_nhd]) != 1:
            fails.append("NHD with zero heads did not exit 1")
        trunc_hdi = os.path.join(td, "trunc.hdi")
        with open(trunc_hdi, "wb") as f:
            f.write(struct.pack("<8I", 0, 0, HDI_HEADER, 65536, 512, 17, 8, 10)
                    + b"\0" * (HDI_HEADER - 32 + 512))
        if main_quiet(["--info", trunc_hdi]) != 1:
            fails.append("truncated HDI image did not exit 1")
    return fails


def parse_geometry(s):
    try:
        v = tuple(int(x, 0) for x in s.split(","))
        assert len(v) == 3
        return v
    except Exception:
        raise argparse.ArgumentTypeError("expected SECTORSIZE,HEADS,SECTORS")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0],
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src", nargs="?")
    ap.add_argument("dst", nargs="?")
    ap.add_argument("--info", nargs="+", metavar="IMG", help="print header, partitions, BPBs")
    ap.add_argument("--survey", nargs="+", metavar="IMG", help="one class line per image")
    ap.add_argument("--verify", nargs=2, metavar=("SRC", "DST"),
                    help="compare every file in every FAT partition")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--new", metavar="SIZE", help="write a blank 8-head x 17-sector disk to "
                    "the one file argument; SIZE in MB (500, 500M) or cylinders (7500c)")
    ap.add_argument("--ipl-from", metavar="DONOR", help="take the IPL sector and loader "
                    "from this 512-byte-sector image instead of the source")
    ap.add_argument("--format", choices=("hdi", "raw"), help="default: from DST's extension")
    ap.add_argument("--heads", type=int, default=8)
    ap.add_argument("--spt", type=int, default=17)
    ap.add_argument("--src-geometry", type=parse_geometry, metavar="SS,H,S",
                    help="geometry of a raw source image")
    ap.add_argument("--force", action="store_true", help="overwrite DST")
    args = ap.parse_args(argv)

    if args.selftest:
        return selftest()
    try:
        if args.new is not None:
            if not args.src or args.dst:
                ap.error("--new SIZE takes exactly one file: the image to write")
            if args.heads != NEW_HEADS or args.spt != NEW_SPT or args.src_geometry \
                    or args.ipl_from:
                raise ConvertError("--new writes only the core's layout (8 heads x 17 "
                                   "sectors); --heads/--spt/--src-geometry/--ipl-from do "
                                   "not apply")
            cyls = parse_new_size(args.new)
            fmt = args.format or ("hdi" if args.src.lower().endswith(".hdi") else "raw")
            new_disk(cyls, args.src, fmt, force=args.force)
            return 0
        if args.info:
            for p in args.info:
                info(p, args)
            return 0
        if args.survey:
            for p in args.survey:
                try:
                    img = load_image(p)
                    cls, notes = classify(img)
                    print("%s\t%d/%d/%d\t%s\t%s" % (cls, img.ss, img.heads, img.spt,
                                                    " ".join(notes), p))
                except Exception as e:
                    print("error\t-\t%s\t%s" % (e, p))
            return 0
        if args.verify:
            # DST is what this tool writes: an HDI, or (the default for a name not ending in
            # .hdi) a raw image of 512-byte sectors in --heads x --spt, read back here the way
            # write_verified reads it.
            try:
                dst_img = load_image(args.verify[1])
            except ConvertError:
                dst_img = load_image(args.verify[1], (512, args.heads, args.spt))
            ok = verify(load_image(args.verify[0], args.src_geometry), dst_img)
            return 0 if ok else 1
        if not (args.src and args.dst):
            ap.error("SRC and DST are required (or --info/--survey/--verify/--selftest)")
        for other in [args.src] + ([args.ipl_from] if args.ipl_from else []):
            if same_file(args.dst, other):
                raise ConvertError("%s is the same file as %s: refusing to overwrite an input "
                                   "(even with --force)" % (args.dst, other))
        if os.path.exists(args.dst) and not args.force:
            raise ConvertError("%s exists (--force to overwrite)" % args.dst)
        if os.path.isdir(args.dst):
            raise ConvertError("%s is a directory" % args.dst)
        src = load_image(args.src, args.src_geometry)
        donor = load_image(args.ipl_from) if args.ipl_from else None
        dst = convert(src, args.heads, args.spt, donor)
        fmt = args.format or ("hdi" if args.dst.lower().endswith(".hdi") else "raw")
        if not write_verified(src, dst, args.dst, fmt):
            print("ERROR: the converted filesystems differ from the source; nothing was "
                  "written to %s" % args.dst)
            return 1
        print("wrote %s: %s, 512-byte sectors, %d heads x %d sectors x %d cylinders (verified)"
              % (args.dst, fmt.upper(), dst.heads, dst.spt, dst.cyls))
        return 0
    except (ConvertError, OSError) as e:
        print("error: %s" % e, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
