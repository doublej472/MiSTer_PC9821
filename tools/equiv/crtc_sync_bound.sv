// SPAN: src/pc9821/video/pc9821_crtc.sv | localparam [9:0] CLK_MINX | reg  [7:0] s_x_r;
// PLANT: localparam [9:0] CLK_MINX = 10'd90 => localparam [9:0] CLK_MINX = 10'd57
// PLANT: localparam [9:0] HSYNC_MIN = 10'd8, VSYNC_MIN = 10'd1; => localparam [9:0] HSYNC_MIN = 10'd8, VSYNC_MIN = 10'd0;
// PLANT: : (hs8 <= (hblank - hfp)) ? hs8 : (hblank - hfp); => : hs8;
// PLANT: : (vs10 > vs_room) ? vs_room : vs10; => : vs10;
// Bound: for every value the guest can write to the GDC SYNC parameters, in the 24 kHz and the 31 kHz
// clock, the CRTC's HSYNC and VSYNC pins pulse once a period and each pulse is shorter than the
// inactive phase of any line or frame: HSYNC low 1-256 dots against at least 464 high, VSYNC low 1-31
// lines against at least 369 high (the constant inversion in pc9821_video_cleaner rests on this).
module m(input [7:0] b1, b2, b3, b4, b5, b6, b7, input c31, output mismatch);
  // SPAN-HERE
  wire [7:0]  n_x  = crtc_x(c31, b1, b2, b3, b4);
  wire [9:0]  n_y  = crtc_y(b2, b3, b5, b6, b7);
  wire [9:0]  n_hact = crtc_hact(n_x, b1);
  wire [9:0]  n_vact = crtc_vact(n_y, crtc_lf(b6, b7));
  wire [G_W-1:0] g = crtc_d(n_x, n_y, n_hact, n_vact, b2, b3, b4, b5);
  wire [10:0] htot = {1'b0, g[G_HTOT_M1 +: 10]} + 11'd1;
  wire [10:0] vtot = {1'b0, g[G_VTOT_M1 +: 10]} + 11'd1;
  wire [10:0] hs_on = {1'b0, g[G_HS_ON +: 10]}, hs_off = {1'b0, g[G_HS_OFF +: 10]};
  wire [10:0] vs_on = {1'b0, g[G_VS_ON +: 10]}, vs_off = {1'b0, g[G_VS_OFF +: 10]};
  wire [10:0] hw = hs_off - hs_on, vw = vs_off - vs_on;
  wire h_bad = (hs_on == 11'd0) || (hs_off <= hs_on) || (hs_off > htot) || (hw > 11'd256) || (htot - hw < 11'd464);
  wire v_bad = (vs_on == 11'd0) || (vs_off <= vs_on) || (vs_off > vtot) || (vw > 11'd31) || (vtot - vw < 11'd369);
  assign mismatch = h_bad || v_bad;
endmodule
