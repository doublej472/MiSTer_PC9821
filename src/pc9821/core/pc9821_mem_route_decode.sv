// Pure combinational CPU address/window decode, pack-derived base offsets, Xe10 display mode
// index, and ANK font-load snooping for pc9821_memory_subsystem.
//
// Port-group contract:
// 1. Clock/Reset: purely combinational (no clock or reset); every output reflects the current
//    cycle's inputs with zero registers and zero latency.
// 2. Handshake & port-group semantics:
//    - Dual address space (`cpu_addr` vs `map_d_addr`): `eff_addr` is the post-alias address
//      derived from `cpu_addr` (priority `sys16m_mirror > peg_high > bios_top`) and fed into
//      `pc9821_memory_map`. `map_d_addr` MUST be `pc9821_memory_map`'s translated address for
//      `eff_addr`, equal to `eff_addr` whenever `cpu_valid && !map_win0_moved` (enforced by
//      sim-only `$fatal`), and differing only when window 0 (`0x80000-0x9FFFF`) is relocated
//      (`map_win0_moved=1`).
//    - Mapper/window control outputs: `map_cpu_valid` gates `u_mapper.cpu_valid` (high only when
//      `cpu_valid && cpu_run` and no local/open-bus select is asserted); `map_local_line_accept`
//      asserts when `cpu_line_read && map_cpu_valid && map_cpu_ready && !map_valid` to trigger
//      the 4-beat local open-bus line fill; `map_peg_route` flags PEGC VRAM traffic (`peg_window ||
//      map_pegc_packed`) for storebuf coalescing; `map_pace_packed` flags paced packed PEGC
//      accesses (`map_pegc_packed || (peg_window && pegc_vram_en)`); `peg_aperture_open` flags
//      open-bus accesses to the disabled 512 KiB PEGC aperture (`peg_window && !pegc_vram_en`);
//      `tram_window` spans `0xA0000-0xA7FFF` (when `!map_win0_moved`), partitioned into
//      `tram_select` (`0xA0000-0xA3FFF`), `cg_win_select` (`0xA4000-0xA4FFF`), and `tram_gap`
//      (`0xA5000-0xA7FFF`).
//    - ANK font-load snoop (`load_valid`, `load_ready`, `load_write`, `load_addr`, `load_din`,
//      `load_be` -> `font_we`, `font_addr`, `font_data`): passively snoops accepted ROM loader
//      writes (`load_valid && load_ready && load_write`) targeting `pack_base + 0x30000..0x30FFF`
//      (8x16 ANK) or `pack_base + 0x80000..0x807FF` (8x8 FONT.ROM), pulsing `font_we` for 1 cycle
//      with 0-cycle combinational latency.
// 3. Mode asymmetry & invariants:
//    - Mirror/high aliases (`sys16m_mirror`, `sys16m_hole`, `peg_high`, `bios_top`) decode from
//      `cpu_addr`: `0xFA0000-0xFFFFFF` mirrors `0xA0000-0xFFFFF` while `sys16m_en=1`;
//      `0xF80000-0xF9FFFF` is an open-bus hole; `0xFFF00000-0xFFF7FFFF` aliases the 512 KiB PEGC
//      VRAM window regardless of `sys16m_en`; `0xFFFE8000-0xFFFFFFFF` and `0xFFEE8000-0xFFEFFFFF`
//      alias the top BIOS window. Window selects (`tram_window`, `cg_win_select`, `peg_window`,
//      `open_select`) decode from `map_d_addr` and mapper flags.
//    - `0xA5000-0xA7FFF` is open bus (`tram_gap`) when accessed directly, but RAM when reached via
//      window 0 page `0x0A` (`map_win0_moved=1`).
//    - The five device/open-bus route selects (`tram_select`, `cg_win_select`, `gvram_select`,
//      `peg_reg_select`, `open_select`) are mutually exclusive whenever `cpu_valid && cpu_run`.
// 4. Packing & valid ranges:
//    - `PACK_BYTES` must be non-zero (elaboration-guarded); `pack_base[31:0]` must be 1 MiB
//      aligned (`pack_base[19:0] == 0`) so `load_ank_word` matches `pack_base + 0x30000/0x80000`.
//      `ems_page_base`, `fw_shadow_base`, and `peg_base` place their regions directly above
//      `pack_base + PACK_BYTES` using `sdram_pkg` offsets.
//    - `font_addr[17:0]` indexes 16-bit font words for `pc9821_cg`: `18'h00000..18'h007FF` for
//      the 8x16 ANK window (`pack+0x30000..0x30FFF`) and `18'h00800..18'h00BFF` for the 8x8
//      FONT.ROM table (`pack+0x80000..0x807FF`). Whenever `font_we=1`, `load_addr[0]` MUST be 0
//      and `load_be` MUST enable a single 16-bit half-word (`|load_be != 0` and not both halves;
//      enforced by sim-only `$fatal`).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_mem_route_decode #(
    parameter [26:0] PACK_BYTES = 27'h010_0000
) (
    input  wire [31:0] cpu_addr,
    input  wire        cpu_valid,
    input  wire        cpu_line_read,
    input  wire        cpu_run,
    input  wire        sys16m_en,
    input  wire        pegc_256,
    input  wire        pegc_vram_en,
    input  wire        gvram_crt31k,
    input  wire [31:0] pack_base,

    /* verilator lint_off UNUSEDSIGNAL */
    // Low offset bits within 4 KiB windows do not participate in region classification.
    input  wire [31:0] map_d_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        map_win0_moved,
    input  wire        map_gvram_window,
    input  wire        map_pegc_reg_win,
    input  wire        map_pegc_nc,
    input  wire        map_pegc_packed,
    input  wire        map_e_plane_nc,
    input  wire        map_absent_area,
    input  wire        map_ems_open_bus,
    input  wire        map_addr_ge_ram,
    input  wire        map_cpu_ready,
    input  wire        map_valid,

    input  wire        load_valid,
    input  wire        load_ready,
    input  wire        load_write,
    /* verilator lint_off UNUSEDSIGNAL */
    // Bit 0 of load_addr is byte-offset inside a 16-bit word; font writes are 16-bit word aligned.
    input  wire [31:0] load_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [31:0] load_din,
    /* verilator lint_off UNUSEDSIGNAL */
    // Lower half-word enables [1:0] are implied when upper half-word [3:2] is clear.
    input  wire [3:0]  load_be,
    /* verilator lint_on UNUSEDSIGNAL */

    output wire        sys16m_mirror,
    output wire        sys16m_hole,
    output wire        peg_high,
    output wire        bios_top,
    output wire [31:0] eff_addr,

    output wire [31:0] ems_page_base,
    output wire [31:0] fw_shadow_base,
    output wire [31:0] peg_base,
    output wire [1:0]  xe10_mode,

    output wire        peg_window,
    output wire        tram_window,
    output wire        tram_select,
    output wire        cg_win_select,
    output wire        tram_gap,
    output wire        gvram_select,
    output wire        peg_reg_select,
    output wire        peg_aperture_open,
    output wire        open_select,
    output wire        map_cpu_valid,
    output wire        map_local_line_accept,
    output wire        map_peg_route,
    output wire        map_pace_packed,

    output wire [17:0] font_addr,
    output wire [15:0] font_data,
    output wire        font_we
);

  generate
    if (PACK_BYTES == 27'd0) begin : g_bad_pack_bytes
      pc9821_mem_route_decode_requires_nonzero_pack_bytes u_err ();
    end
  endgenerate

  // The Xe10 timing table's display mode (0=24k/16c, 1=31k/16c, 2=31k/256c, 3=24k/256c).
  assign xe10_mode = !gvram_crt31k ? (pegc_256 ? 2'd3 : 2'd0) : (pegc_256 ? 2'd2 : 2'd1);

  pc9821_addr_window_decode #(
      .ENABLE_HIGH_4G(1)
  ) u_addr_window_decode (
      .raw_addr         (cpu_addr),
      .d_addr           (map_d_addr),
      .win0_moved       (map_win0_moved),
      .sys16m_en        (sys16m_en),
      .pegc_vram_en     (pegc_vram_en),
      .map_absent_area  (map_absent_area),
      .map_pegc_nc      (map_pegc_nc),
      .map_e_plane_nc   (map_e_plane_nc),
      .map_ems_open_bus (map_ems_open_bus),
      .map_addr_ge_ram  (map_addr_ge_ram),
      .sys16m_mirror    (sys16m_mirror),
      .sys16m_hole      (sys16m_hole),
      .peg_high         (peg_high),
      .bios_top         (bios_top),
      .eff_addr         (eff_addr),
      .peg_window       (peg_window),
      .tram_window      (tram_window),
      .tram_select      (tram_select),
      .cg_win_select    (cg_win_select),
      .tram_gap         (tram_gap),
      .peg_aperture_open(peg_aperture_open),
      .open_select      (open_select)
  );

  assign ems_page_base  = pack_base + {5'd0, PACK_BYTES} + {5'd0, sdram_pkg::SDRAM_EMS_ABOVE_PACK};
  assign fw_shadow_base = pack_base + {5'd0, PACK_BYTES} + {5'd0, sdram_pkg::SDRAM_SHADOW_ABOVE_PACK};
  assign peg_base       = pack_base + {5'd0, PACK_BYTES} + {5'd0, sdram_pkg::SDRAM_PEGC_ABOVE_PACK};

  assign gvram_select   = map_gvram_window;
  assign peg_reg_select = map_pegc_reg_win;

  assign map_cpu_valid = cpu_valid && cpu_run && !tram_select && !open_select &&
                         !cg_win_select && !gvram_select && !peg_reg_select;
  assign map_local_line_accept = cpu_line_read && map_cpu_valid && map_cpu_ready && !map_valid;
  assign map_peg_route   = peg_window || map_pegc_packed;
  assign map_pace_packed = map_pegc_packed || (peg_window && pegc_vram_en);

  // The pack's 8x16 ANK window at 0x30000 and FONT.ROM's 8x8 font at 0x80000 (tools/images/pack_layout.py).
  wire        load_ank8          = load_addr[19];
  wire        load_ank_word      = (load_addr[31:20] == pack_base[31:20]) &&
                                   ((load_addr[19:12] == 8'h30) || (load_addr[19:11] == 9'h100));
  wire        load_upper_half    = |load_be[3:2];
  wire [17:0] load_font_word_off = {6'd0, load_ank8, load_addr[11:1]};
  assign font_addr = load_font_word_off + {17'd0, load_upper_half};
  assign font_data = load_upper_half ? load_din[31:16] : load_din[15:0];
  assign font_we   = load_valid && load_ready && load_write && load_ank_word;

  // synthesis translate_off
  always @* begin
    if (cpu_valid && !map_win0_moved && (map_d_addr !== eff_addr))
      $fatal(1, "pc9821_mem_route_decode: map_d_addr=%08x != eff_addr=%08x while cpu_valid && !map_win0_moved (cpu_addr=%08x)",
             map_d_addr, eff_addr, cpu_addr);
    if (cpu_valid && cpu_run &&
        ($countones({tram_select, cg_win_select, gvram_select, peg_reg_select, open_select}) > 1))
      $fatal(1, "pc9821_mem_route_decode: overlapping route selects tram=%b cg=%b gvram=%b pegr=%b open=%b addr=%08x",
             tram_select, cg_win_select, gvram_select, peg_reg_select, open_select, cpu_addr);
    if (font_we) begin
      if (load_addr[0])
        $fatal(1, "pc9821_mem_route_decode: font_we asserted with odd load_addr=%08x", load_addr);
      if ((|load_be[3:2] && |load_be[1:0]) || !(|load_be))
        $fatal(1, "pc9821_mem_route_decode: font_we requires single half-word load_be (got %b)", load_be);
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
