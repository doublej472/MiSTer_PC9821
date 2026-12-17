#!/usr/bin/env python3
"""ioprobe_decode.py - parse an IOPROBE capture into a per-port clk_sys table.

Usage:
    python3 tools/hwprobe/ioprobe/ioprobe_decode.py IO.TXT [IO2.TXT ...]

IOPROBE (tools/hwprobe/ioprobe/ioprobe.s) is the real-machine PC-9821 I/O wait-state
probe for every port class. It prints, for each measured access, one line inside
a BEGIN:IO<port><mode>/END:IO<port><mode> section:

    WAIT5F  port=005F mode=W pit=03F2 base=00C3 artic=0001A2B3 bartic=00004567

    FDC90   port=0090 mode=R pit=... base=... artic=... bartic=... val=80

pit/base are the raw PIT channel-0 counts for the access and its interleaved
control (a register move); artic/bartic are the ARTIC-counter deltas for the same
two windows; val= (read rows of the current binary) is the byte one more read
returned. This script states a port's excess over its control as a ratio to the
0x005F write row's excess, scaled to 30:

    clk30 = 30 * (pit - base) / (WAIT5F pit - base)
    ns600 = 600 * (pit - base) / (WAIT5F pit - base)

30 / 600 ns is the documented 0x005F figure at 50 MHz; the capture's own absolute
anchor (abs_ns) is printed beside it, so clk30 is a ratio, not the clk_sys count
io_access_cycles() returns at the build clock. The ARTIC columns give a second,
independent ratio (clk_a) from the same windows; a row where clk30 and clk_a
disagree is flagged, which is how a wrapped/tearing PIT window shows up.

The RTL / RTL_ns columns print what io_access_cycles() charges the port's arm,
with its localparams evaluated at the build clock (z486_mister.sv CLOCK_RATE_HZ,
which pc9821_system.sv passes as SYS_CLOCK_HZ); the EXPECTED_RTL contract is
pinned at the module's default SYS_CLOCK_HZ.

THE 0x5F ANCHOR'S xBASE CURRENCY: the ratio "quote only xBASE" refers to is the clk_sys
column (the class's excess over its own paired control as a ratio to the WAIT5F
anchor).  REFEREE: absolute ns prefer the ARTIC column whenever
its delta is >= 1 tick (PIT only for sub-tick windows); the 8:1 check is a
health label at the 0.5-5% band with the -8192-count reload signature
explicitly rejected.  LEGACY x2: halved-era captures must have their quoted ns
doubled before axis comparisons - the x2 scaling
this decoder applies to legacy PIT columns is exactly that rule.

Nothing here talks to hardware; it is a pure text parser.
"""

from __future__ import annotations

import argparse
import ast
import re
import statistics
import sys
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import hwtime  # noqa: E402
import markers  # noqa: E402

WAIT_NS = 600
WAIT_CLK = 30

PIT_HZ = hwtime.PIT_HZ_24576
ARTIC_HZ = hwtime.ARTIC_HZ
ARTIC_NS = hwtime.ARTIC_NS


def pit_ns(counts: int) -> float:
    return counts * 1e9 / PIT_HZ

TM_N = 1024
AXIS_30_NS = 600.0
AXIS_81_NS = 1620.0

IOBUS_SV = Path(__file__).resolve().parents[3] / "src/pc9821/core/pc9821_iobus.sv"
TOP_SV = Path(__file__).resolve().parents[3] / "z486_mister.sv"

XE10_CONSTANTS_50MHZ = {
    "IO_NS_SLOW_R": 40, "IO_NS_SLOW_W": 42,
    "IO_NS_EGC_R": 18, "IO_NS_FAST_W": 16,
    "IO_NS_GDC1": 21, "IO_NS_GDC2": 32,
    "IO_NS_EGCF_HI": 300, "IO_NS_9A0": 18, "IO_NS_FAA": 13,
    "IO_MIN_HOLD": 4, "IO_XE10_CPU_CYC": 8,
}

MODES = ("fast", "xe10")

EXPECTED_RTL: dict = {
    "fast": {
        "clock_hz": hwtime.CLK_SYS_HZ_BASE,
        "constants": {"IO_MIN_HOLD": 4, "IO_PIT_HOLD": 21},
        "above_floor": {
            (0x0071, "W"): "IO_PIT_HOLD", (0x0073, "W"): "IO_PIT_HOLD",
            (0x0075, "W"): "IO_PIT_HOLD", (0x0077, "W"): "IO_PIT_HOLD",
            (0x3FD9, "W"): "IO_PIT_HOLD", (0x3FDB, "W"): "IO_PIT_HOLD",
            (0x3FDD, "W"): "IO_PIT_HOLD", (0x3FDF, "W"): "IO_PIT_HOLD",
        },
    },
    "xe10": {"clock_hz": hwtime.CLK_SYS_HZ_BASE, "constants": XE10_CONSTANTS_50MHZ},
}


def xe10_class(port: int, mode: str) -> str:
    """The constant that must price (port, mode) in the Xe10 table.

    This is the checked-in expectation of the Xe10 branch's class table, written
    independently of the parser's arm structure: the net_ns of the Xe10's XE10T
    /IO rows (docs/probes/XE10T-XE10.TXT), which the RTL's comment lists row by
    row. The EGC file's EVEN-read class is charged as measured; its mechanism is
    still unresolved (todo/capture-pending/xe10-io-timing-egc.md)."""
    wr = mode == "W"
    if port & 0xFFF0 == 0x04A0:
        if wr:
            return "IO_NS_FAST_W"
        return "IO_NS_EGCF_HI" if port % 2 == 0 else "IO_NS_SLOW_R"
    if port == 0x005F:
        return "IO_MIN_HOLD" if wr else "IO_NS_SLOW_R"
    if port in (0x0060, 0x0062):
        return "IO_NS_GDC1"
    if port in (0x00A0, 0x00A2):
        return "IO_NS_GDC2"
    if port in (0x006A, 0x00A6):
        return "IO_NS_FAST_W" if wr else "IO_NS_EGC_R"
    if port in (0x007C, 0x007E, 0x0064, 0x00A4):
        return "IO_NS_FAST_W" if wr else "IO_NS_SLOW_R"
    if port in (0x09A0, 0x09A8):
        return "IO_NS_9A0"
    if port == 0x0FAA:
        return "IO_NS_FAA"
    return "IO_NS_SLOW_W" if wr else "IO_NS_SLOW_R"


