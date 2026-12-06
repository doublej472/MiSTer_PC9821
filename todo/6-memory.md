# 6. Memory: the SDRAM controller and its bridges

161. **A DMA byte behind a posted PEGC store.** **WORK.** A uPD71071 byte takes the CPU's route for
    its address (`tb_pc9821_dma_route`; the machine agrees in every measured window,
    `docs/probes/DMAROUTE-XE10.TXT`), but the two are not ordered against a CPU packed/aperture
    store still held in `pc9821_pegc_storebuf`. *Now:* a CPU PEGC store
    (`map_peg_route = peg_window || map_pegc_packed`, a write of burst count 0 or 1) is posted and
    held up to `HOLD_CYCLES = SYS_CLOCK_HZ / 1_000_000` clk_sys (1 us) for combining; only a CPU
    non-postable PEGC access waits for it
    (`peg_stall = in_peg_route && !postable && (count != 4'd0)`, `pc9821_pegc_storebuf.sv`). A DMA
    byte never consults the buffer. In `pc9821_memory_subsystem.sv` a DMA byte in a PEGC packed bank
    or aperture is class "backend" (`dma_valid_be`, the `dma_map` instance's `.pegc_packed()` output
    is left open), so it owns the backend at once
    (`owner_fresh = ... dma_valid_be ? OWN_DMA : OWN_MAP`) and goes to SDRAM at `dma_be_addr` with
    `mem_valid = dma_valid_be && (dma_write || !rt_full)`, while the buffer's entries drain only
    when the map owns the backend, and its `.busy()` is unconnected. Two orderings follow: (a) a DMA
    write to a dword with a buffered CPU store lands first and the older CPU store then drains over
    it (lost DMA byte, or the CPU's bytes win); (b) a DMA read of that dword returns the SDRAM value
    from before the CPU's store. *Correct:* program order, a DMA byte after a CPU store sees it and
    overwrites it. NP2kai has no posting: `mem/dmax86.c:32` (`MEMP_WRITE8(ch->adrs.d, ...)`) and
    `:36` (`MEMP_READ8`) go synchronously through the CPU's handler table, so the last writer in
    issue order wins. What the Xe10 does for a DMA byte arriving within about 1 us of a CPU store to
    the same PEGC dword is NOT measured: `docs/probes/DMAROUTE-XE10.TXT` programs the DMAC and the
    FDC command, whose first byte comes ms later, so it never tests the window.
    `docs/trade-candidates.md` T21 records that no PEGC store-time capture exists. The core's rule
    is the program-order one. *Affected:* none known (no guest DMAs into a PEGC window; the FDC byte
    period is about 16 us, far beyond the 1 us hold, so a transfer into packed VRAM would meet this
    only on its first byte after a CPU store to the same dword). Low priority; taken up when a title
    is found, or as bench-only hardening. *Fix options:* (1) hold a DMA byte whose route is PEGC
    packed (add the `dma_map` `.pegc_packed` and `dma_peg_window && pegc_vram_en` to `dma_cls`, as
    `dma_cls_live` does for the other classes) until the buffer's `busy` is low: simple, area is a
    flag and a gate, costs the DMA byte at most the 1 us hold, and only when a store is pending. (2)
    Stall only on a dword match against the entries (`ent_addr` compare as `match_hit` does for the
    CPU's combine): no delay for unrelated bytes, more logic. Both add DMA-byte latency in a window
    that exists only behind a posted store, so per `docs/policies.md` the choice is the
    maintainer's: raise it as a `docs/trade-candidates.md` row (T21's neighbour) before
    implementing; the DMA byte path already runs inside T89's multi-cycle `dma_cls` load, so the
    flag must be a registered `dma_cls` bit. **Done when:** a new battery bench (or a
    `tb_pc9821_dma_route` case) drives, in 256-colour packed mode, a CPU dword store of AABBCCDD to
    a packed-bank dword at 0xA8000, then within the hold window (before `HOLD_CYCLES`) a DMA byte
    write of 0x11 to byte 1 of the same dword, waits for the buffer to drain, and reads the dword
    back: expected AABB11DD (DMA after CPU, NP2kai `mem/dmax86.c:32` issue order), not AABBCCDD; and
    a DMA byte read of the same dword issued in the window returns the CPU's byte (CC), not the
    earlier SDRAM value. It FAILS on the current RTL (the DMA byte is overwritten by the drain; the
    read is stale) and PASSES with the fix; a buffer-empty control (DMA after the hold) is
    unchanged; `tb_pc9821_pegc_storebuf_equiv` stays identical (the buffer module is untouched in
    option 1); `tb_pc9821_dma_route`'s all-window results and the boot and real-controller goldens
    are unchanged.

196. **`cpu_run` fans out raw into the CPU request gating.** **WORK.** After the registered reset
    tree, the largest single-register cone on `clk_sys` was `cpu_run`: about 17,200 endpoints, about
    8,450 of them failing, worst about -4.0 ns (timing census of a full fit taken before the
    frame-end wait at `cpu_run`). Most of it is the `cpu_valid && cpu_run` request gating (about
    7,200 endpoints into the GVRAM RAM), not resets. Two registers carry it, both raw: the loader's
    `cpu_run` (`pc9821_rom_loader`: `cpu_run    <= rom_ready_nx && !load_error_nx;`; exported as
    `cpu_run_ld`) and the system's `cpu_run`, which is `run_r` in `pc9821_raster_reseed`
    (`run_r <= cpu_run_ld && (run_r || fe_first);`, `assign cpu_run = run_r;`; it rises at the first
    frame end after `cpu_run_ld`, `docs/trade-candidates.md` T93, and the same edge re-seeds the
    raster counter: `reseed_cnt` includes `run_r && !run_d`). Who reads which:
    `pc9821_memory_subsystem` gates with the loader's register (its `cpu_run` output is the
    loader's, `.cpu_run(cpu_run)` at the loader instance; `cpu_valid && cpu_run && ...` at
    `gvram_select`, `open_select`, `peg_reg_select`, the map request, and `!cpu_run` in its resets);
    `pc9821_system` uses `run_r` for the CPU reset gate (`pc9821_cpu_reset_gate`: `hold` reloads to
    `HOLD_CYCLES` = 15 while `!cpu_run`, release needs `hold == 0`), the iobus and device resets and
    `wdg`. Registering moves the release edge by one clock, and a registered copy of `run_r` must
    move the raster re-seed with it or the guest's first raster clocks change. The memory-side copy
    is the cheaper cut: the CPU is still held in reset for at least 15 clk after `run_r` (which is
    at or after `cpu_run_ld`'s rise), so a one-clock-late rise of a gating copy of `cpu_run_ld` sees
    no CPU request; only its fall (a download or `load_error` stopping the machine, already one clk
    after `ioctl_download`, `docs/timing.md` "The download gate") needs care, because a late fall
    lets a request through while `loader_owns`. This is a guest-invisible timing improvement, so it
    needs no owner decision (`docs/policies.md`); it waits only on a census on a current fit (a fit
    host). **Done when:** the census (`tools/timing/census.tcl` as `QUARTUS_POST_STA_TCL`) is
    re-taken on a current fit and the cone is still there; `cpu_run` reaches its consumers through
    registered copies (as the reset tree does for reset), with the re-seed moved together if `run_r`
    itself is registered; a bench shows the release edge is guest-invisible: the first CPU fetch
    after a core load is on the same clk_sys as before (`tb_pc9821_boot0_load`,
    `tb_pc9821_cpu_reset_gate` and `tb_pc9821_raster_hold` hold the load, the gate and the raster;
    add the first-fetch clock and the fall case: no `cpu_valid` reaches the map while
    `loader_owns`), fail-first by a planted copy that moves the re-seed without `run_r`, with the
    expected clocks taken from the pre-change run, not from the new RTL; the boot goldens are
    unchanged or move by the documented clock and are attributed; a seed sweep shows the cone
    cleared without a `pll_hdmi` or SDRAM I/O loss; and the `cpu_run` sentences in `docs/timing.md`
    (the download gate paragraph: "`cpu_run` is a register of `pc9821_rom_loader`"),
    `docs/testing.md` (the `check_cpu_run_inv` line) and `pc9821_memory_subsystem.sv` are updated,
    with `tools/check_cpu_run_inv.py` kept true.

225. **INTA bridge: no battery bench pins the taken flag's CPU-side strobe.** **WORK.**
    `pc9821_cpu_bus_bridge.sv` (`assign p_inta = c_inta && !acc_pend;`) drops the platform INTA
    while an accept is held for a disabled CPU cycle. `pc9821_system.sv` feeds the interrupt path
    the CPU's own strobe, not that masked copy
    (`.cpu_intr(z_intr), .cpu_inta(zc_inta), .cpu_inta_din(inta_din)` on the `pc9821_interrupts`
    instance; `z_inta` goes only to the bridge's `.p_inta`, the `inta_count` counter and
    `gfx_irq_pulse`). `pc9821_interrupts.sv` passes the port to `pc9821_inta_bridge.sv`, whose
    `inta_responded <= cpu_inta && (inta_responded | inta_arm)` follows the held strobe, so a
    throttled accept wait answers it once. With `z_inta` on that port the flag would clear during
    the held accept (`p_inta` low) and re-arm: the INTA would be answered twice (a second
    `cpu_inta_ready`, the PIC acknowledged twice, a wrong vector or a spurious one). The bridge's
    `ifdef VERILATOR` `$error` checks (R5/R6/R8) catch this only in a simulation that crosses a
    throttled INTA through the whole system. What is missing is a proof in the battery.
    `tb_pc9821_inta_bridge` (TB_PC9821_INTA_BRIDGE) drives the bridge alone, with its own
    `cpu_inta`, so it cannot see which signal the system connects; the only bench that crosses a
    throttled INTA through `pc9821_system`, `tb_pc9821_throttle`, is an integrated tier outside
    `tools/bench.py --all`. No hardware fact is involved (the 486 INTA cycle is a CPU-bus level held
    for the whole CPU cycle). Affected software: any interrupt taken at CPU Speed below Full while
    the bridge holds an accept (every guest, since IRQ0/IRQ1/IRQ2 are INTA cycles); none known
    broken today. **Done when:** `tools/check_cpu_domain.py` gains a rule: the `pc9821_interrupts`
    instance's `.cpu_inta` is driven by the z486 instance's own `inta` net (`zc_inta`, the net on
    the z486 `.inta(...)` port) and by neither `z_inta` nor any net that depends on the bridge's
    `p_inta` (use the file's `find_inst`, `wire_rhs` and `depends_on`); `--selftest` plants the
    mutant `.cpu_inta(zc_inta)` -> `.cpu_inta(z_inta)` in a temp copy of `pc9821_system.sv` (as the
    `nmi-driven` case does) and the check must reject it, passing the unmutated tree. Fail-first
    proof: run the mutant against the new rule and show exit 1 (and, once, run
    `tests/pc9821/run_throttle.sh` on the same mutant to show the integrated tier's `$error` or
    guest result also fails, so the static rule is tied to the behaviour). The expected value is the
    protocol in `pc9821_inta_bridge.sv`'s header (one answer per asserted CPU strobe) and the z486
    `inta` level semantics, not our RTL's behaviour. Update the `check_cpu_domain.py` docstring item
    list and name `tb_pc9821_throttle` as the behavioural half.

293. **SDRAM: a warm reset leaves a row open and the device unrefreshed for 200 us.** **WORK.**
    Every platform reset except a pack load also resets the controller (`z486_mister.sv`
    `split_sdram_backend .reset(rst_top[T_SDRAM] && !pack_load_hold)`, `rst_top` from
    `reset_sync_r[2]`); `sdram.v`'s reset arm
    (`if (!resetn) begin state_n = INIT; ... cmd_n = CMD_NOP;`) forces NOP, drops DQ and clears
    `refresh_cnt`, with no PRECHARGE and no AUTO REFRESH. The INIT state leaves only on `cfg_now`,
    the edge of `rst_done`, which `rst_cnt` raises after `RST_TERM = (FREQ/1000)*200/1000` clocks
    (200 us) counted from the reset's release; the CONFIG state then issues PRECHARGE ALL, 8 CBRs
    and the MRS for each chip select. A row an ACT opened before the reset (an access between ACT
    and its auto-precharge CAS, or a row opened ahead for a reserved `pnd_take` request) therefore
    stays open for the reset's hold plus 200 us, and no AUTO REFRESH reaches the device in that time
    (more than the 8 postponed tREFI of 7.8 us); a held reset button extends both for the whole
    press. The refresh-retention margin of the cells is milliseconds, so no lost data is known; the
    exposure is a command-protocol violation (tRAS max, the 8192-per-64-ms rule) and a module that
    enforces either. The firmware pack in SDRAM is expected to survive a warm reset, and a pack load
    (`pack_load_hold`) is the case that already skips this reset. The shipped strict model,
    `tests/pc9821/xsds_128mbyte_sdram_model.sv`, checks tRAS(max) on every clock for every open bank
    (`tRAS_MAX = 120_000.0` ns, :361 `parameter realtime tRAS_MAX = 120_000.0,` and the loop
    :1793-1802 `for (int i = 0; i < BANKS; i++) begin`) and keeps a per-chip refresh window
    (`REFRESHES_PER_WINDOW = 8192` per 64 ms, :388-390 `8192 refresh cycles per 64 ms.`;
    :953 `task automatic record_refresh`); no bench resets the controller mid-run
    (`tb_pc9821_sdram_strict.sv` holds `resetn` low only at power-up, :35 `reg resetn = 1'b0;` and
    :263 `resetn = 1'b1;`). Affected software: none known (the symptom would be corrupted pack or
    RAM contents after a Reset on a module with a shorter tRAS(max) or strict refresh accounting;
    none observed). **Done when:** a warm reset closes open rows within tRAS(max) and keeps refresh
    going (for example: let an access in flight finish, PRECHARGE ALL, then keep CBRs on the tREFI
    schedule while reset is held, and skip the 200 us wait after the power-up one), proven by a new
    bench on the strict chip model that fails first: it runs traffic, asserts `resetn` low with an
    ACT issued and no CAS yet (so the row is open), holds it for more than tRAS_MAX and across
    several tREFI, releases it, and requires (a) zero model errors (the model's own tRAS(max) and
    refresh counts judge, not the bench), (b) every chip's maximum gap between AUTO REFRESH commands
    at most 7812.5 ns across the hold, (c) a read-back of data written before the reset. The
    expected limits come from the model (AS4C32M16SB datasheet Rev 1.4 Table 16 as the model carries
    it), never from `sdram.v`; prove the bench with `tools/mutate_bench.py` (the
    INIT-without-PRECHARGE mutant must fail it). The `docs/sdram.md` timing gates and both
    real-controller lines (`CYCLES used=1706106`, Dhrystone 271807) stay unchanged, and a Quartus
    compile is needed for the RTL change.

313. **8259A poll command (OCW3 P = 1).** **WORK.** `src/pc9821/interrupts/pc9821_pic.sv` decodes
    OCW3's RR/RIS and ESMM/SMM (`end else if (din[3]) begin ... if (din[1]) read_irr <= ~din[0];`)
    and ignores bit 2, so the read after a poll OCW3 returns the IRR or ISR
    (`assign dout = a0 ? imr : (read_irr ? ir_latch : isr);`) and acknowledges nothing. MAME returns
    `0x80 | level` for the highest-priority request that is pending and unmasked (0x00 with none:
    `m_current_level` is -1, `pic8259.cpp:48-57`), clears its IRR bit (edge mode, and not a cascade
    input of a master), sets its ISR bit unless AEOI, and clears P after that one read
    (`pic8259.cpp:190-212`; the P bit is latched from OCW3 at :256-264, `(data & 0x98) == 0x08`).
    NP2kai does not model it: `io/pic.c:313-324` stores OCW3 and `pic_i00` (:373-384) returns IRR or
    ISR by RIS only. No capture covers it; the Xe10's integrated PIC may or may not implement it
    (the master is port 0x00/0x02, the slave 0x08/0x0A). Software: none known; a polled handler on
    the core gets a meaningless level, sends EOI for a level not in service, and its request stays
    latched. Register facts known: OCW3 = 0b0xxx1xxx (bit 4 = 0, bit 3 = 1), P is bit 2, RR bit 1,
    RIS bit 0; the poll byte is `I<<7 | level[2:0]`. Unknown: the Xe10 poll result with nothing
    pending (MAME 0x00), whether P self-clears after one read, and whether IMR-masked requests are
    excluded (MAME excludes them); the 8259A datasheet text was not fetched here. **Xe10 test (needs
    capture):** extend `tools/hwprobe/picrot/picrot.s` (it already gets IR0 from a PIT one-shot and
    IR2 from VSYNC both requested under IMR FF, with CLI and IRR/ISR reads by OCW3 0Ah/0Bh) with
    rows PL: (a) IMR FF, IR0+IR2 latched (IRR 05): OCW3 0Ch, read port 0x00 (MAME 0x00), then read
    again; (b) IMR FA (unmasked), IF=0 so no INTA happens: OCW3 0Ch, read port 0x00 (MAME 0x80),
    OCW3 0Ah read IRR, OCW3 0Bh read ISR (MAME IRR 04, ISR 01), then a plain read at port 0x00
    (shows P self-cleared: ISR/IRR by RIS), then poll again (MAME 0x00: IR0 is now in service and
    blocks the lower-priority IR2), then a non-specific EOI 20h and a third poll (MAME 0x82), then
    EOI 20h and restore IMR; (c) an OCW3 0Ch followed directly by a second OCW3 0Ah before any read.
    Record each byte. Results: poll bytes 0x80/0x82 with IRR/ISR moved as MAME means the core
    follows MAME; poll reads that equal the plain IRR/ISR (e.g. 0x05) mean the Xe10 ignores P and
    the core stays as is (the item closes and the NP2kai behaviour is documented); a mixed result is
    implemented as captured. The capture goes to `docs/probes/` next to `XAUTO-XE10-PICROT.TXT` and
    `picrot_decode.py` names the references per row. **Done when:** after the capture,
    `pc9821_pic.sv` holds a one-shot poll flag set by OCW3 bit 2 (not the ICW1 path) whose next
    `!a0` read returns `{highest_valid, 4'b0, highest}` and, when valid, clears `ir_latch[highest]`
    and sets `isr[highest]` (unless `aeoi`) with the same priority and mask logic as `inta`; a
    fail-first case in `tests/pc9821/tb_pc9821_pic_cmd.sv` (manifest claim in
    `tools/gen_bench_sources.py`, regenerate) checks the poll byte, the IRR/ISR change and the P
    self-clear against the capture (or MAME where the Xe10 agrees), failing on the present RTL;
    `tools/bench.py pic_cmd pic_ref pic_equiv` stay green (`pic_ref` waives the NP2kai difference).

314. **DMA above 16 MiB: the extended address registers 0x0E05-0x0E0B.** **WORK.** Now:
    `src/pc9821/core/pc9821_iobus.sv` decodes `hit[HX_0E05]`/`HX_0E07`/`HX_0E09`/`HX_0E0B`
    (:745-748 `assign hit[HX_0E05] = (hb_0E && lb_05);`; the Xe10 firmware writes them at POST,
    BANK4@0xFCB81-0xFCB9E) and drops the write: they sit in the empty arm
    `hit[HX_00A7], hit[HX_0E00], hit[HX_0E02], hit[HX_0E05], ... : ;` (:1700-1701), and the dmac's
    register index (`dma_idx`, `pc9821_dmac.sv` `idx[4:0]`) has no entry for them. The dmac already
    carries the address as `reg [30:0] ch_addr [0:3]` (:53 `reg [30:0] ch_addr [0:3];`), counts it
    over all 31 bits (`addr_base`, `cur_addr_q`), and drives `mem_addr`/`mem_addr_nx` as 32 bits to
    the memory subsystem (its `dma_mirror` tests `dma_addr_nx[31:24]` and an address at or above RAM
    goes through the normal map), so only the write path is missing. Every bank write at 0x21-0x27
    zeroes bits 30:24 (`ch_addr[..][30:24] <= 7'd0`, the `cpu_bank` arm, and `cur_addr_nx`'s copy of
    it), as NP2kai `dmac_o21` does (`io/dmac.c:242`). Correct (NP2kai, the only reference with it):
    `dmac_oe05` (`io/dmac.c:296-317`) stores the byte in the channel's address bits 31:24
    (`adrs.b[DMA32_HIGH + DMA16_HIGH] = dat`, :312) and uses `dat & 0x7f` for its start/last-address
    copies (:314-315); the channel is `((port - 0x05) & 0x07) >> 1` (0x0E05..0x0E0B = channels
    0..3), bound at :355-358; there is no read handler (the ports read as unmapped). MAME's
    pc9801.cpp does not map them and no capture shows their effect or read-back on the Xe10
    (docs/probes holds no read of them; the DMAK section lists them "as found (reads)",
    `tools/hwprobe/xe10t/sec_dmak.inc` PORTS row, but no committed capture has that section). The
    core keeps 7 bits (30:24), as the item's ch_addr width and NP2kai's `& 0x7f` have it; whether
    bit 7 (address bit 31) acts on a real machine is unknown. The write takes effect on the
    channel's address register at once; mid-transfer behaviour is not modelled by any reference
    (follow the bank write's `S_FIN`/`cur_addr_nx` handling). Effect today: with RAM Size above 16M
    a DMA buffer at or above 16 MiB lands at the same offset below 16 MiB, missing its buffer and
    overwriting low memory. Software: none known; a 32-bit driver with a DMA buffer above 16 MiB
    (Windows 95's floppy path, a DOS extender) is the likely user; real-mode DOS buffers stay below
    1 MiB. **Done when:** `tests/pc9821/tb_pc9821_dma_regs.sv` (or `tb_pc9821_dmac.sv`) gets a
    fail-first case, expected values from NP2kai `dmac_oe05`/`dmac_o21` (bytes, not RTL): program
    channel 2 (address 0x1000, bank 0x23 = 0x00, count 3), write 0x0E09 = 0x01 through the iobus,
    run a 4-byte device-to-memory transfer and find the bytes at 0x01001000 and none at 0x00001000;
    a write of 0x0E05 changes channel 0 only (0x0E07 ch1, 0x0E0B ch3); a later 0x25 bank write
    clears bits 30:24 again, and so does the address low-byte write NOT (NP2kai `dmac_o01` leaves
    the high byte); a memory-side bench (`tb_pc9821_dma_route`) shows a DMA address above the RAM
    Size reaches the SDRAM. Then Windows 95 at RAM Size 64M copies a file to and from a floppy image
    intact on a card. Optional confirmation on the Xe10: extend DMAK's PORTS row to write 0x0E09 =
    0x01 then read back 0x0E09 and 0x25-bank/0x09 (reads show whether the register is readable at
    all and whether a 0x23 write clears it); the core follows NP2kai unless that shows otherwise.

321. **SFNM unblocks every master level below IR7 while a slave is in service, once priority is
    rotated.** **WORK.** `pc9821_pic.sv` takes the in-service cascade bit out of the whole priority
    block under SFNM (`isr_blk_src = isr_eff & 8'h7F`). At the default priority nothing ranks below
    IR7, but after an OCW2 rotate (0xC0+L with L != 7, or 0xA0/0xE0) a lower-ranked master level
    nests inside a slave handler before its master EOI. NP2kai's `pic_irq` scans from the priority
    pointer and stops at the in-service cascade bit (`io/pic.c`); MAME lets only the cascade IR
    through (`pic8259.cpp` `irq_timer_tick`). **Done when:** under SFNM only IR7 itself is unblocked
    by its in-service bit, with a fail-first row in `tb_pc9821_pic_ref` (OCW2 0xC1, an IRQ12 in
    service, IR1 held: no INTR until the master EOI).

320. **INTR falls three cycles after a mask or a withdraw: an IF = 1 masking OUT can deliver 0x0F.**
    **WORK.** Between the PIC and the CPU's instruction-boundary decision are three registers: the
    PIC's `int_out` (`src/pc9821/interrupts/pc9821_pic.sv`), the bridge's
    `cpu_intr <= pic_interrupt_do;` (`src/pc9821/interrupts/pc9821_inta_bridge.sv`) and z486's
    `intr_pending` (`src/z486/interrupt_controller.sv`), while the I/O bus readies the CPU two cycles
    after the device strobe (`pc9821_iobus.sv` S_BYTE, then S_REPLY). An `OUT 02h` that masks a
    pending request with IF = 1, or an I/O access that lowers a device line, can therefore reach the
    next boundary with INTR still high; the INTA finds nothing pending and the master answers
    `icw2|7` = 0x0F with no ISR bit set. A slave mask or withdraw adds two more registers (the slave's
    `int_out` and master IR7). NP2kai applies the IMR at once and checks `irr & ~imr` at the next
    instruction (`io/pic.c` `pic_o02`, `pic_irq`); MAME updates INT straight from the IMR write
    (`pic8259.cpp`); on the Xe10 a slave mask or an OPNA flag reset clears master IRR7 at once and
    STI delivers nothing (`docs/probes/XE10T-XE10-AUDIT.TXT` CASC and CASC_DEV, `n0f=0`, taken with
    IF = 0). A z486 + PIC harness with an I/O model shaped like the bus measured 672 spurious 0x0F
    in 5081 deliveries on a tight `out 02h,F7 / out 02h,FF` loop, and none with the reply held one
    cycle longer (master) or three (slave). No title is known to show it. The fix is the I/O hold:
    the bus holds the reply of a PIC write (ports 0x00/0x02/0x08/0x0A), and of a device access that
    lowers an interrupt line, until INTR has settled at the CPU (master: one more cycle; slave: three),
    a few clk_sys of guest-visible I/O time on those accesses only, recorded as a taken row in
    `docs/trade-candidates.md`. Not the combinational INTR drop (a timing path into the CPU) and not a
    CPU re-sample (fork work). **Done when:** the hold is in `pc9821_iobus.sv` (or the bridge), a
    fail-first bench with the real z486 and `pc9821_interrupts` runs that loop for the master and the
    slave and reads no 0x0F (failing on the present RTL), the trade row is written, and the boot
    golden and the real-controller lines report any cycle change with attribution.
