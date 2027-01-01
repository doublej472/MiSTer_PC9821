`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_SDRAM_RESET_PULSE: a resetn pulse ONE clock long, placed in the cycle the controller's 200 us power-up hold completes, restarts the controller's whole power-up sequence like a long reset does - the REAL src/memory/sdram.v at the shipped settings (90 MHz CL2, ADQM=1, FAST_GRADE=0, a 128 MB module, GATHER_K=4, DDIO pins) against the STRICT XSDS module model at the -7 grade (AS4C32M16SB datasheet Rev 1.4 Table 16: tRCD/tRP 21, tRC 63, tRRD/tMRD/tWR 14, tRAS 42 ns), clocked by the lagging SDRAM_CLK as on a MiSTer. In each of sixteen trials (a long reset, then one-clock pulses in the cycle the hold completes after it and again 200 us later, with a stream of port-0 single-dword stores presented into the second pulse at a phase one clock later per trial) every reset release is followed, on each chip select, read off the module's own pins, by NO command for 200 us (the datasheet power-up hold), then PRECHARGE ALL, then at least two AUTO REFRESH, then MODE REGISTER SET (AS4C32M16SB datasheet Rev 1.4 Note 11, Power up Sequence) before any ACTIVATE, READ or WRITE, and exactly one such sequence completes per trial (each pulse lands before the sequence it cuts short has issued a command); after the last pulse a store and its read-back round trip; and the module model records no protocol or timing violation (tRAS from the ACT the second pulse cuts short to the next PRECHARGE among them), judged by its own error count.
// Judge: the MiSTer community XSDS module model (xsds_128mbyte_sdram_model.sv, CONTROLLER_GUIDE rules) at the -7 grade and the AS4C32M16SB datasheet Rev 1.4 power-up sequence (Note 11), checked on the module's pins.

`default_nettype none

