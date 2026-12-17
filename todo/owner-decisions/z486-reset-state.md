# z486 reset-state divergences.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

One open divergence (the FPU); the
IDTR/GDTR, cache and reset-EDX halves are answered. **Now (core):** `CR0` resets to `0x00000010`
(`src/z486/z486.sv:4566` `CR0            <= 32'h0000_0010;`; the
datasheet value is `0x60000010`). EDX at reset is the Xe10's
`0x00000432` (`src/z486/z486.sv:4556` `gpr[2]         <= 32'h0000_0432;`), checked whole
by `src/z486/tests/tb_reset_dtr.sv`. No FPU:
`localparam ENABLE_X87 = 1'b0;` (`z486_mister.sv:166` `localparam ENABLE_X87 = 1'b0;`).
**Machine (Xe10, Am486-class, reset signature 0x0432, no CPUID):** at the DOS prompt
`CR0 = 0x00000032` and
`fpu_sw=0000 fpu_cw=037F`, i.e. FNINIT answers (`docs/probes/KIT1-XE10-CFG0.TXT:78`); the core
prints `CR0 = 0x00000030`,
`fpu_sw=5A5A fpu_cw=5A5A` (`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-CFG0.TXT:78`), so MP (bit
1) differs only because the BIOS sets it when it finds an FPU. Straight after a CPU-only reset
(out 0xF0, SHUT0 clear, return through 0000:0404, no POST): `cr0=00000030` (CD and NW clear: the
ITF clears them whatever the reset value) and `edx=00000432`
(family 4, model 3, stepping 2) (`docs/probes/KIT2-XE10-RSTDTR.TXT:2`). IDTR/GDTR are
`FFFF:00000000` on the machine and in NP2kai (`i386c/ia32/interface.c`, limits reset to 0xffff);
the fork resets both to `FFFF` (z486 `d5cf5bd`, vendored, `src/z486/tests/tb_reset_dtr.sv`). The
core's only RSTDTR capture (`docs/probes/core/KIT2-CORE-KIT-RSTDTR.TXT`:
`idt=03FF ... cr0=00000030 edx=00000420`) predates the fix, and `KIT2-XE10-RSTDTR.TXT` cannot
show that the reset loads FFFF (the value could be the BIOS's); the RSTDTR sentinel build runs on
the core, then kit-2 style on the Xe10. **Software affected:** none known.
Only code that reads DX after a reset (CPU detection through the reset signature) or tests
FNINIT/CR0.MP sees these; the BIOS and the booted DOS programs run without them, and FPU-using
software currently takes the no-FPU path. **Decision:** (b) below is decided: EDX after reset
is the Xe10's `0x00000432`. (a) is open, with costs: (a) FPU
(`ENABLE_X87` 0 -> 1): the machine has one, so FPU-detecting software takes its FPU path and MP
matches; cost is area/timing on the DE10-Nano (not measured in this tree: a fit with
`--ENABLE_X87` and the `pll_hdmi` floor would be needed, per `docs/dev/fitting.md`), and it is an
area trade the maintainer decides; and a correctness cost: the fork's x87 has known gaps that
become guest-visible once it is enabled (today it is compiled out,
`src/z486/z486_eu3_x87.sv:117` `if (ENABLE_X87) begin : gen_x87`). They are fork work owed before
or with (a), and were listed against an earlier x87; the six-stage core's x87 (upstream
`f150aef`, `z486_eu3_x87.sv`) is re-checked against each before (a) is taken: FST ST(i) (DD D0+i), FSINCOS, FXTRACT, FPREM1, FYL2XP1 and FBLD retire as no-ops
(`build_x87_command_decode.py`, `x87_control.sv`); FUCOMPP is decoded as a signalling compare;
FPREM raises no exceptions and never reports an incomplete reduction; FYL2X, FSCALE, F2XM1 and
FPTAN mishandle zero, infinity, NaN and empty-register cases; FXCH with one empty register
destroys the other register's value; an FLDCW that unmasks a pending exception does not set
ES/B; the unmasked-exception write and pop rules and `busy_n` timing (`x87_control.sv`);
FADD/FSUB/FMUL never flag exponent overflow or underflow; FIST of |x| >= 2^53 rounds at the
wrong bit; DE is never raised for FADD/FSUB/FMUL/FCOM or FLD m32/m64, and an FLD m32/m64
denormal gets tag 10; precision control is applied to transcendental results; the NaN chosen
between two NaNs is always the first operand's (`x87_executor.sv`); unnormals,
pseudo-infinities and pseudo-NaNs are accepted as operands (`x87_pkg.sv` `x87_from_m80`); keep 0 and the FPU is absent. (b) Reset EDX:
decided, `0x00000432` (`KIT2-XE10-RSTDTR.TXT:2`). **Done when:** (a) is decided on this data;
a core RSTDTR capture (`tools/hwprobe/rstdtr`, run in the kit-2
image) on the current build reads
`reset idt=FFFF:00000000 gdt=FFFF:00000000 cr0=00000030 edx=<decided value>` and is committed
under `docs/probes/core/` replacing the stale one; and if (a) is taken, the x87 gaps listed
in (a) are fixed in the fork (each with a fork test whose expected value comes from the
Intel486 PRM) or recorded as accepted divergences in `docs/dev/z486-local-patch.md`, before
`ENABLE_X87` ships as 1.
