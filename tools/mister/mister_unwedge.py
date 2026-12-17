#!/usr/bin/env python3
"""Clear a wedged scaler port on a MiSTer without a reboot or power cycle (tools/unwedge/README.md).

A wedged card's scaler port (HPS f2sdram port 0) stores every write burst D 16-byte beats out of
step: its write commands are owed D more data beats than were delivered. The state lives in the
HPS SDRAM controller, so core loads do not clear it. This tool loads the unwedge core
(tools/unwedge/build_unwedge.py), which drives that port on the HPS's command, and walks D to 0
with two moves measured on the card:

  - down: the core streams single-beat writes while the HPS pulses the port's command-port reset
    (fpgaportrst bit 8). A pulse drops queued commands whose data the port already took, so D
    falls by a few beats per pulse and can pass below 0;
  - up, exactly: with the port's write-data ports held in reset (fpgaportrst bits 4-5), each
    single-beat write leaves a command with no data, D + 1.

Each round measures D: the core writes a 16-beat burst of numbered beats at a fresh address and
the tool reads where they landed (/dev/mem, read-only map): beat b lands at address + b - D. When
D is 0 twice and a read on the port returns data, the tool loads --final (Menu by default) and
checks its scaler header (mister_load_loop.py's onset check).

  python3 tools/mister/mister_unwedge.py --host root@MiSTer --rbf .build/unwedge-core/output_files/unwedge.rbf --go

The only HPS register it writes is the SDRAM controller's fpgaportrst (0xFFC25080, values 0x3EFF,
0x3FCF and 0x3FFF; Main_MiSTer writes it on every core load) and it leaves it at 0x3FFF. Its
other writes are to the scaler's reserved DDR (0x20300000 mailbox, 0x20400000 test bursts). It
takes the card's zreg lock, copies the RBF under a zreg name and removes it in a finally.
Without --go it prints the plan and touches nothing.
"""
import argparse
import os
import random
import re
import struct
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "mister"))
from mister_load_loop import (Card, SCALER_BASE, dump_cmd, onset_script, onset_verdict,  # noqa: E402
                              parse_onset)
from mister_regress import LOCK, MENU, TAG, take_lock  # noqa: E402

PORTRST = 0xFFC25080          # Cyclone V HPS sdr.ctrlgrp fpgaportrst (Main_MiSTer fpga_io.cpp do_bridge)
PR_ALL = 0x3FFF               # every FPGA port out of reset (Main's value)
PR_CMD0 = 0x3EFF              # command port 0 (bit 8) held
PR_WDATA = 0x3FCF             # write-data ports 0-1 (bits 4-5) held
PR_VALUES = {PR_ALL, PR_CMD0, PR_WDATA}
MBOX = 0x20300000
STAT = 0x20300040
TBASE = 0x20400000            # test bursts: TBASE + addr * 16
BEAT_MAGIC = 0x554E5751
RBF_REMOTE = f"/media/fat/_Computer/{TAG}-unwedge.rbf"


def beats_at(dump, base, seq):
    """A dump starting at byte `base` -> {beat index: word address relative to TBASE} for the
    numbered beats of command `seq` (uwprobe.v op 1 layout)."""
    out = {}
    for o in range(0, len(dump) - 15, 16):
        w0, _, b, s = struct.unpack_from("<IIHH", dump, o)
        if w0 == BEAT_MAGIC and s == seq:
            out[b] = (base + o - TBASE) // 16
    return out


def shift_of(hits, addr, n=16):
    """Beat positions of an n-beat burst written at word `addr` -> D (beat b at addr + b - D), or
    None when no beat landed within n words of its burst."""
    votes = {}
    for b, pos in hits.items():
        if addr - n <= pos < addr + 2 * n:
            votes[b - (pos - addr)] = votes.get(b - (pos - addr), 0) + 1
    if not votes:
        return None
    return max(votes, key=lambda d: (votes[d], -abs(d)))


