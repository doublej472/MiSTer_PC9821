`default_nettype none

module pc9821_cpu_reset_gate #(
    parameter [3:0] HOLD_CYCLES = 4'hF
) (
    input  wire clk,
    input  wire reset,
    input  wire cpu_run,
    input  wire hps_apply_reset,
    input  wire cpu_reset_req,
    input  wire mem_busy,
    output wire cpu_reset_n
);

  reg sdram_ready;
  always @(posedge clk) begin
    if (reset) sdram_ready <= 1'b0;
    else if (!mem_busy) sdram_ready <= 1'b1;
  end

  reg [3:0] hold;
  always @(posedge clk) begin
    if (reset || hps_apply_reset || !cpu_run || !sdram_ready) hold <= HOLD_CYCLES;
    else if (cpu_reset_req) hold <= HOLD_CYCLES;
    else if (hold != 4'd0) hold <= hold - 4'd1;
  end

  wire release_ok = !reset && cpu_run && !hps_apply_reset && (hold == 4'd0) && sdram_ready;
  /* verilator lint_off SYNCASYNCNET */
  reg [1:0] release_sync;
  always @(posedge clk or negedge release_ok) begin
    if (!release_ok) release_sync <= 2'b00;
    else          release_sync <= {release_sync[0], 1'b1};
  end
  assign cpu_reset_n = release_sync[1];
/* verilator lint_on SYNCASYNCNET */

endmodule

`default_nettype wire
