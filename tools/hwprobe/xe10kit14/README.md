# Kit 14: the second unattended Xe10 session

One boot of a CF card on the Xe10, no keys, no media, no recorder or camera. 43 steps, one per boot, about
an hour. The machinery is kit 13's (`../xe10kit13/README.md`): `mkkit14.py` imports `mkkit13.py` and holds
only the steps and the binaries.

## Building the image

```
make -C tools/hwprobe
python3 tools/hwprobe/xe10kit14/mkkit14.py --selftest
python3 tools/hwprobe/xe10kit14/mkkit14.py --base <earlier kit image> --out .build/kit14/KIT14.img
```

The base is any earlier kit's raw CF image, only read. The image holds NEC's DOS, so it is never committed.
`--steps`, `--dry [--hang ID]`, `--only ID,ID` and `--folder DIR` work as in kit 13. The selftest also checks
that every keyword a step passes is in its binary.

## The owner's part

1. Write the image to a CF card (`dd if=KIT14.img of=/dev/sdX bs=1M conv=fsync`).
2. Both floppy drives empty, no CD in the drive, the SETUP as in daily use. Plug in the card and switch on.
3. Leave the machine. The screen switches between text and graphics modes, shows stripes and noise, and the
   monitor may lose the picture for a moment (steps 33, 35 and 36 switch to 31 kHz or reset the graphics GDC).
4. When the screen says **KIT 14 DONE**, switch off and bring back the card, or the whole `A:\KIT14` folder.

If nothing on the screen changes for five minutes, write down the last line, switch off, wait five seconds and
switch on: the kit skips the frozen step and `RUNLOG.TXT` records `step nn HUNG?`. Step 24 waits two minutes
with a line every 10 s. Step 43 (`/EGCH`) is the one expected to freeze, if any step does: its top-right
text cell counts while it runs, so note whether that character was still changing. To start again from step 1:
`DEL A:\KIT14\S*.FLG` and `DEL A:\KIT14\DONE.FLG`.

## The steps

Read-only first, then the steps that write and put back, then the risky ones, each in its own boot. CFG1
repeats CFG0 after them. Kit 13's tail (OPNAX /G, `/OPNIRQ`, RSTDTR) runs again before `/EGCH`, the last
step, because kit 13 froze in its 0x04A2 rows straight after that tail. No other step reads the EGC file
with the EGC mode bit set. Times include a boot of about 45 s.

