#!/usr/bin/env python3
"""The numbers one fit is judged by, read from its output_files/ (and its build log).

    tools/profile/fit_metrics.py <dir> [<dir> ...] # a seed directory: <dir>/output_files + build.log

Every value comes from Quartus's own reports, with the clock NAMED as STA names it:
general[0] is clk_sys (z486_mister.sdc's pc9821_clk_sys), which is also the SDRAM controller's
clock. general[1] is the SDRAM pin clock, which has no register endpoints and so does not appear
in the STA summary (clk_sdram_* are absent unless reading an older split-clock archive). The STA
summary is the slow corner only (the qsf sets TIMEQUEST_MULTICORNER_ANALYSIS OFF).

  labs            fit.rpt's `Total LABs: partially or completely used` (THE binding resource)
  map_alms        map.rpt's `Estimate of Logic utilization (ALMs needed)`: the source's own logic,
                  identical over seeds
  alms_needed     fit.summary's `Logic utilization (in ALMs)` (= ALMs needed [=A-B+C])
  registers       fit.summary's `Total registers`
  interconnect    fit.rpt's peak interconnect usage, total %
  clk_sys_setup / clk_sys_tns / clk_sys_hold         general[0]
  clk_sdram_setup / clk_sdram_tns / clk_sdram_hold   general[1], split-clock fits only (absent otherwise)
  sdram_io_setup / sdram_io_tns / sdram_io_hold      PC9821_SDRAM_CLK: the SDRAM PIN interface (the
                   SDC's set_output_delay/set_input_delay on SDRAM_*), which no core clock's
                   summary row includes - a pin that loses its fast I/O register shows up only here
  sdram_out_setup / sdram_out_hold / sdram_in_setup / sdram_in_hold
                   the SDRAM pin interface's worst slack per group over EVERY timing corner, from
                   output_files/sdram_io.txt (tools/profile/sdram_io.tcl, run by tools/build.py after
                   every fit): out = command/address/DQM/write data at the pins, in = the DQ read
                   capture, whose window binds at the FAST corner the flow's summary never shows
  sdram_io_min / sdram_io_worst           the smallest of those four and `group@corner` naming it
  sdram_io_corners                        the whole per-corner table (metrics.json only)
  gclk_user0 / gclk_h2f_rst / gclk_clk2   the global clock lines fit.rpt's "Global & Other Fast
                   Signals" gives h2f_user0_clk (the scaler's DDR port clock), h2f_rst_n and FPGA_CLK2_50
  wedge_class      1 when those three are GCLK9 / GCLK10 / GCLK11: the assignment every seed that
                   wedged the scaler on load shares;
                   0 for any other assignment; absent when fit.rpt does not give all three
  other_setup / other_tns / other_clock   the worst setup slack of every OTHER clock in the summary
                   (framework PLLs) and that clock's TNS and short name
  hdmi_setup / hdmi_tns                   the framework HDMI PLL (`pll_hdmi`) specifically: the domain
                   whose placement can wedge the scaler. It is
                   the clock `other_setup` normally names, but recording it by name keeps the
                   deploy guard on the right clock even if another framework PLL is worse.
  map_min / fit_min / sta_min                        flow.rpt's elapsed time per module
  internal_errors  every distinct `Internal Error: Sub-system: X, File: F, Line: L` in the log
  dtm_fallback     the build re-fitted after the DTM crash (tools/build.py's fallback)
  crash_stage      where the first internal error struck (the last `Info (NNN): Starting ...`
                   or module banner before it)
  rbf              the bitstream exists
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

PROJECT = "z486_mister"
ARTIFACT = "artifact-timing.json"
# pll_hdmi setup-slack deploy floor (AGENTS.md).
HDMI_FLOOR = -0.35
# SDRAM pin-interface floor: the SDC's I/O constraints are the Alliance AS4C32M16SB -7 datasheet limits
# (tAC 6.0, tOH 2.5, tIS 1.5, tIH 0.8 ns).
SDRAM_IO_FLOOR = 0.0
# 4-corner hold, removal, and minimum pulse width floor across all clocks.
MC_HOLD_FLOOR = 0.0
TIMING_KEYS = ("other_setup", "other_tns", "other_clock", "hdmi_setup", "hdmi_tns",
               "clk_sys_setup", "clk_sys_tns", "sdram_io_min", "sdram_io_worst",
               "mc_hold_min", "mc_hold_worst", "mc_removal_min", "mc_removal_worst",
               "mc_mpw_min", "mc_mpw_worst", "mc_vid_cdc_setup",
               "wedge_class", "gclk_user0", "gclk_h2f_rst", "gclk_clk2")
# The global clock lines of the seeds that wedged the scaler on every load (11 of 11 such seeds;
# 0 of 28 load-screened seeds with any other assignment ever wedged).
WEDGE_GCLKS = {"gclk_user0": "GCLK9", "gclk_h2f_rst": "GCLK10", "gclk_clk2": "GCLK11"}
GCLK_SIGNALS = (("gclk_user0", "h2f_user0_clk[0]"), ("gclk_h2f_rst", "h2f_rst_n[0]"),
                ("gclk_clk2", "FPGA_CLK2_50"))
# The per-corner SDRAM pin-interface and multi-corner STA records tools/build.py writes beside the reports.
SDRAM_IO_FILE = "sdram_io.txt"
SDRAM_IO_GROUPS = ("out_setup", "out_hold", "in_setup", "in_hold")
MULTICORNER_STA_FILE = "multicorner_sta.txt"

CLOCKS = (("clk_sys", "emu|pll|pll_inst|altera_pll_i|general[0]"),
          ("clk_sys", "emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[0]."),
          ("clk_sdram", "emu|pll|pll_inst|altera_pll_i|general[1]"),
          ("sdram_io", "PC9821_SDRAM_CLK"))
INTERNAL_RE = re.compile(r"Internal Error: Sub-system: (\w+), File: (\S+), Line: (\d+)")
# A crash that is not an assertion: "*** Fatal Error: Segment Violation at (nil)".
FATAL_RE = re.compile(r"\*\*\* Fatal Error: (.*)")
STAGE_RE = re.compile(r"Info(?: \(\d+\))?: (Start(?:ing|ed) [^.]*|Running Quartus Prime [A-Za-z &]+|"
                      r"Fitter \w+(?: \w+)? operations (?:beginning|ending)|Delay annotation completed)")


def _read(path: Path) -> str | None:
    try:
        return path.read_text(errors="replace")
    except OSError:
        return None


def clock_short(clock: str) -> str:
    """A readable name for a STA clock path (`pll_hdmi|...` -> `pll_hdmi`)."""
    for name in ("pll_hdmi", "pll_audio"):
        if name in clock:
            return name
    return clock.split("|")[-1]


def sta_numbers(text: str) -> dict:
    """{clk_sys_setup, clk_sys_tns, clk_sys_hold, ..., other_setup, hdmi_setup, ...} from a
    sta.summary."""
    out: dict = {}
    other: list[tuple[float, float | None, str]] = []
    for block in re.split(r"\n\s*\n", text):
        m = re.search(r"Type\s*:\s*(Setup|Hold|Recovery|Removal)\s+'([^']*)'", block)
        if not m:
            continue
        kind, clock = m.group(1).lower(), m.group(2)
        slack = re.search(r"Slack\s*:\s*(-?\d+\.\d+)", block)
        tns = re.search(r"TNS\s*:\s*(-?\d+\.\d+)", block)
        value = float(slack.group(1)) if slack else None
        tn = float(tns.group(1)) if tns else None
        core = next((name for name, key in CLOCKS if key in clock), None)
        if core:
            if value is not None:
                out[f"{core}_{kind}"] = value
            if tn is not None and kind == "setup":
                out[f"{core}_tns"] = tn
        elif kind == "setup" and value is not None:
            other.append((value, tn, clock))
    if other:
        worst = min(other, key=lambda o: o[0])
        out["other_setup"] = worst[0]
        out["other_clock"] = clock_short(worst[2])
        if worst[1] is not None:
            out["other_tns"] = worst[1]
        hdmi = [o for o in other if clock_short(o[2]) == "pll_hdmi"]
        if hdmi:
            h = min(hdmi, key=lambda o: o[0])
            out["hdmi_setup"] = h[0]
            if h[1] is not None:
                out["hdmi_tns"] = h[1]
    return out


def sdram_io_numbers(text: str) -> dict:
    """{sdram_<group>, sdram_io_min, sdram_io_worst, sdram_io_corners} from sdram_io.txt.

    Each group's value is its worst slack over every corner the file lists. A group with no
    path at any corner (`na`) is left out; sdram_io_min is then over the groups that exist, and is
    absent when no group has a number (a script that ran but timed nothing is not a margin).
    """
    corners: dict = {}
    for line in text.splitlines():
        fields = dict(f.split("=", 1) for f in line.split() if "=" in f)
        name = fields.pop("corner", None)
        if not name:
            continue
        row = {}
        for g in SDRAM_IO_GROUPS:
            try:
                row[g] = float(fields.get(g, "na"))
            except ValueError:
                pass
        corners[name] = row
    out: dict = {}
    if not corners:
        return out
    out["sdram_io_corners"] = corners
    worst: list[tuple[float, str]] = []
    for g in SDRAM_IO_GROUPS:
        vals = [(row[g], c) for c, row in corners.items() if g in row]
        if vals:
            v, c = min(vals)
            out[f"sdram_{g}"] = v
            worst.append((v, f"{g}@{c}"))
    if worst:
        v, where = min(worst)
        out["sdram_io_min"] = v
        out["sdram_io_worst"] = where
    return out


def multicorner_sta_numbers(text: str) -> dict:
    """{mc_hold_min, mc_hold_worst, mc_removal_min, mc_removal_worst, mc_mpw_min, mc_mpw_worst,
    mc_vid_cdc_setup, mc_corners} from multicorner_sta.txt."""
    corners: dict = {}
    for line in text.splitlines():
        fields = dict(f.split("=", 1) for f in line.split() if "=" in f)
        name = fields.pop("corner", None)
        if not name:
            continue
        row: dict = {}
        for k in ("hold_min", "removal_min", "mpw_min", "vid_cdc_setup"):
            try:
                row[k] = float(fields.get(k, "na"))
            except ValueError:
                pass
        for k in ("hold_clk", "removal_clk", "mpw_clk"):
            if k in fields and fields[k] not in ("", "none"):
                row[k] = fields[k]
        corners[name] = row
    if not corners:
        return {}
    out: dict = {"mc_corners": corners}
    for key, clk_key, out_min, out_worst in (
        ("hold_min", "hold_clk", "mc_hold_min", "mc_hold_worst"),
        ("removal_min", "removal_clk", "mc_removal_min", "mc_removal_worst"),
        ("mpw_min", "mpw_clk", "mc_mpw_min", "mc_mpw_worst"),
    ):
        vals = [(row[key], f"{row.get(clk_key, '?')}@{c}")
                for c, row in corners.items() if key in row]
        if vals:
            v, where = min(vals)
            out[out_min] = v
            out[out_worst] = where
    cdc_vals = [row["vid_cdc_setup"] for row in corners.values() if "vid_cdc_setup" in row]
    if cdc_vals:
        out["mc_vid_cdc_setup"] = min(cdc_vals)
    return out


def global_lines(lines) -> dict:
    """gclk_* and wedge_class from fit.rpt's "Global & Other Fast Signals" table (any line iterable)."""
    out: dict = {}
    cols: list[str] | None = None
    inside = False
    for line in lines:
        if not inside:
            inside = line.startswith(";") and line.strip().strip(";").strip() == "Global & Other Fast Signals"
            continue
        if line.startswith("+"):
            continue
        if not line.startswith(";"):
            break
        cells = [c.strip() for c in line.strip().strip(";").split(";")]
        if cols is None:
            cols = cells
            continue
        row = dict(zip(cols, cells))
        name = row.get("Name", "")
        for key, suffix in GCLK_SIGNALS:
            if name == suffix or name.endswith("|" + suffix):
                out[key] = row.get("Global Line Name", "")
    if all(k in out for k, _ in GCLK_SIGNALS):
        out["wedge_class"] = int(all(out[k] == v for k, v in WEDGE_GCLKS.items()))
    return out


