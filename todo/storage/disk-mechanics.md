# Disk mechanics: floppy rotation and seek time, hard-disk seek and per-sector time.

- Status: **WORK**
- Theme: storage

The core's disks are faster than the machine's:

| | Xe10 | core |
|---|---|---|
| floppy seek, track 0 to 40 | 164.8 ms ((16 - SRT) ms a track, `docs/probes/XAUTO-XE10-FDW.TXT:41`) | 172 us |
| floppy READ DATA, one sector | 166.73 ms | 1.07 ms |
| IDE, per sector | 143.2 us (`docs/probes/IDELAT-clean.TXT`) | 97.5 us (T20) |

Loaders and protections that time a turn, or count sector IDs per turn, see the difference. The aim is a model
of the mechanism, not fixed delays: a floppy at 360 rpm whose angle decides when each ID and data field
passes, step time from SRT and head settle; and possibly a hard disk with seek and rotation. `lane/disk-mech`
holds an earlier floppy model, deferred for its area. The disks are to follow the Xe10's rows, erring faster,
after this release, under a device-timing option to be added (T117, and question 3 of
`todo/owner-decisions/trade-rows-raised.md`); until then they keep their current timing in both modes. The
model's area is the trade, built by default.

**Done when:** a design note fixes what each model holds and which captured rows calibrate it; the floppy
model is in with fail-first benches from the FDW and RWIPE captures; and the hard-disk part is built against
IDELAT or recorded as a trade.
