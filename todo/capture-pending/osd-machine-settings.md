# Machine settings the OSD cannot yet offer.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The SETUP item ->
(software-DIP index, bit) map is decoded in `docs/dev/bios-setup.md`, and what each item does on the
machine is `todo/capture-pending/bios-setup-items.md`. Open: (b) the mouse-interface mode (`sdip[2]` = 0x861E bit 5 -> port
`0x7FDB` bit 6), a hidden item SETUP cannot reach (`BANK4@0x4AA4`); (c) the DMA clock (`sdip[2]`
bit 4, SETUP item "DMA clock": `BANK4@0x4B54` does `out 0xF4,4` compatible or `out 0xF4,5` fast,
`docs/dev/bios-setup.md` item tables).

**Core now.** `pc9821_iobus.sv` answers 0xF4 with the constant
`hit[HX_00F4]: lane_rdata = 8'hFC` and ignores writes; 0x7FDB goes to `pc9821_mouse.sv`, which
ignores the DIP-byte bit 5 and, with Port B programmed as an input, returns 0x40
(`mouseif_i7fdb`, NP2kai `io/mouseif.c:279-286`; `tb_pc9821_mouse` asserts it at power-up).
Every Xe10 capture, all taken after POST, reads `00F4=FC` and
`7FDB=FF` (`docs/probes/XE10CFG-XE10-CFG0.TXT:14,22`, `KIT1-XE10-CFG0.TXT:22`, the core's run of
the kit alike); no capture flipped either item, and none shows the input-mode byte (POST has
already programmed the 8255).

**References.** NP2kai decodes no 0xF4 at all (no `0xf4` port in `io/`), so the DMA-clock answer
has only the capture. MAME (`pc9801.cpp:1645-1648`, `pc9801vm_state::ppi_mouse_portb_r`) returns
`(DSW3 bit 5 << 6) | 2` for the PC-9801VM, i.e. bit 6 = the same hidden DIP bit; NP2kai returns
0x40 or the latched Port B; the Xe10 reads FF. Software known to depend on either: none (the ITF
tests only bit 6, `BANK4@0xF824E`).

**Xe10 test (extends `tools/hwprobe/xe10cfg`; the `/WR` round-trip table `rttab` has no 0x861E
row, and no section flips 0xF4 or reads 0x7FDB after a mode write).** New section `/DMAMOUSE`,
the same binary on the core afterwards:
1. Read 0x00F4 and 0x7FDB (baseline, as the dump already does).
2. (c) In SETUP set DMA clock to "fast", boot DOS, run `XE10CFG` (read-only dump): record 0xF4
   and sdip[2] (0x861E); repeat for "compatible" (the as-found value). Also, in the probe,
   `out 0xF4,4` and `out 0xF4,5` then `in 0xF4` and `in 0xF6`/`0x00F0` neighbours, each put back
   (under cli). Results: reads change with the item or the write -> make 0xF4 a latch/readback
   of the measured bits; always FC -> the constant stays and the item is closed as no-effect.
3. (b) Write the 0x861E byte with bit 5 flipped (bit 7 is its odd-parity bit, recompute it) and
   the same value into the software-DIP mirror (CG code 0x0156 row 2, through 0xA1/0xA3/0xA5 ->
   0xA9 as `/CGWR`), reboot, read 0x7FDB at the first DOS prompt; restore both and reboot again.
   Result: bit 6 follows the DIP -> the core's mouse takes `sdip[2]` bit 5 (OSD decision); stays
   FF -> 0x7FDB has no DIP input.
4. Input-mode byte: with interrupts off, write mode word 0x92 variants with Port B input
   (`out 0x7FDF,0x92`, then 0x82, 0x9B; bit 1 set = Port B input) and read 0x7FDB after each,
   then restore the as-found mode word (read 0x7FDF is not readable; save by reading ports and
   restoring the value `0x7FDF` held at the dump, which BSR bytes from RBOOT show). Result 0x40
   -> keep NP2kai's constant with the capture cited; FF or other -> use the captured byte. Raw
   captures go to `docs/probes/XE10CFG-XE10-DMAMOUSE*.TXT`; the decoder `xe10cfg_decode.py` gets
   the rows.

**Done when:** the capture above exists; a fail-first bench (extend `tb_pc9821_mouse` and
`tb_pc9821_readback_sysports`) replays the captured 0xF4 and 0x7FDB reads, with expected values
quoted from the capture rows (never from the RTL), fails before and passes after the RTL follows
them; and `docs/dev/bios-setup.md` states the measured behaviour.

Part of the same 0x7FDB probe: with Port B an input the core answers NP2kai's constant 0x40,
which a guest testing only bit 6 cannot tell from 0xFF; step 4 settles it.
