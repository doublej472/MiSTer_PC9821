#!/usr/bin/env python3
"""check_event_inv.py -- prove single-cycle event conservation (docs/dev/single-cycle-event-discipline.md
R3-R7) over the REAL text of four event-carrying devices, every input free on every clock, so any
two events may coincide in any cycle. The properties and their ghost state are pasted into a COPY
of each module; yosys `sat -tempinduct` proves them by induction from a reset.

  fdc  pc9821_fdc's interrupt causes: a drive's pending status (pend[k]) is raised by every change,
       ready or completion event of drive k, and falls only at the last result read of the SENSE
       INTERRUPT STATUS that accepted drive k, with no event of drive k at or after that accept;
       the INT flag (int_q) falls only by a data-port access or a controller reset, and a ready
       event is presented (int_q) or deferred (int_def) the cycle after it, the deferred one
       held until presented or reset.
  pit  pc9821_pit's OUT events and pending registers, per channel: a terminal-count OUT event
       drives OUT the next cycle; a control-word or count-write OUT event that differs from it
       is shown the cycle after (out_pend), unless a later event of the channel supersedes it;
       a latched status or count, and a pending mode-2 count, fall only at their consumer (a
       read, the terminal count) or a mode set.
  kbd  pc9821_kbd's key path: bytes enqueued = bytes delivered + fifo_cnt (and head - tail),
       a typematic pair once started is pushed whole (break then make) unless the key is
       released, replaced or the keyboard reset; no pair starts in or after an inhibit write;
       a delivered byte stays in rx_latch with RXRDY until the 0x41 read, a reset, or (a
       response byte) the next command write.
  mpu  pc9821_mpu's response queue: every ACK is queued in its cycle and every clock-to-host
       tick's 0xFD is queued or owed (one rq write per cycle), dropped only at a full queue; the
       queue count is writes - reads; a track or conductor request stays until its read (R3).
       The bus is pc9821_iobus's (one port's strobes five cycles apart) and the tempo clock
       ticks at most once in sixteen cycles (see MPU_PROPS).
  mpu_req, mpu_fc  (expected to fail: a counterexample each, docs/dev/testing.md) the same
       accounting for the request commands' data byte and the data end's 0xFC.

Each proof also runs bounded from the reset to witness that the coincidences it is about are
reachable (a vacuity check); a plant is caught only by a reachable trace (bounded, not induction).

--selftest plants, per proof, bugs of the class it guards (each must make the proof FAIL).
--proof NAME runs one proof (fdc, pit, kbd, mpu, mpu_req, mpu_fc; default all); --no-reach skips
the witnesses.

Run it under a memory cap (docs/dev/testing.md).

  python3 tools/formal/check_event_inv.py [--proof NAME] [--selftest]
"""
import os
import resource
import subprocess
import sys
import tempfile
import time

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FDC = "src/pc9821/storage/pc9821_fdc.sv"
PIT = "src/pc9821/timers/pc9821_pit.sv"
KBD = "src/pc9821/input/pc9821_kbd.sv"
MPU = "src/pc9821/core/pc9821_mpu.sv"
UART = "src/common/uart_tx_V2.v"

FDC_PROPS = r"""
  // ---- check_event_inv.py fdc (pasted into a copy; never in the tree) ----
  wire       g_sis_acc = cs && wr && (addr == A_DATA) && (st == ST_IDLE) && (x_st == X_IDLE) &&
                         (din[4:0] == 5'h08) && (|pend);
  wire       g_fin_rd  = cs && (st == ST_RESULT) && rd && (addr == A_DATA) &&
                         (res_idx + 3'd1 >= res_len);
  wire [3:0] g_ev      = {2'b00, chg_ev | rdy_ai};
  wire [3:0] g_done    = int_done ? (4'd1 << mv_drv) : 4'd0;
  wire [3:0] g_new     = g_ev | g_done;
  wire       g_ctl_rst = cs && wr && (addr == A_DOR) &&
                         (|((ctrlreg ^ din) & 8'h10) || (|((ctrlreg ^ din) & 8'h80) && din[7]));
  wire       reset_w   = reset;
  // g_newer[k]: an event of drive k at or after the accept of the SIS being answered.
  reg  [3:0] g_newer;
  reg        g_v;
  reg  [3:0] q_pend, q_ok, q_raise;
  reg        q_intq, q_def, q_rdy, q_done, q_done_def, q_acc, q_rst;
  integer gk;
  always @(posedge clk) begin
    g_v <= !reset;
    for (gk = 0; gk < 4; gk = gk + 1) begin
      if (reset) g_newer[gk] <= 1'b0;
      else if (g_sis_acc && (pend_drv == gk[1:0])) g_newer[gk] <= g_new[gk];
      else g_newer[gk] <= g_newer[gk] | g_new[gk];
      q_ok[gk] <= g_fin_rd && res_pop && (res_drv == gk[1:0]) && !g_newer[gk] && !g_new[gk];
    end
    q_pend     <= pend;
    q_raise    <= g_ev | g_done;
    q_intq     <= int_q;
    q_def      <= int_def;
    q_rdy      <= int_rdy;
    q_done     <= int_done;
    q_done_def <= done_def;
    q_acc      <= int_acc;
    q_rst      <= int_rst;
  end
  wire a_e1 = ((q_raise & ~pend) == 4'd0);
  wire a_e2 = ((q_pend & ~pend & ~q_ok) == 4'd0);
  wire a_e3 = !(q_intq && !int_q) || q_acc || q_rst;
  wire a_e4 = !(q_rdy || q_done) || int_q || int_def;
  wire a_e5 = !(q_def && !int_def) || int_q || q_rst;
  wire a_e6 = !q_done_def || int_def;
  wire a_s1 = !((st == ST_RESULT) && res_pop) || (res_renewed == g_newer[res_drv]);
  wire a_s3 = (x_st == X_IDLE) || (st == ST_IDLE);
  wire a_s4 = !((st == ST_EXEC) && exec_res && res_pop);
  always @* begin
    if (!reset && g_v) begin
      // E1: every change, ready or completion event leaves its drive's cause pending.
      assert (a_e1);
      // E2: a pending cause falls only by its SENSE INTERRUPT STATUS, with no newer event of that drive.
      assert (a_e2);
      // E3: the INT flag falls only by a data-port access or a controller reset.
      assert (a_e3);
      // E4: every ready or completion event is presented or deferred the next cycle (set-wins over the reset).
      assert (a_e4);
      // E5: a deferred interrupt falls only when it is presented or the controller resets.
      assert (a_e5);
      // E6: a head-move completion during an active command/result defers so later result reads cannot drop IRQ.
      assert (a_e6);
    end
    if (!reset) begin
      // Strengthening: a SIS result phase holds whether its drive was renewed.
      assert (a_s1);
      assert (a_s3);
      assert (a_s4);
    end
  end
"""

