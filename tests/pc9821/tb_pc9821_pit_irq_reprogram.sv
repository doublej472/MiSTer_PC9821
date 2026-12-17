`timescale 1ns / 1ps

// ==== WHAT THIS PROVES ====
// An UNMASKED IRQ0 request that the PIT withdraws before it is acknowledged is not delivered: reprogramming channel 0 to mode 0 (OUT falls) clears master IRR bit 0 whether IRQ0 is masked or not, so a timer handler that re-arms mode 3 and then mode 0 inside its own tick (Might and Magic III's NEC26K/Roland driver over the BIOS INT 1Ch interval timer) does not loop on a phantom IRQ0. Expected from NP2kai's channel-0 write clearing master IRR0 (io/pit.c:378 after a complete count, :470-471 on a mode-set control word) and from the real Xe10's IRR following the OUT pin (docs/probes/IRQWD.TXT; the 8259's IRR sits upstream of the IMR, so the mask does not change it). FAIL-FIRST: the masked-only withdraw left the request latched and delivered it 1 clk after the EOI. The positive control delivers exactly one IRQ0 (vector 0x08) at the new count's terminal count. And with channel 0 in mode 3, IRQ0 UNMASKED and no INTA, the master IRR bit 0 follows OUT0 as the Xe10's XE10T /AUDIT measured (docs/probes/XE10T-XE10-AUDIT.TXT:146-153; the core's run docs/probes/core/XE10T-CORE-rc6-s3-AUDIT.TXT:146-153 matches): IRQ0WD_U one rise and one fall per period over 30 periods (rises=30 falls=30) and high half the time (ones=49125 of 98048), and IRQ0SLOW, a handler that EOIs with 0x60 on entry and keeps IF = 0 for dly, delivers n in 150 periods of 150 at dly 0 and 0.6P, 113 at 1.2P and 76 at 1.6P and 1.8P (periods/2: the request is lost at OUT0's fall); with WD_UNMASKED bit 0 clear (an edge latch) IRQ0WD_U shows no falls and IRQ0SLOW delivers 124, 94 and 83.
// NP2kai also clears IRR0 on a counter latch command; the Xe10 does not (docs/probes/IRQWD.TXT), so no latch is issued here.

`default_nettype none

