#!/usr/bin/env python3
"""The GDC and EGC conformance suites as Linux rows: run them on the Xe10, on the core, and compare.

    XE10_SSH=<user@machine> python3 tools/xe10/xe10conf.py           every row file on the Xe10, in order
    python3 tools/xe10/xe10conf.py --core                           the same row files on the core (simulation)
    python3 tools/xe10/xe10conf.py --diff                           the Xe10 against the core, case by case
    python3 tools/xe10/xe10conf.py --vs-csv core|xe10               a side against the DOS suite's own CSVs
    python3 tools/xe10/xe10conf.py --list                           cases ported and skipped, per row file

A row file whose Xe10 capture is already complete (its last run line END, its rows_sha the row file's) is not run
again unless --force. A machine that stops answering ends that row file's session; the capture is still written,
and the next run starts that row file again from its beginning: name a case that stops the machine in --skip.
Xe10 captures go to docs/probes/LNX-XE10-<ROW>.TXT, the core's to .build/xe10/core/, reports to .build/xe10/diff/.

A case compares as equal when every value it read matches: dumped bytes, word loads, the bytes read at 0xA2 (CSRR
and RDAT data) and whether it timed out. Status reads, poll counts and the 0x9A0/0x9A8 reads are not compared.
"""

import argparse
import hashlib
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "rows"))
import xe10run  # noqa: E402
import xe10core  # noqa: E402

REPO = xe10run.REPO
ROWS = ["conf_gdccurs", "conf_gdcaddr", "conf_gdcquirk", "conf_gdcstate", "conf_gdcwdat", "conf_gdcwg",
        "conf_gdcrop", "conf_gdcgchr", "conf_gdpit", "conf_gdcdraw", "conf_gdcrdat", "conf_gdcrdx", "conf_egc"]
CSV_OF = {"CONF_GDCCURS": ["GDCCURS"], "CONF_GDCADDR": ["GDCADDR"], "CONF_GDCQUIRK": ["GDCQUIRK"],
          "CONF_GDCSTATE": ["GDCSTATE"], "CONF_GDCWDAT": ["GDCWDAT"], "CONF_GDCWG": ["GDCWG"],
          "CONF_GDCROP": ["GDCROP"], "CONF_GDCGCHR": ["GDCGCHR"], "CONF_GDCDRAW": ["GDCDRAW"],
          "CONF_GDPIT": ["GDPIT0", "GDPIT1", "GDPIT2", "GDPIT3"]}
WIN = {0xE0000: 0, 0xA8000: 1, 0xB0000: 2, 0xB8000: 3}   # window -> GDC plane (E, B, R, G)
PLANE = "EBRG"


def path_of(name):
    return os.path.join(HERE, "rows", name + ".py")


def xe10_capture(row):
    return os.path.join(REPO, "docs", "probes", f"LNX-XE10-{row}.TXT")


def core_capture(row):
    return os.path.join(REPO, ".build", "xe10", "core", f"LNX-CORE-{row}.TXT")


def complete(cap, rows_path):
    if not os.path.exists(cap):
        return False
    with open(cap) as f:
        text = f.read()
    with open(rows_path, "rb") as f:
        sha = hashlib.sha256(f.read()).hexdigest()[:16]
    run = text.split("BEGIN:RUN", 1)[-1].strip().splitlines()
    return f"rows_sha={sha}" in text.splitlines()[0] and len(run) >= 2 and run[-2] == "END"


# ---- reading a capture into cases ----

def cases(path):
    """{case: {step: (op line, [values] or None)}, ...} plus the TIMEOUT / SKIP marks, and the case order."""
    steps, outs = xe10core.parse_capture(path)
    out, order, cur = {}, [], None
    for i, s in enumerate(steps, 1):
        op = s.split(" ", 1)[0]
        if op == "case":
            cur = s.split(" ", 1)[1]
            order.append(cur)
            o = outs.get(i, [])
            out[cur] = {"_ran": i in outs, "_skip": any(x.startswith("SKIP") for x in o), "_timeout": False}
            continue
        if op == "endcase":
            cur = None
            continue
        if cur is None or i not in outs:
            continue
        o = outs[i]
        if any(x.startswith("TIMEOUT") for x in o) and op == "wait":
            out[cur]["_timeout"] = True
        a = s.split(" ")
        if op in ("dump", "peek", "peekw", "movsw", "drain") or (op == "inb" and int(a[1], 0) == 0xA2):
            out[cur][i] = (s, xe10core.values(s, o))
    return out, order


