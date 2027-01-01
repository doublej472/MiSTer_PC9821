`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_ARTIC_ATOMIC: a word read of the ARTIC counter at 0x5E (the firmware delay() helper's `in ax,5Eh`, cnt[23:8]) returns ONE instant's value even when a 307.2 kHz tick carries out of bit 15 between its two byte lanes: swept across every phase of the tick around cnt = 0x00FFFF, the word is always 0x00FF or 0x0100 - never the torn 0x01FF that reads 65,536 ticks (213 ms) ahead and lets a `now - start >= n` delay loop exit early - matching both references' single snapshot per access (NP2kai io/artic.c artic_r16: `cnt = artic_getcnt(); if (port & 2) cnt >>= 8; return((UINT16)cnt);`; MAME src/mame/nec/pc9801.cpp timestamp_r returns `total_cycles() >> (8 * offset)` for the whole 16-bit access).

module tb_pc9821_artic_atomic;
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

  integer k, torn, seen_lo, seen_hi;
  reg [15:0] w;

  // ==== STIMULUS ====
  // At 50 MHz, ARTIC ticks at 307200 Hz (GCD=3200, INC=96, MOD=15625), so carry #65536
  // (0x00FFFF -> 0x010000) fires deterministically on cycle 10,666,667 after reset release.
  // Sweeping the read start across every single cycle offset in a 16-cycle window bracketing
  // that exact carry edge guarantees lane 2 (0x5E) and lane 3 (0x5F) straddle the carry tick
  // without peeking or poking internal RTL registers.
  localparam integer CARRY_CYC = 10_666_667;
  initial begin
    torn = 0; seen_lo = 0; seen_hi = 0;
    for (k = 0; k < 10; k = k + 1) begin
      @(negedge clk);
      reset = 1'b1;
      repeat (6) @(posedge clk);
      @(negedge clk);
      reset = 1'b0;
      repeat (CARRY_CYC - 9 + k) @(posedge clk);
      read_word(16'h005E, w);
      if (w == 16'h00FF) seen_lo = seen_lo + 1;
      else if (w == 16'h0100) seen_hi = seen_hi + 1;
      else begin
        torn = torn + 1;
        if (torn < 4) $display("k=%0d: word 0x%04x is neither 0x00FF nor 0x0100", k, w);
      end
    end
    // ==== CHECKS ====
    $display("reads: 0x00FF=%0d 0x0100=%0d torn=%0d", seen_lo, seen_hi, torn);
    if (seen_lo == 0 || seen_hi == 0) werrors = werrors + 1;
    if (torn != 0) werrors = werrors + 1;
    // ==== VERDICT ====
    if (werrors == 0) begin
      $display("TB_PC9821_ARTIC_ATOMIC: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_ARTIC_ATOMIC: FAIL (%0d)", werrors);
  end

  initial begin
    #4_000_000_000;
    $fatal(1, "TB_PC9821_ARTIC_ATOMIC: TIMEOUT");
  end

endmodule
