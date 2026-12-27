`timescale 1ns/1ps

// ==== WHAT THIS PROVES ====
// TB_PC9821_MT32PI_LINK: an MT32-Pi on the user port, through the real pc9821_mt32pi_link (the framework's sys/mt32pi.sv inside) and the real pc9821_audio_mix, on clk_sys 90 MHz and CLK_AUDIO 24.576 MHz. With no Pi the MPU-PC98II follows UART mode alone (present only in MIDI mode, its MIDI line on the UART), the user port's MIDI pin stays idle while the MPU line toggles, and the mix carries nothing from the port. A Pi that addresses the core at I2C 0x45 (as the framework's slave answers it) makes the link present within a few clk_sys clocks: the MPU card is then present in any UART mode, its MIDI line drives USER_OUT[1] bit for bit while the UART line is held idle, and an I2C read returns the framework's request bytes, 0xA0 (reset) with the OSD's Munt ROM and SoundFont the first time after a machine reset, then 0xA1 (Munt) or 0xA2 (FluidSynth) as the OSD selects, with the ROM and SoundFont codes as set. I2S words clocked in on the straight cable (WS on pin 5, data on pin 2, BCLK on pin 6) arrive as the link's left and right samples (WS low = left) and in the mix at the OSD level's gain - 0 dB exactly the sample, -6 dB the sample times 10^(-6/20) within 1.5 LSB, Off silence - on both channels, signed. With the OSD's MT32-pi field at Off, the Pi stays present but the MPU line goes back to the UART (and the card to UART mode alone), USER_OUT[1] holds idle and the mix drops the Pi's audio. A machine reset of three clk_sys clocks placed just after a CLK_AUDIO edge (33 ns, under one CLK_AUDIO period: the shortest reset the core makes) still reaches the Pi: its next poll returns 0xA0, the one after it the OSD's mode again.
`default_nettype none

