#!/usr/bin/env python3
"""check_arb_resp_inv.py -- prove, by induction over the real GVRAM cluster
(tests/pc9821/pc9821_gvram_dut.sv: share, arbiter, GRCG, EGC; array and scanout stubbed with
free outputs), the state invariants pc9821_gvram_arb's response routing rests on (docs/dev/timing.md TB;
the routing's identity under them is tools/equiv/arb_resp_route.sv). The tool pastes the
invariants into a COPY of the arbiter and asks yosys `sat -tempinduct`; it checks the
subsystem's two engine cpu_valid gates textually.

  I0  !(own_egc_q && own_grcg_q)
  I1  cs != C_IDLE           -> plain latched
  I2  grcg_dbg_busy          -> GRCG latched
  I3  egc_dbg_busy           -> EGC latched
  I4  egc_cpu_resp_valid     -> cs == C_IDLE && GRCG idle
  C1  cs == C_RESP2          -> cc_owns_plain
  C2  grcg_cpu_resp_valid    -> cc_owns_grcg
  C3  egc_cpu_resp_valid     -> !(cs == C_RESP2) && !grcg_cpu_resp_valid
  D1  cs in {C_RESP, C_RESP2}, a plain non-line read -> b_rdata == the copy C_MWAIT registered
  D2  egc_cpu_resp_valid     -> the EGC's resp_data == the copy S_HOLD registered
  M1  gma_we -> gma_en, and G_RDC/G_RMWC/G_RBC each follow a cycle with gma_en
  K1  grcg_cl_cap            -> cc_owns_grcg && !m_mode && gstate == G_IDLE
  K2  grcg_cl_arm            -> the same (the GRCG's capture, presented or not)

--selftest plants defects that must each make the proof FAIL.

  python3 tools/formal/check_arb_resp_inv.py [--selftest]
"""
import os
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ARB = "src/pc9821/core/pc9821_gvram_arb.sv"
XPKG = "src/pc9821/core/pc9821_xe10_timing_pkg.sv"
SUBSYS = "src/pc9821/core/pc9821_memory_subsystem.sv"
OTHERS = ["tests/pc9821/pc9821_gvram_dut.sv", "src/pc9821/core/pc9821_gvram_share.sv",
          "src/pc9821/video/pc9821_grcg.sv", "src/pc9821/core/pc9821_egc.sv",
          "src/pc9821/common/pc9821_dpram.sv"]
GATES = [".cpu_valid(gvr_valid && gvram_own_grcg)", ".cpu_valid(gvr_valid && gvram_own_egc)"]

