`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MT32PI_LCD: the MT32-Pi's display and mode popup, through the real pc9821_mt32pi_link (the framework's sys/mt32pi.sv inside), on clk_sys 90 MHz, CLK_AUDIO 24.576 MHz and clk_vid 50.336 MHz with a pixel enable every second clock. A Pi that writes its SSD1306 frame to I2C 0x3C (control byte 0x40) shows over the picture as ao486_MiSTer mixes it: with the OSD's MT32-pi info at LCD on, every frame carries the display's 128 columns from the tenth dot after DE rises (mt32pi resets hcnt eight enables after DE and registers lcd_en/lcd_pix one enable later) on the first 64 DE lines after VS rises (32 after a 512-byte write), dot (line L, column c) lit by bit L[2:0] of byte {L[5:3], c}, each of those dots {{2{pix}},R[7:2],{2{pix}},G[7:2],{2{pix}},B[7:2]} of the core's own colour and every other dot the core's colour unchanged; at No and Yes, and right after LCD on is left, no dot changes. At LCD auto the display shows after each display update for exactly two seconds of the link's clock-rate parameter (ao486's `to <= 90000000 * 2` at its 90 MHz video clock), a second update inside the hold restarts it, and with no update since the hold ran out no dot changes. At Yes, each mode report the Pi writes to I2C 0x45 (mode, ROM, SoundFont) raises info_req once with ao486's mt32_info_disp code, the `I` string's number: FluidSynth (0xA2) 1 + SoundFont, Munt (0xA1) ROM 0/1/2 as 9/10/11, any other ROM or mode 12; at No, LCD on and LCD auto a report raises no popup.
`default_nettype none

