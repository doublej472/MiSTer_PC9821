#!/usr/bin/env python3
"""Decode the grabs of tools/xe10/rows/rgbdac.py: the mean level of each of the 16 bars per screen.

    python3 tools/xe10/rows/rgbdac_decode.py .build/xe10/RGBDAC [--selftest]

The picture's place in the frame is found from GREY_A: bar 0 is black and bars 1-15 are lit, so the lit box spans
bars 1-15 of the 640-dot line, and its rows span the picture. The text layer may hold other text over the bars (the
console's), so a column counts as lit by its median over the rows, and each bar's level is the median of its
middle half in x over the picture's rows. The text white is the reverse-video row: the rows whose darkest pixel
across bars 1-15 is near the brightest level, wherever the text layer's scroll put it. The capture
passes through a scaler, so a level is the scaler's code, not a voltage: the decode gives the step law up to that
path's own transfer.
"""
import argparse
import os
import sys

import numpy as np

SCREENS = ("GREY", "RED", "GREEN", "BLUE", "DIGITAL")


def load(path):
    from PIL import Image
    return np.asarray(Image.open(path).convert("RGB")).astype(np.float64)


def geometry(img):
    lum = img.mean(axis=2)
    top = lum.max()
    cols = np.flatnonzero(np.median(lum, axis=0) > 0.03 * top)     # bar 1 is 1/15 of bar 15
    rows = np.flatnonzero(np.median(lum[:, cols], axis=1) > 0.03 * top) if len(cols) else cols
    if not len(cols) or not len(rows):
        raise SystemExit("no lit area in GREY_A")
    bar = (cols[-1] + 1 - cols[0]) / 15.0
    x0 = cols[0] - bar
    h = rows[-1] + 1 - rows[0]
    return x0, bar, rows[0], h


def bars(img, geom):
    x0, bar, y0, h = geom
    out = []
    for i in range(16):
        a, b = int(x0 + bar * (i + 0.25)), int(x0 + bar * (i + 0.75))
        ya, yb = int(y0 + 0.05 * h), int(y0 + 0.95 * h)
        out.append(np.median(img[ya:yb, max(a, 0):max(b, 1)].reshape(-1, 3), axis=0))
    return out


def text_row(img, geom):
    x0, bar, y0, h = geom
    band = img[int(y0):int(y0 + h), int(x0 + 1.1 * bar):int(x0 + 15.9 * bar)]
    dark = band.min(axis=(1, 2))
    rows = np.flatnonzero(dark > 0.9 * band.max())
    if len(rows) < 3:
        return np.full(3, np.nan)
    return band[rows[1]:rows[-1]].reshape(-1, 3).mean(axis=0)


def decode(d):
    lines = []
    g = load(os.path.join(d, "GREY_A.png"))
    geom = geometry(g)
    lines.append("RGBDAC geometry x0=%.1f bar=%.2f y0=%d h=%d" % geom)
    for s in SCREENS:
        for k in ("A", "B"):
            p = os.path.join(d, f"{s}_{k}.png")
            if not os.path.exists(p):
                lines.append(f"RGBDAC {s}_{k} missing")
                continue
            img = load(p)
            lv = bars(img, geom)
            lines.append(f"RGBDAC {s}_{k} " + " ".join("%d:%.1f/%.1f/%.1f" % (i, *v) for i, v in enumerate(lv)))
            if s in ("GREY", "DIGITAL"):
                lines.append(f"RGBDAC {s}_{k} text_row24 %.1f/%.1f/%.1f" % tuple(text_row(img, geom)))
    return lines


def selftest():
    img = np.zeros((1080, 1920, 3))
    for i in range(16):
        img[140:940, 322 + 80 * i:322 + 80 * (i + 1)] = 16 * i
    img[140 + 400:140 + 432, 322:322 + 1280] = 250
    img[150:930:20, 322:900] = 250          # console text over the bars
    geom = geometry(img)
    assert abs(geom[0] - 322) < 1 and abs(geom[1] - 80) < 0.1, geom
    lv = bars(img, geom)
    assert all(abs(v[0] - 16 * i) < 1e-6 for i, v in enumerate(lv)), lv
    assert abs(text_row(img, geom)[0] - 250) < 1e-6
    print("rgbdac_decode selftest: ok")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dir", nargs="?")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        selftest()
        return
    if not a.dir:
        ap.error("the grab folder is needed")
    print("\n".join(decode(a.dir)))


if __name__ == "__main__":
    sys.exit(main())
