# IDE FORMAT TRACK (0x50) and the BIOS's hard-disk format call.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core aborts ATA command 0x50 (`pc9821_ata.sv`, the default arm). qemu-pc98 aborts it too (hw/ide/core.c
`ide_bus_exec_cmd`, no table entry; hw/ide/ide-internal.h `obsolete since ATA4`); NP2kai has no case for it
and stops (cbus/ideio.c `panic("ideio: unknown command %.2x", dat);`). The Xe10's answer is unmeasured, and so
is which ATA commands its INT 1Bh format call (AH = 0Dh, DA 80h) sends. Which software makes that call is not
known; one that sees an abort where the machine succeeds reports a bad disk.

**Xe10 test:** a `/IDEK` row `ABT_50`: FORMAT TRACK on the last cylinder of the CF card (a scratch track),
sector count 17, logging status, error and the DRQ words offered, then a READ SECTORS of that track to see
what it holds. A second row traces the ports 0x640-0x64F and 0x74C writes during INT 1Bh AH = 0Dh on the
same track.

**Done when:** both rows are captured and the ATA model answers 0x50 as the machine does, with a bench whose
expected status comes from the capture.
