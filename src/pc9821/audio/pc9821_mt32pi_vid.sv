// Video-clock-domain overlay leaf for the MT32-Pi SSD1306 display (`clk_vid` domain).
//
// Blends the monochrome LCD pixel over the top 2 bits of each RGB888 channel, matching
// ao486_MiSTer `ao486.sv`.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single clock `clk_vid`; no parameters, resetless.
// 2. Async Enable Crossing (`lcd_on_sys`):
//    - Asynchronous level enable from the system clock domain, synchronized into `clk_vid` via a
//      2-FF `synchronizer` (`lcd_on_sync`).
// 3. Pixel Overlay Mux (`lcd_en`, `lcd_pix`, `rgb_in[23:0]` -> `rgb_out[23:0]`):
//    - Combinational RGB mux enabled when `lcd_on_vid && lcd_en`: replaces the top 2 bits of each
//      8-bit colour channel with `{2{lcd_pix}}` and shifts the original top 6 bits into `[5:0]`;
//      passes `rgb_in` unchanged outside the active overlay region or when disabled.
// 4. Packing / Valid Ranges:
//    - `rgb_in[23:0]` and `rgb_out[23:0]` are packed `{R[7:0], G[7:0], B[7:0]}`.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_mt32pi_vid (
    input  wire        clk_vid,
    input  wire        lcd_on_sys,
    input  wire        lcd_en,
    input  wire        lcd_pix,
    input  wire [23:0] rgb_in,
    output wire [23:0] rgb_out
);

  wire lcd_on_vid;
  synchronizer lcd_on_sync (
      .clk(clk_vid),
      .in (lcd_on_sys),
      .out(lcd_on_vid)
  );

  wire lcd = lcd_on_vid && lcd_en;
  assign rgb_out = lcd
      ? {{2{lcd_pix}}, rgb_in[23:18], {2{lcd_pix}}, rgb_in[15:10], {2{lcd_pix}}, rgb_in[7:2]}
      : rgb_in;

endmodule

`default_nettype wire
