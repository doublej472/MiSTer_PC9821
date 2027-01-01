#!/usr/bin/env python3
"""Run PC-9821 unit benches under Verilator -- one, or all of them.

A bench PASSes only when its runner exited 0, its own PASS marker is alone on a line of the
output, and no line opens with FAIL or MISMATCH. The manifest is tools/gen/gen_bench_sources.py.

  tools/bench.py --list          the manifest: what each bench proves
  tools/bench.py <name>          one bench, built and run alone, output streamed
  tools/bench.py --all           every bench, BENCH_JOBS at a time (default NCPU)
  tools/bench.py --changed [REV] the benches whose sources or testbench differ from REV (default
                                 HEAD, the working tree and untracked files included); every bench
                                 when a changed RTL, include or $readmem image is in no bench's
                                 source list (except root-level HDL such as z486_mister.sv, which
                                 is checked by check_wiring.py and Quartus)
  tools/bench.py --selftest      the verdict rules on planted outputs, without Verilator

Environment: BENCH_JOBS (parallel benches, default NCPU), VERILATOR_JOBS (-j per build,
default 4), VFLAGS (default -O2), BUILD_TIMEOUT_INT (default 900), BENCH_TIMEOUT_INT
(default 600), BENCH_CCACHE (0 = no compiler cache; by default ccache, when installed, is
Verilator's OBJCACHE, so an unchanged bench and Verilator's runtime library rebuild from cache).
Every run records each bench's build and run seconds in tests/pc9821/build/bench-times.json, and
--all / --changed start the slowest benches first.
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import shlex
import subprocess
import re
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from proc import REPO_ROOT, TOOLS_DIR, capture, die, have, nproc, stream  # noqa: E402

TB_DIR = REPO_ROOT / "tests/pc9821"
RUN_ROOT = TB_DIR / "build"
LOG_ROOT = RUN_ROOT / "logs"
TIMES = RUN_ROOT / "bench-times.json"
BUILD_SECONDS: dict[str, float] = {}
Z486 = REPO_ROOT / "src/z486"
X87 = Z486 / "x87"

VERILATOR_WARN_FLAGS = [
    "-Wall", "-Wno-fatal",
    "-Wno-PINMISSING", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM", "-Wno-SYNCASYNCNET",
    "-Wno-IMPURE",
]


def _load_manifest_module():
    source = TOOLS_DIR / "gen" / "gen_bench_sources.py"
    spec = importlib.util.spec_from_file_location("gen_bench_sources", source)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_manifest() -> dict:
    """The bench table, imported as Python so the file list is a list, not a string."""
    return _load_manifest_module().BENCHES


def load_integrated() -> list[str]:
    """Integrated tier names (built by tests/pc9821/run_<name>.sh, not unit benches)."""
    return list(getattr(_load_manifest_module(), "INTEGRATED", ()))


def names(manifest: dict) -> list[str]:
    return sorted(manifest)


def env_int(name: str, default: int) -> int:
    try:
        return int(os.environ.get(name, "").strip() or default)
    except ValueError:
        die(f"{name} is not an integer: {os.environ[name]!r}")


def marker_present(output: str, marker: str) -> bool:
    """The bench's PASS line, EXACTLY: `<marker>: PASS` alone on its own line."""
    return re.search(rf"^{re.escape(marker)}: PASS[ \t\r]*$", output, re.M) is not None


FAILURE_LINE = re.compile(r"^[ \t]*(?:FAIL|MISMATCH)", re.M)


def failure_line(output: str) -> str | None:
    """The first line that opens with FAIL/MISMATCH, or None."""
    m = FAILURE_LINE.search(output)
    if m is None:
        return None
    end = output.find("\n", m.start())
    return output[m.start(): end if end >= 0 else None].strip()


# Benches that simulate for >= 30 s: the optimised model takes a few seconds longer to build and
# simulates 1.2 to 2.5 times as fast. Derived automatically from bench-times.json (total - build >= 30s)
# unioned with this seed list. VFLAGS in the environment overrides it.
LONG_RUN_SEED = frozenset("""
    artic_frame atapi crt31k_video fdc_mf gdc2_scroll hdmi_ce raster_hold snd86_lineout spb_ram_stress
    video_clk video_reprogram vmode_notify
""".split())
LONG_RUN_SIM_THRESHOLD_S = 30.0


