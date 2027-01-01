// Connects an MT32-Pi on the user port: MIDI out to the Pi, its I2S audio back, and its SSD1306
// display overlay / OSD mode popup. Thin structural wrapper joining the frozen framework core
// `sys/mt32pi.sv` (`u_mt32pi`), three single-clock leaves (`u_ctrl` on `clk_sys`, `u_audio` on
// `clk_audio`, `u_vid` on `clk_vid`), and the explicit CDC primitives between them.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Three independent clock domains: `clk_sys` (control/OSD/MIDI/reset), `clk_audio` (I2S/I2C
//      slave and sample outputs), and `clk_vid` (display scanout and RGB overlay mux).
//    - `SYS_CLOCK_HZ` defaults to 0 and MUST be overridden to `clk_sys` in Hz (forwarded to
//      `u_ctrl`, which enforces `1..1_000_000_000` Hz at elaboration).
//    - `reset` (`clk_sys`) is 4-phase pulse-stretched into `clk_audio` via `u_ctrl`/`reset_sync`/
//      `reset_ack_sync` (with pending latch for back-to-back short resets).
// 2. Handshake:
//    - `clk_sys`: `avail_sync` produces `present` from `u_mt32pi.mt32_available`; `u_ctrl` handles
//      gating (`use_pi`, `mpu_present`, `uart_tx`, `vol_code`, `req_sys`) and OSD popup/LCD hold
//      (`info_req` 1-cycle pulse with `info` in `1..12` = `pc9821_osd_pkg::TOAST_MT32_*`).
//      `vol_code` stays in `clk_sys` for `pc9821_audio_mix.sv`'s `level_cdc`.
//    - `clk_audio`: `u_mt32pi` handles I2C slave (`0x45`/`0x3C`) and I2S shift; `u_audio`
//      synchronizes raw I2S pins via 2-FF sync and emits 1-cycle `pi_stb` (suppressed during
//      `reset_audio` + 2-cycle drain) and combinational `ev_audio` for `ev_cdc`.
//    - `clk_vid`: `u_mt32pi` scans the SSD1306 buffer on `vid_ce`; `u_vid` syncs `lcd_on` into
//      `clk_vid` and blends active overlay pixels onto `rgb_out`.
// 3. Latency & Mode Asymmetry:
//    - `pi_stb` pulses 1 `clk_audio` cycle, exactly 2 `clk_audio` cycles after `sys/mt32pi.sv:133`
//      commits `pi_r` (note `u_mt32pi` shifts I2S from raw async `user_in` while `u_audio` derives
//      `pi_stb` from 2-FF synchronized pins).
//    - `req_cdc`/`ev_cdc` round-trip latency >= 2 dest + 2 src cycles (coalescing; STA skew-bounded).
//    - Frozen `sys/` notes: `sys/mt32pi.sv:56` drives `USER_OUT[1] = midi_tx` combinationally;
//      `sys/mt32pi.sv:278` reads `mt32_available` directly in `CLK_VIDEO`.
// 4. Packing / Valid Ranges:
//    - `rgb_in`/`rgb_out[23:0]` = `{R[7:0], G[7:0], B[7:0]}`.
//    - `osd_info[1:0]`: `0` = No, `1` = Yes (popup), `2` = LCD on, `3` = LCD auto.
//    - `level_code`/`vol_code[4:0]`: `0` = mute, `1..31` = `-60..0 dB` in 2 dB steps.
//    - `user_in[6:0]`: `[0]`=SDA, `[3]`=SCL, `[6:5,2]`=straight BCLK/WS/SDAT, `[4,2,5]`=crossed.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_mt32pi_link #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire        clk_sys,
    input  wire        clk_audio,
    input  wire        clk_vid,
    input  wire        vid_ce,
    input  wire        vid_vs,
    input  wire        vid_de,
    input  wire [23:0] rgb_in,
    output wire [23:0] rgb_out,
    input  wire  [1:0] osd_info,
    output wire        info_req,
    output wire  [3:0] info,
    input  wire        reset,
    input  wire        osd_off,
    input  wire        osd_fluidsynth,
    input  wire  [1:0] osd_rom,
    input  wire  [2:0] osd_soundfont,
    input  wire        mpu_tx,
    input  wire        uart_midi,
    input  wire  [4:0] level_code,
    input  wire  [6:0] user_in,
    output wire  [6:0] user_out,
    output wire        use_pi,
    output wire        mpu_present,
    output wire        uart_tx,
    output wire        present,
    output wire  [4:0] vol_code,
    output wire [15:0] pi_l,
    output wire [15:0] pi_r,
    output wire        pi_stb            // 1-cycle strobe, 2 clk_audio cycles after sys commits pi_r
);

  // Inter-domain & leaf interconnect wires.
  wire       reset_hold;
  wire       reset_audio;
  wire       reset_ack;
  wire       available_audio;
  wire [5:0] req_sys;
  wire [5:0] req_audio;
  wire [5:0] ev_audio;
  wire [5:0] ev_sys;
  wire       midi_tx_pi;
  wire       lcd_on;
  wire [7:0] pi_mode;
  wire [7:0] pi_rom;
  /* verilator lint_off UNUSEDSIGNAL */   // the popup names SoundFonts 0-7 (ao486)
  wire [7:0] pi_sf;
  /* verilator lint_on UNUSEDSIGNAL */
  wire       pi_newmode;
  wire       lcd_en;
  wire       lcd_pix;
  wire       lcd_update;

  // clk_sys domain leaf: reset stretch, MIDI/UART/volume gating, OSD popup & LCD hold FSM.
  pc9821_mt32pi_ctrl #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ)) u_ctrl (
      .clk_sys       (clk_sys),
      .reset         (reset),
      .available_sys (present),
      .osd_off       (osd_off),
      .osd_info      (osd_info),
      .osd_fluidsynth(osd_fluidsynth),
      .osd_rom       (osd_rom),
      .osd_soundfont (osd_soundfont),
      .mpu_tx        (mpu_tx),
      .uart_midi     (uart_midi),
      .level_code    (level_code),
      .ev_sys        (ev_sys),
      .reset_ack     (reset_ack),
      .reset_hold    (reset_hold),
      .req_sys       (req_sys),
      .use_pi        (use_pi),
      .mpu_present   (mpu_present),
      .uart_tx       (uart_tx),
      .midi_tx_pi    (midi_tx_pi),
      .vol_code      (vol_code),
      .lcd_on        (lcd_on),
      .info_req      (info_req),
      .info          (info)
  );

  // Explicit CDC primitives between clk_sys and clk_audio.
  synchronizer reset_sync (
      .clk(clk_audio),
      .in (reset_hold),
      .out(reset_audio)
  );
  synchronizer reset_ack_sync (
      .clk(clk_sys),
      .in (reset_audio),
      .out(reset_ack)
  );
  synchronizer avail_sync (
      .clk(clk_sys),
      .in (available_audio),
      .out(present)
  );
  cdc_vector_handshake_continuous #(.DATA_WIDTH(6)) req_cdc (
      .clk_in  (clk_sys),
      .clk_out (clk_audio),
      .data_in (req_sys),
      .data_out(req_audio)
  );
  // sys/mt32pi.sv drives mt32_lcd_update (line 197) and mt32_newmode (line 238) as toggles,
  // so cdc_vector_handshake_continuous transfers them coherently alongside info_audio.
  cdc_vector_handshake_continuous #(.DATA_WIDTH(6)) ev_cdc (
      .clk_in  (clk_audio),
      .clk_out (clk_sys),
      .data_in (ev_audio),
      .data_out(ev_sys)
  );

  // Frozen MiSTer framework I2C/I2S/LCD receiver (sys/mt32pi.sv).
  /* verilator lint_off PINCONNECTEMPTY */
  mt32pi u_mt32pi (
      .CLK_AUDIO      (clk_audio),
      .CLK_VIDEO      (clk_vid),
      .CE_PIXEL       (vid_ce),
      .VGA_VS         (vid_vs),
      .VGA_DE         (vid_de),
      .USER_IN        (user_in),
      .USER_OUT       (user_out),
      .reset          (reset_audio),
      .midi_tx        (midi_tx_pi),
      .midi_rx        (),
      .mt32_i2s_r     (pi_r),
      .mt32_i2s_l     (pi_l),
      .mt32_available (available_audio),
      .mt32_mode_req  (req_audio[5]),
      .mt32_rom_req   (req_audio[4:3]),
      .mt32_sf_req    ({5'd0, req_audio[2:0]}),
      .mt32_mode      (pi_mode),
      .mt32_rom       (pi_rom),
      .mt32_sf        (pi_sf),
      .mt32_newmode   (pi_newmode),
      .mt32_lcd_en    (lcd_en),
      .mt32_lcd_pix   (lcd_pix),
      .mt32_lcd_update(lcd_update)
  );
  /* verilator lint_on PINCONNECTEMPTY */

  // clk_audio domain leaf: 2-FF I2S pin sync, cable-cross/WS-edge strobe, toast code encoder.
  pc9821_mt32pi_audio u_audio (
      .clk_audio        (clk_audio),
      .reset_audio      (reset_audio),
      .pin_bclk_straight(user_in[6]),
      .pin_ws_straight  (user_in[5]),
      .pin_bclk_crossed (user_in[4]),
      .pin_ws_crossed   (user_in[2]),
      .pi_mode          (pi_mode),
      .pi_rom           (pi_rom),
      .pi_sf            (pi_sf[2:0]),
      .pi_newmode       (pi_newmode),
      .lcd_update       (lcd_update),
      .pi_stb           (pi_stb),
      .ev_audio         (ev_audio)
  );

  // clk_vid domain leaf: lcd_on synchronizer + 2-bit-high RGB overlay mux.
  pc9821_mt32pi_vid u_vid (
      .clk_vid   (clk_vid),
      .lcd_on_sys(lcd_on),
      .lcd_en    (lcd_en),
      .lcd_pix   (lcd_pix),
      .rgb_in    (rgb_in),
      .rgb_out   (rgb_out)
  );

endmodule

`default_nettype wire
