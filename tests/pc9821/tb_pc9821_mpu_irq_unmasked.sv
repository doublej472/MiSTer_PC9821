`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MPU_IRQ_UNMASKED: the MPU-PC98II's IR6 request is withdrawn when the card lowers its line, with IR6 masked or unmasked, as NP2kai does (cbus/mpu98ii.c mpu98ii_i0 :1101-1106 calls pic_resetirq when a read leaves nothing queued; io/pic.c pic_resetirq :267-275 clears the IRR bit with no look at the IMR): with the master IMR 0xBF (only IR6 open) and no acknowledge (IF = 0), a command's 0xFE ACK raises IRR bit 6 and INT, and reading the ACK from 0xE0D0 clears IRR bit 6 and drops INT, so nothing is delivered afterwards (Star Cruiser 2's NMD.COM polls each command's ACK with interrupts off, 0x14F1, and its IR6 handler 0xB59 waits with IF = 0 for a byte when entered: a stale request hangs it); a read that leaves a byte queued (0xAC: the ACK then the version byte) still leaves IRR bit 6 set and is delivered as vector 0x0E; and with IR6 masked the ACK read still clears IRR bit 6 (docs/probes/MPUTEST-XE10.TXT `IRQ imr=757D before=1001 pend=9841 after=9801 ack=FE`) - FAIL-FIRST, the master PIC held IR6's request while unmasked (WD_UNMASKED 8'h83): IRR bit 6 stayed set and INT stayed high after the ACK read. A byte left unread with IR6 unmasked keeps the request latched through every re-poke of the line, one 0x8E ACK and 0xAC's ACK and version byte on consecutive cycles (NP2kai io/pic.c:238 `pi[0].irr |= bit;`: IR6 withdraw filtered, WD_FILTER 8'h42, and a re-poke one low cycle) - FAIL-FIRST for that section, IRR bit 6 cleared on 3 cycles (unfiltered IR6 withdraw while unmasked), then 1 cycle with the filter alone (two consecutive re-pokes).

`default_nettype none

