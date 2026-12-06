#!/usr/bin/env python3
"""mkkit9.py - build the kit-9 CF image: PCMVOL3 (the -86 rhythm's enable, and 0xA466 select 000 on it).

    mkkit9.py --base BASE.img --out KIT.img [--pcmvol3 PCMVOL3.COM]

BASE.img is an earlier kit's raw CF image (the Xe10 IDE BIOS layout, the DOS partition at byte
69632, the user's own NEC MS-DOS 6.20). Every top-level folder of it except DOS is removed, and
CONFIG.SYS/AUTOEXEC.BAT are replaced: plain DOS, no drivers, the prompt left in A:\\KIT9. The owner
starts the recorder and types RUNPCMV3 (KIT9\\README.TXT), once, with the installed -86 board.
The image holds NEC's DOS, so it is NEVER committed. PCMVOL3.COM defaults to the built
pcmvol3.com that make -C tools/hwprobe pcmvol/pcmvol3.com builds from tools/hwprobe/pcmvol/pcmvol.s.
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
KD = 'KIT9'

CONFIG = 'FILES=20\nBUFFERS=8\nSHELL=A:\\COMMAND.COM A:\\ /P\n'

AUTOEXEC = r'''@ECHO OFF
PATH A:\;A:\DOS
CD \KIT9
ECHO KIT9: PCMVOL3, the -86 rhythm (type RUNPCMV3, record the line out).
ECHO Read the steps first: TYPE README.TXT
'''

README = r'''KIT9: PCMVOL3, the PC-9801-86 rhythm (one boot, plain DOS, one run).

About 1 minute 50 seconds of test sounds from the -86 board: a repeated
snare drum from the board's rhythm section, first as the machine starts
up and then after each of three settings a sound driver may make, then
with the board's volume lines set one at a time, with reference sounds
in between, an FM and a PCM tone, and silence at the start and the end.
In the first few drum stretches you may hear nothing: that is expected.

Run it once, with the -86 board that is installed now. No board swap.

SETUP
  1. Connect the sound board's LINE OUT (not the headphone jack) to the
     computer's LINE IN with a STEREO cable.
  2. Recorder: STEREO, 44100 or 48000 Hz, 16-bit (or 24-bit), uncompressed
     WAV. Turn OFF automatic gain, limiters, noise reduction,
     "enhancement" and normalisation.
  3. Input level: the same setting as the KIT8 takes. Do not change it.

THE TAKE
  4. Boot this card (a cold start: switch the machine off and on).
  5. Start recording, wait 2 seconds, type RUNPCMV3 and press Enter.
  6. Wait for "PCMVOL3 DONE", wait 2 more seconds, stop recording.
     Do not touch the keyboard, the volume knob or the cables during the
     run.
  7. Name the file PCMVOL3.WAV.

AFTERWARDS
  PCMVOL3 puts the board's mode register back as it found it and leaves
  every volume line at its loudest setting.
  Bring back A:\KIT9\PCMVOL3.TXT and PCMVOL3.WAV (or the whole card).
'''


def crlf(t: str) -> bytes:
    return t.replace('\r\n', '\n').replace('\n', '\r\n').encode('ascii')


def sh(*a, **k):
    subprocess.run(a, check=True, **k)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('--base', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--pcmvol3', default=os.path.join(PCMVOL, 'pcmvol3.com'))
    ap.add_argument('--work', default=None)
    a = ap.parse_args()
    env = dict(os.environ, MTOOLS_SKIP_CHECK='1', MTOOLS_NO_VFAT='1')
    work = a.work or a.out + '.d'
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(os.path.join(work, KD))
    shutil.copy(a.pcmvol3, os.path.join(work, KD, 'PCMVOL3.COM'))
    shutil.copy(os.path.join(PCMVOL, 'RUNPCMV3.BAT'), os.path.join(work, KD, 'RUNPCMV3.BAT'))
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
    for n in ('PCMVOL3.COM', 'RUNPCMV3.BAT', 'README.TXT'):
        h = hashlib.sha256(open(os.path.join(work, KD, n), 'rb').read()).hexdigest()
        print(f'{KD}\\{n} sha256 {h}')
    h = hashlib.sha256(open(a.out, 'rb').read()).hexdigest()
    print(f'built {a.out} sha256 {h}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
