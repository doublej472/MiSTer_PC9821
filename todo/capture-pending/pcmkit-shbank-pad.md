# The PCMKIT capture run on the Xe10: SHBANK and the pad.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Two steps of
the CF kit (`tools/hwprobe/pcm86ovf/mkpcmkit.py`, RUN.BAT steps 5 and 6) have no Xe10 capture
yet, and neither has a core capture of the same binary. The kit's other steps are answered.
PCMOVF is modelled (`docs/probes/XAUTO2-XE10-PCMOVF.TXT`,
`docs/probes/XAUTO2-XE10-PCMAUD-ring.txt`; `todo/audio/pcm86-status.md` holds what it leaves open). OPNAX /G is
benched (`docs/probes/XAUTO2-XE10-OPNAXG2.TXT`, `tb_pc9821_opna_brdy_return`,
`tb_pc9821_opna_irq29_write`). IDE640 ran in the XAUTO runs; its 0x0640/0x0641 rows are followed
up in `todo/probe-corrections/xauto-split-steps.md` (c).

**(a) SHBANK: the 0xF8000-0xFFFFF window after 0x043D/0x043F write orders `SHADOWW.TXT` lacks.**
Now: ONE register, `top_bank`, is written by both ports (`pc9821_iobus.sv`: `hit[HX_043D]` sets
it to `BANK_ITF` for 00/10/18 and `BANK_BIOS_TOP` for 02/12; `next_bank_043f` takes an 0xEx
select only `top_bank != BANK_BIOS_TOP`, otherwise the select is dropped). It is fitted to
`docs/probes/SHADOWW.TXT` st01-st08 (`tb_pc9821_shadoww_states`): 043D=02 then 043F=E8 or EE
still shows the BIOS top (st06, st03), and 043D=00 then 043F=E8/EE shows bank 4 = the ITF image
/ bank 7 (st04, st05). Not captured, so the single-register model is a guess:
1. AFT x (043D=02, 043F=Ex, 043D=00; x = E0 E2 E6 E8 EE): the core answers the ITF, because
   043D=00 overwrites `top_bank` and the dropped select is lost. A machine with two latches (the
   043F bank kept under 02 and shown again at 00) would show bank x. E8 cannot tell the two
   apart on the Xe10 (bank 4 has the ITF signature); EE, E0, E2 and E6 can.
2. RE0 (043D=00, 043F=EE, 043D=00): the core answers the ITF; a two-latch machine, bank 7.
3. UND x (043D=02, 043F=x, every Ex): the core shows the BIOS top for all; E8/EE are the
   st06/st03 controls, the rest are new. qemu-pc98 (`mem_bankctl_write`) would move the window
   for every Ex.
4. ALT/ALU a (043D=00, 043F=E8 or EE, then 043D=10/12/18) and ALX a (043D=a, 043F=E8): the core
   treats 10 and 18 as 00 (ITF) and 12 as 02 (BIOS top), from qemu `mem_bankflip_write`; no
   capture holds a 10/12/18 write at all. Test: run `SHBANK > SHBANK.TXT`
   (`tools/hwprobe/shbank/shbank.s`; interrupts off, no BIOS call while the window is switched;
   each row's name committed to disk before its writes, so a hang leaves the row as the last
   line; power-cycle, then run RUNJ) on the core first, then on the Xe10 (the PCMKIT `RUN` step
   5, ~a few seconds), then `python3 tools/hwprobe/shbank/shbank_decode.py <core> <xe10>`: each
   row's window is named by the REF rows' own signatures and printed against `core-fix` (the
   shipped model) and `core-old/QEMU`. Record: the ASF before/after rows (must match), REF
   E0-EE, and the verdict per row. Outcomes: every row `core-fix` -> recorded as matching, no
   RTL change; AFT/RE0 show bank x -> split the register (a 043D latch and a 043F bank latch,
   043D=00 un-overriding the bank), add the rows to `tb_pc9821_shadoww_states`; a UND row other
   than E8/EE moves the window -> the 043F hold-off is narrower than 'all Ex'; ALT/ALX 10/12/18
   differing from 00/02 -> change `next_bank_043d`. NEITHER on a row means a third behaviour:
   record it and model it from the signature. Software affected: none known (firmware bank
   switching only, `BANK6@0x5302-0x532A` per `tb_pc9821_shadoww_states`); the ITF and the BIOS
   top are otherwise reached through the captured orders.

