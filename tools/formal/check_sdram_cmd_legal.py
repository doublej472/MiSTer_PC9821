#!/usr/bin/env python3
"""check_sdram_cmd_legal.py -- prove, by induction over the REAL src/memory/sdram.v, that every
command the controller puts on the SDRAM pins is legal for the supported module set.

A monitor pasted into a COPY of the controller models each chip select's four banks from the pins
alone (RAS#/CAS#/WE#, CS#, BA, A) and asserts, on every cycle, with every request input free:

  P1  power-up: from configuration only NOP until 200 us have passed, then PRECHARGE ALL, then
      AUTO REFRESH (at least INIT_REFRESHES of them), then MODE REGISTER SET with the profile's
      CAS latency and burst length 1, before any ACTIVATE, READ or WRITE; per chip select
  P2  ACTIVATE: the bank is idle (closed and its precharge complete: tRP after PRECHARGE, BL + tRP
      after a READ with auto-precharge, tWR + tRP after a WRITE with auto-precharge), tRC after
      the bank's last ACTIVATE, tRRD after the chip's last ACTIVATE, tRFC after its last REFRESH
  P3  READ/WRITE: the bank holds an open row, tRCD after its ACTIVATE; an auto-precharge does not
      begin inside tRAS (READ: BL after the command; WRITE: the fastest supported part's tWR after
      it; the datasheet has no tRAS lock-out)
  P4  PRECHARGE: tRAS after the ACTIVATE of each open bank it closes, tWR after the last WRITE
  P5  AUTO REFRESH and MODE REGISTER SET: every bank of the chip idle, tRFC after the last
      REFRESH; any command tMRD after MODE REGISTER SET; no BURST TERMINATE

Every READ/WRITE also targets the bank and row the controller latched for its access (the
accepted request's, its row split's next row, or the reserved pre-ACT request's), as an invariant
the induction carries.

The timing requirements are nanoseconds converted to cycles at the profile's clk_sys
(build_profile.py: its preset clock and SDRAM_NS_7, the supported set's slowest figures), so the
monitor is independent of sdram.v's own localparams. The proof runs at the shipped wiring
(ADQM = 1, FAST_GRADE = 0, GATHER_K = 4, OUT_DDIO = DQ_IN_DDIO = 0 so the pins are the FSM's
registers; the DDIO cells load the same next values) with sdram_size, resetn, nce and
refresh_allowed free. The configured state is the module's initialisers, every other register
0 (Cyclone V registers power up low). resetn is low in the configured cycle and a reset may last a
single clock; warm_reset is free throughout. --reset-pulse 2 assumes at least two (the core's reset pulses last three).

The copy is the module text with one mechanical rewrite yosys needs (`automatic reg x = e;` in
a procedural block becomes `reg x; x = e;`).

--selftest plants defects (each must make the proof FAIL).

  python3 tools/formal/check_sdram_cmd_legal.py [--profile base|mediumoc|heavyoc|<MHz>] [--steps 8]
                                         [--reset-pulse 1|2] [--selftest]
"""
import argparse
import os
import re
import resource
import subprocess
import sys
import tempfile
import time

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, REPO)
import build_profile  # noqa: E402

SDRAM = "src/memory/sdram.v"

# The supported set's timing (docs/dev/sdram.md): build_profile.SDRAM_NS_7 carries tRCD, tRP, tRC, tWR,
# tRAS and the datasheet tWR the tRAS guard rests on; the rest are AS4C32M16SB datasheet Rev 1.4
# Table 16's -7 column as tb_pc9821_sdram_strict.sv cites it (tRRD/tMRD 14 ns), tRFC taken at the
# set's tRC bound (Table 16: tRFC 63 ns <= tRC), and the same datasheet's power-up rule (a 200 us
# NOP hold).
NS = dict(build_profile.SDRAM_NS_7)
NS.update({"rrd": 14, "mrd": 14, "rfc": NS["rc"]})
WR_FASTEST_NS = 12              # the -6 grade's tWR: the earliest any supported part's AP can begin
POWERUP_NS = 200_000
INIT_REFRESHES = 8              # sdram.v's CONFIG note (the datasheet's minimum is 2)


