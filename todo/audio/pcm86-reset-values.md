# PC-9801-86 PCM: the `0xA46A` and `0xA468` reset values.

- Status: **VERIFIED (HW)**
- Theme: audio

The Xe10 reads `0xA468 = 08` and `0xA46A = B0` before the BIOS touches the board, cold and again
after the software reset (`docs/probes/XUNI-XE10-BOOTC.TXT`, `XUNI-XE10-BOOTW.TXT`, a boot-sector
probe run before DOS; `docs/probes/XUNI-XE10-decode.txt` BOOTC/BOOTW). The core resets the FIFO
control to `0x08` and the DAC control to `0x30` (`src/pcm86/pc9821_pcm86.sv`), on power-up and on
the software reset (`pc9821_system.sv` holds the block in reset on `soft_reboot`), where NP2kai
resets `00` and `0x32` (`sound/pcm86c.c:97`). Bit 3 set at reset means a first `0xA468 <- 08`
is not a 0->1 edge and does not reset the buffer, which is empty then anyway. Benches:
`tb_pc9821_pcm86` and `tb_pc9821_pcm86_fifo` (the reset reads), `tb_pc9821_pcm86_reboot` (cold
and after the reboot, in `pc9821_system`). The committed core runs
(`docs/probes/core/XUNI-CORE-6fe99a325s10-BOOTC.TXT`, `-BOOTW.TXT`) are of a build before this
reset and read `00`/`B2`. **Done when:** the same boot-sector probe (XUNI step
2-3) run on a core with this reset reads `08`/`B0`, committed under `docs/probes/core/`.
