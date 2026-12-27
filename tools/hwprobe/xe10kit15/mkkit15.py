#!/usr/bin/env python3
"""mkkit15.py - build kit 15: the open Xe10 questions one unattended CF session answers, and an attended
\\ATT folder for the ones that need the owner.

    mkkit15.py --base BASE.img --out KIT.img [--only ID,ID] [--work DIR]
    mkkit15.py --folder DIR [--only ID,ID]       the KIT15 and ATT folders (beside a DOS of your own)
    mkkit15.py --dry [--hang ID]                 run the AUTOEXEC/RUN.BAT logic in a batch simulator
    mkkit15.py --report DIR                      a returned KIT15 folder: steps, identities, restores
    mkkit15.py --import DIR [--core-build TAG]   copy its captures into docs/probes as KIT15-XE10-*.TXT; a
                                                 KIT15 folder's sibling ATT gives KIT15-XE10-ATT-*.TXT
    mkkit15.py --steps                           the step table with times
    mkkit15.py --selftest

The machinery is kit 13's (tools/hwprobe/xe10kit13/mkkit13.py, imported: the raw image with the DOS
partition at byte 69632, the per-step Snn.FLG flags written before each step, STAMP Enn and RBOOT /Y after
it, DONE.FLG, RUNLOG.TXT with `HUNG?` for a step a power cycle skipped). This file holds kit 15's steps,
its binaries, the Q9A0R line AUTOEXEC.BAT writes on every boot, and the \\ATT folder. The image holds NEC's
DOS from the base image, so it is NEVER committed. The run sheet is tools/hwprobe/xe10kit15/README.md.

ORDER: the read-only step, then the steps that write and put back, then the risky ones, each in its own
boot: the ATA diagnostic after a reset on the ATAPI bank, the I/O port census, CFG1 (the kit-level restore
check), /VECTI (endless GDC draws, ended by a RESET) and /EGCH, the 0x04A2 read-hang isolate, last.
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), 'xe10kit13'))
import mkkit13 as k  # noqa: E402

k.KN, k.KD, k.KT = 15, 'KIT15', 'KIT 15'

k.COMS.clear()
k.COMS.update({
    'XE10CFG.COM': 'xe10cfg/xe10cfg.com',
    'XE15C.COM': 'xe10t/xe15c.com',
    'XE15I.COM': 'xe10t/xe15i.com',
    'XE15D.COM': 'xe10t/xe15d.com',
    'XE15O.COM': 'xe10t/xe15o.com',
    'XE15Y.COM': 'xe10t/xe15y.com',
    'XE10D.COM': 'xe10t/xe10d.com',
    'RBOOT.COM': 'rboot/rboot.com',
    'STAMP.COM': 'stamp/stamp.com',
    'Q9A0R.COM': 'q9a0r/q9a0r.com',     # AUTOEXEC.BAT only (IF EXIST: the --dry simulator holds no COM file)
})

run, redir, CFG = k.run, k.redir, k.CFG

# (id, title, body, minutes, phase, todo items, what it may leave changed)
# phase: R read-only, W writes and puts back, L risky or last
STEPS = [
    # ---- R: read-only
    ('CFG0', 'the configuration as the first boot finds it (XE10CFG)',
     redir('XE10CFG', 'CFG0.TXT', CFG), 0.5, 'R', 'the kit-level snapshot', 'nothing'),
    # ---- W: writes, each put back (RESTORE lines) or harmless (VRAM contents)
    ('VSYNC4', 'a 0x64 write on a VSYNC request latched while IR2 is masked (XE15C /VSYNC4)',
     run('XE15C /VSYNC4', 'VSYNC4.TXT'), 0.3, 'W', 'vsync-irq2', 'nothing (IMR and vector put back)'),
    ('IRACE6', 'the master mask and the 0x64 withdraw raced on VSYNC IR2 (XE15C /IRACE6)',
     run('XE15C /IRACE6', 'IRACE6.TXT'), 1.5, 'W', 'intr-fall-delay', 'nothing (IMR and vectors put back)'),
    ('LATEW', 'the late-acknowledge window after an IDE INTRQ withdraw, by nops (XE15C /LATEW)',
     run('XE15C /LATEW', 'LATEW.TXT'), 0.5, 'W', 'pic-late-ack-window', 'nothing (IMR, vectors, bank put back)'),
    ('CALC2', 'IRQ15: the k=D clear and rewrite at 16 offsets, cfg 81 and 83 (XE15C /CALC2)',
     run('XE15C /CALC2', 'CALC2.TXT'), 0.5, 'W', 'irq15-line-masked', 'nothing (0x128 and IMR put back)'),
    ('MPU4', 'MPU-PC98 0x95 start delay: long idles and a double reset (XE15C /MPU4; SKIP without the card)',
     run('XE15C /MPU4', 'MPU4.TXT'), 0.7, 'W', 'mpu-clock-to-host', 'the MPU reset (UART off)'),
    ('CALS3', 'uPD4990A: 40- and 1-bit sets, TICK x16, TP opcodes 4-7, intervals, CDAT (XE15I /CALS3)',
     run('XE15I /CALS3', 'CALS3.TXT'), 1.8, 'W', 'upd4990a-time-set, upd4990a-tp-opcodes',
     'the clock: the as-found time plus the run'),
    ('DMAMS2', 'the DMA clock port 0xF4 written, the mouse 8255 mode words (XE15I /DMAMS2)',
     run('XE15I /DMAMS2', 'DMAMS2.TXT'), 0.3, 'W', 'osd-machine-settings (steps 2 and 4 without SETUP)',
     'nothing (0xF4 from 0x861E bit 4, 0x7FDF 93, port C as found)'),
    ('PPRSF', 'the BG write after a pattern load, first in the boot (XE15D /PPRSF)',
     run('XE15D /PPRSF', 'PPRSF.TXT'), 0.3, 'W', 'xauto-split-steps (b)', 'GVRAM contents; EGC off'),
    ('PPRS3', 'BG 1111-8888, two writes, a read between, after a pattern load (XE15D /PPRS3)',
     run('XE15D /PPRS3', 'PPRS3.TXT'), 0.3, 'W', 'xauto-split-steps (b)', 'GVRAM contents; EGC off'),
    ('SHRA2', 'the EGC shifter re-arm by 4AC/4AE/4AD/4AF writes (XE15D /SHRA2)',
     run('XE15D /SHRA2', 'SHRA2.TXT'), 0.3, 'W', 'egc-shifter-np2kai', 'GVRAM contents; EGC off'),
    ('EBYTE', 'the EGC byte feed with 4AE 0F/1F/3F, ten stores (XE15D /EBYTE)',
     run('XE15D /EBYTE', 'EBYTE.TXT'), 0.4, 'W', 'egc-shifter-np2kai', 'GVRAM contents; EGC off'),
    ('BS11', 'word and byte stores under 0x4A2 selector 11 against 10 (XE15D /BS11)',
     run('XE15D /BS11', 'BS11.TXT'), 0.3, 'W', 'EGC selector 11 (pc9821-port-status, no todo item)',
     'GVRAM contents; EGC off'),
    ('PLNTOG', 'the plain W1 row with a store, read, console line or commit between rows (XE15D /PLNTOG)',
     run('XE15D /PLNTOG', 'PLNTOG.TXT'), 0.5, 'W', 'gvram-store-period', 'GVRAM contents'),
    ('GGRCG2', 'GDC lines through the EGC by prefill and length, CLEAR rows (XE15O /GGRCG2)',
     run('XE15O /GGRCG2', 'GGRCG2.TXT'), 0.3, 'W', 'gdc-draw-through-egc',
     'GVRAM put back; GRCG and EGC off, the EGC registers at their defaults'),
    ('CSRWG2', 'CSRW WG=1: one-dot and 3-dot figures by dAD, MASK 00F0 (XE15O /CSRWG2)',
     run('XE15O /CSRWG2', 'CSRWG2.TXT'), 0.3, 'W', 'gdc-csrw-wg', 'GVRAM put back; the cursor put back'),
    ('APERC', 'the PEGC 0xF00000 window: PARS beside PKRS, with /CELLS (XE15Y /CELLS)',
     run('XE15Y /CELLS', 'APERC.TXT'), 1.5, 'W', 'pegc-linear-uncached (PARS)',
     'GVRAM and PEGC scribbled; modes, A20 and E0102 put back'),
    # ---- L: risky, each in its own boot; /VECTI and /EGCH last
    ('IDEDG2', 'EXECUTE DEVICE DIAGNOSTIC on the ATAPI bank after DEVICE RESET and SRST (XE15I /IDEDG2)',
     run('XE15I /IDEDG2', 'IDEDG2.TXT'), 0.5, 'L', 'ata-execute-diagnostic',
     'nothing (bank, device and nIEN put back; the CF geometry checked)'),
    ('IOPRB2', '1024-read times at 0x5C 0x188 0x18A 0x640 0x641 with 0x188 and 0x432 (XE15I /IOPRB2)',
     run('XE15I /IOPRB2', 'IOPRB2.TXT'), 0.2, 'L', 'xe10-io-timing-egc', 'nothing'),
    ('CFG1', 'the configuration again: the kit-level restore check (XE10CFG)',
     redir('XE10CFG', 'CFG1.TXT', CFG), 0.5, 'L', 'the kit-level restore check', 'nothing'),
    ('VECTI', 'VECTE and FIGD rows that may draw without end, each ended by RESET (XE15O /VECTI)',
     run('XE15O /VECTI', 'VECTI.TXT'), 0.5, 'L', 'gdc-figd-gc-endless',
     'the graphics GDC set again by the BIOS; GVRAM put back'),
    ('EGCH', 'the 0x04A2 hang isolate: 2^20 reads per row in 64 committed chunks (XE10D /EGCH)',
     run('XE10D /EGCH', 'EGCH.TXT'), 1.0, 'L', 'egc-04a2-read-hang, xe10-io-timing-egc',
     'nothing (EGC off, INT 02 and the text cell put back); may freeze: the last step'),
]
k.STEPS[:] = STEPS
ORDER = 'RWL'

_autoexec13 = k.autoexec


def autoexec() -> str:
    """kit 13's AUTOEXEC.BAT with Q9A0R first: the 0x09A0 query before any program of the boot writes it"""
    t = _autoexec13()
    return t.replace(f'CD \\{k.KD}\n', f'CD \\{k.KD}\nIF EXIST Q9A0R.COM Q9A0R B\n', 1)


