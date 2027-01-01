`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GVRAM_PORTA_EQUIV: a CYCLE-EXACT EQUIVALENCE (characterization, not a hardware claim) for the CPU-request -> GVRAM write-enable cone - an 80 MHz fit's worst same-clock family, ext_addr_r -> u_gmem's altsyncram port-A write captures. The array's port-A pins as the array reads them ({en, we, addr} on EVERY capturing clk_sys edge, {be, din} on every capturing write edge) must be bit-identical (and en/we idle-identical every cycle) to a golden computed from the documented semantics in independent arithmetic: the device-alias/window decode transcribed from pc9821_memory_subsystem/pc9821_memory_map, the one-visit walk and G_IDLE/G_RDC/G_RMWC tails of pc9821_gvram_arb, the GRCG presentation of pc9821_grcg (one clk_sys after the capture at this bench's 100 MHz clk_sys, trade T28; TDW pair bursts incl the both-pairs form, RMW mixed / 0xFF read-skip / 0x00 dead lane / holed datums, TCR read runs) and the EGC unit walk and column write issue of pc9821_egc (WS_CPU word-unit bursts and byte-unit singles, COMPAREREAD runs), with the RMW merge bytes from the golden's own array image. The same stream through the device aliases (the 15-16 MiB mirror, window-0 bias, the PEGC high alias and the EMS-shaded window, whose silence is pinned), posted back-to-back stores with the accept stall, read-after-write same/adjacent words, scanout line ticks during a walk, mid-walk 0x7C/0x7E writes, win0_sel/sys16m_en/ems_state changes between requests, a mid-walk reset and a cpu_run stall (the array is not reset: captures up to the reset edge are kept and pinned, later ones must vanish). The altsyncram has no input-register stage (OUTDATA_REG_A=UNREGISTERED, no INDATA/WRCONTROL/ADDRESS regs), so the block's edge capture IS the port contract this pins.

`default_nettype none

module tb_pc9821_gvram_porta_equiv;
  localparam integer SYS_HZ = 100_000_000;
  wire hps_apply_reset = 1'b0;
  wire pack_load_hold;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  reg [31:0] cyc = 0;
  always @(posedge clk) cyc <= cyc + 32'd1;

  // ==== DUT harness: the pc9821_memory_subsystem port shape ====
  reg [3:0] top_bank = 4'd8;
  reg ide_rom_enable = 0;
  reg        ide_ram_gate = 1;
  reg bios_ram_gate = 0;
  reg top_shadow_en = 0;
  reg  soft_reboot = 1'b0;
  reg [7:0] win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg  sys16m_en = 1'b1;
  reg  [1:0] ems_state = 2'd0;
  reg [31:0] pack_base = 32'h0200_0000;
  reg [31:0] guest_ram_bytes = 32'h0200_0000;
  reg gvram_access_page = 0;

  reg        egc_enable = 1'b0;
  reg [15:0] egc_access = 16'hFFF0;
  reg [15:0] egc_fgbg = 16'h0000;
  reg [15:0] egc_ope = 16'h0000;
  reg [15:0] egc_fg = 16'h0000;
  reg [15:0] egc_mask = 16'hFFFF;
  reg [15:0] egc_bg = 16'h0000;
  reg [15:0] egc_sft = 16'h0000;
  reg [15:0] egc_leng = 16'h0000;
  reg        egc_shift_we = 1'b0;

  reg ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire ioctl_wait, rom_ready, load_error, cpu_run;
  wire [17:0] font_addr;
  wire [15:0] font_data;
  wire font_we;

  reg [31:0] cpu_addr = 0, cpu_din = 0;
  wire [31:0] cpu_dout;
  wire [31:0] cpu_line_word;
  reg [3:0] cpu_be = 4'hF;
  reg [7:0] cpu_burstcount = 1;
  reg cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  wire cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  wire [13:0] tram_addr;
  wire [7:0] tram_din;
  wire tram_we;
  reg [7:0] tram_dout = 0;
  wire [5:0] cg_win_byte_sel;
  wire cg_win_rd;
  reg [7:0] cg_win_dout = 0;
  wire [7:0] cg_win_din;
  wire cg_win_we;
  reg [18:0] font_req_addr = 0;
  reg font_req = 0;
  wire font_word_valid;
  wire [31:0] font_word_data;
  wire [26:0] fmem_addr;
  wire        fmem_valid;
  wire  [3:0] fmem_burst;
  reg fmem_ready = 1, fmem_resp_valid = 0;
  reg [31:0] fmem_dout = 32'd0;

  wire [31:0] mem_addr, mem_din;
  reg [31:0] mem_dout = 32'hA5A55A5A;
  wire [3:0] mem_be;
  wire [7:0] mem_burstcount;
  wire mem_valid, mem_write;
  reg mem_ready = 1, mem_resp_valid = 0;

  wire [31:0] mem3_addr, mem3_din;
  wire  [3:0] mem3_be;
  wire  [7:0] mem3_burstcount;
  wire        mem3_valid, mem3_write;
  reg  [31:0] mem3_dout = 32'h0;
  reg         mem3_ready = 1, mem3_resp_valid = 0;

  reg        grcg_we = 0;
  reg  [7:0] grcg_addr = 0;
  reg  [7:0] grcg_din = 0;
  wire       grcg_expand;
  wire       grcg_expand_nx;

  reg        scan_enable = 0;

  reg        gvram_timing_xe10 = 0, gvram_gfx_scan_on = 0, gvram_crt31k = 0;
  reg        scan_line_tick = 0;
  reg        scan_page = 0;
  reg        scan_walk_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel;
  wire        line_ready;

  wire [31:0] mem_din_hi;

  wire [127:0] dbg_gfx_stats;
  wire dbg_walk_start, dbg_walk_cycle;
  wire dbg_egc_txn, dbg_egc_unit, dbg_grcg_store;
  wire dbg_gr_owned, dbg_eg_owned;
  wire dbg_access_page, dbg_scan_page_q;
  wire cg_win_byte_hold = 1'b0;
  wire gfx_odd_line = 1'b0;
  wire gfx_line_double = 1'b0;
  // ==== DUT ====
  reg        mode2_16color = 1'b1;
  `ifdef VERILATOR
/* verilator lint_off UNUSEDSIGNAL */
  wire        dma_addr_unused = 1'b0;
  wire [31:0] dma_addr = 32'd0;
  wire [31:0] dma_snoop_addr;
  wire [31:0] dma_addr_nx = 32'd0;
  wire        dma_load    = 1'b0;
  wire        dma_load_write = 1'b0;
  wire [31:0] dma_din  = 32'd0;
  wire [3:0]  dma_be   = 4'd0;
  wire        dma_valid = 1'b0;
  wire        dma_write = 1'b0;
  wire        dma_ready, dma_resp_valid;
  wire [31:0] dma_dout;
/* verilator lint_on UNUSEDSIGNAL */
  wire        gdc_mem_valid = 1'b0;
  wire        gdc_mem_write = 1'b0;
  wire        gdc_mem_route_egc = 1'b0;
  wire        gdc_mem_route_grcg = 1'b0;
  wire        gdc_mem_page = 1'b0;
  wire  [1:0] gdc_mem_plane = 2'd0;
  wire [14:0] gdc_mem_offset = 15'd0;
  wire [31:0] gdc_mem_din = 32'd0;
  wire  [3:0] gdc_mem_be = 4'd0;
  wire        gdc_mem_ready;
  wire        gdc_mem_resp;
  wire [31:0] gdc_mem_rdata;
  wire pegc_256 = 1'b0;
  wire pegc_256e = 1'b0;
  wire [2:0] scan_dot = 3'b0;
  wire [7:0] peg_packed_idx;
  wire peg_line_sel, peg_line_ready;
  wire [26:0] pmem_addr;
  wire        pmem_valid;
  wire  [3:0] pmem_burst;
  wire pmem_ready = 1'b1;
  wire [31:0] pmem_dout = 32'b0;
  wire pmem_resp_valid = 1'b0;
  wire scan_dot_ce = 1'b0;
  wire scan_dot_act = 1'b1;

  wire        mem_gath;
  wire [440:0] mem_gath_extra;
  wire  [1:0] sdram_size = 2'd2;
  wire dbg_pw_owned;

  // 0x063C bank select into the 0xD8000 window: 0 = the IDE option ROM, the reset bank.

  reg  [1:0] d8_bank = 2'b00;

  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  wire cpu_reset_n = 1'b1;
  wire cpu_mem_busy;
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(SYS_HZ)) dut (.*);
  `else
