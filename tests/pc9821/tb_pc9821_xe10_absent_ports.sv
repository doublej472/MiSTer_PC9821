`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_XE10_ABSENT_PORTS: on the Xe10 build (pc9821_iobus at its default parameters) three ports answer as the machine and the references do: 0x043B reads 0xFB out of reset with the 15-16 MiB system space enabled (bit 2 clear: NP2kai's zeroed necio latch, QEMU's power-up sys16m = 1 reading 0x00, on the machine's measured 0xFB base byte), the eight PC-9801-118 game-port addresses 0x1480-0x1487 read open bus 0xFF and reach no device in either direction (the machine reads each FF twice, docs/probes/XE10T-XE10-AUDIT.TXT B1480-B1487; the Xe10 has no -118, and NP2kai attaches the port only with that board), and 0x0EE0 reads 0xFF (PORTS.TXT 0EE0=FF) even after a POST-code write, which itself still lands as one POST code, the debug-status read-back existing only with DBG_STATUS_PORT.
// Expected values: docs/probes/PORTS.TXT (0EE0=FF, the 0x043B base byte 0xFB), NP2kai io/necio.c
// and cbus/board118.c, qemu-pc98 hw/i386/pc98-mem.c (mem_sys16m_read, the power-up sys16m = 1).

module tb_pc9821_xe10_absent_ports;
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
  wire top_shadow_en;
  wire soft_reboot;
  wire        fdc_irq;
  wire        fdc_irq10;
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
  reg [6:0] cfg_ram_mib = 7'd0;
  reg       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;
  reg        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire        egc_shift_we;
  integer     egc_shift_pulses = 0;

  // ==== DUT ====
  wire [1:0] ems_state;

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
  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  reg  gate_cpu_run = 1'b1, gate_hps_apply_reset = 1'b0, gate_mem_busy = 1'b0;
  wire gate_cpu_reset_n;
  pc9821_cpu_reset_gate u_reset_gate (
    .clk(clk), .reset(reset), .cpu_run(gate_cpu_run), .hps_apply_reset(gate_hps_apply_reset),
    .cpu_reset_req(cpu_reset_req), .mem_busy(gate_mem_busy), .cpu_reset_n(gate_cpu_reset_n)
  );
  reg gate_high_while_seeding = 1'b0;
  reg seed_monitor_armed = 1'b0;
  always @(posedge clk)
    if (seed_monitor_armed && dut.sdip_seq_active && gate_cpu_reset_n) gate_high_while_seeding <= 1'b1;

  integer errors = 0;
  integer flush_pulses = 0;
  integer gdc_writes = 0;
  integer post_writes = 0;
  integer reset_pulses = 0;
  reg [7:0] value;
  // ==== STIMULUS ====
  task automatic fail(input [8*80-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask
  reg [7:0] last_post_code;
  reg [7:0] last_gdc_addr, last_gdc_data;
  reg [7:0] sdip_powerup_shadow [0:23];
  reg        saw_dev_rd = 1'b0;
  reg [15:0] last_dev_rd_addr = 16'd0;
  always @(posedge clk) begin
    if (device_io_rd) begin
      saw_dev_rd <= 1'b1;
      last_dev_rd_addr <= device_io_addr;
    end
  end
  always @(posedge clk) begin
    if (post_write) begin
      post_writes = post_writes + 1;
      last_post_code = post_code;
    end
    if (cpu_reset_req) reset_pulses = reset_pulses + 1;
    if (egc_shift_we) egc_shift_pulses = egc_shift_pulses + 1;
    if (device_io_wr) begin
      gdc_writes = gdc_writes + 1;
      last_gdc_addr = device_io_addr[7:0];
      last_gdc_data = device_io_din;
    end
    if (cache_flush_req) flush_pulses = flush_pulses + 1;
  end

  task automatic clear_flush_log;
    begin
      @(negedge clk);
      flush_pulses = 0;
    end
  endtask

  task automatic check_flush_once(input string description);
    begin
      if (flush_pulses != 1) begin
        $display("FAIL %0s count=%0d, want exactly 1 flush request", description,
                 flush_pulses);
        errors = errors + 1;
      end
    end
  endtask

  task automatic read_raw(input [15:0] portnum, output [7:0] data);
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

  task automatic write_byte(input [15:0] portnum, input [7:0] data);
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

  task automatic write_word(input [15:0] portnum, input [15:0] data);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0011 << portnum[1:0];
      cpu_din = {16'd0, data} << (portnum[1:0] * 8);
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

  task automatic read_byte(input [15:0] portnum, input [7:0] expected);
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
      if (!cpu_resp_valid || cpu_dout[{lane, 3'b000} +: 8] !== expected) begin
        $display("FAIL read %04x got=%08x resp=%b", portnum, cpu_dout, cpu_resp_valid);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic read_word(input [15:0] portnum, input [15:0] expected);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0011 << portnum[1:0];
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      if (!cpu_resp_valid ||
          cpu_dout[{portnum[1:0], 3'b000} +: 16] !== expected) begin
        $display("FAIL read16 %04x got=%08x resp=%b", portnum, cpu_dout,
                 cpu_resp_valid);
        errors = errors + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  localparam integer PIT_TICK_CYCLES = (50_000_000 + 2_457_600 - 1) / 2_457_600;
  task automatic measure_access_cycles(input [15:0] portnum, input is_write,
                                       output integer cycles);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = 32'd0;
      cpu_write = is_write;
      cpu_valid = 1;
      cycles = 0;
      while (!cpu_ready) begin
        @(negedge clk);
        cycles = cycles + 1;
      end
      @(negedge clk);
      cpu_valid = 0;
      cpu_write = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====
  integer    dev_rd_n = 0, dev_wr_n = 0;
  reg        saw_gameport_cs = 1'b0;
  always @(posedge clk) begin
    if (device_io_rd) dev_rd_n <= dev_rd_n + 1;
    if (device_io_wr) dev_wr_n <= dev_wr_n + 1;
    if (gameport_cs && (device_io_rd || device_io_wr)) saw_gameport_cs <= 1'b1;
  end

  task automatic chk(input bit cond, input string msg);
    begin
      if (!cond) begin
        $display("FAIL %0s", msg);
        errors = errors + 1;
      end
    end
  endtask

  integer k;
  integer n0;

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    chk(sys16m_en === 1'b1, "0x043B: the 15-16 MiB system space is not enabled out of reset");
    read_byte(16'h043B, 8'hFB);

    // docs/probes/XE10T-XE10-AUDIT.TXT: 0x1480-0x1487 read FF; NP2kai cbus/board118.c attaches the game port only with a -118 board.
    n0 = dev_rd_n;
    for (k = 16'h1480; k <= 16'h1487; k = k + 1) read_byte(k[15:0], 8'hFF);
    chk(dev_rd_n == n0, "a 0x1480-0x1487 read reached the device bus");
    n0 = dev_wr_n;
    write_byte(16'h1480, 8'h00);
    chk(dev_wr_n == n0, "a 0x1480 write reached the device bus");
    chk(!saw_gameport_cs, "gameport_cs asserted on the Xe10 build");

    read_byte(16'h0EE0, 8'hFF);
    n0 = post_writes;
    write_byte(16'h0EE0, 8'h5A);
    chk(post_writes == n0 + 1 && last_post_code == 8'h5A,
        "the 0x0EE0 write did not land as one POST code 0x5A");
    read_byte(16'h0EE0, 8'hFF);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_XE10_ABSENT_PORTS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_XE10_ABSENT_PORTS: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_XE10_ABSENT_PORTS: TIMEOUT");
  end

endmodule
