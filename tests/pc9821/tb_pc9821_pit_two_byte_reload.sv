`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_PIT_TWO_BYTE_RELOAD: a two-byte count written to a RUNNING mode-2 PIT channel 0 is taken as the Xe10 takes it in XE10M /IRQS PRL (docs/probes/XAUTO2-XE10-IRQS.TXT:27 `X IRQS PRL lsb=512,512,512,511,512 msb=513,1040,1040,1039,1041 st=B4F4B4`, ARTIC ticks of 8 PIT clocks): with channel 0 in mode 2 at 0x1000 (control 0x34), the LSB 0x80 of 0x2080 written alone right after a reload leaves the next five reload intervals at 0x1000 PIT clocks (the byte is held, not mixed into the running reload), the MSB 0x20 written right after a reload leaves that period at 0x1000 and the next four at 0x2080 (the completed word is taken at the next terminal count, not at the write), and the read-back status (control 0xE2) is B4 after the LSB, F4 after the MSB (null count set until the new count is loaded) and B4 at the end; every interval within one ARTIC tick (8 PIT clocks) of the capture's. FAIL-FIRST: the core's own run of the same binary (docs/probes/core/XAUTO2-CORE-IRQS-fbd1d1a7-s10.TXT:27 `lsb=512,528,528,528,528 msb=1043,1040,1040,1040,1040 st=B4B4B4`) - the LSB written into the reload (0x1080 periods), the MSB loading at the write, the null count never seen.

`default_nettype none

module tb_pc9821_pit_two_byte_reload;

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

  task automatic status(output [7:0] st);
    begin
      write_pit(2'd3, 8'hE2);
      @(negedge clk);
      addr = 2'd0; cs = 1; rd = 1;
      #1 st = dout;
      @(negedge clk);
      cs = 0; rd = 0;
    end
  endtask

  // A reload is OUT0's rise after its one-clock low at the terminal count (mode 2).
  task automatic next_reload(output integer at);
    begin
      @(posedge out0);
      at = pit_clocks;
    end
  endtask

  // ==== CHECKS ====
  task automatic check_interval(input [8*24-1:0] what, input integer got, input integer want_art);
    begin
      if (got < want_art * 8 - 8 || got > want_art * 8 + 8) begin
        $display("FAIL %0s: %0d PIT clocks, the Xe10 %0d ARTIC ticks (%0d PIT clocks, +/-8)",
                 what, got, want_art, want_art * 8);
        errors = errors + 1;
      end
      else $display("ok       %0s: %0d PIT clocks (Xe10 %0d ARTIC)", what, got, want_art);
    end
  endtask

  task automatic check_status(input [8*24-1:0] what, input [7:0] got, input [7:0] want);
    begin
      if (got !== want) begin
        $display("FAIL %0s: status %02x, the Xe10 %02x", what, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s: status %02x", what, got);
    end
  endtask

  integer t_prev, t_now, k;
  reg [7:0] st;
  integer lsb_art [0:4];
  integer msb_art [0:4];

  initial begin
    lsb_art[0] = 512; lsb_art[1] = 512; lsb_art[2] = 512; lsb_art[3] = 511; lsb_art[4] = 512;
    msb_art[0] = 513; msb_art[1] = 1040; msb_art[2] = 1040; msb_art[3] = 1039; msb_art[4] = 1041;
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    write_pit(2'd3, 8'hB6);
    write_pit(2'd2, 8'h02);
    write_pit(2'd2, 8'h00);
    ch2_armed = 1'b1;

    write_pit(2'd3, 8'h34);
    write_pit(2'd0, 8'h00);
    write_pit(2'd0, 8'h10);
    next_reload(t_prev);
    next_reload(t_prev);

    write_pit(2'd0, 8'h80);
    status(st);
    check_status("after the LSB", st, 8'hB4);
    for (k = 0; k < 5; k = k + 1) begin
      next_reload(t_now);
      check_interval("lsb interval", t_now - t_prev, lsb_art[k]);
      t_prev = t_now;
    end

    write_pit(2'd0, 8'h20);
    status(st);
    check_status("after the MSB", st, 8'hF4);
    for (k = 0; k < 5; k = k + 1) begin
      next_reload(t_now);
      check_interval("msb interval", t_now - t_prev, msb_art[k]);
      t_prev = t_now;
    end
    status(st);
    check_status("at the end", st, 8'hB4);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PIT_TWO_BYTE_RELOAD: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIT_TWO_BYTE_RELOAD: FAIL (%0d errors)", errors);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_PIT_TWO_BYTE_RELOAD: FAIL (watchdog)");
  end

endmodule

`default_nettype wire