PROPS = r"""
  // ---- check_arb_resp_inv.py (pasted into a copy; never in the tree) ----
  wire [3:0] iv_gs    = inv_grcg[22:19];
  wire [2:0] iv_tcr_i = inv_grcg[18:16];
  wire [2:0] iv_tcr_n = inv_grcg[15:13];
  wire       iv_valid = inv_grcg[12];
  wire       iv_burst = inv_grcg[11];
  wire       iv_write = inv_grcg[10];
  wire [3:0] iv_wbe   = inv_grcg[9:6];
  wire [3:0] iv_be    = inv_grcg[5:2];
  reg en_chk;   // gma_en one cycle ago
  always @(posedge clk) en_chk <= !reset && gma_en;
  // the plain read's datum register C_MWAIT used to load (cleared at the C_IDLE accept)
  reg [31:0] dout_chk;
  always @(posedge clk)
    if (reset) dout_chk <= 32'd0;
    else if ((cs == C_IDLE) && cpu_valid && cc_owns_plain) dout_chk <= 32'd0;
    else if ((cs == C_MWAIT) && cc_plain_done && !c_write_q) dout_chk <= cc_rdata;
  always @* begin
    if (!reset) begin
      assert (!(own_egc_q && own_grcg_q));
      assert ((cs == C_IDLE) || (!own_egc_q && !own_grcg_q));
      assert (!grcg_dbg_busy || (own_grcg_q && !own_egc_q));
      assert (!egc_dbg_busy || (own_egc_q && !own_grcg_q));
      assert (!egc_cpu_resp_valid || ((cs == C_IDLE) && !grcg_dbg_busy));
      assert (!(cs == C_RESP2) || cc_owns_plain);
      assert (!grcg_cpu_resp_valid || cc_owns_grcg);
      assert (!egc_cpu_resp_valid || (!(cs == C_RESP2) && !grcg_cpu_resp_valid));
      // tmg-120: G_RMWC is only entered inside a walk, where the arm's lane is m_lane, so the
      // merge byte formed from m_lane equals the one formed from the datum-dependent lane.
      // The plain read's datum is b_rdata itself: from the C_MWAIT done edge through C_RESP2 it
      // equals the copy C_MWAIT used to register (dout_chk below), and nothing can accept.
      assert (!((cs == C_VAL) || (cs == C_WAIT)) || c_line_mode);
      assert ((cs != C_MWAIT) || !c_line_mode);
      assert ((cs != C_IDLE) || !c_cl_valid);
      assert (!(((gstate != G_IDLE) || m_mode) && !own_egc_q && !own_grcg_q) || (cs != C_IDLE));
      assert (!((cs == C_MWAIT) && c_cl_valid) || ((gstate == G_IDLE) && !m_mode && !b_done_r));
      assert (!((cs == C_MWAIT) && b_done_r) || ((gstate == G_IDLE) && !m_mode));
      assert ((cs != C_VAL) || (!c_cl_valid && (gstate == G_IDLE) && !m_mode && !b_done_r));
      assert (!((cs == C_WAIT) && c_cl_valid) || ((gstate == G_IDLE) && !m_mode && !b_done_r));
      assert (!((cs == C_WAIT) && b_done_r) || ((gstate == G_IDLE) && !m_mode));
      assert (!((cs == C_RESP) || (cs == C_RESP2)) || (!c_cl_valid && (gstate == G_IDLE) && !m_mode));
      assert (!(((cs == C_RESP) || (cs == C_RESP2)) && !c_line_mode && !c_write_q) || (b_rdata == dout_chk));
      // pc9821_gvram_mem's port contract: a write is always an enabled access, and every state
      // that reads the array's registered data follows a cycle that issued an enabled access
      // (the array's read is ungated, so only that cycle's a_dout is the gated one).
      assert (!gma_we || gma_en);
      assert (!((gstate == G_RDC) || (gstate == G_RMWC) || (gstate == G_RBC)) || en_chk);
      assert (gstate != G_RMWC || m_mode);
      assert (gstate != G_RMWC || (pq[0].x_gr_d_m == pq[0].a_wdata[{pq[0].x_lane, 3'b000} +: 8]));
      assert (gstate != G_RMWC || (pq[1].x_gr_d_m == pq[1].a_wdata[{pq[1].x_lane, 3'b000} +: 8]));
      assert (gstate != G_RMWC || (pq[2].x_gr_d_m == pq[2].a_wdata[{pq[2].x_lane, 3'b000} +: 8]));
      assert (gstate != G_RMWC || (pq[3].x_gr_d_m == pq[3].a_wdata[{pq[3].x_lane, 3'b000} +: 8]));
      // The capture-arm invariant: the GRCG's live capture presentation (cap_arm, lane_live_cap,
      // the x_cap_arm arms) is only taken while the GRCG owns the port, no walk is in flight and
      // the array FSM is idle.
      assert (!grcg_cl_cap || (cc_owns_grcg && !m_mode));
      assert (!grcg_cl_cap || (gstate == G_IDLE));
      // The same of the GRCG's capture itself, which arms the period in both presentation forms.
      assert (!grcg_cl_arm || (cc_owns_grcg && !m_mode && (gstate == G_IDLE)));
      // ...which rests on the GRCG's FSM and the array FSM moving in step (iv_* is the GRCG's
      // state, PROBED out of its copy): every GRCG wait state owes exactly the completions the
      // array still has to deliver, and an idle GRCG leaves the array idle.
      assert (!(own_grcg_q && (iv_gs == 4'd0)) || ((gstate == G_IDLE) && !m_mode));
      assert (!iv_valid || (iv_gs == 4'd2) || (iv_gs == 4'd4) || (iv_gs == 4'd13));
      // G_STW, the store walk
      assert ((iv_gs != 4'd2) || (iv_valid ? (iv_write && !iv_burst && (gstate == G_IDLE) && !m_mode && !b_done_r)
                                         : b_done_r ? ((gstate == G_IDLE) && !m_mode)
                                         : (m_mode && ((gstate == G_IDLE) || (gstate == G_RMWC)))));
      // G_TDW, the two-word pair (one or two of them)
      assert ((iv_gs != 4'd4) || (iv_write && iv_burst && (iv_valid ? ((gstate == G_IDLE) && !m_mode && !b_done_r)
                                         : b_done_r ? ((gstate == G_IDLE) && !m_mode)
                                         : ((gstate == G_W2B) && !m_mode))));
      // G_TB and the response tail: the array idle
      assert (!((iv_gs == 4'd5) || (iv_gs == 4'd6) || (iv_gs == 4'd11) || (iv_gs == 4'd7)) ||
              ((gstate == G_IDLE) && !m_mode && !b_done_r));
      // G_TBW, the TCR read burst: the array owes tcr_n - tcr_i words
      assert ((iv_gs != 4'd13) || (iv_burst && !iv_write && (iv_wbe == iv_be) && (iv_be != 4'd0) &&
              (iv_tcr_i < iv_tcr_n) &&
              (iv_valid ? ((gstate == G_IDLE) && !m_mode && !b_done_r && (iv_tcr_i == 3'd0))
                        : (((gstate == G_RBC) && !m_mode && (rb_left_n != 3'd0) &&
                            ((rb_left_n + {2'd0, b_done_r}) == (iv_tcr_n - iv_tcr_i))) ||
                           ((gstate == G_IDLE) && !m_mode && b_done_r && (iv_tcr_i == iv_tcr_n - 3'd1))))));
      assert ((iv_gs == 4'd0) || (iv_gs == 4'd2) || (iv_gs == 4'd4) || (iv_gs == 4'd5) ||
              (iv_gs == 4'd13) || (iv_gs == 4'd6) || (iv_gs == 4'd11) || (iv_gs == 4'd7));
    end
  end
"""

