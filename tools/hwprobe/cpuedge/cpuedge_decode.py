#!/usr/bin/env python3
"""cpuedge_decode.py - decode a CPUEDGE capture: one answer per case, against z486
(todo/capture-pending/cpuedge-core-recapture.md).

    cpuedge_decode.py CAPTURE.TXT              each row's answer, z486's, and the references'
    cpuedge_decode.py --compare A.TXT B.TXT    the two captures' answers side by side (core vs machine)
    cpuedge_decode.py --expect                 the z486 table as text (docs/probes/core/CPUEDGE-Z486-EXPECT.txt)
    cpuedge_decode.py --selftest               the classifiers on planted rows; the committed core
                                               capture decodes to the z486 table; the .txt is current

An answer is the row reduced to what the case asks (the vector and error code, where the fault was
taken, what was pushed or written), with the PSP-dependent values (segments, the test stack's
addresses) taken out, so two runs or two machines compare directly. Groups H-O are trial tables:
each trial's inputs are read from cpuedge.asm itself (its TE tables, TROW rows and FLAGS lists), and
its answer is "--" and EAX EBX ECX EDX FLAGS, or the vector taken and EAX EBX ECX EDX at the handler
and the pushed IP. z486's answers are the core's capture docs/probes/core/CPUEDGE-CORE-r6-c3ef0e7b-s5.TXT
(z486 fork e6a6ae3; the vendored z486 answers A, K, M, R-DB-FRAME, I-DAA and I-DAS
as the Xe10 does, and a core capture of it replaces this one,
todo/capture-pending/cpuedge-core-recapture.md); for groups A-G and P-R they are also written out in
Z486 below, and the selftest holds the two together. REFS is what the Intel manual and the other
models say where todo/capture-pending/cpuedge-core-recapture.md names them.
"""
from __future__ import annotations

import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
CORE_CAPTURE = os.path.join(REPO, "docs", "probes", "core", "CPUEDGE-CORE-r6-c3ef0e7b-s5.TXT")
EXPECT_FILE = os.path.join(REPO, "docs", "probes", "core", "CPUEDGE-Z486-EXPECT.txt")
ASM = os.path.join(HERE, "cpuedge.asm")

TEST_SP = 0xF700
A_TARGET = 0x1F800
PAT = "A5A5A5A5"
EC_VECTORS = {8, 10, 11, 12, 13, 14, 17}
NAMES = {0x00: "#DE", 0x06: "#UD", 0x08: "#DF", 0x0A: "#TS", 0x0B: "#NP", 0x0C: "#SS",
         0x0D: "#GP", 0x0E: "#PF"}
R_NAMES = {**NAMES, 0x01: "#DB", 0x30: "INT 30h"}

# what z486 (fork e6a6ae3, the core capture's) answers in groups A-G and P-R: the core capture decoded
# (the selftest proves it)
Z486 = {
    "A-RM-JMPN": "#GP at the fetch (pushed IP = the target), pushed 0",
    "A-RM-CALLN": "#GP at the fetch (pushed IP = the target), pushed 4",
    "A-RM-JMPF": "#GP at the fetch (pushed IP = the target), pushed 0",
    "A-RM-CALLF": "#GP at the fetch (pushed IP = the target), pushed 8",
    "A-V86-JMPN": "#GP(0000) at the fetch (pushed IP = the target), pushed 0",
    "A-V86-CALLN": "#GP(0000) at the fetch (pushed IP = the target), pushed 4",
    "A-V86-JMPF": "#GP(0000) at the fetch (pushed IP = the target), pushed 0",
    "A-V86-CALLF": "#GP(0000) at the fetch (pushed IP = the target), pushed 8",
    "E-RM-DS-SP2": "no fault, SP=FFFE, [SP..SP+3]=2143EEEE",
    "E-RM-FS-SP2": "no fault, SP=FFFE, [SP..SP+3]=6587EEEE",
    "E-RM-EAX-SP2": "#SS at the push",
    "E-RM-DS-SP4": "no fault, SP=0000, [SP..SP+3]=21430000",
    "E-V86-DS-SP2": "no fault, SP=FFFE, [SP..SP+3]=2143EEEE",
    "E-V86-FS-SP2": "no fault, SP=FFFE, [SP..SP+3]=6587EEEE",
    "E-V86-EAX-SP2": "#SS(0000) at the push, [FFFE..0001]=EEEEEEEE",
    "E-V86-DS-SP4": "no fault, SP=0000, [SP..SP+3]=21430000",
    "F-286-U1357": "upper halves KEPT (EAX ECX EDX EBX EBP ESI EDI = 1357, ESP = 0000), EFLAGS 00000002",
    "F-286-U0000": "upper halves ZERO (EAX ECX EDX EBX EBP ESI EDI = 0000, ESP = 0000), EFLAGS 00000002",
    "G-REPNE-SCASB": "#PF, FLAGS = the instruction's start, 1 element done",
    "G-REPNE-SCASW-DF1": "#PF, FLAGS = the instruction's start, 1 element done",
    "G-REPE-CMPSB": "#PF, FLAGS = the instruction's start, 1 element done",
    "G-REPNE-CMPSB": "#PF, FLAGS = the instruction's start, 1 element done",
    "B-JMP-TSS-OK": "switched (TR 0038), the old TSS stored (selectors as dwords)",
    "B-JMP-TSS": "#TS(0040) at the instruction, the old TSS untouched,"
        " the target TSS left available, pushed RF=1",
    "B-JMP-GATE": "#TS(0040) at the instruction, the old TSS untouched,"
        " the target TSS left available, pushed RF=1",
    "B-CALL-TSS": "#TS(0040) at the instruction, the old TSS untouched,"
        " the target TSS left available, pushed RF=1",
    "B-CALL-GATE": "#TS(0040) at the instruction, the old TSS untouched,"
        " the target TSS left available, pushed RF=1",
    "B-INT-GATE": "#TS(0040) at the instruction, the old TSS untouched,"
        " the target TSS left available, pushed RF=1",
    "B-IRET-NT": "#TS(0048) at the instruction,"
        " the old TSS stored (selectors as dwords), pushed RF=1",
    "B-IRET-NT-OK": "switched (TR 0038), the old TSS stored (selectors as dwords)",
    "B-JMP-TSS286": "#TS(0060) at the instruction, the old TSS untouched,"
        " the target TSS left available, pushed RF=1",
    "B-JMP-GATE286": "#TS(0060) at the instruction, the old TSS untouched,"
        " the target TSS left available, pushed RF=1",
    "B-INT-GATE286": "#TS(0060) at the instruction, the old TSS untouched,"
        " the target TSS left available, pushed RF=1",
    "D-INT40-L0FF": "#GP(0202) at the instruction",
    "D-PF-L06F": "#DF(0000) at the instruction",
    "D-INT20-L103": "#GP(0102) at the instruction",
    "D-INT40-L007": "RESET (shutdown)",
    "Q-DE-NP": "#DF(0000) at the instruction",
    "Q-DE-GP": "#DF(0000) at the instruction",
    "Q-GP-NP": "#DF(0000) at the instruction",
    "Q-UD-NP": "#NP(0071) at the instruction",
    "R-UD-FRAME": "#DB before the #UD handler's first instruction (DR6=FFFF0FF1)",
    "R-GP-FRAME": "#DB before the #GP handler's first instruction (DR6=FFFF0FF1)",
    "R-INT-FRAME": "#DB before the INT 30h handler's first instruction (DR6=FFFF0FF1)",
    "R-DB-FRAME": "#DB before the #DB handler's first instruction (DR6=FFFF0FF3)",
    "R-UD-CTL": "no #DB: the #UD handler ran (DR6=FFFF0FF0)",
    "P-GP-CTL": "#GP(07F8) at the instruction",
    "P-PF-IDTPF": "#DF(0000) at the instruction, CR2 = the access (N0)",
}

