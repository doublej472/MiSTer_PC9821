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
  wire [7:0]  ext_mem2_burstcount;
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
  // The EMS window must be modelled even without +SDRAM_FULL: the ITF's 64 KiB fill/verify (BANK4@0xF82C7) fails as EMS ERROR otherwise.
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
      case (ram_size)
        3'd0: base = 32'h0010_0000;
        3'd1: base = 32'h0020_0000;
        3'd2: base = 32'h0040_0000;
        3'd3: base = 32'h0080_0000;
        3'd4: base = 32'h0100_0000;
        3'd5: base = 32'h0200_0000;
        3'd6: base = 32'h0400_0000;
        default: base = 32'h0600_0000;
      endcase
      base = base + 32'h0010_0000 + 32'h0006_0000;
      ram_size_extent = (base > RAM_TOP_MAX) ? RAM_TOP_MAX : base;
    end
  endfunction
  initial begin
    void'($value$plusargs("SDRAM_LATENCY=%d", sdram_latency));
    void'($value$plusargs("SDRAM_FULL=%d", sdram_full));
      if ($test$plusargs("CARD_BACKEND")) card_backend = 1;
  end
  reg sdram_cfg_done = 1'b0;
  always @(posedge clk_sys) begin
    if (!sdram_cfg_done) begin
      sdram_cfg_done <= 1'b1;
      sdram_pack_lo  <= ram_size_base();
      sdram_top <= (sdram_full != 0) ? ram_size_extent() : ram_size_model_top();
    end
  end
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
  reg [31:0] sdram_pack_lo = 32'h0200_0000;
  integer    pack_writes = 0;
  integer    above_ram_writes = 0;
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
  // A read is answered one beat per word, burstcount beats, as src/memory/sdram.v:7 (`Read latency is T_RCD + CAS + 2*burst_cnt - 1`) and src/memory/sdram.v:1193 `IDLE: if (~nce) begin` do.
  reg [7:0]  rd_left = 8'd0;
  reg [31:0] rd_addr = 32'd0;
  assign ext_mem0_ready = ext_mem0_ready_r && (rd_left == 8'd0);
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
  reg card_backend = 0;

  wire [7:0] debug_post_code;
  wire debug_post_write, debug_bios_loaded;
  wire [15:0] cpu_cs;
  wire cpu_pe;
  wire [31:0] cpu_eip, cpu_cs_base;
  reg [2:0] ram_size = 3'd5;
  integer   ram_size_arg = 5;
  initial begin
    void'($value$plusargs("RAM_SIZE=%d", ram_size_arg));
    ram_size = ram_size_arg[2:0];
  end
  reg [3:0] bios_set = 4'd0;
  reg kbd_mon = 1'b0;
  initial kbd_mon = $test$plusargs("KBD_MON");
  always @(posedge clk_sys)
    if (kbd_mon && dut.kbd_cs && (dut.device_io_wr || (dut.device_io_rd &&
        (!dut.device_io_addr[1] || dut.kbd_io_dout[1]))))
      $display("KBDMON %s %s %02x cyc=%0d", dut.device_io_wr ? "WR" : "RD",
               dut.device_io_addr[1] ? "43" : "41",
               dut.device_io_wr ? dut.device_io_din : dut.kbd_io_dout, tb_cycle);
  always @(posedge clk_sys)
    if (kbd_mon && dut.u_cg.cg_we &&
        (dut.u_cg.cg_wr_addr[12:5] == 8'h80 || dut.u_cg.cg_wr_addr[12:5] == 8'hE1))
      $display("KEYCELL WR st=%04x d=%02x cyc=%0d", dut.u_cg.cg_wr_addr,
               dut.u_cg.cg_wr_data, tb_cycle);
  initial if ($test$plusargs("BIOS_MODEL_XE")) bios_set = 4'd1;
  // GDC clock strap: BIOS.ROM@0xFD93C copies port 0x31 bit 7 to 0x54D bit 5, BIOS.ROM@0xF65AF-0xF65DF derives bit 2;
  // TH01 builds its SCROLL im bit from it (rec98 th01/hardware/scrollup.cpp:22-27), TH03 refuses to run on it (th03/op_01.cpp:836-847).
  reg gdc_5mhz = 1'b0;
  initial if ($test$plusargs("GDC_CLOCK_5MHZ")) gdc_5mhz = 1'b1;
  // +FDD_MODE: the 0xA3FF2 memory-switch nibble the BIOS boot helper reads (BANK7@0x5991).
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
  reg [7:0] wa54d_last = 8'h00;
  reg       wa54d_b5_seen = 1'b0, wa54d_b2_seen = 1'b0;
  reg [15:0] wa54d_div = 16'd0;
  always @(posedge clk_sys) begin
    wa54d_div <= wa54d_div + 1;
    if (wa54d_div == 0) begin
      wa54d_last   <= ram_byte(24'h00054D);
      if (ram_byte(24'h00054D)[5]) wa54d_b5_seen <= 1'b1;
      if (ram_byte(24'h00054D)[2]) wa54d_b2_seen <= 1'b1;
    end
  end
  wire [7:0] video_r, video_g, video_b;
  wire video_ce, video_blank_n, video_hsync, video_vsync;

  reg        guest_reset = 1'b0;
  reg        rr_armed = 1'b0, did_reset = 1'b0;
  reg [31:0] rr_count = 32'd0;
  reg [7:0]  chk_read [0:7];
  reg [7:0]  pass1_read [0:3];
  reg [2:0]  chk_n = 3'd0;
  wire cg_capture = !reset && !guest_reset && dut.memory.u_window.route_cg &&
                    (dut.memory.u_window.state == dut.memory.u_window.S_READ_CAPTURE);
  wire cg_bus_read = cg_capture && (dut.memory.u_window.line_request ||
                    dut.memory.u_window.write_be[dut.memory.u_window.byte_index[1:0]]);
  wire [13:0] cg_bus_offset = dut.memory.u_window.indexed_addr;
  wire [12:0] cg_bus_store = dut.u_cg.cg_rd_addr;
  wire [7:0] cg_bus_byte = $test$plusargs("CG_TRACE_OLD_SOURCE")
                        ? dut.u_cg.u_cg_ram.ram[cg_bus_store]
                        : dut.memory.u_window.read_lane;
  wire io_read_capture = !dut.iobus.request_write &&
      (((dut.iobus.state == dut.iobus.S_BYTE) &&
        !(dut.iobus.device_port && dut.iobus.device_rd_wait && !dut.iobus.flush_required)) ||
       ((dut.iobus.state == dut.iobus.S_DEVWAIT) && !dut.iobus.device_rd_hold));
  wire io_a9_read = !reset && !guest_reset && io_read_capture &&
                   (dut.iobus.port_addr == 16'h00A9);
  wire cfg_bus_read = (cg_bus_read && cg_bus_offset[0]) || io_a9_read;
  wire [12:0] cfg_bus_store = io_a9_read ? dut.u_cg.cg_ram_addr : cg_bus_store;
  wire [7:0] cfg_bus_byte = io_a9_read ? dut.iobus.lane_rdata : cg_bus_byte;
  reg [111:0] cg_record_observed = 112'd0;
  reg [13:0] cg_record_seen = 14'd0;
  reg [15:0] cg_config_observed = 16'd0;
  reg [1:0] cg_config_seen = 2'd0;
  reg [191:0] sdip_observed = 192'd0;
  reg [23:0] sdip_seen = 24'd0;
  reg [7:0] port31_observed = 8'd0;
  reg port31_seen = 1'b0;
  always @(posedge clk_sys) begin
    if (reset || guest_reset || dut.cpu_reset_req) begin
      sdip_seen <= 24'd0;
      port31_seen <= 1'b0;
    end else if (io_read_capture) begin
      if (dut.iobus.sdip_data_port) begin
        sdip_observed[32'(dut.iobus.sdip_bank_index)*8 +: 8] <= dut.iobus.lane_rdata;
        sdip_seen[dut.iobus.sdip_bank_index] <= 1'b1;
      end
      if (dut.iobus.port_addr == 16'h0031) begin
        port31_observed <= dut.iobus.lane_rdata;
        port31_seen <= 1'b1;
      end
    end
  end
  reg [127:0] cg_trace_assembled = 128'd0;
  reg [15:0] cg_trace_lanes = 16'd0;
  reg cg_trace_active = 1'b0;
  always @(posedge clk_sys) begin
    if (reset || guest_reset || dut.cpu_reset_req) begin
      cg_record_seen <= 14'd0;
      cg_config_seen <= 2'd0;
    end else if (cfg_bus_read) begin
      if (io_a9_read && cg_bus_read)
        $fatal(1, "CG TRACE: overlapping I/O and window response owners");
      if (cfg_bus_store >= 13'h810 && cfg_bus_store < 13'h81E) begin
        cg_record_observed[(32'(cfg_bus_store) - 32'h810)*8 +: 8] <= cfg_bus_byte;
        cg_record_seen[cfg_bus_store - 13'h810] <= 1'b1;
      end
      if (cfg_bus_store == 13'h400 || cfg_bus_store == 13'h401) begin
        cg_config_observed[{cfg_bus_store[0], 3'b000} +: 8] <= cfg_bus_byte;
        cg_config_seen[cfg_bus_store[0]] <= 1'b1;
      end
    end
    if (reset || guest_reset) begin
      cg_trace_active <= 1'b0;
      cg_trace_assembled <= 128'd0;
      cg_trace_lanes <= 16'd0;
    end else begin
      if (dut.memory.u_window.state == dut.memory.u_window.S_IDLE &&
          dut.memory.u_window.cpu_valid && dut.memory.u_window.route_cg &&
          !dut.memory.u_window.cpu_write) begin
        cg_trace_active <= 1'b1;
        cg_trace_assembled <= 128'd0;
        cg_trace_lanes <= 16'd0;
      end
      if (cg_capture) begin
        cg_trace_assembled[32'(dut.memory.u_window.byte_index)*8 +: 8] <= cg_bus_byte;
        cg_trace_lanes[dut.memory.u_window.byte_index] <= 1'b1;
      end
      if (cg_trace_active && dut.memory.win_cpu_resp_valid) begin
        if (cg_trace_lanes[3:0] != 4'hF ||
            cg_trace_assembled[31:0] !== dut.memory.win_cpu_dout)
          $fatal(1, "CG TRACE: sampled bytes differ from CPU word response (sample=%08x bus=%08x)",
                 cg_trace_assembled[31:0], dut.memory.win_cpu_dout);
        cg_trace_active <= 1'b0;
      end else if (cg_trace_active && dut.memory.win_cpu_line_word_valid) begin
        if (cg_trace_lanes != 16'hFFFF ||
            cg_trace_assembled !== dut.memory.win_cpu_line_word)
          $fatal(1, "CG TRACE: sampled bytes differ from CPU line response");
        cg_trace_active <= 1'b0;
      end
    end
  end
  wire repair_marker_write = dut.u_cg.cg_wr_win &&
                             dut.u_cg.cg_wr_addr == 13'h818 &&
                             dut.u_cg.cg_wr_data == 8'hAA;

  always @(posedge clk_sys) begin
    if (cg_bus_read && cg_bus_offset[0] &&
        pc_now >= 32'h000F_C670 && pc_now <= 32'h000F_C6B6 && chk_n < 3'd7) begin
      chk_read[chk_n] <= cg_bus_byte;
      chk_n <= chk_n + 3'd1;
    end
    if ($test$plusargs("RESET_AFTER_REPAIR") && !did_reset) begin
      if (repair_marker_write) rr_armed <= 1'b1;
      if (rr_armed) begin
        rr_count <= rr_count + 32'd1;
        if (rr_count == 32'd2000) guest_reset <= 1'b1;
        if (rr_count == 32'd2032) begin
          guest_reset <= 1'b0;
          did_reset <= 1'b1;
          pass1_read[0] <= chk_read[0];
          pass1_read[1] <= chk_read[1];
          pass1_read[2] <= chk_read[2];
          pass1_read[3] <= chk_read[3];
          chk_n <= 3'd0;
        end
      end
    end
  end

  longint unsigned mr_every = 0, mr_next = 0;
  integer mr_left = 3, mr_hold = 2000, mr_cnt = 0, mr_boot = 0;
  reg mr_reset = 1'b0;
  reg sysdip_log = 1'b0;
  integer sysdip_n = 0;
  initial begin
    if ($value$plusargs("RESET_EVERY=%d", mr_every)) mr_next = mr_every;
    void'($value$plusargs("RESETS=%d", mr_left));
    void'($value$plusargs("RESET_HOLD=%d", mr_hold));
    sysdip_log = $test$plusargs("SYSDIP_LOG");
  end
  always @(posedge clk_sys) begin
    if (mr_every != 0 && mr_left != 0 && !mr_reset && tb_cycle >= mr_next) begin
      mr_reset <= 1'b1;
      mr_cnt = 0;
      mr_boot = mr_boot + 1;
      $display("MRESET %0d assert cyc=%0d", mr_boot, tb_cycle);
      dump_tram_text;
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
  reg sysdip_land_q = 1'b0;
  always @(posedge clk_sys) begin
    sysdip_land_q <= dut.iobus.state == dut.iobus.S_BYTE;
    if (sysdip_log && sysdip_land_q && sysdip_n < 3000 &&
        (dut.dbg_last_io_addr == 16'h0031 || dut.dbg_last_io_addr == 16'h8F1F ||
         (dut.dbg_last_io_addr[7:0] == 8'h1E && dut.dbg_last_io_addr[15:12] == 4'h8 &&
          dut.dbg_last_io_addr[11:8] >= 4'h4))) begin
      $display("SYSDIP boot=%0d %s %04x %s=%02x at %04x:%08x cyc=%0d p31_lat=%02x msw_a=%0d", mr_boot,
               dut.dbg_last_io_wr ? "OUT" : "IN ", dut.dbg_last_io_addr,
               dut.dbg_last_io_wr ? "d" : "q", dut.dbg_last_io_data, cpu_cs, cpu_eip, tb_cycle,
               dut.iobus.p31_lat, dut.iobus.sdip_msw_a);
      sysdip_n = sysdip_n + 1;
    end
  end

  reg vidlog = 1'b0;
  initial vidlog = $test$plusargs("VIDLOG");
  reg vl_land_q = 1'b0;
  reg vl_vs_q = 1'b0, vl_de_q = 1'b0, vl_hs_q = 1'b0, vl_c31_q = 1'b0, vl_mr_q = 1'b0, vl_cr_q = 1'b0;
  integer vl_hcnt = 0, vl_vcnt = 0, vl_lines = 0, vl_fr = 0;
  integer vl_p_hcnt = -1, vl_p_vcnt = -1, vl_p_lines = -1;
  longint unsigned vl_fstart = 0, vl_p_len = 0;
  integer vl_resto = 0, vl_nres = 0;
  reg vl_tall = 1'b0;
  reg vl_calch = 1'b0;
  always @(posedge clk_sys) if (vidlog) begin
    vl_land_q <= (dut.iobus.state == dut.iobus.S_BYTE &&
                  !(dut.iobus.device_port && !dut.iobus.request_write && dut.iobus.device_rd_wait)) ||
                 dut.iobus.state == dut.iobus.S_DEVWAIT;
    if (vl_land_q && dut.dbg_last_io_wr &&
        (dut.dbg_last_io_addr == 16'h0060 || dut.dbg_last_io_addr == 16'h0062 ||
         dut.dbg_last_io_addr == 16'h00A0 || dut.dbg_last_io_addr == 16'h00A2 ||
         dut.dbg_last_io_addr == 16'h0068 || dut.dbg_last_io_addr == 16'h006A ||
         dut.dbg_last_io_addr == 16'h09A8))
      $display("VIO cyc=%0d boot=%0d OUT %04x %02x at %04x:%08x", tb_cycle, mr_boot,
               dut.dbg_last_io_addr, dut.dbg_last_io_data, cpu_cs, cpu_eip);
    vl_c31_q <= dut.crt31k;
    if (dut.crt31k != vl_c31_q) $display("V31 cyc=%0d %0d", tb_cycle, dut.crt31k);
    vl_mr_q <= mr_reset;
    if (mr_reset != vl_mr_q) $display("VRST cyc=%0d machine reset %0d", tb_cycle, mr_reset);
    vl_cr_q <= dut.cpu_reset_req;
    if (dut.cpu_reset_req && !vl_cr_q) $display("VRST cyc=%0d cpu_reset_req", tb_cycle);
    if (video_ce) begin
      vl_vs_q <= !video_vsync;
      vl_de_q <= video_blank_n;
      vl_hs_q <= !video_hsync;
      if (video_vsync && !vl_de_q && video_blank_n) vl_vcnt = vl_vcnt + 1;
      if (vl_calch && video_blank_n) vl_hcnt = vl_hcnt + 1;
      if (vl_de_q && !video_blank_n) vl_calch = 1'b0;
      if (vl_hs_q && video_hsync) vl_lines = vl_lines + 1;
      if (vl_vs_q && video_vsync) begin
        vl_fr = vl_fr + 1;
        if (vl_hcnt != 0 && vl_vcnt != 0) begin
          if (vl_resto != 0) vl_resto = vl_resto + 1;
          if (vl_hcnt != vl_p_hcnt || vl_vcnt != vl_p_vcnt) vl_resto = 1;
          if (vl_resto == 15) begin
            vl_nres = vl_nres + 1;
            $display("VNRES cyc=%0d nres=%0d %0dx%0d", tb_cycle, vl_nres, vl_hcnt, vl_vcnt);
            vl_resto = 0;
          end
        end
        if (vl_hcnt != vl_p_hcnt || vl_vcnt != vl_p_vcnt || vl_lines != vl_p_lines ||
            (tb_cycle - vl_fstart) > vl_p_len + 4 || (tb_cycle - vl_fstart) + 4 < vl_p_len)
          $display("VFR cyc=%0d fr=%0d de_px=%0d de_lines=%0d lines=%0d len=%0d c31=%0d", tb_cycle, vl_fr,
                   vl_hcnt, vl_vcnt, vl_lines, tb_cycle - vl_fstart, dut.crt31k);
        if ((vl_vcnt >= 480) != vl_tall && vl_vcnt != 0) begin
          vl_tall = (vl_vcnt >= 480);
          $display("VASP cyc=%0d tall=%0d", tb_cycle, vl_tall);
        end
        vl_p_hcnt = vl_hcnt; vl_p_vcnt = vl_vcnt; vl_p_lines = vl_lines;
        vl_p_len = tb_cycle - vl_fstart; vl_fstart = tb_cycle;
        vl_hcnt = 0; vl_vcnt = 0; vl_lines = 0; vl_calch = 1'b1;
      end
    end
  end

  reg [15:0] pack_words [0:19'h653ff];
  reg [15:0] disk_words [0:IMG_WORDS-1];
  reg [31:0] ram [0:8912895];
  integer idx, lane;

  wire [31:0] ext_mem1_addr, ext_mem1_din;
  wire [3:0]  ext_mem1_be;
  wire [7:0]  ext_mem1_burstcount;
  wire        ext_mem1_valid, ext_mem1_write;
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
    end else if (ext_mem1_valid && !ext_mem1_write) begin
      f1_addr <= ext_mem1_addr;
      f1_left <= (ext_mem1_burstcount == 8'd0) ? 8'd1 : ext_mem1_burstcount;
    end
  end

  // io_timing_xe10 tables: access times from docs/probes/XE10T-XE10.TXT /IO; a 0x005F write holds the next I/O access 1744 ns (that capture's write period).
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

  pc9821_system #(
      .SYS_FREQ(TB_FREQ), .DCACHE_SET_BITS(TB_CBITS), .ICACHE_SET_BITS(TB_CBITS),
      .ENABLE_X87(1'b0),
      .CDROM_EN(TB_CDROM), .CDROM_AUDIO_EN(TB_CDROM), .CDROM_LOG_EN(TB_CDROM),
      .SDRAM_PHASE_DYN(TB_SDPH)
  // ==== DUT ====
  ) dut (
      .clk_sys(clk_sys),
      .io_timing_xe10(TB_IO_XE10),
      .reset(reset | guest_reset | mr_reset), .hps_apply_reset(hps_apply_reset),
      .rtc(rtc), .rtc_upd(1'b0),
      .ext_mem_busy(1'b0),
      .ext_mem0_addr(ext_mem0_addr), .ext_mem0_din(ext_mem0_din),
      .ext_mem0_dout(ext_mem0_dout),
      .ext_mem0_resp_valid(ext_mem0_resp_valid),
      .ext_mem0_be(ext_mem0_be), .ext_mem0_burstcount(ext_mem0_burstcount),
      .ext_mem0_ready(ext_mem0_ready),
      .ext_mem0_valid(ext_mem0_valid), .ext_mem0_write(ext_mem0_write),
      .ext_mem1_addr(ext_mem1_addr), .ext_mem1_din(ext_mem1_din), .ext_mem1_dout(ext_mem1_dout),
      .ext_mem1_resp_valid(ext_mem1_resp_valid), .ext_mem1_be(ext_mem1_be),
      .ext_mem1_burstcount(ext_mem1_burstcount), .ext_mem1_ready(ext_mem1_ready),
      .ext_mem1_valid(ext_mem1_valid), .ext_mem1_write(ext_mem1_write),
      .ext_mem2_addr(ext_mem2_addr), .ext_mem2_din(ext_mem2_din), .ext_mem2_dout(ext_mem2_dout),
      .ext_mem2_resp_valid(ext_mem2_resp_valid), .ext_mem2_be(ext_mem2_be),
      .ext_mem2_burstcount(ext_mem2_burstcount), .ext_mem2_ready(1'b1),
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
      .bios_set(bios_set),
      .ide_bank1_hdd(ide_bank1_hdd_osd || !TB_CDROM),
      .gdc_clock_5m(gdc_5mhz), 
      .cfg_fdd_mode(fdd_mode),
      .text_lines_20(text20_osd), .msw_keep(msw_keep_osd),
      .floppy_mode(floppy_mode_osd),
      .dbg_uart_accept(1'b1), .sdph_step_req(sdph_req), .sdph_step_up(sdph_up),
      .sdph_step_ack(sdph_ack), .sdph_fault(sdph_fault),
      .trace_trig(),
      .debug_post_code(debug_post_code), .debug_post_write(debug_post_write),
      .debug_bios_loaded(debug_bios_loaded), .cpu_cs(cpu_cs),
      .cpu_pe(cpu_pe), .cpu_eip(cpu_eip), .cpu_cs_base(cpu_cs_base),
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
        ext_mem0_dout <= (ext_mem0_addr < sdram_top) ? ram[idx] :
                                                        32'hFFFF_FFFF;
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

  wire [31:0] pc_now = cpu_cs_base + cpu_eip;
  longint fdcirq_after = 0; integer fdcirq_cnt = 0;
  reg fdcirq_q = 1'b0; reg [3:0] fdcpend_q = 4'd0;
  initial void'($value$plusargs("FDCIRQ_AFTER=%d", fdcirq_after));
  always @(posedge clk_sys) begin
    fdcirq_q <= dut.iobus.fdc.irq; fdcpend_q <= dut.iobus.fdc.pend;
    if (fdcirq_after != 0 && tb_cycle >= fdcirq_after && fdcirq_cnt < 400 &&
        (dut.iobus.fdc.irq != fdcirq_q || dut.iobus.fdc.pend != fdcpend_q)) begin
      fdcirq_cnt <= fdcirq_cnt + 1;
      $display("FDCIRQ irq=%0d pend=%b st=%0d res_irq=%0d armed=%b%b ins_dly=%0d/%0d pc=%08x cyc=%0d",
               dut.iobus.fdc.irq, dut.iobus.fdc.pend, dut.iobus.fdc.st, dut.iobus.fdc.res_irq,
               dut.iobus.fdc.armed[1], dut.iobus.fdc.armed[0], dut.iobus.fdc.ins_dly[0],
               dut.iobus.fdc.ins_dly[1], pc_now, tb_cycle);
    end
  end
  integer fdc_trace_n = 0, fdc_trace_cnt = 0;
  reg fdd_err_q = 1'b0;
  initial if ($test$plusargs("FDC_TRACE")) begin
    fdc_trace_n = 4000;
    void'($value$plusargs("FDC_TRACE=%d", fdc_trace_n));
  end
  always @(posedge clk_sys) if (fdc_trace_cnt < fdc_trace_n) begin
    if (dut.iobus.fdc.cs && dut.iobus.fdc.addr == 3'd1 && (dut.iobus.fdc.wr || dut.iobus.fdc.rd)) begin
      $display("FDC %s %02x st=%0d x_st=%0d treg0=%02x pc=%08x cyc=%0d", dut.iobus.fdc.wr ? "W" : "R",
               dut.iobus.fdc.wr ? dut.iobus.fdc.din : dut.iobus.fdc.dout,
               dut.iobus.fdc.st, dut.iobus.fdc.x_st, dut.iobus.fdc.treg[0], pc_now, tb_cycle);
      fdc_trace_cnt = fdc_trace_cnt + 1;
    end
    if (dut.iobus.fdc.media_req) begin
      $display("FDC MEDIA req u=%0d c=%02x h=%02x r=%02x n=%02x hdr=%0d wr=%0d cyc=%0d",
               dut.iobus.fdc.media_unit, dut.iobus.fdc.media_c, dut.iobus.fdc.media_h,
               dut.iobus.fdc.media_r, dut.iobus.fdc.media_n, dut.iobus.fdc.media_req_hdr,
               dut.iobus.fdc.media_wr, tb_cycle);
      fdc_trace_cnt = fdc_trace_cnt + 1;
    end
    if (dut.fdd_err && !fdd_err_q) begin
      $display("FDC MEDIA err cyc=%0d", tb_cycle);
      fdc_trace_cnt = fdc_trace_cnt + 1;
    end
  end
  always @(posedge clk_sys) fdd_err_q <= dut.fdd_err;
  reg [2:0] fdc_st_q = 3'd0;
  always @(posedge clk_sys) begin
    fdc_st_q <= dut.iobus.fdc.st;
    if (fdc_trace_cnt < fdc_trace_n && dut.iobus.fdc.st != fdc_st_q)
      $display("FDC ST %0d->%0d res0=%02x res1=%02x x_st=%0d cyc=%0d", fdc_st_q, dut.iobus.fdc.st,
               dut.iobus.fdc.res0, dut.iobus.fdc.res1, dut.iobus.fdc.x_st, tb_cycle);
  end
  reg [15:0] previous_cs = 16'hffff;
  always @(posedge clk_sys) begin
    if (dut.z_valid && ({dut.z_addr, 2'b00} == 32'h00000481))
      $display("PROBE481 pc=%08x wr=%0d data=%08x be=%b cyc=%0d", pc_now, dut.z_write, dut.z_dout, dut.z_be, tb_cycle);
  end
  reg        hps_inflight   = 1'b0;
  reg        hps_acked      = 1'b0;
  reg [63:0] hps_t_rd       = 64'd0;
  reg [63:0] hps_t_ack      = 64'd0;
  integer    hps_req_n      = 0;
  integer    hps_rd2ack_sum = 0, hps_rd2ack_max = 0;
  integer    hps_ack2done_sum = 0, hps_ack2done_max = 0;
  integer    hps_total_sum  = 0, hps_total_max = 0;
  integer lba_log = 0;
  integer cs_log = 0;
  always @(posedge clk_sys) begin
    if (!hps_inflight && img_rd) begin
      hps_inflight <= 1'b1;
      hps_acked    <= 1'b0;
      hps_t_rd      = tb_cycle;
    end else if (hps_inflight) begin
      if (!hps_acked && img_ack) begin
        hps_acked  <= 1'b1;
        hps_t_ack   = tb_cycle;
        hps_rd2ack_sum = hps_rd2ack_sum + (tb_cycle - hps_t_rd);
        if ((tb_cycle - hps_t_rd) > hps_rd2ack_max) hps_rd2ack_max = tb_cycle - hps_t_rd;
      end
      if (dut.block_share.a_req_done) begin
        hps_inflight <= 1'b0;
        hps_req_n     = hps_req_n + 1;
        hps_total_sum = hps_total_sum + (tb_cycle - hps_t_rd);
        if ((tb_cycle - hps_t_rd) > hps_total_max) hps_total_max = tb_cycle - hps_t_rd;
        if (hps_acked) begin
          hps_ack2done_sum = hps_ack2done_sum + (tb_cycle - hps_t_ack);
          if ((tb_cycle - hps_t_ack) > hps_ack2done_max) hps_ack2done_max = tb_cycle - hps_t_ack;
        end
      end
    end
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
    if (dut.triple_fault_reset)
      $display("TRIPLE FAULT CS:EIP=%04x:%08x", cpu_cs, cpu_eip);
  end

  reg [7:0] ata_cnt_seen = 8'hFF;
  integer   ata_evt_n = 0;
  always @(posedge clk_sys) begin
    if (dut.ata.dbg_cmd_cnt !== ata_cnt_seen && ata_evt_n < 4000) begin
      ata_cnt_seen <= dut.ata.dbg_cmd_cnt;
      ata_evt_n = ata_evt_n + 1;
      $display("ATA CMD n=%0d last=%02x abort=%0d pc=%08x cyc=%0d cnt=%02x num=%02x cyl=%02x/%02x dh=%02x chs=%b%b idp_hmax=%02x idp_sec=%02x cap=%0d",
               dut.ata.dbg_cmd_cnt, dut.ata.dbg_last_cmd, dut.ata.dbg_abort_cnt,
               pc_now, tb_cycle, dut.ata.sector_count, dut.ata.sector_number,
               dut.ata.cylinder_high, dut.ata.cylinder_low, dut.ata.drive_head,
               dut.ata.chs_sec_ok, dut.ata.chs_head_ok, dut.ata.idp_head_max,
               dut.ata.idp_sectors, dut.ata.capacity);
    end
  end

  localparam integer PC_HIST = 4096;
  reg [31:0] pc_hist [0:PC_HIST-1];
  integer pc_idx = 0;
  reg [31:0] pc_last = 32'hFFFF_FFFF;

  reg [31:0] pc_same_cycles = 32'd0;
  reg [31:0] stop_on_stall = 32'd0;
  reg        stalled = 1'b0;
  reg [31:0] pc_same_max    = 32'd0;
  reg [31:0] pc_same_uc     = 32'd0;
  reg [31:0] pc_same_uc_max = 32'd0;

  always @(posedge clk_sys) begin
    if (pc_now != pc_last) begin
      pc_same_cycles <= 32'd1;
      pc_same_uc     <= dut.cpu.uc_active ? 32'd1 : 32'd0;
    end else begin
      if (pc_same_cycles != 32'hFFFF_FFFF)
        pc_same_cycles <= pc_same_cycles + 32'd1;
      if (dut.cpu.uc_active)
        pc_same_uc <= pc_same_uc + 32'd1;
    end
    if (pc_same_cycles > pc_same_max) begin
      pc_same_max    <= pc_same_cycles;
      pc_same_uc_max <= pc_same_uc;
    end
    if (stop_on_stall != 32'd0 && pc_same_cycles >= stop_on_stall)
      stalled <= 1'b1;
  end

  reg [63:0] tb_cycle = 64'd0;
  reg        stop_now = 1'b0;
  reg        past_ipl = 1'b0;
  reg        stop_at_pc_valid = 1'b0;
  reg        stop_at_cycle_valid = 1'b0;
  reg [63:0] stop_cycle = 64'hFFFF_FFFF_FFFF_FFFF;
  reg [31:0] stop_pc = 32'hFFFF_FFFF;
  reg [31:0] stop_pc_hits = 32'd1;
  reg [31:0] stop_pc_seen = 32'd0;

  always @(posedge clk_sys) tb_cycle <= tb_cycle + 64'd1;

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
      end else
        keyseq_next <= tb_cycle + KEY_HOLD;
      keyseq_down <= ~keyseq_down;
    end
  end

  localparam integer MOUSE_HOLD = 2_000_000, MOUSE_GAP = 20_000_000;
  longint unsigned mouse_at = 0, mouse_next = 0, input_mon = 0;
  integer mouse_n = 1, mouse_i = 0;
  reg mouse_down = 1'b0;
  integer mon_irq13 = 0, mon_rd = 0, mon_kirq = 0;
  reg mon_kirq_d = 1'b0;
  initial begin
    void'($value$plusargs("MOUSE_AT=%d", mouse_at));
    void'($value$plusargs("MOUSE_N=%d", mouse_n));
    void'($value$plusargs("INPUT_MON=%d", input_mon));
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
    mon_kirq_d <= dut.kbd_irq;
    if (dut.mouse_irq) mon_irq13 <= mon_irq13 + 1;
    if (dut.iobus.mouse.rd_a_data) mon_rd <= mon_rd + 1;
    if (dut.kbd_irq && !mon_kirq_d) mon_kirq <= mon_kirq + 1;
    if (input_mon != 0 && tb_cycle != 0 && (tb_cycle % input_mon) == 0) begin
      $display("INPUTMON cyc=%0d irq13=%0d rd7fd9=%0d kbdirq=%0d portc=%02x mode=%02x timing=%0d armed=%0d | slave imr=%02x irr=%02x isr=%02x | master imr=%02x irr=%02x isr=%02x | %04x:%08x if=%0d",
               tb_cycle, mon_irq13, mon_rd, mon_kirq, dut.iobus.mouse.portc, dut.iobus.mouse.mode,
               dut.iobus.mouse.timing, dut.iobus.mouse.tick_armed,
               dut.interrupts.slave.imr, dut.interrupts.slave.ir_latch, dut.interrupts.slave.isr,
               dut.irq_dbg_imr, dut.irq_dbg_irr, dut.irq_dbg_isr, cpu_cs, cpu_eip, dut.cpu.EFLAGS[9]);
      mon_irq13 <= 0; mon_rd <= 0; mon_kirq <= 0;
    end
  end

  localparam integer TRAP_WIN = 2000;
  reg [31:0] trap_cseip = 32'd0;
  reg        trap_en = 1'b0;
  integer    trap_hits = 1, trap_seen = 0, trap_win = 0;
  longint    trap_after = 0;
  reg [31:0] trap_lin = 32'd0;
  reg        trap_by_lin = 1'b0;
  reg        trap_wide = 1'b0;
  initial trap_wide = $test$plusargs("TRAP_WIDE");
  initial begin
    if ($value$plusargs("TRAP_CSEIP=%h", trap_cseip)) trap_en = 1'b1;
    if ($value$plusargs("TRAP_LIN=%h", trap_lin)) begin trap_en = 1'b1; trap_by_lin = 1'b1; end
    if (trap_en) begin
      void'($value$plusargs("TRAP_HITS=%d", trap_hits));
      void'($value$plusargs("TRAP_AFTER=%d", trap_after));
    end
  end
  function automatic [31:0] tb_lin2phys(input [31:0] lin);
    reg [31:0] pde, pte;
    begin
      if (!dut.cpu.CR0[31]) tb_lin2phys = lin;
      else begin
        pde = ram[{dut.cpu.CR3[31:12], lin[31:22]} & 32'h00FF_FFFF];
        pte = ram[{pde[31:12], lin[21:12]} & 32'h00FF_FFFF];
        tb_lin2phys = (pde[0] && pte[0]) ? {pte[31:12], lin[11:0]} : 32'hFFFF_FFFF;
        $display("TRAP   walk lin=%08x cr3=%08x pde=%08x pte=%08x -> phys=%08x",
                 lin, dut.cpu.CR3, pde, pte, tb_lin2phys);
      end
    end
  endfunction
  task automatic trap_dump(input [31:0] lin);
    reg [31:0] ph, w0, w1, w2, w3, w4;
    integer k;
    begin
      $display("TRAP state cyc=%0d CS:EIP=%04x:%08x lin=%08x cpl=%0d CR0=%08x CR2=%08x CR3=%08x EFLAGS=%08x",
               tb_cycle, dut.cpu.CS, dut.cpu.EIP, lin, dut.cpu.cpl, dut.cpu.CR0, dut.cpu.CR2,
               dut.cpu.CR3, dut.cpu.EFLAGS);
      $display("TRAP   EAX=%08x EBX=%08x ECX=%08x EDX=%08x ESI=%08x EDI=%08x EBP=%08x ESP=%08x",
               dut.cpu.EAX, dut.cpu.EBX, dut.cpu.ECX, dut.cpu.EDX, dut.cpu.ESI, dut.cpu.EDI,
               dut.cpu.EBP, dut.cpu.ESP);
      $display("TRAP   sel ES=%04x CS=%04x SS=%04x DS=%04x FS=%04x GS=%04x",
               dut.cpu.ES, dut.cpu.CS, dut.cpu.SS, dut.cpu.DS, dut.cpu.FS, dut.cpu.GS);
      for (k = 0; k < 8; k = k + 1)
        $display("TRAP   desc[%0d %s] base=%08x limit=%05x G=%0d D/B=%0d type=%x S=%0d DPL=%0d P=%0d",
                 k, (k==0)?"ES":(k==1)?"CS":(k==2)?"SS":(k==3)?"DS":(k==4)?"FS":(k==5)?"GS":(k==6)?"TR":"LDTR",
                 dut.cpu.desc_cache[k].base, dut.cpu.desc_cache[k].limit, dut.cpu.desc_cache[k].G,
                 dut.cpu.desc_cache[k].D_B, dut.cpu.desc_cache[k].seg_type, dut.cpu.desc_cache[k].S,
                 dut.cpu.desc_cache[k].DPL, dut.cpu.desc_cache[k].P);
      ph = tb_lin2phys(lin);
      if (ph != 32'hFFFF_FFFF) begin
        w0 = ram[(ph >> 2)     & 32'h00FF_FFFF]; w1 = ram[((ph >> 2) + 1) & 32'h00FF_FFFF];
        w2 = ram[((ph >> 2) + 2) & 32'h00FF_FFFF]; w3 = ram[((ph >> 2) + 3) & 32'h00FF_FFFF];
        w4 = ram[((ph >> 2) + 4) & 32'h00FF_FFFF];
        $display("TRAP   bytes@phys %08x (dword-aligned, insn at +%0d): %02x %02x %02x %02x  %02x %02x %02x %02x  %02x %02x %02x %02x  %02x %02x %02x %02x  %02x %02x %02x %02x",
                 ph & 32'hFFFF_FFFC, ph[1:0],
                 w0[7:0], w0[15:8], w0[23:16], w0[31:24], w1[7:0], w1[15:8], w1[23:16], w1[31:24],
                 w2[7:0], w2[15:8], w2[23:16], w2[31:24], w3[7:0], w3[15:8], w3[23:16], w3[31:24],
                 w4[7:0], w4[15:8], w4[23:16], w4[31:24]);
      end
      if (trap_wide && ph != 32'hFFFF_FFFF) trap_hex("TRAP code", (ph & 32'hFFFF_FFF0) - 32'h100, 20);
      if (trap_wide) trap_hex("TRAP stack", tb_lin2phys(dut.cpu.desc_cache[2].base + (dut.cpu.ESP & 32'hFFFF)), 4);
      if (trap_ramfile != "") trap_dump_ram();
      dump_pc_tail();
    end
  endtask
  string trap_ramfile = "";
  initial void'($value$plusargs("TRAP_RAMFILE=%s", trap_ramfile));
  longint trap_rambytes = 64'h110000;
  initial void'($value$plusargs("TRAP_RAMBYTES=%h", trap_rambytes));
  task automatic trap_dump_ram;
    integer fd, a;
    reg [31:0] w;
    begin
      fd = $fopen(trap_ramfile, "wb");
      for (a = 0; a < trap_rambytes / 4; a = a + 1) begin
        w = ram[a];
        $fwrite(fd, "%c%c%c%c", w[7:0], w[15:8], w[23:16], w[31:24]);
      end
      $fclose(fd);
      $display("TRAP ram 0..0x%0h written to %s", trap_rambytes - 1, trap_ramfile);
      trap_ramfile = "";
    end
  endtask
  task automatic trap_hex(input string tag, input [31:0] base, input integer rows);
    reg [31:0] w;
    integer r, c;
    begin
      for (r = 0; r < rows; r = r + 1) begin
        $write("%s %08x:", tag, base + r * 16);
        for (c = 0; c < 4; c = c + 1) begin
          w = ram[((base + r * 16 + c * 4) >> 2) & 32'h00FF_FFFF];
          $write(" %02x %02x %02x %02x", w[7:0], w[15:8], w[23:16], w[31:24]);
        end
        $write("\n");
      end
    end
  endtask
  always @(posedge clk_sys) begin
    if (trap_en && !stop_now && (tb_cycle >= trap_after)) begin
      if ((trap_by_lin ? (pc_now == trap_lin)
                       : ((cpu_cs == trap_cseip[31:16]) && (cpu_eip == {16'd0, trap_cseip[15:0]}))) &&
          (pc_now != pc_last)) begin
        trap_seen = trap_seen + 1;
        $display("TRAP visit #%0d at %04x:%08x cyc=%0d", trap_seen, cpu_cs, cpu_eip, tb_cycle);
        trap_dump(pc_now);
        trap_win = TRAP_WIN;
        if (trap_seen >= trap_hits) begin
          $display("MEASURE stop=trap hits=%0d cyc=%0d", trap_seen, tb_cycle);
          stop_now <= 1'b1;
        end
      end else if (trap_win > 0) begin
        trap_win = trap_win - 1;
        if (dut.cpu.any_fault_r || dut.cpu.gp_fault_trigger) begin
          $display("TRAP fault within %0d cycles of the visit: any_fault_r=%0d gp_fault_trigger=%0d pc=%08x",
                   TRAP_WIN - trap_win, dut.cpu.any_fault_r, dut.cpu.gp_fault_trigger, pc_now);
          trap_dump(pc_now);
          $display("MEASURE stop=trap-fault cyc=%0d", tb_cycle);
          stop_now <= 1'b1;
        end
      end
    end
  end

  reg v86_seen = 1'b0, pg_seen = 1'b0;
  integer pf_log = 0;
  always @(posedge clk_sys) begin
    if (dut.cpu.dbg_vm && !v86_seen) begin
      v86_seen <= 1'b1;
      $display("V86 ENTER cyc=%0d pc=%08x cs=%04x", tb_cycle, pc_now, cpu_cs);
    end
    if (dut.cpu.CR0[31] && !pg_seen) begin
      pg_seen <= 1'b1;
      $display("PAGING ON cyc=%0d pc=%08x cr3=%08x", tb_cycle, pc_now, dut.cpu.CR3);
    end
    if (dut.cpu.page_fault && pf_log < 200) begin
      $display("PFAULT #%0d cyc=%0d pc=%08x cr2=%08x cr3=%08x code=%0d", pf_log,
               tb_cycle, pc_now, dut.cpu.pg_cr2_out, dut.cpu.CR3, dut.cpu.pg_fault_code);
      pf_log = pf_log + 1;
    end
  end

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
  always @(posedge clk_sys) begin
    if (pc_now != pc_last) begin
      pc_hist[pc_idx % PC_HIST] <= pc_now;
      pc_idx <= pc_idx + 1;
      pc_last <= pc_now;
    end
  end

  longint unsigned pc_sample = 0, text_every = 0, iolog_after = 0;
  integer iolog_n = 4000, iolog_cnt = 0;
  reg [15:0] iolog_cs = 16'h0;
  reg iolog_all = 1'b0, iolog_land_q = 1'b0;
  initial begin
    iolog_all = $test$plusargs("IOLOG_ALL");
    void'($value$plusargs("IOLOG_CS=%h", iolog_cs));
    void'($value$plusargs("PC_SAMPLE=%d", pc_sample));
    void'($value$plusargs("TEXT_EVERY=%d", text_every));
    void'($value$plusargs("IOLOG_AFTER=%d", iolog_after));
    void'($value$plusargs("IOLOG_N=%d", iolog_n));
  end
  reg [31:0] itrace_cseip = 32'h0;
  integer itrace_n = 200, itrace_hits = 4, itrace_left = 0, itrace_seen = 0;
  longint unsigned itrace_after = 0;
  initial begin
    void'($value$plusargs("ITRACE_AFTER=%d", itrace_after));
    void'($value$plusargs("ITRACE_CSEIP=%h", itrace_cseip));
    void'($value$plusargs("ITRACE_N=%d", itrace_n));
    void'($value$plusargs("ITRACE_HITS=%d", itrace_hits));
  end
  always @(posedge clk_sys) begin
    if (itrace_cseip != 0 && dut.cpu_dbg_issue) begin
      if (itrace_left == 0 && itrace_seen < itrace_hits && tb_cycle >= itrace_after &&
          cpu_cs == itrace_cseip[31:16] &&
          dut.cpu_dbg_issue_eip[15:0] == itrace_cseip[15:0]) begin
        itrace_left = itrace_n;
        itrace_seen = itrace_seen + 1;
        $display("ITRACE hit %0d at cyc=%0d", itrace_seen, tb_cycle);
      end
      if (itrace_left != 0) begin
        $display("ITRACE %04x:%08x sp=%04x fl=%04x ssb=%08x cyc=%0d", cpu_cs,
                 dut.cpu_dbg_issue_eip, dut.cpu_dbg_SP, dut.cpu_dbg_eflags[15:0],
                 dut.cpu.desc_cache[2].base, tb_cycle);
        itrace_left = itrace_left - 1;
      end
    end
    if (itrace_left != 0 && dut.cpu_mem_valid && dut.mem_cpu_ready)
      $display("ITRACE   MEM %s a=%08x be=%b d=%08x line=%0d cyc=%0d", dut.z_write ? "WR" : "RD",
               {dut.z_addr, 2'b00}, dut.z_be, dut.z_dout, dut.z_line_read, tb_cycle);
    if (pc_sample != 0 && tb_cycle != 0 && (tb_cycle % pc_sample) == 0)
      $display("PCS cyc=%0d %04x:%08x lin=%08x pe=%0d vm=%0d", tb_cycle, cpu_cs, cpu_eip,
               pc_now, cpu_pe, dut.cpu.dbg_vm);
    if (text_every != 0 && tb_cycle != 0 && (tb_cycle % text_every) == 0) begin
      $display("TEXT at cyc=%0d", tb_cycle);
      dump_tram_text;
    end
    if (iolog_cs != 0 && iolog_after == 0 && cpu_cs == iolog_cs) begin
      iolog_after = tb_cycle;
      $display("IOLOG start: CS=%04x at cyc=%0d", iolog_cs, tb_cycle);
    end
    iolog_land_q <= (dut.iobus.state == dut.iobus.S_BYTE &&
                     !(dut.iobus.device_port && !dut.iobus.request_write && dut.iobus.device_rd_wait)) ||
                    dut.iobus.state == dut.iobus.S_DEVWAIT;
    if (iolog_all && iolog_after != 0 && tb_cycle >= iolog_after && iolog_cnt < iolog_n &&
        iolog_land_q) begin
      $display("IOLOG %s %04x %s=%02x at %04x:%08x pe=%0d vm=%0d cyc=%0d",
               dut.dbg_last_io_wr ? "OUT" : "IN ", dut.dbg_last_io_addr,
               dut.dbg_last_io_wr ? "d" : "q", dut.dbg_last_io_data,
               cpu_cs, cpu_eip, cpu_pe, dut.cpu.dbg_vm, tb_cycle);
      iolog_cnt = iolog_cnt + 1;
    end
    if (!iolog_all && iolog_after != 0 && tb_cycle >= iolog_after && iolog_cnt < iolog_n &&
        (dut.device_io_wr || dut.device_io_rd)) begin
      $display("IOLOG %s %04x %s=%02x at %04x:%08x pe=%0d vm=%0d cyc=%0d",
               dut.device_io_wr ? "OUT" : "IN ", dut.device_io_addr,
               dut.device_io_wr ? "d" : "q", dut.device_io_wr ? dut.device_io_din : dut.device_io_dout,
               cpu_cs, cpu_eip, cpu_pe, dut.cpu.dbg_vm, tb_cycle);
      iolog_cnt = iolog_cnt + 1;
    end
  end

  reg        cs0_probed = 1'b0;
  reg [15:0] cs0_wait   = 16'd0;
  integer    cs0_w, cs0_k, cs0_k2;
  integer    cs0_tail_hits = 0;
  integer    cs0_jmp_hits  = 0;
  integer    cs0_low_stores = 0;
  integer    cs0_gp_hits = 0, cs0_pf_hits = 0, cs0_win_n = 0;
  localparam integer CS0_TRACE = 256;
  reg [31:0] cs0_pc  [0:CS0_TRACE-1];
  reg [63:0] cs0_cyc [0:CS0_TRACE-1];
  integer    cs0_idx = 0;
  reg [31:0] cs0_pclast = 32'hFFFF_FFFF;
  localparam integer CS0_IFR = 16;
  reg [63:0]  cs0_if_cyc  [0:CS0_IFR-1];
  reg [31:0]  cs0_if_addr [0:CS0_IFR-1];
  reg [127:0] cs0_if_line [0:CS0_IFR-1];
  integer     cs0_if_idx = 0;
  localparam integer CS0_ZBUS = 32;
  reg [63:0] cs0_z_cyc  [0:CS0_ZBUS-1];
  reg [31:0] cs0_z_addr [0:CS0_ZBUS-1];
  reg [31:0] cs0_z_pc   [0:CS0_ZBUS-1];
  reg        cs0_z_we   [0:CS0_ZBUS-1];
  reg        cs0_z_io   [0:CS0_ZBUS-1];
  integer    cs0_z_idx = 0;
  localparam integer CS0_BUS = 32;
  reg [31:0] cs0_bus_addr [0:CS0_BUS-1];
  reg [31:0] cs0_bus_pc   [0:CS0_BUS-1];
  reg        cs0_bus_we   [0:CS0_BUS-1];
  integer    cs0_bus_idx = 0;
  always @(posedge clk_sys) begin
    if (!cs0_probed && (tb_cycle > 69_000_000) && dut.memory.cpu_valid &&
        dut.memory.cpu_ready && !dut.memory.cpu_write &&
        (dut.memory.cpu_addr >= 32'h000F_9000) && (dut.memory.cpu_addr <= 32'h000F_A2FF) &&
        (cs0_win_n < 16)) begin
      cs0_win_n = cs0_win_n + 1;
      $display("CS0 WINRD cyc=%0d addr=%08x bc=%0d line=%b shadow=%b dirty=%b gate=%b top_bank=%0d word=%08x",
               tb_cycle, dut.memory.cpu_addr, dut.memory.cpu_burstcount,
               dut.memory.cpu_line_read, dut.memory.top_shadow_en,
               dut.memory.fw_shadow_dirty, dut.memory.bios_ram_gate,
               dut.memory.top_bank, dut.memory.cpu_dout);
    end
  end
  function automatic [7:0] ram_byte(input [31:0] addr);
    ram_byte = ram[addr >> 2] >> (((addr % 4) * 8));
  endfunction
  always @(posedge clk_sys) begin
    if (!cs0_probed && (tb_cycle > 69_000_000)) begin
      if (pc_now != cs0_pclast) begin
        cs0_pc[cs0_idx % CS0_TRACE]  = pc_now;
        cs0_cyc[cs0_idx % CS0_TRACE] = tb_cycle;
        cs0_idx = cs0_idx + 1;
        cs0_pclast = pc_now;
        if ((pc_now >= 32'h000F_8167) && (pc_now <= 32'h000F_8180)) cs0_tail_hits = cs0_tail_hits + 1;
        if (pc_now == 32'h000F_8181) cs0_jmp_hits = cs0_jmp_hits + 1;
      end
      if (dut.cpu.memory_inst.cache_unit_inst.icache_inst.cpu_resp_valid) begin
        cs0_if_cyc[cs0_if_idx % CS0_IFR]  = tb_cycle;
        cs0_if_addr[cs0_if_idx % CS0_IFR] = dut.cpu.memory_inst.cache_unit_inst.icache_inst.req_addr_r;
        cs0_if_line[cs0_if_idx % CS0_IFR] = dut.cpu.memory_inst.cache_unit_inst.icache_inst.cpu_line;
        cs0_if_idx = cs0_if_idx + 1;
      end
      if (dut.z_valid && dut.z_ready) begin
        cs0_z_cyc[cs0_z_idx % CS0_ZBUS]  = tb_cycle;
        cs0_z_addr[cs0_z_idx % CS0_ZBUS] = dut.z_addr;
        cs0_z_pc[cs0_z_idx % CS0_ZBUS]   = pc_now;
        cs0_z_we[cs0_z_idx % CS0_ZBUS]   = dut.z_write;
        cs0_z_io[cs0_z_idx % CS0_ZBUS]   = dut.z_io;
        cs0_z_idx = cs0_z_idx + 1;
      end
      if (dut.memory.cpu_valid && dut.memory.cpu_ready) begin
        cs0_bus_addr[cs0_bus_idx % CS0_BUS] = dut.memory.cpu_addr;
        cs0_bus_pc[cs0_bus_idx % CS0_BUS]   = pc_now;
        cs0_bus_we[cs0_bus_idx % CS0_BUS]   = dut.memory.cpu_write;
        cs0_bus_idx = cs0_bus_idx + 1;
      end
      if (dut.cpu.gp_fault_trigger) cs0_gp_hits = cs0_gp_hits + 1;
      if (dut.cpu.page_fault)       cs0_pf_hits = cs0_pf_hits + 1;
    end
    if ((tb_cycle > 60_000_000) && dut.memory.cpu_valid && dut.memory.cpu_ready &&
        dut.memory.cpu_write && (dut.memory.cpu_addr < 32'h1000))
      cs0_low_stores = cs0_low_stores + 1;
    if (!cs0_probed && (cpu_cs == 16'h0000) && !cpu_pe && (tb_cycle > 68_000_000)) begin
      cs0_probed <= 1'b1;
      cs0_wait   <= 16'd0;
      $display("CS0 PROBE latch cyc=%0d pc=%08x cs=%04x eip=%08x tail_hits=%0d jmp181=%0d lowstores=%0d gp=%0d pf=%0d",
               tb_cycle, pc_now, cpu_cs, cpu_eip, cs0_tail_hits, cs0_jmp_hits,
               cs0_low_stores, cs0_gp_hits, cs0_pf_hits);
      $write("  SDRAM 0000..00EF:");
      for (cs0_w = 0; cs0_w < 16'h00F0; cs0_w = cs0_w + 1) begin
        if ((cs0_w % 16) == 0) $write("\n  %04x:", cs0_w);
        $write(" %02x", ram_byte(cs0_w[31:0]));
      end
      $write("\n  EXEC TRACE (pc@cyc, oldest first):");
      for (cs0_k = 0; cs0_k < CS0_TRACE; cs0_k = cs0_k + 1) begin
        if ((cs0_k % 4) == 0) $write("\n  ");
        $write(" %08x@%0d", cs0_pc[(cs0_idx - CS0_TRACE + cs0_k + CS0_TRACE*2) % CS0_TRACE],
               cs0_cyc[(cs0_idx - CS0_TRACE + cs0_k + CS0_TRACE*2) % CS0_TRACE]);
      end
      $write("\n  LAST %0d I-CACHE SERVES (addr line@cyc):", CS0_IFR);
      for (cs0_k = 0; cs0_k < CS0_IFR; cs0_k = cs0_k + 1) begin
        $write("\n  ");
        $write("%08x %032x@%0d",
               cs0_if_addr[(cs0_if_idx - CS0_IFR + cs0_k + CS0_IFR*2) % CS0_IFR],
               cs0_if_line[(cs0_if_idx - CS0_IFR + cs0_k + CS0_IFR*2) % CS0_IFR],
               cs0_if_cyc[(cs0_if_idx - CS0_IFR + cs0_k + CS0_IFR*2) % CS0_IFR]);
      end
      $write("\n  LAST %0d Z486 EXT BUS (we io addr cyc pc):", CS0_ZBUS);
      for (cs0_k = 0; cs0_k < CS0_ZBUS; cs0_k = cs0_k + 1) begin
        if ((cs0_k % 2) == 0) $write("\n  ");
        $write(" %s%s %08x @%0d @%08x",
               cs0_z_we[(cs0_z_idx - CS0_ZBUS + cs0_k + CS0_ZBUS*2) % CS0_ZBUS] ? "w" : "r",
               cs0_z_io[(cs0_z_idx - CS0_ZBUS + cs0_k + CS0_ZBUS*2) % CS0_ZBUS] ? "io" : "  ",
               cs0_z_addr[(cs0_z_idx - CS0_ZBUS + cs0_k + CS0_ZBUS*2) % CS0_ZBUS],
               cs0_z_cyc[(cs0_z_idx - CS0_ZBUS + cs0_k + CS0_ZBUS*2) % CS0_ZBUS],
               cs0_z_pc[(cs0_z_idx - CS0_ZBUS + cs0_k + CS0_ZBUS*2) % CS0_ZBUS]);
      end
      $write("\n  SHADOW base=%08x pack_base=%08x dirty=%b; SHADOW 1a00..1a2F:",
             dut.memory.fw_shadow_base, dut.memory.pack_base, dut.memory.fw_shadow_dirty);
      for (cs0_k2 = 0; cs0_k2 < 48; cs0_k2 = cs0_k2 + 1)
        $write(" %02x", ram_byte(dut.memory.fw_shadow_base + 32'h1a00 + cs0_k2[31:0]));
      $write("\n  ICACHE state=%0d tag=%0x set=%0x line=%032x",
             dut.cpu.memory_inst.cache_unit_inst.icache_inst.state,
             dut.cpu.memory_inst.cache_unit_inst.icache_inst.req_tag_r,
             dut.cpu.memory_inst.cache_unit_inst.icache_inst.req_set_r,
             dut.cpu.memory_inst.cache_unit_inst.icache_inst.fill_line);
      $write("\n");
    end else if (cs0_probed && (cs0_wait != 16'hFFFF)) begin
      cs0_wait <= cs0_wait + 16'd1;
      if (cs0_wait == 16'h0FFF) begin
        $write("CS0 PROBE +4096 SDRAM 0000..001F:");
        for (cs0_w = 0; cs0_w < 16'h0020; cs0_w = cs0_w + 1)
          $write(" %02x", ram_byte(cs0_w[31:0]));
        $write("\n");
      end
    end
  end

  // ITF hand-off to the main BIOS: `jmp 0:0x4F8` (BANK4@0xFA3D4), whose stub does `out 0x43D,al` then `jmp 0xFD80:0x0002` (BANK7@0xFD83D).
  reg        handoff_seen = 1'b0;
  integer    ho_tick  = 0;
  integer    ho_lines = 0;
  localparam integer HO_TICK_DIV = 500_000;
  localparam integer HO_MAX      = 200;
  // IDE option ROM ARTIC-based delay: BANK3@0x8B16-0x8B3E (unbounded in form, relies on port 0x5E advancing).
  reg        idedelay_in = 1'b0;
  integer    idedelay_n  = 0;
  reg [15:0] idedelay_hi = 16'd0;
  reg [63:0] idedelay_cyc = 64'd0;
  localparam integer IDEDELAY_MAX = 600;
  integer    idw_n = 0;
  integer    idw_63d = 0;
  reg        idw_501_seen = 1'b0;
  always @(posedge clk_sys) begin
    if (!handoff_seen && (cpu_cs == 16'h0000) && !cpu_pe && (tb_cycle > 69_000_000))
      handoff_seen <= 1'b1;
    else if (handoff_seen) begin
      if (ho_tick >= HO_TICK_DIV - 1) begin
        ho_tick = 0;
        if (ho_lines < HO_MAX) begin
          ho_lines = ho_lines + 1;
          $display("HANDOFF cyc=%0d cs=%04x eip=%08x pc=%08x pe=%b vm=%b pg=%b cr3=%08x top_bank=%0d artic=%06x",
                   tb_cycle, cpu_cs, cpu_eip, pc_now, cpu_pe, dut.cpu.dbg_vm,
                   dut.cpu.CR0[31], dut.cpu.CR3, dut.iobus.top_bank, dut.iobus.artic_cnt[23:0]);
        end
      end else begin
        ho_tick = ho_tick + 1;
      end
    end
    if (pc_now >= 32'h000D_8B16 && pc_now <= 32'h000D_8B3E) begin
      if (!idedelay_in) begin
        idedelay_in <= 1'b1;
        idedelay_hi = dut.iobus.artic_cnt[23:8];
        idedelay_cyc = tb_cycle;
        if (idedelay_n < IDEDELAY_MAX) begin
          idedelay_n = idedelay_n + 1;
          $display("IDEDELAY ENTER #%0d cyc=%0d pc=%08x caller=%08x cx=%04x artic=%06x ram642=%08x ramDA060=%08x ramDA00A=%08x ata=err%02x st%02x cnt%02x num%02x cyl%02x/%02x dh%02x",
                   idedelay_n, tb_cycle, pc_now, pc_last, dut.cpu.data_unit_inst.ecx[15:0],
                   dut.iobus.artic_cnt[23:0],
                   ram[32'h0000_0642 >> 2], ram[32'h000D_A060 >> 2],
                   ram[32'h000D_A00A >> 2],
                   dut.ata.error_reg, dut.ata.status_reg, dut.ata.sector_count,
                   dut.ata.sector_number, dut.ata.cylinder_high, dut.ata.cylinder_low,
                   dut.ata.drive_head);
        end
      end
    end else if (idedelay_in) begin
      idedelay_in <= 1'b0;
      if (idedelay_n <= IDEDELAY_MAX)
        $display("IDEDELAY EXIT  #%0d cyc=%0d pc=%08x units=%0d cost=%0d", idedelay_n,
                 tb_cycle, pc_now, dut.iobus.artic_cnt[23:8] - idedelay_hi,
                 tb_cycle - idedelay_cyc);
    end
    // IDE option ROM work RAM: BANK3@0x8B40 picks ES (0xD800, 0xE600 or 0xE800) from [0x501] bit 3 and port 0x63D bit 1.
    if ((tb_cycle > 75_000_000) && dut.z_valid && dut.z_ready && !dut.z_io &&
        (dut.z_addr >= 30'h0003_A000) && (dut.z_addr <= 30'h0003_AFFF) && idw_n < 16) begin
      idw_n = idw_n + 1;
      $display("IDEWORK %s addr=%08x data=%08x be=%b cyc=%0d",
               dut.z_write ? "w" : "r", {dut.z_addr, 2'b00}, dut.z_dout[31:0],
               dut.z_be, tb_cycle);
    end
    if (dut.iobus.port_addr == 16'h063D && dut.iobus.lane == 2'd0 &&
        dut.iobus.state == pc9821_ports_pkg::S_IOWAIT && !dut.iobus.request_write && idw_63d < 4) begin
      idw_63d = idw_63d + 1;
      $display("IDE 63D read = %02x at cyc=%0d pc=%08x", dut.iobus.lane_rdata, tb_cycle, pc_now);
    end
    if (!idw_501_seen && (tb_cycle > 75_000_000)) begin
      idw_501_seen <= 1'b1;
      $display("IDE 501 bit3 = %b (ram[500]=%02x ram[501]=%02x) at cyc=%0d",
               ram[32'h0000_0500 >> 2][11], ram[32'h0000_0500 >> 2][7:0],
               ram[32'h0000_0500 >> 2][15:8], tb_cycle);
    end
  end

  // ARTIC wait routines: BANK3@0x8B16 (202 M-cycle delay), BANK6@0xF5B62, BANK7@0xF8E12 and @0xFEE42.
  function automatic [2:0] artic_wait_id(input [31:0] p);
    begin
      if      ((p >= 32'h000D_8B16) && (p <= 32'h000D_8B3E)) artic_wait_id = 3'd1;
      else if ((p >= 32'h000F_5B62) && (p <= 32'h000F_5B8B)) artic_wait_id = 3'd2;
      else if ((p >= 32'h000F_8E11) && (p <= 32'h000F_8E2E)) artic_wait_id = 3'd3;
      else if ((p >= 32'h000F_EE42) && (p <= 32'h000F_EE9A)) artic_wait_id = 3'd4;
      else                                                  artic_wait_id = 3'd0;
    end
  endfunction
  reg [2:0]  wait_id_prev = 3'd0;
  reg [63:0] wait_t0      = 64'd0;
  integer    wait_n       = 0;
  integer    wait_cnt [0:4];
  integer    wait_cost[0:4];
  integer    wait_max [0:4];
  longint    wait_ticks[0:4];
  integer    wait_big     = 0;
  integer    wait_bx_3386 = 0, wait_bx_cd = 0, wait_bx_cc3 = 0, wait_bx_77d3 = 0;
  integer    wait_bx_other = 0;
  reg [31:0] pc_d1 = 0, pc_d2 = 0, pc_d3 = 0, pc_d4 = 0, pc_d5 = 0, pc_d6 = 0;
  integer    wait_log     = 0;
  integer    probe_n      = 0;
  reg [31:0] probe_last = 0;
  always @(posedge clk_sys) begin
    if (pc_now != probe_last) begin
      probe_last <= pc_now;
      if (((pc_now == 32'h000F_F6D5) || (pc_now == 32'h000F_F6CC) ||
           (pc_now == 32'h000F_F701) || (pc_now == 32'h000F_F709) ||
           (pc_now == 32'h000F_F194) || (pc_now == 32'h000F_FDCA)) && (probe_n < 200)) begin
        probe_n = probe_n + 1;
        $display("FDDLOOP #%0d cyc=%0d pc=%08x wa55E=%02x wa55F=%02x wa500=%04x wa480=%02x wa5ae=%02x wa5d7=%02x wa495=%02x",
                 probe_n, tb_cycle, pc_now, ram_byte(32'h0000_055E),
                 ram_byte(32'h0000_055F), ram[32'h0000_0500 >> 2][15:0],
                 ram_byte(32'h0000_0480), ram_byte(32'h0000_05AE),
                 ram_byte(32'h0000_05D7), ram_byte(32'h0000_0495));
      end
    end
  end
  initial begin
    for (integer k = 0; k <= 4; k = k + 1) begin
      wait_cnt[k] = 0;
      wait_cost[k] = 0;
      wait_max[k] = 0;
      wait_ticks[k] = 0;
    end
  end
  always @(posedge clk_sys) begin
    reg [2:0] wid;
    pc_d1 <= pc_now; pc_d2 <= pc_d1; pc_d3 <= pc_d2;
    pc_d4 <= pc_d3; pc_d5 <= pc_d4; pc_d6 <= pc_d5;
    wid = artic_wait_id(pc_now);
    if (wid != wait_id_prev) begin
      if (wait_id_prev != 3'd0) begin
        wait_cost[wait_id_prev] = wait_cost[wait_id_prev] + (tb_cycle - wait_t0);
        if ((tb_cycle - wait_t0) > wait_max[wait_id_prev])
          wait_max[wait_id_prev] = tb_cycle - wait_t0;
      end
      if (wid != 3'd0) begin
        wait_n            = wait_n + 1;
        wait_cnt[wid]     = wait_cnt[wid] + 1;
        wait_t0           = tb_cycle;
        if (wid == 3'd3) wait_ticks[wid] = wait_ticks[wid] + longint'(dut.cpu.data_unit_inst.ebx[15:0]);
        else             wait_ticks[wid] = wait_ticks[wid] + (longint'(dut.cpu.data_unit_inst.ecx[15:0]) * 64'd256);
        if ((wid == 3'd1) && (dut.cpu.data_unit_inst.ecx[15:0] == 16'h12E8))
          wait_big = wait_big + 1;
        if (wid == 3'd3)
          case (dut.cpu.data_unit_inst.ebx[15:0])
            16'h3386: wait_bx_3386 = wait_bx_3386 + 1;
            16'h00CD: wait_bx_cd = wait_bx_cd + 1;
            16'h0CC3: wait_bx_cc3 = wait_bx_cc3 + 1;
            16'h77D3: wait_bx_77d3 = wait_bx_77d3 + 1;
            default:  wait_bx_other = wait_bx_other + 1;
          endcase
        if (wait_log < 60) begin
          wait_log = wait_log + 1;
          $display("IDEWAIT #%0d id=%0d cyc=%0d pc=%08x caller=%08x pre4=%08x cx=%04x bx=%04x artic=%06x",
                   wait_n, wid, tb_cycle, pc_now, pc_last, pc_d4,
                   dut.cpu.data_unit_inst.ecx[15:0], dut.cpu.data_unit_inst.ebx[15:0],
                   dut.iobus.artic_cnt[23:0]);
        end
      end
      wait_id_prev <= wid;
    end
  end

  // BANK3@0x8B16 polls port 0x5E = ARTIC counter bits 15:8; the 0x8222 pacing call asks for 4,840 units.
  integer    artic_boost    = 0;
  longint unsigned boost_until = 0;
  initial void'($value$plusargs("BOOST_UNTIL=%d", boost_until));
  wire boost_live = (boost_until == 0) || (tb_cycle < boost_until);
  integer    artic_boost_n  = 0;
  reg        artic_forced   = 1'b0;
  always @(posedge clk_sys) begin
    if ((artic_boost != 0) && boost_live && (artic_wait_id(pc_now) != 3'd0)) begin
      force dut.iobus.artic_cnt = dut.iobus.artic_cnt + (32'(artic_boost) * 32'd256);
      if (!artic_forced) begin
        artic_forced <= 1'b1;
        if (artic_boost_n < 8)
          $display("ARTIC BOOST on  cyc=%0d pc=%08x artic=%06x", tb_cycle, pc_now,
                   dut.iobus.artic_cnt[23:0]);
        artic_boost_n = artic_boost_n + 1;
      end
    end else if (artic_forced) begin
      release dut.iobus.artic_cnt;
      artic_forced <= 1'b0;
      if (artic_boost_n <= 8)
        $display("ARTIC BOOST off cyc=%0d pc=%08x artic=%06x", tb_cycle, pc_now,
                 dut.iobus.artic_cnt[23:0]);
    end
  end

  integer    vsync_boost   = 0;
  reg        vsync_forced  = 1'b0;
  always @(posedge clk_sys) begin
    if ((vsync_boost != 0) && boost_live) begin
      force dut.u_crtc.vs_sync_ff = {tb_cycle[9], tb_cycle[8]};
      if (!vsync_forced) begin
        vsync_forced <= 1'b1;
        $display("VSYNC BOOST on  cyc=%0d pc=%08x vs=%b", tb_cycle, pc_now,
                 dut.u_crtc.vs_sync_ff);
      end
    end else if (vsync_forced) begin
      release dut.u_crtc.vs_sync_ff;
      vsync_forced <= 1'b0;
      $display("VSYNC BOOST off cyc=%0d vs=%b", tb_cycle, dut.u_crtc.vs_sync_ff);
    end
  end

  integer idestep_n = 0;
  reg [31:0] idestep_last = 32'hFFFF_FFFF;
  localparam integer IDESTEP_MAX = 240;
  always @(posedge clk_sys) begin
    idestep_last <= pc_now;
    if ((idestep_n < IDESTEP_MAX) && (pc_now != idestep_last)) begin
      case (pc_now)
        32'h000D_8286: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP pairprobe      cyc=%0d ram481=%02x ram5ba=%02x ram5bb=%02x", tb_cycle,
                   ram_byte(32'h0000_0481), ram_byte(32'h0000_05BA), ram_byte(32'h0000_05BB));
        end
        32'h000D_833B: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP driveinit      cyc=%0d caller=%08x rc=%04x result=%04x secA=%02x", tb_cycle,
                   pc_last, ram[32'h000D_A060 >> 2][15:0], ram[32'h000D_A00C >> 2][15:0],
                   ram_byte(32'h000D_A00A));
        end
        32'h000D_8557: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP recalibrate    cyc=%0d caller=%08x rc=%04x", tb_cycle, pc_last,
                   ram[32'h000D_A060 >> 2][15:0]);
        end
        32'h000D_8590: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP read-settle    cyc=%0d caller=%08x rc=%04x", tb_cycle, pc_last,
                   ram[32'h000D_A060 >> 2][15:0]);
        end
        32'h000D_820B: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP settle-wait    cyc=%0d rc=%04x result=%04x secA=%02x", tb_cycle,
                   ram[32'h000D_A060 >> 2][15:0], ram[32'h000D_A00C >> 2][15:0],
                   ram_byte(32'h000D_A00A));
        end
        32'h000D_823E: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP pwr-mode      cyc=%0d secA=%02x latch=%04x acc62=%04x ata_st=%02x err=%02x",
                   tb_cycle, ram_byte(32'h000D_A00A), ram[32'h000D_A010 >> 2][15:0],
                   ram[32'h000D_A062 >> 2][15:0], dut.ata.status_reg, dut.ata.error_reg);
        end
        32'h000D_8269: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP pwr-mode FAIL cyc=%0d secA=%02x" , tb_cycle, ram_byte(32'h000D_A00A));
        end
        32'h000D_826C: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP pwr-mode ok   cyc=%0d secA=%02x", tb_cycle, ram_byte(32'h000D_A00A));
        end
        32'h000D_8D39: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP presence poll cyc=%0d ata=err%02x st%02x cnt%02x num%02x cyl%02x/%02x dh%02x rec=%02x",
                   tb_cycle, dut.ata.error_reg, dut.ata.status_reg, dut.ata.sector_count,
                   dut.ata.sector_number, dut.ata.cylinder_high, dut.ata.cylinder_low,
                   dut.ata.drive_head, ram[32'h000D_A060 >> 2][7:0]);
        end
        32'h000D_8D76: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP sig want1     cyc=%0d ata_err=%02x ata_st=%02x ram642=%02x", tb_cycle,
                   dut.ata.error_reg, dut.ata.status_reg, ram_byte(32'h0000_0642));
        end
        32'h000D_8DA2: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP presence FAIL cyc=%0d ata_err=%02x ata_st=%02x", tb_cycle,
                   dut.ata.error_reg, dut.ata.status_reg);
        end
        32'h000D_8DA5: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP presence ok   cyc=%0d ata_err=%02x ata_st=%02x", tb_cycle,
                   dut.ata.error_reg, dut.ata.status_reg);
        end
        32'h000D_9132: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP SRST          cyc=%0d caller=%08x ata=err%02x st%02x cnt%02x num%02x cyl%02x/%02x",
                   tb_cycle, pc_last, dut.ata.error_reg, dut.ata.status_reg,
                   dut.ata.sector_count, dut.ata.sector_number, dut.ata.cylinder_high,
                   dut.ata.cylinder_low);
        end
        32'h000D_919B: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP SRST FAIL     cyc=%0d ata_err=%02x ata_st=%02x", tb_cycle,
                   dut.ata.error_reg, dut.ata.status_reg);
        end
        32'h000D_919E: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP SRST ok       cyc=%0d ata_err=%02x ata_st=%02x", tb_cycle,
                   dut.ata.error_reg, dut.ata.status_reg);
        end
        32'h000D_90F8: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP DRDY poll FAIL cyc=%0d ata_st=%02x err=%02x ram642=%02x", tb_cycle,
                   dut.ata.status_reg, dut.ata.error_reg, ram_byte(32'h0000_0642));
        end
        32'h000D_90FF: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP DRDY poll ok   cyc=%0d ata_st=%02x err=%02x", tb_cycle,
                   dut.ata.status_reg, dut.ata.error_reg);
        end
        32'h000D_8611: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP error ret 0x90 cyc=%0d result=%04x caller=%08x", tb_cycle,
                   ram[32'h000D_A00C >> 2][15:0], pc_last);
        end
        32'h000D_8890: begin
          idestep_n = idestep_n + 1;
          $display("IDESTEP IPL attempt    cyc=%0d rc=%04x secA=%02x", tb_cycle,
                   ram[32'h000D_A060 >> 2][15:0], ram_byte(32'h000D_A00A));
        end
        default: ;
      endcase
    end
  end

  // Ports 0x0640-0x064F are the IDE task file; 0x074C is the soft-reset control register (BANK3@0x9132).
  localparam integer TF_MAX  = 96;
  localparam integer TF_LINE = 400;
  reg [31:0] tf_pc   [0:TF_MAX-1];
  reg [15:0] tf_port [0:TF_MAX-1];
  reg [7:0]  tf_val  [0:TF_MAX-1];
  integer    tf_cnt  [0:TF_MAX-1];
  integer    tf_n = 0;
  integer    tf_lines = 0;
  always @(posedge clk_sys) begin
    integer k, slot;
    reg [7:0] v;
    if ((dut.iobus.state == pc9821_ports_pkg::S_BYTE) &&
        (((dut.iobus.port_addr >= 16'h0640) && (dut.iobus.port_addr <= 16'h064F)) ||
         (dut.iobus.port_addr == 16'h074C))) begin
      slot = -1;
      for (k = 0; k < tf_n; k = k + 1)
        if ((tf_pc[k] == pc_now) && (tf_port[k] == dut.iobus.port_addr)) slot = k;
      if ((slot < 0) && (tf_n < TF_MAX)) begin
        slot = tf_n;
        tf_n = tf_n + 1;
        tf_pc[slot] = pc_now;
        tf_port[slot] = dut.iobus.port_addr;
        tf_val[slot] = 8'hxx;
        tf_cnt[slot] = 0;
      end
      if (slot >= 0) begin
        v = dut.iobus.request_write ? dut.iobus.device_io_din : dut.iobus.lane_rdata;
        tf_cnt[slot] = tf_cnt[slot] + 1;
        if (v !== tf_val[slot]) begin
          tf_val[slot] = v;
          if (tf_lines < TF_LINE) begin
            tf_lines = tf_lines + 1;
            $display("IDETASK cyc=%0d %s port=%04x val=%02x pc=%08x n=%0d", tb_cycle,
                     dut.iobus.request_write ? "wr" : "rd", dut.iobus.port_addr, v, pc_now,
                     tf_cnt[slot]);
          end
        end
      end
    end
  end

  localparam integer FDCTRACE_MAX = 1200;
  integer    fdc_n = 0;
  reg [15:0] fdc_port = 16'hFFFF;
  reg        fdc_last_wr = 1'b0;
  reg [7:0]  fdc_last_val = 8'hxx;
  integer    fdc_rep = 0;
  always @(posedge clk_sys) begin
    if (dut.iobus.state == pc9821_ports_pkg::S_BYTE) begin
      if ((dut.iobus.port_addr == 16'h0090) ||
          (dut.iobus.port_addr == 16'h0092) ||
          (dut.iobus.port_addr == 16'h0094)) begin
        reg [7:0] b;
        b = dut.iobus.request_write ? dut.iobus.lane_wdata : dut.iobus.lane_rdata;
        if ((dut.iobus.port_addr == fdc_port) &&
            (dut.iobus.request_write == fdc_last_wr) && (b == fdc_last_val)) begin
          fdc_rep = fdc_rep + 1;
        end else begin
          if ((fdc_n < FDCTRACE_MAX) && (fdc_rep > 1))
            $display("FDCTRACE cyc=%0d (previous access repeated %0d more times)", tb_cycle,
                     fdc_rep - 1);
          fdc_n = fdc_n + 1;
          fdc_port = dut.iobus.port_addr;
          fdc_last_wr = dut.iobus.request_write;
          fdc_last_val = b;
          fdc_rep = 1;
          if (fdc_n <= FDCTRACE_MAX)
            $display("FDCTRACE cyc=%0d %s port=%04x data=%02x pc=%08x fdc=%b irq=%b st=%0d", tb_cycle,
                     dut.iobus.request_write ? "wr" : "rd", dut.iobus.port_addr, b, pc_now,
                     dut.iobus.fdc.pend, dut.iobus.fdc.irq, dut.iobus.fdc.st);
        end
      end
    end
  end

  localparam integer FDCCMD_MAX = 400;
  integer fdc_cmd_n = 0;
  always @(posedge clk_sys) begin
    if ((dut.iobus.state == pc9821_ports_pkg::S_BYTE) && (dut.iobus.port_addr == 16'h0092) &&
        dut.iobus.request_write) begin
      fdc_cmd_n = fdc_cmd_n + 1;
      if (fdc_cmd_n <= FDCCMD_MAX)
        $display("FDCCMD cyc=%0d wr data=%02x pc=%08x fdc=%b irq=%b st=%0d", tb_cycle,
                 dut.iobus.lane_wdata, pc_now, dut.iobus.fdc.pend, dut.iobus.fdc.irq,
                 dut.iobus.fdc.st);
    end
  end

  // IDEPOLL: the guest's poll is BANK7@0xFF23F (`mov al,[bx]` with an I/O-wait per iteration).
  localparam integer PROG_DIV = 2_000_000;
  integer      prog_tick = 0;
  integer      prog_n    = 0;
  reg [31:0]   prog_pc_idx = 32'd0;
  integer      idepoll_n = 0;
  integer      idepoll_lines = 0;
  reg          ivt13_dumped = 1'b0;
  reg [31:0]   idepoll_addr = 32'hFFFF_FFFF;
  reg [7:0]    idepoll_val  = 8'h00;
  reg [7:0]    idepoll_dh   = 8'hFF;
  always @(posedge clk_sys) begin
    if (handoff_seen) begin
      if (prog_tick >= PROG_DIV - 1) begin
        prog_tick = 0;
        if (prog_n < 200) begin
          prog_n = prog_n + 1;
          $display("PROGRESS cyc=%0d pc=%08x retired=%0d per=%0dk cs=%04x eip=%08x top_bank=%0d artic=%06x ram55E=%02x ram642=%02x",
                   tb_cycle, pc_now, pc_idx - prog_pc_idx, PROG_DIV / 1000, cpu_cs, cpu_eip,
                   dut.iobus.top_bank, dut.iobus.artic_cnt[23:0],
                   ram_byte(32'h0000_055E), ram_byte(32'h0000_0642));
        end
        prog_pc_idx = pc_idx;
      end else begin
        prog_tick = prog_tick + 1;
      end
    end
    if ((pc_now >= 32'h000F_F243) && (pc_now <= 32'h000F_F251)) begin
      reg [31:0] pa;
      pa = dut.cpu.seg_unit.desc_cache[3].base + {16'd0, dut.cpu.data_unit_inst.ebx[15:0]};
      idepoll_n = idepoll_n + 1;
      if (!ivt13_dumped) begin
        ivt13_dumped = 1'b1;
        $display("IDEPOLL IVT 0x13 = %04x:%04x (handler phys %08x) at cyc=%0d",
                 ram[32'h0000_004C >> 2][31:16], ram[32'h0000_004C >> 2][15:0],
                 ({16'd0, ram[32'h0000_004C >> 2][31:16]} << 4) +
                 {16'd0, ram[32'h0000_004C >> 2][15:0]}, tb_cycle);
      end
      if (((pa != idepoll_addr) || (ram_byte(pa) != idepoll_val) ||
           (dut.cpu.data_unit_inst.edx[15:8] != idepoll_dh)) && (idepoll_lines < 32)) begin
        idepoll_lines = idepoll_lines + 1;
        idepoll_addr = pa;
        idepoll_val  = ram_byte(pa);
        idepoll_dh   = dut.cpu.data_unit_inst.edx[15:8];
        $display("IDEPOLL cyc=%0d pc=%08x ds=%08x bx=%04x want=%02x have=%02x retries_left=%02x n=%0d",
                 tb_cycle, pc_now, dut.cpu.seg_unit.desc_cache[3].base,
                 dut.cpu.data_unit_inst.ebx[15:0], dut.cpu.data_unit_inst.eax[15:8],
                 ram_byte(pa), dut.cpu.data_unit_inst.edx[15:8], idepoll_n);
      end
    end
  end

  //   CAL BITS    the guest reader BANK7@0x5D3D reads bit 0 of port 0x33 first (`shr al,1` / `rcr ah,1`)
  integer      cal_trace_at  = -1;
  reg          cal_trace_en  = 1'b0;
  integer      cal_entry_n   = 0;
  reg [47:0]   cal_bits      = 48'h0;
  integer      cal_bitn      = 0;
  integer      cal_group_n   = 0;
  integer      cal_group_shown = 0;
  reg [63:0]   cal_rd_cyc    = 64'd0;
  reg [31:0]   cal_es        = 32'h0;
  reg [15:0]   cal_bx        = 16'h0;
  reg [7:0]    cal_lane      = 8'h00;
  reg [7:0]    cal_cdat_see  = 8'h00;
  reg [15:0]   cal_rd_port   = 16'h0;
  integer      cal_wire_bad  = 0;
  localparam integer CAL_PC_N = 32;
  reg [31:0]   cal_pc        [0:CAL_PC_N-1];
  integer      cal_pc_idx    = 0;
  integer      cal_pc_hit    = 0;
  localparam integer CAL_RET_N = 8;
  reg [31:0]   cal_ret       [0:CAL_RET_N-1];
  integer      cal_ret_n     = 0;
  integer      cal_ret_cnt   [0:CAL_RET_N-1];
  integer      cal_gap_min   = 0;
  integer      cal_gap_max   = 0;
  longint      cal_gap_sum   = 0;
  integer      cal_gap_n     = 0;
  reg [63:0]   cal_prev_cyc  = 64'd0;
  always @(posedge clk_sys) begin
    integer i, seen;
    if (!cal_trace_en && (cal_trace_at >= 0) && (tb_cycle >= cal_trace_at)) cal_trace_en <= 1'b1;
    if (cal_trace_en) begin
      if (pc_now != pc_last) begin
        if (!(pc_now >= 32'h000F_D800 && pc_now <= 32'h000F_DEFF)) begin
          cal_pc[cal_pc_idx % CAL_PC_N] = pc_now;
          cal_pc_idx = cal_pc_idx + 1;
          cal_pc_hit = cal_pc_hit + 1;
        end
      end
      if ((pc_now == 32'h000F_DD00) && (pc_now != pc_last)) begin
        reg [31:0] ssb, ret_pc;
        reg [15:0] sp;
        reg [31:0] gap;
        ssb = dut.cpu.seg_unit.desc_cache[2].base;
        sp  = dut.cpu.data_unit_inst.esp[15:0];
        ret_pc = ({16'd0, ram[((ssb + sp + 32'd2) >> 2)][15:0]} << 4) +
                 {16'd0, ram[((ssb + sp) >> 2)][15:0]};
        seen = -1;
        for (i = 0; i < cal_ret_n; i = i + 1)
          if (cal_ret[i] == ret_pc) seen = i;
        if (seen >= 0) cal_ret_cnt[seen] = cal_ret_cnt[seen] + 1;
        else if (cal_ret_n < CAL_RET_N) begin
          cal_ret[cal_ret_n]     = ret_pc;
          cal_ret_cnt[cal_ret_n] = 1;
          cal_ret_n = cal_ret_n + 1;
        end
        cal_entry_n = cal_entry_n + 1;
        if (cal_prev_cyc != 64'd0) begin
          gap = 32'(tb_cycle - cal_prev_cyc);
          if ((cal_gap_n == 0) || (32'(gap) < cal_gap_min)) cal_gap_min = 32'(gap);
          if (32'(gap) > cal_gap_max) cal_gap_max = 32'(gap);
          cal_gap_sum = cal_gap_sum + longint'(gap);
          cal_gap_n   = cal_gap_n + 1;
        end
        cal_prev_cyc = tb_cycle;
        cal_es = dut.cpu.seg_unit.desc_cache[0].base;
        cal_bx = dut.cpu.data_unit_inst.ebx[15:0];
      end
      // the firmware's `in al,0x33` (BANK7@0x5D3D) is recorded by the IO ring as `r0000`, so the trigger is the pc range
      if (dut.device_io_rd && (pc_now >= 32'h000F_D800) && (pc_now <= 32'h000F_DEFF)) begin
        if ((tb_cycle - cal_rd_cyc) > 64'd400 && cal_bitn != 0) begin
          if (cal_bitn >= 40) begin
            cal_group_n = cal_group_n + 1;
            if (cal_group_shown < 4) begin
              cal_group_shown = cal_group_shown + 1;
              $display("CAL BITS #%0d cyc=%0d n=%0d es=%04x bx=%04x sec=%02x min=%02x hour=%02x day=%02x mon=%02x year=%02x | model sec=%02x mon=%02x year=%02x mode=%02x shifting=%0d port=%04x",
                       cal_group_n, tb_cycle, cal_bitn, cal_es[19:4], cal_bx,
                       cal_bits[7:0], cal_bits[15:8], cal_bits[23:16],
                       cal_bits[31:24], cal_bits[39:32], cal_bits[47:40],
                       dut.calendar.c_sec, dut.calendar.c_month, dut.calendar.c_year,
                       dut.calendar.mode_reg, dut.calendar.shifting, cal_rd_port);
            end
          end
          cal_bitn = 0;
          cal_bits = 48'h0;
        end
        cal_rd_cyc   = {32'd0, tb_cycle};
        cal_lane     = dut.iobus.lane_rdata;
        cal_cdat_see = {7'b0, dut.calendar.cdat};
        cal_rd_port  = dut.device_io_addr;
        if (cal_lane[0] !== cal_cdat_see[0]) cal_wire_bad = cal_wire_bad + 1;
        if (cal_bitn < 48) cal_bits[cal_bitn] = cal_lane[0];
        cal_bitn = cal_bitn + 1;
      end
    end
  end

  localparam integer PC_SAMP      = 64;
  localparam integer PC_SAMP_DIV  = 1000;
  reg [31:0] pc_samp      [0:PC_SAMP-1];
  reg [3:0]  pc_samp_bank [0:PC_SAMP-1];
  integer    pc_samp_idx  = 0;
  integer    pc_samp_n    = 0;
  integer    pc_samp_clk  = 0;
  always @(posedge clk_sys) begin
    if (pc_samp_clk >= PC_SAMP_DIV - 1) begin
      pc_samp_clk = 0;
      pc_samp[pc_samp_idx]      = pc_now;
      pc_samp_bank[pc_samp_idx] = dut.iobus.top_bank;
      pc_samp_idx = (pc_samp_idx + 1) % PC_SAMP;
      if (pc_samp_n < PC_SAMP) pc_samp_n = pc_samp_n + 1;
    end else begin
      pc_samp_clk = pc_samp_clk + 1;
    end
  end

  function automatic [31:0] tb_bank_offset(input [3:0] state);
    case (state)
      4'd0: tb_bank_offset = 32'h0003_1000;
      4'd1: tb_bank_offset = 32'h0003_9000;
      4'd2: tb_bank_offset = 32'h0004_1000;
      4'd3: tb_bank_offset = 32'h0007_0000;
      4'd4: tb_bank_offset = 32'h0000_0000;
      4'd5: tb_bank_offset = 32'h0001_0000;
      4'd6: tb_bank_offset = 32'h0001_8000;
      4'd7: tb_bank_offset = 32'h0002_0000;
      4'd8: tb_bank_offset = 32'h0000_0000;
      4'd9: tb_bank_offset = 32'h0002_0000;
      default: tb_bank_offset = 32'h0000_0000;
    endcase
  endfunction

  task automatic dump_pc_samples;
    integer k, p, distinct, j, dup;
    reg [31:0] v;
    reg [31:0] base;
    reg [7:0]  b;
    begin
      distinct = 0;
      for (k = 0; k < pc_samp_n; k = k + 1) begin
        p = (pc_samp_idx - pc_samp_n + k + PC_SAMP*2) % PC_SAMP;
        v = pc_samp[p];
        dup = 0;
        for (j = 0; j < k; j = j + 1)
          if (pc_samp[(pc_samp_idx - pc_samp_n + j + PC_SAMP*2) % PC_SAMP] == v)
            dup = 1;
        if (!dup) distinct = distinct + 1;
      end
      $display("PC SAMPLES (timer, every %0d cycles, at cyc=%0d, oldest first, %0d entries, %0d distinct):",
               PC_SAMP_DIV, tb_cycle, pc_samp_n, distinct);
      for (k = 0; k < pc_samp_n; k = k + 1) begin
        p = (pc_samp_idx - pc_samp_n + k + PC_SAMP*2) % PC_SAMP;
        $write("  %08x/b%0d", pc_samp[p], pc_samp_bank[p]);
        if ((k+1) % 8 == 0) $write("\n");
      end
      $write("\n");
      $display("FETCH WORD top_bank=%0d pack_off=%06x base=%08x",
               dut.iobus.top_bank, tb_bank_offset(dut.iobus.top_bank),
               32'h0200_0000 + tb_bank_offset(dut.iobus.top_bank));
      base = 32'h0200_0000 + tb_bank_offset(dut.iobus.top_bank) + 32'h4110;
      $write("  bytes 0xFC110..0xFC12F:");
      for (k = 0; k < 32; k = k + 1) begin
        if (k % 16 == 0) $write("\n    %05x:", 32'h000FC110 + k);
        b = ram[(base + k) >> 2] >> (((base + k) % 4) * 8);
        $write(" %02x", b);
      end
      $write("\n");
    end
  endtask

  task automatic dump_cal_trace;
    integer i, n;
    begin
      if (!cal_trace_en) begin
        $display("CAL TRACE: off (pass +CAL_TRACE=<cycle> to arm it)");
        return;
      end
      $display("CAL ENTRIES entries=%0d wire_mismatch=%0d groups=%0d (last group n=%0d)",
               cal_entry_n, cal_wire_bad, cal_group_n, cal_bitn);
      for (i = 0; i < cal_ret_n; i = i + 1)
        $display("CAL CALLER ret=%08x hits=%0d bytes=%02x%02x%02x%02x%02x%02x%02x%02x",
                 cal_ret[i], cal_ret_cnt[i],
                 ram_byte(cal_ret[i] - 32'd6), ram_byte(cal_ret[i] - 32'd5),
                 ram_byte(cal_ret[i] - 32'd4), ram_byte(cal_ret[i] - 32'd3),
                 ram_byte(cal_ret[i] - 32'd2), ram_byte(cal_ret[i] - 32'd1),
                 ram_byte(cal_ret[i]), ram_byte(cal_ret[i] + 32'd1));
      if (cal_gap_n != 0)
        $display("CAL CALLER spacing cycles: min=%0d max=%0d mean=%0d over %0d",
                 cal_gap_min, cal_gap_max, cal_gap_sum / cal_gap_n, cal_gap_n);
      $write("CAL BUFRAM %04x:%04x:", cal_es[19:4], cal_bx);
      for (i = 0; i < 8; i = i + 1) $write(" %02x", ram_byte(cal_es + {16'd0, cal_bx} + i));
      $write("\n");
      n = (cal_pc_idx < CAL_PC_N) ? cal_pc_idx : CAL_PC_N;
      $display("CAL OUTSIDE distinct=%0d (last %0d, oldest first)", cal_pc_hit, n);
      for (i = 0; i < n; i = i + 1)
        $display("  %08x", cal_pc[(cal_pc_idx - n + i + CAL_PC_N*2) % CAL_PC_N]);
    end
  endtask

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
      $display("TIMEOUT CPUSTATE halted=%0d", dut.cpu.halted);
      $display("Z486 STALL stall=%0d mem=%0d wio=%0d fast=%0d x87=%0d invlpg=%0d servicing=%0d busy=%0d req=%0d accepted=%0d uc_active=%0d uc_busreq=%0d",
               dut.cpu.stall, dut.cpu.stall_mem,
               dut.cpu.stall_wio, dut.cpu.stall_fast_store,
               dut.cpu.stall_x87_direct, dut.cpu.stall_invlpg,
               dut.cpu.mem_servicing, dut.cpu.mem_block_busy,
               dut.cpu.mem_req_current, dut.cpu.mem_accepted,
               dut.cpu.uc_active, dut.cpu.uc_busreq);
      $display("TIMEOUT MEMHS cpu_mem_valid=%0d mem_ready=%0d resp_valid=%0d z_valid=%0d z_io=%0d z_addr=%08x line_read=%0d",
               dut.cpu_mem_valid, dut.mem_cpu_ready, dut.mem_cpu_resp_valid,
               dut.z_valid, dut.z_io, {dut.z_addr, 2'b00}, dut.z_line_read);
      $display("TIMEOUT MEMROUTE mvalid=%0d mready=%0d mresp=%0d loader=%0d gvsel=%0d mapacc=%0d rt_wr=%0d rt_rd=%0d rt_left=%0d",
               dut.memory.mem_valid, dut.memory.mem_ready, dut.memory.mem_resp_valid,
               dut.memory.loader_owns, dut.memory.gvram_select, dut.memory.map_accepted,
               dut.memory.rt_wr, dut.memory.rt_rd, dut.memory.rt_left);
      $display("TIMEOUT ZCPU mblock_busy=%0d mreq=%0d macc=%0d mserv=%0d icache_state=%0d icache_line=%0d icache_resp=%0d",
               dut.cpu.mem_block_busy, dut.cpu.mem_req_current, dut.cpu.mem_accepted,
               dut.cpu.mem_servicing, dut.cpu.memory_inst.cache_unit_inst.icache_inst.state,
               dut.cpu.memory_inst.cache_unit_inst.icache_inst.fill_line,
               dut.cpu.memory_inst.cache_unit_inst.icache_inst.cpu_resp_valid);
      $display("TIMEOUT MEMREQ mwrite=%0d mburst=%0d owed=%0d rda=%0d bacc=%0d beat=%0d hdone=%0d",
               dut.memory.mem_write, dut.memory.mem_burstcount,
               dut.memory.rt_owed, dut.memory.read_accept, dut.memory.backend_accept,
               dut.memory.resp_beat, dut.memory.head_done);
      $display("TIMEOUT MAPCPU mvalid=%0d mready=%0d map_valid=%0d map_ready=%0d cpu_valid=%0d local=%0d oor=%0d fwblk=%0d",
               dut.memory.mem_valid, dut.memory.mem_ready, dut.memory.map_valid,
               dut.memory.map_ready, dut.memory.mapper.cpu_valid,
               dut.memory.mapper.local_accept, dut.memory.mapper.out_of_range,
               dut.memory.mapper.fw_write_blocked);
      $display("TIMEOUT PGU state=%0d wr=%0d lin=%08x willpost=%0d dlygrace=%0d wrwait=%0d cantr=%0d tlbhit=%0d tlbdirty=%0d dirtyok=%0d livev=%0d liveposts=%0d fastpend=%0d crossing=%0d off=%0d",
               dut.cpu.paging_inst.state, dut.cpu.paging_inst.req_is_write,
               dut.cpu.paging_inst.req_linear, dut.cpu.paging_inst.write_will_post,
               dut.cpu.paging_inst.mem_write_dly_grace, dut.cpu.paging_inst.mem_write_wait,
               dut.cpu.paging_inst.req_can_translate, dut.cpu.paging_inst.tlb_hit,
               dut.cpu.paging_inst.tlb_dirty, dut.cpu.paging_inst.req_tlb_dirty_ok,
               dut.cpu.paging_inst.live_valid, dut.cpu.paging_inst.live_store_posts,
               dut.cpu.paging_inst.fast_path_pending, dut.cpu.paging_inst.req_crossing,
               dut.cpu.paging_inst.req_offset);
      $display("TIMEOUT PGREQ dca=%0d dccand=%0d canacc=%0d dcready=%0d mreqcur=%0d macc=%0d mserv=%0d walkreq=%0d walkdone=%0d expost=%0d",
               dut.cpu.paging_inst.dcache_req_accepted, dut.cpu.paging_inst.req_mem_dcache_candidate,
               dut.cpu.paging_inst.req_can_translate,
               dut.cpu.memory_inst.cache_unit_inst.dcache_inst.cpu_ready,
               dut.cpu.mem_req_current, dut.cpu.mem_accepted, dut.cpu.mem_servicing,
               dut.cpu.paging_inst.walk_request, dut.cpu.paging_inst.walk_done,
               dut.cpu.paging_inst.req_mem_posted_done);
      $display("TIMEOUT DCACHE state=%0d stqcnt=%0d stqdrain=%0d drainblock=%0d mvld=%0d mw=%0d mem_busy=%0d ready_r=%0d",
               dut.cpu.memory_inst.cache_unit_inst.dcache_inst.state, dut.cpu.memory_inst.cache_unit_inst.dcache_inst.storeq_count,
               dut.cpu.memory_inst.cache_unit_inst.dcache_inst.storeq_draining,
               dut.cpu.memory_inst.cache_unit_inst.dcache_inst.drain_block_state,
               dut.cpu.memory_inst.cache_unit_inst.dcache_inst.mem_valid_r,
               dut.cpu.memory_inst.cache_unit_inst.dcache_inst.mem_write_r,
               dut.cpu.memory_inst.cache_unit_inst.dcache_inst.mem_busy,
               dut.cpu.memory_inst.cache_unit_inst.dcache_inst.ready_r);
      $display("TIMEOUT EXT extv=%0d extsrc=%0d extwr=%0d extdca=%0d mem_ready=%0d",
               dut.cpu.memory_inst.ext_valid_r, dut.cpu.memory_inst.bus_unit_inst.ext_src_r,
               dut.cpu.memory_inst.bus_unit_inst.ext_write_r, dut.cpu.memory_inst.bus_unit_inst.ext_dcache_accept,
               dut.cpu.memory_inst.ready);
      $display("TIMEOUT CG code=%04x jis=%0d rd_hold=%0d fnt_act=%0d fnt_step=%0d base=%05x jis_base=%05x wk_act=%0d wk_state=%0d wk_req=%0d font_req=%0d font_left=%0d mem1_valid=%0d mem1_ready=%0d mem1_resp=%0d",
               dut.u_cg.cg_code, dut.u_cg.cg_jis, dut.u_cg.cg_rd_hold, dut.u_cg.fnt_act, dut.u_cg.fnt_step,
               dut.u_cg.fnt_base_r, dut.u_cg.cg_jis_base, dut.u_cg.wk_act, dut.u_cg.wk_state, dut.u_cg.wk_req,
               dut.font_req, dut.memory.font_left, dut.ext_mem1_valid, dut.ext_mem1_ready, dut.ext_mem1_resp_valid);
      $display("TIMEOUT FABRIC z_valid=%0d z_ready=%0d z_resp=%0d z_wr=%0d z_io=%0d z_addr=%08x | reqv=%0d acc=%0d comp=%0d vga=%0d isio=%0d isinta=%0d | extv=%0d extsrc=%0d dirpend=%0d dcpupend=%0d dcrdpend=%0d icrdpend=%0d | gv(tcr=%0d own=%0d ownplain=%0d st=%0d rdy=%0d rsp=%0d)",
               dut.cpu.memory_inst.valid, dut.cpu.memory_inst.ready,
               dut.cpu.memory_inst.resp_valid, dut.cpu.memory_inst.write,
               dut.cpu.memory_inst.io, {dut.cpu.memory_inst.addr, 2'b00},
               dut.cpu.memory_inst.dcache_req_valid, dut.cpu.memory_inst.dcache_req_accepted,
               dut.cpu.memory_inst.dcache_req_complete, dut.cpu.memory_inst.dcache_req_is_vga_mem,
               dut.cpu.memory_inst.dcache_req_is_io, dut.cpu.memory_inst.dcache_req_is_inta,
               dut.cpu.memory_inst.ext_valid_r, dut.cpu.memory_inst.bus_unit_inst.ext_src_r,
               dut.cpu.memory_inst.direct_rd_pending, dut.cpu.memory_inst.cache_unit_inst.dcache_cpu_rd_pending,
               dut.cpu.memory_inst.bus_unit_inst.dcache_rd_pending, dut.cpu.memory_inst.bus_unit_inst.icache_rd_pending,
               dut.memory.u_gvram_arb.grcg_tcr_gate, dut.memory.u_gvram_arb.cc_owns_grcg,
               dut.memory.u_gvram_arb.cc_owns_plain, dut.memory.u_grcg.gstate,
               dut.memory.u_grcg.cpu_ready, dut.memory.u_grcg.cpu_resp_valid);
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

  localparam IO_HIST = 24;
  reg [15:0] io_hist_addr [0:IO_HIST-1];
  reg [7:0]  io_hist_data [0:IO_HIST-1];
  reg        io_hist_wr   [0:IO_HIST-1];
  integer    io_hist_idx = 0;
  integer    io_hist_n   = 0;
  always @(posedge clk_sys) begin
    if (dut.device_io_wr || dut.device_io_rd) begin
      io_hist_addr[io_hist_idx] = dut.device_io_addr;
      io_hist_data[io_hist_idx] = dut.device_io_din;
      io_hist_wr[io_hist_idx]   = dut.device_io_wr;
      io_hist_idx = (io_hist_idx + 1) % IO_HIST;
      if (io_hist_n < IO_HIST) io_hist_n = io_hist_n + 1;
    end
  end

  reg [15:0] io_ring_port [0:23];
  reg        io_ring_wr   [0:23];
  reg [3:0]  io_ring_idx  = 0;
  integer    io_ring_n    = 0;
  always @(posedge clk_sys) begin
    if (dut.device_io_rd | dut.device_io_wr) begin
      io_ring_port[io_ring_idx] = dut.device_io_addr;
      io_ring_wr[io_ring_idx]   = dut.device_io_wr;
      io_ring_idx = (io_ring_idx + 1) % 24;
      if (io_ring_n < 24) io_ring_n = io_ring_n + 1;
    end
  end

  reg        bsd_trace_en  = 1'b0;
  reg        fast_trace_on = 1'b0;
  reg [7:0]  fast_trace_n  = 8'd0;
  reg        fast_seen     = 1'b0;
  integer    fast_risk_n   = 0;
  initial begin
    if ($test$plusargs("BOOTSTALL_TRACE")) bsd_trace_en = 1'b1;
  end
  always @(posedge clk_sys) begin
    if (bsd_trace_en && !fast_seen && pc_now == 32'h000F_A641) begin
      fast_seen     <= 1'b1;
      fast_trace_on <= 1'b1;
      $display("FASTSTART cyc=%0d", tb_cycle);
    end
    if (fast_trace_on) begin
      $display("FAST c=%0d pc=%08x | z(v=%b rdy=%b resp=%b wr=%b io=%b addr=%08x) | req(v=%b acc=%b comp=%b vga=%b wr=%b isio=%b isinta=%b) | ext(v=%b src=%0d write=%b dirpend=%b dpupend=%b) | pg(st=%0d fastpend=%b serv=%b uc=%b busreq=%b) | dc(st=%0d ready=%b resp=%b mvld=%b) | gv(tcr=%b own=%b ownplain=%b st=%0d rdy=%b rsp=%b)",
        tb_cycle, pc_now,
        dut.cpu.memory_inst.valid, dut.cpu.memory_inst.ready, dut.cpu.memory_inst.resp_valid,
        dut.cpu.memory_inst.write, dut.cpu.memory_inst.io,
        {dut.cpu.memory_inst.addr, 2'b00},
        dut.cpu.memory_inst.dcache_req_valid, dut.cpu.memory_inst.dcache_req_accepted,
        dut.cpu.memory_inst.dcache_req_complete, dut.cpu.memory_inst.dcache_req_is_vga_mem,
        dut.cpu.memory_inst.dcache_req_write, dut.cpu.memory_inst.dcache_req_is_io,
        dut.cpu.memory_inst.dcache_req_is_inta,
        dut.cpu.memory_inst.ext_valid_r, dut.cpu.memory_inst.bus_unit_inst.ext_src_r,
        dut.cpu.memory_inst.bus_unit_inst.ext_write_r, dut.cpu.memory_inst.direct_rd_pending,
        dut.cpu.memory_inst.cache_unit_inst.dcache_cpu_rd_pending,
        dut.cpu.paging_inst.state, dut.cpu.paging_inst.fast_path_pending,
        dut.cpu.mem_servicing, dut.cpu.uc_active, dut.cpu.uc_busreq,
        dut.cpu.memory_inst.cache_unit_inst.dcache_inst.state, dut.cpu.memory_inst.cache_unit_inst.dcache_inst.ready_r,
        dut.cpu.memory_inst.cache_unit_inst.dcache_inst.cpu_resp_valid,
        dut.cpu.memory_inst.cache_unit_inst.dcache_inst.mem_valid_r,
        dut.memory.u_gvram_arb.grcg_tcr_gate, dut.memory.u_gvram_arb.cc_owns_grcg,
        dut.memory.u_gvram_arb.cc_owns_plain, dut.memory.u_grcg.gstate,
        dut.memory.u_grcg.cpu_ready, dut.memory.u_grcg.cpu_resp_valid);
      fast_trace_n <= fast_trace_n + 8'd1;
      if (fast_trace_n == 8'd80) fast_trace_on <= 1'b0;
    end
    if (dut.cpu.memory_inst.dcache_req_accepted &&
        dut.cpu.memory_inst.dcache_req_complete &&
        !dut.cpu.memory_inst.dcache_req_write &&
        dut.cpu.memory_inst.dcache_req_is_vga_mem && fast_risk_n < 24) begin
      fast_risk_n = fast_risk_n + 1;
      $display("FASTRISK cyc=%0d pc=%08x extv=%b ready=%b resp=%b fastpend=%b",
        tb_cycle, pc_now, dut.cpu.memory_inst.ext_valid_r, dut.cpu.memory_inst.ready,
        dut.cpu.memory_inst.resp_valid, dut.cpu.paging_inst.fast_path_pending);
    end
  end

  reg saw_ipl;
  always @(posedge clk_sys) if (cpu_cs == 16'h1FC0) saw_ipl <= 1'b1;
  // registered-drive mask 0x5BA (BANK3@0x0A96 `or [0x5ba],1<<slot`), DISK_EQUIP's IDE byte 0x55D
  // (BANK3@0x0DC0) and the 0x457 byte (BANK3@0x0E1C), plus the commands written at bank 1.
  integer bank1_cmds = 0;
  reg     ipl_reported = 1'b0;
  always @(posedge clk_sys) begin
    if (dut.device_io_wr && dut.device_io_addr == 16'h064E && dut.ata.channel_reg[0])
      bank1_cmds = bank1_cmds + 1;
    if (saw_ipl && !ipl_reported) begin
      ipl_reported <= 1'b1;
      $display("IDE REGISTERED at IPL cyc=%0d: 0x5BA=%02x 0x55D=%02x 0x457=%02x bank-1 commands=%0d",
               tb_cycle, ram_byte(32'h0000_05BA), ram_byte(32'h0000_055D),
               ram_byte(32'h0000_0457), bank1_cmds);
    end
  end

  // The BIOS far-calls D800:000C (pointer BANK6@0x5659-0x565F, call BANK6@0x5698 = 0xF5698) and the option-ROM scan (BANK7@0x7EA3 -> 0x7F24 -> 0xF560:0x1E).
  reg        rom_call_seen = 1'b0;
  reg        rom_call_open = 1'b0;
  reg [31:0] rom_call_pc = 32'd0;
  reg [63:0] rom_call_cycle = 64'd0;
  always @(posedge clk_sys) begin
    if (!rom_call_seen && pc_now >= 32'h000D_8000 && pc_now <= 32'h000D_9FFF) begin
      rom_call_seen  <= 1'b1;
      rom_call_open  <= dut.iobus.rom_gate_ide;
      rom_call_pc    <= pc_now;
      rom_call_cycle <= tb_cycle;
      $display("ROM CALL at pc=%08x cyc=%0d window=%0s d8=%02x top_bank=%0d",
               pc_now, tb_cycle, dut.iobus.rom_gate_ide ? "open" : "CLOSED",
               dut.iobus.pci_d8_select, dut.iobus.top_bank);
    end
  end

  reg [7:0] ata_cmd_hist [0:15];
  reg [7:0] ata_cmd_scnt [0:15];
  reg [7:0] ata_cmd_head [0:15];
  integer   ata_cmd_idx = 0;
  integer   ata_cmd_n   = 0;
  integer   ata_dev1_log = 0;
  always @(posedge clk_sys) begin
    if (dut.device_io_wr && dut.device_io_addr == 16'h064E && ata_dev1_log < 64) begin
      $display("ATA CMD %02x bank=%02x head=%02x cnt=%02x cyl=%02x%02x sec=%02x cyc=%0d",
               dut.device_io_din, dut.ata.channel_reg, dut.ata.drive_head, dut.ata.sector_count,
               dut.ata.cylinder_high, dut.ata.cylinder_low, dut.ata.sector_number, tb_cycle);
      ata_dev1_log = ata_dev1_log + 1;
    end
    if (dut.device_io_wr && dut.device_io_addr == 16'h064E) begin
      ata_cmd_hist[ata_cmd_idx] = dut.device_io_din;
      ata_cmd_scnt[ata_cmd_idx] = dut.ata.sector_count;
      ata_cmd_head[ata_cmd_idx] = dut.ata.drive_head;
      ata_cmd_idx = (ata_cmd_idx + 1) % 16;
      if (ata_cmd_n < 16) ata_cmd_n = ata_cmd_n + 1;
    end
  end

  reg [23:0] fb [0:255999];
  integer fb_i;
  initial for (fb_i = 0; fb_i < 256000; fb_i = fb_i + 1) fb[fb_i] = 24'h000000;

  task automatic dump_tram_text;
    integer row, col;
    reg [7:0] ch;
    begin
      $display("TRAM TEXT (80x25, chars at even addresses):");
      for (row = 0; row < 25; row = row + 1) begin
        $write("  %0d| ", row);
        for (col = 0; col < 80; col = col + 1) begin
          ch = dut.u_crtc.u_text_mem.u_tram.ram[row * 160 + col * 2];
          if (ch >= 8'h20 && ch < 8'h7F) $write("%c", ch);
          else if (ch == 8'h00) $write(" ");
          else $write(".");
        end
        $write("\n");
      end
    end
  endtask

`ifdef USERDISK_CD
  reg [2:0] cdmon_st = 3'd0;
  int unsigned tram_every = 0;
  initial void'($value$plusargs("TRAM_EVERY=%d", tram_every));
  longint unsigned state_at = 0;
  initial void'($value$plusargs("STATE_AT=%d", state_at));
  always @(posedge clk_sys) begin
    cdmon_st <= dut.g_cdrom.atapi.st;
    if (dut.device_io_wr && dut.device_io_addr == 16'h064E && dut.g_cdrom.atapi.bank1)
      $display("CDMON CMD %02x drhd=%02x dev1=%0d nien=%0d cyc=%0d", dut.device_io_din,
               dut.g_cdrom.atapi.drhd, dut.g_cdrom.atapi.dev1, dut.g_cdrom.atapi.nien, tb_cycle);
    if (dut.g_cdrom.atapi.exec_go)
      $display("CDMON CDB %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x (cmd %02x) cyc=%0d",
               dut.g_cdrom.atapi.cdb[0], dut.g_cdrom.atapi.cdb[1], dut.g_cdrom.atapi.cdb[2],
               dut.g_cdrom.atapi.cdb[3], dut.g_cdrom.atapi.cdb[4], dut.g_cdrom.atapi.cdb[5],
               dut.g_cdrom.atapi.cdb[6], dut.g_cdrom.atapi.cdb[7], dut.g_cdrom.atapi.cdb[8],
               dut.g_cdrom.atapi.cdb[9], dut.g_cdrom.atapi.cdb[10], dut.g_cdrom.atapi.cdb[11],
               dut.g_cdrom.atapi.cmd, tb_cycle);
    if (dut.g_cdrom.atapi.st != cdmon_st && (dut.g_cdrom.atapi.st == 3'd0 || dut.g_cdrom.atapi.st == 3'd6))
      $display("CDMON %s st=%02x err=%02x ireason=%02x bytes=%0d skc=%0d(0 none,1 not-ready,2 illegal,3 aborted) ascc=%0d(0 none,1 invalid-field,2 n2r,3 no-medium,4 lba) irq=%0d cyc=%0d",
               (dut.g_cdrom.atapi.st == 3'd6) ? "DATA" : "DONE", dut.g_cdrom.atapi.status,
               dut.g_cdrom.atapi.error, dut.g_cdrom.atapi.sc, dut.g_cdrom.atapi.cy,
               dut.g_cdrom.atapi.skc, dut.g_cdrom.atapi.ascc, dut.g_cdrom.atapi.irq, tb_cycle);
    if (dut.device_io_rd && dut.ata_cs && !dut.g_cdrom.atapi.bank1 && dut.ata.drive_head[4] &&
        (dut.device_io_addr == 16'h0640 || dut.device_io_addr == 16'h0641) && dut.device_io_dout != 8'h00)
      $display("CDMON GHOST bank 0 DEV 1 data read %04x = %02x (master status %02x) cyc=%0d",
               dut.device_io_addr, dut.device_io_dout, dut.ata.status_reg, tb_cycle);
    if (state_at != 0 && tb_cycle == state_at)
      $display("STATE at cyc=%0d: PIC master imr=%02x irr=%02x isr=%02x, CD irq=%0d st=%0d daflag=%0d",
               tb_cycle, dut.irq_dbg_imr, dut.irq_dbg_irr, dut.irq_dbg_isr,
               dut.g_cdrom.atapi.irq, dut.g_cdrom.atapi.st, dut.g_cdrom.atapi.daflag);
    if (state_at != 0 && tb_cycle == state_at) begin
      $display("STATE halted=%0d", dut.cpu.halted);
      trap_dump(dut.cpu.desc_cache[1].base + dut.cpu.EIP);
    end
    if (tram_every != 0 && tb_cycle != 0 && (tb_cycle % tram_every) == 0) begin
      $display("CDMON TRAM at cyc=%0d", tb_cycle);
      dump_tram_text;
    end
  end
`endif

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
  always @(posedge clk_sys) if (cdlog_fd != 0 && dut.dbg_uart_we) begin
    $fwrite(cdlog_fd, "%c", dut.dbg_uart_byte);
    $fflush(cdlog_fd);
  end
`endif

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

  integer cap_de;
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

  reg [31:0] cg_wr_mask = 32'd0;
  reg [7:0]  cg_wr_count [0:31];
  integer    cg_i;
  initial for (cg_i = 0; cg_i < 32; cg_i = cg_i + 1) cg_wr_count[cg_i] = 8'd0;
  always @(posedge clk_sys)
    if (dut.u_cg.cg_wr_win &&
        dut.u_cg.cg_wr_addr >= 13'h800 &&
        dut.u_cg.cg_wr_addr < 13'h820) begin
      cg_wr_mask[dut.u_cg.cg_wr_addr[4:0]] <= 1'b1;
      if (cg_wr_count[dut.u_cg.cg_wr_addr[4:0]] != 8'hFF)
        cg_wr_count[dut.u_cg.cg_wr_addr[4:0]] <=
          cg_wr_count[dut.u_cg.cg_wr_addr[4:0]] + 8'd1;
    end

  localparam integer SDIP_HIST = 96;
  reg [15:0] sdip_hist_addr [0:SDIP_HIST-1];
  reg [7:0]  sdip_hist_data [0:SDIP_HIST-1];
  reg        sdip_hist_wr   [0:SDIP_HIST-1];
  integer    sdip_hist_idx = 0;
  integer    sdip_hist_n   = 0;
  wire sdip_access = !reset && (io_read_capture ||
                     ((dut.iobus.state == dut.iobus.S_BYTE) && dut.iobus.request_write)) &&
                     ((dut.iobus.port_addr[7:0] == 8'h1E) ||
                      (dut.iobus.port_addr == 16'h8F1F) ||
                      (dut.iobus.port_addr == 16'h053D) ||
                      (dut.iobus.port_addr == 16'h063C) ||
                      (dut.iobus.port_addr == 16'h043D) ||
                      (dut.iobus.port_addr == 16'h043F));
  always @(posedge clk_sys) begin
    if (sdip_access) begin
      sdip_hist_addr[sdip_hist_idx] = dut.iobus.port_addr;
      sdip_hist_data[sdip_hist_idx] = dut.iobus.request_write ? dut.iobus.lane_wdata
                                                             : dut.iobus.lane_rdata;
      sdip_hist_wr[sdip_hist_idx]   = dut.iobus.request_write;
      sdip_hist_idx = (sdip_hist_idx + 1) % SDIP_HIST;
      if (sdip_hist_n < SDIP_HIST) sdip_hist_n = sdip_hist_n + 1;
    end
  end

  // BANK4@0x038F: the ITF timer-aliveness test (counter-latch read must differ from the 0xFF written).
  integer pit_evt_n = 0;
  always @(posedge clk_sys) begin
    if ((dut.device_io_addr == 16'h3FDB || dut.device_io_addr == 16'h3FDF) &&
        pit_evt_n < 48) begin
      if (dut.device_io_wr) begin
        $display("PITTEST w cyc=%0d port=%04x data=%02x c1=%04x latch1=%0d/%04x mode1=%0d rw1=%0d run1=%0d",
                 tb_cycle, dut.device_io_addr, dut.device_io_din,
                 dut.interrupts.pit.count[1], dut.interrupts.pit.read_latched[1],
                 dut.interrupts.pit.read_latch[1], dut.interrupts.pit.mode[1],
                 dut.interrupts.pit.rw_mode[1], dut.interrupts.pit.running[1]);
        pit_evt_n = pit_evt_n + 1;
      end else if (dut.device_io_rd) begin
        $display("PITTEST r cyc=%0d port=%04x dout=%02x latch1=%0d/%04x c1=%04x",
                 tb_cycle, dut.device_io_addr, dut.device_io_dout,
                 dut.interrupts.pit.read_latched[1], dut.interrupts.pit.read_latch[1],
                 dut.interrupts.pit.count[1]);
        pit_evt_n = pit_evt_n + 1;
      end
    end
  end

  reg itf_trace = 1'b0;
  integer itf_evt_n = 0;
  reg [15:0] itf_59a_last = 16'hFFFF;
  initial itf_trace = $test$plusargs("ITF_TRACE");
  always @(posedge clk_sys) begin
    if (itf_trace && !reset && itf_evt_n < 600) begin
      if (((dut.iobus.state == dut.iobus.S_BYTE) && dut.iobus.request_write) ||
          io_read_capture) begin
        if ((dut.iobus.port_addr >= 16'h18F0 && dut.iobus.port_addr <= 16'h18F3) ||
            dut.iobus.port_addr == 16'h0439 || dut.iobus.port_addr == 16'h043F ||
            dut.iobus.port_addr == 16'h043D || dut.iobus.port_addr == 16'h053D ||
            dut.iobus.port_addr == 16'h00F0 ||
            (io_a9_read && (dut.u_cg.cg_ram_addr == 13'h815 ||
             dut.u_cg.cg_ram_addr == 13'h0497 ||
             dut.u_cg.cg_ram_addr == 13'h1CA7 ||
             dut.u_cg.cg_ram_addr == 13'h1C67 ||
             dut.u_cg.cg_ram_addr >= 13'h1C6D && dut.u_cg.cg_ram_addr <= 13'h1C6F))) begin
          $display("ITFIO %s port=%04x bus=%02x st=%04x pc=%08x cyc=%0d",
                   dut.iobus.request_write ? "W" : "R", dut.iobus.port_addr,
                   dut.iobus.request_write ? dut.iobus.lane_wdata : dut.iobus.lane_rdata,
                   dut.u_cg.cg_ram_addr, pc_now, tb_cycle);
          itf_evt_n = itf_evt_n + 1;
        end
      end
      if ({ram_byte(32'h59B), ram_byte(32'h59A)} !== itf_59a_last) begin
        itf_59a_last <= {ram_byte(32'h59B), ram_byte(32'h59A)};
        $display("ITFWA stored 059A=%04x pc_proxy=%08x cyc=%0d",
                 {ram_byte(32'h59B), ram_byte(32'h59A)}, pc_now, tb_cycle);
      end
    end
  end

  localparam [12:0] CELL_SIZE = {7'h71, 1'b1, 1'b0, 4'h7};
  localparam [12:0] CELL_PRES = {7'h72, 1'b1, 1'b0, 4'h7};
  reg [7:0] msw_addr_d = 8'hFF;
  reg       memsw_trace = 1'b0;
  integer   msw_evt_n = 0;
  initial memsw_trace = $test$plusargs("MEMSW_TRACE");
  always @(posedge clk_sys) begin
    if (memsw_trace && msw_evt_n < 400) begin
      if (dut.iobus.msw_addr !== msw_addr_d) begin
        msw_addr_d <= dut.iobus.msw_addr;
        $display("MSW  0530<- %02x cyc=%0d pc=%08x", dut.iobus.msw_addr, tb_cycle, pc_now);
      end
      if (dut.u_cg.cg_wr_win &&
          (dut.u_cg.cg_wr_addr == CELL_SIZE || dut.u_cg.cg_wr_addr == CELL_PRES)) begin
        $display("CGWR %s addr=%04x data=%02x code=%04x lr=%0d cyc=%0d pc=%08x",
                 (dut.u_cg.cg_wr_addr == CELL_SIZE) ? "SIZE" : "PRES",
                 dut.u_cg.cg_wr_addr, dut.u_cg.cg_wr_data,
                 dut.u_cg.cg_code, dut.u_cg.cg_lr, tb_cycle, pc_now);
        msw_evt_n = msw_evt_n + 1;
      end
      if (cfg_bus_read && (cfg_bus_store == CELL_SIZE || cfg_bus_store == CELL_PRES)) begin
        $display("CGRD %s addr=%04x bus=%02x code=%04x lr=%0d cyc=%0d pc=%08x",
                 (cfg_bus_store == CELL_SIZE) ? "SIZE" : "PRES",
                 cfg_bus_store, cfg_bus_byte,
                 dut.u_cg.cg_code, dut.u_cg.cg_lr, tb_cycle, pc_now);
        msw_evt_n = msw_evt_n + 1;
      end
    end
  end

  // The cells are 0xA3FE2 + i*4 (NP2kai bios/biosmem.h MEMB_MSW1..8).
  reg       msw_cell_trace = 1'b0;
  reg [7:0] msw_cell_last [0:7];
  integer   msw_cell_n = 0;
  initial begin
    msw_cell_trace = $test$plusargs("MSW_CELL_TRACE");
    for (int k = 0; k < 8; k++) msw_cell_last[k] = 8'hxx;
  end
  always @(posedge clk_sys) begin
    if (msw_cell_trace && msw_cell_n < 200 && dut.u_crtc.u_text_mem.tram_a_we &&
        dut.u_crtc.u_text_mem.tram_a_addr[13:4] == 10'h2FF &&
        dut.u_crtc.u_text_mem.tram_a_addr[0] &&
        dut.u_crtc.u_text_mem.tram_a_data !==
          msw_cell_last[dut.u_crtc.u_text_mem.tram_a_addr[3:1]]) begin
      msw_cell_last[dut.u_crtc.u_text_mem.tram_a_addr[3:1]] <= dut.u_crtc.u_text_mem.tram_a_data;
      $display("MSWCELL A%04x <- %02x %s cyc=%0d pc=%08x",
               {1'b1, dut.u_crtc.u_text_mem.tram_a_addr[11:0], 1'b0}, dut.u_crtc.u_text_mem.tram_a_data,
               dut.u_crtc.u_text_mem.msw_seed_en ? "seed " : "guest",
               tb_cycle, pc_now);
      msw_cell_n = msw_cell_n + 1;
    end
  end

  wire [3:0] route_resp_n =
      {3'b000, dut.memory.map_cpu_resp_valid} +
      {3'b000, dut.memory.gvram_cpu_resp_valid} +
      {3'b000, dut.memory.win_cpu_resp_valid} +
      {3'b000, dut.memory.open_cpu_resp_valid} +
      {3'b000, dut.memory.gvram_cpu_line_word_valid} +
      {3'b000, dut.memory.win_cpu_line_word_valid};
  reg collision_seen = 1'b0;
  always @(posedge clk_sys) begin
    if (memsw_trace && !collision_seen && route_resp_n >= 2) begin
      collision_seen <= 1'b1;
      $display("ROUTE COLLISION cyc=%0d pc=%08x cs:eip=%04x:%08x zaddr=%08x zwr=%0d n=%0d",
               tb_cycle, pc_now, cpu_cs, cpu_eip, dut.z_addr, dut.z_write, route_resp_n);
      $display("  word: map=%0d gvram=%0d win=%0d open=%0d",
               dut.memory.map_cpu_resp_valid, dut.memory.gvram_cpu_resp_valid,
               dut.memory.win_cpu_resp_valid,
               dut.memory.open_cpu_resp_valid);
      $display("  line beats: gvram=%0d win=%0d",
               dut.memory.gvram_cpu_line_word_valid, dut.memory.win_cpu_line_word_valid);
    end
  end

  reg rom_gate_d = 0;
  reg [7:0] d8sel_d = 0;
  always @(posedge clk_sys) begin
    rom_gate_d <= dut.iobus.rom_gate_ide;
    d8sel_d    <= dut.iobus.pci_d8_select;
    if (dut.iobus.rom_gate_ide != rom_gate_d)
      $display("ROM GATE (0x53D bit 4) -> %0d at cs:eip=%04x:%08x",
               dut.iobus.rom_gate_ide, cpu_cs, cpu_eip);
    if (dut.iobus.pci_d8_select != d8sel_d)
      $display("D8 SELECT (0x63C) -> %02x at cs:eip=%04x:%08x",
               dut.iobus.pci_d8_select, cpu_cs, cpu_eip);
  end

  reg shadow_seen = 0;
  always @(posedge clk_sys) begin
    if (!shadow_seen && ram[32'h0009_8000 >> 2] != 32'h0000_0000) begin
      shadow_seen <= 1;
      $display("SHADOW COPY started at cs:eip=%04x:%08x gate=%0d (first word %08x)",
               cpu_cs, cpu_eip, dut.iobus.rom_gate_ide, ram[32'h0009_8000 >> 2]);
    end
  end
  reg copy_pc_seen = 0;
  always @(posedge clk_sys) begin
    if (!copy_pc_seen && pc_now == 32'h000FC215) begin
      copy_pc_seen <= 1;
      $display("ITF REACHED THE COPY at 0xFC215 gate=%0d d8sel=%02x",
               dut.iobus.rom_gate_ide, dut.iobus.pci_d8_select);
    end
  end

  // The ITF computes the byte from port 0xF0 (BANK4@0x19DF-0x19F2) and the option ROM reads it back at BANK3@0x078E.
  reg drv_wr_seen = 0;
  reg drv_rd_seen = 0;
  reg drv_rd_pending = 0;
  reg [31:0] drv_rd_pc = 32'd0;
  reg [3:0]  drv_rd_top = 4'd0;
  reg [31:0] drv_rd_mem = 32'd0;
  reg stop_on_drivebyte = 0;
  integer drv_wr_n = 0;
  integer packbyte_n = 0;
  integer e90_n = 0;
  integer inta_n = 0;
  reg z_inta_d = 1'b0;
  reg fdd_isr_seen = 1'b0;
  always @(posedge clk_sys) begin
    if ((pc_now == 32'h000F_FAF7) && !fdd_isr_seen) begin
      fdd_isr_seen <= 1'b1;
      $display("FDDISR entered at cyc=%0d (the BIOS FDD ISR body, F800:7AF7)", tb_cycle);
    end
  end
  longint unsigned intaw_after = 0;
  integer intaw_n = 200, intaw_cnt = 0;
  initial begin
    void'($value$plusargs("INTAWATCH_AFTER=%d", intaw_after));
    void'($value$plusargs("INTAWATCH_N=%d", intaw_n));
  end
  always @(posedge clk_sys) begin
    z_inta_d <= dut.z_inta;
    if (dut.z_inta && !z_inta_d && ((inta_n < 40) ||
        ((intaw_after != 0) && (tb_cycle >= intaw_after) && (intaw_cnt < intaw_n)))) begin
      if (inta_n >= 40) intaw_cnt = intaw_cnt + 1;
      inta_n = inta_n + 1;
      $display("INTAWATCH #%0d cyc=%0d pc=%08x vector=%02x fdc_irq=%b ata_irq=%b imr=%02x irr=%02x isr=%02x | slave ir=%02x imr=%02x irr=%02x isr=%02x",
               inta_n, tb_cycle, pc_now, dut.inta_din[7:0], dut.fdc_irq, dut.ata_irq,
               dut.irq_dbg_imr, dut.irq_dbg_irr, dut.irq_dbg_isr, dut.interrupts.slave_irq,
               dut.interrupts.slave_dbg_imr, dut.interrupts.slave_dbg_irr, dut.interrupts.slave_dbg_isr);
    end
  end
  always @(posedge clk_sys) begin
    if ((dut.memory.cpu_addr == 32'h0009_8E90) && (dut.iobus.win0_sel == 8'h0E) &&
        (e90_n < 24)) begin
      e90_n = e90_n + 1;
      $display("E90WATCH pc=%08x %s be=%b din=%08x win0=%02x gate=%0d top_bank=%0d -> mem=%08x mvalid=%0d mwrite=%0d",
               pc_now, dut.memory.cpu_write ? "wr" : "rd", dut.memory.cpu_be,
               dut.memory.cpu_din, dut.iobus.win0_sel, dut.iobus.bios_ram_gate,
               dut.iobus.top_bank, ext_mem0_addr, ext_mem0_valid, ext_mem0_write);
    end
  end
  always @(posedge clk_sys) begin
    if (dut.memory.cpu_valid && dut.memory.cpu_ready && dut.memory.cpu_write &&
        (dut.memory.cpu_addr == 32'h0009_8E90) &&
        (dut.iobus.win0_sel != 8'h08) && (drv_wr_n < 16)) begin
      drv_wr_seen <= 1;
      drv_wr_n = drv_wr_n + 1;
      $display("DRIVEBYTE WR cpu=%08x win0=%02x -> mem=%08x data=%02x be=%b pc=%08x gate=%0d top_bank=%0d",
               dut.memory.cpu_addr, dut.iobus.win0_sel, ext_mem0_addr,
               dut.memory.cpu_din[7:0], dut.memory.cpu_be, pc_now,
               dut.iobus.bios_ram_gate, dut.iobus.top_bank);
    end
    if (!drv_rd_seen && !drv_rd_pending && dut.memory.cpu_valid && dut.memory.cpu_ready &&
        !dut.memory.cpu_write && (dut.memory.cpu_addr == 32'h000F_8E90) &&
        (pc_now >= 32'h000D_8000) && (pc_now <= 32'h000D_9FFF)) begin
      drv_rd_pending <= 1'b1;
      drv_rd_pc      <= pc_now;
      drv_rd_top     <= dut.iobus.top_bank;
      drv_rd_mem     <= ext_mem0_addr;
    end
    if (drv_rd_pending && dut.memory.cpu_resp_valid) begin
      drv_rd_pending <= 1'b0;
      drv_rd_seen <= 1;
      $display("DRIVEBYTE RD by option ROM cpu=%08x mem=%08x data=%02x pc=%08x top_bank=%0d",
               32'h000F_8E90, drv_rd_mem, dut.memory.cpu_dout[7:0],
               drv_rd_pc, drv_rd_top);
      $display("DRIVEBYTE pack[%08x]=%02x shadow[%08x]=%02x at the read (cyc=%0d)",
               sdram_pack_lo + 32'h0002_0000 + 32'h0E90,
               ram_byte(sdram_pack_lo + 32'h0002_0000 + 32'h0E90),
               sdram_pack_lo + 32'h0010_0000 + 32'h0005_8000 + 32'h0E90,
               ram_byte(sdram_pack_lo + 32'h0010_0000 + 32'h0005_8000 + 32'h0E90),
               tb_cycle);
      if (stop_on_drivebyte) stop_now <= 1'b1;
    end
    if (ext_mem0_valid && ext_mem0_ready && ext_mem0_write &&
        (ext_mem0_addr[14:0] == 15'h0E90) && (ext_mem0_addr >= 32'h0200_0000) &&
        (tb_cycle > 1_000_000) && (packbyte_n < 8)) begin
      packbyte_n = packbyte_n + 1;
      $display("PACKBYTE WR mem=%08x data=%02x be=%b pc=%08x gate=%0d top_bank=%0d win0=%02x",
               ext_mem0_addr, ext_mem0_din[7:0], ext_mem0_be, pc_now,
               dut.iobus.bios_ram_gate, dut.iobus.top_bank, dut.iobus.win0_sel);
    end
  end

  reg drv_pc_seen = 0;
  always @(posedge clk_sys) begin
    if (!drv_pc_seen && (pc_now >= 32'h000F_99CE) && (pc_now <= 32'h000F_99F8)) begin
      drv_pc_seen <= 1;
      $display("DRIVEBYTE BLOCK entered at pc=%08x cyc=%0d win0=%02x gate=%0d top_bank=%0d",
               pc_now, tb_cycle, dut.iobus.win0_sel, dut.iobus.bios_ram_gate,
               dut.iobus.top_bank);
    end
  end

  reg         strap_first_seen = 0;
  integer     strap_odd_n = 0;
  integer     strap_all_n = 0;
  always @(posedge clk_sys) begin
    if ((dut.iobus.port_addr == 16'h00F0) && (dut.iobus.lane == 2'd0)) begin
      if (!strap_first_seen) begin
        strap_first_seen <= 1;
        $display("STRAPREAD FIRST cyc=%0d port=%04x device_port=%0d lane_rdata=%02x state=%0d we=%0d pc=%08x",
                 tb_cycle, dut.iobus.port_addr, dut.iobus.device_port,
                 dut.iobus.lane_rdata, dut.iobus.state, dut.iobus.request_write, pc_now);
      end
      if ((dut.iobus.state == pc9821_ports_pkg::S_IOWAIT) && !dut.iobus.request_write && (strap_all_n < 24)) begin
        strap_all_n = strap_all_n + 1;
        $display("STRAPREAD cyc=%0d hexa=%02x device_port=%0d cs_eip=%08x pc_now=%08x",
                 tb_cycle, dut.iobus.lane_rdata, dut.iobus.device_port, pc_now, pc_now);
      end
      if ((dut.iobus.lane_rdata != 8'hA9) && (strap_odd_n < 8)) begin
        strap_odd_n = strap_odd_n + 1;
        $display("STRAPREAD NOT-A9 cyc=%0d port=%04x device_port=%0d lane_rdata=%02x state=%0d we=%0d pc=%08x",
                 tb_cycle, dut.iobus.port_addr, dut.iobus.device_port,
                 dut.iobus.lane_rdata, dut.iobus.state, dut.iobus.request_write, pc_now);
      end
    end
  end

  integer drv_any_n = 0;
  always @(posedge clk_sys) begin
    if (dut.memory.cpu_valid && dut.memory.cpu_ready && dut.memory.cpu_write &&
        (dut.memory.cpu_addr == 32'h0009_8E90) && (drv_any_n < 24)) begin
      drv_any_n = drv_any_n + 1;
      $display("DRVSTORE cyc=%0d be=%b data=%02x win0=%02x phys=%08x gate=%0d pc=%08x",
               tb_cycle, dut.memory.cpu_be, dut.memory.cpu_din[7:0],
               dut.iobus.win0_sel, ext_mem0_addr, dut.iobus.bios_ram_gate, pc_now);
    end
    if (ext_mem0_valid && ext_mem0_ready && ext_mem0_write &&
        (ext_mem0_addr[14:0] == 15'h0E90) && (tb_cycle > 1_000_000) && (drv_any_n < 48)) begin
      drv_any_n = drv_any_n + 1;
      $display("PACKZERO cyc=%0d mem=%08x data=%02x be=%b pc=%08x win0=%02x",
               tb_cycle, ext_mem0_addr, ext_mem0_din[7:0], ext_mem0_be, pc_now,
               dut.iobus.win0_sel);
    end
  end

  reg es_probe = 0;
  always @(posedge clk_sys) begin
    if (ext_mem0_valid && ext_mem0_ready && !ext_mem0_write &&
        (pc_now >= 32'h000FC670) && (pc_now <= 32'h000FC690) && !es_probe) begin
      $display("ITF READS es:0x%02x at physical %08x -> es=0x%04x (pc=%08x)",
               ext_mem0_addr[7:0], ext_mem0_addr,
               (ext_mem0_addr - ext_mem0_addr[7:0]) >> 4, pc_now);
    end
  end

  // Software-DIP verification: BANK4@0xFC677-0xFC6B5 (marker 0xAA55, byte sum zero mod 256).
  reg [31:0] dip_addr = 0;
  reg [31:0] dip_pc   = 0;
  reg        dip_is_rd = 0;
  reg        dip_pend  = 0;
  integer    dip_n     = 0;
  always @(posedge clk_sys) begin
    if (dut.memory.cpu_valid && dut.memory.cpu_ready &&
        (pc_now >= 32'h000FC66C) && (pc_now <= 32'h000FC6B6) &&
        (dut.memory.cpu_addr < 32'h0208_0000)) begin
      dip_addr  <= dut.memory.cpu_addr;
      dip_pc    <= pc_now;
      dip_is_rd <= !dut.memory.cpu_write;
      dip_pend  <= 1'b1;
      if (dut.memory.cpu_write && dip_n < 64) begin
        $display("DIPSUM wr pc=%08x addr=%08x data=%08x be=%b",
                 pc_now, dut.memory.cpu_addr, dut.memory.cpu_din,
                 dut.memory.cpu_be);
        dip_n = dip_n + 1;
      end
    end
    if (dip_pend && dip_is_rd && dut.memory.cpu_resp_valid && !dut.memory.cpu_write &&
        dip_n < 64) begin
      $display("DIPSUM rd pc=%08x addr=%08x data=%08x -> es=0x%04x off=0x%02x",
               dip_pc, dip_addr, dut.memory.cpu_dout,
               (dip_addr - dip_addr[7:0]) >> 4, dip_addr[7:0]);
      dip_n   = dip_n + 1;
      dip_pend = 1'b0;
    end
  end

  // record_repair_write: the repair's first store is 0xC1 to store 0x811 (BANK4@0x4924[0]); record_accepted: stage 0x05 has one writer, BANK4@0x4931 (accept branch 0xFC7AF -> 0xFC92E).
  reg record_repair_write = 0;
  reg record_accepted     = 0;
  reg [7:0] stage_last = 8'h00;
  reg [7:0] mode_reset_count = 8'd0;
  reg       stage_restart_seen = 1'b0;
  always @(posedge clk_sys) begin
    if (dut.iobus.dbg_itf_stage != stage_last) begin
      $display("ITFSTAGE 0x610 = %02x at cyc=%0d pc=%08x top_bank=%0d",
               dut.iobus.dbg_itf_stage, tb_cycle, pc_now, dut.iobus.top_bank);
      if (dut.iobus.dbg_itf_stage == 8'h01 && mode_reset_count != 8'd0)
        stage_restart_seen <= 1'b1;
      stage_last <= dut.iobus.dbg_itf_stage;
    end
  end
  reg reset_req_prev = 0;
  reg reset_seen = 0;
  reg [3:0] reset_fetch_n = 0;
  // Reset vector: `ljmp 0xF800:0x4000` (BANK4@0x7FF0 = EA 00 40 00 F8) enters the ITF phase 1.
  reg reset_vector_entry = 0;
  always @(posedge clk_sys) begin
    if (dut.cpu_reset_req && !reset_req_prev) begin
      mode_reset_count <= mode_reset_count + 8'd1;
      // reset class is decided by the 8255 arm bits (QEMU: armed iff (sys_c & 0xa0) == 0xa0).
      $display("MODERESET cyc=%0d pc=%08x a20=%0d top_bank=%0d port_c=%02x armed=%0d",
               tb_cycle, pc_now, dut.iobus.a20_enable, dut.iobus.top_bank,
               dut.iobus.system_port_c, (dut.iobus.system_port_c & 8'hA0) == 8'hA0);
      $display("MODERESET Z486 stall=%0d busy=%0d req=%0d accepted=%0d servicing=%0d uc_active=%0d uc_busreq=%0d",
               dut.cpu.stall, dut.cpu.mem_block_busy, dut.cpu.mem_req_current,
               dut.cpu.mem_accepted, dut.cpu.mem_servicing,
               dut.cpu.uc_active, dut.cpu.uc_busreq);
      $display("MODERESET IOBUS state=%0d addr=%04x wr=%0d be=%b valid=%0d ready=%0d flush_req=%0d devwait=%0d",
               dut.iobus.state, dut.iobus.port_addr, dut.iobus.request_write,
               dut.iobus.pending_be, dut.iobus.cpu_valid, dut.iobus.cpu_ready,
               dut.iobus.mapping_flush_required, dut.iobus.device_rd_wait);
      reset_seen <= 1'b1;
    end
    if (reset_seen && dut.z_valid && !dut.z_io && reset_fetch_n < 6) begin
      $display("RESETFETCH cyc=%0d addr=%08x wr=%0d",
               tb_cycle, {dut.z_addr, 2'b00}, dut.z_write);
      reset_fetch_n <= reset_fetch_n + 1;
    end
    if (reset_seen && (cpu_cs == 16'hF800) && (cpu_eip == 32'h0000_4000))
      reset_vector_entry <= 1'b1;
    reset_req_prev <= dut.cpu_reset_req;
  end
  // stage_0b_reached: `out 0x610,0x0B` at BANK4@0xFCB19, reachable only from the bit-3-clear branch (0xFCAF3).
  reg stage_0b_reached    = 0;
  reg stage_0b_before_05  = 0;
  // The PIT self-test BANK4@0x038F follows stage 0x1F; its failure halts at BANK4@0x01E1E7.
  reg stage_1f_reached    = 0;
  reg stage_20_after_1f   = 0;
  always @(posedge clk_sys) begin
    if (dut.u_cg.cg_wr_win &&
        (dut.u_cg.cg_wr_addr == 13'h811) &&
        (dut.u_cg.cg_wr_data == 8'hC1))
      record_repair_write <= 1'b1;
    if (dut.iobus.dbg_itf_stage == 8'h05) record_accepted <= 1'b1;
    if (dut.iobus.dbg_itf_stage == 8'h1F) stage_1f_reached <= 1'b1;
    if (dut.iobus.dbg_itf_stage == 8'h20 && stage_1f_reached)
      stage_20_after_1f <= 1'b1;
    if (dut.iobus.dbg_itf_stage == 8'h0B) begin
      if (!record_accepted && !stage_0b_reached)
        stage_0b_before_05 <= 1'b1;
      stage_0b_reached <= 1'b1;
    end
  end

  integer cgw_n = 0;
  integer cgr_n = 0;
  integer cga9_n = 0;
  always @(posedge clk_sys) begin
    if (dut.u_cg.cg_wr_win && cgw_n < 96) begin
      $display("CGW wr off=%03x st=%04x byte=%02x code=%04x lr=%0d pc=%08x",
               dut.memory.u_window.base_addr + dut.memory.u_window.byte_index,
               dut.u_cg.cg_wr_addr, dut.u_cg.cg_wr_data,
               dut.u_cg.cg_code, dut.u_cg.cg_lr, pc_now);
      cgw_n = cgw_n + 1;
    end
    if (cg_bus_read && cgr_n < 96) begin
      $display("CGW rd off=%03x st=%04x bus=%02x code=%04x lr=%0d pc=%08x",
               cg_bus_offset, cg_bus_store, cg_bus_byte,
               dut.u_cg.cg_code, dut.u_cg.cg_lr, pc_now);
      cgr_n = cgr_n + 1;
    end
    if (dut.u_cg.cg_ram_we && cga9_n < 96) begin
      $display("CG9 wr st=%04x byte=%02x code=%04x lr=%0d line=%02x pc=%08x",
               dut.u_cg.cg_ram_addr, dut.u_cg.io_din,
               dut.u_cg.cg_code, dut.u_cg.cg_lr, dut.u_cg.cg_line,
               pc_now);
      cga9_n = cga9_n + 1;
    end
  end

  task automatic dump_cg_ram;
    integer i;
    begin
      $display("BACKING CG RAM ONLY (not the static/echo bus view) code 0x0156 lr0 (0x40):");
      for (i = 0; i < 16; i = i + 1)
        $write(" %02x", dut.u_cg.u_cg_ram.ram[13'h040 + i]);
      $write("\n  lr1 (0x50):");
      for (i = 0; i < 16; i = i + 1)
        $write(" %02x", dut.u_cg.u_cg_ram.ram[13'h050 + i]);
      $write("\nBACKING CG RAM ONLY code 0x2056 lr0 (0x800):");
      for (i = 0; i < 16; i = i + 1)
        $write(" %02x", dut.u_cg.u_cg_ram.ram[13'h800 + i]);
      $write("\n  lr1 (0x810):");
      for (i = 0; i < 16; i = i + 1)
        $write(" %02x", dut.u_cg.u_cg_ram.ram[13'h810 + i]);
      $write("\n");
    end
  endtask

  // The ITF complements the di==5 byte and writes it to port 0x31 (BANK4@0xFC6AB).
  reg io31_prev = 0;
  always @(posedge clk_sys) begin
    if (dut.z_valid && dut.z_io && dut.z_write && (dut.z_addr == 30'h31) && !io31_prev)
      $display("PORT31 W <- %02x (pc=%08x)", dut.z_dout[7:0], pc_now);
    io31_prev <= dut.z_valid && dut.z_io && dut.z_write && (dut.z_addr == 30'h31);
  end

  reg itf_dip_region_seen = 0;
  integer k;
  always @(posedge clk_sys) begin
    if (!itf_dip_region_seen && pc_now == 32'h000FC7B2) begin
      itf_dip_region_seen <= 1;
      $display("DIPREC fetched 0xFC7B2 (the record/configuration region; fetch address, not a verdict):");
      dump_cg_ram();
      for (k = 16; k >= 1; k = k - 1)
        if (pc_idx >= k) $display("    %08x", pc_hist[(pc_idx - k) % PC_HIST]);
      $display("  SDIP as stored (bank A idx0..11, then bank B idx0..11):");
      // The read returns the stored byte verbatim: docs/probes/RDBACK.TXT:162 reads back the even-parity 0x0C it wrote.
      for (k = 0; k < 12; k = k + 1)
        $display("    A%02d stored=%02x", k, dut.iobus.sdip[k]);
      for (k = 0; k < 12; k = k + 1)
        $display("    B%02d stored=%02x", k, dut.iobus.sdip[12+k]);
      $display("  ctrl=0x%02x bank=%0d writable=%0d", dut.iobus.sdip_ctrl,
               dut.iobus.sdip_ctrl[6], dut.iobus.sdip_writable);
      $display("  ITF shadow at 0x98000 (its own copy of the option ROM):");
      for (k = 0; k < 6; k = k + 1)
        $display("    9800:%04x = %08x", k*4, ram[(32'h0009_8000 + k*4) >> 2]);
      $display("  for comparison the window source, BANK3[0:0x17] = 55 aa 2a ... at 0x09/0x0a");
    end
  end

  // Firmware checks (BANK4@0xFC66B-0xFC74D): marker 0xFC66B-0xFC684 store 0x818/0x819 read 0xAA/0x55; sum 0xFC68B-0xFC6AF store 0x811..0x81A sums to 0 mod 256;
  // parity 0xFC6BA-0xFC726 odd parity on bank A idx 0,2,3,4,7..11 and bank B idx 0..9, the 0x89^0x8A XOR pair and (p31 & 0xEF) | (presented bit 4) at 0xFC6CC-0xFC6DA;
  // config 0xFC72E-0xFC74D skipped iff store 0x400 AND 0x401 read 0. The message's only consumer is BANK4@0xFC8DE; expected values: BANK4@0x4924 record table, BANK4@0x480C factory DIP table.
  reg        seq_en = 1'b0;
  integer    seq_reset_hold = 128;
  integer    seq_post_wipe = 45000000;
  integer    seq_boot = 0;
  integer    seq_checks_this_boot = 0;
  integer    seq_phase = 0;
  integer    seq_timer = 0;
  integer    seq_reset_n = 0;
  reg        seq_msg [0:4];
  reg        seq_repair [0:4];
  reg        seq_gates_ok [0:4];
  reg        seq_wipe_seen = 1'b0;
  reg        seq_wipe_t0done = 1'b0;
  reg        seq_flip_done = 1'b0;
  reg        seq_stage05_prev = 1'b0;
  reg [31:0] seq_flip_at = 0;
  initial begin
    if ($test$plusargs("DIP_GDC_SEQ")) begin
      seq_en = 1'b1;
      past_ipl = 1'b1;
      void'($value$plusargs("SEQ_RESET_CYCLES=%d", seq_reset_hold));
      void'($value$plusargs("SEQ_POST_WIPE=%d", seq_post_wipe));
    end
  end

  function automatic seq_marker_ok;
    input dummy;
    begin
      seq_marker_ok = cg_record_seen[8] && cg_record_seen[9] &&
                      (cg_record_observed[8*8 +: 8] == 8'hAA) &&
                      (cg_record_observed[9*8 +: 8] == 8'h55);
    end
  endfunction
  function automatic seq_sum_ok;
    input dummy;
    integer s, i;
    begin
      s = 0;
      for (i = 1; i <= 10; i = i + 1) s = s + cg_record_observed[i*8 +: 8];
      seq_sum_ok = (&cg_record_seen[10:1]) && ((s & 8'hFF) == 0);
    end
  endfunction
  function automatic seq_byte_odd;
    input [7:0] b;
    begin
      seq_byte_odd = ^b;
    end
  endfunction
  function automatic seq_parity_ok;
    input dummy;
    reg ok, p31_parity;
    reg [7:0] merged, presented;
    begin
      ok = 1'b1;
      // BANK4@0xFC6BA-0xFC726: the odd-parity pass and the XOR pair.
      ok = ok && seq_byte_odd(sdip_observed[0*8 +: 8]);
      ok = ok && seq_byte_odd(sdip_observed[2*8 +: 8]) && seq_byte_odd(sdip_observed[3*8 +: 8]) &&
                seq_byte_odd(sdip_observed[4*8 +: 8]);
      ok = ok && seq_byte_odd(sdip_observed[5*8 +: 8] ^ sdip_observed[6*8 +: 8]);
      ok = ok && seq_byte_odd(sdip_observed[7*8 +: 8]) && seq_byte_odd(sdip_observed[8*8 +: 8]) &&
                seq_byte_odd(sdip_observed[9*8 +: 8]) && seq_byte_odd(sdip_observed[10*8 +: 8]) &&
                seq_byte_odd(sdip_observed[11*8 +: 8]);
      ok = ok && seq_byte_odd(sdip_observed[12*8 +: 8]) && seq_byte_odd(sdip_observed[13*8 +: 8]) &&
                seq_byte_odd(sdip_observed[14*8 +: 8]) && seq_byte_odd(sdip_observed[15*8 +: 8]) &&
                seq_byte_odd(sdip_observed[16*8 +: 8]) && seq_byte_odd(sdip_observed[17*8 +: 8]) &&
                seq_byte_odd(sdip_observed[18*8 +: 8]) && seq_byte_odd(sdip_observed[19*8 +: 8]) &&
                seq_byte_odd(sdip_observed[20*8 +: 8]) && seq_byte_odd(sdip_observed[21*8 +: 8]);
      // The idx-1 merge as BANK4@0xFC6CC-0xFC6DA computes it.
      presented = sdip_observed[1*8 +: 8];
      merged    = (port31_observed & 8'hEF) | (presented & 8'h10);
      ok = ok && seq_byte_odd(merged);
      seq_parity_ok = ok && (&sdip_seen[11:0]) && (&sdip_seen[21:12]) && port31_seen;
    end
  endfunction
  function automatic seq_config_skipped;
    input dummy;
    begin
      seq_config_skipped = (&cg_config_seen) && (cg_config_observed == 16'h0000);
    end
  endfunction

  task automatic seq_snapshot;
    input integer boot;
    input [127:0] tag;
    reg m, s, p, c;
    integer i;
    begin
      m = seq_marker_ok(1'b0);
      s = seq_sum_ok(1'b0);
      p = seq_parity_ok(1'b0);
      c = seq_config_skipped(1'b0);
      $display("SEQ boot=%0d %0s cyc=%0d marker=%0d sum=%0d parity=%0d config_skip=%0d strap=%02x bus_seen=%04x config_seen=%x",
               boot, tag, tb_cycle, m, s, p, c, dut.iobus.dip2_reg,
               cg_record_seen, cg_config_seen);
      $write("SEQ boot=%0d observed record 810..81d:", boot);
      for (i = 0; i < 14; i = i + 1)
        if (cg_record_seen[i]) $write(" %02x", cg_record_observed[i*8 +: 8]);
        else $write(" --");
      $write("\nSEQ boot=%0d observed sdip A:", boot);
      for (i = 0; i < 12; i = i + 1)
        if (sdip_seen[i]) $write(" %02x", sdip_observed[i*8 +: 8]);
        else $write(" --");
      $write("\nSEQ boot=%0d observed sdip B:", boot);
      for (i = 12; i < 24; i = i + 1)
        if (sdip_seen[i]) $write(" %02x", sdip_observed[i*8 +: 8]);
        else $write(" --");
      $display("");
      $display("SEQ boot=%0d observed cfg gate=%04x seen=%x (unseen bytes are not a verdict)",
               boot, cg_config_observed, cg_config_seen);
      if (m && s && p && c) seq_gates_ok[boot] = 1'b1;
      else begin
        if (!m) $display("SEQ GATE FAIL boot=%0d: MARKER (BANK4@0xFC66B: 0x818/0x819 != AA/55)", boot);
        if (!s) $display("SEQ GATE FAIL boot=%0d: SUM (BANK4@0xFC68B: 0x811..0x81A sum != 0)", boot);
        if (!p) $display("SEQ GATE FAIL boot=%0d: PARITY (BANK4@0xFC6BA: a checked byte is even)", boot);
        if (!c) $display("SEQ CONFIG RESIDUAL boot=%0d: gate nonzero OR incompletely observed (seen=%x); no backing-store inference", boot, cg_config_seen);
      end
    end
  endtask

  always @(posedge clk_sys) begin
    if (seq_en) begin
      seq_stage05_prev <= (dut.iobus.dbg_itf_stage == 8'h05);
      if (!seq_flip_done && seq_phase == 1 && seq_boot == 0 && (seq_timer == 2000)) begin
        gdc_5mhz <= 1'b1;
        seq_flip_done <= 1'b1;
        $display("SEQ GDC CLOCK FLIPPED mid-run at cyc=%0d (gdc_clock_5m 0->1; strap latch moves at the next machine reset)", tb_cycle);
      end
      // The message string is at BANK4@0x6142.
      if (pc_now == 32'h000FC8DE) begin
        seq_msg[seq_boot] <= 1'b1;
        $display("SEQ MESSAGE PRINTED in boot=%0d at cyc=%0d (BANK4@0xFC8DE)", seq_boot, tb_cycle);
      end
      // The repair's first store (BANK4@0x4924[0] = 0xC1 into record row 1).
      if (dut.u_cg.cg_wr_win && (dut.u_cg.cg_wr_addr == 13'h811) &&
          (dut.u_cg.cg_wr_data == 8'hC1)) begin
        seq_repair[seq_boot] <= 1'b1;
        $display("SEQ REPAIR RAN in boot=%0d at cyc=%0d (store 0x811 <- 0xC1)", seq_boot, tb_cycle);
      end
      if (dut.u_cg.cg_wr_win &&
          ((dut.u_cg.cg_wr_addr == 13'h400) || (dut.u_cg.cg_wr_addr == 13'h401)))
        $display("SEQ CFGGATE WR st=%04x byte=%02x code=%04x lr=%0d pc=%08x cyc=%0d",
                 dut.u_cg.cg_wr_addr, dut.u_cg.cg_wr_data, dut.u_cg.cg_code,
                 dut.u_cg.cg_lr, pc_now, tb_cycle);
      if (dut.u_cg.cg_wr_win && (dut.u_cg.cg_wr_addr == 13'h818) &&
          (dut.u_cg.cg_wr_data == 8'h00)) begin
        seq_wipe_seen <= 1'b1;
        $display("SEQ RECORD WIPED at cyc=%0d pc=%08x (stage 1A's CG RAM test, after the check)",
                 tb_cycle, pc_now);
      end
      if (dut.iobus.sdip_seed_pulse)
        $display("SEQ SEED PULSE at cyc=%0d (machine-reset re-seed of the 24-byte DIP store + the CG record/mirror walk)", tb_cycle);

      case (seq_phase)
        0: begin
          seq_timer <= seq_timer + 1;
          if (dut.iobus.dbg_itf_stage == 8'h05 && seq_checks_this_boot == 0) begin
            seq_checks_this_boot <= 1;
            seq_snapshot(seq_boot, "CHECK");
            seq_phase <= 1;
            seq_timer <= 0;
            seq_wipe_seen <= 1'b0;
            seq_wipe_t0done <= 1'b0;
          end
          if (dut.u_cg.cg_wr_win && (dut.u_cg.cg_wr_addr == 13'h811) &&
              (dut.u_cg.cg_wr_data == 8'hC1) && seq_checks_this_boot == 0) begin
            seq_checks_this_boot <= 1;
            seq_snapshot(seq_boot, "CHECK-FAILED-REPAIR");
            seq_phase <= 1;
            seq_timer <= 0;
            seq_wipe_seen <= 1'b0;
            seq_wipe_t0done <= 1'b0;
          end
          if (seq_timer > 3_000_000)
            $fatal(1, "SEQ: no check in boot=%0d within 3M cycles (the ITF never reached stage 0x05 or a repair)", seq_boot);
        end
        1: begin
          if (!seq_wipe_seen) begin
            seq_timer <= seq_timer + 1;
            if (seq_timer > 30_000_000)
              $fatal(1, "SEQ: the stage-1A record wipe never arrived in boot=%0d (30M cycles)", seq_boot);
          end else if (!seq_wipe_t0done) begin
            seq_wipe_t0done <= 1'b1;
            seq_timer <= 0;
          end else begin
            seq_timer <= seq_timer + 1;
          end
          if (seq_wipe_seen &&
              (((dut.iobus.dbg_itf_stage == 8'h05) && !seq_stage05_prev) ||
               (dut.u_cg.cg_wr_win && (dut.u_cg.cg_wr_addr == 13'h811) &&
                (dut.u_cg.cg_wr_data == 8'hC1))))
            seq_snapshot(seq_boot, "POST-WIPE-CHECK-RE-RAN");
          if (seq_wipe_seen && (seq_timer > seq_post_wipe + 32'd2000)) begin
            seq_phase <= 2;
            seq_timer <= 0;
            guest_reset <= 1'b1;
            seq_reset_n <= seq_reset_n + 1;
            $display("SEQ RESET #%0d asserted at cyc=%0d (boot=%0d done)",
                     seq_reset_n + 1, tb_cycle, seq_boot);
          end
          if (seq_timer > 30_000_000 && !seq_wipe_seen)
            $fatal(1, "SEQ: the stage-1A record wipe never arrived in boot=%0d (30M cycles)", seq_boot);
        end
        2: begin
          seq_timer <= seq_timer + 1;
          if (seq_timer == seq_reset_hold) begin
            guest_reset <= 1'b0;
            seq_boot <= seq_boot + 1;
            seq_checks_this_boot <= 0;
            seq_timer <= 0;
            if (seq_boot == 3) begin
              $display("SEQ: three resets done, ending at the next check (boot=%0d)", seq_boot + 1);
              seq_phase <= 3;
            end else seq_phase <= 0;
          end
        end
        3: begin
          seq_timer <= seq_timer + 1;
          if (dut.iobus.dbg_itf_stage == 8'h05 && seq_checks_this_boot == 0) begin
            seq_checks_this_boot <= 1;
            seq_snapshot(seq_boot, "CHECK");
            $display("SEQ DONE: per-boot gates and repairs recorded (repairs=%0d%0d%0d%0d messages=%0d%0d%0d%0d)",
                     seq_repair[0], seq_repair[1], seq_repair[2], seq_repair[3],
                     seq_msg[0], seq_msg[1], seq_msg[2], seq_msg[3]);
            stop_now <= 1'b1;
            seq_phase <= 4;
          end
          if (seq_timer > 3_000_000)
            $fatal(1, "SEQ: no check in the final boot within 3M cycles");
        end
        default: ;
      endcase
    end
  end

  task automatic dump_sdip_history;
    integer k, p;
    begin
      $display("SDIP HISTORY (oldest first, %0d entries):", sdip_hist_n);
      for (k = 0; k < sdip_hist_n; k = k + 1) begin
        p = (sdip_hist_idx - sdip_hist_n + k + SDIP_HIST*2) % SDIP_HIST;
        if (sdip_hist_wr[p]) $display("  W %04x <- %02x", sdip_hist_addr[p], sdip_hist_data[p]);
        else                 $display("  R %04x = %02x", sdip_hist_addr[p], sdip_hist_data[p]);
      end
    end
  endtask

  task automatic dump_io_history;
    integer k, p;
    begin
      $display("IO HISTORY (oldest first, %0d entries):", io_hist_n);
      for (k = 0; k < io_hist_n; k = k + 1) begin
        p = (io_hist_idx - io_hist_n + k + IO_HIST*2) % IO_HIST;
        if (io_hist_wr[p])
          $display("  W %04x <- %02x", io_hist_addr[p], io_hist_data[p]);
        else
          $display("  R %04x", io_hist_addr[p]);
      end
    end
  endtask

  integer cg_probe_n = 0;
  always @(posedge clk_sys) begin
    if (cg_probe_n < 16) begin
      if (dut.memory.cg_win_select && dut.cpu_mem_valid) begin
        $display("CGWIN req pc=%08x addr=%08x wr=%0d be=%b line=%0d",
                 cpu_eip, {dut.z_addr, 2'b00}, dut.z_write, dut.z_be,
                 dut.z_line_read);
        cg_probe_n = cg_probe_n + 1;
      end
      if (dut.memory.win_cpu_ready || dut.memory.win_cpu_resp_valid) begin
        $display("CGWIN ack pc=%08x ready=%0d resp=%0d dout=%08x",
                 cpu_eip, dut.memory.win_cpu_ready,
                 dut.memory.win_cpu_resp_valid, dut.memory.win_cpu_dout);
        cg_probe_n = cg_probe_n + 1;
      end
    end
  end

  // BANK4@0x4CE8 reads a plane window through segment 0xE400.
  integer wedge_cycles = 0;
  reg     wedge_reported = 0;
  always @(posedge clk_sys) begin
    if (dut.memory.cpu_valid && !dut.memory.cpu_ready && !wedge_reported) begin
      wedge_cycles = wedge_cycles + 1;
      if (wedge_cycles == 20000) begin
        wedge_reported <= 1'b1;
        $display("MEMWEDGE addr=%08x wr=%b line=%b cyc=%0d | sel tram=%b open=%b cg=%b gvram=%b map=%b backend=%b | ready win=%b open=%b gvram=%b map=%b | gvram gstate=%0d cc_valid=%b cc_ready=%b cc_done=%b cpu_resp=%b line_resp=%b | loader_owns=%b",
                 dut.memory.cpu_addr, dut.memory.cpu_write, dut.memory.cpu_line_read,
                 tb_cycle, dut.memory.tram_select, dut.memory.open_select,
                 dut.memory.cg_win_select, dut.memory.gvram_select,
                 dut.memory.map_valid, dut.memory.mem_valid,
                 dut.memory.win_cpu_ready, dut.memory.open_cpu_ready,
                 dut.memory.gvram_cpu_ready,
                 dut.memory.map_cpu_ready, dut.memory.u_gvram_arb.gstate,
                 dut.memory.u_gvram_arb.cc_valid,
                 dut.memory.u_gvram_arb.cc_ready, dut.memory.u_gvram_arb.cc_done,
                 dut.memory.u_gvram_arb.cpu_resp_valid, dut.memory.u_gvram_arb.cpu_line_word_valid,
                 dut.memory.loader_owns);
        $display("MEMWEDGE2 gvram cpu_valid=%b cs=%0d owns_plain=%b owns_grcg=%b owns_egc=%b egc_gate=%b grcg_expand_gate=%b c_cl_valid=%b cc_write=%b cc_addr=%04x win_plane=%0d win_offset=%04x c_lane=%0d",
                 dut.memory.u_gvram_arb.cpu_valid, dut.memory.u_gvram_arb.cs,
                 dut.memory.u_gvram_arb.cc_owns_plain, dut.memory.u_gvram_arb.cc_owns_grcg,
                 dut.memory.u_gvram_arb.cc_owns_egc, dut.memory.u_gvram_arb.egc_gate,
                 dut.memory.u_gvram_arb.grcg_expand_gate, dut.memory.u_gvram_arb.c_cl_valid,
                 dut.memory.u_gvram_arb.cc_write, dut.memory.u_gvram_arb.cc_addr,
                 dut.memory.u_gvram_arb.win_plane, dut.memory.u_gvram_arb.win_offset,
                 dut.memory.u_gvram_arb.cc_lane_be);
        $fatal(1, "TB_PC9821_USERDISK: FAIL (a memory access at %08x was never ready: the responder for that route is wedged and the CPU cannot make progress)",
               dut.memory.cpu_addr);
      end
    end else if (!dut.memory.cpu_valid || dut.memory.cpu_ready) begin
      wedge_cycles = 0;
    end
  end

  reg bnd_trace_en = 1'b0;
  integer bnd_n = 0;
  initial begin
    if ($test$plusargs("BOUNDARY_TRACE")) bnd_trace_en = 1'b1;
  end
  always @(posedge clk_sys) begin
    if (bnd_trace_en && bnd_n < 24 &&
        dut.memory.cpu_addr >= 32'h01FF_FF00 && dut.memory.cpu_addr < 32'h0200_1000 &&
        dut.memory.cpu_valid && !dut.memory.cpu_ready) begin
      $display("BOUNDARY cyc=%0d addr=%08x wr=%b line=%b | sel tram=%b open=%b cg=%b gvram=%b map=%b | loader_owns=%b",
               tb_cycle, dut.memory.cpu_addr, dut.memory.cpu_write, dut.memory.cpu_line_read,
               dut.memory.tram_select, dut.memory.open_select,
               dut.memory.cg_win_select, dut.memory.gvram_select,
               dut.memory.map_valid, dut.memory.loader_owns);
      bnd_n = bnd_n + 1;
    end
  end

  task automatic dump_timeout_state;
    integer w, i;
    begin
      $display("TIMEOUT CPU %04x:%08x pc=%08x cyc=%0d base=%08x pe=%b", cpu_cs, cpu_eip,
               pc_now, tb_cycle, cpu_cs_base, cpu_pe);
      $display("RASTER vline=%0d hdot=%0d HTOTAL=%0d VTOTAL=%0d VACTIVE=%0d VFP=%0d VSYNC_W=%0d in_vsync=%b vs_sync_ff=%b de_ff=%b gdc_start=%b pixel_ce=%b",
               dut.u_crtc.vline, dut.u_crtc.hdot, dut.u_crtc.HTOTAL, dut.u_crtc.VTOTAL,
               dut.u_crtc.VACTIVE, dut.u_crtc.VFP, dut.u_crtc.VSYNC_W,
               dut.u_crtc.in_vsync, dut.u_crtc.vs_sync_ff, dut.u_crtc.de_ff,
               dut.u_crtc.gdc_start, dut.u_crtc.pixel_ce);
      $display("RASTER sync_live=%02x%02x%02x%02x%02x%02x%02x%02x HACTIVE=%0d HS_ON=%0d HS_OFF=%0d VS_ON=%0d VS_OFF=%0d VBP=%0d",
               dut.u_crtc.sync_live[0], dut.u_crtc.sync_live[1], dut.u_crtc.sync_live[2],
               dut.u_crtc.sync_live[3], dut.u_crtc.sync_live[4], dut.u_crtc.sync_live[5],
               dut.u_crtc.sync_live[6], dut.u_crtc.sync_live[7],
               dut.u_crtc.HACTIVE, dut.u_crtc.HS_ON, dut.u_crtc.HS_OFF,
               dut.u_crtc.VS_ON, dut.u_crtc.VS_OFF, dut.u_crtc.VBP);
      $display("CG RECORD STORES mask=%08x n818=%0d n819=%0d (bit n = a commit at store 0x800+n)",
               cg_wr_mask, cg_wr_count[5'h18], cg_wr_count[5'h19]);
      $display("MARKER CHECK boot1 reads: %02x %02x %02x %02x   boot2 reads: %02x %02x %02x %02x (reset_after_repair=%b)",
               pass1_read[0], pass1_read[1], pass1_read[2], pass1_read[3],
               chk_read[0], chk_read[1], chk_read[2], chk_read[3], did_reset);
      $display("LOW RAM 0000-03FF (32 bytes per row):");
      for (integer r = 0; r < 32; r = r + 1) begin
        $write("  %04x:", r * 32);
        for (integer c = 0; c < 32; c = c + 1)
          $write(" %02x", ram[(r * 32 + c) >> 2] >> (((r * 32 + c) % 4) * 8) & 8'hFF);
        $write("\n");
      end
      dump_pc_samples;
      dump_pc_tail;
      dump_sdip_history();
      dump_io_history();
      $display("TIMEOUT IO reads=%0d writes=%0d last=%04x",
               dut.iobus.unmapped_reads, dut.iobus.unmapped_writes,
               dut.iobus.last_unmapped_port);
      $display("TIMEOUT IOBUS state=%0d addr=%04x wr=%0d be=%b valid=%0d ready=%0d flush_req=%0d flush_done=%0d devwait=%0d dev_rd=%0d dev_wr=%0d",
               dut.iobus.state, dut.iobus.port_addr, dut.iobus.request_write,
               dut.iobus.pending_be, dut.iobus.cpu_valid, dut.iobus.cpu_ready,
               dut.iobus.mapping_flush_required, dut.iobus.flush_done,
               dut.iobus.device_rd_wait, dut.iobus.device_io_rd,
               dut.iobus.device_io_wr);
      $display("GATE ide_en=%b rom_ide=%b d8=%02x top_bank=%x",
               dut.iobus.ide_rom_enable, dut.iobus.rom_gate_ide,
               dut.iobus.pci_d8_select, dut.iobus.top_bank);
      // 0xF8E90 candidate-drive byte: pack BIOS-top slot BANK7@0x0E90 before any gated store, then the top-window shadow.
      $display("DRIVEBYTE pack[02020E90]=%02x shadow[02158E90]=%02x (shadow is authoritative once gated)",
               ram_byte(sdram_pack_lo + 32'h0002_0000 + 32'h0E90),
               ram_byte(sdram_pack_lo + 32'h0010_0000 + 32'h0005_8000 + 32'h0E90));
      $display("TIMEOUT ATA state=%0d status=%02x error=%02x lba=%08x",
               dut.ata.xfer_state, dut.ata.status_reg, dut.ata.error_reg,
               dut.ata.current_lba);
      $display("ATA dbg state=%02x cmds=%0d last=%02x aborts=%0d cyl_word=%0d cap=%0d",
               dut.ata.dbg_state, dut.ata.dbg_cmd_cnt, dut.ata.dbg_last_cmd,
               dut.ata.dbg_abort_cnt, dut.ata.current_cylinders,
               dut.ata.capacity);
      $write("IO RING (oldest first, r/w):");
      for (w = 0; w < io_ring_n; w = w + 1) begin
        i = (io_ring_idx - io_ring_n + w + 48) % 24;
        $write(" %s%04x", io_ring_wr[i] ? "w" : "r", io_ring_port[i]);
      end
      $write("\n");
      $display("USERDISK: reached IPL = %0d", saw_ipl);
      $write("ATA CMD HISTORY (oldest first), cmd(sec_count,drv_head):");
      for (w = 0; w < ata_cmd_n; w = w + 1) begin
        i = (ata_cmd_idx - ata_cmd_n + w + 32) % 16;
        $write(" %02x(%02x,%02x)", ata_cmd_hist[i], ata_cmd_scnt[i],
               ata_cmd_head[i]);
      end
      $write("\n");
      $display("TIMEOUT RAM 04F8=%08x 04FC=%08x 0500=%08x",
               ram[24'h0004F8 >> 2], ram[24'h0004FC >> 2],
               ram[24'h000500 >> 2]);
      $write("MEM 1FC00: ");
      for (w = 0; w < 16; w = w + 1)
        $write("%08x ", ram[(24'h001FC00 >> 2) + w]);
      $write("\n");
      $write("MEM 1D000: ");
      for (w = 0; w < 16; w = w + 1)
        $write("%08x ", ram[(24'h001D000 >> 2) + w]);
      $write("\n");
      $write("MEM 1D3C8: ");
      for (w = 0; w < 16; w = w + 1)
        $write("%08x ", ram[(24'h001D3C8 >> 2) + w]);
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
    ioctl_download = 1;

    for (integer i = 0; i < 16'h4000; i = i + 1)
      send_word(i * 2, pack_words[i]);
    for (integer i = 0; i < 16'hC000; i = i + 1)
      send_word(27'h0010000 + i * 2, pack_words[17'h08000 + i]);
    for (integer i = 0; i < 2048; i = i + 1)
      send_word(27'h0030000 + i * 2, pack_words[17'h18000 + i]);
    // ROM banks behind port 0x043F: the ITF selects bank 3 into the 0xF8000 window at BANK4@0x253E (the D8000 window shows 8 KiB).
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
`else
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
      void'($value$plusargs("ARTIC_BOOST=%d", artic_boost));
        void'($value$plusargs("VSYNC_BOOST=%d", vsync_boost));
      past_ipl = $test$plusargs("PAST_IPL") || seq_en;
      if ($test$plusargs("STOP_ON_DRIVEBYTE")) stop_on_drivebyte = 1'b1;
      void'($value$plusargs("CAL_TRACE=%d", cal_trace_at));
      while (tb_cycle < budget && !stop_now && (!saw_ipl || past_ipl) && !stalled) @(posedge clk_sys);
      if (saw_ipl)
        $display("MEASURE reached the IPL at cyc=%0d (stopped early on success)", tb_cycle);
      if (stalled)
        $display("MEASURE stopped on a stall: pc=%08x unchanged for %0d cycles (cyc=%0d)",
                 pc_now, pc_same_cycles, tb_cycle);
      if (stop_now || stalled)
        $display("MEASURE stopped early, verdict skipped (this was a measurement run)");
      dump_tram_text;
      dump_pc_tail;
      dump_cal_trace;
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
    $write("USERDISK FINAL CS:EIP=", cpu_cs, ":", cpu_eip,
           " base=", cpu_cs_base, " pe=", cpu_pe, "\n");
    if (!rom_call_seen)
      $display("ROM CALL: never reached segment D800 (the boot stopped before the BIOS's option-ROM call)");
    else if (!rom_call_open)
      $display("ROM CALL: BAD -- the guest executed at pc=%08x with the 0xD8000 window CLOSED (0x053D bit 4 clear), so it ran guest RAM",
               rom_call_pc);
    else
      $display("ROM CALL: window open at pc=%08x cyc=%0d", rom_call_pc, rom_call_cycle);
    $write("TRAM: ");
    for (integer i = 0; i < 80; i = i + 1)
      $write("%c", dut.u_crtc.u_text_mem.u_tram.ram[i*2]);
    $write("\n");

    $display("DIPREC cold boot: record accepted (stage 0x05) = %0d, repair wrote store 0x811 = %0d",
             record_accepted, record_repair_write);
    // The Xe10 (docs/probes/FDMODE-XE10-FDM0/FDMF3/FDMF1/FDMF0.TXT and XE10CFG-XE10-CFG0/CFGF3/CFGF1/CFGF0.TXT):
    //   auto (1M)   0x00BE FB  0x500 03  0x55C/0x55D 03/01   (position 0, the default)
    //   1M          0x00BE FF  0x500 03  0x55C/0x55D 03/01   (position 1)
    //   auto (640K) 0x00BE F0  0x500 05  0x55C/0x55D 00/31
    //   640K        0x00BE F4  0x500 05  0x55C/0x55D 00/31
    begin : floppy_mode_report
      reg [7:0] be, want_be, want_500, want_55c, want_55d;
      reg       m640;
      be = {4'b1111, ~dut.iobus.fdc.fd_640k,
            ~dut.iobus.fdc.fd_auto, dut.iobus.fdc.chgreg[1:0]};
      m640     = floppy_mode_osd[1];
      case (floppy_mode_osd)
        2'd0:    want_be = 8'hFB;
        2'd1:    want_be = 8'hFF;
        2'd2:    want_be = 8'hF0;
        default: want_be = 8'hF4;
      endcase
      want_500 = m640 ? 8'h05 : 8'h03;
      want_55c = m640 ? 8'h00 : 8'h03;
      want_55d = m640 ? 8'h31 : 8'h01;
      $display("FLOPPY MODE position=%0d: 0x00BE=%02x 0x500=%02x 0x55C=%02x 0x55D=%02x (want %02x %02x %02x %02x)",
               floppy_mode_osd, be, ram_byte(24'h000500), ram_byte(24'h00055C),
               ram_byte(24'h00055D), want_be, want_500, want_55c, want_55d);
    end
    $display("GDC CLOCK work area 0000:054D = %02x (bit 5 strap copy = %0d, bit 2 games' flag = %0d, OSD 5 MHz = %0d; the machine measures 0x50, this suite's core run 0x10)",
             ram_byte(24'h00054D), ram_byte(24'h00054D)[5], ram_byte(24'h00054D)[2],
             gdc_5mhz);
    $display("GDC CLOCK sampled last=%02x (bit 5 = %0d, bit 2 = %0d), ever seen: bit 5 = %0d, bit 2 = %0d",
             wa54d_last, wa54d_last[5], wa54d_last[2], wa54d_b5_seen, wa54d_b2_seen);
    if (wa54d_last[5] !== gdc_5mhz)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (work-area 0x54D bit 5 = %0d, want %0d: the BIOS did not publish the port-0x31 GDC-clock strap at POST, so the OSD's GDC Clock field cannot reach the games)",
             wa54d_last[5], gdc_5mhz);
    if (wa54d_last[2] !== gdc_5mhz)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (work-area 0x54D bit 2 = %0d, want %0d: the games' GDC-clock flag did not follow the strap, so TH03's gate and TH01's SCROLL im bit would read the wrong clock)",
             wa54d_last[2], gdc_5mhz);
    $display("GDC CLOCK ASSERTED: 0x54D bit 5 and bit 2 both follow the OSD field (5 MHz = %0d; bit 5 ever set = %0d, bit 2 ever set = %0d)",
             gdc_5mhz, wa54d_b5_seen, wa54d_b2_seen);
    $display("ITF STAGE: stage 0x0B reached after 0x05 = %0d (the 0x9894 bit-3-clear branch at 0xFCAF3)",
             stage_0b_reached && !stage_0b_before_05);
    // the ITF's re-entry marker is a phase-1 stage 0x01 write (BANK4@0xFC09D).
    $display("MODE RESET: requests=%0d stage sequence restarted=%0d (stage 0x01 re-written after the reset)",
             mode_reset_count, stage_restart_seen);
    $display("RESET VECTOR: re-entered F800:4000 after the out 0xF0 reset = %0d", reset_vector_entry);
  $display("PACKWATCH pack_lo=%08x pack_writes=%0d above_ram_writes=%0d sdram_top=%08x",
           sdram_pack_lo, pack_writes, above_ram_writes, sdram_top);
  $display("ARTICWAIT entries=%0d big-settle=%0d | id1 n=%0d ticks=%0d cyc=%0d max=%0d | id2 n=%0d ticks=%0d cyc=%0d max=%0d | id3 n=%0d ticks=%0d cyc=%0d max=%0d | id4 n=%0d ticks=%0d cyc=%0d max=%0d | boost-entries=%0d | authentic-wait-cycles=%0d",
           wait_n, wait_big,
           wait_cnt[1], wait_ticks[1], wait_cost[1], wait_max[1],
           wait_cnt[2], wait_ticks[2], wait_cost[2], wait_max[2],
           wait_cnt[3], wait_ticks[3], wait_cost[3], wait_max[3],
           wait_cnt[4], wait_ticks[4], wait_cost[4], wait_max[4], artic_boost_n,
           longint'(((wait_ticks[1] + wait_ticks[2] + wait_ticks[3] + wait_ticks[4]) * 64'd4069) / 64'd25));
  $display("IDEWAIT3 BX 3386=%0d CD=%0d CC3=%0d 77D3=%0d other=%0d",
           wait_bx_3386, wait_bx_cd, wait_bx_cc3, wait_bx_77d3, wait_bx_other);
  $display("HPS reqs=%0d rd2ack avg=%0d max=%0d | ack2done avg=%0d max=%0d | total avg=%0d max=%0d cycles (model, same-cycle-ack backend)",
           hps_req_n,
           hps_req_n ? (hps_rd2ack_sum/hps_req_n) : 0, hps_rd2ack_max,
           hps_req_n ? (hps_ack2done_sum/hps_req_n) : 0, hps_ack2done_max,
           hps_req_n ? (hps_total_sum/hps_req_n) : 0, hps_total_max);

    if (stop_now || stalled || past_ipl) begin
      $display("TB_PC9821_USERDISK: MEASURED (stopped early: %0s, pc=%08x held %0d cycles)",
               stalled ? "stall" : (past_ipl && saw_ipl ? "past IPL" : "by request"),
               pc_now, pc_same_cycles);
      $finish;
    end else begin
  // ==== VERDICT ====
    if (rom_call_seen && !rom_call_open)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (executed in segment D800 at %08x with the option-ROM window closed)",
             rom_call_pc);
    if (record_repair_write)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (the ITF ran its configuration-record repair: store 0x811 <- 0xC1; the record was not present or not accepted)");
    if (!record_accepted)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (the ITF never wrote stage 0x05 to port 0x610: the CG-window record was not accepted)");
    // Stage 0x0B has one writer, BANK4@0xFCB19 (bit-3-clear branch of the 0x9894 test at 0xFCAF3); the other branch is `out 0xF0` at 0xFCB11.
    if (!stage_0b_reached)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (the ITF never wrote stage 0x0B to port 0x610: the 0x9894 bit-3 gate diverted into the out 0xF0 CPU-mode reset at 0xFCB11)");
    if (stage_0b_before_05)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (stage 0x0B appeared before stage 0x05: the 0x610 marker was not the ITF's own order)");
    // The ITF PIT self-test BANK4@0x038F halts at BANK4@0x01E1E7 (TIMER ERROR) on failure.
    if (stage_1f_reached && !stage_20_after_1f)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (the ITF's PIT self-test at BANK4@0x038F failed: stage 0x20 was never written after stage 0x1F, so POST halted with TIMER ERROR at BANK4@0x01E1E7 -- one I/O access no longer outlasts one 2.4576 MHz PIT tick, see pc9821_iobus's IO_ACCESS_CYCLES)");
    if (!reset_vector_entry)
      $fatal(1, "TB_PC9821_USERDISK: FAIL (the out 0xF0 reset vector did not re-enter F800:0x4000: the CPU did not resume the ITF)");
    if (saw_ipl) begin
      $display("VIDEO nonblack_pixels=%0d of %0d active",
               nonblack, cap_de);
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
      $fatal(1, "TB_PC9821_USERDISK: FAIL (guest never reached 1FC0:0000; longest same-PC run pc=%08x for %0d cycles, %0d of them with a microcoded instruction in flight -- nearly all of them means a LONG INSTRUCTION, near zero means a wedge)",
             pc_now, pc_same_max, pc_same_uc_max);
    end
    end
  end

endmodule
