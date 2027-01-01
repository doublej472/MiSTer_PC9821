// Logs floppy controller port accesses, interrupt edges, and DMA setup to the debug log stream (--dbg-fdc).
// Record decoder: tools/debug/decode_dbglog.py.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain; `SYS_CLOCK_HZ >= 100_000` (default `0`, enforced at elaboration so the
//      10 us timestamp divider `TDIV = SYS_CLOCK_HZ / 100_000 >= 1` and `TDIV - 1` cannot underflow).
//    - Active-low synchronous `rst_n`: while `!rst_n`, new I/O (`take_e`), queued-IRQ (`take_q`), ALIVE
//      (`take_al`), and LOST (`take_lo`) record starts and drop accounting are suppressed, while the 10 us
//      timestamp counter `t`, MSR deduplication state, queued IRQ latch `q_irq`, ring buffer, and any
//      in-progress 7-byte serialization continue running. Rising `rst_n` arms a fresh `0x5F` ALIVE record
//      ahead of any deferred `0x5E` LOST record.
// 2. Handshake:
//    - Tap inputs (`io_stb`, `io_wr`, `io_addr[15:0]`, `io_data[7:0]`, `fdc_irq`, `fdc_state[7:0]`): `io_stb`
//      is a 1-cycle strobe with `io_wr`, `io_addr`, and `io_data` (write data when `io_wr = 1`, read return
//      byte when `io_wr = 0`) valid on the same `posedge clk`. `fdc_irq` is sampled every cycle for level
//      changes; `fdc_state` is sampled on `io_stb` or `fdc_irq` edges.
//    - Stream output (`log_byte[7:0]`, `log_we`, `log_accept`): valid/accept byte stream backed by an internal
//      2 KiB ring (`AW = 11`, `MAX_REC = 16`). `log_byte` is valid whenever `log_we == 1` and advances on
//      `posedge clk` when `log_accept == 1`.
// 3. Latency & Mode Asymmetry:
//    - Each accepted event serializes a 7-byte record (`0xA5, type, t[23:16], t[15:8], t[7:0], a, b`) into the
//      internal ring over 7 cycles (`busy` high). Priority when idle with ring room: I/O > queued IRQ > ALIVE >
//      LOST. While `busy` or `!room`, I/O events drop into saturating 8-bit `lost` (emitted as `0x5E`); one
//      `fdc_irq` edge queues in `q_irq` and a second edge before drain increments `lost`.
//    - MSR reads (`0x0090`/`0x00C8`) are deduplicated: identical consecutive values increment saturating
//      `msr_cnt` without emitting; a changed value emits `0x52` with the prior repeat count in `b`.
// 4. Packing & Valid Ranges:
//    - Logged `io_addr[15:0]`: data `0x0092`/`0x00CA` (`0x50` wr / `0x51` rd), MSR `0x0090`/`0x00C8` (`0x52`),
//      control `0x0094`/`0x00CC`/`0x00BE`/`0x04BE`/`0x00BF` (`0x54`, `b = {!io_wr, 4'd0, ctl[2:0]}`, `ctl=0..4`),
//      DMA ch2/ch3 writes (`0x55`) and reads (`0x56`); all other addresses are ignored.
//    - Special records: `0x53` IRQ edge (`a = {7'd0, level}`, `b = fdc_state`), `0x5E` LOST (`a = lost`,
//      `b = 0`), `0x5F` ALIVE (`a = 0x5A`, `b = 0`).
//    - Timestamp `t[23:0]`: free-running 10 us tick (`SYS_CLOCK_HZ / 100_000` cycles per tick).
`timescale 1ns / 1ps
`default_nettype none
module pc9821_fdc_log #(
    parameter integer SYS_CLOCK_HZ = 0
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
  localparam integer SYS_CLOCK_MIN_HZ = 100_000;
  localparam bit     BAD_SYSCLK       = (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ);
  generate
    if (BAD_SYSCLK) begin : g_bad_sys_clock_hz
      pc9821_fdc_log_requires_sys_clock_hz_ge_100khz u_err ();
    end
  endgenerate
  localparam integer TDIV = BAD_SYSCLK ? 1 : (SYS_CLOCK_HZ / 100_000);
  /* verilator lint_off PROCASSINIT */
  reg [31:0] tdiv = 32'd0;
  reg [23:0] t = 24'd0;
  /* verilator lint_on PROCASSINIT */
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
  // DMA channels 2 and 3 (NP2kai io/dmac.c dmac_o01, dmac_o03, dmac_o21).
  wire p_dmaw = (io_addr == 16'h0009) || (io_addr == 16'h000B) ||
                (io_addr == 16'h000D) || (io_addr == 16'h000F) ||
                ((io_addr[15:5] == 11'd0) && (io_addr[4] == 1'b1) && io_addr[0]) ||
                (io_addr == 16'h0023) || (io_addr == 16'h0025) || (io_addr == 16'h0029) || (io_addr == 16'h0439);
  wire p_dmar = (io_addr == 16'h0009) || (io_addr == 16'h000B) ||
                (io_addr == 16'h000D) || (io_addr == 16'h000F) || (io_addr == 16'h0011);

  /* verilator lint_off PROCASSINIT */
  reg  [7:0] msr_last = 8'h00;
  reg        msr_seen = 1'b0;
  reg  [7:0] msr_cnt  = 8'd0;
  /* verilator lint_on PROCASSINIT */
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

  /* verilator lint_off PROCASSINIT */
  reg  irq_d = 1'b0;
  reg  q_irq = 1'b0;
  reg  q_lvl = 1'b0;
  reg  [7:0] q_st = 8'h00;
  /* verilator lint_on PROCASSINIT */
  wire irq_edge = (fdc_irq != irq_d);

  /* verilator lint_off PROCASSINIT */
  reg        p_alive = 1'b1;
  reg        rst_d = 1'b1;
  reg  [7:0] lost = 8'd0;
  reg        busy = 1'b0;
  reg  [2:0] r_i = 3'd0;
  reg  [7:0] r_type = 8'd0, r_a = 8'd0, r_b = 8'd0;
  reg [23:0] r_t = 24'd0;
  /* verilator lint_on PROCASSINIT */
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

  wire rst_rise   = rst_n && !rst_d;
  wire alive_want = p_alive || rst_rise;
  wire take_e   = !busy && e_want && rst_n && room;
  wire take_q   = !busy && !take_e && q_irq && rst_n && room;
  wire take_al  = !busy && !take_e && !take_q && alive_want && rst_n && room;
  wire take_lo  = !busy && !take_e && !take_q && !take_al && (lost != 8'd0) && rst_n && room;
  wire drop_e   = e_want && rst_n && !take_e;
  wire drop_q   = irq_edge && q_irq && rst_n && !take_q;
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
    p_alive <= take_al ? 1'b0 : (p_alive || rst_rise);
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
`default_nettype wire
