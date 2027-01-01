`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CALENDAR_TICK_PHASE: a 0x128 write does not restart the calendar's interval tick (IRQ15), as kit 2's /AUDIT2 CALIRR rows show (docs/probes/KIT2-XE10-AUDIT2.TXT:31-41: the first fall after 0x128 <- 81, 80 or 83 lands inside one period, at 5311 and 8013 of 9600 ARTIC ticks, 609 and 3366 of 4800, 14994 and 17858 of 19200): on a 1 MHz instance, with the tick running at 0x81, rewriting 0x81 half a period after a tick brings the next fall half a period later (not a whole period), and switching to 0x80 or 0x83 mid-period brings the first fall sooner than the new rate's period; and a write that lands on the cycle of a tick is merged with it (docs/dev/single-cycle-event-discipline.md R4): the tick is judged by the rate and enable written, so 0x80 written there still falls and sets the tick flag (0x90 read back) and 0x82 written there neither falls nor sets it, and the line stays high with the tick off (docs/probes/KIT14-XE10-CALC.TXT, cfg=82 l0=1 nr=0 nf=0). And a clear of bit 7 and its rewrite, back to back, lose no fall: XE10M /IRQS CALPH rows d = 1..15 ms for 80, 81 and 83, one write and clear-then-write, match docs/probes/XAUTO2-XE10-IRQS.TXT:50-60 within 8 ARTIC ticks (FAIL-FIRST: the old RTL put every clear-then-write row a period late). And the k=D clear and rewrite 0 to 7.5 ms after a 0x80 fall (XE15C /CALC2) brings the first fall on the running chain: 31 of the Xe10's 32 cfg-81 and cfg-83 trials within 8 ARTIC ticks (docs/probes/KIT15-XE10-CALC2.TXT:27, :29); the first cfg-83 trial, which follows the cfg-81 row at another phase, is not replayed.
// WHERE THE EXPECTED VALUES COME FROM: kit 2's /AUDIT2 run on the Xe10, docs/probes/KIT2-XE10-AUDIT2.TXT,
// the CALIRR rows. Each row writes its 0x128 value, reads 0x128, takes its time origin from the ARTIC
// counter, then samples the line for 100 ms (tools/hwprobe/xe10t/sec_audit2.inc a2_calirr);
// ==== DUT ====

`default_nettype none

