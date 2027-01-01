// DMA address translation and registered 1-cycle route classification.
//
// Port-group contract:
// 1. Clock/Reset & inherited preconditions:
//    - Single clock `clk`, active-high synchronous `reset`. All route-classification registers,
//      snoop address, and open-bus response flag clear synchronously on reset.
//    - Inherits `pc9821_memory_map`'s runtime preconditions (enforced by sim-only `$fatal` inside
//      the child mapper): `top_bank <= 9`, `ems_state <= 2`, `win0_sel_moved == (win0_sel != 8'h08)`,
//      `pack_base[19:0] == 0` (1 MiB aligned), `peg_base[18:0] == 0` (512 KiB aligned),
//      `ems_page_base[19:0] == 20'h48000` when `ems_state == 1` or non-zero,
//      `fw_shadow_base[19:0] <= 20'hF8000`, `guest_ram_bytes` nonzero 1 MiB multiple
//      (`[19:0] == 0 && [31:20] != 0`), and 31-bit DMAC address limit `dma_addr_nx[31] == 0`.
// 2. Handshake:
//    - Look-ahead phase: `dma_load` pulses 1 cycle ahead of `dma_valid` with `dma_addr_nx` and
//      `dma_load_write`, latching the memory-map route classification (`dma_tvram`, `dma_cgw`,
//      `dma_gvram`, `dma_pegr`, `dma_null`, `dma_fw_store`), `dma_be_addr`, `dma_gv_plane`, and
//      `dma_snoop_addr` as held levels that persist across cycles until the next `dma_load`.
//    - Active phase: `dma_valid` qualifies the mutually exclusive route strobes (`dma_valid_tv`,
//      `dma_valid_gv`, `dma_valid_pr`, `dma_valid_nl`, `dma_valid_be`); `dma_addr` MUST match the
//      address latched on the preceding `dma_load` (enforced by sim-only `$fatal`).
//    - Open-bus / null route: `dma_nl_ready` answers combinationally on `dma_valid_nl`; a read
//      (`dma_valid_nl && !dma_write`) emits a 1-cycle registered pulse on `dma_nl_resp_q` on the
//      next clock cycle (1-cycle latency).
// 3. Mode asymmetry:
//    - Follows the CPU window map (NP2kai `mem/dmax86.c` -> `i386c/cpumem.c`; MAME `pc9801.cpp`
//      `dma_write_byte`), including `0xFA0000-0xFFFFFF` mirroring and `0xF80000-0xF9FFFF` hole under
//      `sys16m_en`, window-0 relocation, PEGC register/aperture gates, and E-plane digital open bus.
//    - Firmware shadow stores assert `dma_fw_store` only when `dma_load_write=1 && bios_ram_gate=1`
//      in `fw_window` (`0xF8000-0xFFFFF`, plus top-4G `0xFFFE8000+` when reachable).
//    - Firmware shadow reads redirect `dma_be_addr` from the ROM bank to `fw_shadow_base` in
//      `fw_window` whenever `!dma_load_write && top_shadow_en && bios_ram_gate && fw_shadow_dirty
//      && (top_bank == 4'd9)`.
// 4. Packing & valid ranges:
//    - `dma_gv_offset[14:0] = {dma_addr[14:2], 2'b00}` (dword-aligned 32 KiB plane offset);
//      `dma_gv_plane[1:0]` selects GVRAM plane `0..3`.
//    - `dma_snoop_addr[31:0]` carries the window-0-translated address (`dma_d`) for L1 invalidation.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_dma_route (
    input  wire        clk,
    input  wire        reset,

    input  wire [3:0]  top_bank,
    input  wire        ide_rom_enable,
    input  wire [1:0]  d8_bank,
    input  wire        ide_ram_gate,
    input  wire [1:0]  ems_state,
    input  wire [31:0] ems_page_base,
    input  wire        sound_spb,
    input  wire        bios_ram_gate,
    input  wire [7:0]  win0_sel,
    input  wire        win0_sel_moved,
    input  wire        top_shadow_en,
    input  wire        fw_shadow_dirty,
    input  wire [31:0] fw_shadow_base,
    input  wire [31:0] pack_base,
    input  wire [31:0] guest_ram_bytes,
    input  wire [31:0] peg_base,
    input  wire        pegc_256,
    input  wire        pegc_plane_mode,
    input  wire        pegc_vram_en,
    input  wire [3:0]  pegc_bank_a,
    input  wire [3:0]  pegc_bank_b,
    input  wire        mode2_16color,
    input  wire        sys16m_en,

    input  wire [31:0] dma_addr_nx,
    input  wire        dma_load,
    input  wire        dma_load_write,

    /* verilator lint_off UNUSEDSIGNAL */
    // Bits [31:15] and [1:0] are checked by the sim-only look-ahead contract assertion.
    input  wire [31:0] dma_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        dma_valid,
    input  wire        dma_write,

    output wire        dma_valid_tv,
    output wire        dma_valid_gv,
    output wire        dma_valid_pr,
    output wire        dma_valid_nl,
    output wire        dma_valid_be,

    output wire        dma_tvram,
    output wire        dma_cgw,
    output wire        dma_gvram,
    output wire        dma_pegr,
    output wire        dma_null,
    output wire        dma_fw_store,

    output wire [31:0] dma_be_addr,
    output wire [1:0]  dma_gv_plane,
    output wire [14:0] dma_gv_offset,
    output wire [31:0] dma_snoop_addr,

    output wire        dma_nl_ready,
    output wire        dma_nl_resp_q
);

  // NP2kai mem/dmax86.c through i386c/cpumem.c; MAME pc9801.cpp dma_write_byte.
  wire        dma_mirror;
  wire [31:0] dma_eff;
  wire [31:0] dma_d;
  wire        dma_w0;
  wire        dma_map_gvram, dma_map_absent, dma_map_ge_ram, dma_map_ems_ob;
  wire        dma_map_pegc_reg, dma_map_pegc_nc, dma_map_mv, dma_map_fw_store, dma_map_e_nc;
  wire [1:0]  dma_map_plane;
  wire [31:0] dma_map_addr;
  wire        dma_peg_window, dma_tvram_live, dma_cg_live, dma_open_live;

  pc9821_addr_window_decode #(
      .ENABLE_HIGH_4G(0)
  ) u_addr_window_decode (
      .raw_addr         (dma_addr_nx),
      .d_addr           (dma_d),
      .win0_moved       (dma_w0),
      .sys16m_en        (sys16m_en),
      .pegc_vram_en     (pegc_vram_en),
      .map_absent_area  (dma_map_absent),
      .map_pegc_nc      (dma_map_pegc_nc),
      .map_e_plane_nc   (dma_map_e_nc),
      .map_ems_open_bus (dma_map_ems_ob),
      .map_addr_ge_ram  (dma_map_ge_ram),
      /* verilator lint_off PINCONNECTEMPTY */
      // High-4G aliases are disabled (ENABLE_HIGH_4G=0); intermediate window flags fold into open_select.
      .sys16m_mirror    (dma_mirror),
      .sys16m_hole      (),
      .peg_high         (),
      .bios_top         (),
      .eff_addr         (dma_eff),
      .peg_window       (dma_peg_window),
      .tram_window      (),
      .tram_select      (dma_tvram_live),
      .cg_win_select    (dma_cg_live),
      .tram_gap         (),
      .peg_aperture_open(),
      /* verilator lint_on PINCONNECTEMPTY */
      .open_select      (dma_open_live)
  );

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
      // Look-ahead classification only; DMA uses registered outputs rather than mapper cpu_*/mem_* handshake.
      .pegc_packed(),
      .pegc_reg_win(dma_map_pegc_reg), .pegc_nc(dma_map_pegc_nc),
      // NP2kai memm_vram: the E plane is open bus in digital mode.
      .mode2_16color(mode2_16color), .e_plane_nc(dma_map_e_nc),
      .gvram_window(dma_map_gvram), .gvram_win_plane(dma_map_plane), .gvram_win_offset(),
      .cpu_addr(dma_eff), .cpu_din(32'd0),
      .cpu_addr_raw(dma_addr_nx), .xl_low20(dma_mirror), .xl_peg(1'b0),
      .cpu_dout(), .cpu_be(4'd0),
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

  wire dma_null_live  = dma_open_live ||
                        (!dma_tvram_live && !dma_map_gvram && !dma_map_pegc_reg && !dma_map_mv);

  wire [5:0] dma_cls_live = {dma_cg_live, dma_map_fw_store, dma_null_live, dma_map_pegc_reg && !dma_null_live,
                             dma_map_gvram, dma_tvram_live};

  reg [5:0]  dma_cls_r;
  reg [31:0] dma_be_addr_r;
  reg [1:0]  dma_gv_plane_r;
  reg [31:0] dma_snoop_q;
  /* verilator lint_off UNUSEDSIGNAL */
  // Read only by the sim-only dma_load/dma_addr contract assertion below.
  reg [31:0] dma_addr_ld;
  /* verilator lint_on UNUSEDSIGNAL */

  always @(posedge clk) begin
    if (reset) begin
      dma_cls_r      <= 6'd0;
      dma_be_addr_r  <= 32'd0;
      dma_gv_plane_r <= 2'd0;
      dma_snoop_q    <= 32'd0;
      dma_addr_ld    <= 32'd0;
    end else if (dma_load) begin
      dma_cls_r      <= dma_cls_live;
      dma_be_addr_r  <= dma_map_addr;
      dma_gv_plane_r <= dma_map_plane;
      dma_snoop_q    <= dma_d;
      dma_addr_ld    <= dma_addr_nx;
    end
  end

  assign dma_be_addr    = dma_be_addr_r;
  assign dma_gv_plane   = dma_gv_plane_r;
  assign dma_snoop_addr = dma_snoop_q;
  assign dma_gv_offset  = {dma_addr[14:2], 2'b00};

  assign dma_tvram    = dma_cls_r[0];
  assign dma_gvram    = dma_cls_r[1];
  assign dma_pegr     = dma_cls_r[2];
  assign dma_null     = dma_cls_r[3];
  assign dma_fw_store = dma_cls_r[4];
  assign dma_cgw      = dma_cls_r[5];

  assign dma_valid_tv = dma_valid && (dma_tvram || dma_cgw);
  assign dma_valid_gv = dma_valid && dma_gvram;
  assign dma_valid_pr = dma_valid && dma_pegr;
  assign dma_valid_nl = dma_valid && dma_null;
  assign dma_valid_be = dma_valid && !dma_gvram && !dma_tvram && !dma_cgw && !dma_pegr && !dma_null;

  // Open bus: immediate accept, 1-cycle registered read response.
  assign dma_nl_ready = dma_valid_nl;
  reg dma_nl_resp_r;
  always @(posedge clk) begin
    if (reset) dma_nl_resp_r <= 1'b0;
    else       dma_nl_resp_r <= dma_valid_nl && !dma_write;
  end
  assign dma_nl_resp_q = dma_nl_resp_r;

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && dma_valid && (dma_addr_ld !== dma_addr))
      $fatal(1, "pc9821_dma_route: DMA route registered for %08x but request is at %08x", dma_addr_ld, dma_addr);
    if (!reset && dma_valid &&
        ((dma_tvram ? 3'd1 : 3'd0) + (dma_cgw ? 3'd1 : 3'd0) + (dma_gvram ? 3'd1 : 3'd0) +
         (dma_pegr ? 3'd1 : 3'd0) + (dma_null ? 3'd1 : 3'd0) > 3'd1))
      $fatal(1, "pc9821_dma_route: DMA route overlap cls=%b", dma_cls_r);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