k.autoexec = autoexec

# ---------------------------------------------------------------- the attended folder \ATT
ATT_COMS = {
    'XE15O.COM': 'xe10t/xe15o.com',
    'XE10D.COM': 'xe10t/xe10d.com',
    'XE10S.COM': 'xe10t/xe10s.com',
    'DMAROUTE.COM': 'dmaroute/dmaroute.com',
}


def att_bat(name: str, title: str, lines: list[str], cmd: str, out: str, marker: str) -> str:
    t = f'@ECHO OFF\nREM {name}: {title}\nCD \\ATT\nECHO.\nECHO {title}\n'
    t += ''.join(f'ECHO {ln}\n' for ln in lines)
    t += 'PAUSE\n' + cmd + '\n'
    t += (f'FIND "{marker}" {out} > NUL\nIF ERRORLEVEL 1 ECHO {out} INCOMPLETE\n'
          f'IF NOT ERRORLEVEL 1 ECHO {out} ok\nIF ERRORLEVEL 1 ECHO {out} INCOMPLETE>> ATTLOG.TXT\n'
          f'IF NOT ERRORLEVEL 1 ECHO {out} ok>> ATTLOG.TXT\n')
    return t


ATT = {
    'RUNKAC.BAT': att_bat('RUNKAC', 'KAC: text mode flip-flops 0x68 06 and 0B, photographs',
                          ['Have the camera ready. Each state is announced at the bottom of the screen.',
                           'Photograph the screen, then answer with Y, N or another key.'],
                          'XE15O /KAC /O KAC.TXT', 'KAC.TXT', k.XK),
    'RUNGSCR.BAT': att_bat('RUNGSCR', 'GSCR: GDC SCROLL partitions S0-S4, photographs',
                           ['Five states, numbered 1/5 to 5/5. Photograph the whole screen at each,',
                            'then press any key. There are no questions.'],
                           'XE15O /GSCR /O GSCR.TXT', 'GSCR.TXT', k.XK),
    'RUNGBLK.BAT': att_bat('RUNGBLK', 'GBLANK: the graphics screen after GDC RESET 00 and 09',
                           ['Five states, numbered 1/5 to 5/5. Photograph each, then answer as the',
                            'screen says: Y or N describe what the picture shows.'],
                           'XE15O /GBLANK /O GBLANK.TXT', 'GBLANK.TXT', k.XK),
    'RUNMOUSE.BAT': att_bat('RUNMOUSE', 'MOUSEK: the bus mouse counters (a mouse plugged in)',
                            ['Without a mouse, press Ctrl+C now. Six states, about 2 minutes.',
                             'Each state: press a key, a 3 s countdown, then MOVE NOW or HANDS OFF.',
                             'Move only after MOVE NOW, until Done. No movement seen: the state runs again.'],
                            'XE15O /MOUSEK /O MOUSEK.TXT', 'MOUSEK.TXT', k.XK),
    'RUNEGCH.BAT': att_bat('RUNEGCH', 'EGCH: the 0x04A2 read-hang isolate, one more boot',
                           ['Run it as RUNEGCH 1, RUNEGCH 2 ... each straight after a power-on.',
                            'It takes about a minute. A frozen screen: note the last line, power off.'],
                           'XE10D /EGCH /O EGCH%1.TXT', 'EGCH%1.TXT', k.XK),
    'RUNP43B.BAT': att_bat('RUNP43B', 'P43B WARM: port 0x043B bit 3, the machine on for 10 minutes or more',
                           ['Run it once the machine has been on for 10 minutes. About a minute.'],
                           'XE10S /P43B /O P43BWARM.TXT', 'P43BWARM.TXT', k.XK),
    'RUNP43C.BAT': att_bat('RUNP43C', 'P43B COLD (OPTIONAL): port 0x043B bit 3 after 10 minutes off',
                           ['OPTIONAL. Only when the machine was switched off for 10 minutes or more',
                            'and this is the first thing run after the power-on. Otherwise press Ctrl+C.'],
                           'XE10S /P43B /O P43BCOLD.TXT', 'P43BCOLD.TXT', k.XK),
    'RUNP43L.BAT': att_bat('RUNP43L', 'P43B L1OFF (SKIP unless SETUP has a CPU cache item)',
                           ['The Xe10 SETUP may have no CPU cache item. If yours has none, press Ctrl+C.',
                            'If it has one: set it off, power on, run RUNP43L, then set it back on.'],
                           'XE10S /P43B /O P43BL1.TXT', 'P43BL1.TXT', k.XK),
    'RUNDMA.BAT': att_bat('RUNDMA', 'DMABK: the DMA bank store side with a floppy (DMAROUTE case B1)',
                          ['Put any formatted floppy (2HD, 1.44 MB or 2DD) in drive 1 or 2.',
                           'The probe ONLY READS the disk. About a minute.'],
                          'DMAROUTE > DMABK2.TXT', 'DMABK2.TXT', 'END:DMAROUTE'),
}


