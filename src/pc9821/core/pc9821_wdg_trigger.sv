// Stall-watchdog trigger: when it speaks and in which of its three states.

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
    output reg  [7:0] path,
    output wire       start
);

  localparam [7:0] WDG_PATH_WEDGE  = 8'h57;
  localparam [7:0] WDG_PATH_IDLE   = 8'h53;
  localparam [7:0] WDG_PATH_PERIOD = 8'h50;

  localparam integer STALL_BITS  = ($clog2(WDG_STALL + 1) < 1) ? 1 : $clog2(WDG_STALL + 1);
  localparam integer PERIOD_BITS = ($clog2(WDG_PERIOD + 1) < 1) ? 1 : $clog2(WDG_PERIOD + 1);
  reg [STALL_BITS-1:0]  since_completion;
  reg [PERIOD_BITS-1:0] since_period;

  wire stalled = (since_completion == WDG_STALL);
  wire wedged  = stalled && z_valid && !z_ready;
  wire idle    = stalled && !z_valid;
  wire period  = (since_period == WDG_PERIOD);

  assign start = cpu_run && !hold && (wedged || idle || period);

  always @(posedge clk) begin
    if (reset) begin
      since_completion <= {STALL_BITS{1'b0}};
      since_period     <= {PERIOD_BITS{1'b0}};
      path             <= WDG_PATH_PERIOD;
    end else if (cpu_run && !hold) begin
      if ((z_valid && z_ready) || stalled) since_completion <= {STALL_BITS{1'b0}};
      else since_completion <= since_completion + 1'b1;

      if (period) since_period <= {PERIOD_BITS{1'b0}};
      else since_period <= since_period + 1'b1;

      if (wedged)      path <= WDG_PATH_WEDGE;
      else if (idle)   path <= WDG_PATH_IDLE;
      else if (period) path <= WDG_PATH_PERIOD;
    end
  end

endmodule

`default_nettype wire
