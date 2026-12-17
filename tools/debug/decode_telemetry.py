#!/usr/bin/env python3
"""Decode a PC-9821 core watchdog telemetry capture.

The core emits one record per stall over /dev/ttyS1 at 115200. The stall record is
ONE line of 351 characters, ended by a single LF (a record ended CR LF would arrive as
two newlines: a serial tty's ICRNL maps CR to LF on the way into a capture, which shows
up as a blank line between records). Several field names are counter-intuitive, so this decoder exists to make
misreading harder: N is vid_lit_cnt (a video counter), not an unmapped-port
count, and the unmapped read/write counts are not in the message at all.

A PRF record follows the stall record: one line of 256 bytes, the interval itself and the
per-interval subsystem counters (the CPU's memory-wait cycles, the SDRAM controller's accepted
transactions on each port, the GVRAM's array walk, the EGC/GRCG operation counts, the visible-line
graphics cycles, the page-coincidence probe and the CPU's last page fault). Its module is
src/pc9821/core/pc9821_perf_msg.sv. A GFX
record follows the PRF record: one line of 100 bytes, the graphics and stall-split
counters (the GRCG's RMW and TDW walks, the EGC, the plain plane-window write, the CPU's
device wait, and the frame and interrupt counts). Its module is
src/pc9821/core/pc9821_gfx_msg.sv.

Usage:
    tools/debug/decode_telemetry.py FILE        # decode a captured log
    tools/debug/decode_telemetry.py -           # decode stdin
    ssh "${MISTER_HOST:-root@MiSTer}" 'timeout 3 cat /dev/ttyS1' | tools/debug/decode_telemetry.py -
    tools/debug/decode_telemetry.py --clk-mhz=100 FILE  # a capture from the 100 MHz mediumoc build

The PRF line's derived block turns its deltas into percentages and rates against the interval the
record itself carries (CY), so nothing is divided by an assumed period: memory wait MW/CY, the
mean GVRAM walk GC/GW, and the EGC and GRCG costs per operation (EG/ET, EG/EU, (GR+GT)/GS from the
GFX record). CY is
in CYCLES, so the seconds and the per-second rates need the clk_sys frequency the capture was taken
at and assume the base build profile's clk_sys (build_profile.py's _BASE_HZ) unless --clk-mhz says
otherwise; the assumption is printed with the block rather than applied silently.

Capture, for reference:
    ssh "${MISTER_HOST:-root@MiSTer}" 'timeout 5 cat /dev/ttyS1' > /tmp/telemetry.txt

Field map source: src/pc9821/core/pc9821_watchdog_msg.sv for indices 0..348, and
src/pc9821/core/pc9821_dbg_record.sv's WDG_TRIG_IDX for index 349 - the SECOND-TO-LAST byte of the
351-byte record, which the emitter OVERWRITES with the trigger letter. The formatter's own byte there is
'?', the placeholder a capture shows when nothing substituted it, and the last byte is the LF
that ends the line. The field map genuinely has two homes because the byte has two writers and
only one of them is seen; tools/check/check_telemetry_contract.py holds the two together by checking
that the emitter's index lands on the ROM's '?' and is followed by the LF. Every byte is emitted
one at a time over dbg_uart_byte.
"""

import pathlib
import re
import sys

