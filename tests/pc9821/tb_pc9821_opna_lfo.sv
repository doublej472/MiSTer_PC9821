`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The YM2608 hardware LFO's rate, as the Xe10 plays it (docs/probes/XAUTO2-XE10-AUDENV.TXT ENVF OAM0-OAM7 and OPM7, decoded in docs/probes/XAUTO2-XE10-AUDENV-decode.txt): with 0x22 = 08|n written through the -86 board's ports, every one of 128 consecutive LFO steps lasts exactly 108, 77, 71, 67, 62, 44, 8, 5 chip samples at speeds 0-7 (YM2608-LLE fmopna_impl.c:1274-1282), a 128-step cycle lasts 128 times that, and the cycle's rate in time is within 1.5 % of the machine's 4.04, 5.63, 6.12, 6.48, 6.97, 9.79, 54.20 and 86.62 Hz.
//
// EXPECTED VALUES. Samples per step N: the die's LFO prescaler, YM2608-LLE fmopna_impl.c:1274-1282
// (lfo_cycles {108, 77, 71, 67, 62, 44, 8, 5}: the subcounter resets at the internal cycle after it
// matches N, so a step is N samples), concurring with ymfm_opn.cpp:216-226 (lfo_max_count 109..6
// with the "0x101 - subcount" off-by-one, 108..5 samples). Rates: the Xe10's line out,
// docs/probes/XAUTO2-XE10-AUDENV-decode.txt ENVF OAM0-OAM7 rate= (OPM7 86.67); 128 steps per
// cycle at fs = 7987200 / 144 Hz gives 4.01-86.67 Hz for those N.

module tb_pc9821_opna_lfo;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_wr_wait, irq;
  wire signed [19:0] snd_l, snd_r;

  // ==== DUT ====
  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .io_addr(io_addr), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout),
    .io_rd_wait(io_rd_wait), .io_wr_wait(io_wr_wait),
    .extend(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  // One chip sample: the enable the LFO counts on.
  wire       smp = dut.u_opna.u_jt08.u_jt12.clk_en && dut.u_opna.u_jt08.u_jt12.zero;
  wire [6:0] lfo = dut.u_opna.u_jt08.u_jt12.gen_lfo.u_lfo.lfo_mod;

  integer errors = 0;
  integer n, sp, k, cnt, total, bad_steps;
  integer step_n [0:7];
  real    cap_hz [0:7];
  real    t0, t1, hz;
  reg [6:0] prev;
  reg       stuck = 0;

  initial begin
    step_n[0] = 108; step_n[1] = 77; step_n[2] = 71; step_n[3] = 67;
    step_n[4] = 62;  step_n[5] = 44; step_n[6] = 8;  step_n[7] = 5;
    cap_hz[0] = 4.04;  cap_hz[1] = 5.63; cap_hz[2] = 6.12;  cap_hz[3] = 6.48;
    cap_hz[4] = 6.97;  cap_hz[5] = 9.79; cap_hz[6] = 54.20; cap_hz[7] = 86.62;
  end

  // ==== CHECKS ====
  task automatic bus_out(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk);
      while (io_wr_wait) @(negedge clk);
      io_wr = 0; io_din = 8'h00;
      repeat (20) @(negedge clk);
    end
  endtask

  task automatic opw(input [7:0] r, input [7:0] v);
    begin bus_out(16'h0188, r); bus_out(16'h018A, v); end
  endtask

  task automatic wait_drain;
    begin
      n = 0;
      while ((dut.wrq_cnt != 0 || dut.dr_state != 2'd0) && n < 2_000_000) begin
        @(posedge clk); n = n + 1;
      end
      if (n >= 2_000_000) begin
        $display("FAIL: the OPNA write queue never drained @ %0t", $time);
        errors = errors + 1;
      end
    end
  endtask

  // Samples counted at each negedge (the enable for the next rising edge); a step ends at the
  // edge that moves lfo_mod, which the incrementing sample is counted into.
  task automatic next_step(output integer samples);
    begin
      samples = 0;
      prev = lfo;
      n = 0;
      forever begin
        if (smp) samples = samples + 1;
        @(negedge clk);
        if (lfo != prev) break;
        n = n + 1;
        if (n > 200_000) begin
          $display("FAIL: speed %0d: lfo_mod does not move @ %0t", sp, $time);
          errors = errors + 1;
          stuck = 1;
          break;
        end
      end
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    for (sp = 0; sp < 8; sp = sp + 1) begin
      opw(8'h22, 8'h00);
      opw(8'h22, 8'h08 | sp[7:0]);
      wait_drain;
      @(negedge clk);
      next_step(cnt);              // the partial step the write landed in
      if (stuck) break;
      t0 = $realtime;
      total = 0; bad_steps = 0;
      for (k = 0; k < 128; k = k + 1) begin
        next_step(cnt);
        total = total + cnt;
        if (cnt != step_n[sp]) begin
          if (bad_steps < 3)
            $display("FAIL: speed %0d step %0d lasts %0d samples, the Xe10's %0d @ %0t", sp, k, cnt, step_n[sp], $time);
          bad_steps = bad_steps + 1;
        end
      end
      t1 = $realtime;
      hz = 1.0e9 / (t1 - t0);
      $display("speed %0d: 128 steps = %0d samples (%0d steps off N=%0d), %0.3f Hz (Xe10 %0.2f Hz)",
               sp, total, bad_steps, step_n[sp], hz, cap_hz[sp]);
      if (bad_steps != 0) errors = errors + 1;
      if (total != 128 * step_n[sp]) begin
        $display("FAIL: speed %0d: a 128-step cycle lasts %0d samples, the Xe10's %0d", sp, total, 128 * step_n[sp]);
        errors = errors + 1;
      end
      if (hz < cap_hz[sp] * 0.985 || hz > cap_hz[sp] * 1.015) begin
        $display("FAIL: speed %0d: %0.3f Hz is outside 1.5 %% of the Xe10's %0.2f Hz", sp, hz, cap_hz[sp]);
        errors = errors + 1;
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_LFO: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_LFO: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_OPNA_LFO: TIMEOUT");
  end
endmodule
