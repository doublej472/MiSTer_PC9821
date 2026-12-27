// Takes the picture into the video clock domain and through the analog converter in use: none, pc9821_line_doubler or
// pc9821_interlacer. The 31 kHz raster always passes unchanged.
`timescale 1ns / 1ps

module pc9821_video_out #(
    parameter bit     DBL_EN     = 1'b1,
    parameter bit     TV_EN      = 1'b1,
    // 1: the doubler's slots live in the interlacer's ring.
    parameter bit     POOL_EN    = 1'b1
) (
    input            clk_sys,
    input            ce,
    input      [7:0] r_in,
    input      [7:0] g_in,
    input      [7:0] b_in,
    input            hs_in,
    input            vs_in,
    input            de_in,
    input            dbl_on,
    input            prog_on,
    input      [1:0] deflicker,
    input      [3:0] h_off,
    input      [3:0] v_off,
    input            clk_vid,
    input            vclk_31,
    input            vclk_15,
    input            vid_rst,
    output           clk_video,
    output           ce_out,
    output     [7:0] r_out,
    output     [7:0] g_out,
    output     [7:0] b_out,
    output           hs_out,
    output           vs_out,
    output           de_out,
    output           dbl_active,
    output           il_active,
    output           il_field,
    output           scaler_f1,
    output           vmode_31,
    output           fifo_ev
);

  localparam integer AW    = 4;
  localparam integer PRIME = 8;
  localparam integer DW    = 27;

  import pc9821_vclk_pkg::*;

  function automatic [AW:0] bin2gray(input [AW:0] b);
    return b ^ (b >> 1);
  endfunction
  function automatic [AW:0] gray2bin(input [AW:0] g);
    reg [AW:0] b;
    b[AW] = g[AW];
    for (int i = AW - 1; i >= 0; i--) b[i] = b[i + 1] ^ g[i];
    return b;
  endfunction

  /* verilator lint_off PROCASSINIT */
  reg  [AW:0]   wptr  = '0;
  reg  [AW:0]   wgray = '0;
  (* ramstyle = "M10K, no_rw_check" *) reg [DW-1:0] mem [0:(1 << AW) - 1];
  always @(posedge clk_sys) begin
    if (ce) begin
      mem[wptr[AW-1:0]] <= {vs_in, hs_in, de_in, r_in, g_in, b_in};
      wptr  <= wptr + 1'd1;
      wgray <= bin2gray(wptr + 1'd1);
    end
  end

  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [AW:0] wg_s1 = '0;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [AW:0] wg_s2 = '0;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [14:0] lv_s1 = 15'd2;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [14:0] lv_s2 = 15'd2;
  always @(posedge clk_vid) begin
    wg_s1 <= wgray;
    wg_s2 <= wg_s1;
    lv_s1 <= {v_off, h_off, deflicker, prog_on, vclk_15, vclk_31, dbl_on, vid_rst};
    lv_s2 <= lv_s1;
  end
  wire v_dbl_on = lv_s2[1];
  wire v_rst    = lv_s2[0];
  wire v_31     = lv_s2[2];
  wire v_15     = TV_EN & lv_s2[3];
  wire v_prog   = TV_EN & lv_s2[4];
  wire [1:0] v_df   = TV_EN ? lv_s2[6:5] : 2'd0;
  wire [3:0] v_hoff = TV_EN ? lv_s2[10:7] : 4'd0;
  wire [3:0] v_voff = TV_EN ? lv_s2[14:11] : 4'd0;
  // hps_io reports the video mode again when new_vmode changes (sys/hps_io.sv:1014 `old_vmode != new_vmode`).
  // Toggle on any settled PLL mode change ({v_31, v_15}), including 24 kHz <-> 15 kHz 480i where hcnt/vcnt stay 640x400.
  reg [1:0] vmode_q   = 2'b00;
  reg       vmode_tog = 1'b0;
  always @(posedge clk_vid) begin
    if (!v_rst && {v_31, v_15} != vmode_q) begin
      vmode_q   <= {v_31, v_15};
      vmode_tog <= ~vmode_tog;
    end
  end
  assign vmode_31 = vmode_tog;

  reg  vph = 1'b0;
  reg  [$clog2(VCE15_DEN)-1:0] vacc = '0;
  wire [$clog2(VCE15_DEN):0]   vsum = {1'b0, vacc} + ($clog2(VCE15_DEN)+1)'(VCE15_NUM);
  wire vce15 = vsum >= ($clog2(VCE15_DEN)+1)'(VCE15_DEN);
  wire vce = v_15 ? vce15 : ~vph;
  always @(posedge clk_vid) begin
    vph  <= ~vph;
    vacc <= vce15 ? $clog2(VCE15_DEN)'(vsum - ($clog2(VCE15_DEN)+1)'(VCE15_DEN)) : vsum[$clog2(VCE15_DEN)-1:0];
  end

  wire [AW:0] wbin  = gray2bin(wg_s2);
  reg  [AW:0] rptr  = '0;
  reg         primed = 1'b0;
  wire [AW:0] level = wbin - rptr;
  wire        take  = primed & vce & (level != '0);
  wire        flush   = v_rst;
  wire        recentre = primed & (level > (AW+1)'(PRIME + PRIME / 2));
  wire [AW:0] rptr_n  = flush    ? wbin :
                        recentre ? wbin - (AW+1)'(PRIME) :
                        take     ? rptr + 1'd1 : rptr;
  wire        primed_n = flush ? 1'b0 :
                         (!primed) ? (level >= (AW+1)'(PRIME)) :
                         (vce & (level == '0)) ? 1'b0 : 1'b1;
  reg  [DW-1:0] q = '0;
  reg  fifo_ev_r = 1'b0; assign fifo_ev = fifo_ev_r;
  always @(posedge clk_vid) begin
    fifo_ev_r <= recentre | (primed & vce & (level == '0)) | (flush & primed);
    rptr   <= rptr_n;
    primed <= primed_n;
    q      <= mem[rptr_n[AW-1:0]];
  end

  reg        f_ce = 1'b0;
  reg  [7:0] f_r = '0, f_g = '0, f_b = '0;
  reg        f_hs = 1'b1, f_vs = 1'b1, f_de = 1'b0;
  always @(posedge clk_vid) begin
    f_ce <= vce;
    if (vce) {f_vs, f_hs, f_de, f_r, f_g, f_b} <= take ? q : {1'b1, 1'b1, 1'b0, 24'd0};
  end
  /* verilator lint_on PROCASSINIT */

  localparam bit POOL = DBL_EN && TV_EN && POOL_EN;
  // The ring changes hands only at the start of a source frame.
  wire        pool_15;
  wire        pool_we;
  wire [10:0] pool_waddr, pool_raddr;
  wire [26:0] pool_wdata, pool_q;
  generate if (POOL) begin : g_pool_own
    /* verilator lint_off PROCASSINIT */
    reg pvs_q = 1'b1, own15 = 1'b0;
    /* verilator lint_on PROCASSINIT */
    always @(posedge clk_vid) begin
      if (f_ce) pvs_q <= f_vs;
      if (f_ce & pvs_q & ~f_vs) own15 <= v_15;
    end
    assign pool_15 = own15;
  end else begin : g_no_pool
    assign pool_15 = 1'b0;
  end endgenerate

  wire       dbl_ce;
  wire [7:0] dbl_r, dbl_g, dbl_b;
  wire       dbl_hs, dbl_vs, dbl_de;
  wire       dbl_vs_r;
  generate if (DBL_EN) begin : g_line_doubler
    pc9821_line_doubler #(.POOL(POOL)) line_doubler (
        .clk(clk_vid), .en(v_dbl_on & ~v_31 & ~v_15), .ce(f_ce), .ce2(1'b1),
        .r_in(f_r), .g_in(f_g), .b_in(f_b), .hs_in(f_hs), .vs_in(f_vs), .de_in(f_de),
        .r_out(dbl_r), .g_out(dbl_g), .b_out(dbl_b), .hs_out(dbl_hs), .vs_out(dbl_vs_r), .de_out(dbl_de),
        .ce_out(dbl_ce), .doubling(dbl_active),
        .pool_own(~pool_15), .pool_q(pool_q), .pool_we(pool_we), .pool_waddr(pool_waddr),
        .pool_wdata(pool_wdata), .pool_raddr(pool_raddr)
    );
    // 3 lines, not the GDC's 16 doubled: a Samsung SyncMaster 795DF loses sync on the longer pulse
    // (docs/dev/video-clock.md).
    /* verilator lint_off PROCASSINIT */
    reg        dv_hq = 1'b1, dv_vq = 1'b1, dv_cut = 1'b0;
    reg  [1:0] dv_hn = '0;
    /* verilator lint_on PROCASSINIT */
    wire       dv_hs_fall = dv_hq & ~dbl_hs;
    wire       dv_vs_fall = dv_vq & ~dbl_vs_r;
    wire       dv_end     = ~dbl_vs_r & ~dv_vs_fall & dv_hs_fall & (dv_hn == 2'd2);
    always @(posedge clk_vid) begin
      dv_hq  <= dbl_hs;
      dv_vq  <= dbl_vs_r;
      dv_hn  <= dv_vs_fall ? {2{~dv_hs_fall}} : dv_hs_fall ? dv_hn + 1'd1 : dv_hn;
      dv_cut <= dv_vs_fall ? 1'b0 : (dv_cut | dv_end);
    end
    assign dbl_vs = dbl_active ? (dbl_vs_r | ((dv_cut | dv_end) & ~dv_vs_fall)) : dbl_vs_r;
  end else begin : g_no_line_doubler
    assign {dbl_ce, dbl_r, dbl_g, dbl_b, dbl_hs, dbl_vs, dbl_de} = {f_ce, f_r, f_g, f_b, f_hs, f_vs, f_de};
    assign dbl_active = 1'b0;
    assign dbl_vs_r   = 1'b1;
    assign {pool_we, pool_waddr, pool_wdata, pool_raddr} = '0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_dbl = v_dbl_on ^ v_31 ^ dbl_vs_r ^ pool_15 ^ (^pool_q);
    /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate

  wire       il_ce, il_hs, il_vs, il_de, il_f1, il_prog;
  wire [7:0] il_r, il_g, il_b;
  generate if (TV_EN) begin : g_interlacer
    pc9821_interlacer #(.POOL(POOL)) interlacer (
        .clk(clk_vid), .ce(f_ce), .r_in(f_r[7:4]), .g_in(f_g[7:4]), .b_in(f_b[7:4]), .vs_in(f_vs), .de_in(f_de),
        .prog(v_prog), .deflicker(v_df), .h_off(v_hoff), .v_off(v_voff), .prog_out(il_prog), .ce_out(il_ce), .r_out(il_r), .g_out(il_g), .b_out(il_b), .hs_out(il_hs), .vs_out(il_vs), .de_out(il_de),
        .field(il_f1),
        .pool_own(pool_15), .pool_we(pool_we), .pool_waddr(pool_waddr), .pool_wdata(pool_wdata),
        .pool_raddr(pool_raddr), .pool_q(pool_q)
    );
  end else begin : g_no_interlacer
    assign {il_ce, il_r, il_g, il_b, il_hs, il_vs, il_de, il_f1, il_prog} = {1'b0, 24'd0, 1'b1, 1'b1, 1'b0, 1'b0, 1'b0};
    assign pool_q = '0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_pool = v_prog ^ (^v_df) ^ (^v_hoff) ^ (^v_voff) ^ pool_we ^ (^pool_waddr) ^ (^pool_wdata) ^ (^pool_raddr);
    /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate
  assign il_active = v_15;
  assign il_field  = v_15 & il_f1;
  // sys/ascal.vhd:1239 `IF i_inter='1' AND i_flm='0' AND i_half='0' AND INTER THEN` tests the previous field's flag,
  // so the flag is high in the field of the odd lines. A progressive frame keeps it low (sys/hps_io.sv:1007 `if(~f1) begin`).
  assign scaler_f1 = v_15 & ~il_prog & ~il_f1;

  assign {ce_out, r_out, g_out, b_out, hs_out, vs_out, de_out} = v_15 ?
      {il_ce, il_r, il_g, il_b, il_hs, il_vs, il_de} : {dbl_ce, dbl_r, dbl_g, dbl_b, dbl_hs, dbl_vs, dbl_de};
  assign clk_video = clk_vid;

endmodule
