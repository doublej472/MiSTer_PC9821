`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU_REQUEST: the MPU-PC98II's request commands answer a data byte after their ACK, as NP2kai's command table does (cbus/mpu98ii.c mpu98ii_o2 :1054-1063 queues the ACK, then reqmpucmdgroupd :718-748): 0xAC major version 01, 0xAD minor version 00, 0xAF the current tempo (makeintclock's curtempo :144-148: 0x64 after reset, 0x78 after 0xE0 0x78, 0x3C with 0xE1 0x20, 0x05 at the l = 10 floor, 0xFA at the 250 ceiling), 0xAB 00, 0xA0-0xA7 the track's step counter (00 with no play), while 0xA8 and 0xAE (mpucmd_xx :689-690) answer the ACK alone - so a host running the command sequence below on NP2kai (each command written after a DRR poll, then status bit 7 polled and bytes read until the 0xFE) reads exactly the 40-byte stream NP2kai gave the same driver; and the command table's no-op entries are no-ops (mpucmds :702-710): 0xD8 takes no short message (its three data bytes put nothing on the MIDI line, where 0xD0's three do) - FAIL-FIRST, every request command answered the ACK alone and 0xD8 framed a message like 0xD0.

module tb_pc9821_mpu_request;

  // ==== DUT ====
  localparam integer SYS_HZ = 1_000_000;
  localparam integer BIT_CYCLES = SYS_HZ / 31250;

  reg         clk = 1'b0;
  reg         reset = 1'b1;
  always #10 clk = ~clk;

  reg         cs = 1'b0;
  reg  [15:0] addr = 16'hE0D0;
  reg         wr = 1'b0;
  reg         rd = 1'b0;
  reg  [7:0]  din = 8'h00;
  wire [7:0]  dout;
  wire        uart_tx;
  /* verilator lint_off UNUSEDSIGNAL */   // the IRQ is not what this bench measures
  wire        irq;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_mpu #(.SYS_CLOCK_HZ(SYS_HZ)) /* time-scaled instance */ dut (
      .clk(clk), .reset(reset), .cs(cs), .reg_sel(addr[1]), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

  // The MIDI line, decoded at 31250 baud.
  reg  [7:0]  stream [0:255];
  integer     stream_len = 0;
  integer     k;
  reg  [7:0]  rx_byte;
  initial begin : rx_loop
    wait (!reset);
    repeat (2) @(posedge clk);
    forever begin
      while (uart_tx !== 1'b0) @(posedge clk);
      repeat (BIT_CYCLES + BIT_CYCLES/2) @(posedge clk);
      for (k = 0; k < 8; k = k + 1) begin
        rx_byte[k] = uart_tx;
        repeat (BIT_CYCLES) @(posedge clk);
      end
      if (stream_len < 256) begin
        stream[stream_len] = rx_byte;
        stream_len = stream_len + 1;
      end
      while (uart_tx !== 1'b1) @(posedge clk);
    end
  end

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

  // Every byte the host reads, in order.
  reg  [7:0]  got [0:63];
  integer     n_got = 0;

  task automatic rbyte(output integer ok, output [7:0] b);
    reg [7:0] st;
    begin
      ok = 0; b = 8'h00;
      bus_rd(16'hE0D2, st);
      if (!st[7]) begin
        bus_rd(16'hE0D0, b);
        ok = 1;
        if (n_got < 64) got[n_got] = b;
        n_got = n_got + 1;
      end
    end
  endtask

  task automatic wdrr;
    reg [7:0] st;
    integer n;
    begin
      st = 8'h40;
      for (n = 0; n < 65535 && st[6]; n = n + 1) bus_rd(16'hE0D2, st);
    end
  endtask

  // REQ.COM's cmd: DRR poll, the write, then bytes read until the 0xFE.
  task automatic cmd(input [7:0] c);
    reg [7:0] b;
    integer ok, n;
    begin
      wdrr;
      bus_wr(16'hE0D2, c);
      b = 8'h00;
      for (n = 0; n < 10000 && b != 8'hFE; n = n + 1) begin
        rbyte(ok, b);
        if (ok == 0) b = 8'h00;
      end
      if (b != 8'hFE) begin
        errors = errors + 1;
        $display("FAIL command %02h not ACKed", c);
      end
    end
  endtask

  task automatic dat(input [7:0] d);
    begin
      wdrr;
      bus_wr(16'hE0D0, d);
    end
  endtask

  task automatic serve(input integer cycles);
    reg [7:0] b;
    integer ok, t;
    begin
      for (t = 0; t < cycles; t = t + 4) rbyte(ok, b);
    end
  endtask

  // ==== CHECKS ====
  integer errors = 0;

  // NP2kai's answer to REQ.COM (the IN bytes of its trace, in order).
  localparam integer NREF = 40;
  reg [7:0] ref_in [0:NREF-1];
  initial begin
    ref_in[0]  = 8'hFE; ref_in[1]  = 8'hFE; ref_in[2]  = 8'h01; ref_in[3]  = 8'hFE;
    ref_in[4]  = 8'h00; ref_in[5]  = 8'hFE; ref_in[6]  = 8'h64; ref_in[7]  = 8'hFE;
    ref_in[8]  = 8'hFE; ref_in[9]  = 8'h78; ref_in[10] = 8'hFE; ref_in[11] = 8'hFE;
    ref_in[12] = 8'h3C; ref_in[13] = 8'hFE; ref_in[14] = 8'hFE; ref_in[15] = 8'h05;
    ref_in[16] = 8'hFE; ref_in[17] = 8'hFE; ref_in[18] = 8'hFE; ref_in[19] = 8'hFA;
    ref_in[20] = 8'hFE; ref_in[21] = 8'h00; ref_in[22] = 8'hFE; ref_in[23] = 8'hFE;
    ref_in[24] = 8'hFE; ref_in[25] = 8'h00; ref_in[26] = 8'hFE; ref_in[27] = 8'h00;
    ref_in[28] = 8'hFE; ref_in[29] = 8'h00; ref_in[30] = 8'hFE; ref_in[31] = 8'h00;
    ref_in[32] = 8'hFE; ref_in[33] = 8'h00; ref_in[34] = 8'hFE; ref_in[35] = 8'h00;
    ref_in[36] = 8'hFE; ref_in[37] = 8'h00; ref_in[38] = 8'hFE; ref_in[39] = 8'h00;
  end

  initial begin : run
    integer i;
    repeat (5) @(posedge clk);
    reset = 1'b0;
    repeat (5) @(posedge clk);

    // REQ.COM
    cmd(8'hFF); cmd(8'hAC); cmd(8'hAD); cmd(8'hAF);
    cmd(8'hE0); dat(8'h78); cmd(8'hAF);
    cmd(8'hE1); dat(8'h20); cmd(8'hAF);
    cmd(8'hE0); dat(8'h02); cmd(8'hAF);
    cmd(8'hE0); dat(8'hFF); cmd(8'hE1); dat(8'hFF); cmd(8'hAF);
    cmd(8'hAB); cmd(8'hA8); cmd(8'hAE);
    for (i = 0; i < 8; i = i + 1) cmd(8'hA0 + 8'(i));
    serve(5000);

    $write("read:");
    for (i = 0; i < n_got && i < 64; i = i + 1) $write(" %02h", got[i]);
    $display("");
    if (n_got != NREF) begin
      errors = errors + 1;
      $display("FAIL the host read %0d bytes, NP2kai's driver read %0d", n_got, NREF);
    end
    for (i = 0; i < NREF && i < n_got; i = i + 1)
      if (got[i] != ref_in[i]) begin
        errors = errors + 1;
        $display("FAIL byte %0d read %02h, NP2kai %02h", i, got[i], ref_in[i]);
      end

    // The no-op 0xD8 takes no message; 0xD0 does.
    repeat (20000) @(posedge clk);
    stream_len = 0;
    cmd(8'hD8); dat(8'h90); dat(8'h40); dat(8'h40);
    repeat (2000) @(posedge clk);
    if (stream_len != 0) begin
      errors = errors + 1;
      $display("FAIL 0xD8 (mpucmd_xx) framed a message: %0d byte(s) on the line", stream_len);
    end
    cmd(8'hD0); dat(8'h90); dat(8'h40); dat(8'h40);
    repeat (2000) @(posedge clk);
    if (stream_len != 3 || stream[0] != 8'h90 || stream[1] != 8'h40 || stream[2] != 8'h40) begin
      errors = errors + 1;
      $display("FAIL 0xD0 + 90 40 40 put %0d byte(s) on the line", stream_len);
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MPU_REQUEST: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MPU_REQUEST: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_MPU_REQUEST: timeout");
  end

endmodule
