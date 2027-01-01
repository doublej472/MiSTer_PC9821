`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// A CPU reset in the middle of an interrupt acknowledge does not leave pc9821_interrupts' INTA handshake mid-sequence: with the master 8259A programmed as the BIOS programs it (ICW2 0x08, ICW4 0x1D) and IR1 requesting, the CPU's reset (cpu_reset_n, the reset 0xF0 and a triple fault pull) is asserted at each point of the acknowledge - during the first INTA, between the two INTAs, and on each cycle of the second - and after it the PIC is re-initialised and IR1 raised again, and the next acknowledge is the i486 INTA pair again: the first INTA answers once with a dummy 0, the second once with the vector ICW2 + IR = 0x09 (the 8259A's vector byte, Intel 8259A datasheet), never the stale state's 0x00; the CPU's reset leaves the PIC itself alone (its IMR survives the reset, so the PIC is reset only with the interrupt block). FAIL-FIRST: with the handshake reset only with the interrupt block, a reset between the two INTAs leaves it waiting for the second, so the next interrupt's first INTA is answered with the vector and its second with 0x00.
//
// ==== DUT ====
// pc9821_interrupts at 50 MHz; reset_n (the block's own reset) stays high after power-up, only
// cpu_reset_n is pulsed.
//
// ==== CHECKS ====
// CHK-1 the first INTA after the reset: exactly one ready, din 0.
// CHK-2 the second INTA: exactly one ready, din[7:0] = 0x09.
// CHK-3 the master IMR written before the reset reads back unchanged after it.
// CHK-4 non-vacuous: the reset landed while the handshake was not idle in every case but the
//       first, so each case exercises a mid-sequence state.
//
// ==== VERDICT ====
`default_nettype none
module tb_pc9821_inta_cpu_reset;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset_n = 0;
  reg cpu_reset_n = 0;
  reg io_wr = 0, io_rd = 0;
  reg [15:0] io_addr = 0;
  reg [7:0] io_din = 0;
  wire [7:0] io_dout;
  reg master_cs = 0, slave_cs = 0, pit_cs = 0;
  reg keyboard_irq = 0, vsync_irq = 0;
  reg [3:0] master_aux_irq = 0;
  reg [7:0] slave_irq = 0;
  wire cpu_intr;
  reg cpu_inta = 0;
  wire [31:0] cpu_inta_din;
  wire cpu_inta_ready, pit_out0, pit_out1, pit_out2;
  wire [7:0] dbg_imr, dbg_irr, dbg_isr, dbg_s_imr, dbg_s_isr;

  pc9821_interrupts #(.SYS_CLOCK_HZ(50_000_000)) dut (.*);

  integer errors = 0;
  integer mid_hits = 0;

  task automatic write_port(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      io_addr   = portnum;
      master_cs = (portnum == 16'h0000) || (portnum == 16'h0002);
      slave_cs  = (portnum == 16'h0008) || (portnum == 16'h000A);
      io_din    = data;
      io_wr     = 1;
      @(negedge clk);
      io_wr     = 0;
      master_cs = 0;
      slave_cs  = 0;
    end
  endtask

  task automatic init_pics;
    begin
      write_port(16'h0000, 8'h11);
      write_port(16'h0002, 8'h08);
      write_port(16'h0002, 8'h80);
      write_port(16'h0002, 8'h1D);
      write_port(16'h0002, 8'hFD);
      write_port(16'h0008, 8'h11);
      write_port(16'h000A, 8'h10);
      write_port(16'h000A, 8'h07);
      write_port(16'h000A, 8'h01);
      write_port(16'h000A, 8'hFF);
    end
  endtask

  // One INTA bus cycle: INTA held until ready, dropped the cycle after (the CPU's accept gap).
  task automatic inta(output integer readies, output [31:0] din);
    integer n;
    begin
      readies = 0;
      @(negedge clk);
      cpu_inta = 1;
      n = 0;
      while (!cpu_inta_ready && n < 64) begin
        @(negedge clk);
        n = n + 1;
      end
      din = cpu_inta_din;
      if (cpu_inta_ready) readies = 1;
      @(negedge clk);
      cpu_inta = 0;
      repeat (3) begin
        @(negedge clk);
        if (cpu_inta_ready) readies = readies + 1;
      end
    end
  endtask

  // Raise IR1 and run the acknowledge, pulling the CPU's reset `at` cycles into INTA number
  // `which` (1 or 2), or between the two INTAs when `which` is 0.
  task automatic run_case(input integer which, input integer at);
    integer r, step;
    reg [31:0] d;
    reg inta1_seen, inta2_seen;
    begin
      inta1_seen = 1'b0;
      inta2_seen = 1'b0;
      @(negedge clk);
      keyboard_irq = 1;
      repeat (8) @(negedge clk);
      if (!cpu_intr) begin
        $display("FAIL case %0d/%0d: IR1 did not raise INT", which, at);
        errors = errors + 1;
      end
      if (which == 2 || which == 0) begin
        inta(r, d);
        if (r == 1 && d === 32'h0) inta1_seen = 1'b1;
      end
      @(negedge clk);
      if (which != 0) begin
        cpu_inta = 1;
        for (step = 0; step < at; step = step + 1) begin
          @(negedge clk);
          if (cpu_inta_ready) begin
            if (!inta1_seen) inta1_seen = 1'b1;
            else             inta2_seen = 1'b1;
          end
        end
      end
      // Mid-acknowledge iff INTA1 was accepted (dummy 0 ready) and INTA2 has not yet completed.
      if (inta1_seen && !inta2_seen) mid_hits = mid_hits + 1;
      cpu_reset_n = 0;
      cpu_inta    = 0;
      repeat (16) @(negedge clk);
      cpu_reset_n = 1;
      keyboard_irq = 0;
      repeat (4) @(negedge clk);
      if (dbg_imr !== 8'hFD) begin
        $display("FAIL CHK-3 case %0d/%0d: master IMR %02x after the CPU reset, want FD",
                 which, at, dbg_imr);
        errors = errors + 1;
      end
      // The acknowledge may have reached the PIC before the reset: an EOI retires that IR1.
      write_port(16'h0000, 8'h20);
      init_pics();
      @(negedge clk);
      keyboard_irq = 1;
      repeat (8) @(negedge clk);
      if (!cpu_intr) begin
        $display("FAIL case %0d/%0d: IR1 did not raise INT after the reset", which, at);
        errors = errors + 1;
      end
      inta(r, d);
      if (r != 1 || d !== 32'h0) begin
        $display("FAIL CHK-1 case %0d/%0d: first INTA after the reset: %0d ready(s), din %08x, want 1 and 0",
                 which, at, r, d);
        errors = errors + 1;
      end
      inta(r, d);
      if (r != 1 || d[7:0] !== 8'h09) begin
        $display("FAIL CHK-2 case %0d/%0d: second INTA after the reset: %0d ready(s), vector %02x, want 1 and 09",
                 which, at, r, d[7:0]);
        errors = errors + 1;
      end
      @(negedge clk);
      keyboard_irq = 0;
      write_port(16'h0000, 8'h20);
      repeat (4) @(negedge clk);
    end
  endtask

  integer k;
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset_n = 1;
    cpu_reset_n = 1;
    init_pics();
    run_case(1, 1);
    run_case(0, 0);
    for (k = 0; k < 4; k = k + 1) run_case(2, k);
    $display("the reset landed mid-acknowledge in %0d of 6 cases", mid_hits);
    if (mid_hits < 5) begin
      $display("FAIL CHK-4 the reset landed mid-acknowledge in only %0d cases", mid_hits);
      errors = errors + 1;
    end
    if (errors == 0) begin
      $display("TB_PC9821_INTA_CPU_RESET: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_INTA_CPU_RESET: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_INTA_CPU_RESET: TIMEOUT");
  end
endmodule
`default_nettype wire
