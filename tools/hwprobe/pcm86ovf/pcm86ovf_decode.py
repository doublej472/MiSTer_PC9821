#!/usr/bin/env python3
"""pcm86ovf_decode.py - decode a PCMOVF stage-1 capture (tools/hwprobe/pcm86ovf/pcm86ovf.s): what the
PC-9801-86 PCM FIFO does when it is written past full, row by row, beside what the core and NP2kai
predict for that row.

    pcm86ovf_decode.py CAPTURE [CAPTURE2]   one capture, or two (core first, then the machine)
    pcm86ovf_decode.py --selftest           the classifiers on captures planted from each model
    A `PCMOVF /S` capture (PCMST.TXT: LATG and B5 only) decodes the same way.

THE MODELS (what each predicts, not which is right):
  core     the core at fbd1d1a7 (src/pcm86/pc9821_pcm86.sv at that commit, the build of
           docs/probes/core/XAUTO2-CORE-PCMOVF-fbd1d1a7-s10.TXT): full (0xA466 bit 7) at count
           >= 0x8000; a byte written at count 0x8000 is stored and the OLDEST 4-byte group dropped (`count <= 16'h7FFD;   //
           rdptr steps 4 (the slip)`), so after k bytes past full the count is 32765 + (k-1) % 4:
           full reads 1 only after every 4th extra byte, and a drain after d >= 1 extra bytes holds
           32765 + (d - 1) % 4 bytes. IRQ flag (0xA468 bit 4) = (latched || count <= threshold)
           && bit 5; a bit-4-clear write clears the latch and re-asserts it while the level holds.
  NP2kai   cbus/pcm86io.c pcm86_oa46c: `if (g_pcm86.virbuf < PCM86_LOGICALBUF) { g_pcm86.virbuf++; }`
           - the flags' count SATURATES at 0x8000, so full stays 1 on every extra byte and a drain
           empties after 32768 bytes (the extra bytes go to its rescue margin, realbuf, which the
           flags never see). Its 0xA468 bit 4 read is gated by the write-to-IRQ delay heuristic
           (sound/pcm86c.c pcm86gen_intrq, `curclk - g_pcm86.lastclockforwait >= datawriteirqwait`)
           and reads 0 within it, which covers every THR row (each read follows a data write).
  The machine's OVF/PLAY rows are classified against: SATURATE (holds the fill, full stays 1: the
  excess dropped, or NP2kai's flag view), CORE-SLIP4, MORE (holds the fill + d, every status past
  full: bit 7, or bit 5 as the Xe10 reads it, LAT), WRAP (holds about d: the count wrapped), OTHER.
  The fill is the DRAIN rows' n= (the section fills to CAP, FILL first_full: 32769 on the Xe10,
  whose full flag reads 1 one read late), not 32768. Stage 1 cannot tell "the new byte dropped" from "the oldest byte
  overwritten" when both hold 32768: that is stage 2 (pcm86ovf_audio.py).

Times are ARTIC ticks (307200 Hz). The bytes a drain held are (t_empty - a) / b, a and b fitted
on the CAL rows (8-bit mono, one byte per frame).
"""
from __future__ import annotations

import re
import sys

ARTIC_HZ = 307200
FULL = 32768
DEPTHS = (0, 1, 2, 3, 4, 5, 8, 64)
DRAIN_THR = (0x3F + 1) * 128
THRS = {0x7F: 16384, 0xFE: 32640, 0xFF: 32764}

KV = re.compile(r"(\w+)=(\S+)")


def kv(line: str) -> dict:
    return dict(KV.findall(line))


def num(v):
    if v is None or v == "-":
        return None
    return int(v)


def parse(text: str) -> dict:
    cap = {"fill": [], "drain": [], "thr": [], "ovf": [], "play": None, "restore": [],
           "state": {}, "wcost": None, "lines": [], "lat": [], "irqx": {"S": [], "L": [], "T": []},
           "runl_ref": None, "runl": [], "deep": [], "skips": [],
           "latg_cal": [], "latg_k": None, "latg": [], "b5": [], "b5_drain": []}
    for raw in text.splitlines():
        line = raw.strip()
        cap["lines"].append(line)
        if line.startswith("STATE "):
            cap["state"] = kv(line)
        elif line.startswith("FILL "):
            cap["fill"].append(kv(line))
        elif line.startswith("WCOST "):
            cap["wcost"] = kv(line)
        elif line.startswith("DRAIN "):
            d = kv(line)
            d["tag"] = line.split()[1]
            d["skip"] = "SKIP" in line
            cap["drain"].append(d)
        elif line.startswith("THR "):
            cap["thr"].append(kv(line))
        elif line.startswith("PLAY") and " w=" not in line and "d=" in line and "ROW" not in line:
            cap["play"] = _row(line)
        elif line.startswith("OVF ") and "ROW" not in line and "SKIP" not in line:
            cap["ovf"].append(_row(line))
        elif line.startswith("RESTORE "):
            cap["restore"].append(line)
        elif line.startswith("LAT n="):
            head, _, rest = line.partition(" st=")
            r = kv(head + " " + rest)
            r["st"] = [int(x, 16) for x in rest.split(" d5=")[0].split()]
            cap["lat"].append(r)
        elif line.startswith("IRQX ") and line[5:6] in "SLT" and "=" in line:
            cap["irqx"][line[5]].append(kv(line))
        elif line.startswith("RUNL REF "):
            cap["runl_ref"] = kv(line)
        elif line.startswith("RUNL d=") or line.startswith("DEEP d="):
            cap["runl" if line[0] == "R" else "deep"].append(_wrow(line))
        elif line.startswith("LATG CAL "):
            cap["latg_cal"].append(kv(line))
        elif line.startswith("LATG K "):
            head, _, ks = line.partition(" k=")
            cap["latg_k"] = (int(kv(head)["ps"]), [int(x) for x in ks.split()])
        elif line.startswith("LATG f="):
            head, _, rest = line.partition(" st=")
            st, _, sett = rest.partition(" set=")
            r = kv(head)
            r["st"] = [int(x, 16) for x in st.split()]
            r["set"] = [int(x, 16) for x in sett.split()]
            cap["latg"].append(r)
        elif line.startswith("B5 DRAIN "):
            head, _, tl = line.partition(" tl=")
            r = kv(head)
            r["tl"] = [(int(a), int(b, 16)) for a, b in (x.split(":") for x in tl.split())]
            cap["b5_drain"].append(r)
        elif line.startswith("B5 a="):
            cap["b5"].append(kv(line))
        elif " SKIP " in line or line.startswith("RUNL STALL"):
            cap["skips"].append(line)
    cap["done"] = any(x == "PCMOVF DONE" for x in cap["lines"])
    cap["stall"] = any(x.startswith("PLAY STALL") for x in cap["lines"])
    return cap


def _row(line: str) -> dict:
    head, _, st = line.partition(" st=")
    r = kv(head)
    r["st"] = [int(x, 16) for x in st.split()] if st.strip() else []
    return r


def _wrow(line: str) -> dict:
    """a RUNL/DEEP row: the fields, and tl= as [(write, status), ...]"""
    head, _, tl = line.partition(" tl=")
    r = kv(head)
    r["tl"] = [(int(a), int(b, 16)) for a, b in (x.split(":") for x in tl.split() if ":" in x)]
    return r


