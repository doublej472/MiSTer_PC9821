// Takes the picture into the video clock domain and through the analog converter in use: none, pc9821_line_doubler or
// pc9821_interlacer. The 31 kHz raster always passes unchanged.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - DBL_EN (line doubler), TV_EN (15 kHz interlacer), POOL_EN (share doubler RAM inside interlacer
//      ring when DBL_EN && TV_EN). No global reset; vid_rst is active-high async (2-FF synced into
//      clk_vid) and flushes the async FIFO, resets the doubler/VSYNC-cutter, and engages rst_blank.
//    - Clock domains per port group:
//        * clk_sys : ce, r_in, g_in, b_in, hs_in, vs_in, de_in, dbl_on, prog_on, deflicker, h_off, v_off
//        * async   : vclk_31, vclk_15, vid_rst (2-FF synced into clk_vid)
//        * clk_vid : clk_video (= clk_vid), ce_out, r_out, g_out, b_out, hs_out, vs_out, de_out,
//                    dbl_active, il_active, il_field, scaler_f1, vmode_31, fifo_ev
//    - clk_vid ratio: 2x source dot clock for 24/31 kHz (~42.105 / ~50.336 MHz); 75/32x 24 kHz dot
//      clock (~49.342 MHz, VCE15_NUM/DEN = 32/75) when vclk_15=1.
// 2. Handshake:
//    - clk_sys writes pixel tuples into a 16-entry (AW=4, PRIME=8) Gray-coded async FIFO on ce=1;
//      clk_vid drains at 1/2 clk_vid (24/31k) or 32/75 clk_vid (15k), recentres if level > 12, and
//      pulses fifo_ev on recentre, underrun, or flush while primed.
//    - {v_off, h_off, deflicker, prog_on, dbl_on} cross clk_sys -> clk_vid coherently via handshake.
// 3. Latency & mode asymmetry:
//    - Native 24/31 kHz: ~8-dot FIFO + 1 clk_vid stage (31 kHz always bypasses both converters).
//    - Doubled 24 kHz (dbl_active=1): +1 source line; doubled VSYNC clipped to 3 output lines.
//    - 15 kHz 480i/240p (il_active=1): 1 field through 43-line ring; POOL=1 shares 2x1024x27b
//      (SLOT_AW=10, 1-clk registered read latency) and swaps own15 strictly on f_ce && (pvs_q & ~f_vs).
//    - Post-vid_rst blanking: de_out is forced 0 during v_rst and until the first post-v_rst VSYNC
//      completes (low then high on cleaner VSYNC sample edges).
// 4. Packing & valid ranges:
//    - hs_in/vs_in and hs_out/vs_out are ACTIVE-LOW; de_in/de_out and vid_rst are ACTIVE-HIGH.
//    - vclk_31 and vclk_15 are mutually exclusive when !vid_rst (enforced by sim-only $fatal).
//    - vmode_31 is a TOGGLE bit (NOT a 31 kHz level!): toggles once per settled {v_31, v_15} mode
//      change (2 consecutive matching clk_vid cycles while !v_rst).
//    - il_field and scaler_f1 have OPPOSITE polarity in 480i: il_field=1 on upper/even-line mid-line-
//      VSYNC field; scaler_f1=1 on odd-line field (0 in 240p progressive and non-15k modes).
`timescale 1ns / 1ps

`default_nettype none

