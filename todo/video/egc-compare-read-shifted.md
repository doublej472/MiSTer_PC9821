# Under ope 29F0 the core's CPU word load returns a compare mask; the Xe10 returns shifted plane data.

- Status: **CAPTURE-PENDING**
- Theme: video

The row file `tools/xe10/rows/shra3.py` prints the word each `movsw` loads through the EGC with 0x04A2 00FF,
ope 29F0 and the shift of each row. Row C8 is steps 039-050 of `docs/probes/LNX-XE10-SHRA3.TXT:42-53`, with source
bytes 00 01 02 ... on plane 0 at 0x0E00:

| | first four loads |
|---|---|
| Xe10 | 00C3 0201 0403 0805 |
| core (`tb_pc9821_xe10_lnx_core`, the same steps) | 3E3F 3C3D 3A3B 3637 |

The Xe10's words are plane 0's source bytes one byte on; the core's are the compare mask of the four planes
against FG 0. The bytes stored afterwards agree on every plane (`tb_pc9821_egc_regs` section J), so only the
loaded word differs. The same holds for rows A8, A5, AS8 and E8. The bench runs these loads without checking them.

The EGC conformance rows (`docs/probes/LNX-XE10-CONF_EGC.TXT`) do not settle it: their 143 compare loads are
`peekw` under ope 2000 with shift 0, and all of them agree with the core.

**EGCRD** (`docs/probes/LNX-XE10-EGCRD.TXT`; source bytes p*0x40 + i, FG written 0000 under 4A2 = 00FF, length
2F, four word loads from 0x0E00 per case):

- **Bit 13 set: 0808 for every load** under ope 2000, 29F0, 2900, 2100, 2800 and 2AF0, with shift 00, 08, 80 and
  1000 and read plane 0 or 1; the core returns the compare mask against FG 0 (3E3F 3C3D 3A3B 3839). Bits 3, 4 and 5
  of every source byte here are 0 on all four planes, so no single reference colour gives 08: the reference is per
  dot. MAME compares with the pattern register when 4A2 bits 14:13 are 00 (`pc9801_v.cpp:878` `egc_color_pat(0)`);
  the gate rows show a 0x4A6 write under selector 00 is dropped, so FG here is whatever was last written under
  selector 10. The conformance compare rows, which write FG under selector 10 and compare under 00, follow FG
  (`RD22_PATSEL`). Which reference applies, and why SHRA3's loads under the same ope 29F0 and 4A2 return data, is
  open.
- **Bit 13 clear** (09F0, 0100, 0000, shift 80): plane 0 or 1's bytes one byte on, as the core, but the shifter keeps
  feeding past the length: the fourth load is 0605 (core 0405) and the next case's first byte is 07, the last byte
  the previous case loaded (core 05).

**Next Xe10 rows:** the same loads with the pattern register loaded first (ope 1200 store from a known word) and FG
written under selector 10, each under 4A2 bits 14:13 = 00, 01, 10 and 11; and SHRA3's C8 row with its 4A2 and FG
writes printed before the loads.

**Done when:** the core returns the Xe10's words, with the rule for the compare reference and for feeding past the
length, and `tools/xe10/xe10core.py` checks the `movsw` loads in its self-test.
