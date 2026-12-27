#!/usr/bin/env python3
"""Build an unattended game run from the user's own hard-disk image: a dosrun folder for the Xe10 and a patched copy
of the image for the core, both driven by the same KEYSCR key script.

    python3 tools/hwprobe/keyscr/mkgamekit.py --hdi IMAGE --keys KEYFILE --out DIR [--extra FILE ...]
    python3 tools/hwprobe/keyscr/mkgamekit.py --tree --hdi IMAGE [--keys KEYFILE] [--config FILE] [--auto FILE]
        [--cmd LINE ...] --out DIR
    python3 tools/hwprobe/keyscr/mkgamekit.py --selftest

IMAGE is read only. The game folder is the one holding the image's AUTOEXEC.BAT `CD` target; its files (not its
subfolders) go to DIR/xe10/, with every name that is not 7-bit ASCII stored under an ASCII alias and renamed back
by RUNTEST.BAT on the machine (dosrun copies through Linux, which need not keep Shift-JIS names). RUNTEST.BAT logs
MEM, loads KEYSCR with the script, runs the command after the `CD` in AUTOEXEC.BAT (the game's batch), then
`KEYSCR /D`; all output goes to A:\\DOSRUN\\OUT. DIR/core.hdi is a copy of IMAGE with KEYSCR.COM and KEYS.BIN in
its root and `KEYSCR A:\\KEYS.BIN` inserted before that `CD` in AUTOEXEC.BAT, the next line run with CALL, and
`KEYSCR /D > A:\\KEYSCR.TXT` after it. The core's IDE BIOS boots only 512-byte sectors at 8 heads x 17 sectors, so a
copy in another form (a SASI image's 256-byte sectors) is converted by tools/images/pc98_hdd_convert.py. Nothing it writes may be committed:
it holds the user's game.

Key file: one press per line, `SECONDS KEY [HOLD_MS]` (hold 120 ms by default), '#' starts a comment. KEY is UP,
DOWN, LEFT, RIGHT, Z, X, RET, SPC, ESC, or G:B (key group G, bit B: the scan code is 8G + B). Times are from the
moment KEYSCR goes resident. KEYS.BIN is the KS01 table keyscr.asm reads (times in 307.2 kHz ARTIC ticks).

**--tree** runs the game where the image keeps it, under the image's own CONFIG.SYS (or --config) and AUTOEXEC.BAT
lines (or --auto's), for a game that needs its drivers, its subfolders or its own path. DIR/root/ holds every file of the image
but the DOS system files, CONFIG.SYS and AUTOEXEC.BAT, at its own path (names that are not 7-bit ASCII under
aliases); DIR/CONFIG.SYS is the CONFIG.SYS to boot with; DIR/kit.sh runs on the Xe10 (`sh kit.sh install`, then
dosrun DIR/xe10, then `sh kit.sh remove`). install keeps A:\\CONFIG.SYS as A:\\CONFIG.TRI, adds the files of root/
that A: does not have (a file A: has is kept, and listed), writes the CONFIG.SYS and checks the free space first
(clusters of --cluster bytes, 16 KiB on the kit's partition); remove deletes what install added and puts
CONFIG.SYS back. RUNTEST.BAT renames the aliases back, logs MEM, runs AUTOEXEC.BAT's lines (a program with CALL)
with KEYSCR loaded before the last `CD` (or before the --cmd lines, which follow AUTOEXEC.BAT's when given), then
`KEYSCR /D`. DIR/core.hdi gets the same lines, the same CONFIG.SYS and KEYSCR in its root. Without --keys KEYSCR
loads an empty script, so its counters still show how the game reads keys. A game that never returns to DOS ends
the run at dosrun's watchdog, if it chains INT 08h, or at a reset; remove then runs on the next Linux boot.

Needs mtools (mdir, mcopy, mtype) and KEYSCR.COM built from tools/hwprobe/keyscr/keyscr.asm (make -C tools/hwprobe keyscr/keyscr.com).
"""
import argparse
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ARTIC_HZ = 307200
# Scan codes: undoc98 `keyboard.txt` (ESC 00, RETURN 1C, Z 29, X 2A, SPACE 34, UP 3A, LEFT 3B, RIGHT 3C, DOWN 3D);
# INT 18h AH=04h returns group code >> 3, bit code & 7.
KEYS = {"ESC": 0x00, "RET": 0x1C, "Z": 0x29, "X": 0x2A, "SPC": 0x34, "UP": 0x3A, "LEFT": 0x3B, "RIGHT": 0x3C,
        "DOWN": 0x3D}
