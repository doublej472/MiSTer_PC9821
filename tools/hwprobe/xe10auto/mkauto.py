#!/usr/bin/env python3
"""mkauto.py - build the unattended Xe10 kit: every safe probe step in one CF image that runs by itself.

    mkauto.py --base BASE.img --out KIT.img
    mkauto.py --folder DIR
    mkauto.py --audio --base BASE.img --out KIT.img      the line-out session (XAUD)
    mkauto.py --audio --folder DIR
    mkauto.py --xport --base BASE.img --out KIT.img      the undecoded-port session (XPORT)
    mkauto.py --xport --folder DIR
    mkauto.py --unified --base BASE.img --out KIT.img    the unified session (XUNI)
    mkauto.py --unified --folder DIR
    mkauto.py --xuni2 --base BASE.img --out KIT.img      the XUNI follow-up (XUNI2)
    mkauto.py --xuni2 --folder DIR
    mkauto.py --irace --base BASE.img --out KIT.img      the interrupt race session (IRACE)
    mkauto.py --irace --folder DIR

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

--audio builds XAUD instead, the line-out session (XE10B.COM, tools/hwprobe/xe10t/sec_audl.inc;
the run sheet is tools/hwprobe/xe10t/README.md "XE10B.COM"): the same state machine in A:\\XAUD,
every step recorded but PRESC, the first two steps the first touch after a power-on and after a
software reboot, and one prompt (lower the recorder gain) before the last step.

--xport builds XPORT instead (XE10P.COM, tools/hwprobe/xe10t/sec_xport.inc; the run sheet is
tools/hwprobe/xe10t/README.md "XE10P.COM"): the same state machine in A:\\XPORT, one port family
per boot, no prompt, nothing to set up.

--unified builds XUNI instead (the run sheet is tools/hwprobe/xe10t/README.md "The unified session
(XUNI)"): the same state machine in A:\\XUNI. An attended start (the boot-sector probe's floppy,
bootprb/bootprb.s, and one power cycle; the typematic rows with a key held), the second line-out
session (XE10E.COM, xe10t/sec_aude.inc), then silent re-measures (XE10P /XPIDE, XE10F /XPBANK
/IDEKI, PROBE2 /MEMRW, RISKY /461, XE10L /GDCM, PCMOVF twice, PCMOVF /S) and an optional last step in
SETUP's 640K floppy mode (XE10T /FDC2 /M640).

--xuni2 builds XUNI2, XUNI's follow-up for the two rows it left inconclusive (the run sheet is
tools/hwprobe/xe10t/README.md "XUNI2"): XE10G /KBDR (paced reads, resends) with the A key held,
then the optional 640K step with XE10G /M640 (the 0xCC reset first). A run on the core takes
--only KBDR,M640 with the core's Floppy mode set to 640K.

--irace builds IRACE (XE10R.COM, tools/hwprobe/xe10t/sec_irace.inc; the run sheet is
tools/hwprobe/xe10t/README.md "XE10R.COM"): XE10R /IRACE twice, one boot each, no prompt, nothing to
set up; each run about a minute.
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
    # sectors of the boot CF (todo/storage/xe10n-idek.md); it runs only attended until that is
    # understood. /IDEKI is its read-only interrupt rows (no write command, no device setting
    # changed)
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


XB = 'XE10B.COM'

GAIN = '''ECHO.
ECHO ****************************************************************
ECHO   HEADROOM: TURN THE RECORDER'S INPUT GAIN DOWN BY ABOUT 12 dB
ECHO   (keep it recording; on a meter the PCM-alone tone of the next
ECHO   step should peak near -16 dBFS). Then press a key. The last
ECHO   step plays tones up to about 6 dB louder than any before it.
ECHO ****************************************************************
PAUSE
'''

# the line-out session (--audio): marker ids 30-36 (XAUTO uses 10-12 and 20-23)
AUDIO_STEPS = [
    ('FRESH1', 'first touch after power-on: PCM with no 0xA466 write, SSG with no register-7 write (about 25 s)',
     run('XE10B /FRESH /MARK=30 /LEAVE', 'FRESH1.TXT', XK), 'audio'),
    ('FRESH2', 'the same after the software reboot (0xF0), which FRESH1 left at 0xA466 A8 and register 7 38',
     run('XE10B /FRESH /MARK=31', 'FRESH2.TXT', XK), 'audio'),
    ('SSGLAW', 'SSG fixed volumes 15..0 on channel A, channels B and C at 15 (about 75 s)',
     run('XE10B /SSGLAW /MARK=32', 'SSGLAW.TXT', XK), 'audio'),
    ('A460', '0xA460 = 02 and 03 (read back) while FM, SSG and PCM play (about 30 s)',
     run('XE10B /A460 /MARK=33', 'A460.TXT', XK), 'audio'),
    ('HF', 'FM, SSG and PCM 1-20 kHz; PCM images at rate indexes 4-7 (about 95 s)',
     run('XE10B /HF /MARK=34', 'HF.TXT', XK), 'audio'),
    ('PRESC', 'Timer A period after 0x2D/0x2E/0x2F, silent', run('XE10B /PRESC', 'PRESC.TXT', XK), ''),
    ('HEADRM1', 'the analog sum at the session gain: PCM + 1/2/4/6 FM + SSG (about 45 s; may clip the recorder)',
     run('XE10B /HEADRM /MARK=35', 'HEADRM1.TXT', XK), 'audio'),
    ('HEADRM2', 'the same with the recorder gain lowered (one prompt first; about 45 s)',
     GAIN + run('XE10B /HEADRM /MARK=36', 'HEADRM2.TXT', XK), 'audio'),
]
AUDIO_COMS = {'XE10B.COM': 'xe10t/xe10b.com', 'RBOOT.COM': 'rboot/rboot.com', 'STAMP.COM': 'stamp/stamp.com'}

# the undecoded-port session (--xport): one family per boot, the documented registers before the
# index sweeps, so a sweep that hangs costs only itself
XPORT_STEPS = [
    ('XP45F', '0x045F (the OUT 5Fh wait setting) read as found', run('XE10P /XP45F', 'XP45F.TXT', XK), ''),
    ('XP63E', '0x063E read as found', run('XE10P /XP63E', 'XP63E.TXT', XK), ''),
    ('XPIDE', '0x00F1 then 0x00F0 twice (IDE port presence), 0x0430, 0x0435', run('XE10P /XPIDE', 'XPIDE.TXT', XK), ''),
    ('XPMB', 'motherboard configurator 0x0411/0x0413, the documented indexes', run('XE10P /XPMB', 'XPMB.TXT', XK), ''),
    ('XPCB', 'C-bus control 0x0B00/0x0B02, the documented indexes', run('XE10P /XPCB', 'XPCB.TXT', XK), ''),
    ('XPMBS', '0x0413 indexes 01-FF, one read each', run('XE10P /XPMBS', 'XPMBS.TXT', XK), ''),
    ('XPCBS', '0x0B02 indexes 0000-00FF, one read each', run('XE10P /XPCBS', 'XPCBS.TXT', XK), ''),
]
XPORT_COMS = {'XE10P.COM': 'xe10t/xe10p.com', 'RBOOT.COM': 'rboot/rboot.com', 'STAMP.COM': 'stamp/stamp.com'}

# the unified session (--unified). Prompts that need the owner come first (the floppy and the power
# cycle, the held key), then the recorded steps (markers 40-44), then the silent re-measures, then
# the optional 640K step. A step body may hold {EID}: its own end stamp, for a body that never
# reaches the reboot (it waits for a power cycle).
BPPREP = """ECHO.
ECHO ****************************************************************
ECHO   PUT A 2HD FLOPPY YOU DO NOT NEED INTO DRIVE 1 (IT WILL BE ERASED,
ECHO   WRITE-PROTECT TAB OPEN), THEN PRESS A KEY.
ECHO ****************************************************************
PAUSE
FDWRITE BOOTPRB.FDW 1 /Y > BPPREP.TXT
FIND "END:FDWRITE" BPPREP.TXT > NUL
IF NOT ERRORLEVEL 1 GOTO BPOK
ECHO BPPREP.TXT INCOMPLETE>> RUNLOG.TXT
ECHO no floppy > NOBP.FLG
ECHO.
ECHO ****************************************************************
ECHO   THE FLOPPY COULD NOT BE WRITTEN. TAKE IT OUT OF DRIVE 1, THEN
ECHO   PRESS A KEY. The boot-sector steps will be skipped.
ECHO ****************************************************************
PAUSE
GOTO BPEND
:BPOK
ECHO BPPREP.TXT ok>> RUNLOG.TXT
STAMP {EID}
:BPLOOP
ECHO.
ECHO ****************************************************************
ECHO   LEAVE THE FLOPPY IN DRIVE 1. SWITCH THE MACHINE OFF, WAIT 10
ECHO   SECONDS, SWITCH IT ON. (Not a key: a real power cycle.)
ECHO   The first line of the screen then shows XBP 01: and 16 numbers
ECHO   for about 3 seconds; a photo of it is welcome but not needed.
ECHO ****************************************************************
PAUSE
GOTO BPLOOP
:BPEND
"""
BPOUT = """ECHO.
ECHO ****************************************************************
ECHO   TAKE THE FLOPPY OUT OF DRIVE 1 NOW, THEN PRESS A KEY.
ECHO ****************************************************************
PAUSE
"""
AUDGO = """ECHO.
ECHO ****************************************************************
ECHO   RECORDING: connect the -86 board's LINE OUT to the recorder and
ECHO   START RECORDING NOW (settings: README.TXT). Then press a key.
ECHO   The next five steps play sound; leave the recorder running
ECHO   through their reboots until the screen says to stop.
ECHO ****************************************************************
PAUSE
"""
AUDSTOP = """ECHO.
ECHO ****************************************************************
ECHO   THE SOUND STEPS ARE DONE: STOP THE RECORDER. Then press a key;
ECHO   the rest runs by itself (about 9 minutes).
ECHO ****************************************************************
PAUSE
"""
OPT640 = """STAMP {EID}
:OPLOOP
ECHO.
ECHO ****************************************************************
ECHO   XUNI IS DONE EXCEPT ONE OPTIONAL STEP. To stop here: power off.
ECHO   To run it (about 1 minute): put the floppy back in drive 1,
ECHO   power off, hold HELP while powering on, set SETUP's floppy disk
ECHO   mode to 640K, save and let the machine boot. Afterwards set the
ECHO   mode back the same way (the screen will say so).
ECHO ****************************************************************
PAUSE
GOTO OPLOOP
"""
BACK1M = """ECHO.
ECHO ****************************************************************
ECHO   SET SETUP'S FLOPPY DISK MODE BACK as it was (HELP at power-on),
ECHO   and take the floppy out. Then power off.
ECHO ****************************************************************
PAUSE
"""
BPSKIP = "IF EXIST NOBP.FLG GOTO SKIP\n"


def bp(cmd: str, out: str) -> str:
    return BPSKIP + run(cmd, out, XK) + ':SKIP\n'


UNI_STEPS = [
    ('BPPREP', 'the boot-sector probe floppy (insert, written), then a POWER CYCLE with it in', BPPREP, 'floppy'),
    ('BPCOLD', 'the boot-sector probe after the power-on (its stash)', bp('XE10F /BOOTRD', 'BOOTC.TXT'), 'floppy'),
    ('BPWARM', 'the boot-sector probe after a software reboot; then the floppy comes out',
     bp('XE10F /BOOTRD', 'BOOTW.TXT') + BPOUT, 'floppy'),
    ('KBDR', 'the typematic parameter 0x9C with the A key held (9 prompts, about 2 minutes)',
     run('XE10F /KBDR', 'KBDR.TXT', XK), 'key'),
    ('ONSET', 'start the recorder; the PCM start against an FM key-on, 44.1 and 4.13 kHz (about 10 s)',
     AUDGO + run('XE10E /ONSET /MARK=40', 'ONSET.TXT', XK), 'audio'),
    ('PSTOP', 'a DC PCM stream stopped, muted and starved (about 25 s)', run('XE10E /PSTOP /MARK=41', 'PSTOP.TXT', XK), 'audio'),
    ('VSTEP', '0xA466 select 101 and 000 stepped under a tone (about 12 s)', run('XE10E /VSTEP /MARK=42', 'VSTEP.TXT', XK), 'audio'),
    ('HF1', 'the PCM at 33.075 kHz; FM, SSG and PCM at 2-8 kHz (about 45 s)', run('XE10E /HF1 /MARK=43', 'HF1.TXT', XK), 'audio'),
    ('LF', 'FM at 2-100 Hz, SSG and PCM DC steps (about 45 s); then stop the recorder',
     run('XE10E /LF /MARK=44', 'LF.TXT', XK) + AUDSTOP, 'audio'),
    ('XPIDE', '0x00F1/0x00F0 and 0x0430/0x0435 again (XE10P /XPIDE)', run('XE10P /XPIDE', 'XPIDE.TXT', XK), ''),
    ('XPBANK', '0x0430/0x0435 against the IDE bank select 0x0432', run('XE10F /XPBANK', 'XPBANK.TXT', XK), ''),
    ('XPMBPH', '0x0413 index 00: does a 0x0411 index write restart its sequence', run('XE10F /XPMBPH', 'XPMBPH.TXT', XK), ''),
    ('IDEKI', 'ATA INTRQ by command, EXECUTE DEVICE DIAGNOSTIC added; read-only on the CF',
     run('XE10F /IDEKI', 'IDEKI.TXT', XK), ''),
    ('MEMRW', '0x0530/0x0531 at 23 indexes, read-only (PROBE2 /MEMRW)',
     redir('PROBE2 /MEMRW', 'MEMRW.TXT', 'END:MEMRW'), ''),
    ('R461', 'the 0x0461 window read-back (RISKY /461)', run('RISKY /461', 'R461.TXT', 'END:RISKY'), ''),
    ('GDCM', 'GRCG TCR, GDC LPEN and command timing again (XE10L /GDCM)', run('XE10L /GDCM', 'GDCM.TXT', XK), ''),
    ('PCMOVF1', 'the 86-PCM FIFO past full and IRQX, silent (about 100 s)', redir('PCMOVF', 'PCMOVF1.TXT', 'PCMOVF DONE'), ''),
    ('PCMOVF2', 'the same again (more IRQX empty-start trials)', redir('PCMOVF', 'PCMOVF2.TXT', 'PCMOVF DONE'), ''),
    ('PCMST', 'the 86-PCM status read lag (LATG) and what clears bit 5 (B5), silent (about 40 s)',
     redir('PCMOVF /S', 'PCMST.TXT', 'PCMOVF DONE'), ''),
    ('OPT640', 'the optional step: SETUP floppy mode 640K (instructions on screen)', OPT640, ''),
    ('FDC2M', 'port 0xCC bit 4 with the motor on and off in the 640K mode (XE10T /FDC2 /M640)',
     run('XE10T /FDC2 /M640', 'FDC2M.TXT', XK) + BACK1M, 'floppy'),
]
XUNI2_STEPS = [
    ('KBDR', 'the typematic parameter 0x9C, paced, with the A key held (9 prompts, about 2 minutes)',
     run('XE10G /KBDR', 'KBDR.TXT', XK), 'key'),
    ('OPT640', 'the optional step: SETUP floppy mode 640K, a floppy in drive 1 (instructions on screen)',
     OPT640.replace('XUNI IS DONE', 'XUNI2 IS DONE').replace(
         'put the floppy back in drive 1,', 'put a floppy in drive 1,'), ''),
    ('M640', 'SENSE DRIVE STATUS and port 0xCC in the 640K mode, after the 0xCC reset (XE10G /M640)',
     run('XE10G /M640', 'M640.TXT', XK) + BACK1M, ''),
]
IRACE_STEPS = [
    ('IRACE1', 'a request withdrawn or masked as the CPU takes it, IF=1: IDE IRQ9, keyboard IR1 (about 1 minute)',
     run('XE10R /IRACE', 'IRACE1.TXT', XK), ''),
    ('IRACE2', 'the same again on a fresh boot (a second sample)', run('XE10R /IRACE', 'IRACE2.TXT', XK), ''),
]
IRACE_COMS = {'XE10R.COM': 'xe10t/xe10r.com', 'RBOOT.COM': 'rboot/rboot.com', 'STAMP.COM': 'stamp/stamp.com'}
XUNI2_COMS = {'XE10G.COM': 'xe10t/xe10g.com', 'RBOOT.COM': 'rboot/rboot.com', 'STAMP.COM': 'stamp/stamp.com'}
UNI_COMS = {'XE10E.COM': 'xe10t/xe10e.com', 'XE10F.COM': 'xe10t/xe10f.com', 'XE10P.COM': 'xe10t/xe10p.com',
            'XE10L.COM': 'xe10t/xe10l.com', 'XE10T.COM': 'xe10t/xe10t.com', 'PROBE2.COM': 'probe2/probe2.com',
            'RISKY.COM': 'risky/risky.com', 'PCMOVF.COM': 'pcm86ovf/pcmovf.com', 'FDWRITE.COM': 'fdwrite/fdwrite.com',
            'RBOOT.COM': 'rboot/rboot.com', 'STAMP.COM': 'stamp/stamp.com'}


def step_bat(i: int, sid: str, title: str, body: str) -> str:
    n = len(STEPS)
    return (f'@ECHO OFF\nREM step {i}: {sid} {title}\nCD \\{KD}\nECHO.\n'
            f'ECHO {KD} STEP {i} of {n}: {title}\n' + body.replace('{EID}', f'E{i:02d}')
            + f'STAMP E{i:02d}\nRBOOT /Y\n')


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
          f'ECHO   {KD} FINISHED. Every result is in A:\\{KD}. Power off.\n'
          'ECHO ****************************************************************\n:END\n')
    return t


CONFIG = 'FILES=20\nBUFFERS=8\nSHELL=A:\\COMMAND.COM A:\\ /P\n'

def autoexec() -> str:
    return f'''@ECHO OFF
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


def readme_audio() -> str:
    rows = '\n'.join(f'  {i:2d}  {sid:<7} {title}' + ('' if needs else '  [silent]')
                     for i, (sid, title, _, needs) in enumerate(STEPS, 1))
    return f'''XAUD: the line-out session (one recording)
==========================================

BEFORE POWER-ON: the -86 board whose LINE OUT is recorded is the
installed one; note which (B1 or B2) in the WAV's name. Plain DOS, no
sound driver (this card's CONFIG.SYS and AUTOEXEC.BAT).

RECORDER: the board's LINE OUT (not headphones), stereo WAV, 48 kHz
(96 kHz if offered; not 44.1), 24-bit (16-bit is fine), no automatic
gain, limiter, noise reduction or normalising; the input gain of the
PCMVOL recordings (a full-scale PCM tone peaks between -6 and -2 dBFS).
Start recording, THEN switch the machine on (step 1 must be the first
thing after a power-on). Leave it running through every reboot.

ONE PROMPT: before the last step the screen asks you to turn the input
gain DOWN by about 12 dB and press a key. After that step the screen
says XAUD FINISHED: stop the recorder and power off.

IF THE MACHINE FREEZES: switch it off, wait 5 seconds, switch it on. The
kit skips the step that froze (RUNLOG.TXT records it).

TO RUN AGAIN FROM THE START: DEL A:\\XAUD\\S*.FLG and DEL A:\\XAUD\\DONE.FLG
(step 1 then is not a first touch unless the machine was powered off).

STEPS
{rows}

AFTERWARDS: bring back the whole A:\\XAUD folder and the WAV.
'''


def readme_xport() -> str:
    rows = '\n'.join(f'  {i:2d}  {sid:<6} {title}' for i, (sid, title, _, _) in enumerate(STEPS, 1))
    return f'''XPORT: port families the core does not decode (read as found)
===============================================================

Nothing to set up: plain DOS, no drivers (this card's CONFIG.SYS and
AUTOEXEC.BAT), drive 1 empty. Boot the card from power-off and leave
the machine. Each step runs on its own boot and ends with a software
reboot; the whole run takes about five minutes. When every step is done
the screen says XPORT FINISHED and A:\\XPORT\\DONE.FLG exists.

Nothing is written to a disk but the result files in A:\\XPORT. The
probe reads ports; the only writes are index selects (each put back as
found) and one documented flip-flop reset (0x00F1).

IF THE MACHINE FREEZES: switch it off, wait 5 seconds, switch it on. The
kit skips the step that froze and carries on (RUNLOG.TXT records it).

TO RUN AGAIN FROM THE START: DEL A:\\XPORT\\S*.FLG and DEL A:\\XPORT\\DONE.FLG

STEPS
{rows}

AFTERWARDS: bring back the whole A:\\XPORT folder.
'''


def readme_xuni2() -> str:
    rows = '\n'.join(f'  {i:2d}  {sid:<7} {title}' + (f'  [{needs}]' if needs else '')
                     for i, (sid, title, _, needs) in enumerate(STEPS, 1))
    return f'''XUNI2: the XUNI follow-up (two rows)
===================================

Plain DOS, no drivers (this card's CONFIG.SYS and AUTOEXEC.BAT). Drive 1
EMPTY at the first power-on. Nothing is recorded.

STEP 1 asks nine times for the A key to be held about 3 seconds; it
says when to let go. Hold only that one key.

THE LAST STEPS are optional (the 640K floppy mode, set in SETUP with
HELP held at power-on, any floppy in drive 1, drive 2 empty); the screen
explains. Power
off to skip them.

IF THE MACHINE FREEZES: switch it off, wait 5 seconds, switch it on. The
kit skips the step that froze (RUNLOG.TXT records it).

TO RUN AGAIN FROM THE START: DEL A:\\XUNI2\\S*.FLG and DEL A:\\XUNI2\\DONE.FLG

STEPS
{rows}

AFTERWARDS: bring back the whole A:\\XUNI2 folder.
'''


def readme_irace() -> str:
    rows = '\n'.join(f'  {i:2d}  {sid:<7} {title}' for i, (sid, title, _, _) in enumerate(STEPS, 1))
    return f'''IRACE: interrupt requests that go away as the CPU takes them
============================================================

Nothing to set up: plain DOS, no drivers (this card's CONFIG.SYS and
AUTOEXEC.BAT), drive 1 empty. Boot the card from power-off and leave
the machine. PRESS NO KEY while it runs: the probe talks to the
keyboard itself (ID and mode queries) and a key press spoils its
counts. Each step runs on its own boot and ends with a software
reboot; the whole run takes about three minutes. When every step is
done the screen says IRACE FINISHED and A:\\IRACE\\DONE.FLG exists.

Nothing is written to a disk but the result files in A:\\IRACE. The
CF card only answers IDENTIFY DEVICE (read-only).

IF THE MACHINE FREEZES: switch it off, wait 5 seconds, switch it on. The
kit skips the step that froze (RUNLOG.TXT records it).

TO RUN AGAIN FROM THE START: DEL A:\\IRACE\\S*.FLG and DEL A:\\IRACE\\DONE.FLG

STEPS
{rows}

AFTERWARDS: bring back the whole A:\\IRACE folder.
'''


def readme_unified() -> str:
    rows = '\n'.join(f'  {i:2d}  {sid:<7} {title}' + (f'  [{needs}]' if needs else '')
                     for i, (sid, title, _, needs) in enumerate(STEPS, 1))
    return f'''XUNI: the unified Xe10 session
==============================

YOU NEED: a 2HD floppy you do not need (it is erased), the line-out
recorder, about 10 minutes at the machine for steps 1-9, then about
9 minutes unattended. Plain DOS, no drivers (this card's CONFIG.SYS and
AUTOEXEC.BAT). Drive 1 EMPTY at the first power-on.

STEP 1 asks for the floppy, writes it, and then asks for a POWER CYCLE
with the floppy left in (switch off, wait 10 s, switch on). Step 3
asks for the floppy to come out again.

STEP 4 asks nine times for the A key to be held about 3 seconds; it
says when to let go. Hold only that one key.

STEP 5 asks for the recorder to be started. RECORDER: the -86 board's
LINE OUT (not headphones), stereo WAV, 48 kHz (96 kHz if offered; not
44.1), 24-bit (16-bit is fine), no automatic gain, limiter, noise
reduction or normalising; the input gain of the XAUD recording (a
full-scale PCM tone peaks between -6 and -2 dBFS). Step 9 says when to
stop it.

THE LAST STEPS are optional (the 640K floppy mode, set in SETUP with
HELP held at power-on); the screen explains. Power off to skip them.

IF THE MACHINE FREEZES: switch it off, wait 5 seconds, switch it on. The
kit skips the step that froze (RUNLOG.TXT records it).

TO RUN AGAIN FROM THE START: DEL A:\\XUNI\\S*.FLG, DEL A:\\XUNI\\DONE.FLG and
DEL A:\\XUNI\\NOBP.FLG

STEPS
{rows}

AFTERWARDS: bring back the whole A:\\XUNI folder, the WAV, and any photo
of the XBP line.
'''


def crlf(t: str) -> bytes:
    return t.replace('\r\n', '\n').replace('\n', '\r\n').encode('ascii')


def sh(*a, **k):
    subprocess.run(a, check=True, **k)


def folder(dst: str) -> None:
    if KD in ('XAUD', 'XPORT', 'XUNI', 'XUNI2', 'IRACE'):
        COMS.clear()
        COMS.update({'XAUD': AUDIO_COMS, 'XPORT': XPORT_COMS, 'XUNI': UNI_COMS, 'XUNI2': XUNI2_COMS,
                     'IRACE': IRACE_COMS}[KD])
    sh('make', '-C', HW, *COMS.values(), *(['bootprb/bootprb.bin'] if KD == 'XUNI' else []))
    os.makedirs(dst, exist_ok=True)
    for dosname, src in COMS.items():
        shutil.copyfile(os.path.join(HW, src), os.path.join(dst, dosname))
    files = {f'B{i:02d}.BAT': step_bat(i, sid, title, body) for i, (sid, title, body, _) in enumerate(STEPS, 1)}
    if KD == 'XAUTO':
        mkscratch.build(os.path.join(dst, 'SCRATCH.FDW'))
    if KD == 'XUNI':
        sys.path.insert(0, os.path.join(HW, 'bootprb'))
        import mkbootprb  # noqa: E402
        mkbootprb.build(os.path.join(dst, 'BOOTPRB.FDW'))
    files['RUN.BAT'] = run_bat()
    files['README.TXT'] = {'XAUD': readme_audio, 'XPORT': readme_xport,
                           'XUNI': readme_unified, 'XUNI2': readme_xuni2,
                           'IRACE': readme_irace}.get(KD, readme)()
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
    ap.add_argument('--audio', action='store_true', help='the line-out session kit (XAUD) instead of XAUTO')
    ap.add_argument('--xport', action='store_true', help='the undecoded-port kit (XPORT) instead of XAUTO')
    ap.add_argument('--unified', action='store_true', help='the unified session (XUNI) instead of XAUTO')
    ap.add_argument('--xuni2', action='store_true', help='the XUNI follow-up (XUNI2) instead of XAUTO')
    ap.add_argument('--irace', action='store_true', help='the interrupt race session (IRACE) instead of XAUTO')
    ap.add_argument('--core', action='store_true',
                    help='with --unified: FDWRITE /NF (the core cannot FORMAT a D88; mount BOOTPRB.D88 in FDD1)')
    a = ap.parse_args()
    global KD
    if a.audio + a.xport + a.unified + a.xuni2 + a.irace > 1:
        ap.error('one of --audio, --xport, --unified, --xuni2, --irace')
    if a.irace:
        KD = 'IRACE'
        STEPS[:] = IRACE_STEPS
    if a.xuni2:
        KD = 'XUNI2'
        STEPS[:] = XUNI2_STEPS
    if a.unified:
        KD = 'XUNI'
        STEPS[:] = UNI_STEPS
        if a.core:
            STEPS[0] = (STEPS[0][0], STEPS[0][1],
                        STEPS[0][2].replace('FDWRITE BOOTPRB.FDW 1 /Y', 'FDWRITE BOOTPRB.FDW 1 /Y /NF'), STEPS[0][3])
    if a.audio:
        KD = 'XAUD'
        STEPS[:] = AUDIO_STEPS
    if a.xport:
        KD = 'XPORT'
        STEPS[:] = XPORT_STEPS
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
    open(os.path.join(work, 'AUTOEXEC.BAT'), 'wb').write(crlf(autoexec()))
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