def expected_class(mode_sel: str, port: int, mode: str) -> str:
    """The constant name that must price a census entry in I/O timing mode `mode_sel`."""
    if mode_sel == "fast":
        return EXPECTED_RTL["fast"]["above_floor"].get((port, mode), "IO_MIN_HOLD")
    return xe10_class(port, mode)


class RtlParseError(Exception):
    """io_access_cycles() could not be read out of the source."""


@dataclass(frozen=True)
class RtlArm:
    read_cycles: int
    write_cycles: int
    label: str
    ports: tuple[int, ...]


@dataclass(frozen=True)
class RtlTable:
    clock_hz: int
    constants: dict[str, int]
    arms: tuple[RtlArm, ...]
    default: RtlArm
    top_clock_hz: int | None
    mode: str
    path: Path = IOBUS_SV

    def arm_of(self, port: int) -> RtlArm:
        for arm in self.arms:
            if port in arm.ports:
                return arm
        return self.default

    def cycles(self, port: int, wr: bool = False) -> int:
        arm = self.arm_of(port)
        return arm.write_cycles if wr else arm.read_cycles

    def ns(self, cycles: int, clock_hz: int | None = None) -> float:
        return cycles * 1e9 / (clock_hz or self.top_clock_hz or self.clock_hz)


def _eval_node(node) -> int:
    """A Verilog constant expression, evaluated on the AST (no eval())."""
    if isinstance(node, ast.Constant) and isinstance(node.value, int):
        return node.value
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.UAdd, ast.USub, ast.Invert)):
        v = _eval_node(node.operand)
        return {ast.UAdd: lambda x: x, ast.USub: lambda x: -x, ast.Invert: lambda x: ~x}[type(node.op)](v)
    if isinstance(node, ast.BinOp) and isinstance(
            node.op, (ast.Add, ast.Sub, ast.Mult, ast.Div, ast.FloorDiv, ast.Mod,
                      ast.LShift, ast.RShift, ast.BitAnd, ast.BitOr, ast.BitXor)):
        a, b = _eval_node(node.left), _eval_node(node.right)
        op = node.op
        if isinstance(op, ast.Add):
            return a + b
        if isinstance(op, ast.Sub):
            return a - b
        if isinstance(op, ast.Mult):
            return a * b
        if isinstance(op, (ast.Div, ast.FloorDiv)):
            return a // b
        if isinstance(op, ast.Mod):
            return a % b
        if isinstance(op, ast.LShift):
            return a << b
        if isinstance(op, ast.RShift):
            return a >> b
        if isinstance(op, ast.BitAnd):
            return a & b
        if isinstance(op, ast.BitOr):
            return a | b
        return a ^ b
    raise RtlParseError(f"unsupported constant expression node: {ast.dump(node)}")


def _const_expr(expr: str, env: dict[str, int]) -> int:
    """`32'd4`, `16'h04A0` and `(SYS_CLOCK_HZ * 32'd3 + 32'd4_999_999) / 32'd5_000_000`."""
    bases = {"b": 2, "o": 8, "d": 10, "h": 16}

    def lit(m: re.Match) -> str:
        digits = re.sub(r"_", "", m.group(3))
        return str(int(digits, bases[m.group(2).lower()]))

    e = re.sub(r"\b(\d+)'([bBoOdDhH])([0-9a-fA-F_]+)", lit, expr)
    e = re.sub(r"\b\d+'(?=\()", "", e)

    def ident(m: re.Match) -> str:
        name = m.group(0)
        if name not in env:
            raise RtlParseError(f"unknown identifier {name!r} in {expr!r}")
        return str(env[name])

    e = re.sub(r"\b[A-Za-z_]\w*\b", ident, e)
    try:
        parsed = ast.parse(e, mode="eval")
    except SyntaxError as exc:
        raise RtlParseError(f"cannot parse {expr!r}: {exc}") from exc
    return _eval_node(parsed.body)


def _short_label(comment: str | None, fallback: str) -> str:
    """The arm's own trailing comment, cut to a column label."""
    if not comment:
        return " ".join(fallback.split())
    text = re.sub(r"//", "", comment).strip()
    text = re.sub(r"^(the|The)\s+", "", text)
    for cut in "(,.:":
        text = text.split(cut)[0]
    text = text.split(" is ")[0]
    return text.strip() or fallback


def _top_clock_hz(path: Path) -> int | None:
    """z486_mister.sv's CLOCK_RATE_HZ: the clock the tree builds at today."""
    if not path.exists():
        return None
    m = re.search(r"localparam\s+CLOCK_RATE_HZ\s*=\s*([\d_]+)", path.read_text())
    return int(m.group(1).replace("_", "")) if m else None


def _constant(token: str, env: dict[str, int]) -> int:
    token = token.strip()
    return env[token] if token in env else _const_expr(token, env)


_SIMPLE_RHS = re.compile(r"^[\w']+$")
_DIR_RHS = re.compile(r"^wr\s*\?\s*(?P<w>[\w']+)\s*:\s*(?P<r>[\w']+)$")
_BLOCK_RHS = re.compile(
    r"^wr\s*\?\s*(?P<w>[\w']+)\s*:\s*"
    r"!portnum\[0\]\s*\?\s*"
    r"(?P<hi>[\w']+)\s*:\s*(?P<lo>[\w']+)$")


