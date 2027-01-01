// Pure combinational NEC PC-9821 Xe10 address-alias and memory-window classifier shared
// between CPU (pc9821_mem_route_decode) and DMA (pc9821_dma_route) route decoders.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Purely combinational (no clock or reset); every output reflects the current cycle's
//      inputs with zero registers and zero latency.
//    - `ENABLE_HIGH_4G` (default `1`): must be `0` or `1` (elaboration-guarded). `1` enables
//      top-4 GiB aliases (`peg_high` at `0xFFF00000-0xFFF7FFFF`, `bios_top` at
//      `0xFFFE8000-0xFFFFFFFF` and A20-masked `0xFFEE8000-0xFFEFFFFF`); `0` ties `peg_high`
//      and `bios_top` low and folds high-4 GiB alias logic out of `eff_addr` and `peg_window`
//      via `generate`.
// 2. Handshake & port-group semantics:
//    - Pre-translation group (`raw_addr[31:0]`, `sys16m_en` -> `sys16m_mirror`, `sys16m_hole`,
//      `peg_high`, `bios_top`, `eff_addr[31:0]`): decodes high/15-16 MiB aliases ahead of
//      `pc9821_memory_map`.
//    - Post-translation group (`d_addr[31:0]`, `win0_moved`, `sys16m_en`, `pegc_vram_en`,
//      `map_absent_area`, `map_pegc_nc`, `map_e_plane_nc`, `map_ems_open_bus`,
//      `map_addr_ge_ram` -> `peg_window`, `tram_window`, `tram_select`, `cg_win_select`,
//      `tram_gap`, `peg_aperture_open`, `open_select`): classifies the translated address and
//      mapper flags into local device windows and open-bus select.
//    - All ports are combinational levels with no handshake or internal state.
// 3. Latency & mode asymmetry:
//    - 0-cycle combinational latency on all paths; the pre-translation outputs depend only on
//      `raw_addr` and `sys16m_en` (acyclic when paired with `pc9821_memory_map`).
//    - `eff_addr` alias priority: `sys16m_mirror > peg_high > bios_top > raw_addr` when
//      `ENABLE_HIGH_4G = 1`; `sys16m_mirror > raw_addr` when `ENABLE_HIGH_4G = 0`.
//    - `sys16m_en = 1` (`0x043B` bit 2 clear; `docs/probes/KIT2-XE10-RISKY-43B.TXT`) mirrors
//      `0xFA0000-0xFFFFFF` to `0xA0000-0xFFFFF`, opens the `0xF80000-0xF9FFFF` hole (`sys16m_hole`),
//      and enables `0xF00000-0xF7FFFF` (`peg_window`); `peg_high` opens `peg_window` regardless of
//      `sys16m_en` when `ENABLE_HIGH_4G = 1`.
//    - When `win0_moved = 0`, `0xA0000-0xA7FFF` (`tram_window`) partitions into `tram_select`
//      (`0xA0000-0xA3FFF`), `cg_win_select` (`0xA4000-0xA4FFF`), and `tram_gap`
//      (`0xA5000-0xA7FFF`, open bus; `docs/probes/VRAM.TXT`, `docs/probes/TRAMGAP-XE10.TXT`); when
//      `win0_moved = 1`, `tram_window` is suppressed so window 0 page `0x0A` accesses RAM
//      (`docs/probes/DMAROUTE-XE10.TXT`).
//    - `peg_aperture_open` (`peg_window && !pegc_vram_en`) routes disabled PEGC aperture
//      accesses to `open_select`; `cg_win_select` masks non-PEGC open-bus flags; `map_addr_ge_ram`
//      excludes the top 32 KiB BIOS alias (`&d_addr[31:15]`).
// 4. Packing & valid ranges:
//    - `raw_addr[31:0]` and `d_addr[31:0]` accept the full 32-bit unsigned byte-address range;
//      `d_addr[11:0]` are intra-4 KiB offsets unused by region decode.
//    - `tram_select`, `cg_win_select`, and `tram_gap` are mutually exclusive and partition
//      `tram_window`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_addr_window_decode #(
    parameter integer ENABLE_HIGH_4G = 1
) (
    input  wire [31:0] raw_addr,
    /* verilator lint_off UNUSEDSIGNAL */
    // Low offset bits within 4 KiB windows do not participate in region classification.
    input  wire [31:0] d_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        win0_moved,
    input  wire        sys16m_en,
    input  wire        pegc_vram_en,
    input  wire        map_absent_area,
    input  wire        map_pegc_nc,
    input  wire        map_e_plane_nc,
    input  wire        map_ems_open_bus,
    input  wire        map_addr_ge_ram,

    output wire        sys16m_mirror,
    output wire        sys16m_hole,
    output wire        peg_high,
    output wire        bios_top,
    output wire [31:0] eff_addr,
    output wire        peg_window,
    output wire        tram_window,
    output wire        tram_select,
    output wire        cg_win_select,
    output wire        tram_gap,
    output wire        peg_aperture_open,
    output wire        open_select
);

  generate
    if ((ENABLE_HIGH_4G != 0) && (ENABLE_HIGH_4G != 1)) begin : g_bad_enable_high_4g
      pc9821_addr_window_decode_invalid_enable_high_4g u_err ();
    end
  endgenerate

  // While 0x043B bit 2 is clear (docs/probes/KIT2-XE10-RISKY-43B.TXT:3), 0xFA0000-0xFFFFFF mirrors
  // 0xA0000-0xFFFFF (NP2kai i386c/cpumem.c memsys_rd8; qemu sys16m_mirror).
  assign sys16m_mirror = sys16m_en &&
                         !(|raw_addr[31:24]) && (raw_addr[23:16] >= 8'hFA);
  assign sys16m_hole   = sys16m_en &&
                         !(|raw_addr[31:24]) && ((raw_addr[23:16] & 8'hFE) == 8'hF8);

  generate
    if (ENABLE_HIGH_4G != 0) begin : g_high_4g
      // PEGC VRAM: 512 KiB at 0xF00000 (NP2kai memvgaf) and at 0xFFF00000, there whatever 0x043B
      // holds (NP2kai i386c/cpumem.c:805, MAME pc9821.cpp:684-691).
      assign peg_high = (&raw_addr[31:24]) && (raw_addr[23:20] == 4'hF) && !raw_addr[19];
      // BIOS alias at 0xFFFE8000, and at 0xFFEE8000 (MAME pc9821.cpp:686-687) because A20 masks
      // bit 20 alone.
      assign bios_top = (&raw_addr[31:21]) && (raw_addr[19:15] >= 5'b11101);
      assign eff_addr = sys16m_mirror ? {12'd0, raw_addr[19:0]} :
                        peg_high      ? {8'd0,  raw_addr[23:0]} :
                        bios_top      ? {12'd0, raw_addr[19:0]} :
                                        raw_addr;
      assign peg_window = (sys16m_en || peg_high) &&
                          !(|d_addr[31:24]) && (d_addr[23:20] == 4'hF) &&
                          !d_addr[19];
    end else begin : g_no_high_4g
      assign peg_high   = 1'b0;
      assign bios_top   = 1'b0;
      assign eff_addr   = sys16m_mirror ? {12'd0, raw_addr[19:0]} : raw_addr;
      assign peg_window = sys16m_en &&
                          !(|d_addr[31:24]) && (d_addr[23:20] == 4'hF) &&
                          !d_addr[19];
    end
  endgenerate

  // Window 0 at page 0x0A does not reach text RAM (docs/probes/DMAROUTE-XE10.TXT cases W1/W2).
  assign tram_window   = !win0_moved && !(|d_addr[31:20]) && (d_addr[19:16] == 4'hA) && !d_addr[15];
  assign tram_select   = tram_window && !d_addr[14];
  // The CG window, 0xA4000-0xA4FFF: a glyph repeated every 32 or 64 bytes; the ITF writes and
  // checks through it (BANK4@0xFC681).
  assign cg_win_select = tram_window && d_addr[14] && !d_addr[13] && !d_addr[12];
  // 0xA5000-0xA7FFF is open bus (docs/probes/VRAM.TXT:141-142 `A600wrote=`; docs/probes/TRAMGAP-XE10.TXT:10-14
  // `got= FF FF FF FF`), but RAM through window 0 page 0x0A (WIN.TXT `0461=0A ... a=5AA5`).
  assign tram_gap      = tram_window && !tram_select && !cg_win_select;

  // 0xE0102 bit 0 opens the aperture (NP2kai mem/memvga.c memvgaf_rd8). qemu also wants 256-colour mode; not
  // followed.
  assign peg_aperture_open = peg_window && !pegc_vram_en;
  assign open_select = !cg_win_select && !peg_window &&
                       (map_absent_area || map_pegc_nc || map_e_plane_nc || map_ems_open_bus || sys16m_hole ||
                        tram_gap ||
                        (map_addr_ge_ram &&
                         !(&d_addr[31:15]))) ||
                       peg_aperture_open;

endmodule

`default_nettype wire
