# Galf Streem intro against CPU speed

Whether this title's intro plays through or hangs depends on the effective CPU speed, in narrow windows. The cause
is a race in the game; neither the core nor NP2kai is wrong. This file is the evidence for the Galf Streem entry in
`docs/user/compatibility.md`, which recommends CPU Speed 4 MHz.

## Real PC-9821Xe10 (observation, 2026-11-07)

From the machine's own floppy drives the intro plays through with its music. The game then runs far too fast to use
its main menu. It wants a slower CPU than the Xe10's.

## Recipe

Disk A in drive 1, disk B in drive 2, booted from the floppy. Press Enter at 55, 95 and 135 s; take a screenshot about
every 20 s from 10 to 195 s.

- **GOOD:** the intro keeps changing scene: press conference, face, city, train, text screen.
- **BAD:** one or two scenes, then black to the end. Enter does nothing.

"Full" is the OSD's default CPU Speed.

## The mechanism

Found by tracing NP2kai at two bad multipliers, 52 and 30.

1. At each scene change the game loads the next song into the buffer its music driver is still reading.
2. The driver runs in the timer interrupt. If it reads a command after the load, its old pointer lands in the new song.
3. If that byte is not a valid command (0xF6 in the trace), the driver jumps into data with interrupts off, and the
   game hangs.

The CPU paces the scenes and the timer paces the music, so the CPU speed decides where the pointer is at the load. Only
some positions hang. The bad windows are deterministic, about 2-3 % wide, and not in order of speed.

## NP2kai

Base clock 2.4576 MHz, 60 emulated seconds, three runs at each multiplier.

| Multiplier | Result |
|---|---|
| 28, 29, 31, 32 | GOOD (at 29 the last frame was black and not checked) |
| 30 | BAD |
| 50, 51, 53 | GOOD |
| 52 | BAD |

## Core

Two MiSTer cards; every run uses the recipe above.

| Build | CPU Speed | Result |
|---|---|---|
| e6db0f05, seed 3 | Full | BAD on both cards, on every run; black from about 34 s |
| e6db0f05, seed 3 | 33 and 25 MHz | GOOD, 4 of 4 runs each |
| 09a16b4b, seed 2 | Full | GOOD, 7 of 7 |
| 09a16b4b, seed 2 | 33 MHz | 3 GOOD, 1 BAD (black from about 75 s) |
| 09a16b4b, seed 2 | 25 MHz | GOOD, 4 of 4 |

The hang on one 33 MHz run shows that a CPU Speed setting is not a sure workaround on every build.

Slower speeds, on the build with RBF sha256 12171e25. One card, about 245 s a run, with two more Enter presses at 175 and
215 s; the keys landed about 3 s late on every run.

| CPU Speed | Result | Intro |
|---|---|---|
| 16 MHz | GOOD, 1 run | loops every 70 s or so |
| 12 MHz | GOOD, 1 run | loops every 92 s or so |
| 8 MHz | BAD, 1 run | three scenes, then black from about 79 s with one sound held |
| 6 MHz | GOOD, 1 run | title at about 106 s, loops at about 180 s |
| 4 MHz | GOOD, 3 of 3 | title at about 158 s, no loop within the run; the three runs match |

At 16, 12 and 6 MHz Enter does not leave the intro. The loop length grows almost as 1/clock (about 47 s at 25 MHz), so the
CPU paces the intro. 4 MHz looked right by eye and never hung, which is why it is the recommended setting.

### Build changes move the window

All at Full; seed 2 unless noted.

| Build | Runs | Result |
|---|---|---|
| e6db0f05 with `clk_sys` 50 MHz (CPU about 0.56 x slower) | 5 | GOOD |
| e6db0f05 without the SDRAM write-exit trim | 3 + 1, two cards | BAD |
| c8a273ae, the commit that added the trim | 1 | BAD |
| c8a273ae without the trim | 2 | GOOD |

The fit seed does not matter: every seed tried of e6db0f05 hung at Full. The trim changes the CPU's effective speed,
which can move a build across a window; it is not the cause. One earlier build was good on one run and bad on the next
with the same bitstream, which this mechanism does not explain.
