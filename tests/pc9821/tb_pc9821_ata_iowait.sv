
`timescale 1ns / 1ps
`include "pc9821_ide_addr_decode.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_ATA_IOWAIT:
// The CPU-side cost of an IDE PIO sector read, measured through the real pc9821_iobus instead of a bench-inserted gap: one 16-bit data-port word (0x0640) is ONE bus access that walks two lanes and stalls the CPU for 8 clk_sys, because EVERY lane the access FETCHES pays its own class (the core's rule: docs/probes/IO.TXT prices 0x0640 and 0x0641 only as separate idle byte reads, `in al,dx` with DRQ clear, rows IDED0/IDED1, and no capture times a 16-bit word read or a word read during a data phase) and the min-profile class table puts both IDE data lanes at its FSM floor (IO_MIN_HOLD = 4), so a 512-byte sector's data phase is 256 x 9 = 2304 clk_sys (11.1 MB/s at 50 MHz) and 2048 of those cycles are device-wait; the task file charges the same floor, the fabric holds device_rd_wait/device_rd_hold low as pc9821_system's decode does for every ATA port, so the measured cost is the class and nothing else, and the 256 words are byte-exact against a synthetic disk image with the CPU's own view of the port.

module tb_pc9821_ata_iowait;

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
  reg  [31:0] ata_capacity = 32'd100000;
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

  // ==== STIMULUS ====
  task automatic fail(input [8*96-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  function [15:0] sector_word_for(input [31:0] lba, input [7:0] index);
    begin
      sector_word_for = {
          lba[7:0] ^ {index[6:0], 1'b1},
          lba[7:0] ^ {index[6:0], 1'b0}
      };
    end
  endfunction

  localparam integer SD_LAT = 4600;
  reg        ad_active = 0;
  reg [31:0] ad_lba = 0;
  integer    ad_wait = 0;
  integer    ad_index = 0;
  integer    ad_reqs = 0;

  always @(negedge clk) begin
    ata_block_done = 0;
    ata_buf_we = 0;
    if (!ad_active) begin
      if (ata_block_read) begin
        ad_active = 1;
        ad_lba = ata_block_lba;
        ad_wait = SD_LAT;
        ad_index = 0;
        ad_reqs = ad_reqs + 1;
      end
    end else if (ad_wait != 0) begin
      ad_wait = ad_wait - 1;
    end else begin
      ata_buf_we = 1;
      ata_buf_addr = ad_index[7:0];
      ata_buf_data = sector_word_for(ad_lba, ad_index[7:0]);
      if (ad_index == 255) begin
        ad_active = 0;
        ata_block_done = 1;
      end else ad_index = ad_index + 1;
    end
  end

  integer irq_count = 0;
  reg irq_prev = 0;
  always @(posedge clk) begin
    irq_prev <= ata_irq;
    if (ata_irq && !irq_prev) irq_count = irq_count + 1;
  end

  task automatic io_access(input [15:0] port, input [3:0] be, input wr, input [31:0] din,
                           output [31:0] dout, output integer waited, output integer stall);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, port[15:2], 2'b00};
      cpu_be = be;
      cpu_write = wr;
      cpu_din = din;
      cpu_valid = 1'b1;
      waited = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        waited = waited + 1;
        if (waited > 5000) begin
          fail("an I/O access never became ready");
          return;
        end
      end
      stall = waited - 1;
      dout = cpu_dout;
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_be = 4'b0;
      @(negedge clk);
    end
  endtask

  task automatic write_byte(input [15:0] port, input [7:0] data);
    reg [31:0] wdata, ignored;
    integer w, s;
    begin
      wdata = 32'd0;
      wdata[{port[1:0], 3'b000} +: 8] = data;
      io_access(port, 4'b0001 << port[1:0], 1'b1, wdata, ignored, w, s);
    end
  endtask

  task automatic read_byte(input [15:0] port, output [7:0] data);
    reg [31:0] got;
    integer w, s;
    begin
      io_access(port, 4'b0001 << port[1:0], 1'b0, 32'd0, got, w, s);
      data = got[{port[1:0], 3'b000} +: 8];
    end
  endtask

  task automatic read_pio_word(output [15:0] data, output integer waited, output integer stall);
    reg [31:0] got;
    begin
      io_access(16'h0640, 4'b0011, 1'b0, 32'd0, got, waited, stall);
      data = got[15:0];
    end
  endtask

  reg [31:0] tf_dout = 32'd0;
  integer word_waited = 0, word_stall = 0;
  integer sector_waited = 0, sector_stall = 0;
  integer tf_waited = 0, tf_stall = 0, tf_max_waited = 0, tf_max_stall = 0;
  integer drq_cycles = 0;
  reg [7:0] status = 0;
  reg [15:0] word_value = 0;
  integer i, bad_words = 0, t_cmd, t_drq, t_end;
  integer elapsed = 0, mbps_x100 = 0;

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    repeat (2) @(posedge clk);

    write_byte(16'h0432, 8'h00);
    read_byte(16'h0432, status);
    if (status !== 8'h00) fail("the bank select did not read back");

    io_access(16'h0644, 4'b0001, 1'b1, 32'd1, tf_dout, tf_waited, tf_stall);
    tf_max_waited = tf_waited;
    tf_max_stall = tf_stall;
    read_byte(16'h064E, status);
    if (status !== 8'h50) fail("the interface did not read READY|DSC at idle");

    write_byte(16'h0646, 8'h00);
    write_byte(16'h0648, 8'h11);
    write_byte(16'h064A, 8'h00);
    write_byte(16'h064C, 8'hE0);
    t_cmd = cycle;
    write_byte(16'h064E, 8'h20);

    if (ad_reqs != 1) fail("the command did not reach the block adapter exactly once");
    read_byte(16'h074C, status);
    // A READ SECTORS waiting for its sector reads 0xD0: docs/probes/XAUTO2-XE10-IDEKI.TXT RD_0M.
    if (status !== 8'hD0) fail("the command did not enter BSY");

    drq_cycles = 0;
    read_byte(16'h074C, status);
    while (!status[3] && drq_cycles < 20000) begin
      @(negedge clk);
      drq_cycles = drq_cycles + 1;
      read_byte(16'h074C, status);
    end
    t_drq = cycle;
    if (!status[3]) fail("the sector never presented DRQ");

    for (i = 0; i < 256; i = i + 1) begin
      read_pio_word(word_value, word_waited, word_stall);
      if (i == 0) begin
        if (word_waited != 9)
          fail("a 16-bit data-port word delivered in a different number of cycles than 9");
        if (word_stall != 8)
          fail("a 16-bit data-port word stalled the CPU for a different number of cycles than 8");
      end
      if (word_waited != 9 || word_stall != 8)
        fail("a later data-port word's cost differs from the first");
      sector_waited = sector_waited + word_waited;
      sector_stall = sector_stall + word_stall;
      if (word_value !== sector_word_for(32'h001100, i[7:0])) begin
        if (bad_words < 4)
          $display("MISMATCH word=%0d got=%04x want=%04x", i, word_value,
                   sector_word_for(32'h001100, i[7:0]));
        bad_words = bad_words + 1;
      end
    end
    t_end = cycle;

    read_byte(16'h074C, status);
    if (status !== 8'h50) fail("the sector did not complete READY|DSC");
    if (ata_dbg_state[4:2] !== 3'd0) fail("the READ did not return to X_IDLE");
    if (ad_reqs != 1) fail("a second block request appeared for a one-sector read");
    if (irq_count != 1) fail("exactly one IRQ edge was expected for the sector");
    if (bad_words != 0) fail("the sector's data was not byte-exact");

    // ==== CHECKS ====
    elapsed = t_end - t_cmd;
    mbps_x100 = (512 * 50 * 100) / sector_waited;
    $display("PIOCOST word: delivered=%0d stall=%0d | sector: words=%0d delivered=%0d stall=%0d",
             word_waited, word_stall, 256, sector_waited, sector_stall);
    $display("PIOCOST taskfile: delivered=%0d stall=%0d (0x0644 write)", tf_max_waited, tf_max_stall);
    $display("PIOCOST command: DRQ after %0d cycles (%0d SD_LAT), sector end-to-end %0d cycles",
             t_drq - t_cmd, SD_LAT, elapsed);
    $display("PIOCOST data phase: %0d clk_sys = %0.1f us at 50 MHz, %0.2f MB/s",
             sector_waited, sector_waited * 0.02, mbps_x100 / 100.0);
    if (sector_waited != 256 * 9) begin
      $display("FAIL the data phase delivered %0d cycles for 256 words, not 2304",
               sector_waited);
      errors = errors + 1;
    end
    if (sector_stall != 256 * 8) begin
      $display("FAIL the data phase stalled the CPU for %0d cycles, not 2048",
               sector_stall);
      errors = errors + 1;
    end
    if (tf_max_waited != 5 || tf_max_stall != 4) begin
      $display("FAIL a task-file access cost delivered=%0d stall=%0d, not 5/4",
               tf_max_waited, tf_max_stall);
      errors = errors + 1;
    end
    if ((t_drq - t_cmd) < SD_LAT) begin
      $display("FAIL the sector presented DRQ in %0d cycles, before its own fetch (%0d)",
               t_drq - t_cmd, SD_LAT);
      errors = errors + 1;
    end
    if ((t_drq - t_cmd) > SD_LAT + 512) begin
      $display("FAIL the command-to-DRQ latency is %0d cycles, over fetch %0d + 512: a bubble or a second fetch",
               t_drq - t_cmd, SD_LAT);
      errors = errors + 1;
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_ATA_IOWAIT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ATA_IOWAIT: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_ATA_IOWAIT: TIMEOUT");
  end

endmodule
