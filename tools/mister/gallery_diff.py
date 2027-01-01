#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""gallery_diff.py: which gallery titles look different between two HDMI capture runs of the same recipes.

A gallery run loads each title with a fixed recipe (keys at exact seconds after the load) and records the HDMI
picture. Two runs of one recipe on two cores show the same pictures at nearly the same times; this tool finds the
titles where they do not, so only those are re-recorded and checked by eye.

Shot sets. Both runs are first reduced to a shot set: SET/<tag>/meta.json and SET/<tag>/tSSSS.SS.png, two frames a
second, each time moved at random by up to +-0.2 s (so no blink or animation stays in phase with the sampling), each
frame reduced from the 1080p capture to the core's own pixels (the scaler's integer blocks found in the frames
themselves, each block averaged), times in seconds after the title's load.

    gallery_diff.py scenario --run RUNDIR [--takes TAGS.json] [--select newest|all] [--card mister] --out LIST
        The recipe of every take, rebuilt from RUNDIR/shots/<tag>/run.txt as the line the session ran
        (tag|hdd|fdd1|fdd2|cd|keys|DUR,99999|swaps, DUR from its "end picture ... t=DUR"). Takes that need the
        MIDI hardware of another card are left out unless --card names that card. Writes LIST and LIST.json.
    gallery_diff.py extract --run RUNDIR --out SET [--fps 2] [--start 4] [--jitter 0.4] [--seed 0] [--vflip]
            [-j N] [TAGS...]
        A shot set from the recordings RUNDIR/caps/<tag>.mkv (one frame per seek: every FFV1 frame is a keyframe).
        --vflip for recordings stored bottom-up. TAGS default: --list LIST's tags, else every recording.
    gallery_diff.py ingest --raw RAWDIR --out SET [-j N] [TAGS...]
        A shot set from captured stills: RAWDIR/<tag>/times.tsv ("FILE EPOCH" a line), load.txt
        (load_epoch=E, clock_offset=O: capture clock minus session clock) and run.txt.
    gallery_diff.py compare OLDSET NEWSET --out REPORTDIR [--window 5] [--level 16] [--area 0.001] [-j N]
            [--list LIST]
        Per title, every frame of each set against the best frame of the other within +-window seconds. Writes
        ranked.tsv, differ.txt, summary.json, index.html and, per differing title, side-by-side pictures.
        With --list, rerecord.txt holds the recipe lines of the differing titles.
    gallery_diff.py --selftest

The comparison, per title:
  - Alignment: the mean pictures of the two sets are matched over shifts of +-8 pixels. A title whose shift differs
    from the most common shift of the run is reported (a picture that moved is a difference).
  - Levels: each capture device maps the core's levels a little differently. One table per channel and per pair of
    devices maps old levels to new ones. Each title votes once per old level, for the new level most frequent in
    its best-matching frame pairs, and the most votes win, so a colour change confined to a few titles does not
    move the table however many pixels it covers.
  - Frame score: the share of pixels whose largest channel difference exceeds --level, against the best frame of
    the other set within the window (the three best by a coarse distance are scored exactly).
  - Motion: the larger score between the frame and its two neighbours in its own run is the frame's baseline. A
    frame is bad when its score exceeds --area and twice its baseline, so animation, fades and cuts caught at
    another moment pass, and a picture that holds still and differs does not.
  - A title differs when --min-run frames in a row of one run are bad (a difference that holds, not a sprite
    caught by one sampling only), its shift differs from the run's, or its two sets found different scaler blocks
    (another video mode, or a grid misread: the report names it).
  - The floor this sets: a change of more than one 16-colour step in one gun, over at least 0.1 % of the picture
    (256 pixels of 640x400), seen for about a second. One 8x16 glyph (128 pixels) is below it.
Frames under the OSD (from run.txt) and before --start are not compared.
"""
import argparse
import collections
import glob
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor

try:
    import numpy as np
    from PIL import Image, ImageDraw
except ImportError as _e:
    print(f"SKIP: needs {_e.name}")
    sys.exit(2)

MIDI = re.compile(r'@osdmidi|@recmidi|^[^|]*(mt32|sf2pi|sc88)')   # SC-88 Pro / MT32-Pi takes
BLACK = 24          # a channel above this is picture
EDGE = 8            # a step larger than this between neighbours is a block edge
SHIFT = 8           # alignment search radius, core pixels


# ------------------------------------------------------------------ run.txt
def parse_run(text):
    """Fields of a session's run.txt: header keys, the recipe, DUR, OSD windows, warnings."""
    r = {'osd': [], 'warn': []}
    for k, v in re.findall(r'(\w+)=(\S*)', text.splitlines()[0] if text else ''):
        r[k] = v
    for ln in text.splitlines():
        m = re.match(r'(hdd|fdd1|fdd2|cd|swaps|keys)=(.*)$', ln)
        if m:
            r[m[1]] = m[2]
        m = re.search(r'end picture from the stream t=(\d+)', ln)
        if m:
            r['dur'] = int(m[1])
        m = re.match(r'dur=(\d+)$', ln)
        if m:
            r['dur'] = int(m[1])
        m = re.match(r'\s*key t=[\d.]+ real=(\d+) @osd(fdd|reset)', ln)
        if m:
            r['osd'].append([int(m[1]) - 1, int(m[1]) + 40])
        m = re.search(r'OSD (mounted|reset).*real=(\d+)', ln)
        if m and r['osd']:
            r['osd'][-1][1] = int(m[2]) + 3
        if re.search(r'OSD ABORT|OSD REFUSED|MOUNT SKIPPED|RECORDING FROZE|capture BUSY|SNAP FAILED', ln):
            r['warn'].append(ln.strip()[:160])
    return r


def recipe_line(tag, r):
    return '|'.join([tag, r.get('hdd', ''), r.get('fdd1', ''), r.get('fdd2', ''), r.get('cd', ''), r.get('keys', ''),
                     '%d,99999' % r['dur'], r.get('swaps', '')])


def read_list(path):
    out = collections.OrderedDict()
    for ln in open(path):
        ln = ln.rstrip('\n')
        if ln.strip() and not ln.startswith('#'):
            out[ln.split('|')[0]] = ln
    return out


