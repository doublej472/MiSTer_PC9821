`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_PRESC: the YM2608's prescaler selects 0x2D-0x2F (an address write of the select alone, data 00 as the probe writes it) change the chip's clock the way the Xe10 measures, cumulative on the chip state: Timer A at 256 counts, started by 0x27 <- 15 after the rows of XE10B /PRESC (docs/probes/XAUD-XE10-PRESC.TXT, decoded in docs/probes/XAUD-XE10-decode.txt) runs at 24 x 256 x 6 master clocks as found (AF div=6.00) and after 2D (P2D div=5.99), at x 3 after 2D 2E (P2E div=3.01), at x 2 after 2D 2F (P2F div=2.01) and 2D 2E 2F (P2EF div=2.01), and never overflows after 2D 2F 2E (P2FE tmo=8) nor after a following 2D (END tmo=8): selector value 1 is not decoded and stops every clock of the chip until IC, a later select being written through those stopped clocks (YM2608-LLE fmopna_impl.c prescaler_sel: IC sets 2, 0x2F clears it, 0x2D ORs 2, 0x2E ORs 1; the divider decodes 2, 0 and 3 only). The SSG follows the same prescaler, its tone A period 64, 32 and 16 master clocks per TP count at /6, /3 and /2 (ymfm ym2608 ssg_effective_clock = clock / (prescale * 2 / 3)), and stands still while the chip is stopped. A select written to the extended bank (0x18C with 0xA460 bit 0 open) does not reach the prescaler (the die's 9-bit ADDRESS_MATCH, ymfm ym2608::write_address_hi). At /6, /3 and /2 every output sample sums the 24 FM slots and the ADPCM-A and ADPCM-B words once each (ymfm ym2608::clock_fm_and_adpcm). The board's reset brings the chip back to /6.
//
// ==== DUT ====
// The board glue pc9821_opna driven at its own host port: 0x188 selects a register, 0x18A writes it, 0x18C/0x18E are the extended bank.
//
// ==== STIMULUS ====
// Each row writes its selects (select, then data 00), in order, on the chip state the previous row left, then stops and clears Timer A, sets NA = 1024 - 256 (0x24 <- C0, 0x25 <- 00) and starts it with 0x27 <- 15, as tools/hwprobe/xe10t/sec_audl.inc sec_presc does. The SSG rows play tone A at TP 0x40, volume 15.
//
// ==== CHECKS ====
// Timer A's period is measured in clk from the 0x27 write to the IRQ rise and compared with 24 x 256 x div master clocks at 7.9872 MHz (2% + 300 clk); a stopped chip must not raise it within 20 ms (four /6 periods; the probe waits 100 ms). The SSG period is measured between rising steps of the chip's SSG output word, four periods averaged, against 16 x TP x the SSG divider master clocks (4, 2, 1 at /6, /3, /2; 2%); stopped, the word must not change for 2 ms. At /6, /3 and /2 the FM+ADPCM accumulator takes 26 terms per output sample: the 24 FM slots and the ADPCM-A and ADPCM-B words.
//
// ==== VERDICT ====
// PASS when every check holds, with the failing check named.

module tb_pc9821_opna_presc;
  localparam integer SYS_CLOCK_HZ  = 50_000_000;
  localparam real    CLK_NS        = 1_000_000_000.0 / SYS_CLOCK_HZ;
  localparam real    OPNA_CLOCK_HZ = 7_987_200.0;
  // Timer A at 256 counts: one count per FM sample, 24 FM clocks of `div` master clocks each.
  localparam real    TA256_MCLK_PER_DIV = 24.0 * 256.0;
  localparam integer SSG_TP     = 64;
  localparam real    TOL_FRAC   = 0.02;
  localparam integer TOL_CLK    = 300;
  localparam integer STOP_LIMIT = SYS_CLOCK_HZ / 50;   // 20 ms

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  reg        extend = 0;
  reg        rhythm_we = 0;
  reg [11:0] rhythm_waddr = 12'd0;
  reg [15:0] rhythm_wdata = 16'd0;
  wire [7:0] io_dout;
  wire       io_rd_wait;
  wire       irq, cen_out;
  wire signed [19:0] snd_l, snd_r;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .extend(extend),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq), .cen_out(cen_out),
    .rhythm_we(rhythm_we), .rhythm_waddr(rhythm_waddr), .rhythm_wdata(rhythm_wdata)
  );

  integer errors = 0;

  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // A register write on bank `hi` (0: 0x188/0x18A, 1: 0x18C/0x18E).
  task automatic opna_w(input hi, input [7:0] reg_index, input [7:0] data);
    begin
      @(negedge clk); io_addr = hi ? 16'h018C : 16'h0188; io_din = reg_index; io_wr = 1;
      @(negedge clk);
      @(negedge clk); io_addr = hi ? 16'h018E : 16'h018A; io_din = data;
      @(negedge clk);
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      repeat (20) @(negedge clk);
    end
  endtask

  task automatic sound_o(input [7:0] reg_index, input [7:0] data);
    opna_w(1'b0, reg_index, data);
  endtask

  // ==== CHECKS ====

  // Timer A at 256 counts from the 0x27 <- 15 write to the IRQ; 0 when it never rises.
  task automatic timer_a256(input integer limit, output integer cycles);
    integer n;
    begin
      sound_o(8'h27, 8'h30);
      repeat (60) @(posedge clk);
      sound_o(8'h24, 8'hC0);
      sound_o(8'h25, 8'h00);
      sound_o(8'h27, 8'h15);
      n = 0;
      while (!irq && n < limit) begin
        @(posedge clk); n = n + 1;
      end
      cycles = irq ? n : 0;
      sound_o(8'h27, 8'h30);
      repeat (60) @(posedge clk);
    end
  endtask

  task automatic row_timer(input [8*8-1:0] tag, input integer div);
    integer got;
    real exp_clk, tol;
    begin
      if (div == 0) begin
        timer_a256(STOP_LIMIT, got);
        if (got != 0) begin
          $display("FAIL %0s: Timer A overflowed after %0d clk; the chip should be stopped", tag, got);
          errors = errors + 1;
        end else
          $display("  %0s: Timer A did not overflow in 20 ms (stopped)", tag);
      end else begin
        exp_clk = TA256_MCLK_PER_DIV * div * SYS_CLOCK_HZ / OPNA_CLOCK_HZ;
        tol     = exp_clk * TOL_FRAC + TOL_CLK;
        timer_a256(4 * STOP_LIMIT, got);
        if (got == 0) begin
          $display("FAIL %0s: Timer A never overflowed, want /%0d", tag, div);
          errors = errors + 1;
        end else if ((got - exp_clk > tol) || (exp_clk - got > tol)) begin
          $display("FAIL %0s: Timer A 256 counts took %0d clk, want %0.0f (/%0d)", tag, got, exp_clk, div);
          errors = errors + 1;
        end else
          $display("  %0s: Timer A 256 counts %0d clk (want %0.0f, /%0d)", tag, got, exp_clk, div);
      end
    end
  endtask

  // Wait for queued writes to drain via cen_out (at most 216 cen per FM write).
  task automatic wait_cen(input integer ncens);
    integer c;
    begin
      c = 0;
      while (c < ncens) begin
        @(posedge clk);
        if (cen_out) c = c + 1;
      end
    end
  endtask

  // Verify FM, ADPCM-A, and ADPCM-B all reach the public snd_l output at this prescaler
  // (/6, /3, and /2 — before the jt08_acc prescaler fix, ADPCM-A/B collided with FM slots at /2).
  task automatic row_acc(input [8*8-1:0] tag);
    integer n, fm_pk, rhy_pk, adb_pk, s;
    begin
      // Silence SSG while measuring FM, ADPCM-A, and ADPCM-B individually on snd_l.
      sound_o(8'h08, 8'h00);
      wait_cen(4000);

      // 1. FM carrier (ch1 alg 7, TL 0, fast AR/RR).
      sound_o(8'h28, 8'h00);
      sound_o(8'h30, 8'h01); sound_o(8'h40, 8'h00);
      sound_o(8'h44, 8'h7F); sound_o(8'h48, 8'h7F); sound_o(8'h4C, 8'h7F);
      sound_o(8'h50, 8'h1F); sound_o(8'h60, 8'h00); sound_o(8'h70, 8'h00); sound_o(8'h80, 8'h0F);
      sound_o(8'hB0, 8'h07); sound_o(8'hB4, 8'hC0);
      sound_o(8'hA4, 8'h2A); sound_o(8'hA0, 8'h08);
      sound_o(8'h28, 8'hF0);
      wait_cen(12000);
      fm_pk = 0;
      for (n = 0; n < 150000; n = n + 1) begin
        @(posedge clk);
        s = (snd_l < 0) ? -snd_l : snd_l;
        if (s > fm_pk) fm_pk = s;
      end
      sound_o(8'h28, 8'h00);
      wait_cen(30000);

      // 2. ADPCM-A drum 0 (loaded with non-zero rhythm ROM pattern).
      extend = 1'b1;
      sound_o(8'h11, 8'h3F);
      sound_o(8'h18, 8'hDF);
      sound_o(8'h10, 8'h01);
      wait_cen(8000);
      rhy_pk = 0;
      for (n = 0; n < 80000; n = n + 1) begin
        @(posedge clk);
        s = (snd_l < 0) ? -snd_l : snd_l;
        if (s > rhy_pk) rhy_pk = s;
      end
      sound_o(8'h10, 8'h81);
      wait_cen(8000);

      // 3. ADPCM-B CPU playback (four non-zero bytes at max level so the step ramps cleanly).
      opna_w(1'b1, 8'h00, 8'h01); opna_w(1'b1, 8'h00, 8'h00);
      opna_w(1'b1, 8'h01, 8'hC0);
      opna_w(1'b1, 8'h09, 8'h00); opna_w(1'b1, 8'h0A, 8'h80);
      opna_w(1'b1, 8'h0B, 8'hFF);
      opna_w(1'b1, 8'h08, 8'h77);
      opna_w(1'b1, 8'h00, 8'h80);
      adb_pk = 0;
      for (n = 0; n < 4; n = n + 1) begin
        integer m;
        if (n > 0) opna_w(1'b1, 8'h08, 8'h77);
        for (m = 0; m < 25000; m = m + 1) begin
          @(posedge clk);
          s = (snd_l < 0) ? -snd_l : snd_l;
          if (s > adb_pk) adb_pk = s;
        end
      end
      opna_w(1'b1, 8'h00, 8'h01); opna_w(1'b1, 8'h00, 8'h00);
      extend = 1'b0;

      // Restore SSG tone A.
      sound_o(8'h08, 8'h0F);
      wait_cen(4000);

      $display("  %0s: accumulator mix peaks FM=%0d ADPCM-A=%0d ADPCM-B=%0d", tag, fm_pk, rhy_pk, adb_pk);
      if (fm_pk < 2000) begin
        $display("FAIL %0s: FM peak %0d too low at this prescaler", tag, fm_pk);
        errors = errors + 1;
      end
      if (rhy_pk < 500) begin
        $display("FAIL %0s: ADPCM-A peak %0d missing at this prescaler", tag, rhy_pk);
        errors = errors + 1;
      end
      if (adb_pk < 200) begin
        $display("FAIL %0s: ADPCM-B peak %0d missing at this prescaler", tag, adb_pk);
        errors = errors + 1;
      end
    end
  endtask

  // The SSG square-wave period from public snd_l: rising step edges (+500 LSB jump in one clk),
  // four periods averaged.
  task automatic ssg_period(input integer limit, output integer cycles);
    integer n, edges, t0;
    integer prev;
    begin
      n = 0; edges = 0; t0 = 0;
      prev = snd_l;
      while (edges < 5 && n < limit) begin
        @(posedge clk); n = n + 1;
        if (snd_l - prev > 500) begin
          if (edges == 0) t0 = n;
          edges = edges + 1;
        end
        prev = snd_l;
      end
      cycles = (edges == 5) ? (n - t0) / 4 : 0;
    end
  endtask

  task automatic row_ssg(input [8*8-1:0] tag, input integer div);   // div: the SSG divider, 0 stopped
    integer got, steps, n;
    integer prev, diff;
    real exp_clk;
    begin
      if (div == 0) begin
        // Wait briefly for any queued write, then verify zero square-wave steps on snd_l over 2 ms
        // (AC coupling decays by <=1 LSB/step, whereas a live tone step is ~2100 LSB).
        repeat (500) @(posedge clk);
        steps = 0;
        prev = snd_l;
        for (n = 0; n < SYS_CLOCK_HZ / 500; n = n + 1) begin
          @(posedge clk);
          diff = snd_l - prev;
          if (diff > 500 || diff < -500) steps = steps + 1;
          prev = snd_l;
        end
        if (steps != 0) begin
          $display("FAIL %0s: the SSG tone stepped %0d times in 2 ms; the chip should be stopped", tag, steps);
          errors = errors + 1;
        end else
          $display("  %0s: the SSG tone held still for 2 ms (stopped)", tag);
      end else begin
        exp_clk = 16.0 * SSG_TP * div * SYS_CLOCK_HZ / OPNA_CLOCK_HZ;
        ssg_period(SYS_CLOCK_HZ / 100, got);
        if ((got - exp_clk > exp_clk * TOL_FRAC) || (exp_clk - got > exp_clk * TOL_FRAC)) begin
          $display("FAIL %0s: SSG tone period %0d clk, want %0.0f (/%0d)", tag, got, exp_clk, div);
          errors = errors + 1;
        end else
          $display("  %0s: SSG tone period %0d clk (want %0.0f, /%0d)", tag, got, exp_clk, div);
      end
    end
  endtask

  integer wi;
  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    // Load a non-zero alternating ADPCM-A rhythm ROM pattern via the public write port.
    for (wi = 0; wi < 4096; wi = wi + 1) begin
      @(negedge clk);
      rhythm_we    = 1'b1;
      rhythm_waddr = wi[11:0];
      rhythm_wdata = wi[0] ? 16'hFFFF : 16'h7777;
    end
    @(negedge clk); rhythm_we = 1'b0;
    repeat (2000) @(posedge clk);

    // Tone A alone at TP 0x40, volume 15.
    sound_o(8'h00, SSG_TP[7:0]);
    sound_o(8'h01, 8'h00);
    sound_o(8'h07, 8'h3E);
    sound_o(8'h08, 8'h0F);

    // The capture's rows, in its order and on its cumulative state.
    row_timer("AF", 6);   row_ssg("AF", 4);   row_acc("AF");
    sound_o(8'h2D, 8'h00);
    row_timer("P2D", 6);
    sound_o(8'h2D, 8'h00); sound_o(8'h2E, 8'h00);
    row_timer("P2E", 3);  row_ssg("P2E", 2); row_acc("P2E");
    sound_o(8'h2D, 8'h00); sound_o(8'h2F, 8'h00);
    row_timer("P2F", 2);  row_ssg("P2F", 1); row_acc("P2F");
    sound_o(8'h2D, 8'h00); sound_o(8'h2E, 8'h00); sound_o(8'h2F, 8'h00);
    row_timer("P2EF", 2);

    // Extended-bank selects 0x2D, 0x2E with the extension open: still /2.
    extend = 1;
    opna_w(1'b1, 8'h2D, 8'h00); opna_w(1'b1, 8'h2E, 8'h00);
    extend = 0;
    row_timer("EXT", 2);

    sound_o(8'h2D, 8'h00); sound_o(8'h2F, 8'h00); sound_o(8'h2E, 8'h00);
    row_timer("P2FE", 0); row_ssg("P2FE", 0);
    sound_o(8'h2D, 8'h00);
    row_timer("END", 0);

    // The board reset (the chip's IC) brings back the reset divider.
    @(negedge clk); reset = 1;
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);
    row_timer("RESET", 6);

    if (errors == 0) begin
      $display("TB_PC9821_OPNA_PRESC: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_PRESC: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_OPNA_PRESC: TIMEOUT");
  end

endmodule