def _rhs_price(rhs: str, env: dict[str, int], port: int
               ) -> tuple[int, int]:
    """(read_cycles, write_cycles) for one io_access_cycles RHS.

    Modeled: a bare constant, `wr ? A : B`, and the Xe10 block arm's
    parity-gated nested ternary.  Anything else is a shape this parser does not
    model and raises - a stale RTL column is worse than no column."""
    rhs = " ".join(rhs.split())
    m = _SIMPLE_RHS.match(rhs)
    if m:
        v = _constant(rhs, env)
        return v, v
    m = _DIR_RHS.match(rhs)
    if m:
        return _constant(m.group("r"), env), _constant(m.group("w"), env)
    m = _BLOCK_RHS.match(rhs)
    if m:
        w = _constant(m.group("w"), env)
        lo = _constant(m.group("lo"), env)
        hi = _constant(m.group("hi"), env)
        read = hi if port % 2 == 0 else lo
        return read, w
    raise RtlParseError(f"io_access_cycles RHS in a shape this parser does not"
                        f" model: {rhs!r}")


def _block_comment(branch: str, if_start: int, if_end: int, assign_end: int
                   ) -> str | None:
    """The block arm's own comment: the // lines between the if and its
    assignment (the Xe10 branch's style), or failing that the // lines
    immediately before the if (the min branch's style)."""
    mid = branch[if_end:assign_end]
    m = re.search(r"//(.*)", mid)
    if m:
        return m.group(1).strip()
    pre = branch[:if_start].splitlines()
    pre_comments = []
    for line in reversed(pre):
        if line.strip().startswith("//"):
            pre_comments.append(line.strip()[2:].strip())
        elif line.strip():
            break
    return pre_comments[-1] if pre_comments else None


def _parse_branch(branch: str, env: dict[str, int]
                  ) -> tuple[list[RtlArm], RtlArm]:
    """The named arms + default arm of one io_access_cycles branch."""
    arms: list[RtlArm] = []

    blk_if = re.search(
        r"if\s*\(\(?\s*portnum\s*&\s*(16'h[0-9A-Fa-f_]+)\s*\)?\s*==\s*"
        r"(16'h[0-9A-Fa-f_]+)\s*\)", branch)
    if not blk_if:
        raise RtlParseError("the (portnum & 0xFFF0) == 0x04A0 block arm not found")
    mask = _const_expr(blk_if.group(1), env)
    base = _const_expr(blk_if.group(2), env)
    size = (~mask & 0xFFFF) + 1
    if size > 0x100:
        raise RtlParseError(f"the block arm covers {size} ports: mask 0x{mask:04X} looks wrong")
    blk_assign = re.search(r"io_access_cycles\s*=\s*(.+?);",
                           branch[blk_if.end():], re.S)
    if not blk_assign:
        raise RtlParseError("the block arm's assignment not found")
    even = _rhs_price(blk_assign.group(1), env, base)
    odd = _rhs_price(blk_assign.group(1), env, base + 1)
    if even[1] != odd[1]:
        raise RtlParseError("the block arm's write branch is parity-dependent (unmodeled)")
    label = _short_label(_block_comment(branch, blk_if.start(), blk_if.end(),
                                        blk_if.end() + blk_assign.end()),
                         "block arm")
    if even[0] == odd[0]:
        arms.append(RtlArm(even[0], even[1], label, tuple(range(base, base + size))))
    else:
        arms.append(RtlArm(even[0], even[1], label, tuple(range(base, base + size, 2))))
        arms.append(RtlArm(odd[0], odd[1], label,
                           tuple(range(base + 1, base + size, 2))))

    case = re.search(r"case\s*\(\s*portnum\s*\)(.*?)\bendcase", branch, re.S)
    if not case:
        raise RtlParseError("the case (portnum) block not found")
    case_body = case.group(1)
    arm_re = re.compile(
        r"(?P<ports>(?:16'h[0-9A-Fa-f_]+\s*,\s*)*16'h[0-9A-Fa-f_]+|default)\s*:\s*"
        r"io_access_cycles\s*=\s*(?P<rhs>.+?);[ \t]*(?P<comment>//[^\n]*)?", re.S)
    found = 0
    default_arm: RtlArm | None = None
    for am in arm_re.finditer(case_body):
        found += 1
        ports = tuple(int(p.replace("_", ""), 16)
                      for p in re.findall(r"16'h([0-9A-Fa-f_]+)", am.group("ports")))
        read, write = _rhs_price(am.group("rhs"), env, 0)
        arm = RtlArm(read, write,
                     _short_label(am.group("comment"),
                                  am.group("rhs") if ports else "default"),
                     ports)
        if ports:
            arms.append(arm)
        else:
            default_arm = arm
    assignments = len(re.findall(r"io_access_cycles\s*=", branch))
    matched = 1 + found
    if not found or matched != assignments:
        raise RtlParseError(f"{matched} arm(s) matched (1 block + {found} case) but"
                            f" the branch assigns {assignments} time(s):"
                            " an arm is in a shape this parser does not model")
    if default_arm is None:
        raise RtlParseError("no default arm")
    return arms, default_arm


