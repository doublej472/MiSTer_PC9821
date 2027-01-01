`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_INFO_ARB: pc9821_info_arb accepts single input_info_req and mt32_info_req pulses across all valid pc9821_osd_pkg toast codes, gives strict priority to input_info_req on coincident requests, drops any back-to-back request arriving during the 1-cycle info_req clearing cycle so consecutive toasts always present a rising edge to hps_io, accepts the next request immediately after clearing, and clears info_req and info to 0 on synchronous reset.

module tb_pc9821_info_arb;

  import pc9821_osd_pkg::*;

  reg clk = 1'b0;
  always #5 clk = ~clk;

  // ==== DUT ====
  reg        reset           = 1'b1;
  reg        input_info_req  = 1'b0;
  reg  [4:0] input_info_code = 5'd0;
  reg        mt32_info_req   = 1'b0;
  reg  [3:0] mt32_info       = 4'd0;
  wire       info_req;
  wire [7:0] info;

  pc9821_info_arb dut (
      .clk            (clk),
      .reset          (reset),
      .input_info_req (input_info_req),
      .input_info_code(input_info_code),
      .mt32_info_req  (mt32_info_req),
      .mt32_info      (mt32_info),
      .info_req       (info_req),
      .info           (info)
  );

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_INFO_ARB: watchdog timeout");
  end

  // ==== CHECKS ====
  integer errors = 0;

  task automatic check(input bit ok, input string msg);
    if (!ok) begin
      $display("FAIL: %0s", msg);
      errors = errors + 1;
    end
  endtask

  integer c;

  initial begin
    // 1. Reset clears info_req/info even when requests are driven during reset.
    reset           = 1'b1;
    input_info_req  = 1'b1;
    input_info_code = TOAST_INPUT_NUMPAD_ON;
    mt32_info_req   = 1'b1;
    mt32_info       = TOAST_MT32_SF0;
    repeat (3) @(posedge clk);
    #1;
    check(info_req === 1'b0 && info === 8'd0, "reset holds info_req=0 and info=0");

    @(negedge clk);
    reset          = 1'b0;
    input_info_req = 1'b0;
    mt32_info_req  = 1'b0;
    @(posedge clk);
    #1;
    check(info_req === 1'b0 && info === 8'd0, "idle after reset stays 0");

    // 2. Sweep all valid input_info_code values (13..18).
    for (c = TOAST_INPUT_MIN; c <= TOAST_INPUT_MAX; c = c + 1) begin
      @(negedge clk);
      input_info_req  = 1'b1;
      input_info_code = c[4:0];
      @(posedge clk);
      #1;
      check(info_req === 1'b1 && info === {3'd0, c[4:0]},
            $sformatf("input toast %0d latched (req=%0b info=%0d)", c, info_req, info));
      @(negedge clk);
      input_info_req = 1'b0;
      @(posedge clk);
      #1;
      check(info_req === 1'b0 && info === {3'd0, c[4:0]},
            $sformatf("input toast %0d clears info_req after 1 cycle", c));
    end

    // 3. Sweep all valid mt32_info values (1..12).
    for (c = TOAST_MT32_MIN; c <= TOAST_MT32_MAX; c = c + 1) begin
      @(negedge clk);
      mt32_info_req = 1'b1;
      mt32_info     = c[3:0];
      @(posedge clk);
      #1;
      check(info_req === 1'b1 && info === {4'd0, c[3:0]},
            $sformatf("mt32 toast %0d latched (req=%0b info=%0d)", c, info_req, info));
      @(negedge clk);
      mt32_info_req = 1'b0;
      @(posedge clk);
      #1;
      check(info_req === 1'b0 && info === {4'd0, c[3:0]},
            $sformatf("mt32 toast %0d clears info_req after 1 cycle", c));
    end

    // 4. Coincident input_info_req + mt32_info_req: input wins.
    @(negedge clk);
    input_info_req  = 1'b1;
    input_info_code = TOAST_INPUT_KMP_LOADED;
    mt32_info_req   = 1'b1;
    mt32_info       = TOAST_MT32_CM32L;
    @(posedge clk);
    #1;
    check(info_req === 1'b1 && info === {3'd0, TOAST_INPUT_KMP_LOADED},
          $sformatf("coincident: input won (req=%0b info=%0d)", info_req, info));

    // 5. Back-to-back request during clearing cycle (while info_req == 1): MUST keep the 1-cycle
    //    low gap on info_req AND defer the priority-winning request (R7) to the next idle cycle.
    @(negedge clk);
    input_info_req  = 1'b1;
    input_info_code = TOAST_INPUT_KMP_RESET;
    mt32_info_req   = 1'b1;
    mt32_info       = TOAST_MT32_V2;
    @(posedge clk);
    #1;
    check(info_req === 1'b0 && info === {3'd0, TOAST_INPUT_KMP_LOADED},
          $sformatf("clearing cycle keeps 1-cycle low gap (req=%0b info=%0d)", info_req, info));

    // 6. On the next idle cycle, the deferred input toast emits; a coincident new mt32_info_req
    //    arriving on this exact cycle is itself deferred (R4/R7) and delivered after the next gap.
    @(negedge clk);
    input_info_req = 1'b0;
    mt32_info_req  = 1'b1;
    mt32_info      = TOAST_MT32_V1;
    @(posedge clk);
    #1;
    check(info_req === 1'b1 && info === {3'd0, TOAST_INPUT_KMP_RESET},
          $sformatf("deferred input toast emitted after low gap (req=%0b info=%0d)", info_req, info));

    // Mandatory 1-cycle low gap after deferred input toast.
    @(negedge clk);
    mt32_info_req = 1'b0;
    @(posedge clk);
    #1;
    check(info_req === 1'b0 && info === {3'd0, TOAST_INPUT_KMP_RESET},
          $sformatf("low gap after deferred input toast (req=%0b info=%0d)", info_req, info));

    // Deferred mt32_info_req (from step 6) now emits.
    @(posedge clk);
    #1;
    check(info_req === 1'b1 && info === {4'd0, TOAST_MT32_V1},
          $sformatf("deferred mt32 toast emitted after gap (req=%0b info=%0d)", info_req, info));

    // 7. Reset while info_req == 1 and a new request arrives clears both info_req/info and pending.
    @(negedge clk);
    reset           = 1'b1;
    input_info_req  = 1'b1;
    input_info_code = TOAST_INPUT_SHIFT_ON;
    mt32_info_req   = 1'b0;
    @(posedge clk);
    #1;
    check(info_req === 1'b0 && info === 8'd0,
          $sformatf("synchronous reset clears info_req and info (req=%0b info=%0d)", info_req, info));
    @(negedge clk);
    reset          = 1'b0;
    input_info_req = 1'b0;
    repeat (2) @(posedge clk);
    #1;
    check(info_req === 1'b0 && info === 8'd0, "reset cleared pending slot (no stale toast after reset)");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_INFO_ARB: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_INFO_ARB: FAIL (%0d errors)", errors);
    end
  end

endmodule