module tb_pc9821_pit_irq_reprogram;

  reg clk = 0;
  always #10 clk = ~clk;
  reg reset_n = 0;

  reg  io_wr = 0, io_rd = 0;
  reg  [15:0] io_addr = 0;
  reg  [7:0] io_din = 0;
  wire [7:0] io_dout;
  reg  master_cs = 0, slave_cs = 0, pit_cs = 0;
  reg  keyboard_irq = 0, vsync_irq = 0;
  reg  [3:0] master_aux_irq = 0;
  reg  [7:0] slave_irq = 0;
  wire cpu_intr;
  reg  cpu_inta = 0;
  wire [31:0] cpu_inta_din;
  wire cpu_inta_ready;
  wire pit_out0, pit_out1, pit_out2;
  wire [7:0] dbg_imr, dbg_irr, dbg_isr;
  wire [7:0] dbg_s_imr, dbg_s_isr;

  // ==== DUT ====
  wire cpu_reset_n = 1'b1;
  pc9821_interrupts #(.SYS_CLOCK_HZ(50_000_000)) dut (.*);

  integer errors = 0;
  integer cyc = 0;
  always @(posedge clk) cyc = cyc + 1;

  task automatic fail(input [8*140-1:0] message);
    begin
      $display("FAIL: %0s @ %0t", message, $time);
      errors = errors + 1;
    end
  endtask

  task automatic set_selects(input [15:0] portnum);
    begin
      master_cs = (portnum == 16'h0000) || (portnum == 16'h0002);
      slave_cs  = (portnum == 16'h0008) || (portnum == 16'h000A);
      pit_cs    = ((portnum[15:3] == 13'h000E) || (portnum[15:3] == 13'h07FB)) &&
                  portnum[0];
    end
  endtask

  task automatic write_port(input [15:0] portnum, input [7:0] data);
    begin
      @(negedge clk);
      io_addr = portnum; set_selects(portnum); io_din = data; io_wr = 1;
      @(negedge clk);
      io_wr = 0;
    end
  endtask

  task automatic read_port(input [15:0] portnum, output [7:0] data);
    begin
      @(negedge clk);
      io_addr = portnum; set_selects(portnum); io_rd = 1;
      #1 data = io_dout;
      @(negedge clk); io_rd = 0;
    end
  endtask

  task automatic init_master(input [7:0] mask);
    begin
      write_port(16'h0000, 8'h11); write_port(16'h0002, 8'h08);
      write_port(16'h0002, 8'h80); write_port(16'h0002, 8'h1D);
      write_port(16'h0002, mask);
    end
  endtask

  task automatic reset_all;
    begin
      reset_n = 0; io_wr = 0; io_rd = 0; cpu_inta = 0;
      repeat (4) @(negedge clk);
      reset_n = 1;
      repeat (2) @(negedge clk);
    end
  endtask

  task automatic one_inta;
    integer inta_guard;
    begin
      @(negedge clk); cpu_inta = 1;
      inta_guard = 0;
      while (!cpu_inta_ready) begin
        @(negedge clk);
        inta_guard = inta_guard + 1;
        if (inta_guard > 1000) $fatal(1, "TB_PC9821_PIT_IRQ_REPROGRAM: FAIL (INTA never answered cpu_inta_ready)");
      end
      @(negedge clk); cpu_inta = 0;
      repeat (2) @(negedge clk);
    end
  endtask

  task automatic service_irq(output [7:0] vec, output bit ok);
    integer guard;
    begin
      guard = 0;
      while (!cpu_intr && guard < 20000) begin @(posedge clk); guard = guard + 1; end
      ok = (guard < 20000);
      vec = 8'h00;
      if (ok) begin
        one_inta(); one_inta();
        vec = cpu_inta_din[7:0];
        write_port(16'h0000, 8'h20);
        repeat (4) @(posedge clk);
      end
    end
  endtask

  bit iok;
  reg [7:0] rv;

  // ==== CHECKS ====
  initial begin
    repeat (4) @(posedge clk);
    @(negedge clk);
    reset_n = 1;

    reset_all();
    init_master(8'hFF);
    write_port(16'h0077, 8'h20);
    write_port(16'h0071, 8'h80);
    repeat (20) @(posedge clk);
    if (dbg_irr[0] !== 1'b0) fail("IRR0 set by a mode-0 load (OUT is low)");

    write_port(16'h0077, 8'h36);
    write_port(16'h0071, 8'h00);
    write_port(16'h0071, 8'h60);
    repeat (4) @(posedge clk);
    if (dbg_irr[0] !== 1'b1) fail("the mode-3 control word's rising OUT did not request IRQ0");
    write_port(16'h0002, 8'hFE);

    write_port(16'h0077, 8'h20);
    write_port(16'h0071, 8'h01);
    repeat (4) @(posedge clk);
    if (dbg_irr[0] !== 1'b0)
      fail("unmasked IRR0 survived the channel-0 reprogram (NP2kai pit.c:470-471 clears it)");
    else $display("ok       irr0_withdrawn_unmasked");
    if (cpu_intr !== 1'b0)
      fail("INTR still asserted for the withdrawn IRQ0");
    else $display("ok       intr_dropped");

    begin
      integer i, early;
      early = 0;
      for (i = 0; i < 3000; i = i + 1) begin
        @(posedge clk);
        if (cpu_intr) early = early + 1;
      end
      if (early != 0) fail("IRQ0 delivered before the mode-0 terminal count (phantom tick)");
      else $display("ok       no_phantom_tick");
    end

    service_irq(rv, iok);
    if (!iok) fail("the mode-0 terminal count did not deliver IRQ0");
    else if (rv !== 8'h08) fail("IRQ0 vector not 0x08");
    else $display("ok       terminal_count_delivers vec=%02x", rv);
    begin
      integer i, again;
      again = 0;
      for (i = 0; i < 8000; i = i + 1) begin
        @(posedge clk);
        if (cpu_intr) again = again + 1;
      end
      if (again != 0) fail("mode 0 delivered a second IRQ0 without a reload");
      else $display("ok       one_shot");
    end

    // ==== unmasked mode 3 with IF = 0 (docs/probes/XE10T-XE10-AUDIT.TXT:146-153) ====
    // IRQ0WD_U: IRQ0 unmasked, no INTA, the IRR sampled over 30 periods: `rises=30 falls=30`,
    // ones = 49125 of 98048 samples. IRQ0SLOW: a handler that EOIs (0x60) on entry and keeps IF = 0
    // for dly, deliveries n in 150 periods: dly 0 `n=151`, 0.6P `n=151`, 1.2P `n=113`,
    // 1.6P and 1.8P `n=76` (periods/2: the request is lost at OUT0's fall).
    reset_all();
    init_master(8'hFF);
    write_port(16'h0077, 8'h36);
    write_port(16'h0071, 8'h40);
    write_port(16'h0071, 8'h00);
    begin : wd_unmasked
      integer t0, t1, k, per, samples, ones, rises, falls, n, dly_i, t_end;
      reg prev;
      integer dly_num [0:4];
      integer n_lo [0:4];
      integer n_hi [0:4];
      @(posedge pit_out0); @(posedge clk);
      @(posedge pit_out0); t0 = cyc;
      for (k = 0; k < 8; k = k + 1) @(posedge pit_out0);
      t1 = cyc;
      per = (t1 - t0) / 8;
      $display("NOTE     OUT0 period %0d clk", per);
      write_port(16'h0002, 8'hFE);
      samples = 0; ones = 0; rises = 0; falls = 0;
      prev = dbg_irr[0];
      t_end = cyc + 30 * per;
      while (cyc < t_end) begin
        @(posedge clk); #1;
        samples = samples + 1;
        if (dbg_irr[0]) ones = ones + 1;
        if (dbg_irr[0] && !prev) rises = rises + 1;
        if (!dbg_irr[0] && prev) falls = falls + 1;
        prev = dbg_irr[0];
      end
      if (rises < 29 || rises > 31 || falls < 29 || falls > 31)
        fail("IRQ0WD_U: unmasked IRR0 does not follow OUT0 (Xe10 rises=30 falls=30 over 30 periods)");
      else $display("ok       IRQ0WD_U rises=%0d falls=%0d", rises, falls);
      if (ones * 100 < samples * 45 || ones * 100 > samples * 55)
        fail("IRQ0WD_U: unmasked IRR0 high for other than half the time (Xe10 ones=49125 of 98048)");
      else $display("ok       IRQ0WD_U ones=%0d of %0d", ones, samples);

      dly_num[0] = 0;  n_lo[0] = 149; n_hi[0] = 151;
      dly_num[1] = 6;  n_lo[1] = 149; n_hi[1] = 151;
      dly_num[2] = 12; n_lo[2] = 112; n_hi[2] = 114;
      dly_num[3] = 16; n_lo[3] = 74;  n_hi[3] = 76;
      dly_num[4] = 18; n_lo[4] = 74;  n_hi[4] = 76;
      for (dly_i = 0; dly_i < 5; dly_i = dly_i + 1) begin
        n = 0;
        t_end = cyc + 150 * per;
        while (cyc < t_end) begin
          @(posedge clk);
          if (cpu_intr) begin
            one_inta(); one_inta();
            if (cpu_inta_din[7:0] !== 8'h08) fail("IRQ0SLOW: a vector other than 0x08");
            write_port(16'h0000, 8'h60);
            n = n + 1;
            repeat (dly_num[dly_i] * per / 10) @(posedge clk);
          end
        end
        if (n < n_lo[dly_i] || n > n_hi[dly_i]) begin
          $display("FAIL: IRQ0SLOW dly=%0d/10 P delivered n=%0d in 150 periods, the Xe10 %0d..%0d", dly_num[dly_i], n, n_lo[dly_i], n_hi[dly_i]);
          errors = errors + 1;
        end
        else $display("ok       IRQ0SLOW dly=%0d/10 P n=%0d", dly_num[dly_i], n);
        write_port(16'h0002, 8'hFF);
        repeat (2 * per) @(posedge clk);
        write_port(16'h0002, 8'hFE);
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_PIT_IRQ_REPROGRAM: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_PIT_IRQ_REPROGRAM: FAIL (%0d errors)", errors);
  end

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_PIT_IRQ_REPROGRAM: FAIL (watchdog)");
  end

endmodule

`default_nettype wire
