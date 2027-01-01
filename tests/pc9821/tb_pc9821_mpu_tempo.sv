`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU_TEMPO: the MPU-PC98II's internal clock runs at the rate the tempo commands set, as NP2kai's makeintclock computes it (cbus/mpu98ii.c:135-153: l = tempo * 2 * reltempo / 0x40, at least 10, times the 0xC2-0xC8 timebase unless 0x93 FSK resolution is on; one clock every realclock * 5 / l), so with 0xE7 0x04 (one 0xFD per clock) the host reads 0xFD every 5 ms after 0xFF (tempo 100, timebase 120: setdefaultcondition :186-189; the Xe10's d=05F3 ARTIC rows in docs/probes/XE10Z-XE10.TXT:223 read about 4.96 ms), every 10.42 ms after Touhou 2's 0xC2 + 0xE0 0x78, and at the 0xE0/0xE1/0xB1/0xC8/0x93 rates and the l = 10 floor, all derived from SYS_CLOCK_HZ; and after 0xFF with no 0xE7 the clock-to-host divider is sethclk(240)'s 60 clocks per 0xFD (:192, :155-168) - FAIL-FIRST, the clock was a fixed SYS_CLOCK_HZ / 200 whatever the tempo, and the reset divider was 1.

module tb_pc9821_mpu_tempo;

  // ==== DUT ====
  localparam integer SYS_HZ = 1_000_000;

  reg         clk = 1'b0;
  reg         reset = 1'b1;
  always #10 clk = ~clk;

  reg         cs = 1'b0;
  reg  [15:0] addr = 16'hE0D0;
  reg         wr = 1'b0;
  reg         rd = 1'b0;
  reg  [7:0]  din = 8'h00;
  wire [7:0]  dout;
  /* verilator lint_off UNUSEDSIGNAL */   // the MIDI line and the IRQ are not what this bench measures
  wire        uart_tx;
  wire        irq;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_mpu #(.SYS_CLOCK_HZ(SYS_HZ)) /* time-scaled instance */ dut (
      .clk(clk), .reset(reset), .cs(cs), .reg_sel(addr[1]), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  // ==== STIMULUS ====
  task automatic bus_wr(input [15:0] a, input [7:0] b);
    begin
      @(negedge clk);
      cs = 1'b1; addr = a; din = b; wr = 1'b1; rd = 1'b0;
      @(negedge clk);
      wr = 1'b0; cs = 1'b0;
    end
  endtask

  task automatic bus_rd(input [15:0] a, output [7:0] b);
    begin
      @(negedge clk);
      cs = 1'b1; addr = a; rd = 1'b1; wr = 1'b0;
      #1;
      b = dout;
      @(negedge clk);
      rd = 1'b0; cs = 1'b0;
    end
  endtask

  // Read the next response byte, waiting up to `lim` cycles; returns the cycle it was read at.
  task automatic next_byte(input integer lim, output [7:0] b, output integer at, output integer ok);
    reg [7:0] st;
    integer t0;
    begin
      ok = 0; b = 8'h00; at = 0;
      t0 = cyc;
      while ((ok == 0) && (cyc - t0 < lim)) begin
        bus_rd(16'hE0D2, st);
        if (!st[7]) begin
          at = cyc;
          bus_rd(16'hE0D0, b);
          ok = 1;
        end
      end
    end
  endtask

  task automatic cmd(input [7:0] c);
    reg [7:0] b;
    integer at, ok;
    begin
      bus_wr(16'hE0D2, c);
      next_byte(1000, b, at, ok);
      if ((ok == 0) || b != 8'hFE) begin
        errors = errors + 1;
        $display("FAIL command %02h: ack %02h ok=%0d", c, b, ok);
      end
    end
  endtask

  task automatic cmd_dat(input [7:0] c, input [7:0] d);
    begin
      cmd(c);
      bus_wr(16'hE0D0, d);
    end
  endtask

  // ==== CHECKS ====
  integer errors = 0;

  // Start clock-to-host (0x95: its ACK, then the core's immediate 0xFD), then time NIV intervals
  // between the following 0xFD bytes. `period` is the expected interval in SYS clocks (x1000).
  task automatic measure(input string what, input integer per_milli, input integer niv);
    reg [7:0] b;
    integer at, ok, last, k, iv, lo, hi, sum, lim;
    begin
      bus_wr(16'hE0D2, 8'h95);
      next_byte(1000, b, at, ok);
      if ((ok == 0) || b != 8'hFE) begin errors = errors + 1; $display("FAIL %s: 0x95 ack %02h", what, b); end
      next_byte(1000, b, at, ok);   // the 0x95 kick's 0xFD
      lim = per_milli / 1000 * 2 + 1000;
      next_byte(lim, b, last, ok);
      if ((ok == 0) || b != 8'hFD) begin errors = errors + 1; $display("FAIL %s: no 0xFD (%02h ok=%0d)", what, b, ok); end
      sum = 0;
      lo = per_milli / 1000 - 6;     // a status poll plus a data read is 4 cycles; one cycle of DDS phase
      hi = (per_milli + 999) / 1000 + 6;
      for (k = 0; k < niv; k = k + 1) begin
        next_byte(lim, b, at, ok);
        iv = at - last;
        last = at;
        sum = sum + iv;
        if ((ok == 0) || b != 8'hFD || iv < lo || iv > hi) begin
          errors = errors + 1;
          $display("FAIL %s: interval %0d = %0d cycles (byte %02h ok=%0d), want %0d.%03d", what, k, iv, b, ok,
                   per_milli / 1000, per_milli % 1000);
        end
      end
      // The intervals' sum is the rate itself: within a poll's 4 cycles of niv x realclock*5/l.
      if ((sum * 1000 - niv * per_milli > 6000) || (niv * per_milli - sum * 1000 > 6000)) begin
        errors = errors + 1;
        $display("FAIL %s: %0d intervals took %0d cycles, want %0d.%03d", what, niv, sum,
                 niv * per_milli / 1000, (niv * per_milli) % 1000);
      end
      $display("%s: mean 0xFD interval %0d.%02d cycles, NP2kai realclock*5/l %0d.%03d", what,
               sum / niv, (sum * 100 / niv) % 100, per_milli / 1000, per_milli % 1000);
      bus_wr(16'hE0D2, 8'h94);
      repeat (20) @(negedge clk);
      // drain the 0x94 ACK and any 0xFD that raced it
      begin : drain
        integer q;
        reg [7:0] st, x;
        for (q = 0; q < 8; q = q + 1) begin
          bus_rd(16'hE0D2, st);
          if (!st[7]) bus_rd(16'hE0D0, x);
        end
      end
    end
  endtask

  // NP2kai stepclock in SYS clocks x1000: SYS_HZ * 5 / l.
  function automatic integer per(input integer l);
    per = int'(64'(SYS_HZ) * 64'd5000 / 64'(l));
  endfunction

  initial begin : run
    repeat (5) @(posedge clk);
    reset = 1'b0;
    repeat (5) @(posedge clk);

    // sethclk(240) after 0xFF: 60 clocks per 0xFD at l = 1000.
    cmd(8'hFF);
    measure("0xFF, no 0xE7 (quarter 60)", 60 * per(1000), 2);

    cmd(8'hFF); cmd_dat(8'hE7, 8'h04);
    measure("0xFF defaults (tempo 100, timebase 120)", per(1000), 8);

    cmd(8'hFF); cmd(8'hC2); cmd_dat(8'hE0, 8'h78); cmd_dat(8'hE7, 8'h04);
    measure("0xC2 + 0xE0 0x78 (Touhou 2)", per(240 * 2), 8);

    cmd(8'hFF); cmd_dat(8'hE0, 8'h78); cmd_dat(8'hE1, 8'h20); cmd_dat(8'hE7, 8'h04);
    measure("0xE0 0x78, 0xE1 0x20", per(120 * 5), 8);

    cmd(8'hFF); cmd_dat(8'hE1, 8'h20); cmd_dat(8'hE0, 8'h50); cmd_dat(8'hE7, 8'h04);
    measure("0xE1 0x20 then 0xE0 0x50 (0xE0 resets relative tempo)", per(160 * 5), 8);

    cmd(8'hFF); cmd_dat(8'hE1, 8'h20); cmd(8'hB1); cmd_dat(8'hE7, 8'h04);
    measure("0xE1 0x20 then 0xB1", per(1000), 8);

    cmd(8'hFF); cmd(8'hC8); cmd_dat(8'hE0, 8'hFF); cmd_dat(8'hE1, 8'hFF); cmd_dat(8'hE7, 8'h04);
    measure("0xC8, 0xE0 0xFF, 0xE1 0xFF", per(2032 * 8), 64);

    cmd(8'hFF); cmd(8'hC2); cmd_dat(8'hE0, 8'h02); cmd_dat(8'hE7, 8'h04);
    measure("0xC2, 0xE0 0x02 (the l = 10 floor)", per(10 * 2), 2);

    cmd(8'hFF); cmd(8'h93); cmd_dat(8'hE0, 8'h78); cmd_dat(8'hE7, 8'h04);
    measure("0x93 (FSK resolution: no timebase factor), 0xE0 0x78", per(240), 8);

    cmd(8'h92); cmd_dat(8'hE7, 8'h04);
    measure("0x92 (timebase factor back)", per(240 * 5), 8);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MPU_TEMPO: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MPU_TEMPO: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_MPU_TEMPO: timeout");
  end

endmodule
