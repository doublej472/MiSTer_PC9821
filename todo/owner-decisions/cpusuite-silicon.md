# CPUSUITE on the Xe10: the silicon differences z486 does not follow.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

The Xe10 CPUSUITE runs (`docs/probes/CPUSUITE-XE10-run1.TXT` .. `run5.TXT`) and the triage pack
(`docs/probes/CPUSUITE-XE10-triage.TXT`, sources in `tools/hwprobe/cpusuite/triage/`) led to the
fork changes in `docs/dev/z486-local-patch.md`, "CPU behaviour taken from the real machine". These
rows still differ (rows of the triage capture unless a run is named; z486's behaviour after the
arrow):
1. INVD, WBINVD and INVLPG run at CPL3 (`tri_priv_mask` `data=00000007`, `cpl3_priv_gp`;
   `invd_wbinvd_cpl3` `data=00000000` and `invlpg_ss_limit_gp` `data=00000001`, run3) and INVD
   in V86 at IOPL 0 (`v86_invd_gp` `data=0D010079`, run5, the #GP is the HLT after it); the
   Intel486 PRM and every reference make them CPL0-only -> z486 raises #GP(0). Until
   `tri2_priv_invlpg` is captured, the row reads "raise no #GP at CPL3", not "run".
2. 0F 07 raises #DB as a trap after two bytes (vector 1, no error code): `tri_0f07_pm`/`_rm`
   `data=01AA0002`, `tri_opsweep`'s one mismatch -> z486 raises #UD (also `todo/capture-pending/cpuedge-core-recapture.md` (J)).
3. BSWAP r16 leaves CX = the low word of the 32-bit swap, ECX[31:16] kept: `tri_bswap16`
   `data=89ABAB89`, `bswap_486` -> z486 swaps all 32 bits (also `todo/capture-pending/cpuedge-core-recapture.md` (H)).
4. MOV CR3 delivers the old tables' #PF for the prefetch of the next page: `tri_cr3_race`
   `data=00012000` (CR2 = that page) -> z486 does not (`cr3_walk_race_fault`, which the six-stage
   core passes: it walks no code page ahead of older work).
5. The GDT accessed-bit write #PF reports CR2 = the descriptor's first byte: `tri_desc_cr2`
   `data=00009818` -> z486 reports the high dword (+4).
6. After MOV CR0 sets PG only the rest of the current 16-byte line runs untranslated:
   `tri_pg_grace0/8/13` `data=30/38/3D` -> how much the six-stage z486 runs untranslated is not
   measured (the core-side triage run gives it). No fork test program asserts the grace until the
   triage2 Xe10 run (`tri2_pg_grace1/2/3/8wb/8cd`, below) gives the evidence.
7. A 386 interrupt gate from ring 3 through a 286 TSS leaves ESP[31:16] = 9B01h (an internal
   leftover): `tri_tss286_esp` `data=9B012FEC` -> z486 zero-extends SP0.
8. UMOV's memory forms do not access normal memory (the store does not land, the load gives
   0079h): `tri_umov` `data=99000000` -> z486 runs them as MOV, the documented user-mode
   meaning; that UMOV raises no #UD and its register form moves is adopted. The `nw_lock` count
   also differs (11 on the part, 12 on z486; the program accepts both). z486 keeps its behaviour
   for every row: `docs/dev/z486-local-patch.md` adopts a row only when an independent source
   corroborates the capture (CPUEDGE's R and K, `todo/capture-pending/cpuedge-core-recapture.md`, adopted on the capture alone, are the
   exceptions) and holds these rows open "until an Intel 486 data point". **The conflict to rule
   on:** `docs/dev/policies.md` ("The CPU replicates the real physical CPU") already says the
   expected value comes from the Xe10 probe where Intel's manuals are silent, contradict
   themselves or disagree with the Xe10's CPU, and matches an UNDEFINED result only when
   software uses it or the match costs nothing; the corroboration rule is stricter than that
   text for the defined rows. The Xe10's part is Am486-class
   (reset signature 0x0432: family 4, model 3; no CPUID; 100 MHz),
   so a row may be AMD-only and an Intel 486 may differ; no Intel 486 is available to this
   project (open question: whether one can be borrowed). **Options.** (A) The policy governs:
   the Xe10 is the reference, no Intel 486 needed. Rows 1, 2, 4, 5, 6 are architecturally
   defined behaviour the part differs on, so each is adopted; rows 3, 7, 8 are undefined results
   and follow the used-or-free rule (3 is free: no 16-bit BSWAP software is known; 7 and 8 need
   extra logic for a leftover and for a memory-less UMOV, so they stay documented, not matched).
   Cost, per row, to be reported by the fork change with its Dhrystone/boot-golden attribution
   (not yet measured): rows 1 and 5 drop a privilege check or change one address mux (expected
   area-neutral or smaller); row 2 re-points an opcode's microcode from #UD to a #DB trap; rows
   4 and 6 depend on the prefetch pipeline's timing (the old-table walk of the next line, the
   16-byte grace) and are the risky ones: they must not move the boot golden or Dhrystone
   without a trade entry (`docs/dev/trade-candidates.md`). Software affected: none known for any row
   (DOS, Windows 95, the game list never relied on them in the suite; INVD/WBINVD/INVLPG at CPL3
   or V86 is only reachable by a ring 3 or V86 program, a protected-mode extender probing
   privilege being the one conceivable user). (B) Keep the corroboration rule: nothing changes,
   an Intel 486 (or an independent source) must run the same programs first and each row is
   recorded as common to the 486 or AMD-only; cost: waits on hardware this project does not
   have, the eight rows stay open indefinitely. (C) Mixed: adopt the rows with a zero-cost match
   (1, 2, 5, and 3 per `todo/capture-pending/cpuedge-core-recapture.md` (H)) now, keep 4 and 6 (timing) behind a Dhrystone/boot-golden
   measurement, leave 7 and 8 documented. Recommended default if the owner does not decide: (C).
   **Done when:** the owner has ruled A, B or C and `docs/dev/policies.md` and
   `docs/dev/z486-local-patch.md` state one rule (the corroboration sentence removed or the policy
   amended). For A or C each adopted row is a fork change FIRST (fail-first fork test program
   from the row's `data=` value above, the CPUSUITE program corrected to expect the part's
   value, `make -C tests test-release JOBS=4` in the fork), re-vendored per
   `docs/dev/z486-local-patch.md`, with the z486 suite count, Dhrystone and the boot golden reported
   per change; each kept row has its reason written in `docs/dev/z486-local-patch.md` (used-or-free
   for 3, 7, 8). For B an Intel 486 runs CPUSUITE run1..run5 and the triage pack and each row is
   recorded common to the 486 or AMD-only. Row 6's Xe10 data are captured (`tri_pg_grace*`), but rows 4 and 6
   need an Xe10 run of the triage2 pack (`tools/hwprobe/cpusuite/triage2`: `tri2_cr3_all`,
   every trial, cold and warm, EIP[7:0]; `tri2_pg_grace1/2/3/8wb/8cd`) before adoption. Row 4's
   first data rest on one sample: `tri_cr3_race`'s #PF handler reports and halts on the first fault, so
   only trial 0 runs, cold (plausible); before row 4 is adopted, the triage variant logs CR2
   and EIP per trial and resumes, with a second pass on warmed lines, on the Xe10. The run1..5
   captures record no pack identity (the BEGIN row names only `V1 PROGRAMS=n`, and cited
   programs changed after the capture commit): `docs/probes/README.md` records the pack's fork
   commit and harness version, and the pack prints them. No core run of the triage pack
   exists: the z486 side comes from the fork's bench, so the same pack (fork 6833250, as
   `tools/hwprobe/README.md` describes) runs through CPUSUITE on the core and is committed
   under `docs/probes/core/`.
