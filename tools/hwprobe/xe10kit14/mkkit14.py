#!/usr/bin/env python3
"""mkkit14.py - build kit 14: the next open Xe10 questions one unattended CF session can answer.

    mkkit14.py --base BASE.img --out KIT.img [--only ID,ID] [--work DIR]
    mkkit14.py --folder DIR [--only ID,ID]       only the KIT14 folder (beside a DOS of your own)
    mkkit14.py --dry [--hang ID]                 run the AUTOEXEC/RUN.BAT logic in a batch simulator
    mkkit14.py --report DIR                      a returned KIT14 folder: steps, identities, restores
    mkkit14.py --import DIR [--core-build TAG]   copy its captures into docs/probes as KIT14-XE10-*.TXT
                                                 (with --core-build, docs/probes/core/KIT14-CORE-TAG-*.TXT)
    mkkit14.py --steps                           the step table with times
    mkkit14.py --selftest

The machinery is kit 13's (tools/hwprobe/xe10kit13/mkkit13.py, imported: the raw image with the DOS
partition at byte 69632, the per-step Snn.FLG flags written before each step, STAMP Enn and RBOOT /Y after
it, DONE.FLG, RUNLOG.TXT with `HUNG?` for a step a power cycle skipped, and the importer that keeps font-ROM
rows only as CGSUM/CGXSUM summaries). This file holds kit 14's steps and binaries. The image holds NEC's DOS
from the base image, so it is NEVER committed. The run sheet is tools/hwprobe/xe10kit14/README.md.

ORDER: the read-only steps, then the steps that write and put back, then the risky ones, each in its own
boot: the GDC RESET, the 31 kHz clock writes, the ATA diagnostic on the boot card and the I/O port census.
CFG1 repeats CFG0 after them (the kit-level restore check). Kit 13's tail then runs again, OPNAXT /G,
/OPNIRQ and RSTDTR, and /EGCH is the last step: kit 13 froze in its 0x04A2 rows after that tail
(docs/dev/pc9821-port-status.md, the EGC file reads), and a freeze there loses nothing else.
"""
from __future__ import annotations

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), 'xe10kit13'))
import mkkit13 as k  # noqa: E402

k.KN, k.KD, k.KT = 14, 'KIT14', 'KIT 14'

k.COMS.clear()
k.COMS.update({
    'XE10CFG.COM': 'xe10cfg/xe10cfg.com',
    'XE10C.COM': 'xe10t/xe10c.com',
    'XE10I.COM': 'xe10t/xe10i.com',
    'XE10D.COM': 'xe10t/xe10d.com',
    'XE10O.COM': 'xe10t/xe10o.com',
    'XE10J.COM': 'xe10t/xe10j.com',
    'XE10K.COM': 'xe10t/xe10k.com',
    'XE10Q.COM': 'xe10t/xe10q.com',
    'IOPROBE.COM': 'ioprobe/ioprobe.com',
    'OPNAXT.COM': 'opnax/opnaxt.com',
    'RSTDTR.COM': 'rstdtr/rstdtr.com',
    'RBOOT.COM': 'rboot/rboot.com',
    'STAMP.COM': 'stamp/stamp.com',
})

run, redir, CFG = k.run, k.redir, k.CFG

