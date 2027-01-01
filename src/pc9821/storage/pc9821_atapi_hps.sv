// HPS block reader and mount-header parser for pc9821_atapi (MiSTer slot 4).
// References: NP2kai fdd/sxsicd.c (issec2352 raw-2352 MODE1/MODE2 detection, openiso),
// diskimage/cd/cdd_cue.c (99-track cap), and the PC98CD01 PCD header format (tools/images/cue2pcd.py).
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain; `AUDIO_EN` gates CD-DA sector fetch requests (`EK_AUDIO`).
//    - Active-low synchronous `rst_n` cancels pending/pre-SD host data fetches (`data_pend` and
//      `EK_DATA` in `E_CALC`/`E_SET`), while preserving mounted medium geometry (`loaded`, `iso_cap`,
//      `is_pcd`, `is_raw`, `tracks`, `first_trk`, `ctrl0`, `leadout`, `lo_*`) and allowing MGL mounts
//      (`EK_HDR`) and active `sd_rd`/`sd_ack` handshakes to complete during reset.
// 2. Handshake:
//    - HPS stream (`img_mounted`, `img_size[63:0]`, `sd_lba[31:0]`, `sd_blk_cnt[5:0]`, `sd_rd`, `sd_ack`,
//      `sd_buff_wr`, `sd_buff_addr[12:0]`, `sd_buff_dout[15:0]`): rising `img_mounted` triggers a 4-block
//      (`sd_blk_cnt=3`) header probe when `img_size >= 2048` or ejects when smaller. `sd_rd` holds until
//      registered `hs_ack` rises; 16-bit words stream while `hs_ack` is high.
//    - Controller handshakes: `fetch_req` is a 1-cycle pulse queuing an `EK_DATA` sector (`data_pend`
//      asserts on the next cycle); `rd_lba` is sampled later on `e_take_data` (not on `fetch_req`), so the
//      caller must present the target `rd_lba` by the cycle `data_pend` rises and hold it static while
//      `data_pend` stays high, and must not assert `fetch_req` while `data_pend && !e_take_data &&
//      !data_cancel` (both sim-only `$fatal`). `abort_now` (1-cycle strobe) cancels pending/pre-SD `EK_DATA`
//      fetches; `clr_changed` (1-cycle strobe) clears the sticky `changed` flag; `hdr_hold` (level) defers
//      starting `EK_HDR`. `audio_req`/`audio_fetch4` (levels) start a 1- or 4-sector `EK_AUDIO` burst at
//      `audio_pos`; `cdda_flush` cancels pre-SD `EK_AUDIO` fetches. `cv_start_iso`/`cv_done_mount` share
//      the top-level MSF converter for ISO/raw lead-out computation.
//    - Controller status & stream outputs: mount/geometry (`mount_edge` 1-cycle pulse; `loaded`, `changed`,
//      `is_pcd`, `iso_msf_pend`, `iso_cap`, `totals`, `tracks`, `first_trk`, `ctrl0`, `lo_*` levels); engine
//      qualifiers (`e_idle`, `e_non_audio_busy`, `audio_in_flight`, `xfer`, `data_pend`, `e_nsec` levels;
//      `e_abort_pre`, `fetch_abort_mnt`, `e_done`, `e_data_done`, `e_audio_done` 1-cycle strobes); buffer
//      stream (`buf_stream_we`, `buf_stream_addr[10:0]`, `buf_stream_data[15:0]`); CD-DA PCM word stream
//      (`audio_stream_start` 1-cycle strobe on `E_SET`, `audio_word_valid` 1-cycle word strobe,
//      `audio_word_data[15:0]`).
// 3. Latency & Mode Asymmetry:
//    - Input `sd_ack`/`sd_buff_*` are registered by 1 cycle (`hs_*`) for timing closure; `E_CALC` + `E_SET`
//      spend 2 cycles forming `sd_lba`/`sd_blk_cnt`/`e_w0` before asserting `sd_rd`.
//    - Priority in `E_IDLE`: `EK_HDR` (when `!hdr_hold`) > `EK_DATA` (`data_pend`) > `EK_AUDIO` (`audio_req`).
// 4. Packing & Valid Ranges:
//    - `sd_lba < 2^23` and `sd_blk_cnt <= 19` (sim-only `$fatal`); `totals` saturates to 20 bits (`0xFFFFF`).
//    - `buf_stream_addr[10]` selects upper half (1) for PCD header words and lower half (0) for data sectors.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_atapi_hps #(
    parameter AUDIO_EN = 1'b1
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        img_mounted,
    input  wire [63:0] img_size,
    output wire [31:0] sd_lba,
    output wire [ 5:0] sd_blk_cnt,
    output wire        sd_rd,
    input  wire        sd_ack,
    input  wire        sd_buff_wr,
    input  wire [12:0] sd_buff_addr,
    input  wire [15:0] sd_buff_dout,

    input  wire        hdr_hold,
    input  wire        fetch_req,
    input  wire        abort_now,
    input  wire [19:0] rd_lba,
    input  wire        clr_changed,

    // Unused when AUDIO_EN=0.
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        audio_req,
    input  wire        audio_fetch4,
    input  wire [19:0] audio_pos,
    input  wire        cdda_flush,
    /* verilator lint_on UNUSEDSIGNAL */

    input  wire        cv_start_iso,
    input  wire        cv_done_mount,
    input  wire [ 7:0] cv_m,
    input  wire [ 5:0] cv_s,
    input  wire [ 6:0] cv_f,
    input  wire [ 7:0] cv_mb,
    input  wire [ 7:0] cv_sb,
    input  wire [ 7:0] cv_fb,

    output wire        mount_edge,
    output wire        loaded,
    output wire        changed,
    output wire        is_pcd,
    output wire        iso_msf_pend,
    output wire [19:0] iso_cap,
    output wire [19:0] totals,
    output wire [ 7:0] tracks,
    output wire [ 7:0] first_trk,
    output wire [ 7:0] ctrl0,
    output wire [ 7:0] lo_m,
    output wire [ 5:0] lo_s,
    output wire [ 6:0] lo_f,
    output wire [ 7:0] lo_mb,
    output wire [ 7:0] lo_sb,
    output wire [ 7:0] lo_fb,

    output wire        e_idle,
    output wire        e_non_audio_busy,
    output wire        audio_in_flight,
    output wire        xfer,
    output wire        data_pend,
    output wire        fetch_abort_mnt,
    output wire        e_abort_pre,
    output wire        e_done,
    output wire        e_data_done,
    output wire        e_audio_done,
    output wire [ 2:0] e_nsec,
    output wire        buf_stream_we,
    output wire [10:0] buf_stream_addr,
    output wire [15:0] buf_stream_data,
    output wire        audio_stream_start,
    output wire        audio_word_valid,
    output wire [15:0] audio_word_data
);
  localparam [2:0] E_IDLE = 3'd0, E_CALC = 3'd1, E_WAIT = 3'd2, E_STREAM = 3'd3, E_SET = 3'd4;
  localparam [1:0] EK_HDR = 2'd0, EK_DATA = 2'd1, EK_AUDIO = 2'd2;

  // Power-up initializers keep cycle-0 outputs deterministic without output-port inits.
  /* verilator lint_off PROCASSINIT */
  reg        hs_ack  = 1'b0;
  reg        hs_wr   = 1'b0;
  reg [12:0] hs_addr = 13'd0;
  reg [15:0] hs_dout = 16'd0;

  reg        mounted_d    = 1'b0;
  reg        loaded_r     = 1'b0;
  reg        changed_r    = 1'b0;
  reg        is_pcd_r     = 1'b0;
  reg        mounting     = 1'b0;
  reg        is_raw       = 1'b0;
  reg        raw_sync     = 1'b0;
  reg        raw_m2       = 1'b0;
  reg        iso_msf_p_r  = 1'b0;
  reg [19:0] iso_cap_r    = 20'd0;
  reg [19:0] leadout_r    = 20'd0;
  reg [ 7:0] tracks_r     = 8'd0;
  reg [ 7:0] first_trk_r  = 8'd1;
  reg [ 7:0] ctrl0_r      = 8'h00;
  reg [ 7:0] lo_m_r       = 8'd0;
  reg [ 5:0] lo_s_r       = 6'd0;
  reg [ 6:0] lo_f_r       = 7'd0;
  reg [ 7:0] lo_mb_r      = 8'd0;
  reg [ 7:0] lo_sb_r      = 8'd0;
  reg [ 7:0] lo_fb_r      = 8'd0;

  reg [26:0] rd_q         = 27'd0;
  reg [ 7:0] rd_r         = 8'd0;
  reg [ 4:0] rd_n         = 5'd0;
  reg        rd_ok        = 1'b0;

  reg [ 2:0] e_st         = 3'd0;
  reg [ 1:0] e_kind       = 2'd0;
  reg [27:0] e_prod_q     = 28'd0;
  reg [19:0] e_pos        = 20'd0;
  reg [ 8:0] e_w0         = 9'd0;
  reg [ 2:0] e_nsec_r     = 3'd1;
  reg        hdr_pend     = 1'b0;
  reg        data_pend_r  = 1'b0;
  reg [31:0] sd_lba_r     = 32'd0;
  reg [ 5:0] sd_blk_cnt_r = 6'd0;
  reg        sd_rd_r      = 1'b0;
  /* verilator lint_on PROCASSINIT */

  always @(posedge clk) begin
    hs_ack  <= sd_ack;
    hs_wr   <= sd_buff_wr;
    hs_addr <= sd_buff_addr;
    hs_dout <= sd_buff_dout;
  end

  assign mount_edge = img_mounted && !mounted_d;
  assign loaded     = loaded_r;
  assign changed    = changed_r;
  assign is_pcd     = is_pcd_r;
  assign iso_msf_pend = iso_msf_p_r;
  assign iso_cap    = iso_cap_r;
  assign totals     = !loaded_r ? 20'd0 : (is_pcd_r ? leadout_r : iso_cap_r);
  assign tracks     = tracks_r;
  assign first_trk  = first_trk_r;
  assign ctrl0      = ctrl0_r;
  assign lo_m       = lo_m_r;
  assign lo_s       = lo_s_r;
  assign lo_f       = lo_f_r;
  assign lo_mb      = lo_mb_r;
  assign lo_sb      = lo_sb_r;
  assign lo_fb      = lo_fb_r;

  assign sd_lba     = sd_lba_r;
  assign sd_blk_cnt = sd_blk_cnt_r;
  assign sd_rd      = sd_rd_r;

  wire        data_cancel = !rst_n || abort_now || mount_edge;
  wire        e_pre_sd    = (e_st == E_CALC) || (e_st == E_SET);
  assign      e_abort_pre = e_pre_sd &&
                            ((e_kind == EK_DATA && data_cancel) ||
                             (e_kind == EK_HDR && mount_edge) ||
                             (AUDIO_EN && e_kind == EK_AUDIO && cdda_flush));
  assign      e_done           = (e_st == E_STREAM) && !hs_ack;
  assign      e_data_done      = e_done && (e_kind == EK_DATA);
  assign      e_audio_done     = e_done && (e_kind == EK_AUDIO);
  wire        hdr_done         = e_done && (e_kind == EK_HDR);
  assign      e_idle           = (e_st == E_IDLE);
  assign      e_non_audio_busy = (e_st != E_IDLE) && (e_kind != EK_AUDIO);
  assign      audio_in_flight  = (e_st != E_IDLE) && (e_kind == EK_AUDIO);
  assign      xfer             = (e_st != E_IDLE) && (e_kind == EK_DATA);
  assign      data_pend        = data_pend_r;
  assign      fetch_abort_mnt  = mount_edge && (data_pend_r || (e_pre_sd && (e_kind == EK_DATA)));
  assign      e_nsec           = e_nsec_r;

  wire [13:0] e_rel_s = {1'b0, hs_addr} - {5'd0, e_w0};
  wire [12:0] e_rel   = e_rel_s[12:0];
  wire [ 9:0] e_n8    = (e_kind != EK_AUDIO) ? 10'd128 : (e_nsec_r == 3'd4) ? 10'd588 : 10'd147;
  wire        e_word  = (e_st == E_STREAM) && hs_ack && hs_wr &&
                        !e_rel_s[13] && (e_rel[12:3] < e_n8);

  assign buf_stream_we      = e_word && (e_kind != EK_AUDIO);
  assign buf_stream_addr    = {(e_kind == EK_HDR), e_rel[9:0]};
  assign buf_stream_data    = hs_dout;
  assign audio_stream_start = (e_st == E_SET) && !e_abort_pre;
  assign audio_word_valid   = AUDIO_EN && e_word && (e_kind == EK_AUDIO);
  assign audio_word_data    = hs_dout;

  // Raw-2352 exact-multiple check: divide img_size / 16 by 147 (2352 = 16 * 147).
  wire [8:0] rd_t = {rd_r, rd_q[26]};
  // Remainder bit 9 is borrow; bit 8 is unused once rd_ge selects rd_dif[7:0].
  /* verilator lint_off UNUSEDSIGNAL */
  wire [9:0] rd_dif = {1'b0, rd_t} - 10'd147;
  /* verilator lint_on UNUSEDSIGNAL */
  wire       rd_ge       = !rd_dif[9];
  wire       raw_size_ok = rd_ok && (rd_n == 5'd0) && (rd_r == 8'd0);

  wire [31:0] e_l       = {12'd0, e_pos};
  wire [31:0] e_off_add = is_raw ? (raw_m2 ? 32'd24 : 32'd16)
                                 : ((e_kind == EK_DATA) ? 32'd2368 : 32'd2352);
  wire        e_big     = is_pcd_r || is_raw;
  wire [31:0] e_off_s   = (e_big ? {e_prod_q, 4'd0} : (e_l << 11)) + (e_big ? e_off_add : 32'd0);
  // Used only by the simulation-only E_SET cross-check below.
  /* verilator lint_off UNUSEDSIGNAL */
  wire [31:0] e_off     = !(is_pcd_r || is_raw) ? (e_l << 11) : (e_l * 32'd2352 + e_off_add);
  /* verilator lint_on UNUSEDSIGNAL */

  // (offset in the block + length - 1) / 512, for 2048, 9408 and 2352 bytes.
  wire       e_len4 = (e_nsec_r == 3'd4);
  wire [5:0] e_blk  = (e_kind != EK_AUDIO) ? 6'd3 : e_len4 ? 6'd18 : 6'd4;
  // Only carry bit 9 is consumed.
  /* verilator lint_off UNUSEDSIGNAL */
  wire [9:0] e_blk_c = {1'b0, e_off_s[8:0]} + ((e_kind != EK_AUDIO) ? 10'd511 : e_len4 ? 10'd191 : 10'd303);
  /* verilator lint_on UNUSEDSIGNAL */

  wire e_take_data = (e_st == E_IDLE) && data_pend_r && !hdr_pend && !data_cancel;

  always @(posedge clk) begin
    mounted_d <= img_mounted;

    if (mount_edge) begin
      rd_q  <= img_size[30:4];
      rd_r  <= 8'd0;
      rd_n  <= 5'd27;
      rd_ok <= !(|img_size[63:31]) && (img_size[3:0] == 4'd0);
    end else if (rd_n != 5'd0) begin
      rd_r <= rd_ge ? rd_dif[7:0] : rd_t[7:0];
      rd_q <= {rd_q[25:0], rd_ge};
      rd_n <= rd_n - 5'd1;
    end

    if (mount_edge) begin
      loaded_r    <= 1'b0;
      changed_r   <= 1'b0;
      iso_msf_p_r <= 1'b0;
      is_raw      <= 1'b0;
      hdr_pend    <= (img_size >= 64'd2048);
      mounting    <= (img_size >= 64'd2048);
      iso_cap_r   <= (|img_size[63:31]) ? 20'hFFFFF : img_size[30:11];
    end else if (hdr_done && !hdr_pend && mounting) begin
      if (is_pcd_r) begin
        loaded_r  <= 1'b1;
        changed_r <= 1'b1;
        mounting  <= 1'b0;
      end else begin
        iso_msf_p_r <= 1'b1;
        if (raw_sync && raw_size_ok) begin
          is_raw    <= 1'b1;
          iso_cap_r <= rd_q[19:0];
        end
      end
    end else begin
      if (cv_start_iso) iso_msf_p_r <= 1'b0;
      if (mounting && cv_done_mount && !hdr_pend &&
          !(e_st != E_IDLE && e_kind == EK_HDR)) begin
        lo_m_r      <= cv_m;
        lo_s_r      <= cv_s;
        lo_f_r      <= cv_f;
        lo_mb_r     <= cv_mb;
        lo_sb_r     <= cv_sb;
        lo_fb_r     <= cv_fb;
        tracks_r    <= 8'd1;
        first_trk_r <= 8'd1;
        ctrl0_r     <= 8'h14;
        loaded_r    <= 1'b1;
        changed_r   <= 1'b1;
        mounting    <= 1'b0;
      end else if (clr_changed) begin
        changed_r <= 1'b0;
      end
    end

    case (e_st)
      E_IDLE: begin
        if (hdr_pend && !mount_edge && !hdr_hold) begin
          hdr_pend <= 1'b0;
          e_kind   <= EK_HDR;
          e_st     <= E_CALC;
          is_pcd_r <= 1'b0;
        end else if (e_take_data) begin
          e_kind <= EK_DATA;
          e_pos  <= rd_lba;
          e_st   <= E_CALC;
        end else if (AUDIO_EN && audio_req && !hdr_pend && !data_pend_r && is_pcd_r) begin
          e_kind   <= EK_AUDIO;
          e_pos    <= audio_pos;
          e_st     <= E_CALC;
          e_nsec_r <= audio_fetch4 ? 3'd4 : 3'd1;
        end
      end
      E_CALC: begin
        if (e_abort_pre) e_st <= E_IDLE;
        else begin
          e_prod_q <= e_pos * 8'd147;
          e_st     <= E_SET;
        end
      end
      E_SET: begin
        if (e_abort_pre) e_st <= E_IDLE;
        else begin
          e_st    <= E_WAIT;
          sd_rd_r <= 1'b1;
          if (e_kind == EK_HDR) begin
            sd_lba_r     <= 32'd0;
            sd_blk_cnt_r <= 6'd3;
            e_w0         <= 9'd0;
          end else begin
            sd_lba_r     <= {9'd0, e_off_s[31:9]};
            sd_blk_cnt_r <= e_blk + {5'd0, e_blk_c[9]};
            e_w0         <= {1'b0, e_off_s[8:1]};
          end
        end
      end
      E_WAIT:   if (hs_ack)  begin sd_rd_r <= 1'b0; e_st <= E_STREAM; end
      E_STREAM: if (!hs_ack) e_st <= E_IDLE;
      default:  e_st <= E_IDLE;
    endcase

    if (data_cancel)      data_pend_r <= 1'b0;
    else if (fetch_req)   data_pend_r <= 1'b1;
    else if (e_take_data) data_pend_r <= 1'b0;

    if (e_word && e_kind == EK_HDR) begin
      case (e_rel[9:0])
        10'd0: begin
          is_pcd_r <= (hs_dout == 16'h4350);
          raw_sync <= (hs_dout == 16'hFF00);
        end
        10'd1: begin
          is_pcd_r <= is_pcd_r && (hs_dout == 16'h3839);
          raw_sync <= raw_sync && (hs_dout == 16'hFFFF);
        end
        10'd2: begin
          is_pcd_r <= is_pcd_r && (hs_dout == 16'h4443);
          raw_sync <= raw_sync && (hs_dout == 16'hFFFF);
        end
        10'd3: begin
          is_pcd_r <= is_pcd_r && (hs_dout == 16'h3130);
          raw_sync <= raw_sync && (hs_dout == 16'hFFFF);
        end
        10'd4: begin
          // NP2kai keeps at most 99 tracks (diskimage/cd/cdd_cue.c).
          if (is_pcd_r) begin
            tracks_r    <= (hs_dout[7:0] > 8'd99) ? 8'd99 : hs_dout[7:0];
            first_trk_r <= hs_dout[15:8];
          end
          raw_sync <= raw_sync && (hs_dout == 16'hFFFF);
        end
        10'd5: raw_sync <= raw_sync && (hs_dout == 16'h00FF);
        10'd6: if (is_pcd_r) leadout_r[15:0] <= hs_dout;
        10'd7: begin
          if (is_pcd_r) leadout_r[19:16] <= hs_dout[3:0];
          raw_sync <= raw_sync && (hs_dout[15:8] == 8'h01 || hs_dout[15:8] == 8'h02);
          raw_m2   <= (hs_dout[15:8] == 8'h02);
        end
        10'd8: if (is_pcd_r) ctrl0_r <= hs_dout[7:0];
        default: ;
      endcase
    end
  end

  // synthesis translate_off
  always @(posedge clk)
    if (sd_rd) begin
      if (sd_lba >= 32'h0080_0000)
        $fatal(1, "pc9821_atapi_hps %m: sd_lba %08h >= 2^23", sd_lba);
      if (sd_blk_cnt > 6'd19)
        $fatal(1, "pc9821_atapi_hps %m: sd_blk_cnt %0d > 19", sd_blk_cnt);
    end
  always @(posedge clk)
    if (e_st == E_SET && !e_abort_pre && e_kind != EK_HDR) begin
      if (!(e_pos < totals) || (e_kind == EK_AUDIO && ({1'b0, e_pos} + {18'd0, e_nsec_r}) > {1'b0, totals}))
        $fatal(1, "pc9821_atapi_hps %m: fetch of sector %0d (x%0d, kind %0d) outside the disc (totals %0d)",
               e_pos, e_nsec_r, e_kind, totals);
      if (e_kind == EK_AUDIO && e_nsec_r != 3'd1 && e_nsec_r != 3'd4)
        $fatal(1, "pc9821_atapi_hps %m: audio fetch of %0d sectors", e_nsec_r);
    end
  always @(posedge clk)
    if (e_st == E_SET && e_off_s != e_off)
      $fatal(1, "pc9821_atapi_hps %m: E_SET's offset %08h differs from the live %08h", e_off_s, e_off);
  reg        dp_chk_q;
  reg [19:0] rd_lba_q;
  initial begin
    dp_chk_q = 1'b0;
    rd_lba_q = 20'd0;
  end
  always @(posedge clk) begin
    if (data_cancel) begin
      dp_chk_q <= 1'b0;
    end else begin
      if (fetch_req && data_pend_r && !e_take_data)
        $fatal(1, "pc9821_atapi_hps %m: fetch_req overflow while data_pend is already high");
      if (dp_chk_q && data_pend_r && (rd_lba != rd_lba_q))
        $fatal(1, "pc9821_atapi_hps %m: rd_lba changed while data_pend high (%05h -> %05h)",
               rd_lba_q, rd_lba);
      dp_chk_q <= data_pend_r && !e_take_data;
      rd_lba_q <= rd_lba;
    end
  end
  // synthesis translate_on
endmodule

`default_nettype wire