def elapsed_minutes(flow_rpt: str) -> dict:
    out = {}
    for label, key in (("Analysis & Synthesis", "map_min"), ("Fitter", "fit_min"),
                       ("TimeQuest Timing Analyzer", "sta_min")):
        m = re.search(rf";\s*{re.escape(label)}\s*;\s*(\d+):(\d+):(\d+)\s*;", flow_rpt)
        if m:
            h, mi, s = (int(x) for x in m.groups())
            out[key] = round(h * 60 + mi + s / 60, 1)
    return out


def log_numbers(log: str) -> dict:
    out: dict = {}
    errors = []
    stage = ""
    first_stage = ""
    for line in log.splitlines():
        sm = STAGE_RE.search(line)
        if sm:
            stage = sm.group(1).strip()
        em = INTERNAL_RE.search(line)
        fm = FATAL_RE.search(line)
        if em or fm:
            sig = (f"{em.group(1)} {em.group(2).rsplit('/', 1)[-1]}:{em.group(3)}" if em
                   else f"FATAL {fm.group(1).strip()}")
            if sig not in errors:
                errors.append(sig)
            if not first_stage:
                first_stage = stage
    out["internal_errors"] = errors
    if first_stage:
        out["crash_stage"] = first_stage
    out["dtm_fallback"] = ("re-fitting the mapped database" in log
                           or re.search(r"^\$ .*quartus_fit z486_mister -c z486_mister\s*$", log,
                                        re.MULTILINE) is not None)
    return out


