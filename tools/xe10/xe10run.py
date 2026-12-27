#!/usr/bin/env python3
"""Run one probe row on the reference Xe10 under Linux, over one SSH call, and write its capture.

A row file is a list of steps, one per line (`.rows`), or a Python file whose `STEPS` is that list of lines
(`.py`, executed with `ROW` set to the row name and its folder on the import path). The runner turns the steps into
one shell script and runs it in a single SSH session, so the steps run back to back, and writes
`LNX-XE10-<ROW>.TXT`: the steps, then every step with what it printed. The machine needs `pio` (port I/O through
iopl(3), memory through /dev/mem, byte accesses) and BusyBox `devmem` (one 16-bit access per call).

Steps (numbers in C syntax):
    title TEXT            one line naming what the row measures (header only)
    echo TEXT             a marker in the run output
    outb PORT VAL         byte OUT          outw PORT VAL   word OUT (one 16-bit OUT)
    inb PORT              byte IN           inw PORT        word IN
    poke ADDR B...        byte stores at ADDR, ADDR+1, ...
    fill ADDR LEN B...    LEN bytes of the repeated pattern B..., byte stores
    pokew ADDR W...       word stores at ADDR, ADDR+2, ... (one 16-bit store each)
    peekw ADDR            one 16-bit load
    movsw SRC DST         a word load at SRC, then a word store of that value at DST
    peek ADDR [N]         byte loads, printed as hex rows
    dump ADDR LEN         the same as peek, for a region
    poll PORT MASK VAL [MAX]  IN PORT until (v & MASK) == VAL, at most MAX times; prints the count and v
    drain SPORT MASK DPORT MAX  while (IN SPORT & MASK) != 0, IN DPORT and print it, at most MAX times
    ifbit PORT MASK VAL STEP    run STEP (an outb or outw) only when (IN PORT & MASK) == VAL
    save NAME PORT        IN PORT, printed and kept under NAME (lower-case letters and digits)
    ifsave NAME MASK VAL STEP   run STEP (an outb or outw) only when (the value saved as NAME & MASK) == VAL
    grab NAME             the host saves one frame of the capture input as NAME.png (qualitative only)

Cases, timeouts and recovery:
    case NAME             starts a case: the steps up to the next `case` or `endcase` run as one unit. Inside a
                          case only the steps that print are marked in the output (`R`), with the case itself.
    endcase               ends the current case
    wait PORT MASK VAL MAX  (in a case) a poll; on a timeout it prints TIMEOUT, runs the recovery and abandons the
                          rest of the case
    recover STEP          appends STEP to the recovery sequence (wherever it appears)
    check PORT MASK VAL MAX (in the recovery) a poll; on a timeout it prints DEAD and every later case is skipped

Memory steps are refused outside the windows 0xA0000-0xA4FFF, 0xA8000-0xBFFFF, 0xD8000-0xD9FFF (the IDE BIOS
window, docs/probes/LNX-XE10-D8RAM.TXT) and 0xE0000-0xE7FFF.

A `pio` (or `devmem`) that fails prints `O PIOFAIL <op> <args> rc=N` in place of its value, and the run goes on: a
read that failed is never taken as a value. --poll-time US runs every poll, wait and check in one process
(`pio poll`), bounded by MAX x US microseconds instead of MAX reads; the session falls back to one `pio inb` per
read when the machine's pio has no `poll`, and the capture's `I poll=` line says which ran.

The capture starts with `I prov`: the machine's kernel, uptime and how the boot began (`xe10boot prov` from
dosboot, when the image has it). A run that did not end with END never replaces a complete capture: it is written
to LNX-XE10-<ROW>-INCOMPLETE.TXT instead.

The script goes to the machine in chunks of at most --chunk bytes, each read by a small loop that asks for the next
(`@@NEXT`), so no argument passes the kernel's 128 KiB limit on one argument string and `grab` acknowledgements share
stdin with the chunks. The capture is written when the session ends, however it ends; an incomplete run says so.

Environment:
    XE10_SSH        the SSH destination of the machine (required unless --dry-run or --local)
    XE10_SSH_OPTS   extra ssh options, for example a ControlMaster/ControlPath/ControlPersist set (a new login
                    costs seconds on a 486) and ServerAliveInterval/ServerAliveCountMax (a hung machine then ends
                    the session instead of holding it open)
    XE10_GRAB_CMD   a shell command that saves one frame to the path in {out}; needed only by `grab`
"""

