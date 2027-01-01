# Disk and CD images

Which images the core can mount, how to convert the others, and how to make blank disks. To install DOS
on a new disk, see [DOS and Windows 95](dos-windows.md#setting-up-dos-on-a-new-hard-disk).

## Formats

| drive | format | extension | notes |
|---|---|---|---|
| hard disk | raw | `.img` | 512-byte sectors, 8 heads x 17 sectors; [convert](#converting-hard-disk-images) any other layout |
| | HDI | `.hdi` | the same layout; a file with a 32-byte header must be [converted](#converting-hard-disk-images) |
| | VHD | `.vhd` | fixed size only, not dynamic or differencing |
| floppy | D88 | `.d88`, `.d98`, `.88d`, `.98d` | 2DD and 2HD; to format one, see [formatting floppies](floppy-formatting.md) |
| | raw | `.hdm`, `.xdf`, `.fdd` | must be one of [these sizes](#raw-floppy-sizes) |
| | FDI | rename `.fdi` to `.hdm` | 2DD, 2HD or 1.44 MB; [convert it](#converting-floppy-images) if it still does not mount |
| CD-ROM | ISO | `.iso` | data only |
| | raw CD | `.bin`, `.iso` | data only, 2352-byte sectors |
| | PCD | `.pcd` | data and CD audio; [made from CUE/BIN or CloneCD](#converting-cd-images) |

The core looks at a file's contents, so renaming it does no harm. The extension only decides whether the
file browser lists it:

- Rename `.2hd` and other raw floppy images to `.hdm`.
- Rename `.fdi` to `.hdm`. MiSTer treats `.fdi` as a ZX Spectrum disk and the drive stays empty.
- [Convert](#converting-floppy-images) a Virtual98 `.fdd`, which is not a raw image.
- Ignore `.hdi` and `.hdd` files listed under **Mount FDD1** and **Mount FDD2**. They are hard disks and
  leave the floppy drive empty.

Mounting or ejecting a hard disk restarts the machine. For HDD2 this happens only while **IDE bank 1** is
`HDD2`. Floppies and CDs can be changed while it runs.
An image over 4 GiB needs an exFAT SD card.

### Ejecting an image

Open the drive's **Mount** entry and press Backspace in the file list. On a gamepad, hold B and press A.
MiSTer shows `Unmounting the image`.

A drive with an image in it may show the image's name instead of its **Mount** label. The order stays HDD,
HDD2, CD-ROM, FDD1, FDD2.

### Raw floppy sizes

A raw image of any other size leaves the drive empty.

| type | file size (bytes) | layout (cylinders x heads x sectors x bytes) |
|---|---|---|
| 2HD 1.25 MB, the usual one | 1,261,568 | 77x2x8x1024 |
| 2HD with extra cylinders | 1,277,952 / 1,294,336 / 1,310,720 | 78, 79 or 80 cylinders |
| 2HD 1.2 MB | 1,228,800 | 80x2x15x512 |
| 2HD 1.44 MB | 1,474,560 | 80x2x18x512 |
| 2HD DMF | 1,720,320 | 80x2x21x512 |
| 2HD, 256-byte sectors | 1,025,024 | 77x2x26x256 |
| 2HD, 9 sectors | 1,419,264 | 77x2x9x1024 |
| 2DD 640 KB | 655,360 | 80x2x8x512 |
| 2DD 720 KB | 737,280 | 80x2x9x512 |

A BASIC 2DD image (80x2x16x256) is also 655,360 bytes but does not work.

## Starting with disks already mounted

MiSTer mounts these files at every start. Put them in `games/PC9821/`, beside `boot0.rom`:

| file | drive |
|---|---|
| `boot.vhd` or `boot0.vhd` (not both) | HDD |
| `boot1.vhd` | FDD1 |
| `boot2.vhd` | FDD2 |
| `boot3.vhd` | HDD2, if **IDE bank 1** is `HDD2` |

The name must end in `.vhd` whatever the format: rename an `.img`, `.hdi` or floppy image as it is. Rename
or remove the file to stop mounting it.

A floppy in FDD1 boots before the hard disk. If it is not a boot disk, the machine stops there, so use
`boot1.vhd` only for a disk you want in the drive at every start.

A CD cannot be mounted this way; use an MGL file.

## Loading with an MGL

An MGL file starts the core with chosen images mounted, like a shortcut for one game. Save it anywhere on
the SD card with a name ending in `.mgl`. This one mounts a hard disk and a CD:

```
<mistergamedescription>
	<rbf>_Computer/PC9821Z486</rbf>
	<setname>PC9821</setname>
	<file delay="1" type="s" index="0" path="game.img"/>
	<file delay="1" type="s" index="4" path="game.pcd"/>
	<file delay="1" type="f" index="0" path="boot0.rom"/>
</mistergamedescription>
```

Paths start from `games/PC9821/`. Keep the `boot0.rom` line: it loads the BIOS pack. Keep the `<setname>`
too, as it selects your saved settings. For each `type="s"` line, `index` chooses the drive:

| index | drive |
|---|---|
| 0 | HDD |
| 1 | FDD1 |
| 2 | FDD2 |
| 3 | HDD2 |
| 4 | CD-ROM |

Other cores use other numbers, so do not copy them from another core's MGL. HDD2 and the CD-ROM share a
connector: [**IDE bank 1**](#a-second-hard-disk) decides which one works.

## Converting images

Convert disk and CD images directly in your browser with the
[web disk image converter](https://pc98.doublej472.com/convert.html) (everything runs locally in the
page; files are not uploaded), or on a computer with Python 3 and a copy of this repository. Run the
Python tools from the repository's folder, then copy the result to the SD card. They never change
the original file.

### Converting CD images

Convert CUE/BIN and CloneCD sets to a single `.pcd` file. You need this for CD audio: a `.bin` on its own
holds only the data.

```
python3 tools/images/cue2pcd.py GAME.cue              # writes GAME.pcd beside it
python3 tools/images/cue2pcd.py GAME.ccd              # a CloneCD set (one session)
python3 tools/images/cue2pcd.py --batch FOLDER        # every .cue and .ccd under FOLDER
```

Only the `.pcd` goes on the SD card.

- If the tool refuses a CUE sheet because of its track numbers, renumber the tracks in order from
  `TRACK 01` and try again.
- The tool reports any Mode 2 form 2 sectors. Only the first 2048 of their 2324 bytes are kept.
- If a disc with a Mode 2 data track does not read correctly, convert it again: an early version of the
  converter stored such tracks wrongly. `--batch` rebuilds those files by itself.

### Converting floppy images

Convert NFD images, Virtual98 FDD images and FDI images that do not mount:

```
python3 tools/images/fdconv.py DISK.nfd               # writes DISK.hdm, or DISK.d88 if needed
python3 tools/images/fdconv.py DISK.nfd OUT.d88       # choose the name and format
python3 tools/images/fdconv.py --info DISK.nfd        # describe the disk; writes nothing
python3 tools/images/fdconv.py --batch FOLDER         # every .nfd, .fdi and .fdd under FOLDER
```

Some NFD images hold copy-protection data that a D88 cannot store. The tool refuses these and lists what
would be lost. `--lossy` converts them anyway, but the disk will most likely not run. Error sectors and hidden
sectors that the core can answer are kept without `--lossy`.

### Converting hard-disk images

The machine boots only from disks with 512-byte sectors, 8 heads and 17 sectors per track. Many HDI images
differ: with 256-byte sectors you see "insert system disk", and with 4 heads a black screen. Convert them:

```
python3 tools/images/pc98_hdd_convert.py OLD.hdi NEW.img     # from HDI or NHD
python3 tools/images/pc98_hdd_convert.py --info IMAGE        # show an HDI's or NHD's layout
```

For a raw image, add its layout as bytes per sector, heads and sectors per track:

```
python3 tools/images/pc98_hdd_convert.py --src-geometry 512,8,32 OLD.img NEW.img
python3 tools/images/pc98_hdd_convert.py --src-geometry 512,8,17 --info IMAGE.img
```

- An output name ending in `.img` writes a raw image, and `.hdi` writes an HDI.
- Files and partitions are kept, and checked after the conversion.
- Disks with a FAT32 partition are refused. Other non-FAT partitions are copied unchanged.
- The whole image is held in memory: a 2 GB image needs several GB of RAM.

## Making a blank floppy

Use this when a game asks for a user or save disk to format:

```
python3 tools/images/fdconv.py --new 2hd USER.d88     # 1.25 MB 2HD
python3 tools/images/fdconv.py --new 2dd USER.d88     # 640 KB 2DD
python3 tools/images/fdconv.py --new 1.44 USER.d88    # 1.44 MB
python3 tools/images/fdconv.py --new 2hd USER.hdm     # 1.25 MB as a raw image
```

DOS `FORMAT` and a game's own format command both work on these disks. Every track of a D88 blank has
room for any layout of its disk type. `--tight` makes a smaller D88 with room only for its own layout. For a
full format in Windows 95, use a raw `.hdm` image.

To give an existing D88 the same room, keeping everything on it:

```
python3 tools/images/fdconv.py --repad OLD.d88 NEW.d88
```

Step-by-step recipes are in [formatting floppies](floppy-formatting.md).

## Making a new hard disk

```
python3 tools/images/pc98_hdd_convert.py --new 500 NEW.img      # 500 MB (up to 4351)
python3 tools/images/pc98_hdd_convert.py --new 7500c NEW.img    # in cylinders (up to 65535, ~4.25 GiB)
```

A name ending in `.hdi` writes an HDI, which holds at most 4112 MB. The new disk is blank:
[partition and format it with DOS](dos-windows.md#setting-up-dos-on-a-new-hard-disk).

## A second hard disk

A second hard disk takes the place of the CD-ROM drive:

1. Choose **Mount HDD2** and pick the image. Each hard-disk unit is probed independently (raw, HDI or fixed VHD); only the 8-head, 17-sector layout is required.
2. Set **IDE bank 1** to `HDD2`. The machine restarts.

DOS gives its partitions the letters after the first disk's. To use CDs again, set **IDE bank 1** back to
`CD-ROM`. The second disk's image stays mounted but disconnected.
