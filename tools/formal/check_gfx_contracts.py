#!/usr/bin/env python3
"""check_gfx_contracts.py -- prove the GDC and EGC interface-range contracts by induction.

yosys `sat -tempinduct` over the REAL pc9821_gdc2.sv and pc9821_egc.sv text (every input free),
as tools/formal/check_storebuf_head_inv.py does: the property block is pasted into a copy, never the tree.
Each invariant is the range one arithmetic datapath relies on:

 egc:  stack <= STACK_MAX (the 6-bit ring stack never wraps: a feed adds at most 16 while
       stack <= 16), remain and pr_remain_1/n <= REMAIN_MAX (leng is 12 bits, +1). remain != 0
       (mask_step's (rm - 1) << 3 index needs it) is a simulation assertion only: the induction
       does not close without relating pr_remain_* to the stable shifter state.
 gdc2: the command FIFO count (cf_cnt <= 16, == wp - rp), the SCROLL write pointer
       (gdc2_ptr + gdc2_left == 16), the parameter receive pointer (recv_ptr + recv_left == the
       command's byte count, so gdc2_vect/gdc2_csrw/gdc2_code/gdc2_mask never index past their
       arrays) and a WRITE draw's counter staying below 2^14 (d_left[15:14] == 0 outside a figure: the unit
       count is DC, 14 bits). A figure's zoom counters staying within gdc2_zoom is not proven.

REMAIN_MAX and STACK_MAX are read from the declared localparams beside the registers in the RTL.

  python3 tools/formal/check_gfx_contracts.py [--only egc|gdc2] [--selftest]   (exit 0 = proven)
"""
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
EGC = "src/pc9821/core/pc9821_egc.sv"
GDC2 = "src/pc9821/video/pc9821_gdc2.sv"
DPRAM = "src/pc9821/common/pc9821_dpram.sv"


def strip_sim(src):
    """Drop `ifdef VERILATOR blocks and // synthesis translate_off spans (yosys reads neither's intent)."""
    out, skip, off = [], 0, False
    for line in src.splitlines(keepends=True):
        t = line.strip()
        if t.startswith("`ifdef VERILATOR"):
            skip += 1
            continue
        if skip and t.startswith("`endif"):
            skip -= 1
            continue
        if re.match(r"//\s*synthesis translate_off", t):
            off = True
            continue
        if re.match(r"//\s*synthesis translate_on", t):
            off = False
            continue
        if not skip and not off:
            out.append(line)
    return "".join(out)


def declared(src, name):
    m = re.search(r"localparam\s+(?:\[[^\]]*\]\s*)?%s\s*=\s*\d*'d(\d+)\s*;" % name, src)
    if not m:
        sys.exit("check_gfx_contracts: declared range %s not found in the RTL" % name)
    return int(m.group(1))


def egc_text(plant):
    src = open(os.path.join(REPO, EGC)).read()
    smax, rmax = declared(src, "STACK_MAX"), declared(src, "REMAIN_MAX")
    src = strip_sim(src)
    m = re.search(r"package pc9821_egc_pkg;.*?endpackage", src, re.S)
    lp = "".join("localparam [3:0] %s = %s;\n" % ab for ab in re.findall(r"(EGC_\w+)\s*=\s*(4'd\d+)", m.group(0)))
    src = src.replace(m.group(0), "").replace("import pc9821_egc_pkg::*;", lp)
    src = src.replace("localparam egc_state_e", "localparam [3:0]")
    src = src.replace("pc9821_egc_pkg::egc_state_e state", "reg [3:0] state")
    prop = f"""
  // ---- check_gfx_contracts.py (pasted into a copy; never in the tree) ----
  always @* if (!reset) begin
    assert (stack <= 6'd{smax});
    assert (remain <= 13'd{rmax});
    assert (pr_remain_1 <= 13'd{rmax});
    assert (pr_remain_n <= 13'd{rmax});
  end
"""
    return inject(src, prop, plant)


def gdc2_text(plant):
    src = strip_sim(open(os.path.join(REPO, GDC2)).read())
    src = src[:src.index("module pc9821_gdc2_pace")]   # the pace helper is unelaborated at WRITE_PACE_NS = 0
    if plant:
        a, b = plant
        if src.count(a) != 1:
            sys.exit("plant anchor must occur exactly once: %r" % a)
        src = src.replace(a, b)
    m = re.search(r"\breg\s+\[(\d+):0\]\s+d_left\s*;", src)
    if not m:
        sys.exit("check_gfx_contracts: reg [...] d_left not found in %s" % GDC2)
    if int(m.group(1)) >= 14:
        return None
    prop = """
  // ---- check_gfx_contracts.py (pasted into a copy; never in the tree) ----
  always @* if (!rst_n_sys) begin end else begin
    assert (cf_cnt <= 5'd16);
    assert (cf_cnt[3:0] == (cf_wp - cf_rp));
    if (gdc2_left != 5'd0) assert ({1'b0, gdc2_ptr} + gdc2_left == 6'd16);
    if (gdc2_recv_left != 4'd0) begin
      if ((gdc2_recv_tgt == RCV_CSRW) || (gdc2_recv_tgt == RCV_CSRFORM))
        assert ({1'b0, gdc2_recv_ptr} + gdc2_recv_left == 5'd3);
      else if (gdc2_recv_tgt == RCV_VECTW)
        assert ({1'b0, gdc2_recv_ptr} + gdc2_recv_left == 5'd11);
      else if (gdc2_recv_tgt == RCV_MASK)
        assert ({1'b0, gdc2_recv_ptr} + gdc2_recv_left == 5'd2);
      else if ((gdc2_recv_tgt == RCV_ZOOM) || (gdc2_recv_tgt == RCV_PITCH))
        assert ({1'b0, gdc2_recv_ptr} + gdc2_recv_left == 5'd1);
      else if (gdc2_recv_tgt == RCV_CODE)
        assert ({1'b0, gdc2_recv_ptr} + gdc2_recv_left <= 5'd2);
      else assert (1'b0);
    end
    if ((d_state == D_FSTEP) || (d_state == D_FADV)) assert (d_fig);
  end
"""
    return inject(src, prop, None)