FDC_PLANTS = [
    # an event in the SIS accept cycle is not carried into the result phase.
    (FDC, "res_renewed <= (!pend_drv[1] && fdd_ev[pend_drv[0]]) || (cb_tail_end && (mv_drv == pend_drv));",
     "res_renewed <= 1'b0;"),
    # an event during the result phase no longer renews the status
    (FDC, "if ((chg_ev[k] || rdy_ai[k]) && (st == ST_RESULT) && res_pop && (res_drv == k[1:0]))",
     "if (chg_ev[k] && (st == ST_RESULT) && res_pop && (res_drv == k[1:0]))"),
    # clear-wins on the INT flag (R3)
    (FDC, "int_q   <= (int_q & ~(int_acc | int_rst)) | int_set;",
     "int_q   <= int_set ? !(int_acc | int_rst) : (int_q & ~(int_acc | int_rst));"),
    # the deferred ready interrupt dropped by the controller reset in its own cycle
    (FDC, "int_def <= (int_def & ~(poll_idle | int_rst)) | ((int_rdy & ~poll_idle) | done_def);",
     "int_def <= (int_def & ~(poll_idle | int_rst)) | (((int_rdy & ~poll_idle) | done_def) & ~int_rst);"),
    # head-move completion during a command/result is not deferred, so result reads drop its IRQ
    (FDC, "int_def <= (int_def & ~(poll_idle | int_rst)) | ((int_rdy & ~poll_idle) | done_def);",
     "int_def <= (int_def & ~(poll_idle | int_rst)) | (int_rdy & ~poll_idle);"),
    # the result read clears the drive's cause even when renewed
    (FDC, "if (res_pop && !res_renewed) pend[res_drv] <= 1'b0;", "if (res_pop) pend[res_drv] <= 1'b0;"),
]

PIT_DECL = r"""
  // ---- check_event_inv.py pit probes (pasted into a copy; never in the tree) ----
  reg g_tev [0:2];
  reg g_tval [0:2];
  reg g_wl;
  reg [1:0] g_wl_ch;
  reg [15:0] g_wl_val;
  integer ch;
"""

PIT_PROBE = r"""        armed[ch] <= arm_load[ch] || (armed[ch] && !arm_clear[ch]);
        g_tev[ch] <= t_out_ev[ch]; g_tval[ch] <= t_out_val[ch];
        g_wl <= write_load; g_wl_ch <= addr; g_wl_val <= write_val;
"""

PIT_PROPS = r"""
  // ---- check_event_inv.py pit (pasted into a copy; never in the tree) ----
  wire reset_w = !rst_n;
  reg  g_v;
  reg  q_tick;
  always @(posedge clk) begin
    g_v    <= rst_n;
    q_tick <= rst_n && pit_tick;
  end
  // The input clock never ticks on two adjacent clk_sys cycles (INPUT_CLOCK_HZ < SYS_CLOCK_HZ / 2).
  wire a_tick = !(q_tick && pit_tick);
  always @* if (rst_n) assert (a_tick);
"""

