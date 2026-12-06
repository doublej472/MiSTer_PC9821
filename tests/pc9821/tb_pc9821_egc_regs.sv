`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_EGC_REGS:
// The EGC's register file and its GRCG back-compat gate, checked against NP2kai: the eight registers 0x04A0-0x04AE (access, fgbg, ope, fg, mask, bg, sft, leng) are write-only with 0xFF read-back at all sixteen ports, gate clear at power-up and gate set over written values (docs/probes/PORTS.TXT reads FF at 04A0..04AF), hold egc_reset()'s power-up values, drop every write while the EGC enable is clear, hold the mask register while 0x04A2's bits 13-14 are set, and re-arm the shifter on 0x04AC/0x04AE; then the GRCG-compat dispatch, where with the EGC gate clear the 0x7C/0x7E tile registers still own a plane-window store and with it set the EGC engine owns it instead, and where NP2kai's real gate (the EGC mode AND the GRCG CG-mode bit 7) keeps a store whose GRCG bit 7 is clear on the plain back-compat path - ASSERTED through the bench's own model of that AND (egc_disp_gate = egc_gate && grcg_cg, the same post-AND gate pc9821_system's gdc_egc_mem_gate forms). Section C is FAIL-FIRST: a configuration write (0x4A6 fg) issued while an EGC op is still in flight must NOT change that op - the op uses the register image it was ACCEPTED with, exactly as NP2kai's atomic op does - and must still take effect on the NEXT op (latched at the accept, not dropped); it fails on the pre-change pc9821_egc, where the produce read the registers live and the in-flight op took the new fg.

module tb_pc9821_egc_regs;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;


  // ==== DUT ====

  reg [3:0]  bios_set = 4'd0;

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
  reg [7:0] device_io_dout = 8'hC3;
  reg device_rd_wait = 1'b0;
  wire [3:0] top_bank;
  wire sound_extend;
  wire        beep_mute;
  wire [1:0]  beep_vol;
  wire ide_rom_enable, bios_ram_gate;
  wire ide_ram_gate;
  wire [7:0] win0_sel;
  wire       win0_sel_moved;
  wire sys16m_en;
  wire top_shadow_en;
  wire soft_reboot;
  wire fdc_irq;
  wire fdc_irq10;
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
  wire [7:0] dbg_last_io_data;
  wire dbg_last_io_rd, dbg_last_io_wr;
  wire dbg_last_io_stb;

  wire [7:0]  dbg_fdc_state;
  wire [7:0]  dbg_fdc_cmd;
  wire [31:0] dbg_fdc_result;
  wire [31:0] dbg_fdc_chrn;
  reg cal_cdat = 0;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg triple_fault_reset = 1'b0;
  wire [1:0] ems_state;
  // NP2kai dispatches the EGC only with VOPBIT_EGC && VOPBIT_GRCG; grcg_cg tracks the GRCG bit so gvram sees the post-AND gate.
  reg egc_gate = 1'b0;
  reg grcg_cg  = 1'b0;
  wire egc_disp_gate = egc_gate && grcg_cg;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire egc_shift_we;
  integer egc_shift_pulses = 0;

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
  pc9821_iobus #(.SDIP_WRITES_ENABLED(1)) io (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);


  reg        grcg_we = 0;
  reg [7:0]  grcg_addr = 0, grcg_din = 0;
  reg        gv_access_page = 0;
  reg [1:0]  win_plane = 0;
  reg [14:0] win_offset = 0;
  reg [31:0] gv_din = 0;
  reg [3:0]  gv_be = 4'hF;
  reg        gv_valid = 0, gv_write = 0;
  wire [31:0] gv_dout;
  wire [127:0] gv_line_dout;
  wire gv_ready, gv_resp_valid, gv_line_resp_valid;

  pc9821_gvram_dut #(.SYS_CLOCK_HZ(100_000_000)) gv (
      .clk(clk), .reset(reset),
      .access_page(gv_access_page),
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(gv_din), .cpu_be(gv_be), .cpu_line_read(1'b0),
      .cpu_valid(gv_valid), .cpu_write(gv_write),
      .cpu_dout(gv_dout), .cpu_line_word(gv_line_dout),
      .cpu_ready(gv_ready), .cpu_resp_valid(gv_resp_valid),
      .cpu_line_word_valid(gv_line_resp_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .egc_gate(egc_disp_gate), .egc_access(egc_access), .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope), .egc_fg(egc_fg), .egc_mask(egc_mask), .egc_bg(egc_bg),
      .egc_sft(egc_sft), .egc_leng(egc_leng), .egc_shift_we(egc_shift_we),
      .scan_enable(1'b0), .scan_line_tick(1'b0), .scan_page(1'b0),
      .scan_line_base(15'd0), .line_rd_addr(7'd0), .line_rd_sel(1'b0),
      .line_data(), .line_sel(), .line_ready());

  // ==== STIMULUS ====

  `include "egc_xe10_vectors.svh"

  integer errors = 0;

  task automatic fail(input [8*96-1:0] what);
    begin
      $display("FAIL %0s", what);
      errors = errors + 1;
    end
  endtask

  task automatic io_read(input [15:0] portnum, output [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_write = 0; cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1; data = cpu_dout[{lane, 3'b000} +: 8];
      @(negedge clk);
      cpu_valid = 0; cpu_be = 0;
      while (io.state != 0) @(negedge clk);
    end
  endtask

  task automatic io_write_byte(input [15:0] portnum, input [7:0] data);
    reg [1:0] lane;
    begin
      lane = portnum[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0001 << lane;
      cpu_din = {24'd0, data} << (lane * 8);
      cpu_write = 1; cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0; cpu_write = 0; cpu_be = 0;
      while (io.state != 0) @(negedge clk);
    end
  endtask


  task automatic io_write_word(input [15:0] portnum, input [15:0] data);
    begin
      @(negedge clk);
      cpu_addr = {16'd0, portnum[15:2], 2'b00};
      cpu_be = 4'b0011 << portnum[1:0];
      cpu_din = {16'd0, data} << (portnum[1:0] * 8);
      cpu_write = 1; cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 0; cpu_write = 0; cpu_be = 0;
      while (io.state != 0) @(negedge clk);
    end
  endtask

  task automatic grcg_port(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk); grcg_addr = a; grcg_din = d; grcg_we = 1;
      if (a == 8'h7C) grcg_cg = d[7];
      @(negedge clk); grcg_we = 0;
    end
  endtask

  task automatic grcg_tiles(input [7:0] b, input [7:0] r, input [7:0] g, input [7:0] e);
    begin
      grcg_port(8'h7E, b); grcg_port(8'h7E, r);
      grcg_port(8'h7E, g); grcg_port(8'h7E, e);
    end
  endtask

  task automatic gv_store(input [1:0] plane, input [14:0] off,
                          input [31:0] din, input [3:0] be);
    begin
      @(negedge clk);
      win_plane = plane; win_offset = off; gv_din = din; gv_be = be;
      gv_write = 1; gv_valid = 1;
      while (!gv_ready) @(negedge clk);
      @(negedge clk);
      gv_valid = 0; gv_write = 0; gv_be = 4'hF;
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic gv_load(input [1:0] plane, input [14:0] off, output [31:0] d);
    begin
      // With the GRCG armed at 0x80 a plane-window read is NP2kai's memtcr tile-compare.
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      win_plane = plane; win_offset = off; gv_be = 4'hF;
      gv_write = 0; gv_valid = 1;
      while (!gv_ready) @(negedge clk);
      while (!gv_resp_valid) @(negedge clk);
      #1; d = gv_dout;
      @(negedge clk); gv_valid = 0;
      repeat (2) @(posedge clk);
    end
  endtask

  task automatic gv_byte(input [1:0] p, input [14:0] c, output [7:0] v);
    reg [31:0] d;
    begin
      gv_load(p, {c[14:2], 2'b00}, d);
      v = d[{c[1:0], 3'b000} +: 8];
    end
  endtask

  task automatic expect_dword(input [1:0] plane, input [14:0] off,
                              input [31:0] want, input [8*48-1:0] what);
    reg [31:0] got;
    begin
      gv_load(plane, {off[14:2], 2'b00}, got);
      if (got !== want) begin
        $display("FAIL %0s: plane %0d off %04x got %08x want %08x",
                 what, plane, off[14:0], got, want);
        errors = errors + 1;
      end
    end
  endtask

  task automatic expect_reset_regs(input [8*40-1:0] when);
    begin
      if (egc_access !== 16'hFFF0) begin
        $display("FAIL %0s: access reset %04x, want FFF0", when, egc_access);
        errors = errors + 1;
      end
      if (egc_fgbg !== 16'h00FF) begin
        $display("FAIL %0s: fgbg reset %04x, want 00FF", when, egc_fgbg);
        errors = errors + 1;
      end
      if (egc_ope !== 16'h0000) begin
        $display("FAIL %0s: ope reset %04x, want 0000", when, egc_ope);
        errors = errors + 1;
      end
      if (egc_fg !== 16'h0000) begin
        $display("FAIL %0s: fg reset %04x, want 0000", when, egc_fg);
        errors = errors + 1;
      end
      if (egc_mask !== 16'hFFFF) begin
        $display("FAIL %0s: mask reset %04x, want FFFF", when, egc_mask);
        errors = errors + 1;
      end
      if (egc_bg !== 16'h0000) begin
        $display("FAIL %0s: bg reset %04x, want 0000", when, egc_bg);
        errors = errors + 1;
      end
      if (egc_sft !== 16'h0000) begin
        $display("FAIL %0s: sft reset %04x, want 0000", when, egc_sft);
        errors = errors + 1;
      end
      if (egc_leng !== 16'h000F) begin
        $display("FAIL %0s: leng reset %04x, want 000F", when, egc_leng);
        errors = errors + 1;
      end
    end
  endtask

  always @(posedge clk) if (egc_shift_we) egc_shift_pulses = egc_shift_pulses + 1;

  // ==== CHECKS ====
  reg [7:0] value;

  initial begin
    repeat (4) @(posedge clk);
    reset = 0;
    repeat (4) @(posedge clk);



    // NP2kai egc_reset() (mem/memegc.c:69-80): access 0xFFF0, fgbg 0x00FF, mask 0xFFFF, leng 0x000F, the rest 0.
    expect_reset_regs("power-up");

    // Reads 0xFF at all sixteen ports (docs/probes/PORTS.TXT rows 04A0..04AF; docs/probes/KIT1-XE10-W4A0.TXT); NP2kai attaches out handlers only (io/egc.c:101-107).
    for (integer p = 0; p < 16; p = p + 1) begin
      io_read(16'h04A0 + p, value);
      if (value !== 8'hFF) begin
        $display("FAIL read-back 0x%04x = %02x, want FF", 16'h04A0 + p, value);
        errors = errors + 1;
      end
    end

    // NP2kai gates egc_o4a0 (io/egc.c:24) and egc_w16 (:142) on VOPBIT_EGC.
    egc_gate = 1'b0;
    @(negedge clk);
    io_write_word(16'h04A0, 16'h1234);
    io_write_word(16'h04A2, 16'h5678);
    io_write_word(16'h04A4, 16'h9ABC);
    io_write_word(16'h04A6, 16'hDEF0);
    io_write_word(16'h04A8, 16'hABCD);
    io_write_word(16'h04AA, 16'h0F0F);
    io_write_word(16'h04AC, 16'h1357);
    io_write_word(16'h04AE, 16'h2468);
    expect_reset_regs("gate clear");

    // 0x4A6 under 0x4A2 = FG, 0x4AA under 0x4A2 = BG; dropped while 0x4A2 bits 13-14 are clear (section D).
    egc_gate = 1'b1;
    @(negedge clk);
    io_write_word(16'h04A0, 16'h1234);
    io_write_word(16'h04A2, 16'h00FF);
    io_write_word(16'h04A4, 16'h9ABC);
    io_write_word(16'h04A8, 16'hABCD);
    if (egc_fgbg !== 16'h00FF) begin
      $display("FAIL fgbg latched %04x, want 00FF", egc_fgbg); errors = errors + 1;
    end
    io_write_word(16'h04A2, 16'h40FF);
    io_write_word(16'h04A6, 16'hDEF0);
    io_write_word(16'h04A2, 16'h20FF);
    io_write_word(16'h04AA, 16'h0F0F);
    io_write_word(16'h04A2, 16'h00FF);
    io_write_word(16'h04AC, 16'h1357);
    io_write_word(16'h04AE, 16'h2468);
    if (egc_access !== 16'h1234) begin
      $display("FAIL access latched %04x, want 1234", egc_access); errors = errors + 1;
    end
    if (egc_fgbg !== 16'h00FF) begin
      $display("FAIL fgbg latched %04x, want 00FF", egc_fgbg); errors = errors + 1;
    end
    if (egc_ope !== 16'h9ABC) begin
      $display("FAIL ope latched %04x, want 9ABC", egc_ope); errors = errors + 1;
    end
    if (egc_fg !== 16'hDEF0) begin
      $display("FAIL fg latched %04x, want DEF0", egc_fg); errors = errors + 1;
    end
    if (egc_mask !== 16'hABCD) begin
      $display("FAIL mask latched %04x, want ABCD", egc_mask); errors = errors + 1;
    end
    if (egc_bg !== 16'h0F0F) begin
      $display("FAIL bg latched %04x, want 0F0F", egc_bg); errors = errors + 1;
    end
    if (egc_sft !== 16'h1357) begin
      $display("FAIL sft latched %04x, want 1357", egc_sft); errors = errors + 1;
    end
    if (egc_leng !== 16'h2468) begin
      $display("FAIL leng latched %04x, want 2468", egc_leng); errors = errors + 1;
    end


    io_write_byte(16'h04A0, 8'h5A);
    io_write_byte(16'h04A1, 8'hA5);
    if (egc_access !== 16'hA55A) begin
      $display("FAIL byte access latched %04x, want A55A", egc_access); errors = errors + 1;
    end

    // NP2kai has no in handler at 0x4A0-0x4AF (io/egc.c:101-107).
    for (integer p = 0; p < 16; p = p + 1) begin
      io_read(16'h04A0 + p, value);
      if (value !== 8'hFF) begin
        $display("FAIL gate-set read-back 0x%04x = %02x, want FF", 16'h04A0 + p, value);
        errors = errors + 1;
      end
    end

    // NP2kai case 0x08/0x09: `!(egc.fgbg & 0x6000)`.
    io_write_word(16'h04A2, 16'h0000);
    io_write_word(16'h04A8, 16'h1111);
    if (egc_mask !== 16'h1111) begin
      $display("FAIL mask latched %04x with fgbg field clear, want 1111", egc_mask);
      errors = errors + 1;
    end
    io_write_word(16'h04A2, 16'h2000);
    io_write_word(16'h04A8, 16'h2222);
    if (egc_mask !== 16'h1111) begin
      $display("FAIL mask latched %04x with fgbg bit 13 set, want 1111", egc_mask);
      errors = errors + 1;
    end
    io_write_word(16'h04A2, 16'h4000);
    io_write_word(16'h04A8, 16'h3333);
    if (egc_mask !== 16'h1111) begin
      $display("FAIL mask latched %04x with fgbg bit 14 set, want 1111", egc_mask);
      errors = errors + 1;
    end
    io_write_word(16'h04A2, 16'h0000);
    io_write_word(16'h04A8, 16'h4444);
    if (egc_mask !== 16'h4444) begin
      $display("FAIL mask latched %04x after fgbg cleared, want 4444", egc_mask);
      errors = errors + 1;
    end
    if (egc_fgbg !== 16'h0000) begin
      $display("FAIL fgbg latched %04x, want 0000", egc_fgbg); errors = errors + 1;
    end

    // NP2kai cases 0x0c..0x0f run egcshift() (io/egc.c:91-113).
    egc_shift_pulses = 0;
    io_write_word(16'h04AC, 16'h0300);
    io_write_word(16'h04AE, 16'h027F);
    if (egc_sft !== 16'h0300 || egc_leng !== 16'h027F) begin
      $display("FAIL sft/leng latched %04x/%04x, want 0300/027F", egc_sft, egc_leng);
      errors = errors + 1;
    end
    if (egc_shift_pulses != 4) begin
      $display("FAIL shifter re-arm pulsed %0d, want 4 (two word writes)", egc_shift_pulses);
      errors = errors + 1;
    end


    egc_gate = 1'b0;
    @(negedge clk);
    io_write_word(16'h04A0, 16'h0000);
    if (egc_access !== 16'hA55A) begin
      $display("FAIL access moved while the gate was clear: %04x", egc_access);
      errors = errors + 1;
    end




    grcg_port(8'h7C, 8'h00);
    gv_store(2'd0, 15'h0100, 32'h1122_3344, 4'hF);
    expect_dword(2'd0, 15'h0100, 32'h1122_3344, "plain store B");
    expect_dword(2'd1, 15'h0100, 32'h0000_0000, "plain store B leaves R");
    expect_dword(2'd2, 15'h0100, 32'h0000_0000, "plain store B leaves G");
    expect_dword(2'd3, 15'h0100, 32'h0000_0000, "plain store B leaves E");

    // NP2kai mem/memvram.c memtdw0_wr8 = TDWWR8.
    grcg_tiles(8'h11, 8'h22, 8'h33, 8'h44);
    grcg_port(8'h7C, 8'h80);
    gv_store(2'd0, 15'h0200, 32'hCAFE_F00D, 4'hF);
    expect_dword(2'd0, 15'h0200, 32'h1111_1111, "GRCG TDW tile B");
    expect_dword(2'd1, 15'h0200, 32'h2222_2222, "GRCG TDW tile R");
    expect_dword(2'd2, 15'h0200, 32'h3333_3333, "GRCG TDW tile G");
    expect_dword(2'd3, 15'h0200, 32'h4444_4444, "GRCG TDW tile E");

    // NP2kai's operate GRCG bits are 0x7C bits 7:6.
    grcg_port(8'h7C, 8'h00);
    gv_store(2'd0, 15'h0300, 32'h5566_7788, 4'hF);
    expect_dword(2'd0, 15'h0300, 32'h5566_7788, "bit7-clear store is plain");
    expect_dword(2'd1, 15'h0300, 32'h0000_0000, "bit7-clear store leaves R");

    grcg_port(8'h7C, 8'h40);
    gv_store(2'd0, 15'h0500, 32'h99AA_BBCC, 4'hF);
    expect_dword(2'd0, 15'h0500, 32'h99AA_BBCC, "bit6-only store is plain");
    expect_dword(2'd1, 15'h0500, 32'h0000_0000, "bit6-only store leaves R");

    // BIOS 0x1400 colour fill: BANK7.BIN@0x35A1.
    egc_gate = 1'b1;
    @(negedge clk);
    io_write_word(16'h04A0, 16'hFFF0);
    io_write_word(16'h04A2, 16'h00FF);
    io_write_word(16'h04A8, 16'hFFFF);
    io_write_word(16'h04A2, 16'h40FF);
    io_write_word(16'h04A4, 16'h1400);
    io_write_word(16'h04A6, 16'h0009);
    io_write_word(16'h04AC, 16'h0000);
    io_write_word(16'h04AE, 16'h027F);
    grcg_tiles(8'h11, 8'h22, 8'h33, 8'h44);
    grcg_port(8'h7C, 8'h80);
    gv_store(2'd0, 15'h0600, 32'h0000_0000, 4'hF);
    egc_gate = 1'b0;
    @(negedge clk);
    expect_dword(2'd0, 15'h0600, 32'hFFFF_FFFF, "EGC fill plane B");
    expect_dword(2'd1, 15'h0600, 32'h0000_0000, "EGC fill plane R");
    expect_dword(2'd2, 15'h0600, 32'h0000_0000, "EGC fill plane G");
    expect_dword(2'd3, 15'h0600, 32'hFFFF_FFFF, "EGC fill plane E");

    // NP2kai: VOPBIT_EGC alone selects vacctbl 2 = memvram0, a plain store (i386c/cpumem.c:287-295, mem/memvram.c memvram0_wr8 = VRAMWR8).
    egc_gate = 1'b1;
    grcg_port(8'h7C, 8'h00);
    @(negedge clk);
    gv_store(2'd0, 15'h0700, 32'hAABB_CCDD, 4'hF);
    egc_gate = 1'b0;
    @(negedge clk);
    begin
      reg [31:0] b_plane, e_plane;
      gv_load(2'd0, 15'h0700, b_plane);
      gv_load(2'd3, 15'h0700, e_plane);
      if (b_plane !== 32'hAABB_CCDD || e_plane !== 32'h0000_0000)
        fail("EGC mode set / GRCG bit 7 clear: NP2kai stays PLAIN (plane B = AABBCCDD, plane E = 0)");
    end

    // NP2kai's EGC op is atomic (memegc_wr* completes inside the access handler): a mid-op register write belongs to the next op.
    begin : check_mid_op_register
      reg [7:0] b0, b1;

      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      for (integer pl = 0; pl < 4; pl = pl + 1) begin
        gv_store(pl[1:0], 15'h0900, 32'h0000_0000, 4'hF);
        gv_store(pl[1:0], 15'h0A00, 32'h0000_0000, 4'hF);
      end

      egc_gate = 1'b1;
      @(negedge clk);
      io_write_word(16'h04A0, 16'hFFF0);
      io_write_word(16'h04A2, 16'h00FF);
      io_write_word(16'h04A8, 16'h0F0F);
      io_write_word(16'h04A2, 16'h4000);
      io_write_word(16'h04A6, 16'h0001);
      io_write_word(16'h04A4, 16'h1000);
      grcg_port(8'h7C, 8'h80);

      gv_store(2'd0, 15'h0900, 32'hFFFF_FFFF, 4'hF);
      io_write_word(16'h04A6, 16'h0002);
      while (gv.u_egc.state != pc9821_egc_pkg::EGC_IDLE) @(posedge clk);
      repeat (4) @(posedge clk);
      egc_gate = 1'b0;
      @(negedge clk);
      gv_byte(2'd0, 15'h0900, b0);
      gv_byte(2'd1, 15'h0900, b1);
      if (b0 !== 8'h0F || b1 !== 8'h00) begin
        $display("FAIL mid-op 0x4A6 write changed the op in flight: plane0/plane1 at 0x0900 = %02x/%02x, want 0F/00", b0, b1);
        errors = errors + 1;
      end else
        $display("  mid-op register change: the op used the ACCEPT-time image (plane0=%02x, plane1=%02x)", b0, b1);

      egc_gate = 1'b1;
      grcg_port(8'h7C, 8'h80);
      gv_store(2'd0, 15'h0A00, 32'hFFFF_FFFF, 4'hF);
      while (gv.u_egc.state != pc9821_egc_pkg::EGC_IDLE) @(posedge clk);
      repeat (4) @(posedge clk);
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      gv_byte(2'd0, 15'h0A00, b0);
      gv_byte(2'd1, 15'h0A00, b1);
      if (b1 !== 8'h0F || b0 !== 8'h00) begin
        $display("FAIL the mid-op 0x4A6 write was LOST: the next op's plane0/plane1 = %02x/%02x, want 00/0F", b0, b1);
        errors = errors + 1;
      end else
        $display("  mid-op register change: the write reached the NEXT op (plane0=%02x, plane1=%02x)", b0, b1);
    end

    // ==== D. THE COLOUR-REGISTER WRITE GATE (EGCWRITE.CSV W00_FG_x / W01_BG_x) ====
    // Xe10: 0x4A6/0x4AA take a write only while 0x4A2 bits 13-14 name FG/BG; with PAT (00) they are dropped.
    begin : colour_gate
      integer gi, gp;
      reg [31:0] gd;
      reg [7:0]  gb;
      for (gi = 0; gi < EGCW_NV; gi = gi + 1) begin
        egc_gate = 1'b1;
        @(negedge clk);

        io_write_word(16'h04A2, 16'h0000);
        io_write_word(16'h04A8, 16'hFFFF);
        io_write_word(16'h04A0, 16'hFFF0);
        io_write_word(16'h04A4, 16'h1000);

        io_write_word(16'h04AC, 16'h0000);
        io_write_word(16'h04AE, 16'h000F);

        io_write_word(16'h04A2, {EGCW_SEL[gi], 8'h00});
        io_write_word(16'h04A6, {12'h000, EGCW_COL[gi]});
        io_write_word(16'h04AA, {12'h000, EGCW_COL[gi]});
        io_write_word(16'h04A2, 16'h0000);
        io_write_word(16'h04A6, {12'h000, EGCW_IGNORED[gi]});
        io_write_word(16'h04AA, {12'h000, EGCW_IGNORED[gi]});

        io_write_word(16'h04A2, {EGCW_SEL[gi], 8'h00});
        for (gp = 0; gp < 4; gp = gp + 1)
          gv_store(gp[1:0], 15'h0700, 32'h0000_0000, 4'hF);
        grcg_port(8'h7C, 8'h80);
        gv_store(2'd0, 15'h0700, 32'h0000_0000, 4'hF);
        repeat (16) @(posedge clk);
        grcg_port(8'h7C, 8'h00);
        for (gp = 0; gp < 4; gp = gp + 1) begin
          gv_load(gp[1:0], 15'h0700, gd);
          if (gd[15:0] !== EGCW_EXP[4*gi + gp]) begin
            $display("FAIL colour gate %0s plane %0d = %04x, want %04x (the ignored write took)",
                     EGCW_ID[gi], gp, gd[15:0], EGCW_EXP[4*gi + gp]);
            errors = errors + 1;
          end
        end
        egc_gate = 1'b0;
        grcg_port(8'h7C, 8'h00);
        @(negedge clk);
      end
      $display("NOTE egc_regs: section D colour-register write gate - %0d hardware rows", EGCW_NV);
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_EGC_REGS: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_EGC_REGS: FAIL (%0d errors)", errors);
  end


  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_EGC_REGS: TIMEOUT");
  end

endmodule