import argparse
import datetime
import hashlib
import os
import re
import shlex
import subprocess
import sys

VERSION = 3
WINDOWS = ((0xA0000, 0xA5000), (0xA8000, 0xC0000), (0xD8000, 0xDA000), (0xE0000, 0xE8000))
REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
CHUNK = 60000

PRELUDE = r"""
S() { echo "R $1 $2"; }
pf() { echo "O PIOFAIL $* rc=$_rc"; }
rd() { _v=$(pio "$@" 2>/dev/null) && [ -n "$_v" ] && return 0; _rc=$?; pf "$@"; return 1; }
ob() { pio outb "$1" "$2" 2>/dev/null || { _rc=$?; pf outb "$@"; }; }
ow() { pio outw "$1" "$2" 2>/dev/null || { _rc=$?; pf outw "$@"; }; }
ib() { rd inb "$1" && echo "O $_v"; }
iw() { rd inw "$1" && echo "O $_v"; }
pk() { pio poke "$@" 2>/dev/null || { _rc=$?; pf poke "$1"; }; }
pw() { devmem "$1" 16 "$2" 2>/dev/null || { _rc=$?; pf devmem "$1" 16 "$2"; }; }
rw() { _v=$(devmem "$1" 16 2>/dev/null) && [ -n "$_v" ] && { echo "O $_v"; return 0; }; _rc=$?; pf devmem "$1" 16; }
mv16() { _v=$(devmem "$1" 16 2>/dev/null) && [ -n "$_v" ] || { _rc=$?; pf devmem "$1" 16; return 1; }
         pw "$2" "$_v"; echo "O $_v"; }
pe() { _o=$(pio peek "$1" "$2" 2>/dev/null) || { _rc=$?; pf peek "$1" "$2"; return 1; }; echo "$_o" | sed 's/^/O /'; }
po() { if [ -n "$_pp" ]; then
         _o=$(pio poll "$1" "$2" "$3" $(($4 * _ppu)) 2>/dev/null); _rc=$?
         case $_rc in 0) echo "O $_o"; return 0 ;; 3) echo "O $_o"; return 1 ;; esac
         pf poll "$1"; return 1
       fi
       _n=0; while [ "$_n" -lt "$4" ]; do rd inb "$1" || return 1; _n=$((_n + 1));
       [ $((_v & $2)) -eq $(($3)) ] && { echo "O n=$_n v=$_v"; return 0; }; done; echo "O TIMEOUT n=$_n v=$_v"; return 1; }
dr() { _n=0; while [ "$_n" -lt "$4" ]; do rd inb "$1" || return 1; [ $((_v & $2)) -eq 0 ] && break;
       ib "$3" || return 1; _n=$((_n + 1)); done; echo "O drain n=$_n"; }
ifb() { rd inb "$1" || return 1; [ $((_v & $2)) -eq $(($3)) ] || return 0; shift 3; "$@"; }
sv() { rd inb "$2" || return 1; eval "_s_$1=\$_v"; echo "O $_v"; }
ifs() { eval "_v=\${_s_$1:-0}"; [ $((_v & $2)) -eq $(($3)) ] || return 0; shift 3; "$@"; }
wt() { po "$@" && return 0; echo "O RECOVER"; rcv; return 1; }
ck() { po "$@" && return 0; echo "O DEAD"; _dead=1; return 1; }
gr() { echo "@@GRAB $1"; read -r _ack; echo "O grab=$1 $_ack"; }
_dead=
"""

