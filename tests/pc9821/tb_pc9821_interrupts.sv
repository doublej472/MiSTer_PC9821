`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The interrupt path from the device pins to the CPU-facing ports: master ICW4 programming, slave IRQ9 reaching the vector, the cascade acknowledge, the special fully nested mode the authentic disk ISR relies on, and the atomic acknowledge (a higher-priority request arriving between the vector being published and the acknowledge edge must not leave the master's ISR bit naming a different IRQ than the vector). No CPU is instantiated, so 'end to end' means to this module's ports. A further section pins the SPURIOUS-vector selection: after a prior cascade ack, a master-level spurious INTA (the request withdrawn by an IMR write before the handshake) must answer the MASTER's icw2_vec|7 = 0x0F, never the slave's parked 0x17 - the ack event decides the source, not the stale int_acked_irq (FAIL-FIRST: the old mux answers 0x17).

module tb_pc9821_interrupts;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset_n = 0;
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
  wire cpu_inta_ready, pit_out0;
  wire pit_out1;
  wire pit_out2;

  wire [7:0] dbg_imr, dbg_irr, dbg_isr;
  wire [7:0] dbg_s_imr, dbg_s_isr;

  reg [7:0] race_vec;

  // ==== DUT ====
  pc9821_interrupts #(.SYS_CLOCK_HZ(50_000_000)) dut (.*);

  integer errors = 0;
  // ==== STIMULUS ====

  task automatic set_selects(input [15:0] portnum);
    begin
      master_cs = (portnum == 16'h0000) || (portnum == 16'h0002);
      slave_cs  = (portnum == 16'h0008) || (portnum == 16'h000A);
      pit_cs    = ((portnum[15:3] == 13'h000E) || (portnum[15:3] == 13'h07FB)) &&
                  portnum[0];
    end
  endtask

  task automatic write_port(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = portnum;
      set_selects(portnum);
      io_din = data;
      io_wr = 1;
      @(negedge clk);
      io_wr = 0;
    end
  endtask

  task automatic init_pic(
      input [15:0] command_port, input [15:0] data_port,
      input [7:0] vector, input [7:0] icw3, input [7:0] icw4,
      input [7:0] mask);
    begin
      write_port(command_port, 8'h11);
      write_port(data_port, vector);
      write_port(data_port, icw3);
      write_port(data_port, icw4);
      write_port(data_port, mask);
    end
  endtask

  task automatic inta_cycle;
    begin
      @(negedge clk);
      cpu_inta = 1;
      while (!cpu_inta_ready) @(negedge clk);
      @(negedge clk);
      cpu_inta = 0;
      repeat (2) @(negedge clk);
    end
  endtask

  task automatic check_line(input integer line, input [7:0] want);
    begin
      write_port(16'h0002, 8'hFF);
      write_port(16'h000A, 8'hFF);
      if (line < 8)
        write_port(16'h0002, ~(8'h01 << line[2:0]));
      else begin
        write_port(16'h0002, 8'h7F);
        write_port(16'h000A, ~(8'h01 << (line[2:0] - 3'd0)));
      end
      if      (line == 1) keyboard_irq = 1;
      else if (line == 2) vsync_irq = 1;
      else if (line < 7)  master_aux_irq[line - 3] = 1;
      else                slave_irq[line - 8] = 1;
      repeat (8) @(posedge clk);
      if (!cpu_intr) begin
        $display("FAIL IRQ%0d did not assert INT", line);
        errors = errors + 1;
      end
      inta_cycle();
      inta_cycle();
      if (cpu_inta_din[7:0] !== want) begin
        $display("FAIL IRQ%0d vector %02x, want %02x", line, cpu_inta_din[7:0], want);
        errors = errors + 1;
      end
      repeat (4) @(posedge clk);
      keyboard_irq = 0; vsync_irq = 0; master_aux_irq = 0; slave_irq = 0;
      write_port(16'h0008, 8'h20);
      write_port(16'h0000, 8'h20);
      repeat (4) @(posedge clk);
    end
  endtask
  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset_n = 1;

    // ICW4 0x1D (master) and 0x09 (slave): BANK4@0x4BB1-0x4BC3.
    init_pic(16'h0000, 16'h0002, 8'h08, 8'h80, 8'h1D, 8'h7F);
    init_pic(16'h0008, 16'h000A, 8'h10, 8'h07, 8'h01, 8'hFD);
    if (!dut.master.icw4_sfnm) begin
      $display("FAIL master ICW4 0x1D did not set SFNM");
      errors = errors + 1;
    end

    @(negedge clk);
    slave_irq[1] = 1;
    repeat (8) @(posedge clk);
    if (!cpu_intr) begin
      $display("FAIL slave IRQ9 did not reach CPU");
      errors = errors + 1;
    end

    inta_cycle();

    @(negedge clk);
    cpu_inta = 1;
    while (!cpu_inta_ready) @(negedge clk);
    #1;
    if (cpu_inta_din[7:0] !== 8'h11) begin
      $display("FAIL cascade vector %02x", cpu_inta_din[7:0]);
      errors = errors + 1;
    end
    @(negedge clk);
    cpu_inta = 0;
    slave_irq[1] = 0;
    repeat (4) @(posedge clk);
    if (cpu_intr) begin
      $display("FAIL interrupt remained asserted after cascade INTA");
      errors = errors + 1;
    end

    write_port(16'h0008, 8'h20);
    write_port(16'h0000, 8'h20);

    // SFNM: the disk ISR omits the master EOI while a slave request is in service (BANK3@0xF9A5C-0xF9A6C).
    @(negedge clk);
    slave_irq[1] = 1;
    repeat (8) @(posedge clk);
    inta_cycle();
    inta_cycle();
    @(negedge clk);
    slave_irq[1] = 0;
    repeat (8) @(posedge clk);
    if (cpu_intr) begin
      $display("FAIL INT stayed high after the cascade was serviced");
      errors = errors + 1;
    end

    write_port(16'h0008, 8'h20);
    repeat (4) @(posedge clk);
    @(negedge clk);
    slave_irq[1] = 1;
    repeat (12) @(posedge clk);
    if (!cpu_intr) begin
      $display("FAIL SFNM did not forward a second slave request");
      errors = errors + 1;
    end
    slave_irq[1] = 0;
    inta_cycle();
    write_port(16'h0008, 8'h20);
    write_port(16'h0000, 8'h20);
    write_port(16'h0008, 8'h20);
    write_port(16'h0000, 8'h20);
    reset_n = 0;
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset_n = 1;
    repeat (4) @(posedge clk);
    init_pic(16'h0000, 16'h0002, 8'h08, 8'h80, 8'h1D, 8'h7F);
    init_pic(16'h0008, 16'h000A, 8'h10, 8'h07, 8'h01, 8'hFD);
    for (integer line = 1; line <= 6; line = line + 1)
      check_line(line, 8'h08 + line[7:0]);
    for (integer line = 8; line <= 15; line = line + 1)
      check_line(line, 8'h10 + (line[7:0] - 8'd8));

    write_port(16'h0002, 8'hFE);
    write_port(16'h0077, 8'h36);
    write_port(16'h0071, 8'h02);
    repeat (200) @(posedge clk);
    if (!cpu_intr) begin
      $display("FAIL IRQ0 (PIT terminal count) did not assert INT");
      errors = errors + 1;
    end
    inta_cycle();
    inta_cycle();
    if (cpu_inta_din[7:0] !== 8'h08) begin
      $display("FAIL IRQ0 vector %02x, want 08", cpu_inta_din[7:0]);
      errors = errors + 1;
    end
    write_port(16'h0000, 8'h20);

    reset_n = 0;
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset_n = 1;
    repeat (4) @(posedge clk);
    init_pic(16'h0000, 16'h0002, 8'h08, 8'h80, 8'h1D, 8'h7D);
    init_pic(16'h0008, 16'h000A, 8'h10, 8'h07, 8'h01, 8'hEF);
    @(negedge clk);
    slave_irq[4] = 1;
    repeat (8) @(posedge clk);
    if (!cpu_intr) begin
      $display("FAIL IRQ12 did not reach INT before the ack-race case");
      errors = errors + 1;
    end
    inta_cycle();
    @(negedge clk);
    cpu_inta = 1;
    keyboard_irq = 1;
    while (!cpu_inta_ready) @(negedge clk);
    race_vec = cpu_inta_din[7:0];
    @(negedge clk);
    cpu_inta = 0;
    repeat (4) @(posedge clk);
    if (race_vec >= 8'h10) begin
      if (dbg_isr !== 8'h80) begin
        $display("FAIL ack-race: vector %02x names the slave but the master ISR is %02x ",
                 race_vec, dbg_isr);
        errors = errors + 1;
      end
    end else if (dbg_isr !== (8'h01 << race_vec[2:0])) begin
      $display("FAIL ack-race: vector %02x names IRQ%0d but the master ISR is %02x",
               race_vec, race_vec[2:0], dbg_isr);
      errors = errors + 1;
    end
    keyboard_irq = 0;
    slave_irq[4] = 0;
    reset_n = 0;
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset_n = 1;
    repeat (4) @(posedge clk);

    init_pic(16'h0000, 16'h0002, 8'h08, 8'h80, 8'h1D, 8'h7D);
    init_pic(16'h0008, 16'h000A, 8'h10, 8'h07, 8'h01, 8'hEF);
    @(negedge clk);
    slave_irq[4] = 1;
    repeat (8) @(posedge clk);
    inta_cycle();
    inta_cycle();
    if (cpu_inta_din[7:0] !== 8'h14) begin
      $display("FAIL F1 setup: cascade vector %02x, want 14", cpu_inta_din[7:0]);
      errors = errors + 1;
    end
    slave_irq[4] = 0;
    write_port(16'h0008, 8'h20);
    write_port(16'h0000, 8'h20);
    repeat (4) @(posedge clk);
    @(negedge clk);
    keyboard_irq = 1;
    repeat (8) @(posedge clk);
    if (!cpu_intr) begin
      $display("FAIL F1: IRQ1 did not assert INT");
      errors = errors + 1;
    end
    keyboard_irq = 0;
    write_port(16'h0002, 8'hFF);
    repeat (4) @(posedge clk);
    inta_cycle();
    inta_cycle();
    if (cpu_inta_din[7:0] !== 8'h0F) begin
      $display("FAIL F1: spurious master INTA answered %02x, want 0F", cpu_inta_din[7:0]);
      errors = errors + 1;
    end
    reset_n = 0;
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset_n = 1;
    repeat (4) @(posedge clk);
  // ==== VERDICT ====

    if (errors == 0) begin
        $display("TB_PC9821_INTERRUPTS: PASS");
        $finish;
    end
    else $fatal(1, "TB_PC9821_INTERRUPTS: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_INTERRUPTS: TIMEOUT");
  end

endmodule
