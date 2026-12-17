# XAUTO probe rows that need a new or split step before the core can be judged.

- Status: **NEEDS RE-VERIFICATION**
- Theme: probe-corrections

Each row below is a probe or run problem, not yet a core divergence. The
reference is the second automated Xe10 run's CG3, GVST, IDE640 and IDEKI captures
(`docs/probes/XAUTO2-XE10-CG3A-USERCG.TXT`, `-CG3B-USERCG.TXT`, `XAUTO2-XE10-GVST.TXT`,
`-GVSTS.TXT`, `-GVSTS2.TXT`, `XAUTO2-XE10-IDE640.TXT`, `XAUTO2-XE10-IDEKI.TXT`) and, for
IDEKI, the core's `docs/probes/core/XUNI-CORE-6fe99a325s10-IDEKI.TXT`. Everything runs from
`tools/hwprobe/xe10auto/mkauto.py` (steps `CG3A`, `CG3B`, `GVST`, `GVSTS`, the IDE640 step,
`IDEKI`).

(a) **CGREP 0041 00** (the 4 KiB ANK window against its first 32 bytes). Machine:
`CGREP 0041 00 diff=02C0 first=0027` (704 mismatching bytes, first at block 1 offset 7),
identical in `docs/probes/XAUTO2-XE10-CG3A-USERCG.TXT:535`, `-CG3B-USERCG.TXT:535` and
`docs/probes/XE10CG3-XE10-CG-USERCG.TXT:535`, so it is repeatable, not noise. The record code
(`CGREP 2056 00`, `:530`) and a JIS code (`CGREP 2110 00`, `:533`) mirror exactly (`diff=0000`).
Core: `diff=0000` (`docs/probes/core/XE10CG3-CORE-xt-3409ab24-s3-XE10-CG-USERCG.TXT:535`); the RTL
repeats a 32-byte view for every code
(`src/pc9821/core/pc9821_window_responder.sv:4` `32-byte repeat`,
`src/pc9821/video/pc9821_cg.sv:182` `cg_win_ram_addr = {cg_code[14:8], cg_code[0], cg_lr, win_row}`;
the 32-byte view is qemu's and NP2kai's `mem/memtram.c:23-29`, and `docs/probes/VRAM.TXT` only
covers `A4000..A400F`). The probe (`tools/hwprobe/xe10cfg/xe10cfg_ext.inc` `cg_mode`, the
`cgrep` table at `:1884` `.byte 0x00, 0x41, 0x00`: A1=0x00, A3=0x41) keeps only block 0 raw
(`CGW 0041 00` is the 'A' glyph, odd bytes `00 00 00 08 14 22 41 41 41 41 7F 41 41 41 00 00`,
even bytes FF), so the capture cannot say which bytes differ. Hypothesis, not a fact: for a
one-byte code the window bits above bit 4 select neighbouring ANK codes. It fits "first at
offset 7" (ANK rows 0-2 are blank, so the first difference is row 3 of block 1), but it does NOT
reproduce 704 (a scratch check against NP2kai's generic ANK font, block k = code 0x41+k, gives
1422 mismatches over the 128 blocks and the same first offset), so the rule is open. **Xe10
test:** extend `xe10cfg` `/CG` (or add `/CGWIN`) with a raw dump of all 4096 window bytes for
codes 0x0041 and 0x0042 (A1=00, A3=41/42, A5=00), as `CGWIN aaaa hh blk=nnn <64 hex>` lines
(about 8 KiB hex per code; `xe10cfg_decode.py` reads the `CGREP` family at
`:50` `m = re.match(r'CGREP ([0-9A-F]{4}) ([0-9A-F]{2})`, add the new line there), plus one
control (`2110`, expected all blocks equal). Run on both CG3 boots. Interpretations: block k
equals the glyph of another code = an address rule (which window bits select the code) to apply
in `pc9821_window_responder.sv`/`pc9821_cg.sv`; blocks equal but 22 x 32 bytes differ in the
even page = a page rule; differing between the two boots = instability like rows 0x5D-0x5F
(`docs/dev/cg.md`, "Rows past FONT.ROM's grid"), leave it. **Done when:** the raw dump is committed,
the rule is written in `docs/dev/cg.md`, and a bench (`tests/pc9821/tb_pc9821_cg_read_path.sv` or
`tb_pc9821_cg_ten_low.sv`) reads the 4 KiB window of code 0x0041 with a tagged font and asserts
the capture's blocks and diff count; it fails before the RTL change. If no ANK software reads
past byte 0x1F of the window (none known), record the capture in `docs/dev/cg.md` and drop the row
instead.

