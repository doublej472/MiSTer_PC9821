# MPU-PC98II play mode: where NP2kai and the Roland firmware disagree.

- Status: **CAPTURE-PENDING**
- Theme: audio

`pc9821_mpu.sv` follows NP2kai's sequencer (`cbus/mpu98ii.c`). The Roland MPU-401 firmware v1.5A, run in MAME
(`src/devices/machine/mpu401.cpp`), differs, and the MPU-PC98II's own firmware is neither. Open points:

- **(a) Two decided places.** After a conductor timing overflow (0xF8) NP2kai stops the search; v1.5A, and the
  core, let the tracks play on with the next conductor request 240 ticks later. After a track's data end
  (0xFC) NP2kai, and the core, give the host 0xFC at once; v1.5A plays on and gives one 0xFC when every track
  has ended, none while the conductor is on. Star Cruiser 2's NMD.COM waits for NP2kai's 0xFC.
- **(b)** The request order on one tick: v1.5A scans tracks 7 to 0, NP2kai 0 to 7.
- **(c)** Whether 0xA0-0xA7, 0xAC, 0xAD and 0xAF answer a data byte. v1.5A gave none except 00 for 0xAB.
- **(d)** Whether marks and 0xFC reach MIDI OUT. v1.5A sends running status, no marks, note-offs and
  `Bn 7B 00` at all end, and 0xFA/0xF8/0xFC clock.

Untested anywhere: 0xEC changing the active tracks mid-pass, 0xA0-0xA7 read mid-pass, and a host 0xD0 message
inside an unfinished conductor message.

**Test:** on an MPU-PC98II (or the Xe10's older card, if it answers play mode the same way), an `mputest`
section that plays two tracks and the conductor with known data and logs every byte from 0xE0D0 with its tick,
with MIDI OUT recorded as in `todo/audio/mpu-midi-wire.md`.

**Done when:** the capture is committed and the points follow it with fail-first rows in `tb_pc9821_mpu_seq`
and `tb_pc9821_mpu_request`.
