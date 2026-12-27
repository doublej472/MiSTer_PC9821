# Kit 13: the unattended Xe10 session

One boot of a CF card on the Xe10, no keys, no media, no recorder or camera. 29 steps, one per boot, about
50 minutes. Each step runs on a fresh boot and ends with a software reboot. `mkkit13.py` builds the image; its
header describes the state machine.

## Building the image

```
make -C tools/hwprobe
python3 tools/hwprobe/xe10kit13/mkkit13.py --selftest
python3 tools/hwprobe/xe10kit13/mkkit13.py --base <earlier kit image> --out .build/kit13/KIT13.img
```

The base is any earlier kit's raw CF image (the Xe10 IDE layout, the DOS partition at byte 69632, the owner's
MS-DOS 6.20). It is only read: the image is a copy. The copy keeps only DOS and the system files. The image holds
NEC's DOS, so it is never committed. `--steps` prints the step table with times and the items each step settles.
`--dry` runs `AUTOEXEC.BAT` and `RUN.BAT` in a batch simulator until the done screen; `--dry --hang PITX`
freezes a step once, to check the skip and the `HUNG?` line. `--only ID,ID` builds a kit with only those steps.
`--folder DIR` writes only the `KIT13` folder.

`A:\KIT13\MANIFEST.TXT` holds the sha256 of every file on the card. Every XE10S, XE10H and XE10L-family capture
prints its identity stamp and CRCs in its header.

## The owner's part

1. Write the image to a CF card (`dd if=KIT13.img of=/dev/sdX bs=1M conv=fsync`).
2. Both floppy drives empty, no CD in the drive, the SETUP as in daily use. Plug in the card and switch on.
3. Leave the machine. The screen switches between text and graphics modes and shows stripes and noise while
   the probes write to it, and the monitor may lose the picture for a moment.
4. When the screen says **KIT 13 DONE**, switch off and bring back the card, or the whole `A:\KIT13` folder.

If nothing on the screen changes for five minutes, write down the last line, switch off, wait five seconds and
switch on. The kit skips the frozen step and carries on, and `RUNLOG.TXT` records `step nn HUNG?`. To start
again from step 1: `DEL A:\KIT13\S*.FLG` and `DEL A:\KIT13\DONE.FLG`.

Plain DOS: `CONFIG.SYS` is `FILES=20`, `BUFFERS=8` and the shell, with no HIMEM, EMM386 or sound driver.

## The steps

Read-only first, then the steps that write and put back, then the floppy block, then the steps whose state
must not reach another step. Times include a boot of about 45 s.

| # | id | command | min | settles | may leave |
|---|---|---|---|---|---|
| 1 | CFG0 | `XE10CFG`, `XE10CG4 /CG` | 2.2 | port-063f-bit3, cg-row-byte-00, xauto-split-steps (a); the kit-level snapshot | nothing |
| 2 | SHADOW | `PROBE2 /SHADOW` | 0.9 | d0000-no-rom | nothing |
| 3 | P43B | `XE10S /P43B` | 1.1 | port-043b-bit3 steps 1-2 | nothing |
| 4 | IOK | `XE10M /IOK` | 1.8 | window-access-cost | nothing |
| 5 | IRACE1 | `XE10R /IRACE` | 1.8 | intr-fall-delay | nothing (IMR, vectors put back) |
| 6 | IRACE2 | `XE10R /IRACE` | 1.8 | intr-fall-delay, a second boot | nothing |
| 7 | KCPU | `XE10K /CPU`, `XE10K /TEXT` | 3.8 | xe10t-chase64-text | nothing (TRAM put back) |
| 8 | IRQS | `XE10M /IRQS` | 1.8 | irq-entry-latency | PIT channel 0 at the BIOS rate |
| 9 | MPU2 | `XE10M /MPU2` | 1.8 | mpu-clock-to-host (skips without the card) | the MPU reset |
| 10 | PKAB | `XE10K /PKAB /AB`, `/PKAB /AB /NOSTATE` | 4.8 | gvram-store-period (d) | PEGC memory contents |
| 11 | EGCF | `XE10S /EGCF` | 1.2 | xe10-io-timing-egc (a), states A-G | nothing |
| 12 | IOPAIR | `XE10W /MISAL2`, `XE10T /TEXT` | 4.8 | xe10-io-timing-egc (b): the same binaries as the core run | GVRAM contents |
| 13 | AUDIT2 | `XE10U /AUDIT2` | 1.2 | calendar-cdo-pulse (CALW) | nothing |
| 14 | CFGWR | `XE10CFG /WR` | 1.2 | port-063f-bit3 (`/WR`) | nothing (each value put back) |
| 15 | PITX | `XE10S /PITX` | 1.2 | pit-mode3-count-1, pit-bcd, pit-running-write, irq0-control-word | nothing |
| 16 | PECHO | `XE10S /PECHO` | 0.9 | port-0149-0436-echo, a4-a6-crtc-readback, port-37-mode-word | nothing |
| 17 | KLAMP | `XE10S /KLAMP` | 1.1 | keyboard-num-lamp | nothing (lamps as found) |
| 18 | IDE2 | `IDE6402` | 0.9 | xauto-split-steps (c), ide-absent-readback (b) | nothing |
| 19 | GVSTH | `XE10H /GVST` | 2.2 | xauto-split-steps (b), egc-bg-selector-11 | nothing (GVRAM put back) |
| 20 | GDCMH | `XE10H /GDCM` | 2.2 | grcg-tcr-read | GVRAM contents |
| 21 | WIPE | `PROBE2 /WIPE` | 1.2 | probe2-wipe-rdback | GVRAM contents |
| 22 | RDBACK | `PROBE2 /RDBACK` | 1.1 | probe2-wipe-rdback | nothing |
| 23 | VSYNC | `PROBE2 /VSYNC` | 1.2 | vsync-irq2 step 2 (phase VD) | nothing |
| 24 | FDVFO | `XE10CFG /FD` | 1.2 | fdc-vfo-timer step 3 (drives empty) | nothing |
| 25 | OPNAXG | `OPNAX /G` | 1.1 | opnax-g-row-1f | OPNA timers: step 25 reads them |
| 26 | OPNIRQ | `XE10Q /OPNIRQ` | 0.9 | opnax-g-row-1f (COLD after a reboot) | OPNA timer state |
| 27 | RSTDTR | `RSTDTR` | 0.9 | z486-reset-state (the Xe10 sentinel run) | nothing (a CPU-only reset, put back) |
| 28 | EGCF2 | `XE10S /EGCF` | 1.2 | xe10-io-timing-egc (a), late in the session | nothing |
| 29 | CFG1 | `XE10CFG`, `XE10CG4 /CG` | 2.2 | the kit-level restore check, the second CG boot | nothing |

