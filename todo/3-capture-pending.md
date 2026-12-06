# 3. Capture-pending hardware questions

A software model exists, but no machine measurement settles it, and the answer would change
what a guest observes. Each item names the measurement. Probes are in `tools/hwprobe/` (a
missing probe has to be written; run it on the core first, then on the machine).

26. **GDC SCROLL partition walk past partition 2.** **CAPTURE-PENDING.** No Xe10 capture shows a
    graphics SCROLL block with partitions 3 and 4 or a block whose lines sum to less than the
    screen. The core walks partitions 1 -> 2 -> 3 -> 4 -> 1 until the raster is full
    (`src/pc9821/video/pc9821_gdc2.sv`, the `w_nstart`/`w_nlines` muxes
    `(w_part == 2'd2) ? v_gstart4 : v_gstart1` and `w_part <= w_pk2 ? 2'd0 : w_part + 2'd1`; the
    four fields are `g_start_w`/`g_lines_w`/`g_im_w` from the 16 PRAM bytes), as NP2kai does
    (`vram/makegrph.c:369-381`, `while(1)` over `grphput_indirty0(&mg, 0/4/8/12)`, returning only
    when `mg.liney >= dsync.grphymax`, line 163). MAME differs twice
    (`src/devices/video/upd7220.cpp:1875-1881`): `update_graphics` stops at area index 3
    (`if (area >= 3 && !force_bitmap) break;`, "according to documentation only areas 0-1-2 can be
    drawn in bitmap mode", while "pc98:steamhea wants area 3"), and it does not repeat from area 0
    ("documentation suggests that it should repeat from area 0, needs real HW verification (no known
    SW do it)"). So the wrap and partition 4 are NP2kai-only; the core follows the higher-ranked
    reference in the evidence order only by default of any capture. Software affected: none known
    (MAME's comment says no known title relies on the wrap; a title with partition 4 is steamhea in
    MAME's own list). The bench pinning the core's walk is `tests/pc9821/tb_pc9821_gdc2_scroll.sv`
    section 10b (four 50/100-line partitions, partition 1 again from raster 300; expected values
    from the NP2kai model, not hardware). **Test (Xe10):** no existing probe sends SCROLL to the
    graphics GDC (`txtmode` does four partitions on the master/text GDC only; `gdcfig`/`gvdump` draw
    and dump but never scroll). Write `tools/hwprobe/gscroll` (same skeleton as `gdcfig.s`: INT 18h
    AH=42h CH=C0h, AH=40h, GRCG off `out 0x7C`, `out 0xA6` 0, fill plane B `0xA8000` so line L holds
    the byte `L mod 7 + 1` across its 80 bytes and plane R a bar whose x position is L mod 64, so
    every GDC line is identifiable in a photo), then through `0xA2`/`0xA0` (wait status bit 1 FIFO
    FULL clear before each byte): CSRFORM `0x4B`,`0x00` (lr = 1); SCROLL `0x70` with 16 bytes, start
    words 0, 4000, 8000, 12000 decimal (line*40: lines 0, 100, 200, 300), each length word = (50 <<
    4) | (im << 14) with im = bit 2 of 0000:054D as the BIOS builds it (clear on the 2.5 MHz strap,
    so PITCH stays 40); START `0x0D`. Hold each state until a key. Run sequence: S1 as above (four
    partitions summing to 200 lines); S2 the same with lengths 100 each (partitions 1-4 fill the
    screen exactly, shows whether partitions 3 and 4 are drawn at all); S3 partitions 1 and 2 only
    with lengths 50 and 50 (the rest of the screen). Record by photograph or capture-card frame,
    rows 0-199 and 200-399 per state; the bench's `check_at_line` rows map directly. Run it on the
    core first, then the SAME binary on the Xe10, as `tools/hwprobe/README.md` requires, and commit
    the photos and a row table under `docs/probes/`. **Results:** S2 shows bands P3/P4 and S1 rows
    200-399 repeat P1..P4 = the core is right, add the capture to bench 10b as its expected value;
    S2 shows P3/P4 black or P2's data = partition 4 (or 3) is not drawn in graphics, remove it from
    the planar walk (MAME's `break` case) and flip 10b first; S1 rows 200-399 black, held on the
    last partition or repeating partition 4 = the wrap is wrong, change `w_nstart`/`w_nlines` for
    `w_part == 2'd3` to the observed behaviour and add a fail-first row per observed band. **Done
    when:** the capture is committed and section 10b's expected values come from it (the bench fails
    on the core before any change the capture requires and passes after).

28. **`0x043F` read-back encoding, and the writes that freeze the machine.** **CAPTURE-PENDING.**
    Core now: `pc9821_iobus.sv` answers `hit[HX_043F]: lane_rdata = 8'hC4;` for every value and
    history (the write side decodes only the 0x2 nibble for the EMS window and the 0xE nibble for
    the bank, `next_ems_state` / `next_bank_043f`); no bench pins a read other than the as-found
    `C4`. Machine: the read is value-dependent but under-determined. `docs/probes/EMS.TXT` (probe2
    sec_ems, writes with NO put-back between them): `20`,`20`, `80`,`82`,`C4` read back
    `C4 C4 C5 C7 CB`; `docs/probes/SHADOWW.TXT` lists `043F=5A -> C8` (a written 5A and the read).
    The kit-2 sweep `docs/probes/KIT2-XE10-RISKY-43F.TXT` (RISKY `/43F`, a put-back of `043F <- 20`,
    `043D <- 02` after each row) read `20`/`21`/`24`/`25` -> `C4` and `22` -> `C5` (`R43F 22 C5 C5`,
    line 9), each with the F8000 ROM window and the B0000 word unchanged and `C4` after the
    put-back. So after a put-back the same value gives `C4`/`C5`, while the unrestored EMS.TXT chain
    reaches `C7`/`CB`: the read may depend on the earlier writes (a latch of written bits), not only
    the last value. Low nibble seen so far: 0x20->4, 0x22->5, 0x80->5, 0x82->7, 0xC4->B, 0x5A->8;
    the rule is NOT known (no reference models a 0x043F read: NP2kai
    `io/epsonio.c:51` `epsonio_o043f` is write-only (Epson bank-I/O enable), MAME `pc9801.cpp:809`
    maps 0x043F write-only with `cbus_43f_bank_w` handling only `(data & 0xf0) == 0x20`, qemu
    `pc98-mem.c:684-701` the 0x20/0xE0 writes). The writes `23` and, resumed, `26` froze the machine
    (`ROW 43F 23` has no `R43F` line, `ROW 43F 26` is the file's last line); both needed a power
    cycle (a video of the run shows only the step banner). The core never freezes
    (`docs/probes/core/KIT2-CORE-RISKY-43F.TXT`); a freeze is not modelled. Affected software: none
    known (firmware writes only 20/22/80/A0/C4/Ex, and the first-touch read is `C4`). **Xe10 test:**
    run `tools/hwprobe/risky` `RISKY /43F /O <the kit-2 file>` again from plain DOS after a power
    cycle. The sweep order is nibbles 2, 8, E, A, C, 0, 1, 3-7, 9, B, D, F (`risky.s` `ord43f`), and
    the resume reads the last `ROW 43F vv` in the file and continues AFTER it, so 23 and 26 are
    skipped automatically and the run starts at 27. Each further hang costs a power cycle and a
    re-run with the same file; the file's last ROW is the hanging value. Record per row
    `R43F vv r1 r2 f8w f8sum b0w | put-back read`. Then add and run a second section (a new
    `/43FSEQ`, same file format) that repeats the EMS.TXT chain WITHOUT the put-back, reading 0x043F
    after each write: `20 20 80 82 C4`, then `80 82 80`, `22 80 22`, `A0 80`, `E4`, `C4 C4`, and
    each of 80/82/A0/C4 alone after a `20`, with `r1`,`r2` (twice-read) per step and a final
    `043F <- 20`, `043D <- 02` put-back. Meaning: if the sequence reads differ from the same value
    after a put-back, the read is a latch of written history (model a write-accumulated register);
    if they match the sweep, the read is a pure function of the last write (tabulate it); a hang
    value in the 8x/Ex/Ax/Cx nibbles changes the ordering risk for the rest and is reported as such.
    **Done when:** the sweep and the sequence section have run on the machine and their captures are
    committed under `docs/probes/`, the read-back rule (or the explicit table for the values taken,
    hung values listed as not taken) is implemented in `pc9821_iobus.sv`, and a bench in
    `tests/pc9821/` asserts every captured read (including the EMS.TXT chain `C4 C4 C5 C7 CB` and
    `22 -> C5`) against the capture rows, failing on the constant `C4` before the change.

31. **`0xE0000` answering nothing: a DMA write in the digital mode.** **CAPTURE-PENDING.** The CPU
    reads are measured and modelled: in the digital (8-colour) mode `0xE0004` reads `FF` and a store
    there does not read back (`docs/probes/DMAROUTE-XE10.TXT` P4, V1: `ORIG=PRE=POST=FFFFFFFF` in
    the as-found mode), `0xE0000` reads `FF FF FF FF` (`docs/probes/VRAM2.TXT`), and in the
    16-colour mode it is a plane
    (`docs/probes/XE10Y-XE10-K3M.TXT:27`, `m16_wr=AA55FF00 m16_rb=AA55FF00`); NP2kai agrees
    (`i386c/cpumem.c:585-591`, `memnc_*` installed at `0xE0000` when `VOPBIT_ANALOG` is clear;
    `memnc_rd8` returns `0xff`, `memnc_wr8` does nothing, `cpumem.c:344-380`). NP2kai's DMA writes
    through the same handler table (`mem/dmax86.c:32` `MEMP_WRITE8`), so a digital-mode DMA byte is
    dropped there. The core does the same:
    `pc9821_memory_map.sv:181` `e_plane_nc = dv[3] && dv[16] && !pegc_256 && !mode2_16color`,
    instantiated for the CPU and for the DMA
    (`pc9821_memory_subsystem.sv:399` `.e_plane_nc(dma_map_e_nc)` and
    `:550` `.e_plane_nc(map_e_plane_nc)`); `tb_pc9821_e_plane_mode` and `tb_pc9821_dma_route` (lines
    569-589) assert the drop and the `FF` read. Open: (a) no capture has a uPD71071 DMA write to
    `0xE0004` in the digital mode (P4's DMA run is made in the 256-colour state, where `0xE0004` is
    the PEGC bank register; K3M does no DMA); (b) the claim that a digital-mode store, CPU or DMA,
    leaves the plane RAM underneath untouched is itself unmeasured: P4's V1 can only show that the
    read answers `FF`, not whether the byte went into the plane. Affected software: none known (a
    program DMAing into `0xE0000` with the 8-colour mode on). **Test (Xe10):** extend
    `tools/hwprobe/dmaroute/dmaroute.s` with a state `ST_C16` (`out 0x6A,0x01`, FF2 num 0, the
    16-colour select; restore with `out 0x6A,0x00`, set/restore in `set_state`/`to_normal`) and a
    case `D4`: `CASE nm_d4, ST_NORMAL, 0xFF, 0xFF, 4, 3, 0xE000, 0x0004` with views `ST_C16` at
    `E000:0004` (V0, reads the plane), `ST_NORMAL` at `E000:0004` (V1, the digital window), then
    `ST_C16` again. The per-run prefill must be written in the 16-colour state first (so the plane
    holds known bytes `P`), then the state is set to normal (digital) and the transfer runs:
    XFER=CPU (`rep movsb` of the sector's first 4 bytes) and XFER=DMA (the existing channel-2 FDC
    READ DATA run, count 3, DA from `USING DA=`), then POST reads V0 in the 16-colour state and V1
    in the digital state. Run it on the machine and on the core (same `.com`), disk in drive 0 or 1
    (`RUNDMA.BAT`), `dmaroute_decode.py` extended with the D4 rows. Record per XFER: V0 POST (plane)
    and V1 POST (digital read). Results: V1 `FFFFFFFF` and V0 POST == `P` for both XFER = the core's
    model (store dropped, plane untouched), nothing to change; V1 `FFFFFFFF` and V0 POST == the
    sector bytes for CPU and DMA = the digital store reaches the plane (item (b) is wrong for both
    masters; change `e_plane_nc` to a write-through with a read of `FF`, in the CPU's and the DMA's
    instance); V0 POST differs between CPU and DMA = the DMA path alone diverges (route the DMA
    instance differently). V1 other than `FF` would contradict P4 and means the state was not
    digital (check the `0x9A0_04/07/08/0A` FOUND line). **Done when:** the D4 section of the Xe10
    capture is committed under `docs/probes/` and a `tb_pc9821_dma_route` step asserts the measured
    V0/V1 for the DMA write, failing before any change the capture demands (expected bytes from the
    capture, not from the RTL); if the capture equals the current model, the step still pins the
    plane-untouched read-back.

35. **`0x989x`: bits 0-2 of the latch.** **CAPTURE-PENDING.** 0x9892 and 0x9894 each latch bit 3
    from a write whose high nibble is 0 (`docs/probes/KIT2-XE10-RISKY-989.TXT`: 08 reads F8, 55, AA
    and the put-back F0 are ignored; the POST's bit-3 branch clears it with 00, BANK4@0x4AF5;
    `pc9821_iobus.sv` `r9892_b3`/`r9894_b3` (read `{4'hF, bit3, 3'b000}`; write
    `if (lane_wdata[7:4] == 4'h0) r989x_b3 <= lane_wdata[3]`), `tb_pc9821_iobus`). Bits 0-2 read 0
    always: only 00 and 08 were taken, and the firmware's clock path writes the table's low nibble
    to 0x9892 and 08-0F to 0x9894 (BANK4@0x1C75-0x1C99). Not captured: a clear by 00 from the set
    state (the capture's 00 rows ran from an already clear latch, and the put-back F0 is ignored, so
    the capture ends with 9892 = 9894 = F8; the clear is only the POST's), any value with low bits
    set, any value with a non-zero high nibble and bit 3 set (18) or clear (80) against the opposite
    latch state. A guest that writes 08 to 0x9894 sends the next POST through the clock branch (00,
    00, 98E0 <- 05, `out 0xF0`, then a normal POST); that reboot is not run on the core. Software
    affected: none known (only the ITF/POST touches 0x989x; no NP2kai or MAME model of 0x9892/0x9894
    exists in the reference trees). **Xe10 test:** extend `tools/hwprobe/risky/risky.s` `item_989`
    (today: patterns `pat989` = 00, 55, AA, 08 per port in `p989` order, then the as-found put-back,
    all five ports read after each write and a timed CPU loop) with a second sweep `/989B`, same
    ROW/W989 line format so `risky_decode.py` and the `docs/probes/KIT2-*-RISKY-*.TXT` naming still
    apply, one port per run, a power-cycle after each. Per port (9892, then 9894 in a separate run;
    never leave 9894 bit 3 set at exit): write 00 and read all five (baseline F0), then 01, 02, 04,
    07, 0F, 10, 18, 80, 88, FF each preceded by a 00 write (latch clear), then from the set state
    (write 08 first) 80, 88, 07, 00, and 0F then 00. Record the five reads after every write and the
    loop ticks. Always finish with 00 written to the port (high nibble 0, so bit 3 really clears),
    not the as-found F0 put-back. Outcomes: 01/02/04/07 read F0-F7 = bits 0-2 latch, the core's
    constant 0 is wrong; 0F = F8 only = the core is right on the low bits; 18 reads F8 = the
    high-nibble gate is wrong (the latch takes bit 3 whatever bits 7:4); 18 F0 and 80 from the set
    state leaves F8 = the gate is right; 00 from the set state reads F0 = the clear is a plain
    write; 98E0 or loop ticks moving after any row = a write that is more than a latch. **Reboot
    test (separate run, last):** write 08 to 0x9894 only, `out 0xF0` or reset, film and record the
    next POST (clock branch: the 00, 00, 98E0 <- 05 sequence, then a normal POST), then confirm the
    following boot is normal and 9894 reads F0; run it on a card with the same binary afterwards.
    **Done when:** the capture above is committed under `docs/probes/` and `tb_pc9821_iobus` carries
    one row per captured value (expected reads from the capture rows, not from the RTL) that FAILS
    on the current RTL for any value whose capture differs, and the reboot after `0x9894 <- 08` has
    been run on a card and its POST path matches the capture (or is recorded as a divergence).

82. **Xe10 I/O timing: the EGC file's even read and the `out` side.** **CAPTURE-PENDING.** The OSD's
    I/O timing field (Fast, the default, or Xe10) is decided and built. Now: `pc9821_iobus.sv`
    `io_access_cycles`, Xe10 arm, prices every port 0x04A0-0x04AF as
    `wr ? IO_NS_FAST_W : !portnum[0] ? IO_NS_EGCF_HI : IO_NS_SLOW_R` (5990 / 792 / 318 ns) whatever
    the guest wrote to 0x6A, 0x7C or 0xA6; a 16-bit access pays one class; `IO_XE10_CPU_CYC = 16'd8`
    clk_sys is taken off every class (the core CPU's own share of an `in al,dx`,
    `docs/probes/core/IOT-CORE-XE10-SPEED.TXT`). `tb_pc9821_io_latency_profile` pins
    `NS_EGCF_HI = 5990` (line 24, checked at line 205). The table is the net_ns of the XE10T /IO
    rows (`docs/probes/XE10T-XE10.TXT`).

    (a) **The even read's two answers.** XE10T, EGC off
    (`gfx_off`, `tools/hwprobe/xe10t/sec_gfx.inc:178` `gfx_off:`: `0x6A` <- 07, 04, 06, `0x7C` <- 0,
    `0xA6` <- 0): `R8_04A0` and `R8_04A2` read 5989.1 ns net
    (`XE10T-XE10.TXT:322`, `:326`), `R8_04A1` 791.5. XE10T `/EGC`, EGC on (`egc_on`: `0x6A` <- 07,
    05, `0x7C` <- 80, `0x6A` <- 06, registers written, `access=FFF0`): `EGCREGR`, an `in ax,dx` at
    0x4A0, reads 5989.1 ns net (`XE10T-XE10.TXT:214`), the same as the byte read: the word read at
    0x4A0 is one class in both states (the EGC-off word read returned `FFFF FFFF`, untimed,
    `docs/probes/KIT1-XE10-W4A0.TXT`; item 154's freeze was the 0x4A0/0x4A1 byte alternation, not
    the word). The older ioprobe capture reads the even ports at 8.6-9.4 us
    (`docs/probes/IO.TXT:90-132`, artic less its control: 4A0 9.24, 4A2 9.35, 4A4 8.74, 4A6 9.35,
    4A8 9.1, 4AA 9.35, 4AC 8.61, 4AE 9.37 us; the odd ports 0x12D, the generic class) and its other
    rows run 3-5 % above XE10T. Where the two runs differ in state: ioprobe wrote `0x6A` <- 00,
    `0x7C` <- 00 and `0xA6` <- 00 immediately before (IO.TXT rows `EGCMODEW`, `GRCGW`, `EGCAPW`) and
    left the BIOS's `0x6A` bits 3 (EGC permit) and 2 (EGC mode) as found; NP2kai's `0x6A` write
    changes one mode2 bit per write, `bit=(dat>>1)&3`, so 00 touches only bit 0, the 16-colour
    analogue (`io/gdc.c:514-526`; query regs 0x07 and 0x08 read bits 2 and 3, `io/gdc.c:1000-1004`).
    XE10T always forces both bits off first. No state line records bit 3 (`STATE` prints q07 q04 q0A
    only). That the permit/mode bits (or the display mode, or the machine's CPU-speed setting that
    session) set the even-read time is a LEAD, not a fact: nothing here shows the register-file read
    depends on them. Software affected: none known (guests write the file; the read-back cost
    matters only to code that reads it).

    **Xe10 test (extend XE10T, same binary on the core first, then the Xe10).** Add an opt-in
    `/EGCF` section to `tools/hwprobe/xe10t/sec_io.inc` (the `/PAL` pattern: opt-in flag, `IOE`
    rows, a flushed `ROW` line before every row, `/FROM` resume). Each state prints a `STATE` line
    that adds q08 (permit) to q04/q07. In each state read, as `IO_R8` rows of 1024, ports 0x4A0,
    4A2, 4A4, 4A6, 4A8, 4AA, 4AC, 4AE in ascending order, each with its control row, plus `W8_005F`
    as a drift check. States, safest first: A = as found (touch nothing first; run `/EGCF` as the
    first section of a fresh DOS boot); B = ioprobe's sequence (`0x6A` <- 00, `0x7C` <- 00, `0xA6`
    <- 00); C = `gfx_off` (reproduces `XE10T-XE10.TXT:322`); D = `0x6A` <- 07 only (permit set, mode
    clear); E = `0x6A` <- 07, 05 (both set), `0x7C` <- 00; F = `egc_on` with `egc_prog` registers
    (reproduces `:214`), then the word row at 0x4A0 in state C; then A again (drift). E and F last:
    no capture has read bytes 4A4-4AE with the EGC on. No 0x4A0/0x4A1 alternation, no row not
    already named. Also run the old `tools/hwprobe/ioprobe/ioprobe.com` in the same session on the
    same card. Record net_ns per state and port (`xe10t_decode.py`, `--emit-expect`) and the
    per-port spread within a state. Meaning: (i) A and B near 9 us, C at 6.0: the time follows the
    0x6A bits; D, E and F say which; the core then needs the 0x6A bits as an input to the class (a
    new class per state, values from the new rows), and the spread across 4A4/4AC shows whether one
    class per state suffices or the table goes per port. (ii) A, B, C all 6.0 and the same-session
    ioprobe now also 6.0: IO.TXT's 9 us came from that session (machine setting, e.g. CPU speed; its
    other rows are also 3-5 % high), XE10T stays the table; state it in `docs/pc9821-port-status.md`
    and close (a). (iii) Same-session ioprobe still 9 us while A, B, C are 6.0: a probe artefact
    (its cli window or shell); XE10T stays the table, the cause stays open but the core is
    unaffected. (iv) E or F differ from C only: the state matters only with the EGC on, the cost
    then is the EGC mode bit alone.

    (b) **The CPU share.** SPEED reads 800.01 / 655.58 ns at 0x02 / 0xA0 on the core against the
    machine's 802.30 / 650.77 (`IOT-CORE-XE10-SPEED.TXT`, `KIT2-XE10-SPEED.TXT`); XE10T's write rows
    land within 0-1 %, its read rows 1.6-7 % (13-28 ns) above the machine (`xe10t_decode.py` against
    `docs/probes/core/IOT-CORE-XE10-XE10T-IO.TXT`; XE10W `/MISAL2`'s aligned word reads show +28.7
    ns). That comparison is NOT same-binary: the machine capture is `sha=bb80c006ddfe967e` (size
    25982, `shell=97AF`) and the core's is `sha=5c94f34129e02155` (size 45520, `shell=5AF1`); the
    decoder refuses it without `--force`, and no machine capture of the 5c94 binary exists. So the
    read gap is not yet attributable to the core's `in` pricing. The same-binary run in (a) settles
    it. (c) **A 32-bit access** is priced as two classes, unmeasured; no row in XE10T reads or
    writes a dword. Add `IO_R32`/`IO_W32` rows only at ports a capture already read at byte width
    and that answer all four lanes harmlessly (0x0000, PIC, and 0x005C, ARTIC, are the candidates;
    which of their odd lanes the machine answers is unknown), run last, `ROW` first.

    **Done when:** the extended XE10T (`/IO` plus `/EGCF`) has run on the Xe10 and, as the same
    binary (identical `sha=`), on the core in Xe10 mode, the machine capture is in `docs/probes/`,
    the explanation of the 6.0 vs 9 us split is written in `docs/pc9821-port-status.md` (or the
    table carries the state-dependent classes with a `tb_pc9821_io_latency_profile` case per state
    that FAILS on the single 5990 ns class and whose expected values are the new capture's net_ns),
    and `xe10t_decode.py MACHINE CORE` (no `--force`) lands every `IO.*` row within one clk_sys
    (11.1 ns at 90 MHz) of the machine, or the remaining read offset is attributed.

    **Xe10 I/O timing: a word that crosses a dword.** **UNVERIFIED (INFERRED).** A word at lanes 1-2
    of a dword is measured and priced (XE10W `/MISAL2`, `docs/probes/XE10W-XE10-MIS2RUN1.TXT`:
    `IOOW_5` one class, `IOIW_1` two classes less 127.1 ns). A word that CROSSES a dword (`IOOW_3`,
    `IOIW_3`, port 4n+3) reaches the iobus as two separate requests (z486 `paging_unit.sv`
    `PG_CROSS_*`), each priced on its own, and nothing marks the second half: the machine's
    `out dx,ax` at 0xA3 is 499.1 ns, the core's two fast-class halves about 610 (the read, 1519.5
    against about 1570, is close). Pricing it needs the CPU to tag the split's second request, which
    is a z486 fork change first (AGENTS.md "The CPU: fork first"). **Done when:** the fork tags the
    second request of a split access, the iobus prices it as the machine does, and
    `tb_pc9821_io_class` holds the `IOOW_3` and `IOIW_3` rows.

94. **Software-DIP store: the machine's post-POST state.** **CAPTURE-PENDING.** Both configuration
    stores are re-seeded from the power-up image on every reset (`tb_pc9821_pram`; the divergence
    from the machine's battery-backed store is recorded there); bank A's `0x851E` stores only bit 4
    and puts the write's other bits on port 0x31 (`docs/probes/XE10CFG-XE10-CFGWR.TXT`,
    `tb_pc9821_msw_hold`). Open: whether the ITF's KANJI CG RAM test leaves code `0x2056` wiped or
    intact. Kit 1 read code 0x2056 rows 0..0xF through the `0xA4000` window (the ITF's own path,
    `BANK4@0x4677`) after a cold power-on, after three RESETs and after software reboots
    (`docs/probes/KIT1-XE10-CG0-USERCG.TXT`, `-CGR1-`, `-CGR2-`, `-CGR3-`, `-CGSW-`,
    `-CGCHK-USERCG.TXT`). Every read was `00`, with no `AA 55`, and identical in every state, while
    codes 0x0156-0x1F56 hold fixed non-zero bytes that do not mirror the software DIPs. The core
    holds its default record there (`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-CG0.TXT`). The
    machine's backup battery was dead for that run (its calendar counted up from zero after
    power-on), so a record lost with the battery may explain the zeros. Kit Z (`XE10Z-XE10.TXT`)
    read DATE and TIME correct, but the later xe10-auto-2 kit's `XE10M /CALSET` refused the as-found
    clock as invalid in both runs (item 201), so no power cycle has yet shown the battery holding.

    The same battery-gated run answers the ITF's saved port table across a reset. At the end of a
    POST the ITF saves a port table into CG RAM from code 0x5610 line 0x20 up (BANK4@0x2136-0x2192)
    and keeps it while its length word (store 0x400/0x401) is non-zero (BANK4@0x1D34-0x1D64); every
    POST's KANJI CG-RAM test (BANK4@0x0076-0x00F4) zeroes codes 0x5620-0x567F, which the table
    crosses, so a core boot after a kept table fails its check (BANK4@0x4741-0x47AD) and installs
    the factory DIP image (BANK4@0x47B2). The core clears the length at every machine reset and
    0x534 reboot (`pc9821_cg.sv` `CG_RESTORE_LEN = 6'd40`, the walk `cg_restore_addr`, driven by
    `cg_record_restore(sdip_seed_pulse)` in `pc9821_system.sv`; trade T82), so the ITF's fast path
    (BANK4@0x1D64 `jmp 0x2329`) is not taken. Kit 1's three RESETs
    (`docs/probes/KIT1-XE10-BOOTLOG.TXT`, `stamp_decode.py`) restart the ARTIC and read 12.6-13.1 s
    at the first AUTOEXEC command, against 13.0 s after each software reboot, so no RESET took a
    fast path, and code 0x1056 line 0x20 held the same fixed bytes in every state
    (`KIT1-XE10-CG0-USERCG.TXT` .. `-CGR3-USERCG.TXT`); with the battery dead the ITF may never keep
    a table, so that run cannot tell the battery's effect from the ITF's rule. Affected software:
    none known; the visible effect is the SET THE SOFTWARE DIP-SWITCH message and the 1M floppy /
    port 0x31 = 73 / 0x881E = DC factory install on every second reset (`docs/bios-setup.md`), and
    the boot time of a reset.

    **Xe10 test (needs a working battery; kit 1's step list is the harness,
    `tools/hwprobe/xe10kit1/mkkit1.py` STEPS).**
    1. Confirm the battery first: set the calendar to a known valid date and time (DOS
       `DATE`/`TIME`, or `XE10M /CALSET`'s valid base set), power off for at least a minute, power
       on, read it back. A calendar that counts on from the set time (not from zero, and
       `XE10M /CALSET` accepts the as-found date) means the battery holds; if it restarts from zero,
       fit a battery and repeat (this also unblocks item 201's TICK row).
    2. Cold power-on, then `XE10CFG /CG` (`xe10cfg_ext.inc`: the user-CG store through the 0xA4000
       window, the record as the ITF reads it, the saved-table length at 0x1056 A5=20 rows 0/1, and
       the saved table from 0x1056 line 0x20 up), then `XE10CFG`, then three RESET-button presses
       each followed by `XE10CFG /CG`, then a software reboot and `XE10CFG /CG`, with the boot-time
       stamps (`stamp`, `stamp_decode.py`) on every boot. A row is a pass only when the captured
       calendar is still valid at each step.
    3. Record per state: code 0x2056 rows 0..0xF (the record), the table length word, the saved
       table bytes, the first-AUTOEXEC time, and `XE10CFG`'s port 0x31, 0x881E and 0x8B1E reads (the
       factory-install signature is 73 / DC). What each result means: (a) the record reads the
       default (non-zero, parity-valid) bytes after a cold boot and after RESETs: the KANJI test
       spares it, the core's default record is right, and a RESET keeps the user's SETUP values, so
       the pram reseed on a platform reset stays only where the 0xF0 / 0x534 path really re-seeds
       (decided by step 3's ports after a SETUP change made before the RESET: repeat with one
       OSD-visible SETUP item changed); (b) the record reads `00` with a good battery: the zeros are
       the machine's own state, and the core's default record there is a divergence to fix (reads
       `00` through the window, with the ITF still installing its tables through the ports); (c) the
       table length is non-zero after a RESET and the first-AUTOEXEC time drops (BANK4@0x1D64 fast
       path): remove the length clear from the reset walk (`CG_RESTORE_LEN` 40 -> 38, T82 closed);
       (d) the length is zero or the time is unchanged after every RESET: the clear is the machine's
       behaviour and T82's "revisit" is retired. If a SETUP change survives a RESET (and a power
       cycle), the machine-reset re-seed of the DIP store becomes a fixed-by-evidence divergence to
       remove (the store must then persist across the reset strobe and be re-seeded only at
       power-up). **Done when:** the battery is confirmed good (the calendar survives a power
       cycle), the run above is captured under `docs/probes/` and the item's two questions are
       answered, with the core changed to match: one fail-first bench in `tb_pc9821_cg_gaiji_record`
       (the restore walk's length cells, expected values from the new capture rows) and
       `tb_pc9821_pram` (a store written before the machine-reset strobe is kept or re-seeded as the
       capture shows), each failing on the current RTL when the capture contradicts it, and T82
       updated or closed.

97. **The `0x0461` window above page 9.** **CAPTURE-PENDING.** Window 0 is 128 KiB at 0x80000, page
    = 0x0461 value, bit 0 not stored (reads back value|1): 0x80000-0x8FFFF names page `sel`,
    0x90000-0x9FFFF page `sel+1` (`pc9821_memory_map.sv`
    `win0_hi = {1'b0, win0_sel} + cpu_addr_raw[16]`, `d_addr = {7'd0, win0_hi, cpu_addr[15:0]}`),
    i.e. physical `page << 16`. **Measured.** Pages 0x00-0x04 and 0x06 are a hole on the real Xe10
    and on the core: FFFF over the window while the memory those pages name holds data, a store
    through it dropped (pages 00 and 01 stored a marker); page 08 the identity
    (`docs/probes/KIT2-XE10-RISKY-461.TXT:5-17` `R461 08 rb=09`, `tools/hwprobe/risky` `/461`; core:
    `win0_hole_page = (win0_sel[7:3] == 5'd0)`, `tb_pc9821_win0_out_of_range`). Pages 0x05 and 0x07
    have no row: the core's hole covers them by extension. Pages 0x0A-0x7F have only the
    single-window rows of `docs/probes/WIN.TXT:146-152` (`PROBE2 /WIN WRITE`, `sweep_window` in
    `tools/hwprobe/probe2/probe2.s`: word at window 0 read, 5AA5 stored, read back, then the marker
    searched in pages 0-0xF at the identity): 0x0A window reads 0800, stores 5AA5 (RAM, not the VRAM
    at 0xA0000; `DMAROUTE-XE10.TXT` cases W1/W2, a DMA lands in the window view only; core
    `win0_ram_page`); 0x0C and 0x0E read FFFF, store dropped; 0x10 reads 1234, stores 5AA5; 0x41 and
    0x7F read 0000, store 5AA5; DMA at 0x10 lands in the window view and not in 0x9F000
    (`DMAROUTE-XE10.TXT` case W3). So 0x10/0x41/0x7F are writable memory, but no row compares the
    window with the direct address `page << 16` (the marker search stopped at page 0xF, hence
    `p=FF`), so "alias of `page << 16`" is QEMU's model (`pc98-mem.c`, cited by the core comment at
    `win0_ram_page`) and not a measurement. NP2kai has no 0x0461 window to compare with. Software
    affected: none known above page 0x0A (the ITF and DOS use 0x08/0x0A/0x0E; `SHADOWW.TXT:216`); a
    driver using a high page as a bank window would see the difference. **Done when:** `RISKY /461`
    is extended to pages 0x05, 0x07 and 0x10, 0x20, 0x7E, and the core follows the rows (a
    fail-first bench for any page that differs, expected values from the capture row, in
    `tb_pc9821_win0_out_of_range` with `guest_ram_bytes` above the page; pages that match change
    nothing but the comment at `win0_hole_page`, which then drops "unmeasured"). **Xe10 test.** For
    each page: `out 0x0461, page` with CLI, WBINVD, read-back; read four window words (8000:0000,
    8000:0400, 9000:0000, 9000:FFFE) and the same four physical words directly through FS (4 GiB
    limit, `unreal_fs`, A20 open and put back as `/43B` does;
    `fs:[page<<16 + 0, 0x400, 0x10000, 0x1FFFE]`; the high half is page+1); then a marker both ways
    at a cell inside the window, saved and restored: (a) store through the window, read the cell
    through FS; (b) store through FS, read through the window. Put 0x0461 back to the as-found 09
    and print the `RESTORE` line. Use the existing `R461` row format plus a `dirfs=` field (the
    current code reads direct words with real-mode segments, so it cannot reach pages 0x10+; the
    marker cell must be a scratch cell inside the page, not this program's own, for pages above
    0x0F). Results: window == direct and both marker directions agree: alias of `page << 16`
    confirmed (core unchanged); window FFFF/stores dropped while direct holds data: a hole like
    pages 0-7 (extend `win0_hole_page` to that page); window equal to a different physical address
    (search the marker through FS): the page decode differs (record the mapping, change `d_addr`);
    window reads FFFF at a page past installed RAM (page 0x7E may exceed it; record the installed
    size): open bus, which the core already gives when `addr_ge_ram` (`tb` A6, page 0x20 past RAM).
    One item per run, a power-cycle after it, as the other `risky` items.

99. **Machine settings the OSD cannot yet offer.** **CAPTURE-PENDING.** The SETUP item ->
    (software-DIP index, bit) map is decoded in `docs/bios-setup.md`, and what each item does on the
    machine is item 172. Open: (b) the mouse-interface mode (`sdip[2]` = 0x861E bit 5 -> port
    `0x7FDB` bit 6), a hidden item SETUP cannot reach (`BANK4@0x4AA4`); (c) the DMA clock (`sdip[2]`
    bit 4, SETUP item "DMA clock": `BANK4@0x4B54` does `out 0xF4,4` compatible or `out 0xF4,5` fast,
    `docs/bios-setup.md` item tables). A PC-speaker volume field is a feature idea, not a capture,
    and is left to the owner.

    **Core now.** `pc9821_iobus.sv` answers 0xF4 with the constant
    `hit[HX_00F4]: lane_rdata = 8'hFC` and ignores writes; 0x7FDB goes to `pc9821_mouse.sv`, which
    ignores the DIP-byte bit 5 and, with Port B programmed as an input, returns 0x40
    (`mouseif_i7fdb`, NP2kai `io/mouseif.c:279-286`; `tb_pc9821_mouse` asserts it at power-up).
    Every Xe10 capture, all taken after POST, reads `00F4=FC` and
    `7FDB=FF` (`docs/probes/XE10CFG-XE10-CFG0.TXT:14,22`, `KIT1-XE10-CFG0.TXT:22`, the core's run of
    the kit alike); no capture flipped either item, and none shows the input-mode byte (POST has
    already programmed the 8255).

    **References.** NP2kai decodes no 0xF4 at all (no `0xf4` port in `io/`), so the DMA-clock answer
    has only the capture. MAME (`pc9801.cpp:1606-1609`, `pc9801vm_state::ppi_mouse_portb_r`) returns
    `(DSW3 bit 5 << 6) | 2` for the PC-9801VM, i.e. bit 6 = the same hidden DIP bit; NP2kai returns
    0x40 or the latched Port B; the Xe10 reads FF. Software known to depend on either: none (the ITF
    tests only bit 6, `BANK4@0xF824E`).

    **Xe10 test (extends `tools/hwprobe/xe10cfg`; the `/WR` round-trip table `rttab` has no 0x861E
    row, and no section flips 0xF4 or reads 0x7FDB after a mode write).** New section `/DMAMOUSE`,
    the same binary on the core afterwards:
    1. Read 0x00F4 and 0x7FDB (baseline, as the dump already does).
    2. (c) In SETUP set DMA clock to "fast", boot DOS, run `XE10CFG` (read-only dump): record 0xF4
       and sdip[2] (0x861E); repeat for "compatible" (the as-found value). Also, in the probe,
       `out 0xF4,4` and `out 0xF4,5` then `in 0xF4` and `in 0xF6`/`0x00F0` neighbours, each put back
       (under cli). Results: reads change with the item or the write -> make 0xF4 a latch/readback
       of the measured bits; always FC -> the constant stays and the item is closed as no-effect.
    3. (b) Write the 0x861E byte with bit 5 flipped (bit 7 is its odd-parity bit, recompute it) and
       the same value into the software-DIP mirror (CG code 0x0156 row 2, through 0xA1/0xA3/0xA5 ->
       0xA9 as `/CGWR`), reboot, read 0x7FDB at the first DOS prompt; restore both and reboot again.
       Result: bit 6 follows the DIP -> the core's mouse takes `sdip[2]` bit 5 (OSD decision); stays
       FF -> 0x7FDB has no DIP input.
    4. Input-mode byte: with interrupts off, write mode word 0x92 variants with Port B input
       (`out 0x7FDF,0x92`, then 0x82, 0x9B; bit 1 set = Port B input) and read 0x7FDB after each,
       then restore the as-found mode word (read 0x7FDF is not readable; save by reading ports and
       restoring the value `0x7FDF` held at the dump, which BSR bytes from RBOOT show). Result 0x40
       -> keep NP2kai's constant with the capture cited; FF or other -> use the captured byte. Raw
       captures go to `docs/probes/XE10CFG-XE10-DMAMOUSE*.TXT`; the decoder `xe10cfg_decode.py` gets
       the rows.

    **Done when:** the capture above exists; a fail-first bench (extend `tb_pc9821_mouse` and
    `tb_pc9821_readback_sysports`) replays the captured 0xF4 and 0x7FDB reads, with expected values
    quoted from the capture rows (never from the RTL), fails before and passes after the RTL follows
    them; and `docs/bios-setup.md` rows 111/112 state the measured behaviour.

    Part of the same 0x7FDB probe: with Port B an input the core answers NP2kai's constant 0x40,
    which a guest testing only bit 6 cannot tell from 0xFF; step 4 settles it.

112. **Memory-switch cell `0x79` at a second RAM size.** **CAPTURE-PENDING.** The core answers total
    - 2 MiB at every size: `pc9821_iobus.sv`
    `msw_79_strap = (cfg_ram_mib_eff > 7'd2) ? ({1'b0, cfg_ram_mib_eff} - 8'd2) : 8'h00`, served on
    a 0x531 read only when `cfg_seed_en && (msw_addr == 8'h79) && !msw_79_written` (a guest write to
    that cell wins for good). The match is on an index of exactly 0x79; the core's 256-byte
    `msw_reg` keeps 0x79 and 0xF9 as separate cells, so a read at index 0xF9 returns the stored byte
    (0x00 at power-up). The only measurement is the pair `0x530 = F9`, `0x531 = 1E` on a 32 MiB
    Xe10, read twice, never written (`docs/probes/MEMSW-XE10-MEMSW0.TXT:145-146`; the same capture's
    `+30720KB` count is the 30 MiB the formula gives). So the formula rests on one point, 32 MiB ->
    0x1E, and the `-2` is a derivation (the OSD default 16 MiB gives 0x0E, covered by
    `tb_pc9821_iobus`), and the index reads back with bit 7 set, so whether the cell answers at
    0x79, at 0xF9 or both is open. The ITF reads the pair in a loop at `BANK4@0xF8DC8-0xF8DF6`
    (`out dx,al; inc dx; in al,dx`; per the probe2 comments it reads 0..9 and 0x80..0x89); which
    index the size consumer uses is not decoded here. No reference models the cell: NP2kai has no
    0x530/0x531 handler (grep of `io/` and `bios/`) and MAME answers 0 on 0x0530-0x0533 as an
    unmodelled "SIMM control unit" (`src/mame/nec/pc9801.cpp:969`), so only the Xe10 can settle it.
    Affected: the ITF's extended-size belief and so the `MEMORY ... KB` count and what DOS/Windows
    see on a core configured other than 32 MiB; nothing else known. **Xe10 test (extend
    `tools/hwprobe/probe2`, section `/MEMRW`, `sec_memrw`; the capture does not exist yet in
    `docs/probes/`, the section was never run on the Xe10).** Run on the same binary on the core and
    on the Xe10, at a RAM size other than 32 MiB (remove or swap a SIMM; the second size must be
    recorded with the BIOS count line). (1) Read-only: add index 0xF9 to `mrw_idx` (`MRW_N` 6 -> 7,
    `0x79` stays first) so `/MEMRW` reads 0x531 at 0x79 and at 0xF9, restoring 0x530 (the latch is
    the only port it moves). Record 0x531 at 0x79 and 0xF9, the resting 0x530 and the BIOS `MEMORY`
    line. Outcomes: 0x79 = size - 2 at the new size confirms the formula (the 32 MiB point plus the
    new one fix a line; a third size is wanted if the two points do not fix the slope); any other
    value gives the true function (e.g. size in MiB minus a different constant, or a count in other
    units). 0xF9 equal to 0x79 means bit 7 is not decoded; 0xF9 different (e.g. 0x00 or FF) means
    bit 7 is part of the address. (2) Opt-in `/MEMRW WRITE` alias test (writes 0x531, the most
    invasive step in the set, so it stays behind WRITE with as-found restore per index): write
    marker 5A at index 0x79, read 0x531 at 0xF9, then A5, then put the as-found byte back at 0x79
    and verify 0xF9 again. Marker seen at 0xF9 = bit 7 ignored (one cell); not seen = two cells;
    marker not stored at 0x79 (read-only strap) = the cell is not writable, which makes the core's
    `msw_79_written` latch wrong for it. **Done when:** the capture is committed under
    `docs/probes/` for a second size; a fail-first bench (`tb_pc9821_iobus`, expected values quoted
    from the capture, not from the RTL) reads 0x531 at index 0x79 (and 0xF9 per outcome 1) at the
    captured sizes, failing on the present `total - 2` rule if the capture contradicts it;
    `msw_79_strap` and the match in `pc9821_iobus.sv` follow the captured function and index decode
    (and the write behaviour of the alias test); and the core's run of the same `/MEMRW` binary
    reproduces the Xe10 rows.

114. **IRQ15: the line while 0x128 bit 7 is clear.** **VERIFIED (HW)** for the rows below (the core
    diverges after a bit-7 clear); **CAPTURE-PENDING** for the line state while bit 7 stays clear.
    The tick is free-running: the Xe10's first falls after `0x128 <- 81`/`80`/`83` land inside one
    period (`docs/probes/KIT2-XE10-AUDIT2.TXT:31-41`, `docs/calendar.md`). `pc9821_calendar.sv` runs
    one 1/64 s chain with 1/32 s and 1/16 s taps, and a write does not restart it
    (`tb_pc9821_calendar_tick_phase`). **Core now.** `pc9821_calendar.sv`
    `tick_off_wr = tick_we && (!tick_din[7] || tick_din[1:0] == 2'd2)` drives `tick_line_nx` to 0
    and clears `tick_low`; nothing raises the line again except the end of a tick's low pulse
    (`tick_low == 1`), which only an enabled tick starts. So after a bit-7-clear write the line
    stays low until the next tick of the rate written next, which pulses an already-low line: no
    fall, then a rise, and the next fall one period later. That is why every k=D row of the core is
    one period late. The "line is held low" with bit 7 clear is marked inferred, not measured, in
    `docs/calendar.md` (the one low start, `cfg=FF mode=N first=0`, is a line left low by an earlier
    off state that rose at +9462, a 1/32 s grid point although rate 3 is 1/16 s). **Machine.** XE10M
    `/IRQS` CALPH (`tools/hwprobe/xe10t/sec_irqs.inc`, `qs_calrow`, `qs_fall`) with the slave IRR
    bit 7 sampled (IR7 masked): `0x128 <- 80`, wait for a fall, wait d = 0..15 ms, then
    `0x128 <- cfg` (k=W) or `cfg & 7F` then `cfg` back to back (k=D); w2f = ARTIC ticks (307.2 kHz)
    from the last write to the next fall, f2f = that fall to the next. `qs_fall` first waits for the
    bit to be 1, then for its 1->0. Xe10 (`docs/probes/XAUTO2-XE10-IRQS.TXT:50-60`): for d = 1..15
    the k=D w2f rows equal the k=W rows within 3 ticks (cfg 80 k=D `4493,4185,...,193`; cfg 81 k=D
    `4491,4186,...,194`; cfg 83 k=D `14096,13787,...,9796`), f2f is 4801 / 9602 / 19204 in every
    row. So a back-to-back clear-and-rewrite loses no fall on the machine. At d = 0 (the write a few
    us after the fall, inside the 1-2 tick low pulse) k=D differs from k=W: cfg 81 9598 (W 4798),
    cfg 83 9598 (W 19201), cfg 80 4797 (same as W); not explained by any model here. The core's run
    of the same binary (`docs/probes/core/XAUTO2-CORE-IRQS-fbd1d1a7-s10.TXT:50-60`) matches every
    k=W row (cfg 80 `4796..193`, cfg 81 `4796..193`, cfg 83 `19196..9793`) and puts every k=D row
    one period late: cfg 80 `9596..4992`, cfg 81 `14396..9794`, cfg 83 `33596..28992`. **Open (needs
    the Xe10).** What the line does while bit 7 stays clear, and whether the d = 0 k=D rows follow
    from it. Two models reproduce all d >= 1 rows: (A) a bit-7-clear write does not drive the line
    (it stays at its pulse generator's level, only the interrupt is masked off); (B) the line drops
    while bit 7 is clear (as the core) and a write with bit 7 set raises it at once. They differ in
    what a window sampled after a bit-7-clear write shows. Software affected: none known (the BIOS
    and DOS programs read 0x128 and unmask IRQ15 after setting bit 7); the item is exactness on a
    probe-visible edge. **Xe10 test.** Add a CALPH k=C leg to `qs_calrow` (`sec_irqs.inc`; the
    unattended kit XE10M, run on the core first, then the Xe10, the same binary, the capture
    committed under `docs/probes/`): IR7 masked, `0x128 <- 80`, `qs_fall`, wait d = 0 and 8 ms,
    `0x128 <- cfg & 7F` for cfg 80, 81, 83 and for 0x82, read IRR bit 7 immediately and then for 100
    ms (as `a2_calirr`, `sec_audit2.inc`) record the level at the first sample, rises, falls and
    their ARTIC times; then `0x128 <- cfg` and record the first fall as in k=W. Results: line high
    with no falls through the window = model A (the core must stop driving the line low on a
    bit-7-clear or rate-2 write, and the window's pulses must be suppressed); line low through the
    window with a rise only at a later write or at a 1/32 s grid point = model B (keep the
    drive-low, add the immediate rise on a bit-7-set write, and take the rise grid from the
    capture); pulses continue unchanged = the clear only masks the interrupt. Also record d = 0 k=D
    rows again to see whether 9598 repeats. **Done when:** a fail-first bench (in
    `tb_pc9821_calendar_tick_phase` or a new one) replays the d >= 1 CALPH rows for cfg 80/81/83,
    k=W and k=D, quoting `XAUTO2-XE10-IRQS.TXT:50-60` (w2f within +-4 ticks at the instance's clock,
    f2f exactly one period), fails on the present core, and passes once `pc9821_calendar.sv` follows
    the k=D rows; the k=C capture is committed and its result (A, B or masked-only) and the d = 0
    rows are asserted by the same bench; the core's run of XE10M `/IRQS` matches the Xe10's rows.

154. **XE10T unified timing capture: the core's run.** **CAPTURE-PENDING.** One binary,
    `tools/hwprobe/xe10t` (`XE10T /ALL`), covers the CPU identity, the unmeasured I/O writes, 16-bit
    port reads, TRAM/CG cost, the `0xA6` drain, IRQ entry and OPNA BUSY. The Xe10 `/ALL` run is
    committed (`docs/probes/XE10T-XE10.TXT`, 536 lines, every section from ID to RESTORE, no freeze;
    header `sha=bb80c006ddfe967e crc=CEDE7589 size=25982`). An EGC even/odd alternation in `/IO`
    freezes the machine, so that row is left out, and each device row commits a `ROW` line first.
    Not yet run: the core's `/ALL` (`docs/probes/core/` holds only the OPNA, AUDIT, FDC2 and
    IOT-CORE-*XE10T-IO runs; the IOT-CORE `/IO` runs are of a later build, 45520 bytes, and compare
    with `--force`). **The binary must be the machine's:** the decoder compares captures of one
    binary only, and today's `xe10t.com` is not it (sha 493d32c8736a7390). The tree at commit
    `1b2736911` builds it (checked: `git archive 1b2736911 tools/hwprobe` into a scratch directory,
    `make -C tools/hwprobe xe10t/xe10t.com`, then
    `xe10t_decode.py docs/probes/XE10T-XE10.TXT --binary <that .com>` prints `MATCHES the capture`).
    **Core run:** boot DOS on a card with that build's `XE10T.COM` on a writable drive, OSD I/O
    timing Xe10 (the setting the machine rows are compared at; `status[79] = 1`) and CPU Speed Full,
    then `XE10T /ALL /TAG <core build id>` with no `/QUICK` (the machine ran the default 5 repeats),
    or `RUNXE` (`tools/hwprobe/xe10t/RUNXE.BAT`); about a minute, no prompts, no keys. Check the
    capture's END lines, every RESTORE `OK`, CAL `verdict=OK` and the DONE CRC, commit it unmodified
    as `docs/probes/core/XE10T-CORE-<build>-ALL.TXT` with a row in `docs/probes/core/README.md`
    (build, seed, the OSD settings), and compare with
    `python3 tools/hwprobe/xe10t/xe10t_decode.py docs/probes/XE10T-XE10.TXT <core capture>`. The
    `/IRQ` section has a machine answer waiting for it: `IRQ0_ENTRY lat_pit=5/5/7`,
    `INT08_SOFT swint_pit=7/8/10`, `UNMASK_ENTRY unmask_pit=11/12/14` in PIT counts (min/median/max,
    `XE10T-XE10.TXT:423-432`; the PIT runs 8 counts per ARTIC tick, `CAL ratio=8.0002`). The core's
    entry latency follows the comparison: a core median more than one PIT count (about 0.4 us) off
    the machine's is a new item against the PIC/PIT-to-CPU path or the CPU's INT sequence (item 160
    records the INT/IRET outliers, which would put the core above); within one count a bench pins
    it. The same run supplies the core side of `/EGC` against the machine's
    `XE10T-XE10.TXT:172-219` (the decoder's net per unit: `EGCWP1`-`EGCWP4` 168.5 ns gross, flat
    over 1-4 planes, with a posted-write plateau out to 8 nops; `EGCR` 698.2 gross / 679.1 net;
    `EGCRW` 909.2 / 890.1, flat over 0-16 nops; the plane-serial EGC, `docs/trade-candidates.md`
    T41; T101 paces the read at the machine's rate, item 232) and of `/CPU` (item 160). Reading the
    EGC result: a core `EGCR`/`EGCRW` near 263.9 ns net is the unpaced engine T41/T101 describe (so
    T101's input is now measured by the same binary, not only `EGCP.TXT`); `EGCWP1`-`4` must stay
    flat over planes and not exceed the machine's gross. Item 82's `/IO` comparison in Xe10 timing
    already has a core run (`docs/probes/core/IOT-CORE-XE10-XE10T-IO.TXT`) and waits on its new rows
    (item 82 (d)). **Done when:** `XE10T /ALL` has run on the core (the machine's binary), the
    decoder's `.expect` file
    (`xe10t_decode.py docs/probes/XE10T-XE10.TXT --emit-expect docs/probes/XE10T-XE10.expect`) and
    its analysis are in `docs/probes/`, the core's `/IRQ` and `/EGC` rows are compared with the
    machine's and a bench (fail-first against a core entry latency outside the machine's min..max,
    expected values the three `/IRQ` rows above) cites them, and the timing probes it supersedes
    (`gfxbench`, `gfxbenc2`, `egcplane`, `grcgpace`, `ioprobe`, `idelat`, `probe2`'s `/WIPE`
    W1/W5/W6 and `/TIMEREF`: `tools/hwprobe/xe10t/README.md`) are retired with their citations moved
    to the `.expect` file.

167. **A second hard disk on IDE bank 1.** **CAPTURE-PENDING.** **Core now:** the OSD's "IDE bank 1"
    field (`status[67]`, CD builds; latched at the platform reset in `pc9821_system`'s
    `ide_bank1_hdd_eff`) puts a second hard disk (hps_io slot 3, "Mount HDD2") on bank 1's master
    (IDE unit 2) in place of the CD-ROM; slot 0's disk is always bank 0's master. A build without
    the CD has no field and takes the second disk whenever one is mounted
    (`docs/pc9821-port-status.md` "IDE layout"). Port 0xF0 bit 5 is bank 0's drive-present line and
    bit 6 bank 1's (active low): the strap reads `0x89` with two disks and `0xE9` with neither
    (`tb_pc9821_ide_layout`, `tb_pc9821_ide_bank1_hdd`). The guest-side registration is READ FROM
    THE XE10 IDE ROM DISASSEMBLY ONLY: BANK3@0x0A0A IDENTIFYs each master its bitmap
    (BANK4@0x19DF-0x19F2, `0x457`) holds, `or [0x5ba],1<<slot` at @0x0A96, disks numbered in slot
    order at @0x0DC0-0x0DFB, so the second disk is DA/UA 0x81 behind bank 0's 0x80 and DOS (INT 1Bh,
    DISK_EQUIP 0x55D) gives its partitions the next letters. The user guides state this
    (`docs/user/images.md` "A second hard disk"; `docs/user/troubleshooting.md`: a disk not laid out
    8 heads x 17 sectors is listed by the BIOS but an invalid drive in DOS). The 8 x 17 point has
    one machine fact behind it: the BIOS translates the Xe10's CF card as 8 heads x 17 sectors
    (`docs/probes/XE10Y-XE10-PKAB_AB.TXT` row, K3M2 note in `docs/probes/README.md`); that is bank
    1's disk on the measured machine, not a second disk. **Evidence now:** `tb_pc9821_ide_bank1_hdd`
    (the bank-1 ATA signature, IDENTIFY/READ/WRITE reaching slot 3 only, per-bank task file and
    nIEN, 0x0433 bit 1, eject, F0 bit 6) is a bench of OUR OWN decode, not hardware. No bench,
    capture or regression log shows the BIOS registering two disks (0x55D, 0x5BA, 0x457 on the core)
    or DOS assigning the letter; the Xe10 has never been captured with a disk on each connector (its
    one disk is the CF card on the second connector: `docs/probes/IDE.TXT`, `KIT2-XE10-IDE2.TXT:24`,
    where bank 1 showed no DRDY, `ran=0`). Also unmeasured: how a protected-mode driver (Windows
    95's, Linux/98's) uses both banks at once, which the shared transfer engine serializes
    (`docs/trade-candidates.md` T76); the same setup runs the `0x0433: bank 1's interrupt bit` row
    and the Linux `pc98ide` placement check (both under item 27). **Affected software:** DOS with a
    second disk (letters, the BIOS list), Windows 95 and Linux/98 with two disks; NEC's CD drivers
    (`NECCD.SYS`, `NECCDD.SYS`) look at bank 1's master only, so the CD is unavailable with the
    second disk selected. None known broken. **Xe10 test (not yet run; needs a second ATA disk or CF
    on the connector the first does not use, both with a DOS-readable 8 x 17 layout; the machine's
    own CF stays as is).** No existing probe reads these cells: `xe10cfg`
    (`tools/hwprobe/xe10cfg/xe10cfg.s`) reads BDA 0x055D only in its byte list (line 912) and has
    `/IDE`, `/IDE2` for the bank registers; none reads 0xF0, 0x457 or 0x5BA. Add a read-only `/HDD2`
    section to `xe10cfg` (same BEGIN/END style, decode in `xe10cfg_decode.py`), run after a power-on
    with the disks fitted, before `/IDE2` (which writes 0x0432 and restores it):
    1. read port 0xF0 (the connector strap), then BDA 0x0457, 0x055C-0x055D, 0x05BA (as found, no
       write);
    2. INT 1Bh AH=04 (SENSE) with AL=0x80 and AL=0x81 (record AH, BX, CX, DX per the BIOS reply),
       then AL=0x82 (must fail); the DA/UA list is what the ROM numbered;
    3. `0x0432` <- 00 then 01 (each restored to 00); at each, read 0x0640-0x064E and 0x074C, send
       IDENTIFY DEVICE (0xEC) with DH bit 4 = 0 and read all 256 words (as `ideprobe` IDENTIFY does:
       words 1/3/6 CHS, 49, 60/61, 53), then a status read for the 0x0433 value before and after;
    4. from DOS, count the drives (INT 21h AH=19h/0Eh return) and record the letters and the
       partition list of each disk (`DIR` of the letters, or INT 21h AX=4409h per drive), run twice:
       disk A alone on the first connector, then A plus B. Record: F0, 0x457, 0x55D, 0x5BA, the INT
       1Bh answers, both IDENTIFY blocks, the letters. Then run the SAME binary on the core with
       `IDE bank 1 = HDD2` and a second image and diff the rows (`tools/hwprobe/README.md`: core
       first, then the machine, captures to `docs/probes/`). Reading the outcomes: 0x55D bit 1 /
       0x5BA bit and DA 0x81 present on the machine -> the disassembly reading is right, compare the
       cells with the core and fix any difference; DA 0x81 absent although IDENTIFY answers on the
       second connector -> the ROM registers differently (bitmap or slot rule) and the docs/guide
       statements change; F0 differs from `0x89` -> the strap model is wrong; the second disk is
       listed but the letter missing with the same 8 x 17 layout -> the guide's letter claim is
       wrong; the bank-1 IDENTIFY differs from slot-0's by more than the capacity words ->
       `pc9821_ata`'s per-bank context is wrong. **Done when:** `tb_pc9821_userdisk` (an integrated
       tier outside the battery: `+HDD2_FILE=<image> +IDE_BANK1_HDD`,
       `bash tests/pc9821/run_userdisk.sh`, a user DOS image) shows 0x55D/0x5BA/0x457 with both
       disks registered and DOS giving the second disk a letter, with the expected cells taken from
       the Xe10 capture above (a bench that fails if the ROM's registration is not seen); the Xe10
       capture is in `docs/probes/` and compared with the core's; and Windows 95 and Linux/98 are
       run on the core with two disks and checked by eye.

168. **CPUSUITE on the Xe10: the silicon differences z486 does not follow.** **DECISION (OWNER).**
    The Xe10 CPUSUITE runs (`docs/probes/CPUSUITE-XE10-run1.TXT` .. `run5.TXT`) and the triage pack
    (`docs/probes/CPUSUITE-XE10-triage.TXT`, sources in `tools/hwprobe/cpusuite/triage/`) led to the
    fork changes in `docs/z486-local-patch.md`, "CPU behaviour taken from the real machine". These
    rows still differ (rows of the triage capture unless a run is named; z486's behaviour after the
    arrow):
    1. INVD, WBINVD and INVLPG run at CPL3 (`tri_priv_mask` `data=00000007`, `cpl3_priv_gp`;
       `invd_wbinvd_cpl3` `data=00000000` and `invlpg_ss_limit_gp` `data=00000001`, run3) and INVD
       in V86 at IOPL 0 (`v86_invd_gp` `data=0D010079`, run5, the #GP is the HLT after it); the
       Intel486 PRM and every reference make them CPL0-only -> z486 raises #GP(0).
    2. 0F 07 raises #DB as a trap after two bytes (vector 1, no error code): `tri_0f07_pm`/`_rm`
       `data=01AA0002`, `tri_opsweep`'s one mismatch -> z486 raises #UD (also item 291 (J)).
    3. BSWAP r16 leaves CX = the low word of the 32-bit swap, ECX[31:16] kept: `tri_bswap16`
       `data=89ABAB89`, `bswap_486` -> z486 swaps all 32 bits (also item 291 (H)).
    4. MOV CR3 delivers the old tables' #PF for the prefetch of the next page: `tri_cr3_race`
       `data=00012000` (CR2 = that page) -> z486 does not (`cr3_walk_race_fault`).
    5. The GDT accessed-bit write #PF reports CR2 = the descriptor's first byte: `tri_desc_cr2`
       `data=00009818` -> z486 reports the high dword (+4).
    6. After MOV CR0 sets PG only the rest of the current 16-byte line runs untranslated:
       `tri_pg_grace0/8/13` `data=30/38/3D` -> z486 keeps one line more (`paging_grace` accepts
       both).
    7. A 386 interrupt gate from ring 3 through a 286 TSS leaves ESP[31:16] = 9B01h (an internal
       leftover): `tri_tss286_esp` `data=9B012FEC` -> z486 zero-extends SP0.
    8. UMOV's memory forms do not access normal memory (the store does not land, the load gives
       0079h): `tri_umov` `data=99000000` -> z486 runs them as MOV, the documented user-mode
       meaning; that UMOV raises no #UD and its register form moves is adopted. The `nw_lock` count
       also differs (11 on the part, 12 on z486; the program accepts both). z486 keeps its behaviour
       for every row: `docs/z486-local-patch.md` adopts a row only when an independent source
       corroborates the capture (CPUEDGE's R and K, item 291, adopted on the capture alone, are the
       exceptions) and holds these rows open "until an Intel 486 data point". **The conflict to rule
       on:** `docs/policies.md` ("The CPU replicates the real physical CPU") already says the
       expected value comes from the Xe10 probe where Intel's manuals are silent, contradict
       themselves or disagree with the Xe10's CPU, and matches an UNDEFINED result only when
       software uses it or the match costs nothing; the corroboration rule is stricter than that
       text for the defined rows. The Xe10's part is Am486-class (reset signature 0x0432, no CPUID),
       so a row may be AMD-only and an Intel 486 may differ; no Intel 486 is available to this
       project (open question: whether one can be borrowed). **Options.** (A) The policy governs:
       the Xe10 is the reference, no Intel 486 needed. Rows 1, 2, 4, 5, 6 are architecturally
       defined behaviour the part differs on, so each is adopted; rows 3, 7, 8 are undefined results
       and follow the used-or-free rule (3 is free: no 16-bit BSWAP software is known; 7 and 8 need
       extra logic for a leftover and for a memory-less UMOV, so they stay documented, not matched).
       Cost, per row, to be reported by the fork change with its Dhrystone/boot-golden attribution
       (not yet measured): rows 1 and 5 drop a privilege check or change one address mux (expected
       area-neutral or smaller); row 2 re-points an opcode's microcode from #UD to a #DB trap; rows
       4 and 6 depend on the prefetch pipeline's timing (the old-table walk of the next line, the
       16-byte grace) and are the risky ones: they must not move the boot golden or Dhrystone
       without a trade entry (`docs/trade-candidates.md`). Software affected: none known for any row
       (DOS, Windows 95, the game list never relied on them in the suite; INVD/WBINVD/INVLPG at CPL3
       or V86 is only reachable by a ring 3 or V86 program, a protected-mode extender probing
       privilege being the one conceivable user). (B) Keep the corroboration rule: nothing changes,
       an Intel 486 (or an independent source) must run the same programs first and each row is
       recorded as common to the 486 or AMD-only; cost: waits on hardware this project does not
       have, the eight rows stay open indefinitely. (C) Mixed: adopt the rows with a zero-cost match
       (1, 2, 5, and 3 per item 291 (H)) now, keep 4 and 6 (timing) behind a Dhrystone/boot-golden
       measurement, leave 7 and 8 documented. Recommended default if the owner does not decide: (C).
       **Done when:** the owner has ruled A, B or C and `docs/policies.md` and
       `docs/z486-local-patch.md` state one rule (the corroboration sentence removed or the policy
       amended). For A or C each adopted row is a fork change FIRST (fail-first fork test program
       from the row's `data=` value above, the CPUSUITE program corrected to expect the part's
       value, `make -C tests test-release JOBS=4` in the fork), re-vendored per
       `docs/z486-local-patch.md`, with the z486 suite count, Dhrystone and the boot golden reported
       per change; each kept row has its reason written in `docs/z486-local-patch.md` (used-or-free
       for 3, 7, 8). For B an Intel 486 runs CPUSUITE run1..run5 and the triage pack and each row is
       recorded common to the 486 or AMD-only. Row 4's and 6's Xe10 data are already captured
       (`tri_cr3_race`, `tri_pg_grace*`), so no new Xe10 run is required for the decision.

172. **The BIOS SETUP items on the machine.** **CAPTURE-PENDING** (one row left). The 2026-11-03/04
    sessions ran every step (`docs/probes/XE10CFG-XE10-*.TXT`, `FDMODE-XE10-*.TXT`,
    `MEMSW-XE10-P6KEPT.TXT`, `SNDTEST-XE10-SND.TXT`; the as-found SETUP pages are transcribed in
    `docs/bios-setup.md`). Settled: port 0x31 bit 7/4/3 follow SETUP's GDC clock, memory switch and
    text lines (F3 -> 6B) and 0x871E bit 5 follows the memory switch (3E -> 9E); the floppy disk
    mode survives POST (0x861E 76/F7/75/F4 -> port 0x00BE FF/FB/F0/F4, and the 640K modes re-equip
    the drives as 640 KB units, 0x55C/0x55D 03/01 -> 00/31); Sound "used" turns on a codec that
    answers at 0x0F40-0x0F48 and 0xA460 = 73 with or without the PC-9801-86 board, and hides the -86
    board's OPNA (0x188/0x18A read FF, `sndtest` silent), so the core's -86 board and no codec are
    the machine with Sound "not used"; text lines 20 sets port 0x31 bit 3, and DOS still shows 25
    lines (observed on the machine). The configuration record read through the `0xA4000` window (all
    `00` in every state with the battery dead) is item 94.

    **Open row: does memory switch "keep" hold a non-default memory switch 5 across a RESET?** On
    the machine, `XE10CFG /MSW5 A1` writes 0xA3FF2 (0x68 <- 0x0D, store, 0x68 <- 0x0C, as the ITF
    does at `BANK4@0x5BA0-0x5BDC`) and the write sticks (`XE10CFG-XE10-P6INIT.TXT`:
    `was=01 wrote=A1 now=A1`). With memory switch = initialise the ITF puts 01 back at the next POST
    (`P6INITR.TXT` after the 0x534 reboot: `was=01`). With memory switch = keep, GDC clock 5 MHz and
    text lines 20 and the RESET button (`RUNP6A.BAT` -> RESET -> `RUNP6B.BAT`) the cell reads 01
    (`MEMSW-XE10-P6KEPT.TXT`: cells `48 05 04 00 01 40 00 81`; the as-found cells in
    `XE10CFG-XE10-CFG0.TXT` are `48 05 0C 00 01 40 00 81`, so switch 3 changed 0C -> 04 and the
    ITF's init did not run). But the step's `P6SET.TXT` (the `/MSW5 A1` output) was not kept
    (`docs/probes/README.md`), so whether A1 was written before the RESET is unknown: 01 after means
    either "keep" does not hold switch 5 or A1 never went in. What the core does:
    `pc9821_text_mem.sv` re-seeds 0xA3FF2 (the `msw_seed_en` block, high nibble from the OSD Boot
    order via `msw_fdd_nib`, low nibble `MSW_FDD_INIT` = 01) on every `rst_n`, so a guest value
    written to switch 5 never survives a reset, in "keep" either; the other cells keep what the
    guest wrote. `tb_pc9821_msw_hold` pins only the OSD-seeded nibble and port 0x31. Software
    affected: none known (a DOS-side memory-switch editor, if one changes the boot device or FDD
    class nibble, is the case; no title found that does). **Xe10 test** (extend nothing; both
    programs exist): `tools/hwprobe/xe10kit/A/RUNP6A.BAT` and `RUNP6B.BAT` with SETUP memory switch
    = keep. Run RUNP6A and keep ALL its output: `P6SET.TXT` must read
    `MSW5 A3FF2 was=01 wrote=A1 now=A1`; also confirm `CFGS1.TXT` shows port 0x31 = 6B and 0x871E =
    9E (keep is really set). Press RESET, then RUNP6B; keep `P6KEPT.TXT` (`switch cells`, i=4 is
    A3FF2) and `CFGS1B.TXT`. Then repeat once with `RBOOT /S` instead of the RESET button (the 0x534
    software reboot; `RUNRB1.BAT` writes A1 the same way) so the reset class is recorded. Results:
    i=4 = A1 -> "keep" holds switch 5 over a RESET (and the cells beside it): the core must carry
    the guest's written 0xA3FF2 across `rst_n` when `msw_keep` (port 0x31 bit 4 clear) and seed only
    when initialising; i=4 = 01 with `P6SET` proving A1 was written -> the machine rewrites switch 5
    in keep too and the core already matches (record the row in `docs/bios-setup.md`); A1 after the
    RESET button but 01 after the 0x534 reboot (or the reverse) -> the hold depends on the reset
    class, and the core's reset split follows it. Restore with `XE10CFG /MSW5 01` (`RUNP6B.BAT`
    does). **Done when:** the P6 steps are re-run with `P6SET.TXT` kept and committed under
    `docs/probes/`, and `tb_pc9821_msw_hold` gains a step that, with hold asked, writes 0xA3FF2 = A1
    under 0x68 = 0x0D, resets the machine and reads the cell: it expects the capture's value (A1 if
    kept, 01 if not), FAILS on the tree before a fix if the capture says A1 (the `msw_seed_en`
    re-seed overwrites it), and the seed is made conditional on the hold if so.

180. **Port 0xCC bit 4 (the drive's RDY) in the 640K interface mode.** **CAPTURE-PENDING.** The core
    reads bit 4 as the RDY of the drive the controller's last command addressed, for one uPD765A
    drive poll (1.024 ms, `POLL_FDC_CLKS = 8192` at 8 MHz) after that command, and 0 otherwise:
    `pc9821_fdc.sv` `sel_rdy = (sel_cnt != 0) && drv_equipped[sel_u] && drv_media[sel_u]`, `sel_set`
    on the first parameter byte of any command but SPECIFY, the count held while the controller is
    busy. The BIOS reads 0xCC straight after a SENSE DRIVE STATUS of the unit (BANK7@0x7E67-0x7E7E)
    and, with the 640K AI off (Floppy mode Auto's interface toggle), fails every read AH=60h on a
    clear bit (BANK7@0x7525-0x7535); the core's rule is what lets 2DD boot disks run at Auto (commit
    2030f7307, Romancia). References disagree: NP2kai `fdc_i94` (`io/fdc.c:1152-1166`) sets 0x10 on
    EVERY 0xCC read, with no drive, motor or timing term; MAME `pc9801.cpp:575-581` ORs
    `fdc_drive_ready_r` (`:134-139`: the ready line of EITHER of the two drives, not the addressed
    one) into bit 4 and sets bit 5; undoc98 `io_fdd.txt` (I/O 0094h/00CCh read) names bit 4 RDY. The
    machine: `docs/probes/FDMODE-XE10-FDMF0.TXT` and `-FDMF1.TXT` read `PORT 00CC=64` (bit 4 clear)
    at the DOS prompt with a disk in drive 0, so no steady-state RDY; those reads are not timed
    against a command, so the window, the selected-drive rule and the motor's part are inference. No
    capture of 0xCC straight after a command exists. **Done when:** a probe row reads 0xCC in 640K
    mode straight after a SENSE DRIVE STATUS of a drive with and without a disk, with the motor on
    and off, and again over the next 20 ms, and `pc9821_fdc.sv`'s `sel_rdy` and
    `tb_pc9821_fdc_2dd_bank`'s `selected_rdy` check (expected 74 after SDS of unit 0 with media, 64
    for the empty unit 1, 64 one poll later and after a reset) follow the rows; the bench's expected
    values come from the row, the fail-first mutant being the NP2kai rule (bit 4 always set) or a
    window of another length. The probe exists: `XE10T /FDC2 /M640`
    (`tools/hwprobe/xe10t/sec_fdc2.inc` `f2_sds640`, `tools/hwprobe/xe10t/README.md`), run with
    SETUP's floppy disk mode at 640K and a disk in drive 0 (unit 1 empty). Per unit (DA 90, 91) and
    per motor state (0xCC <- 08, then 00, as BANK7@0x74E7 / @0x7EF6) it sends SENSE DRIVE STATUS
    through 0xC8/0xCA, reads 0xCC at once after the ST3 byte and logs every change for 20 ms with
    ARTIC stamps (3.255 us ticks), as `X FDC2 M640 da= motor= st3= msr_end= cc=<value>:<\tick>,...`.
    The core's run is `docs/probes/core/XE10T-FDC2-CORE-M640.TXT` (da=90 `cc=74:1,64:316`, da=91
    `cc=64:1`, identical with the motor off). Only the Xe10 run is needed, so the section already
    covers disk, no disk, motor and delay. Reading the Xe10 row: `74` then `64` at ~315 ticks (about
    1 ms) for the disk unit and `64` throughout for the empty unit = the core as is; bit 4 set for
    the empty unit too = MAME's either-drive rule (make `sel_rdy` ignore `sel_u`); bit 4 held longer
    or until the next command = a level, not a poll window (change the window and `POLL_CYCLES`);
    bit 4 differing with the motor off = a motor term (MAME's `mon_w` split), add it; `64` straight
    after SDS even for the disk unit = bit 4 is not RDY there, and the BIOS read path must then be
    re-derived (BANK7@0x7E67-0x7E7E) before `sel_rdy` is removed.

    Which latch 0x04BE bit 4 and 0xCC follow needs a row added to the same `/FDC2` section.
    `tb_pc9821_fdc_2dd_bank` and `pc9821_fdc.sv` (`A_REG144`, `{3'b111, chgreg[0], ...}`) make them
    follow the interface strap (0x00BE bit 0, written by `out 0xBE`), not the 640K-mode DIP (0x00BE
    bit 3, read-only: 0 in both 640K modes, 1 in the 1M modes, `docs/bios-setup.md` Floppy disk mode
    row). In every capture the two move together (`FDMF0` BE=F4 04BE=EE, `FDMF1` F0/EE, `FDM0`
    FD/FE, `FDMF3` FB/FE, `FDMODE-XE10.TXT` FF/FE), so the separation is inference; NP2kai's
    `fdc_i4be` (`io/fdc.c:1216-1222`) is a constant FE and gates the windows on `chgreg` bit 0
    (`:1155`), with bit 3 of 0xBE a constant (`:1196-1203`), so it gives no answer. The extension
    (not yet in `sec_fdc2.inc`; `fdmode.s` only reads 0xBE): in a 640K-mode run (bit 3 = 0), save
    0xBE, `out 0xBE,0x01`, read 0xBE, 0x04BE, 0x94, 0xCC, 0x90, 0xC8; in a 1M-mode run (bit 3 = 1),
    `out 0xBE,0x00` and read the same; restore 0xBE and the 0x05D7 hand-back as the section does.
    Results: 04BE bit 4 and the 0x90/0xCC windows following the written bit 0 with bit 3 unchanged =
    the core; following bit 3 (or 0xBE bit 3 changing with the write) = the core's strap latch is
    the wrong source, rework `A_REG144` and the window gate. **Also done when:** these rows exist on
    the Xe10 and the core, and the bench follows them (or labels the NP2kai rule as a compatibility
    choice).

    The same `/M640` run answers the 640 KB FDC interrupt's masked request. `pc9821_interrupts.sv`
    keeps IRQ10 (slave IR2) a pure edge latch because it is not measured (`docs/interrupts.md`),
    while IRQ11 (the 1 MB FDC) drops a request raised and lowered while masked
    (`docs/probes/XE10T-XE10-FDC.TXT` `irq11_taken=0`). If the 640 KB line behaves like IRQ11 on the
    machine, a 640 KB-mode driver that masks IR10, runs a command and unmasks takes a stale
    interrupt on the core. Only the core's RST640 row exists
    (`docs/probes/core/XE10T-FDC2-CORE-M640.TXT`: `irr_pre=10 ... irr_end=14`, one rise at
    t_irq_art=315); the probe's RST640 row (0xCC <- 98, ten 0x5F, 0x18 with IR10 and IR11 masked,
    then the slave IRR and a second SENSE INTERRUPT STATUS) is the test. **Also done when:** the
    Xe10's RST640 row is captured, and then either IRQ10 is added to the slave's withdraw masks with
    a fail-first bench quoting the row (expected `irr_end` from the Xe10), or the edge latch is
    confirmed and the comment cites the capture.

