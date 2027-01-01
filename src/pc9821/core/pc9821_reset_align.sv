// Holds a reset request until the frame's last dot. NP2kai restarts its frame events at a reset (nevent_allreset).
//
// Port contract:
// - Clock / reset: single `clk` domain; no reset port. All internal state powers up
//   to 0 (`pend=0`, `held=0`, `wrap_q=0`, `wait_n=0`).
// - Handshake: level `req` input, rising-edge-detected `wrap` (`wrap && !wrap_q`), and
//   level `active` bypass; combinational `go` output (`take || held`) and registered
//   `waiting` output (`pend`).
// - Latency / mode asymmetry: asserting `req` while `!held` sets `pend` on the next
//   `clk` edge (1-cycle). While `pend` is high, `go` asserts combinationally on the
//   first cycle with a `wrap` rising edge, `wait_n == TIMEOUT`, or `active == 1`
//   (bypassing frame alignment when reset is already active). If `req` is still high
//   on that `take` cycle, `held` latches and keeps `go` high until `!req` AND a
//   subsequent `wrap` rising edge or `TIMEOUT` (extra-frame held release). `waiting`
//   reflects `pend` only and is 0 during `held`.
// - Packing / valid ranges: all ports 1-bit active-high; `TIMEOUT` >= 1
//   (elaboration-guarded; fallback deadline in `clk` cycles).

`timescale 1ns / 1ps

`default_nettype none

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

  generate
    if (TIMEOUT < 1) begin : g_bad_timeout
      pc9821_reset_align_requires_timeout_ge_1 bad_timeout ();
    end
  endgenerate

  localparam integer TIMEOUT_SAFE = (TIMEOUT >= 1) ? TIMEOUT : 1;
  localparam integer WAIT_W       = $clog2(TIMEOUT_SAFE + 1);

  /* verilator lint_off PROCASSINIT */
  reg              pend   = 1'b0;
  reg              held   = 1'b0;
  reg              wrap_q = 1'b0;
  reg [WAIT_W-1:0] wait_n = '0;
  /* verilator lint_on PROCASSINIT */

  wire wrap_first = wrap && !wrap_q;
  wire timed_out  = (wait_n == WAIT_W'(TIMEOUT_SAFE));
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

`default_nettype wire
