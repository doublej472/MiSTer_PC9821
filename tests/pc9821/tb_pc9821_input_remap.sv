// ==== WHAT THIS PROVES ====
// TB_PC9821_INPUT_REMAP: pc9821_input_remap wired with the real pc9821_kbd, pc9821_mouse and pc9821_gameport passes Joypad/Keypad/Arrows/Mouse defaults through with clean held-key drain on mode switch, drives the built-in Right Ctrl + / Shift numpad layer with OSD toast strobes and clean release on the pressed layer across arbitrary keys, loads 1280-byte 2-layer .kmp remaps via ioctl_index 1 for PS/2, four controllers (JOY1..JOY4, including 2P simultaneous keys and Game Port 1/2), mouse buttons/B4/B5/wheel/motion-remap, synthetic mouse movement targets, configurable chord and TOGGLE_SHIFT/HOLD_SHIFT from keyboard or controller, persists across guest reset, and restores defaults on kmp_reset_req.

`timescale 1ns/1ps
`default_nettype none

module tb_pc9821_input_remap;
  localparam integer SYS_HZ = 100_000_000;

  reg clk;
  initial clk = 1'b0;
  always #5 clk = ~clk;

  reg reset = 1'b1;

  // OSD controls
  reg  [2:0] ctrl_mode       = 3'd0;
  reg  [1:0] osd_mouse_speed = 2'd0;
  reg        kmp_reset_req   = 1'b0;

  // ioctl stream
  reg        ioctl_download = 1'b0;
  reg [15:0] ioctl_index    = 16'd0;
  reg        ioctl_wr       = 1'b0;
  reg [26:0] ioctl_addr     = 27'd0;
  reg [15:0] ioctl_dout     = 16'd0;
  wire       ioctl_wait;

  // Physical inputs
  reg [10:0] ps2_key          = 11'd0;
  reg [13:0] joy1_dig_in      = 14'd0;
  reg [13:0] joy2_dig_in      = 14'd0;
  reg [13:0] joy3_dig_in      = 14'd0;
  reg [13:0] joy4_dig_in      = 14'd0;
  reg [15:0] joy1_ana_in      = 16'd0;
  reg [15:0] joy2_ana_in      = 16'd0;
  reg [15:0] joy3_ana_in      = 16'd0;
  reg [15:0] joy4_ana_in      = 16'd0;
  reg [24:0] ps2_mouse_in     = 25'd0;
  reg [15:0] ps2_mouse_ext_in = 16'd0;

  // Interconnect
  wire        kbd_lut_clear, kbd_lut_we, kbd_lut_restore;
  wire        kbd_chord_cfg_we, kbd_layer_set_we, kbd_layer_set_val;
  wire  [9:0] kbd_chord_mod;
  wire  [8:0] kbd_chord_key;
  wire        kbd_aux_layer_tog, kbd_aux_layer_hold;
  wire        kbd_layer_active, kbd_layer_toast_stb, kbd_layer_toast_val;
  wire        shift_toast_mode, kmp_toast_stb, kmp_toast_reset;
  wire  [9:0] kbd_lut_waddr;
  wire  [7:0] kbd_lut_wdata;
  wire        kbd_aux_valid, kbd_aux_pressed, kbd_aux_ready;
  wire  [6:0] kbd_aux_code;
  wire        kbd_virt_valid, kbd_virt_pressed;
  wire  [6:0] kbd_virt_code;
  wire [13:0] joy1_dig_out, joy2_dig_out;
  wire [15:0] joy1_ana_out, joy2_ana_out;
  wire [24:0] ps2_mouse_out;

  // Toast capture monitors
  /* verilator lint_off PROCASSINIT */
  integer toast_layer_cnt = 0;
  reg     toast_layer_last = 1'b0;
  integer toast_kmp_load_cnt = 0;
  integer toast_kmp_reset_cnt = 0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk) begin
    if (kbd_layer_toast_stb) begin
      toast_layer_cnt  <= toast_layer_cnt + 1;
      toast_layer_last <= kbd_layer_toast_val;
    end
    if (kmp_toast_stb) begin
      if (kmp_toast_reset) toast_kmp_reset_cnt <= toast_kmp_reset_cnt + 1;
      else                 toast_kmp_load_cnt  <= toast_kmp_load_cnt + 1;
    end
  end

  // ==== DUT ====
  pc9821_input_remap #(
      .SYS_CLOCK_HZ  (SYS_HZ),
      .IOCTL_INDEX   (16'd1),
      .MOUSE_TICK_DIV(32'd20)
  ) remap (
      .clk               (clk),
      .reset             (reset),
      .ctrl_mode         (ctrl_mode),
      .osd_mouse_speed   (osd_mouse_speed),
      .kmp_reset_req     (kmp_reset_req),
      .ioctl_download    (ioctl_download),
      .ioctl_index       (ioctl_index),
      .ioctl_wr          (ioctl_wr),
      .ioctl_addr        (ioctl_addr),
      .ioctl_dout        (ioctl_dout),
      .ioctl_wait        (ioctl_wait),
      .joy1_dig_in       (joy1_dig_in),
      .joy2_dig_in       (joy2_dig_in),
      .joy3_dig_in       (joy3_dig_in),
      .joy4_dig_in       (joy4_dig_in),
      .joy1_ana_in       (joy1_ana_in),
      .joy2_ana_in       (joy2_ana_in),
      .joy3_ana_in       (joy3_ana_in),
      .joy4_ana_in       (joy4_ana_in),
      .ps2_mouse_in      (ps2_mouse_in),
      .ps2_mouse_ext_in  (ps2_mouse_ext_in),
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

  // Real pc9821_kbd
  reg        kbd_cs = 1'b0, kbd_a0 = 1'b0, kbd_wr = 1'b0, kbd_rd = 1'b0;
  reg  [7:0] kbd_din = 8'd0;
  wire [7:0] kbd_dout;
  wire       kbd_irq;
  wire [2:0] kbd_led;
  /* verilator lint_off UNUSEDSIGNAL */
  wire [7:0] d_ev, d_del, d_rd, d_wc, d_ld, d_c0, d_c1;
  wire       d_rts, d_rx;
  /* verilator lint_on UNUSEDSIGNAL */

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

  // Real pc9821_mouse
  reg        ms_cs = 1'b0, ms_wr = 1'b0, ms_rd = 1'b0;
  reg  [2:0] ms_addr = 3'd0;
  reg  [7:0] ms_din = 8'd0;
  wire [7:0] ms_dout;
  /* verilator lint_off UNUSEDSIGNAL */
  wire       ms_irq;
  /* verilator lint_on UNUSEDSIGNAL */

  pc9821_mouse #(.SYS_CLOCK_HZ(SYS_HZ)) mouse (
      .clk      (clk),
      .reset    (reset),
      .cs       (ms_cs),
      .addr     (ms_addr),
      .wr       (ms_wr),
      .rd       (ms_rd),
      .din      (ms_din),
      .dout     (ms_dout),
      .dip_strap(3'd0),
      .ps2_mouse(ps2_mouse_out),
      .irq      (ms_irq)
  );

  // Real pc9821_gameport
  reg        gp_rd = 1'b0;
  wire [7:0] gp_dout;
  wire [5:0] gp_sw;

  pc9821_gameport #(.SYS_CLOCK_HZ(SYS_HZ)) gameport (
      .clk         (clk),
      .reset       (reset),
      .io_wr       (1'b0),
      .io_rd       (gp_rd),
      .io_dout     (gp_dout),
      .dis         (2'b00),
      .mode        (2'd0),
      .timed       (2'd0),
      .dig_1       (joy1_dig_out),
      .dig_2       (joy2_dig_out),
      .ana_1       (joy1_ana_out),
      .ana_2       (joy2_ana_out),
      .switch_lines(gp_sw)
  );

  integer errors = 0;

  task automatic fail(input string msg);
    begin
      $display("FAIL: %s @ %0t", msg, $time);
      errors = errors + 1;
    end
  endtask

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
    reg [7:0] got;
    begin
      t = 0;
      while (!kbd_irq && t < 300) begin
        @(posedge clk);
        t = t + 1;
      end
      if (!kbd_irq) begin
        fail($sformatf("%s: no kbd IRQ, wanted 0x%02x", ctx, want));
      end else begin
        @(negedge clk);
        kbd_a0 = 1'b0; kbd_cs = 1'b1; kbd_rd = 1'b1;
        #1 got = kbd_dout;
        @(posedge clk);
        @(negedge clk);
        kbd_cs = 1'b0; kbd_rd = 1'b0;
        if (got !== want)
          fail($sformatf("%s: kbd byte 0x%02x, want 0x%02x", ctx, got, want));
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

  task automatic send_mouse_pkt(input [2:0] btn, input signed [8:0] dx, input signed [8:0] dy,
                                input [1:0] ext_btn, input signed [7:0] wheel);
    begin
      @(negedge clk);
      ps2_mouse_ext_in = {6'd0, ext_btn, wheel};
      ps2_mouse_in     = {~ps2_mouse_in[24], dy[7:0], dx[7:0], 2'b00, dy[8], dx[8], 1'b0, btn};
      @(posedge clk);
    end
  endtask

  task automatic mouse_write(input [2:0] a, input [7:0] d);
    begin
      @(negedge clk);
      ms_addr = a; ms_din = d; ms_cs = 1'b1; ms_wr = 1'b1;
      @(posedge clk);
      @(negedge clk);
      ms_cs = 1'b0; ms_wr = 1'b0;
    end
  endtask

  task automatic mouse_read(input [2:0] a, output [7:0] d);
    begin
      @(negedge clk);
      ms_addr = a; ms_cs = 1'b1; ms_rd = 1'b1;
      #1 d = ms_dout;
      @(posedge clk);
      @(negedge clk);
      ms_cs = 1'b0; ms_rd = 1'b0;
    end
  endtask

  task automatic mouse_latch_and_read(output [2:0] btn_pressed, output signed [7:0] dx, output signed [7:0] dy);
    reg [7:0] lo_x, hi_x, lo_y, hi_y;
    begin
      mouse_write(3'd2, 8'h90);
      mouse_read(3'd0, lo_x);
      mouse_write(3'd2, 8'hB0);
      mouse_read(3'd0, hi_x);
      mouse_write(3'd2, 8'hD0);
      mouse_read(3'd0, lo_y);
      mouse_write(3'd2, 8'hF0);
      mouse_read(3'd0, hi_y);
      mouse_write(3'd2, 8'h10);
      btn_pressed = {~lo_x[6], ~lo_x[5], ~lo_x[7]};
      dx = {hi_x[3:0], lo_x[3:0]};
      dy = {hi_y[3:0], lo_y[3:0]};
    end
  endtask

  // Write one 16-bit word inside an active ioctl_index=1 session.
  task automatic kmp_write_word(input [10:0] addr, input [15:0] word);
    integer w;
    begin
      w = 0;
      while (ioctl_wait && w < 20) begin
        @(posedge clk);
        w = w + 1;
      end
      if (ioctl_wait) fail("ioctl_wait stuck before kmp_write_word");
      @(negedge clk);
      ioctl_addr = {16'd0, addr};
      ioctl_dout = word;
      ioctl_wr   = 1'b1;
      @(posedge clk);
      @(negedge clk);
      ioctl_wr   = 1'b0;
      @(posedge clk);
      @(posedge clk);
    end
  endtask

  task automatic wait_mouse_out_pkt(output signed [8:0] odx, output signed [8:0] ody,
                                    input integer max_cyc, input string ctx);
    reg prev_tog;
    integer t;
    begin
      prev_tog = ps2_mouse_out[24];
      t = 0;
      while ((ps2_mouse_out[24] == prev_tog) && (t < max_cyc)) begin
        @(posedge clk);
        t = t + 1;
      end
      if (ps2_mouse_out[24] == prev_tog) begin
        fail($sformatf("%s: no ps2_mouse_out toggle within %0d cycles", ctx, max_cyc));
        odx = 9'sd0;
        ody = 9'sd0;
      end else begin
        odx = $signed({ps2_mouse_out[4], ps2_mouse_out[15:8]});
        ody = $signed({ps2_mouse_out[5], ps2_mouse_out[23:16]});
      end
    end
  endtask

  reg [2:0] mb;
  reg signed [7:0] mdx, mdy;
  reg signed [8:0] odx, ody;
  integer prev_cnt, prev_load_cnt, prev_rst_cnt, kmp_w;
  reg [15:0] kmp_word;
  reg        prev_mtog;

  // ==== CHECKS ====
  initial begin
    repeat (6) @(posedge clk);
    reset = 1'b0;
    kbd_init();
    repeat (100) @(posedge clk);

    // 1. Default Joypad mode: JOY1 -> Game Port 1 (OPNA switch_lines), JOY2 -> Game Port 2 (0x1480 buttons 3/4).
    joy1_dig_in = 14'b00_0000_0001_0001; // Right + B1
    joy2_dig_in = 14'b00_0000_0010_0000; // JOY2 B2
    repeat (170) @(posedge clk);
    if (gp_sw !== 6'b10_0111) fail($sformatf("Joypad JOY1 gp_sw=%06b want 100111", gp_sw));
    if (gp_dout[7:6] !== 2'b01) fail($sformatf("Joypad JOY2 gp_dout[7:6]=%02b want 01", gp_dout[7:6]));
    joy1_dig_in = 14'd0;
    joy2_dig_in = 14'd0;
    repeat (170) @(posedge clk);
    // Joypad mode left analog stick also drives digital OPNA 0x0E switch_lines (docs/user/input.md).
    joy1_ana_in = {8'sd0, 8'sd100}; // +X -> Right (bit 0 -> gp_sw[3]=0)
    repeat (170) @(posedge clk);
    if (gp_sw !== 6'b11_0111) fail($sformatf("Joypad JOY1 analog right gp_sw=%06b want 110111", gp_sw));
    joy1_ana_in = 16'd0;
    repeat (170) @(posedge clk);

    // 2. Built-in Right Ctrl + / toggles Shift layer (numpad), emits OSD toast (Numpad: On / Off), lights Num Lock LED,
    //    and releases a key held across toggle on the layer it was pressed on.
    prev_cnt = toast_layer_cnt;
    send_ps2(1'b1, 1'b1, 8'h14); kbd_expect(8'h73, "RCtrl make");
    send_ps2(1'b1, 1'b0, 8'h4A); // '/' swallowed -> Shift layer ON
    kbd_expect_silent(20, "chord '/' make swallowed");
    if (!kbd_layer_active || !kbd_led[1]) fail("Shift numpad not active after RCtrl+/");
    if (toast_layer_cnt != prev_cnt + 1 || toast_layer_last !== 1'b1 || shift_toast_mode !== 1'b0)
      fail("Numpad: On toast not fired");
    send_ps2(1'b0, 1'b0, 8'h4A); // '/' break swallowed
    send_ps2(1'b0, 1'b1, 8'h14); kbd_expect(8'hF3, "RCtrl break");
    // Hold 'U' (0x3C) in Shift layer -> KP4 (0x46), then toggle Shift OFF, then release 'U' -> KP4 break (0xC6)!
    send_ps2(1'b1, 1'b0, 8'h3C); kbd_expect(8'h46, "Shift U -> KP4 make");
    send_ps2(1'b1, 1'b1, 8'h14); kbd_expect(8'h73, "RCtrl make 2");
    send_ps2(1'b1, 1'b0, 8'h4A); // toggle OFF
    send_ps2(1'b0, 1'b0, 8'h4A);
    send_ps2(1'b0, 1'b1, 8'h14); kbd_expect(8'hF3, "RCtrl break 2");
    if (kbd_layer_active || toast_layer_cnt != prev_cnt + 2 || toast_layer_last !== 1'b0)
      fail("Numpad: Off toast not fired");
    send_ps2(1'b0, 1'b0, 8'h3C); kbd_expect(8'hC6, "Held U releases as KP4 break after layer OFF");
    send_ps2(1'b1, 1'b0, 8'h3C); kbd_expect(8'h16, "Next U press returns to Base U (0x16)");
    send_ps2(1'b0, 1'b0, 8'h3C); kbd_expect(8'h96, "Base U break");

    // 3. Keypad / Mouse OSD presets + Start/Select defaults + clean held-key drain on mode switch.
    ctrl_mode = 3'd1; // Keypad
    repeat (100) @(posedge clk);
    joy1_dig_in = 14'b00_1000_0000_0000; // Start (bit 11) -> RETURN (0x1C)
    kbd_expect(8'h1C, "Keypad preset Start -> RETURN make");
    joy1_dig_in = 14'd0;
    kbd_expect(8'h9C, "Keypad preset Start -> RETURN break");
    joy1_dig_in = 14'b00_0100_0000_0000; // Select (bit 10) -> ESC (0x00)
    kbd_expect(8'h00, "Keypad preset Select -> ESC make");
    joy1_dig_in = 14'd0;
    kbd_expect(8'h80, "Keypad preset Select -> ESC break");
    joy1_dig_in = 14'b00_0000_0000_1000; // Up -> KP8 (0x43)
    kbd_expect(8'h43, "Keypad preset Up -> KP8 make");
    ctrl_mode = 3'd3; // Switch to Mouse while holding Up -> must cleanly release KP8!
    kbd_expect(8'hC3, "Mode switch drains held KP8 break");
    repeat (60) @(posedge clk);
    mouse_latch_and_read(mb, mdx, mdy);
    if (mdy >= 0) fail($sformatf("Mouse preset D-pad Up should move PC-98 Y negative, got %0d", mdy));
    joy1_dig_in = 14'd0;
    repeat (100) @(posedge clk);

    // 4. Load a 1280-byte 2-layer .kmp:
    //    - Base PS/2: LBRACKET(0x54)->AT(0x1A) (JIS), CapsLock(0x58)->HOLD_SHIFT(0xA1),
    //      F1(0x05)->HOLD_SHIFT(0xA1), F2(0x06)->HOLD_SHIFT(0xA1), Q(0x15)->MOUSE_MOVE_RIGHT(0x94)
    //    - Shift PS/2: A(0x1C)->F1(0x62) (arbitrary key outside old 17-key numpad!)
    //    - Base JOY1..JOY4 (Touhou 3 2P + 3P/4P): JOY1 Up->KP8(0x43), B1->Z(0x29), B10->HOLD_SHIFT(0xA1);
    //      JOY2 Up->R(0x13), B1->Q(0x10), B10->TOGGLE_SHIFT(0xA0); JOY3 B1->SPACE(0x34); JOY4 B1->ESC(0x00)
    //    - Shift JOY1: B1->MOUSE_MOVE_LEFT(0x95)
    //    - Base MOUSE: B4->ESC(0x00), WHEEL_UP->ROLLUP(0x36), MOVE_R->RIGHT(0x3C)
    //    - Chord: LALT(0x011) + SPACE(0x029), flags: joy1_stick=mouse(2), joy2_stick=digital(1),
    //      mouse_speed=fast(2), mouse_move=remap(1), shift_default=0, shift_toast=shift(1) -> 0x0166
    ioctl_index    = 16'd1;
    ioctl_download = 1'b1;
    @(posedge clk);
    kmp_write_word(11'h054, {8'h0C, 8'h1A});          // 0x54->AT, 0x55->CARET
    kmp_write_word(11'h058, {8'h70, 8'hA1});          // 0x58 CapsLock->HOLD_SHIFT, 0x59 RShift->SHIFT
    kmp_write_word(11'h004, {8'hA1, 8'h64});          // 0x05 F1->HOLD_SHIFT (Base)
    kmp_write_word(11'h006, {8'h53, 8'hA1});          // 0x06 F2->HOLD_SHIFT (Base)
    kmp_write_word(11'h204, {8'hA1, 8'h64});          // 0x05 F1->HOLD_SHIFT (Shift)
    kmp_write_word(11'h206, {8'h53, 8'hA1});          // 0x06 F2->HOLD_SHIFT (Shift)
    kmp_write_word(11'h014, {8'h94, 8'h74});          // 0x15 Q->MOUSE_MOVE_RIGHT
    kmp_write_word(11'h21C, {8'h11, 8'h62});          // Shift 0x1C A->F1 (0x62)
    // Base JOY1 (0x400): Up(3)=KP8, B1(4)=Z, B10(13)=HOLD_SHIFT
    kmp_write_word(11'h402, {8'h43, 8'h4B});          // 2:KP2, 3:KP8
    kmp_write_word(11'h404, {8'h2A, 8'h29});          // 4:Z, 5:X
    kmp_write_word(11'h40C, {8'hA1, 8'h90});          // 12:MOUSE_L, 13:HOLD_SHIFT
    // Base JOY2 (0x410): Up(3)=R, B1(4)=Q, B10(13)=TOGGLE_SHIFT (mirrored to Shift 0x46C)
    kmp_write_word(11'h412, {8'h13, 8'h20});          // 2:F, 3:R
    kmp_write_word(11'h414, {8'h11, 8'h10});          // 4:Q, 5:W
    kmp_write_word(11'h41C, {8'hA0, 8'hFF});          // 13:TOGGLE_SHIFT (Base)
    kmp_write_word(11'h46C, {8'hA0, 8'hFF});          // 13:TOGGLE_SHIFT (Shift)
    // Base JOY3 (0x420) B1=SPACE, JOY4 (0x430) B1=ESC
    kmp_write_word(11'h424, {8'hFF, 8'h34});
    kmp_write_word(11'h434, {8'hFF, 8'h00});
    // Base MOUSE (0x440): B4(3)=ESC, WHEEL_UP(5)=ROLLUP, MOVE_R(7)=RIGHT
    kmp_write_word(11'h442, {8'h00, 8'h92});          // 2:M, 3:B4->ESC
    kmp_write_word(11'h444, {8'h36, 8'hFF});          // 5:WHEEL_UP->ROLLUP
    kmp_write_word(11'h446, {8'h3C, 8'hFF});          // 7:MOVE_R->RIGHT
    // Shift JOY1 (0x450): B1(4)=MOUSE_MOVE_LEFT(0x95)
    kmp_write_word(11'h454, {8'h2A, 8'h95});
    // Chord & flags: LALT (0x011) + SPACE (0x029), flags = 0x0166
    kmp_write_word(11'h4A0, 16'h0211);
    kmp_write_word(11'h4A2, 16'h0029);
    kmp_write_word(11'h4A4, 16'h0166);
    ioctl_download = 1'b0;
    repeat (10) @(posedge clk);
    if (toast_kmp_load_cnt != 1 || shift_toast_mode !== 1'b1)
      fail("Keymap loaded toast or shift_toast_mode not set");

    // 5. Verify JIS override, custom chord (LALT+SPACE), old chord (RCtrl+/) no longer triggers,
    //    3 simultaneous HOLD_SHIFT keys, and arbitrary Shift-layer key release across layer drop.
    send_ps2(1'b1, 1'b0, 8'h54); kbd_expect(8'h1A, "Remapped JIS '[' -> '@'");
    send_ps2(1'b0, 1'b0, 8'h54); kbd_expect(8'h9A, "Remapped JIS '[' break");

    // Old RCtrl + / must NOT toggle now ('/' passes through as 0x32)
    send_ps2(1'b1, 1'b1, 8'h14); kbd_expect(8'h73, "RCtrl make");
    send_ps2(1'b1, 1'b0, 8'h4A); kbd_expect(8'h32, "Old chord '/' passes through");
    send_ps2(1'b0, 1'b0, 8'h4A); kbd_expect(8'hB2, "'/' break");
    send_ps2(1'b0, 1'b1, 8'h14); kbd_expect(8'hF3, "RCtrl break");
    if (kbd_layer_active) fail("Old RCtrl+/ toggled after chord changed to LALT+SPACE");

    // New LALT + SPACE chord toggles Shift layer ON and swallows SPACE
    prev_cnt = toast_layer_cnt;
    send_ps2(1'b1, 1'b0, 8'h11); kbd_expect(8'h51, "LALT make");
    send_ps2(1'b1, 1'b0, 8'h29); kbd_expect_silent(20, "Custom chord SPACE swallowed");
    if (!kbd_layer_active || toast_layer_cnt != prev_cnt + 1 || toast_layer_last !== 1'b1)
      fail("Custom chord LALT+SPACE failed to toggle Shift ON");
    send_ps2(1'b0, 1'b0, 8'h29);
    send_ps2(1'b0, 1'b0, 8'h11); kbd_expect(8'hD1, "LALT break");
    // Hold 'A' (0x1C) -> F1 (0x62) in Shift layer, toggle OFF, release 'A' -> F1 break (0xE2)
    send_ps2(1'b1, 1'b0, 8'h1C); kbd_expect(8'h62, "Shift A -> F1 make");
    send_ps2(1'b1, 1'b0, 8'h11); kbd_expect(8'h51, "LALT make 2");
    send_ps2(1'b1, 1'b0, 8'h29);
    send_ps2(1'b0, 1'b0, 8'h29);
    send_ps2(1'b0, 1'b0, 8'h11); kbd_expect(8'hD1, "LALT break 2");
    send_ps2(1'b0, 1'b0, 8'h1C); kbd_expect(8'hE2, "Held A breaks as F1 after layer OFF");

    // 3 simultaneous HOLD_SHIFT keys (CapsLock, F1, F2): layer stays active until ALL 3 release
    send_ps2(1'b1, 1'b0, 8'h58);
    send_ps2(1'b1, 1'b0, 8'h05);
    send_ps2(1'b1, 1'b0, 8'h06);
    repeat (6) @(posedge clk);
    if (!kbd_layer_active) fail("3x HOLD_SHIFT should activate layer");
    send_ps2(1'b0, 1'b0, 8'h58);
    send_ps2(1'b0, 1'b0, 8'h05);
    repeat (6) @(posedge clk);
    if (!kbd_layer_active) fail("3x HOLD_SHIFT dropped early with 3rd key still held");
    send_ps2(1'b0, 1'b0, 8'h06);
    repeat (6) @(posedge clk);
    if (kbd_layer_active) fail("3x HOLD_SHIFT stayed stuck after all 3 released");

    // 6. Remapped mode: 4 controllers (Touhou 3 2P + 3P/4P) + controller HOLD_SHIFT / TOGGLE_SHIFT!
    ctrl_mode = 3'd4; // Remapped
    repeat (100) @(posedge clk);
    joy1_dig_in = 14'b00_0000_0001_0000; kbd_expect(8'h29, "Remapped JOY1 B1 -> Z");
    joy2_dig_in = 14'b00_0000_0001_0000; kbd_expect(8'h10, "Remapped JOY2 B1 -> Q");
    joy3_dig_in = 14'b00_0000_0001_0000; kbd_expect(8'h34, "Remapped JOY3 B1 -> SPACE");
    joy4_dig_in = 14'b00_0000_0001_0000; kbd_expect(8'h00, "Remapped JOY4 B1 -> ESC");
    joy1_dig_in = 14'd0; kbd_expect(8'hA9, "JOY1 B1 break");
    joy2_dig_in = 14'd0; kbd_expect(8'h90, "JOY2 B1 break");
    joy3_dig_in = 14'd0; kbd_expect(8'hB4, "JOY3 B1 break");
    joy4_dig_in = 14'd0; kbd_expect(8'h80, "JOY4 B1 break");

    // JOY2 analog stick (digital mode) -> Up -> R (0x13)
    joy2_ana_in = {8'sh80, 8'sh00}; // ay = -128 -> Up
    kbd_expect(8'h13, "Remapped JOY2 analog Up -> R");
    joy2_ana_in = 16'd0;
    kbd_expect(8'h93, "JOY2 analog Up break");

    // Controller HOLD_SHIFT (JOY1 B10) shifts BOTH keyboard and JOY1 B1 -> MOUSE_MOVE_LEFT!
    joy1_dig_in = 14'b10_0000_0000_0000; // B10 = HOLD_SHIFT
    repeat (180) @(posedge clk);
    if (!kbd_layer_active) fail("Controller JOY1 B10 HOLD_SHIFT failed to activate layer");
    send_ps2(1'b1, 1'b0, 8'h1C); kbd_expect(8'h62, "Controller HOLD_SHIFT shifts PS/2 A -> F1");
    send_ps2(1'b0, 1'b0, 8'h1C); kbd_expect(8'hE2, "F1 break");
    mouse_latch_and_read(mb, mdx, mdy); // clear mouse
    joy1_dig_in = 14'b10_0000_0001_0000; // B10 + B1 -> Shift JOY1 B1 = MOUSE_MOVE_LEFT
    repeat (160) @(posedge clk);
    mouse_latch_and_read(mb, mdx, mdy);
    if (mdx >= 0) fail($sformatf("Shift JOY1 B1 MOUSE_MOVE_LEFT should move X negative, got %0d", mdx));
    joy1_dig_in = 14'd0;
    repeat (180) @(posedge clk);
    if (kbd_layer_active) fail("Controller HOLD_SHIFT did not release");

    // Controller TOGGLE_SHIFT (JOY2 B10) toggles layer + fires toast!
    prev_cnt = toast_layer_cnt;
    joy2_dig_in = 14'b10_0000_0000_0000;
    repeat (180) @(posedge clk);
    if (!kbd_layer_active || toast_layer_cnt != prev_cnt + 1) fail("JOY2 TOGGLE_SHIFT failed");
    joy2_dig_in = 14'd0;
    repeat (180) @(posedge clk);
    joy2_dig_in = 14'b10_0000_0000_0000; // toggle back OFF
    repeat (180) @(posedge clk);
    joy2_dig_in = 14'd0;
    repeat (180) @(posedge clk);
    if (kbd_layer_active) fail("JOY2 TOGGLE_SHIFT second press did not turn OFF");

    // 7. PS/2 key -> MOUSE_MOVE_RIGHT (Q = 0x15 -> 0x94) + Mouse B4, WHEEL_UP, and MOVE_R remap!
    mouse_latch_and_read(mb, mdx, mdy);
    send_ps2(1'b1, 1'b0, 8'h15);
    repeat (80) @(posedge clk);
    mouse_latch_and_read(mb, mdx, mdy);
    if (mdx <= 0) fail($sformatf("PS/2 Q -> MOUSE_MOVE_RIGHT should move X positive, got %0d", mdx));
    send_ps2(1'b0, 1'b0, 8'h15);
    repeat (40) @(posedge clk);
    mouse_latch_and_read(mb, mdx, mdy); // drain residual Q motion before testing mouse_move=remap

    send_mouse_pkt(3'b000, 9'sd5, 9'sd0, 2'b01, 8'sd1); // B4->ESC, WHEEL_UP->ROLLUP, MOVE_R->RIGHT
    kbd_expect(8'h00, "Mouse B4 -> ESC");
    kbd_expect(8'h36, "Mouse WHEEL_UP -> ROLLUP");
    kbd_expect(8'h3C, "Mouse MOVE_R -> RIGHT");
    // Physical mouse delta suppressed when mouse_move=remap
    mouse_latch_and_read(mb, mdx, mdy);
    if (mdx != 0) fail($sformatf("Physical mouse dx leaked under mouse_move=remap: %0d", mdx));
    send_mouse_pkt(3'b000, 9'sd0, 9'sd0, 2'b00, 8'sd0); // release B4, let wheel/move decay
    repeat (200) @(posedge clk);
    kbd_expect(8'h80, "Mouse B4 break");
    kbd_expect(8'hB6, "Mouse WHEEL_UP decay break");
    kbd_expect(8'hBC, "Mouse MOVE_R decay break");

    // 8. Guest reset preserves loaded .kmp AND suppresses held TOGGLE_SHIFT across reset.
    // Hold controller JOY2 B10 (TOGGLE_SHIFT) -> toggles ON, then reset while still held -> must stay ON!
    joy2_dig_in = 14'b10_0000_0000_0000;
    repeat (180) @(posedge clk);
    if (!kbd_layer_active) fail("JOY2 TOGGLE_SHIFT before reset did not activate layer");
    reset = 1'b1; repeat (6) @(posedge clk); reset = 1'b0; kbd_init();
    repeat (200) @(posedge clk);
    if (!kbd_layer_active) fail("Held JOY2 TOGGLE_SHIFT across guest reset spuriously flipped layer OFF");
    joy2_dig_in = 14'd0;
    repeat (180) @(posedge clk);
    // Toggle back OFF cleanly
    joy2_dig_in = 14'b10_0000_0000_0000;
    repeat (180) @(posedge clk);
    joy2_dig_in = 14'd0;
    repeat (180) @(posedge clk);
    if (kbd_layer_active) fail("JOY2 TOGGLE_SHIFT toggle-off after reset failed");

    send_ps2(1'b1, 1'b0, 8'h54); kbd_expect(8'h1A, "Remapped '[' persists across reset");
    // Hold '[' (currently mapped to 0x1A) while kmp_reset_req restores defaults -> must emit 0x9A break!
    kmp_reset_req = 1'b1; repeat (4) @(posedge clk); kmp_reset_req = 1'b0;
    kbd_expect(8'h9A, "Held remapped '[' emitted break (0x9A) on kmp_reset_req");
    repeat (700) @(posedge clk); // wait 512-cycle LUT + 80-cycle src restore
    send_ps2(1'b0, 1'b0, 8'h54); // physical release after restore should NOT emit stray 0x9B
    kbd_expect_silent(40, "Physical release after kmp_reset_req emitted stray break");
    if (toast_kmp_reset_cnt != 1 || shift_toast_mode !== 1'b0)
      fail("Keymap reset toast not fired or flags not restored");
    send_ps2(1'b1, 1'b0, 8'h54); kbd_expect(8'h1B, "Restored '[' -> US 0x1B");
    send_ps2(1'b0, 1'b0, 8'h54); kbd_expect(8'h9B, "Restored '[' break");

    // 9. V-RTL-33: Releasing a Layer 1 key or HOLD_SHIFT during !rst_n must NOT leave ps2_state stale.
    // Load a small .kmp with CapsLock(0x58)->HOLD_SHIFT(0xA1), Base A(0x1C)->0x1D, Shift A(0x1C)->F1(0x62),
    // plus V-RTL-34 remaps:
    //   PS2:PAUSE (E0:77 = 0x177) -> Base B (0x2D), Shift HOLD_SHIFT (0xA1)
    //   PS2:MENU  (E0:2F = 0x12F) -> STOP (0x60)
    //   JOY1:X    (idx 6, 0x406)  -> STOP (0x60)
    ioctl_index    = 16'd1;
    ioctl_download = 1'b1;
    @(posedge clk);
    kmp_write_word(11'h058, {8'h70, 8'hA1});          // 0x58 CapsLock -> HOLD_SHIFT
    kmp_write_word(11'h21C, {8'h11, 8'h62});          // Shift A (0x1C) -> F1 (0x62)
    kmp_write_word(11'h176, {8'h2D, 8'hFF});          // Base PS2:PAUSE (0x177) -> B (0x2D)
    kmp_write_word(11'h376, {8'hA1, 8'hFF});          // Shift PS2:PAUSE (0x377) -> HOLD_SHIFT (0xA1, >=0x80 guarded)
    kmp_write_word(11'h12E, {8'h60, 8'hFF});          // Base PS2:MENU (0x12F) -> STOP (0x60)
    kmp_write_word(11'h406, {8'h70, 8'h60});          // Base JOY1:X (6) -> STOP (0x60)
    kmp_write_word(11'h4A0, 16'h0314);                // default chord RCtrl + /
    kmp_write_word(11'h4A2, 16'h004A);
    kmp_write_word(11'h4A4, 16'h0000);
    ioctl_download = 1'b0;
    repeat (10) @(posedge clk);

    // V-RTL-33a: Hold CapsLock (HOLD_SHIFT) and A (Shift->F1), assert reset, release BOTH during reset,
    // deassert reset, then press A (must be Base 0x1D, not stale Layer 1 0x62) and press CapsLock (must activate shift).
    send_ps2(1'b1, 1'b0, 8'h58); // CapsLock HOLD_SHIFT down
    repeat (6) @(posedge clk);
    if (!kbd_layer_active) fail("V-RTL-33a: CapsLock HOLD_SHIFT did not activate layer");
    send_ps2(1'b1, 1'b0, 8'h1C); kbd_expect(8'h62, "V-RTL-33a: Shift A -> F1 before reset");
    reset = 1'b1;
    repeat (4) @(posedge clk);
    send_ps2(1'b0, 1'b0, 8'h1C); // Release A during reset
    send_ps2(1'b0, 1'b0, 8'h58); // Release CapsLock during reset
    repeat (4) @(posedge clk);
    reset = 1'b0;
    kbd_init();
    repeat (6) @(posedge clk);
    if (kbd_layer_active) fail("V-RTL-33a: layer still active after reset");
    send_ps2(1'b1, 1'b0, 8'h1C); kbd_expect(8'h1D, "V-RTL-33a: Base A after reset (not stale Shift F1)");
    send_ps2(1'b0, 1'b0, 8'h1C); kbd_expect(8'h9D, "V-RTL-33a: Base A break");
    send_ps2(1'b1, 1'b0, 8'h58); // Press CapsLock HOLD_SHIFT again after reset
    repeat (6) @(posedge clk);
    if (!kbd_layer_active) fail("V-RTL-33b: CapsLock HOLD_SHIFT dropped after release-during-reset");
    send_ps2(1'b0, 1'b0, 8'h58);
    repeat (6) @(posedge clk);
    if (kbd_layer_active) fail("V-RTL-33b: CapsLock HOLD_SHIFT stuck after release");

    // 10. V-RTL-34a: Remapped PS2:PAUSE (E0:77) -> B (0x2D) must emit make 0x2D + auto-break 0xAD and stay silent.
    send_ps2(1'b1, 1'b1, 8'h77); // hps_io normalized press-only Pause
    kbd_expect(8'h2D, "V-RTL-34a: PS2:PAUSE -> B make");
    kbd_expect(8'hAD, "V-RTL-34a: PS2:PAUSE -> B auto-break");
    kbd_expect_silent(40, "V-RTL-34a: PS2:PAUSE -> B silent after auto-break");

    // 10b. V-RTL-34b: Normal PS2 key (MENU -> STOP 0x60) and controller button (JOY1:X -> STOP 0x60)
    //      must be holdable (NO premature 0xE0 break while held; 0xE0 only on physical release).
    send_ps2(1'b1, 1'b1, 8'h2F); // PS2:MENU make -> STOP (0x60)
    kbd_expect(8'h60, "V-RTL-34b: PS2:MENU -> STOP make");
    kbd_expect_silent(40, "V-RTL-34b: PS2:MENU -> STOP held (must NOT auto-release)");
    send_ps2(1'b0, 1'b1, 8'h2F); // PS2:MENU break -> STOP break (0xE0)
    kbd_expect(8'hE0, "V-RTL-34b: PS2:MENU -> STOP break on release");

    ctrl_mode = 3'd4; // Remapped
    repeat (100) @(posedge clk);
    joy1_dig_in = 14'b00_0000_0100_0000; // JOY1:X (bit 6) -> STOP (0x60)
    kbd_expect(8'h60, "V-RTL-34b: JOY1:X -> STOP make");
    kbd_expect_silent(40, "V-RTL-34b: JOY1:X -> STOP held (must NOT auto-release)");
    joy1_dig_in = 14'd0;
    kbd_expect(8'hE0, "V-RTL-34b: JOY1:X -> STOP break on release");

    // 10c. V-RTL-34c: PS2:PAUSE mapped to >=0x80 (Shift layer -> HOLD_SHIFT 0xA1) must be guarded
    //      so break-less Pause cannot permanently stick kbd_hold_cnt.
    send_ps2(1'b1, 1'b1, 8'h14); kbd_expect(8'h73, "V-RTL-34c: RCtrl make");
    send_ps2(1'b1, 1'b0, 8'h4A); // Shift ON
    send_ps2(1'b0, 1'b0, 8'h4A);
    send_ps2(1'b0, 1'b1, 8'h14); kbd_expect(8'hF3, "V-RTL-34c: RCtrl break");
    if (!kbd_layer_active) fail("V-RTL-34c: Shift layer did not turn ON");
    send_ps2(1'b1, 1'b1, 8'h77); // Shift PS2:PAUSE -> 0xA1 (guarded)
    repeat (10) @(posedge clk);
    // Toggle Shift back OFF; if Pause incremented kbd_hold_cnt, layer would stay stuck ON!
    send_ps2(1'b1, 1'b1, 8'h14); kbd_expect(8'h73, "V-RTL-34c: RCtrl make 2");
    send_ps2(1'b1, 1'b0, 8'h4A); // Shift OFF
    send_ps2(1'b0, 1'b0, 8'h4A);
    send_ps2(1'b0, 1'b1, 8'h14); kbd_expect(8'hF3, "V-RTL-34c: RCtrl break 2");
    if (kbd_layer_active) fail("V-RTL-34c: break-less PS2:PAUSE mapped to HOLD_SHIFT stuck shift layer");

    // 11. Arrows preset mode (ctrl_mode = 2): D-pad Right/Left/Down/Up -> 0x3C/0x3B/0x3D/0x3A.
    ctrl_mode = 3'd2;
    repeat (120) @(posedge clk);
    joy1_dig_in = 14'b00_0000_0000_0001; kbd_expect(8'h3C, "Arrows preset Right -> 0x3C");
    joy1_dig_in = 14'd0;                 kbd_expect(8'hBC, "Arrows preset Right break");
    joy1_dig_in = 14'b00_0000_0000_0010; kbd_expect(8'h3B, "Arrows preset Left -> 0x3B");
    joy1_dig_in = 14'd0;                 kbd_expect(8'hBB, "Arrows preset Left break");
    joy1_dig_in = 14'b00_0000_0000_0100; kbd_expect(8'h3D, "Arrows preset Down -> 0x3D");
    joy1_dig_in = 14'd0;                 kbd_expect(8'hBD, "Arrows preset Down break");
    joy1_dig_in = 14'b00_0000_0000_1000; kbd_expect(8'h3A, "Arrows preset Up -> 0x3A");
    joy1_dig_in = 14'd0;                 kbd_expect(8'hBA, "Arrows preset Up break");

    // 12. Full 1280-byte sequential .kmp stream load verifying ioctl_wait backpressure on
    //     2-byte LUT/src0/src1 words and zero wait on config/padding words.
    prev_load_cnt  = toast_kmp_load_cnt;
    ioctl_index    = 16'd1;
    ioctl_download = 1'b1;
    @(posedge clk);
    for (kmp_w = 0; kmp_w < 640; kmp_w = kmp_w + 1) begin
      kmp_word = 16'hFFFF;
      if (kmp_w == 32'h200)      kmp_word = {8'h95, 8'h94}; // 0x400: JOY1 R=0x94, L=0x95
      else if (kmp_w == 32'h201) kmp_word = {8'h97, 8'h96}; // 0x402: JOY1 D=0x96, U=0x97
      else if (kmp_w == 32'h202) kmp_word = {8'h2A, 8'h29}; // 0x404: JOY1 B1=Z(0x29), B2=X(0x2A)
      else if (kmp_w == 32'h250) kmp_word = 16'h0314;       // 0x4A0: default chord mod
      else if (kmp_w == 32'h251) kmp_word = 16'h004A;       // 0x4A2: default chord key
      else if (kmp_w == 32'h252) kmp_word = 16'h0012;       // 0x4A4: joy1_stick=mouse(2), mouse_speed=slow(1)

      if (ioctl_wait) fail($sformatf("Full .kmp load word 0x%03x: ioctl_wait unexpectedly high before wr", kmp_w * 2));
      @(negedge clk);
      ioctl_addr = {16'd0, kmp_w[9:0], 1'b0};
      ioctl_dout = kmp_word;
      ioctl_wr   = 1'b1;
      @(posedge clk);
      @(negedge clk);
      ioctl_wr   = 1'b0;
      if (kmp_w < 32'h250) begin
        if (!ioctl_wait)
          fail($sformatf("Full .kmp load word 0x%03x: ioctl_wait did not assert for high-byte write", kmp_w * 2));
        @(posedge clk);
        @(negedge clk);
        if (ioctl_wait)
          fail($sformatf("Full .kmp load word 0x%03x: ioctl_wait did not clear after 1 cycle", kmp_w * 2));
      end else begin
        if (ioctl_wait)
          fail($sformatf("Full .kmp load config/pad word 0x%03x: unexpected ioctl_wait", kmp_w * 2));
        @(posedge clk);
      end
    end
    ioctl_download = 1'b0;
    repeat (6) @(posedge clk);
    if (toast_kmp_load_cnt != prev_load_cnt + 1)
      fail("Full 1280-byte .kmp load did not fire load toast");

    // 13. Mouse synthesis curve: analog thresholds (24/64/104) & speed scaling (slow/norm/fast),
    //     digital direction step (1/3/6) + Y-sign inversion, and simultaneous physical packet +
    //     synthetic tick clamp9 saturation (-256..+255).
    ctrl_mode = 3'd4; // Remapped with joy1_stick=mouse(2), mouse_speed=slow(1)
    repeat (180) @(posedge clk);

    // Deadzone: |v| = 23 < 24 -> no synthetic packets over 40 cycles (2 tick intervals).
    joy1_ana_in = {8'sd0, 8'sd23};
    prev_mtog = ps2_mouse_out[24];
    repeat (40) begin
      @(posedge clk);
      if (ps2_mouse_out[24] != prev_mtog) fail("Mouse analog deadzone |v|=23 emitted movement");
    end
    // Slow thresholds: 24 -> 1, 64 -> 1, 104 -> 2, +Y 104 -> -2 (PS/2 +Y up).
    joy1_ana_in = {8'sd0, 8'sd24};
    wait_mouse_out_pkt(odx, ody, 30, "Slow ana x=24");
    if (odx !== 9'sd1 || ody !== 9'sd0) fail($sformatf("Slow ana x=24 got (%0d,%0d) want (1,0)", odx, ody));
    joy1_ana_in = {8'sd0, 8'sd64};
    wait_mouse_out_pkt(odx, ody, 30, "Slow ana x=64");
    if (odx !== 9'sd1 || ody !== 9'sd0) fail($sformatf("Slow ana x=64 got (%0d,%0d) want (1,0)", odx, ody));
    joy1_ana_in = {8'sd0, 8'sd104};
    wait_mouse_out_pkt(odx, ody, 30, "Slow ana x=104");
    if (odx !== 9'sd2 || ody !== 9'sd0) fail($sformatf("Slow ana x=104 got (%0d,%0d) want (2,0)", odx, ody));
    joy1_ana_in = {8'sd104, 8'sd0};
    wait_mouse_out_pkt(odx, ody, 30, "Slow ana y=+104");
    if (odx !== 9'sd0 || ody !== -9'sd2) fail($sformatf("Slow ana y=+104 got (%0d,%0d) want (0,-2)", odx, ody));
    joy1_ana_in = 16'd0;
    // Slow digital direction Up (bit 3 -> 0x97): d_step = 1, +dy = +1.
    joy1_dig_in = 14'b00_0000_0000_1000;
    repeat (170) @(posedge clk);
    wait_mouse_out_pkt(odx, ody, 30, "Slow digital Up");
    if (odx !== 9'sd0 || ody !== 9'sd1) fail($sformatf("Slow digital Up got (%0d,%0d) want (0,1)", odx, ody));
    joy1_dig_in = 14'd0;
    repeat (170) @(posedge clk);

    // Normal speed (MODE_MOUSE forces m_spd = 0): ana 64 -> 2, 104 -> 4, digital Right -> +3.
    ctrl_mode = 3'd3;
    repeat (170) @(posedge clk);
    joy1_ana_in = {8'sd0, 8'sd64};
    wait_mouse_out_pkt(odx, ody, 30, "Normal ana x=64");
    if (odx !== 9'sd2 || ody !== 9'sd0) fail($sformatf("Normal ana x=64 got (%0d,%0d) want (2,0)", odx, ody));
    joy1_ana_in = {8'sd0, 8'sd104};
    wait_mouse_out_pkt(odx, ody, 30, "Normal ana x=104");
    if (odx !== 9'sd4 || ody !== 9'sd0) fail($sformatf("Normal ana x=104 got (%0d,%0d) want (4,0)", odx, ody));
    joy1_ana_in = 16'd0;
    joy1_dig_in = 14'b00_0000_0000_0001; // Right -> 0x94
    repeat (170) @(posedge clk);
    wait_mouse_out_pkt(odx, ody, 30, "Normal digital Right");
    if (odx !== 9'sd3 || ody !== 9'sd0) fail($sformatf("Normal digital Right got (%0d,%0d) want (3,0)", odx, ody));
    joy1_dig_in = 14'd0;
    repeat (170) @(posedge clk);

    // Fast speed in MODE_REMAPPED: update flags 0x4A4 = 16'h0022 (joy1_stick=mouse(2), mouse_speed=fast(2)).
    ioctl_index    = 16'd1;
    ioctl_download = 1'b1;
    @(posedge clk);
    kmp_write_word(11'h400, {8'h95, 8'h94});
    kmp_write_word(11'h404, {8'h2A, 8'h29});
    kmp_write_word(11'h4A4, 16'h0022);
    ioctl_download = 1'b0;
    ctrl_mode = 3'd4;
    repeat (180) @(posedge clk);
    joy1_ana_in = {8'sd0, 8'sd104};
    wait_mouse_out_pkt(odx, ody, 30, "Fast ana x=104");
    if (odx !== 9'sd8 || ody !== 9'sd0) fail($sformatf("Fast ana x=104 got (%0d,%0d) want (8,0)", odx, ody));
    joy1_ana_in = 16'd0;
    joy1_dig_in = 14'b00_0000_0000_0010; // Left -> 0x95
    repeat (170) @(posedge clk);
    wait_mouse_out_pkt(odx, ody, 30, "Fast digital Left");
    if (odx !== -9'sd6 || ody !== 9'sd0) fail($sformatf("Fast digital Left got (%0d,%0d) want (-6,0)", odx, ody));
    joy1_dig_in = 14'd0;
    repeat (170) @(posedge clk);

    // Simultaneous physical packet + synthetic tick with clamp9 saturation (+255 / -256).
    // Align to a synthetic tick edge (mtick_cnt=18 after wait_mouse_out_pkt exits), wait 18
    // cycles until mtick_cnt=0, then send a physical packet on the exact next synthetic tick.
    joy1_ana_in = {8'sd104, 8'sd104}; // synth_dx = +8, synth_dy = -8
    wait_mouse_out_pkt(odx, ody, 30, "Clamp9 align tick");
    repeat (18) @(posedge clk);
    send_mouse_pkt(3'b000, 9'sd250, -9'sd250, 2'b00, 8'sd0); // sum_dx=+258->+255, sum_dy=-258->-256
    #1;
    odx = $signed({ps2_mouse_out[4], ps2_mouse_out[15:8]});
    ody = $signed({ps2_mouse_out[5], ps2_mouse_out[23:16]});
    if (odx !== 9'sd255 || ody !== -9'sd256)
      fail($sformatf("Clamp9 simultaneous phys+synth got (%0d,%0d) want (255,-256)", odx, ody));
    joy1_ana_in = 16'd0;
    repeat (40) @(posedge clk);

    // 14. kmp_reset_req while controller key is held (sent_cnt > 0): drains held key cleanly
    //     before executing restore and firing kmp_toast_reset.
    prev_rst_cnt = toast_kmp_reset_cnt;
    joy1_dig_in = 14'b00_0000_0001_0000; // JOY1 B1 -> Z (0x29)
    kbd_expect(8'h29, "Held controller Z make before kmp_reset_req");
    kmp_reset_req = 1'b1; repeat (4) @(posedge clk); kmp_reset_req = 1'b0;
    kbd_expect(8'hA9, "kmp_reset_req drains held controller Z break");
    repeat (700) @(posedge clk);
    if (toast_kmp_reset_cnt != prev_rst_cnt + 1)
      fail("kmp_reset_req while controller key held did not fire reset toast after drain");
    joy1_dig_in = 14'd0;
    repeat (180) @(posedge clk);

    // 15. R4 colliding-event check: asserting kmp_sel (ioctl_download + ioctl_index==1) and
    //     ioctl_wr to 0x400 on the same cycle while src_restoring is active must commit the low
    //     byte (0x400 -> JOY1 Right) instead of letting src_wdefault/src_rest_addr drop it.
    begin : chk_kmp_wr_during_src_restore
      kmp_reset_req = 1'b1;
      repeat (2) @(posedge clk);
      kmp_reset_req = 1'b0;
      // Wait for do_restore to launch src_restoring (160 cycles long); cycle 20 is mid-walk.
      repeat (20) @(posedge clk);
      @(negedge clk);
      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      ioctl_wr       = 1'b1;
      ioctl_addr     = 27'h000_0400; // JOY1 Right (lo) = 'A' (0x1D), JOY1 Left (hi) = 'S' (0x1E)
      ioctl_dout     = {8'h1E, 8'h1D};
      @(posedge clk);
      @(negedge clk);
      ioctl_wr       = 1'b0;
      @(posedge clk); // high byte commits while hi_pend is set
      @(negedge clk);
      ioctl_download = 1'b0;
      ctrl_mode      = 3'd4;
      repeat (180) @(posedge clk);

      joy1_dig_in = 14'b00_0000_0000_0001; // JOY1 Right
      kbd_expect(8'h1D, "R4: kmp_sel+ioctl_wr during src_restoring committed lo byte (JOY1 Right -> A)");
      joy1_dig_in = 14'd0;
      kbd_expect(8'h9D, "R4: JOY1 Right break");

      joy1_dig_in = 14'b00_0000_0000_0010; // JOY1 Left
      kbd_expect(8'h1E, "R4: kmp_sel+ioctl_wr during src_restoring committed hi byte (JOY1 Left -> S)");
      joy1_dig_in = 14'd0;
      kbd_expect(8'h9E, "R4: JOY1 Left break");
    end

    // 16. Fail-first (src_scanner): remapping a held keyboard-mapped source during a .kmp
    //     download must emit the break for the PRESSED target (0x29 -> 0xA9), not the new
    //     target (0x90 -> 0x10 / 0x90), leaving no stuck key.
    begin : chk_src_remap_held_break
      integer aux_brk_seen, cyc_w;
      reg [6:0] aux_brk_code;
      // Load JOY1 Right (0x400) -> Z (0x29)
      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      @(posedge clk);
      kmp_write_word(11'h400, {8'hFF, 8'h29});
      ioctl_download = 1'b0;
      ctrl_mode      = 3'd4;
      repeat (180) @(posedge clk);

      // Press and hold JOY1 Right -> Z (0x29)
      joy1_dig_in = 14'b00_0000_0000_0001;
      kbd_expect(8'h29, "Held-remap: JOY1 Right -> Z (0x29) make");

      // While still holding JOY1 Right, start a .kmp download rewriting 0x400 -> 0x90 (Mouse L).
      // Capture the scanner's public kbd_aux break handshake during drain.
      aux_brk_seen = 0;
      aux_brk_code = 7'd0;
      @(negedge clk);
      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      ioctl_wr       = 1'b1;
      ioctl_addr     = 27'h000_0400;
      ioctl_dout     = {8'hFF, 8'h90};
      @(posedge clk);
      if (kbd_aux_valid && kbd_aux_ready && !kbd_aux_pressed) begin
        aux_brk_seen = aux_brk_seen + 1;
        aux_brk_code = kbd_aux_code;
      end
      @(negedge clk);
      ioctl_wr = 1'b0;
      for (cyc_w = 0; cyc_w < 300; cyc_w = cyc_w + 1) begin
        @(posedge clk);
        if (kbd_aux_valid && kbd_aux_ready && !kbd_aux_pressed) begin
          aux_brk_seen = aux_brk_seen + 1;
          aux_brk_code = kbd_aux_code;
        end
      end
      @(negedge clk);
      ioctl_download = 1'b0;

      // Guest must receive break 0xA9 (for 0x29) with no stray key left down, and the scanner's
      // drain break on kbd_aux_code must be 7'h29 (not 7'h10 from 8'h90[6:0]).
      kbd_expect(8'hA9, "Held-remap: guest receives break 0xA9 for pressed Z");
      kbd_expect_silent(40, "Held-remap: no stray break after 0xA9");
      if (aux_brk_seen != 1 || aux_brk_code !== 7'h29)
        fail($sformatf("Held-remap: scanner drain break seen=%0d code=0x%02x want seen=1 code=0x29",
                       aux_brk_seen, aux_brk_code));
      joy1_dig_in = 14'd0;
      repeat (180) @(posedge clk);
    end

    // 17. Fail-first (kmp_loader Bug A): coincident kmp_reset_rise and do_restore must
    //     coalesce into a single restore (1 lut_restore pulse, 1 reset toast), not two.
    begin : chk_kmp_coincident_reset_do_restore
      integer lut_rst_cnt, toast_rst_before, cyc_w;
      reg saw_brk;
      // Put JOY1 B1 -> Z (0x29) and hold it so scanner_drained == 0.
      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      @(posedge clk);
      kmp_write_word(11'h404, {8'hFF, 8'h29});
      ioctl_download = 1'b0;
      ctrl_mode      = 3'd4;
      repeat (180) @(posedge clk);

      joy1_dig_in = 14'b00_0000_0001_0000;
      kbd_expect(8'h29, "Coincident-restore: JOY1 B1 -> Z make");

      toast_rst_before = toast_kmp_reset_cnt;
      lut_rst_cnt      = 0;

      // Latch first restore_pend while sent_cnt == 1 (scanner_drained == 0).
      @(negedge clk);
      kmp_reset_req = 1'b1;
      @(posedge clk);
      @(negedge clk);
      kmp_reset_req = 1'b0;

      // Wait for the exact cycle kbd_aux drain sends the break (sent_cnt 1->0 at that posedge);
      // on the very next cycle scanner_drained == 1 so do_restore == 1.
      saw_brk = 1'b0;
      for (cyc_w = 0; cyc_w < 200 && !saw_brk; cyc_w = cyc_w + 1) begin
        @(posedge clk);
        if (kbd_lut_restore) lut_rst_cnt = lut_rst_cnt + 1;
        if (kbd_aux_valid && kbd_aux_ready && !kbd_aux_pressed) saw_brk = 1'b1;
      end
      if (!saw_brk) fail("Coincident-restore: scanner never emitted drain break");

      // Fire a second kmp_reset_rise on the exact do_restore cycle!
      @(negedge clk);
      kmp_reset_req = 1'b1;
      @(posedge clk);
      if (kbd_lut_restore) lut_rst_cnt = lut_rst_cnt + 1;
      @(negedge clk);
      kmp_reset_req = 1'b0;

      for (cyc_w = 0; cyc_w < 600; cyc_w = cyc_w + 1) begin
        @(posedge clk);
        if (kbd_lut_restore) lut_rst_cnt = lut_rst_cnt + 1;
      end

      kbd_expect(8'hA9, "Coincident-restore: held Z break drained");
      joy1_dig_in = 14'd0;
      repeat (180) @(posedge clk);

      if (lut_rst_cnt != 1)
        fail($sformatf("Coincident-restore: kbd_lut_restore pulsed %0d times, want 1", lut_rst_cnt));
      if (toast_kmp_reset_cnt != toast_rst_before + 1)
        fail($sformatf("Coincident-restore: reset toast fired %0d times, want 1",
                       toast_kmp_reset_cnt - toast_rst_before));
    end

    // 18. Fail-first (kmp_loader Bug B): kmp_reset_req rising edge during an active .kmp
    //     download (kmp_sel == 1) must be deferred until download ends, never silently dropped.
    begin : chk_kmp_reset_during_download
      integer toast_rst_before;
      toast_rst_before = toast_kmp_reset_cnt;

      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      @(posedge clk);
      kmp_write_word(11'h054, {8'h0C, 8'h1A}); // '[' (0x54) -> '@' (0x1A); default is 0x1B
      kmp_write_word(11'h4A4, 16'h0100);       // shift_toast_mode = 1

      // Pulse kmp_reset_req while ioctl_download is still high!
      @(negedge clk);
      kmp_reset_req = 1'b1;
      repeat (2) @(posedge clk);
      @(negedge clk);
      kmp_reset_req = 1'b0;
      repeat (2) @(posedge clk);

      // End download; deferred restore must now run and restore factory defaults.
      @(negedge clk);
      ioctl_download = 1'b0;
      repeat (700) @(posedge clk);

      if (toast_kmp_reset_cnt != toast_rst_before + 1)
        fail($sformatf("Reset-during-dl: deferred reset toast count=%0d want 1",
                       toast_kmp_reset_cnt - toast_rst_before));
      if (shift_toast_mode !== 1'b0)
        fail("Reset-during-dl: shift_toast_mode was not restored to 0");
      send_ps2(1'b1, 1'b0, 8'h54);
      kbd_expect(8'h1B, "Reset-during-dl: '[' restored to default 0x1B (not downloaded 0x1A)");
      send_ps2(1'b0, 1'b0, 8'h54);
      kbd_expect(8'h9B, "Reset-during-dl: '[' break 0x9B");
    end

    // 19. OSD Mouse speed (`osd_mouse_speed`) in MODE_MOUSE (Controller = Mouse):
    //     Normal (0) -> D-pad step 3, analog(80) step 2;
    //     Slow   (1) -> D-pad step 1, analog(80) step 1;
    //     Fast   (2) -> D-pad step 6, analog(80) step 4;
    //     Unoffered (3) -> falls back to Normal (D-pad step 3).
    //     In MODE_REMAPPED, `.kmp`'s mouse_speed still applies (ignoring `osd_mouse_speed`).
    begin : chk_osd_mouse_speed
      reg signed [8:0] sx, sy;
      ctrl_mode       = 3'd3; // MODE_MOUSE
      osd_mouse_speed = 2'd0;
      joy1_dig_in     = 14'd0;
      joy1_ana_in     = 16'd0;
      repeat (180) @(posedge clk);

      // D-pad Right across Normal (0), Slow (1), Fast (2), Fallback (3)
      joy1_dig_in = 14'h0001; // Right
      repeat (180) @(posedge clk); // let scanner latch mouse_dir_eff
      osd_mouse_speed = 2'd0;
      wait_mouse_out_pkt(sx, sy, 40, "OSD Mouse speed Normal D-pad");
      if (sx !== 9'sd3 || sy !== 9'sd0)
        fail($sformatf("OSD Mouse speed Normal D-pad: got (%0d,%0d), want (3,0)", sx, sy));

      osd_mouse_speed = 2'd1;
      wait_mouse_out_pkt(sx, sy, 40, "OSD Mouse speed Slow D-pad");
      if (sx !== 9'sd1 || sy !== 9'sd0)
        fail($sformatf("OSD Mouse speed Slow D-pad: got (%0d,%0d), want (1,0)", sx, sy));

      osd_mouse_speed = 2'd2;
      wait_mouse_out_pkt(sx, sy, 40, "OSD Mouse speed Fast D-pad");
      if (sx !== 9'sd6 || sy !== 9'sd0)
        fail($sformatf("OSD Mouse speed Fast D-pad: got (%0d,%0d), want (6,0)", sx, sy));

      osd_mouse_speed = 2'd3;
      wait_mouse_out_pkt(sx, sy, 40, "OSD Mouse speed Fallback(3) D-pad");
      if (sx !== 9'sd3 || sy !== 9'sd0)
        fail($sformatf("OSD Mouse speed Fallback(3) D-pad: got (%0d,%0d), want (3,0)", sx, sy));
      joy1_dig_in = 14'd0;
      repeat (180) @(posedge clk);

      // Analog stick ax=+80 (base=2) across Normal (0), Slow (1), Fast (2)
      joy1_ana_in = {8'sd0, 8'sd80};
      osd_mouse_speed = 2'd0;
      wait_mouse_out_pkt(sx, sy, 40, "OSD Mouse speed Normal analog");
      if (sx !== 9'sd2 || sy !== 9'sd0)
        fail($sformatf("OSD Mouse speed Normal analog: got (%0d,%0d), want (2,0)", sx, sy));

      osd_mouse_speed = 2'd1;
      wait_mouse_out_pkt(sx, sy, 40, "OSD Mouse speed Slow analog");
      if (sx !== 9'sd1 || sy !== 9'sd0)
        fail($sformatf("OSD Mouse speed Slow analog: got (%0d,%0d), want (1,0)", sx, sy));

      osd_mouse_speed = 2'd2;
      wait_mouse_out_pkt(sx, sy, 40, "OSD Mouse speed Fast analog");
      if (sx !== 9'sd4 || sy !== 9'sd0)
        fail($sformatf("OSD Mouse speed Fast analog: got (%0d,%0d), want (4,0)", sx, sy));

      // MODE_REMAPPED uses .kmp mouse_speed (Slow=1) even when osd_mouse_speed is Fast (2).
      ioctl_index    = 16'd1;
      ioctl_download = 1'b1;
      @(posedge clk);
      kmp_write_word(11'h4A4, 16'h0012); // joy1_stick=mouse(2), .kmp mouse_speed=Slow(1)
      ioctl_download = 1'b0;
      ctrl_mode      = 3'd4; // MODE_REMAPPED
      osd_mouse_speed = 2'd2;
      repeat (180) @(posedge clk);
      wait_mouse_out_pkt(sx, sy, 40, "Remapped ignores osd_mouse_speed");
      if (sx !== 9'sd1 || sy !== 9'sd0)
        fail($sformatf("Remapped mode used osd_mouse_speed: got (%0d,%0d), want (1,0) from .kmp Slow", sx, sy));

      joy1_ana_in     = 16'd0;
      osd_mouse_speed = 2'd0;
      repeat (40) @(posedge clk);
    end

    // ==== VERDICT ====
    if (errors == 0) begin
      $display("TB_PC9821_INPUT_REMAP: PASS");
      $finish;
    end else begin
      $fatal(1, "TB_PC9821_INPUT_REMAP: FAIL (%0d errors)", errors);
    end
  end

  initial begin
    #20_000_000;
    $fatal(1, "TB_PC9821_INPUT_REMAP: TIMEOUT");
  end

endmodule

`default_nettype wire
