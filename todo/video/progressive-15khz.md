# The 15 kHz output's 240p frames on a CRT.

- Status: **CAPTURE-PENDING**
- Theme: video

`Analog video` = `Progressive 15kHz` sends the even lines of the 24 kHz picture as 278-line frames.
`15kHz` sends those frames while the guest shows 200-line graphics and 480i otherwise
(`docs/dev/video-clock.md`, `tb_pc9821_tv15k_video`). Simulation and the ring proof cover the timing and the
switch. No monitor has shown 240p yet.

**Done when:** a game with 200-line graphics is steady on a 15 kHz CRT in both settings, with the picture
where 480i puts it; the set keeps sync while `15kHz` switches between 240p and 480i (a game that changes
between 200-line graphics and a text or 400-line screen); HDMI shows the full picture at the usual shape in
both; and `docs/user/options.md` drops its "not yet checked" note.
