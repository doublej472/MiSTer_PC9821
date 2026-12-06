# 6. CPU: instruction timing against the Xe10

The z486 fork's per-instruction timing and the CPU behaviours that differ from the machine; the work is
done in the fork first (`AGENTS.md`, "The CPU: fork first").

160. **CPU outlier instructions.** **WORK.** The machine is a 486 at 100 MHz (XE10T `/ID`:
    `cpuid=0`; `docs/probes/XE10T-XE10.TXT`). The core's CPU being uniformly slower than the machine
    (its 90 MHz clock, about 11 %) is accepted; specific instructions, calls or memory accesses that
    cost much more than a 486's are followed up in the z486 fork. The goal is clock-for-clock
    timing, slow instructions first (`docs/policies.md`, "The CPU's per-instruction timing
    replicates the real CPU"). Outliers at equal clock (XE10T `/CPU`, core vs machine; the machine's
    rows are `R CPU CLI/STICLI/LOOP/DECJNZ/CALLN/CALLF/INTIRET` at
    `docs/probes/XE10T-XE10.TXT:38-45`; the probe's templates are
    `tools/hwprobe/xe10t/sec_cpu.inc`): CLI/STI about 1.8x, near CALL 1.5-1.8x, INT/IRET about 1.5x
    (also through BIOS INT 18h, 1.45-1.53x), LOOP about 1.4x. Cause: these still run the 80386
    microcode sequences (late or redundant queue flushes, the V86 IOPL gate in real mode, a 5-word
    real-mode CS load). The i486 targets (MAME `src/devices/cpu/i386/cycles.h`, 486 column, lines
    57/66 CLI/STI 5, 184 CALL rel 3, 185-186 CALL r/m 5, 197 RET 5, 207 LOOP taken 6, 187 CALL far
    18-20, 199 RETF 13, 214 INT n 30, 220 IRET 15) are upper bounds for the equal-clock goal; the
    machine's measured rows win where they differ. Fork clocks of the XE10T `/CPU` replica (fork
    `d5d0974`, which the vendored `2dbd0bc` contains; fork simulator): CLI/STI 4.8, STI+CLI 9.8,
    LOOP not taken 6.7, CALL m16:16 + RETF 35.0 with an aligned pointer, RETF 19.2, IRET 32.0, INT n
    + IRET 59.0. A further outlier the CALLF row shows: an access crossing a dword boundary takes
    paging's crossing path, 10.5 clocks for a load instead of the 486's about
    4. A direct load inside one 16-byte line takes 4.5 (one crossing a line 10.5); a microcode read
       does not, and the probe's own CALLF row has its far pointer unaligned (42.2, machine 35.6):
       extending the two-dword probe to microcode reads is the next step there. Still open, as
       proposals: near CALL/RET (a `call-rel` redirect from the D2 target, RET from the load data,
       CALL r/m as a recipe; Dhrystone moves), LOOP taken (8.9; JCNT1 on eCX, or a hardwired
       `loop-rel`), the INT/IRET IOPL gate outside V86 (a !VM entry overlay, -2 each), and the
       real-mode vector read on the L1 probe path (a trade: -1 per warm INT, +1 on the boot golden;
       `docs/trade-candidates.md` T75, fork branch `outliers-p5a`). No capture of `/CPU` on a core
       build carrying `d5d0974` is in `docs/probes/core/` yet (only the machine's rows exist), so
       the equal-clock ratios above come from the older core run and the fork simulator: run
       `XE10T /CPU` on the current core (the same binary as the machine's) and commit the capture,
       then `xe10t_decode.py` compare gives the current ratios. Misaligned main-memory accesses
       (XE10W `/MISAL2`, `docs/probes/XE10W-XE10-MIS2RUN1.TXT` against
       `docs/probes/core/XE10W-CORE-rc-c03da744-s3-XE10-MIS2RUN1.TXT`, ns per access, L1-warm): a
       word load across a dword 87.6 on the machine, 98.4 on the core; across a 16-byte line 87.5
       against 165.1 (1.9x); a dword load at offset 1 88.7 against 109.6, across a line 88.7 against
       176.2 (2x). The other way round, the core is faster: stores (aligned 102.2 against 80.8,
       across a dword 199.1 against 160.5), `rep movsw` to an odd destination 149.6 against 86.6 and
       `rep movsd` to one 201.9 against 117.2, a missing line 327 against 255. These are left for
       the fork (the line-crossing load is the paging crossing path above). With the Xe10 read
       period in place (`docs/probes/core/XE10W-CORE-grcgrd-d6722e67-s3-XE10-MIS2RUN1.TXT`),
       `rep movsw` from the GVRAM to main memory is 652 ns a word on the core against 777 on the
       machine (`GMVR_0_V`): the machine's string move adds its RAM store after the read, the core's
       overlaps. Software affected: none known by name; every CPU-bound guest (Dhrystone, DOS games)
       runs slower by the ratios above. **Done when:** per outlier, in the fork first: (a) a fork
       test (`tests/`, one per instruction: CLI/STI, LOOP, CALL near/RET, INT n/IRET) asserts the
       clock count to the machine's measured value (from the `R CPU` row at
       `docs/probes/XE10T-XE10.TXT`, PIT ticks converted at the probe's per-unit scale) or, where no
       row exists, the i486 table above, and FAILS on the fork before the change; (b) the fork's
       `make -C tests test-release JOBS=4` passes and the change's Dhrystone, boot-golden (T75-style
       trades are raised, not decided) and `/CPU` row effects are reported per change; (c) the fork
       commit is re-vendored per AGENTS.md and the core's `/CPU` capture shows the row within a few
       percent of the machine's equal-clock ratio. An outlier left alone is recorded as a trade in
       `docs/trade-candidates.md`.
