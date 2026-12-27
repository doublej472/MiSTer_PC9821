# Every RAW_* row of GDCDRAW.CSV (figures whose D, D2, D1 and DM
# do not follow the datasheet's forms), and the two differing arcs again with D1 = -1 and D2 = 2D. The five rows that
# differ from the core (the todo's table) and the two new arcs dump all of plane R (0xB0000, 32 KiB), so every dot
# drawn is known; the others dump the 8 KiB around their start (plane R words 0x0800-0x17FF). The stimulus is the CSV's p1, dc, d, d2, d1, dm, dgd,
# start EAD and dAD (docs/probes/gdc-conformance/xe10-2.5MHz/GDCDRAW.CSV), drawn in SET with the line pattern FFFF,
# as tools/xe10/rows/gdcconf.py's g_draw does. A figure that runs on is dumped after the idle poll gives up (2000
# reads), so its dump is a snapshot; its CSRR then times out and the recovery (RESET, SYNC, START, a clear) ends it.
from gdcconf import (IDLE, SET, clock25, cmd, csrr, csrw, figs, gclear, gdc_reset, mode, recovery, restore_state,
                     rows, save_state, textw)
from egc_common import plain

FULL = ("RAW_RECT_01", "RAW_RECT_02", "RAW_RECT_03", "RAW_ARC_02", "RAW_ARC_03")
ROWS = [r for r in rows("GDCDRAW.CSV") if r["case"].startswith("RAW_")]
EXTRA = []
for r in ROWS:
    if r["case"] in ("RAW_ARC_02", "RAW_ARC_03"):
        e = dict(r)
        e["case"] = r["case"] + "_DS"
        e["d1"], e["d2"] = "-1", str(2 * int(r["d"]))
        EXTRA.append(e)

STEPS = ["title graphics GDC figures with raw parameters (GDCDRAW RAW_* rows): all of plane R dumped after each"]
STEPS += recovery() + save_state() + plain() + clock25()
STEPS += ["poll " + IDLE] + gdc_reset() + ["poll " + IDLE] + gclear("poll")
for r in ROWS + EXTRA:
    ead = int(r["start_ead"], 16)
    STEPS += [f"case {r['case']}"] + mode(SET) + textw([0xFF] * 8)
    STEPS += csrw(ead, int(r["start_dad"]))
    STEPS += figs(int(r["p1"], 16), int(r["dc"]), int(r["d"]), int(r["d2"]), int(r["d1"]), int(r["dm"]),
                  int(r["dgd"])) + cmd(0x6C)
    full = r["case"] in FULL or r["case"].endswith("_DS")
    STEPS += ["poll " + IDLE, "inb 0xA0", "dump 0xB0000 32768" if full else "dump 0xB1000 8192"] + [f"wait {IDLE}"] + csrr() + gclear("wait")
STEPS += ["endcase"] + restore_state()
