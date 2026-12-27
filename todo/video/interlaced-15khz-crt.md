# The 15 kHz interlaced picture's position on a CRT.

- Status: **WORK**
- Theme: video

`Analog video` = `15kHz` (480i) works on 15 kHz RGB monitors, and S-Video and composite through the MiSTer
YC board work on a TV (`docs/dev/video-clock.md`; `tb_pc9821_tv15k_video`: 15.714 kHz lines, 56.42 Hz fields,
557-line frames). Those monitors show the whole overscan area. A consumer TV crops it, so the 640x400 picture
may need to move to keep its edges visible.


Two more checks for the same sets, both following from the 56.42 Hz fields (one per guest frame, with no
frame-rate conversion):

- **Height.** A set whose vertical ramp keeps its slope, not its height, scans a 56.42 Hz field 6.2 % taller
  than a 59.94 Hz one (59.94 / 56.42), which pushes more of the picture into the overscan.
- **Interlace lock.** The composite sync has no equalizing pulses. `sys/sys_top.v` makes it as
  `assign csync = (csync_vs ^ csync_hs);`, which serrates HSYNC during VSYNC. Check on a TV that the two fields
  stay half a line apart and do not pair.

**Done when:** the picture sits inside the safe area with black bands around it, with its first active line
and pixel in `tb_pc9821_tv15k_video`; it is checked on a 15 kHz set that shows the overscan and on one that
crops it; and `docs/user/options.md` says so.
