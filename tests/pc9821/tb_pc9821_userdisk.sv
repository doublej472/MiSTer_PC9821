`timescale 1ns/1ps

`ifndef IMG_WORDS
`define IMG_WORDS 2097152
`endif
// ==== WHAT THIS PROVES ====
// TB_PC9821_USERDISK:
// The AUTHENTIC firmware against a user IDE image reaches the IPL at 1FC0:0000, and before that it passes the CG-window configuration record asserted by the ITF's own writes (no repair store at 0x811, the accept-only stage 0x05). That is a control-flow criterion and cannot see wrong sector data; this is the only tier that exercises the disk at all, it is skipped when PC98_USERDISK is unset, and its instruments run during the run rather than on a timeout path.

module tb_pc9821_userdisk;
  localparam int IMG_WORDS = `IMG_WORDS;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  reg reset = 1;
  reg hps_apply_reset = 0;
  wire [55:0] rtc = 56'h05_26_09_12_12_34_56;

  reg ioctl_download = 0, ioctl_wr = 0;
  reg [15:0] ioctl_index = 0;
  reg [26:0] ioctl_addr = 0;
  reg [15:0] ioctl_dout = 0;
  wire ioctl_wait;

  reg [10:0] ps2_key = 0;
  reg [24:0] ps2_mouse = 25'd0;
  reg img_mounted = 0, img_readonly = 1;
  reg [63:0] img_size = 0;
  wire [31:0] fdd_lba;
  wire [5:0]  fdd_blk_cnt;
  wire        fdd_rd, fdd_wr;
  reg         fdd_ack = 0;
  wire [15:0] fdd_buff_din;
  reg         fdd_mounted = 0;
  wire [31:0] fdd1_lba;
  wire [5:0]  fdd1_blk_cnt;
  wire        fdd1_rd, fdd1_wr;
  reg         fdd1_ack = 0;
  wire [15:0] fdd1_buff_din;
  reg         fdd1_mounted = 0;
  reg  [63:0] fdd1_size = 0;
  reg hdd1_mounted = 0;
  reg [63:0] hdd1_size = 0;
  wire [31:0] hdd1_lba;
  wire [5:0] hdd1_blk_cnt;
  wire hdd1_rd;
  wire hdd1_wr = 1'b0;
  reg hdd1_ack = 0;
  wire [15:0] hdd1_buff_din = 16'd0;
  reg         hdd2_mounted = 0;
  reg         ide_bank1_hdd_osd = 1'b0;
  initial if ($test$plusargs("IDE_BANK1_HDD")) ide_bank1_hdd_osd = 1'b1;
  reg  [63:0] hdd2_size = 0;
  wire [31:0] hdd2_lba;
  wire [5:0]  hdd2_blk_cnt;
  wire        hdd2_rd, hdd2_wr;
  reg         hdd2_ack = 0;
  wire [15:0] hdd2_buff_din;
`ifdef USERDISK_CD
  localparam TB_CDROM = 1'b1;
`else
  localparam TB_CDROM = 1'b0;
`endif
`ifdef USERDISK_SDPH
  localparam TB_SDPH = 1'b1;
`else
  localparam TB_SDPH = 1'b0;
`endif
  wire sdph_req, sdph_up, sdph_ack, sdph_fault;
  wire [31:0] img_lba;
  wire [5:0] img_blk_cnt;
  wire img_rd, img_wr;
  reg img_ack = 0;
  reg [12:0] img_buff_addr = 0;
  reg [15:0] img_buff_din = 0;
  wire [15:0] img_buff_dout;
  reg img_buff_wr = 0;

  wire [31:0] ext_mem0_addr, ext_mem0_din;
  reg [31:0] ext_mem0_dout = 0;
  wire [3:0] ext_mem0_be;
  wire [7:0] ext_mem0_burstcount;
  wire ext_mem0_valid, ext_mem0_write;
  wire [31:0] ext_mem2_addr, ext_mem2_din;
  wire [3:0]  ext_mem2_be;
  wire        ext_mem2_valid, ext_mem2_write;
  reg  [31:0] ext_mem2_dout = 32'd0;
  reg         ext_mem2_resp_valid = 1'b0;
  reg  [31:0] pcm_mem [0:8191];
`ifdef USERDISK_SDPH
  wire sdph_pen, sdph_updn;
  wire [4:0] sdph_cntsel;
  reg  sdph_pdone = 1'b1, sdph_pen_d = 1'b0;
  integer sdph_busy = 0, sdph_steps = 0, sdph_pulses = 0;
  pc9821_sdram_dps sdph_dps (
      .clk(clk_sys), .step_req_async(sdph_req), .step_up_async(sdph_up),
      .phase_done_async(sdph_pdone), .phase_en(sdph_pen), .updn(sdph_updn), .cntsel(sdph_cntsel),
      .step_ack(sdph_ack), .fault(sdph_fault));
  always @(posedge clk_sys) begin
    sdph_pen_d <= sdph_pen;
    if (sdph_pen && !sdph_pen_d) begin
      sdph_busy <= 11;
      sdph_pulses <= sdph_pulses + 1;
    end else if (sdph_busy != 0) begin
      sdph_busy <= sdph_busy - 1;
      if (sdph_busy == 8) sdph_pdone <= 1'b0;
      if (sdph_busy == 1) begin
        sdph_pdone <= 1'b1;
        sdph_steps <= sdph_updn ? sdph_steps + 1 : sdph_steps - 1;
      end
    end
  end
  final $display("SDPH: pulses=%0d net_steps=%0d fault=%0d", sdph_pulses, sdph_steps, sdph_fault);
