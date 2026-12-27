# 86-PCM: a lost SDRAM event stops the drain until reset.

- Status: **WORK**
- Theme: audio

The 86-PCM drain in `pc9821_pcm86` waits in `D_WAIT` for `rd_valid` with no other exit, and the bridge in
`pc9821_pcm86_buf` waits in `B_RWAIT` for `sdram_resp_valid` the same way. One missed one-cycle response, or a
state flop that captures a wrong value, holds the drain until reset with its last frame on the DAC: a frozen DC
level. On a card this was the sound loss in th05's Music Room. The references never stop draining while
playback is on and a frame is buffered: NP2kai takes a frame every sample (`sound/pcm86g.c`, `pcm86gen_update`),
and qemu's `opna_pcm_consume` (`hw/audio/pc98-opna.c`) does the same.

Quartus may re-encode these state registers one-hot. A one-hot word that no `case` arm handles never returns to
idle. The same applies to the OPNA write-queue drain (`dr_state` in `src/opna/pc9821_opna.sv`, a core file, not
vendored).

**The fix** was built and benched on `lane/th05-audio` (commit 8ef64e3a9, deleted with its branch):

- `(* syn_encoding = "user" *)` on `dstate`, `bstate` and `dr_state`, so every value is a state the `case`
  handles.
- The bridge gets a parameter `SYS_CLOCK_HZ` and a stall counter that clears in `B_IDLE` and saturates at
  `STALL_MAX` = 100 us of clock. When it saturates, `B_WR` and `B_RD` drop `sdram_valid` and return to `B_IDLE`.
  The write stays at the FIFO head and the read stays pending, so both are retried. `B_RWAIT` returns a zero byte
  with `rd_valid` and clears `rd_pending`.
- The drain counts `D_WAIT` cycles without `rd_valid`. At 1 ms it returns to `D_IDLE` with the pointers and the
  count untouched, so the next sample period retries the frame.

**Bench:** `tb_pc9821_pcm86_recover` runs the real `pc9821_pcm86` at 100 MHz with a third-port SDRAM stand-in
that can drop one read response. It plays 8-bit left frames of 0x4000 at 44.1 kHz with the volume at 15. CHK-0:
the frames drain one per period and the DAC shows 0x4000. CHK-1: one response is dropped; within 30 sample
periods at least 15 more frames drain and the DAC shows the frame again. CHK-2: `dut.rd_valid` is forced low for
3 periods; within 90 periods at least 15 more frames drain. Both checks fail on the current RTL. Two mutations:
the bridge's `stall_out` tied to 0, and the drain's `D_WAIT` timeout arm never taken.

**Xe10 run:** `tools/xe10/snd86/scripts/pcmtrk.py` (PCMTRK: the flag, empty and reset edges of a driver's track
change, recorded; run it on the core with `snd86core.py pcmtrk --diff`), batch XL1; th05's Music Room through three
track changes, recorded on the Xe10 and on a card from the same key script (`tools/hwprobe/keyscr/`, `mkgamekit.py`
with `th05_music.key`), batch XD1. The Xe10 recording is the reference for the done-when's track change.

**PCMTRK (batch XL1, `docs/probes/LNX-XE10-SND-PCMTRK.TXT`, `-decode.txt`):** the core's run
(`snd86core.py pcmtrk --diff`) matches the Xe10 at every edge a driver's track change crosses, short of the wrap
at empty (`pcm86-status.md` (c)): 24 threshold rounds with no timeout at rates 2 and 4, no gap in either recording,
the flag set again by the refill's writes as it crosses the threshold (every second round waits under 50 us on
both), cleared by the acknowledge, and tone B heard 0.0 ms after the start in TRKFULL, TRKTHR and TRKDRY on both.
The rounds' waits differ by the harness's write time (a 4096-byte `pcmfill` takes 16-18 ms on the Xe10, 5.9 ms on
the core); the sum per 8192 bytes is 92.9-93.6 ms on both. The simulated core does not stop at a track change, so
the wedge is not a fault of the edges.

**th05's Music Room (batch XD1):** on a card (`mister`, a build of this tree's RTL, RBF sha256 46b9af69...) and on
the Xe10, from `th05_music.key`, both played track 1, No.2, No.3, No.4 and back to the title with no frozen level.
Per segment the card's level was the Xe10's +0.8 dB, the 100 ms level envelopes correlated 0.95-0.99 and the 3-10
kHz band (the PCM drums) 0.96-1.00; drum hits per segment were 117/123, 61/63, 58/59 and 49/45 (card/Xe10); the
track changes' onsets agreed within one video frame (0, -16, -16 ms). KEYSCR logged `calls_02` 11384
on the card and 11202 on the Xe10, and `table_writes` 29 on both. The wedge did not reproduce on that run, so a game
run does not close this item: the recovery path needs its bench.

**Done when:** the three state registers keep their encoding, the bridge's and the drain's waits are bounded, and
`tb_pc9821_pcm86_recover` fails first and then passes, with a case that drops a response while the FIFO runs dry
with play on (PCMTRK's EMPTY and TRKDRY edges) and recovers to the next written frame.
