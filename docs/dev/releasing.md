# Releasing

The public repository's `main` holds one squashed commit per release. The development branch and its history
are never pushed there.

## A release candidate passes, on its exact tree and bitstream

1. **The full [gate](gates.md).**
2. **A 6-seed sweep.** The chosen seed clears the `pll_hdmi` floor and the SDRAM I/O gate (`--min-sdram-io`,
   [`sdram-margin.md`](sdram-margin.md)). Run the sweep with `tools/timing/census.tcl` as
   `QUARTUS_POST_STA_TCL`. The chosen seed also passes `tools/fit/check_cdc_fit.py --fit` and
   `tools/fit/check_sdc_exceptions.py --fit`.
3. **The 10-load screen and the scripted regression, on every test card.** Include the `boot-loop` item
   (`--boot-count 6` or more, counting the boot after the load) and the `speeds` item (a boot and a measured
   speed at CPU Speed 33, 25 and 16 MHz). The run exits 0 with no requested item skipped.
4. **A sample of the game list, checked by eye:** hard-disk, CD and floppy titles, mouse-driven and CD-audio
   ones, and Windows 95. Keep screenshots for every title ([game sets](mister-testing.md#game-test-sets)).
   On a release candidate, `tools/mister/gallery_diff.py` finds gallery titles whose picture changed between runs.

## Before the push

- README names no games. `tools/check/check_release_hygiene.py` passes: no machine names or private paths.
- The maintainer reviews the squashed commit.
- A CPU fork commit is pushed to the fork only after a hardware run of a core that vendors it.

## After the GitHub release

Update the [update database](https://github.com/doublej472/PC9821_DB_MiSTer). In its `external_files.csv`,
the core's line becomes `_Computer/PC9821Z486_<YYYYMMDD>.rbf` with the new asset's URL, size and MD5; no other
line changes. A push to its `main` rebuilds `db.json.zip`, and an `update` run on a card then installs the core.