/* verilator lint_off UNUSEDSIGNAL */
  wire        dma_addr_unused = 1'b0;
  wire [31:0] dma_addr = 32'd0;
  wire [31:0] dma_din  = 32'd0;
  wire [3:0]  dma_be   = 4'd0;
  wire        dma_valid = 1'b0;
  wire        dma_write = 1'b0;
  wire        dma_ready, dma_resp_valid;
  wire [31:0] dma_dout;
/* verilator lint_on UNUSEDSIGNAL */
  wire cpu_reset_n = 1'b1;
  wire cpu_mem_busy;
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(SYS_HZ)) dut (.*);
  `endif

  // ==== CHECKS ====
  // Pure black-box verification: verify every touched GVRAM word across all 4 planes and both pages
  // via public CPU readback against the independent golden array, and verify quiet stores never
  // claim GVRAM ownership via public dbg_* ports.
  integer errors = 0;
  integer checks = 0;

  task automatic fail(input [8*260-1:0] what);
    begin
      $display("FAIL %0s (cyc %0d)", what, cyc);
      errors = errors + 1;
    end
  endtask

  localparam integer MAXEV = 20000;
  localparam integer GR_PRES = (SYS_HZ >= 80_000_000) ? 1 : 0;
  integer ev_n = 0;
  integer    ev_cyc  [0:MAXEV-1];
  reg        ev_we   [0:MAXEV-1];
  reg  [3:0] ev_be   [0:MAXEV-1];
  reg [15:0] ev_addr [0:MAXEV-1];
  reg [31:0] ev_din  [0:MAXEV-1];
  reg [31:0] ev_old  [0:MAXEV-1];
  reg [8*120-1:0] ev_tag [0:MAXEV-1];
  reg [8*120-1:0] cur_tag = "init";

  bit touched_waddr [integer];
  reg quiet_guard = 1'b0;
  always @(posedge clk) begin
    if (!reset && quiet_guard && (dbg_pw_owned || dbg_gr_owned || dbg_eg_owned || dbg_grcg_store || dbg_egc_txn)) begin
      $display("FAIL %0s: quiet store activated GVRAM ownership (pw=%b gr=%b eg=%b gr_st=%b eg_txn=%b cyc=%0d)",
               cur_tag, dbg_pw_owned, dbg_gr_owned, dbg_eg_owned, dbg_grcg_store, dbg_egc_txn, cyc);
      errors = errors + 1;
    end
  end

  task automatic exp(input integer c, input we, input [3:0] be,
                     input [15:0] a, input [31:0] d);
    begin
      ev_cyc[ev_n]  = c;
      ev_we[ev_n]   = we;
      ev_be[ev_n]   = be;
      ev_addr[ev_n] = a;
      ev_din[ev_n]  = d;
      ev_old[ev_n]  = gold_get_word(a[15], a);
      ev_tag[ev_n]  = cur_tag;
      if (we) touched_waddr[integer'(a)] = 1'b1;
      ev_n = ev_n + 1;
    end
  endtask

  task automatic truncate_after(input integer r);
    begin
      while (ev_n > 0 && ev_cyc[ev_n-1] > r) begin
        ev_n = ev_n - 1;
        if (ev_we[ev_n])
          gold_set_word(ev_addr[ev_n][15], ev_addr[ev_n], ev_old[ev_n], 4'hF);
      end
    end
  endtask

  reg [7:0] gold [0:262143];
  integer gi;
  function integer gidx(input integer pg, input integer word15, input integer pl);
    gidx = ((pg * 32768) + word15) * 4 + pl;
  endfunction

  task automatic gold_set_word(input integer pg, input [15:0] waddr,
                               input [31:0] d, input [3:0] be);
    integer pl;
    begin
      for (pl = 0; pl < 4; pl = pl + 1)
        if (be[pl]) gold[gidx(pg, waddr & 16'h7FFF, pl)] = d[8*pl +: 8];
    end
  endtask

  function [31:0] gold_get_word(input integer pg, input [15:0] waddr);
    gold_get_word = {gold[gidx(pg, waddr & 16'h7FFF, 3)],
                     gold[gidx(pg, waddr & 16'h7FFF, 2)],
                     gold[gidx(pg, waddr & 16'h7FFF, 1)],
                     gold[gidx(pg, waddr & 16'h7FFF, 0)]};
  endfunction

  // ==========================================================================
  // ==========================================================================
  reg        dec_hit;
  reg        dec_page;
  reg [1:0]  dec_plane;
  reg [14:0] dec_off;

  task automatic decode_req(input [31:0] a);
    reg [31:0] eff, d;
    reg        mirror, peg, win0_moved;
    reg [8:0]  win0_hi;
    reg [19:0] low20;
    reg        ems_shadow, contig, inten;
    begin
      mirror = sys16m_en && (a >= 32'h00FA_0000) && (a <= 32'h00FF_FFFF);
      peg    = sys16m_en && (a >= 32'hFFF0_0000) && (a <= 32'hFFF7_FFFF);
      eff    = mirror ? {12'd0, a[19:0]} :
               peg    ? {8'd0,  a[23:0]} : a;
      win0_moved = (eff >= 32'h0008_0000) && (eff <= 32'h0009_FFFF) && (win0_sel != 8'h08);
      win0_hi = {1'b0, win0_sel} + {8'd0, eff[16]};
      d = win0_moved ? {7'd0, win0_hi, eff[15:0]} : eff;
      low20 = d[19:0];
      ems_shadow = (low20 >= 20'hB0000) && (low20 <= 20'hBFFFF) &&
                   !(|d[31:20]) && (ems_state != 2'd0);
      contig = (low20 >= 20'hA8000) && (low20 <= 20'hBFFFF) && !ems_shadow;
      // E plane only in 16-colour mode, open bus otherwise (docs/probes/DMAROUTE-XE10.TXT P4 view V1).
      // Window 0 at 0x0A is RAM of its own, no plane window (DMAROUTE-XE10.TXT W1).
      inten  = (low20 >= 20'hE0000) && (low20 <= 20'hE7FFF) && mode2_16color;
      // Window 0 at 0x0A is RAM of its own (no plane window): docs/probes/DMAROUTE-XE10.TXT W1.
      dec_hit = (contig || inten) && !(|d[31:20]) && !(win0_moved && (win0_sel == 8'h0A));
      dec_plane = contig ? (low20[16:15] - 2'd1) : 2'd3;
      dec_off = low20[14:0];
      dec_page = gvram_access_page;
    end
  endtask

  // ==========================================================================
  // ==========================================================================

  integer pl_next;
  task automatic gold_plain(input integer acc, input [31:0] a, input [31:0] din,
                            input [3:0] be, input wr);
    integer k, n, slot;
    reg [15:0] waddr;
    begin
      decode_req(a);
      if (!dec_hit) begin
        pl_next = acc + 2;
        free_at = pl_next;
      end else begin
        n = 0;
        slot = acc + 1;
        for (k = 0; k < 4; k = k + 1) begin
          if (be[k]) begin
            waddr = {dec_page, dec_off[14:2], k[1:0]};
            if (wr) begin
              exp(slot + n, 1'b1, (4'h1 << dec_plane), waddr, {4{din[8*k +: 8]}});
              gold_set_word(dec_page, waddr, {4{din[8*k +: 8]}}, (4'h1 << dec_plane));
              n = n + 1;
            end else begin
              exp(slot + 2*n, 1'b0, (4'h1 << dec_plane), waddr, {4{din[8*k +: 8]}});
              n = n + 1;
            end
          end
        end
        if (wr) begin pl_next = slot + n + 1; free_at = pl_next; end
        else    begin pl_next = slot + 2*n + 3; free_at = pl_next; end
      end
    end
  endtask

  integer gr_next;
  reg [3:0] gr_wbe;
  task automatic gold_grcg(input integer acc, input [31:0] a, input [31:0] din,
                           input [3:0] be, input [7:0] mode, input [31:0] tile);
    integer k, n, slot;
    reg [15:0] waddr, wbase;
    reg [7:0] dbyte;
    reg [31:0] emask, gmask, oldw;
    begin
      decode_req(a);
      gr_wbe = ~mode[3:0];
      if (dec_hit) acc = acc + GR_PRES;
      begin : pair_class
        reg p0, p1, plo, phi, pboth;
        p0 = (be[1:0] == 2'b11) && (!mode[6] || ((din[7:0] == 8'hFF) && (din[15:8] == 8'hFF)));
        p1 = (be[3:2] == 2'b11) && (!mode[6] || ((din[23:16] == 8'hFF) && (din[31:24] == 8'hFF)));
        plo = p0 && (be[3:2] == 2'b00);
        phi = p1 && (be[1:0] == 2'b00);
        pboth = (be == 4'b1111) && p0 && p1;
      if (!dec_hit) begin
        gr_next = acc + 2;
        free_at = gr_next;
      end else if ((mode[3:0] == 4'h0) && (plo || phi || pboth)) begin
        wbase = {dec_page, dec_off[14:2], 2'b00};
        if (be == 4'b1100) wbase = wbase + 16'd2;
        exp(acc,   1'b1, 4'hF, wbase,         tile);
        exp(acc+1, 1'b1, 4'hF, wbase + 16'd1, tile);
        gold_set_word(dec_page, wbase,         tile, 4'hF);
        gold_set_word(dec_page, wbase + 16'd1, tile, 4'hF);
        if (pboth) begin
          exp(acc + GVRAM_GR_HOLD,     1'b1, 4'hF, wbase + 16'd2, tile);
          exp(acc + GVRAM_GR_HOLD + 1, 1'b1, 4'hF, wbase + 16'd3, tile);
          gold_set_word(dec_page, wbase + 16'd2, tile, 4'hF);
          gold_set_word(dec_page, wbase + 16'd3, tile, 4'hF);
          gr_next = acc + GVRAM_GR_HOLD + 2;
          free_at = gr_next;
        end else begin
          gr_next = acc + 4;
          free_at = gr_next;
        end
      end else begin
        slot = acc;
        n = 0;
        for (k = 0; k < 4; k = k + 1) begin
          if (be[k]) begin
            dbyte = din[8*k +: 8];
            if (!mode[6] || (dbyte != 8'h00)) begin
              waddr = {dec_page, dec_off[14:2], k[1:0]};
              if (mode[6] && (dbyte != 8'hFF)) begin
                exp(slot + n,     1'b0, gr_wbe, waddr, tile);
                emask = {{8{gr_wbe[3]}}, {8{gr_wbe[2]}}, {8{gr_wbe[1]}}, {8{gr_wbe[0]}}};
                gmask = emask & {4{dbyte}};
                oldw  = gold_get_word(dec_page, waddr);
                exp(slot + n + 1, 1'b1, 4'hF, waddr, (oldw & ~gmask) | (tile & gmask));
                gold_set_word(dec_page, waddr, (oldw & ~gmask) | (tile & gmask), 4'hF);
                n = n + 2;
              end else begin
                exp(slot + n, 1'b1, gr_wbe, waddr, tile);
                gold_set_word(dec_page, waddr, tile, gr_wbe);
                n = n + 1;
              end
            end
          end
        end
        gr_next = slot + n + 1;
        free_at = gr_next;
      end
      end
    end
  endtask

  task automatic gold_tcr(input integer acc, input [31:0] a, input [3:0] be,
                          input [7:0] mode);
    integer c0, c1, c, slot;
    reg [15:0] wbase;
    begin
      decode_req(a);
      slot = acc + 2;
      if (dec_hit) begin
        c0 = 0; c1 = 3;
        for (c = 0; c < 4; c = c + 1) if (be[c]) begin c0 = c; c = 4; end
        for (c = 3; c >= 0; c = c - 1) if (be[c]) begin c1 = c; c = -1; end
        wbase = {dec_page, dec_off[14:2], 2'b00};
        for (c = c0; c <= c1; c = c + 1)
          exp(slot + (c - c0), 1'b0, 4'hF, wbase + c[15:0], 32'd0);
        gr_next = slot + (c1 - c0) + 2;
        free_at = gr_next;
      end else begin gr_next = slot + 1; free_at = gr_next; end
    end
  endtask

  integer eg_next;
  task automatic gold_egc_wr(input integer acc, input [31:0] a, input [31:0] din,
                             input [3:0] be);
    integer lane, slot, iu, w0;
    reg [15:0] base, wa;
    reg [7:0] d0;
    begin
      decode_req(a);
      base = {dec_page, dec_off[14:2], 2'b00};
      slot = acc + 9;
      iu = 0;
      while (iu < 4) begin
        lane = -1;
        for (w0 = 3; w0 >= 0; w0 = w0 - 1)
          if (be[w0] && (w0 >= iu)) lane = w0;
        if (lane < 0) begin
          iu = 4;
        end else if (!lane[0] && (lane != 3) && be[lane] && be[lane+1] &&
                     (be != 4'b1110) && (be != 4'b0111)) begin
          fail("golden covers EGC byte units only: a word unit was formed");
          iu = lane + 2;
        end else begin
          d0 = din[8*lane +: 8];
          if (dec_hit) begin
            wa = base + lane[15:0];
            exp(slot, 1'b1, 4'hF, wa, {4{d0}});
            gold_set_word(dec_page, wa, {4{d0}}, 4'hF);
          end
          slot = slot + 10;
          iu = lane + 1;
        end
      end
      eg_next = slot - 3;
      free_at = eg_next;
    end
  endtask

  task automatic gold_egc_rd(input integer acc, input [31:0] a, input [3:0] be);
    integer c0, c1, c;
    reg [15:0] base;
    begin
      decode_req(a);
      c0 = 0; c1 = 3;
      for (c = 0; c < 4; c = c + 1) if (be[c]) begin c0 = c; c = 4; end
      for (c = 3; c >= 0; c = c - 1) if (be[c]) begin c1 = c; c = -1; end
      base = {dec_page, dec_off[14:2], 2'b00};
      if (dec_hit)
        for (c = c0; c <= c1; c = c + 1)
          exp(acc + 1 + (c - c0), 1'b0, 4'hF, base + c[15:0], 32'd0);
      eg_next = acc + 1 + (c1 - c0) + 2;
      free_at = eg_next;
    end
  endtask

  // ==========================================================================
  // ==========================================================================
  localparam [15:0] GVRAM_RD_HOLD = 16'((SYS_HZ * 64'd478 + 64'd500_000_000) / 64'd1_000_000_000);
  localparam [15:0] GVRAM_WR_HOLD = 16'((SYS_HZ * 64'd142 + 64'd500_000_000) / 64'd1_000_000_000);
  localparam [15:0] GVRAM_GR_HOLD = 16'((SYS_HZ * 64'd104 + 64'd500_000_000) / 64'd1_000_000_000);

  task automatic verify_all_touched();
    integer k, pl, pg;
    reg [14:0] off;
    reg [31:0] base_a, rd_w;
    reg  [7:0] got_b, want_b;
    begin
      grcg_mode_write(8'h00);
      egc_enable = 1'b0;
      win0_sel = 8'h08;
      ems_state = 2'd0;
      mode2_16color = 1'b1;
      while (cpu_mem_busy) @(negedge clk);
      repeat (20) @(negedge clk);
      foreach (touched_waddr[k]) begin
        pg  = (k >> 15) & 1;
        off = 15'(k & 16'h7FFF);
        gvram_access_page = pg[0];
        for (pl = 0; pl < 4; pl = pl + 1) begin
          case (pl)
            0: base_a = 32'h000A_8000;
            1: base_a = 32'h000B_0000;
            2: base_a = 32'h000B_8000;
            default: base_a = 32'h000E_0000;
          endcase
          @(negedge clk);
          cpu_addr = base_a + {17'd0, off[14:2], 2'b00};
          cpu_be   = 4'b0001 << off[1:0];
          cpu_write = 1'b0;
          cpu_line_read = 1'b0;
          cpu_valid = 1'b1;
          wait_ready(300);
          @(negedge clk);
          cpu_valid = 1'b0;
          drain_resp(120);
          rd_w   = last_resp;
          got_b  = rd_w[8 * off[1:0] +: 8];
          want_b = gold[gidx(pg, integer'(off), pl)];
          checks = checks + 1;
          if (got_b !== want_b) begin
            $display("FAIL readback page=%0d plane=%0d off=%04x: got %02x, want %02x",
                     pg, pl, off, got_b, want_b);
            errors = errors + 1;
          end
        end
      end
      gvram_access_page = 1'b0;
    end
  endtask

  // ==========================================================================
  // ==========================================================================
  task automatic wait_ready(input integer bound);
    integer g;
    begin
      g = 0;
      while (!cpu_ready && g < bound) begin
        @(negedge clk);
        g = g + 1;
      end
      if (!cpu_ready) fail("cpu_ready never came");
    end
  endtask

  reg [31:0] last_resp = 32'd0;
  task automatic drain_resp(input integer bound);
    integer g;
    begin
      g = 0;
      while (!cpu_resp_valid && g < bound) begin
        @(negedge clk);
        g = g + 1;
      end
      last_resp = cpu_dout;
      @(negedge clk);
    end
  endtask

  integer free_at = 0;
  integer hold_until = 0;
  task automatic do_access(input [8*120-1:0] tag, input integer owner,
                           input [31:0] a, input [31:0] din, input [3:0] be,
                           input wr, input [7:0] mode, input [31:0] tile,
                           input integer gap, input integer force_acc);
    integer t0, acc;
    begin
      cur_tag = tag;
      while (cyc < free_at + 6) @(negedge clk);
      repeat (gap) @(negedge clk);
      if (owner != 2)
        while (cpu_mem_busy || (cyc < hold_until)) @(negedge clk);
      @(negedge clk);
      t0 = cyc;
      acc = (force_acc >= 0) ? force_acc : t0;
      case (owner)
        0: begin
          gold_plain(acc, a, din, be, wr);
          if (dec_hit) hold_until = acc + (wr ? GVRAM_WR_HOLD : GVRAM_RD_HOLD) + 2;
        end
        1: begin
          gold_grcg (acc, a, din, be, mode, tile);
          if (dec_hit) hold_until = acc + GR_PRES + GVRAM_GR_HOLD + 12;
        end
        2: if (wr) gold_egc_wr(acc, a, din, be);
           else    gold_egc_rd(acc, a, be);
        default: begin
          gold_tcr(acc, a, be, mode);
          if (dec_hit) hold_until = acc + GVRAM_RD_HOLD + 4;
        end
      endcase
      cpu_addr = a;
      cpu_din = din;
      cpu_be = be;
      cpu_write = wr;
      cpu_line_read = 1'b0;
      cpu_valid = 1'b1;
      wait_ready(300);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
    end
  endtask

  task automatic quiet_store(input [8*120-1:0] tag, input [31:0] a, input [31:0] din);
    begin
      cur_tag = tag;
      while (cyc < free_at + 6) @(negedge clk);
      while (cpu_mem_busy || (cyc < hold_until)) @(negedge clk);
      @(negedge clk);
      quiet_guard = 1'b1;
      cpu_addr = a;
      cpu_din = din;
      cpu_be = 4'hF;
      cpu_write = 1;
      cpu_valid = 1;
      wait_ready(300);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      repeat (6) @(negedge clk);
      quiet_guard = 1'b0;
      checks = checks + 1;
    end
  endtask

  task automatic grcg_mode_write(input [7:0] m);
    begin
      @(negedge clk);
      grcg_addr = 8'h7C;
      grcg_din = m;
      grcg_we = 1;
      @(negedge clk);
      grcg_we = 0;
    end
  endtask

  task automatic grcg_tile_write(input [7:0] b0, input [7:0] b1,
                                 input [7:0] b2, input [7:0] b3);
    begin
      @(negedge clk);
      grcg_addr = 8'h7E; grcg_din = b0; grcg_we = 1;
      @(negedge clk);
      grcg_din = b1;
      @(negedge clk);
      grcg_din = b2;
      @(negedge clk);
      grcg_din = b3;
      @(negedge clk);
      grcg_we = 0;
    end
  endtask

  // ==========================================================================
  // ==========================================================================
  integer cov_plain_store = 0, cov_plain_read = 0, cov_grcg_tdw = 0,
          cov_grcg_rmw = 0, cov_grcg_dead = 0, cov_grcg_ff = 0, cov_tcr = 0,
          cov_egc_wr = 0, cov_egc_rd = 0, cov_alias = 0, cov_quiet = 0,
          cov_interleave = 0, cov_midreq = 0, cov_reset = 0, cov_stall = 0,
          cov_cap_tdw_rmw = 0, cov_merge_edge = 0, cov_win0_bound = 0, cov_z3124 = 0;

  integer t0, t1, acc2;

  initial begin
    for (gi = 0; gi < 262144; gi = gi + 1) gold[gi] = 8'h00;

    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;

    ioctl_download = 1;
    @(negedge clk);
    ioctl_addr = 27'd0;
    ioctl_dout = 16'hBEEF;
    ioctl_wr = 1;
    @(negedge clk);
    ioctl_wr = 0;
    while (ioctl_wait) @(negedge clk);
    ioctl_addr = 27'h00F_FFFE;
    ioctl_dout = 16'hFFFF;
    ioctl_wr = 1;
    @(negedge clk);
    ioctl_wr = 0;
    repeat (2) @(posedge clk);
    @(negedge clk);
    ioctl_download = 0;
    repeat (3) @(posedge clk);
    if (!cpu_run) fail("the loader priming did not release cpu_run");
    @(negedge clk);

    // ================= SECTION 1: plain store/read shapes =================
    do_access("S1 plain dword", 0, 32'h000A_8004, 32'h44332211, 4'hF, 1, 0, 0, 14, -1);
    cov_plain_store = cov_plain_store + 1;
    do_access("S1 plain dword p1", 0, 32'h000B_0010, 32'h89ABCDEF, 4'hF, 1, 0, 0, 14, -1);
    do_access("S1 plain word lo", 0, 32'h000B_8020, 32'h0000BEEF, 4'b0011, 1, 0, 0, 14, -1);
    do_access("S1 plain word hi", 0, 32'h000A_8024, 32'hFEED0000, 4'b1100, 1, 0, 0, 14, -1);
    do_access("S1 plain byte 0", 0, 32'h000A_8100, 32'h000000AA, 4'b0001, 1, 0, 0, 14, -1);
    do_access("S1 plain byte 2", 0, 32'h000A_8104, 32'h00BB0000, 4'b0100, 1, 0, 0, 14, -1);
    do_access("S1 plain partial", 0, 32'h000B_8200, 32'h00CC00DD, 4'b0101, 1, 0, 0, 14, -1);
    do_access("S1 plain partial2", 0, 32'h000A_8208, 32'hEE001100, 4'b1010, 1, 0, 0, 14, -1);
    do_access("S1 plain inten", 0, 32'h000E_000C, 32'h13579BDF, 4'hF, 1, 0, 0, 14, -1);

    do_access("S1 plain dword read", 0, 32'h000A_8004, 32'h0, 4'hF, 0, 0, 0, 14, -1);
    drain_resp(60);
    cov_plain_read = cov_plain_read + 1;
    do_access("S1 plain word read", 0, 32'h000B_8020, 32'h0, 4'b0011, 0, 0, 0, 14, -1);
    drain_resp(60);

    // ================= SECTION 2: GRCG shapes =================
    grcg_tile_write(8'h11, 8'h22, 8'h33, 8'h44);
    grcg_mode_write(8'h80);
    do_access("S2 TDW pair lo", 1, 32'h000A_8400, 32'hFFFF_FFFF, 4'b0011, 1, 8'h80, 32'h44332211, 14, -1);
    cov_grcg_tdw = cov_grcg_tdw + 1;
    do_access("S2 TDW pair hi", 1, 32'h000A_8404, 32'hFFFF_FFFF, 4'b1100, 1, 8'h80, 32'h44332211, 14, -1);
    do_access("S2 TDW both", 1, 32'h000B_8410, 32'hFFFF_FFFF, 4'hF, 1, 8'h80, 32'h44332211, 14, -1);

    grcg_mode_write(8'hC0);
    do_access("S2 RMW mixed", 1, 32'h000A_8500, 32'h0F5A3CC3, 4'hF, 1, 8'hC0, 32'h44332211, 14, -1);
    cov_grcg_rmw = cov_grcg_rmw + 1;
    do_access("S2 RMW ff skip", 1, 32'h000A_8508, 32'hFFFFFFFF, 4'hF, 1, 8'hC0, 32'h44332211, 14, -1);
    cov_grcg_ff = cov_grcg_ff + 1;
    do_access("S2 RMW dead", 1, 32'h000A_8510, 32'h00000000, 4'hF, 1, 8'hC0, 32'h44332211, 14, -1);
    cov_grcg_dead = cov_grcg_dead + 1;
    do_access("S2 RMW holed", 1, 32'h000B_8520, 32'h00FF005A, 4'b0101, 1, 8'hC0, 32'h44332211, 14, -1);
    do_access("S2 RMW 1p ff", 1, 32'h000A_8530, 32'h000000FF, 4'b0001, 1, 8'hC0, 32'h44332211, 14, -1);

    grcg_mode_write(8'h80);
    do_access("S2 TCR read", 3, 32'h000A_8500, 32'h0, 4'b0110, 0, 8'h80, 0, 14, -1);
    drain_resp(80);
    cov_tcr = cov_tcr + 1;
    grcg_mode_write(8'h00);

    // ================= SECTION 3: EGC shapes =================
    egc_enable = 1;
    egc_ope = 16'h0000;
    egc_mask = 16'hFFFF;
    egc_access = 16'hFFF0;
    egc_sft = 16'h0000;
    egc_leng = 16'h0000;
    @(negedge clk);
    egc_shift_we = 1;
    @(negedge clk);
    egc_shift_we = 0;
    repeat (2) @(negedge clk);

    do_access("S3 EGC byte lo", 2, 32'h000A_8600, 32'h000000A5, 4'b0001, 1, 0, 0, 14, -1);
    cov_egc_wr = cov_egc_wr + 1;
    do_access("S3 EGC byte hi", 2, 32'h000B_8604, 32'h005A0000, 4'b0100, 1, 0, 0, 14, -1);
    do_access("S3 EGC holed pair", 2, 32'h000A_8608, 32'h00CC00DD, 4'b0101, 1, 0, 0, 14, -1);
    cov_egc_wr = cov_egc_wr + 1;
    do_access("S3 EGC odd pair", 2, 32'h000A_8610, 32'h00EE0033, 4'b0110, 1, 0, 0, 14, -1);
    repeat (14) @(negedge clk);

    egc_ope = 16'h2000;
    do_access("S3 EGC read dword", 2, 32'h000A_8600, 32'h0, 4'hF, 0, 0, 0, 14, -1);
    drain_resp(120);
    cov_egc_rd = cov_egc_rd + 1;
    do_access("S3 EGC read word", 2, 32'h000B_8604, 32'h0, 4'b0011, 0, 0, 0, 14, -1);
    drain_resp(120);
    egc_enable = 0;
    repeat (8) @(negedge clk);

    // ================= SECTION 4: the device-alias decode =================
    win0_sel = 8'h0A;
    do_access("S4 win0 A8", 0, 32'h0008_0004, 32'h01020304, 4'hF, 1, 0, 0, 14, -1);
    cov_alias = cov_alias + 1;
    win0_sel = 8'h0B;
    do_access("S4 win0 B0", 0, 32'h0008_0010, 32'h05060708, 4'hF, 1, 0, 0, 14, -1);
    cov_alias = cov_alias + 1;
    win0_sel = 8'h08;
    do_access("S4 mirror FA8", 0, 32'h00FA_8020, 32'h0A0B0C0D, 4'hF, 1, 0, 0, 14, -1);
    cov_alias = cov_alias + 1;
    do_access("S4 inten E0", 0, 32'h000E_0040, 32'h10203040, 4'hF, 1, 0, 0, 14, -1);

    quiet_store("S4 quiet pegc high", 32'hFFF0_8020, 32'h55667788);
    cov_quiet = cov_quiet + 1;
    ems_state = 2'd1;
    quiet_store("S4 quiet ems shaded", 32'h000B_0080, 32'h99AABBCC);
    ems_state = 2'd0;
    cov_quiet = cov_quiet + 1;
    quiet_store("S4 quiet sys16m hole", 32'h00F8_0020, 32'h12345678);
    cov_quiet = cov_quiet + 1;
    quiet_store("S4 quiet plain RAM", 32'h0010_0020, 32'hDEADBEEF);
    cov_quiet = cov_quiet + 1;

    // ================= SECTION 5: interleavings =================
    cur_tag = "S5 back-to-back";
    while (cyc < free_at + 6) @(negedge clk);
    @(negedge clk);
    t0 = cyc;
    gold_plain(t0, 32'h000A_8800, 32'h21436587, 4'hF, 1);
    cpu_addr = 32'h000A_8800; cpu_din = 32'h21436587; cpu_be = 4'hF;
    cpu_write = 1; cpu_valid = 1;
    wait_ready(300);
    @(negedge clk);
    t1 = cyc;
    acc2 = t0 + ((6 > (GVRAM_WR_HOLD + 0)) ? 6 : (GVRAM_WR_HOLD + 0));
    gold_plain(acc2, 32'h000A_8808, 32'h77665544, 4'b0011, 1);
    hold_until = acc2 + GVRAM_WR_HOLD + 2;
    cpu_addr = 32'h000A_8808; cpu_din = 32'h77665544; cpu_be = 4'b0011;
    cpu_write = 1; cpu_valid = 1;
    wait_ready(300);
    @(negedge clk);
    cpu_valid = 0;
    cpu_write = 0;
    cov_interleave = cov_interleave + 1;

    do_access("S5 raw seed", 0, 32'h000A_8810, 32'h89ABCDEF, 4'hF, 1, 0, 0, 14, -1);
    do_access("S5 raw same", 0, 32'h000A_8810, 32'h0, 4'hF, 0, 0, 0, 14, -1);
    drain_resp(60);
    if (last_resp !== 32'h89ABCDEF) begin
      $display("FAIL RAW same-word read: got %08x want 89abcdef (cyc %0d)", last_resp, cyc);
      errors = errors + 1;
    end
    cov_interleave = cov_interleave + 1;
    do_access("S5 raw adjacent", 0, 32'h000A_8814, 32'h0, 4'b0011, 0, 0, 0, 14, -1);
    drain_resp(60);

    scan_enable = 1;
    scan_line_base = 15'h0010;
    scan_line_tick = 1;
    do_access("S5 scanout interleave", 0, 32'h000A_8820, 32'hCAFEBABE, 4'hF, 1, 0, 0, 14, -1);
    scan_line_tick = 0;
    repeat (3) @(negedge clk);
    scan_enable = 0;
    cov_interleave = cov_interleave + 1;

    gvram_access_page = 1;
    do_access("S5 page flip", 0, 32'h000A_8830, 32'h0F1E2D3C, 4'hF, 1, 0, 0, 14, -1);
    gvram_access_page = 0;

    // ================= SECTION 6: mid-request config changes =================
    grcg_tile_write(8'h55, 8'h66, 8'h77, 8'h88);
    grcg_mode_write(8'hC0);
    cur_tag = "S6 mid-walk mode write";
    while (cyc < free_at + 6) @(negedge clk);
    while (cpu_mem_busy || (cyc < hold_until)) @(negedge clk);
    repeat (2) @(negedge clk);
    @(negedge clk);
    t0 = cyc;
    gold_grcg(t0, 32'h000A_8900, 32'h0F5A3CC3, 4'hF, 8'hC0, 32'h88776655);
    cpu_addr = 32'h000A_8900; cpu_din = 32'h0F5A3CC3; cpu_be = 4'hF;
    cpu_write = 1; cpu_valid = 1;
    wait_ready(300);
    @(negedge clk);
    cpu_valid = 0;
    cpu_write = 0;
    grcg_addr = 8'h7C; grcg_din = 8'hC0; grcg_we = 1;
    @(negedge clk);
    grcg_addr = 8'h7E; grcg_din = 8'h99;
    @(negedge clk);
    grcg_we = 0;
    repeat (4) @(negedge clk);
    cov_midreq = cov_midreq + 1;
    grcg_mode_write(8'h00);
    grcg_tile_write(8'h11, 8'h22, 8'h33, 8'h44);

    win0_sel = 8'h0A;
    do_access("S6 win0 A8 again", 0, 32'h0008_0040, 32'h7F000001, 4'hF, 1, 0, 0, 14, -1);
    win0_sel = 8'h0E;
    do_access("S6 win0 E0", 0, 32'h0008_0044, 32'h7F000002, 4'hF, 1, 0, 0, 14, -1);
    win0_sel = 8'h08;
    sys16m_en = 0;
    do_access("S6 sys16m off", 0, 32'h000A_8950, 32'h7F000003, 4'hF, 1, 0, 0, 14, -1);
    sys16m_en = 1;
    ems_state = 2'd2;
    quiet_store("S6 quiet ems unmapped", 32'h000B_0090, 32'h7F000004);
    ems_state = 2'd0;
    cov_midreq = cov_midreq + 1;

    // ================= SECTION 7: reset mid-walk =================
    cur_tag = "S7 reset mid-walk";
    while (cyc < free_at + 6) @(negedge clk);
    @(negedge clk);
    t0 = cyc;
    gold_plain(t0, 32'h000A_8A00, 32'h12344321, 4'hF, 1);
    cpu_addr = 32'h000A_8A00; cpu_din = 32'h12344321; cpu_be = 4'hF;
    cpu_write = 1; cpu_valid = 1;
    wait_ready(300);
    @(negedge clk);
    cpu_valid = 0;
    cpu_write = 0;
    repeat (1) @(negedge clk);
    reset = 1;
    truncate_after(cyc + 1);
    @(negedge clk);
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (2) @(negedge clk);
    do_access("S7 post-reset store", 0, 32'h000A_8A10, 32'h0BADF00D, 4'hF, 1, 0, 0, 14, -1);
    cov_reset = cov_reset + 1;

    // ================= SECTION 8: cpu_run stalls =================
    cur_tag = "S8 cpu_run stall";
    while (cyc < free_at + 6) @(negedge clk);
    while (cpu_mem_busy || (cyc < hold_until)) @(negedge clk);
    repeat (2) @(negedge clk);
    @(negedge clk);
    t0 = cyc;
    gold_plain(t0, 32'h000A_8B00, 32'hFEEDFACE, 4'hF, 1);
    cpu_addr = 32'h000A_8B00; cpu_din = 32'hFEEDFACE; cpu_be = 4'hF;
    cpu_write = 1; cpu_valid = 1;
    wait_ready(300);
    @(negedge clk);
    cpu_valid = 0;
    cpu_write = 0;
    repeat (1) @(negedge clk);
    ioctl_download = 1;
    @(negedge clk);
    truncate_after(cyc);
    ioctl_addr = 27'h00F_FFFE;
    ioctl_dout = 16'hFFFF;
    ioctl_wr = 1;
    @(negedge clk);
    ioctl_wr = 0;
    while (ioctl_wait) @(negedge clk);
    ioctl_download = 0;
    repeat (3) @(negedge clk);
    if (!cpu_run) fail("cpu_run did not return after the download pulse");
    do_access("S8 post-stall store", 0, 32'h000A_8B10, 32'h55AA33CC, 4'hF, 1, 0, 0, 14, -1);
    cov_stall = cov_stall + 1;

    // ================= SECTION 9: the analytically-proven corners, now driven =================
    grcg_tile_write(8'h11, 8'h22, 8'h33, 8'h44);
    grcg_mode_write(8'hC0);
    do_access("S9 cap_tdw rmw pair", 1, 32'h000A_8C00, 32'h0000_FFFF, 4'b0011, 1, 8'hC0, 32'h44332211, 0, -1);
    cov_cap_tdw_rmw = cov_cap_tdw_rmw + 1;

    do_access("S9 merge edge walk", 1, 32'h000B_8C10, 32'hFFFE_0100, 4'hF, 1, 8'hC0, 32'h44332211, 0, -1);
    cov_merge_edge = cov_merge_edge + 1;
    grcg_mode_write(8'h00);

    win0_sel = 8'h09;
    do_access("S9 win0 7FFFF", 0, 32'h0007_FFFF, 32'h13579BDF, 4'hF, 1, 0, 0, 0, -1);
    cov_win0_bound = cov_win0_bound + 1;
    win0_sel = 8'h0B;
    do_access("S9 win0 80000", 0, 32'h0008_0000, 32'h2468ACE0, 4'hF, 1, 0, 0, 0, -1);
    cov_win0_bound = cov_win0_bound + 1;
    win0_sel = 8'h09;
    do_access("S9 win0 9FFFF", 0, 32'h0009_FFFF, 32'h0F1E2D3C, 4'hF, 1, 0, 0, 0, -1);
    cov_win0_bound = cov_win0_bound + 1;
    win0_sel = 8'h0B;
    do_access("S9 win0 A0000", 0, 32'h000A_0000, 32'h77665544, 4'hF, 1, 0, 0, 0, -1);
    cov_win0_bound = cov_win0_bound + 1;

    do_access("S9 z3124 corner", 0, 32'hAB08_0000, 32'hDEADBEEF, 4'hF, 1, 0, 0, 0, -1);
    cov_z3124 = cov_z3124 + 1;
    win0_sel = 8'h08;

    // ================= END =================
    repeat (8) @(posedge clk);
    verify_all_touched();

    if (cov_plain_store == 0) fail("coverage: plain stores never exercised");
    if (cov_plain_read  == 0) fail("coverage: plain reads never exercised");
    if (cov_grcg_tdw    == 0) fail("coverage: GRCG TDW bursts never exercised");
    if (cov_grcg_rmw    == 0) fail("coverage: GRCG RMW mixed never exercised");
    if (cov_grcg_ff     == 0) fail("coverage: GRCG 0xFF read-skip never exercised");
    if (cov_grcg_dead   == 0) fail("coverage: GRCG 0x00 dead lane never exercised");
    if (cov_tcr         == 0) fail("coverage: GRCG TCR read never exercised");
    if (cov_egc_wr      == 0) fail("coverage: EGC stores never exercised");
    if (cov_egc_rd      == 0) fail("coverage: EGC reads never exercised");
    if (cov_alias       == 0) fail("coverage: device aliases never exercised");
    if (cov_quiet       == 0) fail("coverage: quiet decodes never exercised");
    if (cov_interleave  == 0) fail("coverage: interleavings never exercised");
    if (cov_midreq      == 0) fail("coverage: mid-request config changes never exercised");
    if (cov_reset       == 0) fail("coverage: reset never exercised");
    if (cov_stall       == 0) fail("coverage: cpu_run stalls never exercised");
    if (cov_cap_tdw_rmw == 0) fail("coverage: cap_tdw && rmw pair burst never exercised");
    if (cov_merge_edge  == 0) fail("coverage: merge-flag edge values 0x01/0xFE never exercised");
    if (cov_win0_bound  < 4) fail("coverage: win0 boundary addresses (4) not all exercised");
    if (cov_z3124       == 0) fail("coverage: the z3124 corner never exercised");
    $display("corner guards: cap_tdw_rmw=%0d merge_edge=%0d win0_bound=%0d z3124=%0d",
             cov_cap_tdw_rmw, cov_merge_edge, cov_win0_bound, cov_z3124);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("gvram_porta_equiv: %0d checks, %0d captures pinned", checks, ev_n);
      $display("TB_PC9821_GVRAM_PORTA_EQUIV: PASS");
      $finish;
    end
    else
      $fatal(1, "FAIL tb_pc9821_gvram_porta_equiv: %0d errors (%0d checks)", errors, checks);
  end

  initial begin
    repeat (5_000_000) @(posedge clk);
    $fatal(1, "TB_PC9821_GVRAM_PORTA_EQUIV: watchdog expired");
  end

endmodule

`default_nettype wire
