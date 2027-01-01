`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SDRAM_SPLIT_TRC: port 0's two-word write that crosses a row (its second dword is column 0 of row+1, the same bank) opens the second row no sooner than the supported set's tRC (68 ns, docs/dev/sdram.md) after the first row's ACT, at the deployed settings (ADQM=1, FAST_GRADE=0, a 64 MB module) and at 133 MHz (the highest clock build_profile.py accepts, where the -7 table's tRC is 10 clocks and tRCD + tDAL + 1 is 9), 120 MHz (heavyoc), 100 MHz (mediumoc), 90 MHz (base) and 50 MHz: every ACTIVATE on the pins is held against the previous ACTIVATE to the same bank in whole clocks of the rig's own period, both segments of each row-crossing pair issue an ACT (two per pair), both dwords read back from their own rows while column 0 of the first row keeps its word, and sdram_chip_model judges the AS4C32M16SB-7's own Table 16 limits throughout.

`default_nettype none

module tb_pc9821_sdram_split_trc_rig #(
    parameter integer FREQ = 133_000_000
);
  localparam real    TCK = 1.0e9 / FREQ;
  localparam integer CAS = (FREQ < 100_000_000) ? 2 : 3;
  function automatic integer cyc_of(input integer ns);
    cyc_of = int'((64'(ns) * FREQ + 64'd999_999_999) / 64'd1_000_000_000);
  endfunction
  // docs/dev/sdram.md: the supported set's tRC is at most 68 ns.
  localparam integer C_RC = cyc_of(68);

  reg clk = 1'b0;
  always #(TCK / 2.0) clk = ~clk;
  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  // ==== DUT ====
  reg         resetn = 1'b0;
  reg         refresh_allowed = 1'b1;
  wire        busy;
  reg         valid0 = 1'b0, wr0 = 1'b0, gath0 = 1'b0;
  reg  [26:0] addr0 = 27'd0;
  reg  [31:0] din0 = 32'd0, din0_hi = 32'd0;
  reg  [3:0]  be0 = 4'hF;
  reg  [3:0]  burst0 = 4'd1;
  reg [440:0] gath0_extra = 441'd0;
  wire        ready0, resp_valid0, burst_done0;
  wire [31:0] dout0;
  reg         valid1 = 1'b0;
  reg  [26:0] addr1 = 27'd0;
  reg  [3:0]  burst1 = 4'd1;
  wire        ready1, resp_valid1, burst_done1;
  wire [31:0] dout1;
  wire [15:0] dq; wire [12:0] sa; wire [1:0] sba, sdqm; wire nwe, nras, ncas, ncs, cke;

  sdram #(.SYS_CLOCK_HZ(FREQ), .ADQM(1'b1), .FAST_GRADE(1'b0), .GATHER_K(4)) dut (
      .clk(clk), .resetn(resetn), .warm_reset(1'b0), .nce(1'b0), .refresh_allowed(refresh_allowed),
      .busy(busy), .sdram_size(2'd2),
      .valid0(valid0), .ready0(ready0), .wr0(wr0), .addr0(addr0),
      .din0(din0), .din0_hi(din0_hi), .gath0(gath0), .gath0_extra(gath0_extra),
      .dout0(dout0), .resp_valid0(resp_valid0),
      .be0(be0), .burst_cnt0(burst0), .burst_done0(burst_done0),
      .valid1(valid1), .ready1(ready1), .wr1(1'b0), .addr1(addr1), .din1(32'd0), .dout1(dout1),
      .resp_valid1(resp_valid1), .be1(4'hF), .burst_cnt1(burst1), .burst_done1(burst_done1),
      .valid2(1'b0), .ready2(), .wr2(1'b0), .addr2(27'd0), .din2(32'd0), .dout2(),
      .resp_valid2(), .be2(4'hF), .burst_cnt2(4'd1), .burst_done2(),
      .valid3(1'b0), .ready3(), .wr3(1'b0), .addr3(27'd0), .din3(32'd0), .dout3(),
      .resp_valid3(), .be3(4'hF), .burst_cnt3(4'd1), .burst_done3(),
      .SDRAM_DQ(dq), .SDRAM_A(sa), .SDRAM_BA(sba), .SDRAM_DQM(sdqm),
      .SDRAM_nWE(nwe), .SDRAM_nRAS(nras), .SDRAM_nCAS(ncas), .SDRAM_nCS(ncs),
      .SDRAM_CKE(cke));
  sdram_chip_model #(.CAS(CAS), .FREQ_HZ(FREQ), .GRADE(7), .REFRESH_INTERVAL(FREQ / 128_000)) chip (
      .clk(clk), .DQ(dq), .A(sa), .BA(sba), .nRAS(nras), .nCAS(ncas), .nWE(nwe), .nCS(ncs));

  // ==== CHECKS ====
  integer errors = 0;
  bit     done = 1'b0;
  integer act_at [0:3];
  integer last_act_any = -(1 << 20);
  integer worst = 1 << 30;
  integer worst_ref = 1 << 30;
  integer acts = 0;
  integer refs_after_act = 0;
  integer last_ref_cyc = 0;
  integer ref_period = 0;
  initial for (int b = 0; b < 4; b++) act_at[b] = -(1 << 20);
  always @(posedge clk) if (!ncs && !nras && ncas && nwe) begin
    if ((cyc - act_at[sba]) < C_RC) begin
      errors = errors + 1;
      $display("FAIL split_trc %0d MHz: ACTIVATE to bank %0d %0d clocks after the previous one, tRC 68 ns is %0d clocks (cycle %0d)",
               FREQ / 1_000_000, sba, cyc - act_at[sba], C_RC, cyc);
    end
    if ((cyc - act_at[sba]) < worst) worst = cyc - act_at[sba];
    act_at[sba] = cyc;
    last_act_any = cyc;
    acts = acts + 1;
  end
  always @(posedge clk) if (!ncs && !nras && !ncas && nwe) begin
    if (last_ref_cyc > 0 && (cyc - last_ref_cyc) > 50) ref_period = cyc - last_ref_cyc;
    last_ref_cyc = cyc;
    if (last_act_any > 0) begin
      if ((cyc - last_act_any) < C_RC) begin
        errors = errors + 1;
        $display("FAIL split_trc %0d MHz: AUTO REFRESH %0d clocks after ACTIVATE, tRC 68 ns is %0d clocks (cycle %0d)",
                 FREQ / 1_000_000, cyc - last_act_any, C_RC, cyc);
      end
      if ((cyc - last_act_any) < worst_ref) worst_ref = cyc - last_act_any;
      refs_after_act = refs_after_act + 1;
    end
  end

  task automatic pair(input [26:0] a, input [31:0] d0, input [31:0] d1);
    begin
      @(negedge clk); valid0 = 1'b1; wr0 = 1'b1; gath0 = 1'b0; be0 = 4'hF; addr0 = a; din0 = d0; din0_hi = d1; burst0 = 4'd2;
      forever begin @(posedge clk); if (ready0) break; end
      @(negedge clk); valid0 = 1'b0; wr0 = 1'b0; burst0 = 4'd1;
    end
  endtask

  task automatic single(input [26:0] a, input [31:0] d);
    begin
      @(negedge clk); valid0 = 1'b1; wr0 = 1'b1; gath0 = 1'b0; be0 = 4'hF; addr0 = a; din0 = d; burst0 = 4'd1;
      forever begin @(posedge clk); if (ready0) break; end
      @(negedge clk); valid0 = 1'b0; wr0 = 1'b0;
    end
  endtask

  task automatic gather1(input [26:0] a, input [31:0] d, input [3:0] be);
    begin
      @(negedge clk); valid0 = 1'b1; wr0 = 1'b1; gath0 = 1'b1; be0 = be; addr0 = a; din0 = d; burst0 = 4'd1; gath0_extra = 441'd0;
      forever begin @(posedge clk); if (ready0) break; end
      @(negedge clk); valid0 = 1'b0; wr0 = 1'b0; gath0 = 1'b0; be0 = 4'hF;
    end
  endtask

  task automatic wait_need_refresh();
    integer prev_ref;
    begin
      // Wait for an AUTO REFRESH on the pins so we know the exact refresh phase, then hold
      // refresh_allowed=0 for ref_period + 4 clocks (past need_refresh, well below tREFI).
      @(negedge clk); refresh_allowed = 1'b1;
      while (ref_period == 0) @(posedge clk);
      prev_ref = last_ref_cyc;
      while (last_ref_cyc == prev_ref) @(posedge clk);
      @(negedge clk); refresh_allowed = 1'b0;
      repeat (ref_period + 4) @(posedge clk);
    end
  endtask

  task automatic check(input [26:0] a, input [31:0] want);
    begin
      @(negedge clk); valid0 = 1'b1; wr0 = 1'b0; gath0 = 1'b0; be0 = 4'hF; addr0 = a; burst0 = 4'd1;
      forever begin @(posedge clk); if (ready0) break; end
      @(negedge clk); valid0 = 1'b0;
      forever begin @(posedge clk); if (resp_valid0) break; end
      if (dout0 !== want) begin
        errors = errors + 1;
        $display("FAIL split_trc %0d MHz: %07x read %08x, want %08x", FREQ / 1_000_000, a, dout0, want);
      end
    end
  endtask

  // A 64 MB module: the dword column is addr[10:2], the row addr[23:11], the bank addr[25:24].
  function automatic [26:0] xrow(input integer k);
    xrow = 27'((k % 4) << 24) | 27'((16 + k) << 11) | 27'h7FC;
  endfunction

  integer k, a0;

  task automatic run();
    begin
      repeat (5) @(posedge clk);
      resetn = 1'b1;
      repeat (50) @(posedge clk);
      wait (!busy);
      repeat (20) @(posedge clk);
      for (k = 0; k < 16; k = k + 1) begin
        single(xrow(k), 32'h0BAD_0000 + k);
        single(xrow(k) + 27'h4, 32'h0BAD_8000 + k);
        single(xrow(k) - 27'h7FC, 32'h0BAD_4000 + k);
      end
      repeat (40) @(posedge clk);
      worst = 1 << 30;
      a0 = acts;
      for (k = 0; k < 16; k = k + 1) pair(xrow(k), 32'hA000_0000 + k, 32'hB000_0000 + k);
      repeat (40) @(posedge clk);
      if ((acts - a0) != 32) begin
        errors = errors + 1;
        $display("FAIL split_trc %0d MHz: 16 row-crossing pairs issued %0d ACTs, want 32", FREQ / 1_000_000, acts - a0);
      end
      $display("MEASURED split_trc %0d MHz: closest same-bank ACTs %0d clocks apart (tRC 68 ns = %0d clocks)",
               FREQ / 1_000_000, worst, C_RC);
      for (k = 0; k < 16; k = k + 1) begin
        check(xrow(k), 32'hA000_0000 + k);
        check(xrow(k) + 27'h4, 32'hB000_0000 + k);
        check(xrow(k) - 27'h7FC, 32'h0BAD_4000 + k);
      end

      // V-RTL-07: write-to-AUTO REFRESH must obey tRC >= 68 ns for WRITE, split WRITE_BURST, and GATH_WR.
      worst_ref = 1 << 30;
      refs_after_act = 0;

      // 1) Single WRITE exit -> immediate AUTO REFRESH
      wait_need_refresh();
      @(negedge clk); valid0 = 1'b1; wr0 = 1'b1; gath0 = 1'b0; be0 = 4'hF;
      addr0 = xrow(0) - 27'h7FC; din0 = 32'h1122_3344; burst0 = 4'd1;
      forever begin @(posedge clk); if (ready0) break; end
      @(negedge clk); valid0 = 1'b0; wr0 = 1'b0; refresh_allowed = 1'b1;
      repeat (30) @(posedge clk);
      check(xrow(0) - 27'h7FC, 32'h1122_3344);

      // 2) Split WRITE_BURST (second segment = 2 halves) exit -> immediate AUTO REFRESH
      wait_need_refresh();
      @(negedge clk); valid0 = 1'b1; wr0 = 1'b1; gath0 = 1'b0; be0 = 4'hF;
      addr0 = xrow(1); din0 = 32'h5566_7788; din0_hi = 32'h99AA_BBCC; burst0 = 4'd2;
      forever begin @(posedge clk); if (ready0) break; end
      @(negedge clk); valid0 = 1'b0; wr0 = 1'b0; burst0 = 4'd1; refresh_allowed = 1'b1;
      repeat (40) @(posedge clk);
      check(xrow(1), 32'h5566_7788);
      check(xrow(1) + 27'h4, 32'h99AA_BBCC);

      // 3) GATH_WR (2-half padded gather) exit -> immediate AUTO REFRESH
      wait_need_refresh();
      @(negedge clk); valid0 = 1'b1; wr0 = 1'b1; gath0 = 1'b1; be0 = 4'h3;
      addr0 = xrow(2) - 27'h7FC; din0 = 32'h0000_CAFE; burst0 = 4'd1; gath0_extra = 441'd0;
      forever begin @(posedge clk); if (ready0) break; end
      @(negedge clk); valid0 = 1'b0; wr0 = 1'b0; gath0 = 1'b0; be0 = 4'hF; refresh_allowed = 1'b1;
      repeat (30) @(posedge clk);
      check(xrow(2) - 27'h7FC, 32'h0BAD_CAFE);

      if (refs_after_act < 3) begin
        errors = errors + 1;
        $display("FAIL split_trc %0d MHz: expected >= 3 AUTO REFRESH commands after writes, saw %0d",
                 FREQ / 1_000_000, refs_after_act);
      end
      $display("MEASURED split_trc %0d MHz: closest ACT-to-REFRESH %0d clocks apart (tRC 68 ns = %0d clocks)",
               FREQ / 1_000_000, worst_ref, C_RC);

      // 4) Chained pre-ACT reads across two ports (exercises rd_cas0 > T_RCD when RD_GUARD=0 at 50 MHz).
      begin : chain_preact
        integer g0, g1, guard;
        single(27'h0000_2000, 32'hCA00_0001);
        single(27'h0000_2004, 32'hCA00_0002);
        single(27'h0000_2008, 32'hCA00_0003);
        single(27'h0000_200C, 32'hCA00_0004);
        single(27'h0100_2000, 32'hCB00_0001);
        single(27'h0100_2004, 32'hCB00_0002);
        single(27'h0100_2008, 32'hCB00_0003);
        single(27'h0100_200C, 32'hCB00_0004);
        single(27'h0100_2800, 32'hCC00_0001); // same bank 1 as port 1's read, different row
        repeat (20) @(posedge clk);
        // Launch 4-dword read on port 0 (bank 0) with 4-dword read waiting on port 1 (bank 1).
        @(negedge clk);
        valid0 = 1'b1; wr0 = 1'b0; gath0 = 1'b0; be0 = 4'hF; addr0 = 27'h0000_2000; burst0 = 4'd4;
        valid1 = 1'b1; addr1 = 27'h0100_2000; burst1 = 4'd4;
        guard = 0; g0 = 0; g1 = 0;
        while ((g0 < 5 || g1 < 4) && guard < 200) begin
          @(posedge clk);
          if (ready0) begin
            @(negedge clk);
            if (g0 == 0) begin
              // Re-present port 0 read to bank 1 (same bank as port 1!) so port 1 pre-ACTs port 0.
              addr0 = 27'h0100_2800; burst0 = 4'd1; valid0 = 1'b1;
            end else begin
              valid0 = 1'b0;
            end
          end
          if (ready1) begin
            @(negedge clk); valid1 = 1'b0;
          end
          if (resp_valid0) g0 = g0 + 1;
          if (resp_valid1) g1 = g1 + 1;
          guard = guard + 1;
        end
        @(negedge clk); valid0 = 1'b0; valid1 = 1'b0;
        if (g0 != 5 || g1 != 4) begin
          errors = errors + 1;
          $display("FAIL split_trc %0d MHz: chained pre-ACT reads got g0=%0d g1=%0d (want 5, 4)",
                   FREQ / 1_000_000, g0, g1);
        end
        repeat (20) @(posedge clk);
      end
      $display("TB_PC9821_SDRAM_SPLIT_TRC %0d MHz: errors %0d", FREQ / 1_000_000, errors);
      done = 1'b1;
    end
  endtask
endmodule

module tb_pc9821_sdram_split_trc;
  // ==== DUT ====
  tb_pc9821_sdram_split_trc_rig #(.FREQ(133_000_000)) r133 ();
  tb_pc9821_sdram_split_trc_rig #(.FREQ(120_000_000)) r120 ();
  tb_pc9821_sdram_split_trc_rig #(.FREQ(100_000_000)) r100 ();
  tb_pc9821_sdram_split_trc_rig #(.FREQ(90_000_000))  r90 ();
  tb_pc9821_sdram_split_trc_rig #(.FREQ(50_000_000))  r50 ();
  tb_pc9821_sdram_split_trc_rig #(.FREQ(45_000_000))  r45 ();

  initial begin
    #2_000_000;
    $fatal(1, "TB_PC9821_SDRAM_SPLIT_TRC: FAIL (watchdog)");
  end

  // ==== VERDICT ====
  initial begin
    fork
      r133.run();
      r120.run();
      r100.run();
      r90.run();
      r50.run();
      r45.run();
    join
    if (r133.done && r120.done && r100.done && r90.done && r50.done && r45.done &&
        (r133.errors == 0) && (r120.errors == 0) && (r100.errors == 0) && (r90.errors == 0) &&
        (r50.errors == 0) && (r45.errors == 0)) begin
      $display("TB_PC9821_SDRAM_SPLIT_TRC: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_SDRAM_SPLIT_TRC: FAIL (errors 133=%0d 120=%0d 100=%0d 90=%0d 50=%0d 45=%0d)",
             r133.errors, r120.errors, r100.errors, r90.errors, r50.errors, r45.errors);
    end
  end
endmodule

`default_nettype wire