W_FIELDS = [
    ("CS", 4, "guest CS at the stall"),
    ("EIP", 8, "guest EIP at the stall"),
    ("ST", 2, "io_debug_status: b0 rom_ready, b1 ioctl_download, b2 cpu_run, "
              "b3 ext_mem_busy, b4 load_error, b7:5 the RAM-size code "
              "(0..6 = 1..64 MiB, log2 of the size; 7 = 96 MiB)"),
    ("TF", 1, "triple_fault_reset"),
    ("D", 1, "hdd_mounted"),
    ("C", 8, "hdd_capacity in sectors (0x0010F010 = the 542 MiB image)"),
    ("V", 1, "gdc_disp (display enabled)"),
    ("F", 2, "vid_frame_cnt"),
    ("R", 2, "hdd_req_cnt: block requests served"),
    ("E", 2, "hdd_err_cnt: block errors"),
    ("B", 1, "hdd_busy"),
    ("P", 1, "vid_lit_seen"),
    ("N", 2, "vid_lit_cnt (VIDEO counter - not unmapped ports)"),
    ("A", 2, "ata_dbg_state {device present, mounted, channel 0, state, BSY, DRQ}"),
    ("ATA", 8, "the ATA diagnostic word, HIGH HALF FIRST: {abort count, last command, "
               "command count, {4'h0, abort reason}}. One field, because it is one register: "
               "the labels K, X, Z and Q it used to spend all read parts of this value "
               ""),
    ("G", 1, "io_dbg_gate {window enabled, 0x053D bit4, 0x063C[1:0]}"),
    ("M", 1, "mounted_at_run"),
    ("SAD", 4, "GDC start address"),
    ("PIT", 2, "GDC pitch"),
    ("C40", 1, "40-column flag"),
    ("DSP", 1, "display enable, the GDC's register"),
    ("PS2", 2, "keyboard events"),
    ("DLV", 2, "keyboard bytes delivered (the K line's 'del')"),
    ("RD41", 2, "reads of port 0x41"),
    ("WR43", 2, "writes of port 0x43"),
    ("RTS", 1, "keyboard RTS"),
    ("RXE", 1, "keyboard RX enable"),
    ("IRQ", 1, "keyboard IRQ level. Reported ONCE: the L line's 'I=' was the same bit"),
    ("LSC", 2, "the last delivered scan code (the L line's 'del')"),
    ("C0", 2, "keyboard control 0"),
    ("C1", 2, "keyboard control 1"),
    ("IMR", 2, "PIC mask"),
    ("IRR", 2, "PIC request"),
    ("ISR", 2, "PIC in-service"),
    ("VEC", 2, "last INTA vector"),
    ("CPU", 2, "CPU interrupt state: bit 7 EFLAGS.IF, bit 1 the CPU's INTR input; the other "
              "bits read 0 (the CPU exports no other interrupt state)"),
    ("INTA", 2, "interrupt acknowledge count"),
    ("U", 4, "the ARTIC timestamp counter's upper half, the value `in ax,0x5E` returns"),
    ("IO", 4, "the port of the most recent I/O access (the freeze loop's polled port)"),
    ("DR", 1, "that access's direction: 1 read, 2 write, 0 no access yet"),
    ("IV", 2, "that access's data byte"),
    ("HP", 8, "the LAST COMPLETED HPS block transfer's cycles: the sd_rd -> sd_ack -> "
              "256-word stream -> req_done round trip, in clk_sys (50 MHz: 4600 = 92 us). "
              "It is a live gauge held until the next transfer completes, so a capture taken "
              "during a load shows the per-512-byte-block latency the guest waits behind; "
              "with the disk idle it holds the last value and R (the request count) says "
              "whether any happened. Saturating at FFFFFFFF; a rejected request never "
              "touches it"),
    ("FST", 2, "the FDC's state byte {IRQ, DRQ, st[2:0], x_st[2:0]}: b7 the level IRQ (a "
              "result is waiting), b6 dma_drq (a sector byte is waiting on the DMA engine), "
              "b5:3 the command FSM (0 idle, 1 collecting parameters, 2 executing, 3 result "
              "phase), b2:0 the media data path (0 idle, 1 awaiting the media's answer, 2 "
              "moving sector bytes). A hung READ names its wait here: x_st=1 and stuck is the "
              "media (the HPS fetch behind it) never answering, x_st=2 with DRQ=1 is the FDC "
              "waiting on the DMA engine"),
    ("FCM", 2, "the FDC's last command byte: b7 MT (the head-flip walk), b6:5 the MF/flag "
              "bits the model drops, b4:0 the opcode (0x02/0x06/0x0C the READ DATA class, "
              "0x07 RECALIBRATE, 0x0F SEEK, 0x08 SENSE INTERRUPT STATUS, 0x04 SENSE DRIVE "
              "STATUS, 0x03 SPECIFY, 0x0A READ ID)"),
    ("FRS", 8, "the FDC's last answer, HIGH HALF FIRST: {res0, res1, res2, exec_st0}. "
              "res0..2 are the first three bytes of the last result phase - {ST0, ST1, ST2} "
              "for a data command (success is 0x00/0x00/0x00 with the unit/head in res0's low "
              "bits; a missing sector is ST0 IC0 = 0x40 with ST1 ND = 0x04; a write against "
              "the read-only medium is 0x40/0x02 NW) or the ST0/PCN pair a SENSE INTERRUPT "
              "STATUS answered - and exec_st0 is the ST0 latched at the command's accept for "
              "the deferred (probe-subset) completion"),
    ("FCH", 8, "the FDC data path's sector address in flight, HIGH HALF FIRST: "
              "{C, H, R, N} - cylinder, head, sector, size code (bytes = 128 << N). Read it "
              "WITH FST: it names the sector a transfer stopped on"),
    ("ALB", 8, "the ATA's transfer LBA: the sector the in-flight or last READ/WRITE started "
              "at. It advances per sector as a transfer drains, so at a freeze it names the "
              "sector being fetched - the address a failed transfer stopped on"),
    ("ASE", 4, "the ATA task file's {sector_count, error_reg}, HIGH HALF FIRST: how many "
              "sectors the transfer still owes the guest (it decrements per completed "
              "sector) and the error register (0x04 ABRT is an aborted command; the abort "
              "reason is in the ATA word above)"),
    ("T", 2, "the ITF's last stage: the loader stage it is sitting in"),
]