def core_count_after(k: int) -> int:
    """the core's count after k bytes written past a full FIFO (k >= 0)"""
    return FULL if k == 0 else 32765 + (k - 1) % 4


def core_status(k: int) -> int:
    return 0x80 if core_count_after(k) >= FULL else 0x00


def models_held(d: int, n0: int = FULL) -> dict:
    return {"SATURATE": n0, "CORE-SLIP4": core_count_after(d), "MORE": n0 + d, "WRAP": d}


def fill_n(cap) -> int:
    """the bytes OVF and PLAY filled before their extra writes: the DRAIN rows' n= (CAP)"""
    ns = [int(x["n"]) for x in cap["drain"] if x["tag"] in ("OVF", "PLAY") and not x["skip"] and "n" in x]
    return ns[0] if ns else FULL


def fit_cal(cap, tag="CAL", dac=None):
    """least squares t = a + b * n over the 8-bit-mono CAL (or CALN) rows -> (a, b, residual max)"""
    dac8 = dac or cap["state"].get("dac8")
    pts = [(int(d["n"]), int(d["empty"])) for d in cap["drain"]
           if d["tag"] == tag and not d["skip"] and d.get("dac") == dac8 and num(d.get("empty")) is not None
           and d.get("tmo") == "00"]
    if len({p[0] for p in pts}) < 2:
        return None
    n = len(pts)
    mx = sum(p[0] for p in pts) / n
    my = sum(p[1] for p in pts) / n
    sxx = sum((p[0] - mx) ** 2 for p in pts)
    sxy = sum((p[0] - mx) * (p[1] - my) for p in pts)
    b = sxy / sxx
    a = my - b * mx
    res = max(abs(p[1] - (a + b * p[0])) for p in pts)
    return a, b, res


def held(d, fit, bias=0.0):
    if fit is None or num(d.get("empty")) is None:
        return None
    a, b, _ = fit
    return (int(d["empty"]) - a) / b - bias


def full_bias(cap, fit) -> float:
    """the drain-from-full offset, from the OVF d = 0 rows (exactly the fill, fill_n, held by every model).
    A drain's first sample comes at a phase that depends on how long the fill took: the core's
    rate accumulator is zeroed by the FIFO reset (pc9821_pcm86.sv buf_rst `phase <= 32'd0;`) and
    free-runs through the fill, so a 32768-byte fill and a CAL fill start playback at different
    phases, up to one sample apart (on the core run k0-run1: +0.5..+0.9 byte). Subtracted from the
    OVF and PLAY rows; 0 when there is no d = 0 row."""
    hs = [held(x, fit) for x in cap["drain"] if x["tag"] == "OVF" and not x["skip"] and x.get("d") == "0"]
    hs = [h for h in hs if h is not None]
    return sum(hs) / len(hs) - fill_n(cap) if hs and fit else 0.0


def classify(d: int, st: list, h: float, tol: float, n0: int = FULL) -> str:
    """the OVF verdict: among the models whose status pattern fits, the one whose held count is
    nearest (within tol); "~" marks a runner-up within half a byte"""
    if h is None:
        return "NODATA"
    if d == 0:
        return "FULL-HOLDS-%d" % n0 if abs(h - n0) <= tol else "OTHER"
    full_all = all(s & 0x80 for s in st)
    past_all = all(s & 0xA0 for s in st)
    core_pat = all((s & 0xC0) == core_status(k + 1) for k, s in enumerate(st))
    fits = {"SATURATE": full_all, "CORE-SLIP4": core_pat, "MORE": past_all, "WRAP": True}
    cand = sorted((abs(h - hv), name) for name, hv in models_held(d, n0).items() if fits[name])
    if not cand or cand[0][0] > tol:
        return "OTHER"
    if len(cand) > 1 and cand[1][0] - cand[0][0] < 0.5 and cand[1][0] <= tol:
        return "%s~%s" % (cand[0][1], cand[1][1])
    return cand[0][1]


def report(cap) -> list:
    out = []
    st = cap["state"]
    out.append("STATE a460=%s a466=%s a468=%s a46a=%s imrs=%s dac8=%s" % tuple(
        st.get(k, "?") for k in ("a460", "a466", "a468", "a46a", "imrs", "dac8")))
    pred_fill = {"0": (0x40, 0x00), "1": (0x00, 0x00), "32767": (0x00, 0x00), "32768": (0x80, 0x00)}
    for f in cap["fill"]:
        if "first_full" in f:
            ff = num(f["first_full"])
            out.append("FILL first_full=%s (core 32768, NP2kai 32768) first_notempty=%s (core 1, NP2kai 1) "
                       "writes=%s art=%s (%.2f us/byte) tmo=%s" % (
                           f["first_full"], f["first_notempty"], f["writes"], f["art"],
                           1e6 * int(f["art"]) / ARTIC_HZ / max(1, int(f["writes"])), f["tmo"]))
            out.append("  verdict: full at %s" % ("32768 = the 32 KiB both models size" if ff == FULL else f"{ff}"))
        elif "n" in f:
            p = pred_fill.get(f["n"])
            a466 = f.get("a466")
            ok = "" if a466 == "-" or p is None else (
                "MATCH" if (int(a466, 16) & 0xFE) == p[0] else "DIFF")
            out.append("FILL n=%s a466=%s a468=%s  pred(core=NP2kai) a466=%02X(bit 0 = phase, masked) a468=%02X  %s" % (
                f["n"], a466, f.get("a468"), p[0], p[1], ok))
    wc = cap["wcost"]
    if wc:
        out.append("WCOST 1024 x (out A46C, in A466): art=%s = %.2f us/write" % (
            wc["art"], 1e6 * int(wc["art"]) / ARTIC_HZ / 1024))
    fit = fit_cal(cap)
    if fit:
        a, b, res = fit
        out.append("CAL fit: t_empty = %.1f + %.4f * n ticks -> %.1f bytes/s (nominal 44100), latency %.1f us, "
                   "worst residual %.1f ticks (%.2f bytes)" % (a, b, ARTIC_HZ / b, a * 1e6 / ARTIC_HZ, res, res / b))
        tol = max(1.0, 3 * res / b)
    else:
        out.append("CAL fit: not enough drains (nodrain?)")
        tol = 1.0
    bias = full_bias(cap, fit)
    n0 = fill_n(cap)
    out.append("fill before the extra writes: %d bytes (the DRAIN rows' n=)" % n0)
    out.append("full-drain offset from the d=0 rows: %+.2f byte (subtracted from the PLAY/OVF held counts)" % bias)
    for d in cap["drain"]:
        if d["tag"] != "CAL" or d["skip"]:
            continue
        h = held(d, fit)
        irq = num(d.get("irq"))
        emp = num(d.get("empty"))
        at_irq = ((emp - irq) / fit[1] if fit and irq is not None and emp is not None
                  and d.get("dac") == cap["state"].get("dac8") else None)
        n = int(d["n"])
        out.append("CAL dac=%s n=%d tr=%s empty=%s held=%s at_irq=%s (core %d) irr=%s tmo=%s" % (
            d["dac"], n, d["tr"], d.get("empty"), "%.1f" % h if h is not None else "-",
            "%.0f" % at_irq if at_irq is not None else "-", min(n, DRAIN_THR), d.get("irr"), d.get("tmo")))
        if fit and d.get("dac") != cap["state"].get("dac8") and h is not None and h > 0:
            out.append("  as-found format: %.2f bytes per frame (core/NP2kai B0 = 16-bit stereo: 4)" % (n / h))
    out += thr_report(cap)
    p = cap["play"]
    if p:
        dp = [d for d in cap["drain"] if d["tag"] == "PLAY" and not d["skip"]]
        h = held(dp[0], fit, bias) if dp else None
        w = int(p["d"])
        per = int(p["art"]) / w
        wcper = int(cap["wcost"]["art"]) / 1024 if cap["wcost"] else None
        out.append("PLAY %d writes while playing: %.2f us/write (WCOST %.2f) full after %s of them, first not-full "
                   "after write %s; held at the end %s" % (
                       w, 1e6 * per / ARTIC_HZ, 1e6 * wcper / ARTIC_HZ if wcper else 0, p["full"], p["fnf"],
                       "%.1f" % h if h is not None else "-"))
        out.append("  pred: core 32765..32768 held, full on about 1 write in 4; NP2kai/SATURATE 32768, full on "
                   "(nearly) every write; WRAP small; a write that WAITS for room shows as us/write >> WCOST%s" % (
                       "  -> STALL (OVF skipped)" if cap["stall"] else ""))
        if h is not None:
            if abs(h - n0) <= tol and int(p["full"]) >= w * 0.9:
                v = "SATURATE"
            elif 32765 - tol <= h <= n0 + tol:
                v = "CORE-SLIP4" if int(p["full"]) < w * 0.5 else "HOLDS-ABOUT-%d" % n0
            elif h < n0 / 2:
                v = "WRAP"
            elif h > n0 + tol:
                v = "MORE"
            else:
                v = "OTHER"
            out.append("  verdict: %s" % v)
    for o in cap["ovf"]:
        d = int(o["d"])
        dr = [x for x in cap["drain"] if x["tag"] == "OVF" and not x["skip"] and x["d"] == o["d"]
              and x["tr"] == o["tr"]]
        h = held(dr[0], fit, bias) if dr else None
        nf = num(dr[0].get("nf")) if dr else None
        pred_core = " ".join("%02X" % core_status(k + 1) for k in range(len(o["st"])))
        out.append("OVF d=%d tr=%s pre=%s a468=%s st=%s" % (
            d, o["tr"], o["pre"], o["a468"], " ".join("%02X" % s for s in o["st"]) or "-"))
        if o["st"]:
            out.append("  pred st: core %s | NP2kai %s" % (pred_core, " ".join("80" for _ in o["st"])))
        mh = models_held(d, n0)
        out.append("  held=%s (core %d, NP2kai/SATURATE %d, MORE %d, WRAP %d) nf=%s -> %s" % (
            "%.1f" % h if h is not None else "-", mh["CORE-SLIP4"], mh["SATURATE"], mh["MORE"], mh["WRAP"],
            nf if nf is not None else "-", classify(d, o["st"], h, tol, n0)))
    out += new_report(cap)
    for r in cap["restore"]:
        out.append(r)
    out.append("DONE" if cap["done"] else "NOT DONE (the capture ends early: a hang at the last BEGIN)")
    return out


