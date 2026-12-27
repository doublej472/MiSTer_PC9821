#!/usr/bin/env python3
"""mkkit13.py - build kit 13: the open Xe10 questions one unattended CF session can answer.

    mkkit13.py --base BASE.img --out KIT.img [--only ID,ID] [--work DIR]
    mkkit13.py --folder DIR [--only ID,ID]       only the KIT13 folder (beside a DOS of your own)
    mkkit13.py --dry [--hang ID]                 run the AUTOEXEC/RUN.BAT logic in a batch simulator
    mkkit13.py --report DIR                      a returned KIT13 folder: steps, identities, restores
    mkkit13.py --import DIR [--core-build TAG]   copy its captures into docs/probes as KIT13-XE10-*.TXT
                                                 (with --core-build, docs/probes/core/KIT13-CORE-TAG-*.TXT)
    mkkit13.py --selftest

BASE.img is an earlier kit's raw CF image (the Xe10 IDE BIOS layout, the DOS partition at byte 69632, the
owner's NEC MS-DOS 6.20). It is read, never written: --out must be another path. The copy keeps only DOS
and the system files; CONFIG.SYS and AUTOEXEC.BAT are replaced (plain DOS, no drivers). The image holds
NEC's DOS, so it is NEVER committed. The run sheet is tools/hwprobe/xe10kit13/README.md.

THE KIT RUNS ITSELF (the state machine of tools/hwprobe/xe10auto/mkauto.py): AUTOEXEC.BAT stamps the boot
and calls KIT13\\RUN.BAT, which runs the first step whose flag Snn.FLG does not exist. The flag is written
BEFORE the step runs, so a step that hangs the machine is skipped after a power cycle, and RUNLOG.TXT
records `HUNG?` for a step with no end stamp in BOOTLOG.TXT. Each step ends with STAMP Enn and RBOOT /Y
(a software reboot), so every step starts from a fresh boot. After the last step DONE.FLG is written and
the screen says KIT 13 DONE; later boots show that screen and run nothing.

ORDER: read-only steps first, then steps that write and put back, then the steps whose state must not
reach another step (OPNAX /G is followed only by XE10Q /OPNIRQ, which reads what survives the reboot;
RSTDTR makes a CPU-only reset). CFG0 opens and CFG1 closes the run: the same reads, so --report's diff is
the kit-level restore check. The floppy block is a marked place in STEPS (lane/fdc-audit owns the floppy
analysis); it holds one media-free step.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
HW = os.path.dirname(HERE)
ROOT = os.path.dirname(os.path.dirname(HW))
OFF = 69632
KN = 13             # the kit number: mkkit14.py imports this module and sets KN, KD, KT, STEPS and COMS
KD = 'KIT13'
KT = 'KIT 13'
BOOT_MIN = 0.75     # one boot of the Xe10 to the DOS prompt, with the memory check (minutes, estimate)

COMS = {
    'XE10CFG.COM': 'xe10cfg/xe10cfg.com',
    'XE10CG4.COM': 'xe10cfg/xe10cg4.com',
    'PROBE2.COM': 'probe2/probe2.com',
    'XE10S.COM': 'xe10t/xe10s.com',
    'XE10H.COM': 'xe10t/xe10h.com',
    'XE10R.COM': 'xe10t/xe10r.com',
    'XE10K.COM': 'xe10t/xe10k.com',
    'XE10M.COM': 'xe10t/xe10m.com',
    'XE10U.COM': 'xe10t/xe10u.com',
    'XE10W.COM': 'xe10t/xe10w.com',
    'XE10T.COM': 'xe10t/xe10t.com',
    'XE10Q.COM': 'xe10t/xe10q.com',
    'IDE6402.COM': 'ide640/ide6402.com',
    'OPNAX.COM': 'opnax/opnax.com',
    'RSTDTR.COM': 'rstdtr/rstdtr.com',
    'RBOOT.COM': 'rboot/rboot.com',
    'STAMP.COM': 'stamp/stamp.com',
}

XK = 'XE10T DONE'
CFG = 'XE10CFG DONE'


def check(marker: str, out: str) -> str:
    return (f'FIND "{marker}" {out} > NUL\n'
            f'IF ERRORLEVEL 1 ECHO {out} INCOMPLETE>> RUNLOG.TXT\n'
            f'IF NOT ERRORLEVEL 1 ECHO {out} ok>> RUNLOG.TXT\n')


def run(cmd: str, out: str, marker: str = XK) -> str:
    return f'{cmd} /O {out}\n' + check(marker, out)


def redir(cmd: str, out: str, marker: str) -> str:
    return f'{cmd} > {out}\n' + check(marker, out)


# (id, title, body, minutes, phase, todo items, what it may leave changed)
# phase: R read-only, W writes and puts back, F the floppy block, L last
STEPS = [
    # ---- R: read-only
    ('CFG0', 'the configuration and the CG window as the first boot finds them',
     redir('XE10CFG', 'CFG0.TXT', CFG) + redir('XE10CG4 /CG', 'CG4A.TXT', CFG), 1.5, 'R',
     'port-063f-bit3, cg-row-byte-00, xauto-split-steps (a)', 'nothing (CG registers saved and put back)'),
    ('SHADOW', '0xD0000 with no ROM, read-only (PROBE2 /SHADOW)',
     redir('PROBE2 /SHADOW', 'SHADOW.TXT', 'END:SHADOW'), 0.2, 'R', 'd0000-no-rom', 'nothing'),
    ('P43B', '0x043B bit 3 with no write: 65536 reads, then by VSYNC and PIT phase (XE10S /P43B)',
     run('XE10S /P43B', 'P43B.TXT'), 0.3, 'R', 'port-043b-bit3 (steps 1-2)', 'nothing'),
    ('IOK', 'I/O port and memory-window access cost, safe subset (XE10M /IOK)',
     run('XE10M /IOK', 'IOK.TXT'), 1.0, 'R', 'window-access-cost', 'nothing'),
    # ---- W: writes, each put back (RESTORE lines) or harmless (VRAM contents)
    ('IRACE1', 'a request withdrawn or masked as the CPU takes it (XE10R /IRACE)',
     run('XE10R /IRACE', 'IRACE1.TXT'), 1.0, 'W', 'intr-fall-delay', 'nothing (IMR and vectors put back)'),
    ('IRACE2', 'the same on a fresh boot (a second sample)',
     run('XE10R /IRACE', 'IRACE2.TXT'), 1.0, 'W', 'intr-fall-delay', 'nothing'),
    ('KCPU', 'CHASE64 over 64 KiB and /TEXT with the fixed CG latch restore (XE10K /CPU, /TEXT)',
     run('XE10K /CPU', 'KCPU.TXT') + run('XE10K /TEXT', 'KTEXT.TXT'), 3.0, 'W', 'xe10t-chase64-text',
     'nothing (TRAM saved and put back)'),
    ('IRQS', 'interrupt entry by source and the CTL rows (XE10M /IRQS)',
     run('XE10M /IRQS', 'IRQS.TXT'), 1.0, 'W', 'irq-entry-latency', 'PIT channel 0 reloaded to the BIOS rate'),
    ('MPU2', 'MPU-PC98 clock-to-host dither (XE10M /MPU2; SKIP without the card)',
     run('XE10M /MPU2', 'MPU2.TXT'), 1.0, 'W', 'mpu-clock-to-host', 'the MPU reset (UART off)'),
    ('PKAB', 'the PEGC store A/B with and without the per-row STATE reads (XE10K /PKAB /AB)',
     run('XE10K /PKAB /AB', 'PKAB.TXT') + run('XE10K /PKAB /AB /NOSTATE', 'PKABN.TXT'), 4.0, 'W',
     'gvram-store-period (d)', 'PEGC memory scribbled (no save); the display mode put back'),
    ('EGCF', 'the EGC file read cost by 0x6A/0x7C/0xA6 state, byte-write pairs (XE10S /EGCF)',
     run('XE10S /EGCF', 'EGCF1.TXT'), 0.5, 'W', 'xe10-io-timing-egc (a)', 'nothing (EGC off, 0x6A/A1/A3/A4 put back)'),
    ('IOPAIR', 'the IOOB_3 and CGSEL pairs with the binaries of the Xe10 captures (XE10W /MISAL2, XE10T /TEXT)',
     run('XE10W /MISAL2', 'MISAL2.TXT') + run('XE10T /TEXT', 'TTEXT.TXT'), 4.0, 'W', 'xe10-io-timing-egc (b)',
     'GVRAM scribbled (no save); TRAM put back'),
    ('AUDIT2', 'the calendar CDO pulse width (CALW) and the word-I/O rows (XE10U /AUDIT2)',
     run('XE10U /AUDIT2', 'AUDIT2.TXT'), 0.5, 'W', 'calendar-cdo-pulse', 'nothing'),
    ('CFGWR', 'the configuration write-then-read round trips, each put back at once (XE10CFG /WR)',
     redir('XE10CFG /WR', 'CFGWR.TXT', CFG), 0.5, 'W', 'port-063f-bit3 (/WR)', 'nothing (each value put back)'),
    ('PITX', 'PIT channel 0: count 1 and 2, BCD, a running rewrite, two latches, IRQ0 by control word (XE10S /PITX)',
     run('XE10S /PITX', 'PITX.TXT'), 0.5, 'W', 'pit-mode3-count-1, pit-bcd, pit-running-write, irq0-control-word',
     'nothing (channel 0 reloaded to the BIOS rate, IMR put back)'),
    ('PECHO', 'read-back after writes: 0x0149, 0x0436, 0xA4/0xA6, 0x70-0x7A, the 8255 mode word (XE10S /PECHO)',
     run('XE10S /PECHO', 'PECHO.TXT'), 0.2, 'W', 'port-0149-0436-echo, a4-a6-crtc-readback, port-37-mode-word',
     'nothing (each port written back as found)'),
    ('KLAMP', 'the keyboard lamp command and the 0x9D 60 answer (XE10S /KLAMP)',
     run('XE10S /KLAMP', 'KLAMP.TXT'), 0.3, 'W', 'keyboard-num-lamp', 'the lamps set back to their as-found bits'),
    ('IDE2', '0x0640 after task-file writes and reads, the task file per device (IDE6402)',
     redir('IDE6402', 'IDE6402.TXT', 'IDE640 DONE'), 0.2, 'W', 'xauto-split-steps (c), ide-absent-readback (b)',
     'nothing (0x0432, 0x0644, 0x0646, 0x064C written back)'),
    ('GVSTH', 'the EGC pattern register PPRS split and the BG write under selector 11 (XE10H /GVST)',
     run('XE10H /GVST', 'GVSTH.TXT'), 1.5, 'W', 'xauto-split-steps (b), egc-bg-selector-11',
     'nothing (GVRAM 0x0000-0x0FFF saved and put back)'),
    ('GDCMH', 'GRCG TCR with the modes C0 C1 CE D0 E0 40 8D 8B 87 (XE10H /GDCM)',
     run('XE10H /GDCM', 'GDCMH.TXT'), 1.5, 'W', 'grcg-tcr-read', 'GVRAM scribbled; the display mode put back'),
    ('WIPE', 'the wipe replica with a real blank and a valid restore (PROBE2 /WIPE)',
     redir('PROBE2 /WIPE', 'WIPE.TXT', 'END:WIPE'), 0.5, 'W', 'probe2-wipe-rdback', 'GVRAM; the GRCG off'),
    ('RDBACK', 'port read-back after writes (PROBE2 /RDBACK)',
     redir('PROBE2 /RDBACK', 'RDBACK.TXT', 'END:RDBACK'), 0.3, 'W', 'probe2-wipe-rdback', 'nothing'),
    ('VSYNC', 'IR2 and the 0x64 rearm, phase VD (PROBE2 /VSYNC, its own boot)',
     redir('PROBE2 /VSYNC', 'VSYNC.TXT', 'END:VSYNC'), 0.5, 'W', 'vsync-irq2 (step 2)', 'nothing'),
    # ---- F: THE FLOPPY BLOCK. lane/fdc-audit owns the floppy analysis: add its steps here. Only
    # media-free steps run unattended: both drives EMPTY.
    ('FDVFO', 'FDC VFO timer controls, both drives empty (XE10CFG /FD)',
     redir('XE10CFG /FD', 'FD.TXT', CFG), 0.5, 'F', 'fdc-vfo-timer (step 3)', 'nothing (0x94, 0xBE put back)'),
    # ---- L: last
    ('OPNAXG', 'IRQ12 during an ADPCM-B memory write by 0x29 setting (OPNAX /G)',
     redir('OPNAX /G', 'OPNAXG.TXT', 'OPNAX DONE'), 0.3, 'L', 'opnax-g-row-1f',
     'OPNA timers and IRQ enables (read by the next step only)'),
    ('OPNIRQ', 'the -86 IRQ12 line after a reboot from OPNAX /G (XE10Q /OPNIRQ)',
     run('XE10Q /OPNIRQ', 'OPNIRQ.TXT'), 0.2, 'L', 'opnax-g-row-1f', 'OPNA timer state'),
    ('RSTDTR', 'IDTR/GDTR straight after a CPU-only reset, sentinel build (RSTDTR)',
     redir('RSTDTR', 'RSTDTR.TXT', 'END:RSTDTR'), 0.2, 'L', 'z486-reset-state', 'a CPU-only reset; registers put back'),
    ('EGCF2', 'the EGC file read cost again, late in the session (XE10S /EGCF)',
     run('XE10S /EGCF', 'EGCF2.TXT'), 0.5, 'L', 'xe10-io-timing-egc (a)', 'nothing'),
    ('CFG1', 'the configuration and the CG window again: the kit-level restore check and the second CG boot',
     redir('XE10CFG', 'CFG1.TXT', CFG) + redir('XE10CG4 /CG', 'CG4B.TXT', CFG), 1.5, 'L',
     'port-063f-bit3, xauto-split-steps (a)', 'nothing'),
]


def results():
    """every result file a step writes, in step order"""
    out = []
    for s in STEPS:
        out += re.findall(r'(?:/O |(?<!>)> )(\w+\.TXT)\n', s[2])
    return out


def minutes():
    return sum(s[3] for s in STEPS) + BOOT_MIN * len(STEPS)


def step_bat(i: int, sid: str, title: str, body: str) -> str:
    return (f'@ECHO OFF\nREM step {i}: {sid} {title}\nCD \\{KD}\nECHO.\n'
            f'ECHO {KT} STEP {i} of {len(STEPS)}: {sid}\n' + body + f'STAMP E{i:02d}\nRBOOT /Y\n')


def done_screen() -> str:
    return ('ECHO.\nECHO ****************************************************************\n'
            f'ECHO   {KT} DONE. Every result is in A:\\{KD}.\n'
            'ECHO   Switch the machine off and bring back the CF card.\n'
            'ECHO ****************************************************************\n')


def run_bat() -> str:
    t = ('@ECHO OFF\nREM the state machine: the first step without its flag runs; the flag is written first,\n'
         'REM so a step that hung is skipped after a power cycle\nCD \\' + KD + '\n')
    for i in range(1, len(STEPS) + 1):
        t += f'IF NOT EXIST S{i:02d}.FLG GOTO B{i:02d}\n'
    t += 'GOTO DONE\n'

    def hung(i: int) -> str:
        return (f'FIND "STAMP E{i:02d} " BOOTLOG.TXT > NUL\n'
                f'IF ERRORLEVEL 1 ECHO step {i:02d} HUNG? (no end stamp)>> RUNLOG.TXT\n')
    for i, s in enumerate(STEPS, 1):
        t += f':B{i:02d}\n' + (hung(i - 1) if i > 1 else '')
        t += (f'ECHO started > S{i:02d}.FLG\nECHO STEP {i:02d} {s[0]}>> RUNLOG.TXT\n'
              f'CALL B{i:02d}.BAT\nGOTO END\n')
    t += (':DONE\nIF EXIST DONE.FLG GOTO FIN\n' + hung(len(STEPS)) + 'ECHO done > DONE.FLG\n'
          f'ECHO {KT} DONE>> RUNLOG.TXT\n:FIN\n' + done_screen() + ':END\n')
    return t


CONFIG = 'FILES=20\nBUFFERS=8\nSHELL=A:\\COMMAND.COM A:\\ /P\n'


def autoexec() -> str:
    return f'@ECHO OFF\nPATH A:\\;A:\\DOS;A:\\{KD}\nCD \\{KD}\nSTAMP B\nCALL RUN\n'


def readme() -> str:
    rows = '\n'.join(f'  {i:2d}  {s[0]:<7} {s[1]}' for i, s in enumerate(STEPS, 1))
    return f'''{KT}: the unattended Xe10 session
===================================

BEFORE POWER-ON: both floppy drives EMPTY, no CD in the drive, the
SETUP as you use it. No recorder, camera or keys are needed.

Boot the card and leave the machine. Each step runs on its own boot and
ends with a software reboot; about {minutes():.0f} minutes in all. During the run
the screen switches between text and graphics modes and shows stripes
and noise (the probes write to it); the monitor may lose the picture
for a moment. When the screen says {KT} DONE, switch off and bring
back the CF card (or the whole A:\\{KD} folder).

IF THE MACHINE FREEZES (nothing on the screen changes for 5 minutes):
write down the last line on the screen, switch off, wait 5 seconds and
switch on. The kit skips the step that froze and carries on; RUNLOG.TXT
records it.

TO RUN AGAIN FROM THE START: DEL A:\\{KD}\\S*.FLG and DEL A:\\{KD}\\DONE.FLG

STEPS
{rows}
'''


def crlf(t: str) -> bytes:
    return t.replace('\r\n', '\n').replace('\n', '\r\n').encode('ascii')


def sh(*a, **k):
    subprocess.run(a, check=True, **k)


def folder_files() -> dict:
    files = {f'B{i:02d}.BAT': step_bat(i, s[0], s[1], s[2]) for i, s in enumerate(STEPS, 1)}
    files['RUN.BAT'] = run_bat()
    files['README.TXT'] = readme()
    return files


def folder(dst: str, make: bool = True) -> None:
    if make:
        sh('make', '-C', HW, *COMS.values())
    os.makedirs(dst, exist_ok=True)
    man = []
    for dosname, src in COMS.items():
        shutil.copyfile(os.path.join(HW, src), os.path.join(dst, dosname))
    for name, text in folder_files().items():
        open(os.path.join(dst, name), 'wb').write(crlf(text))
    for n in sorted(os.listdir(dst)):
        h = hashlib.sha256(open(os.path.join(dst, n), 'rb').read()).hexdigest()
        man.append(f'{n} {h}')
    open(os.path.join(dst, 'MANIFEST.TXT'), 'wb').write(crlf('\n'.join(man) + '\n'))
    for m in man:
        print(f'{KD}\\{m}')


# ---------------------------------------------------------------- the batch simulator (--dry)
class Boot(Exception):
    """the boot ends: 'reboot' (RBOOT /Y) or 'hang' (the owner power-cycles)"""


class Dos:
    """The subset of COMMAND.COM the kit's batch files use: IF [NOT] EXIST, IF [NOT] ERRORLEVEL, GOTO,
    CALL, CD, PATH, ECHO (> and >>), FIND, TYPE and the kit's programs."""

    def __init__(self, files: dict, programs):
        self.fs = {k.upper(): v.replace('\r\n', '\n') for k, v in files.items()}
        self.cwd = ''
        self.err = 0
        self.screen: list = []
        self.programs = programs

    def path(self, name: str) -> str:
        name = name.upper().replace('A:', '')
        if name.startswith('\\'):
            return name[1:]
        return (self.cwd + '\\' + name) if self.cwd else name

    def write(self, name, text, append=False):
        p = self.path(name)
        self.fs[p] = (self.fs.get(p, '') if append else '') + text

    def bat(self, name: str):
        p = self.path(name if name.upper().endswith('.BAT') else name + '.BAT')
        lines = self.fs[p].split('\n')
        labels = {ln[1:].strip().upper(): i for i, ln in enumerate(lines) if ln.startswith(':')}
        pc = 0
        while pc < len(lines):
            ln = lines[pc].strip()
            pc += 1
            if not ln or ln.startswith(':') or ln.upper().startswith('REM') or ln.upper() == '@ECHO OFF':
                continue
            j = self.cmd(ln)
            if j is not None:
                if j not in labels:
                    raise KeyError(f'{p}: no label {j}')
                pc = labels[j] + 1

    def cmd(self, ln: str):
        m = re.match(r'IF (NOT )?EXIST (\S+) (.*)$', ln, re.I)
        if m:
            return self.cmd(m.group(3)) if (self.path(m.group(2)) in self.fs) != bool(m.group(1)) else None
        m = re.match(r'IF (NOT )?ERRORLEVEL (\d+) (.*)$', ln, re.I)
        if m:
            return self.cmd(m.group(3)) if (self.err >= int(m.group(2))) != bool(m.group(1)) else None
        u = ln.upper()
        if u.startswith('GOTO '):
            return u[5:].strip()
        if u.startswith('CALL '):
            self.bat(ln[5:].strip())
            return None
        if u.startswith('CD '):
            self.cwd = ln[3:].strip().lstrip('\\').upper()
            return None
        if u.startswith('PATH '):
            return None
        redir, app = None, False
        m = re.match(r'(.*?)\s*(>>?)\s*(\S+)\s*$', ln)
        if m:
            ln, app, redir = m.group(1), m.group(2) == '>>', m.group(3)
            u = ln.upper()
        if u.startswith('ECHO'):
            t = '' if u.startswith('ECHO.') else ln[5:]
            if redir and redir.upper() != 'NUL':
                self.write(redir, t + '\n', app)
            elif not redir:
                self.screen.append(t)
            return None
        if u.startswith('TYPE '):
            self.screen.extend(self.fs.get(self.path(ln[5:].strip()), '').split('\n'))
            return None
        if u.startswith('FIND '):
            mm = re.match(r'FIND "([^"]*)" (\S+)', ln, re.I)
            self.err = 0 if mm.group(1) in self.fs.get(self.path(mm.group(2)), '') else 1
            return None
        prog = u.split()[0]
        if prog not in self.programs:
            raise KeyError(f'unknown command {ln!r}')
        self.err = self.programs[prog](self, ln.split()[1:], redir if redir and redir.upper() != 'NUL' else None) or 0
        return None