class Unwedge:
    def __init__(self, card, log, rounds=40):
        self.m, self.log, self.rounds = card, log, rounds
        self.seq = random.randrange(0x1000, 0xF000)
        self.addr = 0x1000
        self.portrst_writes = []

    def portrst(self, v):
        if v not in PR_VALUES:
            raise AssertionError(f"fpgaportrst {v:#x} is not one of the values this tool may write")
        self.portrst_writes.append(v)
        self.m.sh(f"devmem {PORTRST:#x} 32 {v:#x}", check=False)

    def op(self, op, bc, n, tmo, addr, wait=True):
        self.seq = (self.seq + 1) & 0xFFFF
        lo, hi = (n << 16) | tmo, (self.seq << 16) | (op << 8) | bc
        cmd = (f"devmem {MBOX + 8:#x} 32 {addr:#x}; devmem {MBOX + 12:#x} 32 0; "
               f"devmem {MBOX:#x} 32 {lo:#x}; devmem {MBOX + 4:#x} 32 {hi:#x}")
        if wait:
            cmd += "; " + self.wait_cmd()
        out = self.m.sh(cmd, check=False, timeout=120)
        return self.status(out) if wait else None

    def wait_cmd(self):
        return (f"i=0; while [ $i -lt 400 ]; do h=$(devmem {STAT + 4:#x} 32); "
                f"[ $(( (h >> 16) & 0xFFFF )) = {self.seq} ] && break; sleep 0.05; i=$((i+1)); done; "
                f"echo $(devmem {STAT:#x} 32) $(devmem {STAT + 4:#x} 32) $(devmem {STAT + 8:#x} 32) $(devmem {STAT + 12:#x} 32)")

    def status(self, text):
        w = [int(x, 16) for x in re.findall(r"0x[0-9A-Fa-f]+", text)]
        if len(w) < 4 or (w[1] >> 16) != self.seq:
            return None
        return {"acc": w[0] & 0xFFFF, "done": w[1] & 1, "tmo": (w[1] >> 1) & 1, "rdv": w[3] >> 16}

    def measure(self):
        """-> D, or None (no beat of the probe burst landed near it: |D| >= 16, or the port stalls)."""
        self.addr += 0x100
        st = self.op(1, 16, 16, 100, self.addr)
        lo = (TBASE + (self.addr - 0x40) * 16) & ~0xFFF      # mmap offsets are page-aligned
        dump = self.m.read_bytes(dump_cmd(lo, 0x2000))
        d = shift_of(beats_at(dump, lo, self.seq), self.addr)
        self.log(f"measure at word {self.addr:#x}: status {st}, D = {d}")
        return d

    def down(self, pulses):
        self.addr += 0x100
        self.op(3, 1, 0, 1200, self.addr, wait=False)
        time.sleep(0.3)
        for _ in range(pulses):
            self.portrst(PR_CMD0)
            self.portrst(PR_ALL)
            time.sleep(0.1)
        st = self.status(self.m.sh(self.wait_cmd(), check=False, timeout=120))
        self.log(f"down: {pulses} command-port pulses during a single-beat stream, status {st}")

    def up(self, n):
        self.addr += 0x100
        self.portrst(PR_WDATA)
        try:
            st = self.op(1, 1, n, 100, self.addr)
        finally:
            self.portrst(PR_ALL)
        self.log(f"up: {n} single-beat writes with the write-data ports held, status {st}")

    def run(self):
        zero = 0
        for r in range(self.rounds):
            d = self.measure()
            if d == 0:
                zero += 1
                if zero >= 2:
                    st = self.op(2, 1, 0, 100, self.addr)
                    self.log(f"D = 0 twice; read on the port: {st}")
                    if st and st["rdv"] == 1:
                        return True
                continue
            zero = 0
            if d is None:
                self.down(4)
            elif d > 0:
                self.down(1 if d < 8 else 2)
            else:
                self.up(-d)
        return False


def header_state(m):
    sc = ("up() { cut -d' ' -f1 /proc/uptime; }; s=$(up); echo \"load $s\"; e=$(awk -v s=$s 'BEGIN{print s+1.2}'); "
          "while n=$(up); awk -v n=$n -v e=$e 'BEGIN{exit !(n<=e)}'; do echo \"$n "
          + " ".join(f"$(devmem {SCALER_BASE + 4 * i:#x} 32)" for i in range(4)) + "\"; done")
    return onset_verdict(parse_onset(m.sh(sc, check=False)), tail=1.2)


