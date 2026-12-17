# GDC CSRW: byte 2 bit 3 is both the WG flag and EAD bit 19.

- Status: **CAPTURE-PENDING**
- Theme: video

The draw
address takes bit 19 from CSRW byte 2 bit 3
(`pc9821_gdc2.sv:596` `d_waddr      <= {pend_csrw2, pend_csrw1, pend_csrw0};`), the bit that
also selects WG (`pc9821_gdc2.sv:560` `pend_wg    <= gdc2_csrw[2][3];`), and every WRITE and
figure writes the walked address back into it
(`pc9821_gdc2.sv:677` `gdc2_csrw[2][3:0] <= adv_waddr_w[19:16];`, again at
`pc9821_gdc2.sv:760` `gdc2_csrw[2][3:0] <= adv_waddr_w[19:16];`). A walk that
carries or borrows across EAD bit 19 therefore changes WG for the next WDAT: under WG = 1 a walk
up the screen from EAD 0 clears the bit, and the next WDAT draws the code0 fill instead of its
parameter words. The only capture is a carry with WG = 0 that reads back with bit 3 set
(`docs/probes/XAUTO2-XE10-GDCRUN.TXT:241` `X GDCRUN EAD7FFFE_D2 st=44 to=0 csrr=02 00 F8 FF FF`);
NP2kai keeps CSRW byte 2 & 3 only (io/gdc.c). Affected: software whose walk crosses EAD bit 19
(a cursor at or past 0x7FFFF, or a borrow below 0); none known. **Xe10 test:** XE10L `/GDCRUN`
rows (`tools/hwprobe/xe10t/sec_gdcrun.inc`): CSRW 08 00 00 (WG = 1, EAD 0), a one-dot FIGD up
the screen (dir 2), CSRR, then a WDAT whose parameter word differs from the code0 fill, read
back from VRAM; and the same from EAD 7FFFF with WG = 0 walking down. The same binary on the
core first.
The existing `/GDCRUN` EAD rows cannot show a write into plane E or a negative at the G corner:
the section runs in 8-colour mode (plane E reads FFFF after the zero fill, so E000 is unmapped),
and walks that the GDCADDR rows place at G words 3FFE/3FFF read 0000 there. The new rows run in
16-colour mode (0x6A as `sec_pegc` sets it) with a control WDAT at EAD 0FFFE that proves the
corner read-back before a negative is trusted.
Use `/GDCRUN`'s EADCTL_0FFFE and the 16-colour EAD rows, not the old corner dumps.
**Done when:** the rows are committed and WG and EAD bit 19 follow them (WG held
in its own register if the chip keeps them apart), with fail-first `tb_pc9821_gdc2_write` rows
whose expected words and CSRR bytes are the capture's.
