# Audio probes: same-binary core runs and the ADPCM-B method redesigns.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The audio probes were rebuilt (`tools/hwprobe/adpcmb`, `adpcmb2`, `rhyen`, `mputest`,
`pcm86ovf`), so the committed core captures are no longer same-binary with the Xe10's. Owed:
core runs of the current ADPCMB, ADPCMB2, RHYEN, MPUTEST and PCMOVF binaries, committed under
`docs/probes/core/`; a redesigned ADPCMB2 timing method (a bare OUT and a tight poll, so the
read latency after a write or a flag reset is not the probe's own overhead) and an ADPCMB v2
that separates `g_xw`, `g_keyc` and `l_store`; and a RHYEN row that parks a readable register
before the rhythm writes. **Done when:** the core runs are committed and compared with the Xe10
rows by their decoders, and the redesigned probes have run on the core, then the Xe10, with both
captures committed.
