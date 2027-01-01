#!/usr/bin/env python3
"""Generate a build profile's main PLL and constraints from ONE template each (engine behind build_profile.py).

generate_pll: tools/profile/pll_template.v through qmegawiz in the Quartus container, cached under
.build/pll-cache/<key>/, read back and checked against the request. derive_sdram_phase: the SDRAM_CLK
pin-clock phase from the SDC's SDRAM I/O model (IO_MODEL). render_sdc: tools/profile/z486_mister.sdc.in
with its computed block filled in.

"""

from __future__ import annotations

import argparse
import base64
import dataclasses
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
from decimal import Decimal
from fractions import Fraction
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parents[1]
PROJECT_DIR = TOOLS_DIR.parent
PROFILE_DIR = TOOLS_DIR / "profile"
PLL_TEMPLATE = PROFILE_DIR / "pll_template.v"
SDC_TEMPLATE = PROFILE_DIR / "z486_mister.sdc.in"
TRACKED_PLL_QIP2 = Path("tools/profile/pll_0002.qip")

GENERATOR_VERSION = "3"

PLL_FILES = (Path("pll.v"), Path("pll.qip"), Path("pll/pll_0002.v"))
PLL_SIDE_FILES = ("pll.bsf", "pll.cmp", "pll.ppf", "pll.sip", "pll.spd", "pll_sim",
                  "pll_sim.f")

PLL_OUTPUTS = 2
PIN_CLOCK_OUTPUT = 1
REFERENCE_CLOCK_HZ = 50_000_000
QMEGAWIZ = "/opt/intelFPGA/quartus/bin/qmegawiz"
DEFAULT_IMAGE = "docker.io/raetro/quartus:mister"

SDC_BLOCK_PLACEHOLDER = "@PROFILE_SPECIFIC@"
SDC_PROFILE_BEGIN = "# >>> PROFILE-SPECIFIC"
SDC_PROFILE_END = "# <<< PROFILE-SPECIFIC"


class GenerationError(RuntimeError):
    pass


def mhz_text(hz: int) -> str:
    text = format((Decimal(hz) / Decimal(1_000_000)).normalize(), "f")
    return text if "." in text else text + ".0"


def parse_mhz(text: str) -> int:
    value = Decimal(text.replace("MHz", "").strip()) * 1_000_000
    if value != value.to_integral_value():
        raise ValueError(f"{text!r} is not a whole number of Hz")
    return int(value)


def hz_from_mhz_arg(text: str) -> int:
    return parse_mhz(str(text))


def ns(x: Fraction | float) -> str:
    return f"{float(x):.3f}"


IO_MODEL_PHASE0_NS = 4.0
IO_MODEL_PERIOD0_NS = 10.0
IO_FITS: dict[str, dict[str, dict[str, float]]] = {
    "FIT_A": {
        "7_slow_1100mv_100c":   {"out_setup": 0.668, "out_hold": 2.398, "in_setup": 1.976, "in_hold": 0.016},
        "7_slow_1100mv_-40c":   {"out_setup": 0.735, "out_hold": 2.542, "in_setup": 2.408, "in_hold": -0.255},
        "MIN_fast_1100mv_100c": {"out_setup": 1.544, "out_hold": 3.801, "in_setup": 5.176, "in_hold": -1.481},
        "MIN_fast_1100mv_-40c": {"out_setup": 1.603, "out_hold": 3.861, "in_setup": 5.585, "in_hold": -1.906},
    },
    "FIT_B": {
        "7_slow_1100mv_100c":   {"out_setup": -0.092, "out_hold": 3.482, "in_setup": 1.976, "in_hold": 0.016},
        "7_slow_1100mv_-40c":   {"out_setup": -0.021, "out_hold": 3.598, "in_setup": 2.408, "in_hold": -0.255},
        "MIN_fast_1100mv_100c": {"out_setup": 1.157, "out_hold": 4.377, "in_setup": 5.176, "in_hold": -1.481},
        "MIN_fast_1100mv_-40c": {"out_setup": 1.260, "out_hold": 4.344, "in_setup": 5.585, "in_hold": -1.906},
    },
}
IO_MODEL: dict[str, dict[str, float]] = {
    corner: {group: min(fit[corner][group] for fit in IO_FITS.values())
             for group in IO_FITS["FIT_A"][corner]}
    for corner in IO_FITS["FIT_A"]
}
IO_SLOPES = {
    "out_setup": (+1, 0),
    "out_hold": (-1, +1),
    "in_setup": (-1, +2),
    "in_hold": (+1, -1),
}
PHASE_GUARD_NS = 0.1


def predict_io(phase_ns: float, period_ns: float) -> dict[str, dict[str, float]]:
    dphi = phase_ns - IO_MODEL_PHASE0_NS
    dt = period_ns - IO_MODEL_PERIOD0_NS
    out: dict[str, dict[str, float]] = {}
    for corner, groups in IO_MODEL.items():
        out[corner] = {g: round(s + IO_SLOPES[g][0] * dphi + IO_SLOPES[g][1] * dt, 3)
                       for g, s in groups.items()}
    return out


def io_worst(prediction: dict[str, dict[str, float]]) -> tuple[float, str, str]:
    worst = None
    for corner, groups in prediction.items():
        for group, slack in groups.items():
            if worst is None or slack < worst[0]:
                worst = (slack, corner, group)
    assert worst is not None
    return worst


def derive_sdram_phase(clk_hz: int) -> dict:
    period_ns = 1e9 / clk_hz
    dt = period_ns - IO_MODEL_PERIOD0_NS
    a = min(min(g["out_setup"], g["in_hold"] - dt) for g in IO_MODEL.values())
    b = min(min(g["out_hold"] + dt, g["in_setup"] + 2 * dt) for g in IO_MODEL.values())
    phase_ns = IO_MODEL_PHASE0_NS + (b - a) / 2
    clamped = False
    lo, hi = PHASE_GUARD_NS, period_ns - PHASE_GUARD_NS
    if not lo <= phase_ns <= hi:
        clamped = True
        phase_ns = min(max(phase_ns, lo), hi)
    phase_ps = int(round(phase_ns * 1000))
    prediction = predict_io(phase_ps / 1000, period_ns)
    worst = io_worst(prediction)
    return {
        "phase_ps": phase_ps,
        "period_ns": round(period_ns, 6),
        "A_ns": round(a, 3),
        "B_ns": round(b, 3),
        "worst_ns": worst[0],
        "worst_corner": worst[1],
        "worst_group": worst[2],
        "clamped": clamped,
    }