def parse_io_access_cycles(path: Path = IOBUS_SV, mode: str = "fast",
                           sys_clock_hz: int | None = None) -> RtlTable:
    """io_access_cycles()'s arms and constants, read from the RTL source.

    Parsed: SYS_CLOCK_HZ's default (or `sys_clock_hz` when given), every modeled localparam (the two firmware
    floors, the Xe10 IO_NS_* class times and its CPU share), and the block arm and
    case arms of the branch I/O timing `mode` selects ("fast": `if (!xe10)`,
    "xe10": its else) - each arm's trailing comment as its label and its READ/WRITE
    price.  Raises RtlParseError on anything unexpected: a stale RTL column
    would be worse than no column.
    """
    if not path.exists():
        raise RtlParseError(f"{path} not found")
    text = path.read_text()

    env: dict[str, int] = {}
    m = re.search(r"parameter\s*(?:\[[^\]]*\]\s*)?SYS_CLOCK_HZ\s*=\s*([^,;)\n]+)", text)
    if not m:
        raise RtlParseError("SYS_CLOCK_HZ's default not found")
    env["SYS_CLOCK_HZ"] = (sys_clock_hz if sys_clock_hz is not None
                           else _const_expr(m.group(1), env))

    consts: dict[str, str] = {
        n: e for n, e in re.findall(
            r"localparam\s*(?:\[[^\]]*\]\s*)?(\w+)\s*=\s*(.+?);", text)
    }
    modeled = {"IO_MIN_HOLD", "IO_PIT_HOLD", "IO_XE10_CPU_CYC",
               "IO_NS_SLOW_R", "IO_NS_SLOW_W", "IO_NS_EGC_R", "IO_NS_FAST_W",
               "IO_NS_GDC1", "IO_NS_GDC2",
               "IO_NS_EGCF_HI", "IO_NS_9A0", "IO_NS_FAA"}
    missing = modeled - set(consts)
    if missing:
        raise RtlParseError(f"localparams not found: {sorted(missing)}")
    for _ in range(6):
        for name, expr in consts.items():
            if name not in env:
                try:
                    env[name] = _const_expr(expr, env)
                except RtlParseError:
                    pass
    for name in modeled:
        if name not in env:
            raise RtlParseError(f"{name} did not evaluate (expr {consts[name]!r})")

    body = re.search(r"function\s+automatic\s*\[\d+:\d+\]\s*io_access_cycles\s*\(.*?\n(.*?)\n\s*endfunction",
                     text, re.S)
    if not body:
        raise RtlParseError("io_access_cycles() body not found")
    body = body.group(1)

    if mode not in MODES:
        raise RtlParseError(f"unknown I/O timing mode {mode!r}")
    split = re.search(r"if\s*\(\s*!\s*xe10\s*\)\s*begin(.*?)\belse\s*begin(.*?)\Z",
                      body, re.S)
    if not split:
        raise RtlParseError("the `if (!xe10)` (Fast) / else (Xe10) branch not found")
    active = split.group(1) if mode == "fast" else split.group(2)

    arms, default_arm = _parse_branch(active, env)

    return RtlTable(env["SYS_CLOCK_HZ"],
                    {name: env[name] for name in sorted(modeled)},
                    tuple(arms), default_arm, _top_clock_hz(TOP_SV), mode, path)


def priced(table: RtlTable | None) -> RtlTable | None:
    """`table` re-evaluated at the build clock: the cycles the built core charges."""
    if table is None or table.top_clock_hz is None or table.top_clock_hz == table.clock_hz:
        return table
    return parse_io_access_cycles(table.path, table.mode, table.top_clock_hz)


try:
    RTL: RtlTable | None = parse_io_access_cycles()
except RtlParseError as exc:
    RTL = None
    RTL_ERROR = str(exc)
else:
    RTL_ERROR = ""


def rtl_drift(table: RtlTable | None) -> list[str]:
    """Every way the parsed table differs from the checked-in EXPECTED_RTL.

    Each census entry's READ and WRITE price is compared to the CONSTANT the
    checked-in expectation names for it (not just to the FSM floor): swapping
    IO_NS_SLOW_R and IO_NS_SLOW_W (40 <-> 42) would otherwise pass the gate while
    printing a wrong price.
    """
    if table is None:
        return [f"io_access_cycles() unreadable: {RTL_ERROR}"]
    drift: list[str] = []
    prof = EXPECTED_RTL.get(table.mode)
    if prof is None:
        return [f"I/O timing mode {table.mode!r} is not pinned in EXPECTED_RTL"]
    for name, value in sorted(prof["constants"].items()):
        got = table.constants.get(name)
        if got != value:
            drift.append(f"{name}: source says {got}, expected {value}")
    for port, mode in CENSUS + RTL_EXTRA:
        want_name = expected_class(table.mode, port, mode)
        want_cycles = table.constants.get(want_name)
        if want_cycles is None:
            drift.append(f"0x{port:04X} ({mode}): the localparam {want_name} no longer"
                         " evaluates (the arm cannot be priced)")
            continue
        got = table.cycles(port, mode == "W")
        if got != want_cycles:
            drift.append(f"{table.mode} 0x{port:04X} ({mode}): priced at {got} clk"
                         f" ('{table.arm_of(port).label}'), expected {want_name} ="
                         f" {want_cycles} clk")
    top = table.top_clock_hz
    if top is not None and top != prof["clock_hz"]:
        drift.append(f"the build profile's clock is {top} Hz, the expectation pins "
                     f"{prof['clock_hz']} Hz (re-derive EXPECTED_RTL)")
    return drift


RTL_EXTRA: list[tuple[int, str]] = [
    (0x0064, "W"), (0x00A4, "W"), (0x007E, "W"), (0x09A8, "R"),
]


def print_rtl_drift(drift: list[str]) -> None:
    print("  ** RTL TABLE CONTRACT VIOLATION: src/pc9821/core/pc9821_iobus.sv")
    print("     io_access_cycles() no longer matches the checked-in EXPECTED_RTL, so the")
    print("     RTL column below is NOT what the core prices. THIS DECODE EXITS 1.")
    print("     Re-derive EXPECTED_RTL in ioprobe_decode.py (or fix the RTL). **")
    for d in drift:
        print(f"     - {d}")


IOPROBE_S = Path(__file__).resolve().parent / "ioprobe.s"


