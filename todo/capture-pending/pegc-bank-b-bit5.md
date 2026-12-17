# PEGC bank B (0xE0006) bit 5.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

`src/pc9821/video/pc9821_pegc.sv` takes
bank B bit 7 from `docs/probes/KIT1-XE10-DMAROUTE.TXT:163-165` (`PRE=31000A00`,
`POST=2B001000`), but bank B bit 5 is never written as 1 in either DMAROUTE capture, so the
core's bit 5 follows bank A by inference. **Done when:** an Xe10 store of 0x20, 0x3F and 0xFF to
0xE0006 with a read-back (or a DMAROUTE run with a sector whose third byte has bit 5 set), run
first on the core with the same binary, is committed under `docs/probes/`, and `tb_pc9821_pegc`
asserts the measured bit 5.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- emulator/driver source, https://www.satotomi.com/sl9821/sl9821_tec5.html: Both emulator references keep only bits 3:0 of the bank registers: DOSBox-X vga_memory.cpp 'case 0x006: pc98_pegc_banks[1] = (val & 0xFu) << 15u;
- emulator/driver source, https://www.satotomi.com/sl9821/sl9821_tec5.html: The SL9821 page documents the PEGC MMIO map from E0000h: E0100h bit0 packed(0)/planar(1);