def att_readme() -> str:
    return '''KIT 15 \\ATT: the attended tests
==============================

Run these after the unattended kit is DONE, from the DOS prompt:
CD \\ATT, then the RUN file. Each writes its TXT here and a line to
ATTLOG.TXT. A camera (or phone) for the screen tests.

  RUNKAC      text mode flip-flops, 3 photographs        2 min
  RUNGSCR     GDC scroll partitions, 5 photographs       3 min
  RUNGBLK     GDC RESET blanking, 5 photographs          2 min
  RUNMOUSE    the bus mouse (skip without a mouse)       2 min
              each state counts down 3 s, then MOVE NOW
  RUNEGCH 1   the 0x04A2 isolate; power cycle, RUNEGCH 2,
              RUNEGCH 3 (each right after a power-on)    3 x 2 min
  RUNP43B     port 0x043B, machine on 10 minutes         1 min
  RUNP43C     OPTIONAL: the same after 10 minutes off    1 min
  RUNP43L     only if SETUP has a CPU cache setting      1 min
  RUNDMA      a floppy in a drive: the DMA bank store    2 min

Questions take Y yes, N no, any other key unsure; ESC stops the test.\nRUNMOUSE asks no questions: a key starts each state.
Bring back the whole A:\\ATT folder and the photographs.
'''


