// Master/slave 8259A pair, 8254 PIT, and two-cycle INTA bridge. Slave IRQ13 is the bus mouse
// (NP2kai io/mouseif.c:131-140).
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single synchronous clock `clk`; two synchronous active-low resets:
//      - `reset_n`: resets master PIC, slave PIC, PIT, and INTA bridge (`reset_n && cpu_reset_n`).
//      - `cpu_reset_n`: resets ONLY the INTA bridge (`reset_n && cpu_reset_n`), leaving PIC and
//        PIT state and pending IRQs intact across a CPU-only warm reset.
//    - Parameter `SYS_CLOCK_HZ` (default 0): forwarded to the internal 8254 PIT (must be
//      `> 2_457_600` for its default 2.4576 MHz input clock).
// 2. Handshake:
//    - I/O register port (`io_wr`, `io_rd`, `io_addr`, `master_cs`, `slave_cs`, `pit_cs`, `io_din`,
//      `io_dout`): 1-cycle synchronous `io_wr`/`io_rd` strobes. At most one of `master_cs`,
//      `slave_cs`, `pit_cs` may be asserted in a cycle while `reset_n` is high (sim-only `$fatal`).
//      `io_dout` is combinational (`8'hFF` when no chip select is active).
//    - IRQ inputs (`keyboard_irq`, `vsync_irq`, `master_aux_irq[3:0]`, `slave_irq[7:0]`):
//      synchronous active-high lines to the master/slave 8259A inputs (edge-triggered unless LTIM).
//    - CPU INTA port (`cpu_intr`, `cpu_inta`, `cpu_inta_din`, `cpu_inta_ready`): two-cycle INTA
//      handshake via the internal INTA bridge (`cpu_intr` registered; `cpu_inta_ready` 1-cycle
//      pulse; INTA1 returns `32'h0` and acknowledges PICs, INTA2 returns `{24'h0, vector}`).
// 3. Latency & Mode Asymmetry:
//    - `io_dout`: 0-cycle combinational.
//    - `cpu_intr`: registered (1 cycle after master PIC `int_out`).
//    - `WD_*` withdraw masks: select lines that may withdraw a pending IRR bit on falling edge
//      before INTA (`WD_MASK` while masked in IMR, `WD_UNMASKED` even when unmasked, `WD_FILTER`
//      requiring 2 consecutive low cycles): master `WD_MASK=8'hC7, WD_UNMASKED=8'hC7,
//      WD_FILTER=8'h42`; slave `WD_MASK=8'hBA, WD_UNMASKED=8'h12, WD_FILTER=8'h12`.
//    - Cascade: master IR7 is driven by slave `int_out`; slave INTA fires on `pic_ack && master_hi7`;
//      `selected_vector` selects `slave_vec` when `master_acked_valid && master_acked_irq == 3'd7`.
// 4. Packing & Valid Ranges:
//    - `io_addr[15:0]`: only `io_addr[1]` is used for master/slave PIC (`a0`) and `io_addr[2:1]`
//      for PIT (`addr[1:0]`); all other address bits are ignored.
//    - Master IR map: IR0=`pit_out0`, IR1=`keyboard_irq`, IR2=`vsync_irq`,
//      IR6..3=`master_aux_irq[3:0]`, IR7=slave cascade.
//    - Slave IR map: IR15..8=`slave_irq[7:0]` (slave IR7..0).
//    - `pit_out0..2`: registered 8254 channel 0..2 outputs.
//    - `dbg_imr`, `dbg_irr`, `dbg_isr`, `dbg_s_imr`, `dbg_s_isr`: live PIC register snapshots.

`timescale 1ns / 1ps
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
    // The beeper (8253 channel 1).
    output wire        pit_out1,
    output wire        pit_out2,

    output wire [7:0] dbg_imr,
    output wire [7:0] dbg_irr,
    output wire [7:0] dbg_isr,
    output wire [7:0] dbg_s_imr,
    output wire [7:0] dbg_s_isr
);

  // Also aliased at 0x3FD9-0x3FDF (NP2kai io/pit.c).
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

  // WD_* selects the IRQ lines that can withdraw a pending request before INTA.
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

  pc9821_pic #(.BASE_VEC(8'h10), .WD_MASK(8'hBA), .WD_UNMASKED(8'h12),
               .WD_FILTER(8'h12)) slave (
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
                      slave_dbg_irr};
  /* verilator lint_on UNUSEDSIGNAL */

  // synthesis translate_off
  always @(posedge clk) begin
    if (reset_n && (({1'b0, master_cs} + {1'b0, slave_cs} + {1'b0, pit_cs}) > 2'd1))
      $fatal(1, "pc9821_interrupts: overlapping chip selects (master_cs=%b slave_cs=%b pit_cs=%b)",
             master_cs, slave_cs, pit_cs);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
