# CPU outlier instructions.

- Status: **WORK**
- Theme: cpu

The machine's CPU is an Am486-class part at 100 MHz
(reset signature 0x0432, family 4 model 3, no CPUID: XE10T `/ID` `cpuid=0`,
`docs/probes/XE10T-XE10.TXT`; `docs/dev/z486-local-patch.md`). The core's CPU being uniformly slower than the machine
(its 90 MHz clock, about 11 %) is accepted; specific instructions, calls or memory accesses that
cost much more than a 486's are followed up in the z486 fork. The goal is clock-for-clock
timing, slow instructions first (`docs/dev/policies.md`, "The CPU's per-instruction timing
replicates the real CPU"). The machine's rows for this comparison are XE10T `/CPU`'s
`R CPU CLI/STICLI/LOOP/DECJNZ/CALLN/CALLF/INTIRET` at `docs/probes/XE10T-XE10.TXT:38-45` (the
probe's templates are `tools/hwprobe/xe10t/sec_cpu.inc`; the CALLF row's far pointer is unaligned,
35.6 clocks on the machine). The i486 targets (MAME `src/devices/cpu/i386/cycles.h`, 486 column,
lines 57/66 CLI/STI 5, 184 CALL rel 3, 185-186 CALL r/m 5, 197 RET 5, 207 LOOP taken 6, 187 CALL
far 18-20, 199 RETF 13, 214 INT n 30, 220 IRET 15) are upper bounds for the equal-clock goal; the
machine's measured rows win where they differ. Misaligned main-memory accesses on the machine
(XE10W `/MISAL2`, `docs/probes/XE10W-XE10-MIS2RUN1.TXT`, ns per access, L1-warm): a word load
across a dword 87.6, across a 16-byte line 87.5; a dword load at offset 1 88.7, across a line
88.7; stores aligned 102.2, across a dword 199.1; `rep movsw` to an odd destination 149.6,
`rep movsd` to one 201.9; a missing line 327; `rep movsw` from the GVRAM to main memory 777 ns a
word (`GMVR_0_V`).
The vendored CPU is the six-stage core (upstream `f150aef` plus the fork's series,
`docs/dev/z486-local-patch.md`); every core-side ratio measured before it (the outliers listed
against an older core, CLI/STI, near CALL, INT/IRET, LOOP, the dword-crossing load path) is
void until the core runs are repeated on it. Its real-mode CALL m16:16 + RETF pair is 45 clocks
(`real_far_tail`), a decided difference (`docs/dev/trade-candidates.md` T110), not an open outlier.
The next step: run `XE10T /CPU` and `XE10W /MISAL2` on the current core (the same binaries as
the machine's), commit the captures under `docs/probes/core/`, and list the outliers
`xe10t_decode.py` compare then shows, slow instructions first. The real-mode vector read on the
L1 probe path (T75) belonged to the replaced CPU and is re-proposed on this one only if the
`/CPU` INT/IRET row is still an outlier.
The hardware-interrupt latency rows (`todo/interrupts/irq-entry-latency.md`'s `/IRQS` LAT, `todo/capture-pending/xe10t-core-run.md`'s `IRQ0_ENTRY`) are not an
INT-sequence measure on their own: their windows carry PIT reads and the handler's latch OUT,
whose cost differs between the machines, so an INT/IRET cycle target taken from them is net of
each side's I/O cost.
**Done when:** per outlier, in the fork first: (a) a fork
   test (`tests/`, one per instruction: CLI/STI, LOOP, CALL near/RET, INT n/IRET) asserts the
   clock count to the machine's measured value (from the `R CPU` row at
   `docs/probes/XE10T-XE10.TXT`, PIT ticks converted at the probe's per-unit scale) or, where no
   row exists, the i486 table above, and FAILS on the fork before the change; (b) the fork's
   `make -C tests test-release JOBS=4` passes and the change's Dhrystone, boot-golden (T75-style
   trades are raised, not decided) and `/CPU` row effects are reported per change; (c) the fork
   commit is re-vendored per AGENTS.md and the core's `/CPU` capture shows the row within a few
   percent of the machine's equal-clock ratio. An outlier left alone is recorded as a trade in
   `docs/dev/trade-candidates.md`.
