#!/usr/bin/env python3
"""check_cdc_mt32pi_link.py -- prove the clock-domain crossings of the REAL pc9821_mt32pi_link
(docs/dev/clock-domains.md A8/A13 and A14) on a copy, with clk_sys, clk_audio and clk_vid free
(tools/formal/cdc_formal.py: any edge order, every synchroniser first stage and the handshake's raw
capture resolving either way inside the window), the handshake's own text (as
tools/formal/check_cdc_handshake.py proves it) and the framework's sys/mt32pi.sv replaced by a stub whose
outputs are clk_audio registers loaded from free inputs. k-induction from the power-up state.

  T1  every toggle of the Pi's display-update bit (mt32_lcd_update) and of its mode-report bit
      (mt32_newmode) is delivered to clk_sys exactly once, as one cycle of update_ev or of the
      mode-report edge (counted per bit: the toggles made less those delivered always equal the
      toggles still in the pipe, one per differing stage of source, hold register, data_out and
      the edge detector's old_* copy; a merge would leave one uncounted), provided two toggles of
      the same bit are at least
      MIN_GAP clk_audio edges apart and clk_sys has an edge between any two clk_audio edges (the
      core's clk_sys is at least 50 MHz, CLK_AUDIO 24.576 MHz). The selftest shows the merge: two
      toggles two clk_audio edges apart can collapse into none (--gap 10
      at CDC_DEPTH=48 finds a merge too, --gap 18 proves; 11 to 17 are not settled).
  R1  a machine reset reaches the Pi: after any clk_sys edge that samples `reset` high, some
      clk_audio edge samples reset_audio high (the reset chain, reset_hold -> reset_sync ->
      reset_audio, never drains with such a reset still unseen), for every reset of at least
      RESET_MIN clk_sys clocks (the core's machine reset, reset_sync_r[2] in z486_mister.sv, is at
      least three; --reset-min N proves it for N); a one-clock reset is a recorded counterexample.

SYS_CLOCK_HZ is 2 in the proof (the display hold's count, LCD_HOLD = 2 * SYS_CLOCK_HZ, which no
property reads; it only shortens the counter).

  python3 tools/formal/check_cdc_mt32pi_link.py [--selftest] [--reset-min N] [--gap N]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cdc_formal as cf  # noqa: E402
import check_cdc_handshake as hs  # noqa: E402

LINK = "src/pc9821/audio/pc9821_mt32pi_link.sv"
SYNC = "src/common/synchronizer.sv"
DEPTH = int(os.environ.get("CDC_DEPTH", "16"))
MIN_GAP = int(os.environ.get("FV_MIN_GAP", "20"))
RESET_MIN = int(os.environ.get("FV_RESET_MIN", "3"))

SYNCS = [  # (anchor, the synchronised signal, its width)
    ("synchronizer reset_sync (.clk(clk_audio), .in(reset_hold), .out(reset_audio));", "reset_hold", "rh"),
    ("synchronizer reset_ack_sync (.clk(clk_sys), .in(reset_audio), .out(reset_ack));", "reset_audio", "ra"),
    ("synchronizer avail_sync (.clk(clk_sys), .in(available_audio), .out(present));", "available_audio", "av"),
    ("synchronizer lcd_on_sync (.clk(clk_vid), .in(lcd_on), .out(lcd_on_vid));", "lcd_on", "lo"),
]

PROPS = r"""
  // ---- check_cdc_mt32pi_link.py (pasted into a copy; never in the tree) ----
  reg fv_ca_q = 1'b0, fv_cs_q = 1'b0, fv_step0 = 1'b1;   // no flop moves at the first step
  always @($global_clock) begin fv_ca_q <= clk_audio; fv_cs_q <= clk_sys; fv_step0 <= 1'b0; end
  wire fv_a_edge = clk_audio & ~fv_ca_q & ~fv_step0;
  wire fv_s_edge = clk_sys & ~fv_cs_q & ~fv_step0;
  // T1: toggles made by the source (the stub's clk_audio registers) and toggles delivered on
  // clk_sys, per bit; each stage the toggle passes (source, hold register, data_out, old_*)
  // that differs from the next is one toggle still owed, so the identity below says no toggle
  // was lost (merged) and none delivered twice
  reg fv_lu_q = 1'b0, fv_nm_q = 1'b0;
  reg [3:0] fv_su = 4'd0, fv_sn = 4'd0, fv_du = 4'd0, fv_dn = 4'd0;
  always @($global_clock) begin
    fv_lu_q <= lcd_update;
    fv_nm_q <= pi_newmode;
    fv_su <= fv_su + {3'd0, lcd_update != fv_lu_q};
    fv_sn <= fv_sn + {3'd0, pi_newmode != fv_nm_q};
  end
  always @(posedge clk_sys) begin
    fv_du <= fv_du + {3'd0, update_ev};
    fv_dn <= fv_dn + {3'd0, ev_sys[4] ^ old_newmode};
  end
  wire [3:0] fv_su_now = fv_su + {3'd0, lcd_update != fv_lu_q};
  wire [3:0] fv_sn_now = fv_sn + {3'd0, pi_newmode != fv_nm_q};
  wire [5:0] fv_ev_hold;
  wire [7:0] fv_ev_cin;
  wire [7:0] fv_since_u = pi_r[7:0], fv_since_n = pi_l[7:0];   // the stub's toggle spacing counters
  always @* begin
    assert ((fv_su_now - fv_du) == {3'd0, lcd_update ^ fv_ev_hold[5]} + {3'd0, fv_ev_hold[5] ^ ev_sys[5]}
                                   + {3'd0, ev_sys[5] ^ old_update});
    assert ((fv_sn_now - fv_dn) == {3'd0, pi_newmode ^ fv_ev_hold[4]} + {3'd0, fv_ev_hold[4] ^ ev_sys[4]}
                                   + {3'd0, ev_sys[4] ^ old_newmode});
    // support: a toggle not yet captured is younger than the spacing
    // support: a toggle not yet captured came after the last capture
    if (lcd_update != fv_ev_hold[5]) assert (fv_since_u <= fv_ev_cin);
    if (pi_newmode != fv_ev_hold[4]) assert (fv_since_n <= fv_ev_cin);
  end
  reg fv_rst_s = 1'b0;   // reset as the last clk_sys edge sampled it
  always @(posedge clk_sys) fv_rst_s <= reset;
  // R1: the start of a reset (the first clk_sys edge that samples it high), not yet followed by
  // a clk_audio edge that samples reset_audio high
  reg fv_rst_q = 1'b0, fv_ra_q = 1'b0, fv_pend = 1'b0;
  always @($global_clock) begin fv_rst_q <= reset; fv_ra_q <= reset_audio; end
  wire fv_start = fv_s_edge & fv_rst_q & ~fv_rst_s;
  wire fv_pend_now = fv_start | (fv_pend & ~(fv_a_edge & fv_ra_q));
  // support: reset_audio has been high since the start; clk_sys edges since the start
  reg fv_ras = 1'b0;
  reg [1:0] fv_ne = 2'd3;
  wire fv_ras_now = fv_start ? reset_audio : (fv_ras | reset_audio);
  wire [1:0] fv_ne_now = fv_start ? 2'd0 : (fv_s_edge && fv_ne != 2'd3) ? fv_ne + 2'd1 : fv_ne;
  always @($global_clock) begin fv_ras <= fv_ras_now; fv_ne <= fv_ne_now; end
  always @* if (fv_pend_now) begin
    if (fv_ras_now) assert (reset_audio);
    if (fv_k0 && fv_ne_now >= 2'd1) assert (fv_ras_now);
    if (reset_ack && fv_ne_now >= 2'd2) assert (fv_ras_now);
    if (fv_ne_now <= 2'd2) assert (fv_rst_s && fv_rlen == {2'd0, fv_ne_now} + 4'd1);
  end
  always @($global_clock) fv_pend <= fv_pend_now;
  always @* assert (!(fv_pend_now && !reset_hold && !fv_s0 && !reset_audio));
  // support: the acknowledge's stages each hold a recent reset_audio (clk_sys edges since it was 1)
  reg [3:0] fv_ra_age = 4'd15;
  always @(posedge clk_sys)   // 0: this edge's sample of reset_audio could have read 1
    fv_ra_age <= (reset_audio || fv_ra_q) ? 4'd0 : (fv_ra_age == 4'd15) ? fv_ra_age : fv_ra_age + 4'd1;
  // each machine reset is held for at least RESET_MIN clk_sys clocks (fv_rlen counts the clk_sys
  // edges that have sampled the current one; 15 saturates)
  reg [3:0] fv_rlen = 4'd0;
  always @(posedge clk_sys) fv_rlen <= !reset ? 4'd0 : (fv_rlen == 4'd15) ? fv_rlen : fv_rlen + 4'd1;
  always @* if (fv_rst_s && !reset) assume (fv_rlen >= 4'd`FV_RESET_MIN);
  always @* begin
    assert (fv_rst_s == (fv_rlen != 4'd0));
    if (fv_rst_s) assert (reset_hold);
    if (fv_k0) assert (fv_ra_age == 4'd0);
    if (reset_ack) assert (fv_ra_age <= 4'd1);
  end
"""

STUB = r"""
module mt32pi (
	input             CLK_AUDIO,
	input             CLK_VIDEO,
	input             CE_PIXEL,
	input             VGA_VS,
	input             VGA_DE,
	input       [6:0] USER_IN,
	output      [6:0] USER_OUT,
	input             reset,
	input             midi_tx,
	output            midi_rx,
	output reg [15:0] mt32_i2s_r,
	output reg [15:0] mt32_i2s_l,
	output reg        mt32_available,
	input             mt32_mode_req,
	input       [1:0] mt32_rom_req,
	input       [7:0] mt32_sf_req,
	output reg  [7:0] mt32_mode,
	output reg  [7:0] mt32_rom,
	output reg  [7:0] mt32_sf,
	output reg        mt32_newmode,
	output reg        mt32_lcd_en,
	output reg        mt32_lcd_pix,
	output reg        mt32_lcd_update
);
  // check_cdc_mt32pi_link.py's stand-in: every output a clk_audio register with free contents,
  // each toggle at least MIN_GAP clk_audio edges after the previous one of the same bit.
  (* anyseq *) reg tog_u, tog_n, av;
  (* anyseq *) reg [7:0] mode, rom, sf;
  (* anyseq *) reg [6:0] uo;
  reg [7:0] since_u = 8'hFF, since_n = 8'hFF;
  initial begin mt32_lcd_update = 0; mt32_newmode = 0; mt32_available = 0; end
  always @(posedge CLK_AUDIO) begin
    if (tog_u) mt32_lcd_update <= ~mt32_lcd_update;
    if (tog_n) mt32_newmode <= ~mt32_newmode;
    since_u <= tog_u ? 8'd0 : (since_u == 8'hFF) ? since_u : since_u + 8'd1;
    since_n <= tog_n ? 8'd0 : (since_n == 8'hFF) ? since_n : since_n + 8'd1;
    mt32_available <= av;
    {mt32_mode, mt32_rom, mt32_sf} <= {mode, rom, sf};
  end
  always @* assume (!tog_u || since_u >= 8'd`FV_GAP - 8'd1);
  always @* assume (!tog_n || since_n >= 8'd`FV_GAP - 8'd1);
  always @* begin mt32_i2s_r = {8'd0, since_u}; mt32_i2s_l = {8'd0, since_n}; end   // probes
  assign USER_OUT = uo;
  assign midi_rx = 1'b1;
endmodule
"""

HARNESS = r"""
module fv_top;
  (* anyseq *) reg clk_sys, clk_audio, clk_vid, reset_in;
  (* anyseq *) reg vid_ce, vid_vs, vid_de, osd_off, osd_fluidsynth, mpu_tx, uart_midi;
  (* anyseq *) reg [23:0] rgb_in;
  (* anyseq *) reg [1:0] osd_info, osd_rom;
  (* anyseq *) reg [2:0] osd_soundfont;
  (* anyseq *) reg [4:0] level_code;
  (* anyseq *) reg [6:0] user_in;
  reg ca_q = 1'b0, cs_q = 1'b0, sys_seen = 1'b1, step0 = 1'b1;
  wire a_edge = clk_audio & ~ca_q & ~step0, s_edge = clk_sys & ~cs_q & ~step0;
  always @($global_clock) begin
    ca_q <= clk_audio; cs_q <= clk_sys; step0 <= 1'b0;
    if (a_edge) sys_seen <= 1'b0; else if (s_edge) sys_seen <= 1'b1;
  end
  // clk_sys has an edge between any two clk_audio edges
  always @* if (a_edge) assume (sys_seen);
  // the machine reset: a clk_sys register (its length is assumed in the link's copy)
  reg reset = 1'b0;
  always @(posedge clk_sys) reset <= reset_in;
  pc9821_mt32pi_link #(.SYS_CLOCK_HZ(2)) dut (
    .clk_sys(clk_sys), .clk_audio(clk_audio), .clk_vid(clk_vid), .vid_ce(vid_ce), .vid_vs(vid_vs),
    .vid_de(vid_de), .rgb_in(rgb_in), .rgb_out(), .osd_info(osd_info), .info_req(), .info(),
    .reset(reset), .osd_off(osd_off), .osd_fluidsynth(osd_fluidsynth), .osd_rom(osd_rom),
    .osd_soundfont(osd_soundfont), .mpu_tx(mpu_tx), .uart_midi(uart_midi), .level_code(level_code),
    .user_in(user_in), .user_out(), .use_pi(), .mpu_present(), .uart_tx(), .present(), .vol_code(),
    .pi_l(), .pi_r());
endmodule
"""


def texts(gap=MIN_GAP, reset_min=RESET_MIN):
    v = cf.read(LINK)
    decls = ""
    for anchor, sig, name in SYNCS:
        d, e = cf.meta(sig, 1, name)
        decls += d
        new = anchor.replace(".in(%s)" % sig, ".in(%s)" % e)
        if name == "rh":
            new = new.replace("));", "), .fv_s0(fv_s0));")
        if name == "ra":
            new = new.replace("));", "), .fv_s0(fv_k0));")
        v = cf.edit(v, anchor, new, LINK)
    v = cf.edit(v, "reg  reset_hold;\n", "reg  reset_hold;\nwire fv_s0, fv_k0;   // reset_sync's and reset_ack_sync's first stages, probed\n", LINK)
    v = cf.edit(v, "    .data_out(ev_sys)\n", "    .data_out(ev_sys), .fv_hold_o(fv_ev_hold), .fv_cin_o(fv_ev_cin)\n", LINK)
    v = cf.edit(v, "cdc_vector_handshake_continuous #(.DATA_WIDTH(6)) ev_cdc (",
                "cdc_vector_handshake_continuous #(.DATA_WIDTH(6), .FV_BOUNDS(1)) ev_cdc (", LINK)
    v = cf.before_endmodule(v, decls + PROPS, "pc9821_mt32pi_link")
    hdr = "`define FV_GAP %d\n`define FV_RESET_MIN %d\n" % (gap, reset_min)
    return {"sync": hs.sync_text(), "hs": hs.hs_text(), "link": hdr + v, "stub": STUB, "top": HARNESS}


PLANTS = [
    ("the reset request is a plain level (no hold until the acknowledge)", "link",
     "    if (reset)          reset_hold <= 1'b1;\n    else if (reset_ack) reset_hold <= 1'b0;\n",
     "    reset_hold <= reset;\n"),
    ("the hold is released by the first synchroniser stage's level, not the round trip", "link",
     "    else if (reset_ack) reset_hold <= 1'b0;\n", "    else reset_hold <= 1'b0;\n"),
    ("the display-update edge is detected on clk_sys from the source bit without the handshake", "link",
     "wire             update_ev = ev_sys[5] ^ old_update;", "wire             update_ev = lcd_update ^ old_update;"),
    ("the toggle edge detector compares against the current bit (a pulse every cycle)", "link",
     "    old_update  <= ev_sys[5];\n", "    old_update  <= ~ev_sys[5];\n"),
]


def prove(plant=None, gap=MIN_GAP, reset_min=RESET_MIN, depth=DEPTH):
    t = texts(gap, reset_min)
    if plant:
        t = cf.plant(t, plant[1:])
    return cf.prove(t, "fv_top", depth, keep=os.path.join(cf.REPO, ".build", "cdc_mt32pi_link", "cex.vcd"))


SHOW = ["clk_sys", "clk_audio", "fv_rlen", "reset_hold", "dut.fv_s0", "reset_audio", "dut.fv_k0",
        "reset_ack", "fv_pend_now"]


def main():
    argv = sys.argv
    gap = int(argv[argv.index("--gap") + 1]) if "--gap" in argv else MIN_GAP
    rmin = int(argv[argv.index("--reset-min") + 1]) if "--reset-min" in argv else RESET_MIN
    proofs = [("mt32pi link T1 (gap >= %d clk_audio edges) and R1 (reset >= %d clk_sys clocks)" % (gap, rmin),
               lambda: prove(gap=gap, reset_min=rmin))]
    xfail = [("mt32pi link R1 for a one-clock reset", lambda: prove(gap=gap, reset_min=1),
              "a reset starting while the previous reset's acknowledge is still high is released "
              "before any clk_audio edge samples it")]
    plants = [(p[0], (lambda p=p: prove(p))) for p in PLANTS]
    plants.append(("two toggles of one bit inside one capture window (2 clk_audio edges apart) merge",
                   lambda: prove(gap=2)))
    sys.exit(cf.run_main("check_cdc_mt32pi_link", proofs, plants, argv, xfail=xfail, show=SHOW))


if __name__ == "__main__":
    main()