def long_run_benches(times: dict | None = None) -> frozenset[str]:
    if times is None:
        times = load_times()
    extra = set()
    for name, rec in times.items():
        if not isinstance(rec, dict):
            continue
        tot = rec.get("total")
        bld = rec.get("build")
        if isinstance(tot, (int, float)) and isinstance(bld, (int, float)):
            if (tot - bld) >= LONG_RUN_SIM_THRESHOLD_S:
                extra.add(name)
    return LONG_RUN_SEED | extra


def _vflags_argv(name: str, opt_set: frozenset[str], vflags: str,
                 env: dict[str, str] | None = None) -> list[str]:
    env = os.environ if env is None else env
    if name in opt_set and "VFLAGS" not in env:
        return ["-O3", "-CFLAGS", "-O2"]
    return shlex.split(vflags)


def run_one_bench(name: str, manifest: dict, *, verilator_jobs: int, vflags: str,
                  build_timeout: int, run_timeout: int, verbose: bool,
                  substitute: dict[str, Path] | None = None,
                  run_dir: Path | None = None,
                  log_root: Path | None = None,
                  long_run: frozenset[str] | None = None) -> tuple[str, bool, float, str]:
    """Build and run one bench; (name, passed, seconds, why-not).

    `substitute`, `run_dir` and `log_root` are for tools/testing/mutate_bench.py: a mutant build
    replaces some of the bench's sources and is judged by the same verdict rule."""
    entry = manifest.get(name)
    if entry is None:
        return name, False, 0.0, f"no such bench: {name} (see `tools/bench.py --list`)"
    marker, _claim, files = entry
    if not files:
        return name, False, 0.0, "the manifest declares no sources for this bench"
    substitute = substitute or {}

    tb_rel = f"tests/pc9821/tb_pc9821_{name}.sv"
    if not (REPO_ROOT / tb_rel).exists():
        return name, False, 0.0, f"missing testbench {tb_rel}"

    run_dir = run_dir or RUN_ROOT / f"bench-{name}"
    log_root = log_root or LOG_ROOT
    obj = run_dir / "obj"
    obj.mkdir(parents=True, exist_ok=True)
    log_root.mkdir(parents=True, exist_ok=True)
    for hex in sorted(Z486.glob("*.hex")):
        link = run_dir / hex.name
        if not link.exists():
            link.symlink_to(hex.resolve())
    build_log = log_root / f"bench-{name}.build.log"
    run_log = log_root / f"bench-{name}.log"
    sub_dirs = sorted({str(p.parent) for p in substitute.values()})

    # Repo-relative paths (the child runs in REPO_ROOT): Verilator writes each source path into the
    # C++ it generates, so an absolute one makes ccache miss in every other worktree.
    opt_set = long_run if long_run is not None else long_run_benches()
    argv = [
        "verilator", "--binary", "--timing", "-j", str(verilator_jobs),
        *_vflags_argv(name, opt_set, vflags),
        *VERILATOR_WARN_FLAGS,
        *[f"-I{d}" for d in sub_dirs],
        *[f"-I{d.relative_to(REPO_ROOT)}" for d in (Z486, X87, TB_DIR)],
        "--top-module", f"tb_pc9821_{name}",
        "--Mdir", str(obj),
        *[str(substitute.get(f, f)) for f in files],
        str(substitute.get(tb_rel, tb_rel)),
    ]

    start = time.monotonic()
    if verbose:
        code, build_out = stream(argv, log=build_log)
    else:
        code, build_out, timed_out = capture(argv, timeout=build_timeout)
        build_log.write_text(build_out)
        if timed_out:
            return name, False, time.monotonic() - start, f"verilator build timed out ({build_timeout}s)"
    if code != 0:
        return name, False, time.monotonic() - start, f"verilator build failed (see {build_log})"
    BUILD_SECONDS[name] = time.monotonic() - start

    exe = obj / f"Vtb_pc9821_{name}"
    code, run_out, timed_out = capture([str(exe)], cwd=run_dir, timeout=run_timeout)
    run_log.write_text(run_out)
    if verbose:
        sys.stdout.write(run_out)
        sys.stdout.flush()

    elapsed = time.monotonic() - start
    if timed_out:
        return name, False, elapsed, f"the run timed out ({run_timeout}s, see {run_log})"
    if not marker_present(run_out, marker):
        return name, False, elapsed, f"no '{marker}: PASS' marker (see {run_log})"
    if code != 0:
        return name, False, elapsed, f"printed its PASS marker but exited {code} (see {run_log})"
    bad = failure_line(run_out)
    if bad is not None:
        return name, False, elapsed, (f"printed its PASS marker but also a failure line "
                                      f"{bad[:120]!r} (see {run_log})")
    return name, True, elapsed, ""


