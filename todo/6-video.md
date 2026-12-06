# 6. Video: display, GDC/CRTC raster

85. **GDC SYNC raster residuals.** **UNVERIFIED (INFERRED).** `pc9821_crtc.sv` derives the raster
    from the master GDC's SYNC bytes with NP2kai's `gdc_updateclock()` arithmetic
    (`io/gdc.c:370-444`) and its clamp ("NP2kai also rescales cr/lf at the clamp ... not modelled";
    `CLK_MINX = 10'd90, CLK_MAXX = 10'd112`, `CLK_MINY/MAXY` 400/575, 31 kHz `CLK31_MINX/MAXX`
    92/108; `tb_pc9821_gdc_sync_raster`). The x floor is the machine's measured 90, not NP2kai's
    100: the real Xe10 runs an AW 64 block (C/R 0x3E, raw x = 62+2+7+9+7+3 = 90) as a 720-dot line,
    29.24 kHz (`docs/probes/KIT2-XE10-TXTMODE.TXT:36` `FRAME 16 VSYNC ticks=000120F1 lines=01B8`,
    against `:9` default `ticks=0001544F`). The same file measures x = 104 (C/R 0x4C,
    `:27` `ticks=00014DE4`) and x = 106 (default), so raw x 90..106 is unclamped; nothing below 90
    or above 106 has been measured. The geometry code is `crtc_x`/`crtc_y`/`crtc_hact` in
    `pc9821_crtc.sv` (HACTIVE = (C/R + 2) x 8, capped at x x 8 - 8). Open: (a) the clamp does not
    rescale the active counts as NP2kai does (`io/gdc.c:419-430`: `cr = clk->maxx * cr / x`, `lf`
    likewise); in NP2kai `cr` only feeds `hsyncclock`, and the core's active width is capped at x x
    8 - 8 instead; identical for every in-range block; (b) the slave GDC's SYNC block sets the
    graphics window's vertical placement from its AL and VBP bytes, as NP2kai's
    `vram/dispsync.c:99-147` does (`text_vbp = master para[7] >> 2`,
    `grph_vbp = slave para[7] >> 2`, the smaller subtracted from the larger, `grphymax` from the
    slave's AL; core: `pc9821_gdc2.sv` `gdc2_sal`/`gdc2_svbp`, `n_gvbp`, `v_gymax`, `gfx_win_off`),
    with no Xe10 capture, and the slave's other six bytes have no consumer; the horizontal fields of
    the slave block never move the raster in either model; (c) the limits themselves are not
    measured: a block below x = 90 is held at 90, above x = 112 at 112, and the 31 kHz range
    (92..108) is NP2kai's; the y range 400..575 is NP2kai's too (its BIOS 15 kHz table,
    `bios/bios18.c:51`, programs lf = 200, which the core would hold at 400); (d) a line wider than
    80 cells keeps the text fetch's fixed column-79 wrap (`crtc_lc80`; no capture of AW above 80;
    the kanji row cache holds 80 cells). Affected software: none known. The BIOS tables NP2kai ships
    (`bios/bios18.c:50-67`) and the Xe10 BIOS's (BANK3@0x1F8E / 0x1E2D, 640x480 master 475 / slave
    480) lie inside the range; a title that programs its own SYNC block is the only exposure.
    **Survey (no new RTL):** run the game list on the core built with
    `--dbg-gdc` (`docs/debug-instruments.md:19` `the display programming log`; `pc9821_gdc_log.sv`
    logs commands 0x0E/0x0F and their eight parameters for both GDCs) and collect every distinct
    SYNC block. **Xe10 test (for (c), (d)):** extend `tools/hwprobe/txtmode/txtmode_d.inc` (the `/D`
    run; steps P1-P7 already hold the SYNC-then-START pattern, `d_sync` with `sync3e` as the
    template at `:836-838` `SYNC blocks with C/R 0x4C (AW 78) and 0x3E (AW`) with two steps, each
    `0x0F` + the eight bytes + START 0x0D and no PITCH, logged like P4 (`OUT`, `CRTC`, `BDA`,
    `STAT`, `FRAME 16 VSYNC ticks= lines=`), decoded by `txtmode_decode.py`: P8 C/R 0x36, rest as
    defsyncm24 (`10 36 07 25 07 07 90 65`; raw x 82, AW 56) and P9 C/R 0x56 with the same bytes
    (`10 56 07 25 07 07 90 65`; AW 88, raw x 114, AW above 80). A third step for the y limit is
    optional: lf 0x0190 -> byte6/7 `90 65` with VFP/VBP/VS zeroed (bytes 3,5 and byte 7 high bits
    cleared) gives raw y below 400. Each held >= 10 s, filmed on the scaler's mode overlay.
    Predictions from the core now: P8 ticks = 0x1544F x 720/848 = 73969 (x = 90, 720 dots, same as
    P4, if the floor is 90) and P9 x = 112 (896 dots, ticks 0x1544F x 896/848 = 92050). Meaning: P8
    ticks equal to P4's -> the floor is 90 as shipped; P8 scaled to x = 82 (656 dots, ticks 0x1544F
    x 656/848 = 67394) -> the floor is at or below 82, lower `CLK_MINX` and re-measure below; P8 at
    800 dots would reopen the NP2kai 100 floor (contradicted by P4). P9 at x = 114 -> the ceiling is
    above 112; at 112 -> as shipped; at 106 or 848 -> the ceiling is lower. For (d), P9's TRAM CRC
    and the picture decide whether columns 80..87 exist (the Xe10 text fetch reads 88 cells or wraps
    at 79, as `docs/probes/KIT2-XE10-TXTMODE.TXT` "wraps the fetch at its own last cell" already
    holds for AW 64); a film of P9 against the core's screenshot. A frame that stops (no VSYNC) at
    either step is itself the answer: record it, restore with the probe's SYNC + START epilogue.
    **Done when:** the `--dbg-gdc` survey lists the SYNC blocks the game list programs and each
    out-of-range or slave-only case is either matched or shown not to occur; the P8/P9 capture is
    committed under `docs/probes/` and `crtc_x`'s limits and the 80-cell wrap follow it, with
    `tb_pc9821_gdc_sync_raster` gaining rows for the measured x = 82 and x = 114 lines (fail first:
    the bench's expected HTOTAL/line period comes from the capture's ticks, 848 dots = `0x1544F`
    ticks), and for (b) a bench row whose expected window comes from `dispsync.c:99-147` (or the
    capture, if the slave programming is filmed).

    **CRTC horizontal porch split.** **CAPTURE-PENDING.** The power-on raster uses the uPD7220 field
    map (MAME `upd7220.cpp:1243-1246`; `pc9821_crtc.sv` `crtc_d`, `tb_pc9821_gdc_sync_raster`):
    active 640, front porch 80, sync 64, back porch 64 dots. NP2kai places no porches (it only sums
    the fields into the line). Only the 848-dot total is measured
    (`docs/probes/KIT2-XE10-TXTMODE.TXT`). **Done when:** HSYNC is scoped against the active dots on
    the video output (or the monitor's picture position is photographed against the core's) and
    `pc9821_crtc.sv` matches the measured porches.

    **GDC status bit 6 (blank): the window against the active dots.** **CAPTURE-PENDING.** Both GDCs
    (`0xA0` and `0x60`) read bit 6 high 0.24 of a line on the machine, rising at the VSYNC fall
    (`docs/probes/XE10Y-XE10-K3M.TXT`, kit 3's HBL polls,
    `tools/hwprobe/xe10t/sec_kit3.inc:82` `HBL (item 85): the master GDC's status (0x60)`);
    `pc9821_crtc.sv` drives it over the line's first HTOTAL - HACTIVE dots so it rises in the poll
    VSYNC falls in (`tb_pc9821_crtc_blank_phase`). Unmeasured: where the VSYNC edges and the bit-6
    window sit against the picture's own active dots. **Done when:** a capture places them and
    `pc9821_crtc.sv` follows it.

