# `ioprobe` and `idelat` do not log the PIT channel-0 mode.

- Status: **WORK**
- Theme: probe-corrections

On the Xe10 channel 0 runs free when a probe starts and counts by one (divisors FFE3-FFFF, 8 PIT counts per
ARTIC tick). In mode 3 it would count by two. `ioprobe` and `idelat` do not print the mode, so a capture
cannot say which applies to its PIT column. The other probes are fixed.

**Done when:** both print channel 0's read-back status beside the divisor in SETUP, and their decoders check
the PIT:ARTIC ratio against it, with a selftest row for each mode.