@dataclasses.dataclass(frozen=True)
class PllRequest:
    clk_sys_hz: int
    phase_ps: int
    dps: bool = False

    def as_dict(self) -> dict:
        return dataclasses.asdict(self)


def template_device(template_text: str) -> str:
    m = re.search(r'<generic name="device" value="([^"]+)" />', template_text)
    if not m or m.group(1) == "Unknown":
        raise GenerationError(f"{PLL_TEMPLATE} names no device to restore")
    return m.group(1)


def render_pll_v(req: PllRequest, template_text: str | None = None) -> str:
    text = PLL_TEMPLATE.read_text() if template_text is None else template_text
    subs = {
        "@OUT0_MHZ@": mhz_text(req.clk_sys_hz),
        "@OUT1_MHZ@": mhz_text(req.clk_sys_hz),
        "@PHASE1_PS@": str(req.phase_ps),
        "@EN_DPS@": "true" if req.dps else "false",
    }
    for key, value in subs.items():
        if text.count(key) != 1:
            raise GenerationError(f"{PLL_TEMPLATE}: expected exactly one {key}")
        text = text.replace(key, value)
    return text


def container_runtime() -> str:
    return os.environ.get("CONTAINER_RUNTIME", "podman")


def container_image() -> str:
    return os.environ.get("QUARTUS_IMAGE", DEFAULT_IMAGE)


def image_digest(runtime: str, image: str) -> str:
    for fmt in ("{{.Digest}}", "{{.Id}}"):
        try:
            out = subprocess.run([runtime, "image", "inspect", "--format", fmt, image],
                                 capture_output=True, text=True, check=False)
        except FileNotFoundError as exc:
            raise GenerationError(f"container runtime '{runtime}' not found "
                                  "(set CONTAINER_RUNTIME)") from exc
        value = out.stdout.strip()
        if out.returncode == 0 and value and value != "<none>":
            return value
    raise GenerationError(f"cannot inspect the Quartus image {image} with {runtime} "
                          "(pull it first, or set QUARTUS_IMAGE)")


def cache_root(project_dir: Path = PROJECT_DIR) -> Path:
    env = os.environ.get("PC9821_PLL_CACHE", "").strip()
    return Path(env) if env else project_dir / ".build" / "pll-cache"


def cache_key(req: PllRequest, digest: str) -> str:
    h = hashlib.sha256()
    h.update(json.dumps(req.as_dict(), sort_keys=True).encode())
    h.update(b"\0")
    h.update(PLL_TEMPLATE.read_bytes())
    h.update(b"\0")
    h.update(digest.encode())
    h.update(b"\0")
    h.update(GENERATOR_VERSION.encode())
    return h.hexdigest()[:24]


DPS_PORTS = ("phase_en", "scanclk", "updn", "cntsel", "phase_done")
DPS_WRAPPER_PORTS = (
    "\t\tinput  wire       phase_en,   //   (tools/profile/profile_gen.py: tied off, no DPS)\n"
    "\t\tinput  wire       scanclk,\n"
    "\t\tinput  wire       updn,\n"
    "\t\tinput  wire [4:0] cntsel,\n"
    "\t\toutput wire       phase_done\n")
DPS_QIP_LINE = ('set_instance_assignment -name UNFORCE_MERGE_PLL_OUTPUT_COUNTER ON -to '
                '"*pll_0002*|altera_pll:altera_pll_i*|*"')


def add_tied_dps_ports(text: str) -> str:
    if any(re.search(rf"\b{p}\b", text.split("endmodule")[0]) for p in DPS_PORTS):
        raise GenerationError("the non-DPS pll.v already names a DPS port")
    text, n = re.subn(r"(\t\toutput wire\s+locked)(\s+)(//[^\n]*)\n(\t\);)",
                      lambda m: f"{m.group(1)},{m.group(2)}{m.group(3)}\n{DPS_WRAPPER_PORTS}{m.group(4)}",
                      text, count=1)
    if n != 1:
        raise GenerationError("qmegawiz's pll.v has no `locked` port to follow with the DPS ports")
    text, n = re.subn(r"\n(endmodule)", "\n\tassign phase_done = 1'b0;\n\n\\1", text, count=1)
    if n != 1:
        raise GenerationError("qmegawiz's pll.v has no endmodule")
    return text


def postprocess(work: Path, device: str, dps: bool = False) -> None:
    pll_v = work / "pll.v"
    text = pll_v.read_text()
    text, n = re.subn(r'(<generic name="device" value=")[^"]*(" />)',
                      lambda m: m.group(1) + device + m.group(2), text)
    if n != 1:
        raise GenerationError("qmegawiz's pll.v has no single device generic to restore")
    if not dps:
        text = add_tied_dps_ports(text)
    pll_v.write_text(text)

    qip = work / "pll.qip"
    dev_b64 = base64.b64encode(device.encode()).decode()
    text = qip.read_text()
    key = base64.b64encode(b"device").decode()
    text, n = re.subn(rf"{key}::[A-Za-z0-9+/=]*::{key}", f"{key}::{dev_b64}::{key}", text)
    if n != 1:
        raise GenerationError("qmegawiz's pll.qip has no single device parameter to restore")
    grade = base64.b64encode(b"gui_device_speed_grade").decode().rstrip("=")
    text = "".join(line for line in text.splitlines(keepends=True) if grade not in line)
    qip.write_text(text)

    for name in PLL_SIDE_FILES:
        path = work / name
        if path.is_dir():
            shutil.rmtree(path)
        elif path.exists():
            path.unlink()


def run_qmegawiz(work: Path, runtime: str, image: str) -> None:
    cmd = [runtime, "run", "--rm", "-v", f"{work}:/work:Z", "-w", "/work", image,
           "bash", "-lc", f"{QMEGAWIZ} -silent pll.v"]
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if proc.returncode != 0 or not (work / "pll" / "pll_0002.v").exists():
        raise GenerationError(
            f"qmegawiz failed (exit {proc.returncode}):\n{proc.stdout[-2000:]}{proc.stderr[-2000:]}")


