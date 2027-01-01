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
  integer n, sp, total;
  integer step_n [0:7];
  real    cap_hz [0:7];
  real    t0, t1, hz;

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

  // Measure the AM modulation cycle on public snd_l: an ~6.9 kHz carrier modulated by AMS=3
  // swings its envelope smoothly between ~1050 (-11.8 dB) and ~4095 (0 dB). Detect consecutive
  // rising crossings of mid-level (2500, hysteresis 1800..3200) over `ncycles` LFO periods.
  task automatic measure_lfo_cycle(input integer ncycles, output integer smp_per_cyc, output real got_hz);
    integer w_idx, w_pk, s_cnt, s0, s1, xings, armed, cur, max_s;
    begin
      max_s = (ncycles + 2) * 128 * step_n[sp] + 2000;
      s_cnt = 0; xings = 0; armed = 0; w_idx = 0; w_pk = 0; s0 = 0; s1 = 0;
      t0 = 0.0; t1 = 0.0;
      while (xings <= ncycles && s_cnt < max_s) begin
        @(posedge clk);
        if (smp) begin
          s_cnt = s_cnt + 1;
          cur = (snd_l < 0) ? -snd_l : snd_l;
          if (cur > w_pk) w_pk = cur;
          w_idx = w_idx + 1;
          if (w_idx == 16) begin
            if (!armed && w_pk < 1800) armed = 1;
            else if (armed && w_pk > 2600) begin
              armed = 0;
              if (xings == 0) begin s0 = s_cnt; t0 = $realtime; end
              s1 = s_cnt; t1 = $realtime;
              xings = xings + 1;
            end
            w_idx = 0; w_pk = 0;
          end
        end
      end
      if (xings <= ncycles) begin
        smp_per_cyc = 0;
        got_hz = 0.0;
      end else begin
        smp_per_cyc = (s1 - s0) / ncycles;
        got_hz = (real'(ncycles) * 1.0e9) / (t1 - t0);
      end
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    // Carrier on channel 1 (~6.9 kHz: block 7, F-number 0x400 -> 8 FM samples/period),
    // algorithm 7, TL 0, AR 31, DR 0, SR 0, AM enabled (0x60=0x80), AMS=3 (0xB4=0xF0).
    opw(8'h22, 8'h00);
    opw(8'h28, 8'h00);
    opw(8'h30, 8'h01);
    opw(8'h40, 8'h00); opw(8'h44, 8'h7F); opw(8'h48, 8'h7F); opw(8'h4C, 8'h7F);
    opw(8'h50, 8'h1F); opw(8'h60, 8'h80); opw(8'h70, 8'h00); opw(8'h80, 8'h0F);
    opw(8'hB0, 8'h07); opw(8'hB4, 8'hF0);
    opw(8'hA4, 8'h3C); opw(8'hA0, 8'h00);
    opw(8'h28, 8'h10);
    wait_drain;

    for (sp = 0; sp < 8; sp = sp + 1) begin
      opw(8'h22, 8'h00);
      opw(8'h22, 8'h08 | sp[7:0]);
      wait_drain;
      measure_lfo_cycle((sp >= 6) ? 4 : 1, total, hz);
      $display("speed %0d: 128-step cycle = %0d samples (expected %0d), %0.3f Hz (Xe10 %0.2f Hz)",
               sp, total, 128 * step_n[sp], hz, cap_hz[sp]);
      if (total == 0) begin
        $display("FAIL: speed %0d: LFO AM envelope did not modulate on snd_l", sp);
        errors = errors + 1;
      end else begin
        if (total < 128 * step_n[sp] - 32 || total > 128 * step_n[sp] + 32) begin
          $display("FAIL: speed %0d: a 128-step cycle lasts %0d samples, the Xe10's %0d",
                   sp, total, 128 * step_n[sp]);
          errors = errors + 1;
        end
        if (hz < cap_hz[sp] * 0.985 || hz > cap_hz[sp] * 1.015) begin
          $display("FAIL: speed %0d: %0.3f Hz is outside 1.5 %% of the Xe10's %0.2f Hz", sp, hz, cap_hz[sp]);
          errors = errors + 1;
        end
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
