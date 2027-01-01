// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2018 Sorgelig. Derived from Template_MiSTer sys/video_cleaner.sv

// One ce_pix stage, and VS re-timed to the HS edge except in an interlaced odd field. Upstream's polarity fixers are
// replaced by the inversion they settle to for active-low syncs (tb_pc9821_video_cleaner_equiv).
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk_vid, no reset port, no parameters. Output registers
//    have no explicit power-up initializer (power up 0 on FPGA) and settle on the first ce_pix edges
//    (VGA_VS settles on the first rising ~HSync edge unless interlace & f1 is high).
// 2. Handshake: clock-enabled pipeline stage gated by ce_pix; no backpressure.
// 3. Latency & mode asymmetry: 1 ce_pix stage for R/G/B -> VGA_R/G/B, DE_in -> DE_out, and
//    ~HSync -> VGA_HS. VGA_VS captures ~VSync only on rising ~HSync (~VGA_HS & ~HSync) when
//    !(interlace & f1), and captures every ce_pix when (interlace & f1) to preserve mid-line VSYNC.
// 4. Packing & valid ranges:
//    - Inputs HSync and VSync are ACTIVE-LOW; input DE_in is ACTIVE-HIGH.
//    - Outputs VGA_HS, VGA_VS, and DE_out are all ACTIVE-HIGH.
//    - f1 is high during the field whose VSYNC starts mid-line (OPPOSITE polarity to scaler_f1).
`timescale 1ns / 1ps

`default_nettype none

module pc9821_video_cleaner (
    input            wire clk_vid,
    input            wire ce_pix,
    input      wire [7:0] R,
    input      wire [7:0] G,
    input      wire [7:0] B,
    input            wire HSync,
    input            wire VSync,
    input            wire DE_in,
    input            wire interlace,
    input            wire f1,
    output reg [7:0] VGA_R,
    output reg [7:0] VGA_G,
    output reg [7:0] VGA_B,
    output reg       VGA_VS,
    output reg       VGA_HS,
    output reg       DE_out
);

  wire hs = ~HSync;
  wire vs = ~VSync;

  always @(posedge clk_vid) begin
    if(ce_pix) begin
      VGA_HS <= hs;
      VGA_R  <= R;
      VGA_G  <= G;
      VGA_B  <= B;
      DE_out <= DE_in;
      if (interlace & f1) VGA_VS <= vs;
      else if(~VGA_HS & hs) VGA_VS <= vs;
    end
  end

endmodule

`default_nettype wire