def read_back(pll_dir: Path) -> dict:
    v2 = (pll_dir / "pll" / "pll_0002.v").read_text()
    out: dict = {}
    for i in range(PLL_OUTPUTS):
        m = re.search(rf'\.output_clock_frequency{i}\("([^"]*)"\)', v2)
        if not m:
            raise GenerationError(f"pll_0002.v has no output_clock_frequency{i}")
        out[f"freq{i}_hz"] = parse_mhz(m.group(1))
        m = re.search(rf'\.phase_shift{i}\("(-?\d+) ps"\)', v2)
        if not m:
            raise GenerationError(f"pll_0002.v has no phase_shift{i}")
        out[f"phase{i}_ps"] = int(m.group(1))
    m = re.search(r'\.number_of_clocks\((\d+)\)', v2)
    out["number_of_clocks"] = int(m.group(1)) if m else None
    m = re.search(r'\.pll_subtype\("([^"]*)"\)', v2)
    out["pll_subtype"] = m.group(1) if m else None
    pv = (pll_dir / "pll.v").read_text()
    head = pv.split("endmodule")[0]
    out["wrapper_ports"] = [p for p in DPS_PORTS if re.search(rf"\b{p}\b", head)]
    out["dps_connected"] = re.search(r"\.phase_en\s*\(\s*phase_en\s*\)", head) is not None
    req: dict = {}
    for key in ("gui_number_of_clocks", "gui_output_clock_frequency0",
                "gui_output_clock_frequency1", "gui_phase_shift1", "device", "gui_en_dps_ports"):
        m = re.search(rf'<generic name="{key}" value="([^"]*)" />', pv)
        req[key] = m.group(1) if m else None
    out["requested"] = req
    return out


def vco_candidates(freqs_hz: list[int], phase_ps: int) -> list[int]:
    step_l = math.lcm(*freqs_hz)
    out = []
    k = 1
    while k * step_l <= 1_600_000_000:
        vco = k * step_l
        k += 1
        if vco < 300_000_000:
            continue
        step = Fraction(10**12, 8 * vco)
        n = math.ceil(Fraction(phase_ps) / step)
        if n * step < phase_ps + 1:
            out.append(vco)
    return out


def verify_readback(req: PllRequest, rb: dict) -> list[str]:
    problems = []
    for i in range(PLL_OUTPUTS):
        if rb[f"freq{i}_hz"] != req.clk_sys_hz:
            problems.append(f"output {i} runs at {rb[f'freq{i}_hz']:_} Hz, requested "
                            f"{req.clk_sys_hz:_} Hz (the integer-N PLL cannot make it exactly from "
                            "50 MHz - pick a nearby frequency)")
    if rb["phase0_ps"] != 0:
        problems.append(f"output 0 has phase {rb['phase0_ps']} ps; it must be 0 (clk_sys is the "
                        "reference the SDC's SDRAM I/O model is measured against)")
    if rb.get("number_of_clocks") not in (None, PLL_OUTPUTS):
        problems.append(f"the PLL has {rb['number_of_clocks']} outputs, expected {PLL_OUTPUTS}")
    actual = rb[f"phase{PIN_CLOCK_OUTPUT}_ps"]
    vcos = vco_candidates([rb[f"freq{i}_hz"] for i in range(PLL_OUTPUTS)], actual)
    if not vcos:
        problems.append(f"output {PIN_CLOCK_OUTPUT}'s phase {actual} ps is not a whole number of "
                        "VCO/8 steps for any VCO the outputs allow")
    else:
        step_ps = 1e12 / (8 * min(vcos))
        if abs(actual - req.phase_ps) > step_ps:
            problems.append(f"output {PIN_CLOCK_OUTPUT}'s phase is {actual} ps, requested "
                            f"{req.phase_ps} ps: off by more than one VCO phase step "
                            f"({step_ps:.1f} ps)")
    r = rb["requested"]
    if r.get("gui_number_of_clocks") not in (None, str(PLL_OUTPUTS)):
        problems.append(f"pll.v requests {r.get('gui_number_of_clocks')} outputs, not {PLL_OUTPUTS}")
    for key in ("gui_output_clock_frequency0", "gui_output_clock_frequency1"):
        if r.get(key) != mhz_text(req.clk_sys_hz):
            problems.append(f"pll.v requests {key} = {r.get(key)} MHz, not {mhz_text(req.clk_sys_hz)}")
    if r.get("gui_phase_shift1") != str(req.phase_ps):
        problems.append(f"pll.v requests phase {r.get('gui_phase_shift1')} ps, not {req.phase_ps}")
    if r.get("device") in (None, "Unknown"):
        problems.append("pll.v carries no device (the post-processing did not restore it)")
    want = "true" if req.dps else "false"
    if r.get("gui_en_dps_ports") not in (None, want):
        problems.append(f"pll.v requests gui_en_dps_ports = {r.get('gui_en_dps_ports')}, the "
                        f"configuration means {want}")
    sub = rb.get("pll_subtype")
    if sub is not None and (sub == "DPS") != req.dps:
        problems.append(f"pll_0002.v is pll_subtype {sub}: the configuration "
                        f"{'needs' if req.dps else 'must not have'} the DPS ports")
    if "wrapper_ports" in rb and list(rb["wrapper_ports"]) != list(DPS_PORTS):
        problems.append(f"pll.v declares {rb['wrapper_ports']} of the DPS ports {list(DPS_PORTS)}: "
                        "z486_mister.sv connects all five")
    if "dps_connected" in rb and rb["dps_connected"] != req.dps:
        problems.append("pll.v " + ("does not pass" if req.dps else "passes") +
                        " the DPS ports to the PLL")
    return problems


def phase_step_ps(rb: dict) -> float | None:
    vcos = vco_candidates([rb[f"freq{i}_hz"] for i in range(PLL_OUTPUTS)],
                          rb[f"phase{PIN_CLOCK_OUTPUT}_ps"])
    return 1e12 / (8 * min(vcos)) if vcos else None


