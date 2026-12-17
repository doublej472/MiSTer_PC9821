// Roland MPU-PC98II at 0xE0D0 (data) / 0xE0D2 (status, command), register-level.
// Base and +0/+2 attach: NP2kai cbus/mpu98ii.c:1179, 1200-1205; pccore.c:893 (default 0xE0D0). MAME pc9821.cpp:766-781 lists the windows as `<undefined>`.
// MMD.COM polls status bit 7 at CS:0x01C6 (response empty: NP2kai mpu98ii.c:1129-1131; MAME mpu401.cpp:58) and bit 6 (BUSY), and needs an ACK (0xFE, NP2kai mpu98ii.c:1054) per command plus an H.CLK byte (0xFD).
// Intelligent-mode playback (eight tracks and the conductor) follows NP2kai's midiint/tr_nextsearch/sendmpudata/sendmpucond (cbus/mpu98ii.c:274-376, :875-1016), one search phase per clock.
`default_nettype none

module pc9821_mpu #(
    parameter integer SYS_CLOCK_HZ = 50_000_000
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        cs,
    input  wire [15:0] addr,
    input  wire        wr,
    input  wire        rd,
    input  wire  [7:0] din,
    output wire  [7:0] dout,

    output wire        uart_tx,
    // IRQ raised per enqueue and per data read leaving a byte: NP2kai mpu98ii.c:1101-1106; default IRQ6: mpu98ii.c:98, pccore.c:893.
    output wire        irq
);

  wire cmd_wr = cs && wr && (addr == 16'hE0D2);
  wire dat_wr = cs && wr && (addr == 16'hE0D0);
  wire dat_rd = cs && rd && (addr == 16'hE0D0);

  // The response queue is NP2kai's: 128 bytes (cbus/mpu98ii.h:6 `MPU98_RECVBUFS = (1 << 7)`), a byte dropped when full (mpu98ii.c:203 `if (r->cnt < MPU98_RECVBUFS)`).
  localparam integer RQ_DEPTH = 128;
  localparam integer RQ_AW    = $clog2(RQ_DEPTH);
  localparam integer TX_DEPTH = 32;
  // The internal clock: NP2kai makeintclock mpu98ii.c:135-153, stepclock = realclock * 5 / l (5 ms at the reset tempo; the Xe10 card measures about 4.96 ms against the ARTIC, docs/probes/XE10Z-XE10.TXT:223 d=05F3).
  localparam [39:0] TICK_K = 40'(SYS_CLOCK_HZ) * 40'd5;
  localparam integer TICK_W = $clog2(SYS_CLOCK_HZ * 5 + 16384) + 1;

  reg  [7:0]  rq [0:RQ_DEPTH-1];
  reg  [RQ_AW-1:0] rq_wr;
  reg  [RQ_AW-1:0] rq_rd;
  reg  [RQ_AW:0]   rq_cnt;
  reg         rq_repoke;

  reg  [7:0]  txq [0:TX_DEPTH-1];
  reg  [4:0]  tx_wr;
  reg  [4:0]  tx_rd;
  reg  [5:0]  tx_cnt;
  reg         tx_go;
  reg  [7:0]  tx_byte;

  // An empty DATA read returns the last byte: NP2kai mpu98ii_i0 :1084-1110; reset sets it to ACK :1178. MMD's presence probe ANDs 0xE0D0 and 0xE0D2 (CS:0x15AC).
  reg  [7:0]  dat_latch;

  localparam [1:0] PH_IDLE   = 2'd0,
                   PH_FOLLOW = 2'd1,
                   PH_SHORT  = 2'd2,
                   PH_LONG   = 2'd3;
  reg  [1:0]  phase;
  reg         uart_mode;
  reg  [3:0]  cmd_prev;
  reg  [7:0]  msg_status;
  reg  [1:0]  msg_pos;
  reg  [1:0]  msg_len;
  reg  [7:0]  msg_buf [0:2];
  reg  [7:0]  snd_buf [0:2];
  reg  [1:0]  snd_pos;
  reg  [1:0]  snd_len;
  reg         snd_on;
  reg         long_first;
  reg  [7:0]  long_head;
  reg  [1:0]  long_pos;
  reg         burst_on;
  reg  [2:0]  burst_more;
  reg  [3:0]  burst_ch;
  reg  [1:0]  burst_ph;
  reg         pend_valid;
  reg  [7:0]  pend_byte;
  reg         hclk_on;
  reg  [7:0]  tempo;
  reg  [7:0]  reltempo;
  reg  [3:0]  timebase;
  reg         fskreso;
  reg [13:0]  tick_l;
  reg [TICK_W-1:0] tick_acc;
  reg  [6:0]  hclk_tick;
  reg  [6:0]  hclk_quarter;
  reg  [1:0]  hclk_dither;
  reg  [1:0]  hclk_phase;
  reg         hclk_kick;
  reg         hclk_owed;
  reg         rqd_pend;
  reg  [7:0]  rqd_byte;

  // Sequencer state (NP2kai _MPU98II, cbus/mpu98ii.h:37-80): flag1 PLAY/CONDUCTOR, acttr, remainstep, intphase, intreq, recvevent, tr[8], cond.
  reg         play;
  reg         cond_on;
  reg  [7:0]  acttr;
  reg  [7:0]  remainstep;
  reg  [3:0]  ip;
  reg         ent;
  reg         run;
  reg         st_out;
  reg  [1:0]  out_k;
  reg  [1:0]  out_n;
  reg  [1:0]  rx;
  reg  [1:0]  rx_rem;
  reg  [7:0]  tstep [0:7];
  reg  [1:0]  tlen  [0:7];
  reg  [7:0]  tmark;
  reg  [7:0]  tfc;
  reg  [7:0]  trs_ok;
  reg  [7:0]  tfin;
  // Per track: slot 0 the running status, slots 1-2 the message's data bytes (a mark byte in slot 1).
  (* ramstyle = "MLAB, no_rw_check" *) reg [7:0] trm [0:31];
  reg  [7:0]  cond_step;
  reg         c_step, c_cmd, c_follow, c_short, c_long;
  reg  [3:0]  cond_cmd;
  reg  [7:0]  cond_rstat;
  reg         intreq_v;
  reg  [3:0]  intreq_b;
  reg         fc_pend;
  reg         hold_v;
  reg  [7:0]  hold_b;

  integer i;

  wire rq_empty = (rq_cnt == '0);
  wire rq_full  = (rq_cnt == RQ_DEPTH[RQ_AW:0]);
  wire [7:0] rq_head = rq[rq_rd];

  wire tx_empty = (tx_cnt == 6'd0);
  wire tx_room  = (tx_cnt != TX_DEPTH[5:0]);
  wire       seq_out       = run && st_out;
  wire       tx_push_burst = burst_on && tx_room;
  wire       tx_push_snd   = !burst_on && snd_on && tx_room;
  wire       tx_push_seq   = !burst_on && !snd_on && seq_out && tx_room;
  wire       tx_push_pend  = !burst_on && !snd_on && !seq_out && pend_valid && tx_room;
  wire       tx_push       = tx_push_burst || tx_push_snd || tx_push_seq || tx_push_pend;

  wire       tx_pop        = (!tx_go && !tx_empty);

  function automatic [1:0] short_len(input [3:0] nib);
    begin
      case (nib)
        4'h8, 4'h9, 4'hA, 4'hB, 4'hE: short_len = 2'd3;
        4'hC, 4'hD:                   short_len = 2'd2;
        4'hF:                         short_len = 2'd1;
        default:                      short_len = 2'd0;
      endcase
    end
  endfunction

  // ---- data-byte routing: NP2kai sendmpudata :932-1016 (the command's phase first, then the track being asked, then the conductor) ----
  localparam [1:0] RX_NONE = 2'd0, RX_STEP = 2'd1, RX_EVENT = 2'd2, RX_DATA = 2'd3;
  wire       host_exec = cmd_wr && !uart_mode;
  wire       dat_im    = dat_wr && !uart_mode;
  wire       dat_host  = dat_im && (phase != PH_IDLE);
  wire       dat_seq   = dat_im && (phase == PH_IDLE);
  // R7: a held byte is taken the first cycle no search runs and no command is written; a byte written meanwhile is held behind it.
  wire       seq_idle  = !run && !pend_valid && !snd_on;
  wire       take_hold = hold_v && seq_idle && !cmd_wr && !dat_wr;
  wire       take_dir  = dat_seq && seq_idle && !hold_v;
  wire       sproc     = take_hold || take_dir;
  wire       new_hold  = dat_seq && !take_dir;
  wire [7:0] sb        = take_hold ? hold_b : din;
  wire       s_trk     = sproc && (rx != RX_NONE);
  wire       s_cond    = sproc && (rx == RX_NONE) &&
                         (c_step || c_cmd || c_follow || c_short || c_long);
  wire       c_asm     = s_cond && (c_short || c_long);
  wire       c_stp     = s_cond && !(c_short || c_long) && c_step;
  wire       c_cmdb    = s_cond && !(c_short || c_long) && !c_step && c_cmd;
  wire       c_fol     = s_cond && !(c_short || c_long) && !c_step && !c_cmd && c_follow;
  wire       cond_exec = c_cmdb && (sb < 8'hF0);

  // ---- one command, from the host (ACKed) or from the conductor (not): NP2kai mpu98ii_o2 :1042-1076, sendmpucond :895-918, mpucmds :636-715 ----
  wire       ex_v   = host_exec || cond_exec;
  wire [7:0] ex_c   = host_exec ? din : sb;
  wire       ex_md  = ex_v && (ex_c[7:6] == 2'b00) && (ex_c[5:4] != 2'b11) && (ex_c[1:0] != 2'b00) && (ex_c[3:2] != 2'b11);
  wire       ex_stop  = ex_md && (ex_c[3:2] == 2'b01);
  wire       ex_start = ex_md && (ex_c[3:2] == 2'b10);
  wire       ex_ff    = host_exec && (din == 8'hFF);
  wire       ex_b8    = ex_v && (ex_c == 8'hB8);
  wire       ex_short = ex_v && (ex_c[7:4] == 4'hD) && !ex_c[3];
  wire       ex_long  = ex_v && (ex_c == 8'hDF);
  wire       ex_follow = ex_v && (ex_c[7:4] == 4'hE) &&
                         ((ex_c[3:2] == 2'b11) || (ex_c[3:0] == 4'h0) || (ex_c[3:0] == 4'h1) || (ex_c[3:0] == 4'h2) ||
                          (ex_c[3:0] == 4'h4) || (ex_c[3:0] == 4'h6) || (ex_c[3:0] == 4'h7));

  // ---- the shared message framer, for the host's 0xD0-0xD7/0xDF and the conductor's ----
  wire       asm_host = dat_host && ((phase == PH_SHORT) || (phase == PH_LONG));
  wire       asm_v    = asm_host || c_asm;
  wire       asm_long = asm_host ? (phase == PH_LONG) : c_long;
  wire [7:0] ad       = asm_host ? din : sb;
  wire [7:0] a_rstat  = asm_host ? msg_status : cond_rstat;
  // Running status: NP2kai sendmpumsg mpu98ii.c:797-822.
  wire       d_is_status = ad[7];
  wire [1:0] d_idx = (msg_pos == 2'd0) ? (d_is_status ? 2'd0 : 2'd1) : msg_pos;
  wire [1:0] d_len = (msg_pos == 2'd0)
                     ? short_len(d_is_status ? ad[7:4] : a_rstat[7:4]) : msg_len;
  wire       d_done = (d_len != 2'd0) && ((d_idx + 2'd1) >= d_len);
  wire [7:0] mb0_next = (msg_pos == 2'd0) ? (d_is_status ? ad : a_rstat) : msg_buf[0];
  wire [7:0] mb1_next = (msg_pos == 2'd0) ? (d_is_status ? 8'h00 : ad)
                                          : ((msg_pos == 2'd1) ? ad : msg_buf[1]);
  wire [7:0] mb2_next = (msg_pos == 2'd2) ? ad : msg_buf[2];
  // System message framing: NP2kai sendmpumsg :823-854 (0xF0 closes only at 0xF7, 0xF2/0xF3 at the third byte; MPU98_EXCVBUFS bounds only the bytes NP2kai stores, :829-832).
  wire       long_end = long_first ? !((ad == 8'hF0) || (ad == 8'hF2) || (ad == 8'hF3)) :
                        (((long_head == 8'hF0) && (ad == 8'hF7)) ||
                         (((long_head == 8'hF2) || (long_head == 8'hF3)) &&
                          (long_pos >= 2'd2)));
  wire       asm_end  = asm_long ? long_end : ((d_len == 2'd0) || d_done);
  wire       a_rs_set = asm_v && !asm_long && (msg_pos == 2'd0) && d_is_status && (ad[7:4] != 4'hF);

  // ---- the follow byte of 0xE0-0xEF: NP2kai setmpucmdgroupe :750-795 ----
  wire       grp_host = dat_host && (phase == PH_FOLLOW);
  wire       grp_v    = grp_host || c_fol;
  wire [3:0] grp_c    = grp_host ? cmd_prev : cond_cmd;
  wire [7:0] grp_d    = grp_host ? din : sb;

  // BUSY is DRR, status bit 6: Roland MPU-401 Technical Reference Manual v1.5. NP2kai's transient BUSY (midiwait :399-400, midicmdwait :410-411, sendmpudata :936) is not modelled.
  // The 0xFF/0x3F burst holds no DRR: the Xe10's card takes the 0x94 after 0xFF with no BUSY poll (docs/probes/MPUTEST-XE10.TXT:36 busy=00000000); NP2kai's sendmpureset (:247-258) counts no output wait.
  reg  [5:0] burst_end;
  // A 0xFF/0x3F written while a burst is still going out queues its own burst behind it, as NP2kai sends both in full (sendmpureset :247-258 per command).
  wire burst_last  = tx_push_burst && (burst_ch == 4'd15) && (burst_ph == 2'd2);
  wire burst_cmd   = ex_v && ((ex_c == 8'hFF) || (ex_c == 8'h3F));
  wire burst_next  = burst_last && (burst_more != 3'd0);
  wire burst_queue = burst_cmd && burst_on && !(burst_last && (burst_more == 3'd0));
  wire [2:0] burst_more_next = burst_more + {2'd0, burst_queue && (burst_more != 3'd7)}
                                          - {2'd0, burst_next};
  wire [5:0] host_cnt = tx_cnt - burst_end;
  // A sequencer data byte held while a search runs reads BUSY until it is taken (NP2kai handles each byte atomically: sendmpudata :932-1016).
  wire tx_busy_level = (host_cnt >= 6'd16) || pend_valid || (snd_on && !tx_push_snd) || hold_v;
  wire [7:0] seq_byte;
  wire [7:0] tx_push_byte  = tx_push_burst ?
                               ((burst_ph == 2'd0) ? (8'hB0 + {4'd0, burst_ch}) :
                                (burst_ph == 2'd1) ? 8'h7B : 8'h00) :
                             tx_push_snd ? snd_buf[snd_pos] : tx_push_seq ? seq_byte : pend_byte;

  // 0xE7 follow byte: NP2kai sethclk :155-168, hclk_step1 :127-128, midiint :353-376. The four-phase dither is on the Xe10: docs/probes/XE10Z-XE10.TXT:224-230.
  reg [6:0] hclk_step_eff;
  always @(*) begin
    case (hclk_dither)
      2'd0:    hclk_step_eff = hclk_quarter;
      2'd1:    hclk_step_eff = hclk_quarter + ((hclk_phase == 2'd0) ? 7'd1 : 7'd0);
      2'd2:    hclk_step_eff = hclk_quarter + ((hclk_phase[0] == 1'b0) ? 7'd1 : 7'd0);
      default: hclk_step_eff = hclk_quarter + ((hclk_phase != 2'd3) ? 7'd1 : 7'd0);
    endcase
  end

  // l = tempo * 2 * reltempo / 0x40, at least 10, times the 0xC2-0xC8 timebase unless 0x93 (FSK reso) is on: NP2kai makeintclock :140-151.
  wire [15:0] tempo_prod = tempo * reltempo;
  wire [10:0] tempo_lr   = 11'(tempo_prod >> 5);
  wire [10:0] tempo_l    = (tempo_lr < 11'd10) ? 11'd10 : tempo_lr;
  wire [13:0] tick_l_next = fskreso ? {3'd0, tempo_l} : (14'(tempo_l) * 14'(timebase));
  // The clock runs while clock-to-host or play is on: NP2kai mpucmd_md :447-458, mpucmd_9x :546-557.
  wire        tick_on  = hclk_on || play;
  wire [TICK_W-1:0] tick_sum = tick_acc + TICK_W'(tick_l);
  wire        tick     = tick_on && (40'(tick_sum) >= TICK_K);

  // ---- the search, one phase per clock: NP2kai midiint :368-374, tr_step :274-291, tr_nextsearch :293-351 ----
  // tr_step is folded into the scan: a phase's step counts down when the scan enters it, once per pass.
  wire [2:0] ft        = 3'(ip - 4'd2);
  wire       scan      = run && !st_out;
  wire       t_act     = acttr[ft];
  wire [7:0] t_step    = tstep[ft];
  wire       t_dec     = ent && t_act && (t_step != 8'd0);
  wire [7:0] t_step_e  = t_step - {7'd0, t_dec};
  wire       t_due     = t_act && !tfin[ft] && (t_step_e == 8'd0);
  wire       c_dec     = ent && cond_on && (cond_step != 8'd0);
  wire [7:0] c_step_e  = cond_step - {7'd0, c_dec};
  wire       c_due     = cond_on && (c_step_e == 8'd0);
  wire       ev_end    = scan && (ip == 4'd0);
  wire       ev_cond   = scan && (ip == 4'd1);
  wire       ev_trk    = scan && (ip >= 4'd2);
  wire       req_cond  = ev_cond && c_due;
  wire       trk_out   = ev_trk && t_due && (tlen[ft] != 2'd0);
  wire       req_trk   = ev_trk && t_due && (tlen[ft] == 2'd0);
  wire       out_last  = tx_push_seq && ((out_k + 2'd1) == out_n);
  wire       req_after = out_last && !tfc[ft];
  wire       req_set   = req_cond || req_trk || req_after;
  wire [3:0] ip_adv    = (ip == 4'd9) ? 4'd0 : (ip + 4'd1);
  // A track's data end queues 0xFC for the host and stops the search: NP2kai tr_nextsearch :321-326. Star Cruiser 2's NMD.COM stops its song on the first 0xFC with the conductor on (NP2kai trace: track 0's `00 FC`, then the host reads FC and sends 8E 05).
  wire [7:0] fin_now   = tfin | (8'd1 << ft);
  wire       trk_end   = out_last && tfc[ft];
  wire       all_end   = trk_end;
  wire       tickp     = tick && play;
  wire       start_pass = tickp && (remainstep == 8'd0);
  wire [7:0] rs_next   = remainstep + {7'd0, tickp} - {7'd0, ev_end};

  // The sequencer's MIDI byte: a stored message, or a data end's 0xFC (NP2kai writes tr->data and MIDI_STOP to MIDI OUT: :321-331, :912-916).
  wire [1:0] o_slot    = (out_k == 2'd0) ? (tmark[ft] ? 2'd1 : 2'd0) : out_k;
  wire [7:0] trm_rd    = trm[{ft, seq_out ? o_slot : 2'd0}];
  assign seq_byte      = ((o_slot == 2'd0) && !trs_ok[ft]) ? 8'h00 : trm_rd;

  // ---- what a sequencer data byte does (sendmpudata :940-1016, sendmpucond :875-930) ----
  wire       rt_rs_c0  = trs_ok[ft] && (trm_rd[7:5] == 3'b110);
  wire       tk_step   = s_trk && (rx == RX_STEP);
  wire       tk_event  = s_trk && (rx == RX_EVENT);
  wire       tk_data   = s_trk && (rx == RX_DATA);
  wire       tk_cont   = (tk_step && (sb >= 8'hF0)) ||
                         (tk_event && ((sb[7:4] == 4'hF) || (!sb[7] && rt_rs_c0))) ||
                         (tk_data && (rx_rem == 2'd1));
  wire       c_fc      = c_cmdb && (sb == 8'hFC);
  // A conductor timing overflow (0xF8 as the step) goes on to the tracks, as the MPU-401 1.5A firmware does (MAME); NP2kai's sendmpucond returns without tr_nextsearch (:884-893).
  wire       cd_cont   = (c_stp && (sb >= 8'hF0)) || (c_cmdb && !ex_follow) || c_fol;
  wire       cont      = tk_cont || cd_cont;


  // ---- next states of the sequencer, one writer each (single-cycle event discipline R2) ----
  // Exclusive by construction: a data byte is taken only with no search running (sproc), the scan and the output only while one runs, and the 0xFF/stop command clears every one of them (seq_clr wins).
  wire       pend_set      = (dat_wr && uart_mode) || (asm_v && asm_long) || c_fc;
  wire [7:0] pend_set_byte = (dat_wr && uart_mode) ? din : (asm_v && asm_long) ? ad : 8'hFC;
  // R3: a track's or the conductor's 0xFC set while the previous one is queued stays pending.
  wire       fc_pend_next  = (fc_pend && !(fc_go && !rq_full)) || all_end || c_fc;
  wire [7:0] rs_q          = (ex_start || ex_ff) ? 8'd0 : rs_next;
  wire [7:0] tbit          = 8'd1 << ft;
  wire       tk_evt_f      = tk_event && (sb[7:4] == 4'hF);
  wire       tk_evt_st     = tk_event && sb[7] && (sb[7:4] != 4'hF);
  wire       tk_evt_rs     = tk_event && !sb[7];
  wire       trm_we        = tk_evt_f || tk_evt_st || tk_evt_rs || tk_data;
  wire [4:0] trm_wa        = {ft, tk_evt_st ? 2'd0 : tk_data ? tlen[ft] : 2'd1};

  reg        run_n, ent_n, st_out_n;
  reg  [3:0] ip_n;
  reg  [1:0] out_k_n, out_n_n, rx_n, rx_rem_n;
  reg  [7:0] cond_step_n, cond_rstat_n;
  reg  [3:0] cond_cmd_n;
  reg        c_step_n, c_cmd_n, c_follow_n, c_short_n, c_long_n;
  reg  [7:0] tmark_n, tfc_n, trs_ok_n, tfin_n;
  reg  [7:0] tstep_n [0:7];
  reg  [1:0] tlen_n  [0:7];
  integer    q;
  always @(*) begin
    run_n = run; ip_n = ip; ent_n = ent; st_out_n = st_out;
    out_k_n = out_k + {1'b0, tx_push_seq}; out_n_n = out_n;
    rx_n = rx; rx_rem_n = rx_rem;
    cond_step_n = cond_step; cond_rstat_n = cond_rstat; cond_cmd_n = cond_cmd;
    c_step_n = c_step; c_cmd_n = c_cmd; c_follow_n = c_follow; c_short_n = c_short; c_long_n = c_long;
    tmark_n = tmark; tfc_n = tfc; trs_ok_n = trs_ok; tfin_n = ex_start ? 8'h00 : tfin;
    for (q = 0; q < 8; q = q + 1) begin
      tstep_n[q] = tstep[q];
      tlen_n[q]  = tlen[q];
    end

    // The search: the output's end, one scan phase, or a pass started or resumed (the clock's pass first: NP2kai midiint :368-374 restarts at the conductor).
    if (out_last) begin
      st_out_n  = 1'b0;
      tlen_n[ft] = 2'd0;
      if (tfc[ft]) begin
        tfin_n = fin_now;
        run_n  = 1'b0;
        ent_n  = 1'b0;
      end
      else begin
        rx_n  = RX_STEP;
        run_n = 1'b0;
      end
    end
    else if (ev_end) begin
      if (rs_next != 8'd0) begin
        ip_n  = 4'd1;
        ent_n = 1'b1;
      end
      else begin
        run_n = 1'b0;
      end
    end
    else if (ev_cond) begin
      cond_step_n = c_step_e;
      if (c_due) begin
        // NP2kai :300-305: the conductor's request, its step and command to follow.
        c_step_n = 1'b1;
        c_cmd_n  = 1'b1;
        run_n    = 1'b0;
        ent_n    = 1'b0;
      end
      else begin
        ip_n  = 4'd2;
        ent_n = 1'b1;
      end
    end
    else if (ev_trk) begin
      tstep_n[ft] = t_step_e;
      if (trk_out) begin
        st_out_n = 1'b1;
        out_k_n  = 2'd0;
        out_n_n  = tlen[ft];
        ent_n    = 1'b0;
      end
      else if (req_trk) begin
        rx_n  = RX_STEP;
        run_n = 1'b0;
        ent_n = 1'b0;
      end
      else begin
        ip_n  = ip_adv;
        ent_n = 1'b1;
      end
    end
    else if (start_pass && !run) begin
      run_n = 1'b1;
      ip_n  = 4'd1;
      ent_n = 1'b1;
    end
    else if (cont) begin
      run_n = 1'b1;
    end

    // A track's answer: NP2kai sendmpudata :940-1003 (step, then the event, then its data bytes).
    if (tk_step) begin
      tstep_n[ft] = (sb < 8'hF0) ? sb : 8'hF0;
      tlen_n[ft]  = 2'd0;
      tfc_n       = tfc & ~tbit;
      rx_n        = (sb < 8'hF0) ? RX_EVENT : RX_NONE;
    end
    else if (tk_evt_f) begin
      // F8 timing overflow, F9 measure end, FC data end: the one byte to send (remain 1, :983-985), in slot 1.
      tmark_n    = tmark | tbit;
      tfc_n      = (sb == 8'hFC) ? (tfc | tbit) : (tfc & ~tbit);
      tlen_n[ft] = 2'd1;
      rx_n       = RX_NONE;
    end
    else if (tk_evt_st) begin
      trs_ok_n   = trs_ok | tbit;
      tmark_n    = tmark & ~tbit;
      tlen_n[ft] = 2'd1;
      rx_rem_n   = (sb[7:5] == 3'b110) ? 2'd1 : 2'd2;
      rx_n       = RX_DATA;
    end
    else if (tk_evt_rs) begin
      // Running status: data[0] = rstat (:987-993).
      tmark_n    = tmark & ~tbit;
      tlen_n[ft] = 2'd2;
      rx_rem_n   = 2'd1;
      rx_n       = rt_rs_c0 ? RX_NONE : RX_DATA;
    end
    else if (tk_data) begin
      tlen_n[ft] = tlen[ft] + 2'd1;
      rx_rem_n   = rx_rem - 2'd1;
      if (rx_rem == 2'd1) rx_n = RX_NONE;
    end

    // A conductor byte: NP2kai sendmpucond :875-930 (message bytes, then the step, the command, its follow byte).
    if (c_asm) begin
      if (a_rs_set) cond_rstat_n = ad;
      if (asm_end) begin
        c_short_n = 1'b0;
        c_long_n  = 1'b0;
      end
    end
    else if (c_stp) begin
      cond_step_n = (sb < 8'hF0) ? sb : 8'hF0;
      c_step_n    = 1'b0;
      if (sb >= 8'hF0) c_cmd_n = 1'b0;
    end
    else if (c_cmdb) begin
      c_cmd_n    = 1'b0;
      cond_cmd_n = sb[3:0];
      c_follow_n = cond_exec && ex_follow;
      c_short_n  = cond_exec && ex_short;
      c_long_n   = cond_exec && ex_long;
    end
    else if (c_fol) begin
      c_follow_n = 1'b0;
    end

    // 0xB8 clear play counters: NP2kai mpucmd_b8 :590-599 (over a clock's count-down in the same cycle).
    if (ex_b8)
      for (q = 0; q < 8; q = q + 1) tstep_n[q] = 8'd0;

    // Stop play or 0xFF: NP2kai mpucmd_md :441-450, setdefaultcondition :172-179 (tracks, conductor, request and search cleared).
    if (seq_clr) begin
      run_n = 1'b0; ip_n = 4'd0; ent_n = 1'b0; st_out_n = 1'b0;
      rx_n = RX_NONE;
      for (q = 0; q < 8; q = q + 1) begin
        tstep_n[q] = 8'd0;
        tlen_n[q]  = 2'd0;
      end
      tmark_n = 8'h00; tfc_n = 8'h00; trs_ok_n = 8'h00; tfin_n = 8'h00;
      cond_step_n = 8'd0; cond_rstat_n = 8'd0; cond_cmd_n = 4'd0;
      c_step_n = 1'b0; c_cmd_n = 1'b0; c_follow_n = 1'b0; c_short_n = 1'b0; c_long_n = 1'b0;
    end
  end

  // UART-mode 0xFF is not ACKed: MPU-401 Technical Reference Manual 4.1 and 5.3; DOSBox-X mpu401.cpp case 0xff; real MPU-PC98 docs/probes/MPUTEST-XE10.TXT, MPUTEST-XE10-BYTES.TXT. NP2kai ACKs it (mpu98ii_o2); this core does not (todo/audio/mpu-midi-wire.md).
  wire cmd_ack     = cmd_wr && !uart_mode;
  wire hclk_tick_now = hclk_on && tick && (hclk_tick + 7'd1 == hclk_step_eff);
  wire hclk_fire   = hclk_kick || hclk_tick_now || hclk_owed;
  // R4: an ACK and a tick in one cycle each get a byte (NP2kai mpu98ii.c:364 and :1054 each queue one byte): the ACK now, the tick's 0xFD (hclk_owed) the next cycle.
  // A 0x94 or 0xFF on a periodic tick owes no 0xFD: NP2kai's handler clears CLKTOHOST before the ACK is queued (mpucmd_9x :526-536, mpucmd_ff -> setdefaultcondition :184), so its order is FD,FE or FE, never FE,FD.
  wire hclk_stop_cmd = (din == 8'h94) || (din == 8'hFF);
  // The request commands queue a data byte after their ACK: NP2kai mpu98ii_o2 :1054-1063 (setrecvdata ACK, then reqmpucmdgroupd :718-748); A8-AA and AE are mpucmd_xx (:689-690), ACK only.
  wire       cmd_req     = ex_v && (ex_c[7:4] == 4'hA) && (ex_c[3:0] != 4'h8) && (ex_c[3:0] != 4'h9) &&
                           (ex_c[3:0] != 4'hA) && (ex_c[3:0] != 4'hE);
  // 0xAF answers curtempo = l / 2 at most 250 (makeintclock :144-148); 0xAC major version 1, 0xAD minor 0, 0xAB 0.
  wire [9:0] curtempo_w  = 10'(tempo_l >> 1);
  wire [7:0] curtempo    = (curtempo_w > 10'd250) ? 8'd250 : curtempo_w[7:0];
  wire [7:0] cmd_req_byte = (ex_c == 8'hAF) ? curtempo : (ex_c == 8'hAC) ? 8'h01 :
                            !ex_c[3] ? tstep[ex_c[2:0]] : 8'h00;
  // One response byte per cycle, the ACK first, then a request's data byte, then a clock-to-host 0xFD, then a data end's 0xFC (each a pending event until queued).
  wire rq_blk_fd   = cmd_ack || rqd_pend;
  wire fc_go       = fc_pend && !rq_blk_fd && !hclk_fire;
  wire rq_push     = (cmd_ack || rqd_pend || hclk_fire || fc_pend) && !rq_full;
  wire [7:0] rq_push_byte = cmd_ack ? 8'hFE : rqd_pend ? rqd_byte : hclk_fire ? 8'hFD : 8'hFC;

  // A track or conductor request (intreq) is read after the queue, one at a time: NP2kai mpu98ii_i0 :1084-1100, mpu98ii_i2 :1129-1131.
  wire [7:0] intreq_byte = {4'hF, intreq_b};
  wire       pend_now    = !rq_empty || intreq_v;
  assign dout = (addr == 16'hE0D2) ? {!pend_now, tx_busy_level, 6'b000000}
                                   : (!rq_empty ? rq_head : intreq_v ? intreq_byte : dat_latch);
  // NP2kai raises the IRQ on every enqueue (mpu98ii.c:1054-1059, :364-365), on every request (:304, :335) and after a read leaving a byte (:1101-1102); withdrawn while masked as on the Xe10: docs/probes/MPUTEST-XE10.TXT `pend=9841 after=9801`.
  wire       rq_pop      = dat_rd && !rq_empty;
  wire       req_take    = dat_rd && rq_empty && intreq_v;
  wire [RQ_AW:0] rq_cnt_next = rq_cnt + (RQ_AW+1)'(rq_push) - (RQ_AW+1)'(rq_pop);
  wire       seq_clr     = ex_ff || ex_stop;
  // R3: a request set in the cycle it is read stays (set-wins); a stop or reset clears it (NP2kai mpucmd_md :444, setdefaultcondition :175).
  wire       intreq_v_next = !seq_clr && (req_set || (intreq_v && !req_take));
  wire       pend_next   = (rq_cnt_next != '0) || intreq_v_next;
  // A re-poke is one low cycle: NP2kai's second pic_setirq only sets the IRR bit again (io/pic.c:238 `pi[0].irr |= bit;`), so back-to-back events need one edge.
  assign irq  = pend_now && !rq_repoke;

  wire       line_tx;
  wire       line_busy;
  wire       line_wr = tx_go && !line_busy;
  uart_tx_V2 #(.clk_freq(SYS_CLOCK_HZ), .uart_freq(31250)) line (
      .clk(clk), .din(tx_byte), .wr_en(line_wr), .tx_busy(line_busy), .tx_p(line_tx)
  );
  assign uart_tx = line_tx;

  always @(posedge clk) begin
    if (reset) begin
      rq_wr <= '0; rq_rd <= '0; rq_cnt <= '0; rq_repoke <= 1'b0;
      tx_wr <= 5'd0; tx_rd <= 5'd0; tx_cnt <= 6'd0;
      tx_go <= 1'b0; tx_byte <= 8'd0; burst_end <= 6'd0;
      phase <= PH_IDLE; uart_mode <= 1'b0; cmd_prev <= 4'h0;
      msg_status <= 8'd0; msg_pos <= 2'd0; msg_len <= 2'd0;
      snd_pos <= 2'd0; snd_len <= 2'd0; snd_on <= 1'b0;
      long_first <= 1'b1; long_head <= 8'd0; long_pos <= 2'd0;
      burst_on <= 1'b0; burst_ch <= 4'd0; burst_ph <= 2'd0; burst_more <= 3'd0;
      pend_valid <= 1'b0; pend_byte <= 8'd0;
      hclk_on <= 1'b0; hclk_tick <= 7'd0;
      tempo <= 8'd100; reltempo <= 8'h40; timebase <= 4'd5; fskreso <= 1'b0;
      tick_l <= 14'd1000; tick_acc <= '0;
      hclk_quarter <= 7'd60; hclk_dither <= 2'd0; hclk_phase <= 2'd0; hclk_kick <= 1'b0;
      hclk_owed <= 1'b0;
      rqd_pend <= 1'b0; rqd_byte <= 8'h00;
      dat_latch <= 8'hFE;
      play <= 1'b0; cond_on <= 1'b0; acttr <= 8'h00; remainstep <= 8'd0;
      ip <= 4'd0; ent <= 1'b0; run <= 1'b0; st_out <= 1'b0; out_k <= 2'd0; out_n <= 2'd0;
      rx <= RX_NONE; rx_rem <= 2'd0;
      tmark <= 8'h00; tfc <= 8'h00; trs_ok <= 8'h00; tfin <= 8'h00;
      cond_step <= 8'd0; cond_cmd <= 4'd0; cond_rstat <= 8'd0;
      c_step <= 1'b0; c_cmd <= 1'b0; c_follow <= 1'b0; c_short <= 1'b0; c_long <= 1'b0;
      intreq_v <= 1'b0; intreq_b <= 4'd0; fc_pend <= 1'b0;
      hold_v <= 1'b0; hold_b <= 8'h00;
      for (i = 0; i < 8; i = i + 1) begin
        tstep[i] <= 8'd0;
        tlen[i]  <= 2'd0;
      end
      for (i = 0; i < 3; i = i + 1) begin
        msg_buf[i] <= 8'h00;
        snd_buf[i] <= 8'h00;
      end
    end
    else begin
      if (rq_pop) dat_latch <= rq_head;
      else if (req_take) dat_latch <= intreq_byte;
      rq_repoke <= (rq_push || rq_pop) && pend_now && pend_next && !rq_repoke;
      case ({rq_push, rq_pop})
        2'b10: begin
          rq[rq_wr] <= rq_push_byte;
          rq_wr     <= rq_wr + 1'd1;
          rq_cnt    <= rq_cnt + 1'd1;
        end
        2'b01: begin
          rq_rd  <= rq_rd + 1'd1;
          rq_cnt <= rq_cnt - 1'd1;
        end
        2'b11: begin
          rq[rq_wr] <= rq_push_byte;
          rq_wr     <= rq_wr + 1'd1;
          rq_rd     <= rq_rd + 1'd1;
        end
        default: ;
      endcase

      if (hclk_kick) hclk_kick <= 1'b0;
      hclk_owed <= rq_blk_fd && (hclk_owed || hclk_kick || (hclk_tick_now && !(cmd_ack && hclk_stop_cmd)));
      // R3/R4: a request set by this cycle's command waits behind its own ACK; a pending one is queued the first cycle no ACK is.
      rqd_pend <= cmd_req || (rqd_pend && cmd_ack);
      if (cmd_req) rqd_byte <= cmd_req_byte;
      // A tempo change takes effect from the next clock: NP2kai re-arms each clock with the stepclock in force when it fires (midiint :355).
      if (!tick_on || tick) tick_l <= tick_l_next;
      // The internal clock restarts when it is started, not when it is already running: NP2kai mpucmd_9x :552-556 (nevent_iswork).
      tick_acc <= !tick_on ? '0 : tick ? TICK_W'(40'(tick_sum) - TICK_K) : tick_sum;
      if (hclk_on) begin
        // First tick one cycle after 0x95: MMD waits for 0xFD inside a 4000-iteration `out 0x5F` loop (CS:0x167E), 1621 ns per out (docs/probes/IO.TXT).
        if (hclk_tick_now) begin
          hclk_tick  <= 7'd0;
          hclk_phase <= hclk_phase + 2'd1;
        end
        else if (tick) begin
          hclk_tick <= hclk_tick + 7'd1;
        end
      end
      else begin
        hclk_tick <= 7'd0;
      end

      burst_more <= burst_more_next;
      // sendmpureset: NP2kai mpu98ii.c:247-258.
      if (burst_on && tx_push_burst) begin
        if (burst_ph == 2'd2) begin
          burst_ph <= 2'd0;
          burst_ch <= burst_ch + 4'd1;
          if ((burst_ch == 4'd15) && !burst_next) burst_on <= 1'b0;
        end
        else begin
          burst_ph <= burst_ph + 2'd1;
        end
      end

      if (snd_on && tx_push_snd) begin
        if (snd_pos + 2'd1 >= snd_len) snd_on <= 1'b0;
        snd_pos <= snd_pos + 2'd1;
      end

      // R3: a byte queued in the cycle the previous one goes out stays (set-wins); the three setters are exclusive (UART-mode data, the framer, a conductor 0xFC).
      pend_valid <= pend_set || (pend_valid && !tx_push_pend);
      if (pend_set) pend_byte <= pend_set_byte;
      if (tx_push_burst)                   burst_end <= tx_cnt + 6'd1 - {5'd0, tx_pop};
      else if (tx_pop && burst_end != 6'd0) burst_end <= burst_end - 6'd1;
      case ({tx_push, tx_pop})
        2'b10: begin
          txq[tx_wr] <= tx_push_byte;
          tx_wr      <= tx_wr + 5'd1;
          tx_cnt     <= tx_cnt + 6'd1;
        end
        2'b01: begin
          tx_byte <= txq[tx_rd];
          tx_rd   <= tx_rd + 5'd1;
          tx_cnt  <= tx_cnt - 6'd1;
          tx_go   <= 1'b1;
        end
        2'b11: begin
          txq[tx_wr] <= tx_push_byte;
          tx_wr      <= tx_wr + 5'd1;
          tx_byte    <= txq[tx_rd];
          tx_rd      <= tx_rd + 5'd1;
          tx_go      <= 1'b1;
        end
        default: ;
      endcase
      if (tx_go && !line_busy && !tx_pop) tx_go <= 1'b0;

      // The host's command phase (NP2kai mpu98ii_o2 :1066-1070); its data bytes, below, before any sequencer use (sendmpudata :934-938).
      if (host_exec) begin
        // Unknown commands are still ACKed: NP2kai mpucmd_xx :421-426, mpu98ii_o2 :1054; MMD's ACK wait (CS:0x01D3) has no timeout.
        cmd_prev <= din[3:0];
        phase    <= ex_long ? PH_LONG : ex_short ? PH_SHORT : ex_follow ? PH_FOLLOW : PH_IDLE;
      end
      else if (cmd_wr && (din == 8'hFF)) begin
        uart_mode <= 1'b0;
      end
      else if (dat_wr) begin
        if (!uart_mode && (phase == PH_FOLLOW)) begin
          phase <= PH_IDLE;
        end
      end

      // A command from the host or the conductor: NP2kai mpucmds :636-715.
      if (ex_v) begin
        case (ex_c)
          8'hFF: begin
            if (!burst_queue) begin
              burst_on <= 1'b1;
              burst_ch <= 4'd0; burst_ph <= 2'd0;
            end
            msg_status <= 8'd0; msg_pos <= 2'd0; msg_len <= 2'd0;
            snd_on     <= 1'b0; snd_pos <= 2'd0;
            long_first <= 1'b1; long_pos <= 2'd0;
            // setdefaultcondition: CLK-to-host off, timebase 120, tempo 100, sethclk(240), play and conductor off, no active track: NP2kai :170-196; hclk_cnt is zeroed only by mpu98ii_reset :1174.
            hclk_on    <= 1'b0; hclk_quarter <= 7'd60; hclk_dither <= 2'd0;
            tempo <= 8'd100; reltempo <= 8'h40; timebase <= 4'd5; fskreso <= 1'b0;
            cond_on <= 1'b0; acttr <= 8'h00;
          end
          8'h3F: begin
            uart_mode <= 1'b1;
            if (!burst_queue) begin
              burst_on <= 1'b1;
              burst_ch <= 4'd0; burst_ph <= 2'd0;
            end
          end
          8'h95: begin
            hclk_on    <= 1'b1;
            hclk_tick  <= 7'd0;
            hclk_kick  <= 1'b1;
          end
          // 0xB1 clear relative tempo, 0x92/0x93 FSK resolution: NP2kai mpucmd_b1 :582-588, mpucmd_9x :530-536.
          8'hB1: reltempo <= 8'h40;
          8'h92, 8'h93: fskreso <= ex_c[0];
          // 0xC2-0xC8 internal timebase (48-192 per quarter): NP2kai mpucmd_tb :601-607.
          8'hC2, 8'hC3, 8'hC4, 8'hC5, 8'hC6, 8'hC7, 8'hC8: timebase <= ex_c[3:0];
          8'h94: hclk_on <= 1'b0;
          // 0x8E/0x8F conductor off/on: NP2kai mpucmd_8x :497-505 (flag1 bit 7).
          8'h8E, 8'h8F: cond_on <= ex_c[0];
          default: ;
        endcase
        // D0-D7 short message, DF system message (D8-DE are mpucmd_xx: NP2kai mpucmds :702-705); the framer starts over (MPUCMDP_INIT, mpucmd_ws :609-619).
        if (ex_short || ex_long) begin
          msg_pos    <= 2'd0;
          long_first <= 1'b1;
          long_pos   <= 2'd0;
        end
        // 0x0A/0x0B start play (remainstep 0), 0x05-0x07 stop: NP2kai mpucmd_md :428-469.
      end

      // The shared message framer (NP2kai sendmpumsg :797-856).
      if (asm_v) begin
        if (asm_long) begin
          if (long_pos != 2'd3) long_pos <= long_pos + 2'd1;
          if (long_first) begin
            long_first <= 1'b0;
            long_head  <= ad;
          end
        end
        else begin
          if (msg_pos == 2'd0) begin
            if (d_is_status) msg_buf[0] <= ad;
            else begin
              msg_buf[0] <= a_rstat;
              msg_buf[1] <= ad;
            end
            msg_len <= d_len;
          end
          else begin
            msg_buf[msg_pos] <= ad;
          end
          if ((d_len != 2'd0) && d_done) begin
            snd_buf[0] <= mb0_next;
            snd_buf[1] <= mb1_next;
            snd_buf[2] <= mb2_next;
            snd_len    <= d_len;
            snd_pos    <= 2'd0;
            snd_on     <= 1'b1;
          end
          else if (d_len != 2'd0) begin
            // NP2kai mpu98ii.c:804, :816 (datapos).
            msg_pos <= d_idx + 2'd1;
          end
        end
        if (asm_end && asm_host) phase <= PH_IDLE;
      end
      if (a_rs_set && asm_host) msg_status <= ad;

      // The follow byte of 0xE0-0xEF: NP2kai setmpucmdgroupe :750-795.
      if (grp_v) begin
        case (grp_c)
          // 0xE0 tempo (relative tempo back to 0x40), 0xE1 relative tempo: NP2kai :753-762.
          4'h0: begin
            tempo    <= grp_d;
            reltempo <= 8'h40;
          end
          4'h1: reltempo <= grp_d;
          4'h7: begin
            hclk_quarter <= (grp_d[7:2] == 6'd0) ? 7'd64 : {1'b0, grp_d[7:2]};
            hclk_dither  <= grp_d[1:0];
            hclk_tick    <= 7'd0;
            // The dither phase runs across 0xE7, 0x95 and 0xFF (NP2kai sethclk :167); Xe10 rows start at different rotations: docs/probes/XE10Z-XE10.TXT:224-230 (todo/audio/mpu-midi-wire.md).
          end
          // 0xEC active tracks: NP2kai :776-778.
          4'hC: acttr <= grp_d;
          default: ;
        endcase
      end

      // ---- the sequencer (next states folded above) ----
      if (new_hold) begin
        hold_v <= 1'b1;
        hold_b <= din;
      end
      else if (take_hold) begin
        hold_v <= 1'b0;
      end

      play       <= (play || ex_start) && !seq_clr;
      remainstep <= rs_q;
      intreq_v   <= intreq_v_next;
      if (req_cond)                    intreq_b <= 4'h9;
      else if (req_trk || req_after)   intreq_b <= {1'b0, ft};
      fc_pend    <= fc_pend_next;

      run <= run_n; ip <= ip_n; ent <= ent_n; st_out <= st_out_n;
      out_k <= out_k_n; out_n <= out_n_n;
      rx <= rx_n; rx_rem <= rx_rem_n;
      cond_step <= cond_step_n; cond_rstat <= cond_rstat_n; cond_cmd <= cond_cmd_n;
      c_step <= c_step_n; c_cmd <= c_cmd_n; c_follow <= c_follow_n; c_short <= c_short_n; c_long <= c_long_n;
      tmark <= tmark_n; tfc <= tfc_n; trs_ok <= trs_ok_n; tfin <= tfin_n;
      for (i = 0; i < 8; i = i + 1) begin
        tstep[i] <= tstep_n[i];
        tlen[i]  <= tlen_n[i];
      end
      if (trm_we) trm[trm_wa] <= sb;
    end
  end

endmodule

`default_nettype wire
