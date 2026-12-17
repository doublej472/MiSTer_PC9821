# Floppy controller: references and Xe10 captures

How the two floppy port windows share one controller, and where each case of
`tb_pc9821_fdc_2dd_bank` takes its expected value. The RTL is `src/pc9821/storage/pc9821_fdc.sv`.
Image formats are in [`floppy-formats.md`](floppy-formats.md).

## 2DD bank references

**One uPD765 sits behind two port windows.** Port 0x00BE bit 0 (the strap) selects three things
together:

| 0x00BE bit 0 | window | IRQ | DMA channel |
|---|---|---|---|
| 1 | 2HD, 0x90/0x92/0x94 | 11 | 2 |
| 0 | 2DD, 0xC8/0xCA/0xCC | 10 | 3 |

The firmware branches on that bit before every FDC access. NP2kai gates the two windows the same way
(`io/fdc.c`). qemu-pc98 and MAME keep one controller but answer at both windows.

**The unselected window is dead.** It reads 0xFF (`FDMODE-XE10-FDMF0.TXT`, `-FDMF1.TXT`,
`-FDMF3.TXT` in `docs/probes/`), and the captures outrank qemu-pc98 and MAME. Dropping a write to it
is NP2kai's behaviour; no capture writes there.

**The control ports follow the captures.** Away from a command, 0xCC reads 0x64 in the 640K mode and
0x94 reads 0x44 in the 1M mode. NP2kai and MAME differ in bit 4.

| case | expectation from |
|---|---|
| 1 strap_readback | bits 1:0 as written, NP2kai `fdc_ibe`; bits 7:2 read 1, `FDMODE-XE10.TXT` |
| 2 msr_2dd_window | NP2kai `fdc_i90`: the same status through either door |
| 3 command_2dd_window | NP2kai `fdc_o92`, reached at the 2DD window |
| 4 irq_dest_2dd | NP2kai `fdc_intwait`: IRQ10 with the strap at 0 |
| 5 irq_dest_2hd | the same: IRQ11 with the strap at 1 |
| 6 dma_ch3_2dd | NP2kai `fdc_dmaready`: channel 3 |
| 7 dma_ch2_2hd | the same: channel 2 at 0x03 |
| 8 dma_chann_qualifier | the other channel's strobe cannot move these bytes |
| 9 hd_window_dead_under_2dd_strap | FDMF0, FDMF1 and FDMF3 for the reads; NP2kai for the dropped write |
| 10 control_port_byte_2dd | `FDMODE-XE10` captures: 0xCC = 64 (640K), 0x94 = 44 (1M) |
| 10 reg144_640k | FDMF0, FDMF1, FDM0: 0x04BE = EE with the strap at 0, FE at 1 |
| 10b selected_rdy | undoc98 `io_fdd.txt`; `BANK7@0x7E67-0x7E7E`. See below |
| 11 boot_golden_precondition | NP2kai `fdc_reset`: the strap resets to 3, so the ITF's 0xC8 probes are gated out |

**selected_rdy.** 0xCC bit 4 is the selected drive's RDY straight after SENSE DRIVE STATUS. It reads
the captured 0 one drive poll later, and for an empty unit.
