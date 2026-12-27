`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_RT_HEAD_TAG: a backend read's response beat goes to the requester whose read heads the response-route queue, in accept order, also when the head that retires on a beat was the only entry and the next read is accepted on that same cycle into a slot the DMA used last: a DMA read (slot 0), two CPU reads (slots 1-2), a DMA read held in slot 3, and a CPU read accepted on the cycle slot 3's beat arrives (its route written to slot 0) and answered on the very next cycle - the first beat reaches the DMA port and the second the CPU, each exactly once and with its own data, and nothing reaches the other requester; the warrant is pc9821_memory_subsystem's responder contract (a read accept queues its route, the DMA's or the mapper's, and each response beat goes to the one that issued the head read), not a capture.

module tb_pc9821_rt_head_tag;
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
  wire [17:0] font_addr;   // 18 bits: the whole FONT.ROM grid lives above the 2048 ANK words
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
  reg [7:0] tram [0:16383];
  integer ti;
  initial for (ti = 0; ti < 16384; ti = ti + 1) tram[ti] = 8'h00;
  always @(posedge clk) begin
    if (tram_we) begin
      tram[tram_addr] <= tram_din;
      tram_dout <= tram_din;
    end else tram_dout <= tram[tram_addr];
  end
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

  // ==== THE BACKEND, SCRIPTED: writes (the pack download) are acked one cycle after they are
  reg rd_ack = 1'b0, beat = 1'b0;
  reg [31:0] beat_data = 32'd0;
  always @(negedge clk) begin
    mem_ready      = reset ? 1'b0 : ((mem_valid && mem_write && !mem_ready) || rd_ack);
    mem_resp_valid = beat;
    mem_dout       = beat_data;
  end

  integer cpu_beats = 0, dma_beats = 0;
  reg [31:0] cpu_last = 32'd0, dma_last = 32'd0;
  always @(posedge clk) if (!reset) begin
    if (cpu_resp_valid) begin cpu_beats <= cpu_beats + 1; cpu_last <= cpu_dout; end
    if (dma_resp_valid) begin dma_beats <= dma_beats + 1; dma_last <= dma_dout; end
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

  task automatic ack_read(input [31:0] addr);
    integer g;
    begin
      g = 0;
      while (!(mem_valid && !mem_write && mem_addr == addr) && g < 200) begin @(negedge clk); g = g + 1; end
      if (!(mem_valid && !mem_write && mem_addr == addr))
        $fatal(1, "TB_PC9821_RT_HEAD_TAG: FAIL (the read at %08x never reached the backend)", addr);
    end
  endtask

  task automatic one_beat(input [31:0] data);
    begin
      beat = 1'b1; beat_data = data;
      @(negedge clk);
      beat = 1'b0;
    end
  endtask

  task automatic expect_counts(input [8*64-1:0] tag, input integer c, input integer d);
    begin
      repeat (4) @(negedge clk);
      if (cpu_beats != c || dma_beats != d) begin
        $display("FAIL %0s: cpu beats %0d (want %0d), dma beats %0d (want %0d)", tag, cpu_beats, c, dma_beats, d);
        errors = errors + 1;
      end
    end
  endtask

  task automatic dma_read_launch(input [31:0] addr);
    begin
      @(negedge clk);
      dma_addr = addr; dma_be = 4'b0001; dma_write = 1'b0;
      @(negedge clk);
      dma_valid = 1'b1;
      ack_read(addr);
      rd_ack = 1'b1;
      @(negedge clk);
      rd_ack = 1'b0;
      dma_valid = 1'b0;
    end
  endtask

  task automatic cpu_read_present(input [31:0] addr);
    begin
      @(negedge clk);
      cpu_addr = addr; cpu_be = 4'hF; cpu_burstcount = 8'd1; cpu_line_read = 1'b0;
      cpu_write = 1'b0; cpu_valid = 1'b1;
    end
  endtask
  task automatic cpu_wait_accept;
    integer g;
    begin
      g = 0;
      #1;
      while (!cpu_ready && g < 200) begin @(negedge clk); #1; g = g + 1; end
      if (!cpu_ready) $fatal(1, "TB_PC9821_RT_HEAD_TAG: FAIL (a CPU read was never accepted)");
      @(negedge clk);
      cpu_valid = 1'b0;
    end
  endtask

// ==== CHECKS ====

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_RT_HEAD_TAG: watchdog timeout (no verdict reached)");
  end

  initial begin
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
      $fatal(1, "TB_PC9821_RT_HEAD_TAG: FAIL (the pack download did not release the CPU)");
    repeat (4) @(negedge clk);

    dma_read_launch(32'h0000_2000);
    repeat (3) @(negedge clk);
    one_beat(32'hD000_0001);
    expect_counts("DMA read in slot 0", 0, 1);
    if (dma_last !== 32'hD000_0001) begin $display("FAIL slot 0's beat reached the DMA as %08x", dma_last); errors = errors + 1; end

    cpu_read_present(32'h0000_1000); ack_read(32'h0000_1000); rd_ack = 1'b1; cpu_wait_accept; rd_ack = 1'b0;
    repeat (3) @(negedge clk);
    one_beat(32'hC000_0001);
    expect_counts("CPU read in slot 1", 1, 1);
    cpu_read_present(32'h0000_1004); ack_read(32'h0000_1004); rd_ack = 1'b1; cpu_wait_accept; rd_ack = 1'b0;
    repeat (3) @(negedge clk);
    one_beat(32'hC000_0002);
    expect_counts("CPU read in slot 2", 2, 1);

    dma_read_launch(32'h0000_2004);
    repeat (3) @(negedge clk);

    cpu_read_present(32'h0000_1008);
    ack_read(32'h0000_1008);
    rd_ack = 1'b1; beat = 1'b1; beat_data = 32'hD000_0003;
    @(negedge clk);
    rd_ack = 1'b0;
    cpu_valid = 1'b0;
    beat_data = 32'hC000_0003;
    @(negedge clk);
    beat = 1'b0;
    expect_counts("slot 3's and slot 0's beats on consecutive cycles", 3, 2);
    if (dma_last !== 32'hD000_0003) begin $display("FAIL slot 3's beat reached the DMA as %08x", dma_last); errors = errors + 1; end
    if (cpu_last !== 32'hC000_0003) begin $display("FAIL slot 0's beat reached the CPU as %08x", cpu_last); errors = errors + 1; end

// ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_RT_HEAD_TAG: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_RT_HEAD_TAG: FAIL (%0d errors)", errors);
    end
  end

endmodule

`default_nettype wire