# the other answers todo/capture-pending/cpuedge-core-recapture.md names, per case group
REFS = {
    "A": "the Intel486 PRM states the transfer-time check (#GP(0) before any effect, CALL pushes "
         "nothing) for protected mode and is silent for real and V86 mode; the Intel SDM's JMP/CALL "
         "Operation checks tempEIP in every mode; 86Box faults at the transfer (lockstep dir/xferlim)",
    "E": "Intel486 PRM PUSH: #SS(0) when the new SP is outside the stack segment limit; 86Box: #SS "
         "(lockstep B8, dir/stkwrap2). The SP4 row shows what a 32-bit segment push writes in its "
         "upper half",
    "F": "the Intel manual leaves the upper halves undefined; 86Box and test386: FFFF (lockstep B12, "
         "pm/pm7)",
    "G": "86Box: the frame's FLAGS are the completed element's (lockstep B13); z486's rule matches the "
         "Xe10's tri_rep_flags capture for a segment-limit fault (docs/probes/CPUSUITE-XE10-triage.TXT)",
    "B": "Intel486 PRM Table 7-1 step 4 / 9.9.10 Table 9-5: #TS(TSS selector), checked before the old "
         "task is saved or the new one marked busy, 'in the context of the original task'; the Xe10's "
         "CPUSUITE run gave #GP (error code low byte 48h) for JMP through a task gate "
         "(docs/probes/CPUSUITE-XE10-run4.TXT, ts_short_limit data=480D0021); C (IRET-NT): 86Box checks "
         "the back link before it stores the old task. Each row also names how the selector slots of "
         "the stored TSS were written, whether the short target TSS was marked busy, and the pushed RF",
    "H": "Intel486 PRM BSWAP: with a 16-bit operand size the result is undefined",
    "I": "Intel486 PRM: the flags the MUL/IMUL, DIV/IDIV, AAM/AAD, AAA/AAS and DAA/DAS pages call "
         "undefined; the AAA/AAS/DAA/DAS Operation text also differs from the 80386 captures for some "
         "inputs (AAA AX=00FA, AAS AX=0103 AF=1, DAA AL=9A, DAS AL=03 AF=1)",
    "J": "Intel486 PRM 9.9.6 Table 9-3: 82, D6, F1, 0F 07, 0F 10-13, F6/F7, C0/C1, D0-D3 xx are "
         "reserved and 'do not generate interrupt 6'; C6/C7 /1-7, FE /2-7, 8C /6-7 are not listed. "
         "J-ICEBP: ECX is DR6 after the trap. J-SHIFT4-6-AF: the same D0-D3 shifts as /4 (SHL) and "
         "/6 side by side (Intel SDM vol. 2 SAL/SAR/SHL/SHR: AF undefined for a non-zero count, the "
         "flags not affected for a count of 0)",
    "K": "the manuals do not say which of F2/F3 wins when both prefix one string instruction",
    "L": "Intel486 PRM POPA/POP/PUSHA/LEAVE (real mode: interrupt 13 when any part of the operand is "
         "outside 0-FFFFh; PUSHA at SP 7/9/11/13/15: exception 13) against Table 22-1 (stack "
         "exception 12 across FFFFh) and 22.7 entry 22 (a stack wrap shuts down)",
    "M": "Intel486 PRM MOV: no rule for the upper half of MOV r32,Sreg; MOV CR/DR: 'the two bits in "
         "the mod field are always 11' (AL = 12h/90h means the bytes after a 3-byte form ran)",
    "N": "Intel486 PRM: CR0, CR2, CR3 only, no CPUID; later 486s have both, the Xe10's Am486DX4 "
         "neither (docs/probes/CPUEDGE-XE10.TXT). "
         "First trial: the EFLAGS bits that toggle (AC 40000h, ID 200000h)",
    "O": "SGDT/SIDT with a 16-bit operand size: what the sixth byte (base 31:24 of AB123456h) holds "
         "is the question (EDX low word = bytes 4-5; z486 stores AB as with a 32-bit operand size)",
    "D": "Intel486 PRM 9.4 p. 9-6: a shutdown; the INT n pseudo-code and 9.9.13: #GP(vector*8+2+EXT); "
         "86Box: #GP. D-INT40-L007 is a triple fault on every model (the reset-return control)",
    "S": "S-W: the width of a real-mode stack whose SS was last loaded in protected mode: 86Box keeps the "
         "B bit, as the Xe10 does (docs/probes/CPUEDGE-XE10-SEGS.TXT), NP2kai clears it with PE, MAME with a "
         "real-mode SS load. S-L: 86Box keeps type and limit, and refuses a read-modify-write of a "
         "kept read-only segment. S-V: Intel486 PRM limit checking (type 6 is valid above its limit; no byte "
         "beyond the limit); #SS after #SS is a double fault (Table 9-4); 86Box checks no limit there. "
         "S-T: 86Box loads every selector of the new task before any descriptor fault",
    "Q": "Intel486 PRM 9.9.8 Table 9-4 (p. 9-17): #DE (0) is contributory with 10-13, so #DE then "
         "#NP or #GP is a double fault; the 486DX data sheet 2.7.8 and the 1995 databook 4.8.8 make "
         "#DF only for 'the segment exceptions (10, 11, 12 or 13)', so #DE then #NP/#GP is "
         "delivered serially. Controls: #GP then #NP is #DF and #UD (benign) then #NP is #NP on "
         "every source",
    "R": "Intel486 PRM 11.3.1.2 (p. 11-7): a data breakpoint is a trap taken after the instruction "
         "that accesses the location, and 9.4 Table 9-2 services a debug trap by transferring to the "
         "handler's first instruction; the PRM does not say whether the pushes of an exception or "
         "#DB delivery (not part of an instruction) can match DR0-3. The Intel SDM's DR6 text: "
         "'Certain debug exceptions may clear bits 0-3' (R-DR6-STALE: does an ordinary data match; "
         "R-DB-TWO: two matches on one access)",
    "P": "Intel486 PRM 9.9.8 (p. 9-17): a page fault followed by another page fault is a double "
         "fault; the 486DX data sheet 2.7.8 and the 1995 databook 4.8.8: a double fault 'when the "
         "processor attempts to invoke the Page Fault (exception 14) service routine, and detects an "
         "exception other than a second Page Fault'; the 1995 databook's "
         "paging text ('Page Fault System Information') says a second page fault while entering the "
         "page-fault handler invokes the page-fault handler a second time. A hang here is that "
         "retry without end (the gate never becomes readable)",
}


