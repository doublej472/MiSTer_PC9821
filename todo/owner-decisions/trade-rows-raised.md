# Trade rows still Raised: a disposition for each.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

24 rows of
`docs/dev/trade-candidates.md` sit at Raised (open) with no recorded disposition: T10, T16, T19, T20,
T25, T26, T33, T34, T39, T42, T55, T56, T59, T61, T63, T68, T73, T76, T80, T83, T90, T98, T101
and T104. They are revisited after the current release. Three
carry a
measured case the disposition settles. T83 holds the z486 next-line prefetch behind a store with
both a displacement and an immediate: on the Xe10 self-modifying code through the end of the 16-byte
line after the one holding the store's last byte (line offset 0x1F or 0x2F; at most 30 bytes
past the store) runs the old bytes (`docs/probes/KIT1-XE10-SM.TXT`, `KIT2-XE10-SM2.TXT`; Intel486 PRM
timing footnote 22), with unexplained exceptions where a 16-bit field straddles a line boundary,
while the core is stale only through the store's own line in every form
(`docs/probes/core/KIT2-CORE-KIT-SM2.TXT`, `KIT2-CORE-SM2-CPU33.TXT`, both on a CPU the six-stage
core replaced, so the core side is re-captured first); it is a fork change first.
T90 is the SDRAM same-row write follow-on (tag `archive/sd-impl`): its route is the
`CHAIN_KEY_REG=1` variant after a 6-seed per-side sweep, and either variant moves the
real-controller pins (boot 1706068, Dhrystone 235211). T101 paces the EGC read at the Xe10's
677 ns (`docs/probes/EGCP.TXT`); its core side is `todo/capture-pending/xe10t-core-run.md`'s `/EGC` run.
Before a disposition, each row's measured basis is re-checked against the probe review's
findings on the captures it quotes: T10, T20 and T85 quote IDELAT, which has no core run, whose
143.2 us is the guest's IDE word loop alone (no floppy sector, no inter-block gap), whose
cold/warm medians hide a bimodal command-to-DRQ (about 77 us or about 1 ms, not following the
warm flag), and whose T85 "at least 76 us" includes about 7 us of the probe's own bracket; T41
and T101 rest on EGCP read+write rows, and an EGC read fetches all four planes whatever 0x4A0
says, so they cannot show a plane-count dependence; T68 quotes GRCGPACE nets made by subtracting
a shell from posted stores, with no 16-bit control and no committed capture; T83 rests on
SELFMOD, whose "fresh" R1 runs from lines the previous case left in the L1, so R1 against R2 is
not cold against warm; T99's OPNAX row counts the 20 ms idle tail with the transfer (its BRDY
storm is the idle unit's BRDY returning, and the decoder labels the Xe10's own capture with a
core-side cause), and the bench models the IRR read two I/O accesses after the closing write
where the probe makes four; T103 cites a GDCFIG core dump from an older draw path (`todo/video/gdc-draw-replay.md`) and
a DRAWING wait that is not an end-of-draw wait (`todo/video/gdc-figure-start.md`); the PEGCRD index-width verdict reads
back each row right after its own write, so it cannot show the 256-entry index.
**Done when:** each
Raised row has a one-line disposition (Taken, Refused, or Raised with the condition that reopens
it). A taken T83 is in the fork and reproduces the SELFMOD tables (the disp+imm clock at least),
or the owner accepts the difference. A taken T90 costs no clk_sys margin on a 6-seed sweep per
side and no `pll_hdmi` loss, keeps the SDRAM benches and `tb_pc9821_sdram_chain` green, and moves
the real-controller pins (`docs/dev/dhrystone-numbers.md`, `docs/dev/testing.md`) with the change's
attribution. A taken T101 is a class-table row from `EGCP.TXT`'s 677 ns with a fail-first bench.
T33/T34 waited on a PEGC store-rate capture, which exists: XE10W `/MISAL2`'s PKW, PKD and PKR
rows (word, dword and read, aligned, odd and across a line, in the visible and blank windows;
`docs/probes/XE10W-XE10-MIS2RUN1.TXT`); the 24 kHz rate's two states are `todo/video/gvram-store-period.md`, so the two
rows' disposition is judged against the higher state's rate.
