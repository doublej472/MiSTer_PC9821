#!/usr/bin/env python3
"""Parse and check an SNDTEST transcript (tools/hwprobe/sndtest/sndtest.s).

1. VALIDATE: recompute each segment's tone frequency and register-level gain from the logged register
   writes and compare with the header's `freq=` and dB. The laws:
     FM   f = fnum * 2^block * MULTI * (7987200/144) / 2^21   (the chip doubles the F-NUM first: ymfm
          ymfm_opn.cpp:354-387 `(fnum<<1)<<block>>2`; the die fmopna_impl.c:1270/:1358; NP2kai fmgen
          gives 880.7 Hz for fnum 1040 / block 5 / MULTI 1)
          attenuation = TL * 0.7526 dB (the die's eg_tl<<3 into the eg_out<<2 index)
     SSG  f = 124800 / TP                                    (master/4, square clock/(16*TP); NP2kai keydisp_bindpsg)
          level = the die's 32-entry table, index (level<<1)|1
     DRUM vol = 94 - IL - TL, mul = 15 - (vol & 7), shift = vol >> 3, gain = mul / 2^(1+shift)
     PCM86 f = 44100 / 64 (a 64-frame sine at rate index 0); 0xA466 = 101x nnnn, NP2kai
          vol5 = ~nnnn & 15, level = vol5 / 15 (cbus/pcm86io.c pcm86_oa466, sound/pcm86g.c
          BYVOLUME); the format 0xA46A bits 6:4 = 011 (16-bit, L and R)
   The PCM segments' ledger (`PCM frames=...`) is checked too: the frames written cover the
   hold at 44100 Hz, no poll found the FIFO empty while playing, and the empty flag was seen.
2. EMIT the segment table: class, frequency, register-level gain, the measured duration (ARTIC delta,
   307200 Hz) and start/end offsets in ms from the first segment.

It checks the probe's own arithmetic; it is not evidence about hardware.

"""
import argparse
import math
import re
import struct
import sys

FM_CLK = 7987200.0
FM_RATE_DIV = 144.0            # FM sample rate = master/144 (ymfm, jt12)
SSG_DIV = 64.0
ARTIC_HZ = 307200.0
# The chip doubles the F-NUM first: ymfm_opn.cpp:354-387, fmopna_impl.c:1270/:1358, NP2kai opngenc.c:571/:398.
MULTI = [0.5, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 10, 12, 12, 15, 15]
FM_PHASE_DIV = 2.0
FM_TL_DB = 6.0206 / 8.0
SSG_LUT = [0.0000, 0.0000, 0.0049, 0.0075, 0.0105, 0.0131, 0.0156, 0.0183,
           0.0228, 0.0276, 0.0321, 0.0367, 0.0448, 0.0535, 0.0626, 0.0713,
           0.0884, 0.1057, 0.1225, 0.1392, 0.1691, 0.2013, 0.2348, 0.2670,
           0.3307, 0.3951, 0.4573, 0.5196, 0.6316, 0.7528, 0.8787, 1.0000]

SEG_RE = re.compile(r'^SEG ([0-9A-F]{2}) (\S+)(.*)$')
W_RE = re.compile(r'^\s+W ([0-9A-F]{2}) ([0-9A-F]{2})$')
T_RE = re.compile(r'^\s+T art=([0-9A-F]{6})$')
END_RE = re.compile(r'^\s+ENDSEG art=([0-9A-F]{6}) bio=([0-9A-F]{4})$')
P_RE = re.compile(r'^\s+P ([0-9A-F]{4}) ([0-9A-F]{2})$')
PCM_RE = re.compile(r'^\s+PCM frames=([0-9A-F]{6}) full=([0-9A-F]{6}) empty=([0-9A-F]{6}) '
                    r'play=([0-9A-F]{6}) feed=([0-9A-F]{6}) drain=([0-9A-F]{6}) bound=([0-9A-F]{6})$')
PCM_RATE = 44100.0
PCM_PERIOD = 64
PCM_PRE = 4096
KV_RE = re.compile(r'(\w+)=([^\s]+)')