(b) **PPRS** (the EGC pattern register after NP2kai's reset values). The probe's `PPRS` row is
`GPL8` (ope 1200 and a word store at 0x0F08 loads the pattern, 0809/4849/8889 in planes 0-2)
then
`gs_prs` (`tools/hwprobe/xe10t/sec_gvst.inc:115` `gs_prs: .word 0x4A0, 0xFFF0, 0x4A2, 0x0000,`:
0x4A0=FFF0, 0x4A2=0000, 0x4A8=FFFF, 0x4A2=00FF, 0x4A4=0000, 0x4A6=0000, 0x4AA=0000, 0x4AC=0000,
0x4AE=000F) then the dump (`gs_pd`, `:123` `gs_pd: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF,`).
Register map (NP2kai `io/egc.c:140-190`): 0x4A0 access, 0x4A2 fgbg, 0x4A4 ope, 0x4A6 FG, 0x4A8
mask, 0x4AA BG, 0x4AC shift, 0x4AE length. Machine (`docs/probes/XAUTO2-XE10-GVST.TXT:49`
`X GVST PAT cfg=PPRS p0=000102030000`, the same line in `-GVSTS.TXT` and `-GVSTS2.TXT`): plane 0
reads 0000, planes 1 and 2 keep their pattern (4849, 8889); the run does not separate which write
clears it. Core: all three keep
(`src/pc9821/core/pc9821_egc.sv:699` `{pat_r3, pat_r2, pat_r1, pat_r0} <= {patreg_new,` is the
only writer of the pattern registers besides the reset at
`:631` `pat_r0 <= 16'h0000; pat_r1 <= 16'h0000; pat_r2`: `{pat_r3..pat_r0} <= {patreg_new,...}`
when a latch fires; no register write clears it). NP2kai agrees with the core: only
`egc_reset` (`io/egc.c:118-130`, `ZeroMemory`) and the latches
(`mem/memegc.c:1218`, `:1306`, `:1338`) change `patreg`. Which of the writes clears plane 0 is
unknown. The probe does not reset FG/BG between rows (`sec_gvst.inc:630` "No register reset";
GPL8 writes neither), so FG/BG at the PPRS row are what the earlier rows left
(PFG0/PBG0/PFG1/PBG1/PFG2 write nonzero values); PPRS's FG=0 and BG=0 writes therefore change
them. Plane 0 only touched is consistent with FG bit 0 / BG bit 0, but that is a guess. **Xe10
test:** add `gs_ptab` rows (`sec_gvst.inc:264` `GSP "PPRS", gs_q_prs` area; each row `GPL8`, one
write set, `GDUMP`; decoder verdicts at `xe10t_decode.py:2572` `"PPRS": ("site+8",`), run via
`XE10L /GVST` (step `GVST`), with FG and BG set to a known nonzero value (FG 0009, BG 0006) in a
setup step before each so the write is a change: `PPRS_FB` (0x4A2=0000, 0x4A8=FFFF, 0x4A2=00FF
only), `PPRS_OPE` (0x4A4=0000 only), `PPRS_FG0` (0x4A6=0000 under ope 1200), `PPRS_BG0`
(0x4AA=0000 under ope 1200), `PPRS_OFG0`/`PPRS_OBG0` (0x4A4=0000 first, then FG or BG 0000),
`PPRS_SFT` (0x4AC=0000 and 0x4AE=000F). Read plane 0 against AF1 (the as-found), as the existing
rows do. Results: exactly one row clears plane 0 = that write (and FG/BG value) is the rule;
none clears = the dump program's own writes after PPRS matter, re-run with the dump's
0x4A4/0x4A2 order varied; several clear = the same family (FG/BG), take the common one. **Done
when:** the clearing write is known, committed to `docs/probes/`, and a bench
(`tests/pc9821/tb_pc9821_egc_mask_pattern.sv` or the conformance bench) loads the pattern,
performs that write, dumps, and expects the capture's planes; it fails before the
`pc9821_egc.sv` change.

(c) **The IDE data port with no transfer.** IDE640 (`tools/hwprobe/ide640/ide640.s`, `one` at
its end) reads 0x0640, 0x0641 (twice), 0x064E and 0x064C per bank and device after writing
0x064C (A0 or B0) immediately before the read. Machine (`docs/probes/XAUTO2-XE10-IDE640.TXT:2-7`):
0x0640 = 06 on bank 0 for every device, A0 on bank 1 (0E with the slave, `:7`); 0x0641 reads FF
on every row, device 1 included (`:7` `IDE bank=01 dh=B0 r640=0E r641=FF FF`), and the core
matches it (`pc9821_ata.sv:450` `16'h0641: io_dout = slave_sel ? 8'hFF :`,
`tb_pc9821_ata_regs`); bank 1's device-1 row is followed whole (`pc9821_atapi.sv`, `tb_pc9821_atapi` C1,
`todo/storage/ide-absent-readback.md`). Core (0x0640, bank 0 and bank 1's device 0): 00
(`src/pc9821/storage/pc9821_ata.sv:449` `16'h0640: io_dout = (status_reg[3] &&`,
`16'h0640: io_dout = (status_reg[3] && data_dir_in) ? pio_word[7:0] : 8'h00;`, with its comment
`0x0640 reads changing bytes (06, 50, 51), not reproduced`). Committed 0x0640 values elsewhere
do not agree with one rule: bank 0 idle 06
(`docs/probes/KIT1-XE10-IDEPROBE.TXT:8`, `XE10T-XE10-AUDIT.TXT:135` `W0640 b0=06 b1=FF`,
`docs/probes/MEMSW-XE10-MEMSW0.TXT:128`), live bank 50
(`KIT1-XE10-IDEPROBE.TXT:21`, `0640=50 ... 064C=A0`) but 06 on the live bank in
`docs/probes/IDE.TXT:21`, and 0E with no interface (`docs/probes/PROBE.TXT:27`). So "A0 is the
last 064C write" holds for the IDE640 row only; the residue theory does not cover 06 versus 50
on the same bank. **Xe10 test:** extend IDE640 with rows that write a distinct byte to a
different register just before the 0x0640 read, on bank 1 device 0 with BSY/DRQ clear: 0x0646 <-
5A, 0x0644 <- 3C, 0x064C <- A0 then an `out 0x5F` only (no task-file write), a read of 0x064E
(status 50) immediately before, a read of 0x0642 (error) immediately before; and on bank 0.
Record 0x0640 and 0x0641 for each. Results: 0x0640 follows the last written byte = bus residue
(write-side latch), model only if a title reads it (none known); follows the last read = a read
latch; constant per bank = a fixed pull-up/strap, set the constants from the committed capture;
06/50 depends on the state = leave unmodelled and extend the comment at
`pc9821_ata.sv:444` `With BSY and DRQ clear, 0x0641 reads 0xFF on the` with the captured values.
**Done when:** the IDE640 run is committed with the new rows, and either a bench
(`tests/pc9821/tb_pc9821_ata_regs.sv`) asserts the rule with expected values from that capture,
or `pc9821_ata.sv:444` `With BSY and DRQ clear, 0x0641 reads 0xFF on the` and
`docs/user/troubleshooting.md` state the unmodelled values and why.

(d) **IDEKI warm READ SECTORS** (RD_0M/0I/0S at t=1, 2): measured, one citation left. A sample is
IRR bit 1, 0x0433 bits 0-1 and the alternate status, read in that order. The machine goes from 0xD0
straight to DRQ with 0x0433 bit 0 set in the same sample, never 0x58 without it
(`docs/probes/XAUTO2-XE10-IDEKI.TXT:43-44, 47-48, 51-52`, `docs/probes/XUNI-XE10-IDEKI.TXT`). The
core does the same: `0D0@1,358@2` (RD_0M), `0D0@1,258@4` (RD_0I), `0D0@1,358@2,058@4` (RD_0S), in
`docs/probes/core/XUNI-CORE-6fe99a325s10-IDEKI.TXT:42-52`; the earlier run that showed 058 first
(`docs/probes/core/XAUTO2-CORE-IDEKI-fbd1d1a7-s10.TXT`) predates the status fix 5549c399d.
**Done when:** `tb_pc9821_ata_ideki.sv` cites the new capture at its RD_0M/RD_0S rows.

(e) **IDEK data checks on a blank sector.** The `/IDEK` C5 GEOM rows and the SHAPE rows
of the committed captures checked the data with a 16-bit word sum of LBA 1000, which reads all
zero on the boot CF (every GEOM row `ck=0000 ck_ref=0000`,
`docs/probes/XAUTO-XE10-IDEK.TXT:105-108`, and WVERIFY alike), so
the CHS-against-LBA verdict passes for any other blank sector and a word sum misses a wrong
byte order or a shifted read. `/IDEK` also never prints the bank it ran on (its `nk_findbank`
comment says bank 01; `/IDEKI` found the CF on bank 00, `todo/capture-pending/ide-second-disk.md`).
The probe is fixed
(`tools/hwprobe/xe10t/sec_idek.inc` `nk_findref`: the first non-blank sector from LBA 1000 on
is the reference, printed as `I IDEK ref lba= ok= w0= w1= w255= ck=`, and `nk_sum` is a CRC-16;
the ID row prints `bank=`). **Xe10 test:** the rebuilt `/IDEK`, attended, core first.
**Done when:** the GEOM and SHAPE rows are
re-run on the core and the Xe10 with that reference and the `todo/storage/xe10n-idek.md` and
`todo/probe-corrections/xauto-split-steps.md` (c)/(d) claims
that rest on them cite the new rows.

Whole item **Done when:** each sub-row's Done-when is met or its row is dropped with the capture
quoted.