| # | id | command | min | settles | may leave |
|---|---|---|---|---|---|
| 1 | CFG0 | `XE10CFG` | 1.2 | the kit-level snapshot | nothing |
| 2 | DMAMS | `XE10I /DMAMS` | 1.1 | osd-machine-settings (step 1) | nothing |
| 3 | VCODE | `XE10J /VCODE` | 1.1 | vram-code | nothing (planes, banks, GRCG, page, colour mode and cursor put back) |
| 4 | IRACE5 | `XE10C /IRACE5` | 2.8 | intr-fall-delay | nothing (IMR and vectors put back) |
| 5 | PITY | `XE10C /PITY` | 1.1 | pit-mode3-count-1 | nothing (PIT reloaded, IMR put back) |
| 6 | CALC | `XE10C /CALC` | 1.2 | irq15-line-masked | nothing (0x128 and IMR put back) |
| 7 | VSYNC3 | `XE10C /VSYNC3` | 1.1 | vsync-irq2 (step 3) | nothing (IMR and vector put back) |
| 8 | MPU3 | `XE10C /MPU3` | 1.4 | mpu-clock-to-host | the MPU reset (UART off) |
| 9 | WIO | `XE10I /WIO` | 1.1 | word-io-byte-ports | nothing (banks and port C bits put back) |
| 10 | DMABK | `XE10I /DMABK` | 1.1 | dma-bank-ports (read side) | the banks as read (the upper nibble cannot be read) |
| 11 | PEGCB | `XE10I /PEGCB` | 1.1 | pegc-bank-b-bit5 | nothing (banks and colour mode put back) |
| 12 | TFREP | `XE10I /TFREP` | 1.1 | tf-step-rep | nothing (INT 1 vector put back) |
| 13 | CALS2 | `XE10I /CALS2` | 3.0 | upd4990a-time-set | the clock: the as-found time plus the run |
| 14 | PCLR | `XE10D /PCLR` | 1.1 | xauto-split-steps (b) | GVRAM contents; EGC off |
| 15 | PPRSB | `XE10D /PPRSB` | 1.1 | xauto-split-steps (b) | GVRAM contents; EGC off |
| 16 | SHRA | `XE10D /SHRA` | 1.1 | egc-shifter-np2kai (adjacent) | GVRAM contents; EGC off |
| 17 | EROUT | `XE10D /EROUT` | 1.1 | grcg-tcr-read leftovers (EGC routing) | GVRAM contents; EGC off |
| 18 | PWD | `XE10D /PWD` | 1.1 | egc-byte-ope-1200 | GVRAM contents; EGC off |
| 19 | ESHFT | `XE10D /ESHFT` | 1.1 | egc-shifter-np2kai (step 2) | GVRAM contents; EGC off |
| 20 | PLNORD | `XE10D /PLNORD` | 1.6 | gvram-store-period (b) | GVRAM contents |
| 21 | PLNW1 | `XE10D /PLNORD /W1ONLY` | 1.1 | gvram-store-period (b) | GVRAM contents |
| 22 | PLND0 | `XE10D /PLNORD /D0ONLY` | 1.1 | gvram-store-period (b) | GVRAM contents |
| 23 | PKAB3 | `XE10K /PKAB /AB`, `STAMP P1`, `XE10K /PKAB /AB`, `STAMP P2`, `XE10K /PKAB /AB`, `STAMP P3` | 6.8 | gvram-store-period (d) | PEGC memory scribbled; the display mode put back |
| 24 | PKAB2M | `XE10D /W2M`, `XE10K /PKAB /AB`, `STAMP P4` | 5.0 | gvram-store-period (d) | PEGC memory scribbled; the display mode put back |
| 25 | GGRCG | `XE10O /GGRCG` | 1.1 | GDC draws through the GRCG (no todo item) | GVRAM put back; GRCG and EGC off, the EGC registers at their defaults |
| 26 | CSRWG | `XE10O /CSRWG` | 1.1 | gdc-csrw-wg | GVRAM contents; the cursor put back |
| 27 | FIGST | `XE10O /FIGST` | 1.1 | gdc-figure-start | GVRAM contents |
| 28 | RDAT | `XE10O /RDAT` | 1.1 | upd7220-dropped-commands (a) | GVRAM contents |
| 29 | VECTE | `XE10O /VECTE` | 1.1 | upd7220-dropped-commands (d) | GVRAM contents |
| 30 | PLNE | `XE10O /PLNE` | 1.1 | grcg-tcr-read leftovers (plane E) | GVRAM contents; colour mode put back |
| 31 | TILES | `XE10O /TILES` | 1.1 | GRCG tile register sequence (no todo item) | GVRAM contents |
| 32 | RMWT | `XE10O /RMWT` | 1.1 | gvram-store-period (adjacent) | GVRAM contents; the display mode put back |
| 33 | TCRC0 | `XE10O /TCRC0` | 1.1 | grcg-tcr-read (timed row) | GVRAM contents; the display mode put back |
| 34 | FF1C | `XE10O /FF1C` | 1.1 | mode-ff1-ank-kac (c) | nothing (0x68 and CG registers put back) |
| 35 | Q9A0 | `XE10O /Q9A0` | 1.1 | query-09a0-31khz | nothing (mode and clock put back) |
| 36 | GRST | `XE10O /GRST` | 1.1 | upd7220-dropped-commands (b) | the graphics GDC set again by the BIOS |
| 37 | IDEDG | `XE10I /IDEDG` | 1.4 | ata-execute-diagnostic | nothing (bank, device and nIEN put back; halts with a screen line if the CF geometry does not come back) |
| 38 | IOPRB | `IOPROBE` | 1.2 | xe10-io-timing-egc (the ioprobe build) | nothing (0x00BE put back) |
| 39 | CFG1 | `XE10CFG` | 1.2 | the kit-level restore check | nothing |
| 40 | OPNAXT | `OPNAXT /G` | 1.1 | opnax-g-row-1f | OPNA timers and IRQ enables (read by the next step only) |
| 41 | OPNIRQ | `XE10Q` | 0.9 | opnax-g-row-1f, egc-04a2-read-hang (kit 13 tail) | OPNA timer state |
| 42 | RSTDTR | `RSTDTR` | 0.9 | egc-04a2-read-hang (kit 13 tail) | a CPU-only reset; registers put back |
| 43 | EGCH | `XE10D /EGCH` | 1.8 | egc-04a2-read-hang, xe10-io-timing-egc (the word row) | nothing (EGC off, INT 02 and the text cell put back); may freeze: the last step |

