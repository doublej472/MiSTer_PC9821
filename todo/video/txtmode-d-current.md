# TXTMODE /D on a current core.

- Status: **WORK**
- Theme: video

The TXTMODE comments in the CRTC RTL cite the Xe10
capture (`docs/probes/KIT2-XE10-TXTMODE.TXT`), but no run of the same `TXTMODE.COM` `/D` on a
current core is committed. **Done when:** that binary runs on a current core (P4 near 0x120F1
ticks and P3 near 0x14DE4 on the Xe10), its log is committed under `docs/probes/core/` and
compared with the Xe10 rows, and any row that differs becomes a bench row or an item.