def generate_pll(req: PllRequest, dest_rtl: Path, *, project_dir: Path = PROJECT_DIR,
                 log=print) -> dict:
    runtime, image = container_runtime(), container_image()
    digest = image_digest(runtime, image)
    root = cache_root(project_dir)
    key = cache_key(req, digest)
    entry = root / key
    record_path = entry / "readback.json"
    if not record_path.exists():
        template_text = PLL_TEMPLATE.read_text()
        device = template_device(template_text)
        root.mkdir(parents=True, exist_ok=True)
        work = root / f"{key}.tmp-{os.getpid()}"
        shutil.rmtree(work, ignore_errors=True)
        work.mkdir(parents=True)
        try:
            (work / "pll.v").write_text(render_pll_v(req, template_text))
            log(f"==> generating the PLL (clk_sys {req.clk_sys_hz:_} Hz, SDRAM pin-clock phase "
                f"{req.phase_ps} ps) with qmegawiz in {image}")
            run_qmegawiz(work, runtime, image)
            postprocess(work, device, req.dps)
            tracked = project_dir / TRACKED_PLL_QIP2
            got_qip = (work / "pll" / "pll_0002.qip").read_text()
            if req.dps:
                lines = [l.strip() for l in got_qip.splitlines() if l.strip()]
                want = [l.strip() for l in tracked.read_text().splitlines()
                        if l.strip() and "PLL_AUTO_RESET" not in l
                        and "PLL_BANDWIDTH_PRESET" not in l] + [DPS_QIP_LINE]
                if lines != want:
                    raise GenerationError(f"qmegawiz's DPS pll/pll_0002.qip is not the tracked one "
                                          f"with {DPS_QIP_LINE}: {lines}")
            elif tracked.exists() and got_qip.encode() != tracked.read_bytes():
                raise GenerationError(f"qmegawiz's pll/pll_0002.qip differs from the tracked "
                                      f"{TRACKED_PLL_QIP2}")
            (work / "pll" / "pll_0002.qip").unlink()
            rb = read_back(work)
            problems = verify_readback(req, rb)
            if problems:
                raise GenerationError("the generated PLL is not the requested one:\n  "
                                      + "\n  ".join(problems))
            rb["request"] = req.as_dict()
            rb["image"] = image
            rb["image_digest"] = digest
            rb["generator_version"] = GENERATOR_VERSION
            rb["phase_step_ps"] = phase_step_ps(rb)
            (work / "readback.json").write_text(json.dumps(rb, indent=2, sort_keys=True) + "\n")
            try:
                os.rename(work, entry)
            except OSError:
                shutil.rmtree(work, ignore_errors=True)
        except BaseException:
            shutil.rmtree(work, ignore_errors=True)
            raise
    else:
        log(f"==> PLL cache hit {entry}")
    rb = json.loads(record_path.read_text())
    for rel in PLL_FILES:
        dst = dest_rtl / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes((entry / rel).read_bytes())
    (dest_rtl / "pll" / "pll_0002.qip").write_bytes((project_dir / TRACKED_PLL_QIP2).read_bytes())
    problems = verify_readback(req, read_back(dest_rtl))
    if problems:
        raise GenerationError("the installed PLL is not the requested one:\n  "
                              + "\n  ".join(problems))
    rb["cache_entry"] = str(entry)
    return rb


VPLL_TEMPLATE = PROFILE_DIR / "vpll_template.v"
VPLL_FILES = (Path("vpll.v"), Path("vpll.qip"), Path("vpll/vpll_0002.v"), Path("vpll/vpll_0002.qip"))
VPLL_SIDE_FILES = ("vpll.bsf", "vpll.cmp", "vpll.ppf", "vpll.sip", "vpll.spd", "vpll_sim",
                   "vpll_sim.f")
VPLL_GENERATOR_VERSION = "3"
VCLK_SETTINGS = {"24k": (20, 0x35E5_0000), "31k": (24, 0x294C_0000), "15k": (23, 0xAF28_5C00)}
# The settings the clk_sys dot enable (pc9821_dot_ce) carries; "15k" is the 15 kHz output's video clock
# for the 24 kHz raster, VCE15_DEN / VCE15_NUM x the 24 kHz dot clock exactly (pc9821_video_out's read
# enable).
DOT_CE_SETTINGS = ("24k", "31k")
VCE15 = (32, 75)
VPLL_C = 24
VCLK_GENERATED = "24k"
VPLL_FRAC_LEGAL = (Fraction(5, 100), Fraction(95, 100))
VPLL_CONFIGS = {
    False: ("42.105261", "42.105262 MHz", (10, 10), 0x35E5_0000, "1010.526287 MHz"),
}
VPLL_C0 = (12, 12)


def vclk_hz(setting: str) -> Fraction:
    m, k = VCLK_SETTINGS[setting]
    return Fraction(50_000_000) * (m + Fraction(k, 1 << 32)) / VPLL_C


def vpll_generated_hz(tv: bool) -> Fraction:
    _, _, m_hilo, k, _ = VPLL_CONFIGS[tv]
    return Fraction(50_000_000) * (sum(m_hilo) + Fraction(k, 1 << 32)) / sum(VPLL_C0)


VCLK_PKG = Path("src/pc9821/video/pc9821_vclk_pkg.sv")
DOT_CE_FRAC_BITS = 16


def vclk_pkg_problems(text: str) -> list[str]:
    def val(name):
        m = re.search(rf"localparam\s+int\s+unsigned\s+{name}\s*=\s*(32'h([0-9A-Fa-f_]+)|(\d+))\s*;", text)
        if not m:
            return None
        return int(m.group(2).replace("_", ""), 16) if m.group(2) else int(m.group(3))
    problems = []
    for key, suffix in (("24k", "24"), ("31k", "31"), ("15k", "15")):
        got = (val(f"VPLL_M{suffix}"), val(f"VPLL_K{suffix}"))
        if got != VCLK_SETTINGS[key]:
            problems.append(f"{VCLK_PKG}: the {key} setting is M {got[0]} K {got[1]}, tools/profile/profile_gen.py "
                            f"VCLK_SETTINGS says M {VCLK_SETTINGS[key][0]} K {VCLK_SETTINGS[key][1]}")
    if val("VPLL_C") != VPLL_C or sum(VPLL_C0) != VPLL_C:
        problems.append(f"{VCLK_PKG}: VPLL_C is {val('VPLL_C')}, the generated PLL's C0 is {VPLL_C} "
                        f"({VPLL_C0})")
    for key, (m, k) in VCLK_SETTINGS.items():
        frac = Fraction(k, 1 << 32)
        if not VPLL_FRAC_LEGAL[0] <= frac <= VPLL_FRAC_LEGAL[1]:
            problems.append(f"the {key} setting's fraction K/2^32 = {float(frac):.4f} is outside the "
                            "fractional-N PLL's legal 0.05..0.95 (the wizard refuses it)")
        if key in DOT_CE_SETTINGS and k & ((1 << (32 - DOT_CE_FRAC_BITS)) - 1):
            problems.append(f"the {key} setting's K 0x{k:08X} has bits below the dot enable's "
                            f"{DOT_CE_FRAC_BITS} fraction bits")
    if (val("VCE15_NUM"), val("VCE15_DEN")) != VCE15:
        problems.append(f"{VCLK_PKG}: VCE15_NUM/VCE15_DEN are {val('VCE15_NUM')}/{val('VCE15_DEN')}, "
                        f"tools/profile/profile_gen.py VCE15 says {VCE15[0]}/{VCE15[1]}")
    mk = {key: m + Fraction(k, 1 << 32) for key, (m, k) in VCLK_SETTINGS.items()}
    if mk["15k"] * 2 * VCE15[0] != mk["24k"] * VCE15[1]:
        problems.append(f"the 15k setting's M + K/2^32 = {float(mk['15k']):.9f} is not exactly "
                        f"{VCE15[1]}/{2 * VCE15[0]} of the 24k setting's: the 15 kHz output's FIFO "
                        "read enable would drift against the dot clock")
    if val("FRAC_BITS") != DOT_CE_FRAC_BITS:
        problems.append(f"{VCLK_PKG}: FRAC_BITS is {val('FRAC_BITS')}, the SDC's dot-enable spacing "
                        f"(render_cen_multicycles) assumes {DOT_CE_FRAC_BITS}")
    if val("VPLL_GEN_31") != (1 if VCLK_GENERATED == "31k" else 0):
        problems.append(f"{VCLK_PKG}: VPLL_GEN_31 is {val('VPLL_GEN_31')}, but the PLL is generated "
                        f"at the {VCLK_GENERATED} setting (VCLK_GENERATED)")
    gen = VPLL_CONFIGS[False]
    if (sum(gen[2]), gen[3]) != VCLK_SETTINGS[VCLK_GENERATED]:
        problems.append(f"the base build's video PLL is not generated at the {VCLK_GENERATED} "
                        "setting (VPLL_CONFIGS)")
    return problems


