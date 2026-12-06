`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The ARTIC timestamp counter read the way the FIRMWARE reads it - as a 16-bit word at port 0x5E - returns cnt[23:8] on the data lines the guest expects (0x5E mirror of 0x5D in the low byte and 0x5F cnt[23:16] in the high byte) and ADVANCES every 256 ticks, so the deadline the option ROM delay() helper spins on is reachable in 833 us per unit rather than the 213 ms the old four-independent-byte layout produced. Every other bench in this tree drives one byte enable at a time, so the word path the firmware actually uses had no test.
//
// The I/O bus: the A20 gate (masked at power-on, and moved only by 0xF0/0xF2/0xF6 -- the system PPI's port C is a plain latch and not a second control), the 0x534 soft reset (only bit 0 requests one, and it masks A20), the ARTIC timestamp counter, the snoop log over a full sweep, POST writes, and open-bus behaviour.

module tb_pc9821_artic_word;
  reg clk = 0;
  always #5 clk = ~clk;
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
  reg [3:0]  bios_set = 4'd0;      // OSD BIOS set: 0 = PC-9821Xe10 (the default strap)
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
  pc9821_iobus #(.SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  // ==== CHECKS ====
  integer werrors = 0;
  reg [15:0] wa1, wa2, wa3;
  task automatic read_word(input [15:0] port_, output [15:0] got);
    begin
      @(negedge clk);
      cpu_addr  = {16'd0, port_[15:2], 2'b00};
      cpu_be    = 4'b1100;
      cpu_write = 0;
      cpu_valid = 1;
      @(posedge clk);
      while (!cpu_ready) @(posedge clk);
      @(negedge clk);
      got = cpu_dout[31:16];
      cpu_valid = 0; cpu_be = 0; cpu_write = 0;
      repeat (2) @(posedge clk);
    end
  endtask

  initial begin
    repeat (6) @(posedge clk);
    reset = 0;
    repeat (6) @(posedge clk);
    @(negedge clk);
    dut.artic_cnt = 32'h00A5_C300;
    read_word(16'h005E, wa1);
    if (wa1 !== 16'hA5C3) begin
      $display("  FAIL: the word read at 0x5E right after the preload returned %04x, not cnt[23:8] = a5c3", wa1);
      werrors = werrors + 1;
    end
    $display("  word read 0x5E -> D[31:16] = %04x", wa1);
    repeat (500000) @(posedge clk);
    read_word(16'h005E, wa2);
    $display("  after ~10 ms  -> D[31:16] = %04x", wa2);
    repeat (500000) @(posedge clk);
    read_word(16'h005E, wa3);
    $display("  after ~20 ms  -> D[31:16] = %04x", wa3);
    if (wa1 === 16'hxxxx || wa2 === 16'hxxxx) begin
      $display("  FAIL: the read returned unknown"); werrors = werrors + 1;
    end else if (wa1 == wa2 && wa2 == wa3) begin
      $display("  FAIL: ax NEVER ADVANCED across two 10 ms waits - delay()'s deadline is unreachable");
      werrors = werrors + 1;
    end else if (!((wa2 - wa1) inside {[16'd11:16'd13]}) || !((wa3 - wa2) inside {[16'd11:16'd13]})) begin
      $display("  FAIL: ax moved %0d then %0d units per 500 000 clocks, not 12 (cnt[23:8] at 307200 Hz)",
               wa2 - wa1, wa3 - wa2);
      werrors = werrors + 1;
    end else begin
      $display("  ax advanced %04x -> %04x -> %04x", wa1, wa2, wa3);
    end
    // ==== VERDICT ====
    if (werrors == 0) $display("TB_PC9821_ARTIC_WORD: PASS");
    else $fatal(1, "TB_PC9821_ARTIC_WORD: FAIL (%0d)", werrors);
    $finish;
  end
endmodule
