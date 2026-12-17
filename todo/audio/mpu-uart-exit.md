# The UART-mode exit (0xFF) is not ACKed: confirm it on an MPU-PC98II.

- Status: **UNVERIFIED (INFERRED)**
- Theme: audio

The 0xFF that leaves UART mode returns the card to intelligent mode, but queues no
ACK byte and raises no IRQ6 (`pc9821_mpu.sv` `cmd_ack`; `tb_pc9821_mpu` section 10a,
`tb_pc9821_mpu_probe` through the `manual` model of `mputest_decode.py`). Every other command's
ACK, the intelligent-mode 0xFF's included, is unchanged, and so is the all-notes-off burst
question (`todo/audio/mpu-midi-wire.md`). Evidence: the Roland MPU-401 Technical Reference Manual (section 5.3, "The
MPU-401 will not return an ACK ($FE) in this one case."; section 4.1), DOSBox-X (`mpu401.cpp`,
`return; //do not send ack in UART mode`), and the Xe10's older MPU-PC98 (0 ACKs in 4 of 4,
`docs/probes/MPUTEST-XE10.TXT`, `MPUTEST-XE10-BYTES.TXT`). NP2kai ACKs it. Programs still work:
the UART-mode drivers checked all bound or skip the wait (DOOM's DMX code polls at most 0x10000
and 0x7D00 status reads, FMP3 3.05 reads the data port once without waiting, MMD's install-time
0xFF waits a bounded time and ignores the result). The card the core models, the MPU-PC98II, has
not been measured. **Done when:** an MPU-PC98II (or MPU-401) MPUTEST capture shows the exit row
as `ack=--` (or, if it ACKs, the decision goes back to the owner), and DOOM's and Farland
Story's MIDI music, played on a card in the MiSTer game check with the MIDI UART output
captured, decodes with 0 errors through `mputest_decode.py --wire`.