def fm_hz(fnum, block, multi):
    return (fnum << block) / FM_PHASE_DIV * MULTI[multi] \
        * (FM_CLK / FM_RATE_DIV) / (2 ** 20)


def fm_tl_db(tl):
    return -tl * FM_TL_DB


def ssg_hz(tp):
    return (FM_CLK / SSG_DIV) / tp


def ssg_db(level):
    return 20 * math.log10(SSG_LUT[(level << 1) | 1]) if level else -999.0


def pcm_db(a466):
    vol5 = (~a466) & 15
    return 20 * math.log10(vol5 / 15.0) if vol5 else -999.0


def check_pcm(seg, errors):
    idx, kv = seg['idx'], seg['kv']
    pw = seg['pwrites']
    want_hz = PCM_RATE / PCM_PERIOD
    fkey = 'pcm_freq' if 'pcm_freq' in kv else 'freq'
    if abs(float(kv[fkey].rstrip('Hz')) - want_hz) > 0.001:
        errors.append('SEG %02X: %s %s, 44100/64 is %.3f Hz' % (idx, fkey, kv[fkey], want_hz))
    vol = int(kv['a466'], 16)
    vols = [d for p, d in pw if p == 0xA466]
    if vols != [vol]:
        errors.append('SEG %02X: 0xA466 writes %s, header says 0x%02X'
                      % (idx, ['%02X' % v for v in vols], vol))
    if (vol & 0xE0) != 0xA0:
        errors.append('SEG %02X: 0xA466 = 0x%02X is not a volume write (bits 7:5 != 101)'
                      % (idx, vol))
    if abs(pcm_db(vol) - float(kv['np2_lvl'].rstrip('dB'))) > 0.02:
        errors.append('SEG %02X: np2_lvl %s, NP2kai law says %.2f'
                      % (idx, kv['np2_lvl'], pcm_db(vol)))
    fmts = [d for p, d in pw if p == 0xA46A]
    if len(fmts) != 1 or (fmts[0] & 0x70) != 0x30:
        errors.append('SEG %02X: 0xA46A writes %s, expected one 16-bit stereo format (bits 6:4 = 011)'
                      % (idx, ['%02X' % v for v in fmts]))
    ctl = [d for p, d in pw if p == 0xA468]
    if ctl[-3:] != [0x00, 0x08, 0x00] or any(d & 0x20 for d in ctl):
        errors.append('SEG %02X: 0xA468 writes %s: the segment must end stopped and reset '
                      '(00 08 00) and never enable the FIFO interrupt'
                      % (idx, ['%02X' % v for v in ctl]))
    led = seg['pcm']
    if led is None:
        errors.append('SEG %02X: no PCM ledger line' % idx)
        return
    hold = float(kv['hold'].rstrip('s'))
    need = int(PCM_PRE + 0.9 * hold * PCM_RATE)
    if led['frames'] < need:
        errors.append('SEG %02X: %d frames written, a %.1f s hold at 44100 Hz needs about %d'
                      % (idx, led['frames'], hold, need))
    if led['empty']:
        errors.append('SEG %02X: %d polls found the FIFO empty while playing (an underrun)'
                      % (idx, led['empty']))
    if led['drain'] == 0xFFFFFF:
        errors.append('SEG %02X: the FIFO empty flag was not seen after the feed' % idx)
    if led['bound'] == 0:
        errors.append('SEG %02X: the poll bound ran out (the ARTIC did not move?)' % idx)


def drum_db(il, tl):
    vol = 94 - il - tl
    if il + tl < 32 or vol > 62:
        return -999.0
    return 20 * math.log10((15 - (vol & 7)) / 2.0 ** (1 + (vol >> 3)) / 7.5)


class Fail(Exception):
    pass


