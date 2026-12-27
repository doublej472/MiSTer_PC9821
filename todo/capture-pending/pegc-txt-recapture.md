# Re-capture PEGC.TXT with the fixed pegcwatch.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`docs/probes/PEGC.TXT` (a DOOM run) is not valid for its INT 18h counters or its BASE and POST rows: the old
kit addressed the counters through the caller's DS, printed unfilled and stale data, sampled on INT 1Ch, which
is not a periodic tick on the PC-98, and could count an ARTIC wrap twice. The kit is fixed. Its decoder
refuses the engine verdict, since 0xE0104-0xE019F and 0x6A always read 00 on the Xe10. One defect is left: the
HOOK and VEC rows lack the PEGCWATCH marker (`msg_vec`), so the decoder's vector check never runs.

**Done when:** the marker is added, pegcwatch under DOOM is captured on the core and then on the Xe10 with the
same binary, and every claim that cites PEGC.TXT's counters, BASE or POST cites the new files.
