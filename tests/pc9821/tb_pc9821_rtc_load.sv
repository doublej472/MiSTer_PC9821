`timescale 1ns / 1ps
`default_nettype none

// ==== WHAT THIS PROVES ====
// TB_PC9821_RTC_LOAD: pure black-box verification of pc9821_rtc_load.sv battery-backed RTC host-load policy across four independent instances: initial host load before cpu_run on rtc_upd toggle, initial load on cal_rst deassertion when a valid non-zero BCD date is already present, late non-zero BCD host update after cpu_run when the guest has not issued CMD_TIMESET, permanent suppression across warm resets once the guest has issued CMD_TIMESET, and rejection of invalid zero-month or zero-day BCD dates.

module tb_pc9821_rtc_load;
  reg clk = 1'b0;
  always #10 clk = ~clk;

  localparam [55:0] VALID_RTC = 56'h05_26_09_12_12_34_56;
  localparam [55:0] ZERO_DAY  = 56'h05_26_09_00_12_34_56;
  localparam [55:0] ZERO_MON  = 56'h05_26_00_12_12_34_56;

  // ==== DUT ====
  // Instance A: host update arrives before cpu_run (while cal_rst=1).
  reg         a_cal_rst = 1'b1, a_rtc_upd = 1'b0, a_timeset = 1'b0;
  reg  [55:0] a_rtc = 56'd0;
  wire        a_load;
  pc9821_rtc_load dut_a (
      .clk(clk), .cal_rst(a_cal_rst), .rtc(a_rtc),
      .rtc_upd(a_rtc_upd), .cal_timeset(a_timeset), .rtc_load(a_load)
  );

  // Instance B: valid date already present without rtc_upd toggle; loads once on cal_rst release.
  reg         b_cal_rst = 1'b1, b_rtc_upd = 1'b0, b_timeset = 1'b0;
  reg  [55:0] b_rtc = VALID_RTC;
  wire        b_load;
  pc9821_rtc_load dut_b (
      .clk(clk), .cal_rst(b_cal_rst), .rtc(b_rtc),
      .rtc_upd(b_rtc_upd), .cal_timeset(b_timeset), .rtc_load(b_load)
  );

  // Instance C: late non-zero BCD update after cpu_run (cal_rst=0, no guest timeset).
  reg         c_cal_rst = 1'b1, c_rtc_upd = 1'b0, c_timeset = 1'b0;
  reg  [55:0] c_rtc = 56'd0;
  wire        c_load;
  pc9821_rtc_load dut_c (
      .clk(clk), .cal_rst(c_cal_rst), .rtc(c_rtc),
      .rtc_upd(c_rtc_upd), .cal_timeset(c_timeset), .rtc_load(c_load)
  );

  // Instance D: guest issues CMD_TIMESET before any host date arrives; suppresses all future loads even across reset.
  reg         d_cal_rst = 1'b1, d_rtc_upd = 1'b0, d_timeset = 1'b0;
  reg  [55:0] d_rtc = 56'd0;
  wire        d_load;
  pc9821_rtc_load dut_d (
      .clk(clk), .cal_rst(d_cal_rst), .rtc(d_rtc),
      .rtc_upd(d_rtc_upd), .cal_timeset(d_timeset), .rtc_load(d_load)
  );

  integer errors = 0;

  task automatic chk(input got, input want, input string msg);
    begin
      if (got !== want) begin
        $display("FAIL %s: got %b want %b @ %0t", msg, got, want, $time);
        errors = errors + 1;
      end
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (3) @(negedge clk);

    // --- Case A: invalid dates ignored; valid pre-run toggle loads; post-run does not reload ---
    a_rtc = ZERO_DAY; a_rtc_upd = 1'b1; #1;
    chk(a_load, 1'b0, "A: zero-day date ignored on toggle");
    @(negedge clk);
    a_rtc = ZERO_MON; a_rtc_upd = 1'b0; #1;
    chk(a_load, 1'b0, "A: zero-month date ignored on toggle");
    @(negedge clk);
    a_rtc = VALID_RTC; a_rtc_upd = 1'b1; #1;
    chk(a_load, 1'b1, "A: valid pre-run toggle asserts rtc_load");
    @(negedge clk); #1;
    chk(a_load, 1'b0, "A: rtc_load drops after edge");
    // A second pre-run toggle before cpu_run still updates (guest has not run yet).
    a_rtc_upd = 1'b0; #1;
    chk(a_load, 1'b1, "A: second pre-run toggle still loads");
    @(negedge clk);
    // Release cal_rst (cpu_run rises): already loaded -> must NOT pulse again.
    a_cal_rst = 1'b0; #1;
    chk(a_load, 1'b0, "A: cal_rst release does not double-load");
    @(negedge clk);
    // Subsequent host toggle after cpu_run must NOT overwrite battery-backed RTC.
    a_rtc_upd = 1'b1; #1;
    chk(a_load, 1'b0, "A: post-run toggle suppressed once loaded");
    @(negedge clk);
    // Warm reset + toggle must still NOT overwrite (rtc_guest & rtc_set persist!).
    a_cal_rst = 1'b1; a_rtc_upd = 1'b0; #1;
    chk(a_load, 1'b0, "A: warm reset + toggle suppressed");
    @(negedge clk);
    a_cal_rst = 1'b0; #1;
    chk(a_load, 1'b0, "A: warm reset release stays suppressed");

    // --- Case B: static valid date before release -> loads once on first active cycle ---
    @(negedge clk); #1;
    chk(b_load, 1'b0, "B: no load while cal_rst=1 without toggle");
    b_cal_rst = 1'b0; #1;
    chk(b_load, 1'b1, "B: loads on first non-reset cycle");
    @(negedge clk); #1;
    chk(b_load, 1'b0, "B: clears after one cycle");
    // Warm reset must NOT reload.
    b_cal_rst = 1'b1; @(negedge clk);
    b_cal_rst = 1'b0; #1;
    chk(b_load, 1'b0, "B: warm reset never reloads");

    // --- Case C: late valid HPS RTC after cpu_run ---
    @(negedge clk);
    c_cal_rst = 1'b0; #1;
    chk(c_load, 1'b0, "C: zero date does not load on cpu_run");
    repeat (3) @(negedge clk);
    c_rtc = VALID_RTC; c_rtc_upd = 1'b1; #1;
    chk(c_load, 1'b1, "C: late valid BCD date after cpu_run loads once");
    @(negedge clk); #1;
    chk(c_load, 1'b0, "C: load is single-cycle");
    // Second late update is ignored.
    c_rtc_upd = 1'b0; #1;
    chk(c_load, 1'b0, "C: second late update ignored");
    @(negedge clk);
    c_cal_rst = 1'b1; @(negedge clk);
    c_cal_rst = 1'b0; #1;
    chk(c_load, 1'b0, "C: warm reset keeps late-loaded clock");

    // --- Case D: guest CMD_TIMESET suppresses all host loads even across warm reset ---
    @(negedge clk);
    d_cal_rst = 1'b0; #1;
    chk(d_load, 1'b0, "D: zero date does not load");
    @(negedge clk);
    d_timeset = 1'b1; @(negedge clk);
    d_timeset = 1'b0;
    d_rtc = VALID_RTC; d_rtc_upd = 1'b1; #1;
    chk(d_load, 1'b0, "D: late host toggle suppressed after guest CMD_TIMESET");
    @(negedge clk);
    d_cal_rst = 1'b1; d_rtc_upd = 1'b0; #1;
    chk(d_load, 1'b0, "D: warm reset + host toggle suppressed after guest CMD_TIMESET");
    @(negedge clk);
    d_cal_rst = 1'b0; #1;
    chk(d_load, 1'b0, "D: warm reset release suppressed after guest CMD_TIMESET");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_RTC_LOAD: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_RTC_LOAD: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #100_000;
    $fatal(1, "TB_PC9821_RTC_LOAD: TIMEOUT");
  end

endmodule

`default_nettype wire