def parse(text):
    segs = []
    cur = None
    state = None
    for line in text.splitlines():
        if line.startswith('BEGIN:SEGMENTS'):
            state = 'segments'
            continue
        if line.startswith('BEGIN:RESTORE'):
            state = 'restore'
            continue
        if state != 'segments':
            continue
        m = SEG_RE.match(line)
        if m:
            cls = m.group(2).strip()
            if cls.startswith('class='):
                cls = cls[len('class='):]
            cur = {'idx': int(m.group(1), 16), 'cls': cls,
                   'kv': dict(KV_RE.findall(m.group(3))), 'writes': [],
                   'hits': [], 'art': None, 'bio': None, 'pwrites': [], 'pcm': None}
            segs.append(cur)
            continue
        if cur is None:
            continue
        m = W_RE.match(line)
        if m:
            cur['writes'].append((int(m.group(1), 16), int(m.group(2), 16)))
            continue
        m = T_RE.match(line)
        if m:
            cur['hits'].append(int(m.group(1), 16))
            continue
        m = P_RE.match(line)
        if m:
            cur['pwrites'].append((int(m.group(1), 16), int(m.group(2), 16)))
            continue
        m = PCM_RE.match(line)
        if m:
            cur['pcm'] = dict(zip(('frames', 'full', 'empty', 'play', 'feed', 'drain', 'bound'),
                                  (int(g, 16) for g in m.groups())))
            continue
        m = END_RE.match(line)
        if m:
            cur['art'] = int(m.group(1), 16)
            cur['bio'] = int(m.group(2), 16)
            continue
    return segs


SEG_GAP_S = 0.5
DRUM_SETTLE_S = 0.001


def expected_s(seg):
    cls, kv = seg['cls'], seg['kv']
    if cls == 'MARK':
        return 0.100 + 0.150 + 0.100 + 1.000
    if 'hold' in kv:
        return float(kv['hold'].rstrip('s')) + SEG_GAP_S
    if cls == 'QL':
        return DRUM_SETTLE_S + 0.900 + DRUM_SETTLE_S + 0.600 + SEG_GAP_S
    if 'hits' in kv and 'spacing' in kv:
        return int(kv['hits']) * (DRUM_SETTLE_S + float(kv['spacing'].rstrip('s'))) \
            + SEG_GAP_S
    return None


def check_duration(seg, errors, tol_s):
    if seg['art'] is None:
        return
    got = seg['art'] / ARTIC_HZ
    want = expected_s(seg)
    if want is None:
        return
    if abs(got - want) > tol_s:
        errors.append('SEG %02X: measured %.3f s, designed %.3f s (hold+gap) - '
                      'the pacing clock or a register program took a different '
                      'time than the design (tol %.3f s)'
                      % (seg['idx'], got, want, tol_s))


