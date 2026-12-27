# Kit 15: the Xe10 run sheet

`mkkit15.py` builds a CF image with two folders. `A:\KIT15` holds 22 unattended steps, one per boot, about 30
minutes in all. `A:\ATT` holds the attended tests, one `RUN*.BAT` each. The machinery is kit 13's
(`tools/hwprobe/xe10kit13/mkkit13.py`): each step writes its flag before it runs and ends with `STAMP Enn` and
`RBOOT /Y`. A step that froze is skipped after a power cycle and logged `HUNG?` in `RUNLOG.TXT`. The image holds
NEC's DOS, so it is never committed.

```
python3 tools/hwprobe/xe10kit15/mkkit15.py --base .build/att1/ATT1.img --out .build/kit15/KIT15.img
python3 tools/hwprobe/xe10kit15/mkkit15.py --selftest      # the dry boots, hangs, report and import
python3 tools/hwprobe/xe10kit15/mkkit15.py --report <returned KIT15 folder>
python3 tools/hwprobe/xe10kit15/mkkit15.py --import <returned KIT15 folder>
```

## The owner's part

1. **Unattended.** Both floppy drives must be empty, with no CD and the SETUP as you use it. Boot the card and
   leave the machine until the screen says `KIT 15 DONE`. If nothing on the screen changes for 5 minutes, note
   the last line, switch off, wait 5 s and switch on.
2. **Attended**, after DONE, with a camera. At the DOS prompt type `CD \ATT`, then:
   - `RUNKAC`: 3 photographs. Each question names the picture a Y stands for.
   - `RUNGSCR`: 5 photographs, for the camera only. Each state shows its number (1/5 to 5/5); the key is
     logged but is not an answer. Kit 15's first run asked questions that were unclear, so its GSCR answers
     are not used: the photographs settle it.
   - `RUNGBLK`: 5 photographs. Each question names the picture a Y stands for.
   - `RUNMOUSE`: needs a bus mouse. A key starts each of the six states; a 3 s countdown follows, then
     `MOVE NOW` (or `HANDS OFF`) for the whole window, 1.5 to 4 s. A moving state that saw no count runs
     again, up to 3 tries.
   - `RUNEGCH 1`, `RUNEGCH 2`, `RUNEGCH 3`: each straight after a power-on.
   - `RUNP43B`: after 10 minutes on.
   - `RUNP43C`, optional: the first thing run after 10 minutes switched off.
   - `RUNP43L`: skip it unless SETUP shows a CPU cache item. The Xe10's SETUP may have none: no such item is
     in [`docs/dev/bios-setup.md`](../../../docs/dev/bios-setup.md), which lists every row seen on the machine.
   - `RUNDMA`: any formatted floppy in drive 1 or 2. The probe only reads it.

   Each question takes Y, N, any other key (unsure), or ESC (stop). RUNMOUSE asks none: a key starts a state.
3. Bring back `A:\KIT15`, `A:\ATT` and the photographs.

## The steps

Phases: R reads only, W writes and puts back (RESTORE lines), L is risky, each step in its own boot. `/VECTI` and
`/EGCH` come last.

