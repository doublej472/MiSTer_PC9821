// Keeps the raster running through a held reset and a pack load, and re-seeds it on the frame's last dot.
//
// Port contract:
// - Clock / reset: single `clk` domain; active-high synchronous `reset` and mandatory
//   external 1-cycle-delayed copy `rst_q` (`rst_q === $past(reset)` on every cycle after
//   power-up, enforced by a simulation `$fatal` check). All internal registers are
//   power-up-only (initialized to 0) so the raster keeps running across held resets.
// - Handshake: active-high level inputs `reset`, `rst_q`, and `cpu_run_ld` (run-enable
//   request, independent of `reset`), plus rising-edge-detected `frame_end`
//   (`frame_end && !fe_q`); registered `cpu_run`, combinational-OR `cpu_run_crtc`, and
//   combinational reseed pulses `reseed_cnt` and `reseed_dot`.
// - Latency / mode asymmetry:
//   - `cpu_run` (`run_r`): sets on the first `frame_end` rising edge while `cpu_run_ld == 1`
//     (1-cycle registered) and clears on the next `clk` edge when `cpu_run_ld == 0`.
//   - `cpu_run_crtc` (`run_r || crtc_hold`): rises with `cpu_run` and stays held high after
//     `cpu_run` falls until the next `frame_end` rising edge so the current frame finishes.
//   - `reseed_dot`: 1-cycle combinational pulse on `reset` rising (`ent = reset && !rst_q`),
//     `cpu_run_crtc` falling (`crtc_fall`), or `reset` falling (`rel = rst_q && !reset`).
//   - `reseed_cnt`: fires on all `reseed_dot` events plus `rel_d` (2-cycle pulse across
//     reset release) and `run_r && !run_d` (1-cycle pulse on `cpu_run` rising).
// - Packing / valid ranges: all ports 1-bit active-high; caller precondition
//   `rst_q === $past(reset)` for every cycle after cycle 0.

`timescale 1ns / 1ps

`default_nettype none

module pc9821_raster_reseed (
    input  wire clk,
    input  wire reset,
    input  wire rst_q,
    input  wire cpu_run_ld,
    input  wire frame_end,
    output wire cpu_run,
    output wire cpu_run_crtc,
    output wire reseed_cnt,
    output wire reseed_dot
);

  /* verilator lint_off PROCASSINIT */
  reg run_r   = 1'b0;
  reg run_d   = 1'b0;
  reg fe_q    = 1'b0;
  reg rel_d   = 1'b0;
  reg crtc_hold = 1'b0;
  reg crtc_run_d = 1'b0;
  /* verilator lint_on PROCASSINIT */

  wire fe_first = frame_end && !fe_q;
  wire rel      = rst_q && !reset;
  wire ent      = reset && !rst_q;

  always @(posedge clk) begin
    fe_q  <= frame_end;
    run_r <= cpu_run_ld && (run_r || fe_first);
    run_d <= run_r;
    rel_d <= rel;
    crtc_hold  <= run_r || (crtc_hold && !fe_first);
    crtc_run_d <= cpu_run_crtc;
  end

  assign cpu_run_crtc = run_r || crtc_hold;
  wire   crtc_fall    = crtc_run_d && !cpu_run_crtc;

  assign cpu_run    = run_r;
  assign reseed_cnt = ent || crtc_fall || rel || rel_d || (run_r && !run_d);
  assign reseed_dot = ent || crtc_fall || rel;

  // synthesis translate_off
  /* verilator lint_off PROCASSINIT */
  reg seen_q       = 1'b0;
  reg reset_prev_q = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (seen_q && (rst_q !== reset_prev_q))
      $fatal(1, "pc9821_raster_reseed: rst_q (%b) != 1-cycle delayed reset (%b)",
             rst_q, reset_prev_q);
    seen_q       <= 1'b1;
    reset_prev_q <= reset;
  end
  // synthesis translate_on

endmodule

`default_nettype wire
