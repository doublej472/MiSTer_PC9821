#!/usr/bin/env python3
"""check_pal256_altsyncram.py -- prove pc9821_gfx_palette's Quartus branch (three explicit true dual-port
altsyncram lanes for the 256-colour table) equal to its Verilator branch (the RTL every bench simulates).

The benches never see the altsyncram branch, so this runs both branches of the working tree's file side
by side under iverilog, the altsyncram one on Intel's own simulation model (altera_mf.v from the Quartus
image), and compares colour, colour256 and the read-back on every clk over 200,000 clks of UNCONSTRAINED
traffic: back-to-back writes, the dot index on the written entry half the time, a narrow index set so
writes and reads collide. --selftest plants three wrong configurations (no read enable on port A,
mixed-port DONT_CARE, swapped dot lanes); each must FAIL.

  python3 tools/formal/check_pal256_altsyncram.py [--selftest] [--altera-mf FILE] [--sim-image IMAGE]

iverilog runs from PATH, or inside --sim-image (or $IVERILOG_IMAGE) under $CONTAINER_RUNTIME (podman).
altera_mf.v is read from the Quartus image unless --altera-mf names a copy. With no iverilog this
prints SKIP and exits 2, never a pass.
"""
import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SRC = REPO / "src/pc9821/video/pc9821_gfx_palette.sv"
WORK = REPO / ".build" / "pal256-altsyncram"
QUARTUS_IMAGE = "docker.io/raetro/quartus:mister"
ALTERA_MF = "/opt/intelFPGA/quartus/eda/sim_lib/altera_mf.v"
RUNTIME = os.environ.get("CONTAINER_RUNTIME", "podman")

PLANTS = [
    (".rden_a(!lane_we[l])", ".rden_a(1'b1)"),
    ('.read_during_write_mode_mixed_ports("OLD_DATA")', '.read_during_write_mode_mixed_ports("DONT_CARE")'),
    ("{lane_qb[1], lane_qb[0], lane_qb[2]}", "{lane_qb[0], lane_qb[1], lane_qb[2]}"),
]

# The DUT inputs are wires fed from regs: altera_mf declares tri1 ports, which iverilog cannot drive from a
# variable through the hierarchy.
TB = r"""`timescale 1ns/1ps
module tb;
  reg c0 = 1'b0;
  always #5 c0 = ~c0;
  wire clk = c0;
  reg  [7:0]  idx = 0;
  reg         mode16 = 1;
  reg  [31:0] dig = 32'h3715_2604;
  reg         we = 0;
  reg  [3:0]  widx = 0;
  reg  [1:0]  wchan = 0;
  reg  [3:0]  wdata = 0;
  reg         p256_we = 0;
  reg  [7:0]  p256_widx = 0;
  reg  [1:0]  p256_wchan = 0;
  reg  [7:0]  p256_wdata = 0;
  reg  [7:0]  idx256 = 0;
  wire [7:0]  w_idx = idx;
  wire        w_mode16 = mode16;
  wire [31:0] w_dig = dig;
  wire        w_we = we;
  wire [3:0]  w_widx = widx;
  wire [1:0]  w_wchan = wchan;
  wire [3:0]  w_wdata = wdata;
  wire        w_p256_we = p256_we;
  wire [7:0]  w_p256_widx = p256_widx;
  wire [1:0]  w_p256_wchan = p256_wchan;
  wire [7:0]  w_p256_wdata = p256_wdata;
  wire [7:0]  w_idx256 = idx256;
  wire [11:0] c_a, c_b;
  wire [23:0] c256_a, c256_b, rd_a, rd_b;
  pal_rtl a (.clk(clk), .idx(w_idx), .mode16(w_mode16), .dig(w_dig), .we(w_we), .widx(w_widx),
             .wchan(w_wchan), .wdata(w_wdata), .colour(c_a), .p256_we(w_p256_we), .p256_widx(w_p256_widx),
             .p256_wchan(w_p256_wchan), .p256_wdata(w_p256_wdata), .idx256(w_idx256),
             .colour256(c256_a), .p256_rdata(rd_a));
  pal_alt b (.clk(clk), .idx(w_idx), .mode16(w_mode16), .dig(w_dig), .we(w_we), .widx(w_widx),
             .wchan(w_wchan), .wdata(w_wdata), .colour(c_b), .p256_we(w_p256_we), .p256_widx(w_p256_widx),
             .p256_wchan(w_p256_wchan), .p256_wdata(w_p256_wdata), .idx256(w_idx256),
             .colour256(c256_b), .p256_rdata(rd_b));
  integer errors = 0, cycles = 0, hits = 0, b2b = 0, n;
  integer seed = 32'h5EED_A2A2;
  reg prev;
  always @(negedge clk) begin
    cycles = cycles + 1;
    if ({c_a, c256_a, rd_a} !== {c_b, c256_b, rd_b}) begin
      errors = errors + 1;
      if (errors <= 10)
        $display("MISMATCH @%0t colour %03x/%03x colour256 %06x/%06x read-back %06x/%06x",
                 $time, c_a, c_b, c256_a, c256_b, rd_a, rd_b);
    end
  end
  initial begin
    prev = 0;
    for (n = 0; n < 200000; n = n + 1) begin
      @(negedge clk);
      #1;
      p256_we = (($random(seed) & 1) != 0);
      p256_wchan = $random(seed);
      p256_wdata = $random(seed);
      if (($random(seed) & 3) == 0) p256_widx = $random(seed) & 8'h07;
      idx256 = (($random(seed) & 1) != 0) ? p256_widx : ($random(seed) & 8'h07);
      if (p256_we && idx256 == p256_widx) hits = hits + 1;
      if (p256_we && prev) b2b = b2b + 1;
      prev = p256_we;
      idx = $random(seed);
      we = (($random(seed) & 3) == 0); widx = $random(seed); wchan = $random(seed); wdata = $random(seed);
    end
    @(negedge clk); p256_we = 0; we = 0;
    repeat (4) @(negedge clk);
    $display("NOTE %0d clks, %0d dot reads of the entry written in their clk, %0d back-to-back writes",
             cycles, hits, b2b);
    if (errors != 0 || hits < 1000 || b2b < 1000) $display("RESULT FAIL: %0d mismatches", errors);
    else $display("RESULT PASS");
    $finish;
  end
endmodule
"""