module tb_pc9821_mpu_irq_unmasked;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset_n = 0;

  // ==== DUT ====
  reg         io_wr = 0, io_rd = 0;
  reg  [15:0] io_addr = 0;
  reg  [7:0]  io_din = 0;
  wire [7:0]  io_dout;
  reg         master_cs = 0, slave_cs = 0, pit_cs = 0;
  reg         keyboard_irq = 0, vsync_irq = 0;
  wire [3:0]  master_aux_irq;
  reg  [7:0]  slave_irq = 0;
  wire        cpu_intr;
  reg         cpu_inta = 0;
  wire [31:0] cpu_inta_din;
  wire        cpu_inta_ready, pit_out0, pit_out1, pit_out2;
  wire [7:0]  dbg_imr, dbg_irr, dbg_isr, dbg_s_imr, dbg_s_isr;

  wire cpu_reset_n = 1'b1;
  pc9821_interrupts #(.SYS_CLOCK_HZ(50_000_000)) pics (.*);

  reg         mpu_cs = 0;
  wire [7:0]  mpu_dout;
  wire        mpu_irq, mpu_tx;
  pc9821_mpu #(.SYS_CLOCK_HZ(50_000_000)) mpu (
      .clk(clk), .reset(!reset_n), .cs(mpu_cs), .reg_sel(io_addr[1]), .wr(io_wr), .rd(io_rd),
      .din(io_din), .dout(mpu_dout), .uart_tx(mpu_tx), .irq(mpu_irq));
  // The MPU-PC98II's INT2 is the master's IR6 (ir_in bit 6 = master_aux_irq[3]).
  assign master_aux_irq = {mpu_irq, 3'b000};

  integer errors = 0;

  // ==== STIMULUS ====
  task automatic sel(input [15:0] p);
    begin
      master_cs = (p == 16'h0000) || (p == 16'h0002);
      slave_cs  = (p == 16'h0008) || (p == 16'h000A);
      pit_cs    = 1'b0;
      mpu_cs    = (p == 16'hE0D0) || (p == 16'hE0D2);
    end
  endtask

  task automatic wr(input [15:0] p, input [7:0] d);
    begin
      @(negedge clk); io_addr = p; sel(p); io_din = d; io_wr = 1;
      @(negedge clk); io_wr = 0; sel(16'hFFFF);
    end
  endtask

  task automatic rd(input [15:0] p, output [7:0] d);
    begin
      @(negedge clk); io_addr = p; sel(p); io_rd = 1;
      #1 d = mpu_cs ? mpu_dout : io_dout;
      @(negedge clk); io_rd = 0; sel(16'hFFFF);
    end
  endtask

  task automatic read_irr(output [7:0] d);
    begin
      wr(16'h0000, 8'h0A);          // OCW3: read IRR
      rd(16'h0000, d);
    end
  endtask

  task automatic wait_dsr;
    reg [7:0] st;
    integer n;
    begin
      n = 0; rd(16'hE0D2, st);
      while (st[7] && n < 100000) begin n = n + 1; rd(16'hE0D2, st); end
      if (st[7]) begin $display("FAIL no byte from the MPU"); errors = errors + 1; end
    end
  endtask

  task automatic inta_cycle;
    begin
      @(negedge clk); cpu_inta = 1;
      while (!cpu_inta_ready) @(negedge clk);
      @(negedge clk); cpu_inta = 0;
      repeat (2) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] irr, b;
  integer k, seen, drops;
  reg mon = 0;
  // During mon==1, at least one unread ACK stays queued in the MPU (no reads from 0xE0D0).
  always @(posedge clk) if (mon && !dbg_irr[6]) drops = drops + 1;
  initial begin
    repeat (4) @(negedge clk);
    reset_n = 1;
    repeat (4) @(negedge clk);
    // ICW4 0x1D (master) and 0x09 (slave) as tb_pc9821_interrupts; only IR6 open.
    wr(16'h0000, 8'h11); wr(16'h0002, 8'h08); wr(16'h0002, 8'h80); wr(16'h0002, 8'h1D); wr(16'h0002, 8'hBF);
    wr(16'h0008, 8'h11); wr(16'h000A, 8'h10); wr(16'h000A, 8'h07); wr(16'h000A, 8'h09); wr(16'h000A, 8'hFF);

    // 1) Unmasked, IF = 0: the ACK raises the request; its read withdraws it.
    wr(16'hE0D2, 8'hFF);
    wait_dsr();
    repeat (4) @(negedge clk);
    read_irr(irr);
    if (!irr[6] || !cpu_intr) begin
      $display("FAIL ACK pending: IRR %02x INT %0d, want bit 6 set and INT high", irr, cpu_intr); errors = errors + 1; end
    rd(16'hE0D0, b);
    if (b !== 8'hFE) begin $display("FAIL ACK read %02x, want FE", b); errors = errors + 1; end
    repeat (4) @(negedge clk);
    read_irr(irr);
    if (irr[6]) begin
      $display("FAIL unmasked: IRR %02x after the ACK read, want bit 6 clear (NP2kai pic_resetirq)", irr); errors = errors + 1; end
    seen = 0;
    for (k = 0; k < 2000; k = k + 1) begin @(negedge clk); if (cpu_intr) seen = 1; end
    if (seen != 0) begin $display("FAIL unmasked: INT high after the ACK read (a stale IR6 for the handler)"); errors = errors + 1; end

    // 2) A read that leaves a byte queued keeps the request, and it is delivered as INT 0Eh.
    wr(16'hE0D2, 8'hAC);
    wait_dsr();
    rd(16'hE0D0, b);
    if (b !== 8'hFE) begin $display("FAIL 0xAC ACK %02x, want FE", b); errors = errors + 1; end
    repeat (8) @(negedge clk);
    read_irr(irr);
    if (!irr[6] || !cpu_intr) begin
      $display("FAIL byte left: IRR %02x INT %0d, want bit 6 set and INT high", irr, cpu_intr); errors = errors + 1; end
    inta_cycle(); inta_cycle();
    if (cpu_inta_din[7:0] !== 8'h0E) begin
      $display("FAIL vector %02x, want 0E", cpu_inta_din[7:0]); errors = errors + 1; end
    rd(16'hE0D0, b);
    wr(16'h0000, 8'h20);
    repeat (8) @(negedge clk);

    // 3) Masked: the ACK read clears IRR bit 6 (MPUTEST-XE10.TXT pend=9841 after=9801).
    wr(16'h0002, 8'hFF);
    wr(16'hE0D2, 8'hFF);
    wait_dsr();
    repeat (4) @(negedge clk);
    read_irr(irr);
    if (!irr[6]) begin $display("FAIL masked: IRR %02x with the ACK pending, want bit 6 set", irr); errors = errors + 1; end
    rd(16'hE0D0, b);
    repeat (4) @(negedge clk);
    read_irr(irr);
    if (irr[6]) begin $display("FAIL masked: IRR %02x after the ACK read, want bit 6 clear", irr); errors = errors + 1; end

    // 4) Unmasked, IF = 0, a byte left unread: an ACK queued behind it (0x8E: one push) and 0xAC's
    //    ACK and version byte (two pushes on consecutive cycles) re-poke the line, and the latched
    //    request must hold through every re-poke (NP2kai io/pic.c:238 `pi[0].irr |= bit;` on a second
    //    event; a cycle with the bit clear is a window in which an acknowledge reads the spurious 0x0F).
    wr(16'h0002, 8'hBF);
    rd(16'hE0D2, b);
    while (!b[7]) begin rd(16'hE0D0, b); rd(16'hE0D2, b); end
    repeat (4) @(negedge clk);
    wr(16'hE0D2, 8'h8E);
    wait_dsr();
    repeat (4) @(negedge clk);
    drops = 0;
    mon = 1;
    wr(16'hE0D2, 8'h8E);
    repeat (2000) @(negedge clk);
    wr(16'hE0D2, 8'hAC);
    repeat (2000) @(negedge clk);
    mon = 0;
    if (drops != 0) begin
      $display("FAIL re-poke: IRR bit 6 cleared on %0d cycle(s) with a byte still unread", drops); errors = errors + 1; end
    if (!dbg_irr[6]) begin $display("FAIL re-poke: IRR %02x at the end, want bit 6 set", dbg_irr); errors = errors + 1; end

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_MPU_IRQ_UNMASKED: FAIL (%0d)", errors);
    $display("TB_PC9821_MPU_IRQ_UNMASKED: PASS");
    $finish;
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_MPU_IRQ_UNMASKED: FAIL (timeout)");
  end
endmodule

`default_nettype wire
