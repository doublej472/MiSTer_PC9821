#!/usr/bin/env python3
"""mkauto.py - build the unattended Xe10 kit: every safe probe step in one CF image that runs by itself.

    mkauto.py --base BASE.img --out KIT.img
    mkauto.py --folder DIR

BASE.img is an earlier kit's raw CF image (the Xe10 IDE BIOS layout, the DOS partition at byte
69632, the user's own NEC MS-DOS 6.20); it is read, never written. The copy keeps only DOS and the
system files; CONFIG.SYS and AUTOEXEC.BAT are replaced (plain DOS, no drivers). The image holds
NEC's DOS, so it is NEVER committed. --folder writes only the XAUTO folder (what a run on the core
needs beside a DOS).

THE KIT RUNS ITSELF (kit 1's state machine, tools/hwprobe/xe10kit1/mkkit1.py): AUTOEXEC.BAT calls
XAUTO\\RUN.BAT, which runs the first step whose flag Snn.FLG does not exist. The flag is written
BEFORE the step runs, so a step that hangs the machine is skipped after the owner power-cycles it,
and RUNLOG.TXT records `HUNG?` for a step that has no end stamp in BOOTLOG.TXT. Each step ends
with STAMP Enn and RBOOT /Y (a software reboot), so every step starts from a fresh boot. When every
step has run, DONE.FLG is written and the screen says so.

Only steps that are SAFE unattended belong in STEPS: no row known to hang or to need a person, no
CD (the machine's drive is faulty). A step that needs the scratch floppy in drive 1 or the line-out
recorder says so in its `needs` field; the README lists what to set up before the run.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mkscratch  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
HW = os.path.dirname(HERE)
OFF = 69632
KD = 'XAUTO'

COMS = {
    'XE10K.COM': 'xe10t/xe10k.com',
    'XE10L.COM': 'xe10t/xe10l.com',
    'XE10A.COM': 'xe10t/xe10a.com',
    'XE10N.COM': 'xe10t/xe10n.com',
    'XE10M.COM': 'xe10t/xe10m.com',
    'XE10Q.COM': 'xe10t/xe10q.com',
    'FDWRITE.COM': 'fdwrite/fdwrite.com',
    'XE10T.COM': 'xe10t/xe10t.com',
    'XE10U.COM': 'xe10t/xe10u.com',
    'XE10Y.COM': 'xe10t/xe10y.com',
    'XE10CFG.COM': 'xe10cfg/xe10cfg.com',
    'XE10CG3.COM': 'xe10cfg/xe10cg3.com',
    'CRT24K.COM': 'crt24k/crt24k.com',
    'PICROT.COM': 'picrot/picrot.com',
    'IDE640.COM': 'ide640/ide640.com',
    'OPNAX.COM': 'opnax/opnax.com',
    'PCMOVF.COM': 'pcm86ovf/pcmovf.com',
    'RBOOT.COM': 'rboot/rboot.com',
    'STAMP.COM': 'stamp/stamp.com',
}


def check(marker: str, out: str) -> str:
    return (f'FIND "{marker}" {out} > NUL\n'
            f'IF ERRORLEVEL 1 ECHO {out} INCOMPLETE>> RUNLOG.TXT\n'
            f'IF NOT ERRORLEVEL 1 ECHO {out} ok>> RUNLOG.TXT\n')


def run(cmd: str, out: str, marker: str) -> str:
    return f'{cmd} /O {out}\n' + check(marker, out)


def redir(cmd: str, out: str, marker: str) -> str:
    return f'{cmd} > {out}\n' + check(marker, out)


XK = 'XE10T DONE'
CFG = 'XE10CFG DONE'

FDPREP = '''ECHO.
ECHO ****************************************************************
ECHO   PUT A 2HD FLOPPY YOU DO NOT NEED INTO DRIVE 1 (IT WILL BE ERASED,
ECHO   WRITE-PROTECT TAB OPEN), THEN PRESS A KEY.
ECHO   After this the kit runs by itself; leave the floppy in.
ECHO ****************************************************************
PAUSE
FDWRITE SCRATCH.FDW 1 /Y > FDWPREP.TXT
FIND "END:FDWRITE" FDWPREP.TXT > NUL
IF NOT ERRORLEVEL 1 GOTO FDOK
ECHO FDWPREP.TXT INCOMPLETE>> RUNLOG.TXT
ECHO.
ECHO ****************************************************************
ECHO   THE FLOPPY COULD NOT BE WRITTEN. TAKE IT OUT OF DRIVE 1, THEN
ECHO   PRESS A KEY. The floppy steps will be skipped.
ECHO ****************************************************************
PAUSE
GOTO FDEND
:FDOK
ECHO FDWPREP.TXT ok>> RUNLOG.TXT
:FDEND
'''

# (id, title, body, needs): needs is '' (none), 'floppy' (the scratch disk in drive 1) or 'audio'
# (the line-out recorder running). Order: silent CPU steps first, so a run that stops early still
# brings back the clock that scales every other measurement.
STEPS = [
    ('CG', 'the CG RAM and the configuration as the first boot finds them (K10.9)',
     redir('XE10CFG /CG', 'CG0.TXT', CFG) + redir('XE10CFG', 'CFG0.TXT', CFG), ''),
    # the one step that waits for the owner: the scratch disk goes in only once DOS is up (a DOS
    # disk in drive 1 at power-on stops the boot at the BIOS's floppy IPL), then FDWRITE formats
    # and writes it; its C0 H0 R1 returns to the BIOS, so it stays in for every later boot
    ('FDWPREP', 'the scratch floppy: insert it, then it is formatted and written (FDWRITE)', FDPREP, 'floppy'),
    # the OPNA and 86-PCM before any other step touches them (their COLD rows are the first touch)
    ('OPNK', 'OPNA silent rows: status stream, 0x18E, ADPCM-B read-back and BRDY, timer periods, write timing',
     run('XE10M /OPNK', 'OPNK.TXT', XK), ''),
    ('PCMK', 'the 86-PCM rate table and FIFO interrupt, silent', run('XE10M /PCMK', 'PCMK.TXT', XK), ''),
    ('OPNIRQ1', 'the -86 IRQ12 line by 0x29, 0x110, 0x27 and the extension, after OPNK and PCMK (about 3 s)',
     run('XE10Q /OPNIRQ', 'OPNIRQ1.TXT', XK), ''),
    ('K1I', 'K1 CPU: clock and instruction timing', run('XE10K /K1I', 'K1I.TXT', XK), ''),
    ('K1S', 'K1 CPU: REP string timing', run('XE10K /K1S', 'K1S.TXT', XK), ''),
    ('K1C', 'K1 CPU: cache geometry and memory latency', run('XE10K /K1C', 'K1C.TXT', XK), ''),
    ('CG3A', 'the kit-3 CG rows, first boot (K4.13)', redir('XE10CG3 /CG', 'CG3A.TXT', CFG), ''),
    ('CG3B', 'the kit-3 CG rows, a second boot (K4.13)', redir('XE10CG3 /CG', 'CG3B.TXT', CFG), ''),
    ('OPNA4', 'OPNA timer start after BUSY-polled writes, silent (XE10U /OPNA4)', run('XE10U /OPNA4', 'OPNA4.TXT', XK), ''),
    ('EGC', 'EGC access costs (XE10T /EGC)', run('XE10T /EGC', 'EGC.TXT', XK), ''),
    ('CELLS', 'the /RDLAT cells, three passes, about 12 minutes (XE10Y /CELLS /REP 3)',
     run('XE10Y /CELLS /REP 3', 'CELLS3.TXT', XK), ''),
    # first runs on the Xe10 (never captured there): after the probes with machine captures
    ('CRT24K', 'the 24 kHz frame rate against the ARTIC and PIT channel 0 (CRT24K)', redir('CRT24K', 'CRT24K.TXT', 'END:CRT24K'), ''),
    ('PICROT', 'OCW2 rotation and the master 8259 priority pointer (PICROT)', redir('PICROT', 'PICROT.TXT', 'PICROT DONE'), ''),
    ('IDE640', 'IDE ports 0x0640/0x0641 on the idle and live bank (IDE640)', redir('IDE640', 'IDE640.TXT', 'IDE640 DONE'), ''),
    ('OPNAXG', 'IRQ12 during an ADPCM-B memory write by 0x29 setting (OPNAX /G)', redir('OPNAX /G', 'OPNAXG.TXT', 'OPNAX DONE'), ''),
    ('PCMOVF', 'the 86-PCM FIFO written past full to its end, silent stage (about 100 s)', redir('PCMOVF', 'PCMOVF.TXT', 'PCMOVF DONE'), ''),
    # XE10L, the video group (K2, K3, K4)
    ('GDCM', 'GDC LPEN, GRCG TCR plane subsets, 0xA8 read-back, master GDC command timing',
     run('XE10L /GDCM', 'GDCM.TXT', XK), ''),
    ('PEGCR', 'the PEGC register block E0100-E019F and the F00000 aperture gate', run('XE10L /PEGCR', 'PEGCR.TXT', XK), ''),
    ('RAST2', 'frame rates at 24 kHz and 640x480, GDC status bit-0 run lengths, master CSRR',
     run('XE10L /RAST2', 'RAST2.TXT', XK), ''),
    # /PSEED leaves a known EGC pattern; GVSTS2 shows whether the probe's own exit kept it, GVST's
    # first rows after the reboot whether a reboot does
    ('GVSTS', 'the EGC pattern register seeded, then read back with and without a reboot (about 40 s)',
     run('XE10L /GVST /PSEED', 'GVSTS.TXT', XK) + run('XE10L /GVST', 'GVSTS2.TXT', XK), ''),
    ('GVST', 'GVRAM and EGC store variants at 24/31 kHz, EGC write-side rows', run('XE10L /GVST', 'GVST.TXT', XK), ''),
    ('GDCRUN', 'graphics GDC arcs, partial MASK, EAD carry, GCHRD with the GRCG turned off',
     run('XE10L /GDCRUN', 'GDCRUN.TXT', XK), ''),
    # XE10M, system
    ('IRQS', 'PIT reload, interrupt entry by source, the calendar tick phase', run('XE10M /IRQS', 'IRQS.TXT', XK), ''),
    # OPNAXG's ending again, then the line probe: the state of the IRQS LAT_IRQ12 timeout (OPNIRQ1 ran
    # before OPNAXG, so IRQS above still meets OPNAXG's ending)
    ('OPNIRQ2', 'OPNAX /G again, then the -86 IRQ12 line from its ending (about 5 s)',
     redir('OPNAX /G', 'OPNAXG2.TXT', 'OPNAX DONE') + run('XE10Q /OPNIRQ', 'OPNIRQ2.TXT', XK), ''),
    ('IOK', 'I/O port and memory-window access cost (safe subset)', run('XE10M /IOK', 'IOK.TXT', XK), ''),
    ('KBDK', 'keyboard command answers, serial reads, the printer port', run('XE10M /KBDK', 'KBDK.TXT', XK), ''),
    ('MPU2', 'MPU-PC98 tempo law, busy per byte, clock-to-host dither (SKIP without the card)',
     run('XE10M /MPU2', 'MPU2.TXT', XK), ''),
    # XE10N, storage: the boot CF, then the scratch 2HD disk in drive 1 (FDWRITE lays out the
    # marker sector XE10N checks before any floppy read or write)
    # XE10N /IDEK is not here: on the Xe10 the BIOS writes after its SHAPE rows landed on the wrong
    # sectors of the boot CF (todo item 300); it runs only attended until that is understood.
    # /IDEKI is its read-only interrupt rows (no write command, no device setting changed)
    ('IDEKI', 'ATA INTRQ at 0x0433, the slave IRR and INT 11h by command, nIEN and polling; read-only',
     run('XE10N /IDEKI', 'IDEKI.TXT', XK), ''),
    ('FDPORT', 'floppy port decode and the motor-bit ready interrupt', run('XE10N /FDPORT', 'FDPORT.TXT', XK), 'floppy'),
    ('DMAK', 'DMA address wrap, the 0x29 mode, E0004 and the CPU stall with the FDC', run('XE10N /DMAK', 'DMAK.TXT', XK), 'floppy'),
    ('FDW', 'FDC write, format and seek timing and protection layouts on the scratch disk',
     run('XE10N /FDW', 'FDW.TXT', XK), 'floppy'),
    # CPU-only resets (RSTDTR's method, which ran clean on the Xe10): after every other silent step
    ('RSTV', 'CPU-only reset to the first VSYNC, 20 trials', run('XE10L /RSTV', 'RSTV.TXT', XK), ''),
    # recorded audio (XE10A): each step between a begin and an end marker that codes its id
    ('AUDFMT', '-86 PCM formats and routing: every 0xA46A 00-7F, 8-bit sign (about 85 s of sound)',
     run('XE10A /PCMFMT /MARK=20', 'AUDFMT.TXT', XK), 'audio'),
    ('AUDADB', 'CPU-fed ADPCM-B starved with START set, 4 cases (about 10 s)',
     run('XE10A /ADPB /MARK=21', 'AUDADB.TXT', XK), 'audio'),
    ('AUDENV', 'FM envelopes, key scaling, LFO; SSG envelopes, noise, each drum (about 155 s)',
     run('XE10A /ENVF /ENVS /MARK=22', 'AUDENV.TXT', XK), 'audio'),
    ('AUDBEEP', 'the beeper by 0x871E volume per bank, PIT channel 1 pitch, FM references (about 46 s)',
     run('XE10A /BEEP /MARK=23', 'AUDBEEP.TXT', XK), 'audio'),
    ('SWEEP', 'the rhythm level-write gap sweep (about 45 s)',
     run('XE10A /MARKB=10', 'M10B.TXT', XK) + run('XE10U /OPNA3 /SWEEP', 'SWEEP.TXT', XK)
     + run('XE10A /MARKE=10', 'M10E.TXT', XK), 'audio'),
    ('SWEEPN', 'the rhythm level pair without the BUSY wait, bass drum + snare per trial (about 45 s)',
     run('XE10A /MARKB=12', 'M12B.TXT', XK) + run('XE10U /OPNA3 /SWEEP /NOBUSY', 'SWEEPN.TXT', XK)
     + run('XE10A /MARKE=12', 'M12E.TXT', XK), 'audio'),
    ('PCMAUD', 'the 86-PCM FIFO overflow on the DAC (about 66 s)',
     run('XE10A /MARKB=11', 'M11B.TXT', XK) + redir('PCMOVF /A', 'PCMAUD.TXT', 'PCMOVF DONE')
     + run('XE10A /MARKE=11', 'M11E.TXT', XK), 'audio'),
    # last of all: the calendar is set (TIME SET folds, a 5-minute rate) and put back
    ('CALSET', 'uPD4990A TIME SET folds and a 5-minute rate; sets the clock and puts it back (about 7 min)',
     run('XE10M /CALSET', 'CALSET.TXT', XK), ''),
]


def step_bat(i: int, sid: str, title: str, body: str) -> str:
    n = len(STEPS)
    return (f'@ECHO OFF\nREM step {i}: {sid} {title}\nCD \\{KD}\nECHO.\n'
            f'ECHO XAUTO STEP {i} of {n}: {title}\n' + body + f'STAMP E{i:02d}\nRBOOT /Y\n')


def run_bat() -> str:
    t = ('@ECHO OFF\nREM the state machine: the first step without its flag runs; the flag is written first,\n'
         'REM so a step that hung is skipped after a power cycle\nCD \\' + KD + '\n')
    for i in range(1, len(STEPS) + 1):
        t += f'IF NOT EXIST S{i:02d}.FLG GOTO B{i:02d}\n'
    t += 'GOTO DONE\n'
    def hung(i: int) -> str:
        return (f'FIND "STAMP E{i:02d} " BOOTLOG.TXT > NUL\n'
                f'IF ERRORLEVEL 1 ECHO step {i:02d} HUNG? (no end stamp)>> RUNLOG.TXT\n')
    for i, (sid, _, _, _) in enumerate(STEPS, 1):
        t += f':B{i:02d}\n' + (hung(i - 1) if i > 1 else '')
        t += (f'ECHO started > S{i:02d}.FLG\nECHO STEP {i:02d} {sid}>> RUNLOG.TXT\n'
              f'CALL B{i:02d}.BAT\nGOTO END\n')
    t += (':DONE\nIF EXIST DONE.FLG GOTO FIN\n' + hung(len(STEPS)) + 'ECHO done > DONE.FLG\n'
          ':FIN\nECHO.\nECHO ****************************************************************\n'
          'ECHO   XAUTO FINISHED. Every result is in A:\\XAUTO. Power off.\n'
          'ECHO ****************************************************************\n:END\n')
    return t


CONFIG = 'FILES=20\nBUFFERS=8\nSHELL=A:\\COMMAND.COM A:\\ /P\n'

AUTOEXEC = f'''@ECHO OFF
PATH A:\\;A:\\DOS;A:\\{KD}
CD \\{KD}
STAMP B
CALL RUN
'''


def readme() -> str:
    rows = '\n'.join(f'  {i:2d}  {sid:<5} {title}' + (f'  [needs {needs}]' if needs else '')
                     for i, (sid, title, _, needs) in enumerate(STEPS, 1))
    return f'''XAUTO: the unattended Xe10 kit
==============================

It runs by itself after one question on the second boot (the floppy,
below): boot the card, answer it, and leave the machine. Each step runs on
its own boot and ends with a software reboot. When every step is done the
screen says XAUTO FINISHED and A:\\XAUTO\\DONE.FLG exists.

AUDIO: connect the PC-9801-86 board's LINE OUT to the recorder and
start recording BEFORE booting the card. Leave it running through every
reboot and silent step; stop it only when XAUTO FINISHED is on screen.
Stereo WAV, 44.1 or 48 kHz, 24-bit (16-bit is fine), no automatic gain,
limiter, noise reduction or normalising; the same input level as the
PCMKIT/PCMVOL recordings. If the recorder splits the file, keep every
part. Each sound step starts and ends with a short two-tone chirp
pattern: these are the step markers.

FLOPPY: start with drive 1 EMPTY. About 30 seconds after power-on the
screen asks for a 2HD floppy you do not need (it is erased; write-protect
tab open): insert it and press a key. The kit formats and writes it and
then runs by itself; leave the floppy in. If it cannot be written the
screen says so: take it out, press a key, and the floppy steps are
skipped. Drive 2 is never touched.

THE CLOCK: the last step sets the calendar clock and puts it back. If
the machine freezes during that step, set the date and time again.

IF THE MACHINE FREEZES: switch it off, wait 5 seconds, switch it on. The
kit skips the step that froze and carries on (RUNLOG.TXT records it).

TO RUN AGAIN FROM THE START: DEL A:\\XAUTO\\S*.FLG and DEL A:\\XAUTO\\DONE.FLG

STEPS
{rows}

AFTERWARDS: bring back the whole A:\\XAUTO folder (or the whole card).
'''


def crlf(t: str) -> bytes:
    return t.replace('\r\n', '\n').replace('\n', '\r\n').encode('ascii')


def sh(*a, **k):
    subprocess.run(a, check=True, **k)


def folder(dst: str) -> None:
    sh('make', '-C', HW, *COMS.values())
    os.makedirs(dst, exist_ok=True)
    for dosname, src in COMS.items():
        shutil.copyfile(os.path.join(HW, src), os.path.join(dst, dosname))
    files = {f'B{i:02d}.BAT': step_bat(i, sid, title, body) for i, (sid, title, body, _) in enumerate(STEPS, 1)}
    mkscratch.build(os.path.join(dst, 'SCRATCH.FDW'))
    files['RUN.BAT'] = run_bat()
    files['README.TXT'] = readme()
    for name, text in files.items():
        open(os.path.join(dst, name), 'wb').write(crlf(text))
    for n in sorted(os.listdir(dst)):
        h = hashlib.sha256(open(os.path.join(dst, n), 'rb').read()).hexdigest()
        print(f'{KD}\\{n} sha256 {h}')


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('--base')
    ap.add_argument('--out')
    ap.add_argument('--folder')
    ap.add_argument('--work', default=None)
    ap.add_argument('--only', help='comma-separated step ids: a test kit with just those steps (a run on the core)')
    a = ap.parse_args()
    if a.only:
        want = a.only.split(',')
        unknown = [w for w in want if w not in [s[0] for s in STEPS]]
        if unknown:
            ap.error('unknown step id(s): ' + ', '.join(unknown))
        STEPS[:] = [s for s in STEPS if s[0] in want]
    if a.folder:
        folder(os.path.join(a.folder, KD))
        return 0
    if not (a.base and a.out):
        ap.error('--base and --out, or --folder')
    if os.path.abspath(a.base) == os.path.abspath(a.out):
        ap.error('--out must not be the base image')
    env = dict(os.environ, MTOOLS_SKIP_CHECK='1', MTOOLS_NO_VFAT='1')
    work = a.work or a.out + '.d'
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    folder(os.path.join(work, KD))
    open(os.path.join(work, 'CONFIG.SYS'), 'wb').write(crlf(CONFIG))
    open(os.path.join(work, 'AUTOEXEC.BAT'), 'wb').write(crlf(AUTOEXEC))
    shutil.copy(a.base, a.out)
    img = f'{a.out}@@{OFF}'
    ls = subprocess.run(['mdir', '-b', '-i', img, '::/'], env=env, check=True,
                        capture_output=True, text=True).stdout.split()
    for p in ls:
        name = p.rstrip('/').split('/')[-1].upper()
        if name in ('DOS', 'COMMAND.COM', 'IO.SYS', 'MSDOS.SYS'):
            continue
        if p.endswith('/'):
            sh('mdeltree', '-i', img, '::/' + name, env=env)
        elif name in ('CONFIG.SYS', 'AUTOEXEC.BAT', 'MENU.TXT'):
            sh('mdel', '-i', img, '::/' + name, env=env)
    sh('mcopy', '-o', '-i', img, os.path.join(work, 'CONFIG.SYS'), os.path.join(work, 'AUTOEXEC.BAT'),
       '::/', env=env)
    sh('mcopy', '-s', '-i', img, os.path.join(work, KD), '::/', env=env)
    h = hashlib.sha256(open(a.out, 'rb').read()).hexdigest()
    print(f'built {a.out} sha256 {h}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