def parse(text: str) -> dict:
    """{'begin': {...}, 'rows': {id: fields}, 'order': [id], 'end': bool}"""
    cap = {"begin": {}, "rows": {}, "order": [], "end": False}
    for raw in text.replace("\r", "").split("\n"):
        line = raw.strip()
        if not line:
            continue
        if line.startswith("CPUEDGE V1 BEGIN"):
            cap["begin"] = dict(kv.split("=", 1) for kv in line.split()[3:] if "=" in kv)
            continue
        if line.startswith("CPUEDGE END"):
            cap["end"] = True
            continue
        parts = line.split()
        rid = parts[0]
        f = {}
        for kv in parts[1:]:
            if "=" in kv:
                k, v = kv.split("=", 1)
                f[k] = v
        cap["rows"][rid] = f
        cap["order"].append(rid)
    return cap


def hexs(v: str) -> int:
    return int(v, 16)


def words(v: str) -> list[int]:
    return [int(x, 16) for x in v.split(",")]


def exc_name(f: dict) -> str:
    v = hexs(f["v"])
    n = NAMES.get(v, "vector %02X" % v)
    if f.get("ec", "-") != "-":
        n += "(%04X)" % (hexs(f["ec"]) & 0xFFFF)
    return n


def sub_flags(a: int, b: int, bits: int) -> int:
    """the arithmetic flags of a - b (CMP/SCAS/CMPS)"""
    m = (1 << bits) - 1
    r = (a - b) & m
    fl = 0
    if a < b:
        fl |= 0x001                                 # CF
    if bin(r & 0xFF).count("1") % 2 == 0:
        fl |= 0x004                                 # PF
    if (a & 0xF) < (b & 0xF):
        fl |= 0x010                                 # AF
    if r == 0:
        fl |= 0x040                                 # ZF
    if r >> (bits - 1):
        fl |= 0x080                                 # SF
    sa, sb, sr = a >> (bits - 1), b >> (bits - 1), r >> (bits - 1)
    if sa != sb and sr != sa:
        fl |= 0x800                                 # OF
    return fl


# group G: the first element's comparison (the bytes cpuedge.asm plants)
G_FIRST = {"G-REPNE-SCASB": (0x00, 0x80, 8), "G-REPNE-SCASW-DF1": (0x0000, 0x8000, 16),
           "G-REPE-CMPSB": (0x33, 0x33, 8), "G-REPNE-CMPSB": (0x10, 0x90, 8)}
ARITH = 0x8D5
# the R rows whose #DB is an ordinary data match on a MOV: what DR6 B0-B3 say
R_MOV = {"R-DR6-STALE": {0x2: "the stale B2-B3 cleared (B1 alone: replaced)",
                         0xE: "the stale B2-B3 kept (ORed in)"},
         "R-DB-TWO": {0x3: "B0 and B1 both set", 0x1: "B0 only", 0x2: "B1 only"}}
# group B: the index in the row's ty= list (SEL_TSSH, SEL_TSSA, SEL_TSSS, SEL_TSSSB, SEL_T286,
# SEL_T286S) of the short TSS a failing case targets while it is still available
B_TARGET = {"B-JMP-TSS": 2, "B-JMP-GATE": 2, "B-CALL-TSS": 2, "B-CALL-GATE": 2, "B-INT-GATE": 2,
            "B-JMP-TSS286": 5, "B-JMP-GATE286": 5, "B-INT-GATE286": 5}


def trials(f: dict) -> list[str]:
    out = []
    for rec in f.get("t", "").split(";"):
        if not rec:
            continue
        v, a, b, c, d, x = rec.split(",")
        hi = "" if x[:4] == "0000" else " hi=%s" % x[:4]    # EFLAGS 31:16 (AC, ID) or IP 31:16
        if v == "--":
            out.append("%s %s %s %s fl=%s%s" % (a, b, c, d, x[4:], hi))
        else:
            out.append("%s %s %s %s %s ip=%s%s" % (NAMES.get(int(v, 16), "v" + v), a, b, c, d, x[4:], hi))
    if f.get("o") == "RESET":
        out.append("RESET (shutdown)")
    return out


