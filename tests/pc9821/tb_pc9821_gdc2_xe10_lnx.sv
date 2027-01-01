`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The graphics GDC replays the reference Xe10's Linux probe rows (docs/probes/LNX-XE10-GDCWCMD.TXT, LNX-XE10-GDCGRCG.TXT and LNX-XE10-GDCPITCH.TXT, re-encoded step for step by tools/gen/gen_xe10_lnx_vectors.py) over the 0xA0/0xA2 ports, the GRCG ports and plane-window CPU byte stores against the real GVRAM, and every dumped byte and every CSRR byte is the machine's: RDAT sets the drawing mode the next FIGD uses, as WDAT does (after WDAT SET, RDAT A2 makes a 16-dot line CLEAR with DC 0 and DC 1; after CLEAR, RDAT A3 makes it SET); GRCG TDW and RMW with plane enables on a 4-dot line in REPLACE, COMPLEMENT, CLEAR and SET, and on CPU byte stores; and the draw's y step is PITCH, halved by DGD, at 5 MHz as at 2.5 MHz. FAIL-FIRST: the 5 MHz row with DGD 0 fails where the core stepped 40 words at 5 MHz (CSRR 70 40 against the machine's c0 40, the second dot 80 bytes early). Status reads, RDAT's data bytes and the 0x9A0 reads are replayed, not checked.

module tb_pc9821_gdc2_xe10_lnx;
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

  reg  [1:0]  gdc_clk = 2'b00;
  reg  [1:0]  win_plane = 2'd0;
  reg  [14:0] win_offset = 15'd0;
  reg  [31:0] cpu_din = 32'd0;
  reg  [3:0]  cpu_be = 4'd0;
  reg         cpu_valid = 1'b0;
  reg         cpu_write = 1'b1;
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
      .io_dout(io_dout), .gdc_5m(gdc_clk[0] && gdc_clk[1]),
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
      .win_plane(win_plane), .win_offset(win_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be), .cpu_line_read(1'b0),
      .cpu_valid(cpu_valid), .cpu_write(cpu_write),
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


  `include "gdc2_xe10_lnx_vectors.svh"

  integer errors = 0, checks = 0;

  function automatic [1:0] lane_at(input [19:0] a);
    lane_at = (a >= 20'hE0000) ? 2'd3 : (a >= 20'hB8000) ? 2'd2 : (a >= 20'hB0000) ? 2'd1 : 2'd0;
  endfunction
  // One CPU byte store/load through the plane window.
  task automatic cpu_store(input [19:0] a, input [7:0] v);
    begin
      @(negedge clk_sys);
      win_plane = lane_at(a); win_offset = {a[14:2], 2'b00};
      cpu_be = 4'b0001 << a[1:0]; cpu_din = {4{v}}; cpu_write = 1'b1; cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk_sys);
      @(negedge clk_sys); cpu_valid = 1'b0; cpu_be = 4'd0;
      repeat (2) @(posedge clk_sys);
    end
  endtask
  task automatic cpu_load(input [19:0] a, output [7:0] v);
    begin
      @(negedge clk_sys);
      win_plane = lane_at(a); win_offset = {a[14:2], 2'b00};
      cpu_be = 4'b0001 << a[1:0]; cpu_din = 32'd0; cpu_write = 1'b0; cpu_valid = 1'b1;
      while (!cpu_ready) @(negedge clk_sys);
      @(negedge clk_sys); cpu_valid = 1'b0; cpu_be = 4'd0;
      while (!cpu_resp_valid) @(negedge clk_sys);
      v = cpu_dout[{a[1:0], 3'b000} +: 8];
      @(negedge clk_sys);
    end
  endtask

  // ==== CHECKS ====
  initial begin : replay
    integer i, k, n;
    reg [7:0] st, v, g;
    repeat (4) @(negedge clk_sys);
    rst_n_sys = 1;
    repeat (4) @(negedge clk_sys);
    for (i = 0; i < XL_N; i = i + 1) begin
      case (XL_OP[i])
        3'd0: $display("NOTE %0s", XL_TXT[i]);
        3'd1: case (XL_A[i])
          20'h000A0: io_a0(XL_B[i][7:0]);
          20'h000A2: io_a2(XL_B[i][7:0]);
          20'h0007C, 20'h0007E: begin
            @(negedge clk_sys); grcg_addr = XL_A[i][7:0]; grcg_din = XL_B[i][7:0]; grcg_we = 1'b1;
            @(negedge clk_sys); grcg_we = 1'b0;
          end
          // 0x6A num 0x41 and 0x42: the two GDC clock bits (NP2kai io/gdc.c gdc_o6a).
          20'h0006A: if (XL_B[i][7:1] == 7'h41) gdc_clk[0] = XL_B[i][0];
                     else if (XL_B[i][7:1] == 7'h42) gdc_clk[1] = XL_B[i][0];
          default: ;
        endcase
        3'd2: begin
          v = 8'h00;
          if (XL_A[i] == 20'h000A0 || XL_A[i] == 20'h000A2) io_read(XL_A[i][7:0], v);
          if (XL_B[i][0]) begin
            checks = checks + 1;
            if (v !== XL_D[XL_OFF[i]][7:0]) begin
              $display("MISMATCH step %0d (%0s): %02x, Xe10 %02x", i, XL_TXT[i], v, XL_D[XL_OFF[i]][7:0]);
              errors = errors + 1;
            end
          end else if (XL_A[i] == 20'h000A2) $display("NOTE step %0d (%0s) = %02x", i, XL_TXT[i], v);
        end
        3'd3: for (k = 0; k < XL_B[i]; k = k + 1) cpu_store(XL_A[i] + k[19:0], XL_D[XL_OFF[i] + k][7:0]);
        3'd4: begin
          n = 0;
          for (k = 0; k < XL_B[i]; k = k + 1) begin
            cpu_load(XL_A[i] + k[19:0], g);
            if (XL_D[XL_OFF[i] + k][8]) $write("%02x%0s", g, (k % 16 == 15 || k + 1 == XL_B[i]) ? "\n" : " ");
            else if (g !== XL_D[XL_OFF[i] + k][7:0]) begin
              if (n < 4) $display("MISMATCH step %0d (%0s) byte %0d: %02x, Xe10 %02x", i, XL_TXT[i], k, g,
                                  XL_D[XL_OFF[i] + k][7:0]);
              n = n + 1;
            end
          end
          if (XL_D[XL_OFF[i]][8]) ;
          else begin
            checks = checks + 1;
            if (n != 0) errors = errors + 1;
          end
        end
        3'd5: begin
          k = 0;
          io_read(XL_A[i][7:0], st);
          while (((st & XL_B[i][15:8]) != XL_B[i][7:0]) && k < 1000000) begin
            io_read(XL_A[i][7:0], st);
            k = k + 1;
          end
          if (k == 1000000) $display("NOTE step %0d: poll timed out, status %02x", i, st);
        end
        default: ;
      endcase
    end
    // ==== VERDICT ====
    $display("NOTE gdc2_xe10_lnx: %0d steps, %0d checks, %0d errors", XL_N, checks, errors);
    if (errors == 0) begin
      $display("TB_PC9821_GDC2_XE10_LNX: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_GDC2_XE10_LNX: FAIL (%0d errors over %0d checks)", errors, checks);
  end

  initial begin
    #2_000_000_000;
    $fatal(1, "TB_PC9821_GDC2_XE10_LNX: TIMEOUT");
  end
endmodule
