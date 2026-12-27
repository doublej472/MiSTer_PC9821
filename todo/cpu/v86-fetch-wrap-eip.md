# The EIP pushed by a fault on a fetch past IP FFFF.

- Status: **WORK**
- Theme: cpu

In V86 or real mode, an instruction at IP FFFE whose fetch runs past FFFF faults with EIP 00010000h pushed on
the vendored CPU. `INT n` at IP FFFE pushes 0. Which values are right is not established for either case.
EMM386 is not affected, since a CPL-0 IRETD to V86 ignores EIP[31:16]; a V86 monitor that compares or adds to
the pushed EIP would be. The case came from Star Cruiser 2's intro under EMM386 (V86 code at 5E70 running to
FFFE).

**Done when:** the expected EIP for both cases is taken from NP2kai `i386c/ia32`, qemu `seg_helper.c` and MAME
`i386` (a probe on the Xe10 if they disagree), a fork test program pins it, and the fork is fixed where it
differs. The harness is the one for `iret_v86_eip_hi`, in fork commit `c463f2f`.