PIT_CH = r"""
  wire       cw_mode_GC  = cs && wr && (addr == 2'd3) && (din[7:6] == GC) && (din[5:4] != 2'd0);
  wire       cw_latch_GC = cs && wr && (addr == 2'd3) && (din[7:6] == GC) && (din[5:4] == 2'd0);
  wire       rd_ch_GC    = cs && rd && (addr == GC);
  // owe_GC: a write event's OUT value not yet shown (a terminal-count event the same cycle went first).
  reg        owe_GC, owe_val_GC;
  reg        q_out_GC, q_mode0_GC, q_stp_GC, q_rl_GC, q_pl_GC, q_cw_GC, q_cwl_GC, q_rd_GC, q_tc_GC, q_tc0_GC, q_rlat_GC;
  reg [15:0] q_pv_GC;
  reg        q_cwv_GC, q_m01_GC, q_m3_GC, q_bcd_GC, q_lsb_GC;
  // A two-byte count's first byte in mode 0 (8254 datasheet: it disables counting and sets OUT low).
  wire       lsb_ev_GC = cs && wr && (addr == GC) && (rw_mode[GC] == 2'd3) && !lsb_written[GC] && (mode[GC] == 3'd0);
  // The write OUT events by the 8254 datasheet: a control word sets OUT high, low for mode 0; a mode-0
  // count's first byte sets OUT low; a count write that loads in mode 0 or 1, or a mode-3 count of 1
  // (docs/probes/KIT14-XE10-PITY.TXT PM3L1_0), sets OUT low (the cycle after the write, aligned with g_*).
  wire       sw_ev_GC  = q_cw_GC || q_lsb_GC ||
                         (g_wl && (g_wl_ch == GC) && (q_m01_GC || (q_m3_GC && (g_wl_val == 16'd1))));
  wire       sw_val_GC = q_cw_GC && q_cwv_GC;
  always @(posedge clk) begin
    if (!rst_n || !g_v) owe_GC <= 1'b0;
    else if (sw_ev_GC) begin
      owe_GC     <= g_tev[GC] && (sw_val_GC != g_tval[GC]);
      owe_val_GC <= sw_val_GC;
    end else owe_GC <= owe_GC && g_tev[GC] && (owe_val_GC != g_tval[GC]);
    q_out_GC   <= output_ff[GC];
    q_mode0_GC <= running[GC] && (mode[GC] == 3'd0);
    q_tc0_GC   <= pit_tick && running[GC] && (mode[GC] == 3'd0) && (count[GC] == 16'd1) && !output_ff[GC];
    q_tc_GC    <= pit_tick && running[GC] && (mode[GC] == 3'd2) && m2_term[GC];
    q_stp_GC   <= read_stat_pend[GC];
    q_rl_GC    <= read_latched[GC];
    q_rlat_GC  <= read_latched[GC] || read_latch_2nd[GC];
    q_pl_GC    <= pend_load[GC];
    q_pv_GC    <= reload[GC];
    q_cw_GC    <= cw_mode_GC;
    q_cwl_GC   <= cw_latch_GC;
    q_rd_GC    <= rd_ch_GC;
    q_cwv_GC   <= (din[3:1] != 3'd0);
    q_m01_GC   <= (mode[GC] == 3'd0) || (mode[GC] == 3'd1);
    q_m3_GC    <= (mode[GC] == 3'd3);
    q_bcd_GC   <= bcd[GC];
    q_lsb_GC   <= lsb_ev_GC;
  end
  // T1: a terminal-count OUT event drives OUT the next cycle, whatever coincides with it.
  wire a_t1_GC = !g_tev[GC] || (output_ff[GC] == g_tval[GC]);
  // T2: a write OUT event (datasheet, sw_ev) with no terminal count beside it drives OUT the next cycle.
  wire a_t2_GC = !(sw_ev_GC && !g_tev[GC]) || (output_ff[GC] == sw_val_GC);
  // T3: an owed write value is shown the first cycle with no new event (only a later write supersedes it).
  wire a_t3_GC = !(owe_GC && !sw_ev_GC && !g_tev[GC]) || (output_ff[GC] == owe_val_GC);
  // T4: mode 0 (IRQ0): the terminal count raises OUT the next cycle, coincident writes included,
  // and no terminal-count event lowers it (only a write does).
  wire a_t4_GC = !q_tc0_GC || output_ff[GC];
  wire a_t5_GC = !(q_mode0_GC && g_tev[GC]) || g_tval[GC];
  // P1: a latched status falls only by a read of the channel or a mode set (R7).
  wire a_p1_GC = !(q_stp_GC && !read_stat_pend[GC]) || q_rd_GC || q_cw_GC;
  // P2: a latched count falls only by a read of the channel or a mode set.
  wire a_p2_GC = !(q_rl_GC && !read_latched[GC]) || q_rd_GC || q_cw_GC;
  // P3: a pending mode-2 count falls only by its terminal count, which loads it, or a mode set.
  wire a_p3_GC = !(q_pl_GC && !pend_load[GC]) || q_cw_GC || (q_tc_GC && (reload[GC] == q_pv_GC));
  // P4: every count write is taken: loaded, or pending (a later write in a pending period replaces it).
  wire [15:0] p4_exp_GC = q_m3_GC ? mode3_hlo(g_wl_val, q_bcd_GC) : g_wl_val;
  wire a_p4_GC = !(g_wl && (g_wl_ch == GC)) ||
              (loaded[GC] && (reload[GC] == p4_exp_GC) && !pend_load[GC]) ||
              (pend_load[GC] && (reload[GC] == g_wl_val));
  // Strengthening: a pending count only in mode 2 on a loaded running channel.
  wire a_s1_GC = !pend_load[GC] || ((mode[GC] == 3'd2) && loaded[GC] && running[GC]);
  always @* begin
    if (rst_n && g_v) begin
      assert (a_t1_GC); assert (a_t2_GC); assert (a_t3_GC); assert (a_t4_GC); assert (a_t5_GC);
      assert (a_p1_GC); assert (a_p2_GC); assert (a_p3_GC); assert (a_p4_GC);
    end
    if (rst_n) assert (a_s1_GC);
  end
"""


PIT_PROPS += "".join(PIT_CH.replace("GC", str(c)) for c in range(3))

PIT_PLANTS = [
    # the coincident write's OUT value dropped instead of owed (R4)
    (PIT, "            out_pend[ch]     <= (w_out_val[ch] != t_out_val[ch]);",
     "            out_pend[ch]     <= 1'b0;"),
    # write-wins over the terminal count: the TC's OUT edge is lost
    (PIT, "        if (t_out_ev[ch]) begin\n          output_ff[ch] <= t_out_val[ch];",
     "        if (t_out_ev[ch] && !w_out_ev[ch]) begin\n          output_ff[ch] <= t_out_val[ch];"),
    # a mode-0 count write in a terminal-count cycle loses its OUT low (suppressed, not merged: R5)
    (PIT, "            if ((mode[ch] == 3'd0) || (mode[ch] == 3'd1) || ((mode[ch] == 3'd3) && (write_val == 16'd1))) begin",
     "            if (((mode[ch] == 3'd0) || (mode[ch] == 3'd1) || ((mode[ch] == 3'd3) && (write_val == 16'd1))) &&\n"
     "                !t_out_ev[ch]) begin"),
    # the status latch cleared by a free-running event (R7: only its consumer clears it)
    (PIT, "      if (cs && rd && addr != 2'd3) begin",
     "      if (pit_tick) read_stat_pend[0] <= 1'b0;\n      if (cs && rd && addr != 2'd3) begin"),
    # the terminal count's pending load drops a count written in the same cycle
    (PIT, "          if (write_load && (mode[ch] == 3'd2) && running[ch] && loaded[ch]) begin",
     "          if (write_load && (mode[ch] == 3'd2) && running[ch] && loaded[ch] && !(pit_tick && m2_term[ch])) begin"),
]

