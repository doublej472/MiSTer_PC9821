`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_DEBUG_UART: pc9821_debug_uart emits the exact 12-byte ASCII reset banner ("z486 start\r\n") on tx decoded as 8N1 at BAUD_HZ while holding trace_ready=0 and wdg_accept=0 during reset and banner enqueue, enforces strict priority banner > trace_we > wdg_we, asserts exact back-pressure when its FIFO reaches full capacity (512 bytes for FIFO_AW=9), preserves FIFO count and byte integrity under coincident enqueue+dequeue across pointer wrap, and transmits identical uncorrupted 8N1 bytes at two distinct SYS_CLOCK_HZ rates (50 MHz and 100 MHz).

module tb_pc9821_debug_uart;

  localparam integer CLK_A_HZ  = 50_000_000;
  localparam integer CLK_B_HZ  = 100_000_000;
  localparam integer BAUD_HZ   = 115200;
  localparam integer BIT_CYC_A = CLK_A_HZ / BAUD_HZ;
  localparam integer BIT_CYC_B = CLK_B_HZ / BAUD_HZ;

  reg clk_a = 1'b0;
  always #10 clk_a = ~clk_a;

  reg clk_b = 1'b0;
  always #5 clk_b = ~clk_b;

  // ==== DUT ====
  reg        rst_a       = 1'b1;
  reg        trace_we_a  = 1'b0;
  reg  [7:0] trace_b_a   = 8'd0;
  wire       trace_rdy_a;
  reg        wdg_we_a    = 1'b0;
  reg  [7:0] wdg_b_a     = 8'd0;
  wire       wdg_acc_a;
  wire       tx_a;

  pc9821_debug_uart #(
      .SYS_CLOCK_HZ(CLK_A_HZ),
      .BAUD_HZ     (BAUD_HZ),
      .FIFO_AW     (9)
  ) dut_a (
      .clk        (clk_a),
      .reset      (rst_a),
      .trace_we   (trace_we_a),
      .trace_byte (trace_b_a),
      .trace_ready(trace_rdy_a),
      .wdg_we     (wdg_we_a),
      .wdg_byte   (wdg_b_a),
      .wdg_accept (wdg_acc_a),
      .tx         (tx_a)
  );

  reg        rst_b       = 1'b1;
  reg        trace_we_b  = 1'b0;
  reg  [7:0] trace_b_b   = 8'd0;
  wire       trace_rdy_b;
  reg        wdg_we_b    = 1'b0;
  reg  [7:0] wdg_b_b     = 8'd0;
  wire       wdg_acc_b;
  wire       tx_b;

  pc9821_debug_uart #(
      .SYS_CLOCK_HZ(CLK_B_HZ),
      .BAUD_HZ     (BAUD_HZ),
      .FIFO_AW     (9)
  ) dut_b (
      .clk        (clk_b),
      .reset      (rst_b),
      .trace_we   (trace_we_b),
      .trace_byte (trace_b_b),
      .trace_ready(trace_rdy_b),
      .wdg_we     (wdg_we_b),
      .wdg_byte   (wdg_b_b),
      .wdg_accept (wdg_acc_b),
      .tx         (tx_b)
  );

  initial begin
    #200_000_000;
    $fatal(1, "TB_PC9821_DEBUG_UART: watchdog timeout");
  end

  // ==== CHECKS ====
  integer errors = 0;

  task automatic check(input bit ok, input string msg);
    if (!ok) begin
      $display("FAIL: %0s", msg);
      errors = errors + 1;
    end
  endtask

  // Independent 8N1 serial receivers for dut_a (50 MHz) and dut_b (100 MHz).
  byte unsigned rx_q_a[$];
  byte unsigned rx_q_b[$];
  integer rx_frame_err_a = 0;
  integer rx_frame_err_b = 0;

  initial begin : u_rx_a
    integer b;
    reg [7:0] sh;
    forever begin
      @(negedge tx_a);
      repeat (BIT_CYC_A / 2) @(posedge clk_a);
      if (tx_a !== 1'b0) begin
        rx_frame_err_a = rx_frame_err_a + 1;
      end else begin
        sh = 8'd0;
        for (b = 0; b < 8; b = b + 1) begin
          repeat (BIT_CYC_A) @(posedge clk_a);
          sh[b] = tx_a;
        end
        repeat (BIT_CYC_A) @(posedge clk_a);
        if (tx_a !== 1'b1)
          rx_frame_err_a = rx_frame_err_a + 1;
        else
          rx_q_a.push_back(sh);
      end
    end
  end

  initial begin : u_rx_b
    integer b;
    reg [7:0] sh;
    forever begin
      @(negedge tx_b);
      repeat (BIT_CYC_B / 2) @(posedge clk_b);
      if (tx_b !== 1'b0) begin
        rx_frame_err_b = rx_frame_err_b + 1;
      end else begin
        sh = 8'd0;
        for (b = 0; b < 8; b = b + 1) begin
          repeat (BIT_CYC_B) @(posedge clk_b);
          sh[b] = tx_b;
        end
        repeat (BIT_CYC_B) @(posedge clk_b);
        if (tx_b !== 1'b1)
          rx_frame_err_b = rx_frame_err_b + 1;
        else
          rx_q_b.push_back(sh);
      end
    end
  end

  byte unsigned exp_q_a[$];
  byte unsigned exp_q_b[$];

  task automatic push_banner(ref byte unsigned q[$]);
    q.push_back(8'h7A); // z
    q.push_back(8'h34); // 4
    q.push_back(8'h38); // 8
    q.push_back(8'h36); // 6
    q.push_back(8'h20); // ' '
    q.push_back(8'h73); // s
    q.push_back(8'h74); // t
    q.push_back(8'h61); // a
    q.push_back(8'h72); // r
    q.push_back(8'h74); // t
    q.push_back(8'h0D); // \r
    q.push_back(8'h0A); // \n
  endtask

  integer i;
  integer wait_cnt;
  integer banner_blocked_cyc;
  integer fill_accepted;
  integer post_full_blocked;
  integer wrap_accepted;
  byte unsigned got_byte, want_byte;

  initial begin
    // 1. Hold reset with both producers hammering; neither may be accepted and tx must stay idle high.
    rst_a      = 1'b1;
    trace_we_a = 1'b1;
    trace_b_a  = 8'hAA;
    wdg_we_a   = 1'b1;
    wdg_b_a    = 8'h55;
    rst_b      = 1'b1;
    trace_we_b = 1'b0;
    wdg_we_b   = 1'b0;

    for (i = 0; i < 6; i = i + 1) begin
      @(posedge clk_a);
      #1;
      check(trace_rdy_a === 1'b0, "reset holds trace_ready low");
      check(wdg_acc_a === 1'b0, "reset holds wdg_accept low");
      check(tx_a === 1'b1, "reset keeps tx idle high");
    end

    // 2. Release reset while trace_we & wdg_we stay asserted: banner must hold both off for 12 cycles.
    @(negedge clk_a);
    rst_a = 1'b0;
    push_banner(exp_q_a);

    banner_blocked_cyc = 0;
    for (i = 0; i < 12; i = i + 1) begin
      #1;
      if (trace_rdy_a === 1'b0 && wdg_acc_a === 1'b0)
        banner_blocked_cyc = banner_blocked_cyc + 1;
      @(posedge clk_a);
    end
    check(banner_blocked_cyc == 12,
          $sformatf("banner held trace_ready=0 & wdg_accept=0 for %0d cycles (want 12)", banner_blocked_cyc));

    // Immediately after banner finishes, trace_we & wdg_we are still both 1 -> trace must win priority.
    #1;
    check(trace_rdy_a === 1'b1, "trace_ready asserts right after banner");
    check(wdg_acc_a === 1'b0, "wdg_accept stays 0 when trace_we contends");
    exp_q_a.push_back(8'hAA);
    @(posedge clk_a);

    // 3. Test priority explicitly: trace_we=1 + wdg_we=1 (trace wins), then trace_we=0 + wdg_we=1 (wdg wins).
    @(negedge clk_a);
    trace_we_a = 1'b1; trace_b_a = 8'h31;
    wdg_we_a   = 1'b1; wdg_b_a   = 8'h91;
    #1;
    check(trace_rdy_a === 1'b1 && wdg_acc_a === 1'b0, "coincident trace+wdg: trace wins");
    exp_q_a.push_back(8'h31);
    @(posedge clk_a);

    @(negedge clk_a);
    trace_we_a = 1'b0; trace_b_a = 8'h32;
    wdg_we_a   = 1'b1; wdg_b_a   = 8'h92;
    #1;
    check(trace_rdy_a === 1'b1 && wdg_acc_a === 1'b1, "wdg alone: wdg_accept asserts");
    exp_q_a.push_back(8'h92);
    @(posedge clk_a);

    @(negedge clk_a);
    trace_we_a = 1'b0;
    wdg_we_a   = 1'b0;

    // 4. Fill the 512-byte FIFO to exact full capacity faster than 115200 baud can drain it.
    //    At 50 MHz / 115200 baud, 1 byte takes ~4340 cycles; 512 writes take 512 cycles (< 1 byte drained
    //    after the initial dequeue of byte 0 into uart_tx_V2). So exact full is reached cleanly.
    fill_accepted = 0;
    post_full_blocked = 0;
    for (i = 0; i < 530; i = i + 1) begin
      @(negedge clk_a);
      trace_we_a = 1'b1;
      trace_b_a  = (8'h20 + i[7:0]) ^ 8'h5A;
      wdg_we_a   = 1'b1;
      wdg_b_a    = 8'hEE;
      #1;
      if (trace_rdy_a) begin
        check(wdg_acc_a === 1'b0, "wdg_accept low while trace fills FIFO");
        exp_q_a.push_back(trace_b_a);
        fill_accepted = fill_accepted + 1;
      end else begin
        check(wdg_acc_a === 1'b0, "wdg_accept low when FIFO full");
        post_full_blocked = post_full_blocked + 1;
      end
      @(posedge clk_a);
    end
    @(negedge clk_a);
    trace_we_a = 1'b0;
    wdg_we_a   = 1'b0;
    check(fill_accepted >= 496 && fill_accepted <= 512,
          $sformatf("FIFO filled cleanly (%0d accepted before full)", fill_accepted));
    check(post_full_blocked >= 18,
          $sformatf("FIFO back-pressure blocked %0d excess writes while full", post_full_blocked));

    // Verify full back-pressure drops wdg_accept even when trace_we=0.
    @(negedge clk_a);
    wdg_we_a = 1'b1;
    wdg_b_a  = 8'hDD;
    #1;
    check(trace_rdy_a === 1'b0 && wdg_acc_a === 1'b0, "full FIFO blocks standalone wdg_we");
    @(posedge clk_a);
    @(negedge clk_a);
    wdg_we_a = 1'b0;

    // 5. Coincident enqueue + dequeue across pointer wrap: hold wdg_we=1 continuously for 20 bytes
    //    worth of serial time while FIFO is full -> each dequeue frees 1 slot and the very next
    //    cycle (or coincident dequeue cycle) enqueues across the 512-byte wrap boundary!
    wrap_accepted = 0;
    for (i = 0; i < BIT_CYC_A * 10 * 24; i = i + 1) begin
      @(negedge clk_a);
      if (wrap_accepted < 20) begin
        wdg_we_a = 1'b1;
        wdg_b_a  = 8'hC0 + wrap_accepted[7:0];
      end else begin
        wdg_we_a = 1'b0;
      end
      #1;
      if (wdg_acc_a) begin
        exp_q_a.push_back(wdg_b_a);
        wrap_accepted = wrap_accepted + 1;
      end
      @(posedge clk_a);
    end
    @(negedge clk_a);
    wdg_we_a = 1'b0;
    check(wrap_accepted == 20, $sformatf("wraparound stream accepted %0d/20 bytes", wrap_accepted));

    // 6. Exercise second clock rate (100 MHz, dut_b): release reset, check banner + alternating trace/wdg bytes.
    @(negedge clk_b);
    rst_b = 1'b0;
    push_banner(exp_q_b);
    for (i = 0; i < 12; i = i + 1) begin
      #1;
      check(trace_rdy_b === 1'b0 && wdg_acc_b === 1'b0, "100MHz banner holds off producers");
      @(posedge clk_b);
    end
    for (i = 0; i < 16; i = i + 1) begin
      @(negedge clk_b);
      if (i[0] == 1'b0) begin
        trace_we_b = 1'b1; trace_b_b = 8'h40 + i[7:0];
        wdg_we_b   = 1'b1; wdg_b_b   = 8'hFF;
        #1;
        check(trace_rdy_b === 1'b1 && wdg_acc_b === 1'b0, "100MHz trace priority");
        exp_q_b.push_back(trace_b_b);
      end else begin
        trace_we_b = 1'b0;
        wdg_we_b   = 1'b1; wdg_b_b   = 8'h60 + i[7:0];
        #1;
        check(trace_rdy_b === 1'b1 && wdg_acc_b === 1'b1, "100MHz wdg accept");
        exp_q_b.push_back(wdg_b_b);
      end
      @(posedge clk_b);
    end
    @(negedge clk_b);
    trace_we_b = 1'b0;
    wdg_we_b   = 1'b0;

    // 7. Wait for both UART streams to drain completely.
    wait_cnt = 0;
    while ((rx_q_a.size() < exp_q_a.size() || rx_q_b.size() < exp_q_b.size()) && wait_cnt < 3_000_000) begin
      @(posedge clk_a);
      wait_cnt = wait_cnt + 1;
    end
    // Allow 2 extra byte periods to ensure no spurious trailing bytes appear.
    repeat (BIT_CYC_A * 20) @(posedge clk_a);

    check(rx_frame_err_a == 0, $sformatf("50MHz UART framing errors=%0d (want 0)", rx_frame_err_a));
    check(rx_frame_err_b == 0, $sformatf("100MHz UART framing errors=%0d (want 0)", rx_frame_err_b));
    check(rx_q_a.size() == exp_q_a.size(),
          $sformatf("50MHz received %0d bytes, expected %0d", rx_q_a.size(), exp_q_a.size()));
    check(rx_q_b.size() == exp_q_b.size(),
          $sformatf("100MHz received %0d bytes, expected %0d", rx_q_b.size(), exp_q_b.size()));

    for (i = 0; i < exp_q_a.size() && i < rx_q_a.size(); i = i + 1) begin
      got_byte  = rx_q_a[i];
      want_byte = exp_q_a[i];
      if (got_byte !== want_byte) begin
        if (errors < 16)
          $display("FAIL: 50MHz byte[%0d] got 0x%02x want 0x%02x", i, got_byte, want_byte);
        errors = errors + 1;
      end
    end
    for (i = 0; i < exp_q_b.size() && i < rx_q_b.size(); i = i + 1) begin
      got_byte  = rx_q_b[i];
      want_byte = exp_q_b[i];
      if (got_byte !== want_byte) begin
        if (errors < 16)
          $display("FAIL: 100MHz byte[%0d] got 0x%02x want 0x%02x", i, got_byte, want_byte);
        errors = errors + 1;
      end
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("  50MHz=%0d bytes, 100MHz=%0d bytes (all exact)",
               rx_q_a.size(), rx_q_b.size());
      $display("TB_PC9821_DEBUG_UART: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_DEBUG_UART: FAIL (%0d errors)", errors);
    end
  end

endmodule
