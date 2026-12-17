`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The PC-9801-86's YM2608 ADPCM-B fed by the CPU (0x100 = 80: START, MEMORY DATA clear; delta-N 0x4000, one byte per 8 FM samples), as a real Xe10 plays it (docs/probes/ADPCMB2-XE10.TXT, kit 12 on sound board 1, decoded in docs/probes/ADPCMB2-steps-XE10.txt): idle, BRDY (0x18C bit 3) reads set, after a 0x110 <- 80 flag reset set again at 39 us, hidden under the 0x110 bit-3 mask and shown on unmasking (b_idle tags 01-05); START reads 28 (PCMBSY and BRDY) at once and through 2 ms with no data (tag 06), a flag reset with no byte waiting reads 28 at the probe's first read 12 ticks later (07), masked 20, unmasked 28 (08, 09); a data write never clears BRDY (tags 11-16, reads 0-177 ticks after each of six writes); a write then a flag reset clears it until the unit takes the byte, every step waiting for the take, one step per 8 FM samples (cons write-then-reset: 44.31 ARTIC ticks); a flag reset then a write lets the second step's byte in before the take, two steps per 8 FM samples (cons reset-then-write: 22.17 ticks); a flag reset alone and a write alone find BRDY at the first read (cons reset-only, polled from 8 ticks after the reset as the probe's first poll comes, and write-only); 0x100 <- 00 in playback reads 0C and a flag reset then 08 at 39 us (tags 0A, 0B); the unit takes exactly one byte per 8 FM samples, the byte 0x08 holds; the 866.67 Hz stream (tools/hwprobe/adpcmb/adpcmb_decode.py stream(), its first 384 bytes) fed RESET-AFTER (wait BRDY, write, reset) takes every byte once in order and plays the tone clean, at least 20 dB over the rest of the output, as does the TIMED feed (each byte half a period after its slot, BRDY ignored), and RESET-BEFORE (wait BRDY, reset, write) writes two bytes per take and garbles, under 10 dB (TIMED and RESET-AFTER +33.8 dB, RESET-BEFORE -36.0 dB); at level 0x10B = FF the ADPCM-B tone stands 5.76 +-0.25 dB over an FM TL-0 carrier (TIMED +5.76, RESET-AFTER +5.77; the chip's arithmetic +5.92), and select 000 (pc9821_snd86_analog opna_att) at attenuation 08 takes the ADPCM-B down by the FM's own step within 0.03 dB (the capture: within 0.02 dB at 01-0D), the two -86 boards' mean step at 08, -15.28 +-0.33 dB (docs/probes/PCMVOL2-steps-XE10-B1.txt, -B2.txt).
//
// EXPECTED VALUES. docs/probes/ADPCMB2-XE10.TXT SEG 03-04 (and SEG 4F-50, the same) and the decode
// docs/probes/ADPCMB2-steps-XE10.txt: b_idle `R 01 08`, `R 03 08` (first read 12 ticks after the
// reset), `R 04 00`, `R 05 08`, `R 06 28`, `R 86 28` (600 ticks later), `R 07 28`, `R 08 20`,
// `R 09 28`, `R 0A 0C`, `R 0B 08`; b_write `R 10 28`, tags 11-16 all `28`; the cons steps: reset-only
// and write-only `B 0008 28` at the first poll, write-then-reset `B 001F 28` (waited for the take,
// period 44.31 ticks), reset-then-write alternating `B 0008`/`B 000B` (period 22.17 ticks). An ARTIC
// tick is 1/307200 s; one byte at delta-N 0x4000 is 576/13 ticks = 8 FM samples of 7.9872 MHz / 144.
// The levels: the feeds section and the per-segment table (aref L -12.44 R -12.74, fmref L -18.21
// R -18.50 dBFS), the select-000 tables (TIMED and RESET-AFTER on the board's FM law, 01-0D within
// 0.02 dB; this board's ADPCM-B at 08 -15.602 dB, its FM -15.605). The step at 08 the core models
// is the mean of the two -86 boards' FM steps (docs/probes/PCMVOL2-steps-XE10-B1.txt -15.605,
// -B2.txt -14.962: -15.28, half the spread 0.32 dB). The FM carrier is the probe's (algorithm 7, one
// carrier at TL 0, 440 Hz).

module tb_pc9821_opna_adpcmb_cpu;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;
  localparam real    TICK_NS      = 1_000_000_000.0 / 307200.0;
  localparam integer NSTREAM      = 384;

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_rd_hold, io_wr_wait;
  wire       irq;
  wire signed [19:0] snd_l, snd_r;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(1'b1), .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  // select 000 at attenuation 0 and 8 on the same output: the bus each analog stage's join summed,
  // read in the cycle of each strobe's edge, before it replaces it (pc9821_snd86_analog s0).
  reg  signed [19:0] j0_l = 0, j0_r = 0, j8_l = 0, j8_r = 0;
  wire signed [19:0] a0_ol, a0_or, a8_ol, a8_or;
  pc9821_snd86_analog ana0 (
    .clk(clk), .cen(dut.cen), .pcm_a_l(18'sd0), .pcm_a_r(18'sd0), .pcm_b_l(18'sd0), .pcm_b_r(18'sd0),
    .pcm_phase(12'd0), .opna_l(snd_l), .opna_r(snd_r), .opna_att(4'h0), .pcm_att(4'h0),
    .out_l(a0_ol), .out_r(a0_or)
  );
  pc9821_snd86_analog ana8 (
    .clk(clk), .cen(dut.cen), .pcm_a_l(18'sd0), .pcm_a_r(18'sd0), .pcm_b_l(18'sd0), .pcm_b_r(18'sd0),
    .pcm_phase(12'd0), .opna_l(snd_l), .opna_r(snd_r), .opna_att(4'h8), .pcm_att(4'h0),
    .out_l(a8_ol), .out_r(a8_or)
  );
  always @(posedge clk) if (ana0.stb_n) begin
    j0_l <= ana0.s0_l; j0_r <= ana0.s0_r; j8_l <= ana8.s0_l; j8_r <= ana8.s0_r;
  end

  // The FM sample clock (7.9872 MHz / 144) and the unit's takes.
  wire cen55    = dut.u_opna.u_jt08.u_jt12.u_mmr.u_div.clk_en_55;
  wire cpu_take = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.cpu_take;
  wire [7:0] cpu_data = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.cpu_data;

  localparam logic [7:0] STREAM [0:NSTREAM-1] = '{
    8'h07, 8'h77, 8'h77, 8'h8A, 8'hBB, 8'hBA, 8'h80, 8'h44, 8'h43, 8'h32, 8'h08, 8'hBE, 8'hBC, 8'hAA, 8'h91, 8'h34,
    8'h53, 8'h22, 8'h08, 8'hBD, 8'hBD, 8'hA9, 8'h80, 8'h24, 8'h43, 8'h32, 8'h08, 8'hCC, 8'hBD, 8'hA9, 8'h91, 8'h24,
    8'h43, 8'h33, 8'h09, 8'hBE, 8'hBC, 8'hAA, 8'h91, 8'h34, 8'h53, 8'h22, 8'h19, 8'hBD, 8'hBD, 8'hA9, 8'h80, 8'h24,
    8'h43, 8'h32, 8'h08, 8'hBE, 8'hBC, 8'hAA, 8'h81, 8'h25, 8'h34, 8'h22, 8'h08, 8'hBD, 8'hBC, 8'hB9, 8'h91, 8'h25,
    8'h43, 8'h31, 8'h19, 8'hBD, 8'hCB, 8'hBA, 8'h80, 8'h44, 8'h43, 8'h32, 8'h08, 8'hBE, 8'hBC, 8'hAA, 8'h80, 8'h34,
    8'h53, 8'h22, 8'h08, 8'hBD, 8'hBD, 8'hA9, 8'h80, 8'h24, 8'h43, 8'h32, 8'h09, 8'hBD, 8'hCB, 8'hBA, 8'h91, 8'h36,
    8'h34, 8'h22, 8'h08, 8'hBC, 8'hDB, 8'hAA, 8'h80, 8'h35, 8'h34, 8'h32, 8'h08, 8'hBD, 8'hCB, 8'hBA, 8'h81, 8'h35,
    8'h43, 8'h32, 8'h19, 8'hBE, 8'hBC, 8'hAA, 8'h80, 8'h34, 8'h53, 8'h22, 8'h08, 8'hBD, 8'hBC, 8'hBA, 8'h80, 8'h35,
    8'h43, 8'h32, 8'h09, 8'hBD, 8'hCB, 8'hBA, 8'h91, 8'h36, 8'h34, 8'h22, 8'h08, 8'hBC, 8'hDB, 8'hAA, 8'h80, 8'h35,
    8'h34, 8'h32, 8'h08, 8'hBD, 8'hCB, 8'hBA, 8'h81, 8'h35, 8'h43, 8'h32, 8'h08, 8'hBE, 8'hBC, 8'hAA, 8'h80, 8'h35,
    8'h34, 8'h22, 8'h19, 8'hBD, 8'hBC, 8'hBA, 8'h81, 8'h26, 8'h33, 8'h32, 8'h08, 8'hCC, 8'hCB, 8'hBB, 8'h81, 8'h36,
    8'h34, 8'h22, 8'h19, 8'hAD, 8'hCB, 8'hAA, 8'h91, 8'h35, 8'h43, 8'h23, 8'h09, 8'hBD, 8'hCB, 8'hBA, 8'h91, 8'h36,
    8'h34, 8'h22, 8'h08, 8'hBC, 8'hDB, 8'hAA, 8'h80, 8'h35, 8'h34, 8'h32, 8'h08, 8'hBD, 8'hCB, 8'hB9, 8'h91, 8'h35,
    8'h43, 8'h32, 8'h08, 8'hBE, 8'hBC, 8'hAA, 8'h80, 8'h34, 8'h53, 8'h22, 8'h08, 8'hBD, 8'hBC, 8'hBA, 8'h80, 8'h35,
    8'h43, 8'h31, 8'h19, 8'hBD, 8'hCB, 8'hBA, 8'h80, 8'h36, 8'h34, 8'h22, 8'h08, 8'hBD, 8'hBC, 8'hAA, 8'h80, 8'h35,
    8'h34, 8'h31, 8'h19, 8'hAD, 8'hCB, 8'hB9, 8'h91, 8'h35, 8'h43, 8'h32, 8'h08, 8'hCC, 8'hCB, 8'hBA, 8'h80, 8'h36,
    8'h34, 8'h22, 8'h08, 8'hBC, 8'hDB, 8'hAA, 8'h80, 8'h35, 8'h42, 8'h32, 8'h19, 8'hBD, 8'hCB, 8'hBA, 8'h81, 8'h35,
    8'h43, 8'h32, 8'h19, 8'hBE, 8'hBC, 8'hAA, 8'h80, 8'h34, 8'h53, 8'h22, 8'h08, 8'hBD, 8'hBC, 8'hBA, 8'h80, 8'h35,
    8'h43, 8'h32, 8'h09, 8'hBD, 8'hCB, 8'hBA, 8'h91, 8'h36, 8'h34, 8'h22, 8'h08, 8'hBC, 8'hDB, 8'hAA, 8'h80, 8'h35,
    8'h34, 8'h32, 8'h08, 8'hBD, 8'hCB, 8'hBA, 8'h81, 8'h35, 8'h43, 8'h32, 8'h19, 8'hBE, 8'hBC, 8'hAA, 8'h80, 8'h34,
    8'h53, 8'h22, 8'h08, 8'hBD, 8'hBC, 8'hBA, 8'h80, 8'h35, 8'h43, 8'h32, 8'h09, 8'hBD, 8'hCB, 8'hBA, 8'h91, 8'h36,
    8'h34, 8'h22, 8'h08, 8'hBC, 8'hDB, 8'hAA, 8'h80, 8'h35, 8'h34, 8'h32, 8'h08, 8'hBD, 8'hCB, 8'hB9, 8'h91, 8'h35,
    8'h43, 8'h32, 8'h08, 8'hBE, 8'hBC, 8'hAA, 8'h80, 8'h34, 8'h53, 8'h22, 8'h08, 8'hBD, 8'hBC, 8'hBA, 8'h80, 8'h35,
    8'h43, 8'h31, 8'h19, 8'hBD, 8'hCB, 8'hBA, 8'h80, 8'h36, 8'h34, 8'h22, 8'h08, 8'hBC, 8'hDB, 8'hAA, 8'h80, 8'h35
  };

  integer errors = 0;
  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  integer smp = 0;
  always @(posedge clk) if (cen55) smp <= smp + 1;

  // Recording: snd_l and both joins at each FM sample; the takes and the bytes they took.
  integer rec_on = 0, rec_n = 0;
  integer rec_l [0:4095];
  integer rec_j0 [0:4095];
  integer rec_j8 [0:4095];
  always @(posedge clk) if (cen55 && rec_on != 0 && rec_n < 4096) begin
    rec_l[rec_n] <= snd_l; rec_j0[rec_n] <= j0_l; rec_j8[rec_n] <= j8_l;
    rec_n <= rec_n + 1;
  end
  wire playing = dut.u_opna.u_jt08.u_jt12.gen_adpcm.u_adpcm_b.acmd_on_b;
  integer take_n = 0, take_prev = -1, take_gap_bad = 0;
  reg [7:0] took [0:4095];
  always @(posedge clk) begin
    if (cpu_take) begin
      took[take_n % 4096] <= cpu_data;
      if (take_prev >= 0 && smp - take_prev != 8) take_gap_bad <= take_gap_bad + 1;
      take_prev <= smp;
      take_n <= take_n + 1;
    end
    else if (!playing) take_prev <= -1;
  end

  // ==== STIMULUS: the probe's port helpers ====
  task automatic p_out(input [15:0] port, input [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_din = data; io_wr = 1;
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      while (io_wr_wait) @(negedge clk);
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic p_in(input [15:0] port, output [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_rd = 1;
      @(negedge clk); io_rd = 0;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic bwait;
    reg [7:0] s;
    begin
      p_in(16'h018C, s);
      while (s[7]) p_in(16'h018C, s);
    end
  endtask
  task automatic opw(input [7:0] r, input [7:0] v);
    begin bwait; p_out(16'h0188, r); bwait; p_out(16'h018A, v); end
  endtask
  task automatic opx(input [7:0] r, input [7:0] v);
    begin bwait; p_out(16'h018C, r); bwait; p_out(16'h018E, v); end
  endtask
  task automatic st(output [7:0] s);
    begin p_in(16'h018C, s); end
  endtask
  task automatic st_at(input real ticks, output [7:0] s);
    begin #(ticks * TICK_NS); p_in(16'h018C, s); end
  endtask
  // Poll 0x18C until BRDY is set and BUSY clear; first = the first read, n = the reads.
  integer polls;
  task automatic brdy_wait(output [7:0] first, output integer n);
    reg [7:0] s;
    begin
      n = 0;
      do begin
        p_in(16'h018C, s);
        if (n == 0) first = s;
        n = n + 1;
      end while (!(s[3] && !s[7]) && n < 100_000);
      if (n >= 100_000) fail("BRDY never came");
    end
  endtask
  task automatic expect_st(input [8*48-1:0] tag, input [7:0] got, input [7:0] want);
    begin
      $display("  %0s: 0x18C = %02x (machine %02x)", tag, got, want);
      if ((got & 8'h7F) !== want) begin
        $display("FAIL: %0s: 0x18C reads %02x, the machine %02x @ %0t", tag, got, want, $time);
        errors = errors + 1;
      end
    end
  endtask

  // ad_setup up to START (tools/hwprobe/adpcmb2/adpcmb2.s ad_init): reset, the flags reset and
  // unmasked, L+R, start 0000, stop and limit FFFF, delta-N 0x4000, the level.
  task automatic ad_init(input [7:0] level);
    begin
      opx(8'h00, 8'h01); opx(8'h00, 8'h00); opx(8'h10, 8'h80); opx(8'h10, 8'h00);
      opx(8'h01, 8'hC0); opx(8'h02, 8'h00); opx(8'h03, 8'h00); opx(8'h04, 8'hFF);
      opx(8'h05, 8'hFF); opx(8'h0C, 8'hFF); opx(8'h0D, 8'hFF); opx(8'h09, 8'h00);
      opx(8'h0A, 8'h40); opx(8'h0B, level);
    end
  endtask
  task automatic ad_stop;
    begin opx(8'h00, 8'h01); opx(8'h00, 8'h00); opx(8'h10, 8'h80); end
  endtask

  // ==== CHECKS ====
  // The projection at 866.67 Hz (64 FM samples a period) over 16 periods.
  real a_c, a_s, amp, pw, mean, purity;
  integer m;
  task automatic tone(input integer which, input integer w0);
    real x;
    begin
      a_c = 0.0; a_s = 0.0; mean = 0.0; pw = 0.0;
      for (m = 0; m < 1024; m = m + 1) begin
        x = (which == 0) ? rec_l[w0 + m] : (which == 1) ? rec_j0[w0 + m] : rec_j8[w0 + m];
        a_c = a_c + x * $cos(2.0 * 3.14159265358979 * m / 64.0);
        a_s = a_s + x * $sin(2.0 * 3.14159265358979 * m / 64.0);
        mean = mean + x;
        pw = pw + x * x;
      end
      a_c = a_c * 2.0 / 1024.0; a_s = a_s * 2.0 / 1024.0; mean = mean / 1024.0;
      amp = $sqrt(a_c * a_c + a_s * a_s);
      pw = pw / 1024.0 - mean * mean;
      purity = 10.0 * $log10((amp * amp / 2.0) / ((pw - amp * amp / 2.0) > 1.0e-6 ? (pw - amp * amp / 2.0) : 1.0e-6));
    end
  endtask

  // The feed: 0 RESET-AFTER, 1 TIMED, 2 RESET-BEFORE. w112 = the FM sample of byte 112's write.
  integer w112, t0, k, nb, n0, i;
  reg [7:0] s, s1;
  task automatic feed(input integer mode, input integer nbytes);
    begin
      ad_init(8'hFF);
      opx(8'h08, 8'h08);
      opx(8'h00, 8'h80);
      rec_n = 0; rec_on = 1; n0 = take_n; t0 = smp; w112 = -1;
      if (mode == 1) begin
        // lock: a write and a flag reset, BRDY at its take; byte k then half a period after slot k-1
        opx(8'h08, STREAM[0]); opx(8'h10, 8'h80);
        brdy_wait(s1, polls);
        t0 = smp;
        for (k = 1; k < nbytes; k = k + 1) begin
          while (smp < t0 + 4 + 8 * (k - 1)) @(negedge clk);
          if (k == 112) w112 = rec_n;
          opx(8'h08, STREAM[k]);
        end
      end
      else for (k = 0; k < nbytes; k = k + 1) begin
        brdy_wait(s1, polls);
        if (k == 112) w112 = rec_n;
        if (mode == 0) begin opx(8'h08, STREAM[k]); opx(8'h10, 8'h80); end
        else           begin opx(8'h10, 8'h80); opx(8'h08, STREAM[k]); end
      end
      repeat (40) @(posedge cen55);
      rec_on = 0;
      ad_stop;
    end
  endtask

  real fm_amp, fm_j0, fm_j8, ad_db, r_ad, r_fm;
  integer pk, pk0, pk8;
  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (400) @(negedge clk);
    opw(8'h29, 8'h80);

    // ==== b_idle ====
    ad_init(8'h00);
    st_at(166.0, s); expect_st("b_idle 01 idle, 166 ticks", s, 8'h08);
    opx(8'h10, 8'h80); st_at(12.0, s); expect_st("b_idle 03 flag reset, 12 ticks", s, 8'h08);
    opx(8'h10, 8'h08); opx(8'h10, 8'h80); st(s); expect_st("b_idle 04 masked", s, 8'h00);
    st_at(300.0, s); expect_st("b_idle 84 masked, 300 ticks on", s, 8'h00);
    opx(8'h10, 8'h00); st(s); expect_st("b_idle 05 unmasked", s, 8'h08);
    opx(8'h00, 8'h80); st(s); expect_st("b_idle 06 START", s, 8'h28);
    st_at(600.0, s); expect_st("b_idle 86 START, 600 ticks on", s, 8'h28);
    // ADPCMB2 reads tag 07 12 ticks after its flag reset (docs/probes/ADPCMB2-XE10.TXT
    // `X 10 80 @000909`, `R 07 28 @000915`): a clear shorter than that is not resolved.
    opx(8'h10, 8'h80); st_at(12.0, s); expect_st("b_idle 07 flag reset in playback, 12 ticks", s, 8'h28);
    opx(8'h10, 8'h08); opx(8'h10, 8'h80); st(s); expect_st("b_idle 08 masked", s, 8'h20);
    st_at(300.0, s); expect_st("b_idle 88 masked, 300 ticks on", s, 8'h20);
    opx(8'h10, 8'h00); st(s); expect_st("b_idle 09 unmasked", s, 8'h28);
    // cons flag reset only, 48 steps: BRDY at the first read, made 8 ticks after the reset as the
    // probe's first poll is (docs/probes/ADPCMB2-steps-XE10.txt `to BRDY 8-9 ticks, median 8`).
    nb = 0;
    for (k = 0; k < 48; k = k + 1) begin
      opx(8'h10, 8'h80); #(8.0 * TICK_NS); brdy_wait(s1, polls); if (polls != 1) nb = nb + 1;
    end
    $display("  cons reset-only: %0d of 48 steps waited (machine 0)", nb);
    if (nb != 0) fail("cons reset-only: a flag reset with no byte waiting cleared BRDY");
    opx(8'h00, 8'h00); st(s); expect_st("b_idle 0A stopped", s, 8'h0C);
    opx(8'h10, 8'h80); st_at(12.0, s); expect_st("b_idle 0B flag reset, 12 ticks", s, 8'h08);
    ad_stop;

    // ==== b_write ====
    ad_init(8'h00);
    opx(8'h00, 8'h80); st(s); expect_st("b_write 10 START", s, 8'h28);
    nb = 0;
    for (k = 0; k < 6; k = k + 1) begin
      opx(8'h08, 8'h08);
      for (i = 0; i < 14; i = i + 1) begin
        st_at((i == 0) ? 0.0 : (i < 7) ? 6.0 : (i == 7) ? 8.0 : (i == 8) ? 8.0 : (i == 9) ? 14.0 : (i == 13) ? 44.0 : 22.0, s);
        if (s[3] !== 1'b1) nb = nb + 1;
      end
    end
    $display("  tags 11-16: %0d of 84 reads after a data write found BRDY clear (machine 0)", nb);
    if (nb != 0) fail("a data write cleared BRDY (machine: 28 at every read 0-177 ticks after six writes)");
    // cons write only, 32 steps
    nb = 0;
    for (k = 0; k < 32; k = k + 1) begin
      opx(8'h08, 8'h08); brdy_wait(s1, polls); if (polls != 1) nb = nb + 1;
    end
    $display("  cons write-only: %0d of 32 steps waited (machine 0)", nb);
    if (nb != 0) fail("cons write-only: a data write cleared BRDY");
    // cons write then flag reset, 48 steps: each waits for the take, one step per 8 FM samples
    nb = 0;
    for (k = 0; k < 48; k = k + 1) begin
      opx(8'h08, 8'h08); opx(8'h10, 8'h80); brdy_wait(s1, polls);
      if (polls == 1) nb = nb + 1;
      if (k == 0) t0 = smp;
    end
    $display("  cons write-then-reset: %0d of 48 steps found BRDY at once (machine 0); %0d FM samples over 47 steps (machine 47 x 8)", nb, smp - t0);
    if (nb != 0) fail("cons write-then-reset: BRDY set before the take");
    if (smp - t0 < 47 * 8 - 1 || smp - t0 > 47 * 8 + 1) fail("cons write-then-reset: not one step per take (8 FM samples)");
    // cons flag reset then write, 48 steps: the step after a take finds BRDY at once, the next waits
    nb = 0;
    for (k = 0; k < 48; k = k + 1) begin
      opx(8'h10, 8'h80); opx(8'h08, 8'h08); brdy_wait(s1, polls);
      if (polls == 1) nb = nb + 1;
      if (k == 0) t0 = smp;
    end
    $display("  cons reset-then-write: %0d of 48 steps found BRDY at once; %0d FM samples over 47 steps (machine 47 x 4)", nb, smp - t0);
    if (nb < 23 || nb > 25) fail("cons reset-then-write: not every second step at once");
    if (smp - t0 < 47 * 4 - 5 || smp - t0 > 47 * 4 + 5) fail("cons reset-then-write: not two steps per take (4 FM samples a step)");
    ad_stop;
    if (take_gap_bad != 0) fail("a take not 8 FM samples after the one before it");

    // ==== the FM reference: channel 1, algorithm 7, one TL-0 carrier, 440 Hz, L+R ====
    opw(8'h27, 8'h00); opw(8'h28, 8'h00);
    for (k = 0; k < 4; k = k + 1) begin
      opw(8'h30 + 4 * k[7:0], 8'h01); opw(8'h40 + 4 * k[7:0], (k == 0) ? 8'h00 : 8'h7F);
      opw(8'h50 + 4 * k[7:0], 8'h1F); opw(8'h60 + 4 * k[7:0], 8'h00); opw(8'h70 + 4 * k[7:0], 8'h00);
      opw(8'h80 + 4 * k[7:0], 8'h0F); opw(8'h90 + 4 * k[7:0], 8'h00);
    end
    opw(8'hB0, 8'h07); opw(8'hB4, 8'hC0); opw(8'hA4, 8'h2A); opw(8'hA0, 8'h08);
    opw(8'h28, 8'hF0);
    repeat (100_000) @(posedge clk);
    pk = 0; pk0 = 0; pk8 = 0;
    for (k = 0; k < 400_000; k = k + 1) begin
      @(posedge clk);
      if (snd_l > pk) pk = snd_l;
      if (j0_l > pk0) pk0 = j0_l;
      if (j8_l > pk8) pk8 = j8_l;
    end
    fm_amp = pk; fm_j0 = pk0; fm_j8 = pk8;
    opw(8'h28, 8'h00);
    repeat (400_000) @(posedge clk);
    $display("  FM TL-0 carrier: peak %0d (select 000 at 0: %0d, at 8: %0d)", pk, pk0, pk8);

    // ==== RESET-AFTER ====
    feed(0, 256);
    nb = 0;
    i = n0;
    while (took[i % 4096] === 8'h08 && i < n0 + 2) i = i + 1;
    for (k = 0; k < 256; k = k + 1) if (took[(i + k) % 4096] !== STREAM[k]) nb = nb + 1;
    $display("  RESET-AFTER: %0d takes, %0d of 256 bytes not taken once in order", take_n - n0, nb);
    if (nb != 0) fail("RESET-AFTER: the unit did not take every byte once, in order");
    tone(0, w112 + 16);
    ad_db = 20.0 * $log10(amp / fm_amp);
    $display("  RESET-AFTER: tone %0.1f, purity %0.1f dB (machine +33.8), against the FM %0.2f dB (machine +5.77, arithmetic +5.92)", amp, purity, ad_db);
    if (purity < 20.0) fail("RESET-AFTER: the tone does not play clean");
    if (ad_db < 5.76 - 0.25 || ad_db > 5.76 + 0.25) fail("the ADPCM-B at level FF is not 5.76 dB over the FM TL-0 carrier");
    tone(1, w112 + 16); r_ad = amp;
    tone(2, w112 + 16); r_ad = 20.0 * $log10(amp / r_ad);
    r_fm = 20.0 * $log10(fm_j8 / fm_j0);
    $display("  select 000 at 8: ADPCM-B %0.3f dB, FM %0.3f dB", r_ad, r_fm);
    if (r_ad - r_fm > 0.03 || r_fm - r_ad > 0.03) fail("select 000 does not take the ADPCM-B down by the FM's step");
    if (r_ad < -15.28 - 0.33 || r_ad > -15.28 + 0.33) fail("select 000 at 8 is not the boards' step on the ADPCM-B (-15.28 +-0.33 dB)");

    // ==== TIMED ====
    feed(1, 256);
    tone(0, w112 + 16);
    $display("  TIMED: tone %0.1f, purity %0.1f dB (machine +33.8)", amp, purity);
    if (purity < 20.0) fail("TIMED: the tone does not play clean");

    // ==== RESET-BEFORE ====
    feed(2, NSTREAM);
    tone(0, w112 + 16);
    $display("  RESET-BEFORE: %0d takes for %0d bytes, purity %0.1f dB (machine -36.0)", take_n - n0, NSTREAM, purity);
    if (purity > 10.0) fail("RESET-BEFORE: the tone plays clean");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_ADPCMB_CPU: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_ADPCMB_CPU: FAIL (%0d errors)", errors);
  end

  initial begin
    #900_000_000;
    $fatal(1, "TB_PC9821_OPNA_ADPCMB_CPU: TIMEOUT");
  end
endmodule
