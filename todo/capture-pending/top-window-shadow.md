# Top-window shadow: which terms gate a store into 0xF8000-0xFFFFF.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The core lets a store under any bank reach the shadow RAM if the 0x053D gate is open (`fw_shadow_store` in
`pc9821_memory_map.sv`). A read needs the BIOS-top bank, the 0x043F = 80 enable and the gate.

The only captured store under another bank disagrees. With the ITF bank (043D=00), 053D=1F and 043F still C4,
A5 and then 57 were stored at F8E90, and the cell then read 04 under 043D=02
(`docs/probes/SHADOWW.TXT:216`, `:228`). The core would read the stored value. The ITF's own store there is
made after `out 0x43F,0x80`, and the drive bitmap it leaves (04) does arrive. So the store may need that
enable, or an ITF-bank store is dropped and the byte arrives another way. qemu-pc98 backs the alias only under
the top bank (`pc98-mem.c:376-381`) and pages bank 7 from 0xE8000. Affected: none known beyond the ITF and the
IDE option ROM.

The same question holds one step lower: the core drops every store to 0xE8000-0xF7FFF, even with 0x053D bit 1
open, where QEMU enables RAM.

**Xe10 test:** store rows in `tools/hwprobe/shbank/shbank.s` (a pseudo port for the store), 053D=1F,
interrupts off, core first, a power cycle after. Read F8E90 before and after the store in the same bank, then
under 043D=02.

- W0: 043D=00, store A0 (read flat 98E90 too). W1: 043D=00, 043F=80, store A1.
- W2: 043D=00, 043F=EE, store A2 (read E8E90 too). W3: 043D=00, 043F=80, 043F=EE, store A3.
- W4: 043D=02, store A4. W5: W1 with 053D=1D. Last: 043D=02, store 04.
- Store rows at E8000 and F0000.

W1 = A1 and W0 = 04: add the enable to the store. W1 = 04: an ITF-bank store is dropped, and the ITF's path
must be found (around BANK4@0x19D4). W2 only at E8E90: qemu's alias. W4 not A4: the premise is wrong. W5
changed: the gate is not a term.

**Done when:** both captures are committed, the store terms match every row, and `tb_pc9821_memory_map`
asserts them, failing first on W0, with `tb_pc9821_shadow_romsum` still green.