PROBE_W = 23
PROBE = "{gstate, tcr_i, tcr_n, cl_valid_r, cl_burst_r, cl_write_r, cl_wbe_r, be_q, tdw_p1, p_both_q}"
GRCG = "src/pc9821/video/pc9821_grcg.sv"
DUT = "tests/pc9821/pc9821_gvram_dut.sv"
PROBE_EDITS = [
    (GRCG, "    output wire        dbg_grcg_store\n);",
     "    output wire        dbg_grcg_store,\n    output wire [%d:0] inv_grcg\n);" % (PROBE_W - 1)),
    (ARB, "    output wire         dbg_access_page\n);",
     "    output wire         dbg_access_page,\n    input  wire [%d:0] inv_grcg\n);" % (PROBE_W - 1)),
    (DUT, "  wire        grcg_dbg_busy, grcg_dbg_rmw, grcg_dbg_write;\n",
     "  wire        grcg_dbg_busy, grcg_dbg_rmw, grcg_dbg_write;\n  wire [%d:0] inv_grcg;\n" % (PROBE_W - 1)),
    (DUT, "      .grcg_dbg_busy(grcg_dbg_busy),", "      .inv_grcg(inv_grcg), .grcg_dbg_busy(grcg_dbg_busy),"),
    (DUT, "      .dbg_busy(grcg_dbg_busy),", "      .inv_grcg(inv_grcg), .dbg_busy(grcg_dbg_busy),"),
]

