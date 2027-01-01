# What the core provides

The machine as you see it, and how to set up MIDI. What is missing is under
[Known issues](troubleshooting.md#known-issues).

## Machine and CPU

- **Machine**: an NEC PC-9821Xe10 running NEC's own firmware. Like the original, it has no PCI bus.
- **CPU**: 486-class, without a floating-point unit (FPU). **CPU Speed** can slow it down to 0.5 MHz.
- **Memory**: 2 MB to 96 MB, depending on [your SDRAM board](setup.md#what-you-need) (the menu also offers 1 MB, which cannot boot the Xe10 BIOS).
- **Clock**: set from MiSTer's clock.

All of the machine's settings are in [the core's menu](options.md).

## Graphics

- 640x400 in 8 or 16 colours, and the 640x200 modes
- 256 colours at 640x400 and 640x480
- The PC-98 drawing hardware games rely on: GDC, GRCG and EGC
- Japanese and Latin text in 80 or 40 columns

## Sound

Choose one of two boards with **Sound board** on the [Audio page](options.md#audio-page):

| board | what it has |
|---|---|
| **PC-9801-86**, the default | YM2608 music and drums, plus PCM sample playback |
| **Speak Board** | YM2608 music and drums, plus 256 KB of sample memory; no PCM |

Keep the default unless the software asks for a Speak Board. That board has not been compared with a real one.

The built-in beeper and CD audio work with either. If a program's sound setup asks, both
boards use port `188` (hexadecimal) and interrupt INT5.

## MIDI

The core has an **MPU-PC98II** MIDI card (port `E0D0`, INT2 / IRQ 6). It can play through an
[MT32-Pi](#mt32-pi) or through MiSTer's [MidiLink](https://github.com/bbond007/MiSTer_MidiLink). MidiLink
sends the music to a software synth (FluidSynth or MUNT), a USB MIDI device or the network.

To use MidiLink:

1. On the system page (F12, then Right), set **UART mode** to `MIDI`.
2. Save it with that page's **Save** entry.
3. Choose where MidiLink sends the music, as its own documentation describes.
4. Pick the MPU-PC98II, or "MIDI", in the program's sound setup.

Set the mode before you start a program, because changing it removes or re-inserts the card. In any other
mode programs find no MIDI card, unless an MT32-Pi is in use.

To change a software synth's volume, set `FSYNTH_VOLUME` or `MUNT_VOLUME` in `MidiLink.INI`. The core's
Audio page does not affect it.

The card has no MIDI input, so programs cannot record from a MIDI keyboard.

### MT32-Pi

An [MT32-Pi](https://github.com/dwhinham/mt32-pi) connects to MiSTer's user port, the one shaped like
USB 3, through an MT32-Pi adapter for MiSTer.

1. Connect the Pi and load the core. Once the Pi answers, its entries appear on the Audio page.
2. Leave **MT32-pi** at `On`. The MIDI card then works in any UART mode and plays through the Pi.
3. Pick the MPU-PC98II, or "MIDI", in the program's sound setup.

The Pi's sound comes back through the core. Its volume, synth and display are set by the
[MT32-Pi options](options.md#mt32-pi-options).

## Storage

- One hard disk, plus either a CD-ROM drive or a [second hard disk](images.md#a-second-hard-disk)
- Two floppy drives for 2HD, 1.44 MB and 2DD disks, which can be written as well as read

See [Disk and CD images](images.md) for the file formats.

## Input

A PC-98 keyboard (with an embedded numpad Shift layer on `Right Ctrl + /`), a bus mouse, up to four
MiSTer controllers (with selectable `Joypad`, `Keypad`, `Arrows`, `Mouse`, and `Remapped` modes), and
custom `.kmp` keymaps across keyboard, controllers, and mouse: see [Keyboard, mouse and joypad](input.md).

## Video output

- **HDMI**, through MiSTer's scaler
- **Analog VGA**: 24 kHz, or doubled to 49 kHz for VGA monitors
- **15 kHz** for TVs and RGB monitors, with S-Video and composite through the MiSTer YC board. This is an
  addition of the core, not a mode of the original machine.

To choose the right setting for your screen, see [Analog video](options.md#analog-video).

## LEDs

| LED | lights while |
|---|---|
| disk | a hard disk, CD or floppy is in use |
| user | a floppy is in use |
| power | the BIOS pack is loaded |
