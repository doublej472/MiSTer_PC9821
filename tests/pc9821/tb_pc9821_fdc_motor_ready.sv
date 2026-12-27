`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_FDC_MOTOR_READY: with 0x00BE bit 2 set (the motor bit gates the ready interrupt), a drive whose medium went in long before, its insert delay spent with the motor off, raises the ready interrupt within 1 ms of the 0x94 write that turns the motor on after a second with it off - the Xe10 raises IR11 95 and 534 us after it in two runs - and SENSE INTERRUPT STATUS then answers AI|drv (C0) and then the single 80; with bit 2 clear the same motor-off/motor-on pair raises nothing and SENSE INTERRUPT STATUS answers 80.
// THE EXPECTED VALUES: docs/probes/XAUTO-XE10-FDPORT.TXT and XAUTO2-XE10-FDPORT.TXT (XE10N /FDPORT,
// tools/hwprobe/xe10t/sec_fdport.inc): `MC4 be=07 ... rises_on=1 t_ir11=29` and `t_ir11=164` ARTIC ticks
// (3.255 us) after 0x94 <- 08, `sis=C000,80FF`; `MC0 be=03 ... rises_on=0 ... sis=80FF`. The two runs
// differ, so the bench bounds the latency at 1 ms and does not pin a value.
// ==== DUT ====
module tb_pc9821_fdc_motor_ready;
  reg clk = 0;
  always #10 clk = ~clk;
  reg reset = 1;
  reg cs = 0, wr = 0, rd = 0;
  reg [2:0] addr = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg  [1:0] present = 2'b00;
  reg  [1:0] chg = 2'b00;
  reg        tick = 1'b0;

  pc9821_fdc #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr),
      .win_2dd(1'b0), .strap_2hd(),
      .wr(wr), .rd(rd), .din(din), .dout(dout), .irq(irq),
      .media_present({2'b00, present}), .writeprotect(4'b0000),
      .media_chg({2'b00, chg}), .frame_tick(tick),
      .media_req(), .media_req_hdr(), .media_unit(),
      .media_c(), .media_h(), .media_tc(), .media_hd(), .media_mf(), .media_2hd(), .media_rpm(), .media_r(), .media_n(), .media_idx(),
      .media_ready(1'b1), .media_rdy(1'b0), .media_hdrv(1'b0), .media_err(1'b0),
      .media_dout(8'h00), .media_hr(8'h00), .media_hn(8'h00), .media_hs(8'h00),
      .media_adv(), .dma_drq(), .dma_dack(1'b0), .dma_stb(1'b0), .dma_tc(1'b0),
      .dma_dout(), .res_done(),
      .dbg_state(), .dbg_cmd(), .dbg_result(), .dbg_chrn()
  );

  integer fails = 0;
  integer i, n, t;

  initial begin
    #40_000_000;
    $fatal(1, "TB_PC9821_FDC_MOTOR_READY: watchdog timeout (no verdict reached)");
  end

  // ==== CHECKS ====
  task automatic wr8(input [2:0] a, input [7:0] d);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 1; rd = 0; din = d;
      @(negedge clk); cs = 0; wr = 0;
    end
  endtask

  reg [7:0] rd_val;
  task automatic rd8(input [2:0] a);
    begin
      @(negedge clk); cs = 1; addr = a; wr = 0; rd = 1;
      #1 rd_val = dout;
      @(negedge clk); cs = 0; rd = 0;
    end
  endtask

  task automatic check8(input [7:0] got, input [7:0] want, input [8*80-1:0] what);
    begin
      if (got !== want) begin
        $display("  FAIL: %0s: got %02x, expected %02x", what, got, want);
        fails = fails + 1;
      end
    end
  endtask

  task automatic check_irq(input want, input [8*80-1:0] what);
    begin
      if (irq !== want) begin
        $display("  FAIL: %0s: irq=%b, expected %b", what, irq, want);
        fails = fails + 1;
      end
    end
  endtask

  reg [7:0] rs [0:7];
  integer   rlen;
  task automatic get_result;
    begin
      rlen = 0;
      for (i = 0; i < 8; i = i + 1) rs[i] = 8'hFF;
      rd8(3'd0);
      while (((rd_val & 8'h40) != 0) && (rlen < 8)) begin
        rd8(3'd1);
        rs[rlen] = rd_val;
        rlen = rlen + 1;
        rd8(3'd0);
      end
    end
  endtask

  // SENSE INTERRUPT STATUS against NP2kai's answer: {st0, PCN} or the one-byte IC1 0x80.
  task automatic sense_is(input [7:0] st0, input [8*64-1:0] what);
    begin
      wr8(3'd1, 8'h08);
      get_result;
      if (st0 == 8'h80) begin
        if (rlen !== 1) begin
          $display("  FAIL: %0s: SENSE INT length %0d, expected 1", what, rlen); fails = fails + 1;
        end
      end else if (rlen !== 2) begin
        $display("  FAIL: %0s: SENSE INT length %0d, expected 2", what, rlen); fails = fails + 1;
      end
      check8(rs[0], st0, {what, ": SENSE INT ST0"});
      if (st0 != 8'h80) check8(rs[1], 8'h00, {what, ": SENSE INT PCN (treg)"});
    end
  endtask

  task automatic st3_is(input [1:0] u, input [7:0] want, input [8*64-1:0] what);
    begin
      wr8(3'd1, 8'h04); wr8(3'd1, {6'd0, u});
      get_result;
      check8(rs[0], want, {what, ": ST3"});
    end
  endtask

  task automatic frames(input integer k);
    begin
      for (n = 0; n < k; n = n + 1) begin
        @(negedge clk); tick = 1; @(negedge clk); tick = 0;
        repeat (3) @(negedge clk);
      end
    end
  endtask

  // ==== STIMULUS ====
  localparam integer MS = 50_000;   // the controller's SYS_CLOCK_HZ default, 50 MHz

  task automatic motor_pair(input [7:0] be, input [8*40-1:0] what);
    begin
      wr8(3'd4, be);
      wr8(3'd2, 8'h00);
      repeat (MS) @(negedge clk);
      check_irq(1'b0, {what, ": nothing while the motor is off"});
      wr8(3'd2, 8'h08);
      t = 0;
      while (!irq && t < 20 * MS) begin @(negedge clk); t = t + 1; end
    end
  endtask

  initial begin
    reset = 1; repeat (6) @(negedge clk);
    reset = 0; repeat (4) @(negedge clk);
    // POST: 0x00BE <- 07, the motor off (the BIOS IRQ11 handler's 0x94 <- 00)
    wr8(3'd4, 8'h07);
    wr8(3'd2, 8'h00);
    present = 2'b01;
    chg = 2'b01;
    repeat (4) @(negedge clk);
    sense_is(8'hC8, "insert");
    frames(30);
    check_irq(1'b0, "the insert delay ends with the motor off: no interrupt");
    sense_is(8'h80, "after the insert delay");

    motor_pair(8'h03, "MC0");
    if (irq) begin
      $display("  FAIL: MC0: 0x00BE bit 2 clear, the motor-on raised an interrupt after %0d cycles", t);
      fails = fails + 1;
    end
    sense_is(8'h80, "MC0");

    motor_pair(8'h07, "MC4");
    if (!irq || t > MS) begin
      $display("  FAIL: MC4: the motor-on ready interrupt came after %0d cycles, the Xe10 within 1 ms (%0d)", t, MS);
      fails = fails + 1;
    end
    sense_is(8'hC0, "MC4");
    sense_is(8'h80, "MC4 then");

    // ==== VERDICT ====
    if (fails == 0) begin
      $display("TB_PC9821_FDC_MOTOR_READY: PASS");
      $finish;
    end
    else $fatal(1, "TB_PC9821_FDC_MOTOR_READY: FAIL (%0d errors)", fails);
  end

endmodule