def census_from_source(path: Path = IOPROBE_S) -> list[tuple[int, str]]:
    """io_tab's {port word, kind byte, strap byte, label word} entries up to the 0xFFFF end,
    as (port, 'R'|'W') in table order (a port measured twice, under two straps, is listed
    twice; the completeness check works on the set of section names)."""
    text = path.read_text(encoding="latin-1")
    start = re.search(r"^io_tab:\s*$", text, re.M)
    if start is None:
        raise SystemExit(f"{path}: no io_tab: label")
    out: list[tuple[int, str]] = []
    port = None
    for line in text[start.end():].splitlines():
        line = re.sub(r"/\*.*?\*/", "", line).strip()
        mw = re.match(r"\.word\s+(0x[0-9A-Fa-f]+)\s*$", line)
        if mw:
            port = int(mw.group(1), 16)
            if port == 0xFFFF:
                return out
            continue
        mb = re.match(r"\.byte\s+([12])\s*,\s*\d+\s*$", line)
        if mb and port is not None:
            out.append((port, "R" if mb.group(1) == "1" else "W"))
            port = None
    raise SystemExit(f"{path}: io_tab has no 0xFFFF end marker")


CENSUS: list[tuple[int, str]] = census_from_source()

# Captures from a binary before BEGIN:FDCSTRAP (docs/probes/IO.TXT) lack these rows.
FDCSTRAP_ROWS: set[tuple[int, str]] = {(0x00BE, "R"), (0x00C8, "R"), (0x00CA, "R"), (0x00CC, "R")}


def sections(text: str) -> tuple[dict[str, list[str]], list[str], list[str]]:
    """Split a capture by its line-anchored BEGIN:/END: markers: (found, opens, closes), as
    tools/hwprobe/markers.py documents (a name in opens with no close is the section that hung)."""
    return markers.sections(text)


ROW_RE = re.compile(
    r"^\s*(?P<label>\S+)\s+"
    r"port=(?P<port>[0-9A-Fa-f]{4})\s+"
    r"mode=(?P<mode>[RW])\s+"
    r"pit=(?P<pit>[0-9A-Fa-f]+)\s+"
    r"base=(?P<base>[0-9A-Fa-f]+)\s+"
    r"artic=(?P<artic>[0-9A-Fa-f]+)\s+"
    r"bartic=(?P<bartic>[0-9A-Fa-f]+)"
    r"(?:\s+val=(?P<val>[0-9A-Fa-f]{2}))?"
)


def parse_rows(lines: list[str]) -> list[dict]:
    rows = []
    for line in lines:
        m = ROW_RE.match(line)
        if m:
            d = m.groupdict()
            rows.append(
                {
                    "label": d["label"],
                    "port": int(d["port"], 16),
                    "mode": d["mode"],
                    "pit": int(d["pit"], 16),
                    "base": int(d["base"], 16),
                    "artic": int(d["artic"], 16),
                    "bartic": int(d["bartic"], 16),
                    "val": d["val"].upper() if d["val"] else None,
                }
            )
    return rows


def counts_per_tick(rows: list[dict]) -> float | None:
    """The run's own PIT:ARTIC ratio over the base (control) windows: their summed raw
    counts over their summed ticks."""
    ticks = sum(r["bartic"] for r in rows)
    return sum(r["base"] for r in rows) / ticks if ticks else None


def excess(x: int, y: int) -> int:
    return max(x - y, 0)


def pick_ns(pit_counts: int, art_ticks: int) -> tuple[float, str]:
    """Absolute ns for one window, refereed by hwtime.referee() at the 8:1 law: ARTIC
    whenever its delta is >= 1 tick, PIT only for a sub-tick window (the label is
    health-only; see tools/hwprobe/hwtime.py for the band and the small-window rule)."""
    label = hwtime.referee(pit_counts, art_ticks)
    if label == "sub":
        return pit_ns(pit_counts), label
    return art_ticks * ARTIC_NS, label


def clk_and_ns(ex: int, w_ex: int) -> tuple[float | None, float | None]:
    if w_ex <= 0 or ex <= 0:
        return None, None
    return WAIT_CLK * ex / w_ex, WAIT_NS * ex / w_ex


