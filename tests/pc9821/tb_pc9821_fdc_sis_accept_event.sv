`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_FDC_SIS_ACCEPT_EVENT: a drive's media change (AI|NR|drv, 0xC8|u), ready announcement (AI|drv, 0xC0|u), or head-move completion (cb_tail_end) that lands in the SENSE INTERRUPT STATUS accept cycle, mid-result, or final-byte pop cycle for that drive is not lost: that SENSE INTERRUPT STATUS answers the status pending before it, and the new status stays pending with its interrupt (deferred through int_def while a command/result is active) for the next one (NP2kai io/fdc.c FDC_SenceintStatus, MAME upd765.cpp), while a DOR software reset during cb_tail cancels the move cleanly with no phantom completion - FAIL-FIRST, the accept/mid-result cycles dropped the pending flag or cleared int_q on result read and DOR reset left cb_tail running.
// ==== DUT ====
module tb_pc9821_fdc_sis_accept_event;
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
  reg  [3:0] wp = 4'b0000;
  reg        tick = 1'b0;

  pc9821_fdc #(.SYS_CLOCK_HZ(50_000_000)) dut (
      .clk(clk), .reset(reset), .cs(cs), .addr(addr),
      .win_2dd(1'b0), .strap_2hd(),
      .wr(wr), .rd(rd), .din(din), .dout(dout), .irq(irq),
      .media_present({2'b00, present}), .writeprotect(wp),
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

    // C3: head-move completion (cb_tail_end) lands in the 0x08 accept cycle for the same drive.
    @(negedge clk); chg[0] = ~chg[0]; present[0] = 1'b0;
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C3 eject interrupts");
    wr8(3'd1, 8'h07); wr8(3'd1, 8'h00); // RECALIBRATE drive 0 (empty -> ST0 0x28)
    begin : c3_wait
      integer guard;
      guard = 0;
      while (!dut.cb_tail_end && guard < 20000) begin @(negedge clk); guard = guard + 1; end
      if (!dut.cb_tail_end) begin $display("  FAIL: C3 cb_tail_end never came"); fails = fails + 1; end
    end
    cs = 1; addr = 3'd1; wr = 1; rd = 0; din = 8'h08;
    @(negedge clk); cs = 0; wr = 0;
    get_result;
    if (rlen !== 2) begin $display("  FAIL: C3 SIS length %0d, expected 2", rlen); fails = fails + 1; end
    check8(rs[0], 8'hC8, "C3 SIS answers the eject pending before cb_tail_end");
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C3 seek completion in accept cycle still interrupts");
    sense_is(8'h28, "C3 seek completion in accept cycle is reported");
    sense_is(8'h80, "C3 then nothing pending");

    // C4: cb_tail_end lands during the SIS result phase (between byte 0 and byte 1).
    @(negedge clk); chg[0] = ~chg[0];
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C4 change interrupts");
    wr8(3'd1, 8'h07); wr8(3'd1, 8'h00);
    begin : c4_wait
      integer guard;
      guard = 0;
      while ((dut.cb_tail == 0) && guard < 20000) begin @(negedge clk); guard = guard + 1; end
      if (dut.cb_tail == 0) begin $display("  FAIL: C4 cb_tail never started"); fails = fails + 1; end
    end
    wr8(3'd1, 8'h08);
    rd8(3'd1);
    check8(rd_val, 8'hC8, "C4 SIS byte 0 answers prior change");
    begin : c4_tail
      integer guard;
      guard = 0;
      while ((dut.cb_tail != 0) && guard < 20000) begin @(negedge clk); guard = guard + 1; end
      if (dut.cb_tail != 0) begin $display("  FAIL: C4 cb_tail never finished"); fails = fails + 1; end
    end
    rd8(3'd1); // byte 1 pop after cb_tail_end
    check8(rd_val, 8'h00, "C4 SIS byte 1 PCN");
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C4 seek completion mid-result still interrupts");
    sense_is(8'h28, "C4 seek completion mid-result is reported");
    sense_is(8'h80, "C4 then nothing pending");

    // C5: cb_tail_end lands on the exact final-byte pop cycle of SIS.
    @(negedge clk); chg[0] = ~chg[0];
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C5 change interrupts");
    wr8(3'd1, 8'h07); wr8(3'd1, 8'h00);
    begin : c5_wait
      integer guard;
      guard = 0;
      while ((dut.cb_tail == 0) && guard < 20000) begin @(negedge clk); guard = guard + 1; end
      if (dut.cb_tail == 0) begin $display("  FAIL: C5 cb_tail never started"); fails = fails + 1; end
    end
    wr8(3'd1, 8'h08);
    rd8(3'd1);
    check8(rd_val, 8'hC8, "C5 SIS byte 0 answers prior change");
    begin : c5_tail
      integer guard;
      guard = 0;
      while (!dut.cb_tail_end && guard < 20000) begin @(negedge clk); guard = guard + 1; end
      if (!dut.cb_tail_end) begin $display("  FAIL: C5 cb_tail_end never came"); fails = fails + 1; end
    end
    cs = 1; addr = 3'd1; wr = 0; rd = 1;
    #1 rd_val = dout;
    @(negedge clk); cs = 0; rd = 0;
    check8(rd_val, 8'h00, "C5 SIS byte 1 PCN");
    repeat (3) @(negedge clk);
    check_irq(1'b1, "C5 seek completion on pop cycle still interrupts");
    sense_is(8'h28, "C5 seek completion on pop cycle is reported");
    sense_is(8'h80, "C5 then nothing pending");

    // C6: DOR software reset during cb_tail cancels the head move (no CB left, no phantom completion).
    wr8(3'd1, 8'h07); wr8(3'd1, 8'h00);
    begin : c6_wait
      integer guard;
      guard = 0;
      while ((dut.cb_tail == 0) && guard < 20000) begin @(negedge clk); guard = guard + 1; end
      if (dut.cb_tail == 0) begin $display("  FAIL: C6 cb_tail never started"); fails = fails + 1; end
    end
    wr8(3'd2, 8'h80); // DOR software reset
    rd8(3'd0);
    check8(rd_val, 8'h80, "C6 MSR after DOR reset clears CB and busy");
    repeat (1200) @(negedge clk);
    check_irq(1'b0, "C6 cancelled head move raises no phantom interrupt");
    sense_is(8'h80, "C6 cancelled head move leaves nothing pending");

    // C7: cb_tail_end landing on the final-byte pop of a res_irq=1 command (e.g. write-protected
    // WRITE DATA on drive 1 while drive 0 RECALIBRATE is in cb_tail) must insert a 1-cycle low
    // bubble on irq so the edge-triggered 8259A PIC sees a fresh rising edge for the head move.
    present[1] = 1'b1; wp[1] = 1'b1;
    wr8(3'd1, 8'h07); wr8(3'd1, 8'h00); // RECALIBRATE drive 0 (empty -> ST0 0x28)
    begin : c7_wait
      integer guard;
      guard = 0;
      while ((dut.cb_tail == 0) && guard < 20000) begin @(negedge clk); guard = guard + 1; end
      if (dut.cb_tail == 0) begin $display("  FAIL: C7 cb_tail never started"); fails = fails + 1; end
    end
    // Issue write-protected WRITE DATA on drive 1 -> enters ST_RESULT with res_irq=1 immediately.
    wr8(3'd1, 8'h45); wr8(3'd1, 8'h01); wr8(3'd1, 8'h00); wr8(3'd1, 8'h00);
    wr8(3'd1, 8'h01); wr8(3'd1, 8'h03); wr8(3'd1, 8'h01); wr8(3'd1, 8'h35); wr8(3'd1, 8'hFF);
    check_irq(1'b1, "C7 write-protected WRITE DATA raises res_irq");
    // Read bytes 0..5 of the 7-byte result (res_irq stays high until byte 6).
    for (i = 0; i < 6; i = i + 1) rd8(3'd1);
    check_irq(1'b1, "C7 res_irq still high before final result byte");
    begin : c7_tail
      integer guard;
      guard = 0;
      while (!dut.cb_tail_end && guard < 20000) begin @(negedge clk); guard = guard + 1; end
      if (!dut.cb_tail_end) begin $display("  FAIL: C7 cb_tail_end never came"); fails = fails + 1; end
    end
    // Pop final result byte 6 on the exact cb_tail_end cycle.
    cs = 1; addr = 3'd1; wr = 0; rd = 1;
    @(negedge clk); cs = 0; rd = 0;
    check_irq(1'b0, "C7 irq drops low for 1-cycle bubble after pop_done so PIC sees a rising edge");
    @(negedge clk);
    check_irq(1'b1, "C7 deferred head-move completion raises irq on the next cycle");
    sense_is(8'h28, "C7 head-move completion is reported");
    sense_is(8'h80, "C7 then nothing pending");
    wp[1] = 1'b0; present[1] = 1'b0;

  // ==== VERDICT ====
    if (fails != 0) $fatal(1, "TB_PC9821_FDC_SIS_ACCEPT_EVENT: FAIL (%0d)", fails);
    $display("TB_PC9821_FDC_SIS_ACCEPT_EVENT: PASS");
    $finish;
  end
endmodule
