# Comments that state one rule differently.

- Status: **WORK**
- Theme: reverification

Four places disagree with the current
rule or with a capture already in `docs/probes/`: (a)
`src/pc9821/video/pc9821_crtc.sv:1245` `anareg[16*3 + palnum*4 + c]` ends "MAME reads 0 there
(pc9821_a0_r `256 color mode [xx] R`); not measured on the machine." It is measured:
`docs/probes/PEGCRD-XE10.TXT:13-18` holds six 256-colour rows that read back the full bytes
written (`256 ENTRY=01 WROTE_R=12 G=34 B=56 READ_R=12 G=34 B=56`; ENTRY=02 FF/00/7F reads
FF/00/7F; entries 5A and A5 do not alias), as NP2kai
`anareg[16*3 + palnum*4 + c]` (io/gdc.c:922-954) does and MAME (pc9821.cpp:194) does not; the
comment cites PEGCRD-XE10.TXT:13-18 instead. The rows were taken with `6A=00` and
`9A0_08=01 9A0_0A=01` (the extended-video index/data query), the 16-colour rows (:3-8) beside
them read back the low nibble only. (b) `tb_pc9821_readback_gdc`: the comment at
tests/pc9821/tb_pc9821_readback_gdc.sv:394-396 `for these ports in 256-colour mode` ("the
RECORDED DIVERGENCE, capture-pending; the hierarchy default is NP2kai") and the manifest claim
in `tools/gen/gen_bench_sources.py` (the TB_PC9821_READBACK_GDC entry, "MAME returns 0 in 256-colour
mode - the recorded divergence, capture-pending") become "measured on the machine,
PEGCRD-XE10.TXT:13-18; MAME diverges". The 256-colour section (:390-433, today writing
AB/F1/E2/D3, 15/55, 05/66 and asserting the NP2kai model) additionally writes the capture's six
rows (index 00, 01, 02, 0B, 5A, A5; R at 0xAC, G at 0xAA, B at 0xAE) and asserts each read-back
equals the written triple; expected values are the capture's, not the RTL's. Keep the claim on
one line in the generator and regenerate (`gen_bench_sources.py`). (c)
`src/pc9821/core/pc9821_iobus.sv:801-803` `0x006C: bits 7-4 latch and read back` (`border_6c`,
also :1577 `border_6c <= 4'h0; // 00 as found`) cites only kit 1
(`docs/probes/KIT1-XE10-CFGWR.TXT:8-9`: 70 -> 70, 5A -> 50). Kit 2,
`docs/probes/KIT2-XE10-P6C.TXT:4-10`, adds 80 -> 80, F0 -> F0, FF -> F0, 70 -> 70 and restored
00 -> 00 (as found 00): the same bits 7-4 latch (the RTL already does this:
`pc9821_iobus.sv:1849` `border_6c  <= lane_wdata[7:4]`,
`:1437` `lane_rdata = {border_6c, 4'h0}`), so the comment adds that cite. Nothing on the core
consumes the latch and no border effect was seen on the machine; the comment says so.
`tb_pc9821_readback_sysports` (:180-184 write only 70 and 5A) adds writes of 80 (reads 80) and
FF (reads F0) with the capture as the source in the check names. (d)
`src/pc9821/video/pc9821_crtc.sv:1354` `// 0x64 is unobserved:` says the read is unobserved, but
the read of 0x64 is measured (`docs/probes/RDBACK.TXT:78` `0064=1F`), the value the next line
returns; the comment cites the capture. **Done when:** the four places state the above; the bench change in (b) and (c) is proved able to fail (`tools/testing/mutate_bench.py`
on the 256-colour read-back, e.g. a mutant that masks the 256-colour read to the low nibble, or
the 6C latch to bit 7 only, is killed), and these are comment/bench-only so
`python3 tools/bench.py tb_pc9821_readback_gdc`, `tb_pc9821_readback_sysports`, `check_lint.py`,
`check_tests.py` and `gen_bench_sources.py --check` pass with RTL token-identical.
