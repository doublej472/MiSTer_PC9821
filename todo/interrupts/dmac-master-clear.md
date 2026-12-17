# DMAC master clear, command register and status bits 7:4.

- Status: **UNVERIFIED (INFERRED)**
- Theme: interrupts

The
core follows NP2kai, not the 8237/uPD71071 datasheets: the master clear (0x1B) clears the
addresses and counts but not the byte flip-flop or the masks
(`pc9821_dmac.sv:250-257` `R_MASTER: begin`), the command register write is ignored, and the
status register's request bits 7:4 are never set
(`pc9821_dmac.sv:73` `stat[7:4] (request state) is never written`). An 8237 master
clear sets every mask and clears the flip-flop, the command and the status. Software: a driver
that master-clears and then relies on the channels being masked; none known. **Xe10 test:** a new
`/DMAC` section (XE10Z has none: `tools/hwprobe/xe10z/xe10z.s:5` `XE10Z [/ASAL] [/D29] [/SDIP] [/NMX] [/MPU] [/CAL]`): set masks and addresses, master clear, read 0x1F (the all-mask
register, the 8237's 0x0F; write-only on the 8237, and the core reads it FF), the status 0x11 and the address bytes; a software request (0x13) on
each masked channel (the masks' test) and the status read. **Done when:** the rows are committed and the DMAC follows
them with fail-first cases in `tb_pc9821_dma_regs` (expected values from the rows).