128. **TXTMODE residuals: CSRR's last two bytes, BDA 0x0716, a CRTC write mid-picture.**
    **CAPTURE-PENDING.** The text pitch, the geometry states and the SUR/SDR scroll match the
    machine (`docs/probes/KIT2-XE10-TXTMODE.TXT`, `tb_pc9821_text_modes` P1-P6). Three residuals.
    (a) CSRR (0xE0) on the text GDC. Machine: `CSRR 00 00 00 FF FF` at every step
    (`KIT2-XE10-TXTMODE.TXT:8`), `d=75 03 00 FF FF` with eight status/data pairs
    (`XAUTO2-XE10-RAST2.TXT` `CSRR_RAW`), `d=74 03 00 FF FF` (`XAUTO2-XE10-GDCM.TXT:58`). Core:
    `00 00 00 00 00` (`core/KIT2-CORE-TXTMODE.TXT:8`, `core/XAUTO2-CORE-RAST2-fbd1d1a7-s10.TXT`
    `CSRR_RAW`). The core's text-GDC queue ends in constants: `gdc_snd_head` in `pc9821_crtc.sv`
    returns `8'h00` for queue positions 3 and 4 (NP2kai gdc_work
    `para[GDC_CSRR+3/+4] = 0`, `io/gdc.c:327-337`), and `tb_pc9821_readback_gdc` asserts
    `csrr_byte3_zero`/`csrr_byte4_zero`. The uPD7220's CURD answer is {EAD[7:0], EAD[15:8],
    EAD[17:16], MASK[7:0], MASK[15:8]}: MAME `COMMAND_CURD` queues `m_mask & 0xff` and `m_mask >> 8`
    as bytes 4 and 5 (`upd7220.cpp` `case COMMAND_CURD`, about line 1548-1556), CURS with a 4th
    parameter sets `m_mask = 1 << (m_pr[3] >> 4)` (about 1378) and MASK loads it (about 1455); MAME
    resets it to 0 and its comment says "should be 0xffff". The graphics GDC already follows this
    (`pc9821_gdc2.sv` `gdc2_snd[3]/[4] <= gdc2_mask`; machine `GDCCURS.CSV` raw_curd
    `00-00-F0-01-00`, `docs/probes/RDBACK.TXT:172` `28 40 F8 01 00`). So FF FF is most likely the
    text GDC's MASK register as the BIOS (or reset) left it. Unknown: whether it is the reset value
    or a BIOS MASK write, and whether CURS dAD and MASK act on the text GDC as on the graphics one.
    Affects software that reads the text GDC cursor back with CSRR and tests bytes 4-5: none known.
    (b) BIOS work byte 0x0716: the dump `0000:0710-071F` (`BDA` line, `KIT2-XE10-TXTMODE.TXT:6`)
    reads `00 01 17 01 E1 00 82 ...` on the machine, 00 at 0x0716 on the core
    (`core/KIT2-CORE-TXTMODE.TXT:6`). A scan of the Xe10 BIOS image (pack bytes 0-0x17FFF,
    E8000-FFFFF) finds no store with the absolute operand 0x0716 (only `push ss; pop es` bytes and
    loads), so the byte is written by an indexed or block store, by DOS, or by a driver the
    machine's disk loads and the core's did not: not established. Unknown which; the unknown is
    whether the two runs booted the same disk. (c) A CRTC 0x70-0x7A write landing mid-picture: the
    core reads the registers live (`pc9821_crtc.sv`, comment "NP2kai samples the registers once per
    frame, this reads them live"), NP2kai `maketext()` once per frame. No capture exists of the
    machine's behaviour; no software known to write them mid-frame. **Xe10 test.** Add a `MASK`
    section to `tools/hwprobe/xe10t/sec_gdcm.inc` (K37 already does CSRR then CSRW as found,
    `gm_csrr`), same binary on core then machine, restoring the text GDC at the end: (1) CSRR as
    found; (2) `4A 00 00` (MASK), CSRR; (3) `4A 55 AA`, CSRR; (4) `49 00 00 50` (CSRW with dAD 5),
    CSRR; (5) `49 00 00` (no 4th byte), CSRR; (6) after the GDC RESET path the kit already has
    (SYNC) CSRR again; (7) restore `4A FF FF` and the as-found CSRW. Record the five bytes each.
    Meaning: (2)/(3) track the written value and (4) reads `20 00` => the text GDC has the 7220 MASK
    register as the graphics GDC models it; add `mask` to `pc9821_crtc.sv`, reset value FFFF if (6)
    returns FF FF, and queue it in `gdc_snd_head`. Bytes 4-5 stay FF FF whatever is written => a
    constant (open-bus or unimplemented in the text GDC): hard-code FF FF at positions 3-4 (and the
    empty-queue FF). For 0x0716 also dump `0000:0700-07FF` at three points: straight after the BIOS
    reaches its boot menu/DOS prompt, after TXTMODE's first step, and at exit, on both sides with
    the same disk; the first byte that differs and the step it appears at say whether the BIOS (a
    hardware read it stores) or DOS writes it. Then the BIOS path is found by disassembling the ROM
    around the hardware read. **Done when:** (a) the capture above is in `docs/probes/` and
    `pc9821_crtc.sv`'s CSRR bytes 4-5 follow it, `tb_pc9821_readback_gdc` `csrr_byte3/4` take their
    expected values from the capture (fail-first: it fails on FF FF before the change); (b) the
    writer of 0x0716 is identified and the core's byte matches the machine's (or the difference is
    shown to be the disk); (c) either closed as not needed or captured. A core run films the SSL
    0-12 steps (`core/KIT2-CORE-TXTMODE.TXT` is the log; the film needs the capture card).

151. **GVRAM store period: the residuals of the Xe10 table.** **DECISION (OWNER), with a capture
    owed for (b).** OSD I/O timing = Xe10 prices every GVRAM store by mode (GRCG RMW, TDW, plain),
    width (one 16-bit GVRAM word or two: a dword, or a word at dword offset 1) and raster (on a
    graphics line or not), from XE10V `/MISAL` on the machine (`docs/probes/XE10V-XE10-MISAL1.TXT`,
    `-MISAL2.TXT`; the generated class table `tools/xe10_classes.csv`, priced in
    `src/pc9821/core/pc9821_gvram_arb.sv` from `pc9821_xe10_timing_pkg`;
    `tb_pc9821_gvram_xe10_store`; `docs/gvram-timing.md` "Two GVRAM words"). The core's run of the
    same kit (`docs/probes/core/XE10V-CORE-grcgmis-2a8b78b5-s2-XE10-MISAL1.TXT`) lands within 3.4 %
    of every fixed-offset row and every RMW and plain string row. ns = `pit` median x 406.9 / n, nop
    0. Two residuals remain:

    (a) **TDW word string from an odd DI** (`TDW_SW1`, `TDW_SW3`, `TDW_MW1`, `TDW_MW3`, `TDW_WA`:
    offsets 1 and 3 alternating). Machine 298 ns a word off a graphics line (`_O`), 347-348 on one
    (`_A`), the same in both runs (MISAL1 :123/:126/:276/:279, MISAL2 the same lines); core 276 /
    315 (-7.6 % / -9.3 %). The core charges each access its own class, so a pair costs W1 (211 /
    245, one dword access) + W3 (340 / 390, two accesses) averaged = 275 / 317; the machine charges
    about 45 ns (`_O`) / 65 ns (`_A`) more per pair than that sum, an order effect (a word after a
    split pair) the per-access table does not model. The single-offset rows (`TDW_W1`, `TDW_W3`) are
    within 2.1 %. No capture isolates the rule; the cheapest model is one extra period term on a
    non-split access that follows a split one, in the TDW class only.

    (b) **The plain two-word store is bimodal on the machine**: a dword (`PLN_D0`) or word at offset
    1 (`PLN_W1`) reads about 200 ns (`_A` 228) or 282 (`_A` 322), and which mode a row reads FLIPS
    between the kit's two runs in one boot, in opposite directions for the two shapes: `PLN_W1_O`
    195.9 in MISAL1 :135 and 281.3 in MISAL2 :135, `PLN_D0_O` 285.3 and 201.1 (:165); `_A` W1 223.7
    / 322.3, D0 228.1 / 321.9 (:318). The word-string rows follow: `PLN_SW1/MW1/SW3/MW3` 283-289 in
    MISAL1 and 250 in MISAL2 (`_O`), 282-286 / 327-329 (`_A`); `PLN_WA` 253 / 284 (`_O`), 282 / 327
    (`_A`). XE10T `/GVRAM W32` (`XE10T-XE10.TXT:68-72`, nop 0-16) reads the upper mode, 278 ns, at
    every device-bound point. The table (`GV_WR_PLAIN_2W_*`, from MISAL2 :318, 321.9 ns `_A`)
    charges the upper mode, so the core is exact on the rows that read high (`PLN_D0_A` core 329.0
    is +44.3 % against MISAL1's low 228.1 and +2 % against MISAL2's 321.9; `PLN_W1_A` core 325.8 is
    +45.6 % against MISAL1 and +1 % against MISAL2). The same two-state signature is item 151's PEGC
    packed-store entry below (145 / 181 ns fixed per row, chosen before it); a common cause (a
    refresh or video-fetch beat the store stream phase-locks to) is not established.

    Affected software: none known. The wipe that motivated the table (C-Lab logo) uses RMW
    (`docs/probes/RWIPE-XE10.TXT`), which is not bimodal; plain 32-bit plane stores in a tight loop
    are the only exposure, and a 2.4x spread on one kind of store means no single value is right.

    **Options.** (1) Leave both: (a) costs 8-9 % on TDW odd-DI string stores, (b) is exact on one
    mode and 40 % slow on the other; zero risk, no area. (2) Model (a) only: one flag bit in the
    arbiter's store class (the previous access was a split) and one table cell; bench from MISAL1
    :276 (347.3 ns) with expected value from the capture; deterministic. (3) Charge (b) at the mean
    (about 240 ns / 275 `_A`): halves the worst error on both modes, but is right on neither and
    contradicts XE10T W32's steady upper reading; not recommended. (4) Model (b)'s phase: needs the
    capture below, and is worth it only if the rule is a function of observable store history; if it
    depends on the DRAM/refresh phase it is not reproducible and the upper mode stays.
    Recommendation: do (2) if the owner wants (a) closed, keep (b) at the upper mode unless the
    capture names a rule.

    **Xe10 test for (b)** (extend `tools/hwprobe/xe10t/sec_misal.inc`, built into XE10V only; XE10Y
    does not carry `/MISAL`, and `/REP n` exists only in XE10Y, so add `/REP` to the XE10V build or
    run the kit's two runs plus extra boots). Per boot, 6 passes of the PLN rows `_A` and `_O` in
    each of these orders, recording per row pit, the previous row's tag and the time since boot:
    `W1,D0`; `D0,W1`; `W1,W1`; `D0,D0`; `W1` after a 60-frame wait; `D0` after a `TDW_D0`/`RMW_D0`
    row (store history); each with the loop's alignment of the first store (DI = 0 and 8). Also run
    `PLN_W1` and `PLN_D0` alone in a fresh boot. Meaning: (i) mode follows the previous row's class
    or shape -> a store-history rule, model it (option 4) with a bench per ordered pair from the
    capture; (ii) mode follows the pass number or time (alternates run to run regardless of order)
    -> an unobservable phase, keep the upper mode and close (b) with the capture cited; (iii) mode
    follows the loop's start alignment -> a fixed rule in DI, model it. The same boot should rerun
    XE10Y `/PKAB` rows for the PEGC two-state entry so the two are compared.

    **Done when:** the owner picks an option; for (a) a bench in `tb_pc9821_gvram_xe10_store` holds
    `TDW_SW1` at 298.8 ns `_O` / 347.3 `_A` (MISAL1 :123, :276) within one clk_sys and fails before
    the change (core 276 / 315); for (b) either the capture's rule has a fail-first bench per mode,
    or the item is closed as unmodellable with the upper-mode choice stated in
    `docs/gvram-timing.md`.

    **Xe10 class table: the aperture's own read class.** **DECISION (OWNER)** (the aperture's read
    class). OSD I/O timing = Xe10 prices every GVRAM, text-RAM and PEGC packed access from
    `tools/xe10_classes.csv` by display mode and raster phase; every cell still declared a fallback
    is so on purpose (unreachable, or the upper mode of a bimodal store, the two-state store below),
    so no capture is owed. The 0xF00000 linear aperture is measured
    (`docs/probes/XE10Y-XE10-RUN3-APER2.TXT`: it is the packed bank 0, and costs what the packed
    bank costs) and the core routes it through `pc9821_pegc_xe10_pace` with the packed classes
    (`tb_pc9821_xe10_aperture`). Left: the aperture's measured loads at 24 kHz with 256 colours
    (731.2 / 591.3 ns net, `:40` PAR_2PA, `:64` PAR_2PV) sit 4-5 % below the table's
    PK_RD_24PA/PK_RD_24PV (761.4 / 622.3), so the core's aperture read is slower than the machine's
    there. **Done when:** the aperture's loads get their own measured cells with a
    `tb_pc9821_xe10_aperture` row, or the owner accepts the 4-5 % as within the table's tolerance.

    **PEGC packed store: two states.** **CAPTURE-PENDING.** On the Xe10 a 24 kHz PEGC packed store
    on a graphics line runs at one of two rates, about 145 or about 181 ns per store, fixed within a
    row and chosen by something before it: /MISAL2's sequence always reads the low state and
    /RDLAT's always the high one (in every binary and in both `/REP` passes,
    `docs/probes/XE10Y-XE10-REP.TXT`), while `XE10Y /PKAB` flips between rows and even between the
    nop points of one sweep, in both test orders and every factor row
    (`docs/probes/XE10Y-XE10-PKAB_AB.TXT`; the L1 off, `-PKAB_N.TXT`, and a write-buffer drain,
    `-PKAB_D.TXT`, do not explain it). What sets the state is unknown. Until a probe separates the
    two states by method, `tools/xe10_classes.csv` keeps PK_WR_24A (and its 24P copy) at the high
    state, 182.8. The 24 kHz text stores with 256 colours on look like the same effect (CELLS' 3PA
    one-word store reads 162.1 ns where /RDLAT1 reads 139.9 in that state), so their 24P cells stay
    declared fallback-24 (the 24 kHz values). **Done when:** a probe names what selects the state
    (the access before the store stream, the loop's alignment or phase) and the table and
    `pc9821_pegc_xe10_pace.sv` follow it, with a bench row. The mode also changes between two runs
    of the same binary in one boot (XAUTO GVSTS/GVSTS2/GVST: GD_24A 38, 53, then 38 ART/512 after
    the reboot, about 241 / 337 / 241 ns), so it is set by run-time state, not by the loop shape;
    the 31 kHz rows are stable (GD_31A 47, GD_31V 40). The core always charges the upper mode at 24
    kHz. One more timed row: the EGC dword store in the 31 kHz vertical blank (EGCD_31V) is 32
    ART/512 on the machine and 38 on the core, about 19 % slower; every other EGC store row is equal
    or faster on the core (the EGC is exempt from the Xe10 class table).

202. **GDCFIG's last graphics character: plane B only on the Xe10.** **CAPTURE-PENDING.** **Now.**
    In `tools/hwprobe/gdcfig`'s picture the last character, GCHRD zoom 2 direction 0 at (360,372)
    (`gdcfig_gen.py` `char(360, 372, 2, direction=0)`), is drawn with the GRCG in RMW mode
    (`OP_GRCG_MODE 0xC0`, tiles FF FF FF 00, ROP 3). The generator then emits `idle()` and only then
    `GRCG off` (0x7C = 00); `gdcfig.s` `wait_idle` polls 0xA0 until `status & 0x0C == 0x04` (DRAWING
    clear, FIFO empty). On the Xe10 (`docs/probes/KIT1-XE10-GDCFIG.BIN`) that character is on plane
    B only, which is what a plain REPLACE/SET draw from CSRW's plane gives; on the core
    (`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-GDCFIG.BIN`) it is on B, R and G.
    `python3 tools/hwprobe/gvdump/gvdump_decode.py --compare` on the two files: plane B 0 bytes
    differ, R 28 and G 28 (rows 372-385), I 0. The four characters before it (zoom 1, 2, 4, slanted,
    all direction 2) match on every plane. The core's DRAWING bit is
    `gdc2_drawing = (d_state != D_IDLE)
    || pend_valid || fig_pend` (`src/pc9821/video/pc9821_gdc2.sv:908`), and a draw keeps the GRCG
    route it started with when `GRCG off` lands mid-draw (`tb_pc9821_gdc2_grcg_off`). **Reference.**
    NP2kai picks the GRCG route once per draw from `grcg.gdcwithgrcg` (`io/gdc_pset.c:130-137`, set
    by `io/crtc.c:28`) and `gdcsub_text` (`io/gdc_sub.c:489`) takes every direction through that
    route, so NP2kai gives R and G as well and does not explain the machine. MAME and the datasheet
    say nothing about the GRCG here. No title known to use a direction-0 character through the GRCG;
    no guest software is known affected. **Hypotheses.** (a) The machine's DRAWING/FIFO-empty status
    dropped before that last draw executed (the draw ran after `GRCG off`: a status-timing
    difference, the core raising DRAWING or emptying its FIFO too early, with the earlier characters
    covered because the later commands kept DRAWING high). (b) Direction 0 on the machine does not
    go through the GRCG (the draw finished with the GRCG still on). Unknown which; the
    register/timing details of the machine's draw completion are not captured. **Xe10 test.**
    `XE10L.COM /GDCRUN` already holds four rows, `GCH_D0`, `GCH_D104US`, `GCH_D1MS` and `GCH_IDLE`
    (`gdcfig_gen.py --xe10l` `build_xe10l`; `tools/hwprobe/xe10t/sec_gdcrun.inc`'s header): each
    sets ROP 3 and GRCG RMW (tiles FF FF FF 00), draws ONLY the last character (360,372 zoom 2
    direction 0), then turns the GRCG off straight after the command (D0), after 8 x 4 ARTIC ticks
    (104 us), after 77 x 4 (1 ms), or after the DRAWING-clear/FIFO-empty wait (IDLE), and dumps
    planes B, R, G over bytes 320-447 x rows 330-399. Run it through `tools/hwprobe/xe10auto`
    (`mkauto.py` step `GDCRUN`, `XE10L /GDCRUN`, `GDCRUN.TXT`), decode with `xe10t_decode.py`, and
    run the SAME binary on the core. No capture of it is in `docs/probes/` yet. Before running, add
    a control to `build_xe10l`: the same four waits with `char(..., direction=2)` (tags `GCH2_*`),
    so direction is separated from timing; regenerate `sec_gdcrs.inc` and rebuild. Record per row
    the plane R/G bytes of the character (nonzero count) and, for the IDLE row, nothing else is
    needed. Also re-take the core's GDCFIG capture on the current build. **Outcomes.** GCH_IDLE all
    planes and GCH_D0 B-only: the machine's completion is later than DRAWING/FIFO status says only
    when queued behind other draws; read the D104US/D1MS rows for the draw's duration and make the
    core's DRAWING/FIFO status (`gdc2_drawing`) follow it. GCH_IDLE B-only (and GCH2_IDLE all
    planes): direction 0 bypasses the GRCG on the machine; the core takes direction 0's character
    stores plain (and `tb_pc9821_gdc2_grcg_off`'s claim of NP2kai's per-draw choice gets a
    direction-0 exception). GCH2_IDLE also B-only: not direction-specific; re-read the GDCFIG result
    (the idle wait is not what ends a GRCG-routed draw). All four rows all-planes: the GDCFIG
    capture's difference came from the preceding stream (the other characters' backlog); then replay
    GDCFIG's full stream with the idle placement varied. **Done when:** the XE10L GDCRUN capture
    (GCH_* and GCH2_*) is committed under `docs/probes/` and the core is changed to reproduce its
    plane masks for each wait, with a fail-first bench whose expected plane bytes come from that
    capture (a new `tb_pc9821_gdc2_*` row replaying the GCH rows through `pc9821_gdc2` with
    `GRCG off` at the captured delay); if the outcome is the NP2kai route for every row, the bench
    and the `tb_pc9821_gdc2_grcg_off` claim stay and the item closes with the capture. If the
    machine finishes a draw plainly after `GRCG off`, move `tb_pc9821_gdc2_grcg_off`'s expected
    values too.

