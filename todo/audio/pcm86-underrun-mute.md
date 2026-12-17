# 86-PCM: which 0xA46A bits a write while playing takes.

- Status: **CAPTURE-PENDING**
- Theme: audio

The Xe10 holds the last sample when the FIFO under-runs and does not take the mute bit of a
0xA46A write made while playing (`docs/probes/XUNI-XE10-PSTOP.TXT` PDCUN, PDCMU 0xA46A <- 31 reads
back B0, no step; `docs/probes/XUNI-XE10-decode.txt` "PSTOP"); a mute written while stopped still
mutes (`docs/probes/XAUTO2-XE10-AUDFMT.TXT` F11, rb=91). The core holds the last frame on an
under-run and keeps bit 0 while 0xA468 bit 7 is set (`src/pcm86/pc9821_pcm86.sv`;
`tb_pc9821_pcm86_underrun`, `tb_pc9821_pcm86`). Open: PDCMU's write differed from B0 only in bit 0,
so whether the format bits (6:4) and bits 2:1 of a write made while playing are taken is not
measured; the core takes them, as NP2kai does. Affected: a driver that changes the format
mid-play. **Done when:** a capture writes 0xA46A with a different format field during playback and
reads it back (and records the line out), and the core follows it.
