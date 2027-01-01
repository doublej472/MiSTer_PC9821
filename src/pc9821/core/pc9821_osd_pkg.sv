// Shared OSD toast notification codes (`hps_io.info` 1-based `CONF_STR_INFO` indices).
//
// Package contract:
// 1. Clock & Reset:
//    - Pure compile-time constants; no clock, reset, or state.
// 2. Handshake Type:
//    - None (imported by `pc9821_mt32pi_audio`, `pc9821_mt32pi_ctrl`, `pc9821_info_arb`, and
//      `pc9821_input_toast`).
// 3. Ownership / Compatibility:
//    - Values 1..12 match the first 12 `I` strings of `CONF_STR_INFO` (MT32-Pi mode/ROM/SoundFont
//      popups, following ao486_MiSTer `ao486.sv`); values 13..18 match strings 13..18 (input
//      remapper numpad/shift-layer/keymap toasts).
//    - Keep values strictly aligned with `CONF_STR_INFO` string order in `z486_mister.sv`.
// 4. Packing / Valid Ranges:
//    - MT32-Pi toast codes are 4-bit unsigned (`4'd1..4'd12`, `TOAST_MT32_MIN..TOAST_MT32_MAX`).
//    - Input remapper toast codes are 5-bit unsigned (`5'd13..5'd18`,
//      `TOAST_INPUT_MIN..TOAST_INPUT_MAX`).

`timescale 1ns / 1ps
`default_nettype none

package pc9821_osd_pkg;
  /* verilator lint_off UNUSEDPARAM */  // shared toast constants; each importer uses its own subset
  // MT32-Pi popup codes (CONF_STR_INFO entries 1..12).
  localparam [3:0] TOAST_MT32_SF0     = 4'd1;
  localparam [3:0] TOAST_MT32_SF1     = 4'd2;
  localparam [3:0] TOAST_MT32_SF2     = 4'd3;
  localparam [3:0] TOAST_MT32_SF3     = 4'd4;
  localparam [3:0] TOAST_MT32_SF4     = 4'd5;
  localparam [3:0] TOAST_MT32_SF5     = 4'd6;
  localparam [3:0] TOAST_MT32_SF6     = 4'd7;
  localparam [3:0] TOAST_MT32_SF7     = 4'd8;
  localparam [3:0] TOAST_MT32_V1      = 4'd9;
  localparam [3:0] TOAST_MT32_V2      = 4'd10;
  localparam [3:0] TOAST_MT32_CM32L   = 4'd11;
  localparam [3:0] TOAST_MT32_UNKNOWN = 4'd12;
  localparam [3:0] TOAST_MT32_MIN     = TOAST_MT32_SF0;
  localparam [3:0] TOAST_MT32_MAX     = TOAST_MT32_UNKNOWN;

  // Input remapper popup codes (CONF_STR_INFO entries 13..18).
  localparam [4:0] TOAST_INPUT_NUMPAD_ON  = 5'd13;
  localparam [4:0] TOAST_INPUT_NUMPAD_OFF = 5'd14;
  localparam [4:0] TOAST_INPUT_SHIFT_ON   = 5'd15;
  localparam [4:0] TOAST_INPUT_SHIFT_OFF  = 5'd16;
  localparam [4:0] TOAST_INPUT_KMP_LOADED = 5'd17;
  localparam [4:0] TOAST_INPUT_KMP_RESET  = 5'd18;
  localparam [4:0] TOAST_INPUT_MIN        = TOAST_INPUT_NUMPAD_ON;
  localparam [4:0] TOAST_INPUT_MAX        = TOAST_INPUT_KMP_RESET;
  /* verilator lint_on UNUSEDPARAM */
endpackage

`default_nettype wire