# (id, title, body, minutes, phase, todo items, what it may leave changed)
# phase: R read-only, W writes and puts back, L risky or last
STEPS = [
    # ---- R: read-only
    ('CFG0', 'the configuration as the first boot finds it (XE10CFG)',
     redir('XE10CFG', 'CFG0.TXT', CFG), 0.5, 'R', 'the kit-level snapshot', 'nothing'),
    ('DMAMS', '0xF4 and 0x7FDB read, nothing written (XE10I /DMAMS)',
     run('XE10I /DMAMS', 'DMAMS.TXT'), 0.3, 'R', 'osd-machine-settings (step 1)', 'nothing'),
    # ---- W: writes, each put back (RESTORE lines) or harmless (VRAM contents)
    ('VCODE', 'code run from the graphics windows (XE10J /VCODE)',
     run('XE10J /VCODE', 'VCODE.TXT'), 0.3, 'W', 'vram-code',
     'nothing (planes, banks, GRCG, page, colour mode and cursor put back)'),
    ('IRACE5', 'a request masked or withdrawn as the CPU takes it: MKS WDM CTM MKM NIL (XE10C /IRACE5)',
     run('XE10C /IRACE5', 'IRACE5.TXT'), 2.0, 'W', 'intr-fall-delay', 'nothing (IMR and vectors put back)'),
    ('PITY', 'PIT count 1: modes 3 and 2 with read-back status, IRR over 100 ms (XE10C /PITY)',
     run('XE10C /PITY', 'PITY.TXT'), 0.3, 'W', 'pit-mode3-count-1', 'nothing (PIT reloaded, IMR put back)'),
    ('CALC', 'IRQ15 with 0x128 bit 7 clear: the k=C leg and the d=0 k=D rows (XE10C /CALC)',
     run('XE10C /CALC', 'CALC.TXT'), 0.5, 'W', 'irq15-line-masked', 'nothing (0x128 and IMR put back)'),
    ('VSYNC3', 'IR2 masked: a 0x64 write on a latched request, the fall, the first arm (XE10C /VSYNC3)',
     run('XE10C /VSYNC3', 'VSYNC3.TXT'), 0.3, 'W', 'vsync-irq2 (step 3)', 'nothing (IMR and vector put back)'),
    ('MPU3', 'MPU-PC98 clock-to-host: start delay and the idle sweep (XE10C /MPU3; SKIP without the card)',
     run('XE10C /MPU3', 'MPU3.TXT'), 0.7, 'W', 'mpu-clock-to-host', 'the MPU reset (UART off)'),
    ('WIO', 'word I/O at byte ports: 0x20-0x23 with banks 05, bits 11:10, 0x35 bits 0-2, 0xD0 (XE10I /WIO)',
     run('XE10I /WIO', 'WIO.TXT'), 0.3, 'W', 'word-io-byte-ports', 'nothing (banks and port C bits put back)'),
    ('DMABK', 'the DMA bank ports read back after markers (XE10I /DMABK)',
     run('XE10I /DMABK', 'DMABK.TXT'), 0.3, 'W', 'dma-bank-ports (read side)',
     'the banks as read (the upper nibble cannot be read)'),
    ('PEGCB', 'PEGC bank B bit 5: 0xE0006 and 0xE0004 <- 20 21 3F FF 80 01 read back (XE10I /PEGCB)',
     run('XE10I /PEGCB', 'PEGCB.TXT'), 0.3, 'W', 'pegc-bank-b-bit5', 'nothing (banks and colour mode put back)'),
    ('TFREP', 'TF single-step across REP MOVSB, STOSB, REPE CMPSB, and CX = 0 (XE10I /TFREP)',
     run('XE10I /TFREP', 'TFREP.TXT'), 0.3, 'W', 'tf-step-rep', 'nothing (INT 1 vector put back)'),
    ('CALS2', 'uPD4990A TIME SET folds from a fixed valid time (XE10I /CALS2)',
     run('XE10I /CALS2', 'CALS2.TXT'), 2.3, 'W', 'upd4990a-time-set', 'the clock: the as-found time plus the run'),
    ('PCLR', '0x4AA writes and pattern plane 0 (XE10D /PCLR)',
     run('XE10D /PCLR', 'PCLR.TXT'), 0.3, 'W', 'xauto-split-steps (b)', 'GVRAM contents; EGC off'),
    ('PPRSB', 'the PPRS clear by BG value and by 0x4A2 bits 14:13 (XE10D /PPRSB)',
     run('XE10D /PPRSB', 'PPRSB.TXT'), 0.3, 'W', 'xauto-split-steps (b)', 'GVRAM contents; EGC off'),
    ('SHRA', 'does a 0x4A4 write re-arm the EGC shifter (XE10D /SHRA)',
     run('XE10D /SHRA', 'SHRA.TXT'), 0.3, 'W', 'egc-shifter-np2kai (adjacent)', 'GVRAM contents; EGC off'),
    ('EROUT', 'EGC store routing against 0x7C and the 0x6A order (XE10D /EROUT)',
     run('XE10D /EROUT', 'EROUT.TXT'), 0.3, 'W', 'grcg-tcr-read leftovers (EGC routing)', 'GVRAM contents; EGC off'),
    ('PWD', 'a byte store under ope 1200 and the store times (XE10D /PWD)',
     run('XE10D /PWD', 'PWD.TXT'), 0.4, 'W', 'egc-byte-ope-1200', 'GVRAM contents; EGC off'),
    ('ESHFT', 'EGC shifter: word feed at srcbit 8-15, descending, byte feed (XE10D /ESHFT)',
     run('XE10D /ESHFT', 'ESHFT.TXT'), 0.3, 'W', 'egc-shifter-np2kai (step 2)', 'GVRAM contents; EGC off'),
    ('PLNORD', 'the plain W1 and D0 stores in four orders, six passes (XE10D /PLNORD)',
     run('XE10D /PLNORD', 'PLNORD.TXT'), 0.8, 'W', 'gvram-store-period (b)', 'GVRAM contents'),
    ('PLNW1', 'the plain W1 row alone in a fresh boot (XE10D /PLNORD /W1ONLY)',
     run('XE10D /PLNORD /W1ONLY', 'PLNW1.TXT'), 0.3, 'W', 'gvram-store-period (b)', 'GVRAM contents'),
    ('PLND0', 'the plain D0 row alone in a fresh boot (XE10D /PLNORD /D0ONLY)',
     run('XE10D /PLNORD /D0ONLY', 'PLND0.TXT'), 0.3, 'W', 'gvram-store-period (b)', 'GVRAM contents'),
    ('PKAB3', 'the PEGC store A/B three times in one boot, a STAMP after each (XE10K /PKAB /AB)',
     run('XE10K /PKAB /AB', 'PKAB1.TXT') + 'STAMP P1\n' + run('XE10K /PKAB /AB', 'PKAB2.TXT') + 'STAMP P2\n' +
     run('XE10K /PKAB /AB', 'PKAB3.TXT') + 'STAMP P3\n', 6.0, 'W', 'gvram-store-period (d)',
     'PEGC memory scribbled; the display mode put back'),
    ('PKAB2M', 'the PEGC store A/B two minutes after boot (XE10D /W2M, XE10K /PKAB /AB)',
     run('XE10D /W2M', 'W2M.TXT') + run('XE10K /PKAB /AB', 'PKAB2M.TXT') + 'STAMP P4\n', 4.3, 'W',
     'gvram-store-period (d)', 'PEGC memory scribbled; the display mode put back'),
    ('GGRCG', 'GDC draws through the GRCG, 16 colours (XE10O /GGRCG)',
     run('XE10O /GGRCG', 'GGRCG.TXT'), 0.3, 'W', 'GDC draws through the GRCG (no todo item)',
     'GVRAM put back; GRCG and EGC off, the EGC registers at their defaults'),
    ('CSRWG', 'GDC CSRW byte 2 bit 3: WG and EAD bit 19 (XE10O /CSRWG)',
     run('XE10O /CSRWG', 'CSRWG.TXT'), 0.3, 'W', 'gdc-csrw-wg', 'GVRAM contents; the cursor put back'),
    ('FIGST', 'the GDC figure start: DRAWING changes and the first dot (XE10O /FIGST)',
     run('XE10O /FIGST', 'FIGST.TXT'), 0.3, 'W', 'gdc-figure-start', 'GVRAM contents'),
    ('RDAT', 'uPD7220 RDAT after FIGS by direction and count (XE10O /RDAT)',
     run('XE10O /RDAT', 'RDAT.TXT'), 0.4, 'W', 'upd7220-dropped-commands (a)', 'GVRAM contents'),
    ('VECTE', 'VECTE with the T bit and several type bits (XE10O /VECTE)',
     run('XE10O /VECTE', 'VECTE.TXT'), 0.3, 'W', 'upd7220-dropped-commands (d)', 'GVRAM contents'),
    ('PLNE', 'plane E in 8 colours and at E000 (XE10O /PLNE)',
     run('XE10O /PLNE', 'PLNE.TXT'), 0.3, 'W', 'grcg-tcr-read leftovers (plane E)', 'GVRAM contents; colour mode put back'),
    ('TILES', 'the GRCG tile register sequence (XE10O /TILES)',
     run('XE10O /TILES', 'TILES.TXT'), 0.3, 'W', 'GRCG tile register sequence (no todo item)', 'GVRAM contents'),
    ('RMWT', 'GRCG RMW store time by data and mask (XE10O /RMWT)',
     run('XE10O /RMWT', 'RMWT.TXT'), 0.4, 'W', 'gvram-store-period (adjacent)', 'GVRAM contents; the display mode put back'),
    ('TCRC0', 'the timed TCR compare rows under 7C = C0 (XE10O /TCRC0)',
     run('XE10O /TCRC0', 'TCRC0.TXT'), 0.4, 'W', 'grcg-tcr-read (timed row)', 'GVRAM contents; the display mode put back'),
    ('FF1C', 'mode flip-flop 1 bits 3 and 5: 0xA9 and the CG window as CRCs (XE10O /FF1C)',
     run('XE10O /FF1C', 'FF1C.TXT'), 0.3, 'W', 'mode-ff1-ank-kac (c)', 'nothing (0x68 and CG registers put back)'),
    # ---- L: risky, each in its own boot, then kit 13's tail and /EGCH
    ('Q9A0', 'the 0x09A0 query at 24 and 31 kHz and by GDC clock (XE10O /Q9A0)',
     run('XE10O /Q9A0', 'Q9A0.TXT'), 0.3, 'L', 'query-09a0-31khz', 'nothing (mode and clock put back)'),
    ('GRST', 'GDC RESET 00, 01, 09 during and after a draw (XE10O /GRST)',
     run('XE10O /GRST', 'GRST.TXT'), 0.3, 'L', 'upd7220-dropped-commands (b)', 'the graphics GDC set again by the BIOS'),
    ('IDEDG', 'EXECUTE DEVICE DIAGNOSTIC on device 1 and the ATAPI bank (XE10I /IDEDG)',
     run('XE10I /IDEDG', 'IDEDG.TXT'), 0.6, 'L', 'ata-execute-diagnostic', 'nothing (bank, device and nIEN put back)'),
    ('IOPRB', 'the I/O port census of the 100 MHz capture set (IOPROBE)',
     redir('IOPROBE', 'IOPRB.TXT', 'IOPROBE DONE'), 0.5, 'L', 'xe10-io-timing-egc (the ioprobe build)',
     'nothing (0x00BE put back)'),
    ('CFG1', 'the configuration again: the kit-level restore check (XE10CFG)',
     redir('XE10CFG', 'CFG1.TXT', CFG), 0.5, 'L', 'the kit-level restore check', 'nothing'),
    ('OPNAXT', 'IRQ12 during ADPCM-B memory writes by 0x29, the FM timers stopped (OPNAXT /G)',
     redir('OPNAXT /G', 'OPNAXT.TXT', 'OPNAX DONE'), 0.3, 'L', 'opnax-g-row-1f',
     'OPNA timers and IRQ enables (read by the next step only)'),
    ('OPNIRQ', 'the -86 IRQ12 line after a reboot from OPNAXT /G (XE10Q /OPNIRQ)',
     run('XE10Q /OPNIRQ', 'OPNIRQ.TXT'), 0.2, 'L', 'opnax-g-row-1f, egc-04a2-read-hang (kit 13 tail)',
     'OPNA timer state'),
    ('RSTDTR', 'IDTR/GDTR straight after a CPU-only reset (RSTDTR), as kit 13 step 27',
     redir('RSTDTR', 'RSTDTR.TXT', 'END:RSTDTR'), 0.2, 'L', 'egc-04a2-read-hang (kit 13 tail)',
     'a CPU-only reset; registers put back'),
    ('EGCH', 'the 0x04A2 hang isolate: 2^20 reads per row in 64 committed chunks (XE10D /EGCH)',
     run('XE10D /EGCH', 'EGCH.TXT'), 1.0, 'L', 'egc-04a2-read-hang, xe10-io-timing-egc (the word row)',
     'nothing (EGC off, INT 02 and the text cell put back); may freeze: the last step'),
]
k.STEPS[:] = STEPS
ORDER = 'RWL'