EGC_PROPS = r"""
  // ---- check_arb_resp_inv.py (pasted into a copy; never in the tree) ----
  reg [31:0] dout_chk;   // the read's datum register S_HOLD used to load
  always @(posedge clk)
    if (reset) dout_chk <= 32'hFFFF_FFFF;
    else if ((state == S_HOLD) && unit_read) dout_chk <= resp_data;
  always @* begin
    if (!reset) begin
      assert (!cpu_resp_valid || (state == S_IDLE));
      assert (!cpu_resp_valid || (cpu_dout == dout_chk));
    end
  end
"""

# The GRCG presents a store from its capture below 80 MHz and from its latched form at or above it
# (docs/dev/trade-candidates.md T28): both forms are proven.
CLOCKS = (50_000_000, 90_000_000)

STUBS = [("src/pc9821/core/pc9821_gvram_mem.sv", "pc9821_gvram_mem"),
         ("src/pc9821/core/pc9821_gvram_scan.sv", "pc9821_gvram_scan")]

PLANTS = [
    (ARB, "end else if (!any_inflight) begin\n      own_egc_q  <= cc_owns_egc_comb;",
     "end else if (1'b1) begin\n      own_egc_q  <= cc_owns_egc_comb;"),
    ("tests/pc9821/pc9821_gvram_dut.sv", ".cpu_valid(gvr_valid && own_grcg)", ".cpu_valid(gvr_valid)"),
    ("tests/pc9821/pc9821_gvram_dut.sv", ".cpu_valid(gvr_valid && own_egc)", ".cpu_valid(gvr_valid)"),
    (ARB, "wire  [7:0] x_gr_d_m   = a_wdata[{m_lane[1:0], 3'b000} +: 8];",
     "wire  [7:0] x_gr_d_m   = a_wdata[{m_lane[1:0] ^ 2'b01, 3'b000} +: 8];"),
    (ARB, "              m_mode  <= 1'b1;\n              if (ef_wr && gr_merge) begin",
     "              m_mode  <= 1'b0;\n              if (ef_wr && gr_merge) begin"),
    (ARB, "C_IDLE: if (cpu_valid && cc_owns_plain) begin", "C_IDLE: if (cpu_valid) begin"),
    (ARB, "      b_done_r <= 1'b0;\n\n      case (gstate)",
     "      b_done_r <= 1'b0;\n      if (cs == C_RESP) b_rdata <= ~b_rdata;\n\n      case (gstate)"),
    ("src/pc9821/core/pc9821_egc.sv", "          if (unit_read) cpu_resp_valid <= 1'b1;",
     "          if (unit_read) begin cpu_resp_valid <= 1'b1; resp_data <= ~resp_data; end"),
    (ARB, "          G_RMWC: begin\n            p_en   = 1'b1;", "          G_RMWC: begin\n            p_en   = 1'b0;"),
    (ARB, "          G_RBC: if (rb_left_n != 3'd1) begin", "          G_RBC: if ((rb_left_n != 3'd1) && (rb_left_n != 3'd2)) begin"),
    (GRCG, "G_STW: if (cl_done) gstate <= G_IDLE;", "G_STW: gstate <= G_IDLE;"),
]
# Plants only the presentation-register form can show (below 80 MHz they are no change).
PLANTS_REG = [
    (GRCG, "wire cl_valid_set = store_accept |", "wire cl_valid_set = cap_store |"),
]


def port_stub(rel, name):
    src = open(os.path.join(REPO, rel)).read()
    a = src.index("module " + name)
    b = src.index(");", a)
    return src[a:b + 2] + "\nendmodule\n"


