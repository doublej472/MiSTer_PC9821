#!/usr/bin/env python3
"""Check every testbench's STRUCTURE and VERDICT, statically.

No simulation, no build. Per bench it requires:

  1  a WHAT THIS PROVES banner whose text matches the manifest word for word
  2  a bound: a watchdog, or a cycle-limited run
  3  a verdict that cannot pass silently -- a failing run must exit non-zero, and a
     passing one must not also print a failure (Verilator's $finish returns from the
     process rather than aborting it, so a bare trailing $fatal runs after a PASS)
  4  the PASS marker the manifest declares, printed exactly
  5  the standard sections: WHAT THIS PROVES, DUT, CHECKS, VERDICT

Exit status 0 if every bench conforms. There is no tolerated-debt list: every bench
meets every rule, so any problem fails (a ledger, if one is ever needed again, must be
shrink-only and fail on an entry that is no longer true).

Usage:
  tools/testing/check_tests.py            check every bench against the rules above
  tools/testing/check_tests.py --selftest plant the verdict shapes rule 3 exists to reject and
                                  require each to be caught, then re-check the real tree
"""
import importlib.util
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
TB_DIR = ROOT / "tests/pc9821"

SILENT_PASS = re.compile(r'if\s*\(\s*errors\s*==\s*0\s*\)\s*\$display', re.S)
SILENT_FINISH = re.compile(
    r'\$display\s*\(\s*"[^"]*FAIL[^"]*"[^;]*\)\s*;\s*\n'
    r'(?:\s*end\s*\n)?'
    r'\s*\$finish\s*;', re.S)
BARE_TRAILING_FATAL = re.compile(r"\$finish;\s*\n\s*end\s*\n\s*\$fatal\s*\(", re.S)
HARD_FAIL = re.compile(r"\$fatal\s*\(\s*1\s*[,)]", re.S)
WD_DELAY = r"#\s*(?:[\d_]+(?:\.\d+)?\s*(?:fs|ps|ns|us|ms|s)?|\([^;\n]*\))\s*;"
WD_CYCLE = (r"(?:repeat\s*\([^;\n]*\)\s*@\s*\([^;\n]*\)\s*;"
            r"|for\s*\([^;\n]*;[^;\n]*;[^;\n]*\)\s*@\s*\([^;\n]*\)\s*;)")
WD_PAT = re.compile(rf"(?:{WD_DELAY}|{WD_CYCLE})[\s\S]{{0,240}}?\$fatal")
ERR_INC = re.compile(
    r"(?:\+\+|\b(?:err\w*|fail\w*|bad\w*|mism\w*|n_err\w*|n_bad\w*)\s*=\s*"
    r"(?:err\w*|fail\w*|bad\w*|mism\w*|n_err\w*|n_bad\w*)\s*\+)", re.I)

SECTIONS = ["WHAT THIS PROVES", "DUT", "CHECKS", "VERDICT"]
OPTIONAL_SECTIONS = ["STIMULUS"]


def _strip_watchdogs(src: str) -> str:
    """Strip pure watchdog `initial` blocks so a watchdog alone cannot satisfy rule 3."""
    out, pos = [], 0
    for m in re.finditer(r"\binitial\b", src):
        if m.start() < pos:
            continue
        i = m.end()
        while i < len(src) and src[i].isspace():
            i += 1
        if re.match(r"begin\b", src[i:i + 6]):
            depth, end = 0, len(src)
            for bm in re.finditer(r"\b(begin|end)\b", src[i:]):
                depth += 1 if bm.group(1) == "begin" else -1
                if depth == 0:
                    end = i + bm.end()
                    break
        else:
            semi = src.find(";", i)
            end = len(src) if semi < 0 else semi + 1
        blk = src[m.start():end]
        if ("==== VERDICT ====" not in blk and "$finish" not in blk
                and ": PASS" not in blk and WD_PAT.search(blk)):
            out.append(src[pos:m.start()])
            pos = end
    out.append(src[pos:])
    return "".join(out)