def diff_case(a, b):
    why = []
    for k in ("_skip", "_timeout"):
        if a.get(k) != b.get(k):
            why.append(f"{k[1:]} {a.get(k)}/{b.get(k)}")
    for i in sorted(k for k in set(a) | set(b) if isinstance(k, int)):
        va, vb = a.get(i, (None, None)), b.get(i, (None, None))
        if va[1] != vb[1]:
            s = va[0] or vb[0]
            fa = " ".join(f"{v:02x}" for v in va[1]) if va[1] else "-"
            fb = " ".join(f"{v:02x}" for v in vb[1]) if vb[1] else "-"
            why.append(f"step {i} {s}: xe10 [{fa}] core [{fb}]")
    return why


def do_diff(names):
    os.makedirs(os.path.join(REPO, ".build", "xe10", "diff"), exist_ok=True)
    total = [0, 0, 0]
    for name in names:
        row = name.upper()
        xa, ca = xe10_capture(row), core_capture(row)
        if not (os.path.exists(xa) and os.path.exists(ca)):
            print(f"{row:16s} missing {'Xe10' if not os.path.exists(xa) else 'core'} capture")
            continue
        x, order = cases(xa)
        c, _ = cases(ca)
        same, bad, notrun, lines = 0, 0, 0, []
        for name_ in order:
            if not x[name_]["_ran"]:
                notrun += 1
                continue
            why = diff_case(x[name_], c.get(name_, {}))
            if why:
                bad += 1
                lines.append(f"{name_}\n  " + "\n  ".join(why))
            else:
                same += 1
        rep = os.path.join(REPO, ".build", "xe10", "diff", f"{row}.txt")
        with open(rep, "w") as f:
            f.write("\n".join(lines) + "\n")
        print(f"{row:16s} equal {same:5d}  differ {bad:5d}  not run on the Xe10 {notrun:5d}  "
              f"({os.path.relpath(rep, REPO)})")
        total = [total[0] + same, total[1] + bad, total[2] + notrun]
    print(f"{'total':16s} equal {total[0]:5d}  differ {total[1]:5d}  not run on the Xe10 {total[2]:5d}")


# ---- against the DOS suite's CSVs (GDC rows: the listed words and the CURD bytes) ----

def csv_rows(group):
    import gdcconf
    return {r["case"]: r for r in gdcconf.rows(group + ".CSV")}


