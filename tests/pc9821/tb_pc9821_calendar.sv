`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CALENDAR:
// Both uPD4990A/4993A command forms. The serial form is the one the authentic BIOS uses: `send_serial` replays the exact 0x20 byte stream of its send routine (BANK7@0x5DA2, field held at 7, four opcode bits LSB-first on DATA with a CLK each, then an STB pulse) and the clock is read back through the firmware's own 0x33/shr/rcr loop. Also the parallel form's LSB-first bit order (BANK7@0x5D34), the reset and measured register values, and the tick-clear behaviour. The 4993A extended read clocks the 48 payload bits first and then the four bits 1,0,0,0 (docs/probes/TRS.TXT, whose 52-bit captures end 1000; NP2kai io/upd4990.c:49 `uPD4990.reg[UPD4990_REGLEN - 7] = 0x01;`).

module tb_pc9821_calendar;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;

  reg  [55:0] rtc_bcd = 56'h05_26_09_12_12_34_56;
  reg         rtc_load = 0;

  reg         cmd_we = 0, mode_we = 0, tick_we = 0, tick_rd = 0;
  reg  [7:0]  cmd_din = 0, mode_din = 0, tick_din = 0;
  wire [7:0]  mode_dout, tick_dout;
  wire        cdat, irq;
  integer     errors = 0;

  // ==== DUT ====
  localparam integer HZ = 1_024_000;
  pc9821_calendar #(.SYS_CLOCK_HZ(HZ)) /* time-scaled instance */ dut (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(rtc_bcd), .rtc_load(rtc_load),
      .cmd_we(cmd_we), .cmd_din(cmd_din),
      .mode_we(mode_we), .mode_din(mode_din), .mode_dout(mode_dout),
      .tick_we(tick_we), .tick_din(tick_din), .tick_dout(tick_dout),
      .tick_rd(tick_rd),
      .cdat(cdat), .irq(irq));
  // ==== STIMULUS ====

  task fail(input [8*72-1:0] message);
    begin
      $display("FAIL: %0s", message);
      errors = errors + 1;
    end
  endtask

  task cal_write(input [7:0] d);
    begin
      @(negedge clk);
      cmd_din = d; cmd_we = 1;
      @(negedge clk);
      cmd_we = 0;
    end
  endtask

  task cal_mode(input [7:0] d);
    begin
      @(negedge clk);
      mode_din = d; mode_we = 1;
      @(negedge clk);
      mode_we = 0;
    end
  endtask

  task cal_tick(input [7:0] d);
    begin
      @(negedge clk);
      tick_din = d; tick_we = 1;
      @(negedge clk);
      tick_we = 0;
    end
  endtask

  // The firmware's send routine (BANK7@0x5DA2), byte for byte: the 3-bit field is held at 7, each opcode bit
  // goes out on DATA (bit 5) LSB-first with a CLK rising edge, and then a STB pulse latches the command from
  // the serial register.
  task send_serial(input [3:0] opcode);
    integer i;
    reg [3:0] ah;
    reg [7:0] al;
    begin
      ah = opcode;
      for (i = 0; i < 4; i = i + 1) begin
        al = ah[0] ? 8'h27 : 8'h07;
        cal_write(al);
        cal_write(al | 8'h10);
        ah = ah >> 1;
      end
      al = al & 8'hEF;
      cal_write(al);
      cal_write(al | 8'h08);
      cal_write(al & 8'hF7);
    end
  endtask

  // The firmware's read loop (BANK7@0x5D3A-0x5D51): each bit is sampled from 0x33 bit 0, a CLK rising edge
  // walks the shift register on, and the byte is assembled with the shr/rcr pair so the first bit out lands
  // in bit 0.
  task read_fields(input integer skip, input [7:0] clk_hi, input [7:0] clk_lo,
                   output [7:0] f0, output [7:0] f1, output [7:0] f2,
                   output [7:0] f3, output [7:0] f4, output [7:0] f5);
    integer i, b;
    reg [7:0] acc;
    reg       bitv;
    begin
      for (i = 0; i < skip; i = i + 1) begin
        cal_write(clk_hi);
        cal_write(clk_lo);
      end
      for (b = 0; b < 6; b = b + 1) begin
        acc = 8'h00;
        for (i = 0; i < 8; i = i + 1) begin
          bitv = cdat;
          cal_write(clk_hi);
          cal_write(clk_lo);
          acc = (acc >> 1) | (bitv << 7);
        end
        case (b)
          0: f0 = acc;
          1: f1 = acc;
          2: f2 = acc;
          3: f3 = acc;
          4: f4 = acc;
          5: f5 = acc;
        endcase
      end
    end
  endtask

  task read_clock(input integer skip, output [7:0] f0, output [7:0] f1,
                  output [7:0] f2, output [7:0] f3, output [7:0] f4,
                  output [7:0] f5);
    begin
      cal_write(8'h0b);
      cal_write(8'h03);
      cal_write(8'h09);
      cal_write(8'h01);
      read_fields(skip, 8'h13, 8'h03, f0, f1, f2, f3, f4, f5);
    end
  endtask

  task firmware_read_clock(output [7:0] f0, output [7:0] f1,
                           output [7:0] f2, output [7:0] f3, output [7:0] f4,
                           output [7:0] f5);
    begin
      send_serial(4'h3);
      send_serial(4'h1);
      read_fields(0, 8'h17, 8'h07, f0, f1, f2, f3, f4, f5);
    end
  endtask

  // The authentic reader takes exactly 48 clocks (BANK7@0x5D22), so the payload must occupy the FIRST 48 out
  // and anything the uPD4993A form adds must come AFTER it.
  task read_stream(output [51:0] bits);
    integer i;
    begin
      bits = 52'h0;
      for (i = 0; i < 52; i = i + 1) begin
        bits = (bits << 1) | {51'b0, cdat};
        cal_write(8'h17);
        cal_write(8'h07);
      end
    end
  endtask

  function [7:0] brev(input [7:0] v);
    brev = {v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7]};
  endfunction
  wire [51:0] want_stream = {brev(8'h56), brev(8'h34), brev(8'h12),
                             brev(8'h12), brev(8'h95), brev(8'h26), 4'b1000};

  reg [51:0] stream;
  reg [7:0] s, m, h, d, mw, y;
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    rst_n = 1;
    @(negedge clk);
    rtc_load = 1;
    @(negedge clk);
    rtc_load = 0;
    repeat (4) @(posedge clk);

    if (mode_dout !== 8'hEF) fail("0x22 did not power up 0xEF (4993 mode set)");
    if (tick_dout !== 8'h81) fail("0x128 did not power up as 0x81 (1/32 s)");
    if (irq !== 1'b0)        fail("IRQ15 asserted at reset");

    cal_mode(8'hEF);
    if (mode_dout !== 8'hEF) fail("0x22 mode latch did not store 0xEF");

    // The SERIAL command channel, which is the only form the authentic firmware uses (BANK7@0x5DA2): opcode 3
    // then opcode 1 over the field-7 DATA/CLK/STB sequence, then the firmware's own 0x33 read loop.
    firmware_read_clock(s, m, h, d, mw, y);
    $display("serial read: sec=%02x min=%02x hour=%02x day=%02x mw=%02x year=%02x",
             s, m, h, d, mw, y);
    if (s  !== 8'h56) fail("serial TIMEREAD: seconds read back wrong");
    if (m  !== 8'h34) fail("serial TIMEREAD: minutes read back wrong");
    if (h  !== 8'h12) fail("serial TIMEREAD: hour read back wrong");
    if (d  !== 8'h12) fail("serial TIMEREAD: day read back wrong");
    if (mw !== 8'h95) fail("serial TIMEREAD: month|weekday read back wrong");
    if (y  !== 8'h26) fail("serial TIMEREAD: year read back wrong");

    read_clock(0, s, m, h, d, mw, y);
    $display("read: sec=%02x min=%02x hour=%02x day=%02x mw=%02x year=%02x",
             s, m, h, d, mw, y);
    if (s  !== 8'h56) fail("seconds read back wrong");
    if (m  !== 8'h34) fail("minutes read back wrong");
    if (h  !== 8'h12) fail("hour read back wrong");
    if (d  !== 8'h12) fail("day read back wrong");
    if (mw !== 8'h95) fail("month|weekday read back wrong");
    if (y  !== 8'h26) fail("year read back wrong");

    read_clock(0, s, m, h, d, mw, y);
    if (s !== 8'h56 || y !== 8'h26) fail("second read did not repeat the time");

    send_serial(4'h3);
    send_serial(4'h1);
    read_stream(stream);
    $display("stream=%013x want=%013x", stream, want_stream);
    if (stream[51:4] !== want_stream[51:4])
      fail("extended read: the payload does not come out first");
    if (stream[3:0] !== 4'b1000)
      fail("extended read: the four extra bits are not the reference's 1,0,0,0");

    cal_mode(8'h00);
    read_clock(0, s, m, h, d, mw, y);
    if (s !== 8'h56 || m !== 8'h34 || h !== 8'h12 ||
        d !== 8'h12 || mw !== 8'h95 || y !== 8'h26)
      fail("plain 48-bit form misread");

    cal_tick(8'h82);
    if (tick_dout !== 8'h82) fail("0x128 read did not report rate 2 (off)");
    repeat (HZ / 16 + 100) @(posedge clk);
    if (irq !== 1'b0) fail("IRQ15 changed while the tick is off");
    if (tick_dout !== 8'h82) fail("0x128 tick flag set while the tick is off");
    cal_tick(8'h81);
    if (tick_dout !== 8'h81) fail("0x128 read did not report rate 1");
    begin : wait_tick
      integer waited;
      waited = 0;
      while (tick_dout[4] !== 1'b1 && waited < (HZ / 16 + 100)) begin
        @(posedge clk);
        #1;
        waited = waited + 1;
      end
      if (tick_dout[4] !== 1'b1) fail("the 32 Hz tick did not fire within 1/16 s");
    end
    // The tick sets the tick flag, bit 4 (the Xe10 reads 0x91 with a tick unread,
    // docs/probes/XE10T-XE10-AUDIT.TXT CAL128 `v=91`), and IRQ15 rises at the end of the tick's short low
    // pulse (docs/probes/KIT2-XE10-AUDIT2.TXT:27-41, 1-2 ARTIC ticks low); reading 0x128 clears the flag (0x81
    // after it) and leaves the line high (`cfg=81 mode=R ... ones=97790`).
    if (irq !== 1'b0) fail("IRQ15 is not low in the tick's pulse");
    if (tick_dout !== 8'h91) fail("0x128 did not report the tick flag (0x91) with a tick unread");
    repeat (300) @(posedge clk);
    if (irq !== 1'b1) fail("the tick did not raise IRQ15 at its pulse's end");
    // R97: writing 0x128 must not clear bit 4 (tick flag); only reading 0x128 clears it (docs/dev/calendar.md).
    cal_tick(8'h81);
    if (tick_dout !== 8'h91) fail("writing 0x128 cleared the tick flag (expected 0x91 until read)");
    @(negedge clk); tick_rd = 1;
    @(negedge clk); tick_rd = 0;
    repeat (2) @(posedge clk);
    if (irq !== 1'b1) fail("the 0x128 read lowered IRQ15 (the Xe10's line stays high)");
    if (tick_dout !== 8'h81) fail("the 0x128 read did not clear the tick flag (0x81)");

    cal_mode(8'hEF);
    rtc_bcd[7:0] = 8'h59;
    @(negedge clk); rtc_load = 1; @(negedge clk); rtc_load = 0;
    repeat (HZ + 4) @(posedge clk);
    firmware_read_clock(s, m, h, d, mw, y);
    if (s !== 8'h00 || m !== 8'h35) fail("seconds roll-over did not carry into minutes");
  // ==== VERDICT ====

    if (errors == 0) begin
      $display("TB_PC9821_CALENDAR: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_CALENDAR: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_CALENDAR: timeout");
  end

endmodule
