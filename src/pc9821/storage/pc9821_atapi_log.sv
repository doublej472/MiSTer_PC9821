// Debug ring-buffer logger for pc9821_atapi (only instantiated when LOG_EN=1).
// Record decoder: tools/debug/decode_cdlog.py.
//
// Port-group contract:
// 1. Clock/Reset & Parameters:
//    - Single synchronous `clk` domain; `SYS_CLOCK_HZ >= 1000` (default `0`, enforced at elaboration so
//      `MS_DIV = SYS_CLOCK_HZ / 1000 >= 1` and `MS_DIV - 1` cannot underflow); `AUDIO_EN` gates CD-DA
//      playback event logging.
//    - Active-low synchronous `rst_n` resets millisecond counter (`lg_div`, `lg_ms`), serializer (`busy`,
//      `wp`, `rp`, `qv`), pending flags (`p_*`), drop counter (`lost`), and data checksums, while rising
//      `rst_n` arms `p_alive` via `ev_alive` to emit the `0x0A` ALIVE record.
// 2. Handshake:
//    - Event strobes (`ev_cmd`, `ev_cdb`, `ev_ctl`, `ev_mnt`, `data_rd_hi`, `e_audio_done`) are 1-cycle
//      strobes; state taps (`st`, `loaded`, `daflag`, etc.) are observed every cycle.
//    - Derived events:
//      - `ev_end`: triggers on `st` transition (`st != lg_st_d`) into `S_IDLE` (`3'd0`) or `S_DATA` (`3'd6`),
//        or 1 cycle after `ev_cmd` (`lg_cmd_d`) while `st == S_IDLE && lg_st_d == S_IDLE` (instant command
//        completing in `S_IDLE`); emits type `3` (DATA) when `st == S_DATA`, else type `4` (DONE).
//      - `ev_rdy`: rising edge of `loaded` (`loaded && !lg_loaded_d`); emits type `6` (RDY).
//      - `ev_play`: when `AUDIO_EN != 0`, triggers on `daflag != lg_daflag_d` OR on `e_audio_done` when
//        `({1'b0, dacurpos[3:0]} + {2'd0, e_nsec}) >= 5'd16` (16-sector audio progress boundary); emits type
//        `11` (PLAY).
//      - `ev_alive`: rising edge of `rst_n` (`rst_n && !lg_rst_d`), plus power-up `p_alive = 1`; emits type
//        `10` (ALIVE).
//    - Data checksums (`data_rd_hi`, `buf_q[15:0]`): `ev_cmd` clears 16-bit `d_sum`, `d_xor`, and `d_n` to 0;
//      each `data_rd_hi` (when `!ev_cmd`) updates `d_sum <= d_sum + buf_q` (mod 2^16), `d_xor <= d_xor ^ buf_q`,
//      and `d_n <= d_n + 16'd1`. `ev_end` snapshots taskfile fields and `d_sum`/`d_xor`/`d_n` so a subsequent
//      `ev_cmd` never corrupts a pending or in-flight DONE record.
//    - Output byte stream (`log_byte[7:0]`, `log_we`, `log_accept`): valid/accept handshake backed by a
//      2048-byte M10K ring (`ring[0:2047]`). `log_byte` holds while `log_we = 1` until `log_accept = 1`.
// 3. Latency & Mode Asymmetry:
//    - Priority when idle with ring room (`used = wp - rp < 12'd2000`, leaving 48 bytes headroom for the
//      18-byte max record): ALIVE(10) > CTL(7) > CMD(1) > CDB(2) > DATA(3)/DONE(4) > MNT(5) > RDY(6) >
//      PLAY(11) > LOST(9).
//    - At record `start`, the 16-bit millisecond timestamp `r_t <= lg_ms` (period `MS_DIV = SYS_CLOCK_HZ / 1000`
//      cycles) and full record payload (`r_pay`) are snapshotted atomically so live input changes or new events
//      arriving during the 5..18-cycle serialization never tear the in-flight record.
//    - Output stage (`q`/`qv`) reloads from `ring` only on cycles with `!qv && rp != wp`, capping sustained
//      output drain throughput to 1 byte per 2 `clk` cycles even with `log_accept` held high.
//    - When `!room` or an event collides with an unstarted `p_cmd`/`p_cdb`/`p_end`, drops accumulate in
//      saturating 8-bit `lost` (max `0xFF`, cleared atomically when a type-9 LOST record starts).
// 4. Packing & Valid Ranges:
//    - All records start with `{0xA5, type[7:0], ms[15:8], ms[7:0]}` followed by type-specific payload
//      (lengths: type 1=8, 2=16, 3=12, 4=18, 5/6=9, 11=12, 7/9/10=5 bytes).
//    - Type 4 (DONE) bytes 12..17 pack `{d_sum[15:8], d_sum[7:0], d_xor[15:8], d_xor[7:0], d_n[15:8], d_n[7:0]}`.
//    - `cdb_flat[95:0]` packs `{cdb[11], ..., cdb[0]}` little-endian by byte index.
//    - `st[2:0]` follows `pc9821_atapi`'s FSM encoding: `3'd0 = S_IDLE`, `3'd6 = S_DATA` (other values
//      denote active non-data states; transitions into `S_IDLE`/`S_DATA` trigger `ev_end`).
//    - `daflag[2:0]` follows `pc9821_atapi_cdda`'s encoding (`1 = DA_PLAY` / `0x11`, `2 = DA_PAUSE` /
//      `0x12`, `3 = DA_DONE` / `0x13`, `4 = DA_ERR` / `0x14`, `5 = DA_NONE` / `0x15`), logged as
//      `{5'h02, daflag}` in type-11 PLAY records.