KBD_PROPS = r"""
  // ---- check_event_inv.py kbd (pasted into a copy; never in the tree) ----
  wire reset_w = !rst_n;
  wire g_enq = !kbd_reset_now && enqueue_key;
  wire g_deq = !kbd_reset_now && deliver_key;
  wire g_cancel = kbd_reset_now ||
                  (ev2_valid && !ev2_lock && ev2_pressed && event_enqueue && !tap_event && !nonrep(ev2_code)) ||
                  (ev2_valid && !ev2_lock && !ev2_pressed && (ev2_code == rep_key));
  wire [7:0] g_del_byte = deliver_resp ? resp_byte : fifo[fifo_tail];
  reg        g_v;
  reg  [4:0] q_cnt;
  reg        q_enq, q_deq, q_krst, q_ovr, q_cancel, q_push, q_inh, q_inh_wr;
  reg  [1:0] q_rp, q_rc;
  reg        q_rxrdy, q_read, q_rclr, q_deliv, q_dresp, q_rload;
  reg  [7:0] q_rx, q_db;
  always @(posedge clk) begin
    g_v      <= rst_n;
    q_cnt    <= fifo_cnt;
    q_enq    <= g_enq;
    q_deq    <= g_deq;
    q_krst   <= kbd_reset_now;
    q_ovr    <= st_overrun;
    q_cancel <= g_cancel;
    q_push   <= repeat_push;
    q_rp     <= rep_pend;
    q_inh    <= repeat_inhibit;
    q_inh_wr <= inhibit_wr;
    q_rc     <= resp_count;
    q_rxrdy  <= status_reg[1];
    q_read   <= st_read;
    q_rclr   <= st_resp_clear;
    q_deliv  <= st_deliver;
    q_dresp  <= deliver_resp;
    q_rload  <= resp_load;
    q_rx     <= rx_latch;
    q_db     <= g_del_byte;
  end
  // K1: the key FIFO's count is bytes enqueued - bytes delivered (one of each in a cycle both happen), a reset empties it.
  wire a_k1 = q_krst ? (fifo_cnt == 5'd0) : (fifo_cnt == q_cnt + {4'd0, q_enq} - {4'd0, q_deq});
  // K2: no byte is enqueued into a full FIFO; the FIFO pointers agree with the count.
  wire a_k2 = (fifo_cnt <= 5'd16) && (fifo_cnt[3:0] == fifo_head - fifo_tail) && !(g_enq && !g_deq && (fifo_cnt == 5'd16));
  // K3: a key event is enqueued or flagged as an overrun (status bit 4), never silently dropped.
  wire a_k3 = !q_ovr || status_reg[4];
  // K4: a typematic pair once due is pushed whole, break then make: rep_pend steps down only by its push,
  // and a pending pair is withdrawn only by its key's release, a new key or the keyboard reset.
  wire a_k4 = (rep_pend != 2'd3) &&
              (!(q_rp != 2'd0 && rep_pend != q_rp) || q_cancel || (q_push && (rep_pend == q_rp - 2'd1))) &&
              (!(q_push && !q_cancel) || (rep_pend == q_rp - 2'd1));
  // K5: a pair starts (rep_pend 0 -> 2) only with repeat not inhibited and no inhibit write in that cycle.
  wire a_k5 = !((q_rp == 2'd0) && (rep_pend != 2'd0)) || ((rep_pend == 2'd2) && !q_inh && !q_inh_wr);
  // K6: a delivered byte lands in rx_latch with RXRDY set; RXRDY falls only by the 0x41 read, a command
  // write over a response, or the reset; an unread byte is never overwritten.
  wire a_k6 = !(q_deliv && !q_krst) || (status_reg[1] && (rx_latch == q_db));
  wire a_k7 = !(q_rxrdy && !status_reg[1]) || q_read || q_rclr || q_krst;
  wire a_k8 = !(q_rxrdy && status_reg[1]) || (rx_latch == q_rx);
  // K9/K10: a response byte count falls only by its delivery, one byte each, a new command's response, or the reset.
  wire a_k9 = !((q_rc != 2'd0) && (resp_count != q_rc)) || q_rload || q_krst || (q_dresp && (resp_count == q_rc - 2'd1));
  wire a_k10 = !(q_dresp && !q_rload && !q_krst) || (resp_count == q_rc - 2'd1);
  // Strengthening: a presented response byte is unread.
  wire a_s1 = !rx_is_resp || status_reg[1];
  // Strengthening: a pending pair has a key.
  wire a_s2 = (rep_pend == 2'd0) || (rep_key != 8'hFF);
  always @* begin
    if (rst_n && g_v) begin
      assert (a_k1); assert (a_k3); assert (a_k4); assert (a_k5);
      assert (a_k6); assert (a_k7); assert (a_k8); assert (a_k9); assert (a_k10);
    end
    if (rst_n) begin
      assert (a_k2); assert (a_s1); assert (a_s2);
    end
  end
"""

