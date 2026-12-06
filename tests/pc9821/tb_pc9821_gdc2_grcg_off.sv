`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// A graphics-GDC draw that starts with the GRCG armed keeps the GRCG route and the RMW/TDW choice it started with for every unit, even when the guest turns the GRCG off (OUT 0x7C,0x00) while the draw is still walking, as NP2kai's gdcpset_prepare picks withrmw/withtdw once per draw from grcg.gdcwithgrcg (io/gdc_pset.c:130-137, written by io/crtc.c:28): a 64-unit dir-0 WRITE under GRCG RMW mode 0xC0 (tiles B=FF R=00 G=FF E=00) over words pre-filled F0F0, with the off write landing while the engine is mid-walk (asserted, so the case is not vacuous), finishes (DRAWING drops) and every one of the 64 words reads NP2kai withrmw's (old & ~data) | (tile & data) on all four planes - B and G F0F1, R and E F0F0 (io/gdc_pset.c:63-77) - never a TDW tile word or a plain single-plane store; and a CPU GVRAM store after the draw is answered. The same holds for a TDW draw (mode 0x80, tiles 33/55/00/00: every word the tile word on every plane, io/gdc_pset.c:51-61). FAIL-FIRST: with the GRCG's store accept gated by its live mode bit 7 (the pre-fix pc9821_grcg), the first unit visited after the off write is never accepted, the GVRAM port share holds the visit forever and the bench times out.

module tb_pc9821_gdc2_grcg_off;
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
  pc9821_gdc2 dut_gdc2 (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din),
      .io_dout(io_dout),
      .frame_end(1'b0), .cfg_snap(1'b0), .cfg_pending(1'b0),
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
  task automatic gdc_wait_idle;
    begin
      @(negedge clk_sys);
      while ((dut_gdc2.d_state !== 3'd0) || (dut_gdc2.pend_valid !== 1'b0) ||
             (dut_gdc2.cf_cnt !== 5'd0) || (dut_gdc2.cf_pop_v !== 1'b0))
        @(negedge clk_sys);
      repeat (4) @(negedge clk_sys);
    end
  endtask

  task automatic wait_idle_bounded(input [1023:0] what);
    integer n;
    begin
      n = 0;
      @(negedge clk_sys);
      while (((dut_gdc2.d_state !== 3'd0) || (dut_gdc2.pend_valid !== 1'b0) ||
              (dut_gdc2.cf_cnt !== 5'd0) || (dut_gdc2.cf_pop_v !== 1'b0)) && (n < 200000)) begin
        @(negedge clk_sys);
        n = n + 1;
      end
      if (n >= 200000)
        $fatal(1, "TB_PC9821_GDC2_GRCG_OFF: FAIL (%0s: the draw never finished - GVRAM port hung)", what);
      repeat (4) @(negedge clk_sys);
    end
  endtask

  // One 64-unit dir-0 WRITE through the GRCG with the GRCG turned off mid-walk.
  task automatic off_case(input [1023:0] name, input [7:0] mode,
                          input [7:0] tb, input [7:0] tr, input [7:0] tg, input [7:0] te,
                          input [15:0] eb, input [15:0] er, input [15:0] eg, input [15:0] ee);
    integer k, p;
    reg [15:0] w, exp_w;
    begin
      for (k = 0; k < 64; k = k + 1)
        for (p = 0; p < 4; p = p + 1)
          cpu_wr_word(p[1:0], 15'h1000 + 15'd80 * k[14:0], 16'hF0F0);
      grcg_wr(8'h7C, mode);
      grcg_wr(8'h7E, tb);
      grcg_wr(8'h7E, tr);
      grcg_wr(8'h7E, tg);
      grcg_wr(8'h7E, te);
      io_a2(8'h47); io_a0(8'd40);
      gdc_csrw(16'h8800, 8'h00);
      gdc_mask(16'h0080);
      gdc_vectw(3'd0, 16'd63);
      gdc_write2(8'h20, 8'hFF, 8'hFF);
      grcg_wr(8'h7C, 8'h00);
      checks = checks + 1;
      if ((dut_gdc2.d_state === 3'd0) || (dut_gdc2.d_left == 16'd0))
        fail("the GRCG-off write did not land mid-walk (vacuous case)");
      if (dut_gdc2.mem_route_grcg !== 1'b1)
        fail("the draw did not take the GRCG route");
      wait_idle_bounded(name);
      for (k = 0; k < 64; k = k + 1)
        for (p = 0; p < 4; p = p + 1) begin
          cpu_rd_word(p[1:0], 15'h1000 + 15'd80 * k[14:0], w);
          exp_w = (p == 0) ? eb : (p == 1) ? er : (p == 2) ? eg : ee;
          check16(w, exp_w, name);
        end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    reg [15:0] w;

    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (4) @(negedge clk_sys);

    // NP2kai withrmw (io/gdc_pset.c:63-77): data = the unit's pixel (CPU word bit 0x0001 for MASK 0x0080), each plane (old & ~data) | (tile & data).
    $display("CHECK 1: GRCG RMW draw, GRCG turned off mid-walk");
    off_case("RMW draw, GRCG off mid-walk", 8'hC0, 8'hFF, 8'h00, 8'hFF, 8'h00, 16'hF0F1, 16'hF0F0, 16'hF0F1, 16'hF0F0);

    // NP2kai withtdw (io/gdc_pset.c:51-61): the tile word to every plane, whatever the pixel.
    $display("CHECK 2: GRCG TDW draw, GRCG turned off mid-walk");
    off_case("TDW draw, GRCG off mid-walk", 8'h80, 8'h33, 8'h55, 8'h00, 8'h00, 16'h3333, 16'h5555, 16'h0000, 16'h0000);

    $display("CHECK 3: the CPU's GVRAM port still answers, plain");
    cpu_wr_word(2'd2, 15'h0200, 16'hA55A);
    cpu_rd_word(2'd2, 15'h0200, w);
    check16(w, 16'hA55A, "plain CPU store after the draws");

    // ==== VERDICT ====
    $display("NOTE gdc2_grcg_off: %0d checks, %0d errors", checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_GDC2_GRCG_OFF: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_GDC2_GRCG_OFF: FAIL (%0d errors over %0d checks)", errors, checks);
    end
  end

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_GDC2_GRCG_OFF: TIMEOUT");
  end

endmodule