260. **EGC shifter rows that rest on NP2kai alone.** **CAPTURE-PENDING.** Four groups of expected
    values in the benches come from a port of NP2kai's `mem/memegc.c` with no hardware row behind
    them (the bench claims say so: `tb_pc9821_egc` sections 10-11, `tb_pc9821_egc_shift` sections 3,
    7, 8): (a) **Multi-unit word feed at srcbit 8-15.** NP2kai's `shiftinput_incw` adds
    `16 - srcbit`, clears srcbit and does
    `if (egc.srcbit >= 8) egc.outptr++` (`mem/memegc.c:611-623`, the increment at
    :616; `shiftinput_decw` mirrors it with `outptr--`, :625-637), so the source window sits one
    byte off for the rest of the row. The core models it in `src/pc9821/core/pc9821_egc.sv`:
    `outptr_feed = outptr + ((feed_gate && unit_word && (srcbit >= 4'd8)) ? (sft_dir ? -1 : 1) : 0)` (:336-337 `wire [5:0] outptr_feed = outptr + ((feed_gate &&`)
    and `stack_add` (:389-391 `wire [5:0] stack_add = unit_word ? (6'd16 -`, byte feed with srcbit
    >= 8 adds nothing, word feed adds `16 - srcbit`). (b) **Byte produce at dstbit 9-15.** NP2kai
    gates it forever: `egc.stack < (UINT)(8 - egc.dstbit)` wraps to a huge value
    (`memegc.c:374`, :407, :441, :474, :508), so `srcmask` becomes 0 and nothing is stored. The
    core: `db_early = (dstbit >= 4'd8)` (:429) and `produce_gated`, bench section 8 "stack-gated
    byte blit (dstbit 9)". (c) **Descending direction** (sft bit 12, `sft_dir = acc_sft[8]`, :128;
    efunc :131). (d) The decrement fingerprint rows `S05_DIR_DEC_FP0` (`4E5C,92A0,AAAA,5655`) and
    `S05_DIR_DEC_FP1` (`05AC,15AD,26AE,35AF`) in `docs/probes/egc-conformance/xe10/EGCSHFT.CSV`
    (INFO rows, expected columns 0000). **What the Xe10 already gives.** `EGCSHFT.CSV` is
    byte-identical between `xe10/` and `mister/` (core on the same binaries), so the core already
    agrees with the hardware on every captured row: 256 `S02_A_<src>_<dst>` single-unit copies (src
    0-F x dst 0-F, `len = 16 - dst`, source word reads back `96C3` at src 0 dst 0, destination
    prefill `A55A` per `S03_UNDERFLOW_NOP`), including srcbit 8-15 and dstbit 9-15, and
    S05_DIR_DEC_FP0/FP1 (both machines return the same words). No bench replays any S02_A row or the
    S05 rows (`tools/gen_egc_compare_vectors.py` GROUPS lists EGCSHFT but emits no S0x vector), so
    nothing guards them. The suite's stimulus for S05 (mode, feed width, source data) is not in the
    repo: the `EGC*.EXE` binaries and the developer documentation are not distributed
    (`docs/probes/egc-conformance/README.md`, `README.TXT` "SHIFT COVERAGE": write side strict over
    all 256 srcbit/dstbit pairs, read side "reverse direction ... fingerprinted"), so S05 cannot be
    replayed without reconstructing the stimulus, and a capture-only check cannot fail the RTL.
    **Affected software:** none known. master.lib's `egc_shift_down` sets sft bit 12 (the descending
    row shift); the games use srcbit 0-7 and byte-aligned shifts. **Xe10 test (new probe
    `tools/hwprobe/egcshift`, built on `egcplane`'s `egc_prog` register-file writer and its
    read+write shifted-copy shape,
    `tools/hwprobe/egcplane/egcplane.s:167-193` `egc_prog: write the 0x4A0-0x4AF register file`,
    :21 `EGC28F0SP: 0x4A2=0x00FF 0x4A4=0x28F0`):** fixed source rows at plane 0 (and the other
    planes with distinct patterns), a row of 4 words source, destination prefilled `A55A`, 0x4A0
    four planes, 0x4A8 = FFFF; for each case write 0x4A2/0x4A4/0x4A6 (=sft)/0x4AC/0x4AE then run the
    row and dump all four planes' 4 destination words as hex lines, same binary on the Xe10 and on
    the core.
    1. word feed 0x28F0 (read source word, write it) with sft low nibble (srcbit) 8, 9, 12, 15 x
       dstbit 0, 3, 8; length 0x4AE = 63 (4 words), so each case spans 4 units: the destination
       words reveal the one-byte window offset (a). Expected by NP2kai: a row shifted by
       `16 - srcbit` per unit with the window offset after the first unit; if the machine instead
       carries the srcbit-8 bytes straight, the row differs by exactly one byte per unit.
    2. the same with sft bit 12 set (0x1000), start pointers at the row's last word, descending
       addresses (c), src 0, 2, 8, 10 x dst 0, 2, 8: records what the machine writes in the
       decrement direction, multi-unit.
    3. byte feed (0x28F0 with byte stores on even and odd addresses: `mov [di], al`) at dstbit 0, 7,
       8, 9, 12, 15 with srcbit 0 and 2 (b): record whether the byte is stored at all. NP2kai
       predicts no store at dstbit 9-15 (all planes keep `A55A` bytes); S02_A_x_9..F show the
       machine does produce for its (unknown) feed at those dstbits, so a store here would show the
       byte feed differs.
    4. rerun the suite's S05 cases is not possible; if a copy of `EGCSHFT.EXE` is run, keep the CSV.
       Meaning: all rows equal the core's output -> the benches' NP2kai-derived values are
       hardware-true; freeze them as `EGCSHIFT.TXT` capture rows and cite the capture. A row that
       differs -> the core follows the hardware (fix `pc9821_egc.sv` fail-first against the capture
       row) and the NP2kai port in `pc9821_egc_ref.sv` / the bench gets the hardware value, with the
       divergence noted. **Done when:** the probe is run on the Xe10 and on the core, the capture is
       committed under `docs/probes/`, the multi-unit srcbit 8-15 copy (a), the descending
       multi-unit copy (c) and the dstbit 9-15 byte feed (b) are asserted in `tb_pc9821_egc`
       sections 10-11 and `tb_pc9821_egc_shift` sections 3, 7, 8 with expected words taken from the
       capture (the "NP2kai-only" wording in both claims is removed or narrowed to what is still
       unmeasured), fail-first proven with `tools/mutate_bench.py` where the core already matches (a
       divergence additionally needs an RTL fix whose bench fails before it). Independent cheap
       step: replay the 256 S02_A rows (source `96C3`, prefill `A55A`, the CSV's actual column as
       expectation) through the existing EGC shift bench or `gen_egc_compare_vectors.py`.

