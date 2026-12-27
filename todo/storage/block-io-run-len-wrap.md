# pc9821_block_io run_len wraps at 256 sequential requests.

- Status: **WORK**
- Theme: storage

`run_len` in `pc9821_block_io` is 8 bits: the 256th sequential windowed request restarts the run,
so one request in 256 loses its burst. Performance only; sector data is unaffected. Reachable in
any long sequential read through a window.

**Done when:** `run_len` saturates (or is widened) and a bench issues more than 256 sequential
requests and checks the burst length of the 257th matches the 255th.
