# Core-side probe captures

The core's half of each same-binary comparison: the DOS probes whose real-Xe10 captures sit
[one folder up](../README.md), run on this core on a MiSTer. They show what one build did, never what the
hardware does.

- **Check the build.** Many captures come from a build older than the current behaviour; the limits below say where.
- **Counterpart.** Unless a row says otherwise, the Xe10's file has the same name with `XE10` in place of `CORE` and
  no build label, and was made with the same binary.
- **Settings.** CPU Speed is Full wherever it was recorded. `FAST` and `XE10` after the build label mean OSD CPU IO port timing Fast
  (status[79] = 0) and Xe10 (1). Other settings are stated where they were recorded.
- `{A,B}` and `*` stand for several files. Decoders are the Xe10 files' own.

## Builds

| Label | Build |
|---|---|
| `rc6-s3` | seed 3, RBF sha256 8a031cc1 |
| `opnasafe` | 39186eaf seed 4, RBF 6d89a1b7: the YM2608 BUSY safeguards |
| `rc-1a0b94ba-s4` | RBF 6ca239bc |
| `rc17-s5` | RBF 1d346d14, from `pc9821` 9aa4d36ec |
| `rc-e6db0f05-s3` | RBF e2f22c41; also every `KIT2-CORE-*` and `XE10T-FDC2-CORE-*` file |
| `IOT-CORE-*` | 1d91dddf seed 3 |
| `rc-27591f01-s4` | RBF 73d7e5f2, before the GVRAM Xe10 store table |
| `grcgxe10-958b12b4-s4` | RBF 75f54304, the first build with that table |
| `rc-c03da744-s3` | RBF 12171e25 |
| `grcgmis-2a8b78b5-s2` | RBF 09a3cba7, store table priced by width and raster |
| `grcgrd-d6722e67-s3` | RBF a97dd589, the table with GVRAM reads and text RAM |
| `h6-85942c3c-s3` | RBF 86fd4162 |
| `xt-3ffc7854-s2` | RBF af88a894, the generated class table (`tools/gen/xe10_classes.csv`) |
| `xt-3409ab24-s3` | RBF 36cead97 |
| `r5-17675b5a-s2` | RBF 5e4be860, z486 fork 5d890f9 |
| `r6-c3ef0e7b-s5` | RBF cb26c9c4, z486 fork e6a6ae3 |
| `6cfb872f-s3` | RBF e18f89b5, z486 fork 514cf42 |
| `8b39fce8e-s1` | RBF e93729ed, z486 fork cf1ada8 |
| `6b0325f8f-s5` | RBF 2c17cf6a, z486 fork a1d05b8 |
| `9bebcb59-s8` | RBF 716dbbc9, before the measured 0xA466 table |
| `d4f06ba2-s1` | seed 1 |
| `rs-8b71a248-s6` | RBF e655a1d2 |
| `fbd1d1a7-s10`, `03cc5b81-s2` | seeds 10 and 2; OSD settings not recorded |
| `rc-ccfd6d047-s1`, `ccfd6d047s1` | RBF f99e2b25 |
| `batch1`, `batch2` | seed 4; 2aace8b0c seed 3 |
| `6fe99a325s10` | seed 10 |
| `full1` | build not recorded |
| `rc17-s5` | seed 5, RBF sha256 1d346d14; run under dosrun's WDOG (PIT channel 0 at 100 Hz, so CAL reads `pit_ratio`) |
| `xl1-s2` | seed 2 of the xe10-todo-batch XL1 sweep, RBF sha256 6c0390e6; run under WDOG as `rc17-s5`, on `mister` |

## CPU

