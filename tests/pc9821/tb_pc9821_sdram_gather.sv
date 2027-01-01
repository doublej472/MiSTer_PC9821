`timescale 1ns/1ps
`include "sdram_sync_bench.svh"

// ==== WHAT THIS PROVES ====
// TB_PC9821_SDRAM_GATHER: one accepted G3 gather-RMW request carries up to GATHER_K same-row partial PEGC stores and the REAL src/memory/sdram.v services it as ONE session - one BankActivate, one length-1 half READ per half any entry's be touches with some but not all of its bytes, one merged half WRITE per touched half with auto-precharge on the LAST write alone (one precharge for the whole session) - where the same stores as single requests cost one ACT-plus-re-ACT read-modify-write each: K byte stores in one row issue exactly 1 ACT and K READ and K WRITE commands (counted on the SDRAM pins), a mixed group writes full halves directly (a be=1111 entry and a be=1100 entry issue NO reads and take 3 WRITEs between them) and merges only the partial one, every stored byte lands byte-exact with the dword's other lanes preserved (the read-merge writes the untouched bytes back), a 1-entry session keeps the shape at K=1 (1 ACT, 1 READ, 1 WRITE - the single-RMW path's intermediate re-ACT is gone), and a read issued behind a gather sees every entry of it (accept order is visibility order). The session runs through the REAL sdram_sync_bridge (the controller on clk_sys) at FAST_GRADE=0 and ADQM=0 (the DQM-less wiring and its read-merge session; the shipped core builds ADQM=1, whose write-only gather tb_pc9821_sdram_gd covers) against sdram_chip_model, whose tRP/tWR discipline checks hold the auto-precharge sequencing. FAIL-FIRST: before G3 this request shape did not exist - a stride-640 packed column store was one full controller read-modify-write transaction per byte (5.83 MB/s measured in tb_pc9821_pegc_store_rate) and there was no gath0 port to ask for a session with.

// ==== DUT ====

module tb_pc9821_sdram_gather;
  localparam integer CAS = 2;
  localparam integer GK = 8;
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
      .SYS_CLOCK_HZ(`TB_SDRAM_FREQ), .FAST_GRADE(1'b0), .GATHER_K(GK)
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
    $fatal(1, "TB_PC9821_SDRAM_GATHER: FAIL watchdog (the run did not finish)");
  end

  // ==== CHECKS ====
  integer errors = 0;

  integer c_act = 0, c_rd = 0, c_wr = 0, c_wr_ap = 0;
  reg     count_on = 0;
  always @(posedge clk) begin
    if (count_on && !nCS) begin
      if (!nRAS && nCAS && nWE) c_act <= c_act + 1;
      if (nRAS && !nCAS && nWE) c_rd  <= c_rd + 1;
      if (nRAS && !nCAS && !nWE) begin
        c_wr <= c_wr + 1;
        if (SDRAM_A[10]) c_wr_ap <= c_wr_ap + 1;
      end
    end
  end

  task automatic counts_start;
    begin
      count_on = 1'b0;
      @(negedge clk);
      c_act = 0; c_rd = 0; c_wr = 0; c_wr_ap = 0;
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
      $display("FAIL sdram_gather: %0s", what);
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
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_GATHER: no accept for a gather of %0d", n);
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
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_GATHER: no accept for a write");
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
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_GATHER: no accept for a read");
      @(negedge clk_sys);
      valid0 = 1'b0;
      guard = 0;
      while (!resp_valid0 && guard < 2000) begin @(negedge clk_sys); guard = guard + 1; end
      if (!resp_valid0) $fatal(1, "TB_PC9821_SDRAM_GATHER: no response for a read");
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
        $display("FAIL sdram_gather: %0s at %06x: got %08x want %08x", what, a, got, want);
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
    if (c_rd != 3)           fail("check A: a 3-entry byte session issued != 3 half READs");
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
    if (c_rd != 1)           fail("check B: a mixed session read more than its one partial half");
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

    counts_start;
    gath_req(1, A2, 32'h0000_0077, 4'h1, 441'd0);
    repeat (40) @(posedge clk_sys);
    counts_stop;
    if (c_act != 1)          fail("check D: a 1-entry session issued more than one ACT");
    if (c_rd != 1)           fail("check D: a 1-entry session issued != 1 half READ");
    if (c_wr != 1)           fail("check D: a 1-entry session issued != 1 merged half WRITE");
    if (c_wr_ap != 1)        fail("check D: the session's auto-precharge count != 1");
    expect_dword(A2, 32'hCAFE_0077, "check D merge into the half entry");

    gath_req(2, A0, 32'h0000_0011, 4'h1,
             pack_extras(A1, 32'h0000_0022, 4'h1, 27'd0, 32'd0, 4'h0, 27'd0, 32'd0, 4'h0));
    expect_dword(A0, 32'hDEAD_BE11, "check E first entry (read behind the gather)");
    expect_dword(A1, 32'h0000_B222, "check E second entry (read behind the gather)");

    // Check F: an ADQM = 0 gather session with all byte enables clear must still close its row
    // (auto-precharge) and leave memory untouched.
    gath_req(2, A0, 32'hAAAA_5555, 4'h0,
             pack_extras(A1, 32'h5555_AAAA, 4'h0, 27'd0, 32'd0, 4'h0, 27'd0, 32'd0, 4'h0));
    repeat (40) @(posedge clk_sys);
    expect_dword(A0 + 27'h000_0800, 32'h0000_0000, "check F next row in bank 0 after all-zero gather");
    expect_dword(A0, 32'hDEAD_BE11, "check F entry 0 unchanged");
    expect_dword(A1, 32'h0000_B222, "check F entry 1 unchanged");

    // Check G (H4): a 6-entry gather session (GATHER_K=8) must write entries 4 and 5 with their own
    // data/BE rather than aliasing entries 0 and 1 via 2-bit index truncation.
    begin : check_g_k8
      reg [440:0] ex6;
      ex6 = 441'd0;
      ex6[0*GENT_W +: GENT_W] = {A0 + 27'h104, 32'h0000_0021, 4'h1}; // entry 1
      ex6[1*GENT_W +: GENT_W] = {A0 + 27'h108, 32'h0000_0032, 4'h1}; // entry 2
      ex6[2*GENT_W +: GENT_W] = {A0 + 27'h10C, 32'h0000_0043, 4'h1}; // entry 3
      ex6[3*GENT_W +: GENT_W] = {A0 + 27'h110, 32'h0000_0054, 4'h1}; // entry 4 (would alias entry 0)
      ex6[4*GENT_W +: GENT_W] = {A0 + 27'h114, 32'h0000_0065, 4'h1}; // entry 5 (would alias entry 1)
      gath_req(6, A0 + 27'h100, 32'h0000_0010, 4'h1, ex6);
      repeat (80) @(posedge clk_sys);
      expect_dword(A0 + 27'h100, 32'h0000_0010, "check G entry 0");
      expect_dword(A0 + 27'h104, 32'h0000_0021, "check G entry 1");
      expect_dword(A0 + 27'h108, 32'h0000_0032, "check G entry 2");
      expect_dword(A0 + 27'h10C, 32'h0000_0043, "check G entry 3");
      expect_dword(A0 + 27'h110, 32'h0000_0054, "check G entry 4");
      expect_dword(A0 + 27'h114, 32'h0000_0065, "check G entry 5");
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SDRAM_GATHER: PASS");
      $finish;
    end else
      $fatal(1, "TB_PC9821_SDRAM_GATHER: FAIL (%0d errors)", errors);
  end

endmodule