_folder13 = k.folder


def folder(dst: str, make: bool = True) -> None:
    if make:
        k.sh('make', '-C', k.HW, *ATT_COMS.values())
    _folder13(dst, make)
    att = os.path.join(os.path.dirname(dst), 'ATT')
    os.makedirs(att, exist_ok=True)
    for dosname, src in ATT_COMS.items():
        shutil.copyfile(os.path.join(k.HW, src), os.path.join(att, dosname))
    for name, text in {**ATT, 'README.TXT': att_readme()}.items():
        open(os.path.join(att, name), 'wb').write(k.crlf(text))


k.folder = folder

_import13 = k.import_caps


def import_caps(d: str, core_build: str | None, dest_root: str = k.ROOT) -> list:
    """kit 13's import, then the attended outputs: every TXT of the ATT folder beside a folder named KIT15
    (README.TXT excepted) as KIT15-XE10-ATT-<name>.TXT, font-ROM rows stripped as kit 13 strips them"""
    done = _import13(d, core_build, dest_root)
    q = os.path.join(d, 'Q9A0R.TXT')            # AUTOEXEC's line per boot, not a step's result
    if os.path.exists(q):
        t = os.path.join(dest_root, 'docs', 'probes', 'core' if core_build else '',
                         f'{k.KD}-CORE-{core_build}-Q9A0R.TXT' if core_build else f'{k.KD}-XE10-Q9A0R.TXT')
        open(t, 'wb').write(open(q, 'rb').read().replace(b'\r\n', b'\n'))
        done.append(t)
    att = os.path.join(os.path.dirname(os.path.abspath(d)), 'ATT')
    if core_build or os.path.basename(os.path.abspath(d)).upper() != k.KD or not os.path.isdir(att):
        return done
    dst = os.path.join(dest_root, 'docs', 'probes')
    for n in sorted(os.listdir(att)):
        if n.upper().endswith('.TXT') and n.upper() != 'README.TXT':
            t = os.path.join(dst, f'{k.KD}-XE10-ATT-{n.upper()}')
            open(t, 'wb').write(k.strip_font(open(os.path.join(att, n), 'rb').read().replace(b'\r\n', b'\n')))
            done.append(t)
    return done