def fit_metrics(seed_dir: Path) -> dict:
    """The metrics of one fit; seed_dir holds output_files/ (and usually build.log)."""
    seed_dir = Path(seed_dir)
    of = seed_dir / "output_files" if (seed_dir / "output_files").is_dir() else seed_dir
    out: dict = {"rbf": (of / f"{PROJECT}.rbf").exists()}
    if (sta := _read(of / f"{PROJECT}.sta.summary")):
        out.update(sta_numbers(sta))
    if (fit := _read(of / f"{PROJECT}.fit.summary")):
        m = re.search(r"Logic utilization \(in ALMs\)\s*:\s*([\d,]+)", fit)
        if m:
            out["alms_needed"] = int(m.group(1).replace(",", ""))
        m = re.search(r"Total registers\s*:\s*([\d,]+)", fit)
        if m:
            out["registers"] = int(m.group(1).replace(",", ""))
    rpt = of / f"{PROJECT}.fit.rpt"
    if rpt.exists():
        with rpt.open(errors="replace") as handle:
            for line in handle:
                if "Total LABs:  partially or completely used" in line and "labs" not in out:
                    m = re.search(r";\s*([\d,]+)\s*/\s*([\d,]+)", line)
                    if m:
                        out["labs"] = int(m.group(1).replace(",", ""))
                elif "Peak interconnect usage (total/H/V)" in line and "interconnect" not in out:
                    m = re.search(r";\s*([\d.]+)%", line)
                    if m:
                        out["interconnect"] = float(m.group(1))
        with rpt.open(errors="replace") as handle:
            out.update(global_lines(handle))
    mrpt = of / f"{PROJECT}.map.rpt"
    if mrpt.exists():
        with mrpt.open(errors="replace") as handle:
            for line in handle:
                if line.startswith("; Estimate of Logic utilization (ALMs needed)"):
                    m = re.search(r";\s*([\d,]+)\s*;", line[46:])
                    if m:
                        out["map_alms"] = int(m.group(1).replace(",", ""))
                    break
    if (sio := _read(of / SDRAM_IO_FILE)):
        out.update(sdram_io_numbers(sio))
    if (mc := _read(of / MULTICORNER_STA_FILE)):
        out.update(multicorner_sta_numbers(mc))
    if (flow := _read(of / f"{PROJECT}.flow.rpt")):
        out.update(elapsed_minutes(flow))
    for name in ("build.log", "build.attempt1.log"):
        if (log := _read(seed_dir / name)):
            out.update(log_numbers(log))
            break
    return out


