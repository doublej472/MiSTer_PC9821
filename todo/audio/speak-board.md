# Speak Board (Idol Japan) as a selectable sound board.

- Status: **UNVERIFIED (INFERRED)**
- Theme: audio

Built from
NP2kai `cbus/boardspb.c` (no real board has been run), MAME
`src/devices/bus/pc98_cbus/speakboard.cpp` supporting: the OSD's Sound board field (PC-9801-86
default, or Speak Board, latched at reset) selects behaviour muxes on the one YM2608 block at
0x188-0x18E / INT5 - 0x188 reads the merged status, 0x18A and 0x18E read back the base-bank
register file (`spb_i18a`, `spb_i18e`), the extended bank is open from reset, 0xA460-0xA46E read
0xFF with the 86-PCM held in reset, the 0xCC000 window serves the pack's optional Speak Board
region (`build_pack.py --speak-rom`; without one, the -86's SOUND.ROM, as NP2kai
`sound/soundrom.c` does), and 256 KiB of ADPCM-B RAM (`src/pc9821/audio/pc9821_adpcmb_ram.sv`)
on the 86-PCM's SDRAM port and region (`tb_pc9821_spb_system`). The pan reaches the chip as the
guest wrote it, so a pan-left write sounds on the left: NP2kai's `OPNA_HAS_VR` register swap is
undone by its default output reverse (`sound/fmboard.c` `cross ^= pConfig->spb_x;`, `spb_x` = 1
in `pccore.c`), and MAME swaps nothing (`tb_pc9821_spb_status_pan`). The board sits at its
factory jumpers, which are NP2kai's default too: `spbopt` = 0xd1 (`pccore.c`) puts it at 0x188
(bit 4, `boardspb.c` `s.base = ((pConfig->spbopt & 0x10) ? 0x000 : 0x100)`), on INT5 (bits 7-6 =
3) with the ROM at 0xCC000 (bits 2-0 = 1), as MAME does. The RAM answers every chip read from
resident words (one M10K) inside the unit's fixed read window, at every allowed clk_sys (the
derivation in `docs/dev/pc9821-port-status.md` "Sound", `tb_pc9821_spb_ram_stress`); the vendored
RAM-ready wait is a safety net the adapter's assertion says is never used
(`tb_pc9821_spb_ram_wait` observes it with the assertion lifted). The decoder's first nibble
after a key-on or repeat comes from the start address
(`LOCAL FIX (PC-98 core, ADPCM-B fetch after the address moves)`, `tb_pc9821_spb_adpcmb_play`),
the limit resets wide open and the unit reloads its address at every 0x100 write (ymfm; marked
LOCAL FIXes, `tb_pc9821_spb_adpcmb_ram`). On a card, Metal Force's MDZS and Gaogao! 1st's
PMDB2/PMDPCM detect the board and play their ADPCM-B samples, run with the 0xCC000 window all FF
(no Speak Board ROM and no SOUND.ROM in it). Open: (a) Hyper Play's PMD on a card, and the two
titles above again with the pack's SOUND.ROM in the window; (b) a capture from the reproduction
board, once what it reproduces is confirmed: the read-back's two dummy reads and lag; 8-bit-mode
read-back (NP2kai's planar read is defective, `sound/adpcmg.c:51`, returning 0 in x8 mode, so
MDZS's RAM test fails there) and the RAM's organisation (NP2kai stores x8 data bit-planar,
`sound/adpcmg.c:93-130`, the core one linear byte layout for x1 and x8, so data written in one
mode and read in the other differs between the two); whether the board itself reverses the pan
(NP2kai labels its option "Reversed channel (SPB default)"); its analog mix (the -86's is used);
the merged 0x188 status (ymfm and MAME show the ADPCM flags only at 0x18C, the Xe10's -86 shows
BRDY at 0x188 too, `docs/probes/KIT1-XE10-OPNA.TXT` STATUS3); the register read-back (NP2kai's
register file, which the core follows, against ymfm's 0 and the -86's select echo); BRDY during
memory playback (the vendored unit sets it at every idle enable, `jt08_adpcm_drvB`
`acmd_on_b ? ~ram_busy`, so with BRDY unmasked a 0x110 = 80 reset cannot clear it, where ymfm's
memory fetch leaves BRDY alone, `ymfm_adpcm.cpp` `request_data`); EOS at a memory-mode 0x100 <-
00 stop (the -86 measures a stop in CPU-mode playback only, `b_idle` tag 0A `0C`, and the core
sets EOS there alone, where ymfm sets it only at a 0x100 reset bit with the unit playing,
`adpcm_b_channel::write`); and channels 4-6 with 0x29 bit 7 clear (the core plays six FM
channels from reset as NP2kai does, `boardspb.c` `s.extend = 1;`, where ymfm gates channels 4-6
on that bit, `ymfm_opn.cpp` `fmmask`); (c) a vendored-decoder difference from NP2kai and
ymfm, printed as a DIVERGE row by `tb_pc9821_spb_adpcmb_play`: the block's last nibble
is taken on the advance at which the channel ends, so its sample is never output (the same
bench's limit-wrap order check compares nibbles 0-125 of 128, `for (i = 0; i < 126;`, so the
block's last byte goes unchecked; it extends to 128 with the fix) (separate from the fetch fix and would change the -86's audio-path files); (d)
the -86 path keeps its old drain spacing for 0x108 writes, which can fire inside the unit's
six-enable write cycle; (e) below about 55 MHz (custom builds only) a guest 0x108 read can be
held for the next word's fill, and below about 40 MHz a sustained 0x108 write stream can make
the drain wait for room (the chip never waits); (f) the board's analog mix of the ADPCM-B: the
chip's own level is settled on the -86's YM2608 (level FF over an FM TL-0 carrier +5.76 dB, the
arithmetic +5.92 and the core +5.94, `docs/probes/ADPCMB2-steps-XE10.txt`,
`tb_pc9821_opna_adpcmb_cpu`), where NP2kai plays it 4-6 dB lower (Metal Force's opening, stem
fit, 250-4500 Hz), so only the reproduction board's own mix stays open; (g) with the sample RAM
an ADPCM-B term can take the die's 18-bit junction past its wrap (YM2608-LLE `fmopna_impl.c`
`ac_fm_accm1[0] &= 0x3ffff`, ADPCM-B `ad_output << 2`), where the core clamps once
(`jt08_acc.v`; `tb_pc9821_opna_junction_range` covers the -86's range); the YM2608's DAC/ADC data
registers 0x10E/0x10F are `todo/audio/ym2608-dac-adc.md`. Not modelled, with no title known to need
them (the user's list is `docs/user/troubleshooting.md` "Known issues"): the jumper alternatives
(ports 0x088, INT0/4/6, ROM at 0xC8000/0xD0000/0xD4000 or none: NP2kai `spbopt`, the board page
j02.nobody.jp/jto98/n_desk_sound/msb.htm) and the -86 with a Speak Board beside it (NP2kai
`SOUNDID_86_SPEAKBOARD`, the board at 0x088), which needs a second YM2608 and is an area trade
for the owner; and the board's EMS, stereo line-in and Surround VR (MAME `speakboard.cpp` TODO).
**Done when:** the reproduction-board capture holds the read-back rows, the memory-mode stop's
EOS and the ADPCM-B level with fail-first benches, and (c) is fixed or listed under Known
issues. Parts (a)-(g) need the board or its reproduction; none needs the Xe10.
