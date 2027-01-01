`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_IDENT_WINDOW:
// Every IDENTIFY DEVICE word reaches the guest correct through the real pc9821_iobus at the tightest access rate the bus accepts, so a page word that the drive presents one clock after its word pointer moves is never seen stale: after IDENTIFY, the 256 words are read as back-to-back 16-bit data-port accesses (REP INSW, cpu_valid raised again on the first idle cycle after the bus's one-cycle accept gap), as 0x0640/0x0641 byte pairs (INSB), and again from word 0 straight after a second IDENTIFY issued mid-page with no status poll, each compared with the machine's own capture (docs/probes/IDE.TXT IDW rows, the 7,880,544-sector drive at its post-BIOS 8-head/17-sector geometry, word 255 recomputed as the ATA integrity word as tb_pc9821_ata_identify does); a monitor on the data-lane samples measures the clocks between the word pointer's last move and the next data-lane sample and fails if any sample lands in the clock right after a move. ATA/ATAPI-6 PIO mode 4's shortest cycle time t0 is 120 ns, six 50 MHz clocks, so a device answering 20 ns after its pointer moves is inside every PIO mode's cycle.

module tb_pc9821_ata_ident_window;

  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;

  reg  [31:0] cpu_addr = 0, cpu_din = 0;
  reg  [3:0]  cpu_be = 0;
  reg         cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;
  reg  [7:0]  debug_status = 8'hA5;
  reg         cal_cdat = 0;
  wire [6:0]  cfg_ram_mib = 7'd0;
  wire        cfg_seed_en = 1'b0;
  reg         triple_fault_reset = 1'b0;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;

  wire        device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire  [7:0] device_io_din;
  wire  [7:0] device_io_dout;
  reg         device_rd_wait = 1'b0;
  reg         device_rd_hold = 1'b0;

  wire [3:0]  top_bank;
  wire        sound_extend;
  wire        ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
  wire [7:0]  win0_sel;
  wire       win0_sel_moved;
  wire        sys16m_en;
  wire        a20_enable, cpu_reset_req;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire [7:0]  post_code;
  wire        post_write;
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;
  wire [3:0]  dbg_gate;
  wire [7:0]  dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  wire [15:0] dbg_last_io_addr;
  wire  [7:0] dbg_last_io_data;
  wire        dbg_last_io_rd, dbg_last_io_wr;
  wire        dbg_last_io_stb;
  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  wire [1:0]  ems_state;
  reg         egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  wire       sdip_seed_pulse;
  wire        top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

  // ==== DUT ====
  reg device_wr_wait = 1'b0;
  reg [10:0] gdc_ff2_state = 11'd0;
  wire        mouse_irq;
  reg  [24:0] ps2_mouse = 25'd0;
/* verilator lint_off UNUSEDSIGNAL */
  wire [3:0]  fdd_present = 4'd0;
  wire [3:0]  fdd_chg = 4'd0;
  wire        fdd_frame_tick = 1'b0;
  wire        fdd_req, fdd_req_hdr, fdd_adv;
  wire [1:0]  fdd_unit;
  wire [7:0]  fdd_c, fdd_h, fdd_r, fdd_n, fdd_idx, fdd_dout, fdd_hr, fdd_hn, fdd_hs;
  wire        fdd_sdel = 1'b0, fdd_scrc = 1'b0;
  wire [1:0]  fdd_sierr = 2'd0;
  wire        fdd_ord, fdd_del;
  wire [7:0]  fdd_hc = 8'd0, fdd_hh = 8'd0;
  wire [1:0]  fdd_swc = 2'd0;
  wire [7:0]  fdd_tc;
  wire        fdd_hd;
  wire        fdd_mf;
  wire        fdd_2hd;
  wire        fdd_rpm;
  wire        fdd_ready = 1'b1, fdd_rdy = 1'b0, fdd_hdrv = 1'b0, fdd_err = 1'b0;
  wire [31:0] dma_mem_addr, dma_mem_din;
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
  wire [3:0]  dma_mem_be;
  wire        dma_mem_req, dma_mem_we;
  wire        dma_mem_ready = 1'b0;
  wire [31:0] dma_mem_dout = 32'd0;
  wire        dma_mem_resp_valid = 1'b0;
/* verilator lint_on UNUSEDSIGNAL */
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  wire [1:0] d8_bank;

  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) bus (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs, opna_cs,
       pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs, ata_cs;

  wire [7:0] ata_io_dout;
  reg  [31:0] ata_capacity = 32'd7880544;   // docs/probes/IDE.TXT: the captured drive's 0x783F60 sectors
  wire        mounted = 1'b1, readonly = 1'b0;
  wire        ata_block_read, ata_block_write;
  wire [31:0] ata_block_lba;
  reg         ata_block_done = 0, ata_block_error = 0;
  reg         ata_buf_we = 0;
  reg  [7:0]  ata_buf_addr = 0;
  reg  [15:0] ata_buf_data = 0;
  wire [7:0]  ata_buf_rd_addr;
  wire [15:0] ata_buf_rd_data;
  wire        ata_irq;
  wire [7:0]  ata_dbg_state;
  wire [31:0] ata_dbg_cmd;

  assign device_io_dout = ata_cs ? ata_io_dout : 8'hC3;

  `PC9821_ATA_ADDR_DECODE(ata_dec, device_io_addr)
  pc9821_ata ata (

      .clk(clk), .rst_n(!reset),
      .io_rd(device_io_rd && ata_cs), .io_wr(device_io_wr && ata_cs),
      .tf_sel(ata_dec_tf_sel), .tf_reg(ata_dec_tf_reg), .ctl_sel(ata_dec_ctl_sel), .ctl_addr(ata_dec_ctl_addr), .aux_sel(ata_dec_aux_sel), .aux_reg(ata_dec_aux_reg), .io_din(device_io_din), .io_dout(ata_io_dout),
      .mounted(mounted), .readonly(readonly), .capacity(ata_capacity),
      .block_read(ata_block_read), .block_write(ata_block_write),
      .block_lba(ata_block_lba),
      .block_done(ata_block_done), .block_error(ata_block_error),
      .block_buf_we(ata_buf_we), .block_buf_addr(ata_buf_addr),
      .block_buf_data(ata_buf_data),
      .block_rd_addr(ata_buf_rd_addr), .block_rd_data(ata_buf_rd_data),
      .irq(ata_irq), .dbg_state(ata_dbg_state), .dbg_cmd(ata_dbg_cmd)
  );

  integer errors = 0;
  integer cycle = 0;
  always @(posedge clk) cycle = cycle + 1;

  task automatic fail(input [8*96-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== MONITOR ====
  // The IDENTIFY word pointer moves on the posedge of a 0x0641 read in X_PIO_IDENT (dbg_state[4:2]==2)
  // or a 0x064E IDENTIFY (0xEC) command write.
  reg        ptr_moved_q = 1'b0;
  integer    ptr_moved_at = 0;
  integer    min_gap = 1 << 30;
  integer    lane_samples = 0;
  integer    gap;
  always @(posedge clk) begin
    if (reset) ptr_moved_q <= 1'b0;
    else ptr_moved_q <= (device_io_rd && ata_cs && (ata_dbg_state[4:2] == 3'd2) && (device_io_addr == 16'h0641)) ||
                        (device_io_wr && ata_cs && (device_io_addr == 16'h064E) && (device_io_din == 8'hEC));
  end
  always @(negedge clk) begin
    if (ptr_moved_q) ptr_moved_at = cycle;
    if (device_io_rd && ata_cs && ata_dbg_state[4:2] == 3'd2 &&
        (device_io_addr == 16'h0640 || device_io_addr == 16'h0641)) begin
      gap = cycle - ptr_moved_at;
      if (gap < min_gap) min_gap = gap;
      lane_samples = lane_samples + 1;
    end
  end

  // ==== STIMULUS ====
  // One access, valid raised on the first idle cycle and dropped on the cycle ready is seen.
  task automatic io_tight(input [15:0] port, input [3:0] be, input wr, input [31:0] din,
                          output [31:0] dout);
    integer waited;
    begin
      while (cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_addr = {16'd0, port[15:2], 2'b00};
      cpu_be = be;
      cpu_write = wr;
      cpu_din = din;
      cpu_valid = 1'b1;
      waited = 0;
      @(negedge clk);
      while (!cpu_ready) begin
        @(negedge clk);
        waited = waited + 1;
        if (waited > 5000) begin
          fail("an I/O access never became ready");
          return;
        end
      end
      dout = cpu_dout;
      cpu_valid = 1'b0;
      cpu_be = 4'b0;
    end
  endtask

  task automatic write_byte(input [15:0] port, input [7:0] data);
    reg [31:0] wdata, ignored;
    begin
      wdata = 32'd0;
      wdata[{port[1:0], 3'b000} +: 8] = data;
      io_tight(port, 4'b0001 << port[1:0], 1'b1, wdata, ignored);
    end
  endtask

  task automatic read_byte(input [15:0] port, output [7:0] data);
    reg [31:0] got;
    begin
      io_tight(port, 4'b0001 << port[1:0], 1'b0, 32'd0, got);
      data = got[{port[1:0], 3'b000} +: 8];
    end
  endtask

  task automatic insw(output [15:0] data);
    reg [31:0] got;
    begin
      io_tight(16'h0640, 4'b0011, 1'b0, 32'd0, got);
      data = got[15:0];
    end
  endtask

  task automatic insb_pair(output [15:0] data);
    reg [7:0] lo, hi;
    begin
      read_byte(16'h0640, lo);
      read_byte(16'h0641, hi);
      data = {hi, lo};
    end
  endtask

  reg [15:0] want [0:255];
  reg [7:0]  chk;
  reg [7:0]  status;
  reg [15:0] word_value;
  integer    j, n, bad;

  task automatic check_word(input integer pass, input integer index, input [15:0] got);
    begin
      if (got !== want[index]) begin
        if (bad < 8)
          $display("  pass %0d word %0d: rtl=0x%04x want=0x%04x", pass, index, got, want[index]);
        bad = bad + 1;
      end
    end
  endtask

  initial begin
    for (j = 0; j < 256; j = j + 1) want[j] = 16'h0000;
    want[0] = 16'h044A; want[1] = 16'h1E8A; want[3] = 16'h0010;
    want[4] = 16'h7E00; want[5] = 16'h0200; want[6] = 16'h003F;
    want[10] = 16'h3832; want[11] = 16'h3439; want[12] = 16'h3139;
    want[13] = 16'h3334; want[14] = 16'h3131; want[15] = 16'h3932;
    want[16] = 16'h2020; want[17] = 16'h2020; want[18] = 16'h2020;
    want[19] = 16'h2020;
    want[20] = 16'h0002; want[21] = 16'h0002; want[22] = 16'h0004;
    want[23] = 16'h4135; want[24] = 16'h552E; want[25] = 16'h3132;
    want[26] = 16'h3030;
    want[27] = 16'h5155; want[28] = 16'h414E; want[29] = 16'h5455;
    want[30] = 16'h4D20; want[31] = 16'h4649; want[32] = 16'h5245;
    want[33] = 16'h4241; want[34] = 16'h4C4C; want[35] = 16'h2043;
    want[36] = 16'h5220;
    want[37] = 16'h2020; want[38] = 16'h2020; want[39] = 16'h2020;
    want[40] = 16'h2020; want[41] = 16'h2020; want[42] = 16'h2020;
    want[43] = 16'h2020; want[44] = 16'h2020; want[45] = 16'h2020;
    want[46] = 16'h2020;
    want[49] = 16'h0200; want[51] = 16'h0200; want[53] = 16'h0003;
    want[54] = 16'hE259; want[55] = 16'h0008; want[56] = 16'h0011;
    want[57] = 16'h3F48; want[58] = 16'h0078;
    want[60] = 16'h3F60; want[61] = 16'h0078;
    want[64] = 16'h0003;
    want[82] = 16'h4000;
    want[93] = 16'h4000;
    want[217] = 16'h0001;
    chk = 8'h00;
    for (j = 0; j < 255; j = j + 1)
      chk = chk - want[j][7:0] - want[j][15:8];
    chk = chk - 8'hA5;
    want[255] = {chk, 8'hA5};

    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    repeat (80) @(posedge clk);
    bad = 0;

    write_byte(16'h0432, 8'h00);

    // REP INSW.
    write_byte(16'h064E, 8'hEC);
    read_byte(16'h074C, status);
    if (status !== 8'h58) fail("IDENTIFY did not present DRQ");
    for (n = 0; n < 256; n = n + 1) begin
      insw(word_value);
      check_word(1, n, word_value);
    end
    read_byte(16'h074C, status);
    if (status !== 8'h50) fail("the page did not end READY|DSC after REP INSW");

    // INSB pairs.
    write_byte(16'h064E, 8'hEC);
    read_byte(16'h074C, status);
    if (status !== 8'h58) fail("the second IDENTIFY did not present DRQ");
    for (n = 0; n < 256; n = n + 1) begin
      insb_pair(word_value);
      check_word(2, n, word_value);
    end

    // A second IDENTIFY mid-page, then words from 0 with no status poll.
    write_byte(16'h064E, 8'hEC);
    for (n = 0; n < 37; n = n + 1) begin
      insw(word_value);
      check_word(3, n, word_value);
    end
    write_byte(16'h064E, 8'hEC);
    for (n = 0; n < 256; n = n + 1) begin
      insw(word_value);
      check_word(4, n, word_value);
    end
    read_byte(16'h074C, status);
    if (status !== 8'h50) fail("the restarted page did not end READY|DSC");

    // ==== CHECKS ====
    $display("IDENTWIN lane samples=%0d, fewest clocks from a pointer move to a data-lane sample=%0d",
             lane_samples, min_gap);
    if (bad != 0) fail("an IDENTIFY word reached the guest different from the capture");
    if (lane_samples != 2 * (256 + 256 + 37 + 256)) fail("the data lanes were not each sampled once a byte");
    if (min_gap < 1) fail("a data lane was sampled in the clock after the word pointer moved");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_IDENT_WINDOW: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_IDENT_WINDOW: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_ATA_IDENT_WINDOW: TIMEOUT");
  end

endmodule
