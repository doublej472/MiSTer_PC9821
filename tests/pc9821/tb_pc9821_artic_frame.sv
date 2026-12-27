`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The crt31k probe's own measurement, run against the core: with clk_sys at 80 MHz, the real pc9821_iobus (its ARTIC counter at 0x5C-0x5F and its device bus), pc9821_dot_ce and pc9821_crtc wired as pc9821_system wires them, a CPU that executes tools/hwprobe/crt31k/crt31k.s's measure_runs access for access through the iobus CPU port - wait_vsync_rise polling the master GDC status (port 0x60) bit 5 with its ARTIC timeout reads, artic_read's 0x5F / word 0x5C / 0x5F reads and its wrap rule, the 24-bit delta - reads ARTIC ticks per 60 frames in the 24 kHz mode (as found and after the probe's restore sequence) and per 70 frames in the 31 kHz mode within 100 ppm of the Xe10's docs/probes/CRT31K.TXT rows (326 700 / 326 699 and 306 930; the two machines' ARTIC and dot oscillators are separate crystals), and the 24 kHz-to-31 kHz frame-period ratio, which cancels the ARTIC, within 10 ppm of the capture's. A 24 kHz frame ~610 ppm long (the dot enable 200 parts in 327 680 slow) fails both checks.
// EXPECTED VALUES ARE THE CAPTURE'S (AGENTS.md "Evidence"): docs/probes/CRT31K.TXT `RUN frames=60
// ticks=326700/326700/326698` (24K as found), `RUN frames=70 ticks=306930` x3 (31K), `RUN frames=60
// ticks=326699` (24K restored). The absolute band is 100 ppm: the Xe10's ARTIC and its dot clocks
// are separate crystals, and the Xe10 reads ~77 ppm more ticks a frame than the model (400/19 MHz
// against an exact 307 200 Hz) in the 24 kHz mode - a crystal-tolerance offset no bench can pin
// tighter. The 31 kHz model clock is the capture calibrated by its own 24 kHz rows
// (pc9821_vclk_pkg), so it carries the same offset. The RATIO of the two modes' tick counts per
// frame cancels the ARTIC and is held to 10 ppm (the capture's ~3 ppm a row, plus the 31 kHz
// clock's -0.94 ppm model step).

