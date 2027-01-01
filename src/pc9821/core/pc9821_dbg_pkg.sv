// Shared debug telemetry framing lengths, trigger index, index bit-widths, and binary
// debug-log record length table (`dbg_rec_len`).
//
// Package contract:
// 1. Clock & Reset:
//    - Pure compile-time constants and a stateless combinational function; no clock or reset.
// 2. Handshake Type:
//    - None (imported by `pc9821_dbg_mux`, `pc9821_dbg_record`, `pc9821_watchdog_msg`,
//      `pc9821_perf_msg`, `pc9821_gfx_msg`, and `pc9821_system`).
// 3. Ownership / Compatibility:
//    - Framing lengths (`WDG_MSG_LEN = 351`, `PRF_MSG_LEN = 256`, `GFX_MSG_LEN = 100`,
//      707 bytes total; trigger byte substitution at `WDG_TRIG_IDX = 349`) are wire-format
//      constants consumed by `tools/debug/decode_telemetry.py`.
//    - `dbg_rec_len(t)` defines the total framed byte count (`0xA5 <type> <payload...>`)
//      for every binary debug-log record type; unknown types return `6'd2`.
// 4. Packing / Valid Ranges:
//    - `WDG_IW = 9`, `PRF_IW = 9`, `GFX_IW = 7` size index ports to hold `0..*_MSG_LEN`
//      so out-of-range sentinel `idx == *_MSG_LEN` fits without truncation (`$clog2(256)`
//      is 8, so `+ 1` yields `PRF_IW = 9` while keeping `WDG_IW = 9` and `GFX_IW = 7`).

`timescale 1ns / 1ps
`default_nettype none

package pc9821_dbg_pkg;
  /* verilator lint_off UNUSEDPARAM */  // shared debug framing constants exported for telemetry and log modules
  localparam [8:0] WDG_MSG_LEN  = 9'd351;
  localparam [8:0] WDG_MSG_LAST = WDG_MSG_LEN - 9'd1;
  localparam [8:0] WDG_TRIG_IDX = WDG_MSG_LEN - 9'd2;

  localparam [8:0] PRF_MSG_LEN  = 9'd256;
  localparam [8:0] PRF_MSG_LAST = PRF_MSG_LEN - 9'd1;

  localparam [6:0] GFX_MSG_LEN  = 7'd100;
  localparam [6:0] GFX_MSG_LAST = GFX_MSG_LEN - 7'd1;

  // Index widths cover 0..*_MSG_LEN so idx >= *_MSG_LEN is representable without truncation.
  localparam integer WDG_IW = $clog2({23'd0, WDG_MSG_LEN} + 32'd1);
  localparam integer PRF_IW = $clog2({23'd0, PRF_MSG_LEN} + 32'd1);
  localparam integer GFX_IW = $clog2({25'd0, GFX_MSG_LEN} + 32'd1);
  /* verilator lint_on UNUSEDPARAM */

  function automatic [5:0] dbg_rec_len(input [7:0] t);
    case (t)
      8'h01: dbg_rec_len = 6'd8;
      8'h02: dbg_rec_len = 6'd16;
      8'h03: dbg_rec_len = 6'd12;
      8'h04: dbg_rec_len = 6'd18;
      8'h05: dbg_rec_len = 6'd9;
      8'h06: dbg_rec_len = 6'd9;
      8'h07, 8'h08, 8'h09, 8'h0A: dbg_rec_len = 6'd5;
      8'h0B: dbg_rec_len = 6'd12;
      8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15, 8'h16, 8'h17, 8'h18: dbg_rec_len = 6'd7;
      8'h19: dbg_rec_len = 6'd9;
      8'h1E, 8'h1F: dbg_rec_len = 6'd7;
      8'h20, 8'h21: dbg_rec_len = 6'd34;
      8'h30, 8'h31: dbg_rec_len = 6'd15;
      8'h32: dbg_rec_len = 6'd8;
      8'h43: dbg_rec_len = 6'd15;
      8'h44: dbg_rec_len = 6'd13;
      8'h50, 8'h51, 8'h52, 8'h53, 8'h54, 8'h55, 8'h56: dbg_rec_len = 6'd7;
      8'h5E, 8'h5F: dbg_rec_len = 6'd7;
      default: dbg_rec_len = 6'd2;
    endcase
  endfunction
endpackage

`default_nettype wire