PRF_FIELDS = [
    ("CY", 8, "clk_sys cycles between this record and the previous one: the INTERVAL, and the "
              "denominator every other field here is a fraction of. The trigger's window counters "
              "freeze while a record is being emitted, but this one does not, so the interval is "
              "window + emission and NOT the nominal WDG_PERIOD; dividing by the nominal period "
              "is ~2 % low on a 2 s heartbeat and ~20 % low on a 200 ms stall"),
    ("MW", 8, "clk_sys cycles a CPU memory request was OUTSTANDING and not accepted: the CPU's "
              "wait on the memory system, and the number added to answer WHERE the time "
              "goes when the guest is not wedged"),
    ("RD", 8, "read transactions the SDRAM controller ACCEPTED on the main backend port. It "
              "carries the mapper's CPU RAM and the firmware loader and NOT the GVRAM, which is "
              "on-chip M10K and emits no SDRAM traffic at all; the font fetch has its "
              "own port and is not counted here either. One per valid/ready handshake, so a "
              "4-dword fill burst counts once"),
    ("WR", 8, "write transactions accepted on that port, on exactly the same rule: the mapper's "
              "CPU RAM and the loader, never a GVRAM store"),
    ("GW", 8, "GVRAM ARRAY WALKS started: the one-visit per-lane walk the plain plane-window "
              "access, the GRCG store and the EGC burst's fallback all enter. Read as a "
              "DELTA it is the number of client accesses that walked, and GC/GW is the mean walk in "
              "clk_sys - the number fix 1a moves"),
    ("GC", 8, "clk_sys the GVRAM's array walk was in flight, from the accept cycle (where its "
              "FIRST lane is resolved) through its last. It is charged to the CPU: the walk holds "
              "the client's request, so these cycles are inside MW exactly as GR/EG/GT/PW are"),
    ("ET", 8, "EGC TRANSACTIONS begun: one per EGC command the sequencer accepts (one CPU access - "
              "an I/O-visible 0x3100-style blit). With the graphics record's EG, EG/ET is the mean "
              "cycles a whole EGC transaction holds the CPU"),
    ("EU", 8, "EGC UNITS processed: one per byte/word unit the EGC commits within a transaction. A "
              "unit is one lane group of the CPU access (NP2kai's wr16/rd16 split), so EU/ET is the "
              "mean units per transaction and EG/EU the mean cycles per unit - the pair that "
              "separates 'many EGC operations' from 'long EGC operations'"),
    ("GS", 8, "GRCG STORES begun: one per RMW/TDW store the GRCG accepts. With the graphics "
              "record's GR+GT it gives (GR+GT)/GS, the mean cycles a GRCG store holds the CPU "
              ""),
    ("GV", 8, "Graphics-owned cycles on VISIBLE scanlines: every clk_sys the GRCG OWNED the GVRAM "
              "while v_active was high, the same ownership the graphics record's GR+GT total "
              "accumulates, gated by the raster. This is the sprite pass's VISIBLE "
              "SPILL: section 5.1.2's decisive counter, since a sprite store that lands on a "
              "visible line is a sprite the beam can catch erased"),
    ("EV", 8, "EGC-owned cycles on VISIBLE scanlines: the same gate for the graphics record's EG. "
              "The EGC is the tile layer and redraws in place, so a nonzero EV is expected and "
              "harmless; GV is the one the blacking rides on"),
    ("PD", 8, "A GAUGE, not a counter: clk_sys from the vblank edge (the VSYNC pulse's rise, the "
              "edge INT 0Ah rises on) to the LAST GRCG store of the most recent frame - the sprite "
              "pass's wall-clock against the 66,462 clk_sys the guest has from vline 407 to the "
              "next active line. Read it as a VALUE; its delta between records is the "
              "difference between two frames' passes, not an interval cost"),
    ("PC", 8, "PAGE-COINCIDENCE cycles: every clk_sys a GVRAM STORE was IN FLIGHT (the array was "
              "owned by the GRCG, by the EGC, or by the plain plane-window client - all three "
              "write owners) while the CPU's access page EQUALLED the page "
              "the scanout's line fetch was latched on. CORRECT DOUBLE-BUFFERING keeps "
              "the two pages OPPOSITE every clk_sys, so this is ZERO; a NONZERO PC is the "
              "decisive measurement - the sprite stores are landing on the DISPLAYED page, which "
              "is the page-scanout leak the blackout rides on. Read it as a DELTA across records. "
              "COVERAGE CHANGED 2026-10-03: the arm used to be the GRCG's ownership alone, which "
              "could not see a leak through a PLAIN plane-window store - and Farland Story, the "
              "game this probe was read for, draws with exactly those (its intervals move "
              "GW/GC/PW while GS/GR/GT stay flat). A capture taken before that date under-reports "
              "PC, so a zero PC in an older capture does NOT clear a plain-store leak."),
    ("SP", 8, "STATUS, not a counter: the page the scanout's line fetch is LATCHED on - the "
              "display page (port 0xA4), which pc9821_gdc_text carries out on gfx_line_addr[15] "
              "(its v_page). 0 or 1 as read into the record, so a capture shows the page the beam "
              "is reading; read it WITH AP and PC"),
    ("AP", 8, "STATUS, not a counter: the CPU's access page (port 0xA6), the page a GRCG/EGC "
              "write lands on. 0 or 1 as read into the record; correct double-buffering keeps "
              "AP = !SP while the engines run, so SP == AP alongside a nonzero PC is the leak, "
              "and SP == AP with PC zero is the instant of a software page flip"),
    ("S1", 8, "the font/glyph port's (SDRAM requester 1) ACCEPTED read transactions this "
              "interval, one per valid/ready handshake like RD/WR. RD/WR count port 0 only, so "
              "the font, PCM and scanout loads were invisible; S1/S2/S3 make every requester's "
              "transaction rate visible, and RD+WR+S1+S2+S3 is the whole SDRAM demand"),
    ("S2", 8, "the 86-PCM sample buffer's (SDRAM requester 2) accepted transactions: one 32-bit "
              "word read or written per 44.1 kHz frame, so a steady capture reads ~44/s "
              "regardless of clk_sys"),
    ("S3", 8, "the PEGC packed scanout's (SDRAM requester 3) accepted read bursts. The line "
              "fetch is 16 bursts of 10 dwords per line, so this is the hard-deadline client's "
              "share of the bus; read it WITH W3"),
    ("W3", 8, "clk_sys cycles the scanout port PRESENTED a request and was NOT accepted - the "
              "line fetch waiting for the SDRAM bus. The scanout is the only client with a hard "
              "real-time deadline (a line is 2014 clk_sys at 50 MHz, 40.28 us), so this is the "
              "number that rises first under contention (the SDRAM runs on clk_sys, so its "
              "bandwidth scales with clk_sys while the line's wall time does not)"),
    ("PF", 8, "STATUS, not a counter: the CPU's LAST page-fault ERROR CODE, read live from the "
              "core's latch. A page fault is normal on this machine (DOS/4GW demand-pages), so "
              "this is the most recent one, not the first or the worst - take the capture right "
              "after a guest fault and it is the fatal one. Bit 0 present(1)/not-present(0), "
              "bit 1 write, bit 2 user"),
    ("PA", 8, "STATUS, not a counter: the CPU's LAST page-fault LINEAR ADDRESS (CR2), read live "
              "from the core's latch. This is the datum a guest's own exception printout does "
              "NOT carry, and it is what separates 'the machine produced a wrong pointer' from "
              "'a legitimate access the software refused': read it WITH PF"),
]


