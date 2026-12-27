# PC-9801-86 PCM: a core capture of the `0xA46A` and `0xA468` reset values.

- Status: **VERIFIED (HW)**
- Theme: audio

The Xe10 reads `0xA468 = 08` and `0xA46A = B0` before the BIOS touches the board, at a cold start and after a
software reset (`docs/probes/XUNI-XE10-BOOTC.TXT`, `docs/probes/XUNI-XE10-BOOTW.TXT`). The core now resets to
the same values (`tb_pc9821_pcm86_reboot`), where NP2kai has 00 and 32 (`sound/pcm86c.c:97`). The committed
core runs (`docs/probes/core/XUNI-CORE-6fe99a325s10-BOOTC.TXT` and `XUNI-CORE-6fe99a325s10-BOOTW.TXT`) are
older and read `00`/`B2`.

**Done when:** XUNI steps 2-3 on a current core read `08`/`B0` and are committed under `docs/probes/core/`.