def marker_of(cmd_line: str, body: str) -> str:
    m = re.search(re.escape(cmd_line) + r'.*\nFIND "([^"]+)"', body)
    return m.group(1)


def dry(hang: set | None = None, boots_max: int = 200, extra_boots: int = 1, start: dict | None = None):
    """Boot the kit until DONE.FLG exists, then `extra_boots` more. A step in `hang` freezes on its first
    run (its output has no end marker, its STAMP Enn never runs; the owner power-cycles). Returns
    (fs, boots, screens)."""
    hang = set(hang or ())
    files = {'AUTOEXEC.BAT': autoexec(), 'CONFIG.SYS': CONFIG}
    files.update({f'{KD}\\{n}': t for n, t in folder_files().items()})
    state = {'clock': 0, 'hung': set()}
    markers = {}
    for i, s in enumerate(STEPS, 1):
        for out in re.findall(r'(?:/O |(?<!>)> )(\w+\.TXT)\n', s[2]):
            markers[out] = (s[0], re.search(r'FIND "([^"]+)" ' + out, s[2]).group(1))

    def prog(name):
        def f(dos, args, redirect):
            out = None
            if '/O' in [a.upper() for a in args]:
                out = args[[a.upper() for a in args].index('/O') + 1]
            out = out or redirect
            sid, mk = markers[out.upper()]
            dos.write(out, f'{name} {" ".join(args)}\n')
            if sid in hang and sid not in state['hung']:
                state['hung'].add(sid)
                raise Boot('hang')
            dos.write(out, mk + '\n', True)
            return 0
        return f

    def stamp(dos, args, redirect):
        state['clock'] += 1
        dos.write('BOOTLOG.TXT', f'STAMP {args[0]} rtc=000000{state["clock"]:06d} edge=0 arrive=0\n', True)
        return 0

    def rboot(dos, args, redirect):
        raise Boot('reboot')

    programs = {c[:-4]: prog(c[:-4]) for c in COMS if c not in ('STAMP.COM', 'RBOOT.COM')}
    programs.update({'STAMP': stamp, 'RBOOT': rboot})
    fs = dict(start if start is not None else files)
    boots, screens, after = 0, [], 0
    while boots < boots_max:
        dos = Dos(fs, programs)
        boots += 1
        try:
            dos.bat('\\AUTOEXEC.BAT')
            end = 'prompt'
        except Boot as e:
            end = str(e)
        fs = dos.fs
        screens.append((end, dos.screen))
        if f'{KD}\\DONE.FLG' in fs:
            if after >= extra_boots:
                break
            after += 1
    return fs, boots, screens


