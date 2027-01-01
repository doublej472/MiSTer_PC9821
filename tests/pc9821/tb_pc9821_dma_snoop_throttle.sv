`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_DMA_SNOOP_THROTTLE: DMA writes accepted by the backend inside a gated (cpu_ce=0) CPU run still invalidate every line they land in - one FDC byte held for the next enabled edge, then TWO back-to-back bytes of a software-request channel-0 transfer in ONE disabled run, each into a different cached line, with both re-reads coherent. It runs the REAL pc9821_system (real z486, real gated cpu_clk, real bridge, real iobus/FDC/uPD71071) at a 90 MHz clk_sys and OSD CPU Speed = 1 MHz, so a disabled run spans the uPD71071's ~8-cycle byte cadence: a one-deep snoop hold would let the second accept replace the first address and leave the first line stale, and the bench also asserts no write was accepted while the bridge held a snoop or owed the CPU its rest edge (the back-pressure). A third phase runs at 8 MHz (+sel3=N picks another setting): an unpaced 1024-byte FDC READ DATA burst on channel 3 while the guest loops a store, a DMAC status read and a marker OUT, and the CPU's longest gap between two passes inside the burst must stay within one 2HD byte time (16 us, the uPD765A's 500 kbit/s MFM rate) - with a snoop on every CPU edge the CPU stalls for the whole burst - with all 1024 bytes snooped and terminal count reached.

`default_nettype none

