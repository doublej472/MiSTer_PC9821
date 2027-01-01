`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The uPD4990A/4993A serial protocol against NP2kai io/upd4990.c and the machine's own captured stream (docs/probes/TRS.TXT, /TIMEREF and /TIMESET): the 48 payload bits come out first and are followed by the 0x01 the reference loads into reg[1] (the machine's 52-bit captures end 1,0,0,0), a register-hold (opcode 0) DISARMS the output walk, and the serial opcode is decoded as the full four bits (NP2kai io/upd4990.c:26), so 0xA the 30-second interrupt command does not alias TIMESET.
module tb_pc9821_calendar_protocol;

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
  pc9821_calendar #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .rst_n(rst_n),
      .rtc_bcd(rtc_bcd), .rtc_load(rtc_load),
      .cmd_we(cmd_we), .cmd_din(cmd_din),
      .mode_we(mode_we), .mode_din(mode_din), .mode_dout(mode_dout),
      .tick_we(tick_we), .tick_din(tick_din), .tick_dout(tick_dout),
      .tick_rd(tick_rd),
      .cdat(cdat), .irq(irq));

  // ==== STIMULUS ====
  task fail(input [8*128-1:0] message);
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

  task clk_bit;
    begin
      cal_write(8'h17);
      cal_write(8'h07);
    end
  endtask

  // One payload bit, in the machine's own encoding (BANK7@0x5D76-0x5D8E): the field held at 7 with the bit
  // on DATA (bit 5), then a CLK rise and fall.
  task send_data_bit(input b);
    begin
      cal_write(b ? 8'h27 : 8'h07);
      cal_write(b ? 8'h37 : 8'h17);
      cal_write(b ? 8'h27 : 8'h07);
    end
  endtask

  task send_time(input [7:0] sec, input [7:0] min, input [7:0] hour,
                 input [7:0] day, input [7:0] mw,  input [7:0] year);
    integer i, k;
    reg [7:0] f [0:5];
    begin
      f[0] = sec; f[1] = min; f[2] = hour; f[3] = day; f[4] = mw; f[5] = year;
      for (i = 0; i < 6; i = i + 1)
        for (k = 0; k < 8; k = k + 1)
          send_data_bit(f[i][k]);
    end
  endtask

  task read_clock(output [7:0] sec, output [7:0] min, output [7:0] hour,
                  output [7:0] day, output [7:0] mw,  output [7:0] year);
    integer i, k;
    reg [7:0] b;
    reg [7:0] got [0:5];
    begin
      send_serial(4'd3);
      send_serial(4'd1);
      for (i = 0; i < 6; i = i + 1) begin
        b = 8'h00;
        for (k = 0; k < 8; k = k + 1) begin
          b[k] = cdat;
          clk_bit;
        end
        got[i] = b;
      end
      sec = got[0]; min = got[1]; hour = got[2];
      day = got[3]; mw  = got[4]; year = got[5];
    end
  endtask

  task read_stream(output [51:0] bits);
    integer i;
    reg [51:0] acc;
    begin
      send_serial(4'd3);
      send_serial(4'd1);
      acc = 52'h0;
      for (i = 0; i < 52; i = i + 1) begin
        acc[i] = cdat;
        clk_bit;
      end
      bits = acc;
    end
  endtask

  reg [7:0] s, m, h, d, mw, y;
  reg [51:0] stream;

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    rst_n = 1;
    @(negedge clk); rtc_load = 1;
    @(negedge clk); rtc_load = 0;
    repeat (4) @(posedge clk);

    cal_mode(8'hEF);

    // ---- A. the emitted stream: 48 payload bits, then the reference's 0x01 nibble TRS.TXT TIMEREF/ 52-bit
    // capture: payload at bit 0 (sec=05 min=01 hour=00 day=00 mon/wday=00 year=00) then 1000. NP2kai produces
    // the same trailing nibble.
    read_stream(stream);
    $display("stream=%013x", stream);
    if (stream[47:0] !== 48'h2695_1212_3456)
      fail("the 48 payload bits (sec/min/hour/day/mon|wday/year) are not the loaded time");
    if (stream[51:48] !== 4'b0001)
      fail("bits 48-51 are not the reference's 1,0,0,0 (NP2kai reg[1]=0x01; TRS.TXT 1000)");

    // ---- B. register hold (opcode 0) must disarm the output walk (NP2kai io/upd4990.c:29-30 sets regsft = 0
    // on a hold, and only SHIFT arms the walk-out). Observe strictly via cdat:
    //   1) After TIMEREAD + SHIFT, clocking walks out bits [1:0] of sec=0x56 (0 then 1).
    //   2) After HOLD (opcode 0), cdat drops to the 1 Hz wave (0) and 16 data clocks must NOT shift sreg:
    //      re-arming SHIFT (without TIMEREAD) must resume at bit 6 of the payload (2 clocked + 4 during
    //      send_serial(0)), not 16 bits later.
    begin : hold_disarms_walk
      reg [1:0] first2;
      reg [7:0] after_hold;
      integer i;
      send_serial(4'd3);
      send_serial(4'd1);
      first2[0] = cdat; clk_bit;
      first2[1] = cdat; clk_bit;
      if (first2 !== 2'b10)
        fail("SHIFT (opcode 1) did not arm the output walk (expected sec[1:0]=2'b10)");
      send_serial(4'd0);
      if (cdat !== 1'b0)
        fail("register-hold (opcode 0) did not switch cdat to 1 Hz wave (expected 0)");
      for (i = 0; i < 16; i = i + 1)
        send_data_bit(1'b1);
      // Re-arm SHIFT without TIMEREAD and read 8 bits: payload 48'h2695_1212_3456 >> 6 -> low byte is {8'h34[5:0], 8'h56[7:6]} = 8'hD1.
      send_serial(4'd1);
      after_hold = 8'h00;
      for (i = 0; i < 8; i = i + 1) begin
        after_hold[i] = cdat;
        clk_bit;
      end
      if (after_hold !== 8'hD1)
        fail("register-hold (opcode 0) left the output walk armed (clocks during HOLD shifted sreg)");
    end

    // ---- C. a serial opcode with bit 3 set is not an alias of opcodes 0-3: 0xA is the uPD4990A's
    // 30-second interval command (KIT14-XE10-CALS2.TXT:234, KIT15-XE10-CALS3.TXT:52), so it must not
    // alias TIMESET (0x2) or disturb the calendar counters or CDAT HOLD mode.
    send_serial(4'd1);
    send_time(8'h00, 8'h00, 8'h00, 8'h01, 8'h11, 8'h01);
    send_serial(4'hA);                                  // uPD4990A: 30 s interval mode
    send_serial(4'h0);                                  // HOLD: CDAT returns to 1 Hz wave (0 right after load)
    if (cdat !== 1'b0)
      fail("serial opcode 0xA disturbed HOLD CDAT state");
    read_clock(s, m, h, d, mw, y);
    if (s !== 8'h56 || m !== 8'h34 || h !== 8'h12 ||
        d !== 8'h12 || mw !== 8'h95 || y !== 8'h26)
      fail("serial opcode 0xA aliased to TIMESET: the counters moved off the framework time");
    send_serial(4'h4);                                  // restore default 64 Hz TP mode

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CALENDAR_PROTOCOL: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_CALENDAR_PROTOCOL: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_CALENDAR_PROTOCOL: timeout");
  end

endmodule
