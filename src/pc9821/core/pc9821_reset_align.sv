// Holds the reset request until the frame's last dot. NP2kai restarts its frame events at a reset (nevent_allreset).

`timescale 1ns / 1ps

module pc9821_reset_align #(
    parameter integer TIMEOUT = 4_000_000
) (
    input  wire clk,
    input  wire req,
    input  wire wrap,
    input  wire active,
    output wire go,
    output wire waiting
);

  /* verilator lint_off PROCASSINIT */
  reg        pend   = 1'b0;
  reg        held   = 1'b0;
  reg        wrap_q = 1'b0;
  reg [$clog2(TIMEOUT+1)-1:0] wait_n = '0;
  /* verilator lint_on PROCASSINIT */

  wire wrap_first = wrap && !wrap_q;
  wire timed_out  = (wait_n == TIMEOUT[$clog2(TIMEOUT+1)-1:0]);
  wire take   = pend && (wrap_first || timed_out || active);
  wire let_go = held && !req && (wrap_first || timed_out);
  assign go = take || held;
  assign waiting = pend;

  always @(posedge clk) begin
    wrap_q <= wrap;
    held   <= take ? req : (held && !let_go);
    pend   <= !take && (pend || (req && !held));
    wait_n <= ((pend && !take) || (held && !req && !let_go)) ? wait_n + 1'd1 : '0;
  end

endmodule
