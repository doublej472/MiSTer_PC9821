# Top-window shadow: which terms gate a store into the 0xF8000-0xFFFFF shadow (bank, the 0x043F=80 enable, the 0x053D gate).

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

Core now:
`pc9821_memory_map.sv:207` `assign fw_shadow_store  = fw_window && cpu_write && bios_ram_gate;`
(no bank term, no `top_shadow_en` term); the read
(`:210-212` `wire fw_bios_top_visible = (top_bank == 4'd9);`) needs `fw_bios_top_visible`
(`top_bank == 4'd9`), `top_shadow_en` (set by a 0x043F high nibble 8,
`pc9821_iobus.sv:501,1609` `wire next_top_shadow_en = (lane_wdata[7:4] ==`; cleared only by
reset), `bios_ram_gate` and `fw_shadow_dirty`. A store under ANY bank therefore lands in the
shadow and shows after a switch to 0x043D = 02. What the Xe10 measured: the only store captured
under a non-top bank is `docs/probes/SHADOWW.TXT:216,228` (probe2 /SHADOW /WRITE: gate 0x053D =
1F, 0x043D = 00 (ITF), 0x043F left at its first-touch C4, `SHADOWW.TXT:145`; A5 stored at F8E90
through ES=98E8:0010, then 57 put back through F8E8:0010): read under 043D = 02 afterwards F8E90
= 04, the value the ITF's own boot store left (`:141` as found `04 B8 B804`, rows st01/st03/st06
`00/04`), NOT A5 or 57. The core, given that store, reads A5 or 57: they disagree, and the A5
landing place was never seen (that capture predates probe2's flat 0x98E90 discriminator,
`probe2.s` `sh_read_98e90`, so the store may also have gone to flat 98E90). The ITF's real store
(BANK4@0x19D4, the drive bitmap the IDE option ROM reads at BANK3@0x078E;
`tests/pc9821/tb_pc9821_memory_map.sv:672` `IDE option ROM reads the byte at 0xF8E90`) is made
after the ITF's own `out 0x43F,0x80` (BANK4@0x1D0/0x19CE;
`tb_pc9821_shadow_romsum.sv:14` `ITF installs 0x043F with out 0x43F,0x80`), so the probe's store
differs from it in at least the 0x043F=80 enable: either the shadow store needs that enable (a
`top_shadow_en` term), or the ITF-bank store is dropped and the ITF's byte arrives another way.
No capture separates these. References: qemu-pc98 `hw/i386/pc98-mem.c:376-381` backs the RAM
alias only when `top_bank == BANK_BIOS_TOP && bios_ram_gate` (so an ITF-bank store is a ROM
write, dropped; the Xa7's latch at :335-338 is a PCI-config-0x69 path, `has_pci` only), and a
0x043F E0-select (`:695-698`) pages the RAM from 0xE8000 (`ram_src`), not 0xF8000, so a bank-7
store would land in 0xE8E90 and not show under 043D = 02; NP2kai models no shadow
(`io/necio.c:25-37` only toggles `CPU_ITFBANK`). Evidence order: only the SHADOWW row is
hardware. **Affected software:** none known beyond the ITF/IDE option ROM drive bitmap (already
04). **Xe10 test:** extend `tools/hwprobe/shbank/shbank.s` (no memory write today; its row table
is `port,value` triples; add a pseudo port 0xFFFF = store byte at F8000:0E90 and use a distinct
value per row; the signature already holds F8E8F/F8E90; the PCMKIT RUN.BAT runs it) with rows,
each: gate as found (0x053D = 1F), cli, no DOS call, reads of F8E90 before the store and after
it in the same bank, then after 043D = 02; each row's name committed first, as the other rows:
W0 `043D=00, STORE A0` (SHADOWW's state, with the discriminator: also read flat 98E90 and put it
back); W1 `043D=00, 043F=80, STORE A1` (the ITF's own state); W2 `043D=00, 043F=EE, STORE A2`
(bank 7; also read F8E90 in place and E8E90 under 043D=02 gate on); W3
`043D=00, 043F=80, 043F=EE, STORE A3`; W4 `043D=02, STORE A4` (the top-bank control; it also
tells whether that store lands, needed for the put-back); W5 `W1` with 0x053D = 1D (gate off
control, expect no change); last `043D=02, STORE 04` to put the as-found byte back. Run on the
core first, then the Xe10, the same binary, a power cycle after (a landed A-value changes the
drive bitmap until the next ITF POST). Meaning: W1 = A1 and W0 = 04 -> the store needs the
0x043F=80 enable: add a `top_shadow_en` term to `fw_shadow_store`; W1 = 04 too -> the ITF-bank
store is dropped (then the ITF's own path needs finding: the next probe is a 0x0461/0x043D walk
around BANK4@0x19D4); W2/W3 = A2/A3 under 043D = 02 -> bank 7 reaches the shadow (the core's
current answer for banks other than 8; keep); W2 = 04 with A2 seen only in place or at E8E90 ->
qemu's 0xE8000 alias: bank 7 stores must not reach the 0xF8000 shadow; W4 not A4 -> the shadow
is not writable under the top bank itself, re-read the premise; W5 changed -> the gate is not a
term. The lower window is the same question one step down: a store to 0xE8000-0xF7FFF is
always discarded (`pc9821_memory_map.sv:243` `wire rom_pack_write = (bios_lower ||`), even with
0x053D bit 1 open (`pc9821_iobus.sv:480` `wire next_bios_from_gate = lane_wdata[1];`), although
the gate's own source enables an `e8000_ram` alias on that bit (QEMU `mem_apply_top_bank`, as
the comment above that line says); the same SHBANK session adds E8000 and F0000 store rows
(plan F). **Done when:** the SHBANK store rows are captured on the Xe10 and the core (the core's
capture under `docs/probes/core/`), the Xe10 file is committed under `docs/probes/`, the RTL's
store terms match the rows, and `tb_pc9821_memory_map` asserts each row (store under the bank,
switch to 043D = 02, read F8E90) with expected values from the capture; fail-first on the row(s)
the core now answers differently (W0 at least: core reads the stored value, capture 04), with
`tb_pc9821_shadow_romsum` (the ITF's own 0x043F=80 then store) kept green.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://www.webtech.co.jp/company/doc/undocumented_mem/io_mem.txt: io_mem.txt 'I/O 043Fh' lists the documented WRITE encodings and says READ is 'none': 001000n0 (20/22) = VRAM/EMS select at B0000;
