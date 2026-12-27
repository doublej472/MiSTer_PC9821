#!/usr/bin/env python3
"""check_cdc_sample.py -- prove the change-flagged sample crossing (docs/dev/clock-domains.md A1:
src/pc9821/audio/pc9821_sample_cdc.sv with its two src/common/synchronizer.sv chains) on a COPY of
the real text, with both clocks free and every destination-domain sample of a source-domain signal
metastable (tools/formal/cdc_formal.py). k-induction from the power-up state.

  S1  data_out is always a whole word the source captured: the hold register's current word or the
      one before it, never a mix.
  S2  every captured word reaches data_out before the hold register is reloaded: whenever the
      source may capture (req == ack), data_out already equals the hold register.

  python3 tools/formal/check_cdc_sample.py [--selftest]
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cdc_formal as cf  # noqa: E402
from check_cdc_handshake import sync_text  # noqa: E402

CDC = "src/pc9821/audio/pc9821_sample_cdc.sv"
TOP = "z486_mister.sv"
DEPTH = int(os.environ.get("CDC_DEPTH", "12"))
WIDTHS = (40, 6)

PROPS = r"""
    // ---- check_cdc_sample.py (pasted into a copy; never in the tree) ----
    reg [DATA_WIDTH-1:0] fv_prev = 0;   // the word the hold register held before its current one
    always @(posedge clk_in)
        if ((req_clk_in == ack_clk_in) && (data_in != data_hold_clk_in)) fv_prev <= data_hold_clk_in;
    always @* begin
        assert (data_out == data_hold_clk_in || data_out == fv_prev);
        if (req_clk_in == ack_clk_in) assert (data_out == data_hold_clk_in);
        // support: one toggle travels req -> r0 -> req_clk_out -> req_seen -> a0 -> ack
        assert ((req_clk_in != fv_r0) + (fv_r0 != req_clk_out) + (req_clk_out != req_seen)
                + (req_seen != fv_a0) + (fv_a0 != ack_clk_in) <= 1);
        assert (data_out == (req_seen == req_clk_in ? data_hold_clk_in : fv_prev));
        // a step in which the sampled signal moved is the step of its own clock's edge
        if (fv_r0 == req_clk_in && req_seen != req_clk_in) assert (data_hold_clk_in == fv_p_hold);
        if (req_clk_in == fv_p_req) assert (data_hold_clk_in == fv_p_hold);
        if (fv_r0 == req_clk_in) assert (fv_p_req == req_clk_in);
        if (fv_a0 == req_seen) assert (fv_p_seen == req_seen);
    end
"""

HARNESS = r"""
module fv_top;
  (* anyseq *) reg clk_in, clk_out;
  (* anyseq *) reg [%(W)d-1:0] src_d;
  reg [%(W)d-1:0] src = 0;   // a clk_in-domain register, as the 86-board's sample pair is
  always @(posedge clk_in) src <= src_d;
  pc9821_sample_cdc #(.DATA_WIDTH(%(W)d)) dut (
    .clk_in(clk_in), .clk_out(clk_out), .data_in(src), .data_out());
endmodule
"""


def cdc_text():
    t = cf.read(CDC)
    d1, req = cf.meta("req_clk_in", 1, "req")
    d2, seen = cf.meta("req_seen", 1, "seen")
    d3, hold = cf.meta("data_hold_clk_in", "DATA_WIDTH", "hold")
    t = cf.edit(t, "  wire ack_clk_in;\n", "  wire ack_clk_in;\n  wire fv_r0, fv_a0;\n" + d1 + d2 + d3, CDC)
    t = cf.edit(t, "      .in (req_clk_in),\n", "      .in (%s),\n" % req, CDC)
    t = cf.edit(t, "      .in (req_seen),\n", "      .in (%s),\n" % seen, CDC)
    t = cf.edit(t, "      .out(req_clk_out)\n", "      .out(req_clk_out), .fv_s0(fv_r0)\n", CDC)
    t = cf.edit(t, "      .out(ack_clk_in)\n", "      .out(ack_clk_in), .fv_s0(fv_a0)\n", CDC)
    t = cf.edit(t, "      data_out_q <= data_hold_clk_in;\n", "      data_out_q <= %s;\n" % hold, CDC)
    return cf.before_endmodule(t, PROPS)


def texts(width):
    return {"sync": sync_text(), "cdc": cdc_text(), "top": HARNESS % {"W": width}}


PLANTS = [
    ("the destination captures on the raw request (no synchroniser)", "cdc",
     "    if (req_clk_out != req_seen)\n", "    if (req_clk_in != req_seen)\n"),
    ("the hold register reloads without waiting for the acknowledge", "cdc",
     "  always @(posedge clk_in)\n    if ((req_clk_in == ack_clk_in) && (data_in != data_hold_clk_in)) begin\n",
     "  always @(posedge clk_in)\n    if (data_in != data_hold_clk_in) begin\n"),
    ("the destination captures on every clk_out edge", "cdc",
     "    if (req_clk_out != req_seen)\n", "    if (1'b1)\n"),
    ("the destination acknowledges a word without loading it", "cdc",
     "    if (req_clk_out != req_seen)\n", "    if (req_clk_out && !req_seen)\n"),
]


def check_instance():
    """z486_mister.sv still crosses the 86-board's sample pair through the proven module."""
    m = re.search(r"pc9821_sample_cdc\s*#\(\.DATA_WIDTH\(20\*2\)\)\s*sample_86_cdc\s*\((.*?)\);", cf.read(TOP), re.S)
    body = re.sub(r"\s+", "", m.group(1)) if m else ""
    ok = ".clk_in(clk_sys)" in body and ".clk_out(CLK_AUDIO)" in body
    return ok, "%s sample_86_cdc: %s" % (TOP, "40 bits, clk_sys -> CLK_AUDIO" if ok else "not the proven instance")


def prove(width, plant=None):
    t = texts(width)
    if plant:
        t = cf.plant(t, plant[1:])
    return cf.prove(t, "fv_top", DEPTH, keep=os.path.join(cf.REPO, ".build", "cdc_sample", "cex.vcd"))


def main():
    ok, msg = check_instance()
    print(msg)
    proofs = [("sample crossing S1/S2 at DATA_WIDTH %d" % w, (lambda w=w: prove(w))) for w in WIDTHS]
    plants = [(p[0], (lambda p=p: prove(6, p))) for p in PLANTS]
    rc = cf.run_main("check_cdc_sample", proofs, plants, sys.argv)
    sys.exit(rc or (0 if ok else 1))


if __name__ == "__main__":
    main()
