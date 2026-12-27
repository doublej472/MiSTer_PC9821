// ==== WHAT THIS PROVES ====
// The real pc9821_kbd drives the real master 8259 (pc9821_interrupts, through its INTA bridge): with a delivered byte left unread and IF off across several transfer ticks, the keyboard's one-clk re-poke dip does not withdraw the latched IRQ1 request, so an acknowledge swept across every cycle of the tick (the dip and its recovery included) returns the keyboard vector 0x09 and sets ISR bit 1 every time, never the master's spurious 0x0F; NP2kai io/pic.c:238 (`pi[0].irr |= bit;`) only sets the request while the byte waits and io/serial.c keyboard_callback re-pokes it, it never drops it. FAIL-FIRST: with IRQ1's withdraw unfiltered the acknowledge on the dip's recovery cycle read 0x0F.
// NP2kai io/pic.c:238 `pi[0].irr |= bit;`: a re-poke while the request is pending leaves it pending.

`timescale 1ns / 1ps

module tb_pc9821_kbd_pic_dip;

  reg clk = 0;
  always #10 clk = ~clk;
  reg rst_n = 0;

  reg        kbd_cs = 0, kbd_a0 = 0, kbd_wr = 0, kbd_rd = 0;
  reg  [7:0] kbd_din = 0;
  wire [7:0] kbd_dout;
  wire       kbd_irq;
  reg [10:0] ps2_key = 0;

  reg        io_wr = 0, io_rd = 0;
  reg [15:0] io_addr = 0;
  reg  [7:0] io_din = 0;
  reg        master_cs = 0;
  wire [7:0] irq_dout;
  wire       cpu_intr;
  reg        cpu_inta = 0;
  wire [31:0] cpu_inta_din;
  wire       cpu_inta_ready;
  wire [7:0] dbg_imr, dbg_irr, dbg_isr;

  // ==== DUT ====
  localparam integer XFER = 16;
  pc9821_kbd #(.SYS_CLOCK_HZ(50_000_000), .XFER_TICK_CYCLES(26'(XFER))) kbd (
      .clk(clk), .rst_n(rst_n),
      .cs(kbd_cs), .a0(kbd_a0), .wr(kbd_wr), .rd(kbd_rd), .din(kbd_din), .dout(kbd_dout),
      .irq(kbd_irq), .ps2_key(ps2_key)
  );

  pc9821_interrupts #(.SYS_CLOCK_HZ(50_000_000)) irqblk (
      .clk(clk), .reset_n(rst_n), .cpu_reset_n(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(irq_dout),
      .master_cs(master_cs), .slave_cs(1'b0), .pit_cs(1'b0),
      .keyboard_irq(kbd_irq), .vsync_irq(1'b0), .master_aux_irq(4'b0000), .slave_irq(8'h00),
      .cpu_intr(cpu_intr), .cpu_inta(cpu_inta),
      .cpu_inta_din(cpu_inta_din), .cpu_inta_ready(cpu_inta_ready),
      .pit_out0(), .pit_out1(), .pit_out2(),
      .dbg_imr(dbg_imr), .dbg_irr(dbg_irr), .dbg_isr(dbg_isr),
      .dbg_s_imr(), .dbg_s_isr()
  );

  // ==== CHECKS ====
  integer errors = 0;
  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // The transfer-tick phase at each PIC acknowledge: the sweep must land on every one.
  reg [XFER-1:0] phase_hit;
  always @(posedge clk)
    if (!rst_n) phase_hit <= '0;
    else if (irqblk.pic_ack) phase_hit[kbd.xfer_gap ? '0 : kbd.xfer_div - kbd.XFER_START + 1'b1] <= 1'b1;

  task automatic kbd_write(input control, input [7:0] data);
    begin
      @(negedge clk);
      kbd_a0 = control; kbd_din = data; kbd_cs = 1; kbd_wr = 1;
      @(negedge clk);
      kbd_cs = 0; kbd_wr = 0;
    end
  endtask

  task automatic pic_write(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = portnum; io_din = data; master_cs = 1; io_wr = 1;
      @(negedge clk);
      io_wr = 0; master_cs = 0;
    end
  endtask

  task automatic inta_cycle(output [7:0] vec);
    begin
      cpu_inta = 1;
      @(negedge clk);
      while (!cpu_inta_ready) @(negedge clk);
      vec = cpu_inta_din[7:0];
      cpu_inta = 0;
      @(negedge clk);
    end
  endtask

  task automatic wait_dip;
    integer t;
    begin
      t = 0;
      @(negedge clk);
      while (kbd_irq && t < 4 * XFER) begin
        @(negedge clk);
        t = t + 1;
      end
      if (kbd_irq) fail("no re-poke dip while the byte waits unread");
    end
  endtask

  // ==== STIMULUS ====
  integer d, i;
  reg [7:0] vec_first, vec;
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    pic_write(16'h0000, 8'h11);
    pic_write(16'h0002, 8'h08);
    pic_write(16'h0002, 8'h80);
    pic_write(16'h0002, 8'h1D);
    pic_write(16'h0002, 8'hFD);

    kbd_write(1'b1, 8'h5E);
    kbd_write(1'b1, 8'h05);
    @(negedge clk);
    ps2_key = {1'b1, 1'b1, 1'b0, 8'h1C};
    i = 0;
    while (!kbd.status_reg[1] && i < 40) begin
      @(negedge clk);
      i = i + 1;
    end
    if (!kbd.status_reg[1]) fail("the key byte was never delivered");

    for (d = 0; d < XFER + 2; d = d + 1) begin
      repeat (3 * XFER) @(negedge clk);
      if (!dbg_irr[1]) fail("IRQ1 not latched after several ticks with the byte unread and IF off");
      wait_dip;
      repeat (d) @(negedge clk);
      inta_cycle(vec_first);
      inta_cycle(vec);
      if (vec !== 8'h09) begin
        $display("FAIL: acknowledge %0d cycles after the dip read vector %02x, want 09 (the keyboard) @ %0t",
                 d, vec, $time);
        errors = errors + 1;
      end
      if (dbg_isr !== 8'h02) begin
        $display("FAIL: acknowledge %0d cycles after the dip left ISR %02x, want 02 @ %0t", d, dbg_isr, $time);
        errors = errors + 1;
      end
      pic_write(16'h0000, 8'h20);
      if (!kbd.status_reg[1]) fail("the byte was consumed: the sweep needs it unread");
    end
    if (phase_hit !== {XFER{1'b1}}) begin
      $display("FAIL: the acknowledge sweep missed tick phases: %b", phase_hit);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_KBD_PIC_DIP: PASS");
      $finish;
    end else $fatal(1, "TB_PC9821_KBD_PIC_DIP: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_KBD_PIC_DIP: TIMEOUT");
  end

endmodule
