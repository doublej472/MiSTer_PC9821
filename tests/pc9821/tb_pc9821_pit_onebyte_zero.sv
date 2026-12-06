
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT_ONEBYTE_ZERO: a one-byte count write on PIT channel 0 ZEROES the count byte it does not write, as the Xe10 times it with XE10Y /K3M: after a mode-0 LSB+MSB count of 1234h, control 10h (LSB only) and 56h raise OUT 10 ARTIC ticks after the write (the 0056h control's 11, not the 1256h one's 588), and after 12F0h, control 20h (MSB only) and 01h raise it after 33 (the 0100h control's 33, not the 01F0h one's 63); every case's read-back status (control E2h) is the capture's st0 (30h, 10h, 20h).

// XE10Y /K3M (tools/hwprobe/xe10t/sec_kit3.inc k3_pitw): docs/probes/XE10Y-XE10-K3M.TXT:31-36 (K3M2 and RUN3-KATA repeat the rows within one ARTIC tick). Windows are the runs' spread widened by the ARTIC read phase.

`default_nettype none

module tb_pc9821_pit_onebyte_zero;

  localparam integer SYS_HZ = 50_000_000;
  localparam integer ART_HZ = 307_200;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;
  reg cs = 0, wr = 0, rd = 0;
  reg  [1:0] addr = 0;
  reg  [7:0] din = 0;
  wire [7:0] dout;
  wire out0, out1, out2;

  // ==== DUT ====
  pc9821_pit #(.SYS_CLOCK_HZ(SYS_HZ)) dut (
      .clk(clk), .rst_n(rst_n), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .out0(out0), .out1(out1), .out2(out2)
  );

  integer errors = 0;
  integer checks = 0;
  integer cyc = 0;
  integer last_art = 0;
  integer art_c0056 = 0, art_c0100 = 0;
  always @(posedge clk) cyc <= cyc + 1;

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

  // ==== CHECKS ====
  task expect_range(input [8*40-1:0] name, input integer got, input integer lo,
                    input integer hi);
    begin
      checks = checks + 1;
      if (got < lo || got > hi) begin
        $display("MISMATCH %0s: got %0d, want %0d..%0d", name, got, lo, hi);
        errors = errors + 1;
      end else $display("ok       %0s = %0d", name, got);
    end
  endtask

  task k3_pitw(input [8*40-1:0] name, input [15:0] count, input [7:0] one_ctl,
               input [7:0] one_byte, input [7:0] want_st0, input integer art_lo,
               input integer art_hi);
    integer t0;
    integer art;
    reg [7:0] st0;
    begin
      write_pit(2'd3, 8'h30);
      write_pit(2'd0, count[7:0]);
      write_pit(2'd0, count[15:8]);
      if (one_ctl != 8'h00) begin
        write_pit(2'd3, one_ctl);
        write_pit(2'd0, one_byte);
      end
      t0 = cyc;
      write_pit(2'd3, 8'hE2);
      read_pit(2'd0, st0);
      expect_range({name, " st0"}, st0, want_st0, want_st0);
      while (!out0 && (cyc - t0) < SYS_HZ / 50) @(posedge clk);
      art = ((cyc - t0) * (ART_HZ / 100) + (SYS_HZ / 200)) / (SYS_HZ / 100);
      expect_range({name, " out_art"}, art, art_lo, art_hi);
      last_art = art;
    end
  endtask

  initial begin
    repeat (5) @(posedge clk);
    rst_n = 1;
    repeat (5) @(posedge clk);

    k3_pitw("C0056",    16'h0056, 8'h00, 8'h00, 8'h30, 9, 12);
    art_c0056 = last_art;
    k3_pitw("C1256",    16'h1256, 8'h00, 8'h00, 8'h30, 585, 589);
    k3_pitw("L1234_56", 16'h1234, 8'h10, 8'h56, 8'h10, 8, 11);
    expect_range("L1234_56 - C0056", last_art - art_c0056, -1, 1);
    k3_pitw("C0100",    16'h0100, 8'h00, 8'h00, 8'h30, 31, 34);
    art_c0100 = last_art;
    k3_pitw("C01F0",    16'h01F0, 8'h00, 8'h00, 8'h30, 60, 64);
    k3_pitw("M12F0_01", 16'h12F0, 8'h20, 8'h01, 8'h20, 31, 35);
    expect_range("M12F0_01 - C0100", last_art - art_c0100, -1, 1);

    // ==== VERDICT ====
    $display("  %0d checks", checks);
    if (errors == 0) begin
      $display("TB_PC9821_PIT_ONEBYTE_ZERO: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIT_ONEBYTE_ZERO: FAIL (%0d errors)", errors);
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_PIT_ONEBYTE_ZERO: TIMEOUT");
  end

endmodule

`default_nettype wire
