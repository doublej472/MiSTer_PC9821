`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_EGC_REGS:
// The EGC's register file and its GRCG back-compat gate, checked against NP2kai: the eight registers 0x04A0-0x04AE (access, fgbg, ope, fg, mask, bg, sft, leng) are write-only with 0xFF read-back at all sixteen ports, gate clear at power-up and gate set over written values (docs/probes/PORTS.TXT reads FF at 04A0..04AF), hold egc_reset()'s power-up values, drop every write while the EGC enable is clear, hold the mask register while 0x04A2's bits 13-14 are set, and re-arm the shifter on a 0x04AE write only; then the GRCG-compat dispatch, where with the EGC gate clear the 0x7C/0x7E tile registers still own a plane-window store and with it set the EGC engine owns it instead, and where NP2kai's real gate (the EGC mode AND the GRCG CG-mode bit 7) keeps a store whose GRCG bit 7 is clear on the plain back-compat path - ASSERTED through the bench's own model of that AND (egc_disp_gate = egc_gate && grcg_cg, the same post-AND gate pc9821_system's gdc_egc_mem_gate forms). Section C is FAIL-FIRST: a configuration write (0x4A6 fg) issued while an EGC op is still in flight must NOT change that op - the op uses the register image it was ACCEPTED with, exactly as NP2kai's atomic op does - and must still take effect on the NEXT op (latched at the accept, not dropped); it fails on the pre-change pc9821_egc, where the produce read the registers live and the in-flight op took the new fg. Section E is a regression row from the machine: BG written while 0x04A2 bits 14:13 = 11 is taken, so a BG-fed store (ope 1000) after BG 6 under 01 and BG 3 under 11 writes BG 3 (docs/probes/KIT13-XE10-GVSTH.TXT:75 `G11B`). Section F is FAIL-FIRST, a replay of XE15D /SHRA2 (docs/probes/KIT15-XE10-SHRA2.TXT, c16=1 rows): mid-run, a 0x4AE word write re-arms the shifter, while 0x4AC with its own value, the bytes 0x4AD and 0x4AF re-arm nothing and 0x4AC with a new shift (0005) shifts the rest of the run by it with no re-arm (0x0F04 = 0A D7); NP2kai and the old core re-armed on all four ports. Section G is FAIL-FIRST, with every expected byte from NP2kai (io/egc.c, mem/memegc.c): a shift written to 0x4AC after 0x4AE and before the run's first store re-arms with it, so two rows of four word stores at ope 0CF0, leng 002F and dstbit 3 each start at dstbit 3, and 0x4AC 0000 written alone after a run that ended stores the next word unshifted; it fails where only 0x4AE re-arms, which starts the first row at the old shift. Section H is FAIL-FIRST, Brah - Choushinden's draw-back order with bytes from NP2kai: ope 29F0 (the shifter fed by reads), 0x4AC 0000, 0x4AE 002F, then 0x4AC 0080, three rows of four word reads each followed by a word store, the store pointer stepping 72 and the read pointer back 2 between rows; row r stores source bytes 6r..6r+5 one byte in, on every plane. Section I is FAIL-FIRST, with every expected byte from NP2kai: a word OUT 0x4AE of 013F after leng 002F arms a 0x140-dot run, so eight word stores at ope 0CF0 and dstbit 3 form one unbroken row; it fails where the arm fires on the 0x4AE lane before the 0x4AF lane lands, which arms leng 003F and breaks the row at 0x0F08; the Xe10 stores the same (docs/probes/LNX-XE10-EGC4AE.TXT row W), and sections G and H match docs/probes/LNX-XE10-SFTCPU.TXT and LNX-XE10-SHRA3.TXT row A8. Section J replays the Xe10's five Brah copy orders (docs/probes/LNX-XE10-SHRA3.TXT: the shift written before or after 0x4AE, srcbit and dstbit, and a 0x4AC 0000 with no 0x4AE after a run), every dumped byte of every plane. Section K is the Xe10's row B of docs/probes/LNX-XE10-EGC4AE.TXT: byte OUT 0x4AE then byte OUT 0x4AF arms at the 0x4AE byte with leng 003F and the 0x4AF byte re-arms nothing, so the row breaks at 0x0F08 where NP2kai re-arms.

module tb_pc9821_egc_regs;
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
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1)) io (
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
  wire gv_eg_owned;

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
      .line_data(), .line_sel(), .line_ready(),
      .dbg_eg_owned(gv_eg_owned));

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
      @(negedge clk);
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
      @(negedge clk);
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
      @(negedge clk);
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

    // The Xe10 re-arms on a 0x4AE write only, not on 0x4AC, 0x4AD or 0x4AF (section F); NP2kai re-arms on all
    // four (io/egc.c:91-113).
    egc_shift_pulses = 0;
    io_write_word(16'h04AC, 16'h0300);
    io_write_word(16'h04AE, 16'h027F);
    if (egc_sft !== 16'h0300 || egc_leng !== 16'h027F) begin
      $display("FAIL sft/leng latched %04x/%04x, want 0300/027F", egc_sft, egc_leng);
      errors = errors + 1;
    end
    if (egc_shift_pulses != 1) begin
      $display("FAIL shifter re-arm pulsed %0d, want 1 (the 0x4AE byte of two word writes)", egc_shift_pulses);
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
      while (gv_eg_owned) @(posedge clk);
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
      while (gv_eg_owned) @(posedge clk);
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

    // ==== E. BG WRITTEN UNDER SELECTOR 11 (GVST row G11B) ====
    // docs/probes/KIT13-XE10-GVSTH.TXT:75 `X GVST EGC G11B k=0 p0=00010203FFFF0607`: BG 6 under 01, BG 3 under 11,
    // then a BG-fed word store (ope 1000) at 0x0F04 sets planes 0 and 1 and clears plane 2. The run was in
    // 8-colour mode, so plane 3 is not measured (tools/hwprobe/xe10t/sec_gvst.inc, the X GVST EGC rows).
    begin : bg_selector_11
      integer gp;
      reg [31:0] gd;
      reg [31:0] want [0:2];
      want[0] = 32'h0706_FFFF;
      want[1] = 32'h4746_FFFF;
      want[2] = 32'h8786_0000;
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (gp = 0; gp < 4; gp = gp + 1)
        gv_store(gp[1:0], 15'h0F04, {gp[1:0], 6'h07, gp[1:0], 6'h06, gp[1:0], 6'h05, gp[1:0], 6'h04}, 4'hF);
      egc_gate = 1'b1;
      @(negedge clk);
      io_write_word(16'h04A0, 16'hFFF0);
      io_write_word(16'h04A2, 16'h0000);
      io_write_word(16'h04A8, 16'hFFFF);
      io_write_word(16'h04A2, 16'h20FF);
      io_write_word(16'h04AA, 16'h0006);
      io_write_word(16'h04A2, 16'h60FF);
      io_write_word(16'h04AA, 16'h0003);
      io_write_word(16'h04A2, 16'h20FF);
      io_write_word(16'h04A4, 16'h1000);
      io_write_word(16'h04AC, 16'h0000);
      io_write_word(16'h04AE, 16'h000F);
      grcg_port(8'h7C, 8'h80);
      gv_store(2'd0, 15'h0F04, 32'h0000_0000, 4'b0011);
      repeat (16) @(posedge clk);
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (gp = 0; gp < 3; gp = gp + 1) begin
        gv_load(gp[1:0], 15'h0F04, gd);
        if (gd !== want[gp]) begin
          $display("FAIL G11B plane %0d at 0x0F04 = %08x, want %08x (BG 3 written under selector 11)",
                   gp, gd, want[gp]);
          errors = errors + 1;
        end
      end
    end

    // ==== F. THE SHIFTER RE-ARM (XE15D /SHRA2) ====
    // tools/hwprobe/xe10t/sec_k15d.inc K5SHB/K4SH: ope 0CF0, 4AC 0004, 4AE 003F, 1234 5678 at 0x0F00/02, one
    // register write, 9ABC DEF0 at 0x0F04/06; each plane p prefilled p*0x40 + i at 0x0F00+i. The c16=1 rows
    // (docs/probes/KIT15-XE10-SHRA2.TXT:45 `cfg=NONE c16=1 p0=00014127856BC9AF` to :57), bytes 0x0F02-0x0F07
    // of every plane: a 0x4AE word write re-arms
    // (04 05 kept, the first unit stores nothing), a 0x4AC write of a new shift changes the shift without a
    // re-arm (0A D7), and 0x4AC with its own value, 0x4AD and 0x4AF change nothing.
    begin : shra2
      integer r, gp, gb;
      reg [31:0] d0, d1;
      reg [7:0]  got, exp;
      reg [8*8-1:0] rid [0:6];
      reg [47:0] want [0:6];
      rid[0] = "NONE";  want[0] = 48'h4127_856B_C9AF;
      rid[1] = "W4AC";  want[1] = 48'h4127_856B_C9AF;
      rid[2] = "W4AC5"; want[2] = 48'h4127_0AD7_935E;
      rid[3] = "W4AE";  want[3] = 48'h4127_0405_C9AF;
      rid[4] = "W4AEN"; want[4] = 48'h4127_0405_C9AF;
      rid[5] = "W4AD";  want[5] = 48'h4127_856B_C9AF;
      rid[6] = "W4AF";  want[6] = 48'h4127_856B_C9AF;
      for (r = 0; r < 7; r = r + 1) begin
        egc_gate = 1'b0;
        grcg_port(8'h7C, 8'h00);
        @(negedge clk);
        for (gp = 0; gp < 4; gp = gp + 1) begin
          gv_store(gp[1:0], 15'h0F00, {gp[1:0], 6'h03, gp[1:0], 6'h02, gp[1:0], 6'h01, gp[1:0], 6'h00}, 4'hF);
          gv_store(gp[1:0], 15'h0F04, {gp[1:0], 6'h07, gp[1:0], 6'h06, gp[1:0], 6'h05, gp[1:0], 6'h04}, 4'hF);
        end
        egc_gate = 1'b1;
        @(negedge clk);
        io_write_word(16'h04A0, 16'hFFF0);
        io_write_word(16'h04A2, 16'h00FF);
        io_write_word(16'h04A8, 16'hFFFF);
        io_write_word(16'h04A4, 16'h0CF0);
        io_write_word(16'h04AC, 16'h0004);
        io_write_word(16'h04AE, 16'h003F);
        grcg_port(8'h7C, 8'h80);
        gv_store(2'd0, 15'h0F00, 32'h0000_1234, 4'b0011);
        gv_store(2'd0, 15'h0F00, 32'h5678_0000, 4'b1100);
        case (r)
          1: io_write_word(16'h04AC, 16'h0004);
          2: io_write_word(16'h04AC, 16'h0005);
          3: io_write_word(16'h04AE, 16'h003F);
          4: io_write_word(16'h04AE, 16'h002F);
          5: io_write_byte(16'h04AD, 8'h00);
          6: io_write_byte(16'h04AF, 8'h00);
          default: ;
        endcase
        gv_store(2'd0, 15'h0F04, 32'h0000_9ABC, 4'b0011);
        gv_store(2'd0, 15'h0F04, 32'hDEF0_0000, 4'b1100);
        repeat (16) @(posedge clk);
        egc_gate = 1'b0;
        grcg_port(8'h7C, 8'h00);
        @(negedge clk);
        for (gp = 0; gp < 4; gp = gp + 1) begin
          gv_load(gp[1:0], 15'h0F00, d0);
          gv_load(gp[1:0], 15'h0F04, d1);
          for (gb = 2; gb < 8; gb = gb + 1) begin
            got = (gb < 4) ? d0[8*gb +: 8] : d1[8*(gb-4) +: 8];
            // a byte the run left reads the prefill, which carries the plane in bits 7:6
            exp = want[r][8*(7-gb) +: 8] | (((r == 3 || r == 4) && (gb == 4 || gb == 5)) ? {gp[1:0], 6'h00} : 8'h00);
            if (got !== exp) begin
              $display("FAIL SHRA2 %0s plane %0d 0x0F0%0d = %02x, Xe10 %02x", rid[r], gp, gb, got, exp);
              errors = errors + 1;
            end
          end
        end
      end
    end

    // ==== G. A SHIFT WRITTEN BEFORE THE RUN STARTS ====
    // ope 0CF0, leng 002F, 0x4AE then 0x4AC (0030: dstbit 3, ascending) with no store between, then two rows of
    // four word stores (0x0F00, 0x0F10), then 0x4AC 0000 alone and one word at 0x0F1A. NP2kai re-arms on both
    // ports and at the end of each run (io/egc.c:92 `egc.sft |= value;`, :93 `egcshift();`; mem/memegc.c:469
    // `egcshift();`), so each row starts at dstbit 3 and the last word lands unshifted; SHRA2 writes 0x4AC only
    // mid-run (tools/hwprobe/xe10t/sec_k15d.inc K5SHB). Every byte below is NP2kai's, every plane alike, and the
    // Xe10 stores the same 32 bytes on every plane (docs/probes/LNX-XE10-SFTCPU.TXT).
    begin : sftfirst
      integer gp, gb;
      reg [31:0] d;
      reg [8*32-1:0] want;
      reg [7:0] got, exp;
      want = {8'h42, 8'h46, 8'h8A, 8'hCF, 8'h13, 8'h57, 8'h9A, 8'hA5, 8'h5A, 8'hA5, 8'h5A, 8'hA5, 8'h5A, 8'hA5,
              8'h5A, 8'hA5, 8'h42, 8'h24, 8'h46, 8'h68, 8'h8A, 8'hAC, 8'hDA, 8'hA5, 8'h5A, 8'hA5, 8'hE1, 8'hC3,
              8'h5A, 8'hA5, 8'h5A, 8'hA5};
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (gp = 0; gp < 4; gp = gp + 1)
        for (gb = 0; gb < 32; gb = gb + 4)
          gv_store(gp[1:0], 15'h0F00 + gb[14:0], 32'hA55A_A55A, 4'hF);
      egc_gate = 1'b1;
      @(negedge clk);
      io_write_word(16'h04A0, 16'hFFF0);
      io_write_word(16'h04A2, 16'h00FF);
      io_write_word(16'h04A8, 16'hFFFF);
      io_write_word(16'h04A4, 16'h0CF0);
      io_write_word(16'h04AC, 16'h0000);
      io_write_word(16'h04AE, 16'h002F);
      io_write_word(16'h04AE, 16'h002F);
      io_write_word(16'h04AC, 16'h0030);
      grcg_port(8'h7C, 8'h80);
      gv_store(2'd0, 15'h0F00, 32'h0000_3412, 4'b0011);
      gv_store(2'd0, 15'h0F00, 32'h7856_0000, 4'b1100);
      gv_store(2'd0, 15'h0F04, 32'h0000_BC9A, 4'b0011);
      gv_store(2'd0, 15'h0F04, 32'hF0DE_0000, 4'b1100);
      gv_store(2'd0, 15'h0F10, 32'h0000_2211, 4'b0011);
      gv_store(2'd0, 15'h0F10, 32'h4433_0000, 4'b1100);
      gv_store(2'd0, 15'h0F14, 32'h0000_6655, 4'b0011);
      gv_store(2'd0, 15'h0F14, 32'h8877_0000, 4'b1100);
      io_write_word(16'h04AC, 16'h0000);
      gv_store(2'd0, 15'h0F18, 32'hC3E1_0000, 4'b1100);
      repeat (16) @(posedge clk);
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (gp = 0; gp < 4; gp = gp + 1)
        for (gb = 0; gb < 32; gb = gb + 4) begin
          gv_load(gp[1:0], 15'h0F00 + gb[14:0], d);
          for (integer k = 0; k < 4; k = k + 1) begin
            got = d[8*k +: 8];
            exp = want[8*(31-gb-k) +: 8];
            if (got !== exp) begin
              $display("FAIL SFTFIRST plane %0d 0x%04x = %02x, NP2kai %02x", gp, 16'h0F00 + gb + k, got, exp);
              errors = errors + 1;
            end
          end
        end
    end

    // ==== H. A VRAM-TO-VRAM COPY WITH ITS SHIFT WRITTEN AFTER 0x4AE ====
    // ope 29F0 (shifter fed by reads), 0x4AC 0000, 0x4AE 002F, then 0x4AC 0080 (dstbit 8); three rows of four
    // word reads from 0x0E00 each followed by a word store from 0x1002, the store pointer stepping 72 and the read
    // pointer back 2 between rows. NP2kai re-arms on the 0x4AC write (io/egc.c:92-93), so the first produce of each
    // row stores nothing (mem/memegc.c:113 `if (egc.dstbit >= 8) {`) and row r stores source bytes 6r..6r+5 at
    // 0x1003+80r; every other byte keeps its prefill (A5 5A A5 5A). The Xe10 does the same (section J, row A8).
    begin : copyfirst
      integer p, r, k, si, di;
      reg [31:0] d;
      reg [7:0]  got, exp;
      reg [5:0]  sb;
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (p = 0; p < 4; p = p + 1) begin
        for (k = 0; k < 20; k = k + 4) begin
          for (integer b = 0; b < 4; b = b + 1) begin
            sb = 6'((k + b) / 6 * 8 + (k + b) % 6);
            d[8*b +: 8] = {p[1:0], sb};
          end
          gv_store(p[1:0], 15'h0E00 + k[14:0], d, 4'hF);
        end
        for (r = 0; r < 3; r = r + 1)
          for (k = 0; k < 12; k = k + 4)
            gv_store(p[1:0], 15'h1000 + r[14:0] * 15'd80 + k[14:0], 32'h5AA5_5AA5, 4'hF);
      end
      egc_gate = 1'b1;
      @(negedge clk);
      io_write_word(16'h04A0, 16'hFFF0);
      io_write_word(16'h04A2, 16'h00FF);
      io_write_word(16'h04A8, 16'hFFFF);
      io_write_word(16'h04A4, 16'h29F0);
      io_write_word(16'h04AC, 16'h0000);
      io_write_word(16'h04AE, 16'h002F);
      io_write_word(16'h04AC, 16'h0080);
      grcg_port(8'h7C, 8'h80);
      si = 'h0E00; di = 'h1002;
      for (r = 0; r < 3; r = r + 1) begin
        for (k = 0; k < 4; k = k + 1) begin
          @(negedge clk);
          win_plane = 2'd0; win_offset = si[14:0] & 15'h7FFC; gv_be = si[1] ? 4'b1100 : 4'b0011;
          gv_write = 0; gv_valid = 1;
          while (!gv_ready) @(negedge clk);
          @(negedge clk); gv_valid = 0;
          repeat (8) @(posedge clk);
          gv_store(2'd0, di[14:0] & 15'h7FFC, 32'h0, di[1] ? 4'b1100 : 4'b0011);
          si = si + 2; di = di + 2;
        end
        di = di + 72; si = si - 2;
      end
      repeat (16) @(posedge clk);
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (p = 0; p < 4; p = p + 1)
        for (r = 0; r < 3; r = r + 1)
          for (k = 0; k < 12; k = k + 4) begin
            gv_load(p[1:0], 15'h1000 + r[14:0] * 15'd80 + k[14:0], d);
            for (integer b = 0; b < 4; b = b + 1) begin
              got = d[8*b +: 8];
              sb = 6'(r * 8 + k + b - 3);
              if (k + b >= 3 && k + b <= 8) exp = {p[1:0], sb};
              else                          exp = (b[0] ? 8'h5A : 8'hA5);
              if (got !== exp) begin
                $display("FAIL COPYFIRST plane %0d row %0d byte %0d = %02x, NP2kai %02x", p, r, k + b, got, exp);
                errors = errors + 1;
              end
            end
          end
    end

    // ==== I. A WORD WRITE TO 0x4AE SETS ALL SIXTEEN LENGTH BITS BEFORE IT ARMS ====
    // ope 0CF0, 0x4AC 0000, 0x4AE 002F, 0x4AC 0030 (dstbit 3), then one word OUT 0x4AE of 013F and eight word
    // stores from 0x0F00. NP2kai takes a word write to 0x4AE whole (io/iocore.c:721 `if ((port & 0xfff1) ==
    // 0x04a0) {`, io/egc.c:184 `egc.leng = value;`, :185 `egcshift();`), so the run is 0x140 dots long and the
    // eight words store one unbroken row from dstbit 3; a run armed with the old high byte (leng 003F) ends after
    // 64 dots and re-arms, which breaks the row at 0x0F08. Every byte below is NP2kai's, every plane alike, and the
    // Xe10's (docs/probes/LNX-XE10-EGC4AE.TXT row W).
    begin : lengword
      integer gp, gb;
      reg [31:0] d;
      reg [8*20-1:0] want;
      reg [7:0] got, exp;
      want = {8'h42, 8'h46, 8'h8A, 8'hCF, 8'h13, 8'h57, 8'h9B, 8'hDE, 8'h02, 8'h24, 8'h46, 8'h68, 8'h8A, 8'hAC,
              8'hCE, 8'hF1, 8'h5A, 8'hA5, 8'h5A, 8'hA5};
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (gp = 0; gp < 4; gp = gp + 1)
        for (gb = 0; gb < 20; gb = gb + 4)
          gv_store(gp[1:0], 15'h0F00 + gb[14:0], 32'hA55A_A55A, 4'hF);
      egc_gate = 1'b1;
      @(negedge clk);
      io_write_word(16'h04A0, 16'hFFF0);
      io_write_word(16'h04A2, 16'h00FF);
      io_write_word(16'h04A8, 16'hFFFF);
      io_write_word(16'h04A4, 16'h0CF0);
      io_write_word(16'h04AC, 16'h0000);
      io_write_word(16'h04AE, 16'h002F);
      io_write_word(16'h04AC, 16'h0030);
      io_write_word(16'h04AE, 16'h013F);
      grcg_port(8'h7C, 8'h80);
      gv_store(2'd0, 15'h0F00, 32'h0000_3412, 4'b0011);
      gv_store(2'd0, 15'h0F00, 32'h7856_0000, 4'b1100);
      gv_store(2'd0, 15'h0F04, 32'h0000_BC9A, 4'b0011);
      gv_store(2'd0, 15'h0F04, 32'hF0DE_0000, 4'b1100);
      gv_store(2'd0, 15'h0F08, 32'h0000_2211, 4'b0011);
      gv_store(2'd0, 15'h0F08, 32'h4433_0000, 4'b1100);
      gv_store(2'd0, 15'h0F0C, 32'h0000_6655, 4'b0011);
      gv_store(2'd0, 15'h0F0C, 32'h8877_0000, 4'b1100);
      repeat (16) @(posedge clk);
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (gp = 0; gp < 4; gp = gp + 1)
        for (gb = 0; gb < 20; gb = gb + 4) begin
          gv_load(gp[1:0], 15'h0F00 + gb[14:0], d);
          for (integer k = 0; k < 4; k = k + 1) begin
            got = d[8*k +: 8];
            exp = want[8*(19-gb-k) +: 8];
            if (got !== exp) begin
              $display("FAIL LENGWORD plane %0d 0x%04x = %02x, NP2kai %02x", gp, 16'h0F00 + gb + k, got, exp);
              errors = errors + 1;
            end
          end
        end
    end

    // ==== J. THE BRAH COPY ORDERS ON THE XE10 ====
    // docs/probes/LNX-XE10-SHRA3.TXT (tools/xe10/rows/shra3.py; Brah - Choushinden, todo/video/egc-shifter-np2kai.md):
    // ope 29F0, three rows of four MOVSW from 0x0E00 to 0x1002, DI += 0x48 and SI -= 2 between rows, with the shift
    // written before 0x4AE (C8, E8) or after it (A8 0080, A5 0050, AS8 0008); E8 then stores AAAA three times under
    // 2CAC after 0x4AC 0000 with no 0x4AE. want[] is every dumped row of every plane, as the Xe10 printed it.
    begin : shra3
      reg [95:0] want [0:59];
      reg [63:0] want_e8;
      integer row, p, r, k, si, di, i;
      reg [31:0] d;
      reg [7:0]  b;
      reg [95:0] line;
      want[0] = 96'hA55AA50001020304055AA55A;
      want[1] = 96'hA55AA508090A0B0C0D5AA55A;
      want[2] = 96'hA55AA51011121314155AA55A;
      want[3] = 96'hA55AA54041424344455AA55A;
      want[4] = 96'hA55AA548494A4B4C4D5AA55A;
      want[5] = 96'hA55AA55051525354555AA55A;
      want[6] = 96'hA55AA58081828384855AA55A;
      want[7] = 96'hA55AA588898A8B8C8D5AA55A;
      want[8] = 96'hA55AA59091929394955AA55A;
      want[9] = 96'hA55AA5C0C1C2C3C4C55AA55A;
      want[10] = 96'hA55AA5C8C9CACBCCCD5AA55A;
      want[11] = 96'hA55AA5D0D1D2D3D4D55AA55A;
      want[12] = 96'hA55AA50001020304055AA55A;
      want[13] = 96'hA55AA508090A0B0C0D5AA55A;
      want[14] = 96'hA55AA51011121314155AA55A;
      want[15] = 96'hA55AA54041424344455AA55A;
      want[16] = 96'hA55AA548494A4B4C4D5AA55A;
      want[17] = 96'hA55AA55051525354555AA55A;
      want[18] = 96'hA55AA58081828384855AA55A;
      want[19] = 96'hA55AA588898A8B8C8D5AA55A;
      want[20] = 96'hA55AA59091929394955AA55A;
      want[21] = 96'hA55AA5C0C1C2C3C4C55AA55A;
      want[22] = 96'hA55AA5C8C9CACBCCCD5AA55A;
      want[23] = 96'hA55AA5D0D1D2D3D4D55AA55A;
      want[24] = 96'hA55AA000081018202D5AA55A;
      want[25] = 96'hA55AA040485058606D5AA55A;
      want[26] = 96'hA55AA080889098A0AD5AA55A;
      want[27] = 96'hA55AA2020A121A222D5AA55A;
      want[28] = 96'hA55AA2424A525A626D5AA55A;
      want[29] = 96'hA55AA2828A929AA2AD5AA55A;
      want[30] = 96'hA55AA4040C141C242D5AA55A;
      want[31] = 96'hA55AA4444C545C646D5AA55A;
      want[32] = 96'hA55AA4848C949CA4AD5AA55A;
      want[33] = 96'hA55AA6060E161E262D5AA55A;
      want[34] = 96'hA55AA6464E565E666D5AA55A;
      want[35] = 96'hA55AA6868E969EA6AD5AA55A;
      want[36] = 96'hA55AA55A010203040508A55A;
      want[37] = 96'hA55AA55A090A0B0C0D10A55A;
      want[38] = 96'hA55AA55A111213141518A55A;
      want[39] = 96'hA55AA55A414243444548A55A;
      want[40] = 96'hA55AA55A494A4B4C4D50A55A;
      want[41] = 96'hA55AA55A515253545558A55A;
      want[42] = 96'hA55AA55A818283848588A55A;
      want[43] = 96'hA55AA55A898A8B8C8D90A55A;
      want[44] = 96'hA55AA55A919293949598A55A;
      want[45] = 96'hA55AA55AC1C2C3C4C5C8A55A;
      want[46] = 96'hA55AA55AC9CACBCCCDD0A55A;
      want[47] = 96'hA55AA55AD1D2D3D4D5D8A55A;
      want[48] = 96'hA55AA50001020304055AA55A;
      want[49] = 96'hA55AA508090A0B0C0D5AA55A;
      want[50] = 96'hA55AA51011121314155AA55A;
      want[51] = 96'hA55AA54041424344455AA55A;
      want[52] = 96'hA55AA548494A4B4C4D5AA55A;
      want[53] = 96'hA55AA55051525354555AA55A;
      want[54] = 96'hA55AA58081828384855AA55A;
      want[55] = 96'hA55AA588898A8B8C8D5AA55A;
      want[56] = 96'hA55AA59091929394955AA55A;
      want[57] = 96'hA55AA5C0C1C2C3C4C55AA55A;
      want[58] = 96'hA55AA5C8C9CACBCCCD5AA55A;
      want[59] = 96'hA55AA5D0D1D2D3D4D55AA55A;
      want_e8 = 64'hAFFAAFFAAFFAA55A;
      for (row = 0; row < 5; row = row + 1) begin
        egc_gate = 1'b0;
        grcg_port(8'h7C, 8'h00);
        @(negedge clk);
        for (p = 0; p < 4; p = p + 1) begin
          for (k = 0; k < 32; k = k + 4) begin
            for (i = 0; i < 4; i = i + 1)
              d[8*i +: 8] = (k + i < 30) ? 8'(p * 64 + (k + i) / 6 * 8 + (k + i) % 6) : 8'h00;
            gv_store(p[1:0], 15'h0E00 + k[14:0], d, 4'hF);
          end
          for (r = 0; r < 3; r = r + 1)
            for (k = 0; k < 12; k = k + 4)
              gv_store(p[1:0], 15'h1000 + r[14:0] * 15'd80 + k[14:0], 32'h5AA5_5AA5, 4'hF);
          gv_store(p[1:0], 15'h1100, 32'h5AA5_5AA5, 4'hF);
          gv_store(p[1:0], 15'h1104, 32'h5AA5_5AA5, 4'hF);
        end
        egc_gate = 1'b1;
        @(negedge clk);
        io_write_word(16'h04A0, 16'hFFF0);
        io_write_word(16'h04A2, 16'h00FF);
        io_write_word(16'h04A8, 16'hFFFF);
        io_write_word(16'h04A4, 16'h29F0);
        case (row)
          0, 4: begin io_write_word(16'h04AC, 16'h0080); io_write_word(16'h04AE, 16'h002F); end
          1: begin io_write_word(16'h04AC, 16'h0000); io_write_word(16'h04AE, 16'h002F); io_write_word(16'h04AC, 16'h0080); end
          2: begin io_write_word(16'h04AC, 16'h0000); io_write_word(16'h04AE, 16'h002F); io_write_word(16'h04AC, 16'h0050); end
          default: begin io_write_word(16'h04AC, 16'h0000); io_write_word(16'h04AE, 16'h002F); io_write_word(16'h04AC, 16'h0008); end
        endcase
        grcg_port(8'h7C, 8'h80);
        si = 'h0E00; di = 'h1002;
        for (r = 0; r < 3; r = r + 1) begin
          for (k = 0; k < 4; k = k + 1) begin
            @(negedge clk);
            win_plane = 2'd0; win_offset = si[14:0] & 15'h7FFC; gv_be = si[1] ? 4'b1100 : 4'b0011;
            gv_write = 0; gv_valid = 1;
            while (!gv_ready) @(negedge clk);
            @(negedge clk); gv_valid = 0;
            repeat (8) @(posedge clk);
            gv_store(2'd0, di[14:0] & 15'h7FFC, 32'h0, di[1] ? 4'b1100 : 4'b0011);
            si = si + 2; di = di + 2;
          end
          di = di + 72; si = si - 2;
        end
        if (row == 4) begin
          io_write_word(16'h04A2, 16'h40FF);
          io_write_word(16'h04A4, 16'h2CAC);
          io_write_word(16'h04A6, 16'h000F);
          io_write_word(16'h04AC, 16'h0000);
          gv_store(2'd0, 15'h1100, 32'h0000_AAAA, 4'b0011);
          gv_store(2'd0, 15'h1100, 32'hAAAA_0000, 4'b1100);
          gv_store(2'd0, 15'h1104, 32'h0000_AAAA, 4'b0011);
        end
        repeat (16) @(posedge clk);
        egc_gate = 1'b0;
        grcg_port(8'h7C, 8'h00);
        @(negedge clk);
        for (p = 0; p < 4; p = p + 1)
          for (r = 0; r < 4; r = r + 1) begin
            line = 96'd0;
            for (k = 0; k < 12; k = k + 1) begin
              gv_byte(p[1:0], (r == 3 ? 15'h1100 : 15'h1000 + r[14:0] * 15'd80) + k[14:0], b);
              line[8*(11-k) +: 8] = b;
            end
            if (r < 3 && line !== want[row * 12 + p * 3 + r]) begin
              $display("FAIL SHRA3 row %0d plane %0d dest row %0d = %024x, Xe10 %024x", row, p, r, line,
                       want[row * 12 + p * 3 + r]);
              errors = errors + 1;
            end
            if (r == 3 && row == 4 && line[95:32] !== want_e8) begin
              $display("FAIL SHRA3 E8 plane %0d 0x1100 = %016x, Xe10 %016x", p, line[95:32], want_e8);
              errors = errors + 1;
            end
          end
      end
    end

    // ==== K. TWO BYTE OUTS TO THE LENGTH ====
    // docs/probes/LNX-XE10-EGC4AE.TXT row B (tools/xe10/rows/egc4ae.py): section I's run with the length's high byte
    // set by byte OUT 0x4AE 3F then byte OUT 0x4AF 01. The Xe10 arms at the 0x4AE byte, with leng 003F, and the 0x4AF
    // byte re-arms nothing, so the row breaks at 0x0F08 (1A A5). NP2kai re-arms on 0x4AF (io/egc.c:109-112
    // `egc.leng |= value << 8;` `egcshift();`) and stores row W's unbroken bytes.
    begin : lengbyte
      integer gp, gb;
      reg [31:0] d;
      reg [159:0] line;
      reg [159:0] want;
      want = 160'h42468ACF13579BDE1AA546688AACCEF15AA55AA5;
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (gp = 0; gp < 4; gp = gp + 1)
        for (gb = 0; gb < 20; gb = gb + 4)
          gv_store(gp[1:0], 15'h0F00 + gb[14:0], 32'hA55A_A55A, 4'hF);
      egc_gate = 1'b1;
      @(negedge clk);
      io_write_word(16'h04A0, 16'hFFF0);
      io_write_word(16'h04A2, 16'h00FF);
      io_write_word(16'h04A8, 16'hFFFF);
      io_write_word(16'h04A4, 16'h0CF0);
      io_write_word(16'h04AC, 16'h0000);
      io_write_word(16'h04AE, 16'h002F);
      io_write_word(16'h04AC, 16'h0030);
      io_write_byte(16'h04AE, 8'h3F);
      io_write_byte(16'h04AF, 8'h01);
      grcg_port(8'h7C, 8'h80);
      gv_store(2'd0, 15'h0F00, 32'h0000_3412, 4'b0011);
      gv_store(2'd0, 15'h0F00, 32'h7856_0000, 4'b1100);
      gv_store(2'd0, 15'h0F04, 32'h0000_BC9A, 4'b0011);
      gv_store(2'd0, 15'h0F04, 32'hF0DE_0000, 4'b1100);
      gv_store(2'd0, 15'h0F08, 32'h0000_2211, 4'b0011);
      gv_store(2'd0, 15'h0F08, 32'h4433_0000, 4'b1100);
      gv_store(2'd0, 15'h0F0C, 32'h0000_6655, 4'b0011);
      gv_store(2'd0, 15'h0F0C, 32'h8877_0000, 4'b1100);
      repeat (16) @(posedge clk);
      egc_gate = 1'b0;
      grcg_port(8'h7C, 8'h00);
      @(negedge clk);
      for (gp = 0; gp < 4; gp = gp + 1) begin
        for (gb = 0; gb < 20; gb = gb + 4) begin
          gv_load(gp[1:0], 15'h0F00 + gb[14:0], d);
          line[8*(19-gb) +: 8] = d[7:0]; line[8*(18-gb) +: 8] = d[15:8];
          line[8*(17-gb) +: 8] = d[23:16]; line[8*(16-gb) +: 8] = d[31:24];
        end
        if (line !== want) begin
          $display("FAIL LENGB plane %0d 0x0F00-0x0F13 = %040x, Xe10 %040x", gp, line, want);
          errors = errors + 1;
        end
      end
    end

    // ==== L. MID-WORD egc_gate DROP BETWEEN 0x4AE AND 0x4AF (FAIL-FIRST) ====
    // NP2kai io/egc.c gates every port write on egc_gate; Xe10 arms on 0x4AE only.
    // Dropping egc_gate between the 0x4AE and 0x4AF lanes of a 16-bit write must:
    //  1) commit the 0x4AE low byte and fire exactly one arm pulse (no R7 $fatal on access_done),
    //  2) ignore the gated 0x4AF high byte, and
    //  3) NOT leak a stale arm_wait_q to a subsequent standalone 0x4AF byte write.
    begin : mid_word_gate_drop
      integer wait_g;
      egc_gate = 1'b1;
      @(negedge clk);
      io_write_word(16'h04AE, 16'h1122);
      if (egc_leng !== 16'h1122) begin
        $display("FAIL section L setup: egc_leng=%04x want 1122", egc_leng);
        errors = errors + 1;
      end
      egc_shift_pulses = 0;

      // Start 16-bit write to 0x04AE with 0xAA55; drop egc_gate as soon as low byte 0x55 commits.
      @(negedge clk);
      cpu_addr  = 32'h0000_04AC;
      cpu_be    = 4'b1100;
      cpu_din   = 32'hAA55_0000;
      cpu_write = 1'b1;
      cpu_valid = 1'b1;
      wait_g = 0;
      while ((egc_leng[7:0] !== 8'h55) && !cpu_ready && wait_g < 200) begin
        @(negedge clk);
        wait_g = wait_g + 1;
      end
      if (egc_leng[7:0] !== 8'h55) begin
        $display("FAIL section L: 0x4AE low lane did not commit before cpu_ready (leng=%04x)", egc_leng);
        errors = errors + 1;
      end
      egc_gate = 1'b0; // drop gate BEFORE the 0x4AF lane commits!
      while (!cpu_ready) @(negedge clk);
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'b0000;
      repeat (2) @(posedge clk);

      if (egc_leng !== 16'h1155) begin
        $display("FAIL section L: gated 0x4AF lane modified high byte: leng=%04x want 1155", egc_leng);
        errors = errors + 1;
      end
      if (egc_shift_pulses != 1) begin
        $display("FAIL section L: expected 1 shift_we pulse for committed 0x4AE, got %0d", egc_shift_pulses);
        errors = errors + 1;
      end

      // Subsequent standalone byte write to 0x4AF with egc_gate=1 must NOT spuriously re-arm!
      egc_gate = 1'b1;
      @(negedge clk);
      io_write_byte(16'h04AF, 8'h77);
      if (egc_leng !== 16'h7755) begin
        $display("FAIL section L: standalone 0x4AF byte write failed: leng=%04x want 7755", egc_leng);
        errors = errors + 1;
      end
      if (egc_shift_pulses != 1) begin
        $display("FAIL section L: stale arm_wait_q leaked to standalone 0x4AF (pulses=%0d, want 1)",
                 egc_shift_pulses);
        errors = errors + 1;
      end

      // Reset while arm_wait_q is pending between 0x4AE and 0x4AF must clear arm_wait_q cleanly.
      egc_shift_pulses = 0;
      @(negedge clk);
      cpu_addr  = 32'h0000_04AC;
      cpu_be    = 4'b1100;
      cpu_din   = 32'hBB99_0000;
      cpu_write = 1'b1;
      cpu_valid = 1'b1;
      wait_g = 0;
      while ((egc_leng[7:0] !== 8'h99) && !cpu_ready && wait_g < 200) begin
        @(negedge clk);
        wait_g = wait_g + 1;
      end
      reset = 1'b1;
      @(posedge clk);
      @(negedge clk);
      cpu_valid = 1'b0; cpu_write = 1'b0; cpu_be = 4'b0000;
      repeat (2) @(posedge clk);
      @(negedge clk);
      reset = 1'b0;
      repeat (2) @(posedge clk);
      egc_shift_pulses = 0;
      io_write_byte(16'h04AF, 8'h88);
      if (egc_shift_pulses != 0) begin
        $display("FAIL section L: reset did not clear arm_wait_q (pulses=%0d, want 0)", egc_shift_pulses);
        errors = errors + 1;
      end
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