def inject(src, prop, plant):
    if os.environ.get("GFX_PROP"):   # debugging: replace the property body
        prop = "\n" + os.environ["GFX_PROP"] + "\n"
    if plant:
        a, b = plant
        if src.count(a) != 1:
            sys.exit("plant anchor must occur exactly once: %r" % a)
        src = src.replace(a, b)
    k = src.rindex("endmodule")
    return src[:k] + prop + src[k:]


def prove(text, top, steps):
    if text is None:
        return False, "structural range check failed (d_left wider than 14 bits)"
    os.makedirs(os.path.join(REPO, ".build"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=os.path.join(REPO, ".build")) as tmp:
        open(os.path.join(tmp, "h.sv"), "w").write(text)
        open(os.path.join(tmp, "dpram.sv"), "w").write(open(os.path.join(REPO, DPRAM)).read())
        script = ("read_verilog -sv -formal -lib dpram.sv; read_verilog -sv -formal h.sv; hierarchy -top %s; proc; "
                  "chformal -lower; flatten; delete t:pc9821_dpram; memory; memory_map; opt_clean; "
                  "setundef -undriven -anyseq; opt -fast; sat -tempinduct -prove-asserts -set-init-undef "
                  "-set-def-inputs -set-def-formal -seq 1 -set-at 1 %s 1 -maxsteps %d -verify"
                  % (top, "reset" if top == "pc9821_egc" else "rst_n_sys", steps))
        if top == "pc9821_gdc2":
            script = script.replace("-set-at 1 rst_n_sys 1", "-set-at 1 rst_n_sys 0")
        r = subprocess.run(["yosys"] + ([] if os.environ.get("GFX_LOG") else ["-q"]) + ["-p", script],
                           cwd=tmp, capture_output=True, text=True)
        if os.environ.get("GFX_LOG"):
            open(os.environ["GFX_LOG"], "w").write(r.stdout + r.stderr)
    return r.returncode == 0, r.stdout[-3000:] + r.stderr[-1500:]


FAMILIES = {
    "egc": (egc_text, "pc9821_egc", 8),
    "gdc2": (gdc2_text, "pc9821_gdc2", 8),
}

PLANTS = {
    "egc": [
        ("egc: feed gate <= 24 (stack can reach 40)", "wire       feed_gate   = (stack <= 6'd16);",
         "wire       feed_gate   = (stack <= 6'd24);"),
        ("egc: LENG re-arm +2 (remain can reach 4097)", "remain  <= {1'd0, reg_leng[11:0]} + 13'd1;",
         "remain  <= {1'd0, reg_leng[11:0]} + 13'd2;"),
    ],
    "gdc2": [
        ("gdc2: FIFO push at count 17", "(cf_cnt != 5'd16);\n  wire cf_pop_w", "(cf_cnt != 5'd17);\n  wire cf_pop_w"),
        ("gdc2: VECTW takes twelve bytes", "gdc2_recv_left <= 4'd11;", "gdc2_recv_left <= 4'd12;"),
        ("gdc2: d_left widened past 14 bits", "reg [13:0] d_left;",
         "reg [15:0] d_left;"),
        ("gdc2: SCROLL count exceeds 16", "gdc2_left <= 5'd16 - {1'b0, p_din[3:0]};",
         "gdc2_left <= 5'd17 - {1'b0, p_din[3:0]};"),
    ],
}


def main():
    only = sys.argv[sys.argv.index("--only") + 1] if "--only" in sys.argv else None
    bad = False
    for fam, (mk, top, steps) in FAMILIES.items():
        if only and only != fam:
            continue
        ok, log = prove(mk(None), top, steps)
        print("%s contracts (induction): %s" % (fam, "PROVEN" if ok else "FAILED"))
        if not ok:
            print(log)
        bad |= not ok
    if "--selftest" in sys.argv:
        for fam, plants in PLANTS.items():
            if only and only != fam:
                continue
            mk, top, steps = FAMILIES[fam]
            for name, a, b in plants:
                ok, _ = prove(mk((a, b)), top, steps)
                print("  plant %s: %s" % ("NOT caught" if ok else "caught", name))
                bad |= ok
        print("check_gfx_contracts: selftest %s" % ("FAIL" if bad else "PASS"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
