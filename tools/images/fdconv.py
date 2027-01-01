#!/usr/bin/env python3
"""Convert a PC-98 floppy image the core does not read (Virtual98 FDD, NFD r0/r1, and the FDIs
the core does not mount) into one it does: a raw .hdm when the disk is a plain uniform one of a
size the core knows, else a D88.

The input format is recognised from the file's contents. Each reader follows NP2kai's
floppy-image handlers (`diskimage/fd/`). The input is only read; the output is
read back and compared sector by sector before it is renamed into place.

Usage:
  tools/images/fdconv.py SRC [OUT.hdm | OUT.d88] [--lossy] [--force]
  tools/images/fdconv.py --info SRC [SRC...]       # the format, medium, layout, what would be dropped
  tools/images/fdconv.py --batch DIR [--lossy]     # every convertible image under DIR
  tools/images/fdconv.py --new {2hd,2dd,1.44} OUT.d88|OUT.hdm [--tight] [--force]
                                            # a blank disk with every track formatted, so a
                                            # program can format it again in place; each D88
                                            # track has room for any layout (--tight: none)
  tools/images/fdconv.py --repad IN.d88 OUT.d88 [--writable] [--force]
                                            # the same D88 with that room after every track
                                            # (--writable: clear its write-protect flag)
  tools/images/fdconv.py --selftest                # synthetic images of each format round-trip
"""

from __future__ import annotations

import argparse
import os
import struct
import sys
import tempfile

D88_TRACKS = 164
D88_HEADER = 0x20 + 4 * D88_TRACKS
D88_MAX_EXTENT = 2_000_000
D88_SCAN = 40

RAW_LAYOUTS = [
    (77, 8, 3, "2HD", 0), (78, 8, 3, "2HD", 0), (79, 8, 3, "2HD", 0), (80, 8, 3, "2HD", 0),
    (80, 15, 2, "2HD", 0), (80, 18, 2, "2HD", 1), (80, 21, 2, "2HD", 1),
    (77, 26, 1, "2HD", 0), (77, 9, 3, "2HD", 0),
    (80, 8, 2, "2DD", 0), (80, 9, 2, "2DD", 0),
]

VFDD_IDS = (b"VFD1.00\0", b"VFD1.01\0")
VFDD_TRK, VFDD_SEC = 160, 26
VFDD_HEAD = 220
VFDD_HEADERSIZE = VFDD_HEAD + 12 * VFDD_TRK * VFDD_SEC + 32
NFD_R0 = b"T98FDDIMAGE.R0\0"
NFD_R1 = b"T98FDDIMAGE.R1\0"
NFD_TRK0, NFD_TRK1, NFD_SEC = 163, 164, 26
NFD_HEAD0 = 0x120 + 16 * NFD_TRK0 * NFD_SEC + 0x10
NFD_HEAD1 = 0x3C0


class FormatError(Exception):
    pass


class Sector:
    __slots__ = ("c", "h", "r", "n", "data", "mfm", "ddam", "stat", "rpm")

    def __init__(self, c, h, r, n, data, mfm=True, ddam=False, stat=0, rpm=None):
        self.c, self.h, self.r, self.n = c, h, r, n
        self.data, self.mfm, self.ddam, self.stat = data, mfm, ddam, stat
        self.rpm = rpm   # the sector's rpm_flg; None = the disk's (set by Disk.add)

    def key(self):
        return (self.c, self.h, self.r, self.n, self.data, self.mfm, self.ddam, self.stat,
                self.rpm)


class Disk:
    """A floppy as physical tracks (index cylinder * 2 + head) of sectors in track order."""

    def __init__(self, fmt, media, rpm=0, protect=False):
        self.fmt, self.media, self.rpm, self.protect = fmt, media, rpm, protect
        self.tracks: dict[int, list[Sector]] = {}
        self.losses: list[str] = []
        self.notes: list[str] = []

    def add(self, trk, sec):
        if sec.rpm is None:
            sec.rpm = self.rpm
        self.tracks.setdefault(trk, []).append(sec)

    def nsectors(self):
        return sum(len(v) for v in self.tracks.values())


def secsize(n):
    if n > 8:
        raise FormatError("sector length code N=%d is beyond 8 (32 KB)" % n)
    return 128 << n


def _need(buf, off, size, what):
    if off < 0 or off + size > len(buf):
        raise FormatError("%s: offset 0x%X + %d is past the end of the file (%d bytes)"
                          % (what, off, size, len(buf)))
    return buf[off:off + size]



