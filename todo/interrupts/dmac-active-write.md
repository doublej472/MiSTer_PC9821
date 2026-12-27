# DMAC: a write to the active channel during a byte, and autoinitialize after a bank carry.

- Status: **CAPTURE-PENDING**
- Theme: interrupts

**(a) Write during a byte.** A CPU write to the active channel's address or count lands at once. The end of
the byte then steps the new value, so the address ends one too high and the count one too low
(`pc9821_dmac.sv`, state S_FIN). TC is read from the live count, so the device can see TC on a byte where the
DMAC does not end, or the reverse. On an 8237 or uPD71071 the CPU is held for the whole byte, so its write
lands before or after it. Which one the machine does decides the value to keep; the fix adds no latency.
NP2kai runs a byte at once and cannot show it. Affected: a floppy driver that reprograms a channel while the
FDC still requests.

**(b) Autoinit after a carry.** Autoinitialize reloads all 24 bits, bank included. Under 0x29 modes 1 and 3
the carry changes the bank port itself (`WRAP m=1 ... adr=0200 p23=04`,
`docs/probes/XAUTO2-XE10-DMAK.TXT:38`), and MAME keeps the bank apart from the 16-bit reload. No row combines
the two. Affected: a ring buffer that crosses 64 KiB; none known.

**Xe10 test** (XE10N `/DMAK`, core first): (a) a channel-3 verify transfer paced by the FDC; write address and
count while the count register shows it running, then read both back and see where the next byte lands. (b)
Channel 3 autoinit verify, 0x29 mode 3, address FF00, count 01FF, two passes, then read 0x25 and the address.

**Done when:** the rows are committed and the DMAC follows them with fail-first cases in
`tb_pc9821_dmac_engine`.
