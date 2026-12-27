# FDC READ ID on a mixed-density D88 track.

- Status: **WORK**
- Theme: storage

On a D88 track with both FM and MFM headers, NP2kai's `fdd_readid_d88` (`diskimage/fd/fdd_d88.c`) answers the
next header of the command's density. The core counts headers of any density, and fails. No capture has such a
track.

**Done when:** a fail-first bench mounts a mixed-density D88 track and READ ID answers NP2kai's header, unless
an Xe10 row decides otherwise.