| Capture | What ran |
|---|---|
| `CPUEDGE-CORE-r6-c3ef0e7b-s5.TXT` | the binary of `CPUEDGE-XE10.TXT`, 88 rows |
| `CPUEDGE-CORE-r5-17675b5a-s2.TXT` | an earlier binary (1f609b5e), 77 rows; every row is identical in the r6 capture |
| `CPUEDGE-CORE-segs-6cfb872f-s3.TXT` | group S; counterpart `CPUEDGE-XE10-SEGS.TXT` |
| `CPUEDGE-CORE-{8b39fce8e-s1,6cfb872f-s3}.TXT` | the default groups, 91 rows; counterpart `CPUEDGE-XE10-2.TXT` |
| `CPUEDGE-Z486-EXPECT.txt` | z486's answer for each case, from `cpuedge_decode.py --expect` on the 8b39fce8e capture |
| `SPEED-CORE-8b39fce8e-s1.TXT` | Dhrystone and timing loops, CPU IO port timing Xe10; counterpart `KIT2-XE10-SPEED.TXT` |
| `KIT2-CORE-SPEED.TXT` | the same on an older build |
| `XE10T-CORE-8b39fce8e-s1-ALL.TXT`, `.expect` | `XE10T /ALL`, CPU IO port timing Xe10; counterpart `XE10T-XE10.TXT` |
| `XE10W-CORE-8b39fce8e-s1-MISAL2.TXT` | `/MISAL2`; counterpart `XE10W-XE10-MIS2RUN1.TXT` (decode with `--force`) |
| `XE10T-CORE-6b0325f8f-s5-ALL.TXT` | the same run on the later build: a disk sector 47 ARTIC ticks (71 before, machine 45), a font-code write 668 ns net (1179, machine 696) |
| `XAUTO2-CORE-{6b0325f8f-s5,8b39fce8e-s1}-{K1I,K1S,K1C}.TXT` | instructions, strings and cache; counterparts `XAUTO2-XE10-*` (`--force`) |
| `IOT-CORE-{FAST,XE10}-SPEED.TXT` | the same at each CPU IO port timing; counterpart `KIT2-XE10-SPEED.TXT` |
| `KIT2-CORE-SM-CPU33.TXT`, `KIT2-CORE-SM2-CPU33.TXT` | `SELFMOD` at CPU Speed 33 MHz; the v1 rows equal the kit-1 run at Full |
| `XE10Z-CORE-rs-8b71a248-s6.TXT` | kit Z, OSD UART mode MIDI so that the MPU is present |

- **CPUEDGE:** two runs of r5 and of r6 were byte-identical. Differences from the machine are in
  `todo/capture-pending/cpuedge-core-recapture.md`.
- **XE10Z** predates the fork's /6 OF fix, so SAL reads DIFF on OF at count 1 (72 of 200 rows). See
  `todo/reverification/xe10z-current-core.md`.

## Ports, memory windows and interrupts

| Capture | What ran |
|---|---|
| `IOT-CORE-{FAST,XE10}-XE10T-IO.TXT` | `XE10T /IO`, a later binary with the same rows; counterpart `XE10T-XE10.TXT` (decode with `--force`) |
| `XE10T-CORE-rc6-s3-{AUDIT2,AUDIT2-run2}.TXT` | `/AUDIT`, the machine's binary; counterpart `XE10T-XE10-AUDIT.TXT` |
| `XE10T-CORE-rc6-s3-{AUDIT,AUDIT-run2}.TXT` | `/AUDIT`, an earlier binary (ce12fad7) with no counterpart |
| `KIT2-CORE-AUDIT2.TXT` | `/AUDIT2` |
| `XAUTO2-CORE-8b39fce8e-s1-IRQS.TXT` | interrupt latency and the calendar's periodic output |
| `XAUTO2-CORE-8b39fce8e-s1-IOK.TXT` | port reads by width, lane and gap; counterpart `XAUTO2-XE10-IOK.TXT` |
| `IRQWD-CORE-8b39fce8e-s1.TXT` | request withdraw; a later binary than `IRQWD.TXT`'s. Its IRQ9 row (12, 12) predates the unmasked withdraw |
| `IRQWD-CORE-6b0325f8f-s5.TXT` | the same binary with the unmasked withdraw: IRQ9 reads 12 then 10, as the Xe10's |
| `A20MAP-CORE-8b39fce8e-s1.TXT` | the A20 mask; identical to `A20MAP-XE10.TXT` |
| `KIT2-CORE-RISKY-{43F,989,461,43B}.TXT` | write-then-read rows, one per boot |
| `XPORT-CORE-batch2-{XP45F,XP63E,XPIDE,XPMB,XPCB,XPMBS,XPCBS}.TXT`, `XPORT-CORE-batch2-decode.txt` | the undecoded-port session and its comparison |
| `KIT2-CORE-KIT-RSTDTR.TXT` | descriptor tables after a CPU-only reset |
| `XAUTO2-CORE-IRQS-fbd1d1a7-s10.TXT` | interrupt latency; see `todo/interrupts/irq-entry-latency.md` |
| `XAUTO-CORE-PICROT-fbd1d1a7-s10.TXT` | the 8259's priority pointer |
| `D3-CORE-rc17-s5-{PICP,PIR1,PIR2,PIR3,PIR4,PIR5}.TXT` | `PICROT2` and `PICROT2 /R1`-`/R5`: poll, special mask, ICW1, AEOI, LTIM |
| `D3-CORE-rc17-s5-MPUU.TXT` | `MPUTEST /NOPLAY /IRQU` |
| `D3-CORE-rc17-s5-{MOUI,KBDI,CALH,LTK,LTI,LTA,LTO}.TXT` | `XE16P` `/MOUSEI` `/KBDI` `/CALH` `/LATEK` `/LATEI` `/LATEA` `/LATEO` |
| `D3C-CORE-rc17-s5-LTA.TXT` | `XE16P /LATEA` from the D3c binary (md5 f3cee862, the command probe), on the secondary test card |
| `D4-CORE-xl1-s2-{LTX,LTY,LTP}.TXT` | `XE17S` `/LATEX` `/LATEY` `/LATEP` (md5 daa878dd), batch D4's kit |

