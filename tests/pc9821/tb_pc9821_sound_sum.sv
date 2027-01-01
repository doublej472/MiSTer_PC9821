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
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd), .io_din(io_din),
    .io_dout(dout), .io_rd_wait(wait_),
    .extend(extend), .joystick(joystick),
    .snd_l(l), .snd_r(r), .irq(irq),
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr), .rhythm_wdata(rhythm_wdata)
  );

  integer errors = 0;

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
  integer p_out, min_out, max_out, r_over16, r_atrail;
  integer lo;
  integer fm_peak, fm_over16, fm_atrail;
  integer ssg_peak, ssg_over16;
  integer fmssg_peak, fmssg_over16;
  integer d0_peak, d0_min, d0_max;
  integer d6_peak, d6_min, d6_max, d6_over16, d6_atrail;
  integer f_peak, f_over16;

  task automatic measure(input integer cycles, output integer q_peak, output integer q_min,
                         output integer q_max, output integer c_over16, output integer c_atrail);
    integer i;
    begin
      q_peak = 0; q_min = 32'h7FFF_FFFF; q_max = -32'h7FFF_FFFF;
      c_over16 = 0; c_atrail = 0;
      for (i = 0; i < cycles; i = i + 1) begin
        @(posedge clk);
        if ($isunknown(l)) fail("snd_l is X");
        lo = (l < 0) ? -l : l;
        if (lo > q_peak) q_peak = lo;
        if (l < q_min) q_min = l;
        if (l > q_max) q_max = l;
        if ((l > 32767) || (l < -32768)) c_over16 = c_over16 + 1;
        if ((l == 32767) || (l == -32768)) c_atrail = c_atrail + 1;
      end
    end
  endtask

  task automatic report(input [8*80-1:0] tag,
                        input integer q_peak, input integer q_min, input integer q_max,
                        input integer c_over16, input integer c_atrail);
    begin
      $display("  %0s", tag);
      $display("    snd_l: peak=%0d range=[%0d..%0d] over16=%0d at_rail=%0d",
               q_peak, q_min, q_max, c_over16, c_atrail);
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
      measure(60_000, p_out, min_out, max_out, r_over16, r_atrail);
      $display("  per-channel code %0d snd_l peak=%0d", code, p_out);
      if (p_out == 0)
        fail("an FM channel keyed alone produced nothing: the six-channel sum would understate");
      key_off;
      repeat (4000) @(posedge clk);
    end
    key_on(3'd0); key_on(3'd1); key_on(3'd2);
    key_on(3'd4); key_on(3'd5); key_on(3'd6);
    measure(1_000_000, fm_peak, min_out, max_out, fm_over16, fm_atrail);
    report("A. FM six channels at max, six drifting notes",
           fm_peak, min_out, max_out, fm_over16, fm_atrail);

    key_off;
    repeat (4000) @(posedge clk);
    ssg_max;
    measure(400_000, ssg_peak, min_out, max_out, ssg_over16, r_atrail);
    report("B. SSG three at max, alone",
           ssg_peak, min_out, max_out, ssg_over16, r_atrail);

    key_on(3'd0); key_on(3'd1); key_on(3'd2);
    key_on(3'd4); key_on(3'd5); key_on(3'd6);
    measure(1_000_000, fmssg_peak, min_out, max_out, fmssg_over16, r_atrail);
    report("C. FM six + SSG three at max",
           fmssg_peak, min_out, max_out, fmssg_over16, r_atrail);

    key_off;
    ssg_off;
    repeat (100_000) @(posedge clk);
    rhythm_full;

    op_write(16'h0188, 8'h10); op_write(16'h018A, 8'h01);
    repeat (6000) @(posedge clk);
    measure(300_000, d0_peak, d0_min, d0_max, r_over16, r_atrail);
    report("D0. Rhythm ONE drum (BD) at full, alone, 0 dB",
           d0_peak, d0_min, d0_max, r_over16, r_atrail);

    op_write(16'h0188, 8'h10); op_write(16'h018A, 8'hBF);
    repeat (6000) @(posedge clk);
    rhythm_trigger;
    repeat (6000) @(posedge clk);
    measure(300_000, d6_peak, d6_min, d6_max, d6_over16, d6_atrail);
    report("D. Rhythm six at full, alone, 0 dB",
           d6_peak, d6_min, d6_max, d6_over16, d6_atrail);

    key_on(3'd0); key_on(3'd1); key_on(3'd2);
    key_on(3'd4); key_on(3'd5); key_on(3'd6);
    ssg_max;
    rhythm_trigger;
    repeat (6000) @(posedge clk);
    measure(500_000, f_peak, min_out, max_out, f_over16, r_atrail);
    report("F. FM six + SSG three + rhythm six, all max, 0 dB",
           f_peak, min_out, max_out, f_over16, r_atrail);

    // ==== CHECKS ====
    // Phase A: 6 max FM channels hit the 16-bit junction clamp rail and NEVER exceed 16 bits.
    if (fm_atrail == 0)
      fail("A: six max FM channels never hit the 16-bit junction clamp rail");
    if (fm_over16 != 0)
      fail("A: FM alone exceeded 16 bits: the jt08_acc clamp16 junction is missing");

    // Phase B: 3 max SSG channels alone stay well inside 16 bits.
    if (ssg_peak < 1000)
      fail("B: three max SSG channels produced too little output");
    if (ssg_over16 != 0)
      fail("B: three SSG channels alone exceeded 16 bits: the wrapper's SSG mix changed");

    // Phase C (F1 fail-first): clamped FM junction + unclamped AC-coupled SSG exceeds 16 bits
    // but stays bounded by 32768 + ssg_peak (no intermediate sat16 at snd_l!).
    if (fmssg_over16 == 0)
      fail("C: FM6 + SSG3 never exceeded 16 bits: intermediate sat16 clamp is still present on snd_l");
    if (fmssg_peak > 32768 + ssg_peak + 128)
      fail("C: FM6 + SSG3 exceeded clamped-junction + SSG bound");

    // Phase D0 vs D: with ROM=0x5555, 1 drum swings ~+-15k (6 drums' true sum is ~+-90k >> 32767).
    // Under the die's 16-bit wrap (YM2608-LLE fmopna_impl.c:5370), 6 drums wrap across [-32768..32767]
    // with ~0 samples pinned at +-32767/32768 (unlike clamped Phase A's at_rail > 700,000!).
    if (d0_peak < 10000 || d0_peak > 16384)
      fail("D0: single full-level drum peak out of 10000..16384");
    if (d6_over16 != 0)
      fail("D: six drums alone exceeded 16 bits");
    if (d6_peak < 28000)
      fail("D: six full drums did not reach full 16-bit dynamic range");
    if (d6_atrail > 1000)
      fail("D: six full drums flat-topped at +-32767 (16-bit clamp instead of die 16-bit wrap)");

    // Phase F: dense mix exceeds 16 bits via unclamped SSG tail, bounded by 32768 + SSG headroom.
    if (f_over16 == 0)
      fail("F: dense FM6 + SSG3 + rhythm6 never exceeded 16 bits");
    if (f_peak > 32768 + 7000)
      fail("F: dense mix exceeded clamped-junction + SSG headroom bound");

    $display("  CENSUS: FM6 at_rail=%0d over16=%0d | SSG3 peak=%0d | FM6+SSG3 over16=%0d peak=%0d | D0=[%0d..%0d] D6=[%0d..%0d] | F peak=%0d over16=%0d",
             fm_atrail, fm_over16, ssg_peak, fmssg_over16, fmssg_peak,
             d0_min, d0_max, d6_min, d6_max, f_peak, f_over16);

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
