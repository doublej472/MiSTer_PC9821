# CD-DA ring depth against slow SD-card reads.

- Status: **WORK**
- Theme: storage

A microSD read can take nearly half
a second in the worst cases (observed on a card), and the CD-DA ring has to ride that out (so
trade T79, a smaller ring, is refused). Now: `cdda` (`src/soc/cdda.v`,
`module cdda #(parameter CLK_AUDIO_RATE, parameter RING_WORDS = 6144)`) holds 6144 stereo words
(139 ms, 10.4 sectors; ao486's ring was 2048). The drive asks for data from the ring's fill
level: `CDDA_REQ <= (filled_cnt <= REQ1_MAX)` with `REQ1_MAX = BUFFER_SIZE - SECTOR_SIZE - 8`
(5548 words), and `CDDA_REQ4` at `REQ4_MAX` (3784). `pc9821_atapi` issues a fetch in `E_IDLE` on
`AUDIO_EN && daflag == DA_PLAY && ... cdda_req && dalength != 20'd0`
(`e_nsec <= fetch4 ? 3'd4 : 3'd1`), so in steady state it refills one sector as soon as the ring
drops under 5548 words: the cover when a fetch starts is at most 5548 words = 126 ms at 44100 Hz
(about 9.4 sectors), not the full 139 ms, and a fetch that starts late (the engine busy with a
data read or a header fetch) has less. When the ring is empty at a 44.1 kHz tick the drain sends
silence (`if(filled_cnt == 0) begin audio_l <= 0; audio_r <= 0;`), and `CDDA_PLAYED` pulses only
per 588 words really taken out, so the drive's played position (`daplaypos`, the SUB-CHANNEL
position and the end of the track) stalls while the ring is dry and resumes when data returns: a
dropout is a gap of silence, not a skip, and time stands still with it. The core has no underrun
indicator today: the `--dbg-cd` log's PLAYER record (type 11, `decode_cdlog.py`) carries status,
position, remaining length, engine-idle and `cdda_req`, and nothing says the ring ran dry. Not
established: how long a stall can reach the ring (the SD request goes out through `sd_rd[4]`,
and the framework's HPS-side reader, which is not in this tree, may or may not buffer ahead);
the worst stall is the "nearly half a second" above, which has no capture behind it.
**Instrument to add (a `--dbg-cd` build option):** in `cdda.v`, count the 44.1 kHz ticks where
`filled_cnt == 0` while the drive is in `DA_PLAY` with data left (not at the end of the track),
keep the longest run of consecutive ones (in ticks) and the number of runs, and carry them in a
new record type of the `--dbg-cd` log (add its length to `LEN` in `tools/debug/decode_cdlog.py` and to
its `--selftest`, and keep `tools/check/check_dbglog_contract.py` green); report the time from
`sd_rd[4]` to the first word of that fetch as well, which separates the card's read latency from
the ring. **Done when:** (1) the instrument is in with a fail-first bench (a `cdda` bench that
stops the writer for N sectors' time and expects the run length and count the arithmetic of the
44100 Hz tick gives, failing on a build without the counter) and its decoder selftest; (2) a
play of a long CD-DA track on a card with a slow microSD records the worst stall and the
underrun count, kept with the capture; and (3) either the longest dry run is zero over the whole
track and the ring is left as is, or a deeper ring is raised as a trade with its fit numbers: a
ring that covers 0.5 s needs about 22.1k words plus 596 for the refill threshold, so 24576 words
(12 banks, about 84 M10K at 7 a bank against 21 today, roughly 4x), which also needs
`RING_WORDS` and `read_bank_q` (2 bits, guard 4096..8192) widened.
