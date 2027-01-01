// OSD toast notification arbiter for the MiSTer HPS `info_req`/`info` bus.
//
// Port-group contract:
// 1. Clock / reset:
//    - Single clock `clk`; synchronous active-high `reset` clears `info_req`, `info`, and the
//      1-deep pending slot to `0`.
// 2. Handshake:
//    - Inputs `input_info_req` (with 5-bit `input_info_code`) and `mt32_info_req` (with 4-bit
//      `mt32_info`) are 1-cycle request pulses.
//    - Output `info_req` pulses high for 1 cycle on acceptance (`hps_io` captures `info` on the
//      rising edge of `info_req`: `sys/hps_io.sv:324`), then clears to `0` on the next cycle.
//    - Priority & R7 deferral: `input_info_req` takes priority over `mt32_info_req` on a
//      coincident cycle. A request arriving while busy (`info_req == 1` clearing cycle, or
//      coincident with emitting a previously deferred request) is latched into a 1-deep
//      priority-encoded pending slot (`pend_r`/`pend_info_r`, R4/R7) and emitted on the next
//      idle cycle (`info_req == 0`).
// 3. Latency & mode asymmetry:
//    - 1-cycle registered latency when idle (`info_req == 0` and no pending toast); 2-cycle
//      latency when deferred across the mandatory 1-cycle low gap.
//    - Mandatory 1-cycle low gap after every `info_req = 1` pulse so consecutive accepted toasts
//      always produce a rising edge on `info_req`.
// 4. Packing & valid ranges:
//    - `input_info_code[4:0]` must lie in `TOAST_INPUT_MIN..TOAST_INPUT_MAX` (`5'd13..5'd18`,
//      `pc9821_osd_pkg`) when `input_info_req` is asserted outside `reset`, zero-extended to `info[7:0]`.
//    - `mt32_info[3:0]` must lie in `TOAST_MT32_MIN..TOAST_MT32_MAX` (`4'd1..4'd12`,
//      `pc9821_osd_pkg`) when `mt32_info_req` is asserted outside `reset`, zero-extended to `info[7:0]`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_info_arb (
    input  wire       clk,
    input  wire       reset,
    input  wire       input_info_req,
    input  wire [4:0] input_info_code,
    input  wire       mt32_info_req,
    input  wire [3:0] mt32_info,
    output wire       info_req,
    output wire [7:0] info
);

  import pc9821_osd_pkg::*;

  wire       req_any  = input_info_req || mt32_info_req;
  wire [7:0] req_code = input_info_req ? {3'd0, input_info_code} : {4'd0, mt32_info};

  reg       info_req_r;
  reg [7:0] info_r;
  reg       pend_r;
  reg [7:0] pend_info_r;

  wire emit_pend = !info_req_r && pend_r;
  wire emit_live = !info_req_r && !pend_r && req_any;
  wire emit_any  = emit_pend || emit_live;
  // R7: defer any request arriving during the clearing cycle or while an older pending toast emits.
  wire defer_req = req_any && !emit_live;

  always @(posedge clk) begin
    if (reset) begin
      info_req_r  <= 1'b0;
      info_r      <= 8'd0;
      pend_r      <= 1'b0;
      pend_info_r <= 8'd0;
    end else begin
      info_req_r <= emit_any;
      if (emit_pend)      info_r <= pend_info_r;
      else if (emit_live) info_r <= req_code;

      // R2/R4: deferring a fresh request wins over clearing pend_r on the same cycle.
      pend_r <= (pend_r && !emit_pend) || defer_req;
      if (defer_req) pend_info_r <= req_code;
    end
  end

  assign info_req = info_req_r;
  assign info     = info_r;

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset) begin
      if (input_info_req && mt32_info_req)
        $display("pc9821_info_arb: input_info_req (%0d) superseded coincident mt32_info_req (%0d)",
                 input_info_code, mt32_info);
      if (input_info_req && (input_info_code < TOAST_INPUT_MIN || input_info_code > TOAST_INPUT_MAX))
        $fatal(1, "pc9821_info_arb: input_info_code %0d outside %0d..%0d",
               input_info_code, TOAST_INPUT_MIN, TOAST_INPUT_MAX);
      if (mt32_info_req && (mt32_info < TOAST_MT32_MIN || mt32_info > TOAST_MT32_MAX))
        $fatal(1, "pc9821_info_arb: mt32_info %0d outside %0d..%0d",
               mt32_info, TOAST_MT32_MIN, TOAST_MT32_MAX);
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
