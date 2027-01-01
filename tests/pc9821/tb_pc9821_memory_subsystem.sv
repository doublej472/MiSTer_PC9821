`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MEMORY_SUBSYSTEM:
// ROM loading and bus arbitration: the CPU is held until the ROM has loaded, and the load/arbitration handshake grants the bus correctly afterwards. The absent ROM area at 0xC0000-0xD7FFF is a route of its own: a read returns all ones in z486's accept-then-respond phases with no backend transaction, an instruction fetch returns four all-ones words, and a store is swallowed. THE 12 KiB HOLE BETWEEN THE TEXT RAM AND THE PLANES, 0xA5000-0xA7FFF, is the same shape, because the machine reads 0xFF there and discards stores (docs/probes/VRAM.TXT:141-142): the direct address must not reach the backend, must answer all ones, and must swallow its stores, while 0xA4FFF stays the CG window's and 0xA8000 the B plane's, and window 0 at 0x0461 = 0x0A claims none of them, its page being RAM of its own on the machine (docs/probes/DMAROUTE-XE10.TXT W1/W2). It also carries the JIS KU-BANK SWEEP, the LOADER half of the font contract: one JIS code from each bank of the FONT.ROM grid and the region's top word, driven through the real pack download, each reach SDRAM at their own pack address (0x81800 + the bank's offset) and none reaches the font store, so a word slice that is a bit too narrow (aliasing a bank onto another's store word) fails and the log names the bank; the scanout half (the walker's fetch renders the dump's bytes) is tb_pc9821_gdc_text's. THE 0x1E8E-GATED IDE WORK RAM AT 0xDA000-0xDBFFF IS THE MACHINE'S OWN GATE (docs/probes/SHADOWW.TXT:226-231: the 1E8E read-back runs FE FF FE through the 0x80/0x81/restore writes, the DA000 marker reads back FFFF under 0x80 and 5AA5 under 0x81, and the IDE ROM's work bytes reappear under 0x81): with the gate clear the window takes the absent route's own shape - all ones, stores swallowed, no backend transaction - and with it set the same address is ordinary RAM that takes the store at 0xDA000 and answers the read from it. THE TAIL ABOVE IT, 0xDC000-0xDFFFF, IS ABSENT IN BOTH GATE STATES (docs/probes/SHADOW.TXT:201-213 reads 0xFF over all 12 x 2 KiB blocks of the DA000..DFFFF region with the gate clear, ffblocks=000C; QEMU models the rest of the 0xD8000 window as rom_empty): all ones and swallowed stores whatever 0x1E8E holds, the gate-ON state measured as well (docs/probes/XE10CFG-XE10-CFGWR.TXT:9-13: with 0x1E8E written 0x81 the sixteen bytes at 0xDC000 read FF as found, gated, after a marker write and restored). THE DOWNLOAD GATE HAS NO LIVE ioctl TERM (docs/dev/timing.md, the download gate): in the cycle the ioctl_download of a reload rises the CPU still runs and the loader does not own the backend, in the next cycle the CPU is held and the loader owns it, cpu_run rises in the second cycle after the download falls, a platform reset with the pack loaded keeps cpu_run high, and an out-of-range word keeps the CPU held after the download.

module tb_pc9821_memory_subsystem;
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

  localparam integer NJIS = 9;
  localparam [7:0]  jis_ku   [0:NJIS-1] = '{8'h21, 8'h24, 8'h30, 8'h40, 8'h4f, 8'h50, 8'h60, 8'h70, 8'h7c};
  localparam [7:0]  jis_ten  [0:NJIS-1] = '{8'h29, 8'h22, 8'h21, 8'h21, 8'h21, 8'h22, 8'h21, 8'h21, 8'h21};
  localparam [19:0] jis_rel  [0:NJIS-1] = '{20'h00120, 20'h02440, 20'h0b420, 20'h17420, 20'h22820,
                                            20'h23440, 20'h2f420, 20'h3b420, 20'h44420};
  localparam [15:0] jis_data [0:NJIS-1] = '{16'h0300, 16'h0200, 16'h3f00, 16'h1021, 16'h7f02,
                                            16'h7f00, 16'h107f, 16'h7c00, 16'h1408};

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
  reg [7:0] tram [0:16383];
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
  reg [127:0] mem_line_dout = 128'h0123456789ABCDEFFEDCBA9876543210;
  wire [3:0] mem_be;
  wire [7:0] mem_burstcount;
  wire mem_line_read, mem_valid, mem_write;
  reg mem_ready = 1, mem_resp_valid = 0, mem_line_resp_valid = 0;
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
  reg        scan_walk_page = 0;
  reg [14:0] scan_line_base = 0;
  reg  [6:0] line_rd_addr = 0;
  reg        line_rd_sel = 0;
  wire [31:0] line_data;
  wire        line_sel;
  wire        line_ready;

  wire [1:0] ems_state;

  wire [31:0] mem_din_hi;

  wire [127:0] dbg_gfx_stats;
  wire dbg_walk_start, dbg_walk_cycle;
  wire dbg_egc_txn, dbg_egc_unit, dbg_grcg_store;
  wire dbg_gr_owned, dbg_eg_owned;
  wire dbg_access_page, dbg_scan_page_q;
  wire cg_win_byte_hold = 1'b0;
  wire gfx_odd_line = 1'b0;
  wire gfx_line_double = 1'b0;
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

  reg  [1:0] d8_bank = 2'b00;
  reg        mode2_16color = 1'b0;

  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  wire cpu_reset_n = 1'b1;
  wire cpu_mem_busy;
  pc9821_memory_subsystem #(.SYS_CLOCK_HZ(100_000_000)) dut (.*);

  reg [3:0] gv_rd_left = 4'd0;
  reg [1:0] gv_rd_st   = 2'd0;
  always @(posedge clk) begin
    case (gv_rd_st)
      2'd0: if (mem_valid && mem_ready && !mem_write && (mem_addr[31:18] == 14'h082)) begin
              mem_resp_valid <= 1'b1;
              mem_dout       <= 32'h0000_0000;
              gv_rd_st       <= (mem_burstcount <= 8'd1) ? 2'd2 : 2'd1;
              gv_rd_left     <= mem_burstcount - 4'd1;
            end
      2'd1: begin
              mem_resp_valid <= 1'b1;
              mem_dout       <= 32'h0000_0000;
              gv_rd_left     <= gv_rd_left - 4'd1;
              if (gv_rd_left == 4'd1) gv_rd_st <= 2'd2;
            end
      default: begin
              mem_resp_valid <= 1'b0;
              gv_rd_st       <= 2'd0;
            end
    endcase
  end

  reg        w0_mon_on = 1'b0;
  integer    w0_mon_hits = 0;
  reg [31:0] w0_mon_addr = 32'd0;
  always @(posedge clk) if (w0_mon_on && mem_valid && mem_ready && mem_write) begin
    w0_mon_hits = w0_mon_hits + 1;
    w0_mon_addr = mem_addr;
  end
  integer errors = 0;
  integer gbeat = 0;
  integer saw_tram = 0, saw_cg = 0, saw_open = 0, saw_gvram = 0;
  integer writes = 0;
  integer w0 = 0;
  integer g0 = 0;
  integer font_writes = 0;
  reg [17:0] last_font_addr;
  reg [15:0] last_font_data;
  reg [31:0] last_write_addr, last_write_data;
  reg [3:0] last_write_be;
  always @(posedge clk) begin
    if (mem_valid && mem_ready && mem_write) begin
      writes = writes + 1;
      last_write_addr = mem_addr;
      last_write_data = mem_din;
      last_write_be = mem_be;
    end
    if (tram_we) begin
      tram[tram_addr] <= tram_din;
      tram_dout <= tram_din;
    end else tram_dout <= tram[tram_addr];
    if (font_we) begin
      font_writes = font_writes + 1;
      last_font_addr = font_addr;
      last_font_data = font_data;
    end
  end

  // ==== ROUTE-OWNERSHIP MONITORS ====
  always @(posedge clk) begin
    if (!reset) begin
      if (cpu_ready && !cpu_run) begin
        $display("FAIL route-ownership: CPU was accepted while cpu_run was low (loader owns backend)");
        errors = errors + 1;
      end
    end
  end

  // ==== STIMULUS ====

  integer wn;
  task automatic wait_write(input integer base);
    begin
      for (wn = 0; wn < 200 && writes == base; wn = wn + 1) @(negedge clk);
    end
  endtask

  task automatic drain_gvram;
    begin
      while (cpu_mem_busy) @(negedge clk);
      repeat (2) @(negedge clk);
    end
  endtask

  task automatic read_gvram_word(input [31:0] addr, input [3:0] be, output [31:0] data);
    integer rg;
    begin
      drain_gvram;
      @(negedge clk);
      cpu_addr = addr;
      cpu_be = be;
      cpu_line_read = 0;
      cpu_write = 0;
      cpu_valid = 1;
      rg = 0;
      while (!cpu_ready && rg < 200) begin @(negedge clk); rg = rg + 1; end
      @(negedge clk);
      cpu_valid = 0;
      rg = 0;
      while (!cpu_resp_valid && rg < 200) begin @(negedge clk); rg = rg + 1; end
      #1;
      data = cpu_dout;
      @(negedge clk);
      cpu_be = 4'hF;
    end
  endtask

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

  task automatic check_valid_held_pair(input [31:0] addr_a, input [31:0] addr_b,
                                      input is_write);
    integer guard;
    begin
      @(negedge clk);
      cpu_addr = addr_a;
      cpu_din = 32'h0000_5A00;
      cpu_be = 4'hF;
      cpu_line_read = 0;
      cpu_write = is_write;
      cpu_valid = 1;
      guard = 0;
      while (!cpu_ready && guard < 200) begin
        @(negedge clk);
        guard = guard + 1;
      end
      if (!cpu_ready) begin
        $display("FAIL valid-held pair: the FIRST access at %08x never got ready", addr_a);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_addr = addr_b;
      guard = 0;
      while (!cpu_ready && guard < 200) begin
        @(negedge clk);
        guard = guard + 1;
      end
      if (!cpu_ready) begin
        $display("FAIL valid-held pair: the second access at %08x never got ready -- the responder waits for cpu_valid to drop",
                 addr_b);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      repeat (8) @(negedge clk);
    end
  endtask
  task automatic check_no_stolen_answer;
    integer guard;
    begin
      tram[14'h3FE0] = 8'h12; tram[14'h3FE1] = 8'h34;
      tram[14'h3FE2] = 8'h56; tram[14'h3FE3] = 8'h78;
      mem_dout = 32'hA5A5_5A5A;
      @(negedge clk);
      cpu_addr      = 32'h000A_3FE0;
      cpu_be        = 4'hF;
      cpu_write     = 0;
      cpu_line_read = 0;
      cpu_valid     = 1;
      guard = 0;
      while (!cpu_resp_valid && guard < 200) begin
        @(negedge clk);
        guard = guard + 1;
      end
      if (!cpu_resp_valid) begin
        $display("FAIL stolen-answer: the TRAM route never answered 000A3FE0");
        errors = errors + 1;
      end
      mem_resp_valid = 1;
      #1;
      if (cpu_dout === 32'hA5A5_5A5A) begin
        $display("FAIL stolen-answer: the mapper stole TRAM response with backend data %08x", cpu_dout);
        errors = errors + 1;
      end
      mem_resp_valid = 0;
      @(negedge clk);
      cpu_valid = 0;
      repeat (8) @(negedge clk);
    end
  endtask
    // ==== THE SHARED BACKEND DOES NOT OBEY THE RESPONDER CONTRACT, AND THE
    task automatic check_slow_backend_response(input integer resp_delay);
      integer i;
      begin
        @(negedge clk);
        mem_ready      = 1'b0;
        mem_resp_valid = 1'b0;
        cpu_addr       = 32'h0002_0000;
        cpu_be         = 4'hF;
        cpu_write      = 1'b0;
        cpu_line_read  = 1'b0;
        cpu_burstcount = 8'd1;
        cpu_valid      = 1'b1;
        repeat (2) @(negedge clk);
        mem_ready = 1'b1;
        #1;
        if (!mem_valid || !cpu_ready) begin
          $display("FAIL slow-backend: the mapper was not accepted for 00020000 (mem_valid=%b cpu_ready=%b)",
                   mem_valid, cpu_ready);
          errors = errors + 1;
        end
        @(negedge clk);
        mem_ready = 1'b0;
        cpu_valid = 1'b0;
        for (i = 0; i < resp_delay; i = i + 1) begin
          @(negedge clk);
          if (cpu_resp_valid) begin
            $display("FAIL slow-backend: the mapper answered %0d cycles before the backend gave a response",
                     resp_delay - i);
            errors = errors + 1;
          end
        end
        mem_dout       = 32'hA5A5_1234;
        mem_resp_valid = 1'b1;
        #1;
        if (!cpu_resp_valid) begin
          $display("FAIL slow-backend: the mapper dropped its own response %0d cycles after the accept -- the CPU waits forever",
                   resp_delay);
          errors = errors + 1;
        end
        else if (cpu_dout !== 32'hA5A5_1234) begin
          $display("FAIL slow-backend: the CPU was answered with %08x, not the backend's data",
                   cpu_dout);
          errors = errors + 1;
        end
        mem_resp_valid = 1'b0;
        mem_dout       = 32'h0;
        mem_ready      = 1'b1;
        repeat (3) @(negedge clk);
      end
    endtask

  // ==== BLACK-BOX ROUTE PROBE: classify each address purely from public downstream ports ====
  // Returns route bitmask: [0]=backend(mem_valid), [1]=TRAM, [2]=CG(cg_win_rd), [3]=open-bus(FFFF_FFFF), [4]=GVRAM.
  task automatic probe_route_bb(input [31:0] a, input [7:0] win, output [4:0] hit_mask);
    integer g;
    reg saw_mem, saw_cg, saw_resp;
    reg [31:0] rd_val;
    begin
      hit_mask = 5'd0;
      saw_mem = 1'b0; saw_cg = 1'b0; saw_resp = 1'b0;
      rd_val = 32'h0;
      // Distinct sentinels so every route returns a recognizable signature:
      // backend -> 32'hBEEF_0001, CG -> 8'h33, TRAM -> 8'h22, open-bus -> 32'hFFFF_FFFF.
      cg_win_dout = 8'h33;
      mem_dout    = 32'hBEEF_0001;
      @(negedge clk);
      win0_sel      = win;
      cpu_addr      = a;
      cpu_be        = 4'b0001 << a[1:0];
      cpu_write     = 1'b0;
      cpu_line_read = 1'b0;
      cpu_burstcount = 8'd1;
      cpu_valid     = 1'b1;
      #1;
      g = 0;
      while (!cpu_ready && g < 200) begin
        if (mem_valid) saw_mem = 1'b1;
        if (cg_win_rd) saw_cg  = 1'b1;
        @(negedge clk);
        #1;
        g = g + 1;
      end
      if (mem_valid) saw_mem = 1'b1;
      if (cg_win_rd) saw_cg  = 1'b1;
      // One negedge crosses the posedge that accepts the request (cpu_valid && cpu_ready).
      @(negedge clk);
      cpu_valid = 1'b0;
      #1;
      if (saw_mem) begin
        mem_resp_valid = 1'b1;
        #1;
        if (cpu_resp_valid) begin saw_resp = 1'b1; rd_val = cpu_dout; end
        @(negedge clk);
        mem_resp_valid = 1'b0;
      end else begin
        if (cpu_resp_valid) begin saw_resp = 1'b1; rd_val = cpu_dout; end
        g = 0;
        while (!saw_resp && g < 200) begin
          if (cg_win_rd) saw_cg = 1'b1;
          if (mem_valid) saw_mem = 1'b1;
          @(negedge clk);
          #1;
          if (cpu_resp_valid) begin saw_resp = 1'b1; rd_val = cpu_dout; end
          g = g + 1;
        end
      end
      g = 0;
      while (cpu_mem_busy && g < 200) begin
        @(negedge clk);
        g = g + 1;
      end
      repeat (2) @(negedge clk);
      // Classify strictly from public ports:
      if (saw_mem) hit_mask[0] = 1'b1;
      if (saw_cg)  hit_mask[2] = 1'b1;
      if (!saw_mem && !saw_cg && saw_resp) begin
        if (rd_val === 32'hFFFF_FFFF) hit_mask[3] = 1'b1;
        else if (rd_val[(a[1:0] * 8) +: 8] === 8'h22) hit_mask[1] = 1'b1;
        else hit_mask[4] = 1'b1;
      end
      mem_dout = 32'hA5A55A5A;
    end
  endtask

  task automatic check_route_decode_is_exclusive(input [31:0] lo, input [31:0] hi,
                                                 input integer step, input [7:0] win);
    reg [31:0] a;
    reg [4:0] hm;
    integer n, bad;
    begin
      for (integer ti = 0; ti < 16384; ti = ti + 1) tram[ti] = 8'h22;
      bad = 0;
      a = lo;
      while (a <= hi && bad == 0) begin
        probe_route_bb(a, win, hm);
        n = hm[0] + hm[1] + hm[2] + hm[3] + hm[4];
        if (hm[1]) saw_tram  = saw_tram  + 1;
        if (hm[2]) saw_cg    = saw_cg    + 1;
        if (hm[3]) saw_open  = saw_open  + 1;
        if (hm[4]) saw_gvram = saw_gvram + 1;
        if (n != 1) begin
          bad = 1;
          $display("FAIL decode-exclusive: %0d routes answered cpu_addr=%08x with win0_sel=%02x (mask=%b)",
                   n, a, win, hm);
          errors = errors + 1;
        end
        if (a > hi - step) bad = 2;
        else a = a + step;
      end
    end
  endtask

  task automatic check_stolen_answer_at_clock_edge;
    integer guard;
    begin
      tram[14'h3FE0] = 8'h12; tram[14'h3FE1] = 8'h34;
      tram[14'h3FE2] = 8'h56; tram[14'h3FE3] = 8'h78;
      mem_dout = 32'hA5A5_5A5A;
      @(negedge clk);
      cpu_addr      = 32'h000A_3FE0;
      cpu_be        = 4'hF;
      cpu_write     = 0;
      cpu_line_read = 0;
      cpu_valid     = 1;
      guard = 0;
      while (!cpu_resp_valid && guard < 200) begin
        @(negedge clk);
        guard = guard + 1;
      end
      if (!cpu_resp_valid) begin
        $display("FAIL stolen-answer-edge: the TRAM route never answered 000A3FE0");
        errors = errors + 1;
      end
      mem_resp_valid = 1;
      #1;
      if (cpu_dout === 32'hA5A5_5A5A) begin
        $display("FAIL stolen-answer-edge: the mapper stole TRAM response with backend data %08x", cpu_dout);
        errors = errors + 1;
      end
      @(posedge clk);
      #1;
      // On the cycle after TRAM answered, mem_resp_valid must not produce a spurious second cpu_resp_valid.
      if (cpu_resp_valid) begin
        $display("FAIL stolen-answer-edge: backend mem_resp_valid produced a spurious second cpu_resp_valid");
        errors = errors + 1;
      end
      mem_resp_valid = 0;
      @(negedge clk);
      cpu_valid = 0;
      repeat (8) @(negedge clk);
    end
  endtask

  task automatic check_decode_coverage;
    begin
      if (saw_tram == 0 || saw_cg == 0 || saw_open == 0 || saw_gvram == 0) begin
        $display("FAIL decode-coverage: the sweep never selected a route, so it proves nothing (tram=%0d cg=%0d open=%0d gvram=%0d)",
                 saw_tram, saw_cg, saw_open, saw_gvram);
        errors = errors + 1;
      end else begin
        $display("decode sweep exercised every route: tram=%0d cg=%0d open=%0d gvram=%0d addresses",
                 saw_tram, saw_cg, saw_open, saw_gvram);
      end
    end
  endtask

  task automatic check_download_gate_edges;
    integer n;
    begin
      @(negedge clk);
      if (!cpu_run || !rom_ready) begin
        $display("FAIL gate-edges: precondition (run=%b ready=%b)", cpu_run, rom_ready);
        errors = errors + 1;
      end
      ioctl_download = 1;
      #1;
      if (!cpu_run) begin
        $display("FAIL gate-edges: the download's first cycle already moved the gate (run=%b) - a live ioctl term is back",
                 cpu_run);
        errors = errors + 1;
      end
      @(negedge clk);
      #1;
      if (cpu_run || rom_ready) begin
        $display("FAIL gate-edges: the cycle after the download rose did not hold the CPU (run=%b ready=%b)",
                 cpu_run, rom_ready);
        errors = errors + 1;
      end
      send_word(27'h000_0010, 16'h1234);
      send_word(27'h00F_FFFE, 16'hFFFF);
      while (ioctl_wait) @(negedge clk);
      repeat (2) @(negedge clk);
      ioctl_download = 0;
      n = 0;
      while (!cpu_run && n < 8) begin
        @(negedge clk);
        n = n + 1;
      end
      if (n != 2 || !rom_ready || load_error) begin
        $display("FAIL gate-edges: cpu_run rose %0d cycles after the download fell (expected 2; ready=%b error=%b)",
                 n, rom_ready, load_error);
        errors = errors + 1;
      end
      @(negedge clk);
      reset = 1;
      n = 0;
      repeat (4) begin
        @(negedge clk);
        if (!cpu_run) n = n + 1;
      end
      reset = 0;
      @(negedge clk);
      if (n != 0 || !cpu_run) begin
        $display("FAIL gate-edges: a platform reset with the pack loaded dropped cpu_run (%0d cycles low)", n);
        errors = errors + 1;
      end
      ioctl_download = 1;
      send_word(27'h010_0000, 16'hDEAD);
      repeat (2) @(negedge clk);
      ioctl_download = 0;
      repeat (4) @(negedge clk);
      if (cpu_run || !load_error || rom_ready) begin
        $display("FAIL gate-edges: an out-of-range download released the CPU (run=%b error=%b ready=%b)",
                 cpu_run, load_error, rom_ready);
        errors = errors + 1;
      end
      ioctl_download = 1;
      send_word(27'h000_0010, 16'h1234);
      send_word(27'h00F_FFFE, 16'hFFFF);
      while (ioctl_wait) @(negedge clk);
      repeat (2) @(negedge clk);
      ioctl_download = 0;
      repeat (4) @(negedge clk);
      if (!cpu_run || load_error || !rom_ready) begin
        $display("FAIL gate-edges: a good reload after the error did not release the CPU (run=%b error=%b ready=%b)",
                 cpu_run, load_error, rom_ready);
        errors = errors + 1;
      end
    end
  endtask

  task automatic ob_phases;
    begin
      @(negedge clk);
      if (cpu_ready || cpu_resp_valid) begin
        $display("FAIL %08x answered in its presentation cycle: ready=%b resp=%b", cpu_addr, cpu_ready, cpu_resp_valid);
        errors = errors + 1;
      end
      @(negedge clk);
      if (!cpu_ready || cpu_resp_valid) begin
        $display("FAIL %08x acceptance phase: ready=%b resp=%b", cpu_addr, cpu_ready, cpu_resp_valid);
        errors = errors + 1;
      end
      @(negedge clk);
      if (cpu_ready || !cpu_resp_valid) begin
        $display("FAIL %08x response phase: ready=%b resp=%b", cpu_addr, cpu_ready, cpu_resp_valid);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;

    cpu_valid = 1;
    cpu_addr = 32'h000F_FFF0;
    #1;
    if (cpu_run || cpu_ready || mem_valid) begin
      $display("FAIL CPU escaped before ROM load");
      errors = errors + 1;
    end
    cpu_valid = 0;

    ioctl_download = 1;
    send_word(27'h00F_FFFE, 16'hFFFF);
    send_word(27'd0, 16'hBEEF);
    repeat (2) @(posedge clk);
    ioctl_download = 0;
    repeat (3) @(posedge clk);
    if (!rom_ready || !cpu_run || load_error || writes != 2 ||
        last_write_addr !== 32'h02000000 ||
        last_write_data !== 32'h0000BEEF || last_write_be !== 4'b0011) begin
      $display("FAIL load/arbitration ready=%b run=%b writes=%0d addr=%08x",
               rom_ready, cpu_run, writes, last_write_addr);
      errors = errors + 1;
    end

    cpu_addr = 32'hFFFF_FFF0;
    cpu_valid = 1;
    cpu_write = 0;
    cpu_line_read = 1;
    cpu_burstcount = 8'd4;
    #1;
    if (!cpu_ready || !mem_valid || mem_write ||
        mem_addr !== 32'h02007FF0 || mem_burstcount != 8'd4) begin
      $display("FAIL CPU mapped request addr=%08x ready=%b", mem_addr, cpu_ready);
      errors = errors + 1;
    end
    @(negedge clk);
    cpu_valid = 0;
    for (int b = 0; b < 4; b = b + 1) begin
      mem_resp_valid = 1;
      #1;
      if (!cpu_resp_valid) begin
        $display("FAIL the map route did not answer line-read beat %0d", b);
        errors = errors + 1;
      end
      @(negedge clk);
    end
    mem_resp_valid = 0;
    #1;
    if (cpu_resp_valid) begin
      $display("FAIL the map route answered a fifth beat of a 4-beat line read");
      errors = errors + 1;
    end
    cpu_burstcount = 8'd1;

    cpu_addr = 32'h000A_0001;
    cpu_din = 32'h0000_5A00;
    cpu_be = 4'b0010;
    cpu_line_read = 0;
    cpu_write = 1;
    cpu_valid = 1;
    while (!cpu_ready) @(negedge clk);
    if (mem_valid || tram[14'h0001] !== 8'h5A) begin
      $display("FAIL local TRAM routing mem_valid=%b tram=%02x",
               mem_valid, tram[14'h0001]);
      errors = errors + 1;
    end
    @(negedge clk);
    cpu_valid = 0;
    cpu_write = 0;
    cpu_be = 4'hF;
    while (cpu_mem_busy) @(negedge clk);
    repeat (2) @(negedge clk);

    begin : gv_plane0_chk
      reg [31:0] gv_rd;
      cpu_addr = 32'h000A_8001;
      cpu_din = 32'h0000_A500;
      cpu_be = 4'b0010;
      cpu_line_read = 0;
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 4'hF;
      read_gvram_word(32'h000A_8000, 4'b0010, gv_rd);
      if (gv_rd[15:8] !== 8'hA5) begin
        $display("FAIL graphics plane routing readback=%08x want byte1=A5", gv_rd);
        errors = errors + 1;
      end
      repeat (3) @(posedge clk);
    end

    // Window 0 at 0x0A is plain RAM: docs/probes/DMAROUTE-XE10.TXT case W2, docs/probes/WIN.TXT `0461=0A b=0800`.
    win0_sel = 8'h0A;
    tram[14'h0001] = 8'h5A;
    w0_mon_hits = 0;
    w0_mon_on = 1'b1;
    cpu_addr = 32'h0008_0001;
    cpu_din = 32'h0000_3C00;
    cpu_be = 4'b0010;
    cpu_line_read = 0;
    cpu_write = 1;
    cpu_valid = 1;
    #1;
    while (!cpu_ready) @(negedge clk);
    @(negedge clk);
    cpu_valid = 0;
    cpu_write = 0;
    cpu_be = 4'hF;
    repeat (20) @(negedge clk);
    w0_mon_on = 1'b0;
    if (w0_mon_hits != 1 || w0_mon_addr !== 32'h000A_0001) begin
      $display("FAIL window-0 0x0A store: %0d backend store(s), last at %08x, want one at 000a0001 (the window's RAM page)",
               w0_mon_hits, w0_mon_addr);
      errors = errors + 1;
    end
    if (tram[14'h0001] !== 8'h5A) begin
      $display("FAIL window-0 0x0A store reached the text RAM (%02x)", tram[14'h0001]);
      errors = errors + 1;
    end
    win0_sel = 8'h08;

    // Absent C-Bus option-ROM area reads FF, stores discarded: docs/probes/KIT13-XE10-SHADOW.TXT "REGION C0000..D7FFF", docs/probes/WIN.TXT `0461=0C rb=0D`.
    cpu_addr = 32'h000C_0000;
    cpu_din = 32'hDEAD_BEEF;
    cpu_be = 4'hF;
    cpu_line_read = 0;
    cpu_write = 0;
    cpu_valid = 1;
    ob_phases();
    if (mem_valid) begin
      $display("FAIL absent area reached the backend: mem_addr=%08x mem_valid=%b",
               mem_addr, mem_valid);
      errors = errors + 1;
    end
    if (cpu_dout !== 32'hFFFF_FFFF) begin
      $display("FAIL absent area returned %08x, want FFFFFFFF (all ones)", cpu_dout);
      errors = errors + 1;
    end
    cpu_valid = 0;
    repeat (2) @(negedge clk);
    cpu_addr = 32'h000D_7FFF;
    cpu_write = 1;
    cpu_valid = 1;
    repeat (2) @(negedge clk);
    if (!cpu_ready || cpu_resp_valid || mem_valid) begin
      $display("FAIL absent-area store: ready=%b resp=%b mem_valid=%b addr=%08x",
               cpu_ready, cpu_resp_valid, mem_valid, mem_addr);
      errors = errors + 1;
    end
    @(negedge clk);
    if (cpu_resp_valid || cpu_line_word_valid || mem_valid) begin
      $display("FAIL absent-area store was answered or stored");
      errors = errors + 1;
    end
    cpu_valid = 0;
    cpu_write = 0;
    repeat (2) @(negedge clk);
    cpu_addr = 32'h000C_1000;
    cpu_line_read = 1;
    cpu_burstcount = 8'd4;
    cpu_valid = 1;
    @(negedge clk);
    if (cpu_ready || cpu_resp_valid) begin
      $display("FAIL absent-area line read answered combinationally");
      errors = errors + 1;
    end
    @(negedge clk);
    if (!cpu_ready || cpu_resp_valid) begin
      $display("FAIL absent-area line read acceptance phase");
      errors = errors + 1;
    end
    @(negedge clk);
    cpu_valid = 0;
    cpu_line_read = 0;
    cpu_burstcount = 8'd1;
    for (int b = 0; b < 4; b = b + 1) begin
      gbeat = 0;
      while (!cpu_resp_valid && gbeat < 200) begin @(negedge clk); gbeat = gbeat + 1; end
      if (cpu_ready || !cpu_resp_valid || cpu_dout !== 32'hFFFF_FFFF || mem_valid) begin
        $display("FAIL absent-area line read beat %0d: ready=%b resp=%b data=%08x mem_valid=%b",
                 b, cpu_ready, cpu_resp_valid, cpu_dout, mem_valid);
        errors = errors + 1;
      end
      @(negedge clk);
    end
    if (cpu_resp_valid || mem_valid) begin
      $display("FAIL absent-area line read ran past its four beats");
      errors = errors + 1;
    end
    cpu_valid = 0;
    cpu_line_read = 0;
    cpu_burstcount = 8'd1;
    repeat (2) @(negedge clk);
    win0_sel = 8'h0C;
    cpu_addr = 32'h0008_0000;
    cpu_valid = 1;
    ob_phases();
    if (mem_valid || cpu_dout !== 32'hFFFF_FFFF) begin
      $display("FAIL window-0 0x0C alias of 0xC0000: mem_valid=%b data=%08x",
               mem_valid, cpu_dout);
      errors = errors + 1;
    end
    cpu_valid = 0;
    repeat (2) @(negedge clk);
    cpu_addr = 32'h0009_A000;
    cpu_write = 1;
    cpu_be = 4'b0010;
    cpu_din = 32'h0000_6F00;
    cpu_valid = 1;
    while (!cpu_ready) @(negedge clk);
    #1;
    if (!mem_valid || mem_addr !== 32'h000D_A000) begin
      $display("FAIL window-0 0x0C alias of 0xDA000: mem_valid=%b addr=%08x",
               mem_valid, mem_addr);
      errors = errors + 1;
    end
    @(negedge clk);
    cpu_valid = 0;
    cpu_write = 0;
    cpu_be = 4'hF;
    win0_sel = 8'h08;

    // 0x1E8E-gated IDE work RAM: docs/probes/SHADOWW.TXT:226-231.
    ide_ram_gate = 0;
    cpu_addr = 32'h000D_A000;
    cpu_din = 32'h0000_5AA5;
    cpu_be = 4'hF;
    cpu_line_read = 0;
    cpu_write = 0;
    cpu_valid = 1;
    ob_phases();
    if (mem_valid) begin
      $display("FAIL gate-off 0xDA000 reached the backend: mem_addr=%08x", mem_addr);
      errors = errors + 1;
    end
    if (cpu_dout !== 32'hFFFF_FFFF) begin
      $display("FAIL gate-off 0xDA000 returned %08x, want FFFFFFFF (SHADOWW.TXT:229 reads FF)",
               cpu_dout);
      errors = errors + 1;
    end
    cpu_valid = 0;
    repeat (2) @(negedge clk);
    cpu_write = 1;
    cpu_valid = 1;
    repeat (2) @(negedge clk);
    if (!cpu_ready || cpu_resp_valid || mem_valid) begin
      $display("FAIL gate-off 0xDA000 store: ready=%b resp=%b mem_valid=%b addr=%08x",
               cpu_ready, cpu_resp_valid, mem_valid, mem_addr);
      errors = errors + 1;
    end
    @(negedge clk);
    if (cpu_resp_valid || cpu_line_word_valid || mem_valid) begin
      $display("FAIL gate-off 0xDA000 store was answered or stored");
      errors = errors + 1;
    end
    cpu_valid = 0;
    cpu_write = 0;
    repeat (2) @(negedge clk);
    ide_ram_gate = 1;
    cpu_addr = 32'h000D_A000;
    cpu_din = 32'h0000_5AA5;
    cpu_write = 1;
    cpu_valid = 1;
    #1;
    while (!cpu_ready) @(negedge clk);
    #1;
    if (!mem_valid || mem_write !== 1'b1 || mem_addr !== 32'h000D_A000 ||
        mem_din !== 32'h0000_5AA5) begin
      $display("FAIL gate-on 0xDA000 store did not reach the RAM: valid=%b wr=%b addr=%08x data=%08x",
               mem_valid, mem_write, mem_addr, mem_din);
      errors = errors + 1;
    end
    @(negedge clk);
    cpu_valid = 0;
    cpu_write = 0;
    repeat (2) @(negedge clk);
    mem_ready = 1'b0;
    mem_resp_valid = 1'b0;
    cpu_addr = 32'h000D_A000;
    cpu_write = 1'b0;
    cpu_line_read = 1'b0;
    cpu_burstcount = 8'd1;
    cpu_valid = 1'b1;
    repeat (2) @(negedge clk);
    mem_ready = 1'b1;
    #1;
    if (!mem_valid || !cpu_ready) begin
      $display("FAIL gate-on 0xDA000 read: the mapper was not accepted (mem_valid=%b cpu_ready=%b)",
               mem_valid, cpu_ready);
      errors = errors + 1;
    end
    @(negedge clk);
    mem_ready = 1'b0;
    cpu_valid = 1'b0;
    mem_dout = 32'h0000_5AA5;
    mem_resp_valid = 1'b1;
    #1;
    if (!cpu_resp_valid) begin
      $display("FAIL gate-on 0xDA000 read dropped its response -- the CPU waits forever");
      errors = errors + 1;
    end
    else if (cpu_dout !== 32'h0000_5AA5) begin
      $display("FAIL gate-on 0xDA000 read answered %08x, want 00005AA5 (SHADOWW.TXT:227)",
               cpu_dout);
      errors = errors + 1;
    end
    mem_resp_valid = 1'b0;
    mem_dout = 32'h0;
    mem_ready = 1'b1;
    repeat (3) @(negedge clk);

    // FF tail 0xDC000-0xDFFFF: docs/probes/SHADOW.TXT:201-213, docs/probes/XE10CFG-XE10-CFGWR.TXT:9-13; QEMU hw/i386/pc98-mem.c d8000_rom.
    ide_ram_gate = 0;
    cpu_addr = 32'h000D_C000;
    cpu_din = 32'h0000_5AA5;
    cpu_be = 4'hF;
    cpu_line_read = 0;
    cpu_write = 0;
    cpu_valid = 1;
    ob_phases();
    if (mem_valid) begin
      $display("FAIL gate-off 0xDC000 reached the backend: mem_addr=%08x", mem_addr);
      errors = errors + 1;
    end
    if (cpu_dout !== 32'hFFFF_FFFF) begin
      $display("FAIL gate-off 0xDC000 returned %08x, want FFFFFFFF (SHADOW.TXT:201-213 reads FF)",
               cpu_dout);
      errors = errors + 1;
    end
    cpu_valid = 0;
    repeat (2) @(negedge clk);
    cpu_addr = 32'h000D_C800;
    cpu_write = 0;
    cpu_valid = 1;
    ob_phases();
    if (mem_valid || cpu_dout !== 32'hFFFF_FFFF) begin
      $display("FAIL gate-off 0xDC800: mem_valid=%b data=%08x, want FF (SHADOW.TXT ffblocks=000C)",
               mem_valid, cpu_dout);
      errors = errors + 1;
    end
    cpu_valid = 0;
    repeat (2) @(negedge clk);
    cpu_addr = 32'h000D_E000;
    cpu_valid = 1;
    ob_phases();
    if (mem_valid || cpu_dout !== 32'hFFFF_FFFF) begin
      $display("FAIL gate-off 0xDE000: mem_valid=%b data=%08x, want FF (SHADOW.TXT ffblocks=000C)",
               mem_valid, cpu_dout);
      errors = errors + 1;
    end
    cpu_valid = 0;
    repeat (2) @(negedge clk);
    cpu_addr = 32'h000D_FFFF;
    cpu_valid = 1;
    ob_phases();
    if (mem_valid || cpu_dout !== 32'hFFFF_FFFF) begin
      $display("FAIL gate-off 0xDFFFF: mem_valid=%b data=%08x, want FF (SHADOW.TXT ffblocks=000C)",
               mem_valid, cpu_dout);
      errors = errors + 1;
    end
    cpu_valid = 0;
    repeat (2) @(negedge clk);
    cpu_addr = 32'h000D_C000;
    cpu_write = 1;
    cpu_valid = 1;
    repeat (2) @(negedge clk);
    if (!cpu_ready || cpu_resp_valid || mem_valid) begin
      $display("FAIL gate-off 0xDC000 store: ready=%b resp=%b mem_valid=%b addr=%08x",
               cpu_ready, cpu_resp_valid, mem_valid, mem_addr);
      errors = errors + 1;
    end
    @(negedge clk);
    if (cpu_resp_valid || cpu_line_word_valid || mem_valid) begin
      $display("FAIL gate-off 0xDC000 store was answered or stored");
      errors = errors + 1;
    end
    cpu_valid = 0;
    cpu_write = 0;
    repeat (2) @(negedge clk);
    cpu_addr = 32'h000D_FFFF;
    cpu_write = 1;
    cpu_valid = 1;
    repeat (2) @(negedge clk);
    if (!cpu_ready || cpu_resp_valid || mem_valid) begin
      $display("FAIL gate-off 0xDFFFF store: ready=%b resp=%b mem_valid=%b addr=%08x",
               cpu_ready, cpu_resp_valid, mem_valid, mem_addr);
      errors = errors + 1;
    end
    @(negedge clk);
    if (cpu_resp_valid || cpu_line_word_valid || mem_valid) begin
      $display("FAIL gate-off 0xDFFFF store was answered or stored");
      errors = errors + 1;
    end
    cpu_valid = 0;
    cpu_write = 0;
    repeat (2) @(negedge clk);
    ide_ram_gate = 1;
    cpu_addr = 32'h000D_FFFF;
    cpu_write = 0;
    cpu_valid = 1;
    ob_phases();
    if (mem_valid || cpu_dout !== 32'hFFFF_FFFF) begin
      $display("FAIL gate-on 0xDFFFF: mem_valid=%b data=%08x, want FF (rom_empty shape)",
               mem_valid, cpu_dout);
      errors = errors + 1;
    end
    cpu_valid = 0;
    repeat (2) @(negedge clk);

    // 0xA5000-0xA7FFF hole reads FF: docs/probes/VRAM.TXT:141-142, VRAM2.TXT:153-154.
    cpu_addr = 32'h000A_5000;
    cpu_din  = 32'hDEAD_BEEF;
    cpu_be   = 4'hF;
    cpu_line_read = 0;
    cpu_write = 0;
    cpu_valid = 1;
    @(negedge clk);
    if (cpu_ready || cpu_resp_valid || mem_valid) begin
      $display("FAIL 0xA5000 answered in its presentation cycle: ready=%b resp=%b mem_valid=%b",
               cpu_ready, cpu_resp_valid, mem_valid);
      errors = errors + 1;
    end
    @(negedge clk);
    if (!cpu_ready || cpu_resp_valid || mem_valid) begin
      $display("FAIL 0xA5000 acceptance phase: ready=%b resp=%b mem_valid=%b addr=%08x",
               cpu_ready, cpu_resp_valid, mem_valid, mem_addr);
      errors = errors + 1;
    end
    @(negedge clk);
    if (cpu_ready || !cpu_resp_valid || cpu_dout !== 32'hFFFF_FFFF || mem_valid) begin
      $display("FAIL 0xA5000 response: ready=%b resp=%b data=%08x mem_valid=%b",
               cpu_ready, cpu_resp_valid, cpu_dout, mem_valid);
      errors = errors + 1;
    end
    cpu_valid = 0;
    repeat (2) @(negedge clk);
    cpu_addr = 32'h000A_7FFF;
    cpu_write = 1;
    cpu_valid = 1;
    repeat (2) @(negedge clk);
    if (!cpu_ready || cpu_resp_valid || mem_valid) begin
      $display("FAIL 0xA7FFF store: ready=%b resp=%b mem_valid=%b addr=%08x",
               cpu_ready, cpu_resp_valid, mem_valid, mem_addr);
      errors = errors + 1;
    end
    cpu_valid = 0;
    cpu_write = 0;
    repeat (2) @(negedge clk);
    if (cpu_resp_valid || cpu_line_word_valid || mem_valid) begin
      $display("FAIL 0xA7FFF store was answered or stored (resp=%b line=%b mem_valid=%b)",
               cpu_resp_valid, cpu_line_word_valid, mem_valid);
      errors = errors + 1;
    end
    begin : drain_rt
      integer guard = 0;
      while (cpu_mem_busy && guard < 8) begin
        mem_resp_valid = 1;
        @(negedge clk);
        guard = guard + 1;
      end
      mem_resp_valid = 0;
    end
    repeat (2) @(negedge clk);
    begin : edge_routes
      reg [4:0] hm;
      probe_route_bb(32'h000A_4FFF, 8'h08, hm);
      if (hm !== 5'b00100) begin
        $display("FAIL 0xA4FFF: route mask=%b (want CG window 00100)", hm);
        errors = errors + 1;
      end
      probe_route_bb(32'h000A_8000, 8'h08, hm);
      if (hm !== 5'b10000) begin
        $display("FAIL 0xA8000: route mask=%b (want GVRAM plane B 10000)", hm);
        errors = errors + 1;
      end
      // Window 0 at 0x0A is RAM of its own: docs/probes/DMAROUTE-XE10.TXT W1/W2.
      probe_route_bb(32'h0008_6000, 8'h0A, hm);
      if (hm !== 5'b00001) begin
        $display("FAIL 0x0461 = 0x0A page at 0x86000: route mask=%b, want backend RAM 00001", hm);
        errors = errors + 1;
      end
      probe_route_bb(32'h0008_4000, 8'h0A, hm);
      if (hm !== 5'b00001) begin
        $display("FAIL 0x0461 = 0x0A page at 0x84000: route mask=%b, want backend RAM 00001", hm);
        errors = errors + 1;
      end
      win0_sel = 8'h08;
    end

    // Digital mode has no intensity plane: docs/probes/DMAROUTE-XE10.TXT case P4 view V1.
    begin : gv_eplane_chk
      reg [31:0] gv_rd;
      reg [4:0]  hm;
      probe_route_bb(32'h000E_0100, 8'h08, hm);
      if (hm !== 5'b01000) begin
        $display("FAIL digital-mode 0xE0100 read: route mask=%b, want open-bus 01000", hm);
        errors = errors + 1;
      end
      cpu_addr = 32'h000E_0100;
      cpu_din = 32'h0000_00AA;
      cpu_be = 4'b0001;
      cpu_write = 1;
      cpu_valid = 1;
      begin : e_dig_wait
        integer w;
        w = 0;
        while (!cpu_ready && w < 200) begin @(negedge clk); w = w + 1; end
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 4'hF;
      repeat (20) @(negedge clk);
      mode2_16color = 1'b1;
      read_gvram_word(32'h000E_0100, 4'b0001, gv_rd);
      if (gv_rd[7:0] === 8'hAA) begin
        $display("FAIL digital-mode 0xE0100 store reached plane 3 (readback=%02x)", gv_rd[7:0]);
        errors = errors + 1;
      end
      cpu_addr = 32'h000E_0100;
      cpu_din = 32'h0000_0077;
      cpu_be = 4'b0001;
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 4'hF;
      read_gvram_word(32'h000E_0100, 4'b0001, gv_rd);
      if (gv_rd[7:0] !== 8'h77) begin
        $display("FAIL intensity plane routing readback=%02x want 77", gv_rd[7:0]);
        errors = errors + 1;
      end
      repeat (3) @(posedge clk);

      gvram_access_page = 1;
      cpu_addr = 32'h000A_8001;
      cpu_din = 32'h0000_5C00;
      cpu_be = 4'b0010;
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 4'hF;
      read_gvram_word(32'h000A_8000, 4'b0010, gv_rd);
      if (gv_rd[15:8] !== 8'h5C || dbg_access_page !== 1'b1) begin
        $display("FAIL access-page routing page1 readback=%02x dbg_page=%b", gv_rd[15:8], dbg_access_page);
        errors = errors + 1;
      end
      gvram_access_page = 0;
      read_gvram_word(32'h000A_8000, 4'b0010, gv_rd);
      if (gv_rd[15:8] !== 8'hA5) begin
        $display("FAIL access-page routing clobbered page0 readback=%02x want A5", gv_rd[15:8]);
        errors = errors + 1;
      end
      repeat (3) @(posedge clk);
    end

    @(negedge clk);
    ioctl_download = 1;
    @(negedge clk);
    cpu_valid = 1;
    #1;
    if (cpu_run || cpu_ready || mem_valid) begin
      $display("FAIL selected reload did not revoke CPU ownership");
      errors = errors + 1;
    end
    cpu_valid = 0;
    send_word(27'h00F_FFFE, 16'hFFFF);
    send_word(27'h003_0000, 16'h3412);
    repeat (2) @(posedge clk);
    ioctl_download = 0;
    repeat (3) @(posedge clk);
    if (font_writes != 1 || last_font_addr != 18'd0 ||
        last_font_data != 16'h3412 || last_write_addr != 32'h0203_0000) begin
      $display("FAIL font tap count=%0d addr=%05x data=%04x physical=%08x",
               font_writes, last_font_addr, last_font_data, last_write_addr);
      errors = errors + 1;
    end

    // FONT.ROM's 8x8 font, 0x80000-0x807FF of the pack, goes to the tap's words 0x800-0xBFF.
    ioctl_download = 1;
    w0 = font_writes;
    send_word(27'h00F_FFFE, 16'hFFFF);
    send_word(27'h007_FFFE, 16'h1111);
    send_word(27'h008_0000, 16'h2418);
    repeat (2) @(posedge clk);
    if (font_writes - w0 != 1 || last_font_addr !== 18'h800 || last_font_data !== 16'h2418) begin
      $display("FAIL 8x8 font tap, first word: count=%0d addr=%05x data=%04x",
               font_writes - w0, last_font_addr, last_font_data);
      errors = errors + 1;
    end
    send_word(27'h008_07FE, 16'h5A5A);
    send_word(27'h008_0800, 16'h2222);
    repeat (2) @(posedge clk);
    if (font_writes - w0 != 2 || last_font_addr !== 18'hBFF || last_font_data !== 16'h5A5A) begin
      $display("FAIL 8x8 font tap, last word: count=%0d addr=%05x data=%04x",
               font_writes - w0, last_font_addr, last_font_data);
      errors = errors + 1;
    end
    ioctl_download = 0;
    repeat (3) @(posedge clk);

    ioctl_download = 1;
    w0 = font_writes;
    send_word(27'h00F_FFFE, 16'hFFFF);
    send_word(27'h00A_4C00, 16'hABCD);
    repeat (2) @(posedge clk);
    ioctl_download = 0;
    repeat (3) @(posedge clk);
    if (font_writes != w0 || last_write_addr != (pack_base + 32'h000A_4C00)) begin
      $display("FAIL JIS tap font_writes=%0d (want %0d) physical=%08x (want %08x)",
               font_writes, w0, last_write_addr, pack_base + 32'h000A_4C00);
      errors = errors + 1;
    end

    begin : jis_banks
      integer bi;
      reg [26:0] b_pack;
      for (bi = 0; bi < NJIS; bi = bi + 1) begin
        b_pack = 27'h000_81800 + {7'd0, jis_rel[bi]};
        ioctl_download = 1;
        w0 = font_writes;
        send_word(27'h00F_FFFE, 16'hFFFF);
        send_word(b_pack, jis_data[bi]);
        repeat (2) @(posedge clk);
        ioctl_download = 0;
        repeat (3) @(posedge clk);
        if (font_writes != w0 || last_write_addr !== (pack_base + b_pack)) begin
          $display("FAIL JIS bank ku %02x ten %02x: pack %06x font_writes=%0d phys %08x",
                   jis_ku[bi], jis_ten[bi], b_pack, font_writes - w0, last_write_addr);
          errors = errors + 1;
        end
      end
      ioctl_download = 1;
      w0 = font_writes;
      send_word(27'h00F_FFFE, 16'hFFFF);
      send_word(27'h000_C3C40, 16'h1511);
      repeat (2) @(posedge clk);
      ioctl_download = 0;
      repeat (3) @(posedge clk);
      if (font_writes != w0 || last_write_addr !== (pack_base + 32'h000C_3C40)) begin
        $display("FAIL JIS tail: pack C3C40 font_writes=%0d phys %08x",
                 font_writes - w0, last_write_addr);
        errors = errors + 1;
      end
      $display("  JIS ku-bank sweep: %0d codes + the region tail reached SDRAM at their pack addresses, none the font store", NJIS);
    end

    // Held-valid pairs: the ITF hits this at BANK4@0x4CE4D/0x4CE51.
    check_valid_held_pair(32'h000A_0000, 32'h000A_0004, 1'b0);
    check_valid_held_pair(32'h000A_4000, 32'h000A_4008, 1'b0);
    check_valid_held_pair(32'h000A_8001, 32'h000A_8005, 1'b1);
    check_valid_held_pair(32'h000E_4009, 32'h000E_401C, 1'b1);
    check_valid_held_pair(32'h000C_0000, 32'h000C_0004, 1'b0);

    check_no_stolen_answer;
    check_stolen_answer_at_clock_edge;

    check_route_decode_is_exclusive(32'h000A_0000, 32'h000F_FFFF, 2048, 8'h08);
    check_route_decode_is_exclusive(32'h0000_0000, 32'h0009_FFFF, 16384, 8'h08);
    check_route_decode_is_exclusive(32'h000A_0000, 32'h000F_FFFF, 4096, 8'h00);
    check_route_decode_is_exclusive(32'h000A_0000, 32'h000F_FFFF, 4096, 8'h0E);
    check_route_decode_is_exclusive(32'h000A_0000, 32'h000F_FFFF, 4096, 8'h0C);
    check_route_decode_is_exclusive(32'h000A_0000, 32'h000F_FFFF, 4096, 8'hFF);
    check_route_decode_is_exclusive(32'h0010_0000, 32'h0040_0000, 65536, 8'h08);
    check_route_decode_is_exclusive(32'hFF00_0000, 32'hFFFF_FFFF, 1048576, 8'h08);
    $display("decode sweeps finished at t=%0t of the bench's 20 ms budget", $time);
    check_decode_coverage;
    win0_sel = 8'h08;
    cpu_addr = 0;

    check_slow_backend_response(4);
    check_download_gate_edges;
  // ==== VERDICT ====

    if (errors == 0) begin
        $display("TB_PC9821_MEMORY_SUBSYSTEM: PASS");
        $finish;
    end
    else $fatal(1, "TB_PC9821_MEMORY_SUBSYSTEM: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_MEMORY_SUBSYSTEM: TIMEOUT");
  end

endmodule
