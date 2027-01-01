// Debug UART transmitter with 512-byte M10K FIFO, reset banner ("z486 start\r\n"),
// and fixed-priority arbitration (banner > trace > watchdog).
//
// Port-group contract:
// 1. Clock / reset & parameters:
//    - Single clock `clk` at `SYS_CLOCK_HZ` Hz; synchronous active-high `reset`.
//    - Reset scope: `reset` synchronously clears the FIFO pointers/count, banner FSM
//      (`banner_active=1`, `banner_index=0`), `tx_wr`, and `tx_data`. The instantiated
//      `uart_tx_V2` transmitter has NO reset port and retains its internal shift/divider state
//      (`state`, `data`, `bitpos`, `tx_clkcnt`, `tx_r`) across `reset`, so an in-flight serial
//      frame finishes transmitting during/after a mid-stream reset.
//    - `SYS_CLOCK_HZ` (default 0): mandatory non-zero override; must satisfy `SYS_CLOCK_HZ >= BAUD_HZ`.
//    - `BAUD_HZ` (default 115200): serial baud rate in Hz (`BAUD_HZ > 0`).
//    - `FIFO_AW` (default 9): FIFO address width (`FIFO_AW >= 1`, depth `2^FIFO_AW` bytes).
//    - Elaboration guards reject invalid `SYS_CLOCK_HZ`, `BAUD_HZ`, or `FIFO_AW`.
// 2. Handshake:
//    - Reset banner: upon `reset` release, enqueues the 12-byte ASCII banner `"z486 start\r\n"`
//      (1 byte/cycle while FIFO has space) with highest priority, holding `trace_ready = 0` and
//      `wdg_accept = 0` throughout `reset` and banner enqueue.
//    - Fixed priority per cycle (at most 1 byte enqueued): `banner > trace_we > wdg_we`.
//    - `trace_ready` is high when `!reset && !banner_active && !fifo_full`; a byte on `trace_byte`
//      is accepted on `posedge clk` when `trace_we && trace_ready`.
//    - `wdg_accept` is high when `!reset && !banner_active && !trace_we && !fifo_full && wdg_we`,
//      confirming `wdg_byte` is latched on that `posedge clk`.
//    - `tx` is the 8N1 serial output driven by `uart_tx_V2` (idles high `1'b1` at power-up and
//      between frames; during a mid-frame `reset`, `tx` continues shifting the active frame until
//      its stop bit finishes).
// 3. Latency & mode asymmetry:
//    - Enqueue writes M10K in 1 cycle; dequeue performs a 1-cycle registered M10K read into
//      `uart_tx_V2` whenever `!tx_busy && !tx_wr && !fifo_empty`.
//    - `uart_tx_V2` uses a free-running baud divider (`floor(SYS_CLOCK_HZ / BAUD_HZ)` cycles/bit),
//      giving `1 .. floor(SYS_CLOCK_HZ / BAUD_HZ)` cycles from `tx_wr` to start-bit fall.
//    - Full back-pressure (`fifo_count == 2^FIFO_AW`) does not depend combinationally on `tx_busy`.
// 4. Packing & valid ranges:
//    - 8-bit unsigned bytes (`trace_byte[7:0]`, `wdg_byte[7:0]`), 8N1 LSB-first framing on `tx`.
//    - `fifo_count` spans `0 .. 2^FIFO_AW` (`FIFO_AW + 1` bits); coincident enqueue + dequeue
//      holds `fifo_count` unchanged and never targets the same M10K address.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_debug_uart #(
    parameter integer SYS_CLOCK_HZ = 0,
    parameter integer BAUD_HZ      = 115200,
    parameter integer FIFO_AW      = 9
) (
    input  wire       clk,
    input  wire       reset,
    input  wire       trace_we,
    input  wire [7:0] trace_byte,
    output wire       trace_ready,
    input  wire       wdg_we,
    input  wire [7:0] wdg_byte,
    output wire       wdg_accept,
    output wire       tx
);

  generate if ((BAUD_HZ <= 0) || (SYS_CLOCK_HZ < BAUD_HZ)) begin : g_bad_clock
    pc9821_debug_uart_requires_sys_clock_ge_baud u_err_clock ();
  end endgenerate
  generate if (FIFO_AW < 1) begin : g_bad_fifo_aw
    pc9821_debug_uart_requires_fifo_aw_ge_1 u_err_fifo_aw ();
  end endgenerate

  localparam integer AW_SAFE    = (FIFO_AW >= 1) ? FIFO_AW : 1;
  localparam integer FIFO_DEPTH = 1 << AW_SAFE;
  localparam [AW_SAFE:0]   FIFO_FULL_COUNT = (AW_SAFE + 1)'(FIFO_DEPTH);
  localparam [AW_SAFE:0]   CNT_ZERO        = {(AW_SAFE + 1){1'b0}};
  localparam [AW_SAFE:0]   CNT_ONE         = (AW_SAFE + 1)'(1);
  localparam [AW_SAFE-1:0] PTR_ZERO        = {AW_SAFE{1'b0}};
  localparam [AW_SAFE-1:0] PTR_ONE         = AW_SAFE'(1);
  localparam [3:0]         BANNER_LAST     = 4'd11;

  wire tx_busy;
  reg  [7:0] tx_data;
  reg        tx_wr;
  (* ramstyle = "M10K" *) reg [7:0] fifo [0:FIFO_DEPTH-1];
  reg  [AW_SAFE-1:0] fifo_wr;
  reg  [AW_SAFE-1:0] fifo_rd;
  reg  [AW_SAFE:0]   fifo_count;
  reg        banner_active;
  reg  [3:0] banner_index;

  wire fifo_full  = (fifo_count == FIFO_FULL_COUNT);
  wire fifo_empty = (fifo_count == CNT_ZERO);

  function automatic [7:0] banner_char(input [3:0] index);
    case (index)
      4'd0:    banner_char = "z";
      4'd1:    banner_char = "4";
      4'd2:    banner_char = "8";
      4'd3:    banner_char = "6";
      4'd4:    banner_char = " ";
      4'd5:    banner_char = "s";
      4'd6:    banner_char = "t";
      4'd7:    banner_char = "a";
      4'd8:    banner_char = "r";
      4'd9:    banner_char = "t";
      4'd10:   banner_char = 8'h0D;
      default: banner_char = 8'h0A;
    endcase
  endfunction

  wire       enq      = !reset && !fifo_full && (banner_active || trace_we || wdg_we);
  wire       deq      = !reset && !tx_busy && !tx_wr && !fifo_empty;
  wire [7:0] enq_byte = banner_active ? banner_char(banner_index) :
                        trace_we      ? trace_byte :
                                        wdg_byte;

  assign trace_ready = !reset && !fifo_full && !banner_active;
  assign wdg_accept  = !reset && wdg_we && !banner_active && !trace_we && !fifo_full;

  always @(posedge clk) begin
    if (reset) begin
      tx_data       <= 8'd0;
      tx_wr         <= 1'b0;
      fifo_wr       <= PTR_ZERO;
      fifo_rd       <= PTR_ZERO;
      fifo_count    <= CNT_ZERO;
      banner_active <= 1'b1;
      banner_index  <= 4'd0;
    end else begin
      tx_wr <= deq;

      if (deq) begin
        tx_data <= fifo[fifo_rd];
        fifo_rd <= fifo_rd + PTR_ONE;
      end

      if (enq) begin
        fifo[fifo_wr] <= enq_byte;
        fifo_wr       <= fifo_wr + PTR_ONE;
      end

      if (enq && banner_active) begin
        if (banner_index == BANNER_LAST)
          banner_active <= 1'b0;
        else
          banner_index <= banner_index + 4'd1;
      end

      case ({enq, deq})
        2'b10:   fifo_count <= fifo_count + CNT_ONE;
        2'b01:   fifo_count <= fifo_count - CNT_ONE;
        default: fifo_count <= fifo_count;
      endcase
    end
  end

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset) begin
      if (enq && fifo_full)
        $fatal(1, "pc9821_debug_uart: enqueue while FIFO full");
      if (deq && fifo_empty)
        $fatal(1, "pc9821_debug_uart: dequeue while FIFO empty");
      if (enq && deq && (fifo_wr == fifo_rd))
        $fatal(1, "pc9821_debug_uart: simultaneous enqueue/dequeue at same address %0d", fifo_wr);
      if (fifo_count > FIFO_FULL_COUNT)
        $fatal(1, "pc9821_debug_uart: fifo_count %0d exceeds depth %0d", fifo_count, FIFO_DEPTH);
    end
  end
  // synthesis translate_on

  uart_tx_V2 #(
      .SYS_CLOCK_HZ(SYS_CLOCK_HZ),
      .uart_freq   (BAUD_HZ)
  ) u_tx (
      .clk    (clk),
      .din    (tx_data),
      .wr_en  (tx_wr),
      .tx_busy(tx_busy),
      .tx_p   (tx)
  );

endmodule

`default_nettype wire
