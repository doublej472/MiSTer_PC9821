`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The Linux probe-row interpreter (the steps of tools/xe10/xe10run.py, compiled by tools/xe10/xe10core.py) driving the graphics GDC, the GRCG, the EGC register file (through pc9821_iobus), the EGC and plane windows of the real GVRAM, the uPD4990A, the YM2608, the CG (with ANK 8x16/8x8 font load and 0xA4000 window) and pc9821_crtc_regs reproduces the reference Xe10's own Linux captures byte for byte: every dumped byte, CSRR byte, peekw load, drain byte and deterministic non-volatile I/O read of docs/probes/LNX-XE10-GDCPITCH.TXT, GDCWCMD, GDCGRCG, EGC4AE, SFTCPU, SHRA2R, SHRA3, YM18AE, CONF5_GDCADDR, CRTCEXT, P37SAFE, P6AQ20 and P6AEXT, plus chosen packless cases of CAL40 (S1_*/BASE over port 0x33), P9A0EXT (0x00..0x1F, 0x30..0xFF, P9A8_ITF_SEQ), BIOS_IO_SUSPECTS (0x6C/6E/A7/149/411/413/9A2/9AE), CGMODES (REG_MASK), CONF_GDCWDAT, CONF_GDCWG, CONF_GDCRDAT, CONF_GDCRDX and CONF5_GDPIT (tests/pc9821/xe10_lnx_core_vectors.svh, generated from the captures by tools/xe10/xe10core.py --selftest). Each 0xA0/0xA2 access takes 639 ns, as pc9821_iobus holds it, so RDAT's queue is drained at the system's own rate. FAIL-FIRST: before the core had RDAT, the Xe10's byte WDAT, and the real-Xe10 0x6A/0x09A0/0x09A2 fixes, hundreds of checks failed. With +prog=FILE it runs any row file's compiled steps instead and prints what the core gives in the runner's capture form, so a run on the Xe10 compares with the core case by case (tools/xe10/xe10conf.py --diff). Outside the VRAM windows it serves the CG 0xA4000..0xA4FFF window directly through u_cg and all other system memory through pc9821_memory_map over RAM and the firmware pack (+pack=FILE, which loads ANK 8x16/8x8 via font_ld_* and serves JIS 8-dword bursts). Volatile status/timestamp reads, poll counts, save snapshots and the word a movsw loads are run, not checked (under ope 29F0 the core's compare read differs from the Xe10's, todo/video/egc-compare-read-shifted.md).

module tb_pc9821_xe10_lnx_core;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;
  wire rst_n_sys = !reset;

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
  wire device_rd_wait;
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
  wire cal_cdat;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire cfg_seed_en = 1'b0;
  wire       sdip_seed_pulse;
  reg triple_fault_reset = 1'b0;
  wire [1:0] ems_state;
  // NP2kai dispatches the EGC only with VOPBIT_EGC && VOPBIT_GRCG; gvram sees the post-AND gate.
  wire egc_gate;
  wire grcg_expand;
  wire egc_disp_gate = egc_gate && grcg_expand;
  wire [15:0] egc_access, egc_fgbg, egc_ope, egc_fg, egc_mask, egc_bg,
              egc_sft, egc_leng;
  wire egc_shift_we;
  integer egc_shift_pulses = 0;

  wire device_rd_hold;
  wire device_wr_wait;

  wire [10:0] gdc_ff2_base;
  wire [4:0]  gdc_ff2_ext;
  wire [15:0] gdc_ff2_state = {gdc_ff2_ext, gdc_ff2_base};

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
  pc9821_iobus_harness #(.SYS_CLOCK_HZ(50_000_000), .SDIP_WRITES_ENABLED(1), .FF2_W(16)) io (
      .ide_unit0_present(1'b0), .ide_unit2_present(1'b1),.*);

  // ==== DEVICES BEHIND THE BUS ====
  // The uPD4990A, the YM2608, the CG and pc9821_crtc_regs as pc9821_system wires them; every other device port reads C3.
  wire [7:0] cal_mode_dout, cal_tick_dout, opna_io_dout, cg_io_dout, crtc_io_dout;
  wire       cal_irq, opna_rd_wait, opna_rd_hold, opna_wr_wait, opna_irq, cg_rd_hold;
  wire       crtc_font8, crtc_v_font8, crtc_display_page, access_page, crtc_pegc_256;
  wire [7:0] cal_io_dout = (device_io_addr == 16'h0022) ? cal_mode_dout :
                           (device_io_addr == 16'h0128) ? cal_tick_dout : 8'hFF;
  wire       cg_port = gdc_cs && ((device_io_addr[7:0] == 8'hA1) || (device_io_addr[7:0] == 8'hA3) ||
                                  (device_io_addr[7:0] == 8'hA5) || (device_io_addr[7:0] == 8'hA9));
  assign device_io_dout = cal_cs  ? cal_io_dout  :
                          opna_cs ? opna_io_dout :
                          cg_port ? cg_io_dout   :
                          gdc_cs  ? crtc_io_dout : 8'hC3;
  assign device_rd_wait = gdc_cs || opna_rd_wait;
  assign device_rd_hold = (gdc_cs && (device_io_addr[7:0] == 8'hA9) && cg_rd_hold) || (opna_cs && opna_rd_hold);
  assign device_wr_wait = opna_cs && opna_wr_wait;

  pc9821_crtc_regs u_crtc_regs (
      .clk_sys        (clk),
      .rst_n_sys      (rst_n_sys),
      .pixel_ce       (1'b1),
      .io_wr          (device_io_wr && gdc_cs),
      .io_rd          (device_io_rd && gdc_cs),
      .io_addr        (device_io_addr[7:0]),
      .io_din         (device_io_din),
      .io_dout        (crtc_io_dout),
      .gdc_ff2_state  (gdc_ff2_base),
      .gdc_ff2_ext    (gdc_ff2_ext),
      .stat_blank     (1'b0),
      .stat_vsync     (1'b0),
      .frame_end      (1'b0),
      .wk_snap        (1'b0),
      .wk_slot_end    (1'b0),
      .pal256_rd_q    (24'd0),
      /* verilator lint_off PINCONNECTEMPTY */
      .sync_live_bus  (),
      .mode1_bit6     (),
      .disp_on        (),
      .o_font8        (crtc_font8),
      .o_display_page (crtc_display_page),
      .gfx_access_page(access_page),
      .gfx_egc_gate   (egc_gate),
      .gfx_egc_gate_nx(),
      .crtc_pl        (),
      .crtc_bl        (),
      .crtc_cl        (),
      .crtc_ssl       (),
      .crtc_sur       (),
      .crtc_sdr       (),
      .csr_form0_lr   (),
      .pram_scr_bus   (),
      .pram_len0      (),
      .pram_len1      (),
      .pram_len2      (),
      .pram_len3      (),
      .pram_sad1      (),
      .pram_sad2      (),
      .pram_sad3      (),
      .v_disp         (),
      .v_col40        (),
      .v_mode1_sg     (),
      .v_font8        (crtc_v_font8),
      .v_mode16       (),
      .v_mode1_200    (),
      .v_pitch        (),
      .v_sad          (),
      .v_row0_stale   (),
      .v_csrform0     (),
      .v_csrform1     (),
      .v_csrform2     (),
      .v_csread       (),
      .o_cfg_snap     (),
      .o_cfg_pending  (),
      .gfx_dig        (),
      .pal_wr_en      (),
      .pal_wr_idx     (),
      .pal_wr_chan    (),
      .pal_wr_data    (),
      .pal256_wr_en   (),
      .pal256_wr_idx  (),
      .pal256_wr_chan (),
      .pal256_wr_data (),
      .gfx_pegc_256   (crtc_pegc_256),
      .gfx_pegc_256e  ()
      /* verilator lint_on PINCONNECTEMPTY */
  );

  reg rtc_load = 1'b0;
  pc9821_calendar #(.SYS_CLOCK_HZ(50_000_000)) calendar (
      .clk(clk), .rst_n(rst_n_sys),
      .rtc_bcd(56'h26_12_21_01_12_00_00), .rtc_load(rtc_load),
      .cmd_we(device_io_wr && cal_cs && (device_io_addr == 16'h0020)), .cmd_din(device_io_din),
      .mode_we(device_io_wr && cal_cs && (device_io_addr == 16'h0022)), .mode_din(device_io_din),
      .mode_dout(cal_mode_dout),
      .tick_we(device_io_wr && cal_cs && (device_io_addr == 16'h0128)), .tick_din(device_io_din),
      .tick_rd(device_io_rd && cal_cs && (device_io_addr == 16'h0128)), .tick_dout(cal_tick_dout),
      .cdat(cal_cdat), .irq(cal_irq));

/* verilator lint_off UNUSEDSIGNAL */
  wire        opna_cen;
  wire [17:0] spb_ram_addr;
  wire        spb_ram_oe, spb_ram_wr;
  wire  [7:0] spb_ram_wdata;
  wire [15:0] spb_ram_s_cur, spb_ram_s_nxt;
  wire signed [19:0] opna_snd_l, opna_snd_r;
/* verilator lint_on UNUSEDSIGNAL */
  pc9821_opna #(.SYS_CLOCK_HZ(50_000_000)) sound (
      .clk(clk), .reset(reset), .cen_out(opna_cen),
      .reg_sel(device_io_addr[2:1]), .io_wr(device_io_wr && opna_cs), .io_rd(device_io_rd && opna_cs),
      .io_din(device_io_din), .io_dout(opna_io_dout),
      .io_rd_wait(opna_rd_wait), .io_rd_hold(opna_rd_hold), .io_wr_wait(opna_wr_wait),
      .extend(sound_extend), .spb(1'b0),
      .ram_addr(spb_ram_addr), .ram_oe(spb_ram_oe), .ram_wr(spb_ram_wr),
      .ram_wdata(spb_ram_wdata), .ram_rdata(8'h00), .ram_rdy(1'b1), .ram_wr_room(1'b1),
      .ram_s_cur(spb_ram_s_cur), .ram_s_nxt(spb_ram_s_nxt), .ram_ready_next(1'b0), .ram_ready_start(1'b0),
      .joystick(6'h3F), .snd_l(opna_snd_l), .snd_r(opna_snd_r), .irq(opna_irq),
      .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0));

  // The firmware pack (+pack=FILE: 32-bit little-endian words in hex, tools/xe10/xe10core.py --pack); zero without
  // one. The CG reads its font from the pack at 0x80000 in bursts of eight words (pc9821_memory_subsystem).
  localparam int PACK_WORDS = 262144;
  reg  [31:0] pack_mem [0:PACK_WORDS-1];
  wire [18:0] font_req_addr;
  wire        font_req;
  reg         font_word_valid = 1'b0;
  reg  [31:0] font_word_data = 32'd0;
  reg  [3:0]  font_left = 4'd0;
  reg  [17:0] font_wa = 18'd0;
  always @(posedge clk) begin
    font_word_valid <= 1'b0;
    if (reset) font_left <= 4'd0;
    else if (font_left != 4'd0) begin
      font_word_valid <= 1'b1;
      font_word_data  <= pack_mem[font_wa];
      font_wa   <= font_wa + 18'd1;
      font_left <= font_left - 4'd1;
    end else if (!font_word_valid && font_req) begin
      font_left <= 4'd8;
      font_wa   <= 18'h20000 + {1'b0, font_req_addr[18:2]};
    end
  end
  wire [7:0]  cg_win_dout;
  wire        cg_win_byte_hold;
  reg  [5:0]  cg_win_byte_sel = 6'd0;
  reg         cg_win_rd       = 1'b0;
  reg  [7:0]  cg_win_din      = 8'h00;
  reg         cg_win_we       = 1'b0;
  reg  [17:0] font_ld_addr    = 18'd0;
  reg  [15:0] font_ld_data    = 16'd0;
  reg         font_ld_we      = 1'b0;
/* verilator lint_off UNUSEDSIGNAL */
  wire [7:0]  cg_ram_vid_q;
  wire        wk_tr_read;
  wire [15:0] ank_word, dbg_wk_skips;
  wire [31:0] jc_rd_q;
  wire [13:0] wk_tr_addr;
/* verilator lint_on UNUSEDSIGNAL */
  pc9821_cg u_cg (
      .clk_sys(clk), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(device_io_wr && gdc_cs), .io_rd(device_io_rd && gdc_cs),
      .io_addr(device_io_addr[7:0]), .io_din(device_io_din), .io_dout(cg_io_dout),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd), .cg_win_dout(cg_win_dout),
      .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .cg_win_byte_hold(cg_win_byte_hold),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data), .cg_rd_hold(cg_rd_hold),
      .font_ld_addr(font_ld_addr), .font_ld_data(font_ld_data), .font_ld_we(font_ld_we),
      .cg_record_restore(1'b0), .setup_cfg(setup_cfg),
      .cfg_ram_mib(7'd0), .cfg_seed_en(1'b0), .cfg_seed_reload(1'b0),
      .ank_rd_addr(11'd0), .v_font8(crtc_v_font8), .font8(crtc_font8), .jc_rd_bank(2'd0), .jc_rd_cell(7'd0), .jc_rd_word(2'd0),
      .cg_ram_vid_addr(13'd0), .tram_vid_q(8'h00), .v_pitch(8'd80), .v_col40(1'b0), .v_sad(16'd0),
      .wk_go(1'b0), .wk_k(10'd0), .wk_bank_in(2'd0), .hdot(10'd0),
      .ank_word(ank_word), .jc_rd_q(jc_rd_q), .cg_ram_vid_q(cg_ram_vid_q),
      .wk_tr_read(wk_tr_read), .wk_tr_addr(wk_tr_addr), .dbg_wk_skips(dbg_wk_skips));

  // System memory outside the VRAM windows: pc9821_memory_map, driven by the gates pc9821_iobus holds, over 16 MiB
  // of RAM (zero at power-up) with the pack above it.
  localparam [31:0] PACK_BASE = 32'h0100_0000;
  reg  [31:0] sm_addr = 32'd0, sm_din = 32'd0;
  reg  [3:0]  sm_be = 4'd0;
  reg         sm_valid = 1'b0, sm_write = 1'b0;
  wire [31:0] sm_dout, mm_addr, mm_din;
  wire [3:0]  mm_be;
  wire        sm_ready, sm_resp_valid, mm_valid, mm_write;
  reg  [31:0] mm_dout = 32'd0;
  reg         mm_resp_valid = 1'b0;
  reg  [31:0] ram [int];
/* verilator lint_off UNUSEDSIGNAL */
  wire [7:0]  mm_burstcount;
  wire        pegc_packed, pegc_reg_win, pegc_nc, e_plane_nc, gvram_window, absent_area, addr_ge_ram, win0_moved,
              ems_open_bus, fw_shadow_store;
  wire [1:0]  gvram_win_plane;
  wire [14:0] gvram_win_offset;
  wire [31:0] d_addr;
/* verilator lint_on UNUSEDSIGNAL */
  pc9821_memory_map mmap (
      .top_bank(top_bank), .ide_rom_enable(ide_rom_enable), .d8_bank(d8_bank), .ide_ram_gate(ide_ram_gate),
      .bios_ram_gate(bios_ram_gate), .top_shadow_en(top_shadow_en), .fw_shadow_dirty(1'b0),
      .fw_shadow_base(32'd0), .ems_state(ems_state), .ems_page_base(32'd0), .win0_sel(win0_sel),
      .win0_sel_moved(win0_sel_moved), .sound_spb(1'b0), .pack_base(PACK_BASE), .guest_ram_bytes(32'h0100_0000),
      .peg_window(1'b0), .peg_base(32'd0), .pegc_256(1'b0), .pegc_plane(1'b0), .pegc_bank_a(4'd0),
      .pegc_bank_b(4'd0), .pegc_packed(pegc_packed), .pegc_reg_win(pegc_reg_win), .pegc_nc(pegc_nc),
      .mode2_16color(gdc_ff2_state[3]), .e_plane_nc(e_plane_nc), .gvram_window(gvram_window),
      .gvram_win_plane(gvram_win_plane), .gvram_win_offset(gvram_win_offset),
      .cpu_addr(sm_addr), .cpu_addr_raw(sm_addr), .xl_low20(1'b0), .xl_peg(1'b0), .cpu_din(sm_din),
      .cpu_dout(sm_dout), .cpu_be(sm_be), .cpu_burstcount(8'd1), .cpu_line_read(1'b0), .cpu_valid(sm_valid),
      .cpu_write(sm_write), .cpu_ready(sm_ready), .cpu_resp_valid(sm_resp_valid),
      .absent_area(absent_area), .addr_ge_ram(addr_ge_ram), .d_addr(d_addr), .win0_moved(win0_moved),
      .ems_open_bus(ems_open_bus), .fw_shadow_store(fw_shadow_store),
      .mem_addr(mm_addr), .mem_din(mm_din), .mem_dout(mm_dout), .mem_be(mm_be), .mem_burstcount(mm_burstcount),
      .mem_valid(mm_valid), .mem_write(mm_write), .mem_ready(1'b1), .mem_resp_valid(mm_resp_valid));

  function automatic [31:0] sysword(input [31:0] wa);
    if (wa >= PACK_BASE[31:2] && wa < PACK_BASE[31:2] + PACK_WORDS) sysword = pack_mem[wa - PACK_BASE[31:2]];
    else if (ram.exists(wa)) sysword = ram[wa];
    else sysword = 32'd0;
  endfunction

  always @(posedge clk) begin
    mm_resp_valid <= 1'b0;
    if (mm_valid && !mm_write) begin
      mm_dout <= sysword(mm_addr[31:2]);
      mm_resp_valid <= 1'b1;
    end
    if (mm_valid && mm_write && mm_addr < PACK_BASE)
      ram[mm_addr[31:2]] = (sysword(mm_addr[31:2]) & ~{{8{mm_be[3]}}, {8{mm_be[2]}}, {8{mm_be[1]}}, {8{mm_be[0]}}}) |
                           (mm_din & {{8{mm_be[3]}}, {8{mm_be[2]}}, {8{mm_be[1]}}, {8{mm_be[0]}}});
  end

  reg        grcg_we = 0;
  reg [7:0]  grcg_addr = 0, grcg_din = 0;
  reg [1:0]  win_plane = 0;
  reg [14:0] win_offset = 0;
  reg [31:0] gv_din = 0;
  reg [3:0]  gv_be = 4'hF;
  reg        gv_valid = 0, gv_write = 0;
  wire [31:0] gv_dout, gv_line_dout;
  wire gv_ready, gv_resp_valid, gv_line_resp_valid;

  reg         gdc_wr = 0, gdc_rd = 0;
  reg  [7:0]  gdc_addr = 0, gdc_din = 0;
  wire [7:0]  gdc_dout;
  wire [15:0] gfx_line_addr;
  wire        gfx_disp;
  wire        gdc_mem_valid, gdc_mem_ready, gdc_mem_write;
  wire        gdc_mem_route_egc, gdc_mem_route_grcg, gdc_mem_page;
  wire [1:0]  gdc_mem_plane;
  wire [14:0] gdc_mem_offset;
  wire [31:0] gdc_mem_din, gdc_mem_rdata;
  wire [3:0]  gdc_mem_be;
  wire        gdc_mem_resp;

  pc9821_gdc2 #(.SYS_CLOCK_HZ(50_000_000)) gdc (
      .clk_sys(clk), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(gdc_wr), .io_rd(gdc_rd), .io_addr(gdc_addr), .io_din(gdc_din),
      .io_dout(gdc_dout), .gdc_5m(gdc_ff2_state[7] && gdc_ff2_state[8]),
      .vline(10'd0), .vtotal(10'd0), .m_vbp(6'd25), .display_page(crtc_display_page),
      .stat_blank(1'b0), .stat_vsync(1'b0),
      .egc_mem_gate(egc_disp_gate), .grcg_cg_gate(grcg_expand),
      .access_page(access_page),
      .mem_valid(gdc_mem_valid), .mem_ready(gdc_mem_ready),
      .mem_write(gdc_mem_write),
      .mem_route_egc(gdc_mem_route_egc), .mem_route_grcg(gdc_mem_route_grcg),
      .mem_page(gdc_mem_page), .mem_plane(gdc_mem_plane),
      .mem_offset(gdc_mem_offset), .mem_din(gdc_mem_din), .mem_be(gdc_mem_be),
      .mem_resp(gdc_mem_resp), .mem_rdata(gdc_mem_rdata),
      .gfx_line_addr(gfx_line_addr), .gfx_disp(gfx_disp), .pegc_256(crtc_pegc_256)
  );

  pc9821_gvram_dut #(.SYS_CLOCK_HZ(50_000_000)) gv (
      .clk(clk), .reset(reset),
      .access_page(access_page),
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(gv_din), .cpu_be(gv_be), .cpu_line_read(1'b0),
      .cpu_valid(gv_valid), .cpu_write(gv_write),
      .cpu_dout(gv_dout), .cpu_line_word(gv_line_dout),
      .cpu_ready(gv_ready), .cpu_resp_valid(gv_resp_valid),
      .cpu_line_word_valid(gv_line_resp_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .grcg_expand(grcg_expand),
      .egc_gate(egc_disp_gate), .egc_access(egc_access), .egc_fgbg(egc_fgbg),
      .egc_ope(egc_ope), .egc_fg(egc_fg), .egc_mask(egc_mask), .egc_bg(egc_bg),
      .egc_sft(egc_sft), .egc_leng(egc_leng), .egc_shift_we(egc_shift_we),
      .gdc_mem_valid(gdc_mem_valid), .gdc_mem_ready(gdc_mem_ready),
      .gdc_mem_write(gdc_mem_write),
      .gdc_mem_route_egc(gdc_mem_route_egc), .gdc_mem_route_grcg(gdc_mem_route_grcg),
      .gdc_mem_page(gdc_mem_page), .gdc_mem_plane(gdc_mem_plane),
      .gdc_mem_offset(gdc_mem_offset), .gdc_mem_din(gdc_mem_din),
      .gdc_mem_be(gdc_mem_be),
      .gdc_mem_resp(gdc_mem_resp), .gdc_mem_rdata(gdc_mem_rdata),
      .scan_enable(1'b0), .scan_line_tick(1'b0), .scan_page(1'b0),
      .scan_line_base(15'd0), .gfx_odd_line(1'b0),
      .line_rd_addr(7'd0), .line_rd_sel(1'b0));

  // ==== PORTS ====
  // An 0xA0/0xA2 access takes 639 ns on the Xe10 (the `net_ns` column of docs/probes/XE10T-XE10.TXT /IO, as
  // pc9821_iobus holds it): 32 clocks at 50 MHz.
  task automatic gdc_io(input wr, input [7:0] a, input [7:0] d, output [7:0] q);
    begin
      @(negedge clk); gdc_addr = a; gdc_din = d; gdc_wr = wr; gdc_rd = !wr;
      @(negedge clk); gdc_wr = 1'b0; gdc_rd = 1'b0;
      @(negedge clk); q = gdc_dout;
      repeat (29) @(negedge clk);
    end
  endtask

  task automatic bus_io(input wr, input [15:0] port, input [15:0] data, input word, output [15:0] q);
    reg [1:0] lane;
    begin
      lane = port[1:0];
      @(negedge clk);
      cpu_addr = {16'd0, port[15:2], 2'b00};
      cpu_be = (word ? 4'b0011 : 4'b0001) << lane;
      cpu_din = {16'd0, data} << (lane * 8);
      cpu_write = wr; cpu_valid = 1;
      while (!cpu_ready) @(negedge clk);
      #1; q = (cpu_dout >> (lane * 8)) & (word ? 16'hFFFF : 16'h00FF);
      @(negedge clk);
      cpu_valid = 0; cpu_write = 0; cpu_be = 0;
      @(negedge clk);
    end
  endtask

  // The ports that reach pc9821_iobus and the devices behind it: the DMAC (0x01-0x29 odd, 0x0E05-0x0E0B), the
  // calendar (0x20, 0x22, 0x33, 0x0128), system/8255/printer/ARTIC/FDC-mode ports (0x31-0x33, 0x35, 0x37,
  // 0x40/42/44, 0x5C-0x5F, 0x6C, 0xA7, 0xBE/BF, 0x04BE), the CRTC/mode/palette registers (0x60/62/64/68/6A/6E,
  // 0x70-0x7A even, 0xA4-0xAE even, plus 0x09A0/0x09A2/0x09A8/0x09AE), the CG (0xA1-0xA9 odd), the YM2608
  // (0x188-0x18E, 0xA460), chipset/config/gate ports (0x0134, 0x0149, 0x0411/0413, 0x0434/0436/0439/043B/043D/043F,
  // 0x045F/0461/0463, 0x0530/0531/0534/053D/053E/0567, 0x0610/063C-063F, 0x0B00-0x0B02, 0x18F0-0x18F3, 0x1E8E),
  // the bus mouse (0x7FD9-0x7FDF odd, 0xBFDB), the software-DIP store (0x841E-0x8F1E, 0x8F1F), and 0x9892/9894/98D7.
  function automatic bus_port(input [15:0] port);
    bus_port = (port[15:6] == 10'd0 && port[0] && port <= 16'h0029) ||
               port == 16'h0020 || port == 16'h0022 || port == 16'h0128 ||
               port == 16'h0031 || port == 16'h0032 || port == 16'h0033 ||
               port == 16'h0035 || port == 16'h0037 ||
               port == 16'h0040 || port == 16'h0042 || port == 16'h0044 ||
               (port >= 16'h005C && port <= 16'h005F) ||
               port == 16'h0060 || port == 16'h0062 || port == 16'h0064 ||
               port == 16'h0068 || port == 16'h006A || port == 16'h006C || port == 16'h006E ||
               (port >= 16'h0070 && port <= 16'h007A && !port[0]) ||
               port == 16'h00A1 || port == 16'h00A3 || port == 16'h00A5 || port == 16'h00A7 || port == 16'h00A9 ||
               (port >= 16'h00A4 && port <= 16'h00AE && !port[0]) ||
               port == 16'h00BE || port == 16'h00BF || port == 16'h04BE ||
               port == 16'h0134 || port == 16'h0149 ||
               (port >= 16'h0188 && port <= 16'h018E) || port == 16'hA460 ||
               port == 16'h0411 || port == 16'h0413 ||
               port == 16'h0434 || port == 16'h0436 || port == 16'h0439 || port == 16'h043B ||
               port == 16'h043D || port == 16'h043F ||
               port == 16'h045F || port == 16'h0461 || port == 16'h0463 ||
               port == 16'h0530 || port == 16'h0531 || port == 16'h0534 ||
               port == 16'h053D || port == 16'h053E || port == 16'h0567 ||
               port == 16'h0610 || (port >= 16'h063C && port <= 16'h063F) ||
               port == 16'h09A0 || port == 16'h09A2 || port == 16'h09A8 || port == 16'h09AE ||
               (port >= 16'h0B00 && port <= 16'h0B02) ||
               port == 16'h0E05 || port == 16'h0E07 || port == 16'h0E09 || port == 16'h0E0B ||
               (port >= 16'h18F0 && port <= 16'h18F3) || port == 16'h1E8E ||
               port == 16'h7FD9 || port == 16'h7FDB || port == 16'h7FDD || port == 16'h7FDF || port == 16'hBFDB ||
               (port[7:0] == 8'h1E && port[15:8] >= 8'h84 && port[15:8] <= 8'h8F) || port == 16'h8F1F ||
               port == 16'h9892 || port == 16'h9894 || port == 16'h98D7;
  endfunction

  task automatic port_out(input [15:0] port, input [15:0] v, input word);
    reg [7:0] q;
    reg [15:0] w;
    begin
      case (port)
        16'h00A0, 16'h00A2: gdc_io(1'b1, port[7:0], v[7:0], q);
        16'h007C, 16'h007E: begin
          @(negedge clk); grcg_addr = port[7:0]; grcg_din = v[7:0]; grcg_we = 1'b1;
          @(negedge clk); grcg_we = 1'b0;
        end
        default:
          if (port[15:4] == 12'h04A || bus_port(port)) bus_io(1'b1, port, v, word, w);
      endcase
    end
  endtask

  task automatic port_in(input [15:0] port, input word, output [15:0] q);
    reg [7:0] b;
    begin
      q = word ? 16'hFFFF : 16'h00FF;
      case (port)
        16'h00A0, 16'h00A2: begin gdc_io(1'b0, port[7:0], 8'h00, b); q = {8'h00, b}; end
        default:
          if (port[15:4] == 12'h04A || bus_port(port)) bus_io(1'b0, port, 16'h0000, word, q);
      endcase
    end
  endtask

  // ==== MEMORY ====
  // A plane-window access: A8000 plane 0, B0000 1, B8000 2, E0000 3 (byte lanes by the address's low two bits).
  function automatic [1:0] plane_at(input [19:0] a);
    plane_at = (a >= 20'hE0000) ? 2'd3 : (a >= 20'hB8000) ? 2'd2 : (a >= 20'hB0000) ? 2'd1 : 2'd0;
  endfunction

  // Load 8x16 ANK (pack+0x30000..0x30FFF -> font_ld_addr 0x000..0x7FF) and 8x8 ANK
  // (pack+0x80000..0x807FF -> font_ld_addr 0x800..0xBFF), matching pc9821_mem_route_decode.sv.
  task automatic load_ank_fonts();
    integer k;
    reg [31:0] w;
    begin
      for (k = 0; k < 1024; k = k + 1) begin
        w = pack_mem[18'h0C000 + k[17:0]];
        @(negedge clk);
        font_ld_addr = {7'd0, k[9:0], 1'b0}; font_ld_data = w[15:0];  font_ld_we = 1'b1;
        @(negedge clk);
        font_ld_addr = {7'd0, k[9:0], 1'b1}; font_ld_data = w[31:16]; font_ld_we = 1'b1;
      end
      for (k = 0; k < 512; k = k + 1) begin
        w = pack_mem[18'h20000 + k[17:0]];
        @(negedge clk);
        font_ld_addr = {7'd1, 1'b0, k[8:0], 1'b0}; font_ld_data = w[15:0];  font_ld_we = 1'b1;
        @(negedge clk);
        font_ld_addr = {7'd1, 1'b0, k[8:0], 1'b1}; font_ld_data = w[31:16]; font_ld_we = 1'b1;
      end
      @(negedge clk);
      font_ld_we = 1'b0;
    end
  endtask

  function automatic cgwin_at(input [19:0] a);
    cgwin_at = !win0_sel_moved && (a >= 20'hA4000 && a < 20'hA5000);
  endfunction

  task automatic cgwin_byte(input wr, input [19:0] a, input [7:0] d, output [7:0] q);
    begin
      @(negedge clk);
      cg_win_byte_sel = {a[5], a[0], a[4:1]};
      if (wr) begin
        cg_win_din = d;
        cg_win_we  = 1'b1;
        @(negedge clk);
        cg_win_we  = 1'b0;
        q = 8'h00;
      end else begin
        cg_win_rd = 1'b1;
        @(negedge clk);
        while (cg_win_byte_hold) @(negedge clk);
        @(negedge clk);
        #1; q = cg_win_dout;
        cg_win_rd = 1'b0;
      end
      repeat (2) @(negedge clk);
    end
  endtask

  // Outside the VRAM windows an access goes to the CG window (0xA4000..0xA4FFF) or pc9821_memory_map.
  task automatic sysmem(input wr, input [19:0] a, input [15:0] v, input word, output [15:0] q);
    reg [7:0] lo, hi;
    begin
      if (cgwin_at(a)) begin
        cgwin_byte(wr, a, v[7:0], lo);
        if (word) cgwin_byte(wr, a + 20'd1, v[15:8], hi);
        else hi = 8'h00;
        q = {hi, lo};
      end else begin
        @(negedge clk);
        sm_addr = {12'd0, a[19:2], 2'b00};
        sm_be = (word ? 4'b0011 : 4'b0001) << a[1:0];
        sm_din = word ? {2{v}} : {4{v[7:0]}};
        sm_write = wr; sm_valid = 1'b1;
        while (!sm_ready) @(negedge clk);
        if (!wr) begin
          while (!sm_resp_valid) begin @(negedge clk); sm_valid = 1'b0; end
          #1; q = sm_dout >> (8 * a[1:0]);
        end else q = 16'h0000;
        @(negedge clk); sm_valid = 1'b0; sm_write = 1'b0;
        repeat (4) @(posedge clk);
      end
    end
  endtask

  function automatic vram_at(input [19:0] a);
    vram_at = (a >= 20'hA8000 && a < 20'hC0000) || (a >= 20'hE0000 && a < 20'hE8000);
  endfunction

  task automatic mem(input wr, input [19:0] a, input [15:0] v, input word, output [15:0] q);
    begin
      if (!vram_at(a)) sysmem(wr, a, v, word, q);
      else begin
      @(negedge clk);
      win_plane = plane_at(a); win_offset = {a[14:2], 2'b00};
      gv_be = (word ? 4'b0011 : 4'b0001) << a[1:0];
      gv_din = word ? {2{v}} : {4{v[7:0]}};
      gv_write = wr; gv_valid = 1'b1;
      while (!gv_ready) @(negedge clk);
      if (!wr) begin
        @(negedge clk); gv_valid = 1'b0;
        while (!gv_resp_valid) @(negedge clk);
        #1; q = gv_dout >> (8 * a[1:0]);
      end else begin
        q = 16'h0000;
        @(negedge clk); gv_valid = 1'b0;
      end
      gv_write = 1'b0; gv_be = 4'hF;
      repeat (4) @(posedge clk);
      end
    end
  endtask

  // ==== THE PROGRAM ====
  `include "xe10_lnx_core_vectors.svh"

  localparam int PMAX = 8_000_000;
  localparam int POLL_GAP = 2500;   // clocks between two polls: 50 us, so a wait of 2000 polls is 100 ms
  reg [31:0] prog [0:PMAX-1];
  integer plen = 0;
  integer errors = 0, checks = 0;
  integer fd = 0;                   // the capture: stdout unless +out=FILE
  reg [15:0] got [0:4095];          // the values the last output step printed
  integer ngot = 0;
  integer rcv_at = -1;
  reg dead = 1'b0;
  reg [15:0] saved [0:31];

  function automatic [23:0] stepno(input integer pc);
    stepno = prog[pc][23:0];
  endfunction

  task automatic mark(input integer pc);
    $fdisplay(fd, "R %03d", stepno(pc));
  endtask

  // poll: returns 1 when (IN port & m) == v within max reads
  task automatic poll(input [15:0] port, input [7:0] m, input [7:0] v, input integer mx, output ok);
    integer n;
    reg [15:0] q;
    begin
      ok = 1'b0;
      n = 0;
      while (!ok && n < mx) begin
        port_in(port, 1'b0, q);
        n = n + 1;
        if ((q[7:0] & m) == v) ok = 1'b1;
        else repeat (POLL_GAP) @(posedge clk);
      end
      if (ok) $fdisplay(fd, "O n=%0d v=0x%02x", n, q[7:0]);
      else $fdisplay(fd, "O TIMEOUT n=%0d v=0x%02x", n, q[7:0]);
    end
  endtask

  // Runs the program to its END. A wait that times out runs the recovery (between ops 20 and 21) and returns to
  // skip the rest of its case.
  task automatic run(output integer stop);
    integer pc, k, n, ret;
    reg [7:0] op;
    reg [15:0] q;
    reg ok, skipping, cond;
    begin
      pc = 0;
      ret = -1;
      skipping = 1'b0;
      stop = -1;
      while (stop < 0) begin
        op = prog[pc][31:24];
        if (skipping && op != 8'h02 && op != 8'h03 && op != 8'h00 && op != 8'h20) begin
          pc = pc + 1 + prog_args(pc);
        end else begin
          case (op)
            8'h00: begin $fdisplay(fd, "END"); stop = pc; end
            8'h01: begin mark(pc); pc = pc + 1; end
            8'h02: begin
              mark(pc);
              skipping = dead;
              if (dead) $fdisplay(fd, "O SKIP dead");
              pc = pc + 1;
            end
            8'h03: begin skipping = 1'b0; pc = pc + 1; end
            8'h20: begin rcv_at = pc + 1; pc = pc + 1; while (prog[pc][31:24] != 8'h21) pc = pc + 1 + prog_args(pc); pc = pc + 1; end
            8'h21: begin
              if (ret < 0) $fatal(1, "TB_PC9821_XE10_LNX_CORE: FAIL (end of recovery outside a recovery)");
              pc = ret; ret = -1; skipping = 1'b1;
            end
            8'h10, 8'h11: begin port_out(prog[pc+1][15:0], prog[pc+2][15:0], op == 8'h11); pc = pc + 3; end
            8'h12, 8'h13: begin
              mark(pc);
              port_in(prog[pc+1][15:0], op == 8'h13, q);
              if (op == 8'h12) $fdisplay(fd, "O 0x%02x", q[7:0]); else $fdisplay(fd, "O 0x%04x", q);
              got[0] = q; ngot = 1;
              pc = pc + 2;
            end
            8'h14: begin
              n = prog[pc+2];
              for (k = 0; k < n; k = k + 1) mem(1'b1, prog[pc+1][19:0] + k[19:0], prog[pc+3+k][15:0], 1'b0, q);
              pc = pc + 3 + n;
            end
            8'h15: begin
              n = prog[pc+2];
              for (k = 0; k < n; k = k + 1) mem(1'b1, prog[pc+1][19:0] + 2 * k[19:0], prog[pc+3+k][15:0], 1'b1, q);
              pc = pc + 3 + n;
            end
            8'h16: begin
              mark(pc);
              mem(1'b0, prog[pc+1][19:0], 16'h0000, 1'b1, q);
              $fdisplay(fd, "O 0x%04X", q);
              got[0] = q; ngot = 1;
              pc = pc + 2;
            end
            8'h17: begin
              mark(pc);
              mem(1'b0, prog[pc+1][19:0], 16'h0000, 1'b1, q);
              mem(1'b1, prog[pc+2][19:0], q, 1'b1, got[1]);
              $fdisplay(fd, "O 0x%04X", q);
              got[0] = q; ngot = 1;
              pc = pc + 3;
            end
            8'h18: begin
              mark(pc);
              n = prog[pc+2];
              for (k = 0; k < n; k = k + 1) begin
                mem(1'b0, prog[pc+1][19:0] + k[19:0], 16'h0000, 1'b0, q);
                got[k] = {8'h00, q[7:0]};
                if (k % 16 == 0) $fwrite(fd, "O %08x:", prog[pc+1] + k);
                $fwrite(fd, " %02x", q[7:0]);
                if (k % 16 == 15 || k + 1 == n) $fwrite(fd, "\n");
              end
              ngot = n;
              pc = pc + 3;
            end
            8'h19, 8'h1A, 8'h1B: begin
              mark(pc);
              poll(prog[pc+1][15:0], prog[pc+2][7:0], prog[pc+3][7:0], prog[pc+4], ok);
              ngot = 0;
              pc = pc + 5;
              if (!ok && op == 8'h1A) begin
                $fdisplay(fd, "O RECOVER");
                skipping = 1'b1;
                if (rcv_at >= 0 && ret < 0) begin
                  ret = pc; pc = rcv_at; skipping = 1'b0;
                end
              end
              if (!ok && op == 8'h1B) begin
                $fdisplay(fd, "O DEAD");
                dead = 1'b1;
              end
            end
            8'h1C: begin
              mark(pc);
              n = 0;
              ok = 1'b1;
              while (ok && n < prog[pc+4]) begin
                port_in(prog[pc+1][15:0], 1'b0, q);
                if ((q[7:0] & prog[pc+2][7:0]) == 8'h00) ok = 1'b0;
                else begin
                  port_in(prog[pc+3][15:0], 1'b0, q);
                  $fdisplay(fd, "O 0x%02x", q[7:0]);
                  got[n] = q; n = n + 1;
                end
              end
              $fdisplay(fd, "O drain n=%0d", n);
              ngot = n;
              pc = pc + 5;
            end
            8'h1D, 8'h1F: begin
              if (op == 8'h1D) port_in(prog[pc+1][15:0], 1'b0, q);
              else q = saved[prog[pc+1][4:0]];
              cond = ((q[7:0] & prog[pc+2][7:0]) == prog[pc+3][7:0]);
              if (cond) port_out(prog[pc+5][15:0], prog[pc+6][15:0], prog[pc+4][31:24] == 8'h11);
              pc = pc + 7;
            end
            8'h1E: begin
              mark(pc);
              port_in(prog[pc+2][15:0], 1'b0, q);
              saved[prog[pc+1][4:0]] = q;
              $fdisplay(fd, "O 0x%02x", q[7:0]);
              got[0] = q; ngot = 1;
              pc = pc + 3;
            end
            8'h30: begin
              // the Xe10's values for the step before: bit 16 set means not checked
              n = prog[pc+1];
              checks = checks + 1;
              ok = (n == ngot);
              for (k = 0; k < n; k = k + 1)
                if (!prog[pc+2+k][16] && k < ngot && got[k] !== prog[pc+2+k][15:0]) ok = 1'b0;
              if (!ok) begin
                errors = errors + 1;
                $display("MISMATCH step %0d: the core's %0d values differ from the Xe10's %0d", stepno(pc), ngot, n);
                for (k = 0; k < n && k < 16; k = k + 1)
                  $display("  [%0d] core %04x Xe10 %04x", k, k < ngot ? got[k] : 16'hXXXX, prog[pc+2+k][15:0]);
              end
              pc = pc + 2 + n;
            end
            default: begin
              $display("FAIL bad op %02x at %0d", op, pc);
              $fatal(1, "TB_PC9821_XE10_LNX_CORE: FAIL (bad program)");
            end
          endcase
        end
      end
    end
  endtask

  // The number of argument words after the op word at pc.
  function automatic integer prog_args(input integer pc);
    case (prog[pc][31:24])
      8'h10, 8'h11, 8'h17, 8'h18, 8'h1E: prog_args = 2;
      8'h12, 8'h13, 8'h16: prog_args = 1;
      8'h14, 8'h15: prog_args = 2 + prog[pc+2];
      8'h19, 8'h1A, 8'h1B, 8'h1C: prog_args = 4;
      8'h1D, 8'h1F: prog_args = 6;
      8'h30: prog_args = 1 + prog[pc+1];
      default: prog_args = 0;
    endcase
  endfunction

  // ==== CHECKS ====
  initial begin : main
    string path, outp;
    integer k, stop, pf, r;
    reg [31:0] w;
    for (k = 0; k < 32; k = k + 1) saved[k] = 16'h0000;
    for (k = 0; k < PACK_WORDS; k = k + 1) pack_mem[k] = 32'd0;
    if ($value$plusargs("pack=%s", path)) $readmemh(path, pack_mem);
    if ($value$plusargs("prog=%s", path)) begin
      pf = $fopen(path, "r");
      if (pf == 0) $fatal(1, "TB_PC9821_XE10_LNX_CORE: FAIL (cannot open %0s)", path);
      while (!$feof(pf) && plen < PMAX) begin
        r = $fscanf(pf, "%h\n", w);
        if (r == 1) begin prog[plen] = w; plen = plen + 1; end
        else break;
      end
      $fclose(pf);
    end else begin
      for (k = 0; k < XC_N; k = k + 1) prog[k] = XC_PROG[k];
      plen = XC_N;
    end
    fd = 32'h8000_0001;
    if ($value$plusargs("out=%s", outp)) begin
      fd = $fopen(outp, "w");
      if (fd == 0) $fatal(1, "TB_PC9821_XE10_LNX_CORE: FAIL (cannot write %0s)", outp);
    end
    repeat (8) @(posedge clk);
    reset = 0;
    load_ank_fonts();
    @(negedge clk); rtc_load = 1'b1;
    @(negedge clk); rtc_load = 1'b0;
    repeat (20) @(posedge clk);
    run(stop);
    if (fd != 32'h8000_0001) $fclose(fd);

    // ==== VERDICT ====
    $display("NOTE xe10_lnx_core: %0d program words, %0d checks, %0d errors", plen, checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_XE10_LNX_CORE: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_XE10_LNX_CORE: FAIL (%0d errors over %0d checks)", errors, checks);
  end

  initial begin
    repeat (40_000_000) @(posedge clk);
    $fatal(1, "TB_PC9821_XE10_LNX_CORE: watchdog expired");
  end
endmodule
