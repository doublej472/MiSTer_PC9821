// Resetless 8N1 UART transmitter.
//
// Port-group contract:
//   1. Clock / reset: single clock `clk` at `SYS_CLOCK_HZ` Hz. Resetless: internal registers power up
//      idle (`tx_p = 1'b1`, `tx_busy = 1'b0`, `state = STATE_IDLE`, `tx_clkcnt = 0`).
//   2. Handshake: `wr_en` is a 1-cycle strobe sampled only while `!tx_busy` (`STATE_IDLE`); any `wr_en`
//      asserted while `tx_busy` is high is silently dropped (not latched). `din` is latched on acceptance.
//   3. Latency / mode asymmetry: free-running baud divider (`tx_clk` every `TX_CLK_MAX + 1` cycles, where
//      `TX_CLK_MAX = floor(SYS_CLOCK_HZ / uart_freq) - 1`), giving `1 .. TX_CLK_MAX + 1` cycles of start-bit
//      jitter after `wr_en` accept. Early `tx_busy` drop: `tx_busy` falls at the start of the stop bit
//      (`STATE_STOP -> STATE_IDLE` as `tx_p <= 1'b1`); a back-to-back `wr_en` on that cycle enters
//      `STATE_START` and waits for the next `tx_clk`, preserving the full 1-bit stop period.
//   4. Packing / valid ranges: 8N1 framing (1 start bit low, 8 data bits LSB-first `din[0]`..`din[7]`,
//      1 stop bit high, idle high). Requires `uart_freq > 0` and `SYS_CLOCK_HZ >= uart_freq` (enforced
//      by elaboration guard).

`timescale 1ns / 1ps
`default_nettype none

module uart_tx_V2 #(
    parameter SYS_CLOCK_HZ = 0,
    parameter uart_freq    = 115200
) (
    input  wire       clk,
    input  wire [7:0] din,
    input  wire       wr_en,
    output wire       tx_busy,

    output wire       tx_p
);

  // On an internal register: Quartus ignores a power-up value on an output port (AGENTS.md).
  /* verilator lint_off PROCASSINIT */ // power-up idle high on resetless UART transmitter
  reg tx_r = 1'b1;
  /* verilator lint_on PROCASSINIT */
  assign tx_p = tx_r;

  localparam STATE_IDLE   = 2'b00;
  localparam STATE_START  = 2'b01;
  localparam STATE_DATA   = 2'b10;
  localparam STATE_STOP   = 2'b11;

  /* verilator lint_off PROCASSINIT */ // power-up idle state on resetless UART transmitter
  reg [7:0] data= 8'h00;
  reg [2:0] bitpos= 3'h0;
  reg [1:0] state= STATE_IDLE;
  /* verilator lint_on PROCASSINIT */

  wire tx_clk;

  generate if ((uart_freq <= 0) || (SYS_CLOCK_HZ < uart_freq)) begin : g_bad_clock
    uart_tx_V2_needs_sys_clock_ge_uart_freq bad_clock ();
  end endgenerate

  localparam integer TX_CLK_MAX = ((uart_freq > 0) && (SYS_CLOCK_HZ >= uart_freq)) ? ((SYS_CLOCK_HZ / uart_freq) - 1) : 0;

  // At least one bit, where $clog2 would return 0.
  localparam integer TX_CLK_BITS = ($clog2(TX_CLK_MAX + 1) < 1) ? 1 : $clog2(TX_CLK_MAX + 1);

  reg[TX_CLK_BITS-1:0] tx_clkcnt;

  assign tx_clk = (tx_clkcnt == {TX_CLK_BITS{1'b0}});

  initial tx_clkcnt = {TX_CLK_BITS{1'b0}};

  always @(posedge clk) begin
    if (tx_clkcnt >= TX_CLK_MAX[TX_CLK_BITS-1:0])
      tx_clkcnt <= {TX_CLK_BITS{1'b0}};
    else
      tx_clkcnt <= tx_clkcnt + {{(TX_CLK_BITS-1){1'b0}}, 1'b1};
  end


  always @(posedge clk) begin
    case (state)
      STATE_IDLE: begin
        if (wr_en) begin
          state <= STATE_START;
          data <= din;
          bitpos <= 3'h0;
        end
      end
      STATE_START: begin
        if (tx_clk) begin
          tx_r <= 1'b0;
          state <= STATE_DATA;
        end
      end
      STATE_DATA: begin
        if (tx_clk) begin
          if (bitpos == 3'h7)
            state <= STATE_STOP;
          else
            bitpos <= bitpos + 3'h1;
          tx_r <= data[bitpos];
        end
      end
      STATE_STOP: begin
        if (tx_clk) begin
          tx_r <= 1'b1;
          state <= STATE_IDLE;
        end
      end
      default: begin
        tx_r <= 1'b1;
        state <= STATE_IDLE;
      end
    endcase
  end

  assign tx_busy = (state != STATE_IDLE);

endmodule

`default_nettype wire
