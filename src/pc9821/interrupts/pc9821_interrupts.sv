// Master/slave 8259A pair, PIT and the INTA handshake. Slave IRQ13 is the bus mouse (NP2kai io/mouseif.c:131-140).

`default_nettype none

module pc9821_interrupts #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input wire clk,
    input wire reset_n,
    input wire cpu_reset_n,

    input  wire        io_wr,
    input  wire        io_rd,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [15:0] io_addr,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        master_cs,
    input  wire        slave_cs,
    input  wire        pit_cs,
    input  wire  [7:0] io_din,
    output wire  [7:0] io_dout,

    input wire keyboard_irq,
    input wire vsync_irq,
    input wire [3:0] master_aux_irq,
    input wire [7:0] slave_irq,

    output wire        cpu_intr,
    input  wire        cpu_inta,
    output wire [31:0] cpu_inta_din,
    output wire        cpu_inta_ready,
    output wire        pit_out0,
    // The beeper (docs/dev/interrupts.md).
    output wire        pit_out1,
    output wire        pit_out2,

    output wire [7:0] dbg_imr,
    output wire [7:0] dbg_irr,
    output wire [7:0] dbg_isr,
    output wire [7:0] dbg_s_imr,
    output wire [7:0] dbg_s_isr
);

  // Also at 0x3FD9-0x3FDF (docs/dev/interrupts.md).
  wire [1:0] pit_addr = io_addr[2:1];

  wire [7:0] master_dout, slave_dout, pit_dout;
  wire master_int, slave_int;
  wire [7:0] master_vec, slave_vec;
  wire [2:0] master_irq, slave_irq_num;
  wire [2:0] master_acked_irq, slave_acked_irq;
  wire master_acked_valid, slave_acked_valid;
  wire [7:0] slave_dbg_imr, slave_dbg_irr, slave_dbg_isr;
  wire pic_ack;
  wire master_hi7, slave_hi7, slave_any;
  wire cascade_ack = pic_ack && master_hi7;
  wire [7:0] selected_vector = (master_acked_valid && (master_acked_irq == 3'd7)) ? slave_vec :
                                                                  master_vec;

  assign io_dout = master_cs ? master_dout :
                   slave_cs  ? slave_dout  :
                   pit_cs    ? pit_dout    : 8'hFF;

  // docs/dev/interrupts.md has the withdraw lines and their probes.
  /* verilator lint_off PINCONNECTEMPTY */  // only the slave's int_any is read
  pc9821_pic #(.BASE_VEC(8'h08), .CASCADE_IRQ(7), .WD_MASK(8'hC7),
               .WD_UNMASKED(8'hC7), .WD_FILTER(8'h42)) master (
                   .clk(clk), .rst_n(reset_n), .cs(master_cs), .wr(io_wr), .rd(io_rd),
                   .a0(io_addr[1]), .din(io_din), .dout(master_dout),
                   .ir_in({slave_int, master_aux_irq, vsync_irq, keyboard_irq, pit_out0}),
                   .int_out(master_int), .int_vec(master_vec), .int_irq(master_irq), .int_hi7(master_hi7), .int_any(), .late7_ok(slave_any),
                   .int_acked_irq(master_acked_irq), .int_acked_valid(master_acked_valid),
                   .inta(pic_ack),
                   .dbg_imr(dbg_imr), .dbg_irr(dbg_irr), .dbg_isr(dbg_isr)
               );
  /* verilator lint_on PINCONNECTEMPTY */

  pc9821_pic #(.BASE_VEC(8'h10), .WD_MASK(8'h9A), .WD_UNMASKED(8'h12),
               .WD_FILTER(8'h10)) slave (
                   .clk(clk), .rst_n(reset_n), .cs(slave_cs), .wr(io_wr), .rd(io_rd),
                   .a0(io_addr[1]), .din(io_din), .dout(slave_dout), .ir_in(slave_irq),
                   .int_out(slave_int), .int_vec(slave_vec), .int_irq(slave_irq_num), .int_hi7(slave_hi7), .int_any(slave_any), .late7_ok(1'b1),
                   .int_acked_irq(slave_acked_irq), .int_acked_valid(slave_acked_valid),
                   .inta(cascade_ack),
                   .dbg_imr(slave_dbg_imr), .dbg_irr(slave_dbg_irr), .dbg_isr(slave_dbg_isr)
               );

  pc9821_pit #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) pit (
      .clk(clk), .rst_n(reset_n), .cs(pit_cs), .addr(pit_addr),
      .wr(io_wr), .rd(io_rd), .din(io_din), .dout(pit_dout),
      .out0(pit_out0), .out1(pit_out1), .out2(pit_out2)
  );

  pc9821_inta_bridge inta_bridge (
      .clk(clk), .reset_n(reset_n && cpu_reset_n), .pic_interrupt_do(master_int),
      .pic_interrupt_vector(selected_vector), .pic_interrupt_done(pic_ack),
      .cpu_intr(cpu_intr), .cpu_inta(cpu_inta),
      .cpu_inta_din(cpu_inta_din), .cpu_inta_ready(cpu_inta_ready)
  );

  assign dbg_s_imr = slave_dbg_imr;
  assign dbg_s_isr = slave_dbg_isr;

  /* verilator lint_off UNUSEDSIGNAL */
  wire _unused_ok = &{1'b0, master_irq, slave_irq_num, slave_hi7, slave_acked_irq, slave_acked_valid,
                      slave_dbg_imr, slave_dbg_irr, slave_dbg_isr};
  /* verilator lint_on UNUSEDSIGNAL */

endmodule

`default_nettype wire
