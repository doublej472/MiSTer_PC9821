# z486 reset state: the FPU.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

The Xe10's CPU has an FPU; the core's has none (`ENABLE_X87 = 1'b0` in `z486_mister.sv`). The other reset
differences are settled: part (b), EDX = 0x00000432, and IDTR/GDTR limits FFFF
(`src/z486/tests/tb_reset_dtr.sv`; `docs/probes/KIT2-XE10-RSTDTR.TXT:2`, `cr0=00000030 edx=00000432`). CR0
resets to 10 where the data sheet says 60000010; the ITF clears CD and NW, so a guest does not see it.

At the DOS prompt the machine reads CR0 = 32 and `fpu_sw=0000 fpu_cw=037F`
(`docs/probes/KIT1-XE10-CFG0.TXT:78`), the core CR0 = 30 and `5A5A 5A5A`. Software that looks for an FPU takes
its no-FPU path.

**(a) Decision: enable the FPU?** Costs:

- Area and timing, not measured (a fit with `--ENABLE_X87`, `docs/dev/fitting.md`).
- Correctness: these gaps were listed against an earlier x87 and must be checked again on the vendored one
  (`src/z486/z486_eu3_x87.sv`, `src/z486/x87/`): - FST ST(i) (DD D0+i), FSINCOS, FXTRACT, FPREM1, FYL2XP1 and
  FBLD do nothing; FUCOMPP is decoded as a signalling compare. - FPREM raises no exceptions and never reports
  an incomplete reduction; FYL2X, FSCALE, F2XM1 and FPTAN mishandle zero, infinity, NaN and empty registers;
  FXCH with one empty register destroys the other. - An FLDCW that unmasks a pending exception does not set
  ES/B; the unmasked-exception write and pop rules and the `busy_n` timing are wrong; FADD, FSUB and FMUL
  never flag overflow or underflow; DE is never raised for FADD, FSUB, FMUL, FCOM or FLD m32/m64. - FIST of
  2^53 and above rounds at the wrong bit; an FLD m32/m64 denormal gets tag 10; precision control is applied to
  transcendental results; of two NaNs the first operand's is always taken; unnormals, pseudo-infinities and
  pseudo-NaNs are accepted.
  - A page fault on an x87 memory operand is lost: FNSTENV, FNSAVE, FLDENV and FRSTOR on a not-present page do
  nothing and raise no #PF, and an FST m64 that crosses into a not-present page can be skipped. P2i Lab's fix
  (github.com/P2i-Lab/z486, branch `x87-memory-faults`, commit `80530ce`, Apache-2.0, test `x87_page_fault`)
  applies to the vendored `bfed818`; taking it adds "with contributions by P2i Lab" to `NOTICE`.

**Owner (2026-12-21):** the core runs without the x87; the FPU waits until the core has room for it.

**The reset line** (kit 13 step 27, the sentinel build of `tools/hwprobe/rstdtr`): the Xe10 and the core print the same reset line, `reset idt=FFFF:00000000
gdt=FFFF:00000000 cr0=00000030 edx=00000432 a20=0`, after the sentinels 1234 and 2345:00ABCDE0
(`docs/probes/KIT13-XE10-RSTDTR.TXT:2`, `docs/probes/core/KIT13-CORE-9511e55a0-s3-RSTDTR.TXT:2`); only the
`pre cr0` differs (32 against 30, the MP bit with the FPU). Only decision (a) remains.

**Done when:** (a) is decided; if the FPU is enabled, each gap is fixed in the fork with a test from the
Intel486 PRM or accepted in `docs/dev/z486-local-patch.md`.