Each section's header comment names its rows, the reference predictions (NP2kai, MAME, the data sheets) and
what each possible answer would mean: judge an import against those, never against the core.

**New probe code in this kit** (`make -C tools/hwprobe`; every earlier binary builds byte for byte as before):

- `XE10C.COM` (`xe10t/sec_k14c.inc`): `/IRACE5`, `/PITY`, `/CALC`, `/VSYNC3`, `/MPU3`. `/IRACE5` prints as
  section IRACE, so the IRACE decoder reads it; its WDS/CTS rows are absent by design.
- `XE10I.COM` (`xe10t/sec_k14i.inc`): `/CALS2`, `/WIO`, `/DMABK`, `/PEGCB`, `/IDEDG`, `/TFREP`, `/DMAMS`.
- `XE10D.COM` (`xe10t/sec_k14d.inc`, `xe10t/sec_egch.inc`): `/PCLR`, `/PPRSB`, `/SHRA`, `/EROUT`, `/PWD`,
  `/ESHFT`, `/PLNORD` (`/W1ONLY`, `/D0ONLY`), `/W2M`, `/EGCH`.
- `XE10O.COM` (`xe10t/sec_k14g.inc`, `xe10t/sec_k14r.inc`): `/GGRCG`, `/CSRWG`, `/FIGST`, `/RDAT`, `/GRST`,
  `/VECTE`, `/PLNE`, `/TILES`, `/RMWT`, `/TCRC0`, `/Q9A0`, `/FF1C`. `/FF1C` prints CRC-32s of the CG reads,
  never glyph bytes.
- `OPNAXT.COM` (`opnax/opnax.s` with `GT`): `/G` with 0x27 <- 30 before each row and a row 03.

## The core

As kit 13: copy the image to the card as `games/PC9821/KIT14-CORE.img` (a copy: the run writes to it) and
mount it as IDE 0, the OSD at its defaults with CPU IO port timing Xe10 and the MPU on for step 8. Run the core first.

## Decoding

```
python3 tools/hwprobe/xe10kit14/mkkit14.py --report <card>/KIT14
python3 tools/hwprobe/xe10kit14/mkkit14.py --import <card>/KIT14          # docs/probes/KIT14-XE10-*.TXT
python3 tools/hwprobe/xe10kit14/mkkit14.py --import <dir> --core-build <sha>  # docs/probes/core/KIT14-CORE-<sha>-*.TXT
```

`xe10t/xe10t_decode.py` checks every XE10 capture's grammar and decodes the R rows and IRACE; the new X rows
are read against the section headers. `ioprobe/ioprobe_decode.py` decodes `IOPRB.TXT`.

## Left out

- osd-machine-settings steps 2-4 and query rows that need SETUP, upd7220-dropped-commands test 3 (ZOOM,
  photographs) and test 2's display-blank check, port-043b-bit3 step 3 (a power cycle): ATT or SET.
- The `/CALSET` PPM row (300 s) and `/IDEDG`'s handler mode I (mode M's IRR shows INTRQ).
- The rows the kit 13 table marks K15: they need probe code not written yet.