def cmd_scenario(a):
    run = a.run
    if a.takes:
        tk = json.load(open(a.takes))
        tags = list(tk)
        if a.select == 'newest':
            by = collections.defaultdict(list)
            for t, s in tk.items():
                by[s].append(t)
            num = lambda t: int((re.search(r'_rr(\d*)$', t) or [0, '1'])[1] or 1)
            tags = sorted(max(v, key=num) for v in by.values())
    else:
        tags = sorted(os.path.basename(f)[:-4] for f in glob.glob(os.path.join(run, 'caps', '*.mkv')))
    lines, info, skipped = [], {}, []
    for t in tags:
        p = os.path.join(run, 'shots', t, 'run.txt')
        if not os.path.exists(p) or not os.path.exists(os.path.join(run, 'caps', t + '.mkv')):
            skipped.append((t, 'no recording'))
            continue
        r = parse_run(open(p, errors='replace').read())
        if 'dur' not in r:
            skipped.append((t, 'no end picture time in run.txt'))
            continue
        ln = recipe_line(t, r)
        if MIDI.search(ln) and (not a.midi_card or a.card != a.midi_card):
            skipped.append((t, 'MIDI hardware (%s)' % (a.midi_card or 'pass --midi-card')))
            continue
        files = [x for x in ln.split('|')[1:5] if x] + [s.split('=', 1)[1] for s in r.get('swaps', '').split(',') if '=' in s]
        gone = [f for f in files if not os.path.isfile(f)]
        if gone:
            skipped.append((t, 'missing ' + gone[0]))
            continue
        lines.append(ln)
        info[t] = dict(card=r.get('card'), rbf_sha=r.get('rbf_sha'), dur=r['dur'])
    with open(a.out, 'w') as f:
        f.write(''.join(x + '\n' for x in lines))
    json.dump(dict(run=os.path.abspath(run), titles=info, skipped=skipped), open(a.out + '.json', 'w'), indent=1)
    secs = sum(v['dur'] for v in info.values())
    print('%d titles, %.1f h of recipe time (+ load and copy, ~15 s a title), %d left out' % (len(lines), secs / 3600, len(skipped)))
    for t, why in skipped:
        print('  left out %s: %s' % (t, why))
    return 0


# ------------------------------------------------------------------ pixels
def axis_grid(pos, cands):
    """(scale, phase) of one axis from the positions where the picture steps: the largest candidate scale whose
    steps all fall on one phase."""
    pos = np.asarray(pos)
    if len(pos) < 40:
        return None
    for s in sorted(cands, reverse=True):
        h = np.bincount(pos % s, minlength=s)
        if h.max() >= 0.99 * len(pos):
            return s, int(h.argmax())
    return 1, 0


def detect_grid(frames, default=(2, 2, 0, 0)):
    """Scaler blocks (sx, sy, ox, oy) of full-size captures. Each frame finds its own grid from where its picture
    steps and the most common grid wins, so a frame under the OSD or mid-fade does not decide it."""
    votes = collections.Counter()
    for f in frames:
        a = f.astype(np.int16)
        gx = axis_grid(np.nonzero((np.abs(np.diff(a, axis=1)).max(2) > EDGE).any(0))[0] + 1, (2, 3))
        gy = axis_grid(np.nonzero((np.abs(np.diff(a, axis=0)).max(2) > EDGE).any(1))[0] + 1, (2,))
        if gx and gy:
            votes[(gx[0], gy[0], gx[1], gy[1])] += 1
    if not votes:
        return list(default)
    best = max(votes.values())
    return [int(x) for x in max(k for k, v in votes.items() if v == best)]     # a tie: the larger blocks


def outside_osd(items, osd):
    """The (t, frame) items whose time is in no OSD window."""
    return [x for x in items if not any(a <= x[0] <= b for a, b in osd)]