def trial_labels() -> dict:
    """{row id: [label per trial]} from cpuedge.asm: the row table, TROW, the TE tables, FLAGS lists"""
    src = open(ASM).read()
    names = dict(re.findall(r'^(n_\w+)\s+db\s+"([^"]+)"', src, re.M))
    fn_of = {}
    for line in re.findall(r'^\s+dw\s+(n_\w+.*)$', src, re.M):
        toks = [t.strip() for t in line.split(";")[0].split(",")]
        for i in range(0, len(toks) - 1, 2):
            fn_of[names[toks[i]]] = toks[i + 1]
    trow = {m[0]: (m[1], m[2]) for m in re.findall(r'^TROW (\w+), (\w+), (\w+),', src, re.M)}
    tabs, cur = {}, None
    for line in src.split("\n"):
        m = re.match(r'^(t\w+):\s*$', line)
        if m and not m.group(1).endswith("_end"):
            cur = m.group(1)
            tabs[cur] = []
            continue
        if re.match(r'^t\w+_end:', line):
            cur = None
            continue
        m = re.match(r'\s+TE (\w+), (\w+), (\w+), (\w+), (\w+)', line)
        if m and cur:
            tabs[cur].append(m.groups())
    flists = {m[0]: [int(x, 0) for x in m[1].split(",") if int(x, 0)]
              for m in re.findall(r'^(fl_\w+)\s+dw\s+(.*)$', src, re.M)}
    out = {}
    for rid, fn in fn_of.items():
        if fn not in trow:
            continue
        tab, fl = trow[fn]
        out[rid] = ["%s(%s) fl=%04X" % (e[0], ",".join("%X" % int(x, 0) for x in e[1:]), fv)
                    for fv in flists[fl] for e in tabs[tab]]
    return out


S_OFFS = ["10", "FFD", "FFF", "1000", "8000", "FFFC", "FFFE", "10000", "18000"]   # segs.inc s_offs


def answer_s(rid: str, f: dict) -> str:
    """group S (segs.inc)"""
    kind = rid.split("-")[1]
    reset = "RESET (shutdown)" if f.get("o") == "RESET" else ""
    if kind == "W":
        if f.get("v", "FF") != "FF":
            return "%s at a stack access" % NAMES.get(hexs(f["v"]), "INT " + f["v"])
        s = f.get("s", "").split(",")
        if len(s) < 8:
            return reset or "?"
        wrote = [n for n, w in (("SP", "wa"), ("ESP", "wb")) if set(f.get(w, "")) - {"E"}]
        where = " and ".join(wrote) or "neither window"
        if len(wrote) == 2 and f["wa"] == f["wb"]:
            where = "SP = ESP"
        seen = 5 if reset else 8
        return "%spushes at base+%s, ESP %s, popped %s" % (
            reset + ", " if reset else "", where, " ".join(x.lstrip("0") or "0" for x in s[:min(6, seen)]),
            " ".join(s[6:8]))
    if kind == "L":
        t = f.get("t", "")
        if len(t) != 6 * len(S_OFFS):
            return reset or "?"
        out = []
        for i, off in enumerate(S_OFFS):
            c = [t[6 * i + 2 * j:6 * i + 2 * j + 2] for j in range(3)]
            v = ["ok" if x == "--" else NAMES.get(hexs(x), x) for x in c]
            out.append("%s %s" % (off, v[0] if len(set(v)) == 1 else "r:%s w:%s rmw:%s" % tuple(v)))
        return ("%s, " % reset if reset else "") + ", ".join(out)
    if reset:
        return reset
    if f.get("o") == "NONE":
        return "no fault"
    v, w = hexs(f["v"]), words(f["f"])
    ec = "(%04X)" % (w[0] & 0xFFFF) if v in EC_VECTORS else ""
    name = NAMES.get(v, "INT %02Xh" % v) + ec
    if kind == "V":
        return name + (" through the task gate: SS0 refused the frame" if f["tr"] == "0038" else
                       " on SS0, ESP=%s" % f["sp"])
    s = f.get("s", "").split(",")
    if f["tr"] == "0040":
        return name + ", the new task's TSS holds " + " ".join(
            "%s=%s" % (n, x[-4:]) for n, x in zip(("ES", "CS", "SS", "DS", "FS", "GS"), s[2:8]))
    return name + ", the handler sees SS=%s ES=%s FS=%s GS=%s" % (f["ss"], *(x[-4:] for x in s[:3]))