def check(seg, errors):
    idx, cls, kv = seg['idx'], seg['cls'], seg['kv']
    # the register state at the last key-on (FM 0x28 <- F0, SSG mixer 0x07 <- BE, a rhythm key-on):
    # the silencing writes after it (all_off) are not the state that sounded
    on = [i for i, (sel, dat) in enumerate(seg['writes'])
          if (sel, dat) in ((0x28, 0xF0), (0x07, 0xBE)) or (sel == 0x10 and not dat & 0x80 and dat)]
    upto = on[-1] + 1 if on else len(seg['writes'])
    regs = {}
    for sel, dat in seg['writes'][:upto]:
        regs[sel] = dat
    if 'hits' in kv and len(seg['hits']) != int(kv['hits']):
        errors.append('SEG %02X: %d drum hits logged, header says %s'
                      % (idx, len(seg['hits']), kv.get('hits')))
    if seg['art'] is None:
        errors.append('SEG %02X: no ENDSEG line' % idx)

    if cls == 'FM' or 'blk' in kv:
        blk = int(kv['blk'])
        fnum = int(kv['fnum'], 16)
        mul = int(kv['mul'])
        want = fm_hz(fnum, blk, mul)
        enc = ((regs.get(0xA4, 0) & 7) << 8) | regs.get(0xA0, 0)
        if enc != fnum:
            errors.append('SEG %02X: log encodes fnum 0x%03X, header says 0x%03X'
                          % (idx, enc, fnum))
        if (regs.get(0xA4, 0) >> 3) != blk:
            errors.append('SEG %02X: log encodes block %d, header says %d'
                          % (idx, regs.get(0xA4, 0) >> 3, blk))
        if (regs.get(0x30, 0) & 0x0F) != mul:
            errors.append('SEG %02X: log MULTI %d, header says %d'
                          % (idx, regs.get(0x30, 0) & 0x0F, mul))
        got = fm_hz(enc, blk, regs.get(0x30, 0) & 0x0F)
        if abs(20 * math.log10(got / float(kv['freq'].rstrip('Hz')))) > 0.001:
            errors.append('SEG %02X: freq %s Hz, recomputed %.3f Hz'
                          % (idx, kv['freq'], got))
        tl = int(kv['tl'], 16)
        if regs.get(0x40) != tl:
            errors.append('SEG %02X: log TL 0x%02X, header says 0x%02X'
                          % (idx, regs.get(0x40, -1), tl))
        want_db = fm_tl_db(tl)
        if abs(want_db - float(kv['atten'].rstrip('dB'))) > 0.02:
            errors.append('SEG %02X: atten %s, law says %.3f'
                          % (idx, kv['atten'], want_db))

    if cls == 'SSG' or cls == 'SSWP' or cls == 'MARK':
        tp = int(kv['tp'], 16)
        log_tp = regs.get(0x00, 0) | ((regs.get(0x01, 0) & 0x0F) << 8)
        if log_tp != tp:
            errors.append('SEG %02X: log tone period 0x%03X, header says 0x%03X'
                          % (idx, log_tp, tp))
        got = ssg_hz(log_tp)
        if abs(20 * math.log10(got / float(kv['freq'].rstrip('Hz')))) > 0.001:
            errors.append('SEG %02X: freq %s, recomputed %.3f' % (idx, kv['freq'], got))
        if 'vol' in kv:
            vol = int(kv['vol'])
            if (regs.get(0x08, 0) & 0x0F) != vol:
                msg = ('SEG %02X: log volume %d, header says %d'
                       % (idx, regs.get(0x08, 0) & 0x0F, vol))
                if cls == 'MARK':
                    print('NOTE: ' + msg + ' (sndtest.s sec_marker does not set sg_vol, so the '
                          'start marker is written silent; reported, not failed)')
                else:
                    errors.append(msg)
            if 'lvl' in kv:
                want_db = ssg_db(vol)
                if abs(want_db - float(kv['lvl'].rstrip('dB'))) > 0.02:
                    errors.append('SEG %02X: lvl %s, die table says %.2f'
                                  % (idx, kv['lvl'], want_db))

    if cls == 'QL':
        tl = int(kv['fm_tl'], 16)
        vol = int(kv['ssg_vol'])
        il = int(kv['drum_il'], 16)
        if regs.get(0x40) != tl:
            errors.append('SEG %02X: log FM TL 0x%02X, header says 0x%02X'
                          % (idx, regs.get(0x40, -1), tl))
        if abs(fm_tl_db(tl) - float(kv['fm_att'].rstrip('dB'))) > 0.02:
            errors.append('SEG %02X: fm_att %s, law says %.2f' % (idx, kv['fm_att'], fm_tl_db(tl)))
        if (regs.get(0x08, 0) & 0x0F) != vol:
            errors.append('SEG %02X: log SSG volume %d, header says %d'
                          % (idx, regs.get(0x08, 0) & 0x0F, vol))
        if abs(ssg_db(vol) - float(kv['ssg'].rstrip('dB'))) > 0.02:
            errors.append('SEG %02X: ssg %s, die table says %.2f' % (idx, kv['ssg'], ssg_db(vol)))
        for r in range(0x18, 0x1E):
            got = regs.get(r)
            if got is None or (got & 0x1F) != il or (got & 0xC0) != 0xC0:
                errors.append('SEG %02X: reg 0x%02X = %s, header says IL 0x%02X pan both'
                              % (idx, r, got, il))
        if abs(drum_db(il, 0x3F) - float(kv['drum'].rstrip('dB'))) > 0.02:
            errors.append('SEG %02X: drum %s, law says %.2f'
                          % (idx, kv['drum'], drum_db(il, 0x3F)))
        if (0x28, 0xF0) not in seg['writes']:
            errors.append('SEG %02X: no FM key-on (0x28 <- F0)' % idx)
        if (0x07, 0xBE) not in seg['writes']:
            errors.append('SEG %02X: no SSG tone-A mixer-on (0x07 <- BE)' % idx)

    if cls in ('PCM86', 'PCMFM'):
        check_pcm(seg, errors)

    if cls == 'DRUM':
        il = int(kv['il'], 16)
        tl = int(kv['tl'], 16)
        if regs.get(0x11) != tl:
            errors.append('SEG %02X: log rhythm TL 0x%02X, header says 0x%02X'
                          % (idx, regs.get(0x11, -1), tl))
        for r in range(0x18, 0x1E):
            got = regs.get(r)
            if got is None or (got & 0x1F) != il or (got & 0xC0) != 0xC0:
                errors.append('SEG %02X: reg 0x%02X = %s, header says IL 0x%02X '
                              'pan both' % (idx, r, got, il))
        want_db = drum_db(il, tl)
        if abs(want_db - float(kv['gain'].rstrip('dB'))) > 0.02:
            errors.append('SEG %02X: gain %s, law says %.2f' % (idx, kv['gain'], want_db))
        mask = 0
        for sel, dat in seg['writes']:
            if sel == 0x10 and not (dat & 0x80):
                mask |= dat
        if 'full-kit' in kv.get('label', ''):
            want_mask = 0x3F
        elif 'hot-triple' in kv.get('label', ''):
            want_mask = 0x13
        else:
            want_mask = None
        if want_mask is not None and mask != want_mask:
            errors.append('SEG %02X: key-on mask 0x%02X, expected 0x%02X'
                          % (idx, mask, want_mask))
    return


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('transcript', nargs='?')
    ap.add_argument('--selftest', action='store_true',
                    help='check the PCM86 rules on synthetic segments and the sine table in '
                         'tools/hwprobe/sndtest/sndtest.s')
    ap.add_argument('--csv', help='write the segment table here')
    ap.add_argument('--wav', help='split this recording by the segment table')
    ap.add_argument('--wav-outdir', default='.')
    ap.add_argument('--quiet', action='store_true')
    ap.add_argument('--no-pacing', action='store_true',
                    help='skip the ARTIC duration/ratio checks: use ONLY for the '
                         'emulator fixture, whose clock is a model (one tick per '
                         'three instructions) and whose absolute durations are '
                         'therefore not trustworthy. A real capture MUST be '
                         'checked with pacing on (the default).')
    ap.add_argument('--dur-tol', type=float, default=0.05,
                    help='per-segment duration tolerance in seconds (default '
                         '0.05: the register program and the DOS write log run '
                         'inside the delta, bounded by the printed residual)')
    args = ap.parse_args()
    if args.selftest:
        return selftest()
    if not args.transcript:
        ap.error('a transcript is required')

    text = open(args.transcript, 'r', errors='replace').read()
    segs = parse(text)
    if not segs:
        raise Fail('no SEGMENTS section found (is this an SNDTEST transcript?)')
    errors = []
    check_order = [s['idx'] for s in segs]
    if check_order != sorted(check_order) or len(set(check_order)) != len(check_order):
        errors.append('segment indices are not 00..%02X in order: %s'
                      % (len(segs) - 1, check_order))
    if len(segs) not in (45, 52):
        errors.append('expected 45 segments (before the PCM86 rows) or 52, found %d' % len(segs))
    for s in segs:
        try:
            check(s, errors)
            if not args.no_pacing:
                check_duration(s, errors, args.dur_tol)
        except Exception as e:                       # noqa: BLE001 - report, keep going
            errors.append('SEG %02X: checker error: %s' % (s['idx'], e))

    ratios = [] if args.no_pacing else [(s['idx'], s['art'] / s['bio']) for s in segs
                                        if s.get('bio') and s.get('art')]
    bio_note = 'BIOS tick: not usable (a zero delta in this capture)'
    if args.no_pacing:
        bio_note = 'BIOS tick: SKIPPED (--no-pacing)'
    elif ratios and len(ratios) == len(segs):
        vals = sorted(r[1] for r in ratios)
        med = vals[len(vals) // 2]
        spread = (vals[-1] - vals[0]) / med
        bio_note = ('BIOS tick cross-check: art/bio median %.0f ticks (implied '
                    'tick period %.2f ms), spread %.1f%% over %d segments'
                    % (med, med / ARTIC_HZ * 1000.0, spread * 100.0, len(ratios)))
        if spread > 0.20:
            errors.append('ARTIC/BIOS-tick ratio is NOT constant (%.1f%% spread '
                          'over %d segments): the two clocks disagree, so one of '
                          'them is not the device clock it is documented as'
                          % (spread * 100.0, len(ratios)))
    elif ratios:
        bio_note = ('BIOS tick cross-check: only %d/%d segments carry a nonzero '
                    'bio delta, so it is reported, not checked'
                    % (len(ratios), len(segs)))

    rows = []
    off = 0
    for s in segs:
        kv, cls = s['kv'], s['cls']
        freq = kv.get('freq', '')
        level = kv.get('atten', kv.get('lvl', kv.get('gain', kv.get('np2_lvl', ''))))
        dur_ms = (s['art'] or 0) / ARTIC_HZ * 1000.0
        rows.append((s['idx'], cls, kv.get('label', ''), freq, level,
                     off / ARTIC_HZ * 1000.0, dur_ms,
                     ','.join('%02X%02X' % w for w in s['writes'])))
        off += (s['art'] or 0)

    if not args.quiet:
        print('%-4s %-5s %-34s %-12s %-9s %9s %9s' %
              ('seg', 'class', 'label', 'freq', 'level', 't0_ms', 'dur_ms'))
        for r in rows:
            print('%02X   %-5s %-34s %-12s %-9s %9.1f %9.1f' %
                  (r[0], r[1], r[2], r[3], r[4], r[5], r[6]))
        print('%d segments, total %.1f s' % (len(rows), off / ARTIC_HZ))
        print(bio_note)
        worst = max(((abs(s['art'] / ARTIC_HZ - expected_s(s)), s['idx'])
                     for s in segs if s['art'] is not None and expected_s(s)),
                    default=None)
        if worst is None:
            print('pacing: no segment carries both an ARTIC delta and a designed duration')
        elif args.no_pacing:
            print('pacing: SKIPPED (--no-pacing; the emulator fixture clock is a '
                  'model - worst segment %02X is %.3f s off its design)'
                  % (worst[1], worst[0]))
        else:
            print('pacing: worst segment is %02X, %.3f s off its designed hold+gap '
                  '(tolerance %.3f s)' % (worst[1], worst[0], args.dur_tol))
    if errors:
        print('\n%d CHECK FAILURE(S):' % len(errors))
        for e in errors:
            print('  ' + e)
    elif not args.quiet:
        print('\nall %d segments: header <-> write log <-> reference law agree'
              % len(rows))

    if args.csv:
        with open(args.csv, 'w') as f:
            f.write('seg,class,label,freq_hz,level_db,t0_ms,dur_ms,writes\n')
            for r in rows:
                f.write('%02X,%s,%s,%s,%s,%.1f,%.1f,%s\n' % r)

    if args.wav:
        split_wav(args.wav, rows, args.wav_outdir)

    return 1 if errors else 0


PCM_SELFTEST_SEG = '''SEG 2E class=PCM86 label=689Hz-A0 freq=689.062Hz rate=44100 fmt=16bit-stereo peak=0x7FFF a466=0xA0 np2_lvl=+0.00dB hold=1.500s
  P A468 00
  P A468 08
  P A468 00
  P A46A 30
  P A466 A0
  W 28 00
  PCM frames=011430 full=000000 empty=000000 play=001C40 feed=068FDD drain=070E10 bound=7F0000
  ENDSEG art=096000 bio=0000
'''


def selftest():
    import os
    fails = []

    def run(text, want_err, name):
        segs = parse('BEGIN:SEGMENTS\n' + text)
        errs = []
        for sg in segs:
            check(sg, errs)
            check_duration(sg, errs, 0.05)
        if bool(errs) != want_err:
            fails.append('%s: errors %s, expected %s' % (name, errs, 'some' if want_err else 'none'))

    good = PCM_SELFTEST_SEG
    run(good, False, 'good PCM86 segment')
    run(good.replace('a466=0xA0 np2_lvl=+0.00dB', 'a466=0xA8 np2_lvl=-6.62dB')
        .replace('P A466 A0', 'P A466 A8'), False, 'A8 at -6.62 dB')
    for name, a, b in (
            ('volume write differs', 'P A466 A0', 'P A466 A1'),
            ('wrong law', 'np2_lvl=+0.00dB', 'np2_lvl=-1.00dB'),
            ('8-bit format', 'P A46A 30', 'P A46A 60'),
            ('not stopped', '  P A468 00\n  P A46A', '  P A46A'),
            ('interrupt enabled', 'P A468 08', 'P A468 28'),
            ('underrun', 'empty=000000', 'empty=000003'),
            ('few frames', 'frames=011430', 'frames=002000'),
            ('no drain', 'drain=070E10', 'drain=FFFFFF'),
            ('bound out', 'bound=7F0000', 'bound=000000'),
            ('wrong freq', 'freq=689.062Hz', 'freq=440.104Hz'),
            ('short segment', 'art=096000', 'art=080000'),
            ('no ledger', '  PCM frames=011430 full=000000 empty=000000 play=001C40 '
                          'feed=068FDD drain=070E10 bound=7F0000\n', '')):
        assert a in good, name
        run(good.replace(a, b), True, name)
    for v, want in ((0xA0, 0.0), (0xA1, -0.599), (0xA4, -2.694), (0xA8, -6.620)):
        if abs(pcm_db(v) - want) > 0.005:
            fails.append('pcm_db(0x%02X) = %.3f, expected %.3f' % (v, pcm_db(v), want))

    src = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'hwprobe', 'sndtest', 'sndtest.s')
    text = open(src).read()
    m = re.search(r'^sine_tab:\n((?:\s+\.byte [^\n]*\n)+)', text, re.M)
    if not m:
        fails.append('sine_tab not found in %s' % src)
    else:
        got = [int(x, 16) for x in re.findall(r'0x([0-9A-F]{2})', m.group(1))]
        want = []
        for k in range(PCM_PERIOD):
            u = round(32767 * math.sin(2 * math.pi * k / PCM_PERIOD)) & 0xFFFF
            want += [u >> 8, u & 0xFF, u >> 8, u & 0xFF]
        if got != want:
            fails.append('sine_tab is not round(32767 sin(2 pi k/64)) as L,R high byte first')
    for f in fails:
        print('SELFTEST FAIL: ' + f)
    print('selftest: %s' % ('FAIL' if fails else 'PASS'))
    return 1 if fails else 0


def split_wav(path, rows, outdir):
    import wave
    w = wave.open(path, 'rb')
    params = w.getparams()
    rate = w.getframerate()
    n = w.getnframes()
    data = w.readframes(n)
    w.close()
    sampwidth = params.sampwidth
    channels = params.nchannels
    frame = sampwidth * channels
    for r in rows:
        start = int(r[5] / 1000.0 * rate) * frame
        end = min(len(data), start + int(r[6] / 1000.0 * rate) * frame)
        out = '%s/seg%02X_%s.wav' % (outdir, r[0], r[1])
        with wave.open(out, 'wb') as o:
            o.setparams(params)
            o.writeframes(data[start:end])
    print('wrote %d segment WAVs to %s' % (len(rows), outdir))


if __name__ == '__main__':
    try:
        sys.exit(main())
    except Fail as e:
        sys.stderr.write('FAIL: %s\n' % e)
        sys.exit(2)
