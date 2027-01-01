`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CALENDAR_XE10: the calendar's interval interrupt (0x128, IRQ15) answers the real Xe10's XE10T /AUDIT CAL rows through the real pc9821_calendar: with bit 7 set it raises ONE request per tick whether or not the handler reads 0x128 (0x81 = 32 Hz, 0x80 = 64 Hz, 0x83 = 16 Hz: 16, 32 and 8 rising edges in half a second, read or not), 0x82 stops the tick, bit 7 clear (0x00, 0x01) raises nothing while the tick still runs, and the read-back is the written enable and rate with bit 4 the tick flag a read clears (0x91/0x90/0x93 after unread ticks, 0x81/0x80/0x83 after each tick was read, 0x82 stopped, 0x10/0x11 with the interrupt disabled). And the line's shape answers kit 2's /AUDIT2 CALIRR rows (docs/probes/KIT2-XE10-AUDIT2.TXT:27-41) on a 1 MHz instance: after 0x128 <- 81, 80 or 83 and a 0x128 read the line is already high (`first=1`), and over 100 ms it stays high but for one low pulse of at most 7 us per tick (the machine's 1-2 ARTIC ticks), with as many rises as falls, whether nothing reads 0x128 (N) or a read follows every rise (R): the read leaves the line high. And kit 13's /AUDIT2 CALW rows (docs/probes/KIT13-XE10-AUDIT2.TXT:31-49, every pulse two samples at 944.7 ns) pin the pulse at 1748-2031 ns on a 6.4 MHz instance (FAIL-FIRST: the 5 us pulse).
// Expected values: docs/probes/XE10T-XE10-AUDIT.TXT, the `X AUDIT CAL cfg=.. mode=R|N n=.. win=153600 v=..` rows,
// the CALIRR rows of docs/probes/KIT2-XE10-AUDIT2.TXT (edges in ARTIC ticks, 3.26 us each) and the CALW rows of
// docs/probes/KIT13-XE10-AUDIT2.TXT (the low pulse, 1748-2031 ns).

`default_nettype none

