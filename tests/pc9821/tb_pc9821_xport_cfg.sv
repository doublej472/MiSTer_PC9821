`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_XPORT_CFG: the Xe10 chipset configuration ports answer as the machine's XPORT captures read them: 0x0411 reads back the index written and 0x0413 at index 00 reads 13, 53, 93, D3 on successive reads and then the same again (docs/probes/XPORT-XE10-XPMB.TXT `X XPMB I00 v=13,53,93,D3,13,53,93,D3`), and any 0x0411 write restarts that sequence, the same index rewritten included (docs/probes/XUNI-XE10-XPMBPH.TXT: every K<k>A<t> and K<k>S<t> row `post=13,53,93,D3`; FAIL-FIRST: the core continued where it stopped), each XPMB index row reads its captured pair with the index read back, the sweep of indexes 01-FF reads XPORT-XE10-XPMBS.TXT S01-SF0 byte for byte and its POST row after it; 0x0B00 is a word index that reads back the word written, and 0x0B02 reads the XPCB rows, XPORT-XE10-XPCBS.TXT S00-SF0 (0000/005C/00A0 = FC, 0069 = FD, 00F1 = BF) and its POST row; 0x0411 and 0x0B00 read 63 and 0069 as found (the AF rows); 0x045F reads 6F four times (XPORT-XE10-XP45F.TXT) and 0x063E FE (XPORT-XE10-XP63E.TXT); 0x00F0 reads 89 before and after 0x00F1 writes with an HDD on unit 0 and a unit-2 device (XPORT-XE10-XPIDE.TXT COLD, FF, FF4, FFEND). FAIL-FIRST: before the model the core did not decode 0x0411/0x0413, 0x0B00-0x0B02 or 0x045F and read FF at each.

module tb_pc9821_xport_cfg;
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
  reg [7:0]  device_io_dout = 8'hC3;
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

  wire [1:0] d8_bank;   // 0x063C bits 1-0 (the 0xD8000 bank select); unused here

  wire pic_master_cs, pic_slave_cs, pit_cs, interrupt_cs, cal_cs, kbd_cs,
       ata_cs, opna_cs, pcm_cs, gameport_cs, mpu_cs, sdph_cs, gdc_cs;
  wire io_timing_xe10 = 1'b0;
  wire sound_spb = 1'b0;   // the PC-9801-86 is the fitted sound board
  // The XPIDE capture's machine: an IDE HDD on unit 0 (bit 5 clear) and a unit-2 device (bit 6
  // clear), which the shipped CD-ROM build gives (pc9821_system `ide_unit2_present ... : CDROM_EN`).
  pc9821_iobus #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) dut (
      .ide_unit0_present(1'b1), .ide_unit2_present(1'b1),.*);


  integer errors = 0, cases = 0;
  reg [127:0] mbs [0:15];
  reg [127:0] cbs [0:15];
  reg [7:0]   got8;
  reg [15:0]  got16;
  integer     i, j, k, t;
  reg [7:0]   ph_seq [0:3];
  initial begin ph_seq[0] = 8'h13; ph_seq[1] = 8'h53; ph_seq[2] = 8'h93; ph_seq[3] = 8'hD3; end
  // XPMB's index list (tools/hwprobe/xe10t/sec_xport.inc xq_mbidx) and its XPMB/POST values.
  reg [7:0]   mb_ix  [0:21];
  reg [7:0]   mb_val [0:21];
  reg [15:0]  cb_ix  [0:8];
  reg [7:0]   cb_val [0:8];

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

  task automatic wr16(input [15:0] portnum, input [15:0] data);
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

  task automatic rd16(input [15:0] portnum, output [15:0] data);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0011 << portnum[1:0];
      cpu_write = 0;
      cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1;
      data = cpu_dout[{portnum[1:0], 3'b000} +: 16];
      @(negedge clk);
      cpu_valid = 0;
      cpu_be = 0;
      while (dut.state != 0) @(negedge clk);
    end
  endtask

  task automatic rd_is(input [15:0] portnum, input [7:0] want, input [8*64-1:0] what);
    begin
      cases = cases + 1;
      rd1(portnum, got8);
      if (got8 !== want) begin
        $display("MISMATCH %0s: port %04x read %02x, expected %02x", what, portnum, got8, want);
        errors = errors + 1;
      end
    end
  endtask

  task automatic rd16_is(input [15:0] portnum, input [15:0] want, input [8*64-1:0] what);
    begin
      cases = cases + 1;
      rd16(portnum, got16);
      if (got16 !== want) begin
        $display("MISMATCH %0s: port %04x read %04x, expected %04x", what, portnum, got16, want);
        errors = errors + 1;
      end
    end
  endtask

  initial begin
    // The sweeps, one 16-byte row per capture row, the first index's byte leftmost. XPMBS has no
    // index 00 (its reads step the sequence); that byte is never compared.
    mbs[0] = 128'hFF00FF00000000FFFFFFFFFFFFFFFFFF;  // XPMBS S01
    mbs[1] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS S10
    mbs[2] = 128'hFF01FFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS S20
    mbs[3] = 128'hFF0103FFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS S30
    mbs[4] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS S40
    mbs[5] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS S50
    mbs[6] = 128'hFF01FF00FFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS S60
    mbs[7] = 128'hFF00FFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS S70
    mbs[8] = 128'hFF010100FFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS S80
    mbs[9] = 128'hFF010200FFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS S90
    mbs[10] = 128'hFF0101FFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS SA0
    mbs[11] = 128'hFF0101FFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS SB0
    mbs[12] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS SC0
    mbs[13] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS SD0
    mbs[14] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS SE0
    mbs[15] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPMBS SF0
    cbs[0] = 128'hFCFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS S00
    cbs[1] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS S10
    cbs[2] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS S20
    cbs[3] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS S30
    cbs[4] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS S40
    cbs[5] = 128'h7071727F7475FF7770797A7BFC7D7EFF;  // XPCBS S50
    cbs[6] = 128'hFFFFFFFFFFFFFFFF76FDFFFFFFFFFFFF;  // XPCBS S60
    cbs[7] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS S70
    cbs[8] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS S80
    cbs[9] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS S90
    cbs[10] = 128'hFCFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS SA0
    cbs[11] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS SB0
    cbs[12] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS SC0
    cbs[13] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS SD0
    cbs[14] = 128'hFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS SE0
    cbs[15] = 128'hFFBFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;  // XPCBS SF0

    // XPORT-XE10-XPMB.TXT I01-IB2 (each `v=a,a`), and XPMBS POST's 22 values in the same order.
    mb_ix[0]  = 8'h01; mb_val[0]  = 8'h00;  mb_ix[1]  = 8'h03; mb_val[1]  = 8'h00;
    mb_ix[2]  = 8'h04; mb_val[2]  = 8'h00;  mb_ix[3]  = 8'h05; mb_val[3]  = 8'h00;
    mb_ix[4]  = 8'h06; mb_val[4]  = 8'h00;  mb_ix[5]  = 8'h07; mb_val[5]  = 8'hFF;
    mb_ix[6]  = 8'h21; mb_val[6]  = 8'h01;  mb_ix[7]  = 8'h31; mb_val[7]  = 8'h01;
    mb_ix[8]  = 8'h32; mb_val[8]  = 8'h03;  mb_ix[9]  = 8'h61; mb_val[9]  = 8'h01;
    mb_ix[10] = 8'h63; mb_val[10] = 8'h00;  mb_ix[11] = 8'h71; mb_val[11] = 8'h00;
    mb_ix[12] = 8'h81; mb_val[12] = 8'h01;  mb_ix[13] = 8'h82; mb_val[13] = 8'h01;
    mb_ix[14] = 8'h83; mb_val[14] = 8'h00;  mb_ix[15] = 8'h91; mb_val[15] = 8'h01;
    mb_ix[16] = 8'h92; mb_val[16] = 8'h02;  mb_ix[17] = 8'h93; mb_val[17] = 8'h00;
    mb_ix[18] = 8'hA1; mb_val[18] = 8'h01;  mb_ix[19] = 8'hA2; mb_val[19] = 8'h01;
    mb_ix[20] = 8'hB1; mb_val[20] = 8'h01;  mb_ix[21] = 8'hB2; mb_val[21] = 8'h01;
    // XPORT-XE10-XPCB.TXT I0000-I00F0 (each `v=a,a`), and XPCBS POST in the same order.
    cb_ix[0] = 16'h0000; cb_val[0] = 8'hFC;  cb_ix[1] = 16'h0050; cb_val[1] = 8'h70;
    cb_ix[2] = 16'h0055; cb_val[2] = 8'h75;  cb_ix[3] = 16'h0059; cb_val[3] = 8'h79;
    cb_ix[4] = 16'h005C; cb_val[4] = 8'hFC;  cb_ix[5] = 16'h0068; cb_val[5] = 8'h76;
    cb_ix[6] = 16'h0069; cb_val[6] = 8'hFD;  cb_ix[7] = 16'h00A0; cb_val[7] = 8'hFC;
    cb_ix[8] = 16'h00F0; cb_val[8] = 8'hFF;

    repeat (8) @(negedge clk);
    reset = 0;
    repeat (4) @(negedge clk);

    // ==== XP45F, XP63E: four reads as found ====
    for (i = 0; i < 4; i = i + 1) rd_is(16'h045F, 8'h6F, "XP45F RD v=6F,6F,6F,6F");
    for (i = 0; i < 4; i = i + 1) rd_is(16'h063E, 8'hFE, "XP63E RD v=FE,FE,FE,FE");

    // ==== XPIDE: 0x00F0 cold, then after 0x00F1 writes ====
    rd_is(16'h00F0, 8'h89, "XPIDE COLD f0=89,89"); rd_is(16'h00F0, 8'h89, "XPIDE COLD f0=89,89");
    wr(16'h00F1, 8'h00);
    rd_is(16'h00F0, 8'h89, "XPIDE FF t=1 f0=89,89"); rd_is(16'h00F0, 8'h89, "XPIDE FF t=1 f0=89,89");
    wr(16'h00F1, 8'h00);
    rd_is(16'h00F0, 8'h89, "XPIDE FF t=2 f0=89,89"); rd_is(16'h00F0, 8'h89, "XPIDE FF t=2 f0=89,89");
    wr(16'h00F1, 8'h00);
    for (i = 0; i < 4; i = i + 1) rd_is(16'h00F0, 8'h89, "XPIDE FF4 f0=89,89,89,89");
    wr(16'h00F1, 8'h00);
    rd_is(16'h00F0, 8'h89, "XPIDE FFEND f0=89,89"); rd_is(16'h00F0, 8'h89, "XPIDE FFEND f0=89,89");

    // ==== XPMB ====
    rd_is(16'h0411, 8'h63, "XPMB AF i411=63"); rd_is(16'h0411, 8'h63, "XPMB AF i411=63");
    wr(16'h0411, 8'h00);
    rd_is(16'h0413, 8'h13, "XPMB I00 read 1 = 13"); rd_is(16'h0413, 8'h53, "XPMB I00 read 2 = 53");
    rd_is(16'h0413, 8'h93, "XPMB I00 read 3 = 93"); rd_is(16'h0413, 8'hD3, "XPMB I00 read 4 = D3");
    rd_is(16'h0413, 8'h13, "XPMB I00 read 5 = 13"); rd_is(16'h0413, 8'h53, "XPMB I00 read 6 = 53");
    rd_is(16'h0413, 8'h93, "XPMB I00 read 7 = 93"); rd_is(16'h0413, 8'hD3, "XPMB I00 read 8 = D3");
    rd_is(16'h0411, 8'h00, "XPMB I00 ix=00");
    for (i = 0; i < 22; i = i + 1) begin
      wr(16'h0411, mb_ix[i]);
      rd_is(16'h0413, mb_val[i], "XPMB I<xx> v (read 1)");
      rd_is(16'h0413, mb_val[i], "XPMB I<xx> v (read 2)");
      rd_is(16'h0411, mb_ix[i], "XPMB I<xx> ix");
    end
    wr(16'h0411, 8'h63);
    rd_is(16'h0411, 8'h63, "XPMB RESTORE IDX_0411 now=63");

    // ==== XPMBS: indexes 01-FF, one read each, then POST ====
    for (i = 1; i < 256; i = i + 1) begin
      wr(16'h0411, i[7:0]);
      rd_is(16'h0413, mbs[i / 16][127 - 8 * (i % 16) -: 8], "XPMBS S<x>0 sweep");
    end
    for (i = 0; i < 22; i = i + 1) begin
      wr(16'h0411, mb_ix[i]);
      rd_is(16'h0413, mb_val[i], "XPMBS POST");
    end
    wr(16'h0411, 8'h63);

    // ==== XPMBPH (docs/probes/XUNI-XE10-XPMBPH.TXT): after k = 1..3 index-00 reads, a 0x0411 write
    // (63 then 00: K<k>A<t>; 00 rewritten: K<k>S<t>) restarts the sequence: post = 13,53,93,D3 ====
    for (k = 1; k <= 3; k = k + 1) begin
      for (t = 0; t < 6; t = t + 1) begin
        wr(16'h0411, 8'h00);
        for (j = 0; j < k; j = j + 1) rd_is(16'h0413, ph_seq[j], "XPMBPH pre");
        wr(16'h0411, (t % 2 == 0) ? 8'h63 : 8'h00);
        wr(16'h0411, 8'h00);
        for (j = 0; j < 4; j = j + 1) rd_is(16'h0413, ph_seq[j], "XPMBPH post=13,53,93,D3");
      end
    end
    wr(16'h0411, 8'h63);
    rd_is(16'h0411, 8'h63, "XPMBPH RESTORE IDX_0411 now=63");

    // ==== XPCB ====
    rd16_is(16'h0B00, 16'h0069, "XPCB AF i0b00=0069"); rd16_is(16'h0B00, 16'h0069, "XPCB AF i0b00=0069");
    for (i = 0; i < 9; i = i + 1) begin
      wr16(16'h0B00, cb_ix[i]);
      rd_is(16'h0B02, cb_val[i], "XPCB I<xxxx> v (read 1)");
      rd_is(16'h0B02, cb_val[i], "XPCB I<xxxx> v (read 2)");
      rd16_is(16'h0B00, cb_ix[i], "XPCB I<xxxx> ix");
    end
    wr16(16'h0B00, 16'h0069);
    rd16_is(16'h0B00, 16'h0069, "XPCB RESTORE IDX_0B00 now=0069");

    // ==== XPCBS: indexes 0000-00FF, one read each, then POST ====
    for (i = 0; i < 256; i = i + 1) begin
      wr16(16'h0B00, {8'h00, i[7:0]});
      rd_is(16'h0B02, cbs[i / 16][127 - 8 * (i % 16) -: 8], "XPCBS S<x>0 sweep");
    end
    for (i = 0; i < 9; i = i + 1) begin
      wr16(16'h0B00, cb_ix[i]);
      rd_is(16'h0B02, cb_val[i], "XPCBS POST");
    end
    wr16(16'h0B00, 16'h0069);
    rd16_is(16'h0B00, 16'h0069, "XPCBS RESTORE IDX_0B00 now=0069");

    // ==== VERDICT ====
    $display("NOTE xport_cfg: %0d cases, %0d mismatched, sim %0t", cases, errors, $time);
    if (errors == 0) begin
      $display("TB_PC9821_XPORT_CFG: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_XPORT_CFG: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_XPORT_CFG: TIMEOUT");
  end

endmodule