# key_state (128 x 8, M10K) and the translation ROM (1024 x 8) are cut to free reads: they decide
# only which code an event carries and whether it is a make or a break, so a free read raises every
# event pattern the real tables can (and more); the FIFO (16 x 8) is kept.
KBD_EDITS = [
    (KBD, "    rom_q     <= kbd_lut[{ps2_key[8], ps2_key[7:0]}];\n",
     "    rom_q     <= {g_any_code, g_any_code};\n"),
    (KBD, "  reg [1:0][7:0] rom_q;\n", "  reg [1:0][7:0] rom_q;\n  wire [7:0] g_any_code;  // free (stub)\n"),
    (KBD, "    key_q <= key_state[k_raddr];\n", "    key_q <= g_any_key;\n"),
    (KBD, "  reg [7:0] key_q;\n", "  reg [7:0] key_q;\n  wire [7:0] g_any_key;  // free (stub)\n"),
]

KBD_PLANTS = [
    # the inhibit write clears the pending count, a typematic update in its cycle re-arms it
    (KBD, "              repeat_inhibit <= (din == 8'h70);\n",
     "              repeat_inhibit <= (din == 8'h70);\n              if (din == 8'h70) rep_pend <= 2'd0;\n"),
    # the inhibit write's cycle not excluded: the repeat counter carries and a pair starts in it
    (KBD, "  assign rep_count = !rep_load && (rep_pend == 2'd0) && !repeat_inhibit && !inhibit_wr;",
     "  assign rep_count = !rep_load && (rep_pend == 2'd0) && !repeat_inhibit;",
     "          if (!repeat_inhibit && !inhibit_wr) begin", "          if (!repeat_inhibit) begin"),
    # enqueue + deliver in one cycle counted as an enqueue only (R4)
    (KBD, "          2'b10:   fifo_cnt <= fifo_cnt + 5'd1;", "          2'b10, 2'b11: fifo_cnt <= fifo_cnt + 5'd1;"),
    # a break pushed into a full FIFO (the delivery beside it not required)
    (KBD, "  wire fifo_can_enqueue = (fifo_cnt < 5'd16) || deliver_key;",
     "  wire fifo_can_enqueue = (fifo_cnt <= 5'd16);"),
    # the read clears RXRDY over a delivery in the same cycle (clear-wins, R3)
    (KBD, "                     | (st_deliver ? KST_RXRDY : 8'h00));",
     "                     | ((st_deliver && !st_read) ? KST_RXRDY : 8'h00));"),
    # a response byte delivered beside any other port access is not counted down (delivered twice)
    (KBD, "        if (!resp_load) begin\n          resp_count <= resp_count - 2'd1;",
     "        if (!cs) begin\n          resp_count <= resp_count - 2'd1;"),
]

