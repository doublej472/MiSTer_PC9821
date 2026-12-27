// The uPD8251A keyboard port at 0x41/0x43 (NP2kai io/serial.c) and the PS/2 key translation.

`default_nettype none

module pc9821_kbd #(
    parameter integer SYS_CLOCK_HZ = 0,
    // NP2kai keystat.c: 500 ms delay, 50 ms interval.
    parameter [25:0] REPEAT_DELAY    = 26'(SYS_CLOCK_HZ / 2),
    parameter [25:0] REPEAT_INTERVAL = 26'(SYS_CLOCK_HZ / 20),
    // NP2kai's byte tick, 2,457,600 / 1920 = 1,280 bytes/s (io/serial.c keyboard_callback). The real link is 19200
    // bps with 11-bit frames, about 1,745 bytes/s (undoc98vol2 io_kb.txt).
    parameter [25:0] XFER_TICK_CYCLES = 26'(SYS_CLOCK_HZ / 1280),
    // TxRDY returns 80 to 158 counts of 2.4576 MHz after a 0x41 write (docs/probes/XAUTO2-XE10-KBDK.TXT:28-64).
    parameter [15:0] TX_BUSY_CYCLES = 16'(SYS_CLOCK_HZ / 29600)
) (
    input wire clk,
    input wire rst_n,

    input  wire       cs,
    input  wire       a0,
    input  wire       wr,
    input  wire       rd,
    input  wire [7:0] din,
    output wire [7:0] dout,

    output wire irq,
    input wire [10:0] ps2_key,
    // Configurable mode-shift chord (default RCtrl + /) and Layer 0/1 LUT load/restore.
    input wire        chord_cfg_we,
    input wire  [9:0] chord_mod_in,
    input wire  [8:0] chord_key_in,
    input wire        layer_set_we,
    input wire        layer_set_val,
    input wire        aux_layer_tog,
    input wire        aux_layer_hold,
    input wire        lut_clear,
    input wire        lut_we,
    input wire  [9:0] lut_waddr,
    input wire  [7:0] lut_wdata,
    input wire        lut_restore,
    input wire        aux_valid,
    input wire        aux_pressed,
    input wire  [6:0] aux_code,
    output wire       aux_ready,
    output wire       virt_valid,
    output wire       virt_pressed,
    output wire [6:0] virt_code,
    output wire       layer_active_out,
    output wire       layer_toast_stb,
    output wire       layer_toast_val,
    output wire [2:0] led_status,

    output reg  [7:0] dbg_events,
    output reg  [7:0] dbg_delivered,
    output reg  [7:0] dbg_rd_data,
    output reg  [7:0] dbg_wr_ctrl,
    output wire       dbg_rts,
    output wire       dbg_rx_en,
    output reg  [7:0] dbg_last_del,
    output reg  [7:0] dbg_ctrl0,
    output reg  [7:0] dbg_ctrl1
);

  localparam [7:0] KST_RXRDY = 8'h02;
  localparam [7:0] KST_PARITY = 8'h08;
  localparam [7:0] KST_OVERRUN = 8'h10;
  localparam [7:0] KST_FRAMING = 8'h20;

  localparam [3:0] LOCK_NUM = 4'h1;
  localparam [3:0] LOCK_CAPS = 4'h4;
  localparam [3:0] LOCK_KANA = 4'h8;

  // Default US PC-98 translation (NP2kai windows/winkbd.cpp key106[], wx/kbtrans.cpp ascii_to_pc98_106).
  function automatic [7:0] translate(input extended, input [7:0] set2);
    begin
      if (extended) begin
        case (set2)
          8'h11:   translate = 8'h35;
          8'h14:   translate = 8'h73;
          8'h1F:   translate = 8'h77;
          8'h27:   translate = 8'h78;
          // Right Alt is XFER, right Ctrl GRPH, left Alt NFER (NP2kai kbtrans.c). Menu is KANA; NP2kai makes it APP,
          // 0x79.
          8'h2F:   translate = 8'h72;
          8'h4A:   translate = 8'h41;
          8'h5A:   translate = 8'h1C;
          8'h69:   translate = 8'h3F;
          8'h6B:   translate = 8'h3B;
          8'h6C:   translate = 8'h3E;
          8'h70:   translate = 8'h38;
          8'h71:   translate = 8'h39;
          8'h72:   translate = 8'h3D;
          8'h74:   translate = 8'h3C;
          8'h75:   translate = 8'h3A;
          8'h77:   translate = 8'h60;
          8'h7A:   translate = 8'h37;
          8'h7C:   translate = 8'h61;
          8'h7D:   translate = 8'h36;
          default: translate = 8'hFF;
        endcase
      end else begin
        case (set2)
          8'h76: translate = 8'h00;
          8'h16: translate = 8'h01;
          8'h1E: translate = 8'h02;
          8'h26: translate = 8'h03;
          8'h25: translate = 8'h04;
          8'h2E: translate = 8'h05;
          8'h36: translate = 8'h06;
          8'h3D: translate = 8'h07;
          8'h3E: translate = 8'h08;
          8'h46: translate = 8'h09;
          8'h45: translate = 8'h0A;
          8'h4E: translate = 8'h0B;
          8'h55: translate = 8'h0C;
          8'h6A: translate = 8'h0D;
          8'h66: translate = 8'h0E;
          8'h0D: translate = 8'h0F;
          8'h15: translate = 8'h10;
          8'h1D: translate = 8'h11;
          8'h24: translate = 8'h12;
          8'h2D: translate = 8'h13;
          8'h2C: translate = 8'h14;
          8'h35: translate = 8'h15;
          8'h3C: translate = 8'h16;
          8'h43: translate = 8'h17;
          8'h44: translate = 8'h18;
          8'h4D: translate = 8'h19;
          8'h0E: translate = 8'h1A;
          8'h54: translate = 8'h1B;
          8'h5B: translate = 8'h28;
          8'h5D: translate = 8'h0D;
          8'h5A: translate = 8'h1C;
          8'h1C: translate = 8'h1D;
          8'h1B: translate = 8'h1E;
          8'h23: translate = 8'h1F;
          8'h2B: translate = 8'h20;
          8'h34: translate = 8'h21;
          8'h33: translate = 8'h22;
          8'h3B: translate = 8'h23;
          8'h42: translate = 8'h24;
          8'h4B: translate = 8'h25;
          8'h4C: translate = 8'h26;
          8'h52: translate = 8'h27;
          8'h1A: translate = 8'h29;
          8'h22: translate = 8'h2A;
          8'h21: translate = 8'h2B;
          8'h2A: translate = 8'h2C;
          8'h32: translate = 8'h2D;
          8'h31: translate = 8'h2E;
          8'h3A: translate = 8'h2F;
          8'h41: translate = 8'h30;
          8'h49: translate = 8'h31;
          8'h4A: translate = 8'h32;
          // RO: NP2kai sdlcnv106 INTERNATIONAL1, key106[0xE2] VK_OEM_102.
          8'h51: translate = 8'h33;
          8'h61: translate = 8'h33;
          8'h29: translate = 8'h34;
          8'h14: translate = 8'h74;
          8'h11: translate = 8'h51;
          8'h12, 8'h59: translate = 8'h70;
          // NP2kai keystat_down makes this 0x70; the BIOS counts only 0x70-0x74 as shift keys.
          8'h58: translate = 8'h71;
          // qemu-pc98 at_set1_to_pc98 (0x7B/0x79), NP2kai x/gtk2/gtk_keyboard.c xkeyconv_misc.
          8'h67: translate = 8'h51;
          8'h64: translate = 8'h35;
          8'h13: translate = 8'h72;
          8'h05: translate = 8'h62;
          8'h06: translate = 8'h63;
          8'h04: translate = 8'h64;
          8'h0C: translate = 8'h65;
          8'h03: translate = 8'h66;
          8'h0B: translate = 8'h67;
          8'h83: translate = 8'h68;
          8'h0A: translate = 8'h69;
          8'h01: translate = 8'h6A;
          8'h09: translate = 8'h6B;
          // VF1, VF2: NP2kai keystat.tbl 0x52/0x53.
          8'h78: translate = 8'h52;
          8'h07: translate = 8'h53;
          // Keypad = and comma: NP2kai keystat.tbl 0x4d/0x4f.
          8'h77: translate = 8'h4D;
          8'h7E: translate = 8'h4F;
          8'h7B: translate = 8'h40;
          8'h7C: translate = 8'h45;
          8'h79: translate = 8'h49;
          8'h6C: translate = 8'h42;
          8'h75: translate = 8'h43;
          8'h7D: translate = 8'h44;
          8'h6B: translate = 8'h46;
          8'h73: translate = 8'h47;
          8'h74: translate = 8'h48;
          8'h69: translate = 8'h4A;
          8'h72: translate = 8'h4B;
          8'h7A: translate = 8'h4C;
          8'h70: translate = 8'h4E;
          8'h71: translate = 8'h50;
          default: translate = 8'hFF;
        endcase
      end
    end
  endfunction

  // NP2kai keystat.tbl:146-230, KBEX_NONREP; 0x77 (left Win) repeats.
  function automatic nonrep(input [7:0] code);
    begin
      nonrep = ((code >= 8'h52) && (code <= 8'h56)) ||
               ((code >= 8'h62) && (code <= 8'h6B)) ||
               ((code >= 8'h70) && (code <= 8'h74)) ||
               (code == 8'h78) || (code == 8'h79);
    end
  endfunction

  // Built-in Layer 1 (Shift) default: US PC-98 with right-hand embedded numpad on 17 keys
  // (7 8 9 0 - = -> KP7..KP9 KP/ KP- KP=, U I O P -> KP4..KP6 KP*, J K L ; -> KP1..KP3 KP+, M , . -> KP0 KP, KP.).
  function automatic [7:0] translate_shift(input extended, input [7:0] set2);
    begin
      if (extended) begin
        translate_shift = translate(1'b1, set2);
      end else begin
        case (set2)
          8'h3D:   translate_shift = 8'h42;  // 7 -> KP7
          8'h3E:   translate_shift = 8'h43;  // 8 -> KP8
          8'h46:   translate_shift = 8'h44;  // 9 -> KP9
          8'h45:   translate_shift = 8'h41;  // 0 -> KP/
          8'h4E:   translate_shift = 8'h40;  // - -> KP-
          8'h55:   translate_shift = 8'h4D;  // = -> KP=
          8'h3C:   translate_shift = 8'h46;  // U -> KP4
          8'h43:   translate_shift = 8'h47;  // I -> KP5
          8'h44:   translate_shift = 8'h48;  // O -> KP6
          8'h4D:   translate_shift = 8'h45;  // P -> KP*
          8'h3B:   translate_shift = 8'h4A;  // J -> KP1
          8'h42:   translate_shift = 8'h4B;  // K -> KP2
          8'h4B:   translate_shift = 8'h4C;  // L -> KP3
          8'h4C:   translate_shift = 8'h49;  // ; -> KP+
          8'h3A:   translate_shift = 8'h4E;  // M -> KP0
          8'h41:   translate_shift = 8'h4F;  // , -> KP,
          8'h49:   translate_shift = 8'h50;  // . -> KP.
          default: translate_shift = translate(1'b0, set2);
        endcase
      end
    end
  endfunction

  (* ramstyle = "M10K, no_rw_check" *) reg [1:0][7:0] kbd_lut   [0:511];
  (* ramstyle = "M10K" *)              reg      [7:0] ps2_state [0:511];
  integer lut_i;
  initial begin
    for (lut_i = 0; lut_i < 512; lut_i = lut_i + 1) begin
      kbd_lut[lut_i][0] = translate(lut_i[8], lut_i[7:0]);
      kbd_lut[lut_i][1] = translate_shift(lut_i[8], lut_i[7:0]);
      ps2_state[lut_i]  = 8'd0;
    end
  end
  reg [7:0] status_reg;
  reg rts, rx_enabled, tx_enabled;
  // Carry-out timer: carries TX_BUSY_CYCLES clocks after a write.
  localparam integer TXB_W = (TX_BUSY_CYCLES > 16'd0) ? $clog2(TX_BUSY_CYCLES + 1) : 1;
  localparam [TXB_W-1:0] TXB_START = TXB_W'((1 << TXB_W) - TX_BUSY_CYCLES);
  reg [TXB_W-1:0] tx_busy;
  reg        tx_ready;
  wire       tx_load = cs && wr && !a0 && tx_enabled;
  wire [TXB_W:0] tx_next = {1'b0, tx_load ? TXB_START : tx_busy} + {{TXB_W{1'b0}}, !tx_load};
  reg [7:0] ctrl_writes;
  reg [7:0] rx_latch;
  // A command response replaces an unread one (NP2kai keyboard_ctrl).
  reg       rx_is_resp;
  reg       cmd_bit3;

  // One byte per tick (NP2kai keyboard_callback).
  localparam integer XFER_W = (XFER_TICK_CYCLES > 26'd1) ? $clog2(XFER_TICK_CYCLES) : 1;
  localparam [XFER_W-1:0] XFER_START = XFER_W'((1 << XFER_W) - 32'(XFER_TICK_CYCLES - 26'd1));
  reg [XFER_W-1:0] pace_div;
  reg        pace_ready;
  wire       deliver_key;
  wire [XFER_W:0] pace_next = {1'b0, deliver_key ? XFER_START : pace_div} + {{XFER_W{1'b0}}, !deliver_key};

  // Responses go before keys (NP2kai).
  reg [7:0] fifo[0:15];
  reg [3:0] fifo_head, fifo_tail;
  reg [4:0] fifo_cnt;
  localparam [2:0] RS_FA = 3'd0, RS_FC = 3'd1, RS_LOCK = 3'd2, RS_FB = 3'd3, RS_ID83 = 3'd4, RS_ID80 = 3'd5;
  reg [2:0] resp_id;
  reg [1:0] resp_lock;
  reg [1:0] resp_count;
  wire [7:0] resp_last = (resp_id == RS_FC)   ? 8'hFC :
                         (resp_id == RS_LOCK) ? {4'd0, resp_lock, 2'b00} :
                         (resp_id == RS_FB)   ? 8'hFB :
                         (resp_id == RS_ID83) ? 8'h83 :
                         (resp_id == RS_ID80) ? 8'h80 : 8'hFA;
  wire [7:0] resp_byte = (resp_count == 2'd1) ? resp_last :
                         ((resp_count == 2'd2) && resp_id[2]) ? 8'hA0 : 8'hFA;

  reg cmd_pending;
  reg [7:0] cmd_opcode;
  reg [3:0] lock_flags;
  // 0x9C 0x70 stops the repeat in NP2kai (keystat_ctrlsend, keystat_down) and the TMK PC-9801 converter wiki.
  // undoc98vol2 io_kb.txt and MAME pc98_kbd.cpp read it as a 1000 ms delay; no capture decides.
  reg repeat_inhibit;
  // 0x95 0x03 enables the Windows and APP keys (undoc98vol2 io_kb.txt); below 3 NP2kai skips codes from 0x75 up. A
  // keyboard reset leaves it.
  reg winkeys_en;
  (* ramstyle = "M10K" *) reg [7:0] key_state [0:127];
  reg [7:0]  rep_key;
  reg [1:0]  rep_pend;
  // Carry-out timer: REPEAT_DELAY clocks from the make, then REPEAT_INTERVAL.
  reg [25:0] rep_timer;
  wire       rep_load, rep_count;
  wire [26:0] rep_next = {1'b0, rep_load ? ~REPEAT_DELAY : (rep_pend != 2'd0) ? ~REPEAT_INTERVAL : rep_timer} +
                         {26'd0, rep_count};
  reg [1:0]  tap_brk;
  reg [7:0]  brk_owed;
  // Carry-out timer.
  reg [XFER_W-1:0] xfer_div;
  reg        xfer_gap;
  wire       xfer_load;
  wire [XFER_W:0] xfer_next = {1'b0, xfer_load ? XFER_START : xfer_div} + {{XFER_W{1'b0}}, !xfer_load};
  integer k;
  initial begin
    for (k = 0; k < 128; k = k + 1) key_state[k] = 8'b0;
  end
  /* verilator lint_off PROCASSINIT */
  reg ps2_key_prev = 1'b0;
  reg rst_n_prev   = 1'b0;
  /* verilator lint_on PROCASSINIT */

  reg [1:0][7:0] rom_q;
  reg [7:0]      ps2_st_q;
  /* verilator lint_off PROCASSINIT */
  reg [1:0]  ps2_key_q = 2'b00;
  reg        rom_valid = 1'b0;
  reg [5:0]  ps2_epoch = 6'd0;
  reg [8:0]  ps2_sw_cnt = 9'd0;
  reg [8:0]  ps2_sw_addr_q = 9'd0;
  reg        ps2_sw_rd = 1'b0;
  reg        ps2_wq_we = 1'b0;
  reg [8:0]  ps2_wq_addr = 9'd0;
  reg        ps2_wq_held = 1'b0;
  reg        ps2_wq_layer = 1'b0;
  /* verilator lint_on PROCASSINIT */

  // Unified mode-shift state (Layer 0 Base / Layer 1 Shift): persists across guest reset.
  reg        layer_toggle;
  reg  [3:0] kbd_hold_cnt;
  reg        chord_en_r;
  reg  [8:0] chord_mod_r;
  reg  [8:0] chord_key_r;
  reg  [8:0] ps2_id_q;
  reg        cmod_held;
  reg        ckey_held;
  reg        ckey_swallowed;
  reg        layer_toast_stb_r;
  reg        layer_toast_val_r;
  initial begin
    layer_toggle      = 1'b0;
    kbd_hold_cnt      = 4'd0;
    chord_en_r        = 1'b1;
    chord_mod_r       = 9'h114;  // Right Ctrl
    chord_key_r       = 9'h04A;  // /
    ps2_id_q          = 9'd0;
    cmod_held         = 1'b0;
    ckey_held         = 1'b0;
    ckey_swallowed    = 1'b0;
    layer_toast_stb_r = 1'b0;
    layer_toast_val_r = 1'b0;
  end

  wire       ps_event       = (ps2_key_q[1] != ps2_key_prev);
  wire       ps_incoming    = (ps2_key[10] != ps2_key_q[1]);
  wire       ps2_sw_owns    = !ps_incoming;
  wire [8:0] ps2_raddr      = ps2_sw_owns ? ps2_sw_cnt : {ps2_key[8], ps2_key[7:0]};
  wire       ps2_was_held   = (ps2_wq_we && (ps2_wq_addr == ps2_id_q)) ? ps2_wq_held :
                              (ps2_st_q[1] && (ps2_st_q[7:2] == ps2_epoch));
  wire       ps2_was_layer  = (ps2_wq_we && (ps2_wq_addr == ps2_id_q)) ? ps2_wq_layer : ps2_st_q[0];

  wire       layer_active   = layer_toggle ^ ((kbd_hold_cnt != 4'd0) || aux_layer_hold);
  wire       use_layer      = ps2_was_held ? ps2_was_layer : layer_active;
  wire [7:0] event_code     = rom_valid ? (use_layer ? rom_q[1] : rom_q[0]) : 8'hFF;

  wire       is_chord_mod   = chord_en_r && (ps2_id_q == chord_mod_r);
  wire       is_chord_key   = chord_en_r && (ps2_id_q == chord_key_r);
  wire       chord_make     = chord_en_r && ps_event && is_chord_key &&
                              ps2_key_q[0] && cmod_held && !ckey_held && !ckey_swallowed;
  wire       chord_brk      = ps_event && is_chord_key && !ps2_key_q[0] && ckey_swallowed;
  wire       chord_swallow  = chord_make || chord_brk ||
                              (ps_event && is_chord_key && ps2_key_q[0] && ckey_swallowed);
  wire       ps_ev_pass     = ps_event && !chord_swallow;

  wire       is_fn_toggle   = ps_ev_pass && (event_code == 8'hA0);
  wire       is_fn_hold     = ps_ev_pass && (event_code == 8'hA1);
  wire       fn_tog_make    = is_fn_toggle && ps2_key_q[0] && !ps2_was_held;
  wire       kbd_hold_inc   = is_fn_hold &&  ps2_key_q[0] && !ps2_was_held;
  wire       kbd_hold_dec   = is_fn_hold && !ps2_key_q[0] &&  ps2_was_held;

  wire       layer_clr      = !rst_n || lut_restore || lut_clear;
  wire       ps2_epoch_bump = (rst_n && !rst_n_prev) || lut_restore || lut_clear;
  wire       layer_tog_ev   = rst_n && !lut_restore && !layer_set_we &&
                              (fn_tog_make || chord_make || aux_layer_tog);
  wire       layer_toggle_n = lut_restore  ? 1'b0 :
                              layer_set_we ? layer_set_val :
                              layer_tog_ev ? ~layer_toggle : layer_toggle;
  wire [3:0] kbd_hold_cnt_n = layer_clr ? 4'd0 :
                              (kbd_hold_inc && (kbd_hold_cnt != 4'd15)) ? (kbd_hold_cnt + 4'd1) :
                              (kbd_hold_dec && (kbd_hold_cnt != 4'd0))  ? (kbd_hold_cnt - 4'd1) :
                              kbd_hold_cnt;

  assign layer_active_out = layer_active;
  assign layer_toast_stb  = layer_toast_stb_r;
  assign layer_toast_val  = layer_toast_val_r;

  reg        lut_restoring;
  reg  [8:0] lut_rest_addr;
  initial begin
    lut_restoring = 1'b0;
    lut_rest_addr = 9'd0;
  end
  wire       lut0_wr_en   = (lut_we && !lut_waddr[9]) || lut_restoring;
  wire       lut1_wr_en   = (lut_we &&  lut_waddr[9]) || lut_restoring;
  wire [8:0] lut_wr_addr  = lut_we ? lut_waddr[8:0] : lut_rest_addr;
  wire [7:0] lut0_wr_data = lut_we ? lut_wdata : translate(lut_rest_addr[8], lut_rest_addr[7:0]);
  wire [7:0] lut1_wr_data = lut_we ? lut_wdata : translate_shift(lut_rest_addr[8], lut_rest_addr[7:0]);

  always @(posedge clk) begin
    if (lut_we) begin
      lut_restoring <= 1'b0;
    end else if (lut_restore) begin
      lut_restoring <= 1'b1;
      lut_rest_addr <= 9'd0;
    end else if (lut_restoring) begin
      if (lut_rest_addr == 9'd511) lut_restoring <= 1'b0;
      else                         lut_rest_addr <= lut_rest_addr + 9'd1;
    end
  end

  wire       ps2_st_we    = rst_n && !ps2_epoch_bump && ps_ev_pass && (ps2_key_q[0] ? !ps2_was_held : ps2_was_held);
  wire       ps2_st_held  = ps2_key_q[0];
  wire       ps2_st_layer = ps2_key_q[0] ? layer_active : 1'b0;
  wire       ps2_sw_clear = !ps2_epoch_bump && ps2_sw_rd && (ps2_st_q[7:2] != ps2_epoch) &&
                            !(ps2_wq_we && (ps2_wq_addr == ps2_sw_addr_q)) &&
                            !(ps2_st_we && (ps2_id_q == ps2_sw_addr_q));

  always @(posedge clk) begin
    if (lut0_wr_en) kbd_lut[lut_wr_addr][0] <= lut0_wr_data;
    if (lut1_wr_en) kbd_lut[lut_wr_addr][1] <= lut1_wr_data;
    rom_q     <= kbd_lut[{ps2_key[8], ps2_key[7:0]}];
    ps2_st_q  <= ps2_state[ps2_raddr];
    if (ps2_st_we)         ps2_state[ps2_id_q]      <= {ps2_epoch, ps2_st_held, ps2_st_layer};
    else if (ps2_sw_clear) ps2_state[ps2_sw_addr_q] <= {ps2_epoch, 2'b00};
    if (ps2_epoch_bump) begin
      ps2_epoch <= ps2_epoch + 6'd1;
      ps2_wq_we <= 1'b0;
    end else begin
      ps2_wq_we    <= ps2_st_we;
      ps2_wq_addr  <= ps2_id_q;
      ps2_wq_held  <= ps2_st_held;
      ps2_wq_layer <= ps2_st_layer;
    end
    ps2_sw_rd <= ps2_sw_owns;
    if (ps2_sw_owns) begin
      ps2_sw_addr_q <= ps2_sw_cnt;
      ps2_sw_cnt    <= ps2_sw_cnt + 9'd1;
    end
    rom_valid <= 1'b1;
    ps2_key_q <= ps2_key[10:9];
    ps2_id_q  <= {ps2_key[8], ps2_key[7:0]};
  end

  always @(posedge clk) begin
    layer_toggle      <= layer_toggle_n;
    layer_toast_stb_r <= layer_tog_ev;
    layer_toast_val_r <= layer_toggle_n;
    if (lut_restore) begin
      chord_en_r  <= 1'b1;
      chord_mod_r <= 9'h114;
      chord_key_r <= 9'h04A;
    end else if (chord_cfg_we) begin
      chord_en_r  <= chord_mod_in[9];
      chord_mod_r <= chord_mod_in[8:0];
      chord_key_r <= chord_key_in;
    end
    kbd_hold_cnt <= kbd_hold_cnt_n;
    if (!rst_n || lut_restore || chord_cfg_we) begin
      cmod_held      <= 1'b0;
      ckey_held      <= 1'b0;
      ckey_swallowed <= 1'b0;
    end else begin
      if (chord_make)     ckey_swallowed <= 1'b1;
      else if (chord_brk) ckey_swallowed <= 1'b0;
      if (ps_event && is_chord_mod) cmod_held <= ps2_key_q[0];
      if (ps_event && is_chord_key) ckey_held <= ps2_key_q[0];
    end
  end
  wire event_mapped = !event_code[7];
  assign aux_ready    = !ps_event;
  wire   aux_take     = aux_valid && aux_ready;
  assign virt_valid   = ps_ev_pass && event_code[7] && (event_code < 8'hA0);
  assign virt_pressed = ps2_key_q[0];
  assign virt_code    = event_code[6:0];

  wire       kbd_ev_valid   = (ps_ev_pass && event_mapped) || aux_take;
  wire [7:0] kbd_ev_code    = ps_event ? event_code : {1'b0, aux_code};
  wire       kbd_ev_lock    = (kbd_ev_code == 8'h71) || (kbd_ev_code == 8'h72);
  wire       kbd_ev_pressed = ps_event ? ps2_key_q[0] : aux_pressed;

  reg [7:0] key_q;
  /* verilator lint_off PROCASSINIT */
  reg [6:0] key_epoch = 7'd0;
  /* verilator lint_on PROCASSINIT */
  reg [7:0] ev2_code;
  reg       ev2_lock;
  reg       ev2_pressed;
  reg       ev2_valid;
  reg [6:0] wq_addr;
  reg       wq_down;
  reg       wq_we;
  always @(posedge clk) begin
    ev2_code    <= kbd_ev_code;
    ev2_lock    <= kbd_ev_lock;
    ev2_pressed <= kbd_ev_pressed;
    ev2_valid   <= kbd_ev_valid;
  end

  wire key_down_now = wq_we && (wq_addr == ev2_code[6:0]) ? wq_down :
                      (key_q[0] && (key_q[7:1] == key_epoch));
  wire ext_key_ok  = winkeys_en || (ev2_code < 8'h75);
  wire normal_make = ev2_valid && !ev2_lock && ev2_pressed && !key_down_now && ext_key_ok;
  wire normal_break = ev2_valid && !ev2_lock && !ev2_pressed && key_down_now;
  wire lock_press = ev2_valid && ev2_lock && ev2_pressed &&
                    !key_down_now;
  wire event_valid = normal_make || normal_break || lock_press;
  wire [7:0] event_data = ev2_lock ?
      ((ev2_code == 8'h71) ?
       (lock_flags[2] ? (ev2_code | 8'h80) : ev2_code) :
       (lock_flags[3] ? (ev2_code | 8'h80) : ev2_code)) :
      (ev2_pressed ? ev2_code : (ev2_code | 8'h80));

  // NP2kai keyboard_callback `status & 2`.
  wire can_deliver = !status_reg[1];
  wire deliver_resp = can_deliver && (resp_count != 2'd0);
  assign deliver_key = can_deliver && (resp_count == 2'd0) && (fifo_cnt != 5'd0) && pace_ready;
  wire st_read    = cs && rd && !a0;
  wire st_errclr  = cs && wr && a0 && !din[6] && din[4];
  wire st_overrun = !kbd_reset_now && event_valid && !enqueue_key;
  wire st_deliver = !kbd_reset_now && (deliver_resp || deliver_key);
  wire fifo_can_enqueue = (fifo_cnt < 5'd16) || deliver_key;
  // OE does not occur while the handshake is kept (undoc98vol2 io_kb.txt, port 0x43 bit 4).
  wire [8:0] fifo_owed = {4'd0, fifo_cnt} + {1'b0, brk_owed} + {7'd0, tap_brk};
  wire       room_1    = (fifo_owed < 9'd16) || (deliver_key && (fifo_owed == 9'd16));
  wire       room_2    = (fifo_owed < 9'd15) || (deliver_key && (fifo_owed == 9'd15));
  wire event_enqueue = event_valid && (normal_break ? fifo_can_enqueue :
                                       normal_make  ? room_2 : room_1);
  // Pause is STOP (NP2kai sdl/kbtrans.c:22 `{RETROK_PAUSE, 0x60}`). hps_io gives it no release:
  // sys/hps_io.sv:340 `if(ps2_key_raw == 'hF014F077) ps2_key[9:0] <= 'h377;`
  wire tap_event = (ev2_code == 8'h60);
  wire tap_brk_set = normal_make && tap_event && event_enqueue;
  wire tap_enqueue = (tap_brk != 2'd0) && fifo_can_enqueue && !event_valid;
  wire repeat_push = (rep_pend != 2'd0) && ((rep_pend == 2'd2) ? room_2 : room_1) &&
                     !event_valid && !tap_enqueue;
  wire [7:0] repeat_push_data = (rep_pend == 2'd2) ? (rep_key | 8'h80) : rep_key;
  wire enqueue_key = event_enqueue || tap_enqueue || repeat_push;
  wire [7:0] enqueue_data = event_enqueue ? event_data :
                            (tap_enqueue ? (8'h60 | 8'h80) : repeat_push_data);

  // NP2kai keyboard_resetsignal()
  wire kbd_reset_now = cs && wr && a0 && !din[3] && cmd_bit3;
  // An unknown 0x9D parameter gets no answer (NP2kai keystat_ctrlsend, qemu pc98-kbd.c).
  wire cmd_9d_no_reply = cs && wr && !a0 && tx_enabled && cmd_pending &&
                         (cmd_opcode == 8'h9D) &&
                         (din != 8'h60) && (din[7:4] != 4'h7);
  wire resp_load = cs && wr && !a0 && tx_enabled && !cmd_9d_no_reply;
  // NP2kai keystat.c:283-284
  wire inhibit_wr = cs && wr && !a0 && tx_enabled && cmd_pending &&
                    (cmd_opcode == 8'h9C) && (din == 8'h70);
  // The ITF's 0x00, 0x9F identity probe needs the stale byte gone (BANK4@0x1988/0x1992; NP2kai keyboard_ctrl).
  wire st_resp_clear = resp_load && rx_is_resp;

  // A keyboard reset keeps held keys (NP2kai keyboard_resetsignal); a release landing on the
  // reset cycle still retires the held state and its brk_owed reservation.
  wire       ev2_kwe   = rst_n && ev2_valid && (!ev2_pressed || (!kbd_reset_now && event_enqueue));
  wire       ev2_kdown = !kbd_reset_now && ev2_pressed && event_enqueue && !tap_event;
  wire [7:0] ev2_kdata = {key_epoch, ev2_kdown};
  wire [6:0] ev2_kaddr = ev2_code[6:0];
  /* verilator lint_off PROCASSINIT */
  reg [6:0] sw_cnt = 7'd0;
  reg [6:0] sw_addr_q = 7'd0;
  reg       sw_rd = 1'b0;
  /* verilator lint_on PROCASSINIT */
  wire       sw_owns  = !ps_event && !aux_take;
  wire [6:0] k_raddr  = sw_owns ? sw_cnt : (ps_event ? event_code[6:0] : aux_code);
  wire       sw_clear = sw_rd && (key_q[7:1] != key_epoch) &&
                        !(wq_we && (wq_addr == sw_addr_q)) &&
                        !(ev2_kwe && (ev2_kaddr == sw_addr_q));
  always @(posedge clk) begin
    key_q <= key_state[k_raddr];
    if (ev2_kwe)       key_state[ev2_kaddr] <= ev2_kdata;
    else if (sw_clear) key_state[sw_addr_q] <= {key_epoch, 1'b0};
    wq_addr <= ev2_kaddr;
    wq_down <= ev2_kdown;
    wq_we   <= ev2_kwe;
    sw_rd <= sw_owns;
    if (sw_owns) begin
      sw_addr_q <= sw_cnt;
      sw_cnt    <= sw_cnt + 7'd1;
    end
  end

  assign rep_load  = ev2_valid && !ev2_lock && ev2_pressed && event_enqueue && !tap_event && !nonrep(ev2_code);
  assign rep_count = !rep_load && (rep_pend == 2'd0) && !repeat_inhibit && !inhibit_wr;
  always @(posedge clk) rep_timer <= rep_next[25:0];

  always @(posedge clk) tx_busy <= tx_next[TXB_W-1:0];

  always @(posedge clk) pace_div <= pace_next[XFER_W-1:0];

  assign xfer_load = st_deliver || xfer_gap;
  always @(posedge clk) xfer_div <= xfer_next[XFER_W-1:0];

  always @(posedge clk) begin
    ps2_key_prev <= ps2_key_q[1];
    rst_n_prev   <= rst_n;
    if (rst_n && !rst_n_prev) key_epoch <= key_epoch + 7'd1;
    if (!rst_n) begin
      status_reg   <= 8'd0;
      tx_ready     <= 1'b1;
      rts          <= 1'b1;
      rx_enabled   <= 1'b0;
      tx_enabled   <= 1'b0;
      rx_latch     <= 8'hFF;
      rx_is_resp   <= 1'b0;
      cmd_bit3     <= 1'b0;
      fifo_head    <= 4'd0;
      fifo_tail    <= 4'd0;
      fifo_cnt     <= 5'd0;
      resp_id      <= RS_FA;
      resp_lock    <= 2'd0;
      resp_count   <= 2'd0;
      cmd_pending  <= 1'b0;
      cmd_opcode   <= 8'd0;
      lock_flags   <= 4'd0;
      repeat_inhibit <= 1'b0;
      winkeys_en   <= 1'b0;
      xfer_gap     <= 1'b1;
      pace_ready   <= 1'b1;
      rep_key      <= 8'hFF;
      rep_pend     <= 2'd0;
      tap_brk      <= 2'd0;
      brk_owed     <= 8'd0;
      ctrl_writes  <= 8'd0;
      dbg_events   <= 8'd0;
      dbg_delivered<= 8'd0;
      dbg_rd_data  <= 8'd0;
      dbg_wr_ctrl  <= 8'd0;
      dbg_last_del <= 8'd0;
      dbg_ctrl0    <= 8'd0;
      dbg_ctrl1    <= 8'd0;
    end else begin

      if (cs && wr && a0) begin
        if (ctrl_writes == 8'd0)      dbg_ctrl0 <= din;
        else if (ctrl_writes == 8'd1) dbg_ctrl1 <= din;
        if (ctrl_writes != 8'hFF) ctrl_writes <= ctrl_writes + 8'd1;
        // NP2kai io/serial.c:45, :55-66
        if (din[6]) begin
          rts        <= 1'b1;
          rx_enabled <= 1'b0;
          tx_enabled <= 1'b0;
        end else begin
          rts        <= din[5];
          rx_enabled <= din[2];
          tx_enabled <= din[0];
        end

        // Bit 3 falling is a keyboard reset (NP2kai keyboard_o43); the ITF does it with 0x3A, 0x32
        // (BANK4@0x04BEA/0x04BF6).
        if (kbd_reset_now) begin
          resp_count <= 2'd0;
          rx_is_resp <= 1'b0;
          fifo_head  <= 4'd0;
          fifo_tail  <= 4'd0;
          fifo_cnt   <= 5'd0;
          // NP2kai `keyctrl.reqparam = 0`.
          cmd_pending <= 1'b0;
          cmd_opcode  <= 8'd0;
          rep_key   <= 8'hFF;
          rep_pend  <= 2'd0;
        end
        cmd_bit3 <= din[3];
      end

      // 0x99 answers FA FB (docs/probes/XAUTO2-XE10-KBDK.TXT:46).
      if (cs && wr && !a0 && tx_enabled) begin
        if (cmd_pending) begin
          cmd_pending <= 1'b0;
          case (cmd_opcode)
            8'h95: begin
              winkeys_en <= (din >= 8'h03);
              resp_id    <= RS_FA;
              resp_count <= 2'd1;
            end
            8'h9C: begin
              repeat_inhibit <= (din == 8'h70);
              resp_id    <= RS_FA;
              resp_count <= 2'd1;
            end
            8'h9D: begin
              // CAPS and KANA only: docs/probes/KIT13-XE10-KLAMP.TXT:36 `b=FA00 s=8787` after 9D 71.
              if (din == 8'h60) begin
                resp_id    <= RS_LOCK;
                resp_lock  <= lock_flags[3:2];
                resp_count <= 2'd2;
              end else if (din[7:4] == 4'h7) begin
                lock_flags <= din[3:0] & (LOCK_NUM | LOCK_CAPS | LOCK_KANA);
                resp_id    <= RS_FA;
                resp_count <= 2'd1;
              end else begin
              end
            end
            default: begin
              resp_id    <= RS_FC;
              resp_count <= 2'd1;
            end
          endcase
        end else begin
          case (din)
            8'h95, 8'h9C, 8'h9D: begin
              cmd_opcode  <= din;
              cmd_pending <= 1'b1;
              resp_id     <= RS_FA;
              resp_count  <= 2'd1;
            end
            8'h96: begin
              // The keyboard's ID: NP2kai FA A0 83; qemu's last byte is 85.
              resp_id    <= RS_ID83;
              resp_count <= 2'd3;
            end
            8'h99: begin
              resp_id    <= RS_FB;
              resp_count <= 2'd2;
            end
            8'h9F: begin
              resp_id    <= RS_ID80;
              resp_count <= 2'd3;
            end
            default: begin
              resp_id    <= RS_FC;
              resp_count <= 2'd1;
            end
          endcase
        end
      end

      // NP2kai keystat.c keyrepeat_proc: a break and a make, always both.
      if (!kbd_reset_now && rep_key != 8'hFF) begin
        if (rep_pend == 2'd0) begin
          if (!repeat_inhibit && !inhibit_wr) begin
            if (rep_next[26]) rep_pend <= 2'd2;
          end
        end else if (repeat_push) begin
          rep_pend <= rep_pend - 2'd1;
        end
      end

      // Lock keys send one byte per press (NP2kai keystat.c).
      if (!kbd_reset_now && ev2_valid) begin
        if (ev2_lock) begin
          if (ev2_pressed) begin
            if (event_enqueue) begin
              if (ev2_code == 8'h71) lock_flags <= lock_flags ^ LOCK_CAPS;
              else lock_flags <= lock_flags ^ LOCK_KANA;
            end
          end
        end else begin
          if (ev2_pressed && event_enqueue && !tap_event) begin
            if (!nonrep(ev2_code)) begin
              rep_key   <= ev2_code;
              rep_pend  <= 2'd0;
            end
          end else if (!ev2_pressed) begin
            if (ev2_code == rep_key) begin
              rep_key  <= 8'hFF;
              rep_pend <= 2'd0;
            end
          end
        end
      end

      if (!kbd_reset_now) begin
        if (enqueue_key) begin
          fifo[fifo_head] <= enqueue_data;
          fifo_head <= fifo_head + 4'd1;
        end
        if (deliver_key) fifo_tail <= fifo_tail + 4'd1;

        case ({
          enqueue_key, deliver_key
        })
          2'b10:   fifo_cnt <= fifo_cnt + 5'd1;
          2'b01:   fifo_cnt <= fifo_cnt - 5'd1;
          default: ;
        endcase
      end

      if (kbd_reset_now)    tap_brk <= 2'd0;
      else if (tap_enqueue) tap_brk <= tap_brk - 2'd1;
      else if (tap_brk_set) tap_brk <= tap_brk + 2'd1;

      if (!kbd_reset_now && normal_make && event_enqueue && !tap_event)
        brk_owed <= brk_owed + 8'd1;
      else if (normal_break && (kbd_reset_now || event_enqueue))
        brk_owed <= brk_owed - 8'd1;

      if (!kbd_reset_now && ev2_valid)                               dbg_events    <= dbg_events + 8'd1;
      if (!kbd_reset_now && (deliver_key || deliver_resp))           dbg_delivered <= dbg_delivered + 8'd1;
      if (cs && rd && !a0)                         dbg_rd_data   <= dbg_rd_data + 8'd1;
      if (cs && wr && a0)                          dbg_wr_ctrl   <= dbg_wr_ctrl + 8'd1;

      if (!kbd_reset_now && st_resp_clear) begin
        rx_latch   <= 8'hFF;
        rx_is_resp <= 1'b0;
      end else if (!kbd_reset_now && deliver_resp) begin
        dbg_last_del <= resp_byte;
        rx_latch   <= resp_byte;
        rx_is_resp <= 1'b1;
        if (!resp_load) begin
          resp_count <= resp_count - 2'd1;
        end
      end else if (!kbd_reset_now && deliver_key) begin
        dbg_last_del <= fifo[fifo_tail];
        rx_latch   <= fifo[fifo_tail];
        rx_is_resp <= 1'b0;
      end else if (!kbd_reset_now && st_read) begin
        rx_is_resp <= 1'b0;
      end

      status_reg <= kbd_reset_now ? 8'd0 :
                    ((status_reg & ~(st_read       ? KST_RXRDY : 8'h00)
                                 & ~(st_resp_clear ? KST_RXRDY : 8'h00)
                                 & ~(st_errclr ? (KST_PARITY | KST_OVERRUN | KST_FRAMING) : 8'h00))
                     | (st_overrun ? KST_OVERRUN : 8'h00)
                     | (st_deliver ? KST_RXRDY : 8'h00));

      xfer_gap <= (XFER_TICK_CYCLES < 26'd2) ? !st_deliver : xfer_next[XFER_W];

      if (cs && wr && a0 && din[6]) tx_ready <= 1'b1;
      else if (tx_load)             tx_ready <= (TX_BUSY_CYCLES == 16'd0);
      else if (tx_next[TXB_W])      tx_ready <= 1'b1;

      if (kbd_reset_now)          pace_ready <= 1'b1;
      else if (deliver_key)       pace_ready <= (XFER_TICK_CYCLES < 26'd2);
      else if (pace_next[XFER_W]) pace_ready <= 1'b1;
    end
  end

  // IRQ1 holds with RXRDY (qemu pc98-kbd.c:470) and pulses again each tick (NP2kai keyboard_callback).
  assign irq = status_reg[1] && !st_read && !xfer_gap;
  assign dout     = a0 ? (status_reg | {5'b10000, tx_ready, 1'b0, tx_ready}) : rx_latch;
  assign dbg_rts  = rts;
  assign dbg_rx_en = rx_enabled;
  // NP2kai reloadled(); Num Lock LED also indicates active Shift / embedded numpad layer.
  assign led_status = {lock_flags[3], (lock_flags[0] | layer_active), lock_flags[2]};

`ifdef VERILATOR
  always @(posedge clk) begin
    if (rst_n && ps_event && aux_take)
      $error("pc9821_kbd: ps_event and aux_take coincided in the same cycle");
  end
`endif

endmodule

`default_nettype wire
