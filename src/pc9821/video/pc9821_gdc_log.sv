// Display-programming log on the debug UART (--dbg-gdc, DBG_GDC_EN); record table: docs/dev/debug-instruments.md.
// A GDC command is logged only when its parameters reach the display (NP2kai gdc_cmd.tbl).
`default_nettype none
/* verilator lint_off PROCASSINIT */
module pc9821_gdc_log #(
    parameter integer LOG_CLK_HZ = 50_000_000
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        io_wr,
    input  wire [15:0] io_addr,
    input  wire [7:0]  io_din,
    input  wire [9:0]  vline,
    input  wire        tram_we,
    input  wire [13:0] tram_addr,
    input  wire [7:0]  tram_din,
    output wire [7:0]  log_byte,
    output wire        log_we,
    input  wire        log_accept
);
  localparam integer MS_DIV = LOG_CLK_HZ / 1000;
  reg [31:0] ms_div = 32'd0;
  reg [15:0] ms = 16'd0;
  always @(posedge clk) begin
    if (ms_div == MS_DIV - 1) begin ms_div <= 32'd0; ms <= ms + 16'd1; end
    else ms_div <= ms_div + 32'd1;
  end

  reg [3:0] pn;
  always @* begin
    case (io_addr)
      16'h0060: pn = 4'd0;  16'h0062: pn = 4'd1;  16'h00A0: pn = 4'd2;  16'h00A2: pn = 4'd3;
      16'h0068: pn = 4'd4;  16'h006A: pn = 4'd5;  16'h00A4: pn = 4'd6;  16'h00A6: pn = 4'd7;
      16'h09A8: pn = 4'd8;
      default:  pn = 4'hF;
    endcase
  end

  function automatic disp_cmd(input [7:0] c);
    disp_cmd = (c == 8'h00) || (c == 8'h05) || (c == 8'h06) || (c == 8'h0C) || (c == 8'h0D) ||
               (c == 8'h0E) || (c == 8'h0F) || (c == 8'h46) || (c == 8'h47) || (c == 8'h4B) ||
               (c == 8'h6B) || (c == 8'h6E) || (c == 8'h6F) || (c[7:4] == 4'h7);
  endfunction
  function automatic disp_par(input [7:0] c);
    disp_par = (c == 8'h06) || (c == 8'h0E) || (c == 8'h0F) || (c == 8'h46) || (c == 8'h47) ||
               (c == 8'h4B) || (c[7:4] == 4'h7);
  endfunction
  reg [7:0] cmd1 = 8'h00, cmd2 = 8'h00;
  reg [7:0] last [0:4];
  reg [4:0] seen = 5'd0;
  wire [2:0] ri = {pn[3], pn[1:0]};
  wire is_reg = (pn >= 4'd4) && (pn <= 4'd8);
  wire port_sel = (pn != 4'hF);
  wire want = io_wr && port_sel && (
      (pn == 4'd1 || pn == 4'd3) ? disp_cmd(io_din) :
      (pn == 4'd0) ? disp_par(cmd1) :
      (pn == 4'd2) ? disp_par(cmd2) :
      is_reg ? (!seen[ri] || last[ri] != io_din) : 1'b0);

  reg        p_alive = 1'b1;
  reg        rst_d = 1'b0;
  reg  [7:0] lost = 8'd0;
  reg        busy = 1'b0;
  reg  [3:0] r_i = 4'd0;
  reg  [7:0] r_type = 8'd0, r_val = 8'd0;
  reg [15:0] r_t = 16'd0;
  reg [15:0] r_v = 16'd0;
  reg [11:0] r_w = 12'd0;
  reg [11:0] t_last = 12'hFFF;
  reg  [7:0] t_lastv = 8'h00;
  wire       t_attr = tram_we && tram_addr[13] && !tram_addr[0];
  wire [11:0] t_cell = tram_addr[12:1];
  wire       want_t = t_attr && ((tram_din != t_lastv) || (t_cell != t_last + 12'd1));
  wire       room;
  reg        push;
  wire       r_long = (r_type == 8'h19);
  wire [3:0] r_last = r_long ? 4'd8 : 4'd6;
  reg  [7:0] r_byte;
  always @* begin
    case (r_i)
      4'd0: r_byte = 8'hA5;
      4'd1: r_byte = r_type;
      4'd2: r_byte = r_t[15:8];
      4'd3: r_byte = r_t[7:0];
      4'd4: r_byte = r_v[15:8];
      4'd5: r_byte = r_v[7:0];
      4'd6: r_byte = r_long ? {4'd0, r_w[11:8]} : r_val;
      4'd7: r_byte = r_w[7:0];
      default: r_byte = r_val;
    endcase
  end
  always @(posedge clk) begin
    rst_d <= rst_n;
    if (!rst_n) begin
      cmd1 <= 8'h00; cmd2 <= 8'h00; seen <= 5'd0;
    end else if (io_wr && port_sel) begin
      if (pn == 4'd1) cmd1 <= io_din;
      if (pn == 4'd3) cmd2 <= io_din;
    end
    if (rst_n && !rst_d) p_alive <= 1'b1;
    if (t_attr) begin t_last <= t_cell; t_lastv <= tram_din; end
    if (!busy) begin
      if (want && rst_n && room) begin
        busy <= 1'b1; r_i <= 4'd0; r_t <= ms; r_v <= {6'd0, vline}; r_type <= {4'h1, pn}; r_val <= io_din;
        if (is_reg) begin last[ri] <= io_din; seen[ri] <= 1'b1; end
      end else if (want && rst_n) begin
        if (lost != 8'hFF) lost <= lost + 8'd1;
      end else if (want_t && rst_n && room) begin
        busy <= 1'b1; r_i <= 4'd0; r_t <= ms; r_v <= {4'd0, t_last}; r_w <= t_cell;
        r_type <= 8'h19; r_val <= tram_din;
      end else if (want_t && rst_n) begin
        if (lost != 8'hFF) lost <= lost + 8'd1;
      end else if (p_alive && rst_n && room) begin
        busy <= 1'b1; r_i <= 4'd0; r_t <= ms; r_v <= {6'd0, vline}; r_type <= 8'h1F; r_val <= 8'h5A; p_alive <= 1'b0;
      end else if (lost != 8'd0 && room) begin
        busy <= 1'b1; r_i <= 4'd0; r_t <= ms; r_v <= {6'd0, vline}; r_type <= 8'h1E; r_val <= lost; lost <= 8'd0;
      end
    end else begin
      if ((want || want_t) && lost != 8'hFF) lost <= lost + 8'd1;
      r_i <= r_i + 4'd1;
      if (r_i == r_last) busy <= 1'b0;
    end
  end
  always @* push = busy;
  pc9821_dbg_ring #(.AW(11), .MAX_REC(16)) u_ring (
      .clk(clk), .push(push), .din(r_byte), .room(room),
      .log_byte(log_byte), .log_we(log_we), .log_accept(log_accept));
endmodule
/* verilator lint_on PROCASSINIT */
`default_nettype wire