# The loop the session runs: it asks for each chunk, reads exactly its length and runs it in the same shell.
BOOT = ('while :; do echo @@NEXT; read -r _l || exit 3; [ "$_l" -gt 0 ] || break; '
        'eval "$(dd bs=1 count=$_l 2>/dev/null)"; done')

PRINTS = {"save", "echo", "inb", "inw", "peekw", "movsw", "peek", "dump", "poll", "drain", "wait", "grab"}


def num(tok, line):
    try:
        return int(tok, 0)
    except ValueError:
        sys.exit(f"bad number '{tok}' in: {line}")


def check_mem(addr, length, line):
    for lo, hi in WINDOWS:
        if lo <= addr and addr + length <= hi:
            return
    sys.exit(f"refused: 0x{addr:X}+{length} is outside the VRAM windows: {line}")


def load_steps(path, row):
    if path.endswith(".py"):
        env = {"ROW": row, "__file__": path}
        sys.path.insert(0, os.path.dirname(os.path.abspath(path)))
        with open(path) as f:
            exec(compile(f.read(), path, "exec"), env)
        lines = list(env["STEPS"])
    else:
        with open(path) as f:
            lines = f.read().splitlines()
    out = []
    for line in lines:
        line = line.strip()
        if line and not line.startswith("#"):
            out.append(re.sub(r"\s+", " ", line))
    return out


def pokes(addr, vals, chunk=1024):
    """Byte stores, at most `chunk` bytes per pio call."""
    return "; ".join(f"pk 0x{addr + i:X} " + " ".join(f"0x{v:02X}" for v in vals[i:i + chunk])
                     for i in range(0, len(vals), chunk))


def poll_args(a, line):
    port, mask, val = (num(t, line) for t in a[:3])
    mx = num(a[3], line) if len(a) == 4 else 1000
    return f"0x{port:X} 0x{mask:X} 0x{val:X} {mx}"


def compile_step(line):
    """Return the shell text for one step, or None for header-only steps."""
    op, *a = line.split(" ")
    if op in ("title", "echo", "case", "endcase"):
        return None
    if op in ("outb", "outw") and len(a) == 2:
        port, val = num(a[0], line), num(a[1], line)
        if port > 0xFFFF or val > (0xFF if op == "outb" else 0xFFFF):
            sys.exit(f"out of range: {line}")
        return f"{'ob' if op == 'outb' else 'ow'} 0x{port:X} 0x{val:X}"
    if op in ("inb", "inw") and len(a) == 1:
        return f"{'ib' if op == 'inb' else 'iw'} 0x{num(a[0], line):X}"
    if op == "poke" and len(a) >= 2:
        addr, vals = num(a[0], line), [num(t, line) for t in a[1:]]
        check_mem(addr, len(vals), line)
        if max(vals) > 0xFF:
            sys.exit(f"byte out of range: {line}")
        return pokes(addr, vals)
    if op == "fill" and len(a) >= 3:
        addr, n, pat = num(a[0], line), num(a[1], line), [num(t, line) for t in a[2:]]
        check_mem(addr, n, line)
        return pokes(addr, [pat[i % len(pat)] for i in range(n)])
    if op == "pokew" and len(a) >= 2:
        addr, vals = num(a[0], line), [num(t, line) for t in a[1:]]
        check_mem(addr, 2 * len(vals), line)
        if max(vals) > 0xFFFF:
            sys.exit(f"word out of range: {line}")
        return "; ".join(f"pw 0x{addr + 2 * i:X} 0x{v:04X}" for i, v in enumerate(vals))
    if op == "peekw" and len(a) == 1:
        addr = num(a[0], line)
        check_mem(addr, 2, line)
        return f"rw 0x{addr:X}"
    if op == "movsw" and len(a) == 2:
        src, dst = num(a[0], line), num(a[1], line)
        check_mem(src, 2, line)
        check_mem(dst, 2, line)
        return f"mv16 0x{src:X} 0x{dst:X}"
    if op in ("peek", "dump") and len(a) in (1, 2):
        addr = num(a[0], line)
        n = num(a[1], line) if len(a) == 2 else 16
        check_mem(addr, n, line)
        return f"pe 0x{addr:X} {n}"
    if op == "poll" and len(a) in (3, 4):
        return f"po {poll_args(a, line)}"
    if op == "wait" and len(a) == 4:
        return f"wt {poll_args(a, line)} || return"
    if op == "check" and len(a) == 4:
        return f"ck {poll_args(a, line)}"
    if op == "drain" and len(a) == 4:
        sp, mask, dp, mx = (num(t, line) for t in a)
        return f"dr 0x{sp:X} 0x{mask:X} 0x{dp:X} {mx}"
    if op == "ifbit" and len(a) >= 5:
        port, mask, val = (num(t, line) for t in a[:3])
        inner = " ".join(a[3:])
        if a[3] not in ("outb", "outw"):
            sys.exit(f"ifbit runs an outb or outw only: {line}")
        return f"ifb 0x{port:X} 0x{mask:X} 0x{val:X} {compile_step(inner)}"
    if op == "save" and len(a) == 2 and re.fullmatch(r"[a-z0-9]+", a[0]):
        return f"sv {a[0]} 0x{num(a[1], line):X}"
    if op == "ifsave" and len(a) >= 5 and re.fullmatch(r"[a-z0-9]+", a[0]):
        mask, val = num(a[1], line), num(a[2], line)
        if a[3] not in ("outb", "outw"):
            sys.exit(f"ifsave runs an outb or outw only: {line}")
        return f"ifs {a[0]} 0x{mask:X} 0x{val:X} {compile_step(' '.join(a[3:]))}"
    if op == "grab" and len(a) == 1 and re.fullmatch(r"[A-Za-z0-9_-]+", a[0]):
        return f"gr {a[0]}"
    sys.exit(f"bad step: {line}")


