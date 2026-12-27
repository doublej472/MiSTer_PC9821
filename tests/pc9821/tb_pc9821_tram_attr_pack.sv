`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_TRAM_ATTR_PACK: the text RAM stores only the EVEN bytes of its attribute half (pc9821_text_mem keeps the attribute byte of word w, 0xA2000 + 2w, in cell 0x2000 + w) and the guest cannot tell: through the CPU window and the DMA port every code byte and every even attribute byte reads back what was written, no two of them sharing a cell, every odd attribute byte reads 0xFF whatever was written to it, and a store to one leaves its even neighbour unchanged - the Xe10's own rows, docs/probes/VRAM2.TXT `A200wrote= 00 FF 55 AA` read back 00 FF 55 FF and `A000wrote=` the same four bytes read back whole; the memory-switch tail 0xA3FE0-0xA3FFF reads after the reset seed as the machine reported it (docs/probes/MEMSW.TXT, E1 FF 48 FF E1 FF 05 FF ... E1 FF 81 FF, the switch cells A3FE2+4i 48 05 0C 00 01 00 00 81; 0xA3FE0 is seeded 00, the capture's E1 there is DOS's), and a switch cell takes a guest store only while MODE FF1 bit 6 is set; the scanout port reads the attribute of word w at cell 0x2000 + w.

module tb_pc9821_tram_attr_pack;
  wire hps_apply_reset = 1'b0;
  wire pack_load_hold;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  reg [3:0] top_bank = 4'd8;
  reg ide_rom_enable = 0;
  reg ide_ram_gate = 1;
  reg bios_ram_gate = 0;
  reg top_shadow_en = 0;
  reg  soft_reboot = 1'b0;
  reg [7:0] win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg  sys16m_en = 1'b1;
  reg [31:0] pack_base = 32'h0200_0000;
  reg [31:0] guest_ram_bytes = 32'h0200_0000;
  reg gvram_access_page = 0;
  reg        egc_enable = 1'b0;
  reg [15:0] egc_access = 16'hFFF0;
  reg [15:0] egc_fgbg = 16'h00FF;
  reg [15:0] egc_ope = 16'h0000;
  reg [15:0] egc_fg = 16'h0000;
  reg [15:0] egc_mask = 16'hFFFF;
  reg [15:0] egc_bg = 16'h0000;
  reg [15:0] egc_sft = 16'h0000;
  reg [15:0] egc_leng = 16'h000F;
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
  wire [7:0] tram_dout;
  reg        mode1_bit6 = 1'b0;
  reg        vid_ce = 1'b0;
  reg [13:0] vid_addr = 14'd0;
  wire [7:0] vid_q;
  pc9821_text_mem u_tmem (
      .clk(clk), .rst_n(!reset),
      .cpu_addr(tram_addr), .cpu_din(tram_din), .cpu_we(tram_we), .cpu_dout(tram_dout),
      .pixel_ce(vid_ce), .vid_addr(vid_addr), .vid_q(vid_q),
      .mode1_bit6(mode1_bit6), .cfg_fdd_mode(3'd0));
  wire [5:0] cg_win_byte_sel;
  wire cg_win_rd;
  reg [7:0] cg_win_dout = 0;
  wire [7:0] cg_win_din;
  wire cg_win_we;
  reg [18:0] font_req_addr = 0;
  reg font_req = 0;
  wire font_word_valid;
  wire [31:0] font_word_data;
  wire [31:0] fmem_addr, fmem_din;
  wire fmem_valid, fmem_write;
  wire [3:0] fmem_be;
  wire [7:0] fmem_burstcount;
  reg fmem_ready = 1, fmem_resp_valid = 0;
  reg [31:0] fmem_dout = 32'd0;

  wire [31:0] mem_addr, mem_din;
  reg [31:0] mem_dout = 32'hA5A55A5A;
  reg [127:0] mem_line_dout = 128'h0123456789ABCDEFFEDCBA9876543210;
  wire [3:0] mem_be;
  wire [7:0] mem_burstcount;
  wire mem_line_read, mem_valid, mem_write;
  reg mem_ready = 0, mem_resp_valid = 0, mem_line_resp_valid = 0;
  wire [31:0] mem3_addr, mem3_din;
  wire  [3:0] mem3_be;
  wire  [7:0] mem3_burstcount;
  wire        mem3_valid, mem3_write;
  reg  [31:0] mem3_dout = 32'h0;
  reg         mem3_ready = 1, mem3_resp_valid = 0;

  // ==== DUT ====
  reg        grcg_we = 0;
  reg  [7:0] grcg_addr = 0;
  reg  [7:0] grcg_din = 0;
  wire       grcg_expand;
  wire       grcg_expand_nx;

  reg        scan_enable = 0;

  reg        gvram_timing_xe10 = 0, gvram_gfx_scan_on = 0, gvram_crt31k = 0;
  reg        scan_line_tick = 0;
  reg        scan_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel;
  wire        line_ready;

  reg [1:0] ems_state = 2'd0;

  wire [31:0] mem_din_hi;

  wire [127:0] dbg_gfx_stats;
  wire dbg_walk_start, dbg_walk_cycle;
  wire dbg_egc_txn, dbg_egc_unit, dbg_grcg_store;
  wire dbg_gr_owned, dbg_eg_owned;
  wire dbg_access_page, dbg_scan_page_q;
  wire cg_win_byte_hold = 1'b0;
  wire gfx_odd_line = 1'b0;
  wire gfx_line_double = 1'b0;
  reg  [31:0] dma_addr = 32'd0;
  wire [31:0] dma_snoop_addr;
  wire [31:0] dma_addr_nx = dma_addr;
  wire        dma_load    = !dma_valid;
  reg  [31:0] dma_din  = 32'd0;
  reg   [3:0] dma_be   = 4'd0;
  reg         dma_valid = 1'b0;
  reg         dma_write = 1'b0;
  wire        dma_load_write = dma_write;
  wire        dma_ready, dma_resp_valid;
  wire [31:0] dma_dout;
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
  wire [31:0] pmem_addr, pmem_din;
  wire pmem_valid, pmem_write;
  wire  [3:0] pmem_be;
  wire  [7:0] pmem_burstcount;
  wire pmem_ready = 1'b1;
  wire [31:0] pmem_dout = 32'b0;
  wire pmem_resp_valid = 1'b0;
  wire scan_dot_ce = 1'b0;
  wire scan_dot_act = 1'b1;
  wire scan_walk_page = 1'b0;

  wire        mem_gath;
  wire [440:0] mem_gath_extra;
  wire  [1:0] sdram_size = 2'd2;
  wire dbg_pw_owned;

  reg  [1:0] d8_bank = 2'b00;
  reg        mode2_16color = 1'b0;

  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(100_000_000)) dut (.*);
  // ==== THE BACKEND: the bridge's launch/ack contract, minus the hiding $fatal ====
  localparam integer ACK_LAT  = 4;
  localparam integer RESP_LAT = 2;

  localparam [1:0] B_IDLE = 2'd0, B_RUN = 2'd1, B_ACK = 2'd2;
  reg  [1:0] b_state;
  reg  [2:0] b_cnt;
  reg        b_cap_write;
  reg [31:0] b_cap_addr, b_cap_din;
  reg  [3:0] b_cap_be;
  reg [31:0] b_mem [0:4095];
  integer    b_commits;
  integer    b_payload_moves;
  reg [31:0] b_c_addr [0:7];
  reg [31:0] b_c_din  [0:7];
  reg  [3:0] b_c_be   [0:7];
  reg        b_c_wr   [0:7];
  reg        b_resp_pending;
  reg  [2:0] b_resp_delay;
  reg [31:0] b_resp_addr;
  integer    bi;

  always @(posedge clk) begin
    if (reset) begin
      b_state <= B_IDLE;
      b_cnt <= 3'd0;
      b_cap_write <= 1'b0; b_cap_addr <= 32'd0; b_cap_din <= 32'd0; b_cap_be <= 4'd0;
      b_commits <= 0;
      b_payload_moves <= 0;
      b_resp_pending <= 1'b0;
      b_resp_delay <= 3'd0;
      b_resp_addr <= 32'd0;
      mem_ready <= 1'b0;
      mem_resp_valid <= 1'b0;
    end else begin
      mem_ready <= 1'b0;
      mem_resp_valid <= 1'b0;
      case (b_state)
        B_IDLE: if (mem_valid) begin
          b_state <= B_RUN;
          b_cnt <= ACK_LAT[2:0];
          b_cap_write <= mem_write;
          b_cap_addr  <= mem_addr;
          b_cap_din   <= mem_din;
          b_cap_be    <= mem_be;
        end
        B_RUN: begin
          if ((mem_addr !== b_cap_addr) || (mem_din !== b_cap_din) ||
              (mem_be !== b_cap_be) || (mem_write !== b_cap_write))
            b_payload_moves <= b_payload_moves + 1;
          if (b_cnt != 3'd0) b_cnt <= b_cnt - 3'd1;
          else begin
            b_c_addr[b_commits[2:0]] <= b_cap_addr;
            b_c_din [b_commits[2:0]] <= b_cap_din;
            b_c_be  [b_commits[2:0]] <= b_cap_be;
            b_c_wr  [b_commits[2:0]] <= b_cap_write;
            b_commits <= b_commits + 1;
            if (b_cap_write) begin
              if (b_cap_be[0]) b_mem[b_cap_addr[13:2]][7:0]   <= b_cap_din[7:0];
              if (b_cap_be[1]) b_mem[b_cap_addr[13:2]][15:8]  <= b_cap_din[15:8];
              if (b_cap_be[2]) b_mem[b_cap_addr[13:2]][23:16] <= b_cap_din[23:16];
              if (b_cap_be[3]) b_mem[b_cap_addr[13:2]][31:24] <= b_cap_din[31:24];
            end else begin
              b_resp_pending <= 1'b1;
              b_resp_delay   <= RESP_LAT[2:0];
              b_resp_addr    <= b_cap_addr;
            end
            mem_ready <= 1'b1;
            b_state <= B_ACK;
          end
        end
        B_ACK: b_state <= B_IDLE;
        default: b_state <= B_IDLE;
      endcase
      if (b_resp_pending) begin
        if (b_resp_delay != 3'd0) b_resp_delay <= b_resp_delay - 3'd1;
        else begin
          mem_dout <= b_mem[b_resp_addr[13:2]];
          mem_resp_valid <= 1'b1;
          b_resp_pending <= 1'b0;
        end
      end
    end
  end

  // ==== STIMULUS ====
  integer errors = 0;

  task automatic send_word(input [26:0] addr, input [15:0] data);
    begin
      while (ioctl_wait) @(negedge clk);
      @(negedge clk);
      ioctl_addr = addr;
      ioctl_dout = data;
      ioctl_wr = 1;
      @(negedge clk);
      ioctl_wr = 0;
    end
  endtask

  integer hole_commits = 0;
  integer commits_seen = 0;
  always @(posedge clk) begin
    if (!reset && (b_commits > commits_seen)) begin
      commits_seen <= b_commits;
      if (b_cap_write && (b_cap_addr[31:14] == 18'h00028))
        hole_commits <= hole_commits + 1;
    end
  end

  task automatic dma_byte(input [31:0] addr, input is_write, input [7:0] b, output [31:0] rd);
    integer g, seen, hold, resps;
    begin
      dma_addr  = addr;
      dma_din   = {4{b}};
      dma_be    = 4'b0001 << addr[1:0];
      dma_write = is_write;
      @(negedge clk);
      dma_valid = 1'b1;
      seen = 0; hold = 0; resps = 0; rd = 32'hXXXX_XXXX;
      g = 0;
      while (!(seen && hold >= 2) && g < 400) begin
        @(negedge clk);
        if (!seen && dma_valid && dma_ready) begin
          seen = 1;
          $display("DMA_LAT %s a=%08x %0d clk", is_write ? "WR" : "RD", addr, g + 1);
        end
        if (seen) begin
          if (hold >= 1) dma_valid = 1'b0;
          hold = hold + 1;
        end
        if (dma_resp_valid) begin resps = resps + 1; rd = dma_dout; end
        g = g + 1;
      end
      dma_valid = 1'b0;
      if (!seen) $fatal(1, "TB_PC9821_TRAM_ATTR_PACK: FAIL (the DMA byte at %08x was never accepted)", addr);
      for (g = 0; g < 40; g = g + 1) begin
        @(negedge clk);
        if (dma_resp_valid) begin resps = resps + 1; rd = dma_dout; end
      end
      if (!is_write && resps != 1) begin
        $display("FAIL the DMA read at %08x saw %0d response(s), expected exactly 1", addr, resps);
        errors = errors + 1;
      end
      if (is_write && resps != 0) begin
        $display("FAIL the DMA write at %08x drew %0d response(s), expected none", addr, resps);
        errors = errors + 1;
      end
    end
  endtask

  task automatic cpu_read(input [31:0] addr, output [31:0] rd);
    integer g, seen, hold, resps;
    begin
      cpu_addr = addr; cpu_be = 4'hF; cpu_burstcount = 8'd1; cpu_line_read = 1'b0;
      cpu_write = 1'b0; cpu_valid = 1'b1;
      seen = 0; hold = 0; resps = 0; rd = 32'hXXXX_XXXX;
      g = 0;
      while (!(seen && hold >= 2) && g < 400) begin
        @(negedge clk);
        if (!seen && cpu_valid && cpu_ready) seen = 1;
        if (seen) begin
          if (hold >= 1) cpu_valid = 1'b0;
          hold = hold + 1;
        end
        if (cpu_resp_valid) begin resps = resps + 1; rd = cpu_dout; end
        g = g + 1;
      end
      cpu_valid = 1'b0;
      if (!seen) $fatal(1, "TB_PC9821_TRAM_ATTR_PACK: FAIL (the CPU read at %08x was never accepted)", addr);
      for (g = 0; g < 40; g = g + 1) begin
        @(negedge clk);
        if (cpu_resp_valid) begin resps = resps + 1; rd = cpu_dout; end
      end
      if (resps != 1) begin
        $display("FAIL the CPU read at %08x saw %0d response(s), expected exactly 1", addr, resps);
        errors = errors + 1;
      end
    end
  endtask

  task automatic expect_word(input [8*40-1:0] tag, input [31:0] got, input [31:0] mask,
                             input [31:0] want);
    begin
      if ((got & mask) !== (want & mask)) begin
        $display("FAIL %0s: read %08x (mask %08x), want %08x", tag, got, mask, want);
        errors = errors + 1;
      end
    end
  endtask

  task automatic cpu_store(input [31:0] addr, input [31:0] data, input [3:0] be);
    integer g;
    begin
      @(negedge clk);
      cpu_addr = addr; cpu_din = data; cpu_be = be; cpu_burstcount = 8'd1;
      cpu_line_read = 1'b0; cpu_write = 1'b1; cpu_valid = 1'b1;
      #1;
      g = 0;
      while (!cpu_ready && g < 400) begin @(negedge clk); #1; g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_TRAM_ATTR_PACK: FAIL (the CPU write at %08x was never accepted)", addr);
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0;
      repeat (4) @(negedge clk);
    end
  endtask

  function automatic [7:0] pat(input [13:0] a, input [7:0] salt);
    pat = a[8:1] ^ {a[12:9], a[12:9]} ^ {7'd0, a[0]} ^ salt;
  endfunction
  function automatic [31:0] pat_word(input [13:0] a, input [7:0] salt);
    pat_word = {pat(a + 14'd3, salt), pat(a + 14'd2, salt), pat(a + 14'd1, salt), pat(a, salt)};
  endfunction

// ==== CHECKS ====

  initial begin
    #80_000_000;
    $fatal(1, "TB_PC9821_TRAM_ATTR_PACK: watchdog timeout (no verdict reached)");
  end

  reg [31:0] rd, want;
  reg [7:0] tail [0:31];
  integer i, k, bad;
  initial begin
    // docs/probes/MEMSW.TXT's TRAM TAIL rows, 0xA3FE0 as the seed leaves it (00).
    tail[0]  = 8'h00; tail[1]  = 8'hFF; tail[2]  = 8'h48; tail[3]  = 8'hFF;
    tail[4]  = 8'hE1; tail[5]  = 8'hFF; tail[6]  = 8'h05; tail[7]  = 8'hFF;
    tail[8]  = 8'hE1; tail[9]  = 8'hFF; tail[10] = 8'h0C; tail[11] = 8'hFF;
    tail[12] = 8'hE1; tail[13] = 8'hFF; tail[14] = 8'h00; tail[15] = 8'hFF;
    tail[16] = 8'hE1; tail[17] = 8'hFF; tail[18] = 8'h01; tail[19] = 8'hFF;
    tail[20] = 8'hE1; tail[21] = 8'hFF; tail[22] = 8'h00; tail[23] = 8'hFF;
    tail[24] = 8'hE1; tail[25] = 8'hFF; tail[26] = 8'h00; tail[27] = 8'hFF;
    tail[28] = 8'hE1; tail[29] = 8'hFF; tail[30] = 8'h81; tail[31] = 8'hFF;
    reset = 1;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);
    ioctl_download = 1;
    send_word(27'd0, 16'hBEEF);
    send_word(27'h00F_FFFE, 16'hFFFF);
    repeat (2) @(posedge clk);
    ioctl_download = 0;
    begin : wait_rom
      integer g;
      g = 0;
      while (!rom_ready && g < 400) begin @(negedge clk); g = g + 1; end
    end
    if (!rom_ready || !cpu_run || load_error)
      $fatal(1, "TB_PC9821_TRAM_ATTR_PACK: FAIL (the pack download did not release the CPU)");
    repeat (4) @(negedge clk);

    for (i = 0; i < 8; i = i + 1) begin
      cpu_read(32'h000A_3FE0 + i * 4, rd);
      want = {tail[i*4+3], tail[i*4+2], tail[i*4+1], tail[i*4]};
      if (rd !== want) begin
        $display("FAIL tail %08x: read %08x, want %08x (docs/probes/MEMSW.TXT)", 32'h000A_3FE0 + i * 4, rd, want);
        errors = errors + 1;
      end
    end

    // ---- the machine's own rows: docs/probes/VRAM2.TXT A000 and A200 ----
    cpu_store(32'h000A_0000, 32'hAA55_FF00, 4'hF);
    cpu_read(32'h000A_0000, rd);
    expect_word("A0000 wrote 00 FF 55 AA", rd, 32'hFFFF_FFFF, 32'hAA55_FF00);
    cpu_store(32'h000A_2000, 32'hAA55_FF00, 4'hF);
    cpu_read(32'h000A_2000, rd);
    expect_word("A2000 wrote 00 FF 55 AA", rd, 32'hFFFF_FFFF, 32'hFF55_FF00);

    for (i = 0; i < 16'h0FF8; i = i + 1)
      cpu_store(32'h000A_0000 + i * 4, pat_word(14'(i * 4), 8'h3C), 4'hF);
    bad = 0;
    for (i = 0; i < 16'h0FF8; i = i + 1) begin
      cpu_read(32'h000A_0000 + i * 4, rd);
      want = pat_word(14'(i * 4), 8'h3C);
      if (i >= 16'h0800) want = {8'hFF, want[23:16], 8'hFF, want[7:0]};
      if (rd !== want) begin
        if (bad < 8) $display("FAIL fill %08x: read %08x, want %08x", 32'h000A_0000 + i * 4, rd, want);
        bad = bad + 1;
      end
    end
    if (bad != 0) begin
      $display("FAIL %0d of the %0d filled dwords read back wrong", bad, 16'h0FF8);
      errors = errors + 1;
    end

    for (k = 0; k < 3; k = k + 1) begin
      i = (k == 0) ? 0 : (k == 1) ? 12'h123 : 12'hFEF;
      @(negedge clk); vid_addr = 14'h2000 + 14'(i); vid_ce = 1'b1;
      @(negedge clk); vid_ce = 1'b0;
      if (vid_q !== pat(14'h2000 + 14'(i * 2), 8'h3C)) begin
        $display("FAIL scanout cell %04x: read %02x, want %02x (the attribute of word %03x)",
                 14'h2000 + 14'(i), vid_q, pat(14'h2000 + 14'(i * 2), 8'h3C), i);
        errors = errors + 1;
      end
    end

    dma_byte(32'h000A_2010, 1'b1, 8'h3C, rd);
    dma_byte(32'h000A_2011, 1'b1, 8'hC3, rd);
    dma_byte(32'h000A_1001, 1'b1, 8'h7E, rd);
    cpu_read(32'h000A_2010, rd);
    expect_word("A2010 after DMA 3C, C3", rd, 32'hFFFF_FFFF,
                {8'hFF, pat(14'h2012, 8'h3C), 8'hFF, 8'h3C});
    dma_byte(32'h000A_2011, 1'b0, 8'h00, rd);
    expect_word("dma read A2011 (odd attribute)", rd, 32'h0000_FF00, 32'h0000_FF00);
    dma_byte(32'h000A_2010, 1'b0, 8'h00, rd);
    expect_word("dma read A2010", rd, 32'h0000_00FF, 32'h0000_003C);
    dma_byte(32'h000A_1001, 1'b0, 8'h00, rd);
    expect_word("dma read A1001", rd, 32'h0000_FF00, 32'h0000_7E00);

    cpu_store(32'h000A_3FE8, 32'h2211_0000, 4'b1100);
    cpu_read(32'h000A_3FE8, rd);
    expect_word("A3FEA with bit 6 off", rd, 32'hFFFF_FFFF, {8'hFF, tail[10], 8'hFF, tail[8]});
    mode1_bit6 = 1'b1;
    cpu_store(32'h000A_3FE8, 32'h2211_0000, 4'b1100);
    cpu_read(32'h000A_3FE8, rd);
    expect_word("A3FEA with bit 6 on", rd, 32'hFFFF_FFFF, {8'hFF, 8'h11, 8'hFF, tail[8]});
    cpu_store(32'h000A_3FF8, 32'h0000_3344, 4'b0011);
    cpu_read(32'h000A_3FF8, rd);
    expect_word("A3FF8 attribute", rd, 32'hFFFF_FFFF, {8'hFF, tail[26], 8'hFF, 8'h44});
    mode1_bit6 = 1'b0;

// ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_TRAM_ATTR_PACK: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_TRAM_ATTR_PACK: FAIL (%0d errors)", errors);
    end
  end

endmodule

`default_nettype wire
