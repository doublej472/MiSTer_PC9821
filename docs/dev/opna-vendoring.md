# The vendored YM2608 RTL: `src/opna/`

This page records where the YM2608 (OPNA) sound-chip RTL comes from, every change made to it here, and
each part's licence. Each vendored part keeps its own licence; the repository's licence does not
apply to it ([`NOTICE`](../../NOTICE) part 3). Paths below are relative to `src/opna/`.

## Upstream

Source: `https://github.com/MiSTer-devel/PC88_MiSTer`, directory `rtl/sound/`, commit
`09e56f54b6d36b23a154fd3390d3f36160fce661` (2026-09-10).

The vendored files are the union of upstream's `jt08.qip` and `jt49.qip`, plus `jtopna.v`. All are
byte-identical to upstream except **seventeen** files with local changes.

- The tree is frozen: do not refactor it. Do not add a change without a reference and a `LOCAL CHANGE`, `LOCAL FIX` or `LOCAL PATCH` mark in
  the file, and record it here.
- `tools/check/check_opna_vendor_diff.py --upstream <checkout>` proves that exactly these files differ
  and that each is marked. Its `LOCAL_FILES` list must match this page.

Files written here, not vendored: `rhythm_rom/RHYTHM_ROM.v`, `pc9821_opna.sv` and `opna.qip`, and the loader
`src/pc9821/core/pc9821_rhythm_loader.sv`.

### The changed files

| file | changes, described below |
|---|---|
| `jtopna.v` | rhythm ROM port, junction, flag-reset seam, `cen_nx`, `rst_nx`, RAM ready |
| `jt12/hdl/jt08.v` | junction, flag-reset seam, `cen_nx`, `rst_nx`, prescaler, SSG law, RAM ready |
| `jt12/hdl/jt12_top.v` | junction, flag-reset seam, IRQ line, EOS mask, `cen_nx`, `rst_nx`, RAM ready |
| `jt12/hdl/jt08_acc.v` | junction, prescaler |
| `jt12/hdl/jt12_mmr.v` | SSG strobe, limit reset, CH3 F-number latch, flag-reset seam, SCH, prescaler stop, `cen_nx` |
| `jt12/hdl/jt12_div.v` | rising-edge enables, prescaler stop |
| `jt12/hdl/jt12_rst.v` | rising-edge reset |
| `jt12/hdl/jt12_timers.v` | timer flag gate (A-2) |
| `jt12/hdl/jt12_lfo.v` | LFO rate |
| `jt12/hdl/jt12_eg.v` | SSG-EG release, reset shift chains |
| `jt12/hdl/jt12_eg_final.v` | LFO AM polarity |
| `jt12/hdl/adpcm/jt08_adpcm_drvA.v` | junction |
| `jt12/hdl/adpcm/jt08_adpcm_acc.v` | junction |
| `jt12/hdl/adpcm/jt08_adpcm_gain.v` | rhythm mute at 63 |
| `jt12/hdl/adpcm/jt08_adpcm_drvB.v` | BRDY after a reset, fetch order, start latch, RAM ready, CPU-fed ADPCM-B |
| `jt12/hdl/adpcm/jt10_adpcmb.v` | ADPCM-B delta |
| `jt49/hdl/jt49_exp.v` | SSG law |

Below, "die" means the chip model YM2608-LLE (`fmopna_impl.c`).

### Rhythm and the output sum

- **Rhythm ROM port.** `jtopna.v` brings out the ROM's write port, which upstream leaves unconnected.
- **Junction.** The six-drum sum wraps at 16 bits, as on the die (`fmopna_impl.c:5370`). The FM and ADPCM sum is
  20 bits wide and clamps once, at `jt08_acc`'s output, as on the chip, in ymfm and in NP2kai.
  Upstream clamps the drums first, which flattens dense overlaps.