def structure(steps, skip=()):
    """Split the numbered steps into the recovery sequence and a list of units: ("top", [(i, line)]) for steps
    outside any case and ("case", name, [(i, line)]) for each case. Cases named in `skip` are kept as a marker."""
    recover, units, cur = [], [], None
    for i, line in enumerate(steps, 1):
        op = line.split(" ", 1)[0]
        if op == "recover":
            inner = line.split(" ", 1)[1]
            if inner.split(" ", 1)[0] in ("wait", "case", "endcase", "recover", "grab"):
                sys.exit(f"not allowed in the recovery: {line}")
            recover.append((i, inner))
            continue
        if op == "case":
            cur = ("case", line.split(" ", 1)[1], [(i, line)], line.split(" ", 1)[1] in skip)
            units.append(cur)
            continue
        if op == "endcase":
            cur = None
            continue
        if op == "wait" and cur is None:
            sys.exit(f"wait outside a case (use poll): {line}")
        if op == "check" and cur is not None:
            sys.exit(f"check belongs in the recovery: {line}")
        if cur is None:
            if not units or units[-1][0] != "top":
                units.append(("top", []))
            units[-1][1].append((i, line))
        else:
            cur[2].append((i, line))
    return recover, units


PROV = ('echo "I prov $(xe10boot prov 2>/dev/null || '
        'echo "kernel=$(uname -r) uptime_s=$(cut -d. -f1 /proc/uptime) boot=unknown")"')


def poll_setup(poll_us):
    """the session's poll mode: one process per poll (pio poll) when asked for and the machine's pio has it"""
    if not poll_us:
        return "_pp=; echo 'I poll=fork'"
    return (f"_ppu={int(poll_us)}; _pp=; pio poll 0x5F 0 0 1000 >/dev/null 2>&1 && _pp=1; "
            f"if [ -n \"$_pp\" ]; then echo 'I poll=pio us_per_max={int(poll_us)}'; "
            "else echo 'I poll=fork (pio has no poll)'; fi")