def dry_report(fs: dict, boots: int, screens) -> list:
    log = fs.get(f'{KD}\\RUNLOG.TXT', '')
    return [f'{boots} boots; the last ended at the {screens[-1][0]}', 'RUNLOG.TXT:'] + \
           ['  ' + x for x in log.strip().split('\n')] + ['screen of the last boot:'] + \
           ['  ' + x for x in screens[-1][1] if x.strip()]


# ---------------------------------------------------------------- the returned folder
def read(path: str) -> str:
    return open(path, 'rb').read().decode('latin-1').replace('\r\n', '\n')


def report(d: str) -> list:
    out = []
    p = lambda n: os.path.join(d, n)  # noqa: E731
    log = read(p('RUNLOG.TXT')) if os.path.exists(p('RUNLOG.TXT')) else ''
    out.append('RUNLOG: ' + (f'{KT} DONE' if f'{KT} DONE' in log else 'NOT DONE'))
    for ln in log.split('\n'):
        if 'HUNG?' in ln or 'INCOMPLETE' in ln:
            out.append('  ' + ln)
    man = {}
    if os.path.exists(p('MANIFEST.TXT')):
        for ln in read(p('MANIFEST.TXT')).split('\n'):
            if ln.strip():
                n, h = ln.split()
                man[n.upper()] = h
    for n, src in COMS.items():
        f = p(n)
        if os.path.exists(f):
            h = hashlib.sha256(open(f, 'rb').read()).hexdigest()
            if man.get(n) != h:
                out.append(f'IDENTITY {n}: sha256 {h[:16]} is not the MANIFEST\'s')
    for res in results():
        f = p(res)
        if not os.path.exists(f):
            out.append(f'{res}: missing')
            continue
        t = read(f)
        m = re.search(r'sha=([0-9a-f]+)', t)
        bad = []
        for ln in t.split('\n'):
            if ln.startswith('RESTORE'):
                w = re.search(r'was=(\S+) now=(\S+)', ln)
                if (w and w.group(1) != w.group(2) and 'OK' not in ln.split()[-1:]) or \
                        re.search(r'\b(FAIL|MISMATCH|NOT-RESTORED|DIFF)\b', ln):
                    bad.append(ln.strip())
        out.append(f'{res}: {len(t.splitlines())} lines' + (f', sha={m.group(1)}' if m else '') +
                   (f', {len(bad)} RESTORE line(s) not put back' if bad else ''))
        out += ['    ' + b for b in bad]
    if os.path.exists(p('CFG0.TXT')) and os.path.exists(p('CFG1.TXT')):
        sys.path.insert(0, os.path.join(HW, 'xe10cfg'))
        import xe10cfg_decode as xd  # noqa: E402
        df = xd.diff(xd.parse(read(p('CFG0.TXT'))), xd.parse(read(p('CFG1.TXT'))))
        out.append('CFG0 -> CFG1 (the kit-level restore check): ' + (f'{len(df)} values differ' if df else
                                                                      'no difference'))
        out += ['    ' + x for x in df]
    return out