MAXENT = 128
CP = "cp850"


CLUSTER = 16384
# COMMAND.COM's own commands, and the words a batch line can start with that are not a program: run as they are
INTERNAL = {b"CD", b"CHDIR", b"SET", b"PATH", b"ECHO", b"CLS", b"LH", b"LOADHIGH", b"CALL", b"IF", b"PAUSE", b"FOR",
            b"GOTO", b"PROMPT", b"VER", b"VOL", b"MD", b"MKDIR", b"DEL", b"ERASE", b"COPY", b"REN", b"TYPE", b"DIR"}
# what the kit's DOS partition holds before any kit, so a CONFIG.SYS line naming one is satisfied
XE10_BASE = {"COMMAND.COM", "DOS/HIMEM.SYS", "DOS/MEM.EXE", "DOS/FIND.EXE", "DOS/MORE.COM", "DOS/FORMAT.EXE"}


def parse_keys(text):
    out = []
    for n, line in enumerate(text.splitlines(), 1):
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        p = line.split()
        if len(p) not in (2, 3):
            raise SystemExit(f"keys line {n}: SECONDS KEY [HOLD_MS]")
        t = float(p[0])
        k = p[1].upper()
        if k in KEYS:
            code = KEYS[k]
        elif re.fullmatch(r"\d+:[0-7]", k):
            g, b = k.split(":")
            code = 8 * int(g) + int(b)
        else:
            raise SystemExit(f"keys line {n}: unknown key {p[1]}")
        hold = int(p[2]) if len(p) == 3 else 120
        out.append((t, code, hold))
    if len(out) > MAXENT:
        raise SystemExit(f"more than {MAXENT} presses")
    return out


def compile_keys(presses):
    b = b"KS01" + struct.pack("<H", len(presses))
    for t, code, hold in presses:
        t0 = int(round(t * ARTIC_HZ))
        t1 = t0 + int(round(hold / 1000 * ARTIC_HZ))
        b += struct.pack("<IIBBH", t0, t1, code >> 3, 1 << (code & 7), 0)
    return b


def fat_offset(path):
    """the byte offset of the first FAT boot sector after the HDI header (a jump, a 512-byte sector, 'FAT1')"""
    with open(path, "rb") as f:
        d = f.read(4 * 1024 * 1024)
    for off in range(0, len(d) - 512, 256):
        b = d[off:off + 64]
        if b[0] in (0xEB, 0xE9) and b[11:13] in (b"\x00\x02", b"\x00\x04") and b[54:58] in (b"FAT1", b"FAT3"):
            return off
    raise SystemExit(f"{path}: no FAT boot sector in its first 4 MiB")


def mt(cmd, img, off, *args, data=False):
    env = dict(os.environ, MTOOLS_SKIP_CHECK="1", MTOOLS_NO_VFAT="1")
    r = subprocess.run([cmd, "-i", f"{img}@@{off}", *args], capture_output=True, env=env)
    if r.returncode:
        raise SystemExit(f"{cmd} {' '.join(args)}: {r.stderr.decode(errors='replace').strip()}")
    return r.stdout if data else r.stdout.decode("utf-8")


