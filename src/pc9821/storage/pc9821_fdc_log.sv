// Floppy controller debug instrument (--dbg-fdc, DBG_FDC_EN): port accesses, the interrupt line and DMA programming go out on the debug UART as seven-byte records 0xA5, type 0x50-0x5F, 24-bit time in 10 us, a, b; decoder: tools/debug/decode_dbglog.py.
`default_nettype none
/* verilator lint_off PROCASSINIT */
module pc9821_fdc_log #(
    parameter integer LOG_CLK_HZ = 50_000_000
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        io_stb,
    input  wire        io_wr,
    input  wire [15:0] io_addr,
    input  wire [7:0]  io_data,
    input  wire        fdc_irq,
    input  wire [7:0]  fdc_state,
    output wire [7:0]  log_byte,
    output wire        log_we,
    input  wire        log_accept
);
  localparam integer TDIV = LOG_CLK_HZ / 100_000;
  reg [31:0] tdiv = 32'd0;
  reg [23:0] t = 24'd0;
  always @(posedge clk) begin
    if (tdiv == TDIV - 1) begin tdiv <= 32'd0; t <= t + 24'd1; end
    else tdiv <= tdiv + 32'd1;
  end

  wire p_data = (io_addr == 16'h0092) || (io_addr == 16'h00CA);
  wire p_msr  = (io_addr == 16'h0090) || (io_addr == 16'h00C8);
  reg  [2:0] ctl;
  always @* begin
    case (io_addr)
      16'h0094: ctl = 3'd0;  16'h00CC: ctl = 3'd1;  16'h00BE: ctl = 3'd2;
      16'h04BE: ctl = 3'd3;  16'h00BF: ctl = 3'd4;  default:  ctl = 3'd7;
    endcase
  end
  // Channel 2 (1 MB interface) and channel 3 (640K): NP2kai io/dmac.c dmac_o01/dmac_o03 `(port >> 2) & 3`, dmac_o21 `((port >> 1) + 1) & 3`.
  wire p_dmaw = (io_addr == 16'h0009) || (io_addr == 16'h000B) ||
                (io_addr == 16'h000D) || (io_addr == 16'h000F) ||
                ((io_addr[15:5] == 11'd0) && (io_addr[4] == 1'b1) && io_addr[0]) ||
                (io_addr == 16'h0023) || (io_addr == 16'h0025) || (io_addr == 16'h0029) || (io_addr == 16'h0439);
  wire p_dmar = (io_addr == 16'h0009) || (io_addr == 16'h000B) ||
                (io_addr == 16'h000D) || (io_addr == 16'h000F) || (io_addr == 16'h0011);

  reg  [7:0] msr_last = 8'h00;
  reg        msr_seen = 1'b0;
  reg  [7:0] msr_cnt  = 8'd0;
  wire msr_rd   = io_stb && !io_wr && p_msr;
  wire msr_new  = msr_rd && (!msr_seen || (io_data != msr_last));

  reg        e_want;
  reg  [7:0] e_type, e_a, e_b;
  always @* begin
    e_want = 1'b0; e_type = 8'h00; e_a = io_data; e_b = fdc_state;
    if (io_stb) begin
      if (p_data) begin
        e_want = 1'b1; e_type = io_wr ? 8'h50 : 8'h51;
      end else if (msr_new) begin
        e_want = 1'b1; e_type = 8'h52; e_b = msr_cnt;
      end else if (ctl != 3'd7) begin
        e_want = 1'b1; e_type = 8'h54; e_b = {!io_wr, 4'd0, ctl};
      end else if (io_wr && p_dmaw) begin
        e_want = 1'b1; e_type = 8'h55; e_a = io_addr[7:0]; e_b = io_data;
      end else if (!io_wr && p_dmar) begin
        e_want = 1'b1; e_type = 8'h56; e_a = io_addr[7:0]; e_b = io_data;
      end
    end
  end

  reg  irq_d = 1'b0;
  reg  q_irq = 1'b0;
  reg  q_lvl = 1'b0;
  reg  [7:0] q_st = 8'h00;
  wire irq_edge = (fdc_irq != irq_d);

  reg        p_alive = 1'b1;
  reg        rst_d = 1'b1;
  reg  [7:0] lost = 8'd0;
  reg        busy = 1'b0;
  reg  [2:0] r_i = 3'd0;
  reg  [7:0] r_type = 8'd0, r_a = 8'd0, r_b = 8'd0;
  reg [23:0] r_t = 24'd0;
  wire       room;
  reg  [7:0] r_byte;
  always @* begin
    case (r_i)
      3'd0: r_byte = 8'hA5;
      3'd1: r_byte = r_type;
      3'd2: r_byte = r_t[23:16];
      3'd3: r_byte = r_t[15:8];
      3'd4: r_byte = r_t[7:0];
      3'd5: r_byte = r_a;
      default: r_byte = r_b;
    endcase
  end

  wire take_e   = !busy && e_want && rst_n && room;
  wire take_q   = !busy && !take_e && q_irq && room;
  wire take_al  = !busy && !take_e && !take_q && p_alive && rst_n && room;
  wire take_lo  = !busy && !take_e && !take_q && !take_al && (lost != 8'd0) && room;
  wire drop_e   = e_want && rst_n && !take_e;
  wire drop_q   = irq_edge && q_irq && !take_q;
  wire [1:0] n_drop = {1'b0, drop_e} + {1'b0, drop_q};

  always @(posedge clk) begin
    rst_d <= rst_n;
    irq_d <= fdc_irq;
    if (msr_rd) begin
      msr_last <= io_data;
      msr_seen <= 1'b1;
      msr_cnt  <= msr_new ? 8'd0 : ((msr_cnt == 8'hFF) ? 8'hFF : msr_cnt + 8'd1);
    end
    if (irq_edge) begin q_irq <= 1'b1; q_lvl <= fdc_irq; q_st <= fdc_state; end
    else if (take_q) q_irq <= 1'b0;
    if (rst_n && !rst_d) p_alive <= 1'b1;
    else if (take_al) p_alive <= 1'b0;
    if (take_lo)
      lost <= {6'd0, n_drop};
    else if (n_drop != 2'd0)
      lost <= ((lost + {6'd0, n_drop}) < lost) ? 8'hFF : lost + {6'd0, n_drop};
    if (take_e) begin
      busy <= 1'b1; r_i <= 3'd0; r_t <= t; r_type <= e_type; r_a <= e_a; r_b <= e_b;
    end else if (take_q) begin
      busy <= 1'b1; r_i <= 3'd0; r_t <= t; r_type <= 8'h53; r_a <= {7'd0, q_lvl}; r_b <= q_st;
    end else if (take_al) begin
      busy <= 1'b1; r_i <= 3'd0; r_t <= t; r_type <= 8'h5F; r_a <= 8'h5A; r_b <= 8'h00;
    end else if (take_lo) begin
      busy <= 1'b1; r_i <= 3'd0; r_t <= t; r_type <= 8'h5E; r_a <= lost; r_b <= 8'h00;
    end else if (busy) begin
      r_i <= r_i + 3'd1;
      if (r_i == 3'd6) busy <= 1'b0;
    end
  end

  pc9821_dbg_ring #(.AW(11), .MAX_REC(16)) u_ring (
      .clk(clk), .push(busy), .din(r_byte), .room(room),
      .log_byte(log_byte), .log_we(log_we), .log_accept(log_accept));
endmodule
/* verilator lint_on PROCASSINIT */
`default_nettype wire
