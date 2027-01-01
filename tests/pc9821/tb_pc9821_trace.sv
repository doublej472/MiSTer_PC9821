`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_TRACE:
// The instruction trace records one ring entry per EIP transition carrying the cycles spent at that PC, commits the PC it is stuck on with a saturated dwell so the stall itself is in the ring, wraps without losing the newest transitions, and dumps it oldest-first as ASCII hex framed by a header, a labelled stall-context line, and a footer; and it arms its stall detector only after real transitions, so a reset is not mistaken for a wedge. The context line carries the address of the transaction the CPU was waiting on when the detector fired, with its write bit and the valid/ready/response flags beside it, and the font port's own request valid - the one thing a ring of past PCs cannot say, and the field a raw capture needs labelled because nothing else tells an operator what a bare hex run means. And a dump fired by the external trigger leaves the stall detector armed, so a wedge after it is still dumped with its stall record (FAIL-FIRST, every dump disarmed it).

`default_nettype none

module tb_pc9821_trace;

  reg clk = 1'b0;
  always #5 clk = ~clk;

  reg         reset = 1'b1;
  reg  [15:0] cs = 16'hF800;
  reg  [31:0] eip = 32'h0000_0100;
  reg         out_ready = 1'b1;
  reg  [31:0] ctx_addr = 32'h000A_8000;
  reg         ctx_write = 1'b1;
  reg         ctx_valid = 1'b1;
  reg         ctx_ready = 1'b0;
  reg         ctx_resp_valid = 1'b0;
  reg         ctx_fmem_valid = 1'b0;
  reg         trig = 1'b0;

  wire [7:0]  out_byte;
  wire        out_we;

  // ==== DUT ====

  pc9821_trace #(
      .AW(3),
      .STALL_CYCLES(24),
      .ARM_RECORDS(3)
  ) dut (
      .clk(clk), .reset(reset), .cs(cs), .eip(eip),
      .ctx_addr(ctx_addr), .ctx_write(ctx_write),
      .ctx_valid(ctx_valid), .ctx_ready(ctx_ready),
      .ctx_resp_valid(ctx_resp_valid),
      .ctx_fmem_valid(ctx_fmem_valid),
      .trig(trig),
      .out_ready(out_ready), .out_byte(out_byte), .out_we(out_we)
  );

  // Second instance with ARM_RECORDS=0 to verify first-cycle (!started) trigger captures live PC.
  reg         reset0 = 1'b1;
  reg  [15:0] cs0 = 16'h0000;
  reg  [31:0] eip0 = 32'h0000_0000;
  reg         trig0 = 1'b0;
  reg         out_ready0 = 1'b1;
  wire [7:0]  out_byte0;
  wire        out_we0;

  pc9821_trace #(
      .AW(3),
      .STALL_CYCLES(24),
      .ARM_RECORDS(0)
  ) dut0 (
      .clk(clk), .reset(reset0), .cs(cs0), .eip(eip0),
      .ctx_addr(32'h000E_4321), .ctx_write(1'b0),
      .ctx_valid(1'b1), .ctx_ready(1'b1),
      .ctx_resp_valid(1'b0),
      .ctx_fmem_valid(1'b0),
      .trig(trig0),
      .out_ready(out_ready0), .out_byte(out_byte0), .out_we(out_we0)
  );

  // ==== CHECKS ====

  reg [7:0] cap [0:1023];
  integer   capn = 0;
  reg [7:0] cap0 [0:1023];
  integer   capn0 = 0;
  integer   errors = 0;

  always @(posedge clk) begin
    if (out_we && out_ready) begin
      cap[capn] = out_byte;
      capn = capn + 1;
    end
    if (out_we0 && out_ready0) begin
      cap0[capn0] = out_byte0;
      capn0 = capn0 + 1;
    end
  end

  localparam integer LINE = 20;
  localparam integer HDRL = 9;
  localparam integer FTRL = 13;
  localparam integer CTXL = 36;

  function [3:0] unhex(input [7:0] c);
    if (c >= "0" && c <= "9")      unhex = c - "0";
    else if (c >= "A" && c <= "F") unhex = c - "A" + 4'd10;
    else                           unhex = 4'hF;
  endfunction

  function [15:0] f16(input integer b);
    f16 = {unhex(cap[b]), unhex(cap[b+1]), unhex(cap[b+2]), unhex(cap[b+3])};
  endfunction

  function [31:0] f32(input integer b);
    f32 = {unhex(cap[b]), unhex(cap[b+1]), unhex(cap[b+2]), unhex(cap[b+3]),
           unhex(cap[b+4]), unhex(cap[b+5]), unhex(cap[b+6]), unhex(cap[b+7])};
  endfunction

  task automatic get_rec(input integer i, output [15:0] r_cs, output [31:0] r_eip,
                         output [15:0] r_dw);
    integer b;
    begin
      b = HDRL + CTXL + i * LINE;
      r_cs  = f16(b);
      r_eip = f32(b + 5);
      r_dw  = f16(b + 14);
    end
  endtask

  function [31:0] ctx_addr_of(input integer b); ctx_addr_of = f32(b + 6); endfunction
  function [3:0]  ctx_wr_of  (input integer b); ctx_wr_of   = unhex(cap[b + 17]); endfunction
  function [3:0]  ctx_v_of   (input integer b); ctx_v_of    = unhex(cap[b + 21]); endfunction
  function [3:0]  ctx_r_of   (input integer b); ctx_r_of    = unhex(cap[b + 25]); endfunction
  function [3:0]  ctx_s_of   (input integer b); ctx_s_of    = unhex(cap[b + 29]); endfunction
  function [3:0]  ctx_f_of   (input integer b); ctx_f_of    = unhex(cap[b + 33]); endfunction

  task automatic expect_line(input integer i, input [15:0] e_cs, input [31:0] e_eip,
                             input [15:0] e_dw);
    reg [15:0] g_cs, g_dw;
    reg [31:0] g_eip;
    begin
      get_rec(i, g_cs, g_eip, g_dw);
      if (g_cs !== e_cs || g_eip !== e_eip || g_dw !== e_dw) begin
        errors = errors + 1;
        $display("  FAIL  entry %0d: got %04X:%08X dwell %04X, expected %04X:%08X dwell %04X",
                 i, g_cs, g_eip, g_dw, e_cs, e_eip, e_dw);
      end
    end
  endtask

  task automatic check(input bit cond, input [255:0] what);
    if (!cond) begin
      errors = errors + 1;
      $display("  FAIL  %0s", what);
    end
  endtask

  task automatic hold(input integer cycles);
    integer k;
    begin
      for (k = 0; k < cycles; k = k + 1) @(posedge clk);
    end
  endtask

  task automatic set_pc(input [15:0] n_cs, input [31:0] n_eip);
    begin
      cs = n_cs; eip = n_eip;
    end
  endtask

  task automatic do_reset();
    begin
      reset = 1'b1; capn = 0;
      repeat (3) @(posedge clk);
      reset = 1'b0;
    end
  endtask

  integer i;
  integer n_rec;
  reg [15:0] rec_cs0, rec_dw0;
  reg [31:0] rec_eip0;

  // ==== VERDICT ====
  initial begin

    do_reset();
    set_pc(16'hF800, 32'h0000_0100); hold(5);
    set_pc(16'hF800, 32'h0000_0105); hold(5);
    set_pc(16'hF800, 32'h0000_0110); hold(5);
    set_pc(16'hF800, 32'h0000_012B); hold(40);
    hold(400);

    check(cap[0] === 8'h0D && cap[1] === 8'h0A, "header starts with CR LF");
    check(cap[2] === "T" && cap[3] === "R" && cap[4] === "A" && cap[5] === "C" && cap[6] === "E",
          "header spells TRACE");
    check(cap[7] === 8'h0D && cap[8] === 8'h0A, "header ends with CR LF");

    // ==== THE CONTEXT LINE, and it is why this instrument exists: the ring says where the CPU had
    check(cap[HDRL + 0] === "C" && cap[HDRL + 1] === "T" && cap[HDRL + 2] === "X",
          "the context line starts with CTX");
    check(cap[HDRL + 4] === "A" && cap[HDRL + 5] === "=", "the address field is labelled A=");
    check(cap[HDRL + 15] === "W" && cap[HDRL + 19] === "V" &&
          cap[HDRL + 23] === "R" && cap[HDRL + 27] === "S" && cap[HDRL + 31] === "F",
          "every flag is labelled W= V= R= S= F=, so a raw capture is readable");
    check(ctx_addr_of(HDRL) === 32'h000A_8000,
          "the context carries the address the CPU was waiting on");
    check(ctx_wr_of(HDRL) === 4'h1 && ctx_v_of(HDRL) === 4'h1 &&
          ctx_r_of(HDRL) === 4'h0 && ctx_s_of(HDRL) === 4'h0 && ctx_f_of(HDRL) === 4'h0,
          "and the flags as driven: a write, valid, never ready, no response, no font in flight");
    check(cap[HDRL + 34] === 8'h0D && cap[HDRL + 35] === 8'h0A,
          "the context line ends with CR LF");

    n_rec = (capn - HDRL - CTXL - FTRL) / LINE;
    check(n_rec == 4, "four entries: three transitions plus the stalled PC");

    expect_line(0, 16'hF800, 32'h0000_0100, 16'd4);
    expect_line(1, 16'hF800, 32'h0000_0105, 16'd4);
    expect_line(2, 16'hF800, 32'h0000_0110, 16'd4);
    expect_line(3, 16'hF800, 32'h0000_012B, 16'hFFFF);

    check(cap[HDRL + CTXL + 4*LINE + 0] === 8'h0D && cap[HDRL + CTXL + 4*LINE + 1] === 8'h0A,
          "footer starts with CR LF");
    check(cap[HDRL + CTXL + 4*LINE + 2] === "T" && cap[HDRL + CTXL + 4*LINE + 12] === 8'h0A,
          "footer spells TRACE END and ends with LF");

    $display("  scenario 1: one entry per transition, dwell carried, stalled PC committed");

    do_reset();
    for (i = 0; i < 12; i = i + 1) begin
      set_pc(16'hF800, 32'h0000_0200 + i * 4);
      hold(3);
    end
    hold(40);
    hold(400);

    check(capn == HDRL + CTXL + 8*LINE + FTRL, "a full ring dumps every slot");
    if (errors != 0) begin : show_dump
      reg [15:0] d_cs, d_dw;
      reg [31:0] d_eip;
      integer    d_i;
      for (d_i = 0; d_i < 8; d_i = d_i + 1) begin
        get_rec(d_i, d_cs, d_eip, d_dw);
        $display("  ring[%0d] = %04X:%08X dwell %04X", d_i, d_cs, d_eip, d_dw);
      end
    end
    expect_line(0, 16'hF800, 32'h0000_0200 + 4*4, 16'd2);
    expect_line(7, 16'hF800, 32'h0000_0200 + 11*4, 16'hFFFF);

    $display("  scenario 2: the ring wrapped and the newest transitions survived");

    do_reset();
    set_pc(16'hF800, 32'h0000_0300);
    hold(120);

    check(capn == 0, "no dump before the detector has seen ARM_RECORDS transitions");

    $display("  scenario 3: the detector does not arm on a reset PC");

    ctx_fmem_valid = 1'b1;
    do_reset();
    set_pc(16'hF800, 32'h0000_0100); hold(5);
    set_pc(16'hF800, 32'h0000_0105); hold(5);
    set_pc(16'hF800, 32'h0000_0110); hold(5);
    set_pc(16'hF800, 32'h0000_012B); hold(40);
    hold(400);

    check(capn > HDRL + CTXL + FTRL, "scenario 4 produced a dump to inspect");
    check(ctx_f_of(HDRL) === 4'h1,
          "the font flag reports what it is driven with, not a constant");
    check(ctx_addr_of(HDRL) === 32'h000A_8000,
          "and the address is still the one the port was driving");
    ctx_fmem_valid = 1'b0;

    $display("  scenario 4: the font field is a real wire and not a constant");

    do_reset();
    set_pc(16'hF800, 32'h0000_0400); hold(5);
    trig = 1'b1; @(posedge clk); trig = 1'b0;
    hold(2);
    check(capn == 0, "a trigger before the detector arms is ignored");
    set_pc(16'hF800, 32'h0000_0404); hold(5);
    set_pc(16'hF800, 32'h0000_0408); hold(5);
    set_pc(16'hF800, 32'h0000_040C); hold(5);
    trig = 1'b1; @(posedge clk); trig = 1'b0;
    hold(3);
    check(capn > 0, "an armed trigger dumps at once, not after a stall window");
    // The CPU keeps running through and after the dump, so the still-armed stall detector stays quiet.
    for (i = 0; i < 100; i = i + 1) begin
      set_pc(16'hF800, (i % 2) ? 32'h0000_0504 : 32'h0000_0500); hold(4);
    end
    check(capn == HDRL + CTXL + 4*LINE + FTRL, "the triggered dump holds the four transitions");
    begin : trig_last
      reg [15:0] t_cs, t_dw;
      reg [31:0] t_eip;
      get_rec(3, t_cs, t_eip, t_dw);
      check(t_cs === 16'hF800 && t_eip === 32'h0000_040C, "the triggered dump ends on the live PC");
      check(t_dw !== 16'hFFFF, "a triggered commit carries its real dwell, not the stall mark");
    end
    get_rec(0, rec_cs0, rec_eip0, rec_dw0);
    check(rec_eip0 === 32'h0000_0400, "the triggered dump starts at the oldest transition");

    $display("  scenario 5: the trigger freezes a moving ring");

    // Scenario 6: a wedge after a triggered dump is still dumped by the stall detector.
    capn = 0;
    set_pc(16'hF800, 32'h0000_0410); hold(5);
    set_pc(16'hF800, 32'h0000_0414); hold(5);
    set_pc(16'hF800, 32'h0000_0418); hold(40);
    hold(400);
    check(capn > HDRL + CTXL + FTRL, "a wedge after a triggered dump produced no stall dump");
    if (capn > HDRL + CTXL + FTRL) begin : stall_after_trig
      reg [15:0] s_cs, s_dw;
      reg [31:0] s_eip;
      get_rec((capn - HDRL - CTXL - FTRL) / LINE - 1, s_cs, s_eip, s_dw);
      check(s_eip === 32'h0000_0418 && s_dw === 16'hFFFF,
            "the stall dump after a triggered dump ends on the stalled PC with the stall mark");
    end
    $display("  scenario 6: a triggered dump leaves the stall detector armed");

    // Scenario 7: out_we stays asserted independent of out_ready under sink backpressure.
    do_reset();
    set_pc(16'hF800, 32'h0000_0600); hold(5);
    set_pc(16'hF800, 32'h0000_0604); hold(5);
    set_pc(16'hF800, 32'h0000_0608); hold(5);
    set_pc(16'hF800, 32'h0000_060C); hold(5);
    out_ready = 1'b0;
    trig = 1'b1; @(posedge clk); trig = 1'b0;
    @(posedge clk); #1;
    check(out_we === 1'b1, "out_we must stay asserted while out_ready is low");
    check(capn == 0, "no byte consumed while out_ready is low");
    for (i = 0; i < 400; i = i + 1) begin
      out_ready = (i % 3 == 0);
      @(posedge clk);
    end
    out_ready = 1'b1;
    hold(20);
    check(capn == HDRL + CTXL + 4*LINE + FTRL, "backpressured dump emits exact byte count");
    $display("  scenario 7: out_we independent of out_ready under backpressure");

    // Scenario 8: coincident {moved, trig} must commit both old PC's dwell and trigger-cycle new PC.
    @(negedge clk);
    reset = 1'b1; capn = 0; trig = 1'b0; ctx_addr = 32'h000A_8000;
    repeat (3) @(posedge clk);
    @(negedge clk); reset = 1'b0;
    set_pc(16'hF800, 32'h0000_0700); repeat (5) @(posedge clk);
    @(negedge clk); set_pc(16'hF800, 32'h0000_0704); repeat (5) @(posedge clk);
    @(negedge clk); set_pc(16'hF800, 32'h0000_0708); repeat (5) @(posedge clk);
    @(negedge clk); set_pc(16'hF800, 32'h0000_070C); repeat (5) @(posedge clk);
    @(negedge clk);
    set_pc(16'hF800, 32'h0000_0710);
    ctx_addr = 32'h000C_1234;
    trig = 1'b1;
    @(posedge clk);
    @(negedge clk);
    trig = 1'b0;
    set_pc(16'hF800, 32'h0000_0799);
    ctx_addr = 32'hDEAD_0000;
    // Keep moving PC after dump finishes so stall detector does not fire a second dump.
    for (i = 0; i < 200; i = i + 1) begin
      @(negedge clk);
      set_pc(16'hF800, (i % 2) ? 32'h0000_0799 : 32'h0000_079D);
      @(posedge clk);
    end
    n_rec = (capn - HDRL - CTXL - FTRL) / LINE;
    check(n_rec == 5, "coincident moved+trig dumps 5 entries (old dwell + new trigger PC)");
    check(ctx_addr_of(HDRL) === 32'h000C_1234, "coincident moved+trig latches trigger-cycle CTX");
    if (n_rec >= 5) begin
      expect_line(3, 16'hF800, 32'h0000_070C, 16'd4);
      expect_line(4, 16'hF800, 32'h0000_0710, 16'd0);
    end
    $display("  scenario 8: coincident moved+trig preserves both old PC and trigger PC");

    // Scenario 9: ARM_RECORDS=0 first-cycle (!started) trigger captures live cs:eip, not stale 0.
    @(negedge clk);
    reset0 = 1'b1; capn0 = 0; trig0 = 1'b0;
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset0 = 1'b0;
    cs0 = 16'hABCD; eip0 = 32'h1234_5678; trig0 = 1'b1;
    @(posedge clk);
    @(negedge clk);
    trig0 = 1'b0;
    for (i = 0; i < 120; i = i + 1) begin
      @(negedge clk);
      cs0 = 16'h9999; eip0 = (i % 2) ? 32'h8888_7777 : 32'h8888_777B;
      @(posedge clk);
    end
    check(capn0 == HDRL + CTXL + 1*LINE + FTRL, "ARM_RECORDS=0 first-cycle trig dumps 1 entry");
    if (capn0 >= HDRL + CTXL + 1*LINE) begin : chk0
      integer b0;
      reg [15:0] g0_cs, g0_dw;
      reg [31:0] g0_eip;
      b0 = HDRL + CTXL;
      g0_cs  = {unhex(cap0[b0]), unhex(cap0[b0+1]), unhex(cap0[b0+2]), unhex(cap0[b0+3])};
      g0_eip = {unhex(cap0[b0+5]), unhex(cap0[b0+6]), unhex(cap0[b0+7]), unhex(cap0[b0+8]),
                unhex(cap0[b0+9]), unhex(cap0[b0+10]), unhex(cap0[b0+11]), unhex(cap0[b0+12])};
      g0_dw  = {unhex(cap0[b0+14]), unhex(cap0[b0+15]), unhex(cap0[b0+16]), unhex(cap0[b0+17])};
      if (g0_cs !== 16'hABCD || g0_eip !== 32'h1234_5678 || g0_dw !== 16'h0000) begin
        errors = errors + 1;
        $display("  FAIL  scenario 9: got %04X:%08X dwell %04X, expected ABCD:12345678 dwell 0000",
                 g0_cs, g0_eip, g0_dw);
      end
    end
    $display("  scenario 9: ARM_RECORDS=0 first-cycle trig captures live cs:eip");

    if (errors != 0) begin
      $display("TB_PC9821_TRACE: FAIL (%0d error(s))", errors);
      $fatal(1, "TB_PC9821_TRACE: FAIL (%0d error(s))", errors);
    end

    $display("TB_PC9821_TRACE: PASS");
    $finish;
  end

endmodule

`default_nettype wire
