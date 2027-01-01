#!/usr/bin/env python3
"""check_clock_param.py -- every module that needs the clk_sys rate is told it.

The rate parameter is called SYS_CLOCK_HZ in every module of ours and its default is 0, which is no
clock: an instance that forgets it would silently time itself wrongly, in simulation and in Quartus.

Checks: no parameter of ours carries the rate under another name (OLD_NAMES); every SYS_CLOCK_HZ
default is 0; every instance of such a module in z486_mister.sv, src/ and tests/pc9821/ sets
.SYS_CLOCK_HZ(). src/opna is vendored: its instances are checked, its defaults are not, except in
pc9821_opna.sv, which is written here (docs/dev/opna-vendoring.md).

In a bench, an instance whose clock port (.clk or .clk_sys) is driven by an `always #H sig = ~sig` generator
(or .* with a bench clock named clk or clk_sys) must set SYS_CLOCK_HZ to that clock's rate, 1 s / 2H in the file's `timescale` unit, within 0.5 %. The half
period and the parameter value are evaluated from numbers and the file's localparams; an instance whose clock or
value does not evaluate is counted as unchecked, not as a finding, and so is one marked as a time-scaled instance
(SCALED) in a comment between its module name and its ports.

Usage: python3 tools/check/check_clock_param.py [--selftest]     (exit 0 = clean, 1 = a finding)
"""
from __future__ import annotations

import ast
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
NAME = "SYS_CLOCK_HZ"
OLD_NAMES = ("CLK_HZ", "CLK_SYS_HZ", "SYS_HZ", "LOG_CLK_HZ", "SYS_FREQ", "FREQ", "CLK_FREQ", "clk_freq",
             "CLOCK_RATE_HZ", "CLOCK_RATE_KHZ")
_PARAM_TYPE = r"(?:(?:integer|int|longint|unsigned|signed|logic|reg|bit|real|\[[^\]]*\])\s*)*"
PARAM = r"\bparameter\b\s*" + _PARAM_TYPE


def module_params(body: str) -> list[tuple[str, str, int]]:
    """Return (param_name, default_expr, offset_in_body) for every parameter declaration, including comma lists."""
    out: list[tuple[str, str, int]] = []
    # Match ANSI header #(...) parameter declarations and body `parameter ... ;` statements.
    for pm in re.finditer(r"\bparameter\b", body):
        i = pm.end()
        # Scan until top-level ';' or ')' (end of #(...) list).
        depth = 0
        j = i
        while j < len(body):
            c = body[j]
            if c in "([{":
                depth += 1
            elif c in ")]}":
                if depth == 0:
                    break
                depth -= 1
            elif c == ";" and depth == 0:
                break
            j += 1
        chunk = body[i:j]
        # Split chunk on top-level commas; each piece may carry an optional `parameter` or type prefix.
        start = 0
        depth = 0
        parts: list[tuple[str, int]] = []
        for k, c in enumerate(chunk):
            if c in "([{":
                depth += 1
            elif c in ")]}":
                depth -= 1
            elif c == "," and depth == 0:
                parts.append((chunk[start:k], i + start))
                start = k + 1
        parts.append((chunk[start:], i + start))
        for part, base_off in parts:
            # Stop if a subsequent comma item started a new `parameter` or `localparam` (handled by its own outer match).
            if re.match(r"\s*\b(?:parameter|localparam)\b", part):
                break
            m = re.match(r"\s*" + _PARAM_TYPE + r"([A-Za-z_]\w*)\s*=\s*(.+?)\s*$", part, re.S)
            if m:
                out.append((m.group(1), m.group(2).strip(), base_off + m.start(1)))
    return out


def code(text: str) -> str:
    """The text with comments and strings blanked, line numbers kept."""
    return re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"',
                  lambda m: re.sub(r"[^\n]", " ", m.group(0)), text, flags=re.S)


def close(text: str, i: int) -> int:
    depth = 0
    for j in range(i, len(text)):
        depth += (text[j] == "(") - (text[j] == ")")
        if depth == 0:
            return j
    return len(text)


