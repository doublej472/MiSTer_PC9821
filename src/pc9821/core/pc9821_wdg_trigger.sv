// Stall-watchdog trigger: classifies wedged, idle, and periodic heartbeat trigger events.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - `reset` clears `since_completion` and `since_period` to 0 and resets held `path_q` to
//      ASCII `'P'` (`8'h50`).
// 2. Handshake Type:
//    - Run/hold gates (`cpu_run`, `hold`): level enables; timers advance and triggers assert
//      only when `!reset && cpu_run && !hold`. While `hold` is high, timers freeze and `path`
//      holds the last latched reason byte.
//    - Bus observation (`z_valid`, `z_ready`): valid/ready handshake levels; `z_valid && z_ready`
//      counts as a completion and resets `since_completion`.
//    - Trigger output (`start`, `path`): `start` is a combinational active-high trigger signal
//      (1-cycle pulse per expiry when the consumer immediately asserts `hold`, or may re-fire on
//      subsequent expiries if `hold` stays low); `path` holds the ASCII reason byte.
// 3. Latency / Mode Asymmetry:
//    - `start` is combinational on `reset`, `cpu_run`, `hold`, `z_valid`, `z_ready`, and
//      registered timer expiry (`stalled`/`period`).
//    - Coincident priority: a completion (`z_valid && z_ready`) on `since_completion == WDG_STALL`
//      suppresses `wedged`/`idle` and resets `since_completion`; otherwise `wedged > idle > period`
//      (`stalled && z_valid && !z_ready` beats `stalled && !z_valid`, which beats `period`).
//    - `path` reflects the winning reason combinationally during the `start` cycle, latches
//      into `path_q` on that `posedge clk`, and stays held until the next trigger fires.
// 4. Packing / Valid Ranges:
//    - Parameters `WDG_STALL` and `WDG_PERIOD` are 32-bit unsigned counts in raw `clk` cycles
//      (counted only while `cpu_run && !hold`, not scaled by `SYS_CLOCK_HZ`) and must each be in
//      `1..32'hFFFF_FFFF` (`> 0`, elaboration-guarded).
//    - `path` ASCII encodings: `8'h57` (`'W'` wedged), `8'h53` (`'S'` idle), `8'h50` (`'P'`
//      periodic heartbeat).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_wdg_trigger #(
    parameter [31:0] WDG_STALL  = 32'd10_000_000,
    parameter [31:0] WDG_PERIOD = 32'd100_000_000
) (
    input  wire       clk,
    input  wire       reset,
    input  wire       cpu_run,
    input  wire       hold,
    input  wire       z_valid,
    input  wire       z_ready,
    output wire [7:0] path,
    output wire       start
);

  generate if (WDG_STALL == 32'd0) begin : g_bad_wdg_stall
    pc9821_wdg_trigger_requires_wdg_stall_gt_0 bad_wdg_stall ();
  end endgenerate
  generate if (WDG_PERIOD == 32'd0) begin : g_bad_wdg_period
    pc9821_wdg_trigger_requires_wdg_period_gt_0 bad_wdg_period ();
  end endgenerate

  localparam [7:0] WDG_PATH_WEDGE  = 8'h57;
  localparam [7:0] WDG_PATH_IDLE   = 8'h53;
  localparam [7:0] WDG_PATH_PERIOD = 8'h50;

  localparam [32:0]  STALL_PLUS1  = {1'b0, WDG_STALL}  + 33'd1;
  localparam [32:0]  PERIOD_PLUS1 = {1'b0, WDG_PERIOD} + 33'd1;
  localparam integer STALL_BITS   = ($clog2(STALL_PLUS1)  < 1) ? 1 : $clog2(STALL_PLUS1);
  localparam integer PERIOD_BITS  = ($clog2(PERIOD_PLUS1) < 1) ? 1 : $clog2(PERIOD_PLUS1);
  reg [STALL_BITS-1:0]  since_completion;
  reg [PERIOD_BITS-1:0] since_period;
  reg [7:0]             path_q;

  wire stalled = (since_completion == WDG_STALL[STALL_BITS-1:0]);
  wire wedged  = stalled && z_valid && !z_ready;
  wire idle    = stalled && !z_valid;
  wire period  = (since_period == WDG_PERIOD[PERIOD_BITS-1:0]);

  assign start = !reset && cpu_run && !hold && (wedged || idle || period);
  wire [7:0] path_now = wedged ? WDG_PATH_WEDGE :
                        idle   ? WDG_PATH_IDLE  : WDG_PATH_PERIOD;
  assign path = start ? path_now : path_q;

  always @(posedge clk) begin
    if (reset) begin
      since_completion <= {STALL_BITS{1'b0}};
      since_period     <= {PERIOD_BITS{1'b0}};
      path_q           <= WDG_PATH_PERIOD;
    end else if (cpu_run && !hold) begin
      if ((z_valid && z_ready) || stalled) since_completion <= {STALL_BITS{1'b0}};
      else since_completion <= since_completion + 1'b1;

      if (period) since_period <= {PERIOD_BITS{1'b0}};
      else since_period <= since_period + 1'b1;

      if (wedged || idle || period) path_q <= path_now;
    end
  end

endmodule

`default_nettype wire
