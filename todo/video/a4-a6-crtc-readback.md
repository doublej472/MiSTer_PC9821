# 0xA4/0xA6 and the CRTC registers 0x70-0x7A: no write-then-read on the machine.

- Status: **UNVERIFIED (INFERRED)**
- Theme: video

The display and access page latches and the CRTC's registers are
captured as found (`docs/probes/RDBACK.TXT:100` `00A4=00 00A5=0F`, `:101` `00A6=00 00A7=FF`),
but never read after a write, and 0x70-0x7A never with a value above 0x1F, so what the read-back
benches expect after a write (and whether the CRTC registers keep 5 bits or more) is NP2kai's.
Affected: a program that reads a page latch back to toggle it; none known. **Xe10 test:**
a new section (for example `/RBW` in XE10L; XE10U's `/AUDIT2`,
`tools/hwprobe/xe10t/sec_audit2.inc:1` `XE10T /AUDIT left open`, holds `todo/capture-pending/irq15-line-masked.md` and `todo/reverification/word-io-byte-ports.md` and no page-latch or CRTC rows): 0xA4 and 0xA6 written 00, 01, FE, FF and read back; each of 0x70-0x7A
written 00, 1F, 20, 3F, E0, FF and read back, the as-found value restored. **Done when:** the
rows are committed and the read side follows them, with the read-back benches' expected values
changed first to the captured bytes.