def answer(rid: str, f: dict) -> str:
    o = f.get("o")
    if o is not None and rid[0] == "S":
        return answer_s(rid, f)
    if o == "RESET" and "t" not in f:
        return "RESET (shutdown)"
    if o is None:
        return "NO RESULT (the case did not come back: a hang)"
    g = rid[0]
    if g == "A":
        if o != "EXC":
            return "no exception"
        at, ip, v = f["at"], hexs(f["ip"]), hexs(f["v"])
        rm = rid.startswith("A-RM")
        if rm:
            pushed = TEST_SP - (hexs(f["sp"]) + 6)
        else:
            fr = words(f["f"])
            pushed = TEST_SP - fr[4 if f["ec"] != "-" else 3]
        if at.startswith("PAD"):
            where = {"PAD1": "ran the truncated target", "PAD3": "ran the truncated target",
                     "PAD2": "ran beyond the limit", "PAD4": "ran beyond the limit"}[at]
            return "%s (%s), pushed %d" % (where, at, pushed)
        if at == "INSN":
            where = "at the transfer"
        elif ip in (A_TARGET & 0xFFFF, A_TARGET):
            where = "at the fetch (pushed IP = the target)"
        else:
            where = "at IP %X" % ip
        return "%s %s, pushed %d" % (exc_name(f) if v != 0x0D or not rm else "#GP", where, pushed)
    if g == "E":
        m = f.get("m", "")
        rm = rid.startswith("E-RM")

        def slot(sp):                               # m= is SS:FFF8..SS:0007
            i = (sp - 0xFFF8) & 0xFFFF
            return m[2 * i:2 * i + 8] if len(m) == 32 and i <= 12 else "?"
        if o == "EXC" and f["at"] == "EXIT":
            if rm:
                sp = (hexs(f["sp"]) + 6) & 0xFFFF
            else:
                sp = words(f["f"])[3]
            return "no fault, SP=%04X, [SP..SP+3]=%s" % (sp, slot(sp))
        if o == "EXC" and f["at"] == "INSN":
            if rm:                                  # the fault's own frame covers the slot
                return "%s at the push" % NAMES.get(hexs(f["v"]), f["v"])
            return "%s at the push, [FFFE..0001]=%s" % (exc_name(f), slot(0xFFFE))
        return "%s at %s" % (exc_name(f), f.get("at")) if o == "EXC" else "no exception"
    if g == "F":
        t = f.get("t", "-")
        if t == "-":
            return ("%s, the 286 task did not run" % exc_name(f)) if o == "EXC" else "the 286 task did not run"
        r = words(t)
        out_upper = 0x1357 if rid.endswith("U1357") else 0x0000
        ups = [x >> 16 for x in r[:8]]
        gp = [ups[i] for i in (0, 1, 2, 3, 5, 6, 7)]
        if all(u == out_upper for u in gp):
            kind = "KEPT" if out_upper else "ZERO"
        elif all(u == 0xFFFF for u in gp):
            kind = "FFFF"
        elif all(u == 0 for u in gp):
            kind = "ZERO"
        else:
            kind = "MIXED " + ",".join("%04X" % u for u in gp)
        return "upper halves %s (EAX ECX EDX EBX EBP ESI EDI = %s, ESP = %04X), EFLAGS %08X" % (
            kind, "%04X" % gp[0] if len(set(gp)) == 1 else "/".join("%04X" % u for u in gp),
            ups[4], r[8])
    if g == "G":
        if o != "EXC":
            return "no exception"
        fl = hexs(f["fl"]) & ~0x10000
        pre = hexs(f["pre"])
        a, b, bits = G_FIRST[rid]
        elem = (pre & ~ARITH) | sub_flags(a, b, bits)
        r = words(f["r"])
        p = hexs(f["p"])
        ecx0 = 9 if "SCASW" in rid else 5
        done = ecx0 - r[1]
        if fl == pre and fl != elem:
            which = "the instruction's start"
        elif fl == elem:
            which = "the first element's"
        else:
            which = "%08X (neither the start %08X nor the element's %08X)" % (fl, pre, elem)
        del p
        return "%s, FLAGS = %s, %d element%s done" % (exc_name(f).split("(")[0], which, done,
                                                      "" if done == 1 else "s")
    if g == "B":
        h = f.get("h", "").split(",")
        if h and all(x == PAT for x in h):
            stored = "untouched"
        else:                                       # h[10..15]: ES CS SS DS FS GS slots
            ups = {x[:4] for x in h[10:16]}
            stored = "stored (selectors as %s)" % (
                "words" if ups == {PAT[:4]} else "dwords" if ups == {"0000"} else
                "upper halves " + "/".join(sorted(ups)))
        if o == "NONE":
            ta = f.get("ta", "0:0000")
            if ta.startswith("1:"):
                return "switched (TR %s), the old TSS %s" % (ta[2:], stored)
            return "no exception, no switch, the old TSS %s" % stored
        where = "at the instruction" if f["at"] == "INSN" else "at %s" % f["ip"]
        out = "%s %s, the old TSS %s" % (exc_name(f), where, stored)
        tgt = B_TARGET.get(rid)                     # the short TSS: available before the case
        ty = f.get("ty", "").split(",")
        if tgt is not None and len(ty) > tgt:
            out += ", the target TSS %s" % ("marked busy" if int(ty[tgt], 16) & 2 else "left available")
        if "fl" in f:
            out += ", pushed RF=%d" % ((hexs(f["fl"]) >> 16) & 1)
        return out
    if "t" in f:
        return " ; ".join(trials(f))
    if rid == "H-BSWAP-PM32":
        return "o16=%s o32=%s" % (f.get("o16"), f.get("o32"))
    if g in "DQP":
        if o == "NONE":
            return "no exception"
        where = "at the instruction" if f["at"] == "INSN" else "at %s" % f["ip"]
        if rid == "P-PF-IDTPF" and hexs(f["v"]) == 0x40:
            return "vector 40h: the #PF gate read from N1's physical memory (the IDT read untranslated)"
        if rid == "P-PF-IDTPF":
            cr2, gl = hexs(f["cr2"]), hexs(f.get("gl", "0"))
            where += ", CR2 = %s" % {gl: "the access (N0)", gl + 0x2000: "the #PF gate (N1)"}.get(
                cr2, "%08X" % cr2)
        return "%s %s" % (exc_name(f), where)
    if g == "R":
        if o != "EXC":
            return "no exception"
        d6 = "DR6=%s" % f.get("d6")
        v, ip, hs = hexs(f["v"]), hexs(f["ip"]), hexs(f.get("hs", "0"))
        if v != 1:
            return "no #DB: the %s handler ran (%s)" % (R_NAMES.get(v, "vector %02X" % v), d6)
        k, r = divmod(ip - hs, 9)
        if ip >= hs and k < 0x41 and r in (0, 6):
            return "#DB %s the %s handler's first instruction (%s)" % (
                "before" if r == 0 else "after", R_NAMES.get(k, "vector %02X" % k), d6)
        if f["at"] == "EXIT" and rid in R_MOV:
            low = hexs(f.get("d6", "0")) & 0xF
            return "#DB after the MOV, %s (%s)" % (R_MOV[rid].get(low, "B0-B3 = %X" % low), d6)
        if f["at"] == "EXIT":
            return "#DB after the instruction only (its own frame push took none) (%s)" % d6
        return "#DB at %04X (%s)" % (ip, d6)
    return "?"


def cr0_named(cap: dict, rid: str, ans: str) -> str:
    """M-SREG-CRMOD's MOV r32,CR0 trials move CR0 as the machine left it (the BEGIN row's cr0=,
    MP differs between machines): name it CR0 so only the instruction's own effect compares"""
    cr0 = cap["begin"].get("cr0")
    if rid != "M-SREG-CRMOD" or not cr0:
        return ans
    out = []
    for lab, t in zip(trial_labels().get(rid, []), ans.split(" ; ")):
        p = t.split(" ")
        if lab.startswith("m_cr") and len(p) > 1 and p[1] == cr0:
            p[1] = "CR0"
        out.append(" ".join(p))
    return " ; ".join(out)