| # | id | phase | command | todo |
|---|---|---|---|---|
| 1 | CFG0 | R | `XE10CFG` | the kit-level snapshot |
| 2 | VSYNC4 | W | `XE15C /VSYNC4` | interrupts/vsync-irq2 |
| 3 | IRACE6 | W | `XE15C /IRACE6` | interrupts/intr-fall-delay |
| 4 | LATEW | W | `XE15C /LATEW` | reverification/pic-late-ack-window |
| 5 | CALC2 | W | `XE15C /CALC2` | capture-pending/irq15-line-masked |
| 6 | MPU4 | W | `XE15C /MPU4` | audio/mpu-clock-to-host |
| 7 | CALS3 | W | `XE15I /CALS3` | upd4990a-time-set, upd4990a-tp-opcodes |
| 8 | DMAMS2 | W | `XE15I /DMAMS2` | osd-machine-settings |
| 9 | PPRSF | W | `XE15D /PPRSF` | probe-corrections/xauto-split-steps (b) |
| 10 | PPRS3 | W | `XE15D /PPRS3` | xauto-split-steps (b) |
| 11 | SHRA2 | W | `XE15D /SHRA2` | video/egc-shifter-np2kai |
| 12 | EBYTE | W | `XE15D /EBYTE` | egc-shifter-np2kai |
| 13 | BS11 | W | `XE15D /BS11` | EGC selector 11 (no item) |
| 14 | PLNTOG | W | `XE15D /PLNTOG` | video/gvram-store-period |
| 15 | GGRCG2 | W | `XE15O /GGRCG2` | video/gdc-draw-through-egc |
| 16 | CSRWG2 | W | `XE15O /CSRWG2` | video/gdc-csrw-wg |
| 17 | APERC | W | `XE15Y /CELLS` | pegc-linear-uncached (PARS) |
| 18 | IDEDG2 | L | `XE15I /IDEDG2` | ata-execute-diagnostic |
| 19 | IOPRB2 | L | `XE15I /IOPRB2` | xe10-io-timing-egc |
| 20 | CFG1 | L | `XE10CFG` | the kit-level restore check |
| 21 | VECTI | L | `XE15O /VECTI` | video/gdc-figd-gc-endless |
| 22 | EGCH | L | `XE10D /EGCH` | egc-04a2-read-hang |

Every boot's `AUTOEXEC.BAT` runs `Q9A0R B` before anything else (`video/query-09a0-31khz`). It appends a line to
`Q9A0R.TXT`, and the first line is the cold boot.

### Robustness

- **The INT 18h guard.** Under `K15`, the XE15 binaries route every INT 18h through `k15_int18`
  (`xe10t/sec_k15g.inc`). It needs the graphics GDC idle for 256 reads in a row. A busy GDC gets one RESET and
  SYNC and is tested again. If it is still busy, the BIOS call is skipped and a RESTORE line fails.
- **Commits.** Each EGC row commits its tag before it runs. Every flush also commits the directory (INT 21h
  AH=0Dh).
- **Bounded waits.** Every wait has a bound: an ARTIC deadline, an iteration count, or the C4_TO VSYNC bound. The
  attended sections wait for keys only in `\ATT`.
- **INT 1Bh** is used only by `DMAROUTE`, in the attended floppy run.
- **XE15Y `/CELLS`.** Its INT 18h mode calls are kit 3's, unguarded. Its rows never draw with the GDC.

## The core

```
RBF=<path to the core's .rbf> bash <kit15core-dir>/run.sh
```

This is kit 14's driver with KIT15 and this image: lock `/tmp/zreg.lock`, CFG bit 79 (CPU IO port timing Xe10), reload
after 10 minutes without a new flag, 3 h cap, results in `<kit15core-dir>/out`.

What simulation cannot do (the userdisk instrument, about 210 k cycles/s):

- A whole kit, which is 22 DOS boots.
- The calendar rows: seconds of uPD4990A time.
- /MPU4: there is no MPU-PC98 in the bench.
- /IDEDG2 against an ATAPI drive.
- The attended tests.

## Coverage

Every open item that asks for Xe10 evidence is listed here. **KIT15** means a step above runs rows for it.
**ATT** means an attended test covers it. Any other class says why kit 15 does not cover it.

### The kit 14 follow-ups

