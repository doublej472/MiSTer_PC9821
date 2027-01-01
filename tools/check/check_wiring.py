#!/usr/bin/env python3
"""Static wiring check: is everything connected together correctly?

Parsing and cross-references only -- no simulation, no build, no DUT. The generated bench
table is SOURCED and its functions CALLED. Exit status 0 if everything is consistent, 1 otherwise.
"""
import importlib.util
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
FAIL = []
NOTE = []


def check(ok, message):
    print(("  ok   " if ok else "  FAIL ") + message)
    if not ok:
        FAIL.append(message)


def load_generator():
    spec = importlib.util.spec_from_file_location("gb", ROOT / "tools/gen/gen_bench_sources.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def strip_comments_sv(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return re.sub(r"//[^\n]*", "", text)


def _match_paren(text, open_idx):
    depth = 0
    for j in range(open_idx, len(text)):
        c = text[j]
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return j
    return -1


def parse_module_ports(text):
    """Parse ANSI port lists from SV text, handling import clauses and nested parens in #(...)."""
    out = {}
    clean = strip_comments_sv(text)
    for m in re.finditer(r"^\s*module\s+([A-Za-z_]\w*)\b", clean, re.M):
        mname = m.group(1)
        if mname in out:
            continue
        i = m.end()
        while True:
            im = re.match(r"\s*import\b[^;]*;", clean[i:])
            if not im:
                break
            i += im.end()
        pm = re.match(r"\s*#\s*\(", clean[i:])
        if pm:
            close_p = _match_paren(clean, i + pm.end() - 1)
            if close_p < 0:
                continue
            i = close_p + 1
        lm = re.match(r"\s*\(", clean[i:])
        if not lm:
            continue
        open_l = i + lm.end() - 1
        close_l = _match_paren(clean, open_l)
        if close_l < 0:
            continue
        head = clean[open_l + 1:close_l]
        ports, ansi = [], False
        for seg in head.split(","):
            seg = re.sub(r"\[[^\]]*\]", " ", seg)
            seg = seg.split("=", 1)[0]
            words = re.findall(r"[A-Za-z_]\w*", seg)
            if not words:
                continue
            if words[0] in ("input", "output", "inout"):
                ansi = True
                words = words[1:]
            words = [w for w in words if w not in ("wire", "reg", "logic", "signed", "unsigned", "var")]
            ports += words
        out[mname] = ports if ansi else None
    return out


_MOD_PORTS_CACHE = None


def module_ports(name):
    global _MOD_PORTS_CACHE
    if _MOD_PORTS_CACHE is None:
        _MOD_PORTS_CACHE = {}
        for path in sorted((ROOT / "src").rglob("*.sv")):
            for mname, ports in parse_module_ports(path.read_text(errors="ignore")).items():
                _MOD_PORTS_CACHE.setdefault(mname, ports)
    return _MOD_PORTS_CACHE.get(name)


def selftest():
    fails = []
    sample = """
module nested_params import my_pkg::*; #(
    parameter integer SYS_CLOCK_HZ = 0,
    parameter [31:0] DIV = (SYS_CLOCK_HZ > 0) ? (SYS_CLOCK_HZ / 32'd120) : 32'd1,
    parameter [15:0] CNT = 16'(SYS_CLOCK_HZ / 29600)
) (
    input  wire        clk,
    input  wire        reset,
    output reg  [7:0]  dout = 8'd0
);
endmodule
"""
    got = parse_module_ports(sample).get("nested_params")
    if got != ["clk", "reset", "dout"]:
        fails.append(f"nested_params parsed as {got!r}, want ['clk', 'reset', 'dout']")
    for mname, want in (("pc9821_input_remap", "clk"), ("pc9821_kbd", "rst_n"), ("pc9821_fdc", "reset")):
        ports = module_ports(mname)
        if not ports or want not in ports:
            fails.append(f"live module {mname} ports={ports!r} missing {want!r}")
    if fails:
        for f in fails:
            print("SELFTEST FAIL:", f)
        return 1
    print("check_wiring selftest: PASS (nested parens, import clause, and 3 live modules parsed)")
    return 0


if "--selftest" in sys.argv[1:]:
    sys.exit(selftest())

print("== the bench table ==")
gen = load_generator()
TABLE = gen.BENCHES
STANDALONE_BENCHES = {
    "TB_PC9821_BOOT",
    "TB_PC9821_PORTHARNESS",
    "TB_PC9821_USERDISK",
    "TB_PC9821_THROTTLE",
    "TB_PC9821_DMA_SNOOP_THROTTLE",
    "TB_PC9821_VRAM_CODE",
    "TB_PC9821_BOOT_SNAP",
}
EXPECTED_BENCHES = len(TABLE)
declared = {marker.upper() for marker, _claim, _files in TABLE.values()}
on_disk = {q.stem.upper() for q in (ROOT / "tests/pc9821").glob("tb_*.sv")}
unclaimed = sorted(on_disk - declared - STANDALONE_BENCHES)
check(not unclaimed, f"every testbench is claimed by a bench entry or listed standalone (unclaimed: {unclaimed})")
stale = sorted(STANDALONE_BENCHES - on_disk)
check(not stale, f"every standalone row names a real testbench (stale: {stale})")
for name, (marker, claim, files) in sorted(TABLE.items()):
    check(not any("$(" in x for x in [marker, claim] + list(files)),
          f"{name}: no shell substitution in the table (the self-reference bug)")
    check(len(claim.split()) >= 5, f"{name}: states what it proves, as a sentence")
    check(bool(files), f"{name}: declares sources")
    missing = [f for f in files if not (ROOT / f).exists()]
    check(not missing, f"{name}: all {len(files)} source file(s) exist" + (f" (missing {missing})" if missing else ""))
    check((ROOT / f"tests/pc9821/tb_pc9821_{name}.sv").exists(), f"{name}: testbench exists")

print("== the generated file agrees with the table ==")
r = subprocess.run([sys.executable, str(ROOT / "tools/gen/gen_bench_sources.py"), "--check"],
                   capture_output=True, text=True, cwd=ROOT)
check(r.returncode == 0, f"gen_bench_sources.py --check: {r.stdout.strip() or r.stderr.strip()}")

def sh(expr):
    q = subprocess.run(["bash", "-c",
                        f"source tests/pc9821/bench_sources.sh && {expr}"],
                       capture_output=True, text=True, cwd=ROOT)
    return q.returncode, q.stdout.strip(), q.stderr.strip()

rc, names, err = sh("bench_list")
listed = names.split()
check(rc == 0 and len(listed) == EXPECTED_BENCHES, f"bench_list returns {EXPECTED_BENCHES} names (got {len(listed)})")
bench_files = {}
# Query every bench's sources and claim in one bash process (1,000+ separate forks cost ~55 s).
batch_script = (
    "source tests/pc9821/bench_sources.sh || exit 2\n"
    "for n in $(bench_list); do\n"
    "  s=$(bench_sources \"$n\"); s_rc=$?\n"
    "  c=$(bench_claim \"$n\"); c_rc=$?\n"
    "  printf '%s\\0%s\\0%s\\0%s\\0%s\\0' \"$n\" \"$s_rc\" \"$s\" \"$c_rc\" \"$c\"\n"
    "done\n"
)
q = subprocess.run(["bash", "-c", batch_script], capture_output=True, text=True, cwd=ROOT)
check(q.returncode == 0 and not q.stderr.strip(),
      "batched bench_sources.sh query succeeded cleanly"
      + (f" (rc={q.returncode}, stderr={q.stderr.strip()[:120]!r})" if q.returncode or q.stderr.strip() else ""))
parts = q.stdout.split("\0")
rows = {}
for i in range(0, len(parts) - 4, 5):
    rows[parts[i]] = (int(parts[i + 1]), parts[i + 2].strip(), int(parts[i + 3]), parts[i + 4].strip())
for n in listed:
    src_rc, srcs, clm_rc, claim = rows.get(n, (1, "", 1, ""))
    files = srcs.split()
    bench_files[n] = files
    check(src_rc == 0 and bool(files), f"bench_sources {n} returns a file list")
    check(not any(("[" in f or "'" in f) for f in files),
          f"bench_sources {n} returns shell words, not a Python list repr")
    check(all((ROOT / f).exists() for f in files),
          f"bench_sources {n}: every listed file exists")
    check(clm_rc == 0 and len(claim.split()) >= 5 and "['" not in claim and "']" not in claim,
          f"bench_claim {n} returns a sentence, not a list repr "
          f"(a bracket in prose, like [4:1], is fine)")
    check(claim == TABLE[n][1].strip(),
          f"bench_claim {n} returns the table's claim verbatim (no shell expansion)")
print("== the two source lists are used by the tiers they belong to ==")
for n in listed:
    files = bench_files.get(n, [])
    dupes = sorted({f for f in files if files.count(f) > 1})
    check(not dupes, f"bench_sources {n} lists no file twice" + (f" (duplicated {dupes})" if dupes else ""))

zsh = ROOT / "tests/pc9821/z486_rtl.sh"
ztext = zsh.read_text()
m = re.search(r"PC9821_Z486_RTL=\((.*?)\n\)", ztext, re.S)
check(m is not None, "z486_rtl.sh declares PC9821_Z486_RTL as a parenthesised list")
sys_files = re.findall(r"[\w./-]+\.sv", m.group(1)) if m else []
check(len(sys_files) > 30, f"the system list is the whole SoC (found {len(sys_files)} files)")
check(len(sys_files) == len(set(sys_files)),
      "the system list itself lists no file twice")

bench_src = (ROOT / "tools/bench.py").read_text()
bench_live = re.sub(r"#[^\n]*", "", bench_src)
check("gen_bench_sources" in bench_src,
      "tools/bench.py builds from the manifest declared by tools/gen/gen_bench_sources.py")
check("PC9821_Z486_RTL" not in bench_live,
      "the unit-bench build does NOT also pass the whole-system list (that is what "
      "compiled every shared file twice)")
for runner in ["run_boot.sh", "run_userdisk.sh"]:
    rt = (ROOT / "tests/pc9821" / runner).read_text()
    check("PC9821_Z486_RTL" in rt, f"{runner} still builds from the whole-system list")
ph_rt = (ROOT / "tests/pc9821/run_portharness.sh").read_text()
check("pc9821_iobus.sv" in ph_rt and "PC9821_Z486_RTL" not in ph_rt,
      "run_portharness.sh builds the focused pc9821_iobus list (not the whole-system list)")

gen_sh = (ROOT / "tests/pc9821/bench_sources.sh")
check(gen_sh.exists(), "tests/pc9821/bench_sources.sh exists")
if gen_sh.exists():
    text = gen_sh.read_text()
    check("$(" not in text, "bench_sources.sh has no shell substitution (would recurse)")
    for name in TABLE:
        check(f"    {name})" in text, f"bench_sources.sh has an entry for {name}")

print("== every wildcard-instantiated DUT port resolves in its testbench ==")
wc_files = [p for p in sorted((ROOT / "tests/pc9821").glob("*.sv"))]
checked_ports = 0
for p in wc_files:
    raw = p.read_text(errors="ignore")
    live = strip_comments_sv(raw)
    for m in re.finditer(r"\b([a-z_]\w*)\s*(?:#\([^;]*?\))?\s+\w+\s*\((?:[^;]*?,)?\s*\.\*\s*\)", live):
        dut_mod = m.group(1)
        ports = module_ports(dut_mod)
        if ports is None:
            continue
        checked_ports += 1
        missing = [q for q in ports if not re.search(r"(?<![A-Za-z0-9_])" + re.escape(q) + r"(?![A-Za-z0-9_])", live)]
        check(not missing,
              f"{p.name}: every {dut_mod} port has a signal"
              + (f" (no signal for {missing})" if missing else ""))
check(checked_ports >= 7, f"found the wildcard DUT instantiations (checked {checked_ports})")

print("== a bench that declares the real SDRAM controller elaborates it ==")
CLAIM_CRITICAL = {
    "src/memory/sdram.v": "sdram",
    "tests/pc9821/sdram_chip_model.sv": "sdram_chip_model",
}


def sv_modules(text: str) -> dict:
    out = {}
    for m in re.finditer(r"^\s*module\s+([A-Za-z_]\w*)", text, re.M):
        end = text.find("endmodule", m.end())
        out[m.group(1)] = text[m.end():end if end > 0 else len(text)]
    return out


def sv_instantiates(body: str) -> set:
    return set(re.findall(
        r"(?<![A-Za-z0-9_.$])([A-Za-z_]\w*)\s*(?:#\s*\([^;]*?\)\s*)?[A-Za-z_]\w*\s*\(", body))


def sv_macro_instantiates(body: str, macros: dict) -> set:
    out = set()
    for name in re.findall(
            r"`([A-Za-z_]\w*)\s*(?:#\s*\([^;]*?\)\s*)?[A-Za-z_]\w*\s*\(", body):
        out |= macros.get(name, set())
    return out


def sv_defines(text: str) -> dict:
    out: dict = {}
    for m in re.finditer(r"^\s*`define\s+([A-Za-z_]\w*)\s+([A-Za-z_]\w*)\s*$", text, re.M):
        out.setdefault(m.group(1), set()).add(m.group(2))
    return out


def reachable_from(top: str, modules: dict, macros: dict | None = None) -> set:
    seen, work = set(), [top]
    while work:
        cur = work.pop()
        if cur in seen:
            continue
        seen.add(cur)
        body = modules.get(cur, "")
        work.extend((sv_instantiates(body) | sv_macro_instantiates(body, macros or {})) - seen)
    return seen


_claim_critical_benches = 0
for name, (_marker, _claim, files) in sorted(TABLE.items()):
    wanted = {CLAIM_CRITICAL[f]: f for f in files if f in CLAIM_CRITICAL}
    if not wanted:
        continue
    _claim_critical_benches += 1
    modules, macros = {}, {}
    for rel in list(files) + [f"tests/pc9821/tb_pc9821_{name}.sv"]:
        p = ROOT / rel
        if p.suffix in (".sv", ".v") and p.exists():
            text = strip_comments_sv(p.read_text(errors="ignore"))
            modules.update(sv_modules(text))
            for inc in re.findall(r'`include\s+"([^"]+)"', text):
                ip = p.parent / inc
                if ip.exists():
                    for k, v in sv_defines(strip_comments_sv(ip.read_text(errors="ignore"))).items():
                        macros.setdefault(k, set()).update(v)
            for k, v in sv_defines(text).items():
                macros.setdefault(k, set()).update(v)
    reached = reachable_from(f"tb_pc9821_{name}", modules, macros)
    for mod, rel in sorted(wanted.items()):
        check(mod in reached,
              f"{name}: declares {rel} (module {mod}) and instantiates it from its top"
              + ("" if mod in reached else f" -- module {mod} is never instantiated"))
check(_claim_critical_benches >= 5,
      f"found the benches that declare a claim-critical source (checked {_claim_critical_benches})")

print("== shell scripts parse ==")
scripts = sorted(list((ROOT / "tests/pc9821").glob("*.sh")) + list((ROOT / "tools").rglob("*.sh")))
for s in scripts:
    p = subprocess.run(["bash", "-n", str(s)], capture_output=True, text=True)
    check(p.returncode == 0, f"bash -n {s.relative_to(ROOT)}" + (f" -- {p.stderr.strip()[:120]}" if p.returncode else ""))

print("== the gate's own wiring ==")
run_sh = (ROOT / "tests/pc9821/run.sh").read_text()
for needed in ["tools/bench.py --all", "tests/pc9821/run_boot.sh",
               "tests/pc9821/run_z486_suite.sh"]:
    check(needed in run_sh, f"run.sh runs {needed}")

print("== files the tooling depends on ==")
for rel in ["tools/bench.py", "tools/gen/gen_bench_sources.py", "tools/images/build_pack.py",
            "tools/images/check_pack.py", "tests/pc9821/z486_rtl.sh", "tests/pc9821/run_boot.sh",
            "tests/pc9821/run_userdisk.sh", "tests/pc9821/run_portharness.sh",
            "tests/pc9821/tb_pc9821_portharness.sv", "tests/pc9821/bench_sources.sh"]:
    check((ROOT / rel).exists(), f"{rel} exists")

print("== the portharness still emits the machine-readable sweep line ==")
harness = (ROOT / "tests/pc9821/tb_pc9821_portharness.sv").read_text()
check(re.search(r'\$display\("PORT %s,%04x,%04x,%04x,%0d,%0d"', harness) is not None,
      "the harness emits the PORT CSV line the port sweep reads")

print("== no iverilog left in the build path ==")
def strip_comments(text: str, suffix: str) -> str:
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    if suffix in (".sh", ".py", ".txt"):
        text = re.sub(r"(^|\s)#[^\n]*", r"\1", text, flags=re.M)
    return text


def strip_strings(text: str) -> str:
    return re.sub(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'', " ", text)


def py_code_and_strings(text: str):
    import io, tokenize, ast
    code, strings = [], []
    for tok in tokenize.generate_tokens(io.StringIO(text).readline):
        if tok.type == tokenize.COMMENT:
            continue
        if tok.type == tokenize.STRING:
            try:
                strings.append(ast.literal_eval(tok.string))
            except (ValueError, SyntaxError):
                strings.append(tok.string)
            code.append(" ")
            continue
        code.append(tok.string if tok.type != tokenize.NEWLINE else "\n")
    return " ".join(code), strings


OLD_ENGINE = re.compile(r"\biverilog\b|\bvvp\b")
SH_INVOKE = re.compile(r"(?:^|[|&;(]|\$\(|`)[ \t]*(?:[A-Za-z_]\w*=\S+[ \t]+)*(?:iverilog|vvp)\b", re.M)
CMD_LITERAL = re.compile(r"""["'](?:iverilog|vvp)["']""")
live = [q for q in list((ROOT / "tests").rglob("*")) + list((ROOT / "tools").rglob("*"))
        if q.is_file() and q.suffix in (".sh", ".py", ".sv")
        and q.name not in ("check_wiring.py", "check_4state_xlock.py", "check_pal256_altsyncram.py")]
offenders = []
for q in live:
    if q.suffix == ".py":
        py_code, py_strings = py_code_and_strings(q.read_text(errors="ignore"))
        if OLD_ENGINE.search(py_code) or any(s in ("iverilog", "vvp") for s in py_strings):
            offenders.append(q.relative_to(ROOT))
        continue
    code = strip_comments(q.read_text(errors="ignore"), q.suffix)
    if q.suffix == ".sh":
        invoked = bool(SH_INVOKE.search(code))
    else:
        invoked = bool(OLD_ENGINE.search(strip_strings(code)) or CMD_LITERAL.search(code))
    if invoked:
        offenders.append(q.relative_to(ROOT))
check(not offenders,
      f"the build path invokes iverilog/vvp: {offenders}" if offenders
      else "no build-path file invokes iverilog/vvp (comments and claim prose may name it)")
bench_src = (ROOT / "tools/bench.py").read_text()
check('"verilator"' in bench_src,
      "tools/bench.py invokes Verilator (the one bench runner's engine)")

print("== the core's own reset does not leave the core ==")
top = (ROOT / "z486_mister.sv").read_text()
osd_live = strip_comments_sv((ROOT / "src/pc9821/core/pc9821_osd.sv").read_text())
top_osd_inst = re.search(r"\bpc9821_osd\b(?:\s*#\s*\([^;]*?\))?\s+\w+\s*\(((?:(?!\);).)*)\);",
                         strip_comments_sv(top), re.S)
check(re.search(r"assign\s+BUTTONS\s*=\s*2'b00\s*;", top) is not None,
      "z486_mister.sv drives BUTTONS = 2'b00 (the core simulates no button press)")
check("core_soft_reset_req" not in top,
      "z486_mister.sv does not export the CPU's shutdown request as a button")
check(re.search(r"wire\s+reset_req\s*=\s*buttons\[1\]\s*\|\s*hps_reset_req\b", top) is not None
      and re.search(r"\bassign\s+hps_reset_req\s*=\s*status\[0\]\s*;", osd_live) is not None
      and top_osd_inst is not None
      and re.search(r"\.status\s*\(\s*status\s*\)", top_osd_inst.group(1)) is not None
      and re.search(r"\.hps_reset_req\s*\(\s*hps_reset_req\s*\)", top_osd_inst.group(1)) is not None,
      "the framework's own reset_req = buttons[1] | hps_reset_req (status[0] via pc9821_osd) still starts the core's reset wire")

check(re.search(r"\)\s*de10_guest_memory\s*\((?:(?!\);).)*?\.reset\(\s*clk_lost_r\[2\]\s*\),\s*"
                r"\.warm_reset\(\s*rst_top\[T_SDRAM\]\s*&&\s*!pack_load_hold\s*\)", top, re.S) is not None,
      "the SDRAM backend's warm reset is its reset-tree copy rst_top[T_SDRAM] && !pack_load_hold, "
      "and only a lost clock gives it the power-up reset")
check(re.search(r"always\s*@\(posedge clk_sys or negedge pll_locked\)\s*begin\s*if\s*\(!pll_locked\)\s*"
                r"clk_lost_r\s*<=\s*3'b111;\s*else\s*clk_lost_r\s*<=\s*\{clk_lost_r\[1:0\],\s*1'b0\};", top) is not None,
      "clk_lost_r is set by the PLL losing lock and by nothing else")

def code_only(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return re.sub(r'"[^"\n]*"', '""', text)
top_code = code_only(top)
check(re.search(r"pc9821_reset_tree\s*#\(\s*\.N\(T_N\)\s*\)\s*u_reset_tree\s*\(\s*\.clk\(clk_sys\),\s*"
                r"\.reset\(reset_sync_r\[2\]\),\s*\.q\(rst_top\)\s*\)", top_code) is not None,
      "z486_mister.sv's reset tree is loaded from reset_sync_r[2]")
raw_uses = [m.start() for m in re.finditer(r"reset_sync_r\[2\]", top_code)]
check(len(raw_uses) == 4 and re.search(r"\)\s*core\s*\((?:(?!\);).)*?\.reset\s*\(reset_sync_r\[2\]\)",
                                        top_code, re.S) is not None
      and re.search(r"pc9821_disk_change_reset\s+disk_change_reset_gate\s*\((?:(?!\);).)*?"
                    r"\.reset_out\s*\(reset_sync_r\[2\]\)", top_code, re.S) is not None
      and re.search(r"pc9821_mt32pi_link\s*(?:#\s*\([^;]*?\)\s*)?u_mt32pi\s*\((?:(?!\);).)*?\.reset\s*\(reset_sync_r\[2\]\)",
                    top_code, re.S) is not None,
      "reset_sync_r[2] reaches only the top level's reset tree, pc9821_system, the disk-swap "
      "window's reset_out and the MT32-Pi link's reset (found %d uses)" % len(raw_uses))
for path, tree_rx in (("src/pc9821/core/pc9821_system.sv",
                       r"pc9821_reset_tree\s*#\(\s*\.N\(R_N\)\s*\)\s*u_reset_tree\s*\(\s*\.clk\(clk_sys\),\s*\.reset\(reset\)"),
                      ("src/pc9821/core/pc9821_memory_subsystem.sv",
                       r"pc9821_reset_tree\s*#\(\s*\.N\(M_N\)\s*\)\s*u_reset_tree\s*\(\s*\.clk\(clk\),\s*\.reset\(reset\)")):
    code = code_only((ROOT / path).read_text())
    uses = re.findall(r"(?<![.\w$])reset(?![\w$])", code)
    allowed = 4 if path.endswith("pc9821_system.sv") else 2
    sys_extra = (path.endswith("pc9821_system.sv") and
                 re.search(r"pc9821_raster_reseed\s+u_raster_reseed\s*\(\s*\.clk\(clk_sys\),\s*\.reset\(reset\)",
                           code) is not None) or not path.endswith("pc9821_system.sv")
    check(re.search(tree_rx, code) is not None and len(uses) == allowed and sys_extra,
          "%s reads its raw `reset` only at its reset tree%s (found %d uses, expected %d)"
          % (path, ", the memory subsystem's port and the raster re-seed's" if allowed == 4 else "",
             len(uses), allowed))
check(re.search(r"\.pack_load_hold\s*\(\s*pack_load_hold\s*\)", top) is not None,
      "z486_mister.sv connects pc9821_system's pack_load_hold")

system_src = (ROOT / "src/pc9821/core/pc9821_system.sv").read_text()
speaker_assign = re.search(r"assign\s+speaker_out\s*=\s*([^;]*);", system_src)
check(speaker_assign is not None, "pc9821_system.sv assigns speaker_out")
if speaker_assign:
    speaker_rhs = speaker_assign.group(1)
    check(re.search(r"1'b[01]\b", speaker_rhs) is None,
          "pc9821_system.sv does not tie speaker_out to a constant")
    # Tone is PIT channel 1: BANK4@0x4B2B (0x3FDF/0x3FDB alias).
    check("beep_mute" in speaker_rhs and re.search(r"pit_out\d", speaker_rhs) is not None,
          "speaker_out is driven by BOTH the PIT's tone and the system port's mute")
    beeper_tb = (ROOT / "tests/pc9821/tb_pc9821_beeper.sv").read_text()
    norm = lambda t: re.sub(r"\s+", "", t)
    tb_speaker = re.search(r"wire\s+speaker\s*=\s*([^;]*);", beeper_tb)
    check(tb_speaker is not None and norm(tb_speaker.group(1)) == norm(speaker_rhs),
          "pc9821_system's speaker_out is the expression tb_pc9821_beeper proves (channel 1, muted)")
    top_live_src = strip_comments_sv((ROOT / "z486_mister.sv").read_text())
    mix_inst = re.search(r"\bpc9821_audio_mix\s+u_audio_mix\s*\((?:(?!\);).)*\);", top_live_src, re.S)
    check(mix_inst is not None, "z486_mister.sv instantiates pc9821_audio_mix (u_audio_mix)")
    if mix_inst:
        inst = mix_inst.group(0)
        check(re.search(r"\.speaker\s*\(\s*speaker_out_audio\s*\)", inst) is not None
              and re.search(r"\.beep_vol\s*\(\s*beep_vol\s*\)", inst) is not None,
              "the mix's tone is the synchronised speaker_out and its ladder the 0x871E beep_vol")
        check(re.search(r"\.beep_level\s*\(\s*beep_level_code\s*\)", inst) is not None
              and re.search(r"\.snd86_level\s*\(\s*snd86_level_code\s*\)", inst) is not None,
              "the mix's Beeper and PC-9801-86 levels are pc9821_osd's decoded codes")
    tb_live = strip_comments_sv(beeper_tb)
    check(re.search(r"\bpc9821_audio_mix\s+u_mix\s*\((?:(?!\);).)*\.beep_level\s*\(\s*5'd31\s*\)"
                    r"(?:(?!\);).)*\.speaker\s*\(\s*speaker\s*\)", tb_live, re.S) is not None,
          "tb_pc9821_beeper measures the shipped pc9821_audio_mix at the Beeper level's 0 dB")

# Slave IR5 bus mouse: NP2kai io/mouseif.c:135 pic_setirq(0x0d); IR3 FDC: BIOS vector 0x13 ISR.
slave = re.search(r"\.slave_irq\s*\(\s*\{([^}]*)\}\s*\)", system_src)
check(slave is not None, "pc9821_system.sv wires the slave PIC as a .slave_irq({...}) concatenation")
if slave:
    terms = [re.sub(r"\s+", "", t) for t in slave.group(1).split(",")]
    want = [{"cal_irq"}, {"1'b0"}, {"mouse_irq"}, {"int5_irq"}, {"fdc_irq"},
            {"fdc_irq10"}, {"ide_irq"}, {"1'b0"}]
    got = [set(t.split("|")) for t in terms]
    check(got == want,
          f"the slave PIC's IR7..IR0 are calendar, -, mouse, INT5 (OPNA+PCM86), FDC, FDC-2DD, IDE (ATA+CD), - "
          f"(found {terms})")
shares = re.findall(r"\bpc9821_irq_share\s+\w+\s*\(((?:(?!\);).)*)\);", system_src, re.S)
check(any(re.search(r"\.irq_a\s*\(\s*opna_irq\s*\)", s) is not None
          and re.search(r"\.irq_b\s*\(\s*pcm86_irq\s*\)", s) is not None
          and re.search(r"\.irq\s*\(\s*int5_irq\s*\)", s) is not None for s in shares),
      "pc9821_system.sv's pc9821_irq_share takes opna_irq and pcm86_irq and drives int5_irq")
check(any(re.search(r"\.irq_a\s*\(\s*ata_irq\s*\)", s) is not None
          and re.search(r"\.irq_b\s*\(\s*cd_irq\s*\)", s) is not None
          and re.search(r"\.irq\s*\(\s*ide_irq\s*\)", s) is not None for s in shares),
      "pc9821_system.sv's pc9821_irq_share takes ata_irq and cd_irq and drives ide_irq")
# The battery's benches on pc9821_system do not notice most of these when they are cut (IR2 and IR6:
# docs/dev/interrupts.md).
for port, net, what in (
        ("vsync_irq", "gdc_vsync_irq", "the PIC takes the GDC's VSYNC request"),
        ("master_aux_irq", "{mpu_irq,3'b000}", "the MPU's request is the master PIC's IR6"),
        ("p_snoop_valid", "dma_snoop_valid", "a DMA write's snoop crosses to the CPU clock"),
        ("p_snoop_addr", "dma_snoop_addr", "a DMA write's snoop address crosses to the CPU clock"),
        ("snoop_valid", "zc_snoop_valid", "the CPU's caches take the DMA snoop"),
        ("snoop_addr", "zc_snoop_addr", "the CPU's caches take the DMA snoop address"),
        ("a20_enable", "a20_enable", "the I/O bus's A20 gate reaches the CPU")):
    # pc9821_dbg_cpu also has a .vsync_irq port; this row checks the PIC instance only.
    scope = system_src
    if port == "vsync_irq":
        intr = re.search(r"\bpc9821_interrupts\s*#\s*\((?:(?!\);).)*?\)\s*interrupts\s*\(((?:(?!\);).)*)\);", system_src, re.S)
        scope = intr.group(1) if intr else ""
    nets = [re.sub(r"\s+", "", n) for n in re.findall(rf"\.{port}\s*\(([^()]*)\)", scope)]
    check(set(nets) == {net}, f"pc9821_system.sv: {what} (.{port} on {net}; found {nets})")
# A bench on pc9821_opna cannot see what drives its reset: docs/probes/XAUTO2-XE10-IRQS.TXT.
opna_inst = re.search(r"\bpc9821_opna\s*#\s*\((?:(?!\);).)*?\)\s*sound\s*\(((?:(?!\);).)*)\);", system_src, re.S)
opna_rst = opna_inst and re.search(r"\.reset\s*\(([^)]*)\)", opna_inst.group(1))
check(opna_rst is not None and "soft_reboot" in opna_rst.group(1),
      "pc9821_system.sv resets the OPNA on the reboot (soft_reboot in the sound instance's .reset)")

print("== the top level drives the video PLL with the cut-down reconfiguration core ==")
top_live = strip_comments_sv((ROOT / "z486_mister.sv").read_text())
top_inst = sv_instantiates(sv_modules(top_live).get("emu", ""))
check("pll_cfg_hdmi" in top_inst, "z486_mister.sv instantiates pll_cfg_hdmi for the video PLL")
check("pll_cfg" not in top_inst,
      "z486_mister.sv instantiates no full pll_cfg (the video PLL writes only N, M, K and start)")

print("== the framework hears every 24/31 kHz switch, and the UART line follows the OSD mode ==")
nv = re.search(r"\.new_vmode\s*\(\s*([^)]*?)\s*\)", top_live)
vm = re.search(r"\.vmode_31\s*\(\s*([^)]*?)\s*\)", top_live)
check(nv is not None and vm is not None and nv.group(1) == vm.group(1)
      and re.fullmatch(r"[A-Za-z_]\w*", nv.group(1) or "") is not None,
      "hps_io's new_vmode is the net pc9821_video_out's vmode_31 drives "
      f"(new_vmode={nv.group(1) if nv else None!r}, vmode_31={vm.group(1) if vm else None!r})")
txd = re.search(r"assign\s+UART_TXD\s*=\s*([^;]*);", top_live)
dbg_mode = re.search(r"wire\s+uart_debug_mode\s*=\s*\(\s*uart_mode\s*==\s*8'd0\s*\)\s*;", top_live)
rhs = re.sub(r"\s+", "", txd.group(1)) if txd else ""
check(dbg_mode is not None, "uart_debug_mode is uart_mode == 0 (the OSD's None)")
check(rhs.count("debug_uart_tx") == 1 and "uart_debug_mode?debug_uart_tx:1'b1" in rhs
      and "uart_midi_mode?mt32_uart_tx:" in rhs,
      f"UART_TXD carries the MPU (through the MT32-Pi link) in MIDI, the debug UART only in None, and idles high otherwise ({rhs!r})")
link = re.search(r"pc9821_mt32pi_link\s*(?:#\s*\([^;]*?\)\s*)?u_mt32pi\s*\(((?:(?!\);).)*)\);", top_live, re.S)
link_body = re.sub(r"\s+", "", link.group(1)) if link else ""
check(all(s in link_body for s in (".mpu_tx(mpu_uart_tx)", ".uart_midi(uart_midi_mode)", ".uart_tx(mt32_uart_tx)",
                                   ".mpu_present(mt32_mpu_present)", ".user_out(USER_OUT)", ".user_in(USER_IN)"))
      and re.search(r"\.mpu_present\s*\(\s*mt32_mpu_present\s*\)", top_live) is not None,
      "the MT32-Pi link takes the MPU line and UART mode, drives UART_TXD's MIDI leg, the MPU card's "
      "presence and the user port")
gamma = re.search(r"gamma_fast\s+gamma\s*\(((?:(?!\);).)*)\);", top_live, re.S)
gamma_body = re.sub(r"\s+", "", gamma.group(1)) if gamma else ""
check(all(s in link_body for s in (".clk_vid(clk_vid)", ".vid_ce(vid_ce)", ".vid_vs(clean_vs)", ".vid_de(clean_de)",
                                   ".rgb_in({clean_r,clean_g,clean_b})", ".rgb_out(mt32_rgb)",
                                   ".info_req(mt32_info_req)", ".info(mt32_info)"))
      and ".RGB_in(mt32_rgb)" in gamma_body and "#(.SYS_CLOCK_HZ(CLOCK_RATE_HZ))" in re.sub(r"\s+", "", top_live)
      and re.search(r"\.info_req\s*\(\s*info_req\s*\)", top_live) is not None
      and re.search(r"\.input_info_req\s*\(\s*input_info_req\s*\)", top_live) is not None
      and "mt32_info_req" in top_live and "input_info_req" in top_live,
      "the MT32-Pi display mixes at gamma_fast's RGB_in, counted on aligned clean_vs/clean_de in the video "
      "clock, its hold timed by the clk_sys rate, and its popup arbitrates with input "
      "toasts onto hps_io's info bus")

uo = re.findall(r"assign\s+USER_OUT\s*=\s*([^;]*);", top_live)
check(not uo and len(re.findall(r"\.user_out\s*\(\s*USER_OUT\s*\)", top_live)) == 1,
      f"USER_OUT is driven only by the MT32-Pi link (sys/mt32pi.sv parks the pins it does not use; found assigns {uo!r})")

print("== the Memory switch and Boot order fields drive the memory-switch hold on port 0x31 ==")
_sys_live = re.sub(r"//[^\n]*", "", (ROOT / "src/pc9821/core/pc9821_system.sv").read_text())
check(re.search(r"\.msw_hold\(msw_keep\s*\|\|\s*\(\(boot_order_sel\s*!=\s*3'd0\)\s*&&\s*"
                r"\(boot_order_sel\s*!=\s*3'd7\)\)\)", _sys_live) is not None,
      "pc9821_system connects iobus msw_hold to msw_keep || ((boot_order_sel != 0) && (boot_order_sel != 7))")
check(re.search(r"\.text_lines_20\(text_lines_20\)", _sys_live) is not None,
      "pc9821_system connects the Text lines field to the iobus")
check(len(re.findall(r"\.setup_cfg\(setup_cfg\)", _sys_live)) == 2,
      "pc9821_system connects the iobus's setup_cfg to pc9821_cg")
check(re.search(r"\.floppy_mode\(floppy_mode\)", _sys_live) is not None,
      "pc9821_system connects the Floppy mode field to the iobus")
check(re.search(r"wire\s*\[23:0\]\s*setup_cfg;", _sys_live) is not None,
      "pc9821_system's setup_cfg carries the three seed bytes (24 bits)")
_top_live = re.sub(r"//[^\n]*", "", (ROOT / "z486_mister.sv").read_text())
check(re.search(r"\bassign\s+floppy_mode\s*=\s*status\[72:71\]\s*;", osd_live) is not None
      and len(re.findall(r"\.floppy_mode\s*\(\s*floppy_mode\s*\)", _top_live)) == 2,
      "pc9821_osd decodes status[72:71] to floppy_mode and z486_mister passes floppy_mode to pc9821_system")

print()
for n in NOTE:
    print(f"note: {n}")
if FAIL:
    print(f"\nWIRING CHECK: FAIL ({len(FAIL)} problem(s))")
    sys.exit(1)
print("\nWIRING CHECK: PASS (static only -- nothing was simulated)")
