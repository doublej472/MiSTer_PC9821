// CD-DA playback controller and 16-to-32-bit stereo sample packer for pc9821_atapi.
// References: NP2kai cbus/atapicmd.c (playaudio, pauseresume, stop_daplay, readsubch) and
// cbus/ideio.c (playdevaudio, ideio_reset / devinit daflag = 0x15).
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain; `AUDIO_EN=0` disables CD-DA playback and ties audio outputs idle.
//    - Active-low synchronous `rst_n` resets playback state to `DA_NONE` (0x15), clears `da_ahead`,
//      `dalength`, `daplaypos`, `da_lead`, and drives `cdda_flush` level-high for the full duration of
//      `!rst_n` when `AUDIO_EN=1` (while latching `da_stale` if an audio fetch is already in `E_WAIT`/
//      `E_STREAM` so trailing words are discarded).
// 2. Handshake:
//    - Command execution (`exec_pkt`, `cdb0[7:0]`, `cdb8_0`, `tur_change`, `cdb_in_range`, `cdb_lba_lo`,
//      `cdb_len78`, `msf_pos_q`, `msf_len_q`): 1-cycle `exec_pkt` strobe updates player state for
//      TUR-on-change (0x00), STOP (0x1B), SEEK (0x2B), PLAY(10) (0x45), PLAY MSF (0x47), PAUSE/RESUME (0x4B).
//    - Media & engine status (`mount_edge`, `loaded`, `is_pcd`, `totals[19:0]`, `e_idle`, `audio_in_flight`,
//      `e_done`, `e_audio_done`, `e_abort_pre`, `e_nsec[2:0]`): 1-cycle event strobes (`mount_edge`,
//      `e_done`, `e_audio_done`, `e_abort_pre`) and synchronous levels (`loaded`, `is_pcd`, `totals`,
//      `e_idle`, `audio_in_flight`, `e_nsec` = 1 or 4 sectors in the active audio fetch).
//    - Stream input (`audio_stream_start`, `audio_word_valid`, `audio_word_data[15:0]`): 1-cycle
//      `audio_stream_start` resets word packing; `audio_word_valid` packs pairs of 16-bit PCM words into
//      `{R, L}` 32-bit `cdda_data` with 1-cycle `cdda_wr` strobes (suppressed when stale or `AUDIO_EN=0`).
//    - CD-DA ring interface (`cdda_req`, `cdda_req4`, `cdda_played`, `cdda_flush`, `cdda_wr`, `cdda_data`):
//      `cdda_req`/`cdda_req4` are level ring-space requests (>=1 / >=4 sectors free); `cdda_played` is a
//      1-cycle sector-played pulse; `cdda_flush` is combinational (1-cycle pulse on stop/pause/seek/mount,
//      held level-high throughout `!rst_n` when `AUDIO_EN=1`); `cdda_wr` is a 1-cycle stereo-sample strobe.
//    - Player & fetch-request outputs (`daflag[2:0]`, `daplaypos[19:0]`, `dacurpos[19:0]`, `dalength[19:0]`,
//      `da_lead_now`, `audio_want`, `audio_fetch4`): synchronous levels (`da_lead_now` flags a buffered
//      sector ahead of `daplaypos` for SUB-CHANNEL; `audio_want` requests an `EK_AUDIO` fetch; `audio_fetch4`
//      qualifies a 4-sector burst when ring space, `dalength`, and disc bounds allow).
// 3. Latency & Mode Asymmetry:
//    - Coincident `e_audio_done` (+1/+4 sectors), `cdda_played` (-1 sector), and `mount_stop`/`pause_now`
//      are merged in a single cycle (R4) so `da_ahead`, `daplaypos`, `dalength`, and `da_lead` stay exact.
//    - RESUME refetches from the start of the paused sector (`da_ahead` resets to 0 on pause).
// 4. Packing & Valid Ranges:
//    - `daflag[2:0]`: `DA_PLAY=1` (0x11), `DA_PAUSE=2` (0x12), `DA_DONE=3` (0x13), `DA_ERR=4` (0x14),
//      `DA_NONE=5` (0x15).
//    - `da_ahead` is a signed 6-bit offset in [-8, 24] (sim-only `$fatal`); `dacurpos` never wraps 20 bits.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_atapi_cdda #(
    parameter AUDIO_EN = 1'b1
) (
    input  wire        clk,
    input  wire        rst_n,

    // Unused when AUDIO_EN=0.
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        exec_pkt,
    input  wire [ 7:0] cdb0,
    input  wire        cdb8_0,
    input  wire        tur_change,
    input  wire        cdb_in_range,
    input  wire [19:0] cdb_lba_lo,
    input  wire [15:0] cdb_len78,
    input  wire [19:0] msf_pos_q,
    input  wire [19:0] msf_len_q,

    input  wire        mount_edge,
    input  wire        loaded,
    input  wire        is_pcd,
    input  wire [19:0] totals,
    input  wire        e_idle,
    input  wire        audio_in_flight,
    input  wire        e_done,
    input  wire        e_audio_done,
    input  wire        e_abort_pre,
    input  wire [ 2:0] e_nsec,
    input  wire        audio_stream_start,
    input  wire        audio_word_valid,
    input  wire [15:0] audio_word_data,

    input  wire        cdda_req,
    input  wire        cdda_req4,
    input  wire        cdda_played,
    /* verilator lint_on UNUSEDSIGNAL */
    output wire        cdda_flush,
    output wire        cdda_wr,
    output wire [31:0] cdda_data,

    output wire [ 2:0] daflag,
    output wire [19:0] daplaypos,
    output wire [19:0] dacurpos,
    output wire [19:0] dalength,
    output wire        da_lead_now,
    output wire        audio_want,
    output wire        audio_fetch4
);
  localparam [2:0] DA_PLAY = 3'd1, DA_PAUSE = 3'd2, DA_DONE = 3'd3, DA_ERR = 3'd4,
                   DA_NONE = 3'd5;

  // Power-up initializers keep cycle-0 outputs deterministic without output-port inits.
  /* verilator lint_off PROCASSINIT */
  reg [ 2:0]       daflag_r    = 3'd5;
  reg signed [5:0] da_ahead    = 6'sd0;
  reg [19:0]       dalength_r  = 20'd0;
  reg [19:0]       daplaypos_r = 20'd0;
  reg              da_lead     = 1'b0;
  reg              da_stale    = 1'b0;
  reg              e_odd       = 1'b0;
  reg              cdda_wr_r   = 1'b0;
  reg [31:0]       cdda_data_r = 32'd0;
  /* verilator lint_on PROCASSINIT */

  assign daflag    = daflag_r;
  assign daplaypos = daplaypos_r;
  assign dacurpos  = daplaypos_r + {{14{da_ahead[5]}}, da_ahead};
  assign dalength  = dalength_r;
  assign cdda_wr   = cdda_wr_r;
  assign cdda_data = cdda_data_r;

  wire player_pos_cmd  = AUDIO_EN && exec_pkt &&
                         (tur_change || cdb0 == 8'h1B || cdb0 == 8'h2B ||
                          cdb0 == 8'h45 || cdb0 == 8'h47);
  // A mount stops a play with 0x14 and keeps the position (NP2kai cbus/ideio.c:1720 `drv->daflag = 0x14`).
  // A paused play is not stopped (atapicmd.c:1532), so RESUME continues on the new disc.
  wire mount_stop      = AUDIO_EN && mount_edge;
  wire reset_stop      = AUDIO_EN && !rst_n;
  wire player_flag_cmd = player_pos_cmd || mount_stop || reset_stop ||
                         (AUDIO_EN && exec_pkt && cdb0 == 8'h4B);
  wire pause_now       = AUDIO_EN && exec_pkt && cdb0 == 8'h4B &&
                         !cdb8_0 && daflag_r == DA_PLAY;
  assign cdda_flush    = player_pos_cmd || pause_now || mount_stop || reset_stop;

  assign da_lead_now   = (daflag_r == DA_PLAY) ? (da_ahead != 6'sd0)
                       : ((daflag_r == DA_PAUSE || daflag_r == DA_ERR) && da_lead);
  wire audio_stale_now = da_stale || (cdda_flush && audio_in_flight);
  // A sector completing on a mount/pause cycle still counts as played (NP2kai; tb_pc9821_atapi C26).
  wire audio_adv       = e_audio_done && !da_stale;
  wire [19:0] play_next = daplaypos_r + {19'd0, cdda_played};
  wire [ 2:0] adv_n3    = audio_adv ? e_nsec : 3'd0;
  wire signed [5:0] ahead_next = da_ahead + $signed({3'd0, adv_n3}) - $signed({5'd0, cdda_played});
  wire        stop_lead = (ahead_next != 6'sd0);
  wire        len_stop  = mount_stop || pause_now;
  wire [ 6:0] len_delta = len_stop ? ({da_ahead[5], da_ahead} - {6'd0, cdda_played})
                                   : (7'd0 - {4'd0, adv_n3});
  wire [19:0] len_n     = dalength_r + {{13{len_delta[6]}}, len_delta};

  wire [20:0] cur_rel   = {1'b0, dacurpos} - {1'b0, totals};
  wire        cur_in    = cur_rel[20];
  assign audio_fetch4   = cdda_req4 && (dalength_r >= 20'd4) && !(&cur_rel[19:2] && |cur_rel[1:0]);
  assign audio_want     = AUDIO_EN && (daflag_r == DA_PLAY) && !player_flag_cmd &&
                          cdda_req && (dalength_r != 20'd0) && cur_in;

  always @(posedge clk) begin
    cdda_wr_r <= 1'b0;

    if (AUDIO_EN) begin
      if (reset_stop) begin
        // NP2kai ideio_reset.
        daflag_r    <= DA_NONE;
        da_ahead    <= 6'sd0;
        dalength_r  <= 20'd0;
        daplaypos_r <= 20'd0;
        da_lead     <= 1'b0;
      end else if (player_pos_cmd && !mount_stop) begin
        da_ahead <= 6'sd0;
        da_lead  <= 1'b0;
        if (tur_change || cdb0 == 8'h1B) begin
          daflag_r    <= DA_DONE;
          dalength_r  <= 20'd0;
          daplaypos_r <= 20'd0;
        end else if (cdb0 == 8'h2B) begin
          daflag_r    <= DA_DONE;
          dalength_r  <= 20'd0;
          daplaypos_r <= cdb_in_range ? cdb_lba_lo : 20'd0;
        end else if (cdb0 == 8'h45) begin
          // MMC's length field; NP2kai shifts cdb[7] by 16, a typo.
          daflag_r    <= DA_PLAY;
          dalength_r  <= {4'd0, cdb_len78};
          daplaypos_r <= cdb_lba_lo;
        end else begin
          daflag_r    <= DA_PLAY;
          daplaypos_r <= msf_pos_q;
          dalength_r  <= msf_len_q;
        end
      end else if (!mount_stop || (daflag_r == DA_PLAY)) begin
        daplaypos_r <= play_next;
        dalength_r  <= len_n;
        da_ahead    <= (mount_stop || pause_now) ? 6'sd0 : ahead_next;
        if (mount_stop) begin
          daflag_r <= DA_ERR;
          da_lead  <= stop_lead;
        end else if (player_flag_cmd) begin
          if (cdb8_0) begin
            if (daflag_r == DA_PAUSE) daflag_r <= DA_PLAY;
          end else if (daflag_r == DA_PLAY) begin
            daflag_r <= DA_PAUSE;
          end
          if (pause_now) da_lead <= stop_lead;
        end else if (e_idle && (daflag_r == DA_PLAY) &&
                     (((dalength_r == 20'd0 || !cur_in) && (da_ahead <= 6'sd0)) ||
                      !is_pcd || !loaded)) begin
          // No medium is 0x14, not 0x13 (ideio.c playdevaudio).
          daflag_r <= loaded ? DA_DONE : DA_ERR;
        end
      end

      da_stale <= (cdda_flush && audio_in_flight && !e_done && !e_abort_pre) ||
                  (da_stale && !e_audio_done);

      if (audio_stream_start) begin
        e_odd <= 1'b0;
      end else if (audio_word_valid) begin
        e_odd <= !e_odd;
        if (!e_odd) cdda_data_r[15:0] <= audio_word_data;
        else begin
          cdda_wr_r          <= !audio_stale_now;
          cdda_data_r[31:16] <= audio_word_data;
        end
      end
    end
  end

  // synthesis translate_off
  always @(posedge clk)
    if (AUDIO_EN && ((da_ahead > 6'sd24) || (da_ahead < -6'sd8)))
      $fatal(1, "pc9821_atapi_cdda %m: da_ahead out of range (%0d)", da_ahead);
  always @(posedge clk)
    if (AUDIO_EN && !da_ahead[5] && (({1'b0, daplaypos_r} + {15'd0, da_ahead[4:0]}) >= 21'h10_0000))
      $fatal(1, "pc9821_atapi_cdda %m: dacurpos wrapped 20 bits (daplaypos=%05h da_ahead=%0d)",
             daplaypos_r, da_ahead);
  always @(posedge clk)
    if (AUDIO_EN && cdda_played && !cdda_flush && is_pcd &&
        daplaypos_r >= dacurpos + (audio_in_flight ? {17'd0, e_nsec} : 20'd0))
      $fatal(1, "pc9821_atapi_cdda %m: CDDA_PLAYED for a sector never fetched (played %0d, fetched %0d)",
             daplaypos_r, dacurpos);
  // synthesis translate_on
endmodule

`default_nettype wire
