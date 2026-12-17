# MPU-PC98II play mode: the points where NP2kai and the Roland firmware disagree.

- Status: **CAPTURE-PENDING**
- Theme: audio

`src/pc9821/core/pc9821_mpu.sv` models the intelligent-mode sequencer
after NP2kai `cbus/mpu98ii.c` (tempo and timebase, the request commands' data byte, track and
conductor requests 0xF0-0xF7/0xF9, all end 0xFC), with benches `tb_pc9821_mpu_tempo`,
`tb_pc9821_mpu_request`, `tb_pc9821_mpu_seq` (NP2kai traces) and `tb_pc9821_mpu_nmd` (the
protocol of Star Cruiser 2's Arsys driver NMD.COM 1.27b). Where the genuine Roland MPU-401
firmware v1.5A (run in MAME, `src/devices/machine/mpu401.cpp`) and NP2kai disagree, the core
follows NP2kai except where NP2kai stops the search at a conductor timing overflow (0xF8): the
firmware lets the tracks play on with the next conductor request 240 ticks later, and so does
the core. A track's data end (0xFC) follows NP2kai: the host reads 0xFC at once and the search
stops (v1.5A plays the other tracks on and gives one 0xFC when every active track has ended,
none while the conductor is on). Star Cruiser 2 needs NP2kai's: NMD.COM stops its intro song on
track 0's 0xFC with the conductor on, and waits for it. Open, because the MPU-PC98II's firmware
is not v1.5A (NMD's stop sequence, the conductor's 0xFC answered to the host, works under NP2kai
and not on v1.5A): (a) those two places; (b) the request order on one
tick (v1.5A scans tracks from 7 down to 0, NP2kai from 0 up); (c) whether 0xA0-0xA7, 0xAC, 0xAD
and 0xAF answer a data byte (v1.5A gave none except 0xAB's 00); (d) whether marks and the 0xFC
reach MIDI OUT (v1.5A sends running status, no marks, note-offs and `Bn 7B 00` at all end, and
0xFA/0xF8/0xFC MIDI clock). Untested on any reference: 0xEC changing the active tracks
mid-pass, 0xA0-0xA7 read mid-pass, a host 0xD0 message inside an unfinished conductor message.
**Xe10 test:** the Xe10's card is the older MPU-PC98, so this needs an MPU-PC98II (or the
Xe10's card, if its firmware answers play mode the same way): an `mputest` section that plays
two tracks and the conductor with known data and records every byte read from 0xE0D0 with its
tick, plus the card's MIDI OUT on a USB-MIDI host (`mputest_decode.py --wire`, `todo/audio/mpu-midi-wire.md`), for
(a)-(d). **Done when:** the capture is committed under `docs/probes/`, the four points follow
it with fail-first rows in `tb_pc9821_mpu_seq`/`tb_pc9821_mpu_request`, and the benches cite
the capture instead of NP2kai or v1.5A.
