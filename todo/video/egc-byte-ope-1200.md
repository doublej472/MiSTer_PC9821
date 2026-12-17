# EGC: what a byte store under ope 1200 writes.

- Status: **CAPTURE-PENDING**
- Theme: video

In ope_mode 10
(`ope` bits 12:11 = 10) with fgbg selector 00 the core's byte path writes the shifter output
(`pc9821_egc.sv` `byte_data_b`, `src_b`), where the word path writes the pattern register
(`patreg_data_b`). After XE10L `/GVST`'s PWB row (`tools/hwprobe/xe10t/sec_gvst.inc`
`gs_q_pwb`: the fill puts byte i of 0x0F00-0x0F0F of plane p at p*40h+i, PW8 loads the pattern
from 0x0F08, then `ope 1200` and a byte store of 3C at 0x0F0B) the machine leaves 0B at 0x0F0B
(`docs/probes/XAUTO2-XE10-GVST.TXT:31`) and the core leaves 0F. The pattern register itself
now loads the whole aligned word on a byte access, as the machine does (`tb_pc9821_egc_mask_pattern`
G1/G2; `docs/dev/trade-candidates.md` T102). The row reads the same whether the store writes the
pattern byte (0B) or writes nothing (0x0F0B already holds 0B), so it does not decide the fix.
NP2kai's byte path writes the shifter output as the core does (`mem/memegc.c` egc_opeb). Effect:
byte-wide EGC code storing under ope 1200 writes different data; word-access code (most games)
is unaffected. **Next:** a `/GVST` PAT row (PWD) on the Xe10 that stores a byte whose pattern
byte differs from the destination: load a pattern word of 0A0B from 0x0F0A, then byte-store at
0x0F05 (original 05) under ope 1200 and read back 0x0F05; 0B = pattern byte written, 05 =
suppressed, shifter data = as the core. In the same run, time back-to-back stores under ope 1200
(a byte at 0x0F0B and a word, XE10T `/EGC`'s EGCWP shape): no machine row prices a store that
reads VRAM, and the core's are 177.8 and 166.7 ns at 90 MHz (16 and 15 clk_sys,
`tb_pc9821_egc_xe10_pace`) against EGCWP's 149.5 ns for a plain store
(`docs/probes/XE10T-XE10.TXT:175`). **Done when:** the PWD row is captured and a fail-first case
in `tb_pc9821_egc_mask_pattern` asserts its result, with the byte path changed to match, and the
ope 1200 store times are a gated row of `tb_pc9821_egc_xe10_pace`.
