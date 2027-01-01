`timescale 1ps/1ps

// ==== WHAT THIS PROVES ====
// With both analog converters built, the line doubler's two 1024-sample slots live in ring banks 0..5 of the 15 kHz interlacer (pc9821_video_out POOL_EN) and a switch of the OSD's analog setting never shows the other mode's data: with clk_sys at 80 MHz, the core's dot enable driving the BIOS 24 kHz raster (848 x 440, 640 x 400 active, VSYNC edges on the HSYNC leading edge) in one red and green per mode (the new mode's blue following the position), and the real pc9821_vpll_ctl (shipped SETTLE) relocking a PLL model, a switch from Doubled to Interlaced 15kHz in the middle of a frame, and at the top of one followed by a frame whose first DE comes 260 lines late, and back from 15 kHz to Doubled in the middle of a frame, each with the source's colour changed before the switch, show from the moment the port takes the new mode only DE pixels of the new mode's red and green (black also in 15 kHz, whose picture is blanked until the field after the first source frame whose ring was written from its first DE on), the new picture up within three source frames of the relock, and doubling starting once, inside the source's VSYNC (the banks change hands only at a source VSYNC leading edge); and in steady state, Doubled and 15 kHz, every output (CE, RGB, syncs, DE, the doubling, interlace and field flags, the FIFO event) equals on every video clock that of the same pc9821_video_out with the RAMs kept apart (POOL_EN 0), driven by the same source, from three source frames after each relock on. FAIL-FIRST: a naive shared pool (banks handed over with the 15 kHz setting, no blanking, no clean-line rule) shows the doubler's words as 15 kHz picture after the Doubled-to-15 kHz switch; without the clean-line rule the doubler replays the interlacer's ring as a doubled line; and mutants of the bank write enables, column split, slot select and read enables break the steady-state equality.
//
// THE EXPECTED VALUES: the colours are the bench's own source picture; the steady-state outputs are
// those of pc9821_video_out with the converters' RAMs kept apart (POOL_EN 0, the design the pool
// replaces), driven by the same source, clocks and controller. Nothing is read out of the pooled DUT.

module tb_pc9821_video_pool;
  localparam integer SYS_HZ = 80_000_000;
  localparam real    DOT24  = 400.0e6 / 19.0;
  localparam real    FRAME_PS = 440.0 * 848.0 * 1.0e12 / DOT24;

  reg clk_sys = 1'b0;
  always #6250 clk_sys = ~clk_sys;
  reg clk50 = 1'b0;
  always #10000 clk50 = ~clk50;

  reg reset = 1'b1;
  initial begin repeat (8) @(posedge clk_sys); reset = 1'b0; end

  wire ce;
  pc9821_dot_ce #(.SYS_CLOCK_HZ(SYS_HZ)) dot_ce (.clk(clk_sys), .reset(reset), .c31(1'b0), .ce(ce));

  // gdcmastersync[1] 10 4E 07 25 07 07 90 65: 848 x 440, HFP 80 / HS 64, VFP 7 / VS 8; the VSYNC
  // edges on the HSYNC leading edge (MAME upd7220.cpp update_vsync_timer).
  localparam integer HT = 848, HA = 640, HFP = 80, HSW = 64;
  localparam integer VT = 440, VA = 400, VFP = 7, VSW = 8;
  localparam integer HS0 = HA + HFP, VS0 = VA + VFP, VS1 = VA + VFP + VSW;
  integer   hx = 0, vy = 0, fr = 0;
  // pc: the picture's red and green, and its blue when pc_var is clear; with pc_var set the blue
  // follows the position. late_de: no DE above line LATE_Y (a frame whose first DE comes late).
  localparam integer LATE_Y = 260;
  reg [23:0] pc = 24'h123456;
  reg        pc_var = 1'b0, late_de = 1'b0;
  wire       src_de = (hx < HA) && (vy < VA) && !(late_de && vy < LATE_Y);
  reg       r_hs = 1'b1, r_vs = 1'b1, r_de = 1'b0;
  reg [7:0] r_r = '0, r_g = '0, r_b = '0;
  always @(posedge clk_sys) if (ce) begin
    hx = (hx == HT - 1) ? 0 : hx + 1;
    if (hx == 0) begin
      vy = (vy == VT - 1) ? 0 : vy + 1;
      if (vy == 0) fr = fr + 1;
    end
    r_hs <= ~((hx >= HS0) && (hx < HS0 + HSW));
    r_vs <= ~(((vy > VS0) || (vy == VS0 && hx >= HS0)) && ((vy < VS1) || (vy == VS1 && hx < HS0)));
    r_de <= src_de;
    {r_r, r_g, r_b} <= src_de ? {pc[23:8], pc_var ? 8'(hx + vy) : pc[7:0]} : 24'd0;
  end

  // ==== THE VIDEO PLL (as tb_pc9821_tv15k_video) ====
  localparam real LOCK_NS = 30_000.0;
  reg  [31:0] r_n = 32'h0001_0000, r_m = 32'h0000_0A0A, r_k = 32'h35E5_0000, r_c = 32'h0000_0C0C;
  wire        mgmt_write;
  wire [5:0]  mgmt_address;
  wire [31:0] mgmt_writedata;
  integer     wcnt = 0;
  wire        waitreq = mgmt_write && (wcnt < 2);
  reg         pll_locked = 1'b0;
  reg         start_ev = 1'b0;
  always @(posedge clk50) begin
    start_ev <= 1'b0;
    if (mgmt_write) begin
      if (wcnt < 2) wcnt <= wcnt + 1;
      else begin
        wcnt <= 0;
        case (mgmt_address)
          6'd3: r_n <= mgmt_writedata;
          6'd4: r_m <= mgmt_writedata;
          6'd5: r_c <= mgmt_writedata;
          6'd7: r_k <= mgmt_writedata;
          6'd2: start_ev <= 1'b1;
          default: ;
        endcase
      end
    end
  end
  function automatic integer cdiv(input [31:0] w);
    cdiv = w[16] ? 1 : (w[15:8] + w[7:0]);
  endfunction
  function automatic real fout();
    fout = 50.0e6 * (real'(cdiv(r_m)) + real'(r_k) / 4294967296.0) / (real'(cdiv(r_n)) * real'(cdiv(r_c)));
  endfunction

  reg  clk_vid = 1'b0;
  real vhalf_ps = 1.0e12 / (2.0 * (50.0e6 * (20.0 + 904200192.0 / 4294967296.0) / 24.0));
  real v_t0 = 0.0;
  longint v_n = 0;
  initial begin
    forever begin
      real next;
      next = v_t0 + real'(v_n + 1) * vhalf_ps;
      #(next - $realtime);
      v_n = v_n + 1;
      clk_vid = ~clk_vid;
    end
  end
  initial begin
    #(LOCK_NS * 1000.0) pll_locked = 1'b1;
    forever begin
      @(posedge start_ev);
      pll_locked = 1'b0;
      #(LOCK_NS * 1000.0);
      v_t0 = $realtime;
      v_n = 0;
      vhalf_ps = 1.0e12 / (2.0 * fout());
      pll_locked = 1'b1;
    end
  end

  reg  want15 = 1'b0, dbl_on = 1'b1;
  wire vclk_31, vclk_15, busy;
  pc9821_vpll_ctl #(.STABLE(0)) vpll_ctl (
    .clk(clk50), .want_31k(1'b0), .want_15k(want15), .pll_locked(pll_locked),
    .mgmt_waitrequest(waitreq), .mgmt_write(mgmt_write), .mgmt_address(mgmt_address),
    .mgmt_writedata(mgmt_writedata), .pll_rst(), .vclk_31(vclk_31), .vclk_15(vclk_15), .busy(busy)
  );

  // ==== DUT ====
  // The pooled converters and, beside them, the separate-RAM ones: one source, one clock.
  wire       d_ce, d_hs, d_vs, d_de, d_dbl, d_il, d_f, d_ev, d_v31;
  wire [7:0] d_r, d_g, d_b;
  pc9821_video_out #(.DBL_EN(1'b1), .TV_EN(1'b1), .POOL_EN(1'b1)) dut (
    .clk_sys(clk_sys), .ce(ce),
    .r_in(r_r), .g_in(r_g), .b_in(r_b), .hs_in(r_hs), .vs_in(r_vs), .de_in(r_de),
    .dbl_on(dbl_on),
    .clk_vid(clk_vid), .vclk_31(vclk_31), .vclk_15(vclk_15), .vid_rst(busy),
    .clk_video(), .ce_out(d_ce),
    .r_out(d_r), .g_out(d_g), .b_out(d_b), .hs_out(d_hs), .vs_out(d_vs), .de_out(d_de),
    .dbl_active(d_dbl), .il_active(d_il), .scaler_f1(), .il_field(d_f), .vmode_31(d_v31), .fifo_ev(d_ev)
  );
  wire       e_ce, e_hs, e_vs, e_de, e_dbl, e_il, e_f, e_ev, e_v31;
  wire [7:0] e_r, e_g, e_b;
  pc9821_video_out #(.DBL_EN(1'b1), .TV_EN(1'b1), .POOL_EN(1'b0)) ref_out (
    .clk_sys(clk_sys), .ce(ce),
    .r_in(r_r), .g_in(r_g), .b_in(r_b), .hs_in(r_hs), .vs_in(r_vs), .de_in(r_de),
    .dbl_on(dbl_on),
    .clk_vid(clk_vid), .vclk_31(vclk_31), .vclk_15(vclk_15), .vid_rst(busy),
    .clk_video(), .ce_out(e_ce),
    .r_out(e_r), .g_out(e_g), .b_out(e_b), .hs_out(e_hs), .vs_out(e_vs), .de_out(e_de),
    .dbl_active(e_dbl), .il_active(e_il), .scaler_f1(), .il_field(e_f), .vmode_31(e_v31), .fifo_ev(e_ev)
  );
  wire [35:0] d_all = {d_ce, d_r, d_g, d_b, d_hs, d_vs, d_de, d_dbl, d_il, d_f, d_ev, d_v31};
  wire [35:0] e_all = {e_ce, e_r, e_g, e_b, e_hs, e_vs, e_de, e_dbl, e_il, e_f, e_ev, e_v31};

  // ==== MEASUREMENT ====
  // A window: from the output's switch to mode B until the source next leaves mode B's colour.
  reg        win = 1'b0, win15 = 1'b0, cmp_on = 1'b0;
  reg [23:0] win_c = '0;
  integer    d_stale, d_good, e_stale, e_good, mism, cmp_n, mism_win;
  real       t_sw, t_rst_end, t_d_first, t_e_first, t_last_mism, t_d_dbl, t_e_dbl;
  integer    d_dbl_vs_bad, d_dbl_rise;
  integer    d_overlap = 0, e_overlap = 0;
  reg        d_dbl_q = 1'b0, e_dbl_q = 1'b0, d_vs_q = 1'b1;
  always @(posedge clk_vid) begin
    if (d_dbl && d_il) d_overlap++;
    if (e_dbl && e_il) e_overlap++;
    if (win && d_ce && d_de) begin
      if ({d_r, d_g} == win_c[23:8]) begin
        d_good++;
        if (t_d_first < 0.0) t_d_first = $realtime;
      end else if (!(win15 && {d_r, d_g, d_b} == 24'd0)) begin
        if (d_stale < 8) $display("  stale: DUT shows %06h at %.3f us after the switch", {d_r, d_g, d_b}, ($realtime - t_sw) / 1.0e6);
        d_stale++;
      end
    end
    if (win && e_ce && e_de) begin
      if ({e_r, e_g} == win_c[23:8]) begin
        e_good++;
        if (t_e_first < 0.0) t_e_first = $realtime;
      end else if (!(win15 && {e_r, e_g, e_b} == 24'd0)) e_stale++;
    end
    d_dbl_q <= d_dbl;
    e_dbl_q <= e_dbl;
    d_vs_q  <= d_vs;
    if (win && d_dbl && !d_dbl_q) begin
      d_dbl_rise++;
      if (t_d_dbl < 0.0) t_d_dbl = $realtime;
      // While !d_dbl && !d_il, public vs_out passes source VSYNC through unchanged;
      // d_vs_q is the source VSYNC on the cycle doubling activates.
      if (d_vs_q || d_vs) d_dbl_vs_bad++;
    end
    if (win && e_dbl && !e_dbl_q && t_e_dbl < 0.0) t_e_dbl = $realtime;
    if (d_all != e_all) begin
      if (cmp_on) begin
        if (mism < 8) $display("  mismatch at %.3f us: DUT %09h REF %09h", $realtime / 1.0e6, d_all, e_all);
        mism++;
      end
      if (win) begin mism_win++; t_last_mism = $realtime; end
    end
    if (cmp_on) cmp_n++;
  end
  always @(negedge busy) if (win) t_rst_end = $realtime;

  initial begin
    #(3.0e12);
    $fatal(1, "TB_PC9821_VIDEO_POOL: watchdog (3 s simulated)");
  end

  // ==== CHECKS ====
  integer errors = 0;
  task automatic check(input bit ok, input string what);
    if (!ok) begin $display("FAIL: %0s", what); errors++; end
    else $display("  ok   %0s", what);
  endtask
  task automatic at(input integer f, input integer y, input integer x);
    while (!(fr == f && vy == y && hx == x)) @(posedge clk_sys);
  endtask
  task automatic open_win(input bit to15, input [23:0] c);
    begin
      win_c = c; win15 = to15;
      d_stale = 0; d_good = 0; e_stale = 0; e_good = 0; mism_win = 0; d_dbl_vs_bad = 0; d_dbl_rise = 0;
      t_rst_end = -1.0; t_d_first = -1.0; t_e_first = -1.0; t_last_mism = -1.0; t_d_dbl = -1.0; t_e_dbl = -1.0;
      t_sw = $realtime;
      dbl_on = !to15; want15 = to15;
      while (d_il != to15) @(posedge clk_vid);
      win = 1'b1;
    end
  endtask
  task automatic close_win(input string name, input integer min_good);
    begin
      win = 1'b0;
      $display("  %0s: VSYNC-to-picture after the relock: DUT first mode-B pixel %.3f ms, separate RAMs %.3f ms after the relock; outputs differ until %.3f ms after it; separate RAMs showed %0d pixels of the old picture",
               name, (t_d_first - t_rst_end) / 1.0e9, (t_e_first - t_rst_end) / 1.0e9, (t_last_mism - t_rst_end) / 1.0e9, e_stale);
      check(d_stale == 0, $sformatf("%0s: no displayed pixel carries anything but mode B's picture%0s (%0d do)", name, win15 ? " or black" : "", d_stale));
      check(d_good >= min_good && t_rst_end > 0.0 && t_d_first - t_rst_end < 3.0 * FRAME_PS,
            $sformatf("%0s: mode B's picture is up within three source frames of the relock (%0d pixels, %.3f ms)", name, d_good, (t_d_first - t_rst_end) / 1.0e9));
      check(t_last_mism - t_rst_end < 3.0 * FRAME_PS,
            $sformatf("%0s: the pooled output equals the separate-RAM output from three source frames after the relock on (last difference %.3f ms)", name, (t_last_mism - t_rst_end) / 1.0e9));
    end
  endtask

  localparam [23:0] C_DBL_A = 24'h123456, C_15_B = 24'hCCCCCC, C_15_A = 24'h77DDEE, C_DBL_B = 24'hA55AC3;
  initial begin
    mism = 0; cmp_n = 0;
    // Doubled from power-up.
    at(2, 0, 0); cmp_on = 1'b1;
    at(4, 198, 0); cmp_on = 1'b0;
    // Doubled -> 15 kHz in the middle of a frame.
    pc = C_15_B; pc_var = 1'b1;
    at(4, 200, 300); open_win(1'b1, C_15_B);
    at(7, 0, 0); cmp_on = 1'b1;
    at(10, 0, 0); close_win("Doubled to 15 kHz (mid-frame)", 3 * 200 * 640);
    pc = C_15_A; pc_var = 1'b0;
    // 15 kHz -> Doubled in the middle of a frame.
    at(12, 198, 0); cmp_on = 1'b0; pc = C_DBL_B; pc_var = 1'b1;
    at(12, 200, 300); open_win(1'b0, C_DBL_B);
    at(15, 0, 0); cmp_on = 1'b1;
    at(17, 0, 0); close_win("15 kHz to Doubled (mid-frame)", 3 * 800 * 640);
    check(d_dbl_rise == 1 && d_dbl_vs_bad == 0,
          $sformatf("15 kHz to Doubled: the doubled picture starts inside the source's VSYNC, once (%0d starts, %0d outside VSYNC)", d_dbl_rise, d_dbl_vs_bad));
    $display("  15 kHz to Doubled: doubling starts %.3f ms after the relock (separate RAMs %.3f ms)", (t_d_dbl - t_rst_end) / 1.0e9, (t_e_dbl - t_rst_end) / 1.0e9);
    cmp_on = 1'b0;
    // Doubled -> 15 kHz at the top of a frame, the next frame's first DE LATE_Y lines late.
    pc = C_DBL_A; pc_var = 1'b0;
    at(18, 0, 0); pc = C_15_B; pc_var = 1'b1;
    at(18, 20, 300); open_win(1'b1, C_15_B); late_de = 1'b1;
    at(20, 0, 0); late_de = 1'b0;
    at(21, 0, 0); cmp_on = 1'b1;
    at(24, 0, 0); close_win("Doubled to 15 kHz (top of the frame)", 3 * 200 * 640);
    cmp_on = 1'b0;
    check(mism == 0 && cmp_n > 9 * 700_000,
          $sformatf("steady state: the pooled output equals the separate-RAM output on every video clock, Doubled and 15 kHz (%0d clocks, %0d differ)", cmp_n, mism));
    check(d_overlap == 0 && e_overlap == 0,
          $sformatf("V-RTL-20: dbl_active && il_active never overlap across mode switches (pooled %0d, separate %0d)", d_overlap, e_overlap));

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_VIDEO_POOL: %0d check(s) failed", errors);
    $display("TB_PC9821_VIDEO_POOL: PASS");
    $finish;
  end
endmodule
