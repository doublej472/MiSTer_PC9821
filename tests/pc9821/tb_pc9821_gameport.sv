`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GAMEPORT:
// The game port at 0x1480-0x1487 answers through the real I/O bus as the card's register does: a write triggers all four axis one-shots, each clears after the delay its position asks for (measured in clk cycles against the IBM timed formula, and counted in reads for the count-on-read forms), the button lines are active low with stick 2's pair moving to stick 1 in 4-button mode, a disabled stick reads as absent (0xFF), and the same connector's six switch lines, which the sound board's OPNA register 0x0E answers, follow the D-pad.

module tb_pc9821_gameport;
  // Expected values: NP2kai cbus/board118.c:389-512 (a write restarts the axis one-shots; same handlers at 0x1480-0x1487, :860-866);
  // byte layout and delay arithmetic from ao486 rtl/soc/joystick.v; OPNA reg 0x0E from NP2kai sound/fmboard.c:54-90; idle 0xFF: docs/probes/JOY.TXT.
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;

  // ==== DUT ====
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  reg  [1:0] floppy_mode = 2'd0;
  wire [23:0] setup_cfg;
  reg [31:0] cpu_addr = 0, cpu_din = 0;
  reg [3:0] cpu_be = 0;
  reg cpu_valid = 0, cpu_write = 0;
  wire [31:0] cpu_dout;
  wire cpu_ready, cpu_resp_valid;
  reg [7:0] debug_status = 8'hA5;
  wire device_io_wr, device_io_rd;
  wire [15:0] device_io_addr;
  wire [7:0] device_io_din;
  wire [7:0] device_io_dout;
  wire       device_rd_wait;
  reg        cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire       cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg        triple_fault_reset = 1'b0;
  reg        egc_gate = 1'b0;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg, egc_sft, egc_leng;
  wire        egc_shift_we;
  wire [3:0] top_bank;
  wire sound_extend, ide_rom_enable, bios_ram_gate, sys16m_en, a20_enable, cpu_reset_req;
  wire ide_ram_gate;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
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
  wire        beep_mute;
  wire [1:0]  beep_vol;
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

  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(0), .GAMEPORT_118(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;

  reg gp_wr_req = 1'b0, gp_rd_req = 1'b0;
  reg gp_wr_q = 1'b0, gp_rd_q = 1'b0;
  always @(negedge clk) begin
    gp_wr_q <= gp_wr_req;
    gp_rd_q <= gp_rd_req;
  end
  wire gp_wr = (device_io_wr && gameport_cs) | gp_wr_q;
  wire gp_rd = (device_io_rd && gameport_cs) | gp_rd_q;
  wire [7:0] gameport_io_dout;
  wire [5:0] switch_lines;

  reg  [1:0] dis = 2'b00, mode = 2'd0, timed = 2'd0;
  reg [13:0] dig_1 = 14'd0, dig_2 = 14'd0;
  reg [15:0] ana_1 = 16'd0, ana_2 = 16'd0;

  assign device_io_dout = gameport_cs ? gameport_io_dout : 8'hFF;
  assign device_rd_wait = 1'b0;

  pc9821_gameport #(.SYS_CLOCK_HZ(50_000_000)) gameport (
    .clk(clk), .reset(reset),
    .io_wr(gp_wr), .io_rd(gp_rd), .io_dout(gameport_io_dout),
    .dis(dis), .mode(mode), .timed(timed),
    .dig_1(dig_1), .dig_2(dig_2), .ana_1(ana_1), .ana_2(ana_2),
    .switch_lines(switch_lines)
  );

  integer errors = 0;
  integer reads_at_start = 0;
  integer cycles = 0;
  integer want_cycles = 0;
  integer n = 0;
  integer k;
  reg [7:0] b0;

  // ==== STIMULUS ====
  task automatic fail(input [8*128-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic rd8(input [15:0] portnum, output [7:0] data);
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

  task automatic wr8(input [15:0] portnum, input [7:0] data);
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
      cpu_be = 0;
      cpu_write = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic gp_trigger;
    begin
      repeat (4) @(posedge clk);
      gp_wr_req = 1'b1;
      @(negedge clk);
      @(posedge clk);
      gp_wr_req = 1'b0;
    end
  endtask

  task automatic gp_read(output [7:0] data);
    begin
      @(negedge clk);
      data = gameport_io_dout;
      gp_rd_req = 1'b1;
      @(negedge clk);
      gp_rd_req = 1'b0;
      @(posedge clk);
      @(negedge clk);
    end
  endtask

  task automatic axes_idle;
    begin
      cycles = 0;
      while (((gameport_io_dout & 8'h0F) != 8'd0) && cycles < 200_000) begin
        cycles = cycles + 1;
        @(posedge clk);
      end
    end
  endtask

  task automatic measure_clear(input [7:0] mask, input [7:0] still, input [8*70-1:0] what);
    begin
      gp_trigger;
      #1;
      cycles = 0;
      while (((gameport_io_dout & mask) != 8'd0) && cycles < 200_000) begin
        cycles = cycles + 1;
        @(posedge clk);
        #1;
      end
      if ((gameport_io_dout & mask) != 8'd0) begin
        fail({what, ": the axis never cleared"});
      end else if ((gameport_io_dout & still) != still) begin
        fail({what, ": another axis cleared first"});
      end else if (cycles != want_cycles) begin
        $display("FAIL: %0s: cleared after %0d clk cycles, the formula asks %0d",
                 what, cycles, want_cycles);
        errors = errors + 1;
      end
    end
  endtask

  task automatic check_byte(input [7:0] want, input [8*70-1:0] what);
    begin
      #1;
      if (gameport_io_dout !== want) begin
        $display("FAIL: %0s: byte %02x, this bench asks %02x", what, gameport_io_dout, want);
        errors = errors + 1;
      end
    end
  endtask

  task automatic check_sw(input [5:0] want, input [8*70-1:0] what);
    begin
      #1;
      if (switch_lines !== want) begin
        $display("FAIL: %0s: switch lines %06b, this bench asks %06b",
                 what, switch_lines, want);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    // ---- 1. the port decode, all eight addresses, through the real bus ----
    // The card's own claim: any of 0x1480-0x1487 (NP2kai board118.c:860-866). A neighbour is
    // NOT the card, and an untriggered one-shot reads its axes 0 with its buttons released.
    reads_at_start = unmapped_reads;
    for (k = 16'h1470; k <= 16'h1490; k = k + 1) begin
      rd8(k[15:0], b0);
      if (b0 !== 8'hFF && (k < 16'h1480 || k > 16'h1487))
        fail("a port outside 0x1480-0x1487 answered the game port");
      if (k == 16'h1480 && b0 !== 8'hF0) begin
        $display("FAIL: an untriggered game port read %02x, this bench asks F0", b0);
        errors = errors + 1;
      end
    end
    if (unmapped_reads != reads_at_start + 16'd25) begin
      $display("FAIL: 33 ports over 0x1470-0x1490 must leave 25 unmapped, %0d did not",
               unmapped_reads - reads_at_start);
      errors = errors + 1;
    end
    reads_at_start = unmapped_reads;

    wr8(16'h1480, 8'h00);
    rd8(16'h1487, b0);
    if (b0[3:0] !== 4'hF)
      fail("the last of the eight addresses did not show the triggered axes");
    if (unmapped_reads != reads_at_start)
      fail("a write to the game port was counted as unmapped traffic");

    dis = 2'b00; mode = 2'd0; timed = 2'd0; dig_1 = 14'd0; dig_2 = 14'd0;
    axes_idle;
    dig_1[4] = 1'b1;
    check_byte(8'hE0, "stick 1 button 1 held");
    dig_1[4] = 1'b0; dig_1[5] = 1'b1;
    check_byte(8'hD0, "stick 1 button 2 held");
    dig_1 = 14'd0; dig_2[4] = 1'b1;
    check_byte(8'hB0, "stick 2 button 1 held, 2-button mode");
    dig_2[4] = 1'b0; dig_2[5] = 1'b1;
    check_byte(8'h70, "stick 2 button 2 held, 2-button mode");
    mode = 2'd1; dig_2 = 14'd0; dig_1[6] = 1'b1;
    check_byte(8'hB0, "stick 1's third button in 4-button mode");
    dig_1[6] = 1'b0; dig_1[7] = 1'b1;
    check_byte(8'h70, "stick 1's fourth button in 4-button mode");
    dig_1 = 14'd0; dig_2[4] = 1'b1;
    check_byte(8'hF0, "stick 2's buttons in 4-button mode");
    mode = 2'd3;
    check_byte(8'hFF, "Joystick Type = None");

    mode = 2'd0; dig_1 = 14'h3FFF; dig_2 = 14'h3FFF;
    check_byte(8'h00, "both sticks live, every line held");
    dis = 2'b10;
    check_byte(8'hCC, "stick 2 disabled with every line held");
    dis = 2'b01;
    check_byte(8'h33, "stick 1 disabled with every line held");
    dis = 2'b11;
    check_byte(8'hFF, "both sticks disabled");
    dis = 2'b00; dig_1 = 14'd0; dig_2 = 14'd0;

    timed = 2'd0; mode = 2'd0; dis = 2'b00; ana_1 = 16'd0; ana_2 = 16'd0;
    dig_1 = 14'b0000_0000_0000_0010;
    want_cycles = 22 * 55;
    measure_clear(8'h01, 8'h02, "X at the near end (position 0)");
    want_cycles = 524 * 55;
    measure_clear(8'h02, 8'h00, "Y centred, same stick");
    dig_1 = 14'b0000_0000_0000_0001;
    want_cycles = 524 * 55;
    measure_clear(8'h02, 8'h01, "Y centred while X is at its far end");
    want_cycles = 1022 * 55;
    measure_clear(8'h01, 8'h00, "X at the far end (position 255)");
    dig_1 = 14'd0;
    want_cycles = 524 * 55;
    measure_clear(8'h01, 8'h00, "X centred (position 128)");

    ana_1 = {8'h00, 8'h40};
    repeat (4) @(posedge clk);
    want_cycles = 775 * 55;
    measure_clear(8'h01, 8'h00, "X from the analog stick at +64");
    ana_1 = {8'h00, 8'hC0};
    repeat (4) @(posedge clk);
    want_cycles = 273 * 55;
    measure_clear(8'h01, 8'h00, "X from the analog stick at -64");
    // A D-pad direction while the analog stick is deflected keeps the analog source, which is
    // ao486's latch: the player's last deliberate control wins.
    dig_1 = 14'b0000_0000_0000_0001;
    repeat (4) @(posedge clk);
    want_cycles = 273 * 55;
    measure_clear(8'h01, 8'h00, "the deflected analog stick still wins over the D-pad");
    dig_1 = 14'd0; ana_1 = 16'd0;
    repeat (4) @(posedge clk);
    dig_1 = 14'b0000_0000_0000_0001;
    repeat (4) @(posedge clk);
    want_cycles = 1022 * 55;
    measure_clear(8'h01, 8'h00, "the D-pad again once the analog stick is centred");

    // Stick 2's axes are bits 2 and 3, with the same formula: ao486 joystick.v.
    dig_1 = 14'd0; dig_2 = 14'b0000_0000_0000_0010;
    repeat (4) @(posedge clk);
    want_cycles = 22 * 55;
    measure_clear(8'h04, 8'h0B, "stick 2 X at the near end");
    dig_2 = 14'b0000_0000_0000_0100;
    repeat (4) @(posedge clk);
    want_cycles = 1022 * 55;
    measure_clear(8'h08, 8'h00, "stick 2 Y at the far end");
    dig_2 = 14'd0; ana_2 = {8'hC0, 8'h40};
    repeat (4) @(posedge clk);
    want_cycles = 273 * 55;
    measure_clear(8'h08, 8'h07, "stick 2 Y from the analog stick at -64");
    want_cycles = 775 * 55;
    measure_clear(8'h04, 8'h00, "stick 2 X from the analog stick at +64");
    ana_2 = 16'd0; dig_2 = 14'b0000_0000_0000_0010;
    repeat (4) @(posedge clk);
    want_cycles = 22 * 55;
    measure_clear(8'h04, 8'h0B, "stick 2's D-pad again once its analog stick is centred");
    dig_2 = 14'd0;

    timed = 2'd2;
    dig_1 = 14'd0; ana_1 = 16'd0;
    gp_trigger;
    n = 0; gp_read(b0);
    while (((b0 & 8'h01) != 8'd0) && n < 2000) begin
      n = n + 1;
      gp_read(b0);
    end
    if (b0[0] != 1'b0 || n != 128) begin
      $display("FAIL: Timed=0+256 centred: %0d reads saw the bit, this bench asks 128", n);
      errors = errors + 1;
    end
    timed = 2'd1;
    gp_trigger;
    n = 0; gp_read(b0);
    while (((b0 & 8'h01) != 8'd0) && n < 2000) begin
      n = n + 1;
      gp_read(b0);
    end
    if (b0[0] != 1'b0 || n != 78) begin
      $display("FAIL: Timed=8+141 centred: %0d reads saw the bit, this bench asks 78", n);
      errors = errors + 1;
    end
    timed = 2'd3;
    gp_trigger;
    n = 0; gp_read(b0);
    while (((b0 & 8'h01) != 8'd0) && n < 2000) begin
      n = n + 1;
      gp_read(b0);
    end
    if (b0[0] != 1'b0 || n != 134) begin
      $display("FAIL: Timed=6+256 centred: %0d reads saw the bit, this bench asks 134", n);
      errors = errors + 1;
    end
    timed = 2'd2;
    dig_1 = 14'b0000_0000_0000_0010;
    gp_trigger;
    gp_read(b0);
    if (b0[0] != 1'b0)
      fail("Count 0+256 at the near end still reported a running axis");

    timed = 2'd0; mode = 2'd0; dis = 2'b00; dig_1 = 14'd0; dig_2 = 14'd0; ana_1 = 16'd0;
    check_sw(6'b111111, "nothing pressed");
    dig_1[3] = 1'b1;  check_sw(6'b111110, "up");
    dig_1 = 14'd0; dig_1[2] = 1'b1;  check_sw(6'b111101, "down");
    dig_1 = 14'd0; dig_1[1] = 1'b1;  check_sw(6'b111011, "left");
    dig_1 = 14'd0; dig_1[0] = 1'b1;  check_sw(6'b110111, "right");
    dig_1 = 14'd0; dig_1[4] = 1'b1;  check_sw(6'b101111, "button 1");
    dig_1 = 14'd0; dig_1[5] = 1'b1;  check_sw(6'b011111, "button 2");
    dig_1 = 14'h3FFF;                check_sw(6'b000000, "every line held");
    dig_1 = 14'd0; ana_1 = {8'h7F, 8'h7F};
    repeat (4) @(posedge clk);
    check_sw(6'b111111, "the analog stick deflected, which closes no switch");
    ana_1 = 16'd0; dig_2 = 14'h3FFF;
    repeat (4) @(posedge clk);
    check_sw(6'b111111, "stick 2 held, which is not this connector");
    dig_2 = 14'd0; dig_1 = 14'h3FFF; dis = 2'b01;
    check_sw(6'b111111, "stick 1 held but disabled");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GAMEPORT: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_GAMEPORT: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_GAMEPORT: TIMEOUT");
  end

endmodule