201. **uPD4990A TIME SET: the folds no capture row measures.** **CAPTURE-PENDING.** The chip loads
    every set and folds a digit past its counter's end at once
    (`XE10Z /CAL`, `docs/probes/XE10Z-XE10.TXT:234-247`; `tb_pc9821_calendar_timeset`). The core's
    fold (`src/pc9821/rtc/pc9821_calendar.sv:153-169` `wire [7:0] ts_sec_b = in_sreg[7:0];`):
    seconds units >= A carry into the tens and zero (`ts_sec_uc`), tens >= 6 force 59 and preload
    the 1 Hz divider (`ts_sec_tc`); minute, hour, day and year units >= A become 0 (`ts_units`);
    minute tens >= 6 clear the tens; hour >= 24 becomes 00; month >= 13 becomes 1; weekday >= 7
    becomes 0; year tens >= A clear the tens; the day and month are otherwise loaded as sent (month
    0 included, `XE10Z` row `set=003012150320`). Only the XE10Z rows measure these, each at one
    value: the seconds' units at A and F (carrying), the day's units at A (not carrying), minute 60,
    hour 24, month 13, year A0, weekday 7. Everything else is inferred from them and open: units
    B..E in every field and A..F outside the seconds and the day; minute tens 7..F; hours 25..3F
    (and the hour's units past 9); month 14..15; weekday 8..F; the year's units A..F; seconds tens
    6/7 loaded directly (carry a minute or not); and how a folded day 00, day 32..39 or month 0
    counts on (`days_in_month` falls to 31 for an unknown month,
    `pc9821_calendar.sv:92-106` `function [7:0] days_in_month(input [7:0] m,`; `day_roll` is
    `c_day >= days_in_month`, `:141` `wire day_roll = hour_roll && (c_day >=`). The set restarting
    the second (first tick one second after it) is inferred from 28 reads 1.1 s apart that each
    moved exactly one second, not timed directly. No reference models any of it: NP2kai `calendar.c`
    has only the host-sync `calendar_set` (`:214`), and MAME's `upd1990a.cpp` MODE_TIME_SET (`:246`)
    is the 1990A and loads the shift register unfolded, so the Xe10 is the only source. Affected
    software: none known (a driver sets a valid time); the risk is a BIOS or SETUP path that sends
    an out-of-range digit. Probe: `XE10M /CALSET` (`tools/hwprobe/xe10t/sec_calset.inc`; pattern
    table `qc_pat`, hours `qc_hrs`; wire order sec min hour day month|wday year; each FOLD row sets
    BASE 10:00:00 10 Oct 2010, then the pattern, reads r0 at once and r1 1.1 s later). It already
    sets seconds units B-E, minute tens 7-F, hours 25-3F, month E-F, weekday 8-F, year tens B-F and
    units A-F. Its TICK row times the ARTIC from a set to the first change. The xe10-auto-2 kit
    skipped it in both runs (SKIP `reason=cal_invalid`): the Xe10's battery is dead and
    `qc_valid` (`sec_calset.inc:366` `qc_valid:`, refusal at `:669` `mov si, offset qc_bad`) refuses
    an invalid as-found date, so no row ran. **Done when:** (a) CALSET runs on the machine with a
    dead battery: add a mode (e.g. `/CALSET FORCE`) that skips `qc_valid`, takes a fixed valid T0
    (e.g. 2010-10-10 00:00:00) and restores that at exit (the restore path `qc_exit`, `:727`,
    already sets T0 + elapsed), or the clock is first set valid in the Xe10's SETUP; (b) `qc_pat`
    gains the rows it lacks: the minute, hour, day and month units B..E; day 00 and 32..39; month 0;
    seconds tens 6 and 7. The day and month rows set 23:59:59 so r1 (1.1 s later) shows how the
    folded value counts on (the form of the XE10Z rows `set=585923...`); a day-00 or month-0 row is
    also read after a further second or two so the roll to day 1 is seen; (c) the same binary runs
    on the core and the Xe10, captures committed under `docs/probes/` (core copy under
    `docs/probes/core/`); (d) `pc9821_calendar.sv` follows each read, with
    `tb_pc9821_calendar_timeset` rows whose expected r0/r1 are quoted from the capture (as the XE10Z
    rows at `tb_pc9821_calendar_timeset.sv:155` `XE10Z /CAL rows P0..P13` are). A row whose capture
    agrees with the current fold is a pin and is proven able to fail with `tools/mutate_bench.py`; a
    row where it disagrees fails before the fix and passes after. Reading the result: r0 = the
    folded value loaded; r1 = whether it counted on one second; a TICK row of about one second
    confirms the restart, a shorter or longer first interval means the core's divider preload
    (`ts_sec_tc ? HZ_DIV_MAX : 0`, `:198`) needs the measured phase.

204. **FDC write-side and FORMAT rows.** **CAPTURE-PENDING** (the rest) / **VERIFIED (HW)** (the
    three divergences below). `docs/probes/XAUTO2-XE10-FDW.TXT` (`XE10N /FDW`,
    `tools/hwprobe/xe10t/sec_fdw.inc` K6.1; columns of `sec=eq.z.e`: bytes equal to the written
    source, bytes 0x00, bytes 0xE5) holds the Xe10's WRITE DATA and FORMAT rows on cylinder 74. The
    core's run of the same binary is `docs/probes/core/XAUTO-CORE-FDW-full1.TXT`, taken before the
    D88 FORMAT, so its FORMAT rows still read `st0=40 st1=02`; take the core side again from
    `tb_pc9821_fdd_format_d88`/a card run. Rows that already match `pc9821_fdc.sv` and need no work:
    a TC at a sector end (`WR1` r=02), a TC inside a sector (`WRTC300` r=03), a TC below EOT
    (`WRTCEOT` st0=00 c=4A h=0 r=05, `XAUTO2-XE10-FDW.TXT:86` `WRTCEOT end=I`), an MT write ended by
    a TC on side 1 (`WRMT` st0=04 h=01 r=03, `:90`), FORMAT's result (`FMT74H0`/`FMT74H1`, C =
    cylinder, H = R = 08, N = 03, ST0 HD = head), and the read side's TC rows
    (`XE10T-XE10-FDC2A.TXT:37-41` `TC_R3`, `TC_MT0`, `TC_MT1`).

    **A. Three divergences the capture measures (fix with fail-first benches quoting the rows):**
    1. *MSR during WRITE DATA and FORMAT.* The machine shows CB alone (0x10) from the command to the
       interrupt, in the data phase too: `WR1 msr=10:11583:5` (`:82`), `FMT74H0 msr=10:25209:5`
       (`:78`), `FMT74H1 msr=10:23108:5,50:1:96867` (`:80`; 0x50 only as the result phase opens); no
       drive-busy bit (D0B..D3B) and no RQM while a DMA write runs. The core ORs `busy[...]` in at
       the command
       (`pc9821_fdc.sv:702` `if (cmd_is_write(cmd) || (cmd == 5'h0D)) busy[cur_p0[1:0]] <= 1'b1;`)
       and shows 0x90 while `wx_ok` (`A_MSR`: `x_wr ? (wx_ok ? 8'h90 : 8'h10)`), so its WR1 row
       reads `msr=11:387:4,91:11:222,D1:1:1765`. Drop the busy claim for WRITE/FORMAT (the comment
       at `:105-106` then holds for all four data commands) and show 0x10 for a DMA-mode write. RQM
       during a non-DMA (PIO) write is not measured: keep 0x90 there (datasheet/NP2kai readsector).
       SEEK/RECALIBRATE keep their busy bit: `RECALMSR msr=91:1:5,81:34672:11`,
       `SEEKMSR 81` (`:98-100`).
    2. *Bytes past a mid-sector TC.* The machine pads the rest of the sector with 0x00: `RB74H0`
       sector R2 (written by `WRTC300`, 300 bytes of pattern, source buffer zero past them) reads
       back `1024.726.1` (all 1024 bytes equal to the source, 726 zeros, one 0xE5), and
       `XR_R7` (`:128`, a 300-byte cut write on cylinder 72) reads `302.725.1` against R1's pattern
       (the first 300 bytes pattern, then zeros); the core keeps the medium's old bytes (`300.2.725`
       on its D88: the 0xE5 format fill survives) because `din_go` hands the medium's own byte to
       the pad (`pc9821_fdc.sv:424` `x_pad ? media_dout`). Pad a WRITE with 0x00 (FORMAT's pad keeps
       its fill byte `cmds[4]`), and re-pin `tb_pc9821_fdc_handoff` H5 (`cmp_raw` "the sector holds
       the 300 bytes, then its own bytes") and the hps write bench to zeros. This also resolves
       NP2kai's stale-buffer tail (NP2kai is not followed).
    3. *WRITE DATA reaching EOT with no TC.* The machine ends it as a read does: `WREOT` (`:88`, R5
       EOT6, 3072 bytes) st0=40 st1=80 (EN) c=4A h=0 r=06 (unstepped), dmacnt=03FF, both R5 and R6
       written (`RB74H0` 1024.4.4 each). The core ends it normally with C+1, R=1
       (`c=4B r=01 st0=00`) because the EN branch is read-only
       (`pc9821_fdc.sv:819` `else if (!x_wr && stp_cinc)`). Drop `!x_wr`. Bench: DMA write R5 EOT6
       with a 3-sector count, expect those result bytes and 1024 bytes left in the DMA count.

    **B. Still unmeasured (Xe10 test, extend `/FDW`, `sec_fdw.inc`, drive 1 unit 0, cylinders 72/74
    only, nothing runs on a non-scratch disk; add rows after `WRMT` in `fw_wlist`, each `NXROW` like
    `fw_wrmt`, formatted track from `FMT74H0/H1`):**
    - `WRTCMT0`: MT WRITE DATA R7 H0 EOT8, 2048 bytes (TC at the end of side 0's R8); `WRTCMT1`: MT
      R7 H0 EOT8, 10240 bytes (R7 R8 on side 0, R1..R8 on side 1, TC at the end of side 1). Record
      st0 (HD), c h r. The read twins give `TC_MT0 st0=00 h=01 r=01` (HD = the last sector's side)
      and `TC_MT1 st0=04 c=01 h=00 r=01`. The core's write path flips HD at a side-0 EOT TC
      (`pc9821_fdc.sv` X_WEND: `res0 <= {5'd0, (stp_flip ? ~x_hd : x_hd), x_us}`, NP2kai's rule). If
      the machine reports HD = 0 there, drop the flip for writes (a fail-first bench with
      `st0=00 h=01 r=01`); if 04, keep it and the `tb_pc9821_fdc_read` MT-TC comment's NP2kai remark
      stays for writes only.
    - `WREOTMT`: MT WRITE R7 H0 EOT8 with an 11-sector count (EN on side 1); the read twin
      `EOT_MT st0=44 st1=80 h=01 r=08` (`FDC2A:45`). `WRPAST`: WRITE DATA R7 with EOT6 (R > EOT,
      sector exists): record whether R7 is written (read it back), st0/st1, and c h r.
    - Not-ready WRITE DATA and FORMAT on an empty drive: in `/FDC2` (`sec_fdc2.inc` `f2_nr`, today
      AL = 0 READ ID, 1 READ DATA; the section writes nothing and an empty drive keeps that true)
      add AL = 2 (opcode 0x45, DMA armed memory-to-device, 1 sector) and AL = 3 (0x4D, N3 SC8, 32
      bytes) as `NRWR`, `NRFMT`; compare `NRRD ... t_end_art=8 msr=D0:1:6 st0=49 dmacnt=03FF`
      (`FDC2A:58`) and `NRID t_end_art=16` (`:57`). Results: same ST0 48|u, result at ~6-8 ticks =
      the core's `NR_DATA_CYCLES` (done, nothing to change); a different time or an MSR other than
      10 then D0 = give the write and FORMAT their own constant
      (`pc9821_fdc.sv:377` `Not-ready execution phase, ARTIC ticks of 3.255`, ARTIC ticks of 3.255
      us). Run on the Xe10 first, then the core with the same binary (`tools/hwprobe/README.md`),
      commit the capture under `docs/probes/`, decode with `xe10t_decode.py` and compare.

    **C. D88 layout.** A D88 sector stored shorter than its N keeps only its stored bytes
    (`tb_pc9821_fdd_write` W3b): the author's reading, to cite from NP2kai `diskimage/fd/fdd_d88.c`
    `fdd_write_d88` (not re-read here); no Xe10 can measure an image format.

    **Done when:** items A.1-A.3 land, each with a bench that fails before
    (`tb_pc9821_fdc_handoff`/`tb_pc9821_fdc_conform` for the MSR and the pad, `tb_pc9821_fdc_read`
    or `_handoff` for the write EN) quoting the rows above; the B rows are captured on the Xe10 and
    the core follows them with benches (or the item names the row that matched); `fdd_write_d88` is
    cited for C; and the `pc9821_fdc.sv` comments saying "not captured"
    (`:389` `A terminal count before EOT is not captured.`, `:805` `Not captured.`,
    `:820` `A write at EOT is not captured.`) and the busy comment
    (`:106` `The machine sets no busy bit for READ DATA /`) cite this item or its captures. Timing:
    the machine's WRITE/FORMAT results wait for the sector's angular position (`WR1` 52213 ticks,
    `WRTC300` 52124, `WREOT` 57102, `WRMT` 73203, `FMT74H0` 105667, `FMT74H1` 96869), as READ DATA
    does (`XE10T-XE10-FDC.TXT` `READ1` 51221 ticks, the core's `XR_R1` 369); the core answers within
    2-7 ms. That is a guest-visible latency trade, raised to the maintainer, not part of this item.

207. **Graphics GDC PITCH and DGD at 5 MHz.** **CAPTURE-PENDING.** At the 2.5 MHz GDC clock the
    graphics GDC's row step follows the guest's PITCH, halved by FIGS DGD, for WRITE and figures
    alike, as the Xe10's rows measure (`docs/probes/gdc-conformance/xe10-2.5MHz/GDCADDR.CSV`
    ADDR_PITCH_CARRY, e.g. `VP_039_D0 ... start=03FF0,2/E:3FF0:0000>FFFF|B:0017:0000>FFFF`;
    `GDPIT0.CSV`-`GDPIT3.CSV`, e.g. `P063_D1_VLINE` steps 0x1F; `tb_pc9821_gdc2_write` CHECK 9,
    `tb_pc9821_gdc2_figure_xe10`; `docs/gdc.md` "Graphics GDC: draw PITCH"). No capture covers the 5
    MHz GDC clock. `src/pc9821/video/pc9821_gdc2.sv` has, in the draw advance,
    `wire [15:0] adv_pitch_w = {8'd0, gdc_5m ? GDC2_PITCH : (d_gd ? {1'b0, gdc2_pitch[7:1]} : gdc2_pitch)};`
    with `GDC2_PITCH = 8'd40`: at 5 MHz the step is 40 words and DGD and the guest's PITCH are
    ignored. `gdc_5m` is `gdc_ff2_state[7] && gdc_ff2_state[8]` (`pc9821_system.sv`, the
    `.gdc_5m(...)` connection; the firmware's 5 MHz table opens `68 21 01 83 85`, 0x6A data 0x83 and
    0x85). The only evidence for 40 is NP2kai's reset value
    (`io/gdc.c:1107` `gdc.s.para[GDC_PITCH] = 40;`), a software default, not a measurement of a
    draw; MAME `upd7220.cpp` `get_pitch` (`m_pitch >> m_figs.m_gd`) has no clock term. The 5 MHz
    DISPLAY walks do read the guest's PITCH (PITCH 80 in the firmware's table, `docs/gdc.md`; NP2kai
    `vram/makegrex.c:286-291`, `vram/makegrph.c:147-151`), so a 5 MHz draw stepping the same PITCH
    as the display is the likely answer but is unmeasured. Software affected: none known (the BIOS's
    own 5 MHz mode set, `bios/bios18.c:483-487`, uses PITCH 80, so a guest that draws after it at 5
    MHz through the GDC would show a 40-word step against an 80-byte-pitch display). **Xe10 test
    (existing suite, no new probe):** the conformance suite `pc98-gdc-tests-v1.0-rc6` (binary-only;
    `docs/probes/gdc-conformance/README.TXT` "QUICK REAL-HARDWARE PROCEDURE"). Edit `MACHINE.TXT`
    (`GDC_CLOCK_RUN=5MHz`, how it was selected), set BIOS SETUP's GDC clock to 5 MHz and reboot
    (SETUP: hold HELP at power-on, as `tools/hwprobe/xe10kit/RUNLIST.TXT` STEP 4 does; the suite's
    banner records 0x054D/0x054C so a mismatch is visible; the 2.5 MHz capture's 0x054D was 0x50),
    run `CLEAN.BAT` then `RUNADDR.BAT` and `RUNPITCH.BAT` (or `RUNFULL.BAT`), copy the whole GDCRES
    directory to a new `docs/probes/gdc-conformance/xe10-5MHz/` (never merged with the 2.5 MHz set),
    and compare GDCADDR ADDR_PITCH_CARRY (pitch 1/39/40/41/80/255, dir 0 and 4) and GDPIT (22
    PITCHes x DGD 0/1 x dot, vline, hline, GCHRD, one-hot and full-MASK WDAT x 8 directions) row for
    row with the 2.5 MHz set; first confirm the banner says `clock=5MHz` and run GDCCURS/GDCSTATE
    rows unchanged. Outcomes: (a) y step = PITCH, halved by DGD, the same as 2.5 MHz: delete the
    `gdc_5m ?` term so `adv_pitch_w` follows the guest's PITCH and DGD at both clocks (the common
    case, and the simplest RTL); (b) y step = 40 words whatever PITCH and DGD say: the current RTL
    is right, keep it and cite the capture instead of NP2kai's reset value; (c) y step = 2 x PITCH
    or another function of the clock: encode it from the rows (clock-dependent shift on
    `gdc2_pitch`), still a `gdc_5m` term, with DGD as measured; (d) the suite's clock does not reach
    the GDC (rows identical to 2.5 MHz yet the banner says 5 MHz) would mean the select is not what
    `gdc_ff2_state[8:7]` models, which is a separate finding to open. Optional rows from the same
    run: a byte-width WDAT stream (GDCWDAT, which `tb_pc9821_gdc2_write` does not cover) and a CSRW
    that sets CSRR byte 2 bit 2. **Done when:** the 5 MHz GDCADDR and GDPIT rows are committed under
    `docs/probes/gdc-conformance/xe10-5MHz/`; `tools/gen_gdc_draw_vectors.py` (its `CAP` path and
    `GDPIT0..3` loop) emits a 5 MHz vector set and `tb_pc9821_gdc2_figure_xe10` plus
    `tb_pc9821_gdc2_write` CHECK 9 replay it with `.gdc_5m(1'b1)` (today the benches that
    instantiate the module tie it to 0, except `tb_pc9821_gdc2_equiv`, which randomises it against
    its own reference), the new rows FAILING on the current module wherever the capture differs from
    the 40-word step (fail-first; where the capture matches 40, the bench still pins it) and PASSING
    once `adv_pitch_w` follows the capture; `tb_pc9821_gdc2_equiv`'s reference is updated only if
    the RTL changes, and `docs/gdc.md`, the `GDC2_PITCH` comment and `docs/pc9821-port-status.md`
    (the GDC WRITE paragraph's "does not cover the 5 MHz drawing step") state the measured answer.

208. **EXECUTE DEVICE DIAGNOSTIC (0x90): the interrupt.** **CAPTURE-PENDING.** The core's two
    answers differ. `pc9821_ata.sv` completes 0x90 with an interrupt when nIEN is clear (the `8'h90`
    case: `irq_pend <= irq_pend || !irq_disable;`, status `ATA_READY`, ERROR 0x01). It also accepts
    0x90 with device 1 selected (`slave_ignores = drive_head[4] && (cmd != 8'h90)`).
    `pc9821_atapi.sv` raises none
    (`8'h90: begin   // EXECUTE DEVICE DIAGNOSTIC: drvreset, ERROR 0x01, no interrupt`), as NP2kai's
    `ideio_o64e` returns after the resets with no `setintr` (`cbus/ideio.c:814-835`). The Xe10
    capture records status 0x50 and ERROR 0x01 after 0x90 (`docs/probes/IDE.TXT:341-344`; the CF
    card of `docs/probes/KIT1-XE10-IDEPROBE.TXT:94` reads status 0x00, ERROR 0x01) but not whether
    INTRQ was raised; the `IRQ` section of those probes only watches IDENTIFY. So no capture backs
    either answer. `tb_pc9821_ata_conform` asserts the captured ERROR 0x01 and waives only the
    interrupt (`waive("diagnostic_irq", ...)`). `tb_pc9821_ata_linux_probe` L4 asserts the interrupt
    with device 1 selected on the strength of ATA-3 alone (its ERROR 0x0E comes from the machine:
    `docs/probes/XAUTO-XE10-IDEK.TXT` UNIT1; 0x01 once device 0 is selected). Which software depends
    on it: none known (the BIOS and NP2kai-era drivers poll status after 0x90).

    **Xe10 test.** Extend XE10N `/IDEKI` (`tools/hwprobe/xe10t/sec_idekirq.inc`; its capture
    `docs/probes/XAUTO2-XE10-IDEKI.TXT` has no 0x90 row, kinds EC, RD, RNX, EF, U1 only) with two
    kinds: DG0 (command 0x90, device byte A0) and DG1 (0x90, device byte B0), both read-only on the
    media. In `nki_setup` add `mov byte ptr [nki_cmdb], 0x90` with the device byte at `nki_tf+5` (A0
    / B0), set the new bits in `nki_ok` (always applicable once IDENTIFY passed), add the stems to
    `nki_stems`, raise the `cmp al, 5` bound in `nki_pass`, and add `DG0|DG1` to `IDEKI_TAG` and the
    kind list in `xe10t_decode.py` (about lines 2678 and 2806) with a synthetic-row selftest. Run
    `/IDEKI` on the Xe10 with its existing sequence: per trial, mask IR9 / IF=0 (mode M), IR9
    unmasked / IF=1 (mode I) and status polling (mode S), nIEN=0 and nIEN=1; the sample is slave IRR
    bit 1, 0x0433 bits 0-1 and the status byte over the 10 ms window, with no 0x064E read in modes M
    and I (a status read acknowledges INTRQ). Record per trial `irr1`, `w433`, `ent`, `seq`, `st`
    and `err` (and `pend_at_nien_clear` for the nIEN=1 rows, which says whether the interrupt is
    held while nIEN is set). Then run the SAME binary on the core and commit the raw capture under
    `docs/probes/`. Meaning: IRR bit 1 set / `w433`=01 / handler entry in mode I with nIEN=0 and
    none with nIEN=1 -> the Xe10 raises INTRQ: keep `pc9821_ata.sv`, make `pc9821_atapi.sv` raise it
    for 0x90 when nIEN is clear (and cite NP2kai as the divergence), and read DG1 for the device-1
    case (L4). No IRR change in any mode -> no interrupt: drop `irq_pend` from the `8'h90` case in
    `pc9821_ata.sv` (nothing else), keep the ATAPI model. IRR set only for DG0 or only for DG1 ->
    the device that answers drives it; the other device model follows the row. A held interrupt
    after nIEN is cleared shows the latch behaviour as for EC.

    **Done when:** the DG rows are captured on the Xe10 and committed, and `tb_pc9821_ata_conform`
    replaces `waive("diagnostic_irq", ...)` by a `check_machine` of the row (a fail-first bench: it
    fails on the unchanged RTL if the machine raises no interrupt, or on the ATAPI model if it
    does), expected values quoted from the capture. `pc9821_ata.sv` and `pc9821_atapi.sv` then give
    the same answer, and `tb_pc9821_ata_linux_probe` L4 cites the capture for its interrupt
    assertion with device 1 selected.

248. **PIT: a two-byte reload while the counter runs.** **VERIFIED (HW)** (the core diverges). XE10M
    `/IRQS` PRL (`tools/hwprobe/xe10t/sec_irqs.inc`, `qs_prl`) runs channel 0 in mode 2 at 0x1000
    (control 0x34, LSB 0, MSB 0x10), writes the LSB 0x80 of 0x2080 alone, times five reload
    intervals in ARTIC ticks, writes the MSB 0x20 and times five more, reading the status (control
    0xE2 on 0x77, then 0x71: OUT bit 7, null count bit 6) after the LSB, after the MSB and at the
    end. On the Xe10
    (`docs/probes/XAUTO2-XE10-IRQS.TXT:27`, `X IRQS PRL lsb=512,512,512,511,512 msb=513,1040,1040,1039,1041 st=B4F4B4`):
    (a) after the LSB alone the intervals stay 512 (0x1000), so the first byte is held and neither
    the running count nor a terminal count between the two bytes takes it; (b) after the MSB the
    first interval is still the OLD period (513) and only the next ones are 1040 (0x2080), so in
    mode 2 the completed word is taken at the next terminal count, not at the write; (c) the status
    is B4 after the LSB (null count 0), F4 right after the MSB (null count 1: the new count is not
    yet loaded) and B4 once it runs. The core's run of the same binary
    (`docs/probes/core/XAUTO2-CORE-IRQS-fbd1d1a7-s10.TXT:27`, `lsb=512,528,528,528,528 msb=1043,1040,1040,1040,1040 st=B4B4B4`)
    differs in all three. (a) `src/pc9821/timers/pc9821_pit.sv` writes the first byte straight into
    the reload register (`reload[ch][7:0] <= din;` in the `2'd3` case), and the running counter's
    next terminal count reloads {old MSB, new LSB} = 0x1080 (528). (b) and (c) the MSB write
    executes `count[ch] <= ... write_val` and `null_count[ch] <= 1'b0` at once (`if (write_load)`),
    so the first interval is 1043 and the status is never F4. NP2kai's
    `pit_setcount` (`io/pit.c:282-312`; the `PIT_RL_ALL` case, lines 295-305) updates the value's
    low byte at once and `pit_o71` (`io/pit.c:375-380`) restarts the event on the MSB, so it matches
    neither the machine's staged LSB nor its deferred load; the 8254 datasheet's mode 2 ("a new
    count loaded during a period takes effect after the current period") agrees with the capture.
    Unknown: mode 3 (the 8254 loads at the next half-cycle; no Xe10 capture of a two-byte write to a
    running mode-3 channel), and modes 0/1/4/5 (PMODE rows time loads from a stopped channel only).
    Keep them unchanged; `tb_pc9821_pit_reload_edge` (mode 3, master.lib BGM timer) and
    `tb_pc9821_pit_driver_rate` must stay green. Software: any driver that rewrites channel 0's
    count on every tick (master.lib `bgm_timerhook.asm` is the cited case in
    `tb_pc9821_pit_reload_edge`) sees one wrong period with the LSB-first writes; no title is known
    to break. **Done when:** a fail-first bench (new `tb_pc9821_pit_two_byte_reload`, replaying the
    PRL row; expected values are the capture's, quoted) sets mode 2 at 0x1000, writes the LSB of
    0x2080 and asserts every OUT0 period stays 0x1000 clocks of the PIT (+/-1 ARTIC-equivalent
    window), writes the MSB and asserts one more 0x1000 period then 0x2080 periods, and asserts the
    read-back status null bit = 0 after the LSB, 1 after the MSB until the next terminal count, 0
    afterwards. It FAILS on the current RTL (528 and 1043 are the core's run). The RTL stages the
    LSB (a separate holding byte, not `reload`) and, for a running mode-2 channel, holds the
    completed word pending until the terminal count with `null_count` set meanwhile; mode 0 and a
    stopped channel still load at the write. The core's run of XE10M `/IRQS` then matches the row.

249. **Keyboard 0x9C: typematic delay and rate.** **CAPTURE-PENDING.** The core honours only the
    value 0x70 of the 0x9C parameter and ignores the rest. `src/pc9821/input/pc9821_kbd.sv` ACKs
    both bytes (`8'h9C: begin repeat_inhibit <= (din == 8'h70);`, the opcode arm
    `8'h95, 8'h9C, 8'h9D: begin cmd_opcode <= din;`) and times every typematic with the fixed
    parameters `REPEAT_DELAY = SYS_CLOCK_HZ / 2` (500 ms) and `REPEAT_INTERVAL = SYS_CLOCK_HZ / 20`
    (50 ms); a break+make pair is sent per interval (`rep_pend <= 2'd2`). The references: NP2kai
    `keystat.c:213` and `:246-247` (`keyctrl.keyrep = dat;` after FA), `:36` (power-up
    `keyrep = 0x21`), `:283-284` (`if (keyctrl.keyrep != 0x70 && ...)`: 0x70 is "STOP AUTO REPEAT",
    every other value repeats at the configured `keyrepeat_delay`/`keyrepeat_interval`, so the
    parameter's delay and rate fields are never decoded); MAME `src/mame/nec/pc98_kbd.cpp:284`
    hard-codes `typematic_start(..., 500 ms, 60 ms)` and its header (lines 15-16) lists typematic as
    unmodelled ("break and make alternate", "depends on RTY?"). undoc98vol2 `io_kb.txt` (9Ch; not in
    the local tree, not re-read here) is recorded in the RTL comment as defining bits 6,5 as the
    delay and bits 4-0 as the speed, which makes 0x70 a 1000 ms delay rather than "inhibit"; no
    capture decides between the two. Affected software: none known (a program that sets 0x9C 0x70 to
    stop repeat is the only caller the references model; the BIOS does not alter the default), so
    the question is fidelity, not a failing title. No capture exists: `/KBDK`
    (`tools/hwprobe/xe10t/sec_kbdk.inc`) sends 0x9C and resets the keyboard before the parameter
    (header: "so a parameter they wait for is never sent"), and the "keyboard logs
    `s9C r00FA s70 r00FA`" comment in `tests/pc9821/tb_pc9821_8251.sv` has no committed source under
    `docs/probes/`. **Xe10 test (needs a person at the keyboard).** Add a section `/KBDR` to XE10M
    (`sec_kbdr.inc`, beside `/KBDK`; run the core first, then the Xe10, same binary, per
    `tools/hwprobe/README.md`): IRQ1 masked, 0x43 <- 16 then 17 (TxEN), drain 0x41. For each
    parameter P in 00, 20, 40, 60, 70, 21, 3F, 7F (in that order, the power-up default first as a
    control: read 0x41 once after the keyboard reset to log what the keyboard answers, then nothing
    else): write 0x41 <- 9C, wait TxRDY (0x43 bit 0) and log the byte read; write 0x41 <- P, log the
    byte read; print "HOLD ANY KEY 3 S" with the key chosen to be a plain repeating key (not
    SHIFT/CTRL/GRPH/CAPS/KANA/STOP, which are non-repeating) and poll 0x43 bit 1 for 3 s from the
    first make, recording each 0x41 byte with the ARTIC (0x5F) count at its arrival and the count of
    the last write. The person presses at the prompt, holds 3 s, releases, and waits for the next
    prompt; a full 0x43 reset (3A 32 16) between parameters returns the keyboard to its default.
    Record: delay = make to the first repeat byte, interval = spacing of later break+make pairs (and
    the break/make order and the gap inside a pair), and whether any parameter stops repeating.
    Meaning: delay and interval identical for all P except 70 = the keyboard ignores the fields and
    the RTL (500/50 ms, 0x70 inhibit) is right apart from the measured constants; delay varying with
    bits 6-5 and interval with bits 4-0 = undoc98's decode holds and 0x70 is NOT an inhibit (the
    RTL's `repeat_inhibit` is then wrong for 0x70 and NP2kai's 0x70 rule is its own invention); no
    repeat at all on any P = this keyboard has no programmable typematic. Also record the default
    (before any 0x9C) delay and interval, which fix `REPEAT_DELAY`/`REPEAT_INTERVAL` whatever the
    outcome. **Done when:** the capture is committed under `docs/probes/`, its decoder
    (`xe10t_decode.py`, with `--selftest`) checks the section, and the RTL follows it: delay and
    interval decoded from the parameter by the measured table (a compile-time table, not a runtime
    mux of constants) with a fail-first bench in `tests/pc9821/tb_pc9821_kbd_repeat_inhibit.sv`'s
    style (a held key; a 0x9C write of each captured P; the make-to-first-repeat and
    repeat-to-repeat clk counts quoted from the capture rows, 0x70's expected result from the
    capture). `tb_pc9821_8251`'s 0x9C 0x70 and 0x9C 0x21 checks are updated to the measured result,
    and the item closes. If the Xe10 keyboard ignores the parameter, the RTL stays and only the
    default constants follow the measurement.

250. **Keyboard link byte time.** **CAPTURE-PENDING.** `pc9821_kbd` paces KEY bytes one per
    `XFER_TICK_CYCLES = SYS_CLOCK_HZ / 1280` (781 us, `pc9821_kbd.sv` header: "XFER_TICK_CYCLES =
    26'(SYS_CLOCK_HZ / 1280)"; `pace_div` is loaded only on `deliver_key`). Command RESPONSE bytes
    are not paced: `deliver_resp = can_deliver && (resp_count != 2'd0)` has no `pace_ready` term,
    and the status RXRDY rises at once on the 0x41 write, so a guest that reads FA A0 80 back to
    back gets the three bytes one read apart. The comment's derivation is off: NP2kai
    `io/serial.c:154` `keybrd.xferclock = pccore.realclock / 1920;` is in CPU clocks, so one byte
    per 1/1920 s (521 us), not 1/1280 s; the 1280 coincides with the Xe10 measurement below, not
    with NP2kai. The link is 19200 bps, 11-bit frames, about 573 us / 1,745 bytes/s (undoc98vol2
    io_kb.txt). **Xe10 measurement** (XE10M `/KBDK`, `tools/hwprobe/xe10t/sec_kbdk.inc`; two runs,
    PIT counts at 2.4576 MHz, `CAL` rows give 49160 PIT per 6145 ARTIC per 20 ms): after a 0x41
    write the first byte arrives 4638-4946 counts later (1.89-2.01 ms); the gap between consecutive
    response bytes is 1844 and 1846 (0x9F, FA A0 80, run 1), 1848 and 1848 (0x9F, run 2), 1893/1899
    (0x99, FA FB), 1920/1898 (0x9D 60, FA 04): 750-781 us, 1,280-1,333 bytes/s. The loop polls, so
    each gap carries up to one poll period of error. Also measured: 0x96 answers a single FC (8 of
    8; NP2kai answers FA A0 83 only under `SUPPORT_PC9801_119`, `keystat.c:220-225`, the core
    answers FA A0 83 at `pc9821_kbd.sv` "Keyboard ID"), 0x95 and 0x9E and 0xA0 answer FC, 0x9C
    answers FA, 0x9D 60 answers FA 04 (the core sends FA 70|lock flags); `tb_pc9821_kbd` (lines
    146-152) asserts the NP2kai 0x96 answer, so those five rows (0x96, 0x95, 0x9E, 0xA0, 0x9D 60)
    are NOT yet the Xe10's. Affected software: none known for the byte time; the ITF identity burst
    (0x00 then 0x9F, `tb_pc9821_kbd_codes`) reads FA A0 80 and must keep doing so. **Next:** (1)
    commit the two `KBDK.TXT` captures (`XAUTO/KBDK.TXT` of both XAUTO runs) as
    `docs/probes/XAUTO2-XE10-KBDK.TXT` (and the first run); (2) the gap and first-byte latency also
    hold for key bytes only if the keyboard MCU sends make/break at the same rate: run `/KBDK`
    extended with a section that polls 0x43 and logs PIT counts of 8 key presses made at once (a
    chord, held for 1 s) to give the keyboard-originated byte gap (a person at the Xe10); (3) owner
    decision: the constant stays 1280 if the measurement stands (it is within 4% of the 750-781 us
    gaps and costs nothing); pacing the responses and the 1.9 ms write-to-first-byte latency would
    add guest-visible latency, so they are raised, not decided, here. **Done when:** the captures
    are committed, the 0x96/0x95/0x9E/0xA0/0x9D-60 answers follow them (fail-first `tb_pc9821_kbd`
    rows whose expected bytes come from the capture rows above), and the owner has recorded the
    response-pacing choice; a pacing change gets a bench in the style of `tb_pc9821_kbd_pace`
    asserting the 0x9F bytes arrive one tick apart with the tick from the capture.

251. **The PCMKIT capture run on the Xe10: SHBANK and the pad.** **CAPTURE-PENDING.** Two steps of
    the CF kit (`tools/hwprobe/pcm86ovf/mkpcmkit.py`, RUN.BAT steps 5 and 6) have no Xe10 capture
    yet, and neither has a core capture of the same binary. The kit's other steps are answered.
    PCMOVF is modelled (`docs/probes/XAUTO2-XE10-PCMOVF.TXT`,
    `docs/probes/XAUTO2-XE10-PCMAUD-ring.txt`; item 302 holds what it leaves open). OPNAX /G is
    benched (`docs/probes/XAUTO2-XE10-OPNAXG2.TXT`, `tb_pc9821_opna_brdy_return`,
    `tb_pc9821_opna_irq29_write`). IDE640 ran in the XAUTO runs; its 0x0640/0x0641 rows are followed
    up in item 307 (c).

    **(a) SHBANK: the 0xF8000-0xFFFFF window after 0x043D/0x043F write orders `SHADOWW.TXT` lacks.**
    Now: ONE register, `top_bank`, is written by both ports (`pc9821_iobus.sv`: `hit[HX_043D]` sets
    it to `BANK_ITF` for 00/10/18 and `BANK_BIOS_TOP` for 02/12; `next_bank_043f` takes an 0xEx
    select only `top_bank != BANK_BIOS_TOP`, otherwise the select is dropped). It is fitted to
    `docs/probes/SHADOWW.TXT` st01-st08 (`tb_pc9821_shadoww_states`): 043D=02 then 043F=E8 or EE
    still shows the BIOS top (st06, st03), and 043D=00 then 043F=E8/EE shows bank 4 = the ITF image
    / bank 7 (st04, st05). Not captured, so the single-register model is a guess:
    1. AFT x (043D=02, 043F=Ex, 043D=00; x = E0 E2 E6 E8 EE): the core answers the ITF, because
       043D=00 overwrites `top_bank` and the dropped select is lost. A machine with two latches (the
       043F bank kept under 02 and shown again at 00) would show bank x. E8 cannot tell the two
       apart on the Xe10 (bank 4 has the ITF signature); EE, E0, E2 and E6 can.
    2. RE0 (043D=00, 043F=EE, 043D=00): the core answers the ITF; a two-latch machine, bank 7.
    3. UND x (043D=02, 043F=x, every Ex): the core shows the BIOS top for all; E8/EE are the
       st06/st03 controls, the rest are new. qemu-pc98 (`mem_bankctl_write`) would move the window
       for every Ex.
    4. ALT/ALU a (043D=00, 043F=E8 or EE, then 043D=10/12/18) and ALX a (043D=a, 043F=E8): the core
       treats 10 and 18 as 00 (ITF) and 12 as 02 (BIOS top), from qemu `mem_bankflip_write`; no
       capture holds a 10/12/18 write at all. Test: run `SHBANK > SHBANK.TXT`
       (`tools/hwprobe/shbank/shbank.s`; interrupts off, no BIOS call while the window is switched;
       each row's name committed to disk before its writes, so a hang leaves the row as the last
       line; power-cycle, then run RUNJ) on the core first, then on the Xe10 (the PCMKIT `RUN` step
       5, ~a few seconds), then `python3 tools/hwprobe/shbank/shbank_decode.py <core> <xe10>`: each
       row's window is named by the REF rows' own signatures and printed against `core-fix` (the
       shipped model) and `core-old/QEMU`. Record: the ASF before/after rows (must match), REF
       E0-EE, and the verdict per row. Outcomes: every row `core-fix` -> recorded as matching, no
       RTL change; AFT/RE0 show bank x -> split the register (a 043D latch and a 043F bank latch,
       043D=00 un-overriding the bank), add the rows to `tb_pc9821_shadoww_states`; a UND row other
       than E8/EE moves the window -> the 043F hold-off is narrower than 'all Ex'; ALT/ALX 10/12/18
       differing from 00/02 -> change `next_bank_043d`. NEITHER on a row means a third behaviour:
       record it and model it from the signature. Software affected: none known (firmware bank
       switching only, `BANK6@0x5302-0x532A` per `tb_pc9821_shadoww_states`); the ITF and the BIOS
       top are otherwise reached through the captured orders.

    **(b) OPNAX /J: OPNA register 0x0E (the pad) against 0x0F bit 6 (INSL).** Now:
    `src/opna/pc9821_opna.sv` answers register 0x0E as `{2'b11, ssg_insl ? 6'h3F : joystick}`
    (`ssg_insl` is 0x0F bit 6; power-up 1; the six lines come from `pc9821_gameport.sv`
    `switch_lines`, active low, button 1 = bit 4), so the pad shows while bit 6 is clear (80 and 00)
    and FF for C0 and 40. This follows NP2kai `sound/fmboard.c:55-71` `fmboard_getjoy`
    (`if (!(opna->s.reg[15] & 0x40))`, joymng only then) and `tb_pc9821_opna_insl` (asserts
    80/C0/40/FF, deliberately not 00). MAME `bus/pc98_cbus/pc9801_86.cpp:90` reads the pad only when
    `(m_joy_sel & 0xc0) == 0x80`, so 00 differs. The Xe10 holds only the no-pad idle:
    `docs/probes/JOY.TXT` `after 188<-0F,188<-0E: FF` and `XE10T-XE10-OPNA2.TXT` `r0e=FF r0f=FF`; no
    capture holds a pad. Test: `OPNAX /J > OPNAXJ.TXT` (`tools/hwprobe/opnax/opnax.s` `sec_joy`;
    PCMKIT `RUN` step 6 or `RUNJ`): joystick pad in port 1; first prompt, everything released
    (SPACE); second, pad button A held (SPACE); Esc skips. It writes 0x07 bit 7, then for 0x0F = 80,
    C0, 00, 40 reads 0x0E twice after each and restores 0x0F/0x07; rows
    `JOY hold=NN r0f<-VV r0e=XX YY`. Run on the core with the same binary and a pad (or the
    keyboard-mapped pad), then the Xe10; `python3 tools/hwprobe/opnax/opnax_decode.py <capture>`.
    Expected with button 1 held: the core/NP2kai EF for 80 and 00, FF for C0 and 40; MAME EF for 80
    only; released: FF for all. Outcomes: 00 reads EF -> matches, recorded; 00 reads FF -> INSL
    gates on bits 7:6 = 10 as MAME: change `pc9821_opna.sv` to `ssg_insl` = (0x0F[7:6] != 2'b10) and
    fix `tb_pc9821_opna_insl` (assert 00); 80 reads FF with a button held -> the pad is not wired to
    this register (then check `pc9821_gameport.sv` `switch_lines` and the 0x1485 route) and the
    bench's premise changes. Affected: software that reads the pad through the OPNA (the PC-98
    joystick port games); none known to hit INSL = 00.

    **Done when:** SHBANK and OPNAX /J are captured on the Xe10 and on the core with the same
    binary, the captures are committed under `docs/probes/` (`XAUTO2-XE10-*` style names) and
    `docs/probes/core/`, and each answer is either in the RTL with a fail-first bench (SHBANK rows
    added to `tb_pc9821_shadoww_states` with expected values from the Xe10 rows; the 0x0E rows added
    to `tb_pc9821_opna_insl`, expected values from the Xe10 capture, not from MAME or the RTL) or
    recorded where it already matches (a line in `tb_pc9821_shadoww_states`'s and
    `tb_pc9821_opna_insl`'s WHAT THIS PROVES citing the capture).

252. **IRQ0 withdrawn on an unmasked OUT0 fall.** **CAPTURE-PENDING.** The master PIC is built with
    `.WD_UNMASKED(8'h83)` (`src/pc9821/interrupts/pc9821_interrupts.sv`, the `master` instance);
    `pc9821_pic.sv` computes `ir_wd_eff = ir_wd_fall & ((WD_MASK & imr) | WD_UNMASKED)` and ORs it
    into `ir_clr_all`, so a latched IRQ0 is withdrawn on every falling edge of PIT OUT0, masked or
    not (bit 0 of `WD_UNMASKED`; bit 1 is IRQ1, bit 7 the cascade). In mode 3 OUT0 falls every half
    period, so an unmasked request that is not taken in time (IF = 0 for more than half a period) is
    lost at the next fall, where an edge latch would hold it until INTA. What is measured:
    `docs/probes/IRQWD.TXT` section IRQ0 runs with IRQ0 MASKED and IF = 0, the channel reprogrammed
    to mode 3 (control word 0x36, divisor 0x1000) because the as-found status was `B0` (mode 0, OUT
    high); the master IRR bit 0 followed OUT (2826 falls, 2826 rises). The unmasked case, and a
    channel-0 control word that sets mode 0, are not measured. Section PITCH0
    (`tools/hwprobe/irqwd/irqwd.s`, `sec_pitch0`) sends only the LATCH command
    (`mov al, 0x00 / out dx, 0x77`, which changes no mode and leaves OUT as it was), so its row
    `PITCH0 IRR before ch0-write after = 01 01` shows only that a latch command does not clear the
    IRR, against NP2kai, which clears IRR0 on any channel-0 write to 0x77 including a latch
    (`io/pit.c:470-471`, `pit_o77`) and on a completed count load (`io/pit.c:378`, `pit_o71`).
    NP2kai never withdraws on an OUT0 fall itself (`pic_setirq(0)` at `io/pit.c:45` only raises), so
    no reference covers a fall that is not caused by a write; the unmasked fall rule rests on the
    masked row alone. `tests/pc9821/tb_pc9821_pit_irq_reprogram.sv` (a fail-first bench; its header
    cites `io/pit.c:378` and `:470-471` and IRQWD.TXT) pins the rule through a mode-0 control word
    while unmasked: the masked-only withdraw left a phantom IRQ0 that looped Might and Magic III's
    timer tick (BIOS INT 1Ch AH=03h, then `out 77h,20h` / `out 71h,80h`), commit `cb736fd7e`.
    Affected: any timer handler that re-arms the PIT inside its tick (Might and Magic III); a game
    with IF = 0 for more than half a timer period that expects the tick to arrive late instead of
    being lost (none known). The rule stays until measured. **Xe10 test:** extend
    `tools/hwprobe/irqwd/irqwd.s` with a section `IRQ0U` (same binary on the Xe10 and the core,
    after PITCH0; add a VERDICT row and a decoder case in `irqwd_decode.py`, new capture
    `docs/probes/IRQWD2.TXT`, the core's run under `docs/probes/core/`). Run with IF = 0 and the
    master IMR bit 0 CLEAR (IRQ0 unmasked; INTA never happens, so nothing is delivered; read the IRR
    with `pic_irr_m`, OCW3 0x0A). Always restore the saved IMR (bit 0 set as found, 7D) and the
    as-found channel-0 mode and count (`pit_status_count`, as `sec_irq0` does) BEFORE `sti`. (1)
    Mode 3 half-period falls: `out 77h,36h`, `out 71h,00h`, `out 71h,10h`, clear IMR bit 0, then the
    `sec_irq0` loop (32 x 65535 polls) counting IRR bit 0 falls and rises and recording IRR at the
    end; also record the first-seen IRR after a rise, to show whether it ever stays high across an
    OUT fall. (2) Mode-0 control word with the request pending: in mode 3 poll until IRR bit 0 = 1,
    then `out 77h,30h` (ch0, LSB+MSB, mode 0; OUT goes low) and read the IRR at once (A), then
    `out 71h,00h`, `out 71h,10h` (count load) and read it (B), then poll to the terminal count
    (about 1.7 ms at divisor 0x1000) and read it (C). (3) Mode-3 control word while OUT is high and
    IRR bit 0 = 1: `out 77h,36h` (no fall) and read the IRR (D). Meaning: (1) falls > 0 with an
    unmasked mask = the IRR follows OUT, `WD_UNMASKED` bit 0 is right for fall-driven loss; falls =
    0 and IRR stays 1 across OUT falls = an edge latch, drop bit 0 (`8'h82`) and the Might and Magic
    III loop must then be closed by the write-caused clear alone. (2) A = 0 with (1) falling =
    consistent with pin-following; A = 0 with (1) holding = the control write itself clears the IRR
    (NP2kai's rule), so narrow the withdraw to the write (an IRR clear from the PIT write decode,
    not an OUT-fall edge); A = 1 = neither clears it and the bench `tb_pc9821_pit_irq_reprogram` has
    no hardware basis (its expectation must be re-derived). B and C show whether IRR rises again at
    the terminal count (expected: a delivered request at mode 0's OUT rise). (3) D = 1 with A = 0 =
    pin-following (a write alone does not clear); D = 0 = a control word clears the IRR whether or
    not OUT falls. **Done when:** IRQ0U is captured on the Xe10 and the core with the same binary,
    the capture is committed under `docs/probes/`, `WD_UNMASKED` bit 0 follows it (kept, narrowed to
    the write-caused fall, or dropped) with `docs/interrupts.md`'s IRQ0 row updated to cite the new
    rows, and a fail-first bench (a mode-3 unmasked case with IF held low, plus
    `tb_pc9821_pit_irq_reprogram` re-pointed) quotes the captured IRR values; expected values come
    from the capture, never from the RTL. Open: whether the master's ICW1 selects edge or level
    trigger is not captured (a pin-following IRR is what a level-triggered 8259 shows); no register
    read-back exposes LTIM.

261. **Graphics GDC drawing cases no capture covers.** **CAPTURE-PENDING.** Three graphics-GDC
    answers rest on references or inference; `XE10L /GDCRUN` (`tools/hwprobe/xe10t/sec_gdcrun.inc`,
    rows generated by `gdcfig_gen.py --xe10l` into `sec_gdcrs.inc`; `XE10L.COM` is built by
    `make -C tools/hwprobe xe10t/xe10l.com`; `tools/hwprobe/xe10auto/mkauto.py` step `GDCRUN`)
    already runs the rows for all three, and no Xe10 or core capture of it is committed under
    `docs/probes/`. (a) **Arcs.** `tb_pc9821_gdc2_figure` asserts radii 1-100 in all eight octants
    against a transcription of NP2kai's `gdcsub_vectc` circle (`arc_s`: round(r - sqrt(r^2 - i^2)),
    r = D + 1); `pc9821_gdc2.sv` runs the MAME midpoint circle (`f_dsum_w`). The Xe10's own arcs are
    in `docs/probes/KIT1-XE10-GDCFIG.BIN`: full circles r = 15, 40, 70, 95 (plane G), DM = 19 arcs r
    = 55 octants 0-1 and the CCCC-patterned circle r = 30 (plane B). `gvdump_decode.py --compare`
    against `docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-GDCFIG.BIN` reports plane B 0 bytes differing
    and plane G differing only at rows 372-379 (the GCHRD GRCG-off character, not an arc), so the
    six circles agree dot for dot, but no bench replays the machine's pixels, and the GDCDRAW `ARC`
    rows are all `ERROR` on the machine (best-effort run) and unusable. (b) **Partial multi-bit
    MASK** (0x00FF, 0x0F0F, 0x5555). The core rotates the 16-bit mask one bit per x step and steps
    the word when the bit rotated out was set (`adv_mask_w`, `adv_wrap_p_w`/`adv_wrap_m_w` in
    `pc9821_gdc2.sv`; MAME `upd7220.cpp` `next_pixel`
    `if (m_mask & 0x8000) { m_ead += 1; } m_mask = rotate_left(m_mask);`). The captures cover only
    one-hot masks (GDCWDAT `STEP_*`) and FFFF (GDCADDR `BND_*`). If the rotate holds, `/GDCRUN`
    `WDAT_M00FF` (MASK 00FF, FIGS DC 7, one WDAT FFFF, direction 2, plane B, row 20) paints eight
    units into ONE word (masks 00FF .. 7F80, none with bit 15 set, union 7FFF before the per-byte
    bit reversal of CPU-visible VRAM) and CSRR reads MASK FF00 with EAD unmoved; `0F0F` and `5555`
    cross words. (c) **EAD width.** The WRITE walk's EAD is 19 bits (`d_waddr`, `adv_sum_w`); GVRAM
    takes only bits 15:14 (plane) and 13:0 (word), and CSRR byte 2 returns
    `{4'hF, EAD[19]?, EAD[18:16]}` as CURS WG bit 3 / EAD[18:16] (`gdc2_snd[2]`). GDCADDR
    `BND_3FFFF_D2` reads `01-00-F4` after 0x3FFFF + 2, so bit 18 exists on the machine (MAME masks
    `m_ead &= 0x3ffff`, `upd7220.cpp:1108`, which this refutes). Rows go down to 0x03FFF
    (`BND_03FFF_D6` ends 03FFD) and up to 0x3FFFF; none crosses EAD 0 or 0x7FFFF. The wrap is
    observable only through CSRR byte 2 and the EAD, not in GVRAM (0xFFFF and 0x7FFFF are both plane
    G word 3FFF): `/GDCRUN` `EAD00001_D6` (four units from 00001 downward) ends at 7FFFD
    (`FD-FF-F7`) on a 19-bit walk against 3FFFD (`FD-FF-F3`) on an 18-bit one, and `EAD7FFFE_D2`
    ends at 80002 -> `02-00-F0` if EAD wraps at 19 bits (a visible bit 19 is unmeasured). Software:
    none known (all three are the GDC's own corner cases). **Xe10 test.** Run `XE10L /GDCRUN`
    (alone, or the xe10auto step) on the Xe10 and on the core with the same binary, from a plain DOS
    boot; each row prints `X GDCRUN <tag> st= to= csrr=` then the nonzero words of its dump regions
    (`D<k> off:word`), or for `EAD*` rows the first and last 8 bytes of planes B, R, G, E on pages 0
    and 1 (`C<page><plane> lo= hi=`). Rows: `ARC5/20/63/127_0..7` (new radii, plane B, centre
    320,200), `WDAT_M00FF/0F0F/5555` and `LINE_M<mask>` (a 128-dot line under the same masks),
    `EAD00001_D6`, `EAD00001_D2`, `EAD10001_D6`, `EAD3FFFE_D2`, `EAD7FFFE_D2`, `EAD7FFFE_D6`. Record
    the CSRR bytes and the changed words. Outcomes: arcs equal the core's -> keep the midpoint
    circle; an arc differs -> refit `f_dsum_w` to the dots. `WDAT_M*` as predicted -> close (b);
    different -> the mask is not a plain rotate (record the per-unit words). `EAD00001_D6` `F7` and
    `EAD7FFFE_D2` `F0` -> keep 19 bits; `F3` -> 18-bit wrap, narrow `d_waddr` and `adv_sum_w`; `F8`
    -> a visible bit 19. Decode: add a `GDCRUN` row printer to `xe10t_decode.py` if its section list
    (it names `GDCRUN`) has none. **Done when:** the Xe10 and core `/GDCRUN` captures are committed
    under `docs/probes/`; a generator (like `tools/gen_gdc_draw_vectors.py`) turns the GDCFIG.BIN
    circles and the GDCRUN `ARC*` rows into a vector file that a bench replays through the arc
    engine with fail-first proof (a radius mutant fails); and `WDAT_M*`/`LINE_M*`/`EAD*` rows become
    `tb_pc9821_gdc2_write` `addr_case`-style checks whose expected words and CSRR bytes are the
    machine's.

263. **FDC: READ DATA's C after RECALIBRATE.** **CAPTURE-PENDING.** `pc9821_fdc.sv` keeps a track
    register `treg[u]` and `lasttreg[u]` (NP2kai `fdc_lasttreg`, io/fdc.c:21): SEEK sets both to the
    new cylinder (`treg[cur_u] <= cur_p1; lasttreg[cur_u] <= cur_p1`), RECALIBRATE sets only
    `treg <= 0`; a READ/WRITE DATA does `if (lasttreg != treg) treg <= cmds[1]` (the command's C),
    then reads on track `(treg << 1) + hd`. This is NP2kai's rule (io/fdc.c:549-550 FDC_ReadData,
    :435-436 FDC_WriteData; fdd_d88.c:390 `trkseek((treg << 1) + hd)`), a Windows 9x workaround
    (comment "170101 ST modified to work on Windows 9x/2000"). A uPD765A has no implied seek on READ
    DATA: the head stays where SEEK/RECALIBRATE left it and the sector header is matched against the
    command's C, so C != the head's cylinder ends in ND (ST0 = 0x40|hd<<2|us, ST1 = 0x04), or reads
    the head's own track if the IDs there are equal to C. MAME's upd765 has the implied seek only
    for enhanced controllers
    (`fi.pcn == command[2] || !(fifocfg & FIF_EIS)`, upd765.cpp:1966). `tb_pc9821_fdc_seek_track` S4
    (`recalibrate(0)`, `read_one(C=3)`, expects cylinder 3's data, track 6) follows NP2kai; it
    passes only because S3's SEEK left `lasttreg` = 2: after a RECALIBRATE with no earlier SEEK both
    are 0 and C is NOT adopted, so the rule is history-dependent. No capture covers a READ DATA
    whose C differs from the head's cylinder, and `docs/probes/XE10T-XE10-FDC2*.TXT` rows only read
    C0 H0. Affected software: none known (a Windows 9x floppy driver is the reason NP2kai has the
    rule; a BIOS READ after RECALIBRATE passes the cylinder it just recalibrated to). **Xe10 test:**
    a new `/FDC2` row `RCCSEL` (`tools/hwprobe/xe10t/sec_fdc2.inc`, next to `TC_R3`, which already
    issues READ DATA by DMA channel 2 on the disk drive and decodes C/H/R; decoder `xe10t_decode.py`
    FDC2 tags, README table; disk: any normal PC-98 2HD diskette, C = cylinder IDs, N = 3, 8
    sectors). Sequence per trial, unit u, H0, R1, EOT 1: (a) SEEK 3, RECALIBRATE, READ DATA C=3; (b)
    RECALIBRATE alone (after a reset or a SEEK 0), READ DATA C=3; (c) control: SEEK 3, READ DATA
    C=3; (d) control: RECALIBRATE, READ DATA C=0. Record per trial ST0/ST1/ST2, result C H R N, the
    first 16 bytes and a CRC of the DMA buffer, then a READ ID (its C = the head's cylinder).
    Reading: (a) ND/0x40 with READ ID C=0 = a plain uPD765A, the core's rule is NP2kai's choice
    (label S4 and the RTL comment as a compatibility choice, then decide whether a Xe10-faithful
    default wins, item 232-style owner call as it changes what Windows 9x sees); (a) reading
    cylinder 3's data with READ ID C=3 = the Xe10 adopts C and the core is right, S4 cites the row;
    (b) shows whether the machine's rule depends on history like NP2kai's. Core run of the same
    binary goes in `docs/probes/core/`. **Done when:** the row's machine capture is in
    `docs/probes/`, the core's run of the same binary matches it, and S4 (plus a no-prior-SEEK case)
    is changed to the captured answer by a fail-first bench or its comment cites the row as the
    reason NP2kai's rule is kept.

275. **0xA8 read-back in analogue mode.** **CAPTURE-PENDING.** `src/pc9821/video/pc9821_crtc.sv`
    returns the palette index unmasked in both analogue modes and masked in digital mode
    (`5'd20: io_dout_r = (mode2_16color || mode2_256col) ? pal_sel : (dig_a8 & 8'h77);`; the write
    side is `5'd20: if (mode2_16color || mode2_256col) pal_sel <= io_din; else dig_a8 <= io_din;`).
    The only hardware read-back of 0xA8 (`docs/probes/RDBACK.TXT`,
    `port=00A8 before=37 wrote=AB after=23 back=37`) was taken in digital mode (mode bytes `18 00`),
    so it fixes only the 0x77 mask there. The references disagree for analogue mode: NP2kai returns
    the full written byte in both 16- and 256-colour mode (`gdc_ia8` returns
    `gdc.palnum`, `io/gdc.c:913-919`; `gdc_oa8` stores it unmasked, `io/gdc.c:838-842`); MAME's
    `pc9821_a0_r` returns `pal_entry & 0xf` in 16-colour mode and 0 in 256-colour mode
    (`src/mame/nec/pc9821.cpp:188-208`). The comment above that RTL line ("Both software models
    answer the raw byte") is therefore wrong for MAME and is to be corrected with the capture.
    Hardware evidence for the neighbours: the analogue 0xAA/0xAC/0xAE reads drop the upper nibble in
    16-colour mode and return the full byte in 256-colour mode (`docs/probes/PEGCRD-XE10.TXT`), so a
    mask on 0xA8 in 16-colour mode is plausible. `tools/hwprobe/pegcrd/pegcrd.s` writes 0xA8
    (indices 00, 01, 02, 0B, 5A, A5, plus two alias indices in 16-colour mode) in both modes but
    never reads 0xA8 back, so no capture holds the row. Affected software: none known (drivers write
    the index and do not read it). **Xe10 test:** extend `pegcrd` (`pegcrd.s`, `pegcrd_decode.py`,
    its `--selftest`): in `write_entry`'s callers, right after `out 0xA8, idx` and the `iowait`,
    `in al, 0xA8` and print a line `16|256 A8 WROTE=xx READ=yy` for each pattern index, in the
    16-colour pass (0x6A = 01) and the 256-colour pass (0x6A = 07 then 21), plus the two alias
    indices (0xAB-style values with the upper nibble set, e.g. 5A and A5, are already in the
    pattern; add 0xFF and 0x80). Run the same binary on the core, then the Xe10 (`RUNPEGCR.BAT`,
    stdout to a file; the existing restore path puts 0xA8 back to 00). Outcomes: READ == WROTE in
    both modes keeps the core; 16-colour READ == WROTE & 0F (MAME) means mask 0xA8 to 4 bits in
    16-colour mode, 256-colour unmasked or 0 decided by its own row; 256-colour READ == 0 follows
    MAME; READ == WROTE & 77 would mean the digital mask also applies in analogue mode. **Done
    when:** the capture is committed as `docs/probes/` rows (the PEGCRD file), the RTL follows them,
    the RTL comment cites the capture rows instead of "both software models", and
    `tb_pc9821_gfx_palette` (or a crtc bench) writes 0xA8 = 0xAB (and 0x5A/0xFF) in 16- and
    256-colour mode, reads it back, and asserts the captured values (expected values from the
    capture, not from the RTL); the bench fails against the pre-fix RTL if the capture differs from
    the current answer, otherwise it is a pinning row labelled with the capture.

276. **EGC: the FG/BG write gate with the reserved selector 11.** **VERIFIED (HW)** for the data
    source and for the FG and MASK writes under 11 (the captures are still to be committed),
    **CAPTURE-PENDING** for the BG write. Core now: `src/pc9821/core/pc9821_iobus.sv` takes
    0x4A6/0x4A7 (FG) and 0x4AA/0x4AB (BG) only while `egc_fgbg[14:13] != 2'b00` and 0x4A8/0x4A9
    (MASK) only while `egc_fgbg[14:13] == 2'b00`
    (`hit[HX_04A6]: if (egc_gate && (egc_fgbg[14:13] != 2'b00))`), so selector 11 takes FG and BG
    and drops MASK. The `EGCWRITE` conformance rows (`W00_FG_x`, `W01_BG_x`,
    `docs/probes/egc-conformance/xe10/EGCWRITE.CSV`, bench `tb_pc9821_egc_regs` section D) cover
    selectors 00, 01, 10 only. NP2kai gates only MASK, on `fgbg & 0x6000` (`io/egc.c:166-170`); FG
    and BG are written unconditionally (`io/egc.c:160-164`, `:172-`). Machine, XAUTO GVST rows
    `EGC G11` and `EGC G11M` (identical in GVSTS, GVSTS2 and GVST of run xe10-auto-2, and in run
    xe10-auto's GVST; sequences in `tools/hwprobe/xe10t/sec_gvst.inc` `gs_xg3` and `gs_xgm`):
    - Data source. G11 writes FG 9 under 10, BG 6 under 01, sets 0x4A2 = 0x60FF and 0x4A4 = 0x1000
      (ope 1000), then does a word store at 0x0F04. The 4-5 byte pair of the planes reads p0=FFFF
      p1=0000 p2=0000, the same as selector 10 (G10) and unlike selector 01 (G01: p0=0000 p1=FFFF
      p2=FFFF). The machine takes the FG colour for word data under 11.
    - FG and MASK. G11M writes MASK FFFF under 00, FG 9 under 10, then under 0x60FF writes MASK 00FF
      and FG 000C, then selector 10 and the store: p0=0000 p1=0000 p2=FFFF at bytes 4-5, so FG 0C
      was taken and the full word was written (MASK 00FF was not taken). G00F (FG 0C under 00) gives
      p0=FFFF, so FG is dropped under 00. The core's gate agrees on FG and MASK. Core data path, to
      change: `src/pc9821/core/pc9821_egc.sv` `patreg_data_b`
      (`(fgbg_sel == 2'b01) ? bgc_b : (fgbg_sel == 2'b10) ? fgc_b : patreg_new`, about line 468)
      lets 11 through to `patreg_new`, so a pattern-source word store writes the pattern register
      (p0=0809 p1=4849 p2=8889 in the G11 row with the old pattern). NP2kai also writes the pattern
      register for word data under 0x6000 (`mem/memegc.c:1057-1065`, default branch), so NP2kai
      disagrees with the machine too. The byte path has the same selector test (`byte_data_b`,
      `byte_no_color` at about line 91, `(fgbg_sel == 2'b00) || (fgbg_sel == 2'b11)`). No capture
      has a byte store under 11 (the G rows are word stores), so the byte path stays until a byte
      row exists. The ROP-source use of 11 (`pat_b` picks `pb[1] ? bgc_b : fgc_b`, NP2kai `ope_nd`
      0x6000 at `mem/memegc.c:789`) is not measured either and is not part of this item. Affected
      software: none known (selector 11 is reserved; a title that leaves bits 14-13 at 11 with a
      pattern-write store is the only way to see it). **Fix:** in `patreg_data_b` treat `fgbg_sel`
      11 as 10 (FG) for word data; leave the byte path. **Xe10 test (BG write under 11):** add a
      `/GVST` EGC row `G11B` to `tools/hwprobe/xe10t/sec_gvst.inc` (`gs_xtab`, a register list like
      `gs_xgm`) with the sequence 0x4A0=FFF0, 0x4A2=0000, 0x4A8=FFFF, 0x4A2=20FF, 0x4AA=0006 (BG 6
      taken under 01), 0x4A2=60FF, 0x4AA=0003 (the write under 11), 0x4A2=20FF, 0x4A4=1000,
      0x4AC=0000, 0x4AE=000F, then the word store at 0x0F04 as in G01, and read the planes back with
      the EGC off. BG 3 taken means planes 0-1 read FFFF and plane 2 reads 0000; BG 6 kept (the
      write dropped) means planes 1-2 read FFFF and plane 0 reads 0000. The core's gate (BG taken
      under 11) matches the first; if the machine gives the second, the BG pair needs the same term
      as MASK (taken only for 01 and 10). Run it through XAUTO (`tools/hwprobe/xe10auto/mkauto.py`
      GVST lines) on the Xe10 and the core with the same binary. The 0x4A0-0x4AE registers are
      write-only, so the stores are the read-back. **Done when:** xe10-auto-2's GVSTS, GVSTS2 and
      GVST captures are committed under `docs/probes/` and the word-data fix cites their G11 rows
      (fail-first: a bench with the pattern preloaded to 0809/4849/8889, selector 11, ope 1000, a
      word store, expects planes FFFF/0000/0000, which the core now fails with the pattern); the
      G11B capture is committed and `tb_pc9821_egc_regs` gets a row asserting its result, with the
      iobus gate changed only if the machine dropped the BG write.

277. **GRCG TCR read: the plane-subset rows of the Xe10 capture, and the compare under 0x7C bit 6.**
    **CAPTURE-PENDING.** Now: `pc9821_grcg.sv` takes the tile-compare read only for
    `assign tcr_gate    = mode[7] & ~mode[6];` (the gvram arbiter's `grcg_tcr_gate` routes on it,
    `pc9821_gvram_arb.sv:141` `(!cpu_write && grcg_tcr_gate &&`), skips a disabled plane in the OR
    (`tcr_byte`, `mode[0] ? 8'h00 : ...`) and leaves byte lanes outside the CPU's byte enables at 0
    (`dout_q <= 32'd0`, `if (be_q[tcr_lane])`). The lane value is not guest-visible: the CPU samples
    only enabled lanes, so a word read's upper lanes need no capture. NP2kai agrees on the compare
    itself: `memtcr0_rd8/16/32` (`mem/memvram.c:161-243`) OR only planes whose `modereg` bit is
    clear, return the complement, and the dword is two word compares; its
    `vacctbl` (`i386c/cpumem.c:491`, `:495`) sends reads at 0x7C bits 7:6 = 10 to `memtcr` and at 11
    (0xC0) to the plain `memvram` read. The Xe10 capture exists and has no counterpart in the repo:
    `docs/probes/XAUTO2-XE10-GDCM.TXT:39-46` (`XE10L /GDCM`, `tools/hwprobe/xe10t/sec_gdcm.inc`
    `gm_tcr`): plane data B,R,G,E = F0,CC,AA,96 as written (plain B,R,G rows `TWR=` show F0,CC,AA at
    byte 0), tile p = (1<<p) ^ data, read at 0xA8000 as byte, word, dword with GRCG off at the end:
    `m=80 b=60 w=6060 d=60606060`, `m=81 61`, `m=85 61`, `m=8E FE` (planes R,G,E disabled: only B's
    `F0^F1 = 01` remains, so `~01 = FE`, which fixes the disabled-plane rule), `m=B0 60`, `m=F0 60`,
    `m=30 F0` (bit 7 clear: a plain B read). Byte, word and dword rows are equal at every mode
    (bytes 0-3 of each plane are uniform), so a dword read compares all four byte columns. Two facts
    follow. (a) With planes disabled the hardware agrees with the core's rule (m=8E exact;
    m=80/81/85 also fit if the E plane's compare operand is 00, which the probe never read plainly -
    the `TWR` `p3=FF` row is a plain read at 0xE000 - so 81/85 are not yet pinned). (b) **m=F0 (bits
    7:6 = 11) returns 60, the same compare as m=80, not the plain B byte F0**: the machine compares
    in RMW mode too, where the core (`tcr_gate` clear) and NP2kai (0xC0 row) do a plain plane read.
    No capture has m=C0 itself (m=F0 sets bits 5:4, which the core otherwise ignores), and no title
    is known to read in RMW mode (TH01 compares under 0x80:
    `th01/hardware/graph.cpp:200`, `th01/main/boss/b20m.cpp:1210`). Nothing else cites these rows
    (`docs/probes/README.md` lists the file for TRACE only). **Test (Xe10):** extend `gm_tcrm` in
    `tools/hwprobe/xe10t/sec_gdcm.inc` and re-run `XE10L /GDCM` (no new section; same dump, tile and
    read code): add 0xC0, 0xC1, 0xCE, 0x40 (RMW with bits 5:4 clear, and bit 6 alone), and the
    single-plane masks 0x8D (only R), 0x8B (only G) and 0x87 (only E) beside the captured 0x8E (only
    B), and dump E with GRCG off at 0xE000 before the rows. Record `b`, `w`, `d`. m=C0 = `60`: the
    machine compares whenever bit 7 is set, so `tcr_gate = mode[7]`, the NP2kai `0xC0` read path is
    wrong for the Xe10 and the RMW-mode write path stays; m=C0 = `F0` (plain) with F0 = 60: bits 5:4
    matter on a read - say so in the core only after a second boot; 0x40 = `F0`: bit 7 alone gates.
    The single-plane rows give each plane's compare operand and settle (a) for E. **Done when:** the
    extended capture is committed under `docs/probes/` (README row names the TCR rows),
    `tb_pc9821_grcg_ops` run_rd_tcr gains rows for the plane subsets 8E/8D/8B/87 (the B,R,G,E data
    and tiles above, expected values from the capture) and, if C0 reads 60, a C0 row with `tcr_gate`
    changed and a bench that fails before the change; the bench's NP2kai-transcribed
    `pc9821_grcg_ref.sv` gets the same rule noted as a measured override.

287. **Top-window shadow: which terms gate a store into the 0xF8000-0xFFFFF shadow (bank, the
    0x043F=80 enable, the 0x053D gate).** **CAPTURE-PENDING.** Core now:
    `pc9821_memory_map.sv:207` `assign fw_shadow_store  = fw_window && cpu_write && bios_ram_gate;`
    (no bank term, no `top_shadow_en` term); the read
    (`:210-212` `wire fw_bios_top_visible = (top_bank == 4'd9);`) needs `fw_bios_top_visible`
    (`top_bank == 4'd9`), `top_shadow_en` (set by a 0x043F high nibble 8,
    `pc9821_iobus.sv:501,1609` `wire next_top_shadow_en = (lane_wdata[7:4] ==`; cleared only by
    reset), `bios_ram_gate` and `fw_shadow_dirty`. A store under ANY bank therefore lands in the
    shadow and shows after a switch to 0x043D = 02. What the Xe10 measured: the only store captured
    under a non-top bank is `docs/probes/SHADOWW.TXT:216,228` (probe2 /SHADOW /WRITE: gate 0x053D =
    1F, 0x043D = 00 (ITF), 0x043F left at its first-touch C4, `SHADOWW.TXT:145`; A5 stored at F8E90
    through ES=98E8:0010, then 57 put back through F8E8:0010): read under 043D = 02 afterwards F8E90
    = 04, the value the ITF's own boot store left (`:141` as found `04 B8 B804`, rows st01/st03/st06
    `00/04`), NOT A5 or 57. The core, given that store, reads A5 or 57: they disagree, and the A5
    landing place was never seen (that capture predates probe2's flat 0x98E90 discriminator,
    `probe2.s` `sh_read_98e90`, so the store may also have gone to flat 98E90). The ITF's real store
    (BANK4@0x19D4, the drive bitmap the IDE option ROM reads at BANK3@0x078E;
    `tests/pc9821/tb_pc9821_memory_map.sv:672` `IDE option ROM reads the byte at 0xF8E90`) is made
    after the ITF's own `out 0x43F,0x80` (BANK4@0x1D0/0x19CE;
    `tb_pc9821_shadow_romsum.sv:14` `ITF installs 0x043F with out 0x43F,0x80`), so the probe's store
    differs from it in at least the 0x043F=80 enable: either the shadow store needs that enable (a
    `top_shadow_en` term), or the ITF-bank store is dropped and the ITF's byte arrives another way.
    No capture separates these. References: qemu-pc98 `hw/i386/pc98-mem.c:376-381` backs the RAM
    alias only when `top_bank == BANK_BIOS_TOP && bios_ram_gate` (so an ITF-bank store is a ROM
    write, dropped; the Xa7's latch at :335-338 is a PCI-config-0x69 path, `has_pci` only), and a
    0x043F E0-select (`:695-698`) pages the RAM from 0xE8000 (`ram_src`), not 0xF8000, so a bank-7
    store would land in 0xE8E90 and not show under 043D = 02; NP2kai models no shadow
    (`io/necio.c:25-37` only toggles `CPU_ITFBANK`). Evidence order: only the SHADOWW row is
    hardware. **Affected software:** none known beyond the ITF/IDE option ROM drive bitmap (already
    04). **Xe10 test:** extend `tools/hwprobe/shbank/shbank.s` (no memory write today; its row table
    is `port,value` triples; add a pseudo port 0xFFFF = store byte at F8000:0E90 and use a distinct
    value per row; the signature already holds F8E8F/F8E90; the PCMKIT RUN.BAT runs it) with rows,
    each: gate as found (0x053D = 1F), cli, no DOS call, reads of F8E90 before the store and after
    it in the same bank, then after 043D = 02; each row's name committed first, as the other rows:
    W0 `043D=00, STORE A0` (SHADOWW's state, with the discriminator: also read flat 98E90 and put it
    back); W1 `043D=00, 043F=80, STORE A1` (the ITF's own state); W2 `043D=00, 043F=EE, STORE A2`
    (bank 7; also read F8E90 in place and E8E90 under 043D=02 gate on); W3
    `043D=00, 043F=80, 043F=EE, STORE A3`; W4 `043D=02, STORE A4` (the top-bank control; it also
    tells whether that store lands, needed for the put-back); W5 `W1` with 0x053D = 1D (gate off
    control, expect no change); last `043D=02, STORE 04` to put the as-found byte back. Run on the
    core first, then the Xe10, the same binary, a power cycle after (a landed A-value changes the
    drive bitmap until the next ITF POST). Meaning: W1 = A1 and W0 = 04 -> the store needs the
    0x043F=80 enable: add a `top_shadow_en` term to `fw_shadow_store`; W1 = 04 too -> the ITF-bank
    store is dropped (then the ITF's own path needs finding: the next probe is a 0x0461/0x043D walk
    around BANK4@0x19D4); W2/W3 = A2/A3 under 043D = 02 -> bank 7 reaches the shadow (the core's
    current answer for banks other than 8; keep); W2 = 04 with A2 seen only in place or at E8E90 ->
    qemu's 0xE8000 alias: bank 7 stores must not reach the 0xF8000 shadow; W4 not A4 -> the shadow
    is not writable under the top bank itself, re-read the premise; W5 changed -> the gate is not a
    term. **Done when:** the SHBANK store rows are captured on the Xe10 and the core (the core's
    capture under `docs/probes/core/`), the Xe10 file is committed under `docs/probes/`, the RTL's
    store terms match the rows, and `tb_pc9821_memory_map` asserts each row (store under the bank,
    switch to 043D = 02, read F8E90) with expected values from the capture; fail-first on the row(s)
    the core now answers differently (W0 at least: core reads the stored value, capture 04), with
    `tb_pc9821_shadow_romsum` (the ITF's own 0x043F=80 then store) kept green.

291. **z486 against the Xe10's CPU (CPUEDGE): the core recapture, the flag rules.** **VERIFIED
    (HW)** / **CAPTURE-PENDING**. The CPU replicates the Xe10's own Am486DX4 (`docs/policies.md`).
    `tools/hwprobe/cpuedge/cpuedge.asm` (`CPUEDGE.COM`) ran on the core
    (`docs/probes/core/CPUEDGE-CORE-r6-c3ef0e7b-s5.TXT`, z486 fork e6a6ae3) and on the machine
    (`docs/probes/CPUEDGE-XE10.TXT`);
    `python3 tools/hwprobe/cpuedge/cpuedge_decode.py --compare docs/probes/core/CPUEDGE-CORE-r6-c3ef0e7b-s5.TXT docs/probes/CPUEDGE-XE10.TXT`
    lists 306 differences. Groups C (IRET with NT stores the old task first), D, G, L, N (no CR4, no
    CPUID, AC toggles), O, P and Q match. By case: (A) a near/far JMP/CALL beyond the CS limit in
    real and V86 mode faults at the transfer, nothing pushed (rows A-*; the Intel SDM's JMP/CALL
    Operation checks in every mode, 86Box agrees); (M) MOV CR/DR with mod != 11 is a three-byte
    register form (M-SREG-CRMOD; the SDM: "the mod field is ignored"); (R) the #DB taken on a #DB
    delivery's push leaves DR6.B0-B3 = that push's match only (R-DB-FRAME d6=FFFF0FF1; the SDM: "may
    clear bits 0-3"); (K) of F2 and F3 on CMPS/SCAS the first prefix wins (K-REP-BOTH; no manual or
    emulator says so); DAA/DAS set OF to the signed overflow of AL plus/minus the correction (I-DAA,
    I-DAS, every trial). The vendored z486 (fork 2dbd0bc) carries all five
    (`docs/z486-local-patch.md`, "CPU behaviour taken from the real machine"); R and K are adopted
    on the capture alone, although no independent source corroborates them (the exceptions to item
    168's rule). (B) a task switch to a TSS below its minimum limit stores the outgoing task
    (selector slots written as words), marks the short target TSS busy, then raises #TS(selector)
    with RF=0 in the pushed EFLAGS; z486 checks the limit first and touches neither TSS, as the
    Intel486 PRM (Table 7-1, 9.9.10) orders it, and pushes RF=1. z486 keeps its order. The CPUSUITE
    run's #GP for the same JMP through a task gate (`ts_short_limit` `data=480D0021`,
    `docs/probes/CPUSUITE-XE10-run4.TXT` line 116) does not appear here (#TS(0040)). Undefined
    results, measured and not matched (`docs/policies.md`: no logic is spent on them unless software
    depends on them or the match is free): (E) an o32 PUSH Sreg with no wrap writes 2 bytes, the
    slot's upper half kept (E-*-DS-SP4; the SDM allows it); z486 writes the selector zero-extended.
    (F) a switch to a 286 TSS leaves the upper halves of EAX-EDI and ESP FFFFh (86Box and test386
    agree); z486 keeps the outgoing task's. (H) BSWAP r16 leaves r16 = the low word of the 32-bit
    swap, the upper half kept (item 168 (B) 3); z486 swaps all 32 bits. (I) MUL/IMUL (every form)
    and DIV/IDIV write SF, ZF, AF and PF whatever the incoming flags; after MUL/IMUL ZF = (the full
    product is 0) in every trial, and SF, AF and PF follow no rule the eight operand pairs per form
    (rows I-MUL8..I-IDIV32, I-IMUL-RR, I-IMUL-RRI, each pair run under two incoming-FLAGS values)
    determine (DIV agrees with z486's DIV flags in half the pairs; z486's IDIV keeps the incoming
    flags). AAA: PF = parity of AL+6 (adjusting) or AL, SF = ZF = OF = 0; AAS: PF = parity of the
    result AL, SF = AH bit 7, ZF = OF = 0; AAM and AAD match. Each rule fits every trial of its row.
    (J) D0-D3 /6 (the SAL alias) sets AF (z486 clears it; row J-8C-SHIFT6, `tj_8cshift` in
    `cpuedge.asm`: AL=81h/AX=8001h, count 1, result FLAGS 0813h, i.e. AF set; /4 is not in the
    table); 0F 07 raises #DB after two bytes (J-0F07 `v=01`; item 168 (B) 2; z486 #UD); the other
    reserved encodings match.

    **Still to capture, on the core alone** (no Xe10 needed): CPUEDGE built from the committed
    `cpuedge.asm` and run on the core at the vendored z486 (fork 2dbd0bc), the same steps as the
    README's "CPUEDGE on the real machine" (plain DOS, no EMM386, `RUNCE`; the shutdown rows reset
    the CPU alone), committed unmodified as `docs/probes/core/CPUEDGE-CORE-<rev>.TXT`; then
    `cpuedge_decode.py`'s `CORE_CAPTURE` (line 29) points at it, its `Z486` table is brought to it,
    and `docs/probes/core/CPUEDGE-Z486-EXPECT.txt` is regenerated with `cpuedge_decode.py --expect`
    (the decoder's `--selftest` fails while the file is stale). Expected after the recapture: the
    `--compare` against `CPUEDGE-XE10.TXT` drops every A, M, R, K and I-DAA/I-DAS row from the
    difference list; what remains is B, E, F, H, I (MUL/IMUL/DIV/ IDIV, AAA, AAS flags) and J, plus
    the CR0 MP bit (core 30h, machine 32h, `docs/probes/README.md`) rows. A row of A, K, M, R or
    I-DAA/I-DAS that still differs is a fork bug to fix in the fork first (AGENTS.md "The CPU: fork
    first").

    **Still to capture, on the Xe10** (CPUEDGE extended, NASM; run on the core first, then on the
    machine, the SAME binary, per `tools/hwprobe/README.md`; commit the new `.TXT`s beside the
    existing ones):
    1. MUL/IMUL/DIV/IDIV flags: extend the `I` trial tables (`i_mul8` .. `i_idiv32`, one `TE` row
       per operand pair, registers and FLAGS in and out as now) to a sweep that can fix a rule: for
       each form, operands with every combination of the result's low byte parity, bit 7, bit 4 and
       zero/nonzero for MUL/IMUL (a product's low byte 00, 01, 0F, 10, 80, 8F, FF, and a non-zero
       high half), and for DIV/IDIV quotient/remainder pairs of every parity, sign and bit-4
       combination; at least 32 pairs per form, each under incoming FLAGS = 0 and = 08D5h. Record
       SF, ZF, AF, PF per trial. Outcomes: a rule that fits every pair (for example SF/PF from the
       product's low byte or the remainder, AF from a fixed source) is written into z486 only if
       software depends on it or the match is free (policies); no rule fits: the flags stay
       unmatched and the item records the rows as the evidence.
    2. SHL /4 AF: add `JOP3 j_d0_4, 0xD0, 0xE0` (and D1/D2/D3 /4) rows beside `j_d0_6` in
       `tj_8cshift`, the same inputs (AL=81h count 1, AX=8001h, CL=1). Outcome: /4 also sets AF (the
       machine's shifter sets AF for both encodings; z486 then sets AF for /4 and /6) or /4 clears
       it (only the /6 alias differs; z486 changes /6 alone). The documented SAL/SHL AF is undefined
       in the SDM, so no manual settles it.
    3. B and `ts_short_limit` side by side: run `CPUSUITE` (`ts_short_limit`, vendored run
       `docs/probes/CPUSUITE-XE10-run4.TXT`) and CPUEDGE group B (`/C:b`) in one DOS session with
       the same CR0/IDT state, the program's own `data=` printed. Outcome: both #TS(0040) means
       CPUSUITE's #GP came from its different set-up (record which field differs, e.g. the gate's or
       TSS's limit/type); a #GP in the suite and #TS in CPUEDGE again confirms two distinct paths
       and the B ordering note above stays.

    **Done when:** the core's CPUEDGE capture at fork 2dbd0bc is committed,
    `cpuedge_decode.py --compare` against `CPUEDGE-XE10.TXT` shows A, K, M, R and I-DAA/I-DAS rows
    identical (the fail-first evidence is the r6 capture, where they differ, and the fork's own
    CPUEDGE programs; expected values come from the machine capture, never from z486), the
    `--selftest` and `check_*` gates pass with the regenerated `CPUEDGE-Z486-EXPECT.txt`, and the
    three Xe10 captures above are taken, committed under `docs/probes/`, compared, and either a z486
    rule is added in the fork (then re-vendored) or each result is recorded as unmatched with its
    reason.

292. **Beeper volume: which software-DIP byte the beeper follows.** **CAPTURE-PENDING.** The core
    takes the beeper volume from 0x871E bits 3:2 of the bank 0x8F1F bit 6 selects: `pc9821_iobus.sv`
    `assign beep_vol = sdip_ctrl[6] ? sdip_vol_b : sdip_vol_a;` (the two shadows load from sdip[3] /
    sdip[15] writes, power-up from `sdip_powerup(3)` = 0x3E, so code 3, and `sdip_powerup(15)` =
    0x80, so code 0 = mute); the volume reaches the audio mix as `beep_vol` (`pc9821_audio_mix.sv`,
    linear 0/1/2/3 x 1024, NP2kai `io/dipsw.c:44-57`, `sound/beepg.c`). The machine's two banks read
    as bank A `3E` and bank B `80` at idx 3 (`docs/probes/XE10CFG-XE10-CFG0.TXT` rows
    `SDIPA0 7C 02 76 3E ...`, `SDIPB 8F 80 80 ...`). So while bank B is selected the beeper would be
    muted. The ITF selects bank B during POST (`BANK4@0x47A`, `@0x7E9`, `BANK3@0x2E9`) and every
    firmware accessor returns the select to 0x80 straight after (`tools/hwprobe/xe10cfg/xe10cfg.s`
    header, `BANK3@0x22E6-0x22F7`), so no known software beeps with bank B selected: the effect is a
    POST-time beep at most, none known for DOS software. Open facts: nothing on the Xe10 has
    measured the beeper amplitude against 0x871E at all (the core's whole ladder rests on NP2kai,
    which has no banks and no 0x8F1F select; `docs/probes/RDBACK.TXT:162` only shows the 0x871E bits
    3:2 read back in bank A), nor whether a write to 0x871E under 0xC0 stores bits 3:2
    (841E/851E/861E writes do land in bank B, `docs/probes/XE10Z-XE10.TXT:210-214`; 0x871E was only
    round-tripped in bank A, `XE10CFG-XE10-CFGWR.TXT`). **Xe10 test (new probe `beepvol`, modelled
    on `pcmvol`; kit folder = next free `xe10kitN`, audio recorded from the LINE OUT as in
    `tools/hwprobe/README.md`'s pcmvol steps):** no existing section covers it (grep of
    `tools/hwprobe` and `docs/probes` finds no beeper-amplitude capture). Plain DOS, no sound
    driver. Setup: read bank A 0x871E (`out 8F1F,80; in 871E`), bank B 0x871E
    (`out 8F1F,C0; in 871E; out 8F1F,80`); program PIT channel 1 control 0x76, divisor 0x04CD (2000
    Hz, as `tests/pc9821/tb_pc9821_beeper.sv` and the firmware beep `BANK4@0x4B2B`); keep the beeper
    audible with `out 0x37,06` for each 1.0 s segment (ARTIC-paced) then `out 0x37,07` and 1.0 s of
    silence. Segments (A = bank A's 0x871E bits 3:2, B = bank B's, S = the bank 0x8F1F selects, only
    bits 3:2 changed, the rest of each byte kept): (1) S=A, A=0,1,2,3, each twice, B=0; (2) S=A,
    A=3, B=0; (3) S=B, A=3, B=0; (4) S=B, A=0, B=3; (5) S=A, A=0, B=3; (6) S=B, B=0,1,2,3 with A=3,
    then A=0. Print the 0x871E read of both banks before and after every segment (`SDIPA`/`SDIPB`
    rows) and the 0x8F1F select used. At the end restore both bytes to the values read first,
    `out 8F1F,80`, `out 0x37,07`, and print the restored reads; the odd-parity check the ITF runs on
    these bytes (`BANK4@0x6BA-0x726`) would fail on a byte left changed, so power-cycle if a run
    aborts. Run on the core first, then on the Xe10 with the same binary; decode RMS per segment
    from the WAV (as `pcmvol_decode.py`) normalised to segment 1's code 3. Results: (2) loud and (3)
    silent, (4) loud and (5) silent = the volume follows the selected bank (core as it is); (2) loud
    and (3) loud, (4) silent = bank A only (`beep_vol` becomes `sdip_vol_a`, bank B's shadow and its
    write arm go); (3) silent and (4) silent = something else (selected bank's byte, but bank B's
    0x871E read-back differs from what is stored: record it); (1) flat across the codes = the Xe10
    beeper has no software volume (then the OSD Beeper level is the only control and the 0x871E
    codes and `pc9821_audio_mix`'s ladder are NP2kai-only; raise it, do not change it unsupervised);
    the ratios in (1) and (6) give the Xe10 amplitude ladder (linear 1:2:3 as NP2kai, or other).
    **Done when:** the Xe10 capture is committed under `docs/probes/` (`BEEPVOL-XE10.TXT` and the
    WAV's per-segment levels), the same binary's core capture matches it, and `tb_pc9821_beeper`
    (the claim line on bank-selected volume in its header) fails before and passes after on the
    capture's expectations: for "bank A only" a bank-B select with the two banks at different codes
    must leave the amplitude at bank A's code; for "selected bank" the existing assertion stands and
    the capture is cited in place of the qemu `sdip_index` mapping; for "no software volume" the
    ladder bench is replaced by the measured law. Expected values come only from the capture rows.
