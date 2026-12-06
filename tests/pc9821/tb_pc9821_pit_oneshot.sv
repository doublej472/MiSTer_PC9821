
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT_ONESHOT: PIT modes 1, 4 and 5 are ONE-SHOTS that raise exactly one OUT rising edge (one IRQ0) per count write and never oscillate: after the control word OUT is HIGH in modes 1/4/5 (only mode 0 starts low), a mode-4/5 count makes one OUT low strobe of one PIT clock about N clocks after the write and then OUT stays high while the counter wraps, and a mode-1 count (software-triggered here, as NP2kai counts it) takes OUT low and back high once at terminal count; the read-back status byte returns the control word's bits 5:0 as written (mode 6 stays 6, the BCD bit is kept), not a normalised mode. The read-back status byte's RW field (bits 5:4) is the written control word's own for the single-byte formats too (RL=1 reads 0x14 for control 0x14, RL=2 reads 0x28 for control 0x68), not a fixed LSB+MSB (NP2kai pit_setflag).

// 8254 datasheet (Intel 231164) Mode 4: OUT is high after the control word in modes 1/4/5, one pulse at terminal count.
// NP2kai io/pit.c systimer() re-arms only modes 2/3; pit_setflag() `ctrl = (value & 0x3f) | PIT_STAT_CMD` gives the read-back status.
// MAME pit8253.cpp starts modes 1/5 on a GATE edge its PC-98 driver never drives; NP2kai counts them from the count write, as asserted.

module tb_pc9821_pit_oneshot;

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

  localparam integer N = 20;

  integer errors = 0;
  integer rises = 0, falls = 0;
  integer t_write = 0, t_fall = -1, t_rise = -1;
  integer cyc = 0;
  reg     out0_q = 1'b0;
  reg     [7:0] st;

  always @(posedge clk) begin
    cyc <= cyc + 1;
    out0_q <= out0;
    if (rst_n && out0 && !out0_q) begin rises <= rises + 1; if (t_rise < 0) t_rise <= cyc; end
    if (rst_n && !out0 && out0_q) begin falls <= falls + 1; if (t_fall < 0) t_fall <= cyc; end
  end

  // ==== STIMULUS ====
  task write_pit(input [1:0] port, input [7:0] value);
    begin
      @(negedge clk);
      addr = port; din = value; cs = 1; wr = 1;
      @(posedge clk);
      @(negedge clk);
      cs = 0; wr = 0;
    end
  endtask

  task read_pit(input [1:0] port, output [7:0] value);
    begin
      @(negedge clk);
      addr = port; cs = 1; rd = 1;
      #1 value = dout;
      @(posedge clk);
      @(negedge clk);
      cs = 0; rd = 0;
    end
  endtask

  task clear_counts;
    begin
      @(negedge clk);
      rises = 0; falls = 0; t_fall = -1; t_rise = -1;
    end
  endtask

  // ==== CHECKS ====
  task expect_int(input [8*48-1:0] name, input integer got, input integer lo, input integer hi);
    begin
      if (got < lo || got > hi) begin
        $display("MISMATCH %0s: got %0d, want %0d..%0d", name, got, lo, hi);
        errors = errors + 1;
      end else $display("ok       %0s = %0d", name, got);
    end
  endtask

  task one_shot(input [7:0] ctrl, input [8*16-1:0] tag, input is_strobe);
    begin
      write_pit(2'd3, ctrl);
      repeat (4) @(posedge clk);
      expect_int({tag, " OUT after control word"}, out0, 1, 1);
      clear_counts;
      write_pit(2'd0, N[7:0]);
      write_pit(2'd0, 8'h00);
      t_write = cyc;
      repeat (50 * N * 21) @(posedge clk);
      expect_int({tag, " OUT rising edges"}, rises, 1, 1);
      expect_int({tag, " OUT falling edges"}, falls, 1, 1);
      expect_int({tag, " OUT final level"}, out0, 1, 1);
      if (is_strobe) begin
        expect_int({tag, " strobe width clk_sys"}, t_rise - t_fall, 15, 26);
        expect_int({tag, " strobe start clk_sys"}, t_fall - t_write, (N - 1) * 20, (N + 2) * 21);
      end else begin
        expect_int({tag, " low time clk_sys"}, t_rise - t_fall, (N - 1) * 20, (N + 2) * 21);
      end
    end
  endtask

  initial begin
    repeat (5) @(posedge clk);
    rst_n = 1;
    repeat (5) @(posedge clk);

    one_shot(8'h38, "mode4", 1'b1);
    one_shot(8'h3A, "mode5", 1'b1);
    one_shot(8'h32, "mode1", 1'b0);

    // Read-back status keeps the written mode and BCD bits (NP2kai pit_setflag).
    write_pit(2'd3, 8'h7D);
    write_pit(2'd1, 8'h10);
    write_pit(2'd1, 8'h00);
    write_pit(2'd3, 8'hE4);
    read_pit(2'd1, st);
    expect_int("ch1 status bits 5:0 (0x7D written)", st[5:0], 8'h3D, 8'h3D);
    write_pit(2'd3, 8'hB7);
    write_pit(2'd3, 8'hE8);
    read_pit(2'd2, st);
    expect_int("ch2 status bits 5:0 (0xB7 written)", st[5:0], 8'h37, 8'h37);

    // Status RW field is the control word's own: NP2kai pit_setflag (`ctrl = (value & 0x3f) | PIT_STAT_CMD`).
    write_pit(2'd3, 8'h14);
    write_pit(2'd3, 8'hE2);
    read_pit(2'd0, st);
    expect_int("ch0 status bits 5:0 (0x14 written)", st[5:0], 8'h14, 8'h14);
    write_pit(2'd3, 8'h68);
    write_pit(2'd3, 8'hE4);
    read_pit(2'd1, st);
    expect_int("ch1 status bits 5:0 (0x68 written)", st[5:0], 8'h28, 8'h28);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PIT_ONESHOT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIT_ONESHOT: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_PIT_ONESHOT: TIMEOUT");
  end

endmodule

`default_nettype wire
