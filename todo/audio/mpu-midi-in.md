# MPU-PC98II: MIDI IN.

- Status: **WORK**
- Theme: audio

The MIDI card has no input: `UART_RXD` is a port of `z486_mister.sv` that nothing reads, and `pc9821_mpu.sv`
queues only its own bytes (ACK, request, clock-to-host, 0xFC). Programs cannot record, echo, or read a SysEx
reply from a module. The user guides say so. No title is known to need it.

**Reference:** NP2kai queues every byte from its MIDI-in device in any mode (`cbus/mpu98ii.c:1228-1260`),
drops bytes when the 128-byte queue is full (:198-206), raises the interrupt when the queue was empty, and
raises it again after each read that leaves bytes (:1078-1112). Status bit 7 is clear while bytes wait. The
core's queue and IRQ rules already match, so input is a fifth push source. MAME runs the card's firmware and
gives no byte-level reference.

**Unknown:**

- what a real card sends in intelligent mode (timing bytes, marks, which commands enable it); the Roland
  MPU-401 Technical Reference Manual covers it (a scan without a text layer:
  https://www.shot.org/mirrors/misc/mindcandydvd.com/pub/drivers/Roland/MPU-401%20technical%20reference%20manual.pdf);
- whether MidiLink sends MIDI input back on the user-port UART, and at what rate (its README names only 38400
  for ao486, https://github.com/bbond007/MiSTer_MidiLink). An MT32-Pi has no MIDI source.

**Build:** a 31250-baud 8N1 receiver on `clk_sys` (the mirror of `src/common/uart_tx_V2.v`, with a two-stage
synchronizer), enabled in UART MIDI mode without an MT32-Pi, reset with the MPU, pushing one byte per cycle
beside the four other sources. Add the pin to `docs/dev/clock-domains.md` and
`tools/timing/cdc_baseline.json`.

**Done when:** a fail-first section of `tb_pc9821_mpu` drives 31250-baud frames and expects, from NP2kai: bit
7 clear after the first byte, the bytes in order, the interrupt raised and re-raised, bit 7 set and the
interrupt dropped after the last read, an extra byte dropped when full, and the same after 0x3F; framing
errors and glitches under half a bit are discarded; 50 and 100 MHz give the same bit time; and
`docs/user/hardware.md` and `docs/user/troubleshooting.md` say what works, intelligent-mode input included.
