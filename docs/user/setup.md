# Installing and starting the core

How to get from an empty SD card to a running machine: what you need, building the BIOS pack, where
the files go and the first start.

## What you need

- **Current MiSTer firmware.** Run the update script; older releases are not supported.
- **An SDRAM board.** Its size limits the memory the machine can have:

  | board | largest **RAM Size** |
  |---|---|
  | 128 MB: the standard two-chip board, or the MiSTer Pi's | 96 MB |
  | 64 MB, one chip | 32 MB |
  | 32 MB, one chip | 16 MB |

- **A BIOS pack** made from a PC-9821Xe10's ROMs. It is not included:
  [build it from your own dumps](#building-the-bios-pack-from-your-own-dumps).
- **A disk to start from**: a PC-98 hard-disk image with NEC MS-DOS installed, or an NEC MS-DOS boot
  floppy and a [blank hard disk](images.md#making-a-new-hard-disk).

These SDRAM boards are not supported: boards built from pairs of 8-bit chips, boards that load the
memory bus more than a two-chip 128 MB board, and any with slower, low-power, remarked or
counterfeit chips.

## Installing with the updater

Follow the setup steps of the
[PC-9821 update database](https://github.com/doublej472/PC9821_DB_MiSTer), then run `update` or
`update_all`. This installs the core and keeps it current. To install by hand, copy the core to the
place [shown below](#files-on-the-sd-card).

## Building the BIOS pack from your own dumps

You need a computer with Python 3 and a copy of this repository.

1. Put your dumps in one folder under these names, in upper or lower case:

   | file | size (bytes) | contents |
   |---|---|---|
   | `BANK0.BIN` to `BANK7.BIN` | 32,768 each | the eight ROM banks |
   | `BIOS.ROM` | 98,304 | main BIOS |
   | `FONT.ROM` | 288,768 | text and kanji font |
   | `OPNA_ADPCM.ROM` | 8,192 | the sound chip's drum samples ([needed](#the-rhythm-rom)) |
   | `SOUND.ROM` | 16,384 | optional: PC-9801-86 sound board |
   | `SPEAKBOARD.ROM` | 16,384 | optional: Speak Board; `SOUND.ROM` is used if it is missing |

2. In the repository's folder, run these two commands, with your folder in place of `DUMPS`:

   ```
   python3 tools/images/build_pack.py --dumps DUMPS --out boot0.rom
   python3 tools/images/check_pack.py --pack boot0.rom --dumps DUMPS
   ```

   The first builds the pack and the second checks it against your dumps. A `note:` line about a
   missing optional ROM is harmless.

3. Copy `boot0.rom` to `games/PC9821/` on the SD card.

### Checking a pack

One pack known to work has this SHA-256. It was built with `SOUND.ROM` and the rhythm ROM, without
`SPEAKBOARD.ROM`:

```
6dc6b7b633bd37042045cacd6f928fb2c9c98a089884d6f65e3ec3089225bb6b
```

To get yours, run `sha256sum boot0.rom`, or `certutil -hashfile boot0.rom SHA256` on Windows. A
different value does not mean a bad pack, because other optional ROMs or another dump change it. In
that case rely on `check_pack.py`.

### The rhythm ROM

The drum samples sit inside the YM2608 sound chip, so a BIOS dump does not contain them. Without
them the build prints `WARNING: no rhythm image`, and every drum plays as a loud buzz.

Supply them as `OPNA_ADPCM.ROM`, or name another file with `--rhythm FILE`. Each byte holds two
4-bit samples, the first in the high half. A Quartus `.mif` file of 8,192 8-bit words also works.

### Pack layout

`boot0.rom` is exactly 1 MiB (1,048,576 bytes). Each ROM goes to a fixed offset, and every unused
byte is `0xFF`:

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

The build tool also asks for `BANK5.BIN` and `BANK6.BIN`, which repeat the first 64 KiB of
`BIOS.ROM`.

## Files on the SD card

| file | where |
|---|---|
| the core, `PC9821Z486.rbf` (the updater adds a date to the name) | `_Computer/` |
| the BIOS pack, `boot0.rom` | `games/PC9821/` |
| disk images | anywhere; the file browser opens in `games/PC9821/` |

## First start

1. Choose **PC9821Z486** in MiSTer's **Computer** menu. The BIOS pack loads by itself.
2. Press F12 for the core's menu, choose **Mount HDD** and pick your hard-disk image. The machine
   restarts and boots from it.
3. Change any [options](options.md) you like, then [save them](options.md#saving-the-settings).

To skip step 2 next time,
[have the disk mounted at every start](images.md#starting-with-disks-already-mounted). If you see no
picture or no boot, go to [Troubleshooting](troubleshooting.md#black-screen-or-no-boot).
