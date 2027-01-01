// Registered native-bus responder for absent memory regions.
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-high synchronous reset.
// 2. Handshake: registered valid/ready request (cpu_valid, cpu_write, cpu_line_read ->
//    1-cycle cpu_ready pulse) with separate cpu_resp_valid pulse(s) and constant
//    cpu_dout = 32'hFFFF_FFFF. No combinational response.
// 3. Latency & mode asymmetry:
//    - 2-cycle accept latency: S_IDLE samples cpu_valid, S_ACCEPT pulses cpu_ready=1.
//    - Write (cpu_write=1): S_IDLE -> S_ACCEPT (cpu_ready) -> S_HOLD -> S_IDLE;
//      no cpu_resp_valid.
//    - Single read (cpu_write=0, cpu_line_read=0): S_IDLE -> S_ACCEPT (cpu_ready) ->
//      S_RESPONSE (1-beat cpu_resp_valid) -> S_HOLD -> S_IDLE.
//    - Line read (cpu_write=0, cpu_line_read=1): S_IDLE -> S_ACCEPT (cpu_ready) ->
//      S_RESPONSE -> 4x S_LINE (4-beat cpu_resp_valid) -> S_HOLD -> S_IDLE.
//    - S_HOLD bubble (R6): S_HOLD is an unconditional 1-cycle bubble, so back-to-back
//      requests with cpu_valid held continuously high across accesses are supported
//      without level-bubble edge detection. Once S_IDLE accepts a request, all
//      operands are registered and the responder drains cleanly even if cpu_valid
//      drops (e.g. during CPU-only soft reset).
// 4. Packing & valid ranges: cpu_write and cpu_line_read are mutually exclusive while
//    cpu_valid=1 (asserted); cpu_dout is always 32'hFFFF_FFFF.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_open_bus (
    input wire clk,
    input wire reset,
    input wire cpu_valid,
    input wire cpu_write,
    input wire cpu_line_read,
    output wire [31:0] cpu_dout,
    output reg cpu_ready,
    output reg cpu_resp_valid
);

  assign cpu_dout = 32'hFFFF_FFFF;
  localparam [2:0] S_IDLE = 3'd0, S_ACCEPT = 3'd1,
                   S_RESPONSE = 3'd2, S_LINE = 3'd3, S_HOLD = 3'd4;
  reg [2:0] state;
  reg [1:0] line_beat;
  reg request_write, request_line;

  always @(posedge clk) begin
    if (reset) begin
      state <= S_IDLE;
      line_beat <= 2'd0;
      request_write <= 1'b0;
      request_line <= 1'b0;
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
    end else begin
      cpu_ready <= 1'b0;
      cpu_resp_valid <= 1'b0;
      case (state)
        S_IDLE: if (cpu_valid) begin
          request_write <= cpu_write;
          request_line <= cpu_line_read;
          state <= S_ACCEPT;
        end
        S_ACCEPT: begin
          cpu_ready <= 1'b1;
          state <= request_write ? S_HOLD : S_RESPONSE;
        end
        S_RESPONSE: begin
          if (request_line) begin
            line_beat <= 2'd0;
            state <= S_LINE;
          end else begin
            cpu_resp_valid <= 1'b1;
            state <= S_HOLD;
          end
        end
        S_LINE: begin
          cpu_resp_valid <= 1'b1;
          line_beat <= line_beat + 2'd1;
          if (line_beat == 2'd3) state <= S_HOLD;
        end
        S_HOLD: state <= S_IDLE;
        default: state <= S_IDLE;
      endcase
    end
  end

  // synthesis translate_off
  reg sim_hold_q;
  always @(posedge clk) begin
    if (reset) begin
      sim_hold_q <= 1'b0;
    end else begin
      if (cpu_valid && cpu_write && cpu_line_read)
        $fatal(1, "pc9821_open_bus: a line read presented as a write");
      if ((state == S_HOLD) && sim_hold_q)
        $fatal(1, "pc9821_open_bus: S_HOLD lasted more than one cycle (R6)");
      sim_hold_q <= (state == S_HOLD);
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
