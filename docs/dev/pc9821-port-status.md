# PC-9821 z486 port status

What the core implements per device, which reference each device follows, and what is missing.
Find the device in the first table, then read its section for the rules a change must keep.
Open work is in [`TODO.md`](../../TODO.md). What users notice is in the
[known issues](../user/troubleshooting.md#known-issues).

## Devices at a glance

"Xe10" means captures of the real PC-9821Xe10 under `docs/probes/`. Where references disagree, the
order in [`policies.md`](policies.md#evidence-where-expected-values-come-from) decides.

### CPU, memory and system

| device | implemented | follows | missing or different |
|---|---|---|---|
| CPU | z486, a 486-class core, with a run-time speed limit | Xe10, Intel manuals ([`z486-local-patch.md`](z486-local-patch.md)) | no x87 FPU; low speeds are approximations |
| [Memory map](#memory-map-and-firmware-pack) | ROM banks, device windows, 1 to 96 MB RAM | Xe10, NP2kai, qemu-pc98 | `DA000-DBFFF` is plain RAM without paging |
| [I/O timing](#io-access-timing) | per-port access times, fast or Xe10 | Xe10 | - |
| DIP switches, SETUP | set from the OSD ([`bios-setup.md`](bios-setup.md)) | Xe10, the firmware's code | the SETUP menu is not used |
| [Chipset ports](#target-machine) | index and data read-back | Xe10 | data ports are read-only |
| PCI | none, as on the Xe10 | Xe10 | - |

### Video

| device | implemented | follows | missing or different |
|---|---|---|---|
| [Text GDC](#text-and-the-gdcs) | 80 and 40 columns, kanji, user characters, attributes, guest-set raster | Xe10, NP2kai, MAME ([`gdc.md`](gdc.md)) | the 31 kHz text shift is stored only |
| [Graphics GDC](#text-and-the-gdcs) | scroll, WRITE, figures, character and area fill | Xe10, MAME, NP2kai | draws faster than the Xe10; the pace (T98) comes after this release, under a device-timing option |
| [Character generator](#character-generator) | port and window access | Xe10, NP2kai ([`cg.md`](cg.md)) | unstable reads of some rows are fixed bytes |
| [GRCG, EGC](#graphics-planes-grcg-egc-pegc) | all four planes, tile and raster operations | Xe10, NP2kai | - |
| [PEGC](#graphics-planes-grcg-egc-pegc) | packed 256 colours, 640x400 and 640x480 | NP2kai, MAME, Xe10 | no plane mode |
| [Video output](#pixel-clock) | 24 and 31 kHz, doubled, 15 kHz 480i or 240p | Xe10 ([`video-clock.md`](video-clock.md)) | - |

### Sound

| device | implemented | follows | missing or different |
|---|---|---|---|
| [PC-9801-86](#the-pc-9801-86) | YM2608 and PCM, with the board's analog filtering | Xe10, YM2608-LLE, ymfm, NP2kai | BUSY comes only from the write queue, and no write is lost; no ADPCM-B RAM, as on the board |
| [Speak Board](#the-speak-board) | the same YM2608 with 256 KiB of ADPCM-B RAM | NP2kai, MAME, ymfm | factory jumpers only; never checked against a real board |
| [MPU-PC98II](#midi-mpu-pc98ii-and-mt32-pi) | UART and intelligent mode | NP2kai, Roland MPU-401 firmware | record, metronome and three commands do nothing |
| [MT32-Pi](#midi-mpu-pc98ii-and-mt32-pi) | MIDI out, audio in, display overlay | ao486_MiSTer | - |
| Beeper | PIT channel 1 | NP2kai, qemu-pc98 ([`interrupts.md`](interrupts.md)) | - |
| WSS/MSS 16-bit audio | no | - | the whole device |

### Storage, input and the rest

| device | implemented | follows | missing or different |
|---|---|---|---|
| [Hard disk](#hard-disk) | IDE, one or two disks, raw, HDI and fixed VHD images | NP2kai, Xe10 | no dynamic or differencing VHD |
| [CD-ROM](#cd-rom) | ATAPI drive, ISO and PCD images, CD audio | NP2kai | no CD boot, no CUE images |
| [Floppy](#floppy) | two drives, D88, raw and FDI, read, write, format | Xe10, NP2kai, MAME ([`fdc.md`](fdc.md)) | no 2HS; D88 tracks cannot grow; partial copy protection |
| DMA (uPD71071) | four channels with address bits 31:24 at `0x0E05`-`0x0E0B`, which read back with bits 6:4 set (`docs/probes/LNX-XE10-DMAHI.TXT`); the floppy controller uses it | NP2kai, Xe10 | no 16-bit, memory-to-memory or paced transfers |
| [Interrupts](#interrupts-timers-input-rtc) | two 8259A | Xe10, NP2kai, QEMU | - |
| [PIT](#interrupts-timers-input-rtc) | three channels and their mirror ports | Xe10, NP2kai, MAME | - |
| [Calendar](#interrupts-timers-input-rtc) | uPD4990A with tick interrupt | Xe10, NP2kai ([`calendar.md`](calendar.md)) | serial opcodes 4-B do not change the tick |
| [Keyboard, mouse, joypad](#interrupts-timers-input-rtc) | 8251 keyboard, bus mouse, OPNA joystick lines | NP2kai, qemu-pc98, Xe10 | - |
| Serial port | no | - | the whole device |

Reserved and open-bus ports are approximate outside the ranges the firmware uses.

## Baseline

- **Base**: `z486_MiSTer` by nand2mario, with the z486 CPU vendored as a plain copy of a fork.
- **Top of the platform**: `src/pc9821/core/pc9821_system.sv`.
- **Clock**: one core clock, `clk_sys`. The SDRAM controller runs on it too. It is 90 MHz in the
  shipping build, `base`.
- **Source folders** under `src/pc9821/`: `core/`, `video/`, `audio/`, `interrupts/`, `timers/`,
  `storage/`, `input/`, `rtc/`, `common/`.

The core boots the user's own Xe10 firmware dumps through the ITF (NEC's power-on test firmware)
and the BIOS to DOS, and runs PC-98 games on a real MiSTer.

### Simulation tiers

| tier | command | what it checks |
|---|---|---|
| unit benches | `python3 tools/bench.py --all` | each device against its reference |
| CPU | `bash tests/pc9821/run_z486_suite.sh` | the z486 programs; also see [Dhrystone](dhrystone-numbers.md) |
| diagnostic boot | `bash tests/pc9821/run_boot.sh` | the in-tree test ROM (`tests/pc9821/diagnostic/`, no NEC code) through the loader to a picture; its cycle count is a canary |
| integrated disk | `PC98_PACK=<pack> bash tests/pc9821/run_userdisk.sh <image>` | the real firmware and a disk image to the boot sector at `1FC0:0000`; skips loudly without its inputs |

## I/O access timing

`io_access_cycles` in `pc9821_iobus.sv` charges each port access a time from one of two tables. The
OSD's **CPU IO port timing** field (`status[79]`) picks the table at run time. The measurement background is
in `todo/capture-pending/xe10-io-timing-egc.md`.

- **Fast**, the default: the shortest access the bus allows, except two writes the firmware's own
  timing tests need.
  - A write to `0x005F`, the I/O-wait port, is posted: the CPU goes on, and the next I/O access
    waits until 1744 ns after it.
  - A PIT write takes one 2.4576 MHz tick.
- **Xe10**: the machine's measured time per port class, from the /IO rows of
  `docs/probes/XE10T-XE10.TXT`. The table subtracts the 8 clk_sys the core's CPU itself spends.
  - A 16-bit access pays one class, with no extra cycle for the high lane (`docs/probes/KIT13-XE10-MISAL2.TXT`
    `IOOW_4`, `IOIW_0`). So does a word write at lanes 1-2 of a dword.
  - A word read at lanes 1-2 pays two classes less 127 ns (`docs/probes/XE10W-XE10-MIS2RUN1.TXT`).
  - `docs/probes/IO.TXT` reads 3-5 % higher, and its EGC even read differs more. XE10T stays the
    table, because kit 2's SPEED run agrees with it.

Times are real times, not `clk_sys` counts, so the guest sees the same timing at any clock.
Benches: `tb_pc9821_io_latency_profile`, `tb_pc9821_sysclk_invariance`.

## Memory map and firmware pack

`src/pc9821/core/pc9821_memory_map.sv` translates the PC-98 ROM windows into the firmware pack:

| CPU window | pack storage |
|---|---|
| `D8000-D9FFF` with `0x053D` bit 4 set | `pack_base + 70000-71FFF`, banked by port `0x063C` |
| `E8000-F7FFF` | `pack_base + 10000-1FFFF` |
| `F8000-FFFFF`, ITF bank | `pack_base + 00000-07FFF` |
| `F8000-FFFFF`, BIOS bank | `pack_base + 20000-27FFF` |
| `FFFF8000-FFFFFFFF` | the same selected 32 KiB bank |

`tools/images/pack_layout.py` owns the pack layout. The pack also holds the font (`FONT.ROM`) at
offset `0x80000` and the YM2608 rhythm image at `0x49000`. Both come from the user.

The image is the YM2608 die ROM with the two halves of each byte swapped: the reader takes the high nibble first.

**A zero-filled rhythm image is not silence.** Each all-zero ADPCM-A nibble steps +2, so every drum
becomes a loud sawtooth. `build_pack.py` warns about it. `check_pack.py` fails a pack that lacks an
image its dump folder holds.

**SDRAM layout.** `pack_base` is the largest guest RAM the installed module supports. It does not
move when the guest RAM size changes, and it survives an OSD reset. Above the pack sit the sound
board's 256 KiB, the EMS page, the BIOS-top shadow and 512 KiB of PEGC VRAM: 2 MiB in all. The
256 KiB of planar graphics VRAM is in block RAM.

**RAM size.** The OSD list is `16M,32M,64M,96M,1M,2M,4M,8M`, so that position 0, the default, is
16 MB. `pc9821_osd.sv` maps positions to size codes. The size is sampled at every OSD reset.

- A 128 MB module offers up to 96 MB, a 64 MB module 32 MB, a 32 MB module 16 MB.
- A config file written with another list order selects a different size. A 1 MB guest cannot boot
  the Xe10 BIOS and looks like a dead core. `tools/mister/mister_load.sh` warns about such a file.

### ROM banks and the window selectors

`F8000-FFFFF` has ten states: eight ROM banks chosen by port `0x043F` (`0xE0 | bank << 1`), and the
ITF or the top BIOS bank chosen by port `0x043D`. The caches are flushed only when the state changes.

Port `0x00F0` reads the machine ID, measured as `0xA9` (`docs/probes/PORTS.TXT`). Its bits 5 and 6
follow the [drives](#ide-layout). The core models the Xe10 only. OSD status bits 31:28 are unused: a saved
configuration can hold an old value there, which the core ignores.

### Address-map details

| range | this core, as on the machine |
|---|---|
| `A5000-A7FFF` | a hole: reads FF, drops stores (`docs/probes/VRAM.TXT` `A600`; the rest of the range is [not captured](../../todo/capture-pending/tram-gap-a5000.md)) |
| `C0000-D7FFF` | open bus; `CC000-CFFFF` holds the sound board's ROM |
| `D8000-D9FFF` | the IDE option ROM while port `0x053D` bit 4 is set, else open bus (`docs/probes/LNX-XE10-D8RAM.TXT`) |
| `DA000-DBFFF` | IDE work RAM while port `0x1E8E` enables it, else open bus |
| `E0000-E7FFF` | the fourth graphics plane in 16-colour mode, the PEGC registers in 256-colour mode, else open bus |
| `F00000-F7FFFF` | PEGC VRAM while `0x043B` bit 2 is clear |
| `F80000-F9FFFF` | open bus while `0x043B` bit 2 is clear |
| `FA0000-FFFFFF` | a mirror of `A0000-FFFFF` while `0x043B` bit 2 is clear |

Open bus reads `0xFF` and ignores writes. With `0x043B` bit 2 set, 15-16 MiB is RAM
(`docs/probes/KIT2-XE10-RISKY-43B.TXT`).

### Cache contract

The device windows `A0000-FFFFF`, their `FA0000-FFFFFF` mirror and the high aliases are uncached and
ordered. The PEGC linear window `F00000-F7FFFF` is kept out of both caches as well ([`z486-local-patch.md`](z486-local-patch.md)). `80000-9FFFF` is ordinary cacheable RAM. Every RAM read miss allocates a cache line, so
these rules keep the caches correct:

- The data cache is write-through and does not allocate on a write.
- Every ROM bank or gate change flushes both L1 caches, about 136 cycles.
- Every accepted DMA write invalidates its line through the CPU's snoop port.
  `pc9821_cpu_bus_bridge` holds the snoop while the CPU clock is gated, and the DMA controller waits
  for a held snoop before its next write. The hold is one deep, so removing the wait loses a snoop.
- Nothing but the CPU and those DMA writes changes cacheable RAM.
- `PROTECT_UMA_ROM` stays 0. Set to 1 it would write-protect graphics plane 3.

`tools/check/check_cpu_domain.py` checks the wiring.

## Video

### Text and the GDCs

**Text.** The text layer draws 80- and 40-column ANK, kanji pairs and user characters over the
graphics, with colour, reverse, underline, blink, cursor and the simple-graphics cells. A write to
the `0xA4` display page acts at once and can tear, as on the machine.

**Raster.** Line and frame lengths, porches and VSYNC width come from the guest's SYNC parameters
(`pc9821_crtc.sv`), not from constants. The BIOS default is 848x440 total, 640x400 visible, about
56.4 Hz. The shortest line is 90 characters, the Xe10's floor, not NP2kai's 100.

**Graphics GDC.** It implements:

- SCROLL partitions 1-4 in planar mode (1-2 in PEGC 256-colour packed mode; [`known-differences.md`](known-differences.md)),
  display START and STOP, and CSRFORM line repeat, which doubles a 640x200 picture;
- the WRITE commands, and figures: dot, line, arc, rectangle, character and area fill, with the four
  raster operations through the plain, GRCG or EGC path;
- a 16-entry command FIFO, the DRAWING status bit and the five-byte cursor read-back;
- RESET (00, 01, 09), byte WDAT under the whole MASK, and RDAT from the planes ([`gdc.md`](gdc.md)).

A character draw starts 2.24 us after its command, with DRAWING clear until then
([`trade-candidates.md`](trade-candidates.md) T103). `tb_pc9821_gdc2_figure_xe10` replays the Xe10's
figure captures, and arcs match it dot for dot; `tb_pc9821_gdc2_raw_xe10` replays its figures from raw D, D1, D2 and
DM. Evidence is in [`gdc.md`](gdc.md).

**Port `0x09A0`** reads the graphics GDC state picked by the index last written, `01` before any write. Indexes
00, 06, 0B, 0C, 0E and 0F read FF, and the GDC clock shows at bit 1 of index 09 only
(`docs/probes/KIT14-XE10-Q9A0.TXT`, `docs/probes/KIT15-XE10-Q9A0R.TXT`, `docs/probes/RDBACK.TXT`).

### Character generator

Ports `0xA1` and `0xA3` set the code, `0xA5` the row and `0xA9` reads or writes the pattern. The
window at `A4000-A4FFF` shares them. One-byte codes read the ANK font. Two-byte codes with a masked
low byte of `0x56` or `0x57` read the user characters. The rest read the kanji in `FONT.ROM`.
A write needs the unmasked low byte to match; a read masks it to `0x7F`.

**8x8 font.** With MODE FF1 bit 3 (port `0x68`) clear, one-byte codes draw the 8x8 font and every glyph
line covers two raster lines, so a kanji shows its upper half (UNDOC98 port 0x68). The CG window and
`0xA9` follow the bit: a one-byte code reads its 8x8 glyph in rows 0-7 and its simple-graphics blocks in rows
8-15. Port `0x68` reads KAC at bit 7 and 0 at bit 5 (`docs/probes/KIT14-XE10-FF1C.TXT`, W0B).

### Graphics planes, GRCG, EGC, PEGC

Port `0xA4` selects the displayed page and `0xA6` the page the CPU sees. The four planes sit behind
one datapath, `pc9821_gvram`, at `A8000` blue, `B0000` red, `B8000` green and `E0000` intensity. The
GRCG and the EGC are clients of it.

**200-line graphics.** With MODE FF1 bit 4 (port `0x68`) set, graphics show on the even raster lines only and
the odd ones carry text over black. Cleared, a 200-line mode's odd line repeats the one above, because its
CSRFORM LR shows each row twice (undoc98 `io_disp.txt` 0068h). The odd line is not fetched while the bit is set.
The OSD's `200-line mode` = `Doubled` then shows the line above on it, as NP2kai's skipline with skiplight
255 does: `pc9821_gvram_scan` keeps the previous line's buffer. The Xe10 shows the same under CSRFORM LR 2
and LR 1, and the graphics GDC's ZOOM display factor repeats no line (`docs/probes/LINE200-XE10.TXT`).

- **Palette index** (`0xA8`): the 16-colour and 256-colour modes each keep their own index. The
  16-colour index reads back as four bits.
- **Palette levels**: a 4-bit analog palette step n gives 17n on 8 bits, and digital and text white equal analog
  15 (`docs/probes/LNX-XE10-RGBDAC-decode.txt`, a capture code, not a voltage; `tb_pc9821_video_mixer`). The
  256-colour palette's 8 bits a gun pass through; the Xe10's depth there is not measured.
- **GRCG**: a read with `0x7C` bit 7 set is a tile compare, in tile and read-modify-write modes alike.
  Evidence: `docs/probes/KIT13-XE10-GDCMH.TXT` (C0, C1, CE, 40), `docs/probes/XAUTO2-XE10-GDCM.TXT`.
- **EGC**: one 16-bit datapath steps through the four planes, and commits a whole word at once
  (T41). It gives the same results as a parallel engine (`tb_pc9821_egc_serial_equiv`), with two
  exceptions that follow the Xe10 (`docs/probes/XAUTO2-XE10-GVST.TXT`):
  - with the reserved colour selector 11, a word or byte store takes the foreground colour, as selector 10
    (`docs/probes/KIT15-XE10-BS11.TXT`);
  - a byte access that loads the pattern register loads the whole word (T102).

  Once a run has fed or produced a unit, only a write to `0x4AE` re-arms the shifter; a word write arms it with
  all sixteen length bits. A write to `0x4AC` then changes the shift for the rest of the run, and `0x4AD` and
  `0x4AF` change nothing (`docs/probes/KIT15-XE10-SHRA2.TXT`). A `0x4AC` write before the run's first unit
  re-arms with the new shift. NP2kai re-arms on all four.
  On the Xe10 a `0x4AA` write under selector 00 lands in the pattern register; the core drops it, as NP2kai
  (`todo/probe-corrections/xauto-split-steps.md` (b)).

  The EGC file `0x4A0`-`0x4AF` is write-only; a read returns FF (`docs/probes/PORTS.TXT`). The Xe10 froze once
  in a run of byte reads at `0x4A2` (`docs/probes/KIT13-XE10-EGCF2.TXT:104`, `ROW EGCF R8_04A2E`). The
  `XE10D /EGCH` rows did not bring it back: 1 048 576 reads a row at `0x4A2` in states A and E, `0x4A8` and a
  word at `0x4A0`, in kit 14 step 43, kit 15 step 22 and three attended power-on boots, 21 million reads with
  no stall and no NMI (`docs/probes/KIT15-XE10-ATT-EGCH1.TXT`-`EGCH3.TXT`). The core never stalls a read.

  It stays faster than the Xe10's EGC (`tb_pc9821_egc_xe10_pace`).
- **PEGC**: the registers at `0xE0000`, the bank windows, the packed display and its 256-entry
  palette. Packed stores go to SDRAM through a byte-combining buffer, which needs the module's
  [DQM wiring](sdram.md#dqm-wiring).

**The 640x480 256-colour mode** runs on the 31 kHz raster; Windows 95's PC-9821 driver uses it. The
packed line stride comes from the slave GDC's PITCH, and the visible height is the taller of the two
GDCs' windows. Each line fetch must finish inside one 31 kHz line, 2860 clk_sys at 90 MHz
(`tb_pc9821_pegc_480`, `tb_pc9821_sdram_bw`). Strides are in
[`gdc.md`](gdc.md#graphics-gdc-draw-pitch-display-stride-and-the-im-bit).

### Pixel clock

Everything the guest sees runs on `clk_sys`, gated by an exact dot enable (`pc9821_dot_ce`). Port
`0x09A8` bit 0 selects the rate:

| bit 0 | raster | machine | core |
|---|---|---|---|
| 0 | 24 kHz | 400/19 MHz, assumed | 21 052 631 Hz |
| 1 | 31 kHz | 25 168 031 Hz, measured (`docs/probes/CRT31K.TXT`) | 25 168 037 Hz |

The probed horizontal blank, 208/848 of a line, supports the assumed 24 kHz rate. The constants live
only in `src/pc9821/video/pc9821_vclk_pkg.sv`.

The picture leaves on `CLK_VIDEO`, a fractional PLL that runs at an exact multiple of the dot rate,
so analog pixels and syncs do not jitter. `pc9821_vpll_ctl` retunes it when the rate changes. It
starts at the 24 kHz setting, so a core load retunes nothing. A retune that does not finish in 5 ms
resets the PLL and tries again. `pc9821_video_out` carries the dots across in a FIFO.

`video_off` is tied to 0: a 1 blanks HDMI under `MISTER_FB`. PLL settings and derivations are in
[`video-clock.md`](video-clock.md), and every clock crossing in
[`clock-domains.md`](clock-domains.md).

### Analog video converter

The OSD's **Analog video** field picks the output. Both converters are built in every preset.

| setting | output | module and build option |
|---|---|---|
| Native | 24 kHz, or 31 kHz when the guest selects it | - |
| Doubled | each line twice, 49.7 kHz | `pc9821_line_doubler`, `--vga-dbl` |
| 15kHz | 240p while the guest shows 200-line graphics, 480i at 15.71 kHz otherwise | `pc9821_interlacer`, `--vga-tv` |
| 15kHz (240p) | 240p at 15.69 kHz, the even lines only | the same |

A 31 kHz picture is never doubled. `forced_scandoubler=1` in `MiSTer.ini` turns Native into Doubled.
Composite and S-Video come from the framework's encoder, fed by the 15 kHz picture
([`build.md`](build.md)).

## Sound

The OSD's **Sound board** field fits one of two boards, latched at reset. Both use the vendored
YM2608 in `src/opna/`, at ports `0x188`-`0x18E`, on IRQ12 (INT5), clocked at 7.9872 MHz. Our changes
to the chip RTL are in [`opna-vendoring.md`](opna-vendoring.md).

Three rules of the mix:

- The FM and ADPCM sum clamps once, where the chip clamps it. The six-drum sum wraps at 16 bits, as
  on the die.
- The SSG volume law is the die's table. Its level against the FM is set from paired recordings
  (`docs/probes/SNDTEST-balance-2026-09-25.txt`).
- The rhythm samples are a [runtime input](#memory-map-and-firmware-pack).

### The PC-9801-86

**Extension enable.** `0xA460` bit 0 opens the extended bank. While it is clear, the core drops the
writes the Xe10 drops: the rhythm registers `0x10`-`0x1F`, `0x22`, `0x29`, `0xB4`-`0xB7`, and every
write through `0x18C`/`0x18E`. Closing it stops no note that is already playing
(`docs/probes/PCMVOL3-steps-XE10.txt`, `RHYEN-steps-XE10.txt`; `tb_pc9821_opna_extend`).

**Register `0x29`.** Bit 7, 0 at reset, lets a key command name channels 4-6. While it is clear, a key
for channel 4 plays channel 1. Bits 4-0 gate the interrupt per flag, as a level, from the moment of
the write.

**Register `0x27`.** An enable bit gates only the setting of its timer flag. A flag already up keeps
the interrupt up (`tb_pc9821_opna_opnirq`).

**Status port `0x188`.** Bits 6:2 repeat those of the last byte the board returned from
`0x18A`, `0x18C` or `0x18E`, and so does bit 6 of `0x18C`, which the chip leaves undriven. A
closed `0x18A` read that the board answers FF leaves them (`tb_pc9821_opna_st188`). Bit 6 of `0x18C` does
not always hold on the Xe10: one read of the captures dropped it
([`opna-busy-write-loss`](../../todo/audio/opna-busy-write-loss.md) point 5).

**BRDY at idle.** `0x110` masks EOS, BRDY and ZERO from reset. Once `0x110 <- 00` unmasks them,
`0x18C` reads BRDY (08) while the ADPCM-B unit is idle (`docs/probes/LNX-XE10-SND-BUSYBITS-decode.txt`
MSK).

**Joystick.** Register `0x0E` answers the joystick lines only while `0x0F` bit 6 is clear.

**ADPCM-B.** The board has no sample RAM. Writes through `0x108` still move the address and set the
end flag, and a read after a write returns the byte written. Outside memory mode (`0x100` bit 5
clear) every later read returns it too. Programs play samples by feeding bytes
from the CPU (`0x100` = `80`). The chip takes the held byte at each byte slot. A program that
resets the flag and then writes gets two bytes in per take, and garbles, as on the Xe10
(`docs/probes/ADPCMB2-steps-XE10.txt`, `tb_pc9821_opna_adpcmb_cpu`).

**DAC data `0x10E`/`0x10F`.** A write sets no flag in `0x18C`, with the flag mask set or clear
(`docs/probes/LNX-XE10-SND-DACADC-decode.txt`).

**PCM.** `src/pcm86/` is programmed I/O, not DMA. `0xA466` bits 7:5 count sample words: 2 bytes in the 16-bit
formats, 1 in the 8-bit ones. In 16-bit stereo a lone byte past full leaves bit 7 set and bit 5 clear, and the
next sets bit 5 (`docs/probes/LNX-XE10-SND-PCMST-decode.txt`, `LNX-XE10-SND-PCMODD-decode.txt` FULLD). A partial
16-bit stereo frame of 2 or 3 bytes left at the end plays as one frame and empties the FIFO
(`docs/probes/LNX-XE10-SND-PCMODD.TXT` ODD_B0; `tb_pc9821_pcm86_overflow_align`). A `0xA46A` write while playing
is not taken (`docs/probes/LNX-XE10-SND-PCMUND-decode.txt`).

### OPNA BUSY, write loss and the timers

On the machine a data write keeps the chip busy for about 25 us, and a write made during BUSY is
lost. An address write is never busy. A poll right after the data write sees BUSY in only about a
quarter of the trials (`docs/probes/XE10T-XE10-OPNA2.TXT`).

The core differs on purpose ([`policies.md`](policies.md#fixed-design-decisions)):

- Writes go into a 128-word queue. BUSY rises only when the queue is half full, and no write is lost.
- A program that ignores BUSY therefore works on the core and can fail on the machine.
- Timer loads, enables and flag resets (`0x24`-`0x26`, `0x27` bits 5-0) act at the guest's write, not
  behind the queue. So do the `0x29` interrupt enables. The CH3 mode, `0x27` bits 7-6, stays in
  order with the FM writes.
- A status read waits while an ADPCM-B control or flag write is still queued. Otherwise the guest
  would read a flag it had already reset (T77).

Benches: `tb_pc9821_opna_busy`, `tb_pc9821_opna_flagsync`, `tb_pc9821_opna_irq29_write`,
`tb_pc9821_opna_xe10_rows`. Kit 2 confirms the timer rule on hardware
(`docs/probes/KIT2-XE10-OPNA4.TXT`).

### Write timing at the YM2608

Two mechanisms in the chip decide how far apart the queue must space writes. Both come from
YM2608-LLE and agree with the `/OPNA3` captures (`docs/probes/XE10T-XE10-OPNA3*.TXT`).

- **Register select.** A select takes up to about 1.5 us to latch. Data written sooner becomes the
  address.
- **Pending level and key.** A drum level (`0x18`-`0x1D`) waits up to one 9 us turn before it is
  used, and any new select in that time drops it. The rhythm key (`0x10`) is sampled about 16-20 us
  after its write.

So the queue spaces `0x10` and `0x18`-`0x1D` like FM writes, by `DRAIN_GAP`, 216 chip clocks or
27 us. A gap sized only for the 9 us turn would still lose keys (`tb_pc9821_opna_rhythm_level`).
The core keeps writes that the chip loses when a program breaks these spacings.

### The -86's output

- `src/pcm86/pc9821_pcm86_dac.sv` plays the PCM through an 8x oversampling interpolator, as the
  board's YM3433B does (MAME `bus/pc98_cbus/pc9801_86.cpp`). It delays the PCM by 24 samples.
- `pc9821_snd86_analog.sv` models the analog stage: a first-order low-pass at 19.6 kHz on the PCM,
  then a second-order one at 19.21 kHz, Q 0.75, on the sum. `tools/gen/gen_snd86_filter.py` fits the
  corners to the Xe10's recordings (`docs/probes/XAUD-XE10-decode.txt` HF).
- The result follows every recorded row within 0.18 dB (`tb_pc9821_snd86_lineout`).
- MiSTer's own audio filter comes after the core. Its default reads -0.59 dB at 10 kHz and -7.2 dB
  at 20 kHz, so HDMI recordings roll off more than the core does.

### The Speak Board

The board follows NP2kai `cbus/boardspb.c` and MAME `bus/pc98_cbus/speakboard.cpp`; no real board has
been measured. Open points are in `todo/audio/speak-board.md`. It differs from the -86 as follows:

- `0x188` reads the merged status that `0x18C` reads.
- `0x18A` and `0x18E` read back the base-bank register file. With extended select `0x08`, `0x18E`
  reads sample memory; with `0x0F` it reads the byte last written there.
- The extended bank is open from reset. `0xA460`-`0xA46E` read `FF`, and the 86 PCM is held in reset.
- The pack's Speak Board ROM appears at `0xCC000`.
- The pan bits are not swapped: a pan-left write sounds on the left (`tb_pc9821_spb_status_pan`).

### The ADPCM-B sample RAM

`src/pc9821/audio/pc9821_adpcmb_ram.sv` keeps the Speak Board's 256 KiB in SDRAM. The chip takes a
byte six clock enables after its strobe, about 751 ns, and an SDRAM read cannot be bounded inside
that. The adapter therefore never reads SDRAM on the strobe. It keeps every word the chip can name
next in six entries: the current word, the next one, the start word, the start word a queued write
will set, word 0 and one spare.

The design rests on these rules:

- The chip's address only steps by one byte, stays, or jumps to the start address or 0. Both jump
  targets are word aligned.
- An entry holding a needed word, an unwritten byte or a pending fill is never reused
  (`tools/formal/check_spb_ram_inv.py`). An entry released at the grant would receive the old
  word's bytes.
- The board glue sends a control write (`0x100`-`0x103`) only when the words the chip can read after
  it are present. It sends a `0x108` read only when the word it can step to is present, and a
  `0x108` write only when its word has an entry.
- Playback is not gated. The next word must arrive within 144 us, eight nibbles at the highest rate.
- The chip's RAM-ready wait is a safety net. An assertion fails if it is ever used.

W is the worst time for one fill: four of the longest SDRAM requests, a refresh, the read itself, one
write in flight and 7 clk to issue. Playback needs at most 3 W.

| clk_sys | CAS | longest request (clk) | W (clk) | W (us) | chip's window (clk) | margin in 144 us |
|---|---|---|---|---|---|---|
| 25 MHz | 2 | 39 | 179 | 7.2 | 18 | 122 us |
| 50 MHz | 2 | 37 | 180 | 3.6 | 37 | 133 us |
| 90 MHz | 2 | 45 | 210 | 2.3 | 67 | 137 us |
| 100 MHz | 3 | 47 | 220 | 2.2 | 75 | 137 us |
| 120 MHz | 3 | 49 | 239 | 2.0 | 90 | 138 us |
| 133 MHz | 3 | 50 | 239 | 1.8 | 99 | 139 us |

A word that is present answers in 3 clk. `tb_pc9821_spb_ram_stress` runs all six clocks against the
real controller, and 25 and 90 MHz against an adversarial one. The guest can be held, but never the
chip: below about 55 MHz a `0x108` read can wait for a fill, and below about 40 MHz a sustained write
stream can wait for an entry.

### MIDI: MPU-PC98II and MT32-Pi

The **MPU-PC98II** answers at `0xE0D0`/`0xE0D2` on IRQ6. Every preset but `trace` builds it. It is
present only while the OSD's UART mode is MIDI or an MT32-Pi is in use. Otherwise its ports are open
bus and it is held in reset (`tb_pc9821_mpu_system`).

Intelligent mode follows NP2kai's `cbus/mpu98ii.c` sequencer: tempo, data requests, eight tracks and
the conductor. One choice follows the Roland MPU-401 1.5A firmware instead: a conductor timing
overflow lets the tracks play on. The record and metronome commands, the `0x96`/`0x97` flag and
`0xB9` are accepted and do nothing, as in NP2kai. Benches: `tb_pc9821_mpu_tempo`,
`tb_pc9821_mpu_request`, `tb_pc9821_mpu_seq`, `tb_pc9821_mpu_nmd`.

The **MT32-Pi** on the user port (`pc9821_mt32pi_link.sv`) is in use once it has answered and the
OSD's **MT32-pi** is not Off. MIDI out then goes to the Pi and the UART line stays idle. The Pi's
audio joins the mix at its own level, and its display can overlay the picture.

### Audio interface ranges

Each audio stage accepts its ports' whole range or declares a narrower one
([policies](policies.md#the-rules-that-bind-every-change), "Interfaces state what they accept").
A simulation assertion fires outside a declared range. `tools/formal/check_fir_acc_bound.py` and
`tools/formal/check_cd_phase_range.py` prove that the producers stay inside it.

| stage | accepts | largest value its producer makes |
|---|---|---|
| `pc9821_pcm86_dac` | its whole 16-bit input | - |
| `pc9821_snd86_analog` | `OPNA_PEAK` 65536, `PCM_PEAK` 98304 | `pc9821_opna` 65536, the DAC 84531 |
| `pc9821_audio_interp` | its whole 16-bit inputs; `cd_cnt < CD_WRAP` (40960) | `cdda` keeps `DIV_CNT` below 40960 |
| `pc9821_audio_mix`, `pc9821_audio_volume` | `PEAK`: -86 163840, CD-DA and MT32-Pi 81920, beeper 1536 | -86 154881, `pc9821_audio_interp` 72022, beeper 1536 |
| `pc9821_audio_out` | `IN_PEAK` 393216 | the volume stage 329217 |
| `pc9821_audio_fir_engine` | coefficients and words that keep sums within `ACCW` and, with SAT 0, the output within `OW` | checked per instance |

In the volume stage a word past 524286 would wrap its 20-bit product slice at full gain. An instance
whose `PEAK` allows that fails elaboration (`tb_pc9821_audio_volume_range`).

## Interrupts, timers, input, RTC

**Interrupts** (`pc9821_interrupts.sv`). A request latches on its edge even while masked. For most
lines it is withdrawn when the device line falls; [`interrupts.md`](interrupts.md) has the rule per
line and its evidence. A 0x64 write withdraws a pending VSYNC (IRQ2) request. An acknowledge with nothing pending returns
the spurious vector.

**PIT** (`pc9821_pit.sv`), at `0x71`-`0x77` and mirrored at `0x3FD9`-`0x3FDF`:

- A mode-3 read-back decrements by two per clock; games' calibration loops expect it.
- A mode-3 count of 1 counts as 65536 with OUT held low. In mode 2 a count of 1 reads 1 and 0 in turn, OUT low
  at 0. Evidence: `docs/probes/KIT14-XE10-PITY.TXT` (PM3C1, PM3L1, PM2C1).
- Channel 0 never loads a count in modes 1 and 5. Channels 1 and 2 load it at the write.
- A new count for a running mode-2 channel waits for the terminal count. Other modes load at the
  write. Evidence: `docs/probes/XAUTO2-XE10-IRQS.TXT`, `docs/probes/KIT13-XE10-PITX.TXT` (PRL3).
- In mode 0 the first byte of a two-byte count stops the count and takes OUT low (PRL0).
- A counter latch command before the last latch is read is ignored (PLAT).
- A control word with bit 0 set counts in BCD, down from 9999 (PBCD).

**DMA** (`pc9821_dmac.sv`), at the odd ports `0x01`-`0x1F`. The request lines idle high, and command bit 6 selects active-low
sense. After a master clear or reset the command is 00, so `0x11` bits 7:4 read F0 and an unmasked channel runs;
with `0x11 <- 40`, as the BIOS writes, they read 0 and no channel runs (`docs/probes/LNX-XE10-DMAMC2.TXT`,
`tb_pc9821_dma_regs`). The other command bits are not modelled.

**VSYNC interrupt.** Each write to port `0x64` lowers the pending request and arms one interrupt at the end of the next VSYNC pulse.

**Keyboard** (`pc9821_kbd.sv`), at `0x41`/`0x43`: HELP is on the End key. A key held through a boot
gives no event, because the framework does not report keys that are already down. The `0x9D 0x60` lamp query
reports CAPS and KANA only, never NUM (`docs/probes/KIT13-XE10-KLAMP.TXT`).

**Mouse**: the bus mouse at `0x7FD9`-`0x7FDF`, with its timer at `0xBFDB`. Port B set as an input reads FF
(`docs/probes/KIT15-XE10-DMAMS2.TXT`). The strap at `0x7FDD` reads software-DIP bank A under either bank
select (`docs/probes/LNX-XE10-BEEPSTRAP.TXT`, `tb_pc9821_mouse`).

**Joypad**: OPNA register `0x0E` (`docs/probes/JOY.TXT`). The PC-9801-118 game port at
`0x1480`-`0x1487` is a compile-time option, `GAMEPORT_118`. It is off, because the Xe10 has none.

**Calendar** (`pc9821_calendar.sv`), at ports `0x20`, `0x22` and `0x128`, with data on `0x33` bit 0
and IRQ15. It counts from MiSTer's clock. A TIME SET of any length loads the shift register, DATA passing
the 4-bit command register first, and folds digits out of range, as the Xe10's chip does
(`docs/probes/LNX-XE10-CAL40.TXT`, `docs/probes/KIT14-XE10-CALS2.TXT`). Tick and fold rules are in
[`calendar.md`](calendar.md).

**CPU Speed.** The OSD field, Full or 33 to 0.5 MHz, gates the CPU's clock. Devices keep real time.

## Storage

### Hard disk

`pc9821_ata.sv` implements IDENTIFY, CHS and LBA28 addressing, sector and multiple reads and writes,
and INITIALIZE DEVICE PARAMETERS, on IRQ9. FLUSH CACHE does nothing. A write to a read-only image is
refused before any data moves.

**Image formats** (`pc9821_hdd_image.sv`, `tb_pc9821_hdi_img`). The core sees only a file's size and
contents, never its name, so it recognises the format by content at mount:

| format | accepted when | guest data |
|---|---|---|
| HDI | 32-byte header with a zero reserved field, a header size of whole 512-byte sectors up to 1 MiB, 512-byte sectors and a valid geometry | starts after the header |
| fixed VHD | last sector is a valid `conectix` footer: type 2, no dynamic header, good checksum, size that fits | starts at 0, footer hidden |
| raw | anything else | the whole file |

An HDI's capacity is cylinders x heads x sectors, as in NP2kai, but never more than the file holds.
The drive reports not present until the check ends. The format survives an OSD reset; only an eject or
a new mount clears it.

### IDE layout

| position | device |
|---|---|
| bank 0 master (unit 0) | the hard disk, always |
| bank 1 master (unit 2) | the OSD's **IDE bank 1**: the CD-ROM, or a second hard disk |

- The field is latched at the platform reset, and changing it resets the platform. A build without
  the CD has no field and takes a second disk when one is mounted.
- Port `0xF0` bits 5 and 6 show the two drives, active low: `0x89` with both, `0xA9` with bank 1 only,
  `0xC9` with bank 0 only, `0xE9` with neither (`tb_pc9821_ide_layout`).
- The measured Xe10 answers on bank 1 because its CF card sits in the CD connector. The core uses
  its answers for a live and an empty bank, not its layout.
- NEC's CD drivers look only at bank 1's master, so DOS has no CD with a second disk selected.
- Both disks share one transfer engine. A bank selected while the other transfers reads BSY (T76).
  Each bank has its own registers (`tb_pc9821_ide_bank1_hdd`).
- How the BIOS numbers a second disk is read from its code, not captured
  (`todo/capture-pending/ide-second-disk.md`).

### CD-ROM

`pc9821_atapi.sv` is an ATAPI drive, built in every preset. It reads ISO and PCD images;
`tools/images/cue2pcd.py` converts BIN/CUE and CloneCD sets.

**Reading during CD audio.** Every DOS file read fails with "CDR101: Not ready" while a track plays.
The answer comes from the DOS CD driver, not the drive: NECCD.SYS sees audio status 0x11 and sends no
READ. It is expected on the real machine too. The drive itself serves a READ during play and plays on,
as NP2kai does. MAME and MMC drives stop the audio.

**Audio path.** `pc9821_audio_interp` rebuilds CD audio, and the MT32-Pi's, at the mixer rate. It is
flat within 0.06 dB to 20 kHz and adds about 9 samples of delay, 204 us for a CD
(`tb_pc9821_audio_interp`).

### Floppy

`pc9821_fdc.sv` and `pc9821_fdd_media.sv` implement two drives, with READ DATA, READ DELETED DATA, READ
DIAGNOSTIC, the SCAN commands, WRITE DATA, WRITE DELETED DATA, READ ID and FORMAT over DMA. Which images mount directly is in [`floppy-formats.md`](floppy-formats.md);
`tools/images/fdconv.py` converts the rest.

- The interrupt is a level. A data-port access or a reset lowers it; a completion or ready change
  raises it.
- 1.024 ms after a controller reset, the drive-poll interrupt arrives. Windows 95's driver waits for
  it.
- READ ID answers one sector period after the command (`docs/probes/XE10T-XE10-FDC.TXT`), and the first
  header after the index one index gap later, 12.1 ms of a 360 rpm turn (`docs/probes/XE10FD-XE10-F2A.TXT` and
  `-F2B.TXT`, rows `RIDRUN`).
- SEEK and RECALIBRATE show CB alone in the status register while they run, then RQM|CB|busy (`91` for unit 0)
  for 6 ARTIC ticks before the interrupt (`docs/probes/XE10FD-XE10-F2A.TXT`). Opcodes 43, 48, 87 and 8F answer
  the one byte 80. In DMA mode a CPU read of the data port takes no byte (`docs/probes/XE10FD-XE10-F2A.TXT`).
- A terminal count in the middle of a written sector pads it with zeros. A write that reaches the last
  sector without one ends with the EN error (`docs/probes/XAUTO2-XE10-FDW.TXT`).
- A disk must match the controller's 2HD or 2DD mode and the unit's speed bit, as in NP2kai.
- FORMAT writes a D88 track only inside the space the track already has in the file, and only in the disk's
  own density ([`floppy-formats.md`](floppy-formats.md)).

### Image swaps and resets

All media share one channel to MiSTer through `pc9821_block_share`. Mount state survives resets. An
MGL must list the disk images before the pack, so that the guest's only drive probe sees them.

**A hard-disk swap** while the pack is loaded resets the machine. From the swap until a reset has been
taken, every guest access to that unit fails and none reaches the new image
(`tb_pc9821_hdd_swap_window`). A second disk mounted while the CD-ROM holds bank 1 causes no reset,
and stays refused until the next one. A floppy or CD swap resets nothing.

**A reset never corrupts a write.** The image gets the whole block the guest wrote, or nothing.
MiSTer finishes a write it has latched whatever the core does, so write data must not depend on
state a reset clears (`tb_pc9821_block_reset_write`). One window is left: a guest that writes again
before MiSTer has read the old sector. Every reset source restarts or stops the CPU, so the BIOS's
start-up lies between.

**Area.** The storage modules are trimmed for logic (T37). The one visible delay is that new
geometry reaches IDENTIFY up to 96 clocks after a mount or an INITIALIZE DEVICE PARAMETERS.
`tb_pc9821_atapi_equiv` compares the CD drive with a reference copy; use it for further trimming.

## Timing and resources

The device is a Cyclone V 5CSEBA6, the DE10-Nano's. **LABs, the chip's logic blocks, run out
first**, and the shipping build fills nearly all of them. Numbers are in [`timing.md`](timing.md),
presets in [`build.md`](build.md#build-profiles), fit rules in [`fitting.md`](fitting.md). The SDRAM
controller always runs on `clk_sys`, so there is no SDRAM clock crossing.

## Hardware debug surface

| LED | lit while |
|---|---|
| `LED_POWER[0]` | the pack is loaded and the CPU released |
| `LED_DISK[0]` | a hard disk, the CD or a floppy moves data |
| `LED_USER` | a floppy moves data |

The disk and user LEDs stay lit 50 ms after the activity. Commands that only poll do not light them.
A hang before the first instruction shows as the power LED alone with no picture.

**`io_debug_status`** is the watchdog line's `ST` byte: bit 0 `rom_ready`, bit 1 `ioctl_download`,
bit 2 `cpu_run`, bit 3 the loader owns the memory, bit 4 `load_error`, bits 7:5 the RAM size code. Port
`0x0EE0` reads it only in a build with `DBG_STATUS_PORT` set. Otherwise the port is open bus, as on the
machine.

More in [`debug-instruments.md`](debug-instruments.md) and [`mister-testing.md`](mister-testing.md).

## Target machine

The target is the PC-9821Xe10, a mid-range 486 machine.

- **No PCI.** `0x0CF8`-`0x0CFF` are open bus. A host bridge there would send the BIOS down another
  IDE path.
- **Word reads of 8-bit ports** are two byte reads with their side effects. At some even ports the
  odd port is not read. The high byte is then `0xFF` (`0x30`-`0x36`, `0x40`-`0x46`, `0x7C`) or `0x00`
  (`0x26`, `0x60`-`0x7A`, `0xA0`-`0xAC`). `0x20`, `0x22` and `0x24` split. Evidence:
  `docs/probes/XE10T-XE10-AUDIT.TXT`, `docs/probes/KIT14-XE10-WIO.TXT` (WS0020).
  Bit 10 of the port number keeps both bytes, and so does bit 11 (`KIT14-XE10-WIO.TXT` W0860, W0870).
- **`0xD0`** reads `0xFF`, as on the Xe10 after a software reboot (`KIT14-XE10-WIO.TXT:25`). One cold-boot
  capture read `0x21` (`XE10T-XE10-AUDIT.TXT:67`); no device is known there, and that value is unexplained.
- **Software DIP switches** (`0x841E`-`0x8F1E`, control `0x8F1F`) are 24 bytes with parity, in two
  banks. The ITF writes them back
  and verifies them. The store, its CG mirror and the configuration record are seeded from the OSD
  at every reset and at the guest's `0x534` reboot ([`bios-setup.md`](bios-setup.md)).
- **Chipset ports** answer the captures (`docs/probes/XPORT-XE10-*.TXT`, `tb_pc9821_xport_cfg`):
  - `0x0411` is an index that reads back and `0x0413` its data. Index 00 steps through 13, 53, 93, D3
    on successive reads, and any `0x0411` write restarts it.
  - `0x0B00` is a word index that reads back and `0x0B02` its data. Index 69h reads FD.
  - `0x045F` reads 6F and `0x0430` reads 40.

Do not add hardware the Xe10 lacks to be safe. The firmware takes other paths when it finds it.

## Open hardware questions

Questions that need a capture on a real machine are in
[`todo/capture-pending/`](../../todo/capture-pending/README.md). The probes are in
[`tools/hwprobe/`](../../tools/hwprobe/README.md).

## Keeping this document honest

Update the device table in the same change as the feature. Say which reference a behaviour follows
when they differ, and say when a claim comes from reading RTL. "Verified" means a bench, a hardware
capture or a cited source shows it.

## Licensing

The project's own code and documentation are under the Apache License 2.0. `NOTICE` lists the
third-party parts, which keep their own licences. Code that survives from the original MiSTer port has
no confirmed licence yet (`todo/owner-decisions/original-port-licence.md`), so the grant covers only
the project's contributions to those files. The test programs outside z486's Apache-2.0 licence are
listed in `src/z486/LICENSE-SCOPE.md`.

**No firmware is in this tree, and none may be.** The ROMs, the font and the rhythm image are the
user's runtime inputs.
