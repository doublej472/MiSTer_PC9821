`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// Port 0x09A8 bit 0 switches the raster to the PC-9821's separate 31 kHz dot clock, and the guest sees the Xe10's own rates both ways: with clk_sys at 80 MHz, the real pc9821_iobus (0x09A8's latch, written and read through its CPU port), pc9821_dot_ce and pc9821_crtc wired as pc9821_system wires them, and the master GDC programmed with the exact sequence tools/hwprobe/crt31k sends (HSB.EXE IGDC:31's: RESET, VSYNC master, SYNC 10 4E 47 0C 07 0D 90 89, PITCH, ZOOM, SCROLL), the VSYNC status bit (the probe's own method) rises at 70.0669 Hz and the hsync at 31.460 kHz - the capture's frame and line rates, docs/probes/CRT31K.TXT `RUN frames=70 ticks=306930` scaled by the same file's 24 kHz rows to 400/19 MHz (the ratio is known to about 5 ppm), within 3 ppm - with 0x09A8 reading back 01; writing 0x09A8 = 00 and the BIOS 24 kHz SYNC table brings back the capture's 24 kHz rows (56.42 Hz, 24.82 kHz, the `24K (restored)` row within 3 ppm) and 0x09A8 reads 00; and an 784-dot line (x = 98 characters) runs unclamped both while 0x09A8 bit 0 is set (NP2kai io/gdc.c gdcclk[2] minx 92, which clamps an x = 91 line to 736 dots) and while it is clear (the real Xe10 runs x = 90 at 24 kHz, docs/probes/KIT2-XE10-TXTMODE.TXT:36, below gdcclk[1]'s minx 100) and the BIOS 640 x 480 block (NP2kai bios/bios18.c gdcmastersync[3]) runs VGA's 800 x 525 at the same clock (59.92 Hz). FAIL-FIRST: before the 31 kHz dot clock 0x09A8 is a read-back latch only, so the 31 kHz block runs at the 21.05 MHz dot clock (58.61 Hz, 26.32 kHz) and the 784-dot line is clamped to 800 in both states.

module tb_pc9821_crt31k;
  localparam integer SYS_HZ = 80_000_000;
  // ---- the capture (docs/probes/CRT31K.TXT) ----
  localparam real ARTIC_HZ = 307200.0;
  localparam real NOMINAL_24K_DOT = 21_052_600.0;   // the decoder's calibration (NP2kai io/gdc.c `21052600 / 8`)
  localparam real CAP_24K_TICKS_MEAN = (326700.0 + 326700.0 + 326698.0) / 3.0;
  localparam real CAP_31K_TICKS = 306930.0;
  localparam real CAP_24KR_TICKS = 326699.0;

  reg clk = 1'b0;
  always #6.25 clk = ~clk;

  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;


  reg reset = 1;
  reg triple_fault_reset = 0;
  reg [31:0] cpu_addr = 0, cpu_din = 0;
  reg [3:0]  cpu_be = 0;
  reg        cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire        cpu_ready, cpu_resp_valid;
  reg [7:0]  debug_status = 8'hA5;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire [7:0] device_io_dout;
  reg        device_rd_wait = 1'b0;
  reg        egc_gate = 1'b0;
  reg [10:0] gdc_ff2_state = 11'd0;
  wire       sdip_seed_pulse;
  wire        device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire  [7:0] device_io_din;
  wire  [3:0] top_bank;
  wire        sound_extend;
  wire  [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire        ide_rom_enable, bios_ram_gate, a20_enable, cpu_reset_req;
  wire ide_ram_gate;
  wire [15:0] unmapped_writes, unmapped_reads, last_unmapped_port;
  wire  [7:0] post_code;
  wire        post_write;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg, egc_sft, egc_leng;
  wire        egc_shift_we;
  wire  [3:0] dbg_gate;
  wire  [7:0] dbg_itf_stage;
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
  wire cache_flush_req;
  wire crt31k;
  wire cache_flush_busy = 1'b0;
  wire cache_flush_done = cache_flush_req;

  wire [1:0] ems_state;
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;

  reg device_rd_hold = 1'b0;
  reg device_wr_wait = 1'b0;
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
  // ==== DUT ====
  wire [3:0] fdd_wp = 4'b0000;
  wire       fdd_req_wr;
  wire [7:0] fdd_din;
  wire       fdd_abort;

  wire [1:0] d8_bank;
  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;

  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus #(.SYS_CLOCK_HZ(SYS_HZ)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);


  wire       gdc_sel = (device_io_addr[15:8] == 8'h00) && (device_io_addr[7:4] == 4'h6) && !device_io_addr[0];
  wire [7:0] crtc_dout;
  assign device_io_dout = crtc_dout;
  wire       pixel_ce;
  wire       hs_out, vs_out, de_out, stat_vsync;
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_dot_ce #(.SYS_CLOCK_HZ(SYS_HZ)) dot_ce (.clk(clk), .reset(reset), .c31(crt31k), .ce(pixel_ce));
  pc9821_crtc crtc (
      .clk_sys(clk), .rst_n_sys(!reset), .rst_n_vid(!reset), .pixel_ce(pixel_ce),
      .crt31k(crt31k), .gfx_win_on(1'b0),
      .io_wr(device_io_wr && gdc_sel), .io_rd(device_io_rd && gdc_sel),
      .io_addr(device_io_addr[7:0]), .io_din(device_io_din), .io_dout(crtc_dout),
      .tram_cpu_addr(14'd0), .tram_cpu_din(8'h00), .tram_cpu_we(1'b0),
      .wk_tr_read(1'b0), .wk_tr_addr(14'd0),
      .ank_word(16'h0000), .jc_rd_q(32'd0), .cg_ram_vid_q(8'h00),
      .vsync_irq_arm(1'b0), .o_stat_vsync(stat_vsync),
      .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  integer errors = 0;

  initial begin
    #(2_000_000_000);
    $fatal(1, "TB_PC9821_CRT31K: watchdog (2 s simulated)");
  end

  // ==== CHECKS ====
  task automatic wr(input [15:0] portnum, input [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = {24'd0, data} << (lane * 8);
      cpu_write = 1;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic rd1(input [15:0] portnum, output [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      data = cpu_dout[{lane, 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic gdc_cmd(input [7:0] cmd);
    wr(16'h0062, cmd);
  endtask
  task automatic gdc_par(input [7:0] p);
    wr(16'h0060, p);
  endtask
  task automatic master_program(input [63:0] sync);
    integer i;
    begin
      gdc_cmd(8'h00);
      gdc_cmd(8'h6F);
      gdc_cmd(8'h0F);
      for (i = 7; i >= 0; i = i - 1) gdc_par(sync[i*8 +: 8]);
      gdc_cmd(8'h47); gdc_par(8'h50);
      gdc_cmd(8'h46); gdc_par(8'h00);
      gdc_cmd(8'h70); gdc_par(8'h00); gdc_par(8'h00); gdc_par(8'hF0); gdc_par(8'h3F);
    end
  endtask

  real    t_first, t_last, h_first, h_last;
  integer n_hs;
  reg     sv_d = 1'b0, hs_d = 1'b1;
  reg     counting = 1'b0;
  always @(posedge clk) begin
    sv_d <= stat_vsync;
    hs_d <= hs_out;
    if (counting && hs_d && !hs_out) begin
      if (n_hs == 0) h_first = $realtime;
      h_last = $realtime;
      n_hs = n_hs + 1;
    end
  end
  task automatic vsync_rise;
    begin
      @(posedge clk);
      while (!(stat_vsync && !sv_d)) @(posedge clk);
    end
  endtask
  task automatic measure(input integer skip, input integer nfr, output real frame_hz, output real line_hz);
    integer i;
    begin
      for (i = 0; i < skip; i = i + 1) vsync_rise();
      t_first = $realtime;
      n_hs = 0;
      counting = 1'b1;
      for (i = 0; i < nfr; i = i + 1) vsync_rise();
      counting = 1'b0;
      t_last = $realtime;
      frame_hz = real'(nfr) * 1.0e9 / (t_last - t_first);
      line_hz  = real'(n_hs - 1) * 1.0e9 / (h_last - h_first);
    end
  endtask

  task automatic within_ppm(input real got, input real want, input real ppm, input string what);
    real d;
    begin
      d = (got - want) / want * 1.0e6;
      if (d > ppm || d < -ppm) begin
        $display("FAIL: %0s: %.4f, the capture's %.4f (%.2f ppm, want within %.0f)", what, got, want, d, ppm);
        errors = errors + 1;
      end else
        $display("  ok   %0s: %.4f (capture %.4f, %.2f ppm)", what, got, want, d);
    end
  endtask

  task automatic expect_line_dots(input real line_hz, input real dot_hz, input integer dots, input string what);
    real got;
    begin
      got = dot_hz / line_hz;
      if (got < real'(dots) - 0.05 || got > real'(dots) + 0.05) begin
        $display("FAIL: %0s: the line is %.3f dots, want %0d", what, got, dots);
        errors = errors + 1;
      end else
        $display("  ok   %0s: %.3f dots a line", what, got);
    end
  endtask

  real cal, f24_cap, f31_cap, f24r_cap, d31_cap, d24_cap;
  real fr, ln;
  reg [7:0] b;
  initial begin
    cal      = NOMINAL_24K_DOT / (ARTIC_HZ * 60.0 / CAP_24K_TICKS_MEAN * 440.0 * 848.0);
    f24_cap  = ARTIC_HZ * 60.0 / CAP_24K_TICKS_MEAN * cal;
    f31_cap  = ARTIC_HZ * 70.0 / CAP_31K_TICKS * cal;
    f24r_cap = ARTIC_HZ * 60.0 / CAP_24KR_TICKS * cal;
    d31_cap  = f31_cap * 449.0 * 800.0;
    d24_cap  = f24_cap * 440.0 * 848.0;
    $display("  capture (calibrated, ARTIC x %.7f): 24K %.4f Hz, 31K %.4f Hz = %.0f Hz dot, 24K restored %.4f Hz",
             cal, f24_cap, f31_cap, d31_cap, f24r_cap);

    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    rd1(16'h09A8, b);
    if (b !== 8'h00) begin $display("FAIL: 0x09A8 as found reads %02x, want 00 (CRT31K.TXT `09A8 found=00`)", b); errors++; end
    measure(2, 4, fr, ln);
    within_ppm(fr, f24_cap, 3.0, "24K as found: frame Hz");
    within_ppm(ln, f24_cap * 440.0, 3.0, "24K as found: line Hz");

    rd1(16'h09A8, b);
    wr(16'h09A8, b | 8'h01);
    rd1(16'h09A8, b);
    if (b !== 8'h01) begin $display("FAIL: 0x09A8 after the set reads %02x, want 01 (CRT31K.TXT `09A8 after_set31=01`)", b); errors++; end
    master_program(64'h10_4E_47_0C_07_0D_90_89);
    measure(2, 6, fr, ln);
    within_ppm(fr, f31_cap, 3.0, "31K: frame Hz");
    within_ppm(ln, f31_cap * 449.0, 3.0, "31K: line Hz");
    expect_line_dots(ln, d31_cap, 800, "31K: line at the capture's dot clock");

    master_program(64'h10_4E_47_04_07_0D_90_89);
    measure(2, 3, fr, ln);
    expect_line_dots(ln, d31_cap, 784, "31K, x = 98: unclamped (NP2kai gdcclk[2] minx 92)");
    master_program(64'h10_4E_47_04_00_0D_90_89);
    measure(2, 3, fr, ln);
    expect_line_dots(ln, d31_cap, 736, "31K, x = 91: clamped to minx 92 (NP2kai gdcclk[2])");

    // ---- the BIOS 640 x 480 block (NP2kai bios/bios18.c gdcmastersync[3] `31-480:20`, which INT 18h
    // AH=30h programs with 0x09A8 bit 0 set): 800 x 525, VGA 640 x 480's geometry, at the 31 kHz clock ----
    master_program(64'h10_4E_4B_0C_03_06_E0_95);
    measure(2, 3, fr, ln);
    expect_line_dots(ln, d31_cap, 800, "31K 640 x 480: line");
    within_ppm(fr, d31_cap / 800.0 / 525.0, 3.0, "31K 640 x 480: frame Hz (800 x 525 at the capture's dot clock)");

    wr(16'h09A8, 8'h00);
    master_program(64'h10_4E_07_25_07_07_90_65);
    measure(2, 4, fr, ln);
    within_ppm(fr, f24r_cap, 3.0, "24K restored: frame Hz");
    within_ppm(ln, f24r_cap * 440.0, 3.0, "24K restored: line Hz");
    rd1(16'h09A8, b);
    if (b !== 8'h00) begin $display("FAIL: 0x09A8 restored reads %02x, want 00 (CRT31K.TXT `RESTORE 09A8 was=00 now=00`)", b); errors++; end

    // ---- the 24 kHz range runs the same 784-dot block unclamped too: NP2kai's gdcclk[1] minx 100
    // would hold it at 800, but the real Xe10 runs x = 90 at 24 kHz as a 720-dot line
    // (docs/probes/KIT2-XE10-TXTMODE.TXT:36 `FRAME 16 VSYNC ticks=000120F1 lines=01B8`,
    // tb_pc9821_gdc_sync_raster case 4), so x = 98 is above the machine's floor ----
    master_program(64'h10_4E_47_04_07_0D_90_89);
    measure(2, 3, fr, ln);
    expect_line_dots(ln, d24_cap, 784, "24K, x = 98: unclamped (the Xe10 runs x = 90, KIT2-XE10-TXTMODE.TXT:36)");

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_CRT31K: %0d check(s) failed", errors);
    $display("TB_PC9821_CRT31K: PASS");
    $finish;
  end
endmodule
