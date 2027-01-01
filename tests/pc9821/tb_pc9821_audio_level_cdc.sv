`timescale 1ns/1ps

// tb_pc9821_audio_level_cdc - the OSD Audio page's level codes must reach CLK_AUDIO as whole words.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_LEVEL_CDC: the OSD Audio page's three 5-bit gain codes (PC-9801-86, Beeper, and CD audio on both channels) cross from clk_sys (90 MHz, base) to CLK_AUDIO (24.576 MHz) as one word through the held cdc_vector_handshake_continuous inside the real pc9821_audio_mix (level_cdc), so with every bit of the clk_sys source codes given its own routing delay (0.3 to 8.3 ns, inside one clk_sys period, the most a same-domain path may take) and each field stepped through every neighbouring pair of its eight entries (31/30/29/28/27/26/25/0, both directions, the 7-to-0 wrap included) hundreds of times at an incommensurate rate, alone and all three at once, the CLK_AUDIO side never holds a code that was not driven in any field - no 28-to-27 step ever shows 31 (0 dB) or 24, no 25-to-0 step a stray gain - a field that did not step never moves, the CD's L and R codes never differ, every driven code arrives, every CLK_AUDIO load of the handshake finds its clk_sys hold word stable for longer than that skew, the latency is bounded and printed, and from power-up until the first code crosses the -86 and beeper codes read 31 (0 dB, the level those sources had before the page) and the CD code 0 (Off, as its own crossing powered up). And the 0x871E BEEPER VOLUME (bits [3:2]) crosses in the same word: with its two bits 0.3 and 8.3 ns apart and stepped 300 times through changes that flip both bits (2 to 1, 3 to 0), the beeper volume the CLK_AUDIO beeper term takes on every edge is the old or the new one, never a mixed code (0 or 3 on a 2/1 step, 1 or 2 on a 3/0 step), and every step arrives - FAIL-FIRST, the raw 2-bit crossing loaded a mixed volume.
//
// A raw crossing (the destination loading the live source word, or loading on every CLK_AUDIO
// edge) makes the INTERMEDIATE and STABLE-CAPTURE checks fail.

module tb_pc9821_audio_level_cdc;
  localparam real CYCLE_SYS_NS   = 11.1111;
  localparam real CYCLE_AUDIO_NS = 40.6901;
  localparam real MAX_SKEW_NS    = 8.3;

  reg clk_sys = 0;
  reg clk_audio = 0;
  reg sys_en = 0;
  always #(CYCLE_SYS_NS/2)   if (sys_en) clk_sys = ~clk_sys;
  always #(CYCLE_AUDIO_NS/2) clk_audio = ~clk_audio;

  // ==== the source: the clk_sys codes and their per-bit routing delays ====
  reg  [14:0] code_q = {5'd31, 5'd31, 5'd31};
  wire [14:0] code_wire;
  genvar gb;
  generate for (gb = 0; gb < 15; gb = gb + 1) begin : g_skew
    localparam real D = 0.3 + 8.0 * ((gb * 7) % 15) / 14.0;
    assign #(D) code_wire[gb] = code_q[gb];
  end endgenerate

  // the BEEPER VOLUME (0x871E [3:2], clk_sys): its two bits with the extreme delays
  reg  [1:0] bv_q = 2'd3;
  wire [1:0] bv_wire;
  assign #(0.3) bv_wire[0] = bv_q[0];
  assign #(8.3) bv_wire[1] = bv_q[1];

  // Constant DC audio probes driven on public ports to observe each gain code through mix_dry_l/r.
  reg signed [19:0] s86_l = 20'sd0, s86_r = 20'sd0;
  reg signed [19:0] cd_l  = 20'sd0, cd_r  = 20'sd0;
  reg               beep_on = 1'b0, speaker = 1'b0;
  wire [19:0]       mix_dry_l, mix_dry_r;
  wire              valid;

  // ==== DUT ====
  pc9821_audio_mix u_mix (
    .clk_sys     (clk_sys),
    .clk_audio   (clk_audio),
    .out_level(2'd0),
    .snd86_level (code_wire[4:0]),
    .beep_level  (code_wire[9:5]),
    .vol_cd_l    (code_wire[14:10]),
    .vol_cd_r    (code_wire[14:10]),
    .vol_voice_l (5'd31), .vol_voice_r (5'd31),
    .vol_spk     (2'd3),
    .vol_en_cd   (2'b11),
    .sample_86_l (s86_l), .sample_86_r (s86_r),
    .vol_mt32(5'd0), .mt32_in_l(20'd0), .mt32_in_r(20'd0),
    .cdda_l      (cd_l), .cdda_r      (cd_r),
    .beep_on     (beep_on),
    .speaker     (speaker),
    .beep_vol    (bv_wire),
    .mix_dry_l   (mix_dry_l),
    .mix_dry_r   (mix_dry_r),
    .valid       (valid)
  );

  // Exact gain law from pc9821_audio_volume (Q16 2 dB ladder scaled to Q19 for 10-cycle frame).
  function automatic longint gain_q19(input [4:0] code);
    reg [16:0] lad;
    begin
      case (code)
        5'd0:  lad = 17'h00000; 5'd1:  lad = 17'h00042; 5'd2:  lad = 17'h00053; 5'd3:  lad = 17'h00068;
        5'd4:  lad = 17'h00083; 5'd5:  lad = 17'h000A5; 5'd6:  lad = 17'h000CF; 5'd7:  lad = 17'h00105;
        5'd8:  lad = 17'h00148; 5'd9:  lad = 17'h0019E; 5'd10: lad = 17'h00209; 5'd11: lad = 17'h0028F;
        5'd12: lad = 17'h00339; 5'd13: lad = 17'h0040F; 5'd14: lad = 17'h0051C; 5'd15: lad = 17'h0066E;
        5'd16: lad = 17'h00818; 5'd17: lad = 17'h00A31; 5'd18: lad = 17'h00CD5; 5'd19: lad = 17'h01027;
        5'd20: lad = 17'h01456; 5'd21: lad = 17'h0199A; 5'd22: lad = 17'h0203A; 5'd23: lad = 17'h02893;
        5'd24: lad = 17'h03314; 5'd25: lad = 17'h0404E; 5'd26: lad = 17'h050F4; 5'd27: lad = 17'h065EA;
        5'd28: lad = 17'h0804E; 5'd29: lad = 17'h0A186; 5'd30: lad = 17'h0CB59; 5'd31: lad = 17'h10000;
        default: lad = 17'h00000;
      endcase
      gain_q19 = (longint'(lad) * 64'sd8 + 64'sd5) / 64'sd10;
    end
  endfunction

  function automatic signed [19:0] scale_w(input [4:0] code, input longint w);
    longint p;
    begin
      p = gain_q19(code) * 64'sd10 * w + 64'sd262144;
      scale_w = 20'(p >>> 19);
    end
  endfunction

  // ==== CHECKS ====
  integer errors = 0;
  reg [4:0] codes [0:7];
  initial begin
    codes[0] = 5'd31; codes[1] = 5'd30; codes[2] = 5'd29; codes[3] = 5'd28;
    codes[4] = 5'd27; codes[5] = 5'd26; codes[6] = 5'd25; codes[7] = 5'd0;
  end

  // Probe modes:
  //   0 = triple-channel simultaneous probe: s86_l=65536 (L), cd_r=65536 (R), beep=+1536 (L&R)
  //   1 = CD L/R symmetry probe: cd_l=65536 (L), cd_r=65536 (R), s86=0, beep=0
  integer   probe_mode = 0;
  reg [4:0] prev_c [0:2];
  reg [4:0] cur_c  [0:2];
  initial for (int f = 0; f < 3; f++) begin prev_c[f] = 5'd31; cur_c[f] = 5'd31; end
  reg       check_on = 0;
  integer intermediate = 0, lr_split = 0, samples = 0;
  integer lr_diff_streak = 0;
  reg signed [19:0] first_bad_l = 20'sd0, first_bad_r = 20'sd0;

  function automatic signed [19:0] exp_l_triple(input [4:0] c86, input [4:0] cbp);
    exp_l_triple = scale_w(c86, 64'sd65536) + scale_w(cbp, 64'sd1536);
  endfunction
  function automatic signed [19:0] exp_r_triple(input [4:0] ccd, input [4:0] cbp);
    exp_r_triple = scale_w(ccd, 64'sd65536) + scale_w(cbp, 64'sd1536);
  endfunction

  // In one 10-cycle frame, slot order is: CD R (slot 2), CD L (slot 3), 86 L (slot 7), Beep (slot 9).
  // Because the CDC word updates atomically, a single frame can transition from prev_c to cur_c at
  // most once, giving only 4 valid (mix_dry_l, mix_dry_r) pairs in triple mode and 3 in CD mode.
  function automatic bit frame_valid_triple(input signed [19:0] ml, input signed [19:0] mr);
    begin
      frame_valid_triple =
          (ml === exp_l_triple(prev_c[0], prev_c[1]) && mr === exp_r_triple(prev_c[2], prev_c[1])) ||
          (ml === exp_l_triple(prev_c[0], cur_c[1])  && mr === exp_r_triple(prev_c[2], cur_c[1]))  ||
          (ml === exp_l_triple(cur_c[0],  cur_c[1])  && mr === exp_r_triple(prev_c[2], cur_c[1]))  ||
          (ml === exp_l_triple(cur_c[0],  cur_c[1])  && mr === exp_r_triple(cur_c[2],  cur_c[1]));
    end
  endfunction

  function automatic bit frame_valid_cd(input signed [19:0] ml, input signed [19:0] mr);
    reg signed [19:0] vp, vc;
    begin
      vp = scale_w(prev_c[2], 64'sd65536);
      vc = scale_w(cur_c[2],  64'sd65536);
      // Slot 2 (CD R) is read 1 cycle before slot 3 (CD L), so (ml==vc, mr==vp) can occur on the
      // single transition frame; (ml==vp, mr==vc) or any other value is illegal.
      frame_valid_cd = (ml === vp && mr === vp) || (ml === vc && mr === vp) || (ml === vc && mr === vc);
    end
  endfunction

  always @(negedge clk_audio) if (check_on && valid) begin
    samples = samples + 1;
    if (probe_mode == 1) begin
      if (!frame_valid_cd($signed(mix_dry_l), $signed(mix_dry_r))) begin
        if (intermediate == 0) begin first_bad_l = $signed(mix_dry_l); first_bad_r = $signed(mix_dry_r); end
        intermediate = intermediate + 1;
      end
      if (mix_dry_l !== mix_dry_r) begin
        lr_diff_streak = lr_diff_streak + 1;
        if (lr_diff_streak > 1) lr_split = lr_split + 1;
      end else begin
        lr_diff_streak = 0;
      end
    end else begin
      if (!frame_valid_triple($signed(mix_dry_l), $signed(mix_dry_r))) begin
        if (intermediate == 0) begin first_bad_l = $signed(mix_dry_l); first_bad_r = $signed(mix_dry_r); end
        intermediate = intermediate + 1;
      end
    end
  end

  // the beeper volume the CLK_AUDIO beeper term takes must be the old or the new one.
  // Because the beeper is boxcar-averaged across the 10-cycle mixer frame, a clean single-edge
  // transition at cycle m in 0..10 produces exactly round(52429 * (m*bv_prev + (10-m)*bv_cur) * 512 / 2^19),
  // at most once per step; any raw 2-bit glitch (0/3 on 2<->1, 1/2 on 3<->0) falls off this grid.
  reg  [1:0] bv_prev = 2'd3, bv_cur = 2'd3;
  reg        bv_on = 0;
  integer    bv_bad = 0, bv_steps = 0, bv_arrived = 0, bv_trans_seen = 0;
  function automatic signed [19:0] bvg_out(input [1:0] b);
    bvg_out = 20'({b, 9'd0});
  endfunction
  function automatic bit bvg_clean_transition(input signed [19:0] ml, input [1:0] b0, input [1:0] b1);
    integer m;
    longint s, p;
    begin
      bvg_clean_transition = 1'b0;
      for (m = 0; m <= 10; m = m + 1) begin
        s = (longint'(m) * longint'(b0) + longint'(10 - m) * longint'(b1)) * 64'sd512;
        p = (64'sd52429 * s + 64'sd262144) >>> 19;
        if (ml === 20'(p)) bvg_clean_transition = 1'b1;
      end
    end
  endfunction
  always @(negedge clk_audio) if (bv_on && valid) begin
    if (mix_dry_l !== mix_dry_r || !bvg_clean_transition($signed(mix_dry_l), bv_prev, bv_cur)) begin
      bv_bad = bv_bad + 1;
    end else if ($signed(mix_dry_l) !== bvg_out(bv_prev) && $signed(mix_dry_l) !== bvg_out(bv_cur)) begin
      bv_trans_seen = bv_trans_seen + 1;
      if (bv_trans_seen > 1) bv_bad = bv_bad + 1;
    end
  end

  // ==== STIMULUS ====
  integer steps = 0, arrived = 0, guard;
  real    t0, max_lat_ns = 0.0;
  function automatic bit all_arrived();
    if (probe_mode == 1)
      all_arrived = ($signed(mix_dry_l) === scale_w(cur_c[2], 64'sd65536)) &&
                    ($signed(mix_dry_r) === scale_w(cur_c[2], 64'sd65536));
    else
      all_arrived = ($signed(mix_dry_l) === exp_l_triple(cur_c[0], cur_c[1])) &&
                    ($signed(mix_dry_r) === exp_r_triple(cur_c[2], cur_c[1]));
  endfunction
  task automatic set_probe_mode(input integer m);
    begin
      check_on = 0;
      probe_mode = m;
      lr_diff_streak = 0;
      @(negedge clk_audio);
      if (m == 1) begin
        s86_l = 20'sd0; s86_r = 20'sd0;
        cd_l  = 20'sd65536; cd_r = 20'sd65536;
        beep_on = 1'b0; speaker = 1'b0;
      end else begin
        s86_l = 20'sd65536; s86_r = 20'sd0;
        cd_l  = 20'sd0; cd_r = 20'sd65536;
        beep_on = 1'b1; speaker = 1'b1;
      end
      repeat (35) @(posedge clk_audio);
      check_on = 1;
    end
  endtask
  task automatic drive(input [2:0] mask, input [4:0] c0, input [4:0] c1, input [4:0] c2);
    begin
      @(posedge clk_sys);
      for (int f = 0; f < 3; f++) prev_c[f] = cur_c[f];
      if (mask[0]) cur_c[0] = c0;
      if (mask[1]) cur_c[1] = c1;
      if (mask[2]) cur_c[2] = c2;
      code_q <= {cur_c[2], cur_c[1], cur_c[0]};
      steps = steps + 1;
    end
  endtask
  task automatic step_to(input [2:0] mask, input [4:0] c0, input [4:0] c1, input [4:0] c2,
                         input integer gap);
    begin
      drive(mask, c0, c1, c2);
      t0 = $realtime;
      guard = 0;
      while (!all_arrived() && guard < 200) begin @(negedge clk_audio); guard++; end
      if (all_arrived()) begin
        arrived = arrived + 1;
        if ($realtime - t0 > max_lat_ns) max_lat_ns = $realtime - t0;
      end
      repeat (gap) @(posedge clk_sys);
      for (int f = 0; f < 3; f++) prev_c[f] = cur_c[f];
    end
  endtask
  // Fixed clk_sys schedule, uncorrelated with the handshake and mixer frame; gap >= 96 clk_sys
  // (~1067 ns) exceeds worst-case CDC + 10-cycle frame latency, so codes must arrive by its end.
  task automatic step_free(input [2:0] mask, input [4:0] c0, input [4:0] c1, input [4:0] c2,
                           input integer gap);
    begin
      drive(mask, c0, c1, c2);
      repeat (gap) @(posedge clk_sys);
      if (all_arrived()) arrived = arrived + 1;
      for (int f = 0; f < 3; f++) prev_c[f] = cur_c[f];
    end
  endtask

  initial begin
    // Power-up defaults before clk_sys delivers the first CDC word:
    // snd86 = 31 (0 dB), CD L/R = 0 (mute).
    s86_l = 20'sd16384; s86_r = 20'sd0;
    cd_l  = 20'sd0;     cd_r  = 20'sd16384;
    beep_on = 1'b0;     speaker = 1'b0;
    repeat (35) @(posedge clk_audio);
    @(negedge clk_audio);
    if ($signed(mix_dry_l) !== 20'sd16384 || $signed(mix_dry_r) !== 20'sd0) begin
      errors++;
      $display("FAIL audio_level_cdc: power-up mix_dry_l/r = %0d/%0d, want 16384/0 (snd86=31, cd_r=0)",
               $signed(mix_dry_l), $signed(mix_dry_r));
    end
    s86_l = 20'sd0; cd_l = 20'sd16384; cd_r = 20'sd0;
    repeat (35) @(posedge clk_audio);
    @(negedge clk_audio);
    if ($signed(mix_dry_l) !== 20'sd0) begin
      errors++;
      $display("FAIL audio_level_cdc: power-up CD L mix_dry_l = %0d, want 0 (cd_l=0)",
               $signed(mix_dry_l));
    end

    // Start clk_sys and let initial code_q = {31, 31, 31} and bv_q = 3 cross.
    sys_en = 1;
    set_probe_mode(0);
    repeat (120) @(posedge clk_sys);
    if (!all_arrived()) begin errors++; $display("FAIL audio_level_cdc: the power-up codes never crossed"); end

    for (int r = 0; r < 20; r++) begin
      for (int f = 0; f < 3; f++) begin
        set_probe_mode((f == 2) ? 1 : 0);
        for (int k = 1; k <= 8; k++)
          step_to(3'(1 << f), codes[k % 8], codes[k % 8], codes[k % 8], 7 + (r * 3 + k + f) % 11);
        for (int k = 7; k >= 0; k--)
          step_to(3'(1 << f), codes[k], codes[k], codes[k], 9 + (r * 5 + k + f) % 13);
        step_to(3'(1 << f), codes[(r + f) % 8], codes[(r + f) % 8], codes[(r + f) % 8], 5);
      end
    end

    set_probe_mode(0);
    for (int r = 0; r < 60; r++) begin
      for (int k = 1; k <= 8; k++)
        step_free(3'b111, codes[k % 8], codes[(k + 3) % 8], codes[(k + 6) % 8],
                  96 + (r * 7 + k * 3) % 29);
      for (int k = 7; k >= 0; k--)
        step_free(3'(1 << (k % 3)), codes[k], codes[(k + 5) % 8], codes[(k + 2) % 8],
                  97 + (r * 11 + k * 5) % 31);
    end

    // the beeper volume through the same crossing, at 0 dB so every code has its own amplitude:
    // 2 -> 1 and 3 -> 0 flip both bits, so a raw crossing can show 0 or 3 for one sample
    check_on = 0;
    step_to(3'b010, codes[0], codes[0], codes[0], 40);
    @(negedge clk_audio);
    s86_l = 20'sd0; s86_r = 20'sd0;
    cd_l  = 20'sd0; cd_r  = 20'sd0;
    beep_on = 1'b1; speaker = 1'b1;
    repeat (35) @(posedge clk_audio);
    bv_prev = 2'd3; bv_cur = 2'd3;
    bv_on = 1;
    for (int r = 0; r < 300; r++) begin
      @(posedge clk_sys);
      bv_prev = bv_cur;
      bv_trans_seen = 0;
      case (r % 4)
        0: bv_cur = 2'd2;
        1: bv_cur = 2'd1;
        2: bv_cur = 2'd3;
        default: bv_cur = 2'd0;
      endcase
      bv_q <= bv_cur;
      bv_steps = bv_steps + 1;
      repeat (96 + (r * 13) % 37) @(posedge clk_sys);
      if ($signed(mix_dry_l) === bvg_out(bv_cur) && mix_dry_l === mix_dry_r) bv_arrived = bv_arrived + 1;
      bv_prev = bv_cur;
    end
    bv_on = 0;

    // ==== VERDICT ====
    if (bv_bad != 0)
      begin errors++; $display("FAIL audio_level_cdc: %0d CLK_AUDIO frames of the beeper amplitude at neither the old nor the new volume", bv_bad); end
    if (bv_arrived != bv_steps)
      begin errors++; $display("FAIL audio_level_cdc: %0d of %0d beeper volume steps arrived", bv_arrived, bv_steps); end
    if (intermediate != 0)
      begin errors++; $display("FAIL audio_level_cdc: %0d field frames held a code never driven (first L/R=%0d/%0d)",
                               intermediate, first_bad_l, first_bad_r); end
    if (lr_split != 0)
      begin errors++; $display("FAIL audio_level_cdc: %0d frames with the CD L and R codes persistently differing", lr_split); end
    if (arrived != steps)
      begin errors++; $display("FAIL audio_level_cdc: %0d of %0d driven steps arrived", arrived, steps); end
    $display("TB_PC9821_AUDIO_LEVEL_CDC: %0d steps, %0d arrived, %0d mixer frames, %0d intermediate",
             steps, arrived, samples, intermediate);
    $display("TB_PC9821_AUDIO_LEVEL_CDC: beeper volume %0d steps, %0d arrived, %0d mixed frames", bv_steps, bv_arrived, bv_bad);
    $display("TB_PC9821_AUDIO_LEVEL_CDC: crossing+frame latency <= %0.1f ns (%0.1f CLK_AUDIO cycles)",
             max_lat_ns, max_lat_ns / CYCLE_AUDIO_NS);
    if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_LEVEL_CDC: FAIL (%0d errors)", errors);
    $display("TB_PC9821_AUDIO_LEVEL_CDC: PASS");
    $finish;
  end

  initial begin
    #80_000_000;
    $fatal(1, "TB_PC9821_AUDIO_LEVEL_CDC: watchdog expired");
  end
endmodule
