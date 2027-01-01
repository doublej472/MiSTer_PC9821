`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The PC-9801-86's OPNA port model against NP2kai, register by register and flag by flag: the 0x18A shadow's per-register bytes and the 0x188 status flags match cbus/board86.c and sound/opntimer.c wherever the two references agree -- the timer overflow flag appears in the status read only while the timer's 0x27 enable bit is set (opntimer.c fmport_a/fmport_b, asserted for both timers), so with the enable clear the IRQ line stays low, a 0x27 write with bit 4 or 5 clears the matching flag, and registers above 0x0F read back the last data byte (0x20, 0x23), while the rhythm bank 0x10-0x1F reads the machine's FF with the extension closed (KIT1 YM29 READMAP, XE10T /OPNA2 IDC r10=FF). The SSG shadow's bytes are ASSERTED: register 7 reads the MACHINE's 0x00 (probes/OPNA.TXT CHIPID) and register 0x0f reads 0xff as NP2kai's opna_reset holds it, so master.lib's js_start read-modify-write (js_start.asm:67-72) lands on 0x80 - every tone/noise source routed, which is what js_start means - where NP2kai's 0xbf seed disconnects all six. An earlier reading took the 0x80 outcome as corruption; the capture shows it is the hardware's own. The joystick at 0x0E follows SSG register 0x0F bit 6 as NP2kai gates it: with a switch held it reads released while 0x0F holds its reset 0xff and the held switch once master.lib's js_sense has written 0x0F = 0x80. A register 0x29 write made with 0xA460 bit 0 closed (this bench's board) does not reach the chip, as on the Xe10 (docs/probes/XAUTO2-XE10-OPNIRQ1.TXT rows CA and CB, verdict closed29 DROPPED): a Timer B started with its 0x27 enable after 0x29 <- 00 written closed still raises the line.
//

// Reference: NP2kai (PRIMARY) cbus/board86.c (opna_i188/
// opna_i18a/opna_i18c/opna_i18e), sound/opna.c (opna_reset, opna_readRegister),
// sound/opntimer.c (opna_settimer, fmport_a/fmport_b), sound/fmboard.c
// (fmboard_getjoy). Every expected byte below is quoted from one of those.
//

// ==== DUT ====
// pc9821_opna driven at its own host port (0x188 = register select / status read, 0x18A = data), which is the addressing a driver uses; tb_pc9821_opna already proves iobus routes those ports here.
//
module tb_pc9821_opna_regs;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  reg clk = 0;
  always #10 clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  wire [7:0] io_dout;
  wire       io_rd_wait, irq;
  wire signed [19:0] snd_l, snd_r;
  reg  [5:0] joystick = 6'b111111;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .extend(1'b0),
    .joystick(joystick),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  integer errors = 0;
  integer divergences = 0;

  task automatic fail(input [8*100-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // A case where NP2kai and this RTL differ: PRINT it and count it, do not assert it.
  // The report owns the divergence; the bench owns the measurement.
  task automatic diverge(input [8*80-1:0] what, input [7:0] got, input [7:0] np2);
    begin
      $display("DIVERGENCE %0s: RTL=%02x NP2kai=%02x", what, got, np2);
      divergences = divergences + 1;
    end
  endtask

  // ==== STIMULUS ====
  task automatic write_port(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      @(negedge clk);
    end
  endtask

  task automatic read_port(input [15:0] portnum, output [7:0] data);
    begin
      @(negedge clk); io_addr = portnum; io_rd = 1;
      @(negedge clk); @(negedge clk);
      #1 data = io_dout;
      @(negedge clk); io_rd = 0;
      @(negedge clk);
    end
  endtask

  // The games' own register write: index to 0x188, data to 0x18A
  // (rec98 libs/master.lib/soundio.asm:52-56).
  task automatic sound_o(input [7:0] reg_index, input [7:0] data);
    begin
      write_port(16'h0188, reg_index);
      write_port(16'h018A, data);
    end
  endtask

  task automatic read_reg(input [7:0] reg_index, output [7:0] data);
    begin
      write_port(16'h0188, reg_index);
      read_port(16'h018A, data);
    end
  endtask

  task automatic wait_clk(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1) @(posedge clk);
    end
  endtask

  task automatic stop_and_clear;
    begin
      sound_o(8'h27, 8'h30);
      wait_clk(80);
    end
  endtask

  task automatic wait_irq(input integer limit, output integer cycles);
    integer n;
    begin
      n = 0;
      while (!irq && n < limit) begin @(posedge clk); n = n + 1; end
      cycles = irq ? n : 0;
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] v, rb;
  integer   n_cycles;
  integer   k;

  initial begin
    repeat (40) @(posedge clk);
    @(negedge clk); reset = 0;
    repeat (2000) @(posedge clk);

    // NP2kai's opna_reset seeds the register file: reg[0x07] = 0xbf,
    // reg[0x0e] = 0xff, reg[0x0f] = 0xff, everything else 0 (sound/opna.c:133-140).
    // The machine reads 0x00 at register 7 (docs/probes/OPNA.TXT:16, CHIPID:
    // `0x18A with 0x188=07 (SSG register 7; the references' reset seed is BF): 00`), and the
    // die-shot LLE agrees that an SSG read returns the register itself (fmopna_impl.c:2232-2235).
    // Registers 0x0F (0xff) and 0x00 (0x00) keep NP2kai's seeds.
    read_reg(8'h00, rb);
    if (rb !== 8'h00) fail("the fresh SSG shadow at register 0x00 is not 0x00");
    read_reg(8'h07, rb);
    if (rb !== 8'h00) fail("the fresh SSG shadow at register 0x07 is not the machine's 0x00 (OPNA.TXT CHIPID)");
    read_reg(8'h0F, rb);
    if (rb !== 8'hFF) fail("the fresh SSG shadow at register 0x0F is not the reference's 0xFF");

    // ---- 1b. NP2kai's third SSG shadow seed: register 0x0E = 0xff ---------
    // opna_reset (sound/opna.c:137-139) seeds reg[0x07], reg[0x0E] AND reg[0x0F].
    read_reg(8'h0E, rb);
    if (rb !== 8'hFF)
      fail("the SSG shadow's register 0x0E is not the reference's reset 0xFF (opna_reset, sound/opna.c:137)");

    // master.lib's js_start read-modify-write of register 7 (js_start.asm:67-72): from the
    // machine's 0x00 (OPNA.TXT CHIPID) it writes back 0x80; from NP2kai's 0xbf seed it would
    // write back 0xbf.
    read_reg(8'h07, rb);
    sound_o(8'h07, (rb & 8'h3F) | 8'h80);
    read_reg(8'h07, rb);
    if (rb !== 8'h80) fail("js_start's reg-7 read-modify-write result is not the machine's 0x80 (OPNA.TXT CHIPID + js_start.asm)");

    // NP2kai fmboard_getjoy (sound/fmboard.c:57-95) reads the stick only while SSG register
    // 0x0F bit 6 is clear.
    joystick = 6'b111110;                    // up held: NP2kai 0x3e | 0xc0
    // Nothing has written SSG register 0x0F yet, so it still holds its reset byte
    // 0xff (bit 6 set) and the stick is masked out, as NP2kai masks it.
    write_port(16'h0188, 8'h0E);
    read_port(16'h018A, v);
    if (v !== 8'hFF) fail("the joystick at 0x0E answered the stick with SSG reg 0x0F bit 6 set (NP2kai reads 0xFF)");
    sound_o(8'h0F, 8'h80);
    write_port(16'h0188, 8'h0E);
    read_port(16'h018A, v);
    if ((v & 8'h3F) !== 8'h3E)
      fail("the joystick at 0x0E is not live after SSG reg 0x0F bit 6 is cleared (js_sense's own sequence)");
    joystick = 6'b111111;

    read_reg(8'hFF, rb);
    if (rb !== 8'h01) fail("register 0xFF did not answer the -86 chip ID 0x01");

    // The rhythm bank 0x10-0x1F reads FF with the extension closed on the machine
    // (docs/probes/KIT1-XE10-YM29.TXT:7 `r10= FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF`;
    // docs/probes/XE10T-XE10-OPNA2.TXT:28 `r10=FF`), which outranks NP2kai's s.data. 0x20 and
    // 0x23 keep the NP2kai echo of a data write.
    write_port(16'h0188, 8'h10);
    write_port(16'h018A, 8'h01);
    read_port(16'h018A, rb);
    if (rb !== 8'hFF) fail("rhythm register 0x10 with the extension closed did not read the machine's FF");
    write_port(16'h0188, 8'h11);
    write_port(16'h018A, 8'h3F);
    read_port(16'h018A, rb);
    if (rb !== 8'hFF) fail("rhythm register 0x11 with the extension closed did not read the machine's FF");
    write_port(16'h0188, 8'h18);
    write_port(16'h018A, 8'hDF);
    read_port(16'h018A, rb);
    if (rb !== 8'hFF) fail("rhythm register 0x18 with the extension closed did not read the machine's FF");
    write_port(16'h0188, 8'h1D);
    write_port(16'h018A, 8'h9F);
    read_port(16'h018A, rb);
    if (rb !== 8'hFF) fail("rhythm register 0x1D with the extension closed did not read the machine's FF");
    write_port(16'h0188, 8'h20);
    write_port(16'h018A, 8'h5A);
    read_port(16'h018A, rb);
    if (rb !== 8'h5A) fail("a data write to register 0x20 was not the byte 0x18A reads back");
    write_port(16'h0188, 8'h23);
    write_port(16'h018A, 8'hA5);
    read_port(16'h018A, rb);
    if (rb !== 8'hA5) fail("a data write to register 0x23 was not the byte 0x18A reads back");

    stop_and_clear;
    sound_o(8'h26, 8'hFF);
    sound_o(8'h27, 8'h0A);
    wait_irq(60000, n_cycles);
    if (n_cycles == 0) fail("Timer B with its IRQ enabled never raised the board IRQ line");
    read_port(16'h0188, rb);
    if (rb[1] !== 1'b1) fail("Timer B's overflow flag is not status bit 1 with its IRQ enabled");
    sound_o(8'h27, 8'h2A);
    wait_clk(80);
    read_port(16'h0188, rb);
    if (rb[1] !== 1'b0) fail("Timer B's flag did not clear on a 0x27 write with bit 5 set");
    if (irq !== 1'b0) fail("the IRQ stayed up after Timer B's flag was cleared");

    // ---- 7. Timer B, IRQ DISABLED: the flag is not set -------------------
    // fmport_b guards the status write with (reg[0x27] & 0x08), so with bit3
    // clear the overflow leaves status bit 1 at 0 (opntimer.c:113-116). The
    // line must also stay low.
    stop_and_clear;
    sound_o(8'h26, 8'hFF);
    sound_o(8'h27, 8'h02);
    wait_clk(40000);
    read_port(16'h0188, rb);
    if (rb[1] !== 1'b0) fail("Timer B's overflow flag set with its IRQ enable (0x27 bit3) clear");
    if (irq !== 1'b0) fail("Timer B's clear IRQ enable did not hold the board line low");

    stop_and_clear;
    sound_o(8'h24, 8'hFC);
    sound_o(8'h25, 8'h00);
    sound_o(8'h27, 8'h01);
    wait_clk(40000);
    read_port(16'h0188, rb);
    if (rb[0] !== 1'b0) fail("Timer A's overflow flag set with its IRQ enable (0x27 bit2) clear");
    if (irq !== 1'b0) fail("Timer A's clear IRQ enable did not hold the board line low");
    stop_and_clear;
    sound_o(8'h24, 8'hFC);
    sound_o(8'h25, 8'h00);
    sound_o(8'h27, 8'h05);
    wait_irq(60000, n_cycles);
    if (n_cycles == 0) fail("Timer A with its IRQ enabled never raised the board IRQ line");
    read_port(16'h0188, rb);
    if (rb[0] !== 1'b1) fail("Timer A's overflow flag is not status bit 0 with its IRQ enabled");
    sound_o(8'h27, 8'h34);
    wait_clk(80);
    read_port(16'h0188, rb);
    if (rb[0] !== 1'b0) fail("Timer A's flag did not clear on a 0x27 write with bit 4 set");

    // A 0x29 write with the extension closed is dropped on the Xe10 (docs/probes/
    // XAUTO2-XE10-OPNIRQ1.TXT, xe10t_decode.py `closed29 DROPPED`: CB, 0x29 <- 00 open and 1F
    // closed, leaves timer A's line low; CA, 1F open and 00 closed, raises it). This bench's
    // board is closed, so the reset value 1F still opens Timer B's line.
    stop_and_clear;
    sound_o(8'h29, 8'h00);
    sound_o(8'h26, 8'hFF);
    sound_o(8'h27, 8'h0A);
    wait_irq(60000, n_cycles);
    if (n_cycles == 0)
      fail("Timer B did not raise the IRQ after 0x29 <- 00 written closed");
    sound_o(8'h29, 8'h1F);
    stop_and_clear;

    stop_and_clear;
    // The Xe10's 0x188 bits 6:2 are those of the last byte read through 0x18A/0x18C/0x18E
    // (docs/probes/KIT2-XE10-OPNA4.TXT `RD29_O ... post=29` then `S3A_A0 seen=1 st188=29`), so a
    // 0x18A read of 0x00 comes first: the chip itself adds nothing there.
    read_reg(8'h00, rb);
    read_port(16'h0188, rb);
    if (rb[6:2] !== 5'b00000) fail("the 0x188 status has a live bit outside BUSY and the two timer flags");

    // ==== VERDICT ====
    $display("NOTE TB_PC9821_OPNA_REGS: %0d NP2kai divergence(s) named above", divergences);
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_REGS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_REGS: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_OPNA_REGS: TIMEOUT");
  end
endmodule
