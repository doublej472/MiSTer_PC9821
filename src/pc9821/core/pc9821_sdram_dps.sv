// Scan-clock half of the run-time SDRAM_CLK phase instrument (pc9821_sdram_phase_ctl).
// PLL protocol: Intel Cyclone V Device Handbook, "Dynamic Phase Shift".

`default_nettype none

/* verilator lint_off PROCASSINIT */
module pc9821_sdram_dps #(
    parameter [4:0]   CNTSEL = 5'd1,
    parameter integer MIN_EN = 2,
    parameter integer TIMEOUT = 1023,
    parameter integer FLT_LEAD = 2
) (
    input  wire       clk,
    input  wire       step_req_async,
    input  wire       step_up_async,
    input  wire       phase_done_async,
    output wire       phase_en,
    output wire       updn,
    output wire [4:0] cntsel,
    output wire       step_ack,
    output wire       fault
);
  assign cntsel = CNTSEL;
  reg phase_en_q = 1'b0, updn_q = 1'b0, step_ack_q = 1'b0, fault_q = 1'b0;
  assign phase_en = phase_en_q;
  assign updn = updn_q;
  assign step_ack = step_ack_q;
  assign fault = fault_q;
  localparam integer TW = $clog2(TIMEOUT + 1);
  reg [1:0] req_sync = 2'b00;
  reg [1:0] done_sync = 2'b11;
  reg       req_seen = 1'b0;
  always @(posedge clk) begin
    req_sync <= {req_sync[0], step_req_async};
    done_sync <= {done_sync[0], phase_done_async};
  end
  wire done = done_sync[1];

  localparam [1:0] S_IDLE = 2'd0, S_EN = 2'd1, S_WAIT = 2'd2, S_FLT = 2'd3;
  reg [1:0]    state = S_IDLE;
  reg [TW-1:0] cnt = '0;
  always @(posedge clk) begin
    case (state)
      S_IDLE: if (req_sync[1] != req_seen) begin
        req_seen <= req_sync[1];
        updn_q <= step_up_async;
        phase_en_q <= 1'b1;
        fault_q <= 1'b0;
        cnt <= '0;
        state <= S_EN;
      end
      S_EN: begin
        cnt <= cnt + 1'b1;
        if (cnt >= TW'(MIN_EN - 1) && !done) begin
          phase_en_q <= 1'b0;
          cnt <= '0;
          state <= S_WAIT;
        end else if (cnt == TW'(TIMEOUT)) begin
          phase_en_q <= 1'b0;
          fault_q <= 1'b1;
          cnt <= '0;
          state <= S_FLT;
        end
      end
      S_WAIT: begin
        cnt <= cnt + 1'b1;
        if (done) begin
          step_ack_q <= ~step_ack_q;
          state <= S_IDLE;
        end else if (cnt == TW'(TIMEOUT)) begin
          fault_q <= 1'b1;
          cnt <= '0;
          state <= S_FLT;
        end
      end
      S_FLT: begin
        cnt <= cnt + 1'b1;
        if (cnt == TW'(FLT_LEAD - 1)) begin
          step_ack_q <= ~step_ack_q;
          state <= S_IDLE;
        end
      end
      default: state <= S_IDLE;
    endcase
  end
endmodule
/* verilator lint_on PROCASSINIT */

`default_nettype wire
