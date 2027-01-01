`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT_PITX: PIT channel 0 replays three rows of the Xe10's XE10S /PITX (kit 13, docs/probes/KIT13-XE10-PITX.TXT, ARTIC ticks of 8 PIT clocks). PBCD (control 35h, count bytes 00h 10h): the channel counts in BCD, so the reload period is 1000 PIT clocks (Xe10 `wr=113,236,362,488,611,737`, 123-126 ticks apart) and every latched count is a BCD number in 1..1000 that falls by the PIT clocks elapsed between latches (Xe10 `cnt=0989,0979,0971,...`); the read-back status is B5h; in mode 3 (control 37h) each element reads as an even BCD number falling by 2 per clock (8254 data sheet). PRL3 (control 36h, 1000h): the low byte 80h alone, written at an OUT rise, leaves the halves at 2048 clocks (Xe10 PRL3L `oc=260,513,768`), and the high byte 20h, written 1000 clocks into a half, loads 2080h at the write, so the first OUT change comes a full 4160-clock half after it (Xe10 PRL3H `oc=520,1040,1560`; a load deferred to the half's end would give a first change within 2048). PRL0 (control 30h, 1000h running 100 ticks, then the low byte 00h alone): counting stops at the first byte of a two-byte count, so two latched counts 13 ticks apart are equal (Xe10 `c1=0CC8 c2=0CC8 st=30`), the high byte 10h loads 1000h (`c3=0FFF st2=30`); and, after the terminal count, a first byte takes OUT low at once (8254 data sheet, mode 0). PLAT (control 30h, 1000h running): a second counter-latch command 13 ticks after the first, before any read, is ignored, so the word read is the first latch's (Xe10 `v1=D00C v2=0C53`: 0CD0h, 125 counts above the next latch), and E2h, 30h, E2h then reads status 70h (`s1=70`). FAIL-FIRST: the core's run of the same binary (docs/probes/core/KIT13-CORE-9511e55a0-s3-PITX.TXT) counts PBCD in binary (`wr=503,1015,...`, 4096 clocks, `cnt=0FF9,...`), keeps counting after PRL0's low byte (`c1=0CC9 c2=0C4C`) and re-latches PLAT (`v1=600C v2=0C58`).

`default_nettype none

