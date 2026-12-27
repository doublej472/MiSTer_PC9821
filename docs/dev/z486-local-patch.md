# z486: the vendored CPU and its diff map

How to change the CPU in `src/z486/`, what its fork adds to upstream, and where it follows the real
Xe10's CPU or keeps its own behaviour.

`src/z486/` is a **plain copy** of a fork of [nand2mario/z486](https://github.com/nand2mario/z486):
upstream's six-stage core at `f150aef`, then a series of single-purpose commits. Each commit gives its
reason in the fork's log.

**Vendored commit:** the fork's `877574e`; its `main` is at `514cf42` until a hardware run.

## The fork-first rule

Never edit `src/z486/` directly, not even a comment. Make the change in the fork first, then re-vendor
it. Then the next re-vendor has nothing to re-apply. Changes for area, timing and simplicity are welcome
on the same route.

- **The series stays rebased** onto the latest upstream z486.
- **The fork's `main` holds exactly the commit vendored here.** The order is:
  1. Vendor the commit on a lane from a local checkout, and run that core on hardware.
  2. Push the commit to a branch of the fork, with the maintainer's approval.
  3. Merge the lane, then move the fork's `main` to the commit. If the series was rebased this is a
     force-push, and the previous `main` stays under an `archive/` tag.
- **Emergency only:** a fix that must land here first is a marked `LOCAL PATCH (PC-9821 core)` block, a
  numbered entry under [Local patches](#local-patches) and a row in the diff map. It is owed to the fork,
  and the next re-vendor should empty the map again.

**The CPU contract.** A change keeps these numbers, or reports the new ones with a per-change
explanation:

| check | required result |
|---|---|
| `bash tests/pc9821/run_z486_suite.sh` | every program passes, 375/375; the runner fails below 375 |
| `make -C src/z486/tests dhrystone JOBS=4` | `201346 cy / 121837 instr / CPI 1.653`, exactly ([`dhrystone-numbers.md`](dhrystone-numbers.md)) |
| `bash tests/pc9821/run_boot.sh` | `CYCLES used=1722164` |

A change that costs the guest cycles is raised in [`trade-candidates.md`](trade-candidates.md).

## Re-vendoring

1. In the fork, run its release gate: `make -C tests test-release JOBS=4`.
2. Replace the tree with the fork commit. The `rm -rf` removes untracked output that gate runs leave,
   and `-f` adds files that `src/z486/.gitignore` would silently skip.

   ```
   git rm -r -q src/z486 && rm -rf src/z486 && mkdir -p src/z486
   git -C <fork> archive <sha> | tar -x -C src/z486
   git add -f src/z486
   ```

   The result must hold every path in `git -C <fork> ls-tree -r --name-only <sha>`.
3. Update the vendored commit above.
4. Check the map against the vendored commit:
   `python3 tools/check/check_z486_patch_diff.py --upstream <fork clone>`, or set `$Z486_UPSTREAM`.
   The check reads the vendored commit from this page and compares at that commit, whatever the clone's
   HEAD is. Without a clone, or with one that lacks the commit, it prints SKIP and exits 2. That is never a
   pass.
5. Run the gates in [`gates.md`](gates.md) and report any number that moved, with its explanation.

**Never relax the map** to make the checker pass. Its `--selftest` proves it can still fail, and needs
no checkout.

## What the fork adds

- **PC-98 memory map** (`z486_memmap.svh`, `z486_cache_map_pkg.sv`, `z486_pc98_preset.svh`): compile-time
  classes for device windows, no-allocate windows and cacheable RAM up to `ram_cache_top`.
  `win0_unmapped` opens window 0 at run time. The PC-98 preset keeps the VGA window, the device window
  0xE0000-0xE7FFF and the PEGC linear window 0xF00000-0xF7FFFF out of both L1 caches (NO_ALLOC), so code there
  runs the bytes the window holds now.
- **Cache control**: INVD, WBINVD and the `cache_flush` port drain the stores and clear both L1 caches.
  CR0.CD, CR0.NW and page-level PCD reach both caches.
- **Test registers** TR3-TR7, for the TLB and cache (`ENABLE_TLB_TEST`).
- **Gated clock**: the CPU has no speed input. The core gates its clock in
  `src/pc9821/core/pc9821_cpu_throttle.sv` and `pc9821_cpu_clk.sv`.
- **Debug tap** (`ENABLE_HW_DEBUG`): selector 19h holds the last page fault's error code and SP.
  `pc9821_cpu_dbg_adapter.sv` feeds it to the debug instruments.
- **Reset state**: EDX = 00000432h, the Xe10's (`docs/probes/KIT2-XE10-RSTDTR.TXT`).
- **Fetch ordering**: an instruction page walk waits for every older instruction. A store through another
  linear page that maps a code page flushes the prefetched code.
- **Test modes**: `tb_protected_mode` with `PC98_MAP=1` runs the PC-98 map programs, and
  `make dhrystone-pc98` runs Dhrystone on that map.
- **Correctness fixes**, each with a program under `src/z486/tests/programs/`.

## CPU behaviour taken from the real machine

The Xe10's CPU is an Am486-class part with reset signature `0x0432` and no CPUID. It ran the z486 test
programs as CPUSUITE (`docs/probes/CPUSUITE-XE10-run1.TXT` to `run5.TXT`,
`docs/probes/CPUSUITE-XE10-triage.TXT`) and the CPUEDGE probe (`docs/probes/CPUEDGE-XE10.TXT`). The fork
follows it in the rows below. Each has a test program that failed before the change.

A CPUSUITE behaviour beyond the first three rows is taken only where an independent source supports the
capture. Three CPUEDGE rows, marked "capture alone", have no such source.

| behaviour | evidence beside the capture | test program |
|---|---|---|
| IDIV completes the overflows the 486 divider misses (below) | US patent 5,689,721, SingleStepTests | `idiv_quotient_bounds`, `div_edges` |
| Every #DB pushes RF as found, so 0 | - | `fault_rf_gd` |
| A new-stack overflow on any privilege switch raises #SS with the new SS, plus EXT for an exception | - | `int_newstack_ss`, `exc_newstack_ss` |
| DR6 bit 12 keeps a written 1 | Intel SDM vol. 3, Bochs | `dr_regs`, `mov_dr_cr3_preserve` |
| A repeated CMPS/SCAS that faults later pushes the flags from before the instruction | Intel SDM vol. 2 | `rep_string_fault_progress` |
| An error code is a 2-byte write into its 4-byte slot | Intel SDM vol. 3 | `errcode_word_push` |
| DR6.B0-B3 report only enabled breakpoints | AMD APM 24593 13.1.1.3 | `debug_bn_disabled_clear` |
| UMOV (0F 10-13) runs as MOV; its odd memory forms are not modelled | R. Collins, "Undocumented OpCodes: UMOV" | the opcode sweep |
| A real- or V86-mode JMP/CALL beyond the CS limit faults at the transfer, nothing pushed | Intel SDM vol. 2, 86Box | `xfer_limit_real`, `xfer_limit_v86` |
| MOV to or from CR, DR and TR ignores the ModR/M mod field | Intel SDM vol. 2 | `mov_crdr_mod` |
| A data-breakpoint #DB replaces DR6.B0-B3 with its own matches | capture alone; the SDM permits it | `debug_frame_dr6` |
| Of F2 and F3 on one string instruction, the first wins | capture alone | `rep_prefix_first` |
| DAA and DAS set OF to the signed overflow of the correction | undefined in the manuals | `daa_das_of` |
| Opcode F1 traps through vector 1 with DR6 unchanged | Intel SDM vol. 2, INT1 | `icebp_db` |
| A page fault met while a page fault is delivered leaves CR2 at the first address | capture alone, for the #PF whose IDT gate is on a not-present page (`CPUEDGE-XE10-2.TXT` P-PF-IDTPF); a fault in the stack pushes, the new SS:ESP or a task gate's TSS is not captured and the core holds CR2 there too | `pf_pf_df_cr2` |

**The IDIV rule.** The quotient is negative and just out of range: |dividend| = 2^(2n-2) +
2^(n-1)*|divisor| + r, with 0 <= r < |divisor| and n = 8, 16 or 32. The part then returns quotient 2^(n-1)
instead of raising #DE.

**Accepted test differences.** The three `*_newstack_ss` programs compare only the error code's low word,
because the upper half is reserved. `nw_lock` accepts the part's 11 beside z486's 12. No program asserts
how much code runs untranslated after MOV CR0 sets PG. The 386EX SingleStepTests disagree on the repeated
CMPS/SCAS flags; the fork's runner expects the 486 result.

Eight CPUSUITE results of the Xe10's part are not followed yet. Under the Xe10-matching policy
([`policies.md`](policies.md#behaviour)) rows 1, 2, 3 and 5 are to be adopted in the fork, and rows 4, 6, 7 and 8 stay
unmodelled ([`known-differences.md`](known-differences.md)): `todo/cpu/cpusuite-silicon.md`.

## Differences from the i486 the fork keeps

The fork's README lists them too. Each has a program under `src/z486/tests/programs/`.

- **TLB geometry**: 32 sets x 2 ways with one LRU bit per set. The i486 has 8 sets x 4 ways with
  pseudo-LRU. TR6 and TR7 show this geometry, so TR7.REP reads way 0 or 1 (`test_regs` case 8).
- **A forwarded load allocates no L1D line**: a load right behind a store to the same address takes the
  store's data, and the line stays uncached. An i486 fills it (`wbinvd_pm_priv`). This shows only when
  cacheable RAM changes without a snoop, which this core does not do: DMA writes are snooped, the mapping
  ports flush the L1s, and banked regions are uncached.
- **Far transfers**: a real-mode CALL m16:16 and RETF pair takes 45 clocks, against the i486's 30
  (`real_far_tail`).

## Local patches

None.

### Verified diff map (the fork at the vendored commit)

The checker reads this table. A plain copy has the single `(none)` row, and the check then reports
`Z486 PATCH MAP: PASS (0 documented files, 0 deliberately not carried, 0 tree-only, ...)`.

| file | entries |
|---|---|
| (none) | the tree is a plain copy of the fork: no LOCAL PATCH/ADD, nothing only in upstream, nothing only in the tree |