def use_ccache() -> None:
    """Verilator's generated makefile prefixes the compiler with $OBJCACHE."""
    if os.environ.get("BENCH_CCACHE", "1") != "0" and "OBJCACHE" not in os.environ and have("ccache"):
        os.environ["OBJCACHE"] = "ccache"


def load_times() -> dict:
    try:
        return json.loads(TIMES.read_text())
    except (OSError, ValueError):
        return {}


def _merge_times(times: dict, results: dict[str, tuple[bool, float, str]],
                 build_seconds: dict[str, float],
                 valid_names: set[str] | None = None) -> dict:
    merged = {k: v for k, v in times.items() if valid_names is None or k in valid_names}
    for name, (_ok, seconds, _detail) in results.items():
        if valid_names is not None and name not in valid_names:
            continue
        build = build_seconds.get(name)
        merged[name] = {"total": round(seconds, 1),
                        "build": round(build, 1) if build is not None else None}
    return merged


def save_times(results: dict[str, tuple[bool, float, str]],
               valid_names: set[str] | None = None) -> None:
    times = _merge_times(load_times(), results, BUILD_SECONDS, valid_names=valid_names)
    RUN_ROOT.mkdir(parents=True, exist_ok=True)
    TIMES.write_text(json.dumps(times, indent=1, sort_keys=True) + "\n")


# RTL, includes, C/C++ bench helpers, and the images RTL loads with $readmemh/$readmemb
# (src/z486/ucode.hex and the PLA tables reach every bench through run_one_bench's symlinks, never
# through a manifest list).
HDL_OR_DATA = re.compile(r"^(?:(src|tests/pc9821|sys)/.*\.(sv|svh|v|vh|c|cpp|h|hex|mem|mif))$")
INCLUDE_RX = re.compile(r'(?:`|#)include\s+"([^"]+)"')
INCLUDE_EXTS = (".svh", ".vh", ".c", ".h")


def _resolve_include_benches(header: str, manifest: dict) -> list[str] | None:
    """For a changed .svh/.vh/.c/.h include, return the sorted bench names whose sources or
    testbench transitively `include` or `#include` it, or None when no manifest file includes it
    (so the caller falls back to all)."""
    targets: set[str] = {header, Path(header).name}

    # Transitive closure across all headers under src/ and tests/pc9821/.
    header_incs: dict[str, list[str]] = {}
    for root_dir in (REPO_ROOT / "src", TB_DIR):
        if not root_dir.is_dir():
            continue
        for p in root_dir.rglob("*"):
            if p.suffix not in INCLUDE_EXTS or not p.is_file():
                continue
            rel = str(p.relative_to(REPO_ROOT))
            try:
                incs = INCLUDE_RX.findall(p.read_text(errors="ignore"))
            except OSError:
                continue
            if incs:
                header_incs[rel] = incs
    changed_closure = True
    while changed_closure:
        changed_closure = False
        for rel, incs in header_incs.items():
            if rel in targets:
                continue
            if any(inc in targets or Path(inc).name in targets for inc in incs):
                targets.add(rel)
                targets.add(Path(rel).name)
                changed_closure = True

    includers: set[str] = set()
    candidates: set[str] = set()
    for name, (_m, _c, files) in manifest.items():
        candidates.update(files)
        candidates.add(f"tests/pc9821/tb_pc9821_{name}.sv")
    for rel in sorted(candidates):
        p = REPO_ROOT / rel
        if not p.is_file():
            continue
        try:
            txt = p.read_text(errors="ignore")
        except OSError:
            continue
        for inc in INCLUDE_RX.findall(txt):
            if inc in targets or Path(inc).name in targets:
                includers.add(rel)
                break
    if not includers:
        return None
    picked = []
    for name, (_m, _c, files) in manifest.items():
        srcs = set(files) | {f"tests/pc9821/tb_pc9821_{name}.sv"}
        if srcs & includers:
            picked.append(name)
    return sorted(picked) if picked else None