**(b) OPNAX /J: OPNA register 0x0E (the pad) against 0x0F bit 6 (INSL).** Now:
`src/opna/pc9821_opna.sv` answers register 0x0E as `{2'b11, ssg_insl ? 6'h3F : joystick}`
(`ssg_insl` is 0x0F bit 6; power-up 1; the six lines come from `pc9821_gameport.sv`
`switch_lines`, active low, button 1 = bit 4), so the pad shows while bit 6 is clear (80 and 00)
and FF for C0 and 40. This follows NP2kai `sound/fmboard.c:55-71` `fmboard_getjoy`
(`if (!(opna->s.reg[15] & 0x40))`, joymng only then) and `tb_pc9821_opna_insl` (asserts
80/C0/40/FF, deliberately not 00). MAME `bus/pc98_cbus/pc9801_86.cpp:90` reads the pad only when
`(m_joy_sel & 0xc0) == 0x80`, so 00 differs. The Xe10 holds only the no-pad idle:
`docs/probes/JOY.TXT` `after 188<-0F,188<-0E: FF` and `XE10T-XE10-OPNA2.TXT` `r0e=FF r0f=FF`; no
capture holds a pad. Test: `OPNAX /J > OPNAXJ.TXT` (`tools/hwprobe/opnax/opnax.s` `sec_joy`;
PCMKIT `RUN` step 6 or `RUNJ`): joystick pad in port 1; first prompt, everything released
(SPACE); second, pad button A held (SPACE); Esc skips. It writes 0x07 bit 7, then for 0x0F = 80,
C0, 00, 40 reads 0x0E twice after each and restores 0x0F/0x07; rows
`JOY hold=NN r0f<-VV r0e=XX YY`. Run on the core with the same binary and a pad (or the
keyboard-mapped pad), then the Xe10; `python3 tools/hwprobe/opnax/opnax_decode.py <capture>`.
Expected with button 1 held: the core/NP2kai EF for 80 and 00, FF for C0 and 40; MAME EF for 80
only; released: FF for all. Outcomes: 00 reads EF -> matches, recorded; 00 reads FF -> INSL
gates on bits 7:6 = 10 as MAME: change `pc9821_opna.sv` to `ssg_insl` = (0x0F[7:6] != 2'b10) and
fix `tb_pc9821_opna_insl` (assert 00); 80 reads FF with a button held -> the pad is not wired to
this register (then check `pc9821_gameport.sv` `switch_lines` and the 0x1485 route) and the
bench's premise changes. Affected: software that reads the pad through the OPNA (the PC-98
joystick port games); none known to hit INSL = 00.

SHBANK needs two fixes before the run (`tools/hwprobe/shbank/shbank.s`): no row first puts the
0x043F bank latch in a known state, so a row that writes only 0x043D inherits the previous row's
bank (REF 00 runs straight after REF EE), and the decoder still takes REF 00 as the ITF
reference; and its restore writes back the strap read of 0x043F/0x053D (C4) as if it were the
latch, a command byte whose effect on the Xe10 is uncaptured (plausible). Each row starts from a
known select (043D=00, 043F=E8), and the restore goes through 043D plus a known select.
SHBANK now starts every row from 053D=1F, 043D=00, 043F=E8; its first capture (core, then Xe10)
is still owed.
**Done when:** SHBANK and OPNAX /J are captured on the Xe10 and on the core with the same
binary, the captures are committed under `docs/probes/` (`XAUTO2-XE10-*` style names) and
`docs/probes/core/`, and each answer is either in the RTL with a fail-first bench (SHBANK rows
added to `tb_pc9821_shadoww_states` with expected values from the Xe10 rows; the 0x0E rows added
to `tb_pc9821_opna_insl`, expected values from the Xe10 capture, not from MAME or the RTL) or
recorded where it already matches (a line in `tb_pc9821_shadoww_states`'s and
`tb_pc9821_opna_insl`'s WHAT THIS PROVES citing the capture).
