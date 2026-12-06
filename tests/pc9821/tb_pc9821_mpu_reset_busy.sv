`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU_RESET_BUSY: after the 0xFF reset's ACK is read, status bit 6 (DRR) reads ready at the very next poll, as the Xe10's MPU-PC98 does (docs/probes/MPUTEST-XE10.TXT:36, the 0x94 after 0xFF: busy=00000000) and NP2kai's MPU-PC98II does (cbus/mpu98ii.c mpu98ii_i2 :1132-1135 clears BUSY; sendmpureset :247-258 counts no output wait), so M.M.D. 2.2f's install sequence (MMD.COM 0x1842-0x18B8: 0xFF, 0x94, 0xE7 + 0x04, 0xB9, each DRR wait and each ACK wait bounded at 1000 status polls, one poll per microsecond) is ACKed 0xFE command by command within its bounds - FAIL-FIRST, the 48-byte all-notes-off burst held BUSY for about 10 ms and the 0x94 wait ran out (MMD's no-MIDI-board exit, MMD.COM 0x15C4); and a BUSY-polled writer still loses nothing behind the burst: two 0xD0 short messages and a 0xDF system exclusive written during it reach the 31250-baud line after the 16 x Bn 7B 00 burst, byte for byte and in order; and a second 0xFF taken while the first burst is still going out puts its own whole burst on the line after it (NP2kai runs sendmpureset once per 0xFF), not a truncated one.

`default_nettype none