294. **CG window read during `IN 0xA9`.** **WORK.** `pc9821_cg` has one RAM port (`u_cg_ram`,
    `.address_a(cg_port_addr)`) that serves both the user-CG window (0xA4000-0xA4FFF) and port 0xA9.
    A window read (`cg_win_rd`, from `pc9821_window_responder` `byte_rd`, one cycle) is stretched to
    two by `win_rd_d` (`cg_rd_win = cg_win_rd | win_rd_d`) and steers the read address
    (`cg_rd_addr = cg_rd_win ? cg_win_ram_addr : cg_ram_addr`, `cg_port_addr` takes it when no write
    is in flight). The port data `cg_pattern` is `cg_ram_q` in the gaiji arm (`cg_gaiji ? cg_ram_q`)
    and `io_dout` is combinational from it, so an `IN 0xA9` of a writable user-CG code that is
    sampled in those two cycles returns the window's byte (row `win_row`, not `cg_line`). Only that
    arm is exposed: the ANK and JIS arms read `cg_ank_port_byte` and `cg_port_word_q` (registers of
    their own, `cg_blkm`), and the window's own data (`cg_win_byte_r`, gaiji arm `cg_ram_q`) is
    correct because its address is selected in the same cycles. Only a DMA channel reading the
    window (`S_DMA_CG_ISSUE`, `dma_route_cg`) can overlap a CPU port read; the CPU's own window
    access (`S_READ_ISSUE`, `walk_cg`) cannot be in flight with its own `IN`. The store side of the
    same collision is fixed (`win_pend`, `tb_pc9821_cg_win_collide`). Correct behaviour: `cgrom_ia9`
    and `cgwindow` are separate handlers over the same `font[]`, so each read returns its own
    address's byte regardless of the other (NP2kai `io/cgrom.c` `cgrom_ia9` :193-226, `cgwindowset`
    :11-53; qemu-pc98 `pc98-vga.c` likewise). The timing of the real overlap is unknown (no capture,
    none needed: the byte values are address-defined). Affected software: none known (needs a DMA
    transfer out of 0xA4000 concurrent with an `IN 0xA9` of a user gaiji code). **Done when:** the
    port read keeps its own address (or the window read waits for it, e.g. through the window
    responder's `byte_hold`, which `S_DMA_CG_WAIT` already honours) with no added cycle on the port,
    and a new bench (`tb_pc9821_cg_win_collide`'s harness) seeds code 0x2056 rows 0 and 3 with
    distinct bytes (window store high page row 3 = 0x5A, `OUT 0xA9` row 0 = 0xC3, as that bench
    does), then raises `cg_win_rd` for row 3 with `io_rd` of 0xA9 at row 0 in each of the cycles
    `cg_win_rd` and `win_rd_d` are high and the one after: `io_dout` must read 0xC3 and
    `cg_win_dout` 0x5A in every phase. Expected values are the two stored bytes (separate addresses
    per the NP2kai handlers above), not the RTL's output. FAIL-FIRST: before the fix the overlapped
    `IN` returns 0x5A; prove with `tools/mutate_bench.py`.

304. **The `0x09A0` query at 31 kHz: indices 04, 07, 08, 09 and 0x0D.** **CAPTURE-PENDING.** Now:
    `gdc_ff2_query` (`pc9821_iobus.sv`) ORs the GDC clock bit 1 into every index but 0x0A
    (`gdc_ff2_query = (idx == 8'h0A) ? ret : (ret | {6'b0, s[8], 1'b0});`; `s[8]` is `gdc_clock[1]`,
    set by a 0x6A write of 0x84/0x85 and `s[7]` = `gdc_clock[0]` by 0x82/0x83 in `pc9821_crtc.sv`).
    NP2kai does the same for all indices (`io/gdc.c` `gdc_i9a0`, `ret |= (gdc.clock & 2)` after the
    switch; index 09 returns `gdc.clock & 1`, 04 `mode2 & 1`, 07 `mode2>>2 & 1`, 08 `mode2>>3 & 1`,
    0A `analog 256`, 0D `analog 256E`; clock writes `io/gdc.c` `case 0x82..0x85`). The Xe10
    contradicts it at 0x0A only: `docs/probes/XAUTO2-XE10-RAST2.TXT`
    `STATE RAST2 mode=48 ... q0A=01` and `mode=31 ... q0A=00` (same BIOS 0x6A traffic on the core
    reads `q0A=03`/`02`, `docs/probes/core/XAUTO2-CORE-RAST2-fbd1d1a7-s10.TXT`, so the core's clock
    bits are set there; on the Xe10 that they are set is an inference, never read). Every other
    index on the Xe10 was read only in 24 kHz / 16-colour states with the clock bits unknown
    (`STATE ID q04=00 q07=00 q08=00`; `STATE PKAB q04=01`, `STATE MISAL2`). So the Xe10 may mask the
    bit only at 0x0A, at every index (the bits then do not appear in the query at all), or the bits
    were never set. Software: none known reads these indices at 31 kHz. Core pins:
    `tb_pc9821_readback_sysports` ("P1 clock bit 1 ORs into the answer", index 0x0A cases),
    `tb_pc9821_gdc_port_reads`. **Xe10 test:** extend `vc_mstate`
    (`tools/hwprobe/xe10t/sec_vcom.inc`, used by `/RAST2`, `/GDCM`, `/GDCRUN`, `/GVST`; the
    `STATE RAST2 mode=48` and `mode=31` rows come from it, after `INT 18h AH=30h BH=31` and `BH=21`)
    so each STATE row also prints `q00= q04= q07= q08= q09= q0B= q0D=` through `query9a0` (OUT 0x9A0
    idx, OUT 0x5F, IN 0x9A0), beside the existing `q0A=`. For the clock bits not to rest on BIOS
    inference, run in `/RAST2` after the mode=31 row (the existing run restores state afterwards;
    add the restore lines to `rs_line` as the section does): OUT 0x6A 0x83 and 0x85, print the seven
    queries as `STATE RAST2 clk=11`; 0x82 and 0x85 as `clk=10`; 0x83 and 0x84 as `clk=01`; 0x82 and
    0x84 as `clk=00`; restore the as-found clock (read back from index 09 and the mode=31 row's
    clock state first). Run with `XE10L /RAST2 /O RAST2.TXT`, the same binary on the core, commit
    the capture under `docs/probes/`. Reading: (a) q09/q04/q07/q08/q0D carry 02 with clock[1] set
    and 00 with it clear -> the OR holds at every index except 0x0A: keep the code, add the
    per-index rows to the benches; (b) bit 1 absent everywhere -> drop the OR (NP2kai's is wrong, as
    the 0x0B/0x0A cases already show); (c) bit 1 appears at some indices only -> a per-index mask in
    `gdc_ff2_query` from the table; (d) q09 reads 00 at `clk=11` -> the Xe10 does not hold clock[0]
    writes and the state bits must be cut. Index 00 and 0B (constant FF) confirm the OR does not
    apply there. **Done when:** the capture is in `docs/probes/` and `gdc_ff2_query` follows its
    rows for indices 00/04/07/08/09/0B/0D, with a fail-first case per changed index in
    `tb_pc9821_readback_sysports` (expected values from the capture rows; it must FAIL on the
    present OR) and `tb_pc9821_gdc_port_reads` kept; the core re-runs the same binary and its rows
    match the Xe10's.

306. **EGC: a byte access loads the whole VRAM word into the pattern register.** **VERIFIED (HW).**
    **WORK**, low priority. With the pattern-load selector set (ope[9:8] = 10 on a write, 01 on a
    read) a BYTE access loads the whole aligned VRAM word into the pattern register on the Xe10; the
    core loads only the accessed byte. Capture: `XE10L /GVST` (`tools/hwprobe/xe10t/sec_gvst.inc`,
    the "Pattern register rows"), run xe10-auto-2; the rows are `X GVST PAT cfg=...` in its
    `XAUTO/GVST.TXT`, `GVSTS.TXT` and `GVSTS2.TXT` (the PW8..PPRS rows are identical in all three).
    Not yet under `docs/probes/`: copy `GVST.TXT` there as `XAUTO2-XE10-GVST.TXT` first, so the
    bench cites a committed file. Setup: the fill puts byte i of 0x0F00-0x0F0F of plane p at
    p*40h+i; EGC on, access FFF0, fgbg 00FF, MASK FFFF, FG/BG 0. PW8 = `ope 1200` + word store at
    0x0F08 (the first load); then PWB = `ope 1200`, byte store 3C at 0x0F0B; PRB = `ope 3100`, byte
    read at 0x0F0B; the dump is `ope 1000` + a word store at 0x0F04, which writes the pattern
    register to bytes 4-5 of every plane (byte 4 = register low byte). Result, plane 0 (planes 1, 2
    add 40h, 80h): after PW8 bytes 4-5 = 08 09; after PWB 0A 0B; after PRB 0A 0B (PRC, the word read
    at 0x0F0A, also 0A 0B; PWC at 0x0F0C 0C 0D). So the byte at 0x0F0B (odd, the high half of the
    word at 0x0F0A) loads the low byte 0A as well. Byte 0x0F0B reads back 0B after PWB (plane 0 byte
    0xB of the row). NP2kai loads one byte only, `ext = EGCADDR(addr & 1)` (`mem/memegc.c:1084-1110`
    read, `:1127-1150` write), as the core does, so NP2kai is no source for this. Core now:
    `pc9821_egc.sv` `patreg_new` keeps the other half,
    `unit_ext ? {dq_b, pr_b[7:0]} : {pr_b[15:8], dq_b}` (:459-461 `wire [15:0] patreg_new = !lat_b ? pr_b :`),
    instead of the word `dq_w` (:306 `wire [7:0] dq_b = lv_b[{unit_lane, 3'b000} +:` holds `dq_b`,
    `dq_w` is the aligned word of the same `lastvram` plane, already used for `unit_word`); the
    reference model
    `tests/pc9821/pc9821_egc_ref.sv` (:666 `patreg[p][8*ext +: 8] = mem[p][page][off &`,
    :716-718 `patreg[p][8*ext +: 8] = mem[p][page][off &`, :757-759 `patreg[p] = lastvram[p];`)
    copies one byte the same way and must change with it. Second part: in ope_mode 10 (`ope` bits
    12:11 = 10) with fgbg selector 00 the core's byte path writes the shifter output (`byte_data_b`,
    `src_b`), where the word path writes the pattern register (`patreg_data_b`, which the dump
    itself relies on); after PWB the core leaves 0F at 0x0F0B and the machine leaves 0B, the
    pattern's high byte. The rows are consistent with "the byte store writes the pattern byte" but
    would read the same if the store wrote nothing; which of the two the machine does is not
    established (see open question). Effect: byte-wide EGC code that loads the pattern from VRAM
    reads a half-stale pattern; word-access code (most games) is unaffected. **Done when:** (a) a
    byte write under ope[9:8] = 10 and a byte read under ope[9:8] = 01 (compare read, ope 3100) set
    the pattern register's word from the aligned VRAM word of every plane that latches today (a
    compare read all four, a normal read the selected PAT plane; the selection stays as
    `EGCREAD.CSV RD17_P_*`, `RD02_PAT_S*` have it); (b) a fail-first case in
    `tb_pc9821_egc_mask_pattern` (or a new bench) with the fill above: PWB then dump gives bytes 4-5
    = 0A 0B on each plane and 0x0F0B = 0B; PRB then dump gives 0A 0B; PW8 08 09 and PRC 0A 0B stay;
    the expected values are the capture rows, not the RTL or the ref model; the ref model is changed
    with the RTL and `tb_pc9821_egc_compare`/`_conformance` (NP2kai-derived vectors for byte pattern
    loads) must be checked for rows that now differ and annotated as machine-over-NP2kai, not
    silently regenerated. Open: whether a byte store in pattern-write mode writes the pattern byte
    or is suppressed; a probe row would store a byte whose pattern byte differs from the destination
    (the fill gives 0B vs 0x0F0B = 0B, so it does not tell): load a pattern word of 0A0B from
    0x0F0A, then byte-store at 0x0F05 (original 05) under ope 1200 and read back 0x0F05; 0B =
    pattern byte written, 05 = suppressed, 0F-like shifter data = as the core. Add it as a `/GVST`
    PAT row (PWD) if the owner wants the second half closed.