def scan(design: dict[str, str], benches: dict[str, str]) -> tuple[list[str], int, int]:
    """(findings, modules with the parameter, instances seen)."""
    bad: list[str] = []
    rated: set[str] = set()
    design = {p: code(t) for p, t in design.items()}
    benches = {p: code(t) for p, t in benches.items()}
    for path, text in design.items():
        for m in re.finditer(r"\bmodule\s+(\w+)\b(.*?)\bendmodule\b", text, re.S):
            def line(k: int) -> int:
                return text.count("\n", 0, m.start(2) + k) + 1
            params_in_mod = module_params(m.group(2))
            p_hit = next(((val, off) for pname, val, off in params_in_mod if pname == NAME), None)
            if p_hit is not None:
                rated.add(m.group(1))
            if path.startswith("src/opna/") and path != "src/opna/pc9821_opna.sv":
                continue
            if p_hit is not None and not re.fullmatch(r"(?:32'd)?0", p_hit[0]):
                bad.append(f"{path}:{line(p_hit[1])}: {m.group(1)}'s {NAME} default is {p_hit[0]}, want 0")
            for pname, _val, off in params_in_mod:
                if pname in OLD_NAMES:
                    bad.append(f"{path}:{line(off)}: {m.group(1)} names the rate {pname}, want {NAME}")
    if not rated:
        return ["no module declares " + NAME], 0, 0
    seen = 0
    inst = re.compile(r"(?<![\w.$`])(" + "|".join(sorted(rated)) + r")\b(?:\s*(#)\s*\(|\s+\w+\s*(?:\[[^\]]*\]\s*)?\()")
    for path, text in {**design, **benches}.items():
        for m in inst.finditer(text):
            if re.search(r"\bmodule\s+$", text[:m.start()]):
                continue
            seen += 1
            params = text[m.end() - 1:close(text, m.end() - 1)] if m.group(2) else ""
            pm = re.search(r"\." + NAME + r"\s*\(", params)
            arg = params[pm.end():close(params, pm.end() - 1)].strip() if pm else ""
            if not arg or re.fullmatch(r"(?:\d+'[sS]?[dDhHbBoO]\s*)?0+(?:_0+)*", arg):
                bad.append(f"{path}:{text.count(chr(10), 0, m.start()) + 1}: {m.group(1)} is instanced without "
                           f"a non-zero .{NAME}()")
    return bad, len(rated), seen


def rated_modules(design: dict[str, str]) -> set[str]:
    return {m.group(1) for t in design.values()
            for m in re.finditer(r"\bmodule\s+(\w+)\b(.*?)\bendmodule\b", code(t), re.S)
            if any(pname == NAME for pname, _v, _o in module_params(m.group(2)))}


# A bench instance run on purpose at a rate other than its clock's, as a time scale (one cycle is 1/SYS_CLOCK_HZ s),
# carries this in a comment between its module name and its port list; the bench must not time it in ns.
SCALED = "time-scaled instance"
UNIT_S = {"s": 1.0, "ms": 1e-3, "us": 1e-6, "ns": 1e-9, "ps": 1e-12, "fs": 1e-15}


def _eval_node(node: ast.AST, names: dict[str, int | float]) -> int | float:
    if isinstance(node, ast.Expression):
        return _eval_node(node.body, names)
    if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)) and not isinstance(node.value, bool):
        return node.value
    if isinstance(node, ast.Name):
        return names[node.id]
    if isinstance(node, ast.UnaryOp):
        v = _eval_node(node.operand, names)
        if isinstance(node.op, ast.UAdd):
            return +v
        if isinstance(node.op, ast.USub):
            return -v
        raise ValueError("unsupported unary op")
    if isinstance(node, ast.BinOp):
        l = _eval_node(node.left, names)
        r = _eval_node(node.right, names)
        if isinstance(node.op, ast.Add):
            return l + r
        if isinstance(node.op, ast.Sub):
            return l - r
        if isinstance(node.op, ast.Mult):
            return l * r
        if isinstance(node.op, ast.Div):
            # Verilog `/` truncates toward zero when both operands are integer.
            if isinstance(l, int) and isinstance(r, int):
                return int(l / r)
            return float(l) / float(r)
        raise ValueError("unsupported binop")
    raise ValueError("unsupported ast node")


