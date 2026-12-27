# The Xe10 BIOS SETUP menu: where each item is stored and what it drives

This page decodes the PC-9821Xe10's SETUP menu (HELP held at power-up) from its ROM code: where each
item is stored, what the power-on firmware (the ITF) does with it, and what this core does.

The core does not use SETUP. The OSD's DIP Switch page carries the items that have an effect (see "The OSD owns
the configuration" below), and every reset writes the OSD's values back over anything SETUP stored.

**Addresses.** `BANK3@0x2EE0` is offset 0x2EE0 in the dump `BANK3.BIN`. The CPU sees a bank at `0xF8000`,
so an address of `0xF8000` or more, such as `BANK4@0xFC42D`, is a CPU address. SETUP is bank 3
0x2000-0x7FFF, called from `BANK4@0x254C`. Facts about the machine come from this code unless a capture
or reference is named.

## The OSD owns the configuration

| SETUP item | OSD field (status bit) | what the field drives |
|---|---|---|
| GDC clock | GDC Clock (32) | port 0x31 bit 7; record row 2 bit 7 |
| Text lines | Text lines (68) | port 0x31 bit 3; record row 2 bit 3 |
| Memory switch | Memory switch (69), and Boot order other than Auto | port 0x31 bit 4; 0x871E bit 5; record row 2 bit 4 |
| Floppy disk mode | Floppy mode (72:71) | 0x861E bits 1:0; record row 3 bits 1:0; 0x00BE bits 3:2 |

