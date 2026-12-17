#!/usr/bin/env python3
"""check_spb_ram_inv.py -- prove two facts of the Speak Board's ADPCM-B sample RAM
(src/pc9821/audio/pc9821_adpcmb_ram.sv) by induction from reset over the REAL module (properties
and the glue's memory-cycle hold pasted into a copy), every input free in every cycle:

 1. A fill's entry names the word it reads, from its request (bstate == B_RD) to its response
    (f_on): `e_tag[f_ent] == sd_word` (word 0 for the word-0 entry), so a response can only ever
    fill the word it was asked for; and the request and the owed response never overlap, so the
    two events of f_on's next state (the grant in B_RD, the response) never meet.
 2. A chip write's byte is still owed (wt_v) only within two clk of its strobe, and in those two
    clk the glue's quiet time (pc9821_opna `mem_hold`/`mem_quiet`, pasted from src/opna/
    pc9821_opna.sv, the chip's write strobe as `op_adpcm_wr`) is never over: `mem_quiet && wt_v`
    never holds, so wr_room's `!wt_v` term never changes the glue's `ramw_ok`.

--selftest plants defects that must each make the proof FAIL.

  python3 tools/formal/check_spb_ram_inv.py [--selftest]
"""
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
RAM = "src/pc9821/audio/pc9821_adpcmb_ram.sv"
GLUE = "src/opna/pc9821_opna.sv"

PROP = r"""
  // ---- check_spb_ram_inv.py (pasted into a copy; never in the tree) ----
  // The glue's memory-cycle hold, its inputs other than the chip's strobes free.
  wire op_adpcm_roe = ram_oe;
  wire op_adpcm_wr  = ram_wr;
  wire cen, dr_go, dr_ramw, rr_fire;
  wire mem_quiet;
%(GLUE)s
  reg chk_set_q1 = 1'b0, chk_set_q2 = 1'b0, chk_fresp_q1 = 1'b0;
  always @(posedge clk) begin
    chk_set_q1   <= !reset && wr_rise && h_any;
    chk_set_q2   <= !reset && chk_set_q1;
    chk_fresp_q1 <= !reset && f_resp;
  end
  integer chk_k, chk_r;
  always @* begin
    if (!reset) begin
      assert (!(f_on && (bstate == B_RD)));
      if (f_on || (bstate == B_RD)) begin
        assert (f_ent <= ZE);
        if (f_ent == ZE) assert (sd_word == 16'd0);
        else assert (e_al[f_ent] && (e_tag[f_ent] == sd_word));
      end
      for (chk_r = 1; chk_r <= 4; chk_r = chk_r + 1)
        for (chk_k = 0; chk_k < NE; chk_k = chk_k + 1)
          if (mq[chk_r][chk_k]) assert (e_al[chk_k]);
      assert (!(chk_fresp_q1 && f_on));
      assert (!wt_v || chk_set_q1 || (chk_set_q2 && chk_fresp_q1));
      assert (!(mem_quiet && wt_v));
    end
  end
"""

PLANTS = [
    # 1: the victim choice protecting only a fill whose response is owed (review finding 26)
    ("                              !((f_on || (bstate == B_RD)) && (f_ent == ai[2:0])))) begin",
     "                              !(f_on && (f_ent == ai[2:0])))) begin"),
    # 1: a fill's word taken from the wrong entry
    ("    wire [15:0] go_word = (go_idx == ZE) ? 16'd0 : e_tag[go_idx];",
     "    wire [15:0] go_word = (go_idx == ZE) ? 16'd0 : e_tag[wb_idx];"),
    # 2: the owed byte held while a read strobe is high
    ("            wt_v <= w_set || (wt_v && f_resp);",
     "            wt_v <= w_set || (wt_v && (f_resp || ram_oe));"),
    # 2: the glue's quiet time one enable short
    ("      mem_hold <= 2'd2;", "      mem_hold <= 2'd1;"),
]


def glue_hold(text):
    m = re.search(r"\n(  reg  \[1:0\]  mem_hold;\n.*?\n  assign mem_quiet = [^\n]*\n)", text, re.S)
    if not m:
        sys.exit("the glue's mem_hold block moved; re-point glue_hold()")
    return m.group(1)


def sources(plant=None):
    ram = open(os.path.join(REPO, RAM)).read()
    glue = open(os.path.join(REPO, GLUE)).read()
    if plant:
        a, b = plant
        hits = ram.count(a) + glue.count(a)
        if hits != 1:
            sys.exit("plant anchor must occur exactly once: %r" % a)
        ram, glue = ram.replace(a, b), glue.replace(a, b)
    ram = re.sub(r"// synthesis translate_off.*?// synthesis translate_on", "", ram, flags=re.S)
    k = ram.rindex("endmodule")
    return ram[:k] + (PROP % {"GLUE": glue_hold(glue)}) + ram[k:]


def prove(plant=None):
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        open(os.path.join(tmp, "r.sv"), "w").write(sources(plant))
        script = ("read_verilog -sv -formal r.sv; hierarchy -top pc9821_adpcmb_ram; proc; "
                  "chformal -lower; flatten; memory; opt_clean; setundef -undriven -anyseq; "
                  "opt -fast; sat -tempinduct -prove-asserts -set-def-inputs -set-def-formal "
                  "-seq 1 -set-at 1 reset 1 -maxsteps 6 -verify")
        r = subprocess.run(["yosys", "-p", script], cwd=tmp, capture_output=True, text=True)
    return r.returncode == 0, r.stdout[-3000:] + r.stderr[-800:]


def main():
    ok, log = prove()
    print("adpcmb_ram: a fill's entry names its word from request to response; an owed write "
          "byte never meets the glue's quiet time: %s" % ("PROVEN" if ok else "FAILED"))
    bad = 0 if ok else 1
    if not ok:
        print(log)
    if "--selftest" in sys.argv:
        for p in PLANTS:
            pok, plog = prove(p)
            pok = pok or "proof did fail" not in plog
            print("  plant %s: %s" % ("NOT caught" if pok else "caught", p[1].strip()[:72]))
            bad += pok
        print("check_spb_ram_inv: selftest %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
