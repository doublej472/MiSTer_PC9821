#!/usr/bin/env python3
"""Generate the PC-9801-86 output filters' coefficients: pc9821_pcm86_dac's 8x interpolator and
pc9821_snd86_analog's post-filter E and line-out stage C.

The interpolator stands for the board's YM3433B (a 2-channel 8x oversampling digital filter ahead of
the two PCM61P DACs; MAME src/devices/bus/pc98_cbus/pc9801_86.cpp:104 `// 2x Burr-Brown pcm61p`): a
Kaiser-windowed sinc, 48 taps per branch, cut-off 0.5 fs, beta 9, flat to 0.44 fs and at least 90 dB
down from 0.5625 fs, so a tone's images sit as far below it as the Xe10's (88-118 dB,
docs/probes/XAUD-XE10-decode.txt HF P4S10-P7S10; at 44.1 kHz the image of the 19.3 kHz row, at
24.8 kHz, 102 dB below, docs/probes/XAUD-XE10-HF-wide.txt). Each branch's taps are trimmed to sum to exactly 1.

E (first-order) and C (second-order) are analog low-passes mapped by the bilinear transform at the
YM2608's SSG rate, 7.9872 MHz / 16. Their corners are the minimax fit of the core's whole chain (the
FM's hold at 55.47 kHz, the PCM's interpolator and first-order hold, C, E and pc9821_audio_out) to the
Xe10's HF rows (docs/probes/XAUD-XE10-decode.txt: FM05K-FM20K re FM01K, ST284-ST006 re ST125, P0S10-
P0S70 re P0S04), worst row 0.15 dB. Both are scaled to an exact unity gain at DC.

Usage:
  tools/gen/gen_snd86_filter.py           rewrite the two RTL blocks
  tools/gen/gen_snd86_filter.py --check   exit 1 when a block differs from what this generates
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
DAC = ROOT / "src/pcm86/pc9821_pcm86_dac.sv"
ANA = ROOT / "src/pc9821/audio/pc9821_snd86_analog.sv"

L, TAPS, CUTOFF, BETA = 8, 48, 0.50, 9.0
RATE = 7_987_200 / 16
C_FC, C_Q, E_FC = 19_210.0, 0.75, 19_600.0
Q = 16


def proto() -> list[int]:
    m = L * TAPS
    i = np.arange(m) - (m - 1) / 2
    h = (2 * CUTOFF / L) * np.sinc(2 * CUTOFF / L * i) * np.kaiser(m, BETA)
    q = np.round(h * L / h.sum() * (1 << Q)).astype(np.int64)
    for j in range(L):
        k = int(np.argmax(np.abs(q[j::L])))
        q[j + L * k] += (1 << Q) - int(q[j::L].sum())
    return [int(v) for v in q]


def iir() -> dict[str, int]:
    k = 2 * RATE
    w = 2 * math.pi * C_FC
    a0 = k * k + w / C_Q * k + w * w
    c1 = round((2 * w * w - 2 * k * k) / a0 * (1 << Q))
    c2 = round((k * k - w / C_Q * k + w * w) / a0 * (1 << Q))
    w = 2 * math.pi * E_FC
    e1 = round((w - k) / (k + w) * (1 << Q))
    return {"C_A1": c1, "C_A2": c2, "C_G": (1 << Q) + c1 + c2, "E_A1": e1, "E_G": (1 << Q) + e1}


def h18(v: int) -> str:
    return "18'sh%05x" % (v & 0x3FFFF)


def dac_block() -> str:
    q = proto()
    rows = []
    for r in range(0, len(q), 10):
        rows.append("        " + ", ".join(h18(v) for v in reversed(q[r:r + 10])))
    body = ",\n".join(reversed(rows))
    return ("    // BEGIN gen_snd86_filter.py interpolator\n"
            "    // Branch j of output m = 8n + j: sum over k of PROTO[8k + j] * x[n - k], in units of 2^-16.\n"
            f"    localparam [18*{len(q)}-1:0] PROTO = {{\n{body}\n    }};\n"
            "    // END gen_snd86_filter.py interpolator\n")


def ana_block() -> str:
    c = iir()
    lines = ["    // BEGIN gen_snd86_filter.py iir",
             "    // y = G * (x0 + x1) / 2 - A1 * y1 (E), y = G * (x0 + 2 x1 + x2) / 4 - A1 * y1 - A2 * y2 (C), Q16."]
    for n in ("E_G", "E_A1", "C_G", "C_A1", "C_A2"):
        lines.append(f"    localparam signed [17:0] {n} = {'-' if c[n] < 0 else ''}18'sd{abs(c[n])};")
    lines.append("    // END gen_snd86_filter.py iir")
    return "\n".join(lines) + "\n"


def splice(text: str, tag: str, block: str) -> str:
    b = f"    // BEGIN gen_snd86_filter.py {tag}\n"
    e = f"    // END gen_snd86_filter.py {tag}\n"
    head, rest = text.split(b, 1)
    return head + block + rest.split(e, 1)[1]


def main(argv: list[str]) -> int:
    stale = []
    for path, tag, block in ((DAC, "interpolator", dac_block()), (ANA, "iir", ana_block())):
        old = path.read_text()
        new = splice(old, tag, block)
        if new != old:
            if "--check" in argv:
                stale.append(path.relative_to(ROOT))
            else:
                path.write_text(new)
                print(f"wrote {path.relative_to(ROOT)}")
    if "--check" in argv:
        for p in stale:
            print(f"FAIL: {p} is stale: run tools/gen/gen_snd86_filter.py")
        print("SND86 FILTER: " + ("FAIL" if stale else "PASS (the interpolator and the E/C coefficients are current)"))
        return 1 if stale else 0
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
