# A deploy gate that catches a load-wedging seed the `pll_hdmi` floor passes.

- Status: **WORK**
- Theme: tooling

The fit-report gate is in place: `fit_metrics.py` records `wedge_class` (`h2f_user0_clk` on GCLK9, `h2f_rst_n`
on GCLK10, `FPGA_CLK2_50` on GCLK11), `seed_sweep.py` never makes such a seed BEST, and `hdmi_gate` refuses it
without `--allow-marginal-hdmi` (`docs/dev/fitting.md`, "The load-wedge class"). Every seed that wedged with a
display connected is in the class, and some in it load clean.

**Open:**

- **The load screen is still a rule a person runs.** Record a passed screen beside the RBF, with the RBF's
  sha256, and make `hdmi_gate` refuse a release deploy without it. Ready now.
- **`tools/mister/mister_load_loop.py --reboot-on-wedge` loses its card lock at the reboot**, so another run
  can take the card in mid-screen. It should take the lock again, waiting for it. Ready now.
- **The class is a signature, not a cause.** Refit a class seed with `h2f_user0_clk` (or `FPGA_CLK2_50`)
  pinned to another GCLK (`set_location_assignment` on `CLKCTRL_G*`) and screen it. If it stops wedging, pin
  it for every seed. If not, capture the vbuf port with SignalTap (write, waitrequest, beats per burst) over
  the first 3 s.
- **The unused DDRAM port's clock.** `z486_mister.sv` drives `DDRAM_CLK` from `clk_sys`, and `sys/sys_top.v`
  passes it to the HPS bridge as `ram1_clk`. Template_MiSTer's template core ties it low. The A/B is one line,
  `assign DDRAM_CLK = 1'b0;`. Its one 6-seed sweep put seeds 4 and 6 in the class, as every
  fit does (`fit_metrics.py`). Those seeds went through the load screen with the others, but no record says
  whether the tie changed a class seed's wedge rate. Open: screen one class seed built with the tie against the
  same seed without it.

Timing analysis does not separate the wedging seeds from the clean ones in nine fitted databases, so there is
no upstream report. One wedge outside the class came from a debug build loaded with no HDMI sink (GCLK11,
GCLK13, GCLK10); a screen of that placement with the sink connected would separate the two causes.

**Done when:** a passed screen is recorded and checked, the lock is taken again after a reboot, and the
pinned-clock experiment has removed the class or shown it is a proxy.
