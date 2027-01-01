// Performance telemetry record formatter: one 256-byte LF-only ASCII line
// (parsed by tools/debug/decode_telemetry.py).
//
// Port-group contract:
// 1. Clock & Reset:
//    - Single synchronous clock `clk`, active-high synchronous `reset`.
//    - `reset` clears all 18 running counters/gauges and all 21 snapshot registers (`*_q`) to 0.
// 2. Handshake Type (pulse-vs-level on all 28 non-clock/reset ports):
//    - `cpu_req`, `cpu_ack` (handshake levels): `mw` counts cycles with `cpu_req && !cpu_ack`.
//    - `sd_valid`, `sd_ready`, `sd_write` (primary memory port valid/ready + direction level):
//      `wr` counts `sd_valid && sd_ready && sd_write`; `rd` counts `sd_valid && sd_ready && !sd_write`.
//    - `sd1_valid`, `sd1_ready` (secondary port 1 / font valid/ready): `s1` counts accepts.
//    - `sd2_valid`, `sd2_ready` (secondary port 2 / PCM valid/ready): `s2` counts accepts.
//    - `sd3_valid`, `sd3_ready` (secondary port 3 / scanout valid/ready): `s3` counts accepts
//      (`sd3_valid && sd3_ready`); `w3` counts wait cycles (`sd3_valid && !sd3_ready`).
//    - `dbg_walk_start` (1-cycle pulse): increments `gw`.
//    - `dbg_walk_cycle` (active-cycle level/pulse): increments `gc`.
//    - `dbg_egc_txn` (1-cycle pulse): increments `et`.
//    - `dbg_egc_unit` (1-cycle pulse): increments `eu`.
//    - `dbg_grcg_store` (1-cycle pulse): increments `gs` and phase-latches `pd` (`pd <= vsync_edge ? 0 : pass_cnt`).
//    - `dbg_gr_owned`, `dbg_eg_owned`, `dbg_pw_owned` (active-cycle ownership levels):
//      `gv` counts `dbg_gr_owned && v_active`; `ev` counts `dbg_eg_owned && v_active`;
//      `pc` counts `(dbg_gr_owned || dbg_eg_owned || dbg_pw_owned) && (dbg_access_page == dbg_scan_page_q)`.
//    - `v_active` (active-raster level): gates `gv` and `ev`.
//    - `vsync_edge` (1-cycle pulse at vblank/frame boundary): resets `pass_cnt` to 0 (otherwise
//      `pass_cnt` increments every `clk`); if coincident with `dbg_grcg_store`, `pd` latches 0.
//    - `dbg_access_page`, `dbg_scan_page_q` (1-bit page-select levels): compared every `clk`
//      for `pc` and snapshotted into `ap_q` / `sp_q` on `snap`.
//    - `dbg_pf_code`, `dbg_pf_addr` (held fault-status levels): snapshotted into `pf_q`/`pa_q`.
//    - `snap` (1-cycle synchronous capture strobe): latches all running counters and levels
//      into `*_q` without clearing the running counters (cumulative non-clearing 32-bit
//      counters wrapping modulo 2^32; `cy` increments every `clk` when `!reset`).
//    - `idx` -> `ch`: unbuffered combinational byte lookup.
// 3. Latency / Mode Asymmetry:
//    - 0-cycle combinational `idx` -> `ch` lookup.
//    - 1-cycle synchronous `snap` -> `ch` capture latency (`snap` captures pre-edge values
//      when coincident with an incrementing event).
// 4. Packing / Valid Ranges:
//    - 256-byte single-line LF-only ASCII record (`idx` in `0..255`; `idx >= 9'd256` returns
//      `8'h00`; byte 255 is LF `8'h0A`, no CR).
//    - Layout: `"PRF"` (bytes 0..2), twenty-one 12-byte uppercase-hex fields `" XX=HHHHHHHH"`
//      (bytes 3..254): `CY`, `MW`, `RD`, `WR`, `GW`, `GC`, `ET`, `EU`, `GS`, `GV`, `EV`, `PD`,
//      `PC`, `SP` (`{31'd0, sp_q}`), `AP` (`{31'd0, ap_q}`), `S1`, `S2`, `S3`, `W3`,
//      `PF` (`{29'd0, pf_q}`), `PA` (`pa_q`), followed by `8'h0A` at byte 255.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_perf_msg (
    input  wire       clk,
    input  wire       reset,
    input  wire       cpu_req,
    input  wire       cpu_ack,
    input  wire       sd_valid,
    input  wire       sd_ready,
    input  wire       sd_write,
    input  wire       sd1_valid,
    input  wire       sd1_ready,
    input  wire       sd2_valid,
    input  wire       sd2_ready,
    input  wire       sd3_valid,
    input  wire       sd3_ready,
    input  wire       dbg_walk_start,
    input  wire       dbg_walk_cycle,
    input  wire       dbg_egc_txn,
    input  wire       dbg_egc_unit,
    input  wire       dbg_grcg_store,
    input  wire       dbg_gr_owned,
    input  wire       dbg_eg_owned,
    input  wire       dbg_pw_owned,
    input  wire       v_active,
    input  wire       vsync_edge,
    input  wire       dbg_access_page,
    input  wire       dbg_scan_page_q,
    input  wire [2:0] dbg_pf_code,
    input  wire [31:0] dbg_pf_addr,
    input  wire [pc9821_dbg_pkg::PRF_IW-1:0] idx,
    input  wire       snap,
    output reg  [7:0] ch
);

  import pc9821_dbg_pkg::*;

  reg [31:0] cy, mw, rd, wr, gw, gc, et, eu, gs, gv, ev, pd, pc;
  reg [31:0] s1, s2, s3, w3;
  reg [31:0] pass_cnt;
  always @(posedge clk) begin
    if (reset) begin
      cy <= 32'd0; mw <= 32'd0; rd <= 32'd0; wr <= 32'd0;
      gw <= 32'd0; gc <= 32'd0;
      et <= 32'd0; eu <= 32'd0; gs <= 32'd0;
      gv <= 32'd0; ev <= 32'd0; pd <= 32'd0; pass_cnt <= 32'd0; pc <= 32'd0;
      s1 <= 32'd0; s2 <= 32'd0; s3 <= 32'd0; w3 <= 32'd0;
    end else begin
      cy <= cy + 32'd1;
      if (cpu_req && !cpu_ack) mw <= mw + 32'd1;
      if (sd_valid && sd_ready) begin
        if (sd_write) wr <= wr + 32'd1;
        else          rd <= rd + 32'd1;
      end
      if (sd1_valid && sd1_ready) s1 <= s1 + 32'd1;
      if (sd2_valid && sd2_ready) s2 <= s2 + 32'd1;
      if (sd3_valid && sd3_ready) s3 <= s3 + 32'd1;
      if (sd3_valid && !sd3_ready) w3 <= w3 + 32'd1;
      if (dbg_walk_start) gw <= gw + 32'd1;
      if (dbg_walk_cycle) gc <= gc + 32'd1;
      if (dbg_egc_txn)    et <= et + 32'd1;
      if (dbg_egc_unit)   eu <= eu + 32'd1;
      if (dbg_grcg_store) gs <= gs + 32'd1;
      if (dbg_gr_owned && v_active) gv <= gv + 32'd1;
      if (dbg_eg_owned && v_active) ev <= ev + 32'd1;
      if (vsync_edge) pass_cnt <= 32'd0;
      else            pass_cnt <= pass_cnt + 32'd1;
      if (dbg_grcg_store) pd <= vsync_edge ? 32'd0 : pass_cnt;
      if ((dbg_gr_owned || dbg_eg_owned || dbg_pw_owned) &&
          (dbg_access_page == dbg_scan_page_q)) pc <= pc + 32'd1;
    end
  end

  reg [31:0] cy_q, mw_q, rd_q, wr_q, gw_q, gc_q,
             et_q, eu_q, gs_q, gv_q, ev_q, pd_q, pc_q;
  reg [31:0] s1_q, s2_q, s3_q, w3_q;
  reg        sp_q, ap_q;
  reg  [2:0] pf_q;
  reg [31:0] pa_q;
  always @(posedge clk) begin
    if (reset) begin
      cy_q <= 32'd0; mw_q <= 32'd0; rd_q <= 32'd0; wr_q <= 32'd0;
      gw_q <= 32'd0; gc_q <= 32'd0;
      et_q <= 32'd0; eu_q <= 32'd0; gs_q <= 32'd0;
      gv_q <= 32'd0; ev_q <= 32'd0; pd_q <= 32'd0; pc_q <= 32'd0;
      s1_q <= 32'd0; s2_q <= 32'd0; s3_q <= 32'd0; w3_q <= 32'd0;
      sp_q <= 1'b0;  ap_q <= 1'b0;  pf_q <= 3'd0;  pa_q <= 32'd0;
    end else if (snap) begin
      cy_q <= cy; mw_q <= mw; rd_q <= rd; wr_q <= wr;
      gw_q <= gw; gc_q <= gc;
      et_q <= et; eu_q <= eu; gs_q <= gs;
      gv_q <= gv; ev_q <= ev; pd_q <= pd; pc_q <= pc;
      s1_q <= s1; s2_q <= s2; s3_q <= s3; w3_q <= w3;
      sp_q <= dbg_scan_page_q; ap_q <= dbg_access_page;
      pf_q <= dbg_pf_code;     pa_q <= dbg_pf_addr;
    end
  end

  /* verilator lint_off WIDTHEXPAND */
  function [7:0] prf_hc(input [3:0] n);
    prf_hc = (n < 4'd10) ? (8'h30 + n) : (8'h37 + n);
  endfunction
  /* verilator lint_on WIDTHEXPAND */

  function [7:0] prf_label(input [4:0] f, input [1:0] p);
    reg [15:0] l;
    begin
      l = (f == 5'd0) ? "CY" :
          (f == 5'd1) ? "MW" :
          (f == 5'd2) ? "RD" :
          (f == 5'd3) ? "WR" :
          (f == 5'd4) ? "GW" :
          (f == 5'd5) ? "GC" :
          (f == 5'd6) ? "ET" :
          (f == 5'd7) ? "EU" :
          (f == 5'd8) ? "GS" :
          (f == 5'd9) ? "GV" :
          (f == 5'd10) ? "EV" :
          (f == 5'd11) ? "PD" :
          (f == 5'd12) ? "PC" :
          (f == 5'd13) ? "SP" :
          (f == 5'd14) ? "AP" :
          (f == 5'd15) ? "S1" :
          (f == 5'd16) ? "S2" :
          (f == 5'd17) ? "S3" :
          (f == 5'd18) ? "W3" :
          (f == 5'd19) ? "PF" : "PA";
      prf_label = (p == 2'd1) ? l[15:8] : l[7:0];
    end
  endfunction

  reg [4:0] fld;
  reg [7:0] pos;
  always @* begin
    fld = 5'd0;
    pos = 8'd0;
    if ((idx >= 9'd3) && (idx < PRF_MSG_LAST)) begin
      if      (idx < 9'd15)  begin fld = 5'd0;  pos = 8'(idx -  9'd3); end
      else if (idx < 9'd27)  begin fld = 5'd1;  pos = 8'(idx - 9'd15); end
      else if (idx < 9'd39)  begin fld = 5'd2;  pos = 8'(idx - 9'd27); end
      else if (idx < 9'd51)  begin fld = 5'd3;  pos = 8'(idx - 9'd39); end
      else if (idx < 9'd63)  begin fld = 5'd4;  pos = 8'(idx - 9'd51); end
      else if (idx < 9'd75)  begin fld = 5'd5;  pos = 8'(idx - 9'd63); end
      else if (idx < 9'd87)  begin fld = 5'd6;  pos = 8'(idx - 9'd75); end
      else if (idx < 9'd99)  begin fld = 5'd7;  pos = 8'(idx - 9'd87); end
      else if (idx < 9'd111) begin fld = 5'd8;  pos = 8'(idx - 9'd99); end
      else if (idx < 9'd123) begin fld = 5'd9;  pos = 8'(idx - 9'd111); end
      else if (idx < 9'd135) begin fld = 5'd10; pos = 8'(idx - 9'd123); end
      else if (idx < 9'd147) begin fld = 5'd11; pos = 8'(idx - 9'd135); end
      else if (idx < 9'd159) begin fld = 5'd12; pos = 8'(idx - 9'd147); end
      else if (idx < 9'd171) begin fld = 5'd13; pos = 8'(idx - 9'd159); end
      else if (idx < 9'd183) begin fld = 5'd14; pos = 8'(idx - 9'd171); end
      else if (idx < 9'd195) begin fld = 5'd15; pos = 8'(idx - 9'd183); end
      else if (idx < 9'd207) begin fld = 5'd16; pos = 8'(idx - 9'd195); end
      else if (idx < 9'd219) begin fld = 5'd17; pos = 8'(idx - 9'd207); end
      else if (idx < 9'd231) begin fld = 5'd18; pos = 8'(idx - 9'd219); end
      else if (idx < 9'd243) begin fld = 5'd19; pos = 8'(idx - 9'd231); end
      else                   begin fld = 5'd20; pos = 8'(idx - 9'd243); end
    end
  end

  reg [31:0] val;
  always @* begin
    case (fld)
      5'd0:    val = cy_q;
      5'd1:    val = mw_q;
      5'd2:    val = rd_q;
      5'd3:    val = wr_q;
      5'd4:    val = gw_q;
      5'd5:    val = gc_q;
      5'd6:    val = et_q;
      5'd7:    val = eu_q;
      5'd8:    val = gs_q;
      5'd9:    val = gv_q;
      5'd10:   val = ev_q;
      5'd11:   val = pd_q;
      5'd12:   val = pc_q;
      5'd13:   val = {31'd0, sp_q};
      5'd14:   val = {31'd0, ap_q};
      5'd15:   val = s1_q;
      5'd16:   val = s2_q;
      5'd17:   val = s3_q;
      5'd18:   val = w3_q;
      5'd19:   val = {29'd0, pf_q};
      5'd20:   val = pa_q;
      default: val = 32'd0;
    endcase
  end

  reg [3:0] nib;
  always @* begin
    case (pos)
      8'd4:    nib = val[31:28];
      8'd5:    nib = val[27:24];
      8'd6:    nib = val[23:20];
      8'd7:    nib = val[19:16];
      8'd8:    nib = val[15:12];
      8'd9:    nib = val[11:8];
      8'd10:   nib = val[7:4];
      default: nib = val[3:0];
    endcase
  end

  always @* begin
    if (idx >= PRF_MSG_LEN) begin
      ch = 8'h00;
    end else begin
      case (idx)
        9'd0:  ch = "P";
        9'd1:  ch = "R";
        9'd2:  ch = "F";
        PRF_MSG_LAST: ch = 8'h0A;
        default: begin
          if      (pos == 8'd0) ch = " ";
          else if (pos < 8'd3)  ch = prf_label(fld, pos[1:0]);
          else if (pos == 8'd3) ch = "=";
          else                  ch = prf_hc(nib);
        end
      endcase
    end
  end

endmodule

`default_nettype wire
