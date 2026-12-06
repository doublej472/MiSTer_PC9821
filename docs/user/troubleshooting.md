# Troubleshooting

Common problems, by what you see, and the core's known issues. Per-title notes are in the
[compatibility list](compatibility.md).

## Black screen or no boot

| what you see | likely cause | what to do |
|---|---|---|
| black screen after the core starts | no BIOS pack loaded, or the wrong file (the core refuses a pack shorter or longer than 1 MiB and does not start) | save the pack as `games/PC9821/boot0.rom` (exactly 1,048,576 bytes) and load the core again; check **DIP Switch > Machine** is `Xe10` |
| "insert system disk" with a hard disk mounted | a SASI image (256-byte sectors) | [convert it](images.md#converting-hard-disk-images) |
| black screen with a hard disk mounted | an IDE image with 4 heads | [convert it](images.md#converting-hard-disk-images) |
| an HDI image does not boot | its header is not a whole number of 512-byte sectors (or is otherwise not accepted), so it is read as a raw image | [convert it](images.md#converting-hard-disk-images) |
| `No system files`, or a black screen, after the memory count with a hard disk mounted | a floppy that is not a boot disk in drive 1: the machine runs the floppy's own boot code, which stops there (a disk formatted on a PC/AT leaves the screen black) | eject the floppy and reset, or set **Boot order** to `SASI1` |
| a 2DD boot floppy shows a black screen | **Floppy mode** is `1M` | set it to `Auto (1M)` and reset |
| no picture on an analog VGA monitor | the monitor cannot sync to 24 kHz | set **Analog video** to `Doubled 49kHz`, or `vga_scaler=1` in `MiSTer.ini` ([Analog video](options.md#analog-video)) |

## Disks and drives

| what you see | likely cause | what to do |
|---|---|---|
| second disk listed by the BIOS but an invalid drive in DOS | not laid out as 8 heads x 17 sectors | [convert it](images.md#converting-hard-disk-images) |
| no CD-ROM drive in DOS | **IDE bank 1** is `HDD2`, or the CD driver and `MSCDEX` are not loaded | set **IDE bank 1** to `CD-ROM`; see [DOS setup](dos-windows.md#configsys-and-autoexecbat) |
| a CD plays no audio tracks | a `.bin` or `.iso` mounted on its own carries only the data track | convert the CUE/BIN set to `.pcd` ([Converting CD images](images.md#converting-cd-images)) |
| `CDR101: Not ready` while CD audio plays | the CD driver refuses file reads during audio, as on the real machine | stop the audio first; not a core fault |
| a floppy image is not in the file browser | an unlisted extension | rename it ([Formats](images.md#formats)) |
| a floppy drive stays empty after mounting | an unsupported raw size, or a Virtual98 `.fdd` | [convert it](images.md#converting-floppy-images) |
| formatting a floppy image fails (`write protected`) | a D88 image without that track, whose track is smaller than the new layout, or whose track data another track shares | format a raw `.hdm` image, or a D88 that already holds full tracks of that layout |

## Sound

| what you see | likely cause | what to do |
|---|---|---|
| drums play as a loud buzz | a pack built without the rhythm ROM | rebuild it with `OPNA_ADPCM.ROM` ([Building the BIOS pack](setup.md#building-the-bios-pack-from-your-own-dumps)) |
| a program finds no MIDI device, or plays FM instead | **UART mode** is not `MIDI`, and no MT32-Pi is answering with **MT32-pi** at `On` | set UART mode on the system page and save it, or set **MT32-pi** to `On` on the Audio page ([MIDI](hardware.md#midi)) |
| MIDI too loud or too quiet against the rest | MidiLink's synths are mixed after the core | set `FSYNTH_VOLUME` / `MUNT_VOLUME` in `MidiLink.INI` |

## DOS and Windows 95

| what you see | likely cause | what to do |
|---|---|---|
| "already running in virtual-86 mode" | a DOS extender that refuses EMM386/VEM486 | boot with `HIMEM.SYS` only |
| a general protection error from `VEM486` | an address range after `/U` | use plain `/U` ([DOS setup](dos-windows.md#configsys-and-autoexecbat)) |
| Windows 95 hangs on a 720 KB floppy | `NECCDM.SYS` not on the safe list | see [Windows 95](dos-windows.md#windows-95) |
| software runs too fast | it times itself by the CPU | lower **CPU Speed**, or try **I/O timing** `Xe10` |
| a game refuses to run, or scrolls wrongly | it expects the other GDC clock | change **GDC Clock** and reset |

## Settings

| what you see | likely cause | what to do |
|---|---|---|
| OSD changes are gone after reloading the core | not saved | **Save settings** on the system page ([Saving the settings](options.md#saving-the-settings)) |
| a DIP Switch change has no effect | the page applies at the next reset | reset the machine |
| a setting made in BIOS SETUP or by a program is lost after a reset | the core does not use SETUP: the **DIP Switch** page's settings apply again at every reset | set it on the DIP Switch page |

## Known issues

- Only the Xe10 firmware set works.
- A D88 floppy image formats a track only in the space the track already takes in the file: the image
  does not grow, so a track it lacks, or a layout bigger than the stored track, fails as write-protected.
  So does a track whose data the image shares with another track (formatting it would change both).
  Windows 95's full format of a D88 also fails as write-protected (it formats each track until the index,
  and the image needs the sector count up front); a raw `.hdm` image formats.
- Floppy copy protection is only partly modelled: the controller reports no deleted-data marks and no CRC
  errors (ST2 is always 0), READ DELETED DATA and READ TRACK act as READ DATA, READ ID returns the track
  and head registers instead of the sector's ID field, and an empty D88 track answers READ ID with the
  next track's ID. Seeks and sector reads finish in microseconds, not in the drive's rotation time (a
  turn takes 166.7 ms at 360 rpm), so a loader or protection that times a turn or counts sector IDs per
  turn sees about 1 ms (a seek from track 0 to 40 takes 164.8 ms on the machine and 172 us on the core, a
  one-sector READ DATA 166.73 ms and 1.07 ms, an eight-sector one 281.6 ms and 5.24 ms). A copy-protected title that fails its check is first tested against these.
- Floppy media details: a 2D D88 image (type 0x00) mounts but reads cylinder 0 only; a write to port
  `0x00BF` changes the interface strap; 2DD media on the 1M interface are timed at 360 rpm, not 300; and
  the tolerance of a type 0x30 disk reads at the 300 rpm setting only, never at the 360 rpm a 1.44 MB
  disk needs.
- An HDI image is read as raw (and does not boot) if its header is not a whole number of
  512-byte sectors, its first four bytes are not zero, it declares 256-byte sectors, or a geometry
  field is zero or out of range; convert such an image.
- The BIOS SETUP menu is not used: settings SETUP or any program writes last only until the next
  reset, then the **DIP Switch** page's settings apply again. SETUP items for hardware the core
  lacks (built-in PCM sound, serial port, window accelerator, power management) do nothing; the
  sound board is the one the OSD's **Sound board** selects.
- The character-generator window reads rows 0x58 and 0x5D-0x5F of the user-character codes as
  fixed bytes; on the real machine their odd page and port reads return unstable, CG-RAM-like data.
- Three read-back details of the YM2608 differ from the machine: bits 6-4 of the status at port
  0x188, the first read of 0x18A after start-up, and port 0x18E with 0x18C = 0F, which moves between
  runs on the machine and reads 00 on the core. The sound itself is unaffected.
- The core reads each line of the graphics screen one line ahead of the display. A graphics write
  to a line that has already been read shows from the next frame; on the real machine, which reads
  graphics memory as it scans, it can show in the same frame. Only effects timed to the beam
  within a line or two can see the difference.
- The 31 kHz text shift (the text-mode setting that moves the text layer by dots) is stored and
  reads back but does not move the text, and the two-byte cell of the simple-graphics text codes
  is drawn as an ordinary kanji.
- Booting directly from a CD is not supported; a CD title that comes with a boot floppy starts
  from it with the CD mounted.
- `PATACD.SYS` rejects some direct driver calls (IOCTLs) while reading files and playing CD audio;
  see the [compatibility list](compatibility.md).
- A few titles do not take input at their first menu; their entries in the
  [compatibility list](compatibility.md) say which.
- No PC key gives VF3-VF5, and VF2 is on F12, which opens the MiSTer menu.
- In MiSTer release 20261010, the Japanese keyboard's ろ (`_`) key arrives as カナ, toggling kana
  input; this is fixed in the next Main_MiSTer release.
- Three details of the PC-9801-86 PCM buffer differ from the machine, each seen only by software
  that ignores the buffer's status port: the port shows a written byte at once, where the machine
  shows it one or two reads later; an odd last byte written past a full buffer is stored, where the
  machine leaves it out of the buffer memory; and playback started on an empty buffer never plays
  old buffer memory, which the machine did in one of three trials.
- The Speak Board is fitted only at its factory jumpers (ports `0x188`, INT5, option ROM at
  `0xCC000`); software set up for its other jumpers (ports `0x088`, INT0/4/6, ROM at `0xC8000`,
  `0xD0000`, `0xD4000` or none) does not find it, and it cannot be fitted beside the PC-9801-86.
  The board's EMS memory, its line input and recording, and its Surround VR are not implemented.
  Without a Speak Board ROM the pack builder puts the PC-9801-86's `SOUND.ROM` in the board's
  window at `0xCC000`, as NP2kai does; it is NEC's ROM, not the board's, so software that checks for
  the Speak Board's own ROM may not find it. A pack built without either reads `FF` there.
- Not implemented: 16-bit WSS/MSS audio, the RS-232C serial port, the 15 kHz display mode, the
  monochrome graphics mode, and the PEGC's plane-mode drawing engine (the packed 256-colour mode
  works). The 31 kHz
  mode has not yet been checked on an analog VGA monitor.

Behaviour the real machine shares is not listed as an issue: for example, while a CD audio track
plays `NECCD.SYS` refuses file reads (`CDR101: Not ready`), as on real hardware.
