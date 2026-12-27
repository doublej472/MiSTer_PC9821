# CPU outlier instructions.

- Status: **WORK**
- Theme: cpu

The goal is clock-for-clock timing with the Xe10's CPU, an Am486-class part at 100 MHz (reset signature
0x0432, no CPUID). The core's lower clock (90 MHz, about 11 %) is accepted; single instructions that cost much
more than a 486's are not.

**The core's outliers**, against the machine's run of the same binary
(`python3 tools/hwprobe/xe10t/xe10t_decode.py --force MACHINE CORE`), net ns. The K1 rows are from
`docs/probes/core/XAUTO2-CORE-6b0325f8f-s5-*` (fork `a1d05b8`), the others from `*-8b39fce8e-s1-*` (fork `cf1ada8`):

| operation | Xe10 | core | ratio |
|---|---|---|---|
| `repe cmpsb`, per byte (K1S, 256) | 70.3 | 122.7 | 1.7 |
| `repne scasb`, per byte (K1S, 256) | 50.3 | 66.9 | 1.3 |
| LDS, LES, real mode (K1LDS) | 57.5 | 130.5 | 2.3 |
| `rep insw`, over the bare IN (IOK INSW_000A less R16_000A) | 73 | 190 | 2.6 |
| word or dword load across a line (RLWH_15, RLDH_13) | 59 | 109 | 1.8 |
| BOUND | 97.5 | 141.7 | 1.5 |
| far CALL, unaligned pointer (CALLF; accepted, T110) | 356 | 567 | 1.6 |
| PUSHF and POPF | 132 | 187 | 1.4 |
| INT and IRET | 463 | 645 | 1.4 |
| ENTER | 188 | 242 | 1.3 |

Kit 14 confirms it on words: `repe cmpsw` over RAM takes 189 PIT counts on the Xe10 and 341 on the core
(`docs/probes/KIT14-XE10-VCODE.TXT:97`, `docs/probes/core/KIT14-CORE-beca58581-s1-VCODE.TXT:97`), and over
the A800 plane 1704 against 1775 (`:92`), where the plane reads dominate.

Every other CPU row but WBINVD (1.3) is within 15 % or faster. The first two and `rep insw` matter most: they are
string searches, compares and every PIO disk sector. `rep insw` is shorter in `a1d05b8` and its row not rerun.

Machine values:

- `docs/probes/XE10T-XE10.TXT:38-45`: the `R CPU` rows CLI, STICLI, LOOP, DECJNZ, CALLN, CALLF (35.6 clocks,
  its far pointer is unaligned) and INTIRET.
- `docs/probes/XE10W-XE10-MIS2RUN1.TXT`, ns per access, L1-warm: word load across a dword 87.6, across a line
  87.5; dword load at offset 1 88.7, across a line 88.7; store aligned 102.2, across a dword 199.1;
  `rep movsw` to an odd destination 149.6, `rep movsd` to one 201.9; a missing line 327; `rep movsw` from
  GVRAM to RAM 777 a word.
- Upper bounds where no row exists, from MAME `src/devices/cpu/i386/cycles.h` (486 column): CLI/STI 5, CALL
  near 3, CALL r/m 5, RET 5, LOOP taken 6, CALL far 18-20, RETF 13, INT n 30, IRET 15.

The real-mode CALL m16:16 and RETF pair (45 clocks) is a decided difference (T110). Interrupt-latency rows
contain I/O cost and are not INT-sequence measures.

A load into a microcode temporary holds the execute stage about three clocks, which is most of what is left in the
string, LDS and BOUND rows.

**Next:** IOK's INSW rows on a core that vendors `a1d05b8`; then PUSHF and POPF.

**Done when:** each outlier has a fork test that asserts the machine's clock count and fails first, the fix is
in the fork with its release gate and Dhrystone effect reported, and the re-vendored core's row is within a
few percent of the machine's equal-clock ratio; or the outlier is a row in `docs/dev/trade-candidates.md`.
