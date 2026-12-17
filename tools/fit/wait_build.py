#!/usr/bin/env python3
"""Block until this tree's build finishes, then exit with its verdict (0: the RBF was produced, 1: not).

Tracks the owning pid in .build/quartus.status.json; a dead pid with state "running" exits 1.

  tools/build.py --detach
  tools/fit/wait_build.py

"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from proc import REPO_ROOT, eprint, pid_alive  # noqa: E402
from build import summarize  # noqa: E402


def read_status(path: Path) -> dict | None:
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        return None
    except (OSError, ValueError):
        return None


def wait(tree: Path, start_timeout: float, interval: float, deadline: float | None) -> int:
    status_path = tree / ".build" / "quartus.status.json"
    start = time.monotonic()

    record = read_status(status_path)
    while record is None and time.monotonic() - start < start_timeout:
        time.sleep(interval)
        record = read_status(status_path)
    if record is None:
        eprint(
            f"wait_build: no build has run in {tree} "
            f"(no {status_path}). Start one with tools/build.py --detach."
        )
        return 2

    if record.get("state") == "running":
        pid = int(record.get("pid", 0) or 0)
        print(f"wait_build: waiting on pid {pid} "
              f"(log {record.get('log')}, started {record.get('started_at')}) ...")
        while True:
            time.sleep(interval)
            fresh = read_status(status_path)
            if fresh is not None:
                record = fresh
            if record.get("state") != "running":
                break
            if not pid_alive(pid):
                fresh = read_status(status_path)
                if fresh is not None:
                    record = fresh
                if record.get("state") != "running":
                    break
                print("wait_build: the build process is gone while still marked running "
                      "- it was killed before it could finish")
                _report(record, _log_of(record))
                return 1
            if deadline is not None and time.monotonic() - start > deadline:
                eprint(f"wait_build: still running after {deadline:.0f}s; giving up "
                       f"(the build itself is untouched)")
                return 3

    log = _log_of(record)
    state = record.get("state")
    _report(record, log)
    if state == "passed":
        print(f"BUILD: PASS ({_duration(record)})")
        return 0
    print(f"BUILD: FAIL ({state}; exit {record.get('exit')})")
    return 1


def _duration(record: dict) -> str:
    try:
        return f"{float(record['ended']) - float(record['started']):.0f}s"
    except (KeyError, TypeError, ValueError):
        return "duration unknown"


def _log_of(record: dict) -> Path | None:
    """The record's log path, None when the record has none (a build that failed before it opened one)."""
    return Path(str(record["log"])) if record.get("log") else None


def _report(record: dict, log: Path | None) -> None:
    print(f"=== build {record.get('state')} ({record.get('started_at')}) ===")
    if record.get("rbf"):
        print(f"RBF:    {record['rbf']}")
        print(f"sha256: {record.get('sha256')}")
    if log is None:
        print("  (the status record names no log)")
        return
    summary = summarize(log)
    for line in summary:
        print("  " + line)
    if not summary and not log.exists():
        print(f"  (log {log} not found)")


def selftest() -> int:
    """A status record without a log reports the failure instead of crashing; one with a log still summarizes it."""
    import contextlib
    import io
    import tempfile
    fails = []
    with tempfile.TemporaryDirectory() as d:
        tree = Path(d)
        (tree / ".build").mkdir()
        status = tree / ".build" / "quartus.status.json"
        for name, rec, want in (
                ("no log key", {"state": "failed", "exit": 1}, "names no log"),
                ("empty log", {"state": "failed", "exit": 1, "log": ""}, "names no log"),
                ("missing log file", {"state": "failed", "exit": 1, "log": str(tree / "x.log")},
                 "not found")):
            status.write_text(json.dumps(rec))
            buf = io.StringIO()
            try:
                with contextlib.redirect_stdout(buf):
                    rc = wait(tree, 0.0, 0.0, None)
            except Exception as e:  # noqa: BLE001
                fails.append(f"{name}: crashed with {e!r}")
                continue
            if rc != 1 or want not in buf.getvalue() or "BUILD: FAIL" not in buf.getvalue():
                fails.append(f"{name}: rc {rc}, output {buf.getvalue()!r}")
    for f in fails:
        print("SELFTEST FAIL:", f)
    print("wait_build selftest:", "PASS" if not fails else "FAIL (%d)" % len(fails))
    return 1 if fails else 0


def main(argv: list[str]) -> int:
    if argv == ["--selftest"]:
        return selftest()
    parser = argparse.ArgumentParser(description="Block until this tree's build finishes.")
    parser.add_argument("--tree", type=Path, default=REPO_ROOT,
                        help="the checkout whose build to wait for (default: this one)")
    parser.add_argument("--start-timeout", type=float, default=30.0,
                        help="seconds to wait for a detached build to write its status")
    parser.add_argument("--interval", type=float, default=2.0, help="poll interval, seconds")
    parser.add_argument("--timeout", type=float, default=None,
                        help="give up after this many seconds (the build is not killed)")
    args = parser.parse_args(argv)
    return wait(Path(args.tree).resolve(), args.start_timeout, args.interval, args.timeout)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
