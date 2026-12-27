# A separate HDMI stream for the `15kHz` setting's 480i (a Template_MiSTer change).

- Status: **WORK**
- Theme: video

In `15kHz`'s 480i the scaler gets the analog port's interlaced fields, so moving pictures comb on HDMI (a
Known issue in `docs/user/troubleshooting.md`). Its pixel enable is the analog stream's (`ce_hpix` in
`sys/sys_top.v`), so with `sys/` unchanged it cannot take another picture, except through `MISTER_FB`. The
route is a `sys_top` input behind a macro that gives the scaler the core's progressive 640x400 picture, with
the gamma read shared or doubled: about 30 registers in `sys/`. The same stream would keep HDMI's picture
whole while the analog port sends 240p. `sys/` is byte-identical to Template_MiSTer,
so this is an upstream pull request first.

**Done when:** the change is proposed upstream; and, once merged and synced, the core feeds the progressive
stream, a bench shows the scaler's frame equals `Native 24kHz`'s, a moving picture is checked by eye on HDMI
with the analog output on a 15 kHz set, and the Known issue is removed.
