# PLAY AUDIO(10) takes a 20-bit start with no range check.

- Status: **UNVERIFIED (INFERRED)**
- Theme: storage

`pc9821_atapi` starts PLAY AUDIO(10) (0x45) from `cdb_lba[19:0]` without the `lba[31:20] == 0`
test that SEEK (0x2B) and READ(10) apply, so a CDB LBA of 2^20 or more aliases to a low sector and
plays there. Reachable by any guest that sends such a CDB (bogus input). NP2kai keeps a 32-bit
position; no capture or in-tree evidence says what the drive answers, so the expected result is
inferred (an error, or no play, as for SEEK).

**Xe10 test:** `CDPROBE /A` row A-P10 (dosrun batch D2): PLAY AUDIO(10) of 750 blocks from LBA n, 10 s into the
first audio track, then from 2^20 + n, each followed by READ SUB-CHANNEL and STOP. The core plays both from n
(`docs/probes/core/CDPROBE-CORE-rc-9aa4d36ec-s5-AUDIO.TXT:730`, `:795`, `abs 00:14:03`).

**Done when:** a capture or reference reading fixes the expected answer, `pc9821_atapi` applies
the same in_range test to 0x45, and a bench in `tb_pc9821_atapi` that fails before the fix sends
a start LBA of 2^20 + n and expects the answer instead of play from sector n.
