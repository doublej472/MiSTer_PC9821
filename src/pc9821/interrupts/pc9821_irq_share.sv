// Combines two active-high IRQ sources onto one edge-triggered 8259A input so a rising edge on
// one source while the other is already high still produces a visible rising edge (NP2kai
// sound/opntimer.c fmport_a/fmport_b, sound/pcm86c.c pcm86_cb; docs/probes/KIT2-XE10-RUNLOG.TXT).
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single synchronous clock `clk`; synchronous active-high `reset` (clears `a_q`, `b_q`, and
//      `bubble` to `0`). No parameters.
// 2. Handshake:
//    - Level-sensitive active-high inputs `irq_a`, `irq_b` (synchronous to `clk`) merged onto a
//      single active-high output `irq` feeding an edge-triggered interrupt input.
// 3. Latency & Mode Asymmetry:
//    - `irq` is combinational (`(irq_a | irq_b) & ~bubble`): 0-cycle propagation when `bubble == 0`.
//    - Hidden rising edge: if one input rises while the other was already high on the preceding
//      cycle (`(a_event & b_q) | (b_event & a_q)`), `bubble` asserts on the following cycle,
//      driving `irq` low for exactly 1 cycle so the next cycle presents a fresh rising edge (while
//      at least one input remains high).
//    - Simultaneous-rise merging: if `irq_a` and `irq_b` rise on the same cycle from both low
//      (`a_q == 0 && b_q == 0`), `hidden == 0` and no bubble is emitted — both merge into one
//      rising edge on `irq`.
//    - Back-to-back bubbles are suppressed (`bubble <= hidden & ~bubble`), and `bubble` may only
//      assert after a cycle where `irq_a | irq_b` was high (enforced by sim-only `$fatal`).
// 4. Packing & Valid Ranges:
//    - All ports (`irq_a`, `irq_b`, `irq`) are 1-bit active-high signals.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_irq_share (
    input  wire clk,
    input  wire reset,
    input  wire irq_a,
    input  wire irq_b,
    output wire irq
);

  reg a_q, b_q;
  reg bubble;

  wire a_event = irq_a & ~a_q;
  wire b_event = irq_b & ~b_q;
  wire hidden  = (a_event & b_q) | (b_event & a_q);

  always @(posedge clk) begin
    if (reset) begin
      a_q    <= 1'b0;
      b_q    <= 1'b0;
      bubble <= 1'b0;
    end else begin
      a_q    <= irq_a;
      b_q    <= irq_b;
      bubble <= hidden & ~bubble;
    end
  end

  assign irq = (irq_a | irq_b) & ~bubble;

  // synthesis translate_off
  reg line_q;
  always @(posedge clk) begin
    line_q <= reset ? 1'b0 : (irq_a | irq_b);
    if (!reset && bubble && !line_q)
      $fatal(1, "pc9821_irq_share: bubble after a cycle in which the shared line was low");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
