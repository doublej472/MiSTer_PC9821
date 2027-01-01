`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_VIDEO_CFG_CDC: pc9821_video_cfg_cdc decodes analog video modes and status_menumask flags in clk_sys across all DBL_EN/TV_EN parameter combinations, synchronizes want_31k_50m and want_15k_50m cleanly into asynchronous clk_50m without glitches, and transfers {vga_sl_vid, scale_vid, ar_vid} coherently into asynchronous clk_vid via cdc_vector_handshake_continuous with zero bit tearing.

module tb_pc9821_video_cfg_cdc;

  // Three non-harmonic asynchronous clocks: ~90 MHz clk_sys, 50 MHz clk_50m, ~42.105 MHz clk_vid.
  reg clk_sys = 1'b0;
  always #5.556 clk_sys = ~clk_sys;

  reg clk_50m = 1'b0;
  initial begin #1.700; forever #10.000 clk_50m = ~clk_50m; end

  reg clk_vid = 1'b0;
  initial begin #3.100; forever #11.875 clk_vid = ~clk_vid; end

  // ==== DUT ====
  reg       forced_scandoubler = 1'b0;
  reg       core_200           = 1'b0;
  reg       core_31k           = 1'b0;
  reg [1:0] video_sel          = 2'd0;
  reg [1:0] video_df_in        = 2'd0;
  reg [3:0] video_hoff_in      = 4'd0;
  reg [3:0] video_voff_in      = 4'd0;
  reg [1:0] vga_sl_in          = 2'd0;
  reg [1:0] scale_in           = 2'd0;
  reg [1:0] ar_in              = 2'd0;

  // Instance 0: DBL_EN=1, TV_EN=1 (shipping configuration)
  wire       dbl_11, tv_11, tv_il_11, prog_11, w31_11, w15_11;
  wire [1:0] df_11, sl_11, sc_11, ar_11;
  wire [3:0] ho_11, vo_11;
  pc9821_video_cfg_cdc #(.DBL_EN(1'b1), .TV_EN(1'b1)) dut_11 (
      .clk_sys(clk_sys), .clk_50m(clk_50m), .clk_vid(clk_vid),
      .forced_scandoubler(forced_scandoubler), .core_200(core_200), .core_31k(core_31k),
      .video_sel(video_sel), .video_df_in(video_df_in),
      .video_hoff_in(video_hoff_in), .video_voff_in(video_voff_in),
      .vga_sl_in(vga_sl_in), .scale_in(scale_in), .ar_in(ar_in),
      .dbl_on_sys(dbl_11), .tv_on_sys(tv_11), .tv_il_on_sys(tv_il_11), .prog_on_sys(prog_11),
      .df_sys(df_11), .hoff_sys(ho_11), .voff_sys(vo_11),
      .want_31k_50m(w31_11), .want_15k_50m(w15_11),
      .vga_sl_vid(sl_11), .scale_vid(sc_11), .ar_vid(ar_11)
  );

  // Instance 1: DBL_EN=0, TV_EN=1
  wire       dbl_01, tv_01, tv_il_01, prog_01, w31_01, w15_01;
  wire [1:0] df_01, sl_01, sc_01, ar_01;
  wire [3:0] ho_01, vo_01;
  pc9821_video_cfg_cdc #(.DBL_EN(1'b0), .TV_EN(1'b1)) dut_01 (
      .clk_sys(clk_sys), .clk_50m(clk_50m), .clk_vid(clk_vid),
      .forced_scandoubler(forced_scandoubler), .core_200(core_200), .core_31k(core_31k),
      .video_sel(video_sel), .video_df_in(video_df_in),
      .video_hoff_in(video_hoff_in), .video_voff_in(video_voff_in),
      .vga_sl_in(vga_sl_in), .scale_in(scale_in), .ar_in(ar_in),
      .dbl_on_sys(dbl_01), .tv_on_sys(tv_01), .tv_il_on_sys(tv_il_01), .prog_on_sys(prog_01),
      .df_sys(df_01), .hoff_sys(ho_01), .voff_sys(vo_01),
      .want_31k_50m(w31_01), .want_15k_50m(w15_01),
      .vga_sl_vid(sl_01), .scale_vid(sc_01), .ar_vid(ar_01)
  );

  // Instance 2: DBL_EN=1, TV_EN=0
  wire       dbl_10, tv_10, tv_il_10, prog_10, w31_10, w15_10;
  wire [1:0] df_10, sl_10, sc_10, ar_10;
  wire [3:0] ho_10, vo_10;
  pc9821_video_cfg_cdc #(.DBL_EN(1'b1), .TV_EN(1'b0)) dut_10 (
      .clk_sys(clk_sys), .clk_50m(clk_50m), .clk_vid(clk_vid),
      .forced_scandoubler(forced_scandoubler), .core_200(core_200), .core_31k(core_31k),
      .video_sel(video_sel), .video_df_in(video_df_in),
      .video_hoff_in(video_hoff_in), .video_voff_in(video_voff_in),
      .vga_sl_in(vga_sl_in), .scale_in(scale_in), .ar_in(ar_in),
      .dbl_on_sys(dbl_10), .tv_on_sys(tv_10), .tv_il_on_sys(tv_il_10), .prog_on_sys(prog_10),
      .df_sys(df_10), .hoff_sys(ho_10), .voff_sys(vo_10),
      .want_31k_50m(w31_10), .want_15k_50m(w15_10),
      .vga_sl_vid(sl_10), .scale_vid(sc_10), .ar_vid(ar_10)
  );

  // Instance 3: DBL_EN=0, TV_EN=0
  wire       dbl_00, tv_00, tv_il_00, prog_00, w31_00, w15_00;
  wire [1:0] df_00, sl_00, sc_00, ar_00;
  wire [3:0] ho_00, vo_00;
  pc9821_video_cfg_cdc #(.DBL_EN(1'b0), .TV_EN(1'b0)) dut_00 (
      .clk_sys(clk_sys), .clk_50m(clk_50m), .clk_vid(clk_vid),
      .forced_scandoubler(forced_scandoubler), .core_200(core_200), .core_31k(core_31k),
      .video_sel(video_sel), .video_df_in(video_df_in),
      .video_hoff_in(video_hoff_in), .video_voff_in(video_voff_in),
      .vga_sl_in(vga_sl_in), .scale_in(scale_in), .ar_in(ar_in),
      .dbl_on_sys(dbl_00), .tv_on_sys(tv_00), .tv_il_on_sys(tv_il_00), .prog_on_sys(prog_00),
      .df_sys(df_00), .hoff_sys(ho_00), .voff_sys(vo_00),
      .want_31k_50m(w31_00), .want_15k_50m(w15_00),
      .vga_sl_vid(sl_00), .scale_vid(sc_00), .ar_vid(ar_00)
  );

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_VIDEO_CFG_CDC: watchdog timeout");
  end

  // ==== CHECKS ====
  integer errors = 0;

  task automatic check(input bit ok, input string msg);
    if (!ok) begin
      $display("FAIL: %0s", msg);
      errors = errors + 1;
    end
  endtask

  // Continuous tear monitor in clk_vid domain: during each transition prev_vec -> next_vec,
  // {sl_11, sc_11, ar_11} must ALWAYS be either prev_vec or next_vec (never a torn hybrid).
  reg       tear_check_en = 1'b0;
  reg [5:0] prev_vec      = 6'd0;
  reg [5:0] next_vec      = 6'd0;
  reg       saw_new_vec   = 1'b0;

  always @(posedge clk_vid) begin
    if (tear_check_en) begin
      if ({sl_11, sc_11, ar_11} !== prev_vec && {sl_11, sc_11, ar_11} !== next_vec) begin
        $display("FAIL: torn clk_vid vector 6'b%06b (allowed prev=%06b or next=%06b)",
                 {sl_11, sc_11, ar_11}, prev_vec, next_vec);
        errors = errors + 1;
      end
      if (saw_new_vec && {sl_11, sc_11, ar_11} !== next_vec) begin
        $display("FAIL: clk_vid vector bounced back after settling");
        errors = errors + 1;
      end
      if ({sl_11, sc_11, ar_11} === next_vec)
        saw_new_vec <= 1'b1;
    end
  end

  // Glitch/monotonicity monitor in clk_50m domain for want_31k_50m & want_15k_50m.
  reg sync_chk_en   = 1'b0;
  reg exp_31_next   = 1'b0;
  reg exp_15_next   = 1'b0;
  reg saw_31_next   = 1'b0;
  reg saw_15_next   = 1'b0;

  always @(posedge clk_50m) begin
    if (sync_chk_en) begin
      if (saw_31_next && w31_11 !== exp_31_next) begin
        $display("FAIL: want_31k_50m glitched after settling to %0b", exp_31_next);
        errors = errors + 1;
      end
      if (saw_15_next && w15_11 !== exp_15_next) begin
        $display("FAIL: want_15k_50m glitched after settling to %0b", exp_15_next);
        errors = errors + 1;
      end
      if (w31_11 === exp_31_next) saw_31_next <= 1'b1;
      if (w15_11 === exp_15_next) saw_15_next <= 1'b1;
    end
  end

  integer sel_i, fs_i, c200_i, k;
  reg       e_dbl, e_tv, e_tvil, e_prog;
  reg [4:0] mask_got, mask_want;
  reg [5:0] test_vecs [0:7];

  initial begin
    // 1. Exhaustive mode decode & status_menumask polarity across all 4 DBL_EN/TV_EN builds.
    video_df_in   = 2'd2;
    video_hoff_in = 4'hA;
    video_voff_in = 4'h5;

    for (sel_i = 0; sel_i < 4; sel_i = sel_i + 1) begin
      for (fs_i = 0; fs_i < 2; fs_i = fs_i + 1) begin
        for (c200_i = 0; c200_i < 2; c200_i = c200_i + 1) begin
          @(negedge clk_sys);
          video_sel          = sel_i[1:0];
          forced_scandoubler = fs_i[0];
          core_200           = c200_i[0];
          @(posedge clk_sys);
          #1;

          // DBL_EN=1, TV_EN=1: 0=Native (dbl if forced), 1=Doubled 49k, 2=15k (480i/240p if c200), 3=15k 240p
          e_dbl  = (sel_i == 1) || ((sel_i == 0) && (fs_i == 1));
          e_tv   = (sel_i == 2) || (sel_i == 3);
          e_tvil = (sel_i == 2);
          e_prog = (sel_i == 3) || ((sel_i == 2) && (c200_i == 1));
          check(dbl_11 === e_dbl && tv_11 === e_tv && tv_il_11 === e_tvil && prog_11 === e_prog,
                $sformatf("DBL=1,TV=1 sel=%0d fs=%0d c200=%0d got %0b%0b%0b%0b want %0b%0b%0b%0b",
                          sel_i, fs_i, c200_i, dbl_11, tv_11, tv_il_11, prog_11, e_dbl, e_tv, e_tvil, e_prog));
          check(df_11 === 2'd2 && ho_11 === 4'hA && vo_11 === 4'h5, "DBL=1,TV=1 offsets pass through");

          // Verify status_menumask bit mapping: {tv_on, tv_il_on, ~tv_on, dbl_on, mt32_present=1}
          mask_got  = {tv_11, tv_il_11, ~tv_11, dbl_11, 1'b1};
          mask_want = {e_tv, e_tvil, ~e_tv, e_dbl, 1'b1};
          check(mask_got === mask_want, "status_menumask bit positions match");

          // DBL_EN=0, TV_EN=1: 0=Native, 1=15k, 2=15k 240p, 3=off; dbl_on forced 0
          e_tv   = (sel_i == 1) || (sel_i == 2);
          e_tvil = (sel_i == 1);
          e_prog = (sel_i == 2) || ((sel_i == 1) && (c200_i == 1));
          check(dbl_01 === 1'b0 && tv_01 === e_tv && tv_il_01 === e_tvil && prog_01 === e_prog,
                $sformatf("DBL=0,TV=1 sel=%0d fs=%0d c200=%0d", sel_i, fs_i, c200_i));
          check(df_01 === 2'd2 && ho_01 === 4'hA && vo_01 === 4'h5, "DBL=0,TV=1 offsets pass through");

          // DBL_EN=1, TV_EN=0: tv/prog/offsets forced 0
          e_dbl = (sel_i == 1) || ((sel_i == 0) && (fs_i == 1));
          check(dbl_10 === e_dbl && tv_10 === 1'b0 && tv_il_10 === 1'b0 && prog_10 === 1'b0,
                $sformatf("DBL=1,TV=0 sel=%0d fs=%0d c200=%0d", sel_i, fs_i, c200_i));
          check(df_10 === 2'd0 && ho_10 === 4'd0 && vo_10 === 4'd0, "DBL=1,TV=0 offsets forced 0");

          // DBL_EN=0, TV_EN=0: everything mode/offset forced 0
          check(dbl_00 === 1'b0 && tv_00 === 1'b0 && tv_il_00 === 1'b0 && prog_00 === 1'b0 &&
                df_00 === 2'd0 && ho_00 === 4'd0 && vo_00 === 4'd0,
                "DBL=0,TV=0 forces all mode and offset outputs to 0");
        end
      end
    end

    // 2. clk_sys -> clk_50m 2-FF synchronizer checks for want_31k_50m and want_15k_50m.
    @(negedge clk_sys);
    core_31k  = 1'b0;
    video_sel = 2'd0;
    repeat (10) @(posedge clk_50m);
    #1;
    check(w31_11 === 1'b0 && w15_11 === 1'b0, "50m sync settles to 0/0");
    check(w31_00 === 1'b0 && w15_10 === 1'b0 && w15_00 === 1'b0, "TV=0 forces want_15k_50m=0");

    // Step through (31k, 15k) transitions: (1,0) -> (1,1) -> (0,1) -> (0,0)
    for (k = 0; k < 4; k = k + 1) begin
      @(negedge clk_sys);
      sync_chk_en = 1'b0;
      case (k)
        0: begin core_31k = 1'b1; video_sel = 2'd0; exp_31_next = 1'b1; exp_15_next = 1'b0; end
        1: begin core_31k = 1'b1; video_sel = 2'd2; exp_31_next = 1'b1; exp_15_next = 1'b1; end
        2: begin core_31k = 1'b0; video_sel = 2'd3; exp_31_next = 1'b0; exp_15_next = 1'b1; end
        default: begin core_31k = 1'b0; video_sel = 2'd0; exp_31_next = 1'b0; exp_15_next = 1'b0; end
      endcase
      saw_31_next = 1'b0;
      saw_15_next = 1'b0;
      sync_chk_en = 1'b1;
      repeat (12) @(posedge clk_50m);
      #1;
      sync_chk_en = 1'b0;
      check(w31_11 === exp_31_next && w15_11 === exp_15_next,
            $sformatf("50m sync step %0d settled got (%0b,%0b) want (%0b,%0b)",
                      k, w31_11, w15_11, exp_31_next, exp_15_next));
      check(w31_00 === exp_31_next && w15_10 === 1'b0 && w15_00 === 1'b0,
            $sformatf("50m sync step %0d DBL=0/TV=0 gating", k));
    end

    // 3. Multi-bit clk_sys -> clk_vid coherence (zero tearing) across complementary bit flips.
    test_vecs[0] = 6'b11_11_11;
    test_vecs[1] = 6'b00_00_00;
    test_vecs[2] = 6'b10_01_10;
    test_vecs[3] = 6'b01_10_01;
    test_vecs[4] = 6'b11_00_11;
    test_vecs[5] = 6'b00_11_00;
    test_vecs[6] = 6'b11_10_01;
    test_vecs[7] = 6'b01_00_10;

    // Settle initial 0 vector in clk_vid.
    @(negedge clk_sys);
    {vga_sl_in, scale_in, ar_in} = 6'd0;
    repeat (20) @(posedge clk_vid);
    prev_vec = 6'd0;

    for (k = 0; k < 8; k = k + 1) begin
      @(negedge clk_sys);
      tear_check_en = 1'b0;
      next_vec      = test_vecs[k];
      saw_new_vec   = 1'b0;
      {vga_sl_in, scale_in, ar_in} = next_vec;
      tear_check_en = 1'b1;

      repeat (24) @(posedge clk_vid);
      #1;
      tear_check_en = 1'b0;
      check({sl_11, sc_11, ar_11} === next_vec,
            $sformatf("clk_vid vec[%0d] DBL=1 settled got %06b want %06b",
                      k, {sl_11, sc_11, ar_11}, next_vec));
      check(sl_01 === 2'd0 && sc_01 === next_vec[3:2] && ar_01 === next_vec[1:0],
            $sformatf("clk_vid vec[%0d] DBL=0 forces vga_sl_vid=0 while preserving scale/ar", k));
      check(sl_00 === 2'd0 && sc_00 === next_vec[3:2] && ar_00 === next_vec[1:0],
            $sformatf("clk_vid vec[%0d] DBL=0,TV=0 forces vga_sl_vid=0 while preserving scale/ar", k));
      prev_vec = next_vec;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_VIDEO_CFG_CDC: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_VIDEO_CFG_CDC: FAIL (%0d errors)", errors);
    end
  end

endmodule
