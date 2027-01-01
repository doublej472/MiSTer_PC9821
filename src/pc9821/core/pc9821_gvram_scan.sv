// GVRAM scanout line fetch and ping-pong line buffer.
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-high synchronous reset. Resets all fetch/bank/edge
//    control registers to 0; `line_buf` M10K and `line_q` have no reset (display consumption
//    is gated by `line_ready`, which resets to 0).
// 2. Handshake:
//    - Scan control: rising-edge-detected `scan_line_tick` (`scan_tick`, 1-cycle edge-detect
//      latency) and `scan_enable` (`scan_arm`) trigger an 80-column (`LINE_COLS`) line fetch
//      into the write bank and swap `line_sel`/`wr_sel` when `fill_complete && !keep_sel`.
//      On coincident `scan_tick` and `scan_arm`, `scan_tick` takes priority.
//    - Line read port (`line_rd_addr`, `line_rd_sel` -> `line_data`): continuous synchronous
//      M10K read port.
//    - Memory read port (`gmb_addr`, `gmb_en` -> `gmb_dout`): 1-cycle synchronous read
//      interface (`gmb_dout` valid 1 cycle after `gmb_addr` alone; `gmb_en` is an optional
//      port-B read/clock-enable that deasserts on `scan_tick`/`scan_arm` cycles and is ignored
//      by continuous-read `pc9821_gvram_mem`).
// 3. Latency & mode asymmetry:
//    - Line fetch duration: from a `scan_tick`/`scan_arm` at cycle T, `gmb_en` asserts at
//      T+1..T+80 and column 79 is captured at T+81, when `fill_complete` first rises.
//      Minimum `scan_line_tick` period for every line to complete and swap `line_sel`/`wr_sel`
//      is EXACTLY `>= 81` `clk` cycles. If a `scan_tick` arrives earlier while `!fill_complete`
//      (for example, a raster tick shortly after a mid-raster `scan_arm` display-enable or a
//      shortened window), the bank swap is safely suppressed (holding the previous complete
//      displayed line without tearing) and a fresh 80-column fetch restarts from the new
//      `scan_line_base`/`scan_page`.
//    - 1-cycle read latency on both `gmb_dout` (input) and `line_data` (output).
//    - `line_ready` is sticky once the first full line completes while `scan_enable=1`,
//      and clears synchronously whenever `scan_enable=0`.
//    - `gfx_odd_line` skips fetch on 200-line odd lines (`skipped <= 1`); `keep_sel =
//      line_double && skipped` suppresses the bank swap on the *subsequent* tick/arm after a
//      skipped odd line so the previous even line stays displayed.
// 4. Packing & valid ranges:
//    - `line_rd_addr[6:0]`: `0..LINE_RD_MAX` (79) whenever `scan_enable=1` (sim-asserted).
//    - `scan_line_base[14:0]`: `0..15'h7FF0` (15-bit `fetch_off_q` increments by 1 per column
//      and wraps modulo 32 KiB if `scan_line_base > 15'h7FB0`).
//    - `scan_page_q`: registered `scan_page` latched on the most recent `scan_tick`/`scan_arm`
//      driving `gmb_addr[15]`.
//    - `gmb_addr[15:0] = {scan_page_q, fetch_off_q[14:0]}`; `gmb_dout`/`line_data[31:0]`
//      pack 4 planar bytes `{plane3, plane2, plane1, plane0}` per 8-pixel column.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_gvram_scan (
    input wire clk,
    input wire reset,

    input  wire        scan_enable,
    input  wire        scan_line_tick,
    input  wire        scan_page,
    input  wire [14:0] scan_line_base,
    // A 200-line mode's odd line is not fetched (NP2kai vram/makegrph.c:155) and shows text over black
    // (vram/sdraw.mcr:199-243).
    input  wire        gfx_odd_line,
    // The odd line shows the line above it again (NP2kai p_gie with skiplight 255, vram/sdraw.mcr:250-295).
    input  wire        line_double,
    input  wire [6:0]  line_rd_addr,  // valid range 0..LINE_RD_MAX (79) while scan_enable
    input  wire        line_rd_sel,
    output wire [31:0] line_data,
    output wire        line_sel,
    output wire        line_ready,
    output wire        scan_page_q,

    output wire [15:0] gmb_addr,
    output wire        gmb_en,
    input  wire [31:0] gmb_dout
);

  localparam [6:0] LINE_COLS   = 7'd80;
  localparam [6:0] LINE_RD_MAX = LINE_COLS - 7'd1;

  reg [6:0]  fetch_col;
  reg        fetch_active;
  reg [14:0] fetch_off_q;
  reg        scan_page_q_r;
  reg        fetch_req_d;
  reg [6:0]  fetch_col_d;
  reg        wr_sel;
  reg        line_sel_r;
  reg        line_ready_r;
  reg        skipped;
  wire       keep_sel = line_double && skipped;

  reg scan_tick_d;
  wire scan_tick = scan_line_tick & ~scan_tick_d;

  reg scan_enable_d;
  wire scan_arm = scan_enable & ~scan_enable_d;

  wire fetch_req = fetch_active && !scan_tick;
  assign gmb_addr = {scan_page_q_r, fetch_off_q};
  assign gmb_en   = fetch_req;

  wire fill_complete = !fetch_active && (!fetch_req_d || (fetch_col_d == LINE_COLS - 7'd1));

  (* ramstyle = "M10K" *) reg [31:0] line_buf [0:255];
  reg [31:0] line_q;

  always @(posedge clk) begin
    if (reset) begin
      fetch_col    <= 7'd0;
      fetch_active <= 1'b0;
      fetch_off_q  <= 15'd0;
      scan_page_q_r <= 1'b0;
      fetch_req_d  <= 1'b0;
      fetch_col_d  <= 7'd0;
      wr_sel       <= 1'b0;
      line_sel_r   <= 1'b0;
      line_ready_r <= 1'b0;
      scan_tick_d  <= 1'b0;
      scan_enable_d <= 1'b0;
      skipped      <= 1'b0;
    end else begin
      scan_tick_d   <= scan_line_tick;
      scan_enable_d <= scan_enable;

      line_ready_r <= scan_enable &&
                      (line_ready_r || (fetch_req_d && (fetch_col_d == LINE_COLS - 7'd1)));

      if (scan_tick) begin
        skipped <= scan_enable && gfx_odd_line;
        if (fill_complete && !keep_sel) begin
          line_sel_r <= ~line_sel_r;
          wr_sel     <= line_sel_r;
        end
        fetch_off_q  <= scan_line_base;
        scan_page_q_r <= scan_page;
        fetch_col    <= 7'd0;
        fetch_active <= scan_enable && !gfx_odd_line;
      end else if (scan_arm) begin
        skipped <= gfx_odd_line;
        if (fill_complete && !keep_sel) begin
          line_sel_r <= ~line_sel_r;
          wr_sel     <= line_sel_r;
        end
        fetch_off_q  <= scan_line_base;
        scan_page_q_r <= scan_page;
        fetch_col    <= 7'd0;
        fetch_active <= !gfx_odd_line;
      end else if (fetch_req) begin
        fetch_col <= fetch_col + 7'd1;
        fetch_off_q <= fetch_off_q + 15'd1;
        if (fetch_col == LINE_COLS - 7'd1) fetch_active <= 1'b0;
      end

      fetch_req_d <= fetch_req;
      fetch_col_d <= fetch_col;
      if (fetch_req_d) begin
        line_buf[{wr_sel, fetch_col_d}] <= gmb_dout;
      end
    end
  end
  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && !scan_enable_d && line_ready_r)
      $fatal(1, "pc9821_gvram_scan: line_ready asserted while scan_enable was low");
    if (!reset && scan_enable && (line_rd_addr > LINE_RD_MAX))
      $fatal(1, "pc9821_gvram_scan: line_rd_addr %0d outside 0..%0d while scan_enable",
             line_rd_addr, LINE_RD_MAX);
  end
  // synthesis translate_on

  always @(posedge clk) begin
    line_q <= line_buf[{line_rd_sel, line_rd_addr}];
  end
  assign line_data    = line_q;
  assign line_sel     = line_sel_r;
  assign line_ready   = line_ready_r;
  assign scan_page_q  = scan_page_q_r;

endmodule

`default_nettype wire
