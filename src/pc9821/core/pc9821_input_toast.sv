// Pure combinational priority encoder mapping input-remap and keyboard-layer toast strobes to
// OSD info-banner codes (pc9821_osd_pkg::TOAST_INPUT_*).
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Pure combinational logic (no clock, no reset, zero registers).
// 2. Keymap Toast Inputs (`kmp_toast_stb`, `kmp_toast_reset`):
//    - Highest priority when `kmp_toast_stb` asserts: emits `TOAST_INPUT_KMP_RESET` when
//      `kmp_toast_reset` is high, else `TOAST_INPUT_KMP_LOADED`.
// 3. Keyboard Layer Toast Inputs (`kbd_layer_toast_stb`, `kbd_layer_toast_val`, `shift_toast_mode`):
//    - Emits `TOAST_INPUT_SHIFT_ON`/`OFF` when `shift_toast_mode` is high, else
//      `TOAST_INPUT_NUMPAD_ON`/`OFF`.
// 4. OSD Toast Outputs (`input_info_req`, `input_info_code[4:0]`):
//    - `input_info_req` is high whenever either toast strobe asserts; `input_info_code` carries
//      the prioritized 5-bit toast code (13..18).
`timescale 1ns / 1ps
`default_nettype none

module pc9821_input_toast (
    input  wire       kmp_toast_stb,
    input  wire       kmp_toast_reset,
    input  wire       kbd_layer_toast_stb,
    input  wire       kbd_layer_toast_val,
    input  wire       shift_toast_mode,

    output wire       input_info_req,
    output wire [4:0] input_info_code
);

  import pc9821_osd_pkg::*;

  assign input_info_req  = kmp_toast_stb || kbd_layer_toast_stb;
  assign input_info_code =
      kmp_toast_stb    ? (kmp_toast_reset     ? TOAST_INPUT_KMP_RESET : TOAST_INPUT_KMP_LOADED) :
      shift_toast_mode ? (kbd_layer_toast_val ? TOAST_INPUT_SHIFT_ON  : TOAST_INPUT_SHIFT_OFF)  :
                         (kbd_layer_toast_val ? TOAST_INPUT_NUMPAD_ON : TOAST_INPUT_NUMPAD_OFF);

endmodule

`default_nettype wire
