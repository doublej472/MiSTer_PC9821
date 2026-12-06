#!/usr/bin/env python3
"""mkkit11.py - build the kit-11 CF image: ADPCMB (the CPU-fed ADPCM-B, select 000 on it, FM channel 4
and the LFO with the -86 extension closed).

    mkkit11.py --base BASE.img --out KIT.img [--adpcmb ADPCMB.COM]
    mkkit11.py --folder DIR [--adpcmb ADPCMB.COM]

BASE.img is an earlier kit's raw CF image (the Xe10 IDE BIOS layout, the DOS partition at byte
69632, the user's own NEC MS-DOS 6.20); it is read, never written. Every top-level folder of the
copy except DOS is removed, and CONFIG.SYS/AUTOEXEC.BAT are replaced: plain DOS, no drivers, the
prompt left in A:\\KIT11. The owner starts the recorder and types RUNADPB (KIT11\\README.TXT),
once, with the installed -86 board. The image holds NEC's DOS, so it is NEVER committed.
--folder writes only the KIT11 folder (ADPCMB.COM, RUNADPB.BAT, README.TXT) into DIR, the files
a run on the core needs. ADPCMB.COM defaults to the built tools/hwprobe/adpcmb/adpcmb.com
(make -C tools/hwprobe adpcmb/adpcmb.com).
"""
from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ADPCMB = os.path.join(os.path.dirname(HERE), 'adpcmb')
OFF = 69632
KD = 'KIT11'

CONFIG = 'FILES=20\nBUFFERS=8\nSHELL=A:\\COMMAND.COM A:\\ /P\n'

AUTOEXEC = r'''@ECHO OFF
PATH A:\;A:\DOS
CD \KIT11
ECHO KIT11: ADPCMB, the -86 ADPCM-B and FM channel 4 (type RUNADPB, record the line out).
ECHO Read the steps first: TYPE README.TXT
'''

README = r'''KIT11: ADPCMB, the PC-9801-86 ADPCM-B, FM channel 4 and the LFO
(one boot, plain DOS, one run).

About 2 minutes of test sounds from the -86 board: a high tone at the
start, then steady tones of two pitches (a lower 440 Hz FM tone and a
higher 867 Hz ADPCM tone), the higher one in steps getting quieter,
and a few warbling (vibrato) tones, with short silences in between.
Some stretches are meant to be silent.

Run it once, with the -86 board that is installed now. No board swap.

SETUP
  1. Connect the sound board's LINE OUT (not the headphone jack) to the
     computer's LINE IN with a STEREO cable. Left and right must not be
     swapped or joined.
  2. Recorder: STEREO, 44100 or 48000 Hz, 16-bit (or 24-bit), uncompressed
     WAV. Turn OFF automatic gain, limiters, noise reduction,
     "enhancement" and normalisation.
  3. Input level: the same setting as the KIT10 take. Do not change it.
     The ADPCM tone is about 6 dB louder than the KIT10 FM tones and
     still quieter than the high start tone, which KIT10 also played.

THE TAKE
  4. Boot this card (a cold start: switch the machine off and on).
  5. Start recording, wait 2 seconds, type RUNADPB and press Enter.
  6. Wait for "ADPCMB DONE", wait 2 more seconds, stop recording.
     Do not touch the keyboard, the volume knob or the cables during the
     run.
  7. Name the file ADPCMB.WAV.

AFTERWARDS
  ADPCMB stops the ADPCM unit, puts the board's mode register back as
  it found it and leaves every volume line at its loudest setting.
  Bring back A:\KIT11\ADPCMB.TXT and ADPCMB.WAV (or the whole card).
'''


def crlf(t: str) -> bytes:
    return t.replace('\r\n', '\n').replace('\n', '\r\n').encode('ascii')


def sh(*a, **k):
    subprocess.run(a, check=True, **k)


def folder(dst: str, com: str) -> None:
    os.makedirs(dst, exist_ok=True)
    shutil.copy(com, os.path.join(dst, 'ADPCMB.COM'))
    shutil.copy(os.path.join(ADPCMB, 'RUNADPB.BAT'), os.path.join(dst, 'RUNADPB.BAT'))
    open(os.path.join(dst, 'README.TXT'), 'wb').write(crlf(README))
    for n in ('ADPCMB.COM', 'RUNADPB.BAT', 'README.TXT'):
        h = hashlib.sha256(open(os.path.join(dst, n), 'rb').read()).hexdigest()
        print(f'{KD}\\{n} sha256 {h}')


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('--base')
    ap.add_argument('--out')
    ap.add_argument('--folder')
    ap.add_argument('--adpcmb', default=os.path.join(ADPCMB, 'adpcmb.com'))
    ap.add_argument('--work', default=None)
    a = ap.parse_args()
    if a.folder:
        folder(os.path.join(a.folder, KD), a.adpcmb)
        return 0
    if not (a.base and a.out):
        ap.error('--base and --out, or --folder')
    if os.path.abspath(a.base) == os.path.abspath(a.out):
        ap.error('--out must not be the base image')
    env = dict(os.environ, MTOOLS_SKIP_CHECK='1', MTOOLS_NO_VFAT='1')
    work = a.work or a.out + '.d'
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    folder(os.path.join(work, KD), a.adpcmb)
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
    h = hashlib.sha256(open(a.out, 'rb').read()).hexdigest()
    print(f'built {a.out} sha256 {h}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