`timescale 1ns / 1ps
`default_nettype none

module pc9821_atapi_log #(
    parameter integer SYS_CLOCK_HZ = 0,
    parameter         AUDIO_EN     = 1'b1
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        ev_cmd,
    input  wire        ev_cdb,
    input  wire        ev_ctl,
    input  wire        ev_mnt,
    input  wire        data_rd_hi,
    input  wire [15:0] buf_q,
    input  wire [ 7:0] io_din,
    input  wire [ 2:0] st,
    input  wire        loaded,
    input  wire        is_pcd,
    input  wire [ 7:0] tracks,
    input  wire [19:0] totals,
    input  wire [39:0] img_size_lo,
    input  wire [ 7:0] status,
    input  wire [ 7:0] error,
    input  wire [ 7:0] sc,
    input  wire [15:0] cy,
    input  wire [ 7:0] drhd,
    input  wire        dev1,
    input  wire [ 3:0] sk,
    input  wire [15:0] asc,
    input  wire [95:0] cdb_flat,
    input  wire [ 2:0] daflag,
    input  wire [19:0] dacurpos,
    input  wire [19:0] dalength,
    input  wire        e_idle,
    // Unused when AUDIO_EN=0.
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        e_audio_done,
    input  wire [ 2:0] e_nsec,
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        cdda_req,

    output wire [ 7:0] log_byte,
    output wire        log_we,
    input  wire        log_accept
);
  // Matches pc9821_atapi's internal FSM state encoding (0 = S_IDLE, 6 = S_DATA).
  localparam [2:0] S_IDLE = 3'd0, S_DATA = 3'd6;
  localparam integer SYS_CLOCK_MIN_HZ = 1000;
  localparam bit     BAD_SYSCLK       = (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ);

  generate
    if (BAD_SYSCLK) begin : g_bad_sysclk
      pc9821_atapi_log_requires_sys_clock_hz_ge_1000 bad_sysclk ();
    end
  endgenerate
  localparam integer MS_DIV = BAD_SYSCLK ? 1 : (SYS_CLOCK_HZ / 1000);

  // synthesis translate_off
  initial begin
    if (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ)
      $fatal(1, "pc9821_atapi_log %m: SYS_CLOCK_HZ=%0d < 1000", SYS_CLOCK_HZ);
  end
  // synthesis translate_on

  // Power-up initializers keep cycle-0 outputs deterministic without output-port inits.
  /* verilator lint_off PROCASSINIT */
  reg [31:0] lg_div      = 32'd0;
  reg [15:0] lg_ms       = 16'd0;
  reg [ 2:0] lg_st_d     = 3'd0;
  reg        lg_loaded_d = 1'b0;
  reg        lg_rst_d    = 1'b0;
  reg        lg_cmd_d    = 1'b0;
  reg [ 2:0] lg_daflag_d = 3'd0;
  /* verilator lint_on PROCASSINIT */

  always @(posedge clk) begin
    if (!rst_n) begin
      lg_div <= 32'd0;
      lg_ms  <= 16'd0;
    end else if (lg_div == MS_DIV - 1) begin
      lg_div <= 32'd0;
      lg_ms  <= lg_ms + 16'd1;
    end else begin
      lg_div <= lg_div + 32'd1;
    end
  end

  always @(posedge clk) begin
    lg_st_d     <= st;
    lg_loaded_d <= loaded;
    lg_rst_d    <= rst_n;
  end
  always @(posedge clk) lg_cmd_d <= ev_cmd;
  always @(posedge clk) lg_daflag_d <= daflag;

  wire ev_end   = ((st != lg_st_d) && (st == S_IDLE || st == S_DATA)) ||
                  (lg_cmd_d && st == S_IDLE && lg_st_d == S_IDLE);
  wire ev_rdy   = loaded && !lg_loaded_d;
  wire ev_play  = AUDIO_EN && ((daflag != lg_daflag_d) ||
                  (e_audio_done && ({1'b0, dacurpos[3:0]} + {2'd0, e_nsec}) >= 5'd16));
  wire ev_alive = rst_n && !lg_rst_d;

  // Power-up initializers keep cycle-0 outputs deterministic without output-port inits.
  /* verilator lint_off PROCASSINIT */
  reg         p_cmd = 1'b0, p_cdb = 1'b0, p_end = 1'b0, p_mnt = 1'b0;
  reg         p_rdy = 1'b0, p_ctl = 1'b0, p_play = 1'b0, p_alive = 1'b1;
  reg [  7:0] l_cmd = 8'd0, l_cmd_st = 8'd0, l_cmd_drhd = 8'd0, l_ctl = 8'd0;
  reg         l_cmd_dev1 = 1'b0;
  reg         l_end_data = 1'b0;
  reg [  7:0] l_end_status = 8'd0, l_end_error = 8'd0, l_end_sc = 8'd0;
  reg [ 15:0] l_end_cy = 16'd0, l_end_asc = 16'd0;
  reg [  3:0] l_end_sk = 4'd0;
  reg [ 15:0] l_end_sum = 16'd0, l_end_xor = 16'd0, l_end_n = 16'd0;
  reg [  7:0] lost = 8'd0;
  reg [ 15:0] d_sum = 16'd0, d_xor = 16'd0, d_n = 16'd0;
  reg         busy = 1'b0;
  reg [  3:0] r_type = 4'd0;
  reg [  4:0] r_i = 5'd0, r_len = 5'd0;
  reg [ 15:0] r_t = 16'd0;
  reg [111:0] r_pay = 112'd0;
  (* ramstyle = "M10K" *) reg [7:0] ring [0:2047];
  reg [ 11:0] wp = 12'd0, rp = 12'd0;
  reg [  7:0] q  = 8'd0;
  reg         qv = 1'b0;
  /* verilator lint_on PROCASSINIT */

  wire [11:0] used = wp - rp;
  wire        room = used < 12'd2000;

  function automatic [4:0] plen(input [3:0] t);
    case (t)
      4'd1:       plen = 5'd8;
      4'd2:       plen = 5'd16;
      4'd3:       plen = 5'd12;
      4'd4:       plen = 5'd18;
      4'd5, 4'd6: plen = 5'd9;
      4'd11:      plen = 5'd12;
      default:    plen = 5'd5;
    endcase
  endfunction

  reg [7:0] r_byte;
  always @* begin
    case (r_i)
      5'd0:    r_byte = 8'hA5;
      5'd1:    r_byte = {4'd0, r_type};
      5'd2:    r_byte = r_t[15:8];
      5'd3:    r_byte = r_t[7:0];
      default: r_byte = r_pay[7:0];
    endcase
  end

  wire       any_p     = p_alive | p_cmd | p_cdb | p_end | p_mnt | p_rdy | p_ctl | p_play | (lost != 8'd0);
  wire [3:0] nxt       = p_alive ? 4'd10 : p_ctl ? 4'd7 : p_cmd ? 4'd1 : p_cdb ? 4'd2 :
                         p_end ? (l_end_data ? 4'd3 : 4'd4) : p_mnt ? 4'd5 : p_rdy ? 4'd6 : p_play ? 4'd11 : 4'd9;
  wire       start     = !busy && any_p && room;
  wire       done_rec  = busy && (r_i == r_len - 5'd1);
  wire       drop_room = !start && !busy && any_p && !room && (p_cmd | p_cdb | p_end);
  wire       drop_cmd  = drop_room && p_cmd && !ev_cmd;
  wire       drop_cdb  = drop_room && !p_cmd && p_cdb && !ev_cdb;
  wire       drop_end  = drop_room && !p_cmd && !p_cdb && p_end && !ev_end;
  // R4: an event coinciding with start consuming that same pending flag does not drop.
  wire       col_cmd   = ev_cmd && p_cmd && !(start && (nxt == 4'd1));
  wire       col_cdb   = ev_cdb && p_cdb && !(start && (nxt == 4'd2));
  wire       col_end   = ev_end && p_end && !(start && ((nxt == 4'd3) || (nxt == 4'd4)));
  wire [2:0] n_drop    = {2'd0, col_cmd} + {2'd0, col_cdb} +
                         {2'd0, col_end} + {2'd0, drop_cmd || drop_cdb || drop_end};
  wire [8:0] lost_base = (start && (nxt == 4'd9)) ? 9'd0 : {1'b0, lost};
  wire [8:0] lost_sum  = lost_base + {6'd0, n_drop};

  always @(posedge clk) begin
    if (!rst_n) begin
      p_cmd        <= 1'b0;
      p_cdb        <= 1'b0;
      p_end        <= 1'b0;
      p_mnt        <= 1'b0;
      p_rdy        <= 1'b0;
      p_ctl        <= 1'b0;
      p_play       <= 1'b0;
      p_alive      <= 1'b0;
      l_cmd        <= 8'd0;
      l_cmd_st     <= 8'd0;
      l_cmd_drhd   <= 8'd0;
      l_cmd_dev1   <= 1'b0;
      l_ctl        <= 8'd0;
      l_end_data   <= 1'b0;
      l_end_status <= 8'd0;
      l_end_error  <= 8'd0;
      l_end_sc     <= 8'd0;
      l_end_cy     <= 16'd0;
      l_end_sk     <= 4'd0;
      l_end_asc    <= 16'd0;
      l_end_sum    <= 16'd0;
      l_end_xor    <= 16'd0;
      l_end_n      <= 16'd0;
      d_sum        <= 16'd0;
      d_xor        <= 16'd0;
      d_n          <= 16'd0;
      busy         <= 1'b0;
      r_type       <= 4'd0;
      r_i          <= 5'd0;
      r_len        <= 5'd0;
      r_t          <= 16'd0;
      r_pay        <= 112'd0;
      wp           <= 12'd0;
      lost         <= 8'd0;
    end else begin
      if (ev_cmd) begin
        p_cmd      <= 1'b1;
        l_cmd      <= io_din;
        l_cmd_st   <= status;
        l_cmd_drhd <= drhd;
        l_cmd_dev1 <= dev1;
      end
      if (ev_cdb) p_cdb <= 1'b1;
      if (ev_end) begin
        p_end        <= 1'b1;
        l_end_data   <= (st == S_DATA);
        l_end_status <= status;
        l_end_error  <= error;
        l_end_sc     <= sc;
        l_end_cy     <= cy;
        l_end_sk     <= sk;
        l_end_asc    <= asc;
        l_end_sum    <= d_sum;
        l_end_xor    <= d_xor;
        l_end_n      <= d_n;
      end
      if (ev_mnt) p_mnt <= 1'b1;
      if (ev_rdy) p_rdy <= 1'b1;
      if (ev_ctl) begin
        p_ctl <= 1'b1;
        l_ctl <= io_din;
      end
      if (ev_play)  p_play  <= 1'b1;
      if (ev_alive) p_alive <= 1'b1;

      if (ev_cmd) begin
        d_sum <= 16'd0;
        d_xor <= 16'd0;
        d_n   <= 16'd0;
      end else if (data_rd_hi) begin
        d_sum <= d_sum + buf_q;
        d_xor <= d_xor ^ buf_q;
        d_n   <= d_n + 16'd1;
      end

      if (start) begin
        busy   <= 1'b1;
        r_type <= nxt;
        r_len  <= plen(nxt);
        r_i    <= 5'd0;
        r_t    <= lg_ms;
        case (nxt)
          4'd1: begin
            r_pay <= {80'd0, l_cmd_st, {7'd0, l_cmd_dev1}, l_cmd_drhd, l_cmd};
            if (!ev_cmd) p_cmd <= 1'b0;
          end
          4'd2: begin
            r_pay <= {16'd0, cdb_flat};
            if (!ev_cdb) p_cdb <= 1'b0;
          end
          4'd3, 4'd4: begin
            r_pay <= {l_end_n[7:0], l_end_n[15:8], l_end_xor[7:0], l_end_xor[15:8],
                      l_end_sum[7:0], l_end_sum[15:8], l_end_asc[15:8], l_end_asc[7:0],
                      {4'd0, l_end_sk}, l_end_cy[15:8], l_end_cy[7:0],
                      l_end_sc, l_end_error, l_end_status};
            if (!ev_end) p_end <= 1'b0;
          end
          4'd5: begin
            r_pay <= {72'd0, img_size_lo[7:0], img_size_lo[15:8], img_size_lo[23:16],
                      img_size_lo[31:24], img_size_lo[39:32]};
            if (!ev_mnt) p_mnt <= 1'b0;
          end
          4'd6: begin
            r_pay <= {72'd0, totals[7:0], totals[15:8], {4'd0, totals[19:16]},
                      tracks, {7'd0, is_pcd}};
            if (!ev_rdy) p_rdy <= 1'b0;
          end
          4'd7: begin
            r_pay <= {104'd0, l_ctl};
            if (!ev_ctl) p_ctl <= 1'b0;
          end
          4'd11: begin
            r_pay <= {48'd0, {6'd0, e_idle, cdda_req},
                      dalength[7:0], dalength[15:8], {4'd0, dalength[19:16]},
                      dacurpos[7:0], dacurpos[15:8], {4'd0, dacurpos[19:16]},
                      {5'h02, daflag}};
            if (!ev_play) p_play <= 1'b0;
          end
          4'd10: begin
            r_pay <= {104'd0, 8'h5A};
            if (!ev_alive) p_alive <= 1'b0;
          end
          default: begin
            r_pay <= {104'd0, lost};
          end
        endcase
      end else if (drop_room) begin
        if (drop_cmd)      p_cmd <= 1'b0;
        else if (drop_cdb) p_cdb <= 1'b0;
        else if (drop_end) p_end <= 1'b0;
      end

      if (busy) begin
        ring[wp[10:0]] <= r_byte;
        wp             <= wp + 12'd1;
        r_i            <= r_i + 5'd1;
        if (r_i >= 5'd4) r_pay <= {8'd0, r_pay[111:8]};
        if (done_rec) busy <= 1'b0;
      end
      lost <= lost_sum[8] ? 8'hFF : lost_sum[7:0];
    end
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      rp <= 12'd0;
      qv <= 1'b0;
      q  <= 8'd0;
    end else if (!qv && rp != wp) begin
      q  <= ring[rp[10:0]];
      rp <= rp + 12'd1;
      qv <= 1'b1;
    end else if (qv && log_accept) begin
      qv <= 1'b0;
    end
  end

  assign log_byte = q;
  assign log_we   = qv;
endmodule

`default_nettype wire