def build_statements(steps, skip=(), poll_us=0):
    """The script as a list of top-level shell statements (each a whole case, or one top-level step)."""
    recover, units = structure(steps, skip)
    names = [u[1] for u in units if u[0] == "case"]
    dup = {n for n in names if names.count(n) > 1}
    if dup:
        sys.exit(f"case names repeat: {sorted(dup)[:5]}")
    rcv = [compile_step(line) for _, line in recover]
    out = [PRELUDE.strip(), "rcv() {\n" + "\n".join([s for s in rcv if s] + [":"]) + "\n}", PROV,
           poll_setup(poll_us)]
    for u in units:
        if u[0] == "top":
            for i, line in u[1]:
                if line.startswith("title "):
                    continue
                sh = compile_step(line)
                out.append(f"S {i:03d} {shlex.quote(line)}" + (f"\n{sh}" if sh else ""))
            continue
        _, name, body, skipped = u
        i0 = body[0][0]
        head = f"S {i0:03d} {shlex.quote(body[0][1])}"
        if skipped:
            out.append(head + "\necho 'O SKIP --skip'")
            continue
        lines = []
        for i, line in body[1:]:
            sh = compile_step(line)
            op = line.split(" ", 1)[0]
            if op in PRINTS:
                lines.append(f"S {i:03d} {shlex.quote(line)}")
            if sh:
                lines.append(sh)
        out.append(head + "\n_c() {\n" + "\n".join(lines + [":"]) + "\n}\n"
                   "if [ -n \"$_dead\" ]; then echo 'O SKIP dead'; else _c; fi")
    out.append("echo END")
    return out


def build_script(steps, skip=(), poll_us=0):
    return "\n".join(build_statements(steps, skip, poll_us)) + "\n"


def chunks(statements, size=CHUNK):
    """Group whole statements into chunks of at most `size` bytes (a statement larger than that is its own)."""
    out, cur = [], ""
    for s in statements:
        if cur and len(cur) + len(s) + 1 > size:
            out.append(cur)
            cur = ""
        cur += s + "\n"
    if cur:
        out.append(cur)
    return out


def sha16(data):
    return hashlib.sha256(data).hexdigest()[:16]