def read_vfdd(buf):
    if len(buf) < VFDD_HEADERSIZE or buf[:8] not in VFDD_IDS:
        raise FormatError("not a Virtual98 FDD image")
    wp, spdrv = struct.unpack_from("<hh", buf, 136)
    ids = [struct.unpack_from("<8Bi", buf, VFDD_HEAD + 12 * i)
           for i in range(VFDD_TRK * VFDD_SEC)]
    first, e17 = ids[0], ids[17]
    if first[7]:
        media, rpm = "2HD", 1 if (e17[6] == 1 and e17[7] == 1) else 0
    else:
        media, rpm = "2DD", 0
    disk = Disk("Virtual98 FDD (%s)" % buf[:7].decode("ascii"), media, rpm, wp != 0)
    for i, (c, h, r, n, d, ddam, mf, hd, ptr) in enumerate(ids):
        if c == 0xFF:
            continue
        size = secsize(n)
        if ptr in (0, -1):
            data = bytes([d]) * size
        else:
            data = _need(buf, ptr & 0xFFFFFFFF, size, "Virtual98 sector C%d H%d R%d" % (c, h, r))
        disk.add(i // VFDD_SEC, Sector(c, h, r, n, data, mfm=bool(mf), ddam=bool(ddam)))
        if bool(hd) != (media == "2HD"):
            disk.losses.append("track %d sector R%d is a %s sector on a %s disk (a D88 has "
                               "one medium)" % (i // VFDD_SEC, r, "2HD" if hd else "2DD", media))
    if spdrv:
        disk.notes.append("spdrv=%d: the image's special-read data is not carried (NP2kai's "
                          "reader does not use it either)" % spdrv)
    return disk


def read_fdi(buf):
    if len(buf) < 32:
        raise FormatError("not an FDI image")
    _, fddtype, hsize, _, ss, spt, heads, cyls = struct.unpack_from("<8I", buf, 0)
    if (ss & (ss - 1)) or not (ss & 0x7F80) or not 0 < spt < 256 or heads != 2 \
            or not 0 < cyls < 128:
        raise FormatError("not an FDI image (header fields out of NP2kai's accepted range)")
    if len(buf) != hsize + ss * spt * heads * cyls:
        raise FormatError("not an FDI image (size is not headersize + the data)")
    media, rpm = {0x10: ("2DD", 0), 0x70: ("2DD", 0), 0xF0: ("2DD", 0), 0x30: ("2HD", 1),
                  0xB0: ("2HD", 1), 0x50: ("2D", 0), 0xD0: ("2D", 0),
                  0x90: ("2HD", 0)}.get(fddtype & 0xF0, (None, 0))
    if media is None:
        raise FormatError("FDI fddtype 0x%X is not one NP2kai accepts" % fddtype)
    n = ss.bit_length() - 8
    disk = Disk("FDI", media, rpm)
    if media == "2D":
        disk.notes.append("a 2D disk: the D88 is type 0x00, which the core mounts but reads "
                          "cylinder 0 only")
    off = hsize
    for c in range(cyls):
        for h in range(heads):
            for r in range(1, spt + 1):
                disk.add(c * 2 + h, Sector(c, h, r, n, buf[off:off + ss]))
                off += ss
    return disk


PDA_MEDIA = {0x10: ("2DD", 0), 0x30: ("2HD", 1), 0x90: ("2HD", 0)}


def _pda_media(pda, n, sectors):
    """NP2kai fdd_nfd.c nfd_set_media: the PDA (0x10 2DD, 0x30 1.44 MB, 0x90 2HD) or, for 0,
    a guess from N and the sector count."""
    if pda == 0:
        pda = (0x10 if sectors <= 9 else 0x30 if sectors >= 17 else 0x90) if n == 2 else 0x90
    if pda not in PDA_MEDIA:
        raise FormatError("the first sector's PDA 0x%02X is not 0x10/0x30/0x90, the media "
                          "NP2kai's reader accepts" % pda)
    return PDA_MEDIA[pda]


def _nfd_common(buf, rev):
    hsize = struct.unpack_from("<I", buf, 0x110)[0]
    protect, heads = buf[0x114], buf[0x115]
    if not 1 <= heads <= 2:
        raise FormatError("NFD byHead %d is not 1 or 2" % heads)
    if hsize > len(buf) or hsize < (NFD_HEAD0 if rev == 0 else NFD_HEAD1):
        raise FormatError("NFD dwHeadSize 0x%X is smaller than the r%d header or past the end of "
                          "the file (NP2kai's reader refuses it too)" % (hsize, rev))
    return hsize, protect


def read_nfd0(buf):
    if len(buf) < NFD_HEAD0 or buf[:15] != NFD_R0:
        raise FormatError("not an NFD r0 image")
    hsize, protect = _nfd_common(buf, 0)
    entries = []
    for t in range(NFD_TRK0):
        for i in range(NFD_SEC):
            e = struct.unpack_from("<11B", buf, 0x120 + 16 * (t * NFD_SEC + i))
            if e[0] != 0xFF:
                entries.append((t, e))
    if not entries:
        raise FormatError("NFD r0 holds no sector")
    # The medium: NP2kai takes the first sector's PDA (nfd_set_media(fdd, sec->byPDA, sec->N,
    # NFD_SECMAX)). For a PDA of 0 it passes the table width 26 as the sector count, which
    # guesses 1.44 MB for every 512-byte disk; the track's real count is used here instead.
    t0, e0 = entries[0]
    count0 = sum(1 for t, _ in entries if t == t0)
    media, rpm = _pda_media(e0[10], e0[3], count0)
    if e0[10] == 0:
        notes = ["PDA 0: the medium (%s%s) is guessed from N and the track's %d sectors"
                 % (media, " 1.44 MB" if rpm else "", count0)]
    else:
        notes = []
    disk = Disk("NFD r0", media, rpm, protect != 0)
    disk.notes += notes
    off = hsize
    for t, (c, h, r, n, mfm, ddam, st, st0, st1, st2, pda) in entries:
        size = secsize(n)
        data = _need(buf, off, size, "NFD sector C%d H%d R%d" % (c, h, r))
        off += size
        sec = Sector(c, h, r, n, data, bool(mfm), bool(ddam), st)
        disk.add(t, sec)
        _nfd_losses(disk, sec, t, r, st, (st0, st1, st2), pda, media, rpm)
    if off != len(buf):
        disk.notes.append("%d bytes after the last sector's data are ignored" % (len(buf) - off))
    return disk


# The ST1/ST2 the core answers for a sector of each D88 status (pc9821_fdc, after MAME upd765.cpp
# read_data_continue and read_track_continue); a deleted mark adds CM (0x40) when the command reaches the data
# mark. The dumps in the library record the same pairs.
D88_ST12 = {0x00: (0x00, 0x00), 0x10: (0x00, 0x40), 0xA0: (0x20, 0x00), 0xB0: (0x20, 0x20),
            0xC0: (0x04, 0x00), 0xE0: (0x01, 0x00), 0xF0: (0x01, 0x01)}


def st_regenerated(st, ddam, st1, st2, cmd=0x06):
    """True if the core gives these ST1/ST2 to command CMD for a D88 sector of status ST and this mark.
    CM marks a deleted sector under READ DATA or READ DIAGNOSTIC, a normal one under READ DELETED DATA
    (MAME upd765.cpp READ_DATA_BLOCK_HEADER). Only a command that reaches the data mark sets it: none after a
    missing ID, data or mark, and after an ID CRC only READ DIAGNOSTIC (read_track_continue SCAN_ID)."""
    want = D88_ST12.get(st)
    deleted = ddam or st == 0x10
    mark = st in (0x00, 0x10, 0xB0) or (st == 0xA0 and cmd == 0x02)
    cm = mark and deleted != (cmd == 0x0C)
    return want is not None and (st1, st2) == (want[0], (want[1] & ~0x40) | (0x40 if cm else 0))


def _nfd_losses(disk, sec, t, r, st, sts, pda, media, rpm):
    if st and any(sts) and not st_regenerated(st, sec.ddam, sts[1], sts[2]):
        disk.losses.append("track %d R%d: status 0x%02X is kept, its ST0/ST1/ST2 %02X %02X %02X "
                           "are dropped" % ((t, r, st) + tuple(sts)))
    other = PDA_MEDIA.get(pda)
    if pda and other != (media, rpm) and other and other[0] == media == "2HD":
        sec.rpm = other[1]
        note = "a 1.2 MB and a 1.44 MB sector share the disk: each keeps its own rpm_flg in a " \
               "type 0x21 D88"
        if note not in disk.notes:
            disk.notes.append(note)
    elif pda and other != (media, rpm):
        disk.losses.append("track %d R%d is a PDA 0x%02X sector on a %s disk (a D88 has one "
                           "medium; NP2kai's reader never matches it either)" % (t, r, pda, media))


def read_nfd1(buf):
    if len(buf) < NFD_HEAD1 or buf[:15] != NFD_R1:
        raise FormatError("not an NFD r1 image")
    hsize, protect = _nfd_common(buf, 1)
    heads = list(struct.unpack_from("<164I", buf, 0x120))
    if struct.unpack_from("<I", buf, 0x3B0)[0]:
        raise FormatError("NFD r1 dwAddInfo is not 0 (an extension NP2kai refuses)")
    order = sorted((pos, t) for t, pos in enumerate(heads) if pos)
    tracks = []
    prev_end = NFD_HEAD1
    for pos, t in order:
        nsec, ndiag = struct.unpack_from("<HH", _need(buf, pos, 16, "NFD r1 track %d" % t))
        end = pos + 16 + 16 * (nsec + ndiag)
        if pos < prev_end or end > hsize:
            raise FormatError("NFD r1 track %d info overlaps or passes dwHeadSize" % t)
        prev_end = end
        secs = [struct.unpack_from("<12B", buf, pos + 16 + 16 * j) for j in range(nsec)]
        diags = [struct.unpack_from("<10BIB", buf, pos + 16 + 16 * (nsec + j))
                 for j in range(ndiag)]
        tracks.append((t, secs, diags))
    first = next(((t, s) for t, s, _ in tracks if s), None)
    if first is None:
        raise FormatError("NFD r1 holds no sector")
    t0, s0 = first
    media, rpm = _pda_media(s0[0][11], s0[0][3], len(s0))
    disk = Disk("NFD r1", media, rpm, protect != 0)
    if s0[0][11] == 0:
        disk.notes.append("PDA 0: the medium (%s%s) is guessed from N and the track's %d sectors"
                          % (media, " 1.44 MB" if rpm else "", len(s0)))
    off = hsize
    for t, secs, diags in tracks:
        for (c, h, r, n, mfm, ddam, st, st0, st1, st2, retry, pda) in secs:
            size = secsize(n)
            data = _need(buf, off, size * (retry + 1), "NFD r1 sector C%d H%d R%d" % (c, h, r))
            off += size * (retry + 1)
            sec = Sector(c, h, r, n, data[:size], bool(mfm), bool(ddam), st)
            disk.add(t, sec)
            if retry and any(data[k * size:(k + 1) * size] != data[:size]
                             for k in range(1, retry + 1)):
                disk.losses.append("track %d R%d: %d retry copies that differ from the first "
                                   "are dropped (only the first copy is kept)" % (t, r, retry))
            _nfd_losses(disk, sec, t, r, st, (st0, st1, st2), pda, media, rpm)
        # A special read of a sector the track holds, with its status and data, says nothing more. One
        # of an ID the track lacks (a hidden sector) becomes a sector with that status, unless it is a
        # READ DIAGNOSTIC that found no such ID (ST1 ND), its copies differ, or the core would not answer
        # its command with its ST1/ST2.
        known = {(s.c, s.h, s.r, s.n): s for s in disk.tracks.get(t, [])}
        mfm = all(s.mfm for s in disk.tracks.get(t, []))
        for (cmd, c, h, r, n, st, st0, st1, st2, retry, dlen, pda) in diags:
            if not dlen or dlen > 0x8000:
                raise FormatError("NFD r1 track %d: special-read length %d" % (t, dlen))
            data = _need(buf, off, dlen * (retry + 1), "NFD r1 special read on track %d" % t)
            off += dlen * (retry + 1)
            first = data[:dlen]
            same = all(data[k * dlen:(k + 1) * dlen] == first for k in range(1, retry + 1))
            sec = known.get((c, h, r, n))
            if sec is not None:
                if same and sec.stat == st and len(sec.data) >= dlen and sec.data[:dlen] == first:
                    continue
            elif cmd in (0x02, 0x06, 0x0C) and not (cmd == 0x02 and st1 & 0x04) and same:
                # No mark is recorded (NFD_DIAG_ID1): it is the one the command reads, or the other
                # when ST2 CM is set. A status 0x10 that only reports that CM is not a deleted mark.
                ddam = (cmd == 0x0C) != bool(st2 & 0x40)
                st_d88 = 0x00 if (st == 0x10 and not ddam) else st
                if st_regenerated(st_d88, ddam, st1, st2, cmd):
                    sec = Sector(c, h, r, n, first, mfm, ddam, st_d88)
                    disk.add(t, sec)
                    known[(c, h, r, n)] = sec
                    _nfd_losses(disk, sec, t, r, 0, (0, 0, 0), pda, media, rpm)
                    continue
            disk.losses.append("track %d: special-read entry (command 0x%02X, C%d H%d R%d N%d, "
                               "%d bytes) is dropped%s" % (t, cmd, c, h, r, n, dlen,
                                                          "" if same else ": its copies differ"))
    if off != len(buf):
        disk.notes.append("%d bytes after the last data are ignored" % (len(buf) - off))
    return disk


D88_MEDIA = {0x00: "2D", 0x10: "2DD", 0x20: "2HD"}


def read_d88(buf):
    if len(buf) < D88_HEADER:
        raise FormatError("not a D88 image")
    fd_type, fd_size = buf[0x1B], struct.unpack_from("<I", buf, 0x1C)[0]
    if fd_type & 0xF0 not in D88_MEDIA or fd_size != len(buf):
        raise FormatError("not a D88 image (fd_type 0x%02X, fd_size %d, file %d bytes)"
                          % (fd_type, fd_size, len(buf)))
    rpm = 1 if (fd_type & 0x0F) else 0
    disk = Disk("D88", D88_MEDIA[fd_type & 0xF0], rpm, bool(buf[0x1A] & 0x10))
    for t, pos in enumerate(struct.unpack_from("<164I", buf, 0x20)):
        if not pos:
            continue
        count = None
        k = 0
        while count is None or k < count:
            c, h, r, n, nsec, mfm, ddam, st = struct.unpack_from(
                "<4BH3B", _need(buf, pos, 16, "D88 track %d" % t))
            size = struct.unpack_from("<H", buf, pos + 14)[0]
            if count is None:
                count = nsec
                if count == 0:
                    break
            data = _need(buf, pos + 16, size, "D88 track %d sector %d" % (t, k))
            disk.add(t, Sector(c, h, r, n, data, not (mfm & 0x40), bool(ddam & 0x10), st,
                               1 if rpm and buf[pos + 13] == 1 else 0 if rpm else None))
            pos += 16 + size
            k += 1
    return disk


def read_any(buf):
    """Recognise the format from the contents (never the name)."""
    if buf[:15] == NFD_R0:
        return read_nfd0(buf)
    if buf[:15] == NFD_R1:
        return read_nfd1(buf)
    if buf[:8] in VFDD_IDS:
        return read_vfdd(buf)
    try:
        return read_d88(buf)
    except FormatError:
        pass
    try:
        return read_fdi(buf)
    except FormatError:
        pass
    raise FormatError("not a Virtual98 FDD, FDI, NFD r0/r1 or D88 image (%d bytes)%s"
                      % (len(buf), "; a raw image of this size is already read by the core"
                         if raw_layout_of_size(len(buf)) else ""))


def raw_layout_of_size(size):
    for cyls, spt, n, media, rpm in RAW_LAYOUTS:
        if cyls * 2 * spt * (128 << n) == size:
            return cyls, spt, n, media, rpm
    return None



def raw_blockers(disk):
    """Why DISK cannot be a raw image ([] = it can)."""
    why = []
    if disk.losses:
        why.append("it carries data a raw image cannot hold")
    if not disk.tracks:
        return why + ["it has no tracks"]
    ntrk = max(disk.tracks) + 1
    sec0 = disk.tracks.get(0, [None])[0]
    if sec0 is None:
        return why + ["track 0 is missing"]
    spt, n = len(disk.tracks[0]), sec0.n
    for t in range(ntrk):
        secs = disk.tracks.get(t)
        if not secs:
            why.append("track %d is missing" % t)
            break
        if len(secs) != spt or sorted(s.r for s in secs) != list(range(1, spt + 1)):
            why.append("track %d has sectors %s, not R 1..%d"
                       % (t, sorted(s.r for s in secs), spt))
            break
        bad = [s for s in secs if s.n != n or s.c != t // 2 or s.h != t % 2 or not s.mfm
               or s.ddam or s.stat or s.rpm != disk.rpm or len(s.data) != 128 << n]
        if bad:
            s = bad[0]
            why.append("track %d R%d is not a plain sector (C%d H%d N%d %s%s status 0x%02X)"
                       % (t, s.r, s.c, s.h, s.n, "MFM" if s.mfm else "FM",
                          " deleted" if s.ddam else "", s.stat))
            break
    if why:
        return why
    lay = raw_layout_of_size(ntrk * spt * (128 << n))
    if lay is None or lay[1:3] != (spt, n):
        return ["%d cylinders x 2 x %d x %d bytes is not a raw size the core reads"
                % (ntrk // 2, spt, 128 << n)]
    if lay[3:] != (disk.media, disk.rpm):
        return ["the raw size reads as %s%s, the disk is %s%s"
                % (lay[3], " 1.44 MB" if lay[4] else "", disk.media,
                   " 1.44 MB" if disk.rpm else "")]
    return []


def write_raw(disk):
    out = bytearray()
    for t in range(max(disk.tracks) + 1):
        for s in sorted(disk.tracks[t], key=lambda s: s.r):
            out += s.data
    return bytes(out)


def write_d88(disk, name=b""):
    big = [t for t in disk.tracks if t >= D88_TRACKS]
    if big:
        raise FormatError("tracks %s are past the D88's %d" % (big, D88_TRACKS))
    mixed = disk.media == "2HD" and any(s.rpm for v in disk.tracks.values() for s in v)
    fd_type = {"2D": 0x00, "2DD": 0x10, "2HD": 0x20}[disk.media] | (1 if disk.rpm or mixed else 0)
    for t, secs in sorted(disk.tracks.items()):
        if len(secs) > D88_SCAN:
            disk.notes.append("track %d has %d sectors: NP2kai's D88 reader scans only the first "
                              "%d of a track (fdd_d88.c `for (sec=0; sec<40; )`), so the rest "
                              "are written but never found" % (t, len(secs), D88_SCAN))
    body = bytearray()
    table = [0] * D88_TRACKS
    for t in sorted(disk.tracks):
        secs = disk.tracks[t]
        table[t] = D88_HEADER + len(body)
        for s in secs:
            hdr = struct.pack("<4BH3B5BH", s.c, s.h, s.r, s.n, len(secs),
                              0x00 if s.mfm else 0x40, 0x10 if s.ddam else 0x00, s.stat,
                              0, 0, 0, 0, 1 if s.rpm else 0, len(s.data))
            body += hdr + s.data
    head = bytearray(D88_HEADER)
    head[0:17] = (name[:16] + b"\0" * 17)[:17]
    head[0x1A] = 0x10 if disk.protect else 0x00
    head[0x1B] = fd_type
    struct.pack_into("<I", head, 0x1C, D88_HEADER + len(body))
    struct.pack_into("<164I", head, 0x20, *table)
    return bytes(head + body)


def same_sectors(a, b):
    """Every track of A in B, sector for sector (ID, flags, status, data) in the same order."""
    if sorted(a.tracks) != sorted(b.tracks):
        return False
    for t in a.tracks:
        x = a.tracks[t]
        y = b.tracks[t]
        if len(x) != len(y):
            return False
        if [s.key() for s in x] != [s.key() for s in y] and \
                sorted(s.key() for s in x) != sorted(s.key() for s in y):
            return False
    return True


def convert_bytes(buf, kind, lossy=False, name=b""):
    """(output bytes, disk, kind) for the image BUF; KIND 'hdm', 'd88' or None (auto)."""
    disk = read_any(buf)
    if kind is None:
        kind = "d88" if raw_blockers(disk) else "hdm"
    if kind == "hdm":
        why = raw_blockers(disk)
        if why:
            raise FormatError("cannot be a raw .hdm: %s; write a .d88 instead" % "; ".join(why))
        if disk.protect:
            disk.notes.append("the write-protect flag is dropped: a raw .hdm carries none (a D88 "
                              "does)")
        out = write_raw(disk)
        back = read_raw(out)
    else:
        if disk.losses and not lossy:
            raise FormatError("a D88 cannot hold everything in this image (--lossy converts "
                              "it anyway and drops it): %s; e.g.\n  %s"
                              % (loss_tally(disk.losses), "\n  ".join(_summary(disk.losses, 3))))
        out = write_d88(disk, name)
        if len(out) > D88_MAX_EXTENT:
            raise FormatError("the D88 would be %d bytes; the core reads a D88 of at most %d"
                              % (len(out), D88_MAX_EXTENT))
        back = read_d88(out)
    if not same_sectors(disk, back):
        raise FormatError("internal error: the output does not read back as the source")
    return out, disk, kind


def read_raw(buf):
    lay = raw_layout_of_size(len(buf))
    if lay is None:
        raise FormatError("not a raw size the core reads")
    cyls, spt, n, media, rpm = lay
    disk = Disk("raw", media, rpm)
    ss = 128 << n
    off = 0
    for c in range(cyls):
        for h in range(2):
            for r in range(1, spt + 1):
                disk.add(c * 2 + h, Sector(c, h, r, n, buf[off:off + ss]))
                off += ss
    return disk


LOSS_KINDS = (("special-read", "special-read (READ DIAGNOSTIC) entries"),
              ("retry", "sectors whose differing retry copies are dropped (first copy kept)"),
              ("ST0/ST1/ST2", "error sectors whose ST0/ST1/ST2 are dropped (status kept)"),
              ("medium", "sectors of a second medium"),
              ("rpm_flg", "sectors with another rpm_flg"))


def loss_tally(losses):
    """'N what; M what' over the loss lines, by kind."""
    out = []
    for word, what in LOSS_KINDS:
        n = sum(1 for x in losses if word in x)
        if n:
            out.append("%d %s" % (n, what))
    return "; ".join(out)


def _summary(lines, limit=12):
    return lines if len(lines) <= limit else lines[:limit] + ["... and %d more"
                                                               % (len(lines) - limit)]


def describe(disk):
    out = ["format %s, medium %s%s%s, %d tracks, %d sectors"
           % (disk.fmt, disk.media, " 1.44 MB (rpm 1)" if disk.rpm else "",
              ", write-protected" if disk.protect else "", len(disk.tracks), disk.nsectors())]
    why = raw_blockers(disk)
    out.append("raw .hdm: " + ("possible (lossless)" if not why else "no - " + "; ".join(why)))
    out += ["note: " + x for x in disk.notes]
    if disk.losses:
        out.append("D88 cannot hold: " + loss_tally(disk.losses))
    out += ["  " + x for x in _summary(disk.losses)]
    return "\n".join(out)



def same_file(a, b):
    try:
        return os.path.samefile(a, b)
    except OSError:
        return False


def write_atomic(data, dst):
    """DST via a temporary name in its folder; renamed into place only after it reads back."""
    d = os.path.dirname(os.path.abspath(dst))
    fd, tmp = tempfile.mkstemp(prefix="." + os.path.basename(dst) + ".", suffix=".part", dir=d)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        umask = os.umask(0)
        os.umask(umask)
        os.chmod(tmp, 0o666 & ~umask)
        with open(tmp, "rb") as f:
            if f.read() != data:
                raise FormatError("the temporary output does not read back as written")
        os.replace(tmp, dst)
        tmp = None
    finally:
        if tmp is not None and os.path.exists(tmp):
            os.unlink(tmp)


def kind_of(path):
    ext = os.path.splitext(path)[1].lower()
    if ext == ".d88":
        return "d88"
    if ext == ".hdm":
        return "hdm"
    raise FormatError("%s: the output name must end in .hdm or .d88" % path)


def convert_file(src, dst=None, lossy=False, force=False, log=print):
    with open(src, "rb") as f:
        buf = f.read()
    name = os.path.splitext(os.path.basename(src))[0].encode("latin-1", "replace")
    kind = kind_of(dst) if dst else None
    out, disk, kind = convert_bytes(buf, kind, lossy, name)
    dst = dst or os.path.splitext(src)[0] + "." + kind
    if same_file(src, dst) or os.path.abspath(src) == os.path.abspath(dst):
        raise FormatError("%s is the input file: refusing (even with --force)" % dst)
    if os.path.isdir(dst):
        raise FormatError("%s is a directory" % dst)
    if os.path.exists(dst) and not force:
        raise FormatError("%s exists (--force to overwrite)" % dst)
    write_atomic(out, dst)
    for x in disk.notes:
        log("note: " + x)
    if disk.losses:
        log("dropped (--lossy): " + loss_tally(disk.losses))
    log("wrote %s: %s from %s, %s%s, %d tracks, %d sectors (verified)"
        % (dst, kind.upper(), disk.fmt, disk.media, " 1.44 MB" if disk.rpm else "",
           len(disk.tracks), disk.nsectors()))
    return dst


# The standard layout of each medium (cylinders, sectors per track, N, medium, rpm); every one is
# a size the core reads raw (RAW_LAYOUTS).
NEW_LAYOUTS = {
    "2hd": (77, 8, 3, "2HD", 0),
    "2dd": (80, 8, 2, "2DD", 0),
    "1.44": (80, 18, 2, "2HD", 1),
}
BLANK_FILL = 0xE5


def new_disk(layout):
    """A blank disk of LAYOUT: every track present and formatted, each sector filled with 0xE5."""
    cyls, spt, n, media, rpm = NEW_LAYOUTS[layout]
    disk = Disk("new", media, rpm)
    for c in range(cyls):
        for h in range(2):
            for r in range(1, spt + 1):
                disk.add(c * 2 + h, Sector(c, h, r, n, bytes([BLANK_FILL]) * secsize(n)))
    return disk


def new_bytes(layout, kind, tight=False):
    """(output bytes, disk) of a blank LAYOUT disk as KIND 'd88' or 'hdm', read back and compared.
    A D88's tracks get FORMAT_ROOM bytes each unless TIGHT."""
    disk = new_disk(layout)
    if kind == "hdm":
        out = write_raw(disk)
        back = read_raw(out)
    else:
        out = write_d88(disk, b"BLANK")
        if not tight:
            out = repad_bytes(out)[0]
        back = read_d88(out)
    if not same_sectors(disk, back):
        raise FormatError("internal error: the output does not read back as written")
    return out, disk


def new_file(layout, dst, force=False, log=print, tight=False):
    kind = kind_of(dst)
    if os.path.isdir(dst):
        raise FormatError("%s is a directory" % dst)
    if os.path.exists(dst) and not force:
        raise FormatError("%s exists (--force to overwrite)" % dst)
    out, disk = new_bytes(layout, kind, tight)
    write_atomic(out, dst)
    cyls, spt, n, media, rpm = NEW_LAYOUTS[layout]
    log("wrote %s: blank %s %s%s, %d tracks of %d x %d-byte sectors, every track formatted%s"
        % (dst, kind.upper(), media, " 1.44 MB" if rpm else "", len(disk.tracks), spt,
           secsize(n), ", each with room for a %d-byte track" % FORMAT_ROOM
           if kind == "d88" and not tight else ""))
    return dst


# The track a FORMAT writes into a D88: SC records of a 16-byte header and 128 << N bytes, while
# the track stays under D88TRACKMAX (NP2kai fdd_d88.c:10 `#define D88TRACKMAX 10600`, :709
# `if ((formatpos + sizeof(_D88SEC) + size) < D88TRACKMAX) {`); the same bound on every medium.
D88_TRACKMAX = 10600


def format_track_bytes(spt, n):
    return spt * (16 + secsize(n))


def _format_max(n):
    """The most records of 128 << N bytes a FORMAT writes into one D88 track."""
    return (D88_TRACKMAX - 1) // (16 + secsize(n))


FORMAT_ROOM = max(format_track_bytes(_format_max(n), n) for n in range(9))

# Layouts a guest formats, as (sectors, N): the reserve holds each, and a reduced one is reported
# as the largest of these it holds.
FORMAT_LAYOUTS = {
    "2HD": [(8, 3), (9, 3), (10, 3), (15, 2), (18, 2), (20, 2), (26, 1)],
    "2DD": [(8, 2), (9, 2), (10, 2), (16, 1), (5, 3)],
}


def _layout_name(spt, n):
    return "%dx%d" % (spt, secsize(n))


def largest_layout(room):
    """The largest FORMAT_LAYOUTS entry of at most ROOM bytes, as text, or None."""
    fits = sorted((format_track_bytes(spt, n), _layout_name(spt, n))
                  for v in FORMAT_LAYOUTS.values() for spt, n in v
                  if format_track_bytes(spt, n) <= room)
    return fits[-1][1] if fits else None


def _d88_walk(buf, pos, t):
    """The bytes the sector records of the track at POS take (the walk of read_d88)."""
    count, k, end = None, 0, pos
    while count is None or k < count:
        hdr = _need(buf, end, 16, "D88 track %d" % t)
        if count is None:
            count = struct.unpack_from("<H", hdr, 4)[0]
            if count == 0:
                break
        end += 16 + struct.unpack_from("<H", hdr, 14)[0]
        k += 1
    return end - pos


def repad_bytes(buf, room=FORMAT_ROOM, writable=False):
    """(output bytes, room used, notes): the D88 BUF with every track's extent (the distance to
    the next track pointer, or to fd_size for the last) at least ROOM bytes. Each track's old
    extent is copied as it is and zeros follow; the header keeps every byte but fd_size and the
    track table, and the write-protect bit when WRITABLE. ROOM is lowered when the result would
    pass D88_MAX_EXTENT."""
    disk = read_d88(buf)
    if len(buf) > D88_MAX_EXTENT:
        raise FormatError("the D88 is %d bytes; the core reads a D88 of at most %d"
                          % (len(buf), D88_MAX_EXTENT))
    table = list(struct.unpack_from("<164I", buf, 0x20))
    starts = sorted(set(p for p in table if p))
    if not starts:
        raise FormatError("the D88 has no tracks")
    if starts[0] < D88_HEADER:
        raise FormatError("a track starts at 0x%X, inside the %d-byte track table"
                          % (starts[0], D88_HEADER))
    ext = {p: (starts[i + 1] if i + 1 < len(starts) else len(buf)) - p
           for i, p in enumerate(starts)}
    for t, p in enumerate(table):
        if p and _d88_walk(buf, p, t) > ext[p]:
            raise FormatError("track %d's sectors run past the next track (%d bytes in a "
                              "%d-byte extent)" % (t, _d88_walk(buf, p, t), ext[p]))
    notes = []
    lead = starts[0]

    def total(r):
        return lead + sum(max(e, r) for e in ext.values())
    if total(room) > D88_MAX_EXTENT:
        lo, hi = 0, room
        while lo < hi:
            mid = (lo + hi + 1) // 2
            lo, hi = (mid, hi) if total(mid) <= D88_MAX_EXTENT else (lo, mid - 1)
        notes.append("room lowered from %d to %d bytes a track to stay under %d bytes; the "
                     "largest layout it holds is %s" % (room, lo, D88_MAX_EXTENT,
                                                       largest_layout(lo) or "none"))
        room = lo
    out = bytearray(buf[:lead])
    moved = {}
    for p in starts:
        moved[p] = len(out)
        out += buf[p:p + ext[p]] + bytes(max(0, room - ext[p]))
    struct.pack_into("<I", out, 0x1C, len(out))
    struct.pack_into("<164I", out, 0x20, *[moved[p] if p else 0 for p in table])
    if writable:
        out[0x1A] &= ~0x10 & 0xFF
    out = bytes(out)
    back = read_d88(out)
    if any([s.key() for s in disk.tracks[t]] != [s.key() for s in back.tracks.get(t, [])]
           for t in disk.tracks) or sorted(back.tracks) != sorted(disk.tracks) or \
            out[:0x1A] != buf[:0x1A] or out[0x1B] != buf[0x1B] or out[0x20 + 4 * D88_TRACKS:lead] != buf[0x20 + 4 * D88_TRACKS:lead]:
        raise FormatError("internal error: the output does not read back as the source")
    return out, room, notes


def repad_file(src, dst, force=False, log=print, writable=False):
    if kind_of(dst) != "d88":
        raise FormatError("%s: --repad writes a .d88" % dst)
    if same_file(src, dst) or os.path.abspath(src) == os.path.abspath(dst):
        raise FormatError("%s is the input file: refusing (even with --force)" % dst)
    if os.path.isdir(dst):
        raise FormatError("%s is a directory" % dst)
    if os.path.exists(dst) and not force:
        raise FormatError("%s exists (--force to overwrite)" % dst)
    with open(src, "rb") as f:
        buf = f.read()
    out, room, notes = repad_bytes(buf, writable=writable)
    write_atomic(out, dst)
    if writable and buf[0x1A] & 0x10:
        notes.append("the write-protect flag is cleared")
    for x in notes:
        log("note: " + x)
    log("wrote %s: every track has room for a %d-byte track; %d -> %d bytes, every sector "
        "unchanged (verified)" % (dst, room, len(buf), len(out)))
    return dst


BATCH_EXTS = (".nfd", ".fdi", ".fdd")


def find_images(root):
    found = []
    for d, dirs, files in os.walk(root):
        dirs[:] = sorted(x for x in dirs if not x.startswith("."))
        found += [os.path.join(d, f) for f in sorted(files)
                  if f.lower().endswith(BATCH_EXTS) and not f.startswith(".")]
    return found


def batch(root, lossy=False, log=print):
    """Convert every image under ROOT; returns the number that failed or were refused."""
    if not os.path.isdir(root):
        log("fdconv: %s is not a directory" % root)
        return 1
    imgs = find_images(root)
    log("fdconv: %d .nfd/.fdi/.fdd file(s) under %s" % (len(imgs), root))
    made = skipped = failed = ignored = 0
    claimed = set()
    for src in imgs:
        rel = os.path.relpath(src, root)
        try:
            with open(src, "rb") as f:
                buf = f.read()
            name = os.path.splitext(os.path.basename(src))[0].encode("latin-1", "replace")
            if src.lower().endswith(".fdd") and buf[:8] not in VFDD_IDS:
                log("%s\n  not converted: no VFD1.00/VFD1.01 header, so not a Virtual98 FDD "
                    "(a raw .fdd is read by the core as it is)" % rel)
                ignored += 1
                continue
            out, disk, kind = convert_bytes(buf, None, lossy, name)
        except (FormatError, OSError) as e:
            log("%s\n  SKIP: %s" % (rel, str(e).replace("\n", "\n  ")))
            failed += 1
            continue
        dst = os.path.splitext(src)[0] + "." + kind
        key = os.path.normcase(os.path.abspath(dst))
        if key in claimed:
            log("%s\n  SKIP: %s is written from another image of the same name"
                % (rel, os.path.basename(dst)))
            failed += 1
            continue
        claimed.add(key)
        if os.path.exists(dst):
            with open(dst, "rb") as f:
                if f.read() == out:
                    log("%s\n  up to date: %s" % (rel, os.path.basename(dst)))
                    skipped += 1
                    continue
            log("%s\n  SKIP: %s exists with other contents; not replacing it"
                % (rel, os.path.basename(dst)))
            failed += 1
            continue
        try:
            write_atomic(out, dst)
        except (FormatError, OSError) as e:
            log("%s\n  FAILED: %s" % (rel, e))
            failed += 1
            continue
        log("%s\n  %s %s%s -> %s%s" % (rel, disk.fmt, disk.media, " 1.44 MB" if disk.rpm else "",
                                        os.path.basename(dst),
                                        " (dropped: %s)" % loss_tally(disk.losses)
                                        if disk.losses else ""))
        for x in disk.notes:
            log("  note: " + x)
        made += 1
    log("fdconv: %d converted, %d already up to date, %d skipped or failed, %d .fdd not "
        "Virtual98" % (made, skipped, failed, ignored))
    return failed



def _pattern(t, r, size, salt=0):
    return bytes(((t * 37 + r * 11 + i + salt) * 7) & 0xFF for i in range(size))


def make_fdi(cyls, spt, n, fddtype, hsize=4096):
    ss = 128 << n
    data = b"".join(_pattern(c * 2 + h, r, ss) for c in range(cyls) for h in range(2)
                    for r in range(1, spt + 1))
    hdr = struct.pack("<8I", 0, fddtype, hsize, len(data), ss, spt, 2, cyls)
    return hdr + bytes(hsize - 32) + data


def make_vfdd(cyls, spt, n, hd=True, filled=()):
    """filled: (track, R) sectors stored as a D-byte fill (dataPoint 0)."""
    head = bytearray(VFDD_HEADERSIZE)
    head[0:8] = VFDD_IDS[0]
    data = bytearray()
    ss = 128 << n
    for t in range(cyls * 2):
        for i in range(spt):
            r = i + 1
            if (t, r) in filled:
                ptr = 0
            else:
                ptr = VFDD_HEADERSIZE + len(data)
                data += _pattern(t, r, ss)
            struct.pack_into("<8Bi", head, VFDD_HEAD + 12 * (t * VFDD_SEC + i),
                             t // 2, t % 2, r, n, 0xE5, 0, 1, 1 if hd else 0, ptr)
    for t in range(cyls * 2, VFDD_TRK):
        for i in range(VFDD_SEC):
            head[VFDD_HEAD + 12 * (t * VFDD_SEC + i)] = 0xFF
    for t in range(cyls * 2):
        for i in range(spt, VFDD_SEC):
            head[VFDD_HEAD + 12 * (t * VFDD_SEC + i)] = 0xFF
    return bytes(head + data)


def make_nfd0(tracks, pda=0x90, pdas=None, protect=0, sts=None):
    """tracks: {t: [(c, h, r, n, mfm, ddam, status)]}; data is _pattern(t, r, size); PDAS
    {(t, r): pda} overrides PDA for a sector, STS {(t, r): (st0, st1, st2)} its ST bytes."""
    pdas, sts = pdas or {}, sts or {}
    head = bytearray(NFD_HEAD0)
    head[0x114] = protect
    head[0:15] = NFD_R0
    struct.pack_into("<I", head, 0x110, NFD_HEAD0)
    head[0x115] = 2
    for i in range(NFD_TRK0 * NFD_SEC):
        head[0x120 + 16 * i] = 0xFF
    data = bytearray()
    for t in sorted(tracks):
        for i, (c, h, r, n, mfm, ddam, st) in enumerate(tracks[t]):
            st012 = sts.get((t, r), (0x40 if st else 0, 0x20 if st else 0, 0))
            struct.pack_into("<11B", head, 0x120 + 16 * (t * NFD_SEC + i),
                             c, h, r, n, mfm, ddam, st, *st012, pdas.get((t, r), pda))
            data += _pattern(t, r, 128 << n)
    return bytes(head + data)


def make_nfd1(tracks, pda=0x90, retries=None, diags=None):
    """retries {(t, r): copies-1}: the extra copies differ; diags {t: [dlen, or (cmd, r, n, st, st1,
    st2, [copy, ...])]}: a bare dlen is a READ DATA of R1 N3 with zero data."""
    retries, diags = retries or {}, diags or {}
    info = bytearray()
    heads = [0] * NFD_TRK1
    order = sorted(set(tracks) | set(diags))
    for t in order:
        heads[t] = NFD_HEAD1 + len(info)
        secs, dg = tracks.get(t, []), diags.get(t, [])
        info += struct.pack("<HH12x", len(secs), len(dg))
        for (c, h, r, n, mfm, ddam, st) in secs:
            info += struct.pack("<12B4x", c, h, r, n, mfm, ddam, st, 0, 0, 0,
                                retries.get((t, r), 0), pda)
        for d in dg:
            if isinstance(d, int):
                info += struct.pack("<10BIBx", 0x06, t // 2, t % 2, 1, 3, 0, 0, 0, 0, 0, d, pda)
            else:
                cmd, r, n, st, st1, st2, copies = d
                info += struct.pack("<10BIBx", cmd, t // 2, t % 2, r, n, st, 0, st1, st2,
                                    len(copies) - 1, len(copies[0]), pda)
    hsize = NFD_HEAD1 + len(info)
    head = bytearray(NFD_HEAD1)
    head[0:15] = NFD_R1
    struct.pack_into("<I", head, 0x110, hsize)
    head[0x115] = 2
    struct.pack_into("<164I", head, 0x120, *heads)
    data = bytearray()
    for t in order:
        for (c, h, r, n, mfm, ddam, st) in tracks.get(t, []):
            for k in range(retries.get((t, r), 0) + 1):
                data += _pattern(t, r, 128 << n, salt=k)
        for d in diags.get(t, []):
            data += bytes(d) if isinstance(d, int) else b"".join(d[6])
    return bytes(head + info + data)


def plain_tracks(cyls, spt, n):
    return {t: [(t // 2, t % 2, r, n, 1, 0, 0) for r in range(1, spt + 1)]
            for t in range(cyls * 2)}


def selftest():
    fails = []

    def check(cond, what):
        if not cond:
            fails.append(what)
            print("SELFTEST FAIL:", what)

    def raw_ref(cyls, spt, n):
        return b"".join(_pattern(c * 2 + h, r, 128 << n) for c in range(cyls)
                        for h in range(2) for r in range(1, spt + 1))

    ref = raw_ref(77, 8, 3)
    images = {
        "FDI": make_fdi(77, 8, 3, 0x90),
        "Virtual98": make_vfdd(77, 8, 3),
        "NFD r0": make_nfd0(plain_tracks(77, 8, 3)),
        "NFD r1": make_nfd1(plain_tracks(77, 8, 3)),
    }
    for label, img in images.items():
        try:
            out, disk, kind = convert_bytes(img, None)
            check(kind == "hdm" and out == ref, label + ": auto picks a raw .hdm, equal to the data")
            check(disk.media == "2HD" and disk.rpm == 0, label + ": 2HD medium")
            d88, _, _ = convert_bytes(img, "d88")
            check(d88[0x1B] == 0x20 and struct.unpack_from("<I", d88, 0x1C)[0] == len(d88),
                  label + ": D88 type 0x20 and size")
            check(write_raw(read_d88(d88)) == ref, label + ": the D88 holds the same sectors")
            check(convert_bytes(d88, "hdm")[0] == ref, label + ": D88 -> raw round trip")
        except FormatError as e:
            check(False, "%s: %s" % (label, e))
    out, disk, _ = convert_bytes(make_fdi(80, 18, 2, 0x30, hsize=32), None)
    check(out == raw_ref(80, 18, 2) and disk.rpm == 1, "FDI 1.44 MB with a 32-byte header")
    d88 = convert_bytes(make_fdi(80, 18, 2, 0x30), "d88")[0]
    check(d88[0x1B] == 0x21 and d88[D88_HEADER + 13] == 1,
          "1.44 MB D88: fd_type minor 1, rpm_flg 1 (NP2kai rpmcheck)")
    d, disk, _ = convert_bytes(make_fdi(40, 9, 2, 0x50), "d88")
    check(d[0x1B] == 0x00 and any("cylinder 0 only" in x for x in disk.notes),
          "a 2D FDI converts with a note that the core reads cylinder 0 only")
    d, disk, _ = convert_bytes(make_fdi(2, 41, 0, 0x10), "d88")
    check(any("scans only the first 40" in x for x in disk.notes),
          "a 41-sector track is written with a note on NP2kai's 40-sector scan")
    check(not any("scans only" in x for x in convert_bytes(make_fdi(2, 40, 0, 0x10), "d88")[1].notes),
          "a 40-sector track needs no such note")
    mixed = make_nfd0(plain_tracks(77, 8, 3), pdas={(5, 3): 0x30})
    d, disk, _ = convert_bytes(mixed, "d88")
    back = read_d88(d)
    check(d[0x1B] == 0x21 and not disk.losses and not back.losses and
          [s.rpm for s in back.tracks[5] if s.r == 3] == [1] and
          sum(s.rpm for v in back.tracks.values() for s in v) == 1 and same_sectors(disk, back),
          "mixed 1.2/1.44 MB NFD sectors are held in a type 0x21 D88 with per-sector rpm_flg")
    try:
        convert_bytes(mixed, "hdm")
        check(False, "mixed rpm sectors must not become a raw image")
    except FormatError:
        pass
    out, disk, _ = convert_bytes(make_nfd0(plain_tracks(77, 8, 3), protect=1), "hdm")
    check(out == ref and any("write-protect flag is dropped" in x for x in disk.notes),
          "write-protect on raw output is reported")
    d, disk, _ = convert_bytes(make_nfd0(plain_tracks(77, 8, 3), protect=1), "d88")
    check(d[0x1A] == 0x10 and not any("write-protect" in x for x in disk.notes),
          "write-protect kept in a D88 needs no message")
    out, disk, _ = convert_bytes(make_fdi(80, 8, 2, 0x10), None)
    check(out == raw_ref(80, 8, 2) and disk.media == "2DD", "FDI 2DD 640 KB")
    out, disk, _ = convert_bytes(make_vfdd(80, 9, 2, hd=False, filled={(3, 4)}), None)
    exp = bytearray(raw_ref(80, 9, 2))
    exp[(3 * 9 + 3) * 512:(3 * 9 + 4) * 512] = b"\xE5" * 512
    check(disk.media == "2DD" and out == bytes(exp), "Virtual98 2DD 720 KB, a D-filled sector")
    out, disk, _ = convert_bytes(make_nfd0(plain_tracks(80, 18, 2), pda=0x30), None)
    check(disk.rpm == 1 and out == raw_ref(80, 18, 2), "NFD r0 PDA 0x30 is 1.44 MB")
    disk = read_nfd0(make_nfd0(plain_tracks(80, 8, 2), pda=0))
    check(disk.media == "2DD" and disk.notes, "NFD r0 PDA 0, 8 x 512: 2DD (a guess, noted)")
    tr = plain_tracks(77, 8, 3)
    for t in tr:
        tr[t] = [tr[t][i] for i in (0, 4, 1, 5, 2, 6, 3, 7)]
    check(convert_bytes(make_nfd0(tr), None)[0] == ref, "an interleaved track is written in R order")
    v = bytearray(make_vfdd(77, 8, 3))
    v[VFDD_HEAD + 12 * (3 * VFDD_SEC + 1) + 6] = 0
    v[VFDD_HEAD + 12 * (4 * VFDD_SEC + 2) + 5] = 1
    out, disk, kind = convert_bytes(bytes(v), None)
    back = read_d88(out)
    check(kind == "d88" and not back.tracks[3][1].mfm and back.tracks[3][0].mfm
          and back.tracks[4][2].ddam and out[D88_HEADER + 6] == 0x00,
          "Virtual98 FM / DDAM flags reach the D88 (mfm_flg 0x40, del_flg 0x10)")
    tr = plain_tracks(77, 26, 1)
    tr[0] = [(0, 0, r, 0, 0, 0, 0) for r in range(1, 27)]
    tr[5] = [(2, 1, r, 1, 1, 1 if r == 3 else 0, 0xB0 if r == 4 else 0)
             for r in (1, 14, 2, 15, 3, 16, 4, 17, 5, 18, 6, 19, 7, 20, 8, 21, 9, 22, 10, 23,
                       11, 24, 12, 25, 13, 26)]
    nfd = make_nfd0(tr)
    try:
        convert_bytes(nfd, "hdm")
        check(False, "a non-uniform disk must be refused as .hdm")
    except FormatError:
        pass
    try:
        convert_bytes(nfd, None)
        check(False, "an error status with ST bytes must need --lossy")
    except FormatError as e:
        check("ST0/ST1/ST2" in str(e), "the refusal names the dropped ST bytes")
    out, disk, kind = convert_bytes(nfd, None, lossy=True)
    back = read_d88(out)
    check(kind == "d88", "auto picks D88 for a non-uniform disk")
    t0 = back.tracks[0]
    check(all(not s.mfm and s.n == 0 and len(s.data) == 128 for s in t0), "FM 128-byte track 0")
    t5 = back.tracks[5]
    check([s.r for s in t5][:4] == [1, 14, 2, 15], "the sector order is kept")
    check([s.ddam for s in t5 if s.r == 3] == [True] and [s.stat for s in t5 if s.r == 4] ==
          [0xB0], "deleted mark and status are kept")
    check(t5[0].c == 2 and t5[0].h == 1, "a sector ID that differs from its track is kept")
    check(out[0x1B] == 0x20 and out[D88_HEADER + 4] == 26, "D88 type and sector count")
    tr = plain_tracks(77, 8, 3)
    r1 = make_nfd1(tr, retries={(4, 2): 2}, diags={7: [1024]})
    try:
        convert_bytes(r1, None)
        check(False, "NFD r1 retries/special reads must be refused without --lossy")
    except FormatError as e:
        check("retry" in str(e) and "special-read" in str(e), "the refusal lists both losses")
    out, disk, kind = convert_bytes(r1, None, lossy=True)
    check(kind == "d88" and write_raw(read_d88(out)) == raw_ref(77, 8, 3),
          "--lossy keeps the first copy of each sector, the rest of the disk intact")
    bad = bytes(range(16)) + b"\x4e" * 240
    hid = {4: [(0x06, 245, 3, 0xB0, 0x20, 0x20, [bad]), (0x02, 246, 3, 0x00, 0x00, 0x00, [bad]),
               (0x06, 245, 3, 0xB0, 0x20, 0x20, [bad]), (0x06, 1, 3, 0x00, 0x00, 0x00,
                                                          [_pattern(4, 1, 1024)])]}
    out, disk, kind = convert_bytes(make_nfd1(tr, diags=hid), None)
    t4 = read_d88(out).tracks[4]
    check([(s.r, s.n, s.stat, s.data) for s in t4[8:]] == [(245, 3, 0xB0, bad), (246, 3, 0, bad)],
          "hidden special reads become sectors with their status and data, without --lossy")
    # A special read carries no flDDAM (fdd_head_nfd.h NFD_DIAG_ID1): the mark is the one its command
    # reads (fdd_nfd.c nfd_mark_match: 0x0C takes flDDAM != 0, 0x06 flDDAM == 0), unless ST2 CM says the
    # other (MAME upd765.cpp READ_DATA_BLOCK_HEADER: CM for 0xF8 under 0x06/0x02, 0xFB under 0x0C).
    for dg, want in (((0x0C, 245, 3, 0x10, 0x00, 0x40, [bad]), (False, 0x00)),
                     ((0x0C, 245, 3, 0x00, 0x00, 0x00, [bad]), (True, 0x00)),
                     ((0x06, 245, 3, 0x10, 0x00, 0x40, [bad]), (True, 0x10)),
                     ((0x02, 245, 3, 0x10, 0x00, 0x40, [bad]), (True, 0x10))):
        try:
            got = [(s.ddam or s.stat == 0x10, s.stat) for s in
                   read_d88(convert_bytes(make_nfd1(tr, diags={4: [dg]}), None)[0]).tracks[4][8:]]
        except FormatError as e:
            got = str(e)
        check(got == [want], "a hidden special read 0x%02X with ST2 %02X: deleted %s, status 0x%02X "
              "(got %s)" % (dg[0], dg[5], want[0], want[1], got))
    # An ID CRC stops READ DATA before the data mark, so no CM; READ DIAGNOSTIC reads on and sets it.
    for args, want in (((0xA0, True, 0x20, 0x00, 0x06), True), ((0xA0, True, 0x20, 0x40, 0x06), False),
                       ((0xA0, False, 0x20, 0x00, 0x0C), True), ((0xA0, True, 0x20, 0x40, 0x02), True),
                       ((0xF0, True, 0x01, 0x01, 0x06), True), ((0xB0, True, 0x20, 0x60, 0x06), True)):
        check(st_regenerated(*args) == want, "st_regenerated%s is %s" % (args, want))
    for label, dg in (("a READ DIAGNOSTIC that found no ID", (0x02, 1, 4, 0, 0x24, 0x20, [bad])),
                      ("copies that differ", (0x06, 245, 3, 0xB0, 0x20, 0x20, [bad, bad[::-1]])),
                      ("an ST pair the core does not give", (0x06, 245, 3, 0xB0, 0x20, 0x00, [bad])),
                      ("a read of a listed sector that differs", (0x06, 1, 3, 0, 0, 0, [bad]))):
        try:
            convert_bytes(make_nfd1(tr, diags={4: [dg]}), None)
            check(False, "a special read with %s must need --lossy" % label)
        except FormatError as e:
            check("special-read" in str(e), "the refusal of %s names the special read" % label)
    tr0 = plain_tracks(77, 8, 3)
    tr0[6] = [(3, 0, r, 3, 1, 1 if r == 2 else 0, 0xB0 if r in (1, 2) else 0) for r in range(1, 9)]
    out, disk, kind = convert_bytes(make_nfd0(tr0, sts={(6, 1): (0x40, 0x20, 0x20),
                                                        (6, 2): (0x40, 0x20, 0x60)}), None)
    check([(s.stat, s.ddam) for s in read_d88(out).tracks[6][:2]] == [(0xB0, False), (0xB0, True)],
          "an error sector whose ST bytes the core gives converts without --lossy")
    plain = make_nfd1(tr)
    hdr = bytearray(plain)
    check(convert_bytes(bytes(hdr), None)[0] == raw_ref(77, 8, 3), "NFD r1 plain")
    for label, img in (("random", bytes(5000)), ("raw size", bytes(1261568)),
                       ("short FDI", make_fdi(77, 8, 3, 0x90)[:-1])):
        try:
            read_any(img)
            check(False, label + ": must be refused")
        except FormatError:
            pass
    bad = bytearray(plain)
    struct.pack_into("<I", bad, 0x3B0, 1)
    try:
        read_any(bytes(bad))
        check(False, "NFD r1 dwAddInfo != 0 must be refused")
    except FormatError:
        pass
    for layout, (cyls, spt, n, media, rpm) in NEW_LAYOUTS.items():
        raw, _ = new_bytes(layout, "hdm")
        check(raw_layout_of_size(len(raw)) == (cyls, spt, n, media, rpm)
              and raw == bytes([BLANK_FILL]) * len(raw),
              "--new %s: a raw size the core reads, every byte 0xE5" % layout)
        d88, _ = new_bytes(layout, "d88")
        back = read_d88(d88)
        table = [x for x in struct.unpack_from("<164I", d88, 0x20) if x]
        bounds = sorted(table) + [len(d88)]
        need = spt * (16 + secsize(n))
        check(len(back.tracks) == cyls * 2 and back.nsectors() == cyls * 2 * spt,
              "--new %s: every track present (%d)" % (layout, len(back.tracks)))
        check(len(set(table)) == len(table)
              and all(bounds[i + 1] - bounds[i] >= need for i in range(len(table))),
              "--new %s: each track's extent holds a format of its own layout "
              "(pc9821_fdd_media.sv ST_FCHK: next track pointer - this one >= SC * (16 + size))"
              % layout)
        check(d88[0x1B] == {"2HD": 0x20, "2DD": 0x10}[media] | rpm and d88[0x1A] == 0,
              "--new %s: fd_type and not write-protected" % layout)
        check(all(bounds[i + 1] - bounds[i] >= FORMAT_ROOM for i in range(len(table))),
              "--new %s: every track has room for a %d-byte track" % (layout, FORMAT_ROOM))
        tight, _ = new_bytes(layout, "d88", tight=True)
        ttab = sorted(x for x in struct.unpack_from("<164I", tight, 0x20) if x) + [len(tight)]
        check(all(ttab[i + 1] - ttab[i] == need for i in range(len(ttab) - 1))
              and same_sectors(read_d88(tight), back),
              "--new %s --tight: each track's extent is its own layout" % layout)
    fails += _selftest_repad()
    fails += _selftest_files(images)
    print("fdconv selftest:", "PASS" if not fails else "FAIL (%d)" % len(fails))
    return 0 if not fails else 1


def _d88_image(tracks, fd_type=0x20, protect=False, name=b"REPAD", lead=0, slack=None,
               order=None, share=None):
    """A D88 from TRACKS {t: [(c, h, r, n, nsec, mfm, del, stat, rpm, data)]}: LEAD bytes after the
    table, SLACK {t: bytes} after a track's sectors, tracks in file ORDER, SHARE {t: t2} pointers."""
    body = bytearray(bytes((i * 13 + 5) & 0xFF for i in range(lead)))
    table = [0] * D88_TRACKS
    for t in order or sorted(tracks):
        table[t] = D88_HEADER + len(body)
        for c, h, r, n, nsec, mfm, dl, st, rpm, data in tracks[t]:
            body += struct.pack("<4BH3B5BH", c, h, r, n, nsec, mfm, dl, st, 0, 0, 0, 0, rpm,
                                len(data)) + data
        body += (slack or {}).get(t, b"")
    for t, t2 in (share or {}).items():
        table[t] = table[t2]
    head = bytearray(D88_HEADER)
    head[0:17] = (name[:16] + b"\0" * 17)[:17]
    head[0x11:0x1A] = bytes(range(1, 10))
    head[0x1A] = 0x10 if protect else 0
    head[0x1B] = fd_type
    struct.pack_into("<I", head, 0x1C, D88_HEADER + len(body))
    struct.pack_into("<164I", head, 0x20, *table)
    return bytes(head + body)


def _selftest_repad():
    """--repad keeps every sector and header byte, gives each track FORMAT_ROOM, lowers the room
    to stay under D88_MAX_EXTENT, and refuses what it cannot copy."""
    fails = []

    def check(cond, what):
        if not cond:
            fails.append(what)
            print("SELFTEST FAIL (repad):", what)

    def ptrs(buf):
        return list(struct.unpack_from("<164I", buf, 0x20))

    def extents(buf):
        st = sorted(set(p for p in ptrs(buf) if p)) + [len(buf)]
        return {st[i]: st[i + 1] - st[i] for i in range(len(st) - 1)}

    check(FORMAT_ROOM == 20 * (16 + 512), "the room is 20 x 512 (%d)" % FORMAT_ROOM)
    check(all(format_track_bytes(spt, n) <= FORMAT_ROOM for v in FORMAT_LAYOUTS.values()
              for spt, n in v), "every listed layout fits the room")
    check(D88_HEADER + D88_TRACKS * FORMAT_ROOM <= D88_MAX_EXTENT,
          "164 tracks with room fit D88_MAX_EXTENT (%d)" % (D88_HEADER + D88_TRACKS * FORMAT_ROOM))
    # Every per-sector field the D88 carries, a type 0x21 disk, write-protect, a name, tracks out
    # of file order, slack, a shared pointer, an absent track and bytes before the first track.
    secs = {
        0: [(0, 0, r, 3, 8, 0, 0, 0, 0, _pattern(0, r, 1024)) for r in range(1, 9)],
        1: [(0, 1, 1, 2, 3, 0x40, 0x10, 0, 1, _pattern(1, 1, 512)),
            (7, 9, 0xF5, 2, 3, 0, 0, 0xB0, 0, _pattern(1, 2, 512)),
            (0, 1, 3, 6, 3, 0, 0, 0xE0, 1, _pattern(1, 3, 300))],
        3: [(1, 1, r, 1, 26, 0, 0, 0, 1, _pattern(3, r, 256)) for r in range(1, 27)],
        4: [(2, 0, 1, 7, 1, 0, 0, 0, 1, _pattern(4, 1, 11000))],
    }
    src = _d88_image(secs, fd_type=0x21, protect=True, lead=37, slack={3: b"\x55" * 99},
                     order=[3, 0, 4, 1], share={5: 1})
    out, room, notes = repad_bytes(src)
    a, b = read_d88(src), read_d88(out)
    check(room == FORMAT_ROOM and not notes, "repad: the full room, no note")
    check(sorted(a.tracks) == sorted(b.tracks)
          and all([s.key() for s in a.tracks[t]] == [s.key() for s in b.tracks[t]]
                  for t in a.tracks), "repad: every sector identical, in order")
    po, pn = ptrs(src), ptrs(out)
    check(all(src[p:p + _d88_walk(src, p, t)] == out[q:q + _d88_walk(src, p, t)]
              for t, (p, q) in enumerate(zip(po, pn)) if p),
          "repad: every track's records byte-identical")
    check(out[:0x1C] == src[:0x1C] and out[0x1A] == 0x10 and out[0x1B] == 0x21,
          "repad: name, reserved bytes, write-protect and type kept")
    check(struct.unpack_from("<I", out, 0x1C)[0] == len(out), "repad: fd_size is the new size")
    check([t for t in range(D88_TRACKS) if not pn[t]] == [t for t in range(D88_TRACKS) if not po[t]]
          and pn[5] == pn[1], "repad: absent tracks stay absent, the shared pointer stays shared")
    check(out[D88_HEADER:D88_HEADER + 37] == src[D88_HEADER:D88_HEADER + 37],
          "repad: bytes before the first track kept")
    ex, eo = extents(out), extents(src)
    check(all(ex[pn[t]] == max(FORMAT_ROOM, eo[po[t]]) for t in range(D88_TRACKS) if po[t]),
          "repad: each extent is the room, or the old extent when larger (track 4)")
    check(out[pn[3] + _d88_walk(src, po[3], 3):][:99] == b"\x55" * 99,
          "repad: a track's old slack is kept")
    check(repad_bytes(out)[0] == out, "repad: a repadded disk is unchanged by a second run")
    w = repad_bytes(src, writable=True)[0]
    check(w[0x1A] == 0x00 and w[:0x1A] + w[0x1B:] == out[:0x1A] + out[0x1B:],
          "repad --writable: only the write-protect flag differs")
    # Lowered room: large tracks leave less than FORMAT_ROOM for the rest.
    big = {t: [(t // 2, t % 2, 1, 6, 2, 0, 0, 0, 0, _pattern(t, 1, 8192)),
               (t // 2, t % 2, 2, 4, 2, 0, 0, 0, 0, _pattern(t, 2, 4176))] for t in range(155)}
    big.update({t: [(t // 2, t % 2, 1, 1, 1, 0, 0, 0, 0, _pattern(t, 1, 256))]
                for t in range(155, 164)})
    src = _d88_image(big)
    out, room, notes = repad_bytes(src)
    want = (D88_MAX_EXTENT - D88_HEADER - 155 * (32 + 8192 + 4176)) // 9
    check(room == want and len(out) <= D88_MAX_EXTENT and len(out) + 9 > D88_MAX_EXTENT,
          "repad: the room lowered to the most that fits (%d, want %d; %d bytes)"
          % (room, want, len(out)))
    check(len(notes) == 1 and "8x1024" in notes[0], "repad: the lowered room names 8x1024: %s"
          % notes)
    check(same_sectors(read_d88(src), read_d88(out)), "repad (lowered): every sector identical")
    # Empty/unformatted D88 track declaring nsec == 0 must emit no phantom sector.
    zero_track = _d88_image({0: [(0, 0, 1, 2, 0, 0, 0, 0, 0, b"")],
                             1: [(0, 1, 1, 2, 1, 0, 0, 0, 0, _pattern(1, 1, 512))]})
    zdisk = read_d88(zero_track)
    check(len(zdisk.tracks.get(0, [])) == 0 and len(zdisk.tracks.get(1, [])) == 1,
          "D88 track with nsec == 0 emits 0 sectors (got %d on t0, %d on t1)"
          % (len(zdisk.tracks.get(0, [])), len(zdisk.tracks.get(1, []))))
    check(_d88_walk(zero_track, ptrs(zero_track)[0], 0) == 0,
          "_d88_walk on nsec == 0 track returns 0")
    zrepad = repad_bytes(zero_track)[0]
    check(len(read_d88(zrepad).tracks.get(0, [])) == 0,
          "repad preserves empty nsec == 0 track")
    # Refusals.
    for what, buf in (
            ("not a D88", b"\0" * 4000),
            ("over D88_MAX_EXTENT", _d88_image({t: [(0, 0, 1, 6, 1, 0, 0, 0, 0, bytes(12300))]
                                                for t in range(164)})),
            ("sectors past the next track",
             _d88_image({0: [(0, 0, 1, 1, 2, 0, 0, 0, 0, bytes(256))],
                         1: [(0, 1, 1, 1, 1, 0, 0, 0, 0, bytes(256))]})),
            ("a track inside the table", bytearray(_d88_image(secs)))):
        if what == "a track inside the table":
            struct.pack_into("<I", buf, 0x20 + 4 * 9, 0x100)
            buf = bytes(buf)
        try:
            repad_bytes(buf)
            check(False, "repad must refuse: " + what)
        except FormatError:
            pass
    return fails


def _selftest_files(images):
    """The CLI and --batch: output == input refused, an existing output kept, sources never
    written, an up-to-date output skipped, a foreign file of the output's name kept."""
    import contextlib
    import hashlib
    import io
    fails = []

    def check(cond, what):
        if not cond:
            fails.append(what)
            print("SELFTEST FAIL (files):", what)
    quiet = lambda *a: None   # noqa: E731
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "a.nfd")
        with open(src, "wb") as f:
            f.write(images["NFD r0"])
        before = hashlib.sha256(images["NFD r0"]).hexdigest()
        try:
            convert_file(src, src, force=True, log=quiet)
            check(False, "output == input must be refused")
        except FormatError:
            pass
        os.symlink("a.nfd", os.path.join(d, "link.d88"))
        try:
            convert_file(src, os.path.join(d, "link.d88"), force=True, log=quiet)
            check(False, "an output that links to the input must be refused")
        except FormatError:
            pass
        check(convert_file(src, log=quiet) == os.path.join(d, "a.hdm"), "default name .hdm")
        try:
            convert_file(src, log=quiet)
            check(False, "an existing output must be kept without --force")
        except FormatError:
            pass
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            check(main([src, os.path.join(d, "b.d88")]) == 0, "CLI .d88")
            check(main([src, os.path.join(d, "b.img")]) == 1, "CLI refuses another extension")
        check(read_d88(open(os.path.join(d, "b.d88"), "rb").read()).nsectors() == 154 * 8,
              "the CLI's D88")
        blank = os.path.join(d, "user.d88")
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            check(main(["--new", "2hd", blank]) == 0, "CLI --new 2hd")
            check(main(["--new", "2hd", blank]) == 1, "CLI --new keeps an existing output")
            check(main(["--new", "2hd", blank, "--force"]) == 0, "CLI --new --force")
            check(main(["--new", "2dd", os.path.join(d, "user.img")]) == 1,
                  "CLI --new refuses another extension")
            check(main(["--new", "1.44", os.path.join(d, "u144.hdm")]) == 0, "CLI --new 1.44 .hdm")
        check(open(blank, "rb").read() == new_bytes("2hd", "d88")[0], "the CLI's blank D88")
        tight = os.path.join(d, "tight.d88")
        padded = os.path.join(d, "padded.d88")
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            check(main(["--new", "2hd", tight, "--tight"]) == 0, "CLI --new --tight")
            check(main(["--repad", tight, padded]) == 0, "CLI --repad")
            check(main(["--repad", tight, padded]) == 1, "CLI --repad keeps an existing output")
            check(main(["--repad", tight, tight, "--force"]) == 1, "CLI --repad refuses OUT == IN")
            check(main(["--repad", tight, os.path.join(d, "p.hdm")]) == 1,
                  "CLI --repad refuses a .hdm output")
        check(open(padded, "rb").read() == open(blank, "rb").read(),
              "--repad of a --tight blank is the default blank")
        check(open(tight, "rb").read() == new_bytes("2hd", "d88", tight=True)[0],
              "--repad leaves its input unchanged")
        os.unlink(tight)
        os.unlink(padded)
        check(os.path.getsize(os.path.join(d, "u144.hdm")) == 1474560, "the CLI's blank 1.44 MB HDM")
        os.unlink(blank)
        os.unlink(os.path.join(d, "u144.hdm"))
        root = os.path.join(d, "games")
        os.makedirs(os.path.join(root, "x"))
        os.makedirs(os.path.join(root, ".hidden"))
        for name, img in (("x/one.fdi", images["FDI"]), ("x/two.FDD", images["Virtual98"]),
                          ("x/raw.fdd", bytes(1261568)), ("x/junk.nfd", b"T98FDDIMAGE.R0\0"),
                          ("x/three.nfd", images["NFD r1"]), (".hidden/h.nfd", images["NFD r0"])):
            with open(os.path.join(root, name), "wb") as f:
                f.write(img)
        with open(os.path.join(root, "x", "three.hdm"), "wb") as f:
            f.write(b"someone else's file")
        logs = []
        n = batch(root, log=logs.append)
        check(n == 2, "batch: junk and the foreign three.hdm are refused (got %d)" % n)
        x = os.path.join(root, "x")
        check(sorted(os.listdir(x)) == ["junk.nfd", "one.fdi", "one.hdm", "raw.fdd",
                                        "three.hdm", "three.nfd", "two.FDD", "two.hdm"],
              "batch outputs: %s" % sorted(os.listdir(x)))
        check(open(os.path.join(x, "three.hdm"), "rb").read() == b"someone else's file",
              "a foreign file is never replaced")
        check(open(os.path.join(x, "one.hdm"), "rb").read() == convert_bytes(images["FDI"],
                                                                             None)[0],
              "the batch output is the conversion")
        check(not os.path.exists(os.path.join(root, ".hidden", "h.hdm")), "hidden folders skipped")
        logs.clear()
        batch(root, log=logs.append)
        check(sum("\n  up to date" in x for x in logs) == 2, "second run: up to date")
        check(any("raw.fdd" in x and "not converted" in x for x in logs),
              "batch: a non-Virtual98 .fdd is reported, not skipped silently")
        check(hashlib.sha256(open(src, "rb").read()).hexdigest() == before, "source unchanged")
        check(not [f for f in os.listdir(x) if f.endswith(".part")], "no temporary left")
    return fails


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0],
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("src", nargs="?")
    ap.add_argument("dst", nargs="?", help="OUT.hdm or OUT.d88 (default: SRC's name, .hdm when "
                    "a raw image holds the disk losslessly, else .d88)")
    ap.add_argument("--info", nargs="+", metavar="IMG")
    ap.add_argument("--batch", metavar="DIR",
                    help="convert every .nfd/.fdi/.fdd under DIR that has no up-to-date output "
                         "beside it")
    ap.add_argument("--lossy", action="store_true",
                    help="drop what a D88 cannot hold (listed) instead of refusing")
    ap.add_argument("--force", action="store_true", help="overwrite an existing output")
    ap.add_argument("--new", choices=sorted(NEW_LAYOUTS), metavar="{2hd,2dd,1.44}",
                    help="write a blank disk to SRC (OUT.d88 or OUT.hdm) with every track "
                         "formatted: 2hd 77x2x8x1024, 2dd 80x2x8x512, 1.44 80x2x18x512")
    ap.add_argument("--tight", action="store_true",
                    help="with --new: no room past each D88 track's own layout")
    ap.add_argument("--repad", nargs=2, metavar=("IN.d88", "OUT.d88"),
                    help="copy a D88 with room after every track for any layout a FORMAT "
                         "writes; every sector and header field is kept")
    ap.add_argument("--writable", action="store_true",
                    help="with --repad: clear the D88's write-protect flag")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args(argv)
    if a.selftest:
        return selftest()
    if a.tight and not a.new or a.writable and not a.repad:
        ap.error("--tight goes with --new, --writable with --repad")
    if a.batch:
        return 1 if batch(a.batch, a.lossy, log=lambda m: print(m, flush=True)) else 0
    try:
        if a.info:
            for p in a.info:
                with open(p, "rb") as f:
                    print("%s:\n%s" % (p, describe(read_any(f.read()))))
            return 0
        if a.new:
            if not a.src or a.dst:
                ap.error("--new takes one output name (OUT.d88 or OUT.hdm)")
            new_file(a.new, a.src, a.force, tight=a.tight)
            return 0
        if a.repad:
            if a.src:
                ap.error("--repad takes IN.d88 OUT.d88")
            repad_file(a.repad[0], a.repad[1], a.force, writable=a.writable)
            return 0
        if not a.src:
            ap.error("SRC is required (or --info/--batch/--new/--selftest)")
        convert_file(a.src, a.dst, a.lossy, a.force)
        return 0
    except (FormatError, OSError) as e:
        print("error: %s" % e, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
