#!/usr/bin/env python3
"""mkscratch.py - the scratch floppy layout XE10N's /DMAK and /FDW read (tools/hwprobe/xe10t/
sec_ncom.inc nx_marker, sec_dmak.inc, sec_fdw.inc).

    mkscratch.py SCRATCH.FDW [--d88 SCRATCH.D88]
    mkscratch.py --selftest

SCRATCH.FDW is the container FDWRITE.COM formats, writes and verifies onto the scratch 2HD disk
in drive 1 (`FDWRITE SCRATCH.FDW 1 /Y`, the XAUTO step before XE10N /DMAK and /FDW). It holds
cylinders 0-9, both heads, 8 sectors of N=3 (1024 bytes) per track in MFM, IDs R 1..8 in order
(the BIOS's 2HD table for N=3: SC 8, fdwrite/d88tofdw.py BIOS_SC_2HD). Every sector starts with
its own C, H, R, N, then "XE10NSCRATCH"; C0 H0 R1 starts with CB (a far return) before them, and
its first 17 bytes are the marker the probe checks before it reads or writes the disk. The disk
stays in drive 1 across the kit's reboots and the BIOS tries a floppy IPL first: it loads C0 H0 R1
and jumps to its first byte, and takes a return as "boot the next device" (xe10kit1/mkkit1.py,
BLANK12.FDW), so the boot goes on to the CF. The rest of a sector is byte i = i ^ (i >> 8) ^
(C * 2 + H) * 7 ^ R * 29 (low 8 bits).

--d88 also writes the same layout as a D88 for the core, with cylinders 72, 74 and 76 (both heads)
added formatted (8 x N=3, 0xE5): the core formats a D88 track only within the space it already
takes, so /FDW's FORMAT and write rows need those tracks to exist there already (76: XE10FD's
FM format of C76 H0). The FDW holds only cylinders 0-9: /FDW formats 72, 74 and 76 itself on the
real disk.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'fdwrite'))
import d88tofdw  # noqa: E402

CYLS = 10
SPT = 8
N = 3
MARK = b'XE10NSCRATCH'
EXTRA_CYLS = (72, 74, 76)


def sector(c, h, r):
    head = (b'\xCB' if (c, h, r) == (0, 0, 1) else b'') + bytes((c, h, r, N)) + MARK
    k = ((c * 2 + h) * 7) ^ (r * 29)
    body = bytes(((i ^ (i >> 8) ^ k) & 0xFF) for i in range(len(head), 128 << N))
    return head + body


def track(c, h, fill=None):
    return [{'c': c, 'h': h, 'r': r, 'n': N, 'dens': 0, 'del': 0, 'stat': 0,
             'data': bytes([fill]) * (128 << N) if fill is not None else sector(c, h, r)}
            for r in range(1, SPT + 1)]


def layout(extra):
    tracks = [None] * 164
    for c in range(CYLS):
        for h in (0, 1):
            tracks[c * 2 + h] = track(c, h)
    if extra:
        for c in EXTRA_CYLS:
            for h in (0, 1):
                tracks[c * 2 + h] = track(c, h, 0xE5)
    return tracks


def build(fdw, d88=None):
    import tempfile
    tmp = tempfile.mkdtemp()
    src = os.path.join(tmp, 'scratch.d88')
    d88tofdw.write_d88(src, 0x20, layout(False))
    d88tofdw.cmd_convert(src, fdw)
    os.remove(src)
    os.rmdir(tmp)
    if d88:
        d88tofdw.write_d88(d88, 0x20, layout(True))
        print('%s: the same layout plus cylinders %s formatted' % (d88, EXTRA_CYLS))


def selftest():
    import tempfile
    d = tempfile.mkdtemp()
    fdw = os.path.join(d, 's.fdw')
    d88 = os.path.join(d, 's.d88')
    build(fdw, d88)
    trk = d88tofdw.read_fdw(open(fdw, 'rb').read())
    assert len(trk) == CYLS * 2
    c, h, mf, fill, ids, data = trk[0]
    assert (c, h, mf) == (0, 0, 0x40) and [i[2] for i in ids] == list(range(1, 9))
    assert data[:17] == b"\xCB" + bytes((0, 0, 1, 3)) + MARK
    assert trk[7][5][1024 * 4:1024 * 4 + 4] == bytes((3, 1, 5, 3))
    _, back = d88tofdw.read_d88(open(d88, 'rb').read())
    assert back[74 * 2 + 1][0]['data'] == b'\xE5' * 1024 and back[20] is None
    assert all(not d88tofdw.track_problems(t, back[t]) for t in range(CYLS * 2))
    for p in (fdw, d88):
        os.remove(p)
    os.rmdir(d)
    print('mkscratch selftest: PASS')
    return 0


def main(a):
    if a[:1] == ['--selftest']:
        return selftest()
    if len(a) == 1:
        build(a[0])
        return 0
    if len(a) == 3 and a[1] == '--d88':
        build(a[0], a[2])
        return 0
    print(__doc__)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