VCLK_FASTEST = max(VCLK_SETTINGS, key=vclk_hz)
VCLK_TIMED_PERIOD_NS = Fraction(10 ** 9) / vclk_hz(VCLK_FASTEST)
VCLK_TIMED_RATIO = vclk_hz(VCLK_FASTEST) / 50_000_000
VPLL_VCO_TIMED_RATIO = VCLK_TIMED_RATIO * VPLL_C


@dataclasses.dataclass(frozen=True)
class VpllRequest:
    tv: bool

    def as_dict(self) -> dict:
        return dataclasses.asdict(self)


def render_vpll_v(req: VpllRequest, template_text: str | None = None) -> str:
    text = VPLL_TEMPLATE.read_text() if template_text is None else template_text
    subs = {"@VPLL_MHZ@": VPLL_CONFIGS[req.tv][0],
            "@VPLL_M@": str(sum(VPLL_CONFIGS[req.tv][2])),
            "@VPLL_K@": str(VPLL_CONFIGS[req.tv][3]),
            "@VPLL_C@": str(VPLL_C)}
    for key, value in subs.items():
        if text.count(key) != 1:
            raise GenerationError(f"{VPLL_TEMPLATE}: expected exactly one {key}")
        text = text.replace(key, value)
    return text


def read_back_vpll(pll_dir: Path) -> dict:
    v2 = (pll_dir / "vpll" / "vpll_0002.v").read_text()

    def one(pattern: str, what: str) -> str:
        m = re.search(pattern, v2)
        if not m:
            raise GenerationError(f"vpll_0002.v has no {what}")
        return m.group(1)
    out = {
        "freq0": one(r'\.output_clock_frequency0\("([^"]*)"\)', "output_clock_frequency0"),
        "vco": one(r'\.pll_output_clk_frequency\("([^"]*)"\)', "pll_output_clk_frequency"),
        "m": (int(one(r'\.m_cnt_hi_div\((\d+)\)', "m_cnt_hi_div")),
              int(one(r'\.m_cnt_lo_div\((\d+)\)', "m_cnt_lo_div"))),
        "c0": (int(one(r'\.c_cnt_hi_div0\((\d+)\)', "c_cnt_hi_div0")),
               int(one(r'\.c_cnt_lo_div0\((\d+)\)', "c_cnt_lo_div0"))),
        "n_bypass": one(r'\.n_cnt_bypass_en\("([^"]*)"\)', "n_cnt_bypass_en"),
        "frac_vco": one(r'\.fractional_vco_multiplier\("([^"]*)"\)', "fractional_vco_multiplier"),
        "k": int(one(r'\.pll_fractional_division\("(\d+)"\)', "pll_fractional_division")),
        "subtype": one(r'\.pll_subtype\("([^"]*)"\)', "pll_subtype"),
        "reconf_ports": "reconfig_to_pll" in (pll_dir / "vpll.v").read_text(),
    }
    m = re.search(r'\.number_of_clocks\((\d+)\)', v2)
    out["number_of_clocks"] = int(m.group(1)) if m else None
    return out


def verify_readback_vpll(req: VpllRequest, rb: dict) -> list[str]:
    _, freq_text, m_hilo, k, vco = VPLL_CONFIGS[req.tv]
    c_hilo = VPLL_C0
    problems = []
    if rb["freq0"] != freq_text:
        problems.append(f"the video PLL runs at {rb['freq0']}, expected {freq_text}")
    if (tuple(rb["m"]) != m_hilo or rb.get("k") != k or tuple(rb["c0"]) != c_hilo
            or rb["n_bypass"] != "true"):
        problems.append(f"the video PLL's counters are M {tuple(rb['m'])} K {rb.get('k')} C0 "
                        f"{tuple(rb['c0'])} N bypass {rb['n_bypass']}, expected M {m_hilo} K {k} "
                        f"C0 {c_hilo} N bypass true (50 MHz x (M + K/2^32) / C0)")
    if rb.get("frac_vco") != "true":
        problems.append(f"the video PLL is not fractional-N (fractional_vco_multiplier "
                        f"{rb.get('frac_vco')}): pc9821_vpll_ctl's K writes need it")
    if rb["vco"] != vco:
        problems.append(f"the video PLL's VCO is {rb['vco']}, expected {vco}")
    if rb["subtype"] != "Reconfigurable" or not rb["reconf_ports"]:
        problems.append(f"the video PLL is {rb['subtype']} (reconfiguration ports "
                        f"{rb['reconf_ports']}), expected Reconfigurable: pc9821_vpll_ctl moves it "
                        "between the 24 kHz and 31 kHz dot clocks in every build")
    if rb.get("number_of_clocks") not in (None, 1):
        problems.append(f"the video PLL has {rb['number_of_clocks']} outputs, expected 1")
    return problems


