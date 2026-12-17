# DMAC: a register write to the active channel during a byte, and autoinitialize after a bank carry.

- Status: **CAPTURE-PENDING**
- Theme: interrupts

(a) A CPU write to the active channel's address or count lands at
once in every state but S_FIN (`pc9821_dmac.sv:228` `if (!(state == S_FIN && idx[2:1] == cur))`),
and S_FIN then steps the written value by the byte already sent to the old address
(`pc9821_dmac.sv:323-324` `ch_addr[cur]  <= addr_hit ? addr_cpu_val : addr_base;`), giving an
address one off and a count one short; the device's TC reads the live count
(`pc9821_dmac.sv:359` `assign dev_tc   = (state == S_DEV) && (ch_count[cur] == 16'd0);`), so
the FDC can see TC on a byte where the DMAC does not end, or the reverse. On an 8237 or uPD71071
the CPU is held for the whole byte (HOLD/HLDA), so its write lands before the byte or after it;
NP2kai runs a byte at once (mem/dmax86.c) and cannot show which. The fix (a per-byte flag that
keeps the written value) adds no latency; the machine's order decides which value it keeps.
(b) Autoinitialize reloads all 24 address bits, the bank byte included
(`pc9821_dmac.sv:155` `wire [30:0] addr_base = (fin_tc && autoinit) ? {7'd0, org_q[23:0]} : addr_step;`),
but under 0x29 modes 1 and 3 the bank lives in the bank port, which the carry increments
(`docs/probes/XAUTO2-XE10-DMAK.TXT:38` `X DMAK WRAP m=1 k=1 bank=03 a_ok=512 carry_ok=512 wrap_ok=2 adr=0200 p23=04`),
and MAME increments its bank offset apart from the i8237's 16-bit autoinit reload
(src/mame/nec/pc9801.cpp `dma_read_byte`). No row combines autoinit with a carry. Affected: (a)
a floppy driver that reprograms a channel while the FDC still requests; (b) an autoinit ring
buffer that crosses 64 KiB under 0x29 mode 1 or 3; none known. **Xe10 test:** XE10N `/DMAK`
(`tools/hwprobe/xe10t/sec_dmak.inc`): (a) a channel-3 verify transfer paced by the FDC, with an
address and a count write issued while the count register shows the transfer running, then the
address and count read back and where the next byte lands; (b) channel 3 autoinit verify,
0x29 mode 3, address 0xFF00, count 0x01FF, two passes, then 0x25 (channel 3's bank port) and the address read back.
Run the same binary on the core first. **Done when:** the rows are committed and the DMAC
follows them, with fail-first cases in `tb_pc9821_dmac_engine` whose expected values are the
capture's.
