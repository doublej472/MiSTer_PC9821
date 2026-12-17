
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT_ONESHOT: PIT modes 1, 4 and 5 are ONE-SHOTS that raise exactly one OUT rising edge per count write and never oscillate where the count loads: after the control word OUT is HIGH in modes 1/4/5 (only mode 0 starts low), a mode-4 count on channel 0 and a mode-5 count on channel 1 make one OUT low strobe of one PIT clock about N clocks after the write and then OUT stays high while the counter wraps, and a mode-1 count on channel 1 (software-triggered, as NP2kai counts it) takes OUT low and back high once at terminal count; channel 0 in modes 1 and 5 never loads a count, as the Xe10 does (XAUTO2-XE10-IRQS.TXT PMODE m=1 st=F2F2F2F2, m=5 st=FAFAFAFA): after the control word and the count 0x1000 the read-back status reads F2 (mode 1) and FA (mode 5) at 0, 100, 300 and 600 ARTIC ticks (OUT 1, NULL COUNT 1), OUT0 makes no edge, and the latched count keeps running down from the previous count (within 3 of it less the PIT clocks elapsed, 8 per ARTIC tick between reads); the read-back status byte returns the control word's bits 5:0 as written (mode 6 stays 6, the BCD bit is kept), not a normalised mode. The read-back status byte's RW field (bits 5:4) is the written control word's own for the single-byte formats too (RL=1 reads 0x14 for control 0x14, RL=2 reads 0x28 for control 0x68), not a fixed LSB+MSB (NP2kai pit_setflag).

// 8254 datasheet (Intel 231164) Mode 4: OUT is high after the control word in modes 1/4/5, one pulse at terminal count.
// NP2kai io/pit.c systimer() re-arms only modes 2/3; pit_setflag() `ctrl = (value & 0x3f) | PIT_STAT_CMD` gives the read-back status.
// Channels 1/2 in modes 1/5: NP2kai counts them from the count write (no capture of these channels).
// Channel 0 in modes 1/5: docs/probes/XAUTO2-XE10-IRQS.TXT:31 `X IRQS PMODE m=1 c=6B54,6846,6207,589E st=F2F2F2F2`
//   and :35 `X IRQS PMODE m=5 c=6B3D,682C,61EE,5889 st=FAFAFAFA` (tools/hwprobe/xe10t/sec_irqs.inc qs_pmode:
//   control 0x30|m<<1, count 0x1000 LSB then MSB, latched count and status at 0/100/300/600 ARTIC ticks);
//   MAME pit8253.cpp loads modes 1/5 only on a GATE rising edge, which pc9801.cpp never drives.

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
  reg     [1:0] mon = 2'd0;
  wire    mon_out = (mon == 2'd1) ? out1 : (mon == 2'd2) ? out2 : out0;

  always @(posedge clk) begin
    cyc <= cyc + 1;
    out0_q <= mon_out;
    if (rst_n && mon_out && !out0_q) begin rises <= rises + 1; if (t_rise < 0) t_rise <= cyc; end
    if (rst_n && !mon_out && out0_q) begin falls <= falls + 1; if (t_fall < 0) t_fall <= cyc; end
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

  // PIT clocks elapsed since cycle t0 (clk_sys 50 MHz, PIT 2.4576 MHz).
  function integer pit_since(input integer t0);
    pit_since = ((cyc - t0) * 768) / 15625;
  endfunction

  // One ARTIC tick is 8 PIT clocks: docs/probes/XAUTO2-XE10-IRQS.TXT:22 `ratio_x1000=8000`.
  task wait_artic(input integer ticks);
    integer t0;
    begin
      t0 = cyc;
      while (pit_since(t0) < ticks * 8) @(posedge clk);
    end
  endtask

  task latch0(output [15:0] value, output integer at);
    reg [7:0] lo, hi;
    begin
      write_pit(2'd3, 8'h00);
      at = cyc;
      read_pit(2'd0, lo);
      read_pit(2'd0, hi);
      value = {hi, lo};
    end
  endtask

  // tools/hwprobe/xe10t/sec_irqs.inc qs_pmode: control word, count 0x1000 (LSB, MSB), then the
  // latched count and the read-back status at 0, 100, 300 and 600 ARTIC ticks.
  task pmode(input [7:0] ctrl, input [7:0] want_st, input [8*16-1:0] tag);
    reg [15:0] c_pre, c, c_last;
    integer t_pre, t_c, t_last, t0, k, d, want;
    integer at [0:3];
    begin
      at[0] = 0; at[1] = 100; at[2] = 300; at[3] = 600;
      latch0(c_pre, t_pre);
      write_pit(2'd3, ctrl);
      write_pit(2'd0, 8'h00);
      write_pit(2'd0, 8'h10);
      clear_counts;
      t0 = cyc;
      c_last = c_pre; t_last = t_pre;
      for (k = 0; k < 4; k = k + 1) begin
        while (pit_since(t0) < at[k] * 8) @(posedge clk);
        latch0(c, t_c);
        d = (c_last - c) & 16'hFFFF;
        want = ((t_c - t_last) * 768) / 15625;
        expect_int({tag, " count runs on"}, d, want - 3, want + 3);
        write_pit(2'd3, 8'hE2);
        read_pit(2'd0, st);
        expect_int({tag, " status"}, st, want_st, want_st);
        c_last = c; t_last = t_c;
      end
      expect_int({tag, " OUT0 edges"}, rises + falls, 0, 0);
      expect_int({tag, " OUT0 level"}, out0, 1, 1);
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

  task one_shot(input [1:0] chan, input [7:0] ctrl, input [8*16-1:0] tag, input is_strobe);
    begin
      mon = chan;
      write_pit(2'd3, {chan, ctrl[5:0]});
      repeat (4) @(posedge clk);
      expect_int({tag, " OUT after control word"}, mon_out, 1, 1);
      clear_counts;
      write_pit(chan, N[7:0]);
      write_pit(chan, 8'h00);
      t_write = cyc;
      repeat (50 * N * 21) @(posedge clk);
      expect_int({tag, " OUT rising edges"}, rises, 1, 1);
      expect_int({tag, " OUT falling edges"}, falls, 1, 1);
      expect_int({tag, " OUT final level"}, mon_out, 1, 1);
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

    one_shot(2'd0, 8'h38, "ch0 mode4", 1'b1);
    one_shot(2'd1, 8'h3A, "ch1 mode5", 1'b1);
    one_shot(2'd1, 8'h32, "ch1 mode1", 1'b0);

    // Channel 0 modes 1/5: the PMODE rows' sequence after a running mode-0 count.
    mon = 2'd0;
    write_pit(2'd3, 8'h30);
    write_pit(2'd0, 8'h00);
    write_pit(2'd0, 8'h10);
    wait_artic(600);
    pmode(8'h32, 8'hF2, "ch0 mode1");
    pmode(8'h3A, 8'hFA, "ch0 mode5");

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
