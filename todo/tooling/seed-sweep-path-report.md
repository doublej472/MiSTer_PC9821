# Seed sweeps keep no slowest-path report per seed.

- Status: **WORK**
- Theme: tooling

`tools/fit/seed_sweep.py` `_fit_seed` copies `output_files/` (the `.sta.rpt` and summaries) and then removes the
build tree (`shutil.rmtree(tree, ignore_errors=True)`), Quartus database included. No report of each clock's
slowest paths is written first, so a sweep cannot later say which paths set `clk_sys` or `pll_hdmi` on each seed,
or whether a change moved them; that needs a new fit.

**Done when:** each seed writes a slowest-path report (the worst paths of `clk_sys`, `pll_hdmi` and the SDRAM I/O,
with their endpoints) into its seed directory before the tree is removed, `--report` can list a seed's paths,
and the script's `--selftest` checks that the file is kept.
