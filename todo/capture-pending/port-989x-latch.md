# `0x989x`: bits 0-2 of the latch.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

0x9892 and 0x9894 latch bit 3 when the high nibble written is 0: 08 reads F8; 55, AA and F0 are ignored
(`docs/probes/KIT2-XE10-RISKY-989.TXT`). The core does this and reads bits 0-2 as 0. Not captured: any value
with low bits set and a high nibble of 0; 18, 80 and 88 against the opposite latch state; and a clear by 00
from the set state, which only the POST does (BANK4@0x4AF5). The firmware's clock path writes the low nibble
of a table to 0x9892 and 08-0F to 0x9894 (BANK4@0x1C75-0x1C99). undoc98 (`io_cpu.txt`) calls the pair "CPU
wait adjust". Affected: only the ITF.

**Xe10 test:** a sweep `/989B` in `risky.s`, one port per run, a power cycle after each, core first. Read all
five ports and time the loop after every write.

1. 01, 02, 04, 07, 0F, 10, 18, 80, 88 and FF, each after a 00.
2. After an 08: 80, 88, 07, 00; then 0F, 00.
3. Always end with 00, and never leave 0x9894 bit 3 set.
4. Separate and last: 0x9894 <- 08, then a reset. Film the POST, which takes its clock branch, and check that
   the next boot is normal and 0x9894 reads F0.

F0-F7 for low values means bits 0-2 are stored. 18 reading F8 means the high nibble does not gate. A changed
loop time means more than a latch.

**Xe10 run XL0** (`docs/probes/LNX-XE10-SYSRD.TXT:55`-`:64`): after a POST and a Linux boot 0x9892 and 0x9894 both
read F0, twice each, as the core's reset state reads (`tb_pc9821_xe10_lnx_core` now routes both ports). Step 4's
reboot after `0x9894 <- 08` and steps 1-3 stay (`/989B`, batch D6).

**Done when:** the capture is committed, `tb_pc9821_iobus` has a row per value, failing first where the core
differs, and the reboot after `0x9894 <- 08` has run on the core and matches or is recorded.