**Defaults.** Position 0 of each field is the value that runs the most software
([policies](policies.md#fixed-design-decisions)). It matches the measured Xe10, except that the floppy mode
is auto (1M) where the machine has 1M. Some 2DD boot disks stay black at 1M.

**When the stores are rewritten.** The record, the software-DIP bytes and their mirror are written from the
OSD:

- when a machine reset starts (OSD Reset, a hard-disk mount or eject, a core load), and again if a field
  changes while the reset is held;
- at the guest's 0x534 reboot, which is how SETUP exits (`BANK4@0x2574`) and the BIOS reboots
  (`BANK7@0xFD81F`).

A CPU reset that resumes a program (`out 0xF0`, a triple fault) rewrites nothing. An OSD change applies at
the next machine reset, not at a guest reboot. The real machine keeps these stores on battery instead.

The same step clears the length word of the port table the ITF saves in CG RAM. Without that, the ITF would
install the factory settings on every second reset: see [The saved table](#the-saved-table).

Benches: `tb_pc9821_setup_osd`, `tb_pc9821_setup_record`.

## How SETUP stores a setting

Each item writes up to three places, through the accessors at `BANK3@0x20A5-0x2321`:

1. **The configuration record**, in battery-backed CG RAM. Row n of code 0x5620 is addressed by
   `BANK3@0x2322`: A1 = 0x20 + (n >> 4), A3 = 0x56, A5 = n & 0xF. Rows 0-0xD are code 0x2056; rows 0x13 and
   0x14 are code 0x2156 rows 3 and 4. Rows 1-4 are stored inverted. A write to them recomputes the sum
   in row 0xA (`BANK3@0x21CB`).
2. **A software-DIP byte**, `0x841E` to `0x8F1E`, bank A unless noted. The writer also sets its parity
   bit: bit 0 for 0x841E, bit 4 for 0x851E, bit 7 for the rest.
3. **The software-DIP mirror** in CG RAM: code 0x0156 rows 0x00-0x0B for bank A and 0x20-0x2B for bank B.
   The ITF copies it into the ports at power-on (`BANK4@0x4439-0x4489`).

The ITF trusts the record only if rows 8 and 9 hold AA55 and rows 1-0xA sum to 0 (`BANK4@0x4677-0x46B5`).

The factory values, installed by HOME CLR (`BANK3@0x09F0-0x0AA0`):

| store | bytes |
|---|---|
| record rows 1-9 | `c1 8c 81 cd ff 00 00 aa 55` |
| record rows 0xC, 0x13, 0x14 | `8a`, `b0`, `80` |
| DIP bank A | `7c 73 76 3e dc 7f ff 7f 7f 7f 49 98` |
| DIP bank B | `8f 80 80 ...` |

## The items

Values are SETUP's own value numbers; **bold** is the factory value. Items marked * have a note below.

### Operating environment (動作環境の設定)

| item | values | stored in | on this core |
|---|---|---|---|
| 16MB system space (１６ＭＢシステム空間) * | **0 use**, 1 detach | record row 4 bit 3; 0x8F1E bit 0 | fixed at "use" |
| Sound (サウンド) | 0 not used, **2 used** | record row 4 bit 1 (1 = off); 0x841E bit 1; 0x881E bit 5 (1 = off) | fixed at "not used": [The built-in sound](#the-built-in-sound) |
| Sound interrupt channel (サウンド割り込みチャネル) | 0 INT0, 1 INT1, 2 INT41, **3 INT5** | record row 0x13 bits 5:4 | no effect: no codec |
| Microphone volume (マイクボリューム) | **0 OFF**, 1-15 | record row 0x13 bits 3:0 | no effect: no codec |
| ROM BASIC (ＲＯＭ　ＢＡＳＩＣ) | 0 not used, 1 used | record row 4 bit 7; 0x8F1E bit 5 | no reader found in the ITF; not traced |
| 2nd CCU (２ｎｄ　ＣＣＵ), refused with INT1 (`BANK3@0x206F`) | 0 not used, 1 used | record row 0xC bit 3 | no effect: no serial port |

- **16MB system space.** When set to detach, the ITF writes 04 to port 0x043B (`BANK4@0x148A`, `@0x244E`) and
  15-16 MiB becomes RAM. The core models that bit (`docs/probes/KIT2-XE10-RISKY-43B.TXT`).
- The sound interrupt is the built-in codec's, not the PC-9801-86 board's.

### DIP switch 1 (ディップスイッチ１): record row 1, 0x841E

| item | values | bit | on this core |
|---|---|---|---|
| Plasma display (プラズマディスプレイ) | 0 used, **1 not used** | 2 | no effect: port 0x42 is constant |
| Floppy drive numbering (フロッピィディスク番号) | 0 external first, **1 internal first** | 3 | no effect: internal drives only |
| Serial transfer mode (シリアル伝送モード) | 0 BCI, 1 ST2, 2 sync clock, **3 async** | 5:4; the port swaps 1 and 2 | no serial port, but 0x7FDD bits 1:0 follow the byte |
| Graphics mode (グラフィックモード) | **0 extended**, 1 basic | 7 | no effect: port 0x42 is constant |

On the machine, port 0x42 bit 4 shows the plasma bit and bit 3 the graphics bit (NP2kai `io/printif.c`
`prt_i42`), and the floppy numbering reaches port 0x94 bit 2 (NP2kai `io/fdc.c`).

### DIP switch 2 (ディップスイッチ２): record row 2, 0x851E

| item | values | bit | on this core |
|---|---|---|---|
| Terminal mode (ターミナルモード指定) | 0 terminal, **1 BASIC** | 1 | fixed at 1; nothing in the firmware tests it |
| Text lines (テキスト画面行数) | **0 25 lines**, 1 20 lines | 3 | OSD **Text lines** |
| Memory switch (メモリスイッチ) | 0 keep, **1 initialise** | 4, and 0x871E bit 5 (`BANK3@0x1581`, `@0x15F7`) | OSD **Memory switch** |
| Internal hard disk (内蔵固定ディスク) | 0 detach, **1 use** | 5 | fixed at 1: the drive layout is fixed |
| GDC clock (ＧＤＣクロック) | **0 5 MHz**, 1 2.5 MHz | 7 | OSD **GDC Clock** |

The bits are those of port 0x31, where bit 7 set means 2.5 MHz. Record row 2 holds them inverted: 0x0C at
2.5 MHz, the core's default, and 0x8C at 5 MHz. SETUP reads the GDC item from the record
(`BANK3@0x37A3`).

**Port 0x31 on the machine** (`docs/probes/XE10CFG-XE10-*.TXT`):

- A direct write to port 0x31 does nothing. The ITF's writes (`BANK4@0x46A9`, `@0x4AE3`) are ignored too.
- Bit 4 follows bit 5 of a bank-A 0x871E write, with no parity check.
- A bank-A 0x851E write stores only its bit 4, and puts its other bits on port 0x31. So 0x851E reads 02,
  whatever SETUP holds.
- After a reboot or a SETUP change, port 0x31 is SETUP's setting again.

The core does the same, starting from the OSD's switches at every reset and 0x534 reboot
(`tb_pc9821_msw_hold`). Where the machine keeps the setting between boots is not measured
(`todo/capture-pending/bios-setup-items.md`).

**Who reads it.** Power-on reads the text lines from bit 3 (`BANK7@0x5952-0x5968`, `BANK4@0x2695`). The IDE
ROM treats bit 5 as the hard-disk switch (`BANK3@0x2F5`); if it is clear, the ROM removes the drives from
0:055D (`BANK3@0x324`) and the BIOS asks for a system disk.

### DIP switch 3 (ディップスイッチ３): record row 3, 0x861E

| item | values | bit | on this core |
|---|---|---|---|
| Floppy disk mode (フロッピィディスクモード) * | 0 640K, 1 auto (640K), **2 1M**, 3 auto (1M) | 1:0 | OSD **Floppy mode** |
| Floppy motor control (フロッピィモータ制御) | 0 off, **1 on** | 3, inverted in the port | no effect: no motor |
| DMA clock (ＤＭＡクロック) | 0 fast, **1 compatible** | 4 | no effect: port 0xF4 bit 0 reads back the last write (`KIT15-XE10-DMAMS2.TXT:30`), the transfer rate is not modelled |
| CPU mode (ＣＰＵモード) | **0 High**, 2 Low | record row 0x14 bits 7/2; 0x8E1E bit 4; 0x8F1E bit 2 | no effect: 0x063F is latched only; use the OSD's CPU Speed |

**Floppy disk mode.** Port 0x00BE bits 3:2 read the two bits back, so the choice survives power-on and
selects the interface (`BANK4@0x1B55`, `BANK7@0x5982-0x598A`). A boot device named in the memory switches
overrides it (`BANK7@0x5991-0x59A9`). Measured (`XE10CFG-XE10-CFG*.TXT`, `FDMODE-XE10-FDM*.TXT`):

| mode | 0x861E | 0x00BE |
|---|---|---|
| 1M | 76 | FF |
| auto (1M), the OSD default | F7 | FB |
| auto (640K) | 75 | F0 |
| 640K | F4 | F4 |

Both 640K modes put the drives on the 640 KB interface and register them as 640 KB units. The fixed modes
leave the other interface unset at power-on (`BANK7@0x7CAE`).

**Elsewhere in the ITF**: the DMA clock goes to port 0xF4 as 4 or 5 (`BANK4@0x4B54`), and CPU mode Low clears
port 0x063F bit 7 (`BANK4@0x1610`).

### Power saving (省電力の設定) and I/O devices (入出力デバイスの設定)

| item | values | stored in | on this core |
|---|---|---|---|
| Internal hard disk motor control (内蔵固定ディスク制御) | 15-60 minutes, **not set** | record row 5 bits 7:4; bank-B 0x841E bits 3:0 | no effect: no motor |
| Window accelerator (ｳｨﾝﾄﾞｳｱｸｾﾗﾚｰﾀの設定) | F00, F20, F40, F60 | record row 6 bits 1:0 | no effect: no accelerator |

### Hidden items

These have no title and are never drawn. Their setters refuse or keep the stored bit.

| stored in | note |
|---|---|
| record row 0x13 bits 6, 7 | SETUP writes chip register 0x41 bits 1/2 through 0xAC6C/0xAC6E; the core does not decode them |
| 0x841E bits 0, 1, 6 | bit 1 is the sound BIOS detach; bit 6 is fixed at 1 |
| 0x851E bits 0, 2, 6 | - |
| 0x861E bits 2, 5, 6 | bit 5 is the mouse interface mode (`BANK4@0x4AA4`, port 0x7FDB bit 6), which the core ignores; 0x7FDB reads FF in every mode word (`KIT15-XE10-DMAMS2.TXT:32`); bit 6 is fixed at 1 |
| record row 5 bits 3:0; 0x8B1E bits 5:2 | 16 values |
| record row 4 bits 2/4 with 0x8F1E bits 6/1; row 6 bit 2; row 0 bit 2; code 0x3056 row 0 bit 5 | 2 values each |

Open questions about the mouse and DMA items are in `todo/capture-pending/osd-machine-settings.md`.

## The built-in sound

SETUP's Sound item is the PC-9821 line's built-in PCM codec, not the PC-9801-86 board. Its help text says to
choose "not used" when a sound board is installed (`BANK3@0x6061`, `@0x60DF`). Measured on the Xe10:

| | Sound "used" | Sound "not used", as found |
|---|---|---|
| codec at 0x0F40-0x0F48 | answers, with or without the -86 board | reads FF |
| port 0xA460 | 0x73 | 0x40, the -86 board's |
| -86 board's YM2608 | reads FF, silent | plays |
| 0x881E | 0xDC | 0x7C |
| captures | `XE10CFG-XE10-CFGSND.TXT`, `-CFGSNX.TXT`, `SNDTEST-XE10-SND.TXT` | `XE10CFG-XE10-CFG0.TXT`, `PORTS.TXT`, `OPNA.TXT` |

This core has the -86 board and no codec, so it is the machine with Sound "not used". It stores that setting:
record row 4 is 0xCF, the factory 0xCD with bit 1 set, and 0x881E and its mirror cell are 0x7C.

**What the ITF does** (`BANK4@0x293B-0x2A71`). It reads record row 4 through port 0xA9 (`@0x2963-0x2971`).
With bit 1 set it skips the interrupt channel and gives the codec no interrupt. It then checks codec
register 0x19 (`@0x29C4-0x29D0`). On the core that reads open bus, so the ITF stops there, and port 0xA460
keeps 0x40. The core ignores the decoder ports 0x0C24, 0x0C2B and 0x0C2D and reads them as FF. The machine
reads 5C, 40 and 0F there. The -86 board does not depend on them.

## The Xe10 as found

The machine the captures come from, photographed in SETUP before any change:

| page | item | as found |
|---|---|---|
| Operating environment | 16MB system space | use |
| | Sound | not used |
| | Sound interrupt channel | INT5 |
| | Microphone volume | OFF |
| | ROM BASIC | not used |
| | 2nd CCU | used |
| DIP switch 1 | Plasma display | not used |
| | Floppy drive numbering | internal #1, #2 / external #3, #4 |
| | Serial transfer mode | async (調歩同期) |
| | Graphics mode | extended |
| DIP switch 2 | Terminal mode | BASIC mode |
| | Text lines | 25 |
| | Memory switch | initialise |
| | Internal hard disk | use |
| | GDC clock | 2.5 MHz |
| DIP switch 3 | Floppy disk mode | 1M |
| | Floppy motor control | on |
| | DMA clock | compatible |
| | CPU mode | High |
| Power saving | Internal hard disk motor control | not set |
| I/O devices | Window accelerator | F00 |

Every item is at its factory value except the GDC clock and Sound. With text lines set to 20, the DOS prompt
still showed 25 lines. Later SETUP changes and their effects are in `docs/probes/README.md` and
`todo/capture-pending/bios-setup-items.md`.

## The record and mirror as the core seeds them

These are the firmware facts behind `pc9821_cg.sv`.

**The record** (code 0x2056 rows 0-0xD):

| row | value | source |
|---|---|---|
| 0 | 04 | qemu-pc98 `roms/pc98bios/memsw.inc`, from an Xa7C9W |
| 1-9 | the factory table, with rows 2, 3 and 4 below | `BANK4@0x4924` |
| 2 | port 0x31 inverted, from the OSD | `BANK4@0x46A1-0x46AB` |
| 3 | 0x80, with bits 1:0 the floppy mode inverted | `docs/probes/XE10CFG-XE10-CFG0.TXT`, `-CFGF3`, `-CFGF1`, `-CFGF0` |
| 4 | CF, Sound "not used" | `BANK4@0x2967`; the capture's record rows read 00, a probe limit |
| 0xA | the sum byte, E6 at the OSD defaults | computed |
| 0xB, 0xC | 86, 8A | `BANK4@0x489C`, `@0x48A2` |
| 0xD | FF | `BANK4@0xFD49F` |

**The mirror** (store 0x40-0x5B; bank B from 0x40, bank A from 0x50). The ITF copies it to the ports
(`BANK4@0xFC42D`) and re-syncs it at `BANK4@0xFC824-0xFC87D`. Bank A follows `docs/probes/PORTS.TXT:258`, bank B
`BANK4@0x4818`.

**Cell 0x51 (0x851E) holds port 0x31's byte**, with bit 4 as odd parity, not the 02 that the port reads back.
The firmware writes it that way (`BANK4@0x4839-0x4849`, `BANK3@0x220B-0x221D`; qemu-pc98 `memsw.inc` agrees). It
is E3 at the OSD defaults. With 02 there, the ITF's copy would clear port 0x31 bit 5 and the IDE ROM would
detach the hard disks.

**0x871E keeps odd parity in bit 7**; the ITF checks it (`BANK4@0x46E2-0x46E9`).

### The saved table

The ITF saves a port table in CG RAM from code 0x5610 (`BANK4@0x2136-0x2192`) and keeps it while its length
word, store 0x400/0x401, is not zero (`BANK4@0x1D34-0x1D64`). Every power-on's KANJI CG-RAM test wipes the part
past code 0x5620 (`BANK4@0x0076-0x00F4`). A kept length then fails the table check, and the ITF installs the
factory DIP image (`BANK4@0x47B2`): the 1 MB floppy interface, port 0x31 = 73 and Sound "used". Clearing the
length avoids this. How the real machine's table survives its own test is not captured
(`todo/capture-pending/software-dip-store.md`).
