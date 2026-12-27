# MIDI wire capture of the MPU card.

- Status: **CAPTURE-PENDING**
- Theme: audio

Three things on the MIDI OUT wire are not settled:

- whether 0xFF and 0x3F send an all-notes-off burst. The core sends 16 x `Bn 7B 00` for both, after NP2kai
  (`cbus/mpu98ii.c`, `sendmpureset` :247-258), and none for the UART-mode 0xFF. DOSBox-X sends none and the
  Roland manual names none;
- how many of the 200 blind `/RAW` bytes are sent. They were written in 76 ticks of 3.255 us, about 1.24 us
  each, against 320 us a byte on the wire (`docs/probes/MPUTEST-XE10.TXT:69`, `RAWW`);
- whether the running-status 0xD0 stream is byte-exact.

The Xe10's card is the older MPU-PC98; it played correctly into an SC-88 Pro. Affected software: none known;
without the burst a synth's held notes would sound on after a reset.

**Xe10 test** (existing MPUTEST, card MIDI OUT to a USB-MIDI interface on a Linux host, plain DOS without a
MIDI driver):

1. `amidi -p hw:N,0,0 -a -c -r WIRE1.BIN`, then `RUNMPU BYTES`.
2. The same into `WIRE2.BIN`, then `RUNMPU` (about 75 s).
3. `python3 tools/hwprobe/mputest/mputest_decode.py MPUBYTES.TXT --wire WIRE1.BIN`, and
   `MPUTEST.TXT --wire WIRE2.BIN`.

`matches model manual`: the card sends the bursts and the core is right. `matches model quiet`: the core drops
them. `matches no model`: read the first difference and add a model. Judge the 0xD0 stream by messages, since
USB-MIDI re-inserts running status. The surviving 7D SysEx lengths give the `/RAW` loss.

**Done when:** the captures are committed and the core's burst and the `/RAW` expectation follow the verdict
with a fail-first `tb_pc9821_mpu` row. If the card sends a burst, the question stays open for the MPU-PC98II
(`todo/audio/mpu-uart-exit.md`).