def game_dir(autoexec):
    """(the folder name bytes, the index of the CD line, the command after it) from AUTOEXEC.BAT's last `CD x`"""
    lines = autoexec.split(b"\r\n")
    idx = [i for i, l in enumerate(lines) if re.match(rb"(?i)\s*cd\s+\S", l)]
    if not idx:
        raise SystemExit("AUTOEXEC.BAT has no CD line")
    i = idx[-1]
    folder = re.match(rb"(?i)\s*cd\s+(\S+)", lines[i]).group(1).lstrip(b"\\")
    nxt = next((l.strip() for l in lines[i + 1:] if l.strip()), b"")
    return folder, i, nxt, lines


def alias(name, n):
    stem, _, ext = name.partition(b".")
    return f"_N{n}" + ("." + ext.decode("ascii") if ext.isascii() and ext else "")


def build(hdi, keyfile, out, extra=()):
    keyscr = os.path.join(HERE, "keyscr.com")
    if not os.path.exists(keyscr):
        raise SystemExit("build keyscr.com first: make -C tools/hwprobe keyscr/keyscr.com")
    presses = parse_keys(open(keyfile).read())
    kb = compile_keys(presses)
    off = fat_offset(hdi)
    auto = mt("mtype", hdi, off, "::AUTOEXEC.BAT", data=True)
    folder, cd_i, cmdline, lines = game_dir(auto)
    os.makedirs(out, exist_ok=True)
    x = os.path.join(out, "xe10")
    if os.path.exists(x):
        shutil.rmtree(x)
    os.makedirs(x)
    # the folder's files: mtools shows a name's bytes in code page 850 (its default), so CP is the round trip
    listing = mt("mdir", hdi, off, "-b", "::" + folder.decode(CP))
    renames = []
    n = 0
    with tempfile.TemporaryDirectory() as tmp:
        for entry in listing.splitlines():
            name = entry.encode(CP).rstrip(b"/").split(b"/")[-1]
            if entry.endswith("/") or not name or name in (b".", b".."):
                continue
            src = "::" + folder.decode(CP) + "/" + name.decode(CP)
            raw = mt("mtype", hdi, off, src, data=True)
            if name.isascii():
                dst = name.decode("ascii")
            else:
                n += 1
                dst = alias(name, n)
                renames.append((dst, name))
            with open(os.path.join(x, dst), "wb") as f:
                f.write(raw)
    for e in extra:
        shutil.copy(e, os.path.join(x, os.path.basename(e).upper()))
    shutil.copy(keyscr, os.path.join(x, "KEYSCR.COM"))
    with open(os.path.join(x, "KEYS.BIN"), "wb") as f:
        f.write(kb)
    bat = [b"@ECHO OFF"]
    bat += [b"REN " + a.encode() + b" " + r for a, r in renames]
    bat += [b"MEM > A:\\DOSRUN\\OUT\\MEM.TXT", b"DIR > A:\\DOSRUN\\OUT\\DIR.TXT",
            b"KEYSCR KEYS.BIN > A:\\DOSRUN\\OUT\\KEYSCR.TXT", b"CALL " + cmdline,
            b"KEYSCR /D >> A:\\DOSRUN\\OUT\\KEYSCR.TXT"]
    with open(os.path.join(x, "RUNTEST.BAT"), "wb") as f:
        f.write(b"\r\n".join(bat) + b"\r\n")
    # the core's copy
    core = os.path.join(out, "core.hdi")
    shutil.copy(hdi, core)
    os.chmod(core, 0o644)
    new = lines[:cd_i] + [b"KEYSCR A:\\KEYS.BIN", lines[cd_i], b"CALL " + cmdline, b"KEYSCR /D > A:\\KEYSCR.TXT"] \
        + lines[cd_i + 2:]
    with tempfile.TemporaryDirectory() as tmp:
        a = os.path.join(tmp, "AUTOEXEC.BAT")
        with open(a, "wb") as f:
            f.write(b"\r\n".join(new))
        k = os.path.join(tmp, "KEYS.BIN")
        with open(k, "wb") as f:
            f.write(kb)
        mt("mcopy", core, off, "-o", a, "::AUTOEXEC.BAT")
        mt("mcopy", core, off, "-o", keyscr, "::KEYSCR.COM")
        mt("mcopy", core, off, "-o", k, "::KEYS.BIN")
    if hdi_geometry(core) != (512, 17, 8):
        src = os.path.join(out, "core-src.hdi")
        os.replace(core, src)
        conv = os.path.join(HERE, "..", "..", "images", "pc98_hdd_convert.py")
        subprocess.run([sys.executable, conv, src, core], check=True)
        os.remove(src)
    return x, core, presses, renames


