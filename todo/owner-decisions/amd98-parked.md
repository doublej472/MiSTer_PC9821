# AMD-98 sound board: parked for area.

- Status: **DECISION (OWNER)**
- Theme: owner-decisions

**Owner question:** when area allows, reopen the AMD-98 with (A) about 300 ALMs freed elsewhere plus the board's
costed cuts, keeping its sound exact; or with (B) the reduced board of about 100 ALMs, whose timer and drums the
guest hears as different; or keep it parked. **Recommended:** keep it parked until an area pass frees about 300
ALMs, then (A). The policy cannot pick: the board is not on the Xe10, and the cost is a feature against area.

The AMD-98 (two AY-3-8910 PSGs, an 8253 timer and four drum voices, after NP2kai `cbus/amd98.c`) is built as a
third Sound board choice on branch `lane/amd98` (commits `c735295dc` and `947d51ad3`, on pc9821 `beca58581`). It
selects through a new 4-bit Sound board field; the old one-bit field is ignored, so a saved choice resets once.

It does not fit. Without it the base profile places at 99.1% of the ALMs, with about 16 M10K blocks free; with
it, placement fails. The board costs 451 ALMs (PSG pair on one engine in block RAM 207, drums 122, timer 84,
glue 38) and about 13 M10K. Sharing the -86 board's SSG, timers or mixer saves little, because the -86 must
stay bit-identical and the sharing multiplexers cost about what they remove. The floor without a change the
guest can hear is about 250-300 ALMs.

**Options when area allows:** (A) free about 300 ALMs elsewhere in the core and take the board's costed cuts:
register RAM with byte enables (about -50), the timer on the PSG clock enable (about -15), drums from SDRAM
through the firmware pack (about -60). (B) A reduced 8253 and lower-precision drums (about 100 ALMs; the guest
can hear the difference).

**Decision (2026-12-19):** parked. The branch is kept as it is.

**Owner (2026-12-22):** stays parked until area opens up.

**Done when:** the owner reopens it, the board places in a six-seed base sweep with the `pll_hdmi` floor met, and
the hardware checklist passes: Dome, Märchen Veil I and II, Zone, Thexder, Highway Star, Relics and Brown's Run
play their music; the -86 and Speak Board are unchanged; the bus mouse still works.