- **Rhythm mute at 63.** A drum whose attenuation adds up to 63 is silent, as from 64 up (die
  `fmopna_impl.c:2681-2684`; ymfm `ymfm_adpcm.cpp:226-230`). Bench: `tb_pc9821_opna_rhythm_mute`.

### Timers, flags and interrupts

- **Timer flag gate (A-2).** The `0x27` enable bit gates the setting of the timer flag, not only the
  interrupt (ymfm, NP2kai, qemu).
- **Flag-reset seam.** The board glue queues register writes, but the chip acts on these at once
  (ymfm `engine_mode_write`, NP2kai `opna_settimer`). The seam therefore carries them around the queue:
  - the timer flag resets (`host_clr_tmr`). The glue holds one high while the guest's `0x110` mask for
    that timer stands, because the Xe10 keeps the flag clear (`docs/probes/KIT2-XE10-OPNA4.TXT`);
  - the timer loads and enables (`host_tmr`). `jt12_mmr`'s own timer latches are unused;
  - the `0x29` interrupt enables (`host_irq_mask`). The glue delays an ADPCM enable while an earlier
    ADPCM-B flag write is queued.

  `0x27` bits 7-6 and `0x29` bit 7 stay in order behind the queue. The `0x110` bit 7 reset in
  `jt12_mmr.v` clears only the ADPCM flags. Late resets made PMD's handler run a tick twice. Benches:
  `tb_pc9821_opna_flagsync`, `tb_pc9821_opna_xe10_rows`, `tb_pc9821_opna_irq29_write`.
- **IRQ line.** The `0x27` enables no longer gate the interrupt, so a flag already up keeps it up, as
  on the Xe10 (`docs/probes/XAUTO2-XE10-OPNIRQ1.TXT`, `-OPNIRQ2.TXT`). Register `0x29` gates it. Timer
  B's gate follows the die, ymfm and qemu; it is not captured. Bench: `tb_pc9821_opna_opnirq`.
- **EOS mask.** While `0x110` bit 2 masks EOS, the flag stays clear, so an end of sample reached under the mask
  does not show when the mask is lifted (die `fmopna_impl.c:5554-5557`). Upstream only hides it. Bench:
  `tb_pc9821_opna_eos_mask`.

### Registers and FM

- **SSG strobe.** The SSG write strobe is one host clock wide. Upstream's lasts about 37, so a fast
  data write and register select stored the data in the wrong register (die `fmopna_impl.c:2144-2190`).
- **SCH.** While `0x29` bit 7 is clear, bit 2 of a key command's channel is ignored, so a key for
  channel 4 plays channel 1 (die `fmopna_impl.c:940-944`; `docs/probes/RHYEN-XE10.TXT`). Bench:
  `tb_pc9821_opna_extend`.
- **CH3 F-number latch.** `0xAC`-`0xAE` have their own high-byte latch, apart from `0xA4`-`0xA6` (die
  `fmopna_impl.c:782-785`, NP2kai `sound/opngenc.c:575-591`). Bench: `tb_pc9821_opna_fnum_latch`.
- **LFO rate.** A step lasts 108, 77, 71, 67, 62, 44, 8 or 5 samples for speeds 0-7 (die
  `fmopna_impl.c:1274-1282`; `docs/probes/XAUTO2-XE10-AUDENV-decode.txt`). Upstream's steps are one sample longer.
  Bench: `tb_pc9821_opna_lfo`.
- **LFO AM polarity.** With the LFO off, an operator with AM on takes the full attenuation, and a
  running LFO starts there (die `fmopna_impl.c:1300-1303`; the same capture). Upstream swaps the two halves.
  Bench: `tb_pc9821_opna_lfo_am`.
- **SSG-EG release.** A key-off while the SSG-EG output is inverted goes on from the inverted level, the one
  that was sounding (die `fmopna_impl.c:1578`; jotego/jt12 a779100). Upstream jumps to the uninverted
  level, which can be full volume. Bench: `tb_pc9821_opna_ssgeg_release`.
