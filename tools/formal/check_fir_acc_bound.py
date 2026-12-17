#!/usr/bin/env python3
"""Prove the audio chain's words and accumulators hold their true values over its declared ranges.

Each stage states the range it accepts (docs/dev/policies.md, "Interfaces state what they accept"), read
here from the RTL, and this tool proves both sides of every junction: the producer's reachable
range lies inside the consumer's declared range, and inside that range the consumer's words,
products, sums and accumulators fit their widths. pc9821_audio_out clamps once, at stage C's 16-bit
output word; nothing before it saturates.

  * pc9821_pcm86_dac (accepts its whole 16-bit input): its interpolator's accumulator and 18-bit
    word, and its reachable output within pc9821_snd86_analog's PCM_PEAK;
  * pc9821_opna's snd_l/r (jt08_acc's clamped 16-bit FM+ADPCM word plus the 16-bit AC SSG term)
    within pc9821_snd86_analog's OPNA_PEAK;
  * pc9821_snd86_analog at OPNA_PEAK and PCM_PEAK: the hold, post-filter E, the join at its
    largest gains and line-out stage C (state widths, 48-bit accumulator), and its reachable output
    within pc9821_audio_mix's PEAK_86;
  * pc9821_audio_interp (accepts its whole 16-bit input): its droop-compensation FIR's word
    (interp_peak) within pc9821_audio_mix's PEAK_INTP; the beeper's beep_s within PEAK_BEEP;
  * pc9821_audio_volume at the instance's PEAK: every channel's product slice at every gain code and
    out_level step (code 31 is FRAME_UNITY * NUM_CH = 524290 / 2^19 per word; step k takes the slice
    k bits higher, 2^-2 at most, with its rounding preload), the frame sum, the product's width
    and sum_a/sum_b, exactly; the sums' reachable range within pc9821_audio_out's IN_PEAK;
  * pc9821_audio_out at IN_PEAK: stage A (cic4, positive taps summing to 2^17, never past its input),
    B and C's accumulators (per phase for the polyphase C) plus the rounding preload below
    2^(ACCW-1), and stage B's 20-bit word.

--selftest plants a narrower accumulator, an inflated stage-C tap, louder interpolator taps and a
widened declared range at each junction; each must be EXCEEDED.

Usage: python3 tools/formal/check_fir_acc_bound.py [--selftest]   (exit 0 = every bound holds, 1 = a bound is exceeded)
"""
import math
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
AUD = ROOT / "src/pc9821/audio"

OPNA = ROOT / "src/opna/pc9821_opna.sv"
JT08_ACC = ROOT / "src/opna/jt12/hdl/jt08_acc.v"
MIX = AUD / "pc9821_audio_mix.sv"
VOL = AUD / "pc9821_audio_volume.sv"


def localparam(src: str, name: str) -> int:
    m = re.search(r"localparam (?:integer|\[\d+:0\]) " + name + r"\s*=\s*(?:\d+'d)?(\d+);", src)
    return int(m.group(1))


def opna_peak(opna: str, acc: str) -> int:
    """|snd_l/r| of pc9821_opna: jt08_acc's clamped 16-bit word, sign-extended, plus the AC SSG term,
    the high 16 bits of its state, sign-extended; each line must read as it does here."""
    need = [(acc, r"wire signed \[15:0\] left_c\s*=\s*\(snd_l_s >\s*20'sd32767\)\s*\? 16'sh7FFF"),
            (acc, r"assign left\s*=\s*\{ \{4\{left_c\[15\]\}\},\s*left_c \};"),
            (opna, r"wire signed \[19:0\] ssg_ac\s*=\s*\{ \{4\{ssg_hp_state\[31\]\}\}, ssg_hp_state\[31:16\] \};"),
            (opna, r"wire signed \[19:0\] mix_l = fm_l \+ ssg_ac;"),
            (opna, r"assign snd_l = mix_l;")]
    for src, pat in need:
        if not re.search(pat, src):
            raise SystemExit("check_fir_acc_bound: pc9821_opna's output no longer reads as this proof assumes: " + pat)
    return (1 << 15) + (1 << 15)