def do_vs_csv(names, side):
    import gdcconf
    gdv = gdcconf.gdv
    os.makedirs(os.path.join(REPO, ".build", "xe10", "diff"), exist_ok=True)
    for name in names:
        row = name.upper()
        if row not in CSV_OF:
            continue
        cap = xe10_capture(row) if side == "xe10" else core_capture(row)
        if not os.path.exists(cap):
            print(f"{row:16s} no {side} capture")
            continue
        ref = {}
        for g in CSV_OF[row]:
            ref.update(csv_rows(g))
        got, order = cases(cap)
        ok = bad = 0
        lines = []
        for case in order:
            r, g = ref.get(case), got[case]
            if r is None or not g["_ran"] or g["_skip"]:
                continue
            words, csrr = {}, []
            for i, v in sorted((k, v) for k, v in g.items() if isinstance(k, int)):
                s, vals = v
                if s.startswith("dump") and vals:
                    a = int(s.split()[1], 0)
                    base = max(b for b in WIN if b <= a)
                    for k in range(0, len(vals) - 1, 2):
                        words[(WIN[base], (a - base + k) // 2)] = vals[k] | (vals[k + 1] << 8)
                elif s.startswith("inb 0xA2") and vals:
                    csrr.append(vals[0])
            why = []
            if "changes" in r and ":" in r["changes"]:
                _, ch, _ = gdv.parse_changes(r["changes"])
                for p, w, _, new in ch[:gdv.MAXCH]:
                    if (p, w) in words and words[(p, w)] != new:
                        why.append(f"{PLANE[p]}:{w:04X} {words[(p, w)]:04X} want {new:04X}")
            cur = r.get("curd") or r.get("raw_curd") or "-"
            if re.match(r"[0-9A-F]{2}(-[0-9A-F]{2}){4}", cur) and len(csrr) >= 5:
                want = [int(t, 16) for t in cur.split("/")[0].split("-")]
                if csrr[-5:] != want:
                    why.append("CURD " + "-".join(f"{v:02X}" for v in csrr[-5:]) + f" want {cur.split('/')[0]}")
            if g["_timeout"]:
                why.append("TIMEOUT")
            if why:
                bad += 1
                lines.append(f"{case} ({r.get('outcome', '')})\n  " + "\n  ".join(why))
            else:
                ok += 1
        rep = os.path.join(REPO, ".build", "xe10", "diff", f"{row}.{side}-vs-csv.txt")
        with open(rep, "w") as f:
            f.write("\n".join(lines) + "\n")
        print(f"{row:16s} {side} agrees with the CSV {ok:5d}  differs {bad:5d}  ({os.path.relpath(rep, REPO)})")


def do_list(names):
    import gdcconf
    import egcconf
    for name in names:
        row = name.upper()
        steps = xe10run.load_steps(path_of(name), row)
        n = sum(1 for s in steps if s.startswith("case "))
        print(f"{row:16s} cases {n:5d}")
    egcconf.suite()
    print("\nskipped (GDC):")
    for g, items in gdcconf.SKIPPED.items():
        for case, why in items:
            print(f"  {g:10s} {case}: {why}")
    for g, why in gdcconf.NOT_PORTED.items():
        print(f"  {g:10s} (whole group): {why}")
    print(f"\nskipped (EGC): {len(egcconf.SKIPPED)} cases: {egcconf.SKIPPED[0][1]}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("only", nargs="*", help="row files to use (default all), e.g. conf_gdcdraw")
    ap.add_argument("--core", action="store_true", help="run on the core in simulation")
    ap.add_argument("--diff", action="store_true", help="compare the Xe10's captures with the core's")
    ap.add_argument("--vs-csv", choices=("xe10", "core"), help="compare a side with the DOS suite's CSVs")
    ap.add_argument("--list", action="store_true", help="cases per row file and every skipped case")
    ap.add_argument("--force", action="store_true", help="run a row file again even if its capture is complete")
    ap.add_argument("--skip", default="", help="comma-separated case names to leave out")
    ap.add_argument("--poll-time", type=int, default=0, metavar="US", help="passed to xe10run.py (one-process polls)")
    args = ap.parse_args()
    names = args.only or ROWS
    for n in names:
        if n not in ROWS:
            sys.exit(f"unknown row file {n}; one of {', '.join(ROWS)}")
    skip = {s for s in args.skip.split(",") if s}
    if args.list:
        return do_list(names)
    if args.diff:
        return do_diff(names)
    if args.vs_csv:
        return do_vs_csv(names, args.vs_csv)
    if args.core:
        exe = xe10core.bench_exe()
        for n in names:
            print(xe10core.run_core(path_of(n), n.upper(), skip, exe=exe), flush=True)
        return 0
    if not os.environ.get("XE10_SSH"):
        sys.exit("set XE10_SSH to the machine's SSH destination (and XE10_SSH_OPTS, see docs/dev/xe10-linux.md)")
    failed = []
    for n in names:
        cap = xe10_capture(n.upper())
        if not args.force and complete(cap, path_of(n)):
            print(f"{n}: complete, not run again ({os.path.relpath(cap, REPO)})")
            continue
        print(f"{n}: running", flush=True)
        argv = [sys.executable, os.path.join(HERE, "xe10run.py"), path_of(n), "--progress"]
        if skip:
            argv += ["--skip", ",".join(sorted(skip))]
        if args.poll_time:
            argv += ["--poll-time", str(args.poll_time)]
        if subprocess.run(argv).returncode != 0:
            failed.append(n)
    if failed:
        print(f"incomplete: {', '.join(failed)}; run the same command again to retry them")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
