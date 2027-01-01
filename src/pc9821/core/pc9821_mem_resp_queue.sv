// Port-0 SDRAM owner arbiter, 4-entry read response-route FIFO, firmware shadow dirty latch,
// local 4-beat open-bus line fill generator, and CPU/DMA request/response multiplexers.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single clock clk, active-high synchronous reset.
//    - cpu_reset_n (active-low) clears the local 4-beat open-bus line fill and marks all queued
//      and newly accepted non-DMA reads in the response FIFO for silent drop (rt_drop).
//    - soft_reboot clears fw_shadow_dirty synchronously (sim-asserted mutually exclusive with
//      fw_shadow_set).
//    - Parameter GATHER_K must satisfy 1 <= GATHER_K <= sdram_pkg::GATHER_MAX (elaboration-guarded).
// 2. Handshake & port groups:
//    - Port-0 owner arbitration (OWN_LOAD > OWN_DMA > OWN_MAP) locks the winning owner across
//      stall cycles (mem_valid && !mem_ready) so an in-progress presentation never moves mid-wait.
//    - Response FIFO holds up to 3 outstanding backend reads (rt_full asserts at depth 3 unless
//      the head entry retires on the same cycle); each accepted read pushes its beat count
//      (1..MEM_RD_BURST_MAX), DMA-owner tag, and drop flag. Both OWN_DMA and OWN_MAP reads are
//      gated with !rt_full on mem_valid, dma_ready (via backend_accept), and map_slot_ready.
//    - Storebuf passthrough drop/busy signals: buf_pass_orphaned marks an accepted non-DMA read
//      for silent drop so a cancelled passthrough never delivers stale beats to the CPU;
//      buf_pass_locked feeds cpu_mem_busy.
//    - Shared mem_resp_valid is qualified by !loader_owns && map_accepted for CPU responses, and
//      by !loader_owns && !rt_empty && rt_head_dma for DMA responses.
//    - cpu_mem_busy aggregates all CPU-owned in-flight work: buf_pass_locked, non-empty CPU read
//      queue (rt_cpu_cnt != 0), win_cpu_busy, GVRAM arbiter busy while not GDC-owned
//      (gvr_arb_busy && !gvr_gdc_own), PEGC busy while not DMA-owned (!peg_idle && !peg_dma_q),
//      and map_line_active_r.
//    - Firmware shadow lifecycle: fw_shadow_dirty latches 1 when either a CPU top-window shadow
//      store (fw_shadow_store && map_valid && map_ready) or a DMA top-window shadow store
//      (dma_fw_store && dma_owns && backend_accept) commits, and clears on reset || soft_reboot.
//    - map_peg_store is an assertion-only input used solely by the sim-only port-0 exclusivity
//      check to exempt posted PEGC stores accepted by the store buffer while loader_owns is high.
// 3. Mode asymmetry:
//    - Back-to-back reads and coincident push+pop (rt_wr/rt_rd advance, rt_cpu_cnt +/-1,
//      head_cpu_r next-state) are merged explicitly in one cycle (R4).
//    - Local open-bus line fills (map_local_line_accept) synthesize 4 consecutive 0xFFFF_FFFF
//      beats on cpu_resp_valid/cpu_dout without touching port 0. While map_line_active_r is high,
//      cpu_ready is masked low and callers must not re-assert map_local_line_accept (sim `$fatal`).
//    - DMA response mux selects vis_rdata (GVRAM), {4{dma_tv_dout}} (TRAM/CG byte replicated
//      across all four lanes), shared peg_cpu_dout (PEGC register window), 32'hFFFF_FFFF (null/
//      open-bus), or mem_dout (SDRAM backend).
// 4. Packing & valid ranges:
//    - Backend reads: mem_burstcount <= MEM_RD_BURST_MAX (4); burstcount 0 encodes 1 dword.
//    - Backend writes: non-gather mem_burstcount <= MEM_WR_BURST_MAX (2); gather writes carry
//      mem_gath=1 with 1 <= mem_burstcount <= GATHER_K.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_mem_resp_queue #(
    parameter integer GATHER_K = 4
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        cpu_reset_n,
    input  wire        soft_reboot,

    input  wire        load_valid,
    input  wire        rom_ready,
    input  wire        load_write,
    input  wire [31:0] load_addr,
    input  wire [31:0] load_din,
    input  wire [3:0]  load_be,
    input  wire [7:0]  load_burstcount,
    output wire        loader_owns,
    output wire        load_ready,

    input  wire        dma_valid_be,
    input  wire        dma_write,
    input  wire [31:0] dma_be_addr,
    input  wire [31:0] dma_din,
    input  wire [3:0]  dma_be,
    input  wire        dma_fw_store,
    input  wire        dma_gv_ready,
    input  wire        dma_tv_ready,
    input  wire        dma_pr_ready,
    input  wire        dma_nl_ready,
    input  wire        dma_gv_resp,
    input  wire        dma_tv_resp,
    input  wire        dma_pr_resp,
    input  wire        dma_nl_resp_q,
    input  wire [31:0] vis_rdata,
    input  wire [7:0]  dma_tv_dout,
    input  wire [31:0] peg_cpu_dout,

    input  wire        buf_mem_valid,
    input  wire        buf_mem_write,
    input  wire [31:0] buf_mem_addr,
    input  wire [31:0] buf_mem_din,
    input  wire [31:0] buf_mem_din_hi,
    input  wire [3:0]  buf_mem_be,
    input  wire [7:0]  buf_mem_burstcount,
    input  wire        buf_mem_gath,
    input  wire [sdram_pkg::GATH_EXTRA_W-1:0] buf_mem_gath_extra,
    input  wire        buf_pass_locked,
    input  wire        buf_pass_orphaned,

    input  wire        map_valid,
    input  wire        map_ready,
    /* verilator lint_off UNUSEDSIGNAL */
    // Used by the sim-only port-0 exclusivity assertion below.
    input  wire        map_peg_store,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        map_cpu_valid,
    input  wire        map_cpu_ready,
    input  wire        map_local_line_accept,
    input  wire        fw_shadow_store,

    input  wire        win_cpu_ready,
    input  wire        win_cpu_resp_valid,
    input  wire [31:0] win_cpu_dout,
    input  wire        win_cpu_line_word_valid,
    input  wire [31:0] win_cpu_line_word,
    input  wire        win_cpu_busy,
    input  wire        open_cpu_ready,
    input  wire        open_cpu_resp_valid,
    input  wire [31:0] open_cpu_dout,
    input  wire        gvram_select,
    input  wire        gvram_cpu_ready,
    input  wire        gvram_cpu_resp_valid,
    input  wire [31:0] gvram_cpu_dout,
    input  wire        gvram_cpu_line_word_valid,
    input  wire [31:0] gvram_cpu_line_word,
    input  wire        gvr_arb_busy,
    input  wire        gvr_gdc_own,
    input  wire        peg_reg_select,
    input  wire        peg_cpu_ready,
    input  wire        peg_cpu_resp_valid,
    input  wire        peg_idle,
    input  wire        peg_dma_q,

    output wire        map_slot_ready,
    output wire        rt_full,
    output wire        rt_empty,
    output wire        map_accepted,
    output wire        map_cpu_resp_valid,
    output wire        fw_shadow_dirty,
    output wire        owner_is_load,
    output wire        owner_is_dma,
    output wire        owner_is_map,
    output wire        rt_head_dma,
    output wire        map_line_active,

    output wire        cpu_ready,
    output wire        cpu_resp_valid,
    output wire [31:0] cpu_dout,
    output wire        cpu_mem_busy,

    output wire        dma_ready,
    output wire        dma_resp_valid,
    output wire [31:0] dma_dout,

    output wire [31:0] mem_addr,
    output wire [31:0] mem_din,
    output wire [31:0] mem_din_hi,
    output wire        mem_gath,
    output wire [sdram_pkg::GATH_EXTRA_W-1:0] mem_gath_extra,
    output wire [3:0]  mem_be,
    output wire [7:0]  mem_burstcount,
    output wire        mem_valid,
    output wire        mem_write,
    input  wire        mem_ready,
    input  wire        mem_resp_valid,
    input  wire [31:0] mem_dout
);

  generate
    if ((GATHER_K < 1) || (GATHER_K > sdram_pkg::GATHER_MAX)) begin : g_bad_gather_k
      pc9821_mem_resp_queue_invalid_gather_k u_err ();
    end
  endgenerate

  assign loader_owns = load_valid || !rom_ready;

  // The response-route queue counts a read's beats in 3 bits (rt_owed): z486's line fill is 4 dwords,
  // every other backend read is 1 (the loader, the DMA byte, the font reader's 8 rides fmem_*).
  localparam [7:0] MEM_RD_BURST_MAX = 8'd4;
  // A backend write is one dword (burstcount 0 or 1), the PEGC store buffer's two-dword pair drain
  // (src/memory/sdram.v: a count of 2 is port 0's pair) or a gather of 1..GATHER_K entries (mem_gath).
  localparam [7:0] MEM_WR_BURST_MAX = 8'd2;

  localparam [1:0] OWN_LOAD = 2'd0, OWN_DMA = 2'd1, OWN_MAP = 2'd2;

  reg  [2:0] rt_beats [0:3];
  reg  [3:0] rt_dma;
  reg  [3:0] rt_drop;
  reg  [2:0] rt_wr, rt_rd;
  reg  [2:0] rt_left;
  reg  [2:0] rt_cpu_cnt;
  reg        head_cpu_r;
  reg        fw_shadow_dirty_r;

  wire [1:0] owner_fresh = loader_owns ? OWN_LOAD
                         : (dma_valid_be ? OWN_DMA : OWN_MAP);
  reg  [1:0] owner_r;
  reg        owner_locked;
  wire [1:0] owner_sel = owner_locked ? owner_r : owner_fresh;
  assign owner_is_load = (owner_sel == OWN_LOAD);
  assign owner_is_dma  = (owner_sel == OWN_DMA);
  assign owner_is_map  = (owner_sel == OWN_MAP);

  always @(posedge clk) begin
    if (reset) begin
      owner_locked <= 1'b0;
      owner_r      <= OWN_MAP;
    end else if (mem_ready || !mem_valid) begin
      owner_locked <= 1'b0;
    end else if (!owner_locked) begin
      owner_locked <= 1'b1;
      owner_r      <= owner_fresh;
    end
  end

  assign load_ready      = mem_ready && owner_is_load;
  wire   dma_owns        = owner_is_dma;
  wire   map_rd_ok       = buf_mem_write || !rt_full;
  assign map_slot_ready  = mem_ready && owner_is_map && map_rd_ok;
  wire   map_slot_accept = map_slot_ready && buf_mem_valid;

  assign mem_addr       = owner_is_load ? load_addr : (dma_owns ? dma_be_addr : buf_mem_addr);
  assign mem_din        = owner_is_load ? load_din : (dma_owns ? dma_din : buf_mem_din);
  assign mem_din_hi     = buf_mem_din_hi;
  assign mem_gath       = owner_is_load ? 1'b0 : (dma_owns ? 1'b0 : buf_mem_gath);
  assign mem_gath_extra = buf_mem_gath_extra;
  assign mem_be         = owner_is_load ? load_be : (dma_owns ? dma_be : buf_mem_be);
  assign mem_burstcount = owner_is_load ? load_burstcount :
                          (dma_owns ? 8'd0 : buf_mem_burstcount);
  assign mem_valid      = owner_is_load ? load_valid :
                          (dma_owns ? (dma_valid_be && (dma_write || !rt_full))
                                    : (buf_mem_valid && map_rd_ok));
  assign mem_write      = owner_is_load ? load_write : (dma_owns ? dma_write : buf_mem_write);

  wire backend_accept = mem_ready && mem_valid;
  wire read_accept    = backend_accept && !mem_write;

  wire       resp_beat    = mem_resp_valid;
  wire [2:0] rt_owed      = (mem_burstcount == 8'd0) ? 3'd1 : mem_burstcount[2:0];
  assign     rt_empty     = (rt_wr == rt_rd);
  wire       head_done    = (rt_left == 3'd1);
  assign     rt_full      = ((rt_wr - rt_rd) == 3'd3) && !(resp_beat && !rt_empty && head_done);
  assign     rt_head_dma  = rt_dma[rt_rd[1:0]];
  wire [2:0] rt_promote   = (rt_wr == rt_rd + 3'd1)
                            ? (read_accept ? rt_owed : 3'd0)
                            : rt_beats[rt_rd[1:0] + 2'd1];
  wire       rt_pop       = resp_beat && !rt_empty && (rt_left != 3'd0) && head_done;
  wire [2:0] rt_wr_nx     = read_accept ? (rt_wr + 3'd1) : rt_wr;
  wire [2:0] rt_rd_nx     = rt_pop ? (rt_rd + 3'd1) : rt_rd;
  wire       rt_dma_nx    = (read_accept && (rt_wr[1:0] == rt_rd_nx[1:0])) ? owner_is_dma
                                                                           : rt_dma[rt_rd_nx[1:0]];
  wire       rt_push_drop = !owner_is_dma && (!cpu_reset_n || buf_pass_orphaned);
  wire [3:0] rt_wr_mask   = 4'b0001 << rt_wr[1:0];
  wire [3:0] rt_drop_all  = !cpu_reset_n ? (rt_drop | ~rt_dma) : rt_drop;
  wire [3:0] rt_drop_next = read_accept
                            ? ((rt_drop_all & ~rt_wr_mask) | ({4{rt_push_drop}} & rt_wr_mask))
                            : rt_drop_all;
  wire       rt_drop_nx   = (read_accept && (rt_wr[1:0] == rt_rd_nx[1:0]))
                            ? rt_push_drop
                            : (rt_drop[rt_rd_nx[1:0]] || (!cpu_reset_n && !rt_dma[rt_rd_nx[1:0]]));

  always @(posedge clk) begin
    if (reset) begin
      rt_wr      <= 3'd0;
      rt_rd      <= 3'd0;
      rt_left    <= 3'd0;
      rt_dma     <= 4'd0;
      rt_drop    <= 4'd0;
      rt_cpu_cnt <= 3'd0;
      head_cpu_r <= 1'b0;
    end else begin
      head_cpu_r <= (rt_wr_nx != rt_rd_nx) && !rt_dma_nx && !rt_drop_nx;
      rt_drop    <= rt_drop_next;
      rt_cpu_cnt <= rt_cpu_cnt + {2'd0, read_accept && !owner_is_dma}
                               - {2'd0, rt_pop && !rt_head_dma};
      if (read_accept) begin
        rt_beats[rt_wr[1:0]] <= rt_owed;
        rt_dma[rt_wr[1:0]]   <= owner_is_dma;
        rt_wr <= rt_wr + 3'd1;
      end
      if (resp_beat && !rt_empty && (rt_left != 3'd0)) begin
        if (head_done) begin
          rt_rd   <= rt_rd + 3'd1;
          rt_left <= rt_promote;
        end else begin
          rt_left <= rt_left - 3'd1;
        end
      end else if (read_accept && rt_empty) begin
        rt_left <= rt_owed;
      end
    end
  end

  assign map_accepted       = head_cpu_r;
  assign map_cpu_resp_valid = mem_resp_valid && !loader_owns && map_accepted;

  // Local 4-beat open-bus line fill generator.
  reg [1:0] map_line_beat_r;
  reg       map_line_active_r;
  always @(posedge clk) begin
    if (reset || !cpu_reset_n) begin
      map_line_beat_r   <= 2'd0;
      map_line_active_r <= 1'b0;
    end else if (!map_line_active_r) begin
      if (map_local_line_accept) begin
        map_line_beat_r   <= 2'd0;
        map_line_active_r <= 1'b1;
      end
    end else if (map_line_beat_r == 2'd3) begin
      map_line_beat_r   <= 2'd0;
      map_line_active_r <= 1'b0;
    end else begin
      map_line_beat_r <= map_line_beat_r + 2'd1;
    end
  end
  assign map_line_active = map_line_active_r;

  // CPU ready and response multiplexing.
  assign cpu_ready = !map_line_active_r &&
                     (win_cpu_ready || open_cpu_ready ||
                      (gvram_cpu_ready && gvram_select) ||
                      (peg_cpu_ready && peg_reg_select) ||
                      (map_cpu_ready && map_cpu_valid));

  wire        reg_word_owns   = win_cpu_resp_valid || gvram_cpu_resp_valid ||
                                peg_cpu_resp_valid || open_cpu_resp_valid;
  wire        win_line_beat   = win_cpu_line_word_valid;
  wire        gvram_line_beat = gvram_cpu_line_word_valid;
  wire        line_beat_owns  = win_line_beat || gvram_line_beat;
  wire [31:0] line_beat_word  = win_line_beat ? win_cpu_line_word : gvram_cpu_line_word;

  assign cpu_resp_valid = line_beat_owns || map_line_active_r ||
                          reg_word_owns || map_cpu_resp_valid;
  assign cpu_dout = line_beat_owns ? line_beat_word :
                    map_line_active_r ? 32'hFFFF_FFFF :
                    reg_word_owns ?
                    (win_cpu_resp_valid ? win_cpu_dout :
                     gvram_cpu_resp_valid ? gvram_cpu_dout :
                     peg_cpu_resp_valid ? peg_cpu_dout : open_cpu_dout) :
                    mem_dout;

  assign cpu_mem_busy = buf_pass_locked || (rt_cpu_cnt != 3'd0) ||
                        win_cpu_busy || (gvr_arb_busy && !gvr_gdc_own) ||
                        (!peg_idle && !peg_dma_q) || map_line_active_r;

  // DMA ready and response multiplexing.
  assign dma_ready      = (backend_accept && dma_owns) || dma_gv_ready || dma_tv_ready || dma_pr_ready ||
                          dma_nl_ready;
  assign dma_resp_valid = (mem_resp_valid && !loader_owns && !rt_empty && rt_head_dma) ||
                          dma_gv_resp || dma_tv_resp || dma_pr_resp || dma_nl_resp_q;
  assign dma_dout       = dma_gv_resp ? vis_rdata : dma_tv_resp ? {4{dma_tv_dout}} :
                          dma_pr_resp ? peg_cpu_dout : dma_nl_resp_q ? 32'hFFFF_FFFF : mem_dout;

  // A soft reboot empties the shadow (qemu pc98_mem_reset).
  wire fw_shadow_set = (fw_shadow_store && map_valid && map_ready) ||
                       (dma_fw_store && dma_owns && backend_accept);
  always @(posedge clk) begin
    if (reset || soft_reboot) fw_shadow_dirty_r <= 1'b0;
    else if (fw_shadow_set)   fw_shadow_dirty_r <= 1'b1;
  end
  assign fw_shadow_dirty = fw_shadow_dirty_r;

  // synthesis translate_off
  reg [1:0] beat_seen_r;
  reg       beat_src_r;
  always @(posedge clk) begin
    if (reset || !cpu_reset_n) begin
      beat_seen_r <= 2'd0;
    end else if (win_line_beat || gvram_line_beat) begin
      if (beat_seen_r == 2'd0) begin
        beat_src_r <= gvram_line_beat;
      end else if (gvram_line_beat != beat_src_r) begin
        $fatal(1, "pc9821_mem_resp_queue: a line fill's beats changed route mid-fill");
      end
      beat_seen_r <= beat_seen_r + 2'd1;
    end else if (beat_seen_r != 2'd0 &&
                 (reg_word_owns || map_cpu_resp_valid || map_line_active_r)) begin
      $fatal(1, "pc9821_mem_resp_queue: a second response while a line fill is still beating");
    end
  end

  always @(posedge clk) if (!reset) begin
    if ((load_ready ? 1 : 0) + ((map_ready && !map_peg_store) ? 1 : 0) > 1)
      $fatal(1, "pc9821_mem_resp_queue: two port-0 routes ready in one cycle");
    if (backend_accept && !(owner_is_load ? load_ready : (dma_owns ? dma_ready : map_slot_accept)))
      $fatal(1, "pc9821_mem_resp_queue: backend accepted a request no route was ready for");
    if (owner_locked && owner_is_map && !mem_ready && rt_full && !mem_write)
      $fatal(1, "pc9821_mem_resp_queue: rt_full rose while OWN_MAP held an unaccepted read");
    if (soft_reboot && fw_shadow_set)
      $fatal(1, "pc9821_mem_resp_queue: a top-window shadow store met the reboot's shadow reset");
  end

  always @(posedge clk) if (!reset) begin
    if (read_accept && rt_full)
      $fatal(1, "pc9821_mem_resp_queue: response-route queue overflow");
    if (read_accept && (mem_burstcount > MEM_RD_BURST_MAX))
      $fatal(1, "pc9821_mem_resp_queue: backend read of more than four dwords");
    if (head_cpu_r != (!rt_empty && !rt_head_dma && !rt_drop[rt_rd[1:0]]))
      $fatal(1, "pc9821_mem_resp_queue: registered response-route head tag disagrees with the queue");
    if (resp_beat && !rt_empty && rt_left == 3'd0)
      $fatal(1, "pc9821_mem_resp_queue: response-route queue head underflow");
    if (mem_valid && owner_is_load && !load_valid)
      $fatal(1, "pc9821_mem_resp_queue: backend request without active loader request");
    if (mem_valid && owner_is_dma && !dma_valid_be)
      $fatal(1, "pc9821_mem_resp_queue: backend request without active DMA request");
    if (mem_valid && owner_is_map && !buf_mem_valid)
      $fatal(1, "pc9821_mem_resp_queue: backend request without active CPU request");
    if (cpu_reset_n && map_local_line_accept && map_line_active_r)
      $fatal(1, "pc9821_mem_resp_queue: map_local_line_accept re-entered while local open-bus line fill is active");
    if (((backend_accept && dma_owns) ? 3'd1 : 3'd0) + (dma_gv_ready ? 3'd1 : 3'd0) +
        (dma_tv_ready ? 3'd1 : 3'd0) + (dma_pr_ready ? 3'd1 : 3'd0) +
        (dma_nl_ready ? 3'd1 : 3'd0) > 3'd1)
      $fatal(1, "pc9821_mem_resp_queue: two DMA acceptors answered one byte");
    if ((dma_gv_resp ? 3'd1 : 3'd0) + (dma_tv_resp ? 3'd1 : 3'd0) +
        (dma_pr_resp ? 3'd1 : 3'd0) + (dma_nl_resp_q ? 3'd1 : 3'd0) +
        ((mem_resp_valid && !loader_owns && !rt_empty && rt_head_dma) ? 3'd1 : 3'd0) > 3'd1)
      $fatal(1, "pc9821_mem_resp_queue: two DMA responses in one cycle");
    if (mem_valid && mem_write && !mem_gath && (mem_burstcount > MEM_WR_BURST_MAX))
      $fatal(1, "pc9821_mem_resp_queue: backend write of burstcount %0d (accepted up to %0d)",
             mem_burstcount, MEM_WR_BURST_MAX);
    if (mem_valid && mem_gath && (!mem_write || mem_burstcount == 8'd0 || mem_burstcount > 8'(GATHER_K)))
      $fatal(1, "pc9821_mem_resp_queue: gather request write=%b burstcount %0d (expected write of 1..%0d)",
             mem_write, mem_burstcount, GATHER_K);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