def thr_core_sim(T: int, ns: list):
    """the core's raw/clr bit 4 at the logged byte counts (IRQ enabled from the start, a clear
    write at each logged count): pending latches at count <= T after a write"""
    out = {}
    pending = False
    want = set(ns)
    for n in range(1, max(ns) + 1):
        if n <= T:
            pending = True
        if n in want:
            raw = pending or n <= T
            pending = n <= T
            out[n] = (raw, n <= T)
    return out


def thr_report(cap) -> list:
    out = []
    by = {}
    for r in cap["thr"]:
        by.setdefault(r["v"], []).append(r)
    for v, rows in by.items():
        T = int(rows[0]["t"])
        sim = thr_core_sim(T, [int(r["n"]) for r in rows])
        nmatch = 0
        out.append("THR v=%s threshold %d bytes: n a466 raw clr irr | core raw clr irr | NP2kai raw clr" % (v, T))
        out.append("  (the verdict is on raw/clr; irr is the slave IRR bit 4, which the OPNA shares: INT5 =")
        out.append("   pc9821_irq_share's OR of the OPNA line and this FIFO's, so the core predicts irr = 1")
        out.append("   whenever clr = 1, and irr = 1 above the threshold too while the OPNA line is up)")
        for r in rows:
            n = int(r["n"])
            raw = bool(int(r["raw"], 16) & 0x10)
            clr = bool(int(r["clr"], 16) & 0x10)
            irr = bool(int(r["irr"], 16) & 0x10)
            cr, cc = sim[n]
            m = (raw, clr) == (cr, cc)
            nmatch += m
            note = ""
            if irr and not clr:
                note = "  (IRR held by the other INT5 source)"
            elif clr and not irr:
                note = "  (flag set, IRR clear)"
            out.append("  %5d %s %d %d %d | %d %d %s | 0 0  %s%s" % (
                n, r["a466"], raw, clr, irr, cr, cc, "1" if cc else ">=0", "MATCH-CORE" if m else "DIFF", note))
        lvl = [int(r["n"]) for r in rows if int(r["clr"], 16) & 0x10]
        out.append("  verdict v=%s: %d/%d rows as the core; the flag after a clear holds up to n=%s" % (
            v, nmatch, len(rows), max(lvl) if lvl else "none"))
    return out