def decode(cap: dict) -> list[tuple[str, str]]:
    return [(rid, cr0_named(cap, rid, answer(rid, cap["rows"][rid]))) for rid in cap["order"]]


def z486_answers() -> dict:
    return dict(decode(load(CORE_CAPTURE))) if os.path.exists(CORE_CAPTURE) else {}


def show(rid: str, ans: str, ref: str | None, labels: dict, tag_b: str = "z486") -> int:
    """print one row (trial rows one trial per line); returns the number of differences"""
    if rid not in labels or ans.startswith("NO RESULT"):
        print("  %-18s %s" % (rid, ans))
        if ref is None:
            print("  %-18s   (%s: no row)" % ("", tag_b))
            return 0
        if ans != ref:
            print("  %-18s   %s: %s" % ("", tag_b, ref))
            return 1
        print("  %-18s   (= %s)" % ("", tag_b))
        return 0
    mine, theirs, n = ans.split(" ; "), (ref or "").split(" ; "), 0
    print("  %s" % rid)
    lab = labels[rid] + ["(after the last trial)"] * 4
    for i in range(max(len(mine), len(theirs))):
        x = mine[i] if i < len(mine) else "(absent)"
        y = theirs[i] if i < len(theirs) else "(absent)"
        print("    %-38s %s%s" % (lab[i], x, "" if x == y else "   DIFF %s: %s" % (tag_b, y)))
        n += x != y
    return n


def report(cap: dict) -> int:
    print("CPUEDGE  groups=%s psp=%s a20=%s cr0=%s%s" % (
        cap["begin"].get("groups"), cap["begin"].get("psp"), cap["begin"].get("a20"),
        cap["begin"].get("cr0"), "" if cap["end"] else "   (NO END ROW: the run stopped)"))
    z, labels, last, diff = z486_answers(), trial_labels(), None, 0
    for rid, ans in decode(cap):
        if rid[0] != last:
            last = rid[0]
            print("\n[%s] %s" % (last, REFS.get(last, "")))
        diff += show(rid, ans, z.get(rid), labels)
    print("\n%d difference(s) from z486" % diff)
    return 0


def compare(a: dict, b: dict) -> int:
    da, db, labels, n = dict(decode(a)), dict(decode(b)), trial_labels(), 0
    print("A on each line, B where it differs")
    for rid in list(dict.fromkeys(a["order"] + b["order"])):
        n += show(rid, da.get(rid, "(absent)"), db.get(rid, "(absent)"), labels, "B")
    print("%d difference(s)" % n)
    return 0


def expect_text() -> str:
    out = ["CPUEDGE: what z486 (fork e6a6ae3) answers per case: the core's capture",
           "CPUEDGE-CORE-r6-c3ef0e7b-s5.TXT decoded by tools/hwprobe/cpuedge/cpuedge_decode.py --expect",
           "(groups A-G and P-R also equal the decoder's own Z486 table). Trial rows (H-O): one line per",
           "trial, snippet(EAX,EBX,ECX,EDX in) and FLAGS in, then EAX EBX ECX EDX and FLAGS out, or",
           "the vector, the registers at the handler and the pushed IP. Each group ends with the",
           "Intel manual's and the other models' answers."]
    z, labels, last = z486_answers(), trial_labels(), None
    cap = load(CORE_CAPTURE)
    for rid in cap["order"]:
        if rid[0] != last:
            if last:
                out.append("  refs: " + REFS[last])
            last = rid[0]
            out.append("")
            out.append("[%s]" % last)
        if rid in labels:
            out.append("  %s" % rid)
            for lab, val in zip(labels[rid] + ["(after the last trial)"] * 4, z[rid].split(" ; ")):
                out.append("    %-38s %s" % (lab, val))
        else:
            out.append("  %-18s %s" % (rid, z[rid]))
    out.append("  refs: " + REFS[last])
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------- selftest
def plant(rid: str, **kw) -> str:
    base = {"o": "EXC", "v": "0D", "ec": "-", "ip": "0000F800", "cs": "16D0", "fl": "00000082",
            "at": "OTHER", "sp": "0000F6FA", "ss": "16D0",
            "f": ",".join(["00000000"] * 10), "r": ",".join(["00000000"] * 8),
            "cr2": "00000000", "tr": "0000"}
    base.update(kw)
    return rid + " " + " ".join("%s=%s" % kv for kv in base.items())