module tb_pc9821_dma_snoop_throttle;
  localparam integer SYS_HZ  = 90_000_000;
  // A 2HD byte reaches the FDC every 16 us (500 kbit/s MFM, uPD765A data rate), and the
  // machine's CPU runs between the bytes of a floppy DMA.
  localparam integer GAP_BOUND = SYS_HZ / 1_000_000 * 16;
  localparam integer P3_BYTES  = 1024;
  // Raw 2HD image size (154 tracks * 8 sectors * 1024 bytes, RAW_SZ_XDF in pc9821_fdd_media).
  localparam [63:0]  FDD_2HD_BYTES = 64'd1261568;

  reg clk_sys = 0;
  always #5.5556 clk_sys = ~clk_sys;
  integer tb_cycles = 0;
  always @(posedge clk_sys) tb_cycles = tb_cycles + 1;

  reg reset = 1;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;
  reg ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire ioctl_wait;
  wire [31:0] ext_mem0_addr, ext_mem0_din, ext_mem0_dout;
  wire [3:0] ext_mem0_be;
  wire [7:0] ext_mem0_burstcount;
  wire ext_mem0_valid, ext_mem0_write, ext_mem0_ready, ext_mem0_resp_valid;
  wire [7:0] debug_post_code;
  wire debug_post_write, debug_bios_loaded;
  wire [15:0] cpu_cs;
  wire [31:0] cpu_eip, cpu_cs_base;
  wire [7:0] video_r, video_g, video_b;
  wire video_ce, video_blank_n, video_hsync, video_vsync;
  reg [2:0] ram_size = 3'd5, ram_size_max = 3'd5;
  reg [3:0] cpu_speed_sel = 4'd11;
  reg [15:0] pack_words [0:17'h187ff];

  // Public HPS floppy interface (zero internal RTL peeks/pokes).
  reg         fdd_mounted = 1'b0;
  wire [31:0] fdd_lba;
  wire  [5:0] fdd_blk_cnt;
  wire        fdd_rd, fdd_wr;
  reg         fdd_ack = 1'b0;
  reg  [12:0] img_buff_addr = 13'd0;
  reg  [15:0] img_buff_din  = 16'd0;
  reg         img_buff_wr   = 1'b0;

  // ==== DUT ====
  pc9821_system #(
      .SYS_CLOCK_HZ(SYS_HZ), .DCACHE_SET_BITS(4), .ICACHE_SET_BITS(4), .ENABLE_X87(1'b0),
      .CDROM_EN(1'b0), .CDROM_AUDIO_EN(1'b0)
  ) dut (
      .clk_sys(clk_sys), .reset(reset), .hps_apply_reset(1'b0), .rtc(rtc), .rtc_upd(1'b0),
      .ext_mem_busy(1'b0),
      .ext_mem0_addr(ext_mem0_addr), .ext_mem0_din(ext_mem0_din),
      .ext_mem0_dout(ext_mem0_dout), .ext_mem0_resp_valid(ext_mem0_resp_valid),
      .ext_mem0_be(ext_mem0_be), .ext_mem0_burst(ext_mem0_burstcount),
      .ext_mem0_ready(ext_mem0_ready),
      .ext_mem0_valid(ext_mem0_valid), .ext_mem0_write(ext_mem0_write),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr),
      .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait),
      .img_mounted(1'b0), .img_readonly(1'b1), .img_size(64'd0),
      .img_ack(1'b0), .img_buff_addr(img_buff_addr), .img_buff_din(img_buff_din),
      .img_buff_wr(img_buff_wr),
      .fdd_mounted(fdd_mounted), .fdd_size(FDD_2HD_BYTES),
      .fdd_lba(fdd_lba), .fdd_blk_cnt(fdd_blk_cnt),
      .fdd_rd(fdd_rd), .fdd_wr(fdd_wr), .fdd_ack(fdd_ack),
      .ps2_key(11'd0), .ram_size(ram_size), .ram_size_max(ram_size_max),
      .cpu_speed_sel(cpu_speed_sel),
      .dbg_uart_accept(1'b1), .sdph_step_req(), .sdph_step_up(), .sdph_step_ack(1'b0), .sdph_fault(1'b0), .trace_trig(),
      .debug_post_code(debug_post_code), .debug_post_write(debug_post_write),
      .debug_bios_loaded(debug_bios_loaded), .cpu_cs(cpu_cs),
      .cpu_eip(cpu_eip), .cpu_cs_base(cpu_cs_base),
      .video_ce(video_ce), .video_blank_n(video_blank_n),
      .video_hsync(video_hsync), .video_vsync(video_vsync),
      .video_r(video_r), .video_g(video_g), .video_b(video_b)
  );

  sdram_backend_model #(
      .ACCEPT_TO_RESP(4), .WRITE_BUSY(3), .LINE_RESP(0), .WORDS_LOG2(24)
  ) u_mem (
      .clk(clk_sys), .reset(reset),
      .valid(ext_mem0_valid), .ready(ext_mem0_ready), .write(ext_mem0_write),
      .addr(ext_mem0_addr), .din(ext_mem0_din), .din_hi(32'd0), .be(ext_mem0_be),
      .burstcount(ext_mem0_burstcount),
      .dout(ext_mem0_dout), .resp_valid(ext_mem0_resp_valid),
      .busy(), .accepts(), .beats()
  );

  // ==== STIMULUS: HPS floppy responder (byte[off] = 8'h01 ^ off[7:0]) ====
  // During initial mount walk (!saw_b0) and Phase 3 (saw_b5), answer immediately.
  // During Phase 1a (saw_b0 && !saw_b1) and Phase 1b (saw_b1 && !saw_b6), wait for POST B1 (+2 clk)
  // and POST B6 (+3 clk) respectively: the 1-cycle phase shift guarantees at least one of the two
  // single-byte accepts lands in a disabled (cpu_ce=0) cycle at 1 MHz (90 clk_sys / CPU edge).
  reg [1:0]  hps_st = 2'd0;
  reg [15:0] hps_idx = 16'd0;
  reg [15:0] hps_total = 16'd0;
  reg [31:0] hps_lba = 32'd0;
  reg  [2:0] p1a_dly = 3'd0, p1b_dly = 3'd0;
  reg        p1a_go = 1'b0, p1b_go = 1'b0;
  reg        p1a_served = 1'b0, p1b_served = 1'b0;

  wire hps_gate_ok = (!saw_b0) || saw_b5 ||
                     (saw_b0 && !p1a_served && p1a_go) ||
                     (p1a_served && !p1b_served && p1b_go);

  always @(posedge clk_sys) begin
    img_buff_wr <= 1'b0;
    if (reset) begin
      hps_st <= 2'd0; fdd_ack <= 1'b0; hps_idx <= 16'd0; hps_total <= 16'd0;
      p1a_dly <= 3'd0; p1b_dly <= 3'd0; p1a_go <= 1'b0; p1b_go <= 1'b0;
      p1a_served <= 1'b0; p1b_served <= 1'b0;
    end else begin
      if (saw_b1 && !p1a_go) begin
        if (p1a_dly == 3'd2) p1a_go <= 1'b1;
        else p1a_dly <= p1a_dly + 3'd1;
      end
      if (saw_b6 && !p1b_go) begin
        if (p1b_dly == 3'd3) p1b_go <= 1'b1;
        else p1b_dly <= p1b_dly + 3'd1;
      end
      case (hps_st)
        2'd0: if (fdd_rd && hps_gate_ok) begin
          fdd_ack   <= 1'b1;
          hps_lba   <= fdd_lba;
          hps_idx   <= 16'd0;
          hps_total <= ({10'd0, fdd_blk_cnt} + 16'd1) << 8;
          hps_st    <= 2'd1;
        end
        2'd1: begin : emit_word
          reg [7:0] b0, b1;
          b0 = 8'h01 ^ {hps_idx[6:0], 1'b0};
          b1 = 8'h01 ^ {hps_idx[6:0], 1'b1};
          img_buff_wr   <= 1'b1;
          img_buff_addr <= hps_idx[12:0];
          img_buff_din  <= {b1, b0};
          if (hps_idx == (hps_total - 16'd1)) hps_st <= 2'd2;
          else hps_idx <= hps_idx + 16'd1;
        end
        2'd2: begin
          fdd_ack <= 1'b0;
          if (saw_b1 && !p1a_served) p1a_served <= 1'b1;
          else if (saw_b6 && !p1b_served) p1b_served <= 1'b1;
          hps_st  <= 2'd0;
        end
        default: hps_st <= 2'd0;
      endcase
    end
  end

  // ==== PUBLIC ext_mem0 BUS OBSERVATION (phases 1, 2, 3) ====
  wire m0_wr_acc = ext_mem0_valid && ext_mem0_ready && ext_mem0_write;
  wire m0_rd_l4  = ext_mem0_valid && ext_mem0_ready && !ext_mem0_write && (ext_mem0_burstcount == 8'd4);

  reg        p1_saw_2000 = 1'b0, p1_saw_2040 = 1'b0;
  integer    p1_writes = 0;

  reg        phase2 = 1'b0;
  integer    p2_writes = 0;
  reg        p2_saw_2020 = 1'b0, p2_saw_201f = 1'b0;
  integer    p2_t1 = -1, p2_t2 = -1;

  reg  [3:0] sel3 = 4'd5;
  reg        phase3 = 1'b0;
  integer    p3_writes = 0, p3_first = -1, p3_last = -1, p3_mark = 0, p3_gap = 0;
  integer    p3_passes = 0;

  // The lines under test must have been filled (4-beat cache-line bursts) before their transfers start.
  reg line_2000 = 1'b0, line_2040 = 1'b0, line_2010 = 1'b0, line_2020 = 1'b0;
  reg cached_b1 = 1'b0, cached_b3 = 1'b0;

  always @(posedge clk_sys) begin
    if (reset) begin
      p1_saw_2000 <= 1'b0; p1_saw_2040 <= 1'b0; p1_writes <= 0;
      p2_writes <= 0; p2_saw_2020 <= 1'b0; p2_saw_201f <= 1'b0;
      p2_t1 <= -1; p2_t2 <= -1;
      p3_writes <= 0; p3_first <= -1; p3_last <= -1; p3_mark <= 0; p3_gap <= 0; p3_passes <= 0;
    end else begin
      if (m0_rd_l4) begin
        if (ext_mem0_addr[31:4] == 28'h000_0200) line_2000 <= 1'b1;
        if (ext_mem0_addr[31:4] == 28'h000_0204) line_2040 <= 1'b1;
        if (ext_mem0_addr[31:4] == 28'h000_0201) line_2010 <= 1'b1;
        if (ext_mem0_addr[31:4] == 28'h000_0202) line_2020 <= 1'b1;
      end
      if (debug_post_write && debug_post_code == 8'hB1) cached_b1 <= line_2000 && line_2040;
      if (debug_post_write && debug_post_code == 8'hB3) cached_b3 <= line_2010 && line_2020;

      // Phase 1 single-byte DMA writes to 0x2000 and 0x2040.
      if (saw_b1 && !phase2 && m0_wr_acc) begin
        if (ext_mem0_addr == 32'h0000_2000 && ext_mem0_be == 4'b0001) begin
          p1_saw_2000 <= 1'b1; p1_writes <= p1_writes + 1;
        end
        if (ext_mem0_addr == 32'h0000_2040 && ext_mem0_be == 4'b0001) begin
          p1_saw_2040 <= 1'b1; p1_writes <= p1_writes + 1;
        end
      end

      // Phase 2 two back-to-back single-byte DMA writes: 0x2020 (lane 0) then 0x201F (dword 201C lane 3).
      if (phase2 && !phase3 && m0_wr_acc) begin
        if (ext_mem0_addr[31:2] == 30'h0000_0808 && ext_mem0_be == 4'b0001) begin
          p2_saw_2020 <= 1'b1; p2_writes <= p2_writes + 1; p2_t1 <= tb_cycles;
        end
        if (ext_mem0_addr[31:2] == 30'h0000_0807 && ext_mem0_be == 4'b1000) begin
          p2_saw_201f <= 1'b1; p2_writes <= p2_writes + 1; p2_t2 <= tb_cycles;
        end
      end

      // Phase 3 1024-byte FDC DMA burst into 0x4000..0x43FF.
      if (phase3) begin
        if (m0_wr_acc && ext_mem0_addr >= 32'h0000_4000 && ext_mem0_addr < 32'h0000_4400) begin
          if (p3_writes == 0) begin p3_first <= tb_cycles; p3_mark <= tb_cycles; end
          if (p3_writes == P3_BYTES - 1 && tb_cycles - p3_mark > p3_gap) p3_gap <= tb_cycles - p3_mark;
          p3_last   <= tb_cycles;
          p3_writes <= p3_writes + 1;
        end
        if (debug_post_write && debug_post_code == 8'hB8 && p3_writes > 0 && p3_writes < P3_BYTES) begin
          p3_passes <= p3_passes + 1;
          if (tb_cycles - p3_mark > p3_gap) p3_gap <= tb_cycles - p3_mark;
          p3_mark <= tb_cycles;
        end
      end
    end
  end

  task automatic send_word(input [26:0] addr, input [15:0] data);
    begin
      while (ioctl_wait) @(negedge clk_sys);
      ioctl_addr = addr;
      ioctl_dout = data;
      ioctl_wr = 1;
      @(negedge clk_sys);
      ioctl_wr = 0;
    end
  endtask

  // ==== CHECKS ====
  reg saw_b0 = 0, saw_b1 = 0, saw_b6 = 0, saw_b2 = 0, saw_pass = 0, saw_stale = 0, saw_notc = 0;
  reg saw_b3 = 0, saw_b4 = 0, saw_pass2 = 0, saw_stale2 = 0, saw_notc2 = 0;
  reg saw_stale_first = 0, saw_stale_second = 0;
  reg saw_b5 = 0, saw_pass3 = 0, saw_notc3 = 0, saw_nodrain = 0;
  always @(posedge clk_sys) if (debug_post_write) begin
    case (debug_post_code)
      8'hB0: saw_b0 <= 1'b1;
      8'hB1: saw_b1 <= 1'b1;
      8'hB6: saw_b6 <= 1'b1;
      8'hB2: saw_b2 <= 1'b1;
      8'hB3: begin saw_b3 <= 1'b1; phase2 <= 1'b1; end
      8'hB4: saw_b4 <= 1'b1;
      8'h5A: saw_pass <= 1'b1;
      8'h5B: saw_pass2 <= 1'b1;
      8'hE7: saw_stale <= 1'b1;
      8'hEB: begin saw_stale2 <= 1'b1; saw_stale_first  <= 1'b1; end
      8'hEC: begin saw_stale2 <= 1'b1; saw_stale_second <= 1'b1; end
      8'hE9: saw_notc <= 1'b1;
      8'hE8: saw_notc2 <= 1'b1;
      8'hB5: begin saw_b5 <= 1'b1; phase3 <= 1'b1; cpu_speed_sel <= sel3; end
      8'h5C: saw_pass3 <= 1'b1;
      8'hE6: saw_notc3 <= 1'b1;
      8'hE5: saw_nodrain <= 1'b1;
      default: ;
    endcase
  end

  integer i;
  initial begin
    $readmemh("dma_snoop_pack.mem", pack_words);
    if ($value$plusargs("sel3=%d", i)) sel3 = i[3:0];
    // Mount 2HD floppy during reset so fdc absorbs media_chg without a 20-frame insert delay.
    repeat (4) @(posedge clk_sys);
    @(negedge clk_sys);
    fdd_mounted = 1'b1;
    @(negedge clk_sys);
    fdd_mounted = 1'b0;
    repeat (6) @(posedge clk_sys);
    @(negedge clk_sys);
    reset = 0;
    repeat (2) @(negedge clk_sys);
    ioctl_download = 1;
    for (i = 0; i < 16'h4000; i = i + 1)
      send_word(i * 2, pack_words[i]);
    for (i = 0; i < 2048; i = i + 1)
      send_word(27'h0030000 + i * 2, pack_words[17'h18000 + i]);
    send_word(27'h00F_FFFE, 16'hFFFF);
    ioctl_download = 0;
    begin : wait_for_pack
      integer pack_poll = 0;
      while (!debug_bios_loaded && pack_poll < 2_000_000) begin
        @(posedge clk_sys);
        pack_poll = pack_poll + 1;
      end
      if (!debug_bios_loaded) $fatal(1, "the pack was never loaded (2M cycles)");
    end

    fork
      begin
        wait (saw_pass3 || saw_notc3 || saw_nodrain || saw_stale || saw_stale2 || saw_notc || saw_notc2);
        repeat (20) @(posedge clk_sys);
        if (!saw_b0) $fatal(1, "the guest never emitted POST B0 (lines not cached)");
        if (!saw_b1 || !saw_b6) $fatal(1, "the guest never emitted POST B1/B6 (phase-1 FDC trials)");
        if (!cached_b1) $fatal(1, "the 0x2000/0x2040 lines were never filled before the FDC transfers");
        if (saw_notc) $fatal(1, "the phase-1 FDC DMA never reached terminal count");
        if (!p1_saw_2000 || !p1_saw_2040 || p1_writes != 2)
          $fatal(1, "phase-1 FDC DMA writes missing (2000=%0d 2040=%0d count=%0d)", p1_saw_2000, p1_saw_2040, p1_writes);
        if (saw_stale)
          $fatal(1, "the CPU read the STALE cached dword after a DMA accept in a disabled cycle");
        if (!saw_pass)
          $fatal(1, "phase 1 reached no pass marker");
        if (!saw_b3) $fatal(1, "the guest never emitted POST B3 (phase 2 never ran)");
        if (!cached_b3) $fatal(1, "the 0x2010 and 0x2020 lines were not both filled before channel-0 transfer");
        if (saw_notc2) $fatal(1, "the two-byte channel-0 transfer never reached terminal count");
        if (!saw_b4)  $fatal(1, "the guest never emitted POST B4 (phase-2 terminal count)");
        if (p2_writes != 2 || !p2_saw_2020 || !p2_saw_201f)
          $fatal(1, "phase-2 DMA writes not {2020,201f} (writes=%0d 2020=%0d 201f=%0d)", p2_writes, p2_saw_2020, p2_saw_201f);
        // At 1 MHz (90 clk_sys / CPU edge), snoop back-pressure must hold write 2 until write 1's snoop
        // and rest edge complete (>= 80 clk_sys, vs ~8-12 clk_sys unthrottled DMAC cadence).
        if ((p2_t2 - p2_t1) < 80)
          $fatal(1, "phase-2 write 2 accepted %0d clk_sys after write 1 (< 80): snoop back-pressure did not hold",
                 p2_t2 - p2_t1);
        if (saw_stale_first)
          $fatal(1, "the 0x2020 line was STALE after the two-byte DMA transfer; memory now 2020=%08x 201c=%08x",
                 u_mem.peek(32'h0000_2020), u_mem.peek(32'h0000_201c));
        if (saw_stale_second)
          $fatal(1, "the 0x201C line was STALE after the two-byte DMA transfer; memory now 2020=%08x 201c=%08x",
                 u_mem.peek(32'h0000_2020), u_mem.peek(32'h0000_201c));
        if (!saw_pass2)
          $fatal(1, "the guest reached neither the pass nor a stale marker in phase 2");
        if (saw_nodrain) $fatal(1, "the FDC never left phase 1's result phase (phase 3 never ran)");
        if (!saw_b5) $fatal(1, "the guest never emitted POST B5 (phase 3 never ran)");
        if (saw_notc3 || !saw_pass3) $fatal(1, "the 1024-byte burst never reached terminal count");
        if (p3_writes != P3_BYTES)
          $fatal(1, "the phase-3 burst wrote %0d bytes, want exactly %0d", p3_writes, P3_BYTES);
        $display("NOTE dma_snoop_throttle: phase3 cpu_speed=%0d burst %0d bytes in %0d clk_sys (%0.1f us), %0d program passes inside it, longest gap %0d clk_sys (%0.2f us), bound %0d",
                 sel3, p3_writes, p3_last - p3_first, (p3_last - p3_first) * 1.0e6 / SYS_HZ,
                 p3_passes, p3_gap, p3_gap * 1.0e6 / SYS_HZ, GAP_BOUND);
        if (p3_last - p3_first <= GAP_BOUND)
          $fatal(1, "the phase-3 burst lasted only %0d clk_sys - not longer than the bound, the stall check proves nothing", p3_last - p3_first);
        if (sel3 == 4'd5 && p3_gap > GAP_BOUND)
          $fatal(1, "the CPU stalled %0d clk_sys (%0.2f us) during the unpaced DMA burst at 8 MHz, more than one 2HD byte time (%0d clk_sys): a snoop landed on every CPU edge",
                 p3_gap, p3_gap * 1.0e6 / SYS_HZ, GAP_BOUND);
        $display("NOTE dma_snoop_throttle: phase1_writes=%0d phase2_writes=%0d p2_gap=%0d clk_sys",
                 p1_writes, p2_writes, p2_t2 - p2_t1);
        // ==== VERDICT ====
        $display("TB_PC9821_DMA_SNOOP_THROTTLE: PASS");
        $finish;
      end
      begin
        repeat (15_000_000) @(posedge clk_sys);
        $fatal(1, "TB_PC9821_DMA_SNOOP_THROTTLE: timeout CS:EIP=%04x:%08x (POST B0=%0d B1=%0d B6=%0d B2=%0d B3=%0d B4=%0d B5=%0d)",
               cpu_cs, cpu_eip, saw_b0, saw_b1, saw_b6, saw_b2, saw_b3, saw_b4, saw_b5);
      end
    join
  end
endmodule

`default_nettype wire
