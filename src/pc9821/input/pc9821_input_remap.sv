// Unified core-side input remapper: 1280-byte 2-layer .kmp download (ioctl_index 1) into
// pc9821_kbd's Layer 0/1 512x8 LUTs plus four controllers (JOY1..JOY4) and mouse events
// (L/R/M/B4/B5, scroll wheel, optional movement remap) in Layer 0/1 128x8 M10K tables.
// Target byte encoding:
//   0x00-0x7F  PC-98 keyboard scan code (NP2kai keystat.tbl)
//   0x80-0x87  Game Port 1 (Right/Left/Down/Up/B1/B2/B3/B4)
//   0x88-0x8D  Game Port 2 (Right/Left/Down/Up/B1/B2)
//   0x90-0x92  PC-98 bus mouse buttons (Left/Right/Middle)
//   0x94-0x97  PC-98 bus mouse movement (Right/Left/Down/Up, 120 Hz stepper)
//   0xA0-0xA1  Unified mode shift (TOGGLE_SHIFT, HOLD_SHIFT)
//   0xFF       NONE (unmapped)

`default_nettype none

module pc9821_input_remap #(
    parameter integer SYS_CLOCK_HZ = 0,
    parameter [15:0]  IOCTL_INDEX  = 16'd1,
    // PC-98 bus mouse native interrupt rate: 120 Hz (NP2kai io/mouseif.c:346 `realclock / 120`).
    parameter [31:0]  MOUSE_TICK_DIV = (SYS_CLOCK_HZ > 0) ? (SYS_CLOCK_HZ / 32'd120) : 32'd1
) (
    input  wire        clk,
    input  wire        reset,

    input  wire  [2:0] ctrl_mode,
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
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [24:0] ps2_mouse_in,
    input  wire [15:0] ps2_mouse_ext_in,
    /* verilator lint_on UNUSEDSIGNAL */

    input  wire        kbd_virt_valid,
    input  wire        kbd_virt_pressed,
    input  wire  [6:0] kbd_virt_code,
    input  wire        kbd_layer_active,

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

  localparam [2:0] MODE_JOYPAD   = 3'd0;
  localparam [2:0] MODE_KEYPAD   = 3'd1;
  localparam [2:0] MODE_ARROWS   = 3'd2;
  localparam [2:0] MODE_MOUSE    = 3'd3;
  localparam [2:0] MODE_REMAPPED = 3'd4;

  // Match pc9821_gameport.sv (ao486 joystick.v:35 `ANALOG_ACTIVITY_THRESHOLD = 8'd60`).
  localparam signed [7:0] ANA_DIG_THRESH = 8'sd60;
  localparam [6:0] SCAN_LAST = 7'd74;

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
                             (m == MODE_MOUSE)                      ? 8'h90 : 8'h84;
        4'd5:  preset_joy1 = (m == MODE_KEYPAD || m == MODE_ARROWS) ? 8'h2A :
                             (m == MODE_MOUSE)                      ? 8'h91 : 8'h85;
        4'd6:  preset_joy1 = 8'h1C;  // RETURN
        4'd7:  preset_joy1 = 8'h34;  // SPACE
        4'd8:  preset_joy1 = 8'h00;  // ESC
        4'd9:  preset_joy1 = 8'h70;  // SHIFT
        4'd10: preset_joy1 = (m == MODE_KEYPAD || m == MODE_ARROWS) ? 8'h47 : 8'h29;  // KP5 / Z
        4'd11: preset_joy1 = (m == MODE_KEYPAD || m == MODE_ARROWS) ? 8'h73 : 8'h2A;  // GRPH / X
        4'd12: preset_joy1 = 8'h90;  // Mouse L
        4'd13: preset_joy1 = 8'h91;  // Mouse R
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

  // Non-keyboard Layer 0 / Layer 1 source tables in one M10K ([7]=layer, [6:0]=0..15 JOY1, 16..31 JOY2, 32..47 JOY3, 48..63 JOY4, 64..79 MOUSE).
  (* ramstyle = "M10K" *) reg [7:0] src_tbl [0:255];
  integer init_i;
  initial begin
    for (init_i = 0; init_i < 128; init_i = init_i + 1) begin
      src_tbl[{1'b0, init_i[6:0]}] = default_src_tgt(init_i[6:0]);
      src_tbl[{1'b1, init_i[6:0]}] = default_src_tgt(init_i[6:0]);
    end
  end

  // Persistent across guest resets.
  reg [1:0] joy1_stick_r;
  reg [1:0] joy2_stick_r;
  reg [1:0] mouse_speed_r;
  reg       mouse_move_remap_r;
  reg       shift_toast_mode_r;
  reg [9:0] chord_mod_r;
  reg [8:0] chord_key_r;
  reg       chord_cfg_we_r;
  reg       layer_set_we_r;
  reg       layer_set_val_r;
  reg       kmp_toast_stb_r;
  reg       kmp_toast_reset_r;
  reg       kmp_reset_q;
  reg       restore_pend;
  reg       lut_restore_r;
  reg       src_restoring;
  reg [7:0] src_rest_addr;
  reg       hi_pend;
  reg [1:0] hi_dest;      // 0 = kbd_lut, 1 = src_tbl L0, 2 = src_tbl L1
  reg [9:0] hi_addr;
  reg [7:0] hi_data;
  reg       kmp_sel_q;

  initial begin
    joy1_stick_r       = 2'd0;
    joy2_stick_r       = 2'd0;
    mouse_speed_r      = 2'd0;
    mouse_move_remap_r = 1'b0;
    shift_toast_mode_r = 1'b0;
    chord_mod_r        = 10'h314;  // enabled + Right Ctrl
    chord_key_r        = 9'h04A;   // /
    chord_cfg_we_r     = 1'b0;
    layer_set_we_r     = 1'b0;
    layer_set_val_r    = 1'b0;
    kmp_toast_stb_r    = 1'b0;
    kmp_toast_reset_r  = 1'b0;
    kmp_reset_q        = 1'b0;
    restore_pend       = 1'b0;
    lut_restore_r      = 1'b0;
    src_restoring      = 1'b0;
    src_rest_addr      = 8'd0;
    hi_pend            = 1'b0;
    hi_dest            = 2'd0;
    hi_addr            = 10'd0;
    hi_data            = 8'hFF;
    kmp_sel_q          = 1'b0;
  end

  wire        kmp_sel      = ioctl_download && (ioctl_index == IOCTL_INDEX);
  wire        kmp_dl_start = kmp_sel && !kmp_sel_q;
  wire        kmp_dl_done  = !kmp_sel && kmp_sel_q;
  wire        kmp_wr       = kmp_sel && ioctl_wr && !ioctl_addr[0] && (ioctl_addr[26:11] == 16'd0);
  wire [10:0] kmp_off      = ioctl_addr[10:0];
  wire        kmp_wr_lut   = kmp_wr && !kmp_off[10];
  wire        kmp_wr_src0  = kmp_wr && (kmp_off >= 11'h400) && (kmp_off <= 11'h44E);
  wire        kmp_wr_src1  = kmp_wr && (kmp_off >= 11'h450) && (kmp_off <= 11'h49E);
  wire        kmp_wr_cmod  = kmp_wr && (kmp_off == 11'h4A0);
  wire        kmp_wr_ckey  = kmp_wr && (kmp_off == 11'h4A2);
  wire        kmp_wr_flags = kmp_wr && (kmp_off == 11'h4A4);
  wire  [6:0] src0_waddr   = kmp_off[6:0];
  wire  [6:0] src1_waddr   = 7'(kmp_off - 11'h450);

  assign ioctl_wait        = kmp_sel && hi_pend;
  assign kbd_lut_clear     = kmp_dl_start;
  assign kbd_lut_we        = (hi_pend && (hi_dest == 2'd0)) || kmp_wr_lut;
  assign kbd_lut_waddr     = (hi_pend && (hi_dest == 2'd0)) ? hi_addr : (kmp_wr_lut ? kmp_off[9:0] : 10'd0);
  assign kbd_lut_wdata     = (hi_pend && (hi_dest == 2'd0)) ? hi_data : (kmp_wr_lut ? ioctl_dout[7:0] : 8'd0);
  assign kbd_lut_restore   = lut_restore_r;
  assign kbd_chord_cfg_we  = chord_cfg_we_r;
  assign kbd_chord_mod     = chord_mod_r;
  assign kbd_chord_key     = chord_key_r;
  assign kbd_layer_set_we  = layer_set_we_r;
  assign kbd_layer_set_val = layer_set_val_r;
  assign shift_toast_mode  = shift_toast_mode_r;
  assign kmp_toast_stb     = kmp_toast_stb_r;
  assign kmp_toast_reset   = kmp_toast_reset_r;

  wire       src_we    = src_restoring || (hi_pend && (hi_dest != 2'd0)) || kmp_wr_src0 || kmp_wr_src1;
  wire [7:0] src_waddr = src_restoring ? src_rest_addr :
                         (hi_pend && (hi_dest != 2'd0)) ? {(hi_dest == 2'd2), hi_addr[6:0]} :
                         kmp_wr_src1 ? {1'b1, src1_waddr} : {1'b0, src0_waddr};
  wire [7:0] src_wdata = src_restoring ? default_src_tgt(src_rest_addr[6:0]) :
                         (hi_pend && (hi_dest != 2'd0)) ? hi_data : ioctl_dout[7:0];

  // Held-key state and round-robin scanner across all 75 non-keyboard sources.
  reg  [2:0] active_mode;
  reg [74:0] sent_key;
  reg [74:0] src_held;
  reg [74:0] src_layer;
  reg  [6:0] scan_idx;
  reg        tbl_valid;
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

  wire kmp_reset_rise = kmp_reset_req && !kmp_reset_q;
  wire drain_active   = (ctrl_mode != active_mode) || kmp_sel || restore_pend || src_restoring;
  wire do_restore     = restore_pend && !kmp_sel && !src_restoring && (sent_key == 75'd0);

  always @(posedge clk) begin
    kmp_sel_q        <= kmp_sel;
    kmp_reset_q      <= kmp_reset_req;
    lut_restore_r    <= do_restore;
    chord_cfg_we_r   <= 1'b0;
    layer_set_we_r   <= 1'b0;
    kmp_toast_stb_r  <= 1'b0;

    if (kmp_sel) begin
      restore_pend  <= 1'b0;
      src_restoring <= 1'b0;
    end else if (kmp_reset_rise) begin
      restore_pend <= 1'b1;
    end else if (do_restore) begin
      restore_pend  <= 1'b0;
      src_restoring <= 1'b1;
      src_rest_addr <= 8'd0;
    end else if (src_restoring) begin
      if (src_rest_addr == 8'hCF)      src_restoring <= 1'b0;
      else if (src_rest_addr == 8'h4F) src_rest_addr <= 8'h80;
      else                             src_rest_addr <= src_rest_addr + 8'd1;
    end

    if (hi_pend) begin
      hi_pend <= 1'b0;
    end else if (kmp_wr_lut) begin
      hi_pend <= 1'b1;
      hi_dest <= 2'd0;
      hi_addr <= {kmp_off[9:1], 1'b1};
      hi_data <= ioctl_dout[15:8];
    end else if (kmp_wr_src0) begin
      hi_pend <= 1'b1;
      hi_dest <= 2'd1;
      hi_addr <= {3'd0, src0_waddr[6:1], 1'b1};
      hi_data <= ioctl_dout[15:8];
    end else if (kmp_wr_src1) begin
      hi_pend <= 1'b1;
      hi_dest <= 2'd2;
      hi_addr <= {3'd0, src1_waddr[6:1], 1'b1};
      hi_data <= ioctl_dout[15:8];
    end

    if (do_restore) begin
      joy1_stick_r       <= 2'd0;
      joy2_stick_r       <= 2'd0;
      mouse_speed_r      <= 2'd0;
      mouse_move_remap_r <= 1'b0;
      shift_toast_mode_r <= 1'b0;
      chord_mod_r        <= 10'h314;
      chord_key_r        <= 9'h04A;
      chord_cfg_we_r     <= 1'b1;
      kmp_toast_stb_r    <= 1'b1;
      kmp_toast_reset_r  <= 1'b1;
    end else begin
      if (kmp_dl_done) begin
        kmp_toast_stb_r   <= 1'b1;
        kmp_toast_reset_r <= 1'b0;
      end
      if (kmp_wr_cmod) chord_mod_r <= ioctl_dout[9:0];
      if (kmp_wr_ckey) begin
        chord_key_r    <= ioctl_dout[8:0];
        chord_cfg_we_r <= 1'b1;
      end
      if (kmp_wr_flags) begin
        joy1_stick_r       <= ioctl_dout[1:0];
        joy2_stick_r       <= ioctl_dout[3:2];
        mouse_speed_r      <= ioctl_dout[5:4];
        mouse_move_remap_r <= ioctl_dout[6];
        layer_set_we_r     <= 1'b1;
        layer_set_val_r    <= ioctl_dout[7];
        shift_toast_mode_r <= ioctl_dout[8];
      end
    end
  end

  // Physical mouse tracking (ps2_mouse_in[24] toggles on every packet).
  reg        phys_tog_q;
  reg  [2:0] phys_btn_r;
  reg  [1:0] phys_ext_btn_r;
  reg  [2:0] wheel_up_cnt, wheel_dn_cnt;
  reg  [2:0] mv_r_cnt, mv_l_cnt, mv_d_cnt, mv_u_cnt;
  wire       phys_pkt         = (ps2_mouse_in[24] != phys_tog_q);
  wire [2:0] cur_phys_btn     = phys_pkt ? ps2_mouse_in[2:0] : phys_btn_r;
  wire [1:0] cur_phys_ext_btn = phys_pkt ? ps2_mouse_ext_in[9:8] : phys_ext_btn_r;
  wire signed [7:0] phys_wheel_s = ps2_mouse_ext_in[7:0];
  wire signed [10:0] phys_dx_raw = {{2{ps2_mouse_in[4]}}, ps2_mouse_in[4], ps2_mouse_in[15:8]};
  wire signed [10:0] phys_dy_raw = {{2{ps2_mouse_in[5]}}, ps2_mouse_in[5], ps2_mouse_in[23:16]};

  // Analog stick digital synthesis.
  function automatic [3:0] ana_to_dpad(input [15:0] ana);
    reg signed [7:0] ax, ay;
    begin
      ax = ana[7:0];
      ay = ana[15:8];
      ana_to_dpad = {(ay < -ANA_DIG_THRESH), (ay > ANA_DIG_THRESH),
                     (ax < -ANA_DIG_THRESH), (ax > ANA_DIG_THRESH)};
    end
  endfunction

  wire ana1_dig_en = (active_mode == MODE_KEYPAD) || (active_mode == MODE_ARROWS) ||
                     ((active_mode == MODE_REMAPPED) && (joy1_stick_r == 2'd1));
  wire ana2_dig_en = (active_mode == MODE_REMAPPED) && (joy2_stick_r == 2'd1);
  wire ana34_dig_en = (active_mode == MODE_REMAPPED);

  wire [3:0] ana1_dpad = ana1_dig_en  ? ana_to_dpad(joy1_ana_in) : 4'd0;
  wire [3:0] ana2_dpad = ana2_dig_en  ? ana_to_dpad(joy2_ana_in) : 4'd0;
  wire [3:0] ana3_dpad = ana34_dig_en ? ana_to_dpad(joy3_ana_in) : 4'd0;
  wire [3:0] ana4_dpad = ana34_dig_en ? ana_to_dpad(joy4_ana_in) : 4'd0;

  wire [10:0] mouse_src_bits = {
      (mv_u_cnt != 3'd0), (mv_d_cnt != 3'd0), (mv_l_cnt != 3'd0), (mv_r_cnt != 3'd0),
      (wheel_dn_cnt != 3'd0), (wheel_up_cnt != 3'd0),
      cur_phys_ext_btn[1:0], cur_phys_btn[2:0]
  };
  wire [74:0] src_active = {
      mouse_src_bits,
      2'b00, joy4_dig_in[13:4], (joy4_dig_in[3:0] | ana4_dpad),
      2'b00, joy3_dig_in[13:4], (joy3_dig_in[3:0] | ana3_dpad),
      2'b00, joy2_dig_in[13:4], (joy2_dig_in[3:0] | ana2_dpad),
      2'b00, joy1_dig_in[13:4], (joy1_dig_in[3:0] | ana1_dpad)
  };

  // Single time-multiplexed target lookup & evaluator at scan_idx.
  wire       use_custom  = (scan_idx >= 7'd64) || (active_mode == MODE_REMAPPED);
  wire [7:0] preset_tgt  = (scan_idx < 7'd14) ? preset_joy1(active_mode, scan_idx[3:0]) :
                           ((scan_idx >= 7'd16) && (scan_idx < 7'd22)) ? (8'h88 + {5'd0, scan_idx[2:0]}) :
                           8'hFF;
  wire [7:0] cur_tgt     = use_custom ? tbl_q : preset_tgt;
  wire       cur_on      = !drain_active && tbl_valid && src_active[scan_idx];
  wire       want_down   = cur_on && !cur_tgt[7];
  wire       edge_due    = !reset && tbl_valid && (want_down != sent_key[scan_idx]);
  wire       scan_adv    = !edge_due || kbd_aux_ready;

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
  assign kbd_aux_code       = cur_tgt[6:0];
  assign kbd_aux_layer_tog  = aux_layer_tog_r;
  assign kbd_aux_layer_hold = aux_layer_hold_r;

  wire [6:0] scan_next   = (scan_idx == SCAN_LAST) ? 7'd0 : (scan_idx + 7'd1);
  wire [6:0] scan_raddr  = (reset || !tbl_valid) ? 7'd0 : (scan_adv ? scan_next : scan_idx);
  wire       scan_rlayer = (reset || !tbl_valid) ? 1'b0 :
                           (src_held[scan_raddr] ? src_layer[scan_raddr] : kbd_layer_active);

  always @(posedge clk) begin
    if (src_we) src_tbl[src_waddr] <= src_wdata;
    tbl_q       <= src_tbl[{scan_rlayer, scan_raddr}];
    tbl_layer_q <= scan_rlayer;
  end

  always @(posedge clk) begin
    if (reset) begin
      active_mode      <= ctrl_mode;
      sent_key         <= 75'd0;
      src_held         <= 75'd0;
      src_layer        <= 75'd0;
      scan_idx         <= 7'd0;
      tbl_valid        <= 1'b0;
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
      if (!tbl_valid) begin
        tbl_valid <= 1'b1;
      end else if (scan_adv) begin
        if (edge_due) sent_key[scan_idx] <= want_down;
        if (cur_is_tog && !src_held[scan_idx]) aux_layer_tog_r <= 1'b1;
        src_held[scan_idx] <= cur_on;
        if (cur_on && !src_held[scan_idx]) src_layer[scan_idx] <= tbl_layer_q;
        scan_idx <= scan_next;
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

      if ((sent_key == 75'd0) && !kmp_sel && !restore_pend && !src_restoring)
        active_mode <= ctrl_mode;

      if (kmp_dl_start || do_restore) begin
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

  assign joy1_dig_out = {6'd0, (joy1_latched | ps2_joy1_held)};
  assign joy2_dig_out = {8'd0, (joy2_latched | ps2_joy2_held)};
  assign joy1_ana_out = ((active_mode == MODE_JOYPAD) ||
                         ((active_mode == MODE_REMAPPED) && (joy1_stick_r == 2'd0))) ? joy1_ana_in : 16'd0;
  assign joy2_ana_out = ((active_mode != MODE_REMAPPED) || (joy2_stick_r == 2'd0)) ? joy2_ana_in : 16'd0;

  wire [2:0] mouse_btn_eff = mbtn_latched | ps2_mbtn_held;
  wire [3:0] mouse_dir_eff = mdir_latched | ps2_mdir_held;

  // 120 Hz mouse cursor synthesis & wheel/motion pulse decay.
  localparam integer MTICK_W = (MOUSE_TICK_DIV > 32'd1) ? $clog2(MOUSE_TICK_DIV) : 1;
  localparam [MTICK_W-1:0] MTICK_MAX = MTICK_W'((MOUSE_TICK_DIV > 32'd1) ? (MOUSE_TICK_DIV - 32'd1) : 32'd0);
  reg [MTICK_W-1:0] mtick_cnt;
  wire stick_mouse_tick = (mtick_cnt == {MTICK_W{1'b0}});

  function automatic signed [4:0] ana_step(input signed [7:0] v, input [1:0] spd);
    reg [7:0] mag;
    reg [3:0] base;
    reg [4:0] scaled;
    begin
      mag = v[7] ? (~v + 8'd1) : v;
      if (mag < 8'd24)       base = 4'd0;
      else if (mag < 8'd64)  base = 4'd1;
      else if (mag < 8'd104) base = 4'd2;
      else                   base = 4'd4;
      if (base == 4'd0)     scaled = 5'd0;
      else if (spd == 2'd1) scaled = (base == 4'd1) ? 5'd1 : {2'b00, base[3:1]};
      else if (spd == 2'd2) scaled = {base, 1'b0};
      else                  scaled = {1'b0, base};
      ana_step = v[7] ? -$signed(scaled) : $signed(scaled);
    end
  endfunction

  wire mouse_stick1_en = (active_mode == MODE_MOUSE) ||
                         ((active_mode == MODE_REMAPPED) && (joy1_stick_r == 2'd2));
  wire mouse_stick2_en = (active_mode == MODE_REMAPPED) && (joy2_stick_r == 2'd2);
  wire [1:0] m_spd     = (active_mode == MODE_MOUSE) ? 2'd0 : mouse_speed_r;

  wire signed [4:0] ana1_dx = mouse_stick1_en ? ana_step(joy1_ana_in[7:0],  m_spd) : 5'sd0;
  wire signed [4:0] ana1_dy = mouse_stick1_en ? ana_step(joy1_ana_in[15:8], m_spd) : 5'sd0;
  wire signed [4:0] ana2_dx = mouse_stick2_en ? ana_step(joy2_ana_in[7:0],  m_spd) : 5'sd0;
  wire signed [4:0] ana2_dy = mouse_stick2_en ? ana_step(joy2_ana_in[15:8], m_spd) : 5'sd0;
  wire signed [4:0] d_step  = (m_spd == 2'd1) ? 5'sd1 : (m_spd == 2'd2) ? 5'sd6 : 5'sd3;
  // PS/2 +Y is up; pc9821_mouse subtracts y_ext so positive dy moves the PC-98 cursor up.
  wire signed [4:0] dir_dx  = (mouse_dir_eff[0] ? d_step : 5'sd0) - (mouse_dir_eff[1] ? d_step : 5'sd0);
  wire signed [4:0] dir_dy  = (mouse_dir_eff[3] ? d_step : 5'sd0) - (mouse_dir_eff[2] ? d_step : 5'sd0);

  wire signed [6:0] synth_dx = {{2{ana1_dx[4]}}, ana1_dx} + {{2{ana2_dx[4]}}, ana2_dx} + {{2{dir_dx[4]}}, dir_dx};
  wire signed [6:0] synth_dy = -{{2{ana1_dy[4]}}, ana1_dy} - {{2{ana2_dy[4]}}, ana2_dy} + {{2{dir_dy[4]}}, dir_dy};
  wire              synth_move = !drain_active && stick_mouse_tick && ((synth_dx != 7'sd0) || (synth_dy != 7'sd0));

  function automatic [8:0] clamp9(input signed [10:0] v);
    begin
      if (v > 11'sd255)       clamp9 = 9'h0FF;
      else if (v < -11'sd256) clamp9 = 9'h100;
      else                    clamp9 = v[8:0];
    end
  endfunction

  wire               phys_pass = phys_pkt && !mouse_move_remap_r;
  wire signed [10:0] phys_dx_s = phys_pass ? phys_dx_raw : 11'sd0;
  wire signed [10:0] phys_dy_s = phys_pass ? phys_dy_raw : 11'sd0;
  wire signed [10:0] sum_dx    = phys_dx_s + (synth_move ? {{4{synth_dx[6]}}, synth_dx} : 11'sd0);
  wire signed [10:0] sum_dy    = phys_dy_s + (synth_move ? {{4{synth_dy[6]}}, synth_dy} : 11'sd0);

  reg       out_mouse_tog;
  reg [8:0] out_mouse_dx;
  reg [8:0] out_mouse_dy;
  reg [2:0] out_mouse_btn;
  wire      emit_mouse_pkt = phys_pass || synth_move || (mouse_btn_eff != out_mouse_btn);

  always @(posedge clk) begin
    if (reset) begin
      phys_tog_q     <= ps2_mouse_in[24];
      phys_btn_r     <= 3'd0;
      phys_ext_btn_r <= 2'd0;
      wheel_up_cnt   <= 3'd0;
      wheel_dn_cnt   <= 3'd0;
      mv_r_cnt       <= 3'd0;
      mv_l_cnt       <= 3'd0;
      mv_d_cnt       <= 3'd0;
      mv_u_cnt       <= 3'd0;
      mtick_cnt      <= MTICK_MAX;
      out_mouse_tog  <= 1'b0;
      out_mouse_dx   <= 9'd0;
      out_mouse_dy   <= 9'd0;
      out_mouse_btn  <= 3'd0;
    end else begin
      phys_tog_q <= ps2_mouse_in[24];
      if (phys_pkt) begin
        phys_btn_r     <= ps2_mouse_in[2:0];
        phys_ext_btn_r <= ps2_mouse_ext_in[9:8];
        if (phys_wheel_s > 8'sd0)       wheel_up_cnt <= 3'd4;
        else if (phys_wheel_s < 8'sd0)  wheel_dn_cnt <= 3'd4;
        if (mouse_move_remap_r) begin
          if (phys_dx_raw >= 11'sd2)       mv_r_cnt <= 3'd4;
          else if (phys_dx_raw <= -11'sd2) mv_l_cnt <= 3'd4;
          if (phys_dy_raw >= 11'sd2)       mv_u_cnt <= 3'd4;
          else if (phys_dy_raw <= -11'sd2) mv_d_cnt <= 3'd4;
        end
      end

      if (stick_mouse_tick) begin
        mtick_cnt <= MTICK_MAX;
        if (!(phys_pkt && (phys_wheel_s > 8'sd0)) && (wheel_up_cnt != 3'd0)) wheel_up_cnt <= wheel_up_cnt - 3'd1;
        if (!(phys_pkt && (phys_wheel_s < 8'sd0)) && (wheel_dn_cnt != 3'd0)) wheel_dn_cnt <= wheel_dn_cnt - 3'd1;
        if (!(phys_pkt && mouse_move_remap_r && (phys_dx_raw >=  11'sd2)) && (mv_r_cnt != 3'd0)) mv_r_cnt <= mv_r_cnt - 3'd1;
        if (!(phys_pkt && mouse_move_remap_r && (phys_dx_raw <= -11'sd2)) && (mv_l_cnt != 3'd0)) mv_l_cnt <= mv_l_cnt - 3'd1;
        if (!(phys_pkt && mouse_move_remap_r && (phys_dy_raw >=  11'sd2)) && (mv_u_cnt != 3'd0)) mv_u_cnt <= mv_u_cnt - 3'd1;
        if (!(phys_pkt && mouse_move_remap_r && (phys_dy_raw <= -11'sd2)) && (mv_d_cnt != 3'd0)) mv_d_cnt <= mv_d_cnt - 3'd1;
      end else begin
        mtick_cnt <= mtick_cnt - {{(MTICK_W-1){1'b0}}, 1'b1};
      end

      if (!mouse_move_remap_r) begin
        mv_r_cnt <= 3'd0;
        mv_l_cnt <= 3'd0;
        mv_u_cnt <= 3'd0;
        mv_d_cnt <= 3'd0;
      end

      if (emit_mouse_pkt) begin
        out_mouse_tog <= ~out_mouse_tog;
        out_mouse_dx  <= clamp9(sum_dx);
        out_mouse_dy  <= clamp9(sum_dy);
        out_mouse_btn <= mouse_btn_eff;
      end
    end
  end

  assign ps2_mouse_out = {out_mouse_tog, out_mouse_dy[7:0], out_mouse_dx[7:0],
                          2'b00, out_mouse_dy[8], out_mouse_dx[8], 1'b0, out_mouse_btn};

`ifdef VERILATOR
  always @(posedge clk) begin
    if (!reset && (kmp_wr_lut || kmp_wr_src0 || kmp_wr_src1) && hi_pend)
      $error("pc9821_input_remap: back-to-back ioctl_wr while high-byte write is pending");
  end
`endif

endmodule

`default_nettype wire