def bat_line(line):
    """an AUTOEXEC.BAT line as a batch file runs it after the game's own (a program with CALL, so control returns),
    or None for a line to drop"""
    t = line.replace(b"\x1a", b"").strip()
    if not t or t.startswith((b";", b":", b"@")) or re.match(rb"(?i)rem(\s|$)", t):
        return None
    w = re.split(rb"[\s=/]", t, maxsplit=1)[0].upper()
    if w in INTERNAL or re.fullmatch(rb"[A-Z]:", w) or w.startswith(b"CD\\"):
        return t
    return b"CALL " + t


def run_lines(auto, cmds):
    """(the lines before the run, the run's lines) from AUTOEXEC.BAT: with --cmd, all its lines then the commands;
    else split at its last CD to a folder (not to the root)"""
    lines = [x for x in (bat_line(y) for y in auto.split(b"\r\n")) if x is not None]
    if cmds:
        return lines, [bat_line(c.encode("ascii")) for c in cmds]
    idx = [i for i, x in enumerate(lines) if re.match(rb"(?i)cd(\s+|(?=\\))\S", x) and x[2:].strip(b" \\")]
    if not idx:
        raise SystemExit("AUTOEXEC.BAT has no CD line: give the run as --cmd lines")
    return lines[:idx[-1]], lines[idx[-1]:]


def tree_files(hdi, off):
    """(path bytes, is_dir) for every visible entry of the image but the root's CONFIG.SYS and AUTOEXEC.BAT"""
    out = []
    for e in mt("mdir", hdi, off, "-b", "-/", "::").splitlines():
        b = e.encode(CP)
        if not b.startswith(b"::/"):
            continue
        p = b[3:]
        d = p.endswith(b"/")
        p = p.rstrip(b"/")
        if p.upper() in (b"CONFIG.SYS", b"AUTOEXEC.BAT", b"IO.SYS", b"MSDOS.SYS"):
            continue
        out.append((p, d))
    return out


def config_check(cfg, have):
    """warnings for a CONFIG.SYS that the kit's boot cannot run as the image does"""
    w = []
    for line in cfg.split(b"\r\n"):
        t = line.strip()
        m = re.match(rb"(?i)(device|devicehigh|install|shell)\s*=\s*(?:/l:\S+\s+)?(\S+)(.*)", t)
        if not m:
            continue
        f = m.group(2).decode(CP).upper().replace("\\", "/")
        if f.startswith("A:/"):
            f = f[3:]
        if f not in have and f not in XE10_BASE:
            w.append(f"CONFIG.SYS names {f}, which neither the kit nor the Xe10's partition holds")
        if m.group(1).upper() == b"SHELL" and b"/P" not in m.group(3).upper():
            w.append("CONFIG.SYS's SHELL has no /P: AUTOEXEC.BAT (and so dosrun's RUN.BAT) would not run")
    return w


