# Troubleshooting

Find what you see in the tables, then try the fix. Limits of the core itself are under
[Known issues](#known-issues). Notes on single titles are in the [compatibility list](compatibility.md).

## Black screen or no boot

| what you see | what to do |
|---|---|
| Black screen when the core starts | Check that `games/PC9821/boot0.rom` exists and is exactly 1,048,576 bytes, then [check the pack](setup.md#checking-a-pack). **Machine** on the DIP Switch page must be `Xe10`. |
| Black screen or "insert system disk" with a hard disk mounted | The image has another disk layout. [Convert it](images.md#converting-hard-disk-images). |
| `No system files`, or a black screen, after the memory count | A floppy that is not a boot disk is in drive 1. [Eject it](images.md#ejecting-an-image) and reset, or set **Boot order** to `SASI1`. |
| An HDI image does not boot | [Convert it](images.md#converting-hard-disk-images). |
| A 2DD boot floppy shows a black screen | Set **Floppy mode** to `Auto (1M)` and reset. |

## Picture

| what you see | what to do |
|---|---|
| No picture on a VGA monitor | Set **Analog video** to `Doubled 49kHz`, or set `vga_scaler=1` in `MiSTer.ini`. |
| No picture, or a rolling one, on a 15 kHz screen | Set **Analog video** to `Interlaced 15kHz`. Some cables also need [`composite_sync=1`](options.md#15-khz-screens). |
| The picture is lost on a 15 kHz screen in some programs | They use the 31 kHz mode, which such a screen cannot show. Use HDMI. |
| Black and white through S-Video or composite | Set [`vga_mode` and `composite_sync`](options.md#15-khz-screens) in `MiSTer.ini`. A PAL set may need `ntsc_mode=1`. |
| Scrolling judders on HDMI | [Match the refresh rate](options.md#smooth-scrolling-over-hdmi). |

## Disks and drives

| what you see | what to do |
|---|---|
| No CD-ROM drive in DOS | Set **IDE bank 1** to `CD-ROM` and [load the CD drivers](dos-windows.md#recommended-drivers). |
| No CD audio | [Convert the CUE/BIN set to `.pcd`](images.md#converting-cd-images). A `.bin` or `.iso` holds only the data. |
| `CDR101: Not ready` while CD audio plays | Stop the audio first. `NECCD.SYS` does this on the real machine too. |
| A floppy image is not in the file browser | [Rename it](images.md#formats). |
| A floppy drive stays empty after mounting | Rename `.fdi` to `.hdm`. [Convert](images.md#converting-floppy-images) NFD and Virtual98 images. |
| Formatting a floppy fails as write-protected | Use a [blank disk made for formatting](images.md#making-a-blank-floppy). In Windows 95, use a `.hdm`. |
| The second hard disk is an invalid drive in DOS | The image has another disk layout. [Convert it](images.md#converting-hard-disk-images). |

## Sound

| what you see | what to do |
|---|---|
| Drums sound like a loud buzz | Rebuild the BIOS pack [with the rhythm ROM](setup.md#the-rhythm-rom). |
| Loud passages crackle | Set **Output level** to `-6 dB` or `-12 dB`, and turn up the amplifier or TV. |
| The core is quieter than other cores | Set **Output level** to `0 dB`. |
| Treble is dull | [Choose a flat audio filter](options.md#audio-filter). |
| A program finds no MIDI device, or plays FM music instead | Set **UART mode** to `MIDI`, or turn **MT32-pi** `On` if you have one ([MIDI](hardware.md#midi)). |
| MidiLink music is too loud or too quiet | Set `FSYNTH_VOLUME` or `MUNT_VOLUME` in `MidiLink.INI`. |

## DOS and Windows 95

| what you see | what to do |
|---|---|
| "already running in virtual-86 mode" | Start DOS with [`HIMEM.SYS` only](dos-windows.md#exceptions). |
| General protection error from `VEM486` | Use plain `/U`, with [no address range after it](dos-windows.md#exceptions). |
| "not enough free memory" in a Koei title | Load [`VEM486.EXE /U` and `VEMEMM.SYS`](dos-windows.md#exceptions). |
| Music stops or is missing in Policenauts after the opening song | [Use the Oak CD driver](dos-windows.md#recommended-drivers). |
| Sprites are not cleared, or a game is slow or black under `EMM.SYS` | [Use `EMM386.EXE /UMB`](dos-windows.md#recommended-drivers). |
| Windows 95 hangs on a 720 KB floppy | [Add `NECCDM.SYS` to the safe list](dos-windows.md#windows-95). |
| Software runs too fast | Lower **CPU Speed**, or try **I/O timing** at `Xe10`. |
| A game refuses to run, or scrolls wrongly | Change **GDC Clock** and reset. |
| The mouse pointer moves too fast | [Set `mouse_throttle`](input.md#mouse-speed) in `MiSTer.ini`. |

## Settings

| what you see | what to do |
|---|---|
| Menu changes are gone after reloading the core | Use [**Save settings**](options.md#saving-the-settings) on the system page. |
| A **DIP Switch** change does nothing | Reset the machine. |
| A setting made in BIOS SETUP is lost after a reset | Set it on the [DIP Switch page](options.md#dip-switch-page) instead. |

## Known issues

### Machine and setup

- BIOS SETUP is not used. Settings made there, or by a program, last until the next reset. SETUP entries for
  built-in PCM sound, the serial port, the window accelerator and power management do nothing.
- Not implemented: 16-bit WSS/MSS audio, the RS-232C serial port, the machine's own 15 kHz display mode, the
  monochrome graphics mode, and the plane mode of the 256-colour hardware. The 31 kHz mode has not yet been
  checked on an analog VGA monitor.

### Picture

- The `Interlaced 15kHz` setting has [limits](options.md#15-khz-screens): no 31 kHz mode, fewer colours in
  256-colour modes, flicker in 200-line modes, and combing on HDMI.
- A graphics change made just ahead of the screen's scan can appear one frame late. Only effects timed to
  within a line or two are affected.
- In the 31 kHz mode, the setting that shifts the text layer by a few dots has no effect.
- The two-byte simple-graphics text characters are drawn as ordinary kanji.

### Floppy disks

- Copy protection is only partly supported, so some protected originals fail their check. The core reports no
  deleted-data marks or CRC errors. It also does not return the sector IDs stored on the disk or support full
  track reads.
- Seeks and reads finish much faster than on a real drive. Software that times the disk's rotation can fail.
- A D88 image cannot grow when it is formatted: see [Making a blank floppy](images.md#making-a-blank-floppy).
  Tracks that share data in the file cannot be formatted either.
- 2D images in D88 format mount, but only their first cylinder can be read.
- 2DD disks in a drive set to 1 MB mode run at the timing of a 360 rpm drive, not 300.
- D88 images marked as type `0x30`, which some tools write for 1.44 MB disks, may not be readable.
- The disk-compare (SCAN) commands are refused, and a program that uses them may stop working.
- **Mount FDD1** and **Mount FDD2** also list `.hdi` and `.hdd` files. These are hard disks: use **Mount HDD**.

### Hard disks and CDs

- An HDI image with an unusual header or 256-byte sectors is not recognised and does not boot.
  [Convert it](images.md#converting-hard-disk-images).
- Booting from a CD is not supported. If a CD title has a boot floppy, start from that.
- Raw sector reads (READ CD), which some CD players and rippers use, are refused. Drive settings sent with
  MODE SELECT are ignored.
- `PATACD.SYS` rejects some programs' direct requests.

### Sound and MIDI

- Both sound boards are fixed at their factory settings: port `188`, INT5, sound ROM at `CC000`. Software set up
  for other settings does not find them. Only one board can be fitted at a time.
- The PC-9801-86 cannot record, and its output mute does nothing.
- The Speak Board's EMS memory, line input, recording and Surround VR are not implemented. Without
  `SPEAKBOARD.ROM` in the BIOS pack, software that checks for the board's own ROM may not find it.
- The MIDI card has no input, so programs cannot record from a MIDI keyboard.

### Keyboard and games

- In MiSTer release 20261010, the `_` (ろ) key of a Japanese keyboard switches kana input on or off. Release
  20261203 has the fix.
- VF3, VF4, VF5 and APP have no key. VF2 is on F12, which also opens the MiSTer menu.
- The Windows key did not open the Start menu in the Windows 95 installation tried.
- The keyboard identifies itself as a model with Windows keys, which the Xe10's own keyboard does not have.
- A few titles ignore input at their first menu. The [compatibility list](compatibility.md) says which.
