# Menu options

Every entry of the core's menu. Press F12 to open it. Press Right on its first page for MiSTer's
system page, which holds **UART mode** and **Save settings**. The defaults suit most software.

## Main page

In these tables the default value comes first.

| option | values | what it does |
|---|---|---|
| **Load BIOS ROM** | | Loads a BIOS pack by hand. Not normally needed: `boot0.rom` loads at every start. |
| **Mount HDD**, **HDD2**, **CD-ROM**, **FDD1**, **FDD2** | | Inserts [an image](images.md) or [ejects it](images.md#ejecting-an-image). The `` ` `` key lists recent files. |
| **IDE bank 1** | `CD-ROM`, `HDD2` | Connects the CD-ROM drive or a [second hard disk](images.md#a-second-hard-disk). |
| **RAM Size** | `16M`, `32M`, `64M`, `96M`, `1M`, `2M`, `4M`, `8M` | Memory, up to [your SDRAM board's limit](setup.md#what-you-need). Applies at reset. (`1M` is kept in the list for hardware testing and cannot boot the Xe10 BIOS; use `2M` or larger.) |
| **CPU Speed** | `Full`, `33 MHz` to `0.5 MHz` | Slows the CPU for software that runs too fast. Speeds are approximate. |
| **CPU IO port timing** | `Fast`, `Xe10` | `Xe10` uses the real machine's port and graphics-memory speed. Try it if software still runs too fast. |
| **Controller** | `Joypad`, `Keypad`, `Arrows`, `Mouse`, `Remapped` | Maps Controller 1 to the [PC-98 joypad, keypad, arrows, or mouse](input.md#joypad-and-controller-only-play); `Remapped` applies loaded `.kmp` bindings for Controllers 1–4. |
| **Mouse speed** | `Normal`, `Slow`, `Fast` | Cursor speed for Controller 1's D-pad and left stick in `Mouse` mode. Shown only while **Controller** is `Mouse`. |
| **Load Keymap** | | Loads a 1,280-byte 2-layer [`.kmp` keymap](input.md#custom-keymaps-kmp) for keyboard, controller (1–4), and mouse remapping. |
| **Reset keymap** | | Restores the built-in US keyboard, default `Right Ctrl + /` numpad Shift layer, and default mouse/controller bindings. |
| **DIP Switch** | | Opens the [DIP Switch page](#dip-switch-page). |
| **Audio** | | Opens the [Audio page](#audio-page). |
| **Aspect ratio** | `Original`, `Full Screen`, MiSTer's custom ratios | HDMI picture shape. `Original` has square dots, as on NEC's monitors: 640x400 is 16:10 and 640x480 is 4:3. |
| **Scale** | `Normal`, `V-Integer`, `Narrower HV-Integer`, `Wider HV-Integer` | HDMI scaling. The integer settings need **Aspect ratio** at `Original`. |
| **Analog video** | `Native 24kHz`, `Doubled 49kHz`, `15kHz`, `15kHz (240p)` | The VGA port's signal: see [Analog video](#analog-video). |
| **VGA 49kHz scanlines** | `None`, `25%`, `50%`, `75%` | Darkens every other line of the `Doubled 49kHz` VGA picture. Shown only while `Doubled 49kHz` is active (or `Native 24kHz` with `forced_scandoubler=1`); HDMI is not affected (use MiSTer's video filters for HDMI scanlines). |
| **15kHz deflicker** | `Off`, `Low`, `High` | Vertical deflicker filter for 480i (`Low`: 2-tap `[1,1]/2`, `High`: 3-tap `[1,2,1]/4`). Reduces 28 Hz interline flicker on 2×2 and 3×3 pixel dithering and thin horizontal strokes; auto-bypassed in 240p. Shown only while **Analog video** is `15kHz`. |
| **15kHz H-offset** | `0`, `-12` to `+16` | Shifts the 15 kHz picture horizontally in 2-pixel steps (`+` moves right, `-` moves left) without affecting NTSC colourburst or HSYNC. Shown while **Analog video** is `15kHz` or `15kHz (240p)`. |
| **15kHz V-offset** | `0`, `-8` to `+7` | Shifts the 15 kHz picture vertically in field-line steps (`+` moves down, `-` moves up) without affecting HDMI framing. Shown while **Analog video** is `15kHz` or `15kHz (240p)`. |
| **200-line mode** | `Black lines`, `Doubled` | Older games draw 200-line graphics. The machine shows each of their lines followed by a black line. `Doubled` shows each line twice instead. Text is not affected. Applies to HDMI and the 24/49 kHz VGA modes; hidden when **Analog video** is `15kHz` or `15kHz (240p)`. |
| **Reset**, **Reset and close OSD** | | Restarts the machine. |

### Analog video

Choose the setting that matches your screen:

| screen | setting |
|---|---|
| multisync monitor that accepts 24 kHz | `Native 24kHz`, the machine's own signal (24.8 kHz, 56.4 Hz) |
| ordinary VGA monitor | `Doubled 49kHz`, each line sent twice (49.7 kHz) |
| 15 kHz RGB monitor or TV | `15kHz` |
| TV with S-Video or composite, through the MiSTer YC board | `15kHz` |
| either of these, to keep 240p for every picture | `15kHz (240p)` |
| monitor that accepts none of these | set `vga_scaler=1` in `MiSTer.ini` |

`forced_scandoubler=1` in `MiSTer.ini` also selects the doubled picture.

Some software switches to the machine's 31 kHz mode. It then leaves the VGA port at 31.5 kHz in every
setting: 70 Hz with 400 lines, 59.9 Hz with 480 lines.

#### 15 kHz screens

For a cable or set that takes composite sync, such as many SCART cables, set `composite_sync=1` in
`MiSTer.ini`. For the YC board, set:

| line in `MiSTer.ini` | for |
|---|---|
| `composite_sync=1` | always |
| `vga_mode=svideo` or `vga_mode=cvbs` | S-Video or composite |
| `ntsc_mode=1` or `ntsc_mode=2` | only for sets that need PAL-60 or PAL-M colour instead of NTSC |

What to expect:

- `15kHz` sends 240p while a program shows 200-line graphics and 480i otherwise. It switches at the start of
  a frame, so the set keeps its sync.
- 480i shows the whole 400-line picture.
- 240p is steady and shows every line of 200-line graphics. Text over those graphics loses every other line.
- `15kHz (240p)` sends 240p for every picture: 400-line pictures and most text lose every other line.
- Both have black bands above and below.
- They run at about 15.7 kHz and 56.4 Hz, not a TV's usual 59.94 Hz. Some sets may not hold it.
- A 15 kHz set cannot show the 31 kHz mode. Programs that set up their own 24 kHz timing may not
  display correctly.
- 256-colour pictures are reduced to 4096 possible colours. The 8- and 16-colour modes are exact.
- On HDMI, 480i shows combing on moving objects: alternate lines are a frame apart. Still pictures are exact.

### Smooth scrolling over HDMI

The machine runs at 56.4 Hz, so scrolling judders on MiSTer's default 60 Hz output. If your display
accepts it, match the output to the core in `MiSTer.ini`:

```
[PC9821]
vsync_adjust=1
```

The `[PC9821]` section limits the setting to this core. `vsync_adjust=2` is MiSTer's low-latency mode.
A display with variable refresh rate can use `vrr_mode` instead. The screen may blank for a moment
when a program switches between the 24 kHz and 31 kHz modes.

## DIP Switch page

These replace the machine's switches and its BIOS SETUP menu, which the core does not use.
**Changes take effect at the next reset.**

| option | values | what it does |
|---|---|---|
| **GDC Clock** | `2.5 MHz`, `5 MHz` | Graphics clock. Some games refuse to run, or scroll differently, at the wrong setting. |
| **Text lines** | `25`, `20` | Lines on the BIOS screens. DOS keeps its own 25 lines. |
| **Memory switch** | `Initialise`, `Keep` | Clears the settings made with DOS `SWITCH` at every start, or keeps them. |
| **Floppy mode** | `Auto (1M)`, `1M`, `Auto (640K)`, `640K` | Starts the drives as 1 MB or 640 KB (2DD) drives. Some 2DD boot disks need an `Auto` setting. |
| **Boot order** | `Auto`, `640K`, `1M`, `MO`, `SASI1`, `SASI2`, `SCSI` | Which drive to boot from; see below. |

**Boot order** `Auto` tries every drive. Any other value tries only that device:

| value | boots from |
|---|---|
| `640K`, `1M` | floppies in that mode, whatever **Floppy mode** says |
| `SASI1` | the first two hard disks |
| `SASI2` | the next two hard disks |
| `MO` | ATAPI drives; booting from a CD is not supported |
| `SCSI` | nothing (no SCSI board) |

With any value other than `Auto`, the memory switches are always kept.

## Audio page

| option | values | what it does |
|---|---|---|
| **Sound board** | `PC-9801-86`, `Speak Board` | The [sound card fitted](hardware.md#sound). Applies at the next reset. |
| **Output level** | `0 dB`, `-6 dB`, `-12 dB` | Volume of everything together. Lower it if loud passages crackle. |
| **Board level** | `0 dB` to `-12 dB`, `Off` | The whole sound board: music, drums and samples. |
| **Beeper** | `0 dB` to `-12 dB`, `Off` | The built-in beeper. |
| **CD audio** | `0 dB` to `-12 dB`, `Off` | CD audio tracks. |

The levels apply at once, on top of the program's own volume settings. If you lower **Output level**,
turn up the amplifier or TV to make up for it.

### MT32-Pi options

These appear only while an [MT32-Pi](hardware.md#mt32-pi) is connected.

| option | values | what it does |
|---|---|---|
| **MT32-pi** | `On`, `Off` | Sends MIDI to the Pi, or to [MidiLink](hardware.md#midi). |
| **MT32-pi level** | `0 dB` to `-12 dB`, `Off` | The Pi's volume. |
| **MT32-pi synth** | `Munt`, `FluidSynth` | The synth the Pi starts with. |
| **MT32-pi ROM** | `MT-32 v1`, `MT-32 v2`, `CM-32L` | The ROM set Munt starts with. |
| **MT32-pi SoundFont** | `0` to `7` | The SoundFont FluidSynth starts with. |
| **MT32-pi info** | `No`, `Yes`, `LCD on`, `LCD auto` | What to show on screen; see below. |

The synth, ROM and SoundFont take effect after a reset. For **MT32-pi info**:

- `Yes` shows a message when the Pi changes synth, ROM or SoundFont.
- `LCD on` shows the Pi's display in the top-left corner.
- `LCD auto` shows that display for two seconds after each change.

### Audio filter

MiSTer's default audio filter makes cymbals, hi-hats and CD audio duller than on the real machine.
For the original sound, choose a filter that is flat up to 20 kHz.

Set **Audio filter** on MiSTer's system page while this core is running, because MiSTer keeps it per
core. You can also set `afilter_default` in `MiSTer.ini`.

## System page: UART mode

Set **UART mode** to `MIDI` to connect the MIDI card to MidiLink, then save it with that page's own
**Save** entry. Do this before starting a program. The steps are under [MIDI](hardware.md#midi).

## Saving the settings

Changes last only until the core is loaded again. To keep them, choose **Save settings** on the system
page. This saves every option, including the DIP Switch and Audio pages, to `config/PC9821.CFG`.
**Reset settings** restores and saves the defaults.

Two things are not included:

- **UART mode** has its own **Save** entry.
- Mounted images are not saved.
  [Name them to mount at every start](images.md#starting-with-disks-already-mounted) instead.
