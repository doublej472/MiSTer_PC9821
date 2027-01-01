`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_GVRAM_SHARE_FAIR: pc9821_gvram_share grants a pending GDC visit within a bounded number of consecutive CPU accepts even when cpu_req stays continuously asserted, never switches gvr_valid mid-request while gvr_ready is low, routes read responses to their respective owner, and qualifies cpu_line_word_valid with !resp_gdc_q.

`default_nettype none

module tb_pc9821_gvram_share_fair;
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg reset = 1'b1;

  reg         cpu_req = 1'b0, cpu_write = 1'b0, cpu_line_read = 1'b0, cpu_page = 1'b0;
  reg  [1:0]  cpu_plane = 2'd0;
  reg  [14:0] cpu_offset = 15'd0;
  reg  [31:0] cpu_din = 32'd0;
  reg  [3:0]  cpu_be = 4'hF;

  reg         gdc_valid = 1'b0, gdc_write = 1'b0, gdc_route_egc = 1'b0, gdc_route_grcg = 1'b0, gdc_page = 1'b0;
  reg  [1:0]  gdc_plane = 2'd0;
  reg  [14:0] gdc_offset = 15'd0;
  reg  [31:0] gdc_din = 32'd0;
  reg  [3:0]  gdc_be = 4'hF;

  wire        cpu_ready, cpu_resp_valid, cpu_line_word_valid;
  wire [31:0] cpu_dout, cpu_line_word;
  wire        gdc_ready, gdc_resp_valid;
  wire [31:0] gdc_rdata;

  wire        gvr_valid, gvr_write, gvr_line_read, gvr_page;
  wire [1:0]  gvr_plane;
  wire [14:0] gvr_offset;
  wire [31:0] gvr_din;
  wire [3:0]  gvr_din_z, gvr_din_f, gvr_be;
  wire        gvr_gate_egc, gvr_gate_grcg, gvr_gate_tcr;
  reg         gvr_ready = 1'b0, gvr_resp_valid = 1'b0, gvr_line_word_valid = 1'b0;
  reg  [31:0] gvr_dout = 32'd0, gvr_line_word = 32'hA5A5_5A5A;

  // ==== DUT ====
  pc9821_gvram_share dut (
      .clk(clk), .reset(reset),
      .cpu_req(cpu_req), .cpu_write(cpu_write), .cpu_line_read(cpu_line_read),
      .cpu_page(cpu_page), .cpu_plane(cpu_plane), .cpu_offset(cpu_offset),
      .cpu_din(cpu_din), .cpu_be(cpu_be),
      .gate_egc(1'b0), .gate_grcg(1'b0), .gate_tcr(1'b0),
      .cpu_ready(cpu_ready), .cpu_resp_valid(cpu_resp_valid), .cpu_dout(cpu_dout),
      .cpu_line_word_valid(cpu_line_word_valid), .cpu_line_word(cpu_line_word),
      .gdc_valid(gdc_valid), .gdc_write(gdc_write), .gdc_route_egc(gdc_route_egc),
      .gdc_route_grcg(gdc_route_grcg), .gdc_page(gdc_page), .gdc_plane(gdc_plane),
      .gdc_offset(gdc_offset), .gdc_din(gdc_din), .gdc_be(gdc_be),
      .gdc_ready(gdc_ready), .gdc_resp_valid(gdc_resp_valid), .gdc_rdata(gdc_rdata),
      .gvr_valid(gvr_valid), .gvr_write(gvr_write), .gvr_line_read(gvr_line_read),
      .gvr_page(gvr_page), .gvr_plane(gvr_plane), .gvr_offset(gvr_offset),
      .gvr_din(gvr_din), .gvr_din_z(gvr_din_z), .gvr_din_f(gvr_din_f), .gvr_be(gvr_be),
      .gvr_gate_egc(gvr_gate_egc), .gvr_gate_grcg(gvr_gate_grcg), .gvr_gate_tcr(gvr_gate_tcr),
      .gvr_ready(gvr_ready), .gvr_resp_valid(gvr_resp_valid), .gvr_dout(gvr_dout),
      .gvr_line_word_valid(gvr_line_word_valid), .gvr_line_word(gvr_line_word)
  );

  integer errors = 0;

  // Stability check: when gvr_valid && !gvr_ready, gvr_valid and gvr_offset must hold on the next clock.
  reg        prev_wait = 1'b0;
  reg [14:0] prev_off  = 15'd0;
  always @(posedge clk) begin
    if (reset) begin
      prev_wait <= 1'b0;
    end else begin
      if (prev_wait && (!gvr_valid || (gvr_offset !== prev_off))) begin
        $display("FAIL gvr_valid/gvr_offset changed while gvr_ready was low (prev_off=%04x now=%04x valid=%b)",
                 prev_off, gvr_offset, gvr_valid);
        errors = errors + 1;
      end
      prev_wait <= gvr_valid && !gvr_ready;
      prev_off  <= gvr_offset;
    end
  end

  // ==== CHECKS ====
  integer cyc, cpu_acc, gdc_acc;
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;

    // 1. Continuous back-to-back CPU writes with multi-cycle gvr_ready wait states + pending GDC write.
    cpu_req    = 1'b1;
    cpu_write  = 1'b1;
    cpu_offset = 15'h0100;
    cpu_din    = 32'h1122_3344;
    gdc_valid  = 1'b1;
    gdc_write  = 1'b1;
    gdc_offset = 15'h0200;
    gdc_din    = 32'hDEAD_BEEF;

    cpu_acc = 0;
    gdc_acc = 0;
    for (cyc = 0; cyc < 120; cyc = cyc + 1) begin
      @(negedge clk);
      gvr_ready = (cyc % 3 == 2);
      #1;
      if (cpu_ready) begin
        cpu_acc = cpu_acc + 1;
      end
      if (gdc_ready) begin
        gdc_acc = gdc_acc + 1;
      end
      @(posedge clk);
      #1;
      if (cpu_acc > 0 && (cyc % 3 == 2) && gdc_acc == 0) begin
        cpu_offset = cpu_offset + 15'd1;
      end
      if (gdc_acc > 0) begin
        gdc_valid = 1'b0;
        cyc = 120;
      end
    end
    if (gdc_acc != 1) begin
      $display("FAIL GDC write was starved under continuous cpu_req (cpu_acc=%0d, gdc_acc=%0d)", cpu_acc, gdc_acc);
      errors = errors + 1;
    end
    if (cpu_acc < 16 || cpu_acc > 17) begin
      $display("FAIL unexpected CPU accepts before GDC grant: %0d (want 16)", cpu_acc);
      errors = errors + 1;
    end

    // 2. While a GDC read owns the response channel (resp_gdc_q == 1), cpu_line_word_valid must be masked.
    @(negedge clk);
    cpu_req = 1'b0;
    gdc_valid = 1'b1;
    gdc_write = 1'b0;
    gdc_offset = 15'h0300;
    gvr_ready = 1'b0;
    @(posedge clk); // grant GDC
    @(negedge clk);
    gvr_ready = 1'b1;
    @(posedge clk); // GDC read accepted -> resp_gdc_q <= 1
    @(negedge clk);
    gdc_valid = 1'b0;
    gvr_ready = 1'b0;
    gvr_line_word_valid = 1'b1;
    #1;
    if (cpu_line_word_valid !== 1'b0) begin
      $display("FAIL cpu_line_word_valid asserted while resp_gdc_q=1");
      errors = errors + 1;
    end
    gvr_line_word_valid = 1'b0;
    gvr_resp_valid = 1'b1;
    gvr_dout = 32'hCAFE_BABE;
    #1;
    if (!gdc_resp_valid || cpu_resp_valid || gdc_rdata !== 32'hCAFE_BABE) begin
      $display("FAIL GDC read response misrouted (gdc=%b cpu=%b data=%08x)", gdc_resp_valid, cpu_resp_valid, gdc_rdata);
      errors = errors + 1;
    end
    @(posedge clk);

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_GVRAM_SHARE_FAIR: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_GVRAM_SHARE_FAIR: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_GVRAM_SHARE_FAIR: TIMEOUT");
  end
endmodule

`default_nettype wire