module tb_pc9821_mt32pi_link;
  localparam real CYCLE_SYS_NS   = 1000.0 / 90.0;
  localparam real CYCLE_AUDIO_NS = 1000.0 / 24.576;

  reg clk_sys = 1'b0, clk_audio = 1'b0;
  always #(CYCLE_SYS_NS / 2.0)   clk_sys   = ~clk_sys;
  always #(CYCLE_AUDIO_NS / 2.0) clk_audio = ~clk_audio;

  reg        reset = 1'b1;
  realtime   audio_edge_t = 0.0;
  always @(posedge clk_audio) audio_edge_t = $realtime;
  reg        osd_off = 1'b0, osd_fluid = 1'b0;
  reg  [1:0] osd_rom = 2'd0;
  reg  [2:0] osd_sf = 3'd0;
  reg        mpu_tx = 1'b1;
  reg        uart_midi = 1'b0;
  reg  [4:0] level = 5'd31;

  // the Pi's side of the port: SDA open drain (either side pulls low), SCL, I2S on the straight cable
  reg sda_m = 1'b1, scl_m = 1'b1, bclk = 1'b0, ws = 1'b0, sdat = 1'b0;
  wire [6:0] user_out;
  wire       sda = sda_m & user_out[0];
  wire [6:0] user_in = {bclk, ws, 1'b1, scl_m, sdat, 1'b1, sda};

  // ==== DUT ====
  wire        use_pi, present, mpu_present, uart_tx;
  wire  [4:0] vol_code;
  wire [15:0] pi_l, pi_r;
  pc9821_mt32pi_link #(.SYS_CLOCK_HZ(90_000_000)) dut (
    .clk_sys(clk_sys), .clk_audio(clk_audio), .reset(reset),
    .clk_vid(1'b0), .vid_ce(1'b0), .vid_vs(1'b0), .vid_de(1'b0), .rgb_in(24'd0), .rgb_out(),
    .osd_info(2'd0), .info_req(), .info(),
    .osd_off(osd_off), .osd_fluidsynth(osd_fluid), .osd_rom(osd_rom), .osd_soundfont(osd_sf),
    .mpu_tx(mpu_tx), .uart_midi(uart_midi), .level_code(level),
    .user_in(user_in), .user_out(user_out),
    .use_pi(use_pi), .mpu_present(mpu_present), .uart_tx(uart_tx),
    .present(present), .vol_code(vol_code), .pi_l(pi_l), .pi_r(pi_r));

  wire [19:0] mix_l, mix_r;
  wire        mix_v;
  pc9821_audio_mix u_mix (
    .clk_sys(clk_sys), .clk_audio(clk_audio),
    .out_level(2'd0),
    .snd86_level(5'd31), .beep_level(5'd31),
    .vol_cd_l(5'd0), .vol_cd_r(5'd0), .vol_mt32(vol_code),
    .vol_voice_l(5'd31), .vol_voice_r(5'd31),
    .vol_spk(2'd0), .vol_en_cd(2'd0),
    .sample_86_l(20'd0), .sample_86_r(20'd0),
    .cdda_l(20'd0), .cdda_r(20'd0), .mt32_in_l({{4{pi_l[15]}}, pi_l}), .mt32_in_r({{4{pi_r[15]}}, pi_r}),
    .beep_on(1'b0), .speaker(1'b0), .beep_vol(2'd0),
    .mix_dry_l(mix_l), .mix_dry_r(mix_r), .valid(mix_v));

  // ==== CHECKS ====
  integer fails = 0;
  task automatic check(input bit ok, input string what);
    if (!ok) begin
      fails = fails + 1;
      $display("TB_PC9821_MT32PI_LINK: FAIL %s", what);
    end
  endtask

  task automatic sys_clocks(input integer n);
    repeat (n) @(posedge clk_sys);
  endtask

  // I2C at a half period of 48 CLK_AUDIO clocks (the slave samples every 8th clock and debounces)
  task automatic half; repeat (48) @(posedge clk_audio); endtask
  task automatic i2c_start; sda_m = 1; scl_m = 1; half; sda_m = 0; half; scl_m = 0; half; endtask
  task automatic i2c_stop;  sda_m = 0; half; scl_m = 1; half; sda_m = 1; half; endtask
  task automatic i2c_bit(input bit b, output bit seen);
    sda_m = b; half; scl_m = 1; half; seen = sda; scl_m = 0; half;
  endtask
  task automatic i2c_write(input [7:0] v, output bit acked);
    bit s;
    for (int i = 7; i >= 0; i--) i2c_bit(v[i], s);
    i2c_bit(1'b1, s);
    acked = !s;
  endtask
  task automatic i2c_read(input bit last, output [7:0] v);
    bit s;
    for (int i = 7; i >= 0; i--) begin i2c_bit(1'b1, s); v[i] = s; end
    i2c_bit(last, s);
  endtask
  task automatic pi_poll(output [7:0] m, output [7:0] r, output [7:0] f, output bit acked);
    i2c_start;
    i2c_write({7'h45, 1'b1}, acked);
    i2c_read(1'b0, m);
    i2c_read(1'b0, r);
    i2c_read(1'b1, f);
    i2c_stop;
  endtask

  // I2S: 8 CLK_AUDIO clocks per BCLK half, MSB first, WS changes for the last bit of the word before
  task automatic i2s_half; repeat (8) @(posedge clk_audio); endtask
  task automatic i2s_word(input [15:0] w, input bit w_ws, input bit next_ws);
    for (int i = 15; i >= 0; i--) begin
      bclk = 0; sdat = w[i]; ws = (i == 0) ? next_ws : w_ws;
      i2s_half; bclk = 1; i2s_half;
    end
  endtask
  task automatic i2s_frames(input [15:0] l, input [15:0] r, input integer n);
    repeat (n) begin
      i2s_word(l, 1'b0, 1'b1);
      i2s_word(r, 1'b1, 1'b0);
    end
  endtask

  // the mix output after the level settles: two full volume-stage rounds after a few valids
  task automatic mix_settle;
    repeat (64) @(posedge clk_audio);
    repeat (24) @(posedge mix_v);
    @(posedge clk_audio);
  endtask

  function automatic bit near_db(input [19:0] got, input [15:0] s, input real db);
    real w;
    w = $itor($signed(s)) * (10.0 ** (db / 20.0));
    near_db = ($itor($signed(got)) - w <= 1.5) && (w - $itor($signed(got)) <= 1.5);
  endfunction

  bit        acked;
  reg  [7:0] m, r, f;
  integer    toggles;

  initial begin
    sys_clocks(40);
    reset = 1'b0;
    sys_clocks(40);

    // ---- no Pi: the card follows UART mode, the port's MIDI pin is idle, the mix is silent
    check(!present && !use_pi, "a Pi is reported with nothing on the port");
    check(!mpu_present, "the MPU card is present with UART mode not MIDI and no Pi");
    uart_midi = 1'b1; sys_clocks(2);
    check(mpu_present, "the MPU card is absent in MIDI mode");
    toggles = 0;
    repeat (16) begin
      mpu_tx = ~mpu_tx; sys_clocks(3);
      if (uart_tx !== mpu_tx) toggles = toggles + 1;
      check(user_out[1] === 1'b1, "USER_OUT[1] carries MIDI with no Pi present");
    end
    check(toggles == 0, "the UART does not carry the MPU line in MIDI mode with no Pi");
    mpu_tx = 1'b1;
    uart_midi = 1'b0;
    i2s_frames(16'h1234, 16'hBEEF, 4);
    mix_settle;
    check(mix_l === 16'd0 && mix_r === 16'd0, "the mix carries the port's I2S with no Pi present");

    // ---- the Pi addresses the core: present, the card appears, MIDI goes to the port
    osd_rom = 2'd2; osd_sf = 3'd5; osd_fluid = 1'b0;
    sys_clocks(200);
    pi_poll(m, r, f, acked);
    check(acked, "the core does not acknowledge I2C address 0x45");
    sys_clocks(8);
    check(present && use_pi, "the link is not present after the Pi addressed it");
    check(mpu_present, "the MPU card is absent with a Pi in use");
    check(m === 8'hA0, $sformatf("first poll after reset: mode request %02x, want A0 (reset)", m));
    check(r === 8'h02, $sformatf("first poll: ROM request %02x, want 02 (CM-32L)", r));
    check(f === 8'h05, $sformatf("first poll: SoundFont request %02x, want 05", f));
    pi_poll(m, r, f, acked);
    check(m === 8'hA1, $sformatf("second poll: mode request %02x, want A1 (Munt)", m));
    osd_fluid = 1'b1; osd_rom = 2'd1; osd_sf = 3'd7;
    sys_clocks(200);
    pi_poll(m, r, f, acked);
    check(m === 8'hA2 && r === 8'h01 && f === 8'h07,
          $sformatf("FluidSynth poll: %02x %02x %02x, want A2 01 07", m, r, f));

    // The shortest machine reset the core makes (a disk-change request through reset_align: three
    // clk_sys clocks, 33 ns, under one CLK_AUDIO period), placed just after a CLK_AUDIO edge.
    pi_poll(m, r, f, acked);
    check(m === 8'hA2, $sformatf("poll before the short reset: mode request %02x, want A2", m));
    do @(posedge clk_sys); while ($realtime - audio_edge_t > CYCLE_SYS_NS / 2.0);
    reset <= 1'b1;
    sys_clocks(3);
    reset <= 1'b0;
    sys_clocks(200);
    pi_poll(m, r, f, acked);
    check(m === 8'hA0, $sformatf("first poll after a 3-clock reset: mode request %02x, want A0 (reset)", m));
    pi_poll(m, r, f, acked);
    check(m === 8'hA2, $sformatf("second poll after the short reset: mode request %02x, want A2", m));

    uart_midi = 1'b1;
    toggles = 0;
    repeat (16) begin
      mpu_tx = ~mpu_tx; sys_clocks(3);
      if (user_out[1] !== mpu_tx) toggles = toggles + 1;
      check(uart_tx === 1'b1, "the UART line moves while the Pi is used");
    end
    check(toggles == 0, "USER_OUT[1] does not follow the MPU line with the Pi in use");
    mpu_tx = 1'b1;
    uart_midi = 1'b0;

    // ---- the Pi's I2S: the samples and the mix at 0 dB, -6 dB and Off
    level = 5'd31;
    i2s_frames(16'h1234, 16'hBEEF, 4);
    check(pi_l === 16'h1234 && pi_r === 16'hBEEF,
          $sformatf("I2S words %04x/%04x arrive as %04x/%04x", 16'h1234, 16'hBEEF, pi_l, pi_r));
    mix_settle;
    check(mix_l === 20'h01234 && mix_r === 20'hFBEEF,
          $sformatf("0 dB mix %05x/%05x, want 01234/FBEEF", mix_l, mix_r));
    level = 5'd28;
    mix_settle;
    check(near_db(mix_l, 16'h1234, -6.0) && near_db(mix_r, 16'hBEEF, -6.0),
          $sformatf("-6 dB mix %05x/%05x, want 1234/BEEF at -6 dB +-1.5", mix_l, mix_r));
    level = 5'd0;
    mix_settle;
    check(mix_l === 16'd0 && mix_r === 16'd0, "the mix carries the Pi at level Off");
    level = 5'd31;

    // ---- OSD Off: the Pi stays present, MIDI goes back to the UART, the mix drops it
    osd_off = 1'b1;
    sys_clocks(4);
    check(present && !use_pi, "OSD Off does not release the Pi");
    check(!mpu_present, "the MPU card stays with OSD Off and UART mode not MIDI");
    uart_midi = 1'b1;
    toggles = 0;
    repeat (16) begin
      mpu_tx = ~mpu_tx; sys_clocks(3);
      if (uart_tx !== mpu_tx) toggles = toggles + 1;
      check(user_out[1] === 1'b1, "USER_OUT[1] carries MIDI with the OSD at Off");
    end
    check(toggles == 0, "the UART does not carry the MPU line with the OSD at Off");
    mpu_tx = 1'b1;
    mix_settle;
    check(mix_l === 16'd0 && mix_r === 16'd0, "the mix carries the Pi with the OSD at Off");

    // ==== VERDICT ====
    if (fails != 0) $fatal(1, "TB_PC9821_MT32PI_LINK: FAIL (%0d)", fails);
    $display("TB_PC9821_MT32PI_LINK: PASS");
    $finish;
  end

  initial begin
    #(200_000_000);
    $fatal(1, "TB_PC9821_MT32PI_LINK: FAIL timeout");
  end
endmodule

`default_nettype wire
