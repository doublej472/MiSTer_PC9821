# PC-9821 Xe10 core for MiSTer

This core turns a [MiSTer](https://github.com/MiSTer-devel/Main_MiSTer) into an NEC PC-9821Xe10, a
486 PC-98 from the 1990s. It runs NEC's own firmware, PC-98 MS-DOS software and Windows 95 from
hard-disk, CD-ROM and floppy images.

- **Machine**: a 486-class CPU without an FPU, with adjustable speed, and up to 96 MB of RAM
- **Graphics**: the 8-, 16- and 256-colour modes
- **Video output**: the machine's native 24 kHz picture over HDMI and analog VGA, with optional line doubling.
- **Sound**: the PC-9801-86 board or the Speak Board, CD audio, the beeper, and MIDI through MidiLink or an MT32-Pi
- **Input**: keyboard (with built-in `Right Ctrl + /` numpad Shift layer), mouse, up to 4 controllers (joypad/keyboard/mouse modes), and unified 2-layer `.kmp` remapping ([details](docs/user/input.md))
- **Extension**: a 15 kHz output for TVs and RGB monitors (RGB, S-Video or composite), 240p or 480i.
  This is an addition of the core, not a mode of the original machine.

Screenshots and videos: <https://pc98.doublej472.com>. Tested software:
[compatibility list](docs/user/compatibility.md).

## Running it

You need an SDRAM board ([which ones work](docs/user/setup.md#what-you-need)) and the
[BIOS pack](#the-bios-pack-boot0rom), which you can build from your own Xe10 / pc-9801-86 ROM dumps.

1. **Install the core.** Follow the setup steps of the
   [PC-9821 update database](https://github.com/doublej472/PC9821_DB_MiSTer), then run `update` or
   `update_all`: this installs the core and keeps it current. To install by hand, copy
   `PC9821Z486.rbf` from the [latest release](https://github.com/doublej472/MiSTer_PC9821/releases)
   to `_Computer/`.
2. **Fill the [games folder](#the-games-folder)** with `boot0.rom` and your disk images.
3. **Start the core** from MiSTer's **Computer** menu and press F12 for its menu.
4. **Mount a disk**: **Mount HDD** for a hard disk, or **Mount FDD1** and a reset for a floppy.
5. **Keep your settings** with **Save settings** (F12, then Right).

No DOS disk yet? [Set one up](docs/user/dos-windows.md#setting-up-dos-on-a-new-hard-disk).
CD titles and Windows 95 need drivers: see [DOS and Windows 95](docs/user/dos-windows.md).

## The games folder

Everything except the core itself goes in `games/PC9821/` on the SD card, where the core's file
browser opens. Only `boot0.rom` is required:

```
games/PC9821/
    boot0.rom        the BIOS pack, loaded at every start
    boot.vhd         optional: the hard disk to mount at every start
    boot1.vhd        optional: the floppy to put in drive 1 at every start
    boot2.vhd        optional: the floppy to put in drive 2 at every start
    MS-DOS.hdi       your other images, under any name,
    CDs/Disc.pcd     in folders if you like: mount them from the menu
```

The `boot` files must end in `.vhd` whatever format they hold: rename an `.img`, `.hdi` or floppy
image as it is ([details](docs/user/images.md#starting-with-disks-already-mounted)).

## The BIOS pack (`boot0.rom`)

`boot0.rom` holds the PC-9821Xe10's ROMs in one file of exactly 1 MiB (1,048,576 bytes). The core
loads it at every start and does not run without it. Put your own ROM dumps, under the names below,
in one folder and build it on a computer from a copy of this repository:

```
python3 tools/images/build_pack.py --dumps DUMPS --out boot0.rom
python3 tools/images/check_pack.py --pack boot0.rom --dumps DUMPS
```

Each ROM goes to a fixed place in the pack:

| pack address | ROM file | contents |
|---|---|---|
| `0x00000`-`0x07FFF` | `BANK4.BIN` | power-on test and startup code (ITF) |
| `0x10000`-`0x1FFFF` | `BIOS.ROM`, first 64 KiB | main BIOS, lower part |
| `0x20000`-`0x27FFF` | `BANK7.BIN` | main BIOS, top 32 KiB |
| `0x30000`-`0x30FFF` | `FONT.ROM`, bytes `0x0800`-`0x17FF` | 8x16 text font |
| `0x31000`-`0x38FFF` | `BANK0.BIN` | extended ROM |
| `0x39000`-`0x40FFF` | `BANK1.BIN` | extended ROM |
| `0x41000`-`0x48FFF` | `BANK2.BIN` | extended ROM |
| `0x49000`-`0x4AFFF` | `OPNA_ADPCM.ROM` | YM2608 rhythm (drum) samples |
| `0x70000`-`0x77FFF` | `BANK3.BIN` | IDE BIOS |
| `0x80000`-`0xC67FF` | `FONT.ROM`, whole file | text and kanji font |
| `0xC6800`-`0xCA7FF` | `SOUND.ROM` (optional) | PC-9801-86 sound BIOS |
| `0xCC000`-`0xCFFFF` | `SPEAKBOARD.ROM` (optional) | Speak Board sound BIOS |

Every other byte is `0xFF`. The build tool also asks for `BANK5.BIN` and `BANK6.BIN`, which repeat the
first 64 KiB of `BIOS.ROM`. File sizes and the rhythm ROM's format are in the
[setup guide](docs/user/setup.md#building-the-bios-pack-from-your-own-dumps).

## Supported images

| drive | files | notes |
|---|---|---|
| Hard disk | `.img` (raw), `.hdi`, `.vhd` (fixed size) | 512-byte sectors, 8 heads x 17 sectors per track |
| CD-ROM | `.iso`, `.bin`, `.pcd` | use `.pcd` for CD audio |
| Floppy | `.d88`, `.hdm`, `.xdf`, `.fdd` (raw) | 2DD and 2HD; rename `.fdi` to `.hdm` |

Convert other images on a computer with Python 3. The tools never change the original file:

| you have | run |
|---|---|
| a hard disk with another layout, or an NHD | `python3 tools/images/pc98_hdd_convert.py OLD.hdi NEW.img` |
| a CUE/BIN or CloneCD set | `python3 tools/images/cue2pcd.py DISC.cue` |
| an NFD or Virtual98 floppy | `python3 tools/images/fdconv.py DISK.nfd` |

[Disk and CD images](docs/user/images.md) covers every format, blank disks and mounting disks at start.

## Troubleshooting

| what you see | what to do |
|---|---|
| Black screen when the core starts | Check that the [BIOS pack](#the-bios-pack-boot0rom) is `games/PC9821/boot0.rom` and exactly 1,048,576 bytes, and compare it with the [checksum of a known good pack](docs/user/setup.md#checking-a-pack). |
| Black screen or "insert system disk" with a hard disk mounted | The image has another disk layout: [convert it](docs/user/images.md#converting-hard-disk-images). |
| Startup stops after the memory count | A floppy that is not a boot disk is in drive 1: [eject it](docs/user/images.md#ejecting-an-image) and reset. |
| A floppy drive stays empty after mounting | Rename `.fdi` to `.hdm`; convert NFD and Virtual98 images. |
| No picture on a VGA monitor | Set **Analog video** to `Doubled 49kHz`. |
| No CD audio | Convert the CUE/BIN set to `.pcd`; a `.bin` or `.iso` holds only the data. |
| No CD-ROM drive in DOS | Set **IDE bank 1** to `CD-ROM` and [load the CD drivers](docs/user/dos-windows.md#recommended-drivers). |
| Drums sound like a loud buzz | The BIOS pack has no rhythm ROM: [rebuild it](docs/user/setup.md#building-the-bios-pack-from-your-own-dumps). |
| Loud passages crackle | Lower **Output level** on the Audio page. |
| Software runs too fast | Lower **CPU Speed**. |
| A **DIP Switch** change does nothing | Change DIP switch settings in the OSD, then reset. |

More problems and the known issues: [Troubleshooting](docs/user/troubleshooting.md).

## More documentation

- **Using the core**: [setup](docs/user/setup.md), [menu options](docs/user/options.md),
  [images](docs/user/images.md), [DOS and Windows 95](docs/user/dos-windows.md),
  [keyboard, mouse and joypad](docs/user/input.md), [hardware and MIDI](docs/user/hardware.md)
- **Developing it**: [`AGENTS.md`](AGENTS.md) and the [documentation index](docs/README.md)

## Licence

[`LICENSE`](LICENSE) covers this project's own code and [`NOTICE`](NOTICE) lists the third-party
parts. This repository contains no NEC or Yamaha firmware and no disk images.
