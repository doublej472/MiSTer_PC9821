// Non-keyboard 75-source round-robin remap scanner (JOY1..JOY4 + 11 mouse events), dual-layer
// source target M10K, per-source scan-state M10K, virtual keyboard-to-target loopback latches,
// and Game Port / mouse-synth output routing.
//
// Port-group contract:
// 1. Clock, Reset & Parameters:
//    - Single clock `clk`, active-high synchronous `reset`. No parameters.
//    - `src_tbl` (256x8 M10K) is initialized at power-up to factory defaults and persists across
//      guest `reset`.
//    - `state_mem` (128x16 byte-enabled M10K) clears byte 0 (`{5'd0, sent_key, src_held,
//      src_layer}`) over 75 cycles (`st_clearing`) after guest `reset` while preserving byte 1
//      (`{sent_code[6:0], tog_held}`) so a controller `TOGGLE_SHIFT` button held across reset
//      does not spuriously re-trigger; `sent_code` is always re-latched on the next make.
//    - All pipeline, accumulator, `sent_cnt`, `active_mode`, `s2_sent_code`, and `ps2_*_held`
//      registers reset synchronously on `reset`.
// 2. Handshake / sequencing:
//    - `src_we` (1-cycle synchronous strobe) writes `src_tbl[src_waddr]` with
//      `src_wdefault ? default_src_tgt(src_waddr[6:0]) : src_wdata`, independent of `reset`.
//    - `ctrl_mode` (level, valid `0..4`, sim-only `$fatal` otherwise), `kmp_busy` (level),
//      `joy1_stick`/`joy2_stick` (levels), and `kbd_layer_active` (level; latched per source on
//      press onset and held sticky until release).
//    - `kbd_aux_valid`/`kbd_aux_pressed`/`kbd_aux_code` handshakes with `kbd_aux_ready`
//      (combinational valid/ready); when `kbd_aux_valid && !kbd_aux_ready`, the 3-stage scanner
//      stalls cleanly without dropping edges. Makes drive `cur_tgt[6:0]` and latch it into
//      `state_mem` byte 1 `[7:1]`; breaks drive the latched `s2_sent_code` even if `src_tbl`
//      changes mid-hold.
//    - `kbd_aux_layer_tog` is a 1-cycle registered pulse on the rising edge of a source mapped
//      to `0xA0`; `kbd_aux_layer_hold` is a registered level updated at `scan_idx == 74`.
//    - `drain_active` (combinational level) asserts whenever `(ctrl_mode != active_mode) ||
//      kmp_busy`, forcing all scanned sources off until `sent_cnt` drains to `0`.
//      `scanner_drained` (combinational level) asserts when `!st_clearing && (sent_cnt == 0)`.
//      `active_mode` (registered level) switches to `ctrl_mode` when `scanner_drained && !kmp_busy`.
//    - `virt_clear` (1-cycle synchronous pulse) clears `ps2_*_held` on download start or restore;
//      otherwise `kbd_virt_valid` (1-cycle pulse) with `kbd_virt_pressed`/`kbd_virt_code` updates
//      virtual target held bits. Physical `joy*_*_in`, `mouse_src_bits`, `joy*_*_out`, and
//      `mouse_*_eff` are held levels.
// 3. Latency & Mode Asymmetry:
//    - Post-reset byte-0 clear takes 75 cycles (`st_clearing`, indices `0..74`).
//    - 3-stage pipeline (`s0 -> s1 -> s2`) scans 75 indices (`0..74`) in 75 cycles/pass when
//      unstalled (`kbd_aux_ready == 1`), so a source change is observed in 3..77 cycles plus any
//      backpressure stalls.
//    - Aggregated outputs (`joy1_dig_out`, `joy2_dig_out`, `mouse_btn_eff`, `mouse_dir_eff`,
//      `kbd_aux_layer_hold`) latch once per 75-source pass at `scan_idx == 74`; `kbd_virt_*`
//      updates `ps2_*_held` in 1 cycle and ORs combinationally into those outputs.
//    - Analog passthrough asymmetry: `joy1_ana_out` passes `joy1_ana_in` in `MODE_JOYPAD` or
//      (`MODE_REMAPPED` && `joy1_stick == 0`), else `0`; `joy2_ana_out` passes `joy2_ana_in` in
//      all non-`MODE_REMAPPED` modes or (`MODE_REMAPPED` && `joy2_stick == 0`), else `0`.
//      Analog-to-D-pad (`|axis| > 60`) applies to JOY1 in `JOYPAD`/`KEYPAD`/`ARROWS` or
//      `REMAPPED` with `joy1_stick == 1`, JOY2 in `REMAPPED` with `joy2_stick == 1`, and
//      JOY3/JOY4 in `REMAPPED`.
// 4. Packing & Valid Ranges:
//    - `src_waddr[7:0]`: `{layer[7], src_idx[6:0]}` (`0..79` per layer).
//    - Scanned source index `0..74`: `0..13` JOY1, `16..29` JOY2, `32..45` JOY3, `48..61` JOY4,
//      `64..74` `mouse_src_bits[10:0]` (unused gaps `14..15`, `30..31`, `46..47`, `62..63` tied 0).
//    - Target byte encoding: `0x00..0x7F` PC-98 scan code (NP2kai `keystat.tbl`), `0x80..0x87`
//      Game Port 1, `0x88..0x8D` Game Port 2, `0x90..0x92` bus mouse buttons (L/R/M),
//      `0x94..0x97` bus mouse movement (R/L/D/U), `0xA0..0xA1` layer toggle/hold, `0xFF` none.
//    - `kbd_virt_code[6:0]` encodes virtual targets (`target - 0x80`): `0x00..0x07` JOY1,
//      `0x08..0x0D` JOY2, `0x10..0x12` mouse buttons, `0x14..0x17` mouse movement.
//    - `joy1_stick` / `joy2_stick`: `0=analog`, `1=digital`, `2=mouse` (value `3` treated as off).

