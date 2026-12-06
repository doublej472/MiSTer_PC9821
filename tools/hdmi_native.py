#!/usr/bin/env python3
"""hdmi_native.py - an HDMI capture of the core back at the core's own frame rate.

hdmi_native.py IN OUT [--src-hz F | --auto] [options]

Turns a 60 fps HDMI capture of a MiSTer core back into the core's own frames at its native
rate (about 56.4 Hz in the 400-line mode).  The MiSTer scaler converts to 60 Hz by repeating a
source frame about once in 16 (never dropping), so capture frame i at time t_i shows source
frame n_i = floor((t_i - t0) * f_src).  The tool

 1. reads the real capture timestamps (ffprobe packet pts; VFR / dropped frames are fine),
 2. classifies every capture frame as 'new content' or 'repeat' from the largest block-mean
    absolute difference of a 480x270 luma against the previous frame (robust to codec noise),
 3. fits (f_src, t0) on the confident frames: a grid search maximising "predicted repeat
    agrees with an observed repeat" while forbidding "predicted repeat but the picture
    changed", then a least-squares refinement (slope and intercept) on the new-content events,
 4. applies n_i = floor((t_i - t0) f) everywhere, static stretches included, and keeps the
    FIRST capture frame of every source index (an index no capture frame covers, i.e. a capture
    drop, is filled with the previous kept frame so the rate stays constant),
 5. writes a constant-rate video at exactly f_src (a rational fps), the same x264 4:4:4
    CRF 10 (or with --lossless bit-exact RGB), audio/other streams copied unchanged.
Static frames are never deleted: the model supplies their count.

An FFV1 input is taken as a capture card's raw BGR mode, whose rows arrive bottom-up, and is
flipped upright here (--upright for one already turned).
--mode 400|480 pins the rate to that video mode's (the rate needs no fitting); without it the rate
is fitted, which needs moving content.
"""
import argparse, json, os, shutil, subprocess, sys, tempfile
from fractions import Fraction
import numpy as np

# Source rates for clips whose own cadence cannot be measured (static or slowly updating content), in the CAPTURE
# clock.  400-line: 21.0526316 MHz / (848 x 440) = 56.4232 Hz on the core; every clean moving clip measures 56.4231-56.4238
# on the capture clock (agreeing with it to ~10 ppm).  480-line (31 kHz PEGC
# mode): 25.168031 MHz / (800 x 525) = 59.9239 Hz, scaled by the same ppm.  (The 31 kHz 400-line mode, 70.1 Hz, exceeds
# the 60 Hz capture: the scaler DROPS source frames there and nothing can be recovered.)
PPM = 56.4235 / (21052631.58 / (848 * 440))     # ~1.000005: the measured/theoretical ratio, applied to the 480 rate
PRIORS = {'400': 56.4235, '480': 25168031.0 / (800 * 525) * PPM}
AW, AH = 480, 270           # analysis size (area-averaged luma)
BX, BY = 16, 18             # block size inside it (30 x 15 blocks)
VL = ['-c:v', 'libx264', '-preset', 'veryfast', '-crf', '10', '-pix_fmt', 'yuv444p', '-colorspace', 'bt709',
      '-color_primaries', 'bt709', '-color_trc', 'bt709', '-color_range', 'tv']
TOYUV = 'scale=out_color_matrix=bt709:out_range=tv,format=yuv444p'


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, **kw)


def probe(path):
    o = run(['ffprobe', '-v', 'error', '-select_streams', 'v:0', '-show_entries',
             'stream=codec_name,width,height,pix_fmt:format=duration', '-of', 'json', path]).stdout
    j = json.loads(o)
    s = j['streams'][0]
    return s['codec_name'], int(s['width']), int(s['height']), s.get('pix_fmt', ''), float(j['format']['duration'])


def packet_pts(path):
    o = run(['ffprobe', '-v', 'error', '-select_streams', 'v:0', '-show_entries', 'packet=pts_time',
             '-of', 'csv=p=0', path], text=True).stdout.split()
    return np.sort(np.array([float(x.strip(',')) for x in o if x.strip(',') not in ('', 'N/A')]))


