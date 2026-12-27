`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// Figures whose parameters leave the datasheet's forms draw what the Xe10 drew: every case of the Xe10's Linux captures docs/probes/LNX-XE10-GDCGC.TXT and LNX-XE10-GDCRAW.TXT (re-encoded by tools/gen/gen_gdc_raw_vectors.py) is replayed through pc9821_gdc2 and the real GVRAM over the 0xA0/0xA2 ports, and each case's dumped window of plane R and its five CSRR bytes are the machine's. A GC line counts by D1 and ends when its count reaches 0, the lines after the first are D2 long and DM's sign picks the side the area grows to (C_FF, C_FD0, C_01, C_D0); a count that never reaches 0 (D1 = 0, or D1 = -2 from an odd D) draws until a RESET (C_0F, C_FE); FIGD with GC alone draws one GC line with the FIGD pattern and ends (F_FF); the C/R byte of RESET's parameters leaves the draw pitch at its value (P_38, RESET 00 and eight parameters); a rectangle has DC + 1 sides counted by D1, the first D long, then DM with an odd number of sides left and D2 with an even number (RAW_RECT_01-03; every row has DM = D, so DM and D are not told apart there); an arc runs the D1 it is sent, axial while D + D1 >= 0 (RAW_ARC_02, RAW_ARC_03 and their _DS rows, which decide alike with the D2 sent and with the 2D the core takes). A case that ran on on the machine must still be drawing after 300 us, and every word it wrote by the RESET that ends it must be one the machine's snapshot shows. FAIL-FIRST: the core ended every GC line and rectangle side by a down-count, ignored DM, D2 and DC for them, derived D1 and D2 for arcs and kept PITCH over RESET's C/R byte.

module tb_pc9821_gdc2_raw_xe10;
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

  wire [15:0] egc_access_v = 16'h0000;
  wire [15:0] egc_fgbg_v   = 16'h0000;
  wire [15:0] egc_ope_v    = 16'h0000;
  wire [15:0] egc_fg_v     = 16'hFFFF;
  wire [15:0] egc_mask_v   = 16'hFFFF;
  wire [15:0] egc_bg_v     = 16'h0000;
  wire [15:0] egc_sft_v    = 16'h0000;
  wire [15:0] egc_leng_v   = 16'hFFFF;
  wire        egc_shift_we_v = 1'b0;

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

  // ==== DUT ====
  pc9821_gdc2 #(.SYS_CLOCK_HZ(50_000_000)) dut_gdc2 (
      .clk_sys(clk_sys), .rst_n_sys(rst_n_sys), .pixel_ce(1'b1),
      .io_wr(io_wr), .io_rd(io_rd), .io_addr(io_addr), .io_din(io_din),
      .io_dout(io_dout),
      .frame_end(1'b0), .cfg_snap(1'b0), .cfg_pending(1'b0),
      .vline(10'd0), .vtotal(10'd0), .m_vbp(6'd25), .display_page(1'b0),
      .stat_blank(1'b0), .stat_vsync(1'b0),
      .egc_mem_gate(1'b0), .grcg_cg_gate(grcg_expand),
      .access_page(1'b0),
      .mem_valid(gdc_mem_valid), .mem_ready(gdc_mem_ready),
      .mem_write(gdc_mem_write),
      .mem_route_egc(gdc_mem_route_egc), .mem_route_grcg(gdc_mem_route_grcg),
      .mem_page(gdc_mem_page), .mem_plane(gdc_mem_plane),
      .mem_offset(gdc_mem_offset), .mem_din(gdc_mem_din), .mem_be(gdc_mem_be),
      .mem_resp(gdc_mem_resp), .mem_rdata(gdc_mem_rdata),
      .gfx_line_addr(gfx_line_addr), .gfx_disp(gfx_disp), .pegc_256(1'b0)
  );

  pc9821_gvram_dut dut (
      .clk(clk_sys), .reset(!rst_n_sys),
      .access_page(1'b0),
      .win_plane(2'd0), .win_offset(15'd0),
      .cpu_din(32'd0), .cpu_be(4'd0), .cpu_line_read(1'b0),
      .cpu_valid(1'b0), .cpu_write(1'b0),
      .cpu_dout(cpu_dout), .cpu_line_word(cpu_line_word),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid),
      .cpu_line_word_valid(cpu_line_word_valid),
      .grcg_we(grcg_we), .grcg_addr(grcg_addr), .grcg_din(grcg_din),
      .grcg_expand(grcg_expand),
      .egc_gate(1'b0),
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

  `include "gdc_raw_xe10_vectors.svh"

  integer errors = 0, checks = 0;

  function [8*16-1:0] id_str(input [127:0] v);
    integer q;
    begin
      for (q = 0; q < 16; q = q + 1)
        id_str[8*q +: 8] = (v[8*q +: 8] == 8'h00) ? 8'h20 : v[8*q +: 8];
    end
  endfunction

  task automatic io_a2(input [7:0] b);
    begin
      @(negedge clk_sys); io_addr = 8'hA2; io_din = b; io_wr = 1'b1;
      @(negedge clk_sys); io_wr = 1'b0;
      @(negedge clk_sys);
    end
  endtask
  task automatic io_a0(input [7:0] b);
    begin
      @(negedge clk_sys); io_addr = 8'hA0; io_din = b; io_wr = 1'b1;
      @(negedge clk_sys); io_wr = 1'b0;
      @(negedge clk_sys);
    end
  endtask
  task automatic io_read(input [7:0] a, output [7:0] d);
    begin
      @(negedge clk_sys); io_addr = a; io_rd = 1'b1;
      @(negedge clk_sys); io_rd = 1'b0;
      @(negedge clk_sys); d = io_dout;
    end
  endtask

  function automatic [1:0] lane_of(input [1:0] gdc_plane);
    lane_of = gdc_plane - 2'd1;
  endfunction
  task automatic mem_wr(input [1:0] lane, input [13:0] w, input [15:0] v);
    begin
      case (lane)
        2'd0: begin dut.u_gmem.mem0[{1'b0, w, 1'b0}] = v[7:0]; dut.u_gmem.mem0[{1'b0, w, 1'b1}] = v[15:8]; end
        2'd1: begin dut.u_gmem.mem1[{1'b0, w, 1'b0}] = v[7:0]; dut.u_gmem.mem1[{1'b0, w, 1'b1}] = v[15:8]; end
        2'd2: begin dut.u_gmem.mem2[{1'b0, w, 1'b0}] = v[7:0]; dut.u_gmem.mem2[{1'b0, w, 1'b1}] = v[15:8]; end
        default: begin dut.u_gmem.mem3[{1'b0, w, 1'b0}] = v[7:0]; dut.u_gmem.mem3[{1'b0, w, 1'b1}] = v[15:8]; end
      endcase
    end
  endtask
  function automatic [15:0] mem_rd(input [1:0] lane, input [13:0] w);
    case (lane)
      2'd0: mem_rd = {dut.u_gmem.mem0[{1'b0, w, 1'b1}], dut.u_gmem.mem0[{1'b0, w, 1'b0}]};
      2'd1: mem_rd = {dut.u_gmem.mem1[{1'b0, w, 1'b1}], dut.u_gmem.mem1[{1'b0, w, 1'b0}]};
      2'd2: mem_rd = {dut.u_gmem.mem2[{1'b0, w, 1'b1}], dut.u_gmem.mem2[{1'b0, w, 1'b0}]};
      default: mem_rd = {dut.u_gmem.mem3[{1'b0, w, 1'b1}], dut.u_gmem.mem3[{1'b0, w, 1'b0}]};
    endcase
  endfunction

  task automatic wait_idle(output integer polls);
    reg [7:0] st;
    begin
      polls = 0;
      io_read(8'hA0, st);
      while ((st[3] || !st[2]) && polls < 4000000) begin polls = polls + 1; io_read(8'hA0, st); end
    end
  endtask
  task automatic gdc_reset;
    integer polls;
    begin
      io_a2(8'h00);
      io_a0(8'h06); io_a0(8'h26); io_a0(8'h03); io_a0(8'h11);
      io_a0(8'h83); io_a0(8'h07); io_a0(8'h90); io_a0(8'h65);
      io_a2(8'h0D);
      io_a2(8'h47); io_a0(8'd40);
      io_a2(8'h46); io_a0(8'h00);
      io_a2(8'h4A); io_a0(8'hFF); io_a0(8'hFF);
      wait_idle(polls);
    end
  endtask

  // ==== CHECKS ====
  initial begin : replay
    integer r, k, w, l, polls, bad;
    reg [9:0] wr;
    reg [7:0] st, b0, b1, b2, b3, b4;
    reg [15:0] got;
    reg [15:0] exp [0:16383];
    reg [29:0] e;
    reg [39:0] cs;

    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (4) @(negedge clk_sys);

    // ==== CHECKS ====
    for (r = 0; r < GR_N; r = r + 1) begin
      gdc_reset;
      for (l = 0; l < 4; l = l + 1)
        for (w = 0; w < 16384; w = w + 1) mem_wr(l[1:0], w[13:0], 16'h0000);
      for (w = 0; w < 16384; w = w + 1) exp[w] = 16'h0000;
      for (k = 0; k < GR_EN[r]; k = k + 1) begin
        e = GR_E[GR_EOFF[r] + k];
        exp[e[29:16]] = e[15:0];
      end
      for (k = 0; k < GR_WN[r]; k = k + 1) begin
        wr = GR_W[GR_WOFF[r] + k];
        if (wr[9]) wait_idle(polls);
        else if (wr[8]) io_a2(wr[7:0]);
        else io_a0(wr[7:0]);
      end
      bad = 0;
      if (GR_RUNON[r]) begin
        repeat (15000) @(negedge clk_sys);
        io_read(8'hA0, st);
        checks = checks + 1;
        if (!st[3]) begin
          $display("MISMATCH %0s: the figure ended (status %02x); the machine's ran on", id_str(GR_ID[r]), st);
          errors = errors + 1;
        end
        gdc_reset;
        checks = checks + 1;
        for (w = GR_LO[r]; w < GR_HI[r]; w = w + 1) begin
          got = mem_rd(2'd1, w[13:0]);
          if ((got & ~exp[w]) != 16'h0000) begin
            if (bad < 4) $display("MISMATCH %0s: word %04x got %04x, not in the machine's %04x",
                                  id_str(GR_ID[r]), w, got, exp[w]);
            bad = bad + 1;
          end
        end
      end else begin
        // A GCHRD raises DRAWING 2.24 us after its command (docs/dev/trade-candidates.md T103): wait for it first.
        polls = 0;
        io_read(8'hA0, st);
        while (!st[3] && polls < 1000) begin polls = polls + 1; io_read(8'hA0, st); end
        wait_idle(polls);
        repeat (64) @(negedge clk_sys);
        io_a2(8'hE0);
        io_read(8'hA2, b0); io_read(8'hA2, b1); io_read(8'hA2, b2); io_read(8'hA2, b3); io_read(8'hA2, b4);
        cs = GR_CSRR[r];
        checks = checks + 1;
        if ({b0, b1, b2, b3, b4} !== cs) begin
          $display("MISMATCH %0s: CSRR %02x %02x %02x %02x %02x, machine %02x %02x %02x %02x %02x", id_str(GR_ID[r]),
                   b0, b1, b2, b3, b4, cs[39:32], cs[31:24], cs[23:16], cs[15:8], cs[7:0]);
          errors = errors + 1;
        end
        checks = checks + 1;
        for (w = GR_LO[r]; w < GR_HI[r]; w = w + 1) begin
          got = mem_rd(2'd1, w[13:0]);
          if (got !== exp[w]) begin
            if (bad < 4) $display("MISMATCH %0s: word %04x got %04x machine %04x", id_str(GR_ID[r]), w, got, exp[w]);
            bad = bad + 1;
          end
        end
      end
      if (bad != 0) errors = errors + 1;
    end

    // ==== VERDICT ====
    $display("NOTE gdc2_raw_xe10: %0d cases, %0d checks, %0d errors", GR_N, checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_GDC2_RAW_XE10: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_GDC2_RAW_XE10: FAIL (%0d errors over %0d checks)", errors, checks);
    end
  end
endmodule