def base_clk_mhz():
    """clk_sys of the base build profile, read from build_profile.py's _BASE_HZ."""
    text = (pathlib.Path(__file__).resolve().parents[2] / "build_profile.py").read_text()
    m = re.search(r"^_BASE_HZ\s*=\s*([\d_]+)\s*$", text, re.M)
    if not m:
        sys.exit("decode_telemetry: build_profile.py has no _BASE_HZ; pass --clk-mhz")
    return int(m.group(1).replace("_", "")) / 1e6


CLK_MHZ_DEFAULT = base_clk_mhz()


def ram_mib(code):
    """The guest RAM size of io_debug_status's 3-bit size code (pc9821_system.sv size_code_bytes)."""
    return 96 if code == 7 else 1 << code

PRF_START = "PRF "

GFX_FIELDS = [
    ("GR", 8, "clk_sys cycles the GRCG owned an RMW store: the per-lane walk's whole cost, for "
              "which the CPU is held"),
    ("GT", 8, "clk_sys cycles the GRCG owned a TDW store (master.lib's graph_clear fills)"),
    ("EG", 8, "clk_sys cycles the EGC owned the access: a 0x3100 blit or the background restore"),
    ("PW", 8, "clk_sys cycles the plain client owned a plane-window WRITE (a plane READ is not "
              "counted here)"),
    ("DW", 8, "clk_sys cycles an I/O request was outstanding and unaccepted: the CPU's DEVICE "
              "wait. It is the I/O subset of the PRF record's MW, so MW - DW is the memory-only "
              "wait"),
    ("FR", 8, "video frames (vsync edges) in the interval: divides the four cycle counts into a "
              "per-frame cost"),
    ("IR", 8, "interrupt acknowledges (INTA pulses) in the interval"),
    ("WK", 8, "JIS row-cache walk slots whose walk was skipped because the previous walk was "
              "still in flight (issue I4). A SATURATING counter, not free-running: it "
              "stops at 0xFFFF rather than wrapping, so a capture reading a non-zero but "
              "unchanging WK shows the walker overran once and the row it owned was never "
              "filled"),
]
GFX_START = "GFX "

