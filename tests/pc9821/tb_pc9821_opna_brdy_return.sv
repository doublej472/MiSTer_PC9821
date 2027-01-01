`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_BRDY_RETURN: on the core's 86-board glue an idle ADPCM-B's BRDY (0x18C bit 3) comes back after a 0x110 = 80 flag reset as on the real Xe10, with the probes' own port sequences timed at the machine's I/O access period: in XE10M /OPNK ADB_BR (0x100 = 00, 0x110 = 00, the unit idle) the read made one access after the reset finds BRDY clear in at least half of 32 trials at the median access period and the next read finds it set in 32 of 32 trials at the fastest, median and slowest periods (docs/probes/XAUTO2-XE10-OPNK.TXT `ADB_BR trials=32 pit=13/14/16 reads=1/1/1 first=0/128/136`), and in OPNAX /G rows 08 and 1F (0x29 = 08 / 1F, 40 bytes written in memory-write mode, then 0x110 = 80) IRQ12 is high again at the slave IRR read the probe makes after the reset, which follows the closing ext_put's BUSY poll of 0x18C and an OCW3 (tools/hwprobe/opnax/opnax.s ext_put, opn_wait; docs/probes/XAUTO2-XE10-OPNAXG2.TXT `GATE r29=08 ... irr_rst=10`, `GATE r29=1F ... irr_rst=10`), while with 0x29 = 04 (EOS alone) it is low there (`GATE r29=04 ... irr_rst=00`, which agrees but does not decide it: on the machine the row's isr12 had reset EOS before the closing write).
//
// WHERE THE EXPECTED VALUES COME FROM. The real Xe10's automated kit, run 2:
//   docs/probes/XAUTO2-XE10-OPNK.TXT (XE10M /OPNK, tools/hwprobe/xe10t/sec_opnk.inc ADB_BR):
//     `T OPNK ADB_BR trials=32 pit=13/14/16 reads=1/1/1 first=0/128/136` (min/median/max of 32).
//     Each trial: 0x18C <- 10, the PIT latched, 0x18E <- 80, `first` = one 0x18C read, then
//     0x18C polled until bit 3 (`reads` polls), the PIT latched again. `pit` spans six I/O
//     accesses (the latch's two 0x71 reads, the 0x18E write, the first read, the poll's read,
//     the second latch), 2.4576 MHz counts: 13 / 14 / 16 counts = 0.882 / 0.949 / 1.085 us an
//     access. reads=1 in every trial: BRDY set at the second read after the reset; first's
//     median 80 (BUSY, BRDY clear), max 88 (BRDY set at the first read in at least one trial).
//   docs/probes/XAUTO2-XE10-OPNAXG2.TXT (OPNAX /G, tools/hwprobe/opnax/opnax.s gate_row): after
//     the 40-byte transfer and 20 ms, 0x110 <- 80 (select, data, then ext_put's BUSY poll of
//     0x18C), then OCW3 and the slave IRR read: `irr_rst=10` with 0x29 = 08 and 1F (the line up
//     at that read), `irr_rst=00` with 04. In row 04 the isr12 had already reset the flags during
//     the transfer (`st_end=09`, EOS clear), so its `irr_rst=00` holds whatever the closing write
//     does.
// The core's own runs of the same binaries read `pit=56/59/99 reads=20/21/39` and `irr_rst=00`
// (docs/probes/core/XAUTO2-CORE-OPNK-03cc5b81-s2.TXT, XAUTO2-CORE-OPNAXG2-03cc5b81-s2.TXT).
// The IRR bit is the line's level here: the slave 8259A is edge-triggered and its IRR bit
// falls with the line (tools/hwprobe/xe10t/sec_opnirq.inc header), so it reads 10 only if the
// line is up at the read.
//
// ==== DUT ====

// pc9821_opna (the board glue and the vendored YM2608), as tb_pc9821_opna_opnirq instantiates it.
module tb_pc9821_opna_brdy_return;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;
  // The Xe10's I/O access period, ns: 13 / 14 / 16 PIT counts (2.4576 MHz) over six accesses.
  localparam real    T_FAST = 13.0 * 1000.0 / 2.4576 / 6.0;
  localparam real    T_MED  = 14.0 * 1000.0 / 2.4576 / 6.0;
  localparam real    T_SLOW = 16.0 * 1000.0 / 2.4576 / 6.0;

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

  // ==== STIMULUS: one bus access each, the strobe at the access's start ====
  task automatic p_out(input [15:0] port, input [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_din = data; io_wr = 1;
      @(negedge clk); io_wr = 0; io_din = 8'h00;
      while (io_wr_wait) @(negedge clk);
    end
  endtask
  task automatic p_in(input [15:0] port, output [7:0] data);
    begin
      @(negedge clk); io_addr = port; io_rd = 1;
      @(negedge clk); io_rd = 0;
      while (io_rd_hold) @(negedge clk);
      #1 data = io_dout;
    end
  endtask
  // mk_owait: 0x188 polled until BUSY (bit 7) clears.
  task automatic owait;
    reg [7:0] s;
    begin
      p_in(16'h0188, s);
      while (s[7]) p_in(16'h0188, s);
    end
  endtask
  // qo_putx / ext_put: select then data on the extended bank, BUSY polled before each.
  task automatic putx(input [7:0] r, input [7:0] d);
    begin
      owait; p_out(16'h018C, r);
      owait; p_out(16'h018E, d);
    end
  endtask
  task automatic putb(input [7:0] r, input [7:0] d);
    begin
      owait; p_out(16'h0188, r);
      owait; p_out(16'h018A, d);
    end
  endtask
  task automatic wait_until(input real t);
    begin
      while ($realtime < t) @(negedge clk);
    end
  endtask

  // ==== CHECKS ====
  reg  [7:0] first, second, s;
  real       t0, t_io;
  integer    k, sp, n_clear, n_set, i, polls;

  // One ADB_BR trial at access period t_io, started `phase` clk into the chip's clock.
  task automatic adb_br(input real tio, input integer phase);
    begin
      repeat (phase) @(negedge clk);
      owait;
      p_out(16'h018C, 8'h10);
      owait;
      t0 = $realtime + CLK_NS / 2.0;      // the 0x18E strobe's edge
      p_out(16'h018E, 8'h80);
      wait_until(t0 + tio - CLK_NS);
      p_in(16'h018C, first);
      wait_until(t0 + 2.0 * tio - CLK_NS);
      p_in(16'h018C, second);
      repeat (2000) @(negedge clk);       // 40 us: the poll's own end, BRDY back in any rule
    end
  endtask

  // One OPNAX /G gate_row up to the IRR read after its closing 0x110 <- 80.
  task automatic gate_row(input [7:0] r29, input real tio, output reg line_at_read);
    begin
      putb(8'h29, r29);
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
        if (!s[3]) fail("gate_row: BRDY did not follow a 0x108 byte (machine brdy_to=00)");
      end
      #20_000_000;
      if (r29[3] && irq !== 1'b1) fail("gate_row: IRQ12 not up before the closing reset (machine irr_end=10)");
      owait; p_out(16'h018C, 8'h10);
      owait;
      t0 = $realtime + CLK_NS / 2.0;
      p_out(16'h018E, 8'h80);
      // ext_put's closing opn_wait polls 0x18C until BUSY (bit 7) clears, one access a read;
      // then OCW3 (one access) and the IRR read (tools/hwprobe/opnax/opnax.s ext_put, opn_wait).
      polls = 0;
      do begin
        polls = polls + 1;
        wait_until(t0 + polls * tio - CLK_NS);
        p_in(16'h018C, s);
      end while (s[7] && polls < 16384);
      wait_until(t0 + (polls + 2) * tio);
      line_at_read = irq;
      putx(8'h00, 8'h01);
      putx(8'h00, 8'h00);
      repeat (2000) @(negedge clk);
    end
  endtask

  reg line;
  real tios [0:2];

  initial begin
    tios[0] = T_FAST; tios[1] = T_MED; tios[2] = T_SLOW;
    repeat (8) @(negedge clk);
    reset = 0;
    repeat (400) @(negedge clk);

    // ==== ADB_BR: the state XE10M /OPNK's ADB_R leaves (qo_adbreset) ====
    putx(8'h00, 8'h01);
    putx(8'h00, 8'h00);
    putx(8'h10, 8'h80);
    putx(8'h10, 8'h00);
    repeat (5000) @(negedge clk);
    for (sp = 0; sp < 3; sp = sp + 1) begin
      n_clear = 0; n_set = 0;
      for (k = 0; k < 32; k = k + 1) begin
        adb_br(tios[sp], k);
        if (!first[3]) n_clear = n_clear + 1;
        if (second[3]) n_set = n_set + 1;
      end
      $display("  ADB_BR access %.0f ns: first read BRDY clear %0d/32, second read BRDY set %0d/32",
               tios[sp], n_clear, n_set);
      if (n_set != 32)
        fail("ADB_BR: BRDY not set at the second read after the reset (machine reads=1/1/1)");
      if (sp == 1 && n_clear < 16)
        fail("ADB_BR: BRDY set at the first read in the median trial (machine first median 80)");
    end

    // ==== OPNAX /G rows 08 and 1F: the line at the IRR read after the closing reset ====
    for (sp = 0; sp < 3; sp = sp + 1) begin
      gate_row(8'h08, tios[sp], line);
      $display("  GATE r29=08 access %.0f ns: line at the IRR read %0d", tios[sp], line);
      if (line !== 1'b1) fail("GATE r29=08: IRQ12 down at the IRR read after 0x110 <- 80 (machine irr_rst=10)");
      gate_row(8'h1F, tios[sp], line);
      $display("  GATE r29=1F access %.0f ns: line at the IRR read %0d", tios[sp], line);
      if (line !== 1'b1) fail("GATE r29=1F: IRQ12 down at the IRR read after 0x110 <- 80 (machine irr_rst=10)");
    end
    gate_row(8'h04, T_MED, line);
    $display("  GATE r29=04 access %.0f ns: line at the IRR read %0d", T_MED, line);
    if (line !== 1'b0) fail("GATE r29=04: IRQ12 up at the IRR read after 0x110 <- 80 (machine irr_rst=00)");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_BRDY_RETURN: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_BRDY_RETURN: FAIL (%0d errors)", errors);
  end

  initial begin
    #400_000_000;
    $fatal(1, "TB_PC9821_OPNA_BRDY_RETURN: TIMEOUT");
  end

endmodule
