// SPAN: z486_mister.sv | wire debug_uart_fifo_full | debug_uart_banner_index == debug_uart_fifo_rd[4:0]
// PLANT: (debug_uart_banner_index == debug_uart_fifo_rd[4:0]) => (debug_uart_banner_index == debug_uart_fifo_rd[5:1])
// PLANT: wire debug_uart_fifo_full  = DBG_FIFO_EN && (debug_uart_fifo_count == 10'd512); => wire debug_uart_fifo_full  = !DBG_FIFO_EN;
// Equivalence: z486_mister's debug-UART FIFO with every source off (DBG_FIFO_EN 0: TRACE_EN, PERF_LOG_EN and
// DBG_UART_EN 0, so trace_we and core_dbg_uart_we are 0 and only the 12-byte reset banner is queued) takes the
// same enqueue and dequeue decisions from banner_index == fifo_rd[4:0] as from the 10-bit fifo_count it no
// longer reads. The invariant (count = banner_index - fifo_rd[4:0], at most 12 queued) holds after a reset and
// is proven inductive over the transcribed clocked block.
module m(
    input        act, input [4:0] bi, input [8:0] rd, input [9:0] cnt, input wr, input rst_d,
    input        busy, input rst,
    output       mismatch);
  localparam DBG_FIFO_EN = 1'b0;
  wire [9:0] debug_uart_fifo_count   = cnt;
  wire [4:0] debug_uart_banner_index = bi;
  wire [8:0] debug_uart_fifo_rd      = rd;
  // SPAN-HERE

  wire enq_o = act && (cnt != 10'd512);
  wire deq_o = !busy && !wr && (cnt != 10'd0);
  wire enq_n = act && !debug_uart_fifo_full;
  wire deq_n = !busy && !wr && !debug_uart_fifo_empty;

  function inv(input a, input [4:0] b, input [4:0] r, input [9:0] c, input d);
    inv = (c == {5'd0, b} - {5'd0, r}) && (r <= b) && (b <= 5'd12) && (!a || b <= 5'd11) &&
          (!d || (b == 5'd0 && r == 5'd0 && !a));
  endfunction

  // The clocked block (rst_top[T_UART] = rst), with the pre-change enqueue/dequeue.
  wire       act_n = rst ? 1'b0 : (enq_o && act && bi == 5'd11) ? 1'b0 : rst_d ? 1'b1 : act;
  wire [4:0] bi_n  = rst ? 5'd0 : (enq_o && act) ? bi + 5'd1 : rst_d ? 5'd0 : bi;
  wire [8:0] rd_n  = rst ? 9'd0 : deq_o ? rd + 9'd1 : rd;
  wire [9:0] cnt_n = rst ? 10'd0 : (enq_o && !deq_o) ? cnt + 10'd1 : (!enq_o && deq_o) ? cnt - 10'd1 : cnt;
  wire       rst_d_n = rst;

  assign mismatch = inv(act, bi, rd[4:0], cnt, rst_d) &&
                    ((enq_o != enq_n) || (deq_o != deq_n) || !inv(act_n, bi_n, rd_n[4:0], cnt_n, rst_d_n));
endmodule