def prove(plant=None, hz=None):
    texts = {}
    for rel in [ARB] + OTHERS:
        texts[rel] = open(os.path.join(REPO, rel)).read()
    if plant:
        rel, a, b = plant
        if texts[rel].count(a) != 1:
            sys.exit("plant anchor must occur exactly once in %s: %r" % (rel, a))
        texts[rel] = texts[rel].replace(a, b)
    for rel, a, b in PROBE_EDITS:
        assert texts[rel].count(a) == 1, (rel, a)
        texts[rel] = texts[rel].replace(a, b)
    g = texts[GRCG]
    k = g.rindex("endmodule")
    texts[GRCG] = g[:k] + "  assign inv_grcg = %s;\n" % PROBE + g[k:]
    # yosys's parser takes a package import at file scope but not as a module item.
    egc = "src/pc9821/core/pc9821_egc.sv"
    imp = "  import pc9821_egc_pkg::*;\n"
    assert texts[egc].count(imp) == 1 and texts[egc].count("endpackage\n") == 1
    texts[egc] = texts[egc].replace(imp, "").replace("endpackage\n", "endpackage\n" + imp.strip() + "\n")
    # ... nor an enum-typed localparam or variable: the 4-bit vector it is (egc_state_e is
    # `enum logic [3:0]`), the same bits.
    for a, b in (("localparam egc_state_e ", "localparam [3:0] "),
                 ("pc9821_egc_pkg::egc_state_e state;", "reg [3:0] state;")):
        assert texts[egc].count(a) == 1, a
        texts[egc] = texts[egc].replace(a, b)
    # The Xe10 class table's package, read ahead of the arbiter, and the arbiter's import of it
    # hoisted to file scope (the same parser limit as the EGC's).
    ximp = "  import pc9821_xe10_timing_pkg::*;\n"
    assert texts[ARB].count(ximp) == 1
    texts[ARB] = (open(os.path.join(REPO, XPKG)).read() + "\n" + ximp.strip() + "\n" +
                  texts[ARB].replace(ximp, ""))
    k = texts[egc].rindex("endmodule")
    texts[egc] = texts[egc][:k] + EGC_PROPS + texts[egc][k:]
    arb = texts[ARB]
    k = arb.rindex("endmodule")
    texts[ARB] = arb[:k] + PROPS + arb[k:]
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        names = []
        for i, rel in enumerate([ARB] + OTHERS):
            fn = os.path.join(tmp, "f%d.sv" % i)
            open(fn, "w").write(texts[rel])
            names.append(fn)
        fn = os.path.join(tmp, "stubs.sv")
        open(fn, "w").write("".join(port_stub(r, n) for r, n in STUBS))
        names.append(fn)
        chp = (" -chparam SYS_CLOCK_HZ %d" % hz) if hz else ""
        script = ("read_verilog -sv -formal %s; hierarchy -top pc9821_gvram_dut%s; proc; chformal -lower; flatten; "
                  "memory; opt_clean; setundef -undriven -anyseq; opt -fast; "
                  "sat -tempinduct -prove-asserts -set-init-undef -set-def-inputs -set-def-formal -seq 1 -set-at 1 reset 1 -show-ports -maxsteps 6 -verify%s"
                  % (" ".join(names), chp, os.environ.get("ARB_INV_SHOW", "")))
        r = subprocess.run(["yosys"] + ([] if os.environ.get("ARB_INV_VERBOSE") else ["-q"]) + ["-p", script], cwd=tmp, capture_output=True, text=True)
    ok = r.returncode == 0
    if os.environ.get("ARB_INV_VERBOSE"):
        open(os.path.join(REPO, ".build", "arb_resp_inv.log"), "w").write(r.stdout + r.stderr)
    return ok, r.stdout + r.stderr


def main():
    sub = open(os.path.join(REPO, SUBSYS)).read()
    bad = 0
    for g in GATES:
        if g not in sub:
            print("pc9821_memory_subsystem no longer gates an engine as the proof assumes: %s" % g)
            bad += 1
    for hz in CLOCKS:
        ok, log = prove(hz=hz)
        print("arb response-routing invariants at %d MHz: %s" % (hz // 1_000_000, "PROVEN" if ok else "FAILED"))
        if not ok:
            print(log[-4000:])
            bad += 1
    if "--selftest" in sys.argv:
        for hz in CLOCKS:
            for p in PLANTS + (PLANTS_REG if hz >= 80_000_000 else []):
                pok, plog = prove(p, hz)
                pok = pok or "proof did fail" not in plog
                print("  plant at %d MHz %s: %s" % (hz // 1_000_000, "NOT caught" if pok else "caught",
                                                   p[2][:60].replace("\n", " ")))
                bad += pok
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