`timescale 1ns / 1ps
`default_nettype none

module pc9821_src_scanner (
    input  wire        clk,
    input  wire        reset,

    input  wire  [2:0] ctrl_mode,       // valid 0..4 (MODE_JOYPAD..MODE_REMAPPED)
    input  wire        kmp_busy,
    input  wire        virt_clear,
    input  wire        src_we,
    input  wire        src_wdefault,
    input  wire  [7:0] src_waddr,
    input  wire  [7:0] src_wdata,
    input  wire  [1:0] joy1_stick,
    input  wire  [1:0] joy2_stick,

    output wire        scanner_drained,
    output wire        drain_active,
    output wire  [2:0] active_mode,

    input  wire [13:0] joy1_dig_in,
    input  wire [13:0] joy2_dig_in,
    input  wire [13:0] joy3_dig_in,
    input  wire [13:0] joy4_dig_in,
    input  wire [15:0] joy1_ana_in,
    input  wire [15:0] joy2_ana_in,
    input  wire [15:0] joy3_ana_in,
    input  wire [15:0] joy4_ana_in,
    input  wire [10:0] mouse_src_bits,

    input  wire        kbd_virt_valid,
    input  wire        kbd_virt_pressed,
    input  wire  [6:0] kbd_virt_code,
    input  wire        kbd_layer_active,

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
    output wire  [2:0] mouse_btn_eff,
    output wire  [3:0] mouse_dir_eff
);

  localparam [2:0] MODE_JOYPAD   = 3'd0;
  localparam [2:0] MODE_KEYPAD   = 3'd1;
  localparam [2:0] MODE_ARROWS   = 3'd2;
  localparam [2:0] MODE_MOUSE    = 3'd3;
  localparam [2:0] MODE_REMAPPED = 3'd4;

  // Match pc9821_gameport.sv (ao486 joystick.v:35 `ANALOG_ACTIVITY_THRESHOLD = 8'd60`).
  localparam signed [7:0] ANA_DIG_THRESH = 8'sd60;
  localparam        [6:0] SCAN_LAST      = 7'd74;

  function automatic [7:0] preset_joy1(input [2:0] m, input [3:0] idx);
    begin
      case (idx)
        4'd0:  preset_joy1 = (m == MODE_KEYPAD) ? 8'h48 :
                             (m == MODE_ARROWS) ? 8'h3C :
                             (m == MODE_MOUSE)  ? 8'h94 : 8'h80;
        4'd1:  preset_joy1 = (m == MODE_KEYPAD) ? 8'h46 :
                             (m == MODE_ARROWS) ? 8'h3B :
                             (m == MODE_MOUSE)  ? 8'h95 : 8'h81;
        4'd2:  preset_joy1 = (m == MODE_KEYPAD) ? 8'h4B :
                             (m == MODE_ARROWS) ? 8'h3D :
                             (m == MODE_MOUSE)  ? 8'h96 : 8'h82;
        4'd3:  preset_joy1 = (m == MODE_KEYPAD) ? 8'h43 :
                             (m == MODE_ARROWS) ? 8'h3A :
                             (m == MODE_MOUSE)  ? 8'h97 : 8'h83;
        4'd4:  preset_joy1 = (m == MODE_KEYPAD || m == MODE_ARROWS) ? 8'h29 :
                             (m == MODE_MOUSE)                      ? 8'h90 : 8'h84;  // A
        4'd5:  preset_joy1 = (m == MODE_KEYPAD || m == MODE_ARROWS) ? 8'h2A :
                             (m == MODE_MOUSE)                      ? 8'h91 : 8'h85;  // B
        4'd6:  preset_joy1 = 8'h34;  // X -> SPACE
        4'd7:  preset_joy1 = 8'h70;  // Y -> SHIFT
        4'd8:  preset_joy1 = (m == MODE_KEYPAD || m == MODE_ARROWS) ? 8'h47 : 8'h29;  // L -> KP5 / Z
        4'd9:  preset_joy1 = (m == MODE_KEYPAD || m == MODE_ARROWS) ? 8'h73 : 8'h2A;  // R -> GRPH / X
        4'd10: preset_joy1 = 8'h00;  // Select -> ESC
        4'd11: preset_joy1 = 8'h1C;  // Start -> RETURN
        4'd12: preset_joy1 = 8'h90;  // L2 -> Mouse L
        4'd13: preset_joy1 = 8'h91;  // R2 -> Mouse R
        default: preset_joy1 = 8'hFF;
      endcase
    end
  endfunction

  function automatic [7:0] default_src_tgt(input [6:0] idx);
    begin
      if (idx < 7'd14) begin
        default_src_tgt = preset_joy1(MODE_JOYPAD, idx[3:0]);
      end else if ((idx >= 7'd16) && (idx < 7'd22)) begin
        default_src_tgt = 8'h88 + {5'd0, (idx[2:0])};
      end else if (idx == 7'd64) begin
        default_src_tgt = 8'h90;
      end else if (idx == 7'd65) begin
        default_src_tgt = 8'h91;
      end else if (idx == 7'd66) begin
        default_src_tgt = 8'h92;
      end else begin
        default_src_tgt = 8'hFF;
      end
    end
  endfunction

  function automatic [3:0] ana_to_dpad(input [15:0] ana);
    reg signed [7:0] ax, ay;
    begin
      ax = ana[7:0];
      ay = ana[15:8];
      ana_to_dpad = {(ay < -ANA_DIG_THRESH), (ay > ANA_DIG_THRESH),
                     (ax < -ANA_DIG_THRESH), (ax > ANA_DIG_THRESH)};
    end
  endfunction

  // Non-keyboard Layer 0 / Layer 1 source tables in one M10K ([7]=layer, [6:0]=0..15 JOY1,
  // 16..31 JOY2, 32..47 JOY3, 48..63 JOY4, 64..79 MOUSE).
  (* ramstyle = "M10K" *) reg [7:0] src_tbl [0:255];
  // Per-source scan state in one byte-enabled M10K: byte 0 holds {5'd0, sent_key, src_held, src_layer}
  // (cleared on guest reset), byte 1 holds {sent_code[6:0], tog_held} (persists across guest reset).
  (* ramstyle = "M10K, no_rw_check" *) reg [1:0][7:0] state_mem [0:127];
  integer init_i;
  initial begin
    for (init_i = 0; init_i < 128; init_i = init_i + 1) begin
      src_tbl[{1'b0, init_i[6:0]}] = default_src_tgt(init_i[6:0]);
      src_tbl[{1'b1, init_i[6:0]}] = default_src_tgt(init_i[6:0]);
      state_mem[init_i]            = 16'd0;
    end
  end

  reg  [2:0] active_mode_r;
  reg  [6:0] sent_cnt;
  reg        st_clearing;
  reg  [6:0] st_clr_idx;
  reg  [6:0] s0_idx, s1_idx, scan_idx;
  reg        s1_valid, s2_valid;
  /* verilator lint_off UNUSEDSIGNAL */ // state_mem byte 0 upper unused pad bits [7:3]
  reg [15:0] st_q;
  /* verilator lint_on UNUSEDSIGNAL */
  reg  [3:0] s2_state;      // {tog_held, sent_key, src_held, src_layer}
  reg  [6:0] s2_sent_code;  // 7-bit scan code emitted on make; driven on break
  reg  [7:0] tbl_q;
  reg        tbl_layer_q;

  reg  [7:0] joy1_acc, joy1_latched;
  reg  [5:0] joy2_acc, joy2_latched;
  reg  [2:0] mbtn_acc, mbtn_latched;
  reg  [3:0] mdir_acc, mdir_latched;
  reg        hold_acc, aux_layer_hold_r;
  reg        aux_layer_tog_r;
  reg  [7:0] ps2_joy1_held;
  reg  [5:0] ps2_joy2_held;
  reg  [2:0] ps2_mbtn_held;
  reg  [3:0] ps2_mdir_held;

  assign active_mode     = active_mode_r;
  assign scanner_drained = !st_clearing && (sent_cnt == 7'd0);
  assign drain_active    = (ctrl_mode != active_mode_r) || kmp_busy;

  wire ana1_dig_en  = (active_mode_r == MODE_JOYPAD) || (active_mode_r == MODE_KEYPAD) ||
                      (active_mode_r == MODE_ARROWS) ||
                      ((active_mode_r == MODE_REMAPPED) && (joy1_stick == 2'd1));
  wire ana2_dig_en  = (active_mode_r == MODE_REMAPPED) && (joy2_stick == 2'd1);
  wire ana34_dig_en = (active_mode_r == MODE_REMAPPED);

  wire [3:0] ana1_dpad = ana1_dig_en  ? ana_to_dpad(joy1_ana_in) : 4'd0;
  wire [3:0] ana2_dpad = ana2_dig_en  ? ana_to_dpad(joy2_ana_in) : 4'd0;
  wire [3:0] ana3_dpad = ana34_dig_en ? ana_to_dpad(joy3_ana_in) : 4'd0;
  wire [3:0] ana4_dpad = ana34_dig_en ? ana_to_dpad(joy4_ana_in) : 4'd0;

  wire [74:0] src_active = {
      mouse_src_bits,
      2'b00, joy4_dig_in[13:4], (joy4_dig_in[3:0] | ana4_dpad),
      2'b00, joy3_dig_in[13:4], (joy3_dig_in[3:0] | ana3_dpad),
      2'b00, joy2_dig_in[13:4], (joy2_dig_in[3:0] | ana2_dpad),
      2'b00, joy1_dig_in[13:4], (joy1_dig_in[3:0] | ana1_dpad)
  };

  // Single time-multiplexed target lookup & evaluator at scan_idx.
  wire       s2_layer    = s2_state[0];
  wire       s2_held     = s2_state[1];
  wire       s2_sent     = s2_state[2];
  wire       s2_tog      = s2_state[3];

  wire       use_custom  = (scan_idx >= 7'd64) || (active_mode_r == MODE_REMAPPED);
  wire [7:0] preset_tgt  = (scan_idx < 7'd14) ? preset_joy1(active_mode_r, scan_idx[3:0]) :
                           ((scan_idx >= 7'd16) && (scan_idx < 7'd22)) ? (8'h88 + {5'd0, scan_idx[2:0]}) :
                           8'hFF;
  wire [7:0] cur_tgt     = use_custom ? tbl_q : preset_tgt;
  wire       cur_on      = !drain_active && s2_valid && src_active[scan_idx];
  wire       want_down   = cur_on && !cur_tgt[7];
  wire       edge_due    = !reset && s2_valid && (want_down != s2_sent);
  wire       scan_adv    = !edge_due || kbd_aux_ready;
  wire       p_adv       = !reset && !st_clearing && (!s2_valid || scan_adv);

  wire       cur_is_joy1 = cur_on && (cur_tgt[7:3] == 5'b10000);
  wire       cur_is_joy2 = cur_on && (cur_tgt[7:3] == 5'b10001) && (cur_tgt[2:0] < 3'd6);
  wire       cur_is_mbtn = cur_on && (cur_tgt[7:2] == 6'b100100) && (cur_tgt[1:0] < 2'd3);
  wire       cur_is_mdir = cur_on && (cur_tgt[7:2] == 6'b100101);
  wire       cur_is_tog  = cur_on && (cur_tgt == 8'hA0);
  wire       cur_is_hold = cur_on && (cur_tgt == 8'hA1);

  wire [7:0] joy1_acc_n  = ((scan_idx == 7'd0) ? 8'd0 : joy1_acc) | (cur_is_joy1 ? (8'd1 << cur_tgt[2:0]) : 8'd0);
  wire [5:0] joy2_acc_n  = ((scan_idx == 7'd0) ? 6'd0 : joy2_acc) | (cur_is_joy2 ? (6'd1 << cur_tgt[2:0]) : 6'd0);
  wire [2:0] mbtn_acc_n  = ((scan_idx == 7'd0) ? 3'd0 : mbtn_acc) | (cur_is_mbtn ? (3'd1 << cur_tgt[1:0]) : 3'd0);
  wire [3:0] mdir_acc_n  = ((scan_idx == 7'd0) ? 4'd0 : mdir_acc) | (cur_is_mdir ? (4'd1 << cur_tgt[1:0]) : 4'd0);
  wire       hold_acc_n  = ((scan_idx == 7'd0) ? 1'b0 : hold_acc) | cur_is_hold;

  assign kbd_aux_valid      = edge_due;
  assign kbd_aux_pressed    = want_down;
  assign kbd_aux_code       = want_down ? cur_tgt[6:0] : s2_sent_code;
  assign kbd_aux_layer_tog  = aux_layer_tog_r;
  assign kbd_aux_layer_hold = aux_layer_hold_r;

  wire [6:0] s0_next        = (s0_idx == SCAN_LAST) ? 7'd0 : (s0_idx + 7'd1);
  wire [6:0] st_raddr       = p_adv ? s0_idx : s1_idx;
  wire       st_upd         = !reset && !st_clearing && s2_valid && scan_adv;
  wire       st_we0         = (!reset && st_clearing) || st_upd;
  wire       st_we1         = st_upd;
  wire [6:0] st_waddr       = st_clearing ? st_clr_idx : scan_idx;
  wire       next_sent      = edge_due ? want_down : s2_sent;
  wire       next_layer     = (cur_on && !s2_held) ? tbl_layer_q : s2_layer;
  wire [6:0] next_sent_code = (edge_due && want_down) ? cur_tgt[6:0] : s2_sent_code;
  wire [7:0] st_wdata0      = st_clearing ? 8'd0 : {5'd0, next_sent, cur_on, next_layer};
  wire [7:0] st_wdata1      = {next_sent_code, cur_on};

  always @(posedge clk) begin
    if (st_we0) state_mem[st_waddr][0] <= st_wdata0;
    if (st_we1) state_mem[st_waddr][1] <= st_wdata1;
    st_q <= state_mem[st_raddr];
  end

  wire       s1_rlayer     = st_q[1] ? st_q[0] : kbd_layer_active;
  wire [7:0] src_tbl_wdata = src_wdefault ? default_src_tgt(src_waddr[6:0]) : src_wdata;

  always @(posedge clk) begin
    if (src_we) src_tbl[src_waddr] <= src_tbl_wdata;
    if (p_adv) begin
      tbl_q       <= src_tbl[{s1_rlayer, s1_idx}];
      tbl_layer_q <= s1_rlayer;
    end
  end

  always @(posedge clk) begin
    if (reset) begin
      active_mode_r    <= ctrl_mode;
      sent_cnt         <= 7'd0;
      st_clearing      <= 1'b1;
      st_clr_idx       <= 7'd0;
      s0_idx           <= 7'd0;
      s1_idx           <= 7'd0;
      scan_idx         <= 7'd0;
      s1_valid         <= 1'b0;
      s2_valid         <= 1'b0;
      s2_state         <= 4'd0;
      s2_sent_code     <= 7'd0;
      joy1_acc         <= 8'd0;
      joy1_latched     <= 8'd0;
      joy2_acc         <= 6'd0;
      joy2_latched     <= 6'd0;
      mbtn_acc         <= 3'd0;
      mbtn_latched     <= 3'd0;
      mdir_acc         <= 4'd0;
      mdir_latched     <= 4'd0;
      hold_acc         <= 1'b0;
      aux_layer_hold_r <= 1'b0;
      aux_layer_tog_r  <= 1'b0;
      ps2_joy1_held    <= 8'd0;
      ps2_joy2_held    <= 6'd0;
      ps2_mbtn_held    <= 3'd0;
      ps2_mdir_held    <= 4'd0;
    end else begin
      aux_layer_tog_r <= 1'b0;
      if (st_clearing) begin
        if (st_clr_idx == SCAN_LAST) st_clearing <= 1'b0;
        else                         st_clr_idx  <= st_clr_idx + 7'd1;
      end else if (p_adv) begin
        s1_idx   <= s0_idx;
        s1_valid <= 1'b1;
        s0_idx   <= s0_next;
        s2_valid <= s1_valid;
        if (s1_valid) begin
          scan_idx     <= s1_idx;
          s2_state     <= {st_q[8], st_q[2:0]};
          s2_sent_code <= st_q[15:9];
        end
        if (s2_valid) begin
          if (edge_due) sent_cnt <= want_down ? (sent_cnt + 7'd1) : (sent_cnt - 7'd1);
          if (cur_is_tog && !s2_tog) aux_layer_tog_r <= 1'b1;
          if (scan_idx == SCAN_LAST) begin
            joy1_latched     <= joy1_acc_n;
            joy2_latched     <= joy2_acc_n;
            mbtn_latched     <= mbtn_acc_n;
            mdir_latched     <= mdir_acc_n;
            aux_layer_hold_r <= hold_acc_n;
            joy1_acc         <= 8'd0;
            joy2_acc         <= 6'd0;
            mbtn_acc         <= 3'd0;
            mdir_acc         <= 4'd0;
            hold_acc         <= 1'b0;
          end else begin
            joy1_acc <= joy1_acc_n;
            joy2_acc <= joy2_acc_n;
            mbtn_acc <= mbtn_acc_n;
            mdir_acc <= mdir_acc_n;
            hold_acc <= hold_acc_n;
          end
        end
      end

      if (scanner_drained && !kmp_busy)
        active_mode_r <= ctrl_mode;

      if (virt_clear) begin
        ps2_joy1_held <= 8'd0;
        ps2_joy2_held <= 6'd0;
        ps2_mbtn_held <= 3'd0;
        ps2_mdir_held <= 4'd0;
      end else if (kbd_virt_valid) begin
        if (kbd_virt_code[6:3] == 4'b0000)
          ps2_joy1_held[kbd_virt_code[2:0]] <= kbd_virt_pressed;
        if ((kbd_virt_code[6:3] == 4'b0001) && (kbd_virt_code[2:0] < 3'd6))
          ps2_joy2_held[kbd_virt_code[2:0]] <= kbd_virt_pressed;
        if ((kbd_virt_code[6:2] == 5'b00100) && (kbd_virt_code[1:0] < 2'd3))
          ps2_mbtn_held[kbd_virt_code[1:0]] <= kbd_virt_pressed;
        if (kbd_virt_code[6:2] == 5'b00101)
          ps2_mdir_held[kbd_virt_code[1:0]] <= kbd_virt_pressed;
      end
    end
  end

  assign joy1_dig_out  = {6'd0, (joy1_latched | ps2_joy1_held)};
  assign joy2_dig_out  = {8'd0, (joy2_latched | ps2_joy2_held)};
  assign joy1_ana_out  = ((active_mode_r == MODE_JOYPAD) ||
                          ((active_mode_r == MODE_REMAPPED) && (joy1_stick == 2'd0))) ? joy1_ana_in : 16'd0;
  assign joy2_ana_out  = ((active_mode_r != MODE_REMAPPED) || (joy2_stick == 2'd0)) ? joy2_ana_in : 16'd0;
  assign mouse_btn_eff = mbtn_latched | ps2_mbtn_held;
  assign mouse_dir_eff = mdir_latched | ps2_mdir_held;

  // synthesis translate_off
  always @(posedge clk) begin
    if (!reset && (ctrl_mode > MODE_REMAPPED))
      $fatal(1, "pc9821_src_scanner: invalid ctrl_mode=%0d (valid 0..4)", ctrl_mode);
  end
  // synthesis translate_on

endmodule

`default_nettype wire
