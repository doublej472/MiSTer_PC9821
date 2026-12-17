# jt12 envelope: no held sustain state, and the SL test is >=.

- Status: **UNVERIFIED (INFERRED)**
- Theme: audio

The
vendored EG moves from decay to sustain on `level >= SL` and holds no sustain state
(`src/opna/jt12/hdl/jt12_eg_ctrl.v:102` `eg[9:5] >= sustain ? rate2 : rate1;`, its comment
"equal comparison according to Nuke").
The die model latches the sustain state on equality (YM2608-LLE `fmopna_impl.c:1581`
`chip->eg_slreach = (level >> 4) == (chip->eg_sl[1][1] << 1);`, `:1786-1797`, `:1823`), so an
SL change during decay, or a level stepping over SL, behaves differently. Affected software:
voices that change SL mid-decay; no audible case known. **What would confirm it:** an Xe10
line-out capture of a voice whose SL is raised mid-decay (no capture is needed for the die
rule itself). **Done when:** a fourth EG state lands as a marked `LOCAL FIX` block in
`src/opna` (`docs/dev/opna-vendoring.md`'s list), with a fail-first bench row from the die model,
once a title shows the difference or as part of an envelope accuracy pass.
