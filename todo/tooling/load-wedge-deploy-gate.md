# A deploy gate that catches a load-wedging seed the `pll_hdmi` floor passes.

- Status: **WORK**
- Theme: tooling

The fit-report gate is in place: every seed that wedged a board on load has `h2f_user0_clk` on
GCLK9, `h2f_rst_n` on GCLK10 and `FPGA_CLK2_50` on GCLK11, and no load-screened seed with another
assignment wedged; some seeds of the class load clean. `tools/fit/fit_metrics.py` records it as
`wedge_class`, `tools/fit/seed_sweep.py` never makes such a seed BEST, and `hdmi_gate` refuses it
without `--allow-marginal-hdmi` (`docs/dev/fitting.md`, "The load-wedge class", has the counts).

What is still open:

- **The class is a signature, not a cause.** It rests on the fits of one design era. The
  experiment that would make it a cause: refit a class seed with the `h2f_user0_clk` (or
  `FPGA_CLK2_50`) clock control pinned to another GCLK (a qsf `set_location_assignment` on
  `CLKCTRL_G*`) and load-screen it. If the pinned refit stops wedging, pin it in the qsf for every
  seed and keep the class check as the proof the pin held; if it still wedges, the global assignment
  is a proxy and a SignalTap capture of the vbuf port (write, waitrequest and beats per burst over
  the first 3 s of a class seed) is next.
- **`tools/mister/mister_load_loop.py --reboot-on-wedge` loses its lock at the reboot**, so another
  run can take the board mid-screen; the loop should re-take the lock, waiting for it.
- **The load screen is still a rule a person runs.** Record a passed screen beside the RBF (the
  screen's result with the RBF's sha256, as `artifact-timing.json` records the margin) and make
  `hdmi_gate` refuse a release deploy without it.

Within the class, STA does not separate the wedging seeds from the clean ones: re-timing nine
fitted databases gave overlapping setup and hold margins into the port's pins and positive slack on
every `h2f_user0_clk` path. The mechanism is not established as a framework defect, so no upstream
report is filed. One wedge outside the class is on record, from a debug build loaded with no HDMI
sink connected (`h2f_user0_clk` GCLK11, `h2f_rst_n` GCLK13, `FPGA_CLK2_50` GCLK10); a screen of a
seed with that placement and the sink connected would separate the placement from the missing sink.

**Done when:** a passed load screen is recorded beside the RBF and `hdmi_gate` checks it, and the
pinned-clock experiment has either removed the class from every seed or shown it is a proxy.
