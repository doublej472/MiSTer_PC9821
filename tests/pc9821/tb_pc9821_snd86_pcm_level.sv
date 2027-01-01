`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SND86_PCM_LEVEL: the PC-9801-86 PCM level against the FM at the board's join (pc9821_opna into the join in pc9821_snd86_analog) matches the Xe10's line out: SNDTEST SEG 2D's FM program (one 440.104 Hz sine at TL 0, replayed write for write from docs/probes/SNDTEST-XE10-PCM.TXT) is measured at the join's output with the PCM silent, then SEG 2E's PCM tone (the 64-entry 689.0625 Hz sine at 44100 Hz, peak 7FFF, the same word on L and R, as the 86-PCM block delivers it at 0xA466 = A0) with the FM keyed off and released, and the RMS ratio PCM86/FM on EACH channel must land in +15.21..+15.41 dB around the capture's +15.31 dB (docs/probes/SNDTEST-balance-XE10-PCM.txt: mono +15.31, L +15.37, R +15.25; the PCM at unit gain reads about +18.1 dB and fails); it also checks the join is silent unprogrammed, that the FM arm swings both ways and that the FM release is finished before the PCM arm is measured.

// ==== DUT ====
// pc9821_opna (the YM2608 board mix) feeding pc9821_snd86_analog's join; the 86-PCM DAC word is
// driven by the bench at 44100 Hz (both hold points); the bus is read at each analog strobe.
//
// ==== STIMULUS ====
// SEG 2D's register writes in the transcript's order, then SEG 2E's sine: sndtest.s sine_tab,
// round(32767 * sin(2 pi k / 64)), each word the DAC word itself (pc9821_pcm86.sv snd_l = hold_l
// while playing), with both attenuation inputs at A0.
//
// ==== CHECKS ====
// CHK-1 nothing programmed -> the join reads exactly 0.
// CHK-2 the FM arm swings both ways with a real level.
// CHK-3 the FM release is finished before the PCM arm.
// CHK-4 PCM86/FM on L and on R inside +15.21..+15.41 dB.
//
// ==== VERDICT ====
// PASS iff CHK-1..CHK-4 all hold.

module tb_pc9821_snd86_pcm_level;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;
  reg  [5:0] joystick = 6'b111111;
  reg  signed [15:0] pcm_l = 16'sd0, pcm_r = 16'sd0;
  wire signed [19:0] sum_l, sum_r;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .extend(1'b0),
    .joystick(joystick),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  wire signed [17:0] pcm_wl = 18'(pcm_l), pcm_wr = 18'(pcm_r);
  wire signed [19:0] out_l, out_r;
  pc9821_snd86_analog ana (
    .clk(clk), .cen(cen_out), .pcm_a_l(pcm_wl), .pcm_a_r(pcm_wr), .pcm_b_l(pcm_wl), .pcm_b_r(pcm_wr),
    .pcm_phase(12'd0), .opna_l(snd_l), .opna_r(snd_r), .opna_att(4'h0), .pcm_att(4'h0),
    .out_l(out_l), .out_r(out_r)
  );
  // Sample the public line-out words at the 499.2 kHz analog strobe cadence (cen_out / 16).
  reg [3:0] cdiv = 4'd0;
  always @(posedge clk) if (cen_out) cdiv <= cdiv + 4'd1;
  wire tick = cen_out && (cdiv == 4'd15);
  assign sum_l = out_l;
  assign sum_r = out_r;

  integer errors = 0;
  task automatic fail(input [8*200-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic sound_o(input [7:0] reg_index, input [7:0] data);
    begin
      @(negedge clk); io_addr = 16'h0188; io_din = reg_index; io_wr = 1'b1;
      @(negedge clk); io_wr = 1'b0; io_din = 8'h00;
      repeat (3200) @(posedge clk);
      @(negedge clk); io_addr = 16'h018A; io_din = data; io_wr = 1'b1;
      @(negedge clk); io_wr = 1'b0; io_din = 8'h00;
      repeat (3200) @(posedge clk);
    end
  endtask

  task automatic run_cen(input integer ncens);
    integer n;
    begin
      n = 0;
      while (n < ncens) begin
        @(posedge clk);
        if (cen_out) n = n + 1;
      end
    end
  endtask

  real    sl, sr;
  integer cnt, nt, swing_lo, swing_hi, absmax;
  task automatic fm_rms(input integer ncens, output real rl, output real rr);
    begin
      sl = 0.0; sr = 0.0; cnt = 0; nt = 0; swing_lo = 1_000_000; swing_hi = -1_000_000;
      while (cnt < ncens) begin
        @(posedge clk);
        if (cen_out) cnt = cnt + 1;
        if (tick) begin
          nt = nt + 1;
          sl = sl + $itor(sum_l) * $itor(sum_l);
          sr = sr + $itor(sum_r) * $itor(sum_r);
          if (sum_l < swing_lo) swing_lo = sum_l;
          if (sum_l > swing_hi) swing_hi = sum_l;
        end
      end
      rl = $sqrt(sl / nt); rr = $sqrt(sr / nt);
    end
  endtask

  task automatic peak(input integer ncens, output integer vabsmax);
    begin
      cnt = 0; vabsmax = 0;
      while (cnt < ncens) begin
        @(posedge clk);
        if (cen_out) cnt = cnt + 1;
        if (tick) begin
          if (sum_l > vabsmax) vabsmax = sum_l;
          if (-sum_l > vabsmax) vabsmax = -sum_l;
          if (sum_r > vabsmax) vabsmax = sum_r;
          if (-sum_r > vabsmax) vabsmax = -sum_r;
        end
      end
    end
  endtask

  // The 86-PCM DAC word for sine_tab entry k.
  function automatic signed [15:0] a0_word(input integer k);
    real    v;
    begin
      v = 32767.0 * $sin(2.0 * 3.14159265358979 * k / 64.0);
      a0_word = 16'((v >= 0.0) ? $rtoi(v + 0.5) : -$rtoi(-v + 0.5));
    end
  endfunction

  // 44100 Hz frames: a 50 MHz phase accumulator; the join is sampled just before each new frame.
  localparam integer PCM_PERIODS = 60;
  integer acc, frame, k;
  task automatic pcm_rms(output real rl, output real rr);
    begin
      sl = 0.0; sr = 0.0; acc = 0; frame = 0; k = 0; nt = 0;
      while (frame < 64 * (PCM_PERIODS + 2)) begin
        @(posedge clk);
        if (tick && frame >= 128 && frame < 64 * (PCM_PERIODS + 2)) begin
          nt = nt + 1;
          sl = sl + $itor(sum_l) * $itor(sum_l);
          sr = sr + $itor(sum_r) * $itor(sum_r);
        end
        acc = acc + 44100;
        if (acc >= SYS_CLOCK_HZ) begin
          acc = acc - SYS_CLOCK_HZ;
          @(negedge clk);
          pcm_l = a0_word(k); pcm_r = a0_word(k);
          k = (k + 1) % 64;
          frame = frame + 1;
        end
      end
      @(negedge clk); pcm_l = 16'sd0; pcm_r = 16'sd0;
      rl = $sqrt(sl / nt); rr = $sqrt(sr / nt);
    end
  endtask

  // The capture: docs/probes/SNDTEST-balance-XE10-PCM.txt, PCM86/FM +15.31 dB (L +15.37, R +15.25).
  localparam real TARGET_DB = 15.31;
  localparam real BAND_DB   = 0.10;

  localparam integer FM_SETTLE_CEN     = 798_720;
  localparam integer MEASURE_CEN       = 798_720;
  localparam integer FM_OFF_SETTLE_CEN = 1_310_720;

  real fm_l, fm_r, pc_l, pc_r, db_l, db_r;
  integer resid;

  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    // Allow op_rst and the resetless analog line-out filter to settle completely to zero.
    run_cen(10_000);

    // ---- CHK-1
    absmax = 0; peak(50_000, absmax);
    if (absmax !== 0) fail("CHK-1 the join is not 0 with nothing programmed");

    // ---- FM arm: SEG 2D, the transcript's write order, fm_on last
    sound_o(8'h22, 8'h00); sound_o(8'h27, 8'h00); sound_o(8'h28, 8'h00);
    sound_o(8'h30, 8'h01); sound_o(8'h34, 8'h01); sound_o(8'h38, 8'h01); sound_o(8'h3C, 8'h01);
    sound_o(8'h40, 8'h00); sound_o(8'h44, 8'h7F); sound_o(8'h48, 8'h7F); sound_o(8'h4C, 8'h7F);
    sound_o(8'h50, 8'h1F); sound_o(8'h54, 8'h1F); sound_o(8'h58, 8'h1F); sound_o(8'h5C, 8'h1F);
    sound_o(8'h60, 8'h00); sound_o(8'h64, 8'h00); sound_o(8'h68, 8'h00); sound_o(8'h6C, 8'h00);
    sound_o(8'h70, 8'h00); sound_o(8'h74, 8'h00); sound_o(8'h78, 8'h00); sound_o(8'h7C, 8'h00);
    sound_o(8'h80, 8'h0F); sound_o(8'h84, 8'h0F); sound_o(8'h88, 8'h0F); sound_o(8'h8C, 8'h0F);
    sound_o(8'h90, 8'h00); sound_o(8'h94, 8'h00); sound_o(8'h98, 8'h00); sound_o(8'h9C, 8'h00);
    sound_o(8'hB0, 8'h07); sound_o(8'hB4, 8'hC0);
    sound_o(8'hA0, 8'h08); sound_o(8'hA4, 8'h2A); sound_o(8'hA0, 8'h08);
    sound_o(8'h28, 8'hF0);

    run_cen(FM_SETTLE_CEN);
    fm_rms(MEASURE_CEN, fm_l, fm_r);
    $display("  FM (SEG 2D): rms L %0.1f R %0.1f, L swing %0d..%0d", fm_l, fm_r, swing_lo, swing_hi);
    // ---- CHK-2
    if (fm_l < 100.0 || fm_r < 100.0) fail("CHK-2 the keyed FM channel is silent at the join");
    if (swing_lo >= 0 || swing_hi <= 0) fail("CHK-2 the keyed FM channel does not swing both ways");

    // ---- FM off (SEG 2D's 0x28 <- 00), release finished
    sound_o(8'h28, 8'h00);
    run_cen(FM_OFF_SETTLE_CEN);
    resid = 0; peak(MEASURE_CEN / 4, resid);
    $display("  FM release residual: max |sum| = %0d", resid);
    // ---- CHK-3
    if (resid > 64) fail("CHK-3 the FM release is not finished before the PCM arm");

    // ---- PCM arm: SEG 2E at A0
    pcm_rms(pc_l, pc_r);
    $display("  PCM (SEG 2E, A0): rms L %0.1f R %0.1f", pc_l, pc_r);

    // ---- CHK-4
    db_l = 20.0 * $ln(pc_l / fm_l) / $ln(10.0);
    db_r = 20.0 * $ln(pc_r / fm_r) / $ln(10.0);
    $display("  PCM86/FM: L %0.3f dB, R %0.3f dB; capture %0.2f dB, band %0.2f..%0.2f",
             db_l, db_r, TARGET_DB, TARGET_DB - BAND_DB, TARGET_DB + BAND_DB);
    if (db_l < TARGET_DB - BAND_DB || db_l > TARGET_DB + BAND_DB)
      fail("CHK-4 the left PCM86/FM level is outside the Xe10 capture's +15.31 dB +/-0.10 dB");
    if (db_r < TARGET_DB - BAND_DB || db_r > TARGET_DB + BAND_DB)
      fail("CHK-4 the right PCM86/FM level is outside the Xe10 capture's +15.31 dB +/-0.10 dB");

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_SND86_PCM_LEVEL: FAIL (%0d errors)", errors);
    $display("TB_PC9821_SND86_PCM_LEVEL: PASS");
    $finish;
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_SND86_PCM_LEVEL: TIMEOUT");
  end
endmodule
