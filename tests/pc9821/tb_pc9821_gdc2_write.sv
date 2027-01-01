`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The graphics GDC's WRITE command executes against the ITF's own GVRAM pattern test: the exact BANK4@0xFA70F stream (GRCG TDW tiles 0x33/0x55, VECTW then CSRW 00 40 08, WRITE FF FF) reads back the tile words 0x3333 at 0xA8000 and 0x5555 at 0xB0000 exactly as the Xe10 does - the test that SETS BIOS work-area 0000:054D bit 6, the FLAMEZAP boot check - and with the GRCG never armed those tile words are ABSENT, so the bit becomes correct because the test genuinely passes and never because it is forced. The write's data path is the machine's own WDAT_WORD/GDCWG rows: the uPD7220's internal bit order lands per-byte bit-reversed in CPU VRAM (GDCCURS's MASK_0001 reads expected-cpu=0080), CURS.WG - bit 3 of CSRW's third byte - selects the WDAT word directly or the 7220's bit-0 replication of it, and a walk that carries or borrows through EAD bit 19 leaves it alone while CSRR byte 2 shows the bit (docs/probes/KIT14-XE10-CSRWG.TXT W1_00_D6_W, W0_7FFFF_D2_W; FAIL-FIRST: the core took WG from the walked bit and wrote FFFF and C3 3C the other way round), and the four ROPs paint the mask bits with the pattern exactly as the STRICT capture rows say (W_0_FFFF_0000_0001 lands FF7F, W_2_FFFF_0001_A55A lands 5AA5, which refutes NP2kai gdcsub_write's clear formula; the capture wins) - fifteen capture vectors replayed byte for byte. Multi-unit draws walk ONE DOT along the VECTW direction per unit and advance the cursor, exactly WDAT_STEP's observed pixels (dir 0 paints word 0x0800 and leaves the cursor at 0x0828 = +40 words, dir 1 paints (0x0800,D7) and (0x0828,D8), dir 2 paints D7 then D8 inside word 0x0800, dir 3 paints (0x0800,D7) and (0x07D8,D8); directions 4-7 and the three-unit draws replay the same capture's STEP_DC01_D4..D7 and STEP_DC02_D1..D7 rows), with the cursor write-back readable over CSRR's first two bytes (the raw_curd EAD the machine reports); a second draw queued while the first walks lands its own capture outcome and nothing is dropped, and three WRITEs chained with no CSRW between them while the first still walks run in order on the cursor each one leaves (one 48-row dir-0 column from word 0x0800, every word 0x0001 as WDAT_STEP's rows paint it) with a CURD written behind them answering the advanced cursor 0x8F80, as the uPD7220's FIFO and NP2kai gdc_work's in-order execution (io/gdc.c:347-349) do. The GRCG-RMW and EGC routes carry each unit as ONE store visit on the GVRAM port share - the route latched per draw exactly as NP2kai's gdcpset_prepare latches its pset functions (io/gdc_pset.c:117-137) - and are checked DIFFERENTIALLY against the CPU path's own store of the same word, so no expected pixel is ever derived from this repo's RTL. Two-unit draws replay the Xe10's GDCADDR ADDR_BOUNDARY and ADDR_PITCH_CARRY rows (docs/probes/gdc-conformance/xe10-2.5MHz/GDCADDR.CSV): a full MASK FFFF stays FFFF along x with the EAD stepping a whole word per unit (BND_04000_D2 paints B:0000 and B:0001), the walk carries and borrows into the plane bits (BND_03FFF_D2 paints E:3FFF then B:0000 and ends at 04001; BND_03FFF_D6, BND_04000_D6, BND_07FFF_D2/D6, BND_0BFFF_D2, BND_0C000_D6, BND_0FFFF_D2 and BND_10000_D6 likewise), and the y step is the PITCH command's value at 2.5 MHz (VP_001, VP_039, VP_040, VP_041, VP_080 and VP_255, dir 0 and 4: VP_039_D0 paints E:3FF0 then B:0017 and ends at 0403E) - each row's two painted words, a word the plane-local or PITCH-40 walk would paint instead left clear, and the CSRR EAD, byte 2 and MASK read back as the row's curd column, byte 2's low bits carrying and borrowing with the EAD past bit 15 (all 22 ADDR_BOUNDARY rows: BND_0FFFF_D2 reads F1, BND_1FFFF_D2 F2, BND_3FFFF_D2 F4, BND_3FFFF_D6 F3). Three parameter pairs under one WDAT are three draws on the advancing cursor (GDCWDAT WDAT_STREAM_3: R:0800..0803 read FFFF/0000/FFFF/0000, CURD 08803, MASK FFFF). The XAUTO GDCRUN EAD rows (docs/probes/XAUTO2-XE10-GDCRUN.TXT, four WDAT units after a raw CSRW) pin a 20-bit walk: EAD bit 19 carries and borrows into CSRR byte 2 bit 3 (EAD00001_D6 reads FD-FF-FF, EAD7FFFE_D2 02-00-F8) and CSRW byte 2 bit 2 loads EAD bit 18 (EAD7FFFE_D6 reads FA-FF-F7). It does not cover the FIFO/drawing-busy timing (the conformance capture's FIFO_TURN/STATE rows), the 5 MHz drawing step, a streamed byte-width WDAT, or the FIGD/line/rect/arc command space. Kit 15's GGRCG2 WDAT rows: a CLEAR WDAT under the GRCG's RMW leaves every plane, as a CLEAR figure does, while TDW, COMPLEMENT and REPLACE paint the tile (FAIL-FIRST: the core painted the tile under CLEAR). Kit 15's CSRWG2 rows: a CSRW with WG set loads mask 0001 whatever dAD says, and a figure started under WG steps whole words on that mask (FAIL-FIRST: the core loaded the dAD mask and rotated it).

module tb_pc9821_gdc2_write;
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;

  reg rst_n_sys = 0;
  reg io_wr = 0, io_rd = 0;
  reg [7:0] io_addr = 0, io_din = 0;
  wire [7:0] io_dout;
  wire [15:0] gfx_line_addr;
  wire gfx_disp;

  reg grcg_we = 0;
  reg [7:0] grcg_addr = 0, grcg_din = 0;
  wire grcg_expand;

  reg        egc_mem_gate_b = 0;
  wire [15:0] egc_access_v = 16'h0000;
  wire [15:0] egc_fgbg_v   = 16'h0000;
  wire [15:0] egc_ope_v    = 16'h0000;
  wire [15:0] egc_fg_v     = 16'hFFFF;
  wire [15:0] egc_mask_v   = 16'hFFFF;
  wire [15:0] egc_bg_v     = 16'h0000;
  wire [15:0] egc_sft_v    = 16'h0000;
  wire [15:0] egc_leng_v   = 16'hFFFF;
  wire       egc_shift_we_v = 1'b0;

  reg  [1:0]  win_plane = 0;
  reg  [14:0] win_offset = 0;
  reg  [31:0] cpu_din = 0;
  reg  [3:0]  cpu_be = 0;
  reg         cpu_valid = 0, cpu_write = 0, cpu_line_read = 0;
  wire [31:0] cpu_dout;
  wire [31:0] cpu_line_word;
  wire        cpu_ready, cpu_resp_valid, cpu_line_word_valid;

  wire        gdc_mem_valid, gdc_mem_ready, gdc_mem_write;
  wire        gdc_mem_route_egc, gdc_mem_route_grcg, gdc_mem_page;
  wire [1:0]  gdc_mem_plane;
  wire [14:0] gdc_mem_offset;
  wire [31:0] gdc_mem_din, gdc_mem_rdata;
  wire [3:0]  gdc_mem_be;
  wire        gdc_mem_resp;

  integer errors = 0;
  integer checks = 0;

  // ==== DUT ====
  pc9821_gdc2 #(.SYS_CLOCK_HZ(50_000_000)) dut_gdc2 (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din),
      .io_dout(io_dout),
      .vline(10'd0), .vtotal(10'd0), .m_vbp(6'd25), .display_page(1'b0),
      .stat_blank(1'b0), .stat_vsync(1'b0),
      .egc_mem_gate(egc_mem_gate_b), .grcg_cg_gate(grcg_expand),
      .access_page(1'b0),
      .mem_valid(gdc_mem_valid), .mem_ready(gdc_mem_ready),
      .mem_write(gdc_mem_write),
      .mem_route_egc(gdc_mem_route_egc), .mem_route_grcg(gdc_mem_route_grcg),
      .mem_page(gdc_mem_page), .mem_plane(gdc_mem_plane),
      .mem_offset(gdc_mem_offset), .mem_din(gdc_mem_din), .mem_be(gdc_mem_be),
      .mem_resp(gdc_mem_resp), .mem_rdata(gdc_mem_rdata),
      .gfx_line_addr(gfx_line_addr), .gfx_disp(gfx_disp), .pegc_256(1'b0), .gdc_5m(1'b0)
  );

  pc9821_gvram_dut dut (
      .clk(clk_sys), .reset(!rst_n_sys),
      .access_page(1'b0),
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_line_read(cpu_line_read),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write),
      .cpu_dout(cpu_dout), .cpu_line_word(cpu_line_word),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .cpu_line_word_valid(cpu_line_word_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .grcg_expand(grcg_expand),
      .egc_gate(egc_mem_gate_b),
      .egc_access(egc_access_v), .egc_fgbg(egc_fgbg_v), .egc_ope(egc_ope_v),
      .egc_fg(egc_fg_v), .egc_mask(egc_mask_v), .egc_bg(egc_bg_v),
      .egc_sft(egc_sft_v), .egc_leng(egc_leng_v), .egc_shift_we(egc_shift_we_v),
      .gdc_mem_valid(gdc_mem_valid), .gdc_mem_ready(gdc_mem_ready),
      .gdc_mem_write(gdc_mem_write),
      .gdc_mem_route_egc(gdc_mem_route_egc), .gdc_mem_route_grcg(gdc_mem_route_grcg),
      .gdc_mem_page(gdc_mem_page), .gdc_mem_plane(gdc_mem_plane),
      .gdc_mem_offset(gdc_mem_offset), .gdc_mem_din(gdc_mem_din),
      .gdc_mem_be(gdc_mem_be),
      .gdc_mem_resp(gdc_mem_resp), .gdc_mem_rdata(gdc_mem_rdata),
      .scan_enable(1'b0), .scan_line_tick(1'b0), .scan_page(1'b0),
      .scan_line_base(15'd0), .gfx_odd_line(1'b0),
      .line_rd_addr(7'd0), .line_rd_sel(1'b0)
  );

  // ==== STIMULUS ====
  task automatic fail(input [1023:0] what);
    begin
      $display("FAIL: %0s @ %0t", what, $time);
      errors = errors + 1;
    end
  endtask

  task automatic check16(input [15:0] got, input [15:0] exp, input [1023:0] what);
    begin
      checks = checks + 1;
      if (got !== exp) begin
        $display("MISMATCH %0s: got %04x expected %04x @ %0t", what, got, exp, $time);
        errors = errors + 1;
      end
    end
  endtask

  task automatic io_a2(input [7:0] b);
    begin
      @(negedge clk_sys);
      io_addr = 8'hA2; io_din = b; io_wr = 1'b1;
      @(negedge clk_sys);
      io_wr = 1'b0;
      @(negedge clk_sys);
    end
  endtask
  task automatic io_a0(input [7:0] b);
    begin
      @(negedge clk_sys);
      io_addr = 8'hA0; io_din = b; io_wr = 1'b1;
      @(negedge clk_sys);
      io_wr = 1'b0;
      @(negedge clk_sys);
    end
  endtask
  task automatic grcg_wr(input [7:0] a, input [7:0] d);
    begin
      @(negedge clk_sys);
      grcg_addr = a; grcg_din = d; grcg_we = 1'b1;
      @(negedge clk_sys);
      grcg_we = 1'b0;
      @(negedge clk_sys);
    end
  endtask

  task automatic cpu_wr_word(input [1:0] plane, input [14:0] off, input [15:0] data);
    begin
      @(negedge clk_sys);
      win_plane = plane; win_offset = off;
      cpu_be   = off[1] ? 4'b1100 : 4'b0011;
      cpu_din  = off[1] ? {data, 16'h0000} : {16'h0000, data};
      cpu_write = 1'b1; cpu_valid = 1'b1;
      @(negedge clk_sys);
      while (cpu_ready !== 1'b1) @(negedge clk_sys);
      cpu_valid = 1'b0; cpu_write = 1'b0;
      @(negedge clk_sys);
    end
  endtask
  task automatic cpu_rd_word(input [1:0] plane, input [14:0] off, output [15:0] data);
    begin
      @(negedge clk_sys);
      win_plane = plane; win_offset = off;
      cpu_be   = off[1] ? 4'b1100 : 4'b0011;
      cpu_din  = 32'd0;
      cpu_write = 1'b0; cpu_valid = 1'b1;
      @(negedge clk_sys);
      while (cpu_ready !== 1'b1) @(negedge clk_sys);
      cpu_valid = 1'b0;
      @(negedge clk_sys);
      while (cpu_resp_valid !== 1'b1) @(negedge clk_sys);
      data = off[1] ? cpu_dout[31:16] : cpu_dout[15:0];
      @(negedge clk_sys);
    end
  endtask

  // The GDC command shapes this slice executes (NP2kai io/gdc_cmd.tbl):
  task automatic gdc_vectw(input [2:0] dir, input [15:0] dc);
    integer k;
    begin
      io_a2(8'h4C);
      io_a0({5'd0, dir});
      io_a0(dc[7:0]); io_a0(dc[15:8]);
      for (k = 0; k < 8; k = k + 1) io_a0(8'h00);
    end
  endtask
  task automatic gdc_mask(input [15:0] m);
    begin
      io_a2(8'h4A); io_a0(m[7:0]); io_a0(m[15:8]);
    end
  endtask
  task automatic gdc_csrw(input [15:0] ead, input [7:0] b2);
    begin
      // ead's bits 15:14 are the GDC plane (NP2kai gdcplaneseg[] = {E,B,R,G}), its low 14 bits the
      // word in the plane; b2 bit 3 is CURS.WG.
      io_a2(8'h49); io_a0(ead[7:0]); io_a0(ead[15:8]); io_a0(b2);
    end
  endtask
  task automatic gdc_write2(input [7:0] cmd, input [7:0] d0, input [7:0] d1);
    begin
      io_a2(cmd); io_a0(d0); io_a0(d1);
    end
  endtask
  task automatic gdc_write1(input [7:0] cmd, input [7:0] d0);
    begin
      io_a2(cmd); io_a0(d0);
    end
  endtask
  reg saw_route_egc = 1'b0;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) saw_route_egc <= 1'b0;
    else if (gdc_mem_valid && gdc_mem_route_egc) saw_route_egc <= 1'b1;
  end

  task automatic gdc_wait_idle;
    begin
      @(negedge clk_sys);
      io_addr = 8'hA0;
      @(negedge clk_sys);
      while (io_dout[3] || !(io_dout[2] || io_dout[0]))
        @(negedge clk_sys);
      repeat (4) @(negedge clk_sys);
    end
  endtask
  task automatic csrr_ead(output [15:0] ead);
    reg [7:0] b0, b1;
    begin
      io_a2(8'hE0);
      @(negedge clk_sys);
      io_addr = 8'hA2; io_rd = 1'b1;
      @(negedge clk_sys);
      io_rd = 1'b0;
      @(negedge clk_sys);
      b0 = io_dout;
      io_addr = 8'hA2; io_rd = 1'b1;
      @(negedge clk_sys);
      io_rd = 1'b0;
      @(negedge clk_sys);
      b1 = io_dout;
      ead = {b1, b0};
    end
  endtask

  task automatic w_case(input [1023:0] name, input [1:0] rop, input wg,
                        input [15:0] old, input [15:0] src, input [15:0] mask,
                        input [15:0] got);
    reg [15:0] w;
    begin
      cpu_wr_word(2'd1, 15'h0100, old);
      gdc_csrw(16'h8080, wg ? 8'h08 : 8'h00);
      gdc_mask(mask);
      gdc_write2(8'h20 | {6'd0, rop}, src[7:0], src[15:8]);
      gdc_wait_idle;
      cpu_rd_word(2'd1, 15'h0100, w);
      check16(w, got, name);
    end
  endtask

  task automatic step_case(input [1023:0] name, input [2:0] dir, input [15:0] dc,
                           input [15:0] mask, input [15:0] ead,
                           input integer nwords, input [15:0] exp_off [0:3],
                           input [15:0] exp_val [0:3], input [15:0] exp_ead);
    integer k;
    reg [15:0] w, rd_ead;
    begin
      for (k = 0; k < nwords; k = k + 1) cpu_wr_word(2'd1, {exp_off[k][13:0], 1'b0}, 16'h0000);
      gdc_csrw(ead, 8'h00);
      gdc_mask(mask);
      gdc_vectw(dir, dc);
      gdc_write2(8'h23, 8'hFF, 8'hFF);
      gdc_wait_idle;
      for (k = 0; k < nwords; k = k + 1) begin
        cpu_rd_word(2'd1, {exp_off[k][13:0], 1'b0}, w);
        check16(w, exp_val[k], name);
      end
      csrr_ead(rd_ead);
      check16(rd_ead, exp_ead, name);
    end
  endtask

  task automatic csrr_all(output [15:0] ead, output [7:0] b2, output [15:0] msk);
    reg [7:0] b [0:4];
    integer k;
    begin
      io_a2(8'hE0);
      for (k = 0; k < 5; k = k + 1) begin
        @(negedge clk_sys);
        io_addr = 8'hA2; io_rd = 1'b1;
        @(negedge clk_sys);
        io_rd = 1'b0;
        @(negedge clk_sys);
        b[k] = io_dout;
      end
      ead = {b[1], b[0]};
      b2  = b[2];
      msk = {b[4], b[3]};
    end
  endtask

  // A GDCADDR ADDR_BOUNDARY / ADDR_PITCH_CARRY row replayed (docs/probes/gdc-conformance/
  // xe10-2.5MHz/GDCADDR.CSV):
  task automatic addr_case(input [1023:0] name, input [7:0] pitch, input [2:0] dir,
                           input [15:0] mask, input [17:0] ead,
                           input [15:0] w0, input [15:0] w1, input [15:0] stray,
                           input [15:0] exp_ead, input [15:0] exp_mask,
                           input chk_b2, input [7:0] exp_b2);
    reg [15:0] w, rd_ead, rd_msk;
    reg [7:0]  rd_b2;
    begin
      cpu_wr_word(w0[15:14] - 2'd1, {w0[13:0], 1'b0}, 16'h0000);
      cpu_wr_word(w1[15:14] - 2'd1, {w1[13:0], 1'b0}, 16'h0000);
      cpu_wr_word(stray[15:14] - 2'd1, {stray[13:0], 1'b0}, 16'h0000);
      io_a2(8'h47); io_a0(pitch);
      io_a2(8'h49); io_a0(ead[7:0]); io_a0(ead[15:8]);
      io_a0({4'h3, 2'b00, ead[17:16]});
      gdc_mask(mask);
      gdc_vectw(dir, 16'd1);
      gdc_write2(8'h23, 8'hFF, 8'hFF);
      gdc_wait_idle;
      cpu_rd_word(w0[15:14] - 2'd1, {w0[13:0], 1'b0}, w);
      check16(w, 16'hFFFF, name);
      cpu_rd_word(w1[15:14] - 2'd1, {w1[13:0], 1'b0}, w);
      check16(w, 16'hFFFF, name);
      cpu_rd_word(stray[15:14] - 2'd1, {stray[13:0], 1'b0}, w);
      check16(w, 16'h0000, name);
      csrr_all(rd_ead, rd_b2, rd_msk);
      check16(rd_ead, exp_ead, name);
      check16(rd_msk, exp_mask, name);
      if (chk_b2) check16({8'd0, rd_b2}, {8'd0, exp_b2}, name);
    end
  endtask

  // GDCRUN EAD rows (tools/hwprobe/gdcfig/gdcfig_gen.py build_xe10l): CSRW EAD with P3 = EAD[18:16], MASK FFFF,
  // four WDAT units A55A in direction 2 or 6, then CSRR; expected bytes are the capture's csrr column.
  task automatic ead_case(input [1023:0] name, input [18:0] ead, input [2:0] dir,
                          input [15:0] exp_ead, input [7:0] exp_b2);
    reg [15:0] rd_ead, rd_msk;
    reg [7:0]  rd_b2;
    begin
      io_a2(8'h49); io_a0(ead[7:0]); io_a0(ead[15:8]); io_a0({5'd0, ead[18:16]});
      gdc_mask(16'hFFFF);
      gdc_vectw(dir, 16'd3);
      gdc_write2(8'h20, 8'h5A, 8'hA5);
      gdc_wait_idle;
      csrr_all(rd_ead, rd_b2, rd_msk);
      check16(rd_ead, exp_ead, name);
      check16({8'd0, rd_b2}, {8'd0, exp_b2}, name);
      check16(rd_msk, 16'hFFFF, name);
    end
  endtask

  // ==== CHECKS ====
  initial begin
    reg [15:0] w, exp_cpu;
    integer k;

    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (4) @(negedge clk_sys);

    // ---- Section 1: the ITF's own GVRAM pattern test (BANK4@0xFA70F-0xFA757) ---- Expected values:
    // the ITF's own comparison constants (0x3333/0x5555, the words the machine passes its test with
    // - BIOS054D=50 on the Xe10, docs/probes/KIT2-XE10-AUDIT2.TXT:6 `bda054D=50`) and NP2kai's
    // withtdw (io/gdc_pset.c:51-61: the tile word to every enabled plane per drawn unit).
    $display("CHECK 1: the ITF's VECTW/CSRW/WRITE pattern test (flamezap-egc 7.1)");
    grcg_wr(8'h7C, 8'h80);
    grcg_wr(8'h7E, 8'h33);
    grcg_wr(8'h7E, 8'h55);
    grcg_wr(8'h7E, 8'h00);
    grcg_wr(8'h7E, 8'h00);
    io_a2(8'h4C); io_a0(8'h00);                      // VECTW + 1 param (BANK4@0xFA723)
    gdc_csrw(16'h4000, 8'h08);                       // CSRW 00 40 08 (BANK4@0xFA72D)
    gdc_write2(8'h20, 8'hFF, 8'hFF);                 // WRITE + FF FF (BANK4@0xFA742)
    gdc_wait_idle;
    grcg_wr(8'h7C, 8'h00);                           // GRCG off (BANK4@0xFA757)
    cpu_rd_word(2'd0, 15'h0000, w);                  // es:0 [0xA800:0] (BANK4@0xFA760)
    check16(w, 16'h3333, "ITF plane-B readback 0x3333");
    cpu_rd_word(2'd1, 15'h0000, w);                  // es:0 [0xB000:0] (BANK4@0xFA76E)
    check16(w, 16'h5555, "ITF plane-R readback 0x5555");

    $display("CHECK 2: the ITF fail path - no GRCG, tile words absent");
    cpu_wr_word(2'd0, 15'h0000, 16'h0000);
    cpu_wr_word(2'd1, 15'h0000, 16'h0000);
    io_a2(8'h4C); io_a0(8'h00);
    gdc_csrw(16'h4000, 8'h08);
    gdc_write2(8'h20, 8'hFF, 8'hFF);
    gdc_wait_idle;
    cpu_rd_word(2'd0, 15'h0000, w);
    checks = checks + 1;
    if (w === 16'h3333) fail("fail path: plane-B read 0x3333 with no GRCG");
    cpu_rd_word(2'd1, 15'h0000, w);
    checks = checks + 1;
    if (w === 16'h5555) fail("fail path: plane-R read 0x5555 with no GRCG");

    // ---- Section 3: the machine's WDAT_WORD/GDCWG rows, fifteen vectors ---- Every `got` is the
    // CSV column of the row named, docs/probes/gdc-conformance/ xe10-2.5MHz/GDCWDAT.CSV (STRICT) and
    // GDCWG.CSV (WG1).
    $display("CHECK 3: the WDAT_WORD/GDCWG capture vectors");
    w_case("W_0_0000_0001_0001", 2'd0, 1'b0, 16'h0000, 16'h0001, 16'h0001, 16'h0080);
    w_case("W_0_FFFF_0000_0001", 2'd0, 1'b0, 16'hFFFF, 16'h0000, 16'h0001, 16'hFF7F);
    w_case("W_0_A55A_0001_0001", 2'd0, 1'b0, 16'hA55A, 16'h0001, 16'h0001, 16'hA5DA);
    w_case("W_0_0000_0001_A55A", 2'd0, 1'b0, 16'h0000, 16'h0001, 16'hA55A, 16'hA55A);
    w_case("W_0_0000_0001_FFFF", 2'd0, 1'b0, 16'h0000, 16'h0001, 16'hFFFF, 16'hFFFF);
    w_case("W_0_0000_0001_8000", 2'd0, 1'b0, 16'h0000, 16'h0001, 16'h8000, 16'h0100);
    w_case("W_0_0000_0000_0001", 2'd0, 1'b0, 16'h0000, 16'h0000, 16'h0001, 16'h0000);
    w_case("W_1_0000_0001_A55A", 2'd1, 1'b0, 16'h0000, 16'h0001, 16'hA55A, 16'hA55A);
    w_case("W_1_0000_0000_0001", 2'd1, 1'b0, 16'h0000, 16'h0000, 16'h0001, 16'h0000);
    w_case("W_2_FFFF_0001_A55A", 2'd2, 1'b0, 16'hFFFF, 16'h0001, 16'hA55A, 16'h5AA5);
    w_case("W_2_FFFF_0001_FFFF", 2'd2, 1'b0, 16'hFFFF, 16'h0001, 16'hFFFF, 16'h0000);
    w_case("W_3_0000_0001_A55A", 2'd3, 1'b0, 16'h0000, 16'h0001, 16'hA55A, 16'hA55A);
    w_case("WG1_R0_O0000_S0001_MFFFF", 2'd0, 1'b1, 16'h0000, 16'h0001, 16'hFFFF, 16'h0080);
    w_case("WG1_R0_O0000_S0001_MA55A", 2'd0, 1'b1, 16'h0000, 16'h0001, 16'hA55A, 16'h0000);
    w_case("WG1_R0_O0000_S0100_MFFFF", 2'd0, 1'b1, 16'h0000, 16'h0100, 16'hFFFF, 16'h8000);

    $display("CHECK 4: the WDAT_STEP advance along the VECTW direction");
    begin : step_rows
      reg [15:0] off0 [0:3];
      reg [15:0] val0 [0:3];
      off0[0] = 16'h0800; val0[0] = 16'h0001;
      step_case("STEP_DC00_D0", 3'd0, 16'h0000, 16'h0080, 16'h8800,
                1, off0, val0, 16'h8828);
      off0[0] = 16'h0800; val0[0] = 16'h0001;
      off0[1] = 16'h0828; val0[1] = 16'h0001;
      step_case("STEP_DC01_D0", 3'd0, 16'h0001, 16'h0080, 16'h8800,
                2, off0, val0, 16'h8850);
      off0[0] = 16'h0800; val0[0] = 16'h0001;
      off0[1] = 16'h0828; val0[1] = 16'h8000;
      step_case("STEP_DC01_D1", 3'd1, 16'h0001, 16'h0080, 16'h8800,
                2, off0, val0, 16'h8850);
      off0[0] = 16'h0800; val0[0] = 16'h8001;
      step_case("STEP_DC01_D2", 3'd2, 16'h0001, 16'h0080, 16'h8800,
                1, off0, val0, 16'h8800);
      off0[0] = 16'h07D8; val0[0] = 16'h8000;
      off0[1] = 16'h0800; val0[1] = 16'h0001;
      step_case("STEP_DC01_D3", 3'd3, 16'h0001, 16'h0080, 16'h8800,
                2, off0, val0, 16'h87B0);
      // Directions 4-7, and the three-unit DC02 rows: the same capture holds them (docs/probes/gdc-
      // conformance/xe10-2.5MHz, the WDAT_STEP rows STEP_DC01_D4..D7 and STEP_DC02_*), and with only
      // directions 0-3 replayed a direction table that stepped dir 6 like dir 7 still passed this
      // bench.
      off0[0] = 16'h07D8; val0[0] = 16'h0001;
      off0[1] = 16'h0800; val0[1] = 16'h0001;
      step_case("STEP_DC01_D4", 3'd4, 16'h0001, 16'h0080, 16'h8800,
                2, off0, val0, 16'h87B0);
      off0[0] = 16'h07D8; val0[0] = 16'h0002;
      off0[1] = 16'h0800; val0[1] = 16'h0001;
      step_case("STEP_DC01_D5", 3'd5, 16'h0001, 16'h0080, 16'h8800,
                2, off0, val0, 16'h87B0);
      off0[0] = 16'h0800; val0[0] = 16'h0003;
      step_case("STEP_DC01_D6", 3'd6, 16'h0001, 16'h0080, 16'h8800,
                1, off0, val0, 16'h8800);
      off0[0] = 16'h0800; val0[0] = 16'h0001;
      off0[1] = 16'h0828; val0[1] = 16'h0002;
      step_case("STEP_DC01_D7", 3'd7, 16'h0001, 16'h0080, 16'h8800,
                2, off0, val0, 16'h8850);
      off0[0] = 16'h0800; val0[0] = 16'h0001;
      off0[1] = 16'h0828; val0[1] = 16'h8000;
      off0[2] = 16'h0850; val0[2] = 16'h4000;
      step_case("STEP_DC02_D1", 3'd1, 16'h0002, 16'h0080, 16'h8800,
                3, off0, val0, 16'h8878);
      off0[0] = 16'h0800; val0[0] = 16'hC001;
      step_case("STEP_DC02_D2", 3'd2, 16'h0002, 16'h0080, 16'h8800,
                1, off0, val0, 16'h8800);
      off0[0] = 16'h07B0; val0[0] = 16'h4000;
      off0[1] = 16'h07D8; val0[1] = 16'h8000;
      off0[2] = 16'h0800; val0[2] = 16'h0001;
      step_case("STEP_DC02_D3", 3'd3, 16'h0002, 16'h0080, 16'h8800,
                3, off0, val0, 16'h8788);
      off0[0] = 16'h07B0; val0[0] = 16'h0001;
      off0[1] = 16'h07D8; val0[1] = 16'h0001;
      off0[2] = 16'h0800; val0[2] = 16'h0001;
      step_case("STEP_DC02_D4", 3'd4, 16'h0002, 16'h0080, 16'h8800,
                3, off0, val0, 16'h8788);
      off0[0] = 16'h07B0; val0[0] = 16'h0004;
      off0[1] = 16'h07D8; val0[1] = 16'h0002;
      off0[2] = 16'h0800; val0[2] = 16'h0001;
      step_case("STEP_DC02_D5", 3'd5, 16'h0002, 16'h0080, 16'h8800,
                3, off0, val0, 16'h8788);
      off0[0] = 16'h0800; val0[0] = 16'h0007;
      step_case("STEP_DC02_D6", 3'd6, 16'h0002, 16'h0080, 16'h8800,
                1, off0, val0, 16'h8800);
      off0[0] = 16'h0800; val0[0] = 16'h0001;
      off0[1] = 16'h0828; val0[1] = 16'h0002;
      off0[2] = 16'h0850; val0[2] = 16'h0004;
      step_case("STEP_DC02_D7", 3'd7, 16'h0002, 16'h0080, 16'h8800,
                3, off0, val0, 16'h8878);
    end

    $display("CHECK 5: a draw queued mid-draw lands, and nothing is dropped");
    cpu_wr_word(2'd1, 15'h0100, 16'h0000);
    cpu_wr_word(2'd1, 15'h0150, 16'h0000);
    cpu_wr_word(2'd1, 15'h0200, 16'h0000);
    gdc_csrw(16'h8080, 8'h00);
    gdc_mask(16'h0080);
    gdc_vectw(3'd1, 16'h0001);
    gdc_write2(8'h23, 8'hFF, 8'hFF);
    gdc_csrw(16'h8100, 8'h08);
    gdc_mask(16'h0001);
    gdc_write2(8'h20, 8'h01, 8'h00);
    gdc_wait_idle;
    cpu_rd_word(2'd1, 15'h0100, w);
    check16(w, 16'h0001, "queued A unit 0 (STEP_DC01_D1)");
    cpu_rd_word(2'd1, 15'h0150, w);
    check16(w, 16'h8000, "queued A unit 1 (STEP_DC01_D1)");
    cpu_rd_word(2'd1, 15'h0200, w);
    check16(w, 16'h0080, "queued B (W_0_0000_0001_0001)");

    // ---- Section 6: the GRCG-RMW route, differential against the CPU path ---- NP2kai's withrmw
    // (io/gdc_pset.c:63-77) merges (old & ~data) | (tile & data) at the painted bits; the SAME word
    // must land when the CPU stores the paint through the GRCG's own RMW path (which
    // tb_pc9821_grcg_rmw pins to that formula), so the expectation never comes from this RTL's draw
    // engine.
    $display("CHECK 6: the GRCG-RMW route is the CPU path's own merge");
    cpu_wr_word(2'd0, 15'h0100, 16'h0F0F);
    cpu_wr_word(2'd1, 15'h0100, 16'h0F0F);
    cpu_wr_word(2'd0, 15'h0140, 16'h0F0F);
    cpu_wr_word(2'd1, 15'h0140, 16'h0F0F);
    grcg_wr(8'h7C, 8'hC0);
    grcg_wr(8'h7E, 8'hF0);
    grcg_wr(8'h7E, 8'h0F);
    grcg_wr(8'h7E, 8'h00);
    grcg_wr(8'h7E, 8'h00);
    cpu_wr_word(2'd0, 15'h0140, 16'h00FF);
    cpu_wr_word(2'd1, 15'h0140, 16'h00FF);
    // A read under 0x7C = C0 is the tile compare (docs/probes/KIT13-XE10-GDCMH.TXT:49 `X GDCM TCR m=C0 b=60`): read
    // the planes with the GRCG off, then arm it again for the draw.
    grcg_wr(8'h7C, 8'h00);
    cpu_rd_word(2'd0, 15'h0140, exp_cpu);
    begin : rmw_r
      reg [15:0] exp_r;
      cpu_rd_word(2'd1, 15'h0140, exp_r);
      grcg_wr(8'h7C, 8'hC0);
      grcg_wr(8'h7E, 8'hF0);
      grcg_wr(8'h7E, 8'h0F);
      grcg_wr(8'h7E, 8'h00);
      grcg_wr(8'h7E, 8'h00);
      gdc_csrw(16'h8080, 8'h08);
      gdc_mask(16'hFFFF);
      gdc_write2(8'h20, 8'hFF, 8'h00);
      gdc_wait_idle;
      grcg_wr(8'h7C, 8'h00);
      cpu_rd_word(2'd0, 15'h0100, w);
      check16(w, exp_cpu, "GRCG-RMW draw == CPU RMW (plane B)");
      cpu_rd_word(2'd1, 15'h0100, w);
      check16(w, exp_r, "GRCG-RMW draw == CPU RMW (plane R)");
    end

    // EGC first, io/gdc_pset.c:117-137) - the tile words must NOT appear - and the word that lands
    // must equal the CPU's own store of the same datum through that same EGC.
    $display("CHECK 7: the EGC route (route latched per draw, EGC before GRCG)");
    cpu_wr_word(2'd0, 15'h0140, 16'h0000);
    cpu_wr_word(2'd0, 15'h0100, 16'h0000);
    grcg_wr(8'h7C, 8'h80);
    grcg_wr(8'h7E, 8'hF0);
    grcg_wr(8'h7E, 8'h0F);
    grcg_wr(8'h7E, 8'h00);
    grcg_wr(8'h7E, 8'h00);
    egc_mem_gate_b = 1'b1;
    cpu_wr_word(2'd0, 15'h0140, 16'h5AA5);
    cpu_rd_word(2'd0, 15'h0140, exp_cpu);
    saw_route_egc = 1'b0;
    gdc_csrw(16'h8080, 8'h08);
    gdc_mask(16'hFFFF);
    gdc_write2(8'h20, 8'hA5, 8'h5A);
    gdc_wait_idle;
    checks = checks + 1;
    if (saw_route_egc !== 1'b1)
      fail("the draw did not latch the EGC route with both gates up");
    cpu_rd_word(2'd0, 15'h0100, w);
    check16(w, exp_cpu, "EGC draw == CPU store through the EGC");
    egc_mem_gate_b = 1'b0;
    grcg_wr(8'h7C, 8'h00);

    // The uPD7220 FIFO runs queued bytes in order after the draw; NP2kai gdc_work runs each WRITE to completion (io/gdc.c:347-349).
    $display("CHECK 8: chained WRITEs run in order on the advanced cursor; CURD waits");
    begin : chain
      reg [15:0] ead8;
      reg        overlap;
      for (k = 0; k < 49; k = k + 1) cpu_wr_word(2'd1, (15'h1000 + 15'd80 * k[14:0]), 16'h0000);
      gdc_csrw(16'h8800, 8'h00);
      gdc_mask(16'h0080);
      gdc_vectw(3'd0, 16'd15);
      gdc_write2(8'h23, 8'hFF, 8'hFF);
      gdc_write2(8'h23, 8'hFF, 8'hFF);
      gdc_write2(8'h23, 8'hFF, 8'hFF);
      io_a2(8'hE0);
      @(negedge clk_sys); io_addr = 8'hA0; #1;
      overlap = io_dout[3];
      checks = checks + 1;
      if (!overlap) fail("chain: the CURD did not land while a draw was still walking");
      gdc_wait_idle;
      @(negedge clk_sys);
      io_addr = 8'hA2; io_rd = 1'b1;
      @(negedge clk_sys);
      io_rd = 1'b0;
      @(negedge clk_sys);
      ead8[7:0] = io_dout;
      io_addr = 8'hA2; io_rd = 1'b1;
      @(negedge clk_sys);
      io_rd = 1'b0;
      @(negedge clk_sys);
      ead8[15:8] = io_dout;
      check16(ead8, 16'h8F80, "chain: CURD during the walk reads the advanced cursor");
      for (k = 0; k < 48; k = k + 1) begin
        cpu_rd_word(2'd1, (15'h1000 + 15'd80 * k[14:0]), w);
        check16(w, 16'h0001, "chain: row painted by the chained WRITEs");
      end
      cpu_rd_word(2'd1, (15'h1000 + 15'd80 * 15'd48), w);
      check16(w, 16'h0000, "chain: the row past the last unit stays clear");
    end

    // ---- Section 9: the GDCADDR boundary and PITCH rows (the Xe10, 2.5 MHz) ---- docs/probes/gdc-
    // conformance/xe10-2.5MHz/GDCADDR.CSV, the ADDR_BOUNDARY and ADDR_PITCH_CARRY rows, each `wdat
    // ... dc=1` (two units, every word 0000>FFFF).
    $display("CHECK 9: the GDCADDR boundary and PITCH rows");
    addr_case("BND_03FFF_D2", 8'd40, 3'd2, 16'hFFFF, 18'h03FFF, 16'h3FFF, 16'h4000, 16'h0000, 16'h4001, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_03FFF_D6", 8'd40, 3'd6, 16'hFFFF, 18'h03FFF, 16'h3FFE, 16'h3FFF, 16'h3FFD, 16'h3FFD, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_04000_D2", 8'd40, 3'd2, 16'hFFFF, 18'h04000, 16'h4000, 16'h4001, 16'h4002, 16'h4002, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_04000_D6", 8'd40, 3'd6, 16'hFFFF, 18'h04000, 16'h3FFF, 16'h4000, 16'h7FFF, 16'h3FFE, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_07FFF_D2", 8'd40, 3'd2, 16'hFFFF, 18'h07FFF, 16'h7FFF, 16'h8000, 16'h4000, 16'h8001, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_07FFF_D6", 8'd40, 3'd6, 16'hFFFF, 18'h07FFF, 16'h7FFE, 16'h7FFF, 16'h7FFD, 16'h7FFD, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_0BFFF_D2", 8'd40, 3'd2, 16'hFFFF, 18'h0BFFF, 16'hBFFF, 16'hC000, 16'h8000, 16'hC001, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_0C000_D6", 8'd40, 3'd6, 16'hFFFF, 18'h0C000, 16'hBFFF, 16'hC000, 16'hFFFF, 16'hBFFE, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_08000_D2", 8'd40, 3'd2, 16'hFFFF, 18'h08000, 16'h8000, 16'h8001, 16'h8002, 16'h8002, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_08000_D6", 8'd40, 3'd6, 16'hFFFF, 18'h08000, 16'h7FFF, 16'h8000, 16'hBFFF, 16'h7FFE, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_0BFFF_D6", 8'd40, 3'd6, 16'hFFFF, 18'h0BFFF, 16'hBFFE, 16'hBFFF, 16'hBFFD, 16'hBFFD, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_0C000_D2", 8'd40, 3'd2, 16'hFFFF, 18'h0C000, 16'hC000, 16'hC001, 16'hC002, 16'hC002, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_0FFFF_D2", 8'd40, 3'd2, 16'hFFFF, 18'h0FFFF, 16'hFFFF, 16'h0000, 16'hC000, 16'h0001, 16'hFFFF, 1'b1, 8'hF1);
    addr_case("BND_0FFFF_D6", 8'd40, 3'd6, 16'hFFFF, 18'h0FFFF, 16'hFFFE, 16'hFFFF, 16'hFFFD, 16'hFFFD, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_10000_D2", 8'd40, 3'd2, 16'hFFFF, 18'h10000, 16'h0000, 16'h0001, 16'h0002, 16'h0002, 16'hFFFF, 1'b1, 8'hF1);
    addr_case("BND_10000_D6", 8'd40, 3'd6, 16'hFFFF, 18'h10000, 16'hFFFF, 16'h0000, 16'h3FFF, 16'hFFFE, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("BND_1FFFF_D2", 8'd40, 3'd2, 16'hFFFF, 18'h1FFFF, 16'hFFFF, 16'h0000, 16'hC000, 16'h0001, 16'hFFFF, 1'b1, 8'hF2);
    addr_case("BND_1FFFF_D6", 8'd40, 3'd6, 16'hFFFF, 18'h1FFFF, 16'hFFFE, 16'hFFFF, 16'hFFFD, 16'hFFFD, 16'hFFFF, 1'b1, 8'hF1);
    addr_case("BND_20000_D2", 8'd40, 3'd2, 16'hFFFF, 18'h20000, 16'h0000, 16'h0001, 16'h0002, 16'h0002, 16'hFFFF, 1'b1, 8'hF2);
    addr_case("BND_20000_D6", 8'd40, 3'd6, 16'hFFFF, 18'h20000, 16'hFFFF, 16'h0000, 16'h3FFF, 16'hFFFE, 16'hFFFF, 1'b1, 8'hF1);
    addr_case("BND_3FFFF_D2", 8'd40, 3'd2, 16'hFFFF, 18'h3FFFF, 16'hFFFF, 16'h0000, 16'hC000, 16'h0001, 16'hFFFF, 1'b1, 8'hF4);
    addr_case("BND_3FFFF_D6", 8'd40, 3'd6, 16'hFFFF, 18'h3FFFF, 16'hFFFE, 16'hFFFF, 16'hFFFD, 16'hFFFD, 16'hFFFF, 1'b1, 8'hF3);
    addr_case("VP_001_D0",    8'd1,  3'd0, 16'hFFFF, 18'h03FF0, 16'h3FF0, 16'h3FF1, 16'h0018, 16'h3FF2, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_001_D4",    8'd1,  3'd4, 16'hFFFF, 18'h04010, 16'h400F, 16'h4010, 16'h7FE8, 16'h400E, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_039_D0",    8'd39, 3'd0, 16'hFFFF, 18'h03FF0, 16'h3FF0, 16'h4017, 16'h0017, 16'h403E, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_039_D4",    8'd39, 3'd4, 16'hFFFF, 18'h04010, 16'h3FE9, 16'h4010, 16'h7FE9, 16'h3FC2, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_040_D0",    8'd40, 3'd0, 16'hFFFF, 18'h03FF0, 16'h3FF0, 16'h4018, 16'h0018, 16'h4040, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_040_D4",    8'd40, 3'd4, 16'hFFFF, 18'h04010, 16'h3FE8, 16'h4010, 16'h7FE8, 16'h3FC0, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_041_D0",    8'd41, 3'd0, 16'hFFFF, 18'h03FF0, 16'h3FF0, 16'h4019, 16'h0019, 16'h4042, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_041_D4",    8'd41, 3'd4, 16'hFFFF, 18'h04010, 16'h3FE7, 16'h4010, 16'h7FE7, 16'h3FBE, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_080_D0",    8'd80, 3'd0, 16'hFFFF, 18'h03FF0, 16'h3FF0, 16'h4040, 16'h0040, 16'h4090, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_080_D4",    8'd80, 3'd4, 16'hFFFF, 18'h04010, 16'h3FC0, 16'h4010, 16'h7FC0, 16'h3F70, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_255_D0",    8'd255,3'd0, 16'hFFFF, 18'h03FF0, 16'h3FF0, 16'h40EF, 16'h00EF, 16'h41EE, 16'hFFFF, 1'b1, 8'hF0);
    addr_case("VP_255_D4",    8'd255,3'd4, 16'hFFFF, 18'h04010, 16'h3F11, 16'h4010, 16'h7F11, 16'h3E12, 16'hFFFF, 1'b1, 8'hF0);
    io_a2(8'h47); io_a0(8'd40);

    $display("CHECK 10: three parameter pairs under one WDAT (WDAT_STREAM_3)");
    begin : stream
      reg [15:0] e10, m10;
      reg [7:0]  b10;
      for (k = 0; k < 4; k = k + 1) cpu_wr_word(2'd1, 15'h1000 + {k[13:0], 1'b0}, 16'h0000);
      gdc_csrw(16'h8800, 8'h00);
      gdc_mask(16'hFFFF);
      gdc_vectw(3'd2, 16'd0);
      io_a2(8'h20);
      io_a0(8'hFF); io_a0(8'hFF);
      io_a0(8'h00); io_a0(8'h00);
      io_a0(8'hFF); io_a0(8'hFF);
      gdc_wait_idle;
      cpu_rd_word(2'd1, 15'h1000, w); check16(w, 16'hFFFF, "WDAT_STREAM_3 word 0800");
      cpu_rd_word(2'd1, 15'h1002, w); check16(w, 16'h0000, "WDAT_STREAM_3 word 0801");
      cpu_rd_word(2'd1, 15'h1004, w); check16(w, 16'hFFFF, "WDAT_STREAM_3 word 0802");
      cpu_rd_word(2'd1, 15'h1006, w); check16(w, 16'h0000, "WDAT_STREAM_3 word 0803");
      csrr_all(e10, b10, m10);
      check16(e10, 16'h8803, "WDAT_STREAM_3 CURD EAD");
      check16({8'd0, b10}, 16'h00F0, "WDAT_STREAM_3 CURD byte 2");
      check16(m10, 16'hFFFF, "WDAT_STREAM_3 CURD MASK");
    end

    // docs/probes/XAUTO2-XE10-GDCRUN.TXT:201-251 (run 1 XAUTO-XE10-GDCRUN.TXT alike): the walk carries
    // and borrows through EAD bit 19, which CSRR byte 2 bit 3 shows (00001 - 4 = FFFFD, 7FFFE + 4 = 80002).
    $display("CHECK 11: the GDCRUN EAD rows - a 20-bit walk with bit 19 in CSRR byte 2");
    ead_case("EAD00001_D6", 19'h00001, 3'd6, 16'hFFFD, 8'hFF);
    ead_case("EAD00001_D2", 19'h00001, 3'd2, 16'h0005, 8'hF0);
    ead_case("EAD10001_D6", 19'h10001, 3'd6, 16'hFFFD, 8'hF0);
    ead_case("EAD3FFFE_D2", 19'h3FFFE, 3'd2, 16'h0002, 8'hF4);
    ead_case("EAD7FFFE_D2", 19'h7FFFE, 3'd2, 16'h0002, 8'hF8);
    ead_case("EAD7FFFE_D6", 19'h7FFFE, 3'd6, 16'hFFFA, 8'hF7);

    // docs/probes/KIT14-XE10-CSRWG.TXT:70 `W1_00_D6_W C02 lo=0000000000000000 hi=000000000000C33C` and :91
    // `W0_7FFFF_D2_W C03 lo=FFFF000000000000`: a walk that borrows or carries through EAD bit 19 moves CSRR byte 2
    // bit 3 but not WG, which only CSRW sets; the next WDAT C3 3C lands raw (WG 1) or as FFFF (WG 0).
    $display("CHECK 12: WG is CSRW's alone; the walk's bit 19 does not change it (KIT14 CSRWG)");
    begin
      reg [15:0] rd_ead, rd_msk;
      reg [7:0]  rd_b2;
      cpu_wr_word(2'd2, 15'h7FFE, 16'h0000);
      cpu_wr_word(2'd3, 15'h0000, 16'h0000);
      gdc_csrw(16'h0000, 8'h08);
      gdc_mask(16'hFFFF);
      gdc_vectw(3'd6, 16'd0);
      gdc_write2(8'h20, 8'h5A, 8'hA5);
      gdc_wait_idle;
      csrr_all(rd_ead, rd_b2, rd_msk);
      check16({rd_b2, 8'h00}, 16'hF700, "CSRWG W1 borrow: CSRR byte 2 F7");
      gdc_vectw(3'd2, 16'd0);
      gdc_write2(8'h20, 8'hC3, 8'h3C);
      gdc_wait_idle;
      cpu_rd_word(2'd2, 15'h7FFE, w);
      check16(w, 16'h3CC3, "CSRWG W1_00_D6_W: G 3FFF raw C3 3C (WG kept 1)");
      csrr_all(rd_ead, rd_b2, rd_msk);
      check16({rd_b2, 8'h00}, 16'hF800, "CSRWG W1 carry back: CSRR byte 2 F8");

      cpu_wr_word(2'd2, 15'h7FFE, 16'h0000);
      cpu_wr_word(2'd3, 15'h0000, 16'h0000);
      gdc_csrw(16'hFFFF, 8'h07);
      gdc_mask(16'hFFFF);
      gdc_vectw(3'd2, 16'd0);
      gdc_write2(8'h20, 8'hA5, 8'h5A);
      gdc_wait_idle;
      csrr_all(rd_ead, rd_b2, rd_msk);
      check16({rd_b2, 8'h00}, 16'hF800, "CSRWG W0 carry: CSRR byte 2 F8");
      gdc_vectw(3'd2, 16'd0);
      gdc_write2(8'h20, 8'hC3, 8'h3C);
      gdc_wait_idle;
      cpu_rd_word(2'd3, 15'h0000, w);
      check16(w, 16'hFFFF, "CSRWG W0_7FFFF_D2_W: E 0000 FFFF (WG kept 0)");
    end

    // Kit 15 GGRCG2 WDAT rows: tile B=33 R=55 G=0F E=F0, words prefilled A55A on all four planes, CSRW 4FF0
    // (y=102), MASK FFFF, VECTW DIR 2 DC 3, WRITE C3 3C (WG clear: each word FFFF). A CLEAR WDAT under RMW leaves
    // every plane, as a CLEAR figure does (docs/probes/KIT15-XE10-GGRCG2.TXT:47 `W_C0_CLR st=04 ip=4 to=0
    // B=A55A.A55A.A55A.A55A`); TDW, COMPLEMENT and REPLACE paint the tile (:49 `W_80_CLR ... B=3333.3333.3333.3333
    // R=5555.5555.5555.5555 G=0F0F.0F0F.0F0F.0F0F E=F0F0.F0F0.F0F0.F0F0`, :51 `W_C0_COMP`, :53 `W_C0`).
    $display("CHECK 13: a CLEAR WDAT under the GRCG's RMW writes nothing (KIT15 GGRCG2 W rows)");
    begin : ggrcg2_w
      integer r, p, k;
      reg [7:0]  m7c [0:3];
      reg [7:0]  rop [0:3];
      reg        clr [0:3];
      reg [15:0] tile [0:3];
      m7c[0] = 8'hC0; rop[0] = 8'h22; clr[0] = 1'b1;
      m7c[1] = 8'h80; rop[1] = 8'h22; clr[1] = 1'b0;
      m7c[2] = 8'hC0; rop[2] = 8'h21; clr[2] = 1'b0;
      m7c[3] = 8'hC0; rop[3] = 8'h20; clr[3] = 1'b0;
      tile[0] = 16'h3333; tile[1] = 16'h5555; tile[2] = 16'h0F0F; tile[3] = 16'hF0F0;
      for (r = 0; r < 4; r = r + 1) begin
        grcg_wr(8'h7C, 8'h00);
        for (p = 0; p < 4; p = p + 1)
          for (k = 0; k < 4; k = k + 1) cpu_wr_word(p[1:0], 15'h1FE0 + 15'(2 * k), 16'hA55A);
        grcg_wr(8'h7C, m7c[r]);
        grcg_wr(8'h7E, 8'h33);
        grcg_wr(8'h7E, 8'h55);
        grcg_wr(8'h7E, 8'h0F);
        grcg_wr(8'h7E, 8'hF0);
        gdc_csrw(16'h4FF0, 8'h00);
        gdc_mask(16'hFFFF);
        gdc_vectw(3'd2, 16'd3);
        gdc_write2(rop[r], 8'hC3, 8'h3C);
        gdc_wait_idle;
        grcg_wr(8'h7C, 8'h00);
        for (p = 0; p < 4; p = p + 1)
          for (k = 0; k < 4; k = k + 1) begin
            cpu_rd_word(p[1:0], 15'h1FE0 + 15'(2 * k), w);
            check16(w, clr[r] ? 16'hA55A : tile[p], "GGRCG2 W row word");
          end
      end
    end

    // Kit 15 CSRWG2: CSRW EAD 0 with WG set, TEXTW FF FF, REPLACE, then a one-dot FIGD (FIGS 02/06, DC 0) or a
    // 3-dot line (FIGS 0A/0E, DC 2, D -2, D2 -4, D1 0, DM -1), optionally after MASK 00F0. With WG set the CSRW
    // loads mask 0001 whatever dAD says, and an x step moves EAD one word and keeps the mask
    // (docs/probes/KIT15-XE10-CSRWG2.TXT:97 `G1_8_D2 st=04 to=0 ip=1 rto=0 csrr=01 00 F8 01 00`, :101 `G1_8_D2 C03
    // lo=8000000000000000`, :147 `L1_4_D6 st=44 to=0 ip=1 rto=0 csrr=FD FF F7 01 00`, :177 `ML1_D2 st=04 to=0 ip=1
    // rto=0 csrr=03 00 F8 F0 00`).
    $display("CHECK 14: a figure after CSRW with WG set steps whole words on mask 0001 (KIT15 CSRWG2)");
    begin : csrwg2
      integer r, k;
      reg [15:0] rd_ead, rd_msk;
      reg [7:0]  rd_b2;
      reg [3:0]  dad [0:13];
      reg [2:0]  dir [0:13];
      reg [1:0]  kind [0:13];   // 0 dot, 1 line, 2 MASK 00F0 + dot, 3 MASK 00F0 + line
      reg [15:0] e_ead [0:13];
      reg [7:0]  e_b2 [0:13];
      reg [15:0] e_msk [0:13];
      reg [15:0] e_w;
      for (r = 0; r < 10; r = r + 1) begin
        dad[r] = (r < 2) ? 4'd0 : (r < 4) ? 4'd1 : (r < 6) ? 4'd7 : (r < 8) ? 4'd8 : 4'd15;
        dir[r] = r[0] ? 3'd6 : 3'd2;
        kind[r] = 2'd0;
        e_ead[r] = r[0] ? 16'hFFFF : 16'h0001;
        e_b2[r] = r[0] ? 8'hF7 : 8'hF8;
        e_msk[r] = 16'h0001;
      end
      dad[10] = 4'd4; dir[10] = 3'd2; kind[10] = 2'd1; e_ead[10] = 16'h0003; e_b2[10] = 8'hF8; e_msk[10] = 16'h0001;
      dad[11] = 4'd4; dir[11] = 3'd6; kind[11] = 2'd1; e_ead[11] = 16'hFFFD; e_b2[11] = 8'hF7; e_msk[11] = 16'h0001;
      dad[12] = 4'd0; dir[12] = 3'd2; kind[12] = 2'd3; e_ead[12] = 16'h0003; e_b2[12] = 8'hF8; e_msk[12] = 16'h00F0;
      dad[13] = 4'd0; dir[13] = 3'd6; kind[13] = 2'd3; e_ead[13] = 16'hFFFD; e_b2[13] = 8'hF7; e_msk[13] = 16'h00F0;
      for (r = 0; r < 14; r = r + 1) begin
        for (k = 0; k < 3; k = k + 1) begin
          cpu_wr_word(2'd3, 15'(2 * k), 16'h0000);
          cpu_wr_word(2'd2, 15'h7FFE - 15'(2 * k), 16'h0000);
        end
        io_a2(8'h20);
        io_a2(8'h78); io_a0(8'hFF); io_a0(8'hFF);
        gdc_csrw(16'h0000, {dad[r], 4'h8});
        if (kind[r][1]) gdc_mask(16'h00F0);
        io_a2(8'h4C);
        if (kind[r][0]) begin
          io_a0({5'd1, dir[r]}); io_a0(8'h02); io_a0(8'h00); io_a0(8'hFE); io_a0(8'h3F);
          io_a0(8'hFC); io_a0(8'h3F); io_a0(8'h00); io_a0(8'h00); io_a0(8'hFF); io_a0(8'h3F);
        end else begin
          io_a0({5'd0, dir[r]}); io_a0(8'h00); io_a0(8'h00);
        end
        io_a2(8'h6C);
        gdc_wait_idle;
        csrr_all(rd_ead, rd_b2, rd_msk);
        check16(rd_ead, e_ead[r], "CSRWG2 CSRR EAD");
        check16({8'h00, rd_b2}, {8'h00, e_b2[r]}, "CSRWG2 CSRR byte 2");
        check16(rd_msk, e_msk[r], "CSRWG2 CSRR mask");
        e_w = kind[r][1] ? 16'h000F : 16'h0080;
        for (k = 0; k < 3; k = k + 1) begin
          cpu_rd_word(2'd3, 15'(2 * k), w);
          check16(w, (k == 0 || (kind[r][0] && dir[r] == 3'd2)) ? e_w : 16'h0000, "CSRWG2 plane E word");
          cpu_rd_word(2'd2, 15'h7FFE - 15'(2 * k), w);
          check16(w, (kind[r][0] && dir[r] == 3'd6 && k < 2) ? e_w : 16'h0000, "CSRWG2 plane G word");
        end
      end
    end

    // CHECK 15: RDAT (0xA0 word, 0xB0 low byte, 0xB8 high byte) from docs/probes/KIT14-XE10-RDAT.TXT:
    //   - DC=0 reads 0 bytes and leaves cursor unchanged (P0D0C0A0/B0/B8: n=0 csrr=20 00 F0 01 00).
    //   - DC>0 reads DC words (not DC+1) in GDC bit-reversed byte order along DIR, advancing cursor past
    //     the last word read (P0D0C1A0/B0/B8: 0282/02/82 csrr=48 00 F0 01 00; P0D0C2A0/B0/B8: 02820989/0209/8289
    //     csrr=70 00 F0 01 00; P0D1C2A0: 02820989 csrr=70 00 F0 04 00; P0D2C2A0: 02820282 csrr=20 00 F0 04 00;
    //     P0D3C2A0/B0/B8: 0282FA7A/02FA/827A csrr=D0 FF FF 04 00; P0D4C2A0: 0282FA7A csrr=D0 FF FF 01 00).
    $display("CHECK 15: RDAT (A0/B0/B8) byte order, DC count, and cursor walk (docs/probes/KIT14-XE10-RDAT.TXT)");
    begin : kit14_rdat
      reg [7:0]  rb [0:7];
      reg [15:0] rd_ead, rd_msk;
      reg [7:0]  rd_b2;
      integer    nb;

      // Seed GVRAM with sec_k14g.inc kr_v(a, p) = (((a>>8)*0x11) ^ a[7:0]) ^ (p<<6) for plane E (p=0, lane 3)
      // words 0x0020 (off 0x0040 -> 0x4140 -> GDC 02 82) and 0x0048 (off 0x0090 -> 0x9190 -> GDC 09 89),
      // and plane G (p=3, lane 2) word 0x3FF8 (off 0x7FF0 -> 0x5E5F -> GDC FA 7A).
      grcg_wr(8'h7C, 8'h00);
      io_a2(8'h47); io_a0(8'd40); // PITCH 40
      cpu_wr_word(2'd3, 15'h0040, 16'h4140);
      cpu_wr_word(2'd3, 15'h0090, 16'h9190);
      cpu_wr_word(2'd2, 15'h7FF0, 16'h5E5F);

      // Run one RDAT case and drain all DATA READY bytes.
      for (integer tc = 0; tc < 14; tc = tc + 1) begin : rdat_case
        reg [2:0]  c_dir;
        reg [15:0] c_dc, e_ead, e_msk;
        reg [7:0]  c_cmd, e_b2;
        integer    e_n, polls;
        reg [31:0] e_bytes; // packed byte0 in [31:24], byte1 in [23:16], byte2 in [15:8], byte3 in [7:0]
        reg [7:0]  st_r, dat_r;
        case (tc)
          0:  begin c_dir=3'd0; c_dc=16'd0; c_cmd=8'hA0; e_n=0; e_bytes=32'h0000_0000; e_ead=16'h0020; e_b2=8'hF0; e_msk=16'h0001; end // P0D0C0A0
          1:  begin c_dir=3'd0; c_dc=16'd0; c_cmd=8'hB0; e_n=0; e_bytes=32'h0000_0000; e_ead=16'h0020; e_b2=8'hF0; e_msk=16'h0001; end // P0D0C0B0
          2:  begin c_dir=3'd0; c_dc=16'd0; c_cmd=8'hB8; e_n=0; e_bytes=32'h0000_0000; e_ead=16'h0020; e_b2=8'hF0; e_msk=16'h0001; end // P0D0C0B8
          3:  begin c_dir=3'd0; c_dc=16'd1; c_cmd=8'hA0; e_n=2; e_bytes=32'h0282_0000; e_ead=16'h0048; e_b2=8'hF0; e_msk=16'h0001; end // P0D0C1A0
          4:  begin c_dir=3'd0; c_dc=16'd1; c_cmd=8'hB0; e_n=1; e_bytes=32'h0200_0000; e_ead=16'h0048; e_b2=8'hF0; e_msk=16'h0001; end // P0D0C1B0
          5:  begin c_dir=3'd0; c_dc=16'd1; c_cmd=8'hB8; e_n=1; e_bytes=32'h8200_0000; e_ead=16'h0048; e_b2=8'hF0; e_msk=16'h0001; end // P0D0C1B8
          6:  begin c_dir=3'd0; c_dc=16'd2; c_cmd=8'hA0; e_n=4; e_bytes=32'h0282_0989; e_ead=16'h0070; e_b2=8'hF0; e_msk=16'h0001; end // P0D0C2A0
          7:  begin c_dir=3'd0; c_dc=16'd2; c_cmd=8'hB0; e_n=2; e_bytes=32'h0209_0000; e_ead=16'h0070; e_b2=8'hF0; e_msk=16'h0001; end // P0D0C2B0
          8:  begin c_dir=3'd0; c_dc=16'd2; c_cmd=8'hB8; e_n=2; e_bytes=32'h8289_0000; e_ead=16'h0070; e_b2=8'hF0; e_msk=16'h0001; end // P0D0C2B8
          9:  begin c_dir=3'd1; c_dc=16'd2; c_cmd=8'hA0; e_n=4; e_bytes=32'h0282_0989; e_ead=16'h0070; e_b2=8'hF0; e_msk=16'h0004; end // P0D1C2A0
          10: begin c_dir=3'd2; c_dc=16'd2; c_cmd=8'hA0; e_n=4; e_bytes=32'h0282_0282; e_ead=16'h0020; e_b2=8'hF0; e_msk=16'h0004; end // P0D2C2A0
          11: begin c_dir=3'd3; c_dc=16'd2; c_cmd=8'hA0; e_n=4; e_bytes=32'h0282_FA7A; e_ead=16'hFFD0; e_b2=8'hFF; e_msk=16'h0004; end // P0D3C2A0
          12: begin c_dir=3'd3; c_dc=16'd2; c_cmd=8'hB0; e_n=2; e_bytes=32'h02FA_0000; e_ead=16'hFFD0; e_b2=8'hFF; e_msk=16'h0004; end // P0D3C2B0
          default: begin c_dir=3'd4; c_dc=16'd2; c_cmd=8'hA0; e_n=4; e_bytes=32'h0282_FA7A; e_ead=16'hFFD0; e_b2=8'hFF; e_msk=16'h0001; end // P0D4C2A0
        endcase
        gdc_csrw(16'h0020, 8'h00);
        gdc_vectw(c_dir, c_dc);
        io_a2(c_cmd);
        nb = 0;
        polls = 0;
        while (polls < 200 && nb < 8) begin
          @(negedge clk_sys); io_addr = 8'hA0; io_rd = 1'b1;
          @(negedge clk_sys); io_rd = 1'b0;
          @(negedge clk_sys); st_r = io_dout;
          if (st_r[0]) begin
            @(negedge clk_sys); io_addr = 8'hA2; io_rd = 1'b1;
            @(negedge clk_sys); io_rd = 1'b0;
            @(negedge clk_sys); dat_r = io_dout;
            rb[nb] = dat_r;
            nb = nb + 1;
            polls = 0;
          end else begin
            polls = polls + 1;
          end
        end
        check16(16'(nb), 16'(e_n), "KIT14-RDAT byte count");
        for (integer bi = 0; bi < e_n && bi < nb; bi = bi + 1)
          check16({8'h00, rb[bi]}, {8'h00, e_bytes[31 - 8*bi -: 8]}, "KIT14-RDAT data byte");
        csrr_all(rd_ead, rd_b2, rd_msk);
        check16(rd_ead, e_ead, "KIT14-RDAT CSRR EAD");
        check16({8'h00, rd_b2}, {8'h00, e_b2}, "KIT14-RDAT CSRR b2");
        check16(rd_msk, e_msk, "KIT14-RDAT CSRR mask");
      end
    end

    // ==== VERDICT ====
    $display("NOTE gdc2_write: %0d checks, %0d errors", checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_GDC2_WRITE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_GDC2_WRITE: FAIL (%0d errors over %0d checks)", errors, checks);
    end
  end

  initial begin
    #4_000_000;
    $fatal(1, "TB_PC9821_GDC2_WRITE: TIMEOUT");
  end

endmodule
