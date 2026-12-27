# Merge the D2 ATAPI changes (`lane/xe10-d2-apply`) once the matched sweep passes.

- Status: **DECISION (OWNER)**
- Theme: storage

`lane/xe10-d2-apply` (head bc9679952) follows the Xe10's
CDU76E-NE from batch D2 (`CDPROBE-XE10-AUDIO.TXT` on that branch): READ CAPACITY, the PLAY range, READ
SUB-CHANNEL 02h/03h and MODE SELECT in `pc9821_atapi.sv`, with `tb_pc9821_atapi` and `tb_pc9821_atapi_msf`
cases. It closes `atapi-msf-binary-wrap` and `atapi-play-audio-lba-alias`, narrows
`todo/storage/atapi-mode-select.md`, `todo/storage/atapi-subchannel.md` and `todo/storage/cdrom-unverified.md`
(e), and adds `atapi-xe10-leftovers` for the answers it does not follow. Its Known-issues line says a CD audio
volume set by software is kept but does not change the level.

**Matched sweep, measured** (seeds 2-7 of `base`, the branch rebased to bc9679952 against pc9821 bb5d34946,
interleaved): it fails the rule of `docs/dev/fitting.md`. `pll_hdmi` mean -0.463 against -0.163 ns (0.30 ns worse,
past 0.2), seeds at the floor 2 of 6 against 5, deployable 1 against 3; worst `pll_hdmi` -0.748 against -0.597;
`clk_sys` within noise. Area: map ALMs +130, fitted +281 +/- 84, nearly all `g_cdrom.atapi` (+243 map ALUTs);
total 98.8-99.0 % against 98.0-98.5 %. Of the ATAPI cost, the MODE SELECT walker and volume store are about 114
ALUTs, the READ SUB-CHANNEL 02h/03h reply about 38, the PLAY MSF lead-out check about 33.

**Options:**

- **(a)** Accept the trade: one deployable seed of six.
- **(b)** Cut ATAPI area and sweep again. Dropping the volume store also drops page 0x0E persistence, which the
  capture shows.
- **(c)** Split the lane: merge READ CAPACITY, the PLAY range and sub-channel 02h/03h after their own matched
  sweep, and hold MODE SELECT data-out until area is freed elsewhere.

**Done when:** the sweep meets the rule of `docs/dev/fitting.md` ("Judge a change on 6 seeds per side") and the
lane merges with its benches passing; or, if it fails the rule, the area or margin it costs goes to the owner as a
row of `docs/dev/trade-candidates.md` and this item records the decision.
