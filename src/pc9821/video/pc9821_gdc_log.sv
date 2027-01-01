// Logs display programming and TRAM attribute breaks to the debug byte stream (--dbg-gdc).
//
// Port-group contract:
// 1. Clock/Reset & Parameters: single clock clk, active-low synchronous rst_n. SYS_CLOCK_HZ must be
//    >= 1000 (guarded at elaboration so 1 ms divider MS_DIV >= 1). rst_n clears parser/filter state
//    (cmd1, cmd2, seen, t_seen=0, t_last=12'hFFF, t_lastv=0), inhibits new captures while low, and
//    schedules a 0x1F alive record on rst_n rising edge; p_alive, rst_d, ms_div, ms, busy, r_i,
//    lost, active record regs, and the internal 2048-byte ring are NOT reset by rst_n (they
//    initialize via PROCASSINIT and any in-flight record completes shifting into the ring).
// 2. Handshake:
//    - Capture inputs (io_wr, tram_we): must be 1-cycle pulses per guest write (every high cycle is
//      evaluated as a distinct write); priority order is captured IO (`want`) > TRAM attr (`want_t`)
//      > alive > lost-count.
//    - Output byte stream (log_byte, log_we, log_accept): valid/accept handshake from internal
//      pc9821_dbg_ring; 1-byte holding register gives 2-cycle push-to-output latency and 1 byte per
//      2 clk sustained drain (`log_we` drops for 1 clk after each `log_accept` while refilling).
// 3. Latency & mode asymmetry: a captured event streams 7 bytes (standard) or 9 bytes (0x19 TRAM
//    attr) into the ring at 1 byte/clk while busy=1; new captured events arriving while busy=1 or
//    ring full (!room), or a TRAM attr write (`want_t`) coinciding with a captured (`want`) IO
//    event on the same cycle, increment the saturating 8-bit lost counter (emitted later as 0x1E).
//    IO capture filter (`want`):
//    - GDC command ports 0x0062 (pn=1) / 0x00A2 (pn=3): update cmd1/cmd2 on every write, but emit
//      records only for display commands (`disp_cmd`: 00, 05, 06, 0C..0F, 46, 47, 4B, 6B, 6E, 6F,
//      70..7F); drawing commands (e.g. CSRW/VECTW/WRITE/MASK) are filtered out.
//    - GDC parameter ports 0x0060 (pn=0) / 0x00A0 (pn=2): emit records only while the last command
//      written to that GDC (`cmd1`/`cmd2`) belongs to `disp_par` (06, 0E, 0F, 46, 47, 4B, 70..7F).
//    - Register ports 0x0068/0x006A/0x00A4/0x00A6/0x09A8 (pn=4..8): per-port deduplication via
//      `seen`/`last`, emitting only on the first write after reset or when `io_din != last`.
// 4. Packing & valid ranges:
//    - 0xA5 framed binary records (big-endian 16-bit fields):
//      * 7-byte standard (r_type != 8'h19): [0]=0xA5, [1]=r_type, [2:3]=ms[15:0],
//        [4:5]={6'd0, vline[9:0]}, [6]=r_val. r_type 8'h10..8'h18 = captured IO port write
//        (0=0060, 1=0062, 2=00A0, 3=00A2, 4=0068, 5=006A, 6=00A4, 7=00A6, 8=09A8; r_val=io_din);
//        8'h1F = reset-release alive (r_val=8'h5A); 8'h1E = lost event count (r_val=lost).
//      * 9-byte TRAM attr break (r_type == 8'h19): [0]=0xA5, [1]=8'h19, [2:3]=ms[15:0],
//        [4:5]={4'd0, prev_cell[11:0]}, [6:7]={4'd0, cur_cell[11:0]}, [8]=tram_din.
//    - TRAM attr filter: matches even byte writes in the upper 8 KiB attribute half
//      (tram_we && tram_addr[13] && !tram_addr[0]), cell index = tram_addr[12:1], emitting on the
//      first attr write after reset (`!t_seen`, including cell 0 with value 0x00) and thereafter
//      only on value change or non-contiguous cell (cell != prev_cell + 1).
`timescale 1ns / 1ps
`default_nettype none
/* verilator lint_off PROCASSINIT */
module pc9821_gdc_log #(
    parameter integer SYS_CLOCK_HZ = 0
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
  generate if (SYS_CLOCK_HZ < 1000) begin : g_bad_sys_clock_hz
    pc9821_gdc_log_requires_sys_clock_hz_ge_1000 u_err ();
  end endgenerate

  localparam integer MS_DIV = (SYS_CLOCK_HZ >= 1000) ? (SYS_CLOCK_HZ / 1000) : 1;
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
  reg        t_seen = 1'b0;
  reg [11:0] t_last = 12'hFFF;
  reg  [7:0] t_lastv = 8'h00;
  wire       t_attr = tram_we && tram_addr[13] && !tram_addr[0];
  wire [11:0] t_cell = tram_addr[12:1];
  wire       want_t = t_attr && (!t_seen || (tram_din != t_lastv) || (t_cell != t_last + 12'd1));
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
  wire       rst_rise   = rst_n && !rst_d;
  wire       take_io    = !busy && rst_n && room && want;
  wire       take_tram  = !busy && rst_n && room && !want && want_t;
  wire       emit_alive = !busy && rst_n && room && !want && !want_t && p_alive;
  wire       emit_lost  = !busy && rst_n && room && !want && !want_t && !p_alive && (lost != 8'd0);
  wire       drop_io    = rst_n && want   && !take_io;
  wire       drop_tram  = rst_n && want_t && !take_tram;
  wire [1:0] drop_cnt   = {1'b0, drop_io} + {1'b0, drop_tram};
  wire [8:0] lost_sum   = {1'b0, lost} + {7'd0, drop_cnt};
  wire [7:0] lost_next  = emit_lost ? 8'd0 : (lost_sum[8] ? 8'hFF : lost_sum[7:0]);

  always @(posedge clk) begin
    rst_d <= rst_n;
    if (!rst_n) begin
      cmd1 <= 8'h00; cmd2 <= 8'h00; seen <= 5'd0;
      t_seen <= 1'b0; t_last <= 12'hFFF; t_lastv <= 8'h00;
    end else if (io_wr && port_sel) begin
      if (pn == 4'd1) cmd1 <= io_din;
      if (pn == 4'd3) cmd2 <= io_din;
    end
    // Clear-wins when the already-pending alive emits on the reset-release edge itself (power-up),
    // satisfying that reset-release request on the same cycle; otherwise rst_rise arms p_alive.
    p_alive <= emit_alive ? 1'b0 : (p_alive || rst_rise);
    lost    <= lost_next;
    if (rst_n && t_attr) begin t_seen <= 1'b1; t_last <= t_cell; t_lastv <= tram_din; end
    if (!busy) begin
      if (take_io) begin
        busy <= 1'b1; r_i <= 4'd0; r_t <= ms; r_v <= {6'd0, vline}; r_type <= {4'h1, pn}; r_val <= io_din;
        if (is_reg) begin last[ri] <= io_din; seen[ri] <= 1'b1; end
      end else if (take_tram) begin
        busy <= 1'b1; r_i <= 4'd0; r_t <= ms; r_v <= {4'd0, t_last}; r_w <= t_cell;
        r_type <= 8'h19; r_val <= tram_din;
      end else if (emit_alive) begin
        busy <= 1'b1; r_i <= 4'd0; r_t <= ms; r_v <= {6'd0, vline}; r_type <= 8'h1F; r_val <= 8'h5A;
      end else if (emit_lost) begin
        busy <= 1'b1; r_i <= 4'd0; r_t <= ms; r_v <= {6'd0, vline}; r_type <= 8'h1E; r_val <= lost;
      end
    end else begin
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
