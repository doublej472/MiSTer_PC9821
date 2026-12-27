# The `0x09A0` query at the DOS prompt: 01 on the Xe10, 00 on the core.

- Status: **WORK**
- Theme: video

The clock bits are settled: kit 14 reads GDC clock bit 1 at index 09 only, beside bit 0, at 24 and 31 kHz, and
the core follows it (`docs/probes/KIT14-XE10-Q9A0.TXT:38` `C10 q00=FF q04=00 q07=00 q08=00 q09=02`;
`tb_pc9821_readback_sysports`).

Left: `/RDBACK` reads 0x09A0 differently at the DOS prompt. The Xe10 reads 01 before any write of its own, the
core 00 (`docs/probes/KIT13-XE10-RDBACK.TXT:115` `09A0=01 09A1=FF`,
`docs/probes/core/KIT13-CORE-9511e55a0-s3-RDBACK.TXT:115` `09A0=00 09A1=FF`). The core answers 01 only until an
index is written, so either the Xe10's firmware leaves no index written, or it leaves one whose answer is 1.
Software: none known.

**Kit 15** (`docs/probes/KIT15-XE10-Q9A0R.TXT`; core `docs/probes/core/KIT15-CORE-ef429141d-s10-Q9A0R.TXT`): read
first in `AUTOEXEC.BAT`, the Xe10 gives `r1=01 r2=01` in 27 of 27 boots, the core `00 00` in 23 of 23. The index
sweep after it differs at 06, 0C, 0E and 0F (Xe10 FF, core 00), now fixed (`tb_pc9821_readback_sysports` P1).
The first read still differs: something in the core's boot writes an index that answers 00, and the boot
simulation has no I/O trace to show which. Next: trace 0x09A0 writes in a core boot to AUTOEXEC.

**Xe10 test:** a one-line probe run first from `AUTOEXEC.BAT`, before any program writes 0x09A0: read 0x09A0
twice, then write each index 00-0F and read it, in the 24 kHz mode the BIOS leaves; core first.

**Done when:** the first read follows the capture, with a fail-first case in `tb_pc9821_readback_sysports`.
