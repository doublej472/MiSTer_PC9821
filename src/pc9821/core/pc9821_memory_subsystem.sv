// Connects the CPU and the DMA controller to guest RAM, the pack, GVRAM, text RAM, the CG window and PEGC VRAM.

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

    output wire [31:0] fmem_addr,
    output wire [31:0] fmem_din,
    output wire        fmem_valid,
    output wire        fmem_write,
    output wire  [3:0] fmem_be,
    output wire  [7:0] fmem_burstcount,
    input  wire        fmem_ready,
    input  wire [31:0] fmem_dout,
    input  wire        fmem_resp_valid,

    output wire [31:0] pmem_addr,
    output wire [31:0] pmem_din,
    output wire        pmem_valid,
    output wire        pmem_write,
    output wire  [3:0] pmem_be,
    output wire  [7:0] pmem_burstcount,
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
    output wire [440:0] mem_gath_extra,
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

  wire load_valid, load_ready;
  wire [31:0] load_addr, load_din;
  wire [3:0] load_be;
  wire [7:0] load_burstcount;
  wire load_write;
  wire saw_download;

  wire [31:0] map_addr, map_din, map_cpu_dout;
  wire [3:0] map_be;
  wire [7:0] map_burstcount;
  // The Xe10 table's display mode (docs/dev/gvram-timing.md).
  wire [1:0] xe10_mode = !gvram_crt31k ? (pegc_256 ? 2'd3 : 2'd0) : (pegc_256 ? 2'd2 : 2'd1);
  wire map_valid, map_write, map_ready;
  wire map_cpu_ready, map_cpu_resp_valid;

  // While 0x043B bit 2 is clear (docs/probes/KIT2-XE10-RISKY-43B.TXT:3), 0xFA0000-0xFFFFFF mirrors 0xA0000-0xFFFFF
  // (NP2kai i386c/cpumem.c memsys_rd8; qemu sys16m_mirror).
  wire sys16m_mirror = sys16m_en &&
                       !(|cpu_addr[31:24]) && (cpu_addr[23:16] >= 8'hFA);
  wire sys16m_hole   = sys16m_en &&
                       !(|cpu_addr[31:24]) && ((cpu_addr[23:16] & 8'hFE) == 8'hF8);
  // PEGC VRAM: 512 KiB at 0xF00000 (NP2kai memvgaf) and at 0xFFF00000, there whatever 0x043B holds (NP2kai
  // i386c/cpumem.c:805, MAME pc9821.cpp:684-691).
  wire peg_high = (&cpu_addr[31:24]) && (cpu_addr[23:20] == 4'hF) && !cpu_addr[19];
  // BIOS alias at 0xFFFE8000, and at 0xFFEE8000 (MAME pc9821.cpp:686-687) because A20 masks bit 20 alone.
  wire bios_top  = (&cpu_addr[31:21]) && (cpu_addr[19:15] >= 5'b11101);
  wire [31:0] eff_addr = sys16m_mirror ? {12'd0, cpu_addr[19:0]} :
                         peg_high       ? {8'd0,  cpu_addr[23:0]} :
                         bios_top       ? {12'd0, cpu_addr[19:0]} :
                                          cpu_addr;
  wire [31:0] map_d_addr;
  wire        map_win0_moved;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [31:0] route_addr = map_d_addr;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        win0_moved = map_win0_moved;
  wire peg_window    = (sys16m_en || peg_high) &&
                       !(|route_addr[31:24]) && (route_addr[23:20] == 4'hF) &&
                       !route_addr[19];
  // Window 0 at page 0x0A does not reach text RAM (docs/probes/DMAROUTE-XE10.TXT cases W1/W2).
  wire tram_window = !win0_moved && !(|route_addr[31:20]) && (route_addr[19:16] == 4'hA) && !route_addr[15];
  wire tram_select = tram_window && !route_addr[14];
  wire map_gvram_window;
  wire gvram_select = map_gvram_window;
  wire map_pegc_reg_win, map_pegc_nc, map_pegc_packed, map_e_plane_nc;
  wire map_addr_ge_ram;
  wire peg_reg_select = map_pegc_reg_win;
  wire [1:0]  map_gvram_plane;
  wire [14:0] map_gvram_offset;
  wire [31:0] gvram_cpu_dout;
  wire [31:0] gvram_cpu_line_word;
  wire gvram_cpu_ready, gvram_cpu_resp_valid, gvram_cpu_line_word_valid;
  wire [31:0] win_cpu_dout;  wire [31:0] win_cpu_line_word;
  wire win_cpu_ready, win_cpu_resp_valid, win_cpu_line_word_valid;
  wire [31:0] peg_cpu_dout;
  wire peg_cpu_ready, peg_cpu_resp_valid;
  wire pegc_plane_mode, pegc_vram_en;
  wire [3:0] pegc_bank_a, pegc_bank_b;

  // The CG window, 0xA4000-0xA4FFF: a glyph repeated every 32 or 64 bytes (docs/dev/cg.md); the ITF writes and
  // checks through it (BANK4@0xFC681).
  wire cg_win_select = !win0_moved && tram_window && route_addr[14] &&
                       !route_addr[13] && !route_addr[12];
  // 0xA5000-0xA7FFF is open bus as its one captured cell, 0xA6000, is (docs/probes/VRAM.TXT:141-142 `A600wrote=`;
  // todo/capture-pending/tram-gap-a5000.md), but RAM through window 0 page 0x0A (WIN.TXT `0461=0A ... a=5AA5`).
  wire tram_gap = tram_window && !tram_select && !cg_win_select;
  wire map_absent_area;
  wire map_ems_open_bus;
  /* verilator lint_off WIDTHEXPAND */
  wire [31:0] ems_page_base = pack_base + PACK_BYTES + 32'h0004_8000;
  /* verilator lint_on WIDTHEXPAND */
  /* verilator lint_off WIDTHEXPAND */
  wire [31:0] fw_shadow_base = pack_base + PACK_BYTES + 32'h0005_8000;
  /* verilator lint_on WIDTHEXPAND */
  /* verilator lint_off WIDTHEXPAND */
  wire [31:0] peg_base = pack_base + PACK_BYTES + 32'h0008_0000;
  /* verilator lint_on WIDTHEXPAND */
  reg fw_shadow_dirty;
  wire fw_shadow_store;

  // 0xE0102 bit 0 opens the aperture (NP2kai mem/memvga.c memvgaf_rd8). qemu also wants 256-colour mode; not
  // followed.
  wire peg_aperture_open = peg_window && !pegc_vram_en;
  wire open_select = !cg_win_select && !peg_window &&
                     (map_absent_area || map_pegc_nc || map_e_plane_nc || map_ems_open_bus || sys16m_hole ||
                      tram_gap ||
                      (map_addr_ge_ram &&
                       !(&route_addr[31:15]))) ||
                     peg_aperture_open;
  wire [31:0] open_cpu_dout;
  wire open_cpu_ready, open_cpu_resp_valid;

  wire loader_owns = load_valid || !rom_ready;

  reg  [2:0] rt_beats [0:3];
  reg  [3:0] rt_dma;
  reg  [2:0] rt_wr, rt_rd;
  reg  [2:0] rt_left;
  reg        head_cpu_r;
  wire map_accepted;
  wire rt_full;
  wire rt_empty;

  // Main_MiSTer sends boot0.rom with status[0] set (release 20261010: user_io.cpp:1613, :1684, :1774; menu.cpp:2752).
  /* verilator lint_off PROCASSINIT */
  reg pack_load_hold_r = 1'b0;
  /* verilator lint_on PROCASSINIT */
  wire pack_dl_selected = ioctl_download && (ioctl_index == IOCTL_INDEX);
  always @(posedge clk)
    pack_load_hold_r <= (hps_apply_reset && pack_dl_selected) || (pack_load_hold_r && rst_q[M_LOAD]);
  assign pack_load_hold = pack_load_hold_r;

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
      .mem_burstcount(load_burstcount),
      .mem_write(load_write),
      .rom_ready(rom_ready), .load_error(load_error),
      .saw_download(saw_download), .cpu_run(cpu_run)
  );

  // A DMA byte at 0xA0000 or above takes the CPU's path (NP2kai memp_write8), and lands in the selected glyph
  // (docs/probes/DMAROUTE-XE10.TXT case G1).
  wire        dma_tvram;
  wire        dma_cgw;
  wire        dma_valid_tv  = dma_valid && (dma_tvram || dma_cgw);
  wire       dma_tv_ready, dma_tv_resp;
  wire [7:0] dma_tv_dout;
  pc9821_window_responder #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_window (
      .clk(clk), .reset(rst_q[M_WIN] || !cpu_run),
      .timing_xe10(gvram_timing_xe10), .gfx_scan_on(gvram_gfx_scan_on), .xe10_mode(xe10_mode),
      .route_cg(cg_win_select),
      .cpu_addr(eff_addr[13:0]), .cpu_din(cpu_din), .cpu_be(cpu_be),
      .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid && cpu_run && (tram_select || cg_win_select)),
      .cpu_write(cpu_write), .cpu_dout(win_cpu_dout),
      .cpu_line_word(win_cpu_line_word), .cpu_ready(win_cpu_ready),
      .cpu_resp_valid(win_cpu_resp_valid),
      .cpu_line_word_valid(win_cpu_line_word_valid),
      .dma_route_cg(dma_cgw),
      .dma_valid(dma_valid_tv), .dma_write(dma_write), .dma_addr(dma_addr[13:0]),
      .dma_din(dma_din[7:0]), .dma_ready(dma_tv_ready), .dma_resp_valid(dma_tv_resp),
      .dma_dout(dma_tv_dout),
      .tram_addr(tram_addr), .tram_din(tram_din), .tram_we(tram_we),
      .tram_dout(tram_dout),
      .byte_sel(cg_win_byte_sel), .byte_rd(cg_win_rd),
      .byte_dout(cg_win_dout), .byte_din(cg_win_din), .byte_we(cg_win_we),
      .byte_hold(cg_win_byte_hold)
  );

  // NP2kai mem/dmax86.c through i386c/cpumem.c; MAME pc9801.cpp dma_write_byte.
  wire        dma_mirror = sys16m_en && !(|dma_addr_nx[31:24]) && (dma_addr_nx[23:16] >= 8'hFA);
  wire [31:0] dma_eff    = dma_mirror ? {12'd0, dma_addr_nx[19:0]} : dma_addr_nx;
  wire [31:0] dma_d;
  wire        dma_w0;
  wire        dma_map_gvram, dma_map_absent, dma_map_ge_ram, dma_map_ems_ob;
  wire        dma_map_pegc_reg, dma_map_pegc_nc, dma_map_mv, dma_map_fw_store, dma_map_e_nc;
  wire  [1:0] dma_map_plane;
  wire [31:0] dma_map_addr;
  wire        dma_peg_window = sys16m_en && !(|dma_d[31:24]) && (dma_d[23:20] == 4'hF) && !dma_d[19];
  pc9821_memory_map dma_map (
      .top_bank(top_bank), .ide_rom_enable(ide_rom_enable), .d8_bank(d8_bank),
      .ide_ram_gate(ide_ram_gate),
      .ems_state(ems_state), .ems_page_base(ems_page_base), .sound_spb(sound_spb),
      .bios_ram_gate(bios_ram_gate),
      .win0_sel(win0_sel), .win0_sel_moved(win0_sel_moved),
      .top_shadow_en(top_shadow_en), .fw_shadow_dirty(fw_shadow_dirty),
      .fw_shadow_base(fw_shadow_base), .fw_shadow_store(dma_map_fw_store),
      .pack_base(pack_base), .guest_ram_bytes(guest_ram_bytes),
      .peg_window(dma_peg_window), .peg_base(peg_base),
      .pegc_256(pegc_256), .pegc_plane(pegc_plane_mode),
      .pegc_bank_a(pegc_bank_a), .pegc_bank_b(pegc_bank_b),
      /* verilator lint_off PINCONNECTEMPTY */
      .pegc_packed(),
      .pegc_reg_win(dma_map_pegc_reg), .pegc_nc(dma_map_pegc_nc),
      // NP2kai memm_vram: the E plane is open bus in digital mode.
      .mode2_16color(mode2_16color), .e_plane_nc(dma_map_e_nc),
      .gvram_window(dma_map_gvram), .gvram_win_plane(dma_map_plane), .gvram_win_offset(),
      .cpu_addr(dma_eff), .cpu_din(dma_din),
      .cpu_addr_raw(dma_addr_nx), .xl_low20(dma_mirror), .xl_peg(1'b0),
      .cpu_dout(), .cpu_be(dma_be),
      .cpu_burstcount(8'd1), .cpu_line_read(1'b0),
      .cpu_valid(1'b1),
      .cpu_write(dma_load_write),
      .cpu_ready(), .cpu_resp_valid(),
      .absent_area(dma_map_absent), .addr_ge_ram(dma_map_ge_ram), .ems_open_bus(dma_map_ems_ob),
      .d_addr(dma_d), .win0_moved(dma_w0),
      .mem_addr(dma_map_addr), .mem_din(), .mem_dout(32'd0),
      .mem_be(), .mem_burstcount(),
      .mem_valid(dma_map_mv), .mem_write(), .mem_ready(1'b0),
      /* verilator lint_on PINCONNECTEMPTY */
      .mem_resp_valid(1'b0)
  );
  reg  [31:0] dma_snoop_q;
  assign dma_snoop_addr = dma_snoop_q;

  wire dma_tram_win   = !dma_w0 && !(|dma_d[31:20]) && (dma_d[19:16] == 4'hA) && !dma_d[15];
  wire dma_tvram_live = dma_tram_win && !dma_d[14];
  wire dma_cg_live    = dma_tram_win && dma_d[14] && !dma_d[13] && !dma_d[12];
  wire dma_gap_live   = dma_tram_win && !dma_tvram_live && !dma_cg_live;
  wire dma_s16_hole   = sys16m_en && !(|dma_addr_nx[31:24]) && ((dma_addr_nx[23:16] & 8'hFE) == 8'hF8);
  wire dma_open_live  = (!dma_cg_live && !dma_peg_window &&
                         (dma_map_absent || dma_map_pegc_nc || dma_map_e_nc || dma_map_ems_ob || dma_s16_hole ||
                          dma_gap_live || (dma_map_ge_ram && !(&dma_d[31:15])))) ||
                        (dma_peg_window && !pegc_vram_en);
  wire dma_null_live  = dma_open_live ||
                        (!dma_tvram_live && !dma_map_gvram && !dma_map_pegc_reg && !dma_map_mv);

  wire  [5:0] dma_cls_live = {dma_cg_live, dma_map_fw_store, dma_null_live, dma_map_pegc_reg && !dma_null_live,
                              dma_map_gvram, dma_tvram_live};
  reg   [5:0] dma_cls;
  reg  [31:0] dma_be_addr;
  reg   [1:0] dma_gv_plane;
  reg  [31:0] dma_addr_ld;
  always @(posedge clk) begin
    if (rst_q[M_DMA]) begin
      dma_cls      <= 6'd0;
      dma_be_addr  <= 32'd0;
      dma_gv_plane <= 2'd0;
      dma_snoop_q  <= 32'd0;
      dma_addr_ld  <= 32'd0;
    end else if (dma_load) begin
      dma_cls      <= dma_cls_live;
      dma_be_addr  <= dma_map_addr;
      dma_gv_plane <= dma_map_plane;
      dma_snoop_q  <= dma_d;
      dma_addr_ld  <= dma_addr_nx;
    end
  end
  wire [14:0] dma_gv_offset = {dma_addr[14:2], 2'b00};
  wire        dma_gvram     = dma_cls[1];
  wire        dma_pegr      = dma_cls[2];
  wire        dma_null      = dma_cls[3];
  wire        dma_fw_store  = dma_cls[4];
  assign      dma_cgw       = dma_cls[5];
  assign      dma_tvram     = dma_cls[0];
  wire        dma_valid_gv  = dma_valid && dma_gvram;
  wire        dma_valid_pr  = dma_valid && dma_pegr;
  wire        dma_valid_nl  = dma_valid && dma_null;
  wire        dma_valid_be  = dma_valid && !dma_gvram && !dma_tvram && !dma_cgw && !dma_pegr && !dma_null;
`ifdef VERILATOR
  always @(posedge clk)
    if (!rst_q[M_DMA] && dma_valid && (dma_addr_ld !== dma_addr))
      $fatal(1, "PC9821 DMA route registered for %08x but the request is at %08x", dma_addr_ld, dma_addr);
`endif

  // Open bus.
  wire dma_nl_ready = dma_valid_nl;
  reg  dma_nl_resp_q;
  always @(posedge clk) begin
    if (rst_q[M_DMA]) dma_nl_resp_q <= 1'b0;
    else       dma_nl_resp_q <= dma_valid_nl && !dma_write;
  end

  localparam [31:0] FONT_PACK_OFFSET = 32'h0008_0000;
  localparam [3:0] FONT_BURST_WORDS = 4'd8;
  reg  [3:0] font_left;
  wire font_issue = font_req && (font_left == 4'd0);

  assign fmem_addr       = pack_base + FONT_PACK_OFFSET + {13'd0, font_req_addr};
  assign fmem_valid      = font_issue;
  assign fmem_write      = 1'b0;
  assign fmem_din        = 32'd0;
  assign fmem_be         = 4'b1111;
  assign fmem_burstcount = {4'd0, FONT_BURST_WORDS};
  assign font_word_valid = fmem_resp_valid;
  assign font_word_data  = fmem_dout;

  always @(posedge clk) begin
    if (rst_q[M_DMA]) font_left <= 4'd0;
    else if (font_left != 4'd0) begin
      if (fmem_resp_valid) font_left <= font_left - 4'd1;
    end else if (font_issue && fmem_ready) begin
      font_left <= FONT_BURST_WORDS;
    end
  end

  pc9821_open_bus open_bus (
      .clk(clk), .reset(rst_q[M_OPEN] || !cpu_run),
      .cpu_valid(cpu_valid && cpu_run && open_select),
      .cpu_write(cpu_write), .cpu_line_read(cpu_line_read),
      .cpu_dout(open_cpu_dout),
      .cpu_ready(open_cpu_ready), .cpu_resp_valid(open_cpu_resp_valid)
  );

  reg         peg_dma_q;
  wire        peg_idle;
  wire        peg_rdy, peg_rv;
  wire        peg_cpu_req = cpu_valid && cpu_run && peg_reg_select;
  wire        peg_req     = peg_dma_q ? dma_valid_pr : peg_cpu_req;
  always @(posedge clk) begin
    if (rst_q[M_PEGC] || !cpu_run) peg_dma_q <= 1'b0;
    else if (peg_idle && !peg_req) peg_dma_q <= dma_valid_pr;
  end
  assign peg_cpu_ready      = peg_rdy && !peg_dma_q;
  assign peg_cpu_resp_valid = peg_rv && !peg_dma_q;
  wire   dma_pr_ready       = peg_rdy && peg_dma_q;
  wire   dma_pr_resp        = peg_rv && peg_dma_q;
  pc9821_pegc u_pegc (
      .clk(clk), .reset(rst_q[M_PEGC] || !cpu_run),
      .cpu_valid(peg_req),
      .cpu_write(peg_dma_q ? dma_write : cpu_write),
      .cpu_line_read(peg_dma_q ? 1'b0 : cpu_line_read),
      .cpu_addr(peg_dma_q ? dma_addr[14:0] : eff_addr[14:0]),
      .cpu_din(peg_dma_q ? dma_din : cpu_din),
      .cpu_be(peg_dma_q ? dma_be : cpu_be),
      .cpu_dout(peg_cpu_dout),
      .cpu_ready(peg_rdy), .cpu_resp_valid(peg_rv),
      .bank_a(pegc_bank_a), .bank_b(pegc_bank_b),
      .plane_mode(pegc_plane_mode), .vram_en(pegc_vram_en),
      .idle(peg_idle)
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
      .pegc_packed(map_pegc_packed),
      .pegc_reg_win(map_pegc_reg_win),
      .pegc_nc(map_pegc_nc),
      .mode2_16color(mode2_16color), .e_plane_nc(map_e_plane_nc),
      .gvram_window(map_gvram_window), .gvram_win_plane(map_gvram_plane),
      .gvram_win_offset(map_gvram_offset),
      .cpu_addr(eff_addr), .cpu_din(cpu_din),
      .cpu_addr_raw(cpu_addr), .xl_low20(sys16m_mirror || bios_top), .xl_peg(peg_high),
      /* verilator lint_off PINCONNECTEMPTY */
      .cpu_dout(),
      .cpu_be(cpu_be),
      .cpu_burstcount(cpu_burstcount), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid && cpu_run && !tram_select && !open_select &&
                 !cg_win_select && !gvram_select && !peg_reg_select),
      .cpu_write(cpu_write),
      .cpu_ready(map_cpu_ready), .cpu_resp_valid(),
      /* verilator lint_on PINCONNECTEMPTY */
      .absent_area(map_absent_area), .addr_ge_ram(map_addr_ge_ram), .ems_open_bus(map_ems_open_bus),
      .d_addr(map_d_addr), .win0_moved(map_win0_moved),
      .mem_addr(map_addr), .mem_din(map_din), .mem_dout(mem_dout),
      .mem_be(map_be),
      .mem_burstcount(map_burstcount),
      .mem_valid(map_valid), .mem_write(map_write), .mem_ready(map_ready),
      .mem_resp_valid(mem_resp_valid && !loader_owns && map_accepted)
  );

  assign map_cpu_dout            = mem_dout;
  assign map_cpu_resp_valid      = mem_resp_valid && !loader_owns && map_accepted;

  wire [15:0] gma_addr;
  wire [31:0] gma_din;
  wire  [3:0] gma_be;
  wire        gma_we, gma_en;
  wire [31:0] gma_dout;
  wire [15:0] gmb_addr;
  wire        gmb_en;
  wire [31:0] gmb_dout;
  wire        grcg_expand_gate, grcg_tcr_gate;
  wire        grcg_expand_nx_gate;
  wire        grcg_cl_cap;
  wire        grcg_cl_arm;
  wire        grcg_cl_cap_rmw;
  wire  [3:0] grcg_cl_hold_be;
  wire        grcg_cl_hold_rmw;
  wire  [3:0] grcg_cl_hold_datum0;
  wire  [3:0] grcg_cl_hold_mergeable;
  wire [31:0] grcg_cl_tile;
  wire        grcg_cl_cap_pair_high;
  wire        grcg_cl_cap_burst, grcg_cl_hold_valid, grcg_cl_hold_write, grcg_cl_hold_burst;
  wire [15:0] grcg_cl_cap_addr, grcg_cl_hold_addr;
  wire  [3:0] grcg_cl_cap_wbe, grcg_cl_hold_wbe, grcg_cl_cap_be;
  wire [31:0] grcg_cl_cap_wdata, grcg_cl_hold_wdata;
  wire [63:0] grcg_cl_cap_wdata2, grcg_cl_hold_wdata2;
  wire        grcg_cl_ready, grcg_cl_done;
  wire [31:0] grcg_cpu_dout;
  wire        grcg_cpu_ready, grcg_cpu_resp_valid;
  wire        grcg_rd_hold;
  wire        grcg_dbg_busy, grcg_dbg_rmw, grcg_dbg_write;
  wire        egc_cl_valid, egc_cl_write;
  wire [15:0] egc_cl_addr;
  wire [31:0] egc_cl_wdata;
  wire  [3:0] egc_cl_datum0;
  wire  [3:0] egc_cl_wbe;
  wire        egc_cl_burst;
  wire [63:0] egc_cl_wdata2;
  wire        egc_cl_ready, egc_cl_done;
  wire [31:0] egc_cpu_dout;
  wire        egc_cpu_ready, egc_cpu_resp_valid;
  wire        egc_dbg_busy;
  wire        gvram_own_grcg, gvram_own_egc;
  wire [31:0] gvram_cl_rdata;
  wire        gvr_valid, gvr_write, gvr_line_read, gvr_page;
  wire  [1:0] gvr_plane;
  wire [14:0] gvr_offset;
  wire [31:0] gvr_din;
  wire  [3:0] gvr_din_z, gvr_din_f;
  wire  [3:0] gvr_be;
  wire        gvr_gate_egc, gvr_gate_grcg, gvr_gate_tcr;
  wire        gvr_ready, gvr_resp_valid, gvr_line_word_valid;
  wire [31:0] gvr_dout;
  wire [31:0] gvr_line_word;

  pc9821_gvram_mem u_gmem (
      .clk(clk),
      .a_addr(gma_addr), .a_din(gma_din), .a_be(gma_be),
      .a_we(gma_we), .a_en(gma_en), .a_dout(gma_dout),
      .b_addr(gmb_addr), .b_en(gmb_en), .b_dout(gmb_dout)
  );

  // NP2kai's VOPBIT_EGC && VOPBIT_GRCG.
  reg  vis_lock_q, vis_dma_q;
  wire vis_pick_dma = vis_lock_q ? vis_dma_q : dma_valid_gv;
  wire        vis_valid      = vis_pick_dma ? dma_valid_gv : gdc_mem_valid;
  wire        vis_write      = vis_pick_dma ? dma_write : gdc_mem_write;
  wire        vis_route_egc  = vis_pick_dma ? (dma_write && egc_enable) : gdc_mem_route_egc;
  wire        vis_route_grcg = vis_pick_dma ? (dma_write && grcg_expand_gate) : gdc_mem_route_grcg;
  wire        vis_page       = vis_pick_dma ? gvram_access_page : gdc_mem_page;
  wire  [1:0] vis_plane      = vis_pick_dma ? dma_gv_plane : gdc_mem_plane;
  wire [14:0] vis_offset     = vis_pick_dma ? dma_gv_offset : gdc_mem_offset;
  wire [31:0] vis_din        = vis_pick_dma ? dma_din : gdc_mem_din;
  wire  [3:0] vis_be         = vis_pick_dma ? dma_be : gdc_mem_be;
  wire        vis_ready, vis_resp;
  wire [31:0] vis_rdata;
  wire        vis_done = vis_write ? vis_ready : vis_resp;
  always @(posedge clk) begin
    if (rst_q[M_VIS] || !cpu_run) begin
      vis_lock_q <= 1'b0;
      vis_dma_q  <= 1'b0;
    end else if (!vis_lock_q) begin
      if (vis_valid && !vis_done) begin
        vis_lock_q <= 1'b1;
        vis_dma_q  <= vis_pick_dma;
      end
    end else if (vis_done) begin
      vis_lock_q <= 1'b0;
    end
  end
  assign gdc_mem_ready  = vis_ready && !vis_pick_dma;
  assign gdc_mem_resp   = vis_resp && !vis_pick_dma;
  assign gdc_mem_rdata  = vis_rdata;
  wire   dma_gv_ready   = vis_ready && vis_pick_dma;
  wire   dma_gv_resp    = vis_resp && vis_pick_dma;

  pc9821_gvram_share u_gvr_share (
      .clk(clk), .reset(rst_q[M_SHARE] || !cpu_run),
      .cpu_req(cpu_valid && cpu_run && gvram_select),
      .cpu_write(cpu_write),
      .cpu_line_read(cpu_line_read),
      .cpu_page(gvram_access_page),
      .cpu_plane(map_gvram_plane),
      .cpu_offset(map_gvram_offset),
      .cpu_din(cpu_din),
      .cpu_be(cpu_be),
      .gate_egc(egc_enable),
      .gate_grcg(grcg_expand_gate),
      .gate_tcr(grcg_tcr_gate),
      .cpu_ready(gvram_cpu_ready),
      .cpu_resp_valid(gvram_cpu_resp_valid),
      .cpu_dout(gvram_cpu_dout),
      .cpu_line_word_valid(gvram_cpu_line_word_valid),
      .cpu_line_word(gvram_cpu_line_word),
      .gdc_valid(vis_valid),
      .gdc_write(vis_write),
      .gdc_route_egc(vis_route_egc),
      .gdc_route_grcg(vis_route_grcg),
      .gdc_page(vis_page),
      .gdc_plane(vis_plane),
      .gdc_offset(vis_offset),
      .gdc_din(vis_din),
      .gdc_be(vis_be),
      .gdc_ready(vis_ready),
      .gdc_resp_valid(vis_resp),
      .gdc_rdata(vis_rdata),
      .gvr_valid(gvr_valid),
      .gvr_write(gvr_write),
      .gvr_line_read(gvr_line_read),
      .gvr_page(gvr_page),
      .gvr_plane(gvr_plane),
      .gvr_offset(gvr_offset),
      .gvr_din(gvr_din), .gvr_din_z(gvr_din_z), .gvr_din_f(gvr_din_f),
      .gvr_be(gvr_be),
      .gvr_gate_egc(gvr_gate_egc),
      .gvr_gate_grcg(gvr_gate_grcg),
      .gvr_gate_tcr(gvr_gate_tcr),
      .gvr_ready(gvr_ready),
      .gvr_resp_valid(gvr_resp_valid),
      .gvr_dout(gvr_dout),
      .gvr_line_word_valid(gvr_line_word_valid),
      .gvr_line_word(gvr_line_word)
  );

  pc9821_gvram_arb #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_gvram_arb (
      .clk(clk), .reset(rst_q[M_ARB] || !cpu_run),
      .access_page(gvr_page),
      .timing_xe10(gvram_timing_xe10), .gfx_scan_on(gvram_gfx_scan_on), .xe10_mode(xe10_mode),
      .win_plane(gvr_plane), .win_offset(gvr_offset),
      .cpu_din(gvr_din), .cpu_din_z(gvr_din_z), .cpu_din_f(gvr_din_f),
      .cpu_be(gvr_be), .cpu_line_read(gvr_line_read),
      .cpu_valid(gvr_valid),
      .cpu_write(gvr_write),
      .cpu_dout(gvr_dout),
      .cpu_line_word(gvr_line_word),
      .cpu_ready(gvr_ready), .cpu_resp_valid(gvr_resp_valid),
      .cpu_line_word_valid(gvr_line_word_valid),
      .grcg_expand_gate(gvr_gate_grcg), .grcg_tcr_gate(gvr_gate_tcr),
      .egc_gate(gvr_gate_egc),
      .grcg_cl_cap(grcg_cl_cap), .grcg_cl_arm(grcg_cl_arm), .grcg_cl_cap_rmw(grcg_cl_cap_rmw),
      .grcg_cl_cap_burst(grcg_cl_cap_burst), .grcg_cl_cap_pair_high(grcg_cl_cap_pair_high), .grcg_cl_cap_addr(grcg_cl_cap_addr),
      .grcg_cl_cap_wbe(grcg_cl_cap_wbe), .grcg_cl_cap_wdata(grcg_cl_cap_wdata),
      .grcg_cl_cap_wdata2(grcg_cl_cap_wdata2), .grcg_cl_cap_be(grcg_cl_cap_be),
      .grcg_cl_hold_valid(grcg_cl_hold_valid), .grcg_cl_hold_write(grcg_cl_hold_write),
      .grcg_cl_hold_burst(grcg_cl_hold_burst), .grcg_cl_hold_addr(grcg_cl_hold_addr),
      .grcg_cl_hold_wbe(grcg_cl_hold_wbe), .grcg_cl_hold_wdata(grcg_cl_hold_wdata),
      .grcg_cl_hold_wdata2(grcg_cl_hold_wdata2),
      .grcg_cl_hold_be(grcg_cl_hold_be), .grcg_cl_hold_rmw(grcg_cl_hold_rmw),
      .grcg_cl_hold_datum0(grcg_cl_hold_datum0),
      .grcg_cl_hold_mergeable(grcg_cl_hold_mergeable),
      .grcg_cl_tile(grcg_cl_tile),
      .grcg_cl_ready(grcg_cl_ready),
      .grcg_cpu_dout(grcg_cpu_dout), .grcg_cpu_ready(grcg_cpu_ready),
      .grcg_rd_hold(grcg_rd_hold),
      .grcg_cpu_resp_valid(grcg_cpu_resp_valid),
      .grcg_dbg_busy(grcg_dbg_busy), .grcg_dbg_rmw(grcg_dbg_rmw),
      .grcg_dbg_write(grcg_dbg_write),
      .egc_cl_valid(egc_cl_valid), .egc_cl_write(egc_cl_write),
      .egc_cl_addr(egc_cl_addr), .egc_cl_wdata(egc_cl_wdata),
      .egc_cl_datum0(egc_cl_datum0),
      .egc_cl_wbe(egc_cl_wbe), .egc_cl_burst(egc_cl_burst),
      .egc_cl_wdata2(egc_cl_wdata2), .egc_cl_ready(egc_cl_ready),
      .egc_cpu_dout(egc_cpu_dout), .egc_cpu_ready(egc_cpu_ready),
      .egc_cpu_resp_valid(egc_cpu_resp_valid), .egc_dbg_busy(egc_dbg_busy),
      .own_grcg(gvram_own_grcg), .own_egc(gvram_own_egc),
      .cl_rdata(gvram_cl_rdata),
      .grcg_cl_done(grcg_cl_done), .egc_cl_done(egc_cl_done),
      .gma_addr(gma_addr), .gma_din(gma_din), .gma_be(gma_be),
      .gma_we(gma_we), .gma_en(gma_en), .gma_dout(gma_dout),
      .dbg_gfx_stats(dbg_gfx_stats),
      .dbg_walk_start(dbg_walk_start), .dbg_walk_cycle(dbg_walk_cycle),
      .dbg_gr_owned(dbg_gr_owned), .dbg_eg_owned(dbg_eg_owned),
      .dbg_pw_owned(dbg_pw_owned),
      .dbg_access_page(dbg_access_page)
  );

  pc9821_pegc_scan u_pegc_scan (
      .clk(clk), .reset(rst_q[M_PSCAN] || !cpu_run),
      .scan_enable(scan_enable && pegc_256),
      .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .page_force_zero(pegc_256e),
      .scan_walk_page(scan_walk_page),
      .scan_line_base(scan_line_base),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .dot_in_col(scan_dot), .dot_ce(scan_dot_ce), .line_rd_act(scan_dot_act),
      .packed_idx(peg_packed_idx), .line_sel(peg_line_sel),
      .line_ready(peg_line_ready),
      .peg_base(peg_base),
      .mem_addr(pmem_addr), .mem_valid(pmem_valid), .mem_write(pmem_write),
      .mem_be(pmem_be), .mem_burstcount(pmem_burstcount), .mem_din(pmem_din),
      .mem_ready(pmem_ready), .mem_dout(pmem_dout), .mem_resp_valid(pmem_resp_valid)
  );

  pc9821_gvram_scan u_gvram_scan (
      .clk(clk), .reset(rst_q[M_GSCAN] || !cpu_run),
      .scan_enable(scan_enable), .scan_line_tick(scan_line_tick),
      .scan_page(scan_page), .scan_line_base(scan_line_base),
      .gfx_odd_line(gfx_odd_line), .line_double(gfx_line_double),
      .line_rd_addr(line_rd_addr), .line_rd_sel(line_rd_sel),
      .line_data(line_data), .line_sel(line_sel), .line_ready(line_ready),
      .scan_page_q(dbg_scan_page_q),
      .gmb_addr(gmb_addr), .gmb_en(gmb_en), .gmb_dout(gmb_dout)
  );

  pc9821_grcg #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_grcg (
      .clk(clk), .reset(rst_q[M_GRCG] || !cpu_run),
      .port_we(grcg_we), .port_addr(grcg_addr), .port_din(grcg_din),
      .expand_gate(grcg_expand_gate),
      .expand_gate_nx(grcg_expand_nx_gate),
      .tcr_gate(grcg_tcr_gate),
      .route_gate(gvr_gate_grcg),
      .cpu_valid(gvr_valid && gvram_own_grcg),
      .cpu_write(gvr_write), .cpu_addr({gvr_page, gvr_offset}),
      .cpu_din(gvr_din), .cpu_din_z(gvr_din_z), .cpu_din_f(gvr_din_f), .cpu_be(gvr_be),
      .cpu_dout(grcg_cpu_dout), .cpu_ready(grcg_cpu_ready),
      .cpu_resp_valid(grcg_cpu_resp_valid),
      /* verilator lint_off PINCONNECTEMPTY */
      .cl_valid(), .cl_write(), .cl_addr(), .cl_wdata(), .cl_wbe(), .cl_be(), .cl_rmw(),
      .cl_burst(), .cl_wdata2(),
      /* verilator lint_on PINCONNECTEMPTY */
      .cl_ready(grcg_cl_ready),
      .cl_tile(grcg_cl_tile), .cl_cap(grcg_cl_cap), .cl_arm(grcg_cl_arm),
      .cl_cap_rmw(grcg_cl_cap_rmw), .cl_hold_be(grcg_cl_hold_be),
      .cl_hold_rmw(grcg_cl_hold_rmw), .cl_hold_datum0(grcg_cl_hold_datum0),
      .cl_hold_mergeable(grcg_cl_hold_mergeable),
      .cl_cap_burst(grcg_cl_cap_burst), .cl_cap_pair_high(grcg_cl_cap_pair_high), .cl_cap_addr(grcg_cl_cap_addr),
      .cl_cap_wbe(grcg_cl_cap_wbe), .cl_cap_wdata(grcg_cl_cap_wdata),
      .cl_cap_wdata2(grcg_cl_cap_wdata2), .cl_cap_be(grcg_cl_cap_be),
      .cl_hold_valid(grcg_cl_hold_valid), .cl_hold_write(grcg_cl_hold_write),
      .cl_hold_burst(grcg_cl_hold_burst), .cl_hold_addr(grcg_cl_hold_addr),
      .cl_hold_wbe(grcg_cl_hold_wbe), .cl_hold_wdata(grcg_cl_hold_wdata),
      .cl_hold_wdata2(grcg_cl_hold_wdata2),
      .cl_rdata(gvram_cl_rdata), .cl_done(grcg_cl_done), .rd_hold(grcg_rd_hold),
      .dbg_busy(grcg_dbg_busy), .dbg_rmw(grcg_dbg_rmw), .dbg_write(grcg_dbg_write),
      .dbg_grcg_store(dbg_grcg_store)  );

  assign grcg_expand = grcg_expand_gate;
  assign grcg_expand_nx = grcg_expand_nx_gate;

  pc9821_egc u_egc (
      .clk(clk), .reset(rst_q[M_EGC] || !cpu_run),
      .reg_access(egc_access), .reg_fgbg(egc_fgbg), .reg_ope(egc_ope),
      .reg_fg(egc_fg), .reg_mask(egc_mask), .reg_bg(egc_bg),
      .reg_sft(egc_sft), .reg_leng(egc_leng), .reg_shift_we(egc_shift_we),
      .cpu_page(gvr_page), .cpu_plane(gvr_plane),
      .cpu_offset(gvr_offset), .cpu_din(gvr_din), .cpu_be(gvr_be),
      .cpu_write(gvr_write),
      .cpu_valid(gvr_valid && gvram_own_egc),
      .cpu_dout(egc_cpu_dout), .cpu_ready(egc_cpu_ready),
      .cpu_resp_valid(egc_cpu_resp_valid),
      .cl_valid(egc_cl_valid), .cl_ready(egc_cl_ready),
      .cl_write(egc_cl_write), .cl_addr(egc_cl_addr),
      .cl_wdata(egc_cl_wdata), .cl_datum0(egc_cl_datum0), .cl_wbe(egc_cl_wbe),
      .cl_burst(egc_cl_burst), .cl_wdata2(egc_cl_wdata2),
      .cl_rdata(gvram_cl_rdata), .cl_done(egc_cl_done),
      .dbg_busy(egc_dbg_busy),
      .dbg_egc_txn(dbg_egc_txn), .dbg_egc_unit(dbg_egc_unit)
  );


  assign cpu_ready = win_cpu_ready || open_cpu_ready ||
                     (gvram_cpu_ready && gvram_select) ||
                     (peg_cpu_ready && peg_reg_select) ||
                     (map_cpu_ready && cpu_valid && cpu_run && !tram_select &&
                      !open_select && !cg_win_select && !gvram_select && !peg_reg_select);
  wire reg_word_owns = win_cpu_resp_valid ||
                       gvram_cpu_resp_valid || peg_cpu_resp_valid || open_cpu_resp_valid;

  wire        win_line_beat   = win_cpu_line_word_valid;
  wire        gvram_line_beat = gvram_cpu_line_word_valid;
  wire        line_beat_owns  = win_line_beat || gvram_line_beat;
  wire [31:0] line_beat_word  = win_line_beat ? win_cpu_line_word : gvram_cpu_line_word;

  wire map_local_line_accept = cpu_line_read && cpu_valid && map_cpu_ready && !map_valid;
  reg  [1:0] map_line_beat_r;
  reg        map_line_active_r;
  always @(posedge clk) begin
    if (rst_q[M_ROUTE]) begin
      map_line_beat_r <= 2'd0;
      map_line_active_r <= 1'b0;
    end else if (!map_line_active_r) begin
      if (map_local_line_accept) begin
        map_line_beat_r <= 2'd0;
        map_line_active_r <= 1'b1;
      end
    end else if (map_line_beat_r == 2'd3) begin
      map_line_beat_r <= 2'd0;
      map_line_active_r <= 1'b0;
    end else begin
      map_line_beat_r <= map_line_beat_r + 2'd1;
    end
  end

  // synthesis translate_off
  reg [1:0] beat_seen_r;
  reg       beat_src_r;
  always @(posedge clk) begin
    if (rst_q[M_ROUTE]) begin
      beat_seen_r <= 2'd0;
    end else if (win_line_beat || gvram_line_beat) begin
      if (beat_seen_r == 2'd0) begin
        beat_src_r <= gvram_line_beat;
      end else if (gvram_line_beat != beat_src_r) begin
        $fatal(1, "pc9821_memory_subsystem: a line fill's beats changed route mid-fill");
      end
      beat_seen_r <= beat_seen_r + 2'd1;
    end else if (beat_seen_r != 2'd0 &&
                 (reg_word_owns || map_cpu_resp_valid || map_line_active_r)) begin
      $fatal(1, "pc9821_memory_subsystem: a second response while a line fill is still beating");
    end
  end
  // synthesis translate_on

  assign cpu_resp_valid = line_beat_owns || map_line_active_r ||
                          reg_word_owns || map_cpu_resp_valid;
  assign cpu_dout = line_beat_owns ? line_beat_word :
                    map_line_active_r ? 32'hFFFF_FFFF :
                    reg_word_owns ?
                    (win_cpu_resp_valid ? win_cpu_dout :
                     gvram_cpu_resp_valid ? gvram_cpu_dout :
                     peg_cpu_resp_valid ? peg_cpu_dout : open_cpu_dout) :
                    map_cpu_dout;

  // The pack's 8x16 ANK window at 0x30000 and FONT.ROM's 8x8 font at 0x80000 (tools/images/pack_layout.py).
  wire load_ank8 = load_addr[19];
  wire load_ank_word = (load_addr[31:20] == pack_base[31:20]) &&
                       ((load_addr[19:12] == 8'h30) || (load_addr[19:11] == 9'h100));
  wire load_upper_half = |load_be[3:2];
  wire [17:0] load_font_word_off = {6'd0, load_ank8, load_addr[11:1]};
  assign font_addr = load_font_word_off + {17'd0, load_upper_half};
  assign font_data = load_upper_half ? load_din[31:16] : load_din[15:0];
  assign font_we = load_valid && load_ready && load_write && load_ank_word;

  localparam [1:0] OWN_LOAD = 2'd0, OWN_DMA = 2'd1, OWN_MAP = 2'd2;
  wire [1:0] owner_fresh = loader_owns ? OWN_LOAD
                        : (dma_valid_be ? OWN_DMA : OWN_MAP);
  reg  [1:0] owner_r;
  reg        owner_locked;
  wire [1:0] owner_sel = owner_locked ? owner_r : owner_fresh;
  wire owner_is_load = (owner_sel == OWN_LOAD);
  wire owner_is_dma  = (owner_sel == OWN_DMA);
  wire owner_is_map  = (owner_sel == OWN_MAP);
  always @(posedge clk) begin
    if (rst_q[M_ROUTE]) begin
      owner_locked <= 1'b0;
      owner_r      <= OWN_MAP;
    end else if (mem_ready || !mem_valid) begin
      owner_locked <= 1'b0;
    end else if (!owner_locked) begin
      owner_locked <= 1'b1;
      owner_r      <= owner_fresh;
    end
  end

  assign load_ready = mem_ready && owner_is_load;
  wire dma_owns = owner_is_dma;
  assign dma_ready = (mem_ready && dma_owns) || dma_gv_ready || dma_tv_ready || dma_pr_ready ||
                     dma_nl_ready;
  wire   rt_head_dma    = rt_dma[rt_rd[1:0]];
  assign dma_resp_valid = (mem_resp_valid && !loader_owns && !rt_empty && rt_head_dma) ||
                          dma_gv_resp || dma_tv_resp || dma_pr_resp || dma_nl_resp_q;
  assign dma_dout       = dma_gv_resp ? vis_rdata : dma_tv_resp ? {4{dma_tv_dout}} :
                          dma_pr_resp ? peg_cpu_dout : dma_nl_resp_q ? 32'hFFFF_FFFF : mem_dout;

  wire buf_mem_valid, buf_mem_write;
  wire [31:0] buf_mem_addr, buf_mem_din, buf_mem_din_hi;
  wire  [3:0] buf_mem_be;
  wire  [7:0] buf_mem_burstcount;
  wire        buf_mem_gath;
  wire [440:0] buf_mem_gath_extra;
  wire map_slot_ready = mem_ready && owner_is_map;
  wire map_peg_route  = peg_window || map_pegc_packed;
  wire map_peg_store  = map_peg_route && map_write && (map_burstcount[7:1] == 7'd0);

  // docs/probes/XE10Y-XE10-RUN3-APER2.TXT
  wire map_sb_valid, map_sb_ready;
  wire map_pace_packed = map_pegc_packed || (peg_window && pegc_vram_en);
  pc9821_pegc_xe10_pace #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_pegc_pace (
      .clk(clk), .reset(rst_q[M_PACE] || !cpu_run),
      .timing_xe10(gvram_timing_xe10), .gfx_scan_on(gvram_gfx_scan_on), .xe10_mode(xe10_mode),
      .in_valid(map_valid), .in_write(map_write), .in_packed(map_pace_packed),
      .in_ready(map_ready),
      .out_valid(map_sb_valid), .out_ready(map_sb_ready));

  pc9821_pegc_storebuf #(
      .HOLD_CYCLES(SYS_CLOCK_HZ / 1_000_000),
      .GATHER_K(GATHER_K)
  ) u_storebuf (
      .clk(clk), .reset(rst_q[M_SBUF] || !cpu_run),
      .in_valid(map_sb_valid), .in_write(map_write),
      .in_addr(map_addr), .in_din(map_din), .in_be(map_be),
      .in_burstcount(map_burstcount),
      .in_peg_route(map_peg_route),
      .in_ready(map_sb_ready),
      .in_rd_block(rt_full),
      .sdram_size(sdram_size),
      .mem_addr(buf_mem_addr), .mem_din(buf_mem_din), .mem_din_hi(buf_mem_din_hi),
      .mem_be(buf_mem_be), .mem_burstcount(buf_mem_burstcount),
      .mem_valid(buf_mem_valid), .mem_write(buf_mem_write),
      .mem_gath(buf_mem_gath), .mem_gath_extra(buf_mem_gath_extra),
      .mem_ready(map_slot_ready),
      /* verilator lint_off PINCONNECTEMPTY */
      .busy()
    /* verilator lint_on PINCONNECTEMPTY */
  );
  wire map_slot_accept = map_slot_ready && buf_mem_valid;

  wire backend_accept = mem_ready && mem_valid;
  wire read_accept    = backend_accept && !mem_write;

`ifdef VERILATOR
  always @(posedge clk) begin
    if ((load_ready ? 1 : 0) + ((map_ready && !map_peg_store) ? 1 : 0) > 1)
      $error("pc9821_memory_subsystem: two port-0 routes ready in one cycle");
    if (backend_accept && !(owner_is_load ? load_ready : (dma_owns ? dma_ready : map_slot_accept)))
      $error("pc9821_memory_subsystem: backend accepted a request no route was ready for");
  end
`endif
  // The response-route queue counts a read's beats in 3 bits (rt_owed): z486's line fill is 4 dwords,
  // every other backend read is 1 (the loader, the DMA byte, the font reader's 8 rides fmem_*).
  localparam [7:0] MEM_RD_BURST_MAX = 8'd4;
  // A backend write is one dword (burstcount 0 or 1), the PEGC store buffer's two-dword pair drain
  // (src/memory/sdram.v: a count of 2 is port 0's pair) or a gather of 1..GATHER_K entries (mem_gath).
  localparam [7:0] MEM_WR_BURST_MAX = 8'd2;
  wire resp_beat      = mem_resp_valid;
  wire [2:0] rt_owed  = (mem_burstcount == 8'd0) ? 3'd1 : mem_burstcount[2:0];
  assign rt_empty     = (rt_wr == rt_rd);
  wire head_done      = (rt_left == 3'd1);
  assign rt_full = ((rt_wr - rt_rd) == 3'd3) && !(resp_beat && !rt_empty && head_done);
  wire [2:0] rt_promote = (rt_wr == rt_rd + 3'd1)
                          ? (read_accept ? rt_owed : 3'd0)
                          : rt_beats[rt_rd[1:0] + 2'd1];
  wire       rt_pop     = resp_beat && !rt_empty && (rt_left != 3'd0) && head_done;
  wire [2:0] rt_wr_nx   = read_accept ? (rt_wr + 3'd1) : rt_wr;
  wire [2:0] rt_rd_nx   = rt_pop ? (rt_rd + 3'd1) : rt_rd;
  wire       rt_dma_nx  = (read_accept && (rt_wr[1:0] == rt_rd_nx[1:0])) ? owner_is_dma
                                                                          : rt_dma[rt_rd_nx[1:0]];

  always @(posedge clk) begin
    if (rst_q[M_ROUTE]) begin
      rt_wr      <= 3'd0;
      rt_rd      <= 3'd0;
      rt_left    <= 3'd0;
      head_cpu_r <= 1'b0;
    end else begin
      head_cpu_r <= (rt_wr_nx != rt_rd_nx) && !rt_dma_nx;
      if (read_accept) begin
        rt_beats[rt_wr[1:0]] <= rt_owed;
        rt_dma[rt_wr[1:0]]   <= owner_is_dma;
        rt_wr <= rt_wr + 3'd1;
      end
      if (resp_beat && !rt_empty && (rt_left != 3'd0)) begin
        if (head_done) begin
          rt_rd   <= rt_rd + 3'd1;
          rt_left <= rt_promote;
        end else begin
          rt_left <= rt_left - 3'd1;
        end
      end else if (read_accept && rt_empty) begin
        rt_left <= rt_owed;
      end
    end
  end

  // A soft reboot empties the shadow (qemu pc98_mem_reset).
  wire fw_shadow_set = (fw_shadow_store && map_valid && map_ready) ||
                       (dma_fw_store && dma_owns && backend_accept);
  always @(posedge clk) begin
    if (rst_q[M_ROUTE] || soft_reboot) fw_shadow_dirty <= 1'b0;
    else if (fw_shadow_set)       fw_shadow_dirty <= 1'b1;
  end
`ifdef VERILATOR
  always @(posedge clk)
    if (!rst_q[M_ROUTE] && soft_reboot && fw_shadow_set)
      $error("pc9821_memory_subsystem: a top-window shadow store met the reboot's shadow reset");
`endif

  assign map_accepted = head_cpu_r;

  assign mem_addr = owner_is_load ? load_addr : (dma_owns ? dma_be_addr : buf_mem_addr);
  assign mem_din = owner_is_load ? load_din : (dma_owns ? dma_din : buf_mem_din);
  assign mem_din_hi = buf_mem_din_hi;
  assign mem_gath = owner_is_load ? 1'b0 : (dma_owns ? 1'b0 : buf_mem_gath);
  assign mem_gath_extra = buf_mem_gath_extra;
  assign mem_be = owner_is_load ? load_be : (dma_owns ? dma_be : buf_mem_be);
  assign mem_burstcount = owner_is_load ? load_burstcount :
                          (dma_owns ? 8'd0 : buf_mem_burstcount);
  assign mem_valid = owner_is_load ? load_valid :
                     (dma_owns ? (dma_valid_be && (dma_write || !rt_full)) : buf_mem_valid);
  assign mem_write = owner_is_load ? load_write : (dma_owns ? dma_write : buf_mem_write);

`ifdef VERILATOR
  always @(posedge clk) if (!rst_q[M_ROUTE]) begin
    if ((tram_select && open_select) || (cg_win_select && open_select) ||
        (tram_select && cg_win_select) || (gvram_select && open_select) ||
        (gvram_select && tram_select) || (gvram_select && cg_win_select) ||
        (peg_reg_select && tram_select) || (peg_reg_select && cg_win_select) ||
        (peg_reg_select && open_select) || (peg_reg_select && gvram_select))
      $fatal(1, "PC9821 memory route overlap");
    if (read_accept && rt_full)
      $fatal(1, "PC9821 response-route queue overflow");
    if (read_accept && (mem_burstcount > MEM_RD_BURST_MAX))
      $fatal(1, "PC9821 backend read of more than four dwords");
    if (head_cpu_r != (!rt_empty && !rt_head_dma))
      $fatal(1, "PC9821 registered response-route head tag disagrees with the queue");
    if (resp_beat && !rt_empty && rt_left == 3'd0)
      $fatal(1, "PC9821 response-route queue head underflow");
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
    if (mem_valid && owner_is_load && !load_valid)
      $fatal(1, "PC9821 backend request without active loader request");
    if (mem_valid && owner_is_dma && !dma_valid_be)
      $fatal(1, "PC9821 backend request without active DMA request");
    if (((mem_ready && dma_owns) ? 3'd1 : 3'd0) + (dma_gv_ready ? 3'd1 : 3'd0) +
        (dma_tv_ready ? 3'd1 : 3'd0) + (dma_pr_ready ? 3'd1 : 3'd0) +
        (dma_nl_ready ? 3'd1 : 3'd0) > 3'd1)
      $fatal(1, "PC9821 two DMA acceptors answered one byte");
    if ((dma_gv_resp ? 3'd1 : 3'd0) + (dma_tv_resp ? 3'd1 : 3'd0) +
        (dma_pr_resp ? 3'd1 : 3'd0) + (dma_nl_resp_q ? 3'd1 : 3'd0) +
        ((mem_resp_valid && !loader_owns && !rt_empty && rt_head_dma) ? 3'd1 : 3'd0) > 3'd1)
      $fatal(1, "PC9821 two DMA responses in one cycle");
    if (dma_valid && ((dma_tvram ? 3'd1 : 3'd0) + (dma_cgw ? 3'd1 : 3'd0) + (dma_gvram ? 3'd1 : 3'd0) +
                      (dma_pegr ? 3'd1 : 3'd0) + (dma_null ? 3'd1 : 3'd0) > 3'd1))
      $fatal(1, "PC9821 DMA route overlap");
    if (mem_valid && owner_is_map && !buf_mem_valid)
      $fatal(1, "PC9821 backend request without active CPU request");
  end
`endif

  // synthesis translate_off
  always @(posedge clk) if (!rst_q[M_ROUTE]) begin
    if (mem_valid && mem_write && !mem_gath && (mem_burstcount > MEM_WR_BURST_MAX))
      $fatal(1, "pc9821_memory_subsystem: a backend write of burstcount %0d (accepted up to %0d)", mem_burstcount, MEM_WR_BURST_MAX);
    if (mem_valid && mem_gath && (!mem_write || mem_burstcount == 8'd0 || mem_burstcount > 8'(GATHER_K)))
      $fatal(1, "pc9821_memory_subsystem: a gather request write=%b burstcount %0d (a write of 1..%0d entries)", mem_write, mem_burstcount, GATHER_K);
    if (cpu_valid && (cpu_burstcount > MEM_RD_BURST_MAX))
      $fatal(1, "pc9821_memory_subsystem: cpu_burstcount %0d beyond the 4-dword line fill", cpu_burstcount);
  end
  // synthesis translate_on

  wire _unused_ok = saw_download;

endmodule

`default_nettype wire
