# The CPU-fed ADPCM-B: a take with no byte written.

- Status: **WORK**
- Theme: audio

The core follows the Xe10 here; what is missing is a regression row. The question was what the
unit decodes at a byte slot no write has filled since the last take. `jt08_adpcm_drvB.v` does not
gate the take on `cpu_pend`, so it replays the byte 0x08 still holds, BRDY set throughout. The
references differ: ymfm appends nothing at a take with BRDY still set (`ymfm_adpcm.cpp`
`adpcm_b_channel::request_data`), NP2kai zeroes the output once its CPU FIFO is empty
(`sound/adpcmg.c` `adpcm_cpugetnibble`).

The Xe10 replays the held byte: the `/ADPB` starve rows (`docs/probes/XAUTO2-XE10-AUDADB.TXT:49-52`,
`docs/probes/XAUTO2-XE10-AUDADB-decode.txt`; `tools/hwprobe/xe10t/sec_audk.inc`) step -2.53, -0.91
and -0.79 in S0-S2 where a replay predicts -2.61, -0.93 and -0.81 (a hold -0.95, -0.95, -0.92;
zeroing 0), S3 resumes at `resume866=13.4` where a replay predicts 13.2 (a hold 0.0, zeroing
-23.1), and BRDY stays set (`rd=28`). Software affected: none known. (EOS at a memory-mode stop
needs a board with ADPCM RAM: `todo/audio/speak-board.md` (b).)

**Done when:** `tb_pc9821_opna_adpcmb_cpu` gains a feed that stops writing with START set and
expects the replay: the decoder's steps and the BRDY reads of those four rows, taken from the
capture and not from this RTL, with a mutant that gates `cpu_take` by `cpu_pend` failing it.
