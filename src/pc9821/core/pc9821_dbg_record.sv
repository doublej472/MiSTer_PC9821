
// Sequential debug-report serializer (watchdog -> perf -> gfx byte stream).
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk_sys` (note `clk_sys` port name), active-high
//      synchronous `reset`. Clears all active flags and byte indices to 0.
// 2. Handshake Type:
//    - Start (`wdg_start`): sampled on `posedge clk_sys` only when idle (`!report_active`);
//      ignored (busy-dropped) while `report_active` is high.
//    - Formatter lookups (`wdg_idx`->`wdg_char`, `prf_idx`->`prf_char`, `gfx_idx`->`gfx_char`):
//      0-cycle combinational lookup; each `*_char` must reflect `*_idx` in the same cycle.
//    - Trigger-path override (`wdg_path`): sampled live (combinationally) at watchdog byte 349
//      (`wdg_active && wdg_idx == 9'd349`); producer must hold `wdg_path` stable from
//      `wdg_start` until byte 349 is accepted (e.g. while `report_active` is high).
//    - Output stream (`dbg_we`, `dbg_byte`, `dbg_uart_accept`): valid/accept handshake.
//      `dbg_we` (equal to `report_active`) and `dbg_byte` hold steady until `dbg_uart_accept`
//      is sampled high on `posedge clk_sys`.
// 3. Latency / Mode Asymmetry:
//    - 1 `clk_sys` from `wdg_start` sampled while idle to first byte presented (`wdg_idx = 0`).
//    - 0-cycle combinational mux from `*_char`/`wdg_path` to `dbg_byte`; advances 1 byte per
//      accepted cycle sequentially with no inter-record bubble:
//      `wdg` (351 bytes, `0..350`) -> `prf` (256 bytes, `0..255`) -> `gfx` (100 bytes, `0..99`)
//      for 707 bytes total.
// 4. Packing / Valid Ranges:
//    - `wdg_idx` is 9-bit (`0..350`, matching 9-bit `WDG_TRIG_IDX = 9'd349` and
//      `WDG_MSG_LAST = 9'd350`; byte 349 substitutes live `wdg_path` over `wdg_char`).
//    - `prf_idx` is 9-bit (`0..255`), `gfx_idx` is 7-bit (`0..99`).
//    - `dbg_byte` drives `8'd0` when `!report_active`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_dbg_record (
    input  wire       clk_sys,
    input  wire       reset,
    input  wire       dbg_uart_accept,
    input  wire       wdg_start,
    input  wire [7:0] wdg_path,
    input  wire [7:0] wdg_char,
    input  wire [7:0] prf_char,
    input  wire [7:0] gfx_char,
    output reg  [7:0] dbg_byte,
    output reg        dbg_we,
    output reg  [pc9821_dbg_pkg::WDG_IW-1:0] wdg_idx,
    output reg  [pc9821_dbg_pkg::PRF_IW-1:0] prf_idx,
    output reg  [pc9821_dbg_pkg::GFX_IW-1:0] gfx_idx,
    output wire       report_active
);

  import pc9821_dbg_pkg::*;

  reg        wdg_active;
  reg        prf_active;
  reg        gfx_active;

  assign report_active = wdg_active || prf_active || gfx_active;

  always @(*) begin
    if (wdg_active) begin
      dbg_byte = (wdg_idx == WDG_TRIG_IDX) ? wdg_path : wdg_char;
      dbg_we   = 1'b1;
    end else if (prf_active) begin
      dbg_byte = prf_char;
      dbg_we   = 1'b1;
    end else if (gfx_active) begin
      dbg_byte = gfx_char;
      dbg_we   = 1'b1;
    end else begin
      dbg_byte = 8'd0;
      dbg_we   = 1'b0;
    end
  end

  always @(posedge clk_sys) begin
    if (reset) begin
      wdg_active <= 1'b0; wdg_idx <= 9'd0;
      prf_active <= 1'b0; prf_idx <= 9'd0;
      gfx_active <= 1'b0; gfx_idx <= 7'd0;
    end else begin
      if (wdg_active) begin
        if (dbg_uart_accept) begin
          if (wdg_idx == WDG_MSG_LAST) begin
            wdg_active <= 1'b0;
            prf_active <= 1'b1;
            prf_idx <= 9'd0;
          end else begin
            wdg_idx <= wdg_idx + 9'd1;
          end
        end
      end else if (prf_active) begin
        if (dbg_uart_accept) begin
          if (prf_idx == PRF_MSG_LAST) begin
            prf_active <= 1'b0;
            gfx_active <= 1'b1;
            gfx_idx <= 7'd0;
          end else begin
            prf_idx <= prf_idx + 9'd1;
          end
        end
      end else if (gfx_active) begin
        if (dbg_uart_accept) begin
          if (gfx_idx == GFX_MSG_LAST) gfx_active <= 1'b0;
          else gfx_idx <= gfx_idx + 7'd1;
        end
      end else if (wdg_start) begin
        wdg_active <= 1'b1;
        wdg_idx <= 9'd0;
      end
    end
  end

  // synthesis translate_off
  always @(posedge clk_sys) begin
    if (!reset) begin
      if (wdg_idx >= WDG_MSG_LEN)
        $fatal(1, "pc9821_dbg_record: wdg_idx=%0d out of range (< %0d)", wdg_idx, WDG_MSG_LEN);
      if (prf_idx >= PRF_MSG_LEN)
        $fatal(1, "pc9821_dbg_record: prf_idx=%0d out of range (< %0d)", prf_idx, PRF_MSG_LEN);
      if (gfx_idx >= GFX_MSG_LEN)
        $fatal(1, "pc9821_dbg_record: gfx_idx=%0d out of range (< %0d)", gfx_idx, GFX_MSG_LEN);
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
