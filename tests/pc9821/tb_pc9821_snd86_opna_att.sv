`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SND86_OPNA_ATT: the PC-9801-86's 0xA466 select 000 attenuates the whole YM2608 output at the board's join and leaves the PCM alone, as on the Xe10: a 0xA466 write through pc9821_pcm86's own port (select 000, bits 3:0 the attenuation) sets the gain pc9821_opna's board mix (the FM and the SSG summed, standing in here as a sine on the join's YM2608 input) joins with, and that sine's level against the same sine at 00 lands on the captures' select-000 step for every attenuation 01..0E within that step's tolerance (both -86 boards, the FM and the SSG alike, docs/probes/PCMVOL2-steps-XE10-B1.txt and -B2.txt: the mean of the boards' FM/SSG means, the tolerance the larger of half the board-to-board difference, half each board's FM-SSG difference and each reading's half L/R difference: 01 -0.919 +- 0.007, 04 -5.305 +- 0.088, 08 -15.283 +- 0.320, 0C -28.108 +- 0.616, 0D -36.617 +- 0.763, 0E -63.995 +- 1.636 dB); 0F, where the captures reach the recording floor (-82.2 dB at the shallowest), must be live and no louder than -82.2 dB; the YM2608 output is unchanged within 0.01 dB by select 101 (A8, AF) and by every other select at F (2F, 4F, 6F, 8F, CF, EF), and the PCM is unchanged within 0.01 dB by select 000 at 08 and 0F (the captures' +0.000), with both channels (the right driven inverted) inside every band. Without the select-000 stage (the YM2608 output at unit gain whatever 0xA466 holds) every step fails.

// ==== WHERE THE EXPECTED VALUES COME FROM (never from this RTL) ====
// docs/probes/PCMVOL2-steps-XE10-B1.txt and -B2.txt (pcmvol2_decode.py on the Xe10's line-out
// recordings of docs/probes/PCMVOL2-XE10-B1.TXT / -B2.TXT): the FM and SSG columns of the select-000
// table and the other-selects table.
//
// ==== DUT ====
// pc9821_pcm86 (its 0xA466 decode) feeding pc9821_snd86_analog's two attenuation inputs; the YM2608
// and PCM words driven by the bench; the join's bus is read once per strobe.
//
// ==== STIMULUS ====
// 0xA466 writes on the pcm86 port; a 16384-sample sine on one input at a time (the YM2608 input at
// the analog stage's OPNA_PEAK, the PCM at 32767), period 64.37 samples, one word per analog strobe.
//
// ==== CHECKS ====
// CHK-1 select 000 at 01..0E: the YM2608 input's step inside the captures' band.
// CHK-2 0F: live and at most -82.2 dB.
// CHK-3 selects 101 and 001-111 at F leave the YM2608 input unchanged.
// CHK-4 select 000 at 08 and 0F leaves the PCM unchanged.
// CHK-5 the R channel (driven inverted) inside the same bands.

module tb_pc9821_snd86_opna_att;

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  reg  [15:0] io_addr = 0;
  reg         io_wr   = 0;
  reg  [7:0]  io_din  = 0;
  wire [7:0]  io_dout;
  wire        io_rd_wait, io_wr_wait, irq;
  wire signed [15:0] dac_l, dac_r;
  wire        [3:0]  att, att_opna;
  wire [15:0] dbg_count;

  reg  signed [19:0] opna_l = 0;
  reg  signed [15:0] pcm_l = 0;
  wire signed [19:0] sum_l, sum_r;

  pc9821_pcm86 #(.SYS_CLOCK_HZ(100_000_000)) pcm86 (
      .clk(clk), .reset(reset),
      .io_addr(io_addr), .io_wr(io_wr), .io_rd(1'b0), .io_din(io_din),
      .io_dout(io_dout), .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
      .snd_l(dac_l), .snd_r(dac_r), .snd_att(att), .snd_att_opna(att_opna), .irq(irq),
      .dbg_count(dbg_count),
      .buf_base(32'd0), .sdram_valid(), .sdram_ready(1'b0), .sdram_write(),
      .sdram_addr(), .sdram_din(), .sdram_dout(32'd0), .sdram_resp_valid(1'b0),
      .sdram_be(), .sdram_burstcount());

  wire signed [17:0] pcm_w = 18'(pcm_l), pcm_n = -18'(pcm_l);
  wire signed [19:0] opna_n = -opna_l;
  wire signed [19:0] out_l, out_r;
  reg cen = 1'b0;
  pc9821_snd86_analog ana (
      .clk(clk), .cen(cen), .pcm_a_l(pcm_w), .pcm_a_r(pcm_n), .pcm_b_l(pcm_w), .pcm_b_r(pcm_n),
      .pcm_phase(12'd0), .opna_l(opna_l), .opna_r(opna_n), .opna_att(att_opna), .pcm_att(att),
      .out_l(out_l), .out_r(out_r));

  // One analog strobe (sixteen clock enables, two cycles apart); the bus its join summed, read before
  // the strobe's edge replaces it (pc9821_snd86_analog s0, the line-out stage's input).
  reg signed [19:0] bus_l = 0, bus_r = 0;
  assign sum_l = bus_l;
  assign sum_r = bus_r;
  task automatic join_round();
    begin
      repeat (15) begin @(negedge clk); cen = 1'b1; @(negedge clk); cen = 1'b0; end
      bus_l = ana.s0_l; bus_r = ana.s0_r;
      @(negedge clk); cen = 1'b1; @(negedge clk); cen = 1'b0;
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

  // docs/probes/PCMVOL2-steps-XE10-B1.txt and -B2.txt, select 000, FM and SSG: mean and tol, 01..0E.
  real STEP_DB [0:15] = '{0.0, -0.919, -2.077, -3.519, -5.305, -7.417, -9.765, -12.368,
                          -15.283, -18.351, -21.485, -24.715, -28.108, -36.617, -63.995, 0.0};
  real STEP_TOL [0:15] = '{0.0, 0.007, 0.030, 0.082, 0.088, 0.100, 0.195, 0.300,
                           0.320, 0.347, 0.468, 0.595, 0.616, 0.763, 1.636, 0.0};
  localparam real F_CEIL_DB = -82.171;

  localparam integer NSAMP = 16384;
  localparam real    PERIOD = 64.37;
  // The strobes from a word to the bus: the YM2608's join round (2); the PCM's strobe, its post-filter
  // round and the join's round (3).
  localparam integer LAT = 3;

  localparam integer SETTLE = 8192;   // strobes: an eased 0xA466 gain change settles exactly (tb_pc9821_snd86_vstep)
  real    amp_l, amp_r;
  integer n_nz;
  real    s [0:NSAMP+LAT];
  // which = 0: the YM2608 input carries the sine; 1: the PCM input.
  task automatic measure(input integer which);
    integer n, lat;
    real    pl, pr, ss, v;
    begin
      repeat (SETTLE) join_round();
      pl = 0.0; pr = 0.0; ss = 0.0; n_nz = 0;
      lat = (which == 0) ? 2 : 3;
      for (n = 0; n < NSAMP + LAT; n = n + 1) begin
        join_round();
        s[n] = $sin(2.0 * 3.14159265358979 * n / PERIOD);
        v = ((which == 0) ? real'(ana.OPNA_PEAK) : 32767.0) * s[n];
        if (which == 0) opna_l = 20'((v >= 0.0) ? $rtoi(v + 0.5) : -$rtoi(-v + 0.5));
        else            pcm_l  = 16'((v >= 0.0) ? $rtoi(v + 0.5) : -$rtoi(-v + 0.5));
        if (n >= LAT) begin
          if ($isunknown({sum_l, sum_r})) fail("the join output is X");
          pl = pl + sum_l * s[n - lat];
          pr = pr - sum_r * s[n - lat];
          ss = ss + s[n - lat] * s[n - lat];
          if (sum_l != 0 && sum_l != -1) n_nz = n_nz + 1;
        end
      end
      @(negedge clk);
      opna_l = 0; pcm_l = 0;
      repeat (4) @(negedge clk);
      amp_l = pl / ss;
      amp_r = pr / ss;
    end
  endtask

  // A non-positive amplitude (a sign error) reads -999 dB.
  function automatic real db(input real a, input real ref_a);
    db = (a > 0.0 && ref_a > 0.0) ? 20.0 * $log10(a / ref_a) : -999.0;
  endfunction

  function automatic bit in_band(input real v, input real centre, input real tol);
    in_band = (v >= centre - tol) && (v <= centre + tol);
  endfunction

  real o0_l, o0_r, p0_l, p0_r, sl, sr;
  integer k, sel, step;
  initial begin
    repeat (5) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (20) @(negedge clk);

    port_write(16'h0A466, 8'hA0);
    port_write(16'h0A466, 8'h00);
    measure(0);
    o0_l = amp_l; o0_r = amp_r;
    measure(1);
    p0_l = amp_l; p0_r = amp_r;
    $display("  00: YM2608 amplitude L %0.2f R %0.2f, PCM L %0.2f R %0.2f", o0_l, o0_r, p0_l, p0_r);
    if (o0_l < 60000.0 || o0_r < 60000.0) fail("the YM2608 input does not reach the join at 00");

    // ==== CHECKS ====
    for (k = 1; k < 16; k = k + 1) begin
      port_write(16'h0A466, {4'h0, k[3:0]});
      measure(0);
      sl = db(amp_l, o0_l); sr = db(amp_r, o0_r);
      if (k < 15) begin
        $display("  0%X: L %8.3f R %8.3f dB; capture %8.3f +- %0.3f", k[3:0], sl, sr, STEP_DB[k], STEP_TOL[k]);
        if (!in_band(sl, STEP_DB[k], STEP_TOL[k]) || !in_band(sr, STEP_DB[k], STEP_TOL[k])) begin
          $display("FAIL CHK-1: 0%X reads L %0.3f R %0.3f dB, the capture %0.3f +- %0.3f", k[3:0], sl, sr,
                   STEP_DB[k], STEP_TOL[k]);
          errors = errors + 1;
        end
      end else begin
        $display("  0F: L %0.1f R %0.1f dB (amplitude %0.2f LSB), %0d samples past -1..0; capture at most %0.1f dB",
                 sl, sr, amp_l, n_nz, F_CEIL_DB);
        if (sl > F_CEIL_DB || sr > F_CEIL_DB || n_nz == 0)
          fail("CHK-2 0F is not a live level at or under the captures' floor-limited -82.2 dB");
      end
      if (k == 8 || k == 15) begin
        measure(1);
        sl = db(amp_l, p0_l); sr = db(amp_r, p0_r);
        $display("  0%X: PCM L %0.4f R %0.4f dB against 00", k[3:0], sl, sr);
        if (!in_band(sl, 0.0, 0.01) || !in_band(sr, 0.0, 0.01)) fail("CHK-4 select 000 changes the PCM");
      end
    end

    port_write(16'h0A466, 8'h00);
    for (sel = 1; sel < 8; sel = sel + 1) begin
      port_write(16'h0A466, {sel[2:0], 5'h0F});
      for (step = 0; step < ((sel == 5) ? 2 : 1); step = step + 1) begin
        if (step == 1) port_write(16'h0A466, 8'hA8);
        measure(0);
        sl = db(amp_l, o0_l); sr = db(amp_r, o0_r);
        $display("  select %0d (%s): YM2608 L %0.4f R %0.4f dB against 00", sel,
                 (sel == 5) ? ((step == 0) ? "AF" : "A8") : "xF", sl, sr);
        if (!in_band(sl, 0.0, 0.01) || !in_band(sr, 0.0, 0.01)) begin
          $display("FAIL CHK-3: a write to select %0d changes the YM2608 output", sel);
          errors = errors + 1;
        end
      end
    end

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_SND86_OPNA_ATT: FAIL (%0d errors)", errors);
    $display("TB_PC9821_SND86_OPNA_ATT: PASS");
    $finish;
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_SND86_OPNA_ATT: watchdog expired");
  end
endmodule