module tb_pc9821_mpu_reset_busy;

  // ==== DUT ====
  localparam integer SYS_HZ     = 50_000_000;   // pc9821_system SYS_FREQ default
  localparam integer BIT_CYCLES = SYS_HZ / 31250;
  // One status poll per microsecond: docs/probes/IO.TXT reads take 825 ns back to back (PICM row).
  localparam integer POLL_CYCLES = SYS_HZ / 1_000_000;
  localparam integer MMD_BOUND   = 1000;   // MMD.COM 0x186B/0x187A/0x188E/0x18A5: mov cx,0x3e8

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

  pc9821_mpu #(.SYS_CLOCK_HZ(SYS_HZ)) dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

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
      repeat (POLL_CYCLES - 2) @(posedge clk);
    end
  endtask

  // MMD.COM 0x1867 (command) and 0x188A (data): DRR polled at most 1000 times, then the write;
  // 0x18A1: status bit 7 polled at most 1000 times, then the data read, compared with 0xFE.
  integer busy_polls;
  task automatic mmd_cmd(input [7:0] c, output ok, output [7:0] got);
    reg [7:0] st;
    integer n;
    begin
      ok = 1'b0; got = 8'h00;
      st = 8'h40;
      for (n = 0; n < MMD_BOUND && st[6]; n = n + 1) bus_rd(16'hE0D2, st);
      busy_polls = n;
      if (!st[6]) begin
        bus_wr(16'hE0D2, c);
        st = 8'h80;
        for (n = 0; n < MMD_BOUND && st[7]; n = n + 1) bus_rd(16'hE0D2, st);
        if (!st[7]) begin
          bus_rd(16'hE0D0, got);
          ok = (got == 8'hFE);
        end
      end
    end
  endtask

  task automatic mmd_dat(input [7:0] b, output ok);
    reg [7:0] st;
    integer n;
    begin
      st = 8'h40;
      for (n = 0; n < MMD_BOUND && st[6]; n = n + 1) bus_rd(16'hE0D2, st);
      busy_polls = n;
      ok = !st[6];
      if (ok) bus_wr(16'hE0D0, b);
    end
  endtask

  // An unbounded BUSY-polled writer (MMD.COM 0x01D3/0x01F1, the resident driver's own routines).
  task automatic poll_ready;
    reg [7:0] st;
    integer n;
    begin
      st = 8'h40;
      for (n = 0; st[6]; n = n + 1) begin
        bus_rd(16'hE0D2, st);
        if (n > 2_000_000) $fatal(1, "TB_PC9821_MPU_RESET_BUSY: BUSY never cleared");
      end
    end
  endtask

  task automatic polled_cmd(input [7:0] c);
    reg [7:0] st, d;
    begin
      poll_ready();
      bus_wr(16'hE0D2, c);
      st = 8'h80;
      while (st[7]) bus_rd(16'hE0D2, st);
      bus_rd(16'hE0D0, d);
      chk(d == 8'hFE, "a polled command was not ACKed 0xFE");
    end
  endtask

  task automatic polled_dat(input [7:0] b);
    begin
      poll_ready();
      bus_wr(16'hE0D0, b);
    end
  endtask

  task automatic wait_line_idle;
    integer idle, base;
    begin
      idle = 0;
      base = stream_len;
      while (idle < 4 * 10 * BIT_CYCLES) begin
        @(posedge clk);
        if (stream_len != base) begin base = stream_len; idle = 0; end
        else idle = idle + 1;
      end
    end
  endtask

  initial begin : run
    reg       ok;
    reg [7:0] got, st;
    integer   t;
    repeat (5) @(posedge clk);
    reset = 1'b0;
    repeat (5) @(posedge clk);

    // ---- the reference row: the next poll after the 0xFF's ACK ----
    bus_wr(16'hE0D2, 8'hFF);
    st = 8'h80;
    while (st[7]) bus_rd(16'hE0D2, st);
    bus_rd(16'hE0D0, got);
    chk(got == 8'hFE, "0xFF was not ACKed 0xFE");
    bus_rd(16'hE0D2, st);
    $display("status after the 0xFF ACK: %02h (Xe10 busy=00000000; NP2kai 0x80)", st);
    chk(!st[6], "DRR (status bit 6) reads busy at the first poll after the 0xFF reset's ACK");
    wait_line_idle();

    // ---- M.M.D. 2.2f install: 0xFF (result ignored), 0x94, 0xE7 0x04, 0xB9 ----
    stream_len = 0;
    mmd_cmd(8'hFF, ok, got);
    $display("MMD 0xFF: ok=%0d ack=%02h busy-polls=%0d", ok, got, busy_polls);
    mmd_cmd(8'h94, ok, got);
    $display("MMD 0x94: ok=%0d ack=%02h busy-polls=%0d", ok, got, busy_polls);
    chk(ok, "MMD 2.2f install: 0x94 after 0xFF not ACKed within its 1000-poll bounds");
    mmd_cmd(8'hE7, ok, got);
    $display("MMD 0xE7: ok=%0d ack=%02h busy-polls=%0d", ok, got, busy_polls);
    chk(ok, "MMD 2.2f install: 0xE7 not ACKed within its 1000-poll bounds");
    mmd_dat(8'h04, ok);
    $display("MMD data 0x04: ok=%0d busy-polls=%0d", ok, busy_polls);
    chk(ok, "MMD 2.2f install: the 0xE7 follow byte met BUSY past its 1000-poll bound");
    mmd_cmd(8'hB9, ok, got);
    $display("MMD 0xB9: ok=%0d ack=%02h busy-polls=%0d", ok, got, busy_polls);
    chk(ok, "MMD 2.2f install: 0xB9 not ACKed within its 1000-poll bounds");
    wait_line_idle();
    chk(stream_len == 48, "the 0xFF reset did not put 48 bytes (16 x Bn 7B 00) on the line");

    // ---- a BUSY-polled writer behind the burst loses nothing ----
    stream_len = 0;
    polled_cmd(8'hFF);
    polled_cmd(8'hD0);
    polled_dat(8'h90); polled_dat(8'h40); polled_dat(8'h7F);
    polled_cmd(8'hD0);
    polled_dat(8'h80); polled_dat(8'h40); polled_dat(8'h00);
    polled_cmd(8'hDF);
    polled_dat(8'hF0); polled_dat(8'h7D);
    for (t = 0; t < 40; t = t + 1) polled_dat(t[7:0]);
    polled_dat(8'hF7);
    wait_line_idle();
    $display("line after 0xFF + 2 x 0xD0 + 0xDF: %0d bytes (want %0d)", stream_len, 48 + 6 + 43);
    chk(stream_len == 48 + 6 + 43, "a BUSY-polled writer lost or gained bytes behind the 0xFF burst");
    for (t = 0; t < 48; t = t + 1)
      chk(stream[t] == ((t % 3 == 0) ? (8'hB0 + 8'(t / 3)) : (t % 3 == 1) ? 8'h7B : 8'h00),
          "the 0xFF burst is not 16 x Bn 7B 00 ahead of the written bytes");
    chk(stream[48] == 8'h90 && stream[49] == 8'h40 && stream[50] == 8'h7F &&
        stream[51] == 8'h80 && stream[52] == 8'h40 && stream[53] == 8'h00,
        "the two 0xD0 short messages are not 90 40 7F, 80 40 00 after the burst");
    chk(stream[54] == 8'hF0 && stream[55] == 8'h7D && stream[54 + 42] == 8'hF7,
        "the system exclusive is not framed F0 7D .. F7 after the short messages");
    for (t = 0; t < 40; t = t + 1)
      chk(stream[56 + t] == t[7:0], "a system exclusive byte is missing or out of order");

    // ---- a second 0xFF accepted during the first burst sends its own burst after it ----
    wait_line_idle();
    stream_len = 0;
    polled_cmd(8'hFF);
    polled_cmd(8'hFF);
    wait_line_idle();
    $display("line after 0xFF, 0xFF back to back: %0d bytes (want 96)", stream_len);
    chk(stream_len == 96, "two back-to-back 0xFF resets did not put two whole bursts on the line");
    for (t = 0; t < 96 && t < stream_len; t = t + 1)
      chk(stream[t] == ((t % 3 == 0) ? (8'hB0 + 8'((t / 3) % 16)) : (t % 3 == 1) ? 8'h7B : 8'h00),
          "two back-to-back 0xFF bursts are not 2 x 16 x Bn 7B 00");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MPU_RESET_BUSY: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MPU_RESET_BUSY: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_MPU_RESET_BUSY: timeout");
  end

endmodule

`default_nettype wire
