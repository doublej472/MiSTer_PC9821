# EGC: the BG write with the reserved selector 11.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The rest of the
selector-11 behaviour is measured and followed (`docs/probes/XAUTO2-XE10-GVST.TXT:65-66`, rows
`EGC G11` and `G11M`, the same in GVSTS, GVSTS2 and run 1's GVST; sequences
`tools/hwprobe/xe10t/sec_gvst.inc` `gs_xg3`, `gs_xgm`): a word store at ope 1000 under 11 writes
the FG colour (`pc9821_egc.sv` `patreg_data_b`, `tb_pc9821_egc_mask_pattern` H1, where NP2kai
writes the pattern register, `mem/memegc.c:1057-1065`); FG is taken and MASK dropped under 11,
as `src/pc9821/core/pc9821_iobus.sv` gates them
(`hit[HX_04A6]: if (egc_gate && (egc_fgbg[14:13] != 2'b00))`). Open: the BG pair 0x4AA/0x4AB,
which the core also takes under 11 (NP2kai writes FG and BG unconditionally, `io/egc.c:160-164`,
`:172-`). Also unmeasured and left as they are: a BYTE store under 11 (`byte_data_b`,
`byte_no_color` treats 11 as 00) and the ROP-source use of 11 (`pat_b` picks
`pb[1] ? bgc_b : fgc_b`, NP2kai `ope_nd` 0x6000 at `mem/memegc.c:789`). Affected software: none
known (selector 11 is reserved). **Xe10 test (BG write under 11):** add a `/GVST` EGC row `G11B`
to `tools/hwprobe/xe10t/sec_gvst.inc` (`gs_xtab`, a register list like `gs_xgm`) with the
sequence 0x4A0=FFF0, 0x4A2=0000, 0x4A8=FFFF, 0x4A2=20FF, 0x4AA=0006 (BG 6 taken under 01),
0x4A2=60FF, 0x4AA=0003 (the write under 11), 0x4A2=20FF, 0x4A4=1000, 0x4AC=0000, 0x4AE=000F,
then the word store at 0x0F04 as in G01, and read the planes back with the EGC off. BG 3 taken
means planes 0-1 read FFFF and plane 2 reads 0000; BG 6 kept (the write dropped) means planes
1-2 read FFFF and plane 0 reads 0000. The core's gate (BG taken under 11) matches the first; if
the machine gives the second, the BG pair needs the same term as MASK (taken only for 01 and
10). Run it through XAUTO (`tools/hwprobe/xe10auto/mkauto.py` GVST lines) on the Xe10 and the
core with the same binary. **Done when:** the G11B capture is committed and
`tb_pc9821_egc_regs` gets a row asserting its result, with the iobus gate changed only if the
machine dropped the BG write.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- emulator/driver source, https://raw.githubusercontent.com/joncampbell123/dosbox-x/master/src/hardware/vga_pc98_egc.cpp: No source describes selector 11. DOSBox-X's EGC source notes NP2kai's belief that the EGC ports disappear when EGC is off and warns that 0x4A0-0x4AF must be accessed as even-port WORDs or the system hangs;
