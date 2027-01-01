`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU_ACK_TICK: with clock-to-host on (0x95), a command written in the very cycle a clock-to-host tick fires is answered by BOTH bytes, its 0xFE ACK and that tick's 0xFD (NP2kai cbus/mpu98ii.c queues one byte per event: setrecvdata(MPUMSG_HCLK) at :364, setrecvdata(MPUMSG_ACK) at :1054), so over a run of commands each landed on a tick the host reads one 0xFE per command and one 0xFD per tick - FAIL-FIRST, the receive queue took one byte per cycle and the coincident tick's 0xFD was lost. A clock-to-host stop (0x94) or a reset (0xFF) written on a tick is answered by its 0xFE alone and no 0xFD follows it, NP2kai's command-first order (its handler clears CLKTOHOST before the ACK is queued: mpucmd_9x :526-536, setdefaultcondition :184; the tick-first order would read FD then FE, never FE then FD) - FAIL-FIRST, the stop's ACK was followed by the tick's 0xFD.

module tb_pc9821_mpu_ack_tick;

  // ==== DUT ====
  localparam integer SYS_HZ = 2_000_000;
  localparam integer NCMD   = 6;

  reg         clk = 1'b0;
  reg         reset = 1'b1;
  always #10 clk = ~clk;

  reg         cs = 1'b0;
  reg  [15:0] addr = 16'hE0D0;
  reg         wr = 1'b0;
  reg         rd = 1'b0;
  reg  [7:0]  din = 8'h00;
  wire [7:0]  dout;
  /* verilator lint_off UNUSEDSIGNAL */   // the MIDI line is not what this bench measures
  wire        uart_tx;
  /* verilator lint_on UNUSEDSIGNAL */
  wire        irq;

  pc9821_mpu #(.SYS_CLOCK_HZ(SYS_HZ)) /* time-scaled instance */ dut (
      .clk(clk), .reset(reset), .cs(cs), .reg_sel(addr[1]), .wr(wr), .rd(rd),
      .din(din), .dout(dout), .uart_tx(uart_tx), .irq(irq));

  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  // ==== STIMULUS ====
  task automatic bus_wr(input [15:0] a, input [7:0] b);
    begin
      @(negedge clk);
      cs = 1'b1; addr = a; din = b; wr = 1'b1; rd = 1'b0;
      @(negedge clk);
      wr = 1'b0; cs = 1'b0;
    end
  endtask

  // Write command `b` on the exact clock cycle `target_cyc`.
  task automatic cmd_at_cyc(input integer target_cyc, input [7:0] b);
    begin
      @(negedge clk);
      while (cyc < target_cyc) @(negedge clk);
      cs = 1'b1; addr = 16'hE0D2; din = b; wr = 1'b1; rd = 1'b0;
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

  // Wait for the next periodic 0xFD on the public `irq` output and return the cycle `irq` first went high.
  task automatic wait_next_fd(output integer t_irq);
    reg [7:0] b;
    integer guard;
    begin
      guard = 0;
      @(negedge clk);
      while (!irq && guard < 2_000_000) begin
        @(negedge clk);
        guard = guard + 1;
      end
      t_irq = cyc;
      if (!irq) begin
        errors = errors + 1;
        $display("FAIL timeout waiting for periodic 0xFD on irq");
      end else begin
        bus_rd(16'hE0D0, b);
        if (b !== 8'hFD) begin
          errors = errors + 1;
          $display("FAIL expected periodic 0xFD, got %02h", b);
        end
      end
    end
  endtask

  integer n_fe = 0, n_fd = 0, n_other = 0;
  task automatic drain_count;
    reg [7:0] st, b;
    integer quiet;
    begin
      quiet = 0;
      while (quiet < 40) begin
        bus_rd(16'hE0D2, st);
        if (!st[7]) begin
          bus_rd(16'hE0D0, b);
          if (b == 8'hFE) n_fe = n_fe + 1;
          else if (b == 8'hFD) n_fd = n_fd + 1;
          else n_other = n_other + 1;
          quiet = 0;
        end
        else quiet = quiet + 1;
      end
    end
  endtask

  // The bytes in the order the host reads them.
  reg [7:0] seq [0:7];
  integer   n_seq = 0;
  task automatic drain_seq;
    reg [7:0] st, b;
    integer quiet;
    begin
      quiet = 0;
      n_seq = 0;
      while (quiet < 40) begin
        bus_rd(16'hE0D2, st);
        if (!st[7]) begin
          bus_rd(16'hE0D0, b);
          if (n_seq < 8) seq[n_seq] = b;
          n_seq = n_seq + 1;
          quiet = 0;
        end
        else quiet = quiet + 1;
      end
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

  initial begin : run
    integer k, t1, t2, period, target_cyc;
    repeat (5) @(posedge clk);
    reset = 1'b0;
    repeat (5) @(posedge clk);
    bus_wr(16'hE0D2, 8'hFF);
    repeat (200) @(posedge clk);
    drain_count;
    bus_wr(16'hE0D2, 8'h95);       // ACK, then the first 0xFD one cycle later
    drain_count;

    // Calibrate the exact periodic H.CLK tick phase and period purely from public `irq` + 0xE0D0.
    // Because irq rises on the posedge after hclk_tick_now pushes 0xFD, the next hclk_tick_now
    // fires at cycle `t2 + m * period - 1`.
    wait_next_fd(t1);
    wait_next_fd(t2);
    period = t2 - t1;
    chk(period > 0, "failed to calibrate periodic H.CLK period");

    n_fe = 0; n_fd = 0; n_other = 0;
    for (k = 1; k <= NCMD; k = k + 1) begin
      target_cyc = t2 + k * period - 1;
      cmd_at_cyc(target_cyc, 8'h90); // an ACK-only command landed on the exact tick cycle
      drain_count;
    end
    $display("commands=%0d ticks=%0d period=%0d read: FE=%0d FD=%0d other=%0d", NCMD, NCMD, period, n_fe, n_fd, n_other);
    chk(n_fe == NCMD, "not one 0xFE per command");
    chk(n_fd == NCMD, "not one 0xFD per clock-to-host tick");
    chk(n_other == 0, "an unexpected byte was queued");

    // A clock-to-host stop (0x94) or a reset (0xFF, setdefaultcondition clears CLKTOHOST) on a
    // tick: NP2kai runs the tick and the command one after the other, so the host reads FD then
    // FE, or FE alone (the command first stops the clock) - never an FD after the FE.
    for (k = 0; k < 2; k = k + 1) begin
      bus_wr(16'hE0D2, 8'h95);
      drain_count;
      wait_next_fd(t1);
      wait_next_fd(t2);
      period = t2 - t1;
      cmd_at_cyc(t2 + period - 1, k == 0 ? 8'h94 : 8'hFF);
      repeat (4 * (SYS_HZ / 200)) @(posedge clk);   // four tick periods: the clock is stopped
      drain_seq;
      $display("0x%02h on a tick: read %0d byte(s): %02h %02h %02h", k == 0 ? 8'h94 : 8'hFF,
               n_seq, seq[0], n_seq > 1 ? seq[1] : 8'h00, n_seq > 2 ? seq[2] : 8'h00);
      chk((n_seq == 1 && seq[0] == 8'hFE) || (n_seq == 2 && seq[0] == 8'hFD && seq[1] == 8'hFE),
          k == 0 ? "0x94 on a tick: not FE or FD,FE" : "0xFF on a tick: not FE or FD,FE");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_MPU_ACK_TICK: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_MPU_ACK_TICK: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_MPU_ACK_TICK: timeout");
  end

endmodule
