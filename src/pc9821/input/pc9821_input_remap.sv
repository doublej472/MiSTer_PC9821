// Unified core-side input remapper: structural wrapper composing pc9821_kmp_loader (persistent
// 1280-byte 2-layer .kmp download/restore and config regs), pc9821_src_scanner (75-source
// round-robin remap scanner and dual M10K tables), and pc9821_mouse_synth (physical mouse
// tracker and 120 Hz synthetic cursor stepper).
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single synchronous clock `clk`; synchronous active-high guest `reset`.
//    - Parameters: `SYS_CLOCK_HZ` (default 0; must be >= 120, elaboration-guarded), `IOCTL_INDEX`
//      (default 16'd1), `MOUSE_TICK_DIV` (default `(SYS_CLOCK_HZ > 0) ? (SYS_CLOCK_HZ / 32'd120) :
//      32'd1`; must be >= 2, elaboration-guarded).
//    - Reset persistence: `.kmp` source/LUT tables, config registers (`joy1_stick`, `joy2_stick`,
//      `mouse_speed`, `mouse_move_remap`, `shift_toast_mode`, chord config), download/restore
//      state, and per-source `TOGGLE_SHIFT` held state survive guest `reset`. Guest `reset` resets
//      the scanner pipeline, virtual keyboard-to-target latches, mouse stepper/decay counters, and
//      clears active scanned-source held state over 75 cycles.
// 2. Handshakes & Timing:
//    - `.kmp` download (`ioctl_download`, `ioctl_index`, `ioctl_wr`, `ioctl_addr`, `ioctl_dout`,
//      `ioctl_wait`): accepts 16-bit even-addressed writes (`ioctl_addr[26:11]==0`, `ioctl_addr[0]==0`)
//      when `ioctl_download && ioctl_index == IOCTL_INDEX`. Low byte commits on the `ioctl_wr`
//      cycle; high byte buffers 1 cycle while `ioctl_wait` asserts (caller must honor `ioctl_wait`;
//      violating back-to-back writes trigger sim-only `$fatal`). Download start pulses
//      `kbd_lut_clear`; download end pulses `kmp_toast_stb` (`kmp_toast_reset=0`).
//    - Factory restore (`kmp_reset_req`): rising edge latches restore request; once idle and
//      drained, restores factory source/config defaults over 160 cycles, pulses `kbd_lut_restore`
//      (mutually exclusive with `kbd_lut_we`/`kbd_lut_clear`), `kbd_chord_cfg_we`, and
//      `kmp_toast_stb` (`kmp_toast_reset=1`).
//    - Keyboard remap links: `kbd_virt_valid`/`kbd_virt_pressed`/`kbd_virt_code` are 1-cycle
//      pulses from `pc9821_kbd`; `kbd_layer_active` is the live layer level. `kbd_lut_clear`,
//      `kbd_lut_we`/`waddr`/`wdata`, `kbd_lut_restore`, `kbd_chord_cfg_we`/`mod`/`key`,
//      `kbd_layer_set_we`/`val`, and `kbd_aux_layer_tog` are 1-cycle synchronous strobes;
//      `kbd_aux_layer_hold` is an active-high level. `kbd_aux_valid`/`kbd_aux_pressed`/
//      `kbd_aux_code` handshakes with `kbd_aux_ready` (stalling the scanner cleanly when low).
//    - OSD toast: `shift_toast_mode` is a persistent level from `.kmp` flags bit 8; `kmp_toast_stb`
//      is a 1-cycle pulse qualified by `kmp_toast_reset` (0=loaded, 1=reset to defaults).
//    - Mouse (`ps2_mouse_in`, `ps2_mouse_ext_in`, `ps2_mouse_out`): synchronous to `clk`,
//      toggle-strobed on bit `[24]` (each flip delivers one packet; `ps2_mouse_out[24]` toggles on
//      physical pass-through, 120 Hz synthetic step, or button change with 9-bit saturating delta
//      sum `-256..+255`).
// 3. Latency, Mode Asymmetry & Preconditions:
//    - Post-reset scan-state byte-0 clear takes 75 `clk` cycles (`0..74`).
//    - Source scanner (`u_src_scanner`): 3-stage pipeline (`s0 -> s1 -> s2`) scanning 75 sources
//      (`0..74`) round-robin in 75 `clk` cycles/pass when unstalled (`kbd_aux_ready == 1`), so a
//      source transition reaches `kbd_aux_*` / `kbd_aux_layer_tog` in 3..77 `clk` cycles (plus
//      any `kbd_aux_ready == 0` stalls). Aggregated outputs (`joy1_dig_out`, `joy2_dig_out`,
//      `kbd_aux_layer_hold`, and scanner-driven mouse state) latch once per 75-cycle pass at
//      `scan_idx == 74`; `kbd_virt_*` updates virtual held latches in 1 `clk` cycle and ORs
//      combinationally into the outputs.
//    - Mouse synthesizer (`u_mouse_synth`): 1-`clk` registered latency on `ps2_mouse_out` from a
//      physical `ps2_mouse_in[24]` toggle, a 120 Hz (`MOUSE_TICK_DIV`) synthetic step, or a
//      button-state change.
//    - Analog output gating asymmetry: `joy1_ana_out` passes `joy1_ana_in` only when
//      `active_mode == MODE_JOYPAD (0)` or (`active_mode == MODE_REMAPPED (4)` &&
//      `joy1_stick == 2'd0`), else `16'd0`; `joy2_ana_out` passes `joy2_ana_in` in all
//      non-`MODE_REMAPPED` modes (`0..3`) or (`active_mode == MODE_REMAPPED (4)` &&
//      `joy2_stick == 2'd0`), else `16'd0`.
//    - `ctrl_mode[2:0]` must be `0..4` (`0=JOYPAD`, `1=KEYPAD`, `2=ARROWS`, `3=MOUSE`,
//      `4=REMAPPED`; sim-only `$fatal` if `>= 5`). Mode switches and `.kmp` downloads/restores
//      drain all held remapped keys before activating the new mode or completing restore.
//      `osd_mouse_speed[1:0]` selects cursor speed in `MODE_MOUSE` (`0`/`3`=Normal, `1`=Slow,
//      `2`=Fast) and is ignored in all other modes (which use `.kmp`'s `mouse_speed`).
// 4. Packing & Valid Ranges:
//    - `joy1_dig_in..joy4_dig_in` (`[13:0]`): active-high digital buttons (`[3:0]` R/L/D/U,
//      `[13:4]` B1..B10). `joy1_dig_out` drives `[7:0]` (R/L/D/U, B1..B4) with `[13:8] = 6'd0`;
//      `joy2_dig_out` drives `[5:0]` (R/L/D/U, B1..B2) with `[13:6] = 8'd0`.
//    - `joy1_ana_in..joy4_ana_in`, `joy1_ana_out`, `joy2_ana_out` (`[15:0]`):
//      `{ay_signed[7:0], ax_signed[7:0]}` (`+ax` right, `+ay` down).
//    - `ps2_mouse_in`, `ps2_mouse_out` (`[24:0]`):
//      `{tog[24], dy[7:0], dx[7:0], 2'b00, dy_sign[5], dx_sign[4], 1'b0, btn_m[2], btn_r[1], btn_l[0]}`
//      (`+dx` right, `+dy` up).
//    - `ps2_mouse_ext_in` (`[15:0]`): `{6'd0, ext_btn[1:0], wheel_signed[7:0]}` (`[9:8]` B4/B5).
//    - `kbd_virt_code[6:0]`: virtual target (`target - 0x80`): `0x00..0x07` GP1, `0x08..0x0D` GP2,
//      `0x10..0x12` mouse buttons, `0x14..0x17` mouse movement.
//    - Target byte encoding:
//        0x00-0x7F  PC-98 keyboard scan code (NP2kai keystat.tbl)
//        0x80-0x87  Game Port 1 (Right/Left/Down/Up/B1/B2/B3/B4)
//        0x88-0x8D  Game Port 2 (Right/Left/Down/Up/B1/B2)
//        0x90-0x92  PC-98 bus mouse buttons (Left/Right/Middle)
//        0x94-0x97  PC-98 bus mouse movement (Right/Left/Down/Up, 120 Hz stepper)
//        0xA0-0xA1  Unified mode shift (TOGGLE_SHIFT, HOLD_SHIFT)
//        0xFF       NONE (unmapped)