def evaluate(expr: str, names: dict[str, int | float]) -> int | float | None:
    """A Verilog constant expression of numbers, known names, + - * / ( ), or None."""
    e = re.sub(r"\b\d+'[sS]?[dD]\s*", "", expr.strip())
    e = re.sub(r"(?<=\d)_(?=\d)", "", e)
    e = re.sub(r"\b(?:integer|int|real|longint)\s*'\s*", "", e)
    e = re.sub(r"\$rtoi|\$itor|\breal'|\bint'|\blongint'", "", e)
    if not re.fullmatch(r"[\w\s+\-*/().]+", e):
        return None
    try:
        return _eval_node(ast.parse(e, mode="eval"), names)
    except Exception:
        return None


def rate_scan(benches: dict[str, str], rated: set[str]) -> tuple[list[str], int, int]:
    """(findings, instances checked, instances not evaluated) for bench instances whose rate is not their clock's."""
    bad: list[str] = []
    checked = unchecked = scaled = 0
    inst = re.compile(r"(?<![\w.$`])(" + "|".join(sorted(rated)) + r")\s*#\s*\(")
    for path, raw in benches.items():
        text = code(raw)
        ts = re.search(r"`timescale\s+(\d+)\s*(s|ms|us|ns|ps|fs)", raw)
        unit = int(ts.group(1)) * UNIT_S[ts.group(2)] if ts else 1e-9
        names: dict[str, int | float] = {}
        for m in re.finditer(r"\b(?:localparam|parameter)\b[^=;]*?\b(\w+)\s*=\s*([^,;]+)[;,]", text):
            v = evaluate(m.group(2), names)
            if v is not None:
                names[m.group(1)] = v
        clocks: dict[str, float] = {}
        for m in re.finditer(r"\balways\s*#\s*(\(?[^\s;]*?\)?)\s*(\w+)\s*=\s*~\s*\2\s*;", text):
            h = evaluate(m.group(1), names)
            if h:
                clocks[m.group(2)] = 1.0 / (2.0 * h * unit)
        for m in inst.finditer(text):
            if re.search(r"\bmodule\s+$", text[:m.start()]):
                continue
            pend = close(text, m.end() - 1)
            params = text[m.end() - 1:pend]
            ports_open = text.find("(", pend + 1)
            ports = text[ports_open:close(text, ports_open)] if ports_open >= 0 else ""
            line = text.count("\n", 0, m.start()) + 1
            pv = re.search(r"\." + NAME + r"\s*\(", params)
            ck = re.search(r"\.clk(?:_sys)?\s*\(\s*(\w+)\s*\)", ports)
            if not ck and re.search(r"\.\*", ports):   # .* connects the bench's own clk or clk_sys
                ck = re.search(r"\b(clk|clk_sys)\b", " ".join(c for c in clocks if c in ("clk", "clk_sys")))
            if SCALED in raw[m.start():ports_open]:
                scaled += 1
                continue
            if not pv or not ck or ck.group(1) not in clocks:
                unchecked += 1
                continue
            val = evaluate(params[pv.end():close(params, pv.end() - 1)], names)
            if val is None:
                unchecked += 1
                continue
            checked += 1
            hz = clocks[ck.group(1)]
            if abs(val - hz) > 0.005 * hz:
                bad.append(f"{path}:{line}: {m.group(1)} runs on {ck.group(1)}, {hz / 1e6:.4g} MHz, but its {NAME} "
                           f"is {val / 1e6:.4g} MHz")
    return bad, checked, unchecked + scaled


def tree() -> tuple[dict[str, str], dict[str, str]]:
    def read(paths):
        return {str(p.relative_to(ROOT)): p.read_text(errors="replace") for p in sorted(paths)}
    src = [p for p in (ROOT / "src").rglob("*") if p.suffix in (".v", ".sv") and p.relative_to(ROOT).parts[1] != "z486"]
    tests = [p for p in (ROOT / "tests/pc9821").glob("*") if p.suffix in (".v", ".sv", ".svh")]
    return read([ROOT / "z486_mister.sv", *src]), read(tests)


