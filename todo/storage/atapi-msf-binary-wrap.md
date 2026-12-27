# PLAY AUDIO MSF in the binary form wraps its 20-bit position.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

`pc9821_atapi_msf_seq` accumulates in 20 bits. A BCD CDB (any nibbles, as NP2kai's BCD2HEX) peaks
at 755040 frames and fits, but the binary (non-NEC) form reaches 1166880 frames, so a start or end
whose minute byte is 229 or more (234 or more with S:F = 0:0) wraps past 2^20. Reachable by a guest
that issues PLAY AUDIO MSF in the binary mode with such a minute. `tb_pc9821_atapi_msf` ("binary
minutes ... whose frame count wraps past 2^20") pins the wrap as the modelled behaviour;
NP2kai holds the position in UINT32, so there the play would end at once (dacurpos >= totals).
`tools/formal/check_cdpath_contracts.py` proves the BCD bound and states the binary exception.

**Xe10 test:** `CDPROBE /A` row A-MSF (`tools/hwprobe/cdprobe/cdprobe.s` `do_aux`, dosrun batch D2): PLAY AUDIO
MSF in the binary form 229:00:00-229:10:00, 234:00:00-234:30:00 and the first audio track to 234:00:00, each
followed by READ SUB-CHANNEL, STOP and READ SUB-CHANNEL. The core takes all three (GOOD); 234:00:00 wraps to
00:58:74 (`docs/probes/core/CDPROBE-CORE-rc-9aa4d36ec-s5-AUDIO.TXT:598`, `abs 00:59:06`).

**Done when:** the accumulator is widened (or the converter saturates), the bench expects the
NP2kai result (play ends at once) instead of the wrap, and the proof's binary exception is removed.
