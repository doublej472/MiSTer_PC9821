`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_ADPCMB_RD86: on the core's 86-board glue every guest read of 0x108 in ADPCM-B memory-read mode moves the memory address on whatever the phase of its one-clk strobe against the chip's clock enable, as every 0x108 read does in NP2kai (sound/adpcmg.c adpcm_readsample `pos += 8;`) and ymfm (ymfm_adpcm.cpp adpcm_b_channel::read -> read_ram): with 0x100 = 20 (memory data, read), 0x101 = 02 (8-bit units), start = stop = 0000 and limit FFFF, and each read's strobe placed off an enable, EOS (0x18C bit 2) stays clear through the 32nd read and is set by the 34th (ymfm read_ram's two-byte buffer drains the 32 bytes at the 34th read), and each read is answered at its own strobe with an idle queue (io_rd_hold low); after a 0x100 = 20 re-latch and a 0x110 = 80 flag reset, 32 reads made back to back, faster than the unit's memory cycle, leave EOS clear and two more set it, none of them held.
// ==== DUT ====

module tb_pc9821_opna_adpcmb_rd86;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  reg        extend = 1'b1;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_rd_hold, io_wr_wait;
  wire       irq, cen_out;
  wire signed [19:0] snd_l, snd_r;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [17:0] ram_addr;
  wire        ram_oe, ram_wr;
  wire  [7:0] ram_wdata;
  wire [15:0] ram_s_cur, ram_s_nxt;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(extend), .spb(1'b0),
    .ram_addr(ram_addr), .ram_oe(ram_oe), .ram_wr(ram_wr), .ram_wdata(ram_wdata),
    .ram_rdata(8'h00), .ram_rdy(1'b1), .ram_wr_room(1'b1),
    .ram_s_cur(ram_s_cur), .ram_s_nxt(ram_s_nxt),
    .ram_ready_next(1'b1), .ram_ready_start(1'b1),
    .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
    .cen_out(cen_out),
    .rhythm_we(1'b0), .rhythm_waddr(12'd0), .rhythm_wdata(16'd0)
  );

  integer errors = 0;
  task automatic fail(input [8*120-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  // ==== STIMULUS ====
  task automatic p_out(input [15:0] port, input [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_din = data; io_wr = 1;
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      while (io_wr_wait) @(negedge clk);
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic p_in_held(input [15:0] port, output [7:0] data, output reg was_held);
    begin
      @(negedge clk); io_addr = port; io_rd = 1;
      @(negedge clk); io_rd = 0;
      was_held = io_rd_hold;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic p_in(input [15:0] port, output [7:0] data);
    reg dummy_held;
    begin
      p_in_held(port, data, dummy_held);
    end
  endtask
  task automatic wait_busy;
    reg [7:0] s;
    begin
      p_in(16'h0188, s);
      while (s[7]) p_in(16'h0188, s);
    end
  endtask
  task automatic putx(input [7:0] r, input [7:0] d);
    begin
      wait_busy; p_out(16'h018C, r);
      wait_busy; p_out(16'h018E, d);
    end
  endtask
  // A 0x108 read whose strobe cycle follows an enable cycle, so it is never one itself (the
  // enable is one clk in SYS_CLOCK_HZ / 7.9872 MHz). held: the read waited past its strobe.
  task automatic rd108_off_cen(output [7:0] data, output reg held);
    begin
      @(negedge clk);
      while (cen_out !== 1'b1) @(negedge clk);
      @(negedge clk); io_addr = 16'h018E; io_rd = 1;
      @(negedge clk); io_rd = 0;
      held = io_rd_hold;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
      repeat (2) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] st, d;
  reg       held, st_held;
  integer   i, n_held;

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (400) @(negedge clk);

    putx(8'h10, 8'h00);
    putx(8'h00, 8'h01);
    putx(8'h00, 8'h20);
    putx(8'h01, 8'h02);
    putx(8'h02, 8'h00);
    putx(8'h03, 8'h00);
    putx(8'h04, 8'h00);
    putx(8'h05, 8'h00);
    putx(8'h0C, 8'hFF);
    putx(8'h0D, 8'hFF);
    putx(8'h10, 8'h80);
    wait_busy; p_out(16'h018C, 8'h08);
    #20_000;
    p_in(16'h018C, st);
    if (st[2] !== 1'b0) fail("set-up: EOS set before any 0x108 read");

    n_held = 0;
    for (i = 1; i <= 34; i = i + 1) begin
      rd108_off_cen(d, held);
      if (held) n_held = n_held + 1;
      #2_000;
      p_in(16'h018C, st);
      $display("  RD108 i=%0d d=%02x st=%02x held=%0d", i, d, st, held);
      if (i <= 32 && st[2]) fail("RD108: EOS set before the 32 bytes were read (ymfm: set at the 34th read)");
    end
    if (!st[2]) fail("RD108: EOS not set after 34 reads of a 32-byte range (every read moves the address on)");
    if (n_held != 0) fail("RD108: a lone 0x108 read with an idle queue waited past its strobe");

    // ==== back to back ====
    putx(8'h00, 8'h20);
    putx(8'h10, 8'h80);
    wait_busy; p_out(16'h018C, 8'h08);
    #20_000;
    p_in(16'h018C, st);
    if (st[2] !== 1'b0) fail("burst: EOS not cleared by the flag reset");
    n_held = 0;
    for (i = 1; i <= 34; i = i + 1) begin
      @(negedge clk); io_addr = 16'h018E; io_rd = 1;
      @(negedge clk); io_rd = 0;
      if (io_rd_hold) n_held = n_held + 1;
      while (io_rd_hold) @(negedge clk);
      repeat (2) @(negedge clk);
      if (i == 32) begin
        #50_000;
        p_in(16'h018C, st);
        $display("  BURST after 32 st=%02x", st);
        if (st[2]) fail("burst: EOS set after 32 back-to-back reads (ymfm: set at the 34th)");
      end
    end
    #50_000;
    p_in(16'h018C, st);
    $display("  BURST after 34 st=%02x held=%0d", st, n_held);
    if (!st[2]) fail("burst: EOS not set after 34 back-to-back reads (a read was lost)");
    if (n_held != 0) fail("burst: a -86 0x108 read waited past its strobe");

    // ==== V-RTL-25: -86 0x18E reads with sel_hi != 0x08 must not trigger ADPCM-B memory reads ====
    // Mirror tb_pc9821_spb_adpcmb_ram.sv:269-320 on -86: put ADPCM-B in memory-read mode, set
    // sel_hi = 0x00 and base select 0x188 = 0x08 (putting jt12_mmr.selected_register == 0x08),
    // write 0x18A = 0x0B (last_data = 0x0B), then read 0x18E 64 times across all cen phases.
    // None of those reads may launch a memory read cycle or advance ram_addr toward EOS.
    putx(8'h00, 8'h20);
    putx(8'h10, 8'h80);
    wait_busy; p_out(16'h018C, 8'h00);
    wait_busy; p_out(16'h0188, 8'h08);
    wait_busy; p_out(16'h018A, 8'h0B);
    #20_000;
    for (i = 0; i < 64; i = i + 1) begin
      p_in(16'h018E, d);
      if (d !== 8'h0B) fail("non-0x08 0x18E: did not echo last_data (0x0B)");
      repeat (i % 11) @(negedge clk);
    end
    #20_000;
    p_in(16'h018C, st);
    $display("  NON08_18E after 64 reads st=%02x", st);
    if (st[2]) fail("non-0x08 0x18E: EOS set prematurely by spurious ADPCM-B memory reads");
    // Confirm ram_addr did not advance: 32 real 0x108 reads must still leave EOS clear, 34 set it.
    wait_busy; p_out(16'h018C, 8'h08);
    #20_000;
    for (i = 1; i <= 34; i = i + 1) begin
      rd108_off_cen(d, held);
      #2_000;
      p_in(16'h018C, st);
      if (i <= 32 && st[2]) fail("non-0x08 0x18E: ram_addr advanced before the real 0x108 reads");
    end
    if (!st[2]) fail("non-0x08 0x18E: EOS not set after 34 real 0x108 reads");

    // Same check for sel_hi = 0x0F while jt12_mmr.selected_register == 0x08.
    putx(8'h00, 8'h20);
    putx(8'h10, 8'h80);
    wait_busy; p_out(16'h018C, 8'h0F);
    wait_busy; p_out(16'h0188, 8'h08);
    #20_000;
    for (i = 0; i < 64; i = i + 1) begin
      p_in(16'h018E, d);
      repeat (i % 11) @(negedge clk);
    end
    #20_000;
    p_in(16'h018C, st);
    $display("  SEL0F_18E after 64 reads st=%02x", st);
    if (st[2]) fail("sel_hi=0x0F 0x18E: EOS set prematurely by spurious ADPCM-B memory reads");
    wait_busy; p_out(16'h018C, 8'h08);
    #20_000;
    for (i = 1; i <= 34; i = i + 1) begin
      rd108_off_cen(d, held);
      #2_000;
      p_in(16'h018C, st);
      if (i <= 32 && st[2]) fail("sel_hi=0x0F 0x18E: ram_addr advanced before the real 0x108 reads");
    end
    if (!st[2]) fail("sel_hi=0x0F 0x18E: EOS not set after 34 real 0x108 reads");

    // ==== V-RTL-26: zero-delay 0x18E -> 0x18C / 0x188 status-read coherence on -86 ====
    // Back-to-back 34 reads of 0x108 (each unheld), then IMMEDIATE (zero-delay) 0x18C poll:
    // status read must hold until queued 0x108 reads fire + settle, returning EOS=1 without delay.
    putx(8'h00, 8'h20);
    putx(8'h10, 8'h80);
    wait_busy; p_out(16'h018C, 8'h08);
    #20_000;
    p_in(16'h018C, st);
    if (st[2] !== 1'b0) fail("zero-delay burst: EOS not clear before reads");
    n_held = 0;
    for (i = 1; i <= 34; i = i + 1) begin
      @(negedge clk); io_addr = 16'h018E; io_rd = 1;
      @(negedge clk); io_rd = 0;
      if (io_rd_hold) n_held = n_held + 1;
      while (io_rd_hold) @(negedge clk);
      repeat (2) @(negedge clk);
    end
    // Zero delay: immediately read 0x18C.
    @(negedge clk); io_addr = 16'h018C; io_rd = 1;
    @(negedge clk); io_rd = 0;
    held = io_rd_hold;
    while (io_rd_hold) @(negedge clk);
    #1 st = io_dout;
    $display("  ZERO_DELAY_BURST st=%02x st_held=%0d rd18e_held=%0d",
             st, held, n_held);
    if (!held) fail("zero-delay burst: 0x18C did not hold for queued 0x108 reads");
    if (!st[2]) fail("zero-delay burst: immediate 0x18C poll returned stale EOS=0 after 34 reads");
    if (n_held != 0) fail("zero-delay burst: -86 0x18E read was held");
    repeat (2) @(negedge clk);

    // Zero-delay per-read loop: each off-cen 0x18E read immediately followed by 0x18C (no #2_000).
    putx(8'h00, 8'h20);
    putx(8'h10, 8'h80);
    wait_busy; p_out(16'h018C, 8'h08);
    #20_000;
    n_held = 0;
    for (i = 1; i <= 34; i = i + 1) begin
      rd108_off_cen(d, held);
      if (held) n_held = n_held + 1;
      // Zero delay between 0x18E and 0x18C:
      p_in_held(16'h018C, st, st_held);
      if (!st_held) fail("zero-delay loop: 0x18C did not hold for pending 0x108 read");
      if (i <= 32 && st[2]) fail("zero-delay loop: EOS set before 32 reads");
    end
    $display("  ZERO_DELAY_LOOP after 34 st=%02x rd18e_held=%0d", st, n_held);
    if (!st[2]) fail("zero-delay loop: EOS not set after 34 immediate 0x18E->0x18C pairs");
    if (n_held != 0) fail("zero-delay loop: -86 0x18E read was held");

    // Zero-delay 0x18E -> 0x188: 0x188 status read must also wait for pending 0x108 read + settle.
    rd108_off_cen(d, held);
    if (held) fail("zero-delay 0x188: -86 0x18E read was held");
    p_in_held(16'h0188, st, st_held);
    if (!st_held) fail("zero-delay 0x188: 0x188 did not hold for pending 0x108 read");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_ADPCMB_RD86: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_ADPCMB_RD86: FAIL (%0d errors)", errors);
  end

  initial begin
    #50_000_000;
    $fatal(1, "TB_PC9821_OPNA_ADPCMB_RD86: TIMEOUT");
  end

endmodule
