#!/usr/bin/env python3
"""check_cdc_handshake.py -- prove the held-vector handshake every core multi-bit crossing to and
from CLK_AUDIO uses (src/common/cdc_vector_handshake_continuous.sv with its two
src/common/synchronizer.sv chains: docs/dev/clock-domains.md A3/A7, A5, A9, A14), on a COPY of the
real text, with both clocks free (tools/formal/cdc_formal.py: any ratio, any edge order, each synchroniser
first stage resolving either way inside the window) and the destination's raw capture of
data_hold_clk_in modelled the same way, bit by bit, so a capture that overlaps a change of the hold
register loads a word that was never sent. k-induction from the power-up state.

  H1  data_out is always a whole word the source captured: the hold register's current word or
      the one before it, never a mix (the capture never overlaps a change of the hold register).
  H2  every captured word reaches data_out before the hold register is reloaded: whenever the
      source is ready to capture (!new_value && !ack), data_out already equals the hold register.
The hold register loads data_in on a clk_in edge (the module's text), so each word is one the
source held at a clk_in edge.

The proof runs at each width the tree instantiates (29: pc9821_audio_mix level_cdc, A7; 6: the
MT32-Pi link's req_cdc and ev_cdc, A9/A14; 40: no instance, a wider case; the CD-DA samples, A5,
are 32), and the tool checks that pc9821_audio_mix still crosses its levels word through this
module from clk_sys to clk_audio and uses only its data_out.

  python3 tools/formal/check_cdc_handshake.py [--selftest]
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cdc_formal as cf  # noqa: E402

HS = "src/common/cdc_vector_handshake_continuous.sv"
SYNC = "src/common/synchronizer.sv"
MIX = "src/pc9821/audio/pc9821_audio_mix.sv"
DEPTH = int(os.environ.get("CDC_DEPTH", "12"))
WIDTHS = (29, 6, 40, 32)

CAPTURE = "            data_out <= data_hold_clk_in;\n"
NV_IN = "        .in(new_value_clk_in),\n"
NV_OUT = "        .in(new_value_clk_out),\n"
PROPS = r"""
    // ---- check_cdc_handshake.py (pasted into a copy; never in the tree) ----
    logic [DATA_WIDTH-1:0] fv_prev = 0;   // the word the hold register held before its current one
    always_ff @(posedge clk_in)
        if (!ack_clk_in && !new_value_clk_in) fv_prev <= data_hold_clk_in;
    // the metastable samples' last-step copies agree with their signals except on the step of an
    // edge of the signal's own clock
    always @* begin
        if (!fv_in_edge) assert (fv_p_nv_in == new_value_clk_in && fv_p_hold == data_hold_clk_in);
        if (!fv_out_edge) assert (fv_p_nv_out == new_value_clk_out);
        assert (data_out == data_hold_clk_in || data_out == fv_prev);
        if (!new_value_clk_in && !ack_clk_in) assert (data_out == data_hold_clk_in);
        // support: the request travels the ring new_value -> n0 -> n1 -> a0 -> ack as one edge
        // (the stages read as a thermometer code with at most one change along the ring) ...
        assert ((new_value_clk_in != fv_n0) + (fv_n0 != new_value_clk_out) + (new_value_clk_out != fv_a0)
                + (fv_a0 != ack_clk_in) <= 1);
        // ... before the destination has seen the request it still holds the previous word,
        // once the request has left it, the current one
        if (new_value_clk_in && !new_value_clk_out) assert (data_out == fv_prev);
        if (!new_value_clk_in && !new_value_clk_out) assert (data_out == data_hold_clk_in);
        // the hold register has not moved for a step whenever the destination may capture it
        if (new_value_clk_out || fv_n0) assert (data_hold_clk_in == fv_p_hold);
    end