ABORT_REASONS = {0x1: "block engine error", 0x2: "read-path validation",
                 0x3: "IDP (geometry mismatch)", 0x4: "READ MULTIPLE unsupported",
                 0x5: "SET MULTIPLE unsupported",
                 0x6: "SET FEATURES AA (read look-ahead, not claimed by IDENTIFY word 82): "
                      "error 0x04, status 0x51, as the Xe10's drive answers",
                 0x7: "write-path validation",
                 0x8: "unsupported command, or IDENTIFY PACKET DEVICE (0xA1) to the hard disk "
                      "(a measured abort: error 0x04, status 0x51)",
                 0x9: "READ NATIVE MAX ADDRESS (0xF8): the Host Protected Area feature set is "
                      "not claimed, so the command is aborted as the Xe10's drive aborts it "
                      "(error 0x04, status 0x51)",
                 0xA: "READ SECTORS whose first sector is past the capacity: error 0x10 (IDNF), "
                      "status 0x51, as the Xe10's drive answers"}

ST_BITS = [("rom_ready", 0), ("ioctl_download", 1), ("cpu_run", 2),
           ("ext_mem_busy", 3), ("load_error", 4)]

PATH_MEANING = {
    "W": "WEDGED - a request is outstanding and NOTHING completed for 200 ms; the machine is "
         "stuck, and the first uncompleted transaction is where to look",
    "S": "IDLE - no request at all for 200 ms; the CPU is halted or in a long I/O wait, "
         "which is usually healthy",
    "P": "HEARTBEAT - 2 s elapsed with nobody asking the machine to progress; says NOTHING "
         "about whether it is running, and must not be read as success",
}
PATH_RE = re.compile(r"(?:^|\s)T=[0-9A-Fa-f]{2}\s*([WSP?])")
STAGE_RE = re.compile(r"(?:^|\s)T=[0-9A-Fa-f]{2}")

PATH_CADENCE = {"P": "~113 frames of vid_frame_cnt between samples",
                "S": "~11 frames of vid_frame_cnt between samples",
                "W": "~11 frames while a request is stuck, repeating: the stall interval, and "
                     "the message recurs until the request completes"}


def parse_line(line, fields):
    """Pull 'NAME=hex' tokens in order, tolerating a NUL where an index is unassigned."""
    out = {}
    for name, width, _ in fields:
        m = re.search(r"(?:^|\s)" + re.escape(name) + r"=([0-9A-Fa-f]{%d})" % width, line)
        if m:
            out[name] = int(m.group(1), 16)
    return out


def delta(cur, prev, name):
    """One field's value over the interval. The counters are free-running 32-bit, so the delta is
    taken modulo 2^32: that is the same arithmetic the hardware does and prints nothing special."""
    if name not in cur or name not in prev:
        return None
    return (cur[name] - prev[name]) & 0xFFFF_FFFF


