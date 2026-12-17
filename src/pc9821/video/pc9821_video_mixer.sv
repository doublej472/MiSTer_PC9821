// PC-9821 video mixer: text plane over graphics plane -> the RGB the framework sees.
// The text-over-graphics priority is a selectable rule because NP2kai's p_2 rule is a model, not a measurement.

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

    // 256-colour: the references do not interleave packed display (qemu pc98-vga.c:4422-4438 is a straight 640x400
    // copy; MAME pc9821.cpp:100-123 walks rows directly).
    input  wire        pegc_256,
    input  wire        fold_bypass,
    input  wire [7:0]  packed_idx,
    input  wire        pal256_wr_en,
    input  wire [7:0]  pal256_wr_idx,
    input  wire [1:0]  pal256_wr_chan,
    input  wire [7:0]  pal256_wr_data,
    output wire [23:0] pal256_rd_q,

    input  wire [1:0]  comp_rule,
    input  wire        grph_disp,
    // Interleave odd line: NP2kai p_2i paints text only (vram/sdraw.mcr:199-243; selected on gdc.mode1 & 0x10,
    // vram/scrndraw.c:227).
    input  wire        gfx_odd_line,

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

  wire [7:0] pal_idx = fold_bypass ? packed_idx : {4'b0, fold_idx};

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

  reg        text_opaque_d, text_cell_d;
  reg [11:0] text_colour_d;
  always @(posedge clk) begin
    text_opaque_d <= text_opaque;
    text_cell_d   <= text_cell;
    text_colour_d <= text_colour;
  end
  wire        text_opaque_m = pegc_256 ? text_opaque_d : text_opaque;
  wire        text_cell_m   = pegc_256 ? text_cell_d   : text_cell;
  wire [11:0] text_colour_m = pegc_256 ? text_colour_d : text_colour;

  // Rule 00 = NP2kai p_2, 01 = cell-opaque, 10 = text-only. On the odd interleave line a transparent text dot is black
  // (NP2kai p_2i; NP2PAL_TEXT entry 0 is TEXT2 entry 0, vram/palettes.c:485, which is degpal1[0], :348-353).
  wire       text_wins  = comp_rule[0] ? text_cell_m : text_opaque_m;
  wire       grph_shown = grph_disp && line_ready && !comp_rule[1] &&
                          !(gfx_odd_line && !pegc_256);
  // Nibble replication {n,n}, not a linear scale: NP2kai pal_makeskiptable.
  wire [23:0] grph_rgb = pegc_256 ? grph_colour256 :
                         {grph_colour[11:8], grph_colour[11:8],
                          grph_colour[7:4],  grph_colour[7:4],
                          grph_colour[3:0],  grph_colour[3:0]};
  wire [23:0] text_rgb = {text_colour_m[11:8], text_colour_m[11:8],
                          text_colour_m[7:4],  text_colour_m[7:4],
                          text_colour_m[3:0],  text_colour_m[3:0]};
  wire [23:0] grph_px   = grph_shown ? grph_rgb : 24'h000000;
  wire [23:0] px        = text_wins ? text_rgb : grph_px;

  assign r_out = (h_active && v_active) ? px[23:16] : 8'h00;
  assign g_out = (h_active && v_active) ? px[15:8]  : 8'h00;
  assign b_out = (h_active && v_active) ? px[7:0]   : 8'h00;

endmodule

`default_nettype wire