- **`AUDIT`, the earlier binary:** its PIT and DMA rows loaded no known count or address, so those four reach no
  verdict. Every other row agrees with the later binary.
- **RISKY /461** predates the window-0 hole below page 8. Its pages 00-06 alias conventional memory, where the Xe10
  and the current core read a hole.
- **XPORT:** every `X` row equals the Xe10's except XPIDE's `p430=41,41` (the Xe10 reads 40).

## Configuration, text and session logs

| Capture | What ran |
|---|---|
| `XAUTO2-CORE-8b39fce8e-s1-KBDK.TXT` | keyboard commands: the core answers as a PC-9801-119 (`docs/dev/policies.md`), the Xe10's keyboard FC |
| `CRT24K-CORE-8b39fce8e-s1.TXT` | the 24 kHz frame: 326673 ticks per 60 frames, 77 ppm short of the machine's 326698, the two oscillators' own spread; counterpart `XAUTO*-XE10-CRT24K.TXT` |
| `KIT1-CORE-rc-e6db0f05-s3-{CFG0,CFGWR,IDE1,CGWR,W4A0}.TXT` | `XE10CFG` sections |
| `KIT1-CORE-rc-e6db0f05-s3-{CG0,CGR1,CGSW,CGCHK}.TXT` | CG RAM, filtered; `CGR1` and `CGCHK` follow a software reboot, not the RESET button |
| `KIT1-CORE-rc-e6db0f05-s3-{SM,YM29,OPNA,PEGCRD,FDW}.TXT`, `KIT1-CORE-rc-e6db0f05-s3-GDCFIG.BIN` | the other kit-1 programs |
| `KIT2-CORE-KIT-{FD0,IDE2,P6C,SM2,CG2-USERCG}.TXT` | kit-2 programs from the kit image |
| `KIT1-CORE-rc-e6db0f05-s3-BOOTLOG.TXT`, `KIT2-CORE-KIT-BOOTLOG.TXT` | boot logs; kit 2's `PC*` and `W` stamps are no boot times |
| `KIT2-CORE-TXTMODE.TXT` | `TXTMODE /D`: text pitch and scroll steps |
| `XE10CG3-CORE-xt-3409ab24-s3-XE10-CG-USERCG.TXT` | the kit-3 CG rows, filtered |