module tb_pc9821_calendar_tick_phase;
  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  localparam integer HZ  = 1_000_000;
  localparam integer P64 = HZ / 64;
  localparam integer P32 = HZ / 32;
  localparam integer P16 = HZ / 16;

  reg        tick_we = 0, tick_rd = 0;
  reg  [7:0] tick_din = 0;
  wire [7:0] mode_dout, tick_dout;
  wire       cdat, irq;

  pc9821_calendar #(.SYS_CLOCK_HZ(HZ)) /* time-scaled instance */ dut (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(56'd0), .rtc_load(1'b0),
      .cmd_we(1'b0), .cmd_din(8'h00),
      .mode_we(1'b0), .mode_din(8'h00), .mode_dout(mode_dout),
      .tick_we(tick_we), .tick_rd(tick_rd), .tick_din(tick_din), .tick_dout(tick_dout),
      .cdat(cdat), .irq(irq));

  integer errors = 0;
  task automatic fail(input string message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS ====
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
  task automatic cycles_to_fall(input integer limit, output integer n);
    reg prev;
    begin
      n = 0;
      prev = irq;
      forever begin
        @(posedge clk); #1;
        n = n + 1;
        if (prev && !irq) disable cycles_to_fall;
        if (n > limit) begin n = -1; disable cycles_to_fall; end
        prev = irq;
      end
    end
  endtask

  // ==== XE10M /IRQS CALPH ====
  // docs/probes/XAUTO2-XE10-IRQS.TXT:50-60: with 0x80 running, d = 1..15 ms after a fall, 0x128 <- cfg (W) or cfg & 7F
  // then cfg (D); ARTIC ticks (307.2 kHz) from the last write to the next fall. Rows 80 W, 80 D, 81 W, 81 D, 83 W, 83 D.
  localparam integer CHZ  = 1_228_800;   // 4 clocks per ARTIC tick
  localparam integer CPER = 4800 * 4;    // 1/64 s
  localparam integer XE10_W2F [0:5][1:15] = '{
    '{4492, 4185, 3878, 3572, 3264, 2958, 2650, 2343, 2036, 1729, 1422, 1115, 808, 501, 196},
    '{4493, 4185, 3879, 3571, 3264, 2956, 2650, 2343, 2036, 1729, 1423, 1115, 808, 500, 193},
    '{4492, 4185, 3878, 3572, 3265, 2957, 2650, 2343, 2037, 1731, 1423, 1115, 808, 501, 194},
    '{4491, 4186, 3878, 3571, 3264, 2957, 2651, 2342, 2035, 1729, 1421, 1115, 808, 501, 194},
    '{14094, 13787, 13481, 13173, 12868, 12560, 12253, 11944, 11638, 11331, 11024, 10718, 10410, 10103, 9798},
    '{14096, 13787, 13479, 13174, 12866, 12561, 12252, 11946, 11640, 11331, 11025, 10718, 10410, 10103, 9796}};
  reg        c_rst_n = 0, c_we = 0;
  reg  [7:0] c_din = 0;
  wire       c_irq;
  pc9821_calendar #(.SYS_CLOCK_HZ(CHZ)) /* time-scaled instance */ calph (
      .clk(clk), .rst_n(c_rst_n),
      .rtc_bcd(56'd0), .rtc_load(1'b0),
      .cmd_we(1'b0), .cmd_din(8'h00),
      .mode_we(1'b0), .mode_din(8'h00), .mode_dout(),
      .tick_we(c_we), .tick_rd(1'b0), .tick_din(c_din), .tick_dout(),
      .cdat(), .irq(c_irq));
  task automatic c_write(input [7:0] d);
    begin
      @(negedge clk); c_din = d; c_we = 1;
      @(negedge clk); c_we = 0;
    end
  endtask
  task automatic c_fall(input integer limit, output integer n);
    reg prev;
    begin
      n = 0;
      prev = c_irq;
      forever begin
        @(posedge clk); #1;
        n = n + 1;
        if (prev && !c_irq) disable c_fall;
        if (n > limit) begin n = -1; disable c_fall; end
        prev = c_irq;
      end
    end
  endtask
  task automatic calph_rows;
    integer r, d, w2f, f2f, per;
    reg [7:0] cfg;
    begin
      c_rst_n = 1;
      for (r = 0; r < 6; r = r + 1) begin
        cfg = (r < 2) ? 8'h80 : (r < 4) ? 8'h81 : 8'h83;
        per = (r < 2) ? 4800 : (r < 4) ? 9600 : 19200;
        for (d = 1; d <= 15; d = d + 1) begin
          // The rows' phase: the 0x80 fall before them is one step past a 1/16 s fall.
          c_write(8'h83);
          repeat (2) c_fall(9 * CPER, w2f);
          repeat (100) @(posedge clk);
          c_write(8'h80);
          c_fall(2 * CPER, w2f);
          if (w2f < 0) fail("CALPH: no 0x80 fall to start from");
          repeat (d * CHZ / 1000) @(posedge clk);
          if (r % 2 == 1) c_write(cfg & 8'h7F);
          c_write(cfg);
          c_fall(9 * CPER, w2f);
          c_fall(9 * CPER, f2f);
          w2f = w2f / 4;
          f2f = (f2f + 2) / 4;
          if (w2f < XE10_W2F[r][d] - 8 || w2f > XE10_W2F[r][d] + 8)
            fail($sformatf("CALPH cfg=%02x k=%s d=%0d: first fall %0d ticks after the write, the Xe10 %0d",
                           cfg, (r % 2 == 1) ? "D" : "W", d, w2f, XE10_W2F[r][d]));
          if (f2f < per - 2 || f2f > per + 2)
            fail($sformatf("CALPH cfg=%02x d=%0d: %0d ticks between falls, not %0d", cfg, d, f2f, per));
        end
      end
    end
  endtask

  // ==== XE15C /CALC2 ====
  // docs/probes/KIT15-XE10-CALC2.TXT:27 (cfg 81) and :29 (cfg 83): IR7 masked, 0x128 <- 80, a fall, then at fall + off
  // ARTIC ticks 0x128 <- cfg & 7F, cfg (k=D) and w2f to the next fall: 32 trials each, off 0 to 7.5 ms in 0.5 ms steps,
  // twice. Each trial follows the previous one's cfg falls. The first cfg-83 trial follows the cfg-81 row and the
  // console line after it, at another phase of the running chain (w2f 19201), so it is not replayed.
  localparam integer C2_OFF [0:1][0:31] = '{'{4, 156, 310, 464, 618, 772, 927, 1080, 1234, 1387, 1542, 1696, 1850, 2004, 2158, 2311, 3, 155, 310, 464, 618, 771, 926, 1080, 1233, 1387, 1542, 1696, 1850, 2004, 2158, 2312},
                                            '{3, 156, 310, 464, 618, 773, 927, 1080, 1234, 1389, 1542, 1696, 1851, 2004, 2158, 2312, 4, 155, 311, 464, 618, 772, 926, 1080, 1234, 1387, 1541, 1696, 1849, 2003, 2158, 2312}};
  localparam integer C2_W2F [0:1][0:31] = '{'{4797, 4645, 4491, 4337, 4183, 4029, 3875, 3721, 3567, 3414, 3259, 3105, 2951, 2797, 2643, 2490, 4798, 4646, 4491, 4338, 4183, 4030, 3874, 3721, 3569, 3414, 3259, 3105, 2952, 2798, 2643, 2489},
                                            '{19201, 14247, 14093, 13940, 13785, 13630, 13476, 13323, 13170, 13014, 12861, 12707, 12553, 12400, 12246, 12091, 14400, 14248, 14093, 13938, 13785, 13630, 13478, 13323, 13170, 13016, 12863, 12707, 12554, 12400, 12245, 12092}};
  task automatic calc2_rows;
    integer r, t, w2f;
    reg [7:0] cfg;
    begin
      c_rst_n = 1;
      for (r = 0; r < 2; r = r + 1) begin
        cfg = (r == 0) ? 8'h81 : 8'h83;
        for (t = 0; t < 32; t = t + 1) begin
          if (!(r == 1 && t == 0)) begin
            c_write(cfg);
            repeat (2) c_fall(9 * CPER, w2f);
            c_write(8'h80);
            c_fall(2 * CPER, w2f);
            if (w2f < 0) fail("CALC2: no 0x80 fall to start from");
            repeat (C2_OFF[r][t] * 4) @(posedge clk);
            c_write(cfg & 8'h7F);
            c_write(cfg);
            c_fall(9 * CPER, w2f);
            w2f = w2f / 4;
            if (w2f < C2_W2F[r][t] - 8 || w2f > C2_W2F[r][t] + 8)
              fail($sformatf("CALC2 cfg=%02x off=%0d: first fall %0d ticks after the write, the Xe10 %0d",
                             cfg, C2_OFF[r][t], w2f, C2_W2F[r][t]));
          end
        end
      end
    end
  endtask

  // ==== CHECKS ====
  integer n, k;
  reg [7:0] v;

  initial begin
    repeat (4) @(negedge clk);
    rst_n = 1;

    // ==== the tick runs at 0x81 (32 Hz); sync to a fall ====
    write_128(8'h81);
    cycles_to_fall(2 * P32, n);
    if (n < 0) fail("no tick at 0x81");
    cycles_to_fall(2 * P32, n);
    if (n < 0 || n < P32 - 4 || n > P32 + 4) fail($sformatf("0x81 period is %0d cycles, not %0d", n, P32));

    // ==== REWRITE 81 half a period after a tick (the R row: 81 after 81) ====
    repeat (P32 / 2 - 1) @(posedge clk);
    write_128(8'h81);
    read_128(v);
    cycles_to_fall(2 * P32, n);
    $display("  REWRITE 81: first fall %0d cycles after the write (period %0d)", n, P32);
    if (n < 0 || n >= P32 - 8)
      fail($sformatf("0x81 rewritten mid-period: first fall after %0d cycles, a whole period (machine: inside one period, 5311 and 8013 of 9600)", n));
    else if (n > P32 / 2 + 8 || n < P32 / 2 - 8)
      fail($sformatf("0x81 rewritten mid-period: first fall after %0d cycles, not the tick's own phase (%0d)", n, P32 / 2));

    // ==== 81 -> 80 (64 Hz) a quarter period after a tick ====
    repeat (P32 / 4) @(posedge clk);
    write_128(8'h80);
    read_128(v);
    cycles_to_fall(2 * P32, n);
    $display("  81->80: first fall %0d cycles after the write (period %0d)", n, P64);
    if (n < 0 || n >= P64 - 8)
      fail($sformatf("0x80 written mid-period: first fall after %0d cycles, not inside one 1/64 s period (machine: 609 and 3366 of 4800)", n));

    // ==== 80 -> 83 (16 Hz) just after a tick ====
    repeat (16) @(posedge clk);
    write_128(8'h83);
    read_128(v);
    cycles_to_fall(2 * P16, n);
    $display("  80->83: first fall %0d cycles after the write (period %0d)", n, P16);
    if (n < 0 || n >= P16 - 8)
      fail($sformatf("0x83 written: first fall after %0d cycles, not inside one 1/16 s period (machine: 14994 and 17858 of 19200)", n));

    // ==== a write on the tick's own cycle (R4 merge) ====
    // Sync to an 0x81 fall (tick_ph was odd and just became even, tick_div just reset to 0).
    // Exactly P64 cycles later is the next 64 Hz step (even tick_ph, where 0x81 would NOT fire,
    // so writing 0x80 on that exact cycle must fire via R4 merge).
    write_128(8'h81);
    cycles_to_fall(2 * P32, n);
    if (n < 0) fail("R4 merge: no 0x81 fall to sync from");
    // read_128 passes 1 posedge (T+1); repeat(P64-2) reaches T+P64-1, then the next posedge is T+P64.
    read_128(v);
    repeat (P64 - 2) @(posedge clk);
    @(negedge clk); tick_din = 8'h80; tick_we = 1;
    @(posedge clk); #1;
    if (irq !== 1'b0) fail("0x80 written on a tick's cycle: the tick did not lower the line");
    @(negedge clk); tick_we = 0;
    read_128(v);
    if (v !== 8'h90) fail($sformatf("0x80 written on a tick's cycle: 0x128 read %02x, not 0x90 (the tick lost)", v));
    // Exactly P64 cycles after that 0x80 tick is the next 64 Hz step (where 0x80 WOULD fire).
    // Since tick_we=0 was at negedge, read_128 crosses 2 posedges (T+1, T+2), so repeat(P64-3) reaches T+P64-1.
    // Writing 0x82 on the next posedge (T+P64) must suppress the tick via R4 merge.
    repeat (P64 - 3) @(posedge clk);
    @(negedge clk); tick_din = 8'h82; tick_we = 1;
    @(posedge clk); #1;
    if (irq !== 1'b1) fail("0x82 written on a tick's cycle: the tick still lowered the line");
    @(negedge clk); tick_we = 0;
    read_128(v);
    if (v !== 8'h82) fail($sformatf("0x82 written on a tick's cycle: 0x128 read %02x, not 0x82", v));
    // docs/probes/KIT14-XE10-CALC.TXT:39 `X CALC C cfg=82 d=0 to=1 l0=1 nr=0 nf=0 e= w2f=0`
    for (k = 0; k < 3 * P64; k = k + 1) begin
      @(posedge clk);
      if (irq !== 1'b1) begin fail("0x82: the line fell with the tick off"); k = 3 * P64; end
    end

    calph_rows();
    calc2_rows();

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CALENDAR_TICK_PHASE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_CALENDAR_TICK_PHASE: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_CALENDAR_TICK_PHASE: TIMEOUT");
  end

endmodule
