`timescale 1ns/1ps
`include "sdram_sync_bench.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_SDRAM_GD: with ADQM=1 a G3 gather request is serviced as a WRITE-ONLY session - one BankActivate, NO half READs, one masked half WRITE per touched half (the byte mask on A[12:11]) with auto-precharge on the last write alone - so K same-row byte stores cost 1 ACT and K WRITEs where the RMW session costs K extra READs, and every stored byte lands byte-exact with the dword's other lanes preserved by the mask. A session that touches fewer than two halves is padded with fully masked WRITEs (DQM = 11 on A[12:11]) to two, so its auto-precharge comes tWR after a write at tRCD+1 and the precharge begins after tRAS (AS4C32M16SB datasheet Rev 1.4 Table 16 and its WRITE-with-auto-precharge rule; the -7 chip model checks it), and a session whose every byte enable is 0 still issues its two masked WRITEs and closes its row, leaving memory unchanged (an open bank under the next ACT is a protocol violation the chip model fails on).

// ==== DUT ====

module tb_pc9821_sdram_gd;
  localparam integer CAS = 2;
  localparam integer GK = 4;
  localparam integer GENT_W = 27 + 32 + 4;

  // ==== DUT ====
  reg clk_sys = 0;
  always #10 clk_sys = ~clk_sys;
  wire clk = clk_sys;
  reg reset = 1;
  reg resetn = 0;

  reg         valid0 = 0, wr0 = 0, gath0 = 0;
  reg  [26:0] addr0 = 0;
  reg  [31:0] din0 = 0;
  reg   [3:0] be0 = 4'hF;
  reg   [3:0] burst0 = 4'd1;
  reg [440:0] gath0_extra = 441'd0;
  wire        ready0;
  wire [31:0] dout0;
  wire        resp_valid0;

  wire [15:0] DQ;
  wire [12:0] SDRAM_A;
  wire  [1:0] SDRAM_BA, SDRAM_DQM;
  wire        nWE, nRAS, nCAS, nCS, CKE;
  wire        busy;

  sdram_backend #(
      .SYS_CLOCK_HZ(`TB_SDRAM_FREQ), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(GK)
  ) backend (
      .clk(clk_sys), .reset(~resetn), .warm_reset(1'b0),
      .refresh_allowed(1'b1), .busy(busy), .sdram_size(2'd2),
      .mem0_valid(valid0), .mem0_ready(ready0), .mem0_write(wr0), .mem0_addr(addr0),
      .mem0_din(din0), .mem0_din_hi(32'd0), .mem0_gath(gath0), .mem0_gath_extra(gath0_extra),
      .mem0_dout(dout0), .mem0_resp_valid(resp_valid0),
      .mem0_be(be0), .mem0_burst(burst0),
      .mem1_valid(1'b0), .mem1_ready(), .mem1_addr(27'd0),
      .mem1_dout(), .mem1_resp_valid(), .mem1_burst(4'd1),
      .mem2_valid(1'b0), .mem2_ready(), .mem2_write(1'b0), .mem2_addr(27'd0), .mem2_din(32'd0),
      .mem2_dout(), .mem2_resp_valid(), .mem2_be(4'hF),
      .mem3_valid(1'b0), .mem3_ready(), .mem3_addr(27'd0),
      .mem3_dout(), .mem3_resp_valid(), .mem3_burst(4'd1),
      .sdram_dq(DQ), .sdram_a(SDRAM_A), .sdram_dqm(SDRAM_DQM), .sdram_ba(SDRAM_BA),
      .sdram_nwe(nWE), .sdram_nras(nRAS), .sdram_ncas(nCAS), .sdram_ncs(nCS),
      .sdram_cke(CKE)
  );

  sdram_chip_model #(.CAS(CAS), .T_RP(`TB_CHIP_TRP), .T_WR(`TB_CHIP_TWR),
                   .FREQ_HZ(`TB_SDRAM_FREQ), .GRADE(7)) chip (
      .clk(clk_sys), .DQ(DQ), .A(SDRAM_A), .BA(SDRAM_BA),
      .nRAS(nRAS), .nCAS(nCAS), .nWE(nWE), .nCS(nCS)
  );

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_SDRAM_GD: FAIL watchdog (the run did not finish)");
  end

  // ==== CHECKS ====
  integer errors = 0;

  integer c_act = 0, c_rd = 0, c_wr = 0, c_wr_ap = 0, c_wr_m = 0;
  reg     count_on = 0;
  always @(posedge clk) begin
    if (count_on && !nCS) begin
      if (!nRAS && nCAS && nWE) c_act <= c_act + 1;
      if (nRAS && !nCAS && nWE) c_rd  <= c_rd + 1;
      if (nRAS && !nCAS && !nWE) begin
        c_wr <= c_wr + 1;
        if (SDRAM_A[10]) c_wr_ap <= c_wr_ap + 1;
        if (SDRAM_A[12:11] == 2'b11) c_wr_m <= c_wr_m + 1;
      end
    end
  end

  task automatic counts_start;
    begin
      count_on = 1'b0;
      @(negedge clk);
      c_act = 0; c_rd = 0; c_wr = 0; c_wr_ap = 0; c_wr_m = 0;
      count_on = 1'b1;
    end
  endtask
  task automatic counts_stop;
    begin
      @(negedge clk);
      count_on = 1'b0;
    end
  endtask

  task automatic fail(input [1023:0] what);
    begin
      errors = errors + 1;
      $display("FAIL sdram_gd: %0s", what);
    end
  endtask

  function automatic [440:0] pack_extras(
      input [26:0] a1, input [31:0] d1, input [3:0] b1,
      input [26:0] a2, input [31:0] d2, input [3:0] b2,
      input [26:0] a3, input [31:0] d3, input [3:0] b3);
    reg [440:0] x;
    begin
      x = 441'd0;
      x[0*GENT_W +: GENT_W] = {a1, d1, b1};
      x[1*GENT_W +: GENT_W] = {a2, d2, b2};
      x[2*GENT_W +: GENT_W] = {a3, d3, b3};
      pack_extras = x;
    end
  endfunction

  task automatic gath_req(
      input integer n,
      input [26:0] a0, input [31:0] d0, input [3:0] b0,
      input [440:0] extras);
    integer guard;
    begin
      @(negedge clk_sys);
      addr0 = a0; din0 = d0; be0 = b0; burst0 = 4'(n);
      gath0 = 1'b1; gath0_extra = extras; wr0 = 1'b1; valid0 = 1'b1;
      guard = 0;
      @(posedge clk_sys);
      while (!ready0 && guard < 2000) begin @(posedge clk_sys); guard = guard + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_GD: no accept for a gather of %0d", n);
      @(negedge clk_sys);
      valid0 = 1'b0; gath0 = 1'b0; wr0 = 1'b0;
    end
  endtask

  task automatic wr_single(input [26:0] a, input [31:0] d, input [3:0] b);
    integer guard;
    begin
      @(negedge clk_sys);
      addr0 = a; din0 = d; be0 = b; burst0 = 4'd1;
      gath0 = 1'b0; wr0 = 1'b1; valid0 = 1'b1;
      guard = 0;
      @(posedge clk_sys);
      while (!ready0 && guard < 2000) begin @(posedge clk_sys); guard = guard + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_GD: no accept for a write");
      @(negedge clk_sys);
      valid0 = 1'b0; wr0 = 1'b0;
    end
  endtask

  task automatic rd32(input [26:0] a, output [31:0] d);
    integer guard;
    begin
      @(negedge clk_sys);
      addr0 = a; be0 = 4'hF; burst0 = 4'd1; gath0 = 1'b0; wr0 = 1'b0; valid0 = 1'b1;
      guard = 0;
      @(posedge clk_sys);
      while (!ready0 && guard < 2000) begin @(posedge clk_sys); guard = guard + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_GD: no accept for a read");
      @(negedge clk_sys);
      valid0 = 1'b0;
      guard = 0;
      while (!resp_valid0 && guard < 2000) begin @(negedge clk_sys); guard = guard + 1; end
      if (!resp_valid0) $fatal(1, "TB_PC9821_SDRAM_GD: no response for a read");
      d = dout0;
      @(negedge clk_sys);
    end
  endtask

  task automatic expect_dword(input [26:0] a, input [31:0] want, input [1023:0] what);
    reg [31:0] got;
    begin
      rd32(a, got);
      if (got !== want) begin
        errors = errors + 1;
        $display("FAIL sdram_gd: %0s at %06x: got %08x want %08x", what, a, got, want);
      end
    end
  endtask

  localparam [26:0] A0 = 27'h000_1000;
  localparam [26:0] A1 = 27'h000_1024;
  localparam [26:0] A2 = 27'h000_1040;
  localparam [26:0] A3 = 27'h000_1080;
  localparam [26:0] A4 = 27'h000_10C0;

  reg [31:0] rd;

  initial begin
    @(negedge clk_sys);
    reset = 0; resetn = 1;
    repeat (30000) @(posedge clk_sys);               // past the controller's 200 us JEDEC init

    counts_start;
    gath_req(3, A0, 32'h0000_00A1, 4'h1,
             pack_extras(A1, 32'h0000_B200, 4'h2, A2, 32'h00C3_0000, 4'h4, 27'd0, 32'd0, 4'h0));
    repeat (40) @(posedge clk_sys);
    counts_stop;
    if (c_act != 1)          fail("check A: a 3-entry byte session issued more than one ACT");
    if (c_rd != 0)           fail("check A: a GD session issued a half READ (the mask replaces it)");
    if (c_wr != 3)           fail("check A: a 3-entry byte session issued != 3 merged half WRITEs");
    if (c_wr_ap != 1)        fail("check A: the session's auto-precharge count != 1");
    expect_dword(A0, 32'h0000_00A1, "check A entry 0");
    expect_dword(A1, 32'h0000_B200, "check A entry 1");
    expect_dword(A2, 32'h00C3_0000, "check A entry 2");

    counts_start;
    gath_req(3, A0, 32'hDEAD_BEEF, 4'hF,
             pack_extras(A1, 32'h0000_0044, 4'h1, A2, 32'hCAFE_0000, 4'hC, 27'd0, 32'd0, 4'h0));
    repeat (40) @(posedge clk_sys);
    counts_stop;
    if (c_act != 1)          fail("check B: a mixed session issued more than one ACT");
    if (c_rd != 0)           fail("check B: a GD mixed session issued a half READ");
    if (c_wr != 4)           fail("check B: a mixed session issued != 4 half WRITEs (2+1+1)");
    if (c_wr_ap != 1)        fail("check B: the session's auto-precharge count != 1");
    expect_dword(A0, 32'hDEAD_BEEF, "check B full entry");
    expect_dword(A1, 32'h0000_B244, "check B byte entry (check A's other lane survives)");
    expect_dword(A2, 32'hCAFE_0000, "check B half entry");

    wr_single(A3, 32'h1122_3344, 4'hF);
    gath_req(2, A3, 32'h0000_00EE, 4'h1,
             pack_extras(A4, 32'h0000_0055, 4'h1, 27'd0, 32'd0, 4'h0, 27'd0, 32'd0, 4'h0));
    repeat (40) @(posedge clk_sys);
    expect_dword(A3, 32'h1122_33EE, "check C merge (the other three lanes must survive)");
    expect_dword(A4, 32'h0000_0055, "check C stranger");

    // The AS4C32M16SB datasheet promises no tRAS lockout, so a lone half written at tRCD would begin
    // its auto-precharge inside tRAS: the other half is written fully masked and carries it.
    counts_start;
    gath_req(1, A2, 32'h0000_0077, 4'h1, 441'd0);
    repeat (40) @(posedge clk_sys);
    counts_stop;
    if (c_act != 1)          fail("check D: a 1-entry session issued more than one ACT");
    if (c_rd != 0)           fail("check D: a GD 1-entry session issued a half READ");
    if (c_wr != 2)           fail("check D: a 1-entry one-half session issued != 2 WRITEs (its half and one masked)");
    if (c_wr_m != 1)         fail("check D: a 1-entry one-half session issued != 1 fully masked WRITE");
    if (c_wr_ap != 1)        fail("check D: the session's auto-precharge count != 1");
    expect_dword(A2, 32'hCAFE_0077, "check D merge into the half entry");

    counts_start;
    gath_req(2, A2, 32'hFFFF_FFFF, 4'h0,
             pack_extras(A3, 32'hFFFF_FFFF, 4'h0, 27'd0, 32'd0, 4'h0, 27'd0, 32'd0, 4'h0));
    repeat (40) @(posedge clk_sys);
    counts_stop;
    if (c_act != 1)          fail("check D2: an all-masked session issued != 1 ACT");
    if (c_wr != 2)           fail("check D2: an all-masked session issued != 2 WRITEs");
    if (c_wr_m != 2)         fail("check D2: an all-masked session's WRITEs were not both fully masked");
    if (c_wr_ap != 1)        fail("check D2: an all-masked session's auto-precharge count != 1");
    expect_dword(A2, 32'hCAFE_0077, "check D2 leaves entry 0's dword unchanged");
    expect_dword(A3, 32'h1122_33EE, "check D2 leaves entry 1's dword unchanged");

    gath_req(2, A0, 32'h0000_0011, 4'h1,
             pack_extras(A1, 32'h0000_0022, 4'h1, 27'd0, 32'd0, 4'h0, 27'd0, 32'd0, 4'h0));
    expect_dword(A0, 32'hDEAD_BE11, "check E first entry (read behind the gather)");
    expect_dword(A1, 32'h0000_B222, "check E second entry (read behind the gather)");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SDRAM_GD: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_SDRAM_GD: FAIL (%0d errors)", errors);
  end

endmodule