module pc9821_video_out #(
    parameter bit     DBL_EN     = 1'b1,
    parameter bit     TV_EN      = 1'b1,
    // 1: the doubler's slots live in the interlacer's ring.
    parameter bit     POOL_EN    = 1'b1
) (
    input            wire clk_sys,
    input            wire ce,
    input      wire [7:0] r_in,
    input      wire [7:0] g_in,
    input      wire [7:0] b_in,
    input            wire hs_in,
    input            wire vs_in,
    input            wire de_in,
    input            wire dbl_on,
    input            wire prog_on,
    input      wire [1:0] deflicker,
    input      wire [3:0] h_off,
    input      wire [3:0] v_off,
    input            wire clk_vid,
    input            wire vclk_31,
    input            wire vclk_15,
    input            wire vid_rst,
    output           wire clk_video,
    output           wire ce_out,
    output     wire [7:0] r_out,
    output     wire [7:0] g_out,
    output     wire [7:0] b_out,
    output           wire hs_out,
    output           wire vs_out,
    output           wire de_out,
    output           wire dbl_active,
    output           wire il_active,
    output           wire il_field,
    output           wire scaler_f1,
    output           wire vmode_31,
    output           wire fifo_ev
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
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [2:0]  v50_s1 = 3'd0;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *) reg [2:0]  v50_s2 = 3'd0;
  always @(posedge clk_vid) begin
    wg_s1  <= wgray;
    wg_s2  <= wg_s1;
    v50_s1 <= {vclk_15, vclk_31, vid_rst};
    v50_s2 <= v50_s1;
  end
  wire [11:0] sys_vid_cdc;
  cdc_vector_handshake_continuous #(.DATA_WIDTH(12)) u_sys_vid_cdc (
      .clk_in  (clk_sys),
      .clk_out (clk_vid),
      .data_in ({v_off, h_off, deflicker, prog_on, dbl_on}),
      .data_out(sys_vid_cdc)
  );
  wire v_rst    = v50_s2[0];
  wire v_31     = v50_s2[1];
  wire v_15     = TV_EN & v50_s2[2];
  wire v_dbl_on = sys_vid_cdc[0];
  wire v_prog   = TV_EN & sys_vid_cdc[1];
  wire [1:0] v_df   = TV_EN ? sys_vid_cdc[3:2] : 2'd0;
  wire [3:0] v_hoff = TV_EN ? sys_vid_cdc[7:4] : 4'd0;
  wire [3:0] v_voff = TV_EN ? sys_vid_cdc[11:8] : 4'd0;
  // hps_io reports the video mode again when new_vmode changes (sys/hps_io.sv:1014 `old_vmode != new_vmode`).
  // Toggle on any settled PLL mode change ({v_31, v_15}), including 24 kHz <-> 15 kHz 480i where hcnt/vcnt stay 640x400.
  // Require two consecutive clk_vid cycles of identical {v_31, v_15} while !v_rst so 1-cycle async CDC skew
  // between {vclk_31, vclk_15} and vid_rst cannot latch a mode change before PLL reconfiguration starts or on a
  // transient 31k <-> 15k bit skew.
  reg [1:0] vmode_cand = 2'b00;
  reg [1:0] vmode_q    = 2'b00;
  reg       vmode_tog  = 1'b0;
  always @(posedge clk_vid) begin
    vmode_cand <= {v_31, v_15};
    if (!v_rst && ({v_31, v_15} == vmode_cand) && (vmode_cand != vmode_q)) begin
      vmode_q   <= vmode_cand;
      vmode_tog <= ~vmode_tog;
    end
  end
  assign vmode_31 = vmode_tog;

  reg  vph = 1'b0;
  reg  f_ce = 1'b0;
  reg  [$clog2(VCE15_DEN)-1:0] vacc = '0;
  wire [$clog2(VCE15_DEN):0]   vsum = {1'b0, vacc} + ($clog2(VCE15_DEN)+1)'(VCE15_NUM);
  wire vce15 = vsum >= ($clog2(VCE15_DEN)+1)'(VCE15_DEN);
  wire vce   = (v_15 ? vce15 : ~vph) & ~f_ce;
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

  // synthesis translate_off
  always @(posedge clk_vid) begin
    if (!v_rst && v_31 && v_15)
      $fatal(1, "pc9821_video_out: mutually exclusive vclk_31 and vclk_15 both high while !vid_rst");
    if (primed && !flush && (level > (AW+1)'(1 << AW))) begin
      $display("WARNING: pc9821_video_out: async FIFO overrun (level=%0d > depth=%0d, recentre=%0b)",
               level, (1 << AW), recentre);
      if (!recentre)
        $fatal(1, "pc9821_video_out: async FIFO overrun without fifo_ev");
    end
  end
  // synthesis translate_on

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
      if (v_rst) begin
        pvs_q <= 1'b1;
      end else if (f_ce) begin
        pvs_q <= f_vs;
        if (pvs_q & ~f_vs) own15 <= v_15;
      end
    end
    assign pool_15 = own15;
    // synthesis translate_off
    reg own15_prev_q;
    reg own15_sw_ok_q;
    initial begin
      own15_prev_q  = 1'b0;
      own15_sw_ok_q = 1'b0;
    end
    always @(posedge clk_vid) begin
      if ((own15 != own15_prev_q) && !own15_sw_ok_q)
        $fatal(1, "pc9821_video_out: pool own15 toggled outside f_ce && (pvs_q & ~f_vs)");
      own15_prev_q  <= own15;
      own15_sw_ok_q <= !v_rst && f_ce && pvs_q && ~f_vs;
    end
    // synthesis translate_on
  end else begin : g_no_pool
    assign pool_15 = 1'b0;
  end endgenerate

  wire       dbl_ce;
  wire [7:0] dbl_r, dbl_g, dbl_b;
  wire       dbl_hs, dbl_vs, dbl_de;
  wire       dbl_vs_r;
  wire       dbl_doubling;
  generate if (DBL_EN) begin : g_line_doubler
    pc9821_line_doubler #(.SLOT_AW(10), .POOL(POOL)) line_doubler (
        .clk(clk_vid), .rst(v_rst), .en(v_dbl_on & ~v_31 & ~v_15), .ce(f_ce), .ce2(1'b1),
        .r_in(f_r), .g_in(f_g), .b_in(f_b), .hs_in(f_hs), .vs_in(f_vs), .de_in(f_de),
        .r_out(dbl_r), .g_out(dbl_g), .b_out(dbl_b), .hs_out(dbl_hs), .vs_out(dbl_vs_r), .de_out(dbl_de),
        .ce_out(dbl_ce), .doubling(dbl_doubling),
        .pool_own(~pool_15), .pool_q(pool_q), .pool_we(pool_we), .pool_waddr(pool_waddr),
        .pool_wdata(pool_wdata), .pool_raddr(pool_raddr)
    );
    // 3 lines, not the GDC's 16 doubled: some CRT VGA monitors (e.g. Samsung SyncMaster 795DF) lose sync on 32-line VSYNC.
    /* verilator lint_off PROCASSINIT */
    reg        dv_hq = 1'b1, dv_vq = 1'b1, dv_cut = 1'b0;
    reg  [1:0] dv_hn = '0;
    /* verilator lint_on PROCASSINIT */
    wire       dv_hs_fall = dv_hq & ~dbl_hs;
    wire       dv_vs_fall = dv_vq & ~dbl_vs_r;
    wire       dv_end     = ~dbl_vs_r & ~dv_vs_fall & dv_hs_fall & (dv_hn == 2'd2);
    always @(posedge clk_vid) begin
      if (v_rst) begin
        dv_hq  <= 1'b1;
        dv_vq  <= 1'b1;
        dv_hn  <= 2'd0;
        dv_cut <= 1'b0;
      end else begin
        dv_hq  <= dbl_hs;
        dv_vq  <= dbl_vs_r;
        dv_hn  <= dv_vs_fall ? {2{~dv_hs_fall}} : dv_hs_fall ? dv_hn + 1'd1 : dv_hn;
        dv_cut <= dv_vs_fall ? 1'b0 : (dv_cut | dv_end);
      end
    end
    assign dbl_vs = dbl_active ? (dbl_vs_r | ((dv_cut | dv_end) & ~dv_vs_fall)) : dbl_vs_r;
  end else begin : g_no_line_doubler
    assign {dbl_ce, dbl_r, dbl_g, dbl_b, dbl_hs, dbl_vs, dbl_de} = {f_ce, f_r, f_g, f_b, f_hs, f_vs, f_de};
    assign dbl_doubling = 1'b0;
    assign dbl_vs_r   = 1'b1;
    assign {pool_we, pool_waddr, pool_wdata, pool_raddr} = '0;
    /* verilator lint_off UNUSEDSIGNAL */
    wire unused_dbl = v_dbl_on ^ v_31 ^ dbl_vs_r ^ pool_15 ^ (^pool_q);
    /* verilator lint_on UNUSEDSIGNAL */
  end endgenerate
  assign dbl_active = ~v_15 & ~v_rst & dbl_doubling;

  wire       il_ce, il_hs, il_vs, il_de, il_f1, il_prog;
  wire [7:0] il_r, il_g, il_b;
  generate if (TV_EN) begin : g_interlacer
    pc9821_interlacer #(.POOL(POOL), .SLOT_AW(10)) interlacer (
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

  wire out_ce = v_15 ? il_ce : dbl_ce;
  wire out_hs = v_15 ? il_hs : dbl_hs;
  wire out_vs = v_15 ? il_vs : dbl_vs;
  wire out_de = v_15 ? il_de : dbl_de;

  // Blank de_out during v_rst and until the first post-v_rst VSYNC finishes (matches pc9821_video_cleaner's
  // VGA_VS update rule so sys/scanlines.v clears its XOR scanline counter before active video resumes).
  /* verilator lint_off PROCASSINIT */
  reg rst_blank   = 1'b0;
  reg rst_vs_seen = 1'b0;
  reg rst_hs_q    = 1'b1;
  /* verilator lint_on PROCASSINIT */
  wire cleaner_vs_en = (v_15 && il_f1) || (rst_hs_q && ~out_hs);
  always @(posedge clk_vid) begin
    if (out_ce) rst_hs_q <= out_hs;
    if (v_rst) begin
      rst_blank   <= 1'b1;
      rst_vs_seen <= 1'b0;
    end else if (out_ce && cleaner_vs_en) begin
      if (!out_vs)                     rst_vs_seen <= 1'b1;
      else if (rst_vs_seen && out_vs)  rst_blank   <= 1'b0;
    end
  end

  assign {ce_out, r_out, g_out, b_out, hs_out, vs_out} = v_15 ?
      {il_ce, il_r, il_g, il_b, il_hs, il_vs} : {dbl_ce, dbl_r, dbl_g, dbl_b, dbl_hs, dbl_vs};
  assign de_out    = out_de & ~v_rst & ~rst_blank;
  assign clk_video = clk_vid;

endmodule

`default_nettype wire