| follow-up | kit 15 |
|---|---|
| PIT/VSYNC master mask race; masked 0x64 write after the request rises | KIT15 IRACE6 (MKV, WDV, CTV), VSYNC4 (VW200, VW2000, VN200) |
| CALC d=0 | KIT15 CALC2 (offset 0 to 7.5 ms, cfg 81 and 83) |
| CALS2 40-bit set, TICK phase, TP opcodes | KIT15 CALS3 (S40_B/P/R, S1_1/S1_0, TICK16, TP, IV, IR, CDAT) |
| MPU 0x95 timing | KIT15 MPU4 (SWL 100-500 ms, DBL, SWP) |
| IDEDG after SRST | KIT15 IDEDG2 (phases N, R, T) |
| IOPRB 0x188/0x640 again | KIT15 IOPRB2 |
| BG after a pattern load | KIT15 PPRSF, PPRS3 |
| SHRA 4AC re-arm | KIT15 SHRA2 |
| ESHFT byte feed, 4AE 0F/1F/3F | KIT15 EBYTE |
| plain-store toggle trigger | KIT15 PLNTOG |
| byte store under selector 11 | KIT15 BS11 |
| GGRCG EGC line and CLEAR rows | KIT15 GGRCG2 |
| CSRWG WG=1 dAD rows | KIT15 CSRWG2 |
| Q9A0 read in AUTOEXEC | KIT15 `Q9A0R` on every boot |
| APERC PARS | KIT15 APERC |
| APERC COHERE | not covered: it needs a protected-mode far call into a code selector based at 0xF00000, which no harness has |
| pic-late-ack-window | KIT15 LATEW |

### todo/capture-pending (54 items)

| item | kit 15 |
|---|---|
| ata-execute-diagnostic | KIT15 IDEDG2 |
| beeper-level | other hardware: a recorder at the speaker |
| bios-setup-items | SETUP: memory switch keep, RESET (xe10kit RUNP6A/B) |
| cdda-line-level | other hardware: ATAPI drive, test CD, recorder |
| core-probe-runs | core side |
| cpuedge-core-recapture | new probe: the MUL/DIV table; step 2 waits on the core run |
| cpusuite-triage | core side first |
| d8000-ram | new probe: PROBE2 /D8 WRITE froze the Xe10 |
| dma-bank-ports | ATT `RUNDMA` (DMAROUTE case B1, step 2) |
| dmac-16mb-carry | new probe and a floppy |
| e0000-dma-write | new probe and a floppy |
| egc-04a2-read-hang | KIT15 EGCH; ATT `RUNEGCH` (power-cycled boots) |
| fdc-command-answers | new probe and a floppy |
| fdc-fm-marks | new probe and a scratch floppy |
| fdc-msr-seek | floppy |
| fdc-no-id-status | new probe and a floppy |
| fdc-read-data-c | new probe and a floppy |
| fdc-read-diagnostic | new probe and a scratch floppy |
| fdc-read-id-index-gap | floppy (`XE10T /FDC`) |
| fdc-vfo-held-line | floppy: the game's disks |
| fdc-write-format | new probe and a scratch floppy |
| game-port | other hardware: the PC-9801-118 card |
| gdc-pitch-dgd-5mhz | SETUP: GDC clock 5 MHz |
| gdc-scroll-partitions | ATT `RUNGSCR` |
| ide-command-busy-read | core first (`XE10N /IDEK` writes CF sectors past the partitions) |
| ide-format-track | new probe; writes a CF track |
| ide-second-disk | other hardware: a second disk |
| irq0-control-word | settled on the Xe10 (kit 13 PITX) |
| irq15-line-masked | KIT15 CALC2 |
| keyboard-byte-time | a person holding keys |
| keyboard-held-keys-reset | new probe and a person |
| keyboard-typematic | a person holding a key (`XE10G /KBDR`) |
| memsw-0x79-ram-size | other hardware: a second RAM size |
| mouse-counter-read | ATT `RUNMOUSE` (IDLE, NOLATCH, SAT, SATR, SATL, GUARD) |
| osd-machine-settings | KIT15 DMAMS2 (steps 2 and 4); the SETUP reboots of steps 2-3 stay |
| pcm86-mf-mod-board | other hardware: a modified 86 board |
| pcmkit-shbank-pad | core first; a power cycle after SHBANK; a pad |
| pegc-linear-uncached | KIT15 APERC (PARS); COHERE not covered (above) |
| pegc-txt-recapture | new probe: PEGCWATCH markers |
| port-043b-bit3 | ATT `RUNP43B`, `RUNP43C`, `RUNP43L` (step 3) |
| port-043f-readback | new probe: `/43FSEQ`; some values freeze the machine |
| port-0461-window | new probe: more `/461` pages |
| port-063f-bit3 | new probe: a 65536-read row |
| port-0cc-rdy | SETUP: 640K floppy mode, and a floppy |
| port-989x-latch | new probe: `/989B`, power cycles and filming |
| rwipe-voice-cut | core side first |
| software-dip-store | a battery, power-off and SETUP changes |
| software-reboot-reset | new probe: the RBOOT /S extension |
| top-window-shadow | new probe: SHBANK W0-W5 rows |
| tram-attr-cold-boot | new probe: a boot-sector TRAM dump from a floppy |
| upd4990a-time-set | KIT15 CALS3 |
| window-access-cost | settled on the Xe10 (kit 13 IOK) |
| xe10-io-timing-egc | KIT15 IOPRB2, EGCH |
| xe10t-core-run | core side |

