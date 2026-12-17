# A V86 or real-mode fault on the fetch past IP FFFF pushes EIP 00010000h.

- Status: **WORK**
- Theme: cpu

A V86 instruction issued at IP FFFE whose fetch runs past FFFF faults with the pushed EIP
00010000h on the vendored CPU; the CPU it replaced pushed 0 (Star Cruiser 2's intro under
EMM386: V86 code at 5E70 runs to FFFE and the next issue is 5E70:00010000). The
reverse holds for `INT n` at IP FFFE: the replaced CPU pushed 00010000h, the vendored one pushes
0. Neither matters to EMM386 once a CPL-0 IRETD to V86 ignores EIP[31:16] (fork `c463f2f`), but
a V86 monitor that compares or adds to the pushed EIP sees the difference. **Next:** the
expected pushed EIP from the references (NP2kai `i386c/ia32`, qemu `seg_helper.c`, MAME
`i386`) for both cases, then a fork test program pinning it, and a fork fix if the vendored CPU
differs. The differential harness that found both is `iret_v86_eip_hi`'s, described with its
cases in the fork commit `c463f2f`.
