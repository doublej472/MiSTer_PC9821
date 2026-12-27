# OPNA -86 0x108 read order against later writes.

- Status: **WORK**
- Theme: audio

A 0x108 read answers at once, and its ADPCM-B memory cycle is presented after the write queue drains
(`pc9821_opna.sv`, `rr_cnt`, `rr_fire`). A 0x18C or 0x18E write made after the read can reach the unit first.
No software is known to depend on the order.

**Option:** a marker per queue entry keeps the read's place, at an area cost the maintainer decides
(`docs/dev/trade-candidates.md`).

**Done when:** a fail-first bench (a 0x108 read, then 0x18C/0x18E writes, with earlier writes still queued)
shows the order, and the maintainer takes the marker or accepts the order.
