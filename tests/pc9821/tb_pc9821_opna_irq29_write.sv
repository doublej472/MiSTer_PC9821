`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_IRQ29_WRITE: on the core's 86-board glue register 0x29's IRQ enables act at the guest's write, not when the write queue drains, behind a queue of 126 FM words (63 select/data pairs written without a BUSY poll, about 1.7 ms of drain): with timer A's flag up and the timer stopped, 0x29 <- 01 raises IRQ12 within one I/O access (1 us) of the write and 0x29 <- 00 lowers it within one access (ymfm ymfm_opn.cpp ym2608::write_data applies 0x29 and checks the interrupt at the write; the Xe10's SG and T00 rows, docs/probes/XAUTO2-XE10-OPNIRQ1.TXT, read the line up after 0x29 <- 01 and down with 0x29 = 00 within their 1 ms step); a 0x29 write with 0xA460 bit 0 closed does not reach the line (CB: `closed29 DROPPED`); and an EOS enable written after a queued 0x110 = 80 never raises the line on the EOS the reset clears (the chip resets the flag at its own, earlier write: docs/probes/XE10T-XE10-OPNA2.TXT `FR_ADB i=0 sb=0C ... stl=08`, EOS set before the 0x110 <- 80 and clear after; the OPNAX /G row 04 `irr_rst=00` agrees but does not decide it, its handler having reset EOS before the row's closing write), through the drain and after it.
//
// WHERE THE EXPECTED VALUES COME FROM. The chip gates its IRQ line at the 0x29 write: ymfm
// (ymfm_opn.cpp ym2608::write_data `m_irq_enable = data;` `m_fm.set_irq_mask(...)`, and
// ymfm_fm.h set_irq_mask calls `ymfm_sync_check_interrupts()`). The Xe10's XE10Q /OPNIRQ rows
// (tools/hwprobe/xe10t/sec_opnirq.inc; the step list writes 0x29, waits 1 ms (OQ_D), then samples
// `<ext>.<29>.<27>.<110>:<0x188>.<0x18C>.<slave IRR>.<slave ISR>`):
//   SG `1.00.04.1C:81.81.00.00,1.01.04.1C:01.01.10.00` (flag up, 0x29 = 00: line low; 0x29 <- 01:
//      line up), T00 `1.00.15.1C:01.01.00.00` (flag up, 0x29 = 00: line low), CB
//      `0.1F.15.1C:01.FF.00.00` (0x29 <- 1F written closed: line low).
// The ADPCM-B row: XE10T /OPNA2 FR_ADB i=0 (docs/probes/XE10T-XE10-OPNA2.TXT:617) reads EOS set
// before its 0x110 <- 80 and clear after. OPNAX /G row 04 (tools/hwprobe/opnax/opnax.s gate_row,
// 0x29 = 04) reads IRR 00 after its closing 0x110 <- 80, but its isr12 had already written
// 0x110 <- 80 during the transfer (`st_end=09`, EOS clear), so the row does not separate a reset
// at the write from one at the drain.
//
// ==== DUT ====

// pc9821_opna (the board glue and the vendored YM2608), as tb_pc9821_opna_opnirq instantiates it.
module tb_pc9821_opna_irq29_write;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;
  localparam real    T_ACCESS     = 1000.0;     // one Xe10 I/O access, about 0.95 us

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  reg        extend = 1'b1;
  wire [7:0] io_dout;
  wire       io_rd_wait, io_rd_hold, io_wr_wait;
  wire       irq;
  wire signed [19:0] snd_l, snd_r;

  pc9821_opna #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) dut (
    .clk(clk), .reset(reset),
    .reg_sel(io_addr[2:1]), .io_wr(io_wr), .io_rd(io_rd),
    .io_din(io_din), .io_dout(io_dout), .io_rd_wait(io_rd_wait),
    .io_rd_hold(io_rd_hold), .io_wr_wait(io_wr_wait),
    .extend(extend), .joystick(6'b111111),
    .snd_l(snd_l), .snd_r(snd_r),
    .irq(irq),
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
  task automatic p_in(input [15:0] port, output [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_rd = 1;
      @(negedge clk); io_rd = 0;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
      repeat (2) @(negedge clk);
    end
  endtask
  task automatic owait;
    reg [7:0] s;
    begin
      p_in(16'h0188, s);
      while (s[7]) p_in(16'h0188, s);
    end
  endtask
  task automatic putb(input [7:0] r, input [7:0] d);
    begin
      owait; p_out(16'h0188, r);
      owait; p_out(16'h018A, d);
    end
  endtask
  task automatic putx(input [7:0] r, input [7:0] d);
    begin
      owait; p_out(16'h018C, r);
      owait; p_out(16'h018E, d);
    end
  endtask
  // 63 FM select/data pairs (operator 0x30 of channel 1, DT/MUL) with no BUSY poll: 126 words.
  task automatic load_queue;
    integer n;
    begin
      for (n = 0; n < 63; n = n + 1) begin
        p_out(16'h0188, 8'h30);
        p_out(16'h018A, n[7:0]);
      end
    end
  endtask
  // The 0x29 select and data with no BUSY poll; t_wr = the data strobe's time.
  real t_wr;
  task automatic put29_now(input [7:0] d);
    begin
      p_out(16'h0188, 8'h29);
      @(negedge clk); io_addr = 16'h018A; io_din = d; io_wr = 1;
      t_wr = $realtime;
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      while (io_wr_wait) @(negedge clk);
    end
  endtask
  // The time from t_wr to the line reaching `level` (bounded by `limit` ns).
  real t_hit;
  task automatic time_line(input level, input real limit);
    begin
      t_hit = -1.0;
      while ((irq !== level) && ($realtime - t_wr < limit)) @(negedge clk);
      if (irq === level) t_hit = $realtime - t_wr;
    end
  endtask
  task automatic drain;
    begin
      #3_000_000;
    end
  endtask

  // ==== CHECKS ====
  reg [7:0] s;
  integer   i, polls, rises;

  initial begin
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (400) @(negedge clk);

    // ==== timer A's flag up, the timer stopped, 0x29 = 00 (SG's set-up) ====
    putb(8'h29, 8'h00);
    putx(8'h10, 8'h80);
    putx(8'h10, 8'h1C);
    putb(8'h24, 8'hFF);
    putb(8'h25, 8'h03);
    putb(8'h27, 8'h05);
    #100_000;
    putb(8'h27, 8'h04);
    drain;
    p_in(16'h0188, s);
    if (!s[0]) fail("set-up: timer A's flag not up (machine SG 0x188=81)");
    if (irq !== 1'b0) fail("set-up: IRQ12 up with 0x29 = 00 (machine SG IRR 00)");

    // ==== SG behind the queue: 0x29 <- 01 raises the line at the write ====
    load_queue;
    put29_now(8'h01);
    time_line(1'b1, 3_000_000.0);
    $display("  SG: 0x29 <- 01 behind 126 queued words, line up after %.0f ns", t_hit);
    if (t_hit < 0.0 || t_hit > 1_000_000.0)
      fail("SG: IRQ12 not up within the machine's 1 ms step after 0x29 <- 01 (SG IRR 10)");
    if (t_hit < 0.0 || t_hit > T_ACCESS)
      fail("SG: IRQ12 not up within one access of 0x29 <- 01 (the chip gates the line at the write)");
    drain;

    // ==== T00 behind the queue: 0x29 <- 00 lowers the line at the write ====
    if (irq !== 1'b1) fail("T00: IRQ12 not up with 0x29 = 01 and the flag up");
    load_queue;
    put29_now(8'h00);
    time_line(1'b0, 3_000_000.0);
    $display("  T00: 0x29 <- 00 behind 126 queued words, line down after %.0f ns", t_hit);
    if (t_hit < 0.0 || t_hit > 1_000_000.0)
      fail("T00: IRQ12 not down within the machine's 1 ms step after 0x29 <- 00 (T00 IRR 00)");
    if (t_hit < 0.0 || t_hit > T_ACCESS)
      fail("T00: IRQ12 not down within one access of 0x29 <- 00 (the chip gates the line at the write)");
    drain;

    // ==== CB: 0x29 <- 01 written closed is dropped ====
    extend = 1'b0;
    load_queue;
    put29_now(8'h01);
    time_line(1'b1, 2_000_000.0);
    drain;
    $display("  CB: 0x29 <- 01 written closed, line %0d", irq);
    if (t_hit >= 0.0 || irq !== 1'b0)
      fail("CB: a 0x29 write with the extension closed reached the line (machine closed29 DROPPED)");
    extend = 1'b1;

    // ==== EOS: a queued 0x110 <- 80, then 0x29 <- 04 behind it ====
    putb(8'h27, 8'h30);                   // timer A's flag reset, the timer stopped
    putx(8'h10, 8'h80);
    putx(8'h10, 8'h00);
    putx(8'h00, 8'h01);
    putx(8'h00, 8'h60);
    putx(8'h01, 8'h02);
    putx(8'h02, 8'h00);
    putx(8'h03, 8'h00);
    putx(8'h04, 8'h00);
    putx(8'h05, 8'h00);
    putx(8'h0C, 8'hFF);
    putx(8'h0D, 8'hFF);
    for (i = 0; i < 40; i = i + 1) begin
      putx(8'h08, 8'h80);
      polls = 0;
      do begin p_in(16'h018C, s); polls = polls + 1; end
      while (!s[3] && polls < 4096);
    end
    putx(8'h00, 8'h00);
    drain;
    p_in(16'h018C, s);
    if (!s[2]) fail("EOS: EOS not set by the transfer (machine ADB_W i=32 st=0C)");
    if (irq !== 1'b0) fail("EOS: IRQ12 up with 0x29 = 00");
    load_queue;
    p_out(16'h018C, 8'h10);
    p_out(16'h018E, 8'h80);
    put29_now(8'h04);
    rises = 0;
    while ($realtime - t_wr < 3_000_000.0) begin
      @(negedge clk);
      if (irq === 1'b1) rises = rises + 1;
    end
    p_in(16'h018C, s);
    $display("  EOS: 0x110 <- 80 then 0x29 <- 04 behind the queue: line up for %0d clk, 0x18C=%02x", rises, s);
    if (rises != 0)
      fail("EOS: IRQ12 rose on the EOS a 0x110 <- 80 written before the enable resets (machine irr_rst=00)");
    if (s[2]) fail("EOS: EOS still set after 0x110 <- 80 (machine FR_ADB i=0 stl=08)");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_IRQ29_WRITE: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_IRQ29_WRITE: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_OPNA_IRQ29_WRITE: TIMEOUT");
  end

endmodule