MPU_PROPS = r"""
  // ---- check_event_inv.py mpu (pasted into a copy; never in the tree) ----
  wire reset_w = reset;
  // The four response classes, raised, pending and queued (the queue takes one byte a cycle:
  // the ACK, then a request's byte, then a clock-to-host 0xFD, then a data end's 0xFC).
  wire [1:0] g_r_req  = {1'b0, cmd_req};
  wire [1:0] g_p_req  = {1'b0, rqd_pend};
  wire [1:0] g_s_req  = {1'b0, rq_push && !cmd_ack && rqd_pend};
  // A clock-to-host FD per periodic tick (NP2kai mpu98ii.c midiint :353-366); a tick on a 0x94/0xFF ACK cycle
  // is not raised: NP2kai clears CLKTOHOST before the ACK (mpucmd_9x :526-550). 0x95 queues no FD in
  // NP2kai (mpucmd_9x :552-557); the core's first FD after it (hclk_kick, for MMD's wait) is one more
  // event only when no tick's FD is raised or owed in its cycle, and a tick while the kick's own FD
  // is still owed (g_ko) is the FD that stands for it: a 0x95 adds no FD beside a tick in NP2kai.
  wire       g_tk_fd  = hclk_tick_now && !(cmd_ack && hclk_stop_cmd);
  wire       g_kick   = hclk_kick && !g_tk_fd && !hclk_owed;
  reg        g_ko;
  wire [1:0] g_r_fd   = {1'b0, g_kick} + {1'b0, g_tk_fd && !g_ko};
  wire [1:0] g_p_fd   = {1'b0, hclk_owed};
  wire [1:0] g_s_fd   = {1'b0, rq_push && !cmd_ack && !rqd_pend && hclk_fire};
  wire [1:0] g_r_fc   = {1'b0, all_end} + {1'b0, c_fc};
  wire [1:0] g_p_fc   = {1'b0, fc_pend};
  wire [1:0] g_s_fc   = {1'b0, rq_push && !cmd_ack && !rqd_pend && !hclk_fire && fc_pend};
  // The bus: pc9821_iobus strobes a port in its S_BYTE cycle and reaches S_BYTE again for the
  // next transaction only through S_REPLY, S_HOLD, S_IDLE and S_IOWAIT, so one port's accesses are
  // at least five cycles apart; within a transaction the next lane is the next port (E0D0 and E0D2
  // two cycles apart in a 32-bit access).
  wire       g_acc_c = cs && (rd || wr) && (addr == 16'hE0D2);
  wire       g_acc_d = cs && (rd || wr) && (addr == 16'hE0D0);
  reg  [3:0] q_acc_c, q_acc_d;
  reg        q_acc;
  // The tempo clock (cut to a free `tick`) fires every TICK_K / tick_l >= 14 000 cycles at
  // 90 MHz (tick_l <= 2047 * 15): never within sixteen cycles of the last.
  reg  [15:0] q_tk;
  reg  [2:0] q_ton;
  always @(posedge clk) begin
    q_ton   <= {q_ton[1:0], tick_on};
    q_acc_c <= {q_acc_c[2:0], g_acc_c};
    q_acc_d <= {q_acc_d[2:0], g_acc_d};
    q_acc   <= g_acc_c || g_acc_d;
    q_tk    <= {q_tk[14:0], g_any_tick};
  end
  always @* begin
    assume (!(g_acc_c && (|q_acc_c)));
    assume (!(g_acc_d && (|q_acc_d)));
    assume (!((g_acc_c || g_acc_d) && q_acc));
    assume (!(g_any_tick && (|q_tk)));
    // ...and restarts from zero when it starts (tick_acc), so it never ticks in its first three cycles.
    assume (!(g_any_tick && !(&q_ton)));
  end
  reg        g_v;
  reg  [1:0] q_owe_req, q_owe_fd, q_owe_fc;
  reg        q_full, q_ack, q_push, q_pop, q_reqset, q_clr, q_take, q_iv;
  reg  [RQ_AW:0] q_cnt;
  reg  [7:0] g_req_byte;
  always @(posedge clk) begin
    g_v       <= !reset;
    // raised + pending - queued: what must still be pending next cycle, or dropped on a full queue
    // (the kick's FD waits only behind an ACK or a request's byte; else it is queued or dropped)
    g_ko      <= !reset && (g_kick || (g_ko && !g_tk_fd && hclk_owed)) && (cmd_ack || rqd_pend);
    q_owe_req <= g_r_req + g_p_req - g_s_req;
    q_owe_fd  <= g_r_fd + g_p_fd - g_s_fd;
    q_owe_fc  <= g_r_fc + g_p_fc - g_s_fc;
    q_full    <= rq_full;
    q_ack     <= cmd_ack;
    q_push    <= rq_push;
    q_pop     <= rq_pop;
    q_cnt     <= rq_cnt;
    q_reqset  <= req_set;
    q_clr     <= seq_clr;
    q_take    <= req_take;
    q_iv      <= intreq_v;
    if (cmd_req) g_req_byte <= cmd_req_byte;
  end
  // Q1: every ACK is queued in its own cycle, unless the queue is full.
  // Strengthening: the kick's FD is owed only through hclk_owed.
  wire a_s1 = !g_ko || hclk_owed;
  wire a_q1 = !cmd_ack || (rq_push && (rq_push_byte == 8'hFE)) || rq_full;
  // Q2-Q4: each class's events are queued or still pending, one pending event per flag; an event
  // is dropped only in a cycle the queue is full (NP2kai setrecvdata drops at a full queue).
  wire a_q2 = (q_owe_req == g_p_req) || (q_full && (q_owe_req > g_p_req));
  wire a_q3 = (q_owe_fd  == g_p_fd ) || (q_full && (q_owe_fd  > g_p_fd ));
  wire a_q4 = (q_owe_fc  == g_p_fc ) || (q_full && (q_owe_fc  > g_p_fc ));
  // Q5: a request's queued byte is the one its command asked for.
  wire a_q5 = !(rq_push && !cmd_ack && rqd_pend) || (rq_push_byte == g_req_byte);
  // Q6: the queue count is writes - reads (one of each in a cycle both happen); never past full.
  wire a_q6 = (rq_cnt == q_cnt + (RQ_AW+1)'(q_push) - (RQ_AW+1)'(q_pop));
  wire a_q7 = (rq_cnt <= RQ_DEPTH[RQ_AW:0]) && (rq_cnt[RQ_AW-1:0] == rq_wr - rq_rd) && !(rq_push && !rq_pop && rq_full);
  // I1/I2: a track or conductor request stays until the data read takes it, or a stop clears it;
  // a request set in the cycle it is read stays (R3 set-wins).
  wire a_i1 = !(q_reqset && !q_clr) || intreq_v;
  wire a_i2 = !(q_iv && !intreq_v) || q_take || q_clr;
  always @* begin
    if (!reset && g_v) begin
      assert (a_q3); assert (a_q6); assert (a_i1); assert (a_i2);
    end
    if (!reset) begin
      assert (a_q1); assert (a_q5); assert (a_q7); assert (a_s1);
    end
  end
"""

# Cut to free values (each a superset of the real behaviour, the response queue's accounting
# independent of them): the tempo clock `tick` (any cycle while the clock runs: the real one fires
# at most once a cycle too), the MIDI line's busy (it paces only the MIDI-out FIFO), and the reads
# of the MIDI-out FIFO and the track message store (bytes sent to MIDI OUT; a free track byte makes
# every running-status branch of the search reachable).
MPU_EDITS = [
    (MPU, "  wire        tick     = tick_on && (40'(tick_sum) >= TICK_K);\n",
     "  wire        g_any_tick;  // free (stub)\n  wire        tick     = tick_on && g_any_tick;\n"),
    (MPU, "  wire [7:0] trm_rd    = trm[{ft, seq_out ? o_slot : 2'd0}];\n",
     "  wire [7:0] trm_rd;  // free (stub)\n"),
    (MPU, "          tx_byte    <= txq[tx_rd];\n", "          tx_byte    <= 8'h00;\n"),
    (MPU, "          tx_byte <= txq[tx_rd];\n", "          tx_byte <= 8'h00;\n"),
]
# Q2 (request bytes) and Q4 (data-end 0xFC) apart: their counterexamples are recorded in
# docs/dev/testing.md (expected to fail).
# Each asserts its one property; the others, proven by the `mpu` proof, are assumed, so the expected
# failure is that property's counterexample and nothing else's.
MPU_DEFS = MPU_PROPS[:MPU_PROPS.rindex("  always @* begin\n    if (!reset && g_v) begin")]
MPU_PROVEN = """
  always @* begin
    if (!reset && g_v) begin
      assume (a_q3); assume (a_q6); assume (a_i1); assume (a_i2);
    end
    if (!reset) begin
      assume (a_q1); assume (a_q5); assume (a_q7); assume (a_s1);
    end
  end
"""
MPU_REQ_PROPS = MPU_DEFS + MPU_PROVEN + """
  always @* if (!reset && g_v) assert (a_q2);
"""
MPU_FC_PROPS = MPU_DEFS + MPU_PROVEN + """
  always @* if (!reset && g_v) assert (a_q4);
"""
MPU_UART_STUB = ("module uart_tx_V2 #(parameter SYS_CLOCK_HZ = 1, parameter uart_freq = 1) "
                 "(input wire clk, input wire [7:0] din, input wire wr_en, output wire tx_busy, "
                 "output wire tx_p);\nendmodule\n")

