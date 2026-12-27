# Documentation

Two sets of documents, for two kinds of reader.

## I want to run the core

Start with [installing and starting](user/setup.md). Nothing here needs knowledge of how the core works.

| guide | what it helps with |
|---|---|
| [Installing and starting](user/setup.md) | what you need, the BIOS pack, the SD card, the first start |
| [DOS and Windows 95](user/dos-windows.md) | setting up DOS, the recommended drivers, playing a CD title |
| [Disk and CD images](user/images.md) | formats, converting images, blank disks, mounting at start |
| [Formatting floppies](user/floppy-formatting.md) | user disks for games, DOS FORMAT, DISKCOPY, write protection |
| [Menu options](user/options.md) | every setting, and the one for your screen |
| [Keyboard, mouse and joypad](user/input.md) | the key table for both layouts |
| [What the core provides](user/hardware.md) | graphics, sound boards, MIDI, storage |
| [Compatibility](user/compatibility.md) | every tested title and what it needs |
| [Troubleshooting](user/troubleshooting.md) | fixes by symptom, and the known issues |

## I want to change the core

Start with [CONTRIBUTING.md](CONTRIBUTING.md), then [`AGENTS.md`](../AGENTS.md) for the rules and everyday commands.

### Working on it

| document | what |
|---|---|
| [Policies](dev/policies.md) | every binding rule in full, and the fixed design decisions |
| [Single-cycle events](dev/single-cycle-event-discipline.md) | the mandatory rule for pulses and strobes |
| [Repository layout](dev/layout.md) | where things are |
| [Building](dev/build.md) | the Quartus build and its profiles |
| [Fitting](dev/fitting.md) | seed sweeps, and judging timing and area |
| [Gates](dev/gates.md) | every check, as commands |
| [Testing](dev/testing.md) | what the checks prove, mutation testing |
| [Testing on a MiSTer](dev/mister-testing.md) | deploying, capturing, the regression runner |
| [Game sample](dev/game-sample.md) | the titles a release is checked on |
| [Debug instruments](dev/debug-instruments.md) | the compile-time debug output |
| [Lanes](dev/lanes.md) | working in parallel worktrees |
| [Releasing](dev/releasing.md) | the release checklist |
| [Hardware probes](../tools/hwprobe/README.md) | measuring a real PC-9821 |
| [Probe rows under Linux](dev/xe10-linux.md) | port and VRAM rows run on the reference Xe10 over SSH |

### How the core models the machine

| document | what |
|---|---|
| [Implementation status](dev/pc9821-port-status.md) | per device: what is implemented, what it follows, what is missing |
| [Known low-level differences](dev/known-differences.md) | details only a program would measure |
| [Why some titles fail](dev/title-notes.md) | diagnosed causes |
| [GDC](dev/gdc.md), [video clock](dev/video-clock.md), [character generator](dev/cg.md), [graphics memory timing](dev/gvram-timing.md) | video |
| [Interrupts](dev/interrupts.md), [calendar](dev/calendar.md), [BIOS SETUP](dev/bios-setup.md) | system devices |
| [Floppy controller](dev/fdc.md), [floppy formats](dev/floppy-formats.md) | storage |
| [SCSI-BIOS disk card](dev/scsi-bios-card.md) | a specification, not implemented |
| [Probe captures](probes/README.md) | raw output from a real PC-9821Xe10: the evidence. Never edited |

### The design

| document | what |
|---|---|
| [Timing](dev/timing.md) | the critical paths and the cuts taken |
| [Clock domains](dev/clock-domains.md) | every crossing and its constraint |
| [Trade candidates](dev/trade-candidates.md) | area or timing for latency, awaiting a decision |
| [SDRAM](dev/sdram.md), [SDRAM margin](dev/sdram-margin.md) | supported modules, and the pin timing gate |
| [Dhrystone](dev/dhrystone-numbers.md) | the CPU speed numbers the gates pin |
| [z486 CPU](dev/z486-local-patch.md), [YM2608](dev/opna-vendoring.md) | the vendored code and how to change it |

Open work is in [`TODO.md`](../TODO.md).
