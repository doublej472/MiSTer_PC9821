// Scan-clock dynamic phase-shift driver. Protocol: Cyclone V Device Handbook, "Dynamic Phase Shift".
//
// Port contract:
// - Clock / reset: single scan-clock `clk` domain; no reset port. All internal registers
//   power up idle (`phase_en_q=0`, `updn_q=0`, `step_ack_q=0`, `fault_q=0`,
//   `req_sync=2'b00`, `done_sync=2'b11`, `req_seen=0`, `state=S_IDLE`, `cnt=0`).
// - Handshake:
//   - Controller side: single-in-flight toggle CDC handshake (`step_req_async` 2-FF
//     synchronized against `req_seen`; registered `step_ack` toggles on completion or
//     fault). `step_up_async` is unsynchronized and sampled directly on accept in
//     `S_IDLE`, so the requester MUST hold `step_up_async` stable from before toggling
//     `step_req_async` until `step_ack` toggles (both single-in-flight and stability
//     preconditions are checked by sim-only `$fatal`).
//   - PLL side: `phase_done_async` is idle-high (active-low busy, 2-FF synchronized);
//     registered `phase_en`, `updn`, and constant `cntsel` drive the PLL DPS interface.
// - Latency / mode asymmetry: on request accept (`S_IDLE`), `fault` clears immediately
//   (`fault_q <= 1'b0`), `updn` latches `step_up_async`, and `phase_en` asserts for at
//   least `MIN_EN` scan clocks until `!done`, then deasserts in `S_WAIT` until `done`
//   returns high and `step_ack` toggles. If `S_EN` or `S_WAIT` reaches `TIMEOUT` cycles,
//   `fault` asserts and `S_FLT` holds `fault` high for `FLT_LEAD` scan clocks before
//   toggling `step_ack` (CDC lead guarantee so the controller's synchronizer sees `fault=1`
//   before the `step_ack` toggle arrives).
// - Packing / valid ranges: `CNTSEL[4:0]` selects the PLL output counter; `TIMEOUT` >= 1,
//   `1 <= MIN_EN <= TIMEOUT + 1`, and `1 <= FLT_LEAD <= TIMEOUT + 1` (all elaboration-guarded).

`timescale 1ns / 1ps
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
  generate
    if (TIMEOUT < 1) begin : g_bad_timeout
      pc9821_sdram_dps_requires_timeout_ge_1 bad_timeout ();
    end
    if (MIN_EN < 1 || (MIN_EN - 1) > TIMEOUT) begin : g_bad_min_en
      pc9821_sdram_dps_requires_valid_min_en bad_min_en ();
    end
    if (FLT_LEAD < 1 || (FLT_LEAD - 1) > TIMEOUT) begin : g_bad_flt_lead
      pc9821_sdram_dps_requires_valid_flt_lead bad_flt_lead ();
    end
  endgenerate

  assign cntsel = CNTSEL;
  reg phase_en_q = 1'b0, updn_q = 1'b0, step_ack_q = 1'b0, fault_q = 1'b0;
  assign phase_en = phase_en_q;
  assign updn = updn_q;
  assign step_ack = step_ack_q;
  assign fault = fault_q;
  localparam integer TIMEOUT_SAFE = (TIMEOUT >= 1) ? TIMEOUT : 1;
  localparam integer TW = $clog2(TIMEOUT_SAFE + 1);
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

  // synthesis translate_off
  always @(posedge clk) begin
    if ((state != S_IDLE) && (req_sync[1] != req_seen))
      $fatal(1, "pc9821_sdram_dps: new step_req_async arrived while busy (state=%0d)", state);
    if ((state != S_IDLE) && (step_up_async !== updn_q))
      $fatal(1, "pc9821_sdram_dps: step_up_async changed (%0b -> %0b) while step in flight", updn_q, step_up_async);
  end
  // synthesis translate_on
endmodule
/* verilator lint_on PROCASSINIT */

`default_nettype wire
