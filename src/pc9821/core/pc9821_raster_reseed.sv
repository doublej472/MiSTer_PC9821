// Keeps the raster running through a held reset and a pack load, and re-seeds it on the frame's last dot.

`timescale 1ns / 1ps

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

endmodule