`timescale 1ns / 1ps
`default_nettype none

module pc9821_input_remap #(
    parameter integer SYS_CLOCK_HZ = 0,
    parameter [15:0]  IOCTL_INDEX  = 16'd1,
    // PC-98 bus mouse native interrupt rate: 120 Hz (NP2kai io/mouseif.c:346 `realclock / 120`).
    parameter [31:0]  MOUSE_TICK_DIV = (SYS_CLOCK_HZ > 0) ? (SYS_CLOCK_HZ / 32'd120) : 32'd1
) (
    input  wire        clk,
    input  wire        reset,

    input  wire  [2:0] ctrl_mode,       // valid 0..4 (MODE_JOYPAD..MODE_REMAPPED)
    input  wire  [1:0] osd_mouse_speed, // Controller Mouse mode speed (0/3=Normal, 1=Slow, 2=Fast)
    input  wire        kmp_reset_req,

    input  wire        ioctl_download,
    input  wire [15:0] ioctl_index,
    input  wire        ioctl_wr,
    input  wire [26:0] ioctl_addr,
    input  wire [15:0] ioctl_dout,
    output wire        ioctl_wait,

    input  wire [13:0] joy1_dig_in,
    input  wire [13:0] joy2_dig_in,
    input  wire [13:0] joy3_dig_in,
    input  wire [13:0] joy4_dig_in,
    input  wire [15:0] joy1_ana_in,
    input  wire [15:0] joy2_ana_in,
    input  wire [15:0] joy3_ana_in,
    input  wire [15:0] joy4_ana_in,
    input  wire [24:0] ps2_mouse_in,
    input  wire [15:0] ps2_mouse_ext_in,

    input  wire        kbd_virt_valid,
    input  wire        kbd_virt_pressed,
    input  wire  [6:0] kbd_virt_code,
    input  wire        kbd_layer_active,

    // Mutually exclusive LUT restore vs clear/write contract with pc9821_kbd.
    output wire        kbd_lut_clear,
    output wire        kbd_lut_we,
    output wire  [9:0] kbd_lut_waddr,
    output wire  [7:0] kbd_lut_wdata,
    output wire        kbd_lut_restore,
    output wire        kbd_chord_cfg_we,
    output wire  [9:0] kbd_chord_mod,
    output wire  [8:0] kbd_chord_key,
    output wire        kbd_layer_set_we,
    output wire        kbd_layer_set_val,
    output wire        kbd_aux_layer_tog,
    output wire        kbd_aux_layer_hold,

    output wire        kbd_aux_valid,
    output wire        kbd_aux_pressed,
    output wire  [6:0] kbd_aux_code,
    input  wire        kbd_aux_ready,

    output wire [13:0] joy1_dig_out,
    output wire [13:0] joy2_dig_out,
    output wire [15:0] joy1_ana_out,
    output wire [15:0] joy2_ana_out,
    output wire [24:0] ps2_mouse_out,

    output wire        shift_toast_mode,
    output wire        kmp_toast_stb,
    output wire        kmp_toast_reset
);

  // Parameter contract: require SYS_CLOCK_HZ >= 120 Hz so the default 120 Hz
  // mouse stepper divider does not truncate to 0, and MOUSE_TICK_DIV >= 2.
  generate
    if (SYS_CLOCK_HZ < 120) begin : g_sys_clock_too_low
      pc9821_input_remap_sys_clock_hz_below_120 sys_clock_too_low ();
    end
    if (MOUSE_TICK_DIV < 32'd2) begin : g_mouse_tick_div_low
      pc9821_input_remap_mouse_tick_div_below_2 mouse_tick_div_low ();
    end
  endgenerate

  wire        scanner_drained;
  wire        kmp_busy;
  wire        virt_clear;
  wire        src_we;
  wire        src_wdefault;
  wire  [7:0] src_waddr;
  wire  [7:0] src_wdata;
  wire  [1:0] joy1_stick;
  wire  [1:0] joy2_stick;
  wire  [1:0] mouse_speed;
  wire        mouse_move_remap;

  wire        drain_active;
  wire  [2:0] active_mode;
  wire  [2:0] mouse_btn_eff;
  wire  [3:0] mouse_dir_eff;
  wire [10:0] mouse_src_bits;

  pc9821_kmp_loader #(
      .IOCTL_INDEX(IOCTL_INDEX)
  ) u_kmp_loader (
      .clk              (clk),
      .kmp_reset_req    (kmp_reset_req),
      .scanner_drained  (scanner_drained),
      .ioctl_download   (ioctl_download),
      .ioctl_index      (ioctl_index),
      .ioctl_wr         (ioctl_wr),
      .ioctl_addr       (ioctl_addr),
      .ioctl_dout       (ioctl_dout),
      .ioctl_wait       (ioctl_wait),
      .kmp_busy         (kmp_busy),
      .virt_clear       (virt_clear),
      .kbd_lut_clear    (kbd_lut_clear),
      .kbd_lut_we       (kbd_lut_we),
      .kbd_lut_waddr    (kbd_lut_waddr),
      .kbd_lut_wdata    (kbd_lut_wdata),
      .kbd_lut_restore  (kbd_lut_restore),
      .kbd_chord_cfg_we (kbd_chord_cfg_we),
      .kbd_chord_mod    (kbd_chord_mod),
      .kbd_chord_key    (kbd_chord_key),
      .kbd_layer_set_we (kbd_layer_set_we),
      .kbd_layer_set_val(kbd_layer_set_val),
      .src_we           (src_we),
      .src_wdefault     (src_wdefault),
      .src_waddr        (src_waddr),
      .src_wdata        (src_wdata),
      .joy1_stick       (joy1_stick),
      .joy2_stick       (joy2_stick),
      .mouse_speed      (mouse_speed),
      .mouse_move_remap (mouse_move_remap),
      .shift_toast_mode (shift_toast_mode),
      .kmp_toast_stb    (kmp_toast_stb),
      .kmp_toast_reset  (kmp_toast_reset)
  );

  pc9821_src_scanner u_src_scanner (
      .clk               (clk),
      .reset             (reset),
      .ctrl_mode         (ctrl_mode),
      .kmp_busy          (kmp_busy),
      .virt_clear        (virt_clear),
      .src_we            (src_we),
      .src_wdefault      (src_wdefault),
      .src_waddr         (src_waddr),
      .src_wdata         (src_wdata),
      .joy1_stick        (joy1_stick),
      .joy2_stick        (joy2_stick),
      .scanner_drained   (scanner_drained),
      .drain_active      (drain_active),
      .active_mode       (active_mode),
      .joy1_dig_in       (joy1_dig_in),
      .joy2_dig_in       (joy2_dig_in),
      .joy3_dig_in       (joy3_dig_in),
      .joy4_dig_in       (joy4_dig_in),
      .joy1_ana_in       (joy1_ana_in),
      .joy2_ana_in       (joy2_ana_in),
      .joy3_ana_in       (joy3_ana_in),
      .joy4_ana_in       (joy4_ana_in),
      .mouse_src_bits    (mouse_src_bits),
      .kbd_virt_valid    (kbd_virt_valid),
      .kbd_virt_pressed  (kbd_virt_pressed),
      .kbd_virt_code     (kbd_virt_code),
      .kbd_layer_active  (kbd_layer_active),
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
      .mouse_btn_eff     (mouse_btn_eff),
      .mouse_dir_eff     (mouse_dir_eff)
  );

  pc9821_mouse_synth #(
      .SYS_CLOCK_HZ  (SYS_CLOCK_HZ),
      .MOUSE_TICK_DIV(MOUSE_TICK_DIV)
  ) u_mouse_synth (
      .clk             (clk),
      .reset           (reset),
      .drain_active    (drain_active),
      .active_mode     (active_mode),
      .joy1_stick      (joy1_stick),
      .joy2_stick      (joy2_stick),
      .mouse_speed     (mouse_speed),
      .osd_mouse_speed (osd_mouse_speed),
      .mouse_move_remap(mouse_move_remap),
      .joy1_ana_in     (joy1_ana_in),
      .joy2_ana_in     (joy2_ana_in),
      .mouse_btn_eff   (mouse_btn_eff),
      .mouse_dir_eff   (mouse_dir_eff),
      .ps2_mouse_in    (ps2_mouse_in),
      .ps2_mouse_ext_in(ps2_mouse_ext_in),
      .mouse_src_bits  (mouse_src_bits),
      .ps2_mouse_out   (ps2_mouse_out)
  );

endmodule

`default_nettype wire
