// uPD8251A keyboard controller at 0x41/0x43: NP2kai io/serial.c; key translation after qemu-pc98 hw/input/pc98-kbd.c at_set1_to_pc98.

`default_nettype none

module pc9821_kbd #(
    parameter integer SYS_CLOCK_HZ = 50_000_000,
    // Typematic defaults: NP2kai keystat.c (500 ms delay, 50 ms interval).
    parameter [25:0] REPEAT_DELAY    = 26'(SYS_CLOCK_HZ / 2),
    parameter [25:0] REPEAT_INTERVAL = 26'(SYS_CLOCK_HZ / 20),
    // Re-poke tick: NP2kai io/serial.c keyboard_callback, xferclock = realclock / 1920 (keyboard_changeclock), 2,457,600 / 1920 = 1,280 bytes/s.
    // The real link is 19200 bps, 11-bit frames (undoc98vol2 io_kb.txt), about 1,745 bytes/s.
    parameter [25:0] XFER_TICK_CYCLES = 26'(SYS_CLOCK_HZ / 1280)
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
    input wire        layout_jis,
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

  // Keys map by position: NP2kai sdl/kbtrans.c sdlcnv106, qemu-pc98 pc98-kbd.c at_set1_to_pc98; Shift gives the BIOS table's legend (BANK7@0x632B).
  // US layout gives the caps' symbols: NP2kai windows/winkbd.cpp key106[], wx/kbtrans.cpp ascii_to_pc98_106 (sdlcnv101 maps by position instead).
  function automatic [7:0] translate(input jis, input extended, input [7:0] set2);
    begin
      if (extended) begin
        case (set2)
          8'h11:   translate = 8'h35;
          8'h14:   translate = 8'h73;
          8'h1F:   translate = 8'h77;
          8'h27:   translate = 8'h78;
          // Right Alt -> XFER, right Ctrl -> GRPH, left Alt -> NFER: NP2kai kbtrans.c. Menu -> KANA 0x72; NP2kai uses APP 0x79.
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
          8'h0E: translate = jis ? 8'hFF : 8'h1A;
          8'h54: translate = jis ? 8'h1A : 8'h1B;
          8'h5B: translate = jis ? 8'h1B : 8'h28;
          8'h5D: translate = jis ? 8'h28 : 8'h0D;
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
          // RO 0x33: NP2kai sdlcnv106 INTERNATIONAL1; windows/winkbd.cpp key106[0xE2] VK_OEM_102.
          8'h51: translate = 8'h33;
          8'h61: translate = 8'h33;
          8'h29: translate = 8'h34;
          8'h14: translate = 8'h74;
          8'h11: translate = 8'h51;
          8'h12, 8'h59: translate = 8'h70;
          // NP2kai keystat.c keystat_down folds RSHIFT 0x7D onto 0x70; the BIOS shift byte (0x53A bit 0) is written only for keys 0x70-0x74.
          8'h58: translate = 8'h71;
          // JIS conversion keys: qemu-pc98 at_set1_to_pc98 (0x7B/0x79), NP2kai x/gtk2/gtk_keyboard.c xkeyconv_misc.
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
          // F11/F12 -> VF1/VF2: NP2kai keystat.tbl 0x52/0x53.
          8'h78: translate = 8'h52;
          8'h07: translate = 8'h53;
          // NumLock/ScrollLock -> keypad =/,: NP2kai keystat.tbl 0x4d/0x4f; kbdmng.c kbdmng_f12keys.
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

  function automatic [2:0] remap_slot(input extended, input [7:0] set2);
    begin
      if (extended) remap_slot = 3'b000;
      else case (set2)
        8'h0E:   remap_slot = 3'b100;
        8'h54:   remap_slot = 3'b101;
        8'h5B:   remap_slot = 3'b110;
        8'h5D:   remap_slot = 3'b111;
        default: remap_slot = 3'b000;
      endcase
    end
  endfunction

  // Non-repeating keys: NP2kai keystat.tbl:146-230 kbexflag KBEX_NONREP; 0x77 (left Win) repeats.
  function automatic nonrep(input [7:0] code);
    begin
      nonrep = ((code >= 8'h52) && (code <= 8'h56)) ||
               ((code >= 8'h62) && (code <= 8'h6B)) ||
               ((code >= 8'h70) && (code <= 8'h74)) ||
               (code == 8'h78) || (code == 8'h79);
    end
  endfunction

  (* ramstyle = "M10K" *) reg [7:0] kbd_lut [0:1023];
  integer lut_i;
  initial begin
    for (lut_i = 0; lut_i < 1024; lut_i = lut_i + 1) begin
      kbd_lut[lut_i] = translate(lut_i[9], lut_i[8], lut_i[7:0]);
    end
  end
  reg [7:0] status_reg;
  reg rts, rx_enabled, tx_enabled;
  reg [7:0] ctrl_writes;
  reg [7:0] rx_latch;
  // A command response replaces a pending unread one: NP2kai keyboard_ctrl() clears keybrd.ctrls.
  reg       rx_is_resp;
  reg       cmd_bit3;

  // Presentation pace: NP2kai io/serial.c keyboard_callback moves one byte per xferclock tick (realclock / 1920).
  localparam integer XFER_W = (XFER_TICK_CYCLES > 26'd1) ? $clog2(XFER_TICK_CYCLES) : 1;
  localparam [XFER_W-1:0] XFER_ONE  = 1;
  localparam [25:0]       XFER_LAST26 = XFER_TICK_CYCLES - 26'd1;
  localparam [XFER_W-1:0] XFER_LAST = XFER_LAST26[XFER_W-1:0];
  reg [XFER_W-1:0] pace_div;
  wire       pace_ready = (pace_div == '0);

  // Control responses outrank key traffic: NP2kai.
  reg [7:0] fifo[0:15];
  reg [3:0] fifo_head, fifo_tail;
  reg [4:0] fifo_cnt;
  reg [23:0] resp_shift;
  reg [1:0] resp_count;

  reg cmd_pending;
  reg [7:0] cmd_opcode;
  reg [3:0] lock_flags;
  // 0x9C parameter: NP2kai keystat.c keystat_ctrlsend case 0x9c stores keyrep and keystat_down suppresses repeats at 0x70.
  // undoc98vol2 io_kb.txt (9Ch) and MAME pc98_kbd.cpp define bits 6,5 as delay and 4-0 as speed (0x70 a 1000 ms delay); the TMK PC-9801 converter wiki calls 9C 70 "inhibit key repeating"; no capture decides.
  reg repeat_inhibit;
  // 0x95 parameter: undoc98vol2 io_kb.txt (95h, 03h = Windows keys and APP enabled); NP2kai keystat.c kbdtype starts at 1 and keystat_down skips keycodes >= 0x75 below 3;
  // keystat_ctrlreset leaves it.
  reg winkeys_en;
  (* ramstyle = "M10K" *) reg [7:0] key_state [0:127];
  reg [7:0]  rep_key;
  reg [1:0]  rep_pend;
  reg [25:0] rep_timer;
  reg [1:0]  tap_brk;
  reg [7:0]  brk_owed;
  reg [XFER_W-1:0] xfer_div;
  integer k;
  initial begin
    for (k = 0; k < 128; k = k + 1) key_state[k] = 8'b0;
  end
  /* verilator lint_off PROCASSINIT */
  reg ps2_key_prev = 1'b0;
  reg rst_n_prev   = 1'b0;
  /* verilator lint_on PROCASSINIT */

  reg [7:0]  rom_q;
  /* verilator lint_off PROCASSINIT */
  reg [1:0]  ps2_key_q = 2'b00;
  reg        rom_valid = 1'b0;
  reg [3:0]  held     = 4'b0000;
  reg [3:0]  held_jis = 4'b0000;
  /* verilator lint_on PROCASSINIT */
  reg  [2:0] slot_q;
  reg        lut_jis_q;
  wire ps_event = (ps2_key_q[1] != ps2_key_prev);
  wire [2:0] key_slot  = remap_slot(ps2_key[8], ps2_key[7:0]);
  wire       rec_byp   = ps_event && (slot_q == key_slot);
  wire       rec_held  = rst_n && (rec_byp ? ps2_key_q[0] : held[key_slot[1:0]]);
  wire       rec_jis   = rec_byp ? lut_jis_q    : held_jis[key_slot[1:0]];
  wire       lut_jis   = (key_slot[2] && rec_held) ? rec_jis : layout_jis;
  always @(posedge clk) begin
    rom_q     <= kbd_lut[{lut_jis, ps2_key[8], ps2_key[7:0]}];
    rom_valid <= 1'b1;
    ps2_key_q <= ps2_key[10:9];
    slot_q    <= key_slot;
    lut_jis_q <= lut_jis;
  end
  wire [7:0] event_code = rom_valid ? rom_q : 8'hFF;
  always @(posedge clk) begin
    if (!rst_n) begin
      held     <= 4'b0000;
      held_jis <= 4'b0000;
    end else if (ps_event && slot_q[2]) begin
      held[slot_q[1:0]] <= ps2_key_q[0];
      if (ps2_key_q[0]) held_jis[slot_q[1:0]] <= lut_jis_q;
    end
  end
  wire event_mapped = (event_code != 8'hFF);
  wire event_lock = (event_code == 8'h71) || (event_code == 8'h72);
  wire event_pressed = ps2_key_q[0];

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
    ev2_code    <= event_code;
    ev2_lock    <= event_lock;
    ev2_pressed <= event_pressed;
    ev2_valid   <= ps_event && event_mapped;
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

  // Delivery gates only on the previous byte being read (`status & 2`): NP2kai io/serial.c keyboard_callback.
  wire can_deliver = !status_reg[1];
  wire deliver_resp = can_deliver && (resp_count != 2'd0);
  wire deliver_key = can_deliver && (resp_count == 2'd0) && (fifo_cnt != 5'd0) && pace_ready;
  wire st_read    = cs && rd && !a0;
  wire st_errclr  = cs && wr && a0 && !din[6] && din[4];
  wire st_overrun = !kbd_reset_now && event_valid && !enqueue_key;
  wire st_deliver = !kbd_reset_now && (deliver_resp || deliver_key);
  wire fifo_can_enqueue = (fifo_cnt < 5'd16) || deliver_key;
  // OE does not occur while the keyboard handshake is kept: undoc98vol2 io_kb.txt (port 0043h status bit 4); NP2kai keyboard_send drops the newest byte and sets OE.
  wire [8:0] fifo_owed = {4'd0, fifo_cnt} + {1'b0, brk_owed} + {7'd0, tap_brk};
  wire       room_1    = (fifo_owed < 9'd16) || (deliver_key && (fifo_owed == 9'd16));
  wire       room_2    = (fifo_owed < 9'd15) || (deliver_key && (fifo_owed == 9'd15));
  wire event_enqueue = event_valid && (normal_break ? fifo_can_enqueue :
                                       normal_make  ? room_2 : room_1);
  // Pause: Main_MiSTer user_io.cpp send_keycode sends the make sequence at release, sys/hps_io.sv:340 `if(ps2_key_raw == 'hF014F077) ps2_key[9:0] <= 'h377;` normalizes it to one token.
  // NP2kai sdl/kbtrans.c:22 `{RETROK_PAUSE, 0x60}` makes Pause STOP; STOP's kbexflag is 0, repeatable (keystat.tbl:173-174, row 60h `0,   0,0x80`): the one token above carries no release to hold it by.
  wire tap_event = (ev2_code == 8'h60);
  wire tap_brk_set = normal_make && tap_event && event_enqueue;
  wire tap_enqueue = (tap_brk != 2'd0) && fifo_can_enqueue && !event_valid;
  wire repeat_push = (rep_pend != 2'd0) && ((rep_pend == 2'd2) ? room_2 : room_1) &&
                     !event_valid && !tap_enqueue;
  wire [7:0] repeat_push_data = (rep_pend == 2'd2) ? (rep_key | 8'h80) : rep_key;
  wire enqueue_key = event_enqueue || tap_enqueue || repeat_push;
  wire [7:0] enqueue_data = event_enqueue ? event_data :
                            (tap_enqueue ? (8'h60 | 8'h80) : repeat_push_data);

  // The 8251 bit-3 reset clears keybrd.status, ctrls and buffers: NP2kai keyboard_resetsignal().
  wire kbd_reset_now = cs && wr && a0 && !din[3] && cmd_bit3;
  // An unrecognized 0x9D parameter gets no response: NP2kai keystat.c keystat_ctrlsend case 0x9d; qemu hw/input/pc98-kbd.c.
  wire cmd_9d_no_reply = cs && wr && !a0 && tx_enabled && cmd_pending &&
                         (cmd_opcode == 8'h9D) &&
                         (din != 8'h60) && (din[7:4] != 4'h7);
  wire resp_load = cs && wr && !a0 && tx_enabled && !cmd_9d_no_reply;
  // 0x9C 0x70 stops auto repeat: NP2kai keystat.c:283-284.
  wire inhibit_wr = cs && wr && !a0 && tx_enabled && cmd_pending &&
                    (cmd_opcode == 8'h9C) && (din == 8'h70);
  // A command response clears keybrd.ctrls (NP2kai keyboard_ctrl(), io/serial.c); the ITF's 0x00, 0x9F identity probe (BANK4@0x1988/0x1992) needs the stale byte gone.
  wire st_resp_clear = resp_load && rx_is_resp;

  // The bit-3 reset keeps held keys: NP2kai keyboard_resetsignal (io/serial.c) keeps keystat.ref; keystat_resendstat is not modelled.
  wire       ev2_kwe   = rst_n && !kbd_reset_now && ev2_valid &&
                         (!ev2_pressed || event_enqueue);
  wire [7:0] ev2_kdata = {key_epoch, ev2_pressed && event_enqueue && !tap_event};
  wire [6:0] ev2_kaddr = ev2_code[6:0];
  /* verilator lint_off PROCASSINIT */
  reg [6:0] sw_cnt = 7'd0;
  reg [6:0] sw_addr_q = 7'd0;
  reg       sw_rd = 1'b0;
  /* verilator lint_on PROCASSINIT */
  wire       sw_owns  = !ps_event;
  wire [6:0] k_raddr  = sw_owns ? sw_cnt : event_code[6:0];
  wire       sw_clear = sw_rd && (key_q[7:1] != key_epoch) &&
                        !(wq_we && (wq_addr == sw_addr_q)) &&
                        !(ev2_kwe && (ev2_kaddr == sw_addr_q));
  always @(posedge clk) begin
    key_q <= key_state[k_raddr];
    if (ev2_kwe)       key_state[ev2_kaddr] <= ev2_kdata;
    else if (sw_clear) key_state[sw_addr_q] <= {key_epoch, 1'b0};
    wq_addr <= ev2_kaddr;
    wq_down <= ev2_pressed && event_enqueue && !tap_event;
    wq_we   <= ev2_kwe;
    sw_rd <= sw_owns;
    if (sw_owns) begin
      sw_addr_q <= sw_cnt;
      sw_cnt    <= sw_cnt + 7'd1;
    end
  end

  always @(posedge clk) begin
    ps2_key_prev <= ps2_key_q[1];
    rst_n_prev   <= rst_n;
    if (rst_n && !rst_n_prev) key_epoch <= key_epoch + 7'd1;
    if (!rst_n) begin
      status_reg   <= 8'd0;
      rts          <= 1'b1;
      rx_enabled   <= 1'b0;
      tx_enabled   <= 1'b0;
      rx_latch     <= 8'hFF;
      rx_is_resp   <= 1'b0;
      cmd_bit3     <= 1'b0;
      fifo_head    <= 4'd0;
      fifo_tail    <= 4'd0;
      fifo_cnt     <= 5'd0;
      resp_shift   <= 24'd0;
      resp_count   <= 2'd0;
      cmd_pending  <= 1'b0;
      cmd_opcode   <= 8'd0;
      lock_flags   <= 4'd0;
      repeat_inhibit <= 1'b0;
      winkeys_en   <= 1'b0;
      xfer_div     <= '0;
      pace_div     <= '0;
      rep_key      <= 8'hFF;
      rep_pend     <= 2'd0;
      rep_timer    <= 26'd0;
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
        // NP2kai keyboard_o43 stores every write (io/serial.c:55-66); the mode register path is a 0x41 write while TxEN is clear (serial.c:45).
        if (din[6]) begin
          rts        <= 1'b1;
          rx_enabled <= 1'b0;
          tx_enabled <= 1'b0;
        end else begin
          rts        <= din[5];
          rx_enabled <= din[2];
          tx_enabled <= din[0];
        end

        // Bit 3 1-to-0 is a keyboard reset: NP2kai keyboard_o43 calls keyboard_resetsignal() (io/serial.c); the ITF writes 0x3A then 0x32 (BANK4@0x04BEA/0x04BF6, BANK4@0x04BDF/0x06709, BANK7@0x067B5).
        // NP2kai assigns keybrd.cmd = dat after the reset.
        if (kbd_reset_now) begin
          resp_shift <= 24'd0;
          resp_count <= 2'd0;
          rx_is_resp <= 1'b0;
          fifo_head  <= 4'd0;
          fifo_tail  <= 4'd0;
          fifo_cnt   <= 5'd0;
          // keystat_ctrlreset sets `keyctrl.reqparam = 0`: NP2kai keyboard_resetsignal().
          cmd_pending <= 1'b0;
          cmd_opcode  <= 8'd0;
          rep_key   <= 8'hFF;
          rep_pend  <= 2'd0;
          rep_timer <= 26'd0;
        end
        cmd_bit3 <= din[3];
      end

      // 0x99 answers FA FB on the Xe10 (docs/probes/XAUTO2-XE10-KBDK.TXT:46) and in qemu hw/input/pc98-kbd.c.
      if (cs && wr && !a0 && tx_enabled) begin
        if (cmd_pending) begin
          cmd_pending <= 1'b0;
          case (cmd_opcode)
            8'h95: begin
              winkeys_en <= (din >= 8'h03);
              resp_shift <= {16'd0, 8'hFA};
              resp_count <= 2'd1;
            end
            8'h9C: begin
              repeat_inhibit <= (din == 8'h70);
              resp_shift <= {16'd0, 8'hFA};
              resp_count <= 2'd1;
            end
            8'h9D: begin
              if (din == 8'h60) begin  // the Xe10 answers FA 04, high nibble 0 (docs/probes/XAUTO2-XE10-KBDK.TXT:50)
                resp_shift <= {8'd0, {4'd0, lock_flags}, 8'hFA};
                resp_count <= 2'd2;
              end else if (din[7:4] == 4'h7) begin
                lock_flags <= din[3:0] & (LOCK_NUM | LOCK_CAPS | LOCK_KANA);
                resp_shift <= {16'd0, 8'hFA};
                resp_count <= 2'd1;
              end else begin
              end
            end
            default: begin
              resp_shift <= {16'd0, 8'hFC};
              resp_count <= 2'd1;
            end
          endcase
        end else begin
          case (din)
            8'h95, 8'h9C, 8'h9D: begin
              cmd_opcode  <= din;
              cmd_pending <= 1'b1;
              resp_shift  <= {16'd0, 8'hFA};
              resp_count  <= 2'd1;
            end
            8'h96: begin
              // Keyboard ID: NP2kai keystat_ctrlsend answers FA A0 83 (qemu answers 0x85).
              resp_shift <= {8'h83, 8'hA0, 8'hFA};
              resp_count <= 2'd3;
            end
            8'h99: begin
              resp_shift <= {8'd0, 8'hFB, 8'hFA};
              resp_count <= 2'd2;
            end
            8'h9F: begin
              resp_shift <= {8'h80, 8'hA0, 8'hFA};
              resp_count <= 2'd3;
            end
            default: begin
              resp_shift <= {16'd0, 8'hFC};
              resp_count <= 2'd1;
            end
          endcase
        end
      end

      // Typematic: NP2kai keystat.c keyrepeat_proc; two keyboard_send() calls give break then make.
      // The inhibit write and a typematic event in one cycle: no new pair starts; a pair already due is sent whole (keyrepeat_proc sends break and make together).
      if (!kbd_reset_now && rep_key != 8'hFF) begin
        if (rep_pend == 2'd0) begin
          if (!repeat_inhibit && !inhibit_wr) begin
            if (rep_timer != 26'd0) rep_timer <= rep_timer - 26'd1;
            else begin
              rep_pend  <= 2'd2;
              rep_timer <= REPEAT_INTERVAL;
            end
          end
        end else if (repeat_push) begin
          rep_pend <= rep_pend - 2'd1;
        end
      end

        // Lock keys send one byte per physical press: NP2kai keystat.c.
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
              rep_timer <= REPEAT_DELAY;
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
      else if (!kbd_reset_now && normal_break && event_enqueue)
        brk_owed <= brk_owed - 8'd1;

      if (!kbd_reset_now && ev2_valid)                               dbg_events    <= dbg_events + 8'd1;
      if (!kbd_reset_now && (deliver_key || deliver_resp))           dbg_delivered <= dbg_delivered + 8'd1;
      if (cs && rd && !a0)                         dbg_rd_data   <= dbg_rd_data + 8'd1;
      if (cs && wr && a0)                          dbg_wr_ctrl   <= dbg_wr_ctrl + 8'd1;

      // Control responses outrank key traffic: NP2kai.
      if (!kbd_reset_now && st_resp_clear) begin
        rx_latch   <= 8'hFF;
        rx_is_resp <= 1'b0;
      end else if (!kbd_reset_now && deliver_resp) begin
        dbg_last_del <= resp_shift[7:0];
        rx_latch   <= resp_shift[7:0];
        rx_is_resp <= 1'b1;
        if (!resp_load) begin
          resp_shift <= {8'd0, resp_shift[23:8]};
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

      xfer_div <= st_deliver ? XFER_ONE :
                  (xfer_div == XFER_LAST) ? '0 : xfer_div + XFER_ONE;

      // Presentation pace: NP2kai io/serial.c keyboard_callback moves one byte per xferclock tick (realclock / 1920).
      pace_div <= kbd_reset_now ? '0 :
                  deliver_key    ? XFER_LAST :
                  (pace_div != '0) ? pace_div - XFER_ONE : '0;
    end
  end

  // IRQ1 holds with RXRDY (qemu pc98-kbd.c:470) and is re-poked once per transfer tick: NP2kai io/serial.c keyboard_callback pic_setirq(1); a 0x41 read clears it (keyboard_i41).
  assign irq = status_reg[1] && !st_read && (xfer_div != '0);
  assign dout     = a0 ? (status_reg | 8'h85) : rx_latch;
  assign dbg_rts  = rts;
  assign dbg_rx_en = rx_enabled;
  // LEDs: NP2kai reloadled().
  assign led_status = {lock_flags[3], lock_flags[0], lock_flags[2]};

endmodule

`default_nettype wire
