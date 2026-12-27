`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SPB_PORTS: with the Speak Board fitted instead of the PC-9801-86 (pc9821_iobus sound_spb) the -86-only ports are absent: 0xA460 reads 0xFF and a write of bit 0 leaves the extension latch closed, and 0xA462-0xA46E read 0xFF and reach no device in either direction (NP2kai cbus/boardspb.c binds no 0xA460 handler and no pcm86io ports; an unattached port reads io/iocore.c definp8 `return(0xff);`); with the -86 the same ports keep their decode (0xA460 reads the board ID 0x40 with bit 0 the latch, docs/probes/KIT1-XE10-CFG0.TXT `PORT A460=40 40`, and 0xA462-0xA46E reach the device bus), and the OPNA's 0x0188-0x018E reach the device bus with either board.
module tb_pc9821_spb_ports;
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
  reg  sound_spb = 1'b0;
  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  integer errors = 0;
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
    if (device_io_wr) begin
      gdc_writes = gdc_writes + 1;
      last_gdc_addr = device_io_addr[7:0];
      last_gdc_data = device_io_din;
    end
  end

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

  localparam integer PIT_TICK_CYCLES = (50_000_000 + 2_457_600 - 1) / 2_457_600;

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
  reg [7:0] v;

  task automatic board_reset(input spb);
    begin
      @(negedge clk); reset = 1; sound_spb = spb;
      repeat (3) @(negedge clk);
      reset = 0;
      repeat (4) @(negedge clk);
    end
  endtask

  initial begin
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    // ==== the PC-9801-86 ====
    read_byte(16'hA460, 8'h40);
    write_byte(16'hA460, 8'h01);
    chk(sound_extend === 1'b1, "-86: 0xA460 bit 0 did not open the extension");
    read_byte(16'hA460, 8'h41);
    write_byte(16'hA460, 8'h00);
    n0 = dev_rd_n;
    for (k = 16'hA462; k <= 16'hA46E; k = k + 2) read_byte(k[15:0], 8'hC3);
    chk(dev_rd_n == n0 + 7, "-86: a 0xA462-0xA46E read did not reach the device bus");
    n0 = dev_wr_n;
    write_byte(16'hA468, 8'h00);
    chk(dev_wr_n == n0 + 1, "-86: the 0xA468 write did not reach the device bus");
    n0 = dev_rd_n;
    for (k = 16'h0188; k <= 16'h018E; k = k + 2) read_byte(k[15:0], 8'hC3);
    chk(dev_rd_n == n0 + 4, "-86: an OPNA port read did not reach the device bus");

    // ==== the Speak Board ====
    board_reset(1'b1);
    read_byte(16'hA460, 8'hFF);
    write_byte(16'hA460, 8'h01);
    chk(sound_extend === 1'b0, "Speak Board: a 0xA460 write moved the -86 extension latch");
    read_byte(16'hA460, 8'hFF);
    n0 = dev_rd_n;
    for (k = 16'hA462; k <= 16'hA46E; k = k + 2) begin
      read_raw(k[15:0], v);
      chk(v === 8'hFF, "Speak Board: an 0xA462-0xA46E read is not 0xFF");
    end
    chk(dev_rd_n == n0, "Speak Board: an 0xA462-0xA46E read reached the device bus");
    n0 = dev_wr_n;
    for (k = 16'hA462; k <= 16'hA46E; k = k + 2) write_byte(k[15:0], 8'h00);
    chk(dev_wr_n == n0, "Speak Board: an 0xA462-0xA46E write reached the device bus");
    n0 = dev_rd_n;
    for (k = 16'h0188; k <= 16'h018E; k = k + 2) read_byte(k[15:0], 8'hC3);
    chk(dev_rd_n == n0 + 4, "Speak Board: an OPNA port read did not reach the device bus");

    // ==== back to the -86: the decode returns ====
    board_reset(1'b0);
    read_byte(16'hA460, 8'h40);
    n0 = dev_rd_n;
    read_byte(16'hA46C, 8'hC3);
    chk(dev_rd_n == n0 + 1, "-86 again: the 0xA46C read did not reach the device bus");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SPB_PORTS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SPB_PORTS: FAIL (%0d errors)", errors);
  end

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_SPB_PORTS: TIMEOUT");
  end

endmodule
