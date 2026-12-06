#!/usr/bin/env python3
"""mkkit8.py - build the kit-8 CF image: PCMVOL2 (the -86 0xA466 line selects against every source).

    mkkit8.py --base BASE.img --out KIT.img [--pcmvol2 PCMVOL2.COM]

BASE.img is an earlier kit's raw CF image (the Xe10 IDE BIOS layout, the DOS partition at byte
69632, the user's own NEC MS-DOS 6.20). Every top-level folder of it except DOS is removed, and
CONFIG.SYS/AUTOEXEC.BAT are replaced: plain DOS, no drivers, the prompt left in A:\\KIT8. The owner
starts the recorder and types RUNPCMV2 (KIT8\\README.TXT), once with each -86 board. The image
holds NEC's DOS, so it is NEVER committed. PCMVOL2.COM defaults to the built
pcmvol2.com that make -C tools/hwprobe pcmvol/pcmvol2.com builds from tools/hwprobe/pcmvol/pcmvol.s.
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
KD = 'KIT8'

CONFIG = 'FILES=20\nBUFFERS=8\nSHELL=A:\\COMMAND.COM A:\\ /P\n'

AUTOEXEC = r'''@ECHO OFF
PATH A:\;A:\DOS
CD \KIT8
ECHO KIT8: PCMVOL2, the -86 volume lines against each sound (type RUNPCMV2, record the line out).
ECHO Read the steps first: TYPE README.TXT
'''

README = r'''KIT8: PCMVOL2, the PC-9801-86 volume lines (one boot per board, plain DOS).

About 3 minutes 35 seconds of test sounds from the -86 board: the FM tone,
an SSG square tone, a repeated snare drum and the PCM tone, each on its
own, while the board's eight volume lines are set one at a time, with
reference sounds in between and silence at the start and the end. The
loudest parts are full-scale PCM tones (as loud as the KIT7 run's).

RUN IT TWICE: ONCE WITH EACH -86 BOARD (the first board, then the second),
in the same machine, with the same cable and recorder settings. Each run
writes A:\KIT8\PCMVOL2.TXT, so copy it away (or rename it) before the
second run: COPY PCMVOL2.TXT PV2B1.TXT after the first board.

SETUP
  1. Connect the sound board's LINE OUT (not the headphone jack) to the
     computer's LINE IN with a STEREO cable.
  2. Recorder: STEREO, 44100 or 48000 Hz, 16-bit (or 24-bit), uncompressed
     WAV. Turn OFF automatic gain, limiters, noise reduction,
     "enhancement" and normalisation.
  3. Input level: the same setting as the KIT7 take (its loudest parts
     peaked near -1.5 dB). Do not change the level between the two boards.

THE TAKE (for each board)
  4. Start recording, wait 2 seconds, type RUNPCMV2 and press Enter.
  5. Wait for "PCMVOL2 DONE", wait 2 more seconds, stop recording.
     Do not touch the keyboard, the volume knob or the cables during the
     run. A quiet room is not needed: the recording is the line out.
  6. Name the files PCMVOL2-BOARD1.WAV and PCMVOL2-BOARD2.WAV, and the
     transcripts PV2B1.TXT and PV2B2.TXT (copy PCMVOL2.TXT after each).

AFTERWARDS
  PCMVOL2 leaves every volume line at its loudest setting.
  Bring back both transcripts and both recordings (or the whole card).
'''


def crlf(t: str) -> bytes:
    return t.replace('\r\n', '\n').replace('\n', '\r\n').encode('ascii')


def sh(*a, **k):
    subprocess.run(a, check=True, **k)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('--base', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--pcmvol2', default=os.path.join(PCMVOL, 'pcmvol2.com'))
    ap.add_argument('--work', default=None)
    a = ap.parse_args()
    env = dict(os.environ, MTOOLS_SKIP_CHECK='1', MTOOLS_NO_VFAT='1')
    work = a.work or a.out + '.d'
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(os.path.join(work, KD))
    shutil.copy(a.pcmvol2, os.path.join(work, KD, 'PCMVOL2.COM'))
    shutil.copy(os.path.join(PCMVOL, 'RUNPCMV2.BAT'), os.path.join(work, KD, 'RUNPCMV2.BAT'))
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
    for n in ('PCMVOL2.COM', 'RUNPCMV2.BAT', 'README.TXT'):
        h = hashlib.sha256(open(os.path.join(work, KD, n), 'rb').read()).hexdigest()
        print(f'{KD}\\{n} sha256 {h}')
    h = hashlib.sha256(open(a.out, 'rb').read()).hexdigest()
    print(f'built {a.out} sha256 {h}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
