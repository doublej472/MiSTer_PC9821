// PEGC packed 256-colour scanout: the line fetch, a ping-pong line buffer and the byte select. The address is {page,
// GDC line base[14:0], 3'b000} (MAME pc9821.cpp:112 `((base_address << 1) + (rel_y) * (pitch << pitch_shift)`).
// Page = GDC2 SCROLL bit 14 (NP2kai vram/makegrex.c:204, :247) XOR port 0xA4, forced 0 while FF2 0x68 is set (MAME
// pc9821.cpp:97 `BIT(m_ex_video_ff[0x68 >> 1], 0) ? 0`). NP2kai drops the 0xA4 term (makegrex.c:294-295); a real
// Xe10 shows full frames under DOOM's flip. Rows are copied directly in a 200-line mode too (MAME pc9821.cpp:100-123,
// qemu pc98-vga.c:4422-4438).
//
// Port-group contract:
// 1. Clock/Reset: single clock clk, active-high synchronous reset.
// 2. Handshake:
//    - Scan control: rising-edge-detected scan_line_tick and scan_enable (scan_arm);
//      if a burst is in flight on trigger, restart_pend defers the new line until
//      burst_idle && !mem_valid.
//    - Pixel readout (line_rd_addr, line_rd_sel, dot_in_col, dot_ce, line_rd_act ->
//      packed_idx): synchronous 1-cycle M10K read with sequential prefetch on dot_ce
//      (dot_in_col[1:0]==3 prefetches the next 4-pixel dword; dot_in_col==7 &&
//      line_rd_act prefetches line_rd_addr+1). dot_ce MUST NOT pulse on consecutive
//      clk cycles (clk_sys > 2 * pixel_clk, enforced by sim-only $fatal).
//    - Memory read-only burst port (mem_word_addr, mem_valid, mem_burst, mem_ready,
//      mem_dout, mem_resp_valid): valid/ready burst master; mem_burst is in 32-bit
//      dword units (nominal BURST_LEN=10, split at the 512 KiB wrap boundary).
//      Downstream returns exactly mem_burst beats of mem_resp_valid + mem_dout.
// 3. Latency & mode asymmetry:
//    - Fetches LINE_WORDS (160) dwords per scanline into a ping-pong M10K buffer;
//      line_sel/wr_sel swap on restart only when the previous line finished.
//    - line_ready is sticky once a full 160-dword line completes while scan_enable=1,
//      and clears synchronously whenever scan_enable=0.
//    - packed_idx slices the 1-cycle registered M10K word by dot_in_col[1:0].
// 4. Packing & valid ranges:
//    - line_rd_addr: 0..LINE_RD_MAX (126, asserted).
//    - mem_word_addr[16:0]: 17-bit dword address over 512 KiB (0..17'h1FFFF), always
//      even-dword aligned (off_dw[0]==0 when mem_valid, asserted via sim-only
//      $fatal); bursts never cross 18'h20000 (asserted).
//    - packed_idx[7:0]: 8-bit palette index (4 packed pixels per dword, LSB leftmost).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_pegc_scan (
    input  wire        clk,
    input  wire        reset,

    input  wire        scan_enable,
    input  wire        scan_line_tick,
    input  wire        scan_page,
    input  wire        page_force_zero,
    input  wire        scan_walk_page,
    input  wire [14:0] scan_line_base,
    input  wire [6:0]  line_rd_addr,
    input  wire        line_rd_sel,
    input  wire [2:0]  dot_in_col,
    input  wire        dot_ce,
    input  wire        line_rd_act,
    output wire [7:0]  packed_idx,
    output wire        line_sel,
    output wire        line_ready,

    // Read-only burst port over the 512 KiB PEGC packed store (17-bit dword address)
    output wire [16:0] mem_word_addr,
    output wire        mem_valid,
    output wire  [3:0] mem_burst,
    input  wire        mem_ready,
    input  wire [31:0] mem_dout,
    input  wire        mem_resp_valid
);

  localparam [8:0] LINE_WORDS = 9'd160;
  localparam [3:0] BURST_LEN  = 4'd10;
  localparam [6:0] LINE_RD_MAX = 7'd126;
  // Wraps at 512 KiB (NP2kai vram/makegrex.c grphput_all; MAME pc9821.cpp:104-113).

  (* ramstyle = "M10K" *) reg [31:0] lbuf [0:511];

  reg  [8:0]  fetch_w;
  reg         fetch_active;
  /* verilator lint_off UNUSEDSIGNAL */
  reg  [18:0] line_base_q;
  /* verilator lint_on UNUSEDSIGNAL */
  reg  [18:0] line_base_next;
  reg         restart_pend;
  reg         req_inflight;
  reg  [3:0]  beats_left;
  reg  [3:0]  split_rest;
  reg  [8:0]  wr_idx;
  reg         wr_sel;
  reg         line_sel_r;
  reg         line_ready_r;
  reg         scan_tick_d;
  reg         scan_enable_d;

  wire scan_tick = scan_line_tick & ~scan_tick_d;
  wire scan_arm  = scan_enable & ~scan_enable_d;

  wire burst_idle = !req_inflight && (beats_left == 4'd0);
  wire prev_done = !fetch_active;
  wire [18:0] line_base_new = {scan_walk_page ^ (page_force_zero ? 1'b0 : scan_page),
                               scan_line_base, 3'b000};
  wire req_open = fetch_active && (fetch_w < LINE_WORDS) && !req_inflight;
  reg  req_held;
  assign mem_valid      = req_open && (!restart_pend || req_held);
  wire restart_now = (scan_tick || scan_arm || restart_pend) && burst_idle && !mem_valid;

  wire [16:0] off_dw    = line_base_q[18:2] + {8'd0, fetch_w};
  wire        wrap_cut  = &off_dw[16:3];
  wire [3:0]  to_end    = 4'd0 - off_dw[3:0];
  wire [3:0]  burst_len = (split_rest != 4'd0) ? split_rest :
                          wrap_cut             ? to_end     : BURST_LEN;

  assign mem_word_addr = off_dw;
  assign mem_burst     = burst_len;

  always @(posedge clk) begin
    if (reset) begin
      fetch_w       <= 9'd0;
      fetch_active  <= 1'b0;
      line_base_q   <= 19'd0;
      line_base_next <= 19'd0;
      restart_pend  <= 1'b0;
      req_inflight  <= 1'b0;
      beats_left    <= 4'd0;
      split_rest    <= 4'd0;
      wr_idx        <= 9'd0;
      wr_sel        <= 1'b0;
      line_sel_r    <= 1'b0;
      line_ready_r  <= 1'b0;
      scan_tick_d   <= 1'b0;
      scan_enable_d <= 1'b0;
      req_held      <= 1'b0;
    end else begin
      req_held      <= mem_valid && !mem_ready;
      scan_tick_d   <= scan_line_tick;
      scan_enable_d <= scan_enable;

      line_ready_r <= scan_enable &&
                      (line_ready_r ||
                       (mem_resp_valid && (beats_left == 4'd1) && (wr_idx == LINE_WORDS - 9'd1)));

      if (restart_now) begin
        if (prev_done) begin
          line_sel_r <= ~line_sel_r;
          wr_sel     <= line_sel_r;
        end
        line_base_q  <= restart_pend && !(scan_tick || scan_arm) ? line_base_next
                                                                : line_base_new;
        fetch_w      <= 9'd0;
        split_rest   <= 4'd0;
        wr_idx       <= 9'd0;
        fetch_active <= scan_enable;
        restart_pend <= 1'b0;
      end else if (scan_tick || scan_arm) begin
        restart_pend   <= 1'b1;
        line_base_next <= line_base_new;
      end

      if (mem_valid && mem_ready) begin
        fetch_w      <= fetch_w + {5'd0, burst_len};
        req_inflight <= 1'b1;
        beats_left   <= burst_len;
        split_rest   <= wrap_cut ? (BURST_LEN - to_end) : 4'd0;
      end
      if (mem_resp_valid && (beats_left != 4'd0)) begin
        lbuf[{wr_sel, wr_idx[7:0]}] <= mem_dout;
        wr_idx <= wr_idx + 9'd1;
        if ((beats_left == 4'd1) && (wr_idx == LINE_WORDS - 9'd1)) begin
          fetch_active <= 1'b0;
        end
        if (beats_left == 4'd1) req_inflight <= 1'b0;
        beats_left <= beats_left - 4'd1;
      end
    end
  end
  // synthesis translate_off
  always @(posedge clk)
    if (!reset && !scan_enable_d && line_ready_r)
      $fatal(1, "pc9821_pegc_scan: line_ready asserted while scan_enable was low");
  // synthesis translate_on

  wire        grp_adv = dot_ce && (dot_in_col[1:0] == 2'd3);
  wire        dot2_rd = grp_adv ? ~dot_in_col[2] : dot_in_col[2];
  wire        col_adv = grp_adv && (dot_in_col == 3'd7) && line_rd_act;
  wire [6:0]  col_rd  = line_rd_addr + (col_adv ? 7'd1 : 7'd0);
  wire [8:0]  rd_addr = {line_rd_sel, col_rd, dot2_rd};
  reg [31:0] rd_d;
  always @(posedge clk) begin
    rd_d <= lbuf[rd_addr];
  end
  assign packed_idx = rd_d[dot_in_col[1:0]*8 +: 8];

  // synthesis translate_off
  reg dot_ce_prev_q;
  initial dot_ce_prev_q = 1'b0;
  always @(posedge clk) begin
    if (reset) dot_ce_prev_q <= 1'b0;
    else begin
      if (dot_ce && dot_ce_prev_q)
        $fatal(1, "pc9821_pegc_scan: consecutive dot_ce pulses violate clk_sys > 2 * pixel_clk contract");
      dot_ce_prev_q <= dot_ce;
    end
    if (line_rd_addr > LINE_RD_MAX)
      $fatal(1, "pc9821_pegc_scan: line_rd_addr %0d outside LINE_RD_MAX", line_rd_addr);
    if (!reset && mem_valid && off_dw[0])
      $fatal(1, "pc9821_pegc_scan: burst at odd dword %0d violates 64-bit alignment contract", off_dw);
    if (mem_valid && ({1'b0, off_dw} + {13'd0, burst_len}) > 18'h20000)
      $fatal(1, "pc9821_pegc_scan: burst at dword %0d len %0d crosses the 512 KiB store end", off_dw, burst_len);
  end
  // synthesis translate_on
  assign line_sel   = line_sel_r;
  assign line_ready = line_ready_r;

endmodule

`default_nettype wire
