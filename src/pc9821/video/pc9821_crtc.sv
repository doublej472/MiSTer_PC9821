// The text and raster side of the display: thin structural wrapper connecting master GDC/CRTC/palette
// registers (`pc9821_crtc_regs`), raster timing (`pc9821_crtc_raster`), text sequencer/renderer
// (`pc9821_crtc_text`), and text VRAM (`pc9821_text_mem`).
//
// Port-group contract:
// 1. Clock & dual resets (`clk_sys`, `rst_n_sys`, `rst_n_vid`, `pixel_ce`):
//    - Single clock `clk_sys`; `pixel_ce` gates raster counters, text fetch/render pipeline,
//      per-frame `v_*` snapshots, and the `pixel_ce` side of the cross-domain config handshake:
//      `io_wr` sets the `clk_sys` dirty flag and increments an epoch counter; `pixel_ce` syncs
//      dirty into `o_cfg_pending` (2 `pixel_ce` edges), commits `v_*` on `pixel_ce && o_cfg_snap`,
//      and toggles an ack back into `clk_sys` (2-FF synced) to clear dirty once the epoch matches.
//    - `rst_n_sys` (active-low sync) resets all master GDC/CRTC/mode/palette registers (the
//      16-colour analogue read-back RAM `pal[0:15]`, `pal_q`, and status-bit-0 toggle `stat_dr`
//      retain their state across warm reset), the text line sequencer, VSYNC IRQ state, and the
//      SYNC geometry snapshots. Deasserting `rst_n_sys` starts `u_text_mem`'s 2-cycle post-reset
//      memory-switch seeding window (`msw_seed_en=1`, sampling `boot_order_sel[2:0]` while
//      `!rst_n_sys`) during which callers MUST keep `tram_cpu_we=0` and ignore `tram_cpu_dout`.
//    - `rst_n_vid` (active-low sync) resets only the raster counters (`hdot`, `vline`) so an
//      external raster reseeder can reseed raster phase independently of register state; pulsing
//      `rst_n_vid` must occur at a frame boundary or with geometry held/cleared by `rst_n_sys`
//      (`hdot > htot_m1` or `vline > vtot_m1` while `rst_n_vid == 1` triggers sim-only `$fatal`).
// 2. Handshakes & pin polarity:
//    - IO port (`io_wr`, `io_rd`, `io_addr`, `io_din`, `io_dout`): `io_rd` and `io_wr` must not
//      assert together; `io_rd` on 0x60 (status) and 0x62 (parameter read-back pop) must be
//      single-cycle strobes on `clk_sys` (a held 0x60 double-toggles status bit 0; a held 0x62
//      double-pops the read queue). In 256-colour mode (`mode2_256col`), a palette data write
//      (0xAA/0xAC/0xAE) must not land on the `clk_sys` immediately following any palette-port
//      write (0xA8/0xAA/0xAC/0xAE). All three preconditions are enforced by sim-only `$fatal` in
//      `u_regs`.
//    - VSYNC IRQ (`vsync_irq_arm`, `vsync_irq`, `vsync_active`, `vsync_edge`): `vsync_irq_arm` is
//      a 1-`clk_sys` pulse sampled every `clk_sys` (not `pixel_ce`-gated) that clears `vsync_req`
//      and arms `vsync_irq_armed`, while a coincident falling VSYNC edge while armed sets
//      `vsync_req` and wins (R3 set-wins: `vsync_irq = vsync_req | vsync_req_set`, active-high
//      level). `vsync_active` is an active-high level; `vsync_edge` is a 1-`clk_sys` rising-edge
//      pulse.
//    - Config / frame / walker control outputs: `o_frame_end` is a combinational level high on
//      `(hdot == htot_m1 && vline == vtot_m1)` (1 `pixel_ce` wide); `o_cfg_pending` is a
//      `pixel_ce`-registered level; `o_cfg_snap` is a combinational level (`o_frame_end &&
//      o_cfg_pending`, 1 `pixel_ce` wide per committed frame); `o_v_row0_stale` is a `pixel_ce`-
//      registered level; `o_wk_go`/`o_wk_k`/`o_wk_bank`/`o_v_sad` are combinational levels sampled
//      by the row-cache walker on `pixel_ce && (hdot == 0)`; `gfx_egc_gate_nx` is the combinational
//      next-`clk_sys` EGC gate (0 while `!rst_n_sys`); `pix_h_active`/`pix_v_active` (`v_disp_any`
//      extended by `gfx_win_on` through `vline < VS_ON`) and `dbg_*` (committed `v_*` mirrors) are
//      active-high levels.
//    - Text-RAM port-B mux (`wk_tr_read`, `wk_tr_addr`, `o_tram_vid_q`): `wk_tr_read` takes strict
//      highest priority on `tram_vid_addr` ahead of `fetch_lo`, `fetch_hi`, and `fetch_at`.
//      `wk_tr_addr` must stay within `pc9821_text_mem`'s 12 KiB compressed cell space (`0..12287`,
//      enforced by sim-only `$fatal` in `u_text_mem`).
//    - Sync & DE polarity: `hs_out` and `vs_out` are active-low (`vs_out` transitions on HSYNC's
//      leading edge); `de_out` is active-high (`h_active && v_disp_any`, extended by `gfx_win_on`
//      through `vline < VS_ON`).
// 3. Latency & mode asymmetry:
//    - `io_dout` is unconditionally combinational on `io_addr` (NOT gated by `io_rd`): 0 `clk_sys`
//      from live registers/status (`0x60`, `0x64`, `0x68`, `0x6A`, `0x6E`, `0x70..0x7A`, `0xA4`,
//      `0xA6`, `0xA8`, digital `0xAA`/`0xAC`/`0xAE`, open-bus `8'hFF`); 1 `clk_sys` registered
//      read-back on `0x62` pop (`gdc_snd_q`), 16-colour analogue palette (`pal_q`), and 256-colour
//      palette (`pal256_rd_q`, 1 `clk_sys` registered externally on `pal256_wr_idx`).
//    - `tram_cpu_*`: 1-`clk_sys` synchronous read latency (`tram_cpu_addr` -> `tram_cpu_dout`); odd
//      attribute bytes (`tram_cpu_addr[13] && tram_cpu_addr[0]`) drop CPU writes and return `8'hFF`
//      on `tram_cpu_dout`; memory switches (`0xA3FE2 + 4*i`) are write-protected unless MODE FF1
//      bit 6 is set.
//    - Font/CG video read ports (`ank_rd_addr` -> `ank_word`, `jc_rd_*` -> `jc_rd_q`,
//      `cg_ram_vid_addr` -> `cg_ram_vid_q`): 1-`pixel_ce` registered read latency.
// 4. Packing & valid ranges:
//    - `pal_wr_chan[1:0]` and `pal256_wr_chan[1:0]`: `2'd0 = G`, `2'd1 = R`, `2'd2 = B`.
//    - `pal256_rd_q[23:0]`: `{B[7:0], R[7:0], G[7:0]}`.
//    - `gfx_dig[31:0]`: `{dig_a8[7:0], dig_aa[7:0], dig_ac[7:0], dig_ae[7:0]}` (ports 0xA8/AA/AC/AE).
//    - `gdc_ff2_state[10:0]`: `{mode2_256e, mode2_256col, gdc_clock[1:0], mode2_textshift,
//      mode2_wren, mode2_egc, mode2_16color, mode1[7], mode1[4], mode1[1]}` (for 0x9A0 query).
//    - `gdc_ff2_ext[4:0]`: `{q9a0_dis, mode2_q23, mode2_q22, mode2_q21, mode2_q20}` (for 0x9A0
//      extended query & disable).
//    - `text_colour[11:0]`: `{R[3:0], G[3:0], B[3:0]}`.
//    - `tram_cpu_addr[13:0]`: 16 KiB CPU byte offset (`0x0000..0x1FFF` chars, `0x2000..0x3FFF`
//      attributes); `wk_tr_addr[13:0]`: compressed 12 KiB cell index `0..12287`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_crtc (
    input wire clk_sys,
    input wire rst_n_sys,
    input wire rst_n_vid,
    input wire pixel_ce,
    // The picture is as tall as the taller GDC window (NP2kai dispsync_renewalvertical). BIOS 640x480 programs master
    // 475 and slave 480 lines (Xe10 BANK3@0x1F8E, 0x1E2D).
    input wire gfx_win_on,
    input wire crt31k,

    input  wire       io_wr,
    // Each read of 0x62 takes one byte (NP2kai gdc_i62, io/gdc.c:684).
    input  wire       io_rd,
    input  wire [7:0] io_addr,
    input  wire [7:0] io_din,
    output wire [7:0] io_dout,
    // The 0x9A0 query bits (NP2kai gdc_i9a0, io/gdc.c:969-1030; docs/probes/LNX-XE10-P6AEXT.TXT, P6AQ20.TXT).
    output wire [10:0] gdc_ff2_state,
    output wire [4:0]  gdc_ff2_ext,

    input  wire [13:0] tram_cpu_addr,
    input  wire [ 7:0] tram_cpu_din,
    input  wire        tram_cpu_we,
    output wire [ 7:0] tram_cpu_dout,

    // 0xA3FEA bits 2:0, the 640 KB code: the Xe10's SETUP has no item for it.
    input  wire [2:0] boot_order_sel,

    input  wire        wk_tr_read,
    input  wire [13:0] wk_tr_addr,
    output wire [ 7:0] o_tram_vid_q,

    output wire [10:0] ank_rd_addr,
    input  wire [15:0] ank_word,
    output wire [1:0]  jc_rd_bank,
    output wire [6:0]  jc_rd_cell,
    output wire [1:0]  jc_rd_word,
    input  wire [31:0] jc_rd_q,
    output wire [12:0] cg_ram_vid_addr,
    input  wire [7:0]  cg_ram_vid_q,

    output wire [7:0]  o_v_pitch,
    output wire        o_v_col40,
    // MODE FF1 bit 3 clear: the 8x8 font, as taken per frame and as written.
    output wire        o_v_font8,
    output wire        o_font8,
    output wire [15:0] o_v_sad,
    output wire        o_v_row0_stale,
    output wire        o_wk_go,
    output wire [9:0]  o_wk_k,
    output wire [1:0]  o_wk_bank,
    output wire [9:0]  o_vline,
    output wire [9:0]  o_hdot,
    output wire [9:0]  o_htotal,
    output wire [9:0]  o_htot_m1,
    output wire [9:0]  o_vtotal,
    // NP2kai dispsync_renewalvertical text_vbp.
    output wire [5:0]  o_vbp,

    output wire o_frame_end,
    output wire o_cfg_snap,
    output wire o_cfg_pending,
    output wire o_display_page,
    output wire o_stat_blank,
    output wire o_stat_vsync,

    output wire vsync_active,
    output wire vsync_edge,
    input  wire vsync_irq_arm,
    output wire vsync_irq,

    output wire disp_on,
    output wire gfx_access_page,
    output wire gfx_egc_gate,
    output wire gfx_egc_gate_nx,

    output wire [15:0] dbg_sad,
    output wire  [7:0] dbg_pitch,
    output wire        dbg_col40,
    output wire        dbg_disp,

    output wire        text_opaque,
    output wire        text_cell,
    output wire [11:0] text_colour,

    output wire [9:0]  pix_dot,
    output wire        pix_h_active,
    output wire        pix_v_active,
    output wire        gfx_odd_line,
    // MODE FF1 bit 4 as the current frame uses it: graphics on the even lines only.
    output wire        gfx_200,

    output wire        gfx_mode16,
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
    input  wire [23:0] pal256_rd_q,

    // 0x6A dat 0x21 selects the PEGC (NP2kai gdc_analogext; MAME pc9821_video_ff_w, mode2_256e pc9821.cpp:98).
    output wire        gfx_pegc_256,
    output wire        gfx_pegc_256e,

    output wire       hs_out,
    output wire       vs_out,
    output wire       de_out
);

  // Inter-leaf wires
  wire [63:0] sync_live_bus;
  wire        mode1_bit6;
  wire [4:0]  crtc_pl, crtc_bl, crtc_cl, crtc_ssl, crtc_sur, crtc_sdr, csr_form0_lr;
  wire [15:0] pram_scr_bus;
  wire [9:0]  pram_len0, pram_len1, pram_len2, pram_len3;
  wire [11:0] pram_sad1, pram_sad2, pram_sad3;

  wire        v_disp, v_col40, v_mode1_sg, v_font8, v_mode16, v_mode1_200;
  wire [7:0]  v_pitch;
  wire [15:0] v_sad;
  wire        v_row0_stale;
  wire [7:0]  v_csrform0, v_csrform1, v_csrform2;
  wire [15:0] v_csread;
  wire        cfg_pending;

  wire [9:0]  r_hdot, r_vline, r_htotal, r_htot_m1, r_vtotal, r_vtot_m1, r_vact_m1;
  wire [6:0]  r_lc80;
  wire [5:0]  r_lc40;
  wire [9:0]  r_wk_slot;
  wire        r_wk_snap, r_wk_slot_end, r_frame_end;
  wire        r_h_active, r_v_active, r_v_disp_any;
  wire        r_stat_blank, r_stat_vsync;

  wire [7:0]  tram_vid_q;
  wire [13:0] tram_vid_addr;

  pc9821_crtc_regs u_regs (
      .clk_sys        (clk_sys),
      .rst_n_sys      (rst_n_sys),
      .pixel_ce       (pixel_ce),
      .io_wr          (io_wr),
      .io_rd          (io_rd),
      .io_addr        (io_addr),
      .io_din         (io_din),
      .io_dout        (io_dout),
      .gdc_ff2_state  (gdc_ff2_state),
      .gdc_ff2_ext    (gdc_ff2_ext),
      .stat_blank     (r_stat_blank),
      .stat_vsync     (r_stat_vsync),
      .frame_end      (r_frame_end),
      .wk_snap        (r_wk_snap),
      .wk_slot_end    (r_wk_slot_end),
      .pal256_rd_q    (pal256_rd_q),
      .sync_live_bus  (sync_live_bus),
      .mode1_bit6     (mode1_bit6),
      .disp_on        (disp_on),
      .o_font8        (o_font8),
      .o_display_page (o_display_page),
      .gfx_access_page(gfx_access_page),
      .gfx_egc_gate   (gfx_egc_gate),
      .gfx_egc_gate_nx(gfx_egc_gate_nx),
      .crtc_pl        (crtc_pl),
      .crtc_bl        (crtc_bl),
      .crtc_cl        (crtc_cl),
      .crtc_ssl       (crtc_ssl),
      .crtc_sur       (crtc_sur),
      .crtc_sdr       (crtc_sdr),
      .csr_form0_lr   (csr_form0_lr),
      .pram_scr_bus   (pram_scr_bus),
      .pram_len0      (pram_len0),
      .pram_len1      (pram_len1),
      .pram_len2      (pram_len2),
      .pram_len3      (pram_len3),
      .pram_sad1      (pram_sad1),
      .pram_sad2      (pram_sad2),
      .pram_sad3      (pram_sad3),
      .v_disp         (v_disp),
      .v_col40        (v_col40),
      .v_mode1_sg     (v_mode1_sg),
      .v_font8        (v_font8),
      .v_mode16       (v_mode16),
      .v_mode1_200    (v_mode1_200),
      .v_pitch        (v_pitch),
      .v_sad          (v_sad),
      .v_row0_stale   (v_row0_stale),
      .v_csrform0     (v_csrform0),
      .v_csrform1     (v_csrform1),
      .v_csrform2     (v_csrform2),
      .v_csread       (v_csread),
      .o_cfg_snap     (o_cfg_snap),
      .o_cfg_pending  (cfg_pending),
      .gfx_dig        (gfx_dig),
      .pal_wr_en      (pal_wr_en),
      .pal_wr_idx     (pal_wr_idx),
      .pal_wr_chan    (pal_wr_chan),
      .pal_wr_data    (pal_wr_data),
      .pal256_wr_en   (pal256_wr_en),
      .pal256_wr_idx  (pal256_wr_idx),
      .pal256_wr_chan (pal256_wr_chan),
      .pal256_wr_data (pal256_wr_data),
      .gfx_pegc_256   (gfx_pegc_256),
      .gfx_pegc_256e  (gfx_pegc_256e)
  );

  pc9821_crtc_raster u_raster (
      .clk_sys       (clk_sys),
      .rst_n_sys     (rst_n_sys),
      .rst_n_vid     (rst_n_vid),
      .pixel_ce      (pixel_ce),
      .crt31k        (crt31k),
      .gfx_win_on    (gfx_win_on),
      .v_mode1_200   (v_mode1_200),
      .vsync_irq_arm (vsync_irq_arm),
      .sync_live_bus (sync_live_bus),
      .hdot          (r_hdot),
      .vline         (r_vline),
      .htotal        (r_htotal),
      .htot_m1       (r_htot_m1),
      .vtotal        (r_vtotal),
      .vtot_m1       (r_vtot_m1),
      .vact_m1       (r_vact_m1),
      .lc80          (r_lc80),
      .lc40          (r_lc40),
      .wk_slot       (r_wk_slot),
      .wk_snap       (r_wk_snap),
      .wk_slot_end   (r_wk_slot_end),
      .frame_end     (r_frame_end),
      .h_active      (r_h_active),
      .v_active      (r_v_active),
      .v_disp_any    (r_v_disp_any),
      .vbp           (o_vbp),
      .stat_blank    (r_stat_blank),
      .stat_vsync    (r_stat_vsync),
      .vsync_active  (vsync_active),
      .vsync_edge    (vsync_edge),
      .vsync_irq     (vsync_irq),
      .gfx_odd_line  (gfx_odd_line),
      .hs_out        (hs_out),
      .vs_out        (vs_out),
      .de_out        (de_out)
  );

  pc9821_crtc_text u_text (
      .clk_sys         (clk_sys),
      .rst_n_sys       (rst_n_sys),
      .pixel_ce        (pixel_ce),
      .hdot            (r_hdot),
      .vline           (r_vline),
      .htot_m1         (r_htot_m1),
      .vtot_m1         (r_vtot_m1),
      .vact_m1         (r_vact_m1),
      .wk_slot         (r_wk_slot),
      .lc80            (r_lc80),
      .lc40            (r_lc40),
      .h_active        (r_h_active),
      .v_active        (r_v_active),
      .frame_end       (r_frame_end),
      .csr_form0_lr    (csr_form0_lr),
      .crtc_pl         (crtc_pl),
      .crtc_bl         (crtc_bl),
      .crtc_cl         (crtc_cl),
      .crtc_ssl        (crtc_ssl),
      .crtc_sur        (crtc_sur),
      .crtc_sdr        (crtc_sdr),
      .pram_scr_bus    (pram_scr_bus),
      .pram_len0       (pram_len0),
      .pram_len1       (pram_len1),
      .pram_len2       (pram_len2),
      .pram_len3       (pram_len3),
      .pram_sad1       (pram_sad1),
      .pram_sad2       (pram_sad2),
      .pram_sad3       (pram_sad3),
      .v_disp          (v_disp),
      .v_col40         (v_col40),
      .v_mode1_sg      (v_mode1_sg),
      .v_font8         (v_font8),
      .v_pitch         (v_pitch),
      .v_sad           (v_sad),
      .v_row0_stale    (v_row0_stale),
      .cfg_pending     (cfg_pending),
      .v_csrform0      (v_csrform0),
      .v_csrform1      (v_csrform1),
      .v_csrform2      (v_csrform2),
      .v_csread        (v_csread),
      .wk_tr_read      (wk_tr_read),
      .wk_tr_addr      (wk_tr_addr),
      .tram_vid_q      (tram_vid_q),
      .tram_vid_addr   (tram_vid_addr),
      .ank_rd_addr     (ank_rd_addr),
      .ank_word        (ank_word),
      .jc_rd_bank      (jc_rd_bank),
      .jc_rd_cell      (jc_rd_cell),
      .jc_rd_word      (jc_rd_word),
      .jc_rd_q         (jc_rd_q),
      .cg_ram_vid_addr (cg_ram_vid_addr),
      .cg_ram_vid_q    (cg_ram_vid_q),
      .o_wk_go         (o_wk_go),
      .o_wk_k          (o_wk_k),
      .o_wk_bank       (o_wk_bank),
      .o_v_sad         (o_v_sad),
      .text_opaque     (text_opaque),
      .text_cell       (text_cell),
      .text_colour     (text_colour)
  );

  pc9821_text_mem u_text_mem (
      .clk            (clk_sys),
      .rst_n          (rst_n_sys),
      .pixel_ce       (pixel_ce),
      .cpu_addr       (tram_cpu_addr),
      .cpu_din        (tram_cpu_din),
      .cpu_we         (tram_cpu_we),
      .cpu_dout       (tram_cpu_dout),
      .vid_addr       (tram_vid_addr),
      .vid_q          (tram_vid_q),
      .mode1_bit6     (mode1_bit6),
      .boot_order_sel (boot_order_sel)
  );

  assign o_tram_vid_q   = tram_vid_q;
  assign o_v_pitch      = v_pitch;
  assign o_v_col40      = v_col40;
  assign o_v_font8      = v_font8;
  assign o_v_row0_stale = v_row0_stale;
  assign o_vline        = r_vline;
  assign o_hdot         = r_hdot;
  assign o_htotal       = r_htotal;
  assign o_htot_m1      = r_htot_m1;
  assign o_vtotal       = r_vtotal;
  assign o_frame_end    = r_frame_end;
  assign o_cfg_pending  = cfg_pending;
  assign o_stat_blank   = r_stat_blank;
  assign o_stat_vsync   = r_stat_vsync;
  assign dbg_sad        = v_sad;
  assign dbg_pitch      = v_pitch;
  assign dbg_col40      = v_col40;
  assign dbg_disp       = v_disp;
  assign pix_dot        = r_hdot;
  assign pix_h_active   = r_h_active;
  assign pix_v_active   = r_v_disp_any;
  assign gfx_200        = v_mode1_200;
  assign gfx_mode16     = v_mode16;

endmodule

`default_nettype wire