module tb_pc9821_artic_frame;
  localparam integer SYS_HZ = 80_000_000;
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
  // The 0x9A0 query state pc9821_crtc exports in the real design; driven by
  // hand here so the PROTOCOL (index latch + table + the clock-bit OR) is
  // pinned against NP2kai's gdc_i9a0 table bit for bit.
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
      .clk_sys(clk), .rst_n_sys(!reset), .rst_n_vid(!reset), .pixel_ce(pixel_ce), .crt31k(crt31k),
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
    #(64'd5_000_000_000);
    $fatal(1, "TB_PC9821_ARTIC_FRAME: watchdog (5 s simulated)");
  end

  // ==== CHECKS ====
  // ==== THE CPU: one iobus CPU-port access per `in`/`out` of the probe ====
  localparam integer GAP = 12;
  task automatic acc(input [15:0] portnum, input [3:0] be, input wr, input [31:0] wdata,
                     output [31:0] rdata);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = be;
      cpu_din = wdata;
      cpu_write = wr;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      rdata = cpu_dout;
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
      repeat (GAP) @(negedge clk);
    end
  endtask
  task automatic outb(input [15:0] portnum, input [7:0] data);
    reg [31:0] unused;
    acc(portnum, 4'b0001 << portnum[1:0], 1'b1, {24'd0, data} << (portnum[1:0] * 8), unused);
  endtask
  task automatic inb(input [15:0] portnum, output [7:0] data);
    reg [31:0] r;
    begin
      acc(portnum, 4'b0001 << portnum[1:0], 1'b0, 32'd0, r);
      data = r[{portnum[1:0], 3'b000} +: 8];
    end
  endtask
  task automatic inw(input [15:0] portnum, output [15:0] data);
    reg [31:0] r;
    begin
      acc(portnum, 4'b0011 << portnum[1:0], 1'b0, 32'd0, r);
      data = r[{portnum[1:0], 3'b000} +: 16];
    end
  endtask

  task automatic artic_read(output [31:0] v);
    reg [7:0] h1, h2;
    reg [15:0] l;
    begin
      inb(16'h005F, h1);
      inw(16'h005C, l);
      inb(16'h005F, h2);
      if (h1 != h2 && l >= 16'h8000) v = {8'd0, h1, l};
      else                            v = {8'd0, h2, l};
    end
  endtask

  task automatic wait_vsync_rise(output reg timeout);
    reg [31:0] t_start, now;
    reg [7:0]  st;
    begin
      timeout = 1'b0;
      artic_read(t_start);
      forever begin
        inb(16'h0060, st);
        if (!st[5]) break;
        artic_read(now);
        if (((now - t_start) & 32'h00FF_FFFF) >= 32'd61440) begin timeout = 1'b1; break; end
      end
      if (!timeout) forever begin
        inb(16'h0060, st);
        if (st[5]) break;
        artic_read(now);
        if (((now - t_start) & 32'h00FF_FFFF) >= 32'd61440) begin timeout = 1'b1; break; end
      end
    end
  endtask

  task automatic measure_run(input integer nfr, output integer ticks);
    reg [31:0] t0, t1;
    reg to;
    integer i;
    begin
      ticks = -1;
      wait_vsync_rise(to);
      if (!to) begin
        artic_read(t0);
        for (i = 0; i < nfr && !to; i = i + 1) wait_vsync_rise(to);
        if (!to) begin
          artic_read(t1);
          ticks = int'((t1 - t0) & 32'h00FF_FFFF);
        end
      end
    end
  endtask

  task automatic master_program(input [63:0] sync);
    integer i;
    begin
      outb(16'h0062, 8'h00);
      outb(16'h0062, 8'h6F);
      outb(16'h0062, 8'h0F);
      for (i = 7; i >= 0; i = i - 1) outb(16'h0060, sync[i*8 +: 8]);
      outb(16'h0062, 8'h47); outb(16'h0060, 8'h50);
      outb(16'h0062, 8'h46); outb(16'h0060, 8'h00);
      outb(16'h0062, 8'h70); outb(16'h0060, 8'h00); outb(16'h0060, 8'h00);
      outb(16'h0060, 8'hF0); outb(16'h0060, 8'h3F);
    end
  endtask

  // ---- the capture (docs/probes/CRT31K.TXT) ----
  localparam real CAP_24K   = (326700.0 + 326700.0 + 326698.0) / 3.0;
  localparam real CAP_31K   = 306930.0;
  localparam real CAP_24K_R = 326699.0;

  task automatic check_abs(input integer got, input real want, input string what);
    real d;
    begin
      d = (real'(got) - want) / want * 1.0e6;
      if (got < 0) begin
        $display("FAIL: %0s: TIMEOUT (no VSYNC edge)", what);
        errors = errors + 1;
      end else if (d > 100.0 || d < -100.0) begin
        $display("FAIL: %0s: %0d ticks, the capture's %.1f (%.1f ppm, want within 100)", what, got, want, d);
        errors = errors + 1;
      end else
        $display("  ok   %0s: %0d ticks (capture %.1f, %.1f ppm)", what, got, want, d);
    end
  endtask
  task automatic check_ratio(input integer t24, input integer t31, input string what);
    real got, want, d;
    begin
      got  = (real'(t24) / 60.0) / (real'(t31) / 70.0);
      want = (CAP_24K / 60.0) / (CAP_31K / 70.0);
      d = (got - want) / want * 1.0e6;
      if (d > 10.0 || d < -10.0) begin
        $display("FAIL: %0s: 24K/31K frame ratio %.7f, the capture's %.7f (%.1f ppm, want within 10)", what, got, want, d);
        errors = errors + 1;
      end else
        $display("  ok   %0s: 24K/31K frame ratio %.7f (capture %.7f, %.1f ppm)", what, got, want, d);
    end
  endtask

  integer t24, t31, t24r, i;
  reg [7:0] b;
  reg       to;
  task automatic settle;
    begin
      wait_vsync_rise(to);
      wait_vsync_rise(to);
    end
  endtask
  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    inb(16'h09A8, b);
    if (b !== 8'h00) begin $display("FAIL: 0x09A8 as found reads %02x, want 00", b); errors++; end
    measure_run(60, t24);
    $display("RUN frames=60 ticks=%0d   (24K as found)", t24);
    check_abs(t24, CAP_24K, "24K as found");

    inb(16'h09A8, b);
    outb(16'h09A8, b | 8'h01);
    outb(16'h005F, 8'h00);
    master_program(64'h10_4E_47_0C_07_0D_90_89);
    settle();
    measure_run(70, t31);
    $display("RUN frames=70 ticks=%0d   (31K)", t31);
    check_abs(t31, CAP_31K, "31K");
    check_ratio(t24, t31, "as found vs 31K");

    outb(16'h09A8, 8'h00);
    outb(16'h005F, 8'h00);
    master_program(64'h10_4E_07_25_07_07_90_65);
    settle();
    measure_run(60, t24r);
    $display("RUN frames=60 ticks=%0d   (24K restored)", t24r);
    check_abs(t24r, CAP_24K_R, "24K restored");
    check_ratio(t24r, t31, "restored vs 31K");

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_ARTIC_FRAME: %0d check(s) failed", errors);
    $display("TB_PC9821_ARTIC_FRAME: PASS");
    $finish;
  end
endmodule
