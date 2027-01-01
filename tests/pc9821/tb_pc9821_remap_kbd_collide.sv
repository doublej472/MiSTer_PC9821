// ==== WHAT THIS PROVES ====
// TB_PC9821_REMAP_KBD_COLLIDE: pc9821_input_remap wired to pc9821_kbd strictly via public ports never asserts kbd_lut_restore simultaneously with kbd_lut_we or kbd_lut_clear when a .kmp ioctl_download starts on any cycle after kmp_reset_req (swept across delays including the exact cycle after do_restore), the newly written LUT entry takes effect on 0x41/0x43 and survives past a full 512-cycle restore window, a trailing kmp_wr_lut followed immediately by kmp_reset_req drains hi_pend cleanly before restoring defaults so default scan codes return on 0x41, and standalone pc9821_kbd handles lut_we preempting lut_restoring with zero latency plus back-to-back lut_we/lut_clear bursts interleaved with PS/2 key events and aux_valid/aux_ready handshakes (dropping aux_ready during ps_event and release sweep) with no dropped or duplicated scan codes.

`timescale 1ns/1ps
`default_nettype none

module tb_pc9821_remap_kbd_collide;
  localparam integer SYS_HZ = 100_000_000;

  reg clk;
  initial clk = 1'b0;
  always #5 clk = ~clk;

  reg reset = 1'b1;

  // ---- Pair 1: pc9821_input_remap + pc9821_kbd wired strictly via public ports ----
  reg  [2:0] ctrl_mode      = 3'd0;
  reg        kmp_reset_req  = 1'b0;
  reg        ioctl_download = 1'b0;
  reg [15:0] ioctl_index    = 16'd0;
  reg        ioctl_wr       = 1'b0;
  reg [26:0] ioctl_addr     = 27'd0;
  reg [15:0] ioctl_dout     = 16'd0;
  wire       ioctl_wait;

  reg [10:0] ps2_key = 11'd0;
  reg [13:0] joy1_dig_in = 14'd0;

  wire        kbd_lut_clear, kbd_lut_we, kbd_lut_restore;
  wire  [9:0] kbd_lut_waddr;
  wire  [7:0] kbd_lut_wdata;
  wire        kbd_chord_cfg_we, kbd_layer_set_we, kbd_layer_set_val;
  wire  [9:0] kbd_chord_mod;
  wire  [8:0] kbd_chord_key;
  wire        kbd_aux_layer_tog, kbd_aux_layer_hold;
  wire        kbd_aux_valid, kbd_aux_pressed, kbd_aux_ready;
  wire  [6:0] kbd_aux_code;
  wire        kbd_virt_valid, kbd_virt_pressed;
  wire  [6:0] kbd_virt_code;
  wire        kbd_layer_active;
  /* verilator lint_off UNUSEDSIGNAL */
  wire        kbd_layer_toast_stb, kbd_layer_toast_val;
  wire        shift_toast_mode, kmp_toast_stb, kmp_toast_reset;
  wire [13:0] joy1_dig_out, joy2_dig_out;
  wire [15:0] joy1_ana_out, joy2_ana_out;
  wire [24:0] ps2_mouse_out;
  wire  [2:0] kbd_led;
  wire  [7:0] d_ev, d_del, d_rd, d_wc, d_ld, d_c0, d_c1;
  wire        d_rts, d_rx;
  /* verilator lint_on UNUSEDSIGNAL */

  reg        kbd_cs = 1'b0, kbd_a0 = 1'b0, kbd_wr = 1'b0, kbd_rd = 1'b0;
  reg  [7:0] kbd_din = 8'd0;
  wire [7:0] kbd_dout;
  wire       kbd_irq;

  // ---- Instance 2: standalone pc9821_kbd for direct public-port handshake & LUT tests ----
  reg        d2_cs = 1'b0, d2_a0 = 1'b0, d2_wr = 1'b0, d2_rd = 1'b0;
  reg  [7:0] d2_din = 8'd0;
  wire [7:0] d2_dout;
  wire       d2_irq;
  reg [10:0] d2_ps2_key = 11'd0;
  reg        d2_lut_clear = 1'b0, d2_lut_we = 1'b0, d2_lut_restore = 1'b0;
  reg  [9:0] d2_lut_waddr = 10'd0;
  reg  [7:0] d2_lut_wdata = 8'd0;
  reg        d2_aux_valid = 1'b0, d2_aux_pressed = 1'b0;
  reg  [6:0] d2_aux_code = 7'd0;
  wire       d2_aux_ready;
  /* verilator lint_off UNUSEDSIGNAL */
  wire       d2_virt_valid, d2_virt_pressed, d2_layer_active;
  wire [6:0] d2_virt_code;
  wire       d2_toast_stb, d2_toast_val;
  wire [2:0] d2_led;
  wire [7:0] d2_ev, d2_del, d2_rdc, d2_wc, d2_ld, d2_c0, d2_c1;
  wire       d2_rts, d2_rx;
  /* verilator lint_on UNUSEDSIGNAL */

  // ==== DUT ====
  pc9821_input_remap #(
      .SYS_CLOCK_HZ  (SYS_HZ),
      .IOCTL_INDEX   (16'd1),
      .MOUSE_TICK_DIV(32'd20)
  ) remap (
      .clk               (clk),
      .reset             (reset),
      .ctrl_mode         (ctrl_mode),
      .osd_mouse_speed   (2'd0),
      .kmp_reset_req     (kmp_reset_req),
      .ioctl_download    (ioctl_download),
      .ioctl_index       (ioctl_index),
      .ioctl_wr          (ioctl_wr),
      .ioctl_addr        (ioctl_addr),
      .ioctl_dout        (ioctl_dout),
      .ioctl_wait        (ioctl_wait),
      .joy1_dig_in       (joy1_dig_in),
      .joy2_dig_in       (14'd0),
      .joy3_dig_in       (14'd0),
      .joy4_dig_in       (14'd0),
      .joy1_ana_in       (16'd0),
      .joy2_ana_in       (16'd0),
      .joy3_ana_in       (16'd0),
      .joy4_ana_in       (16'd0),
      .ps2_mouse_in      (25'd0),
      .ps2_mouse_ext_in  (16'd0),
      .kbd_virt_valid    (kbd_virt_valid),
      .kbd_virt_pressed  (kbd_virt_pressed),
      .kbd_virt_code     (kbd_virt_code),
      .kbd_layer_active  (kbd_layer_active),
      .kbd_lut_clear     (kbd_lut_clear),
      .kbd_lut_we        (kbd_lut_we),
      .kbd_lut_waddr     (kbd_lut_waddr),
      .kbd_lut_wdata     (kbd_lut_wdata),
      .kbd_lut_restore   (kbd_lut_restore),
      .kbd_chord_cfg_we  (kbd_chord_cfg_we),
      .kbd_chord_mod     (kbd_chord_mod),
      .kbd_chord_key     (kbd_chord_key),
      .kbd_layer_set_we  (kbd_layer_set_we),
      .kbd_layer_set_val (kbd_layer_set_val),
      .kbd_aux_layer_tog (kbd_aux_layer_tog),
      .kbd_aux_layer_hold(kbd_aux_layer_hold),
      .kbd_aux_valid     (kbd_aux_valid),
      .kbd_aux_pressed   (kbd_aux_pressed),
      .kbd_aux_code      (kbd_aux_code),
      .kbd_aux_ready     (kbd_aux_ready),
      .joy1_dig_out      (joy1_dig_out),
      .joy2_dig_out      (joy2_dig_out),
      .joy1_ana_out      (joy1_ana_out),
      .joy2_ana_out      (joy2_ana_out),
      .ps2_mouse_out     (ps2_mouse_out),
      .shift_toast_mode  (shift_toast_mode),
      .kmp_toast_stb     (kmp_toast_stb),
      .kmp_toast_reset   (kmp_toast_reset)
  );

  pc9821_kbd #(
      .SYS_CLOCK_HZ    (SYS_HZ),
      .XFER_TICK_CYCLES(26'd4),
      .REPEAT_DELAY    (26'd50000),
      .REPEAT_INTERVAL (26'd10000),
      .TX_BUSY_CYCLES  (16'd2)
  ) kbd (
      .clk             (clk),
      .rst_n           (!reset),
      .cs              (kbd_cs),
      .a0              (kbd_a0),
      .wr              (kbd_wr),
      .rd              (kbd_rd),
      .din             (kbd_din),
      .dout            (kbd_dout),
      .irq             (kbd_irq),
      .ps2_key         (ps2_key),
      .chord_cfg_we    (kbd_chord_cfg_we),
      .chord_mod_in    (kbd_chord_mod),
      .chord_key_in    (kbd_chord_key),
      .layer_set_we    (kbd_layer_set_we),
      .layer_set_val   (kbd_layer_set_val),
      .aux_layer_tog   (kbd_aux_layer_tog),
      .aux_layer_hold  (kbd_aux_layer_hold),
      .lut_clear       (kbd_lut_clear),
      .lut_we          (kbd_lut_we),
      .lut_waddr       (kbd_lut_waddr),
      .lut_wdata       (kbd_lut_wdata),
      .lut_restore     (kbd_lut_restore),
      .aux_valid       (kbd_aux_valid),
      .aux_pressed     (kbd_aux_pressed),
      .aux_code        (kbd_aux_code),
      .aux_ready       (kbd_aux_ready),
      .virt_valid      (kbd_virt_valid),
      .virt_pressed    (kbd_virt_pressed),
      .virt_code       (kbd_virt_code),
      .layer_active_out(kbd_layer_active),
      .layer_toast_stb (kbd_layer_toast_stb),
      .layer_toast_val (kbd_layer_toast_val),
      .led_status      (kbd_led),
      .dbg_events      (d_ev),
      .dbg_delivered   (d_del),
      .dbg_rd_data     (d_rd),
      .dbg_wr_ctrl     (d_wc),
      .dbg_rts         (d_rts),
      .dbg_rx_en       (d_rx),
      .dbg_last_del    (d_ld),
      .dbg_ctrl0       (d_c0),
      .dbg_ctrl1       (d_c1)
  );

  pc9821_kbd #(
      .SYS_CLOCK_HZ    (SYS_HZ),
      .XFER_TICK_CYCLES(26'd4),
      .REPEAT_DELAY    (26'd50000),
      .REPEAT_INTERVAL (26'd10000),
      .TX_BUSY_CYCLES  (16'd2)
  ) kbd_direct (
      .clk             (clk),
      .rst_n           (!reset),
      .cs              (d2_cs),
      .a0              (d2_a0),
      .wr              (d2_wr),
      .rd              (d2_rd),
      .din             (d2_din),
      .dout            (d2_dout),
      .irq             (d2_irq),
      .ps2_key         (d2_ps2_key),
      .chord_cfg_we    (1'b0),
      .chord_mod_in    (10'd0),
      .chord_key_in    (9'd0),
      .layer_set_we    (1'b0),
      .layer_set_val   (1'b0),
      .aux_layer_tog   (1'b0),
      .aux_layer_hold  (1'b0),
      .lut_clear       (d2_lut_clear),
      .lut_we          (d2_lut_we),
      .lut_waddr       (d2_lut_waddr),
      .lut_wdata       (d2_lut_wdata),
      .lut_restore     (d2_lut_restore),
      .aux_valid       (d2_aux_valid),
      .aux_pressed     (d2_aux_pressed),
      .aux_code        (d2_aux_code),
      .aux_ready       (d2_aux_ready),
      .virt_valid      (d2_virt_valid),
      .virt_pressed    (d2_virt_pressed),
      .virt_code       (d2_virt_code),
      .layer_active_out(d2_layer_active),
      .layer_toast_stb (d2_toast_stb),
      .layer_toast_val (d2_toast_val),
      .led_status      (d2_led),
      .dbg_events      (d2_ev),
      .dbg_delivered   (d2_del),
      .dbg_rd_data     (d2_rdc),
      .dbg_wr_ctrl     (d2_wc),
      .dbg_rts         (d2_rts),
      .dbg_rx_en       (d2_rx),
      .dbg_last_del    (d2_ld),
      .dbg_ctrl0       (d2_c0),
      .dbg_ctrl1       (d2_c1)
  );

  integer errors = 0;

  task automatic fail(input string msg);
    begin
      $display("FAIL: %s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

  // Continuous black-box mutual-exclusion monitor on remap -> kbd public LUT control ports.
  always @(posedge clk) begin
    if (!reset && kbd_lut_restore && (kbd_lut_we || kbd_lut_clear)) begin
      fail($sformatf("LUT collision on remap->kbd public ports: restore=%b we=%b clear=%b",
                     kbd_lut_restore, kbd_lut_we, kbd_lut_clear));
    end
  end

  // ---- Helpers for Pair 1 (remap + kbd) ----
  task automatic kbd_write(input a0_v, input [7:0] d);
    begin
      @(negedge clk);
      kbd_a0 = a0_v; kbd_din = d; kbd_cs = 1'b1; kbd_wr = 1'b1;
      @(posedge clk);
      @(negedge clk);
      kbd_cs = 1'b0; kbd_wr = 1'b0;
    end
  endtask

  task automatic kbd_init();
    begin
      kbd_write(1'b1, 8'h5E);
      kbd_write(1'b1, 8'h05);
      repeat (6) @(posedge clk);
    end
  endtask

  task automatic kbd_expect(input [7:0] want, input string ctx);
    integer t;
    reg [7:0] got, st;
    begin
      t = 0;
      while (!kbd_irq && t < 400) begin
        @(posedge clk);
        t = t + 1;
      end
      if (!kbd_irq) begin
        fail($sformatf("%s: no kbd IRQ, wanted 0x%02x", ctx, want));
      end else begin
        // Check status port 0x43 RXRDY bit 1 before reading data port 0x41.
        @(negedge clk);
        kbd_a0 = 1'b1; kbd_cs = 1'b1; kbd_rd = 1'b1;
        #1 st = kbd_dout;
        @(posedge clk);
        @(negedge clk);
        kbd_cs = 1'b0; kbd_rd = 1'b0;
        if (!st[1])
          fail($sformatf("%s: port 0x43 RXRDY=0 while IRQ asserted (status=0x%02x)", ctx, st));

        @(negedge clk);
        kbd_a0 = 1'b0; kbd_cs = 1'b1; kbd_rd = 1'b1;
        #1 got = kbd_dout;
        @(posedge clk);
        @(negedge clk);
        kbd_cs = 1'b0; kbd_rd = 1'b0;
        if (got !== want)
          fail($sformatf("%s: port 0x41 byte 0x%02x, want 0x%02x", ctx, got, want));
      end
    end
  endtask

  task automatic kbd_expect_silent(input integer cyc, input string ctx);
    integer i;
    begin
      for (i = 0; i < cyc; i = i + 1) begin
        @(posedge clk);
        if (kbd_irq) begin
          @(negedge clk);
          kbd_a0 = 1'b0; kbd_cs = 1'b1; kbd_rd = 1'b1;
          #1 fail($sformatf("%s: unexpected kbd byte 0x%02x", ctx, kbd_dout));
          @(posedge clk);
          @(negedge clk);
          kbd_cs = 1'b0; kbd_rd = 1'b0;
        end
      end
    end
  endtask

  task automatic send_ps2(input pressed, input ext, input [7:0] set2);
    begin
      @(negedge clk);
      ps2_key = {~ps2_key[10], pressed, ext, set2};
      @(posedge clk);
    end
  endtask

  // ---- Helpers for Instance 2 (kbd_direct) ----
  task automatic d2_write(input a0_v, input [7:0] d);
    begin
      @(negedge clk);
      d2_a0 = a0_v; d2_din = d; d2_cs = 1'b1; d2_wr = 1'b1;
      @(posedge clk);
      @(negedge clk);
      d2_cs = 1'b0; d2_wr = 1'b0;
    end
  endtask

  task automatic d2_init();
    begin
      d2_write(1'b1, 8'h5E);
      d2_write(1'b1, 8'h05);
      repeat (6) @(posedge clk);
    end
  endtask

  task automatic d2_expect(input [7:0] want, input string ctx);
    integer t;
    reg [7:0] got;
    begin
      t = 0;
      while (!d2_irq && t < 400) begin
        @(posedge clk);
        t = t + 1;
      end
      if (!d2_irq) begin
        fail($sformatf("%s: no d2 IRQ, wanted 0x%02x", ctx, want));
      end else begin
        @(negedge clk);
        d2_a0 = 1'b0; d2_cs = 1'b1; d2_rd = 1'b1;
        #1 got = d2_dout;
        @(posedge clk);
        @(negedge clk);
        d2_cs = 1'b0; d2_rd = 1'b0;
        if (got !== want)
          fail($sformatf("%s: d2 port 0x41 byte 0x%02x, want 0x%02x", ctx, got, want));
      end
    end
  endtask

  task automatic d2_expect_silent(input integer cyc, input string ctx);
    integer i;
    begin
      for (i = 0; i < cyc; i = i + 1) begin
        @(posedge clk);
        if (d2_irq) begin
          @(negedge clk);
          d2_a0 = 1'b0; d2_cs = 1'b1; d2_rd = 1'b1;
          #1 fail($sformatf("%s: unexpected d2 byte 0x%02x", ctx, d2_dout));
          @(posedge clk);
          @(negedge clk);
          d2_cs = 1'b0; d2_rd = 1'b0;
        end
      end
    end
  endtask

  task automatic d2_send_ps2(input pressed, input ext, input [7:0] set2);
    begin
      @(negedge clk);
      d2_ps2_key = {~d2_ps2_key[10], pressed, ext, set2};
      @(posedge clk);
    end
  endtask

  integer d, w, seen_not_ready, cyc_i;

  // ==== CHECKS ====
  initial begin
    repeat (6) @(posedge clk);
    reset = 1'b0;
    kbd_init();
    d2_init();
    repeat (100) @(posedge clk);

    // =========================================================================
    // TEST 1 (fail-first): Sweep kmp_reset_req -> .kmp ioctl_download delay 0..10
    // starting immediately with ioctl_wr=1 at ioctl_addr=0 (low=0x000, high=0x001).
    // Delay d=2 lands on the exact cycle after do_restore when lut_restore_r=1.
    // Pre-fix: kbd_lut_restore && (kbd_lut_we || kbd_lut_clear) collides and trips
    // pc9821_kbd's $fatal. Post-fix: kbd_lut_restore is gated by !kmp_sel, and the
    // newly written LUT byte at 0x001 (Set-2 F9 -> 0x21) survives past 520 cycles.
    // =========================================================================
    for (d = 0; d <= 10; d = d + 1) begin
      // Trigger kmp_reset_req rising edge
      @(negedge clk);
      kmp_reset_req = 1'b1;
      @(posedge clk);
      @(negedge clk);
      kmp_reset_req = 1'b0;

      // Wait d cycles before starting .kmp download with immediate ioctl_wr=1 at addr 0.
      if (d > 0) repeat (d) @(posedge clk);

      @(negedge clk);
      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      ioctl_wr       = 1'b1;
      ioctl_addr     = 27'd0;
      ioctl_dout     = {8'h21, 8'hFF}; // 0x001 (Set-2 F9, default 0x6A) -> 0x21 ('G')
      @(posedge clk);
      @(negedge clk);
      ioctl_wr       = 1'b0;
      // Wait for hi_pend write of byte 0x001 to complete cleanly.
      @(posedge clk);
      @(posedge clk);
      @(negedge clk);
      ioctl_download = 1'b0;

      // Wait > 512 cycles to ensure no spurious lut_restoring overwrote byte 0x001.
      repeat (540) @(posedge clk);

      // Verify newly written LUT byte at 0x001 takes effect on port 0x41/0x43.
      send_ps2(1'b1, 1'b0, 8'h01);
      kbd_expect(8'h21, $sformatf("Test1a(d=%0d): Set-2 0x01 make -> remapped 0x21", d));
      send_ps2(1'b0, 1'b0, 8'h01);
      kbd_expect(8'hA1, $sformatf("Test1a(d=%0d): Set-2 0x01 break -> remapped 0xA1", d));
      kbd_expect_silent(20, $sformatf("Test1a(d=%0d): silence after break", d));
    end

    // TEST 1b: Same collision sweep with ioctl_wr=0 on kmp_dl_start cycle (pure
    // kbd_lut_restore vs kbd_lut_clear collision), followed by writing 0x01C ('A') -> 0x22.
    for (d = 0; d <= 5; d = d + 1) begin
      @(negedge clk);
      kmp_reset_req = 1'b1;
      @(posedge clk);
      @(negedge clk);
      kmp_reset_req = 1'b0;

      if (d > 0) repeat (d) @(posedge clk);

      @(negedge clk);
      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      ioctl_wr       = 1'b0;
      @(posedge clk);
      // Now write 0x01C ('A', default 0x1D) -> 0x22 ('H')
      @(negedge clk);
      ioctl_addr     = 27'h01C;
      ioctl_dout     = {8'h11, 8'h22};
      ioctl_wr       = 1'b1;
      @(posedge clk);
      @(negedge clk);
      ioctl_wr       = 1'b0;
      @(posedge clk);
      @(posedge clk);
      @(negedge clk);
      ioctl_download = 1'b0;

      repeat (540) @(posedge clk);

      send_ps2(1'b1, 1'b0, 8'h1C);
      kbd_expect(8'h22, $sformatf("Test1b(d=%0d): Set-2 0x1C make -> remapped 0x22", d));
      send_ps2(1'b0, 1'b0, 8'h1C);
      kbd_expect(8'hA2, $sformatf("Test1b(d=%0d): Set-2 0x1C break -> remapped 0xA2", d));
      kbd_expect_silent(20, $sformatf("Test1b(d=%0d): silence after break", d));
    end

    // TEST 1c: Delayed do_restore caused by a held controller key (sent_cnt > 0).
    // Hold JOY1 Start (Keypad preset -> RETURN 0x1C), pulse kmp_reset_req, then sweep
    // starting a .kmp download while the drain completes and do_restore fires.
    ctrl_mode = 3'd1; // Keypad preset
    repeat (100) @(posedge clk);
    for (d = 0; d <= 100; d = d + 10) begin
      joy1_dig_in = 14'b00_1000_0000_0000; // Start -> RETURN (0x1C)
      kbd_expect(8'h1C, $sformatf("Test1c(d=%0d): Start make", d));

      @(negedge clk);
      kmp_reset_req = 1'b1;
      @(posedge clk);
      @(negedge clk);
      kmp_reset_req = 1'b0;

      // Wait d cycles (during or after held-key drain), then launch .kmp download with ioctl_wr=1.
      if (d > 0) repeat (d) @(posedge clk);

      @(negedge clk);
      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      ioctl_wr       = 1'b1;
      ioctl_addr     = 27'd0;
      ioctl_dout     = {8'h24, 8'hFF}; // 0x001 -> 0x24 ('K')
      @(posedge clk);
      @(negedge clk);
      ioctl_wr       = 1'b0;
      @(posedge clk);
      @(posedge clk);
      @(negedge clk);
      ioctl_download = 1'b0;
      joy1_dig_in    = 14'd0;

      // Drain any pending Start break (0x9C) from the drain/release sweep.
      repeat (200) begin
        @(posedge clk);
        if (kbd_irq) begin
          @(negedge clk);
          kbd_a0 = 1'b0; kbd_cs = 1'b1; kbd_rd = 1'b1;
          #1 if (kbd_dout !== 8'h9C)
            fail($sformatf("Test1c(d=%0d): unexpected drain byte 0x%02x (want 0x9C)", d, kbd_dout));
          @(posedge clk);
          @(negedge clk);
          kbd_cs = 1'b0; kbd_rd = 1'b0;
        end
      end
      repeat (540) @(posedge clk);

      send_ps2(1'b1, 1'b0, 8'h01);
      kbd_expect(8'h24, $sformatf("Test1c(d=%0d): Set-2 0x01 -> remapped 0x24", d));
      send_ps2(1'b0, 1'b0, 8'h01);
      kbd_expect(8'hA4, $sformatf("Test1c(d=%0d): Set-2 0x01 break -> 0xA4", d));
    end
    ctrl_mode = 3'd0;
    repeat (100) @(posedge clk);

    // =========================================================================
    // TEST 4: Trailing kmp_wr_lut followed immediately by kmp_reset_req drains
    // hi_pend before restoring default keymap (both low byte 0x01C 'A' and high
    // byte 0x01D 'W' must return their default PC-98 scan codes 0x1D and 0x11).
    // Sweep gap 0..2 cycles between ioctl_download drop and kmp_reset_req rise.
    // =========================================================================
    for (d = 0; d <= 2; d = d + 1) begin
      @(negedge clk);
      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      ioctl_wr       = 1'b0;
      @(posedge clk);

      // Write trailing LUT word at 0x01C: low 0x01C ('A'->0x26), high 0x01D ('W'->0x27)
      @(negedge clk);
      ioctl_addr     = 27'h01C;
      ioctl_dout     = {8'h27, 8'h26};
      ioctl_wr       = 1'b1;
      @(posedge clk);

      // Immediately end download on the next cycle while hi_pend is active!
      @(negedge clk);
      ioctl_wr       = 1'b0;
      ioctl_download = 1'b0;
      if (d == 0) kmp_reset_req = 1'b1;
      @(posedge clk);
      if (d == 0) begin
        @(negedge clk);
        kmp_reset_req = 1'b0;
      end else begin
        if (d > 1) repeat (d - 1) @(posedge clk);
        @(negedge clk);
        kmp_reset_req = 1'b1;
        @(posedge clk);
        @(negedge clk);
        kmp_reset_req = 1'b0;
      end

      // Wait for full 512-cycle LUT + 80-cycle src restore.
      repeat (640) @(posedge clk);

      // Both low byte (0x1C -> default 0x1D) and high byte (0x1D -> default 0x11) must be restored!
      send_ps2(1'b1, 1'b0, 8'h1C);
      kbd_expect(8'h1D, $sformatf("Test4(d=%0d): restored 'A' low byte -> default 0x1D", d));
      send_ps2(1'b0, 1'b0, 8'h1C);
      kbd_expect(8'h9D, $sformatf("Test4(d=%0d): restored 'A' break -> 0x9D", d));

      send_ps2(1'b1, 1'b0, 8'h1D);
      kbd_expect(8'h11, $sformatf("Test4(d=%0d): restored 'W' high byte -> default 0x11", d));
      send_ps2(1'b0, 1'b0, 8'h1D);
      kbd_expect(8'h91, $sformatf("Test4(d=%0d): restored 'W' break -> 0x91", d));
      kbd_expect_silent(20, $sformatf("Test4(d=%0d): silence after restore checks", d));
    end

    // =========================================================================
    // TEST 5 (A1.2): Standalone pc9821_kbd public-port contract tests:
    //   5a. lut_we preempts active lut_restoring with zero latency.
    //   5b. lut_clear release sweep drops aux_ready while active; aux_valid held
    //       across sweep completes cleanly with no dropped/duplicated scan codes.
    //   5c. Coincident ps_event drops aux_ready for that cycle; both PS/2 key and
    //       aux key arrive in order with no drops or duplicates.
    //   5d. Back-to-back lut_we bursts interleaved with PS/2 + aux events.
    // =========================================================================

    // 5a: Pulse lut_restore=1 for 1 cycle, then on the very next cycle assert lut_we=1
    //     to preempt lut_restoring (writing 0x01B 'S' -> 0x25 'L').
    @(negedge clk);
    d2_lut_restore = 1'b1;
    @(posedge clk);
    @(negedge clk);
    d2_lut_restore = 1'b0;
    d2_lut_we      = 1'b1;
    d2_lut_waddr   = 10'h01B;
    d2_lut_wdata   = 8'h25;
    @(posedge clk);
    @(negedge clk);
    d2_lut_we      = 1'b0;
    // Wait > 512 cycles: if lut_restoring had not been preempted, 0x01B would revert to 0x1E.
    repeat (540) @(posedge clk);
    d2_send_ps2(1'b1, 1'b0, 8'h1B);
    d2_expect(8'h25, "Test5a: lut_we preempted lut_restoring (0x1B -> 0x25)");
    d2_send_ps2(1'b0, 1'b0, 8'h1B);
    d2_expect(8'hA5, "Test5a: 0x1B break -> 0xA5");
    d2_expect_silent(20, "Test5a: silence");

    // 5b: Hold PS/2 'A' (0x1C -> 0x1D), then pulse lut_clear while presenting aux_valid
    //     for 'F' (0x20). Verify aux_ready drops during release sweep, then completes.
    d2_send_ps2(1'b1, 1'b0, 8'h1C);
    d2_expect(8'h1D, "Test5b: PS/2 'A' make before lut_clear");

    @(negedge clk);
    d2_lut_clear   = 1'b1;
    @(posedge clk);
    @(negedge clk);
    d2_lut_clear   = 1'b0;
    d2_aux_valid   = 1'b1;
    d2_aux_pressed = 1'b1;
    d2_aux_code    = 7'h20; // 'F'

    seen_not_ready = 0;
    w = 0;
    while (w < 400) begin
      @(posedge clk);
      if (!d2_aux_ready) begin
        seen_not_ready = seen_not_ready + 1;
      end else begin
        // Handshake accepted on this posedge!
        @(negedge clk);
        d2_aux_valid = 1'b0;
        w = 400;
      end
      w = w + 1;
    end
    if (d2_aux_valid) fail("Test5b: aux_ready never returned after lut_clear release sweep");
    if (seen_not_ready < 128)
      fail($sformatf("Test5b: expected aux_ready low across 128-entry release sweep, saw %0d cycles", seen_not_ready));

    // Must receive release-sweep break for 'A' (0x9D) AND aux make for 'F' (0x20).
    d2_expect(8'h9D, "Test5b: release sweep emitted break for held 'A' (0x9D)");
    d2_expect(8'h20, "Test5b: aux make 'F' (0x20) delivered after release sweep");
    d2_expect_silent(20, "Test5b: no duplicate after release sweep + aux make");

    // Release aux 'F' and physical PS/2 'A' (PS/2 'A' was already cleared by epoch bump -> silent).
    @(negedge clk);
    d2_aux_valid   = 1'b1;
    d2_aux_pressed = 1'b0;
    d2_aux_code    = 7'h20;
    w = 0;
    while (!d2_aux_ready && w < 40) begin @(posedge clk); w = w + 1; end
    @(posedge clk);
    @(negedge clk);
    d2_aux_valid   = 1'b0;
    d2_expect(8'hA0, "Test5b: aux 'F' break (0xA0)");
    d2_send_ps2(1'b0, 1'b0, 8'h1C); // physical release after lut_clear must NOT emit stray break
    d2_expect_silent(30, "Test5b: physical 'A' break after lut_clear is silent");

    // 5c: Coincident ps_event + aux_valid: toggle PS/2 'D' (0x23 -> 0x1F) on cycle T,
    //     assert aux_valid ('G' = 0x21) on cycle T+1 (the exact ps_event cycle).
    //     Verify aux_ready drops to 0 on ps_event cycle and accepts on T+2, delivering both.
    @(negedge clk);
    d2_ps2_key = {~d2_ps2_key[10], 1'b1, 1'b0, 8'h23}; // 'D' make -> ps_event fires next cycle
    @(posedge clk);
    @(negedge clk);
    d2_aux_valid   = 1'b1;
    d2_aux_pressed = 1'b1;
    d2_aux_code    = 7'h21; // 'G'
    #1;
    if (d2_aux_ready !== 1'b0)
      fail("Test5c: aux_ready did not drop to 0 during coincident ps_event cycle");
    @(posedge clk); // ps_event consumes this cycle; aux must NOT be taken yet
    @(negedge clk);
    #1;
    if (d2_aux_ready !== 1'b1)
      fail("Test5c: aux_ready did not return to 1 on cycle after ps_event");
    @(posedge clk); // aux accepted on this cycle
    @(negedge clk);
    d2_aux_valid = 1'b0;

    d2_expect(8'h1F, "Test5c: PS/2 'D' make (0x1F) arrived first");
    d2_expect(8'h21, "Test5c: aux 'G' make (0x21) arrived second with no drop");
    d2_expect_silent(20, "Test5c: no duplicate on coincident ps_event + aux_valid");

    // Cleanly break both 'D' and 'G'
    d2_send_ps2(1'b0, 1'b0, 8'h23);
    d2_expect(8'h9F, "Test5c: PS/2 'D' break (0x9F)");
    @(negedge clk);
    d2_aux_valid   = 1'b1;
    d2_aux_pressed = 1'b0;
    d2_aux_code    = 7'h21;
    @(posedge clk);
    @(negedge clk);
    d2_aux_valid   = 1'b0;
    d2_expect(8'hA1, "Test5c: aux 'G' break (0xA1)");
    d2_expect_silent(20, "Test5c: silence after breaks");

    // 5d: Back-to-back lut_we burst (8 consecutive writes) interleaved with PS/2 + aux events.
    for (cyc_i = 0; cyc_i < 8; cyc_i = cyc_i + 1) begin
      @(negedge clk);
      d2_lut_we    = 1'b1;
      d2_lut_waddr = 10'h030 + cyc_i[9:0]; // Set-2 0x30..0x37 -> PC-98 0x01..0x08
      d2_lut_wdata = 8'h01 + cyc_i[7:0];
      if (cyc_i == 2) begin
        d2_ps2_key = {~d2_ps2_key[10], 1'b1, 1'b0, 8'h1C}; // 'A' make (0x1D)
      end
      if (cyc_i == 4) begin
        d2_aux_valid   = 1'b1;
        d2_aux_pressed = 1'b1;
        d2_aux_code    = 7'h22; // 'H'
      end else begin
        d2_aux_valid   = 1'b0;
      end
      @(posedge clk);
    end
    @(negedge clk);
    d2_lut_we    = 1'b0;
    d2_aux_valid = 1'b0;

    d2_expect(8'h1D, "Test5d: PS/2 'A' make during lut_we burst");
    d2_expect(8'h22, "Test5d: aux 'H' make during lut_we burst");
    // Verify newly written LUT entry 0x35 -> 0x06 took effect cleanly.
    d2_send_ps2(1'b1, 1'b0, 8'h35);
    d2_expect(8'h06, "Test5d: LUT burst entry 0x35 -> 0x06 make");
    d2_send_ps2(1'b0, 1'b0, 8'h35);
    d2_expect(8'h86, "Test5d: LUT burst entry 0x35 -> 0x06 break");
    // Release 'A' and aux 'H'
    d2_send_ps2(1'b0, 1'b0, 8'h1C);
    d2_expect(8'h9D, "Test5d: PS/2 'A' break");
    @(negedge clk);
    d2_aux_valid   = 1'b1;
    d2_aux_pressed = 1'b0;
    d2_aux_code    = 7'h22;
    @(posedge clk);
    @(negedge clk);
    d2_aux_valid   = 1'b0;
    d2_expect(8'hA2, "Test5d: aux 'H' break");
    d2_expect_silent(20, "Test5d: silence at end");

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_REMAP_KBD_COLLIDE: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_REMAP_KBD_COLLIDE: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_REMAP_KBD_COLLIDE: TIMEOUT");
  end

endmodule

`default_nettype wire
