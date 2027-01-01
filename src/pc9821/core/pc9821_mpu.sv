// The Roland MPU-PC98II MIDI interface: UART mode and the intelligent-mode sequencer, after NP2kai cbus/mpu98ii.c.
// Rn are the single-cycle event discipline rules (AGENTS.md). Data at 0xE0D0, status and command at 0xE0D2
// (mpu98ii.c:1179 `mpu98.port = 0xc0d0 |`; pccore.c:893 `np2cfg.mpuopt = 0x82; /* E0D0, INT2 */`).
// Status bit 7 = response empty (mpu98ii.c:1130 `ret |= MIDIIN_AVAIL`; MAME mpu401.cpp:58 `STAT_RX_EMPTY (0x80)`),
// bit 6 = BUSY. Every command is answered 0xFE (mpu98ii.c:1054 `setrecvdata(MPUMSG_ACK)`); a clock to the host is 0xFD.
//
// Port-group contract:
// 1. Clock/reset: single synchronous `clk` domain (`SYS_CLOCK_HZ >= 62_500`, default `0` rejected at elaboration
//    and simulation); active-high synchronous `reset` restores intelligent mode, default tempo/timebase, empty
//    queues, and `dat_latch = 8'hFE`, while the 31250 baud 8N1 `uart_tx` serializer survives reset.
// 2. Host I/O handshake (`cs`, `reg_sel`, `wr`, `rd`, `din[7:0]`, `dout[7:0]`):
//    - `wr` and `rd` are mutually exclusive 1-cycle active-high strobes gated by `cs` (`cs && wr && rd` is
//      sim-asserted `$fatal`).
//    - `dout[7:0]` is 0-cycle combinational, valid whenever `cs` is asserted (`reg_sel = 1` status,
//      `reg_sel = 0` data/latch).
// 3. Latency / mode asymmetry:
//    - Intelligent mode (reset / `0xFF`) ACKs commands (`0xFE`) and runs the 8-track + conductor sequencer and
//      host clock (`0xFD`); UART mode (`0x3F`) forwards data writes to MIDI TX and accepts only `0xFF` on command
//      with no ACK (`docs/probes/MPUTEST-XE10.TXT`, `docs/probes/MPUTEST-XE10-BYTES.TXT`).
//    - Xe10 MPU-401 timing, BUSY, and IRQ behavior:
//      * `BUSY` (status bit 6, DRR) stays clear across `0xFF`/`0x3F` all-notes-off bursts (`host_cnt` excludes
//        burst bytes; `docs/probes/MPUTEST-XE10.TXT`).
//      * `irq` is level-high while response or sequencer-request data is pending (dropping once drained so a
//        masked PIC line withdraws; `docs/probes/MPUTEST-XE10.TXT`), with a 1-cycle low re-poke gap when a push
//        or pop leaves additional pending data so edge-triggered PICs see a fresh edge.
//      * Nominal host-clock step is 5 ms at reset tempo (4.96 ms measured on Xe10) with a 4-phase dither whose
//        phase (`hclk_phase`) is preserved across `0xE7` clock-to-host updates (`docs/probes/XE10Z-XE10.TXT`).
//    - `uart_tx` is a 31250 baud 8N1 MIDI-OUT serial line (idles high, survives `reset`).
// 4. Packing / valid ranges: `reg_sel = 0` selects the data port (bus `0xE0D0`), `reg_sel = 1` selects the
//    status/command port (bus `0xE0D2`); full 1-bit range is valid. `din`/`dout` carry raw 8-bit MPU/MIDI bytes.
`timescale 1ns / 1ps
`default_nettype none

