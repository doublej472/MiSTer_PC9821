`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_CPU_BUS_BRIDGE: all non-snoop paths of pc9821_cpu_bus_bridge hold their gated-clock contract at full speed (cpu_ce=1) and under throttled cpu_ce: c_valid/c_inta accepted while cpu_ce=0 latch acc_pend so p_valid/p_inta drop until the CPU consumes c_ready on the next enabled edge; !reset_n masks p_valid/p_inta even while c_valid/c_inta stay high; p_resp_valid/p_din bypass combinationally at full speed, buffer a full 4-dword burst in FIFO order while cpu_ce=0, and handle simultaneous push+pop without losing or reordering beats; p_flush_req holds c_flush_req and p_flush_busy until cpu_ce=1 while c_flush_done, c_triple_fault, and c_dbg_pulse each gate onto a single enabled cycle.

module tb_pc9821_cpu_bus_bridge;
  reg clk = 1'b0;
  always #10 clk = ~clk;

  reg        reset_n = 1'b0;
  reg        cpu_ce  = 1'b0;

  reg        c_valid = 1'b0;
  reg        c_inta  = 1'b0;
  wire       p_valid, p_inta;
  reg        p_ready = 1'b0;
  wire       c_ready;
  reg        p_resp_valid = 1'b0;
  reg [31:0] p_din = 32'd0;
  wire       c_resp_valid;
  wire [31:0] c_din;

  reg        p_flush_req = 1'b0;
  wire       c_flush_req;
  reg        c_flush_busy = 1'b0;
  wire       p_flush_busy;
  reg        c_flush_done = 1'b0;
  wire       p_flush_done;

  wire       c_snoop_valid;
  wire [31:0] c_snoop_addr;
  wire       p_snoop_busy;

  reg        c_triple_fault = 1'b0;
  wire       p_triple_fault;
  reg  [2:0] c_dbg_pulse = 3'b000;
  wire [2:0] p_dbg_pulse;

  // ==== DUT ====
  pc9821_cpu_bus_bridge dut (
      .clk(clk), .reset_n(reset_n), .cpu_ce(cpu_ce),
      .c_valid(c_valid), .c_inta(c_inta),
      .p_valid(p_valid), .p_inta(p_inta),
      .p_ready(p_ready), .c_ready(c_ready),
      .p_resp_valid(p_resp_valid), .p_din(p_din),
      .c_resp_valid(c_resp_valid), .c_din(c_din),
      .p_flush_req(p_flush_req), .c_flush_req(c_flush_req),
      .c_flush_busy(c_flush_busy), .p_flush_busy(p_flush_busy),
      .c_flush_done(c_flush_done), .p_flush_done(p_flush_done),
      .p_snoop_valid(1'b0), .p_snoop_addr(32'd0),
      .c_snoop_valid(c_snoop_valid), .c_snoop_addr(c_snoop_addr),
      .p_snoop_busy(p_snoop_busy),
      .c_triple_fault(c_triple_fault), .p_triple_fault(p_triple_fault),
      .c_dbg_pulse(c_dbg_pulse), .p_dbg_pulse(p_dbg_pulse)
  );

  // ==== CHECKS ====
  integer errors = 0;

  task automatic check(input bit cond, input string msg);
    begin
      if (!cond) begin
        $display("FAIL cpu_bus_bridge: %0s @ %0t", msg, $time);
        errors = errors + 1;
      end
    end
  endtask

  // ==== STIMULUS ====
  integer i;
  reg [31:0] got_words [0:4];

  initial begin
    // 1. Reset gating: !reset_n forces p_valid/p_inta low even when c_valid/c_inta are asserted.
    reset_n = 1'b0;
    cpu_ce  = 1'b0;
    c_valid = 1'b1;
    c_inta  = 1'b1;
    repeat (3) @(posedge clk);
    #1;
    check(p_valid === 1'b0, "reset_n=0 must force p_valid low");
    check(p_inta  === 1'b0, "reset_n=0 must force p_inta low");
    check(c_ready === 1'b0, "reset_n=0 must keep c_ready low when p_ready=0");

    @(negedge clk);
    c_valid = 1'b0;
    c_inta  = 1'b0;
    reset_n = 1'b1;
    @(posedge clk);

    // 2. Full-speed (cpu_ce=1) request & combinational response bypass.
    @(negedge clk);
    cpu_ce = 1'b1; c_valid = 1'b1; p_ready = 1'b1;
    #1;
    check(p_valid === 1'b1, "full-speed p_valid follows c_valid");
    check(c_ready === 1'b1, "full-speed c_ready follows p_ready");
    @(posedge clk); #1;
    // acc_pend must not latch when cpu_ce=1.
    @(negedge clk);
    p_ready = 1'b0;
    #1;
    check(c_ready === 1'b0, "full-speed accept does not latch acc_pend");
    check(p_valid === 1'b1, "full-speed back-to-back p_valid stays high");

    // Combinational response bypass when FIFO empty and cpu_ce=1.
    p_resp_valid = 1'b1; p_din = 32'hCAFE_BABE;
    #1;
    check(c_resp_valid === 1'b1, "full-speed bypass c_resp_valid");
    check(c_din === 32'hCAFE_BABE, "full-speed bypass c_din");
    @(posedge clk);
    @(negedge clk);
    c_valid = 1'b0; p_resp_valid = 1'b0; p_din = 32'd0;
    #1;
    check(c_resp_valid === 1'b0, "full-speed bypass leaves FIFO empty");

    // 3. Throttled (cpu_ce=0) request accept latches acc_pend, drops p_valid, holds c_ready until cpu_ce=1.
    @(negedge clk);
    cpu_ce = 1'b0; c_valid = 1'b1; p_ready = 1'b1;
    #1;
    check(p_valid === 1'b1 && c_ready === 1'b1, "throttled accept cycle p_valid/c_ready");
    @(posedge clk);
    @(negedge clk);
    p_ready = 1'b0;
    #1;
    check(p_valid === 1'b0, "acc_pend drops p_valid while cpu_ce=0");
    check(c_ready === 1'b1, "acc_pend holds c_ready high while cpu_ce=0");
    repeat (3) @(posedge clk);
    #1;
    check(p_valid === 1'b0 && c_ready === 1'b1, "acc_pend persists across multiple cpu_ce=0 cycles");
    @(negedge clk);
    cpu_ce = 1'b1;
    @(posedge clk); // CPU consumes c_ready on this edge
    @(negedge clk);
    cpu_ce = 1'b0; c_valid = 1'b0;
    #1;
    check(c_ready === 1'b0, "cpu_ce=1 clears acc_pend");

    // 4. Throttled INTA path shares acc_pend gating (z486 asserts c_inta qualified by c_valid).
    @(negedge clk);
    cpu_ce = 1'b0; c_valid = 1'b1; c_inta = 1'b1; p_ready = 1'b1;
    #1;
    check(p_valid === 1'b1 && p_inta === 1'b1 && c_ready === 1'b1, "throttled INTA accept cycle");
    @(posedge clk);
    @(negedge clk);
    p_ready = 1'b0;
    #1;
    check(p_valid === 1'b0 && p_inta === 1'b0 && c_ready === 1'b1, "throttled INTA drops p_inta and holds c_ready");
    @(negedge clk);
    cpu_ce = 1'b1;
    @(posedge clk);
    @(negedge clk);
    cpu_ce = 1'b0; c_valid = 1'b0; c_inta = 1'b0;
    #1;
    check(c_ready === 1'b0, "throttled INTA clears acc_pend on cpu_ce=1");

    // 5. 4-dword burst buffered while cpu_ce=0, then drained in exact FIFO order on throttled cpu_ce=1 edges.
    for (i = 0; i < 4; i = i + 1) begin
      @(negedge clk);
      cpu_ce = 1'b0;
      p_resp_valid = 1'b1;
      p_din = 32'h1100_0000 + 32'(i + 1);
      @(posedge clk);
    end
    @(negedge clk);
    p_resp_valid = 1'b0; p_din = 32'd0;
    for (i = 0; i < 4; i = i + 1) begin
      repeat (2) @(posedge clk);
      @(negedge clk);
      #1;
      check(c_resp_valid === 1'b1, $sformatf("burst beat %0d waiting in FIFO", i));
      got_words[i] = c_din;
      cpu_ce = 1'b1;
      @(posedge clk);
      @(negedge clk);
      cpu_ce = 1'b0;
    end
    #1;
    check(c_resp_valid === 1'b0, "FIFO empty after draining 4 burst beats");
    for (i = 0; i < 4; i = i + 1)
      check(got_words[i] === (32'h1100_0000 + 32'(i + 1)),
            $sformatf("burst beat %0d data %08x", i, got_words[i]));

    // 6. Simultaneous push + pop on non-empty FIFO when cpu_ce=1 (R4 dual-event collision).
    // Push 2 beats while cpu_ce=0.
    @(negedge clk); cpu_ce = 1'b0; p_resp_valid = 1'b1; p_din = 32'h2200_0001; @(posedge clk);
    @(negedge clk); p_din = 32'h2200_0002; @(posedge clk);
    // On next edge: pop beat 1 while pushing beat 3 simultaneously.
    @(negedge clk);
    cpu_ce = 1'b1; p_resp_valid = 1'b1; p_din = 32'h2200_0003;
    #1;
    check(c_resp_valid === 1'b1 && c_din === 32'h2200_0001, "simultaneous push+pop presents oldest beat 1");
    @(posedge clk);
    // Drain beat 2 and beat 3.
    @(negedge clk);
    cpu_ce = 1'b1; p_resp_valid = 1'b0; p_din = 32'd0;
    #1;
    check(c_resp_valid === 1'b1 && c_din === 32'h2200_0002, "post push+pop presents beat 2");
    @(posedge clk);
    @(negedge clk);
    #1;
    check(c_resp_valid === 1'b1 && c_din === 32'h2200_0003, "post push+pop presents beat 3");
    @(posedge clk);
    @(negedge clk);
    cpu_ce = 1'b0;
    #1;
    check(c_resp_valid === 1'b0, "post push+pop FIFO drains empty");

    // 7. Cache flush handshake under throttled cpu_ce.
    @(negedge clk);
    cpu_ce = 1'b0; p_flush_req = 1'b1;
    #1;
    check(c_flush_req === 1'b1, "p_flush_req passes immediately to c_flush_req");
    @(posedge clk);
    @(negedge clk);
    p_flush_req = 1'b0;
    #1;
    check(c_flush_req === 1'b1, "flush_pend holds c_flush_req across cpu_ce=0");
    check(p_flush_busy === 1'b1, "flush_pend holds p_flush_busy across cpu_ce=0");
    repeat (2) @(posedge clk);
    #1;
    check(c_flush_req === 1'b1 && p_flush_busy === 1'b1, "flush_pend persists until cpu_ce=1");
    @(negedge clk);
    cpu_ce = 1'b1; c_flush_busy = 1'b1;
    @(posedge clk);
    @(negedge clk);
    cpu_ce = 1'b0;
    #1;
    check(c_flush_req === 1'b0, "cpu_ce=1 clears flush_pend");
    check(p_flush_busy === 1'b1, "c_flush_busy keeps p_flush_busy high");
    c_flush_done = 1'b1;
    #1;
    check(p_flush_done === 1'b0, "p_flush_done masked while cpu_ce=0");
    @(posedge clk);
    @(negedge clk);
    cpu_ce = 1'b1;
    #1;
    check(p_flush_done === 1'b1, "p_flush_done passes when cpu_ce=1");
    @(posedge clk);
    @(negedge clk);
    cpu_ce = 1'b0; c_flush_busy = 1'b0; c_flush_done = 1'b0;
    #1;
    check(p_flush_busy === 1'b0 && p_flush_done === 1'b0, "flush idle after completion");

    // 8. Triple-fault and 3-bit debug pulse gating on cpu_ce.
    @(negedge clk);
    cpu_ce = 1'b0; c_triple_fault = 1'b1; c_dbg_pulse = 3'b101;
    #1;
    check(p_triple_fault === 1'b0, "p_triple_fault masked when cpu_ce=0");
    check(p_dbg_pulse === 3'b000,  "p_dbg_pulse masked when cpu_ce=0");
    @(negedge clk);
    cpu_ce = 1'b1;
    #1;
    check(p_triple_fault === 1'b1, "p_triple_fault passes when cpu_ce=1");
    check(p_dbg_pulse === 3'b101,  "p_dbg_pulse bits 2 & 0 pass when cpu_ce=1");
    @(negedge clk);
    c_dbg_pulse = 3'b010;
    #1;
    check(p_dbg_pulse === 3'b010,  "p_dbg_pulse bit 1 passes when cpu_ce=1");
    @(negedge clk);
    c_triple_fault = 1'b0; c_dbg_pulse = 3'b000; cpu_ce = 1'b0;

    // 9. Reset mid-hold clears acc_pend and buffered responses cleanly.
    @(negedge clk);
    c_valid = 1'b1; p_ready = 1'b1; p_resp_valid = 1'b1; p_din = 32'hDEAD_BEEF;
    @(posedge clk);
    @(negedge clk);
    p_ready = 1'b0; p_resp_valid = 1'b0;
    #1;
    check(c_ready === 1'b1 && c_resp_valid === 1'b1, "pre-reset acc_pend and FIFO non-empty");
    reset_n = 1'b0;
    @(posedge clk);
    @(negedge clk);
    #1;
    check(p_valid === 1'b0 && c_ready === 1'b0 && c_resp_valid === 1'b0,
          "reset_n=0 clears acc_pend and FIFO");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_CPU_BUS_BRIDGE: PASS");
      $finish;
    end else begin
      $display("TB_PC9821_CPU_BUS_BRIDGE: FAIL (%0d errors)", errors);
      $fatal(1, "TB_PC9821_CPU_BUS_BRIDGE: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #1_000_000;
    $fatal(1, "TB_PC9821_CPU_BUS_BRIDGE: TIMEOUT");
  end
endmodule
