# z486 against the Xe10's CPU (CPUEDGE): the flag rules and the short-TSS order.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The CPU replicates the Xe10's own Am486-class part (`docs/dev/policies.md`). The same `CPUEDGE.COM` (`tools/hwprobe/cpuedge`) has run on the core at the
vendored z486 (`docs/probes/core/CPUEDGE-CORE-8b39fce8e-s1.TXT`) and on the machine
(`docs/probes/CPUEDGE-XE10-2.TXT`); compare them with
`python3 tools/hwprobe/cpuedge/cpuedge_decode.py --compare docs/probes/core/CPUEDGE-CORE-8b39fce8e-s1.TXT docs/probes/CPUEDGE-XE10-2.TXT`.
Group S is `todo/cpu/cpu-segment-edges.md`.

**What matches.** Every A, C, D, G, K, L, N, O, P, Q and R row, J-ICEBP, I-DAA and I-DAS.
The five rules taken from the machine are in `docs/dev/z486-local-patch.md` ("CPU behaviour taken from the real machine"): (A) a
transfer beyond the CS limit faults at the transfer, (M) MOV CR/DR with mod != 11 is a register form,
(R) a #DB replaces DR6.B0-B3, (K) of F2 and F3 on CMPS/SCAS the first prefix wins, and the OF of
DAA/DAS. R and K are adopted on the captures alone (the exceptions to
`todo/cpu/cpusuite-silicon.md`'s rule); R-DR6-STALE and R-DB-TWO show that a stand-alone
data-breakpoint #DB replaces B0-B3 too. L-RETF-IRET-WRAP matches. M differs in CR0.MP alone (core
30h, machine 32h).

**Differences to settle.**
- (B) A task switch to a TSS below its minimum limit: the machine stores the outgoing task (selector
  slots as words), marks the short target TSS busy, then raises #TS with RF = 0 pushed; z486 checks
  the limit first, touches neither TSS and pushes RF = 1. z486 keeps its order, the Intel486 PRM's
  (Table 7-1, 9.9.10). The CPUSUITE run's #GP for the same JMP through a task gate (`ts_short_limit`
  `data=480D0021`, `docs/probes/CPUSUITE-XE10-run4.TXT` line 116) does not appear here (#TS(0040)).
- (J) 0F 07 raises #DB after two bytes (`todo/cpu/cpusuite-silicon.md` (B) 2; z486 #UD).

**Undefined results, measured and not matched** (`docs/dev/policies.md`: no logic is spent on them unless
software depends on them or the match is free):
- (E) an o32 PUSH Sreg writes 2 bytes and keeps the slot's upper half (the SDM allows it); z486
  writes the selector zero-extended, so it also faults where the 4-byte slot wraps (`E-*-SP2`).
- (F) a switch to a 286 TSS leaves the upper halves of EAX-EDI and ESP FFFFh (86Box and test386
  agree); z486 keeps the outgoing task's.
- (H) BSWAP r16 leaves r16 = the low word of the 32-bit swap, the upper half kept
  (`todo/cpu/cpusuite-silicon.md` (B) 3); z486 swaps all 32 bits.
- (I) MUL/IMUL and DIV/IDIV write SF, ZF, AF and PF whatever the incoming flags. After MUL/IMUL
  ZF = (the full product is 0); SF, AF and PF follow no rule the eight operand pairs per form
  determine. DIV agrees with z486 in half the pairs; z486's IDIV keeps the incoming flags. AAA:
  PF = parity of AL+6 (adjusting) or AL, SF = ZF = OF = 0; AAS: PF = parity of the result AL,
  SF = AH bit 7, ZF = OF = 0.
- (J) D0-D3 /4 and /6 alike set AF whenever the count is not 0 and write OF for counts above 1
  (J-SHIFT4-6-AF); z486 clears AF and keeps OF.

**To do.**
1. On the Xe10, core first, the same binary: a wider MUL/IMUL/DIV/IDIV table (`i_mul8` ..
   `i_idiv32`; at least 32 pairs per form under incoming FLAGS 0 and 08D5h, covering every parity,
   bit 7, bit 4 and zero/nonzero of the product's low byte, the quotient and the remainder). A rule
   that fits goes into z486 only if software depends on it or the match is free.
2. On the Xe10: CPUSUITE's `ts_short_limit` and CPUEDGE `/C:b` in one DOS session, to show whether the
   suite's #GP comes from its different set-up (record which field) or is a second path.

**Done when:** both captures are committed and compared, and each result is a z486 rule (fork first) or
recorded as unmatched with its reason.