module tb_pc9821_calendar_xe10;
  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  reg        cmd_we = 0, mode_we = 0, tick_we = 0, tick_rd = 0;
  reg  [7:0] cmd_din = 0, mode_din = 0, tick_din = 0;
  wire [7:0] mode_dout, tick_dout;
  wire       cdat, irq;

  // ==== DUT ====
  localparam integer HZ  = 1600;
  localparam integer WIN = HZ / 2;
  pc9821_calendar #(.SYS_CLOCK_HZ(HZ)) /* time-scaled instance */ dut (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(56'd0), .rtc_load(1'b0),
      .cmd_we(cmd_we), .cmd_din(cmd_din),
      .mode_we(mode_we), .mode_din(mode_din), .mode_dout(mode_dout),
      .tick_we(tick_we), .tick_rd(tick_rd), .tick_din(tick_din), .tick_dout(tick_dout),
      .cdat(cdat), .irq(irq));

  localparam integer HZ2 = 1_000_000;
  reg        t2_we = 0, t2_rd = 0;
  reg  [7:0] t2_din = 0;
  wire [7:0] t2_mode_dout, t2_dout;
  wire       t2_cdat, irq2;
  pc9821_calendar #(.SYS_CLOCK_HZ(HZ2)) /* time-scaled instance */ dut2 (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(56'd0), .rtc_load(1'b0),
      .cmd_we(1'b0), .cmd_din(8'h00),
      .mode_we(1'b0), .mode_din(8'h00), .mode_dout(t2_mode_dout),
      .tick_we(t2_we), .tick_rd(t2_rd), .tick_din(t2_din), .tick_dout(t2_dout),
      .cdat(t2_cdat), .irq(irq2));

  // CALW width instance: one cycle is 156.25 ns.
  localparam integer HZ3 = 6_400_000;
  reg        t3_we = 0;
  reg  [7:0] t3_din = 0;
  wire [7:0] t3_mode_dout, t3_dout;
  wire       t3_cdat, irq3;
  pc9821_calendar #(.SYS_CLOCK_HZ(HZ3)) /* time-scaled instance */ dut3 (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(56'd0), .rtc_load(1'b0),
      .cmd_we(1'b0), .cmd_din(8'h00),
      .mode_we(1'b0), .mode_din(8'h00), .mode_dout(t3_mode_dout),
      .tick_we(t3_we), .tick_rd(1'b0), .tick_din(t3_din), .tick_dout(t3_dout),
      .cdat(t3_cdat), .irq(irq3));

  // KIT14 CALS2 OP / KIT15 CALS3 TP/IV/IR instance: 16 kHz (TICK64_N=250, non-multiple of 64 so
  // the 4096 Hz fractional Bresenham divider is exercised while 1 s = 16,000 cycles).
  localparam integer HZ4 = 16_000;
  reg        t4_cmd_we = 0, t4_we = 0, t4_rd = 0;
  reg  [7:0] t4_cmd_din = 0, t4_din = 0;
  wire [7:0] t4_mode_dout, t4_dout;
  wire       t4_cdat, irq4;
  pc9821_calendar #(.SYS_CLOCK_HZ(HZ4)) /* time-scaled instance */ dut4 (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(56'd0), .rtc_load(1'b0),
      .cmd_we(t4_cmd_we), .cmd_din(t4_cmd_din),
      .mode_we(1'b0), .mode_din(8'h00), .mode_dout(t4_mode_dout),
      .tick_we(t4_we), .tick_rd(t4_rd), .tick_din(t4_din), .tick_dout(t4_dout),
      .cdat(t4_cdat), .irq(irq4));

  integer errors = 0;

  // ==== STIMULUS ====
  task automatic fail(input string message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic write_128(input [7:0] d);
    begin
      @(negedge clk); tick_din = d; tick_we = 1;
      @(negedge clk); tick_we = 0;
    end
  endtask

  task automatic read_128(output [7:0] d);
    begin
      @(negedge clk); tick_rd = 1; d = tick_dout;
      @(negedge clk); tick_rd = 0;
    end
  endtask

  task automatic cal_row(input [7:0] cfg, input bit rd, output integer n, output [7:0] after);
    time t_end;
    reg prev;
    reg [7:0] junk;
    begin
      write_128(cfg);
      n = 0;
      prev = irq;
      t_end = $time + WIN * 10;
      while ($time < t_end) begin
        @(posedge clk); #1;
        if (irq && !prev) begin
          n = n + 1;
          if (rd) begin
            repeat (2) @(posedge clk);
            read_128(junk);
          end
        end
        prev = irq;
      end
      read_128(after);
    end
  endtask

  task automatic calirr_row(input [7:0] cfg, input bit rd, input integer ticks);
    integer samples, ones, rises, falls, run, maxrun, k;
    reg prev, first;
    begin
      @(negedge clk); t2_din = cfg; t2_we = 1;
      @(negedge clk); t2_we = 0;
      @(negedge clk); t2_rd = 1;
      @(negedge clk); t2_rd = 0;
      first = irq2; prev = irq2;
      samples = 0; ones = 0; rises = 0; falls = 0; run = 0; maxrun = 0; k = 0;
      while (samples < HZ2 / 10) begin
        @(posedge clk); #1;
        samples = samples + 1;
        if (irq2) ones = ones + 1;
        if (irq2 && !prev) begin
          rises = rises + 1;
          k = 3;
        end
        if (!irq2 && prev) falls = falls + 1;
        if (!irq2) begin run = run + 1; if (run > maxrun) maxrun = run; end
        else run = 0;
        prev = irq2;
        if (rd && k != 0) begin
          k = k - 1;
          if (k == 1) begin
            @(negedge clk); t2_rd = 1;
            @(negedge clk); t2_rd = 0;
            samples = samples + 2;
          end
        end
      end
      $display("  CALIRR cfg=%02x mode=%s first=%0d samples=%0d ones=%0d rises=%0d falls=%0d maxlow=%0d us",
               cfg, rd ? "R" : "N", first, samples, ones, rises, falls, maxrun);
      if (first !== 1'b1)
        fail($sformatf("CALIRR cfg=%02x mode=%s: the line is low after the write and read (Xe10 first=1)",
                       cfg, rd ? "R" : "N"));
      if (maxrun > 7 || maxrun < 1)
        fail($sformatf("CALIRR cfg=%02x mode=%s: a low run of %0d us (the Xe10's 1-2 ARTIC ticks)",
                       cfg, rd ? "R" : "N", maxrun));
      if (rises != falls || falls < ticks - 1 || falls > ticks + 1)
        fail($sformatf("CALIRR cfg=%02x mode=%s: %0d falls / %0d rises in 100 ms, one per tick (%0d)",
                       cfg, rd ? "R" : "N", falls, rises, ticks));
      if ((samples - ones) > 8 * (ticks + 1))
        fail($sformatf("CALIRR cfg=%02x mode=%s: low for %0d of %0d samples (Xe10: 1-8 of 97792)",
                       cfg, rd ? "R" : "N", samples - ones, samples));
    end
  endtask

  task automatic d4_cmd(input [7:0] d);
    begin
      @(negedge clk); t4_cmd_din = d; t4_cmd_we = 1;
      @(negedge clk); t4_cmd_we = 0;
    end
  endtask

  task automatic d4_send_serial(input [3:0] opcode);
    integer i;
    reg [3:0] ah;
    reg [7:0] al;
    begin
      ah = opcode;
      for (i = 0; i < 4; i = i + 1) begin
        al = ah[0] ? 8'h27 : 8'h07;
        d4_cmd(al);
        d4_cmd(al | 8'h10);
        ah = ah >> 1;
      end
      al = al & 8'hEF;
      d4_cmd(al);
      d4_cmd(al | 8'h08);
      d4_cmd(al & 8'hF7);
    end
  endtask

  task automatic d4_w128(input [7:0] d);
    begin
      @(negedge clk); t4_din = d; t4_we = 1;
      @(negedge clk); t4_we = 0;
    end
  endtask

  task automatic d4_r128(output [7:0] d);
    begin
      @(negedge clk); t4_rd = 1; d = t4_dout;
      @(negedge clk); t4_rd = 0;
    end
  endtask

  task automatic d4_count_falls(input integer cyc, output integer falls);
    integer i;
    reg prev;
    begin
      falls = 0;
      prev = irq4;
      for (i = 0; i < cyc; i = i + 1) begin
        @(posedge clk); #1;
        if (prev && !irq4) falls = falls + 1;
        prev = irq4;
      end
    end
  endtask

  task automatic d4_wait_fall(input integer limit, output integer waited);
    integer i;
    reg prev;
    begin
      waited = -1;
      prev = irq4;
      for (i = 1; i <= limit; i = i + 1) begin
        @(posedge clk); #1;
        if (prev && !irq4) begin
          waited = i;
          i = limit + 1;
        end
        prev = irq4;
      end
    end
  endtask

  // ==== CHECKS ====
  task automatic check_row(input [7:0] cfg, input bit rd, input integer n_xe10,
                           input [7:0] v_xe10);
    integer n;
    reg [7:0] v;
    begin
      cal_row(cfg, rd, n, v);
      $display("  cfg=%02x mode=%s n=%0d v=%02x (Xe10 n=%0d v=%02x)", cfg, rd ? "R" : "N", n, v,
               n_xe10, v_xe10);
      if ((n < n_xe10 - 1) || (n > n_xe10 + 1))
        fail($sformatf("cfg=%02x mode=%s: %0d requests in half a second, the Xe10 %0d", cfg,
                       rd ? "R" : "N", n, n_xe10));
      if (v !== v_xe10)
        fail($sformatf("cfg=%02x mode=%s: 0x128 reads %02x after the window, the Xe10 %02x", cfg,
                       rd ? "R" : "N", v, v_xe10));
    end
  endtask

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (2) @(negedge clk);

    // cfg    mode  n    v       (docs/probes/XE10T-XE10-AUDIT.TXT `X AUDIT CAL`)
    check_row(8'h81, 1'b1, 16, 8'h81);
    check_row(8'h81, 1'b0, 16, 8'h91);
    check_row(8'h80, 1'b1, 32, 8'h80);
    check_row(8'h80, 1'b0, 32, 8'h90);
    check_row(8'h83, 1'b1,  9, 8'h83);
    check_row(8'h83, 1'b0,  8, 8'h93);
    check_row(8'h82, 1'b1,  0, 8'h82);
    check_row(8'h82, 1'b0,  0, 8'h82);
    check_row(8'h00, 1'b1,  0, 8'h10);
    check_row(8'h00, 1'b0,  0, 8'h10);
    check_row(8'h01, 1'b1,  0, 8'h11);
    check_row(8'h01, 1'b0,  0, 8'h11);

    // ---- CALIRR (kit 2): the line's shape.
    @(negedge clk); t2_din = 8'h81; t2_we = 1;
    @(negedge clk); t2_we = 0;
    while (!irq2) @(posedge clk);
    calirr_row(8'h81, 1'b0, 3);
    calirr_row(8'h81, 1'b1, 3);
    calirr_row(8'h80, 1'b0, 6);
    calirr_row(8'h80, 1'b1, 6);
    calirr_row(8'h83, 1'b0, 2);
    calirr_row(8'h83, 1'b1, 2);

    // ---- CALW (kit 13): each low pulse is two samples at 944.7 ns, 18 of 18
    // (docs/probes/KIT13-XE10-AUDIT2.TXT:31,37,43,49 `min=2 max=2`): 1748-2031 ns (docs/dev/calendar.md).
    begin : calw
      integer p, n, ns;
      @(negedge clk); t3_din = 8'h80; t3_we = 1;
      @(negedge clk); t3_we = 0;
      while (!irq3) @(posedge clk);
      for (p = 0; p < 3; p = p + 1) begin
        while (irq3) @(posedge clk);
        n = 0;
        while (!irq3) begin @(posedge clk); n = n + 1; end
        ns = (n * 10_000) / (HZ3 / 100_000);
        $display("  CALW pulse %0d: %0d cycles low, %0d ns (Xe10 1748-2031 ns)", p, n, ns);
        if (ns < 1748 || ns > 2031)
          fail($sformatf("CALW: a low pulse of %0d ns, the Xe10's is two 944.7 ns samples (1748-2031 ns)", ns));
      end
    end

    // ---- KIT14 CALS2 OP & KIT15 CALS3 TP/IV/IR (uPD4990A serial opcodes 4-E) ----
    // docs/probes/KIT14-XE10-CALS2.TXT:214-242, docs/probes/KIT15-XE10-CALS3.TXT:40-60.
    begin : tp_and_intervals
      integer f80, f81, f83, fdis, f00, dt1, dt2, dt3;
      reg [7:0] v4;
      integer win250;
      win250 = HZ4 / 4; // 0.25 s = 4000 cycles

      // Wait until dut4 irq4 is high (past reset-low state).
      d4_w128(8'h80);
      d4_wait_fall(HZ4, dt1);
      while (!irq4) @(posedge clk);

      // TP opcodes 4..7 across 0x128 = 0x80 (/1), 0x81 (/2), 0x83 (/4).
      // Expected falls in 0.25 s: op4=16/8/4, op5=64/32/16, op6=512/256/128, op7=1024/512/256.
      begin : tp_rows
        integer op_i, exp80, exp81, exp83;
        for (op_i = 4; op_i <= 7; op_i = op_i + 1) begin
          case (op_i)
            4: begin exp80 =   16; exp81 =   8; exp83 =   4; end
            5: begin exp80 =   64; exp81 =  32; exp83 =  16; end
            6: begin exp80 =  512; exp81 = 256; exp83 = 128; end
            default: begin exp80 = 1024; exp81 = 512; exp83 = 256; end
          endcase
          d4_send_serial(op_i[3:0]);
          d4_w128(8'h80); d4_count_falls(win250, f80);
          d4_w128(8'h81); d4_count_falls(win250, f81);
          d4_w128(8'h83); d4_count_falls(win250, f83);
          $display("  CALS3 TP op=%02x (0.25 s): f80=%0d (exp %0d) f81=%0d (exp %0d) f83=%0d (exp %0d)",
                   op_i, f80, exp80, f81, exp81, f83, exp83);
          if (f80 < exp80 - 1 || f80 > exp80 + 1)
            fail($sformatf("CALS3 TP op=%02x cfg=80: %0d falls in 0.25 s, expected %0d", op_i, f80, exp80));
          if (f81 < exp81 - 1 || f81 > exp81 + 1)
            fail($sformatf("CALS3 TP op=%02x cfg=81: %0d falls in 0.25 s, expected %0d", op_i, f81, exp81));
          if (f83 < exp83 - 1 || f83 > exp83 + 1)
            fail($sformatf("CALS3 TP op=%02x cfg=83: %0d falls in 0.25 s, expected %0d", op_i, f83, exp83));
        end
      end

      // Rate 0x82 stops 4096 Hz TP; bit 7 clear (0x00) masks irq while still setting tick_flag.
      d4_send_serial(4'h7);
      d4_w128(8'h82);
      d4_r128(v4); // clear any prior tick_flag
      d4_count_falls(win250, fdis);
      d4_r128(v4);
      if (fdis != 0 || v4 !== 8'h82)
        fail($sformatf("CALS3 TP op=07 cfg=82: falls=%0d v=%02x (expected 0 / 82)", fdis, v4));
      d4_w128(8'h00);
      d4_r128(v4);
      d4_count_falls(win250, f00);
      d4_r128(v4);
      if (f00 != 0 || v4 !== 8'h10)
        fail($sformatf("CALS3 TP op=07 cfg=00: falls=%0d v=%02x (expected 0 / 10)", f00, v4));

      // Non-TP opcodes 0..3 must preserve selected TP mode (e.g., op 5 = 256 Hz).
      d4_send_serial(4'h5);
      d4_w128(8'h80);
      d4_send_serial(4'h0);
      d4_send_serial(4'h3);
      d4_count_falls(win250, f80);
      if (f80 < 63 || f80 > 65)
        fail($sformatf("TP op=05 disturbed by op=00/03: %0d falls in 0.25 s, expected 64", f80));

      // Interval opcodes 8..B stop 64 Hz falls (KIT14 CALS2 OP: falls=0 in 100 ms).
      d4_w128(8'h80);
      begin : iv_no64
        integer op_i;
        for (op_i = 8; op_i <= 11; op_i = op_i + 1) begin
          d4_send_serial(op_i[3:0]);
          d4_count_falls(HZ4 / 10, f80);
          if (f80 != 0)
            fail($sformatf("CALS2 OP op=%02x: %0d falls in 100 ms (expected 0, interval mode)", op_i, f80));
        end
      end

      // Opcode 8 (1 s interval): 1 Hz pulses spaced 1.000 s apart (KIT15 CALS3 IV op=08).
      d4_send_serial(4'h8);
      d4_w128(8'h80);
      d4_wait_fall(HZ4 + HZ4 / 4, dt1);
      d4_wait_fall(HZ4 + HZ4 / 4, dt2);
      d4_wait_fall(HZ4 + HZ4 / 4, dt3);
      $display("  CALS3 IV op=08: first=%0d dt2=%0d dt3=%0d (1 s = %0d)", dt1, dt2, dt3, HZ4);
      if (dt1 < 0 || dt2 < HZ4 - 64 || dt2 > HZ4 + 64 || dt3 < HZ4 - 64 || dt3 > HZ4 + 64)
        fail($sformatf("CALS3 IV op=08: bad 1 s interval spacing (first=%0d dt2=%0d dt3=%0d, want %0d)",
                       dt1, dt2, dt3, HZ4));

      // Opcode 9 (10 s interval): 0 falls in 2.5 s (KIT15 CALS3 IV op=09), 1 fall around 10 s.
      d4_send_serial(4'h9);
      d4_count_falls(HZ4 * 5 / 2, f80);
      if (f80 != 0)
        fail($sformatf("CALS3 IV op=09: %0d falls in 2.5 s (expected 0)", f80));
      d4_wait_fall(HZ4 * 8, dt1);
      $display("  CALS3 IV op=09: fall after 2.5 s at +%0d cycles (exp ~%0d)", dt1, HZ4 * 15 / 2);
      if (dt1 < HZ4 * 7 || dt1 > HZ4 * 8)
        fail($sformatf("CALS3 IV op=09: 10 s pulse landed at 2.5s + %0d cycles", dt1));

      // Opcodes A (30 s) and B (60 s): 0 falls in 2.5 s (KIT15 CALS3 IV op=0A, 0B).
      d4_send_serial(4'hA);
      d4_count_falls(HZ4 * 5 / 2, f80);
      if (f80 != 0) fail($sformatf("CALS3 IV op=0A: %0d falls in 2.5 s (expected 0)", f80));
      d4_send_serial(4'hB);
      d4_count_falls(HZ4 * 5 / 2, f80);
      if (f80 != 0) fail($sformatf("CALS3 IV op=0B: %0d falls in 2.5 s (expected 0)", f80));

      // KIT15 CALS3 IR rows: C (reset), D (run), E (stop) in 1 s interval mode.
      // 1) E stops interval pulses (0 falls in 2.5 s); D resumes them.
      d4_send_serial(4'h8);
      d4_wait_fall(HZ4 + HZ4 / 4, dt1);
      if (dt1 < 0) fail("CALS3 IR setup: op=08 did not fire");
      d4_send_serial(4'hE);
      d4_count_falls(HZ4 * 5 / 2, f80);
      if (f80 != 0)
        fail($sformatf("CALS3 IR op=0E (stop): %0d falls in 2.5 s (expected 0)", f80));
      d4_send_serial(4'hD);
      d4_count_falls(HZ4 * 5 / 2, f80);
      if (f80 < 2 || f80 > 3)
        fail($sformatf("CALS3 IR op=0D (resume): %0d falls in 2.5 s (expected 2-3)", f80));

      // 2) D while already running keeps the 1 s interval phase (does not reset).
      d4_send_serial(4'h8);
      d4_wait_fall(HZ4 + HZ4 / 4, dt1);
      repeat (HZ4 * 3 / 10) @(posedge clk); // 0.3 s into period
      d4_send_serial(4'hD);
      d4_wait_fall(HZ4, dt2);
      $display("  CALS3 IR op=0D (mid-period): next fall in %0d cycles (exp ~%0d)", dt2, HZ4 * 7 / 10);
      if (dt2 < HZ4 * 6 / 10 || dt2 > HZ4 * 8 / 10)
        fail($sformatf("CALS3 IR op=0D reset phase: next fall in %0d cycles, expected ~%0d", dt2, HZ4 * 7 / 10));

      // 3) C resets the interval countdown (0.7 s into 1 s period -> delayed past 0.5 s, fires ~1.0 s).
      d4_send_serial(4'h8);
      d4_wait_fall(HZ4 + HZ4 / 4, dt1);
      repeat (HZ4 * 7 / 10) @(posedge clk); // 0.7 s into period (0.3 s before next pulse)
      d4_send_serial(4'hC);
      d4_count_falls(HZ4 / 2, f80);         // next 0.5 s must be quiet
      if (f80 != 0)
        fail($sformatf("CALS3 IR op=0C (reset): pulse fired within 0.5 s (%0d falls)", f80));
      d4_wait_fall(HZ4 * 3 / 4, dt2);       // should fire ~0.5 s later (~1.0 s after op=C)
      $display("  CALS3 IR op=0C (reset): next fall at 0.5 s + %0d cycles (exp ~%0d)", dt2, HZ4 / 2);
      if (dt2 < 0)
        fail("CALS3 IR op=0C (reset): interval timer stopped instead of continuing after reset");

      // 4) Opcodes C, D, E must leave TP mode 4 (64 Hz) undisturbed (KIT14 CALS2 op=0C/0D/0E).
      d4_send_serial(4'h4);
      d4_w128(8'h80);
      d4_send_serial(4'hC); d4_count_falls(win250, f80);
      if (f80 < 15 || f80 > 17)
        fail($sformatf("CALS2 OP op=0C disturbed TP 64 Hz: %0d falls in 0.25 s, expected 16", f80));
      d4_send_serial(4'hD); d4_count_falls(win250, f80);
      if (f80 < 15 || f80 > 17)
        fail($sformatf("CALS2 OP op=0D disturbed TP 64 Hz: %0d falls in 0.25 s, expected 16", f80));
      d4_send_serial(4'hE); d4_count_falls(win250, f80);
      if (f80 < 15 || f80 > 17)
        fail($sformatf("CALS2 OP op=0E disturbed TP 64 Hz: %0d falls in 0.25 s, expected 16", f80));
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CALENDAR_XE10: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_CALENDAR_XE10: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_CALENDAR_XE10: TIMEOUT");
  end

endmodule

`default_nettype wire