def pct(num, den):
    """A measured percentage, or 'n/a' where the interval gave the denominator no events."""
    if not num or not den:
        return "n/a"
    return "%.1f%%" % (100.0 * num / den)


def rate(num, seconds):
    """Events per second, in thousands, from a cycle count and the interval that carried it."""
    if seconds <= 0:
        return "n/a"
    return "%.1fk/s" % (num / seconds / 1000.0)


def print_prf_derived(cur, prev, gfx, prev_gfx, clk_mhz):
    """THE POINT OF THE TWO ADDITIONS: the arithmetic, per interval, with the record's
    OWN measured denominator.

    Every field here is a delta over CY, so a percentage is a measurement rather than a number
    divided by an assumed interval: MW/CY is how much of the time is spent waiting, and the
    per-operation costs say what each GVRAM walk, EGC operation and GRCG store holds the CPU for.
    """
    cy = delta(cur, prev, "CY")
    if cy is None:
        print("    no CY field in this record or the previous one: no interval to divide by")
        return
    print(f"  CY delta {cy:,} cycles ({cy / (clk_mhz * 1e6):.3f} s at {clk_mhz:.3f} MHz)")
    if not cy:
        print("    no interval: the ratios below are undefined over zero cycles")
        return
    seconds = cy / (clk_mhz * 1e6)
    mw = delta(cur, prev, "MW") or 0
    dev = ""
    if gfx and prev_gfx:
        dw = delta(gfx, prev_gfx, "DW")
        if dw is not None:
            dev = f"  (device DW/CY = {pct(dw, cy)}, memory-only {pct(mw - dw, cy)})"
    print(f"    memory wait    MW/CY = {pct(mw, cy)}{dev}")
    rd = delta(cur, prev, "RD") or 0
    wr = delta(cur, prev, "WR") or 0
    s1 = delta(cur, prev, "S1") or 0
    s2 = delta(cur, prev, "S2") or 0
    s3 = delta(cur, prev, "S3") or 0
    w3 = delta(cur, prev, "W3") or 0
    ratio = ("%.2f" % (wr / rd)) if rd else "n/a"
    print(f"    transactions   RD = {rate(rd, seconds)}  WR = {rate(wr, seconds)}"
          f"     (write:read {ratio})")
    print(f"    other ports    font {rate(s1, seconds)}  pcm {rate(s2, seconds)}"
          f"  scan {rate(s3, seconds)}     scanout bus wait W3/CY = {pct(w3, cy)}")
    gw, gc = delta(cur, prev, "GW") or 0, delta(cur, prev, "GC") or 0
    if gw:
        print(f"    GVRAM walk     GW {gw:,} walks, GC {gc:,} cycles = {gc / gw:.1f} clk_sys per "
              f"walk; GC/CY = {pct(gc, cy)} of the interval, and it is charged to the CPU")
    else:
        print("    GVRAM walk     no walks in the interval")
    et, eu, gs = (delta(cur, prev, n) or 0 for n in ("ET", "EU", "GS"))
    if et or eu or gs:
        eu_per = ("%.2f" % (eu / et)) if et else "n/a"
        print(f"    EGC ops        ET {et:,} transactions, EU {eu:,} units "
              f"({eu_per} units/transaction)")
    if gfx and prev_gfx:
        eg = delta(gfx, prev_gfx, "EG")
        gr = delta(gfx, prev_gfx, "GR") or 0
        gt = delta(gfx, prev_gfx, "GT") or 0
        if eg is not None and et and eu:
            print(f"    EGC cost       EG/ET = {eg / et:.1f} clk_sys per transaction, "
                  f"EG/EU = {eg / eu:.1f} clk_sys per unit")
        if gs:
            print(f"    GRCG cost      (GR+GT)/GS = {(gr + gt) / gs:.1f} clk_sys per store")
    gv, ev = delta(cur, prev, "GV") or 0, delta(cur, prev, "EV") or 0
    if gv or ev:
        print(f"    visible spill  GV {gv:,} + EV {ev:,} LANDED ON VISIBLE LINES = "
              f"{pct(gv + ev, cy)} of the interval; a nonzero GV is sprite stores the beam can catch")
    else:
        print("    visible spill  none: no graphics-owned cycle landed on a visible line")
    if cur.get("PD") is not None:
        print(f"    sprite pass    PD = {cur['PD']:,} clk_sys from the vblank edge to the last GRCG "
              f"store (window from vline 407 = 66,462 clk_sys)")
    pc = delta(cur, prev, "PC") or 0
    if pc:
        print(f"    page coincid.   PC {pc:,} = {pct(pc, cy)} of the interval: GVRAM STORES LANDED ON "
              f"THE DISPLAYED PAGE - the access page and the scanout page were EQUAL while an "
              f"array owner (GRCG, EGC or plain window client) held the store "
              f"(SP={cur.get('SP')}, AP={cur.get('AP')})")
    else:
        print("    page coincid.   PC 0: no GVRAM store landed on the displayed page (the two pages "
              "stayed opposite while a store was in flight). NOTE: an older capture's PC cannot "
              "speak for the plain plane-window store - see the PC field's coverage note")
    if cur.get("SP") is not None and cur.get("AP") is not None:
        print(f"    page bits       scan_page_q SP = {cur['SP']}, access_page AP = {cur['AP']}"
              f"  ({'COINCIDENT' if cur['SP'] == cur['AP'] else 'opposite'} at capture)")


