# A modified PC-9801-86 (the 86B kit) as an OSD output option: no measurement of a modified board.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The 86B kit (work manual V2, https://drive.google.com/file/d/1zDvl14IFZPH72fvSsDcgbSuLy5UcIQRP/view) aims at a
higher signal level, less noise and a wider frequency range. It bypasses the uPC1406HA volumes (as if fixed at
maximum), removes the XRU4066 switch, moves the SSG supply (pin 28) off the C-bus +5 V, and changes gain
resistors (R84 from 13 to 30 kOhm, among others), op-amps and output capacitors. It publishes no measurements.
The core has no analog noise, so an option could model only the response and the level, and both need numbers.

**Capture:** the XAUD kit (`tools/hwprobe/xe10t/README.md`, "XE10B.COM: the line-out session") on a modified
board and on a stock board (`docs/probes/XAUD-XE10-HF.TXT`, `docs/probes/XAUD-XE10-HEADRM1.TXT`).

**Done when:** a modified board's capture is committed, and either an option reproduces it (a compile-time
filter set and a gain after the one clamp, raised to the maintainer) or the difference is recorded as not
modelled.
