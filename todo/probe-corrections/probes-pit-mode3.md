# Probes that assume PIT mode 3 or the IBM PC tick word.

- Status: **WORK**
- Theme: probe-corrections

Some probes took channel 0 for the BIOS's mode 3. On the Xe10 it runs free when they start (measured
divisors FFE3-FFFF, 8 PIT counts per ARTIC tick, a count by one). `ideprobe` now halves its PIT
differences only when the read-back status says mode 3, `irqwd` prints the mode it found, what it
wrote and that the reload cannot be read back, `idelat_decode.py` and `ioprobe_decode.py` take the
strap from the run's own PIT:ARTIC ratio, and the `bio=` field of `pcmvol`, `rhyen` and `sndtest` is
documented as the IBM PC tick word that never moves here. Left: `ioprobe` and `idelat` still log no
channel-0 mode, so a capture cannot say whether its PIT column counts by one or by two.
**Done when:** `ioprobe` and `idelat` print channel 0's read-back status beside the divisor in SETUP
and their decoders check the ratio against it, with a selftest row for each mode.