MPU_PLANTS = [
    # a clock-to-host tick on a command ACK's cycle is not owed
    (MPU, "      hclk_owed <= rq_blk_fd && (hclk_owed || hclk_kick || (hclk_tick_now && !(cmd_ack && hclk_stop_cmd)));",
     "      hclk_owed <= rq_blk_fd && (hclk_owed || hclk_kick);"),
    # a tick behind a request's byte (not an ACK) is not owed
    (MPU, "      hclk_owed <= rq_blk_fd && (hclk_owed || hclk_kick || (hclk_tick_now && !(cmd_ack && hclk_stop_cmd)));",
     "      hclk_owed <= cmd_ack && (hclk_owed || hclk_kick || (hclk_tick_now && !(cmd_ack && hclk_stop_cmd)));"),
    # a request's byte queued in its ACK's cycle (two queue writes in one cycle): the ACK wins the byte
    (MPU, "  wire [7:0] rq_push_byte = cmd_ack ? 8'hFE : rqd_pend ? rqd_byte : hclk_fire ? 8'hFD : 8'hFC;",
     "  wire [7:0] rq_push_byte = cmd_req ? cmd_req_byte : cmd_ack ? 8'hFE : rqd_pend ? rqd_byte : hclk_fire ? 8'hFD : 8'hFC;"),
    # a request read in the cycle a new one is set clears it (clear-wins, R3)
    (MPU, "  wire       intreq_v_next = !seq_clr && (req_set || (intreq_v && !req_take));",
     "  wire       intreq_v_next = !seq_clr && !req_take && (req_set || intreq_v);"),
    # push + pop in one cycle counted as a push (R4)
    (MPU, "        2'b11: begin\n          rq[rq_wr] <= rq_push_byte;\n          rq_wr     <= rq_wr + 1'd1;\n          rq_rd     <= rq_rd + 1'd1;",
     "        2'b11: begin\n          rq[rq_wr] <= rq_push_byte;\n          rq_wr     <= rq_wr + 1'd1;\n          rq_rd     <= rq_rd + 1'd1;\n          rq_cnt    <= rq_cnt + 1'd1;"),
]

PROOFS = {
    "fdc": dict(files=[FDC], top="pc9821_fdc", target=FDC, props=FDC_PROPS,
                reset="-set-at 1 reset 1", plants=FDC_PLANTS, steps=4, bmc=10,
                chparam={"SYS_CLOCK_HZ": 90_000_000},
                bmc_chparam={"SYS_CLOCK_HZ": 100_000, "RECAL_CYCLES": 1},
                reach=["(st == ST_RESULT) && res_pop && res_renewed && g_fin_rd && (pend != 4'd0)",
                       "int_rdy && int_rst && !poll_idle",
                       "done_def"]),
    "pit": dict(files=[PIT], top="pc9821_pit", target=PIT, props=PIT_PROPS,
                reset="-set-at 1 rst_n 0", plants=PIT_PLANTS, steps=4, bmc=10,
                chparam={"SYS_CLOCK_HZ": 90_000_000},
                edits=[(PIT, "  integer ch;\n", PIT_DECL),
                       (PIT, "        armed[ch] <= arm_load[ch] || (armed[ch] && !arm_clear[ch]);\n", PIT_PROBE)],
                bmc_chparam={"SYS_CLOCK_HZ": 5_000_000},
                reach=["owe_0", "q_tc0_0 && sw_ev_0", "q_tc_1 && q_pl_1 && g_wl && (g_wl_ch == 2'd1)"]),
    "kbd": dict(files=[KBD], top="pc9821_kbd", target=KBD, props=KBD_PROPS,
                reset="-set-at 1 rst_n 0", plants=KBD_PLANTS, steps=4, bmc=20,
                chparam={"SYS_CLOCK_HZ": 90_000_000}, edits=KBD_EDITS,
                bmc_chparam={"REPEAT_DELAY": 2, "REPEAT_INTERVAL": 2, "XFER_TICK_CYCLES": 2},
                reach=["q_inh_wr && (q_rp == 2'd2) && (rep_pend == 2'd1)", "q_enq && q_deq",
                       "q_deliv && q_read"]),
    "mpu": dict(files=[MPU], top="pc9821_mpu", target=MPU, props=MPU_PROPS,
                reset="-set-at 1 reset 1", plants=MPU_PLANTS, steps=14, bmc=18,
                chparam={"SYS_CLOCK_HZ": 90_000_000}, edits=MPU_EDITS, extra=MPU_UART_STUB,
                reach=["(q_owe_fd == 2'd1) && hclk_owed", "rqd_pend && hclk_fire", "q_reqset && q_take"]),
    "mpu_fc": dict(files=[MPU], top="pc9821_mpu", target=MPU, props=MPU_FC_PROPS,
                reset="-set-at 1 reset 1", plants=[], steps=14, bmc=16,
                chparam={"SYS_CLOCK_HZ": 90_000_000}, edits=MPU_EDITS, extra=MPU_UART_STUB,
                reach=[], xfail="a data end while an earlier one's 0xFC is owed shares its one fc_pend flag"),
    "mpu_req": dict(files=[MPU], top="pc9821_mpu", target=MPU, props=MPU_REQ_PROPS,
                reset="-set-at 1 reset 1", plants=[], steps=14, bmc=16,
                chparam={"SYS_CLOCK_HZ": 90_000_000}, edits=MPU_EDITS, extra=MPU_UART_STUB,
                reach=[], xfail="a host request command while a conductor request's byte is owed overwrites rqd_byte"),
}


