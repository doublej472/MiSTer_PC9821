# 2. Probe re-runs

Measurements whose first capture was invalid or incomplete. Probes are in `tools/hwprobe/`,
captures in `docs/probes/`.

13. **GDC light-pen (LPEN) read-back: master answers FF FF FF, slave's third byte is F0.**
    **VERIFIED (HW).** Machine: `docs/probes/RDBACK.TXT:171-173` (master `C0` pops `FF FF FF`, slave
    `C0` pops `00 00 F0`, slave status 04 -> 01 once armed) and
    `docs/probes/XAUTO2-XE10-GDCM.TXT:26-38` (`XE10L /GDCM`, `sec_gdcm.inc` `gm_lpen1`: LPEN at
    ARTIC phases 0, 0x133, 0x600, 0xC00, 0x1200 ticks after the VSYNC fall and after a CSRR drained
    the FIFO): slave `d=00 00 F0 FF` and master `d=FF FF FF FF` at every one of the six positions,
    so the answers are constants, not beam state or a stale latch (no pen is fitted, so the LAD
    value is 0). The slave's 0xF0 high nibble is the same shape as its CSRR high byte
    `F0|EAD[17:16]` (`GDCCURS.CSV` raw_curd `00-00-F0-..`; RDBACK.TXT:172 `28 40 F8 01 00`); MAME's
    `COMMAND_LPRD` queues `m_lad` low, mid, `m_lad >> 16` without the F0
    (`src/devices/video/upd7220.cpp:1561-1568`), NP2kai answers the never-written `para[29..31]` =
    00 00 00 (`io/gdc_cmd.tbl:214`, `io/gdc.c:327-337`, `gdc_reset` :1160), so neither reference
    matches the machine. Core now: `pc9821_gdc2.sv:438-443` `8'hC0: begin` loads
    `gdc2_snd[0..2] <= 8'h00` (third byte should be `{4'hF, 2'b00, LAD[17:16]}`, LAD = 0), and
    `pc9821_crtc.sv:545-547` `8'hC0: begin` arms `gdc_snd_cnt <= 3'd3` with `gdc_snd_head` returning
    8'h00 for `cur_k != 3'd4` (:352 `assign gdc_snd_head = (cur_k != 3'd4) ? 8'h00 :`), so the
    master pops `00 00 00`;
    `tb_pc9821_readback_gdc.sv:196-201` `LPEN 0xC0 queues para[29..31], 00 00 00 since` and
    :228-238 `The slave's LPEN answers its OWN para[29..31] -` assert exactly those zeros, i.e. they
    encode NP2kai, not the machine. What the master FF means (an unanswered command rather than a
    pen address) is not established; the master's CSRR also reads `74 03 00 FF FF` (GDCM.TXT:58)
    against the core's 00 in the last two bytes (item 128 covers CSRR). Affected software: none
    known (no PC-98 title needing a light pen is known; BIOS does not issue 0xC0). Low priority.
    **Done when:** `pc9821_crtc.sv` master 0xC0 pops FF FF FF (then FF when drained) and
    `pc9821_gdc2.sv` slave 0xC0 pops 00 00 F0 (then FF); `tb_pc9821_readback_gdc` `lpen_byte0..2`
    (master) are changed to expect 16'h00FF and `slave_lpen_byte2_slot31` to expect 16'h00F0, citing
    RDBACK.TXT:171,173 and GDCM.TXT:27-28 (the old tree FAILS them: it reads 00 and 00); the status
    check (slave 0xA0 bit 0 set after C0, RDBACK.TXT:173) stays. A core run of `XE10L /GDCM` with
    the same binary should then reproduce the six LPEN rows byte for byte. Optional capture: a light
    pen cannot be tested, so LAD[17:16] stays 0.

307. **XAUTO probe rows that need a new or split step before the core can be judged.** **NEEDS
    RE-VERIFICATION.** Each row below is a probe or run problem, not yet a core divergence. The
    xe10-auto-2 run is the reference. Committed: its CG3 and IDEKI captures
    (`docs/probes/XAUTO2-XE10-CG3A.TXT`, `-CG3B.TXT`, `XAUTO2-XE10-IDEKI.TXT`) and the core's IDEKI
    run `docs/probes/core/XAUTO2-CORE-IDEKI-fbd1d1a7-s10.TXT`. Not committed: its IDE640 and
    GVST/PPRS captures, so the (b) and (c) machine values below are the run's, not repo evidence;
    the first step of each is to commit them. Everything runs from
    `tools/hwprobe/xe10auto/mkauto.py` (steps `CG3A`, `CG3B`, `GVST`, `GVSTS`, the IDE640 step,
    `IDEKI`).

    (a) **CGREP 0041 00** (the 4 KiB ANK window against its first 32 bytes). Machine:
    `CGREP 0041 00 diff=02C0 first=0027` (704 mismatching bytes, first at block 1 offset 7),
    identical in `docs/probes/XAUTO2-XE10-CG3A.TXT:536`, `-CG3B.TXT:536` and
    `docs/probes/XE10CG3-XE10-CG.TXT:536`, so it is repeatable, not noise. The record code
    (`CGREP 2056 00`, `:530`) and a JIS code (`CGREP 2110 00`, `:533`) mirror exactly (`diff=0000`).
    Core: `diff=0000` (`docs/probes/core/XE10CG3-CORE-xt-3409ab24-s3-XE10-CG.TXT:536`); the RTL
    repeats a 32-byte view for every code
    (`src/pc9821/core/pc9821_window_responder.sv:4` `32-byte repeat`,
    `src/pc9821/video/pc9821_cg.sv:182` `cg_win_ram_addr = {cg_code[14:8], cg_code[0], cg_lr, win_row}`;
    the 32-byte view is qemu's and NP2kai's `mem/memtram.c:23-29`, and `docs/probes/VRAM.TXT` only
    covers `A4000..A400F`). The probe (`tools/hwprobe/xe10cfg/xe10cfg_ext.inc` `cg_mode`, the
    `cgrep` table at `:1775` `.byte 0x00, 0x41, 0x00`: A1=0x00, A3=0x41) keeps only block 0 raw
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
    (`docs/cg.md`, "Rows past FONT.ROM's grid"), leave it. **Done when:** the raw dump is committed,
    the rule is written in `docs/cg.md`, and a bench (`tests/pc9821/tb_pc9821_cg_read_path.sv` or
    `tb_pc9821_cg_ten_low.sv`) reads the 4 KiB window of code 0x0041 with a tagged font and asserts
    the capture's blocks and diff count; it fails before the RTL change. If no ANK software reads
    past byte 0x1F of the window (none known), record the capture in `docs/cg.md` and drop the row
    instead.

    (b) **PPRS** (the EGC pattern register after NP2kai's reset values). The probe's `PPRS` row is
    `GPL8` (ope 1200 and a word store at 0x0F08 loads the pattern, 0809/4849/8889 in planes 0-2)
    then
    `gs_prs` (`tools/hwprobe/xe10t/sec_gvst.inc:113` `gs_prs: .word 0x4A0, 0xFFF0, 0x4A2, 0x0000,`:
    0x4A0=FFF0, 0x4A2=0000, 0x4A8=FFFF, 0x4A2=00FF, 0x4A4=0000, 0x4A6=0000, 0x4AA=0000, 0x4AC=0000,
    0x4AE=000F) then the dump (`gs_pd`, `:121` `gs_pd: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF,`).
    Register map (NP2kai `io/egc.c:140-190`): 0x4A0 access, 0x4A2 fgbg, 0x4A4 ope, 0x4A6 FG, 0x4A8
    mask, 0x4AA BG, 0x4AC shift, 0x4AE length. Machine (uncommitted run): plane 0 reads 0000, planes
    1 and 2 keep their pattern. Core: all three keep
    (`src/pc9821/core/pc9821_egc.sv:693` `{pat_r3, pat_r2, pat_r1, pat_r0} <= {patreg_new,` is the
    only writer of the pattern registers besides the reset at
    `:625` `pat_r0 <= 16'h0000; pat_r1 <= 16'h0000; pat_r2`: `{pat_r3..pat_r0} <= {patreg_new,...}`
    when a latch fires; no register write clears it). NP2kai agrees with the core: only
    `egc_reset` (`io/egc.c:118-130`, `ZeroMemory`) and the latches
    (`mem/memegc.c:1218`, `:1306`, `:1338`) change `patreg`. Which of the writes clears plane 0 is
    unknown. The probe does not reset FG/BG between rows (`sec_gvst.inc:630` "No register reset";
    GPL8 writes neither), so FG/BG at the PPRS row are what the earlier rows left
    (PFG0/PBG0/PFG1/PBG1/PFG2 write nonzero values); PPRS's FG=0 and BG=0 writes therefore change
    them. Plane 0 only touched is consistent with FG bit 0 / BG bit 0, but that is a guess. **Xe10
    test:** add `gs_ptab` rows (`sec_gvst.inc:262` `GSP "PPRS", gs_q_prs` area; each row `GPL8`, one
    write set, `GDUMP`; decoder verdicts at `xe10t_decode.py:2470` `"PPRS": ("site+8",`), run via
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
    0x064C (A0 or B0) immediately before the read. Machine (uncommitted run): 0x0640 = 06 on bank 0
    for every device, A0 on bank 1 (0E with the slave); 0x0641 FF on the idle bank. Core: 00
    (`src/pc9821/storage/pc9821_ata.sv:442` `16'h0640: io_dout = (status_reg[3] &&`,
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
    `pc9821_ata.sv:440` `With BSY and DRQ clear, 0x0641 reads 0xFF on the` with the captured values.
    **Done when:** the IDE640 run is committed with the new rows, and either a bench
    (`tests/pc9821/tb_pc9821_ata_regs.sv`) asserts the rule with expected values from that capture,
    or `pc9821_ata.sv:440` `With BSY and DRQ clear, 0x0641 reads 0xFF on the` and
    `docs/user/troubleshooting.md` state the unmodelled values and why.

    (d) **IDEKI warm READ SECTORS** (RD_0M/0I/0S at t=1, 2). A `pts`/`seq` sample is IRR bit 1,
    0x0433 bits 0-1 and the alternate status
    (`tools/hwprobe/xe10t/sec_idekirq.inc:241-257` `nki_sample: AX = sample: AH bit 0 IRR bit 1,`,
    `nki_sample`, read in that order; a tick is 1/3072 of 10 ms, about 3.3 us). Machine
    (`docs/probes/XAUTO2-XE10-IDEKI.TXT:43-44, 47-48, 51-52`): `seq=0D0@4,358@16` (RD_0M t=1),
    `0D0@4,358@21` (RD_0I), `0D0@3,358@15,058@20` (RD_0S): 0xD0 straight to DRQ with IRR and 0x0433
    already set in the same sample, never 0x58 without them. A lone `358` appears also in the EC
    rows, so this is the machine's rule. Core capture
    (`docs/probes/core/XAUTO2-CORE-IDEKI-fbd1d1a7-s10.TXT:43,47,51`): `058@3,358@7`, `058@7,258@12`
    (0x0433 low then back, mode I), and `058@3` with no IRR (mode S), and its busy reads 0x80, not
    0xD0. That core build (`fbd1d1a7`) predates `5549c399d` (busy 0xD0,
    `src/pc9821/storage/pc9821_ata.sv:56-58` `ATA_BUSY`, and
    `tests/pc9821/tb_pc9821_ata_ideki.sv:186-198` `==== RD_0M / RD_0S: READ SECTORS busy reads`
    RD_0M), so the lag must first be re-measured on a core built from the current head: re-run step
    `IDEKI` on the core and commit the capture. Current RTL: DRQ and `irq_pend` are set in the same
    clock in `X_WAIT_BLOCK` (`pc9821_ata.sv:876-884`, `status_reg <= ATA_READY | ATA_ST_DRQ;` and
    `if (block_pos == 8'd0) irq_pend <= ...`), and 0x0433 is combinational from
    `irq_pend` (`:438` `16'h0433: io_dout = {6'd0, bank1_intrq,`), so a lag, if it persists, is
    between `irq_pend` and the PIC or in the 0x074C path
    (`pc9821_system.sv:1043`, `ata_irq | cd_irq`); the bench `tb_pc9821_ata_ideki` stops at the ATA
    module and cannot see it. The machine's resolution is one sample (the IRR read, 0x0433 read and
    the status read are three port accesses, a few us), so "same step" means "within one sample",
    about 3 us or less. **Done when:** (1) the head-build capture shows whether 058 before IRR
    remains; (2) if it does, a system-level bench (the ATA module wired to the PIC as in
    `pc9821_system.sv`, polling IRR, 0x0433 and 0x074C as `nki_sample` does) asserts that no sample
    shows DRQ (0x58) without IRR and 0x0433 bit 0 (mode M/I/S as `RD_0M/0I/0S`), failing before the
    fix; the expected `0D0 -> 358` step comes from the capture lines above, and the fix lands where
    the lag is attributed (the command hold and media wait, the block cache, or the interrupt path);
    (3) if it does not remain, close this sub-row and cite the new capture in
    `tb_pc9821_ata_ideki.sv`.

    Whole item **Done when:** each sub-row's Done-when is met or its row is dropped with the capture
    quoted.
