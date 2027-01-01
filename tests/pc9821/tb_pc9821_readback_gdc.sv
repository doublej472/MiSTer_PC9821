`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The GDC block's parameter read-back and mode read-back against NP2kai (and the palette row): 0x62 pops the text GDC's parameter queue (CSRR 0xE0 answers {CSRW0, CSRW1, CSRW2&3} as NP2kai and then FF FF as the Xe10, docs/probes/XUNI-XE10-GDCM.TXT:61 `d=24 03 00 FF FF`, and LPEN 0xC0 FF FF FF on the text GDC and 00 00 F0 on the graphics GDC, no pen being fitted, docs/probes/XUNI-XE10-GDCM.TXT:26-40, one byte per read, 0xFF when empty), 0xA2 does the same for the graphics GDC, whose CSRR answer is the Xe10's {EAD[7:0], EAD[15:8], 0xF0|EAD[19:16], MASK[7:0], MASK[15:8]} (docs/probes/gdc-conformance/xe10-2.5MHz/GDCCURS.CSV raw_curd; GDCWG's WG row reads F8 in byte 2) instead of returning a second status byte (the machine's own `GDC status 60 A0 A2: 05 04 ff` pins the empty answer at 0xFF) and 0xA0 status bit 0 flags that queue nonempty (read-back data available), 0x6A reads 00 whatever MODE FF2 holds (the Xe10, docs/probes/KIT1-XE10-PEGCRD.TXT `MODE 6A=00` in the 16- and 256-colour states, where NP2kai gdc_i6a returns its mode2), and the 16-colour analogue palette data ports answer the LOW NIBBLE of the byte the guest wrote with the upper four bits 0 (the probed Xe10, docs/probes/PEGCRD-XE10.TXT: wrote R=FF G=00 B=7F read 0F 00 0F; wrote 12 34 56 read 02 04 06; entries 5A and A5 index the 16-entry table as 0A and 05), the 16-colour 0xA8 index reads back its low four bits (`out 0xA8,0xAB / in 0xA8` reads 0x0B, as the Xe10 does: docs/probes/XAUTO2-XE10-GDCM.TXT:53 `A16 was=0F a8=0B`; NP2kai io/gdc.c:841 and :913-919 keep and return the whole byte), the 16-colour palette read mirror is 16 entries indexed palnum & 15 (the Xe10's 16-colour palette), and the PEGC 256-colour mirror is 256 entries at the UNMASKED 8-bit index with full-byte channels read back verbatim (the Xe10's six rows, docs/probes/PEGCRD-XE10.TXT:13-18, replayed; NP2kai agrees, MAME returns 0), with the 16-entry mirror unchanged after the mode round trip. FAIL-FIRST: on the pre-fix tree the 0x15 write aliases onto entry 5 (masked), and the 16-colour channels read the full byte instead of the capture's nibble. Plus the CG block's three register ports: 0xA1/0xA3/0xA5 READ BACK their latches (docs/probes/PORTS.TXT reads 00A1=2F 00A3=57 00A5=0F with the open ports 0xA7/0xAB/0xAD/0xAF beside them all FF, and six more read-only captures repeat those bytes), where NP2kai's cgromia1 (a read handler only at index 4) and the old open-0xFF arm are both wrong. The slave's 0xA0 status bit 2 (FIFO empty) is the queue's complement - 0x04 empty, 0x01 once a read-back is armed (Xe10 capture docs/probes/RDBACK.TXT:172-173) - and the six CRTC render registers 0x70..0x7A read back as found (00 0F 10 00 00 00, RDBACK.TXT:82-87) and store five bits each (the Xe10, docs/probes/KIT13-XE10-PECHO.TXT:38-53: 20 and E0 read 00, 3F and FF read 1F). The graphics display/access page latches 0xA4/0xA6 read back their own bit 0 (as found 0, RDBACK.TXT:100-101; FE reads 00 and FF reads 01, KIT13-XE10-PECHO.TXT:32-35).
//

module tb_pc9821_readback_gdc;
  reg clk_sys = 0;
  always #5 clk_sys = ~clk_sys;
  reg rst_n_sys = 0;
  reg pixel_ce = 1;

  reg        io_wr = 0;
  reg        io_rd = 0;
  reg  [7:0] io_addr = 0;
  reg  [7:0] io_din = 0;
  wire [7:0] io_dout;

  reg [13:0] tram_cpu_addr = 0;
  reg [7:0] tram_cpu_din = 0;
  reg tram_cpu_we = 0;
  wire [7:0] tram_cpu_dout;

  reg [17:0] font_ld_addr = 0;
  reg [15:0] font_ld_data = 0;
  reg font_ld_we = 0;

  reg [5:0] cg_win_byte_sel = 0;
  reg cg_win_rd = 0;
  wire [7:0] cg_win_dout;
  reg [7:0] cg_win_din = 0;
  reg cg_win_we = 0;
  wire cg_win_byte_hold;

  wire [18:0] font_req_addr;
  wire font_req;
  reg font_word_valid = 0;
  reg [31:0] font_word_data = 0;
  wire cg_rd_hold;

  reg cg_record_restore = 0;
  wire vsync_active, vsync_irq, vsync_edge;
  reg vsync_irq_arm = 0;
  wire disp_on, gfx_access_page, gfx_disp, gfx_egc_gate;
  wire [15:0] gfx_line_addr;
  wire gfx_walk_page;
  wire [6:0] cfg_ram_mib = 7'd0;
  wire cfg_seed_en = 1'b0;
  wire cfg_seed_reload = 1'b0;

  wire [15:0] dbg_sad;
  wire [7:0] dbg_pitch;
  wire dbg_col40, dbg_disp;
  wire [15:0] dbg_wk_skips;
  wire text_opaque, text_cell;
  wire [11:0] text_colour;
  wire [9:0] pix_dot;
  wire pix_h_active, pix_v_active;
  wire gfx_mode16;
  wire [31:0] gfx_dig;
  wire pal_wr_en;
  wire [3:0] pal_wr_idx;
  wire [1:0] pal_wr_chan;
  wire [3:0] pal_wr_data;
  wire hs_out, vs_out, de_out;
  wire [9:0]  o_hdot, o_vline, o_htotal, o_vtotal;
  wire [5:0]  o_vbp;
  wire        o_frame_end, o_cfg_pending;
  wire [15:0] o_v_sad;
  wire        o_wk_go;
  wire [9:0]  o_wk_k;
  wire [1:0]  o_wk_bank, jc_rd_bank;
  wire [10:0] gdc_ff2_state;
  wire        gfx_pegc_256;

  wire gfx_odd_line;
  // ==== DUT ====
  reg [2:0] boot_order_sel = 3'd0;
  wire        crtc_o_display_page, crtc_o_stat_blank, crtc_o_stat_vsync;
  wire        gfx_win_off, gfx_grph_on;
  wire [7:0]  crtc_io_dout, cg_io_dout, gdc2_io_dout;
  wire        pal256_wr_en;
  wire [7:0]  pal256_wr_idx, pal256_wr_data;
  wire [1:0]  pal256_wr_chan;
  wire [23:0] pal256_rd_q;
  wire        crtc_o_v_font8, crtc_o_font8;
  wire [10:0] crtc_ank_rd_addr;
  wire [15:0] cg_ank_word;
  wire [6:0]  crtc_jc_rd_cell;
  wire [1:0]  crtc_jc_rd_word;
  wire [31:0] cg_jc_rd_q;
  wire [12:0] crtc_cg_ram_vid_addr;
  wire [7:0]  cg_cg_ram_vid_q;
  wire        cg_wk_tr_read;
  wire [13:0] cg_wk_tr_addr;
  wire [7:0]  crtc_tram_vid_q;
  wire [7:0]  crtc_o_v_pitch;
  wire        crtc_o_v_col40;
  wire        gdc2_mem_valid;

  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_crtc u_crtc (
      .crt31k(1'b0), .gfx_win_on(gfx_grph_on), .boot_order_sel(boot_order_sel),
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .rst_n_vid(rst_n_sys), .pixel_ce(pixel_ce),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(crtc_io_dout),
      .tram_cpu_addr(tram_cpu_addr), .tram_cpu_din(tram_cpu_din),
      .tram_cpu_we(tram_cpu_we), .tram_cpu_dout(tram_cpu_dout),
      .wk_tr_read(cg_wk_tr_read), .wk_tr_addr(cg_wk_tr_addr), .o_tram_vid_q(crtc_tram_vid_q),
      .ank_rd_addr(crtc_ank_rd_addr), .ank_word(cg_ank_word),
      .jc_rd_bank(jc_rd_bank), .jc_rd_cell(crtc_jc_rd_cell),
      .jc_rd_word(crtc_jc_rd_word), .jc_rd_q(cg_jc_rd_q),
      .cg_ram_vid_addr(crtc_cg_ram_vid_addr), .cg_ram_vid_q(cg_cg_ram_vid_q),
      .o_v_pitch(crtc_o_v_pitch), .o_v_col40(crtc_o_v_col40),
      .o_v_font8(crtc_o_v_font8), .o_font8(crtc_o_font8),
      .o_v_sad(o_v_sad), .o_v_row0_stale(), .o_wk_go(o_wk_go),
      .o_wk_k(o_wk_k), .o_wk_bank(o_wk_bank),
      .o_vline(o_vline), .o_hdot(o_hdot), .o_htotal(o_htotal), .o_htot_m1(),
      .o_vtotal(o_vtotal), .o_vbp(o_vbp),
      .o_frame_end(o_frame_end), .o_cfg_snap(), .o_cfg_pending(o_cfg_pending),
      .o_display_page(crtc_o_display_page), .o_stat_blank(crtc_o_stat_blank),
      .o_stat_vsync(crtc_o_stat_vsync),
      .vsync_active(vsync_active), .vsync_edge(vsync_edge),
      .vsync_irq_arm(vsync_irq_arm), .vsync_irq(vsync_irq),
      .disp_on(disp_on), .gfx_access_page(gfx_access_page),
      .gfx_egc_gate(gfx_egc_gate), .gfx_egc_gate_nx(),
      .dbg_sad(dbg_sad), .dbg_pitch(dbg_pitch), .dbg_col40(dbg_col40), .dbg_disp(dbg_disp),
      .text_opaque(text_opaque), .text_cell(text_cell), .text_colour(text_colour),
      .pix_dot(pix_dot), .pix_h_active(pix_h_active), .pix_v_active(pix_v_active),
      .gfx_odd_line(gfx_odd_line), .gfx_200(),
      .gfx_mode16(gfx_mode16), .gfx_dig(gfx_dig),
      .pal_wr_en(pal_wr_en), .pal_wr_idx(pal_wr_idx),
      .pal_wr_chan(pal_wr_chan), .pal_wr_data(pal_wr_data),
      .pal256_wr_en(pal256_wr_en), .pal256_wr_idx(pal256_wr_idx),
      .pal256_wr_chan(pal256_wr_chan), .pal256_wr_data(pal256_wr_data),
      .pal256_rd_q(pal256_rd_q),
      .gfx_pegc_256(gfx_pegc_256), .gfx_pegc_256e(), .gdc_ff2_state(gdc_ff2_state),
      .hs_out(hs_out), .vs_out(vs_out), .de_out(de_out)
  );

  pc9821_gfx_palette u_pal256 (
      .clk(clk_sys), .idx(8'd0), .mode16(1'b0), .dig(32'd0),
      .we(1'b0), .widx(4'd0), .wchan(2'd0), .wdata(4'd0), .colour(),
      .p256_we(pal256_wr_en), .p256_widx(pal256_wr_idx),
      .p256_wchan(pal256_wr_chan), .p256_wdata(pal256_wr_data),
      .idx256(8'd0), .colour256(), .p256_rdata(pal256_rd_q)
  );

  pc9821_gdc2 #(.SYS_CLOCK_HZ(100_000_000)) u_gdc2 (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(pixel_ce),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(gdc2_io_dout),
      .vline(o_vline), .vtotal(o_vtotal), .m_vbp(o_vbp),
      .display_page(crtc_o_display_page), .pegc_256(gfx_pegc_256),
      .gdc_5m(gdc_ff2_state[7] && gdc_ff2_state[8]),
      .stat_blank(crtc_o_stat_blank), .stat_vsync(crtc_o_stat_vsync),
      .gfx_line_addr(gfx_line_addr), .gfx_walk_page(gfx_walk_page),
      .gfx_disp(gfx_disp), .gfx_win_off(gfx_win_off), .gfx_grph_on(gfx_grph_on),
      .egc_mem_gate(1'b0), .grcg_cg_gate(1'b0), .access_page(1'b0),
      .mem_valid(gdc2_mem_valid), .mem_ready(1'b0),
      .mem_write(), .mem_route_egc(), .mem_route_grcg(),
      .mem_page(), .mem_plane(), .mem_offset(), .mem_din(), .mem_be(),
      .mem_resp(1'b0), .mem_rdata(32'd0)
  );

  pc9821_cg u_cg (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(pixel_ce),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din), .io_dout(cg_io_dout),
      .cg_win_byte_sel(cg_win_byte_sel), .cg_win_rd(cg_win_rd),
      .cg_win_dout(cg_win_dout), .cg_win_din(cg_win_din), .cg_win_we(cg_win_we),
      .cg_win_byte_hold(cg_win_byte_hold),
      .font_req_addr(font_req_addr), .font_req(font_req),
      .font_word_valid(font_word_valid), .font_word_data(font_word_data),
      .cg_rd_hold(cg_rd_hold),
      .font_ld_addr(font_ld_addr), .font_ld_data(font_ld_data), .font_ld_we(font_ld_we),
      .cg_record_restore(cg_record_restore), .setup_cfg(24'h763EF3),
      .cfg_ram_mib(cfg_ram_mib), .cfg_seed_en(cfg_seed_en), .cfg_seed_reload(cfg_seed_reload),
      .ank_rd_addr(crtc_ank_rd_addr), .ank_word(cg_ank_word),
      .v_font8(crtc_o_v_font8), .font8(crtc_o_font8),
      .jc_rd_bank(jc_rd_bank), .jc_rd_cell(crtc_jc_rd_cell),
      .jc_rd_word(crtc_jc_rd_word), .jc_rd_q(cg_jc_rd_q),
      .cg_ram_vid_addr(crtc_cg_ram_vid_addr), .cg_ram_vid_q(cg_cg_ram_vid_q),
      .tram_vid_q(crtc_tram_vid_q),
      .v_pitch(crtc_o_v_pitch), .v_col40(crtc_o_v_col40), .v_sad(o_v_sad),
      .wk_go(o_wk_go), .wk_k(o_wk_k), .wk_bank_in(o_wk_bank), .hdot(o_hdot),
      .wk_tr_read(cg_wk_tr_read), .wk_tr_addr(cg_wk_tr_addr), .dbg_wk_skips(dbg_wk_skips)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  assign io_dout =
      ((io_addr == 8'hA0) || (io_addr == 8'hA2)) ? gdc2_io_dout :
      ((io_addr == 8'hA1) || (io_addr == 8'hA3) ||
       (io_addr == 8'hA5) || (io_addr == 8'hA9)) ? cg_io_dout :
      crtc_io_dout;

  integer errors = 0, cases = 0;
  reg [7:0] value;

  // ==== CHECKS ====
  task automatic check(input [8*48-1:0] name, input [15:0] got, input [15:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH %0s: rtl=0x%04x np2kai=0x%04x", name, got, want);
        errors = errors + 1;
      end
      else $display("ok       %0s = 0x%04x", name, got);
    end
  endtask

  task automatic curd_row(input [8*48-1:0] name, input [7:0] e0, input [7:0] e1, input [7:0] e2,
                          input set_mask, input [7:0] m0, input [7:0] m1,
                          input [7:0] x0, input [7:0] x1, input [7:0] x2, input [7:0] x3, input [7:0] x4);
    reg [7:0] v;
    reg [39:0] got;
    begin
      write_io(8'hA2, 8'h49); write_io(8'hA0, e0); write_io(8'hA0, e1); write_io(8'hA0, e2);
      if (set_mask) begin write_io(8'hA2, 8'h4A); write_io(8'hA0, m0); write_io(8'hA0, m1); end
      write_io(8'hA2, 8'hE0);
      read_io(8'hA2, v); got[39:32] = v; read_io(8'hA2, v); got[31:24] = v;
      read_io(8'hA2, v); got[23:16] = v; read_io(8'hA2, v); got[15:8] = v;
      read_io(8'hA2, v); got[7:0] = v;
      check(name, {8'h00, got[39:32]}, {8'h00, x0});
      check(name, {8'h00, got[31:24]}, {8'h00, x1});
      check(name, {8'h00, got[23:16]}, {8'h00, x2});
      check(name, {8'h00, got[15:8]},  {8'h00, x3});
      check(name, {8'h00, got[7:0]},   {8'h00, x4});
    end
  endtask

  task automatic write_io(input [7:0] portnum, input [7:0] data);
    begin
      @(negedge clk_sys); io_addr = portnum; io_din = data; io_wr = 1;
      @(negedge clk_sys); io_wr = 0;
    end
  endtask

  task automatic read_io(input [7:0] portnum, output [7:0] data);
    begin
      @(negedge clk_sys); io_addr = portnum; io_rd = 1;
      @(negedge clk_sys); io_rd = 0;
      @(negedge clk_sys); #1 data = io_dout;
    end
  endtask

  initial begin
    repeat (8) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (4) @(negedge clk_sys);

    // ==== the six CRTC render registers 0x70..0x7A read back ================
    // As found on the Xe10 (docs/probes/RDBACK.TXT:82-87 `0070=00 0072=0F 0074=10 0076=00
    // 0078=00 007A=00`), each read is its own register; then a write stores five bits
    // (NP2kai crtc_o70 `dat &= 0x1f`, io/crtc.c:10-17), so six distinct bytes read back
    // at their own ports and 0xFF reads 0x1F.
    read_io(8'h70, value); check("crtc_70_as_found", {8'h00, value}, 16'h0000);
    read_io(8'h72, value); check("crtc_72_as_found", {8'h00, value}, 16'h000F);
    read_io(8'h74, value); check("crtc_74_as_found", {8'h00, value}, 16'h0010);
    read_io(8'h76, value); check("crtc_76_as_found", {8'h00, value}, 16'h0000);
    read_io(8'h78, value); check("crtc_78_as_found", {8'h00, value}, 16'h0000);
    read_io(8'h7A, value); check("crtc_7a_as_found", {8'h00, value}, 16'h0000);
    write_io(8'h70, 8'h01); write_io(8'h72, 8'h02); write_io(8'h74, 8'h03);
    write_io(8'h76, 8'h04); write_io(8'h78, 8'h05); write_io(8'h7A, 8'hE6);
    read_io(8'h70, value); check("crtc_70_roundtrip", {8'h00, value}, 16'h0001);
    read_io(8'h72, value); check("crtc_72_roundtrip", {8'h00, value}, 16'h0002);
    read_io(8'h74, value); check("crtc_74_roundtrip", {8'h00, value}, 16'h0003);
    read_io(8'h76, value); check("crtc_76_roundtrip", {8'h00, value}, 16'h0004);
    read_io(8'h78, value); check("crtc_78_roundtrip", {8'h00, value}, 16'h0005);
    read_io(8'h7A, value); check("crtc_7a_roundtrip_masked_5_bits", {8'h00, value}, 16'h0006);
    write_io(8'h70, 8'hFF);
    read_io(8'h70, value); check("crtc_70_ff_reads_1f", {8'h00, value}, 16'h001F);
    write_io(8'h70, 8'h00); write_io(8'h72, 8'h0F); write_io(8'h74, 8'h10);
    write_io(8'h76, 8'h00); write_io(8'h78, 8'h00); write_io(8'h7A, 8'h00);
    // docs/probes/KIT13-XE10-PECHO.TXT:38 `X PECHO P0070 af=00 w00=00 w1F=1F w20=00 w3F=1F wE0=00 wFF=1F`.
    write_io(8'h70, 8'h20); read_io(8'h70, value); check("crtc_70_20_reads_00", {8'h00, value}, 16'h0000);
    write_io(8'h70, 8'h3F); read_io(8'h70, value); check("crtc_70_3f_reads_1f", {8'h00, value}, 16'h001F);
    write_io(8'h70, 8'hE0); read_io(8'h70, value); check("crtc_70_e0_reads_00", {8'h00, value}, 16'h0000);

    // 0x64 reads 0x1F after the guest writes 0x1F (docs/probes/RDBACK.TXT:78 `0064=1F`; the
    // probe had written it first, so a latch and a constant both fit), not open bus.
    write_io(8'h64, 8'h1F);
    read_io(8'h64, value); check("port_64_as_found_1f", {8'h00, value}, 16'h001F);

    // ==== the graphics page latches 0xA4 (display) and 0xA6 (access) read back ====
    // As found 0 (docs/probes/RDBACK.TXT:100-101 `00A4=00 ... 00A6=00`); NP2kai io/gdc.c
    // gdc_ia4/gdc_ia6 return the display and access page latches, each at its own port.
    read_io(8'hA4, value); check("page_a4_as_found", {8'h00, value}, 16'h0000);
    read_io(8'hA6, value); check("page_a6_as_found", {8'h00, value}, 16'h0000);
    write_io(8'hA4, 8'h01);
    read_io(8'hA4, value); check("page_a4_display_set", {8'h00, value}, 16'h0001);
    read_io(8'hA6, value); check("page_a6_unmoved_by_a4", {8'h00, value}, 16'h0000);
    write_io(8'hA4, 8'h00); write_io(8'hA6, 8'h01);
    read_io(8'hA4, value); check("page_a4_unmoved_by_a6", {8'h00, value}, 16'h0000);
    read_io(8'hA6, value); check("page_a6_access_set", {8'h00, value}, 16'h0001);
    // docs/probes/KIT13-XE10-PECHO.TXT:32 `X PECHO P00A4 af=00 w00=00 w01=01 wFE=00 wFF=01 back=00`, :35 the same for 0xA6.
    write_io(8'hA4, 8'hFE); read_io(8'hA4, value); check("page_a4_fe_reads_00", {8'h00, value}, 16'h0000);
    write_io(8'hA4, 8'hFF); read_io(8'hA4, value); check("page_a4_ff_reads_01", {8'h00, value}, 16'h0001);
    write_io(8'hA6, 8'hFE); read_io(8'hA6, value); check("page_a6_fe_reads_00", {8'h00, value}, 16'h0000);
    write_io(8'hA6, 8'hFF); read_io(8'hA6, value); check("page_a6_ff_reads_01", {8'h00, value}, 16'h0001);
    write_io(8'hA4, 8'h00);
    write_io(8'hA6, 8'h00);

    // ==== P2: the text GDC's parameter read-back (0x62) ====================
    write_io(8'h62, 8'h49);
    write_io(8'h60, 8'h12);
    write_io(8'h60, 8'h34);
    write_io(8'h60, 8'h07);
    write_io(8'h62, 8'hE0);
    read_io(8'h62, value); check("csrr_byte0_ead_low",  {8'h00, value}, 16'h0012);
    read_io(8'h62, value); check("csrr_byte1_ead_high", {8'h00, value}, 16'h0034);
    read_io(8'h62, value); check("csrr_byte2_ead_hi2_masked", {8'h00, value}, 16'h0003);
    // The Xe10's master answers FF for the two bytes after the address (docs/probes/XUNI-XE10-GDCM.TXT:61 `d=24 03 00 FF FF`), where NP2kai queues 00 00.
    read_io(8'h62, value); check("csrr_byte3_ff", {8'h00, value}, 16'h00ff);
    read_io(8'h62, value); check("csrr_byte4_ff", {8'h00, value}, 16'h00ff);
    read_io(8'h62, value); check("queue_drained_is_ff", {8'h00, value}, 16'h00ff);

    write_io(8'h62, 8'hE0);
    read_io(8'h62, value); check("read_serves_the_head", {8'h00, value}, 16'h0012);
    read_io(8'h62, value); check("read_pops_the_next", {8'h00, value}, 16'h0034);

    write_io(8'h62, 8'h4B);
    write_io(8'h60, 8'h0F);
    write_io(8'h60, 8'hC0);
    write_io(8'h60, 8'h7B);
    // LPEN 0xC0 with no pen fitted: FF FF FF on the master (docs/probes/XUNI-XE10-GDCM.TXT:26-40); NP2kai answers 00s.
    write_io(8'h62, 8'hC0);
    read_io(8'h62, value); check("lpen_byte0", {8'h00, value}, 16'h00ff);
    read_io(8'h62, value); check("lpen_byte1", {8'h00, value}, 16'h00ff);
    read_io(8'h62, value); check("lpen_byte2", {8'h00, value}, 16'h00ff);
    read_io(8'h62, value); check("lpen_drained_is_ff", {8'h00, value}, 16'h00ff);

    // Any new command REPLACES the queue (NP2kai gdc_work's snd = indatas).
    write_io(8'h62, 8'hE0);
    write_io(8'h62, 8'h00);
    read_io(8'h62, value); check("new_command_replaces_the_queue", {8'h00, value}, 16'h00ff);

    // ==== P3: the graphics GDC's parameter read-back (0xA2) ===============
    // Empty 0xA2 is 0xFF, NOT the status byte (machine: `05 04 ff`).
    read_io(8'hA2, value); check("a2_empty_is_ff_not_status", {8'h00, value}, 16'h00ff);
    write_io(8'hA2, 8'h49);
    write_io(8'hA0, 8'hAB);
    write_io(8'hA0, 8'hCD);
    write_io(8'hA0, 8'h07);
    write_io(8'hA2, 8'hE0);
    read_io(8'hA2, value); check("slave_csrr_byte0", {8'h00, value}, 16'h00ab);
    read_io(8'hA2, value); check("slave_csrr_byte1", {8'h00, value}, 16'h00cd);
    // The Xe10's five CURD bytes (docs/probes/gdc-conformance/xe10-2.5MHz/GDCCURS.CSV
    // raw_curd; NP2kai's {CSRW0, CSRW1, CSRW2 & 3, 0, 0} is refuted): CSRW dAD 0 -> mask 0001.
    // Byte 2 bit 2 is the CSRW's EAD bit 18 (XAUTO2-XE10-GDCRUN.TXT:251, CSRW 7FFFE then -4 reads F7).
    read_io(8'hA2, value); check("slave_csrr_byte2_f0_or_ead18_16", {8'h00, value}, 16'h00f7);
    read_io(8'hA2, value); check("slave_csrr_byte3_mask_lo", {8'h00, value}, 16'h0001);
    read_io(8'hA2, value); check("slave_csrr_byte4_mask_hi", {8'h00, value}, 16'h0000);
    read_io(8'hA2, value); check("slave_queue_drained_is_ff", {8'h00, value}, 16'h00ff);
    curd_row("capture_FF-FF-F1-00-80", 8'hFF, 8'hFF, 8'hF1, 0, 8'h00, 8'h00, 8'hFF, 8'hFF, 8'hF1, 8'h00, 8'h80);
    curd_row("capture_FF-FF-F3-01-00", 8'hFF, 8'hFF, 8'h03, 0, 8'h00, 8'h00, 8'hFF, 8'hFF, 8'hF3, 8'h01, 8'h00);
    curd_row("capture_00-00-F0-00-04", 8'h00, 8'h00, 8'hA0, 0, 8'h00, 8'h00, 8'h00, 8'h00, 8'hF0, 8'h00, 8'h04);
    curd_row("capture_28-88-F8-FF-FF", 8'h28, 8'h88, 8'h08, 1, 8'hFF, 8'hFF, 8'h28, 8'h88, 8'hF8, 8'hFF, 8'hFF);
    // The slave's LPEN answers 00 00 F0 (docs/probes/XUNI-XE10-GDCM.TXT:26-40) whatever the
    // CSRFORM capture holds (and that capture's byte 0 is still the line step).
    write_io(8'hA2, 8'h4B);
    write_io(8'hA0, 8'h01);
    write_io(8'hA0, 8'h11);
    write_io(8'hA0, 8'h22);
    write_io(8'hA2, 8'hC0);
    read_io(8'hA2, value); check("slave_lpen_byte0", {8'h00, value}, 16'h0000);
    read_io(8'hA2, value); check("slave_lpen_byte1", {8'h00, value}, 16'h0000);
    read_io(8'hA2, value); check("slave_lpen_byte2", {8'h00, value}, 16'h00f0);
    read_io(8'hA2, value); check("slave_lpen_drained_is_ff", {8'h00, value}, 16'h00ff);
    // Verify CSRFORM byte 0 = 1 (lr=2 line repeat) took effect on public gfx_line_addr.
    begin : slave_lr_check
      integer f;
      for (f = 0; f < 2; f = f + 1) begin
        while (o_frame_end) @(negedge clk_sys);
        while (!o_frame_end) @(negedge clk_sys);
      end
      wait (o_vline == 10'd438); @(negedge clk_sys);
      check("slave_csrform_lr_line0", gfx_line_addr, 16'h0000);
      wait (o_vline == 10'd439); @(negedge clk_sys);
      check("slave_csrform_lr_line1_repeat", gfx_line_addr, 16'h0000);
      wait (o_vline == 10'd0);   @(negedge clk_sys);
      check("slave_csrform_lr_line2_step", gfx_line_addr, 16'h0050);
    end
    write_io(8'hA2, 8'h4B); write_io(8'hA0, 8'h00);

    // ==== 0xA0 status bit 0: read-back data available =====================
    // NP2kai gdc_ia0: `if (gdc.s.snd) ret |= 0x01;` (io/gdc.c:764-765) - bit 0
    // is set while the 0xA2 queue holds bytes and clears when it drains. A
    // status read of 0xA0 does NOT pop (only 0xA2 does), so the flag is pollable.
    read_io(8'hA0, value); check("a0_status_bit0_empty_queue", {15'h0, value[0]}, 16'h0000);
    // BIT 2 (FIFO empty) follows the same queue. The Xe10 captured the slave status as 0x04 before
    // arming a read-back and 0x01 after (docs/probes/RDBACK.TXT:172 `00A0 status before arm = 04 ;
    // after 0xE0 arm = 01`, and :173 `after 0xC0 arm = 01`): bit 2 CLEARS while data is queued.
    check("a0_status_bit2_empty_queue_set", {15'h0, value[2]}, 16'h0001);
    write_io(8'hA2, 8'hE0);
    read_io(8'hA0, value); check("a0_status_bit0_five_queued", {15'h0, value[0]}, 16'h0001);
    check("a0_status_bit2_queued_clear", {15'h0, value[2]}, 16'h0000);
    read_io(8'hA2, value);
    read_io(8'hA0, value); check("a0_status_bit0_four_left", {15'h0, value[0]}, 16'h0001);
    read_io(8'hA2, value);
    read_io(8'hA2, value);
    read_io(8'hA2, value);
    read_io(8'hA0, value); check("a0_status_bit0_one_left", {15'h0, value[0]}, 16'h0001);
    read_io(8'hA2, value);
    read_io(8'hA0, value); check("a0_status_bit0_drained", {15'h0, value[0]}, 16'h0000);
    check("a0_status_bit2_drained_set", {15'h0, value[2]}, 16'h0001);

    // ==== P6: 0x6A reads 00 whatever MODE FF2 holds (KIT1-XE10-PEGCRD.TXT) ====
    write_io(8'h6A, 8'h02);
    read_io(8'h6A, value); check("mode2_6a_reads_00", {8'h00, value}, 16'h0000);
    write_io(8'h6A, 8'h03);
    read_io(8'h6A, value); check("mode2_6a_00_after_num1_on", {8'h00, value}, 16'h0000);
    write_io(8'h6A, 8'h01);       // num 0 ON: 16 colours (the capture's `9A0_04=01` row)
    read_io(8'h6A, value); check("mode2_6a_00_in_16_colours", {8'h00, value}, 16'h0000);
    write_io(8'h6A, 8'h07);
    write_io(8'h6A, 8'h21);       // num 0x10 ON: 256 colours (the capture's `9A0_0A=01` row)
    read_io(8'h6A, value); check("mode2_6a_00_in_256_colours", {8'h00, value}, 16'h0000);
    write_io(8'h6A, 8'h20);
    write_io(8'h6A, 8'h06);
    write_io(8'h6A, 8'h02);
    read_io(8'h6A, value); check("mode2_6a_00_after_num1_off", {8'h00, value}, 16'h0000);
    // ==== the 16-colour analogue palette reads back the LOW NIBBLE ==========
    // docs/probes/PEGCRD-XE10.TXT (the measured Xe10, 16-colour analogue mode, 0x9A0 index 0x04
    // read 1): `16  ENTRY=02 WROTE_R=FF G=00 B=7F READ_R=0F G=00 B=0F` - the upper four bits of
    // 0xAA/0xAC/0xAE read 0. NP2kai io/gdc.c gdc_iaa/iac/iae answers the whole byte; the capture
    // outranks it (recorded divergence). ENTRY=5A and A5 index the 16-entry table as 0x0A / 0x05.
    begin : pal16_capture
      reg [7:0] e [0:5];  reg [7:0] wr [0:5]; reg [7:0] wg [0:5]; reg [7:0] wb [0:5];
      reg [7:0] rr [0:5]; reg [7:0] rg [0:5]; reg [7:0] rb [0:5];
      integer k;
      e[0]=8'h00; wr[0]=8'h00; wg[0]=8'h00; wb[0]=8'h00; rr[0]=8'h00; rg[0]=8'h00; rb[0]=8'h00;
      e[1]=8'h01; wr[1]=8'h12; wg[1]=8'h34; wb[1]=8'h56; rr[1]=8'h02; rg[1]=8'h04; rb[1]=8'h06;
      e[2]=8'h02; wr[2]=8'hFF; wg[2]=8'h00; wb[2]=8'h7F; rr[2]=8'h0F; rg[2]=8'h00; rb[2]=8'h0F;
      e[3]=8'h0B; wr[3]=8'h5A; wg[3]=8'hA5; wb[3]=8'h3C; rr[3]=8'h0A; rg[3]=8'h05; rb[3]=8'h0C;
      e[4]=8'h5A; wr[4]=8'h11; wg[4]=8'h22; wb[4]=8'h33; rr[4]=8'h01; rg[4]=8'h02; rb[4]=8'h03;
      e[5]=8'hA5; wr[5]=8'h44; wg[5]=8'h55; wb[5]=8'h66; rr[5]=8'h04; rg[5]=8'h05; rb[5]=8'h06;
      for (k = 0; k < 6; k = k + 1) begin
        write_io(8'hA8, e[k]);
        write_io(8'hAA, wg[k]); write_io(8'hAC, wr[k]); write_io(8'hAE, wb[k]);
        read_io(8'hAA, value); check("pal16_cap_g", {8'h00, value}, {8'h00, rg[k]});
        read_io(8'hAC, value); check("pal16_cap_r", {8'h00, value}, {8'h00, rr[k]});
        read_io(8'hAE, value); check("pal16_cap_b", {8'h00, value}, {8'h00, rb[k]});
      end
      write_io(8'hA8, 8'h0A);
      read_io(8'hAC, value); check("pal16_cap_5A_is_0A", {8'h00, value}, 16'h0001);
      write_io(8'hA8, 8'h05);
      read_io(8'hAA, value); check("pal16_cap_A5_is_05", {8'h00, value}, 16'h0005);
    end
    // ==== the 16-colour 0xA8 index reads back its low four bits ===
    // docs/probes/XAUTO2-XE10-GDCM.TXT:53 `X GDCM A8 A16 was=0F a8=0B` (0xAB written); NP2kai
    // io/gdc.c:841 and :913-919 keep and return the whole byte.
    write_io(8'hA8, 8'hAB);
    read_io(8'hA8, value); check("palette_index_16_low_nibble", {8'h00, value}, 16'h000b);
    write_io(8'hA8, 8'h15);
    write_io(8'hAA, 8'h77);
    write_io(8'hA8, 8'h05);
    write_io(8'hAA, 8'h33);
    read_io(8'hAA, value); check("entry5_own_byte", {8'h00, value}, 16'h0003);
    write_io(8'hA8, 8'h15);
    read_io(8'hAA, value); check("palnum15_masks_to_entry5", {8'h00, value}, 16'h0003);
    // The DAC index stays palnum & 15 (io/gdc.c:862 gdc_setanalogpal).
    if (pal_wr_idx !== 4'd5) begin
      $display("MISMATCH display index: rtl=0x%02x np2kai=0x05 (gdc.c:862 palnum & 15)",
               pal_wr_idx);
      errors = errors + 1;
    end

    write_io(8'hA8, 8'h12);
    read_io(8'hAC, value); check("palnum12_masks_to_entry2_r", {8'h00, value}, 16'h000F);

    // The 8-colour digital readback is unchanged and stays. 0xA8 in digital
    // mode is degpal[3] both ways (io/gdc.c:844 gdc_setdegpalpack(3, dat),
    // :919 return gdc.degpal[3]).
    write_io(8'h6A, 8'h00);
    write_io(8'hA8, 8'h37);
    read_io(8'hA8, value); check("digital_palette_a8_full_byte", {8'h00, value}, 16'h0037);
    read_io(8'hAA, value); check("digital_palette_g", {8'h00, value}, 16'h0015);

    // ==== the MACHINE's digital palette read-back: MASKED with 0x77 =========
    // probes/RDBACK.TXT:147 states the run's mode ("mode bytes (0068 FF1, 006A
    // FF2) = 18 00": FF1 0x18, FF2 0x00, i.e. DIGITAL), and the round-trip
    // block at :148-151 reads:
    //     00A8 before=37 wrote=AB after=23 back=37
    //     00AA before=15 wrote=FF after=77 back=15
    //     00AC before=26 wrote=FF after=77 back=26
    //     00AE before=04 wrote=FF after=77 back=04
    // 0xAB & 0x77 = 0x23 and 0xFF & 0x77 = 0x77, so the machine masks every one
    // of the four ports with 0x77 (bits 0-2 + 4-6; bit 3 is undefined, bit 7
    // unused) where that byte was written with the bit set. Both software models
    // return the raw byte (NP2kai gdc_ia8/iaa/iac/iae, io/gdc.c:913-954), so the
    // capture is the SOLE source for the mask. The 0x6A write above leaves this
    // bench in digital mode, which is the mode the capture ran in.
    // [source: docs/probes/RDBACK.TXT:147-151, a real PC-9821Xe10]
    write_io(8'hA8, 8'hAB);
    read_io(8'hA8, value); check("digital_a8_write_ab_reads_23", {8'h00, value}, 16'h0023);
    write_io(8'hAA, 8'hFF);
    read_io(8'hAA, value); check("digital_aa_write_ff_reads_77", {8'h00, value}, 16'h0077);
    write_io(8'hAC, 8'hFF);
    read_io(8'hAC, value); check("digital_ac_write_ff_reads_77", {8'h00, value}, 16'h0077);
    write_io(8'hAE, 8'hFF);
    read_io(8'hAE, value); check("digital_ae_write_ff_reads_77", {8'h00, value}, 16'h0077);
    write_io(8'hA8, 8'hF3);
    read_io(8'hA8, value); check("digital_a8_write_f3_reads_73", {8'h00, value}, 16'h0073);
    write_io(8'hA8, 8'h37); write_io(8'hAA, 8'h15);
    write_io(8'hAC, 8'h26); write_io(8'hAE, 8'h04);
    read_io(8'hA8, value); check("digital_a8_asfound_37", {8'h00, value}, 16'h0037);
    read_io(8'hAA, value); check("digital_aa_asfound_15", {8'h00, value}, 16'h0015);
    read_io(8'hAC, value); check("digital_ac_asfound_26", {8'h00, value}, 16'h0026);
    read_io(8'hAE, value); check("digital_ae_asfound_04", {8'h00, value}, 16'h0004);

    read_io(8'h7C, value); check("grcg_7c_byte_read_is_ff", {8'h00, value}, 16'h00ff);

    // ==== the CG code/line registers READ BACK their latches ================
    // The machine's own read-only scans drive a byte at 0xA1/0xA3/0xA5 - PORTS.TXT's
    // tab_latches reads `00A1=2F 00A3=57 00A5=0F` (with the genuinely open 0xA7/0xAB/0xAD/
    // 0xAF beside them all FF), repeated in VRAM.TXT / MEMSW.TXT / PIT-fixed.TXT /
    // PITPH.TXT / RDBACK.TXT / WIPE-rerun.TXT. The bytes are the latches the firmware
    // selected (code 0x2F57, line 0x0F), so a write-then-read must round-trip them; 0xFF
    // was NP2kai's cgromia1 answer (a read handler only at index 4) and NP2kai is the
    // weaker reference. [source: docs/probes/PORTS.TXT, a real PC-9821Xe10]
    write_io(8'hA1, 8'h2F);
    write_io(8'hA3, 8'h57);
    write_io(8'hA5, 8'h0F);
    read_io(8'hA1, value); check("cg_code_high_reads_latch", {8'h00, value}, 16'h002f);
    read_io(8'hA3, value); check("cg_code_low_reads_latch",  {8'h00, value}, 16'h0057);
    read_io(8'hA5, value); check("cg_line_reads_latch",      {8'h00, value}, 16'h000f);
    write_io(8'hA1, 8'h12); write_io(8'hA3, 8'h34); write_io(8'hA5, 8'h15);
    read_io(8'hA1, value); check("cg_code_high_second_value", {8'h00, value}, 16'h0012);
    read_io(8'hA3, value); check("cg_code_low_second_value",  {8'h00, value}, 16'h0034);
    read_io(8'hA5, value); check("cg_line_second_value",      {8'h00, value}, 16'h0015);

    // ==== THE PEGC 256-COLOUR READ MIRROR ====
    // In 256-colour mode the mirror is 256 entries at the UNMASKED 8-bit index
    // with FULL-byte channels, read back verbatim (NP2kai anareg[16*3 +
    // palnum*4 + c], io/gdc.c:852-904 writes and :922-954 reads), as the Xe10
    // does (docs/probes/PEGCRD-XE10.TXT:13-18). The mode is entered exactly as the
    // ITF's phase-2 block does it (BANK4@0x1434-0x144C: 0x6A 07/21/06 around the select).
    write_io(8'h6A, 8'h07);
    write_io(8'h6A, 8'h21);
    write_io(8'h6A, 8'h06);
    write_io(8'hA8, 8'hAB);
    write_io(8'hAA, 8'hF1);
    write_io(8'hAC, 8'hE2);
    write_io(8'hAE, 8'hD3);
    read_io(8'hAA, value); check("pegc_pal_g_full_byte", {8'h00, value}, 16'h00f1);
    read_io(8'hAC, value); check("pegc_pal_r_full_byte", {8'h00, value}, 16'h00e2);
    read_io(8'hAE, value); check("pegc_pal_b_full_byte", {8'h00, value}, 16'h00d3);
    read_io(8'hA8, value); check("pegc_pal_index_roundtrip", {8'h00, value}, 16'h00ab);
    write_io(8'hA8, 8'h15);
    write_io(8'hAA, 8'h55);
    write_io(8'hA8, 8'h05);
    write_io(8'hAA, 8'h66);
    write_io(8'hA8, 8'h15);
    read_io(8'hAA, value); check("pegc_pal_unmasked_index_15", {8'h00, value}, 16'h0055);
    write_io(8'hA8, 8'h05);
    read_io(8'hAA, value); check("pegc_pal_unmasked_index_05", {8'h00, value}, 16'h0066);
    begin : xe10_rows   // {index, R, G, B}: PEGCRD-XE10.TXT:13-18, `256 ENTRY=01 WROTE_R=12 G=34 B=56 READ_R=12 G=34 B=56`
      reg [31:0] row [0:5];
      row[0] = 32'h00_00_00_00; row[1] = 32'h01_12_34_56; row[2] = 32'h02_FF_00_7F;
      row[3] = 32'h0B_5A_A5_3C; row[4] = 32'h5A_11_22_33; row[5] = 32'hA5_44_55_66;
      for (integer r = 0; r < 6; r = r + 1) begin
        write_io(8'hA8, row[r][31:24]);
        write_io(8'hAC, row[r][23:16]); write_io(8'hAA, row[r][15:8]); write_io(8'hAE, row[r][7:0]);
      end
      for (integer r = 0; r < 6; r = r + 1) begin
        write_io(8'hA8, row[r][31:24]);
        read_io(8'hAC, value); check("pegc_pal_xe10_r", {8'h00, value}, {8'h00, row[r][23:16]});
        read_io(8'hAA, value); check("pegc_pal_xe10_g", {8'h00, value}, {8'h00, row[r][15:8]});
        read_io(8'hAE, value); check("pegc_pal_xe10_b", {8'h00, value}, {8'h00, row[r][7:0]});
      end
    end
    // A never-written entry reads 0x00 (NP2kai's zeroed anareg) - not the
    // 16-colour power-on table and not another entry's bytes.
    write_io(8'hA8, 8'h2B);
    read_io(8'hAA, value); check("pegc_pal_unwritten_is_zero", {8'h00, value}, 16'h0000);
    write_io(8'h6A, 8'h07);
    write_io(8'h6A, 8'h20);
    write_io(8'h6A, 8'h01);
    write_io(8'h6A, 8'h06);
    write_io(8'hA8, 8'h05);
    read_io(8'hAA, value); check("sixteen_colour_mirror_unchanged", {8'h00, value}, 16'h0003);

    // ==== A COMMAND ABORTS AN UNFINISHED SYNC BLOCK (both GDCs) ==============
    // NP2kai gdc_work's command branch reloads `item->ptr = gdc_cmd[data].pos;
    // item->rcv = gdc_cmd[data].outdatas;` for EVERY command byte (io/gdc.c), so a
    // SYNC (0x0E/0x0F) cut short by the next command stops taking parameters and the
    // new command's bytes land in ITS block. The pre-fix RTL kept the SYNC capture
    // armed across the command: the CSRW bytes below were eaten as SYNC bytes 2-4 (the
    // master's raster geometry, the slave's graphics window) and CSRR answered the old
    // cursor. [source: NP2kai io/gdc.c gdc_work]
    write_io(8'h62, 8'h0F);
    write_io(8'h60, 8'h10);
    write_io(8'h60, 8'h4E);
    write_io(8'h62, 8'h49);
    write_io(8'h60, 8'h56);
    write_io(8'h60, 8'h78);
    write_io(8'h60, 8'h01);
    write_io(8'h62, 8'hE0);
    read_io(8'h62, value); check("sync_abort_master_csrw_lo", {8'h00, value}, 16'h0056);
    read_io(8'h62, value); check("sync_abort_master_csrw_hi", {8'h00, value}, 16'h0078);
    read_io(8'h62, value); check("sync_abort_master_csrw_b2", {8'h00, value}, 16'h0001);
    begin : sync_abort_geom_check
      integer f;
      for (f = 0; f < 2; f = f + 1) begin
        while (o_frame_end) @(negedge clk_sys);
        while (!o_frame_end) @(negedge clk_sys);
      end
      @(negedge clk_sys);
    end
    check("sync_abort_master_htotal_kept", {6'd0, o_htotal}, 16'd848);
    check("sync_abort_master_vtotal_kept", {6'd0, o_vtotal}, 16'd440);
    check("sync_abort_master_vbp_kept",    {10'd0, o_vbp},   16'd25);
    write_io(8'hA2, 8'h0F);
    write_io(8'hA0, 8'h06);
    write_io(8'hA0, 8'h26);
    write_io(8'hA2, 8'h49);
    write_io(8'hA0, 8'h9A);
    write_io(8'hA0, 8'hBC);
    write_io(8'hA0, 8'h02);
    // Five more bytes after the CSRW: on the pre-fix tree these complete the stale
    // SYNC capture and land in the graphics window (AL/VBP).
    write_io(8'hA2, 8'h4A);
    write_io(8'hA0, 8'h11);
    write_io(8'hA0, 8'h22);
    write_io(8'hA2, 8'h47);
    write_io(8'hA0, 8'h98); // would overwrite SYNC byte 7 (VBP=38) if SYNC were not aborted
    write_io(8'hA2, 8'h47);
    write_io(8'hA0, 8'h28); // restore PITCH 40
    write_io(8'hA2, 8'hE0);
    read_io(8'hA2, value); check("sync_abort_slave_csrw_lo", {8'h00, value}, 16'h009a);
    read_io(8'hA2, value); check("sync_abort_slave_csrw_hi", {8'h00, value}, 16'h00bc);
    read_io(8'hA2, value); check("sync_abort_slave_csrw_b2", {8'h00, value}, 16'h00f2);
    read_io(8'hA2, value); check("sync_abort_slave_mask_lo", {8'h00, value}, 16'h0011);
    read_io(8'hA2, value); check("sync_abort_slave_mask_hi", {8'h00, value}, 16'h0022);
    begin : sync_abort_slave_win_check
      integer f;
      for (f = 0; f < 2; f = f + 1) begin
        while (o_frame_end) @(negedge clk_sys);
        while (!o_frame_end) @(negedge clk_sys);
      end
      wait (o_vline == 10'd0);   @(negedge clk_sys);
      check("sync_abort_slave_win_line0_on",    {15'd0, gfx_win_off}, 16'h0000);
      wait (o_vline == 10'd399); @(negedge clk_sys);
      check("sync_abort_slave_win_line399_on",  {15'd0, gfx_win_off}, 16'h0000);
      wait (o_vline == 10'd400); @(negedge clk_sys);
      check("sync_abort_slave_win_line400_off", {15'd0, gfx_win_off}, 16'h0001);
    end

    // ==== FF2 dat 0x40/0x41 is NOT write-protected; 0x80/0x81 is separate ===
    // Real Xe10 captures (docs/probes/LNX-XE10-P6AEXT.TXT C40_TSFT_WREN0/1 and
    // C80_TSFT2_WREN0/1; docs/probes/LNX-XE10-P6AQ20.TXT QEXT_C80_81): 0x40/0x41
    // sets/clears mode2_textshift (0x9A0 query index 5, gdc_ff2_state[6]) with
    // mode2_wren clear, whereas 0x80/0x81 does NOT alias index 5 (it controls
    // 0x9A0 index 0x20, gdc_ff2_ext[0]). NP2kai gdc_o6a aliases both to index 5;
    // real Xe10 hardware wins.
    write_io(8'h6A, 8'h06);
    write_io(8'h6A, 8'h41);
    check("ff2_plazma_set_unprotected", {15'h0, gdc_ff2_state[6]}, 16'h0001);
    write_io(8'h6A, 8'h80);
    check("ff2_plazma_untouched_by_80", {15'h0, gdc_ff2_state[6]}, 16'h0001);
    write_io(8'h6A, 8'h40);
    check("ff2_plazma_clear_via_40", {15'h0, gdc_ff2_state[6]}, 16'h0000);
    write_io(8'h6A, 8'h81);
    check("ff2_plazma_untouched_by_81", {15'h0, gdc_ff2_state[6]}, 16'h0000);

    // ==== VERDICT ====
    $display("NOTE readback_gdc: %0d cases, %0d mismatched, sim %0t", cases, errors, $time);
    if (errors == 0) begin
      $display("TB_PC9821_READBACK_GDC: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_READBACK_GDC: FAIL (%0d of %0d cases)", errors, cases);
  end

  initial begin
    #800_000_000;
    $fatal(1, "TB_PC9821_READBACK_GDC: TIMEOUT");
  end

endmodule
