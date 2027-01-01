`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The ITF's own PIT self-test sequence, from the firmware dump: for each of its three (control, data, latch) triples the channel must still be counting when the latch is read, so the data port answers with a live count rather than the 0xFF the test just wrote into it. A PIT whose data port echoes the last written byte halts the authentic POST with TIMER ERROR before the option ROM. (Each read here follows a fresh latch, so latch CONSUMPTION is not proven here: tb_pc9821_pit owns it.)

module tb_pc9821_pit_itf;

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
      .clk(clk), .rst_n(rst_n), .cs(cs), .addr(addr),
      .wr(wr), .rd(rd), .din(din), .dout(dout),
      .out0(out0), .out1(out1), .out2(out2)
  );

  integer errors = 0;
  // ==== STIMULUS ====

  task automatic wr_port(input [15:0] port, input [7:0] value);
    begin
      @(negedge clk);
      addr = port[2:1];
      din  = value;
      cs   = 1;
      wr   = 1;
      @(posedge clk);
      @(negedge clk);
      cs = 0;
      wr = 0;
    end
  endtask

  task automatic rd_port(input [15:0] port, output [7:0] value);
    begin
      @(negedge clk);
      addr = port[2:1];
      cs   = 1;
      rd   = 1;
      @(posedge clk);
      value = dout;
      @(negedge clk);
      cs = 0;
      rd = 0;
    end
  endtask

  task automatic wait_ticks(input integer n);
    integer cycles_to_wait;
    begin
      // At 50 MHz / 2.4576 MHz, ceil(n * 50_000_000 / 2_457_600) clk cycles guarantees n source ticks.
      cycles_to_wait = (n * 50_000_000 + 2_457_599) / 2_457_600 + 1;
      repeat (cycles_to_wait) @(posedge clk);
    end
  endtask

  integer i;
  reg [7:0] got;
  reg [7:0] first_read;
  localparam integer GAP_TICKS = 9;
  reg [15:0] ctl_port [0:2];
  reg [15:0] dat_port [0:2];
  reg [7:0] ctl_a [0:2];
  reg [7:0] ctl_b [0:2];
  // ==== CHECKS ====

  initial begin
    ctl_port[0] = 16'h0077; dat_port[0] = 16'h0071; ctl_a[0] = 8'h10; ctl_b[0] = 8'h00;
    ctl_port[1] = 16'h3FDF; dat_port[1] = 16'h3FDB; ctl_a[1] = 8'h50; ctl_b[1] = 8'h40;
    ctl_port[2] = 16'h0077; dat_port[2] = 16'h0075; ctl_a[2] = 8'h90; ctl_b[2] = 8'h80;

    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;
    repeat (4) @(posedge clk);

    for (i = 0; i < 3; i = i + 1) begin
      wr_port(ctl_port[i], ctl_a[i]);
      wr_port(dat_port[i], 8'hFF);
      wait_ticks(GAP_TICKS);
      wr_port(ctl_port[i], ctl_b[i]);
      rd_port(dat_port[i], got);
      // BANK4@0x83A9: cmp ah,al with AH = 0xFF -- a read of 0xFF is the
      // failure, and it halts the POST with "TIMER ERROR" at cs:0x2b39.
      if (got === 8'hFF) begin
        $display("FAIL pair %0d (ctl %04x dat %04x): data port read back 0xFF, the byte just written", i, ctl_port[i], dat_port[i]);
        errors = errors + 1;
      end
    end

    wr_port(16'h0077, 8'h10);
    wr_port(16'h0071, 8'hFF);
    wait_ticks(GAP_TICKS);
    wr_port(16'h0077, 8'h00);
    rd_port(16'h0071, first_read);
    wait_ticks(GAP_TICKS);
    wr_port(16'h0077, 8'h00);
    rd_port(16'h0071, got);
    if (got >= first_read) begin
      $display("FAIL live count did not advance across a bus access: %02x then %02x", first_read, got);
      errors = errors + 1;
    end
  // ==== VERDICT ====

    if (errors == 0) begin
        $display("TB_PC9821_PIT_ITF: PASS");
        $finish;
    end
    else $fatal(1, "TB_PC9821_PIT_ITF: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_PIT_ITF: TIMEOUT");
  end

endmodule
