# PC-9801-86: PCM recording mode (0xA468 bit 6) and the 0xA66E output mute.

- Status: **VERIFIED (HW)**
- Theme: audio

`pc9821_pcm86.sv` ignores 0xA468 bit 6 (FIFO to CPU): it plays the FIFO whatever the direction, 0xA46C reads
EE, and nothing is recorded. 0xA66E is not decoded. A recorder (Windows 95's -86 wave-in, AVSDRV) would wait
for ever. No title is known to need it, and the user guide lists both.

The Xe10, from Linux with nothing on the line in (`docs/probes/LNX-XE10-SND-PCMREC.TXT` and its decode):

- **Idle** (0xA468 = 00): 0xA46C reads 00 eight times; 0xA466 40/41.
- **Recording** (0xA468 <- C7|20, C2|20, C0|20 with 0xA46A <- 3F): the FIFO fills at the playback byte rate.
  0xA468 bit 4 and the slave's IRR bit 4 (0x08 82 -> 92) set 496, 93 and 46 ms after the start at rates 7, 2 and
  0, which scale as the rates do. 0xA466 bit 5 sets when 32768 bytes are in: 372 ms at rate 2, 186 ms at rate 0,
  2.0 s at rate 7 (OVF); bit 7 is not seen. Every 0xA46C read returns 00, also after the overflow.
- **Bit 6 during playback** (TOGGLE): the sound stops at once and comes back when bit 6 clears (190 ms at -91
  dBFS, then the tone at its level); 0xA466 bit 5 sets 5 ms after bit 6, the FIFO being near full.
- **0xA66E**: only bit 0 is kept (reads 00, 01, 00, 01, 00 after writes 00, 01, 02, FF, 00). Bit 0 mutes the PCM
  and the FM alike, by about 51 dB (PCM -15.4 -> -66.9 dBFS, FM -31.4 -> -82.8 dBFS). Cleared, the sound stays
  muted for 200 ms and then rises over about 250 ms to its level (`A66E_02_1500` 50 ms steps: -66.8 x 4, -32.3,
  -22.9, -18.6, -17.2, -16.5, -16.2).

undoc98 (`io_sound.txt`) agrees on bit 6, bit 5 and the slow return. MAME stops playback in record mode
(`pc9801_86.cpp:471`) and mutes only the PCM (:339-346); NP2kai models neither.

**Done when:** `pc9821_pcm86.sv` records zeros at the sample rate with bit 6 set (count, bit 5 at 32768, the
threshold interrupt, 0xA46C reading 00), stops playback for it, and 0xA66E bit 0 mutes the board's output with the
measured delay and ramp, each with fail-first rows from these numbers in `tb_pc9821_pcm86`.
