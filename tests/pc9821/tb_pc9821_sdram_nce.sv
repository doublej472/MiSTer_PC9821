`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SDRAM_NCE: pure black-box contract bench for src/memory/sdram.v `nce` inhibit at 90 MHz CL2 (ADQM=1, FAST_GRADE=0, 128 MB dual-chip, GATHER_K=4, DDIO pins) against the strict XSDS -7 module model (AS4C32M16SB Rev 1.4 Table 16): sweeping `nce` high across IDLE, ACT, READ, WRITE, REFRESH, pre-ACT reservation, and a due refresh proves zero `readyN` accepts and zero new `CMD_AutoRefresh` launches while `nce` is high, immediate deferred AUTO REFRESH before waiting requester accepts upon `nce` release, exact data integrity on all in-flight and resumed reads/writes across both chips, the documented 1-cycle-registered-copy `busy` view under `nce` (held at 0 when asserted in IDLE despite waiting valid, and held at 1 across in-flight completion until 1 cycle after `nce` drops), and zero XSDS protocol/AC-timing violations.

`default_nettype none

module tb_pc9821_sdram_nce;
  localparam integer FREQ           = 90_000_000;
  localparam real    TCK_NS         = 1e9 / FREQ;
  localparam integer POWERUP_CYCLES = (FREQ / 1_000_000) * 230;

  // Pin clock and read return matching the shipped 90 MHz configuration (tools/profile/profile_gen.py IO_MODEL).
  localparam real    PIN_LEAD_NS    = TCK_NS - 3.743;
  localparam real    DQ_RETURN_NS   = 4.704;

  reg clk = 1'b0;
  always #(TCK_NS / 2.0) clk = ~clk;

  reg sdram_clk = 1'b0;
  initial begin
    #(PIN_LEAD_NS);
    forever #(TCK_NS / 2.0) sdram_clk = ~sdram_clk;
  end

  reg        resetn          = 1'b0;
  reg        nce             = 1'b0;
  reg        refresh_allowed = 1'b1;
  reg  [1:0] sdram_size      = 2'd3;
  wire       busy;

  wire [15:0] SDRAM_DQ;
  wire [15:0] MODULE_DQ;
  wire [12:0] SDRAM_A;
  wire  [1:0] SDRAM_DQM;
  wire  [1:0] SDRAM_BA;
  wire        SDRAM_nWE, SDRAM_nRAS, SDRAM_nCAS, SDRAM_CKE;
  wire        SDRAM_nCS;

  reg         valid0 = 1'b0, valid1 = 1'b0, valid2 = 1'b0, valid3 = 1'b0;
  wire        ready0, ready1, ready2, ready3;
  reg         wr0 = 1'b0, wr1 = 1'b0, wr2 = 1'b0, wr3 = 1'b0;
  reg  [26:0] addr0 = 27'd0, addr1 = 27'd0, addr2 = 27'd0, addr3 = 27'd0;
  reg  [31:0] din0 = 32'd0, din0_hi = 32'd0, din1 = 32'd0, din2 = 32'd0, din3 = 32'd0;
  reg         gath0 = 1'b0;
  reg [sdram_pkg::GATH_EXTRA_W-1:0] gath0_extra = {sdram_pkg::GATH_EXTRA_W{1'b0}};
  wire [31:0] dout0, dout1, dout2, dout3;
  reg   [3:0] be0 = 4'hF, be1 = 4'hF, be2 = 4'hF, be3 = 4'hF;
  wire        resp_valid0, resp_valid1, resp_valid2, resp_valid3;
  reg   [3:0] burst_cnt0 = 4'd1, burst_cnt1 = 4'd1, burst_cnt2 = 4'd1, burst_cnt3 = 4'd1;
  wire        burst_done0, burst_done1, burst_done2, burst_done3;

  // ==== DUT ====
  sdram #(
      .SYS_CLOCK_HZ(FREQ),
      .ADQM(1'b1),
      .FAST_GRADE(1'b0),
      .GATHER_K(4),
      .DQ_IN_DDIO(1'b1),
      .OUT_DDIO(1'b1)
  ) dut (
      .SDRAM_DQ(SDRAM_DQ), .SDRAM_A(SDRAM_A), .SDRAM_DQM(SDRAM_DQM), .SDRAM_BA(SDRAM_BA),
      .SDRAM_nWE(SDRAM_nWE), .SDRAM_nRAS(SDRAM_nRAS), .SDRAM_nCAS(SDRAM_nCAS),
      .SDRAM_nCS(SDRAM_nCS), .SDRAM_CKE(SDRAM_CKE),
      .clk(clk), .resetn(resetn), .warm_reset(1'b0), .nce(nce),
      .refresh_allowed(refresh_allowed), .busy(busy), .sdram_size(sdram_size),
      .valid0(valid0), .ready0(ready0), .wr0(wr0), .addr0(addr0), .din0(din0),
      .din0_hi(din0_hi), .gath0(gath0), .gath0_extra(gath0_extra),
      .dout0(dout0), .be0(be0), .resp_valid0(resp_valid0),
      .burst_cnt0(burst_cnt0), .burst_done0(burst_done0),
      .valid1(valid1), .ready1(ready1), .wr1(wr1), .addr1(addr1), .din1(din1),
      .dout1(dout1), .be1(be1), .resp_valid1(resp_valid1),
      .burst_cnt1(burst_cnt1), .burst_done1(burst_done1),
      .valid2(valid2), .ready2(ready2), .wr2(wr2), .addr2(addr2), .din2(din2),
      .dout2(dout2), .be2(be2), .resp_valid2(resp_valid2),
      .burst_cnt2(burst_cnt2), .burst_done2(burst_done2),
      .valid3(valid3), .ready3(ready3), .wr3(wr3), .addr3(addr3), .din3(din3),
      .dout3(dout3), .be3(be3), .resp_valid3(resp_valid3),
      .burst_cnt3(burst_cnt3), .burst_done3(burst_done3)
  );

  // Strict -7 XSDS 128 MB module model (WARN_TREFI=0 because intentional nce-inhibit windows can stretch past tREFI).
  xsds_128mbyte_sdram_model #(
      .DEBUG(1'b0), .STRICT_TIMING(1'b1), .WARN_TREFI(1'b0), .INIT_UNWRITTEN_TO_X(1'b0),
      .GRADE(7)
  ) model (
      .Clk(sdram_clk), .Cs1_n(SDRAM_nCS), .Ras_n(SDRAM_nRAS), .Cas_n(SDRAM_nCAS), .We_n(SDRAM_nWE),
      .Ba(SDRAM_BA), .Addr(SDRAM_A), .Dq(MODULE_DQ)
  );

  wire ctl_wr_pin = ({SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} == 3'b100);
  assign MODULE_DQ = ctl_wr_pin ? SDRAM_DQ : 16'hzzzz;
  wire        module_oe = model.u_chip0.dq_oe | model.u_chip1.dq_oe;
  reg  [15:0] ret_dq = 16'h0000;
  reg         ret_oe = 1'b0;
  typedef struct { realtime t; logic [15:0] v; logic oe; } dq_ev_t;
  dq_ev_t dq_line [$];
  always @(MODULE_DQ or module_oe) dq_line.push_back('{$realtime + DQ_RETURN_NS, MODULE_DQ, module_oe});
  initial forever begin
    wait (dq_line.size() != 0);
    if (dq_line[0].t > $realtime) #(dq_line[0].t - $realtime);
    ret_dq = dq_line[0].v;
    ret_oe = dq_line[0].oe;
    void'(dq_line.pop_front());
  end
  assign SDRAM_DQ = (ret_oe && !ctl_wr_pin) ? ret_dq : 16'hzzzz;

  // ==== CHECKS ====
  // Pin-level monitors strictly on public pins.
  wire [2:0] pin_cmd    = {SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE};
  wire       pin_ref_c0 = (pin_cmd == 3'b001) && (SDRAM_nCS == 1'b0);
  wire       pin_ref_c1 = (pin_cmd == 3'b001) && (SDRAM_nCS == 1'b1);
  wire       pin_act    = (pin_cmd == 3'b011);
  wire       pin_rd     = (pin_cmd == 3'b101);
  wire       pin_wr     = (pin_cmd == 3'b100);
  wire       any_ready  = ready0 | ready1 | ready2 | ready3;

  integer ref_c0_cnt = 0;
  integer ref_c1_cnt = 0;
  integer clk_cnt    = 0;

  // Active-inhibit monitor: armed one clock after nce rises (the cycle after nce is sampled high in IDLE).
  reg     nce_d1           = 1'b0;
  reg     nce_d2           = 1'b0;
  reg     mon_no_ready     = 1'b0;
  reg     mon_no_ref_c0    = 1'b0;
  integer bad_ready_nce    = 0;
  integer bad_ref_nce      = 0;
  integer errors           = 0;
  integer checks           = 0;

  always @(posedge clk) begin
    clk_cnt <= clk_cnt + 1;
    nce_d1  <= nce;
    nce_d2  <= nce_d1;
    if (mon_no_ready && nce && nce_d1 && any_ready) begin
      bad_ready_nce <= bad_ready_nce + 1;
      $display("FAIL nce: ready asserted while nce high at clk %0d (ready=%b)",
               clk_cnt, {ready3, ready2, ready1, ready0});
    end
  end

  always @(posedge sdram_clk) begin
    if (pin_ref_c0) begin
      ref_c0_cnt <= ref_c0_cnt + 1;
      // A chip-0 AUTO REFRESH launched from IDLE takes 1 clk from IDLE decision to pin_cmd; checking
      // nce && nce_d1 && nce_d2 guarantees any refresh launched before nce rose has already appeared.
      if (mon_no_ref_c0 && nce && nce_d1 && nce_d2) begin
        bad_ref_nce <= bad_ref_nce + 1;
        $display("FAIL nce: chip-0 AUTO REFRESH launched while nce high at clk %0d", clk_cnt);
      end
    end
    if (pin_ref_c1) ref_c1_cnt <= ref_c1_cnt + 1;
  end

  task automatic fail(input string msg);
    begin
      $display("FAIL tb_pc9821_sdram_nce: %s", msg);
      errors = errors + 1;
    end
  endtask

  task automatic chk(input bit cond, input string msg);
    begin
      checks = checks + 1;
      if (!cond) fail(msg);
    end
  endtask

  task automatic settle(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1) @(negedge clk);
    end
  endtask

  task automatic wr_dword(input [26:0] a, input [31:0] d, input [3:0] be);
    integer g;
    begin
      @(negedge clk);
      addr0 = a; din0 = d; be0 = be; wr0 = 1'b1; burst_cnt0 = 4'd1; gath0 = 1'b0;
      valid0 = 1'b1;
      g = 0;
      while (!ready0 && g < 2000) begin @(negedge clk); g = g + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_NCE: wr_dword timeout at %07x", a);
      @(negedge clk);
      valid0 = 1'b0; wr0 = 1'b0;
      g = 0;
      while (busy && g < 200) begin @(negedge clk); g = g + 1; end
    end
  endtask

  task automatic rd_dword_p0(input [26:0] a, output [31:0] d);
    integer g;
    reg got;
    begin
      @(negedge clk);
      addr0 = a; be0 = 4'hF; wr0 = 1'b0; burst_cnt0 = 4'd1; gath0 = 1'b0;
      valid0 = 1'b1;
      g = 0;
      while (!ready0 && g < 2000) begin @(negedge clk); g = g + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_NCE: rd_dword_p0 accept timeout at %07x", a);
      @(negedge clk);
      valid0 = 1'b0;
      got = 1'b0;
      d   = 32'h0;
      g   = 0;
      while (!got && g < 200) begin
        @(negedge clk);
        if (resp_valid0) begin
          d   = dout0;
          got = 1'b1;
          chk(burst_done0, "rd_dword_p0 burst_done0 must coincide with single-beat resp_valid0");
        end
        g = g + 1;
      end
      if (!got) $fatal(1, "TB_PC9821_SDRAM_NCE: rd_dword_p0 resp timeout at %07x", a);
      settle(2);
    end
  endtask

  // ==== STIMULUS ====
  initial begin : run_nce_suite
    integer g, k, c0_before, c1_before, wait_cyc;
    reg [31:0] rd_val, rd_b0, rd_b1, rd_b2, rd_b3;
    reg        saw_resp, saw_done, saw_ref_before_ready;
    integer    beats;

    // 0. Power-up init (nce low).
    settle(POWERUP_CYCLES);
    resetn = 1'b1;
    settle(POWERUP_CYCLES + 4000);
    g = 0;
    while (busy && g < 100_000) begin @(negedge clk); g = g + 1; end
    if (busy) $fatal(1, "TB_PC9821_SDRAM_NCE: controller never left power-up init");

    // Seed baseline words across chip 0 and chip 1.
    wr_dword(27'h000_1000, 32'h1122_3344, 4'hF);
    wr_dword(27'h000_1004, 32'h5566_7788, 4'hF);
    wr_dword(27'h000_1008, 32'h99AA_BBCC, 4'hF);
    wr_dword(27'h000_100C, 32'hDDEE_FF01, 4'hF);
    wr_dword(27'h000_2000, 32'hCAFE_BABE, 4'hF);
    wr_dword(27'h400_1000, 32'hA1B2_C3D4, 4'hF);
    wr_dword(27'h400_2000, 32'hDEAD_C0DE, 4'hF);

    // Enable continuous inhibit monitors (active whenever nce stays high >=2 cycles).
    mon_no_ready  = 1'b1;
    mon_no_ref_c0 = 1'b1;

    // ------------------------------------------------------------------------
    // TEST 1: nce high in IDLE -> suppresses ready, busy stays frozen at 0
    //         (not an accept enable), and request accepts immediately on release.
    // ------------------------------------------------------------------------
    // Wait until controller is cleanly idle (busy == 0).
    g = 0;
    while (busy && g < 200) begin @(negedge clk); g = g + 1; end
    chk(!busy, "T1: expected busy=0 in IDLE before asserting nce");

    @(negedge clk);
    nce        = 1'b1;
    addr0      = 27'h000_1000;
    wr0        = 1'b0;
    be0        = 4'hF;
    burst_cnt0 = 4'd1;
    valid0     = 1'b1;
    // Hold nce high for 30 cycles while valid0 is presented.
    for (k = 0; k < 30; k = k + 1) begin
      @(negedge clk);
      chk(!ready0, "T1: ready0 must stay 0 while nce=1 in IDLE");
      chk(!busy,   "T1: busy must stay frozen at pre-nce 0 while nce=1 in IDLE");
    end

    // Release nce; held valid0 must be accepted and return exact seeded data.
    nce = 1'b0;
    g = 0;
    while (!ready0 && g < 100) begin @(negedge clk); g = g + 1; end
    chk(ready0, "T1: held valid0 must accept after nce release");
    @(negedge clk);
    valid0 = 1'b0;
    saw_resp = 1'b0;
    rd_val   = 32'd0;
    for (g = 0; g < 100 && !saw_resp; g = g + 1) begin
      @(negedge clk);
      if (resp_valid0) begin
        rd_val   = dout0;
        saw_resp = 1'b1;
      end
    end
    chk(saw_resp && (rd_val === 32'h1122_3344), "T1: resumed read data mismatch after IDLE nce");
    settle(10);

    // ------------------------------------------------------------------------
    // TEST 2: nce raised during ACT (immediately on ready0 accept of a 4-dword read)
    //         -> in-flight read still finishes all 4 beats with exact data, busy
    //         stays frozen at 1 after completion while nce=1, waiting port 1 is
    //         blocked until nce drops, and busy returns to live view 1 clk after
    //         nce falls (or serves port 1 immediately).
    // ------------------------------------------------------------------------
    g = 0;
    while (busy && g < 200) begin @(negedge clk); g = g + 1; end
    @(negedge clk);
    addr0 = 27'h000_1000; wr0 = 1'b0; be0 = 4'hF; burst_cnt0 = 4'd4; valid0 = 1'b1;
    g = 0;
    while (!ready0 && g < 200) begin @(negedge clk); g = g + 1; end
    chk(ready0, "T2: port 0 read accept");
    // On this negedge, DUT is in ACT with busy==1. Assert nce=1 and present a waiting port 1 read.
    nce        = 1'b1;
    valid0     = 1'b0;
    addr1      = 27'h400_1000; wr1 = 1'b0; be1 = 4'hF; burst_cnt1 = 4'd1; valid1 = 1'b1;

    beats = 0; saw_done = 1'b0;
    rd_b0 = 32'd0; rd_b1 = 32'd0; rd_b2 = 32'd0; rd_b3 = 32'd0;
    for (g = 0; g < 60; g = g + 1) begin
      @(negedge clk);
      chk(!ready1, "T2: waiting port 1 must not accept while nce=1");
      if (g >= 1) chk(busy, "T2: busy must remain frozen at 1 across ACT/READ completion while nce=1");
      if (resp_valid0) begin
        case (beats)
          0: rd_b0 = dout0;
          1: rd_b1 = dout0;
          2: rd_b2 = dout0;
          3: rd_b3 = dout0;
          default: ;
        endcase
        beats = beats + 1;
        if (burst_done0) saw_done = 1'b1;
      end
    end
    chk(beats == 4 && saw_done, "T2: in-flight 4-dword read must finish completely under nce");
    chk(rd_b0 === 32'h1122_3344 && rd_b1 === 32'h5566_7788 &&
        rd_b2 === 32'h99AA_BBCC && rd_b3 === 32'hDDEE_FF01,
        "T2: in-flight 4-dword read data integrity under ACT nce");
    // Controller is now in IDLE (well past burst_done0) yet busy must STILL be frozen at 1 while nce=1.
    chk(busy, "T2: busy must remain 1 (stale registered copy) in IDLE while nce stays high");

    // First verify busy drops to 0 when nce drops with no pending request (temporarily test busy view cleanly
    // in T3; here release nce with valid1 held so port 1 accepts and returns chip-1 data).
    nce = 1'b0;
    g = 0;
    while (!ready1 && g < 100) begin @(negedge clk); g = g + 1; end
    chk(ready1, "T2: waiting port 1 must accept after nce release");
    @(negedge clk);
    valid1 = 1'b0;
    saw_resp = 1'b0; rd_val = 32'd0;
    for (g = 0; g < 100 && !saw_resp; g = g + 1) begin
      @(negedge clk);
      if (resp_valid1) begin rd_val = dout1; saw_resp = 1'b1; end
    end
    chk(saw_resp && (rd_val === 32'hA1B2_C3D4), "T2: resumed port 1 chip-1 read data mismatch");
    settle(10);

    // ------------------------------------------------------------------------
    // TEST 3: nce raised mid-READ (after CMD_Read appears on pins) + explicit
    //         busy-drop check after nce falls with no waiting request.
    // ------------------------------------------------------------------------
    g = 0;
    while (busy && g < 200) begin @(negedge clk); g = g + 1; end
    @(negedge clk);
    addr0 = 27'h000_2000; wr0 = 1'b0; be0 = 4'hF; burst_cnt0 = 4'd1; valid0 = 1'b1;
    g = 0;
    while (!ready0 && g < 200) begin @(negedge clk); g = g + 1; end
    @(negedge clk);
    valid0 = 1'b0;
    // Wait until CMD_Read is visible on the pins (DUT is in READ state), then raise nce.
    g = 0;
    while (!pin_rd && g < 30) begin @(negedge clk); g = g + 1; end
    chk(pin_rd, "T3: expected CMD_Read on pins");
    nce = 1'b1;
    saw_resp = 1'b0; rd_val = 32'd0;
    for (g = 0; g < 30; g = g + 1) begin
      @(negedge clk);
      if (resp_valid0) begin rd_val = dout0; saw_resp = 1'b1; end
      chk(busy, "T3: busy must remain frozen at 1 after mid-READ completion while nce=1");
    end
    chk(saw_resp && (rd_val === 32'hCAFE_BABE), "T3: mid-READ data integrity under nce");
    // Drop nce with no requester active: 1 cycle later (nce_r==0), busy must reflect live IDLE (0).
    nce = 1'b0;
    @(negedge clk); // nce_r just became 0 at the preceding posedge!
    chk(!busy, "T3: busy must reflect live IDLE (0) 1 cycle after nce deasserts");
    settle(6);

    // ------------------------------------------------------------------------
    // TEST 4: nce raised during WRITE (when CMD_Write appears on pins) ->
    //         in-flight write commits cleanly, waiting port-2 write is blocked
    //         while nce=1 and executes after nce=0; verify both words on read-back.
    // ------------------------------------------------------------------------
    g = 0;
    while (busy && g < 200) begin @(negedge clk); g = g + 1; end
    @(negedge clk);
    addr0 = 27'h000_3000; din0 = 32'h7654_3210; be0 = 4'hF; wr0 = 1'b1; burst_cnt0 = 4'd1; valid0 = 1'b1;
    g = 0;
    while (!ready0 && g < 200) begin @(negedge clk); g = g + 1; end
    @(negedge clk);
    valid0 = 1'b0; wr0 = 1'b0;
    g = 0;
    while (!pin_wr && g < 30) begin @(negedge clk); g = g + 1; end
    chk(pin_wr, "T4: expected CMD_Write on pins");
    nce = 1'b1;
    // Present a waiting port-2 write while nce=1.
    addr2 = 27'h400_3000; din2 = 32'h89AB_CDEF; be2 = 4'hF; wr2 = 1'b1; burst_cnt2 = 4'd1; valid2 = 1'b1;
    for (g = 0; g < 30; g = g + 1) begin
      @(negedge clk);
      chk(!ready2, "T4: waiting port-2 write must not accept while nce=1");
      chk(busy,    "T4: busy must remain frozen at 1 after WRITE completion while nce=1");
    end
    nce = 1'b0;
    g = 0;
    while (!ready2 && g < 100) begin @(negedge clk); g = g + 1; end
    chk(ready2, "T4: waiting port-2 write must accept after nce release");
    @(negedge clk);
    valid2 = 1'b0; wr2 = 1'b0;
    settle(20);
    rd_dword_p0(27'h000_3000, rd_val);
    chk(rd_val === 32'h7654_3210, "T4: in-flight chip-0 write data lost under WRITE nce");
    rd_dword_p0(27'h400_3000, rd_val);
    chk(rd_val === 32'h89AB_CDEF, "T4: resumed chip-1 write data lost after WRITE nce");

    // ------------------------------------------------------------------------
    // TEST 5: nce raised during REFRESH (right after chip-0 AUTO REFRESH on pins)
    //         -> chip-1 AUTO REFRESH still finishes cleanly, busy stays frozen at 1
    //         past completion, waiting port-0 read waits for nce release.
    // ------------------------------------------------------------------------
    c0_before = ref_c0_cnt;
    c1_before = ref_c1_cnt;
    g = 0;
    while ((ref_c0_cnt == c0_before) && g < 2000) begin @(negedge clk); g = g + 1; end
    chk(ref_c0_cnt > c0_before, "T5: observed chip-0 AUTO REFRESH");
    // Controller is now in REFRESH (busy==1), waiting T_RC to refresh chip 1.
    nce = 1'b1;
    addr0 = 27'h400_2000; wr0 = 1'b0; be0 = 4'hF; burst_cnt0 = 4'd1; valid0 = 1'b1;
    for (g = 0; g < 35; g = g + 1) begin
      @(negedge clk);
      chk(!ready0, "T5: waiting read must not accept while nce=1 during/after REFRESH");
      chk(busy,    "T5: busy must stay frozen at 1 across REFRESH completion while nce=1");
    end
    chk(ref_c1_cnt > c1_before, "T5: chip-1 half of in-flight REFRESH must still complete under nce");
    nce = 1'b0;
    g = 0;
    while (!ready0 && g < 100) begin @(negedge clk); g = g + 1; end
    chk(ready0, "T5: waiting read must accept after REFRESH nce release");
    @(negedge clk);
    valid0 = 1'b0;
    saw_resp = 1'b0; rd_val = 32'd0;
    for (g = 0; g < 100 && !saw_resp; g = g + 1) begin
      @(negedge clk);
      if (resp_valid0) begin rd_val = dout0; saw_resp = 1'b1; end
    end
    chk(saw_resp && (rd_val === 32'hDEAD_C0DE), "T5: resumed chip-1 read mismatch after REFRESH nce");
    settle(10);

    // ------------------------------------------------------------------------
    // TEST 6: nce held across a DUE REFRESH -> no refresh fires while nce=1,
    //         and upon nce release the deferred AUTO REFRESH fires IMMEDIATELY
    //         BEFORE a waiting requester is accepted, then the waiting read runs.
    // ------------------------------------------------------------------------
    // Sync to a fresh chip-0 refresh so we know exactly when the next refresh comes due (~638 clks at 90 MHz).
    c0_before = ref_c0_cnt;
    g = 0;
    while ((ref_c0_cnt == c0_before) && g < 2000) begin @(negedge clk); g = g + 1; end
    // Wait for that refresh to finish cleanly into IDLE.
    settle(30);
    chk(!busy, "T6: expected IDLE after sync refresh");
    // Advance close to due refresh, then assert nce=1 and hold past REFRESH_CYCLES.
    settle(500);
    c0_before = ref_c0_cnt;
    c1_before = ref_c1_cnt;
    @(negedge clk);
    nce = 1'b1;
    // Present a waiting read during the due-refresh inhibit window.
    addr0 = 27'h000_1008; wr0 = 1'b0; be0 = 4'hF; burst_cnt0 = 4'd1; valid0 = 1'b1;
    // Hold nce high for 300 cycles (530 + 300 = 830 > 703 tREFI cycles, so need_refresh is definitely set).
    for (g = 0; g < 300; g = g + 1) begin
      @(negedge clk);
      chk(!ready0, "T6: ready0 must stay 0 across due-refresh nce inhibit");
      chk(ref_c0_cnt == c0_before, "T6: no AUTO REFRESH may launch while nce=1");
      chk(!busy, "T6: busy stays frozen at pre-nce 0 during IDLE due-refresh inhibit");
    end

    // Release nce with valid0 STILL held high: deferred AUTO REFRESH must fire immediately BEFORE ready0!
    nce = 1'b0;
    saw_ref_before_ready = 1'b0;
    wait_cyc = 0;
    for (g = 0; g < 100; g = g + 1) begin
      @(negedge clk);
      if ((ref_c0_cnt > c0_before) && !saw_ref_before_ready) begin
        saw_ref_before_ready = 1'b1;
        wait_cyc = g;
      end
      if (ready0) begin
        if (!saw_ref_before_ready)
          fail("T6: ready0 fired BEFORE the deferred AUTO REFRESH upon nce release");
        g = 100;
      end
    end
    chk(saw_ref_before_ready && (wait_cyc <= 4),
        $sformatf("T6: deferred AUTO REFRESH must fire immediately upon nce release (wait_cyc=%0d)", wait_cyc));
    chk(ref_c1_cnt > c1_before, "T6: chip-1 deferred refresh must also complete");
    chk(ready0, "T6: waiting port-0 read must accept after deferred refresh");
    @(negedge clk);
    valid0 = 1'b0;
    saw_resp = 1'b0; rd_val = 32'd0;
    for (g = 0; g < 100 && !saw_resp; g = g + 1) begin
      @(negedge clk);
      if (resp_valid0) begin rd_val = dout0; saw_resp = 1'b1; end
    end
    chk(saw_resp && (rd_val === 32'h99AA_BBCC), "T6: resumed read after deferred refresh data mismatch");
    settle(10);

    // ------------------------------------------------------------------------
    // TEST 7: nce colliding with pre-ACT reservation (pnd_valid) ->
    //         start a 4-dword port-0 read with port-1 read waiting on chip 1 so
    //         pre-ACT opens port-1's row while port-0 finishes; raise nce on the
    //         pre-ACT launch cycle (before IDLE) so pnd_valid=1 enters IDLE under
    //         nce=1; verify pin_act fires coincident with burst_done0, port-1 does
    //         NOT accept while nce=1, then accepts immediately upon nce release
    //         via pnd_take (latency CAS+4 = 6 cycles, proving no re-ACT) with exact data.
    // ------------------------------------------------------------------------
    // Sync just after a refresh so need_refresh does not suppress pre-ACT.
    c0_before = ref_c0_cnt;
    g = 0;
    while ((ref_c0_cnt == c0_before) && g < 2000) begin @(negedge clk); g = g + 1; end
    settle(30);
    @(negedge clk);
    addr0 = 27'h000_1000; wr0 = 1'b0; be0 = 4'hF; burst_cnt0 = 4'd4; valid0 = 1'b1;
    addr1 = 27'h400_2000; wr1 = 1'b0; be1 = 4'hF; burst_cnt1 = 4'd1; valid1 = 1'b0;
    g = 0;
    while (!ready0 && g < 200) begin @(negedge clk); g = g + 1; end
    chk(ready0, "T7: port-0 4-dword read accepted");
    // On this negedge (ACT cycle), drop valid0 and present port-1 read so pre-ACT arms at cycle=12.
    valid0 = 1'b0;
    valid1 = 1'b1;
    // Wait for port-0's ACT on pins (next negedge), then advance 12 cycles to the pre-ACT launch cycle.
    @(negedge clk);
    chk(pin_act, "T7: expected port-0 CMD_BankActivate on pins");
    settle(12);
    // pnd_go is now 1 (launching pre-ACT into IDLE at the upcoming posedge). Assert nce=1 now so
    // pnd_valid=1 enters IDLE with nce already high, inhibiting pnd_take.
    nce = 1'b1;
    @(negedge clk);
    chk(pin_act && burst_done0, "T7: expected pre-ACT CMD_BankActivate coincident with port-0 burst_done0");
    chk(!ready1, "T7: pre-ACT reserved port-1 must not accept on IDLE entry while nce=1");
    for (g = 0; g < 20; g = g + 1) begin
      @(negedge clk);
      chk(!ready1, "T7: pre-ACT reserved port-1 must not accept while nce=1");
    end
    nce = 1'b0;
    // pnd_take must fire on the very next IDLE cycle (ready1 high after next posedge).
    @(negedge clk);
    chk(ready1, "T7: pre-ACT reserved port-1 must accept immediately upon nce release");
    valid1 = 1'b0;
    saw_resp = 1'b0; rd_val = 32'd0; wait_cyc = 0;
    for (g = 1; g <= 20 && !saw_resp; g = g + 1) begin
      @(negedge clk);
      if (resp_valid1) begin rd_val = dout1; saw_resp = 1'b1; wait_cyc = g; end
    end
    chk(saw_resp && (wait_cyc == 6) && (rd_val === 32'hDEAD_C0DE),
        $sformatf("T7: pnd_take resumed read mismatch (saw=%b cyc=%0d want=6 data=%08x)",
                  saw_resp, wait_cyc, rd_val));
    settle(20);

    // Final invariant checks across the entire run.
    chk(bad_ready_nce == 0, $sformatf("Global: %0d ready pulse(s) while nce high", bad_ready_nce));
    chk(bad_ref_nce == 0,   $sformatf("Global: %0d AUTO REFRESH launch(es) while nce high", bad_ref_nce));
    chk(model.module_error_count() == 0,
        $sformatf("Global: strict XSDS model recorded %0d protocol/timing violation(s)", model.module_error_count()));

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_SDRAM_NCE: %0d checks, model violations 0", checks);
      $display("TB_PC9821_SDRAM_NCE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_SDRAM_NCE: FAIL (%0d errors, %0d checks, model violations %0d)",
             errors, checks, model.module_error_count());
    end
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_SDRAM_NCE: TIMEOUT");
  end

endmodule

`default_nettype wire