- **SSG law.** Table 5 in `jt49_exp.v` is the die's DAC table (`fmopna_impl.c:2430-2435`), scaled to 1023. Upstream
  uses the YM2149 law of about 3 dB per step, which the Xe10 does not follow
  (`docs/probes/SNDTEST-balance-2026-09-25.txt`, `docs/probes/XAUTO2-XE10-AUDENV-ssgsteps.txt`). Full
  scale is unchanged. Bench: `tb_pc9821_opna_ssg_law`.

### Prescaler

Register selects `0x2D`-`0x2F` set the chip's clock divider (die `fmopna_impl.c:95-112`, `fmopna_impl.c:395-409`):

- A 2-bit selector holds the divider: 2 is /6, the reset value, 3 is /3 and 0 is /2. `0x2F` sets it to
  0, `0x2D` ORs 2 into it and `0x2E` ORs 1.
- Value 1, for example after `0x2F` then `0x2E`, stops the chip until reset. `jt12_div.v` then gates
  every enable and `jt12_mmr.v` ignores later selects.
- A select written to the extended bank has no effect.
- The FM, LFO, envelopes, timers and SSG follow the divider. The ADPCM units keep the /6 rate here; on
  the die they follow it too (`todo/audio/ym2608-prescaler-adpcm.md`).
- `jt08_acc.v` adds the ADPCM words one enable earlier, because at /2 the upstream timing dropped an FM
  slot.

The Xe10 confirms the sequences (`docs/probes/XAUD-XE10-decode.txt`). ymfm disagrees: it does not
stop. Bench: `tb_pc9821_opna_presc`.

### ADPCM-B

- **Limit reset.** The limit resets to `0xFFFF`, not 0 (ymfm, NP2kai). With 0, a stream that never sets
  it wraps after 32 bytes. Bench: `tb_pc9821_spb_adpcmb_ram`.
- **ADPCM-B delta.** A step's delta is kept whole, up to 46080, and only the sum is clamped (ymfm
  `ymfm_adpcm.cpp:470-476`, NP2kai `sound/adpcmg.c:216-226`). Upstream cuts it at 32767. Bench:
  `tb_pc9821_adpcmb_delta`.
- **BRDY after a flag reset.** BRDY stays clear for 8 chip clocks, 1 us, after a `0x110` = `80` reset
  while the unit is idle (`docs/probes/XAUTO2-XE10-OPNK.TXT` `ADB_BR`). Upstream sets it again at once.
  Bench: `tb_pc9821_opna_brdy_return`.
- **Fetch after the address moves.** A playback fetch starts one enable after the address advances, and
  none starts while a new `0x100` command is pending. Upstream first decoded a nibble from the old
  address (ymfm, YM2608 Application Manual). Bench: `tb_pc9821_spb_adpcmb_play`.
- **Start latched at every `0x100` write.** The memory address reloads each time, not only when the
  start register changed (ymfm). Bench: `tb_pc9821_spb_adpcmb_ram`.