def strip_font(b: bytes) -> bytes:
    """CGRAW and CGXRAW rows hold font-ROM glyph bytes, which are never committed: each CGRAW window becomes
    its xe10cfg_decode summary (block structure only) and each CGXRAW row a CRC32."""
    import zlib
    sys.path.insert(0, os.path.join(ROOT, 'tools', 'hwprobe', 'xe10cfg'))
    import xe10cfg_decode as xd
    lines = b.decode('latin-1').split('\n')
    raw = {}
    out = []
    for ln in lines:
        m = re.match(r'CGRAW ([0-9A-F]{4}) ([0-9A-F]{2}) ([0-9A-F]{3}) ([0-9A-F]{128})$', ln)
        if m:
            k = (int(m[1], 16), int(m[2], 16))
            if k not in raw:
                out.append(k)
            raw.setdefault(k, {})[int(m[3], 16)] = bytes.fromhex(m[4])
            continue
        m = re.match(r'CGXRAW ([0-9A-F]{4}) ([0-9A-F]{192})$', ln)
        if m:
            out.append(f'CGXSUM {m[1]} crc32={zlib.crc32(bytes.fromhex(m[2])):08X}')
            continue
        out.append(ln)
    out = ['CGSUM ' + xd.cgraw_line(k[0], k[1], raw[k]) if isinstance(k, tuple) else k for k in out]
    return '\n'.join(out).encode('latin-1')