def print_table(rows: list[dict], scale: int) -> None:
    wait = next((r for r in rows if r["port"] == 0x005F and r["mode"] == "W"), None)
    if wait is None:
        print("  (no WAIT5F row: the run never reached the 0x005F anchor - run it alone)")
        return
    w_ex = excess(wait["pit"], wait["base"]) * scale
    w_art = excess(wait["artic"], wait["bartic"])
    w_abs, w_which = pick_ns(w_ex, w_art)
    print(
        f"  anchor 0x005F W: excess {w_ex} raw PIT counts / {w_art} ARTIC ticks"
    )
    d30 = abs(w_abs / TM_N - AXIS_30_NS) / AXIS_30_NS
    d81 = abs(w_abs / TM_N - AXIS_81_NS) / AXIS_81_NS
    print(
        f"  ANCHOR: one 005F write access = {w_abs / TM_N:.0f} ns over its control"
        f" (via {w_which})"
    )
    print(
        f"    (600 ns is {100 * w_abs / TM_N / AXIS_30_NS:.0f}% of the documented figure;"
        f" 1620 ns is {100 * w_abs / TM_N / AXIS_81_NS:.0f}% of 81 clk at 50 MHz)."
    )
    if min(d30, d81) > 0.20:
        print(
            "    INDETERMINATE - the 0x5F anchor stays open: within ~20% of neither axis. Do NOT"
            "\n    print a nearest-axis verdict from it.  LEGACY x2 RULE: halved-era captures"
            "\n    (/TIME and the T2/T2R prints) must be doubled"
            "\n    before this comparison - T2R's raw 819 ns reads 1638 ns corrected, at the"
            "\n    81-clk axis where TR.TXT (1.63 us) and EGCPORT (1.73 us) already point."
        )
    else:
        verdict = (
            "the documented 30 clk (600 ns) axis" if d30 < d81
            else "the class table's 81 clk (1620 ns) axis"
        )
        print(
            f"    Verdict: closer to {verdict} (within 20%)."
            "\n    This decides the 0x5F anchor question. Note the"
            "\n    documented 600 ns may be the inserted WAIT only, not the total access cost:"
            "\n    if the measurement lands ~1.6-1.7 us both readings survive and the total is"
            "\n    what io_access_cycles prices.  (Legacy halved-era prints: x2 first.)"
        )
    if w_ex <= 0:
        print("  (the anchor's PIT excess is not positive: read the ARTIC columns only)")
    built = priced(RTL)
    clock = built.clock_hz if built else 50_000_000
    print(
        f"  {'port':5} {'md':2} {'label':8} {'pit':>6} {'base':>6} {'excess':>6} "
        f"{'clk30':>7} {'ns600':>6} {'clk_a':>7} {'abs_ns':>8} {'via':>3} "
        f"{'RTL':>4} {'RTL_ns':>7} {'xRTL':>5} val arm"
    )
    for r in sorted(rows, key=lambda r: (r["port"], r["mode"])):
        ex = excess(r["pit"], r["base"]) * scale
        clk, ns = clk_and_ns(ex, w_ex)
        art = excess(r["artic"], r["bartic"])
        clk_a, _ = clk_and_ns(art, w_art)
        abs_ns, which = pick_ns(ex, art)
        if built is not None:
            cycles = built.cycles(r["port"], r["mode"] == "W")
            price_ns = built.ns(cycles, clock)
            rtl_s, rtl_ns_s = f"{cycles}", f"{price_ns:.0f}"
            ratio_s = f"{abs_ns / TM_N / price_ns:.1f}" if price_ns > 0 else "-"
            rtl_arm = built.arm_of(r["port"]).label
        else:
            rtl_s, rtl_ns_s, ratio_s = "-", "-", "-"
            rtl_arm = f"RTL UNREADABLE ({RTL_ERROR})"
        if r["port"] == 0x005F and r["mode"] == "W":
            clk_s, ns_s = "30.0", "600"
        else:
            clk_s = f"{clk:.1f}" if clk is not None else "-"
            ns_s = f"{ns:.0f}" if ns is not None else "-"
        clk_a_s = f"{clk_a:.1f}" if clk_a is not None else "-"
        flag = ""
        if clk is not None and clk_a is not None and max(clk, clk_a) > 0:
            if abs(clk - clk_a) / max(clk, clk_a) > 0.05:
                flag = "  <-- PIT/ARTIC disagree beyond 5% (wrapped/torn PIT window? read clk_a)"
        val_s = r.get("val")
        print(
            f"  {r['port']:04X}  {r['mode']:2} {r['label']:8} {r['pit']:6d} "
            f"{r['base']:6d} {ex:6d} {clk_s:>7} {ns_s:>6} {clk_a_s:>7} "
            f"{abs_ns / TM_N:>8.1f} {which:>3} {rtl_s:>4} {rtl_ns_s:>7} {ratio_s:>5} "
            f"{val_s if val_s is not None else '--':>3} {rtl_arm}{flag}"
        )
    print(
        f"  clk30/ns600 scale the ratio to the WAIT5F row so 0x005F = {WAIT_CLK} (the"
        " DOCUMENTED\n  600 ns at 50 MHz); they are ratios, not clk_sys at the build clock.\n"
        f"  RTL and RTL_ns are what src/pc9821/core/pc9821_iobus.sv io_access_cycles()\n"
        f"  prices TODAY in the {RTL.mode if RTL else 'fast'} I/O timing table (--io-timing),"
        f" its localparams\n  evaluated at the build clock, {clock / 1e6:.0f} MHz;"
        " xRTL = abs_ns / RTL_ns.\n"
        "  val is the byte the port answered (read rows; -- where the row has none).\n"
        "  abs_ns is ABSOLUTE (device clocks, both columns refereed at 8 raw PIT counts per\n"
        "  ARTIC tick): per-access ns over the row's own control, comparable across runs.\n"
        "  THE 0x5F ANCHOR'S xBASE CURRENCY: the ratio to quote from this table is the clk30 column\n"
        "  (the class's excess over its own paired control as a ratio to the WAIT5F anchor; the\n"
        "  run's own scale cancels) - \"quote only xBASE\" means this column, not the ns ones.\n"
        "  xRTL 10x on a Fast floor row is EXPECTED, not a decoder bug: Fast drops every class but\n"
        "  the 8253 write to IO_MIN_HOLD deliberately (the OSD's I/O timing field, todo/capture-pending/xe10-io-timing-egc.md;\n"
        "  Xe10 is the measured table).  What the column is for is making sure the RTL\n"
        "  figure you read is the one the FSM actually carries."
    )