- **RAM ready.** A memory read waits for a `ram_rdy` input. This is a safety net that is never used:
  [`pc9821-port-status.md`](pc9821-port-status.md#the-adpcm-b-sample-ram) says why. With the
  PC-9801-86 it is tied high. Bench: `tb_pc9821_spb_ram_wait`.
- **CPU-fed ADPCM-B.** With START set and MEMORY DATA clear, the unit plays the bytes the CPU writes to
  `0x08`. Upstream has no such mode. The flags follow the Xe10, not ymfm
  (`docs/probes/ADPCMB2-steps-XE10.txt`):
  - the unit takes the held byte at each byte slot;
  - a data write leaves BRDY alone;
  - a flag reset clears BRDY only while a written byte waits, and the take sets it again;
  - `0x100` = `00` during playback sets EOS, and PCMBSY is set from the START write.

  Bench: `tb_pc9821_opna_adpcmb_cpu`.

### Timing and area

These three change no value that a rising-edge register reads. Do not undo them.

- **Rising-edge enables** (`jt12_div.v`). Upstream registers the chip's six clock enables on the falling
  edge, which leaves them half a clock and fails setup on some fit seeds. They now load on the rising
  edge from `cen_nx`, the next cycle's enable, which `pc9821_opna.sv` supplies.
- **Rising-edge reset** (`jt12_rst.v`). The same for the ADPCM reset, from `rst_nx`.
  `tb_pc9821_opna_cen` compares both with verbatim upstream copies.
- **Reset shift chains** (`jt12_eg.v`). `u_egsh` and `u_egstate` hold inverted values with reset value 0,
  and `u_ssg_inv` rides in `u_egsh`. Quartus 17.0 puts a reset shift chain in RAM only when its
  reset value is 0. This saves 94 ALMs.

## `jt12/` — JT12, including the YM2608 fork `jt08.v` (GPL-3.0-or-later)

A fork of `jotego/jt12`. `jt08.v`, the `jt08_adpcm_*.v` files and the rhythm path exist only in the
PC88 tree. `jt12/LICENSE` is the GPL, version 3.

Every file in upstream's `jt08.qip` carries the JT12 header, "either version 3 of the License, or (at
your option) any later version", by Jose Tejada Gomez, with one exception. `jt12/hdl/jt12_pcm.v` has no
header and is conveyed under `jt12/LICENSE`. It adds no logic, because `jt08.v` sets `use_pcm(0)`.

## `jt49/` — JT49, the SSG (GPL-3.0-or-later)

`jt49/LICENSE` is the GPL, version 3. All seven files in upstream's `jt49.qip` carry the JT49 header with
the same terms and author, "Based on sqmusic, by the same author".

## `jtopna.v` — the OPNA wrapper (GPL-2.0-or-later by repository declaration)

`jtopna.v` has no licence header, and its repository has no root `LICENSE` file. The only statement is in
`PC8801SR.sv:4-9`: "either version 2 of the License, or (at your option) any later version". That grant
is recorded here. It is compatible with GPL-3.0-or-later, so the combined work is conveyed as GPL-3.0.

Its local changes are the [ones listed above](#the-changed-files). The rest is upstream's.

## `rhythm_rom/RHYTHM_ROM.v` — written here, not vendor code

A plain block-RAM wrapper with upstream's module name and read port. Upstream's file is a Quartus wizard
output with Intel's terms and points at Yamaha's sample data. `pc9821_rhythm_loader` fills this one from
the user's 8 KiB image. Without an image it holds zeros, which
[are not silence](pc9821-port-status.md#memory-map-and-firmware-pack).

## `pc9821_opna.sv` and `opna.qip` — written here

The sound board's glue: port decode, the register write queue, the joystick shadow, the `0xA460`
extension gate, the 7.9872 MHz clock enable and the stereo output.

## Excluded from this directory

- **Yamaha's rhythm samples**: `RHYTHM_ROM.mif`, `RHYTHM/{01BD,02SD,04TOP,08HH,10TOM,20RIM}.mif` and the
  six `ROM_*.vhd`/`ROM_*.qip` wrappers. Copyrighted data is never committed. The user supplies the
  image in the firmware pack (`OPNA_ADPCM.ROM`, packed by `tools/images/build_pack.py`).
- **The VHDL OPNA**: `OPN/{OPNA,OPNFM,OPNREG,OPN}.vhd`, `OPNARHYTHM.vhd`, `OPNAADPCM/`. It carries no
  licence or copyright header of any kind.
- **Files not in the build**: `jt12/hdl/{alt,deprecated}/`, `jt12/doc/`, `jt12/ver/`,
  `jt12/hdl/jt12.v`, `jt12/hdl/jt12.vhd`, `*.yaml`, `*.mif`.
