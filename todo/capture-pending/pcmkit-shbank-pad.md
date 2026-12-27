# The PCMKIT capture run on the Xe10: SHBANK and the pad.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Two steps of the kit (`tools/hwprobe/pcm86ovf/mkpcmkit.py`, RUN.BAT steps 5 and 6) have run on neither
machine.

**(a) SHBANK: what 0xF8000-0xFFFFF shows after 0x043D/0x043F write orders.** The core keeps one register,
written by both ports. It fits every captured order (`docs/probes/SHADOWW.TXT`, st01-st08;
`tb_pc9821_shadoww_states`), but these are guesses:

- `AFT x` (043D=02, 043F=Ex, 043D=00; x = 0, 2, 6, 8, E) and `RE0` (043D=00, 043F=EE, 043D=00): the core shows
  the ITF; a machine with two latches would show bank x, or 7. Bank 8 has the ITF's signature and cannot tell
  them apart.
- `UND x` (043D=02, 043F=x): the core shows the BIOS top; qemu-pc98 would move the window.
- `ALT`, `ALU`, `ALX` (043D = 10, 12, 18): the core takes 10 and 18 as 00 and 12 as 02, from qemu; no capture
  has any of them.

Run `SHBANK > SHBANK.TXT`, core first, then a power cycle, and `shbank_decode.py <core> <xe10>`. Each row now
starts from 053D=1F, 043D=00, 043F=E8. The verdict `core-fix` on every row confirms the model; `NEITHER` is a
third behaviour to model from its signature. Affected: firmware only.

**(b) OPNAX `/J`: the pad on OPNA register 0x0E.** The core shows the pad while 0x0F bit 6 is clear (80 and
00) and FF for C0 and 40, after NP2kai (`sound/fmboard.c:55-71`). MAME shows it only for 80
(`pc9801_86.cpp:90`). The Xe10 has been read only without a pad (FF). Affected: games that read the pad
through the OPNA; none known to use 00.

Run `OPNAX /J > OPNAXJ.TXT` with a pad in port 1, first released, then with button A held. With it held,
NP2kai and the core read EF for 80 and 00. FF for 00 means MAME's rule. FF for 80 means the pad is not wired
to this register.

**Done when:** both programs are captured on the core and the Xe10, and the rows are in
`tb_pc9821_shadoww_states` and `tb_pc9821_opna_insl`, failing first where the core differs.
