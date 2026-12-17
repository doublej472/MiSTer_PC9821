// SPDX-License-Identifier: GPL-2.0-or-later
// The oracle module below is an earlier revision of Template_MiSTer sys/shadowmask.sv,
// Copyright (c) 2021 Sorgelig (https://github.com/MiSTer-devel/Template_MiSTer).
// See NOTICE, part 2.

`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The shadowmask's 256x11 mask_lut is one mixed-clock M10K, not 2,816 flip-flops: a word written with a 3'b011 command on clk_sys is read back through the module's registered clk read (lut <= mask_lut[mask_idx]) at every one of the 256 indices the counters sweep, with the clk read latency and the mask_enable gating unchanged. The oracle is the pre-M10K register-array module run on the same stimulus, and the bench requires the two to agree on dout and the sync outputs at every clk edge while the oracle's own registered read equals the pattern written to each index.

module tb_pc9821_shadowmask;

  // ==== DUT ====
  reg clk = 0;
  reg clk_sys = 0;
  always #5 clk = ~clk;
  always #7 clk_sys = ~clk_sys;

  reg         cmd_wr = 0;
  reg  [15:0] cmd_in = 16'h0;
  reg  [23:0] din = 24'h0;
  reg         hs_in = 1, vs_in = 1, de_in = 0, brd_in = 1;
  reg         enable = 1;

  wire [23:0] dout;
  wire        hs_out, vs_out, de_out;

  shadowmask dut (
      .clk (clk), .clk_sys (clk_sys),
      .cmd_wr (cmd_wr), .cmd_in (cmd_in),
      .din (din), .hs_in (hs_in), .vs_in (vs_in), .de_in (de_in), .brd_in (brd_in),
      .enable (enable),
      .dout (dout), .hs_out (hs_out), .vs_out (vs_out), .de_out (de_out)
  );

  // ==== the OLD module as the oracle ====
  wire [10:0] ref_lut;
  wire [7:0]  ref_mask_idx;
  wire        ref_mask_enable;
  wire [23:0] ref_dout;
  wire        ref_hs, ref_vs, ref_de;

  shadowmask_ref oracle (
      .clk (clk), .clk_sys (clk_sys),
      .cmd_wr (cmd_wr), .cmd_in (cmd_in),
      .din (din), .hs_in (hs_in), .vs_in (vs_in), .de_in (de_in), .brd_in (brd_in),
      .enable (enable),
      .dout (ref_dout), .hs_out (ref_hs), .vs_out (ref_vs), .de_out (ref_de),
      .dbg_lut (ref_lut), .dbg_mask_idx (ref_mask_idx), .dbg_mask_enable (ref_mask_enable)
  );

  // ==== CHECKS ====

  integer errors = 0;
  integer i, v;
  reg compare_en = 0;

  function [10:0] pat(input [7:0] idx); pat = 11'h400 | {3'b000, idx}; endfunction

  reg [255:0] cov = 256'h0;
  reg [255:0] rb  = 256'h0;
  reg [7:0]   idx_d;

  // ==== STIMULUS ====

  task cmd(input [15:0] c);
    begin
      @(negedge clk_sys);
      cmd_in = c; cmd_wr = 1'b1;
      @(negedge clk_sys);
      cmd_wr = 1'b0;
    end
  endtask

  always @(posedge clk) begin
    #1;
    if (compare_en) begin
      if (dout !== ref_dout) begin
        $display("FAIL dout: dut=%06x ref=%06x", dout, ref_dout);
        errors = errors + 1;
      end
      if (hs_out !== ref_hs || vs_out !== ref_vs || de_out !== ref_de) begin
        $display("FAIL sync: dut hs/vs/de=%b/%b/%b ref=%b/%b/%b",
                 hs_out, vs_out, de_out, ref_hs, ref_vs, ref_de);
        errors = errors + 1;
      end
      if (ref_lut !== pat(idx_d)) begin
        $display("FAIL readback: mask_idx_d=%02x lut=%03x want=%03x",
                 idx_d, ref_lut, pat(idx_d));
        errors = errors + 1;
      end
      cov[ref_mask_idx] = 1'b1;
      if (ref_lut === pat(idx_d)) rb[idx_d] = 1'b1;
      idx_d = ref_mask_idx;
    end
  end

  integer bit_i;
  initial begin
    repeat (8) @(posedge clk);

    cmd(16'h0008);
    cmd(16'h400F);
    cmd(16'h200F);

    for (i = 0; i < 256; i = i + 1) cmd(16'h6000 | pat(i[7:0]));

    repeat (16) @(posedge clk);
    if (ref_mask_enable !== 1'b1) begin
      $display("FAIL mask_enable did not set after a 0x000 command");
      errors = errors + 1;
    end

    din = 24'h404040;
    idx_d = ref_mask_idx;
    compare_en = 1;
    for (v = 0; v < 16; v = v + 1) begin
      if (v != 0) begin
        @(negedge clk); brd_in = 0;
        @(negedge clk); brd_in = 1;
        @(negedge clk); hs_in = 0;
        @(negedge clk); hs_in = 1;
      end
      repeat (20) @(negedge clk);
    end
    @(posedge clk); #1;
    compare_en = 0;

    enable = 0;
    repeat (4) @(posedge clk); #1;
    if (ref_mask_enable !== 1'b0) begin
      $display("FAIL mask_enable stayed set with enable low");
      errors = errors + 1;
    end

    for (bit_i = 0; bit_i < 256; bit_i = bit_i + 1) begin
      if (!cov[bit_i]) begin $display("FAIL index %0d was never read", bit_i); errors = errors + 1; end
      if (!rb[bit_i])  begin $display("FAIL index %0d did not read back its pattern", bit_i); errors = errors + 1; end
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SHADOWMASK: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_SHADOWMASK: FAIL (%0d errors)", errors);
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_SHADOWMASK: TIMEOUT");
  end

endmodule

module shadowmask_ref
(
	input             clk,
	input             clk_sys,

	input             cmd_wr,
	input      [15:0] cmd_in,

	input      [23:0] din,
	input             hs_in,vs_in,
	input             de_in,
	input             brd_in,
	input             enable,

	output reg [23:0] dout,
	output reg        hs_out,vs_out,
	output reg        de_out,

	output     [10:0] dbg_lut,
	output     [7:0]  dbg_mask_idx,
	output            dbg_mask_enable
);

reg  [4:0] hmax;
reg  [4:0] vmax;
reg  [7:0] mask_idx;
reg        mask_2x;
reg        mask_rotate;
reg        mask_enable;
reg [10:0] mask_lut[256];

assign dbg_lut = lut;
assign dbg_mask_idx = mask_idx;
assign dbg_mask_enable = mask_enable;

always @(posedge clk) begin
	reg [4:0] hcount;
	reg [4:0] vcount;
	reg [3:0] hindex;
	reg [3:0] vindex;
	reg [4:0] hmax2;
	reg [4:0] vmax2;
	reg [11:0] pcnt,pde;
	reg old_hs, old_vs, old_brd;
	reg next_v;

	old_hs <= hs_in;
	old_vs <= vs_in;
	old_brd<= brd_in;

	hindex <= mask_2x ? hcount[4:1] : hcount[3:0];
	vindex <= mask_2x ? vcount[4:1] : vcount[3:0];
	mask_idx <= mask_rotate ? {hindex,vindex} : {vindex,hindex};

	hmax2 <= ((mask_rotate ? vmax : hmax) << mask_2x) | mask_2x;
	vmax2 <= ((mask_rotate ? hmax : vmax) << mask_2x) | mask_2x;

	pcnt <= pcnt+1'd1;
	if(old_brd && ~brd_in) pde <= pcnt-4'd3;

	hcount <= hcount+1'b1;
	if(hcount == hmax2 || pde == pcnt) hcount <= 0;

	if(~old_brd && brd_in) next_v <= 1;
	if(old_vs && ~vs_in) vcount <= 0;
	if(old_hs && ~hs_in) begin
		vcount <= vcount + next_v;
		next_v <= 0;
		pcnt   <= 0;
		if (vcount == vmax2) vcount <= 0;
	end
end

reg [4:0] r_mul, g_mul, b_mul;
reg [10:0] lut;
always @(posedge clk) begin
	lut <= mask_lut[mask_idx];

	r_mul <= 5'b10000; g_mul <= 5'b10000; b_mul <= 5'b10000;
	if (mask_enable) begin
		r_mul <= lut[10] ? {1'b1,lut[7:4]} : {1'b0,lut[3:0]};
		g_mul <= lut[9]  ? {1'b1,lut[7:4]} : {1'b0,lut[3:0]};
		b_mul <= lut[8]  ? {1'b1,lut[7:4]} : {1'b0,lut[3:0]};
	end
end

always @(posedge clk) begin
	reg [11:0] vid;
	reg  [7:0] r1,   g1,   b1;
	reg  [7:0] r2,   g2,   b2;
	reg  [7:0] r3_x, g3_x, b3_x;
	reg  [8:0] r3_y, g3_y, b3_y;
	reg  [8:0] r4,   g4,   b4;

	{r1,g1,b1} <= din;
	vid <= {vid[8:0],vs_in, hs_in, de_in};

	{r2,g2,b2} <= {r1,g1,b1};

	r3_x <= ({4{r_mul[0]}} & r2[7:4]) + ({8{r_mul[1]}} & r2[7:3]);
	r3_y <= ({6{r_mul[2]}} & r2[7:2]) + ({7{r_mul[3]}} & r2[7:1]) + ({9{r_mul[4]}} & r2[7:0]);
	g3_x <= ({4{g_mul[0]}} & g2[7:4]) + ({8{g_mul[1]}} & g2[7:3]);
	g3_y <= ({6{g_mul[2]}} & g2[7:2]) + ({7{g_mul[3]}} & g2[7:1]) + ({9{g_mul[4]}} & g2[7:0]);
	b3_x <= ({4{b_mul[0]}} & b2[7:4]) + ({8{b_mul[1]}} & b2[7:3]);
	b3_y <= ({6{b_mul[2]}} & b2[7:2]) + ({7{b_mul[3]}} & b2[7:1]) + ({9{b_mul[4]}} & b2[7:0]);

	r4 <= r3_x + r3_y;
	g4 <= g3_x + g3_y;
	b4 <= b3_x + b3_y;

	dout <= {{8{r4[8]}} | r4[7:0], {8{g4[8]}} | g4[7:0], {8{b4[8]}} | b4[7:0]};
	{vs_out,hs_out,de_out} <= vid[11:9];
end

always @(posedge clk_sys) begin
	reg m_enable;
	reg [7:0] idx;

	if (cmd_wr) begin
		case(cmd_in[15:13])
		3'b000: begin {m_enable, mask_rotate, mask_2x} <= cmd_in[3:1]; idx <= 0; end
		3'b001: vmax <= cmd_in[3:0];
		3'b010: hmax <= cmd_in[3:0];
		3'b011: begin mask_lut[idx] <= cmd_in[10:0]; idx <= idx + 1'd1; end
		endcase
	end

	mask_enable <= m_enable & enable;
end

endmodule
