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
                                 source list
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
LOG_ROOT = REPO_ROOT / "build/measure"
TIMES = RUN_ROOT / "bench-times.json"
BUILD_SECONDS: dict[str, float] = {}
Z486 = REPO_ROOT / "src/z486"
X87 = Z486 / "x87"

VERILATOR_WARN_FLAGS = [
    "-Wall", "-Wno-fatal",
    "-Wno-PINMISSING", "-Wno-UNUSEDSIGNAL", "-Wno-UNUSEDPARAM", "-Wno-SYNCASYNCNET",
    "-Wno-IMPURE",
]


def load_manifest() -> dict:
    """The bench table, imported as Python so the file list is a list, not a string."""
    source = TOOLS_DIR / "gen" / "gen_bench_sources.py"
    spec = importlib.util.spec_from_file_location("gen_bench_sources", source)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.BENCHES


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


# Benches that simulate for about a minute or more: the optimised model takes a few seconds to a minute
# longer to build and simulates 1.2 to 2.5 times as fast. VFLAGS in the environment overrides it.
LONG_RUN = frozenset("""
    artic_frame atapi crt31k_video fdc_mf gdc2_scroll hdmi_ce raster_hold snd86_lineout spb_ram_stress
    video_clk video_reprogram vmode_notify
""".split())


def run_one_bench(name: str, manifest: dict, *, verilator_jobs: int, vflags: str,
                  build_timeout: int, run_timeout: int, verbose: bool,
                  substitute: dict[str, Path] | None = None,
                  run_dir: Path | None = None,
                  log_root: Path | None = None) -> tuple[str, bool, float, str]:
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
    argv = [
        "verilator", "--binary", "--timing", "-j", str(verilator_jobs),
        *(["-O3", "-CFLAGS", "-O2"] if name in LONG_RUN and "VFLAGS" not in os.environ else [vflags]),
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


def save_times(results: dict[str, tuple[bool, float, str]]) -> None:
    times = load_times()
    for name, (_ok, seconds, _detail) in results.items():
        build = BUILD_SECONDS.get(name)
        times[name] = {"total": round(seconds, 1),
                       "build": round(build, 1) if build is not None else None}
    RUN_ROOT.mkdir(parents=True, exist_ok=True)
    TIMES.write_text(json.dumps(times, indent=1, sort_keys=True) + "\n")


# RTL, includes, and the images RTL loads with $readmemh/$readmemb (src/z486/ucode.hex and the
# PLA tables reach every bench through run_one_bench's symlinks, never through a manifest list)
HDL_OR_DATA = re.compile(r"^(src|tests/pc9821|sys)/.*\.(sv|svh|v|vh|hex|mem|mif)$")


def changed_benches(manifest: dict, rev: str, changed: set[str] | None = None) -> tuple[list[str], str]:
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
    used: set[str] = set()
    picked = []
    for name, (_marker, _claim, files) in manifest.items():
        srcs = set(files) | {f"tests/pc9821/tb_pc9821_{name}.sv"}
        used |= srcs
        if srcs & changed:
            picked.append(name)
    unlisted = sorted(p for p in changed if HDL_OR_DATA.match(p) and p not in used)
    if unlisted:
        return names(manifest), f"{unlisted[0]} is in no bench's source list (an include or a $readmem image?)"
    return sorted(picked), f"{len(changed)} changed file(s) since {rev}"


def run_all(manifest: dict, *, jobs: int, verbose: bool, only: list[str] | None = None) -> int:
    all_names = names(manifest) if only is None else only
    times = load_times()
    all_names = sorted(all_names, key=lambda n: -(times.get(n, {}).get("total") or (n in LONG_RUN) * 100))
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
                build_timeout=build_timeout, run_timeout=run_timeout, verbose=verbose)
            results[name] = (ok, seconds, detail)
            print(f"{name:<22}{'PASS' if ok else 'FAIL'} ({seconds:.0f}s, build {BUILD_SECONDS.get(name, 0):.0f}s)", flush=True)
            if not ok and detail:
                print(f"    {detail}")
    else:
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            futures = {
                pool.submit(run_one_bench, name, manifest, verilator_jobs=verilator_jobs,
                            vflags=vflags, build_timeout=build_timeout,
                            run_timeout=run_timeout, verbose=False): name
                for name in all_names
            }
            for future in as_completed(futures):
                name, ok, seconds, detail = future.result()
                results[name] = (ok, seconds, detail)
                print(f"{name:<22}{'PASS' if ok else 'FAIL'} ({seconds:.0f}s, build {BUILD_SECONDS.get(name, 0):.0f}s)", flush=True)
                if not ok and detail:
                    print(f"    {detail}")

    save_times(results)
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
            ("a document", {"docs/dev/build.md"}, [])):
        got = changed_benches(manifest, "REV", changed)[0]
        if sorted(got) != want:
            bad.append(f"--changed on {label}: picks {got}, want {want}")
    if bad:
        print("BENCH VERDICT SELFTEST: FAIL")
        for b in bad:
            print(f"  - {b}")
        return 1
    print(f"BENCH VERDICT SELFTEST: PASS ({len(cases)} planted outputs, 5 --changed selections)")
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
    if opts.all or opts.changed:
        jobs = opts.jobs if opts.jobs is not None else env_int("BENCH_JOBS", nproc())
        only = None
        if opts.changed:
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
    print(f"==> bench {opts.bench} (verilator -j {verilator_jobs}; log build/measure/bench-{opts.bench}.log)")
    name, ok, seconds, detail = run_one_bench(
        opts.bench, manifest, verilator_jobs=verilator_jobs, vflags=vflags,
        build_timeout=build_timeout, run_timeout=run_timeout, verbose=True)
    save_times({name: (ok, seconds, detail)})
    if ok:
        print(f"==> {name}: PASS under Verilator ({seconds:.0f}s)")
        return 0
    print(f"==> {name}: FAIL - {detail}")
    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
