// Persistent .kmp 1280-byte 2-layer keymap download deserializer, factory-default restore
// sequencer, configuration register bank, and OSD toast strobe generator.
//
// Port-group contract:
// 1. Clock / reset:
//    - Single clock `clk`. Intentionally has NO guest `reset` port: all configuration registers,
//      download unpack state (`hi_pend`), and restore state persist across guest resets.
//    - Every state-holding register is initialized via an internal `initial` block and drives
//      `output wire` ports (no output-port initializers).
// 2. Handshake / sequencing:
//    - Accepts 16-bit even-addressed writes on `ioctl_download`/`ioctl_index`/`ioctl_wr`/
//      `ioctl_addr`/`ioctl_dout` when `ioctl_index == IOCTL_INDEX`:
//      - 2-byte LUT/source slots (`0x000..0x3FE`, `0x400..0x44E`, `0x450..0x49E`): low byte writes
//        on the `ioctl_wr` cycle; high byte is buffered in `hi_pend` and emitted on the next cycle
//        while `ioctl_wait` is asserted.
//      - 16-bit config words (`0x4A0`, `0x4A2`, `0x4A4`): commit directly on the `ioctl_wr` cycle
//        with no `hi_pend` buffering and `ioctl_wait == 0` (`0x4A0` latches `chord_mod`, committed
//        on `0x4A2`'s `kbd_chord_cfg_we`). Other offsets (odd or unmapped) are ignored with
//        `ioctl_wait == 0`.
//    - Rising edge on `kmp_reset_req` latches `restore_pend` (R7), including during an active
//      `.kmp` download (deferred until download ends); a new download starting after an earlier
//      pending reset (`kmp_dl_start`) cancels that stale pending restore. Once `!kmp_sel &&
//      !hi_pend && !src_restoring && scanner_drained`, `do_restore` fires for 1 cycle (coalescing
//      with any coincident `kmp_reset_rise` without duplicating restores or toasts): restores
//      default config registers, pulses `kbd_lut_restore` on the next cycle (gated by `!kmp_sel`
//      so a newly starting download never collides with restore), pulses `kmp_toast_stb` with
//      `kmp_toast_reset = 1`, and walks `src_waddr` across `0x00..0x4F` then `0x80..0xCF` with
//      `src_we = 1` and `src_wdefault = 1`.
//    - `kmp_busy` is high while downloading, waiting to restore, or restoring (`kmp_sel ||
//      restore_pend || src_restoring`). `virt_clear` pulses for 1 cycle on download start or
//      `do_restore` to release virtual keyboard-to-controller latches.
//    - `kbd_lut_clear` pulses for 1 cycle on download start; `kbd_chord_cfg_we`,
//      `kbd_layer_set_we`, and `kmp_toast_stb` are 1-cycle strobes.
// 3. Preconditions:
//    - Host must respect `ioctl_wait`: asserting `ioctl_wr` to a 2-byte LUT/source slot while
//      `hi_pend` is set triggers a simulation `$fatal` (R8).
//    - `kbd_lut_we` and `kbd_lut_restore` are mutually exclusive on every cycle (checked by
//      simulation `$fatal`).
// 4. Packing / valid ranges:
//    - 1280-byte `.kmp` byte offsets (`ioctl_addr[10:0]`, `ioctl_addr[26:11] == 0`, even only):
//      `0x000..0x3FF` keyboard LUT (Layer 0/1 512x8), `0x400..0x44E` Layer 0 source table,
//      `0x450..0x49E` Layer 1 source table, `0x4A0` chord modifier `[9:0]`, `0x4A2` chord key
//      `[8:0]`, `0x4A4` flags (`[1:0]` joy1_stick, `[3:2]` joy2_stick, `[5:4]` mouse_speed,
//      `[6]` mouse_move_remap, `[7]` layer_set_val, `[8]` shift_toast_mode).
//    - `src_waddr[7:0]` is `{layer, idx[6:0]}`. When `src_we && src_wdefault`, the consumer
//      writes the factory default for `src_waddr[6:0]` instead of `src_wdata`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_kmp_loader #(
    parameter [15:0] IOCTL_INDEX = 16'd1
) (
    input  wire        clk,

    input  wire        kmp_reset_req,
    input  wire        scanner_drained,

    input  wire        ioctl_download,
    input  wire [15:0] ioctl_index,
    input  wire        ioctl_wr,
    input  wire [26:0] ioctl_addr,
    input  wire [15:0] ioctl_dout,
    output wire        ioctl_wait,

    output wire        kmp_busy,
    output wire        virt_clear,

    // Mutually exclusive LUT restore vs clear/write contract with keyboard LUT consumer.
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

    output wire        src_we,
    output wire        src_wdefault,
    output wire  [7:0] src_waddr,
    output wire  [7:0] src_wdata,

    output wire  [1:0] joy1_stick,
    output wire  [1:0] joy2_stick,
    output wire  [1:0] mouse_speed,
    output wire        mouse_move_remap,
    output wire        shift_toast_mode,
    output wire        kmp_toast_stb,
    output wire        kmp_toast_reset
);

  // All state is intentionally persistent across guest resets.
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
    chord_key_r        = 9'h04A;   // '/'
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

  wire        kmp_sel        = ioctl_download && (ioctl_index == IOCTL_INDEX);
  wire        kmp_dl_start   = kmp_sel && !kmp_sel_q;
  wire        kmp_dl_done    = !kmp_sel && kmp_sel_q;
  wire        kmp_wr         = kmp_sel && ioctl_wr && !ioctl_addr[0] && (ioctl_addr[26:11] == 16'd0);
  wire [10:0] kmp_off        = ioctl_addr[10:0];
  wire        kmp_wr_lut     = kmp_wr && !kmp_off[10];
  wire        kmp_wr_src0    = kmp_wr && (kmp_off >= 11'h400) && (kmp_off <= 11'h44E);
  wire        kmp_wr_src1    = kmp_wr && (kmp_off >= 11'h450) && (kmp_off <= 11'h49E);
  wire        kmp_wr_cmod    = kmp_wr && (kmp_off == 11'h4A0);
  wire        kmp_wr_ckey    = kmp_wr && (kmp_off == 11'h4A2);
  wire        kmp_wr_flags   = kmp_wr && (kmp_off == 11'h4A4);
  wire  [6:0] src0_waddr     = kmp_off[6:0];
  wire  [6:0] src1_waddr     = 7'(kmp_off - 11'h450);

  wire        kmp_reset_rise = kmp_reset_req && !kmp_reset_q;
  wire        do_restore     = restore_pend && !kmp_sel && !hi_pend && !src_restoring && scanner_drained;

  assign ioctl_wait        = kmp_sel && hi_pend;
  assign kmp_busy          = kmp_sel || restore_pend || src_restoring;
  assign virt_clear        = kmp_dl_start || do_restore;

  assign kbd_lut_clear     = kmp_dl_start;
  assign kbd_lut_we        = (hi_pend && (hi_dest == 2'd0)) || kmp_wr_lut;
  assign kbd_lut_waddr     = (hi_pend && (hi_dest == 2'd0)) ? hi_addr : (kmp_wr_lut ? kmp_off[9:0] : 10'd0);
  assign kbd_lut_wdata     = (hi_pend && (hi_dest == 2'd0)) ? hi_data : (kmp_wr_lut ? ioctl_dout[7:0] : 8'd0);
  assign kbd_lut_restore   = lut_restore_r && !kmp_sel;
  assign kbd_chord_cfg_we  = chord_cfg_we_r;
  assign kbd_chord_mod     = chord_mod_r;
  assign kbd_chord_key     = chord_key_r;
  assign kbd_layer_set_we  = layer_set_we_r;
  assign kbd_layer_set_val = layer_set_val_r;

  // R4: gate src_restoring with !kmp_sel so a new download's first ioctl_wr on 0x400..0x49E is never dropped.
  wire   src_rest_live     = src_restoring && !kmp_sel;
  assign src_we            = src_rest_live || (hi_pend && (hi_dest != 2'd0)) || kmp_wr_src0 || kmp_wr_src1;
  assign src_wdefault      = src_rest_live;
  assign src_waddr         = src_rest_live ? src_rest_addr :
                             (hi_pend && (hi_dest != 2'd0)) ? {(hi_dest == 2'd2), hi_addr[6:0]} :
                             kmp_wr_src1 ? {1'b1, src1_waddr} : {1'b0, src0_waddr};
  assign src_wdata         = (hi_pend && (hi_dest != 2'd0)) ? hi_data :
                             ((kmp_wr_src0 || kmp_wr_src1) ? ioctl_dout[7:0] : 8'd0);

  assign joy1_stick        = joy1_stick_r;
  assign joy2_stick        = joy2_stick_r;
  assign mouse_speed       = mouse_speed_r;
  assign mouse_move_remap  = mouse_move_remap_r;
  assign shift_toast_mode  = shift_toast_mode_r;
  assign kmp_toast_stb     = kmp_toast_stb_r;
  assign kmp_toast_reset   = kmp_toast_reset_r;

  always @(posedge clk) begin
    kmp_sel_q       <= kmp_sel;
    kmp_reset_q     <= kmp_reset_req;
    lut_restore_r   <= do_restore;
    chord_cfg_we_r  <= 1'b0;
    layer_set_we_r  <= 1'b0;
    kmp_toast_stb_r <= 1'b0;

    // R3/R4/R7: defer kmp_reset_rise across active download (kmp_sel); kmp_dl_start cancels
    // a prior pending restore; coincident {kmp_reset_rise, do_restore} coalesces cleanly.
    case ({kmp_reset_rise, do_restore})
      2'b10:   restore_pend <= 1'b1;
      2'b01,
      2'b11:   restore_pend <= 1'b0;
      default: if (kmp_dl_start) restore_pend <= 1'b0;
    endcase

    if (kmp_sel) begin
      src_restoring <= 1'b0;
    end else if (do_restore) begin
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

  // synthesis translate_off
  always @(posedge clk) begin
    if ((kmp_wr_lut || kmp_wr_src0 || kmp_wr_src1) && hi_pend)
      $fatal(1, "pc9821_kmp_loader: back-to-back ioctl_wr while high-byte write is pending");
    if (kbd_lut_we && kbd_lut_restore)
      $fatal(1, "pc9821_kmp_loader: kbd_lut_we and kbd_lut_restore asserted simultaneously");
  end
  // synthesis translate_on

endmodule

`default_nettype wire
