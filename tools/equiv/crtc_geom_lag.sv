// SPAN: src/pc9821/video/pc9821_crtc.sv | localparam [9:0] CLK_MINX | reg  [7:0] s_x_r;
// PLANT: wire [9:0] dot = 10'd0; => wire [9:0] dot = 10'd16;
// Equivalence: pc9821_crtc geom_d lags the roots by one clk_sys at hdot = vline = 0 without changing any observable.
module m(input [7:0] a1, a2, a3, a4, a5, a6, a7, input [7:0] b1, b2, b3, b4, b5, b6, b7,
         input ca, cb,
         output mismatch);
  // SPAN-HERE
  wire [9:0] dot = 10'd0;
  wire [7:0] xa = crtc_x(ca, a1, a2, a3, a4);
  wire [9:0] ya = crtc_y(a2, a3, a5, a6, a7);
  wire [G_W-1:0] ga = crtc_d(xa, ya, crtc_hact(xa, a1), crtc_vact(ya, crtc_lf(a6, a7)),
                             a2, a3, a4, a5);
  wire [7:0] xb = crtc_x(cb, b1, b2, b3, b4);
  wire [9:0] yb = crtc_y(b2, b3, b5, b6, b7);
  wire [G_W-1:0] gb = crtc_d(xb, yb, crtc_hact(xb, b1), crtc_vact(yb, crtc_lf(b6, b7)),
                             b2, b3, b4, b5);
  function automatic [6:0] obs(input [G_W-1:0] g, input [9:0] h, input [9:0] v);
    obs = {(h >= g[G_HBLANK +: 10]),
           (h >= g[G_HS_ON +: 10]) && (h < g[G_HS_OFF +: 10]),
           (v >= g[G_VS_ON +: 10]) && (v < g[G_VS_OFF +: 10]),
           (v == g[G_VTOT_M1 +: 10]) && (h == g[G_HTOT_M1 +: 10]),
           (v == g[G_WK_SNAP +: 10]) && (h == g[G_HTOT_M1 +: 10]),
           (v == g[G_WK_SLOT +: 10]) && (h == g[G_HTOT_M1 +: 10]),
           (h == g[G_HTOT_M1 +: 10])};
  endfunction
  assign mismatch = obs(ga, dot, dot) != obs(gb, dot, dot);
endmodule
