`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU_RQ_DEPTH: The MPU-PC98II response queue holds NP2kai's 128 bytes (cbus/mpu98ii.h:6 MPU98_RECVBUFS = 1 << 7, a byte dropped only when full, mpu98ii.c:203): with the clock-to-host running at one 0xFD a stepclock (0xE7 04, 0x95) and the data port left unread for 99.5 stepclocks, then 0x94 and 0xAC written with the queue still unread, draining returns every one of the 97-101 0xFD messages, then the 0x94 ACK (0xFE), the 0xAC ACK (0xFE) and its answer 0x01, in order, with nothing lost; and left unread for 140 stepclocks it holds exactly 128 0xFD messages, the 0x94 ACK written while it is full dropped as NP2kai drops it. FAIL-FIRST: with a 16-byte queue only 16 0xFD come back and both commands written while it is full lose their ACK.

module tb_pc9821_mpu_rq_depth;

  // ==== DUT ====
  localparam integer SYS_HZ = 2_000_000;
  localparam integer STEP   = SYS_HZ / 200;

  reg         clk = 1'b0;
  reg         reset = 1'b1;
  always #10 clk = ~clk;

  reg         cs = 1'b0;
  reg  [15:0] addr = 16'hE0D0;
  reg         wr = 1'b0;
  reg         rd = 1'b0;
  reg  [7:0]  din = 8'h00;
  wire [7:0]  dout;
  /* verilator lint_off UNUSEDSIGNAL */
  wire        uart_tx;
  wire        irq;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_mpu #(.SYS_CLOCK_HZ(SYS_HZ)) /* time-scaled instance */ dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

  // ==== STIMULUS ====
  task automatic bus_wr(input [15:0] a, input [7:0] b);
    begin
      @(negedge clk);
      cs = 1'b1; addr = a; din = b; wr = 1'b1; rd = 1'b0;
      @(negedge clk);
      wr = 1'b0; cs = 1'b0;
    end
  endtask

  task automatic bus_rd(input [15:0] a, output [7:0] b);
    begin
      @(negedge clk);
      cs = 1'b1; addr = a; rd = 1'b1; wr = 1'b0;
      #1;
      b = dout;
      @(negedge clk);
      rd = 1'b0; cs = 1'b0;
    end
  endtask

  task automatic drain;
    reg [7:0] st, b;
    integer quiet;
    begin
      quiet = 0;
      while (quiet < 1000) begin
        bus_rd(16'hE0D2, st);
        if (!st[7]) begin bus_rd(16'hE0D0, b); quiet = 0; end
        else quiet = quiet + 2;
      end
    end
  endtask

  task automatic mpu_cmd(input [7:0] c);
    reg [7:0] st, b;
    integer n;
    begin
      bus_wr(16'hE0D2, c);
      b = 8'h00;
      for (n = 0; n < 2000 && b != 8'hFE; n = n + 1) begin
        bus_rd(16'hE0D2, st);
        if (!st[7]) bus_rd(16'hE0D0, b);
      end
      chk(b == 8'hFE, "a command was not ACKed");
    end
  endtask

  // ==== CHECKS ====
  integer errors = 0;
  task automatic chk(input condition, input string msg);
    begin
      if (!condition) begin
        errors = errors + 1;
        $display("FAIL %s", msg);
      end
    end
  endtask

  reg [7:0] got [0:255];

  initial begin : run
    reg [7:0] st, b;
    integer n, nfd, quiet;
    repeat (5) @(posedge clk);
    reset = 1'b0;
    repeat (5) @(posedge clk);
    drain;
    mpu_cmd(8'hFF);
    drain;
    mpu_cmd(8'hE7);
    bus_wr(16'hE0D0, 8'h04);
    mpu_cmd(8'h95);
    // Nothing read for 99.5 stepclocks, then two commands written with the queue unread.
    repeat (STEP * 199 / 2) @(posedge clk);
    bus_wr(16'hE0D2, 8'h94);
    repeat (100) @(posedge clk);
    bus_wr(16'hE0D2, 8'hAC);
    repeat (100) @(posedge clk);
    n = 0;
    quiet = 0;
    while (quiet < 1000 && n < 256) begin
      bus_rd(16'hE0D2, st);
      if (!st[7]) begin bus_rd(16'hE0D0, b); got[n] = b; n = n + 1; quiet = 0; end
      else quiet = quiet + 2;
    end
    nfd = 0;
    while (nfd < n && got[nfd] == 8'hFD) nfd = nfd + 1;
    $display("drained %0d bytes: %0d x 0xFD, then %02x %02x %02x", n, nfd,
             (nfd < n) ? got[nfd] : 8'h00, (nfd + 1 < n) ? got[nfd + 1] : 8'h00,
             (nfd + 2 < n) ? got[nfd + 2] : 8'h00);
    chk(nfd >= 97 && nfd <= 101, "0xFD messages lost while the data port was unread");
    chk(n == nfd + 3, "the drain is not the 0xFD run plus three response bytes");
    chk(nfd + 2 < n && got[nfd] == 8'hFE, "the 0x94 written with the queue unread got no ACK");
    chk(nfd + 2 < n && got[nfd + 1] == 8'hFE, "the 0xAC written with the queue unread got no ACK");
    chk(nfd + 2 < n && got[nfd + 2] == 8'h01, "the 0xAC answer is not 0x01");

    // Past 128 bytes the queue is full: later bytes, a command's ACK included, are dropped.
    mpu_cmd(8'h95);
    repeat (STEP * 140) @(posedge clk);
    bus_wr(16'hE0D2, 8'h94);
    repeat (100) @(posedge clk);
    n = 0;
    quiet = 0;
    while (quiet < 1000 && n < 256) begin
      bus_rd(16'hE0D2, st);
      if (!st[7]) begin bus_rd(16'hE0D0, b); got[n] = b; n = n + 1; quiet = 0; end
      else quiet = quiet + 2;
    end
    nfd = 0;
    while (nfd < n && got[nfd] == 8'hFD) nfd = nfd + 1;
    $display("after 140 stepclocks unread: drained %0d bytes, %0d x 0xFD", n, nfd);
    chk(n == 128 && nfd == 128, "a full queue does not hold exactly 128 0xFD messages");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MPU_RQ_DEPTH: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MPU_RQ_DEPTH: FAIL (%0d errors)", errors);
  end

  initial begin
    #100_000_000;
    $fatal(1, "TB_PC9821_MPU_RQ_DEPTH: timeout");
  end

endmodule