def _has_silent_fail_branch(verdict_src: str) -> bool:
    """True if any FAIL $display in verdict_src exits without $fatal and without counting an error."""
    v = re.sub(r"//[^\n]*", "", re.sub(r"/\*.*?\*/", "", verdict_src, flags=re.S))
    for m in re.finditer(r'\$display\s*\(\s*"[^"]*FAIL[^"]*"[^;]*;', v):
        tail = v[m.end():]
        stop = re.search(r"\$fatal\s*\(\s*1\s*[,)]|\bend\b|\belse\b|\$finish\b", tail)
        if stop and stop.group(0).startswith("$fatal"):
            continue
        before_raw = v[max(0, m.start() - 160):m.start()]
        bcut = max(before_raw.rfind("begin"), before_raw.rfind("else"))
        before = before_raw[bcut:] if bcut >= 0 else before_raw
        after = tail[:stop.start()] if stop else tail[:160]
        if not ERR_INC.search(before + after):
            return True
    return False

def load_table():
    spec = importlib.util.spec_from_file_location("gb", ROOT / "tools/gen/gen_bench_sources.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    table = {n: (v[0], v[1]) for n, v in mod.BENCHES.items()}
    for n in mod.INTEGRATED:
        table[n] = (None, None)
    return table


def _while_conditions(code: str) -> list[str]:
    out = []
    for m in re.finditer(r"\bwhile\s*\(", code):
        depth = 1
        i = m.end()
        while i < len(code) and depth > 0:
            if code[i] == "(":
                depth += 1
            elif code[i] == ")":
                depth -= 1
            i += 1
        if depth == 0:
            out.append(code[m.end():i - 1])
    return out


def check_bench(name, marker, manifest_claim, src):
    problems = []

    if "==== WHAT THIS PROVES ====" not in src:
        problems.append(("banner-absent", "no 'WHAT THIS PROVES' banner"))

    verdict_idx = src.find("==== VERDICT ====")
    pre_verdict = src[:verdict_idx] if verdict_idx >= 0 else src
    no_wd = _strip_watchdogs(src)
    has_watchdog = (no_wd != src) or (WD_PAT.search(pre_verdict) is not None)
    code_only = re.sub(r"//[^\n]*", "", re.sub(r"/\*.*?\*/", "", src, flags=re.S))
    has_unbounded_wait = re.search(r"\bwait\s*\(", code_only) is not None
    has_unbounded_while = any(
        "<" not in cond and ">" not in cond
        for cond in _while_conditions(code_only)
    )
    cycle_bounded = (
        not has_unbounded_wait
        and not has_unbounded_while
        and re.search(
            rf"repeat\s*\(\s*[\d_'eE]+\s*\)\s*@\s*\(\s*posedge"
            rf"|tb_cycle\s*<\s*budget"
            rf"|while\s*\([^)]*<\s*(?:budget|[\d_]+)"
            rf"|for\s*\(\s*\w+\s*=[^;]*;\s*\w+\s*<\s*(?:[\w']+\s*\+\s*)?[\d_']{{4,}}\s*;"
            rf"[^)]*\)[\s\S]{{0,300}}?@\s*\("
            rf"|for\s*\(\s*\w+\s*=[^;]*;\s*\w+\s*<\s*(?:[\w']+\s*\+\s*)?[\d_']{{4,}}\s*;"
            rf"[^)]*\)\s*@\s*\("
            rf"|\binitial\s+begin\s+{WD_DELAY}", src) is not None
    )
    if not (has_watchdog or cycle_bounded):
        problems.append(("bound", "no bound: neither a watchdog nor a cycle-limited run"))
    wait_pos = code_only.find("wait (")
    if wait_pos < 0:
        wait_pos = code_only.find("wait(")
    bounds = [m.start() for m in re.finditer(r"repeat\s*\(|tb_cycle\s*<", code_only)]
    bound_pos = bounds[-1] if bounds else -1
    early_wait = wait_pos >= 0 and bound_pos >= 0 and wait_pos < bound_pos and not has_watchdog

    verdict_pos = no_wd.find("==== VERDICT ====")
    verdict_src = no_wd[verdict_pos:] if verdict_pos >= 0 else no_wd
    fail_display_in_verdict = re.search(r'\$display\s*\(\s*"[^"]*FAIL[^"]*"', verdict_src) is not None

    if BARE_TRAILING_FATAL.search(src):
        problems.append(("bare-trailing-fatal",
                         "verdict ends with a bare trailing $fatal: a PASS would also "
                         "print FAIL(0 errors), and a failure would exit 0"))
    elif SILENT_PASS.search(src):
        problems.append(("silent-pass",
                         "CAN PASS SILENTLY: `if (errors == 0) $display(PASS)` with no $fatal"))
    elif (SILENT_FINISH.search(src) or _has_silent_fail_branch(verdict_src)
          or (fail_display_in_verdict and not HARD_FAIL.search(verdict_src))):
        problems.append(("silent-pass",
                         "CAN PASS SILENTLY: a FAIL $display followed by $finish, with no "
                         "$fatal on that path (the process exits 0)"))
    elif not HARD_FAIL.search(no_wd):
        problems.append(("no-fatal",
                         "no $fatal(1, ...) outside the watchdog: a failing run would not exit non-zero"))

    if f'"{marker}: PASS"' not in src:
        problems.append(("marker", f"does not print the declared marker '{marker}: PASS'"))

    if manifest_claim:
        body = re.sub(r"\s+", " ", src)
        if re.sub(r"\s+", " ", manifest_claim) not in body:
            problems.append(("claim", "its WHAT THIS PROVES text does not match the manifest's claim"))

    pos = [src.find(f"==== {s} ====") for s in SECTIONS]
    missing = [s for s, q in zip(SECTIONS, pos) if q < 0]
    if missing:
        problems.append(("banner", "missing section banner(s): " + ", ".join(missing)))
    elif pos != sorted(pos):
        problems.append(("banner-order", "section banners are out of order"))
    no_stimulus = not any(src.find(f"==== {o} ====") >= 0 for o in OPTIONAL_SECTIONS)

    return problems, early_wait, no_stimulus


SELFTEST_MARKER = "TB_PC9821_SELFTEST"
SELFTEST_CLAIM = "a planted bench: the claim line the checker must find verbatim"


def _planted_bench(verdict: str, *, bound: bool = True, claim: bool = True,
                   sections: bool = True, watchdog_src: str | None = None) -> str:
    if watchdog_src is not None:
        watchdog = watchdog_src
    elif bound:
        watchdog = ("initial begin\n"
                    "  #(20_000_000);\n"
                    "  $fatal(1, \"timeout\");\n"
                    "end\n")
    else:
        watchdog = ""
    return ("`timescale 1ns/1ps\n"
            "// ==== WHAT THIS PROVES ====\n"
            + (f"// {SELFTEST_CLAIM}\n" if claim else "")
            + ("// ==== DUT ====\n  // ==== CHECKS ====\n" if sections else "")
            + "module tb;\n"
              "  integer fails = 0;\n"
            + watchdog + verdict + "endmodule\n")


def _cases() -> list:
    marker = f'"{SELFTEST_MARKER}: PASS"'
    good = ("  // ==== VERDICT ====\n"
            f"  if (fails == 0) begin\n    $display({marker});\n  end else begin\n"
            "    $display(\"  FAIL: %0d mismatches\", fails);\n"
            "    $fatal(1, \"FAIL (%0d)\", fails);\n  end\n  $finish;\n")
    silent_bare = ("  // ==== VERDICT ====\n"
                   f"  if (fails == 0) $display({marker});\n"
                   "  if (fails != 0) $display(\"  FAIL: %0d mismatches\", fails);\n"
                   "  $finish;\n")
    silent_wrapped = ("  // ==== VERDICT ====\n"
                      f"  if (fails == 0) begin\n    $display({marker});\n  end\n"
                      "  if (fails != 0) begin\n"
                      "    $display(\"  FAIL: %0d mismatches\", fails);\n  end\n"
                      "  $finish;\n")
    trailing_fatal = ("  // ==== VERDICT ====\n"
                      f"  if (fails == 0) begin\n    $display({marker});\n    $finish;\n  end\n"
                      "  $fatal(1, \"FAIL (%0d failures)\", fails);\n")
    silent_nonadj = ("  // ==== VERDICT ====\n"
                     f"  if (fails == 0) begin\n    $display({marker});\n  end else begin\n"
                     "    $display(\"  FAIL: %0d mismatches\", fails);\n"
                     "    $display(\"  done\");\n"
                     "  end\n  $finish;\n")
    no_fatal = ("  // ==== VERDICT ====\n"
                f"  if (fails == 0) $display({marker});\n  $finish;\n")
    wrong_marker = ('  // ==== VERDICT ====\n'
                    '  if (fails == 0) $display("TB_PC9821_OTHER: PASS");\n'
                    '  else $fatal(1, "FAIL");\n  $finish;\n')
    mixed_silent = ("  // ==== VERDICT ====\n"
                    f"  if (fails == 0) begin\n    $display({marker});\n  end else if (fails == 1) begin\n"
                    "    $display(\"  FAIL: single mismatch\");\n  end else begin\n"
                    "    $fatal(1, \"FAIL (%0d)\", fails);\n  end\n  $finish;\n")
    unit_wd = "initial begin\n  #400ms;\n  $fatal(1, \"timeout\");\nend\n"
    repeat_wd = "initial begin\n  repeat (100000) @(posedge clk);\n  $fatal(1, \"timeout\");\nend\n"
    for_wd = "initial begin\n  for (wd = 0; wd < 100000; wd = wd + 1) @(posedge clk);\n  $fatal(1, \"timeout\");\nend\n"
    return [
        ("the correct verdict (the control)", set(), good, {}),
        ("a FAIL $display then $finish", {"silent-pass"}, silent_bare, {}),
        ("the same FAIL $display inside begin/end", {"silent-pass"}, silent_wrapped, {}),
        ("a FAIL $display with intermediate line then $finish", {"silent-pass"}, silent_nonadj, {}),
        ("mixed silent-FAIL arm plus $fatal arm", {"silent-pass"}, mixed_silent, {}),
        ("a bare trailing $fatal", {"bare-trailing-fatal"}, trailing_fatal, {}),
        ("no $fatal(1, ...) outside watchdog", {"no-fatal"}, no_fatal, dict(bound=True)),
        ("no $fatal(1, ...) outside time-unit watchdog", {"no-fatal"}, no_fatal, dict(watchdog_src=unit_wd)),
        ("no $fatal(1, ...) outside repeat watchdog", {"no-fatal"}, no_fatal, dict(watchdog_src=repeat_wd)),
        ("no $fatal(1, ...) outside for-loop watchdog", {"no-fatal"}, no_fatal, dict(watchdog_src=for_wd)),
        ("no $fatal(1, ...) at all", {"bound", "no-fatal"}, no_fatal, dict(bound=False)),
        ("no bound", {"bound"}, good, dict(bound=False)),
        ("reset repeat does not excuse unbounded while", {"bound"},
         "  initial begin repeat (4) @(posedge clk); while (!ready) @(posedge clk); end\n" + good,
         dict(bound=False)),
        ("a marker that is not the manifest's", {"marker"}, wrong_marker, {}),
        ("a missing section banner", {"banner"}, good, dict(sections=False)),
        ("a banner with no claim under it", {"claim"}, good, dict(claim=False)),
    ]


def selftest() -> int:
    cases = _cases()
    failures = []
    for label, want, verdict, flags in cases:
        src = _planted_bench(verdict, **flags)
        found, _early, _no_stim = check_bench("planted", SELFTEST_MARKER, SELFTEST_CLAIM, src)
        got = {cls for cls, _msg in found}
        if got != want:
            failures.append(f"{label}: expected {sorted(want) or 'no problem'}, the checker "
                            f"reported {sorted(got) or 'no problem'}")
    if failures:
        print("TEST STRUCTURE SELFTEST: FAIL")
        for f in failures:
            print(f"  - {f}")
        return 1
    print(f"TEST STRUCTURE SELFTEST: PASS ({len(cases)} planted bench(es): every rejected "
          f"shape was caught and the correct verdict was accepted)")
    print("   the real tree must also stay clean (that is the other half of a selftest):")
    return check_tree(load_table(), quiet=True)


def main() -> int:
    if "--selftest" in sys.argv:
        return selftest()
    return check_tree(load_table())


def check_tree(table: dict, quiet: bool = False) -> int:
    problems = {}
    NOTE = []

    def note(name, cls, msg):
        problems.setdefault(name, []).append((cls, msg))

    integrated_claims = {
        "boot": "The diagnostic pack boots through the real CPU, memory and I/O path and "
                "reaches its own result marker.",
        "portharness": "A script of port operations runs against the real I/O bus and prints "
                       "one machine-readable line per access with its cycle; a failed "
                       "expectation exits non-zero and an unknown op is reported rather than "
                       "ignored.",
        "throttle": "The OSD CPU Speed throttle slows the CPU and only the CPU, through the real CPU, bridge, memory and I/O path: at 33, 25, 16, 12, 8, 6, 4, 1 and 0.5 MHz a 4096-iteration INC/DEC/JNZ takes the clock ratio times its full-speed time (within 3%), a 12288-dword REP STOSD takes at least one throttled CPU edge per dword (the throttle acts inside the REP, which an instruction-boundary throttle cannot), every timed interval (the REP STOSD, a DEC/JNZ and the INC/DEC/JNZ) is its CPU-edge count at the rate the OSD label names (hard-coded from CONF_STR, not read from pc9821_cpu_throttle's rate table), and the guest's architectural results - a data-dependent checksum over the region re-read after a whole-L1 flush, and the region itself - are identical at every setting, with a CPU reset, an I/O read, burst line fills (their first beat in the CPU clock that accepts the read, once a CPU clock is longer than the memory's latency), the 0x043F flush, an INTA and a code fetch from the absent ROM area (its #UD taken at DC00:0000) all crossing the gated-clock bridge on the way; and at every setting an IRQ0 the 8259 raises a few platform cycles after it acknowledges IRQ2 (its INT low for less than one throttled CPU clock) is still taken once the IRQ2 handler's IRET sets IF (a 486 samples INTR as a level, so INTR need not be seen low between two requests).",
        "dma_snoop_throttle": "TB_PC9821_DMA_SNOOP_THROTTLE: DMA writes accepted by the backend inside a gated (cpu_ce=0) CPU run still invalidate every line they land in - one FDC byte held for the next enabled edge, then TWO back-to-back bytes of a software-request channel-0 transfer in ONE disabled run, each into a different cached line, with both re-reads coherent. It runs the REAL pc9821_system (real z486, real gated cpu_clk, real bridge, real iobus/FDC/uPD71071) at a 90 MHz clk_sys and OSD CPU Speed = 1 MHz, so a disabled run spans the uPD71071's ~8-cycle byte cadence: a one-deep snoop hold would let the second accept replace the first address and leave the first line stale, and the bench also asserts no write was accepted while the bridge held a snoop or owed the CPU its rest edge (the back-pressure). A third phase runs at 8 MHz (+sel3=N picks another setting): an unpaced 1024-byte FDC READ DATA burst on channel 3 while the guest loops a store, a DMAC status read and a marker OUT, and the CPU's longest gap between two passes inside the burst must stay within one 2HD byte time (16 us, the uPD765A's 500 kbit/s MFM rate) - with a snoop on every CPU edge the CPU stalls for the whole burst - with all 1024 bytes snooped and terminal count reached.",
        "boot_snap": "The boot tier's sequence (tb_pc9821_boot.sv: the diagnostic pack through the real CPU, memory and I/O path to its result marker, then a warm reset) with no timing controls, so Verilator builds it --savable and tests/pc9821/snap_main.cpp owns the clock: a run restored from a snapshot taken when CPU_RUN is released, or in the middle of POST, ends in the same model state, byte for byte, as the uninterrupted run (tests/pc9821/run_boot_snap.sh compares the two).",
        "vram_code": "TB_PC9821_VRAM_CODE: Code the CPU runs from a graphics window executes the bytes the window holds now, through the REAL pc9821_system (real z486, gated cpu_clk, bus bridge, memory map, GVRAM arbiter, GRCG, graphics GDC and PEGC) at a 90 MHz clk_sys with the production cache sizes: a routine called far, then changed behind the CPU by an 0xA6 access-page write, a GDC WRITE, a GRCG TDW store that fans its tiles into planes R and E, or a PEGC bank write in 256-colour mode, returns the new bytes' value on the next call, and a routine at the PEGC linear window 0xF00000 called far in protected mode returns the bytes last stored through the packed bank at A800, also across a close and reopen of the window at 0xE0102 bit 0, while byte reads there return the same bytes, FF with the window closed, and a store there with it closed is dropped (NP2kai mem/memvga.c memvgaf_rd8 and memvgaf_wr8) (NP2kai fetches through the same window functions as a data read and has no code cache, i386c/cpumem.c memp_read8_codefetch), at Full, 33, 25 and 16 MHz under both OSD CPU IO port timing modes; the data reads across those changes - the GDC's painted word, reads alternating between the pages, a GRCG TCR read-compare-write loop and its re-read, REP MOVSW, REPE CMPSW, REPNE SCASW and unaligned and dword-split reads after a page change - return the values NP2kai's window model gives; a 256-pass K7L loop and the 512-byte K7 run from A800:0000 never take longer than the Xe10's fastest capture of the same binaries (docs/probes/XAUTO2-XE10-IOK.TXT rows K7L_A8 and K7_A8, net of their control rows); and at Full and 33 MHz 512 word loads at 0xF00100 and 512 at A800:0100 never take longer than the Xe10's PAR_2PA and PKRS rows (docs/probes/XE10Y-XE10-RUN3-APER2.TXT, docs/probes/XE10Y-XE10-PKAB_N.TXT).",
        "userdisk": 'The AUTHENTIC firmware against a user IDE image reaches the IPL at 1FC0:0000, and before that it passes the CG-window configuration record asserted by the ITF\'s own writes (no repair store at 0x811, the accept-only stage 0x05). That is a control-flow criterion and cannot see wrong sector data; this is the only tier that exercises the disk at all, it is skipped when PC98_USERDISK is unset, and its instruments run during the run rather than on a timeout path.',
    }
    for name, entry in sorted(table.items()):
        marker = entry[0] or f"TB_PC9821_{name.upper()}"
        manifest_claim = entry[1] or integrated_claims.get(name)
        path = TB_DIR / f"tb_pc9821_{name}.sv"
        if not path.exists():
            note(name, "no-such-bench", "no such testbench")
            continue
        src = path.read_text()
        found, early_wait, no_stimulus = check_bench(name, marker, manifest_claim, src)
        for cls, msg in found:
            note(name, cls, msg)
        if early_wait:
            NOTE.append(f"{name}: a `wait (` precedes the last cycle bound with no "
                        f"watchdog -- verify by reading that a bounded sibling covers it")
        if no_stimulus:
            NOTE.append(f"{name}: no separate STIMULUS section (the DUT is driven "
                        f"inline in the run block)")

    fatal = {name: [msg for _cls, msg in found] for name, found in problems.items()}

    width = max(len(n) for n in table) if table else 10
    if not quiet:
        for name in sorted(table):
            state = "PROBLEM" if name in fatal else "ok"
            print(f"{name:<{width}}  {state}")
            for msg in fatal.get(name, []):
                print(f"{'':<{width}}    - {msg}")

    if not quiet:
        print()
        for n in NOTE:
            print(f"note: {n}")
    for name in sorted(fatal):
        if quiet:
            for msg in fatal[name]:
                print(f"{name}: PROBLEM - {msg}")
    if fatal:
        print(f"TEST STRUCTURE: FAIL ({len(fatal)} bench(es) with problems)")
        return 1
    print(f"TEST STRUCTURE: PASS ({len(table)} benches, all clean)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
