`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The ARTIC counter restarts at a software reboot: after a write of 0x01 to port 0x0534 the four bytes at 0x005C-0x005F read a count near zero, and the counter runs on from there at the same rate (docs/probes/KIT1-XE10-BOOTLOG.TXT: after each RBOOT the Xe10's ARTIC at the next boot's first command reads that boot's own length). A write of 0x00 to 0x0534 does not restart it.

module tb_pc9821_artic_reboot;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;
  reg [31:0] cpu_addr = 0, cpu_din = 0;
  reg [3:0] cpu_be = 0;
  reg cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire cpu_ready, cpu_resp_valid;
  reg [7:0] debug_status = 8'hA5;
  wire device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire [7:0] device_io_din;
  reg [7:0] device_io_dout = 8'hC3;
  reg       device_rd_wait = 1'b0;
  wire [3:0] top_bank;
  wire sound_extend;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  wire ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire a20_enable, cpu_reset_req;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire [7:0] post_code;
  wire post_write;
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;
  wire [3:0] dbg_gate;
  wire [7:0] dbg_itf_stage;
  wire [15:0] dbg_artic_hi;
  wire [15:0] dbg_last_io_addr;
  wire  [7:0] dbg_last_io_data;
  wire        dbg_last_io_rd;
  wire        dbg_last_io_wr;
  wire        dbg_last_io_stb;
  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;
  reg        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  integer     egc_shift_pulses = 0;

  // ==== DUT ====
  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

  reg device_rd_hold = 1'b0;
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

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  // ==== CHECKS ====
  localparam integer TICK_CLKS = 163;   // 50 MHz / 307200 Hz, rounded up
  integer werrors = 0;

  task automatic access(input [15:0] port_, input [3:0] be_, input we_, input [31:0] d_, output [31:0] got);
    begin
      @(negedge clk);
      cpu_addr  = {16'd0, port_[15:2], 2'b00};
      cpu_be    = be_;
      cpu_write = we_;
      cpu_din   = d_;
      cpu_valid = 1;
      @(posedge clk);
      while (!cpu_ready) @(posedge clk);
      @(negedge clk);
      got = cpu_dout;
      cpu_valid = 0; cpu_be = 0; cpu_write = 0;
      repeat (4) @(posedge clk);
    end
  endtask

  // 0x5C = cnt[7:0], 0x5D = 0x5E = cnt[15:8], 0x5F = cnt[23:16].
  task automatic read_count(output [23:0] cnt);
    reg [31:0] d;
    begin
      access(16'h005C, 4'b1111, 1'b0, 32'd0, d);
      cnt = {d[31:24], d[15:0]};
    end
  endtask

  task automatic expect_range(input [8*28-1:0] what, input [23:0] got, input integer lo, input integer hi);
    begin
      $display("%0s: %0d ticks (want %0d..%0d)", what, got, lo, hi);
      if (got < lo || got > hi) werrors = werrors + 1;
    end
  endtask

  reg [31:0] junk;
  reg [23:0] before_, after_, later;

  // ==== STIMULUS ====
  initial begin
    repeat (6) @(posedge clk);
    reset = 0;
    repeat (6) @(posedge clk);
    repeat (400 * TICK_CLKS) @(posedge clk);
    read_count(before_);
    expect_range("before the reboot", before_, 398, 403);

    access(16'h0534, 4'b0001, 1'b1, 32'h0000_0000, junk);
    read_count(after_);
    expect_range("after 0x534 <- 00", after_, before_, before_ + 3);

    access(16'h0534, 4'b0001, 1'b1, 32'h0000_0001, junk);
    read_count(after_);
    expect_range("after 0x534 <- 01", after_, 0, 1);
    while (cpu_reset_req) @(posedge clk);

    repeat (300 * TICK_CLKS) @(posedge clk);
    read_count(later);
    expect_range("300 ticks on", later - after_, 299, 303);
    // ==== VERDICT ====
    if (werrors == 0) begin
      $display("TB_PC9821_ARTIC_REBOOT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ARTIC_REBOOT: FAIL (%0d)", werrors);
  end

  initial begin
    #100_000_000;
    $fatal(1, "TB_PC9821_ARTIC_REBOOT: TIMEOUT");
  end

endmodule
