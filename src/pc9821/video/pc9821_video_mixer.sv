// Lays the text plane over the graphics plane and expands the result to RGB.
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk, no reset port, no parameters. Internal 1-cycle
//    256-colour alignment registers (*_d) power up 0 via PROCASSINIT; internal palettes power up to
//    NEC 16-colour defaults and zeroed 256-colour RAM.
// 2. Handshake: streaming pixel compositor with no backpressure. line_rd_addr (h_active ? dot_x[9:3]
//    : 7'd0) and line_rd_sel (line_sel) require 0-clock combinational line_data response. Palette
//    writes (pal_wr_en, pal256_wr_en) are 1-cycle synchronous strobes on posedge clk.
// 3. Latency & mode asymmetry:
//    - pegc_256 = 0 (planar 16-col / 8-col digital): 0-clock combinational from dot_x, h_active,
//      v_active, text_*, line_data, line_ready, comp_rule, grph_disp, gfx_odd_line, line_double to
//      r_out/g_out/b_out.
//    - pegc_256 = 1 (packed 256-col): 1-clock registered latency to match the internal 1-clock M10K
//      palette lookup; packed_idx must arrive aligned with the unregistered text_*/h_active/v_active
//      cycle (one clk before r_out/g_out/b_out). Because the 1-clock *_d delay registers run
//      unconditionally and pegc_256 directly muxes the unregistered vs *_d paths (and the
//      gfx_odd_line gate), switching pegc_256 during active video takes effect combinationally on
//      that cycle: 0->1 switches from the current cycle's 16-col/unregistered controls to the prior
//      cycle's *_d controls and registered 256-col palette pixel; 1->0 switches directly to the
//      current cycle's unregistered controls/16-col pixel and immediately re-enables gfx_odd_line.
//      pal256_rd_q has 1-clock latency on pal256_wr_idx.
// 4. Packing & valid ranges:
//    - dot_x[9:0]: dot_x[9:3] = 8-dot column, dot_x[2:0] = dot within column (0 = MSB/leftmost).
//    - text_colour[11:0] = {R[3:0], G[3:0], B[3:0]}, expanded {n, n} to 8-bit RGB.
//    - comp_rule[1:0]: 2'b00 = transparent text over graphics (text_opaque), 2'b01 = opaque text
//      cell over graphics (text_cell), 2'b10 = text only (text_opaque, graphics off), 2'b11 = opaque
//      text cell only (text_cell, graphics off).
//    - Passed-through palette encodings: *_wr_chan 0=G, 1=R, 2/3=B; pal256_rd_q = {B, R, G};
//      pal_dig[31:0] = swizzled {d3, d1, d2, d0} digital palette bytes.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_video_mixer (
    input  wire        clk,

    input  wire [9:0]  dot_x,
    input  wire        h_active,
    input  wire        v_active,

    input  wire        text_opaque,
    input  wire        text_cell,
    input  wire [11:0] text_colour,

    input  wire [31:0] line_data,
    input  wire        line_ready,
    input  wire        line_sel,
    output wire [6:0]  line_rd_addr,
    output wire        line_rd_sel,

    input  wire        pal_mode16,
    input  wire [31:0] pal_dig,
    input  wire        pal_wr_en,
    input  wire [3:0]  pal_wr_idx,
    input  wire [1:0]  pal_wr_chan,
    input  wire [3:0]  pal_wr_data,

    // The packed display is not interleaved (qemu pc98-vga.c:4422-4438, MAME pc9821.cpp:100-123).
    input  wire        pegc_256,
    input  wire [7:0]  packed_idx,
    input  wire        pal256_wr_en,
    input  wire [7:0]  pal256_wr_idx,
    input  wire [1:0]  pal256_wr_chan,
    input  wire [7:0]  pal256_wr_data,
    output wire [23:0] pal256_rd_q,

    input  wire [1:0]  comp_rule,
    input  wire        grph_disp,
    // The interleave's odd line shows text only (NP2kai vram/sdraw.mcr:199-243, vram/scrndraw.c:227).
    input  wire        gfx_odd_line,
    // The odd line shows the graphics of the line above it (NP2kai p_2ie with skiplight 255, vram/sdraw.mcr:297-353).
    input  wire        line_double,

    output wire [7:0]  r_out,
    output wire [7:0]  g_out,
    output wire [7:0]  b_out
);

  wire [6:0] col = dot_x[9:3];
  assign line_rd_addr = h_active ? col : 7'd0;
  assign line_rd_sel  = line_sel;

  wire [3:0] fold_idx;
  pc9821_plane_fold u_fold (
      .column(line_data),
      .dot(dot_x[2:0]),
      .idx(fold_idx)
  );

  wire [7:0] pal_idx = {4'b0, fold_idx};

  wire [11:0] grph_colour;
  wire [23:0] grph_colour256;
  pc9821_gfx_palette u_palette (
      .clk(clk),
      .idx(pal_idx),
      .mode16(pal_mode16),
      .dig(pal_dig),
      .we(pal_wr_en), .widx(pal_wr_idx), .wchan(pal_wr_chan), .wdata(pal_wr_data),
      .colour(grph_colour),
      .p256_we(pal256_wr_en), .p256_widx(pal256_wr_idx),
      .p256_wchan(pal256_wr_chan), .p256_wdata(pal256_wr_data),
      .idx256(packed_idx), .colour256(grph_colour256), .p256_rdata(pal256_rd_q)
  );

  // Align text, blanking, and compositor controls with the 1-clk registered 256-colour palette read.
  /* verilator lint_off PROCASSINIT */
  reg        text_opaque_d = 1'b0;
  reg        text_cell_d   = 1'b0;
  reg [11:0] text_colour_d = 12'd0;
  reg        h_active_d    = 1'b0;
  reg        v_active_d    = 1'b0;
  reg        grph_disp_d   = 1'b0;
  reg        line_ready_d  = 1'b0;
  reg  [1:0] comp_rule_d   = 2'b00;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    text_opaque_d <= text_opaque;
    text_cell_d   <= text_cell;
    text_colour_d <= text_colour;
    h_active_d    <= h_active;
    v_active_d    <= v_active;
    grph_disp_d   <= grph_disp;
    line_ready_d  <= line_ready;
    comp_rule_d   <= comp_rule;
  end
  wire        text_opaque_m = pegc_256 ? text_opaque_d : text_opaque;
  wire        text_cell_m   = pegc_256 ? text_cell_d   : text_cell;
  wire [11:0] text_colour_m = pegc_256 ? text_colour_d : text_colour;
  wire        h_active_m    = pegc_256 ? h_active_d    : h_active;
  wire        v_active_m    = pegc_256 ? v_active_d    : v_active;
  wire        grph_disp_m   = pegc_256 ? grph_disp_d   : grph_disp;
  wire        line_ready_m  = pegc_256 ? line_ready_d  : line_ready;
  wire  [1:0] comp_rule_m   = pegc_256 ? comp_rule_d   : comp_rule;

  // Rule 00 = NP2kai p_2, which is a model and not a measurement; 01 = opaque text cells; 10 = text only. A
  // transparent text dot on the odd line is black (NP2kai p_2i, vram/palettes.c:485).
  wire       text_wins  = comp_rule_m[0] ? text_cell_m : text_opaque_m;
  wire       grph_shown = grph_disp_m && line_ready_m && !comp_rule_m[1] &&
                          !(gfx_odd_line && !pegc_256 && !line_double);
  // {n,n}, not a linear scale (NP2kai pal_makeskiptable).
  wire [23:0] grph_rgb = pegc_256 ? grph_colour256 :
                         {grph_colour[11:8], grph_colour[11:8],
                          grph_colour[7:4],  grph_colour[7:4],
                          grph_colour[3:0],  grph_colour[3:0]};
  wire [23:0] text_rgb = {text_colour_m[11:8], text_colour_m[11:8],
                          text_colour_m[7:4],  text_colour_m[7:4],
                          text_colour_m[3:0],  text_colour_m[3:0]};
  wire [23:0] grph_px   = grph_shown ? grph_rgb : 24'h000000;
  wire [23:0] px        = text_wins ? text_rgb : grph_px;

  assign r_out = (h_active_m && v_active_m) ? px[23:16] : 8'h00;
  assign g_out = (h_active_m && v_active_m) ? px[15:8]  : 8'h00;
  assign b_out = (h_active_m && v_active_m) ? px[7:0]   : 8'h00;

endmodule

`default_nettype wire
