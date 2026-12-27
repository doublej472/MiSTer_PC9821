// GVRAM scanout line fetch and ping-pong line buffer.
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
    input  wire [6:0]  line_rd_addr,
    input  wire        line_rd_sel,
    output wire [31:0] line_data,
    output wire        line_sel,
    output wire        line_ready,
    output wire        scan_page_q,

    output wire [15:0] gmb_addr,
    output wire        gmb_en,
    input  wire [31:0] gmb_dout
);

  localparam [6:0] LINE_COLS = 7'd80;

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

  wire fill_complete = !fetch_active && !fetch_req_d;

  reg [31:0] line_buf [0:255];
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

      if (!scan_enable) line_ready_r <= 1'b0;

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
        if (fetch_col_d == LINE_COLS - 7'd1) line_ready_r <= 1'b1;
      end
    end
  end

  always @(posedge clk) begin
    line_q <= line_buf[{line_rd_sel, line_rd_addr}];
  end
  assign line_data    = line_q;
  assign line_sel     = line_sel_r;
  assign line_ready   = line_ready_r;
  assign scan_page_q  = scan_page_q_r;

endmodule

`default_nettype wire
