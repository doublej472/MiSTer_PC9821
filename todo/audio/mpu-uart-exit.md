# MPU-PC98II: the UART-mode exit and the idle status byte are unmeasured on that card.

- Status: **UNVERIFIED (INFERRED)**
- Theme: audio

The core models the MPU-PC98II. Two of its answers have been measured only on the Xe10's older MPU-PC98.

- **UART-mode exit.** The 0xFF that leaves UART mode returns the card to intelligent mode with no ACK and no
  IRQ6. Evidence: the Roland MPU-401 manual (section 5.3, "The MPU-401 will not return an ACK ($FE) in this
  one case."), DOSBox-X (`mpu401.cpp`), and the older card, 0 ACKs in 4 of 4 (`docs/probes/MPUTEST-XE10.TXT`,
  `MPUTEST-XE10-BYTES.TXT`). NP2kai ACKs it. Drivers cope: DOOM's polls are bounded, FMP3 3.05 does not wait,
  MMD's wait is bounded.
- **Idle status.** The core reads 0x80 with bits 5-0 clear, after NP2kai. The older card reads bits 7-6 = 10
  idle and FF while busy (`docs/probes/MPUTEST-XE10.TXT:42`, `FIFOST`). Its idle bits 5-0 changed between runs
  (BF, 84), each time equal to the data port's last byte, so they look undriven.

**Done when:** an MPUTEST run on an MPU-PC98II (or MPU-401) shows the exit row as `ack=--` and records the
idle and busy bytes, read many times after different data-port values, and the core and benches follow it (an
ACK there goes back to the maintainer); and DOOM's and Farland Story's MIDI, recorded from the MiSTer's MIDI
output, decodes with 0 errors in `mputest_decode.py --wire`.
