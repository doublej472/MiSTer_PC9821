# Core-side probe runs owed on a current core.

- Status: **WORK**
- Theme: capture-pending

These probes have a committed Xe10 capture but no run of the same binary on a current core, so the comparison
they exist for is not made. No Xe10 is needed.

- **Never run on the core:** DMAROUTE, probe2 `/WIPE`, DMAK
  (af8ac48f), IDELAT (it reads bank 1, which needs a hard disk there), MPUTEST `/RAW` and `/BYTES`, XE10U `/OPNA3 /SWEEP` and
  `/SWEEP /NOBUSY` (3574a34e), the XE10A audio rows outside `XAUD-CORE-batch1-*`.
- **Run only on an older build or binary:** RISKY `/461`, XE10T `/FDC2`, and GDCFIG with GVDUMP.
- **TXTMODE `/D`**, whose Xe10 capture the CRTC comments cite (`docs/probes/KIT2-XE10-TXTMODE.TXT`: P4 near
  0x120F1 ticks, P3 near 0x14DE4); `docs/probes/core/KIT2-CORE-TXTMODE.TXT` is from an older build. Note the
  picture of the SSL 0-12 steps too.
- **Rebuilt since the Xe10's capture**, so both sides run again, core first: ADPCMB, ADPCMB2, RHYEN, MPUTEST
  and PCMOVF. Before that, ADPCMB needs rows that separate `g_xw`, `g_keyc` and `l_store`, and RHYEN a row
  that parks a readable register before the rhythm writes. ADPCMB2's timing method is part of
  `todo/audio/adpcmb-data-bus.md`.

Runs with their own item: CPUSUITE (`todo/capture-pending/cpusuite-triage.md`), PEGCW under DOOM
(`todo/capture-pending/pegc-txt-recapture.md`), XE10T `/ALL`
(`todo/capture-pending/xe10t-core-run.md`).

**Done when:** each run is committed under `docs/probes/core/` with its build and OSD settings in that
folder's README, compared with the Xe10's by its decoder, and every difference has an item.
