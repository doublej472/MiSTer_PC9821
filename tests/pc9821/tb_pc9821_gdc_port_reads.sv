`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The text GDC's status bit 0 and the 0x9A0 index-0x0A query, through the real pc9821_iobus and pc9821_crtc wired as pc9821_system wires them (device_rd_wait = gdc_cs), against the Xe10's XAUTO run 2 (docs/probes/XAUTO2-XE10-RAST2.TXT, -GDCM.TXT; the same XE10L binary on the core: docs/probes/core/XAUTO2-CORE-RAST2-fbd1d1a7-s10.TXT): status bit 0 of port 0x60 toggles once per CPU read of 0x60 and on nothing else - 4096 reads give 4095 transitions with 0, 1, 2, 3, 4, 7, 8 and 16 idle clk_sys between reads (DRS cfg=N00-N16 tr=4095, runs of 1), with an OUT 0x5F, an IN 0xA0 or an IN 0x02 between (F00, S00, I00 tr=4095), and with an unrecorded second IN 0x60 between it reads a constant (D00 tr=0); the status reads of CSRR's eight status/data pairs alternate with an IN 0x62 between (CSRR_RAW st=04 05 04 05 ...), and its data reads after the three address bytes read FF (CSRR_RAW d=75 03 00 FF FF FF FF FF; XUNI-XE10-GDCM.TXT CSRR d=24 03 00 FF FF; FAIL-FIRST: the core answered 00 00 for the two bytes after the address); the status trace of a SYNC block written byte by byte (an IN 0x60, the OUT to 0x62 or 0x60, an IN 0x60) is constant (GDCM TRACE SYNC st=05 x10), so GDC writes do not toggle it; and it holds over 4000 idle clk_sys with the dot clock running. The 0x9A0 query at index 0x0A reads 01 after the 640x480 256-colour mode's 0x6A writes (256-colour on, both GDC clock bits set, 0x09A8 = 01) and 00 after the 31 kHz 640x400 mode's (256-colour off, the clock bits left set), without NP2kai's clock-bit OR (STATE RAST2 mode=48 q0A=01, mode=31 q0A=00). Port 0xA8 holds a separate index per analogue mode (XAUTO2-XE10-GDCM.TXT:53-55, XE10L /GDCM PA8, 0xAB written in each): in 16-colour mode it reads back the low four bits (A16 was=0F a8=0B, 0xAA/0xAC/0xAE of entry 0x0B 00/0F/0F), the 256-colour index keeps its own byte across that write and takes the full 0xAB (A256 was=FF a8=AB), and the 16-colour index keeps 0x0B across the 256-colour write (A16_AFTER was=0B); the as-found 0F and FF are written in first. FAIL-FIRST: with one 8-bit 0xA8 register answered whole in both analogue modes (the pre-change pc9821_crtc) A16 reads AB and A256 reads AB; with bit 0 toggled per dot clock (the pre-change pc9821_crtc) the transition counts follow the read spacing and D00 alternates; with the clock bit ORed in, index 0x0A reads 03 and 02.

`default_nettype none

