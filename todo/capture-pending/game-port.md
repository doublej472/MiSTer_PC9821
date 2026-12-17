# Game port 0x1480-0x1487: axis timing and the idle bytes.

- Status: **UNVERIFIED (INFERRED)**
- Theme: capture-pending

`tests/pc9821/tb_pc9821_gameport.sv` asserts the axis one-shot timing from ao486's
`rtl/soc/joystick.v` arithmetic and the IBM timed formula, while NP2kai, which ranks above ao486
as a reference (`AGENTS.md` "Evidence"), models the PC-9801-118 port in `cbus/board118.c`
(`:333-458`) with its own one-shot length and idle byte; no document records the differences.
The Xe10's only game-port capture is the -86 board's OPNA port
(`docs/probes/JOY.TXT:143` `after 188<-0F,188<-0E: 18A/18A/188: FF FF 7F`), not 0x1480. Affected
software: titles that read a PC-style stick through 0x1480; none known. **What would confirm
it:** a -118 card (or a machine with the port): read 0x1480-0x1487 idle with no pad, then
trigger the one-shot and time each axis bit with ARTIC; until then, list the NP2kai
differences in the bench header and in `docs/dev/pc9821-port-status.md`. **Done when:** the
divergences are recorded, and the timing follows a capture or NP2kai with a fail-first row.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- emulator/driver source, https://darudarudan.github.io/pc9821/pc9821.html: Confirms the 118-board game port decode: 'Joy port 0x1480-0x1487' on PC-98x1 with a PC-9801-118 (and 0x0200-0x0207 on AT machines, 0x0200-0x0207 in 'SB16/98' = 0xC200-0xC207);