def duts(text):
    rtl = text.replace("module pc9821_gfx_palette", "module pal_rtl", 1)
    alt = text.replace("module pc9821_gfx_palette", "module pal_alt", 1)
    return "`define VERILATOR\n" + rtl + "\n`undef VERILATOR\n" + alt


def run(text, sim_image):
    (WORK / "duts.sv").write_text(duts(text))
    cmd = "iverilog -g2012 -s tb -o sim duts.sv altera_mf.v tb.sv && vvp -n sim"
    if shutil.which("iverilog"):
        r = subprocess.run(["sh", "-c", cmd], cwd=WORK, capture_output=True, text=True)
    else:
        r = subprocess.run([RUNTIME, "run", "--rm", "-v", f"{WORK}:/w:Z", "-w", "/w", sim_image,
                            "sh", "-c", cmd], capture_output=True, text=True)
    out = r.stdout + r.stderr
    note = [ln for ln in out.splitlines() if ln.startswith(("NOTE", "MISMATCH", "RESULT"))][:4]
    return "RESULT PASS" in out, note or out.splitlines()[-5:]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--altera-mf")
    ap.add_argument("--sim-image", default=os.environ.get("IVERILOG_IMAGE"))
    args = ap.parse_args()
    if not shutil.which("iverilog") and not args.sim_image:
        print("SKIP: no iverilog on PATH and no --sim-image / $IVERILOG_IMAGE")
        return 2
    WORK.mkdir(parents=True, exist_ok=True)
    mf = WORK / "altera_mf.v"
    if args.altera_mf:
        shutil.copy(args.altera_mf, mf)
    elif not mf.exists():
        r = subprocess.run([RUNTIME, "run", "--rm", QUARTUS_IMAGE, "cat", ALTERA_MF], capture_output=True)
        if r.returncode != 0 or not r.stdout:
            print("SKIP: cannot read altera_mf.v from %s (give --altera-mf)" % QUARTUS_IMAGE)
            return 2
        mf.write_bytes(r.stdout)
    (WORK / "tb.sv").write_text(TB)
    text = SRC.read_text()
    ok, note = run(text, args.sim_image)
    print("%-44s %s" % ("altsyncram lanes == RTL lanes", "PROVEN" if ok else "FAILED"))
    for ln in note:
        print("  " + ln)
    bad = not ok
    if args.selftest:
        for a, b in PLANTS:
            if a not in text:
                print("  plant anchor missing: %s" % a)
                bad = True
                continue
            caught = not run(text.replace(a, b, 1), args.sim_image)[0]
            print("  plant %s: %s" % ("caught" if caught else "NOT caught", a))
            bad |= not caught
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