def import_caps(d: str, core_build: str | None, dest_root: str = ROOT) -> list:
    if core_build:
        dst, pre = os.path.join(dest_root, 'docs', 'probes', 'core'), f'{KD}-CORE-{core_build}-'
    else:
        dst, pre = os.path.join(dest_root, 'docs', 'probes'), f'{KD}-XE10-'
    os.makedirs(dst, exist_ok=True)
    done = []
    for n in results() + ['RUNLOG.TXT', 'BOOTLOG.TXT', 'MANIFEST.TXT']:
        f = os.path.join(d, n)
        if os.path.exists(f):
            t = os.path.join(dst, pre + n)
            open(t, 'wb').write(strip_font(open(f, 'rb').read().replace(b'\r\n', b'\n')))
            done.append(t)
    return done


# ---------------------------------------------------------------- selftest
def selftest_common(ok, hang_mid: str, hang_last: str, rep_hang: str, restore_file: str, restore_bad: str,
                    restore_good: str, order: str = 'RWFL') -> None:
    """The checks every kit built on this module passes: names, phases, binaries, the batch files, the dry
    boots (a clean run, a hang mid-run and at the last step, the flags deleted), --report and --import.
    hang_mid and hang_last are step ids; rep_hang the step hung for --report; restore_file a result file
    that gets restore_bad (a RESTORE line not put back) and restore_good appended."""
    ids = [s[0] for s in STEPS]
    ok('step ids unique, at most 8 characters', len(set(ids)) == len(ids) and all(len(i) <= 8 for i in ids))
    res = results()
    ok('result names unique and 8.3', len(set(res)) == len(res) and
       all(re.fullmatch(r'[A-Z0-9]{1,8}\.TXT', r) for r in res))
    ok('COM names 8.3', all(re.fullmatch(r'[A-Z0-9]{1,8}\.COM', c) for c in COMS))
    ok('phases in order: ' + order,
       [order.index(s[4]) for s in STEPS] == sorted(order.index(s[4]) for s in STEPS))
    progs = {ln.split()[0] for s in STEPS for ln in s[2].split('\n')
             if ln and not ln.startswith(('FIND', 'IF'))}
    ok('every program a step calls is in COMS', all(p + '.COM' in COMS for p in progs))
    missing = []
    for s in STEPS:
        for ln in s[2].split('\n'):
            if not ln or ln.startswith(('FIND', 'IF', 'STAMP')):
                continue
            com = os.path.join(HW, COMS[ln.split()[0] + '.COM'])
            mk = re.search(r'FIND "([^"]+)"', s[2][s[2].index(ln):]).group(1)
            if os.path.exists(com) and mk.encode() not in open(com, 'rb').read():
                missing.append(f'{s[0]}: {mk!r} not in {COMS[ln.split()[0] + ".COM"]}')
    ok('every end marker is in its binary (built ones)', not missing)
    for m in missing:
        print('    ' + m)
    for f in folder_files().values():
        try:
            f.encode('ascii')
        except UnicodeEncodeError:
            ok('batch files ASCII', False)
    ok('no batch line over 127 characters', all(len(ln) < 128 for f in folder_files().values()
                                                for ln in f.split('\n')))
    fs, boots, scr = dry()
    log = fs[f'{KD}\\RUNLOG.TXT']
    ok('dry: one boot per step, then DONE', boots == len(STEPS) + 2 and f'{KT} DONE' in log)
    ok('dry: every result ok, no HUNG?', all(f'{r} ok' in log for r in res) and 'HUNG?' not in log
       and 'INCOMPLETE' not in log)
    ok('dry: the done screen, then nothing more runs', any(f'{KT} DONE' in x for x in scr[-1][1])
       and scr[-1][0] == 'prompt' and log.count('STEP ') == len(STEPS))
    ok('dry: every step stamped once', all(fs[f'{KD}\\BOOTLOG.TXT'].count(f'STAMP E{i:02d} ') == 1
                                         for i in range(1, len(STEPS) + 1)))
    fs, boots, scr = dry({hang_mid, hang_last})
    log = fs[f'{KD}\\RUNLOG.TXT']
    i, n = ids.index(hang_mid) + 1, len(STEPS)
    outs = re.findall(r'(?:/O |(?<!>)> )(\w+\.TXT)\n', STEPS[i - 1][2])
    nxt = res[res.index(outs[-1]) + 1]
    ok('dry: a hung step is logged HUNG? once and skipped', log.count(f'step {i:02d} HUNG?') == 1 and
       f'{outs[0]} ok' not in log and f'{nxt} ok' in log)
    ok('dry: a hang at the last step is logged at DONE', ids.index(hang_last) + 1 == n and
       log.count(f'step {n:02d} HUNG?') == 1 and f'{KT} DONE' in log and log.count('HUNG?') == 2)
    ok('dry: the hung steps cost one boot each, nothing re-runs', boots == len(STEPS) + 2 and
       log.count('STEP ') == len(STEPS))
    fs, _, _ = dry()
    for k in [k for k in fs if re.fullmatch(KD + r'\\(S\d\d|DONE)\.FLG', k)]:
        fs.pop(k)
    fs, boots, _ = dry(start=fs)
    log = fs[f'{KD}\\RUNLOG.TXT']
    ok('dry: deleting the flags runs every step again', boots == len(STEPS) + 2 and
       log.count('STEP 01 ') == 2 and log.count(f'{KT} DONE') == 2)
    import tempfile
    with tempfile.TemporaryDirectory() as td:
        fs, _, _ = dry({rep_hang})
        for k, v in fs.items():
            if k.startswith(KD + '\\') and k.endswith('.TXT'):
                open(os.path.join(td, k.split('\\')[1]), 'wb').write(crlf(v))
        open(os.path.join(td, restore_file), 'ab').write(crlf(restore_bad + '\n' + restore_good + '\n'))
        rp = report(td)
        ok('report: DONE, the HUNG? step, a RESTORE line not put back',
           rp[0] == f'RUNLOG: {KT} DONE' and any('HUNG?' in x for x in rp) and
           any(x.startswith(restore_file) and '1 RESTORE line(s) not put back' in x for x in rp) and
           any(restore_bad in x for x in rp))
        im = import_caps(td, None, dest_root=os.path.join(td, 'root'))
        ok(f'import: {KD}-XE10-<name>.TXT with LF line ends', any(t.endswith(f'{KD}-XE10-{restore_file}')
                                                                 for t in im)
           and b'\r' not in open(im[0], 'rb').read())


