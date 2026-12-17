# The 15 kHz interlaced picture's position on a CRT.

- Status: **WORK**
- Theme: video

OSD `Analog video`
= `Interlaced 15kHz` (`pc9821_interlacer`, [`docs/dev/video-clock.md`](../../docs/dev/video-clock.md#the-15-khz-interlaced-output))
works on real 15 kHz RGB CRTs: they hold sync and show the interlaced 640x400 picture
(`tb_pc9821_tv15k_video` holds the timing: 15.714 kHz lines, 56.42 Hz fields, 557-line frames,
VSYNC half a line apart in alternate fields). Those monitors show the whole overscan area, so the
picture's position in the frame decides whether its edges sit inside a TV's safe area: the
picture may need to move (its horizontal and vertical start in the 15 kHz frame) so that no edge
of the 640x400 area falls outside the part a consumer TV shows. S-Video and composite through the
MiSTer YC board (`vga_mode=svideo` and `vga_mode=cvbs`, `composite_sync=1`) work on a TV.
**Done when:** the picture's position in the 15 kHz frame is set so its 640x400 area sits inside
the safe area with black bands around it (a bench row in `tb_pc9821_tv15k_video` holds the new
first active line and pixel), it is checked on a 15 kHz set that shows the overscan and on one
that crops it, and the result goes into `docs/user/options.md`.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- hobbyist page or inference, https://www.vogons.org/viewtopic.php?p=1006215: No technical source found for a 15 kHz interlaced PC-98 drawing.
