# Game port 0x1480-0x1487: axis timing and the idle bytes.

- Status: **UNVERIFIED (INFERRED)**
- Theme: capture-pending

`tb_pc9821_gameport` takes the axis one-shot timing from ao486's `joystick.v` and the IBM formula. NP2kai,
which ranks higher, models the PC-9801-118's port (`cbus/board118.c:333-458`) with its own one-shot length and
idle byte. The differences are written nowhere, and no capture exists; the Xe10's only game-port capture is
the -86's OPNA port (`docs/probes/JOY.TXT`). Affected: titles that read a PC-style stick at 0x1480; none
known.

**What would confirm it:** on a -118 card, the eight ports idle without a pad, then the one-shot triggered and
each axis bit timed with the ARTIC.

**Done when:** the NP2kai differences are listed in the bench header and `docs/dev/pc9821-port-status.md`, and
the timing follows NP2kai or a capture with a fail-first row.