`else
  assign sdph_ack = 1'b0;
  assign sdph_fault = 1'b0;
`endif

  always @(posedge clk_sys) begin
    ext_mem2_resp_valid <= 1'b0;
    if (ext_mem2_valid) begin
      if (ext_mem2_write) begin
        for (int b = 0; b < 4; b++)
          if (ext_mem2_be[b]) pcm_mem[ext_mem2_addr[14:2]][b*8 +: 8] <= ext_mem2_din[b*8 +: 8];
      end else begin
        ext_mem2_dout <= pcm_mem[ext_mem2_addr[14:2]];
        ext_mem2_resp_valid <= 1'b1;
      end
    end
  end

  integer    sdram_latency = 0;
  integer    sdram_full    = 0;
  localparam [31:0] RAM_TOP_MAX = 32'h0220_0000;
  reg [31:0] sdram_top = 32'h0211_0000;
  function automatic [31:0] ram_size_base;
    begin
      case (ram_size)
        3'd0: ram_size_base = 32'h0010_0000;
        3'd1: ram_size_base = 32'h0020_0000;
        3'd2: ram_size_base = 32'h0040_0000;
        3'd3: ram_size_base = 32'h0080_0000;
        3'd4: ram_size_base = 32'h0100_0000;
        3'd5: ram_size_base = 32'h0200_0000;
        3'd6: ram_size_base = 32'h0400_0000;
        default: ram_size_base = 32'h0600_0000;
      endcase
    end
  endfunction
  function automatic [31:0] ram_size_model_top;
    reg [31:0] top;
    begin
      top = ram_size_base() + 32'h0016_0000;
      ram_size_model_top = (top > RAM_TOP_MAX) ? RAM_TOP_MAX : top;
    end
  endfunction
  function automatic [31:0] ram_size_extent;
    reg [31:0] base;
    begin
      base = ram_size_base() + 32'h0010_0000 + 32'h0006_0000;
      ram_size_extent = (base > RAM_TOP_MAX) ? RAM_TOP_MAX : base;
    end
  endfunction
  initial begin
    void'($value$plusargs("SDRAM_LATENCY=%d", sdram_latency));
    void'($value$plusargs("SDRAM_FULL=%d", sdram_full));
  end
  reg sdram_cfg_done = 1'b0;
  reg [31:0] sdram_pack_lo = 32'h0200_0000;
  always @(posedge clk_sys) begin
    if (!sdram_cfg_done) begin
      sdram_cfg_done <= 1'b1;
      sdram_pack_lo  <= ram_size_base();
      sdram_top <= (sdram_full != 0) ? ram_size_extent() : ram_size_model_top();
    end
  end

  integer pack_writes = 0;
  integer above_ram_writes = 0;
  always @(posedge clk_sys) begin
    if (ext_mem0_valid && ext_mem0_ready && ext_mem0_write) begin
      if (ext_mem0_addr >= sdram_pack_lo) begin
        above_ram_writes <= above_ram_writes + 1;
        if (ext_mem0_addr < sdram_pack_lo + 32'h0010_0000) begin
          pack_writes <= pack_writes + 1;
          if (pack_writes < 10 || (pack_writes % 1000) == 0)
            $display("PACKWR n=%0d addr=%08x be=%x data=%08x", pack_writes,
                     ext_mem0_addr, ext_mem0_be, ext_mem0_din);
        end
      end
    end
  end

  reg       ext_mem0_ready_r = 1'b1;
  reg [7:0] lat_cnt = 8'd0;
  reg [7:0]  rd_left = 8'd0;
  reg [31:0] rd_addr = 32'd0;
  wire ext_mem0_ready = ext_mem0_ready_r && (rd_left == 8'd0);
  always @(posedge clk_sys) begin
    if (sdram_latency == 0) begin
      lat_cnt           <= 8'd0;
      ext_mem0_ready_r  <= 1'b1;
    end else if (ext_mem0_valid && ext_mem0_ready) begin
      lat_cnt           <= 8'd0;
      ext_mem0_ready_r  <= 1'b0;
    end else if (!ext_mem0_valid) begin
      lat_cnt           <= 8'd0;
      ext_mem0_ready_r  <= 1'b0;
    end else if (lat_cnt >= sdram_latency[7:0]) begin
      ext_mem0_ready_r  <= 1'b1;
    end else begin
      lat_cnt           <= lat_cnt + 8'd1;
      ext_mem0_ready_r  <= 1'b0;
    end
  end
  reg ext_mem0_resp_valid = 0;

  wire [7:0] debug_post_code;
  wire debug_post_write, debug_bios_loaded, software_reset;
  wire [7:0] dbg_uart_byte;
  wire dbg_uart_we;
  wire [15:0] cpu_cs;
  wire cpu_pe, cpu_vm;
  wire [31:0] cpu_eip, cpu_cs_base;
  reg [2:0] ram_size = 3'd5;
  integer   ram_size_arg = 5;
  initial begin
    void'($value$plusargs("RAM_SIZE=%d", ram_size_arg));
    ram_size = ram_size_arg[2:0];
  end
  reg gdc_5mhz = 1'b0;
  initial if ($test$plusargs("GDC_CLOCK_5MHZ")) gdc_5mhz = 1'b1;
  reg [2:0] fdd_mode = 3'd0;
  integer   fdd_mode_arg = 0;
  initial if ($value$plusargs("FDD_MODE=%d", fdd_mode_arg)) fdd_mode = fdd_mode_arg[2:0];
  reg text20_osd = 1'b0, msw_keep_osd = 1'b0;
  initial begin
    if ($test$plusargs("TEXT_LINES_20")) text20_osd   = 1'b1;
    if ($test$plusargs("MSW_KEEP"))      msw_keep_osd = 1'b1;
  end
  reg [1:0] floppy_mode_osd = 2'd0;
  integer   floppy_mode_arg = 0;
  initial if ($value$plusargs("FLOPPY_MODE=%d", floppy_mode_arg))
    floppy_mode_osd = floppy_mode_arg[1:0];

  wire [7:0] video_r, video_g, video_b;
  wire video_ce, video_blank_n, video_hsync, video_vsync;

  reg [63:0] tb_cycle = 64'd0;
  always @(posedge clk_sys) tb_cycle <= tb_cycle + 64'd1;

  longint unsigned mr_every = 0, mr_next = 0;
  integer mr_left = 3, mr_hold = 2000, mr_cnt = 0, mr_boot = 0;
  reg mr_reset = 1'b0;
  initial begin
    if ($value$plusargs("RESET_EVERY=%d", mr_every)) mr_next = mr_every;
    void'($value$plusargs("RESETS=%d", mr_left));
    void'($value$plusargs("RESET_HOLD=%d", mr_hold));
  end
  always @(posedge clk_sys) begin
    if (mr_every != 0 && mr_left != 0 && !mr_reset && tb_cycle >= mr_next) begin
      mr_reset <= 1'b1;
      mr_cnt = 0;
      mr_boot = mr_boot + 1;
      $display("MRESET %0d assert cyc=%0d", mr_boot, tb_cycle);
    end else if (mr_reset) begin
      mr_cnt = mr_cnt + 1;
      if (mr_cnt >= mr_hold) begin
        mr_reset <= 1'b0;
        mr_left = mr_left - 1;
        mr_next = tb_cycle + mr_every;
        $display("MRESET %0d release cyc=%0d", mr_boot, tb_cycle);
      end
    end
  end

  reg [15:0] pack_words [0:19'h653ff];
  reg [15:0] disk_words [0:IMG_WORDS-1];
  reg [31:0] ram [0:8912895];
  integer idx, lane;

  function automatic [7:0] ram_byte(input [31:0] addr);
    ram_byte = ram[addr >> 2] >> (((addr % 4) * 8));
  endfunction

  reg [7:0] wa54d_last = 8'h00;
  reg       wa54d_b5_seen = 1'b0, wa54d_b2_seen = 1'b0;
  reg [15:0] wa54d_div = 16'd0;
  always @(posedge clk_sys) begin
    wa54d_div <= wa54d_div + 1;
    if (wa54d_div == 0) begin
      wa54d_last <= ram_byte(32'h0000_054D);
      if (ram_byte(32'h0000_054D)[5]) wa54d_b5_seen <= 1'b1;
      if (ram_byte(32'h0000_054D)[2]) wa54d_b2_seen <= 1'b1;
    end
  end

  wire [31:0] ext_mem1_addr;
  wire [7:0]  ext_mem1_burstcount;
  wire        ext_mem1_valid;
  reg  [31:0] ext_mem1_dout = 32'd0;
  reg         ext_mem1_resp_valid = 1'b0;
  reg  [7:0]  f1_left = 8'd0;
  reg  [31:0] f1_addr = 32'd0;
  wire        ext_mem1_ready = (f1_left == 8'd0);
  always @(posedge clk_sys) begin
    ext_mem1_resp_valid <= 1'b0;
    if (f1_left != 8'd0) begin
      ext_mem1_dout <= ram[f1_addr[31:2]];
      ext_mem1_resp_valid <= 1'b1;
      f1_addr <= f1_addr + 32'd4;
      f1_left <= f1_left - 8'd1;
    end else if (ext_mem1_valid) begin
      f1_addr <= ext_mem1_addr;
      f1_left <= (ext_mem1_burstcount == 8'd0) ? 8'd1 : ext_mem1_burstcount;
    end
  end

  wire cdda_wr;
  wire cdda_flush;
  reg  [12:0] cdda_fill = 13'd0;
  reg  [10:0] cdda_div = 11'd0;
  reg  [9:0]  cdda_pn = 10'd0;
  reg         cdda_played = 1'b0;
  wire cdda_req  = TB_CDROM && cdda_fill <= 13'd5548;
  wire cdda_req4 = TB_CDROM && cdda_fill <= 13'd3784;
  wire cdda_drain = (cdda_div == 11'd1133 && cdda_fill != 13'd0);
  always @(posedge clk_sys) begin
    cdda_div <= (cdda_div == 11'd1133) ? 11'd0 : cdda_div + 11'd1;
    cdda_played <= 1'b0;
    if (cdda_flush) begin
      cdda_fill <= 13'd0; cdda_pn <= 10'd0;
    end else begin
      cdda_fill <= cdda_fill + (cdda_wr ? 13'd1 : 13'd0) - (cdda_drain ? 13'd1 : 13'd0);
      if (cdda_drain) begin
        if (cdda_pn == 10'd587) begin cdda_pn <= 10'd0; cdda_played <= 1'b1; end
        else cdda_pn <= cdda_pn + 10'd1;
      end
    end
  end

`ifdef IO_XE10
  localparam TB_IO_XE10 = 1'b1;
`else
  localparam TB_IO_XE10 = 1'b0;
`endif
`ifdef TB_SYS_FREQ
  localparam integer TB_FREQ = `TB_SYS_FREQ;
`else
  localparam integer TB_FREQ = 50_000_000;
`endif
`ifdef TB_CACHE_BITS
  localparam integer TB_CBITS = `TB_CACHE_BITS;
`else
  localparam integer TB_CBITS = 4;
`endif

  // ==== DUT ====
  pc9821_system #(
      .SYS_CLOCK_HZ(TB_FREQ), .DCACHE_SET_BITS(TB_CBITS), .ICACHE_SET_BITS(TB_CBITS),
      .ENABLE_X87(1'b0), .MPU_EN(1'b1),
      .CDROM_EN(TB_CDROM), .CDROM_AUDIO_EN(TB_CDROM), .CDROM_LOG_EN(TB_CDROM),
      .SDRAM_PHASE_DYN(TB_SDPH)
  ) dut (
      .clk_sys(clk_sys),
      .io_timing_xe10(TB_IO_XE10),
      .reset(reset | mr_reset), .hps_apply_reset(hps_apply_reset),
      .rtc(rtc), .rtc_upd(1'b0),
      .software_reset(software_reset),
      .ext_mem_busy(1'b0),
      .ext_mem0_addr(ext_mem0_addr), .ext_mem0_din(ext_mem0_din),
      .ext_mem0_dout(ext_mem0_dout),
      .ext_mem0_resp_valid(ext_mem0_resp_valid),
      .ext_mem0_be(ext_mem0_be), .ext_mem0_burst(ext_mem0_burstcount),
      .ext_mem0_ready(ext_mem0_ready),
      .ext_mem0_valid(ext_mem0_valid), .ext_mem0_write(ext_mem0_write),
      .ext_mem1_addr(ext_mem1_addr), .ext_mem1_dout(ext_mem1_dout),
      .ext_mem1_resp_valid(ext_mem1_resp_valid),
      .ext_mem1_burst(ext_mem1_burstcount), .ext_mem1_ready(ext_mem1_ready),
      .ext_mem1_valid(ext_mem1_valid),
      .ext_mem2_addr(ext_mem2_addr), .ext_mem2_din(ext_mem2_din), .ext_mem2_dout(ext_mem2_dout),
      .ext_mem2_resp_valid(ext_mem2_resp_valid), .ext_mem2_be(ext_mem2_be), .ext_mem2_ready(1'b1),
      .ext_mem2_valid(ext_mem2_valid), .ext_mem2_write(ext_mem2_write),
      .ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
      .ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr),
      .ioctl_dout(ioctl_dout), .ioctl_wait(ioctl_wait),
      .img_mounted(img_mounted), .img_readonly(img_readonly),
      .img_size(img_size), .img_lba(img_lba), .img_blk_cnt(img_blk_cnt),
      .img_rd(img_rd), .img_wr(img_wr), .img_ack(img_ack),
      .img_buff_addr(img_buff_addr), .img_buff_din(img_buff_din),
      .img_buff_dout(img_buff_dout), .img_buff_wr(img_buff_wr),
      .fdd_mounted(fdd_mounted), .fdd_size(img_size), .fdd_lba(fdd_lba),
      .fdd_blk_cnt(fdd_blk_cnt), .fdd_rd(fdd_rd), .fdd_wr(fdd_wr), .fdd_ack(fdd_ack),
      .fdd_buff_din(fdd_buff_din),
      .fdd1_mounted(fdd1_mounted), .fdd1_size(fdd1_size), .fdd1_lba(fdd1_lba),
      .fdd1_blk_cnt(fdd1_blk_cnt), .fdd1_rd(fdd1_rd), .fdd1_wr(fdd1_wr), .fdd1_ack(fdd1_ack),
      .fdd1_buff_din(fdd1_buff_din),
      .hdd1_mounted(hdd2_mounted), .hdd1_size(hdd2_size), .hdd1_lba(hdd2_lba),
      .hdd1_blk_cnt(hdd2_blk_cnt), .hdd1_rd(hdd2_rd), .hdd1_wr(hdd2_wr), .hdd1_ack(hdd2_ack),
      .hdd1_buff_din(hdd2_buff_din),
      .cd_mounted(hdd1_mounted), .cd_size(hdd1_size), .cd_lba(hdd1_lba),
      .cd_blk_cnt(hdd1_blk_cnt), .cd_rd(hdd1_rd), .cd_ack(hdd1_ack),
      .cdda_req(cdda_req), .cdda_req4(cdda_req4), .cdda_played(cdda_played),
      .cdda_flush(cdda_flush), .cdda_wr(cdda_wr), .cdda_data(),
      .ps2_key(ps2_key), .ps2_mouse(ps2_mouse), .ram_size(ram_size),
      .ram_size_max(ram_size),
      .ide_bank1_hdd(ide_bank1_hdd_osd || !TB_CDROM),
      .gdc_clock_5m(gdc_5mhz),
      .boot_order_sel(fdd_mode),
      .text_lines_20(text20_osd), .msw_keep(msw_keep_osd),
      .floppy_mode(floppy_mode_osd),
      .dbg_uart_byte(dbg_uart_byte), .dbg_uart_we(dbg_uart_we), .dbg_uart_accept(1'b1),
      .sdph_step_req(sdph_req), .sdph_step_up(sdph_up),
      .sdph_step_ack(sdph_ack), .sdph_fault(sdph_fault),
      .trace_trig(),
      .debug_post_code(debug_post_code), .debug_post_write(debug_post_write),
      .debug_bios_loaded(debug_bios_loaded), .cpu_cs(cpu_cs),
      .cpu_pe(cpu_pe), .cpu_vm(cpu_vm), .cpu_eip(cpu_eip), .cpu_cs_base(cpu_cs_base),
      .video_ce(video_ce), .video_blank_n(video_blank_n),
      .video_hsync(video_hsync), .video_vsync(video_vsync),
      .video_r(video_r), .video_g(video_g), .video_b(video_b)
  );

  always @(posedge clk_sys) begin
    ext_mem0_resp_valid <= 1'b0;
    if (ext_mem0_valid && ext_mem0_ready) begin
      idx = ext_mem0_addr[25:2];
      if (ext_mem0_write) begin
        if (ext_mem0_addr < sdram_top)
          for (lane = 0; lane < 4; lane = lane + 1)
            if (ext_mem0_be[lane])
              ram[idx][lane*8 +: 8] <= ext_mem0_din[lane*8 +: 8];
      end else begin
        ext_mem0_dout <= (ext_mem0_addr < sdram_top) ? ram[idx] : 32'hFFFF_FFFF;
        ext_mem0_resp_valid <= 1'b1;
        rd_addr <= ext_mem0_addr + 32'd4;
        rd_left <= (ext_mem0_burstcount == 8'd0) ? 8'd0 : (ext_mem0_burstcount - 8'd1);
      end
    end else if (rd_left != 8'd0) begin
      idx = rd_addr[25:2];
      ext_mem0_dout <= (rd_addr < sdram_top) ? ram[idx] : 32'hFFFF_FFFF;
      ext_mem0_resp_valid <= 1'b1;
      rd_addr <= rd_addr + 32'd4;
      rd_left <= rd_left - 8'd1;
    end
  end

  // ==== STIMULUS ====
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

  reg [2:0] disk_state = 0;
  reg [15:0] disk_index = 0;
  reg [15:0] disk_total = 0;
  integer    img_fd = 0;
  reg [15:0] file_buf [0:16383];
  initial begin : img_file_open
    reg [1023:0] img_path;
    if ($value$plusargs("IMG_FILE=%s", img_path)) begin
      img_fd = $fopen(img_path, "rb");
      if (img_fd == 0) $fatal(1, "TB_PC9821_USERDISK: FAIL (+IMG_FILE could not be opened)");
      $display("IMG_FILE serving sectors from the image file (fd %0d)", img_fd);
    end
    if ($test$plusargs("IMG_RW")) begin
      if (img_fd == 0) $fatal(1, "TB_PC9821_USERDISK: FAIL (+IMG_RW needs +IMG_FILE)");
      img_readonly = 1'b0;
      $display("IMG_RW the disk is writable; writes go to an in-memory overlay");
    end
  end
  reg [15:0] img_ovl [longint];
  integer    img_wr_log = 0;
  integer    img1_fd = 0;
  reg        srv1 = 0;
  reg [15:0] img1_ovl [longint];
  initial begin : img1_file_open
    reg [1023:0] img1_path;
    if ($value$plusargs("IMG1_FILE=%s", img1_path))
      $fatal(1, "TB_PC9821_USERDISK: FAIL (+IMG1_FILE is retired: the second hard disk is +HDD2_FILE)");
    if ($value$plusargs("CD_FILE=%s", img1_path)) begin
      if (!TB_CDROM) $fatal(1, "TB_PC9821_USERDISK: FAIL (+CD_FILE needs a -DUSERDISK_CD build)");
      img1_fd = $fopen(img1_path, "rb");
      if (img1_fd == 0) $fatal(1, "TB_PC9821_USERDISK: FAIL (+CD_FILE could not be opened)");
      $display("CD_FILE slot 4 (the CD-ROM) served from the image file (fd %0d)", img1_fd);
    end
  end
  task automatic img1_file_read(input [31:0] lba, input [15:0] words);
    integer w, lo, hi;
    begin
      void'($fseek(img1_fd, lba * 512, 0));
      for (w = 0; w < words; w = w + 1) begin
        lo = $fgetc(img1_fd); hi = $fgetc(img1_fd);
        file_buf[w] = (lo < 0 || hi < 0) ? 16'd0 : {hi[7:0], lo[7:0]};
        if (img1_ovl.exists(longint'(lba) * 256 + w)) file_buf[w] = img1_ovl[longint'(lba) * 256 + w];
      end
    end
  endtask
  integer hdd1_rd_log = 0;
  integer    img2_fd = 0;
  reg        srv2 = 0;
  reg [15:0] img2_ovl [longint];
  integer    hdd2_log = 0;
  initial begin : img2_file_open
    reg [1023:0] img2_path;
    if ($value$plusargs("HDD2_FILE=%s", img2_path)) begin
      img2_fd = $fopen(img2_path, "rb");
      if (img2_fd == 0) $fatal(1, "TB_PC9821_USERDISK: FAIL (+HDD2_FILE could not be opened)");
      $display("HDD2_FILE slot 3 (HDD2) served from the image file (fd %0d)", img2_fd);
    end
  end
  task automatic img2_file_read(input [31:0] lba, input [15:0] words);
    integer w, lo, hi;
    begin
      void'($fseek(img2_fd, lba * 512, 0));
      for (w = 0; w < words; w = w + 1) begin
        lo = $fgetc(img2_fd); hi = $fgetc(img2_fd);
        file_buf[w] = (lo < 0 || hi < 0) ? 16'd0 : {hi[7:0], lo[7:0]};
        if (img2_ovl.exists(longint'(lba) * 256 + w)) file_buf[w] = img2_ovl[longint'(lba) * 256 + w];
      end
    end
  endtask
  integer    fdd_fd = 0;
  reg        srvf = 0;
  reg [15:0] fdd_ovl [longint];
  integer    fdd_rd_log = 0;
  initial begin : fdd_file_open
    reg [1023:0] fdd_path;
    if ($value$plusargs("FDD_FILE=%s", fdd_path)) begin
      fdd_fd = $fopen(fdd_path, "rb");
      if (fdd_fd == 0) $fatal(1, "TB_PC9821_USERDISK: FAIL (+FDD_FILE could not be opened)");
      $display("FDD_FILE slot 1 (FDD1) served from the image file (fd %0d)", fdd_fd);
    end
  end
  integer    fdd2_fd = 0;
  reg        srvf2 = 0;
  reg [15:0] fdd2_ovl [longint];
  initial begin : fdd2_file_open
    reg [1023:0] fdd2_path;
    if ($value$plusargs("FDD2_FILE=%s", fdd2_path)) begin
      fdd2_fd = $fopen(fdd2_path, "rb");
      if (fdd2_fd == 0) $fatal(1, "TB_PC9821_USERDISK: FAIL (+FDD2_FILE could not be opened)");
      $display("FDD2_FILE (FDD2) served from the image file (fd %0d)", fdd2_fd);
    end
  end
  task automatic fdd2_file_read(input [31:0] lba, input [15:0] words);
    integer w, lo, hi;
    begin
      void'($fseek(fdd2_fd, lba * 512, 0));
      for (w = 0; w < words; w = w + 1) begin
        lo = $fgetc(fdd2_fd); hi = $fgetc(fdd2_fd);
        file_buf[w] = (lo < 0 || hi < 0) ? 16'd0 : {hi[7:0], lo[7:0]};
        if (fdd2_ovl.exists(longint'(lba) * 256 + w)) file_buf[w] = fdd2_ovl[longint'(lba) * 256 + w];
      end
    end
  endtask
  task automatic fdd_file_read(input [31:0] lba, input [15:0] words);
    integer w, lo, hi;
    begin
      void'($fseek(fdd_fd, lba * 512, 0));
      for (w = 0; w < words; w = w + 1) begin
        lo = $fgetc(fdd_fd); hi = $fgetc(fdd_fd);
        file_buf[w] = (lo < 0 || hi < 0) ? 16'd0 : {hi[7:0], lo[7:0]};
        if (fdd_ovl.exists(longint'(lba) * 256 + w)) file_buf[w] = fdd_ovl[longint'(lba) * 256 + w];
      end
    end
  endtask
  task automatic img_file_read(input [31:0] lba, input [15:0] words);
    integer w, lo, hi;
    begin
      void'($fseek(img_fd, lba * 512, 0));
      for (w = 0; w < words; w = w + 1) begin
        lo = $fgetc(img_fd); hi = $fgetc(img_fd);
        file_buf[w] = (lo < 0 || hi < 0) ? 16'd0 : {hi[7:0], lo[7:0]};
        if (img_ovl.exists(longint'(lba) * 256 + w)) file_buf[w] = img_ovl[longint'(lba) * 256 + w];
      end
    end
  endtask
  int unsigned hps_delay = 0, hps_gap = 0;
  int unsigned hps_wait = 0, hps_gapc = 0;
  initial begin
    void'($value$plusargs("HPS_DELAY=%d", hps_delay));
    void'($value$plusargs("HPS_GAP=%d", hps_gap));
  end
  always @(posedge clk_sys) begin
    img_buff_wr <= 1'b0;
    case (disk_state)
      0: if ((hdd1_rd || hdd1_wr || img_rd || img_wr || (fdd_rd && fdd_fd != 0) ||
             (fdd1_rd && fdd2_fd != 0) || ((hdd2_rd || hdd2_wr) && img2_fd != 0)) &&
             hps_wait < hps_delay) begin
        hps_wait <= hps_wait + 1;
      end else if (hdd2_rd && img2_fd != 0) begin
        hps_wait <= 0;
        srv1 <= 1'b0; srvf <= 1'b0; srvf2 <= 1'b0; srv2 <= 1'b1;
        hdd2_ack <= 1'b1;
        disk_index <= 0;
        img2_file_read(hdd2_lba, ({10'd0, hdd2_blk_cnt} + 16'd1) << 8);
        disk_total <= ({10'd0, hdd2_blk_cnt} + 16'd1) << 8;
        if (hdd2_log < 400)
          $display("HDD2 READ lba=%0d blocks=%0d cyc=%0d", hdd2_lba, hdd2_blk_cnt + 1, tb_cycle);
        hdd2_log = hdd2_log + 1;
        disk_state <= 1;
      end else if (hdd2_wr && img2_fd != 0) begin
        hps_wait <= 0;
        srv1 <= 1'b0; srvf <= 1'b0; srvf2 <= 1'b0; srv2 <= 1'b1;
        hdd2_ack <= 1'b1;
        disk_index <= 0;
        img_buff_addr <= 13'd0;
        disk_total <= ({10'd0, hdd2_blk_cnt} + 16'd1) << 8;
        if (hdd2_log < 400)
          $display("HDD2 WRITE lba=%0d blocks=%0d cyc=%0d", hdd2_lba, hdd2_blk_cnt + 1, tb_cycle);
        hdd2_log = hdd2_log + 1;
        disk_state <= 3;
      end else if (fdd_rd && fdd_fd != 0) begin
        hps_wait <= 0;
        srv1 <= 1'b0; srvf <= 1'b1; srvf2 <= 1'b0; srv2 <= 1'b0;
        fdd_ack <= 1'b1;
        disk_index <= 0;
        fdd_file_read(fdd_lba, ({10'd0, fdd_blk_cnt} + 16'd1) << 8);
        disk_total <= ({10'd0, fdd_blk_cnt} + 16'd1) << 8;
        if (fdd_rd_log < 400)
          $display("FDD READ lba=%0d blocks=%0d cyc=%0d", fdd_lba, fdd_blk_cnt + 1, tb_cycle);
        fdd_rd_log = fdd_rd_log + 1;
        disk_state <= 1;
      end else if (fdd1_rd && fdd2_fd != 0) begin
        hps_wait <= 0;
        srv1 <= 1'b0; srvf <= 1'b0; srvf2 <= 1'b1; srv2 <= 1'b0;
        fdd1_ack <= 1'b1;
        disk_index <= 0;
        fdd2_file_read(fdd1_lba, ({10'd0, fdd1_blk_cnt} + 16'd1) << 8);
        disk_total <= ({10'd0, fdd1_blk_cnt} + 16'd1) << 8;
        if (fdd_rd_log < 400)
          $display("FDD2 READ lba=%0d blocks=%0d cyc=%0d", fdd1_lba, fdd1_blk_cnt + 1, tb_cycle);
        fdd_rd_log = fdd_rd_log + 1;
        disk_state <= 1;
      end else if (fdd1_wr && fdd2_fd != 0) begin
        hps_wait <= 0;
        srv1 <= 1'b0; srvf <= 1'b0; srvf2 <= 1'b1; srv2 <= 1'b0;
        fdd1_ack <= 1'b1;
        disk_index <= 0;
        img_buff_addr <= 13'd0;
        disk_total <= ({10'd0, fdd1_blk_cnt} + 16'd1) << 8;
        $display("FDD2 WRITE lba=%0d blocks=%0d cyc=%0d", fdd1_lba, fdd1_blk_cnt + 1, tb_cycle);
        disk_state <= 3;
      end else if (fdd_wr && fdd_fd != 0) begin
        hps_wait <= 0;
        srv1 <= 1'b0; srvf <= 1'b1; srvf2 <= 1'b0; srv2 <= 1'b0;
        fdd_ack <= 1'b1;
        disk_index <= 0;
        img_buff_addr <= 13'd0;
        disk_total <= ({10'd0, fdd_blk_cnt} + 16'd1) << 8;
        $display("FDD WRITE lba=%0d blocks=%0d cyc=%0d", fdd_lba, fdd_blk_cnt + 1, tb_cycle);
        disk_state <= 3;
      end else if (hdd1_rd && img1_fd != 0) begin
        hps_wait <= 0;
        srv1 <= 1'b1; srvf <= 1'b0; srvf2 <= 1'b0; srv2 <= 1'b0;
        hdd1_ack <= 1'b1;
        disk_index <= 0;
        img1_file_read(hdd1_lba, ({10'd0, hdd1_blk_cnt} + 16'd1) << 8);
        disk_total <= ({10'd0, hdd1_blk_cnt} + 16'd1) << 8;
        if (hdd1_rd_log < 40)
          $display("CD READ lba=%0d blocks=%0d cyc=%0d", hdd1_lba, hdd1_blk_cnt + 1, tb_cycle);
        hdd1_rd_log = hdd1_rd_log + 1;
        disk_state <= 1;
      end else if (hdd1_wr && img1_fd != 0) begin
        hps_wait <= 0;
        srv1 <= 1'b1; srv2 <= 1'b0;
        hdd1_ack <= 1'b1;
        disk_index <= 0;
        img_buff_addr <= 13'd0;
        disk_total <= 16'd256;
        $display("HDD1 WRITE lba=%0d cyc=%0d", hdd1_lba, tb_cycle);
        disk_state <= 3;
      end else if (img_rd) begin
        hps_wait <= 0;
        srv1 <= 1'b0; srvf <= 1'b0; srvf2 <= 1'b0; srv2 <= 1'b0;
        img_ack <= 1'b1;
        disk_index <= 0;
        if (img_fd != 0) img_file_read(img_lba, ({10'd0, img_blk_cnt} + 16'd1) << 8);
        disk_total <= ({10'd0, img_blk_cnt} + 16'd1) << 8;
        disk_state <= 1;
      end else if (img_wr && !img_readonly) begin
        hps_wait <= 0;
        srv1 <= 1'b0; srvf <= 1'b0; srvf2 <= 1'b0; srv2 <= 1'b0;
        img_ack <= 1'b1;
        disk_index <= 0;
        img_buff_addr <= 13'd0;
        disk_total <= ({10'd0, img_blk_cnt} + 16'd1) << 8;
        if (img_wr_log < 200)
          $display("IMG WRITE lba=%0d blocks=%0d cyc=%0d", img_lba, img_blk_cnt + 1, tb_cycle);
        img_wr_log = img_wr_log + 1;
        disk_state <= 3;
      end
      3: disk_state <= 4;
      4: disk_state <= 5;
      5: begin
        if (srvf) fdd_ovl[longint'(fdd_lba) * 256 + disk_index] = fdd_buff_din;
        else if (srvf2) fdd2_ovl[longint'(fdd1_lba) * 256 + disk_index] = fdd1_buff_din;
        else if (srv1) img1_ovl[longint'(hdd1_lba) * 256 + disk_index] = hdd1_buff_din;
        else if (srv2) img2_ovl[longint'(hdd2_lba) * 256 + disk_index] = hdd2_buff_din;
        else      img_ovl[longint'(img_lba) * 256 + disk_index] = img_buff_dout;
        if (disk_index == (disk_total - 16'd1)) disk_state <= 2;
        else begin
          disk_index <= disk_index + 16'd1;
          img_buff_addr <= disk_index[12:0] + 13'd1;
          disk_state <= 3;
        end
      end
      1: if (hps_gapc < hps_gap) hps_gapc <= hps_gapc + 1;
      else begin
        hps_gapc <= 0;
        img_buff_wr <= 1'b1;
        img_buff_addr <= disk_index[12:0];
        img_buff_din <= (img_fd != 0 || srv1 || srvf || srvf2 || srv2) ? file_buf[disk_index[13:0]] :
            (img_lba*32'd256 + {16'd0, disk_index}) < IMG_WORDS ?
            disk_words[img_lba*32'd256 + {16'd0, disk_index}] : 16'd0;
        if (disk_index == (disk_total - 16'd1)) disk_state <= 2;
        else disk_index <= disk_index + 16'd1;
      end
      2: begin
        img_ack <= 1'b0;
        hdd1_ack <= 1'b0;
        hdd2_ack <= 1'b0;
        fdd_ack <= 1'b0;
        fdd1_ack <= 1'b0;
        disk_state <= 0;
      end
      default: disk_state <= 0;
    endcase
  end

  // ==== PUBLIC-PORT MONITORS ====
  wire [31:0] pc_now = cpu_cs_base + cpu_eip;
  reg [15:0] previous_cs = 16'hFFFF;
  integer lba_log = 0, cs_log = 0;
  always @(posedge clk_sys) begin
    if (img_rd) begin
      if (lba_log < 400)
        $display("IMG READ lba=%0d (%08x) by=%0x:%08x cyc=%0d",
                 img_lba, img_lba, cpu_cs, cpu_eip, tb_cycle);
      lba_log = lba_log + 1;
    end
    if (cpu_cs != previous_cs) begin
      if (cs_log < 400 || (cs_log % 100000) == 0)
        $display("CS CHANGE #%0d %04x -> %04x base=%08x eip=%08x pe=%b",
                 cs_log, previous_cs, cpu_cs, cpu_cs_base, cpu_eip, cpu_pe);
      cs_log = cs_log + 1;
      previous_cs <= cpu_cs;
    end
    if (software_reset)
      $display("TRIPLE FAULT CS:EIP=%04x:%08x", cpu_cs, cpu_eip);
  end

  localparam integer PC_HIST = 4096;
  reg [31:0] pc_hist [0:PC_HIST-1];
  integer pc_idx = 0;
  reg [31:0] pc_last = 32'hFFFF_FFFF;
  reg [31:0] pc_same_cycles = 32'd0;
  reg [31:0] stop_on_stall = 32'd0;
  reg        stalled = 1'b0;
  reg [31:0] pc_same_max = 32'd0;
  always @(posedge clk_sys) begin
    if (pc_now != pc_last) begin
      pc_same_cycles <= 32'd1;
      pc_hist[pc_idx % PC_HIST] <= pc_now;
      pc_idx <= pc_idx + 1;
      pc_last <= pc_now;
    end else begin
      if (pc_same_cycles != 32'hFFFF_FFFF)
        pc_same_cycles <= pc_same_cycles + 32'd1;
    end
    if (pc_same_cycles > pc_same_max) pc_same_max <= pc_same_cycles;
    if (stop_on_stall != 32'd0 && pc_same_cycles >= stop_on_stall) stalled <= 1'b1;
  end

  reg        stop_now = 1'b0;
  reg        past_ipl = 1'b0;
  reg        stop_at_pc_valid = 1'b0;
  reg        stop_at_cycle_valid = 1'b0;
  reg [63:0] stop_cycle = 64'hFFFF_FFFF_FFFF_FFFF;
  reg [31:0] stop_pc = 32'hFFFF_FFFF;
  reg [31:0] stop_pc_hits = 32'd1;
  reg [31:0] stop_pc_seen = 32'd0;
  always @(posedge clk_sys) begin
    if (!stop_now) begin
      if (stop_at_cycle_valid && tb_cycle >= stop_cycle) begin
        $display("MEASURE stop=cycle cyc=%0d", tb_cycle);
        stop_now <= 1'b1;
      end else if (stop_at_pc_valid && pc_now[31:4] == stop_pc[31:4]) begin
        stop_pc_seen <= stop_pc_seen + 32'd1;
        if (stop_pc_seen + 32'd1 >= stop_pc_hits) begin
          $display("MEASURE stop=pc want=%08x at=%08x hits=%0d cyc=%0d", stop_pc,
                   pc_now, stop_pc_seen + 32'd1, tb_cycle);
          stop_now <= 1'b1;
        end
      end
    end
  end

  longint unsigned pc_sample = 0;
  initial void'($value$plusargs("PC_SAMPLE=%d", pc_sample));
  always @(posedge clk_sys)
    if (pc_sample != 0 && tb_cycle != 0 && (tb_cycle % pc_sample) == 0)
      $display("PCS cyc=%0d %04x:%08x lin=%08x pe=%0d vm=%0d",
               tb_cycle, cpu_cs, cpu_eip, pc_now, cpu_pe, cpu_vm);

  localparam integer KEY_HOLD = 400_000, KEY_GAP = 4_000_000;
  reg [127:0] keyseq = 128'd0;
  integer     keyseq_n = 0, keyseq_i = 0;
  reg [63:0]  keyseq_at = 64'hFFFF_FFFF_FFFF_FFFF, keyseq_next = 64'd0;
  reg         keyseq_down = 1'b0, keyseq_tgl = 1'b0;
  initial begin
    void'($value$plusargs("KEYSEQ=%h", keyseq));
    void'($value$plusargs("KEYSEQ_N=%d", keyseq_n));
    if ($value$plusargs("KEYSEQ_AT=%d", keyseq_at)) keyseq_next = keyseq_at;
  end
  always @(posedge clk_sys) begin
    if (keyseq_i < keyseq_n && tb_cycle >= keyseq_at && tb_cycle >= keyseq_next) begin
      keyseq_tgl <= ~keyseq_tgl;
      ps2_key <= {~keyseq_tgl, ~keyseq_down, 1'b0, keyseq[(keyseq_n-1-keyseq_i)*8 +: 8]};
      $display("KEYSEQ %s %02x cyc=%0d", keyseq_down ? "release" : "press",
               keyseq[(keyseq_n-1-keyseq_i)*8 +: 8], tb_cycle);
      if (keyseq_down) begin
        keyseq_i <= keyseq_i + 1;
        keyseq_next <= tb_cycle + KEY_GAP;
      end else keyseq_next <= tb_cycle + KEY_HOLD;
      keyseq_down <= ~keyseq_down;
    end
  end

  localparam integer MOUSE_HOLD = 2_000_000, MOUSE_GAP = 20_000_000;
  longint unsigned mouse_at = 0, mouse_next = 0;
  integer mouse_n = 1, mouse_i = 0;
  reg mouse_down = 1'b0;
  initial begin
    void'($value$plusargs("MOUSE_AT=%d", mouse_at));
    void'($value$plusargs("MOUSE_N=%d", mouse_n));
    mouse_next = mouse_at;
  end
  always @(posedge clk_sys) begin
    if (mouse_at != 0 && mouse_i < mouse_n && tb_cycle >= mouse_next) begin
      ps2_mouse <= {~ps2_mouse[24], mouse_down ? 8'd0 : 8'hF8, mouse_down ? 8'd0 : 8'd8,
                    5'b00001, 2'b00, ~mouse_down};
      $display("MOUSE %s cyc=%0d", mouse_down ? "release" : "press L", tb_cycle);
      if (mouse_down) begin mouse_i <= mouse_i + 1; mouse_next <= tb_cycle + MOUSE_GAP; end
      else mouse_next <= tb_cycle + MOUSE_HOLD;
      mouse_down <= ~mouse_down;
    end
  end

  reg [15:0] key_tick = 0;
  reg key_state = 0;
  always @(posedge clk_sys) begin
    if (cpu_cs == 16'h1D00) begin
      key_tick <= key_tick + 16'd1;
      if (key_tick[8:0] == 9'd0) begin
        key_state <= ~key_state;
        ps2_key <= {key_state, 1'b1, 1'b0, 8'h16};
      end
    end
  end

  longint unsigned cd_mount_at = 0, cd_remount_at = 0;
  reg cd_late = 1'b0;
  initial begin
    if ($value$plusargs("CD_MOUNT_AT=%d", cd_mount_at)) cd_late = 1'b1;
    void'($value$plusargs("CD_REMOUNT_AT=%d", cd_remount_at));
  end
  always @(posedge clk_sys) begin
    if (cd_late && img1_fd != 0 && (tb_cycle == cd_mount_at || (cd_remount_at != 0 && tb_cycle == cd_remount_at))) begin
      void'($fseek(img1_fd, 0, 2));
      img_size <= 64'($ftell(img1_fd));
      hdd1_size <= 64'($ftell(img1_fd));
      hdd1_mounted <= 1'b1;
      $display("CD_FILE mounted late at cyc=%0d (%0d bytes)", tb_cycle, $ftell(img1_fd));
    end else if (cd_late) hdd1_mounted <= 1'b0;
  end

`ifdef USERDISK_CD
  integer cdlog_fd = 0;
  initial begin : cdlog_open
    reg [1023:0] path;
    if ($value$plusargs("CDLOG_FILE=%s", path)) cdlog_fd = $fopen(path, "wb");
  end
  always @(posedge clk_sys) if (cdlog_fd != 0 && dbg_uart_we) begin
    $fwrite(cdlog_fd, "%c", dbg_uart_byte);
    $fflush(cdlog_fd);
  end
`endif

  // Framebuffer capture via public video ports.
  reg [23:0] fb [0:255999];
  integer fb_i;
  initial for (fb_i = 0; fb_i < 256000; fb_i = fb_i + 1) fb[fb_i] = 24'h000000;

  task automatic dump_screen(input [1023:0] path);
    integer fh, i;
    begin
      fh = $fopen(path, "wb");
      if (fh == 0) $display("FB: cannot open %0s", path);
      else begin
        $fwrite(fh, "P6\n640 400\n255\n");
        for (i = 0; i < 256000; i = i + 1)
          $fwrite(fh, "%c%c%c", fb[i][23:16], fb[i][15:8], fb[i][7:0]);
        $fclose(fh);
        $display("FB: wrote %0s", path);
      end
    end
  endtask

  integer cap_de = 0;
  reg     fb_last = 1'b0;
  initial fb_last = $test$plusargs("FB_LAST");
  integer cap_frame = 0;
  reg     vsync_d = 1'b0;
  longint unsigned fb_every = 0;
  initial void'($value$plusargs("FB_EVERY=%d", fb_every));
  always @(posedge clk_sys)
    if (fb_every != 0 && tb_cycle != 0 && (tb_cycle % fb_every) == 0) begin : fb_every_dump
      reg [1023:0] p;
      p = {1024{1'b0}};
      $sformat(p, "fb_%0d.ppm", tb_cycle);
      dump_screen(p);
    end
  always @(posedge clk_sys) begin
    vsync_d <= video_vsync;
    if (video_vsync && !vsync_d) cap_frame <= 0;
    else if (video_ce && video_blank_n) cap_frame <= cap_frame + 1;
    if (video_ce && video_blank_n) begin
      if (fb_last) begin
        if (cap_frame < 256000) fb[cap_frame] <= {video_r[7:0], video_g[7:0], video_b[7:0]};
      end else if (cap_de < 256000) fb[cap_de] <= {video_r[7:0], video_g[7:0], video_b[7:0]};
      cap_de <= cap_de + 1;
    end
  end

  integer nonblack = 0;
  always @(posedge clk_sys)
    if (video_ce && video_blank_n && (video_r || video_g || video_b))
      nonblack <= nonblack + 1;

  // ==== ARCHITECTURAL / CONTROL-FLOW MILESTONES (PUBLIC PORTS ONLY) ====
  reg saw_ipl = 1'b0;
  reg ipl_reported = 1'b0;
  reg rom_call_seen = 1'b0;
  reg rom_call_from_pack = 1'b0;
  reg [31:0] rom_call_pc = 32'd0;
  reg [63:0] rom_call_cycle = 64'd0;
  // BANK4@0xFC92E writes stage 0x05 (accept branch); BANK4@0xFC8DE prints repair message;
  // BANK4@0xFCB19 writes stage 0x0B (bit-3-clear branch); BANK4@0xFE1E7 halts on PIT TIMER ERROR;
  // BANK4@0xF800:4000 is the reset-vector target entered initially and re-entered after `out 0xF0`.
  reg record_accepted = 1'b0;
  reg record_repair_seen = 1'b0;
  reg stage_0b_reached = 1'b0;
  reg stage_0b_before_05 = 1'b0;
  reg pit_error_halted = 1'b0;
  reg left_reset_entry = 1'b0;
  reg reset_vector_reentry = 1'b0;

  always @(posedge clk_sys) begin
    if (cpu_cs == 16'h1FC0) saw_ipl <= 1'b1;
    if (saw_ipl && !ipl_reported) begin
      ipl_reported <= 1'b1;
      $display("IDE REGISTERED at IPL cyc=%0d: 0x5BA=%02x 0x55D=%02x 0x457=%02x",
               tb_cycle, ram_byte(32'h0000_05BA), ram_byte(32'h0000_055D),
               ram_byte(32'h0000_0457));
    end
    // Option ROM D800 execution + SDRAM fetch verification (pack offset 0x30000..0x31FFF vs guest RAM 0xD8000).
    if (!rom_call_seen && pc_now >= 32'h000D_8000 && pc_now <= 32'h000D_9FFF) begin
      rom_call_seen  <= 1'b1;
      rom_call_pc    <= pc_now;
      rom_call_cycle <= tb_cycle;
      $display("ROM CALL at pc=%08x cyc=%0d", pc_now, tb_cycle);
    end
    if (ext_mem0_valid && ext_mem0_ready && !ext_mem0_write &&
        ext_mem0_addr >= (sdram_pack_lo + 32'h0003_0000) &&
        ext_mem0_addr <  (sdram_pack_lo + 32'h0003_2000))
      rom_call_from_pack <= 1'b1;

    if (pc_now == 32'h000F_C92E || pc_now == 32'h000F_C931) record_accepted <= 1'b1;
    if (pc_now == 32'h000F_C8DE) record_repair_seen <= 1'b1;
    if (pc_now == 32'h000F_CB19) begin
      if (!record_accepted && !stage_0b_reached) stage_0b_before_05 <= 1'b1;
      stage_0b_reached <= 1'b1;
    end
    if (pc_now == 32'h000F_E1E7) pit_error_halted <= 1'b1;
    if (pc_now != 32'h000F_C000 && pc_now != 32'hFFFF_FFF0 && pc_idx > 16)
      left_reset_entry <= 1'b1;
    if (left_reset_entry && (cpu_cs == 16'hF800) && (cpu_eip == 32'h0000_4000))
      reset_vector_reentry <= 1'b1;
  end

  integer pc_seq_n = 48;
  initial if ($value$plusargs("PC_SEQ_N=%d", pc_seq_n) && pc_seq_n > PC_HIST) pc_seq_n = PC_HIST;
  task automatic dump_pc_tail;
    integer i, j, n, dup;
    reg [31:0] v;
    begin
      $display("PC SEQUENCE: the last %0d executed (oldest first)", pc_seq_n);
      for (i = pc_seq_n; i >= 1; i = i - 1)
        if (pc_idx >= i)
          $display("  %08x", pc_hist[(pc_idx - i) % PC_HIST]);
      $display("PC TAIL: distinct addresses in the last 128 samples");
      n = 0;
      for (i = 0; i < 128; i = i + 1) begin
        if (pc_idx < 128) break;
        v = pc_hist[(pc_idx - 128 + i) % PC_HIST];
        dup = 0;
        for (j = 0; j < i; j = j + 1)
          if (pc_hist[(pc_idx - 128 + j) % PC_HIST] == v) dup = 1;
        if (!dup) begin
          $write("  %08x", v);
          n = n + 1;
          if (n % 6 == 0) $write("\n");
        end
      end
      $write("\n");
    end
  endtask

  task automatic dump_timeout_state;
    integer w;
    begin
      $display("TIMEOUT CPU %04x:%08x pc=%08x cyc=%0d base=%08x pe=%b vm=%b",
               cpu_cs, cpu_eip, pc_now, tb_cycle, cpu_cs_base, cpu_pe, cpu_vm);
      $display("RASTER video_ce=%b blank_n=%b hs=%b vs=%b",
               video_ce, video_blank_n, video_hsync, video_vsync);
      $display("USERDISK: reached IPL = %0d", saw_ipl);
      $display("TIMEOUT RAM 04F8=%08x 04FC=%08x 0500=%08x",
               ram[24'h0004F8 >> 2], ram[24'h0004FC >> 2], ram[24'h000500 >> 2]);
      $write("MEM 1FC00: ");
      for (w = 0; w < 16; w = w + 1) $write("%08x ", ram[(24'h001FC00 >> 2) + w]);
      $write("\n");
    end
  endtask

  // ==== CHECKS ====
  initial begin
    $readmemh("pc98pack.mem", pack_words);
    $readmemh("userdisk.mem", disk_words);
    repeat (10) @(posedge clk_sys);
    @(negedge clk_sys);
    reset = 0;
    repeat (2) @(negedge clk_sys);
    ioctl_download = 1;

    for (integer i = 0; i < 16'h4000; i = i + 1)
      send_word(i * 2, pack_words[i]);
    for (integer i = 0; i < 16'hC000; i = i + 1)
      send_word(27'h0010000 + i * 2, pack_words[17'h08000 + i]);
    for (integer i = 0; i < 2048; i = i + 1)
      send_word(27'h0030000 + i * 2, pack_words[17'h18000 + i]);
    for (integer i = 0; i < 32'hC000; i = i + 1)
      send_word(27'h0031000 + i * 2, pack_words[17'h18800 + i]);
    for (integer i = 0; i < 32'h4000; i = i + 1)
      send_word(27'h0070000 + i * 2, pack_words[18'h38000 + i]);
    send_word(27'h00F_FFFE, 16'hFFFF);

`ifdef LATE_MOUNT
    ioctl_download = 0;
    begin : wait_for_pack
      integer pack_poll = 0;
      while (!debug_bios_loaded && pack_poll < 2_000_000) begin
        @(posedge clk_sys);
        pack_poll = pack_poll + 1;
      end
      if (!debug_bios_loaded)
        $fatal(1, "the ROM pack was never loaded (2M cycles)");
    end
    repeat (400_000) @(posedge clk_sys);
`endif
    @(negedge clk_sys);
    img_size = 64'(IMG_WORDS) * 64'd2;
    if (img_fd != 0) begin
      void'($fseek(img_fd, 0, 2));
      img_size = 64'($ftell(img_fd));
      $display("IMG_FILE size %0d bytes", img_size);
    end
    if (!$test$plusargs("NO_HDD")) begin
      img_mounted = 1'b1;
      @(negedge clk_sys);
      img_mounted = 1'b0;
    end
    if (fdd_fd != 0) begin
      repeat (2) @(negedge clk_sys);
      void'($fseek(fdd_fd, 0, 2));
      img_size = 64'($ftell(fdd_fd));
      $display("FDD_FILE size %0d bytes", img_size);
      begin : fdd_ro
        reg ro_save;
        ro_save = img_readonly;
        img_readonly = !$test$plusargs("FDD_RW");
        fdd_mounted = 1'b1;
        @(negedge clk_sys);
        fdd_mounted = 1'b0;
        img_readonly = ro_save;
      end
    end
    if (fdd2_fd != 0) begin
      repeat (2) @(negedge clk_sys);
      void'($fseek(fdd2_fd, 0, 2));
      fdd1_size = 64'($ftell(fdd2_fd));
      $display("FDD2_FILE size %0d bytes", fdd1_size);
      begin : fdd2_ro
        reg ro_save;
        ro_save = img_readonly;
        img_readonly = !$test$plusargs("FDD_RW");
        fdd1_mounted = 1'b1;
        @(negedge clk_sys);
        fdd1_mounted = 1'b0;
        img_readonly = ro_save;
      end
    end
    if (img2_fd != 0) begin
      repeat (2) @(negedge clk_sys);
      void'($fseek(img2_fd, 0, 2));
      hdd2_size = 64'($ftell(img2_fd));
      img_size = hdd2_size;
      $display("HDD2_FILE size %0d bytes", hdd2_size);
      hdd2_mounted = 1'b1;
      @(negedge clk_sys);
      hdd2_mounted = 1'b0;
    end
    if (img1_fd != 0 && !cd_late) begin
      repeat (2) @(negedge clk_sys);
      void'($fseek(img1_fd, 0, 2));
      img_size = 64'($ftell(img1_fd));
      hdd1_size = img_size;
      $display("CD_FILE size %0d bytes", hdd1_size);
      hdd1_mounted = 1'b1;
      @(negedge clk_sys);
      hdd1_mounted = 1'b0;
    end

`ifndef LATE_MOUNT
    ioctl_download = 0;
    begin : wait_for_pack
      integer pack_poll = 0;
      while (!debug_bios_loaded && pack_poll < 2_000_000) begin
        @(posedge clk_sys);
        pack_poll = pack_poll + 1;
      end
      if (!debug_bios_loaded)
        $fatal(1, "the ROM pack was never loaded (2M cycles)");
    end
`endif

    begin : run_budget
      int unsigned budget = 100_000_000;
      void'($value$plusargs("CYCLES=%d", budget));
      if ($value$plusargs("STOP_AT_PC=%h", stop_pc)) stop_at_pc_valid = 1'b1;
      void'($value$plusargs("STOP_AT_PC_HITS=%d", stop_pc_hits));
      if ($value$plusargs("STOP_AT_CYCLE=%d", stop_cycle)) stop_at_cycle_valid = 1'b1;
      void'($value$plusargs("STOP_ON_STALL=%d", stop_on_stall));
      past_ipl = $test$plusargs("PAST_IPL");
      while (tb_cycle < budget && !stop_now && (!saw_ipl || past_ipl) && !stalled) @(posedge clk_sys);
      if (saw_ipl)
        $display("MEASURE reached the IPL at cyc=%0d (stopped early on success)", tb_cycle);
      if (stalled)
        $display("MEASURE stopped on a stall: pc=%08x unchanged for %0d cycles (cyc=%0d)",
                 pc_now, pc_same_cycles, tb_cycle);
      if (stop_now || stalled)
        $display("MEASURE stopped early, verdict skipped (this was a measurement run)");
      dump_pc_tail;
      begin : fb_dump
        reg [1023:0] fb_path;
        if (!$value$plusargs("FB_PATH=%s", fb_path)) fb_path = "/tmp/pc9821_userdisk.ppm";
        dump_screen(fb_path);
      end
    end
    dump_timeout_state();
    begin : ovl_dump
      reg [1023:0] ovl_path;
      integer ovl_fd;
      longint k;
      if ($value$plusargs("IMG_OVL_OUT=%s", ovl_path)) begin
        ovl_fd = $fopen(ovl_path, "w");
        if (ovl_fd != 0) begin
          if (img_ovl.first(k)) do $fwrite(ovl_fd, "%0h %04h\n", k, img_ovl[k]);
                                while (img_ovl.next(k));
          $fclose(ovl_fd);
          $display("IMG_OVL_OUT wrote %0d overlay words", img_ovl.num());
        end
      end
    end
    $display("USERDISK FINAL CS:EIP=%04x:%08x base=%08x pe=%0d", cpu_cs, cpu_eip, cpu_cs_base, cpu_pe);
    $display("GDC CLOCK work area 0000:054D = %02x (bit 5=%0d bit 2=%0d OSD 5 MHz=%0d)",
             ram_byte(32'h0000_054D), ram_byte(32'h0000_054D)[5], ram_byte(32'h0000_054D)[2], gdc_5mhz);
    if (wa54d_last[5] !== gdc_5mhz)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (work-area 0x54D bit 5 = %0d, want %0d)", wa54d_last[5], gdc_5mhz);
    if (wa54d_last[2] !== gdc_5mhz)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (work-area 0x54D bit 2 = %0d, want %0d)", wa54d_last[2], gdc_5mhz);
    $display("PACKWATCH pack_lo=%08x pack_writes=%0d above_ram_writes=%0d sdram_top=%08x",
             sdram_pack_lo, pack_writes, above_ram_writes, sdram_top);

    if (stop_now || stalled || past_ipl) begin
      $display("TB_PC9821_USERDISK: MEASURED (stopped early: %0s, pc=%08x held %0d cycles)",
               stalled ? "stall" : (past_ipl && saw_ipl ? "past IPL" : "by request"),
               pc_now, pc_same_cycles);
      $finish;
    end else begin
      // ==== VERDICT ====
      if (rom_call_seen && !rom_call_from_pack)
        $fatal(1, "TB_PC9821_USERDISK: FAIL (executed in segment D800 at %08x without fetching option ROM from pack)",
               rom_call_pc);
      if (record_repair_seen)
        $fatal(1, "TB_PC9821_USERDISK: FAIL (ITF entered configuration-record repair message at 0xFC8DE)");
      if (!record_accepted)
        $fatal(1, "TB_PC9821_USERDISK: FAIL (ITF never reached the accept-only stage 0x05 path at 0xFC92E)");
      if (!stage_0b_reached)
        $fatal(1, "TB_PC9821_USERDISK: FAIL (ITF never reached stage 0x0B at 0xFCB19)");
      if (stage_0b_before_05)
        $fatal(1, "TB_PC9821_USERDISK: FAIL (stage 0x0B appeared before stage 0x05)");
      if (pit_error_halted)
        $fatal(1, "TB_PC9821_USERDISK: FAIL (ITF PIT self-test halted with TIMER ERROR at 0xFE1E7)");
      if (!reset_vector_reentry)
        $fatal(1, "TB_PC9821_USERDISK: FAIL (reset vector did not re-enter F800:4000 after out 0xF0)");
      if (saw_ipl) begin
        $display("VIDEO nonblack_pixels=%0d of %0d active", nonblack, cap_de);
        for (integer k = 0; k < 256; k = k + 1) begin : ipl_data
          reg [31:0] want32;
          reg [31:0] got32;
          want32 = {disk_words[k*2 + 1], disk_words[k*2]};
          got32  = ram[(24'h001FC00 >> 2) + k];
          if (got32 !== want32)
            $fatal(1, "TB_PC9821_USERDISK: FAIL (IPL data at 0x%05x: image %08x, memory %08x)",
                   24'h001FC00 + k*4, want32, got32);
        end
        $display("TB_PC9821_USERDISK: PASS");
        $display("  (the two IPL sectors match the image byte for byte)");
        $finish;
      end else begin
        $fatal(1, "TB_PC9821_USERDISK: FAIL (guest never reached 1FC0:0000; longest same-PC run %0d cycles)",
               pc_same_max);
      end
    end
  end

  initial begin
    repeat (250_000_000) @(posedge clk_sys);
    $fatal(1, "TB_PC9821_USERDISK: watchdog expired");
  end

endmodule