def reduce(f, g):
    """One pixel per scaler block (the block's mean: a capture spreads a block by a few levels)."""
    sx, sy, ox, oy = g
    h, w = (f.shape[0] - oy) // sy, (f.shape[1] - ox) // sx
    b = f[oy:oy + h * sy, ox:ox + w * sx].reshape(h, sy, w, sx, 3).astype(np.uint16)
    return ((b.sum((1, 3)) + sy * sx // 2) // (sy * sx)).astype(np.uint8)


def frame_name(t):
    return 't%07.2f.png' % t


def write_set_title(out, tag, items, meta, grid_frames):
    """items: iterable of (t, full-size frame or None). Writes the reduced frames and meta.json."""
    d = os.path.join(out, tag)
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    g = meta.get('grid') or detect_grid(grid_frames)
    bb, frames = None, []
    for t, f in items:
        if f is None:
            continue
        n = reduce(f, g)
        Image.fromarray(n).save(os.path.join(d, frame_name(t)), compress_level=1)
        frames.append([round(t, 3), frame_name(t)])
        lit = np.argwhere(n.max(2) > BLACK)
        if len(lit):
            lo, hi = lit.min(0), lit.max(0) + 1
            bb = [lo[0], lo[1], hi[0], hi[1]] if bb is None else [min(bb[0], lo[0]), min(bb[1], lo[1]), max(bb[2], hi[0]), max(bb[3], hi[1])]
        canvas = n.shape[:2]
    if not frames:
        meta['error'] = 'no frames'
        canvas = (0, 0)
    meta.update(grid=g, canvas=list(map(int, canvas)), bbox=[int(x) for x in bb] if bb else None, frames=frames)
    json.dump(meta, open(os.path.join(d, 'meta.json'), 'w'), indent=1)
    return meta


# ------------------------------------------------------------------ extract (recordings)
def sample_times(start, end, fps, jitter, seed):
    """A frame every 1/fps s, each moved by up to +-jitter/fps at random (seeded): no animation period can stay
    in phase with the sampling, so neither run sees only one phase of a blink."""
    rng = np.random.default_rng(int(hashlib.sha256(seed.encode()).hexdigest()[:16], 16))
    t = np.arange(start, end, 1.0 / fps)
    t = t + rng.uniform(-jitter, jitter, len(t)) / fps
    return [round(float(x), 3) for x in t if start <= x < end]


def ffgrab(mkv, t, vflip):
    vf = ['-vf', 'vflip'] if vflip else []
    r = subprocess.run(['ffmpeg', '-nostdin', '-v', 'error', '-threads', '1', '-ss', '%.3f' % t, '-i', mkv, '-an',
                        '-frames:v', '1'] + vf + ['-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'], capture_output=True).stdout
    return np.frombuffer(r, np.uint8).reshape(1080, 1920, 3) if len(r) == 1080 * 1920 * 3 else None


def extract_one(job):
    tag, run, out, fps, start, vflip, threads, jitter, seed = job
    mkv = os.path.join(run, 'caps', tag + '.mkv')
    st = os.stat(mkv)
    key = [st.st_size, int(st.st_mtime), fps, start, vflip, jitter, seed]
    try:
        if json.load(open(os.path.join(out, tag, 'meta.json')))['key'] == key:
            return tag, 'cached'
    except (OSError, ValueError, KeyError):
        pass
    rt = os.path.join(run, 'shots', tag, 'run.txt')
    r = parse_run(open(rt, errors='replace').read()) if os.path.exists(rt) else {'osd': [], 'warn': []}
    g = open(os.path.join(run, 'caps', tag + '.gaps')).read() if os.path.exists(os.path.join(run, 'caps', tag + '.gaps')) else ''
    m = re.search(r'span=([\d.]+)', g)
    span = float(m[1]) if m else float(subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of',
                                                        'csv=p=0', mkv], capture_output=True, text=True).stdout or 0)
    end = min(span, r.get('dur', span) + 1.0) - 0.3
    times = sample_times(start, end, fps, jitter, '%s/%d' % (tag, seed))
    with ThreadPoolExecutor(threads) as ex:
        pick = [t for t, _ in outside_osd([(t, None) for t in times], r['osd'])] or times
        sample = [f for f in ex.map(lambda t: ffgrab(mkv, t, vflip), pick[::max(1, len(pick) // 16)]) if f is not None]
        meta = dict(tag=tag, source=mkv, key=key, card=r.get('card'), rbf_sha=r.get('rbf_sha'), dur=r.get('dur'),
                    osd=r['osd'], warn=r['warn'], fps=fps)
        meta = write_set_title(out, tag, zip(times, ex.map(lambda t: ffgrab(mkv, t, vflip), times)), meta, sample)
    if os.path.exists(rt):
        shutil.copy2(rt, os.path.join(out, tag, 'run.txt'))
    return tag, '%d frames, grid %s' % (len(meta['frames']), meta['grid'])


def cmd_extract(a):
    tags = a.tags or (list(read_list(a.list)) if a.list else
                      sorted(os.path.basename(f)[:-4] for f in glob.glob(os.path.join(a.run, 'caps', '*.mkv'))))
    os.makedirs(a.out, exist_ok=True)
    jobs = [(t, a.run, a.out, a.fps, a.start, a.vflip, a.threads, a.jitter, a.seed) for t in tags]
    with ProcessPoolExecutor(a.jobs) as ex:
        for i, (t, msg) in enumerate(ex.map(extract_one, jobs)):
            print('[%d/%d] %s %s' % (i + 1, len(jobs), t, msg), flush=True)
    return 0


# ------------------------------------------------------------------ ingest (captured stills)
def ingest_one(job):
    tag, raw, out = job
    d = os.path.join(raw, tag)
    kv = dict(re.findall(r'(\w+)=(\S+)', open(os.path.join(d, 'load.txt')).read()))
    t0 = float(kv['load_epoch']) + float(kv.get('clock_offset', 0))
    rows = [ln.split() for ln in open(os.path.join(d, 'times.tsv')) if ln.strip()]
    items = [(float(e) - t0, os.path.join(d, f)) for f, e in rows]
    rt = os.path.join(d, 'run.txt')
    r = parse_run(open(rt, errors='replace').read()) if os.path.exists(rt) else {'osd': [], 'warn': []}
    load = lambda p: np.asarray(Image.open(p).convert('RGB')) if os.path.exists(p) else None
    pick = outside_osd(items, r['osd']) or items
    sample = [load(p) for _, p in pick[::max(1, len(pick) // 16)]]
    warn = list(r['warn'])
    if os.path.exists(os.path.join(d, 'snap.log')):
        warn += [ln.strip()[:160] for ln in open(os.path.join(d, 'snap.log'), errors='replace') if 'FAIL' in ln][:5]
    meta = dict(tag=tag, source=d, card=r.get('card'), rbf_sha=r.get('rbf_sha'), dur=r.get('dur'), osd=r['osd'], warn=warn)
    meta = write_set_title(out, tag, ((t, load(p)) for t, p in items), meta, [s for s in sample if s is not None])
    if os.path.exists(rt):
        shutil.copy2(rt, os.path.join(out, tag, 'run.txt'))
    return tag, '%d frames, grid %s' % (len(meta['frames']), meta['grid'])


def cmd_ingest(a):
    tags = a.tags or sorted(os.path.basename(os.path.dirname(f)) for f in glob.glob(os.path.join(a.raw, '*', 'times.tsv')))
    os.makedirs(a.out, exist_ok=True)
    with ProcessPoolExecutor(a.jobs) as ex:
        for t, msg in ex.map(ingest_one, [(t, a.raw, a.out) for t in tags]):
            print(t, msg, flush=True)
    return 0


# ------------------------------------------------------------------ compare
class Side:
    """One set's frames of one title, loaded on demand."""

    def __init__(self, setdir, tag):
        self.dir = os.path.join(setdir, tag)
        self.meta = json.load(open(os.path.join(self.dir, 'meta.json')))
        self.t = np.array([f[0] for f in self.meta['frames']], float)
        self.files = [f[1] for f in self.meta['frames']]
        self.cache = {}

    def full(self, i):
        if i not in self.cache:
            self.cache[i] = np.asarray(Image.open(os.path.join(self.dir, self.files[i])).convert('RGB'))
        return self.cache[i]

    def drop(self, keep):
        for i in [i for i in self.cache if i not in keep]:
            del self.cache[i]

    def mean(self, n=40):
        idx = np.unique(np.linspace(0, len(self.t) - 1, min(n, len(self.t))).astype(int))
        return np.mean([self.full(i).astype(np.float32).mean(2) for i in idx], 0)


def best_shift(mo, mn, radius=SHIFT):
    """(dy, dx): new pixel (y, x) shows old pixel (y + dy, x + dx). The centred offset +- radius, least mean
    difference over the overlap; ties go to the smallest move."""
    cy, cx = (mo.shape[0] - mn.shape[0]) // 2, (mo.shape[1] - mn.shape[1]) // 2
    best = None
    for dy in range(cy - radius, cy + radius + 1):
        for dx in range(cx - radius, cx + radius + 1):
            y0, x0 = max(0, dy), max(0, dx)
            y1, x1 = min(mo.shape[0], mn.shape[0] + dy), min(mo.shape[1], mn.shape[1] + dx)
            if y1 - y0 < mo.shape[0] // 2 or x1 - x0 < mo.shape[1] // 2:
                continue
            d = float(np.abs(mo[y0:y1, x0:x1] - mn[y0 - dy:y1 - dy, x0 - dx:x1 - dx]).mean())
            k = (round(d, 3), abs(dy - cy) + abs(dx - cx))
            if best is None or k < best[0]:
                best = (k, dy, dx)
    return best[1], best[2]


def region(o, n, dy, dx):
    """The compared rectangle in old coordinates: both pictures' lit areas, inside both canvases."""
    bo, bn = o.meta['bbox'], n.meta['bbox']
    boxes = [b for b in (bo, [bn[0] + dy, bn[1] + dx, bn[2] + dy, bn[3] + dx] if bn else None) if b]
    ch, cw = o.meta['canvas']
    nh, nw = n.meta['canvas']
    lo_y, lo_x, hi_y, hi_x = max(0, dy), max(0, dx), min(ch, nh + dy), min(cw, nw + dx)
    if not boxes:
        return lo_y, lo_x, hi_y, hi_x
    y0, x0 = max(lo_y, min(b[0] for b in boxes)), max(lo_x, min(b[1] for b in boxes))
    y1, x1 = min(hi_y, max(b[2] for b in boxes)), min(hi_x, max(b[3] for b in boxes))
    return (y0, x0, y1, x1) if y1 > y0 and x1 > x0 else (lo_y, lo_x, hi_y, hi_x)


class Pair:
    """Both sides of a title on one grid: old frames through the level table, both cut to one region. Frames are
    kept as int16 (and a 4x4-block mean for the coarse search) while the time window needs them."""

    def __init__(self, oldset, newset, tag, lut=None):
        self.o, self.n = Side(oldset, tag), Side(newset, tag)
        self.dy, self.dx = best_shift(self.o.mean(), self.n.mean())
        self.o.cache.clear()
        self.n.cache.clear()
        self.reg = region(self.o, self.n, self.dy, self.dx)
        self.lut = lut
        self.memo = {}

    def side(self, s):
        return self.o if s == 'o' else self.n

    def planes(self, s, i):
        """The frame cut to the region as three uint8 planes; old frames through the level table."""
        y0, x0, y1, x1 = self.reg
        if s == 'o':
            a = self.o.full(i)[y0:y1, x0:x1].transpose(2, 0, 1)
            if self.lut is not None:
                a = np.stack([self.lut[c][a[c]] for c in range(3)])
        else:
            a = self.n.full(i)[y0 - self.dy:y1 - self.dy, x0 - self.dx:x1 - self.dx].transpose(2, 0, 1)
        return np.ascontiguousarray(a)

    def pic(self, s, i):
        """The frame as shown in the report (height, width, RGB)."""
        return np.ascontiguousarray(self.planes(s, i).transpose(1, 2, 0))

    def get(self, s, i):
        """(int16 planes, coarse 8x8-block means as one vector), computed once while in the window."""
        k = (s, i)
        if k not in self.memo:
            a = self.planes(s, i)
            self.side(s).cache.pop(i, None)
            h, w = a.shape[1] // 8 * 8, a.shape[2] // 8 * 8
            self.memo[k] = (a.astype(np.int16), a[:, :h, :w].reshape(3, h // 8, 8, w // 8, 8).mean((2, 4), dtype=np.float32).ravel())
        return self.memo[k]

    def nearest(self, s, i, cand):
        """The other side's candidates ordered by coarse distance to frame i of side s: [(distance, j)]."""
        o = 'n' if s == 'o' else 'o'
        ci = self.get(s, i)[1]
        d = np.abs(np.stack([self.get(o, j)[1] for j in cand]) - ci).mean(1)
        return sorted(zip(d.tolist(), [int(j) for j in cand]))

    def forget_before(self, t):
        self.memo = {k: v for k, v in self.memo.items() if self.side(k[0]).t[k[1]] >= t}


def score(a, b, level):
    """Share of pixels whose largest channel difference exceeds level (a, b: int16 planes)."""
    d = np.abs(a - b)
    return float(np.count_nonzero(np.maximum(np.maximum(d[0], d[1]), d[2]) > level)) / d[0].size


def valid_times(side, other, start, window):
    """Frames compared: after start, outside both sides' OSD windows (the other's widened by the window)."""
    ok = side.t >= start
    for a, b in side.meta.get('osd', []):
        ok &= ~((side.t >= a) & (side.t <= b))
    for a, b in other.meta.get('osd', []):
        ok &= ~((side.t >= a - window) & (side.t <= b + window))
    return ok


def match_frames(p, opt):
    """Every compared frame of both sides against the other side's frames within the window, in one sweep in time
    (so each frame is decoded once)."""
    ev = []
    for src in 'on':
        me, other = p.side(src), p.side('n' if src == 'o' else 'o')
        ev += [(me.t[i], src, i) for i in np.nonzero(valid_times(me, other, opt.start, opt.window))[0]]
    near = {s: 2.0 * float(np.median(np.diff(p.side(s).t))) if len(p.side(s).t) > 1 else 0.0 for s in 'on'}
    res = []
    for t, src, i in sorted(ev):
        osrc = 'n' if src == 'o' else 'o'
        me, other = p.side(src), p.side(osrc)
        cand = np.nonzero(np.abs(other.t - t) <= opt.window)[0]
        if not len(cand):
            continue
        p.forget_before(t - opt.window - 2)
        a = p.get(src, i)[0]
        cd = p.nearest(src, i, cand)
        best = min((score(a, p.get(osrc, j)[0], opt.level), j) for _, j in cd[:3])
        base = 0.0
        if best[0] > opt.area:      # the frame's own change over its neighbours: only needed for a candidate
            selfs = [score(a, p.get(src, k)[0], opt.level) for k in (i - 1, i + 1)
                     if 0 <= k < len(me.t) and abs(me.t[k] - t) <= near[src]]
            base = max(selfs) if selfs else 0.0     # the larger: a fade or a cut between samples is change too
        bad = best[0] > opt.area and best[0] > 2 * base
        res.append(dict(side=src, i=int(i), t=float(t), j=int(best[1]), tj=float(other.t[best[1]]),
                        score=best[0], base=base, bad=bool(bad)))
    p.memo = {}
    return res


def coarse_pairs(p, opt, n=48):
    """Up to n old frames spread over the title, each with its closest new frame (coarse) within +-1 s."""
    ok = np.nonzero(valid_times(p.o, p.n, opt.start, opt.window))[0]
    out = []
    for i in ok[np.unique(np.linspace(0, len(ok) - 1, min(n, len(ok))).astype(int))] if len(ok) else []:
        cand = np.nonzero(np.abs(p.n.t - p.o.t[i]) <= 1.0)[0]
        if not len(cand):
            continue
        d, j = p.nearest('o', i, cand)[0]
        out.append((d, int(i), j))
        p.memo = {}
    return sorted(out)


def pass1(job):
    """Alignment and level histograms (old value -> new value, per channel) of the best coarse pairs."""
    oldset, newset, tag, opt = job
    try:
        p = Pair(oldset, newset, tag)
    except Exception as e:      # a title without frames, an unreadable file: reported, the run goes on
        return tag, None, None, None, '%s: %s' % (type(e).__name__, e)
    hist = np.zeros((3, 256, 256), np.int64)
    n = 0
    for _, i, j in coarse_pairs(p, opt):
        a, b = p.pic('o', i)[::2, ::2], p.pic('n', j)[::2, ::2]
        if a.max() <= BLACK:
            continue
        n += 1
        if n > 6:
            break
        for c in range(3):
            hist[c] += np.bincount(a[..., c].astype(np.int64).ravel() * 256 + b[..., c].ravel(), minlength=65536).reshape(256, 256)
    return tag, (p.dy, p.dx), hist, (p.o.meta.get('card'), p.n.meta.get('card')), None


VOTE = 1e12


def title_votes(hist, min_count=100):
    """One title's level histogram as one vote per old level, for that level's most frequent new level: the table is
    then a majority of titles, so a title whose own colours changed cannot teach the device curve its change.
    Ties go to the level with more pixels: a vote weighs VOTE, more than every title's pixels together."""
    v = hist.astype(np.float64)
    for c in range(3):
        known = np.nonzero(hist[c].sum(1) >= min_count)[0]
        v[c, known, hist[c][known].argmax(1)] += VOTE
    return v


def make_lut(hist, min_count=VOTE):
    """Per channel: each old level -> the new level most titles vote for; levels no title saw are interpolated."""
    lut = np.zeros((3, 256), np.uint8)
    for c in range(3):
        n = hist[c].sum(1)
        known = np.nonzero(n >= min_count)[0]       # levels with at least one vote
        if len(known) == 0:
            lut[c] = np.arange(256)
            continue
        vals = hist[c][known].argmax(1).astype(float)
        x = np.arange(256)
        v = np.interp(x, known, vals)
        v[x < known[0]] = x[x < known[0]] + (vals[0] - known[0])     # outside the data: keep the nearest offset
        v[x > known[-1]] = x[x > known[-1]] + (vals[-1] - known[-1])
        lut[c] = np.clip(np.round(v), 0, 255).astype(np.uint8)
    return lut


def compose(old, new, level, label):
    """old | new | difference (new dimmed, differing pixels red), one row, with a label above."""
    h, w = old.shape[:2]
    d = np.abs(old.astype(np.int16) - new.astype(np.int16)).max(2) > level
    dm = (new.astype(np.float32) * 0.35).astype(np.uint8)
    dm[d] = (255, 0, 0)
    W = Image.new('RGB', (3 * w + 8, h + 14), (24, 24, 40))
    for k, a in enumerate((old, new, dm)):
        W.paste(Image.fromarray(np.ascontiguousarray(a)), (k * (w + 4), 14))
    ImageDraw.Draw(W).text((2, 1), label, fill=(255, 255, 0))
    return W


def pass2(job):
    oldset, newset, tag, lut, opt, outdir = job
    p = Pair(oldset, newset, tag, lut)
    rows = match_frames(p, opt)
    bad = [r for r in rows if r['bad']]
    sc = sorted(r['score'] for r in rows)
    res = dict(tag=tag, shift=[p.dy, p.dx], compared=len(rows), bad=len(bad),
               p90=sc[int(0.9 * (len(sc) - 1))] if sc else 0.0, max=sc[-1] if sc else 0.0,
               first_bad=min((r['t'] for r in bad), default=None),
               old_card=p.o.meta.get('card'), new_card=p.n.meta.get('card'), region=list(map(int, p.reg)),
               warn=p.n.meta.get('warn', []), old_frames=len(p.o.t), new_frames=len(p.n.t),
               motion=float(np.median([r['base'] for r in rows])) if rows else 0.0)
    res['bad_frac'] = res['bad'] / max(1, res['compared'])
    run = 0
    for side in 'on':                   # the longest run of consecutive bad frames in one run's own order
        k = 0
        for r in sorted((r for r in rows if r['side'] == side), key=lambda r: r['t']):
            k = k + 1 if r['bad'] else 0
            run = max(run, k)
    res['run'] = run
    if bad and outdir:
        pick = sorted(bad, key=lambda r: -r['score'])[:3]
        first = min(bad, key=lambda r: r['t'])
        if first not in pick:
            pick.append(first)
        os.makedirs(os.path.join(outdir, 'pairs'), exist_ok=True)
        res['pictures'] = []
        for k, r in enumerate(sorted(pick, key=lambda r: r['t'])):
            i, j = (r['i'], r['j']) if r['side'] == 'o' else (r['j'], r['i'])
            im = compose(p.pic('o', i), p.pic('n', j), opt.level, '%s  old t=%.1f | new t=%.1f | %.2f%% of pixels differ (moving %.2f%%)' % (
                tag, p.o.t[i], p.n.t[j], 100 * r['score'], 100 * r['base']))
            f = 'pairs/%s-%d.png' % (tag, k)
            im.save(os.path.join(outdir, f))
            res['pictures'].append(f)
    return res


def cmd_compare(a):
    old_tags = {os.path.basename(os.path.dirname(f)) for f in glob.glob(os.path.join(a.old, '*', 'meta.json'))}
    new_tags = {os.path.basename(os.path.dirname(f)) for f in glob.glob(os.path.join(a.new, '*', 'meta.json'))}
    tags = sorted(old_tags & new_tags)
    if a.tags:
        tags = [t for t in tags if t in set(a.tags)]
    os.makedirs(a.out, exist_ok=True)
    shutil.rmtree(os.path.join(a.out, 'pairs'), ignore_errors=True)
    say = (lambda *x: None) if a.quiet else (lambda *x: print(*x, flush=True))
    hist, shifts, errors = {}, {}, {}
    with ProcessPoolExecutor(a.jobs) as ex:
        for tag, sh, h, cards, err in ex.map(pass1, [(a.old, a.new, t, a) for t in tags]):
            if err:
                errors[tag] = err
                continue
            shifts[tag] = tuple(sh)
            hist[cards] = hist.get(cards, 0) + title_votes(h)
    tags = [t for t in tags if t not in errors]
    luts = {k: (make_lut(h) if not a.no_levels else np.tile(np.arange(256, dtype=np.uint8), (3, 1))) for k, h in hist.items()}
    mode = collections.Counter(shifts.values()).most_common(1)[0][0] if shifts else (0, 0)
    say('pass 1: %d titles, common shift %s, level tables for %s' % (len(tags), mode, sorted(map(str, luts))))
    cards, grids = {}, {}
    for t in tags:
        m1, m2 = json.load(open(os.path.join(a.old, t, 'meta.json'))), json.load(open(os.path.join(a.new, t, 'meta.json')))
        cards[t] = (m1.get('card'), m2.get('card'))
        if m1.get('grid', [0, 0])[:2] != m2.get('grid', [0, 0])[:2]:
            grids[t] = 'scaler blocks differ: old %s, new %s' % (m1.get('grid'), m2.get('grid'))
    res = []
    with ProcessPoolExecutor(a.jobs) as ex:
        for r in ex.map(pass2, [(a.old, a.new, t, luts[cards[t]], a, a.out) for t in tags]):
            r['shift_differs'] = tuple(r['shift']) != tuple(mode)
            r['differs'] = r['run'] >= a.min_run or r['shift_differs'] or r['tag'] in grids
            if r['tag'] in grids:
                r['warn'] = [grids[r['tag']]] + list(r['warn'])
            res.append(r)
            say('%-40s %s bad %d/%d p90 %.4f' % (r['tag'], 'DIFFERS' if r['differs'] else 'same   ', r['bad'], r['compared'], r['p90']))
    res.sort(key=lambda r: (not r['differs'], -r['bad_frac'], -r['p90']))
    only_old, only_new = sorted(old_tags - new_tags), sorted(new_tags - old_tags)
    write_report(a, res, luts, mode, only_old, only_new, errors)
    nd = sum(r['differs'] for r in res)
    print('%d titles compared, %d differ, %d only in the old set, %d only in the new set, %d unreadable -> %s' % (
        len(res), nd, len(only_old), len(only_new), len(errors), os.path.join(a.out, 'index.html')))
    return 0


def write_report(a, res, luts, mode, only_old, only_new, errors):
    with open(os.path.join(a.out, 'ranked.tsv'), 'w') as f:
        f.write('rank\ttag\tdiffers\trun\tbad\tcompared\tp90\tmax\tfirst_bad_t\tshift\tmotion\told_card\twarnings\n')
        for k, r in enumerate(res):
            f.write('%d\t%s\t%d\t%d\t%d\t%d\t%.4f\t%.4f\t%s\t%d,%d\t%.4f\t%s\t%s\n' % (
                k + 1, r['tag'], r['differs'], r['run'], r['bad'], r['compared'], r['p90'], r['max'],
                '' if r['first_bad'] is None else '%.1f' % r['first_bad'], r['shift'][0], r['shift'][1], r['motion'],
                r['old_card'], ' / '.join(r['warn'])))
    differ = [r['tag'] for r in res if r['differs']]
    open(os.path.join(a.out, 'differ.txt'), 'w').write(''.join(t + '\n' for t in differ))
    if a.list:
        L = read_list(a.list)
        open(os.path.join(a.out, 'rerecord.txt'), 'w').write(''.join(L[t] + '\n' for t in differ if t in L))
    json.dump(dict(old=os.path.abspath(a.old), new=os.path.abspath(a.new), window=a.window, level=a.level, area=a.area,
                   min_run=a.min_run, common_shift=list(mode), only_old=only_old, only_new=only_new, errors=errors,
                   levels={'%s->%s' % k: {c: v.tolist() for c, v in zip('rgb', l)} for k, l in luts.items()},
                   titles=res), open(os.path.join(a.out, 'summary.json'), 'w'), indent=1)
    e = html.escape
    rows = []
    for k, r in enumerate(res):
        pics = ''.join('<a href="%s"><img src="%s" loading="lazy"></a>' % (e(p), e(p)) for p in r.get('pictures', []))
        why = []
        if r['bad']:
            why.append('%d of %d frames differ, first at %s s' % (r['bad'], r['compared'], '%.1f' % r['first_bad']))
        if r['shift_differs']:
            why.append('picture offset %s, the run\'s is %s' % (tuple(r['shift']), tuple(mode)))
        rows.append('<tr class="%s"><td>%d</td><td><b>%s</b><br>%s<br><small>old card %s, moving %.2f%%</small>%s</td>'
                    '<td>%s</td></tr>' % ('d' if r['differs'] else 's', k + 1, e(r['tag']), e('; '.join(why) or 'same'),
                                          e(str(r['old_card'])), 100 * r['motion'],
                                          ''.join('<br><small class="w">%s</small>' % e(w) for w in r['warn']), pics))
    extra = ''.join('<p>%s: %s</p>' % (e(h), e(', '.join(v))) for h, v in (
        ('Only in the old set (not captured)', only_old), ('Only in the new set', only_new),
        ('Unreadable', ['%s (%s)' % kv for kv in errors.items()])) if v)
    page = """<!DOCTYPE html><html><head><meta charset="utf-8"><title>gallery diff</title><style>
body{font:14px sans-serif;background:#16161e;color:#ddd;margin:16px} table{border-collapse:collapse;width:100%%}
td{border-top:1px solid #333;padding:6px;vertical-align:top} tr.s{opacity:.55} img{max-width:960px;display:block;margin:2px 0}
.w{color:#f96} b{color:#fff}</style></head><body>
<h1>Gallery diff</h1><p>old <code>%s</code><br>new <code>%s</code></p>
<p>%d titles compared, <b>%d differ</b>. A frame differs when more than %.2f%% of its pixels change by more than %d levels
against the best frame of the other run within &plusmn;%g s, and by more than twice its own change over half a second.
A title differs with %d such frames in a row, or when its picture sits at another offset than the run's %s.
Pictures: old | new | difference (red).</p>%s
<table>%s</table></body></html>""" % (e(os.path.abspath(a.old)), e(os.path.abspath(a.new)), len(res),
                                       sum(r['differs'] for r in res), 100 * a.area, a.level, a.window, a.min_run,
                                       e(str(tuple(mode))), extra, '\n'.join(rows))
    open(os.path.join(a.out, 'index.html'), 'w').write(page)


# ------------------------------------------------------------------ selftest
def synth_native(k, t, change=None):
    """A 320x200 core picture (small, so the test runs fast) for title k at time t: panels in 16-colour levels,
    text-like rows, a marker that steps every 6 s, and on title 1 a sprite in continuous motion."""
    rng = np.random.default_rng(k)
    a = np.zeros((200, 320, 3), np.uint8)
    for _ in range(12):
        y, x, h, w = rng.integers(0, 180), rng.integers(0, 300), rng.integers(4, 40), rng.integers(4, 60)
        a[y:y + h, x:x + w] = rng.integers(0, 16, 3) * 17
    for y in range(20, 180, 12):
        a[y, 20:300:3] = 255
    phase = int(t) // 6
    a[100:108, 50 + 20 * phase:58 + 20 * phase] = (255, 255, 0)
    if k == 1:
        x = int(10 + 30 * t) % 300
        a[150:166, x:x + 16] = (0, 255, 255)
    if change == 'rect' and t >= 10:
        a[50:70, 150:210] = (170, 0, 170)
    if change == 'blip' and 20.0 <= t < 20.5:      # a sprite seen in one still only
        a[50:70, 150:210] = (170, 0, 170)
    if change == 'pal':                             # one gun three steps darker where it is brightest
        a[..., 0][a[..., 0] == 255] = 204
    if change == 'down':
        a = np.concatenate([np.zeros((1, 320, 3), np.uint8), a[:-1]])
    return a


def synth_capture(native, levels=None):
    """A capture of it: 2x2 blocks at an odd offset (161, 71) in 960x540; a device's level curve; a 256-colour-like
    spread of a block by 2 levels."""
    f = np.zeros((540, 960, 3), np.uint8)
    f[71:471, 161:801] = native.repeat(2, 0).repeat(2, 1)
    if levels:
        f = np.clip(np.round(f.astype(np.float32) * levels[0] + levels[1]), 0, 255).astype(np.uint8)
        f[72:471:2, 162:801:2] = np.clip(f[72:471:2, 162:801:2].astype(np.int16) + 2, 0, 255).astype(np.uint8)
    return f


def selftest():
    tmp = tempfile.mkdtemp(prefix='gallery_diff_')
    ok = True

    def check(cond, msg):
        nonlocal ok
        print(('ok   ' if cond else 'FAIL ') + msg)
        ok &= bool(cond)
    try:
        # axis and grid detection
        check(axis_grid(list(range(0, 400, 2)), (2, 3)) == (2, 0), 'axis_grid: even steps -> scale 2 phase 0')
        check(axis_grid(list(range(1, 600, 3)), (2, 3)) == (3, 1), 'axis_grid: steps every 3 from 1 -> scale 3 phase 1')
        check(axis_grid(list(range(0, 400)), (2, 3)) == (1, 0), 'axis_grid: steps everywhere -> scale 1')
        st = sample_times(4, 64, 2, 0.4, 'x/0')
        gaps = np.diff(st)
        check(st == sample_times(4, 64, 2, 0.4, 'x/0') and st != sample_times(4, 64, 2, 0.4, 'x/1'),
              'sample_times: the same seed gives the same times, another seed others')
        check(all(4 <= x < 64 for x in st) and gaps.min() > 0.05 and gaps.max() < 0.95 and len(set(np.round(np.array(st) % 0.5, 2))) > 20,
              'sample_times: 2 a second within the span, in order, in no fixed phase')
        n0 = synth_native(0, 0)
        g = detect_grid([synth_capture(n0)])
        check(g == [2, 2, 1, 1], 'detect_grid: 2x2 blocks from (161, 71): %s' % g)
        osd = synth_capture(n0)
        osd[100:300, 301:700:3] = 255                   # an overlay on no block grid
        g = detect_grid([osd, synth_capture(n0), synth_capture(synth_native(1, 5))])
        check(g == [2, 2, 1, 1], 'detect_grid: one frame under an overlay does not decide the grid: %s' % g)
        check(np.array_equal(reduce(synth_capture(n0), g)[35:235, 80:400], n0), 'reduce restores the core picture')
        check(best_shift(n0.mean(2).astype(np.float32), np.roll(n0, (2, -3), (0, 1)).mean(2).astype(np.float32)) == (-2, 3),
              'best_shift finds a moved picture')

        # three titles: 0 static, 1 moving, 2 static; stills as the capture session writes them
        def raw(root, change=None, delay=0.0, phase=0.0, rate=2.0, levels=None, shift_title=None):
            for k in range(3):
                d = os.path.join(root, 'title%d' % k)
                os.makedirs(d)
                load = 1000.0
                open(os.path.join(d, 'load.txt'), 'w').write('load_epoch=%.3f\nclock_offset=0\n' % load)
                open(os.path.join(d, 'run.txt'), 'w').write('tag=title%d card=%s rbf_sha=x exact=1\nkeys=0:@exact\n'
                                                            '  end picture from the stream t=30\n' % (k, 'dev%s' % (levels is not None)))
                with open(os.path.join(d, 'times.tsv'), 'w') as f:
                    for i in range(int(30 * rate)):
                        t = i / rate + phase            # the still's time; the guest runs `delay` s late
                        ch = change if (change and k == 2) else ('down' if shift_title == k else None)
                        Image.fromarray(synth_capture(synth_native(k, t - delay, ch), levels)).save(os.path.join(d, '%05d.png' % i), compress_level=1)
                        f.write('%05d.png %.3f\n' % (i, load + t))

        def run_case(name, **kw):
            r, s = os.path.join(tmp, name + '-raw'), os.path.join(tmp, name + '-set')
            raw(r, **kw)
            cmd_ingest(argparse.Namespace(raw=r, out=s, jobs=2, tags=[]))
            return s

        base = run_case('old')
        same = run_case('same', delay=1.3, phase=0.25, levels=(0.8, 30))
        rect = run_case('rect', change='rect', phase=0.25, levels=(0.8, 30))
        down = run_case('down', shift_title=0, phase=0.25)
        blip = run_case('blip', change='blip', phase=0.25)
        pal = run_case('pal', change='pal', phase=0.25, levels=(0.8, 30))

        def cmp(new, name, **over):
            o = dict(old=base, new=new, out=os.path.join(tmp, 'rep-' + name), window=5.0, level=16, area=0.001, min_run=2,
                     start=4.0, jobs=2, list=None, tags=[], no_levels=False, quiet=True)
            o.update(over)
            cmd_compare(argparse.Namespace(**o))
            return {r['tag']: r for r in json.load(open(os.path.join(o['out'], 'summary.json')))['titles']}
        r = cmp(base, 'self')
        check(not any(x['differs'] for x in r.values()) and all(x['bad'] == 0 for x in r.values()), 'old against old: no differences')
        r = cmp(same, 'timing')
        check(not any(x['differs'] for x in r.values()),
              'the guest 1.3 s late, stills a quarter second off, another level curve and block spread: no differences %s'
              % {t: x['bad'] for t, x in r.items()})
        r = cmp(same, 'nolevels', no_levels=True)
        check(all(x['differs'] for x in r.values()), 'the same without the level table: every title differs')
        r = cmp(rect, 'rect')
        check(r['title2']['differs'] and not r['title0']['differs'] and not r['title1']['differs'],
              'a rectangle drawn from 10 s on title2: only title2 differs')
        check(r['title2']['first_bad'] is not None and 10 <= r['title2']['first_bad'] <= 11,
              'its first differing frame is at ~10 s: %s' % r['title2']['first_bad'])
        check(os.path.exists(os.path.join(tmp, 'rep-rect', 'pairs', 'title2-0.png')), 'side-by-side pictures written')
        r = cmp(blip, 'blip')
        check(not any(x['differs'] for x in r.values()),
              'a sprite in one still of title2: no title differs (%d bad frames)' % r['title2']['bad'])
        r = cmp(pal, 'pal')
        check(r['title2']['differs'] and not r['title0']['differs'] and not r['title1']['differs'],
              'red 255 -> 204 on title2 under another level curve: only title2 differs (the table follows the titles)')
        r = cmp(down, 'down')
        check(r['title0']['differs'] and r['title0']['shift_differs'] and not r['title1']['differs'],
              'title0 one line lower: it differs by its offset, the others do not')
        check(os.path.exists(os.path.join(tmp, 'rep-down', 'index.html')), 'report written')
    finally:
        if not os.environ.get('GDIFF_KEEP'):
            shutil.rmtree(tmp, ignore_errors=True)
    print('selftest', 'PASSED' if ok else 'FAILED')
    return 0 if ok else 1


def main(argv=None):
    if argv is None:
        argv = sys.argv[1:]
    if argv == ['--selftest']:
        return selftest()
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sp = ap.add_subparsers(dest='cmd', required=True)
    s = sp.add_parser('scenario')
    s.add_argument('--run', required=True)
    s.add_argument('--takes')
    s.add_argument('--select', choices=('newest', 'all'), default='newest')
    s.add_argument('--card', default='mister')
    s.add_argument('--midi-card', default=os.environ.get('GALLERY_MIDI_CARD', ''),
                   help='card name with external MIDI hardware (or set GALLERY_MIDI_CARD)')
    s.add_argument('--out', required=True)
    s = sp.add_parser('extract')
    s.add_argument('--run', required=True)
    s.add_argument('--out', required=True)
    s.add_argument('--list')
    s.add_argument('--fps', type=float, default=2.0)
    s.add_argument('--start', type=float, default=4.0)
    s.add_argument('--vflip', action='store_true')
    s.add_argument('--jitter', type=float, default=0.4, help='each time moved by up to +-JITTER/fps (0: a fixed grid)')
    s.add_argument('--seed', type=int, default=0)
    s.add_argument('-j', '--jobs', type=int, default=4)
    s.add_argument('--threads', type=int, default=3, help='ffmpeg seeks at once per title')
    s.add_argument('tags', nargs='*')
    s = sp.add_parser('ingest')
    s.add_argument('--raw', required=True)
    s.add_argument('--out', required=True)
    s.add_argument('-j', '--jobs', type=int, default=6)
    s.add_argument('tags', nargs='*')
    s = sp.add_parser('compare')
    s.add_argument('old')
    s.add_argument('new')
    s.add_argument('--out', required=True)
    s.add_argument('--window', type=float, default=5.0)
    s.add_argument('--level', type=int, default=16, help='a pixel differs by more than this (16-colour step: 17)')
    s.add_argument('--area', type=float, default=0.001, help='share of pixels that makes a frame bad')
    s.add_argument('--min-run', type=int, default=2, help='consecutive bad frames that make a title differ')
    s.add_argument('--start', type=float, default=4.0)
    s.add_argument('--list')
    s.add_argument('--no-levels', action='store_true')
    s.add_argument('--quiet', action='store_true')
    s.add_argument('-j', '--jobs', type=int, default=6)
    s.add_argument('--tags', nargs='*', default=[])
    a = ap.parse_args(argv)
    return {'scenario': cmd_scenario, 'extract': cmd_extract, 'ingest': cmd_ingest, 'compare': cmd_compare}[a.cmd](a)


if __name__ == '__main__':
    sys.exit(main())