def changed_benches(manifest: dict, rev: str, changed: set[str] | None = None,
                    integrated: list[str] | None = None) -> tuple[list[str], str]:
    """(benches to run, why). Paths are repo-relative, as the manifest lists them; `changed`
    replaces the git query (the selftest)."""
    def git(*args: str) -> list[str]:
        out = subprocess.run(["git", *args], cwd=REPO_ROOT, capture_output=True, text=True)
        if out.returncode != 0:
            die(f"git {' '.join(args)}: {out.stderr.strip()}")
        return [line for line in out.stdout.splitlines() if line]
    if changed is None:
        changed = set(git("diff", "--name-only", rev)) | set(git("ls-files", "--others", "--exclude-standard"))
    if not changed:
        return [], f"nothing differs from {rev}"
    if changed & {"tools/bench.py", "tools/gen/gen_bench_sources.py", "tools/proc.py"}:
        return names(manifest), "the bench runner or its manifest changed"
    int_tiers = load_integrated() if integrated is None else integrated
    integrated_files = ({f"tests/pc9821/tb_pc9821_{t}.sv" for t in int_tiers}
                        | {"tests/pc9821/snap_main.cpp"})
    used: set[str] = set()
    picked: set[str] = set()
    for name, (_marker, _claim, files) in manifest.items():
        srcs = set(files) | {f"tests/pc9821/tb_pc9821_{name}.sv"}
        used |= srcs
        if srcs & changed:
            picked.add(name)
    unlisted: list[str] = []
    for p in sorted(changed):
        if p in used or p in integrated_files or not HDL_OR_DATA.match(p):
            continue
        if p.endswith(INCLUDE_EXTS):
            inc_benches = _resolve_include_benches(p, manifest)
            if inc_benches is not None:
                picked.update(inc_benches)
                continue
        unlisted.append(p)
    if unlisted:
        return names(manifest), f"{unlisted[0]} is in no bench's source list (an include or a $readmem image?)"
    notes: list[str] = []
    if "z486_mister.sv" in changed:
        notes.append("z486_mister.sv is not in any unit bench; run check_wiring.py and Quartus")
    if "tests/pc9821/z486_rtl.sh" in changed:
        notes.append("tests/pc9821/z486_rtl.sh changed; run tests/pc9821/run_integrated_build.sh and integrated tiers")
    changed_int = sorted(changed & integrated_files)
    if changed_int:
        notes.append(f"{', '.join(changed_int)} is an integrated tier; run tests/pc9821/run_integrated_build.sh / run_*.sh")
    note = f" (note: {'; '.join(notes)})" if notes else ""
    return sorted(picked), f"{len(changed)} changed file(s) since {rev}{note}"