module tb_pc9821_gdc_port_reads;
  reg  gdc_clock_5m = 1'b0;
  reg  msw_hold = 1'b0;
  reg  text_lines_20 = 1'b0;
  // Floppy mode list position 1, 1M (0x861E = 0x76): the measured machine, whose capture
  // (docs/probes/FDMODE-XE10.TXT, 0x00BE = FF) P13 cites. The OSD default, position 0 =
  // Auto (1M), reads 0x00BE bit 2 clear (tb_pc9821_floppy_mode).
  reg  [1:0] floppy_mode = 2'd1;
  wire [23:0] setup_cfg;
  wire        beep_mute;
  wire [1:0]  beep_vol;

  reg clk = 0;
  always #10 clk = ~clk;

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
  wire       device_rd_wait;
  reg        egc_gate = 1'b0;
  wire [10:0] gdc_ff2_state;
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

  wire [1:0] d8_bank;   // 0x063C bits 1-0 (the 0xD8000 bank select); unused here

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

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

  // pc9821_system: device_rd_wait = gdc_cs || opna_rd_wait; the GDC block reads through device_io_dout.
  assign device_rd_wait = gdc_cs;
  wire [7:0] crtc_io_dout;
  assign device_io_dout = crtc_io_dout;

  // A 21.0526 MHz dot enable from the 100 MHz bench clock (the 24 kHz dot clock).
  reg pixel_ce = 1'b0;
  integer ce_acc = 0;
  always @(posedge clk) begin
    if (ce_acc + 210526 >= 1000000) begin
      ce_acc <= ce_acc + 210526 - 1000000;
      pixel_ce <= 1'b1;
    end else begin
      ce_acc <= ce_acc + 210526;
      pixel_ce <= 1'b0;
    end
  end

  /* verilator lint_off PINMISSING */
  pc9821_crtc u_crtc (
      .clk_sys(clk), .rst_n_sys(!reset), .rst_n_vid(!reset), .pixel_ce(pixel_ce),
      .gfx_win_on(1'b0), .crt31k(crt31k),
      .io_wr(device_io_wr && gdc_cs), .io_rd(device_io_rd && gdc_cs),
      .io_addr(device_io_addr[7:0]), .io_din(device_io_din), .io_dout(crtc_io_dout),
      .gdc_ff2_state(gdc_ff2_state),
      .tram_cpu_addr(14'd0), .tram_cpu_din(8'h00), .tram_cpu_we(1'b0),
      .wk_tr_read(1'b0), .wk_tr_addr(14'd0),
      .ank_word(16'h0000), .jc_rd_q(32'd0), .cg_ram_vid_q(8'h00),
      .vsync_irq_arm(1'b0)
  );
  /* verilator lint_on PINMISSING */

  integer errors = 0, cases = 0;

  // ==== CHECKS ====
  task automatic rd_is(input [15:0] portnum, input [7:0] want, input [8*72-1:0] what);
    reg [7:0] got;
    begin
      cases = cases + 1;
      rd1(portnum, got);
      if (got !== want) begin
        $display("MISMATCH %0s: port %04x read %02x, expected %02x", what, portnum, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s = %02x", what, got);
    end
  endtask

  task automatic expect_tr(input [8*40-1:0] what, input integer got, input integer want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH %0s: %0d bit-0 transitions, the Xe10 gives %0d", what, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s: %0d bit-0 transitions", what, got);
    end
  endtask

  localparam integer N = 4096;
  // spacing 0..16: idle clk_sys; 100 OUT 0x5F; 101 IN 0xA0; 102 IN 0x02; 103 a second IN 0x60.
  task automatic drs(input integer spacing, output integer tr);
    integer k;
    reg [7:0] v, junk;
    reg prev;
    begin
      tr = 0;
      for (k = 0; k < N; k = k + 1) begin
        rd1(16'h0060, v);
        if (k > 0 && v[0] !== prev) tr = tr + 1;
        prev = v[0];
        case (spacing)
          100: wr(16'h005F, 8'h00);
          101: rd1(16'h00A0, junk);
          102: rd1(16'h0002, junk);
          103: rd1(16'h0060, junk);
          default: repeat (spacing) @(negedge clk);
        endcase
      end
    end
  endtask

  reg [7:0] sync_blk [0:9];
  integer tr, i, sp;
  reg [7:0] v, d, prev_st;

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    // ==== 0x9A0 index 0x0A (docs/probes/XAUTO2-XE10-RAST2.TXT STATE lines) ====
    wr(16'h09A0, 8'h0A); rd_is(16'h09A0, 8'h00, "index 0x0A as found (STATE ID q0A=00)");
    wr(16'h006A, 8'h07); wr(16'h006A, 8'h21); wr(16'h006A, 8'h06);
    wr(16'h006A, 8'h83); wr(16'h006A, 8'h85); wr(16'h09A8, 8'h01);
    if (gdc_ff2_state[9:7] !== 3'b111) begin
      $display("MISMATCH the 640x480 0x6A writes left FF2 256/clock = %b, want 111", gdc_ff2_state[9:7]);
      errors = errors + 1;
    end
    wr(16'h09A0, 8'h0A); rd_is(16'h09A0, 8'h01, "index 0x0A in 640x480 256 (STATE RAST2 mode=48 q0A=01)");
    wr(16'h006A, 8'h07); wr(16'h006A, 8'h20); wr(16'h006A, 8'h06);
    wr(16'h09A0, 8'h0A); rd_is(16'h09A0, 8'h00, "index 0x0A in 31 kHz 640x400 (STATE RAST2 mode=31 q0A=00)");
    wr(16'h09A8, 8'h00);

    // ==== status bit 0: DRS windows (docs/probes/XAUTO2-XE10-RAST2.TXT X RAST2 DRS) ====
    for (sp = 0; sp <= 16; sp = sp + 1) begin
      if (sp == 0 || sp == 1 || sp == 2 || sp == 3 || sp == 4 || sp == 7 || sp == 8 || sp == 16) begin
        drs(sp, tr);
        $display("NOTE     DRS N%02d: %0d idle clk_sys between reads", sp, sp);
        expect_tr("DRS Nxx", tr, N - 1);
      end
    end
    drs(100, tr); expect_tr("DRS F00 (OUT 0x5F between)", tr, N - 1);
    drs(101, tr); expect_tr("DRS S00 (IN 0xA0 between)", tr, N - 1);
    drs(102, tr); expect_tr("DRS I00 (IN 0x02 between)", tr, N - 1);
    drs(103, tr); expect_tr("DRS D00 (a second IN 0x60 between)", tr, 0);

    // ==== CSRR: status/data pairs (X RAST2 CSRR_RAW st=04 05 04 05 04 05 04 05) ====
    wr(16'h0062, 8'hE0);
    tr = 0;
    for (i = 0; i < 8; i = i + 1) begin
      rd1(16'h0060, v);
      if (i > 0 && v[0] !== prev_st[0]) tr = tr + 1;
      prev_st = v;
      rd1(16'h0062, d);
      // CSRR_RAW d=75 03 00 FF FF FF FF FF: the two bytes after the address and the reads past
      // the queue are FF (docs/probes/XAUTO2-XE10-RAST2.TXT:126, XUNI-XE10-GDCM.TXT:61).
      if (i >= 3 && d !== 8'hFF) begin
        $display("FAIL: CSRR data read %0d = %02h, the Xe10 reads FF", i, d);
        errors = errors + 1;
      end
    end
    for (i = 0; i < 16; i = i + 1) begin
      rd1(16'h0060, v);
      if (v[0] !== prev_st[0]) tr = tr + 1;
      prev_st = v;
    end
    expect_tr("CSRR_RAW 8 pairs + 16 status reads", tr, 23);

    // ==== a SYNC block byte by byte (X GDCM TRACE SYNC st=05 x10) ====
    sync_blk[0] = 8'h0F; sync_blk[1] = 8'h10; sync_blk[2] = 8'h4E; sync_blk[3] = 8'h07;
    sync_blk[4] = 8'h25; sync_blk[5] = 8'h07; sync_blk[6] = 8'h07; sync_blk[7] = 8'h90;
    sync_blk[8] = 8'h65; sync_blk[9] = 8'h0D;
    tr = 0;
    for (i = 0; i < 10; i = i + 1) begin
      rd1(16'h0060, v);
      wr((i == 0 || i == 9) ? 16'h0062 : 16'h0060, sync_blk[i]);
      rd1(16'h0060, v);
      if (i > 0 && v[0] !== prev_st[0]) tr = tr + 1;
      prev_st = v;
    end
    expect_tr("GDCM TRACE SYNC (IN, OUT, IN per byte)", tr, 0);

    // ==== no reads: no toggle, with the dot clock running ====
    tr = 0;
    for (i = 0; i < 16; i = i + 1) begin
      rd1(16'h0060, v);
      if (i > 0 && v[0] !== prev_st[0]) tr = tr + 1;
      prev_st = v;
      repeat (4000) @(negedge clk);
    end
    expect_tr("16 reads 4000 clk_sys apart", tr, 15);

    // ==== 0xA8 per mode (docs/probes/XAUTO2-XE10-GDCM.TXT:53-55, X GDCM A8) ====
    wr(16'h006A, 8'h01); wr(16'h006A, 8'h07); wr(16'h006A, 8'h21); wr(16'h006A, 8'h06);
    wr(16'h00A8, 8'hFF);
    wr(16'h006A, 8'h07); wr(16'h006A, 8'h20); wr(16'h006A, 8'h06);
    wr(16'h00A8, 8'h0F);
    rd_is(16'h00A8, 8'h0F, "A8 A16 was=0F");
    wr(16'h00A8, 8'hAB);
    rd_is(16'h00A8, 8'h0B, "A8 A16 a8=0B");
    rd_is(16'h00AA, 8'h00, "A8 A16 aa=00");
    rd_is(16'h00AC, 8'h0F, "A8 A16 ac=0F");
    rd_is(16'h00AE, 8'h0F, "A8 A16 ae=0F");
    wr(16'h006A, 8'h01); wr(16'h006A, 8'h07); wr(16'h006A, 8'h21); wr(16'h006A, 8'h06);
    rd_is(16'h00A8, 8'hFF, "A8 A256 was=FF");
    wr(16'h00A8, 8'hAB);
    rd_is(16'h00A8, 8'hAB, "A8 A256 a8=AB");
    wr(16'h006A, 8'h07); wr(16'h006A, 8'h20); wr(16'h006A, 8'h06);
    rd_is(16'h00A8, 8'h0B, "A8 A16_AFTER was=0B");
    wr(16'h00A8, 8'hAB);
    rd_is(16'h00A8, 8'h0B, "A8 A16_AFTER a8=0B");
    rd_is(16'h00AA, 8'h00, "A8 A16_AFTER aa=00");
    rd_is(16'h00AC, 8'h0F, "A8 A16_AFTER ac=0F");
    rd_is(16'h00AE, 8'h0F, "A8 A16_AFTER ae=0F");

    // ==== VERDICT ====
    $display("NOTE gdc_port_reads: %0d cases, %0d mismatched, sim %0t", cases, errors, $time);
    if (errors == 0) begin
      $display("TB_PC9821_GDC_PORT_READS: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_GDC_PORT_READS: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_GDC_PORT_READS: TIMEOUT");
  end

endmodule