module tb_pc9821_sdram_reset_pulse;
  localparam integer FREQ   = 90_000_000;
  localparam real    TCK_NS = 1e9 / FREQ;
  localparam integer POWERUP_CYCLES = (FREQ / 1_000_000) * 230;
  localparam integer TRIALS = 16;
  // AS4C32M16SB datasheet Rev 1.4 Note 11: a 200 us hold before the first command of the power-up sequence.
  localparam real    HOLD_NS = 200_000.0;

  reg clk = 1'b0;
  always #(TCK_NS / 2.0) clk = ~clk;

  // Pin clock and read return as tb_pc9821_sdram_strict.sv's rig sets them at 90 MHz (tools/profile/profile_gen.py IO_MODEL).
  localparam real    PIN_LEAD_NS  = TCK_NS - 3.743;
  localparam real    DQ_RETURN_NS = 4.704;

  reg sdram_clk = 1'b0;
  initial begin
    #(PIN_LEAD_NS);
    forever #(TCK_NS / 2.0) sdram_clk = ~sdram_clk;
  end

  reg resetn          = 1'b0;
  reg nce             = 1'b0;
  reg refresh_allowed = 1'b1;
  reg  [1:0] sdram_size = 2'd3;
  wire busy;

  wire [15:0] SDRAM_DQ;
  wire [15:0] MODULE_DQ;
  wire [12:0] SDRAM_A;
  wire  [1:0] SDRAM_DQM;
  wire  [1:0] SDRAM_BA;
  wire        SDRAM_nWE, SDRAM_nRAS, SDRAM_nCAS, SDRAM_CKE;
  wire        SDRAM_nCS;

  integer errors = 0;
  integer checks = 0;

  // ==== DUT ====
  reg         valid0 = 1'b0;
  wire        ready0;
  reg         wr0    = 1'b0;
  reg  [26:0] addr0  = 27'd0;
  reg  [31:0] din0   = 32'd0;
  reg  [31:0] din0_hi = 32'd0;
  reg         gath0  = 1'b0;
  reg [440:0] gath0_extra = 441'd0;
  wire [31:0] dout0;
  wire        resp_valid0, burst_done0;
  reg   [3:0] be0 = 4'hF;
  reg   [3:0] burst_cnt0 = 4'd1;

  wire        ready1, ready2, ready3;
  wire [31:0] dout1, dout2, dout3;
  wire        resp_valid1, resp_valid2, resp_valid3;
  wire        burst_done1, burst_done2, burst_done3;

  sdram #(
      .SYS_CLOCK_HZ(FREQ), .ADQM(1'b1), .FAST_GRADE(1'b0),
      .GATHER_K(4),
      .DQ_IN_DDIO(1'b1),
      .OUT_DDIO(1'b1)
  ) dut (
      .SDRAM_DQ(SDRAM_DQ), .SDRAM_A(SDRAM_A), .SDRAM_DQM(SDRAM_DQM), .SDRAM_BA(SDRAM_BA),
      .SDRAM_nWE(SDRAM_nWE), .SDRAM_nRAS(SDRAM_nRAS), .SDRAM_nCAS(SDRAM_nCAS),
      .SDRAM_nCS(SDRAM_nCS), .SDRAM_CKE(SDRAM_CKE),
      .clk(clk), .resetn(resetn), .warm_reset(1'b0), .nce(nce), .refresh_allowed(refresh_allowed), .busy(busy),
      .sdram_size(sdram_size),
      .valid0(valid0), .ready0(ready0), .wr0(wr0), .addr0(addr0), .din0(din0),
      .din0_hi(din0_hi), .gath0(gath0), .gath0_extra(gath0_extra),
      .dout0(dout0), .be0(be0), .resp_valid0(resp_valid0),
      .burst_cnt0(burst_cnt0), .burst_done0(burst_done0),
      .valid1(1'b0), .ready1(ready1), .wr1(1'b0), .addr1(27'd0), .din1(32'd0), .dout1(dout1),
      .be1(4'hF), .resp_valid1(resp_valid1), .burst_cnt1(4'd1), .burst_done1(burst_done1),
      .valid2(1'b0), .ready2(ready2), .wr2(1'b0), .addr2(27'd0), .din2(32'd0), .dout2(dout2),
      .be2(4'hF), .resp_valid2(resp_valid2), .burst_cnt2(4'd1), .burst_done2(burst_done2),
      .valid3(1'b0), .ready3(ready3), .wr3(1'b0), .addr3(27'd0), .din3(32'd0), .dout3(dout3),
      .be3(4'hF), .resp_valid3(resp_valid3), .burst_cnt3(4'd1), .burst_done3(burst_done3)
  );

  // The board straps DQML/DQMH to A11/A12, so the model has no DQM port.
  xsds_128mbyte_sdram_model #(
      .DEBUG(1'b0), .STRICT_TIMING(1'b1), .WARN_TREFI(1'b0), .INIT_UNWRITTEN_TO_X(1'b0),
      .GRADE(7)
  ) model (
      .Clk(sdram_clk), .Cs1_n(SDRAM_nCS), .Ras_n(SDRAM_nRAS), .Cas_n(SDRAM_nCAS), .We_n(SDRAM_nWE),
      .Ba(SDRAM_BA), .Addr(SDRAM_A), .Dq(MODULE_DQ)
  );

  wire        ctl_wr_pin = ({SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} == 3'b100);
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
  // The power-up sequence on the module's pins, per chip select, restarted by every clock edge
  // that samples resetn low. A command is dated by its launch edge (its pin time less the pin lead),
  // so the command a reset edge itself launches - decided before the reset - is not counted.
  realtime rst_edge = 0.0;
  int      seq [0:1];          // 0: hold, then PRECHARGE ALL; 1: AUTO REFRESH; 2: MRS seen
  int      seq_refs [0:1];
  int      init_runs [0:1];
  int      hold_bad = 0, order_bad = 0;
  initial begin seq[0] = 2; seq[1] = 2; seq_refs[0] = 0; seq_refs[1] = 0; init_runs[0] = 0; init_runs[1] = 0; end

  always @(posedge clk)
    if (!resetn) begin
      rst_edge = $realtime;
      seq[0] = 0; seq[1] = 0;
      seq_refs[0] = 0; seq_refs[1] = 0;
    end

  wire [2:0] pin_cmd = {SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE};
  always @(posedge sdram_clk) begin : pin_watch
    realtime launch;
    int c;
    launch = $realtime - PIN_LEAD_NS;
    c = SDRAM_nCS;
    if (pin_cmd != 3'b111 && launch > rst_edge + TCK_NS / 2.0) begin
      if (launch < rst_edge + HOLD_NS) begin
        hold_bad = hold_bad + 1;
        if (hold_bad <= 4)
          $display("FAIL hold: command %03b on chip %0d %0.1f ns after the reset edge at %0.1f ns (the power-up hold is %0.0f ns)",
                   pin_cmd, c, launch - rst_edge, rst_edge, HOLD_NS);
      end
      case (pin_cmd)
        3'b010: if (seq[c] == 0 && SDRAM_A[10]) seq[c] = 1;              // PRECHARGE ALL
        3'b001: if (seq[c] == 1) seq_refs[c] = seq_refs[c] + 1;          // AUTO REFRESH
        3'b000: if (seq[c] == 1 && seq_refs[c] >= 2) begin              // MODE REGISTER SET
                  seq[c] = 2; init_runs[c] = init_runs[c] + 1;
                end else begin
                  order_bad = order_bad + 1;
                  $display("FAIL order: MRS on chip %0d at %0.1f ns before PRECHARGE ALL and two AUTO REFRESH", c, launch);
                end
        3'b011, 3'b101, 3'b100: if (seq[c] != 2) begin                  // ACTIVATE, READ, WRITE
                  order_bad = order_bad + 1;
                  if (order_bad <= 4)
                    $display("FAIL order: command %03b on chip %0d at %0.1f ns before its power-up sequence completed (step %0d, %0d AUTO REFRESH)",
                             pin_cmd, c, launch, seq[c], seq_refs[c]);
                end
        default: ;
      endcase
    end
  end

  // ==== STIMULUS ====
  task automatic settle(input integer n);
    integer k;
    begin
      for (k = 0; k < n; k = k + 1) @(negedge clk);
    end
  endtask

  // The 200 us power-up hold is exactly (FREQ/1000)*200/1000 = 18000 clocks from resetn release;
  // rst_done rises on clock 18001, and the first PRECHARGE ALL appears on pins 2 clocks later.
  localparam integer HOLD_DONE_CYC = (FREQ / 1000) * 200 / 1000 + 1;
  integer since_rst_rel = 0;
  always @(posedge clk) begin
    if (!resetn) since_rst_rel <= 0;
    else         since_rst_rel <= since_rst_rel + 1;
  end

  // Wait for the cycle the 200 us hold completes (the clock before the first power-up command) and return clocks waited.
  task automatic wait_hold_done(output integer n);
    begin
      n = 0;
      while ((since_rst_rel < HOLD_DONE_CYC) && (n < 40_000)) begin @(negedge clk); n = n + 1; end
      if (n >= 40_000) $fatal(1, "TB_PC9821_SDRAM_RESET_PULSE: FAIL (the hold never completed)");
    end
  endtask

  task automatic pulse();
    begin
      resetn = 1'b0;
      @(negedge clk);
      resetn = 1'b1;
    end
  endtask

  // A stream of port-0 single-dword stores, each to its own row, presented back to back.
  bit     stream_on = 1'b0;
  integer stream_n  = 0;
  always @(negedge clk) begin
    if (stream_on) begin
      if (!valid0 || ready0) begin
        addr0 = 27'(27'h010_0000 + stream_n * 27'h0000_0804);
        din0  = 32'h5E00_0000 + stream_n;
        be0 = 4'hF; wr0 = 1'b1; burst_cnt0 = 4'd1; gath0 = 1'b0;
        valid0 = 1'b1;
        stream_n = stream_n + 1;
      end
    end
  end

  task automatic wr_dword(input [26:0] a, input [31:0] d);
    integer g;
    begin
      @(negedge clk);
      addr0 = a; din0 = d; be0 = 4'hF; wr0 = 1'b1; burst_cnt0 = 4'd1; gath0 = 1'b0;
      valid0 = 1'b1;
      g = 0;
      while (!ready0 && g < 60_000) begin @(negedge clk); g = g + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_RESET_PULSE: FAIL (no accept for the write at %07x)", a);
      @(negedge clk);
      valid0 = 1'b0; wr0 = 1'b0;
      settle(8);
    end
  endtask

  task automatic rd_dword(input [26:0] a, output [31:0] w);
    integer g;
    begin
      @(negedge clk);
      addr0 = a; be0 = 4'hF; wr0 = 1'b0; burst_cnt0 = 4'd1; gath0 = 1'b0;
      valid0 = 1'b1;
      g = 0;
      while (!ready0 && g < 60_000) begin @(negedge clk); g = g + 1; end
      if (!ready0) $fatal(1, "TB_PC9821_SDRAM_RESET_PULSE: FAIL (no accept for the read at %07x)", a);
      @(negedge clk);
      valid0 = 1'b0;
      g = 0;
      w = 32'hxxxx_xxxx;
      while (g < 200) begin
        @(negedge clk);
        if (resp_valid0) begin w = dout0; g = 200; end
        g = g + 1;
      end
      settle(8);
    end
  endtask

  task automatic wait_init();
    integer g;
    begin
      g = 0;
      while (!(seq[0] == 2 && seq[1] == 2 && !busy) && g < 60_000) begin @(negedge clk); g = g + 1; end
    end
  endtask

  integer t, d, n, viol_before;
  reg [31:0] r;

  // ==== VERDICT ====
  initial begin
    settle(POWERUP_CYCLES);
    resetn = 1'b1;
    for (t = 0; t < TRIALS; t = t + 1) begin
      viol_before = model.module_error_count();
      // A long reset, then the first one-clock pulse in the cycle the hold completes.
      resetn = 1'b0;
      settle(8);
      resetn = 1'b1;
      wait_hold_done(d);
      pulse();
      // The stores start (300 - t) clocks before the second completion would be due after it.
      settle(d - 300 + t);
      stream_on = 1'b1;
      wait_hold_done(n);
      pulse();
      stream_on = 1'b0;
      valid0 = 1'b0; wr0 = 1'b0;
      wait_init();
      checks = checks + 1;
      if (!(seq[0] == 2 && seq[1] == 2) || busy) begin
        $display("FAIL trial %0d: the power-up sequence did not complete after the second pulse (chip 0 step %0d, chip 1 step %0d, busy %0d)",
                 t, seq[0], seq[1], busy);
        errors = errors + 1;
      end
      wr_dword(27'h000_4000 + 27'(t * 4), 32'hC0DE_0000 + t);
      rd_dword(27'h000_4000 + 27'(t * 4), r);
      checks = checks + 1;
      if (r !== 32'hC0DE_0000 + t) begin
        $display("FAIL trial %0d: read back %08x, want %08x", t, r, 32'hC0DE_0000 + t);
        errors = errors + 1;
      end
      $display("NOTE trial %0d: hold %0d clocks, %0d stores issued, model violations this trial %0d",
               t, d, stream_n, model.module_error_count() - viol_before);
      stream_n = 0;
    end

    checks = checks + 3;
    if (hold_bad != 0) begin
      $display("FAIL: %0d command(s) inside the 200 us power-up hold after a reset", hold_bad);
      errors = errors + 1;
    end
    if (order_bad != 0) begin
      $display("FAIL: %0d command(s) out of the power-up order after a reset", order_bad);
      errors = errors + 1;
    end
    if (init_runs[0] != TRIALS || init_runs[1] != TRIALS) begin
      $display("FAIL: %0d/%0d complete power-up sequences on chip 0/1, want %0d (one per trial: each pulse cuts the hold before it short)",
               init_runs[0], init_runs[1], TRIALS);
      errors = errors + 1;
    end
    checks = checks + 1;
    if (model.module_error_count() != 0) begin
      $display("FAIL: the strict XSDS model recorded %0d protocol/timing violation(s)", model.module_error_count());
      errors = errors + 1;
    end
    $display("TB_PC9821_SDRAM_RESET_PULSE: %0d check(s), %0d mismatch(es), model violations %0d",
             checks, errors, model.module_error_count());
    if (errors == 0) begin
      $display("TB_PC9821_SDRAM_RESET_PULSE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_SDRAM_RESET_PULSE: FAIL (%0d error(s))", errors);
    end
  end

  initial begin
    #500_000_000;
    $fatal(1, "TB_PC9821_SDRAM_RESET_PULSE: FAIL (watchdog)");
  end

endmodule

`default_nettype wire