module pc9821_mpu #(
    parameter integer SYS_CLOCK_HZ = 0
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        cs,
    input  wire        reg_sel,
    input  wire        wr,
    input  wire        rd,
    input  wire  [7:0] din,
    output wire  [7:0] dout,

    output wire        uart_tx,
    // Level-high while response/request data is pending, with a 1-cycle low re-poke gap when a push or pop
    // leaves another byte pending (mpu98ii.c:1101 `if ((mpu98.r.cnt) || (mpu98.intreq))`); IRQ6 by default
    // (mpu98ii.c:98 `mpuirqnum[4] = {3, 5, 6, 12}`).
    output wire        irq
);

  // uart_tx_V2's TX_CLK_MAX = SYS_CLOCK_HZ / 31250 - 1 must be at least 1.
  localparam integer SYS_CLOCK_MIN_HZ = 62_500;
  generate if (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ) begin : g_bad_sysclk
    pc9821_mpu_requires_sys_clock_hz_ge_62500 bad_sysclk ();
  end endgenerate
  // The timebase is set only by 0xC2-0xC8 (mpu98ii.c:603 `mpu98.inttimebase = cmd & 0x0f`), reset 5
  // (mpu98ii.c:186 `mpu98.inttimebase = 120 / 24`).
  localparam [3:0] TIMEBASE_MIN = 4'd2, TIMEBASE_MAX = 4'd8;

  wire cmd_wr = cs && wr && reg_sel;
  wire dat_wr = cs && wr && !reg_sel;
  wire dat_rd = cs && rd && !reg_sel;

  // 128 bytes; a byte is dropped when it is full (mpu98ii.h:6 `(1 << 7)`, mpu98ii.c:203
  // `if (r->cnt < MPU98_RECVBUFS)`).
  localparam integer RQ_DEPTH = 128;
  localparam integer RQ_AW    = $clog2(RQ_DEPTH);
  localparam integer TX_DEPTH = 32;
  // 5 ms at the reset tempo (mpu98ii.c:152 `mpu98.stepclock = (pccore.realclock * 5 / l)`); the Xe10's card
  // measures 4.96 (docs/probes/XE10Z-XE10.TXT:223 `d=05F3`).
  localparam [39:0] TICK_K = 40'(SYS_CLOCK_HZ) * 40'd5;
  localparam integer TICK_W = $clog2(TICK_K + 40'd16384) + 1;

  reg  [7:0]  rq [0:RQ_DEPTH-1];
  reg  [RQ_AW-1:0] rq_wr;
  reg  [RQ_AW-1:0] rq_rd;
  reg  [RQ_AW:0]   rq_cnt;
  reg         rq_repoke;

  (* ramstyle = "MLAB, no_rw_check" *) reg [7:0] txq [0:TX_DEPTH-1];
  reg  [4:0]  tx_wr;
  reg  [4:0]  tx_rd;
  reg  [5:0]  tx_cnt;
  reg         tx_go;
  reg  [7:0]  tx_byte;

  // An empty read returns the last byte (mpu98ii.c:1110 `return(mpu98.data)`), ACK after reset (mpu98ii.c:1178
  // `mpu98.data = MPUMSG_ACK`). MMD.COM's presence probe relies on it.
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
  reg  [7:0]  msg_buf [0:1];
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

  // Sequencer state: _MPU98II (mpu98ii.h:80 `} _MPU98II, *MPU98II;`).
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
  // Per track: the running status, then the message's two data bytes (a mark byte in the first).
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
  wire rq_pop   = dat_rd && !rq_empty;
  wire rq_room  = !rq_full || rq_pop;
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

  // Who takes a data byte: the command's phase, then the track being asked, then the conductor (mpu98ii.c:934
  // `if (mpu98.cmd.phase)`, :940 `if (mpu98.recvevent & MIDIE_STEP)`).
  localparam [1:0] RX_NONE = 2'd0, RX_STEP = 2'd1, RX_EVENT = 2'd2, RX_DATA = 2'd3;
  wire       host_exec = cmd_wr && !uart_mode;
  wire       dat_im    = dat_wr && !uart_mode;
  wire       dat_host  = dat_im && (phase != PH_IDLE);
  wire       dat_seq   = dat_im && (phase == PH_IDLE);
  // R7: a byte that cannot be taken yet is held.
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

  // A command from the host, or from the conductor, which gets no ACK (mpu98ii.c:1053 `phase = (*mpucmds[dat])(dat)`,
  // :900 `phase = (*mpucmds[data])(data)`).
  wire       ex_v   = host_exec || cond_exec;
  wire [7:0] ex_c   = host_exec ? din : sb;
  wire       ex_md  = ex_v && (ex_c[7:6] == 2'b00) && (ex_c[5:4] != 2'b11) && (ex_c[1:0] != 2'b00) && (ex_c[3:2] != 2'b11);
  wire       ex_stop  = ex_md && (ex_c[3:2] == 2'b01);
  wire       ex_start = ex_md && (ex_c[3:2] == 2'b10);
  wire       ex_ff    = host_exec && (din == 8'hFF);
  wire       ex_3f    = host_exec && (din == 8'h3F);
  wire       ex_95    = ex_v && (ex_c == 8'h95);
  wire       ex_b8    = ex_v && (ex_c == 8'hB8);
  wire       ex_short = ex_v && (ex_c[7:4] == 4'hD) && !ex_c[3];
  wire       ex_long  = ex_v && (ex_c == 8'hDF);
  wire       ex_follow = ex_v && (ex_c[7:4] == 4'hE) &&
                         ((ex_c[3:2] == 2'b11) || (ex_c[3:0] == 4'h0) || (ex_c[3:0] == 4'h1) || (ex_c[3:0] == 4'h2) ||
                          (ex_c[3:0] == 4'h4) || (ex_c[3:0] == 4'h6) || (ex_c[3:0] == 4'h7));

  // The message framer, for the host's 0xD0-0xD7/0xDF and the conductor's messages.
  wire       asm_host = dat_host && ((phase == PH_SHORT) || (phase == PH_LONG));
  wire       asm_v    = asm_host || c_asm;
  wire       asm_long = asm_host ? (phase == PH_LONG) : c_long;
  wire [7:0] ad       = asm_host ? din : sb;
  wire [7:0] a_rstat  = asm_host ? msg_status : cond_rstat;
  // Running status (mpu98ii.c:803 `cmd->data[0] = cmd->rstat`).
  wire       d_is_status = ad[7];
  wire [1:0] d_idx = (msg_pos == 2'd0) ? (d_is_status ? 2'd0 : 2'd1) : msg_pos;
  wire [1:0] d_len = (msg_pos == 2'd0)
                     ? short_len(d_is_status ? ad[7:4] : a_rstat[7:4]) : msg_len;
  wire       d_done = (d_len != 2'd0) && ((d_idx + 2'd1) >= d_len);
  wire [7:0] mb0_next = (msg_pos == 2'd0) ? (d_is_status ? ad : a_rstat) : msg_buf[0];
  wire [7:0] mb1_next = (msg_pos == 2'd2) ? msg_buf[1] : ad;
  // System messages: 0xF0 ends only at 0xF7, 0xF2/0xF3 at the third byte (mpu98ii.c:835 `if (data == 0xf7)`,
  // :843 `if (cmd->datapos >= 3)`).
  wire       long_end = long_first ? !((ad == 8'hF0) || (ad == 8'hF2) || (ad == 8'hF3)) :
                        (((long_head == 8'hF0) && (ad == 8'hF7)) ||
                         (((long_head == 8'hF2) || (long_head == 8'hF3)) &&
                          (long_pos >= 2'd2)));
  wire       asm_end  = asm_long ? long_end : ((d_len == 2'd0) || d_done);
  wire       a_rs_set = asm_v && !asm_long && (msg_pos == 2'd0) && d_is_status && (ad[7:4] != 4'hF);

  // The follow byte of 0xE0-0xEF (mpu98ii.c:921 `setmpucmdgroupe(cmd->cmd, data)`).
  wire       grp_host = dat_host && (phase == PH_FOLLOW);
  wire       grp_v    = grp_host || c_fol;
  wire [3:0] grp_c    = grp_host ? cmd_prev : cond_cmd;
  wire [7:0] grp_d    = grp_host ? din : sb;

  // BUSY is DRR (Roland MPU-401 Technical Reference Manual v1.5). A 0xFF/0x3F burst does not raise it on the Xe10's
  // card (docs/probes/MPUTEST-XE10.TXT:36 `busy=00000000`).
  reg  [5:0] burst_end;
  // A 0xFF/0x3F sends 0x7B to all 16 channels, a second one its own burst (mpu98ii.c:254 `sMessage[1] = 0x7b`).
  wire burst_last  = tx_push_burst && (burst_ch == 4'd15) && (burst_ph == 2'd2);
  wire burst_cmd   = ex_v && ((ex_c == 8'hFF) || (ex_c == 8'h3F));
  wire burst_next  = burst_last && (burst_more != 3'd0);
  wire burst_queue = burst_cmd && burst_on && !(burst_last && (burst_more == 3'd0));
  wire [2:0] burst_more_next = burst_more + {2'd0, burst_queue && (burst_more != 3'd7)}
                                          - {2'd0, burst_next};
  wire [5:0] host_cnt = tx_cnt - burst_end;
  wire tx_busy_level = (host_cnt >= 6'd16) || pend_valid || (snd_on && !tx_push_snd) || hold_v;
  wire [7:0] seq_byte;
  wire [7:0] tx_push_byte  = tx_push_burst ?
                               ((burst_ph == 2'd0) ? (8'hB0 + {4'd0, burst_ch}) :
                                (burst_ph == 2'd1) ? 8'h7B : 8'h00) :
                             tx_push_snd ? snd_buf[snd_pos] : tx_push_seq ? seq_byte : pend_byte;

  // Clock to host, with its four-phase dither (mpu98ii.c:165 `quarter + hclk_step1[data & 3][i]`, :127
  // `hclk_step1[4][4]`; docs/probes/XE10Z-XE10.TXT:224-230).
  reg [6:0] hclk_step_eff;
  always @(*) begin
    case (hclk_dither)
      2'd0:    hclk_step_eff = hclk_quarter;
      2'd1:    hclk_step_eff = hclk_quarter + ((hclk_phase == 2'd0) ? 7'd1 : 7'd0);
      2'd2:    hclk_step_eff = hclk_quarter + ((hclk_phase[0] == 1'b0) ? 7'd1 : 7'd0);
      default: hclk_step_eff = hclk_quarter + ((hclk_phase != 2'd3) ? 7'd1 : 7'd0);
    endcase
  end

  // At least 10, times the timebase unless 0x93 is on (mpu98ii.c:140 `l = mpu98.tempo * 2 * mpu98.reltempo / 0x40`,
  // :150 `l *= mpu98.inttimebase`).
  wire [15:0] tempo_prod = tempo * reltempo;
  wire [10:0] tempo_lr   = 11'(tempo_prod >> 5);
  wire [10:0] tempo_l    = (tempo_lr < 11'd10) ? 11'd10 : tempo_lr;
  wire [13:0] tick_l_next = fskreso ? {3'd0, tempo_l} : (14'(tempo_l) * 14'(timebase));
  // The clock runs for clock-to-host or play (mpu98ii.c:447 `if (!(mpu98.flag2 & MPUFLAG2_CLKTOHOST))`,
  // :547 `if (!(mpu98.flag1 & MPUFLAG1_PLAY))`).
  wire        tick_on  = hclk_on || play;
  wire [TICK_W-1:0] tick_sum = tick_acc + TICK_W'(tick_l);
  wire        tick     = tick_on && (40'(tick_sum) >= TICK_K);

  // The search, one phase a clock (mpu98ii.c:370 `tr_step();`, :372 `tr_nextsearch();`).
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
  // A track's end sends 0xFC to the host and stops the search (mpu98ii.c:321 `if (tr->data[0] == MIDI_STOP)`).
  // Star Cruiser 2's NMD.COM stops its song on the first one while the conductor is on.
  wire [7:0] fin_now   = tfin | (8'd1 << ft);
  wire       trk_end   = out_last && tfc[ft];
  wire       all_end   = trk_end;
  wire       tickp     = tick && play;
  wire       start_pass = tickp && (remainstep == 8'd0);
  wire [7:0] rs_add    = remainstep + {7'd0, tickp};
  wire [7:0] rs_next   = (ev_end && (rs_add != 8'd0)) ? (rs_add - 8'd1) : rs_add;

  // To MIDI OUT: a stored message, or a track end's 0xFC (mpu98ii.c:329 `cm_mpu98->write(cm_mpu98, tr->data[i])`,
  // :913 `cm_mpu98->write(cm_mpu98, MIDI_STOP)`).
  wire [1:0] o_slot    = (out_k == 2'd0) ? (tmark[ft] ? 2'd1 : 2'd0) : out_k;
  wire [7:0] trm_rd    = trm[{ft, seq_out ? o_slot : 2'd0}];
  assign seq_byte      = ((o_slot == 2'd0) && !trs_ok[ft]) ? 8'h00 : trm_rd;

  // What a sequencer data byte does (mpu98ii.c:940 `if (mpu98.recvevent & MIDIE_STEP)`, :875 `sendmpucond`).
  wire       rt_rs_c0  = trs_ok[ft] && (trm_rd[7:5] == 3'b110);
  wire       tk_step   = s_trk && (rx == RX_STEP);
  wire       tk_event  = s_trk && (rx == RX_EVENT);
  wire       tk_data   = s_trk && (rx == RX_DATA);
  wire       tk_cont   = (tk_step && (sb >= 8'hF0)) ||
                         (tk_event && ((sb[7:4] == 4'hF) || (!sb[7] && rt_rs_c0))) ||
                         (tk_data && (rx_rem == 2'd1));
  wire       c_fc      = c_cmdb && (sb == 8'hFC);
  // A conductor timing overflow goes on to the tracks, as MPU-401 firmware 1.5A does (MAME); NP2kai stops there
  // (mpu98ii.c:891 `cmd->phase &= ~(MPUCMDP_STEP | MPUCMDP_CMD)`).
  wire       cd_cont   = (c_stp && (sb >= 8'hF0)) || (c_cmdb && !ex_follow) || c_fol;
  wire       cont      = tk_cont || cd_cont;


  // Next states, one writer each (R2). The setters exclude each other: a byte is taken only while no search runs.
  wire       pend_set      = (dat_wr && uart_mode) || (asm_v && asm_long) || c_fc;
  wire [7:0] pend_set_byte = (dat_wr && uart_mode) ? din : (asm_v && asm_long) ? ad : 8'hFC;
  // R3: a second 0xFC stays pending while the first is queued; 0xFF/0x3F clears it.
  wire       fc_pend_next  = !(ex_ff || ex_3f) && ((fc_pend && !(fc_go && rq_room)) || all_end || c_fc);
  wire [7:0] rs_q          = (ex_start || seq_clr) ? 8'd0 : rs_next;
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

    // Each step restarts at the conductor (mpu98ii.c:371 `mpu98.intphase = 1`).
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
        // mpu98ii.c:302 `mpu98.intreq = MPUMSG_REQCOND`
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

    // A track's answer: step, event, data bytes (mpu98ii.c:942 `MIDIE_STEP`, :959 `MIDIE_EVENT`, :992 `MIDIE_DATA`).
    if (tk_step) begin
      tstep_n[ft] = (sb < 8'hF0) ? sb : 8'hF0;
      tlen_n[ft]  = 2'd0;
      tfc_n       = tfc & ~tbit;
      rx_n        = (sb < 8'hF0) ? RX_EVENT : RX_NONE;
    end
    else if (tk_evt_f) begin
      // F8 timing overflow, F9 measure end and FC track end are one byte long (mpu98ii.c:978 `case 0xf0:`,
      // :979 `tr->remain = 1`).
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
      // Running status (mpu98ii.c:983 `tr->data[0] = tr->rstat`).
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

    // A conductor byte: message bytes, or step, command and follow byte (mpu98ii.c:875 `sendmpucond`).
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

    // 0xB8 clears the play counters (mpu98ii.c:595 `mpu98.tr[i].step = 0`).
    if (ex_b8)
      for (q = 0; q < 8; q = q + 1) tstep_n[q] = 8'd0;

    // Stop play or 0xFF (mpu98ii.c:441 `mpu98.flag1 &= ~MPUFLAG1_PLAY`, :172 `mpu98.recvevent = 0`).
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

  // UART mode's 0xFF gets no ACK (MPU-401 manual 4.1 and 5.3; docs/probes/MPUTEST-XE10.TXT, MPUTEST-XE10-BYTES.TXT;
  // DOSBox-X). NP2kai sends one (todo/audio/mpu-midi-wire.md).
  wire cmd_ack     = cmd_wr && !uart_mode;
  wire hclk_tick_now = hclk_on && tick && (hclk_tick + 7'd1 == hclk_step_eff);
  wire hclk_fire   = hclk_kick || hclk_tick_now || hclk_owed;
  // R4: with an ACK and a tick in one cycle, the 0xFD follows the ACK (mpu98ii.c:364 `setrecvdata(MPUMSG_HCLK)`).
  // 0x94, 0xFF and 0x3F cancel it (mpu98ii.c:535 `mpu98.flag2 &= ~bit`, :184 `mpu98.flag2 = MPUFLAG2_RTAFF`).
  wire hclk_stop_cmd = (din == 8'h94) || (din == 8'hFF) || (din == 8'h3F);
  // The request commands answer a data byte after their ACK (mpu98ii.c:1063 `reqmpucmdgroupd(dat)`); A8-AA and AE
  // only ACK (mpu98ii.c:718 `reqmpucmdgroupd` has no case for them).
  wire       cmd_req     = ex_v && (ex_c[7:4] == 4'hA) && (ex_c[3:0] != 4'h8) && (ex_c[3:0] != 4'h9) &&
                           (ex_c[3:0] != 4'hA) && (ex_c[3:0] != 4'hE);
  // 0xAF = l / 2, at most 250 (mpu98ii.c:146 `curtempo = 250`); 0xAC version 1, 0xAD and 0xAB 0 (mpu98ii.c:737
  // `setrecvdata(1)`).
  wire [9:0] curtempo_w  = 10'(tempo_l >> 1);
  wire [7:0] curtempo    = (curtempo_w > 10'd250) ? 8'd250 : curtempo_w[7:0];
  wire [7:0] cmd_req_byte = (ex_c == 8'hAF) ? curtempo : (ex_c == 8'hAC) ? 8'h01 :
                            !ex_c[3] ? tstep[ex_c[2:0]] : 8'h00;
  // Next states for R2 single-writer groups: hclk_kick, hclk_tick, burst_*, snd_*.
  wire       grp_e7         = grp_v && (grp_c == 4'h7);
  wire       hclk_kick_next = ex_95;
  wire [6:0] hclk_tick_next = (grp_e7 || ex_95 || !hclk_on || hclk_tick_now) ? 7'd0 :
                              tick ? (hclk_tick + 7'd1) : hclk_tick;
  wire       burst_start    = burst_cmd && !burst_queue;
  wire       burst_on_next  = burst_start ? 1'b1 :
                              (tx_push_burst && (burst_ph == 2'd2) && (burst_ch == 4'd15) && !burst_next) ? 1'b0 :
                              burst_on;
  wire [3:0] burst_ch_next  = burst_start ? 4'd0 :
                              (tx_push_burst && (burst_ph == 2'd2)) ? (burst_ch + 4'd1) :
                              burst_ch;
  wire [1:0] burst_ph_next  = burst_start ? 2'd0 :
                              tx_push_burst ? ((burst_ph == 2'd2) ? 2'd0 : (burst_ph + 2'd1)) :
                              burst_ph;
  wire       snd_start      = asm_v && !asm_long && (d_len != 2'd0) && d_done;
  wire       snd_on_next    = snd_start ? 1'b1 :
                              burst_cmd ? 1'b0 :
                              (tx_push_snd && ((snd_pos + 2'd1) >= snd_len)) ? 1'b0 :
                              snd_on;
  wire [1:0] snd_pos_next   = (snd_start || burst_cmd) ? 2'd0 :
                              tx_push_snd ? (snd_pos + 2'd1) :
                              snd_pos;

  // One response byte a cycle: ACK, request data, 0xFD, 0xFC.
  wire rq_blk_fd   = cmd_ack || rqd_pend;
  wire fc_go       = fc_pend && !rq_blk_fd && !hclk_fire;
  wire rq_push     = (cmd_ack || rqd_pend || hclk_fire || fc_pend) && rq_room;
  wire [7:0] rq_push_byte = cmd_ack ? 8'hFE : rqd_pend ? rqd_byte : hclk_fire ? 8'hFD : 8'hFC;

  // A track's or the conductor's request is read after the queue (mpu98ii.c:1097 `else if (mpu98.intreq)`).
  wire [7:0] intreq_byte = {4'hF, intreq_b};
  wire       pend_now    = !rq_empty || intreq_v;
  assign dout = reg_sel ? {!pend_now, tx_busy_level, 6'b000000}
                        : (!rq_empty ? rq_head : intreq_v ? intreq_byte : dat_latch);
  // Raised by an ACK, a 0xFD, a request and a read that leaves one (mpu98ii.c:1059, :365, :304, :335, :1102
  // `mpu98ii_int();`). Withdrawn while masked (docs/probes/MPUTEST-XE10.TXT
  // `pend=9841 after=9801`).
  wire       req_take    = dat_rd && rq_empty && intreq_v;
  wire [RQ_AW:0] rq_cnt_next = rq_cnt + (RQ_AW+1)'(rq_push) - (RQ_AW+1)'(rq_pop);
  wire       seq_clr     = ex_ff || ex_stop || ex_3f;
  // R3: a request set in the cycle it is read stays; a stop or reset clears it.
  wire       intreq_v_next = !seq_clr && (req_set || (intreq_v && !req_take));
  wire       pend_next   = (rq_cnt_next != '0) || intreq_v_next;
  // One low cycle makes a new edge (NP2kai io/pic.c:238 `pi[0].irr |= bit`).
  assign irq  = pend_now && !rq_repoke;

  wire       line_tx;
  wire       line_busy;
  wire       line_wr = tx_go && !line_busy;
  uart_tx_V2 #(.SYS_CLOCK_HZ(SYS_CLOCK_HZ), .uart_freq(31250)) line (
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
      for (i = 0; i < 2; i = i + 1) msg_buf[i] <= 8'h00;
      for (i = 0; i < 3; i = i + 1) snd_buf[i] <= 8'h00;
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

      hclk_kick <= hclk_kick_next;
      // 0xFF/0x3F cancel any queued/kicked/ticked 0xFD; 0x94 cancels only a same-cycle periodic tick
      // (a kick from an earlier 0x95 is already owed: NP2kai cbus/mpu98ii.c:364, :1054).
      hclk_owed <= rq_room && rq_blk_fd && !(ex_ff || ex_3f) &&
                   (hclk_owed || hclk_kick || (hclk_tick_now && !(cmd_ack && hclk_stop_cmd)));
      // R3, R4: a request waits behind its own ACK and stays pending while the response queue has no room.
      rqd_pend <= !(ex_ff || ex_3f) && (cmd_req || (rqd_pend && (cmd_ack || !rq_room)));
      if (cmd_req) rqd_byte <= cmd_req_byte;
      // A tempo change takes effect at the next clock (mpu98ii.c:355 `NEVENT_RELATIVE`).
      if (!tick_on || tick) tick_l <= tick_l_next;
      // Starting a clock that already runs does not restart it (mpu98ii.c:553 `if (!nevent_iswork(NEVENT_MIDIINT))`).
      tick_acc <= !tick_on ? '0 : tick ? TICK_W'(40'(tick_sum) - TICK_K) : tick_sum;
      // The first tick comes at once: MMD.COM waits for 0xFD inside 4000 `out 0x5F` (CS:0x167E).
      hclk_tick <= hclk_tick_next;
      if (hclk_on && hclk_tick_now) hclk_phase <= hclk_phase + 2'd1;

      burst_more <= burst_more_next;
      burst_on   <= burst_on_next;
      burst_ch   <= burst_ch_next;
      burst_ph   <= burst_ph_next;

      snd_on     <= snd_on_next;
      snd_pos    <= snd_pos_next;

      // R3: a byte queued as the previous one leaves stays; 0xFF/0x3F cancel pending TX byte.
      pend_valid <= !(ex_ff || ex_3f) && (pend_set || (pend_valid && !tx_push_pend));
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

      // In UART mode only 0xFF is taken (mpu98ii.c:1068 `if (dat == 0xff)`).
      if (host_exec) begin
        // Unknown commands are ACKed too (mpu98ii.c:421 `mpucmd_xx`): MMD.COM's wait for it has no timeout.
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

      if (ex_v) begin
        case (ex_c)
          8'hFF: begin
            msg_status <= 8'd0; msg_pos <= 2'd0; msg_len <= 2'd0;
            long_first <= 1'b1; long_pos <= 2'd0;
            // mpu98ii.c:170 `setdefaultcondition`; hclk_cnt only clears at reset (mpu98ii.c:1174
            // `ZeroMemory(&mpu98, sizeof(mpu98))`).
            hclk_on    <= 1'b0; hclk_quarter <= 7'd60; hclk_dither <= 2'd0;
            tempo <= 8'd100; reltempo <= 8'h40; timebase <= 4'd5; fskreso <= 1'b0;
            cond_on <= 1'b0; acttr <= 8'h00;
          end
          8'h3F: begin
            uart_mode <= 1'b1;
            msg_status <= 8'd0; msg_pos <= 2'd0; msg_len <= 2'd0;
            long_first <= 1'b1; long_pos <= 2'd0;
            hclk_on    <= 1'b0; cond_on <= 1'b0; acttr <= 8'h00;
          end
          8'h95: begin
            hclk_on    <= 1'b1;
          end
          // 0xB1 clears the relative tempo (mpu98ii.c:584 `mpu98.reltempo = 0x40`), 0x92/0x93 set the FSK resolution
          // (mpu98ii.c:530 `bit = 1 << ((cmd >> 1) & 7)`).
          8'hB1: reltempo <= 8'h40;
          8'h92, 8'h93: fskreso <= ex_c[0];
          // 0xC2-0xC8: 48-192 clocks per quarter (mpu98ii.c:603 `mpu98.inttimebase = cmd & 0x0f`).
          8'hC2, 8'hC3, 8'hC4, 8'hC5, 8'hC6, 8'hC7, 8'hC8: timebase <= ex_c[3:0];
          8'h94: hclk_on <= 1'b0;
          // 0x8E/0x8F conductor off/on (mpu98ii.c:518 `8E: Conductor / off`).
          8'h8E, 8'h8F: cond_on <= ex_c[0];
          default: ;
        endcase
        // D0-D7 short message, DF system message; D8-DE do nothing (mpu98ii.c:704 `mpucmd_xx`).
        if (ex_short || ex_long) begin
          msg_pos    <= 2'd0;
          long_first <= 1'b1;
          long_pos   <= 2'd0;
        end
        // 0x0A/0x0B start play, 0x05-0x07 stop (mpu98ii.c:439 `switch((cmd >> 2) & 3)`).
      end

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
          else if (msg_pos == 2'd1) begin
            msg_buf[1] <= ad;
          end
          if ((d_len != 2'd0) && d_done) begin
            snd_buf[0] <= mb0_next;
            snd_buf[1] <= mb1_next;
            snd_buf[2] <= ad;
            snd_len    <= d_len;
          end
          else if (d_len != 2'd0) begin
            msg_pos <= d_idx + 2'd1;
          end
        end
        if (asm_end && asm_host) phase <= PH_IDLE;
      end
      if (a_rs_set && asm_host) msg_status <= ad;

      if (grp_v) begin
        case (grp_c)
          // 0xE0 tempo, which resets the relative one; 0xE1 relative tempo (mpu98ii.c:755 `mpu98.reltempo = 0x40`,
          // :760 `mpu98.reltempo = data`).
          4'h0: begin
            tempo    <= grp_d;
            reltempo <= 8'h40;
          end
          4'h1: reltempo <= grp_d;
          4'h7: begin
            hclk_quarter <= (grp_d[7:2] == 6'd0) ? 7'd64 : {1'b0, grp_d[7:2]};
            hclk_dither  <= grp_d[1:0];
            // The dither phase is not reset (mpu98ii.c:167 `mpu98.hclk_rem = 0`; docs/probes/XE10Z-XE10.TXT:224-230).
          end
          // 0xEC active tracks (mpu98ii.c:780 `mpu98.acttr = data`).
          4'hC: acttr <= grp_d;
          default: ;
        endcase
      end

      if (seq_clr) begin
        hold_v <= 1'b0;
      end else if (new_hold) begin
        hold_v <= 1'b1;
        hold_b <= din;
      end else if (take_hold) begin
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

  // synthesis translate_off
  always @(posedge clk) begin
    if (SYS_CLOCK_HZ < SYS_CLOCK_MIN_HZ)
      $fatal(1, "pc9821_mpu: SYS_CLOCK_HZ %0d below the declared %0d", SYS_CLOCK_HZ, SYS_CLOCK_MIN_HZ);
    if (cs && wr && rd)
      $fatal(1, "pc9821_mpu: a write and a read strobe in one cycle");
    if (!reset) begin
      if (rq_cnt > RQ_DEPTH[RQ_AW:0]) $fatal(1, "pc9821_mpu: response queue count %0d over %0d", rq_cnt, RQ_DEPTH);
      if (tx_cnt > TX_DEPTH[5:0])     $fatal(1, "pc9821_mpu: transmit queue count %0d over %0d", tx_cnt, TX_DEPTH);
      if (burst_end > tx_cnt)         $fatal(1, "pc9821_mpu: burst_end %0d over the queue count %0d", burst_end, tx_cnt);
      if (msg_pos > 2'd2)             $fatal(1, "pc9821_mpu: msg_pos %0d outside 0..2", msg_pos);
      if (snd_on && snd_pos > 2'd2)   $fatal(1, "pc9821_mpu: snd_pos %0d outside 0..2 while sending", snd_pos);
      if (timebase < TIMEBASE_MIN || timebase > TIMEBASE_MAX)
        $fatal(1, "pc9821_mpu: timebase %0d outside %0d..%0d", timebase, TIMEBASE_MIN, TIMEBASE_MAX);
    end
  end
  // synthesis translate_on

endmodule

`default_nettype wire
