`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_OPNA_OPNIRQ: the real Xe10's XE10Q /OPNIRQ rows hold on the core's 86-board glue, driven with the probe's own step lists (tools/hwprobe/xe10t/sec_opnirq.inc): register 0x29 bit 0 gates timer A's interrupt line as a level (T00 T02 T08 T1C: the flag set at 0x188 and the line low; T01 T03 T1F: the line high; SG: the flag up with 0x29 = 00 leaves the line low and 0x29 <- 01 raises it), the 0x27 enable bit gates only the flag's set (SE0: timer A's flag up, 0x27 <- 00 keeps the line high; SE4 the same with 0x27 <- 04), a 0x29 write with 0xA460 bit 0 closed does not reach the chip (CA: 1F open, 00 closed, the line rises; CB: 00 open, 1F closed, it stays low), 0x110 <- 80 resets timer A's flag and drops the line (SR), and a 0x188 read returns in bits 3:2 the EOS and BRDY bits of the last 0x18C read made with the extension open, a closed 0x18C read (FF) leaving them (RN29: 0x18C reads 08 open, then 0x188 reads 08 closed; the next row's first 0x188 read 08, its 0x18C 00, then 0x188 01); docs/probes/XAUTO2-XE10-OPNIRQ1.TXT and -OPNIRQ2.TXT, verdicts tagate GATE, gatelate LEVEL, enable27 FLAG-HOLDS, closed29 DROPPED, reset110 RESETS-TA; and 0x29 bit 1 gates timer B's line the same way (TB: the flag up with 0x29 = 01 leaves the line low, 0x29 <- 03 raises it), from the die model (YM2608-LLE fmopna_impl.c), ymfm and qemu-pc98, no capture measuring it.
//
// WHERE THE EXPECTED VALUES COME FROM: the real Xe10's two /OPNIRQ runs (XE10Q.COM sha
// 03fbc4b6), docs/probes/XAUTO2-XE10-OPNIRQ1.TXT and XAUTO2-XE10-OPNIRQ2.TXT, decoded with
// tools/hwprobe/xe10t/xe10t_decode.py; every trial of both runs reads the same. A sample is
// `<ext>.<29>.<27>.<110>:<0x188>.<0x18C>.<slave IRR>.<slave ISR>`; with IR12 masked and no
// entry yet the slave IRR bit 4 is the line's level (the probe's header), which here is the
// glue's `irq` output. The rows, OPNIRQ1 trial 1:
//   RN29 `1.00.30.1F:00.00.00.00,1.29.30.00:00.08.10.00,0.29.30.00:08.FF.10.00`
//   T00  `1.00.30.1F:08.00.00.00,1.00.15.1C:01.01.00.00`   (after RN29)
//   T01  `1.00.30.1F:00.00.00.00,1.01.15.1C:01.01.10.00`   (T02/T08/T1C as T00's second
//        sample, T03/T1F as T01's: `tagate GATE ... 29=02:n=0/0/0 29=03:n=1/1/1`)
//   CA   `1.00.30.1F:00.00.00.00,0.00.30.1C:00.FF.00.00,0.00.15.1C:01.FF.10.00`
//   CB   `1.00.30.1F:00.00.00.00,0.1F.30.1C:00.FF.00.00,0.1F.15.1C:01.FF.00.00`
//   SE0  `1.00.30.1F:00.00.00.00,1.1F.05.1C:01.01.10.00,1.1F.00.1C:01.01.18.00`
//   SE4  `1.00.30.1F:00.00.00.00,1.1F.05.1C:01.01.10.00,1.1F.04.1C:01.01.10.00`
//   SG   `1.00.30.1F:00.00.00.00,1.00.04.1C:81.81.00.00,1.01.04.1C:01.01.10.00`
//   SR   `1.00.30.1F:00.00.00.00,1.1F.04.1C:81.81.10.00,1.1F.04.1C:00.00.00.00`
// (the shadow fields name the last 0x29, 0x27 and 0x110 written, so a dropped closed write
// shows the written value). BUSY (bit 7) is not compared: the core's BUSY follows its write
// queue (todo/audio/opna-busy-write-loss.md).
//
// ==== DUT ====

// pc9821_opna (the board glue and the vendored YM2608), as tb_pc9821_opna_kit1 instantiates it.
//
module tb_pc9821_opna_opnirq;
  localparam integer SYS_CLOCK_HZ = 50_000_000;
  localparam real    CLK_NS       = 1_000_000_000.0 / SYS_CLOCK_HZ;
  localparam integer WAIT_1MS     = SYS_CLOCK_HZ / 1000;

  reg clk = 0;
  always #(CLK_NS/2.0) clk = ~clk;

  reg        reset = 1;
  reg [15:0] io_addr = 16'h0188;
  reg        io_wr = 0, io_rd = 0;
  reg  [7:0] io_din = 8'h00;
  reg        extend = 1'b0;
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

  // ==== STIMULUS: the probe's port helpers and steps ====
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
  task automatic opn_wait;
    reg [7:0] s;
    begin
      p_in(16'h0188, s);
      while (s[7]) p_in(16'h0188, s);
    end
  endtask
  // OQ_WB / OQ_WX: a base-bank / extended-bank register write, BUSY polled.
  task automatic wb(input [7:0] r, input [7:0] d);
    begin
      opn_wait; p_out(16'h0188, r);
      opn_wait; p_out(16'h018A, d);
    end
  endtask
  task automatic wx(input [7:0] r, input [7:0] d);
    begin
      opn_wait; p_out(16'h018C, r);
      opn_wait; p_out(16'h018E, d);
    end
  endtask
  task automatic d1; repeat (WAIT_1MS) @(posedge clk); endtask   // OQ_D
  // OQ_TS: XE10M /IRQS LAT_IRQ12's start, timer A at one count.
  task automatic ts;
    begin
      wb(8'h27, 8'h30); wb(8'h24, 8'hFF); wb(8'h25, 8'h03); wb(8'h27, 8'h15);
    end
  endtask
  // OQ_TF: 0x188 bit 0 polled, 2 ms.
  task automatic tf(input [8*8-1:0] tag);
    reg [7:0] s;
    integer   n;
    begin
      n = 0;
      p_in(16'h0188, s);
      while (!s[0] && n < 20_000) begin p_in(16'h0188, s); n = n + 1; end
      if (!s[0]) fail({tag, ": timer A's flag never rose (the machine's tf)"});
    end
  endtask
  // OQ_S: 0x188, 0x18C, the line. Compared with the machine's sample, BUSY aside.
  task automatic samp(input [8*8-1:0] tag, input [7:0] m188, input [7:0] m18c, input mline);
    reg [7:0] st, xs;
    reg       line;
    begin
      p_in(16'h0188, st);
      p_in(16'h018C, xs);
      line = irq;
      $display("  %0s ext=%0d 0188=%02x 018C=%02x line=%0d (expected %02x %02x %0d)",
               tag, extend, st, xs, line, m188, m18c, mline);
      if ((st & 8'h7F) !== (m188 & 8'h7F)) fail({tag, ": 0x188 is not the expected byte"});
      if ((xs & 8'h7F) !== (m18c & 8'h7F)) fail({tag, ": 0x18C is not the expected byte"});
      if (line !== mline)                  fail({tag, ": the IRQ line is not the expected level"});
    end
  endtask
  // OQ_BASE: open, 0x29 <- 00, 0x27 <- 30, 0x110 <- 80, 0x110 <- 1F, 1 ms.
  task automatic base;
    begin
      extend = 1'b1;
      wb(8'h29, 8'h00); wb(8'h27, 8'h30); wx(8'h10, 8'h80); wx(8'h10, 8'h1F);
      d1;
    end
  endtask
  // The quiet step after every row: open, 0x27 <- 30, 0x110 <- 80, 0x110 <- 1C, 0x29 <- 1F,
  // the extension as found (closed: the runs' `a460=40`).
  task automatic quiet;
    begin
      extend = 1'b1;
      wb(8'h27, 8'h30); wx(8'h10, 8'h80); wx(8'h10, 8'h1C); wb(8'h29, 8'h1F);
      extend = 1'b0;
    end
  endtask
  // OQT v: 0x110 <- 1C, 0x29 <- v open, the one-count timer A.
  task automatic trow(input [8*8-1:0] tag, input [7:0] v, input [7:0] m188_base);
    begin
      base;
      samp({tag, "/B"}, m188_base, 8'h00, 1'b0);
      wx(8'h10, 8'h1C); wb(8'h29, v); ts; tf(tag);
      samp({tag, "/S"}, 8'h01, 8'h01, v[0]);
      quiet;
    end
  endtask
  // OQSF v: 0x110 <- 1C, 0x29 <- v, timer A at one count started with 0x27 <- 05, its flag polled.
  task automatic sf(input [8*8-1:0] tag, input [7:0] v);
    begin
      base;
      samp({tag, "/B"}, 8'h00, 8'h00, 1'b0);
      wx(8'h10, 8'h1C); wb(8'h29, v); wb(8'h24, 8'hFF); wb(8'h25, 8'h03); wb(8'h27, 8'h05);
      tf(tag);
    end
  endtask

  // ==== CHECKS ====
  initial begin
    repeat (40) @(posedge clk);
    reset = 0;
    repeat (2000) @(posedge clk);

    // RN29: an idle ADPCM-B's BRDY on the line, then the extension closed. The closed 0x18C
    // read answers FF and 0x188 keeps the 08 of the open one.
    base;
    samp("RN29/B", 8'h00, 8'h00, 1'b0);
    wx(8'h10, 8'h80); wx(8'h10, 8'h00); wb(8'h29, 8'h29); d1;
    samp("RN29/O", 8'h00, 8'h08, 1'b1);
    extend = 1'b0; d1;
    samp("RN29/C", 8'h08, 8'hFF, 1'b1);
    quiet;

    // T<v>: 0x29 bit 0 gates timer A. T00's first read carries RN29's open 0x18C read (08).
    trow("T00", 8'h00, 8'h08);
    trow("T01", 8'h01, 8'h00);
    trow("T02", 8'h02, 8'h00);
    trow("T03", 8'h03, 8'h00);
    trow("T08", 8'h08, 8'h00);
    trow("T1C", 8'h1C, 8'h00);
    trow("T1F", 8'h1F, 8'h00);

    // CA / CB: a 0x29 write with the extension closed is dropped.
    base;
    samp("CA/B", 8'h00, 8'h00, 1'b0);
    wx(8'h10, 8'h1C); wb(8'h29, 8'h1F); extend = 1'b0; wb(8'h29, 8'h00); d1;
    samp("CA/C", 8'h00, 8'hFF, 1'b0);
    ts; tf("CA");
    samp("CA/S", 8'h01, 8'hFF, 1'b1);
    quiet;
    base;
    samp("CB/B", 8'h00, 8'h00, 1'b0);
    wx(8'h10, 8'h1C); wb(8'h29, 8'h00); extend = 1'b0; wb(8'h29, 8'h1F); d1;
    samp("CB/C", 8'h00, 8'hFF, 1'b0);
    ts; tf("CB");
    samp("CB/S", 8'h01, 8'hFF, 1'b0);
    quiet;

    // SE0 / SE4: the flag, not the 0x27 enable bit, holds the line.
    sf("SE0", 8'h1F);
    samp("SE0/F", 8'h01, 8'h01, 1'b1);
    wb(8'h27, 8'h00); d1;
    samp("SE0/S", 8'h01, 8'h01, 1'b1);
    quiet;
    sf("SE4", 8'h1F);
    samp("SE4/F", 8'h01, 8'h01, 1'b1);
    wb(8'h27, 8'h04); d1;
    samp("SE4/S", 8'h01, 8'h01, 1'b1);
    quiet;

    // SG: the flag up with 0x29 = 00, the timer stopped, then 0x29 <- 01 raises the line.
    sf("SG", 8'h00);
    wb(8'h27, 8'h04);
    samp("SG/F", 8'h01, 8'h01, 1'b0);
    wb(8'h29, 8'h01); d1;
    samp("SG/S", 8'h01, 8'h01, 1'b1);
    quiet;

    // SR: 0x110 <- 80 resets timer A's flag.
    sf("SR", 8'h1F);
    wb(8'h27, 8'h04);
    samp("SR/F", 8'h01, 8'h01, 1'b1);
    wx(8'h10, 8'h80); d1;
    samp("SR/S", 8'h00, 8'h00, 1'b0);
    quiet;

    // TB: timer B's line under 0x29 bit 1, not captured: the die model's line takes the status
    // bit only with 0x29 bit 1 set (YM2608-LLE fmopna_impl.c:5633-5634 `if (chip->reg_irq[1]
    // & 2) chip->o_irq_pull |= chip->status_timer_b;`), as ymfm (ymfm_opn.cpp ym2608 0x29
    // `m_fm.set_irq_mask(m_irq_enable & ~m_flag_control & 0x1f);`) and qemu-pc98 have it.
    base;
    samp("TB/B", 8'h00, 8'h00, 1'b0);
    wx(8'h10, 8'h1C); wb(8'h29, 8'h01); wb(8'h26, 8'hFF); wb(8'h27, 8'h2A);
    begin : tb_poll
      reg [7:0] s;
      integer   n;
      n = 0;
      p_in(16'h0188, s);
      while (!s[1] && n < 20_000) begin p_in(16'h0188, s); n = n + 1; end
      if (!s[1]) fail("TB: timer B's flag never rose");
    end
    wb(8'h27, 8'h08);
    samp("TB/01", 8'h02, 8'h02, 1'b0);
    wb(8'h29, 8'h03); d1;
    samp("TB/03", 8'h02, 8'h02, 1'b1);
    quiet;

    // KIT13-XE10-OPNIRQ.TXT:60-67 (TM1D, TM1F): masking Timer A in 0x110 (0x1D or 0x1F) holds the flag clear and IRQ low.
    base;
    samp("TM1D/B", 8'h00, 8'h00, 1'b0);
    wx(8'h10, 8'h1D); wb(8'h29, 8'h1F); ts; d1;
    samp("TM1D/S", 8'h00, 8'h00, 1'b0);
    quiet;
    base;
    samp("TM1F/B", 8'h00, 8'h00, 1'b0);
    wx(8'h10, 8'h1F); wb(8'h29, 8'h1F); ts; d1;
    samp("TM1F/S", 8'h00, 8'h00, 1'b0);
    quiet;

    // Reset clears OPNA timer flags and IRQ masks so post-reboot /OPNIRQ samples match a fresh boot
    // (docs/probes/KIT13-XE10-OPNIRQ.TXT, pc9821_system.sv:1025-1029).
    sf("RST", 8'h1F);
    samp("RST/PRE", 8'h01, 8'h01, 1'b1);
    reset = 1'b1; extend = 1'b0;
    repeat (40) @(posedge clk);
    reset = 1'b0;
    repeat (2000) @(posedge clk);
    samp("RST/CL", 8'h00, 8'hFF, 1'b0);
    extend = 1'b1;
    samp("RST/OP", 8'h00, 8'h00, 1'b0);
    quiet;

    // ==== VERDICT ====
    // PASS when every sample holds; each failing sample is named with the row it missed.
    if (errors == 0) begin
      $display("TB_PC9821_OPNA_OPNIRQ: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_OPNA_OPNIRQ: FAIL (%0d errors)", errors);
  end

  initial begin
    #500_000_000;
    $fatal(1, "TB_PC9821_OPNA_OPNIRQ: TIMEOUT");
  end

endmodule
