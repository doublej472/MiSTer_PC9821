`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The ARTIC timestamp counter read the way the FIRMWARE reads it - as a 16-bit word at port 0x5E - returns cnt[23:8] on the data lines the guest expects (0x5E mirror of 0x5D in the low byte and 0x5F cnt[23:16] in the high byte) and ADVANCES every 256 ticks, so the deadline the option ROM delay() helper spins on is reachable in 833 us per unit (NP2kai io/artic.c artic_r16: `if (port & 2) { cnt >>= 8; }`, port 0x5E having bit 1 set).

module tb_pc9821_artic_word;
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
      cpu_be    = port_[1] ? 4'b1100 : 4'b0011;
      cpu_write = 0;
      cpu_valid = 1;
      @(posedge clk);
      while (!cpu_ready) @(posedge clk);
      @(negedge clk);
      got = port_[1] ? cpu_dout[31:16] : cpu_dout[15:0];
      cpu_valid = 0; cpu_be = 0; cpu_write = 0;
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic write_byte(input [15:0] port_, input [7:0] val);
    begin
      @(negedge clk);
      cpu_addr  = {16'd0, port_[15:2], 2'b00};
      cpu_be    = 4'b0001 << port_[1:0];
      cpu_din   = {4{val}};
      cpu_write = 1;
      cpu_valid = 1;
      @(posedge clk);
      while (!cpu_ready) @(posedge clk);
      @(negedge clk);
      cpu_valid = 0; cpu_be = 0; cpu_write = 0;
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic write_word(input [15:0] port_, input [15:0] val);
    begin
      @(negedge clk);
      cpu_addr  = {16'd0, port_[15:2], 2'b00};
      cpu_be    = port_[1] ? 4'b1100 : 4'b0011;
      cpu_din   = {val, val};
      cpu_write = 1;
      cpu_valid = 1;
      @(posedge clk);
      while (!cpu_ready) @(posedge clk);
      @(negedge clk);
      cpu_valid = 0; cpu_be = 0; cpu_write = 0;
      repeat (2) @(posedge clk);
    end
  endtask

  // Real Xe10 capture: byte and word writes to ARTIC 0x5C..0x5F are ignored and leave the 307.2 kHz
  // counter advancing monotonically (docs/probes/LNX-XE10-ARTIC_WR.TXT:112-232, e.g. :181 `O 0x5fe7`
  // -> :186 `O 0x6095` across `outw 0x5C 0x0000`).
  task automatic check_artic_write_ignored(input string tag, input bit is_word,
                                           input [15:0] port_, input [15:0] val);
    reg [15:0] lo0, hi0, lo1, hi1, dlo, dhi;
    begin
      read_word(16'h005C, lo0);
      read_word(16'h005E, hi0);
      if (is_word) write_word(port_, val);
      else         write_byte(port_, val[7:0]);
      repeat (50_000) @(posedge clk); // ~1 ms at 50 MHz -> ~307 ticks (~1.2 hi units)
      read_word(16'h005C, lo1);
      read_word(16'h005E, hi1);
      dlo = lo1 - lo0;
      dhi = hi1 - hi0;
      if (!(dlo inside {[16'd280:16'd360]}) || !(dhi inside {[16'd1:16'd2]})) begin
        $display("  FAIL %s (port 0x%04x val 0x%04x): lo %04x->%04x (d=%0d) hi %04x->%04x (d=%0d)",
                 tag, port_, val, lo0, lo1, dlo, hi0, hi1, dhi);
        werrors = werrors + 1;
      end
    end
  endtask

  initial begin
    repeat (6) @(posedge clk);
    reset = 0;
    repeat (500000) @(posedge clk);
    read_word(16'h005E, wa1);
    if (wa1 === 16'd0 || (wa1 !== dbg_artic_hi && wa1 + 16'd1 !== dbg_artic_hi)) begin
      $display("  FAIL: the word read at 0x5E returned %04x, disagrees with dbg_artic_hi = %04x", wa1, dbg_artic_hi);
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

    // Byte and word write classes from docs/probes/LNX-XE10-ARTIC_WR.TXT.
    check_artic_write_ignored("OUTB_5C_00",   1'b0, 16'h005C, 16'h0000);
    check_artic_write_ignored("OUTB_5D_00",   1'b0, 16'h005D, 16'h0000);
    check_artic_write_ignored("OUTB_5E_00",   1'b0, 16'h005E, 16'h0000);
    check_artic_write_ignored("OUTB_5F_00",   1'b0, 16'h005F, 16'h0000);
    check_artic_write_ignored("OUTB_5C_FF",   1'b0, 16'h005C, 16'h00FF);
    check_artic_write_ignored("OUTW_5C_0000", 1'b1, 16'h005C, 16'h0000);
    check_artic_write_ignored("OUTW_5E_0000", 1'b1, 16'h005E, 16'h0000);
    check_artic_write_ignored("OUTW_5C_A55A", 1'b1, 16'h005C, 16'hA55A);
    check_artic_write_ignored("OUTW_5E_5AA5", 1'b1, 16'h005E, 16'h5AA5);

    // ==== VERDICT ====
    if (werrors == 0) $display("TB_PC9821_ARTIC_WORD: PASS");
    else $fatal(1, "TB_PC9821_ARTIC_WORD: FAIL (%0d)", werrors);
    $finish;
  end

  initial begin
    repeat (5_000_000) @(posedge clk);
    $fatal(1, "TB_PC9821_ARTIC_WORD: watchdog expired");
  end
endmodule
