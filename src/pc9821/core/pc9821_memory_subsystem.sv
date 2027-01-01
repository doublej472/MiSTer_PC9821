// Memory subsystem top level connecting the CPU, DMA controller, GDC, ROM loader, and
// video scanout to SDRAM, on-chip GVRAM, text RAM, CG window, and PEGC registers.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single clock clk; active-high synchronous reset fanned out via internal pc9821_reset_tree.
//    - hps_apply_reset + ioctl_download (for IOCTL_INDEX) latches pack_load_hold high so the ROM
//      loader survives MiSTer boot0.rom reset pulses until download ends.
//    - cpu_reset_n (active-low CPU-only reset) clears the open-bus responder, cancels the local
//      4-beat open-bus line fill, and marks in-flight CPU reads in u_resp_queue for silent drop.
//    - soft_reboot clears the top-window firmware shadow dirty flag (fw_shadow_dirty).
//    - Parameters (all elaboration-guarded): SYS_CLOCK_HZ >= 1_000_000; PACK_BYTES even and in
//      2..27'h010_0000; GATHER_K in 1..4; IOCTL_INDEX selects the firmware-pack download index.
// 2. Handshakes, backpressure & latency:
//    - CPU (cpu_addr/din/be/burstcount/line_read/valid/write -> cpu_ready/resp_valid/dout,
//      cpu_mem_busy): valid/ready request port with separate accept (`cpu_ready`, 1-cycle pulse)
//      and read-response (`cpu_resp_valid`, 1-cycle pulse per beat) phases. Reads return 1..4
//      beats (`cpu_burstcount == 0` encodes 1 dword; `cpu_line_read` returns 4 beats). Writes
//      emit no `cpu_resp_valid`. `cpu_mem_busy` aggregates locked storebuf passthrough, in-flight
//      CPU SDRAM reads, window/GVRAM/PEGC CPU occupancy, and local open-bus line fills.
//    - DMA (dma_addr_nx/dma_load/dma_load_write 1-cycle lookahead; dma_addr/din/be/valid/write ->
//      dma_ready/resp_valid/dout, dma_snoop_addr): lookahead latches route classification; active
//      cycle dma_addr MUST match dma_addr_nx; dma_snoop_addr carries the window-0-translated address.
//    - GDC (gdc_mem_*): valid/ready GVRAM visitor port arbitrated against DMA (DMA priority when
//      unlocked) and CPU via u_gvram_cluster.
//    - IOCTL ROM loader (ioctl_* -> ioctl_wait, rom_ready, load_error, cpu_run, pack_load_hold):
//      loads the firmware pack into SDRAM port 0 (priority over DMA/CPU), tees the 32 KiB top BIOS
//      bank to fw_shadow_base, snoops ANK fonts onto font_addr/font_data/font_we, and asserts
//      cpu_run once loaded without error.
//    - SDRAM masters: port 0 (mem_*, shared loader > DMA > CPU/storebuf with pair/gather writes),
//      port 1 (fmem_*, read-only 8-dword JIS font bursts driven by font_req/font_req_addr ->
//      font_word_valid/font_word_data), port 2 (pmem_*, read-only PEGC 256-colour scanout bursts).
//    - Local memories/registers: TRAM byte port (tram_*), CG glyph window (cg_win_*), GRCG I/O
//      write port (grcg_we/addr/din -> grcg_expand/grcg_expand_nx), live EGC registers (egc_*),
//      planar + PEGC scanout control/readout (scan_*, gfx_*, line_*, peg_*), and dbg_* telemetry.
// 3. Latency & mode asymmetry:
//    - Accept-to-response latency depends on target: local open-bus single reads respond on the
//      accept cycle (or +1..+4 for local 4-beat open-bus line fills); TRAM/CG/GVRAM/PEGC respond
//      per their local FSMs and `gvram_timing_xe10` pacing; SDRAM-mapped reads return beats after
//      backend `mem_ready` -> `mem_resp_valid` latency.
//    - gvram_timing_xe10 switches GVRAM/window/PEGC pacing between measured Xe10 rows (with
//      `xe10_mode` indexed by `gvram_crt31k` and `pegc_256`, and `gvram_gfx_scan_on` acting as a
//      separate active-scan timing gate) and Fast timing.
//    - Memory map controls (top_bank, sound_spb, ems_state, ide_rom_enable, d8_bank, ide_ram_gate,
//      bios_ram_gate, top_shadow_en, win0_sel/win0_sel_moved, sys16m_en, mode2_16color, pegc_256,
//      pegc_256e, gvram_access_page) steer CPU and DMA routing identically.
// 4. Packing & valid ranges:
//    - cpu_burstcount in 0..4 (`0` = 1 dword, `4` = 4-dword line fill max; `> 4` enforced by
//      sim-only `$fatal`).
//    - pack_base[31:0] must be 1 MiB aligned ([19:0]==0) within the 27-bit SDRAM space
//      ([31:27]==0); guest_ram_bytes must be a nonzero 1 MiB multiple ([19:0]==0, [31:20]!=0);
//      sdram_size[1] selects 64/128 MB vs 32 MB SDRAM row width for PEGC storebuf gather grouping.
//    - line_rd_addr[6:0] valid range is mode-dependent: `0..79` when `scan_enable && !pegc_256`
//      (planar GVRAM scanout, enforced by sim-only `$fatal` in `u_gvram_scan`), and `0..126` when
//      `scan_enable && pegc_256` (PEGC 256-colour scanout).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_memory_subsystem #(
    parameter [15:0] IOCTL_INDEX = 16'd0,
    parameter [26:0] PACK_BYTES = 27'h010_0000,
    parameter integer SYS_CLOCK_HZ = 0,
    parameter integer GATHER_K = 4
) (
    input wire clk,
    input wire reset,
    input wire hps_apply_reset,
    input wire cpu_reset_n,
    output wire cpu_mem_busy,
    input wire [3:0] top_bank,
    input wire sound_spb,
    input wire [1:0] ems_state,
    input wire ide_rom_enable,
    input wire [1:0] d8_bank,
    input wire ide_ram_gate,
    input wire bios_ram_gate,
    input wire top_shadow_en,
    input wire soft_reboot,
    input wire [7:0] win0_sel,
    input wire       win0_sel_moved,
    input wire sys16m_en,

    input wire pegc_256,
    input wire pegc_256e,
    input wire mode2_16color,
    input wire [2:0] scan_dot,
    input wire scan_dot_ce,
    input wire scan_dot_act,

    input wire [31:0] pack_base,
    input wire [31:0] guest_ram_bytes,

    input wire gvram_access_page,

    input wire       grcg_we,
    input wire [7:0] grcg_addr,
    input wire [7:0] grcg_din,
    output wire      grcg_expand,
    output wire      grcg_expand_nx,

    input wire        egc_enable,
    input wire [15:0] egc_access,
    input wire [15:0] egc_fgbg,
    input wire [15:0] egc_ope,
    input wire [15:0] egc_fg,
    input wire [15:0] egc_mask,
    input wire [15:0] egc_bg,
    input wire [15:0] egc_sft,
    input wire [15:0] egc_leng,
    input wire        egc_shift_we,

    input  wire        gdc_mem_valid,
    output wire        gdc_mem_ready,
    input  wire        gdc_mem_write,
    input  wire        gdc_mem_route_egc,
    input  wire        gdc_mem_route_grcg,
    input  wire        gdc_mem_page,
    input  wire [1:0]  gdc_mem_plane,
    input  wire [14:0] gdc_mem_offset,
    input  wire [31:0] gdc_mem_din,
    input  wire [3:0]  gdc_mem_be,
    output wire        gdc_mem_resp,
    output wire [31:0] gdc_mem_rdata,

    input  wire        ioctl_download,
    input  wire [15:0] ioctl_index,
    input  wire        ioctl_wr,
    input  wire [26:0] ioctl_addr,
    input  wire [15:0] ioctl_dout,
    output wire        ioctl_wait,
    output wire        rom_ready,
    output wire        load_error,
    output wire        cpu_run,
    output wire        pack_load_hold,

    input  wire        scan_enable,
    input  wire        gvram_timing_xe10,
    input  wire        gvram_gfx_scan_on,
    input  wire        gvram_crt31k,
    input  wire        scan_line_tick,
    input  wire        scan_page,
    input  wire [14:0] scan_line_base,
    input  wire        scan_walk_page,
    input  wire        gfx_odd_line,
    input  wire        gfx_line_double,
    input  wire [6:0]  line_rd_addr,
    input  wire        line_rd_sel,
    output wire [31:0] line_data,
    output wire        line_sel,
    output wire        line_ready,
    output wire [7:0]  peg_packed_idx,
    output wire        peg_line_sel,
    output wire        peg_line_ready,

    output wire [17:0] font_addr,
    output wire [15:0] font_data,
    output wire        font_we,

    input  wire [31:0] cpu_addr,
    input  wire [31:0] cpu_din,
    output wire [31:0] cpu_dout,
    input  wire [3:0]  cpu_be,
    input  wire [7:0]  cpu_burstcount,
    input  wire        cpu_line_read,
    input  wire        cpu_valid,
    input  wire        cpu_write,
    output wire        cpu_ready,
    output wire        cpu_resp_valid,

    output wire [13:0] tram_addr,
    output wire  [7:0] tram_din,
    output wire        tram_we,
    input  wire  [7:0] tram_dout,

    output wire  [5:0] cg_win_byte_sel,
    output wire        cg_win_rd,
    input  wire  [7:0] cg_win_dout,
    output wire  [7:0] cg_win_din,
    output wire        cg_win_we,
    input  wire        cg_win_byte_hold,

    input  wire  [18:0] font_req_addr,
    input  wire         font_req,
    output wire         font_word_valid,
    output wire  [31:0] font_word_data,

    output wire [26:0] fmem_addr,
    output wire        fmem_valid,
    output wire  [3:0] fmem_burst,
    input  wire        fmem_ready,
    input  wire [31:0] fmem_dout,
    input  wire        fmem_resp_valid,

    output wire [26:0] pmem_addr,
    output wire        pmem_valid,
    output wire  [3:0] pmem_burst,
    input  wire        pmem_ready,
    input  wire [31:0] pmem_dout,
    input  wire        pmem_resp_valid,

    input  wire [31:0] dma_addr,
    input  wire [31:0] dma_addr_nx,
    input  wire        dma_load,
    input  wire        dma_load_write,
    input  wire [31:0] dma_din,
    input  wire [3:0]  dma_be,
    input  wire        dma_valid,
    input  wire        dma_write,
    output wire        dma_ready,
    output wire [31:0] dma_dout,
    output wire        dma_resp_valid,
    output wire [31:0] dma_snoop_addr,

    input  wire  [1:0] sdram_size,

    output wire [31:0] mem_addr,
    output wire [31:0] mem_din,
    output wire [31:0] mem_din_hi,
    output wire        mem_gath,
    output wire [sdram_pkg::GATH_EXTRA_W-1:0] mem_gath_extra,
    input  wire [31:0] mem_dout,
    output wire [3:0]  mem_be,
    output wire [7:0]  mem_burstcount,
    output wire        mem_valid,
    output wire        mem_write,
    input  wire        mem_ready,
    input  wire        mem_resp_valid,

    output wire [127:0] dbg_gfx_stats,

    output wire         dbg_walk_start,
    output wire         dbg_walk_cycle,

    output wire         dbg_egc_txn,
    output wire         dbg_egc_unit,
    output wire         dbg_grcg_store,

    output wire         dbg_gr_owned,
    output wire         dbg_eg_owned,

    output wire         dbg_pw_owned,

    output wire         dbg_access_page,
    output wire         dbg_scan_page_q
);

  generate
    if (SYS_CLOCK_HZ < 1_000_000) begin : g_bad_sysclk
      pc9821_memory_subsystem_requires_sys_clock_hz_ge_1mhz u_err ();
    end
    if ((PACK_BYTES < 27'd2) || PACK_BYTES[0] || (PACK_BYTES > 27'h010_0000)) begin : g_bad_pack_bytes
      pc9821_memory_subsystem_invalid_pack_bytes u_err ();
    end
    if ((GATHER_K < 1) || (GATHER_K > 4)) begin : g_bad_gather_k
      pc9821_memory_subsystem_invalid_gather_k u_err ();
    end
  endgenerate

  localparam int M_LOAD  = 0;
  localparam int M_WIN   = 1;
  localparam int M_DMA   = 2;
  localparam int M_OPEN  = 3;
  localparam int M_PEGC  = 4;
  localparam int M_VIS   = 5;
  localparam int M_SHARE = 6;
  localparam int M_ARB   = 7;
  localparam int M_PSCAN = 8;
  localparam int M_GSCAN = 9;
  localparam int M_GRCG  = 10;
  localparam int M_EGC   = 11;
  localparam int M_ROUTE = 12;
  localparam int M_SBUF  = 13;
  localparam int M_PACE  = 14;
  localparam int M_N     = 15;
  wire [M_N-1:0] rst_q;
  pc9821_reset_tree #(.N(M_N)) u_reset_tree (.clk(clk), .reset(reset), .q(rst_q));

  // Main_MiSTer sends boot0.rom with status[0] set (release 20261010: user_io.cpp:1613, :1684, :1774; menu.cpp:2752).
  /* verilator lint_off PROCASSINIT */
  reg pack_load_hold_r = 1'b0;
  /* verilator lint_on PROCASSINIT */
  wire pack_dl_selected = ioctl_download && (ioctl_index == IOCTL_INDEX);
  always @(posedge clk)
    pack_load_hold_r <= (hps_apply_reset && pack_dl_selected) ||
                        (pack_load_hold_r && (rst_q[M_LOAD] || pack_dl_selected));
  assign pack_load_hold = pack_load_hold_r;

  wire        load_valid, load_ready, load_write, saw_download;
  wire [31:0] load_addr, load_din;
  wire [3:0]  load_be;
  wire [7:0]  load_burstcount;

  wire        sys16m_mirror, peg_high, bios_top;
  wire [31:0] eff_addr, ems_page_base, fw_shadow_base, peg_base;
  wire [1:0]  xe10_mode;
  wire        peg_window, tram_select, cg_win_select, gvram_select, peg_reg_select, open_select;
  wire        map_cpu_valid, map_local_line_accept, map_peg_route, map_pace_packed;
  wire        fw_shadow_dirty, fw_shadow_store;

  wire [31:0] map_addr, map_din, map_d_addr;
  wire [3:0]  map_be;
  wire [7:0]  map_burstcount;
  wire        map_valid, map_write, map_ready, map_cpu_ready, map_cpu_resp_valid;
  wire        map_win0_moved, map_gvram_window, map_pegc_reg_win, map_pegc_nc;
  wire        map_pegc_packed, map_e_plane_nc, map_absent_area, map_ems_open_bus, map_addr_ge_ram;
  wire [1:0]  map_gvram_plane;
  wire [14:0] map_gvram_offset;

  wire [31:0] win_cpu_dout, win_cpu_line_word, open_cpu_dout;
  wire        win_cpu_ready, win_cpu_resp_valid, win_cpu_line_word_valid, win_cpu_busy;
  wire        open_cpu_ready, open_cpu_resp_valid;

  wire [31:0] gvram_cpu_dout, gvram_cpu_line_word, vis_rdata;
  wire        gvram_cpu_ready, gvram_cpu_resp_valid, gvram_cpu_line_word_valid;
  wire        gvr_arb_busy, gvr_gdc_own;

  wire [31:0] peg_cpu_dout;
  wire        peg_cpu_ready, peg_cpu_resp_valid, pegc_plane_mode, pegc_vram_en, peg_idle, peg_dma_q;
  wire [3:0]  pegc_bank_a, pegc_bank_b;

  wire        dma_valid_tv, dma_valid_gv, dma_valid_pr, dma_valid_nl, dma_valid_be;
  wire        dma_tvram, dma_cgw, dma_gvram, dma_pegr, dma_null, dma_fw_store;
  wire [31:0] dma_be_addr;
  wire [1:0]  dma_gv_plane;
  wire [14:0] dma_gv_offset;
  wire        dma_tv_ready, dma_tv_resp, dma_gv_ready, dma_gv_resp;
  wire        dma_pr_ready, dma_pr_resp, dma_nl_ready, dma_nl_resp_q;
  wire [7:0]  dma_tv_dout;

  wire        loader_owns, map_slot_ready, rt_full, rt_empty, map_accepted;
  wire        owner_is_load, map_line_active_r;
  wire        buf_mem_valid, buf_mem_write, buf_mem_gath, buf_pass_locked, buf_pass_orphaned;
  wire [31:0] buf_mem_addr, buf_mem_din, buf_mem_din_hi;
  wire [3:0]  buf_mem_be;
  wire [7:0]  buf_mem_burstcount;
  wire [sdram_pkg::GATH_EXTRA_W-1:0] buf_mem_gath_extra;
  wire        map_sb_valid, map_sb_ready;
  wire        map_peg_store = map_peg_route && map_write && (map_burstcount[7:1] == 7'd0);

  /* verilator lint_off UNUSEDSIGNAL */
  // Port-A observation taps wired from u_gvram_cluster for tb_pc9821_gvram_porta_equiv; pruned in synthesis.
  wire [15:0] gma_addr;
  wire [31:0] gma_din;
  wire [3:0]  gma_be;
  wire        gma_we, gma_en;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_mem_route_decode #(.PACK_BYTES(PACK_BYTES)) u_route_decode (
      .cpu_addr(cpu_addr), .cpu_valid(cpu_valid), .cpu_line_read(cpu_line_read), .cpu_run(cpu_run),
      .sys16m_en(sys16m_en), .pegc_256(pegc_256), .pegc_vram_en(pegc_vram_en),
      .gvram_crt31k(gvram_crt31k), .pack_base(pack_base),
      .map_d_addr(map_d_addr), .map_win0_moved(map_win0_moved),
      .map_gvram_window(map_gvram_window), .map_pegc_reg_win(map_pegc_reg_win),
      .map_pegc_nc(map_pegc_nc), .map_pegc_packed(map_pegc_packed),
      .map_e_plane_nc(map_e_plane_nc), .map_absent_area(map_absent_area),
      .map_ems_open_bus(map_ems_open_bus), .map_addr_ge_ram(map_addr_ge_ram),
      .map_cpu_ready(map_cpu_ready), .map_valid(map_valid),
      .load_valid(load_valid), .load_ready(load_ready), .load_write(load_write),
      .load_addr(load_addr), .load_din(load_din), .load_be(load_be),
      /* verilator lint_off PINCONNECTEMPTY */
      // Intermediate decode flags exposed for standalone unit verification of pc9821_mem_route_decode.
      .sys16m_mirror(sys16m_mirror), .sys16m_hole(), .peg_high(peg_high), .bios_top(bios_top),
      .eff_addr(eff_addr),
      .ems_page_base(ems_page_base), .fw_shadow_base(fw_shadow_base), .peg_base(peg_base),
      .xe10_mode(xe10_mode),
      .peg_window(peg_window), .tram_window(), .tram_select(tram_select),
      .cg_win_select(cg_win_select), .tram_gap(), .gvram_select(gvram_select),
      .peg_reg_select(peg_reg_select), .peg_aperture_open(), .open_select(open_select),
      /* verilator lint_on PINCONNECTEMPTY */
      .map_cpu_valid(map_cpu_valid), .map_local_line_accept(map_local_line_accept),
      .map_peg_route(map_peg_route), .map_pace_packed(map_pace_packed),
      .font_addr(font_addr), .font_data(font_data), .font_we(font_we)
  );

  pc9821_rom_loader #(
      .IOCTL_INDEX(IOCTL_INDEX),
      .PACK_BYTES(PACK_BYTES)
  ) loader (
      .clk(clk), .reset(rst_q[M_LOAD] && !pack_load_hold_r), .pack_base(pack_base),
      .shadow_base(fw_shadow_base),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
      .ioctl_wait(ioctl_wait),
      .mem_valid(load_valid), .mem_ready(load_ready),
      .mem_addr(load_addr), .mem_din(load_din), .mem_be(load_be),
      .mem_burstcount(load_burstcount), .mem_write(load_write),
      .rom_ready(rom_ready), .load_error(load_error),
      .saw_download(saw_download), .cpu_run(cpu_run)
  );

  pc9821_window_responder #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_window (
      .clk(clk), .reset(rst_q[M_WIN] || !cpu_run),
      .timing_xe10(gvram_timing_xe10), .gfx_scan_on(gvram_gfx_scan_on), .xe10_mode(xe10_mode),
      .route_cg(cg_win_select),
      .cpu_addr(eff_addr[13:0]), .cpu_din(cpu_din), .cpu_be(cpu_be),
      .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid && cpu_run && (tram_select || cg_win_select)),
      .cpu_write(cpu_write), .cpu_dout(win_cpu_dout),
      .cpu_line_word(win_cpu_line_word), .cpu_ready(win_cpu_ready),
      .cpu_resp_valid(win_cpu_resp_valid), .cpu_line_word_valid(win_cpu_line_word_valid),
      .cpu_busy(win_cpu_busy),
      .dma_route_cg(dma_cgw), .dma_valid(dma_valid_tv), .dma_write(dma_write),
      .dma_addr(dma_addr[13:0]), .dma_din(dma_din[7:0]),
      .dma_ready(dma_tv_ready), .dma_resp_valid(dma_tv_resp), .dma_dout(dma_tv_dout),
      .tram_addr(tram_addr), .tram_din(tram_din), .tram_we(tram_we), .tram_dout(tram_dout),
      .byte_sel(cg_win_byte_sel), .byte_rd(cg_win_rd), .byte_dout(cg_win_dout),
      .byte_din(cg_win_din), .byte_we(cg_win_we), .byte_hold(cg_win_byte_hold)
  );

  pc9821_dma_route u_dma_route (
      .clk(clk), .reset(rst_q[M_DMA]),
      .top_bank(top_bank), .ide_rom_enable(ide_rom_enable), .d8_bank(d8_bank),
      .ide_ram_gate(ide_ram_gate), .ems_state(ems_state), .ems_page_base(ems_page_base),
      .sound_spb(sound_spb), .bios_ram_gate(bios_ram_gate),
      .win0_sel(win0_sel), .win0_sel_moved(win0_sel_moved),
      .top_shadow_en(top_shadow_en), .fw_shadow_dirty(fw_shadow_dirty),
      .fw_shadow_base(fw_shadow_base), .pack_base(pack_base), .guest_ram_bytes(guest_ram_bytes),
      .peg_base(peg_base), .pegc_256(pegc_256), .pegc_plane_mode(pegc_plane_mode),
      .pegc_vram_en(pegc_vram_en), .pegc_bank_a(pegc_bank_a), .pegc_bank_b(pegc_bank_b),
      .mode2_16color(mode2_16color), .sys16m_en(sys16m_en),
      .dma_addr_nx(dma_addr_nx), .dma_load(dma_load), .dma_load_write(dma_load_write),
      .dma_addr(dma_addr), .dma_valid(dma_valid), .dma_write(dma_write),
      .dma_valid_tv(dma_valid_tv), .dma_valid_gv(dma_valid_gv), .dma_valid_pr(dma_valid_pr),
      .dma_valid_nl(dma_valid_nl), .dma_valid_be(dma_valid_be),
      .dma_tvram(dma_tvram), .dma_cgw(dma_cgw), .dma_gvram(dma_gvram),
      .dma_pegr(dma_pegr), .dma_null(dma_null), .dma_fw_store(dma_fw_store),
      .dma_be_addr(dma_be_addr), .dma_gv_plane(dma_gv_plane), .dma_gv_offset(dma_gv_offset),
      .dma_snoop_addr(dma_snoop_addr), .dma_nl_ready(dma_nl_ready), .dma_nl_resp_q(dma_nl_resp_q)
  );

  pc9821_font_fetch u_font_fetch (
      .clk(clk), .reset(rst_q[M_DMA]),
      .pack_base(pack_base[26:0]), .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data),
      .fmem_addr(fmem_addr), .fmem_valid(fmem_valid), .fmem_burst(fmem_burst),
      .fmem_ready(fmem_ready), .fmem_dout(fmem_dout), .fmem_resp_valid(fmem_resp_valid)
  );

  pc9821_open_bus open_bus (
      .clk(clk), .reset(rst_q[M_OPEN] || !cpu_run || !cpu_reset_n),
      .cpu_valid(cpu_valid && cpu_run && open_select),
      .cpu_write(cpu_write), .cpu_line_read(cpu_line_read),
      .cpu_dout(open_cpu_dout),
      .cpu_ready(open_cpu_ready), .cpu_resp_valid(open_cpu_resp_valid)
  );

  pc9821_pegc_arb u_pegc_arb (
      .clk(clk), .reset(rst_q[M_PEGC] || !cpu_run),
      .cpu_req(cpu_valid && cpu_run && peg_reg_select),
      .cpu_write(cpu_write), .cpu_line_read(cpu_line_read),
      .cpu_addr(eff_addr[14:0]), .cpu_din(cpu_din), .cpu_be(cpu_be),
      .cpu_ready(peg_cpu_ready), .cpu_resp_valid(peg_cpu_resp_valid), .cpu_dout(peg_cpu_dout),
      .dma_valid(dma_valid_pr), .dma_write(dma_write),
      .dma_addr(dma_addr[14:0]), .dma_din(dma_din), .dma_be(dma_be),
      .dma_ready(dma_pr_ready), .dma_resp_valid(dma_pr_resp),
      .bank_a(pegc_bank_a), .bank_b(pegc_bank_b),
      .plane_mode(pegc_plane_mode), .vram_en(pegc_vram_en),
      .idle(peg_idle), .dma_owns(peg_dma_q)
  );

  pc9821_memory_map mapper (
      .top_bank(top_bank), .ide_rom_enable(ide_rom_enable), .d8_bank(d8_bank),
      .ide_ram_gate(ide_ram_gate),
      .ems_state(ems_state), .ems_page_base(ems_page_base), .sound_spb(sound_spb),
      .bios_ram_gate(bios_ram_gate), .win0_sel(win0_sel), .win0_sel_moved(win0_sel_moved),
      .top_shadow_en(top_shadow_en), .fw_shadow_dirty(fw_shadow_dirty),
      .fw_shadow_base(fw_shadow_base), .fw_shadow_store(fw_shadow_store),
      .pack_base(pack_base), .guest_ram_bytes(guest_ram_bytes),
      .peg_window(peg_window), .peg_base(peg_base),
      .pegc_256(pegc_256), .pegc_plane(pegc_plane_mode),
      .pegc_bank_a(pegc_bank_a), .pegc_bank_b(pegc_bank_b),
      .pegc_packed(map_pegc_packed), .pegc_reg_win(map_pegc_reg_win), .pegc_nc(map_pegc_nc),
      .mode2_16color(mode2_16color), .e_plane_nc(map_e_plane_nc),
      .gvram_window(map_gvram_window), .gvram_win_plane(map_gvram_plane),
      .gvram_win_offset(map_gvram_offset),
      .cpu_addr(eff_addr), .cpu_din(cpu_din),
      .cpu_addr_raw(cpu_addr), .xl_low20(sys16m_mirror || bios_top), .xl_peg(peg_high),
      /* verilator lint_off PINCONNECTEMPTY */
      // cpu_dout and cpu_resp_valid are muxed in u_resp_queue directly from mem_dout/map_cpu_resp_valid.
      .cpu_dout(), .cpu_be(cpu_be),
      .cpu_burstcount(cpu_burstcount), .cpu_line_read(cpu_line_read),
      .cpu_valid(map_cpu_valid), .cpu_write(cpu_write),
      .cpu_ready(map_cpu_ready), .cpu_resp_valid(),
      /* verilator lint_on PINCONNECTEMPTY */
      .absent_area(map_absent_area), .addr_ge_ram(map_addr_ge_ram), .ems_open_bus(map_ems_open_bus),
      .d_addr(map_d_addr), .win0_moved(map_win0_moved),
      .mem_addr(map_addr), .mem_din(map_din), .mem_dout(mem_dout),
      .mem_be(map_be), .mem_burstcount(map_burstcount),
      .mem_valid(map_valid), .mem_write(map_write), .mem_ready(map_ready),
      .mem_resp_valid(map_cpu_resp_valid)
  );

  pc9821_gvram_cluster #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_gvram_cluster (
      .clk(clk),
      .rst_vis(rst_q[M_VIS] || !cpu_run),
      .rst_share(rst_q[M_SHARE] || !cpu_run),
      .rst_arb(rst_q[M_ARB] || !cpu_run),
      .rst_pscan(rst_q[M_PSCAN] || !cpu_run),
      .rst_gscan(rst_q[M_GSCAN] || !cpu_run),
      .rst_grcg(rst_q[M_GRCG] || !cpu_run),
      .rst_egc(rst_q[M_EGC] || !cpu_run),
      .gvram_access_page(gvram_access_page),
      .gvram_timing_xe10(gvram_timing_xe10), .gvram_gfx_scan_on(gvram_gfx_scan_on),
      .xe10_mode(xe10_mode), .pegc_256(pegc_256), .pegc_256e(pegc_256e),
      .peg_base_hi(peg_base[26:19]),
      .cpu_req(cpu_valid && cpu_run && gvram_select),
      .cpu_write(cpu_write), .cpu_line_read(cpu_line_read),
      .cpu_plane(map_gvram_plane), .cpu_offset(map_gvram_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be),
      .cpu_ready(gvram_cpu_ready), .cpu_resp_valid(gvram_cpu_resp_valid),
      .cpu_dout(gvram_cpu_dout),
      .cpu_line_word_valid(gvram_cpu_line_word_valid), .cpu_line_word(gvram_cpu_line_word),
      .dma_valid(dma_valid_gv), .dma_write(dma_write),
      .dma_plane(dma_gv_plane), .dma_offset(dma_gv_offset),
      .dma_din(dma_din), .dma_be(dma_be),
      .dma_ready(dma_gv_ready), .dma_resp_valid(dma_gv_resp), .vis_rdata(vis_rdata),
      .gdc_mem_valid(gdc_mem_valid), .gdc_mem_ready(gdc_mem_ready),
      .gdc_mem_write(gdc_mem_write), .gdc_mem_route_egc(gdc_mem_route_egc),
      .gdc_mem_route_grcg(gdc_mem_route_grcg), .gdc_mem_page(gdc_mem_page),
      .gdc_mem_plane(gdc_mem_plane), .gdc_mem_offset(gdc_mem_offset),
      .gdc_mem_din(gdc_mem_din), .gdc_mem_be(gdc_mem_be),
      .gdc_mem_resp(gdc_mem_resp), .gdc_mem_rdata(gdc_mem_rdata),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .grcg_expand(grcg_expand), .grcg_expand_nx(grcg_expand_nx),
      .egc_enable(egc_enable), .egc_access(egc_access), .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope), .egc_fg(egc_fg), .egc_mask(egc_mask), .egc_bg(egc_bg),
      .egc_sft(egc_sft), .egc_leng(egc_leng), .egc_shift_we(egc_shift_we),
      .scan_enable(scan_enable), .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .scan_line_base(scan_line_base),
      .scan_walk_page(scan_walk_page), .gfx_odd_line(gfx_odd_line),
      .gfx_line_double(gfx_line_double), .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .scan_dot(scan_dot), .scan_dot_ce(scan_dot_ce), .scan_dot_act(scan_dot_act),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready),
      .peg_packed_idx(peg_packed_idx), .peg_line_sel(peg_line_sel),
      .peg_line_ready(peg_line_ready),
      .pmem_addr(pmem_addr), .pmem_valid(pmem_valid), .pmem_burst(pmem_burst),
      .pmem_ready(pmem_ready), .pmem_dout(pmem_dout), .pmem_resp_valid(pmem_resp_valid),
      .gvr_arb_busy(gvr_arb_busy), .gvr_gdc_own(gvr_gdc_own),
      .gma_addr_o(gma_addr), .gma_din_o(gma_din), .gma_be_o(gma_be),
      .gma_we_o(gma_we), .gma_en_o(gma_en),
      .dbg_gfx_stats(dbg_gfx_stats), .dbg_walk_start(dbg_walk_start),
      .dbg_walk_cycle(dbg_walk_cycle), .dbg_egc_txn(dbg_egc_txn),
      .dbg_egc_unit(dbg_egc_unit), .dbg_grcg_store(dbg_grcg_store),
      .dbg_gr_owned(dbg_gr_owned), .dbg_eg_owned(dbg_eg_owned), .dbg_pw_owned(dbg_pw_owned),
      .dbg_access_page(dbg_access_page), .dbg_scan_page_q(dbg_scan_page_q)
  );

  // docs/probes/XE10Y-XE10-RUN3-APER2.TXT
  pc9821_pegc_xe10_pace #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_pegc_pace (
      .clk(clk), .reset(rst_q[M_PACE] || !cpu_run),
      .timing_xe10(gvram_timing_xe10), .gfx_scan_on(gvram_gfx_scan_on), .xe10_mode(xe10_mode),
      .in_valid(map_valid), .in_write(map_write), .in_packed(map_pace_packed),
      .in_ready(map_ready),
      .out_valid(map_sb_valid), .out_ready(map_sb_ready)
  );

  localparam integer STOREBUF_HOLD_CYCLES = (SYS_CLOCK_HZ >= 1_000_000) ? (SYS_CLOCK_HZ / 1_000_000) : 1;
  pc9821_pegc_storebuf #(
      .HOLD_CYCLES(STOREBUF_HOLD_CYCLES),
      .GATHER_K(GATHER_K)
  ) u_storebuf (
      .clk(clk), .reset(rst_q[M_SBUF] || !cpu_run),
      .in_valid(map_sb_valid), .in_write(map_write),
      .in_addr(map_addr), .in_din(map_din), .in_be(map_be),
      .in_burstcount(map_burstcount), .in_peg_route(map_peg_route),
      .in_ready(map_sb_ready), .in_rd_block(rt_full), .sdram_size(sdram_size),
      .mem_addr(buf_mem_addr), .mem_din(buf_mem_din), .mem_din_hi(buf_mem_din_hi),
      .mem_be(buf_mem_be), .mem_burstcount(buf_mem_burstcount),
      .mem_valid(buf_mem_valid), .mem_write(buf_mem_write),
      .mem_gath(buf_mem_gath), .mem_gath_extra(buf_mem_gath_extra),
      .mem_ready(map_slot_ready),
      /* verilator lint_off PINCONNECTEMPTY */
      // cpu_mem_busy tracks buf_pass_locked directly rather than total storebuf occupancy.
      .busy(),
      /* verilator lint_on PINCONNECTEMPTY */
      .pass_locked(buf_pass_locked), .pass_orphaned(buf_pass_orphaned)
  );

  pc9821_mem_resp_queue #(.GATHER_K(GATHER_K)) u_resp_queue (
      .clk(clk), .reset(rst_q[M_ROUTE]), .cpu_reset_n(cpu_reset_n), .soft_reboot(soft_reboot),
      .load_valid(load_valid), .rom_ready(rom_ready), .load_write(load_write),
      .load_addr(load_addr), .load_din(load_din), .load_be(load_be),
      .load_burstcount(load_burstcount), .loader_owns(loader_owns), .load_ready(load_ready),
      .dma_valid_be(dma_valid_be), .dma_write(dma_write), .dma_be_addr(dma_be_addr),
      .dma_din(dma_din), .dma_be(dma_be), .dma_fw_store(dma_fw_store),
      .dma_gv_ready(dma_gv_ready), .dma_tv_ready(dma_tv_ready),
      .dma_pr_ready(dma_pr_ready), .dma_nl_ready(dma_nl_ready),
      .dma_gv_resp(dma_gv_resp), .dma_tv_resp(dma_tv_resp),
      .dma_pr_resp(dma_pr_resp), .dma_nl_resp_q(dma_nl_resp_q),
      .vis_rdata(vis_rdata), .dma_tv_dout(dma_tv_dout), .peg_cpu_dout(peg_cpu_dout),
      .buf_mem_valid(buf_mem_valid), .buf_mem_write(buf_mem_write),
      .buf_mem_addr(buf_mem_addr), .buf_mem_din(buf_mem_din), .buf_mem_din_hi(buf_mem_din_hi),
      .buf_mem_be(buf_mem_be), .buf_mem_burstcount(buf_mem_burstcount),
      .buf_mem_gath(buf_mem_gath), .buf_mem_gath_extra(buf_mem_gath_extra),
      .buf_pass_locked(buf_pass_locked), .buf_pass_orphaned(buf_pass_orphaned),
      .map_valid(map_valid), .map_ready(map_ready), .map_peg_store(map_peg_store),
      .map_cpu_valid(map_cpu_valid), .map_cpu_ready(map_cpu_ready),
      .map_local_line_accept(map_local_line_accept), .fw_shadow_store(fw_shadow_store),
      .win_cpu_ready(win_cpu_ready), .win_cpu_resp_valid(win_cpu_resp_valid),
      .win_cpu_dout(win_cpu_dout), .win_cpu_line_word_valid(win_cpu_line_word_valid),
      .win_cpu_line_word(win_cpu_line_word), .win_cpu_busy(win_cpu_busy),
      .open_cpu_ready(open_cpu_ready), .open_cpu_resp_valid(open_cpu_resp_valid),
      .open_cpu_dout(open_cpu_dout),
      .gvram_select(gvram_select), .gvram_cpu_ready(gvram_cpu_ready),
      .gvram_cpu_resp_valid(gvram_cpu_resp_valid), .gvram_cpu_dout(gvram_cpu_dout),
      .gvram_cpu_line_word_valid(gvram_cpu_line_word_valid),
      .gvram_cpu_line_word(gvram_cpu_line_word),
      .gvr_arb_busy(gvr_arb_busy), .gvr_gdc_own(gvr_gdc_own),
      .peg_reg_select(peg_reg_select), .peg_cpu_ready(peg_cpu_ready),
      .peg_cpu_resp_valid(peg_cpu_resp_valid), .peg_idle(peg_idle), .peg_dma_q(peg_dma_q),
      .map_slot_ready(map_slot_ready), .rt_full(rt_full), .rt_empty(rt_empty),
      .map_accepted(map_accepted), .map_cpu_resp_valid(map_cpu_resp_valid),
      .fw_shadow_dirty(fw_shadow_dirty),
      /* verilator lint_off PINCONNECTEMPTY */
      // Internal owner/head qualifiers checked inside u_resp_queue and exposed for standalone tests.
      .owner_is_load(owner_is_load), .owner_is_dma(), .owner_is_map(), .rt_head_dma(),
      /* verilator lint_on PINCONNECTEMPTY */
      .map_line_active(map_line_active_r),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .cpu_dout(cpu_dout), .cpu_mem_busy(cpu_mem_busy),
      .dma_ready(dma_ready), .dma_resp_valid(dma_resp_valid), .dma_dout(dma_dout),
      .mem_addr(mem_addr), .mem_din(mem_din), .mem_din_hi(mem_din_hi),
      .mem_gath(mem_gath), .mem_gath_extra(mem_gath_extra), .mem_be(mem_be),
      .mem_burstcount(mem_burstcount), .mem_valid(mem_valid), .mem_write(mem_write),
      .mem_ready(mem_ready), .mem_resp_valid(mem_resp_valid), .mem_dout(mem_dout)
  );

  // synthesis translate_off
  localparam [7:0] CPU_RD_BURST_MAX = 8'd4;
  always @(posedge clk) if (!rst_q[M_ROUTE]) begin
    if ((tram_select && open_select) || (cg_win_select && open_select) ||
        (tram_select && cg_win_select) || (gvram_select && open_select) ||
        (gvram_select && tram_select) || (gvram_select && cg_win_select) ||
        (peg_reg_select && tram_select) || (peg_reg_select && cg_win_select) ||
        (peg_reg_select && open_select) || (peg_reg_select && gvram_select))
      $fatal(1, "PC9821 memory route overlap");
    if (map_valid && (tram_select || open_select || cg_win_select || gvram_select ||
                      peg_reg_select))
      $fatal(1, "PC9821 mapped backend active under another owner");
    if (map_ready && !map_peg_store && owner_is_load)
      $fatal(1, "PC9821 the mapper was accepted while the loader owned the backend");
    if ((win_cpu_ready && open_cpu_ready) ||
        (win_cpu_ready && gvram_cpu_ready) ||
        (open_cpu_ready && gvram_cpu_ready) ||
        (win_cpu_ready && peg_cpu_ready) ||
        (open_cpu_ready && peg_cpu_ready) ||
        (gvram_cpu_ready && peg_cpu_ready) ||
        (win_cpu_ready && map_cpu_ready && map_valid) ||
        (open_cpu_ready && map_cpu_ready && map_valid) ||
        (gvram_cpu_ready && map_cpu_ready && map_valid) ||
        (peg_cpu_ready && map_cpu_ready && map_valid)) begin
      $display("RSP accept: win=%b open=%b gvram=%b peg=%b map_rdy=%b map_valid=%b",
               win_cpu_ready, open_cpu_ready, gvram_cpu_ready, peg_cpu_ready,
               map_cpu_ready, map_valid);
      $fatal(1, "PC9821 multiple memory routes accepted one request");
    end
    if ((win_cpu_resp_valid && open_cpu_resp_valid) ||
        (win_cpu_resp_valid && gvram_cpu_resp_valid) ||
        (open_cpu_resp_valid && gvram_cpu_resp_valid) ||
        (win_cpu_resp_valid && peg_cpu_resp_valid) ||
        (open_cpu_resp_valid && peg_cpu_resp_valid) ||
        (gvram_cpu_resp_valid && peg_cpu_resp_valid) ||
        (win_cpu_resp_valid && map_cpu_resp_valid) ||
        (open_cpu_resp_valid && map_cpu_resp_valid) ||
        (gvram_cpu_resp_valid && map_cpu_resp_valid) ||
        (peg_cpu_resp_valid && map_cpu_resp_valid)) begin
      $display("RSP word: win=%b open=%b gvram=%b map=%b  | beats: win=%b gvram=%b map_local=%b",
               win_cpu_resp_valid, open_cpu_resp_valid,
               gvram_cpu_resp_valid, map_cpu_resp_valid,
               win_cpu_line_word_valid, gvram_cpu_line_word_valid, map_line_active_r);
      $display("RSP backend: mem_valid=%b map_valid=%b load_valid=%b loader_owns=%b mem_resp_valid=%b | cpu=%08x cpu_valid=%b selects tram%bcg%bgvram%bopen%b",
               mem_valid, map_valid, load_valid, loader_owns,
               mem_resp_valid, cpu_addr, cpu_valid, tram_select, cg_win_select,
               gvram_select, open_select);
      $fatal(1, "PC9821 multiple memory routes answered one request");
    end
    if (cpu_valid && (cpu_burstcount > CPU_RD_BURST_MAX))
      $fatal(1, "pc9821_memory_subsystem: cpu_burstcount %0d beyond the 4-dword line fill", cpu_burstcount);
  end
  // synthesis translate_on

  wire _unused_ok = saw_download | rt_empty | dma_tvram | dma_gvram | dma_pegr | dma_null |
                    dma_valid_nl | map_accepted;

endmodule

`default_nettype wire
