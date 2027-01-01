`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// The five-state INTA bridge driven through the 8259A's 8086-mode acknowledge - the first INTA pulses pic_interrupt_done for exactly one clk together with one dummy ready and din=0, the vector the PIC resolved at that acknowledge is latched by the bridge, and the second INTA answers with that latched vector, three clocks after it arms, with no second acknowledge - and the corners that hide a protocol bug pinned: a strobe held high answers the first INTA once, an INTA with no pending request acknowledges the PIC and passes its spurious vector through unchanged, back-to-back interrupts re-arm because inta_responded clears between them, a pic_interrupt_vector that changes between the two INTAs (the PIC re-resolves after its hold, as when the request is withdrawn or another arrives while a throttled CPU is between its INTAs) does not change the vector handed over (FAIL-FIRST: the bridge acknowledged on the second INTA and read the input at its transfer), and reset_n in each of the five states returns to idle without a stray acknowledge.
//
// 8259A data sheet, interrupt sequence in 8086 mode: the first INTA sets the highest-priority ISR bit and resets its IRR bit without driving the bus, the second releases the vector. MAME pic8259.cpp:98-115 (acknowledge, x86 mode: `m_irr &= ~mask;`, `m_isr |= mask;`, `return m_current_level + m_base;`) and NP2kai io/pic.c:199-208 (pic_irq: `p->pi[0].isr |= bit;`, `p->pi[0].irr &= ~bit;`) set ISR, clear IRR and return the vector in one acknowledge.

`default_nettype none