def decode(text, clk_mhz=CLK_MHZ_DEFAULT):
    text = text.replace("\x00", "?")
    flat = re.sub(r"\s+", " ", text)
    msgs = [c for c in re.split(r"(?=W CS=)", flat) if c.strip()]
    if not msgs:
        print("no telemetry message found", file=sys.stderr)
        return 1

    prev_prf = {}
    prev_gfx = {}
    for msg in msgs:
        joined = msg
        stage = STAGE_RE.search(joined)
        if "?" in joined and joined.index("?") != (stage.end() if stage else -1):
            idx = joined.index("?")
            print(f"WARNING: unassigned character (NUL) at offset {idx} of the joined "
                  f"text - a case arm is missing in the watchdog formatter. (This is "
                  f"an offset into the re-joined lines, not a message character index.)")
        print("=" * 72)
        w = parse_line(joined, W_FIELDS)
        at = [(name, joined.find(" " + name + "=")) for name, _, _ in W_FIELDS]
        found = [(n, p) for n, p in at if p >= 0]
        in_record = sorted(found, key=lambda np_: np_[1])
        if found != in_record:
            print(f"WARNING: the record's fields are NOT in the emission order this decoder "
                  f"reads - the first to disagree is "
                  f"{[n for (n, _), (m, _) in zip(found, in_record) if n != m][:4]} - so a "
                  f"capture read by index would be mis-mapped")
        for name, _, meaning in W_FIELDS:
            if name in w:
                print(f"  {name:<5} = {w[name]:>10}  {meaning}")
        if "ST" in w:
            st = w["ST"]
            flags = ", ".join(n for n, b in ST_BITS if st & (1 << b))
            print(f"        ST bits  : {flags or 'none'}  (RAM-size code = {st >> 5}"
                  f" = {ram_mib(st >> 5)} MiB)")
        if "ATA" in w:
            cmd = w["ATA"]
            reason = cmd & 0xFF
            print(f"  >>> ATA word 0x{cmd:08X}: {cmd >> 24} aborted command(s), last command "
                  f"0x{(cmd >> 16) & 0xFF:02X}, {cmd >> 8 & 0xFF} command(s), abort reason "
                  f"{reason}")
            if reason:
                print(f"      reason {reason} = "
                      f"{ABORT_REASONS.get(reason, 'UNKNOWN - no code has this value')}")
        if "FST" in w:
            fst = w["FST"]
            fcm = w.get("FCM", 0)
            fch = w.get("FCH", 0)
            frs = w.get("FRS", 0)
            print(f"  >>> FDC state 0x{fst:02X}: IRQ={fst >> 7 & 1} DRQ={fst >> 6 & 1} "
                  f"st={fst >> 3 & 7} x_st={fst & 7}, command 0x{fcm:02X}, "
                  f"sector C={fch >> 24 & 0xFF:02X} H={fch >> 16 & 0xFF:02X} "
                  f"R={fch >> 8 & 0xFF:02X} N={fch & 0xFF:02X}")
            print(f"      last result: ST0={frs >> 24 & 0xFF:02X} "
                  f"ST1={frs >> 16 & 0xFF:02X} ST2={frs >> 8 & 0xFF:02X} "
                  f"exec_st0={frs & 0xFF:02X} - 40/04 is a missing sector "
                  f"(ST0 IC0 with ST1 ND), 40/02 a write on the read-only medium")
        if "ASE" in w:
            ase = w["ASE"]
            alb = w.get("ALB", 0)
            print(f"  >>> ATA transfer: LBA 0x{alb:07X}, {ase >> 8} sector(s) still owed, "
                  f"error_reg 0x{ase & 0xFF:02X}")
            print("      ALB names the sector the transfer stopped on; error_reg 0x04 is an "
                  "abort, and the abort reason in the ATA word above says whose: only reason 1 is OUR "
                  "block engine failing; reasons 2 and 7 are the guest addressing past the image "
                  "(7 also a write to a read-only one), and 3, 5, 8 and 9 are commands the "
                  "device aborts by design (9 = READ NATIVE MAX, which an OS probe sends)")
        if "U" in w:
            u = w["U"]
            print(f"  >>> ARTIC counter upper half, which 'in ax,0x5E' returns: 0x{u:04X}")
            print("      it should advance every 65536/307200 = 213 ms. If it is IDENTICAL across")
            print("      messages the counter is NOT running - and the firmware's delay() helper at")
            print("      BANK3:0B2A spins on this value until it reaches a deadline, so a counter")
            print("      that never advances is a loop that never exits.")
        if "IO" in w:
            direction = {1: "READ", 2: "WRITE", 0: "none yet"}.get(w.get("DR"), "?")
            print(f"  >>> last I/O port: 0x{w['IO']:04X}  {direction}"
                  f"  data=0x{w.get('IV', 0):02X}")
            print("      The most recent I/O access, latched in pc9821_iobus as the CPU ran it: a "
                  "freeze loop that polls one port shows that port here.")
        m = PATH_RE.search(joined)
        if not m and not STAGE_RE.search(joined):
            print("  >>> trigger: INCOMPLETE MESSAGE - no T=<2hex> field, so this capture was "
                  "cut mid-message. Take a longer capture rather than reading this as a missing "
                  "trigger byte.")
        elif not m:
            print("  >>> trigger: NOT FOUND - the T=<2hex> field is present but no S/P/? byte "
                  "follows it, which is a defect in the formatter's last arm")
        elif m.group(1) == "?":
            print(f"  >>> trigger: UNKNOWN - the formatter's own byte at this position is '?', "
                  f"so nothing substituted the path byte and this capture cannot say which "
                  f"path fired. Read the cadence instead: F advancing "
                  f"{PATH_CADENCE['P']} is the heartbeat path, {PATH_CADENCE['S']} the idle "
                  f"stall, and {PATH_CADENCE['W']}")
        else:
            print(f"  >>> trigger: {m.group(1)} = {PATH_MEANING[m.group(1)]}")
            if m.group(1) == "P":
                print("      NOTE: P is the heartbeat and is NOT evidence of progress. A wedged "
                      "machine reads P if the capture predates the W path, so check the stage "
                      "and EIP stillness before reading this as health.")
        g = (parse_line(" " + joined.split(GFX_START, 1)[1], GFX_FIELDS)
             if GFX_START in joined else {})
        if PRF_START in joined:
            p = parse_line(" " + joined.split(PRF_START, 1)[1], PRF_FIELDS)
            if p:
                print("  -- PRF line: subsystem performance, free-running counters --")
            for name, _, meaning in PRF_FIELDS:
                if name in p:
                    dtxt = (f"  delta {((p[name] - prev_prf[name]) & 0xFFFF_FFFF)}"
                            if name in prev_prf and name not in ("PD", "SP", "AP") else "")
                    print(f"  {name:<5} = 0x{p[name]:08X} ({p[name]}){dtxt}  {meaning}")
            if p and prev_prf:
                print_prf_derived(p, prev_prf, g, prev_gfx, clk_mhz)
            prev_prf = p
        if GFX_START in joined:
            if g:
                print("  -- GFX line: graphics path + CPU stall split, free-running counters --")
            for name, _, meaning in GFX_FIELDS:
                if name in g:
                    dtxt = (f"  delta {((g[name] - prev_gfx[name]) & 0xFFFF_FFFF)}"
                            if name in prev_gfx else "")
                    print(f"  {name:<5} = 0x{g[name]:08X} ({g[name]}){dtxt}  {meaning}")
            prev_gfx = g
    return 0


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--clk-mhz=")]
    clk_mhz = CLK_MHZ_DEFAULT
    for a in sys.argv[1:]:
        if a.startswith("--clk-mhz="):
            clk_mhz = float(a.split("=", 1)[1])
    if not args:
        print(__doc__)
        sys.exit(2)
    data = sys.stdin.read() if args[0] == "-" else open(args[0], errors="replace").read()
    sys.exit(decode(data, clk_mhz))