DAC = ROOT / "src/pcm86/pc9821_pcm86_dac.sv"
ANA = AUD / "pc9821_snd86_analog.sv"

INTERP = AUD / "pc9821_audio_interp.sv"


def interp_peak(src: str) -> int:
    """The interpolator's reachable word for a 16-bit input: 32768 * sum|c| / 2^16, rounded up."""
    body = re.search(r"function automatic signed \[17:0\] coef\(.*?endfunction", src, re.S).group(0)
    taps = [(-1 if sgn else 1) * int(v) for sgn, v in re.findall(r"(-?)18'sd(\d+);", body)]
    s = abs(taps[0]) + 2 * sum(abs(c) for c in taps[1:])
    return -(-(32768 * s) // (1 << 16))




def table(src: str, name: str) -> list[int]:
    m = re.search(r"localparam \[18\*(\d+)-1:0\] " + name + r" = \{(.*?)\};", src, re.S)
    v = [int(x, 16) for x in re.findall(r"18'sh([0-9a-f]+)", m.group(2))]
    v = [x - (1 << 18) if x >= 1 << 17 else x for x in v]
    return v[::-1]


def row(rows: list, name: str, v: float, lim: float, strict: bool = True) -> None:
    rows.append((name, v, lim, v < lim if strict else v <= lim))


def report(title: str, rows: list) -> bool:
    print(title)
    for name, v, lim, fits in rows:
        print(f"  {name:46s} bound={v:<12.6g} limit={lim:<12.6g} {'ok' if fits else 'EXCEEDED'}")
    return all(r[3] for r in rows)


def iir_abs_sum(b, a, n=4000):
    """sum |h| of the impulse response of b(z)/a(z) (a[0] = 1), numerically."""
    x = [1.0] + [0.0] * (n - 1)
    y = []
    for i in range(n):
        v = sum(b[k] * x[i - k] for k in range(len(b)) if i - k >= 0)
        v -= sum(a[k] * y[i - k] for k in range(1, len(a)) if i - k >= 0)
        y.append(v)
    return sum(abs(v) for v in y)


def dac_bound(dac: str) -> tuple[list, float]:
    """pc9821_pcm86_dac over its whole 16-bit input: the engine's accumulator and the 18-bit word."""
    m = re.search(r"localparam \[18\*(\d+)-1:0\] PROTO = \{(.*?)\};", dac, re.S)
    p = [int(x, 16) for x in re.findall(r"18'sh([0-9a-f]+)", m.group(2))]
    p = [x - (1 << 18) if x >= 1 << 17 else x for x in p][::-1]
    taps = len(p) // 8
    s_i = max(sum(abs(p[8 * k + j]) for k in range(taps)) for j in range(8))
    x = 1 << 15
    rows = []
    row(rows, "interp accumulator", x * s_i + (1 << 15), 1 << 34)
    y = x * s_i / (1 << 16)
    row(rows, "interp word (18 bits)", y, 1 << 17)
    return rows, y


def snd86_bound(ana: str) -> tuple[list, float, int, int]:
    """pc9821_snd86_analog at its declared OPNA_PEAK and PCM_PEAK."""
    opk, ppk = localparam(ana, "OPNA_PEAK"), localparam(ana, "PCM_PEAK")
    shift = int(re.search(r"localparam integer GAIN_SHIFT = (\d+);", ana).group(1))
    pg = max(int(v) for v in re.findall(r"pcm_gain = 17'd(\d+);", ana)) / (1 << shift)
    og = max(int(v) for v in re.findall(r"opna_gain = 18'd(\d+);", ana)) / (1 << shift)
    c = {n: (-int(v[1:].split("'sd")[1]) if v.startswith("-") else int(v.split("'sd")[1]))
         for n, v in re.findall(r"localparam signed \[17:0\] (\w+) = (-?18'sd\d+);", ana)}
    q = 1 << 16
    s_e = iir_abs_sum([c["E_G"] / q / 2, c["E_G"] / q / 2], [1, c["E_A1"] / q])
    s_c = iir_abs_sum([c["C_G"] / q / 4, c["C_G"] / q / 2, c["C_G"] / q / 4], [1, c["C_A1"] / q, c["C_A2"] / q])
    rows = []
    y = ppk
    row(rows, "DAC word in (18 bits)", y, 1 << 17)
    row(rows, "hold difference (19 bits)", 2 * y, 1 << 18)
    e = y * s_e
    row(rows, f"post-filter state (26 bits, F=8; E sum|h| {s_e:.3f})", e * 256, 1 << 25)
    bus_in = opk * og + e * pg
    row(rows, "join sum (20 bits)", bus_in, 1 << 19)
    bus = bus_in * s_c
    row(rows, f"line-out state (27 bits, F=8; C sum|h| {s_c:.3f})", bus * 256, 1 << 26)
    row(rows, "line-out word (20 bits)", bus, 1 << 19)
    row(rows, "analog accumulator (48 bits)", max(bus * 256 * abs(c["C_A1"]), 4 * bus_in * c["C_G"] * 64,
                                                  e * 256 * abs(c["E_A1"]), 2 * y * c["E_G"] * 128,
                                                  opk * og * (1 << shift), y * pg * (1 << shift)), 1 << 47)
    return rows, bus, opk, ppk


def volume_gains(vol: str, num_ch: int) -> list[int]:
    """gain_mem[0..31] of pc9821_audio_volume, as its initial block fills it."""
    gs = int(re.search(r"localparam integer GAIN_SHIFT\s*=\s*(\d+);", vol).group(1))
    lut = re.search(r"localparam \[511:0\] gain_lut = \{(.*?)\};", vol, re.S).group(1)
    lut = [int(x, 16) for x in re.findall(r"16'h([0-9A-Fa-f]{4})", lut)][::-1]
    unity = ((1 << gs) + num_ch // 2) // num_ch
    return [unity if i == 31 else (lut[i] * (1 << (gs - 16)) + num_ch // 2) // num_ch for i in range(32)], gs


def mix_instance(mix: str) -> dict:
    m = re.search(r"pc9821_audio_volume #\((.*?)\)\s*audio_volume_inst", mix, re.S).group(1)
    prm = {k: v for k, v in re.findall(r"\.(\w+)\(((?:[^()]|\([^()]*\))*)\)", m)}
    width = int(prm["SAMPLE_WIDTH"])
    num_ch = int(prm["NUM_CH"])

    def num(t: str) -> int:
        t = t.strip()
        if re.fullmatch(r"\w+", t) and not t[0].isdigit():
            return localparam(mix, t)
        return int(t.split("'")[1][1:], 16 if "'h" in t else 10)
    peak = [num(t) for t in prm["PEAK"].strip("{}").split(",")][::-1]
    assert len(peak) == num_ch
    return {"width": width, "num_ch": num_ch, "peak": peak,
            **{k: num(prm[k]) for k in ("USED", "SUM_A", "SUM_B", "ONCE")}}


def out_shifts(vol: str) -> tuple:
    """The product slice's offsets above GAIN_SHIFT, one per out_level step, as the RTL selects them."""
    if not re.search(r"wire \[1:0\] out_shift = \(out_level == 2'd3\) \? 2'd2 : out_level;", vol):
        raise SystemExit("check_fir_acc_bound: pc9821_audio_volume's out_shift no longer reads as this proof assumes")
    return (0, 1, 2)


def volume_bound(vol: str, inst: dict) -> tuple[list, int]:
    """pc9821_audio_volume at the instance's PEAK, exactly: every channel's frame sum, product and
    product slice at every gain code and out_level step at both ends of its range, and sum_a/sum_b's
    extremes."""
    shifts = out_shifts(vol)
    n, w = inst["num_ch"], inst["width"]
    g, gs = volume_gains(vol, n)
    iw = w + 4
    lo, hi = -(1 << (w - 1)), (1 << (w - 1)) - 1
    rows = []
    ext = {}
    for c in range(n):
        if not inst["USED"] >> c & 1:
            continue
        p = inst["peak"][c]
        once = inst["ONCE"] >> c & 1
        span = p if once else n * p
        prods = []
        for code in range(32):
            gain = g[code] * (n if once else 1)
            for sv in (-span, span):
                for sh in shifts:
                    prods.append((gain * sv + (1 << (gs - 1 + sh))) >> (gs + sh))
        big = max(g) * (n if once else 1) * span + (1 << (gs - 1 + max(shifts)))
        row(rows, f"channel {c} frame sum ({iw} bits), |w| <= {p}", span, 1 << (iw - 1))
        row(rows, f"channel {c} product ({iw + 18} bits)", big, 1 << (iw + 17))
        row(rows, f"channel {c} product slice max ({w} bits)", max(prods), hi, strict=False)
        row(rows, f"channel {c} product slice min ({w} bits)", -min(prods), -lo, strict=False)
        ext[c] = (min(prods), max(prods))
    reach = 0
    for name in ("SUM_A", "SUM_B"):
        chans = [c for c in range(n) if inst[name] >> c & 1]
        smax = sum(ext[c][1] for c in chans)
        smin = sum(ext[c][0] for c in chans)
        row(rows, f"{name.lower()} max ({w} bits)", smax, hi, strict=False)
        row(rows, f"{name.lower()} min ({w} bits)", -smin, -lo, strict=False)
        reach = max(reach, smax, -smin)
    return rows, reach


def check(eng: str, out: str) -> bool:
    dw = int(re.search(r"parameter integer DW\s*=\s*(\d+),", eng).group(1))
    accw = dw + int(re.search(r"localparam integer ACCW = DW \+ (\d+);", eng).group(1))
    in_peak = localparam(out, "IN_PEAK")
    b, c = table(out, "COEFF_B"), table(out, "COEFF_C")
    h = [1, 5, 15, 35, 65, 101, 135, 155, 155, 135, 101, 65, 35, 15, 5, 1]
    a_sum = sum(x << 7 for x in h)
    b_abs = sum(abs(b[i if i <= 9 else 18 - i]) for i in range(19))
    worst = {"A (cic4, 16 taps)": a_sum, "B (19 taps)": b_abs}
    for ph in range(5):
        idx = [5 * k + ph for k in range(247)]
        worst[f"C phase {ph} (247 taps)"] = sum(abs(c[i if i <= 617 else 1234 - i]) for i in idx)
    rows = []
    word = 1 << (dw - 1)
    for name, sc in worst.items():
        row(rows, f"{name} accumulator, sum|c|={sc}", word * sc + (1 << 17), 1 << (accw - 1))
    a_ok = a_sum == 1 << 17 and all(x > 0 for x in h)
    row(rows, f"A word: positive taps summing to 2^17 ({a_sum})", 0 if a_ok else 1, 0, strict=False)
    row(rows, f"B word ({dw} bits) at IN_PEAK {in_peak}, sum|c|/2^17={b_abs / (1 << 17):.4f}",
        in_peak * b_abs / (1 << 17), word)
    return report("pc9821_audio_out at IN_PEAK", rows)


def inflate_c(out: str) -> str:
    i = out.index("COEFF_C = {")
    j = out.index("18'sh", i)
    k = j + len("18'sh") + len(re.match(r"[0-9a-f]+", out[j + 5:]).group(0))
    return out[:j] + "18'sh1ffff" + out[k:]


def prove(t: dict) -> bool:
    ok = True
    rows, dac_y = dac_bound(t["dac"])
    rows86, bus, opk, ppk = snd86_bound(t["ana"])
    row(rows, f"reachable output within snd86 PCM_PEAK {ppk}", dac_y, ppk, strict=False)
    ok &= report("pc9821_pcm86_dac (its whole 16-bit input)", rows)
    rows = [("pc9821_opna snd_l/r within snd86 OPNA_PEAK", opna_peak(t["opna"], t["acc"]), opk,
             opna_peak(t["opna"], t["acc"]) <= opk)]
    ok &= report("pc9821_opna", rows)
    inst = mix_instance(t["mix"])
    p86 = localparam(t["mix"], "PEAK_86")
    row(rows86, f"reachable output within the mix's PEAK_86 {p86}", bus, p86, strict=False)
    ok &= report(f"pc9821_snd86_analog at OPNA_PEAK {opk}, PCM_PEAK {ppk}", rows86)
    rows = []
    ip = interp_peak(t["interp"])
    row(rows, "pc9821_audio_interp's word within PEAK_INTP", ip, localparam(t["mix"], "PEAK_INTP"), strict=False)
    beep = 3 << int(re.search(r"\{beep_vol_a, (\d+)'d0\}", t["mix"]).group(1))
    row(rows, "beep_s within PEAK_BEEP", beep, localparam(t["mix"], "PEAK_BEEP"), strict=False)
    vrows, reach = volume_bound(t["vol"], inst)
    rows += vrows
    in_peak = localparam(t["out"], "IN_PEAK")
    row(rows, "sum_a/sum_b reachable within pc9821_audio_out's IN_PEAK", reach, in_peak, strict=False)
    ok &= report("pc9821_audio_mix's volume stage at its PEAK", rows)
    ok &= check(t["eng"], t["out"])
    return ok


def main() -> int:
    t = {"eng": (AUD / "pc9821_audio_fir_engine.sv").read_text(), "out": (AUD / "pc9821_audio_out.sv").read_text(),
         "dac": DAC.read_text(), "ana": ANA.read_text(), "opna": OPNA.read_text(), "acc": JT08_ACC.read_text(),
         "mix": MIX.read_text(), "vol": VOL.read_text(), "interp": INTERP.read_text()}
    ok = prove(t)
    print("PASS" if ok else "FAIL")
    if "--selftest" in sys.argv:
        bad = 0
        narrow = re.sub(r"localparam integer ACCW = DW \+ (\d+);",
                        lambda m: "localparam integer ACCW = DW + %d;" % (int(m.group(1)) - 1), t["eng"])
        head, tail = t["dac"].split("PROTO = {", 1)
        big = head + "PROTO = {" + re.sub(r"18'sh[0-9a-f]+", "18'sh1ffff", tail, count=40)
        plants = (("ACCW one bit narrower", "eng", narrow),
                  ("a stage-C tap at +0x1ffff", "out", inflate_c(t["out"])),
                  ("forty DAC interpolator taps at +0x1ffff", "dac", big),
                  ("the mix's PEAK_86 at 400000", "mix", t["mix"].replace("PEAK_86   = 20'd163840", "PEAK_86   = 20'd400000")),
                  ("the mix's PEAK_INTP at 70000", "mix", t["mix"].replace("PEAK_INTP = 20'd81920", "PEAK_INTP = 20'd70000")),
                  ("the snd86 OPNA_PEAK at 131072", "ana", t["ana"].replace("OPNA_PEAK = 65536", "OPNA_PEAK = 131072")),
                  ("the snd86 PCM_PEAK at 80000", "ana", t["ana"].replace("PCM_PEAK  = 98304", "PCM_PEAK  = 80000")),
                  ("pc9821_audio_out's IN_PEAK at 450000", "out", t["out"].replace("IN_PEAK = 393216", "IN_PEAK = 450000")),
                  ("pc9821_audio_out's IN_PEAK at 300000", "out", t["out"].replace("IN_PEAK = 393216", "IN_PEAK = 300000")),
                  ("code 31's gain 52429 * 10 against a channel at 2^19 - 1", "mix",
                   t["mix"].replace("PEAK_BEEP = 20'd1536", "PEAK_BEEP = 20'd524287")))
        for name, key, text in plants:
            assert text != t[key], name
            print("-- plant: " + name)
            caught = not prove(dict(t, **{key: text}))
            print("  plant %s: %s" % ("caught" if caught else "NOT caught", name))
            bad += not caught
        print("check_fir_acc_bound: selftest %s" % ("FAIL" if bad else "PASS"))
        ok &= not bad
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
