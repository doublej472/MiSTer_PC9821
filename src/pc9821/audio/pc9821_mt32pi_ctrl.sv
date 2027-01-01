// System-clock-domain control leaf for the MT32-Pi link: reset pulse-stretch handshake,
// MIDI/UART/volume gating, and OSD popup / 2-second LCD auto-hide FSM (`clk_sys` domain).
//
// Menu gating and popup/LCD hold policy follow ao486_MiSTer `ao486.sv:810` (`mt32_use`), with
// the UART line idling high while the Pi is used and the Pi's MIDI line idling high otherwise.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single clock `clk_sys`. `SYS_CLOCK_HZ` defaults to 0 and MUST be overridden to a valid
//      rate in `1..1_000_000_000` Hz (Quartus-17-safe elaboration guard + `HOLD_W >= 1`).
//    - `reset` drives a 4-phase pulse-stretch handshake (`reset_hold`/`reset_ack`) with a pending
//      latch (`reset_pend`, R3/R7): `reset_hold` rises when `!reset_hold && !reset_ack` and holds
//      until `!reset && reset_ack`. A new `reset` arriving while `reset_hold==0 && reset_ack==1`
//      (prior ack still draining) sets `reset_pend`, launching a fresh stretch as soon as
//      `reset_ack` falls without deadlocking or losing short resets.
//    - The OSD popup / LCD hold registers intentionally keep power-up initializers rather than
//      resetting on guest `reset`, so toggle-edge tracking stays aligned with `ev_sys[5:4]` and
//      warm resets neither emit spurious popups nor cut short an active LCD hold.
// 2. Control & MIDI/Volume Gating (`available_sys`, `osd_off`, `osd_fluidsynth`, `osd_rom[1:0]`,
//    `osd_soundfont[2:0]`, `mpu_tx`, `uart_midi`, `level_code[4:0]`, `reset_ack` -> `reset_hold`,
//    `req_sys[5:0]`, `use_pi`, `mpu_present`, `uart_tx`, `midi_tx_pi`, `vol_code[4:0]`):
//    - 0-cycle combinational gating outputs (`req_sys`, `use_pi`, `mpu_present`, `uart_tx`,
//      `midi_tx_pi`, `vol_code`); `reset_hold` is 1-cycle registered.
//    - `use_pi = available_sys && !osd_off`.
//    - `vol_code` is intentionally `clk_sys`-domain because `pc9821_audio_mix.sv` CDCs `vol_mt32`
//      via `level_cdc`; gated to `5'd0` (mute) when `!use_pi`.
//    - `mpu_present = uart_midi || use_pi`; `uart_tx = mpu_tx || use_pi`.
//    - `midi_tx_pi = mpu_tx || !use_pi` drives `USER_OUT[1]` directly in `sys/mt32pi.sv:56`
//      (combinational output pin, not sampled by `CLK_AUDIO`).
//    - `req_sys[5:0]` = `{osd_fluidsynth, osd_rom, osd_soundfont}` for vector CDC to audio domain.
// 3. OSD Popup & LCD Auto-Hide FSM (`osd_info[1:0]`, `ev_sys[5:0]` -> `lcd_on`, `info_req`,
//    `info[3:0]`):
//    - All FSM outputs (`lcd_on`, `info_req`, `info`, `hold`) are 1-cycle registered on `clk_sys`.
//    - `ev_sys[5]` toggle (`update_ev`) reloads `hold` to `LCD_HOLD = 2 * SYS_CLOCK_HZ`
//      (retrigger wins over decrement, R1/R3/R4).
//    - `ev_sys[4]` toggle pulses `info_req` for 1 `clk_sys` cycle when `osd_info == 2'd1`;
//      `info` continuously tracks `ev_sys[3:0]` (1-cycle registered).
//    - `lcd_on` is high when `osd_info == 2'd2` (LCD on) or while `osd_info == 2'd3` (LCD auto)
//      during an update or non-zero `hold` (matching ao486 `to != 0`).
// 4. Packing / Valid Ranges & Invariants:
//    - `osd_info[1:0]`: `0` = No, `1` = Yes (popup), `2` = LCD on, `3` = LCD auto.
//    - `level_code[4:0]` / `vol_code[4:0]`: `0` = mute, `1..31` = `-60..0 dB` in 2 dB steps.
//    - `ev_sys[5:0]` = `{lcd_update, pi_newmode, info_code[3:0]}`.
//    - Simulation-only `$fatal` checks enforce `hold <= LCD_HOLD` and `info` within
//      `TOAST_MT32_MIN..TOAST_MT32_MAX` whenever `info_req` asserts.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_mt32pi_ctrl #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire       clk_sys,
    input  wire       reset,
    input  wire       available_sys,
    input  wire       osd_off,
    input  wire [1:0] osd_info,
    input  wire       osd_fluidsynth,
    input  wire [1:0] osd_rom,
    input  wire [2:0] osd_soundfont,
    input  wire       mpu_tx,
    input  wire       uart_midi,
    input  wire [4:0] level_code,
    input  wire [5:0] ev_sys,
    input  wire       reset_ack,
    output wire       reset_hold,
    output wire [5:0] req_sys,
    output wire       use_pi,
    output wire       mpu_present,
    output wire       uart_tx,
    output wire       midi_tx_pi,
    output wire [4:0] vol_code,
    output wire       lcd_on,
    output wire       info_req,
    output wire [3:0] info
);

  import pc9821_osd_pkg::*;

  generate
    if (SYS_CLOCK_HZ < 1 || SYS_CLOCK_HZ > 1_000_000_000) begin : g_bad_sysclk
      pc9821_mt32pi_ctrl_requires_valid_sys_clock_hz bad_sysclk ();
    end
  endgenerate

  localparam integer LCD_HOLD = (SYS_CLOCK_HZ >= 1 && SYS_CLOCK_HZ <= 1_000_000_000)
                                ? (2 * SYS_CLOCK_HZ) : 1;
  localparam integer HOLD_W   = ($clog2(LCD_HOLD + 1) < 1) ? 1 : $clog2(LCD_HOLD + 1);

  /* verilator lint_off PROCASSINIT */   // internal power-up values (tools/check/check_powerup_init.py)
  reg              reset_hold_r = 1'b0;
  reg              reset_pend   = 1'b0;
  reg              old_update   = 1'b0;
  reg              old_newmode  = 1'b0;
  reg [HOLD_W-1:0] hold         = '0;
  reg              lcd_on_r     = 1'b0;
  reg              info_req_r   = 1'b0;
  reg        [3:0] info_r       = 4'd0;
  /* verilator lint_on PROCASSINIT */

  // 4-phase pulse-stretch handshake with pending latch (R2/R3/R7): a fresh reset arriving while
  // reset_ack is still high from a prior reset defers into reset_pend until reset_ack falls.
  wire launch_reset = !reset_hold_r && !reset_ack && (reset || reset_pend);
  wire clear_reset  =  reset_hold_r &&  reset_ack && !reset;

  always @(posedge clk_sys) begin
    reset_hold_r <= launch_reset ? 1'b1 : clear_reset ? 1'b0 : reset_hold_r;
    reset_pend   <= launch_reset ? 1'b0 : (reset && !reset_hold_r && reset_ack) ? 1'b1 : reset_pend;
  end

  assign reset_hold  = reset_hold_r;
  assign req_sys     = {osd_fluidsynth, osd_rom, osd_soundfont};
  assign use_pi      = available_sys && !osd_off;
  assign vol_code    = use_pi ? level_code : 5'd0;
  assign mpu_present = uart_midi || use_pi;
  assign uart_tx     = mpu_tx || use_pi;
  assign midi_tx_pi  = mpu_tx || !use_pi;

  wire update_ev  = ev_sys[5] ^ old_update;
  wire newmode_ev = ev_sys[4] ^ old_newmode;

  // R1/R3/R4: retrigger (`update_ev`) explicitly wins over decrement on `hold`.
  always @(posedge clk_sys) begin
    old_update  <= ev_sys[5];
    old_newmode <= ev_sys[4];
    info_req_r  <= newmode_ev && (osd_info == 2'd1);
    info_r      <= ev_sys[3:0];
    hold        <= update_ev ? HOLD_W'(LCD_HOLD) : (hold != '0) ? hold - 1'd1 : hold;
    lcd_on_r    <= (osd_info == 2'd2) || (osd_info == 2'd3 && (update_ev || hold != '0));
  end

  assign lcd_on   = lcd_on_r;
  assign info_req = info_req_r;
  assign info     = info_r;

  // synthesis translate_off
  always @(posedge clk_sys) begin
    if (hold > HOLD_W'(LCD_HOLD))
      $fatal(1, "pc9821_mt32pi_ctrl: LCD hold %0d over %0d", hold, LCD_HOLD);
    if (info_req_r && !$isunknown(info_r) &&
        (info_r < TOAST_MT32_MIN || info_r > TOAST_MT32_MAX))
      $fatal(1, "pc9821_mt32pi_ctrl: info code %0d outside %0d..%0d",
             info_r, TOAST_MT32_MIN, TOAST_MT32_MAX);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
