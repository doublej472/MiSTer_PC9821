#!/usr/bin/env python3
"""Build the unwedge core (tools/unwedge/README.md): the repository's framework (sys/) with the
scaler removed (MISTER_DEBUG_NOHDMI, a framework switch) and uwprobe.v driving the scaler's
f2sdram port, plus an emu that only answers Main_MiSTer (unwedge_emu.sv).

sys/ is frozen, so the build copies it into the build directory and edits the copy there: the
port driver goes in beside the scaler's port wires, and f2sdram port 1 (normally the core's DDRAM
port) is handed to the driver for its command mailbox. Every edit asserts the exact text it
replaces, so a framework sync that moves it fails here instead of building something else.

  python3 tools/unwedge/build_unwedge.py [--out .build/unwedge-core] [--check]

--check applies the edits in a temporary directory and stops (no Quartus). Otherwise Quartus runs
in the container tools/build.py uses (QUARTUS_IMAGE, CONTAINER_RUNTIME) and the RBF lands at
<out>/output_files/unwedge.rbf.
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
HERE = Path(__file__).resolve().parent

WIRES = """wire        r1_clk;
wire [28:0] r1_address;
wire  [7:0] r1_burstcount;
wire        r1_waitrequest;
wire        r1_read;
wire [63:0] r1_writedata;
wire  [7:0] r1_byteenable;
wire        r1_write;
wire [63:0] r1_readdata;
wire        r1_readdatavalid;

"""

DRIVER = """reg uw_rst0 = 1, uw_rst1 = 1;
always @(posedge clk_100m) begin uw_rst0 <= reset; uw_rst1 <= uw_rst0; end
wire [15:0] uw_seq;
uwprobe uwprobe
(
	.clk(clk_100m), .reset(uw_rst1),
	.v_address(vbuf_address), .v_burstcount(vbuf_burstcount), .v_waitrequest(vbuf_waitrequest),
	.v_writedata(vbuf_writedata), .v_byteenable(vbuf_byteenable), .v_write(vbuf_write),
	.v_readdata(vbuf_readdata), .v_readdatavalid(vbuf_readdatavalid), .v_read(vbuf_read),
	.r_address(r1_address), .r_burstcount(r1_burstcount), .r_waitrequest(r1_waitrequest),
	.r_writedata(r1_writedata), .r_byteenable(r1_byteenable), .r_write(r1_write),
	.r_readdata(r1_readdata), .r_readdatavalid(r1_readdatavalid), .r_read(r1_read),
	.dbg_seq(uw_seq)
);
assign r1_clk = clk_100m;

"""

RAM1 = ("clk", "address", "burstcount", "waitrequest", "readdata", "readdatavalid", "read",
        "writedata", "byteenable", "write")

QSF = """set_global_assignment -name TOP_LEVEL_ENTITY sys_top
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name GENERATE_RBF_FILE ON
set_global_assignment -name LAST_QUARTUS_VERSION "17.0.2 Standard Edition"
set_global_assignment -name MIN_CORE_JUNCTION_TEMP "-40"
set_global_assignment -name MAX_CORE_JUNCTION_TEMP 100
set_global_assignment -name NUM_PARALLEL_PROCESSORS 4
set_global_assignment -name VERILOG_MACRO "MISTER_DEBUG_NOHDMI=1"
set_global_assignment -name SYSTEMVERILOG_FILE unwedge_emu.sv
set_global_assignment -name VERILOG_FILE uwprobe.v
set_global_assignment -name SDC_FILE unwedge.sdc
source sys/sys.tcl
source sys/sys_analog.tcl
"""


def patch_sys_top(text):
    """The repository's sys/sys_top.v -> the unwedge core's copy (exact-text edits)."""
    def once(old, new):
        nonlocal text
        if text.count(old) != 1:
            raise SystemExit(f"build_unwedge: sys_top.v no longer holds exactly one {old.strip()[:60]!r}")
        text = text.replace(old, new)
    once("sysmem_lite sysmem\n", WIRES + "sysmem_lite sysmem\n")
    for sig in RAM1:
        once(f".ram1_{sig}(ram_{sig}),", f".ram1_{sig}(r1_{sig}),")
    once("wire  [23:0] hdmi_data;\n", DRIVER + "wire  [23:0] hdmi_data;\n")
    return text


def make_tree(out):
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    shutil.copytree(ROOT / "sys", out / "sys")
    top = out / "sys" / "sys_top.v"
    top.write_text(patch_sys_top(top.read_text()))
    for f in ("uwprobe.v", "unwedge_emu.sv"):
        shutil.copy(HERE / f, out / f)
    (out / "unwedge.sdc").write_text("derive_pll_clocks\nderive_clock_uncertainty\n")
    (out / "unwedge.qsf").write_text(QSF)
    (out / "unwedge.qpf").write_text('QUARTUS_VERSION = "17.0"\nPROJECT_REVISION = "unwedge"\n')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=Path, default=ROOT / ".build" / "unwedge-core")
    ap.add_argument("--check", action="store_true", help="apply the edits in a temporary tree and stop")
    a = ap.parse_args()
    if a.check:
        with tempfile.TemporaryDirectory() as td:
            make_tree(Path(td) / "t")
        print("build_unwedge --check: PASS (sys_top.v edits apply)")
        return 0
    make_tree(a.out)
    rt = os.environ.get("CONTAINER_RUNTIME", "podman")
    img = os.environ.get("QUARTUS_IMAGE", "docker.io/raetro/quartus:mister")
    cmd = [rt, "run", "--rm", "-e", "HOME=/tmp", "-v", f"{a.out.resolve()}:/work", "-w", "/work", img,
           "/opt/intelFPGA/quartus/bin/quartus_sh", "--flow", "compile", "unwedge"]
    with open(a.out / "build.log", "w") as log:
        rc = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT).returncode
    rbf = a.out / "output_files" / "unwedge.rbf"
    if rc or not rbf.is_file():
        print(f"build_unwedge: Quartus failed (rc {rc}); see {a.out / 'build.log'}", file=sys.stderr)
        return 1
    print(rbf)
    return 0


if __name__ == "__main__":
    sys.exit(main())
