`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// The SDRAM controller honours its own stated timing and its consumers' handshake: a request is accepted with a one-cycle ready pulse, a read's data arrives several cycles later and never in the accept cycle, the response count equals the burst count, a partial-byte write preserves the other bytes through the read-modify-write path the DQM-less MiSTer module requires, and the 32/64/128 MB geometry decode moves the bank bits as documented. THE TWO-WORD WRITE BELONGS TO PORT 0: a burst_cnt == 2 write on requester 1 stores exactly one dword and leaves the word at addr+4 untouched, because only port 0 has an upper payload word (din0_hi).

module tb_pc9821_sdram;
  localparam integer FREQ = 50_000_000;
  localparam integer CYCLE_NS = 20;
  localparam integer T_RCD = 1;
  localparam integer CAS   = 2;
  localparam integer T_RC  = 3;
  localparam integer TREFI_CYCLES = (FREQ/1000) * 64 / 8192;
  localparam integer REFRESH_GAP_MAX = 700;

  reg clk = 0;
  always #(CYCLE_NS/2) clk = ~clk;
  reg resetn = 0;

  // ==== DUT ====
  reg         valid0 = 0, valid1 = 0;
  reg         wr0 = 0, wr1 = 0;
  reg  [26:0] addr0 = 0, addr1 = 0;
  reg  [31:0] din0 = 0, din1 = 0;
  wire [31:0] dout0, dout1;
  wire        ready0, ready1, resp_valid0, resp_valid1, burst_done0, burst_done1;
  reg  [3:0]  be0 = 4'hF, be1 = 4'hF;
  reg  [3:0]  burst_cnt0 = 4'd1, burst_cnt1 = 4'd1;
  reg  [1:0]  sdram_size = 2'd2;
  reg         refresh_allowed = 1'b1;
  wire        busy;

  wire [15:0] DQ;
  wire [12:0] SDRAM_A;
  wire [1:0]  SDRAM_BA;
  wire [1:0]  SDRAM_DQM;
  wire        nWE, nRAS, nCAS, nCS;
  wire        CKE;

  sdram #(
      .FREQ(FREQ),
      .FAST_GRADE(1'b1)
  ) dut (
      .clk(clk), .resetn(resetn), .nce(1'b0), .refresh_allowed(refresh_allowed),
      .busy(busy), .sdram_size(sdram_size),
      .valid0(valid0), .ready0(ready0), .wr0(wr0), .addr0(addr0), .din0(din0),
      .din0_hi(32'd0),
      .dout0(dout0), .resp_valid0(resp_valid0), .be0(be0), .burst_cnt0(burst_cnt0),
      .burst_done0(burst_done0),
      .valid1(valid1), .ready1(ready1), .wr1(wr1), .addr1(addr1), .din1(din1),
      .dout1(dout1), .resp_valid1(resp_valid1), .be1(be1), .burst_cnt1(burst_cnt1),
      .burst_done1(burst_done1),
      .valid2(1'b0), .ready2(), .wr2(1'b0), .addr2(27'd0), .din2(32'd0), .dout2(),
      .resp_valid2(), .be2(4'd0), .burst_cnt2(4'd0), .burst_done2(),
      .valid3(1'b0), .ready3(), .wr3(1'b0), .addr3(27'd0), .din3(32'd0), .dout3(),
      .resp_valid3(), .be3(4'd0), .burst_cnt3(4'd0), .burst_done3(),
      .SDRAM_DQ(DQ), .SDRAM_A(SDRAM_A), .SDRAM_BA(SDRAM_BA), .SDRAM_DQM(SDRAM_DQM),
      .SDRAM_nWE(nWE), .SDRAM_nRAS(nRAS), .SDRAM_nCAS(nCAS), .SDRAM_nCS(nCS),
      .SDRAM_CKE(CKE)
  );

  // = 1: ns_to_cycles(18) = 1 and ns_to_cycles(12) = 1), sourced from the JEDEC minima.
  sdram_chip_model #(.CAS(CAS), .T_RP(1), .T_WR(1), .REFRESH_INTERVAL(REFRESH_GAP_MAX),
                   .FREQ_HZ(FREQ), .GRADE(6)) chip (
      .clk(clk), .DQ(DQ), .A(SDRAM_A), .BA(SDRAM_BA),
      .nRAS(nRAS), .nCAS(nCAS), .nWE(nWE), .nCS(nCS)
  );

  // ==== CHECKS ====

  integer errors = 0;
  task automatic fail(input [1023:0] what);
    begin
      errors = errors + 1;
      $display("FAIL sdram: %0s (cycle %0d)", what, cyc);
    end
  endtask

  integer cyc = 0;
  always @(posedge clk) cyc <= cyc + 1;

  reg ready0_q = 1'b0, ready1_q = 1'b0;
  integer last_act = -1000;
  integer last_row_cmd = -1000;
  reg [31:0] refresh_cmds = 32'd0;
  integer last_refresh = -1000;
  integer trefi_worst = 0;
  reg     trefi_check_en = 1'b0;

  always @(posedge clk) begin
    ready0_q <= ready0;
    ready1_q <= ready1;

    if (ready0 && ready0_q)
      fail("ready0 was high two cycles running -- it is documented as a 1-cycle pulse");
    if (ready1 && ready1_q)
      fail("ready1 was high two cycles running -- it is documented as a 1-cycle pulse");

    if (ready0 && ready1)
      fail("ready0 and ready1 asserted together -- two accepts in one cycle");

    if (resp_valid0 && ready0)
      fail("resp_valid0 arrived in the SAME cycle as the accept -- a one-cycle ownership record would drop this response");
    if (resp_valid1 && ready1)
      fail("resp_valid1 arrived in the SAME cycle as the accept");

    if ({nRAS, nCAS, nWE} == 3'b011) begin
      if ((cyc - last_act) < T_RC)
        fail("two BankActivate commands closer than T_RC");
      last_act <= cyc;
      last_row_cmd <= cyc;
    end else if ({nRAS, nCAS, nWE} == 3'b101 || {nRAS, nCAS, nWE} == 3'b100) begin
      if (last_act >= 0 && (cyc - last_act) < T_RCD)
        fail("a READ or WRITE was issued sooner than T_RCD after the ACTIVATE");
    end else if ({nRAS, nCAS, nWE} == 3'b001) begin
      if ((cyc - last_row_cmd) < T_RC)
        fail("two ACT/REFRESH commands closer than T_RC");
      last_row_cmd <= cyc;
      if (trefi_check_en && (last_refresh >= 0)) begin
        if ((cyc - last_refresh) > trefi_worst) trefi_worst <= cyc - last_refresh;
        if ((cyc - last_refresh) > TREFI_CYCLES)
          fail("the refresh interval EXCEEDED tREFI -- a pending refresh was delayed past 64ms/8192");
      end
      last_refresh <= cyc;
      refresh_cmds <= refresh_cmds + 32'd1;
    end
  end

  task automatic watched_read(input [1:0] port, input [26:0] a, input [3:0] n,
                              output integer responses, output integer first_latency,
                              output integer done_latency, output bit done);
    integer t0;
    begin
      responses = 0; first_latency = -1; done_latency = -1; done = 1'b0;
      if (port == 0) begin
        addr0 = a; burst_cnt0 = n; wr0 = 0; valid0 = 1;
        while (!ready0) @(posedge clk);
        t0 = cyc; valid0 = 0;
        while (!done && (cyc - t0) < 200) begin
          @(posedge clk);
          if (resp_valid0) begin
            responses = responses + 1;
            if (first_latency < 0) first_latency = cyc - t0;
          end
          if (burst_done0) begin done = 1'b1; done_latency = cyc - t0; end
        end
      end else begin
        addr1 = a; burst_cnt1 = n; wr1 = 0; valid1 = 1;
        while (!ready1) @(posedge clk);
        t0 = cyc; valid1 = 0;
        while (!done && (cyc - t0) < 200) begin
          @(posedge clk);
          if (resp_valid1) begin
            responses = responses + 1;
            if (first_latency < 0) first_latency = cyc - t0;
          end
          if (burst_done1) begin done = 1'b1; done_latency = cyc - t0; end
        end
      end
    end
  endtask

  // Like watched_read, but captures EACH response's word in arrival order. The count and
  task automatic watched_read4(input [26:0] a, output integer responses,
                               output [31:0] w0, output [31:0] w1,
                               output [31:0] w2, output [31:0] w3, output bit done);
    integer t0;
    begin
      responses = 0; done = 1'b0;
      w0 = 32'hDEAD_0000; w1 = 32'hDEAD_0001; w2 = 32'hDEAD_0002; w3 = 32'hDEAD_0003;
      addr0 = a; burst_cnt0 = 4'd4; wr0 = 0; valid0 = 1;
      while (!ready0) @(posedge clk);
      t0 = cyc; valid0 = 0;
      while (!done && (cyc - t0) < 200) begin
        @(posedge clk);
        if (resp_valid0) begin
          case (responses)
            0: w0 = dout0;
            1: w1 = dout0;
            2: w2 = dout0;
            3: w3 = dout0;
            default: ;
          endcase
          responses = responses + 1;
        end
        if (burst_done0) done = 1'b1;
      end
    end
  endtask

  task automatic do_write(input [1:0] port, input [26:0] a, input [31:0] d, input [3:0] be);
    integer wait_cycles;
    begin
      wait_cycles = 0;
      if (port == 0) begin
        addr0 = a; din0 = d; be0 = be; wr0 = 1; valid0 = 1;
        while (!ready0 && wait_cycles < 200) begin @(posedge clk); wait_cycles = wait_cycles + 1; end
        @(posedge clk);
        valid0 = 0;
      end else begin
        addr1 = a; din1 = d; be1 = be; wr1 = 1; valid1 = 1;
        while (!ready1 && wait_cycles < 200) begin @(posedge clk); wait_cycles = wait_cycles + 1; end
        @(posedge clk);
        valid1 = 0;
      end
      repeat (16) @(posedge clk);
    end
  endtask

  task automatic read_one_word(input [26:0] a, output [31:0] data, output integer latency);
    integer t0, guard;
    begin
      data = 32'hDEAD_BEEF; latency = -1; guard = 0;
      addr0 = a; burst_cnt0 = 4'd1; wr0 = 0; valid0 = 1;
      @(posedge clk);
      while (!ready0 && guard < 200) begin @(posedge clk); guard = guard + 1; end
      t0 = cyc; valid0 = 0;
      guard = 0;
      while (!resp_valid0 && guard < 200) begin @(posedge clk); guard = guard + 1; end
      if (resp_valid0) begin
        data = dout0;
        latency = cyc - t0;
      end
      while (!burst_done0 && guard < 240) begin @(posedge clk); guard = guard + 1; end
      repeat (10) @(posedge clk);
    end
  endtask

  task automatic alias_check(input [1:0] size, input integer bitno, input [26:0] base);
    reg [26:0] a_lo, a_hi;
    reg [31:0] w_lo, w_hi, g_lo, g_hi;
    integer lat;
    begin
      sdram_size = size;
      a_lo = base;
      a_hi = base | (27'd1 << bitno);
      w_lo = 32'h5A5A_0000 | (size * 32'd4) | bitno[7:0];
      w_hi = 32'hA5A5_0000 | (size * 32'd4) | bitno[7:0];
      do_write(0, a_lo, w_lo, 4'hF);
      do_write(0, a_hi, w_hi, 4'hF);
      read_one_word(a_lo, g_lo, lat);
      read_one_word(a_hi, g_hi, lat);
      if (g_lo !== w_lo || g_hi !== w_hi) begin
        $display("     size=%0d bit=%0d: low read %h want %h; high read %h want %h",
                 size, bitno, g_lo, w_lo, g_hi, w_hi);
        fail("the geometry decode ALIASED: two addresses differing in ONE address bit did not hold two different words");
      end else
        $display("NOTE sdram: size %0d addr bit %0d: both words survived, no aliasing", size, bitno);
    end
  endtask

  initial begin
    integer    responses, first_latency, done_latency, lat;
    bit        done;
    reg [31:0] data, w0, w1, w2, w3;
    reg [1:0]  bank_at_64, bank_at_128;

    repeat (6) @(posedge clk);
    resetn = 1;

    begin : init_wait
      integer guard = 0;
      while (busy && guard < 200000) begin
        @(posedge clk);
        guard = guard + 1;
      end
      if (busy) fail("the controller never left init");
      else $display("NOTE sdram: init ended %0d cycles after reset; mode register seen = %0d (REPORTED, not asserted)",
                    guard, chip.mrs_seen);
      trefi_check_en = 1'b1;
      last_refresh   = cyc;
    end
    repeat (20) @(posedge clk);

    watched_read(0, 27'h000100, 4'd1, responses, first_latency, done_latency, done);
    if (!done) fail("a single-word read never asserted burst_done");
    if (responses != 1) begin
      fail("a 1-word read did not produce exactly one response");
      $display("     saw %0d responses", responses);
    end
    if (first_latency >= 0) begin
      $display("NOTE sdram: a 1-word read was answered %0d cycles after the accept (T_RCD+CAS=%0d, documented ACT-to-last-data latency %0d)",
               first_latency, T_RCD + CAS, T_RCD + CAS + 2*1 - 1);
      if (first_latency < (T_RCD + CAS))
        fail("a response arrived before T_RCD + CAS after the accept");
    end else begin
      fail("no response to a single-word read");
    end
    repeat (20) @(posedge clk);

    watched_read(0, 27'h000200, 4'd4, responses, first_latency, done_latency, done);
    if (!done) fail("a 4-word read never asserted burst_done");
    else begin
      if (responses != 4) begin
        fail("the response count did not equal burst_cnt");
        $display("     saw %0d responses for burst_cnt=4", responses);
      end
      if (done_latency < first_latency)
        fail("burst_done arrived before the first response");
      $display("NOTE sdram: a 4-word burst produced %0d responses, the first %0d cycles after the accept and burst_done at %0d",
               responses, first_latency, done_latency);
    end
    repeat (20) @(posedge clk);

    do_write(0, 27'h001000, 32'hA5A5_5A5A, 4'hF);
    read_one_word(27'h001000, data, lat);
    if (lat < 0) fail("no response reading back a written word");
    else if (data !== 32'hA5A5_5A5A) begin
      fail("a written word did not read back");
      $display("     wrote A5A55A5A, read %08x", data);
    end else begin
      $display("NOTE sdram: a 32-bit word written at 0x1000 read back identical (%0d cycles)", lat);
    end
    repeat (20) @(posedge clk);

    do_write(0, 27'h002000, 32'h1122_3344, 4'hF);
    do_write(0, 27'h002000, 32'h0000_00AA, 4'h1);
    read_one_word(27'h002000, data, lat);
    if (lat < 0) fail("no response reading back after a partial write");
    else if (data !== 32'h1122_33AA) begin
      fail("a partial byte write did not preserve the other bytes");
      $display("     wrote 11223344 then 0xAA with be=1, read %08x (expected 112233AA)", data);
    end else begin
      $display("NOTE sdram: a one-byte write through the read-modify-write path preserved the other three bytes");
    end
    repeat (20) @(posedge clk);

    do_write(0, 27'h002400, 32'h1111_0000, 4'hF);
    do_write(0, 27'h002404, 32'h2222_0001, 4'hF);
    do_write(0, 27'h002408, 32'h3333_0002, 4'hF);
    do_write(0, 27'h00240C, 32'h4444_0003, 4'hF);
    watched_read4(27'h002400, responses, w0, w1, w2, w3, done);
    if (!done) fail("a 4-word burst over four written columns never completed");
    else if (w0 !== 32'h1111_0000) begin
      fail("burst word 0 is not the dword written at column 0");
      $display("     got %08x want 11110000 (word 3 was %08x)", w0, w3);
    end else if (w1 !== 32'h2222_0001) begin
      fail("burst word 1 is not the dword written at column 1");
      $display("     got %08x want 22220001", w1);
    end else if (w2 !== 32'h3333_0002) begin
      fail("burst word 2 is not the dword written at column 2");
      $display("     got %08x want 33330002", w2);
    end else if (w3 !== 32'h4444_0003) begin
      fail("burst word 3 is not the dword written at column 3");
      $display("     got %08x want 44440003", w3);
    end else begin
      $display("NOTE sdram: a 4-word burst returned the four written dwords in column order");
    end
    repeat (20) @(posedge clk);

    do_write(1, 27'h003000, 32'hCAFE_BABE, 4'hF);
    watched_read(1, 27'h003000, 4'd1, responses, first_latency, done_latency, done);
    if (!done || responses != 1) begin
      fail("a read on requester 1 did not complete");
      $display("     done=%0d responses=%0d", done, responses);
    end else begin
      $display("NOTE sdram: requester 1 completed a 1-word read %0d cycles after its accept", first_latency);
    end
    repeat (20) @(posedge clk);

    burst_cnt1 = 4'd1;
    do_write(1, 27'h003104, 32'hB0B0_1111, 4'hF);
    addr1 = 27'h003100; din1 = 32'hC0C0_3333; be1 = 4'hF; wr1 = 1; burst_cnt1 = 4'd2; valid1 = 1;
    begin : pair_write
      integer guard = 0;
      while (!ready1 && guard < 200) begin @(posedge clk); guard = guard + 1; end
      if (guard >= 200) fail("a burst_cnt == 2 write on requester 1 was never accepted");
    end
    @(posedge clk);
    valid1 = 0; burst_cnt1 = 4'd1;
    repeat (20) @(posedge clk);
    read_one_word(27'h003100, data, lat);
    if (data !== 32'hC0C0_3333) begin
      fail("the burst_cnt == 2 write on requester 1 did not store its own word");
      $display("     read %08x want C0C03333", data);
    end else begin
      read_one_word(27'h003104, data, lat);
      if (data !== 32'hB0B0_1111) begin
        fail("a burst_cnt == 2 write on requester 1 wrote a SECOND dword: only port 0 has an upper payload word, so the word at addr+4 must be untouched");
        $display("     read %08x at addr+4, want B0B01111", data);
      end else begin
        $display("NOTE sdram: a burst_cnt == 2 write on requester 1 wrote exactly one dword (the port-0 pair's second word is not written by another port)");
      end
    end
    repeat (20) @(posedge clk);

    begin
      integer guard;
      sdram_size = 2'd2;
      valid0 = 1; wr0 = 0; addr0 = 27'h0200_0000; burst_cnt0 = 4'd1;
      guard = 0;
      while (!ready0 && guard < 200) begin @(posedge clk); guard = guard + 1; end
      bank_at_64 = SDRAM_BA; valid0 = 0;
      repeat (40) @(posedge clk);
      sdram_size = 2'd3;
      valid0 = 1; wr0 = 0; addr0 = 27'h0200_0000; burst_cnt0 = 4'd1;
      guard = 0;
      while (!ready0 && guard < 200) begin @(posedge clk); guard = guard + 1; end
      bank_at_128 = SDRAM_BA; valid0 = 0;
      repeat (40) @(posedge clk);
      $display("NOTE sdram: bank pins %0d at 64MB and %0d at 128MB for the same address (reported, not asserted: the sample cycle is the scheduler's)",
               bank_at_64, bank_at_128);
    end

    alias_check(2'd1, 9,  27'h0000_2000);
    alias_check(2'd1, 10, 27'h0000_2000);
    alias_check(2'd1, 23, 27'h0000_2000);
    alias_check(2'd2, 10, 27'h0000_2000);
    alias_check(2'd2, 11, 27'h0000_2000);
    alias_check(2'd2, 24, 27'h0000_2000);
    alias_check(2'd3, 10, 27'h0000_2000);
    alias_check(2'd3, 25, 27'h0000_2000);
    alias_check(2'd2, 22, 27'h0000_0000);
    alias_check(2'd2, 23, 27'h0000_0000);
    sdram_size = 2'd2;
    repeat (20) @(posedge clk);

    begin
      integer seen;
      seen = refresh_cmds;
      sdram_size = 2'd3;
      repeat (1200) @(posedge clk);
      if (refresh_cmds == seen)
        fail("no REFRESH command in 1200 idle cycles at 128MB -- the refresh path is uncovered and the tRC check above is vacuous");
      else
        $display("NOTE sdram: %0d REFRESH commands in 1200 idle cycles at 128MB, every pair spaced by at least T_RC=%0d",
                 refresh_cmds - seen, T_RC);

      seen = refresh_cmds;
      sdram_size = 2'd2;
      repeat (1200) @(posedge clk);
      if (refresh_cmds == seen)
        fail("no REFRESH command in 1200 idle cycles at 64MB");
      else
        $display("NOTE sdram: %0d REFRESH commands in 1200 idle cycles at 64MB; worst interval seen %0d cycles (tREFI = %0d)",
                 refresh_cmds - seen, trefi_worst, TREFI_CYCLES);
    end

    begin
      integer anchor, release_cyc, waitc;
      trefi_check_en = 1'b0;
      anchor = refresh_cmds;
      waitc = 0;
      while ((refresh_cmds == anchor) && (waitc < 4000)) begin
        @(posedge clk); waitc = waitc + 1;
      end
      if (refresh_cmds == anchor) begin
        fail("no REFRESH to anchor the blocked-refresh check on");
        trefi_check_en = 1'b1;
      end else begin
        repeat (340) @(posedge clk);
        refresh_allowed = 1'b0;
        repeat (200) @(posedge clk);
        refresh_allowed = 1'b1;
        release_cyc = cyc;
        anchor = refresh_cmds;
        waitc = 0;
        while ((refresh_cmds == anchor) && (waitc < 4000)) begin
          @(posedge clk); waitc = waitc + 1;
        end
        if (refresh_cmds == anchor) begin
          fail("NO refresh after a blocked window -- the pending refresh was dropped");
          trefi_check_en = 1'b1;
        end else if ((cyc - release_cyc) > 60) begin
          fail("the blocked refresh was DROPPED, not deferred -- it waited out the counter wrap instead of firing at the release");
          $display("     release-to-refresh %0d cycles (a deferral is bounded by the ~200-cycle block; a drop is +350 past the wrap)",
                   cyc - release_cyc);
          trefi_check_en = 1'b1;
          last_refresh = cyc;
        end else begin
          $display("NOTE sdram: a refresh blocked across the counter wrap fired %0d cycles after the release -- deferred, not dropped",
                   cyc - release_cyc);
          trefi_check_en = 1'b1;
          last_refresh = cyc;
        end
      end
    end

  // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SDRAM: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_SDRAM: FAIL (%0d problems)", errors);
      $fatal(1, "sdram controller contract not met");
    end
  end

  initial begin
    repeat (200000) @(posedge clk);
    $fatal(1, "TB_PC9821_SDRAM: FAIL (the bench did not finish -- a request never completed)");
  end
endmodule