def generate_vpll(req: VpllRequest, dest_rtl: Path, *, project_dir: Path = PROJECT_DIR,
                  log=print) -> dict:
    runtime, image = container_runtime(), container_image()
    digest = image_digest(runtime, image)
    root = cache_root(project_dir)
    h = hashlib.sha256()
    for part in (json.dumps(req.as_dict(), sort_keys=True).encode(), VPLL_TEMPLATE.read_bytes(),
                 digest.encode(), ("vpll" + VPLL_GENERATOR_VERSION).encode()):
        h.update(part)
        h.update(b"\0")
    entry = root / ("vpll-" + h.hexdigest()[:24])
    record_path = entry / "readback.json"
    if not record_path.exists():
        template_text = VPLL_TEMPLATE.read_text()
        device = template_device(template_text)
        root.mkdir(parents=True, exist_ok=True)
        work = root / f"{entry.name}.tmp-{os.getpid()}"
        shutil.rmtree(work, ignore_errors=True)
        work.mkdir(parents=True)
        try:
            (work / "vpll.v").write_text(render_vpll_v(req, template_text))
            log(f"==> generating the video PLL ({VPLL_CONFIGS[req.tv][0]} MHz, fractional, "
                f"reconfigurable) with qmegawiz in {image}")
            cmd = [runtime, "run", "--rm", "-v", f"{work}:/work:Z", "-w", "/work", image,
                   "bash", "-lc", f"{QMEGAWIZ} -silent vpll.v"]
            proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
            if proc.returncode != 0 or not (work / "vpll" / "vpll_0002.v").exists():
                raise GenerationError(f"qmegawiz failed on the video PLL (exit {proc.returncode}):\n"
                                      f"{proc.stdout[-2000:]}{proc.stderr[-2000:]}")
            for name, pat, fmt in (
                    ("vpll.v", r'(<generic name="device" value=")[^"]*(" />)', None),):
                path = work / name
                text, n = re.subn(pat, lambda m: m.group(1) + device + m.group(2), path.read_text())
                if n != 1:
                    raise GenerationError(f"qmegawiz's {name} has no single device generic to restore")
                path.write_text(text)
            qip = work / "vpll.qip"
            key = base64.b64encode(b"device").decode()
            text, n = re.subn(rf"{key}::[A-Za-z0-9+/=]*::{key}",
                              f"{key}::{base64.b64encode(device.encode()).decode()}::{key}",
                              qip.read_text())
            if n != 1:
                raise GenerationError("qmegawiz's vpll.qip has no single device parameter to restore")
            grade = base64.b64encode(b"gui_device_speed_grade").decode().rstrip("=")
            qip.write_text("".join(line for line in text.splitlines(keepends=True) if grade not in line))
            for name in VPLL_SIDE_FILES:
                path = work / name
                if path.is_dir():
                    shutil.rmtree(path)
                elif path.exists():
                    path.unlink()
            rb = read_back_vpll(work)
            problems = verify_readback_vpll(req, rb)
            if problems:
                raise GenerationError("the generated video PLL is not the requested one:\n  "
                                      + "\n  ".join(problems))
            rb["request"] = req.as_dict()
            rb["image_digest"] = digest
            (work / "readback.json").write_text(json.dumps(rb, indent=2, sort_keys=True) + "\n")
            try:
                os.rename(work, entry)
            except OSError:
                shutil.rmtree(work, ignore_errors=True)
        except BaseException:
            shutil.rmtree(work, ignore_errors=True)
            raise
    else:
        log(f"==> video PLL cache hit {entry}")
    rb = json.loads(record_path.read_text())
    for rel in VPLL_FILES:
        dst = dest_rtl / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes((entry / rel).read_bytes())
    problems = verify_readback_vpll(req, read_back_vpll(dest_rtl))
    if problems:
        raise GenerationError("the installed video PLL is not the requested one:\n  "
                              + "\n  ".join(problems))
    rb["cache_entry"] = str(entry)
    return rb


def render_sdc_block(name: str, clk_sys_hz: int) -> str:
    return "\n".join([
        f"{SDC_PROFILE_BEGIN}   (computed by tools/profile/profile_gen.py; the ONLY block that differs)",
        f"# {name}: clk_sys {mhz_text(clk_sys_hz)} MHz (T {ns(Fraction(10**9, clk_sys_hz))} ns). The "
        "SDRAM controller and its PHY run on clk_sys,",
        "# so there is no second clock domain: no crossing multicycle, no gray-pointer bound.",
        SDC_PROFILE_END,
    ])


# tAC at CL3 is 5.4 ns max: AS4C32M16SB Rev 1.4 Table 16 (-7 grade).
SDRAM_TAC_CL2_NS = "6.0"
SDRAM_TAC_CL3_NS = "5.4"
SDRAM_DDIO_MIN_HZ = 100_000_000


def sdram_clk_ddio(clk_sys_hz: int) -> bool:
    return clk_sys_hz >= SDRAM_DDIO_MIN_HZ


DQ_DDIO_INSTANCE = "altddio_in:dq_cap"
DQ_CAPTURE_REGS = {
    True: "*|sdram:ctrl|*dq_cap|*dataout_h[*]",
    False: "*|sdram:ctrl|*dq_r_ff[*]",
}
DQ_DDIO_LO_REGS = "*|sdram:ctrl|*dq_cap|*ddio_ina[*]~DFFLO"


def render_dq_lo_cut(dq_ddio: bool) -> str:
    if not dq_ddio:
        return "# (the packed register is a single-edge cell: no low half to cut)"
    return "\n".join([
        "# The input DDIO cells' unused falling-edge halves: timing nodes in the fitted netlist",
        "# (16), absent from the post-map one (0); anything else means the pattern went stale.",
        f"set pc9821_sdram_dq_lo [get_registers -nowarn {{{DQ_DDIO_LO_REGS}}}]",
        "set pc9821_sdram_dq_lo_n [get_collection_size $pc9821_sdram_dq_lo]",
        "if {$pc9821_sdram_dq_lo_n != 0 && $pc9821_sdram_dq_lo_n != 16} {",
        '    error "PC9821: expected 0 (post-map) or 16 (fitted) unused SDRAM DQ input DDIO low halves"',
        "}",
        "if {$pc9821_sdram_dq_lo_n == 16} {",
        "    set_false_path -from [get_ports SDRAM_DQ[*]] -to $pc9821_sdram_dq_lo",
        "}",
    ])


OUT_DDIO_INSTANCES = ("altddio_out:cmd_out", "altddio_out:ca_out", "altddio_out:dqm_out", "altddio_out:dq_out_cell")
OUT_CELL_REGS = "*|sdram:ctrl|*_out*|*ddio_outa[*]~DFF* *|sdram:ctrl|*dq_oe_q[*]"
OUT_CELL_COUNT = 2 * (3 + 18 + 16) + 16


