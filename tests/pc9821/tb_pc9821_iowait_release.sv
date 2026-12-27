
`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// A back-pressured device write is released within 2 cycles of the device freeing its buffer - the write-wait re-check (now the S_BYTE hold) runs EVERY CYCLE once the bus-time class hold (io_hold) has expired, and the class hold itself is untouched (the strobe is never early). FAIL-FIRST: on the pre-fix iobus the 11-bit io_hold wraps 0 -> 2047 under a still-high device_wr_wait, so the write re-checks the wait only once per 2048 cycles and a 0xA46C write whose wait outlasts the hold lands ~2047 dead cycles after the device freed up. This bench sweeps the wait length around the wrap point (1/2/3/5 cycles, the expiry crossing, and 64/200 cycles past it) and floods 16 back-to-back writes against a device that frees one slot every 8 cycles and holds it until a write takes it (a FIFO's back-pressure), never strobing a write while the wait is high; both name the miss and fail by thousands of cycles on the pre-fix tree. Warrant: pc9821_iobus.sv's own S_DEVWAIT contract (the read wait is re-checked every cycle - the pattern F1 should follow) and NP2kai's direction (a write is applied the moment the device can take it); the bounds are the class's own FSM shape (IO_MIN_HOLD = 4), not a capture.

module tb_pc9821_iowait_release;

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
  wire  [7:0] device_io_dout = 8'hC3;
  reg         device_rd_wait = 1'b0;
  reg         device_rd_hold = 1'b0;
  reg         device_wr_wait = 1'b0;
    wire [10:0] gdc_ff2_state = 11'd0;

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
  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) bus (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  wire ata_cs, pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;

  integer errors = 0;
  integer cycle = 0;
  always @(posedge clk) cycle = cycle + 1;

  // ==== CHECKS ====
  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  integer strobes = 0;
  reg [7:0] strobe_data [0:63];
  integer t_strobe = -1;
  always @(posedge clk) begin
    if (device_io_wr && (device_io_addr[15:0] == 16'hA46C)) begin
      t_strobe = cycle;
      if (strobes < 64) strobe_data[strobes] = device_io_din;
      strobes = strobes + 1;
    end
  end

  integer t_present, t_fall, waited, i;
  integer class_h;

  task automatic wr_waited_write(input [7:0] data, input integer hold);
    begin
      @(negedge clk);
      t_present = cycle;
      t_strobe = -1;
      device_wr_wait = 1'b1;
      cpu_addr = {16'd0, 16'hA46C};
      cpu_be = 4'b0001;
      cpu_write = 1'b1;
      cpu_din = {24'd0, data};
      cpu_valid = 1'b1;
      repeat (hold) @(negedge clk);
      device_wr_wait = 1'b0;
      t_fall = cycle;
      waited = 0;
      while (!cpu_ready && waited < 6000) begin
        @(negedge clk);
        waited = waited + 1;
      end
      if (waited >= 6000) fail("a back-pressured write never completed");
      @(negedge clk);
      cpu_valid = 1'b0;
      cpu_be = 4'b0;
      cpu_write = 1'b0;
      while (bus.state != 0) @(negedge clk);
      repeat (2) @(negedge clk);
    end
  endtask

  task automatic check_release(input integer hold, input integer idx);
    integer release_bound;
    begin
      wr_waited_write(8'h40 + idx[7:0], hold);
      if (t_strobe < 0) fail("no device strobe was seen for a write");
      else begin
        if ((t_strobe - t_present) < class_h)
          fail("the write landed BEFORE its bus-time class hold expired");
        release_bound = ((t_fall - t_present) > class_h) ? (t_fall - t_present) : class_h;
        if ((t_strobe - t_present) > (release_bound + 2)) begin
          $display("FAIL: the strobe landed %0d cycles after presentation (bound %0d) - the wr_wait re-check is quantized (hold=%0d)",
                   t_strobe - t_present, release_bound + 2, hold);
          errors = errors + 1;
        end
      end
    end
  endtask

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_IOWAIT_RELEASE: watchdog expired");
  end

  reg flood_active = 0;
  reg flood_slot = 0;
  always @(posedge clk)
    if (!flood_active) flood_slot <= 1'b0;
    else if (device_io_wr && (device_io_addr[15:0] == 16'hA46C)) flood_slot <= 1'b0;
    else if (cycle[2:0] == 3'd7) flood_slot <= 1'b1;
  always @(negedge clk)
    if (flood_active) device_wr_wait = !flood_slot;

  always @(posedge clk)
    if (device_io_wr && (device_io_addr[15:0] == 16'hA46C) && device_wr_wait)
      fail("a write was strobed while the device's wait was high (the device drops it)");

  integer flood_start, f0;
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    wr_waited_write(8'h11, 0);
    class_h = t_strobe - t_present;
    if (class_h < 3) fail("the no-wait write did not take its class hold");
    $display("NOTE iowait_release: class hold H = %0d clk_sys for 0xA46C", class_h);

    check_release(1, 0);
    check_release(2, 1);
    check_release(3, 2);
    check_release(5, 3);
    check_release(class_h + 1, 4);
    check_release(class_h + 64, 5);
    check_release(200, 6);

    strobes = 0;
    flood_active = 1;
    flood_start = cycle;
    for (f0 = 0; f0 < 16; f0 = f0 + 1) begin : one_write
      integer local_start, local_fall, w2;
      @(negedge clk);
      local_start = cycle;
      cpu_addr = {16'd0, 16'hA46C};
      cpu_be = 4'b0001;
      cpu_write = 1'b1;
      cpu_din = {24'd0, 8'h80 + f0[7:0]};
      cpu_valid = 1'b1;
      w2 = 0;
      while (!cpu_ready && w2 < 6000) begin @(negedge clk); w2 = w2 + 1; end
      if (w2 >= 6000) fail("a flood write never completed");
      @(negedge clk);
      cpu_valid = 1'b0; cpu_be = 4'b0; cpu_write = 1'b0;
      while (bus.state != 0) @(negedge clk);
    end
    flood_active = 0;
    device_wr_wait = 1'b0;
    if (strobes != 16) fail("the flood dropped a write (the device did not see 16 strobes)");
    for (f0 = 0; f0 < 16; f0 = f0 + 1)
      if ((strobes > f0) && (strobe_data[f0] !== (8'h80 + f0[7:0])))
        fail("the flood's writes landed out of order or with the wrong data");
    if ((cycle - flood_start) > (16 * (class_h + 8) + 64)) begin
      $display("FAIL: the flood took %0d cycles (bound %0d) - the wr_wait re-check is quantized",
               cycle - flood_start, 16 * (class_h + 8) + 64);
      errors = errors + 1;
    end
    $display("NOTE iowait_release: flood 16 writes in %0d clk_sys (bound %0d)",
             cycle - flood_start, 16 * (class_h + 8) + 64);

    // ==== VERDICT ====
    if (errors != 0) $fatal(1, "TB_PC9821_IOWAIT_RELEASE: FAIL (%0d errors)", errors);
    $display("TB_PC9821_IOWAIT_RELEASE: PASS");
    $finish;
  end
endmodule