def plant(model: str) -> str:
    """a capture as a machine following MODEL would print it (44100 B/s, latency 12 ticks); "xe10" is
    MORE as the Xe10 shows it: filled to 32769 (full one read late) and bit 5, not bit 7, past full"""
    b = ARTIC_HZ / 44100.0
    a = 12.0
    n0 = 32769 if model == "xe10" else FULL

    def t(nbytes):
        return int(round(a + b * nbytes))

    def after(k):
        if model == "core":
            c = core_count_after(k)
        elif model == "saturate":
            c = FULL
        elif model == "more":
            c = FULL + k
        elif model == "wrap":
            c = k if k else FULL
        elif model == "xe10":
            return n0 + k, 0x20 | (k & 1)
        return c, (0x80 if (c >= FULL if model != "wrap" else k == 0) else 0x00)

    L = ["PCMOVF v1 rate=44100 thr_drain=3F play_w=2048 artic=307200",
         "STATE a460=40 a466=41 a468=08 a46a=B0 imrs=75 dac8=E0", "BEGIN:FILL",
         "FILL n=0 a466=41 a468=00", "FILL n=1 a466=00 a468=00", "FILL n=32767 a466=01 a468=00",
         "FILL n=32768 a466=80 a468=00",
         "FILL first_full=32768 first_notempty=1 writes=32768 art=18482 tmo=00", "END:FILL",
         "BEGIN:WCOST", "WCOST n=1024 art=520 full=0", "END:WCOST", "BEGIN:CAL"]

    def drain(tag, dac, n, d, tr, nbytes):
        irq = 0 if nbytes <= DRAIN_THR else t(nbytes - DRAIN_THR)
        return ("DRAIN %s dac=%s n=%d d=%d tr=%d st0=80 nf=%d irq=%d irr=%d empty=%d polls=999 tmo=00" % (
            tag, dac, n, d, tr, 8, irq, irq, t(nbytes)))
    for n, dac, scale in ((4096, "E0", 1), (16384, "E0", 1), (24576, "E0", 1), (16384, "B0", 4)):
        for tr in (1, 2):
            L.append(drain("CAL", dac, n, 0, tr, n // scale))
    L += ["END:CAL", "BEGIN:THR"]
    for v, T in THRS.items():
        ns = sorted({n for n in range(1, FULL + 1) if abs(n - T) <= 4 or n >= FULL - 4})
        sim = thr_core_sim(T, ns)
        for n in ns:
            raw, clr = sim[n] if model == "core" else (False, False)
            L.append("THR v=%02X t=%d n=%d a466=00 raw=%02X clr=%02X irr=%02X" % (
                v, T, n, 0x20 | (0x10 if raw else 0), 0x20 | (0x10 if clr else 0), 0x10 if clr else 0))
    L += ["END:THR", "BEGIN:PLAY"]
    if model == "core":
        pst, pfull, ph = [core_status(k + 1) for k in range(64)], 520, 32766
    elif model == "wrap":
        pst, pfull, ph = [0] * 64, 0, 1500
    elif model == "more":
        pst, pfull, ph = [0x80] * 64, 2048, FULL + 1900
    else:
        pst, pfull, ph = [0x80] * 64, 2048, FULL
    L.append("PLAY d=2048 tr=1 pre=80 a468=B0 art=1050 full=%d fnf=%d st=%s" % (
        pfull, 0 if pfull == 2048 else 1, " ".join("%02X" % s for s in pst)))
    L.append(drain("PLAY", "E0", n0, 2048, 1, ph))
    L += ["END:PLAY", "BEGIN:OVF"]
    for d in DEPTHS:
        for tr in (1, 2):
            L.append("OVF ROW d=%d" % d)
            st = [after(k + 1)[1] for k in range(min(d, 64))]
            c = after(d)[0]
            L.append("OVF d=%d tr=%d pre=80 a468=00 art=%d full=%d fnf=0 st=%s" % (
                d, tr, d, sum(1 for s in st if s & 0x80), " ".join("%02X" % s for s in st)))
            L.append(drain("OVF", "E0", n0, d, tr, c))
    L += ["END:OVF", "RESTORE A468 was=08 now=08 OK", "RESTORE A46A was=B0 now=B0 OK",
          "RESTORE IMRS was=75 now=75 OK", "RESTORE A466 now=41", "PCMOVF DONE"]
    return "\r\n".join(L) + "\r\n"


# ================================================================================================
# v2 sections (CALN, LAT, IRQX, RUNL, DEEP): the dac8 format (STATE dac8=), fills of exactly N0 bytes
# ================================================================================================
N0 = 32768
IRQX_NS = (0, 4096, 8191, 8192, 8193, 12288)
RUNL_DS = (2048, 16384, 32768, 40960, 49152)
DEEP_DS = (0, 256, 2048, 8192, 16384, 32767, 32768, 32769, 40960)
LAT_NS = (32767, 32768, 32769, 32770)
T_RAISE = 6144                      # IRQX T: ticks from the playback start to the threshold raise


def deep_models(d: int) -> dict:
    """the bytes a stopped FIFO holds after N0 + d writes, per hypothesis"""
    tot = N0 + d
    return {"MORE": tot, "SAT64K": min(tot, 65536), "WRAP64K": tot % 65536, "SATURATE": FULL,
            "CORE-SLIP4": core_count_after(d)}


def poll_bytes(r: dict, b: float) -> float:
    """the bytes played between two polls of a drain row (its time resolution)"""
    e, n = num(r.get("empty")), num(r.get("polls"))
    return e / n / b if e and n else 0.0


def b4(v) -> int:
    return 1 if v not in (None, "-", "FF") and int(v, 16) & 0x10 else 0


def lat_report(cap) -> list:
    """LAT: does full (bit 7) lag the write, or need a 32769th byte; when does bit 5 replace it"""
    out = []
    if not cap["lat"]:
        return out
    out.append("LAT the n-th byte, then 0xA466 x8 back to back | d5 d100 d1ms (bit 0 masked)")
    out.append("  pred: core n=32768 80 x8, n>=32769 00 (the slip); LAG: n=32768 00 then 80, n=32769 80/20 "
               "then 20; AT-32769: n=32768 00 x8, n=32769 80 x8")
    first7 = {}
    for r in cap["lat"]:
        n = int(r["n"])
        st = [x & 0xFE for x in r["st"]]
        late = [int(r[k], 16) & 0xFE for k in ("d5", "d100", "d1ms")]
        k7 = next((i for i, x in enumerate(st + late) if x & 0x80), None)
        first7.setdefault(n, []).append(k7)
        out.append("  n=%d tr=%s %s | %s  bit7 first at read %s, bit5 %s" % (
            n, r["tr"], " ".join("%02X" % x for x in st), " ".join("%02X" % x for x in late),
            "-" if k7 is None else k7, "set" if any(x & 0x20 for x in st + late) else "clear"))
    f8 = first7.get(32768, [])
    f9 = first7.get(32769, [])
    if f8 and all(k == 0 for k in f8):
        v = "IMMEDIATE (full reads 1 straight after the 32768th byte)"
    elif f8 and all(k is not None and k > 0 for k in f8):
        v = "LAG (full reads 1 only from read %s after the 32768th byte)" % "/".join(str(k) for k in f8)
    elif f8 and all(k is None for k in f8) and f9 and all(k == 0 for k in f9):
        v = "AT-32769 (no full at 32768 bytes; full straight after the 32769th)"
    else:
        v = "OTHER"
    out.append("  verdict LAT: " + v)
    return out


def irqx_s_pred(n: int) -> dict:
    """model -> (bit 4 after 1 ms stopped, bytes left at the first bit 4 while playing or None)"""
    T = DRAIN_THR
    return {"LEVEL<=": (int(n <= T), n if n <= T else T),
            "LEVEL<-PLAYING": (0, n if n < T else T - 1),
            "CROSSING": (0, None if n < T else T - 1),
            # a latch set while playing when the count reaches threshold-1 (by a drain step or a
            # write) or when playback starts on it: n = T-1 sets at the start, n < T-1 never
            "LATCH": (0, None if n < T - 1 else T - 1)}


def irqx_report(cap, fit) -> list:
    out = []
    xs = cap["irqx"]
    if not (xs["S"] or xs["L"] or xs["T"]):
        return out
    b = fit[1] if fit else ARTIC_HZ / 44100.0
    a = fit[0] if fit else 0.0
    if xs["S"]:
        out.append("IRQX S (threshold 8192 bytes): n | bit4 stopped at once/1 ms | first bit4 while playing "
                   "(bytes left) | IRR at start/first poll | OPNA o0 o1")
        ok = {m: True for m in irqx_s_pred(0)}
        for r in xs["S"]:
            n = int(r["n"])
            emp = num(r.get("empty"))
            hn = None if emp is None else (emp - a) / b
            if hn is not None and abs(hn - n) > max(64.0, 0.01 * n):
                out.append("  n=%-5d tr=%s VOID: the drain held %.0f bytes, not n (the FIFO was not as filled)" % (
                    n, r["tr"], hn))
                continue
            irq = num(r.get("irq"))
            left = None if irq is None else n - max(0.0, (irq - a) / b)
            obs = (b4(r["a1ms"]), left)
            tol = 3 + 2 * poll_bytes(r, b)
            hit = []
            for m, (pb, pl) in irqx_s_pred(n).items():
                good = pb == obs[0] and ((pl is None and left is None) or
                                         (pl is not None and left is not None and abs(left - pl) <= tol))
                ok[m] &= good
                if good:
                    hit.append(m)
            irr = num(r.get("irr"))
            note = ("IRR bit 4 already set before the start (the OPNA's INT5?): IRR says nothing"
                    if b4(r["i0"]) else "IRR bit 4 never set" if irr is None else
                    "IRR bit 4 set %s ticks in (%s bit 4 at %s)" % (irr, "with" if irq == irr else "not with",
                                                                     r.get("irq")))
            out.append("  n=%-5d tr=%s %d/%d | %s | i0=%s i1=%s | %s %s  -> %s; %s" % (
                n, r["tr"], b4(r["a0"]), b4(r["a1ms"]), "never" if left is None else "%.0f" % left,
                r["i0"], r["i1"], r["o0"], r["o1"], " = ".join(hit) or "OTHER", note))
        out.append("  pred (bit4 1 ms, left): " + "; ".join(
            "n=%d %s" % (n, " ".join("%s %s/%s" % (m, p[0], "never" if p[1] is None else p[1])
                                     for m, p in irqx_s_pred(n).items())) for n in IRQX_NS))
        out.append("  verdict IRQX S: %s" % (" = ".join(m for m, v in ok.items() if v) or "OTHER"))
    if xs["L"]:
        out.append("IRQX L (bit 4 after it is set): l = reads set of 10; c = after a clear write; w = after 64 "
                   "bytes below the threshold; r0/r1 = after 4096 bytes, before/after a clear; t2 = to bit 4 again")
        out.append("  pred (l c0 c1ms w0 w10ms r0 r1): core 10 1 1 1 1 1 0 | NP2kai level with the write delay "
                   "10 1 1 0 1 0 0 | LEVEL-PLAYING 10 1 1 1 1 0 0 | LATCH-EDGE 10 0 0 0 0 0 0 and t2 set | "
                   "HOLD-CLEAR (bit 4 written 0 holds the flag clear) 10 0 0 0 0 0 0 and t2 never | LATCH (set "
                   "as the count reaches threshold-1 by a drain or a write: the 4096 bytes pass it) 10 0 0 0 0 1 0")
        pv = {"CORE": (10, 1, 1, 1, 1, 1, 0), "NP2KAI-WRITE-DELAY": (10, 1, 1, 0, 1, 0, 0),
              "LEVEL-PLAYING": (10, 1, 1, 1, 1, 0, 0), "LATCH-EDGE": (10, 0, 0, 0, 0, 0, 0),
              "LATCH": (10, 0, 0, 0, 0, 1, 0)}
        votes = []
        for r in xs["L"]:
            if r.get("ok") != "1":
                out.append("  tr=%s bit 4 never set within 1 s (irq=%s) -> NO-FLAG" % (r["tr"], r.get("irq")))
                votes.append("NO-FLAG")
                continue
            v = (int(r["l"]), b4(r["c0"]), b4(r["c1ms"]), b4(r["w0"]), b4(r["w10ms"]), b4(r["r0"]), b4(r["r1"]))
            t2 = num(r.get("t2"))
            hit = [m for m, p in pv.items() if p == v]
            if hit == ["LATCH-EDGE"] and t2 is None:
                hit = ["HOLD-CLEAR"]
            votes.append(" = ".join(hit) or "OTHER")
            out.append("  tr=%s l=%d c0/c100/c1ms=%d%d%d w0/w100/w1ms/w10ms=%d%d%d%d r0/r1=%d%d t2=%s (%s bytes) "
                       "irr at set/after clear %s/%s -> %s" % (
                           r["tr"], v[0], b4(r["c0"]), b4(r["c100"]), b4(r["c1ms"]), b4(r["w0"]), b4(r["w100"]),
                           b4(r["w1ms"]), b4(r["w10ms"]), v[5], v[6], r.get("t2"),
                           "%.0f" % (t2 / b) if t2 is not None else "-", r["ia"], r["ic"], votes[-1]))
        out.append("  verdict IRQX L: %s" % (votes[0] if len(set(votes)) == 1 else "MIXED " + "/".join(votes)))
    if xs["T"]:
        out.append("IRQX T (12288 bytes at threshold 4096; 20 ms in the threshold is raised to 16384)")
        out.append("  pred: AT-RAISE (a level, or an edge of count < threshold) bit4 at once; NEVER (set only "
                   "when a drain step reaches threshold - 1); OLD-THRESHOLD (the write ignored while playing) "
                   "bit4 at about 4095 left")
        votes = []
        for r in xs["T"]:
            irq = num(r.get("irq"))
            at_raise = 12288 - max(0.0, (T_RAISE - a) / b)
            left = None if irq is None else at_raise - irq / b
            tol = 3 + 2 * poll_bytes(r, b)
            if b4(r["tp"]):
                v = "SET-BEFORE"
            elif b4(r["t0"]) or b4(r["t1ms"]):
                v = "AT-RAISE"
            elif irq is None:
                v = "NEVER"
            else:
                v = "OLD-THRESHOLD" if abs(left - 4095) <= tol + 1 else "OTHER"
            votes.append(v)
            out.append("  tr=%s before %d, at once %d, 1 ms %d, first bit4 %s ticks after the raise (left %s) "
                       "i0=%s i1=%s -> %s" % (r["tr"], b4(r["tp"]), b4(r["t0"]), b4(r["t1ms"]), r.get("irq"),
                                              "-" if left is None else "%.0f" % left, r["i0"], r["i1"], v))
        out.append("  verdict IRQX T: %s" % (votes[0] if len(set(votes)) == 1 else "MIXED " + "/".join(votes)))
    return out


def tl_text(tl) -> str:
    return " ".join("%d:%02X" % x for x in tl[:6]) + (" ..." if len(tl) > 6 else "")


def runl_report(cap, fit) -> list:
    out = []
    if not cap["runl"]:
        return out
    a, b = (fit[0], fit[1]) if fit else (0.0, ARTIC_HZ / 44100.0)
    ref = cap["runl_ref"]
    rmx = int(ref["mx"]) if ref else None
    out.append("RUNL (written past 32768 while playing): REF 1024 writes art=%s mx=%s per 256" % (
        ref.get("art") if ref else "-", rmx))
    out.append("  pred held at the end: MORE 32768 + d - played (no ceiling); CORE-SLIP4 32765..32768; a ceiling "
               "L shows as about L held and bytes lost; a write that waits shows as mx >> REF")
    verdicts = []
    for r in cap["runl"]:
        d = int(r["d"])
        wn = int(r["wn"])
        dr = [x for x in cap["drain"] if x["tag"] == "RUNL" and x.get("d") == r["d"] and x.get("tr") == r["tr"]]
        emp = num(dr[0].get("empty")) if dr else None
        played = max(0.0, (int(r["burst"]) - a) / b)
        exp = N0 + wn - played
        held_ = emp / b if emp is not None else None
        lost = exp - held_ if held_ is not None else None
        stall = (rmx is not None and int(r["mx"]) > 3 * rmx) or r.get("wtmo") == "01"
        g = poll_bytes(dr[0], b) if dr else 0.0
        if held_ is None:
            v = "NODATA"
        elif stall:
            v = "WAITS"
        elif int(r["c40"]) > 0 or held_ < N0 / 2:
            v = "WRAP"
        elif abs(lost) <= 6 + g + 0.0005 * exp:
            v = "MORE"
        elif abs(held_ - 32766.5) <= 4 + g and int(r["c80"]) > 0:
            v = "CORE-SLIP4"
        else:
            v = "LOSES"
        verdicts.append((d, v, held_, exp))
        out.append("  d=%d tr=%s burst %s ticks (%.0f played) mx=%s at %s: expected %.0f held %s lost %s; "
                   "c80/c40/c20=%s/%s/%s ntr=%s tl=%s -> %s" % (
                       d, r["tr"], r["burst"], played, r["mx"], r["mxi"], exp,
                       "-" if held_ is None else "%.1f" % held_, "-" if lost is None else "%.1f" % lost,
                       r["c80"], r["c40"], r["c20"], r["ntr"], tl_text(r["tl"]) or "-", v))
    more = [x for x in verdicts if x[1] == "MORE"]
    if more:
        out.append("  verdict RUNL: every byte kept up to a count of %.0f (d=%d)%s" % (
            max(x[3] for x in more), max(x[0] for x in more),
            "" if len(more) == len(verdicts) else "; " + ", ".join(dict.fromkeys(
                "d=%d %s (held %s)" % (d, v, "-" if h is None else "%.0f" % h)
                for d, v, h, _ in verdicts if v != "MORE"))))
    else:
        out.append("  verdict RUNL: %s" % ", ".join(sorted({v for _, v, _, _ in verdicts})))
    return out


def deep_report(cap, fit) -> list:
    out = []
    if not cap["deep"]:
        return out
    hs = [held(x, fit) for x in cap["drain"] if x["tag"] == "DEEP" and not x["skip"] and x.get("d") == "0"]
    hs = [h for h in hs if h is not None]
    bias = sum(hs) / len(hs) - N0 if hs and fit else 0.0
    tol = max(1.5, 3 * fit[2] / fit[1]) if fit else 1.5
    out.append("DEEP (written past 32768, playback stopped; held from the CALN fit, %+.2f byte offset from d=0)" % bias)
    out.append("  pred held: MORE 32768+d | SAT64K min(32768+d, 65536) | WRAP64K (32768+d) mod 65536 | "
               "SATURATE 32768 | CORE-SLIP4 32765+(d-1)%4")
    rows = []
    for r in cap["deep"]:
        d = int(r["d"])
        dr = [x for x in cap["drain"] if x["tag"] == "DEEP" and x.get("d") == r["d"] and x.get("tr") == r["tr"]]
        h = held(dr[0], fit, bias) if dr else None
        tl_ = tol + (poll_bytes(dr[0], fit[1]) if dr and fit else 0.0)
        if h is None:
            v = "NODATA"
        elif d == 0:
            v = "FULL-HOLDS-32768" if abs(h - N0) <= tl_ else "OTHER"
        else:
            near = sorted((abs(h - hv), m) for m, hv in deep_models(d).items())
            tie = max(0.5, tl_ - tol)
            v = " = ".join(m for e, m in near if e <= tl_ and abs(e - near[0][0]) < tie) or "OTHER"
        rows.append((d, h, v))
        out.append("  d=%-5d tr=%s pre=%s held=%s c80/c40/c20=%s/%s/%s ntr=%s tl=%s mx=%s -> %s" % (
            d, r["tr"], r["pre"], "-" if h is None else "%.1f" % h, r["c80"], r["c40"], r["c20"], r["ntr"],
            tl_text(r["tl"]) or "-", r["mx"], v))
    for ln in cap["skips"]:
        if ln.startswith("DEEP SKIP"):
            out.append("  " + ln)
    kept = sorted({d for d, h, v in rows if "MORE" in v.split(" = ")})
    short = sorted({(d, round(h)) for d, h, v in rows if d and h is not None and "MORE" not in v.split(" = ")})
    names = sorted({v for d, _, v in rows if d})
    if kept and not short:
        out.append("  verdict DEEP: MORE - every row holds 32768 + d, up to %d bytes (no ceiling below it)" % (
            N0 + max(kept)))
    elif short:
        out.append("  verdict DEEP: holds 32768 + d at d=%s; short at %s -> %s" % (
            ",".join(str(d) for d in kept) or "-", ", ".join("d=%d (%d held of %d)" % (d, h, N0 + d)
                                                            for d, h in short), " / ".join(names)))
    return out


def new_report(cap) -> list:
    out = []
    for ln in cap["skips"]:
        if ln.startswith("V2 SKIP") or ln.startswith("LAT SKIP"):
            out.append(ln)
    fitn = fit_cal(cap, "CALN")
    if fitn:
        a, b, res = fitn
        out.append("CALN fit (dac=%s): t_empty = %.1f + %.4f * n ticks -> %.1f bytes/s, worst residual %.1f ticks" % (
            cap["state"].get("dac8"), a, b, ARTIC_HZ / b, res))
    elif any(x["tag"] == "CALN" for x in cap["drain"]):
        out.append("CALN fit: not enough drains")
    out += lat_report(cap)
    out += irqx_report(cap, fitn)
    out += runl_report(cap, fitn)
    out += deep_report(cap, fitn)
    out += latg_report(cap)
    out += b5_report(cap)
    return out


# /S (PCMST.TXT): LATG, the 0xA466 read lag as a time; B5, what clears bit 5.
# todo/audio/pcm86-status.md test steps 1 and 5. Bit 0 (the sample clock) is masked everywhere.
def latg_report(cap) -> list:
    """per row: the stale trials at each g (a read differing from the settled read 1 ms later), the
    smallest g from which every later g is clean (the window), and whether a stale read returns"""
    if not cap["latg"]:
        return []
    ps, ks = cap["latg_k"] if cap["latg_k"] else (0, [])
    out = ["LATG the n-th byte, k loop turns (%d ps each), ONE 0xA466 read; stale = differs from the "
           "read 1 ms later (bit 0 masked)" % ps]
    rows = {}
    for r in cap["latg"]:
        key = (r["f"], int(r["r"]), int(r["n"]))
        rows.setdefault(key, {})[int(r["g"])] = r
    wins = []
    for key in sorted(rows):
        gs = rows[key]
        stale = {}
        for g, r in gs.items():
            stale[g] = sum(1 for a, b in zip(r["st"], r["set"]) if (a & 0xFE) != (b & 0xFE))
        order = sorted(stale)
        settle = None
        for i, g in enumerate(order):
            if all(stale[h] == 0 for h in order[i:]):
                settle = g
                break
        first_clean = next((g for g in order if stale[g] == 0), None)
        back = first_clean is not None and any(stale[g] for g in order if g > first_clean)
        ns = (lambda g: ks[g] * ps / 1000.0 if g is not None and g < len(ks) else None)
        stale_any = any(stale.values())
        if settle is None:
            v = "NO-SETTLE"
        elif not stale_any:
            v = "IMMEDIATE"
        else:
            v = "WINDOW below %.0f ns (g=%d), above %.0f ns" % (ns(settle), settle, ns(settle - 1) if settle else 0)
            wins.append((key, ns(settle)))
        out.append("  f=%s r=%d n=%d set=%02X stale/8 by g: %s -> %s%s" % (
            key[0], key[1], key[2], gs[order[-1]]["set"][0] & 0xFE, " ".join(str(stale[g]) for g in order), v,
            " (a stale read RETURNS after a clean g)" if back else ""))
    if wins:
        lo = min(w for _, w in wins)
        hi = max(w for _, w in wins)
        out.append("  verdict LATG: %s window, settled by %.0f-%.0f ns after the write's OUT%s" % (
            "a flat" if hi - lo <= 250 else "a format- or rate-dependent", lo, hi,
            "" if hi - lo <= 250 else " (rows differ by more than one g step)"))
    else:
        out.append("  verdict LATG: IMMEDIATE (no row shows a stale read)")
    return out


def b5_report(cap) -> list:
    if not (cap["b5"] or cap["b5_drain"]):
        return []
    out = ["B5 32770 bytes (bit 5 set), one action, 0xA466 at 1 ms and 100 ms after it"]
    clears = []
    for r in cap["b5"]:
        pre, p1, p100 = (int(r[k], 16) for k in ("pre", "p1", "p100"))
        c = "clears" if (pre & 0x20) and not (p1 & 0x20) else "clears late" if (pre & 0x20) and not (p100 & 0x20) \
            else "keeps" if pre & 0x20 else "pre has no bit 5"
        out.append("  a=%s tr=%s pre=%02X p1=%02X p100=%02X -> %s" % (r["a"], r["tr"], pre, p1, p100, c))
        if c.startswith("clears"):
            clears.append(r["a"])
    for r in cap["b5_drain"]:
        t5 = next((t for t, st in r["tl"] if not st & 0x20), None)
        emp = num(r.get("empty"))
        out.append("  DRAIN tr=%s st0=%s empty=%s tl=%s -> bit 5 %s" % (
            r["tr"], r.get("st0"), r.get("empty"), " ".join("%d:%02X" % x for x in r["tl"]),
            "never clears before empty" if t5 is None else "clears at %d ticks (about %d bytes played, %d left)" % (
                t5, round(t5 * 44100 / ARTIC_HZ), 34000 - round(t5 * 44100 / ARTIC_HZ))))
        if t5 is not None:
            clears.append("DRAIN")
    out.append("  verdict B5: %s" % ("cleared by " + ",".join(sorted(set(clears))) if clears
                                     else "none of the actions or the drain clears bit 5 (only a FIFO reset)"))
    return out


def plant_new(model: str) -> list:
    """the v2 rows as a machine following MODEL would print them: core, machine (a FIFO past 80 KiB,
    full one read late, bit 5 past full, bit 4 set only when a drain step crosses the threshold and
    latched), hold (the machine with bit 4 held clear while 0xA468 bit 4 is written 0), sat64 / wrap64 (the
    machine with a 64 KiB ceiling / a 16-bit count)"""
    b = ARTIC_HZ / 44100.0
    a = 12.0
    L = ["BEGIN:CALN"]

    def t(nb):
        return int(round(a + b * nb))
    for n in (8192, 32768):
        for tr in (1, 2, 3):
            L.append("DRAIN CALN dac=E0 n=%d d=0 tr=%d st0=00 nf=3 irq=3 irr=3 empty=%d polls=%d tmo=00" % (
                n, tr, t(n), t(n) // 6))
    L += ["END:CALN", "BEGIN:LAT"]
    for n in LAT_NS:
        for tr in (1, 2, 3):
            if model == "core":
                v = 0x80 if n == 32768 else 0
                st, late = [v] * 8, [v] * 3
            else:
                after = 0x80 if n == 32768 else 0x20 if n > 32768 else 0
                before = 0x80 if n == 32769 else 0x20 if n > 32769 else 0
                st, late = [before] + [after] * 7, [after] * 3
            L.append("LAT n=%d tr=%d st=%s d5=%02X d100=%02X d1ms=%02X a468=00" % (
                n, tr, " ".join("%02X" % x for x in st), *late))
    L += ["END:LAT", "BEGIN:IRQX"]
    for n in IRQX_NS:
        for tr in (1, 2, 3):
            if model == "core":
                bit, left = irqx_s_pred(n)["LEVEL<="]
            else:
                bit, left = irqx_s_pred(n)["LATCH"]
            irq = "-" if left is None else str(int(round(a + b * (n - left))))
            L.append("IRQX S n=%d tr=%d o0=03 o1=00 i0=10 a0=%02X a1ms=%02X st0=00 i1=10 irq=%s off=- nirq=9 "
                     "irr=3 empty=%d polls=%d tmo=00" % (n, tr, 0x20 | bit << 4, 0x20 | bit << 4, irq, t(n), t(n) // 6))
    for tr in (1, 2, 3):
        v = ((10, 1, 1, 1, 1, 1, 0) if model == "core" else (10, 0, 0, 0, 0, 0, 0) if model == "hold"
             else (10, 0, 0, 0, 0, 1, 0))
        h = lambda x: "%02X" % (0xA0 | x << 4)   # noqa: E731
        L.append("IRQX L tr=%d ok=1 o0=03 o1=00 i0=10 irq=%d ia=10 l=%d c0=%s c100=%s c1ms=%s ic=10 w0=%s w100=%s "
                 "w1ms=%s w10ms=%s r0=%s r1=%s t2=%s" % (tr, t(4097), v[0], h(v[1]), h(v[1]), h(v[2]), h(v[3]),
                                                           h(v[3]), h(v[3]), h(v[4]), h(v[5]), h(v[6]),
                                                           "-" if model == "hold" else "22000"))
    for tr in (1, 2, 3):
        irq = "3" if model == "core" else "-"
        bit = 1 if model == "core" else 0
        L.append("IRQX T tr=%d o0=03 o1=00 i0=10 tp=A0 t0=%02X t1ms=%02X i1=10 irq=%s off=- nirq=9 irr=3 "
                 "empty=80000 polls=13000 tmo=00" % (tr, 0xA0 | bit << 4, 0xA0 | bit << 4, irq))
    L += ["END:IRQX", "BEGIN:RUNL", "RUNL REF n=1024 art=700 mx=180"]
    cap_ = {"sat64": 65536, "wrap64": None}.get(model)
    per = 0.7                                   # ticks per write
    for d in RUNL_DS:
        for tr in (1, 2, 3):
            burst = int(round(a + per * d))
            played = (burst - a) / b
            if model == "core":
                h, c80, tl = 32766, d // 4, "1:00 4:80 5:00"
            else:
                h = N0 + d - played
                c80, tl = 0, "1:20"
                if cap_ and N0 + d - played > cap_:
                    h = cap_
                if model == "wrap64" and h >= 65536:
                    h -= 65536
                    tl = "1:20 %d:40" % (65536 - N0 + 1)
            L.append("RUNL ROW d=%d" % d)
            L.append("RUNL d=%d tr=%d st0=20 burst=%d pre=20 a468=A0 art=%d mx=180 mxi=256 wn=%d wtmo=00 c80=%d "
                     "c40=%d c20=%d ntr=1 tl=%s" % (d, tr, burst, burst, d, c80, 1 if "40" in tl[4:] else 0,
                                                     0 if model == "core" else d, tl))
            L.append("DRAIN RUNL dac=E0 n=32768 d=%d tr=%d st0=20 nf=3 irq=9 irr=3 empty=%d polls=%d tmo=00" % (
                d, tr, int(round(b * h)), max(1, int(b * h) // 6)))
    L += ["END:RUNL", "BEGIN:DEEP"]
    for d in DEEP_DS:
        for tr in (1, 2, 3):
            if model == "core":
                h = deep_models(d)["CORE-SLIP4"] if d else N0
            else:
                h = deep_models(d)[{"machine": "MORE", "hold": "MORE", "sat64": "SAT64K", "wrap64": "WRAP64K"}[model]]
            L.append("DEEP ROW d=%d" % d)
            L.append("DEEP d=%d tr=%d pre=20 a468=00 art=%d mx=180 mxi=256 wn=%d wtmo=00 c80=0 c40=0 c20=%d ntr=1 "
                     "tl=1:20" % (d, tr, d, d, d))
            L.append("DRAIN DEEP dac=E0 n=32768 d=%d tr=%d st0=20 nf=3 irq=9 irr=3 empty=%d polls=%d tmo=00" % (
                d, tr, t(h), max(1, t(h) // 6)))
    L.append("END:DEEP")
    return L


NEW_WANT = {
    "core": {"LAT": "IMMEDIATE", "IRQX S": "LEVEL<=", "IRQX L": "CORE", "IRQX T": "AT-RAISE",
             "RUNL": "CORE-SLIP4", "DEEP": "CORE-SLIP4"},
    "machine": {"LAT": "LAG", "IRQX S": "=LATCH", "IRQX L": "=LATCH", "IRQX T": "NEVER",
                "RUNL": "every byte kept", "DEEP": "MORE - every row"},
    "hold": {"IRQX L": "HOLD-CLEAR"},
    "sat64": {"LAT": "LAG", "RUNL": "d=40960 LOSES", "DEEP": "SAT64K"},
    "wrap64": {"LAT": "LAG", "RUNL": "d=40960 WRAP", "DEEP": "WRAP64K"},
}


def selftest_new() -> int:
    bad = 0
    for model, want in NEW_WANT.items():
        text = plant(model if model in ("core",) else "more")
        lines = text.rstrip("\r\n").split("\r\n")
        lines = lines[:-6] + plant_new(model) + lines[-6:]
        cap = parse("\r\n".join(lines) + "\r\n")
        rep = new_report(cap)
        for key, frag in want.items():
            got = [ln for ln in rep if ln.startswith("  verdict %s:" % key)]
            exact = frag.startswith("=")       # "=X": the verdict is X alone
            if not got or (got[0].split(": ", 1)[1] != frag[1:] if exact else frag not in got[0]):
                print("selftest v2 %s %s: want %r, got %s" % (model, key, frag, got))
                bad += 1
    skip = ["V2 SKIP cap (FILL read full before 32768 bytes)", "LAT SKIP stall n=32769"]
    rep = new_report(parse("\r\n".join(skip) + "\r\n"))
    for ln in skip:
        if ln not in rep:
            print("selftest v2 skip line %r not reported" % ln)
            bad += 1
    print("selftest v2 sections: %s" % ("PASS" if not bad else "FAIL"))
    return bad


def plant_st(model: str) -> str:
    """a PCMOVF /S capture: model 'lag' (a 1.2 us window, bit 5 cleared only by a reset; the core at
    2273b5f75) or 'now' (no window, bit 5 cleared when the drain falls below 32768)"""
    ps = 75000
    ks = [round(g * 200000 / ps) for g in range(21)]
    L = ["PCMST v1 /S: LATG and B5 dac=dac8 artic=307200", "BEGIN:LATG"]
    L += ["LATG CAL turns=200000 tr=%d ticks=921" % t for t in (1, 2, 3)]
    L.append("LATG K ps=%d k=%s" % (ps, " ".join(map(str, ks))))
    flags = {1: (0x40, 0x00), 32767: (0x00, 0x00), 32768: (0x00, 0x80), 32769: (0x80, 0x20)}
    for f, r, n in (("E0", 0, 1), ("E0", 0, 32767), ("E0", 0, 32768), ("E0", 0, 32769), ("B0", 0, 32768),
                    ("E0", 6, 32768)):
        before, after = flags[n]
        for g in range(21):
            stale = model == "lag" and ks[g] * ps / 1000.0 < 1200
            st = [(before if stale else after) | (tr & 1) for tr in range(8)]
            L.append("LATG f=%s r=%d n=%d g=%d k=%d st=%s set=%s" % (
                f, r, n, g, ks[g], " ".join("%02X" % x for x in st), " ".join("%02X" % after for _ in st)))
    L += ["END:LATG", "BEGIN:B5"]
    for a in ("NONE", "STOP", "START", "FLAGCLR", "FMT", "FMTB0", "VOL", "A460"):
        for tr in (1, 2):
            p = 0x00 if (model == "now" and a == "START") else 0x20
            L.append("B5 a=%s tr=%d pre=20 p1=%02X p100=%02X" % (a, tr, 0x20 if a != "START" else p, p))
    for tr in (1, 2):
        tl = "1:20 200000:60" if model == "lag" else "1:20 8300:00 200000:40"
        L.append("B5 DRAIN n=34000 tr=%d st0=20 empty=236850 tmo=00 tl=%s" % (tr, tl))
    L += ["END:B5", "PCMOVF DONE"]
    return "\r\n".join(L) + "\r\n"


def selftest_st() -> int:
    bad = 0
    want = {"lag": ("verdict LATG: a flat window, settled by 1200-1200 ns", "verdict B5: none of the actions"),
            "now": ("verdict LATG: IMMEDIATE", "verdict B5: cleared by DRAIN,START")}
    for model, (wl, wb) in want.items():
        rep = latg_report(parse(plant_st(model))) + b5_report(parse(plant_st(model)))
        for w in (wl, wb):
            if not any(w in ln for ln in rep):
                print("selftest /S %s: want %r in\n  %s" % (model, w, "\n  ".join(rep)))
                bad += 1
    print("selftest /S (LATG, B5): %s" % ("PASS" if not bad else "FAIL"))
    return bad


def selftest() -> int:
    want = {"core": "CORE-SLIP4", "saturate": "SATURATE", "more": "MORE", "wrap": "WRAP", "xe10": "MORE"}
    bad = 0
    for model, verdict in want.items():
        cap = parse(plant(model))
        rep = report(cap)
        ovf = [ln for ln in rep if ln.startswith("  held=")]
        for d, ln in zip([d for d in DEPTHS for _ in (1, 2)], ovf):
            exp = verdict if d else "FULL-HOLDS-%d" % (32769 if model == "xe10" else FULL)
            got = ln.rsplit("-> ", 1)[1]
            if got != exp:
                print("selftest %s d=%d: got %s want %s" % (model, d, got, exp))
                bad += 1
        thr = [ln for ln in rep if ln.startswith("  verdict v=")]
        if model == "core" and not all(ln.split(": ")[1].split()[0].split("/")[0] ==
                                       ln.split(": ")[1].split()[0].split("/")[1] for ln in thr):
            print("selftest core THR rows not all MATCH-CORE")
            bad += 1
        fit = fit_cal(cap)
        if fit is None or abs(ARTIC_HZ / fit[1] - 44100) > 5:
            print("selftest %s: CAL fit off" % model)
            bad += 1
        if not cap["done"]:
            bad += 1
    bad += selftest_new()
    bad += selftest_st()
    print("selftest: %s" % ("PASS" if not bad else "FAIL"))
    return 1 if bad else 0


def main(argv) -> int:
    if len(argv) == 2 and argv[1] == "--selftest":
        return selftest()
    if len(argv) not in (2, 3):
        print(__doc__)
        return 2
    for path in argv[1:]:
        with open(path, "rb") as f:
            cap = parse(f.read().decode("ascii", "replace"))
        print("==== %s" % path)
        print("\n".join(report(cap)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