KIT_SH = r"""#!/bin/sh
# Generated by mkgamekit.py --tree. On the Xe10, from this folder: sh kit.sh install | remove | status.
# install: A:\CONFIG.SYS kept as A:\CONFIG.TRI, root/'s files that A: lacks added (listed in added.lst), the
# kit's CONFIG.SYS written. remove: what install added deleted, CONFIG.SYS put back. Needs @NEED@ KiB on A:.
set -u
. "${DOSBOOT_LIB:-/usr/share/dosboot/dosboot-lib.sh}"
K=$(cd "$(dirname "$0")" && pwd)
M=${DOSBOOT_MNT:?}
NEED=@NEED@
case ${1:-} in
install)
	dos_mount rw
	[ -e "$M/config.tri" ] && { dos_umount; die "A:\CONFIG.TRI exists: another kit is installed (its kit.sh remove)"; }
	rm -rf "${M:?}/dosrun/test"
	free=$(df -k "$M" | awk 'NR == 2 { print $4 }')
	[ "$free" -ge "$NEED" ] || { dos_umount; die "the kit needs $NEED KiB, A: has $free KiB free"; }
	(cd "$M" && find . | sort) > "$K/before.lst"
	cp "$M/config.sys" "$M/config.tri" || { dos_umount; die "cannot keep CONFIG.SYS"; }
	: > "$K/added.lst"
	cd "$K/root" || exit 1
	find . -type d | sort | while read -r d; do
		[ "$d" = . ] && continue
		[ -d "$M/$d" ] || { mkdir "$M/$d" && echo "D $d" >> "$K/added.lst"; }
	done
	find . -type f | sort | while read -r f; do
		if [ -e "$M/$f" ]; then echo "kept A:'s own $f"; else cp "$f" "$M/$f" && echo "F $f" >> "$K/added.lst"; fi
	done
	cp "$K/CONFIG.SYS" "$M/config.sys"
	echo "installed $(grep -c . "$K/added.lst") entries; $(df -k "$M" | awk 'NR == 2 { print $4 }') KiB free"
	dos_umount ;;
remove)
	dos_mount rw
	[ -e "$M/config.tri" ] || { dos_umount; die "no kit installed (no A:\CONFIG.TRI)"; }
	sed -n 's/^F \.\///p' "$K/added.lst" | while read -r f; do rm -f "${M:?}/${f:?}"; done
	sed -n 's/^D \.\///p' "$K/added.lst" | sort -r | while read -r d; do rm -rf "${M:?}/${d:?}"; done
	mv "$M/config.tri" "$M/config.sys"
	(cd "$M" && find . | sort) > "$K/after.lst"
	awk 'NR == FNR { a[$0]; next } !($0 in a) && !/^\.\/dosrun/ { print "left on A: " $0 }' "$K/before.lst" "$K/after.lst"
	dos_umount ;;
status)
	dos_mount ro
	if [ -e "$M/config.tri" ]; then echo "a kit is installed"; else echo "no kit installed"; fi
	df -k "$M" | awk 'NR == 2 { print $4 " KiB free" }'
	dos_umount ;;
*) die "usage: kit.sh install | remove | status" ;;
esac
"""


