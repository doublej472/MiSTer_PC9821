#!/usr/bin/env python3
"""mkkit7.py - build the kit-7 CF image: PCMVOL (the -86 PCM volume register 0xA466) in one boot.

    mkkit7.py --base BASE.img --out KIT.img [--pcmvol PCMVOL.COM]

BASE.img is an earlier kit's raw CF image (the Xe10 IDE BIOS layout, the DOS partition at byte
69632, the user's own NEC MS-DOS 6.20). Every top-level folder of it except DOS is removed, and
CONFIG.SYS/AUTOEXEC.BAT are replaced: plain DOS, no drivers, the prompt left in A:\\KIT7. The owner
starts the recorder and types RUNPCMV (KIT7\\README.TXT). The image holds NEC's DOS, so it is
NEVER committed. PCMVOL.COM defaults to the built tools/hwprobe/pcmvol/pcmvol.com
(make -C tools/hwprobe pcmvol/pcmvol.com).
"""
from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PCMVOL = os.path.join(os.path.dirname(HERE), 'pcmvol')
OFF = 69632
KD = 'KIT7'

CONFIG = 'FILES=20\nBUFFERS=8\nSHELL=A:\\COMMAND.COM A:\\ /P\n'

AUTOEXEC = r'''@ECHO OFF
PATH A:\;A:\DOS
CD \KIT7
ECHO KIT7: PCMVOL, the -86 PCM volume steps (type RUNPCMV, record the line out).
ECHO Read the steps first: TYPE README.TXT
'''

README = r'''KIT7: PCMVOL, the PC-9801-86 PCM volume steps (one boot, plain DOS).

About 2 minutes 15 seconds of test tones from the -86 board: the PCM at
each of its 16 volume settings, three times over, with reference tones in
between, one channel at a time, quieter and other-pitch tones, the FM
reference, and two stretches of silence. The loudest parts are full-scale
PCM tones (about as loud as the loudest PCM rows of the KIT6 SNDTEST run).

SETUP
  1. Connect the sound board's LINE OUT (not the headphone jack) to the
     computer's LINE IN with a STEREO cable.
  2. Recorder: STEREO, 44100 or 48000 Hz, 16-bit (or 24-bit), uncompressed
     WAV. Turn OFF automatic gain, limiters, noise reduction,
     "enhancement" and normalisation.
  3. Input level: the same setting as the KIT6 SNDTEST take is right (its
     loudest PCM rows peaked near -2 dB, so this run will too). If you
     set it afresh: run RUNPCMV once while watching the meter (no need to
     save) and set the input so the loudest parts peak between -6 dB and
     -2 dB, never 0 dB. Do not change the level after this.

THE TAKE
  4. Start recording, wait 2 seconds, type RUNPCMV and press Enter.
  5. Wait for "PCMVOL DONE", wait 2 more seconds, stop recording.
     Do not touch the keyboard, the volume knob or the cables during the
     run. A quiet room is not needed: the recording is the line out.
  6. Name the file PCMVOL-XE10.WAV.

AFTERWARDS
  Reboot (or switch off) before using sound software: PCMVOL leaves the
  board's other volume lines at their loudest setting.
  Bring back A:\KIT7\PCMVOL.TXT and PCMVOL-XE10.WAV (or the whole card).
'''


def crlf(t: str) -> bytes:
    return t.replace('\r\n', '\n').replace('\n', '\r\n').encode('ascii')


def sh(*a, **k):
    subprocess.run(a, check=True, **k)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('--base', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--pcmvol', default=os.path.join(PCMVOL, 'pcmvol.com'))
    ap.add_argument('--work', default=None)
    a = ap.parse_args()
    env = dict(os.environ, MTOOLS_SKIP_CHECK='1', MTOOLS_NO_VFAT='1')
    work = a.work or a.out + '.d'
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(os.path.join(work, KD))
    shutil.copy(a.pcmvol, os.path.join(work, KD, 'PCMVOL.COM'))
    shutil.copy(os.path.join(PCMVOL, 'RUNPCMV.BAT'), os.path.join(work, KD, 'RUNPCMV.BAT'))
    open(os.path.join(work, KD, 'README.TXT'), 'wb').write(crlf(README))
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
    sh('mdir', '-i', img, '::/' + KD, env=env)
    for n in ('PCMVOL.COM', 'RUNPCMV.BAT', 'README.TXT'):
        h = hashlib.sha256(open(os.path.join(work, KD, n), 'rb').read()).hexdigest()
        print(f'{KD}\\{n} sha256 {h}')
    h = hashlib.sha256(open(a.out, 'rb').read()).hexdigest()
    print(f'built {a.out} sha256 {h}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
