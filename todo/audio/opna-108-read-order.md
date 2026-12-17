# OPNA -86 0x108 read order against later writes.

- Status: **WORK**
- Theme: audio

On the -86 a 0x108 read answers
at its strobe and its ADPCM-B memory cycle is counted (`pc9821_opna.sv` `rr_cnt`) and presented
once the write queue ahead has drained (`rr_fire`); a 0x18C/0x18E write made after the read but
queued before the count is presented can then reach the unit first, so the read's memory cycle
can follow a later write. No software is known to depend on it. A per-entry marker in the write
queue (the read's place among the queued writes) keeps the order, at an area cost the owner
decides (`docs/dev/trade-candidates.md`). **Done when:** a fail-first bench (a 0x108 read, then
0x18C/0x18E writes, while the queue holds earlier writes) shows the order, and the owner takes
the marker or records the order as accepted.
