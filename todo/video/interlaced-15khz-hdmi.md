# A separate HDMI stream for the `Interlaced 15kHz` setting (a Template_MiSTer change).

- Status: **WORK**
- Theme: video

In `Interlaced 15kHz` the scaler gets the same interlaced fields as the analog port, so ascal
weaves fields from two different machine frames and moving pictures comb on HDMI (the known
issue in [`docs/user/troubleshooting.md`](../../docs/user/troubleshooting.md#known-issues)). The
scaler's pixel enable is the analog stream's (`sys/sys_top.v:1722` `assign ce_hpix  = vga_ce_sl;`),
so with `sys/` unchanged it cannot take a different picture from the analog port, except through
`MISTER_FB`. The route: a `sys_top` input behind a macro that gives the scaler its own
progressive stream (the core's 640x400 picture before the interlacer) while the analog pins keep
the interlaced one, with the gamma read either time-shared or duplicated. About 30 registers in
`sys/`. `sys/` is byte-identical to Template_MiSTer, so this is an upstream pull request first.
**Done when:** the change is proposed upstream to Template_MiSTer, and, once it is merged there and
`sys/` is synced to it, the core feeds the scaler the progressive stream in `Interlaced 15kHz`, a
bench shows the scaler's frame equals the `Native 24kHz` one, the known issue is removed, and the
owner has checked a moving picture on HDMI with the analog output on a 15 kHz set.
