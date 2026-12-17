# 86-PCM: the status read lag, the odd byte past full, a start on an empty FIFO, bit 5.

- Status: **VERIFIED (HW)**
- Theme: audio

VERIFIED (HW) for (a); CAPTURE-PENDING for (b) and (c). The FIFO past full, the 0xA466 bits and
the 0xA468 bit-4 latch follow the Xe10 (`docs/probes/XAUTO2-XE10-PCMOVF.TXT`,
`docs/probes/XAUTO2-XE10-PCMAUD-ring.txt`; `tb_pc9821_pcm86_ovf_ring`,
`tb_pc9821_pcm86_overflow_align`). Three parts are open, each seen only by software that ignores
the FIFO's status (`docs/dev/known-differences.md` lists (b) and (c) meanwhile),
and each closes on its own. Software affected: none known. NP2kai (`cbus/pcm86io.c:155-218`,
`pcm86_ia466` :220-271) and MAME (`pc9801_86.cpp:262-272`) model none of them: their 0xA466 is
immediate, their count saturates or never wraps. (Part (d), what clears 0xA466 bit 5, is settled:
only a FIFO reset does, as in the core; `docs/probes/XUNI-XE10-PCMST.TXT` B5.)

(a) **Status read lag.** LATG (`docs/probes/XUNI-XE10-PCMST.TXT`, decoded in
`docs/probes/XUNI-XE10-decode.txt` PCMST; a read g after the n-th 0xA46C write, 8 trials each)
puts the settling of the full bit (n=32768) and bit 5 (n=32769) in E0 between 0 and 180 ns, at
rate 0 and 6 alike, of the not-empty change (n=1) between 180 and 420 ns, and of the full bit in B0
between 420 and 600 ns. The core holds each flag for a time inside its window
(`src/pcm86/pc9821_pcm86.sv` `LAG_F1`/`LAG_F2`/`LAG_F4`/`LAG_E`; `tb_pc9821_pcm86_status_lag`).
The 2-byte formats and the empty bit in B0 are not measured (the core uses 300 ns), and the core's
own OUT-to-IN timing places g differently than the Xe10's loop. The committed core run
(`docs/probes/core/XUNI-CORE-6fe99a325s10-PCMST.TXT`) is of a build without the lags.

