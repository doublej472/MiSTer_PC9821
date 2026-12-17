#!/usr/bin/env python3
"""check_iobus_lane_inv.py -- prove pc9821_iobus's lane select cut exact on the working tree
(docs/dev/timing.md, the I/O FSM lane select).

The tool re-creates the dropped `dev_lane` register as a shadow in a COPY of the module and proves
by induction from reset (yosys `sat -tempinduct`) that `lane == shadow` in every S_DEVWAIT cycle;
every device is a stub from its own port list (tools/formal/iobus_formal.py), all inputs free. Two more
properties: the lane walk's one-step-ahead registers are exact (`port_addr = {base_addr[15:2], lane}`
equals `base_addr[15:0] + lane`, `lane == first_lane(pending_be)`, chip selects decoded from the
presented port), and `cpu_dout` is the wire `read_data`, equal to the old S_REPLY-registered copy
whenever cpu_resp_valid is high.

--selftest plants defects that must each make the proof FAIL.

  python3 tools/formal/check_iobus_lane_inv.py [--selftest]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import iobus_formal  # noqa: E402

PROP = r"""
  // ---- check_iobus_lane_inv.py (pasted into a copy; never in the tree) ----
  reg [1:0] lane_chk_held;   // the dropped dev_lane: the lane S_BYTE presented
  always @(posedge clk) if (state == S_BYTE) lane_chk_held <= lane;
  always @* if (!reset && state == S_DEVWAIT) assert (lane == lane_chk_held);
"""

PROP_PORT = r"""
  // ---- check_iobus_lane_inv.py, the lane port (pasted into a copy; never in the tree) ----
  always @* if (!reset) assert (port_addr == base_addr[15:0] + {14'd0, lane});
  // the lane walk one step ahead: the registered lane is the combinational one it replaced, and
  // the registered selects were decoded from the port this cycle presents
  always @* if (!reset) assert (lane == first_lane(pending_be));
  reg [15:0] lane_chk_dec;
  reg        lane_chk_up;
  always @(posedge clk) begin lane_chk_dec <= port_addr_nx; lane_chk_up <= !reset; end
  always @* if (!reset && lane_chk_up) assert (lane_chk_dec == port_addr);
"""
PROP_DOUT = r"""
  // ---- check_iobus_lane_inv.py, the response datum (pasted into a copy; never in the tree) ----
  reg [31:0] dout_chk;   // the dropped cpu_dout register: loaded from read_data in S_REPLY
  always @(posedge clk)
    if (reset) dout_chk <= 32'hFFFF_FFFF; else if (state == S_REPLY) dout_chk <= read_data;
  always @* if (!reset) assert (!cpu_resp_valid || (state == S_HOLD));
  always @* if (!reset && cpu_resp_valid) assert (cpu_dout == dout_chk);
"""
REPLY_READY = "          cpu_ready <= 1'b1;\n          cpu_resp_valid <= !request_write;\n"
DOUT_PLANTS = [
    (REPLY_READY, "          read_data <= ~read_data;\n" + REPLY_READY),
    ("        S_HOLD: state <= S_IDLE;\n",
     "        S_HOLD: begin state <= S_IDLE; cpu_resp_valid <= cpu_resp_valid; end\n"),
]
BASE_LOAD = "            base_addr <= {cpu_addr[31:2], 2'b00};\n"
LANE_ADV = "                           || ((state == S_DEVWAIT) && !device_rd_hold);\n"
PORT_PLANTS = [
    (BASE_LOAD, "            base_addr <= cpu_addr;\n"),
    (LANE_ADV, "                           ;\n"),
    (LANE_ADV, "                           || (state == S_DEVWAIT);\n"),
]

DEVWAIT_ENTRY = "            state <= S_DEVWAIT;\n"
DEVWAIT_CAPTURE = ("          if (!device_rd_hold) begin\n"
                   "            read_data[{lane, 3'b000} +: 8] <= lane_rdata;\n")
FLUSH_EXIT = ("        S_FLUSH: if (flush_done)\n"
              "          state <= (pending_be == 4'd0) ? S_REPLY : S_BYTE;\n")

PLANTS = [
    (DEVWAIT_ENTRY, "            pending_be <= pending_be & ~lane_mask;\n" + DEVWAIT_ENTRY),
    (DEVWAIT_CAPTURE, "          if (device_rd_hold) pending_be <= pending_be & ~lane_mask;\n"
                      + DEVWAIT_CAPTURE),
    (FLUSH_EXIT, "        S_FLUSH: if (flush_done)\n"
                 "          state <= (pending_be == 4'd0) ? S_REPLY : S_DEVWAIT;\n"),
]


def prove(plant=None, prop=PROP):
    return iobus_formal.prove_property(prop, [plant] if plant else [])


def main():
    ok, log = prove()
    print("iobus S_DEVWAIT -> first_lane(pending_be) == the lane S_BYTE presented: %s"
          % ("PROVEN" if ok else "FAILED"))
    bad = 0 if ok else 1
    if not ok:
        print(log[-3000:])
    pok, plog = prove(prop=PROP_PORT)
    print("iobus lane walk one step ahead (lane, port_addr, selects) == the combinational form: %s"
          % ("PROVEN" if pok else "FAILED"))
    if not pok:
        bad += 1
        print(plog[-3000:])
    dok, dlog = prove(prop=PROP_DOUT)
    print("iobus cpu_dout (read_data) == the S_REPLY-registered copy on every cpu_resp_valid: %s"
          % ("PROVEN" if dok else "FAILED"))
    if not dok:
        bad += 1
        print(dlog[-3000:])
    if "--selftest" in sys.argv:
        for a, b in PLANTS:
            pok, plog = prove((a, b))
            pok = pok or "proof did fail" not in plog
            first = next(ln for ln, ref in zip(b.splitlines(), a.splitlines() + [""] * 9)
                         if ln != ref)
            print("  plant %s: %s" % ("NOT caught" if pok else "caught", first.strip()[:64]))
            bad += pok
        for a, b in PORT_PLANTS:
            pok, plog = prove((a, b), PROP_PORT)
            pok = pok or "proof did fail" not in plog
            print("  plant %s: %s" % ("NOT caught" if pok else "caught", b.strip()[:64]))
            bad += pok
        for a, b in DOUT_PLANTS:
            pok, plog = prove((a, b), PROP_DOUT)
            pok = pok or "proof did fail" not in plog
            print("  plant %s: %s" % ("NOT caught" if pok else "caught", b.strip().splitlines()[0][:64]))
            bad += pok
        print("check_iobus_lane_inv: selftest %s" % ("FAIL" if bad else "PASS"))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