def cyc(ns, hz):
    """ceil(ns / tCK) for an integer ns (picoseconds below, exact)."""
    return max(1, -(-ns * hz // 1_000_000_000))


def spec(hz, dbg_cl=0):
    s = {k: cyc(NS[k], hz) for k in ("rcd", "rp", "rc", "wr", "ras", "rrd", "mrd", "rfc")}
    s["ras_wr"] = max(0, -(-(NS["ras"] - min(NS["wr_ds"], WR_FASTEST_NS)) * hz // 1_000_000_000))
    s["rap"] = 1 + s["rp"]               # READ with auto-precharge: BL (1) + tRP to the next ACT
    s["dal"] = s["wr"] + s["rp"]         # WRITE with auto-precharge: tWR + tRP (tDAL)
    s["wait"] = POWERUP_NS * (hz // 1000) // 1_000_000 + (1 if POWERUP_NS * hz % 1_000_000_000 else 0)
    s["cl"] = dbg_cl if dbg_cl else (2 if hz < 100_000_000 else 3)    # docs/dev/sdram.md: CL2 below 100 MHz, CL3 from 100 MHz
    return s


def bank_text(i, s):
    c, b = i // 4, i % 4
    d = dict(i=i, c=c, b=b, rcd=s["rcd"] - 1, rc=s["rc"] - 1, wr=s["wr"] - 1, rap=s["rap"] - 1,
             dal=s["dal"] - 1, rp=s["rp"] - 1, ras=s["ras"], rasm1=s["ras"] - 1, rasw=s["ras_wr"])
    return _fmt(r"""
  wire       fv_s@i = (sd_ncs == 1'b@c) && (sd_ba == 2'd@b);
  wire       fv_p@i = fv_pre && (sd_ncs == 1'b@c) && (a[10] || (sd_ba == 2'd@b));
  reg        fv_open@i = 1'b0;
  reg [12:0] fv_row@i = 13'd0;
  reg  [5:0] fv_rcd@i = 6'd0, fv_rc@i = 6'd0, fv_idle@i = 6'd0, fv_wrt@i = 6'd0, fv_ras@i = 6'd63;
  wire       fv_bidle@i = !fv_open@i && (fv_idle@i == 6'd0);
  always @(posedge clk) begin
    fv_rcd@i  <= fv_dec(fv_rcd@i);
    fv_rc@i   <= fv_dec(fv_rc@i);
    fv_idle@i <= fv_dec(fv_idle@i);
    fv_wrt@i  <= fv_dec(fv_wrt@i);
    fv_ras@i  <= (fv_ras@i == 6'd63) ? 6'd63 : fv_ras@i + 6'd1;
    if (fv_act && fv_s@i) begin
      fv_open@i <= 1'b1; fv_row@i <= a;
      fv_rcd@i <= 6'd@rcd; fv_rc@i <= 6'd@rc; fv_ras@i <= 6'd1;
    end
    if (fv_wrc && fv_s@i) fv_wrt@i <= 6'd@wr;
    if ((fv_rd || fv_wrc) && fv_s@i && a[10]) begin
      fv_open@i <= 1'b0; fv_idle@i <= fv_rd ? 6'd@rap : 6'd@dal;
    end
    if (fv_p@i && fv_open@i) begin
      fv_open@i <= 1'b0; fv_idle@i <= 6'd@rp;
    end
  end
""" + asserts([
        ("p2_closed_@i", "fv_act && fv_s@i", "!fv_open@i"),
        ("p2_idle_@i", "fv_act && fv_s@i", "fv_idle@i == 6'd0"),
        ("p2_trc_@i", "fv_act && fv_s@i", "fv_rc@i == 6'd0"),
        ("p3_open_@i", "(fv_rd || fv_wrc) && fv_s@i", "fv_open@i"),
        ("p3_trcd_@i", "(fv_rd || fv_wrc) && fv_s@i", "fv_rcd@i == 6'd0"),
        ("p3_tras_rd_@i", "fv_rd && fv_s@i && a[10]", "fv_ras@i >= 6'd@rasm1"),
        ("p3_tras_wr_@i", "fv_wrc && fv_s@i && a[10]", "fv_ras@i >= 6'd@rasw"),
        ("p4_tras_@i", "fv_p@i && fv_open@i", "fv_ras@i >= 6'd@ras"),
        ("p4_twr_@i", "fv_p@i", "fv_wrt@i == 6'd0"),
        ("p4_idle_@i", "fv_p@i", "fv_idle@i == 6'd0"),
    ]) + r"""
""", d)


def asserts(rows):
    """Each (tag, guard, cond) as a kept wire fv_a_<tag> and its assertion, so a trace names it."""
    return "".join("  (* keep *) wire fv_a_%s = !(%s) || (%s);\n  always @* assert (fv_a_%s);\n"
                   % (tag, g, c, tag) for tag, g, c in rows)


def _fmt(text, d):
    return re.sub(r"@(\w+)", lambda m: str(d[m.group(1)]), text)


def global_text(s, reset_pulse=1):
    ww = max(1, s["wait"].bit_length())
    return _fmt(r"""
  // ---- check_sdram_cmd_legal.py (pasted into a copy; never in the tree) ----
  function [5:0] fv_dec(input [5:0] v);
    fv_dec = (v == 6'd0) ? 6'd0 : v - 6'd1;
  endfunction
  wire fv_nop = (cmd == 3'b111);
  wire fv_act = (cmd == 3'b011);
  wire fv_rd  = (cmd == 3'b101);
  wire fv_wrc = (cmd == 3'b100);
  wire fv_pre = (cmd == 3'b010);
  wire fv_ref = (cmd == 3'b001);
  wire fv_mrs = (cmd == 3'b000);
  // configuration: the first cycle is the configured state, resetn low in it (the core's reset
  // tree powers up asserted); every later cycle's resetn is free unless a run says otherwise
  reg fv_first = 1'b1;
  always @(posedge clk) fv_first <= 1'b0;
  always @* if (fv_first) assume (!resetn);
  // a reset lasts at least two clocks (the core's reset_sync_r/pc9821_reset_tree pulses last three)
  reg fv_r1 = 1'b1, fv_r2 = 1'b1;
  always @(posedge clk) begin fv_r1 <= resetn; fv_r2 <= fv_r1; end
  always @* if (@pulse) assume (!(fv_r2 && !fv_r1 && resetn));
  // cycles since configuration, saturating at the 200 us power-up hold
  reg [@hb:0] fv_cfg = @ww'd0;
  wire fv_waited = (fv_cfg == @ww'd@wait);
  always @(posedge clk) if (!fv_waited) fv_cfg <= fv_cfg + @ww'd1;
""", dict(hb=ww - 1, ww=ww, wait=s["wait"], pulse="1'b1" if reset_pulse >= 2 else "1'b0"))


def chip_text(c, s):
    mode = (s["cl"] & 7) << 4      # A[6:4] CAS latency, A[3] sequential, A[2:0] burst length 1
    idle = " && ".join("fv_bidle%d" % (4 * c + b) for b in range(4))
    return _fmt(r"""
  wire       fv_cs@c = (sd_ncs == 1'b@c) && !fv_nop;
  reg  [1:0] fv_ph@c = 2'd0;      // 0 power-up, 1 after PRECHARGE ALL, 2 after MODE REGISTER SET
  reg  [3:0] fv_nref@c = 4'd0;    // AUTO REFRESH since that PRECHARGE ALL
  reg  [5:0] fv_rrd@c = 6'd0, fv_rfc@c = 6'd0, fv_mrd@c = 6'd0;
  wire       fv_allidle@c = @idle;
  always @(posedge clk) begin
    fv_rrd@c <= fv_dec(fv_rrd@c);
    fv_rfc@c <= fv_dec(fv_rfc@c);
    fv_mrd@c <= fv_dec(fv_mrd@c);
    if (fv_cs@c && fv_act) fv_rrd@c <= 6'd@rrd;
    if (fv_cs@c && fv_ref) begin
      fv_rfc@c <= 6'd@rfc;
      if ((fv_ph@c == 2'd1) && (fv_nref@c != 4'd15)) fv_nref@c <= fv_nref@c + 4'd1;
    end
    if (fv_cs@c && fv_mrs) begin
      fv_mrd@c <= 6'd@mrd; fv_ph@c <= 2'd2;
    end
    if (fv_cs@c && fv_pre && a[10] && (fv_ph@c != 2'd2)) begin
      fv_ph@c <= 2'd1; fv_nref@c <= 4'd0;
    end
  end
""" + asserts([
        ("p5_bst_@c", "fv_cs@c", "cmd != 3'b110"),
        ("p5_tmrd_@c", "fv_cs@c", "fv_mrd@c == 6'd0"),
        ("p1_hold_@c", "fv_cs@c && (fv_ph@c == 2'd0)", "fv_pre && a[10] && fv_waited"),
        ("p1_order_@c", "fv_cs@c && (fv_act || fv_rd || fv_wrc)", "fv_ph@c == 2'd2"),
        ("p2_trrd_@c", "fv_cs@c && fv_act", "fv_rrd@c == 6'd0"),
        ("p2_trfc_@c", "fv_cs@c && fv_act", "fv_rfc@c == 6'd0"),
        ("p5_ref_idle_@c", "fv_cs@c && fv_ref", "fv_allidle@c"),
        ("p5_ref_trfc_@c", "fv_cs@c && fv_ref", "fv_rfc@c == 6'd0"),
        ("p5_mrs_idle_@c", "fv_cs@c && fv_mrs", "fv_allidle@c"),
        ("p5_mrs_trfc_@c", "fv_cs@c && fv_mrs", "fv_rfc@c == 6'd0"),
        ("p1_mode_@c", "fv_cs@c && fv_mrs", "a == 13'h@mode"),
        ("p1_nref_@c", "fv_cs@c && fv_mrs", "(fv_ph@c == 2'd2) || (fv_nref@c >= 4'd@nref)"),
    ]) + r"""
""", dict(c=c, idle=idle, rrd=s["rrd"] - 1, rfc=s["rfc"] - 1, mrd=s["mrd"] - 1,
          mode="%x" % mode, nref=INIT_REFRESHES))


INPUTS = (["clk", "resetn", "warm_reset", "nce", "refresh_allowed", "[1:0] sdram_size", "din0_hi_w", "gath0",
           "[440:0] gath0_extra"] +
          ["%s%d" % (p, n) for n in range(4) for p in ("valid", "wr", "[26:0] addr", "[31:0] din",
                                                        "[3:0] be", "[3:0] burst_cnt")])


def wrapper(hz, adqm, dbg_cl=0):
    ports, conns = [], []
    for p in INPUTS:
        w, _, name = p.rpartition(" ")
        name = "din0_hi" if name == "din0_hi_w" else name
        ports.append("input %s %s" % ("[31:0]" if name == "din0_hi" else w, name))
        conns.append(".%s(%s)" % (name, name))
    return ("module fv_top(%s);\n  sdram #(.SYS_CLOCK_HZ(%d), .ADQM(1'b%d), .FAST_GRADE(1'b0), .GATHER_K(4),\n"
            "    .DQ_IN_DDIO(1'b0), .OUT_DDIO(1'b0), .DBG_CL(%d)) dut (%s);\nendmodule\n"
            % (", ".join(ports), hz, adqm, dbg_cl, ", ".join(conns)))


def prove_rst_lfsr_bijection(text, hz):
    """Lemma 1: exhaustively verify that sdram.v's 15-bit XNOR LFSR hits RST_LFSR_END for the
    first time at exact step RST_TERM (0 < RST_TERM < 32767), justifying the equivalent counter
    abstraction in Lemma 2's k-induction."""
    m = re.search(r"localparam integer RST_TERM = \(SYS_CLOCK_HZ/1000\)\*(\d+)/1000;", text)
    if not m:
        sys.exit("check_sdram_cmd_legal: RST_TERM anchor not found in %s" % SDRAM)
    us = int(m.group(1))
    rst_term = (hz // 1000) * us // 1000
    for anchor in (
        "localparam integer RST_W    = 15;",
        "s = {s[13:0], ~(s[14] ^ s[13])};",
        "localparam [14:0] RST_LFSR_END = rst_lfsr_after(RST_TERM);",
        "if (rst_lfsr != RST_LFSR_END) begin",
        "rst_lfsr  <= {rst_lfsr[13:0], ~(rst_lfsr[14] ^ rst_lfsr[13])};",
        "rst_lfsr     <= {RST_W{1'b0}};",
    ):
        if anchor not in text:
            sys.exit("check_sdram_cmd_legal: LFSR anchor missing from %s: %r" % (SDRAM, anchor))
    if not (0 < rst_term < 32767):
        sys.exit("check_sdram_cmd_legal: RST_TERM=%d outside 1..32766" % rst_term)
    s_val = 0
    seen = {0}
    for _ in range(rst_term):
        bit = (~(((s_val >> 14) ^ (s_val >> 13)) & 1)) & 1
        s_val = ((s_val << 1) | bit) & 0x7FFF
        if s_val in seen:
            sys.exit("check_sdram_cmd_legal: 15-bit LFSR repeated state before RST_TERM=%d" % rst_term)
        seen.add(s_val)
    return rst_term


def yosys_text(text, hz):
    """Two rewrites for yosys induction: (1) `automatic reg [w] x = e;` -> `reg [w] x; x = e;`,
    and (2) replace the 15-bit LFSR (proven bijective to 0..RST_TERM by Lemma 1) with an
    equivalent saturating counter `rst_cnt` so 8-step k-induction can bound it against fv_cfg."""
    prove_rst_lfsr_bijection(text, hz)
    pat = re.compile(r"automatic reg\s*(\[[^\]]*\])?\s*(\w+)\s*=\s*(.*?);", re.S)
    text = pat.sub(lambda m: "reg %s %s; %s = %s;" % (m.group(1) or "", m.group(2), m.group(2), m.group(3)), text)
    old_lfsr = """  reg  [RST_W-1:0] rst_lfsr;
  reg           rst_done, rst_done_p1;

  /* verilator lint_off WIDTHEXPAND */   // see the declarations
  always @(posedge clk) begin
    rst_done_p1 <= rst_done;
    cfg_now     <= rst_done & ~rst_done_p1;

    if (rst_lfsr != RST_LFSR_END) begin
      rst_lfsr  <= {rst_lfsr[13:0], ~(rst_lfsr[14] ^ rst_lfsr[13])};
      rst_done <= 1'b0;
    end else begin
      rst_done <= 1'b1;
    end

    if (!resetn) begin
      rst_lfsr     <= {RST_W{1'b0}};
      rst_done    <= 1'b0;
      rst_done_p1 <= 1'b0;
      cfg_now     <= 1'b0;
    end
  end"""
    new_cnt = """  reg  [RST_W-1:0] rst_cnt;
  reg           rst_done, rst_done_p1;

  /* verilator lint_off WIDTHEXPAND */   // see the declarations
  always @(posedge clk) begin
    rst_done_p1 <= rst_done;
    cfg_now     <= rst_done & ~rst_done_p1;

    if (rst_cnt != RST_TERM) begin
      rst_cnt  <= rst_cnt + 1'b1;
      rst_done <= 1'b0;
    end else begin
      rst_done <= 1'b1;
    end

    if (!resetn) begin
      rst_cnt     <= {RST_W{1'b0}};
      rst_done    <= 1'b0;
      rst_done_p1 <= 1'b0;
      cfg_now     <= 1'b0;
    end
  end"""
    if text.count(old_lfsr) != 1:
        sys.exit("check_sdram_cmd_legal: rst_lfsr always block anchor not found in %s" % SDRAM)
    return text.replace(old_lfsr, new_cnt)


def inv_text(s):
    """The strengthening invariants the induction needs: the controller's state against the
    monitor's banks and phases. Facts about the controller, not properties of the SDRAM; each is
    proven along with the properties (a wrong one fails the proof, it cannot weaken it)."""
    mx = {"rcd": s["rcd"] - 1, "rc": s["rc"] - 1, "wrt": s["wr"] - 1,
          "idle": max(s["rap"], s["dal"], s["rp"]) - 1}
    t = r"""
  // ---- strengthening invariants ----
  wire fv_norm = (state != INIT) && (state != CONFIG);
  wire [14:0] fv_abr = req_large_buf ? addr_buf[25:11] : addr_buf[24:10];
  wire fv_seg2 = ((state == READ) && rd_row2) || ((state == WRITE_BURST) && wr_second);
  wire  [2:0] fv_cb = fv_seg2 ? {rc_chip_buf, rc_next_buf[14:13]} : {req_chip_buf, fv_abr[14:13]};
  wire [12:0] fv_cr = fv_seg2 ? rc_next_buf[12:0] : fv_abr[12:0];
  wire  [4:0] fv_wr_c0 = (!ADQM && (wr_halfs != 2'b11)) ? (T_RCD + WR_SHIFT1[4:0]) : {1'b0, T_RCD};
  wire fv_co = (state == READ) ? (rd_row2 ? (rd_issued < rd_total_halfs) : (rd_issued < rd_seg_halfs)) :
               (state == WRITE) ? (cycle <= fv_wr_c0 + ((wr_halfs == 2'b11) ? 5'd1 : 5'd0)) :
               (state == WRITE_BURST) ? (cycle < {1'b0, T_RCD} + {2'b0, wr_seg_h}) :
               (state == GATH_RD) ? 1'b1 :
               (state == GATH_WR) ? (gk_wc < gk_wtot) : 1'b0;
  wire  [2:0] fv_pb = {pnd_chip, pnd_large ? pnd_addr[25:24] : pnd_addr[24:23]};
  wire [12:0] fv_pr = pnd_large ? pnd_addr[23:11] : pnd_addr[22:10];
  wire [@rw:0] fv_rst_c = rst_cnt;
  // the controller's `cycle` without its saturation at 31 (cycles since it was last set)
  reg [6:0] fv_tc = 7'd0;
  always @(posedge clk)
    fv_tc <= (!pnd_take && (cycle_n == ((cycle == 5'd31) ? cycle : cycle + 5'd1)))
             ? ((fv_tc == 7'd127) ? fv_tc : fv_tc + 7'd1) : {2'b0, cycle_n};
  function [6:0] fv_sub0(input [6:0] x, input [6:0] y);
    fv_sub0 = (x > y) ? x - y : 7'd0;
  endfunction
  function [6:0] fv_min(input [6:0] x, input [6:0] y);
    fv_min = (x < y) ? x : y;
  endfunction
  wire [6:0] fv_cas0 = {2'b0, rd_cas0};
  wire [6:0] fv_thr  = fv_cas0 + {3'b0, CAS} + 7'd2;
  wire [6:0] fv_seg  = {2'b0, rd_seg_halfs};
  wire [6:0] fv_rest = {2'b0, rd_total_halfs} - fv_seg;
  // rc_of, re-stated: the next {bank,row} of the accepted request
  wire [14:0] fv_rc_of = fv_abr + 15'd1;
"""
    rows = [
        ("i_state", "1'b1", "state <= GATH_WR"),
        ("i_ph0", "1'b1", "fv_ph0 != 2'd3"), ("i_ph1", "1'b1", "fv_ph1 != 2'd3"),
        ("i_cfg", "1'b1", "fv_cfg <= @ww'd@wait"),
        ("i_rst", "1'b1", "rst_cnt <= RST_TERM"),
        ("i_rst_cfg", "!fv_first", "fv_waited || (fv_rst_c < fv_cfg)"),
        ("i_rst_done", "rst_done", "(rst_cnt == RST_TERM) && fv_waited"),
        ("i_rst_p1", "rst_done_p1 || cfg_now", "fv_waited"),
        ("i_norm_rst", "!fv_first && (state != INIT)", "rst_done && rst_done_p1 && (rst_cnt == RST_TERM) && !cfg_now"),
        ("i_cfg_now", "cfg_now", "state == INIT"),
        ("i_cfg_now_r", "cfg_now && resetn", "rst_done && (rst_cnt == RST_TERM)"),
        ("i_rise", "rst_done && !rst_done_p1", "(state == INIT) && !cfg_now"),
        ("i_init_nop", "!fv_first && (state == INIT)", "fv_nop"),
        ("p1_dqm_init", "!fv_first && (state == INIT)", "(a[12:11] == 2'b11) && (dqm_a == 2'b11)"),
        ("i_dqm_twin", "!fv_first", "dqm_a == a[12:11]"),
        ("i_ph_norm", "fv_norm && !fv_first", "(fv_ph0 == 2'd2) && (fv_ph1 == 2'd2)"),
        ("i_cfg_waited", "!fv_first && (state == CONFIG)", "fv_waited"),
        ("i_cfg_chip0", "(state == CONFIG) && init_chip", "fv_ph0 == 2'd2"),
        ("i_init_chip", "!fv_first && (state != CONFIG)", "!init_chip"),
        ("i_init_a", "!fv_first && (state == INIT)", "a == 13'h1800"),
        ("i_cfg_cbr", "state == CONFIG", "(cfg_cbr <= 4'd8) && (cycle <= T_RC + T_MRD)"),
        ("i_cfg_cyc", "(state == CONFIG) && (cfg_cbr == 4'd0)", "cycle <= T_RP"),
        ("i_cfg_cyc2", "(state == CONFIG) && (cfg_cbr != 4'd0) && (cfg_cbr != 4'd8)", "cycle <= T_RC"),
        ("i_ph0_state", "!fv_first && (fv_ph0 == 2'd0)",
         "(state == INIT) || ((state == CONFIG) && !init_chip && (cfg_cbr == 4'd0) && (cycle <= 5'd1))"),
        ("i_ph1_state", "!fv_first && (fv_ph1 == 2'd0)",
         "(state == INIT) || ((state == CONFIG) && (!init_chip || ((cfg_cbr == 4'd0) && (cycle <= 5'd1))))"),
        ("i_pnd_v", "pnd_valid", "(state == READ) || (state == IDLE)"),
        ("i_pnd_go", "pnd_go", "(state == READ) && !pnd_valid"),
        ("i_pnd_age", "pnd_valid", "pnd_age >= 5'd1"),
        ("i_pnd_rd", "(pnd_valid || pnd_go) && (state == READ)", "rd_issued == rd_total_halfs"),
        ("i_rd_cas0", "state == READ", "rd_cas0 >= {1'b0, T_RCD}"),
        ("i_pnd_age_hi", "pnd_valid && (state == IDLE)", "pnd_age <= 5'd2"),
        ("i_rd_cas0_hi", "state == READ", "rd_cas0 <= {1'b0, T_RCD} + RD_SHIFT2[4:0] + 5'd1"),
        ("i_rd_cas0_r2", "(state == READ) && rd_row2", "rd_cas0 <= {1'b0, T_RCD} + RD_SHIFT2[4:0]"),
        ("i_tc", "!fv_first", "(cycle == 5'd31) ? (fv_tc >= 7'd31) : (fv_tc == {2'b0, cycle})"),
        ("i_rd_iss1", "(state == READ) && !rd_row2", "{2'b0, rd_issued} == fv_min(fv_seg, fv_sub0(fv_tc, fv_cas0))"),
        ("i_rd_rcv1", "(state == READ) && !rd_row2",
         "{2'b0, rd_received} == ((fv_thr <= 7'd31) ? fv_min(fv_seg, fv_sub0(fv_tc, fv_thr)) : 7'd0)"),
        ("i_rd_iss2", "(state == READ) && rd_row2", "{2'b0, rd_issued} == fv_seg + fv_min(fv_rest, fv_sub0(fv_tc, fv_cas0))"),
        ("i_rd_rcv2", "(state == READ) && rd_row2",
         "{2'b0, rd_received} == fv_seg + ((fv_thr <= 7'd31) ? fv_min(fv_rest, fv_sub0(fv_tc, fv_thr)) : 7'd0)"),
        ("i_wr_cyc", "state == WRITE", "(cycle >= 5'd1) && (cycle <= T_RCD + T_DAL_I)"),
        ("i_wb_cyc", "state == WRITE_BURST", "(cycle >= 5'd1) && (cycle <= T_RCD + wr_seg_h + T_DAL_I)"),
        ("i_wb_sec", "(state == WRITE_BURST) && wr_second", "wr_split"),
        ("i_wba", "state == WRITE_BURST_ACT", "wr_split && wr_second && (cycle <= SPLIT_ACT_WAIT)"),
        ("i_gk", "ADQM && ((state == GATH_RD) || (state == GATH_WR))",
         "(gk_wtot >= 6'd2) && (gk_wtot <= 6'd8) && (gk_rtot == 6'd0) && (gk_ri == 6'd0) && !gk_map_d"),
        ("i_gk_rd", "ADQM && (state == GATH_RD)", "(cycle >= 5'd1) && (cycle < ((T_RCD > 2) ? T_RCD : 4'd2))"),
        ("i_gk_wr", "ADQM && (state == GATH_WR)",
         "(gk_wc <= gk_wtot + T_DAL_I) && (fv_tc == {1'b0, gk_wc} + ((T_RCD > 2) ? T_RCD : 4'd2))"),
        ("i_ref_cyc", "state == REFRESH", "cycle >= 5'd1"),
        ("i_rc", "((state == READ) || (state == WRITE_BURST) || (state == WRITE_BURST_ACT)) && !rc_acc_d", "rc_next_buf == fv_rc_of"),
        ("i_rc_chip", "((state == READ) || (state == WRITE_BURST) || (state == WRITE_BURST_ACT)) && !rc_acc_d", "rc_chip_buf == (req_chip_buf ^ (rc_sz3_buf && (fv_rc_of == 15'd0)))"),
        ("i_rd_rng", "state == READ",
         "(rd_seg_halfs >= 5'd2) && (rd_seg_halfs <= rd_total_halfs) && (rd_total_halfs <= 5'd30) && "
         "!rd_total_halfs[0] && !rd_seg_halfs[0] && (rd_issued <= rd_total_halfs) && (rd_received <= rd_issued)"),
        ("i_rd_seg", "(state == READ) && !rd_row2", "rd_issued <= rd_seg_halfs"),
        ("i_rd_seg2", "(state == READ) && rd_row2", "(rd_issued >= rd_seg_halfs) && (rd_seg_halfs < rd_total_halfs)"),
        ("i_adqm", "ADQM && !fv_first", "(wr_halfs == 2'b11) && (state != RMW_READ) && (state != RMW_ACT)"),
        ("i_wb", "state == WRITE_BURST", "(wr_seg_h == 3'd2) || (wr_seg_h == 3'd4)"),
    ]
    for i in range(8):
        c, b = i // 4, i % 4
        t += _fmt(r"""
  wire        fv_onx@i = (fv_act && fv_s@i) ? 1'b1 :
                         ((((fv_rd || fv_wrc) && fv_s@i && a[10]) || fv_p@i) ? 1'b0 : fv_open@i);
  wire [12:0] fv_rnx@i = (fv_act && fv_s@i) ? a : fv_row@i;
""", dict(i=i))
        rows += [
            ("i_cnt_%d" % i, "1'b1", "(fv_rcd%d <= 6'd%d) && (fv_rc%d <= 6'd%d) && (fv_wrt%d <= 6'd%d) && (fv_idle%d <= 6'd%d)"
             % (i, mx["rcd"], i, mx["rc"], i, mx["wrt"], i, mx["idle"])),
            ("i_mon_rc_%d" % i, "1'b1", "fv_rc%d == ((fv_ras%d >= 6'd%d) ? 6'd0 : 6'd%d - fv_ras%d)" % (i, i, s["rc"], s["rc"], i)),
            ("i_mon_rcd_%d" % i, "1'b1", "fv_rcd%d == ((fv_ras%d >= 6'd%d) ? 6'd0 : 6'd%d - fv_ras%d)" % (i, i, s["rcd"], s["rcd"], i)),
            ("i_ras_cyc_%d" % i, "fv_norm && fv_co && (fv_cb == 3'd%d) && (state != IDLE) && (state != ACT)" % i,
             "(fv_ras%d == 6'd63) || ({1'b0, fv_ras%d} + 7'd1 >= fv_tc)" % (i, i)),
            ("i_pnd_ras_%d" % i, "pnd_valid && (fv_pb == 3'd%d)" % i, "({1'b0, fv_ras%d} + 7'd1 >= {2'b0, pnd_age})" % i),
            ("i_open_%d" % i, "fv_norm && !fv_first",
             "fv_onx%d == ((fv_co && (fv_cb == 3'd%d)) || (pnd_valid && (fv_pb == 3'd%d)))" % (i, i, i)),
            ("i_row_%d" % i, "fv_norm && fv_co && (fv_cb == 3'd%d)" % i, "fv_rnx%d == fv_cr" % i),
            ("i_prow_%d" % i, "fv_norm && pnd_valid && (fv_pb == 3'd%d)" % i, "fv_rnx%d == fv_pr" % i),
            # INIT after a reset: the counts left by the interrupted access only run down
            ("i_init_cnt_%d" % i, "(state == INIT) && ((rst_cnt > 15) || cfg_now)",
             "(fv_rcd%d == 6'd0) && (fv_rc%d == 6'd0) && (fv_wrt%d == 6'd0) && (fv_idle%d == 6'd0)" % (i, i, i, i)),
            ("i_init_ras_%d" % i, "(state == INIT) && fv_open%d" % i,
             "(fv_ras%d >= 6'd63) || (!cfg_now && ({1'b0, fv_ras%d} >= fv_rst_c[6:0]) && (fv_rst_c < 64))" % (i, i)),
            ("i_cfg_other_%d" % i, "(state == CONFIG) && ((init_chip != 1'b%d) || ((cfg_cbr == 4'd0) && (cycle <= 5'd1)))" % c,
             "(fv_rcd%d == 6'd0) && (fv_rc%d == 6'd0) && (fv_wrt%d == 6'd0) && (fv_idle%d == 6'd0) && (!fv_open%d || (fv_ras%d == 6'd63))"
             % (i, i, i, i, i, i)),
            ("i_cfg_closed_%d" % i, "(state == CONFIG) && (init_chip == 1'b%d) && !((cfg_cbr == 4'd0) && (cycle <= 5'd1))" % c,
             "!fv_onx%d" % i),
            ("i_cfg_closed0_%d" % i, "(state == CONFIG) && init_chip && (1'b%d == 1'b0)" % c, "!fv_open%d" % i),
        ]
    for c in range(2):
        rows += [
            ("i_chip_cnt_%d" % c, "1'b1", "(fv_rrd%d <= 6'd%d) && (fv_rfc%d <= 6'd%d) && (fv_mrd%d <= 6'd%d)"
             % (c, s["rrd"] - 1, c, s["rfc"] - 1, c, s["mrd"] - 1)),
            ("i_init_chip_cnt_%d" % c, "((state == INIT) && ((rst_cnt > 15) || cfg_now)) || ((state == CONFIG) && (init_chip != 1'b%d))" % c,
             "(fv_rrd%d == 6'd0) && (fv_rfc%d == 6'd0) && (fv_mrd%d == 6'd0)" % (c, c, c)),
            ("i_cfg_nref_%d" % c,
             "(state == CONFIG) && (init_chip == 1'b%d) && !((cfg_cbr == 4'd0) && (cycle <= 5'd1))" % c,
             "(fv_ph%d == 2'd2) || ((fv_ph%d == 2'd1) && (fv_nref%d + ((fv_cs%d && fv_ref) ? 4'd1 : 4'd0) == cfg_cbr))"
             % (c, c, c, c)),
        ]
    return _fmt(t, dict(rw=s["wait"].bit_length() + 1)) + _fmt(asserts(rows), dict(ww=s["wait"].bit_length(), wait=s["wait"]))


def copy_text(s, hz, plant=None, src=None, reset_pulse=1):
    t = src if src is not None else open(os.path.join(REPO, SDRAM)).read()
    if plant:
        a, b = plant[0], plant[1]
        if t.count(a) != 1:
            sys.exit("plant anchor must occur exactly once in %s: %r" % (SDRAM, a))
        t = t.replace(a, b)
    t = yosys_text(t, hz)
    props = global_text(s, reset_pulse) + "".join(bank_text(i, s) for i in range(8)) + \
        "".join(chip_text(c, s) for c in range(2)) + inv_text(s)
    k = t.rindex("endmodule")
    return t[:k] + props + t[k:]


def trace_table(log):
    """The last `sat -show-public` table: {signal: {step: value}}."""
    lines = log.split("\n")
    starts = [i for i, ln in enumerate(lines) if ln.strip().startswith("Time Signal Name")]
    vals = {}
    if not starts:
        return vals
    rx = re.compile(r"^\s+(init|\d+) (\S+(?: \[[^\]]*\])?)\s+(\S+)")
    for ln in lines[starts[-1] + 2:]:
        if not ln.strip():
            break
        m = rx.match(ln)
        if m:
            vals.setdefault(m.group(2).lstrip("\\"), {})[-1 if m.group(1) == "init" else int(m.group(1))] = m.group(3)
    return vals


TRACE_SIGNALS = ("dut.state", "dut.cmd", "dut.cycle", "dut.sd_ncs", "dut.sd_ba", "dut.a", "dut.resetn",
                 "dut.pnd_valid", "dut.pnd_go", "dut.rd_issued", "dut.rd_total_halfs")


def report_trace(log, base_case):
    vals = trace_table(log)
    if not vals:
        return ["  (no trace in the yosys log)"]
    steps = sorted({t for v in vals.values() for t in v})
    bad = sorted({n[len("dut.fv_a_"):] for n in vals if n.startswith("dut.fv_a_")
                  for t in steps if vals[n].get(t) == "0"})
    out = ["  %s; failing: %s" % ("a reachable trace from configuration (base case)" if base_case else
                                  "a counterexample to induction (the step after the last proven depth)",
                                  ", ".join(bad) or "?")]
    for n in TRACE_SIGNALS:
        if n in vals:
            out.append("  %-20s %s" % (n[4:], " ".join("%5s" % vals[n].get(t, "-") for t in steps)))
    return out


def prove(hz, adqm, plant=None, steps=8, reset_pulse=1, dbg_cl=0):
    """(verdict, detail lines, seconds, peak MB); verdict is PROVEN, FAIL or ERROR."""
    s = spec(hz, dbg_cl)
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        open(os.path.join(tmp, "sdram.v"), "w").write(copy_text(s, hz, plant, reset_pulse=reset_pulse))
        open(os.path.join(tmp, "top.sv"), "w").write(wrapper(hz, adqm, dbg_cl))
        script = ("read_verilog -sv -formal sdram.v top.sv; hierarchy -top fv_top; proc; chformal -lower; "
                  "flatten; opt_clean; memory_map; opt -fast; setundef -undriven -anyseq; setundef -zero -init; opt_clean; "
                  "sat -tempinduct -prove-asserts -set-assumes -set-init-undef -set-def-inputs "
                  "-set-def-formal -initsteps %d -maxsteps %d -show-public" % (steps - 1, steps))
        t0 = time.time()
        r = subprocess.run(["yosys", "-p", script], cwd=tmp, capture_output=True, text=True)
        dt = time.time() - t0
    peak = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024
    log = r.stdout + r.stderr
    if r.returncode == 0 and "Induction step proven" in log:
        return "PROVEN", [], dt, peak
    if "Time Signal Name" in log:
        return "FAIL", report_trace(log, "model found for base case" in log), dt, peak
    return "ERROR", [ln for ln in log.split("\n") if "ERROR" in ln or "rror" in ln][:10] or log.split("\n")[-15:], dt, peak


# Planted defects: each must make the proof FAIL. (anchor, replacement, what it breaks)
PLANTS = [
    ("powerup-mrs", "reg [2:0]  cmd = 3'b111;", "reg [2:0]  cmd = 3'b000;",
     "the command register powers up as MODE REGISTER SET (commit 118cdc51f's defect)"),
    ("powerup-dqm", "        {dqm_a_n, a_n} = ax(13'h1800);\n        busy_buf_n = 1'b1;",
     "        {dqm_a_n, a_n} = ax(13'd0);\n        busy_buf_n = 1'b1;",
     "DQM driven low through the 200 us power-up wait"),
    ("powerup-wait", "localparam integer RST_TERM = (SYS_CLOCK_HZ/1000)*200/1000;",
     "localparam integer RST_TERM = (SYS_CLOCK_HZ/1000)*100/1000;", "a 100 us power-up hold"),
    ("mode-cl", "localparam [10:0] MODE_REG   = {4'b0000, CAS[2:0], BURST_MODE, BURST_LEN};",
     "localparam [10:0] MODE_REG   = {4'b0000, CAS[2:0] ^ 3'd1, BURST_MODE, BURST_LEN};",
     "the mode register's CAS latency differs from the one the read path captures at"),
    ("preact-trp", "{1'b0, rd_total_halfs} + T_RP + CAS - 6'd2", "{1'b0, rd_total_halfs} + CAS - 6'd2",
     "the pre-ACT's tRP term dropped: a reserved ACT inside the auto-precharge's tRP"),
    ("refresh-trfc", "if ((sdram_size == 2'd3) ? la_c2rc : la_crc) begin",
     "if ((sdram_size == 2'd3) ? la_c2rc : la_crp) begin",
     "REFRESH exits at tRP: the next ACTIVATE inside tRFC"),
    ("gather-tdal", "if (gk_wc == (gk_wtot + T_DAL_I - 6'd2 - EXIT_TRIM[5:0])) begin",
     "if (gk_wc == (gk_wtot + T_DAL_I - 6'd3 - EXIT_TRIM[5:0])) begin",
     "the gather session exits a clock early: the next ACTIVATE inside tDAL"),
]


def profile_hz(name):
    if name in build_profile.PROFILES:
        return build_profile.PROFILES[name].clk_sys_hz
    if name.isdigit():
        return int(name) * 1_000_000
    sys.exit("unknown profile %r (a build_profile.py preset or a clock in MHz)" % name)


def run(label, hz, adqm, plant=None, steps=8, reset_pulse=1, dbg_cl=0):
    v, detail, dt, peak = prove(hz, adqm, plant, steps, reset_pulse, dbg_cl)
    print("%-14s %-6s %.0f s, peak %.0f MB" % (label, v, dt, peak))
    return v, detail


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--profile", default="base", help="build_profile.py preset or clock in MHz (default base)")
    ap.add_argument("--adqm", type=int, default=1, choices=(0, 1))
    ap.add_argument("--cl", type=int, default=0, choices=(0, 2, 3), help="force CAS latency (0 = derived)")
    ap.add_argument("--steps", type=int, default=8, help="induction depth (default 8)")
    ap.add_argument("--reset-pulse", type=int, default=1, choices=(1, 2),
                    help="shortest resetn pulse assumed (default 1)")
    ap.add_argument("--selftest", action="store_true")
    ns = ap.parse_args()
    hz = profile_hz(ns.profile)
    s = spec(hz, ns.cl)
    print("check_sdram_cmd_legal: %s, %d Hz, ADQM %d, induction depth %d; cycles %s"
          % (ns.profile, hz, ns.adqm, ns.steps,
             " ".join("%s=%d" % (k, s[k]) for k in ("rcd", "rp", "rc", "ras", "ras_wr", "wr", "rrd",
                                                     "mrd", "rfc", "rap", "dal", "wait", "cl"))))
    if ns.selftest:
        bad = 0
        for name, a, b, what in PLANTS:
            v, detail = run(name, hz, ns.adqm, (a, b), ns.steps, ns.reset_pulse, ns.cl)
            if v != "FAIL":
                bad += 1
                print("  NOT CAUGHT: %s" % what)
                print("\n".join(detail))
        print("check_sdram_cmd_legal --selftest: %s (%d/%d plants caught)"
              % ("PASS" if bad == 0 else "FAIL", len(PLANTS) - bad, len(PLANTS)))
        return 1 if bad else 0
    v, detail = run("proof", hz, ns.adqm, None, ns.steps, ns.reset_pulse, ns.cl)
    if v == "PROVEN":
        print("check_sdram_cmd_legal: PASS (P1-P5 proven by %d-induction)" % ns.steps)
        return 0
    print("\n".join(detail))
    print("check_sdram_cmd_legal: FAIL (%s)" % v)
    return 1


if __name__ == "__main__":
    sys.exit(main())
