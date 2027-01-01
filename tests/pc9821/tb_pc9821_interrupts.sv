`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The interrupt path from the device pins to the CPU-facing ports: master ICW4 programming, slave IRQ9 reaching the vector, the cascade acknowledge, the special fully nested mode the authentic disk ISR relies on, and the atomic acknowledge (a higher-priority request arriving between the vector being published and the acknowledge edge must not leave the master's ISR bit naming a different IRQ than the vector). No CPU is instantiated, so 'end to end' means to this module's ports. A further section pins the SPURIOUS-vector selection: after a prior cascade ack, a master-level spurious INTA (the request withdrawn by an IMR write before the handshake) must answer the MASTER's icw2_vec|7 = 0x0F, never the slave's parked 0x17 - the ack event decides the source, not the stale int_acked_irq (FAIL-FIRST: the old mux answers 0x17). And the acknowledge is the 8259A's 8086-mode one (8259A data sheet: ISR set and IRR reset on the first INTA, the vector on the second; MAME pic8259.cpp:98-115): IR0 from the PIT's terminal count, withdrawn by the PIT's mode-0 control word between the two INTAs, still answers 0x08 with master ISR bit 0 set (FAIL-FIRST: the bridge acknowledged on the second INTA and answered the spurious 0x0F with no ISR bit), while IR0 withdrawn more than 63 clk before the first INTA (pc9821_pic's late acknowledge, tb_pc9821_irq_poll_race) answers the spurious 0x0F and sets no ISR bit. A sweep holds the same rule at every offset between the two INTAs with 1, 8, 32 and 128 clk of INTA low between them: IR1 withdrawn there still answers 0x09 with ISR bit 1, IR1 replaced by IR3 answers 0x09 with ISR bit 1, and IR1 arriving over an acknowledged IR3 (overtaking it in priority) answers 0x0B with ISR bit 3, one ready per INTA each time (FAIL-FIRST: the second-INTA acknowledge answers 0x0F, 0x0B and 0x09).

module tb_pc9821_interrupts;
  reg clk = 0;
  always #10 clk = ~clk;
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
  wire cpu_reset_n = 1'b1;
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
  // One INTA pair with `gap` clk of INTA low between them; `ev` acts on the lines `at` clk
  // into the gap: 0 withdraws IR1, 1 replaces IR1 by IR3, 2 has IR1 overtake a pending IR3.
  integer sweep_runs = 0;
  task automatic sweep_pair(input integer ev, input integer gap, input integer at);
    integer k, n, readies;
    reg [7:0] want, want_isr, got;
    begin
      init_pic(16'h0000, 16'h0002, 8'h08, 8'h80, 8'h1D, 8'hF5);
      init_pic(16'h0008, 16'h000A, 8'h10, 8'h07, 8'h01, 8'hFF);
      @(negedge clk);
      if (ev == 2) master_aux_irq[0] = 1; else keyboard_irq = 1;
      repeat (8) @(negedge clk);
      want     = (ev == 2) ? 8'h0B : 8'h09;
      want_isr = (ev == 2) ? 8'h08 : 8'h02;
      readies = 0;
      cpu_inta = 1;
      n = 0;
      while (!cpu_inta_ready && n < 64) begin @(negedge clk); n = n + 1; end
      readies = readies + (cpu_inta_ready ? 1 : 0);
      @(negedge clk);
      cpu_inta = 0;
      for (k = 0; k < gap; k = k + 1) begin
        if (k == at) begin
          if (ev == 0) keyboard_irq = 0;
          if (ev == 1) begin keyboard_irq = 0; master_aux_irq[0] = 1; end
          if (ev == 2) keyboard_irq = 1;
        end
        if (cpu_inta_ready) readies = readies + 1;
        @(negedge clk);
      end
      cpu_inta = 1;
      n = 0;
      while (!cpu_inta_ready && n < 64) begin @(negedge clk); n = n + 1; end
      readies = readies + (cpu_inta_ready ? 1 : 0);
      got = cpu_inta_din[7:0];
      @(negedge clk);
      cpu_inta = 0;
      repeat (3) @(negedge clk);
      sweep_runs = sweep_runs + 1;
      if (readies != 2 || got !== want || dbg_isr !== want_isr) begin
        if (errors < 20)
          $display("FAIL INTA sweep ev %0d gap %0d at %0d: %0d readies, vector %02x ISR %02x, want 2, %02x, %02x (acknowledged on the first INTA)",
                   ev, gap, at, readies, got, dbg_isr, want, want_isr);
        errors = errors + 1;
      end
      keyboard_irq = 0; master_aux_irq = 0;
      repeat (4) @(negedge clk);
      write_port(16'h0000, 8'h20);
      write_port(16'h0000, 8'h20);
      reset_n = 0;
      repeat (2) @(negedge clk);
      reset_n = 1;
      repeat (2) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset_n = 1;

    // ICW4 0x1D (master) and 0x09 (slave): BANK4@0x4BB1-0x4BC3.
    // Negative control: with SFNM=0 (ICW4 0x0D), a second slave request is blocked while master ISR7 is set.
    init_pic(16'h0000, 16'h0002, 8'h08, 8'h80, 8'h0D, 8'h7F);
    init_pic(16'h0008, 16'h000A, 8'h10, 8'h07, 8'h01, 8'hFD);
    @(negedge clk); slave_irq[1] = 1;
    repeat (8) @(posedge clk);
    inta_cycle(); inta_cycle();
    @(negedge clk); slave_irq[1] = 0;
    write_port(16'h0008, 8'h20);
    repeat (4) @(posedge clk);
    @(negedge clk); slave_irq[1] = 1;
    repeat (12) @(posedge clk);
    if (cpu_intr) begin
      $display("FAIL master ICW4 0x0D (SFNM=0) forwarded a second slave request while master ISR7 was set");
      errors = errors + 1;
    end
    @(negedge clk); slave_irq[1] = 0;
    write_port(16'h0008, 8'h20);
    write_port(16'h0000, 8'h20);
    repeat (4) @(posedge clk);

    init_pic(16'h0000, 16'h0002, 8'h08, 8'h80, 8'h1D, 8'h7F);
    init_pic(16'h0008, 16'h000A, 8'h10, 8'h07, 8'h01, 8'hFD);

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

    // IR0 withdrawn between the two INTAs: the 8259A acknowledged it on the first, so the
    // second hands its vector and its ISR bit stays set. The PIT's mode-0 control word drops
    // OUT0 (8254 data sheet), which withdraws an IR0 still in the IRR.
    init_pic(16'h0000, 16'h0002, 8'h08, 8'h80, 8'h1D, 8'hFE);
    init_pic(16'h0008, 16'h000A, 8'h10, 8'h07, 8'h01, 8'hFF);
    write_port(16'h0077, 8'h30);
    write_port(16'h0071, 8'h04);
    write_port(16'h0071, 8'h00);
    repeat (200) @(posedge clk);
    if (!cpu_intr || !pit_out0) begin
      $display("FAIL IR0 withdraw: the PIT's terminal count did not raise IR0 and INT");
      errors = errors + 1;
    end
    inta_cycle();
    write_port(16'h0077, 8'h30);
    @(negedge clk);
    if (pit_out0) begin
      $display("FAIL IR0 withdraw: OUT0 still high after the mode-0 control word - the case proves nothing");
      errors = errors + 1;
    end
    inta_cycle();
    if (cpu_inta_din[7:0] !== 8'h08) begin
      $display("FAIL IR0 withdrawn between the INTAs: vector %02x, want 08 (acknowledged on the first INTA)",
               cpu_inta_din[7:0]);
      errors = errors + 1;
    end
    if (dbg_isr !== 8'h01) begin
      $display("FAIL IR0 withdrawn between the INTAs: master ISR %02x, want 01", dbg_isr);
      errors = errors + 1;
    end
    write_port(16'h0000, 8'h20);

    // IR0 withdrawn before the first INTA: no request at the acknowledge, the spurious IR7.
    write_port(16'h0077, 8'h30);
    write_port(16'h0071, 8'h04);
    write_port(16'h0071, 8'h00);
    repeat (200) @(posedge clk);
    if (!cpu_intr) begin
      $display("FAIL IR0 early withdraw: IR0 did not raise INT");
      errors = errors + 1;
    end
    write_port(16'h0077, 8'h30);
    repeat (80) @(posedge clk);
    inta_cycle();
    inta_cycle();
    if (cpu_inta_din[7:0] !== 8'h0F || dbg_isr !== 8'h00) begin
      $display("FAIL IR0 withdrawn before the first INTA: vector %02x ISR %02x, want 0F and 00",
               cpu_inta_din[7:0], dbg_isr);
      errors = errors + 1;
    end
    // The request withdrawn, replaced or overtaken at every offset between the two INTAs,
    // with 1, 8, 32 and 128 clk between them.
    for (integer ev = 0; ev < 3; ev = ev + 1)
      for (integer gi = 0; gi < 4; gi = gi + 1)
        for (integer at = 0; at < ((gi == 0) ? 1 : (gi == 1) ? 8 : (gi == 2) ? 32 : 128); at = at + 1)
          sweep_pair(ev, (gi == 0) ? 1 : (gi == 1) ? 8 : (gi == 2) ? 32 : 128, at);
    if (sweep_runs != 3 * (1 + 8 + 32 + 128)) begin
      $display("FAIL INTA sweep ran %0d pairs, want %0d", sweep_runs, 3 * (1 + 8 + 32 + 128));
      errors = errors + 1;
    end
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
