# Core-side probe runs owed on a current core.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Several probes have a
committed Xe10 capture but no run of the current binary on a current core, so the comparison the
probe exists for is not made: DMAK (af8ac48f), CRT24K (d8590db6), MPUTEST `/RAW` and `/BYTES`,
IDEPROBE, IDELAT, RISKY `/461`, XE10T `/FDC2`, XE10U `/OPNA3 /SWEEP` and `/SWEEP /NOBUSY`
(3574a34e), GDCFIG with GVDUMP, and SPEED on the current z486 (the core's
`KIT2-CORE-SPEED.TXT` and the `docs/dev/dhrystone-numbers.md` hardware table were taken with an earlier
z486 core). (ADPCMB, ADPCMB2, RHYEN, MPUTEST, PCMOVF: `todo/capture-pending/audio-probe-core-runs.md`;
CPUSUITE: `todo/capture-pending/cpusuite-triage.md`; PEGCW under DOOM: `todo/capture-pending/pegc-txt-recapture.md`; TXTMODE `/D`: `todo/video/txtmode-d-current.md`.) No Xe10 is needed.
**Done when:** each run is committed under `docs/probes/core/` and compared with the Xe10 rows
by its decoder, a difference raised as its own item.
