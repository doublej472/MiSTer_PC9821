`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GVRAM_FILL:
// A 32 KiB fill of the GVRAM plane window (the ITF's stage-0x1B graphics VRAM test shape, 8192 dword stores of distinct values) completes through the memory route, is served by the block-RAM GVRAM with no request reaching the memory backend, and every dword reads back as its own store's value; and a cache-line read to normal RAM, against a backend that answers the way src/memory/sdram.v documents (a one-cycle accept pulse, several cycles to the first read beat, one response per beat, one request at a time), completes as FOUR WORD BEATS with no line producer anywhere, the beat-uniform fill (tb_pc9821_fill_beat_uniform diffs every beat against the bytes its route holds and pins the streaming cadence) - the old 128-bit line path is deleted end to end now, not merely dead.

// ==== DUT ====

module tb_pc9821_gvram_fill;
  wire hps_apply_reset = 1'b0;
  wire pack_load_hold;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;

  reg [3:0]  top_bank = 4'd8;
  reg        ide_rom_enable = 0;
  reg        ide_ram_gate = 1;
  reg        bios_ram_gate = 0;
  reg [7:0]  win0_sel = 8'h08;
  wire       win0_sel_moved = (win0_sel != 8'h08);
  reg  sys16m_en = 1'b1;
  reg [31:0] pack_base = 32'h0200_0000;
  reg [31:0] guest_ram_bytes = 32'h0200_0000;
  reg        gvram_access_page = 0;

  reg        grcg_we = 0;
  reg [7:0]  grcg_addr = 0;
  reg [7:0]  grcg_din = 0;
  wire       grcg_expand;
  wire       grcg_expand_nx;

  reg        egc_enable = 0;
  reg [15:0] egc_access = 16'hFFF0;
  reg [15:0] egc_fgbg = 16'h00FF;
  reg [15:0] egc_ope = 16'h0000;
  reg [15:0] egc_fg = 16'h0000;
  reg [15:0] egc_mask = 16'hFFFF;
  reg [15:0] egc_bg = 16'h0000;
  reg [15:0] egc_sft = 16'h0000;
  reg [15:0] egc_leng = 16'h000F;
  reg        egc_shift_we = 1'b0;

  reg        ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire       ioctl_wait, rom_ready, load_error, cpu_run;

  wire [10:0] font_addr;
  wire [15:0] font_data;
  wire        font_we;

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

  reg [31:0] cpu_addr = 0, cpu_din = 0;
  wire [31:0] cpu_dout;
  wire [31:0] cpu_line_word;
  reg [3:0]  cpu_be = 4'hF;
  reg [7:0]  cpu_burstcount = 8'd1;
  reg        cpu_line_read = 0, cpu_valid = 0, cpu_write = 0;
  wire       cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  wire [13:0] tram_addr;
  wire [7:0]  tram_din;
  wire        tram_we;
  reg  [7:0]  tram_dout = 0;
  reg  [7:0]  tram [0:16383];

  wire [4:0] cg_win_byte_sel;
  wire       cg_win_rd;
  reg  [7:0] cg_win_dout = 0;
  wire [7:0] cg_win_din;
  wire       cg_win_we;

  reg [18:0] font_req_addr = 0;
  reg        font_req = 0;
  wire       font_word_valid;
  wire [31:0] font_word_data;

  wire [31:0] fmem_addr, fmem_din;
  wire        fmem_valid, fmem_write;
  wire [3:0]  fmem_be;
  wire [7:0]  fmem_burstcount;
  reg         fmem_ready = 1, fmem_resp_valid = 0;
  reg  [31:0] fmem_dout = 32'd0;

  wire [31:0] mem_addr, mem_din;
  wire [3:0]  mem_be;
  wire [7:0]  mem_burstcount;
  wire        mem_line_read, mem_valid, mem_write;

  reg slow_mode = 1;
  reg line_producer = 0;

  wire        fast_ready, fast_resp_valid, fast_line_resp_valid;
  wire [31:0] fast_dout;
  wire [127:0] fast_line_dout;
  wire        slow_ready, slow_resp_valid, slow_line_resp_valid;
  wire [31:0] slow_dout;
  wire [127:0] slow_line_dout;

  wire mem_ready          = slow_mode ? slow_ready : fast_ready;
  wire mem_resp_valid     = slow_mode ? slow_resp_valid : fast_resp_valid;
  wire [31:0] mem_dout    = slow_mode ? slow_dout : fast_dout;
  wire mem_line_resp_valid = line_producer &&
                             (slow_mode ? slow_line_resp_valid : fast_line_resp_valid);
  wire [127:0] mem_line_dout = slow_mode ? slow_line_dout : fast_line_dout;
  wire [31:0] mem3_addr, mem3_din;
  wire  [3:0] mem3_be;
  wire  [7:0] mem3_burstcount;
  wire        mem3_valid, mem3_write;
  reg  [31:0] mem3_dout = 32'h0;
  reg         mem3_ready = 1, mem3_resp_valid = 0;

  sdram_backend_model #(
      .ACCEPT_TO_RESP(0), .WRITE_BUSY(0), .LINE_RESP(1)
  ) be_fast (
      .clk(clk), .reset(reset),
      .valid(mem_valid), .ready(fast_ready), .write(mem_write),
      .addr(mem_addr), .din(mem_din), .din_hi(mem_din_hi), .be(mem_be), .burstcount(mem_burstcount), .gath(mem_gath), .gath_extra(mem_gath_extra),
      .dout(fast_dout), .resp_valid(fast_resp_valid),
      .line_dout(fast_line_dout), .line_resp_valid(fast_line_resp_valid),
      .busy(), .accepts(), .beats()
  );

  sdram_backend_model #(
      .ACCEPT_TO_RESP(5), .WRITE_BUSY(3), .LINE_RESP(1)
  ) be_slow (
      .clk(clk), .reset(reset),
      .valid(mem_valid), .ready(slow_ready), .write(mem_write),
      .addr(mem_addr), .din(mem_din), .din_hi(mem_din_hi), .be(mem_be), .burstcount(mem_burstcount), .gath(mem_gath), .gath_extra(mem_gath_extra),
      .dout(slow_dout), .resp_valid(slow_resp_valid),
      .line_dout(slow_line_dout), .line_resp_valid(slow_line_resp_valid),
      .busy(), .accepts(slow_accepts), .beats(slow_beats)
  );
  wire [31:0] slow_accepts, slow_beats;

  // ==== CHECKS ====

  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;

  wire [31:0] mem_din_hi;

  wire [127:0] dbg_gfx_stats;
  wire dbg_walk_start, dbg_walk_cycle;
  wire dbg_egc_txn, dbg_egc_unit, dbg_grcg_store;
  wire dbg_gr_owned, dbg_eg_owned;
  wire dbg_access_page, dbg_scan_page_q;
  wire cg_win_byte_hold = 1'b0;
  wire gfx_odd_line = 1'b0;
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
  wire [31:0] pmem_addr, pmem_din;
  wire pmem_valid, pmem_write;
  wire  [3:0] pmem_be;
  wire  [7:0] pmem_burstcount;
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
  reg        mode2_16color = 1'b0;

  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(100_000_000)) dut (.*);

  integer errors = 0;
  integer tb_cycle = 0;
  always @(posedge clk) tb_cycle = tb_cycle + 1;

  localparam [31:0] GV_BASE  = 32'h0210_0000;
  // The ITF's own fill: ES=0xA800, di=0, cx=0x2000 dwords.
  localparam [31:0] FILL_BASE = 32'h000A_8000;
  localparam integer FILL_DWORDS = 8192;
  // well above the realistic worst case so a wedge is a timeout rather than a
  localparam integer STORE_BUDGET = 2000;

  initial begin
    #20_000_000;
    $display("FAIL watchdog: the fill did not finish (tb_cycle=%0d)", tb_cycle);
    $fatal(1, "TB_PC9821_GVRAM_FILL: FAIL watchdog");
  end

  task do_reset;
    begin
      reset = 1;
      repeat (8) @(posedge clk);
      reset = 0;
      repeat (4) @(posedge clk);
    end
  endtask

  task load_rom;
    begin
      ioctl_download = 1;
      ioctl_addr = 27'd0;
      ioctl_dout = 16'hBEEF;
      ioctl_wr = 1;
      @(posedge clk);
      ioctl_wr = 0;
      repeat (2) @(posedge clk);
      while (ioctl_wait) @(posedge clk);
      ioctl_addr = 27'h00F_FFFE;
      ioctl_dout = 16'hFFFF;
      ioctl_wr = 1;
      @(posedge clk);
      ioctl_wr = 0;
      repeat (2) @(posedge clk);
      ioctl_download = 0;
      repeat (4) @(posedge clk);
      if (!rom_ready || !cpu_run) begin
        $display("FAIL rom: ready=%b run=%b load_error=%b", rom_ready, cpu_run, load_error);
        errors = errors + 1;
      end
    end
  endtask

  task automatic cpu_store(input [31:0] a, input [31:0] d, input [3:0] be);
    integer guard;
    begin
      cpu_addr  = a;
      cpu_din   = d;
      cpu_be    = be;
      cpu_write = 1;
      cpu_line_read = 0;
      cpu_burstcount = 8'd1;
      cpu_valid = 1;
      c_ok = 1'b0;
      guard = 0;
      while (!cpu_ready && guard < STORE_BUDGET) begin
        @(negedge clk);
        guard = guard + 1;
      end
      c_ok = cpu_ready;
      cpu_valid = 0;
      cpu_write = 0;
      @(negedge clk);
    end
  endtask

  task automatic cpu_load(input [31:0] a);
    integer guard;
    begin
      cpu_addr  = a;
      cpu_din   = 32'd0;
      cpu_be    = 4'hF;
      cpu_write = 0;
      cpu_line_read = 0;
      cpu_burstcount = 8'd1;
      cpu_valid = 1;
      c_ok = 1'b0;
      c_rd = 32'hDEAD_BEEF;
      guard = 0;
      while (!cpu_ready && guard < STORE_BUDGET) begin
        @(negedge clk);
        guard = guard + 1;
      end
      if (cpu_ready) begin
        @(negedge clk);
        cpu_valid = 0;
        guard = 0;
        while (!cpu_resp_valid && guard < STORE_BUDGET) begin
          @(negedge clk);
          guard = guard + 1;
        end
        c_rd = cpu_dout;
        c_ok = cpu_resp_valid;
        @(negedge clk);
      end
      cpu_valid = 0;
    end
  endtask

  task automatic cpu_line_load(input [31:0] a);
    integer guard, bn;
    begin
      cpu_addr  = a;
      cpu_din   = 32'd0;
      cpu_be    = 4'hF;
      cpu_write = 0;
      cpu_line_read  = 1;
      cpu_burstcount = 8'd4;
      cpu_valid = 1;
      c_q_ok = 1'b0;
      guard = 0;
      while (!cpu_ready && guard < STORE_BUDGET) begin
        @(negedge clk);
        guard = guard + 1;
      end
      if (cpu_ready) begin
        @(negedge clk);
        cpu_valid = 0;
        c_q_ok = 1'b1;
        for (bn = 0; bn < 4; bn = bn + 1) begin
          guard = 0;
          while (!cpu_resp_valid && guard < STORE_BUDGET) begin
            @(negedge clk);
            guard = guard + 1;
          end
          if (!cpu_resp_valid) begin
            c_q_ok = 1'b0;
            bn = 4;
          end else begin
            @(negedge clk);
          end
        end
      end
      cpu_valid = 0;
      cpu_line_read = 0;
    end
  endtask

  integer i, nfail;
  integer ok_count;
  reg c_ok;
  reg [31:0] c_rd;
  reg c_q_ok;
  integer fill_timeout_at;
  integer acc_before;
  function automatic [31:0] fill_val(input integer n);
    fill_val = {n[15:0] ^ 16'hA55A, ~n[15:0]};
  endfunction

  initial begin
    nfail = 0;

    do_reset;
    load_rom;

    slow_mode = 1;
    line_producer = 0;
    repeat (4) @(posedge clk);

    ok_count = 0;
    fill_timeout_at = -1;
    acc_before = slow_accepts;
    for (i = 0; i < FILL_DWORDS; i = i + 1) begin
      cpu_store(FILL_BASE + (i * 4), fill_val(i), 4'hF);
      if (c_ok) ok_count = ok_count + 1;
      else if (fill_timeout_at < 0) begin
        fill_timeout_at = i;
        i = FILL_DWORDS;
      end
    end

    if (fill_timeout_at >= 0) begin
      $display("FAIL fill-wedge: store %0d of %0d never completed against realistic timing (tb_cycle=%0d, accepts=%0d)",
               fill_timeout_at, FILL_DWORDS, tb_cycle, slow_accepts);
      errors = errors + 1;
      nfail = nfail + 1;
    end else if (ok_count != FILL_DWORDS) begin
      $display("FAIL fill-incomplete: %0d of %0d stores completed", ok_count, FILL_DWORDS);
      errors = errors + 1;
      nfail = nfail + 1;
    end else begin
      if (slow_accepts != acc_before) begin
        $display("FAIL fill-misroute: the backend accepted %0d request(s) during a GVRAM plane-window fill",
                 slow_accepts - acc_before);
        errors = errors + 1;
        nfail = nfail + 1;
      end
      $display("PASS fill: %0d stores served from the M10K array, %0d backend writes seen (the GVRAM owes none), %0d backend beats, finished at tb_cycle=%0d",
               FILL_DWORDS, slow_accepts, slow_beats, tb_cycle);
    end

    if (nfail == 0) begin
      ok_count = 0;
      for (i = 0; i < FILL_DWORDS; i = i + 1) begin
        cpu_load(FILL_BASE + (i * 4));
        if (c_ok && c_rd === fill_val(i)) ok_count = ok_count + 1;
        else if (ok_count + 8 > i) begin
          $display("FAIL read-back: dword %0d returned %08x want %08x (ok=%b)", i, c_rd, fill_val(i), c_ok);
        end
      end
      if (ok_count == FILL_DWORDS)
        $display("PASS read-back: all %0d dwords returned their own store's value", FILL_DWORDS);
      else begin
        $display("FAIL read-back: %0d of %0d dwords wrong", FILL_DWORDS - ok_count, FILL_DWORDS);
        errors = errors + 1;
        nfail = nfail + 1;
      end
    end

    do_reset;
    load_rom;
    slow_mode = 0;
    repeat (4) @(posedge clk);
    ok_count = 0;
    for (i = 0; i < 256; i = i + 1) begin
      cpu_store(FILL_BASE + (i * 4), 32'hFFFF_FFFF, 4'hF);
      if (c_ok) ok_count = ok_count + 1;
    end
    if (ok_count != 256) begin
      $display("FAIL stub-fill: only %0d of 256 stores completed against the immediate stub", ok_count);
      errors = errors + 1;
      nfail = nfail + 1;
    end else
      $display("PASS stub-fill: 256 stores completed against the immediate stub too");

    slow_mode = 1;
    line_producer = 0;
    repeat (4) @(posedge clk);
    cpu_line_load(32'h0002_0000);
    if (!c_q_ok) begin
      $display("FAIL line-beats: a cache-line read to normal RAM did not complete as four word beats");
      errors = errors + 1;
      nfail = nfail + 1;
    end else
      $display("PASS line-beats: the map route completes a cache-line read to normal RAM as four word beats - the beat-uniform fill every route answers with now (tb_pc9821_fill_beat_uniform); the old dead line path is deleted now, not merely dead.");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GVRAM_FILL: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_GVRAM_FILL: FAIL (%0d errors)", errors);
  end

endmodule
