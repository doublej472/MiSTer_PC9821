# `--no-alsa` fails in the fitter on a missing `spi_sck` clock.

- Status: **WORK**
- Theme: tooling

A `build_profile.py base --no-alsa` build stops in the fitter with `PC9821: video clock group
member spi_sck: expected exactly 1 clock`: without the framework's HPS audio input the SPI clock
does not exist, and the generated SDC still lists it. The sweep then reports the failure as a
Quartus flake and retries it. **Done when:** `--no-alsa` fits (the SDC's clock group leaves
`spi_sck` out when `alsa_en` is off, held by `build_profile.py --selftest`), and a repeatable
Quartus error (a constraint error, too many LABs) ends a sweep's seed instead of being retried.
