# PC-9801-26K (YM2203 OPN) as a selectable sound board.

- Status: **WORK**
- Theme: audio

Mid-Garts, and probably Yaksa, freeze on the Wolf Team logo with the -86: its timer A flag is still set after boot
and holds IRQ12, so the driver's timer B interrupts never arrive. A real Xe10 freezes too
(`docs/dev/title-notes.md`, `docs/probes/XAUTO2-XE10-OPNIRQ1.TXT`, `XAUTO2-XE10-OPNIRQ2.TXT`). The board below is built from NP2kai `cbus/board26k.c`,
`sound/opntimer.c`, `sound/soundrom.c` and MAME `bus/pc98_cbus/pc9801_26.cpp` with ymfm `ymfm_opn.cpp`.

**The board.**

- **Ports.** 0x188 (write register select, read status) and 0x18A (write data, read register); the jumper's
  other base is 0x088 (NP2kai `board26k_reset`: `base = (snd26opt & 0x10) ? 0x000 : 0x100`, bound at
  `0x188 - base`; MAME JP6A4 `0x088` / `0x188`, `map(0x0088 | io_base, 0x008b | io_base) ... umask16(0x00ff)`).
  NP2kai's default `snd26opt` is `0xd1` (`pccore.c`): 0x188, INT5, ROM at 0xCC000.
- **What reads FF.** 0x18C and 0x18E (NP2kai `opn_i[4] = {opn_i188, opn_i18a, NULL, NULL}`; an unbound port
  reads `0xff`, `io/iocore.c definp8`), 0xA460 and the other 86 PCM ports (`cbus/pcm86io.c` is bound only by
  the -86 boards).
- **Register reads (0x18A).** NP2kai `opn_i18a`: register 0x0E is the joystick port (`fmboard_getjoy`), 0x00-0x0F
  the SSG registers, any other address the last byte written to 0x188 or 0x18A (`opn_o188` sets
  `s.data = dat` as well as `addrl`). ymfm `ym2203::read_data` returns the SSG register below 0x10 and 0 above.
  They differ for 0x10-0xFF, register 0xFF included: NP2kai FF after selecting it, ymfm 0 (for the YM2608 both
  return 01 there: NP2kai `opna_readRegister`, ymfm `ym2608::read_data`).
- **Status (0x188).** NP2kai: timer flags only, bits 0 and 1 (`opntimer.c`). ymfm `ym2203::read_status` adds
  BUSY, bit 7, for `32 * clock_prescale()` cycles after a data write (`ym2203::write_data`).
- **IRQ.** Jumper JP6A1/JP6A3: INT0 (IRQ3), INT6 (IRQ13), INT41 (IRQ10), INT5 (IRQ12, the default). NP2kai
  `s_irqtable[4] = {0x03, 0x0d, 0x0a, 0x0c}` indexed by `snd26opt` bits 7-6; MAME's labels agree
  (`PORT_CONFSETTING(0x03, "INT5 (IRQ12)")`), but its `int_levels[4] = { 0, 4, 6, 5 }` routes setting 1 to
  INT42 and setting 2 to INT6, which contradicts them. The core's sound line is INT5.
- **Timers.** Enabled and reset by register 0x27 only. The YM2203 has no 0x29 IRQ mask and no 0x110 flag
  control: ymfm decodes both in `ym2608::write_data` and `write_data_hi` and not in `ym2203::write_data`, and
  NP2kai's `fmport_a`/`fmport_b` test only `reg[0x27]`. A 0x29 write is an ordinary FM register write.
- **Port A bits 7-6** report the IRQ jumper: NP2kai `opna_timer` keeps `s.intr = nIrq & 0xc0` and
  `fmboard_getjoy` returns `(ret & 0x3f) | opna->s.intr`; MAME `res |= m_int_level << 6`. With INT5 both read 11.
- **Clock.** 3.9936 MHz, MAME `YM2203(config, m_opn, 15.9744_MHz_XTAL / 4); // divider not verified`. At the
  YM2203's default /6 prescaler that is the -86's FM rate at 7.9872 MHz; NP2kai uses the same timer formulas
  for both (`set_fmtimeraevent`: `18 * (1024 - NA)`).
- **ROM.** 16 KiB at 0xC8000, 0xCC000 (default), 0xD0000 or 0xD4000, or none (MAME JP6A2; NP2kai
  `soundrom_loadex`: `0xc8000 + (sw << 14)` for `sw < 4`). NP2kai loads `SOUND26.ROM`, else `SOUND.ROM`
  (`loadsoundrom`: `file_sound` + name + `file_extrom`). MAME has the -26K's own ROM pair
  (`26k_wyka01_00.bin`, `26k_wyka02_00.bin`). Open: whether the pack's SOUND.ROM slot serves the -86's image
  for the -26K, or the pack gains a -26K slot as the Speak Board's ROM has.

**The chip.** The vendored jt12 covers a YM2203 as 3 FM channels plus the SSG, with no LFO, pan, rhythm or
ADPCM (`jt12_top` parameters `use_lfo`, `use_ssg`, `num_ch`, `use_adpcm`). Two ways:

- LOCAL blocks in the shared instance that gate channels 4-6, LFO, pan, rhythm, ADPCM, 0x29 and 0x110 while the
  -26K is latched: no new area, more marked changes in the vendored tree (`docs/dev/opna-vendoring.md`).
- A second `jt12_top` instance with the YM2203 parameters: no change to the vendored files, but its area is a
  trade for the maintainer (`docs/dev/trade-candidates.md`).

**OSD.** **Sound board** gains `PC-9801-26K`, latched at reset as the Speak Board is (`pc9821_system.sv`
`board_spb`). The default stays PC-9801-86. The field is one bit (`O[84]`) and `O[85]` is the MT32-pi switch, so
the choice moves to two free bits.

**Done when:** NP2kai with the -26K passes Mid-Garts' Wolf Team logo; fail-first benches cover the port map at
0x188, the FF reads, the timer IRQ through 0x27 with 0x29 written, and port A bits 7-6;
Mid-Garts and Yaksa run on a MiSTer; `docs/dev/pc9821-port-status.md`, `docs/user/hardware.md`,
`docs/user/options.md`, `docs/dev/title-notes.md` and `docs/user/compatibility.md` follow. A capture from a real
-26K stays an UNVERIFIED follow-up.