def print_class_summary(rows: list[dict], scale: int = 1) -> None:
    """The measured median per io_access_cycles() ARM, beside that arm's price.

    The arms are the function's own (their labels come from its comments), so a
    port priced at the FSM floor groups under the floor and the summary cannot
    imply a class price the core no longer carries.  meas_ns/RTL_ns compares the two
    in ns at the profile clock: a large ratio is todo/capture-pending/xe10-io-timing-egc.md's
    stall-budget gap.  `scale` is print_table's legacy x2 for halved-era PIT columns, applied the
    same way so meas_ns stays equal to the per-row abs_ns column on a sub-tick anchor.
    """
    wait = next((r for r in rows if r["port"] == 0x005F and r["mode"] == "W"), None)
    if wait is None:
        return
    w_ex = excess(wait["pit"], wait["base"])
    if w_ex <= 0:
        return
    built = priced(RTL)
    clock = built.clock_hz if built else 50_000_000
    anchor_ns = pick_ns(excess(wait["pit"], wait["base"]) * scale,
                        excess(wait["artic"], wait["bartic"]))[0] / TM_N
    groups: dict[tuple[str, str], list[tuple[int, str, float]]] = {}
    for r in rows:
        if r["port"] == 0x005F:
            continue
        clk, _ = clk_and_ns(excess(r["pit"], r["base"]), w_ex)
        if clk is None:
            continue
        arm = built.arm_of(r["port"]) if built else None
        groups.setdefault((arm.label if arm else "?", r["mode"]), []).append(
            (r["port"], r["mode"], clk))
    print(
        f"  {'arm':24} {'md':2} {'ports':>5} {'med30':>7} {'RTL':>5} {'RTL_ns':>7} "
        f"{'meas_ns':>8} {'xRTL':>5}  (min30..max30)"
    )
    for (arm_name, mode), entries in sorted(groups.items()):
        vals = [c for _, _, c in entries]
        wr = mode == "W"
        cycles = built.cycles(entries[0][0], wr) if built else 0
        price_ns = built.ns(cycles, clock) if built else float("nan")
        lo, med, hi = min(vals), statistics.median(vals), max(vals)
        meas_ns = med / WAIT_CLK * anchor_ns
        print(
            f"  {arm_name:24} {mode:2} {len(vals):>5} {med:>7.1f} {cycles:>5} "
            f"{price_ns:>7.0f} {meas_ns:>8.0f} {meas_ns / price_ns:>5.1f}  "
            f"({lo:.1f}..{hi:.1f})"
        )
    print(
        f"  med30 is the measured median on the documented 0x005F = 30 axis (one 0x5F\n"
        f"  access = {anchor_ns:.0f} ns ABSOLUTE on this capture - the 600 ns figure is the\n"
        f"  documented WAIT alone, so the two are not the same quantity; see docs/probes/IO.TXT).\n"
        "  RTL/RTL_ns is what io_access_cycles() prices that arm today at the profile\n"
        "  clock.  xRTL > 1 is the machine costing more than the core bills it - that gap\n"
        "  IS todo/capture-pending/xe10-io-timing-egc.md's stall-budget decision, and the FSM-floor change chose the floor\n"
        "  deliberately, so a large xRTL on an FSM-floor arm is expected rather than a\n"
        "  defect.  Ports whose median is an outlier within their own arm are candidates\n"
        "  for their own arm."
    )


def print_completeness(opens: list[str], closes: list[str]) -> None:
    """Was the run complete?  A hung section is the one whose BEGIN: has no END:;
    a census port with no section was never reached.  io_tab measures some ports
    twice (the FDC windows under both straps), so opens, closes and the census are
    compared as counts per name: a second pass that hangs or is never reached is
    reported even though its first pass closed."""
    from collections import Counter
    open_n, close_n = Counter(opens), Counter(closes)
    hung = [f"{o} (pass {close_n[o] + 1})" if open_n[o] > 1 else o
            for o in open_n if open_n[o] > close_n[o]]
    census = list(CENSUS)
    if "FDCSTRAP" not in opens:
        # the binary before the strap rows measured each remaining port once
        census = list(dict.fromkeys(c for c in census if c not in FDCSTRAP_ROWS))
    census_n = Counter(f"IO{p:04X}{m}" for p, m in census)
    io_n = Counter({o: n for o, n in open_n.items() if o.startswith("IO")})
    missing = sorted(f"{n} (x{census_n[n] - io_n[n]})" if census_n[n] - io_n[n] > 1 else n
                     for n in census_n if census_n[n] > io_n[n])
    extra = sorted(n for n in io_n if io_n[n] > census_n[n])
    io_total = sum(io_n.values())
    print(f"  BEGIN: markers: {len(opens)} ({io_total} IO-prefixed section(s) + "
          f"{len(opens) - io_total} other); the census expects {sum(census_n.values())} "
          f"(io_tab entries)")
    print(f"  IO-prefixed sections matching the census: "
          f"{sum(min(io_n[n], census_n[n]) for n in io_n)}; "
          f"beyond the census: {sum(io_n[n] - census_n[n] for n in extra)}")
    if hung:
        print(f"  HUNG (BEGIN: with no END:): {', '.join(hung)}")
    if missing:
        print(f"  NOT REACHED: {', '.join(missing)}")
    if extra:
        print(f"  with an unknown/extra name: {', '.join(extra)}")
    if not hung and not missing and not extra:
        print("  complete: every census port has a closed BEGIN:/END: pair")
    else:
        print("  (a name above that is not a census section is either a new io_tab entry"
              " the")
        print("   CENSUS lacks, or prose that matched a marker - both are decoder-side)")