module tb_pc9821_inta_bridge;

  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n = 0;

  reg        pic_do  = 0;
  reg  [7:0] pic_vec = 0;
  reg        cpu_inta = 0;
  wire       pic_done;
  wire       cpu_intr;
  wire [31:0] cpu_din;
  wire       cpu_ready;

  integer errors = 0;
  integer cases  = 0;

  reg        rdy, ack;
  reg [31:0] din;
  reg        intr;

  // ==== DUT ====
  pc9821_inta_bridge dut (
      .clk(clk),
      .reset_n(rst_n),
      .pic_interrupt_do(pic_do),
      .pic_interrupt_vector(pic_vec),
      .pic_interrupt_done(pic_done),
      .cpu_intr(cpu_intr),
      .cpu_inta(cpu_inta),
      .cpu_inta_din(cpu_din),
      .cpu_inta_ready(cpu_ready)
  );

  // ==== STIMULUS ====

  task automatic check(input integer id, input [8*40-1:0] what,
                       input [31:0] got, input [31:0] want);
    begin
      cases = cases + 1;
      if (got !== want) begin
        $display("MISMATCH c%0d_%0s: got 0x%08x want 0x%08x", id, what, got, want);
        errors = errors + 1;
      end
      else $display("ok       c%0d_%0s = 0x%08x", id, what, got);
    end
  endtask

  task automatic step(input bit inta);
    begin
      @(negedge clk);
      cpu_inta = inta;
      @(posedge clk);
      #1;
      rdy  = cpu_ready;
      ack  = pic_done;
      din  = cpu_din;
      intr = cpu_intr;
    end
  endtask

  task automatic reset_dut;
    begin
      rst_n = 0; cpu_inta = 0; pic_do = 0; pic_vec = 0;
      repeat (3) @(negedge clk);
      rst_n = 1;
      repeat (2) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====

  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1;

    reset_dut();
    pic_do = 1'b1; pic_vec = 8'h41;
    step(1'b1);
    check(0, "intake1_ready",        {31'b0, rdy},  32'h1);
    check(0, "intake1_dummy_din",    din,           32'h0000_0000);
    check(0, "intake1_ack_pulse",    {31'b0, ack},  32'h1);
    check(0, "intake1_intr_level",   {31'b0, intr}, 32'h1);
    step(1'b0);
    check(0, "release_between_ready", {31'b0, rdy}, 32'h0);
    check(0, "release_between_ack",   {31'b0, ack}, 32'h0);
    step(1'b1);
    check(0, "intake2_no_ack",       {31'b0, ack},  32'h0);
    check(0, "intake2_not_ready",    {31'b0, rdy},  32'h0);
    pic_do = 1'b0;
    step(1'b0);
    check(0, "no_ack_after_intake2", {31'b0, ack},  32'h0);
    check(0, "intr_drops_after_ack", {31'b0, intr}, 32'h0);
    step(1'b0);
    check(0, "xfer_ready",           {31'b0, rdy},  32'h1);
    check(0, "xfer_vector",          din,           32'h0000_0041);
    step(1'b0);
    check(0, "xfer_is_one_cycle",    {31'b0, rdy},  32'h0);

    reset_dut();
    pic_do = 1'b1; pic_vec = 8'h10;
    step(1'b1);
    check(1, "first_intake_ready",   {31'b0, rdy},  32'h1);
    check(1, "first_intake_ack",     {31'b0, ack},  32'h1);
    step(1'b1);
    check(1, "hold_cycle2_quiet",    {31'b0, rdy},  32'h0);
    step(1'b1);
    check(1, "hold_cycle3_quiet",    {31'b0, rdy},  32'h0);
    check(1, "hold_cycle3_no_ack",   {31'b0, ack},  32'h0);
    step(1'b1);
    check(1, "hold_cycle4_quiet",    {31'b0, rdy},  32'h0);
    step(1'b0);
    check(1, "release_after_hold",   {31'b0, rdy},  32'h0);

    reset_dut();
    pic_do = 1'b1; pic_vec = 8'h42;
    step(1'b1);
    check(2, "ack_pulse",            {31'b0, ack},  32'h1);
    step(1'b0);
    check(2, "ack_one_cycle",        {31'b0, ack},  32'h0);
    step(1'b1);
    check(2, "intake2_no_ack",       {31'b0, ack},  32'h0);
    step(1'b1);
    step(1'b1);
    check(2, "xfer_vector",          din,           32'h0000_0042);
    check(2, "xfer_ready",           {31'b0, rdy},  32'h1);
    step(1'b1);
    check(2, "held_strobe_no_second_intake", {31'b0, rdy}, 32'h0);

    reset_dut();
    pic_do = 1'b0; pic_vec = 8'h0F;
    step(1'b1);
    check(3, "no_request_intr_low",  {31'b0, intr}, 32'h0);
    check(3, "no_request_ready",     {31'b0, rdy},  32'h1);
    check(3, "no_request_dummy_din", din,           32'h0000_0000);
    check(3, "no_request_ack",       {31'b0, ack},  32'h1);
    step(1'b0);
    step(1'b1);
    check(3, "no_request_intake2_no_ack", {31'b0, ack}, 32'h0);
    step(1'b0);
    step(1'b0);
    check(3, "spurious_vector_passthrough", din,    32'h0000_000F);
    step(1'b0);

    reset_dut();
    pic_do = 1'b1; pic_vec = 8'h1A;
    step(1'b1);
    check(4, "first_intake_ready",   {31'b0, rdy},  32'h1);
    check(4, "first_ack",            {31'b0, ack},  32'h1);
    step(1'b0);
    step(1'b1);
    step(1'b0);
    step(1'b0);
    check(4, "first_vector",         din,           32'h0000_001A);
    step(1'b0);
    pic_vec = 8'h2B;
    step(1'b1);
    check(4, "second_intake_ready",  {31'b0, rdy},  32'h1);
    check(4, "second_ack",           {31'b0, ack},  32'h1);
    step(1'b0);
    step(1'b1);
    check(4, "second_intake2_no_ack", {31'b0, ack}, 32'h0);
    step(1'b0);
    step(1'b0);
    check(4, "second_vector",        din,           32'h0000_002B);
    step(1'b0);

    reset_dut();
    pic_do = 1'b1; pic_vec = 8'h9C;
    step(1'b1);
    check(5, "ack_edge_pulse",       {31'b0, ack},  32'h1);
    step(1'b0);
    step(1'b1);
    step(1'b0);
    step(1'b0);
    check(5, "acked_vector",         din,           32'h0000_009C);
    step(1'b0);
    reset_dut();
    pic_do = 1'b1; pic_vec = 8'h20;
    step(1'b1);
    check(5, "between_ack",          {31'b0, ack},  32'h1);
    step(1'b0);
    step(1'b0);
    pic_vec = 8'h0F;
    pic_do  = 1'b0;
    repeat (6) step(1'b0);
    step(1'b1);
    check(5, "between_intake2_no_ack", {31'b0, ack}, 32'h0);
    step(1'b0);
    step(1'b0);
    check(5, "between_xfer_ready",   {31'b0, rdy},  32'h1);
    check(5, "between_vector_is_first_intas", din,  32'h0000_0020);
    step(1'b0);

    reset_dut();
    reset_in_state(6, 8'h11);
    reset_dut();
    step(1'b1);
    check(7, "in_intake1_ready",     {31'b0, rdy},  32'h1);
    check(7, "in_intake1_ack",       {31'b0, ack},  32'h1);
    reset_in_state(7, 8'h22);
    reset_dut();
    step(1'b1); step(1'b0);
    reset_in_state(8, 8'h33);
    reset_dut();
    step(1'b1); step(1'b0); step(1'b1);
    check(9, "in_ack_no_ack",        {31'b0, ack},  32'h0);
    reset_in_state(9, 8'h44);
    reset_dut();
    step(1'b1); step(1'b0); step(1'b1); step(1'b0);
    reset_in_state(10, 8'h55);

    // Case 11 (fail-first): INTA2 accepted, cpu_inta drops for 1 cycle in S_ACK then rises in
    // S_XFER and stays held across the INTA2 ready cycle. Must produce exactly one cpu_inta_ready
    // for INTA2, must NOT re-arm INTA1 while held, and must accept a fresh INTA1 once cpu_inta
    // drops for 1 cycle after ready.
    reset_dut();
    pic_do = 1'b1; pic_vec = 8'h33;
    step(1'b1);
    check(11, "intake1_ready",         {31'b0, rdy}, 32'h1);
    check(11, "intake1_ack",           {31'b0, ack}, 32'h1);
    step(1'b0); // S_INTA1 -> S_INTA2
    step(1'b1); // S_INTA2 -> S_ACK
    check(11, "intake2_no_ack",        {31'b0, ack}, 32'h0);
    check(11, "intake2_not_ready",     {31'b0, rdy}, 32'h0);
    step(1'b0); // S_ACK -> S_XFER (cpu_inta low 1 cycle!)
    check(11, "ack_state_not_ready",   {31'b0, rdy}, 32'h0);
    step(1'b1); // S_XFER -> S_IDLE (cpu_inta high; emits INTA2 ready + vector)
    check(11, "xfer_ready",            {31'b0, rdy}, 32'h1);
    check(11, "xfer_vector",           din,          32'h0000_0033);
    check(11, "xfer_no_ack",           {31'b0, ack}, 32'h0);
    step(1'b1); // S_IDLE with cpu_inta held: must NOT accept INTA1 or emit consecutive ready!
    check(11, "held_after_xfer_no_rdy", {31'b0, rdy}, 32'h0);
    check(11, "held_after_xfer_no_ack", {31'b0, ack}, 32'h0);
    step(1'b1); // still held: still must NOT accept INTA1 until cpu_inta drops after ready
    check(11, "still_held_no_rdy",      {31'b0, rdy}, 32'h0);
    check(11, "still_held_no_ack",      {31'b0, ack}, 32'h0);
    step(1'b0); // drop cpu_inta after ready -> clears taken flag
    check(11, "drop_after_rdy_quiet",   {31'b0, rdy}, 32'h0);
    pic_vec = 8'h44;
    step(1'b1); // fresh INTA1 accepted cleanly
    check(11, "fresh_intake1_ready",    {31'b0, rdy}, 32'h1);
    check(11, "fresh_intake1_ack",      {31'b0, ack}, 32'h1);
    step(1'b0);
    step(1'b1);
    step(1'b0);
    step(1'b0);
    check(11, "fresh_intake2_vector",   din,          32'h0000_0044);
    step(1'b0);

    // ==== VERDICT ====
    $display("NOTE inta_bridge: %0d cases, %0d mismatched", cases, errors);
    if (errors == 0) begin
      $display("TB_PC9821_INTA_BRIDGE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_INTA_BRIDGE: FAIL (%0d of %0d cases)", errors, cases);
  end

  task automatic reset_in_state(input integer id, input [7:0] vec);
    begin
      @(negedge clk); rst_n = 0; cpu_inta = 0;
      @(posedge clk); #1;
      check(id, "reset_ready_idle", {31'b0, cpu_ready}, 32'h0);
      check(id, "reset_ack_idle",   {31'b0, pic_done},  32'h0);
      @(posedge clk); #1;
      check(id, "reset_ready_stays_idle", {31'b0, cpu_ready}, 32'h0);
      check(id, "reset_ack_stays_idle",   {31'b0, pic_done},  32'h0);
      @(negedge clk); rst_n = 1;
      repeat (2) @(negedge clk);
      pic_do = 1'b1; pic_vec = vec;
      step(1'b1);
      check(id, "fresh_intake_ready", {31'b0, rdy}, 32'h1);
      check(id, "fresh_ack",          {31'b0, ack}, 32'h1);
      step(1'b0);
      step(1'b1);
      check(id, "fresh_intake2_no_ack", {31'b0, ack}, 32'h0);
      step(1'b0);
      step(1'b0);
      check(id, "fresh_vector",       din,          {24'h0, vec});
      step(1'b0);
      pic_do = 1'b0;
    end
  endtask

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_INTA_BRIDGE: TIMEOUT");
  end

endmodule

`default_nettype wire