311. **uPD7220 commands the GDCs drop: RDAT, RESET, ZOOM's display zoom, VECTE's T and combined
    figure types.** **WORK** (RESET) / **CAPTURE-PENDING** (RDAT's data, ZOOM DISP, VECTE T). (a)
    RDAT (0xA0-0xBF): `src/pc9821/video/pc9821_gdc2.sv` takes it into the WRITE-family arm
    (`(p_din & 8'h60) == 8'h20`), whose draw never fires (`(gdc2_wcmd & 8'hE4) == 8'h20`), and its
    read-back queue loads only for 0xE0 and 0xC0 (the `case (p_din)` after `if (p_cmd)`), so 0xA2
    returns no data; `src/pc9821/video/pc9821_crtc.sv` (the master) has no read path either (the
    text GDC never reads VRAM; only the graphics GDC matters). NP2kai takes 0xA0 into the same arm
    (`io/gdc.c:275`; `CMD_READ` is unused, `io/gdc_cmd.h:28`). MAME reads DC+1 words from EAD along
    DIR into the FIFO as low then high byte (type 0, 0xA0), low only (type 2, 0xB0) or high only
    (type 3, 0xB8; type 1 invalid), at most 14/15 FIFO bytes, and sets DATA READY
    (`src/devices/video/upd7220.cpp:1537-1545`, `rdat` :483). The Xe10 answers RDAT with data
    (`docs/probes/gdc-conformance/xe10-2.5MHz/GDCRDAT.CSV` STEP_DIR0, `GDCRDX.CSV`; the core's rows
    under `mister/` read 00), but the bytes do not match the probe's wiring hypothesis (`match=0`),
    no status sample shows bit 0 (status0 04/24/44/64 only), the CURD read after each row errors
    (`ERR-1`), and the suite did not record the VRAM it read, so which words come back in which
    order is open. What the rows do show: `GDCRDX.CSV` word reads start `2D-70` for every DIR at
    DC>=1 and end in the same pair across DIR (DC=15: `00-05`; DC=16 adds a DIR-dependent pair then
    `CC-86`), while the words between differ per DIR (DC=2: `5A-41`, `4B-0B`, `8F-E4`, `20-C6`,
    `86-56`, `29-FC`, `E3-14`, `4A-35` for DIR 0-7); DC=0 returns `00-00`. Whether the first and
    last words are VRAM or stale FIFO bytes is open. RDAT_ABORT (STRICT PASS): a new command aborts
    unread data. (b) RESET 0x00/0x01/0x09: `pc9821_crtc.sv` only ends the current command
    (`// RESET: the uPD7220 datasheet clears the FIFO and blanks the display; not modelled.`),
    `pc9821_gdc2.sv` has no arm for it, and both drop the eight SYNC-format bytes that may follow.
    MAME clears EAD, MASK, the FIFO and a draw in progress, blanks the display except on RESET3 and
    loads the bytes as a SYNC block (`upd7220.cpp:1214-1266`); NP2kai treats RESET as a no-op
    (`io/gdc_cmd.tbl:10`). On the Xe10 a RESET ends a draw: `GDCRESET.CSV` RESET_DURING_DRAW status
    6E (drawing, bit 3) to 60, then 64 and 24 samples with bit 3 clear for the rest of a 4096-pixel
    zero-pattern FIGD, and RESET_RECOVERY (STRICT PASS) reads EAD 08123 after the BIOS restores the
    interface. The FIFO-clear and display-blank effects, and what RESET does to EAD and MASK, have
    no Xe10 row (RESET_PARTIAL_FIGS only shows status 24 to 64 and 32 samples of 24). (c) ZOOM
    (0x46): `pc9821_gdc2.sv` keeps `p_din[3:0]` (`RCV_ZOOM: gdc2_zoom <= p_din[3:0]`, the drawing
    zoom) and drops the DISP nibble, which MAME applies by drawing each display line DISP+1 times
    (`upd7220.cpp:1361`, :1860, :1901); NP2kai drops it too (`io/gdc_sub.c:317`, `& 15`). (d) VECTE
    with FIGS type bit 4 (T) or several type bits: `pc9821_gdc2.sv` picks one figure by priority
    (`f_ntype_w`), so T alone plots one dot; NP2kai runs every set type bit in turn (0x08 line, 0x10
    T, 0x20 arc, 0x40 rectangle), T as a patterned D-dot run
    (`io/gdc.c:211-225`, `io/gdc_sub.c:301`); MAME draws types 0/1/4/8 only
    (`upd7220.cpp:1509-1520`); item 261's captures have no such rows. Software: none known; NP2kai
    lacks (a)-(c), so a title tested on it does not depend on them. MAME's RESET comments name two
    other PC-9801 titles (`upd7220.cpp:1225`, :1234: a BIOS-startup DMAW and a RESET without SYNC
    reprogramming). **Capture needed (a, c, d):** a new probe `tools/hwprobe/gdcrdat/`, modelled on
    `tools/hwprobe/gdcfig/` (a byte stream replayed through 0xA2/0xA0 with status waits; run on the
    core first, then on the Xe10 with the SAME binary; raw output under `docs/probes/`). Section 1,
    RDAT: GRCG off (`out 0x7C,0`), page 0, fill plane 0 (A800) from the CPU with 64 words whose
    bytes are all distinct (low = 2i, high = 2i+1, i = 0..63) and log the fill; CSRW (0x49) to word
    0x20 of that plane, ZOOM 0, FIGS (0x4C) with P1 = DIR (0..7), DC = n-1; then RDAT 0xA0 (word),
    0xB0 (low), 0xB8 (high); after the command byte poll 0xA0 up to 65536 times per byte for status
    bit 0, log (status before, polls until bit 0, byte read, status after) for DC = 0, 1, 2, 5, 6,
    7; then CSRR (0xE0) and log EAD to see where the address ended, then the same with the pitch
    word 0x28 and an unread tail (new command at once). Run it also with plane 1 (B000) holding a
    different pattern. Section 2, RESET: queue a FIGD of a long pattern, then 0x00; send 0x09
    followed by 8 SYNC bytes and CSRR/status; send 0x00 with 3 FIGS bytes already queued, then a
    clean command, log the bytes CSRR returns; log status bit 6/5 and the picture (display blank?)
    after 0x00 and 0x09 by eye. Section 3, ZOOM: fill the plane with a 16-line ruler (line n = a
    distinct pattern), ZOOM 0x46 + 0x10, then 0x30, then 0x00; photograph the screen each time.
    Section 4, VECTE: FIGS P1 = 0x10, 0x18, 0x28 (and 0x38) with DC/D set and a TEXTW pattern of
    0xF0F0, FIGD; `gvdump` the plane (`gdcfig_gen.py` already emits FIGS/FIGD streams to extend).
    Results: bit 0 seen with a byte stream in VRAM order (word i at EAD +/- stepped by DIR) means
    the GDC queues VRAM words low/high with DATA READY, so the core's queue follows MAME; bytes that
    never match VRAM (or bit 0 never set) mean the answer is a stale/other source and the core must
    reproduce the captured bytes, not MAME's; display lines repeated 2 or 4 times means DISP is
    honoured and the display path repeats each graphics line DISP+1 times, unchanged means close as
    not honoured; a T row that draws a patterned run (or combined bits that draw both figures) means
    NP2kai's behaviour is right, a single dot or one figure means the priority pick is the
    hardware's, and the core stays. **Done when:** (RESET, WORK) a bench drives 0x00/0x01/0x09 into
    the graphics GDC mid-FIGD and mid-parameter and expects the draw to end (status bit 3 clear, no
    more VRAM writes), the FIFO to empty, the stale parameter bytes not to execute, and for 0x09 the
    eight bytes to load as SYNC, with the draw end checked against GDCRESET RESET_DURING_DRAW and
    the rest against MAME `upd7220.cpp:1214-1266` (EAD and MASK cleared there are MAME-only until
    captured); fail-first against today's RTL. (RDAT, after capture) the GDC queues the captured
    bytes and DATA READY per the new rows, with a bench whose expected bytes are the capture's over
    the same VRAM fill. (ZOOM DISP, VECTE T) benches from the photographs and the plane dump, or the
    item's part closed as not honoured with the capture committed.

312. **Mode flip-flop 1 (port 0x68) bits 3 and 5: the 8x8 ANK font and KAC.** **WORK** (bit 3) /
    **CAPTURE-PENDING** (bit 5). `pc9821_crtc.sv` latches both bits (data 06/07 and 0A/0B; reset
    `mode1 <= 8'h98`) and reads them back (`io_dout_r = {1'b0, mode1[6:0]}`), but nothing else reads
    `mode1[3]` or `mode1[5]`. The Xe10 reads 0x68 = 0x18 at power-on, bit 3 set
    (`docs/probes/KIT1-XE10-CFGWR.TXT`, the `MODE68` rows). **Bit 3**: SET selects the 8x16 ANK
    font, CLEAR the 8x8 one. NP2kai: `vram/maketext.c:261-272` (set: `0x80000 + code<<4`; clear:
    `0x82000 + code<<4` and `curx |= multiple`, `multiple` :162 is 0x20, the line doubling, only
    while the bit is clear and `crt15khz & 1` is 0), the CG window `io/cgrom.c:22` (clear:
    `+0x2000`); MAME `nec/pc9801_v.cpp:89` (`FONTSEL_REG` 3 = bit 3; 16 rows when set, else 8),
    :95-99 (clear and C/R line count >= 16: 8x8 doubled),
    :249 (`m_char_rom[tile*size + FONTSEL*0x800 + row]`) and `nec/pc9801.cpp:281-284` (the CG window
    reads the same two areas). The real FONT.ROM holds the 8x8 ANK at `[0x0000:0x0800]` (256 x 8
    bytes; 'A' = `18 24 42 7E 42 42 42 00`) and the 8x16 at `[0x0800:0x1800]`, checked on the Xe10
    dump. Core now: the text fetch (`ank_rd_addr = fetch_fo ? {code_lo_r, f_raster[3:1]}`,
    `pc9821_crtc.sv`) and the CG window (`cg_ank_win_addr`/`cg_ank_port_addr`, `pc9821_cg.sv`)
    always read the 8x16 block RAM `u_ank`, which `tools/pack_layout.py` fills from
    `FONT.ROM[0x800:0x1800]` only (the 0x80000 region holds the whole FONT.ROM, 8x8 included, so the
    pack needs no change; the RAM load and its size do). NP2kai's BIOS sets bit 3 only for DIP SW
    1-1 clear (`bios/bios18.c:143-147`, `crt = crtdata + 2`, the 15 kHz table), a mode the core
    lacks (Known issues), so only a program that writes 0x68 = 06 itself reaches it. MAME's comment
    names two titles that run 8x8 text with C/R >= 16 in 24 kHz mode (`pc9801_v.cpp:92-94`); the 8
    raster case's doubling is unmeasured on the Xe10. **Bit 5 (KAC, dot access)**: two readings
    disagree. NP2kai: while set, `gdc.bitac = 0`, so every text cell is taken as a one-byte ANK code
    (`io/gdc.c:447`, `vram/maketext.c:259`), unless its `uPD72020` option is on; `bios18.c:157-158`
    sets it for INT 18h AH=0Ah mode bit 3. MAME: the text path does not read it; the CG window uses
    `!KAC` as bit 12 of the font offset for codes 0x56/0x57 and in the 0xA9 font read
    (`pc9801_v.cpp:418`, :495; `pc9801.cpp:298`, :322), with the comment "HACK: don't know yet how
    KAC works" (`pc9801.cpp:310`). Which the Xe10 does is not captured. Software: none known for
    either bit. **Test (Xe10, extend `tools/hwprobe/txtmode`, a new state after the seven; same
    binary on the core first):** with the standard 25-line screen, TRAM holding ANK text, a kanji
    row and a JIS row with attribute bytes, (a) `out 0x68,06` (bit 3 clear), hold 450 VSYNCs,
    photograph; `out 0x68,07`, restore; (b) `out 0x68,0B` (KAC set), hold, photograph,
    `out 0x68,0A`; (c) with each setting read the CG window: write 0xA1 = 0x41, read 0xA9 for line
    0..15 (and for 0x2056 with 0xA5 = 0 then 1), log the bytes. Results: (a) 8x16 glyphs unchanged
    means the bit does nothing at 24 kHz (keep the core, close the bit-3 text half; the CG bytes
    still decide the window); 8x8 cells doubled means NP2kai/ MAME; a different height or garbage is
    a new fact to implement from the photograph; (b) kanji kept means MAME (bit 5 does not touch
    text); kanji replaced by ANK-per-byte pairs means NP2kai. **Done when:** the 8x8 ANK rows
    (`FONT.ROM[0:0x800]`) are loadable into the ANK block RAM and the text fetch and CG window
    select them while `mode1[3]` is clear, with a fail-first bench whose expected rows are the real
    FONT.ROM bytes for 'A' (8x8: `18 24 42 7E 42 42 42 00`, each row doubled when the cell is 16
    raster lines; 8x16 row 0 `00 00 00 08 14 22 41 41 41 41 7F 41 41 41 00 00` from
    `[0x0800+0x41*16]`, same dump) and the NP2kai/MAME layout above; and the Xe10 capture above is
    taken and bit 5 follows it (or is closed as not honoured) with a fail-first bench built from
    that capture.

327. **CSRR answers five bytes; the Xe10 answers three.** **WORK.** After the master GDC's CSRR
    (0xE0), the core's read-back queue holds five bytes, as NP2kai's `gdc_cmd.tbl` row does
    (`pc9821_gdc2.sv`: CSRR answers {CSRW0, CSRW1, CSRW2&3, 0, 0}). The Xe10 reads three and then
    the empty FIFO's FF: `docs/probes/XAUTO2-XE10-RAST2.TXT` `CSRR_RAW ... d=75 03 00 FF FF FF FF FF`
    against the core's `d=75 03 00 00 00 FF FF FF`
    (`docs/probes/core/XAUTO2-CORE-RAST2-rc-ccfd6d047-s1.TXT`), and
    `docs/probes/KIT2-XE10-TXTMODE.TXT` reads `00 00 00 FF FF`. The two extra bytes keep DATA READY
    (status bit 0 of a FIFO read) and the next read's value different from the machine; a driver
    that drains the queue until FF reads two more zeros. No title is known to depend on it.
    **Done when:** CSRR queues three bytes in `pc9821_crtc.sv` (the master's read-back queue), with
    a fail-first row in `tb_pc9821_gdc_port_reads` whose expected bytes are the capture's.