"""

# For a proof over an enclosing module whose clk_out has an edge between any two clk_in edges
# (FV_BOUNDS = 1): the clk_in edges since the last capture, bounded in each phase of the ring.
BOUNDS = r"""
    // the edges of the two clocks
    // (no flop moves at the first step, so no edge is counted there)
    logic fv_cin_q = 0, fv_cout_q = 0, fv_step0 = 1;
    always @($global_clock) begin fv_cin_q <= clk_in; fv_cout_q <= clk_out; fv_step0 <= 0; end
    wire fv_in_edge = clk_in & ~fv_cin_q & ~fv_step0, fv_out_edge = clk_out & ~fv_cout_q & ~fv_step0;
    logic [7:0] fv_cin = 0;
    always_ff @(posedge clk_in)
        fv_cin <= (!ack_clk_in && !new_value_clk_in) ? 8'd0 : (fv_cin == 8'hFF) ? fv_cin : fv_cin + 8'd1;
    assign fv_cin_o = fv_cin;
    wire [4:0] fv_ring = {new_value_clk_in, fv_n0, new_value_clk_out, fv_a0, ack_clk_in};
    // clk_in and clk_out edges since the ring last moved (the moving edge not counted), and whether
    // clk_out has had an edge since the last clk_in edge
    logic [4:0] fv_ring_q = 0;
    logic [3:0] fv_ci = 0, fv_co = 0;
    logic fv_seen = 1;
    wire fv_moved = fv_ring != fv_ring_q;
    wire [3:0] fv_ci_now = fv_moved ? 4'd0 : fv_ci + {3'd0, fv_in_edge && fv_ci != 4'd15};
    wire [3:0] fv_co_now = fv_moved ? 4'd0 : fv_co + {3'd0, fv_out_edge && fv_co != 4'd15};
    // ... and whether one has come since the later of the last clk_in edge and the last move
    logic fv_seen2 = 0;
    wire fv_seen_now = fv_in_edge ? 1'b0 : (fv_seen | fv_out_edge);
    wire fv_seen2_now = (fv_moved || fv_in_edge) ? 1'b0 : (fv_seen2 | fv_out_edge);
    always @($global_clock) begin
        fv_ring_q <= fv_ring;
        fv_ci <= fv_ci_now;
        fv_co <= fv_co_now;
        fv_seen <= fv_seen_now;
        fv_seen2 <= fv_seen2_now;
    end
    always @* if (FV_BOUNDS) begin
        // the enclosing proof's clock ratio: clk_out has an edge between any two clk_in edges
        if (fv_in_edge) assume (fv_seen);
        assert ({1'b0, fv_ci_now} + {4'd0, fv_seen2_now} <= {1'b0, fv_co_now} + 5'd1);
        if (fv_ci_now != 4'd0) assert (fv_seen2_now == fv_seen_now);
        case (fv_ring)
            // advanced by a clk_out edge; a first stage may resolve late once
            5'b10000, 5'b01111: assert (fv_co_now <= 4'd1);
            5'b11000, 5'b00111: assert (fv_co_now == 4'd0);
            // advanced by a clk_in edge
            5'b11100, 5'b00011: assert (fv_ci_now <= 4'd1);
            5'b11110, 5'b11111, 5'b00001, 5'b00000: assert (fv_ci_now == 4'd0);
            default: assert (1'b0);
        endcase
        // clk_in edges since the capture: the most each earlier phase can hold, plus this one's
        case (fv_ring)
            5'b10000: assert (fv_cin <= 8'd0 + {4'd0, fv_ci_now});
            5'b11000: assert (fv_cin <= 8'd3 + {4'd0, fv_ci_now});
            5'b11100: assert (fv_cin <= 8'd5 + {4'd0, fv_ci_now});
            5'b11110: assert (fv_cin <= 8'd7 + {4'd0, fv_ci_now});
            5'b11111: assert (fv_cin <= 8'd8 + {4'd0, fv_ci_now});
            5'b01111: assert (fv_cin <= 8'd9 + {4'd0, fv_ci_now});
            5'b00111: assert (fv_cin <= 8'd12 + {4'd0, fv_ci_now});
            5'b00011: assert (fv_cin <= 8'd14 + {4'd0, fv_ci_now});
            5'b00001: assert (fv_cin <= 8'd16 + {4'd0, fv_ci_now});
            default:  assert (fv_cin <= 8'd17 + {4'd0, fv_ci_now});
        endcase
    end
"""

HARNESS = r"""
module fv_top;
  (* anyseq *) reg clk_in, clk_out;
  (* anyseq *) reg [%(W)d-1:0] src_d;
  reg [%(W)d-1:0] src = 0;   // a clk_in-domain register, as every source of these words is
  always @(posedge clk_in) src <= src_d;
  cdc_vector_handshake_continuous #(.DATA_WIDTH(%(W)d)) dut (
    .clk_in(clk_in), .clk_out(clk_out), .data_in(src), .data_out());
endmodule
"""


def sync_text():
    """synchronizer.sv with its first stage probed out (an extra output `fv_s0`, read by the
    invariants only; the stages themselves are the module's text)."""
    t = cf.read(SYNC)
    t = cf.edit(t, "    output reg [DATA_WIDTH-1:0] out\n);",
                "    output reg [DATA_WIDTH-1:0] out,\n    output wire [DATA_WIDTH-1:0] fv_s0\n);", SYNC)
    return cf.before_endmodule(t, "    assign fv_s0 = sync_regs[0];\n")


def hs_text(props=True):
    """The handshake's text with each destination-domain sample of a source-domain signal (both
    synchronisers' inputs and the raw capture of the hold register) metastable (cdc_formal.meta)."""
    h = cf.read(HS)
    d1, nv_in = cf.meta("new_value_clk_in", 1, "nv_in")
    d2, nv_out = cf.meta("new_value_clk_out", 1, "nv_out")
    d3, hold = cf.meta("data_hold_clk_in", "DATA_WIDTH", "hold")
    h = cf.edit(h, "    logic ack_clk_in;\n", "    logic ack_clk_in;\n" + d1 + d2 + d3, HS)
    h = cf.edit(h, NV_IN, "        .in(%s),\n" % nv_in, HS)
    h = cf.edit(h, NV_OUT, "        .in(%s),\n" % nv_out, HS)
    h = cf.edit(h, CAPTURE, "            data_out <= %s;\n" % hold, HS)
    h = cf.edit(h, "        .out(new_value_clk_out)\n", "        .out(new_value_clk_out), .fv_s0(fv_n0)\n", HS)
    h = cf.edit(h, "        .out(ack_clk_in)\n", "        .out(ack_clk_in), .fv_s0(fv_a0)\n", HS)
    h = cf.edit(h, "    logic ack_clk_in;\n", "    logic ack_clk_in;\n    wire fv_n0, fv_a0;\n", HS)
    # the hold register probed out, for a proof over an enclosing module
    h = cf.edit(h, "    output logic [DATA_WIDTH-1:0] data_out = 0\n",
                "    output logic [DATA_WIDTH-1:0] data_out = 0,\n    output wire [DATA_WIDTH-1:0] fv_hold_o\n", HS)
    h = cf.edit(h, "    parameter DATA_WIDTH = 0\n", "    parameter DATA_WIDTH = 0,\n    parameter FV_BOUNDS = 0\n", HS)
    h = cf.edit(h, "    output wire [DATA_WIDTH-1:0] fv_hold_o\n",
                "    output wire [DATA_WIDTH-1:0] fv_hold_o,\n    output wire [7:0] fv_cin_o\n", HS)
    h = cf.before_endmodule(h, "    assign fv_hold_o = data_hold_clk_in;\n" + BOUNDS)
    return cf.before_endmodule(h, PROPS) if props else h


def texts(width):
    return {"sync": sync_text(), "hs": hs_text(), "top": HARNESS % {"W": width}}


PLANTS = [
    ("the destination captures on the raw new_value (no synchroniser)", "hs",
     "        if (new_value_clk_out)\n", "        if (new_value_clk_in)\n"),
    ("the hold register reloads without waiting for the acknowledge", "hs",
     "        else if (!new_value_clk_in) begin\n", "        else begin\n"),
    ("the acknowledge is taken from new_value itself (the destination's load is not awaited)", "hs",
     "        .clk(clk_in),\n        .in((new_value_clk_out", "        .clk(clk_in),\n        .in((new_value_clk_in"),
    ("raw multi-bit crossing: the hold register captured on every clk_out edge", "hs",
     "        if (new_value_clk_out)\n            data_out <=", "        if (1'b1)\n            data_out <="),
]


def check_audio_mix():
    """pc9821_audio_mix still crosses the levels word through the proven module, clk_sys -> clk_audio."""
    src = cf.read(MIX)
    m = re.search(r"cdc_vector_handshake_continuous\s*#\(\.DATA_WIDTH\((\d+)\)\)\s*level_cdc\s*\((.*?)\);", src, re.S)
    if not m:
        return False, "pc9821_audio_mix: no level_cdc handshake instance"
    body = re.sub(r"\s+", "", m.group(2))
    need = [".clk_in(clk_sys)", ".clk_out(clk_audio)", ".data_out(level_audio)"]
    miss = [n for n in need if n not in body]
    if miss:
        return False, "pc9821_audio_mix level_cdc: missing %s" % ", ".join(miss)
    return True, "pc9821_audio_mix level_cdc: DATA_WIDTH %s, clk_sys -> clk_audio" % m.group(1)


def prove(width, plant=None):
    t = texts(width)
    if plant:
        t = cf.plant(t, plant[1:])
    return cf.prove(t, "fv_top", DEPTH, keep=os.path.join(cf.REPO, ".build", "cdc_handshake", "cex.vcd"))


def main():
    ok, msg = check_audio_mix()
    print(msg)
    proofs = [("handshake H1/H2 at DATA_WIDTH %d" % w, (lambda w=w: prove(w))) for w in WIDTHS]
    plants = [(p[0], (lambda p=p: prove(6, p))) for p in PLANTS]
    rc = cf.run_main("check_cdc_handshake", proofs, plants, sys.argv)
    sys.exit(rc or (0 if ok else 1))


if __name__ == "__main__":
    main()