def build_texts(spec, plant):
    texts = {rel: open(os.path.join(REPO, rel)).read() for rel in spec["files"]}
    if plant:
        # (file, anchor, replacement[, anchor, replacement ...]): one bug may take several edits.
        rel = plant[0]
        for a, b in zip(plant[1::2], plant[2::2]):
            if texts[rel].count(a) != 1:
                sys.exit("plant anchor must occur exactly once in %s: %r" % (rel, a))
            texts[rel] = texts[rel].replace(a, b)
    for rel, a, b in spec.get("edits", []):
        if texts[rel].count(a) != 1:
            sys.exit("edit anchor must occur exactly once in %s: %r" % (rel, a))
        texts[rel] = texts[rel].replace(a, b)
    t = texts[spec["target"]]
    k = t.rindex("endmodule")
    texts[spec["target"]] = t[:k] + spec["props"] + t[k:]
    return texts


def prove(name, plant=None, reach=None):
    """Induction from a reset for the tree. A plant, or a reach witness, runs bounded from the reset
    for the proof's `bmc` depth instead, so it fails only on a reachable trace: a plant is caught
    only by a real counterexample, and a witness that fails shows the constraints are satisfiable
    and the coincidence the proof is about is reachable (no vacuous pass)."""
    spec = dict(PROOFS[name])
    if reach:
        spec["props"] = spec["props"] + "\n  always @* if (!reset_w) assert (!(%s));\n" % reach
    texts = build_texts(spec, plant)
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        names = []
        for i, rel in enumerate(spec["files"]):
            fn = os.path.join(tmp, "f%d.sv" % i)
            open(fn, "w").write(texts[rel])
            names.append(fn)
        if spec.get("extra"):
            fn = os.path.join(tmp, "stubs.sv")
            open(fn, "w").write(spec["extra"])
            names.append(fn)
        cp = dict(spec.get("chparam", {}))
        if plant or reach:
            cp.update(spec.get("bmc_chparam", {}))
        chp = "".join(" -chparam %s %s" % kv for kv in cp.items())
        mode = (("-seq %d" % spec["bmc"]) if (plant or reach) else
                ("-tempinduct -seq 1 -maxsteps %d" % spec["steps"]))
        init = os.environ.get("EVENT_INV_INIT", "-set-init-def")
        script = ("read_verilog -sv -formal -noblackbox %s; hierarchy -top %s%s; proc; chformal -lower; flatten; "
                  "memory; opt_clean; setundef -undriven -anyseq; opt -fast; "
                  "sat %s -prove-asserts -set-assumes %s -set-def-inputs -set-def-formal %s -verify %s"
                  % (" ".join(names), spec["top"], chp, mode, init, spec["reset"],
                     os.environ.get("EVENT_INV_SHOW", "")))
        t0 = time.time()
        r = subprocess.run(["yosys"] + ([] if os.environ.get("EVENT_INV_LOG") else ["-q"]) + ["-p", script], cwd=tmp, capture_output=True, text=True)
        dt = time.time() - t0
    log = r.stdout + r.stderr
    if os.environ.get("EVENT_INV_LOG"):
        open(os.environ["EVENT_INV_LOG"], "w").write(log)
    if r.returncode and "proof did fail" not in log:
        sys.exit("yosys did not reach the %s proof:\n%s" % (name, log[-3000:]))
    return r.returncode == 0, log, dt


def main():
    names = list(PROOFS)
    if "--proof" in sys.argv:
        names = [sys.argv[sys.argv.index("--proof") + 1]]
        if names[0] not in PROOFS:
            sys.exit("unknown proof %s (one of %s)" % (names[0], ", ".join(PROOFS)))
    bad = 0
    for n in names:
        ok, log, dt = prove(n)
        rss = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024.0
        xfail = PROOFS[n].get("xfail")
        verdict = ("PROVEN" if ok else "FAILED") if not xfail else (
            "XPASS: the RTL now holds, drop its xfail mark" if ok else "FAILED as expected (%s)" % xfail)
        print("%s event conservation: %s (%.0f s, peak so far %.0f MB)" % (n, verdict, dt, rss))
        if xfail:
            bad += ok
            continue
        if not ok:
            print(log[-4000:])
            bad += 1
        for w in ([] if "--no-reach" in sys.argv else PROOFS[n]["reach"]):
            wok, _, wdt = prove(n, reach=w)
            print("  reachable %s (%.0f s): %s" % ("NO (vacuous?)" if wok else "yes", wdt, w[:70]))
            bad += wok
        if "--selftest" in sys.argv:
            for p in PROOFS[n]["plants"]:
                pok, _, pdt = prove(n, p)
                print("  plant %s (%.0f s): %s" % ("NOT caught" if pok else "caught", pdt,
                                                 p[2].strip()[:70].replace("\n", " ")))
                bad += pok
    print("check_event_inv: %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
