# FDC READ ID on a mixed-density D88 track.

- Status: **WORK**
- Theme: storage

NP2kai's `fdd_readid_d88` answers the
next header of the command's density on a D88 track that mixes FM and MFM headers; the core
counts the crcn-th header whatever its density and fails. No capture of a mixed-density track
exists. **Done when:** a fail-first bench mounts a mixed-density D88 track and requires READ ID
to answer the next header of the commanded density, the expected header from NP2kai
(`diskimage/fd/fdd_d88.c` `fdd_readid_d88`), unless an Xe10 READ ID row on such a medium decides
otherwise.
