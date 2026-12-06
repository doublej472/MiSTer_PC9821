`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_FDC_SIS_ACCEPT_EVENT: a drive's media change (AI|NR|drv, 0xC8|u) or ready announcement (AI|drv, 0xC0|u) that lands in the very cycle SENSE INTERRUPT STATUS is accepted for that drive is not lost: that SENSE INTERRUPT STATUS answers the status pending before it, and the new status stays pending with its interrupt for the next one (NP2kai io/fdc.c FDC_SenceintStatus consumes fdc.stat[] at the command and fdd/diskdrv.c assigns it again for the event, so the event is reported, never dropped) - FAIL-FIRST, the accept cycle did not count as renewing the sensed status, so reading the result cleared the new event's pending flag and the interrupt with it.
// ==== DUT ====
module tb_pc9821_fdc_sis_accept_event;
  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  reg cs = 0, wr = 0, rd = 0;
  reg [2:0] addr = 0;
  reg [7:0] din = 0;
  wire [7:0] dout;
  wire irq;
  reg  [1:0] present = 2'b00;
  reg  [1:0] chg = 2'b00;
  reg        tick = 1'b0;

  pc9821_fdc dut (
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
  integer i, n;

  initial begin
    #5_000_000;
    $fatal(1, "TB_PC9821_FDC_SIS_ACCEPT_EVENT: watchdog timeout (no verdict reached)");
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

  // The 0x08 command byte, written in the cycle `kind` names for drive 0: 0 = its change
  // (media_chg toggles on the same edge), 1 = its insert delay expiring (ai_ready).
  task automatic sis_on_event(input integer kind);
    integer guard;
    begin
      @(negedge clk);
      if (kind == 0) chg[0] = ~chg[0];
      else begin
        guard = 0;
        while (!dut.ai_ready[0] && guard < 100000) begin
          if (dut.ins_dly[0] != 5'd0) begin tick = 1; @(negedge clk); tick = 0; end
          else @(negedge clk);
          guard = guard + 1;
        end
        if (!dut.ai_ready[0]) begin $display("  FAIL: the ready cycle never came"); fails = fails + 1; end
      end
      cs = 1; addr = 3'd1; wr = 1; rd = 0; din = 8'h08;
      @(negedge clk); cs = 0; wr = 0;
      get_result;
      if (rlen !== 2) begin
        $display("  FAIL: SENSE INT in the event cycle: length %0d, expected 2", rlen); fails = fails + 1;
      end
      check8(rs[0], 8'hC8, "SENSE INT in the event cycle answers the status pending before it");
    end
  endtask

  // ==== STIMULUS ====
  initial begin
    repeat (4) @(negedge clk);
    reset = 0; repeat (4) @(negedge clk);

    // C1: an eject leaves C8 pending; a change of the same drive lands in the 0x08 accept cycle.
    @(negedge clk); chg[0] = ~chg[0]; present[0] = 1'b0;
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C1 the eject interrupts");
    sis_on_event(0);
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C1 the change in the accept cycle still interrupts");
    sense_is(8'hC8, "C1 the change in the accept cycle is reported");
    sense_is(8'h80, "C1 then nothing pending");
    frames(25);
    sense_is(8'h80, "C1 an empty drive announces no ready");

    // C2: an insert leaves C8 pending; its ready announcement lands in the 0x08 accept cycle.
    @(negedge clk); chg[0] = ~chg[0];
    repeat (5) @(negedge clk); present[0] = 1'b1;
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C2 the insert interrupts");
    sis_on_event(1);
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C2 the ready in the accept cycle still interrupts");
    sense_is(8'hC0, "C2 the ready in the accept cycle is reported (AI|drv)");
    sense_is(8'h80, "C2 then nothing pending");
    st3_is(2'd0, 8'h38, "C2 drive 0 READY");

  // ==== VERDICT ====
    if (fails != 0) $fatal(1, "TB_PC9821_FDC_SIS_ACCEPT_EVENT: FAIL (%0d)", fails);
    $display("TB_PC9821_FDC_SIS_ACCEPT_EVENT: PASS");
    $finish;
  end
endmodule
