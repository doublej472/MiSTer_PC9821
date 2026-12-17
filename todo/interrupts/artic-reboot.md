# The ARTIC counter restarts at a software reboot on the Xe10.

- Status: **WORK**
- Theme: interrupts

After each
`RBOOT /Y` (out 0xF0, then the ITF's 0x534 reboot) the Xe10's ARTIC reads 13.0 s at the next
boot's first AUTOEXEC command, the boot's own length (`docs/probes/KIT1-XE10-BOOTLOG.TXT`,
`stamp_decode.py`), so the counter restarts at the reboot. The core's counter runs on through it
(`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-BOOTLOG.TXT`: 15.05 s boots, ARTIC 12-52 s at
arrival): `artic_cnt` is cleared only by the power-up reset
(`pc9821_iobus.sv:1605` `artic_cnt   <= 32'd0;`), not by `soft_reboot`. Whether the restart comes
from the 0x534 reset or from out 0xF0 alone is not separated by the capture (both ran); the
0x534 arm is the one path both reboot kinds share. Software: anything timing a reboot with the
ARTIC; none known.
**Done when:** the 0x534 reboot clears `artic_cnt` (and its phase), with a
fail-first bench reading 0x005C-0x005F before and after a 0x534 write (expected: the count
restarts, as `KIT1-XE10-BOOTLOG.TXT` shows), and a core BOOTLOG run reads the boot's own length
after `RBOOT /Y`.