def build_tree(hdi, keyfile, out, config=None, cmds=(), cluster=CLUSTER, autofile=None):
    keyscr = os.path.join(HERE, "keyscr.com")
    if not os.path.exists(keyscr):
        raise SystemExit("build keyscr.com first: make -C tools/hwprobe keyscr/keyscr.com")
    presses = parse_keys(open(keyfile).read()) if keyfile else []
    kb = compile_keys(presses)
    off = fat_offset(hdi)
    auto = open(autofile, "rb").read().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n") if autofile else \
        mt("mtype", hdi, off, "::AUTOEXEC.BAT", data=True)
    cfg = open(config, "rb").read() if config else mt("mtype", hdi, off, "::CONFIG.SYS", data=True)
    cfg = b"\r\n".join(x.rstrip(b"\r") for x in cfg.rstrip(b"\r\n\x1a").split(b"\n")) + b"\r\n"
    pre, run = run_lines(auto, cmds)
    os.makedirs(out, exist_ok=True)
    root, x = os.path.join(out, "root"), os.path.join(out, "xe10")
    for d in (root, x):
        if os.path.exists(d):
            shutil.rmtree(d)
        os.makedirs(d)
    renames, have, need, n = [], set(), 0, 0
    for p, isdir in tree_files(hdi, off):
        parts = p.split(b"/")
        if any(not q.isascii() for q in parts[:-1]) or (isdir and not parts[-1].isascii()):
            raise SystemExit(f"a folder name that is not ASCII: {p!r} (RUNTEST.BAT renames only files)")
        if isdir:
            os.makedirs(os.path.join(root, p.decode("ascii")), exist_ok=True)
            need += cluster
            continue
        name = parts[-1]
        if name.isascii():
            dst = name.decode("ascii")
        else:
            n += 1
            dst = alias(name, n)
            renames.append((b"A:\\" + b"\\".join(parts[:-1] + [dst.encode()]), name))
        rel = "/".join([q.decode("ascii") for q in parts[:-1]] + [dst])
        raw = mt("mtype", hdi, off, "::/" + p.decode(CP), data=True)
        with open(os.path.join(root, rel), "wb") as f:
            f.write(raw)
        have.add(p.decode(CP).upper())
        need += -(-max(len(raw), 1) // cluster) * cluster
    for w in config_check(cfg, have):
        print("warning:", w)
    with open(os.path.join(out, "CONFIG.SYS"), "wb") as f:
        f.write(cfg)
    shutil.copy(keyscr, os.path.join(x, "KEYSCR.COM"))
    with open(os.path.join(x, "KEYS.BIN"), "wb") as f:
        f.write(kb)
    t, o = b"A:\\DOSRUN\\TEST\\", b"A:\\DOSRUN\\OUT\\"
    bat = [b"@ECHO OFF"] + [b"REN " + a + b" " + r for a, r in renames]
    # AUTOEXEC.BAT starts in A:\; RUN.BAT runs RUNTEST.BAT from A:\DOSRUN\TEST.
    bat += [b"MEM > " + o + b"MEM.TXT", b"DIR A:\\ > " + o + b"DIR.TXT", b"CD A:\\"] + pre
    bat += [t + b"KEYSCR " + t + b"KEYS.BIN > " + o + b"KEYSCR.TXT"] + run
    bat += [t + b"KEYSCR /D >> " + o + b"KEYSCR.TXT", b"MEM > " + o + b"MEM2.TXT"]
    with open(os.path.join(x, "RUNTEST.BAT"), "wb") as f:
        f.write(b"\r\n".join(bat) + b"\r\n")
    need += 4 * cluster
    with open(os.path.join(out, "kit.sh"), "w") as f:
        f.write(KIT_SH.replace("@NEED@", str(-(-need // 1024))))
    # the core's copy: the same CONFIG.SYS and lines, KEYSCR in its root
    core = os.path.join(out, "core.hdi")
    shutil.copy(hdi, core)
    os.chmod(core, 0o644)
    new = [b"@ECHO OFF"] + pre + [b"A:\\KEYSCR A:\\KEYS.BIN"] + run + [b"A:\\KEYSCR /D > A:\\KEYSCR.TXT"]
    with tempfile.TemporaryDirectory() as tmp:
        for name, data in (("AUTOEXEC.BAT", b"\r\n".join(new) + b"\r\n"), ("CONFIG.SYS", cfg), ("KEYS.BIN", kb)):
            with open(os.path.join(tmp, name), "wb") as f:
                f.write(data)
            mt("mcopy", core, off, "-o", os.path.join(tmp, name), "::" + name)
        mt("mcopy", core, off, "-o", keyscr, "::KEYSCR.COM")
    with open(core, "rb") as f:
        raw_ipl = f.read(8)[4:8] == b"IPL1"  # a headerless image whose sector 0 is the IPL: the core's own form
    if not raw_ipl and hdi_geometry(core) != (512, 17, 8):
        src = os.path.join(out, "core-src.hdi")
        os.replace(core, src)
        conv = os.path.join(HERE, "..", "..", "images", "pc98_hdd_convert.py")
        subprocess.run([sys.executable, conv, src, core], check=True)
        os.remove(src)
    with open(os.path.join(out, "kit.txt"), "w") as f:
        f.write(f"image {hdi}\nneed {need} bytes on A: ({cluster}-byte clusters)\nfiles {len(have)}, "
                f"renamed {len(renames)}\npresses {len(presses)}\n--- RUNTEST.BAT\n"
                + b"\n".join(bat).decode("cp932", "replace") + "\n--- CONFIG.SYS\n"
                + cfg.decode("cp932", "replace").replace("\r", ""))
    return x, core, presses, renames, need


def hdi_geometry(path):
    """sector size, sectors per track and heads from an Anex86 HDI header (little-endian words at +0x10, +0x14,
    +0x18)"""
    with open(path, "rb") as f:
        h = f.read(32)
    return struct.unpack_from("<III", h, 0x10)


def selftest():
    p = parse_keys("1.5 RET\n2 DOWN 200 # c\n3 7:5\n")
    assert p == [(1.5, 0x1C, 120), (2.0, 0x3D, 200), (3.0, 0x3D, 120)], p
    b = compile_keys(p)
    assert b[:6] == b"KS01\x03\x00" and len(b) == 6 + 36
    t0, t1, g, m, _ = struct.unpack("<IIBBH", b[6:18])
    assert (t0, t1, g, m) == (460800, 460800 + 36864, 3, 0x10), (t0, t1, g, m)
    f, i, c, _ = game_dir(b"@ECHO OFF\r\nPATH=A:\\\r\nCD GAMES\r\nGAME\r\n")
    assert (f, i, c) == (b"GAMES", 2, b"GAME")
    assert alias(b"\x89\xf6\x8b\x7a.DAT", 3) == "_N3.DAT"
    assert compile_keys([]) == b"KS01\x00\x00"
    pre, run = run_lines(b"@ECHO OFF\r\nPATH=A:\\\r\nLH /L:2 QMOUSE -z\r\nREM x\r\ncd \\mlm\r\nop\r\ncd \\\r\n", ())
    assert pre == [b"PATH=A:\\", b"LH /L:2 QMOUSE -z"] and run == [b"cd \\mlm", b"CALL op", b"cd \\"], (pre, run)
    pre, run = run_lines(b"@ECHO OFF\r\nCD \\X\r\nGO\r\n\x1a", ["CD \\DOOM", "DOOM"])
    assert pre == [b"CD \\X", b"CALL GO"] and run == [b"CD \\DOOM", b"CALL DOOM"], (pre, run)
    w = config_check(b"SHELL=A:\\COMMAND.COM A:\\\r\nDEVICE=A:\\TOOLS\\VEM486.EXE /U\r\n", set())
    assert w == ["CONFIG.SYS's SHELL has no /P: AUTOEXEC.BAT (and so dosrun's RUN.BAT) would not run",
                 "CONFIG.SYS names TOOLS/VEM486.EXE, which neither the kit nor the Xe10's partition holds"], w
    print("mkgamekit selftest: ok")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--hdi")
    ap.add_argument("--keys")
    ap.add_argument("--out")
    ap.add_argument("--extra", action="append", default=[])
    ap.add_argument("--tree", action="store_true")
    ap.add_argument("--config")
    ap.add_argument("--auto")
    ap.add_argument("--cmd", action="append", default=[])
    ap.add_argument("--cluster", type=int, default=CLUSTER)
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        selftest()
        return
    if a.tree:
        if not (a.hdi and a.out):
            ap.error("--tree needs --hdi and --out")
        x, core, presses, renames, need = build_tree(a.hdi, a.keys, a.out, a.config, a.cmd, a.cluster, a.auto)
        print(f"xe10: {x} (dosrun) and {os.path.join(a.out, 'root')} (A: through kit.sh), {need} bytes on A:, "
              f"{len(renames)} names renamed back")
        print(f"core image: {core}; {len(presses)} presses")
        return
    if not (a.hdi and a.keys and a.out):
        ap.error("--hdi, --keys and --out are needed")
    x, core, presses, renames = build(a.hdi, a.keys, a.out, a.extra)
    print(f"xe10 dosrun folder: {x} ({len(renames)} names renamed back on the machine)")
    print(f"core image: {core}")
    print(f"{len(presses)} presses, the last at {presses[-1][0]:.1f} s")


if __name__ == "__main__":
    sys.exit(main())