(b) **Odd byte
past full.** The core stores every byte (`wr_take` advances `wrptr` and `count`,
`pc9821_pcm86_buf` writes each). In 16-bit stereo a trailing odd byte past full is counted (the
stage-1 count) but
does not reach the RAM at the start of playback: `pcm86ovf_audio.py --ring` on
`XAUTO2-XE10-PCMAUD-ring.txt` d = 3 and 5 single out RING32K-PAIR (`M[0:e] + S[e:] + M[0:d]`,
e = 2 floor(d/2); 3.61, 3.34) against RING32K, which the core plays (4.41, 3.46); d = 1 only
excludes RING32K (4.06; RING32K-PAIR ties KEEP-ALL and DROP-NEW at 3.32, the same frames).
The fit is weaker than it reads: the floor is 3.33 (d = 0), every other d reaches 3.32-3.34,
and d = 2 and 3 stay at 3.61 for the best model with the head at the floor, so the excess is in
the body or the tail, where `ring_report`'s window runs past the model's last whole frame (the
cases that leave two stored bytes after the last 4-byte frame); `ring_report` splits head,
body and tail, adds models that play one extra frame from the leftover bytes, prints tied
models as one group; it is to be re-run on the recording before the bench's RING32K-PAIR claim is
taken as settled. Even d fits RING32K (d = 2, 4, 8, 64, 1024). Not captured: whether a pending odd
byte plays stale RAM in normal playback (no overflow), how long it stays pending and what
flushes it (the next byte, time, the read), and the 8-bit formats. (c) **Start on an empty
FIFO.** The core never underflows: the DAC takes a frame only at `count >= nbytes` (`D_IDLE`),
otherwise outputs silence. The Xe10 (IRQX S n=0, 8-bit mono E0, playback started on an empty
FIFO) took 3 ticks to report empty in trials 1 and 2 (`st0=40`) and in trial 3 (`st0=41`, the
sample-clock bit set before the start) played 65536 bytes (`empty=456631` = 65536 x 6.97 ticks;
`irq=171242` = 24576 bytes, the threshold-1 compare on count[14:0] after the count went to
65535): the count underflowed once. The one-in-three and the coincidence with bit 0 = 1 are a
single sample; the same start with data (n=4096..12288) never does it. Also open: whether the IRQ of
a start at n = T-1 counts from the start
write or from the first drain (the core's `start_hit` against the first edge of 0xA466 bit 0);
an Xe10 re-capture of IRQX S at n = T-1 at rate index 7 and 6, several trials (`ES` below), settles it.

**Xe10 test** (extend `tools/hwprobe/pcm86ovf/pcm86ovf.s`; the sections list
is in `tools/hwprobe/README.md` `pcm86ovf`; run first on the core, then the Xe10, the same
binary, raw captures under `docs/probes/`; `pcm86ovf_decode.py` gets a row per new line).
1. `LATG`: built (`PCMOVF /S`) and run on the Xe10; a run on a core with the lags is owed.
2. `FILLF`: for each format 0xA46A = 00..F0 (bits 6:4) the first n (1..8) whose 0xA466 bit 6
   reads 0 with a settled read (g above the window), 3 trials.
3. `ODD` (stage 2, audio; line-out recording as PCMAUD, 8-bit mono left, index 0): reset, write
   4096 bytes of 0x40 and play to empty (stale RAM), reset, write k bytes of 0xC0 (k = 1, 2, 3,
   4, 5, 7), wait w (0, 1 ms, 100 ms, 1 s), start playback; the recording shows for each
   position whether it played 0xC0 (stored) or 0x40 (stale). Repeat in 16-bit stereo (B0) with k
   a multiple of 4 plus 1 and 3. Also a running variant: start playback with 8 bytes in, write
   single bytes 1 ms apart (above the frame period) and see which play.
4. `ES` (after IRQX): the IRQX S n=0 start, 32 trials per rate index 0 and 6 and per format E0
   and B0 (and n = 1, 2, 3 bytes in B0), logging 0xA466 just before the start (bit 0), the ticks
   to empty (3 or 456631) and whether the count wrapped; then the start with a PIT-timed delay
   after the 0xA468 write that sweeps the sample-clock phase. The same section repeats IRQX S
   at n = threshold - 1 at rate indexes 7 and 6, several trials, timing bit 4 against the
   start write and the first 0xA466 bit-0 edge: `IRQX S n=8191 irq=3,3,4` lands at the first
   poll, so the capture cannot tell a flag set at the start write (the core's `start_hit`) from
   one set by the first drain step (plausible).
5. `B5`: built (`PCMOVF /S`) and run on the Xe10; settled.

Meaning: (3) k odd plays 0x40 at k-1 = the board writes RAM in
pairs and holds the odd byte (the core: hold it until the next byte or the flush the delay
column finds, and the DAC reads RAM, not the holding register); all 0xC0 = the odd byte is
stored and only the overflow wrap differs (the core then narrows (b) to the ring's second
pass). (4) wrap on a start with bit 0 = 1 only = a race the core reproduces by letting the
DAC decrement a zero count at the sample tick that follows the start within that phase; no
correlation in 32 trials = random, accepted as final or modelled with the observed rate. The PCMOVF
core capture (`XAUTO2-CORE-PCMOVF-fbd1d1a7-s10.TXT`) is not like-for-like:
PCMOVF builds its format from the as-found 0xA46A (the core booted with 32, the Xe10 with
B0, so the sections ran in 0x62 against 0xE0), and it predates the FIFO rewrite; PCMOVF and
PCMOVF /A run again on a current core with the format pinned, and are committed beside the
Xe10 captures.

**Done when:** (a) the PCMST LATG rows run on a core with the lags read the Xe10's settled counts;
(b) and (c): `FILLF`, `ODD` and `ES` are captured on the Xe10 and the core, and the core follows
each with a fail-first row whose expected values are the capture's: `tb_pc9821_pcm86_overflow_align`
plays RING32K-PAIR for d = 1, 3, 5 (the 2-byte-pair stream above), and a new bench starts an empty
FIFO as the ES capture shows and reaches empty after 65536 bytes (or stays silent in the cases it
does not). The Known-issues line drops what is fixed; any part the owner accepts as unmodelled
stays in Known issues and this item closes.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a
capture or bench backs it):

- emulator/driver source, https://raw.githubusercontent.com/openbsd/src/master/sys/arch/luna88k/cbus/nec86reg.h: The NetBSD driver (written 1996 against real boards) names the bits: status A466 read FULL 0x80, EMPTY 0x40, OVERFLOW 0x20, LRCLK 0x01.
