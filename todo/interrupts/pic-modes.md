# PIC rotation in automatic EOI mode.

- Status: **UNVERIFIED (INFERRED)**
- Theme: interrupts

`pc9821_pic.sv` rotates priority on an automatic EOI when OCW2 R = 1 with SL = EOI = 0 (rotate in AEOI mode),
after QEMU and MAME. The Xe10 matches the core on special mask mode (`docs/probes/D3-XE10-PICP.TXT:17`, `SM`:
IR2 delivered while IR0 is in service and masked), on AEOI (`docs/probes/D3-XE10-PIR3.TXT:8`, `AE`: no ISR bit
after the INTA) and on LTIM (`docs/probes/D3-XE10-PIR5.TXT:8`, `LT`: a held line re-requests, `tb_pc9821_pic_cmd`).
No row sets rotate-in-AEOI. No PC-98 software is known to use it; the ITF programs ICW4 = 1D/09, no AEOI.

**Xe10 test:** a `PICROT2` row: ICW4 with AEOI, OCW2 80 (rotate in AEOI set), IR0 taken once by an INTA, then
IR0 and IR2 requested together with IF = 0 and IF set: IR2's entry before IR0's means the priority rotated.

**Done when:** the row is committed and the rotation follows it with a fail-first case in `tb_pc9821_pic_cmd`.
