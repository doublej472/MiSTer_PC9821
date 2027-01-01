#!/usr/bin/env bash
# End to end: the debug instruments' RTL bytes through tools/debug/decode_dbglog.py.
#   bash tests/pc9821/run_dbglog_e2e.sh        prints DBGLOG E2E: PASS
set -euo pipefail
cd "$(dirname "$0")/../.."
DOCS_ROOT="${PC9821_DOCS:-../PC9821_docs}"
if [ ! -f "$DOCS_ROOT/tools/debug/decode_dbglog.py" ]; then
  echo "DBGLOG E2E: SKIP - decode_dbglog.py not found under $DOCS_ROOT/tools/debug (set PC9821_DOCS)"
  exit 2
fi
OUT=.build/dbglog-e2e
rm -rf "$OUT"; mkdir -p "$OUT"
python3 tools/bench.py dbg_cpu >"$OUT/bench-cpu.log" 2>&1 || { tail -20 "$OUT/bench-cpu.log"; exit 1; }
python3 tools/bench.py dbg_system >"$OUT/bench-system.log" 2>&1 || { tail -20 "$OUT/bench-system.log"; exit 1; }
tests/pc9821/build/bench-dbg_cpu/obj/Vtb_pc9821_dbg_cpu "+DBGLOG_OUT=$OUT/cpu" >/dev/null
tests/pc9821/build/bench-dbg_system/obj/Vtb_pc9821_dbg_system "+DBGLOG_OUT=$OUT/system.bin" >/dev/null
python3 - "$OUT" <<'PY'
import collections, os, pathlib, sys
docs_root = pathlib.Path(os.environ.get("PC9821_DOCS", "../PC9821_docs"))
debug_dir = docs_root / "tools/debug"
if not (debug_dir / "decode_dbglog.py").is_file():
    print(f"DBGLOG E2E: SKIP - decode_dbglog.py not found under {debug_dir} (set PC9821_DOCS)")
    sys.exit(2)
sys.path.insert(0, str(debug_dir))
import decode_dbglog as d
out = sys.argv[1]
bad = 0

def load(name):
    return d.parse(open(f"{out}/{name}", "rb").read())

def count(cap):
    return collections.Counter(r.type for r in cap.recs)

def need(label, ok):
    global bad
    if not ok:
        print("FAIL:", label)
        bad += 1

a = load("cpu.0")
c = count(a)
# the capture ends wherever the bench stopped, so one partial record may remain at its tail
need(f"cpu.0: {a.skipped} byte(s) outside records (a partial tail is at most 33)", a.skipped <= 33)
need("cpu.0: 16 trace entries and one trigger", c[0x43] == 16 and c[0x44] == 1)
ent, trg = d.trace_of(a)
need("cpu.0: the trigger is stage 2 at 0x3D950", trg and trg["stage"] == 2 and trg["addr"] == 0x3D950 and trg["data"] == 0xDEADBEEF)
need("cpu.0: trace entries are consecutive instructions", all(ent[i + 1]["eip"] == ent[i]["eip"] + 1 for i in range(len(ent) - 1)))
need("cpu.0: snoop writes and read beats present", c[0x30] > 0 and c[0x31] > 0)
need("cpu.0: a collision LOST record", c[0x32] == 1)
need("cpu.0: samples present", c[0x20] > 50)
import contextlib, io, re
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    mism = d.cmd_snoop_check(a, [], 1000)
flagged = sorted({int(m, 16) for m in re.findall(r"^MISMATCH .*? read ([0-9A-F]{8})=", buf.getvalue(), re.M)})
want = [0x2FA10, 0x2FA14, 0x2FA20, 0x2FA24, 0x2FA40, 0x2FA50, 0x2FBFC]
need(f"cpu.0: the snoop replay flags {mism} read beat(s) at {[f'{x:05X}' for x in flagged]}, "
     f"want the 7 at written dwords {[f'{x:05X}' for x in want]}", mism == 7 and flagged == want)
dd = load("cpu.3")
cd = count(dd)
need("cpu.3: events delivered and LOST records, samples after skips", cd[0x30] > 0 and cd[0x32] > 0 and cd[0x21] > 0)
need("cpu.3: LOST totals plus delivered events = the 3972 events driven (900 writes and 72 read beats while stalled, 3000 writes while draining)",
     sum(r.f["lost"] for r in dd.recs if r.type == 0x32) + cd[0x30] + cd[0x31] == 3972)
s = load("system.bin")
cs = count(s)
need(f"system: {s.skipped} byte(s) outside records", s.skipped <= 33)
need("system: ALIVE, samples, one OUT 0xA4 = 01",
     cs[0x1F] >= 1 and cs[0x20] + cs[0x21] >= 4 and
     sum(1 for r in s.recs if r.type == 0x16 and r.f["port"] == 0xA4 and r.f["val"] == 1) == 1)
need("system: the floppy log's ALIVE and one FDC write 0x92 = 03 (decoded as a SPECIFY byte)",
     cs[0x5F] >= 1 and sum(1 for r in s.recs if r.type == 0x50 and r.f["a"] == 3) == 1 and
     any("WR 92 <- 03" in d.fdc_line(r) for r in s.recs if r.type == 0x50))
_, strg = d.trace_of(s)
need("system: 2^DBG_TRACE_AW = 64 trace entries and the I/O trigger's record decodes as OUT 0x92 = 03, match 1",
     cs[0x43] == 64 and strg is not None and strg["tag"] == 4 and strg["last"] == 0 and
     "OUT port=0092 val=03 match #1" in d.trigger_text(strg))
print("DBGLOG E2E:", "FAIL" if bad else "PASS (RTL bytes -> decode_dbglog.py)")
sys.exit(1 if bad else 0)
PY
