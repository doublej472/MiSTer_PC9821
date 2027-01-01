# PC-9821 Xe10 core for MiSTer

This is a NEC PC-9821 Xe10 core for [MiSTer](https://github.com/MiSTer-devel/Main_MiSTer). It runs
NEC's own firmware, PC-98 MS-DOS software and Windows 95 from hard-disk, CD-ROM and floppy images.

**Easy install with `update_all`**: [PC-9821 MiSTer update database (`PC9821_DB_MiSTer`)](https://github.com/doublej472/PC9821_DB_MiSTer)

- **Machine**: a 486-class CPU without an FPU, with adjustable speed, and up to 96 MB of RAM
- **Graphics**: dual uPD7220 GDCs (text and graphics), GRCG (Graphic Charger), EGC (Enhanced Graphic Charger), and PEGC (256-colour)
- **Video output**: native 24 kHz and 31 kHz output over HDMI and analog VGA (with optional 49 kHz line doubling), plus built-in 15 kHz 240p/480i conversion for RGB, S-Video, and composite displays
- **Sound**: the PC-9801-86 board or the Speak Board, CD audio, the beeper, and MIDI through MidiLink or an MT32-Pi
- **Input**: keyboard (with built-in `Right Ctrl + /` numpad Shift layer), mouse, up to 4 controllers (standard gamepad mapping with joypad/keyboard/mouse modes), and unified 2-layer `.kmp` remapping via the [web keymap configurator](https://pc98.doublej472.com/keymap.html) ([details](docs/user/input.md))

- **Gallery**: <https://pc98.doublej472.com> · [Compatibility list](docs/user/compatibility.md)
- **Web tools**: [Keymap configurator](https://pc98.doublej472.com/keymap.html) · [Disk & CD image converter](https://pc98.doublej472.com/convert.html)

## Running it

You need an SDRAM board and the
[BIOS pack](docs/user/setup.md#building-the-bios-pack-from-your-own-dumps), which you can build from your own Xe10 / pc-9801-86 ROM dumps.

1. **Install the core.** Follow the setup steps of the
   [PC-9821 update database](https://github.com/doublej472/PC9821_DB_MiSTer), then run `update` or
   `update_all`: this installs the core and keeps it current. To install by hand, copy
   `PC9821Z486_<YYYYMMDD>.rbf` from the [latest release](https://github.com/doublej472/MiSTer_PC9821/releases)
   to `_Computer/`.
2. **Fill the [games folder](#the-games-folder)** with `boot0.rom` and your disk images.
3. **Start the core** from MiSTer's **Computer** menu and press F12 for its menu.
4. **Mount a disk**: **Mount HDD** for a hard disk, or **Mount FDD1** and a reset for a floppy.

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

## Supported images

| drive | files | notes |
|---|---|---|
| Hard disk | `.img` (raw), `.hdi`, `.vhd` (fixed size) | 512-byte sectors, 8 heads x 17 sectors per track |
| CD-ROM | `.iso`, `.bin`, `.pcd` | use `.pcd` for CD audio |
| Floppy | `.d88`, `.hdm`, `.xdf`, `.fdd` (raw) | 2DD and 2HD; rename `.fdi` to `.hdm` |

Convert other images with the [web disk image converter](https://pc98.doublej472.com/convert.html),
or on the command line with Python 3. The tools never change the original file:

| you have | run |
|---|---|
| a hard disk with another layout, or an NHD | `python3 tools/images/pc98_hdd_convert.py OLD.hdi NEW.img` |
| a CUE/BIN or CloneCD set | `python3 tools/images/cue2pcd.py DISC.cue` |
| an NFD or Virtual98 floppy | `python3 tools/images/fdconv.py DISK.nfd` |

[Disk and CD images](docs/user/images.md) covers every format, blank disks and mounting disks at start.

## Troubleshooting

| what you see | what to do |
|---|---|
| Black screen when the core starts | Check that the [BIOS pack](docs/user/setup.md#building-the-bios-pack-from-your-own-dumps) is `games/PC9821/boot0.rom` and exactly 1,048,576 bytes, and compare it with the [checksum of a known good pack](docs/user/setup.md#checking-a-pack). |
| Black screen or "insert system disk" with a hard disk mounted | The image has another disk layout: [convert it](docs/user/images.md#converting-hard-disk-images). |
| Startup stops after the memory count | A floppy that is not a boot disk is in drive 1: [eject it](docs/user/images.md#ejecting-an-image) and reset. |
| A floppy drive stays empty after mounting | Convert the image to a compatible format (see [Supported images](#supported-images)). |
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
  [images](docs/user/images.md), [floppy formatting](docs/user/floppy-formatting.md),
  [DOS and Windows 95](docs/user/dos-windows.md), [keyboard, mouse and joypad](docs/user/input.md),
  [hardware and MIDI](docs/user/hardware.md)
- **Developing it**: [`AGENTS.md`](AGENTS.md), [documentation index](docs/README.md), and
  [developer docs & hardware probes (`MiSTer_PC9821_docs`)](https://github.com/doublej472/MiSTer_PC9821_docs)

## Licence

[`LICENSE`](LICENSE) covers this project's own code and [`NOTICE`](NOTICE) lists the third-party
parts. This repository contains no proprietary data.