### Other items that ask for a capture

| item | kit 15 |
|---|---|
| interrupts/vsync-irq2 | KIT15 VSYNC4 |
| interrupts/intr-fall-delay | KIT15 IRACE6 |
| interrupts/upd4990a-tp-opcodes | KIT15 CALS3 |
| reverification/pic-late-ack-window | KIT15 LATEW |
| audio/mpu-clock-to-host | KIT15 MPU4 |
| probe-corrections/xauto-split-steps | KIT15 PPRSF, PPRS3 |
| video/egc-shifter-np2kai | KIT15 SHRA2, EBYTE |
| video/gvram-store-period | KIT15 PLNTOG |
| video/gdc-draw-through-egc | KIT15 GGRCG2 |
| video/gdc-csrw-wg | KIT15 CSRWG2 |
| video/gdc-figd-gc-endless | KIT15 VECTI |
| video/query-09a0-31khz | KIT15 Q9A0R |
| video/mode-ff1-ank-kac | ATT `RUNKAC` |
| video/upd7220-dropped-commands (b) | ATT `RUNGBLK` |
| irq-entry-latency | settled on the Xe10 (kit 13) |
| adpcmb-data-bus, opna-busy-write-loss, ym2608-dac-adc, ym2608-read-map, ssg-extended-select, ym2608-18a-18e, mpu-ir6-withdraw, pic-poll, pic-modes, pic-icw1-isr, dmac-master-clear, upd4990a-cdat, mouse-irq13, ata-taskfile-multi, ide-absent-readback, cg-jis-column-zero, txtmode-residuals, dma-above-16m, v86-fetch-wrap-eip, keyboard-fifo-overrun | not covered: each needs new probe rows; upd4990a-cdat has a first look in CALS3 CDAT |
| atapi-mode-select | other hardware: a working drive |
| fdc-vfo-timer, dma-0439-carry, dmac-active-write, fdc-empty-drive, fdc-n0-dtl, fdc-non-dma, fdc-ready-insert, floppy-titles-black | floppy sessions |
| jt12-sustain, pcm86-headroom, pcm86-record-mute, pcm86-underrun-mute, ym2608-prescaler-adpcm | other hardware: a recorder |
| mpu-midi-wire, mpu-play-mode, mpu-uart-exit, sound-board-26k, speak-board, hdd-card-option-rom, atapi-subchannel, atapi-play-audio-lba-alias, cdrom-unverified, ata-set-features, ata-status-answers, ide-bank-select, xe10n-idek, analog-rgb-dac, cg-tsukuru | other hardware: a MIDI device, other boards, a CD, a scratch disk, the capture rig, a game disk |
| display-latch-frame, gdc-sync-raster, graphics-200-line, text-attr-image, upd7220 ZOOM | photographs in a later attended session |
| cpusuite-silicon | not covered: triage2 is not built, and it needs HIMEM |
| MiSTer items (artic-reboot, cpu-outliers, crtc-cpu-run-frame, jp-keyboard, metajo, mt32pi, partial-titles, vga-31khz, windows-key, xe10z-current-core, sdram-size-late-report, gdc-draw-replay, progressive-15khz, pcm86-reset-values) | core side |
