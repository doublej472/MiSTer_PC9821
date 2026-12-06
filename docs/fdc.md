# Floppy controller: references and Xe10 captures

The evidence behind `src/pc9821/storage/pc9821_fdc.sv` where it does not fit in a one-line comment.
Image formats are in [`floppy-formats.md`](floppy-formats.md).

## 2DD bank references

The bench is `tb_pc9821_fdc_2dd_bank`. One uPD765 sits behind two port windows: the 2DD bank is a
second window onto the one register file, not a second controller. NP2kai binds the same handler
table at 0x0090 and 0x00C8 behind `((port >> 4) ^ fdc.chgreg) & 1` (`io/fdc.c:1162-1171`, gate at
`:975/996/1040/1050/1068`). qemu-pc98 keeps one FDCtrl with `case 0x90` and `case 0xc8` in one
switch (`hw/block/pc98-fdc.c:2789`, `2808-2818`). MAME maps one upd765a_device at both windows
(`pc9821.cpp:725,732`) under its own `// TODO: should really be one FDC` (`pc9801.h:162`). The
machine's firmware branches on 0x00BE bit 0 before every FDC access and programs DMA ch2 or ch3
from the same bit (the ITF's copies in BANK4; BANK7 0x741B). The strap selects three things
together: the window, the IRQ (NP2kai `fdc_intwait`, `io/fdc.c:43-56`, `pic_setirq(0x0b)` vs
`(0x0a)`) and the DMA channel (`fdc_dmaready`, `:85-92`; FDC_DMACH2HD = 2 / FDC_DMACH2DD = 3 at
`:22-27`).

Two cases rest on captures the references disagree with:

- **hd_window_dead_under_2dd_strap.** With the strap at 0 the 2HD window reads 0x90=FF and
  0x94=FF while 0xC8=80 (`docs/probes/FDMODE-XE10-FDMF0.TXT`, `-FDMF1.TXT`); at 1 the 2DD window
  reads 0xC8=FF and 0xCC=FF (`FDMODE-XE10-FDMF3.TXT`). NP2kai gates the same way; qemu-pc98 and
  MAME alias (MAME with a TODO saying it should be gated). The dropped write to the dead window
  is NP2kai's: no capture writes the dead window.
- **control_port_byte_2dd.** The 2DD door reads 0x64 in the 640K I/F mode (`FDMODE-XE10-FDMF0.TXT`,
  `-FDMF1.TXT`) and the 2HD door 0x44 in the 1M mode (`FDMODE-XE10.TXT`). NP2kai's `fdc_i94` (0x74
  at 0xCC, `io/fdc.c:1064-1078`) and MAME's live ready bit (`pc9801.cpp:571-580`) differ from the
  capture in bit 4; reg144_640k (0x04BE bit 4 clear in 640K mode, the same captures) rides in the
  same case.

| case | source of the expectation |
|---|---|
| 1 strap_readback | NP2kai `fdc_ibe` (`(chgreg & 3) \| 0xf8`, `io/fdc.c:1112-1114`) |
| 2 msr_2dd_window | NP2kai `fdc_i90` returns fdc.status through either door |
| 3 command_2dd_window | NP2kai `fdc_datawrite` reached from `fdc_o92` at 0xC8 (`:971-981`) |
| 4 irq_dest_2dd | NP2kai `fdc_intwait`, `pic_setirq(0x0a)` for chgreg & 1 == 0 |
| 5 irq_dest_2hd | the same, `pic_setirq(0x0b)` |
| 6 dma_ch3_2dd | NP2kai `fdc_dmaready` picks FDC_DMACH2DD = 3 |
| 7 dma_ch2_2hd | FDC_DMACH2HD = 2 still selected at 0x03 |
| 8 dma_chann_qualifier | the other channel's strobe cannot move these bytes |
| 9 hd_window_dead_under_2dd_strap | reads FDMF0/FDMF1/FDMF3; the dropped write is NP2kai's gate |
| 10 control_port_byte_2dd | FDMODE-XE10 captures 0xCC=64 (640K), 0x94=44 (1M); reg144_640k: 0x04BE=EE with the strap at 0, FE at 1 (FDMF0/FDMF1/FDM0) |
| 10b selected_rdy | 0xCC bit 4 = the selected drive's RDY (undoc98 `io_fdd.txt`) straight after SENSE DRIVE STATUS (`BANK7@0x7E67-0x7E7E`), the captured 0 one drive poll later and for an empty unit |
| 11 boot_golden_precondition | chgreg resets to 3 (NP2kai `fdc_reset`, `:1159`), so the ITF's own 0xC8 probes are gated out |