module tb_pc9821_pit_pitx;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, wr = 0, rd = 0;
  reg  [1:0] addr = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout;
  wire out0, out1, out2;

  // ==== DUT ====
  pc9821_pit #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .rst_n(rst_n), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .out0(out0), .out1(out1), .out2(out2)
  );

  integer errors = 0;
  // Channel 2 in mode 3, divisor 2 toggles out2 on every PIT source clock.
  reg     ch2_armed = 1'b0;
  reg     out2_prev = 1'b0;
  integer pit_clocks_q = 0;
  always @(posedge clk) begin
    if (!rst_n) begin
      out2_prev    <= 1'b0;
      pit_clocks_q <= 0;
    end else begin
      out2_prev <= out2;
      if (ch2_armed && (out2 !== out2_prev))
        pit_clocks_q <= pit_clocks_q + 1;
    end
  end
  wire integer pit_clocks = pit_clocks_q + ((ch2_armed && (out2 !== out2_prev)) ? 1 : 0);

  // ==== STIMULUS ====
  task automatic write_pit(input [1:0] port, input [7:0] value);
    begin
      @(negedge clk);
      addr = port; din = value; cs = 1; wr = 1;
      @(negedge clk);
      cs = 0; wr = 0;
    end
  endtask

  task automatic read_pit(input [1:0] port, output [7:0] value);
    begin
      @(negedge clk);
      addr = port; cs = 1; rd = 1;
      #1 value = dout;
      @(negedge clk);
      cs = 0; rd = 0;
    end
  endtask

  task automatic read_word(output [15:0] value);
    reg [7:0] lo, hi;
    begin
      read_pit(2'd0, lo);
      read_pit(2'd0, hi);
      value = {hi, lo};
    end
  endtask

  task automatic latch_word(output [15:0] value);
    begin
      write_pit(2'd3, 8'h00);
      read_word(value);
    end
  endtask

  task automatic status(output [7:0] st);
    begin
      write_pit(2'd3, 8'hE2);
      read_pit(2'd0, st);
    end
  endtask

  task automatic wait_pit(input integer n);
    integer t_end;
    begin
      t_end = pit_clocks + n;
      while (pit_clocks < t_end) @(posedge clk);
    end
  endtask

  function automatic integer bcd_value(input [15:0] v);
    bcd_value = 32'(v[15:12]) * 1000 + 32'(v[11:8]) * 100 + 32'(v[7:4]) * 10 + 32'(v[3:0]);
  endfunction

  function automatic bit is_bcd(input [15:0] v);
    is_bcd = (v[15:12] <= 9) && (v[11:8] <= 9) && (v[7:4] <= 9) && (v[3:0] <= 9);
  endfunction

  // ==== CHECKS ====
  task automatic fail(input string what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  integer k, t_prev, t_now, at_prev, at_now, fell, elapsed;
  reg [15:0] v, v_prev, c1, c2, c3;
  reg [7:0] st;

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    write_pit(2'd3, 8'hB6);
    write_pit(2'd2, 8'h02);
    write_pit(2'd2, 8'h00);
    ch2_armed = 1'b1;

    // PBCD
    write_pit(2'd3, 8'h35);
    write_pit(2'd0, 8'h00);
    write_pit(2'd0, 8'h10);
    @(posedge out0);
    t_prev = pit_clocks;
    for (k = 0; k < 5; k = k + 1) begin
      @(posedge out0);
      t_now = pit_clocks;
      if (t_now - t_prev < 992 || t_now - t_prev > 1008)
        fail($sformatf("PBCD reload interval %0d PIT clocks, the Xe10 1000 (125 ticks, +/-8)", t_now - t_prev));
      else $display("ok       PBCD reload interval %0d", t_now - t_prev);
      t_prev = t_now;
    end
    wait_pit(200);
    for (k = 0; k < 12; k = k + 1) begin
      at_now = pit_clocks;
      latch_word(v);
      if (!is_bcd(v) || bcd_value(v) < 1 || bcd_value(v) > 1000)
        fail($sformatf("PBCD latched %04x, not a BCD count in 1..1000", v));
      else if (k > 0) begin
        fell = bcd_value(v_prev) - bcd_value(v);
        if (fell < 0) fell = fell + 1000;
        elapsed = at_now - at_prev;
        if (fell < elapsed - 1 || fell > elapsed + 1)
          fail($sformatf("PBCD %04x then %04x: fell %0d over %0d PIT clocks", v_prev, v, fell, elapsed));
        else $display("ok       PBCD %04x then %04x", v_prev, v);
      end
      v_prev = v;
      at_prev = at_now;
      wait_pit(9);
    end
    status(st);
    if (st !== 8'hB5) fail($sformatf("PBCD status %02x, the Xe10 B5", st));
    // Mode 3 in BCD, count 1000: each element reads even and falls by 2 per clock (8254 data sheet, mode 3).
    write_pit(2'd3, 8'h37);
    write_pit(2'd0, 8'h00);
    write_pit(2'd0, 8'h10);
    wait_pit(300);
    for (k = 0; k < 12; k = k + 1) begin
      at_now = pit_clocks;
      latch_word(v);
      if (!is_bcd(v) || v[0] || bcd_value(v) < 2 || bcd_value(v) > 1000)
        fail($sformatf("PBCD mode 3 latched %04x, not an even BCD count in 2..1000", v));
      else if (k > 0) begin
        fell = bcd_value(v_prev) - bcd_value(v);
        if (fell < 0) fell = fell + 1000;
        elapsed = 2 * (at_now - at_prev);
        if (fell < elapsed - 2 || fell > elapsed + 2)
          fail($sformatf("PBCD mode 3 %04x then %04x: fell %0d over %0d PIT clocks", v_prev, v, fell, at_now - at_prev));
        else $display("ok       PBCD mode 3 %04x then %04x", v_prev, v);
      end
      v_prev = v;
      at_prev = at_now;
      wait_pit(9);
    end

    // PRL3
    write_pit(2'd3, 8'h36);
    write_pit(2'd0, 8'h00);
    write_pit(2'd0, 8'h10);
    @(posedge out0);
    write_pit(2'd0, 8'h80);
    t_prev = pit_clocks;
    for (k = 0; k < 6; k = k + 1) begin
      @(out0);
      t_now = pit_clocks;
      if (t_now - t_prev < 2040 || t_now - t_prev > 2056)
        fail($sformatf("PRL3L half %0d PIT clocks after the low byte, the Xe10 2048 (256 ticks, +/-8)", t_now - t_prev));
      t_prev = t_now;
    end
    @(out0);
    wait_pit(1000);
    write_pit(2'd0, 8'h20);
    t_prev = pit_clocks;
    for (k = 0; k < 6; k = k + 1) begin
      @(out0);
      t_now = pit_clocks;
      if (t_now - t_prev < 4152 || t_now - t_prev > 4168)
        fail($sformatf("PRL3H half %0d PIT clocks after the high byte, the Xe10 4160 (520 ticks, +/-8)", t_now - t_prev));
      else $display("ok       PRL3H half %0d", t_now - t_prev);
      t_prev = t_now;
    end

    // PRL0
    write_pit(2'd3, 8'h30);
    write_pit(2'd0, 8'h00);
    write_pit(2'd0, 8'h10);
    wait_pit(800);
    write_pit(2'd0, 8'h00);
    latch_word(c1);
    wait_pit(104);
    latch_word(c2);
    status(st);
    $display("PRL0 c1=%04x c2=%04x st=%02x", c1, c2, st);
    if (c1 < 16'h0CC0 || c1 > 16'h0CE0) fail($sformatf("PRL0 c1 %04x, about 1000h less 800 clocks (Xe10 0CC8)", c1));
    if (c2 !== c1) fail($sformatf("PRL0 c2 %04x moved from c1 %04x after the low byte (Xe10 both 0CC8)", c2, c1));
    if (st !== 8'h30) fail($sformatf("PRL0 status %02x, the Xe10 30", st));
    write_pit(2'd0, 8'h10);
    latch_word(c3);
    status(st);
    $display("PRL0 c3=%04x st2=%02x", c3, st);
    if (c3 < 16'h0FF8 || c3 > 16'h1000) fail($sformatf("PRL0 c3 %04x, the Xe10 0FFF", c3));
    if (st !== 8'h30) fail($sformatf("PRL0 status after the high byte %02x, the Xe10 30", st));
    // Mode 0, a two-byte count: "Writing the first byte disables counting. OUT is set low immediately" (8254 data sheet).
    write_pit(2'd3, 8'h30);
    write_pit(2'd0, 8'h20);
    write_pit(2'd0, 8'h00);
    wait_pit(40);
    if (out0 !== 1'b1) fail("PRL0 OUT0 not high after the terminal count");
    write_pit(2'd0, 8'h20);
    @(negedge clk);
    if (out0 !== 1'b0) fail("PRL0 OUT0 still high after a first byte past the terminal count");
    wait_pit(64);
    if (out0 !== 1'b0) fail("PRL0 OUT0 rose with only the first byte written");
    write_pit(2'd0, 8'h00);
    wait_pit(40);
    if (out0 !== 1'b1) fail("PRL0 OUT0 not high 40 clocks after the 0020h count completed");

    // PLAT
    write_pit(2'd3, 8'h30);
    write_pit(2'd0, 8'h00);
    write_pit(2'd0, 8'h10);
    wait_pit(800);
    write_pit(2'd3, 8'h00);
    wait_pit(104);
    write_pit(2'd3, 8'h00);
    read_word(c1);
    latch_word(c2);
    write_pit(2'd3, 8'hE2);
    write_pit(2'd3, 8'h30);
    write_pit(2'd3, 8'hE2);
    read_pit(2'd0, st);
    $display("PLAT v1=%04x v2=%04x s1=%02x", c1, c2, st);
    if (c1 - c2 < 16'd100 || c1 - c2 > 16'd130)
      fail($sformatf("PLAT v1 %04x is not the first latch: %0d above v2 %04x (Xe10 0CD0, 125 above 0C53)",
                     c1, c1 - c2, c2));
    if (st !== 8'h70) fail($sformatf("PLAT s1 %02x, the Xe10 70", st));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PIT_PITX: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIT_PITX: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_PIT_PITX: FAIL (watchdog)");
  end

endmodule

`default_nettype wire
