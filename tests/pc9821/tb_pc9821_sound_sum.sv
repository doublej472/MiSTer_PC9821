`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SOUND_SUM: the loud-chord clip census. It drives every sound source the board's OPNA has (FM, SSG and the six rhythm drums; the 86-PCM is not built here, tb_pc9821_snd86_join owns that join) on the LEFT channel and reports the running peak and 16-bit-rail count at EVERY summing stage of the audio path, and pins the F1 contract: the FM+SSG join delivers the WIDE 20-bit sum UNCLAMPED (snd_l === mix_l, fail-first against the pre-fix intermediate sat16) with the AC-coupled (zero-mean) SSG added after the junction clamp, the single saturation of the chain living at the final DAC (ymfm's clamp16 / NP2kai's _saturation_s16)
// Clamp points: ymfm_opn.cpp:1410-1414 (clamp16, SSG added after), NP2kai _saturation_s16, YM2608-LLE fmopna_impl.c:5363-5383 (six-drum bus wraps at 16 bits).

module tb_pc9821_sound_sum;
  reg clk = 0;
  always #5 clk = ~clk;

  reg reset = 1;

  reg  [15:0] io_addr  = 16'h0188;
  reg         io_wr    = 1'b0;
  reg         io_rd    = 1'b0;
  reg  [7:0]  io_din   = 8'h00;
  reg         extend   = 1'b0;
  reg  [5:0]  joystick = 6'b111111;

  reg         rhythm_we    = 1'b0;
  reg  [11:0] rhythm_waddr = 12'd0;
  reg  [15:0] rhythm_wdata = 16'd0;

  wire [7:0]         dout;
  wire               wait_;
  wire signed [19:0] l, r;
  wire               irq;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(100_000_000)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd), .io_din(io_din),
    .io_dout(dout), .io_rd_wait(wait_),
    .extend(extend), .joystick(joystick),
    .snd_l(l), .snd_r(r), .irq(irq),
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr), .rhythm_wdata(rhythm_wdata)
  );

  wire signed [19:0] presum =
      dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.pcm_out;
  wire signed [19:0] drumacc =
      dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.acc;
  wire signed [19:0] accrun =
      dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_acc.u_left.acc;
  wire signed [19:0] fmsnd =
      dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_acc.u_left.snd;
  wire signed [19:0] fmjunc = dut.fm_l;
  wire signed [19:0] ssgac = dut.ssg_ac;
  wire signed [19:0] mixl = dut.mix_l;

  wire        dr_cen    = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.cen;
  wire        dr_match  = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.match;
  wire        dr_en_sum = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.en_sum;
  wire [5:0]  dr_cur_ch = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.cur_ch;
  wire [5:0]  dr_en_ch  = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.en_ch;
  wire [2:0]  dr_gain   = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.gain_shift;
  wire signed [15:0] dr_pcm_in = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_a.u_acc_left.pcm_in;

  integer model_acc, model_raw, model_expected, model_started;
  integer clip_events, wrap_events, raw_over16_events;
  integer raw_over16_D_start, raw_over16_in_D;
  initial begin
    model_acc = 0; model_raw = 0; model_expected = 0; model_started = 0;
    clip_events = 0; wrap_events = 0; raw_over16_events = 0;
    raw_over16_D_start = 0; raw_over16_in_D = 0;
  end

  // The die's six-drum bus is a 16-bit wrapping accumulator: YM2608-LLE fmopna_impl.c:5363-5383.
  function automatic integer wrap16(input integer v);
    integer t;
    begin
      t = v & 16'hFFFF;
      wrap16 = (t >= 32768) ? t - 65536 : t;
    end
  endfunction

  wire signed [15:0] dr_term = dr_en_sum ? (dr_pcm_in >>> dr_gain) : 16'sd0;
  always @(posedge clk) begin
    if (model_started) begin
      if (presum !== model_expected) clip_events = clip_events + 1;
      if (drumacc !== model_acc)     wrap_events = wrap_events + 1;
    end
    if (dr_cen && !$isunknown({dr_match, dr_en_sum, dr_cur_ch, dr_en_ch, dr_gain})) begin
      if (dr_en_ch[0] && dr_cur_ch[0]) begin
        model_expected = model_acc;
        model_started  = 1;
      end
      if (dr_match) begin
        model_raw = dr_cur_ch[0] ? dr_term : model_raw + dr_term;
        model_acc = wrap16(model_raw);
      end
      if (model_raw > 32767 || model_raw < -32768) raw_over16_events = raw_over16_events + 1;
    end
  end

  integer errors = 0;

  // Junction clamp: ymfm_opn.cpp:1410-1414.
  integer junc_clamp_events, join_events, junc_over16_samples, exp_junc;
  initial begin
    junc_clamp_events = 0; join_events = 0; junc_over16_samples = 0; exp_junc = 0;
  end
  always @(posedge clk) begin
    if (!$isunknown({fmsnd, fmjunc, ssgac, mixl, l})) begin
      if (($signed(fmsnd) > 32767) || ($signed(fmsnd) < -32768)) begin
        exp_junc = ($signed(fmsnd) > 32767) ? 32767 : -32768;
        junc_over16_samples = junc_over16_samples + 1;
      end else begin
        exp_junc = $signed(fmsnd);
      end
      if (fmjunc !== exp_junc)                junc_clamp_events = junc_clamp_events + 1;
      if (mixl   !== exp_junc + ssgac)          join_events = join_events + 1;
      if (l      !== mixl)                    join_events = join_events + 1;
    end
  end

  task automatic fail(input [8*160-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic op_write(input [15:0] port, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = port;
      io_din  = data;
      io_wr   = 1'b1;
      @(posedge clk);
      @(negedge clk);
      io_wr   = 1'b0;
      io_addr = 16'h0188;
      io_din  = 8'h00;
      repeat (3200) @(posedge clk);
    end
  endtask

  task automatic key_on(input [2:0] chcode);
    begin
      op_write(16'h0188, 8'h28); op_write(16'h018A, {4'hF, 1'b0, chcode});
    end
  endtask

  task automatic key_off;
    begin
      op_write(16'h0188, 8'h28); op_write(16'h018A, 8'h00);
      op_write(16'h0188, 8'h28); op_write(16'h018A, 8'h01);
      op_write(16'h0188, 8'h28); op_write(16'h018A, 8'h02);
      op_write(16'h0188, 8'h28); op_write(16'h018A, 8'h04);
      op_write(16'h0188, 8'h28); op_write(16'h018A, 8'h05);
      op_write(16'h0188, 8'h28); op_write(16'h018A, 8'h06);
    end
  endtask

  task automatic fm_channel(input bank, input [1:0] sel, input [7:0] fnumlo);
    begin
      op_write(bank ? 16'h018C : 16'h0188, 8'h28); op_write(bank ? 16'h018E : 16'h018A, 8'h00);
      begin : ops
        integer op;
        for (op = 0; op < 4; op = op + 1) begin
          op_write(bank ? 16'h018C : 16'h0188, 8'h30 + 8'(op*4) + {6'b0, sel});
            op_write(bank ? 16'h018E : 16'h018A, 8'h01);
          op_write(bank ? 16'h018C : 16'h0188, 8'h40 + 8'(op*4) + {6'b0, sel});
            op_write(bank ? 16'h018E : 16'h018A, 8'h00);
          op_write(bank ? 16'h018C : 16'h0188, 8'h50 + 8'(op*4) + {6'b0, sel});
            op_write(bank ? 16'h018E : 16'h018A, 8'h1F);
          op_write(bank ? 16'h018C : 16'h0188, 8'h60 + 8'(op*4) + {6'b0, sel});
            op_write(bank ? 16'h018E : 16'h018A, 8'h00);
          op_write(bank ? 16'h018C : 16'h0188, 8'h70 + 8'(op*4) + {6'b0, sel});
            op_write(bank ? 16'h018E : 16'h018A, 8'h00);
          op_write(bank ? 16'h018C : 16'h0188, 8'h80 + 8'(op*4) + {6'b0, sel});
            op_write(bank ? 16'h018E : 16'h018A, 8'h0F);
          op_write(bank ? 16'h018C : 16'h0188, 8'h90 + 8'(op*4) + {6'b0, sel});
            op_write(bank ? 16'h018E : 16'h018A, 8'h00);
        end
      end
      op_write(bank ? 16'h018C : 16'h0188, 8'hB0 + {6'b0, sel});
        op_write(bank ? 16'h018E : 16'h018A, 8'h07);
      op_write(bank ? 16'h018C : 16'h0188, 8'hB4 + {6'b0, sel});
        op_write(bank ? 16'h018E : 16'h018A, 8'hC0);
      op_write(bank ? 16'h018C : 16'h0188, 8'hA4 + {6'b0, sel});
        op_write(bank ? 16'h018E : 16'h018A, 8'h22);
      op_write(bank ? 16'h018C : 16'h0188, 8'hA0 + {6'b0, sel});
        op_write(bank ? 16'h018E : 16'h018A, fnumlo);
    end
  endtask

  task automatic ssg_max;
    begin
      op_write(16'h0188, 8'h07); op_write(16'h018A, 8'h38);
      op_write(16'h0188, 8'h00); op_write(16'h018A, 8'h40);
      op_write(16'h0188, 8'h01); op_write(16'h018A, 8'h01);
      op_write(16'h0188, 8'h02); op_write(16'h018A, 8'h55);
      op_write(16'h0188, 8'h03); op_write(16'h018A, 8'h01);
      op_write(16'h0188, 8'h04); op_write(16'h018A, 8'h6A);
      op_write(16'h0188, 8'h05); op_write(16'h018A, 8'h01);
      op_write(16'h0188, 8'h08); op_write(16'h018A, 8'h0F);
      op_write(16'h0188, 8'h09); op_write(16'h018A, 8'h0F);
      op_write(16'h0188, 8'h0A); op_write(16'h018A, 8'h0F);
    end
  endtask

  task automatic ssg_off;
    begin
      op_write(16'h0188, 8'h08); op_write(16'h018A, 8'h00);
      op_write(16'h0188, 8'h09); op_write(16'h018A, 8'h00);
      op_write(16'h0188, 8'h0A); op_write(16'h018A, 8'h00);
    end
  endtask

  task automatic rhythm_full;
    begin
      op_write(16'h0188, 8'h11); op_write(16'h018A, 8'h3F);
      op_write(16'h0188, 8'h18); op_write(16'h018A, 8'hDF); repeat (2000) @(posedge clk);
      op_write(16'h0188, 8'h19); op_write(16'h018A, 8'hDF); repeat (2000) @(posedge clk);
      op_write(16'h0188, 8'h1A); op_write(16'h018A, 8'hDF); repeat (2000) @(posedge clk);
      op_write(16'h0188, 8'h1B); op_write(16'h018A, 8'hDF); repeat (2000) @(posedge clk);
      op_write(16'h0188, 8'h1C); op_write(16'h018A, 8'hDF); repeat (2000) @(posedge clk);
      op_write(16'h0188, 8'h1D); op_write(16'h018A, 8'hDF); repeat (2000) @(posedge clk);
    end
  endtask

  task automatic rhythm_trigger;
    begin
      op_write(16'h0188, 8'h10); op_write(16'h018A, 8'h3F);
    end
  endtask

  integer n, code;
  integer p_presum, p_fmsnd, p_accrun, p_mix, p_out;
  integer r_presum, r_fmsnd, r_accrun, r_mix, r_out;
  integer lo;
  integer std_fm_out_rail, std_fmssg_out_rail, std_ssg_out_rail;
  integer std_rhythm_presum_rail;

  task automatic measure(input integer cycles, output integer q_presum, output integer q_fmsnd,
                         output integer q_accrun, output integer q_mix, output integer q_out,
                         output integer c_presum, output integer c_fmsnd, output integer c_accrun,
                         output integer c_mix, output integer c_out);
    integer i;
    begin
      q_presum = 0; q_fmsnd = 0; q_accrun = 0; q_mix = 0; q_out = 0;
      c_presum = 0; c_fmsnd = 0; c_accrun = 0; c_mix = 0; c_out = 0;
      for (i = 0; i < cycles; i = i + 1) begin
        @(posedge clk);
        lo = (presum < 0) ? -presum : presum;
        if (lo > q_presum) q_presum = lo;
        if ((presum > 32767) || (presum < -32768)) c_presum = c_presum + 1;
        lo = (fmsnd < 0) ? -fmsnd : fmsnd;
        if (lo > q_fmsnd) q_fmsnd = lo;
        if ((fmsnd > 32767) || (fmsnd < -32768)) c_fmsnd = c_fmsnd + 1;
        lo = (accrun < 0) ? -accrun : accrun;
        if (lo > q_accrun) q_accrun = lo;
        if ((accrun > 32767) || (accrun < -32768)) c_accrun = c_accrun + 1;
        lo = (mixl < 0) ? -mixl : mixl;
        if (lo > q_mix) q_mix = lo;
        if ((mixl > 32767) || (mixl < -32768)) c_mix = c_mix + 1;
        lo = (l < 0) ? -l : l;
        if (lo > q_out) q_out = lo;
        if ((l > 32767) || (l < -32768)) c_out = c_out + 1;
      end
    end
  endtask

  task automatic report(input [8*80-1:0] tag,
                        input integer q_presum, input integer q_fmsnd, input integer q_accrun,
                        input integer q_mix, input integer q_out,
                        input integer c_presum, input integer c_fmsnd, input integer c_accrun,
                        input integer c_mix, input integer c_out);
    begin
      $display("  %0s", tag);
      $display("    peak: presum=%0d fmsnd=%0d accrun=%0d mix=%0d out=%0d",
               q_presum, q_fmsnd, q_accrun, q_mix, q_out);
      $display("    over16/rail: presum=%0d fmsnd=%0d accrun=%0d mix=%0d out=%0d",
               c_presum, c_fmsnd, c_accrun, c_mix, c_out);
    end
  endtask

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (2000) @(posedge clk);
    extend = 1'b1;
    // 0x29 bit 7 (SCH), as PMD writes 0x29 = 83 at start-up: with it clear a key naming
    // channels 4-6 keys channels 1-3 (docs/probes/RHYEN-XE10.TXT f_off, f_on).
    op_write(16'h0188, 8'h29); op_write(16'h018A, 8'h80);

    for (n = 0; n < 4096; n = n + 1) begin
      @(negedge clk);
      rhythm_we    = 1'b1;
      rhythm_waddr = n[11:0];
      rhythm_wdata = 16'h5555;
    end
    @(negedge clk);
    rhythm_we = 1'b0;

    fm_channel(1'b0, 2'd0, 8'h40); fm_channel(1'b0, 2'd1, 8'h55); fm_channel(1'b0, 2'd2, 8'h69);
    fm_channel(1'b1, 2'd0, 8'h7D); fm_channel(1'b1, 2'd1, 8'h90); fm_channel(1'b1, 2'd2, 8'hA5);
    for (n = 0; n < 6; n = n + 1) begin
      code = (n < 3) ? n : n + 1;
      key_on(code[2:0]);
      measure(60_000, p_presum, p_fmsnd, p_accrun, p_mix, p_out,
                       r_presum, r_fmsnd, r_accrun, r_mix, r_out);
      $display("  per-channel code %0d fmsnd peak=%0d rail=%0d", code, p_fmsnd, r_fmsnd);
      if (p_fmsnd == 0)
        fail("an FM channel keyed alone produced nothing: the six-channel sum would understate");
      key_off;
      repeat (4000) @(posedge clk);
    end
    key_on(3'd0); key_on(3'd1); key_on(3'd2);
    key_on(3'd4); key_on(3'd5); key_on(3'd6);
    measure(1_000_000, p_presum, p_fmsnd, p_accrun, p_mix, p_out,
                        r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    report("A. FM six channels at max, six drifting notes",
           p_presum, p_fmsnd, p_accrun, p_mix, p_out,
           r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    std_fm_out_rail = r_out;

    key_off;
    repeat (4000) @(posedge clk);
    ssg_max;
    measure(400_000, p_presum, p_fmsnd, p_accrun, p_mix, p_out,
                      r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    report("B. SSG three at max, alone",
           p_presum, p_fmsnd, p_accrun, p_mix, p_out,
           r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    std_ssg_out_rail = r_out;

    key_on(3'd0); key_on(3'd1); key_on(3'd2);
    key_on(3'd4); key_on(3'd5); key_on(3'd6);
    measure(1_000_000, p_presum, p_fmsnd, p_accrun, p_mix, p_out,
                        r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    report("C. FM six + SSG three at max",
           p_presum, p_fmsnd, p_accrun, p_mix, p_out,
           r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    std_fmssg_out_rail = r_out;

    key_off;
    ssg_off;
    rhythm_full;

    op_write(16'h0188, 8'h10); op_write(16'h018A, 8'h01);
    repeat (6000) @(posedge clk);
    measure(300_000, p_presum, p_fmsnd, p_accrun, p_mix, p_out,
                      r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    report("D0. Rhythm ONE drum (BD) at full, alone, 0 dB",
           p_presum, p_fmsnd, p_accrun, p_mix, p_out,
           r_presum, r_fmsnd, r_accrun, r_mix, r_out);

    raw_over16_D_start = raw_over16_events;
    rhythm_trigger;
    repeat (6000) @(posedge clk);
    measure(300_000, p_presum, p_fmsnd, p_accrun, p_mix, p_out,
                      r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    report("D. Rhythm six at full, alone, 0 dB",
           p_presum, p_fmsnd, p_accrun, p_mix, p_out,
           r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    std_rhythm_presum_rail = r_presum;
    raw_over16_in_D = raw_over16_events - raw_over16_D_start;

    key_on(3'd0); key_on(3'd1); key_on(3'd2);
    key_on(3'd4); key_on(3'd5); key_on(3'd6);
    ssg_max;
    rhythm_trigger;
    repeat (6000) @(posedge clk);
    measure(500_000, p_presum, p_fmsnd, p_accrun, p_mix, p_out,
                      r_presum, r_fmsnd, r_accrun, r_mix, r_out);
    report("F. FM six + SSG three + rhythm six, all max, 0 dB",
           p_presum, p_fmsnd, p_accrun, p_mix, p_out,
           r_presum, r_fmsnd, r_accrun, r_mix, r_out);

    // ==== CHECKS ====
    if (p_presum == 0 && p_fmsnd == 0)
      fail("nothing sounded: the FM and rhythm triggers produced no output at all");

    // Six-drum bus: YM2608-LLE fmopna_impl.c:5370.
    if (raw_over16_in_D == 0)
      fail("the six full drums never push the raw sum past 16 bits in their own phase: the 16-bit wrap is not exercised by the stimulus that claims it");
    if (clip_events != 0)
      fail("the drum bus is not the die's 16-bit wrapped sum: pcm_out diverged from the model");
    if (wrap_events != 0)
      fail("the drum-sum accumulator is not the die's 16-bit wrapping sum: acc diverged from the model");

    if (std_ssg_out_rail != 0)
      fail("the three SSG channels alone reached the 16-bit rail: the wrapper's SSG mix changed");

    if (junc_clamp_events != 0)
      fail("the FM+ADPCM junction is not clamp16 of the accumulator: the A-1 raw junction is back");
    if (join_events != 0)
      fail("the board output is not the clamped junction + SSG (snd_l != mix_l)");
    if (junc_over16_samples == 0)
      fail("the FM+ADPCM sum never passed 16 bits: the junction-clamp check would prove nothing");

    $display("  CENSUS: FM six max out rail=%0d, FM+SSG out rail=%0d, six-drum sum over-16 samples(0dB)=%0d, pre-sum clip events=%0d, junction clamp events=%0d, over-16 samples=%0d, raw-sum over-16 (six-drum phase=%0d, whole run=%0d)",
             std_fm_out_rail, std_fmssg_out_rail, std_rhythm_presum_rail, clip_events,
             junc_clamp_events, junc_over16_samples, raw_over16_in_D, raw_over16_events);

// ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SOUND_SUM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SOUND_SUM: FAIL (%0d errors)", errors);
  end

  initial begin
    #120_000_000;
    $fatal(1, "TB_PC9821_SOUND_SUM: TIMEOUT");
  end

endmodule