- **Filtered CG files:** the font lines are removed as in the [Xe10's files](../README.md#what-was-removed-from-the-cg-files),
  because they came from the user's ROM. The half-20 rows of codes 0x1056-0x2756 are removed too, with a `#` line
  each: those cells held leftover NEC ITF bytes. The `CGX` checksum table is complete.
- **TXTMODE** predates the 90-character x floor and the rule that C/R loads the pitch. Its P4 frame reads
  `ticks=00014107` (800 dots) where the Xe10 reads `000120F1` (720).

## Video memory timing

| Capture | What ran |
|---|---|
| `EGCP-core.TXT`, `GFX2-core.TXT` | `egcplane` and `gfxbenc2`, an 80 MHz build with the plane-parallel EGC; counterparts `EGCP.TXT`, `GFX2.TXT` |
| `XE10V-CORE-rc-c03da744-s3-{FAST,XE10}-{MISAL1,MISAL2,SELF}.TXT` | `/MISAL` |
| `XE10V-CORE-grcgmis-2a8b78b5-s2-XE10-{MISAL1,MISAL2}.TXT` | `/MISAL`, the table by width and raster |
| `XE10W-CORE-rc-c03da744-s3-{FAST,XE10}-{MIS2RUN1,MIS2RUN2,SELF}.TXT` | `/MISAL2` |
| `XE10W-CORE-grcgrd-d6722e67-s3-XE10-{MIS2RUN1,MIS2RUN2}.TXT` | `/MISAL2`, the table with reads |
| `XE10W-CORE-xt-3ffc7854-s2-{FAST,XE10}-{MIS2RUN1,MIS2RUN2,SELF}.TXT` | `/MISAL2`, the generated class table |
| `XE10X-CORE-h6-85942c3c-s3-{FAST,XE10}-{RDLAT1,RDLAT2,SELF}.TXT` | `/RDLAT` |
| `XE10X-CORE-xt-3ffc7854-s2-{FAST,XE10}-{RDLAT1,RDLAT2,SELF}.TXT` | `/RDLAT`, the generated class table |
| `XE10W-CORE-xt-3409ab24-s3-XE10-KIT3-MIS2.TXT`, `XE10X-CORE-xt-3409ab24-s3-XE10-KIT3-RDLAT.TXT` | the same sections from kit 3 |
| `XE10Y-CORE-xt-3409ab24-s3-XE10-{SELF,K3M,PKAB,CELLS,REP}.TXT` | kit 3's first image |
| `XE10Y-CORE-xt-3409ab24-s3-XE10-RUN2-{PKAB_AB,PKAB_D,PKAB_N,CELLS,APER,REP,K3M2,SELF2}.TXT` | kit 3's second image; it repeats the first image's figures |
| `XE10Y-CORE-xt-3409ab24-s3-XE10-RUN3-{APER2,KATA,SELF3}.TXT` | kit 3's third image |
| `RWIPE-CORE-rc-27591f01-s4-FAST.TXT` | the wipe kit; counterpart of every `RWIPE` file: `RWIPE-XE10.TXT` |
| `RWIPE-CORE-grcgxe10-958b12b4-s4-{FAST,XE10}.TXT` | the wipe kit |
| `RWIPE-CORE-grcgmis-2a8b78b5-s2-XE10.TXT`, `RWIPE-CORE-grcgrd-d6722e67-s3-XE10.TXT` | the wipe kit |
| `RWOP-CORE-grcgxe10-958b12b4-s4-{FAST,XE10}.TXT` | the wipe kit with the OP.COM rows, which the Xe10 has not run |

**How close the core is at CPU IO port timing Xe10**

- **Wipe:** 363.8 ms against the machine's 332.7. Fill 1.208 ms a step against 1.198; rows 2.48 against 2.171.
- **MISAL** (`grcgmis`): fixed-offset, RMW and plain string rows within 3.4 %. TDW odd-DI string rows are 7-9 %
  under. Plain two-word rows follow the machine's slower state.
- **MISAL2** (`xt-3ffc7854`): GVRAM, TCR, text and PEGC reads within 2.5 %. `rep movsw` GVRAM to RAM is 13-20 %
  under, PEGC stores 9-33 % over. The two-word text store is 43 % over the machine's faster state.
- **RDLAT** (`xt-3ffc7854`): all 86 rows have the machine's shape. Reads are within 2.3 % at no nops; stores
  within 6 %, PEGC stores within 12 %, and 25 % at 31 kHz (active). At 64 nops they run 4-11 % over, which is the
  CPU's nop: `todo/cpu/cpu-outliers.md`.
- **RDLAT** (`h6`): reads of GVRAM, TCR and text RAM have the wrong shape here; the work between reads hides in
  the period. The class table corrects this.

**Limits**

- **Kit 3 `K3M`:** the core's one-byte PIT write keeps the other byte, where the Xe10 zeroes it. IDENTIFY DEVICE
  leaves the count and address registers as loaded.
- **Kit 3 `CELLS`:** the `X APER` row sets 0x043B bit 2, which puts plain RAM at 0xF00000 here as on the Xe10. Use
  `RUN3-APER2` for the aperture.
- **RWOP:** OP.COM's drive check on the empty floppy drives takes 11 ms in some arms and about 2 s in others, by
  how soon after the boot it runs. The `FAST` file has no S00 row.
- `tb_pc9821_egc_xe10_pace` takes its loop-shell time and load-path calibration from `EGCP-core.TXT`.

## GDC, floppy, IDE and keyboard

| Capture | What ran |
|---|---|
| `XAUTO-CORE-8b39fce8e-s1-IDE640.TXT`, `IDEPROBE-CORE-8b39fce8e-s1.TXT` | idle task-file bytes; the full `ideprobe` (a later binary than `KIT1-XE10-IDEPROBE.TXT`'s) |
| `XAUTO2-CORE-8b39fce8e-s1-{GDCRUN,GDCM,GVST,PEGCR}.TXT` | figures, commands, GVRAM and EGC stores, PEGC registers; counterparts `XAUTO2-XE10-*`. GVST's pattern rows differ because the Xe10's run was seeded by the one before |
| `XAUTO2-CORE-RAST2-fbd1d1a7-s10.TXT`, `XAUTO2-CORE-{RAST2,GDCM}-rc-ccfd6d047-s1.TXT` | `/RAST2` and `/GDCM`; the `ccfd6d047` run at CPU IO port timing Xe10 |
| `XUNI-CORE-6fe99a325s10-GDCM.TXT` | `/GDCM` in the XUNI session |
| `XE10T-FDC2-CORE-{A,B,C,M640}.TXT` | `/FDC2`: disk in drive 1, none, disk in drive 2, 640K mode; counterparts `XE10T-XE10-FDC2A` to `FDC2C` |
| `XAUTO-CORE-{FDPORT,FDW,FDWPREP}-full1.TXT` | floppy ports and write side; `FDW` and `FDWPREP` predate FORMAT on D88 images |
| `XAUTO-CORE-FDPORT-v2.TXT` | `/FDPORT` with the corrected probe, two runs, no counterpart |
| `FDCT-CORE-e21f550a-FDPORT-dbgfdc.txt` | a `--dbg-fdc` trace of one `/FDPORT` run |
| `XE10FD-CORE-rc17-s5-{FDWPREP,F2A,FDW,FDC,F2B,FC26}.TXT` | `XE10FD.COM`'s rows on D88 images, the 26 x 256 image in drive 2 throughout; counterparts `XE10FD-XE10-*` |
| `XAUTO2-CORE-{FDWPREP,FDW}-rc-ccfd6d047-s1.TXT` | the write side on a D88 scratch disk |
| `XAUTO2-CORE-IDEKI-fbd1d1a7-s10.TXT`, `XUNI-CORE-6fe99a325s10-IDEKI.TXT` | IDE status and INTRQ |
| `XUNI-CORE-6fe99a325s10-{XPIDE,XPBANK,XPMBPH,MEMRW,R461}.TXT` | XUNI port rows |
| `XUNI-CORE-6fe99a325s10-{KBDR,RUNLOG}.TXT` | keyboard repeat, and the session log |
| `XUNI2-CORE-ccfd6d047s1-{KBDR,M640}.TXT` | keyboard repeat and 640K floppy mode, corrected probes; the Xe10 has not run them |

- **FDC2** predates the controller's DMA-mode status, not-ready result, reset interrupt, EOT end and VFO timer, so
  its `EOT_NT`, `VFO` and related rows show the earlier behaviour. The Xe10 has no 640K `/FDC2` run in this set.
- **FDPORT `full1`:** the late IR11 (0.71 s) is the probe's own sampling. The trace shows the controller's line rising
  within 10 us of 0x94 <- 08, and the corrected probe reads it 4-5 ticks after. See
  `todo/storage/fdc-ready-insert.md`.
- **XUNI KBDR, XUNI2 KBDR:** the held key came on a fixed cadence, not in step with the prompts. Rows with n=1 caught
  only the release.
- **XUNI set-up:** a D88 in drive 1 stood for the boot floppy and a core reload for the power cycle. The BIOS ran the
  boot-sector probe eight times per boot.
- **XUNI2 M640:** SENSE DRIVE STATUS completes for both units at every 0xCC value.

## YM2608 and -86 audio

Audio was recorded from HDMI at 48 kHz; the recordings are not committed.

| Capture | What ran |
|---|---|
| `XAUTO2-CORE-8b39fce8e-s1-{OPNK,PCMK}.TXT` | status, timers and the write queue; the -86 PCM rates and drains; counterparts `XAUTO2-XE10-*` |
| `XE10T-CORE-rc6-s3-OPNA2.TXT`, `XE10T-CORE-{opnasafe-OPNA2,opnasafe-OPNA2-run2}.TXT` | `/OPNA2`, before and with the BUSY safeguards |
| `XE10T-CORE-rc6-s3-{OPNA3,OPNA3-run2,OPNA3-LISTEN,OPNA3-LISTEN-run2}.TXT` | `/OPNA3` and `/LISTEN`, two runs each |
| `XE10T-CORE-rc6-s3-{OPNA3-run3,OPNA3-SWEEP,OPNA3-SWEEP2}.TXT` | `/OPNA3` and its sweeps from the sweep binary |
| `KIT2-CORE-OPNA4.TXT` | `/OPNA4` |
| `YM29-CORE-rc-1a0b94ba-s4.TXT` | does 0x29 gate the timers: GATES, on a build that took closed 0x29 writes |
| `XAUTO2-CORE-{OPNIRQ1,OPNIRQ2,OPNAXG2}-{fbd1d1a7-s10,03cc5b81-s2}.TXT` | what drives IRQ12, on two builds |
| `XAUTO2-CORE-OPNK-03cc5b81-s2.TXT` | `/OPNK` |
| `XAUTO2-CORE-{PCMK,PCMOVF}-fbd1d1a7-s10.TXT` | -86 PCM rates and FIFO |
| `XUNI-CORE-6fe99a325s10-{PCMOVF1,PCMOVF2,PCMST}.TXT` | the FIFO and its status lag |
| `XUNI-CORE-6fe99a325s10-{BOOTC,BOOTW,ONSET,PSTOP,VSTEP,HF1,LF}.TXT` | register resets and the line-out rows |
| `XAUD-CORE-batch1-{FRESH1,FRESH2,SSGLAW,A460,HF,PRESC,HEADRM1,HEADRM2}.TXT`, `XAUD-CORE-batch1-{decode,FRESH-direct}.txt` | the line-out session |
| `SNDTEST-CORE-r6-c3ef0e7b-s5.TXT` | the calibration transcript; counterpart `SNDTEST-XE10-PCM.TXT` |
| `PCMVOL-CORE-9bebcb59-s8.TXT`, `PCMVOL-CORE-9bebcb59-s8-steps.txt` | the 16 steps of 0xA466 |
| `PCMVOL2-CORE-9bebcb59-s8.TXT`, `PCMVOL2-CORE-9bebcb59-s8-steps.txt` | the other line selects |
| `PCMVOL3-CORE-9bebcb59-s8.TXT`, `PCMVOL3-CORE-9bebcb59-s8-steps.txt` | the rhythm's enable |
| `RHYEN-CORE-9bebcb59-s8.TXT`, `RHYEN-CORE-9bebcb59-s8-steps.txt` | the extension enable |
| `ADPCMB2-CORE-d4f06ba2-s1.TXT`, `ADPCMB2-CORE-d4f06ba2-s1-steps.txt` | the CPU-fed ADPCM-B |

- **SNDTEST, `SNDTEST-CORE-r6-c3ef0e7b-s5`:** PCM at A0 reads +18.08 dB over the FM with the PCM summed at unit gain;
  `pc9821_snd86_analog.sv` scales from this figure. A1, A4 and A8 read -0.60, -2.69 and -6.62 dB, NP2kai's linear
  law. SSG07/FM01 is -8.81 dB. In SEG 32 the FM reads 0.89 dB low because the sum passes full scale.
- **PCMVOL** also follows the linear law; the build predates the measured table. **PCMVOL2, PCMVOL3:** every row reads
  0.000 dB, because that build models select 101 on the PCM only. Its rhythm plays without an enable.
- **RHYEN** predates the gate model: it stores closed writes, cuts the rhythm at the close and ignores 0x29 bit 7.
- **ADPCMB2:** this build takes no CPU byte into the ADPCM-B and holds BRDY set. The decoder's BRDY verdict reads
  `level` for this build and the Xe10 alike, so it does not tell them apart.
- **OPNA3 SWEEP files** predate the select-spacing fix, like the Xe10's. `SWEEP2` ran `/STEP 7 /TO 10`, the machine's
  `/STEP 1 /TO 10`.
- **OPNIRQ, OPNAXG2:** the `fbd1d1a7` build has no 0x29 gate. **OPNK:** BRDY comes back after 20-39 reads.
- **PCMOVF (`fbd1d1a7`)** predates the FIFO fix and is not like for like. The probe builds its format from the 0xA46A
  it finds, B0 on the Xe10 and 32 here.
- **PCMST** predates the 0xA466 status lag, so LATG reads IMMEDIATE on every row.
- **XAUD:** the binary differs from the Xe10's in one marker label. The decode's FRESH1 PAF line is misaligned; use
  `FRESH-direct` for the FRESH PCM rows.

The `rc6` and `opnasafe` XE10T captures were made from a DOS 6.20 hard-disk boot with no EMM386 and no sound driver.