def run(parts, argv, grab_cmd, grab_dir, progress=None):
    p = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         text=True, bufsize=1)
    out, sent = [], 0
    try:
        for line in p.stdout:
            line = line.rstrip("\n")
            if line == "@@NEXT":
                if sent < len(parts):
                    data = parts[sent]
                    p.stdin.write(f"{len(data.encode())}\n{data}")
                    sent += 1
                else:
                    p.stdin.write("0\n")
                p.stdin.flush()
                continue
            if line.startswith("@@GRAB "):
                name = line.split(" ", 1)[1]
                ack = "skipped"
                if grab_cmd:
                    os.makedirs(grab_dir, exist_ok=True)
                    png = os.path.join(grab_dir, name + ".png")
                    r = subprocess.run(grab_cmd.format(out=shlex.quote(png)), shell=True)
                    ack = "ok" if r.returncode == 0 and os.path.exists(png) else f"failed rc={r.returncode}"
                p.stdin.write(ack + "\n")
                p.stdin.flush()
                continue
            out.append(line)
            if progress and line.startswith("R ") and " case " in line:
                progress(line)
    except (KeyboardInterrupt, BrokenPipeError):
        out.append("I interrupted")
        p.kill()
    p.wait()
    return out, p.returncode


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("rows", help="row file (.rows or .py)")
    ap.add_argument("--row", help="row name (default: the file name's stem, upper case)")
    ap.add_argument("--out", default=os.path.join(REPO, "docs", "probes"), help="capture directory")
    ap.add_argument("--grab-dir", default=None, help="where grab frames go (default .build/xe10/<ROW>)")
    ap.add_argument("--dry-run", action="store_true", help="print the shell script and stop")
    ap.add_argument("--skip", default="", help="comma-separated case names to leave out (each prints SKIP)")
    ap.add_argument("--chunk", type=int, default=CHUNK, help="largest script chunk sent at once, in bytes")
    ap.add_argument("--local", metavar="SHELL",
                    help="run the session with this local shell instead of over SSH (a test with a stub pio)")
    ap.add_argument("--progress", action="store_true", help="print each case as it starts")
    ap.add_argument("--poll-time", type=int, default=0, metavar="US",
                    help="run poll/wait/check in one process (pio poll), bounded by MAX x US microseconds")
    ap.add_argument("--selftest", action="store_true", help="check the fence, PIOFAIL, the poll mode and the "
                    "incomplete guard with a stub pio in a local shell")
    if "--selftest" in sys.argv[1:]:
        return selftest()
    args = ap.parse_args()

    row = (args.row or os.path.splitext(os.path.basename(args.rows))[0]).upper()
    if not re.fullmatch(r"[A-Z0-9_]+", row):
        sys.exit(f"bad row name {row}")
    steps = load_steps(args.rows, row)
    skip = {s for s in args.skip.split(",") if s}
    statements = build_statements(steps, skip, args.poll_time)
    script = "\n".join(statements) + "\n"
    if args.dry_run:
        sys.stdout.write(script)
        return 0
    parts = chunks(statements, args.chunk)
    if args.local:
        argv = [*shlex.split(args.local), "-c", BOOT]
    else:
        dest = os.environ.get("XE10_SSH")
        if not dest:
            sys.exit("set XE10_SSH to the machine's SSH destination")
        opts = shlex.split(os.environ.get("XE10_SSH_OPTS", ""))
        argv = ["ssh", "-o", "BatchMode=yes", *opts, dest, "sh -c " + shlex.quote(BOOT)]
    grab_dir = args.grab_dir or os.path.join(REPO, ".build", "xe10", row)
    prog = (lambda line: print(line, file=sys.stderr, flush=True)) if args.progress else None
    out, rc = run(parts, argv, os.environ.get("XE10_GRAB_CMD"), grab_dir, prog)

    rel = os.path.relpath(os.path.abspath(args.rows), REPO)
    with open(args.rows, "rb") as f:
        rows_sha = sha16(f.read())
    with open(__file__, "rb") as f:
        runner_sha = sha16(f.read())
    title = next((s[6:] for s in steps if s.startswith("title ")), "-")
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ")
    text = [f"LNX-XE10 v{VERSION} row={row} rows={rel} rows_sha={rows_sha} runner_sha={runner_sha} "
            f"script_sha={sha16(script.encode())} date={now}",
            f"I title {title}"]
    if skip:
        text.append(f"I skip {','.join(sorted(skip))}")
    text.append(f"BEGIN:STEPS n={len(steps)}")
    text += [f"S {i:03d} {s}" for i, s in enumerate(steps, 1)]
    text.append("END:STEPS")
    text.append("BEGIN:RUN")
    text += out
    text.append(f"END:RUN rc={rc}")
    os.makedirs(args.out, exist_ok=True)
    bad = rc != 0 or not out or out[-1] != "END"
    path = capture_path(os.path.join(args.out, f"LNX-XE10-{row}.TXT"), not bad)
    with open(path, "w") as f:
        f.write("\n".join(text) + "\n")
    print(path)
    if bad:
        print(f"run incomplete: rc={rc}", file=sys.stderr)
    return 1 if bad else 0


def complete_capture(path):
    """a capture whose run ended with END and rc=0"""
    if not os.path.exists(path):
        return False
    with open(path) as f:
        lines = f.read().splitlines()
    return len(lines) >= 2 and lines[-1] == "END:RUN rc=0" and lines[-2] == "END"


def capture_path(path, complete):
    """where a run's capture goes: an incomplete run never replaces a complete capture"""
    if complete or not complete_capture(path):
        return path
    return path[:-4] + "-INCOMPLETE.TXT"


