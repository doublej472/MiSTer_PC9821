# Formatting floppies

What a floppy image needs before a game or DOS can format it, with steps for the common cases. The tool
commands run on a computer with Python 3 and a copy of this repository ([converting images](images.md#converting-images)).

## What you need

- **An image to format.** The core never makes a disk file larger, so a D88 has to leave room for the new
  layout. Blank disks from `fdconv.py --new` have that room on every track. Raw `.hdm` images can be
  formatted only with their own layout.
- **The image on the SD card** in `games/PC9821/`, or anywhere the file browser reaches.
- **A writable image.** The file must not be read-only, and a D88 must not carry its own write-protect flag.

Mount an image with F12, then **Mount FDD1** or **Mount FDD2**. Floppies can be changed while the machine
runs. Everything written goes straight into the file on the SD card.

## A game makes its own user disk

Many games ask for a user disk or save disk and format it themselves.

1. Make a blank disk of the type the game uses, usually 2HD:

   ```
   python3 tools/images/fdconv.py --new 2hd USER.d88
   ```

2. Copy `USER.d88` to `games/PC9821/`.
3. Start the game and choose its user-disk option. It asks you to put a blank disk in a drive, often drive 2,
   and may warn that the disk will be erased.
4. Press F12, choose that drive's **Mount** entry and pick `USER.d88`. Then answer the game.

Keep one user disk per game. To start again, make a new blank disk.

If the game's manual asks for a disk that already holds something, such as a copy of one of its own disks,
make a writable copy of that image with room on every track:

```
python3 tools/images/fdconv.py --repad GAME.d88 USERCOPY.d88
```

## DOS FORMAT

1. Make a blank disk: `fdconv.py --new 2hd BLANK.d88`, or `--new 2dd` for a 640 KB disk.
2. Mount it in a floppy drive.
3. Run `FORMAT` with the floppy's drive letter, for example `FORMAT B:`, or run `FORMAT` alone and pick the
   drive in its menu.
4. For a system disk that boots, add `/S`: `FORMAT B: /S`.

A raw `.hdm` blank (`--new 2hd BLANK.hdm`) also works with DOS FORMAT. Windows 95's full format works only
on a `.hdm`.

## DISKCOPY or copying to a blank disk

1. Mount the source disk in FDD1 and a blank disk of the same type in FDD2.
2. Run `DISKCOPY` with the two drive letters, source first, or copy files with `COPY`.

On your computer, copying the image file gives the same result.

## A 1.44 MB disk

```
python3 tools/images/fdconv.py --new 1.44 USER144.d88
```

Format it as a 1.44 MB disk. A 1.44 MB image cannot become a 1.25 MB disk, and a 1.25 MB image cannot become
a 1.44 MB one.

## A write-protected disk

Formatting or saving stops with a write-protect error (DOS) or a message that the disk is protected (games)
when:

- **The D88 carries its write-protect flag.** `fdconv.py --info DISK.d88` says `write-protected`. Make a
  writable copy: `fdconv.py --repad DISK.d88 DISK-RW.d88 --writable`.
- **The file is read-only on the SD card.** Clear the read-only attribute on your computer.

## What is refused, and why

The core answers these as a write-protected disk, so nothing in the file is overwritten:

- **A change of disk type.** A 2HD disk stays 2HD, a 2DD disk stays 2DD, and a 1.44 MB disk stays 1.44 MB.
  Layouts within the same type are fine. Make a new blank disk of the type you need.
- **A D88 without room for the new layout**, such as an image from elsewhere formatted with larger sectors.
  Run `fdconv.py --repad` on it first.
- **A track the image does not hold.** Blank disks hold every track a format uses.
- **Windows 95's full format of a D88.** Use a `.hdm`.
- **A raw `.hdm` formatted with another layout** (sector size, type or rate). Use a D88 instead.