module tb_pc9821_mt32pi_lcd;
  localparam real CYCLE_SYS_NS   = 1000.0 / 90.0;
  localparam real CYCLE_AUDIO_NS = 1000.0 / 24.576;
  localparam real CYCLE_VID_NS   = 1000.0 / 50.336075;
  // the link's clock-rate parameter, scaled down so the two-second hold is 200000 clk_sys clocks
  localparam integer SYS_HZ = 100_000;
  localparam integer HOLD   = 2 * SYS_HZ;

  reg clk_sys = 1'b0, clk_audio = 1'b0, clk_vid = 1'b0;
  always #(CYCLE_SYS_NS / 2.0)   clk_sys   = ~clk_sys;
  always #(CYCLE_AUDIO_NS / 2.0) clk_audio = ~clk_audio;
  always #(CYCLE_VID_NS / 2.0)   clk_vid   = ~clk_vid;

  reg        reset = 1'b1;
  reg  [1:0] osd_info = 2'd0;

  // the Pi's side of the port: SDA open drain (either side pulls low), SCL; no I2S
  reg sda_m = 1'b1, scl_m = 1'b1;
  wire [6:0] user_out;
  wire       sda = sda_m & user_out[0];
  wire [6:0] user_in = {1'b0, 1'b0, 1'b1, scl_m, 1'b0, 1'b1, sda};

  // ---- video: a pixel enable on every second clk_vid clock; 180 dots a line, DE on dots 20-179;
  // 80 lines a frame, VS on lines 0-1, DE on lines 4-75 (72 lines, more than the display's 64)
  localparam integer H_TOTAL = 180, H_DE0 = 20;
  localparam integer V_TOTAL = 80, V_VS1 = 2, V_DE0 = 4, V_DE1 = 76;
  reg        vid_ce = 1'b0;
  reg  [7:0] hc = 8'd0;
  reg  [7:0] vc = 8'd0;
  reg        vs = 1'b0, de = 1'b0;
  reg [31:0] lfsr = 32'h4D543332;
  wire [23:0] rgb = lfsr[23:0];
  wire [7:0] hc_n = (hc == H_TOTAL - 1) ? 8'd0 : hc + 1'd1;
  wire [7:0] vc_n = (hc != H_TOTAL - 1) ? vc : (vc == V_TOTAL - 1) ? 8'd0 : vc + 1'd1;
  always @(posedge clk_vid) begin
    vid_ce <= ~vid_ce;
    if (vid_ce) begin
      hc   <= hc_n;
      vc   <= vc_n;
      vs   <= vc_n < V_VS1;
      de   <= hc_n >= H_DE0 && vc_n >= V_DE0 && vc_n < V_DE1;
      lfsr <= {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
    end
  end

  // ==== DUT ====
  wire [23:0] rgb_out;
  wire        info_req;
  wire  [3:0] info;
  /* verilator lint_off PINCONNECTEMPTY */
  pc9821_mt32pi_link #(.SYS_CLOCK_HZ(SYS_HZ)) dut (
    .clk_sys(clk_sys), .clk_audio(clk_audio),
    .clk_vid(clk_vid), .vid_ce(vid_ce), .vid_vs(vs), .vid_de(de),
    .rgb_in(rgb), .rgb_out(rgb_out),
    .osd_info(osd_info), .info_req(info_req), .info(info),
    .reset(reset),
    .osd_off(1'b0), .osd_fluidsynth(1'b0), .osd_rom(2'd0), .osd_soundfont(3'd0),
    .mpu_tx(1'b1), .uart_midi(1'b0), .level_code(5'd31),
    .user_in(user_in), .user_out(user_out),
    .use_pi(), .mpu_present(), .uart_tx(),
    .present(), .vol_code(), .pi_l(), .pi_r(), .pi_stb());
  /* verilator lint_on PINCONNECTEMPTY */

  // ==== CHECKS ====
  integer fails = 0;
  task automatic check(input bit ok, input string what);
    if (!ok) begin
      fails = fails + 1;
      $display("TB_PC9821_MT32PI_LCD: FAIL %s", what);
    end
  endtask

  task automatic sys_clocks(input integer n);
    repeat (n) @(posedge clk_sys);
  endtask

  // I2C at a half period of 24 CLK_AUDIO clocks (the slave samples every 8th clock and debounces)
  integer t_stop_cyc = 0;
  task automatic half; repeat (24) @(posedge clk_audio); endtask
  task automatic i2c_start; sda_m = 1; scl_m = 1; half; sda_m = 0; half; scl_m = 0; half; endtask
  task automatic i2c_stop;  sda_m = 0; half; scl_m = 1; half; sda_m = 1; t_stop_cyc = sys_cyc; half; endtask
  task automatic i2c_bit(input bit b, output bit seen);
    sda_m = b; half; scl_m = 1; half; seen = sda; scl_m = 0; half;
  endtask
  task automatic i2c_write(input [7:0] v, output bit acked);
    bit s;
    for (int i = 7; i >= 0; i--) i2c_bit(v[i], s);
    i2c_bit(1'b1, s);
    acked = !s;
  endtask

  // the display, as the Pi's SSD1306 driver writes it: address 0x3C, a control byte 0x40 (data), bytes
  reg  [7:0] ref_lcd [1024];
  reg        ref_sz = 1'b1;
  function automatic [7:0] pattern(input integer k, input integer salt);
    pattern = 8'((k * 37 + 11 + salt) ^ (k >> 3) ^ (salt << 2));
  endfunction
  task automatic lcd_write(input integer n, input integer salt);
    bit a;
    i2c_start;
    i2c_write({7'h3C, 1'b0}, a); check(a, "the display address 0x3C is not acknowledged");
    i2c_write(8'h40, a);
    for (int k = 0; k < n; k++) begin
      i2c_write(pattern(k, salt), a);
      ref_lcd[k] = pattern(k, salt);
    end
    i2c_stop;
    ref_sz = ((n + 2) & 512) == 0;
  endtask

  // a mode report, as the Pi writes it to 0x45: mode, ROM, SoundFont
  task automatic pi_report(input [7:0] mode, input [7:0] rom, input [7:0] sf);
    bit a;
    i2c_start;
    i2c_write({7'h45, 1'b0}, a); check(a, "the Pi address 0x45 is not acknowledged");
    i2c_write(mode, a);
    i2c_write(rom, a);
    i2c_write(sf, a);
    i2c_stop;
  endtask

  // ---- black-box overlay observer: tracks whether active LCD pixels differ from rgb_in
  integer sys_cyc = 0;
  always @(posedge clk_sys) sys_cyc <= sys_cyc + 1;

  reg     obs_valid = 1'b0, obs_on = 1'b0;
  reg     obs_seen_on = 1'b0, obs_seen_off = 1'b0;
  integer obs_last_on_cyc = 0, obs_first_off_cyc = 0;

  // ---- the picture: each sample is what gamma_fast latches at a pixel enable. Line L after VS's
  // rise, dot j counted from the first DE dot: mt32pi resets hcnt 8 enables after DE rises and
  // registers lcd_en/lcd_pix one enable after reading hcnt, so column c shows at j = c + 10; it
  // shows while hcnt < 128 and L < 64 (32 with lcd_sz clear), pixel lcd_data[{L[5:3], c}][L[2:0]].
  integer frame_lcd = 0, frame_bad = 0, frame_n = 0;
  integer s_line = -1, s_dot = 0;
  reg     s_old_de = 1'b0, s_old_vs = 1'b0;
  bit     frame_on = 1'b0;
  bit     expect_on = 1'b0;
  always @(posedge clk_vid) if (vid_ce) begin
    automatic bit   lcd_pos;
    automatic bit   lcd_here;
    automatic bit   pix;
    automatic integer c;
    automatic reg [23:0] want_on, want;
    if (!s_old_vs && vs) begin
      if (frame_on) frame_n = frame_n + 1;
      s_line = -1;
    end
    if (!s_old_de && de) begin s_line = s_line + 1; s_dot = 0; end
    else if (de) s_dot = s_dot + 1;
    c = s_dot - 10;
    lcd_pos  = de && s_line >= 0 && c >= 0 && c < 128 && (ref_sz ? s_line < 64 : s_line < 32);
    lcd_here = frame_on && lcd_pos;
    pix = lcd_pos ? ref_lcd[{s_line[5:3], c[6:0]}][s_line[2:0]] : 1'b0;
    want_on = {{2{pix}}, rgb[23:18], {2{pix}}, rgb[15:10], {2{pix}}, rgb[7:2]};
    if (lcd_pos && (want_on != rgb)) begin
      if (rgb_out == want_on) begin
        obs_valid       <= 1'b1;
        obs_on          <= 1'b1;
        obs_seen_on     <= 1'b1;
        obs_last_on_cyc <= sys_cyc;
      end else if (rgb_out == rgb) begin
        obs_valid <= 1'b1;
        obs_on    <= 1'b0;
        if (obs_seen_on && !obs_seen_off) begin
          obs_seen_off      <= 1'b1;
          obs_first_off_cyc <= sys_cyc;
        end
      end
    end
    want = (lcd_here && expect_on) ? want_on : rgb;
    if (frame_on) begin
      if (rgb_out != want) begin
        if (frame_bad < 8)
          $display("TB_PC9821_MT32PI_LCD: line %0d dot %0d in %06x out %06x want %06x", s_line, s_dot, rgb, rgb_out, want);
        frame_bad = frame_bad + 1;
      end
      if (lcd_here && expect_on) frame_lcd = frame_lcd + 1;
    end
    s_old_de <= de;
    s_old_vs <= vs;
  end

  // whole frames, from one VS rise to the next
  task automatic check_frames(input integer n, input bit on, input string what);
    @(posedge vs);
    frame_bad = 0; frame_lcd = 0; frame_n = -1; expect_on = on;
    @(negedge clk_vid); frame_on = 1'b1;
    wait (frame_n == n);
    frame_on = 1'b0;
    check(frame_bad == 0, $sformatf("%s: %0d dots differ from the expected picture", what, frame_bad));
    check(frame_lcd == (on ? n * 128 * (ref_sz ? 64 : 32) : 0),
          $sformatf("%s: %0d display dots, want %0d", what, frame_lcd, on ? n * 128 * (ref_sz ? 64 : 32) : 0));
  endtask

  // ---- the popup: hps_io latches `info` on info_req's rise (sys/hps_io.sv:324)
  integer req_n = 0;
  reg [3:0] req_code = 4'd0;
  reg old_req = 1'b0;
  always @(posedge clk_sys) begin
    old_req <= info_req;
    if (!old_req && info_req) begin req_n = req_n + 1; req_code = info; end
  end

  task automatic popup(input [7:0] mode, input [7:0] rom, input [7:0] sf, input integer want_n, input [3:0] want_code);
    integer req_n0;
    req_n0 = req_n;
    pi_report(mode, rom, sf);
    sys_clocks(400);
    check(req_n - req_n0 == want_n,
          $sformatf("info %0d, mode %02x ROM %0d SF %0d: %0d popups, want %0d", osd_info, mode, rom, sf, req_n - req_n0, want_n));
    if (want_n == 1)
      check(req_code == want_code,
            $sformatf("mode %02x ROM %0d SF %0d: info code %0d, want %0d", mode, rom, sf, req_code, want_code));
  endtask

  // ---- the auto hold: observed purely through rgb_out vs rgb_in on distinguishable LCD pixels
  task automatic sample_overlay_on(output bit is_on);
    begin
      @(negedge clk_vid);
      obs_valid = 1'b0;
      wait (obs_valid);
      is_on = obs_on;
    end
  endtask

  task automatic wait_overlay_off(output integer last_on_c, output integer first_off_c);
    begin
      wait (obs_seen_off);
      last_on_c   = obs_last_on_cyc;
      first_off_c = obs_first_off_cyc;
    end
  endtask

  bit     cur_on;
  integer t_upd, t_upd1, t_upd2, t_last_on, t_first_off;

  initial begin
    for (int k = 0; k < 1024; k++) ref_lcd[k] = 8'd0;
    sys_clocks(40);
    reset = 1'b0;
    sys_clocks(40);

    // ---- the display arrives; at No and Yes the picture is the core's own
    lcd_write(1024, 0);
    check(ref_sz, "a 1024-byte write is the 64-line display");
    osd_info = 2'd0;
    check_frames(2, 1'b0, "No");
    osd_info = 2'd1;
    check_frames(1, 1'b0, "Yes");

    // ---- LCD on: every frame carries the display
    osd_info = 2'd2;
    sys_clocks(10);
    check_frames(3, 1'b1, "LCD on");

    // a 512-byte write: the 32-line display, the first half rewritten
    lcd_write(512, 77);
    check(!ref_sz, "a 512-byte write is the 32-line display");
    sys_clocks(10);
    check_frames(2, 1'b1, "LCD on, 32 lines");
    lcd_write(1024, 5);
    sys_clocks(10);
    check_frames(1, 1'b1, "LCD on, rewritten");

    // ---- LCD auto: off until an update, on for two seconds after the last one, then off
    osd_info = 2'd3;
    sys_clocks(10);
    @(negedge clk_vid);
    obs_seen_on  = 1'b0;
    obs_seen_off = 1'b0;
    sample_overlay_on(cur_on);
    check(cur_on, "LCD auto drops the display inside the last update's hold");
    wait_overlay_off(t_last_on, t_first_off);
    check_frames(1, 1'b0, "LCD auto, no update");

    @(negedge clk_vid);
    obs_seen_on  = 1'b0;
    obs_seen_off = 1'b0;
    lcd_write(4, 9);
    t_upd = t_stop_cyc;
    sys_clocks(10);
    check_frames(2, 1'b1, "LCD auto, just updated");
    wait_overlay_off(t_last_on, t_first_off);
    check((t_first_off - t_upd) >= HOLD,
          $sformatf("LCD auto: display turned off early at %0d clk_sys, want >= %0d", t_first_off - t_upd, HOLD));
    check((t_last_on - t_upd) <= HOLD + 400,
          $sformatf("LCD auto: display stayed on past hold (%0d clk_sys, want <= %0d)", t_last_on - t_upd, HOLD + 400));
    check((t_last_on - t_upd) >= HOLD - 12_000,
          $sformatf("LCD auto: last observed ON pixel too early (%0d clk_sys, want >= %0d)", t_last_on - t_upd, HOLD - 12_000));
    check((t_first_off - t_upd) <= HOLD + 12_000,
          $sformatf("LCD auto: first observed OFF pixel too late (%0d clk_sys, want <= %0d)", t_first_off - t_upd, HOLD + 12_000));
    check_frames(1, 1'b0, "LCD auto, hold run out");

    // a second update inside the hold restarts it
    @(negedge clk_vid);
    obs_seen_on  = 1'b0;
    obs_seen_off = 1'b0;
    lcd_write(4, 13);
    t_upd1 = t_stop_cyc;
    sys_clocks(HOLD / 2);
    sample_overlay_on(cur_on);
    check(cur_on, "LCD auto: the display went off inside the hold");
    @(negedge clk_vid);
    obs_seen_off = 1'b0;
    lcd_write(4, 21);
    t_upd2 = t_stop_cyc;
    wait_overlay_off(t_last_on, t_first_off);
    check((t_first_off - t_upd1) > HOLD + HOLD / 2,
          $sformatf("LCD auto: a second update did not restart the hold (%0d clocks from first update)", t_first_off - t_upd1));
    check((t_first_off - t_upd2) >= HOLD && (t_last_on - t_upd2) <= HOLD + 400,
          $sformatf("LCD auto: restarted hold window [%0d..%0d] did not bracket %0d",
                    t_last_on - t_upd2, t_first_off - t_upd2, HOLD));

    // ---- LCD on to No: the overlay goes at once
    osd_info = 2'd2; sys_clocks(10);
    osd_info = 2'd0; sys_clocks(10);
    check_frames(1, 1'b0, "No after LCD on");

    // ---- No -> LCD auto while hold is non-zero: overlay must appear until hold expires
    osd_info = 2'd0; sys_clocks(10);
    @(negedge clk_vid);
    obs_seen_on  = 1'b0;
    obs_seen_off = 1'b0;
    lcd_write(4, 33);
    sys_clocks(100);
    osd_info = 2'd3;
    sys_clocks(20);
    sample_overlay_on(cur_on);
    check(cur_on, "LCD auto after No with non-zero hold stayed dark");
    if (cur_on) begin
      wait_overlay_off(t_last_on, t_first_off);
      check_frames(1, 1'b0, "LCD auto after No, hold run out");
    end

    // ---- the popup: only at Yes, once per mode report, coded as ao486's mt32_info_disp
    osd_info = 2'd1;
    popup(8'hA2, 8'd0, 8'd5, 1, 4'd6);
    popup(8'hA2, 8'd1, 8'd0, 1, 4'd1);
    popup(8'hA2, 8'd0, 8'd7, 1, 4'd8);
    popup(8'hA1, 8'd0, 8'd3, 1, 4'd9);
    popup(8'hA1, 8'd1, 8'd0, 1, 4'd10);
    popup(8'hA1, 8'd2, 8'd0, 1, 4'd11);
    popup(8'hA1, 8'd3, 8'd0, 1, 4'd12);
    popup(8'hA1, 8'd4, 8'd0, 1, 4'd12);
    popup(8'hA0, 8'd0, 8'd0, 1, 4'd12);
    for (int m = 0; m < 4; m++) if (m != 1) begin
      osd_info = 2'(m);
      popup(8'hA2, 8'd0, 8'd2, 0, 4'd0);
    end

    // ==== VERDICT ====
    if (fails == 0) $display("TB_PC9821_MT32PI_LCD: PASS");
    else $fatal(1, "TB_PC9821_MT32PI_LCD: %0d checks failed", fails);
    $finish;
  end

  initial begin
    #400ms;
    $fatal(1, "TB_PC9821_MT32PI_LCD: timeout");
  end
endmodule

`default_nettype wire
