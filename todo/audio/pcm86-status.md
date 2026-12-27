# 86-PCM: the FIFO wrap at empty, the status read lag, the odd byte past full.

- Status: **VERIFIED (HW)**
- Theme: audio

(c) is measured and the core differs; (a) needs the core's capture; (b) needs a new Xe10 capture. NP2kai and MAME
model none of them.

**(c) The wrap at empty.** On the Xe10 a FIFO that reaches empty while playing often does not stop. Its count passes
zero, 0xA466 bits 7 and 5 set again, and the board plays its 32 KiB RAM on in laps of 65536 bytes (the last 32 KiB
twice per lap) until a later lap stops by chance. The core always stops.

- At the end of data (`snd86 pcmdrain`, logs before 0da4f4c01): 9 of 19 drains of 16-bit stereo at rate 0 took
  exactly 1, 2 or 3 more laps (`docs/probes/LNX-XE10-SND-REFA466-decode.txt`, CAL, HEADRM, REFPAN `WRAP` lines;
  the first CAL capture, `git show a04961784:docs/probes/LNX-XE10-SND-CAL.TXT` L0101 `ext` 928 ms against
  186 ms), or more than 5 (the TIMEOUT rows); 1 of 6
  at rate 2; 0 of 2 in 16-bit mono at rate 0. The 29104-byte markers (16-bit stereo, rate 2) wrapped in 36 of 141
  (`empty_us` 1073336 and 1816567 against 330135). The replay is the RAM in order: the 1000 Hz phase jumps by
  0.23 cycle every 185.8 ms after the data's end. With the tool stopping each wrap (0da4f4c01), 25 of 34 drains
  in CAL and 12 of 16 in REFA466 wrapped (`docs/probes/LNX-XE10-SND-CAL.TXT`, `LNX-XE10-SND-REFA466.TXT`
  `pcmdrain wrap` lines).
- At a start on an empty FIFO (`docs/probes/LNX-XE10-SND-PCMST-decode.txt` ES): every trial wrapped in E0 and B0
  at rate 0 (16 each, and 8 each with 1, 2 or 3 bytes first) and in E0 at rate 6 (12); 7 of 16 in B0 at rate 6.
  The sample-clock bit before the start does not predict it, nor does the start's place after a bit-0 edge
  (SWEEP, 19 of 19). Earlier DOS trials wrapped in 1 of 3 (`docs/probes/XUNI-XE10-PCMST.TXT` ES).
- It does not depend on the 0xA466 volume, the sample values or the time since the run's start.
- After a wrap 0xA466 bit 5 stays set until a FIFO reset (every wrapped drain reads 60/61/20/21, every clean one
  40/41).
- PCMTRK (batch XL1, `docs/probes/LNX-XE10-SND-PCMTRK-decode.txt` `WRAP` and `pcmdrain` lines; 16-bit stereo,
  rate 2): 4 of 5 drains at the end of data wrapped (all but HOLD, which had stopped and resumed); every FIFO left
  empty with play on wrapped (EMPTY0, EMPTY20, EMPTY200 read 20 or 21 after the empty edge; TRKDRY never read
  empty in 1 s). A FIFO reset written with play on (RSTPLAY, 0xA468 <- A8 then A0) read 21 at once, and the next
  drain timed out on a wrap. The core's run wrapped in none.

