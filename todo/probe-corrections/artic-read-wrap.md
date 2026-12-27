# Captures taken with the double-counted ARTIC wrap are not flagged.

- Status: **WORK**
- Theme: probe-corrections

Earlier binaries of `probe2`, `idelat`, `ideprobe`, `pegcwatch`, `ioprobe`, `gfxbenc2` and `grcgpace` counted
a low-word carry of the ARTIC twice, so a window could read 65536 ticks (about 213 ms) too long. The probes
are fixed. Their committed captures are not checked: only `idelat_decode.py` flags such an outlier.

**Done when:** the decoders of the other six flag 65536-tick outliers, and each one found in a committed
capture is named in its item or removed from the claim it fed.
