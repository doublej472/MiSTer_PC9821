// Puts the -86's two interrupts, OPNA timer and PCM buffer, on one 8259 input (INT5, IRQ12). Each event is its own
// request (NP2kai sound/opntimer.c fmport_a/fmport_b, sound/pcm86c.c pcm86_cb). On the Xe10, Riql then Metajo SP run
// so (docs/probes/KIT2-XE10-RUNLOG.TXT steps 06-07).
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