k.import_caps = import_caps


def add_att(img: str) -> None:
    """after mkkit13's image build: the ATT folder beside KIT15 (mkkit13 copies only KIT15)"""
    env = dict(os.environ, MTOOLS_SKIP_CHECK='1', MTOOLS_NO_VFAT='1')
    att = os.path.join(img + '.d', 'ATT')
    subprocess.run(['mcopy', '-s', '-i', f'{img}@@{k.OFF}', att, '::/'], env=env, check=True)


def selftest() -> int:
    fails = []

    def ok(name, cond):
        print(f'  {name} {"ok" if cond else "FAIL"}')
        if not cond:
            fails.append(name)

    ids = [s[0] for s in k.STEPS]
    ok('CFG0 first, VECTI then EGCH last', ids[0] == 'CFG0' and ids[-2:] == ['VECTI', 'EGCH'])
    ok('/EGCH and /VECTI each in one step', sum('/EGCH' in s[2] for s in k.STEPS) == 1
       and sum('/VECTI' in s[2] for s in k.STEPS) == 1)
    ok('every risky step after every write-and-restore step',
       max(i for i, s in enumerate(k.STEPS) if s[4] == 'W') < min(i for i, s in enumerate(k.STEPS) if s[4] == 'L'))
    ok('PPRSF before PPRS3 (no pattern read before it in its boot: its own boot)',
       ids.index('PPRSF') < ids.index('PPRS3'))
    ok('AUTOEXEC runs Q9A0R before STAMP and RUN', k.autoexec().index('Q9A0R B') < k.autoexec().index('STAMP B'))
    missing = []
    for s in k.STEPS:                   # every /KEYWORD of an XE1x binary is one of its keyword strings
        for ln in s[2].split('\n'):
            w = ln.split()
            if not w or not w[0].startswith('XE1') or w[0] == 'XE10CFG':
                continue
            com = os.path.join(k.HW, k.COMS[w[0] + '.COM'])
            if os.path.exists(com):
                b = open(com, 'rb').read()
                missing += [f'{s[0]}: {a}' for a in w[1:] if a.startswith('/') and a != '/O'
                            and a[1:].encode() + b'\0' not in b]
    for name, text in ATT.items():
        w = [ln for ln in text.split('\n') if ln.startswith('XE1')]
        for ln in w:
            p = ln.split()
            com = os.path.join(k.HW, ATT_COMS[p[0] + '.COM'])
            if os.path.exists(com):
                b = open(com, 'rb').read()
                missing += [f'{name}: {a}' for a in p[1:] if a.startswith('/') and a != '/O'
                            and a[1:].encode() + b'\0' not in b]
    ok('every keyword a step or ATT file passes is in its binary (built ones)', not missing)
    for x in missing:
        print('    ' + x)
    ok('ATT batch lines ASCII and under 128 characters',
       all(t.isascii() and all(len(ln) < 128 for ln in t.split('\n')) for t in ATT.values()))
    progs = {ln.split()[0] for t in ATT.values() for ln in t.split('\n')
             if ln and ln.split()[0] not in ('@ECHO', 'ECHO', 'ECHO.', 'REM', 'CD', 'PAUSE', 'FIND', 'IF')}
    ok('every ATT program is in ATT_COMS', all(p + '.COM' in ATT_COMS for p in progs))
    k.selftest_common(ok, 'CALC2', 'EGCH', 'IDEDG2', 'DMAMS2.TXT',
                      'RESTORE DMAMS2 PF4_DMACLK was=04 now=05', 'RESTORE DMAMS2 P7FDF_MODE was=93 now=93', ORDER)
    print(f'selftest: {"PASS" if not fails else "FAIL " + ", ".join(fails)}')
    return 1 if fails else 0


if __name__ == '__main__':
    rc = k.main(__doc__, selftest)
    if rc == 0 and '--out' in sys.argv and '--base' in sys.argv:
        add_att(sys.argv[sys.argv.index('--out') + 1])
        out = sys.argv[sys.argv.index('--out') + 1]
        import hashlib
        print(f'with ATT: {out} sha256 {hashlib.sha256(open(out, "rb").read()).hexdigest()}')
    sys.exit(rc)