def run_all(manifest: dict, *, jobs: int, verbose: bool, only: list[str] | None = None) -> int:
    all_names = names(manifest) if only is None else only
    times = load_times()
    opt_set = long_run_benches(times)
    all_names = sorted(all_names, key=lambda n: -(times.get(n, {}).get("total") or (n in opt_set) * 100))
    if not all_names:
        if only is not None:
            print("==> no bench uses a changed file")
            return 0
        die("the bench manifest is empty, so there is nothing to run", code=1)
    verilator_jobs = env_int("VERILATOR_JOBS", 4)
    if jobs > 0:
        verilator_jobs = max(1, min(verilator_jobs, nproc() // jobs))
    build_timeout = env_int("BUILD_TIMEOUT_INT", 900)
    run_timeout = env_int("BENCH_TIMEOUT_INT", 600)
    vflags = os.environ.get("VFLAGS", "-O2")

    print(f"==> {len(all_names)} benches, {jobs} at a time "
          f"(BENCH_JOBS={jobs}, verilator -j {verilator_jobs})")
    results: dict[str, tuple[bool, float, str]] = {}
    if jobs <= 1:
        for name in all_names:
            _name, ok, seconds, detail = run_one_bench(
                name, manifest, verilator_jobs=verilator_jobs, vflags=vflags,
                build_timeout=build_timeout, run_timeout=run_timeout, verbose=verbose,
                long_run=opt_set)
            results[name] = (ok, seconds, detail)
            print(f"{name:<22}{'PASS' if ok else 'FAIL'} ({seconds:.0f}s, build {BUILD_SECONDS.get(name, 0):.0f}s)", flush=True)
            if not ok and detail:
                print(f"    {detail}")
    else:
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            futures = {
                pool.submit(run_one_bench, name, manifest, verilator_jobs=verilator_jobs,
                            vflags=vflags, build_timeout=build_timeout,
                            run_timeout=run_timeout, verbose=False,
                            long_run=opt_set): name
                for name in all_names
            }
            for future in as_completed(futures):
                name, ok, seconds, detail = future.result()
                results[name] = (ok, seconds, detail)
                print(f"{name:<22}{'PASS' if ok else 'FAIL'} ({seconds:.0f}s, build {BUILD_SECONDS.get(name, 0):.0f}s)", flush=True)
                if not ok and detail:
                    print(f"    {detail}")

    save_times(results, valid_names=set(manifest))
    failed = [n for n in all_names if not results.get(n, (False,))[0]]
    print(f"==> {len(all_names) - len(failed)}/{len(all_names)} benches pass under Verilator")
    if failed:
        print(f"==> failed: {' '.join(failed)}")
        return 1
    return 0


def list_benches(manifest: dict) -> int:
    print(f"{'bench':<22}{'proves'}")
    for name in names(manifest):
        marker, claim, _files = manifest[name]
        print(f"{name:<22} {claim}")
    return 0


def selftest() -> int:
    """The verdict's text rules against planted outputs: each must be judged as stated."""
    m = "TB_PC9821_X"
    cases = [
        ("the marker alone on its line", f"x\n{m}: PASS\n", True, None),
        ("the marker with a trailing CR", f"{m}: PASS\r\n", True, None),
        ("the marker inside a sentence", f"FAIL: no {m}: PASS here\n", False,
         f"FAIL: no {m}: PASS here"),
        ("another bench's marker", "TB_PC9821_Y: PASS\n", False, None),
        ("a FAIL line before the marker", f"  FAIL step 3\n{m}: PASS\n", True, "FAIL step 3"),
        ("a MISMATCH line", f"MISMATCH a: rtl=1\n{m}: PASS\n", True, "MISMATCH a: rtl=1"),
        ("narration mentioning fail", f"CHECK 2: the ITF fail path\n0 fail\n{m}: PASS\n", True, None),
    ]
    bad = []
    for label, out, want_marker, want_fail in cases:
        if marker_present(out, m) != want_marker:
            bad.append(f"{label}: marker_present is {not want_marker}")
        if failure_line(out) != want_fail:
            bad.append(f"{label}: failure_line is {failure_line(out)!r}, want {want_fail!r}")
    manifest = {"a": ("TB_PC9821_A", "", ["src/a.sv"]), "b": ("TB_PC9821_B", "", ["src/b.sv"])}
    for label, changed, want in (
            ("a listed source", {"src/a.sv"}, ["a"]),
            ("an unlisted include", {"src/inc.svh"}, ["a", "b"]),
            ("the microcode image", {"src/z486/ucode.hex"}, ["a", "b"]),
            ("an x87 ROM image", {"src/z486/x87/x87_ucode.mem"}, ["a", "b"]),
            ("a document", {"docs/user/setup.md"}, [])):
        got = changed_benches(manifest, "REV", changed)[0]
        if sorted(got) != want:
            bad.append(f"--changed on {label}: picks {got}, want {want}")
    # Verify auto-derived LONG_RUN from timing records (>= 30s sim -> included; build-only -> excluded).
    lr = long_run_benches({"slow_sim": {"total": 50.0, "build": 15.0},
                           "slow_bld": {"total": 50.0, "build": 45.0}})
    if "slow_sim" not in lr or "slow_bld" in lr:
        bad.append(f"long_run_benches threshold failed: slow_sim={('slow_sim' in lr)}, slow_bld={('slow_bld' in lr)}")
    # Verify real .svh include resolution narrows to includers instead of falling back to all benches.
    real_manifest = load_manifest()
    svh_got, _why = changed_benches(real_manifest, "REV", {"tests/pc9821/egc_xe10_vectors.svh"})
    if not svh_got or len(svh_got) > 10:
        bad.append(f"--changed on egc_xe10_vectors.svh: expected targeted benches, got {len(svh_got)}")
    top_got, top_why = changed_benches(real_manifest, "REV", {"z486_mister.sv"})
    if top_got or "z486_mister.sv" not in top_why:
        bad.append(f"--changed on z486_mister.sv: got {top_got}, why={top_why!r}")
    # V-INF-15: multi-token VFLAGS split, .c include resolution, transitive .svh closure,
    # z486_rtl.sh & integrated-tier notices, LOG_ROOT location, and bench-times.json pruning.
    vf_got = _vflags_argv("8251", frozenset(), "-O2 -CFLAGS -O1", env={"VFLAGS": "-O2 -CFLAGS -O1"})
    if vf_got != ["-O2", "-CFLAGS", "-O1"]:
        bad.append(f"_vflags_argv failed to split multi-token VFLAGS: got {vf_got!r}")
    c_got, _c_why = changed_benches(real_manifest, "REV", {"tests/pc9821/snd86.c"})
    if c_got != ["snd86_script"]:
        bad.append(f"--changed on tests/pc9821/snd86.c: got {c_got}, want ['snd86_script']")
    uop_got, _uop_why = changed_benches(real_manifest, "REV", {"src/z486/uop_defs.svh"})
    if not uop_got or len(uop_got) >= len(real_manifest):
        bad.append(f"--changed on src/z486/uop_defs.svh: expected transitive subset, got {len(uop_got)}/{len(real_manifest)}")
    rtl_got, rtl_why = changed_benches(real_manifest, "REV", {"tests/pc9821/z486_rtl.sh"})
    if rtl_got or "z486_rtl.sh" not in rtl_why:
        bad.append(f"--changed on tests/pc9821/z486_rtl.sh: got {rtl_got}, why={rtl_why!r}")
    int_got, int_why = changed_benches(real_manifest, "REV", {"tests/pc9821/tb_pc9821_throttle.sv"})
    if int_got or "tb_pc9821_throttle.sv" not in int_why:
        bad.append(f"--changed on tb_pc9821_throttle.sv: got {int_got}, why={int_why!r}")
    if LOG_ROOT != RUN_ROOT / "logs":
        bad.append(f"LOG_ROOT is {LOG_ROOT}, want {RUN_ROOT / 'logs'}")
    pruned = _merge_times({"stale_bench": {"total": 1.0, "build": 0.5}, "a": {"total": 2.0, "build": 1.0}},
                          {"b": (True, 3.0, "")}, {"b": 1.2}, valid_names={"a", "b"})
    if "stale_bench" in pruned or set(pruned) != {"a", "b"}:
        bad.append(f"_merge_times failed to prune stale keys: got {sorted(pruned)}")
    if bad:
        print("BENCH VERDICT SELFTEST: FAIL")
        for b in bad:
            print(f"  - {b}")
        return 1
    print(f"BENCH VERDICT SELFTEST: PASS ({len(cases)} planted outputs, 11 --changed selections, vflags, long_run, times prune)")
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Run PC-9821 unit benches under Verilator.",
        add_help=True,
    )
    parser.add_argument("bench", nargs="?", help="one bench name (from `--list`)")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--all", action="store_true", help="every bench")
    group.add_argument("--changed", nargs="?", const="HEAD", metavar="REV",
                       help="the benches whose sources differ from REV (default HEAD)")
    group.add_argument("--list", action="store_true", help="print the manifest and exit")
    group.add_argument("--selftest", action="store_true",
                       help="check the verdict rules on planted outputs and exit")
    parser.add_argument("--jobs", type=int, default=None,
                        help="benches to run at once (default: $BENCH_JOBS or NCPU)")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    opts = parse_args(argv)
    manifest = load_manifest()

    if opts.selftest:
        return selftest()
    if opts.list:
        return list_benches(manifest)
    use_ccache()
    if opts.all or opts.changed is not None:
        if opts.changed == "":
            die("--changed requires a non-empty revision (or omit the argument for HEAD)", code=2)
        jobs = opts.jobs if opts.jobs is not None else env_int("BENCH_JOBS", nproc())
        only = None
        if opts.changed is not None:
            only, why = changed_benches(manifest, opts.changed)
            print(f"==> --changed {opts.changed}: {why}; {len(only)} bench(es)")
        return run_all(manifest, jobs=jobs, verbose=False, only=only)
    if not opts.bench:
        die("name a bench, or pass --all / --list", code=2)
    if not have("verilator"):
        die("verilator is not installed", code=1)
    verilator_jobs = env_int("VERILATOR_JOBS", 4)
    build_timeout = env_int("BUILD_TIMEOUT_INT", 900)
    run_timeout = env_int("BENCH_TIMEOUT_INT", 600)
    vflags = os.environ.get("VFLAGS", "-O2")
    print(f"==> bench {opts.bench} (verilator -j {verilator_jobs}; log {LOG_ROOT.relative_to(REPO_ROOT)}/bench-{opts.bench}.log)")
    name, ok, seconds, detail = run_one_bench(
        opts.bench, manifest, verilator_jobs=verilator_jobs, vflags=vflags,
        build_timeout=build_timeout, run_timeout=run_timeout, verbose=True)
    save_times({name: (ok, seconds, detail)}, valid_names=set(manifest))
    if ok:
        print(f"==> {name}: PASS under Verilator ({seconds:.0f}s)")
        return 0
    print(f"==> {name}: FAIL - {detail}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
