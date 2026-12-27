# Floppy flux dumps (SCP and others) through fdconv.

- Status: **WORK**
- Theme: storage

The core reads D88, raw sector images and FDI, and `tools/images/fdconv.py` converts the other sector formats
(docs/dev/floppy-formats.md, "What the core reads"). No tool reads a flux dump: SuperCard Pro `.scp`,
HxC `.hfe`, KryoFlux stream files or `.a2r`. Flux dumps are how old disks are preserved, so a user with
one cannot mount it.

**Plan:** an offline reader in `fdconv.py` that decodes each track's flux into MFM and FM sectors (2DD
at 250 kbps, 2HD at 500 kbps; 300 and 360 rpm) and writes D88. It keeps each sector's ID, sector size,
deleted mark and CRC status (D88 `stat`), and sectors whose ID and data disagree. Where revolutions
disagree, it takes the sector from the revolution whose CRC passes. The D88 cannot hold weak bits, track
length or sector timing, and the core does not model them. The tool reports each track it cannot decode
fully. SCP files are large (tens of MB), so the reader streams one track at a time. The core needs no
change.

**Done when:** `fdconv.py` converts `.scp`, plus `.hfe` if practical, to D88. Its selftest decodes a
synthetic flux track with a known layout, a deleted mark and a bad CRC. A converted dump of a known title
reads back sector for sector against a D88 of the same disk from another source. The user guide's
"Formats" list names the format.