def selftest() -> int:
    fails = []

    def ok(name, cond):
        print(f'  {name} {"ok" if cond else "FAIL"}')
        if not cond:
            fails.append(name)

    ids = [s[0] for s in STEPS]
    ok('OPNAX /G is followed by XE10Q /OPNIRQ and nothing else touches the OPNA between',
       ids[ids.index('OPNAXG') + 1] == 'OPNIRQ')
    ok('CFG0 first, CFG1 last', ids[0] == 'CFG0' and ids[-1] == 'CFG1')
    selftest_common(ok, 'PITX', 'CFG1', 'KLAMP', 'PECHO.TXT', 'RESTORE PECHO 0149 was=04 now=00',
                    'RESTORE PECHO 0436 was=04 now=04')
    print(f'selftest: {"PASS" if not fails else "FAIL " + ", ".join(fails)}')
    return 1 if fails else 0


def main(doc: str = __doc__, self_test=None) -> int:
    ap = argparse.ArgumentParser(description=doc.split('\n')[0])
    ap.add_argument('--base')
    ap.add_argument('--out')
    ap.add_argument('--folder')
    ap.add_argument('--work', default=None)
    ap.add_argument('--only', help='comma-separated step ids: a kit with just those steps (a run on the core)')
    ap.add_argument('--dry', action='store_true', help='simulate the boots in a batch interpreter')
    ap.add_argument('--hang', default='', help='with --dry: comma-separated step ids that freeze once')
    ap.add_argument('--report', metavar='DIR')
    ap.add_argument('--import', dest='imp', metavar='DIR')
    ap.add_argument('--core-build', metavar='TAG')
    ap.add_argument('--steps', action='store_true', help='print the step table with times')
    ap.add_argument('--selftest', action='store_true')
    a = ap.parse_args()
    if a.selftest:
        return (self_test or selftest)()
    if a.only:
        want = a.only.split(',')
        unknown = [w for w in want if w not in [s[0] for s in STEPS]]
        if unknown:
            ap.error('unknown step id(s): ' + ', '.join(unknown))
        STEPS[:] = [s for s in STEPS if s[0] in want]
    if a.steps:
        for i, s in enumerate(STEPS, 1):
            print(f'{i:2d} {s[0]:<7} {s[4]} {s[3] + BOOT_MIN:4.1f} min  {s[5]}  | leaves: {s[6]}')
        print(f'total about {minutes():.0f} minutes ({len(STEPS)} boots of {BOOT_MIN} min included)')
        return 0
    if a.dry:
        for ln in dry_report(*dry(set(filter(None, a.hang.split(','))))):
            print(ln)
        return 0
    if a.report:
        for ln in report(a.report):
            print(ln)
        return 0
    if a.imp:
        for t in import_caps(a.imp, a.core_build):
            print('wrote ' + os.path.relpath(t, ROOT))
        return 0
    if a.folder:
        folder(os.path.join(a.folder, KD))
        return 0
    if not (a.base and a.out):
        ap.error('--base and --out, or --folder, --dry, --report, --import, --steps, --selftest')
    if os.path.abspath(a.base) == os.path.abspath(a.out):
        ap.error('--out must not be the base image')
    env = dict(os.environ, MTOOLS_SKIP_CHECK='1', MTOOLS_NO_VFAT='1')
    work = a.work or a.out + '.d'
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    folder(os.path.join(work, KD))
    open(os.path.join(work, 'CONFIG.SYS'), 'wb').write(crlf(CONFIG))
    open(os.path.join(work, 'AUTOEXEC.BAT'), 'wb').write(crlf(autoexec()))
    shutil.copyfile(a.base, a.out)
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
    print(f'built {a.out} sha256 {h}; about {minutes():.0f} minutes on the Xe10')
    return 0


if __name__ == '__main__':
    sys.exit(main())
