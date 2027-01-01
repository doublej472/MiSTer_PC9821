`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SND86_ATT_LAW: the PC-9801-86 PCM's 0xA466 attenuation law matches the Xe10's line out: a 0xA466 write through pc9821_pcm86's own port (select 101, bits 3:0 the attenuation) sets the gain the PCM joins with at the join in pc9821_snd86_analog, and a full-scale sine's level at the join's output, against the same sine at A0, lands on the captures' step for every attenuation A1..AE within that step's tolerance (two -86 boards in the Xe10, docs/probes/PCMVOL-steps-XE10.txt and PCMVOL-steps-XE10-board2.txt: the mean of the boards' L/R means, the tolerance the larger of half the board-to-board difference and each board's own: A1 -0.913 +- 0.009, A4 -5.280 +- 0.127, A8 -15.235 +- 0.323, AC -28.075 +- 0.524, AD -36.407 +- 0.709, AE -63.942 +- 1.336 dB); AF (-88.653 dB, a 0.88 LSB peak) is below one LSB of the 16-bit DAC word's scale, so its output must be a live sub-LSB signal (only the values -1 and 0, both present), neither silence nor a step that reaches a full LSB; bit 4 does not change the level (B0 = A0, B8 = A8 within 0.01 dB, the capture's +0.001/+0.003) and a write to any other line select (0F, 2F, 4F, 6F, 8F, CF, EF) leaves the PCM's level unchanged (the capture's +0.00 dB; select 000's effect on the FM is not modelled). NP2kai's linear law (A8 -6.62 dB) fails every step.

// ==== WHERE THE EXPECTED VALUES COME FROM (never from this RTL) ====
// docs/probes/PCMVOL-steps-XE10-board2.txt, its two-board table (the mean of the two -86 boards
// and its tolerance), from pcmvol_decode.py on the Xe10's line-out recordings of
// docs/probes/PCMVOL-XE10.TXT; the bit 4 rows and the line-select rows of both.
//
// ==== DUT ====
// pc9821_pcm86 (its 0xA466 decode and attenuation register) feeding pc9821_snd86_analog's PCM
// attenuation input; the PCM DAC word is driven by the bench (both hold points), the YM2608 input held
// at 0; the join's bus is read once per strobe.
//
// ==== STIMULUS ====
// 0xA466 writes on the pcm86 port; a 16384-sample sine, peak 32767, period 64.37 samples (not a
// divisor of the run, so the 16-bit floor's error averages out), one word per analog strobe.
//
// ==== CHECKS ====
// CHK-1 each step A1..AE against A0 inside the capture's model +- tol.
// CHK-2 AF a live sub-LSB signal: only -1 and 0 at the output, both present.
// CHK-3 bit 4 ignored: B0 = A0 and B8 = A8 within 0.01 dB.
// CHK-4 the other line selects leave the PCM's level unchanged within 0.01 dB.
// CHK-5 the R channel, driven with the inverted word, inside the same bands (CHK-1, CHK-3, CHK-4).

module tb_pc9821_snd86_att_law;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  reg  [15:0] io_addr = 0;
  reg         io_wr   = 0;
  reg  [7:0]  io_din  = 0;
  wire [7:0]  io_dout;
  wire        io_wr_wait, irq;
  wire signed [15:0] dac_l, dac_r;
  wire        [3:0]  att;
  wire [15:0] dbg_count;

  reg  signed [15:0] pcm_l = 0, pcm_r = 0;
  wire signed [19:0] sum_l, sum_r;

  pc9821_pcm86 #(.SYS_CLOCK_HZ(100_000_000)) pcm86 (
      .clk(clk), .reset(reset), .soft_reset(1'b0),
      .reg_sel(io_addr[3:1]), .io_wr(io_wr), .io_din(io_din),
      .io_dout(io_dout), .io_wr_wait(io_wr_wait),
      .snd_l(dac_l), .snd_r(dac_r), .snd_att(att), .irq(irq), .dbg_count(dbg_count),
      .mem_valid(), .mem_ready(1'b0), .mem_write(),
      .mem_addr(), .mem_wdata(), .mem_rdata(8'd0), .mem_resp_valid(1'b0));

  wire signed [17:0] pcm_rn = -18'(pcm_r);
  wire signed [19:0] out_l, out_r;
  reg cen = 1'b0;
  pc9821_snd86_analog ana (
      .clk(clk), .cen(cen), .pcm_a_l(18'(pcm_l)), .pcm_a_r(pcm_rn), .pcm_b_l(18'(pcm_l)), .pcm_b_r(pcm_rn),
      .pcm_phase(12'd0), .opna_l(20'sd0), .opna_r(20'sd0), .opna_att(4'h0), .pcm_att(att),
      .out_l(out_l), .out_r(out_r));

  // One analog strobe (sixteen clock enables, two cycles apart = 32 clks >= 28-clk pipeline latency).
  assign sum_l = out_l;
  assign sum_r = out_r;
  task automatic join_round();
    begin
      repeat (16) begin @(negedge clk); cen = 1'b1; @(negedge clk); cen = 1'b0; end
    end
  endtask

  integer errors = 0;
  task automatic fail(input [8*200-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic port_write(input [15:0] addr, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = addr; io_din = data; io_wr = 1'b1;
      @(negedge clk);
      io_wr = 1'b0;
      repeat (4) @(negedge clk);
    end
  endtask

  // docs/probes/PCMVOL-steps-XE10-board2.txt, the two-board table: mean and tol, A0..AF.
  real STEP_DB [0:15] = '{0.0, -0.913, -2.064, -3.500, -5.280, -7.376, -9.721, -12.317,
                          -15.235, -18.309, -21.450, -24.691, -28.075, -36.407, -63.942, -88.653};
  real STEP_TOL [0:15] = '{0.021, 0.009, 0.050, 0.108, 0.127, 0.144, 0.225, 0.316,
                           0.323, 0.332, 0.432, 0.532, 0.524, 0.709, 1.336, 1.288};

  localparam integer NSAMP = 16384;
  localparam real    PERIOD = 64.37;
  localparam integer LAT = 128;  // settle the analog line-out IIR filter before measuring

  // One sine run; returns each channel's quadrature amplitude and the output's range.
  localparam integer SETTLE = 8192;   // strobes: an eased 0xA466 gain change settles exactly (tb_pc9821_snd86_vstep)
  real    amp_l, amp_r;
  integer min_l, max_l, n_neg_l, n_zero_l;
  task automatic measure();
    integer n;
    real    sl_sin, sl_cos, sr_sin, sr_cos, ss, cc, ph, sv, cv, v;
    begin
      repeat (SETTLE) join_round();
      sl_sin = 0.0; sl_cos = 0.0; sr_sin = 0.0; sr_cos = 0.0; ss = 0.0; cc = 0.0;
      min_l = 1 << 20; max_l = -(1 << 20); n_neg_l = 0; n_zero_l = 0;
      for (n = 0; n < NSAMP + LAT; n = n + 1) begin
        join_round();
        ph = 2.0 * 3.14159265358979 * n / PERIOD;
        sv = $sin(ph);
        cv = $cos(ph);
        v = 32767.0 * sv;
        pcm_l = 16'((v >= 0.0) ? $rtoi(v + 0.5) : -$rtoi(-v + 0.5));
        pcm_r = pcm_l;
        if (n >= LAT) begin
          if ($isunknown({sum_l, sum_r})) fail("the analog output is X");
          sl_sin = sl_sin + sum_l * sv;
          sl_cos = sl_cos + sum_l * cv;
          sr_sin = sr_sin + sum_r * sv;
          sr_cos = sr_cos + sum_r * cv;
          ss = ss + sv * sv;
          cc = cc + cv * cv;
          if (sum_l < min_l) min_l = sum_l;
          if (sum_l > max_l) max_l = sum_l;
          if (sum_l < 0) n_neg_l = n_neg_l + 1;
          if (sum_l == 0) n_zero_l = n_zero_l + 1;
        end
      end
      @(negedge clk);
      pcm_l = 0; pcm_r = 0;
      repeat (4) @(negedge clk);
      amp_l = $sqrt((sl_sin / ss) * (sl_sin / ss) + (sl_cos / cc) * (sl_cos / cc));
      amp_r = $sqrt((sr_sin / ss) * (sr_sin / ss) + (sr_cos / cc) * (sr_cos / cc));
      // Right channel is driven inverted; verify opposite phase.
      if (sl_sin * sr_sin + sl_cos * sr_cos > 0.0) amp_r = -amp_r;
    end
  endtask

  // A non-positive amplitude (a sign error) reads -999 dB.
  function automatic real db(input real a, input real ref_a);
    db = (a > 0.0 && ref_a > 0.0) ? 20.0 * $log10(a / ref_a) : -999.0;
  endfunction

  function automatic bit in_band(input real v, input real centre, input real tol);
    in_band = (v >= centre - tol) && (v <= centre + tol);
  endfunction

  real a0_l, a0_r, a8_l, a8_r, sl, sr;
  integer k, sel;
  initial begin
    repeat (5) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (20) @(negedge clk);

    port_write(16'h0A466, 8'hA0);
    measure();
    a0_l = amp_l; a0_r = amp_r;
    $display("  A0: amplitude L %0.2f R %0.2f (the DAC peak 32767 at 93/128 is 23808)", a0_l, a0_r);
    if (a0_l < 1000.0 || a0_r < 1000.0) fail("A0 has no level");

    // ==== CHECKS ====
    for (k = 1; k < 16; k = k + 1) begin
      port_write(16'h0A466, 8'hA0 | k[7:0]);
      measure();
      if (k == 8) begin a8_l = amp_l; a8_r = amp_r; end
      if (k < 15) begin
        sl = db(amp_l, a0_l); sr = db(amp_r, a0_r);
        $display("  A%X: L %8.3f R %8.3f dB; capture %8.3f +- %0.3f", k[3:0], sl, sr, STEP_DB[k], STEP_TOL[k]);
        if (!in_band(sl, STEP_DB[k], STEP_TOL[k]) || !in_band(sr, STEP_DB[k], STEP_TOL[k])) begin
          $display("FAIL CHK-1: A%X reads L %0.3f R %0.3f dB, the capture %0.3f +- %0.3f", k[3:0], sl, sr,
                   STEP_DB[k], STEP_TOL[k]);
          errors = errors + 1;
        end
      end else begin
        $display("  AF: output range %0d..%0d, %0d negative, %0d zero of %0d (capture %0.3f dB, peak %0.3f LSB)",
                 min_l, max_l, n_neg_l, n_zero_l, NSAMP, STEP_DB[k],
                 32767.0 * (93.0 / 128.0) * (10.0 ** (STEP_DB[k] / 20.0)));
        if (min_l != -1 || max_l != 0 || n_neg_l == 0 || n_zero_l == 0)
          fail("CHK-2 AF is not a live sub-LSB signal (only -1 and 0, both present)");
      end
    end

    port_write(16'h0A466, 8'hB0);
    measure();
    sl = db(amp_l, a0_l);
    $display("  B0: %0.4f dB against A0", sl);
    if (!in_band(sl, 0.0, 0.01) || !in_band(db(amp_r, a0_r), 0.0, 0.01))
      fail("CHK-3 bit 4 changes the level at B0");
    port_write(16'h0A466, 8'hB8);
    measure();
    sl = db(amp_l, a8_l);
    $display("  B8: %0.4f dB against A8", sl);
    if (!in_band(sl, 0.0, 0.01) || !in_band(db(amp_r, a8_r), 0.0, 0.01))
      fail("CHK-3 bit 4 changes the level at B8");

    port_write(16'h0A466, 8'hA0);
    for (sel = 0; sel < 8; sel = sel + 1) begin
      if (sel != 5) begin
        port_write(16'h0A466, {sel[2:0], 5'h0F});
        measure();
        sl = db(amp_l, a0_l); sr = db(amp_r, a0_r);
        $display("  select %0d (%02x): PCM L %0.4f R %0.4f dB against A0", sel, {sel[2:0], 5'h0F}, sl, sr);
        if (!in_band(sl, 0.0, 0.01) || !in_band(sr, 0.0, 0.01)) begin
          $display("FAIL CHK-4: a write to select %0d changes the PCM's level", sel);
          errors = errors + 1;
        end
      end
    end

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_SND86_ATT_LAW: FAIL (%0d errors)", errors);
    $display("TB_PC9821_SND86_ATT_LAW: PASS");
    $finish;
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_SND86_ATT_LAW: watchdog expired");
  end
endmodule
