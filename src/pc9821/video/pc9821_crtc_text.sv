// Text line sequencer, text VRAM fetch pipeline, glyph resolver, and blink/cursor/underline/vertical-line renderer.
//
// Port-group contract:
// 1. Clock / reset / parameters (`clk_sys`, `rst_n_sys`, `pixel_ce`):
//    - Single clock `clk_sys`; active-low synchronous `rst_n_sys` resets the line sequencer,
//      fetch/render pipeline, and cursor/character blink divider. No parameters.
//    - `clk_sys` vs `pixel_ce` gating asymmetry: `e_start` and the `e_busy` line-sequencer loop
//      advance every `clk_sys` (independent of `pixel_ce`) starting on the `clk_sys` after
//      `pixel_ce && (hdot == 0)` and must finish before the next line start (sim-only `$fatal`);
//      `c_*`, `f_rowbase_r`, fetch/glyph/render stages, and blink dividers are `pixel_ce`-gated.
// 2. Handshake:
//    - Raster & config inputs (`hdot`, `vline`, `htot_m1`, `vtot_m1`, `vact_m1`, `wk_slot`,
//      `lc80`, `lc40`, `h_active`, `v_active`, `frame_end`, `v_row0_stale`, `cfg_pending`):
//      active-high levels sampled on `pixel_ce` (`frame_end` high on `(hdot == htot_m1 &&
//      vline == vtot_m1)`). Live CRTC/PRAM/CSRFORM inputs drive the per-line sequencer; per-frame
//      `v_*` levels drive pitch, column width, font height, display enable, cursor, and blink.
//    - Text-RAM port-B mux (`wk_tr_read`, `wk_tr_addr`, `tram_vid_addr`, `tram_vid_q`):
//      `wk_tr_read` (level) takes strict highest priority on `tram_vid_addr` ahead of `fetch_lo`,
//      `fetch_hi`, and `fetch_at`. Because `code_lo_r`/`code_hi_r`/`attr_r` capture `tram_vid_q`
//      unconditionally on `pixel_ce && (fetch_hi/fetch_at/fetch_fo)`, callers expecting intact
//      rendered cells must keep `wk_tr_read` disjoint from `fetch_lo`/`fetch_hi`/`fetch_at` dots
//      (e.g. `pc9821_cg` asserts `wk_tr_read` only at `hdot[2:0] == 3'd0`).
//    - Walker commands (`o_wk_go`, `o_wk_k`, `o_wk_bank`, `o_v_sad`): combinational levels
//      sampled by the external JIS row-cache walker on `pixel_ce && (hdot == 0)` for new active
//      rows (`c_new && v_active`) and the vertical-blank row-0 re-walk (`v_row0_stale &&
//      vline == wk_slot`).
// 3. Latency & mode asymmetry:
//    - External read ports (`tram_vid_addr` -> `tram_vid_q`, `ank_rd_addr` -> `ank_word`,
//      `jc_rd_*` -> `jc_rd_q`, `cg_ram_vid_addr` -> `cg_ram_vid_q`): exact 1-`pixel_ce`
//      registered read latency.
//    - 40/80-column fetch-dot schedule (active cells plus cell-0 pre-fetch on `vline == vtot_m1`
//      last cell):
//        * 80-col (`v_col40 == 0`): `fetch_lo` `hdot[2:0] == 3`, `fetch_hi` `4`, `fetch_at` `5`,
//          `fetch_fo` `6`, `cell_done` `7` (renders pixels `0..7` MSB-first on the next cell).
//        * 40-col (`v_col40 == 1`): `fetch_lo` `hdot[3:0] == 11`, `fetch_hi` `12`, `fetch_at`
//          `13`, `fetch_fo` `14`, `cell_done` `15` (each glyph pixel doubled over 2 dots).
//    - `text_opaque`, `text_cell`, and `text_colour` are combinational from the cell registers
//      latched on `cell_done` and the live `hdot` pixel index.
//    - Xe10 text quirks: which half (left/right) a gaiji cell (`0x56`/`0x57`) draws alternates by
//      column position (`f_half`, reset per line), not code bit 7 (`docs/probes/KTDEMO-XE10.jpg`);
//      CRTC register defaults match `docs/probes/RDBACK.TXT`.
// 4. Packing & valid ranges:
//    - `tram_vid_addr[13:0]`: `wk_tr_addr` when `wk_tr_read == 1`, else `{1'b0, wordidx[11:0],
//      1'b0}` (`fetch_lo`), `{1'b0, wordidx[11:0], 1'b1}` (`fetch_hi`), `{2'b10, wordidx[11:0]}`
//      (`fetch_at`, attribute plane), or `14'h0000`.
//    - `jc_rd_bank[1:0]`, `o_wk_bank[1:0]`: valid range `0..2` (3-bank row cache);
//      `ank_rd_addr[10:0]` = `{code_lo_r[7:0], f_line[3:1]}`; `cg_ram_vid_addr[12:0]` =
//      `{code_hi_r[6:0], code_lo_r[0], f_half_here, f_line[3:0]}`.
//    - `v_csrform0[7]` is `csr_enable` (`[6:0]` unused).
//    - `text_colour[11:0]` = `{R[3:0], G[3:0], B[3:0]}` from attribute bits `r_attr[7:5]`
//      (`R = idx[1]`, `G = idx[2]`, `B = idx[0]`, expanded `0 -> 4'h0`, `1 -> 4'hF`; independent
//      of graphics palette). `text_cell = render_on && r_attr[0]` (ST bit);
//      `text_opaque = render_on && pix_on`.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_crtc_text (
    input  wire        clk_sys,
    input  wire        rst_n_sys,
    input  wire        pixel_ce,

    input  wire [9:0]  hdot,
    input  wire [9:0]  vline,
    input  wire [9:0]  htot_m1,
    input  wire [9:0]  vtot_m1,
    input  wire [9:0]  vact_m1,
    input  wire [9:0]  wk_slot,
    input  wire [6:0]  lc80,
    input  wire [5:0]  lc40,
    input  wire        h_active,
    input  wire        v_active,
    input  wire        frame_end,

    input  wire [4:0]  csr_form0_lr,
    input  wire [4:0]  crtc_pl,
    input  wire [4:0]  crtc_bl,
    input  wire [4:0]  crtc_cl,
    input  wire [4:0]  crtc_ssl,
    input  wire [4:0]  crtc_sur,
    input  wire [4:0]  crtc_sdr,
    input  wire [15:0] pram_scr_bus,
    input  wire [9:0]  pram_len0,
    input  wire [9:0]  pram_len1,
    input  wire [9:0]  pram_len2,
    input  wire [9:0]  pram_len3,
    input  wire [11:0] pram_sad1,
    input  wire [11:0] pram_sad2,
    input  wire [11:0] pram_sad3,

    input  wire        v_disp,
    input  wire        v_col40,
    input  wire        v_mode1_sg,
    input  wire        v_font8,
    input  wire [7:0]  v_pitch,
    input  wire [15:0] v_sad,
    input  wire        v_row0_stale,
    input  wire        cfg_pending,
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire [7:0]  v_csrform0,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [7:0]  v_csrform1,
    input  wire [7:0]  v_csrform2,
    input  wire [15:0] v_csread,

    input  wire        wk_tr_read,
    input  wire [13:0] wk_tr_addr,
    input  wire [7:0]  tram_vid_q,
    output wire [13:0] tram_vid_addr,

    output wire [10:0] ank_rd_addr,
    input  wire [15:0] ank_word,
    output wire [1:0]  jc_rd_bank,
    output wire [6:0]  jc_rd_cell,
    output wire [1:0]  jc_rd_word,
    input  wire [31:0] jc_rd_q,
    output wire [12:0] cg_ram_vid_addr,
    input  wire [7:0]  cg_ram_vid_q,

    output wire        o_wk_go,
    output wire [9:0]  o_wk_k,
    output wire [1:0]  o_wk_bank,
    output wire [15:0] o_v_sad,

    output wire        text_opaque,
    output wire        text_cell,
    output wire [11:0] text_colour
);

  // NP2kai maketext(), vram/maketext.c:162-435, line by line. CRTC defaults: docs/probes/RDBACK.TXT:82-87. The
  // registers are read live, where NP2kai samples them once per frame.
  wire [4:0] t_lr   = csr_form0_lr;
  wire [6:0] t_top  = {{2{crtc_pl[4]}}, crtc_pl[4:0]};
  wire [4:0] t_lnm1 = crtc_pl[4] ? crtc_bl[4:0] : (crtc_bl[4:0] - crtc_pl[4:0]);
  wire [4:0] t_cl   = crtc_cl[4] ? 5'd16 : crtc_cl[4:0];         // at most 16
  wire [4:0] t_ssl  = crtc_ssl[4:0];
  wire       t_sur0 = (crtc_sur[4:0] == 5'd0);
  wire [4:0] t_surn = 5'd0 - crtc_sur[4:0];
  wire [5:0] t_sdr1 = {1'b0, crtc_sdr[4:0]} + 6'd1;

  function automatic [1:0] ord_inc(input [1:0] o);
    ord_inc = (o == 2'd2) ? 2'd0 : (o + 2'd1);
  endfunction

  function automatic [1:0] ord_dec(input [1:0] o);
    ord_dec = (o == 2'd0) ? 2'd2 : (o - 2'd1);
  endfunction

  function automatic [9:0] len_of(input [1:0] p, input [9:0] l0, input [9:0] l1,
                                  input [9:0] l2, input [9:0] l3);
    case (p)
      2'd0:    len_of = l0;
      2'd1:    len_of = l1;
      2'd2:    len_of = l2;
      default: len_of = l3;
    endcase
  endfunction

  reg [4:0] e_lr;
  reg [4:0] e_w1;
  reg [4:0] e_w2;
  reg       e_rl;
  reg [6:0] e_now;
  reg       e_sdrn;
  reg [5:0] e_sdr;
  reg [5:0] e_lc;
  reg [1:0] e_p;
  reg [9:0] e_scr;
  reg [9:0] e_kn;
  reg [9:0] e_k;
  reg [1:0] e_rp;
  reg [1:0] e_ord;
  reg       e_new;
  reg       e_busy;
  reg       e_r0;
  reg [1:0] fb;
  reg [9:0] n_k, c_k;
  reg [1:0] n_rp, c_rp;
  reg [6:0] n_now, c_now;
  reg [1:0] n_ord, c_ord;
  reg       n_new, c_new;
  reg [9:0] pr_k;
  reg [1:0] pr_p, pr_bank;

  wire       a_cnt   = (e_w1 == 5'd0);
  wire       a_rl    = a_cnt && (e_lr == 5'd0);
  wire [4:0] a_lr    = !a_cnt ? e_lr : a_rl ? t_lr : (e_lr - 5'd1);
  wire [4:0] a_w1    = a_cnt ? 5'd0 : (e_w1 - 5'd1);
  wire       b_rl    = e_rl || a_rl;
  wire [9:0] b_k     = b_rl ? e_kn : e_k;
  wire [9:0] b_kn    = b_rl ? (e_kn + 10'd1) : e_kn;
  wire [1:0] b_rp    = b_rl ? e_p : e_rp;
  wire [1:0] b_ord   = b_rl ? ord_inc(e_ord) : e_ord;
  wire       b_new   = e_new || b_rl;
  wire       sdr_z   = !e_sdrn && (e_sdr == 6'd0);
  wire [6:0] top_ssl = t_top + {2'b00, t_ssl};
  wire       c_hit   = sdr_z && ($signed(e_now) >= $signed(top_ssl));
  wire [6:0] c_nowv  = c_hit ? t_top : e_now;
  wire       c_sdrn  = e_sdrn || c_hit;
  wire [4:0] c_w1    = c_hit ? t_ssl : a_w1;
  wire       d_out   = (e_w2 == 5'd0);
  wire [9:0] d_dec   = e_scr - 10'd1;
  wire       d_sw    = d_out && (d_dec == 10'd0);
  wire [1:0] d_p     = d_sw ? (e_p + 2'd1) : e_p;
  wire [9:0] d_scr   = !d_out ? e_scr
                     : d_sw ? len_of(e_p + 2'd1, pram_len0, pram_len1, pram_len2, pram_len3)
                     : d_dec;
  wire [9:0] d_kn    = d_sw ? 10'd0 : b_kn;
  wire [4:0] d_w2    = d_out ? 5'd0 : (e_w2 - 5'd1);
  wire [6:0] x_inc   = c_nowv + 7'd1;
  wire       x_wrap  = (c_sdrn || (e_sdr != 6'd0)) &&
                       ($signed(x_inc) > $signed({2'b00, t_lnm1}));
  wire [5:0] x_lci   = (e_lc == 6'd63) ? 6'd63 : (e_lc + 6'd1);
  wire       x_sur   = x_wrap && !t_sur0 && (x_lci == {1'b0, t_surn});
  wire [6:0] x_now   = x_wrap ? t_top : x_inc;
  wire [5:0] x_lc    = x_wrap ? x_lci : e_lc;
  wire       x_sdrn  = x_sur ? 1'b0 : c_sdrn;
  wire [5:0] x_sdr   = x_sur ? t_sdr1 : (x_wrap && !c_sdrn) ? (e_sdr - 6'd1) : e_sdr;
  wire [4:0] x_w2    = x_sur ? t_ssl : d_w2;

  wire [5:0] n_lrm1 = {1'b0, c_w1} + {1'b0, a_lr};
  wire [9:0] e_y    = e_r0 ? 10'd0 : (vline + 10'd1);
  wire [9:0] rem    = vact_m1 - e_y;
  wire       nx_sw  = d_sw || (d_scr <= {4'd0, n_lrm1});
  wire       nx_fr  = d_sw ? (rem == 10'd0)
                           : ((rem <= {4'd0, n_lrm1}) && (rem <= d_scr));

  reg e_start;
  always @(posedge clk_sys)
    if (!rst_n_sys) e_start <= 1'b0;
    else            e_start <= pixel_ce && (hdot == 10'd0);

  wire e_frame = (vline == vact_m1) || (vline == vtot_m1);
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      e_lr <= 5'd15; e_w1 <= 5'd0; e_w2 <= 5'd0; e_rl <= 1'b0;
      e_now <= 7'd1; e_sdrn <= 1'b0; e_sdr <= 6'd1; e_lc <= 6'd0;
      e_p <= 2'd0; e_scr <= 10'h3FF; e_kn <= 10'd1; e_k <= 10'd0; e_rp <= 2'd0;
      e_ord <= 2'd0; e_new <= 1'b0; e_busy <= 1'b0; e_r0 <= 1'b0; fb <= 2'd0;
      n_k <= 10'd0; n_rp <= 2'd0; n_now <= 7'd1; n_ord <= 2'd0; n_new <= 1'b0;
      pr_k <= 10'd1; pr_p <= 2'd0; pr_bank <= 2'd1;
    end else if (e_start) begin
      // The frame's start state (NP2kai maketext.c:183 `nowline = topline`).
      e_busy <= 1'b1;
      e_r0   <= e_frame;
      if (e_frame) begin
        e_lr <= 5'd0; e_w1 <= 5'd0; e_rl <= 1'b0;
        e_w2 <= t_sur0 ? t_ssl : 5'd0;
        e_now <= t_top; e_sdrn <= !t_sur0; e_sdr <= t_sdr1; e_lc <= 6'd0;
        e_p <= 2'd0; e_scr <= pram_len0; e_kn <= 10'd0; e_k <= 10'd0; e_rp <= 2'd0;
        e_ord <= ord_dec(fb); e_new <= 1'b0;
      end
    end else if (e_busy) begin
      e_lr <= a_lr; e_w1 <= c_w1; e_w2 <= x_w2; e_rl <= d_sw;
      e_now <= x_now; e_sdrn <= x_sdrn; e_sdr <= x_sdr; e_lc <= x_lc;
      e_p <= d_p; e_scr <= d_scr; e_kn <= d_kn; e_k <= b_k; e_rp <= b_rp; e_ord <= b_ord;
      e_new <= b_new && !d_out;
      e_busy <= !d_out;
      if (d_out) begin
        n_k <= b_k; n_rp <= b_rp; n_now <= c_nowv; n_ord <= b_ord; n_new <= b_new;
        pr_k    <= nx_fr ? 10'd0 : nx_sw ? 10'd0 : b_kn;
        pr_p    <= nx_fr ? 2'd0 : nx_sw ? (e_p + 2'd1) : e_p;
        pr_bank <= ord_inc(b_ord);
        if (b_new && nx_fr) fb <= ord_inc(b_ord);
      end
    end
  end

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      c_k <= 10'd0; c_rp <= 2'd0; c_now <= 7'd0; c_ord <= 2'd0; c_new <= 1'b1;
    end else if (pixel_ce && (hdot == htot_m1)) begin
      c_k <= n_k; c_rp <= n_rp; c_now <= n_now; c_ord <= n_ord; c_new <= n_new;
    end
  end

  // synthesis translate_off
  always @(posedge clk_sys)
    if (rst_n_sys && e_start && e_busy)
      $fatal(1, "pc9821_crtc_text: the text line sequencer was still running at the next line's start");
  // synthesis translate_on

  function automatic [15:0] sad_of(input [1:0] p, input [15:0] s0, input [11:0] s1,
                                   input [11:0] s2, input [11:0] s3);
    case (p)
      2'd0:    sad_of = s0;
      2'd1:    sad_of = {4'h0, s1};
      2'd2:    sad_of = {4'h0, s2};
      default: sad_of = {4'h0, s3};
    endcase
  endfunction

  wire stale_slot = v_row0_stale && (vline == wk_slot);
  assign o_wk_go   = stale_slot || (c_new && v_active);
  assign o_wk_k    = stale_slot ? 10'd0 : pr_k;
  assign o_wk_bank = stale_slot ? fb : pr_bank;
  assign o_v_sad   = (stale_slot || (pr_p == 2'd0)) ? v_sad
                   : sad_of(pr_p, 16'h0000, pram_sad1, pram_sad2, pram_sad3);

  wire txt_on = h_active && v_active && v_disp;
  wire [9:0] adot = hdot;
  wire f_lo_d    = v_col40 ? (adot[3:0] == 4'd11) : (adot[2:0] == 3'd3);
  wire f_hi_d    = v_col40 ? (adot[3:0] == 4'd12) : (adot[2:0] == 3'd4);
  wire f_at_d    = v_col40 ? (adot[3:0] == 4'd13) : (adot[2:0] == 3'd5);
  wire f_fo_d    = v_col40 ? (adot[3:0] == 4'd14) : (adot[2:0] == 3'd6);
  wire cell_end  = v_col40 ? (adot[3:0] == 4'd15) : (adot[2:0] == 3'd7);
  wire [6:0] cell_i = v_col40 ? {1'b0, adot[9:4]} : adot[9:3];
  wire last_cell = (cell_i == (v_col40 ? {1'b0, lc40} : lc80));
  // Cell 0 of line 0 is fetched again in the frame's last line, so a write in the vertical blank shows there.
  wire txt_pre   = h_active && (vline == vtot_m1) && last_cell;
  wire txt_fetch = txt_on || txt_pre;
  wire fetch_lo  = txt_fetch && f_lo_d;
  wire fetch_hi  = txt_fetch && f_hi_d;
  wire fetch_at  = txt_fetch && f_at_d;
  wire fetch_fo  = txt_fetch && f_fo_d;
  wire cell_done = txt_fetch && cell_end;

  wire [6:0] cell_n   = cell_i + 7'd1;
  wire [6:0] f_c      = last_cell ? 7'd0 : {cell_n[6] && !v_col40, cell_n[5:0]};
  // The row address has no row limit (maketext.c:321).
  wire [9:0] f_k      = last_cell ? n_k   : c_k;
  wire [1:0] f_rp     = last_cell ? n_rp  : c_rp;
  wire [6:0] f_now    = last_cell ? n_now : c_now;
  wire [1:0] f_ord    = last_cell ? n_ord : c_ord;
  wire [3:0] f_raster = f_now[3:0];
  // With the 8x8 font the text plane has 200 lines: a glyph line covers two, so a 16-line glyph shows its upper half
  // (UNDOC98 port 0x68 FONT SEL; NP2kai vram/maketext.c:162, :354-356).
  wire [3:0] f_line   = v_font8 ? {1'b0, f_raster[3:1]} : f_raster;

  // Low 12 bits only (maketext.c:196, :416). The re-fetch of cell 0 uses the start address the frame end is about to
  // load.
  wire        pre_next = txt_pre && cfg_pending;
  wire [15:0] f_sad0   = pre_next ? pram_scr_bus : v_sad;
  wire [15:0] f_sad    = sad_of(f_rp, f_sad0, pram_sad1, pram_sad2, pram_sad3);
  reg  [15:0] f_rowbase_r;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) f_rowbase_r <= 16'h0000;
    else if (pixel_ce) f_rowbase_r <= {6'd0, f_k} * {8'd0, v_pitch};
  end
  /* verilator lint_off UNUSEDSIGNAL */
  wire [15:0] f_wordidx = f_rowbase_r + (v_col40 ? {9'd0, f_c[5:0], 1'b0} : {9'd0, f_c}) + f_sad;
  /* verilator lint_on UNUSEDSIGNAL */

  // Both planes use 12-bit word indices (maketext.c:247, :279, :315, :321).
  assign tram_vid_addr =
      wk_tr_read ? wk_tr_addr
    : fetch_lo   ? {1'b0, f_wordidx[11:0], 1'b0}
    : fetch_hi   ? {1'b0, f_wordidx[11:0], 1'b1}
    : fetch_at   ? {2'b10, f_wordidx[11:0]}
    : 14'h0000;

  reg [7:0] code_lo_r, code_hi_r, attr_r;
  reg       r_valid;

  wire f_two_byte = |code_hi_r;
  wire f_gaiji    = f_two_byte &&
                    (((code_lo_r & 8'h7F) == 8'h56) ||
                     ((code_lo_r & 8'h7F) == 8'h57));
  // maketext.c:281 masks the byte first (`kc &= 0x7f`).
  wire f_ver078   = (code_lo_r[6:0] >= 7'h09) && (code_lo_r[6:0] < 7'h0c);
  // maketext.c:278-296: rows 0x09-0x0B draw the left half alone.
  wire f_jis      = f_two_byte && !f_gaiji && !f_ver078;
  wire f_jis_any  = f_two_byte && !f_gaiji;
  // Which half a gaiji cell draws depends on its position, not code bit 7 (docs/probes/KTDEMO-XE10.jpg: [0xD6,'A']
  // [0x56,'B'] [0xD6,'B'] draws A-left, B-right, B-left; QEMU pc98-vga.c:4315-4320, NP2kai maketext.c:283-294).
  reg f_half;
  reg f_jis2nd;
  reg f_jis_ok;

  /* verilator lint_off WIDTHEXPAND */
  wire [7:0] f_ku_i      = {1'b0, code_lo_r[6:0]} - 8'h01;
  // A column below 0x20 is blank (NP2kai font/fontv98.c v98knjcpy; QEMU pc98-vga.c kanji_copy).
  wire       f_row_in    = (f_ku_i < 92) && (code_hi_r[6:0] >= 7'h20);
  // The right half ignores its own code; a pair does not cross a line (maketext.c, QEMU pc98-vga.c).
  wire       f_pair2nd   = f_jis2nd && !last_cell;
  // Reset per line (maketext.c:240).
  wire       f_half_here = f_half && !last_cell;
  wire       f_jis_here  = f_pair2nd ? f_jis_ok : (f_row_in && f_jis_any);
  reg        f_jis_here_r;
  reg        f_pair2nd_r;

  assign ank_rd_addr = fetch_fo ? {code_lo_r, f_line[3:1]} : {11{1'b0}};
  /* verilator lint_on WIDTHEXPAND */

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      f_jis2nd     <= 1'b0; f_jis_ok <= 1'b0;
      f_jis_here_r <= 1'b0;
      f_pair2nd_r  <= 1'b0;
    end else if (pixel_ce && fetch_fo) begin
      f_jis_here_r <= f_jis_here;
      f_pair2nd_r  <= f_pair2nd;
      // A code outside the grid still takes its right cell, and the pair is blank (maketext.c:291-294).
      if (f_jis && !f_pair2nd) begin
        f_jis2nd <= 1'b1;
        f_jis_ok <= f_row_in;
      end else begin
        f_jis2nd <= 1'b0;
        f_jis_ok <= 1'b0;
      end
    end
  end

  assign jc_rd_bank = f_ord;
  assign jc_rd_cell = f_c;
  assign jc_rd_word = f_line[3:2];

  reg [1:0] font_byte_sel_r;
  reg       font_jis_cls_r;
  reg       font_lsb_r;
  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      font_lsb_r <= 1'b0; font_byte_sel_r <= 2'd0; font_jis_cls_r <= 1'b0;
    end else if (pixel_ce && fetch_fo) begin
      font_lsb_r      <= f_line[0];
      font_byte_sel_r <= f_line[1:0];
      font_jis_cls_r  <= f_jis_here;
    end
  end
  wire [7:0] jis_vid_byte = jc_rd_q[{font_byte_sel_r, 3'b000} +: 8];
  wire [7:0] ank_vid_byte = font_lsb_r ? ank_word[15:8] : ank_word[7:0];
  wire [7:0] font_vid_q   = font_jis_cls_r ? jis_vid_byte : ank_vid_byte;
  // Simple graphics, MODE FF1 bit 0 (maketext.c ANK arm, font/font.c:39). Two-byte codes there are not modelled.
  wire [1:0] f_sg_q       = f_raster[3:2];
  wire [7:0] f_sg_byte    = ((code_lo_r == 8'hF2) && (f_raster[3:1] == 3'd0)) ? 8'h00 :
                            {{4{code_lo_r[{1'b0, f_sg_q}]}}, {4{code_lo_r[{1'b1, f_sg_q}]}}};
  wire       f_sg         = v_mode1_sg && attr_r[4] && (code_hi_r == 8'h00) && !f_pair2nd_r;
  wire       f_gaiji_here = f_gaiji && !f_pair2nd_r;

  assign cg_ram_vid_addr = {code_hi_r[6:0], code_lo_r[0], f_half_here, f_line};

  /* verilator lint_off UNUSEDSIGNAL */
  reg [15:0] r_wordidx;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [3:0]  r_raster;
  reg [2:0]  r_nowh;
  reg [7:0]  r_code_hi;
  reg [7:0]  r_code_lo;
  /* verilator lint_off UNUSEDSIGNAL */
  reg [7:0]  r_attr;
  /* verilator lint_on UNUSEDSIGNAL */
  reg [7:0]  r_font;
  reg        r_jis_ok;
  reg        r_jis_2nd;
  reg        r_gaiji_2nd;
  // The gaiji pair's halves (NP2kai maketext.c:289 `gaiji1st ^= 0x800`).
  reg        p_gaiji;
  reg [7:0]  p_code_lo;
  reg [7:0]  p_code_hi;

  always @(posedge clk_sys) begin
    if (!rst_n_sys) begin
      r_valid     <= 1'b0;
      code_lo_r   <= 8'h00;
      code_hi_r   <= 8'h00;
      attr_r      <= 8'h00;
      r_wordidx   <= 16'h0;
      r_raster    <= 4'd0;
      r_nowh      <= 3'd0;
      r_code_hi   <= 8'h00;
      r_code_lo   <= 8'h00;
      r_attr      <= 8'h00;
      r_font      <= 8'h00;
      r_jis_ok    <= 1'b0;
      r_jis_2nd   <= 1'b0;
      r_gaiji_2nd <= 1'b0;
      p_gaiji     <= 1'b0;
      p_code_lo   <= 8'h00;
      p_code_hi   <= 8'h00;
      f_half      <= 1'b0;
    end else if (pixel_ce) begin
      if (fetch_hi) code_lo_r <= tram_vid_q;
      if (fetch_at) code_hi_r <= tram_vid_q;
      if (fetch_fo) attr_r    <= tram_vid_q;
      if (cell_done) begin
        r_font      <= f_gaiji_here ? cg_ram_vid_q : f_sg ? f_sg_byte : font_vid_q;
        r_jis_ok    <= f_jis_here_r;
        r_jis_2nd   <= f_pair2nd_r;
        // The cursor covers both halves of a gaiji pair (maketext.c:256-257, :284-289).
        r_gaiji_2nd <= f_gaiji_here && f_half_here && p_gaiji &&
                       ((code_lo_r & 8'h7F) == (p_code_lo & 8'h7F)) &&
                       ((code_hi_r & 8'h7F) == (p_code_hi & 8'h7F));
        p_gaiji     <= f_gaiji_here;
        p_code_lo   <= code_lo_r;
        p_code_hi   <= code_hi_r;
        r_wordidx   <= f_wordidx;
        r_raster    <= f_raster;
        r_nowh      <= f_now[6:4];
        r_code_hi   <= code_hi_r;
        r_code_lo   <= code_lo_r;
        r_attr      <= attr_r;
        r_valid     <= 1'b1;
        f_half      <= f_gaiji_here & ~f_half_here;
      end
    end
  end

  wire       render_on   = r_valid && txt_on;
  wire [2:0] px80        = adot[2:0];
  wire [2:0] px40        = adot[3:1];
  wire       glyph_bit   = v_col40 ? r_font[~px40] : r_font[~px80];
  wire       ank_ok      = (r_code_hi == 8'h00);
  wire       gaiji_ok    = !r_jis_2nd && (|r_code_hi) &&
                           (((r_code_lo & 8'h7F) == 8'h56) ||
                            ((r_code_lo & 8'h7F) == 8'h57));
  // The right cell's own code is ignored: the ITF leaves 0x0020 there (maketext.c:253-255).
  wire       jis_ok      = (|r_code_hi) && !gaiji_ok && r_jis_ok;
  wire       r_blank_2nd = r_jis_2nd && !r_jis_ok;
  wire       glyph_on    = (ank_ok || gaiji_ok || jis_ok) && glyph_bit && !r_blank_2nd;

  // Attribute bits: ReC98, QEMU ATTR_COL, ReactOS sdk pc98/video.h.
  wire [2:0] colour_idx = r_attr[7:5];
  wire       reverse    = r_attr[2];
  wire       blink      = r_attr[1];
  wire       underline  = r_attr[3];
  wire       vl_attr    = r_attr[4];

  // Blink: NP2kai pccore.c:1498-1507, maketext.c:92, :114, :308-312.
  wire [4:0] csr_blink_field = {v_csrform2[2:0], v_csrform1[7:6]};
  wire [6:0] cur_timing      = |csr_blink_field ? {1'b0, csr_blink_field, 1'b0} : 7'd64;
  reg  [6:0] cur_div;
  reg        cur_phase;
  reg  [5:0] frame_cnt;
  always @(posedge clk_sys)
    if (!rst_n_sys) begin
      cur_div   <= 7'd0;
      cur_phase <= 1'b0;
      frame_cnt <= 6'd0;
    end else if (pixel_ce && frame_end) begin
      if (cur_div + 7'd1 >= cur_timing) begin
        cur_div   <= 7'd0;
        cur_phase <= ~cur_phase;
        frame_cnt <= frame_cnt + 6'd16;
      end else cur_div <= cur_div + 7'd1;
    end
  wire blink_off = blink && (frame_cnt[5:4] == 2'b00);

  // CSRFORM byte 1 bit 5 = no blink (maketext.c:96-97, QEMU pc98-vga.c:1353).
  wire        csr_enable = v_csrform0[7];
  wire        csr_blink  = v_csrform1[5] || !cur_phase;
  wire [4:0]  csr_top    = v_csrform1[4:0];
  wire [4:0]  csr_bot    = v_csrform2[7:3];
  wire [15:0] csr_word   = v_csread;
  // The cursor's lines, CSRFORM top to bottom (NP2kai maketext.c:334 `(gdc.m.para[GDC_CSRFORM+1] & 0x1f)`).
  wire [6:0]  r_now      = {r_nowh, r_raster};
  wire        csr_row_ok = !r_now[6] &&
                           (r_now[5:0] >= {1'b0, csr_top}) &&
                           (r_now[5:0] <= {1'b0, csr_bot});
  wire        csr_own    = csr_enable && csr_blink &&
                           ({4'b0, r_wordidx[11:0]} == csr_word) && csr_row_ok;
  // The cursor extends to the right cell (maketext.c:337-338).
  wire [11:0] csr_prev   = r_wordidx[11:0] - (v_col40 ? 12'd2 : 12'd1);
  wire        csr_pair   = csr_enable && csr_blink && (r_jis_2nd || r_gaiji_2nd) &&
                           ({4'b0, csr_prev} == csr_word) && csr_row_ok;
  wire        csr_here   = csr_own || csr_pair;

  // Underline on the row's last line (maketext.c:375-376).
  wire ul_on      = underline && (r_now == {2'b00, t_lnm1});
  // The glyph covers the lines below CL (NP2kai maketext.c:348 `(nowline >= 0) && (nowline < TEXT_CL)`).
  wire glyph_line = !r_now[6] && (r_now[5:0] < {1'b0, t_cl});
  // Underline and vertical line ignore the blanking bits (maketext.c:306, :375, :395); the vertical line is at pixel
  // 4 of the cell (QEMU pc98-vga.c:4349; doubled in 40-column mode, NP2kai maketext.c).
  wire vl_on      = vl_attr && !v_mode1_sg && ((v_col40 ? px40 : px80) == 3'd4);
  // ST and blink blank the glyph (maketext.c:306-313); reverse and the cursor invert the cell (:250-251, :336-338).
  wire glyph_data = glyph_on && r_attr[0] && !blink_off && glyph_line;
  wire pix_on     = (glyph_data ^ reverse ^ csr_here) || ul_on || vl_on;

  // Text colours are fixed, not from the palette (QEMU pc98-vga.c:4214-4218, NP2kai vram/palettes.c:93-108).
  wire [11:0] colour = {colour_idx[1] ? 4'hF : 4'h0,
                        colour_idx[2] ? 4'hF : 4'h0,
                        colour_idx[0] ? 4'hF : 4'h0};

  assign text_colour = colour;
  assign text_opaque = render_on && pix_on;
  assign text_cell   = render_on && r_attr[0];

endmodule

`default_nettype wire
