
// Graphics telemetry record formatter: one 100-byte LF-only ASCII line.
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - `reset` clears all internal counters (`dw`, `fr`, `ir`) and snapshot registers (`*_q`)
//      to 0.
// 2. Handshake Type:
//    - Passthrough counters (`gvram_gr`, `gvram_gt`, `gvram_eg`, `gvram_pw`, `wk_skips`):
//      external counter levels captured into `*_q` on `posedge clk` when `snap` is high.
//    - Wait-cycle counter (`cpu_req`, `cpu_ack`, `cpu_io`): sampled every `clk` when `!reset`;
//      `dw` increments on each cycle where `cpu_req && !cpu_ack && cpu_io` (unaccepted I/O
//      wait cycles only; accepted cycles and memory requests do not increment `dw`).
//    - Event pulses (`vsync`, `irq`): must be 1-cycle `clk` pulses (each high `clk` increments
//      `fr` / `ir` by 1).
//    - Snapshot (`snap`): 1-cycle synchronous capture strobe latching all passthrough inputs
//      and internal counters into `*_q` without clearing `dw`/`fr`/`ir` (cumulative
//      non-clearing 32-bit counters that wrap modulo 2^32).
//    - Lookup (`idx` -> `ch`): unbuffered combinational byte lookup.
// 3. Latency / Mode Asymmetry:
//    - 0-cycle combinational `idx` -> `ch` lookup.
//    - 1-cycle synchronous `snap` -> `ch` capture latency (`snap` in the same cycle as an
//      incrementing event captures the pre-edge counter value).
// 4. Packing / Valid Ranges:
//    - 100-byte single-line LF-only ASCII record (`idx` in `0..99`; `idx >= 7'd100` returns
//      `8'h00`; byte 99 is LF `8'h0A`, no CR).
//    - Layout: `"GFX"` (bytes 0..2), eight 12-byte uppercase-hex fields `" XX=HHHHHHHH"`
//      (bytes 3..98): `GR` (`gvram_gr`), `GT` (`gvram_gt`), `EG` (`gvram_eg`),
//      `PW` (`gvram_pw`), `DW` (`dw`), `FR` (`fr`), `IR` (`ir`), `WK` (`{16'd0, wk_skips}`),
//      followed by `8'h0A` at byte 99.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_gfx_msg (
    input  wire        clk,
    input  wire        reset,
    input  wire [31:0] gvram_gr,
    input  wire [31:0] gvram_gt,
    input  wire [31:0] gvram_eg,
    input  wire [31:0] gvram_pw,
    input  wire        cpu_req,
    input  wire        cpu_ack,
    input  wire        cpu_io,
    input  wire        vsync,
    input  wire        irq,
    input  wire [15:0] wk_skips,
    input  wire [pc9821_dbg_pkg::GFX_IW-1:0] idx,
    input  wire        snap,
    output reg  [7:0]  ch
);

  import pc9821_dbg_pkg::*;

  reg [31:0] dw, fr, ir;
  always @(posedge clk) begin
    if (reset) begin
      dw <= 32'd0; fr <= 32'd0; ir <= 32'd0;
    end else begin
      if (cpu_req && !cpu_ack && cpu_io) dw <= dw + 32'd1;
      if (vsync)                         fr <= fr + 32'd1;
      if (irq)                           ir <= ir + 32'd1;
    end
  end

  reg [31:0] gr_q, gt_q, eg_q, pw_q, dw_q, fr_q, ir_q;
  reg [15:0] wk_q;
  always @(posedge clk) begin
    if (reset) begin
      gr_q <= 32'd0; gt_q <= 32'd0; eg_q <= 32'd0; pw_q <= 32'd0;
      dw_q <= 32'd0; fr_q <= 32'd0; ir_q <= 32'd0; wk_q <= 16'd0;
    end else if (snap) begin
      gr_q <= gvram_gr; gt_q <= gvram_gt; eg_q <= gvram_eg; pw_q <= gvram_pw;
      dw_q <= dw; fr_q <= fr; ir_q <= ir; wk_q <= wk_skips;
    end
  end

  /* verilator lint_off WIDTHEXPAND */
  function [7:0] gfx_hc(input [3:0] n);
    gfx_hc = (n < 4'd10) ? (8'h30 + n) : (8'h37 + n);
  endfunction
  /* verilator lint_on WIDTHEXPAND */

  function [7:0] gfx_label(input [2:0] f, input [1:0] p);
    reg [15:0] l;
    begin
      l = (f == 3'd0) ? "GR" :
          (f == 3'd1) ? "GT" :
          (f == 3'd2) ? "EG" :
          (f == 3'd3) ? "PW" :
          (f == 3'd4) ? "DW" :
          (f == 3'd5) ? "FR" :
          (f == 3'd6) ? "IR" : "WK";
      gfx_label = (p == 2'd1) ? l[15:8] : l[7:0];
    end
  endfunction

  reg [2:0] fld;
  reg [6:0] pos;
  always @* begin
    fld = 3'd0;
    pos = 7'd0;
    if ((idx >= 7'd3) && (idx < GFX_MSG_LAST)) begin
      if      (idx < 7'd15) begin fld = 3'd0; pos = idx -  7'd3; end
      else if (idx < 7'd27) begin fld = 3'd1; pos = idx - 7'd15; end
      else if (idx < 7'd39) begin fld = 3'd2; pos = idx - 7'd27; end
      else if (idx < 7'd51) begin fld = 3'd3; pos = idx - 7'd39; end
      else if (idx < 7'd63) begin fld = 3'd4; pos = idx - 7'd51; end
      else if (idx < 7'd75) begin fld = 3'd5; pos = idx - 7'd63; end
      else if (idx < 7'd87) begin fld = 3'd6; pos = idx - 7'd75; end
      else                  begin fld = 3'd7; pos = idx - 7'd87; end
    end
  end

  reg [31:0] val;
  always @* begin
    case (fld)
      3'd0:    val = gr_q;
      3'd1:    val = gt_q;
      3'd2:    val = eg_q;
      3'd3:    val = pw_q;
      3'd4:    val = dw_q;
      3'd5:    val = fr_q;
      3'd6:    val = ir_q;
      default: val = {16'd0, wk_q};
    endcase
  end

  reg [3:0] nib;
  always @* begin
    case (pos)
      7'd4:    nib = val[31:28];
      7'd5:    nib = val[27:24];
      7'd6:    nib = val[23:20];
      7'd7:    nib = val[19:16];
      7'd8:    nib = val[15:12];
      7'd9:    nib = val[11:8];
      7'd10:   nib = val[7:4];
      default: nib = val[3:0];
    endcase
  end

  always @* begin
    if (idx >= GFX_MSG_LEN) begin
      ch = 8'h00;
    end else begin
      case (idx)
        7'd0:  ch = "G";
        7'd1:  ch = "F";
        7'd2:  ch = "X";
        GFX_MSG_LAST: ch = 8'h0A;
        default: begin
          if      (pos == 7'd0) ch = " ";
          else if (pos < 7'd3)  ch = gfx_label(fld, pos[1:0]);
          else if (pos == 7'd3) ch = "=";
          else                  ch = gfx_hc(nib);
        end
      endcase
    end
  end

endmodule

`default_nettype wire