def selftest() -> int:
    fails = []

    def ok(name, cond):
        print(f'  {name} {"ok" if cond else "FAIL"}')
        if not cond:
            fails.append(name)

    ids = [s[0] for s in k.STEPS]
    ok('CFG0 first, EGCH last', ids[0] == 'CFG0' and ids[-1] == 'EGCH')
    ok("kit 13's tail before EGCH: OPNAXT, OPNIRQ, RSTDTR", ids[-4:-1] == ['OPNAXT', 'OPNIRQ', 'RSTDTR'])
    ok('/EGCH in no other step, and no other step reads the EGC file in an EGC state',
       sum('/EGCH' in s[2] for s in k.STEPS) == 1 and not any('/EGCF' in s[2] for s in k.STEPS))
    ok('every risky step after every write-and-restore step',
       max(i for i, s in enumerate(k.STEPS) if s[4] == 'W') < min(i for i, s in enumerate(k.STEPS) if s[4] == 'L'))
    missing = []
    for s in k.STEPS:                   # every /KEYWORD of an XE10 binary is one of its keyword strings
        for ln in s[2].split('\n'):
            w = ln.split()
            if not w or not w[0].startswith('XE10') or w[0] == 'XE10CFG':
                continue
            com = os.path.join(k.HW, k.COMS[w[0] + '.COM'])
            if os.path.exists(com):
                b = open(com, 'rb').read()
                missing += [f'{s[0]}: {a}' for a in w[1:] if a.startswith('/') and a != '/O'
                            and a[1:].encode() + b'\0' not in b]
    ok('every keyword a step passes is in its binary (built ones)', not missing)
    for x in missing:
        print('    ' + x)
    k.selftest_common(ok, 'PITY', 'EGCH', 'GRST', 'WIO.TXT',
                      'RESTORE WIO PORTC_35 was=B8 now=B9', 'RESTORE WIO BANK_21 was=05 now=05', ORDER)
    print(f'selftest: {"PASS" if not fails else "FAIL " + ", ".join(fails)}')
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(k.main(__doc__, selftest))
