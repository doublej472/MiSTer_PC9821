#!/usr/bin/env python3
"""mkbootprb.py - the boot-sector probe's floppy (bootprb/bootprb.s).

    mkbootprb.py BOOTPRB.FDW [--d88 BOOTPRB.D88] [--bin bootprb/bootprb.bin]
    mkbootprb.py --selftest

A 2HD layout of cylinder 0, both heads, 8 sectors of N=3 (1024 bytes) in MFM, IDs R 1..8 (the
BIOS's 2HD table for N=3, as xe10auto/mkscratch.py): C0 H0 R1 is the probe padded with zeros,
every other sector is zeros. BOOTPRB.FDW is what FDWRITE.COM writes onto a 2HD disk in drive 1
(`FDWRITE BOOTPRB.FDW 1 /Y`); --d88 writes the same layout as a D88 for a run on the core.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'fdwrite'))
import d88tofdw  # noqa: E402

SPT = 8
N = 3


def layout(code):
    assert len(code) <= 128 << N
    boot = code + bytes((128 << N) - len(code))
    tracks = [None] * 164
    for h in (0, 1):
        tracks[h] = [{'c': 0, 'h': h, 'r': r, 'n': N, 'dens': 0, 'del': 0, 'stat': 0,
                      'data': boot if (h, r) == (0, 1) else bytes(128 << N)}
                     for r in range(1, SPT + 1)]
    return tracks


def build(fdw, d88=None, binp=os.path.join(HERE, 'bootprb.bin')):
    import tempfile
    code = open(binp, 'rb').read()
    tmp = tempfile.mkdtemp()
    src = os.path.join(tmp, 'b.d88')
    d88tofdw.write_d88(src, 0x20, layout(code))
    d88tofdw.cmd_convert(src, fdw)
    os.remove(src)
    os.rmdir(tmp)
    if d88:
        d88tofdw.write_d88(d88, 0x20, layout(code))


def selftest():
    import tempfile
    d = tempfile.mkdtemp()
    b = os.path.join(d, 'x.bin')
    open(b, 'wb').write(b'\x9c\xcb')
    fdw, d88 = os.path.join(d, 'b.fdw'), os.path.join(d, 'b.d88')
    build(fdw, d88, b)
    trk = d88tofdw.read_fdw(open(fdw, 'rb').read())
    assert len(trk) == 2 and trk[0][5][:2] == b'\x9c\xcb' and trk[0][5][2:1024] == bytes(1022)
    _, back = d88tofdw.read_d88(open(d88, 'rb').read())
    assert back[0][0]['data'][:2] == b'\x9c\xcb' and back[2] is None
    for p in (b, fdw, d88):
        os.remove(p)
    os.rmdir(d)
    print('mkbootprb selftest: PASS')
    return 0


def main(a):
    if a[:1] == ['--selftest']:
        return selftest()
    if not a:
        print(__doc__)
        return 2
    d88 = binp = None
    out = a[0]
    rest = a[1:]
    while rest:
        k, v = rest[0], rest[1]
        rest = rest[2:]
        if k == '--d88':
            d88 = v
        elif k == '--bin':
            binp = v
        else:
            print(__doc__)
            return 2
    build(out, d88, binp or os.path.join(HERE, 'bootprb.bin'))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
