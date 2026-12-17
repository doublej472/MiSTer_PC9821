#!/usr/bin/env python3
"""xaud_hfwide.py - XE10B /HF's PCM rows read above 20 kHz: where the images of each tone sit.

xauto_audio.py reads the HF rows to 20 kHz. A recording made at 192 kHz also carries what an
interpolating DAC leaves near 44100 Hz, near 8 fs and near 33075 Hz, which tells whether the board
holds each sample at its rate (images at k fs +- f0 at the hold's sinc) or oversamples it. For every
PCM row this prints the level, in dB re the row's tone, at k * 44100 +- f0, k * 33075 +- f0 and
k * fs +- f0 (k = 1..5, 20.5 kHz up to 95 % of the recording's Nyquist), and the six strongest
spectral bins above 20.5 kHz.

USAGE
  xaud_hfwide.py REC.wav XE10B-HF.TXT
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import xauto_audio as X  # noqa: E402


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__)
        return 2
    wav = X.Wav(argv[0])
    cap = X.parse_capture(Path(argv[1]).read_text(encoding="ascii", errors="replace"))
    al, why = X.align_capture(cap, X.scan(wav))
    print(f"# xaud_hfwide.py {Path(argv[0]).name} {Path(argv[1]).name}")
    print(f"# alignment: {why}; recording {wav.sr} Hz")
    if al is None:
        return 1
    rows = cap["sections"]["HF"]["rows"]
    ts = [int(kv["t"]) for _, kv in rows if "t" in kv]
    rec = X.Rec(wav, al, min(ts), max(ts) + 3 * X.S)
    nyq = rec.sr / 2 * 0.95
    for tag, kv in rows:
        kind, f = X.hf_freq(tag)
        if not (kind and kind.startswith("pcm")):
            continue
        a, b = X.lv_win(kv)
        x = rec.win(a, b).mean(0)
        fr = f / rec.al.scale
        pk = X.peaks(x, rec.sr, 1, fr * 0.97, fr * 1.03)
        fr = X.refine_freq(x, rec.sr, pk[0][0])
        fund = X.tone(x, rec.sr, fr)
        fs = fr * 256 / int(tag[3:], 16)
        out = []
        for r, nm in ((44100.0, "44k"), (33075.0, "33k"), (fs, "fs")):
            for k in range(1, 6):
                for s in (-1, 1):
                    fi = k * r + s * fr
                    if 20500 < fi < nyq:
                        out.append("%s%d%s=%.1f" % (nm, k, "-+"[s > 0], X.db(X.tone(x, rec.sr, fi) / fund)))
        w = np.hanning(len(x))
        sp = np.abs(np.fft.rfft(x * w)) * 2 / w.sum()
        ff = np.fft.rfftfreq(len(x), 1 / rec.sr)
        m = (ff > 20500) & (ff < nyq)
        top = np.argsort(sp[m])[-6:][::-1]
        print("HFW %s fs=%.1f f0=%.1f %s" % (tag, fs, fr, " ".join(out)))
        print("HFW %s top>20k %s" % (tag, " ".join("%.0f:%.1f" % (ff[m][i], X.db(sp[m][i] / fund)) for i in top)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
