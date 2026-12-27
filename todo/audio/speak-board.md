# Speak Board (Idol Japan) as a selectable sound board.

- Status: **UNVERIFIED (INFERRED)**
- Theme: audio

The board is built from NP2kai `cbus/boardspb.c`, with MAME `speakboard.cpp` beside it, at its factory jumpers
(0x188, INT5, ROM at 0xCC000). It has never been compared with a real board; none of the parts below needs the
Xe10. Metal Force's MDZS and Gaogao! 1st's PMD detect it and play their ADPCM-B samples on a MiSTer, with no
ROM in the window.

- **(a) Card checks:** Hyper Play's PMD, and the two titles above with the pack's SOUND.ROM in the window.
- **(b) A capture from a board or its reproduction** (confirm first what the reproduction copies), for: - the
  read-back's two dummy reads and its lag; - 8-bit-mode read-back: NP2kai returns 0 (`sound/adpcmg.c:51`), so
  MDZS's RAM test fails there; NP2kai stores x8 data in bit planes (:93-130), the core as one byte layout for
  both modes; - whether the board reverses the pan (NP2kai's option is "Reversed channel (SPB default)"; the
  core and MAME do not); - 0x188's merged status (ymfm and MAME show the ADPCM flags only at 0x18C) and the
  register read-back (NP2kai's register file against ymfm's 0); - BRDY in memory playback: the core sets it at
  every idle enable, so a reset cannot clear an unmasked BRDY, where ymfm's fetch leaves it alone; - EOS at a
  memory-mode stop (0x100 <- 00). The -86 was measured in CPU mode only (`b_idle` tag 0A `0C`); - channels 4-6
  with 0x29 bit 7 clear: they play here and in NP2kai; ymfm gates them.
- **(c) Last nibble.** The decoder takes a block's last nibble as the channel ends, so that sample is never
  output, and EOS comes about four nibbles later than on the die model: 261 samples against 246 for a 32-byte
  block at DELTA-N 4000. NP2kai and ymfm differ too (a DIVERGE row in `tb_pc9821_spb_adpcmb_play`). A fix
  changes the -86's audio files as well.
- **(d)** The -86 path keeps its old drain spacing for 0x108 writes, which can fire inside the unit's
  six-enable write cycle.
- **(e)** Custom builds only: below about 55 MHz a 0x108 read can be held for a fill; below about 40 MHz a
  steady 0x108 write stream can make the drain wait.
- **(f)** The board's analog mix of ADPCM-B; the -86's is used. The chip's own level is settled: +5.76 dB over
  an FM TL-0 carrier, the core +5.94 (`docs/probes/ADPCMB2-steps-XE10.txt`). NP2kai plays it 4-6 dB lower.
- **(g)** With sample RAM, an ADPCM-B term can pass the die's 18-bit wrap (YM2608-LLE,
  `ac_fm_accm1[0] &= 0x3ffff`), where the core clamps once (`jt08_acc.v`).

Registers 0x10E/0x10F set no EOS and read back as the core's (`docs/probes/LNX-XE10-SND-DACADC-decode.txt`). Not modelled, with no title known to need them:
other jumper settings (0x088, INT0/4/6, ROM at C8000/D0000/D4000), a Speak Board beside an -86 (a second
YM2608, an area trade for the maintainer), the EMS, the line input and the Surround VR.

**Done when:** (a) has run, a board capture decides the points of (b), (f) and (g) with fail-first benches,
and (c)-(e) are fixed or recorded as accepted.
