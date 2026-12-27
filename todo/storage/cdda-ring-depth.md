# CD-DA ring depth against slow SD-card reads.

- Status: **WORK**
- Theme: storage

A microSD read can take nearly half a second at worst (seen on a card, no capture). The CD-DA ring
(`src/soc/cdda.v`) holds 6144 stereo words, 139 ms. The drive refills one sector when it falls under 5548
words, so the cover at the start of a fetch is at most 126 ms. An empty ring plays silence, and the played
position stands still until data returns: a gap, not a skip. Nothing in the core reports it; the PLAYER record
of the `--dbg-cd` log has no such field. How much of a card stall reaches the ring is unknown.

**Steps:**

1. A `--dbg-cd` instrument: count the 44.1 kHz ticks with an empty ring in `DA_PLAY` with data left, keep the
   longest run and the number of runs, and time `sd_rd[4]` to the first word. Send them in a new record type
   (`LEN` in `tools/debug/decode_cdlog.py`, its selftest, `tools/check/check_dbglog_contract.py`).
2. Play a long CD-DA track from a slow microSD on a card and keep the log.
3. If a run is not zero, raise a deeper ring as a trade: 0.5 s needs about 22.1k words plus 596, so 24576
   words in 12 banks (about 84 M10K against 21), with `RING_WORDS` and `read_bank_q` widened. A smaller ring
   is refused (T79).

**Done when:** the instrument has a fail-first bench (a writer stopped for N sectors gives the computed run
and count), the card run is recorded, and the ring is either left as it is on that evidence or raised as a
trade.
