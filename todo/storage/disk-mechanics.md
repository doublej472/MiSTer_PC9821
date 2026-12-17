# Disk mechanics: floppy rotation and seek time, hard-disk seek and per-sector time.

- Status: **WORK**
- Theme: storage

The floppy controller finishes a seek or a sector read in microseconds: a seek from track 0 to
40 takes 164.8 ms on the Xe10 and 172 us on the core, a one-sector READ DATA 166.73 ms and
1.07 ms (`docs/user/troubleshooting.md`, Known issues; the Xe10 steps (16 - SRT) ms per track,
`docs/probes/XAUTO-XE10-FDW.TXT:41`). The IDE disk answers faster than the machine's too: 97.5 us
per sector against 143.2 us (`docs/dev/trade-candidates.md` T20, from `docs/probes/IDELAT-clean.TXT`).
The aim is a model of the mechanism rather than fixed delays: a rotating floppy (360 rpm, the
head's angular position deciding when each sector ID and data field pass, step time from SRT,
head settle) and a hard disk with seek and rotational latency, so loaders and protections that
time a turn or count sector IDs per turn see the machine's figures. Whether the hard-disk model
is wanted at all is a latency trade (T10, T20 and T85 bear on it). **Done when:** a design
note fixes what each model holds (angular position, current cylinder, settle) and which captured
rows calibrate it, the floppy model lands with fail-first benches whose expected times come from
the FDW and RWIPE captures (more rows from the `fdw` probe where a figure is missing), and the
hard-disk part is either built against IDELAT or recorded as a trade.