def write_artifact(out_dir: Path, seed: int | None = None) -> Path | None:
    """Write ARTIFACT beside the fit's RBF: the seed and timing margins the RBF was drawn at.

    tools/mister/mister_load.sh reads it so a seed that wedges the scaler cannot be deployed by
    accident. Nothing is written when the fit produced no STA summary to read (a failed fit):
    absent is honest, a made-up zero is not.
    """
    out_dir = Path(out_dir)
    numbers = fit_metrics(out_dir)
    if not any(k in numbers for k in ("other_setup", "hdmi_setup")):
        return None
    rec: dict = {"rbf": f"{PROJECT}.rbf", "sta_summary": f"{PROJECT}.sta.summary"}
    if seed is not None:
        rec["seed"] = seed
    rbf = out_dir / f"{PROJECT}.rbf"
    if rbf.exists():
        rec["rbf_sha256"] = hashlib.sha256(rbf.read_bytes()).hexdigest()
    for k in TIMING_KEYS:
        if k in numbers:
            rec[k] = numbers[k]
    path = out_dir / ARTIFACT
    path.write_text(json.dumps(rec, indent=1, sort_keys=True) + "\n")
    return path


def selftest() -> int:
    import tempfile
    fails: list[str] = []
    sio = (
        "corner=7_slow_1100mv_100c out_setup=0.587 out_hold=1.204 in_setup=0.790 in_hold=2.426\n"
        "corner=MIN_fast_1100mv_-40c out_setup=3.338 out_hold=2.089 in_setup=4.474 in_hold=0.373\n"
    )
    got_sio = sdram_io_numbers(sio)
    if got_sio.get("sdram_io_min") != 0.373 or got_sio.get("sdram_io_worst") != "in_hold@MIN_fast_1100mv_-40c":
        fails.append(f"sdram_io_numbers: {got_sio}")
    mc = (
        "corner=7_slow_1100mv_100c hold_min=0.221 hold_clk=pll_hdmi removal_min=0.611 removal_clk=clk_sys "
        "mpw_min=0.410 mpw_clk=clk_vid_vco vid_cdc_setup=1.200\n"
        "corner=MIN_fast_1100mv_-40c hold_min=0.055 hold_clk=clk_sys removal_min=0.312 removal_clk=clk_sys "
        "mpw_min=0.380 mpw_clk=clk_vid_vco vid_cdc_setup=2.500\n"
    )
    got_mc = multicorner_sta_numbers(mc)
    if (got_mc.get("mc_hold_min") != 0.055 or got_mc.get("mc_hold_worst") != "clk_sys@MIN_fast_1100mv_-40c"
            or got_mc.get("mc_removal_min") != 0.312 or got_mc.get("mc_mpw_min") != 0.380
            or got_mc.get("mc_vid_cdc_setup") != 1.2):
        fails.append(f"multicorner_sta_numbers: {got_mc}")
    with tempfile.TemporaryDirectory() as td:
        of = Path(td)
        (of / f"{PROJECT}.sta.summary").write_text(
            "Type  : Setup 'pll_hdmi|pll_hdmi_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk'\n"
            "Slack : -0.100\nTNS   : -1.000\n"
        )
        (of / SDRAM_IO_FILE).write_text(sio)
        (of / MULTICORNER_STA_FILE).write_text(mc)
        (of / f"{PROJECT}.rbf").write_bytes(b"rbf")
        art = write_artifact(of, seed=7)
        if art is None:
            fails.append("write_artifact returned None")
        else:
            rec = json.loads(art.read_text())
            if (rec.get("sdram_io_min") != 0.373 or rec.get("mc_hold_min") != 0.055
                    or rec.get("mc_removal_min") != 0.312 or rec.get("mc_mpw_min") != 0.380
                    or rec.get("mc_vid_cdc_setup") != 1.2):
                fails.append(f"artifact missing multicorner keys: {rec}")
    for f in fails:
        print("SELFTEST FAIL:", f)
    print("fit_metrics selftest:", "PASS" if not fails else f"FAIL ({len(fails)})")
    return 1 if fails else 0


def main(argv: list[str]) -> int:
    if argv[:1] == ["--selftest"]:
        return selftest()
    if argv[:1] == ["--print-hdmi-floor"]:
        print(f"{HDMI_FLOOR:g}")
        return 0
    if argv[:1] == ["--print-sdram-io-floor"]:
        print(f"{SDRAM_IO_FLOOR:g}")
        return 0
    if argv[:1] == ["--write-artifact"]:
        ap = argparse.ArgumentParser(prog="tools/profile/fit_metrics.py --write-artifact",
                                     description=write_artifact.__doc__)
        ap.add_argument("out_dir", help="the fit's output_files directory")
        ap.add_argument("--seed", type=int, default=None)
        a = ap.parse_args(argv[1:])
        path = write_artifact(Path(a.out_dir), a.seed)
        if path is None:
            print(f"no STA summary in {a.out_dir}: no {ARTIFACT} written", file=sys.stderr)
            return 1
        print(f"wrote {path}")
        return 0
    if not argv:
        print(__doc__)
        return 2
    for d in argv:
        print(json.dumps({"dir": d, **fit_metrics(Path(d))}, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
