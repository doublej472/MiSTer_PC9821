// Rising-edge detector generating the 1-cycle GVRAM scanout line tick at the last horizontal dot
// of each raster line.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain with active-high synchronous `reset`.
// 2. Run & Reseed Gating (`cpu_run`, `cpu_run_reseed`):
//    - `line_rst = reset || !cpu_run || cpu_run_reseed` clears edge history and suppresses
//      `scan_line_tick` so raster phase slips on `cpu_run` rise never emit a mid-line tick.
// 3. Raster Position Inputs (`hdot[9:0]`, `htot_m1[9:0]`):
//    - `hdot` is the current horizontal dot counter; `htot_m1` is `HTOTAL - 1`.
// 4. Tick Output (`scan_line_tick`):
//    - Single-cycle active-high pulse on the first cycle `hdot == htot_m1` while not in `line_rst`.
//    - Sim-only `$fatal` asserts `hdot === htot_m1` whenever `scan_line_tick` fires.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_gvram_line_tick (
    input  wire       clk,
    input  wire       reset,
    input  wire       cpu_run,
    input  wire       cpu_run_reseed,
    input  wire [9:0] hdot,
    input  wire [9:0] htot_m1,

    output wire       scan_line_tick
);

  reg  gvram_h_last;
  wire gvram_at_last  = (hdot == htot_m1);
  wire gvram_line_rst = reset || !cpu_run || cpu_run_reseed;

  always @(posedge clk) begin
    if (gvram_line_rst) gvram_h_last <= 1'b0;
    else                gvram_h_last <= gvram_at_last;
  end

  assign scan_line_tick = !gvram_line_rst && gvram_at_last && !gvram_h_last;

  // synthesis translate_off
  always @(posedge clk)
    if (!reset && cpu_run && !cpu_run_reseed && scan_line_tick && (hdot !== htot_m1))
      $fatal(1, "pc9821_gvram_line_tick: scan_line_tick fired at hdot=%0d, expected %0d",
             hdot, htot_m1);
  // synthesis translate_on

endmodule

`default_nettype wire
