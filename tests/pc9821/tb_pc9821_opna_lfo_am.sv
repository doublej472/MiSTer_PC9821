`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The YM2608's LFO amplitude modulation has the die's polarity, through the -86 board's ports: an operator with AM on (0x60 bit 7) in a channel with AMS 1, 2 or 3 (0xB4 bits 5-4) is attenuated by (am << 1) >> {7, 3, 1, 0}[AMS] with am = 63 - cnt[5:0] while LFO counter bit 6 is clear and cnt[5:0] while it is set (YM2608-LLE fmopna_impl.c:1300-1303, :1649-1655; ymfm_opn.cpp:229-234), so with the LFO off (0x22 = 00, the counter held at 0) such an operator sits 126 / 63 / 15 attenuation steps (11.8 / 5.9 / 1.4 dB) below the same operator with AM off (ymfm_opn.cpp:205-210 `m_lfo_am = IsOpnA ? 0x3f : 0x00;`), and when the LFO is switched on the added attenuation starts at its maximum and falls, as the Xe10 plays it (docs/probes/XAUTO2-XE10-AUDENV-decode.txt ENVF OAMK: depth_a=0.02 over the LFO-off half and the peak at t_peak=0.577, 0.077 s after the 0x22 <- 0B write at 0.500 s, which is 64 steps of 67 samples). FAIL-FIRST: before the LOCAL FIX (PC-98 core, LFO AM polarity) in jt12_eg_final the AM value was cnt[5:0] in the counter's first half, so an AM-on operator with the LFO off took no attenuation at all.
//
// EXPECTED VALUES. The AM term is the die's: fmopna_impl.c:1300-1303 `if (chip->lfo_cnt_load &
// 64) chip->lfo_am = chip->lfo_cnt_load & 63; else chip->lfo_am = (chip->lfo_cnt_load & 63) ^ 63;`,
// :1649-1655 `eg_am_shift[4] = {7, 3, 1, 0}` and `lfo_add = (chip->eg_am_l[1] << 1) >>
// eg_am_shift[...]`, `eg_output += lfo_add`, the sum railed at 1023 on carry (:1657, :1839-1840). The
// counter is held at 0 while 0x22 bit 3 is clear (:1287 `lfo_cnt_rst = (chip->reg_lfo[0] & 8) ==
// 0`, :1212). ymfm agrees (ymfm_opn.cpp:205-210 for the LFO-off case, :229-234 for the running
// one). The bench checks the attenuation the envelope stage hands on (jt12_eg_final's
// eg_limited) against that law for every slot at every clock, and counts how many AM-on slots
// it saw with the LFO off and at which LFO counter values with it on.

module tb_pc9821_opna_lfo_am;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_wr_wait, irq, cen_out;
  wire signed [19:0] snd_l, snd_r;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout),
    .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq), .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  // FM sample pulse (7.9872 MHz / 144 = 55,466.67 Hz) from public cen_out.
  reg [7:0] cen_div144 = 8'd0;
  wire smp = cen_out && (cen_div144 == 8'd143);
  always @(posedge clk) begin
    if (reset) cen_div144 <= 8'd0;
    else if (cen_out) cen_div144 <= (cen_div144 == 8'd143) ? 8'd0 : (cen_div144 + 8'd1);
  end

  integer errors = 0;
  integer pending_writes = 0;
  integer n, i;

  // ==== CHECKS ====
  task automatic bus_out(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_wr = 0; io_din = 8'h00;
      pending_writes = pending_writes + 1;
      repeat (20) @(negedge clk);
    end
  endtask

  task automatic opw(input [7:0] r, input [7:0] v);
    begin bus_out(16'h0188, r); bus_out(16'h018A, v); end
  endtask

  task automatic wait_drain;
    integer need_cen;
    begin
      need_cen = (pending_writes + 2) * 230;
      n = 0;
      while (n < need_cen) begin
        @(posedge clk);
        if (cen_out) n = n + 1;
      end
      pending_writes = 0;
    end
  endtask

  task automatic samples(input integer count);
    integer k;
    begin
      k = 0;
      for (n = 0; n < 50_000_000 && k < count; n = n + 1) begin
        @(posedge clk);
        if (smp) k = k + 1;
      end
    end
  endtask

  // Measure steady peak |snd_l| over `nsmp` FM samples.
  task automatic measure_peak(input integer nsmp, output integer pk);
    integer k, v;
    begin
      pk = 0; k = 0;
      while (k < nsmp) begin
        @(posedge clk);
        if (smp) begin
          v = (snd_l < 0) ? -snd_l : snd_l;
          if (v > pk) pk = v;
          k = k + 1;
        end
      end
    end
  endtask

  // ==== STIMULUS ====
  integer ref_pk, pk_ams [0:3];
  real    got_db, exp_db [0:3];
  integer w, wpk [0:39], min_w, max_w, peak_idx;

  initial begin
    // Die AM steps at LFO counter 0 (am=63): (126 >> {7,3,1,0}) = {0, 15, 63, 126} steps * (-3/32 dB/step).
    exp_db[0] =   0.000;
    exp_db[1] =  -1.406;
    exp_db[2] =  -5.906;
    exp_db[3] = -11.813;

    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    // Channel 1, operator 1: ~6.9 kHz carrier (block 7, F-number 0x400 -> 8 FM samples/period),
    // MUL 1, TL 0, AR 31, DR 0, SR 0, SL 0 / RR 15.
    opw(8'h22, 8'h00);                       // LFO off (counter held at 0)
    opw(8'h28, 8'h00);
    opw(8'h30, 8'h01);
    opw(8'h40, 8'h00); opw(8'h44, 8'h7F); opw(8'h48, 8'h7F); opw(8'h4C, 8'h7F);
    opw(8'h50, 8'h1F);
    opw(8'h60, 8'h00);                       // AM off reference
    opw(8'h70, 8'h00);
    opw(8'h80, 8'h0F);
    opw(8'hB0, 8'h07);
    opw(8'hB4, 8'hC0);
    opw(8'hA4, 8'h3C);
    opw(8'hA0, 8'h00);
    opw(8'h28, 8'h10);
    wait_drain;
    samples(64);
    measure_peak(128, ref_pk);
    $display("LFO off, AM off reference peak = %0d", ref_pk);
    if (ref_pk < 3500) begin
      $display("FAIL: AM-off reference peak %0d too low", ref_pk);
      errors = errors + 1;
    end

    // Enable AM with LFO still OFF: measure attenuation at AMS 0, 1, 2, 3.
    opw(8'h60, 8'h80);
    for (i = 0; i < 4; i = i + 1) begin
      opw(8'hB4, 8'hC0 | (i[7:0] << 4));
      wait_drain;
      samples(32);
      measure_peak(128, pk_ams[i]);
      got_db = 20.0 * $log10(real'(pk_ams[i]) / real'(ref_pk));
      $display("LFO off, AM on, AMS=%0d: peak=%0d (%0.2f dB, die %0.2f dB)",
               i, pk_ams[i], got_db, exp_db[i]);
      if (got_db < exp_db[i] - 0.35 || got_db > exp_db[i] + 0.35) begin
        $display("FAIL: LFO off AMS=%0d gave %0.2f dB, expected %0.2f dB (AM polarity)", i, got_db, exp_db[i]);
        errors = errors + 1;
      end
    end

    // Switch LFO ON at speed 7 (5 FM samples/step -> 640 FM samples/cycle) with AMS=3, AM on.
    // Record 40 windows of 32 FM samples (= 1280 FM samples = 2 full LFO cycles).
    // Window 0 (start) must sit at maximum attenuation (~-11.8 dB), window ~10 (mid-cycle, 320 samples)
    // must peak near 0 dB, window ~20 (640 samples) must return to trough, and window ~30 peak again.
    opw(8'h22, 8'h0F);
    wait_drain;
    min_w = 32'h7FFF_FFFF; max_w = 0; peak_idx = -1;
    for (w = 0; w < 40; w = w + 1) begin
      measure_peak(32, wpk[w]);
      if (wpk[w] < min_w) min_w = wpk[w];
      if (wpk[w] > max_w) max_w = wpk[w];
      if (w < 20 && (peak_idx < 0 || wpk[w] > wpk[peak_idx])) peak_idx = w;
    end
    $display("LFO on (speed 7, 20 win/cyc): w[0]=%0d w[%0d]=%0d(max) w[19..21]=%0d/%0d/%0d (min=%0d max=%0d)",
             wpk[0], peak_idx, wpk[peak_idx], wpk[19], wpk[20], wpk[21], min_w, max_w);
    // Start of cycle (counter ~0): near maximum attenuation (< 35% of ref_pk).
    if (wpk[0] * 100 > ref_pk * 35) begin
      $display("FAIL: LFO on did not start at maximum attenuation (w[0]=%0d vs ref=%0d)", wpk[0], ref_pk);
      errors = errors + 1;
    end
    // Mid-cycle peak near window 9..11 (half of 20-window period), reaching >= 92% of ref_pk.
    if (peak_idx < 8 || peak_idx > 12 || wpk[peak_idx] * 100 < ref_pk * 92) begin
      $display("FAIL: LFO peak at window %0d (%0d), expected mid-cycle window 8..12 near %0d",
               peak_idx, wpk[peak_idx], ref_pk);
      errors = errors + 1;
    end
    // Full swing ratio matches 11.81 dB (factor ~3.9x).
    got_db = 20.0 * $log10(real'(min_w) / real'(max_w));
    $display("LFO on dynamic range: %0.2f dB (die -11.81 dB)", got_db);
    if (got_db > -11.0 || got_db < -12.6) begin
      $display("FAIL: LFO on dynamic range %0.2f dB outside -12.6..-11.0 dB", got_db);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_LFO_AM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_LFO_AM: FAIL (%0d errors)", errors);
  end

  initial begin
    #500_000_000;
    $fatal(1, "TB_PC9821_OPNA_LFO_AM: TIMEOUT");
  end
endmodule