def render_out_cut(out_ddio: bool) -> str:
    if not out_ddio:
        return "# (the packed output registers are single-edge cells: no clock-phase mux to cut)"
    return "\n".join([
        "# The output cells (sdram.v OUT_DDIO): the DDIO clock-phase mux's falling-edge switch selects",
        "# a value equal to the one already on the pin (datain_h == datain_l), so it launches nothing.",
        f"set pc9821_sdram_out_cells [get_registers -nowarn {{{OUT_CELL_REGS}}}]",
        f"if {{[get_collection_size $pc9821_sdram_out_cells] != {OUT_CELL_COUNT}}} {{",
        f'    error "PC9821: expected {OUT_CELL_COUNT} SDRAM output-cell registers ({OUT_CELL_REGS})"',
        "}",
        "set_false_path -fall_from $pc9821_clk_sys -to $pc9821_sdram_out",
    ])


def pll_counter(n: int, dps: bool) -> str:
    return f"cyclonev_pll|counter[{n}].output_counter" if dps else f"general[{n}]"


def pixel_ce_spacing(clk_sys_hz: int) -> int:
    def mk(setting):
        m, k = VCLK_SETTINGS[setting]
        return m * (1 << DOT_CE_FRAC_BITS) + (k >> (32 - DOT_CE_FRAC_BITS))
    num = 25_000_000 * max(mk("24k"), mk("31k"))
    den = VPLL_C * (1 << DOT_CE_FRAC_BITS) * clk_sys_hz
    return den // num


OPNA_CEN_HZ = 7_987_200


def opna_cen_spacing(clk_sys_hz: int) -> int:
    step = ((1 << 32) * OPNA_CEN_HZ) // clk_sys_hz
    return (1 << 32) // step


CEN_MC_PLACEHOLDER = "@CEN_MULTICYCLES@"
CRTC_RESET_HOLD_MIN = 3
OPNA_PATH = Path("src/opna/pc9821_opna.sv")


def opna_cen_problems(text: str) -> list[str]:
    m = re.search(r"\(64'd4_294_967_296 \* 64'd([0-9_]+)\)", text)
    if not m or int(m.group(1).replace("_", "")) != OPNA_CEN_HZ:
        return [f"{OPNA_PATH}: CEN_STEP's rate is not {OPNA_CEN_HZ} Hz (the SDC's jt12 multicycle "
                "spacing, tools/profile/profile_gen.py opna_cen_spacing)"]
    return []
CEN_MULTICYCLES = (
    ("crtc", "pc9821_mc_crtc",
     "*|pc9821_crtc:u_crtc|pc9821_crtc_raster:u_raster|s_x_r[*] *|pc9821_crtc:u_crtc|pc9821_crtc_raster:u_raster|s_y_r[*] "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_raster:u_raster|s_ha_r[*] *|pc9821_crtc:u_crtc|pc9821_crtc_raster:u_raster|s_va_r[*] "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_raster:u_raster|s_lc80_r[*] *|pc9821_crtc:u_crtc|pc9821_crtc_raster:u_raster|s_lc40_r[*] "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_raster:u_raster|v_sync[*][*]",
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|code_lo_r[*] *|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|code_hi_r[*] "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|attr_r[*] *|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_font[*] "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_jis_ok *|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_jis_2nd "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_gaiji_2nd *|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|p_gaiji "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|p_code_lo[*] *|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|p_code_hi[*] "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_wordidx[*] *|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_raster[*] "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_nowh[*] *|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_code_hi[*] "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_code_lo[*] *|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_attr[*] "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|r_valid *|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|f_half "
     "*|pc9821_crtc:u_crtc|pc9821_crtc_text:u_text|f_rowbase_r[*]",
     lambda hz: min(pixel_ce_spacing(hz), CRTC_RESET_HOLD_MIN)),
    ("jt12", "pc9821_mc_jt12",
     "*|jt12_mmr:u_mmr|jt12_reg:u_reg|cur_ch[*] *|jt12_mmr:u_mmr|jt12_reg:u_reg|cur_op[*]",
     "*|jt12_top:u_jt12|jt12_pg:u_pg|phinc_II[*] *|jt12_top:u_jt12|jt12_pg:u_pg|keycode_II[*] "
     "*|jt12_top:u_jt12|jt12_pg:u_pg|detune_mod_II[*] "
     "*|jt08_acc:gen_adpcm.u_acc|jt12_single_acc:u_left|acc[*] "
     "*|jt08_acc:gen_adpcm.u_acc|jt12_single_acc:u_right|acc[*]",
     opna_cen_spacing),
    # io_strobe-paced writes: strobes >= 2 clk_sys apart, sys/sys_top.v:256 `wire io_strobe = ~rack & io_clk;`.
    ("hpsio", "pc9821_mc_hpsio",
     "*hps_io|uio_block.cmd[*] *hps_io|byte_cnt[*]",
     "*hps_io|status[*] *hps_io|img_size[*]",
     lambda hz: 2),
    ("rhythm", "pc9821_mc_rhythm",
     "*hps_io|ioctl_addr[*]",
     "*|pc9821_rhythm_loader:rhythm_loader|waddr[*] *|pc9821_rhythm_loader:rhythm_loader|wdata[*]",
     lambda hz: 2),
    ("dmaaddr", "pc9821_mc_dmaaddr",
     "*|pc9821_dmac:u_dma|ld_addr[*]",
     "*|pc9821_memory_subsystem:memory|pc9821_dma_route:u_dma_route|dma_be_addr_r[*] "
     "*|pc9821_memory_subsystem:memory|pc9821_dma_route:u_dma_route|dma_cls_r[*] "
     "*|pc9821_memory_subsystem:memory|pc9821_dma_route:u_dma_route|dma_gv_plane_r[*] "
     "*|pc9821_memory_subsystem:memory|pc9821_dma_route:u_dma_route|dma_snoop_q[*]",
     lambda hz: 2),
    ("sysio", "pc9821_mc_sysio",
     "cnt[*]",
     "acx[*] acy0[*] acy1[*] acy2[*] arc1x[*] arc1y[*] arc2x[*] arc2y[*] cfg_custom_p1[*] "
     "cfg_custom_p2[*] cfg_custom_t cfg_custom_t~DUPLICATE cfg_done cfg_done~DUPLICATE lowlat "
     "lowlat~DUPLICATE vol_boost[*] LFB_BASE[*] LFB_FMT[*] LFB_WIDTH[*] PhaseInc[*]",
     lambda hz: 2))


RETIMED_REGS = "*_OTERM* *_NEW_REG*"