def decode(text: str) -> list[str]:
    """Decode one capture.  Returns the RTL-table drift list (empty when the parse
    matches EXPECTED_RTL); main() exits non-zero on a non-empty one, because the
    RTL column IS a contract and a wrong price must not read as a note."""
    global PIT_HZ
    PIT_HZ = hwtime.PIT_HZ_24576
    found, opens, closes = sections(text)

    scale = 1 if "RAW counts" in text else 2

    print("== RTL class table (src/pc9821/core/pc9821_iobus.sv, parsed) ==")
    drift: list[str] = rtl_drift(RTL)
    if RTL is None:
        print(f"  ** the RTL column is UNAVAILABLE: {RTL_ERROR} **")
        print("  Do not read any RTL figure below as what the core prices.")
    else:
        clock = RTL.top_clock_hz or RTL.clock_hz
        print(f"  clock {clock / 1e6:.0f} MHz (z486_mister.sv CLOCK_RATE_HZ; the iobus"
              f" default is {RTL.clock_hz / 1e6:.0f} MHz; I/O timing {RTL.mode})")
        for name in ("IO_MIN_HOLD", "IO_PIT_HOLD", "IO_XE10_CPU_CYC"):
            c = RTL.constants[name]
            print(f"  {name:12} = {c:>3} clk = {RTL.ns(c, clock):>5.0f} ns")
        for arm in RTL.arms:
            ports = ", ".join(f"{p:04X}" for p in arm.ports[:8]) + (
                f" (+{len(arm.ports) - 8})" if len(arm.ports) > 8 else "")
            price = (f"{arm.read_cycles}" if arm.read_cycles == arm.write_cycles
                     else f"{arm.read_cycles} R / {arm.write_cycles} W")
            print(f"  {price:>13} clk  {arm.label:24} {ports}")
        price = (f"{RTL.default.read_cycles}"
                 if RTL.default.read_cycles == RTL.default.write_cycles
                 else f"{RTL.default.read_cycles} R / {RTL.default.write_cycles} W")
        print(f"  {price:>13} clk  {RTL.default.label:24} (every other port)")
        if drift:
            print_rtl_drift(drift)
        else:
            print("  (matches EXPECTED_RTL - see --check-rtl to assert this)")

    divisor = None
    m = re.search(r"PIT channel-0 measured divisor =\s*([0-9A-Fa-f]+)", text)
    if m:
        divisor = int(m.group(1), 16)
    print("== SETUP ==")
    if scale == 2:
        print("  (legacy capture: PIT columns are halved-era, scaled x2 for absolute ns)")
    if divisor is not None:
        note = "" if 0x4000 <= divisor <= 0x7000 else " (outside the documented 0x6000/0x4E00; the ratio method does not need it)"
        print(f"  PIT channel-0 measured divisor = 0x{divisor:04X}{note}")
        if 0x4800 <= divisor <= 0x5400:
            PIT_HZ = hwtime.PIT_HZ_19968
            print("  PIT STRAP: divisor ~= 0x4E00 -> the 1.9968 MHz oscillator"
                  " (work-area 0501 bit 7); PIT rate switched to 1996800 counts/s")
        elif 0x5A00 <= divisor <= 0x6600:
            print("  PIT STRAP: divisor ~= 0x6000 -> the 2.4576 MHz oscillator"
                  " (work-area 0501 bit 7)")
        else:
            print(f"  ** PIT STRAP UNRECOGNIZED: divisor 0x{divisor:04X} is neither 0x6000"
                  " nor 0x4E00 (tearing?). Assuming 2.4576 MHz; sub-tick PIT windows may"
                  " be skewed. **")
    else:
        print("  (no divisor line)")

    for sec, label in (("FDCSTRAP", "0x00BE as found"),
                       ("FDCRESTORE", "0x00BE read after the restore")):
        m = re.search(r"=\s*([0-9A-Fa-f]{2})\s*$", "\n".join(found.get(sec, [])), re.M)
        if m:
            print(f"  {label} = {m.group(1).upper()}")

    rows: list[dict] = []
    for name, lines in found.items():
        rows.extend(parse_rows(lines))

    per_tick = counts_per_tick(rows)
    if per_tick is not None:
        print(f"  PIT counts per ARTIC tick over the base rows = {per_tick * scale:.2f}")
        if not 7.0 <= per_tick * scale <= 9.0:
            print("  ** the PIT does not count 8 per ARTIC tick in this run (a mode-3"
                  " channel steps\n     by two, Intel 8253 datasheet): the PIT columns"
                  " and the 8:1 referee do not hold;\n     read abs_ns from the ARTIC"
                  " columns and clk_a. **")

    print("\n== per-port access cost ==")
    print_table(rows, scale)

    print("\n== class summary ==")
    print_class_summary(rows, scale)

    print("\n== run completeness ==")
    print_completeness(opens, closes)
    return drift


def main() -> int:
    global RTL, RTL_ERROR
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument("captures", nargs="*", help="IOPROBE capture file(s)")
    ap.add_argument("--check-rtl", action="store_true",
                    help="parse io_access_cycles() and FAIL (exit 1) if it drifts from"
                         " the checked-in EXPECTED_RTL; no capture needed")
    ap.add_argument("--rtl", type=Path, metavar="PATH",
                    help="read io_access_cycles() from PATH instead of the tree's"
                         " pc9821_iobus.sv (for checking a proposed RTL change)")
    ap.add_argument("--io-timing", choices=MODES, default="fast",
                    help="which I/O timing table (the OSD's I/O timing field) the RTL"
                         " column prices: fast (the default) or xe10")
    args = ap.parse_args()
    rtl_path = args.rtl or IOBUS_SV
    if args.rtl is not None or args.io_timing != "fast":
        try:
            RTL = parse_io_access_cycles(rtl_path, args.io_timing)
            RTL_ERROR = ""
        except RtlParseError as exc:
            RTL, RTL_ERROR = None, str(exc)
    if args.check_rtl:
        failed = 0
        for mode in MODES:
            try:
                table = parse_io_access_cycles(rtl_path, mode)
            except RtlParseError as exc:
                print(f"FAIL: io_access_cycles() unreadable ({mode}): {exc}")
                return 1
            drift = rtl_drift(table)
            clock = table.top_clock_hz or table.clock_hz
            print(f"  parsed {rtl_path} at {clock / 1e6:.0f} MHz "
                  f"(I/O timing {mode}): {len(table.arms)} named arm(s) + the default, "
                  f"constants {table.constants}")
            if drift:
                print_rtl_drift(drift)
                failed += len(drift)
                continue
            if mode == "fast":
                print(f"  fast: above the FSM floor in the census: "
                      f"{', '.join(f'0x{p:04X} {m}' for p, m in sorted(EXPECTED_RTL['fast']['above_floor']))}")
            else:
                print("  xe10: every census entry is priced by xe10_class()")
        if failed:
            print(f"\nFAIL ({failed} drift item(s))")
            return 1
        print("\nPASS (io_access_cycles() matches EXPECTED_RTL in both I/O timing modes)")
        return 0
    if not args.captures:
        ap.error("a capture file is required (or pass --check-rtl)")
    drift_seen = False
    for path in args.captures:
        try:
            text = open(path, "r", errors="replace").read()
        except OSError as exc:
            print(f"cannot read {path}: {exc}", file=sys.stderr)
            return 1
        print(f"### {path}")
        drift_seen |= bool(decode(text))
        print()
    return 1 if drift_seen else 0


if __name__ == "__main__":
    sys.exit(main())
