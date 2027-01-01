`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_IO_5F: port 0x5F through the real pc9821_iobus at the shipped 90 MHz clk_sys, against the real Xe10 (docs/probes/XE10T-XE10.TXT /IO): an `in al,5Fh` costs no more than the machine's 788.4 ns (its R8_005F row, the default read class), an `out 5Fh,al` releases the CPU no later than 1404.1 ns after it starts (the machine's write period 1744.2 ns less the 340.1 ns of nops its W8_005F k=32 row overlaps with it: the write is posted), and back-to-back writes with the machine's own between-write work (its W8_005F control times 19.1, 41.3, 57.2, 98.5, 178.0 and 340.1 ns for k = 0..32 nops) recur every 1744.2 ns within one clk_sys at every k (the row's flat PIT period, 1744.0-1744.4 ns), where a blocking write grows with the work; an I/O access to another port after a 0x5F write starts no earlier than that period after it, so a firmware delay pair (`out 0x02 / out 0x5F`) is never shorter than on the machine, and that write plus the access behind it is the longest wait any access imposes, longer than the 8253 write's one-PIT-tick floor timed at the same clock.
// Expected values: tools/hwprobe/xe10t/xe10t_decode.py on docs/probes/XE10T-XE10.TXT /IO rows (R8_005F, W8_005F).

module tb_pc9821_io_5f;
  localparam real CLK_NS = 1000.0 / 90.0;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  reg clk = 0;
  always #(CLK_NS / 2.0) clk = ~clk;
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
  wire [1:0]  dma_mem_gvwin;
  wire [3:0]  dma_mem_be;
  wire        dma_mem_req, dma_mem_we;
  wire        dma_mem_ready = 1'b0;
  wire [31:0] dma_mem_dout = 32'd0;
  wire        dma_mem_resp_valid = 1'b0;
  wire [31:0] dma_mem_addr_nx;
  wire        dma_mem_load;
  wire        dma_mem_load_we;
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
  pc9821_iobus_harness #(.SDIP_WRITES_ENABLED(1), .SYS_CLOCK_HZ(32'd90_000_000)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  // ==== STIMULUS ====
  integer errors = 0;
  realtime t_ready;
  realtime t_start;

  task automatic io(input [15:0] port, input wr);
    reg [1:0] lane;
    integer guard;
    begin
      lane = port[1:0];
      @(negedge clk);
      cpu_addr  = {16'd0, port[15:2], 2'b00};
      cpu_be    = 4'b0001 << lane;
      cpu_din   = 32'h0000_0000;
      cpu_write = wr;
      cpu_valid = 1'b1;
      t_start   = $realtime;
      guard = 0;
      while (!cpu_ready && guard < 50000) begin
        @(negedge clk);
        guard = guard + 1;
      end
      if (!cpu_ready) begin
        $display("FAIL port %04x never became ready", port);
        errors = errors + 1;
      end
      t_ready = $realtime;
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_be    = 4'b0;
      cpu_write = 1'b0;
    end
  endtask

  task automatic work(input real ns);
    begin
      while ($realtime - t_ready < ns) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====
  localparam real M_5F_READ   = 788.4;
  localparam real M_5F_PERIOD = 1744.2;
  localparam real M_5F_K32    = 340.1;
  real m_ctl [0:5];
  real cost, period, prev, gap;
  integer k, n;

  initial begin
    m_ctl[0] = 19.1; m_ctl[1] = 41.3; m_ctl[2] = 57.2;
    m_ctl[3] = 98.5; m_ctl[4] = 178.0; m_ctl[5] = 340.1;
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
    repeat (4) @(posedge clk);

    io(16'h005F, 1'b0);
    cost = t_ready - t_start;
    $display("  in al,5Fh: %0.1f ns (machine %0.1f)", cost, M_5F_READ);
    if (cost > M_5F_READ) begin
      $display("FAIL an in al,5Fh costs %0.1f ns, over the machine's %0.1f ns", cost, M_5F_READ);
      errors = errors + 1;
    end

    repeat (400) @(posedge clk);
    io(16'h005F, 1'b1);
    cost = t_ready - t_start;
    $display("  out 5Fh,al (bus idle): CPU released after %0.1f ns (machine at most %0.1f)",
             cost, M_5F_PERIOD - M_5F_K32);
    if (cost > M_5F_PERIOD - M_5F_K32) begin
      $display("FAIL an out 5Fh,al holds the CPU %0.1f ns: the machine's k=32 row overlaps %0.1f ns of work with a %0.1f ns write",
               cost, M_5F_K32, M_5F_PERIOD);
      errors = errors + 1;
    end

    for (k = 0; k < 6; k = k + 1) begin
      repeat (400) @(posedge clk);
      io(16'h005F, 1'b1);
      prev = t_ready;
      period = 0.0;
      for (n = 0; n < 8; n = n + 1) begin
        work(m_ctl[k]);
        io(16'h005F, 1'b1);
        period = period + (t_ready - prev);
        prev = t_ready;
      end
      period = period / 8.0;
      $display("  out 5Fh loop, %0.1f ns of work between writes: period %0.1f ns (machine %0.1f)",
               m_ctl[k], period, M_5F_PERIOD);
      if (period < M_5F_PERIOD - CLK_NS || period > M_5F_PERIOD + CLK_NS) begin
        $display("FAIL the out 5Fh period with %0.1f ns of work is %0.1f ns, not the machine's %0.1f ns (+-1 clk)",
                 m_ctl[k], period, M_5F_PERIOD);
        errors = errors + 1;
      end
    end

    repeat (400) @(posedge clk);
    io(16'h005F, 1'b1);
    prev = t_start;
    io(16'h0043, 1'b1);
    gap = t_ready - prev;
    $display("  out 5Fh then out 43h: the second access completes %0.1f ns after the first starts", gap);
    if (gap < M_5F_PERIOD - CLK_NS) begin
      $display("FAIL an access behind a 0x5F write completed %0.1f ns after it, inside the machine's %0.1f ns write",
               gap, M_5F_PERIOD);
      errors = errors + 1;
    end

    repeat (400) @(posedge clk);
    io(16'h0071, 1'b1);
    cost = t_ready - t_start;
    $display("  out 71h (the 8253 write floor): %0.1f ns; 0x5F write plus the access behind it: %0.1f ns", cost, gap);
    if (!(gap > cost)) begin
      $display("FAIL the 0x5F write plus the access behind it (%0.1f ns) is not longer than the 8253 write (%0.1f ns)",
               gap, cost);
      errors = errors + 1;
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_IO_5F: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_IO_5F: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_IO_5F: TIMEOUT");
  end

endmodule