**The floppy block** (step 24) is the place for floppy steps. lane/fdc-audit owns the floppy analysis. Only
media-free steps go there while the kit runs unattended.

**New probe code in this kit** (`make -C tools/hwprobe`; every earlier binary builds byte for byte as before):

- `XE10S.COM` (`xe10t/sec_k13.inc`): `/EGCF`, `/P43B`, `/PITX`, `/PECHO`, `/KLAMP`.
- `XE10H.COM`: XE10L with the PPRS split, G11B and the extra TCR modes.
- `XE10CG4.COM`: XE10CG3 with code 0x0000 and the `CGRAW` window dumps.
- `IDE6402.COM`: IDE640 with the `IDE2`, `IDETF` and `RESTORE2` rows.

The section headers say what each row writes and how it is put back.

## The core

The image boots on the core as the hard disk. Copy it to the card as `games/PC9821/KIT13-CORE.img` (a copy: the
run writes to it) and mount it as IDE 0, or load it with an MGL:

```
<mistergamedescription><rbf>_Computer/PC9821</rbf>
<file delay="1" type="s" index="0" path="../../games/PC9821/KIT13-CORE.img"/></mistergamedescription>
```

The OSD at its defaults, with CPU IO port timing set to Xe10 and the MPU turned on for step 9. The same image runs every
step, each ending in `RBOOT /Y`. Bring back `KIT13\` from the copy.
`--only` builds a shorter core kit. Run the core first: AGENTS.md's evidence rule asks for it.

## Decoding

```
python3 tools/hwprobe/xe10kit13/mkkit13.py --report <card>/KIT13
python3 tools/hwprobe/xe10kit13/mkkit13.py --import <card>/KIT13          # docs/probes/KIT13-XE10-*.TXT
python3 tools/hwprobe/xe10kit13/mkkit13.py --import <dir> --core-build <sha>  # docs/probes/core/KIT13-CORE-<sha>-*.TXT
```

`--report` lists the hung and incomplete steps, files whose sha256 is not the MANIFEST's, every RESTORE line
whose `now` is not its `was`, and the CFG0 to CFG1 difference. Then decode each file:

- `xe10t/xe10t_decode.py`: the XE10S analysers `EGCF`, `P43B`, `PITX`, `PECHO`, `KLAMP`, and the XE10H rows in
  `GVST`.
- `xe10cfg/xe10cfg_decode.py`: `CGRAW`, CFG0 and CFG1, and `--diff`.
- `ide640/ide640_decode.py`: the `IDE2` and `IDETF` rows.
- Each existing probe's own decoder for the rest.

## Every open Xe10 item

"Yes" means a kit 13 step measures the item. "No" items are grouped into the fewest extra sessions:

- **K14 n** is step n of kit 14, the next unattended kit (`../xe10kit14/README.md`).
- **K15** is a later unattended kit. Its probe rows are not written yet.
- **ATT** is attended: keys or hands, a scratch CF, one person at the machine.
- **FD** is the floppy session with media, owned by lane/fdc-audit.
- **REC** needs the line-out recorder and the camera.
- **RISK** holds the risky or power-cycle rows. Each runs last in its own boot.
- **SET** needs SETUP changes or a fresh battery.
- **HW** needs other hardware.
- **GAME** needs the owner's game files.
- **CORE** is core-side or a decision only.

| item | kit 13 | step / reason | session |
|---|---|---|---|
| capture-pending/xe10-io-timing-egc | yes (a), (b) | 11, 28, 12. The word row in state C and the 97a74b8bf ioprobe are left out: a word read at 0x4A0 is a freeze suspect (`sec_io.inc`) | K14 38 (IOPROBE), 43 (the state-C word row) |
| probe-corrections/xauto-split-steps | yes (a), (b), (c) | 1, 29 (CGRAW), 19 (PPRS_*), 18 (IDE2) | K14 14, 15 ((b) by BG value) |
| interrupts/intr-fall-delay | yes | 5, 6 settled the slave withdraw; the section's 20 s watchdog ran out before MKS, WDM, CTM, MKM, NIL | K14 4 |
| capture-pending/egc-04a2-read-hang | no | step 28 froze in `R8_04A2E`; `/EGCH` is new code | K14 43, RISK |
| capture-pending/port-043b-bit3 | yes, steps 1-2 | 3. Step 3 (the L1 off, cold, after 10 minutes) needs a power cycle | ATT |
| capture-pending/irq0-control-word | yes | 15 (IRQ0CW) | - |
| storage/ide-absent-readback | yes (b) | 18 (IDETF) | - |
| capture-pending/port-063f-bit3 | yes | 1, 29 (reads), 14 (`/WR`) | - |
| capture-pending/window-access-cost | yes | 4 | - |
| interrupts/irq-entry-latency | yes | 8 | - |
| audio/mpu-clock-to-host | yes, with the card | 9 | K14 8 |
| video/gvram-store-period | yes (d) | 10. (b)'s row orders are not written | K14 20-24 |
| interrupts/vsync-irq2 | yes, step 2 | 23. Step 3 (phases VE, VG) is new code | K14 7 |
| storage/fdc-vfo-timer | yes, step 3 | 24. Steps 1-2 are on the core | - |
| capture-pending/opnax-g-row-1f | yes | 25, 26. `opnax.s` does not stop the timers before row 1F, although the item says it does | K14 40, 41 (the timers stopped) |
| owner-decisions/z486-reset-state | yes, the Xe10 run | 27. The decision itself is the owner's | CORE |
| capture-pending/upd4990a-time-set | no | `/CALSET` needs the skip-`qc_valid` mode and the `qc_pat` rows first | K14 13 |
| capture-pending/ata-execute-diagnostic | no | DIAGNOSTIC on device 1 and the ATAPI bank, new rows | K14 37 |
| capture-pending/irq15-line-masked | no | the k=C leg of `qs_calrow` | K14 6 |
| capture-pending/osd-machine-settings | no | step 1 needs `/DMAMOUSE`; steps 2-3 need SETUP | K14 2, SET |
| capture-pending/dma-bank-ports | no | read side: `/RDBACK` markers (new); store side: floppy | K14 10, FD |
| capture-pending/cpuedge-core-recapture | no | the wider MUL/IMUL table is new code; CPUSUITE needs HIMEM | K15, RISK |
| capture-pending/core-probe-runs, xe10t-core-run | no | core runs only | CORE |
| interrupts/pic-poll, pic-modes, pic-icw1-isr | no | new PIC rows (PL, SM/AE/LTIM, IC) | K15 |
| interrupts/dmac-master-clear, dma-above-16m | no | new `/DMAC` and DMAK 0x0E09 rows | K15 |
| interrupts/upd4990a-cdat | no | new HOLD rows | K15 |
| interrupts/mouse-irq13 | no | a new `/MOUSEI` section | K15 |
| interrupts/artic-reboot | no | a core BOOTLOG run (the Xe10 side is captured) | CORE |
| storage/ata-taskfile-multi | no | new `/IDEKI` rows | K15 |
| storage/ide-bank-select | no | needs the second disk | HW |
| storage/ata-status-answers, ata-set-features, xe10n-idek; capture-pending/ide-command-busy-read | no | write commands to a scratch CF, attended | ATT |
| audio/adpcmb-data-bus, opna-busy-write-loss, ym2608-read-map, ym2608-18a-18e, ym2608-dac-adc, ssg-extended-select | no | new OPNA rows; first touch or one per boot | K15 |
| audio/pcm86-status (ES, FILLF), pcm86-underrun-mute | no | new 86-PCM rows. pcm86-status ODD needs the recorder | K15, REC |
| audio/mpu-ir6-withdraw | no | the `IRQU` pass of `mputest` | K15 |
| video/query-09a0-31khz, egc-byte-ope-1200, gdc-csrw-wg, gdc-figure-start, mode-ff1-ank-kac (c), egc-shifter-np2kai, upd7220-dropped-commands (a, b, d) | no | new video rows | K14 35, 18, 26, 27, 34, 19, 28 36 29 |
| video/txtmode-residuals, gdc-sync-raster, mode-ff1-ank-kac (a, b), upd7220-dropped-commands (c) | no | new rows; (a, b) and ZOOM need photographs | K15, REC |
| video/cg-jis-column-zero | partly | 1 and 29 dump the 0x2100 window (CGRAW). A 0xA9 read of codes 0x2100 and 0x2180 is new code | K15 |
| owner-decisions/keyboard-fifo-overrun | no | a decision; any `/KBDK` burst row is new | CORE, K15 |
| capture-pending/keyboard-typematic, keyboard-held-keys-reset, keyboard-byte-time, mouse-counter-read | no | keys held or a mouse moved | ATT |
| capture-pending/pcmkit-shbank-pad | no | SHBANK writes 0x043F; OPNAX `/J` needs the pad | RISK, HW |
| capture-pending/fdc-msr-seek, fdc-read-data-c, fdc-read-id-index-gap, fdc-vfo-held-line, fdc-write-format, dmac-16mb-carry, e0000-dma-write, port-0cc-rdy, tram-attr-cold-boot; storage/fdc-empty-drive, fdc-n0-dtl, fdc-non-dma, fdc-ready-insert, fdc-read-id-mixed, floppy-titles-black, disk-mechanics; interrupts/dmac-active-write, dma-0439-carry; owner-decisions/fdc-read-id-ordinal | no | floppy media (tram-attr-cold-boot: a boot floppy and a power cycle; port-0cc-rdy: SETUP 640K) | FD |
| owner-decisions/fdc-2dd-on-2hd-media | no | a scratch 2HD disk, erased: `FD2DD` (`../fd2dd/RUNFD2DD.BAT`), attended | FD |
| capture-pending/beeper-level, cdda-line-level, pcm86-mf-mod-board; audio/pcm86-headroom, jt12-sustain, ym2608-prescaler-adpcm, pcm86-record-mute | no | the line-out recorder (cdda: a CD; mf: the modified board) | REC |
| capture-pending/gdc-scroll-partitions; video/display-latch-frame, graphics-200-line, text-attr-image, analog-rgb-dac | no | the camera | REC |
| capture-pending/port-043f-readback, top-window-shadow, software-reboot-reset, d8000-ram, port-0461-window, port-989x-latch | no | a write that hangs or needs a power cycle (0x043F, `/D8 WRITE`, `RISKY /461`, 0x989x) | RISK |
| capture-pending/cpusuite-triage; owner-decisions/cpusuite-silicon | no | needs HIMEM | RISK |
| capture-pending/bios-setup-items, software-dip-store, gdc-pitch-dgd-5mhz, memsw-0x79-ram-size | no | SETUP changes, the RESET button, the battery, a SIMM swap | SET |
| capture-pending/game-port, ide-second-disk; storage/atapi-*, cdrom-unverified; audio/mpu-midi-wire, mpu-uart-exit, mpu-play-mode, speak-board, sound-board-26k | no | the -118 card, a second disk, a CD (the drive is faulty), MIDI gear, other boards | HW |
| capture-pending/rwipe-voice-cut, pegc-txt-recapture | no | the owner's game files | GAME |
| video/egcd-31v-store, gdc-draw-replay; memory/dma-behind-pegc; audio/snd86-mix-resample, adpcmb-cpu-fed, pcm86-reset-values; probe-corrections/artic-read-wrap, probes-pit-mode3, xe10t-window-overhead; owner-decisions/trade-rows-raised, hygiene-vendored-cpu | no | captured already, core or bench work, or a decision | CORE |

The extra sessions in the order they settle the most:

1. **K14.** Kit 14 (`../xe10kit14/README.md`), then **K15** once its rows are written.
2. **ATT + RISK.** One attended evening. First the keys, the mouse and the scratch-CF ATA commands. Then the
   risky rows, each last in its own boot with a power cycle after it.
3. **FD.** The floppy session, from lane/fdc-audit's list.
4. **REC.** One recorded session with the camera on the screen.
5. **SET**, **HW** and **GAME** when the battery, SIMM, boards or game files are at hand.