def selftest() -> int:
    bad = []

    def want(rid, line, exp):
        got = answer(rid, parse(line)["rows"][rid])
        if got != exp:
            bad.append("%s: %r != %r" % (rid, got, exp))

    # A: a transfer-time fault, a fetch-time fault, a pad
    want("A-RM-CALLN", plant("A-RM-CALLN", at="INSN", ip="00000F86", sp="0000F6FA"),
         "#GP at the transfer, pushed 0")
    want("A-RM-CALLN", plant("A-RM-CALLN", sp="0000F6F6"),
         "#GP at the fetch (pushed IP = the target), pushed 4")
    want("A-RM-JMPF", plant("A-RM-JMPF", v="06", at="PAD3", ip="0000F803"),
         "ran the truncated target (PAD3), pushed 0")
    fr = "00000000,00000F7A,000016D0,00030002,0000F700,000016D0,0,0,0,0"
    want("A-V86-JMPN", plant("A-V86-JMPN", ec="00000000", at="INSN", ip="00000F7A", f=fr),
         "#GP(0000) at the transfer, pushed 0")
    # E: the Intel answer, z486's, and the zero-extended write
    want("E-V86-DS-SP2", plant("E-V86-DS-SP2", v="0C", ec="00000000", at="INSN",
                               m="EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE"),
         "#SS(0000) at the push, [FFFE..0001]=EEEEEEEE")
    want("E-V86-DS-SP2", plant("E-V86-DS-SP2", v="06", at="EXIT",
                               f="00000FBE,000016D0,00030002,0000FFFE,0,0,0,0,0,0",
                               m="EEEEEEEEEEEE2143EEEEEEEEEEEEEEEE"),
         "no fault, SP=FFFE, [SP..SP+3]=2143EEEE")
    want("E-RM-DS-SP2", plant("E-RM-DS-SP2", v="0C", at="INSN"), "#SS at the push")
    # F: FFFF, kept, zero
    t = lambda u: ",".join("%04X%04X" % (u, 0x1001 + i) for i in range(4)) + ",0000D800," + \
        ",".join("%04X%04X" % (u, 0x1006 + i) for i in range(3)) + ",00000002"
    want("F-286-U1357", "F-286-U1357 o=NONE t=" + t(0xFFFF),
         "upper halves FFFF (EAX ECX EDX EBX EBP ESI EDI = FFFF, ESP = 0000), EFLAGS 00000002")
    want("F-286-U1357", "F-286-U1357 o=NONE t=" + t(0x1357),
         "upper halves KEPT (EAX ECX EDX EBX EBP ESI EDI = 1357, ESP = 0000), EFLAGS 00000002")
    want("F-286-U1357", "F-286-U1357 o=NONE t=" + t(0),
         "upper halves ZERO (EAX ECX EDX EBX EBP ESI EDI = 0000, ESP = 0000), EFLAGS 00000002")
    # G: the start flags vs the first element's (0 - 80h: CF SF OF, PF clear)
    gr = "00000000,00000004,0,0,0,0,0,0"
    want("G-REPNE-SCASB", plant("G-REPNE-SCASB", v="0E", ec="00000000", at="INSN",
                                fl="00010046", r=gr, pre="00000046", p="0003A000"),
         "#PF, FLAGS = the instruction's start, 1 element done")
    want("G-REPNE-SCASB", plant("G-REPNE-SCASB", v="0E", ec="00000000", at="INSN",
                                fl="00010883", r=gr, pre="00000046", p="0003A000"),
         "#PF, FLAGS = the first element's, 1 element done")
    if sub_flags(0x33, 0x33, 8) != 0x44 or sub_flags(0x10, 0x90, 8) != 0x881:
        bad.append("sub_flags")
    # B: #GP vs #TS, stored vs untouched
    hp = ",".join([PAT] * 16)
    want("B-JMP-GATE", plant("B-JMP-GATE", v="0D", ec="00000040", at="INSN", h=hp),
         "#GP(0040) at the instruction, the old TSS untouched, pushed RF=0")
    want("B-IRET-NT", plant("B-IRET-NT", v="0A", ec="00000048", at="INSN", fl="00010002",
                            h="00000E7F," + ",".join([PAT] * 9) + "," + ",".join(["00000028"] * 6)),
         "#TS(0048) at the instruction, the old TSS stored (selectors as dwords), pushed RF=1")
    want("B-JMP-TSS", plant("B-JMP-TSS", v="0A", ec="00000040", at="INSN", fl="00000006",
                            h="00000FA2," + ",".join([PAT] * 9) + "," + ",".join(["A5A50028"] * 6),
                            ty="8B,89,8B,8B,81,81"),
         "#TS(0040) at the instruction, the old TSS stored (selectors as words), "
         "the target TSS marked busy, pushed RF=0")
    want("B-JMP-TSS286", plant("B-JMP-TSS286", v="0A", ec="00000060", at="INSN", fl="00010002",
                               h=hp, ty="8B,89,89,8B,81,81"),
         "#TS(0060) at the instruction, the old TSS untouched, the target TSS left available, "
         "pushed RF=1")
    # M: CR0 as the machine left it is named, not compared
    mt = ";".join("--,00000000,%s,00000000,00000000,00000046" % ("00000032" if i in (3, 4) else
                                                                  "00000000") for i in range(8))
    mc = parse("CPUEDGE V1 BEGIN cr0=00000032\nM-SREG-CRMOD o=NONE t=" + mt + "\n")
    if dict(decode(mc))["M-SREG-CRMOD"].split(" ; ")[3] != "00000000 CR0 00000000 00000000 fl=0046":
        bad.append("M-SREG-CRMOD: CR0 not named")
    # D
    want("D-INT40-L0FF", "D-INT40-L0FF o=RESET edx=00000432", "RESET (shutdown)")
    want("D-INT40-L0FF", "D-INT40-L0FF", "NO RESULT (the case did not come back: a hang)")
    want("L-PUSHA-SP9", "L-PUSHA-SP9 o=RESET edx=00000420 t=", "RESET (shutdown)")
    # P, Q, R
    want("P-PF-IDTPF", plant("P-PF-IDTPF", v="08", ec="00000000", at="INSN", cr2="0003B000",
                             gl="00039000"), "#DF(0000) at the instruction, CR2 = the #PF gate (N1)")
    want("P-PF-IDTPF", plant("P-PF-IDTPF", v="0E", ec="00000000", at="INSN", cr2="00039000",
                             gl="00039000"), "#PF(0000) at the instruction, CR2 = the access (N0)")
    want("P-PF-IDTPF", "P-PF-IDTPF", "NO RESULT (the case did not come back: a hang)")
    want("Q-DE-NP", plant("Q-DE-NP", v="0B", ec="00000071", at="INSN"),
         "#NP(0071) at the instruction")
    want("Q-DE-NP", plant("Q-DE-NP", v="08", ec="00000000", at="INSN"),
         "#DF(0000) at the instruction")
    want("R-UD-FRAME", plant("R-UD-FRAME", v="01", ip="000003FF", d6="FFFF0FF1", hs="03C9"),
         "#DB before the #UD handler's first instruction (DR6=FFFF0FF1)")
    want("R-UD-FRAME", plant("R-UD-FRAME", v="01", ip="00000405", d6="FFFF0FF1", hs="03C9"),
         "#DB after the #UD handler's first instruction (DR6=FFFF0FF1)")
    want("R-UD-FRAME", plant("R-UD-FRAME", v="06", at="INSN", d6="FFFF0FF1", hs="03C9"),
         "no #DB: the #UD handler ran (DR6=FFFF0FF1)")
    want("R-DB-FRAME", plant("R-DB-FRAME", v="01", ip="000003D2", d6="FFFF0FF3", hs="03C9"),
         "#DB before the #DB handler's first instruction (DR6=FFFF0FF3)")
    want("R-DB-FRAME", plant("R-DB-FRAME", v="01", at="EXIT", ip="00003600", d6="FFFF0FF2",
                             hs="03C9"),
         "#DB after the instruction only (its own frame push took none) (DR6=FFFF0FF2)")
    want("I-AAA", "I-AAA o=NONE t=--,00000200,0,0,0,00000013;0C,1,2,3,4,00002AFB;",
         "00000200 0 0 0 fl=0013 ; #SS 1 2 3 4 ip=2AFB")
    want("N-CR4-CPUID-AC", "N-CR4-CPUID-AC o=NONE t=--,0,0,0,0,00040046;06,1,2,3,4,00012AFB;",
         "0 0 0 0 fl=0046 hi=0004 ; #UD 1 2 3 4 ip=2AFB hi=0001")
    want("R-DR6-STALE", plant("R-DR6-STALE", v="01", at="EXIT", ip="00003600", d6="FFFF0FF2",
                              hs="03C9"),
         "#DB after the MOV, the stale B2-B3 cleared (B1 alone: replaced) (DR6=FFFF0FF2)")
    want("R-DR6-STALE", plant("R-DR6-STALE", v="01", at="EXIT", ip="00003600", d6="FFFF0FFE",
                              hs="03C9"),
         "#DB after the MOV, the stale B2-B3 kept (ORed in) (DR6=FFFF0FFE)")
    want("R-DB-TWO", plant("R-DB-TWO", v="01", at="EXIT", ip="00003600", d6="FFFF0FF3", hs="03C9"),
         "#DB after the MOV, B0 and B1 both set (DR6=FFFF0FF3)")
    want("R-DB-TWO", plant("R-DB-TWO", v="01", at="EXIT", ip="00003600", d6="FFFF0FF2", hs="03C9"),
         "#DB after the MOV, B1 only (DR6=FFFF0FF2)")
    # S
    e, hit = "EE" * 32, "EE" * 18 + "FE4D00104600333344441111" + "EE" * 2
    sv = "0001001E,0001001A,00010018,0001001A,00010014,0001001A,44443333,00001111"
    for wa, wb, at in ((e, hit, "ESP"), (hit, e, "SP"), (hit, hit, "SP = ESP")):
        want("S-W-32-K", "S-W-32-K o=NONE s=%s v=FF wa=%s wb=%s" % (sv, wa, wb),
             "pushes at base+%s, ESP 1001E 1001A 10018 1001A 10014 1001A, popped 44443333 00001111" % at)
    want("S-W-DN32-K", "S-W-DN32-K o=RESET edx=00000432", "RESET (shutdown)")
    want("S-L-RO-K", "S-L-RO-K o=NONE t=" + "--0D0D" * 2 + "------" * 5 + "0D0D0D" * 2,
         "10 r:ok w:#GP rmw:#GP, FFD r:ok w:#GP rmw:#GP, FFF ok, 1000 ok, 8000 ok, FFFC ok, FFFE ok, "
         "10000 #GP, 18000 #GP")
    want("S-V-DN32", plant("S-V-DN32", ec="00000000", tr="0030", sp="00007FD8", ss="0070"),
         "#GP(0000) on SS0, ESP=00007FD8")
    want("S-V-LIM-1", plant("S-V-LIM-1", v="0C", ec="00000071", tr="0038", f="00000071" + ",0" * 9),
         "#SS(0071) through the task gate: SS0 refused the frame")
    want("S-T-SS-TG", plant("S-T-SS-TG", v="0A", ec="00000070", tr="0040", f="00000070" + ",0" * 9,
                            s="0,0,00000010,00000008,00000070,00000010,00000010,00000010"),
         "#TS(0070), the new task's TSS holds ES=0010 CS=0008 SS=0070 DS=0010 FS=0010 GS=0010")
    want("S-T-DS-IG", plant("S-T-DS-IG", v="0B", ec="00000070", tr="0038", ss="0028",
                            f="00000070" + ",0" * 9, s="00000010,00000028,00000028"),
         "#NP(0070), the handler sees SS=0028 ES=0010 FS=0028 GS=0028")
    offs = re.search(r"^s_offs: dd\s+(.*)$", open(os.path.join(HERE, "segs.inc")).read(), re.M)
    if [int(x, 0) for x in offs[1].split(",")] != [int(x, 16) for x in S_OFFS]:
        bad.append("S_OFFS differs from segs.inc's s_offs")
    lab = trial_labels()
    if len(lab.get("J-SHIFT4-6-AF", [])) != 56:
        bad.append("J-SHIFT4-6-AF: %d trial labels, want 56" % len(lab.get("J-SHIFT4-6-AF", [])))
    # the committed core capture decodes to the z486 table, row for row
    if os.path.exists(CORE_CAPTURE):
        cap = parse(open(CORE_CAPTURE, "rb").read().decode("ascii", "replace"))
        if not cap["end"]:
            bad.append("core capture: no END row")
        got = dict(decode(cap))
        for rid, z in Z486.items():
            if got.get(rid) != z:
                bad.append("core capture %s: %r != Z486 %r" % (rid, got.get(rid), z))
        labels = trial_labels()
        for rid, ans in got.items():
            if rid in labels and not ans.endswith("RESET (shutdown)") and \
                    len(ans.split(" ; ")) != len(labels[rid]):
                bad.append("core capture %s: %d trials, cpuedge.asm lists %d" % (
                    rid, len(ans.split(" ; ")), len(labels[rid])))
            if rid not in Z486 and rid not in labels and rid != "H-BSWAP-PM32":
                bad.append("core capture row %s: neither in Z486 nor a trial row" % rid)
    else:
        bad.append("core capture missing: %s" % CORE_CAPTURE)
    if not os.path.exists(EXPECT_FILE) or open(EXPECT_FILE).read() != expect_text():
        bad.append("%s is not current: run cpuedge_decode.py --expect > it" % EXPECT_FILE)
    for b in bad:
        print("FAIL", b)
    print("selftest: %s" % ("PASS" if not bad else "FAIL"))
    return 1 if bad else 0


def load(p: str) -> dict:
    return parse(open(p, "rb").read().decode("ascii", "replace"))


def main(argv) -> int:
    if len(argv) == 2 and argv[1] == "--selftest":
        return selftest()
    if len(argv) == 2 and argv[1] == "--expect":
        sys.stdout.write(expect_text())
        return 0
    if len(argv) == 4 and argv[1] == "--compare":
        return compare(load(argv[2]), load(argv[3]))
    if len(argv) == 2 and not argv[1].startswith("-"):
        return report(load(argv[1]))
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
