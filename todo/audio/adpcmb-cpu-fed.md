# The CPU-fed ADPCM-B: no bench for a take with no byte written.

- Status: **WORK**
- Theme: audio

When no new byte has been written by the time the ADPCM-B unit takes one, the Xe10 decodes the byte register
0x08 still holds, and BRDY stays set. The core does the same (`jt08_adpcm_drvB.v` does not gate the take on
`cpu_pend`), but no bench pins it. The references differ: ymfm appends nothing (`ymfm_adpcm.cpp`,
`request_data`), NP2kai zeroes the output (`sound/adpcmg.c`, `adpcm_cpugetnibble`).

Evidence: the `/ADPB` starve rows
(`docs/probes/XAUTO2-XE10-AUDADB.TXT:49-52`, `docs/probes/XAUTO2-XE10-AUDADB-decode.txt`). S0-S2 step -2.53,
-0.91 and -0.79; a replay predicts -2.61, -0.93 and -0.81, a hold -0.95, -0.95 and -0.92, zeroing 0. S3
resumes at 13.4; a replay predicts 13.2, a hold 0.0, zeroing -23.1. BRDY reads set (`rd=28`).

**Done when:** `tb_pc9821_opna_adpcmb_cpu` stops writing with START set and expects the decoder steps and BRDY
reads of those four rows, and a mutant that gates `cpu_take` with `cpu_pend` fails it.
