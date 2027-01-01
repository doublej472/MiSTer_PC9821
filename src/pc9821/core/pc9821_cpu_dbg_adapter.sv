// CPU debug-tap adapter: sweeps the multiplexed debug register port and decodes event taps.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single clock `clk`, active-low asynchronous reset `reset_n`.
//    - Registered outputs (`eflags = 32'h0000_0002`, `sp = 16'd0`, `pf_code = 3'd0`,
//      `pf_addr = 32'd0`) and `slot` clear asynchronously on `!reset_n`.
//    - Combinational outputs (`issue`, `issue_eip`, `page_fault`, `ud_gate`) are NOT gated
//      by `reset_n`.
// 2. Handshake Type:
//    - Register read (`hw_dbg_sel` -> `hw_dbg_data`): requires a 0-cycle combinational CPU
//      debug-port contract (`hw_dbg_data` must reflect `hw_dbg_sel` in the same `clk` cycle
//      before the capturing `posedge clk`).
//    - Event/issue taps (`hw_dbg_issue_*`, `hw_dbg_event_*`, `hw_dbg_exc_*`): unbuffered
//      combinational pulse/data inputs decoded with 0-cycle latency.
// 3. Latency / Mode Asymmetry:
//    - Combinational taps (`issue`, `issue_eip`, `page_fault`, `ud_gate`): 0-cycle latency.
//    - Registered shadows (`eflags`, `sp`, `pf_code`, `pf_addr`): 1-cycle capture from a
//      4-slot round-robin sweep (`SEL_EFLAGS`, `SEL_PF_SP`, `SEL_EFLAGS`, `SEL_CR2`), giving
//      at most 2 `clk` staleness for `eflags` and at most 4 `clk` staleness for `sp`,
//      `pf_code`, and `pf_addr`.
// 4. Packing / Valid Ranges:
//    - `hw_dbg_sel` drives only `5'h09` (`SEL_EFLAGS`), `5'h19` (`SEL_PF_SP`), and
//      `5'h0F` (`SEL_CR2`).
//    - `SEL_PF_SP` expects `hw_dbg_data[18:0] = {pf_code[2:0], sp[15:0]}` (bits `[31:19]`
//      ignored).
//    - `page_fault` asserts on exception vector `8'd14`; `ud_gate` asserts on exception or
//      event vector `8'd6`.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_cpu_dbg_adapter (
    input wire        clk,
    input wire        reset_n,

    output wire  [4:0] hw_dbg_sel,
    input wire [31:0] hw_dbg_data,
    input wire        hw_dbg_issue_valid,
    input wire [31:0] hw_dbg_issue_eip,
    input wire        hw_dbg_event_valid,
    input wire  [7:0] hw_dbg_event_vector,
    input wire        hw_dbg_exc_valid,
    input wire  [7:0] hw_dbg_exc_vector,

    output wire        issue,
    output wire [31:0] issue_eip,
    output wire        page_fault,
    output wire        ud_gate,      // a vector-6 exception or INT 6
    output reg  [31:0] eflags,
    output reg  [15:0] sp,
    output reg   [2:0] pf_code,
    output reg  [31:0] pf_addr
);

  localparam [4:0] SEL_EFLAGS = 5'h09;
  localparam [4:0] SEL_PF_SP  = 5'h19;
  localparam [4:0] SEL_CR2    = 5'h0F;

  reg [1:0] slot;
  assign hw_dbg_sel = slot[0] ? (slot[1] ? SEL_CR2 : SEL_PF_SP) : SEL_EFLAGS;

  always @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      slot    <= 2'd0;
      eflags  <= 32'h0000_0002;
      sp      <= 16'd0;
      pf_code <= 3'd0;
      pf_addr <= 32'd0;
    end else begin
      slot <= slot + 2'd1;
      case (hw_dbg_sel)
        SEL_EFLAGS: eflags        <= hw_dbg_data;
        SEL_PF_SP:  {pf_code, sp} <= hw_dbg_data[18:0];
        SEL_CR2:    pf_addr       <= hw_dbg_data;
        default:    ;
      endcase
    end
  end

  assign issue      = hw_dbg_issue_valid;
  assign issue_eip  = hw_dbg_issue_eip;
  assign page_fault = hw_dbg_exc_valid && (hw_dbg_exc_vector == 8'd14);
  assign ud_gate    = (hw_dbg_exc_valid && (hw_dbg_exc_vector == 8'd6)) ||
                      (hw_dbg_event_valid && (hw_dbg_event_vector == 8'd6));

endmodule

`default_nettype wire
