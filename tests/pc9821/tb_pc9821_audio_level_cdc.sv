`timescale 1ns/1ps

// tb_pc9821_audio_level_cdc - the OSD Audio page's level codes must reach CLK_AUDIO as whole words.
//
// ==== WHAT THIS PROVES ====
// TB_PC9821_AUDIO_LEVEL_CDC: the OSD Audio page's three 5-bit gain codes (PC-9801-86, Beeper, and CD audio on both channels) cross from clk_sys (90 MHz, base) to CLK_AUDIO (24.576 MHz) as one word through the held cdc_vector_handshake_continuous inside the real pc9821_audio_mix (level_cdc), so with every bit of the clk_sys source codes given its own routing delay (0.3 to 8.3 ns, inside one clk_sys period, the most a same-domain path may take) and each field stepped through every neighbouring pair of its eight entries (31/30/29/28/27/26/25/0, both directions, the 7-to-0 wrap included) hundreds of times at an incommensurate rate, alone and all three at once, the CLK_AUDIO side never holds a code that was not driven in any field - no 28-to-27 step ever shows 31 (0 dB) or 24, no 25-to-0 step a stray gain - a field that did not step never moves, the CD's L and R codes never differ, every driven code arrives, every CLK_AUDIO load of the handshake finds its clk_sys hold word stable for longer than that skew, the latency is bounded and printed, and from power-up until the first code crosses the -86 and beeper codes read 31 (0 dB, the level those sources had before the page) and the CD code 0 (Off, as its own crossing powered up). And the 0x871E BEEPER VOLUME (bits [3:2]) crosses in the same word: with its two bits 0.3 and 8.3 ns apart and stepped 300 times through changes that flip both bits (2 to 1, 3 to 0), the beeper amplitude every CLK_AUDIO edge loads is the old or the new volume's, never 0 or 3 times the step, and every step arrives - FAIL-FIRST, the raw 2-bit crossing loaded a mixed volume.
//
// that is the skew real routing has, and it is legal inside clk_sys (STA guarantees each bit
// settles within one clk_sys period, so every clk_sys capture is clean). Only a capture by the
// OTHER clock can see the mix. The handshake captures the word on clk_sys and holds it stable
// for the destination's whole capture window (data_hold_clk_in, loaded only while the 1-bit
//
// a raw crossing (the destination loading the live source word, or loading on every CLK_AUDIO
// edge) make the INTERMEDIATE and STABLE-CAPTURE checks fail.

module tb_pc9821_audio_level_cdc;
  localparam real CYCLE_SYS_NS   = 11.1111;
  localparam real CYCLE_AUDIO_NS = 40.6901;
  localparam real MAX_SKEW_NS    = 8.3;

  reg clk_sys = 0;
  reg clk_audio = 0;
  always #(CYCLE_SYS_NS/2)   clk_sys   = ~clk_sys;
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
  reg  [1:0] bv_q = 2'd0;
  wire [1:0] bv_wire;
  assign #(0.3) bv_wire[0] = bv_q[0];
  assign #(8.3) bv_wire[1] = bv_q[1];

  // ==== DUT ====
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_audio_mix u_mix (
    .clk_sys     (clk_sys),
    .clk_audio   (clk_audio),
    .snd86_level (code_wire[4:0]),
    .beep_level  (code_wire[9:5]),
    .vol_cd_l    (code_wire[14:10]),
    .vol_cd_r    (code_wire[14:10]),
    .vol_master_l(5'd31), .vol_master_r(5'd31),
    .vol_voice_l (5'd31), .vol_voice_r (5'd31),
    .vol_midi_l  (5'd0),  .vol_midi_r  (5'd0),
    .vol_spk     (2'd3),
    .vol_en_cd   (2'b11),
    .sample_86_l (20'd0), .sample_86_r (20'd0),
    .vol_mt32(5'd0), .mt32_in_l(16'd0), .mt32_in_r(16'd0), .cdda_l      (16'd0), .cdda_r      (16'd0),
    .speaker     (1'b0),
    .beep_vol    (bv_wire),
    .mix_dry_l   (),
    .mix_dry_r   (),
    .valid       ()
  );
  /* verilator lint_on PINCONNECTEMPTY */
  wire [4:0] a86  = u_mix.snd86_level_a;
  wire [4:0] abp  = u_mix.beep_level_a;
  wire [4:0] acdl = u_mix.vol_cd_l_a;
  wire [4:0] acdr = u_mix.vol_cd_r_a;
  function automatic [4:0] dest(input integer f);
    dest = (f == 0) ? a86 : (f == 1) ? abp : acdl;
  endfunction

  // ==== CHECKS ====
  integer errors = 0;
  reg [4:0] codes [0:7];
  initial begin
    codes[0] = 5'd31; codes[1] = 5'd30; codes[2] = 5'd29; codes[3] = 5'd28;
    codes[4] = 5'd27; codes[5] = 5'd26; codes[6] = 5'd25; codes[7] = 5'd0;
  end

  reg [4:0] prev_c [0:2];
  reg [4:0] cur_c  [0:2];
  initial for (int f = 0; f < 3; f++) begin prev_c[f] = 5'd31; cur_c[f] = 5'd31; end
  reg       check_on = 0;
  integer intermediate = 0, lr_split = 0, samples = 0;
  reg [4:0] first_bad = 5'd0;
  always @(negedge clk_audio) if (check_on) begin
    samples = samples + 1;
    if (acdl !== acdr) lr_split = lr_split + 1;
    for (int f = 0; f < 3; f++)
      if (dest(f) !== prev_c[f] && dest(f) !== cur_c[f]) begin
        if (intermediate == 0) first_bad = dest(f);
        intermediate = intermediate + 1;
      end
  end

  realtime hc0 = 0.0, hc1 = 0.0;
  reg [26:0] hold_prev = 27'd0;
  always @(negedge clk_sys) begin
    if (u_mix.level_cdc.data_hold_clk_in !== hold_prev) begin
      hc1 = hc0; hc0 = $realtime - CYCLE_SYS_NS / 2;
    end
    hold_prev = u_mix.level_cdc.data_hold_clk_in;
  end
  integer  unstable_capture = 0;
  realtime min_age = 1.0e9;
  reg [26:0] out_prev = 27'd0;
  always @(posedge clk_audio) begin
    automatic realtime p = $realtime;
    automatic realtime age;
    #6;
    if (check_on && u_mix.level_audio !== out_prev) begin
      age = p - ((hc0 <= p) ? hc0 : hc1);
      if (age < min_age) min_age = age;
      if (age <= MAX_SKEW_NS) unstable_capture = unstable_capture + 1;
    end
    out_prev = u_mix.level_audio;
  end

  // the beeper amplitude the CLK_AUDIO speaker stage loads must be the old or the new volume's
  reg  [1:0] bv_prev = 2'd0, bv_cur = 2'd0;
  reg        bv_on = 0;
  integer    bv_bad = 0, bv_steps = 0, bv_arrived = 0;
  function automatic [17:0] bvg(input [1:0] b);
    bvg = (b[0] ? {1'b0, u_mix.beep_gain} : 18'd0) + (b[1] ? {u_mix.beep_gain, 1'b0} : 18'd0);
  endfunction
  always @(posedge clk_audio) if (bv_on)
    if (u_mix.beep_vg !== bvg(bv_prev) && u_mix.beep_vg !== bvg(bv_cur)) bv_bad = bv_bad + 1;

  // ==== STIMULUS ====
  integer steps = 0, arrived = 0, guard;
  real    t0, max_lat_ns = 0.0;
  function automatic bit all_arrived();
    all_arrived = (a86 === cur_c[0]) && (abp === cur_c[1]) && (acdl === cur_c[2]);
  endfunction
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
      while (!all_arrived() && guard < 200) begin @(posedge clk_audio); guard++; end
      if (all_arrived()) begin
        arrived = arrived + 1;
        if ($realtime - t0 > max_lat_ns) max_lat_ns = $realtime - t0;
      end
      repeat (gap) @(posedge clk_sys);
      for (int f = 0; f < 3; f++) prev_c[f] = cur_c[f];
    end
  endtask
  // The same on a fixed clk_sys schedule, NOT started from the previous arrival, so its phase
  // against the handshake's own loop is uncorrelated. The gap (>= 32 clk_sys = 356 ns) is longer
  // than the crossing's measured latency, so the codes must have arrived by its end.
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
    #1;
    if (a86 !== 5'd31 || abp !== 5'd31 || acdl !== 5'd0 || acdr !== 5'd0) begin
      errors++;
      $display("FAIL audio_level_cdc: power-up codes 86/beep/cd = %0d/%0d/%0d, want 31/31/0",
               a86, abp, acdl);
    end
    repeat (64) @(posedge clk_sys);
    if (!all_arrived()) begin errors++; $display("FAIL audio_level_cdc: the power-up codes never crossed"); end
    check_on = 1;
    for (int r = 0; r < 20; r++) begin
      for (int f = 0; f < 3; f++) begin
        for (int k = 1; k <= 8; k++)
          step_to(3'(1 << f), codes[k % 8], codes[k % 8], codes[k % 8], 7 + (r * 3 + k + f) % 11);
        for (int k = 7; k >= 0; k--)
          step_to(3'(1 << f), codes[k], codes[k], codes[k], 9 + (r * 5 + k + f) % 13);
        step_to(3'(1 << f), codes[(r + f) % 8], codes[(r + f) % 8], codes[(r + f) % 8], 5);
      end
    end
    for (int r = 0; r < 60; r++) begin
      for (int k = 1; k <= 8; k++)
        step_free(3'b111, codes[k % 8], codes[(k + 3) % 8], codes[(k + 6) % 8],
                  32 + (r * 7 + k * 3) % 29);
      for (int k = 7; k >= 0; k--)
        step_free(3'(1 << (k % 3)), codes[k], codes[(k + 5) % 8], codes[(k + 2) % 8],
                  33 + (r * 11 + k * 5) % 31);
    end

    // the beeper volume through the same crossing, at 0 dB so every code has its own amplitude:
    // 2 -> 1 and 3 -> 0 flip both bits, so a raw crossing can show 0 or 3 for one sample
    step_to(3'b010, codes[0], codes[0], codes[0], 40);
    bv_on = 1;
    for (int r = 0; r < 300; r++) begin
      @(posedge clk_sys);
      bv_prev = bv_cur;
      case (r % 4)
        0: bv_cur = 2'd2;
        1: bv_cur = 2'd1;
        2: bv_cur = 2'd3;
        default: bv_cur = 2'd0;
      endcase
      bv_q <= bv_cur;
      bv_steps = bv_steps + 1;
      repeat (32 + (r * 13) % 37) @(posedge clk_sys);
      if (u_mix.beep_vg === bvg(bv_cur)) bv_arrived = bv_arrived + 1;
      bv_prev = bv_cur;
    end
    bv_on = 0;

    // ==== VERDICT ====
    if (bv_bad != 0)
      begin errors++; $display("FAIL audio_level_cdc: %0d CLK_AUDIO samples of the beeper amplitude at neither the old nor the new volume", bv_bad); end
    if (bv_arrived != bv_steps)
      begin errors++; $display("FAIL audio_level_cdc: %0d of %0d beeper volume steps arrived", bv_arrived, bv_steps); end
    if (intermediate != 0)
      begin errors++; $display("FAIL audio_level_cdc: %0d field samples held a code never driven (first %0d)",
                               intermediate, first_bad); end
    if (lr_split != 0)
      begin errors++; $display("FAIL audio_level_cdc: %0d samples with the CD L and R codes differing", lr_split); end
    if (unstable_capture != 0)
      begin errors++; $display("FAIL audio_level_cdc: %0d CLK_AUDIO captures of a hold word changed within %0.1f ns",
                               unstable_capture, MAX_SKEW_NS); end
    if (arrived != steps)
      begin errors++; $display("FAIL audio_level_cdc: %0d of %0d driven steps arrived", arrived, steps); end
    $display("TB_PC9821_AUDIO_LEVEL_CDC: %0d steps, %0d arrived, %0d CLK_AUDIO samples, %0d intermediate",
             steps, arrived, samples, intermediate);
    $display("TB_PC9821_AUDIO_LEVEL_CDC: beeper volume %0d steps, %0d arrived, %0d mixed samples", bv_steps, bv_arrived, bv_bad);
    $display("TB_PC9821_AUDIO_LEVEL_CDC: the hold word was stable >= %0.1f ns before every load", min_age);
    $display("TB_PC9821_AUDIO_LEVEL_CDC: crossing latency <= %0.1f ns (%0.1f CLK_AUDIO cycles)",
             max_lat_ns, max_lat_ns / CYCLE_AUDIO_NS);
    if (errors != 0) $fatal(1, "TB_PC9821_AUDIO_LEVEL_CDC: FAIL (%0d errors)", errors);
    $display("TB_PC9821_AUDIO_LEVEL_CDC: PASS");
    $finish;
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_AUDIO_LEVEL_CDC: watchdog expired");
  end
endmodule