The core needs a rule for when a lap stops. A fixed rule (one lap at an empty start, none at a drain's end) matches
the ES rows but not the drains. Affected: a driver that lets the FIFO run dry with playback on hears up to 1.5 s of
stale data; one that stops playback at its last interrupt does not.

**Owner (2026-12-21):** (c) stays unmodelled and listed in `docs/dev/known-differences.md`. No capture gives a
rule for when a lap stops, and a wrap only replays stale data. Reopen it if a title depends on the wrap.

**(a) Status read lag.** After the n-th 0xA46C write, in E0 (`docs/probes/XUNI-XE10-PCMST.TXT`, LATG;
`docs/probes/XUNI-XE10-decode.txt`): the full bit (n = 32768) and bit 5 (n = 32769) settle within 0-180 ns,
the not-empty change (n = 1) within 180-420 ns; in B0 the full bit settles within 420-600 ns. The core holds
each flag inside its window (`LAG_*` in `pc9821_pcm86.sv`, `tb_pc9821_pcm86_status_lag`). The committed core run
is of a build without the lags. The empty bit counts sample words, as the Xe10's FILLF rows show
(`tb_pc9821_pcm86`).

**(b) Odd byte past full.** In 16-bit stereo, a trailing odd byte past full is counted but seems not to reach
the RAM. The core plays RING32K+X (every byte stored, the leftover played as one frame). Its fit against the
models that leave a trailing odd byte unstored (`docs/probes/XAUTO2-XE10-PCMAUD-ring.txt`, rep 1; rep 2 the same):

| d | RING32K-PAIR+X | RING32K+X (the core) | best |
|---|---|---|---|
| 1 | 3.31 | 4.81 | RING32K-PAIR+X |
| 2 | 3.31 | 3.31 | tie |
| 3 | 3.31 | 4.91 | RING32K-PAIR+X; RING32K+X is behind every model but OVERWRITE-OLDEST |
| 5 | 3.34 | 3.58 | RING32K-PAIR and RING32K-PAIR+X |

Even d of 4 and more fits RING32K. So the captures favour RING32K-PAIR+X at every odd d; the core keeps
RING32K+X until a capture that does not rest on these fits settles whether the odd byte reaches the RAM. The Linux ODD rows do not decide it: they mark stale and new bytes
by a DC level (40 against C0), and the HDMI capture path is AC-coupled, so every row decodes as steps near 0
(`docs/probes/LNX-XE10-SND-PCMST-decode.txt` ODD).

PCMODD (batch XL1, `docs/probes/LNX-XE10-SND-PCMODD.TXT`, `-decode.txt`) settles the status side, now in the core
(`tb_pc9821_pcm86_overflow_align`): in 16-bit stereo 0xA466 counts words, so a lone byte past full leaves bit 7 set
and bit 5 clear (FULLD_D1 `80 80 81 80`) and the next sets bit 5 (FULLD_D2 `80 81 21 20`); 5, 7, 9 and 11 bytes,
and 2, 3 or 5 past a full wrap, all drain to empty (ODD_B0, FULLD), where the core waited for a 4th byte and never
read empty. The leftover plays as one frame from the ring. Still open: whether the odd byte reaches
the RAM. The recording does not decide it: the E0 rows decode flat on the Xe10 (no step above 0.15 of the span,
where the core's show the square at +-0.2), and the B0 rows show steps of +-0.16 lasting 0.5-0.9 ms at k = 7, 9
and 11 only, which neither model predicts. Also unmeasured on the Xe10: 8-bit stereo (`0xA46A = 0xF0`,
`nbytes = 2`) with a 1-byte tail — `buf_empty` clears at `count == 1` (`FILLF`), while `D_IDLE` drains only
at `count >= 2`; confirm on the Xe10 whether `0xF0` drains a lone byte to empty as `0xB0` does.

**The interrupt at threshold - 1.** A start with 127 bytes under a threshold of 128 reads 0xA468 bit 4 set in the
first trace round after the start write, before the first sample-clock edge (PCMST THR `bit4_at_us=0.0`, rates 7
and 6).

**Xe10 test:** for (b)'s RAM question, a row where position d - 1 plays inside a long tone rather than as a short
step: 16-bit stereo filled to full with a 1 kHz square, d = 1, 3, 5 bytes past full that would invert one sample,
played at rate 0 so the frame is one of many in an audible lap, compared by subtraction against d = 0.

**Xe10 run:** PCMODD (part b) and PCMTRK's RSTPLAY and EMPTY cases (part c) ran in batch XL1; the row above is not
written.

**Done when:** (c) is settled (unmodelled, above); (a) the core's LATG rows read the Xe10's counts; (b) the odd
byte's RAM is captured and followed with fail-first rows (`tb_pc9821_pcm86_overflow_align` for d = 1, 3, 5); and
`docs/dev/known-differences.md` drops what is fixed.
