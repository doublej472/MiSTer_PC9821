// Trace trigger generator: fires at the end of a drawing burst or on a rate-limited page flip.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - `reset` clears quiet timers (`burst_quiet`, `flip_quiet`), `burst_active`, and stored
//      page bits (`disp_prev`, `acc_prev`) to 0.
// 2. Handshake Type:
//    - Store activity (`grcg_store`, `pw_owned`): active-high cycle indicators; either high
//      resets `burst_quiet` and arms `burst_active` (R3: a store in a burst's final cycle
//      starts the next burst).
//    - Page bits (`display_page`, `access_page`): level inputs; any change relative to the
//      previous `clk` edge raises `flip_evt`.
//    - Output (`trig`): 1-cycle trigger pulse (`burst_end | flip_trig`), no backpressure.
// 3. Latency / Mode Asymmetry:
//    - `burst_end` is purely registered (`burst_active && (burst_quiet >= QUIET)`), firing
//      after `QUIET` quiet `clk` cycles following the last store and self-clearing next cycle.
//    - `flip_trig` is combinational on `display_page`/`access_page` (`flip_evt && rate_ok`),
//      asserting in the same cycle a page bit changes once `flip_quiet >= QUIET`.
//    - Rate-limit drop: page flips while `flip_quiet < QUIET` (including during the first
//      `QUIET` cycles after `reset` or after a prior `flip_trig`) are silently dropped and do
//      not reset `flip_quiet`.
// 4. Packing / Valid Ranges:
//    - Parameter `QUIET` is measured in raw `clk` cycles (not scaled by `SYS_CLOCK_HZ`) and
//      must be `> 0` (elaboration-guarded).
`timescale 1ns / 1ps
`default_nettype none

module pc9821_trace_trig #(
    parameter [31:0] QUIET = 32'd50_000_000
) (
    input  wire clk,
    input  wire reset,
    input  wire grcg_store,
    input  wire pw_owned,
    input  wire display_page,
    input  wire access_page,
    output wire trig
);

  generate if (QUIET == 32'd0) begin : g_bad_quiet
    pc9821_trace_trig_requires_quiet_gt_0 bad_quiet ();
  end endgenerate

  reg [31:0] burst_quiet;
  reg [31:0] flip_quiet;
  reg        burst_active;
  reg        disp_prev, acc_prev;
  wire       burst_end = burst_active && (burst_quiet >= QUIET);
  wire       store_evt = grcg_store || pw_owned;
  wire       flip_evt  = (display_page != disp_prev) || (access_page != acc_prev);
  wire       rate_ok   = (flip_quiet >= QUIET);
  always @(posedge clk) begin
    if (reset) begin
      burst_quiet  <= 32'd0;
      flip_quiet   <= 32'd0;
      burst_active <= 1'b0;
      disp_prev    <= 1'b0;
      acc_prev     <= 1'b0;
    end else begin
      disp_prev <= display_page;
      acc_prev  <= access_page;
      // R3: a store in a burst's last cycle starts the next one.
      burst_active <= store_evt || (burst_active && !burst_end);
      if (store_evt) burst_quiet <= 32'd0;
      else if (burst_quiet != QUIET) burst_quiet <= burst_quiet + 32'd1;
      if (flip_evt && rate_ok) flip_quiet <= 32'd0;
      else if (flip_quiet != QUIET) flip_quiet <= flip_quiet + 32'd1;
    end
  end
  wire flip_trig = flip_evt && rate_ok;
  assign trig = burst_end | flip_trig;

endmodule

`default_nettype wire
