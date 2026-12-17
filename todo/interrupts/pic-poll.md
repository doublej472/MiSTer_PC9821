# 8259A poll command (OCW3 P = 1).

- Status: **WORK**
- Theme: interrupts

`src/pc9821/interrupts/pc9821_pic.sv` decodes
OCW3's RR/RIS and ESMM/SMM (`end else if (din[3]) begin ... if (din[1]) read_irr <= ~din[0];`)
and ignores bit 2, so the read after a poll OCW3 returns the IRR or ISR
(`assign dout = a0 ? imr : (read_irr ? ir_latch : isr);`) and acknowledges nothing. MAME returns
`0x80 | level` for the highest-priority request that is pending and unmasked (0x00 with none:
`m_current_level` is -1, `pic8259.cpp:48-57`), clears its IRR bit (edge mode, and not a cascade
input of a master), sets its ISR bit unless AEOI, and clears P after that one read
(`pic8259.cpp:190-212`; the P bit is latched from OCW3 at :256-264, `(data & 0x98) == 0x08`).
NP2kai does not model it: `io/pic.c:313-324` stores OCW3 and `pic_i00` (:373-384) returns IRR or
ISR by RIS only. No capture covers it; the Xe10's integrated PIC may or may not implement it
(the master is port 0x00/0x02, the slave 0x08/0x0A). Software: none known; a polled handler on
the core gets a meaningless level, sends EOI for a level not in service, and its request stays
latched. Register facts known: OCW3 = 0b0xxx1xxx (bit 4 = 0, bit 3 = 1), P is bit 2, RR bit 1,
RIS bit 0; the poll byte is `I<<7 | level[2:0]`. Unknown: the Xe10 poll result with nothing
pending (MAME 0x00), whether P self-clears after one read, and whether IMR-masked requests are
excluded (MAME excludes them); the 8259A datasheet text was not fetched here. **Xe10 test (needs
capture):** extend `tools/hwprobe/picrot/picrot.s` (it already gets IR0 from a PIT one-shot and
IR2 from VSYNC both requested under IMR FF, with CLI and IRR/ISR reads by OCW3 0Ah/0Bh) with
rows PL: (a) IMR FF, IR0+IR2 latched (IRR 05): OCW3 0Ch, read port 0x00 (MAME 0x00), then read
again; (b) IMR FA (unmasked), IF=0 so no INTA happens: OCW3 0Ch, read port 0x00 (MAME 0x80),
OCW3 0Ah read IRR, OCW3 0Bh read ISR (MAME IRR 04, ISR 01), then a plain read at port 0x00
(shows P self-cleared: ISR/IRR by RIS), then poll again (MAME 0x00: IR0 is now in service and
blocks the lower-priority IR2), then a non-specific EOI 20h and a third poll (MAME 0x82), then
EOI 20h and restore IMR; (c) an OCW3 0Ch followed directly by a second OCW3 0Ah before any read.
Record each byte. Results: poll bytes 0x80/0x82 with IRR/ISR moved as MAME means the core
follows MAME; poll reads that equal the plain IRR/ISR (e.g. 0x05) mean the Xe10 ignores P and
the core stays as is (the item closes and the NP2kai behaviour is documented); a mixed result is
implemented as captured. The capture goes to `docs/probes/` next to `XAUTO-XE10-PICROT.TXT` and
`picrot_decode.py` names the references per row. **Done when:** after the capture,
`pc9821_pic.sv` holds a one-shot poll flag set by OCW3 bit 2 (not the ICW1 path) whose next
`!a0` read returns `{highest_valid, 4'b0, highest}` and, when valid, clears `ir_latch[highest]`
and sets `isr[highest]` (unless `aeoi`) with the same priority and mask logic as `inta`; a
fail-first case in `tests/pc9821/tb_pc9821_pic_cmd.sv` (manifest claim in
`tools/gen/gen_bench_sources.py`, regenerate) checks the poll byte, the IRR/ISR change and the P
self-clear against the capture (or MAME where the Xe10 agrees), failing on the present RTL;
`tools/bench.py pic_cmd pic_ref pic_equiv` stay green (`pic_ref` waives the NP2kai difference).
