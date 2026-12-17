# GRCG TCR read: the compare under 0x7C = C0 and the single-plane operands.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The Xe10 rows of `docs/probes/XAUTO2-XE10-GDCM.TXT:39-46` (`XE10L /GDCM`,
`tools/hwprobe/xe10t/sec_gdcm.inc` `gm_tcr`: B,R,G = F0,CC,AA, tiles F1,CE,AE,9E, the E operand
00) are asserted by `tb_pc9821_grcg_ops` section `xe10_tcr` (m=80/81/85/8E/B0/F0/30), and the
core follows the m=F0 row: `pc9821_grcg.sv`
`assign tcr_gate    = mode[7] & (~mode[6] | mode[5] | mode[4]);` compares under bits 7:6 = 11
only with bit 5 or 4 set, and keeps NP2kai's plain read for 0xC0 itself (`vacctbl`,
`i386c/cpumem.c:495`). Open: no capture has m=C0 (RMW with bits 5:4 clear), 0x40 (bit 6 alone),
or bits 5 and 4 apart (the bench cannot tell `mode[5]` from `mode[4]`), and the single-plane
rows 8D/8B/87 that would give each plane's compare operand directly (81/85 fit only with the E
operand 00, which no plain read shows: the `TWR` `p3=FF` row reads 0xE000 in the digital mode).
No title is known to read in RMW mode (TH01 compares under 0x80:
`th01/hardware/graph.cpp:200`, `th01/main/boss/b20m.cpp:1210`). **Test (Xe10):** extend
`gm_tcrm` in `tools/hwprobe/xe10t/sec_gdcm.inc` and re-run `XE10L /GDCM` (same dump, tile and
read code): add 0xC0, 0xC1, 0xCE, 0xD0, 0xE0, 0x40 and 0x8D, 0x8B, 0x87 beside 0x8E, and dump E
with GRCG off at 0xE000 in the 16-colour mode before the rows. Record `b`, `w`, `d`. m=C0 = `60`:
the machine compares whenever bit 7 is set, so `tcr_gate = mode[7]`, NP2kai's 0xC0 read path is
wrong for the Xe10 and the RMW-mode write path stays; m=C0 = `F0` (plain): bits 5:4 gate the
compare, D0/E0 say which; 0x40 = `F0`: bit 7 alone gates. **Done when:** the extended capture is
committed under `docs/probes/` (README row names the TCR rows), `xe10_tcr` gains its rows, the
`tcr_gate` rule follows them with a bench that fails before the change, and
`pc9821_grcg_ref.sv`'s measured-override note names the rule.

**XUNI result** (`docs/probes/XUNI-XE10-decode.txt`). The TCR/TWR/A8 rows repeat the earlier capture and match the core (`docs/probes/XUNI-XE10-GDCM.TXT`); the 0x7C = C0/D0/E0/40 extension did not run.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The NEC PC-9800 Technical Data Book HARDWARE (1993) GRCG mode-register table says: bit 7 enables GRCG;

A public source disagrees with the capture here; the capture stands, and this item's test re-measures the row.