def selftest() -> int:
    leaf = "module leaf #(\n    parameter integer SYS_CLOCK_HZ = 0\n)(input clk);\nendmodule\n"
    top = "module top(input c);\n  leaf #(.W(f(1)), .SYS_CLOCK_HZ(RATE)) u (.clk(c));\nendmodule\n"
    cases = [
        ("clean", leaf, top, 0),
        ("no parameter list", leaf, "module top(input c);\n  leaf u (.clk(c));\nendmodule\n", 1),
        ("another parameter only", leaf, top.replace(", .SYS_CLOCK_HZ(RATE)", ""), 1),
        ("empty connection", leaf, top.replace("(RATE)", "()"), 1),
        ("literal zero", leaf, top.replace("(RATE)", "(0)"), 1),
        ("sized zero", leaf, top.replace("(RATE)", "(32'd0)"), 1),
        ("only in a comment", leaf, top.replace(", .SYS_CLOCK_HZ(RATE)", " /* .SYS_CLOCK_HZ(RATE) */"), 1),
        ("usable default", leaf.replace("= 0", "= 50_000_000"), top, 1),
        ("comma-continued usable default",
         "module leaf #(\n    parameter integer W = 8, SYS_CLOCK_HZ = 50_000_000\n)(input clk);\nendmodule\n", top, 1),
        ("comma-continued old name",
         "module leaf #(\n    parameter integer SYS_CLOCK_HZ = 0, CLK_HZ = 0\n)(input clk);\nendmodule\n", top, 1),
        ("old name", leaf.replace("SYS_CLOCK_HZ = 0", "SYS_CLOCK_HZ = 0,\n    parameter integer CLK_HZ = 0"), top, 1),
        ("instance in a bench", leaf, top, 1),
    ]
    failed = []
    for name, a, b, want in cases:
        bench = {"tests/pc9821/tb.sv": "module tb;\n  leaf u (.clk(1'b0));\nendmodule\n"} if "bench" in name else {}
        if len(scan({"src/a.sv": a, "src/b.sv": b}, bench)[0]) != want:
            failed.append(name)
            print(f"  selftest case failed: {name}")
    rcases = [
        ("rate matches", "`timescale 1ns/1ps\nmodule tb;\n  reg c; always #5 c = ~c;\n  leaf #(.SYS_CLOCK_HZ(100_000_000)) u (.clk(c));\nendmodule\n", 0),
        ("rate from a localparam", "`timescale 1ns/1ps\nmodule tb;\n  localparam integer HZ = 50_000_000;\n  reg c; always #(1e9/HZ/2) c = ~c;\n  leaf #(.SYS_CLOCK_HZ(HZ)) u (.clk(c));\nendmodule\n", 0),
        ("integer division truncates", "`timescale 1ns/1ps\nmodule tb;\n  localparam integer C = 11;\n  reg c; always #(C/2) c = ~c;\n  leaf #(.SYS_CLOCK_HZ(90_000_000)) u (.clk(c));\nendmodule\n", 1),
        ("rate twice the clock", "`timescale 1ns/1ps\nmodule tb;\n  reg c; always #10 c = ~c;\n  leaf #(.SYS_CLOCK_HZ(100_000_000)) u (.clk(c));\nendmodule\n", 1),
        ("rate in ps units", "`timescale 1ps/1ps\nmodule tb;\n  reg c; always #5000 c = ~c;\n  leaf #(.SYS_CLOCK_HZ(50_000_000)) u (.clk(c));\nendmodule\n", 1),
    ]
    for name, b, want in rcases:
        if len(rate_scan({"tests/pc9821/tb.sv": b}, {"leaf"})[0]) != want:
            failed.append(name)
            print(f"  selftest case failed: {name}")
    print(f"check_clock_param --selftest: {'FAIL' if failed else 'PASS'} ({len(cases) + len(rcases)} cases)")
    return 1 if failed else 0


def main() -> int:
    if "--selftest" in sys.argv[1:]:
        return selftest()
    design, benches = tree()
    bad, modules, instances = scan(design, benches)
    rbad, checked, unchecked = rate_scan(benches, rated_modules(design))
    bad += rbad
    for b in bad:
        print("  " + b)
    print(f"check_clock_param: {'FAIL' if bad else 'PASS'} ({modules} modules take {NAME}, {instances} instances, "
          f"{len(bad)} finding(s); bench rates: {checked} checked against their clock, {unchecked} not evaluated)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