STUB_PIO = r"""#!/bin/sh
# a stand-in pio: port 0x66 fails, every other port reads 0x41; poll matches at once
case $1 in
inb|inw) [ "$2" = 0x66 ] && { echo "pio: stub failure" >&2; exit 1; }; echo 0x41 ;;
outb|outw) [ "$2" = 0x66 ] && exit 1; exit 0 ;;
poll) [ "$2" = 0x66 ] && exit 1; echo "n=1 v=0x41 us=3" ;;
peek) printf '%08x: 41 41\n' "$2" ;;
poke) exit 0 ;;
*) exit 2 ;;
esac
"""


def selftest():
    import tempfile
    bad = []

    def check(cond, what):
        print(("ok   " if cond else "FAIL ") + what)
        if not cond:
            bad.append(what)

    def refused(line):
        try:
            compile_step(line)
        except SystemExit:
            return True
        return False

    check(not refused("peek 0xD8000 16") and not refused("poke 0xD9FFF 0x00"), "fence: 0xD8000-0xD9FFF open")
    check(refused("peek 0xD7FF0 32") and refused("poke 0xDA000 0x00"), "fence: 0xD7FFF and 0xDA000 refused")
    steps = ["title selftest", "inb 0x60", "inb 0x66", "outb 0x66 0x01", "case C1", "wait 0x60 0x01 0x01 5",
             "inb 0x62", "endcase", "case C2", "wait 0x66 0x01 0x01 5", "inb 0x64", "endcase", "peek 0xD8000 2"]
    with tempfile.TemporaryDirectory() as d:
        pio = os.path.join(d, "pio")
        with open(pio, "w") as f:
            f.write(STUB_PIO)
        os.chmod(pio, 0o755)
        for poll_us in (0, 1000):
            parts = chunks(build_statements(steps, (), poll_us))
            env = dict(os.environ, PATH=d + os.pathsep + os.environ.get("PATH", ""))
            p = subprocess.Popen(["sh", "-c", BOOT], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True, env=env)
            out, sent = [], 0
            for line in p.stdout:
                line = line.rstrip("\n")
                if line == "@@NEXT":
                    data = parts[sent] if sent < len(parts) else ""
                    p.stdin.write(f"{len(data.encode())}\n{data}" if data else "0\n")
                    p.stdin.flush()
                    sent += 1
                    continue
                out.append(line)
            p.wait()
            tag = f"poll_us={poll_us}"
            check(out and out[-1] == "END" and p.returncode == 0, f"{tag}: the session reaches END")
            check("O PIOFAIL inb 0x66 rc=1" in out and "O PIOFAIL outb 0x66 0x1 rc=1" in out,
                  f"{tag}: a failed pio is recorded, not a shell error")
            check(not any("arithmetic" in l or "syntax" in l for l in out), f"{tag}: no shell error")
            check(any(l.startswith("I prov kernel=") for l in out), f"{tag}: the provenance line")
            check(("I poll=pio us_per_max=1000" if poll_us else "I poll=fork") in out, f"{tag}: the poll mode")
            c2 = out.index("R 009 case C2") if "R 009 case C2" in out else -1
            check(c2 >= 0 and "O RECOVER" in out[c2:] and "R 011 inb 0x64" not in out,
                  f"{tag}: a wait whose pio fails runs the recovery and abandons the case")
            check("O n=1 v=0x41 us=3" in out if poll_us else "O n=1 v=0x41" in out, f"{tag}: the wait's result")
        cap = os.path.join(d, "LNX-XE10-T.TXT")
        check(capture_path(cap, False) == cap, "guard: no capture yet, an incomplete run takes the name")
        with open(cap, "w") as f:
            f.write("BEGIN:RUN\nEND\nEND:RUN rc=0\n")
        check(capture_path(cap, False).endswith("LNX-XE10-T-INCOMPLETE.TXT"), "guard: an incomplete run is suffixed")
        check(capture_path(cap, True) == cap, "guard: a complete run replaces it")
    print("xe10run selftest: " + ("PASS" if not bad else f"FAIL ({len(bad)})"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