def selftest():
    fails = 0

    def check(c, what):
        nonlocal fails
        print(("ok   " if c else "FAIL ") + what)
        fails += not c

    def beat(seq, b):
        return struct.pack("<IIHHI", BEAT_MAGIC, 0xBEEF0000 | b, b, seq, 0x0F1E2D3C)

    for dd in (0, 3, 13, -6):
        lo, addr = TBASE + 0x40 * 16, 0x80
        buf = bytearray(0x1000)
        for b in range(16):
            pos = addr + b - dd
            if addr - 0x40 <= pos < addr - 0x40 + 0x100:
                o = (pos - (addr - 0x40)) * 16
                buf[o:o + 16] = beat(77, b)
        h = beats_at(bytes(buf), TBASE + (addr - 0x40) * 16, 77)
        check(shift_of(h, addr) == dd, f"measure: a 16-beat burst written D={dd} out of step reads back D={dd}")
    check(shift_of({}, 0x80) is None and shift_of({0: 0x900}, 0x80) is None,
          "measure: no beat near the burst is no measurement, not 0")

    class FakePort(Card):
        """A card whose scaler port owes `d` beats, moved by the tool's two moves."""
        def __init__(self, d):
            super().__init__("nowhere", "x", dry=True)
            self.d, self.pr, self.pending, self.st, self.addr = d, PR_ALL, None, "", 0
            self.rng = random.Random(5)
            self.regs = []

        def sh(self, cmd, check=True, timeout=600):
            self.plan.append(("ssh", cmd))
            for a, v in re.findall(r"devmem (0x[0-9a-fA-F]+) 32 (0x[0-9a-fA-F]+)", cmd):
                a, v = int(a, 16), int(v, 16)
                if a == PORTRST:
                    self.pr = v
                    if v == PR_CMD0 and self.pending == 3:
                        self.d -= self.rng.randint(0, 5)
                elif not MBOX <= a < MBOX + 16:
                    self.regs.append(a)
                if a == MBOX + 8:
                    self.addr = v
                if a == MBOX + 4:
                    seq, op, bc = v >> 16, (v >> 8) & 0xFF, v & 0xFF
                    self.pending, self.seq = op, seq
                    n = self.n
                    if op == 1 and self.pr == PR_WDATA:
                        self.d += n
                    self.st = f"{n:#x} {(seq << 16) | 1:#x} 0x0 {(1 if op == 2 and self.d == 0 else 0) << 16:#x}"
                if a == MBOX:
                    self.n = v >> 16
            if "devmem 0x20300044 32" in cmd:
                return self.st
            return ""

        def read_bytes(self, cmd, timeout=120):
            lo = int(re.search(r"offset=(\d+)", cmd).group(1))
            buf = bytearray(0x2000)
            addr = self.addr
            if abs(self.d) < 16:
                for b in range(16):
                    o = TBASE + (addr + b - self.d) * 16 - lo
                    if 0 <= o < len(buf):
                        buf[o:o + 16] = beat(self.seq, b)
            return bytes(buf)

    real_sleep = time.sleep
    time.sleep = lambda s: None
    try:
        for start in (3, 13, 40, -6):
            fp = FakePort(start)
            uw = Unwedge(fp, lambda s: None, rounds=80)
            ok = uw.run()
            check(ok and fp.d == 0, f"run: a port owing {start} beats is walked to 0 ({fp.d})")
            check(not fp.regs and set(uw.portrst_writes) <= PR_VALUES and uw.portrst_writes[-1:] in ([], [PR_ALL]),
                  f"run: only fpgaportrst is written, with Main's values, and left at 0x3FFF ({fp.regs})")
    finally:
        time.sleep = real_sleep
    try:
        Unwedge(FakePort(0), lambda s: None).portrst(0)
        check(False, "portrst: a value outside the three is refused")
    except AssertionError:
        check(True, "portrst: a value outside the three is refused")
    check(TAG in RBF_REMOTE, "names: the core is copied under a zreg name")
    print("SELFTEST", "PASS" if not fails else f"FAIL ({fails})")
    return 1 if fails else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--host", default=os.environ.get("MISTER_HOST", "root@MiSTer"))
    ap.add_argument("--password", default=os.environ.get("MISTER_PASS", "1"))
    ap.add_argument("--rbf", type=Path, default=ROOT / ".build/unwedge-core/output_files/unwedge.rbf")
    ap.add_argument("--final", default=MENU, help="core or MGL loaded afterwards and checked (default Menu)")
    ap.add_argument("--rounds", type=int, default=40)
    ap.add_argument("--go", action="store_true")
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    if not a.rbf.is_file():
        ap.error(f"no unwedge core at {a.rbf} (tools/unwedge/build_unwedge.py builds it)")
    if not a.go:
        print(f"plan for {a.host}: copy {a.rbf} to {RBF_REMOTE}, load it, walk the scaler port to D = 0 "
              f"(at most {a.rounds} rounds), load {a.final} and check its scaler header; dry run (add --go)")
        return 0

    def log(msg):
        print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)

    m = Card(a.host, a.password, dry=False)
    held = take_lock(m, 0, log)
    if not held.startswith("got"):
        raise SystemExit(f"the MiSTer is locked by another run ({held}); not touching it")
    uw = Unwedge(m, log, a.rounds)
    ok = False
    try:
        log(f"scaler header before: {header_state(m)}")
        m.put(a.rbf, RBF_REMOTE)
        m.sh(f"echo 'load_core {RBF_REMOTE}' > /dev/MiSTer_cmd")
        time.sleep(7)
        ok = uw.run()
        log("the port is in step" if ok else f"the port is still out of step after {a.rounds} rounds")
    finally:
        uw.portrst(PR_ALL)
        t = m.sh(onset_script(a.final, 8), check=False, timeout=90)
        v = onset_verdict(parse_onset(t))
        log(f"{a.final}: onset {v[0]} ({v[1]})")
        m.sh(f"rm -f {RBF_REMOTE}; rm -rf {LOCK}", check=False)
    return 0 if ok and v[0] == "ok" else 1


if __name__ == "__main__":
    sys.exit(main())
