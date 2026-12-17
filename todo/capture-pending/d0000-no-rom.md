# 0xD0000-0xD7FFF with no option ROM: never read.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core answers
0xD0000-0xD7FFF as absent (FF) after the -86 SOUND.ROM (`pc9821_memory_map.sv`
`// Absent ROM area 0xC0000-0xD7FFF reads FF: docs/probes/SHADOW.TXT:199.`;
`tb_pc9821_memmap_ref` "D0000 absent after SOUND.ROM", `tb_pc9821_rom_windows`,
`tb_pc9821_spb_rom_window`), but no capture covers the range: the probe2 `/SHADOW` that made
`docs/probes/SHADOW.TXT` walked a 16-bit offset in one segment, so its 48 blocks from 0xC000 wrapped
after block 31 and re-read 0xC0000-0xC7FFF (`ffblocks=0028` counts 24 FF blocks plus 16 counted
twice). The probe now steps the segment per block and prints it
(`tools/hwprobe/probe2/probe2.s` `region_scan`). Affected: software probing that range for
an option ROM or RAM (an EMS frame or a board's window); none known. **Xe10 test:** the current probe2 `/SHADOW` (read-only), core first. **Done when:** the run is committed and the memory map and its benches cite
it for 0xD0000-0xD7FFF (or follow what it shows, fail-first).
