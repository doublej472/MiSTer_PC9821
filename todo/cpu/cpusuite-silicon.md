# CPUSUITE on the Xe10: the silicon differences z486 does not follow.

- Status: **WORK**
- Theme: cpu

**Settled by the Xe10-matching policy (ce67148b3).** The policy makes the Xe10's part the reference, which
ends the wait for an Intel 486 (option B is out). Row by row:

- Rows 2, 3 and 5: adopted. Each is a fixed result on the Xe10, and row 3 costs nothing.
- Row 1: adopted once the triage2 rows of `todo/capture-pending/cpusuite-triage.md` confirm it.
- Rows 4 and 6: unmodelled, and listed in `docs/dev/known-differences.md`. Each runs a fetch or a walk from
  before a change the program has just made: the stale-prefetch kind of quirk the policy names, on which
  software written for later PC-98 CPUs would fault.
- Rows 7 and 8: unmodelled, and listed there too. No capture gives a rule for ESP[31:16] = 9B01 or for the
  UMOV load's 0079.

`docs/dev/z486-local-patch.md` then drops its Intel-486 wait for these rows.

Rows of `docs/probes/CPUSUITE-XE10-triage.TXT` unless a run (`docs/probes/CPUSUITE-XE10-run1.TXT` to `run5`)
is named:

| # | the Xe10's CPU | evidence | z486 |
|---|---|---|---|
| 1 | INVD, WBINVD and INVLPG raise no #GP at CPL3, nor INVD in V86 at IOPL 0 | `tri_priv_mask` 00000007; `cpl3_priv_gp`; run3 `invd_wbinvd_cpl3` 00000000, `invlpg_ss_limit_gp` 00000001; run5 `v86_invd_gp` 0D010079 | #GP(0), as the Intel486 PRM |
| 2 | 0F 07 raises #DB as a trap after two bytes | `tri_0f07_pm`, `tri_0f07_rm` 01AA0002; `tri_opsweep` | #UD |
| 3 | BSWAP r16: CX = the low word of the 32-bit swap, upper half kept | `tri_bswap16` 89ABAB89; `bswap_486` | swaps 32 bits |
| 4 | MOV CR3 delivers the old tables' #PF for the next page's prefetch | `tri_cr3_race` 00012000 (one cold sample) | no fault (`cr3_walk_race_fault`) |
| 5 | the #PF of a GDT accessed-bit write reports CR2 = the descriptor's first byte | `tri_desc_cr2` 00009818 | +4 |
| 6 | after PG is set, the rest of the 16-byte line runs untranslated | `tri_pg_grace0/8/13` 30/38/3D | not measured |
| 7 | a 386 gate through a 286 TSS leaves ESP[31:16] = 9B01 | `tri_tss286_esp` 9B012FEC | zero |
| 8 | UMOV's memory forms do not reach normal memory (the load gives 0079) | `tri_umov` 99000000 | runs as MOV |

`nw_lock` counts 11 on the part and 12 on z486; the program accepts both. Rows 2 and 3 are also (J) and (H) of
`todo/capture-pending/cpuedge-core-recapture.md`.

**The conflict.** `docs/dev/policies.md` ("The CPU replicates the real physical CPU") makes the Xe10's part
the reference. `docs/dev/z486-local-patch.md` keeps these rows open until an Intel 486 data point. The part is
Am486-class (signature 0x0432, no CPUID), so a row may be AMD-only, and the project has no Intel 486. No
software is known to depend on any row.

**Options:**

- (A) The policy governs. Rows 1, 2, 4, 5 and 6 are defined behaviour and are adopted; 3, 7 and 8 are
  undefined results, matched only if used or free (3 is free).
- (B) Keep waiting for an Intel 486. Nothing changes.
- (C) Adopt 1, 2, 3 and 5 now; take 4 and 6 after a Dhrystone and boot-golden measurement, since they touch
  the prefetch timing; document 7 and 8. **Recommended.**

**Before rows 1, 4 and 6 are adopted,** the triage2 pack runs on the Xe10 (`tri2_priv_invlpg`, `tri2_cr3_all`,
`tri2_pg_grace1/2/3/8wb/8cd`); it and the core runs are `todo/capture-pending/cpusuite-triage.md`.

**Done when:** the option is recorded and `docs/dev/policies.md` and `docs/dev/z486-local-patch.md` state one
rule. Each adopted row is a fork change first, with a fail-first program from the value above, then
re-vendored with its Dhrystone and boot golden; each kept row has its reason in
`docs/dev/z486-local-patch.md`; and `docs/probes/README.md` names the pack's fork commit and harness version
for run1 to run5, whose BEGIN rows carry no identity.
