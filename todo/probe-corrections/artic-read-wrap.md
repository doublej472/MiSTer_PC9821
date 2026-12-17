# `artic_read` double-counts a low-word wrap in seven probes.

- Status: **WORK**
- Theme: probe-corrections

The ARTIC is read as a low word and a high byte. In earlier binaries of `probe2`, `idelat`,
`ideprobe`, `pegcwatch`, `ioprobe`, `gfxbenc2` and `grcgpace` the fix-up added the carry twice when
the low word wrapped between the two reads, a 65536-tick (about 213 ms) jump. All seven helpers now
re-read coherently. What is left is the captures taken with the earlier binaries:
only `idelat_decode.py` flags a 65536-tick outlier, and the other probes' committed captures have not
been checked for a window that reads 213 ms long.
**Done when:** the other six probes' decoders flag 65536-tick outliers in every committed capture,
each found one named in its item or dropped from the claim it fed.