def features(path, codec):
    """per capture frame (against the previous): block-max and mean absolute luma difference"""
    vf = ('vflip,' if codec == 'ffv1' else '') + 'scale=%d:%d:flags=area,format=gray' % (AW, AH)
    p = subprocess.Popen(['ffmpeg', '-v', 'error', '-i', path, '-map', '0:v:0', '-fps_mode', 'passthrough', '-vf', vf,
                          '-f', 'rawvideo', '-'], stdout=subprocess.PIPE)
    fb = AW * AH
    prev = None
    bm, mm = [0.0], [0.0]
    while True:
        b = p.stdout.read(fb)
        if len(b) < fb:
            break
        a = np.frombuffer(b, np.uint8).reshape(AH, AW).astype(np.int16)
        if prev is not None:
            d = np.abs(a - prev)
            bm.append(float(d.reshape(AH // BY, BY, AW // BX, BX).mean((1, 3)).max()))
            mm.append(float(d.mean()))
        prev = a
    p.wait()
    return np.array(bm), np.array(mm)


def classify(bm, lo, hi):
    """+1 new content, -1 repeat, 0 undecided (between the thresholds); frame 0 is undecided"""
    c = np.zeros(len(bm), np.int8)
    c[bm >= hi] = 1
    c[bm <= lo] = -1
    c[0] = 0
    return c


def regularise(t, fc_nom=60.0):
    """snap the container's (ms-rounded) timestamps onto the capture card's own frame grid a + b*k.
    Returns (ts, fc, residual_rms_s, grid_slots_missing); falls back to the raw times if they do not sit on a grid."""
    T = 1.0 / fc_nom
    k = np.round((t - t[0]) / T)
    a = t[0]
    b = T
    for _ in range(4):
        A = np.vstack([k, np.ones_like(k)]).T
        (b, a), *_ = np.linalg.lstsq(A, t, rcond=None)
        k = np.round((t - a) / b)
    r = t - (a + b * k)
    # a second pass without the outliers (a stall shifts the grid phase; then the raw times are kept)
    if np.abs(r).max() > 0.003 or np.any(np.diff(k) < 1):
        return t.copy(), (len(t) - 1) / (t[-1] - t[0]), float('nan'), 0
    return a + b * k, 1.0 / b, float(r.std()), int(k[-1] - k[0] + 1 - len(t))


def informative(c):
    """decided frames inside a stretch where (nearly) every capture frame carries new content: there the scaler's
    repeats are the only repeats, so they show the source rate.  (A game that updates its picture every 2nd or
    4th refresh looks identical at any f/k, and the repeats in a static stretch fit every f.)"""
    ev = (c == 1).astype(np.int32)
    near = np.convolve(ev, np.ones(7, np.int32), mode='same') - ev      # new-content neighbours within +-3
    return np.nonzero((c != 0) & (near >= 5))[0]


def spacing_rate(ts, c, fc):
    """coarse source rate from the spacing of the scaler's repeats inside moving stretches:
    one repeat every s capture frames -> f = fc (1 - 1/s).  None if there are too few."""
    rep = np.nonzero(c == -1)[0]
    sp = []
    for x, y in zip(rep[:-1], rep[1:]):
        if 6 <= y - x <= 40 and (c[x + 1:y] == 1).all():
            sp.append(y - x)
    if len(sp) < 8:
        return None
    s = float(np.mean(sp))
    return fc * (1.0 - 1.0 / s)


def score(ts, c, ii, f, t0s, wv=3):
    td, tp, cv = ts[ii], ts[ii - 1], c[ii]
    a = np.floor((td[None, :] - t0s[:, None]) * f)
    b = np.floor((tp[None, :] - t0s[:, None]) * f)
    same = a == b
    v = (same & (cv == 1)).sum(1)
    r = (same & (cv == -1)).sum(1)
    return r - wv * v, v, r


def fit(ts, c, fc, f_pin=None, log=None):
    T = ts[-1] - ts[0]
    ii = informative(c)
    ii = ii[ii > 0]
    P = 64

    def best_at(f, P=P):
        t0s = (ts[0] - 1.0 / f) + (np.arange(P) + 0.5) / P / f
        sc, v, r = score(ts, c, ii, f, t0s)
        k = int(np.argmax(sc))
        return int(sc[k]), int(v[k]), int(r[k]), float(t0s[k])
    info = {'rate_source': 'pinned' if f_pin is not None else 'fitted', 'informative_frames': int(len(ii))}
    if f_pin is not None:
        f0 = f_pin
    else:
        fs = spacing_rate(ts, c, fc)
        lo, hi = (fs - 0.7, fs + 0.7) if fs is not None else (50.0, fc - 0.05)
        step = 0.1 / T
        cand = np.arange(lo, hi, step)
        if log is not None:
            log('rate search %.3f..%.3f step %.5f (%s), %d informative frames' % (lo, hi, step, 'around repeat spacing %.3f' % fs if fs else 'full', len(ii)))
        res = np.array([best_at(f)[0] for f in cand])
        fc0 = float(cand[int(np.argmax(res))])
        cand2 = np.arange(fc0 - 3 * step, fc0 + 3 * step, 0.02 / T)
        res2 = np.array([best_at(f)[0] for f in cand2])
        f0 = float(np.median(cand2[res2 >= res2.max() - 1]))
        sc, v, r, _ = best_at(f0, 256)
        nnew = int((c[ii] == 1).sum())
        info['search_best_score'] = sc
        ok = r >= 30 and v <= 0.03 * max(nnew, 1)
        if not ok:
            # rate not observable: pick the mode whose rate breaks the fewest new-content frames
            dec_ii = np.nonzero(c != 0)[0]
            dec_ii = dec_ii[dec_ii > 0]
            res = {}
            for m, fm in PRIORS.items():
                bestv = None
                # the capture clock may sit a few ppm off the prior: let f float +-0.004 Hz, phase free
                for fx in np.arange(fm - 0.004, fm + 0.004 + 1e-9, max(0.02 / T, 1e-4)):
                    t0s = (ts[0] - 1.0 / fx) + (np.arange(128) + 0.5) / 128 / fx
                    scm, vm, rm = score(ts, c, dec_ii, fx, t0s)
                    k = int(np.argmax(scm))
                    if bestv is None or scm[k] > bestv[0]:
                        bestv = (int(scm[k]), int(vm[k]), int(rm[k]), float(fx))
                res[m] = bestv
            nevt = int((c == 1).sum())
            # a clip that really runs at 56.4 breaks (almost) no new-content frame at 56.4; at any other rate about 6% of
            # new-content frames land on a 'same index' slot.  Anything above ~2.5% of the new-content frames rejects the 400-line rate.
            mode = '400' if res['400'][1] <= max(4, 0.025 * nevt) else '480'
            fm_best = res[mode][3]
            f0 = f_pin = fm_best
            info['rate_source'] = 'prior-' + mode + (' (ambiguous: both modes fit, pass --mode)' if mode == '400' and res['480'][1] <= max(4, 0.025 * nevt) else '')
            info['prior_violations'] = {m: res[m][1] for m in res}
            if log is not None:
                log('WARNING: the source rate is not observable in this clip (%d scaler repeats in moving stretches, need 30): '
                    'using the %s-line rate %.4f Hz (new-content frames the rate would merge, per mode %s of %d); pass --src-hz or --mode to override'
                    % (r, mode, f0, {m: res[m][1] for m in res}, nevt))
    sc0, v0, r0, t00 = best_at(f0, 512)
    # least-squares refinement on the new-content events (slope = 1/f), then the feasible t0 window
    ev = np.nonzero(c == 1)[0]
    te = ts[ev]
    f, t0 = f0, t00
    for _ in range(5):
        n = np.floor((te - t0) * f + 1e-9)
        if f_pin is None and len(ev) > 8:
            keep = np.abs((te - n / f) - np.median(te - n / f)) < 0.02
            A = np.vstack([n, np.ones_like(n)]).T
            (slope, _), *_ = np.linalg.lstsq(A[keep], te[keep], rcond=None)
            f = 1.0 / slope
        # the new-content events fill a window of 1/fc inside each 1/f period; the empty remainder (about
        # 1/fc..1/f wide) is where the index boundary t0 must sit: put t0 at the far end of the largest circular gap (a repeat sample
        # inside the gap must still belong to the old index, so t0 may not sit earlier in it)
        ph = np.sort(((te - t0) * f) % 1.0)
        gaps = np.diff(np.concatenate([ph, [ph[0] + 1.0]]))
        j = int(np.argmax(gaps))
        t0 = t0 + ph[(j + 1) % len(ph)] / f - 5e-5   # the gap's far end = the earliest new-content phase
    return f, t0, (sc0, v0, r0), info


def residuals(t, c, f, t0):
    ev = np.nonzero(c == 1)[0]
    n = np.floor((t[ev] - t0) * f)
    off = t[ev] - (t0 + n / f)          # expected uniform in [0, 1/60) -> rms about its mean 4.8 ms
    return ev, n, off


def selftest():
    """synthetic clip: numbered source frames at 56.4247 Hz (moving and static stretches), upconverted to 60 fps by
    repetition, with codec + sensor noise, a small content change in a static stretch and a 2-frame capture drop;
    the decimated output must reproduce the source frame sequence exactly"""
    W, H, FS, T0 = 640, 360, 56.4247, 0.0123
    secs = 40
    rng = np.random.RandomState(7)
    # content id per source index: moving 8 s, static 6 s, moving 10 s, static 6 s, moving 10 s
    nsrc = int(secs * FS) + 8
    cid = np.zeros(nsrc, np.int64)
    cur = 0
    plan = [('m', 8), ('s', 6), ('m', 10), ('s', 6), ('m', 10)]
    i = 0
    for kind, sec in plan:
        cnt = int(sec * FS)
        for _ in range(cnt):
            if i >= nsrc:
                break
            if kind == 'm':
                cur += 1
            elif _ == 0:
                cur += 1
            cid[i] = cur
            i += 1
    cid[i:] = cur + 1 + np.arange(nsrc - i)
    def render(c):
        r = np.random.RandomState(c * 7919 + 13)
        base = r.randint(30, 220, (36, 64)).astype(np.float32)
        img = np.kron(base, np.ones((10, 10), np.float32))
        img[:16, :] = 16.0
        for b in range(14):
            if (c >> b) & 1:
                img[:16, 20 + b * 40: 20 + b * 40 + 36] = 235.0
        return img
    ncap = int(secs * 60)
    drop = {1400, 1401}                       # a capture drop inside the second moving stretch
    tmp = tempfile.mkdtemp(prefix='hdmi_native_selftest_')
    src = os.path.join(tmp, 'syn.mkv')
    seq_cap = [(k, int(np.floor((k / 60.0 - T0) * FS))) for k in range(ncap) if k not in drop]
    enc = subprocess.Popen(['ffmpeg', '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'gray', '-s', '%dx%d' % (W, H), '-framerate', '60', '-i', '-',
                            '-f', 'lavfi', '-i', 'sine=frequency=1000:duration=%d:sample_rate=48000' % secs,
                            '-vf', "select='not(eq(n,%d)+eq(n,%d))',setpts=N*0+PTS,format=yuv444p" % tuple(sorted(drop)),
                            '-fps_mode', 'passthrough', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '10', '-pix_fmt', 'yuv444p', '-c:a', 'flac', '-shortest', src],
                           stdin=subprocess.PIPE)
    for k in range(ncap):
        n = int(np.floor((k / 60.0 - T0) * FS))
        img = render(int(cid[n])) + rng.normal(0, 0.7, (H, W))
        enc.stdin.write(np.clip(img, 0, 255).astype(np.uint8).tobytes())
    enc.stdin.close(); enc.wait()
    out = os.path.join(tmp, 'out.mkv')
    rep = os.path.join(tmp, 'rep.json')
    r = subprocess.run([sys.executable, os.path.abspath(__file__), src, out, '--report', rep], capture_output=True, text=True)
    if r.returncode:
        print(r.stdout, r.stderr)
        sys.exit('SELFTEST FAIL: tool error')
    R = json.load(open(rep))
    # expected: every source index from the first covered to the last covered; an uncovered index repeats the previous
    covered = {n: True for (_, n) in seq_cap}
    n0, n1 = seq_cap[0][1], seq_cap[-1][1]
    exp, last = [], None
    for n in range(n0, n1 + 1):
        last = int(cid[n]) if n in covered else last
        exp.append(last)
    got = []
    pr = subprocess.Popen(['ffmpeg', '-v', 'error', '-i', out, '-map', '0:v:0', '-fps_mode', 'passthrough', '-vf', 'format=gray', '-f', 'rawvideo', '-'], stdout=subprocess.PIPE)
    while True:
        b = pr.stdout.read(W * H)
        if len(b) < W * H:
            break
        im = np.frombuffer(b, np.uint8).reshape(H, W)
        v = 0
        for bit in range(14):
            if im[2:14, 20 + bit * 40: 20 + bit * 40 + 36].mean() > 128:
                v |= 1 << bit
        got.append(v)
    ok = got == exp
    print('selftest: true f %.4f fitted %.4f (err %.5f Hz), expected %d frames, got %d, sequence identical: %s, violations %d, container %.3f s'
          % (FS, R['f_src_hz'], R['f_src_hz'] - FS, len(exp), len(got), ok, R['n_violations'], R['out_container_duration_s']))
    bad = [i for i, (x, y) in enumerate(zip(got, exp)) if x != y]
    if not ok:
        print('first mismatches at output frames', bad[:10], 'len', len(got), len(exp))
    good = ok and abs(R['f_src_hz'] - FS) < 0.002 and R['n_violations'] == 0
    if good:
        shutil.rmtree(tmp, ignore_errors=True)
    print('SELFTEST', 'PASS' if good else 'FAIL (files kept in %s)' % tmp)
    sys.exit(0 if good else 1)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('inp', nargs='?')
    ap.add_argument('out', nargs='?')
    ap.add_argument('--src-hz', type=float, help='pin the source rate (the phase is still fitted)')
    ap.add_argument('--mode', choices=sorted(PRIORS), help='pin the rate to the 400-line (%.4f) or 480-line (%.4f) mode rate' % (PRIORS['400'], PRIORS['480']))
    ap.add_argument('--auto', action='store_true', help='estimate the source rate (the default without --src-hz)')
    ap.add_argument('--lo', type=float, default=0.5, help='block-max diff <= LO = repeat (8-bit levels)')
    ap.add_argument('--hi', type=float, default=2.0, help='block-max diff >= HI = new content')
    ap.add_argument('--no-encode', action='store_true', help='analyse only (no OUT needed)')
    ap.add_argument('--report', help='write the validation record as JSON')
    ap.add_argument('--cache', help='directory caching the per-frame difference features (analysis is the slow part)')
    ap.add_argument('--keep', action='store_true', help='print the per-index capture frame list too')
    ap.add_argument('--lossless', action='store_true', help='output lossless RGB (libx264rgb -qp 0 veryslow; bit-exact, ~30x smaller than FFV1 here) instead of the x264 4:4:4 VL setting')
    ap.add_argument('--upright', action='store_true', help='the input is upright even if it is FFV1 (no vflip)')
    ap.add_argument('--aspect', help='display aspect ratio tag for the output, e.g. 4:3')
    ap.add_argument('--selftest', action='store_true', help='run the synthetic-clip self-test')
    a = ap.parse_args()
    if a.selftest:
        selftest()
    if not a.out and not a.no_encode:
        ap.error('OUT is required unless --no-encode')
    codec, W, H, pix, dur = probe(a.inp)
    traw = packet_pts(a.inp)
    t, fc, grid_rms, nmiss_slots = regularise(traw)
    cf = None
    if a.cache:
        os.makedirs(a.cache, exist_ok=True)
        st = os.stat(a.inp)
        cf = os.path.join(a.cache, '%s_%d_%d.npz' % (os.path.basename(a.inp), st.st_size, int(st.st_mtime)))
    if cf and os.path.exists(cf):
        z = np.load(cf)
        bm, mm = z['bm'], z['mm']
    else:
        bm, mm = features(a.inp, 'x' if a.upright else codec)
        if cf:
            np.savez(cf, bm=bm, mm=mm)
    if len(bm) != len(traw):
        sys.exit('decoded %d frames but %d packet timestamps' % (len(bm), len(t)))
    N = len(t)
    c = classify(bm, a.lo, a.hi)
    if a.mode and not a.src_hz:
        a.src_hz = PRIORS[a.mode]
    f, t0, sc, finfo = fit(t, c, fc, a.src_hz, log=lambda m: print(m, file=sys.stderr))
    ev, nev, off = residuals(t, c, f, t0)
    n = np.floor((t - t0) * f).astype(np.int64)
    first = np.ones(N, bool)
    first[1:] = n[1:] != n[:-1]
    # evidence beats the model by one capture frame: where the picture is a repeat but the model starts an index
    # (or the picture is new but the model continues one) and the neighbouring sample says the opposite, the boundary
    # sits one sample off within the timing noise of the model: swap the pair.  Static stretches (repeats everywhere)
    # keep the model's boundaries; what cannot be paired is reported.
    shifted = 0
    # m = the source index each capture frame shows AFTER the swaps: moving only the 'first' flag would leave a late
    # swap's frame on the previous index, count it as a capture drop and add a duplicate frame.
    m = n.copy()
    for i in range(1, N - 1):
        if first[i] and c[i] == -1 and (not first[i + 1]) and c[i + 1] == 1:        # model one sample early
            first[i], first[i + 1] = False, True
            m[i] = m[i - 1]
            shifted += 1
        elif (not first[i]) and c[i] == 1 and first[i + 1] and c[i + 1] == -1:      # model one sample late
            first[i], first[i + 1] = True, False
            m[i] = n[i + 1]
            shifted += 1
    viol = np.nonzero((c == 1) & ~first)[0]                    # picture changed, model says same index
    sdup = np.nonzero((c == -1) & first)[0]                    # still a new index on an identical picture
    nlo, nhi = int(n[0]), int(n[-1])
    fi = np.nonzero(first)[0]
    assert np.all(np.diff(m) >= 0) and np.array_equal(np.nonzero(np.r_[True, m[1:] != m[:-1]])[0], fi)
    jump = np.maximum(1, np.diff(m[fi]))
    fills = int((jump - 1).sum())                              # source indices a capture drop swallowed whole
    nout = len(fi) + fills
    # centre of the model window: mean first-capture offset, so the video keeps the capture's A/V timing
    mid = float(np.mean(off)) if len(off) else 0.0
    fr = Fraction(f).limit_denominator(100000)
    # drift: median offset in the first and last third of the events
    if len(off) > 30:
        k = len(off) // 3
        drift_ms = float((np.median(off[-k:]) - np.median(off[:k])) * 1e3)
    else:
        drift_ms = float('nan')
    nzc = bm[(c == -1)]
    rep = {
        'clip': os.path.basename(a.inp), 'codec': codec, 'size': '%dx%d' % (W, H), 'capture_frames': N,
        'capture_span_s': float(t[-1] - t[0]), 'capture_fps_measured': float((N - 1) / (t[-1] - t[0])), 'capture_grid_fps': float(fc), 'capture_grid_rms_ms': grid_rms * 1e3 if grid_rms == grid_rms else None, 'capture_slots_missing_in_grid': nmiss_slots, 'fit_repeat_agree': sc[2], 'fit_violations_at_coarse_fit': sc[1],
        'f_src_hz': float(f), 'f_src_rational': '%d/%d' % (fr.numerator, fr.denominator), 't0_s': float(t0),
        'rate_source': finfo['rate_source'], 'informative_frames': finfo['informative_frames'],
        'events_new_content': int((c == 1).sum()), 'events_repeat': int((c == -1).sum()), 'undecided': int((c == 0).sum()) - 1,
        'noise_repeat_blockmax_p50': float(np.median(nzc)) if len(nzc) else None,
        'noise_repeat_blockmax_max': float(nzc.max()) if len(nzc) else None,
        'new_content_blockmax_min': float(bm[c == 1].min()) if (c == 1).any() else None,
        'resid_offset_rms_ms': float(np.std(off) * 1e3) if len(off) else None,
        'resid_offset_range_ms': float((off.max() - off.min()) * 1e3) if len(off) else None,
        'resid_expected_rms_ms': 1e3 / 60 / np.sqrt(12),
        'drift_ms_first_to_last_third': drift_ms,
        'output_frames': nout, 'capture_frames_dropped': int(N - first.sum()), 'filled_missing_indices': fills,
        'prior_violations': finfo.get('prior_violations'), 'violations_new_content_predicted_same': [round(float(t[i]), 3) for i in viol[:20]], 'n_violations': int(len(viol)), 'boundary_shifts_by_evidence': shifted,
        'model_new_but_identical_picture_unresolved': int(len(sdup)),
        'video_duration_in_s': float(t[-1] - t[0] + 1 / 60), 'video_duration_out_s': nout / f,
    }
    if a.keep:
        rep['kept_capture_index'] = np.nonzero(first)[0].tolist()
    if not a.no_encode:
        # keep list: capture frame to emit for each output index (missing -> previous)
        src = np.repeat(fi, np.concatenate([jump, [1]]))      # a swallowed index repeats the previous kept frame
        if a.keep:
            rep['out_source_capture_index'] = src.tolist()
        start = t0 + int(n[fi[0]]) / f + mid          # presentation time of the first output frame on the capture clock
        t_first_cap = t[0]
        flip = 'vflip,' if (codec == 'ffv1' and not a.upright) else ''
        if a.lossless:
            vf, PF, OUTV = flip + 'null', 'rgb24', ['-c:v', 'libx264rgb', '-qp', '0', '-preset', 'veryslow', '-pix_fmt', 'rgb24']
            SETP = 'null'
        else:
            vf, PF, OUTV = flip + (TOYUV if (pix != 'yuv444p' or codec == 'ffv1') else 'null'), 'yuv444p', VL
            SETP = 'setparams=range=tv:colorspace=bt709:color_primaries=bt709:color_trc=bt709'
        if a.aspect:
            OUTV = OUTV + ['-aspect', a.aspect]
        dec = subprocess.Popen(['ffmpeg', '-v', 'error', '-i', a.inp, '-map', '0:v:0', '-fps_mode', 'passthrough', '-vf', vf,
                                '-pix_fmt', PF, '-f', 'rawvideo', '-'], stdout=subprocess.PIPE, bufsize=1 << 26)
        # the container's own start (first video pts) is the zero of the capture clock used above
        enc = subprocess.Popen(['ffmpeg', '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', PF, '-s', '%dx%d' % (W, H),
                                '-framerate', '%d/%d' % (fr.numerator, fr.denominator), '-itsoffset', '%.6f' % start, '-i', '-',
                                '-i', a.inp, '-map', '0:v:0', '-filter:v:0', SETP, '-map', '1:a?', '-map', '1:s?', '-map_metadata', '1',
                                *OUTV, '-c:a', 'copy', '-c:s', 'copy', '-r', '%d/%d' % (fr.numerator, fr.denominator), a.out],
                               stdin=subprocess.PIPE)
        fb = W * H * 3
        cnt = np.bincount(src, minlength=N)            # output frames fed by each capture frame (0, 1, or >1 to fill a drop)
        for ci in range(int(src.max()) + 1):
            b = dec.stdout.read(fb)
            if len(b) < fb:
                sys.exit('short read at capture frame %d' % ci)
            for _ in range(int(cnt[ci])):
                enc.stdin.write(b)
        enc.stdin.close()
        dec.stdout.close()
        dec.terminate()
        enc.wait()
        if enc.returncode:
            sys.exit('encoder failed')
        o_codec, ow, oh, opix, odur = probe(a.out)
        on = len(packet_pts(a.out))
        rep['out_frames_read_back'] = on
        rep['out_container_duration_s'] = odur
    print(json.dumps(rep, indent=1))
    if a.report:
        json.dump(rep, open(a.report, 'w'), indent=1)


if __name__ == '__main__':
    main()