def render_cen_multicycles(clk_sys_hz: int) -> str:
    lines = [
        f"set pc9821_mc_retimed [get_registers -nowarn {{{RETIMED_REGS}}}]",
        "set pc9821_mc_has_retimed [expr {[get_collection_size $pc9821_mc_retimed] > 0}]",
    ]
    for ident, var, frm, to, spacing in CEN_MULTICYCLES:
        n = spacing(clk_sys_hz)
        if n < 2:
            lines.append(f"# {ident}: the enable's minimum spacing at this clk_sys is {n} cycle(s): "
                         "no multicycle")
            continue
        lines += [
            f"# {ident}: minimum enable spacing {n} clk_sys at {mhz_text(clk_sys_hz)} MHz -> "
            f"-setup {n} -hold {n - 1}",
            f"set {var}_src [get_registers -nowarn {{{frm}}}]",
            f"set {var}_dst [get_registers -nowarn {{{to}}}]",
            f"if {{$pc9821_mc_has_retimed}} {{",
            f"    set {var}_src [remove_from_collection ${var}_src $pc9821_mc_retimed]",
            f"    set {var}_dst [remove_from_collection ${var}_dst $pc9821_mc_retimed]",
            "}",
            f"if {{[get_collection_size ${var}_src] == 0 || [get_collection_size ${var}_dst] == 0}} {{",
            f'    error "PC9821: the {ident} clock-enable multicycle registers not found"',
            "}",
            f"set_multicycle_path -from ${var}_src -to ${var}_dst -setup {n}",
            f"set_multicycle_path -from ${var}_src -to ${var}_dst -hold {n - 1}",
        ]
    return "\n".join(lines)


def render_sdc(name: str, clk_sys_hz: int, tv: bool = False, dq_ddio: bool = True,
               out_ddio: bool = True, clk_ddio: bool | None = None, dps: bool = False,
               alsa: bool = True) -> str:
    text = SDC_TEMPLATE.read_text()
    if text.count(SDC_BLOCK_PLACEHOLDER) != 1:
        raise GenerationError(f"{SDC_TEMPLATE}: expected exactly one {SDC_BLOCK_PLACEHOLDER}")
    for token, value in (("@VCLK_PERIOD_NS@", f"{float(VCLK_TIMED_PERIOD_NS):.3f}"),
                         ("@VPLL_VCO_MULT@", str(VPLL_VCO_TIMED_RATIO.numerator)),
                         ("@VPLL_VCO_DIV@", str(VPLL_VCO_TIMED_RATIO.denominator)),
                         ("@VPLL_C@", str(VPLL_C)),
                         ("@CLK_SYS_PERIOD_NS@", f"{1e9 / clk_sys_hz:.3f}")):
        if text.count(token) != 1:
            raise GenerationError(f"{SDC_TEMPLATE}: expected exactly one {token}")
        text = text.replace(token, value)
    ddio = sdram_clk_ddio(clk_sys_hz) if clk_ddio is None else clk_ddio
    if text.count("@CLK_SYS_COUNTER@") != 1:
        raise GenerationError(f"{SDC_TEMPLATE}: expected exactly one @CLK_SYS_COUNTER@")
    text = text.replace("@CLK_SYS_COUNTER@", pll_counter(0, dps))
    for token, off, on in (
            ("@SDRAM_PIN_CLK_COUNTER@", pll_counter(PIN_CLOCK_OUTPUT, dps), pll_counter(0, dps)),
            ("@SDRAM_CLK_INVERT@", "", " -invert"),
            ("@SDRAM_TAC_NS@", SDRAM_TAC_CL2_NS, SDRAM_TAC_CL3_NS)):
        if text.count(token) != 1:
            raise GenerationError(f"{SDC_TEMPLATE}: expected exactly one {token}")
        text = text.replace(token, on if ddio else off)
    if text.count(CEN_MC_PLACEHOLDER) != 1:
        raise GenerationError(f"{SDC_TEMPLATE}: expected exactly one {CEN_MC_PLACEHOLDER}")
    text = text.replace(CEN_MC_PLACEHOLDER, render_cen_multicycles(clk_sys_hz))
    for token, value in (("@SDRAM_DQ_CAPTURE_REGS@", DQ_CAPTURE_REGS[dq_ddio]),
                         ("@SDRAM_DQ_LO_CUT@", render_dq_lo_cut(dq_ddio)),
                         ("@SDRAM_OUT_CELL_CUT@", render_out_cut(out_ddio)),
                         # sys_top.v drives the HPS SPI clock only for ALSA
                         ("@SPI_SCK@", "spi_sck " if alsa else "")):
        if text.count(token) < 1:
            raise GenerationError(f"{SDC_TEMPLATE}: expected {token}")
        text = text.replace(token, value)
    return text.replace(SDC_BLOCK_PLACEHOLDER, render_sdc_block(name, clk_sys_hz))


def sdc_block_shape_problems(text: str, label: str) -> list[str]:
    problems = []
    inside = False
    seen = False
    for n, line in enumerate(text.splitlines(), 1):
        if line.startswith(SDC_PROFILE_BEGIN):
            inside = seen = True
            continue
        if line.startswith(SDC_PROFILE_END):
            inside = False
            continue
        stripped = line.lstrip()
        if inside and stripped and not stripped.startswith("#"):
            problems.append(f"{label}:{n} is inside the computed block but is not a comment: "
                            f"{stripped[:60]!r}")
    if not seen:
        problems.append(f"{label} has no '{SDC_PROFILE_BEGIN}' block")
    return problems


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description="PLL/SDC generator (see build_profile.py)")
    sub = ap.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("pll", help="generate one PLL into DIR/rtl (cached)")
    g.add_argument("dir", type=Path)
    g.add_argument("--clk-sys-hz", type=int, required=True)
    g.add_argument("--phase-ps", type=int, required=True)
    p = sub.add_parser("phase", help="print the derived SDRAM pin-clock phase for clk_sys frequencies")
    p.add_argument("clk_sys_mhz", nargs="+")
    args = ap.parse_args(argv)
    if args.cmd == "pll":
        rb = generate_pll(PllRequest(args.clk_sys_hz, args.phase_ps), args.dir / "rtl",
                          log=lambda msg: print(msg, file=sys.stderr))
        print(json.dumps(rb, indent=2, sort_keys=True))
        return 0
    if args.cmd == "phase":
        for text in args.clk_sys_mhz:
            d = derive_sdram_phase(hz_from_mhz_arg(text))
            print(f"{text:>8} MHz: phase {d['phase_ps']} ps, worst {d['worst_ns']:+.3f} ns "
                  f"({d['worst_group']} @ {d['worst_corner']}){' CLAMPED' if d['clamped'] else ''}")
        return 0
    return 2


if __name__ == "__main__":
    try:
        raise SystemExit(main(sys.argv[1:]))
    except GenerationError as exc:
        print(f"profile_gen: {exc}", file=sys.stderr)
        raise SystemExit(1)
