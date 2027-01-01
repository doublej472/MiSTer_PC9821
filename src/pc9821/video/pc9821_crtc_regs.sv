// Master GDC command/parameter FSM, MODE1/MODE2, CRTC row registers, page/palette ports, and per-frame config snapshot.
//
// Port-group contract:
// 1. Clock & reset (`clk_sys`, `rst_n_sys`, `pixel_ce`):
//    - Single clock `clk_sys`; active-low synchronous `rst_n_sys` resets all GDC, CRTC, mode,
//      page, and snapshot registers. Exceptions that retain state across warm `!rst_n_sys`:
//      16-colour analogue read-back RAM `pal[0:15]` (power-on table), `pal_q` (power-up `0`), and
//      status bit 0 toggle `stat_dr` (power-up `0`, toggles on `io_rd && io_addr == 8'h60`).
//    - Config handshake split: `cfg_data_d`, `cfg_dirty`, `cfg_epoch`, and `cfg_ack_sync`/
//      `cfg_ack_seen` run every `clk_sys`; `cfg_dirty_sync` (`o_cfg_pending`), `cfg_ack`,
//      `cfg_epoch_snap`, `v_row0_stale_r`, and per-frame `v_*` snapshots are `pixel_ce`-gated.
// 2. Handshakes (`io_*`, `stat_*`, `frame_end`, `wk_snap`, `wk_slot_end`):
//    - `io_rd` and `io_wr` are mutually exclusive (`!(io_rd && io_wr)`, enforced by sim-only `$fatal`).
//    - `io_rd` on `0x60` (status) and `0x62` (parameter read-back pop) must be single-cycle
//      strobes on `clk_sys` (enforced by sim-only `$fatal`).
//    - In 256-colour mode (`mode2_256col`), a palette data write (`0xAA`/`0xAC`/`0xAE`) must not
//      land on the `clk_sys` immediately following any palette-port write (`0xA8`/`0xAA`/`0xAC`/
//      `0xAE`), enforced by sim-only `$fatal`.
//    - Unmapped reads (including `0x7C`) return open-bus `0xFF`.
//    - `stat_blank`/`stat_vsync` are live active-high levels reflected on `0x60[6:5]`. `frame_end`,
//      `wk_snap`, and `wk_slot_end` are active-high levels sampled on `pixel_ce` (`wk_snap` and
//      `wk_slot_end` are mutually exclusive on `pixel_ce`, sim-only `$fatal`, with R3 set-wins on
//      `v_row0_stale_r`). `o_cfg_pending` is a `pixel_ce`-registered level; `o_cfg_snap` is a
//      combinational level (`frame_end && o_cfg_pending`).
// 3. Latency & mode asymmetry:
//    - `io_dout` is unconditionally combinational on `io_addr` (not gated by `io_rd`):
//        * 0-`clk_sys` combinational from live registers/inputs: `0x60` status (`stat_dr` bit 0
//          toggles on every `0x60` read only, `docs/probes/XAUTO2-XE10-RAST2.TXT`), `0x64` (`8'h1F`,
//          `docs/probes/RDBACK.TXT`), `0x68` Xe10 readback
//          `{mode1[5], mode1[6], 1'b0, 1'b1, mode1[3], mode1[2], 1'b0, mode1[0]}`
//          (KAC at bit 7, bit 5 forced `0`, bit 4 forced `1`, bit 1 forced `0`, display-enable
//          `mode1[7]` / 200-line `mode1[4]` / color-mono `mode1[1]` unreadable on `0x68` and
//          queried via `0x09A0`; `docs/probes/KIT14-XE10-FF1C.TXT`,
//          `docs/probes/XE10CFG-XE10-CFGWR.TXT`, `docs/probes/LNX-XE10-P68EXT2.TXT`,
//          `docs/probes/BIOSCONF-XE10.TXT`), `0x6A` (`8'h00`
//          normally, `docs/probes/KIT1-XE10-PEGCRD.TXT`; `8'hFF` while `0x6A=0x45` is latched under
//          `mode2_wren=1`, `docs/probes/LNX-XE10-P6AEXT.TXT`), `0x6E`/`0x7C` open-bus `8'hFF`
//          (`docs/probes/RDBACK.TXT`), `0x70..0x7A` (`crtc_*`), `0xA4`/`0xA6` (pages), `0xA8`
//          (separate 256-colour `pal_sel[7:0]` vs 16-colour `pal16_sel[3:0]` latches,
//          `docs/probes/XAUTO2-XE10-GDCM.TXT`; digital `dig_a8 & 8'h77`, `docs/probes/RDBACK.TXT`),
//          and digital-mode `0xAA`/`0xAC`/`0xAE` (`dig_* & 8'h77`, applied immediately without frame
//          delay, `docs/probes/XE10T-XE10-RASTER.TXT`).
//        * 1-`clk_sys` registered read-back: `0x62` parameter pop (`gdc_snd_q`, loaded on
//          `io_rd && !io_wr && (io_addr == 8'h62)`; `LPEN` `0xC0` reads `0xFF`, `CSRR` `0xE0` returns
//          `0xFF` in bytes 3..4, `docs/probes/XUNI-XE10-GDCM.TXT`, `docs/probes/XAUTO2-XE10-RAST2.TXT`),
//          16-colour analogue `0xAA`/`0xAC`/`0xAE` (`{4'b0, pal_rd_q}`, low nibble masked, 1 `clk_sys`
//          behind `pal16_sel` or a `pal` write; `docs/probes/PEGCRD-XE10.TXT`), and 256-colour
//          `0xAA`/`0xAC`/`0xAE` (full-byte pass-through of external 1-`clk_sys` `pal256_rd_q`;
//          `docs/probes/PEGCRD-XE10.TXT`).
//    - Master GDC command/mode write quirks:
//        * `SYNC` (`0x0E`/`0x0F`) byte 1 loads text `pitch` with odd bit dropped
//          (`docs/probes/KIT2-XE10-TXTMODE.TXT`); `RESET 0x09` preserves cursor `EAD`
//          (`docs/probes/KIT14-XE10-GRST.TXT`).
//        * Port `0x68`: `0x00..0x0F` update `mode1` (and `cg_font8` on `0x06`/`0x07`); extended
//          `0x16`/`0x17` update CG-only `o_font8` without altering `mode1` readback or text scanout
//          `v_font8`; all other `>= 0x10` writes are ignored (`docs/probes/LNX-XE10-P68EXT.TXT`,
//          `docs/probes/LNX-XE10-P68EXT2.TXT`).
//        * Port `0x6A` (MODE FF2): `0x00/01` (`mode2_16color`), `0x06/07` (`mode2_wren`), `0x40/41`
//          (`mode2_textshift`, `0x09A0[0x05]`), `0x82/83` (`gdc_clock[0]`), and `0x84/85`
//          (`gdc_clock[1]`) are ungated by `mode2_wren`. `0x04/05` (`mode2_egc`), `0x20/21`
//          (`mode2_256col`), `0x44/45` (`mode2_q9a0_dis_45`, disables `0x09A0` and makes `0x6A` read
//          `0xFF`), `0x68/69` (`mode2_256e`), `0x86/87` (`mode2_q9a0_dis_87`, disables `0x09A0` while
//          `0x6A` stays `0x00`), and extended latches `0x80/81` (`mode2_q20` -> `0x09A0[0x20]`, does
//          NOT alias `mode2_textshift`), `0x8E/8F` (`mode2_q21` -> `[0x21]`), `0x8A/8B` (`mode2_q22`
//          -> `[0x22]`), and `0x88/89` (`mode2_q23` -> `[0x23]`) are gated by `mode2_wren`
//          (`docs/probes/LNX-XE10-P6AEXT.TXT`, `docs/probes/LNX-XE10-P6AQ20.TXT`).
//    - Live vs frame-snapshot outputs: `gfx_dig`, `disp_on`, `o_font8` (CG-only 8x8 latch
//      updated immediately by port `0x68` writes `0x06`/`0x07` and extended `0x16`/`0x17`),
//      `o_display_page`, `gfx_access_page`, `gfx_egc_gate`, `gfx_egc_gate_nx` (combinational
//      next-cycle), `gfx_pegc_256`, `gfx_pegc_256e`, `sync_live_bus`, `mode1_bit6`, `crtc_*`,
//      `csr_form0_lr`, `pram_*`, `gdc_ff2_state`, `gdc_ff2_ext`, `pal_wr_*`, and `pal256_wr_*`
//      reflect `io_wr` immediately on `clk_sys`. Per-frame `v_*` outputs commit on `pixel_ce &&
//      o_cfg_snap` (`frame_end && o_cfg_pending`, with `v_font8` following `mode1[3]` only and
//      unaffected by `0x16`/`0x17`), with `v_sad`/`v_pitch`/`v_col40` also snapshotted early on
//      `pixel_ce && wk_snap && o_cfg_pending` (flagging `v_row0_stale` until `wk_slot_end`), and
//      `v_mode1_200` updating unconditionally on `pixel_ce && frame_end`.
//    - Config handshake latency: `o_cfg_pending` asserts `1 clk_sys` (`cfg_data_d`) + `2 pixel_ce`
//      edges after `io_wr`; `o_cfg_snap` pulses on `frame_end && o_cfg_pending`; dirty clears on
//      `clk_sys` 2 `clk_sys` cycles after the `pixel_ce` `cfg_ack` toggle once `cfg_epoch` matches.
// 4. Packing & valid ranges:
//    - Digital palette `gfx_dig[31:0]` = `{dig_a8[7:0], dig_aa[7:0], dig_ac[7:0], dig_ae[7:0]}`.
//    - 16-colour analogue writes forward on `pal_wr_*` and mirror into M10K `pal[0:15]`; 256-colour
//      writes forward on `pal256_wr_*` and read back via `pal256_rd_q[23:0]` = `{B[7:0], R[7:0],
//      G[7:0]}`. Both `pal_wr_chan[1:0]` and `pal256_wr_chan[1:0]` encode `2'd0 = G`, `2'd1 = R`,
//      `2'd2 = B`.
//    - `gdc_ff2_state[10:0]` = `{mode2_256e, mode2_256col, gdc_clock[1:0], mode2_textshift,
//      mode2_wren, mode2_egc, mode2_16color, mode1[7], mode1[4], mode1[1]}` (for 0x9A0 query).
//    - `gdc_ff2_ext[4:0]` = `{q9a0_dis, mode2_q23, mode2_q22, mode2_q21, mode2_q20}` where
//      `q9a0_dis = mode2_q9a0_dis_45 | mode2_q9a0_dis_87` (for 0x9A0 extended query & disable).
//    - `sync_live_bus[63:0]` = `{sync_live[7]..sync_live[0]}`; `pram_scr_bus[15:0]` =
//      `{pram_scr[1], pram_scr[0]}`; `v_sad[15:0]` = `{v_sad_hi, v_sad_lo}`; `v_csread[15:0]` =
//      `{v_csread_r[1], v_csread_r[0]}`; `csr_form0_lr[4:0]` = `csr_form[0][4:0]`; `crtc_*[4:0]`
//      store the low 5 bits (`io_din & 8'h1F`). `gfx_egc_gate_nx` exposes the next-cycle EGC gate.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_crtc_regs (
    input  wire        clk_sys,
    input  wire        rst_n_sys,
    input  wire        pixel_ce,

    input  wire        io_wr,
    // Each read of 0x62 takes one byte (NP2kai gdc_i62, io/gdc.c:684).
    input  wire        io_rd,
    input  wire [7:0]  io_addr,
    input  wire [7:0]  io_din,
    output wire [7:0]  io_dout,
    // The 0x9A0 query bits (NP2kai gdc_i9a0, io/gdc.c:969-1030; docs/probes/LNX-XE10-P6AEXT.TXT, P6AQ20.TXT).
    output wire [10:0] gdc_ff2_state,
    output wire [4:0]  gdc_ff2_ext,

    input  wire        stat_blank,
    input  wire        stat_vsync,
    input  wire        frame_end,
    input  wire        wk_snap,
    input  wire        wk_slot_end,
    input  wire [23:0] pal256_rd_q,

    output wire [63:0] sync_live_bus,
    output wire        mode1_bit6,
    output wire        disp_on,
    output wire        o_font8,
    output wire        o_display_page,
    output wire        gfx_access_page,
    output wire        gfx_egc_gate,
    output wire        gfx_egc_gate_nx,

    output wire [4:0]  crtc_pl,
    output wire [4:0]  crtc_bl,
    output wire [4:0]  crtc_cl,
    output wire [4:0]  crtc_ssl,
    output wire [4:0]  crtc_sur,
    output wire [4:0]  crtc_sdr,
    output wire [4:0]  csr_form0_lr,
    output wire [15:0] pram_scr_bus,
    output wire [9:0]  pram_len0,
    output wire [9:0]  pram_len1,
    output wire [9:0]  pram_len2,
    output wire [9:0]  pram_len3,
    output wire [11:0] pram_sad1,
    output wire [11:0] pram_sad2,
    output wire [11:0] pram_sad3,

    output wire        v_disp,
    output wire        v_col40,
    output wire        v_mode1_sg,
    output wire        v_font8,
    output wire        v_mode16,
    output wire        v_mode1_200,
    output wire [7:0]  v_pitch,
    output wire [15:0] v_sad,
    output wire        v_row0_stale,
    output wire [7:0]  v_csrform0,
    output wire [7:0]  v_csrform1,
    output wire [7:0]  v_csrform2,
    output wire [15:0] v_csread,
    output wire        o_cfg_snap,
    output wire        o_cfg_pending,

    output wire [31:0] gfx_dig,
    output wire        pal_wr_en,
    output wire [3:0]  pal_wr_idx,
    output wire [1:0]  pal_wr_chan,
    output wire [3:0]  pal_wr_data,
    // In 256-colour mode 0xAA/0xAC/0xAE write the 256-entry palette (NP2kai io/gdc.c:852-904).
    output wire        pal256_wr_en,
    output wire [7:0]  pal256_wr_idx,
    output wire [1:0]  pal256_wr_chan,
    output wire [7:0]  pal256_wr_data,
    // 0x6A dat 0x21 selects the PEGC (NP2kai gdc_analogext; MAME pc9821_video_ff_w, mode2_256e pc9821.cpp:98).
    output wire        gfx_pegc_256,
    output wire        gfx_pegc_256e
);

  reg [7:0] sync_live[0:7];
  reg [7:0] mode1;
  reg       cg_font8;
  reg [7:0] crtc_pl_r, crtc_bl_r, crtc_cl_r, crtc_ssl_r, crtc_sur_r, crtc_sdr_r;
  reg [7:0] pitch;
  // Display partitions (NP2kai io/gdc_cmd.h:35-36, vram/maketext.c:416-418). The PRAM has no read port.
  reg [7:0]  pram_scr[0:1];
  reg [9:0]  pram_len0_r;
  reg [11:0] pram_sad1_r, pram_sad2_r, pram_sad3_r;
  reg [9:0]  pram_len1_r, pram_len2_r, pram_len3_r;
  reg [3:0]  pram_ptr;
  reg        pram_act;
  reg [7:0]  csr_ead[0:1];
  // CSRR's third byte is masked to 2 bits, then FF FF (NP2kai io/gdc.c:327-337).
  reg [7:0]  csr_ead2;
  reg [7:0]  csr_form[0:2];
  reg        cmd_active;
  reg [2:0]  cur_k;
  reg [2:0]  param_cnt;
  reg        sync_pending;
  reg [2:0]  sync_cnt;
  reg        gdc_start;

  // 0x6A latches exposed on 0x09A0 (docs/probes/LNX-XE10-P6AEXT.TXT, LNX-XE10-P6AQ20.TXT).
  reg       mode2_256e;
  reg [1:0] gdc_clock;
  reg       mode2_q20;
  reg       mode2_q21;
  reg       mode2_q22;
  reg       mode2_q23;
  reg       mode2_q9a0_dis_45;
  reg       mode2_q9a0_dis_87;

  // Read-back queue: CSRR, or LPEN, whose bytes are zero (NP2kai io/gdc.c:1160).
  reg [2:0]  gdc_snd_cnt;
  reg [2:0]  gdc_snd_ptr;
  wire [7:0] gdc_snd_head;
  // LPEN reads FF, no pen fitted (docs/probes/XUNI-XE10-GDCM.TXT:26-40).
  assign gdc_snd_head = (cur_k != 3'd4)        ? 8'hFF :
                        (gdc_snd_ptr == 3'd0) ? csr_ead[0] :
                        (gdc_snd_ptr == 3'd1) ? csr_ead[1] :
                        (gdc_snd_ptr == 3'd2) ? (csr_ead2 & 8'h03) :
                        // docs/probes/XUNI-XE10-GDCM.TXT `X GDCM CSRR d=24 03 00 FF FF`; XAUTO2-XE10-RAST2.TXT
                        // `CSRR_RAW`.
                        8'hFF;
  reg [7:0] gdc_snd_q;

  reg [7:0] dig_a8, dig_aa, dig_ac, dig_ae;

  // Page selection: ReC98 page_show/page_access.
  reg display_page;
  reg access_page;

  reg       mode2_16color;
  reg       mode2_egc;
  reg       mode2_wren;
  reg       mode2_256col;
  reg       mode2_textshift;
  // 0xA8 has a 256-colour index and a 16-colour one (docs/probes/XAUTO2-XE10-GDCM.TXT:53-55).
  reg [7:0] pal_sel;
  reg [3:0] pal16_sel;
  // The 16-colour read-back keeps the low nibble (docs/probes/PEGCRD-XE10.TXT:3-8); NP2kai returns the whole byte.
  (* ramstyle = "M10K" *) reg [2:0][7:0] pal[0:15];
  /* verilator lint_off UNUSEDSIGNAL */  // the high nibbles are written 0 and never read
  reg [23:0] pal_q;
  /* verilator lint_on UNUSEDSIGNAL */
  wire [11:0] pal_rd_q = {pal_q[19:16], pal_q[11:8], pal_q[3:0]};

  // NP2kai gdc_cmd.tbl `outdatas`.
  function [3:0] cmd_params(input [7:0] c);
    case (c)
      8'h06:        cmd_params = 4'd1;
      8'h47:        cmd_params = 4'd1;
      8'h49:        cmd_params = 4'd3;
      8'h4B:        cmd_params = 4'd3;
      8'h0E, 8'h0F: cmd_params = 4'd8;
      default:      cmd_params = 4'd0;
    endcase
  endfunction

  localparam [4:0] PC_NONE = 5'd31;
  // Port 0x7C belongs to pc9821_grcg; reads fall through to open-bus 0xFF (docs/probes/RDBACK.TXT:152).
  function automatic [4:0] port_code(input [7:0] a);
    case (a)
      8'h60:   port_code = 5'd0;
      8'h62:   port_code = 5'd1;
      8'h64:   port_code = 5'd2;
      8'h68:   port_code = 5'd3;
      8'h6A:   port_code = 5'd4;
      8'h6E:   port_code = 5'd5;
      8'h70:   port_code = 5'd6;
      8'h72:   port_code = 5'd7;
      8'h74:   port_code = 5'd8;
      8'h76:   port_code = 5'd9;
      8'h78:   port_code = 5'd10;
      8'h7A:   port_code = 5'd11;
      8'hA4:   port_code = 5'd17;
      8'hA6:   port_code = 5'd19;
      8'hA8:   port_code = 5'd20;
      8'hAA:   port_code = 5'd22;
      8'hAC:   port_code = 5'd23;
      8'hAE:   port_code = 5'd24;
      default: port_code = PC_NONE;
    endcase
  endfunction
  wire [4:0] pc = port_code(io_addr);

  wire mode2_egc_wr = io_wr && (pc == 5'd4) && (((io_din >> 1) & 8'h7F) == 8'h02);
  wire mode2_egc_nx = (!rst_n_sys) ? 1'b0 : ((mode2_egc_wr && mode2_wren) ? io_din[0] : mode2_egc);
  assign gfx_egc_gate_nx = mode2_egc_nx;

  wire rst_cmd_w = (io_din == 8'h00) || (io_din == 8'h01) || (io_din == 8'h09);

  integer i;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      mode1       <= 8'h98;
      cg_font8    <= 1'b0;
      gdc_start   <= 1'b0;
      crtc_pl_r   <= 8'h00;
      crtc_bl_r   <= 8'h0F;
      crtc_cl_r   <= 8'h10;
      crtc_ssl_r  <= 8'h00;
      crtc_sur_r  <= 8'h00;
      crtc_sdr_r  <= 8'h00;
      pitch       <= 8'd80;
      cmd_active  <= 1'b0;
      cur_k       <= 3'd0;
      sync_pending <= 1'b0;
      sync_cnt    <= 3'd0;
      param_cnt   <= 3'd0;
      dig_a8 <= 8'h37;
      dig_aa <= 8'h15;
      dig_ac <= 8'h26;
      dig_ae <= 8'h04;
      mode2_16color   <= 1'b0;
      mode2_egc       <= 1'b0;
      mode2_wren      <= 1'b0;
      mode2_256col    <= 1'b0;
      mode2_textshift <= 1'b0;
      mode2_256e      <= 1'b0;
      mode2_q20       <= 1'b0;
      mode2_q21       <= 1'b0;
      mode2_q22       <= 1'b0;
      mode2_q23       <= 1'b0;
      mode2_q9a0_dis_45 <= 1'b0;
      mode2_q9a0_dis_87 <= 1'b0;
      gdc_clock       <= 2'b00;   // NP2kai gdc_biosreset (io/gdc.c:1105)
      pal_sel         <= 8'd0;
      pal16_sel       <= 4'd0;
      display_page    <= 1'b0;
      access_page     <= 1'b0;
      csr_ead[0]      <= 8'h00;
      csr_ead[1]      <= 8'h00;
      csr_ead2        <= 8'h00;
      csr_form[0]     <= 8'h0F;
      csr_form[1]     <= 8'hC0;   // NP2kai's power-on value (io/gdc.c:1084)
      csr_form[2]     <= 8'h7B;
      gdc_snd_cnt     <= 3'd0;
      gdc_snd_ptr     <= 3'd0;
      gdc_snd_q       <= 8'hFF;
      // NP2kai defsyncm24 (io/gdc.c:47, :1080-1086); the Xe10 firmware never issues SYNC.
      sync_live[0] <= 8'h10; sync_live[1] <= 8'h4e;
      sync_live[2] <= 8'h07; sync_live[3] <= 8'h25;
      sync_live[4] <= 8'h07; sync_live[5] <= 8'h07;
      sync_live[6] <= 8'h90; sync_live[7] <= 8'h65;
      for (i = 0; i < 2; i = i + 1) pram_scr[i] <= 8'h00;
      pram_len0_r <= 10'd0;
      pram_sad1_r <= 12'd0; pram_sad2_r <= 12'd0; pram_sad3_r <= 12'd0;
      pram_len1_r <= 10'd0; pram_len2_r <= 10'd0; pram_len3_r <= 10'd0;
      pram_ptr    <= 4'd0;
      pram_act    <= 1'b0;
    end else begin
      if (io_rd && !io_wr && (pc == 5'd1)) begin
        if (gdc_snd_cnt != 3'd0) begin
          gdc_snd_q   <= gdc_snd_head;
          gdc_snd_ptr <= gdc_snd_ptr + 3'd1;
          gdc_snd_cnt <= gdc_snd_cnt - 3'd1;
        end else gdc_snd_q <= 8'hFF;
      end else if (io_wr) begin
        case (pc)
          5'd0: begin
            if (sync_pending) begin
              sync_live[sync_cnt] <= io_din;
              // The SYNC C/R byte also loads the text pitch, until a PITCH command
              // (docs/probes/KIT2-XE10-TXTMODE.TXT; MAME pitch = AW). NP2kai leaves it. The odd bit is dropped
              // (NP2kai maketext.c:194).
              if (sync_cnt == 3'd1) pitch <= {io_din[7:1], 1'b0};
              if (sync_cnt == 3'd7) begin
                sync_pending <= 1'b0;
                sync_cnt <= 3'd0;
              end else sync_cnt <= sync_cnt + 3'd1;
            end else if (pram_act) begin
              case (pram_ptr)
                4'd0:    pram_scr[0]        <= io_din;
                4'd1:    pram_scr[1]        <= io_din;
                4'd2:    pram_len0_r[3:0]   <= io_din[7:4];
                4'd3:    pram_len0_r[9:4]   <= io_din[5:0];
                4'd4:    pram_sad1_r[7:0]   <= io_din;
                4'd5:    pram_sad1_r[11:8]  <= io_din[3:0];
                4'd6:    pram_len1_r[3:0]   <= io_din[7:4];
                4'd7:    pram_len1_r[9:4]   <= io_din[5:0];
                4'd8:    pram_sad2_r[7:0]   <= io_din;
                4'd9:    pram_sad2_r[11:8]  <= io_din[3:0];
                4'd10:   pram_len2_r[3:0]   <= io_din[7:4];
                4'd11:   pram_len2_r[9:4]   <= io_din[5:0];
                4'd12:   pram_sad3_r[7:0]   <= io_din;
                4'd13:   pram_sad3_r[11:8]  <= io_din[3:0];
                4'd14:   pram_len3_r[3:0]   <= io_din[7:4];
                default: pram_len3_r[9:4]   <= io_din[5:0];
              endcase
              pram_ptr <= pram_ptr + 4'd1;
              if (pram_ptr == 4'd15) pram_act <= 1'b0;
            end else if (cmd_active) begin
              // Each byte takes effect as it arrives (NP2kai gdc_work, QEMU gdc_cmd_csrw): the BIOS sends two CSRW
              // bytes and one CSRFORM byte (BANK6@0x49cf, BANK7@0x6a45).
              if ((cur_k == 3'd1) && (param_cnt[1:0] < 2'd2)) begin
                csr_ead[param_cnt[0]] <= io_din;
              end
              if ((cur_k == 3'd1) && (param_cnt[1:0] == 2'd2)) begin
                csr_ead2 <= io_din;
              end
              if (cur_k == 3'd2) begin
                case (param_cnt[1:0])
                  2'd0:    csr_form[0] <= io_din;
                  2'd1:    csr_form[1] <= io_din;
                  default: csr_form[2] <= io_din;
                endcase
              end
              if (param_cnt + 3'd1 == ((cur_k == 3'd1 || cur_k == 3'd2) ? 3'd3 : 3'd1)) begin
                cmd_active <= 1'b0;
                param_cnt  <= 3'd0;
                if (cur_k == 3'd0) pitch <= {io_din[7:1], 1'b0};  // odd bit dropped (NP2kai maketext.c:194)
              end else param_cnt <= param_cnt + 3'd1;
            end
          end
          5'd1: begin
            cur_k <= (io_din == 8'h47) ? 3'd0 : (io_din == 8'h49) ? 3'd1 : (io_din == 8'h4B) ? 3'd2 :
                     (io_din == 8'h06) ? 3'd3 : (io_din == 8'hE0) ? 3'd4 : 3'd5;
            // Every command reloads the queue (NP2kai io/gdc.c:327-337).
            gdc_snd_ptr <= 3'd0;
            case (io_din)
              8'hE0:   gdc_snd_cnt <= 3'd5;
              8'hC0:   gdc_snd_cnt <= 3'd3;
              default: gdc_snd_cnt <= 3'd0;
            endcase
            sync_pending <= (io_din == 8'h0E) || (io_din == 8'h0F) || rst_cmd_w;
            sync_cnt     <= 3'd0;
            pram_act     <= (io_din[7:4] == 4'h7);
            pram_ptr     <= io_din[3:0];
            if (io_din == 8'h0E || io_din == 8'h0F) begin
              cmd_active <= 1'b0;
              gdc_start  <= io_din[0];
            end else if (io_din == 8'h0D || io_din == 8'h6B) begin
              gdc_start  <= 1'b1;
              cmd_active <= 1'b0;
            end else if (io_din == 8'h0C || io_din == 8'h05) begin
              gdc_start  <= 1'b0;
              cmd_active <= 1'b0;
            end else if (rst_cmd_w) begin
              // 00 and 01 blank the display, and SYNC bytes may follow (MAME upd7220.cpp:1214-1262). EAD is kept, as
              // the Xe10's graphics GDC, the same uPD7220, keeps it (docs/probes/KIT14-XE10-GRST.TXT `R09_IDLE`).
              cmd_active <= 1'b0;
              if (io_din != 8'h09) gdc_start <= 1'b0;
            end else if (cmd_params(io_din) != 4'd0) begin
              cmd_active <= 1'b1;
              param_cnt  <= 3'd0;
            end else begin
              cmd_active <= 1'b0;
            end
          end
          5'd3: begin
            // Normal writes (io_din[7:4] == 4'h0) update mode1 (and cg_font8 for 0x06/0x07).
            // Extended writes 0x16/0x17 update cg_font8 alone without altering mode1 readback or
            // text scanout (Xe10 BIOS INT 18h AH=14h BANK7@0xFEB1A..0xFEB9C; real Xe10 captures
            // docs/probes/LNX-XE10-P68EXT.TXT, LNX-XE10-P68EXT2.TXT). Other 0x10..0x1F and >=0x20
            // writes are ignored. NP2kai drops all dat & 0xF0 (io/gdc.c:485); real Xe10 wins.
            if (io_din[7:4] == 4'h0) begin
              if (io_din[0]) mode1 <= mode1 | (8'h01 << io_din[3:1]);
              else mode1 <= mode1 & ~(8'h01 << io_din[3:1]);
              if (io_din[3:1] == 3'd3) cg_font8 <= !io_din[0];
            end else if (io_din[7:1] == 7'b0001_011) begin
              cg_font8 <= !io_din[0];
            end
          end
          5'd4: begin
            case ((io_din >> 1) & 8'h7F)
              8'h00: mode2_16color <= io_din[0];
              // num 3 write-enables the mode bits below: firmware brackets them with it (master.lib EGC_ON;
              // BANK6@0xFFD4F-0xFFD87).
              8'h03: mode2_wren <= io_din[0];
              // The EGC also needs the GRCG's 0x7C bit 7 (ReC98 egc.hpp:58-64, QEMU pc98-vga.c:2465, NP2kai
              // io/gdc.c:534-541).
              8'h02: mode2_egc <= mode2_egc_nx;
              // num 0x10/0x20: written by BANK4@0xFD6D8-0xFD6E2 and BANK6@0xFFD4F-0xFFD87.
              8'h10: if (mode2_wren) mode2_256col <= io_din[0];
              // Real Xe10 (docs/probes/LNX-XE10-P6AEXT.TXT C40_TSFT_WREN0/1, C80_TSFT2_WREN0/1):
              // 0x40/0x41 is ungated; 0x80/0x81 does NOT alias mode2_textshift (NP2kai differs; Xe10 wins).
              8'h20: mode2_textshift <= io_din[0];
              // Real Xe10 (docs/probes/LNX-XE10-P6AEXT.TXT B44_45_W0/W1): gated by mode2_wren;
              // 0x45 disables 0x09A0 query and makes 0x6A read 0xFF; 0x44 clears.
              8'h22: if (mode2_wren) mode2_q9a0_dis_45 <= io_din[0];
              // Real Xe10 (docs/probes/LNX-XE10-P6AEXT.TXT C68_256E_WREN0/1): gated by mode2_wren
              // (NP2kai io/gdc.c:563-603 leaves it ungated; real Xe10 wins).
              8'h34: if (mode2_wren) mode2_256e <= io_din[0];
              // Real Xe10 (docs/probes/LNX-XE10-P6AQ20.TXT QEXT_C80_81/C88_89/C8A_8B/C8E_8F):
              // 0x80/81 -> 0x09A0[0x20], 0x8E/8F -> [0x21], 0x8A/8B -> [0x22], 0x88/89 -> [0x23];
              // verified under mode2_wren=1 (P6AQ20), gated by mode2_wren like 0x86/0x87.
              8'h40: if (mode2_wren) mode2_q20 <= io_din[0];
              8'h41: gdc_clock[0] <= io_din[0];
              8'h42: gdc_clock[1] <= io_din[0];
              // Real Xe10 (docs/probes/LNX-XE10-P6AEXT.TXT B86_87_W0/W1): gated by mode2_wren;
              // 0x87 disables 0x09A0 query while 0x6A still reads 0x00; 0x86 clears.
              8'h43: if (mode2_wren) mode2_q9a0_dis_87 <= io_din[0];
              8'h44: if (mode2_wren) mode2_q23 <= io_din[0];
              8'h45: if (mode2_wren) mode2_q22 <= io_din[0];
              8'h47: if (mode2_wren) mode2_q21 <= io_din[0];
              default: ;
            endcase
          end
          // 5 bits are stored (NP2kai io/crtc.c:10-17).
          5'd6:  crtc_pl_r  <= io_din & 8'h1F;
          5'd7:  crtc_bl_r  <= io_din & 8'h1F;
          5'd8:  crtc_cl_r  <= io_din & 8'h1F;
          5'd9:  crtc_ssl_r <= io_din & 8'h1F;
          5'd10: crtc_sur_r <= io_din & 8'h1F;
          5'd11: crtc_sdr_r <= io_din & 8'h1F;
          5'd17: display_page <= io_din[0];
          5'd19: access_page  <= io_din[0];
          // docs/probes/XAUTO2-XE10-GDCM.TXT:53-55 `A16 was=0F a8=0B`, `A256 was=FF a8=AB`, `A16_AFTER was=0B`;
          // NP2kai has one index.
          5'd20: if (mode2_256col) pal_sel <= io_din;
                 else if (mode2_16color) pal16_sel <= io_din[3:0];
                 else dig_a8 <= io_din;
          // 0xA8 = index, 0xAA = green, 0xAC = red, 0xAE = blue.
          5'd22: if (!mode2_16color && !mode2_256col) dig_aa <= io_din;
          5'd23: if (!mode2_16color && !mode2_256col) dig_ac <= io_din;
          5'd24: if (!mode2_16color && !mode2_256col) dig_ae <= io_din;
          default: ;
        endcase
      end
    end
  end

  // Bit 0 toggles on every read of 0x60 and of no other port (XAUTO2-XE10-RAST2.TXT `DRS cfg=N00 ... tr=4095`,
  // `cfg=D00 ... tr=0`). NP2kai differs; real Xe10 hardware wins.
  /* verilator lint_off PROCASSINIT */
  reg       stat_dr = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always @(posedge clk_sys) begin
    if (io_rd && (pc == 5'd0)) stat_dr <= ~stat_dr;
  end

  reg       cfg_data_d;
  reg       cfg_dirty;
  reg       cfg_ack;
  reg [1:0] cfg_ack_sync;
  reg       cfg_ack_seen;
  wire      cfg_ack_edge = cfg_ack_sync[1] != cfg_ack_seen;
  reg [3:0] cfg_epoch;
  reg [3:0] cfg_epoch_snap;

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      cfg_data_d   <= 1'b0;
      cfg_dirty    <= 1'b1;
      cfg_ack_sync <= 2'b00;
      cfg_ack_seen <= 1'b0;
      cfg_epoch    <= 4'd0;
    end else begin
      cfg_data_d <= io_wr;
      if (cfg_data_d) cfg_dirty <= 1'b1;
      else if (cfg_ack_edge && (cfg_epoch == cfg_epoch_snap)) cfg_dirty <= 1'b0;
      if (io_wr) cfg_epoch <= cfg_epoch + 4'd1;
      cfg_ack_sync <= {cfg_ack_sync[0], cfg_ack};
      cfg_ack_seen <= cfg_ack_sync[1];
    end
  end

  reg       v_disp_r, v_col40_r, v_mode16_r;
  reg       v_mode1_sg_r;
  reg       v_font8_r;
  reg [7:0] v_pitch_r;
  reg [7:0] v_sad_lo, v_sad_hi;
  reg       v_row0_stale_r;
  reg [7:0] v_csrform[0:2];
  reg [7:0] v_csread_r[0:1];
  reg [1:0] cfg_dirty_sync;

  wire row0_cfg_changed = (v_sad_lo != pram_scr[0]) || (v_sad_hi != pram_scr[1]) ||
                          (v_pitch_r != pitch) || (v_col40_r != mode1[2]);
  wire v_row0_stale_set = wk_snap && cfg_dirty_sync[1] && row0_cfg_changed;

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      cfg_dirty_sync <= 2'b00;
      cfg_ack        <= 1'b0;
      v_disp_r       <= 1'b0;
      v_col40_r      <= 1'b0;
      v_mode1_sg_r   <= 1'b0;
      v_font8_r      <= 1'b0;
      v_mode16_r     <= 1'b0;
      v_pitch_r      <= 8'd80;
      v_sad_lo       <= 8'h00;
      v_sad_hi       <= 8'h00;
      v_csrform[0]   <= 8'h0F;
      v_csrform[1]   <= 8'hC0;   // NP2kai's power-on value (io/gdc.c:1084)
      v_csrform[2]   <= 8'h7B;
      v_csread_r[0]  <= 8'h00;
      v_csread_r[1]  <= 8'h00;
      v_row0_stale_r <= 1'b0;
      cfg_epoch_snap <= 4'd0;
    end else if (pixel_ce) begin
      cfg_dirty_sync <= {cfg_dirty_sync[0], cfg_dirty};
      v_row0_stale_r <= (v_row0_stale_r & ~wk_slot_end) | v_row0_stale_set;
      if (wk_snap && cfg_dirty_sync[1]) begin
        v_sad_lo  <= pram_scr[0];
        v_sad_hi  <= pram_scr[1];
        v_pitch_r <= pitch;
        v_col40_r <= mode1[2];
      end
      if (frame_end && cfg_dirty_sync[1]) begin
        v_disp_r       <= mode1[7] && gdc_start;
        v_col40_r      <= mode1[2];
        v_mode1_sg_r   <= mode1[0];
        v_font8_r      <= !mode1[3];
        v_mode16_r     <= mode2_16color;
        v_pitch_r      <= pitch;
        v_sad_lo       <= pram_scr[0];
        v_sad_hi       <= pram_scr[1];
        v_csrform[0]   <= csr_form[0];
        v_csrform[1]   <= csr_form[1];
        v_csrform[2]   <= csr_form[2];
        v_csread_r[0]  <= csr_ead[0];
        v_csread_r[1]  <= csr_ead[1];
        cfg_epoch_snap <= cfg_epoch;
        cfg_ack        <= ~cfg_ack;
      end
    end
  end

  // MODE FF1 bit 4, the 200-line interleave (NP2kai vram/makegrph.c:155, :176-180, vram/scrndraw.c:227).
  reg v_mode1_200_r;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) v_mode1_200_r <= 1'b1;
    else if (pixel_ce && frame_end) v_mode1_200_r <= mode1[4];
  end

  // The digital palette takes effect at once (docs/probes/XE10T-XE10-RASTER.TXT:28 `P RASTER DTOGGLE frames=283 to=0
  // target=1800`); NP2kai and MAME draw it per frame.
  assign gfx_dig        = {dig_a8, dig_aa, dig_ac, dig_ae};
  assign pal_wr_en      = io_wr && mode2_16color && !mode2_256col &&
                          (pc == 5'd22 || pc == 5'd23 || pc == 5'd24);
  assign pal_wr_idx     = pal16_sel;
  assign pal_wr_chan    = (pc == 5'd22) ? 2'd0 : (pc == 5'd23) ? 2'd1 : 2'd2;
  assign pal_wr_data    = io_din[3:0];
  assign gfx_pegc_256   = mode2_256col;
  assign gfx_pegc_256e  = mode2_256e;
  // The 256-colour palette reads back whole bytes (docs/probes/PEGCRD-XE10.TXT:13-18 `256 ENTRY=01 WROTE_R=12 G=34
  // B=56 READ_R=12 G=34 B=56`; NP2kai io/gdc.c:922-954). MAME reads 0.
  assign pal256_wr_en   = io_wr && mode2_256col &&
                          (pc == 5'd22 || pc == 5'd23 || pc == 5'd24);
  assign pal256_wr_idx  = pal_sel;
  assign pal256_wr_chan = (pc == 5'd22) ? 2'd0 : (pc == 5'd23) ? 2'd1 : 2'd2;
  assign pal256_wr_data = io_din;

  // synthesis translate_off
  reg pal_port_wr_q;
  always @(posedge clk_sys) begin
    pal_port_wr_q <= !rst_n_sys ||
                     (io_wr && (pc == 5'd20 || pc == 5'd22 || pc == 5'd23 || pc == 5'd24));
    if (rst_n_sys && pal256_wr_en && pal_port_wr_q)
      $fatal(1, "pc9821_crtc_regs: a 256-colour palette write on the clk_sys after a palette-port write");
  end
  reg stat_rd_q;
  always @(posedge clk_sys) begin
    stat_rd_q <= rst_n_sys && io_rd && (pc == 5'd0);
    if (rst_n_sys && stat_rd_q && io_rd && (pc == 5'd0))
      $fatal(1, "pc9821_crtc_regs: a 0x60 read strobe held a second clk_sys (one IN must toggle status bit 0 once)");
  end
  reg snd_rd_q;
  always @(posedge clk_sys) begin
    snd_rd_q <= rst_n_sys && io_rd && (pc == 5'd1);
    if (rst_n_sys && snd_rd_q && io_rd && (pc == 5'd1))
      $fatal(1, "pc9821_crtc_regs: a 0x62 read strobe held a second clk_sys (one IN must pop one read-back byte)");
    if (rst_n_sys && io_rd && io_wr)
      $fatal(1, "pc9821_crtc_regs: simultaneous io_rd and io_wr");
    if (rst_n_sys && pixel_ce && wk_snap && wk_slot_end)
      $fatal(1, "pc9821_crtc_regs: wk_snap and wk_slot_end asserted on the same pixel_ce");
  end
  // synthesis translate_on

  function [11:0] pal_power_on(input [3:0] e);
    case (e)
      4'd0:    pal_power_on = 12'h000;
      4'd1:    pal_power_on = 12'h007;
      4'd2:    pal_power_on = 12'h700;
      4'd3:    pal_power_on = 12'h707;
      4'd4:    pal_power_on = 12'h070;
      4'd5:    pal_power_on = 12'h077;
      4'd6:    pal_power_on = 12'h770;
      4'd7:    pal_power_on = 12'h777;
      4'd8:    pal_power_on = 12'h444;
      4'd9:    pal_power_on = 12'h00F;
      4'd10:   pal_power_on = 12'hF00;
      4'd11:   pal_power_on = 12'hF0F;
      4'd12:   pal_power_on = 12'h0F0;
      4'd13:   pal_power_on = 12'h0FF;
      4'd14:   pal_power_on = 12'hFF0;
      default: pal_power_on = 12'hFFF;
    endcase
  endfunction

  integer pal_i;
  reg [11:0] po;
  initial begin
    for (pal_i = 0; pal_i < 16; pal_i = pal_i + 1) begin
      po = pal_power_on(pal_i[3:0]);
      pal[pal_i] = {4'h0, po[3:0], 4'h0, po[11:8], 4'h0, po[7:4]};
    end
    pal_q = 24'h0;
  end

  always @(posedge clk_sys) begin
    if (pal_wr_en && pal_wr_chan == 2'd0) pal[pal16_sel][0] <= {4'h0, pal_wr_data};
    if (pal_wr_en && pal_wr_chan == 2'd1) pal[pal16_sel][1] <= {4'h0, pal_wr_data};
    if (pal_wr_en && pal_wr_chan == 2'd2) pal[pal16_sel][2] <= {4'h0, pal_wr_data};
  end
  always @(posedge clk_sys) begin
    pal_q <= pal[pal16_sel];
  end

  reg [7:0] io_dout_r;
  always @(*) begin
    case (pc)
      5'd0:  io_dout_r = {1'b0, stat_blank, stat_vsync, 2'b00, 1'b1, 1'b0, stat_dr};
      5'd1:  io_dout_r = gdc_snd_q;
      // 0x68 reads KAC at bit 7, bit 5 as 0, bit 4 as 1, and bit 1 as 0 (docs/probes/KIT14-XE10-FF1C.TXT:33
      // `W0B p68=98`, docs/probes/XE10CFG-XE10-CFGWR.TXT `MODE68 before/after-0C 18 18`,
      // docs/probes/LNX-XE10-P68EXT2.TXT T_16_OTHER_0X `0x68=0x08 -> 0x18`,
      // docs/probes/BIOSCONF-XE10.TXT I18_GFX AREA_400_C0/E0 `q9a0[2]=0/q9a0[1]=1, p68=18`).
      // Display enable (mode1[7]), 200-line (mode1[4]) and color/mono (mode1[1]) are queried via 0x09A0.
      // NP2kai returns all 8 bits; real Xe10 hardware wins.
      5'd3:  io_dout_r = {mode1[5], mode1[6], 1'b0, 1'b1, mode1[3], mode1[2], 1'b0, mode1[0]};
      5'd5:  io_dout_r = 8'hFF;
      5'd6:  io_dout_r = crtc_pl_r;
      5'd7:  io_dout_r = crtc_bl_r;
      5'd8:  io_dout_r = crtc_cl_r;
      5'd9:  io_dout_r = crtc_ssl_r;
      5'd10: io_dout_r = crtc_sur_r;
      5'd11: io_dout_r = crtc_sdr_r;
      // 0x6A normally reads 0x00 (docs/probes/KIT1-XE10-PEGCRD.TXT:3, :14), and 0xFF while
      // 0x6A=0x45 (under mode2_wren) is latched (docs/probes/LNX-XE10-P6AEXT.TXT B44_45_W1);
      // NP2kai returns gdc.mode2.
      5'd4:  io_dout_r = mode2_q9a0_dis_45 ? 8'hFF : 8'h00;
      // docs/probes/XAUTO2-XE10-GDCM.TXT:53-55. The digital bytes read masked with 0x77
      // (docs/probes/RDBACK.TXT:148-151 `port=00A8 before=37 wrote=AB after=23`).
      5'd20: io_dout_r = mode2_256col ? pal_sel : mode2_16color ? {4'h0, pal16_sel} : (dig_a8 & 8'h77);
      5'd22: io_dout_r = mode2_256col ? pal256_rd_q[7:0]   :
                         mode2_16color ? {4'b0, pal_rd_q[3:0]}   : (dig_aa & 8'h77);
      5'd23: io_dout_r = mode2_256col ? pal256_rd_q[15:8]  :
                         mode2_16color ? {4'b0, pal_rd_q[7:4]}   : (dig_ac & 8'h77);
      5'd24: io_dout_r = mode2_256col ? pal256_rd_q[23:16] :
                         mode2_16color ? {4'b0, pal_rd_q[11:8]}  : (dig_ae & 8'h77);
      5'd17: io_dout_r = {7'b0, display_page};
      5'd19: io_dout_r = {7'b0, access_page};
      // docs/probes/RDBACK.TXT:78 `0064=1F`
      5'd2:  io_dout_r = 8'h1F;
      default: io_dout_r = 8'hFF;
    endcase
  end

  assign io_dout = io_dout_r;
  assign gdc_ff2_state = {mode2_256e, mode2_256col, gdc_clock[1], gdc_clock[0],
                          mode2_textshift, mode2_wren, mode2_egc, mode2_16color,
                          mode1[7], mode1[4], mode1[1]};
  assign gdc_ff2_ext   = {(mode2_q9a0_dis_45 | mode2_q9a0_dis_87),
                          mode2_q23, mode2_q22, mode2_q21, mode2_q20};

  assign sync_live_bus = {sync_live[7], sync_live[6], sync_live[5], sync_live[4],
                          sync_live[3], sync_live[2], sync_live[1], sync_live[0]};
  assign mode1_bit6    = mode1[6];
  // Graphics shows on DISP alone (NP2kai vram/scrndraw.c:188-200, QEMU pc98-vga.c:4495).
  assign disp_on         = mode1[7];
  assign o_font8         = cg_font8;
  assign o_display_page  = display_page;
  assign gfx_access_page = access_page;
  assign gfx_egc_gate    = mode2_egc;

  assign crtc_pl      = crtc_pl_r[4:0];
  assign crtc_bl      = crtc_bl_r[4:0];
  assign crtc_cl      = crtc_cl_r[4:0];
  assign crtc_ssl     = crtc_ssl_r[4:0];
  assign crtc_sur     = crtc_sur_r[4:0];
  assign crtc_sdr     = crtc_sdr_r[4:0];
  assign csr_form0_lr = csr_form[0][4:0];
  assign pram_scr_bus = {pram_scr[1], pram_scr[0]};
  assign pram_len0    = pram_len0_r;
  assign pram_len1    = pram_len1_r;
  assign pram_len2    = pram_len2_r;
  assign pram_len3    = pram_len3_r;
  assign pram_sad1    = pram_sad1_r;
  assign pram_sad2    = pram_sad2_r;
  assign pram_sad3    = pram_sad3_r;

  assign v_disp        = v_disp_r;
  assign v_col40       = v_col40_r;
  assign v_mode1_sg    = v_mode1_sg_r;
  assign v_font8       = v_font8_r;
  assign v_mode16      = v_mode16_r;
  assign v_mode1_200   = v_mode1_200_r;
  assign v_pitch       = v_pitch_r;
  assign v_sad         = {v_sad_hi, v_sad_lo};
  assign v_row0_stale  = v_row0_stale_r;
  assign v_csrform0    = v_csrform[0];
  assign v_csrform1    = v_csrform[1];
  assign v_csrform2    = v_csrform[2];
  assign v_csread      = {v_csread_r[1], v_csread_r[0]};
  assign o_cfg_snap    = frame_end && cfg_dirty_sync[1];
  assign o_cfg_pending = cfg_dirty_sync[1];

endmodule

`default_nettype wire
