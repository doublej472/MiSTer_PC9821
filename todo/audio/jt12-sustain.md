# jt12 envelope: no held sustain state, and the SL test is >=.

- Status: **UNVERIFIED (INFERRED)**
- Theme: audio

The vendored envelope goes from decay to sustain whenever `level >= SL` (`src/opna/jt12/hdl/jt12_eg_ctrl.v`)
and holds no sustain state. The die latches the state when the level equals SL (YM2608-LLE
`fmopna_impl.c:1581`, `:1786-1797`, `:1823`). An SL change during decay, or a level that steps over SL,
therefore sounds different. Also, the die mutes an SSG-EG operator in release as soon as its level reaches 512
(`chip->eg_off`); jt12 fades it from there, 48 dB down. Affected: voices that change SL mid-decay; no audible
case known.

**What would confirm it:** an Xe10 line-out capture of a voice whose SL is raised mid-decay. The die rule
itself needs no capture.

**Done when:** a fourth envelope state and the release mute land as marked `LOCAL FIX` blocks
(`docs/dev/opna-vendoring.md`) with a fail-first bench row from the die model, once a title shows the
difference or as part of an envelope accuracy pass.
