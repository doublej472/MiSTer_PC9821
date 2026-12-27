# hwprobe - measuring a real PC-9821

DOS `.COM` programs that measure a real PC-9821, so the core's behaviour can be checked
against the machine rather than against an emulator. Their captures are kept in
[`docs/probes/`](../../docs/probes/), and benches cite those captures as the source of
their expected values. Only the probes whose captures (or whose decoders) are still cited
are kept here.

## Building

```
make -C tools/hwprobe            # every probe; or e.g. make -C tools/hwprobe ioprobe/ioprobe.com
make -C tools/hwprobe clean
```

GNU `as`/`ld`/`objcopy` (32-bit i386 support) are all that is needed. The build is
reproducible (same source, same bytes), and it refuses an image over the 65,280-byte DOS
`.COM` limit. The binaries are not committed. `pegcwatch` builds as `PEGCW.COM` (8.3 name).
`cpusuite` is the exception to the toolchain: it is NASM (as z486's test programs are), and its
pack is generated from the suite by `cpusuite/gen_cpusuite.py` into `cpusuite/build/` (ignored).
`cpuedge` is NASM as well.

## The probes

Each tool lives in its own folder: `<tool>/<tool>.s`, an optional `<tool>_decode.py`
(the capture decoder) and a `RUN*.BAT` (the DOS batch that runs it and redirects its output).

| Probe | What it measures | Capture |
|---|---|---|
| `probe2` | the general section-selectable probe: port sweep, memory windows, ROM shadow, VRAM/CG, GDC, EMS, game port, memory switches; write-then-read sections (`/RDBACK`, `/PIT`, `/VSYNC`, `/WIPE`) are opt-in and print a `PORT: was -> now` restore report. `wipe_decode.py` decodes `/WIPE` | `R10`, `PORTS`, `WIN`, `SHADOW*`, `VRAM*`, `GDC`, `RDBACK`, `PIT*`, `VSYNC`, `WIPE-rerun`, `EMS`, `JOY`, `MEMSW`, `ATA`, `TIME`, `TRS` |
| `ioprobe` | per-port I/O access cost for every class the core's I/O wait table names, each beside an interleaved control row; absolute ns against the ARTIC counter | `IO.TXT` |
| `ideprobe` | the IDE/ATA interface: bank select, task-file read-back, IDENTIFY, DIAG/reset error bytes, the IDE IRQ | `IDE.TXT` |
| `idelat` | IDE READ latency: command -> first DRQ, per-sector PIO, throughput, poll cost; read-only on disk; self-checks its two time bases | `IDELAT*.TXT` |
| `cdprobe` | `CDPROBE [/T] [/N] [/P] [/A] [log]`: the ATAPI CD-ROM drive without a CD driver. Classifies each 0x0432 bank and device by its registers (EB14 = ATAPI; DRDY without it = the ATA disk, which gets no command), then on each ATAPI device DEVICE RESET, IDENTIFY PACKET DEVICE, TEST UNIT READY for up to 30 s with REQUEST SENSE (decoded), INQUIRY, READ CAPACITY, READ TOC, READ(10) of LBA 16-17, PLAY AUDIO MSF with READ SUB-CHANNEL each second, PAUSE and STOP; /T ejects and loads; /P plays the whole first audio track. /A adds the audio-CD rows: READ CAPACITY x10 beside the TOC's lead-out, READ SUB-CHANNEL formats 02h/03h stopped and playing, PLAY AUDIO MSF with binary minutes 229 and 234, PLAY AUDIO(10) at LBA n and 2^20 + n, MODE SENSE/MODE SELECT of page 0Eh with a data-out list (the page as found written back; SP = 1 only with the current page when it equals the page as found), then eject, READ CAPACITY and REQUEST SENSE with the tray open, load, TEST UNIT READY and READ TOC; core run `docs/probes/core/CDPROBE-CORE-rc-9aa4d36ec-s5-AUDIO.TXT`. Polled with nIEN, IR9 masked; bank, 0x064C, 0x074C and IMR put back before every log write. `RUNTEST.BAT` is the dosrun batch; the log is `A:\DOSRUN\OUT\CDPROBE.LOG` | - |
| `gfxbench` | raw bandwidth (`rep stosw`/`rep lodsw`, GRCG off) over three 32 KiB spans: GVRAM0 (A8000-AFFFF, one window) and two mixed spans that start at A0000 and A2000 and cross text, attributes, the CG window and (A2000) GVRAM | `GFXB.TXT` |
| `gfxbenc2` | per-operation GVRAM drawing latency: plane writes, GRCG, EGC, text; PW4RW, the GRCG rows and PLANE_COPY net of their matched loop-shell controls, the rest gross | `GFX2*.TXT` |
| `egcplane` | EGC time vs enabled planes: 0x4A0 set to 1/2/3/4 planes on fill, ROP-feed, put and shifted-copy shapes, net of loop-shell controls; decides plane-serial vs plane-parallel (`egcplane_decode.py`) | `EGCP.TXT` |
| `irqwd` | whether a masked 8259 request is withdrawn or held after the device is acked (keyboard, IDE, OPNA, calendar, PIT) | `IRQWD.TXT` |
| `flippro` | when a write to 0xA4 changes the displayed page: watch the screen | `FLIP.TXT` (machine unknown) |
| `probe` | the first general fingerprint, replaced by `probe2`; kept so that its capture can be reviewed | `PROBE.TXT`, `T.TXT` |
| `opnapro` | PC-9801-86 OPNA register read-back | `OPNA.TXT` |
| `sndtest` | the OPNA audio-calibration stimulus: fixed segments of known register state (FM/SSG level and frequency sweeps, rhythm, and SEG 2D-33: the -86 PCM against the FM, below) paced by the ARTIC counter; record the line-out while it runs. `tools/debug/sndtest_check.py` checks a transcript, `tools/debug/sndtest_balance.py` measures recordings | `SNDTEST-*.txt` |
| `pegcwatch` | `PEGCW <program>`: runs a child under an INT 18h hook and IRQ0/VSYNC/INT 1Ch samplers, and reports the PEGC (256-colour) state before, during (MODE rows) and after it; the plane engine is not decidable by read-back on the Xe10. `PEGC.TXT` is a V=1 capture (BASE/POST and the I18 counters unmeasured; `pegcwatch_decode.py` reads it as such) | `PEGC.TXT` |
| `memmap` | what the memory-size chain tells a DOS extender (BDA, XMS/EMS/VCPI/DPMI answers, the 15-16 MiB system space) | - |
| `txtmode` | the text plane's row geometry, as PICTURES: one fixed TRAM pattern shown in seven states (25/20/30 lines, 2 and 4 display partitions, a smooth scroll held at start word 240 + SSL 7, a SUR/SDR scroll region), a key per state; photograph each state on the machine and compare with the core's screenshot. `/T` holds each state 450 VSYNCs; `/D` (`txtmode_d.inc`, `todo/video/txtmode-residuals.md`; no keys, about 2 min 20 s, for a film with the scaler's mode overlay) first asks what loads the text pitch (P1-P7: SYNC with C/R 0x4E/0x4C/0x3E, the display-off SYNC, PITCH before and after SYNC, INT 18h after both), then shows states 3-7 with PITCH 80 after every SYNC block and an SSL sweep under SUR 29 / SDR 9, each step named in rows 0 and 3, and logs per step the bytes it sent, the CRTC and BIOS work bytes, the GDC status and CSRR answer, the frame and line rates and TRAM CRCs (`txtmode_decode.py`) | `KIT2-*-TXTMODE.TXT` |
| `line200` | a 200-line graphics picture's odd rasters, as PICTURES: rows of two colours shown under port 0x68 = 09h/08h, CSRFORM LR 2/1 and the graphics GDC's ZOOM display factor 0/2, a key per state; note black or repeated rasters in each. Logs the 0x09A0 `02h` read-back per state. `/T` holds each state 450 VSYNCs (`docs/probes/LINE200-XE10.TXT`) | - |
| `a20map` | how the A20 mask treats physical addresses above 1 MiB | `A20MAP-XE10.TXT` |
| `d8bank` | what the `0xD8000` window holds for each `0x063C` bank select | `D8BANK-XE10.TXT` |
| `fdmode` | the floppy interface mode after boot (0x00BE, the PIC masks, the 0xC8/0xCC window, the disk work bytes) and INT 1Bh SENSE on DA/UA 0x90 and 0x70 | `FDMODE-XE10.TXT` |
| `fd2dd` | ERASES the disk in floppy drive 1 (a scratch 2HD disk; the operator confirms with Y). Through the DISK BIOS: SENSE on DA/UA 0x90, 0x10, 0x30, 0x70; cylinders 8-27 formatted 2HD with C = the cylinder; cylinders 10-13 formatted 2DD (DA/UA 0x10, 8 or 9 IDs of N2), each sector written and read back, READ IDs; then READ ID on 8-27 in 2HD mode, `LOST` naming the cylinders the 2DD pass overwrote (same cylinders or every other one). Ports 0x90, 0x94, 0xBE, 0x4BE and BIOS bytes 0x493, 0x494, 0x5CA, 0x5CB at each mode change (the answer: `docs/probes/FD2DD-XE10.TXT`) | - |
| `dmaroute` | where a uPD71071 DMA byte lands when its address is in a window that is not plain RAM (the DMA-routing entries of `todo/memory/`): the 0x043F EMS page and its unmapped state, the PEGC 256-colour packed banks, B8000 and the E0004 bank registers, the 0x0461 window at 0x0A and 0x10, the CG window over a user glyph, and a plain-RAM control. The DMA source is the floppy (READ DATA of C0 H0 R1, channel 2, cut short by the DMA's terminal count; the disk is only READ). Each case runs once with a CPU copy and once with the DMA, and reads every view (the window, an alias, the storage under it) before and after; `dmaroute_decode.py` classifies each view and says whether the DMA went where the CPU went. Plain DOS, no EMM386; run from the hard disk with any readable disk (2HD, 1.44 MB or 2DD) in drive 0 or 1: the probe scans DA/UA 0x90, 0x91, 0x30, 0x31, 0x10, 0x11 (`DA=xx` first), each through the BIOS and then the controller by hand (ST3 before and after the motor-on and a 500 ms ARTIC spin-up, RECALIBRATE, READ ID), prints a DISK and a DIRECT line per try and USING DA=xx, and hands the motor back to the BIOS's own timeout | - |
| `cpusuite` | CPU correctness: runs z486's own self-checking test programs (`src/z486/tests/programs`) on the machine, each entered in the bench's start state with all of DOS below 0x9F000 moved to XMS and back; the verdict returns through the CPU-reset path (port 0xF0 + `0000:0404`). NASM; the pack `CPUSUITE.BIN` is generated by `gen_cpusuite.py` (classification in `build/CPUSUITE.LST`). Needs HIMEM and no EMM386. FAIL rows carry the program's last port-0xE4 value and its EAX at the verdict; a `CPUSUITE CPU` row records the reset signature (EDX) and CPUID. `/FROM` and `/SKIP` resume past a lock-up (below). Used by `tools/mister/mister_regress.py`'s `cpusuite` item | - |
| `crt31k` | the 31 kHz dot clock: times VSYNC (master GDC status bit 5) against the ARTIC in the as-found 24 kHz mode, then with 0x09A8 bit 0 set and the BIOS's 31 kHz master SYNC table (HSB.EXE `IGDC:31`'s sequence), then restored; `crt31k_decode.py` gives frame/line/dot rates, the 24 kHz rows calibrating the method against 21 052 600 Hz. Reboot after running | - |
| `crt24k` | the 24 kHz guest frame against TWO references in the same run: VSYNC timed with the ARTIC and with PIT channel 0 (its counting modulus, element/ARTIC ratio and the 0x0501 strap measured, so a free-running 65536 counter and the 0x6000/0x4E00 divisors both work), 60 frames x 3; `crt24k_decode.py` prints both frame rates and the PIT-vs-ARTIC ppm. On the Xe10 the PIT and the ARTIC are counts of one oscillator (pit = artic x 8 to 0.4-1.5 ppm, inside one ARTIC tick), so the PIT row is a consistency check, not a second reference: it does not say whether a frame offset is the frame or the crystal | - |
| `pegcrd` | the PEGC 256-colour palette read-back: writes a six-entry pattern in the 16-colour analogue and `0x6A` dat `0x21` 256-colour modes, reads 0xAA/0xAC/0xAE back, prints the mode/0x9A0 readbacks; the ALIAS16 and ALIAS256 marker rows give each mode's index width and storage (a 256-entry table, a 16-entry one at index & 15, or a last-write latch). `pegcrd_decode.py` classifies byte vs 0 (NP2kai vs MAME; the Xe10 captures `docs/probes/PEGCRD-XE10.TXT` and `KIT1-XE10-PEGCRD.TXT` predate ALIAS256) | - |
| `grcgpace` | the walk-bound GRCG shapes: 16- and 32-bit RMW stores and TDW `rep stos` bursts, with the plain 16-/32-bit stores and a loop-shell control, 65 536 stores x 3; ns per store beside the core's T68 numbers (`grcgpace_decode.py`) | - |
| `sdshmoo` | the SDRAM window on the card it runs on: on a `--dbg-sdram-phase` build, steps the SDRAM_CLK phase outward from nominal (ports 0x5FF0/0x5FF2) and runs a nine-pattern stress over all extended memory at each step from GVRAM-resident protected-mode code, logging errors per chip half and failing DQ bits to `SDSHMOO.TXT`; on any other build, a nominal-phase whole-memory RAM test. `sdshmoo_decode.py` gives the window per chip half; procedure in `docs/dev/sdram-margin.md`. NASM; plain DOS, no HIMEM/EMM386. Runs on the core only (the ports exist only in that test build) | - |
| `gdcfig` | the graphics GDC's figure drawing: a deterministic picture of lines, octant-arc circles and DM partial arcs, rectangles (straight and turned), an area fill crossed by COMPLEMENT/CLEAR/REPLACE lines, patterned lines, dots and 8x8 GCHRD characters (zoom 1/2/4, slanted, two directions, issued with the GRCG on; the last one's planes depend on the GCHRD start latency, T103), drawn with FIGS/FIGD/GCHRD and left on screen until a key. `gdcfig.s` is GENERATED by `gdcfig_gen.py` (every figure's datasheet parameters); dump GVRAM with `gvdump` and compare it with the core's (`gvdump_decode.py --compare`; kit 1's run is `docs/probes/KIT1-XE10-GDCFIG.BIN`) | - |
| `xe10t` | the unified timing probe (`XE10T.COM`, several include files): one harness and one timer library for every guest-visible access cost - CPU rates, GVRAM/GRCG/EGC/PEGC/TEXT memory (posted writes as nop spacing sweeps, controls generated byte-identical minus the access), every I/O port class, IRQ entry, OPNA BUSY, the PCM86 FIFO, the IDE, and opt-in the floppy, the CD, the palette and `/OPNA2` (which sound chip answers at 0x188/0x288/0x088, BUSY per write class, flag-reset/IRQ12 and timer-start latency, ADPCM-B) and `/FDC2` (the floppy controller's answers: the result after a terminal count, what holds IRQ11, the reset's interrupt, a command on an empty drive, MSR during a DMA data phase, port 0xCC's RDY in 640K mode) and `/OPNA3` (the rhythm level and key writes back to back as MDRV2 writes them, BUSY per write; `/LISTEN` adds bass-drum phases that tell by ear whether every back-to-back level write lands; `/SWEEP` steps the gap between two level writes to find, by ear, the shortest at which the first one survives; `/SWEEP /NOBUSY` the same without the BUSY wait, a bass drum and a snare per trial whose pan tells which write was kept); a calibration gate (ARTIC vs PIT vs VSYNC vs TSC), per-section CRCs, an identity stamp, ARTIC deadlines, a watchdog and a RESTORE report. `/ALL`, per-section flags, `/SELFTEST`, `/DRY`; opt-in `/RASTER` paints the visual raster-palette test (when a palette write reaches the screen; the Xe10's run is docs/probes/XE10T-XE10-RASTER.TXT). Supersedes the timing probes `gfxbench`, `gfxbenc2`, `egcplane`, `grcgpace`, `ioprobe`, `idelat` and `probe2`'s `/WIPE` W1/W5/W6 and `/TIMEREF`, which are retired once an Xe10 capture exists and their citations have moved to its `.expect` file. `xe10t_decode.py` checks, tabulates, compares (core vs machine, same binary only) and emits the `.expect` file; details in [`xe10t/README.md`](xe10t/README.md). `XE10U.COM` (the kit-2 sections) and `XE10V.COM` (XE10U plus `/MISAL`: GVRAM word stores at every dword offset in the GRCG RMW, TDW and plain modes, with the graphics display stopped, on its active lines and in its vertical blank; `xe10t/mkmisal.py` builds its one-boot CF kit) and `XE10W.COM` (XE10V plus `/MISAL2`: main-memory, GVRAM-read, TCR, text-RAM, PEGC and word-I/O accesses at every byte offset; `mkmisal.py --kit misal2`) and `XE10X.COM` (XE10W plus `/RDLAT`: GVRAM, GRCG-TCR and text-RAM reads and stores under a nop sweep - latency or rate - in the 24 kHz, 31 kHz and 640x480 modes, with an on-screen text-RAM pass; `mkmisal.py --kit rdlat`) and `XE10Y.COM` (XE10X less `/OPNA2` `/OPNA3` `/AUDIT` `/OPNA4` `/AUDIT2`, plus the kit-3 sections `/PKAB`, `/CELLS`, `/K3M` and `/REP n`; `xe10kit3/mkkit3.py` builds its one-boot CF kit) and `XE10K.COM` (XE10Y plus the K1 CPU timing sections `/K1I`, `/K1S`, `/K1C`) are the same source with other sections; the XE10L family (`XE10L`, `XE10M`, `XE10N`, `XE10A`, `XE10Q`: the harness without those sections, one group of the unattended kit's sections each) is described in [`xe10t/README.md`](xe10t/README.md) | - |
| `integ` | storage-path integrity: hashes files on the hard disk, floppy and CD and compares them with a manifest built from the image (`integ_manifest.py`). Used by `tools/mister/mister_regress.py`'s `probe` mode | - |
| `rstdtr` | IDTR/GDTR (and EDX, CR0) straight after the PC-98 CPU-only reset (out 0xF0, SHUT0 clear, the firmware's return through 0000:0404), without the POST (`todo/owner-decisions/z486-reset-state.md`); everything put back; `rstdtr_decode.py` | - |
| `rboot` | the software reboot Windows 95's WIN.COM performs (leaving MS-DOS mode, Shut Down > Restart), byte for byte: the 8255 mode word and BSR bytes that set SHUT0/SHUT1, NMI off, both GDCs blanked, a settle loop and `out 0xF0`. `RBOOT` asks for a key first (Esc quits), `RBOOT /Y` does not. A correct machine or core re-runs its POST and boots again; a screen that stays black is the failure. Plain DOS, any memory manager. The reset-set variant (`todo/capture-pending/software-reboot-reset.md`): `RBOOT /S` saves the 0x053D/0x043F/0x0461/0x0463/0x063C/0x1E8E/0x0432/0x0642/0x074C/0x0534 read-backs and the 0xF8E8F-0xF8E91 bytes to `RBOOT.TXT`, moves 0x063C, 0x1E8E and a 0xF8E90 marker (read back, put back, read again), and reboots with them moved; `RBOOT /R` at the next DOS prompt appends the same set. No SMARTDRV (the file must reach the disk before the reboot). `xe10cfg/xe10cfg_decode.py --rboot` tabulates it | `RBOOT.TXT` |
| `q9a0r` | the 0x09A0 query as the firmware leaves it: `Q9A0R tag` reads 0x09A0 twice, then writes each index 00-0F and reads it back, and appends one line to `Q9A0R.TXT`. Kit 15 runs it first in every boot's AUTOEXEC.BAT | `Q9A0R.TXT` |
| `xe10cfg` | the configuration stores (`todo/capture-pending/bios-setup-items.md`, `todo/capture-pending/software-dip-store.md`; the DIP-switch questions): the BIOS SETUP record and the software-DIP mirror in CG RAM (read through 0xA1/0xA3/0xA5 -> 0xA9, SETUP's own addressing), both software-DIP banks (0x8F1F bank select, left at the firmware's resting 0x80), the DIP-switch and SETUP-driven ports (0x31, 0x42, 0x00BE, 0x7FDB/0x7FDD/0x7FDF, 0xA460, 0x0C24/0x0C2B/0x0C2D, 0x0F40-0x0F4F, 0x188-0x18E, ...), the memory-switch cells. Read-only by default; `/WR` makes the write-then-read round trips (0x31, 0x871E, 0x851E, 0x881E, 0x8B1E, 0x9A8, a 0x68 mode write, the 0xDC000 work RAM under 0x1E8E = 0x81), each put back at once; `/MSW5 xx` writes memory switch 5 on purpose (it is meant to survive a reset; `/MSW5 01` puts the measured value back). `xe10cfg_decode.py` decodes a capture (the record checks, ~row 2 vs port 0x31, the mirror vs the ports) and `--diff A B` lists what one SETUP change moved. The 2026-11 kit added (`xe10cfg_ext.inc`): a CPU line (MSW, CR0, SIDT/SGDT, the FPU's FNINIT answer), `[0:59A]`, `/WR` rows for 0x68 with the display off and 0x6C; `/CG` (read-only: the whole user-CG store through the 0xA4000 window, the record as the ITF reads it, the saved-table length, even offsets, the 4 KiB repeat, word reads, port vs window, and the two-byte ten < 0x20 table as CRCs that `--font FONT.ROM` locates); `/CGWR` (writes code 0x7E57 at every window offset, puts it back, proves the store unchanged); `/IDE` (0x0432 sweep, 0x074E with the slave selected, 0x0433 with an interrupt pending); `/W4A0` (the EGC word read, flagged: run last, power-cycle after). Kit 2 added: `/CG`'s two-byte table also at ku 0x29/0x2C/0x78 (the video-xe10 lane's CG rows); `/IDE2` (0x0432 <- 04 06 07 10 20 22 23 40 with the task file read at each, CHECK POWER MODE with 0x0432 = 02, 07, 01 (0x0433 read at 01 and 00 while it pends) and on bank 0 with nIEN set; only the command register of a task file is written, the bank put back in every row); `/6C` (0x6C <- 80 F0 FF 70, each read back and held 3 s for the camera, then 00); `/FD` (BDA 0x055C and 0x0564-0x0583 as the boot left them, then 0x94 <- 09, 08, 200 ms, 0C: does IR11 rise; reboot after). `XE10CG4.COM` (`--defsym CG3=1 --defsym CG4=1`, kit 13) is XE10CG3 with code 0x0000 in the two-byte table and `CGRAW` lines: the whole 4 KiB window of codes 0041, 0042, 2110 and 2100 at A5 = 00 and 20 | `CFG*.TXT` |
| `mputest` | the MIDI card (MPU-PC98 / MPU-PC98II, the core's MPU-PC98II model): the option-window scan, reset ACK and latency, the card's IRQ line (IRR with the ACK pending; `/IRQU` again with IR6 unmasked and IF = 0, the IRR after the ACK read), DRR/BUSY while a UART-mode stream is written at full rate, labelled MIDI sequences to follow on a GS synth (GS reset, SC-88 Pro display text, scale, chords, running status, drums, long SysEx, pitch bend, all notes off, intelligent-mode 0xD0/0xDF), `/BYTES` (a fixed table for a byte-exact MIDI OUT comparison) and `/RAW` (a blind burst). Its op tables are generated by `mputest_decode.py`, which also decodes the capture and compares a wire capture with the NP2kai reference stream; `tests/pc9821/tb_pc9821_mpu_probe.sv` runs the same `/BYTES` script on the core. Details, the expected differences and the MPU-PC98 vs MPU-PC98II notes in [`mputest/README.md`](mputest/README.md) | `MPUTEST.TXT`, `MPUBYTES.TXT` |
| `risky` | the write-then-read rows earlier kits left out (`todo/capture-pending/port-043f-readback.md`, `todo/capture-pending/port-989x-latch.md`, `todo/capture-pending/port-0461-window.md`, `todo/capture-pending/port-043b-bit3.md`), one item per run, a power-cycle after each: `/43F` writes 0x043F with every value (the read-back, the F8000 bank and B0000 views, the firmware state put back; ROW lines committed first, so a re-run with the same `/O` file resumes after a value that hung), `/989` writes 0x9890/9892/9894/9896 and then the ITF's 0x98E0 <- 05 and times a CPU loop after each (a moved clock), `/461` compares the 0x0461 window at low pages with the same memory read directly (alias or hole), `/43B` reads the 15-16 MiB system space in unreal mode with 0x043B bit 2 and bit 3 flipped. `risky_decode.py` tabulates a capture | `KIT2-*-RISKY-*.TXT` |
| `selfmod` | a store into the prefetch window (trade T83): for each store form (`mov byte [imm]`, `mov [bx],ah`), start alignment 0-15 and distance 1-40, generates `store; nops; mov al,imm8; ret` and reports whether the old or the new immediate ran (O/N), fresh and warm. CPU only; run the same binary on the core at each clock ratio. `selfmod_decode.py` gives the first distance the store is seen and `--compare` two captures. `SELFMOD /2` (kit 2) runs the other store forms: A2D `mov [disp16],al`, BI8 `mov byte [bx],imm8`, BD8 `mov byte [bx+d8],imm8`, W16 `mov word [disp16],imm16`, and P1I/P2I/P3I the IMM form after 1/2/3 register-only instructions | - |
| `ym29` | whether YM2608 register 0x29 (the IRQ enable) gates the timer interrupts, bit by bit (v1 `docs/probes/YM29-XE10.TXT` and v2 `docs/probes/YM29B-XE10.TXT` read NO-GATE on the Xe10, but the probe leaves 0xA460 bit 0 as found, closed, and a closed 0x29 write is dropped, so neither measures the gate; XE10Q `/OPNIRQ` does, `docs/probes/XAUTO2-XE10-OPNIRQ1.TXT`): finds the OPNA at 0x188/0x288 (status, chip ID at register 0xFF, the 0x0E/0x0F/0x29 data-port reads), then for 0x29 = 1F (control), 03, 02, 01, 00 (and the as-found read when it is a value) and 1F again runs Timer A (NA 0x200) and then Timer B (NB 0xE0, the same ~9.5 ms period) for two 61440-ARTIC-tick windows each: one with INT 14h hooked and IRQ12 open (interrupts counted), one masked with the status flag and the slave IRR bit 4 polled; PIT channel 0 is latched raw at each window's ends. Saves and restores the vector, both IMRs and the OPNA timer registers (0x29 is left at its reset value 1F: reboot after it). `ym29_decode.py` prints a verdict per timer (GATES: the die model, qemu and ymfm; NO-GATE: NP2kai) and reads v1 captures too | `YM29.TXT` |
| `fdwrite` | not a probe: a floppy WRITER for the real machine. `FDWRITE image.FDW 1|2 [/Y] [/NF] [/V]` formats each track of a 2HD disk through the DISK BIOS (INT 1Bh 0Dh) with the image's own sector IDs, order, N and density (FM or MFM), writes it, reads it back and compares, three attempts per track, and stops on the first failure; only floppy units 1 and 2 (DA/UA 0x90/0x91) can be named. `/NF` writes into an existing format (the core formats a D88 track only within the space it already takes), `/V` only verifies. `d88tofdw.py` converts a D88 into its `.FDW` track container and refuses a track the BIOS cannot format (sector count other than the BIOS table's, R not 1..n, mixed N/density, deleted marks, recorded errors); `info`, `compare` (two D88s, per sector ID/order/density/data), `blank`, `empty`, `--selftest` | - |
| `d88w` | not a probe: a floppy WRITER that reads a D88 directly, for unattended runs (`dosrun`). `D88W image.d88 [daua] [/V] [/L:logfile] [/FORCE] [/CB] [/MARK]`: daua is the BIOS device code 90-93 (default 90, the first 1 MB-interface drive); any other value is refused with ERRORLEVEL 3, and the INT 1Bh wrapper refuses it again. Before it writes it reads C0 H0 R1 (MFM, N = 3 down to 0) and refuses with ERRORLEVEL 4 unless the sector starts with the scratch marker of `xe10auto/mkscratch.py` (CB, its C H R N, `XE10NSCRATCH`); `/FORCE` writes any disk. `/CB` makes R1's first byte CB (a far return, so the BIOS boots the next device: `xe10kit1/mkkit1.py`), `/MARK` writes the whole marker there, so the disk stays a scratch disk. It first checks every track of the image and refuses, with the track, sector and reason, what it cannot reproduce exactly: deleted marks, recorded errors, mixed N or density, IDs whose C/H differ from the physical track, R outside 1..n or repeated, a sector count other than the BIOS FORMAT table's, or an unformatted track before the last one. Then, per track: FORMAT (AH=5Dh for MFM, 1Dh for FM: command 0Dh + SEEK 10h + MF 40h; the image's C,H,R,N list in the image's physical order, fill E5h), WRITE (55h/15h) and READ (56h/16h) of R = 1..n in one call each, a compare, and up to three attempts with a RECALIBRATE before each retry. It stops at once on 40h, 60h or 70h. Buffers sit in 8 KiB slots that do not cross a 64 KiB DMA boundary. The log goes to `A:\DOSRUN\OUT\D88W.LOG` and is committed after each track. ERRORLEVEL 0 verified, 1 disk error or mismatch, 2 bad image or arguments, 3 not a 1 MB floppy unit, 4 not a scratch disk. Sources, in the source header: PC-9800 Technical Data Book BIOS-hen (ASCII 1992) pp. 230-251 (AH bits MT/MF/RT/SEEK, READ/WRITE/FORMAT registers, the FORMAT SC table, the DMA boundary check), NP2kai `bios/bios1b.c` `fdd_operate`/`fdfmt_biospara` and `bios/fdfmt.h`, and ReactOS freeldr `pc98disk.c` for the status codes | - |
| `rwipe` | a game's own phase timeline in its real environment: `RWIPE [/T:tag] [/N] [/C] [/S] [/B] [/P] prog` runs the program, and at its first INT 18h AH=41h, when five hashed code windows match, patches three far calls into a RAM copy of the C-Lab logo program so each of its 99 sine-wipe steps is stamped with the ARTIC (start, after the GVRAM fill, after the 100 rows, after the flip); the hardware IRQ vectors 08h-17h are wrapped during the wipe (count and time per vector), INT 60h/64h calls are logged. `/B` runs the game's shell and ends it at the next program's EXEC, so the shell's own driver chain is resident; `/P` also runs the opening program (OP.COM) up to just after its music stop, logging its DOS calls (CHDIR, open, read), INT 18h mode/text calls (the 0Dh..0Ch bracket is its CG glyph upload), every disk BIOS call and critical error, and its INT 60h/64h calls, so the logo voice's start and stop are in one row (one hashed-window patch turns its post-load `jnc` into its own error exit); `/S` stubs the music driver; `/C` runs the wipe with interrupts off; `/N` patches nothing. Appends to `RWIPE.TXT`; `rwipe_decode.py` tabulates it. `mkrwipe.py` builds the one-boot CF kit image (the user's game files, never committed) | - |
| `speed` | the core's effective speed against the machine's, the SAME binary on both (`SPEED > SPEED.TXT`, about 10 s, plain DOS, no EMM386): the gate's own Dhrystone 2.1 (`src/z486/tests/dhrystone`, built by its Makefile with its CFLAGS at 10000 and 100000 iterations; `speed/spd_start.S` replaces the bench's port-signalling startup and `speed/mkblob.py` turns its two MARK port writes into INT 40h) run in 32-bit protected mode from conventional memory and timed between its own marks, with its own validation result; then loop rows timed with the ARTIC, three trials each: a dec/jnz shell, 4 register ops, `in al,dx` at 0x02 and 0xA0, `rep movsd`/`stosd`/`lodsb` in RAM, `rep stosb/w/d` over the 32 KiB blue plane and `rep stosw` over 4 KiB of text VRAM below the 25 visible lines (both saved and put back); a PITCAL row checks the ARTIC against PIT channel 0. `speed_decode.py` gives Dhrystone/s (and the slope between the two counts), ns/op net of the shell, MB/s, and B's speed relative to A's for two captures of the same binary | `KIT2-*-SPEED.TXT` |
| `xe10z` | six guest-visible edge cases a code review left open, write-then-read and timing, each restored: `/A` (SAL, first) the undocumented shift encoding /6 against /4 (SHL) in D0/D1/D2/D3/C0/C1 forms, register and memory, 8/16/32 bits, OF forced 0 and 1 beforehand, counts 1, 2 and 0, result and pushf of both; `/D29` what a read of the DMA bound register 0x29 returns after writes naming other channels; `/SDIP` the software-DIP write masks of 0x841E in both banks (bits 1 and 0) and 0x861E bit 7; `/NMX` ATA READ NATIVE MAX ADDRESS (0xF8) to the master after IDENTIFY (capacity, word 82's HPA bit); `/MPU` the MPU-401 clock-to-host (0xE7) dither, 32 FD intervals per rate 04..0B; `/CAL` the uPD4990A TIMESET with invalid BCD and impossible dates, a valid base set before each, reads at once, +1.1 s and +2.2 s, the clock put back at the end. About 40 s, plain DOS. `xe10z_decode.py` (`--compare CORE MACHINE`, `--selftest`); `mkxe10z.py --base <earlier kit image> --out <kit image>` writes the CF kit (plain DOS, `A:\XE10Z` with `RUNZ.BAT` and `README.TXT`; the image holds the user's DOS and is never committed) | - |
| `pcm86ovf` | the PC-9801-86 PCM FIFO (0xA460-0xA46E) written past full, `PCMOVF.COM`. Stage 1 (`PCMOVF > PCMOVF.TXT`, about 100 s, silent): the byte count at which 0xA466 bit 7 (full) first reads 1, the flags after each byte written past full (depths 1 2 3 4 5 8 64, playback stopped) and the bytes the FIFO then holds (the time to 0xA466 bit 6 at 44100 Hz, 8-bit mono, converted with a rate fitted on known fills), the same with playback running, the FIFO interrupt flag (0xA468 bit 4) and slave IRR bit 4 around thresholds 7F/FE/FF, every wait an ARTIC deadline; then, in the 8-bit mono format CAL drains in and from fills of exactly 32768 bytes, `CALN` (the drain rate), `LAT` (0xA466 read 8 times back to back after the 32767th-32770th byte: does full lag the write), `IRQX` (0xA468 bit 4 and the slave IRR, with the OPNA status beside them: a drain started below/at/above the threshold, the flag after a clear write and after data writes, the threshold raised above the count while playing), `RUNL` (2048-49152 bytes past full while playing, per-256-write timing to catch a write that waits) and `DEEP` (0-40960 bytes past full with playback stopped, totals around and past 64 KiB, only d = 0 after a PLAY write waited and d <= 1024 after a RUNL write waited): the bytes kept past 32768 and where they stop; `pcm86ovf_decode.py` names each row against the core (the oldest 4-byte group dropped per byte past full: 32765 + (d-1) % 4 held) and NP2kai (the flags' count saturates at 32768). Stage 2 (`PCMOVF /A > PCMAUD.TXT`, about 66 s of sound, depths 0 1 2 3 4 5 8 64 0 1024, a case skipped only when full reads 1 before the 32768th byte for a stereo line-out recording): 16-bit stereo frames at 4134 Hz whose L sign is a PRBS at the head and tail of the fill and whose overflow bytes are anti-phase markers, so the recording shows which bytes PLAYED; `pcm86ovf_audio.py REC.WAV` fits the played stream as S[b0:] + m markers and names it DROP-NEW / KEEP-ALL (NP2kai) / CORE-SLIP4 / OVERWRITE-OLDEST / WRAP (`--selftest` renders synthetic recordings of each), and `--ring REC.WAV [--start S --dur D]` fits every model's whole stream, RING32K and RING32K-PAIR (bytes past full played first and again last) among them. `PCMOVF /S > PCMST.TXT` (about 40 s, silent) runs only `LATG` (the 0xA466 read lag as a time: the n-th byte, a delay of 0-4.0 us calibrated against ARTIC, one read, n = 1, 32767-32769 in 8-bit mono, 32768 in 16-bit stereo and at rate index 6) and `B5` (what clears bit 5: one action per fill of 32770 bytes, then a timed drain), `todo/audio/pcm86-status.md` test steps 1 and 5; stage 1's and stage 2's output are unchanged. `mkpcmkit.py` builds the one-boot CF kit (below) | - |
| `pcmvol` | the PC-9801-86 PCM volume register 0xA466 from the line out (`PCMVOL > PCMVOL.TXT`, about 2 min 15 s of sound, `todo/audio/adpcmb-cpu-fed.md`): a 689 Hz full-scale PCM sine at every attenuation 0-F of select 101, each three times (ascending, descending, shuffled) with A0 references between; one channel at a time (crosstalk); the word at -12 and -24 dB at A0 and A8; 172 and 2756 Hz at A0/A4/A8/AC; bit 4 (B0, B8); the other seven line selects at attenuation F with the FM and PCM playing; the SEG 2D FM reference and two silences. `pcmvol_decode.py --check` holds the transcript to the probe's table; `pcmvol_decode.py PCMVOL.TXT <WAV>` prints the per-step attenuation on L and R with the repeats' spread | `PCMVOL.TXT` + the recording |
| `pcmvol` (`pcmvol2.com`, `--defsym V2=1`) | the 0xA466 line selects against each source (`PCMVOL2 > PCMVOL2.TXT`, about 3 min 35 s, `todo/audio/adpcmb-cpu-fed.md`): select 000 swept over 1-F with the FM (twice), the SSG and the rhythm each alone, 08/0F with the PCM, every other select at 8 and F with each source, references between. `pcmvol2_decode.py --check` holds the transcript to `seg_tab2`; `pcmvol2_decode.py PCMVOL2.TXT <WAV>` prints each select's effect on each source, L and R | `PCMVOL2.TXT` + the recording |
| `pcmvol` (`pcmvol3.com`, `--defsym V2=1 --defsym V3=1`) | the -86 rhythm as found and after each candidate enable (0x2D, 0x29 <- 80, 0xA460 <- 01), then select 000 and the other selects against it (`PCMVOL3 > PCMVOL3.TXT`, about 1 min 50 s, `todo/audio/adpcmb-cpu-fed.md`); `pcmvol2_decode.py` reads it | `PCMVOL3.TXT` + the recording |
| `picrot` | OCW2 80h and the master 8259's priority pointer, `PICROT > PICROT.TXT`: IR0 (a PIT one-shot) and IR2 (VSYNC) both requested under IMR FF, then IMR FA and the first vector recorded, after OCW2 80h with the ISR empty (RA), 80h with IR0 in service then a specific EOI (RB), C1h then 00h (RC), and two controls; the IMR, both vectors and pry 0 (00h, C7h) put back. `picrot_decode.py` names the data sheet / QEMU / NP2kai / MAME / this RTL per row. `PICROT2.COM` (`--defsym PIC2=1`, `picrot2.inc`) holds the poll, special mask, AEOI, ICW1 and LTIM rows: `PICROT2 > PICP.TXT` the OCW-only rows, `PICROT2 /R > PICR.TXT` the ICW reinit rows (the firmware's 11 08 80 1D written back); `picrot_decode.py --v2` tabulates them | - |
| `shbank` | the 0xF8000 window after the 0x043D/0x043F write orders `docs/probes/SHADOWW.TXT` left uncaptured (`SHBANK > SHBANK.TXT`): REF rows (043D=00, 043F=Ex) name each bank's signature, then 02/Ex/00, 00/EE/00, every Ex under 02, and the 043D aliases 10/12/18; probe2 /SHADOW's method without its memory write (cli, no BIOS call, the window's 8 id bytes, 4 KiB sum and F8E8F/F8E90; 0x053D and 0x043F put back, 0x043D by probe2's search), each row's name committed to disk before its writes. `shbank_decode.py` gives the core with and without the held-off 0x043F select (and QEMU) per row | - |
| `opnax` | two OPNA questions, `OPNAX /G` and `OPNAX /J`: /G opens the extension (0xA460 bit 0) and counts IRQ12 (INT 14h hooked, the flags reset in the handler) during a 40-byte ADPCM-B memory write for 0x29 = 00 04 08 10 1F (GATE: the core, qemu, ymfm; NO-GATE; NP2kai none), restoring 0x29, 0xA460, the vector and both IMRs; /J (interactive, prompts on the screen, Esc skips) reads 0x0E after 0x0F = 80 C0 00 40 with no pad button and with one held (NP2kai/core: the pad while bit 6 is clear; MAME: only for 80). `opnax_decode.py` | - |
| `ide640` | `IDE640 > IDE640.TXT`: 0x0640 and 0x0641 on bank 00 (idle) and 01 (live) of 0x0432 with the as-found 0x064C, device 0 (A0) and device 1 (B0), no command; 0x064C and 0x0432 put back. `ide640_decode.py` (the core: 0x0641 = 00 on the idle bank, FF on the live bank). `IDE6402.COM` (`--defsym V2=1`, kit 13) adds 0x0640/0x0641 after 0x0646 <- 5A, 0x0644 <- 3C, 0x064C <- A0, a 0x064E and a 0x0642 read, and the task file with each device selected; 0x0644, 0x0646 and 0x064C put back | - |
| `rhyen` | what the PC-9801-86 extension enable (0xA460 bit 0) does to the YM2608 rhythm and to FM registers 0xB4 and 0x29, from the line out (`RHYEN > RHYEN.TXT`, about 1 min 20 s of sound): 47 scripted 1.6 s segments, every write logged with its ARTIC time; the pan bits tell a write lost while closed from one kept. `rhyen_decode.py --check` holds the transcript to the scripts; `rhyen_decode.py RHYEN.TXT <WAV>` prints each segment's L/R levels and the verdicts (see RHYEN below) | `RHYEN.TXT` + the recording |
| `adpcmb` | the YM2608 ADPCM-B fed by the CPU on the PC-9801-86 (no ADPCM RAM: extended register 0x08 with 0x100's MEMORY DATA bit clear, each byte written on BRDY), select 000 on it, and FM channel 4 and register 0x22 (the LFO) while 0xA460 bit 0 is clear, from the line out (`ADPCMB > ADPCMB.TXT`, about 2 min of sound): 68 scripted 1.4-2.0 s segments, every write logged with its ARTIC time and each ADPCM-B feed with its byte count, its first and last write and the writes that found BRDY already set. The 866.67 Hz ADPCM-B stream (delta-N 0x4000) is encoded at build time by `adpcmb_decode.py --gen` and embedded. `adpcmb_decode.py --check` holds the transcript to the scripts and prints the feeds' pace; `adpcmb_decode.py ADPCMB.TXT <WAV>` prints each segment's levels, the select-000 table and the verdicts (see ADPCMB below) | `ADPCMB.TXT` + the recording |
| `adpcmb2` | the CPU-fed YM2608 ADPCM-B on the PC-9801-86 once more, after kit 11's BRDY-paced feed played noise (`ADPCMB2 > ADPCMB2.TXT`, about 2.5 min of sound): what BRDY (0x18C bit 3) means, from logged 0x18C reads (idle, after a flag reset, under the 0x110 bit-3 mask, after START, at fixed delays after each data write, the time from each write or flag reset to BRDY over many bytes); Timer A against the ARTIC (the chip's byte period); three paced feeds of kit 11's stream (TIMED on that period, RESET-AFTER, RESET-BEFORE) and kit 11's feed as the control, each with its level against the FM and select 000. `adpcmb2_decode.py --check` holds the transcript to the scripts and states the BRDY rule and each feed's pace; `adpcmb2_decode.py ADPCMB2.TXT <WAV>` adds each feed's tone verdict, level and select-000 table (see ADPCMB2 below) | `ADPCMB2.TXT` + the recording |
| `cpuedge` | the CPU behaviours of `todo/capture-pending/cpuedge-core-recapture.md` the Intel manuals do not settle, on the machine's own CPU (`CPUEDGE`, about one second, writes `CPUEDGE.TXT`; NASM): (A) a near/far JMP/CALL to an offset beyond the CS limit in real and V86 mode, at the transfer or at the fetch, with landing pads at the truncated and the beyond-limit target; (E) o32 PUSH DS/FS at SP=2 on a 16-bit stack in real and V86 mode, with the slot's bytes; (F) a JMP from a 386 to a 286 TSS: the upper halves the 286 task finds; (G) REPNE SCASB/SCASW and REPE/REPNE CMPSB whose second element takes #PF: the frame's FLAGS; (B, and C) every task-switch source to a TSS below its minimum limit (vector, error code) and whether the old TSS was stored first; (H-O) trial tables run in real mode, registers and FLAGS in and out per trial: BSWAP with a 16-bit operand size, the undefined flags of MUL/IMUL/DIV/IDIV/AAM/AAD/AAA/AAS/DAA/DAS, the reserved and undocumented encodings (0F 07, 0F 10-13, F1 with DR6, D6, 82, F6/F7 /1, C6/C7 /1-7, FE /2-7, 8C /6-7, D0-D3 /6), F2 and F3 together on CMPS/SCAS, real-mode stack accesses across FFFFh (POPA, PUSHA, POP, PUSH, RETF, IRET), MOV r32,Sreg and MOV CR/DR with mod != 11, CR4/CPUID, SGDT/SIDT with a 16-bit operand size; (Q) #DE whose gate names a not-present segment or an offset beyond the CS limit: a double fault or the second exception (with the #GP-then-#NP and #UD-then-#NP controls); (R) a data breakpoint on the frame slot an exception, INT or #DB delivery pushes in real mode: whether #DB comes before the handler's first instruction (DR6 recorded); (D) an IDT gate beyond the IDT limit, and a triple-fault control; (S, only with `/C:S`; `segs.inc`) the segment rules outside plain protected mode: the stack width, type and limit a segment keeps in real mode, an expand-down, too-small or wrapping SS0 for a fault out of V86 mode, #SS on a stack that can hold no frame, and the selectors a failed task switch leaves; (P, last) a #PF whose own IDT gate lies on a not-present page: #DF or a second #PF (CR2 recorded). Each case enters its own real-mode, V86, protected-mode, paging or task set-up from DOS, and a shutdown comes back through the PC-98 CPU-reset return (0000:0404, SHUT0 clear, as `cpusuite` uses it), recorded as `o=RESET`. Each row's id is committed to the disk before the case runs. `/C:letters` runs only those groups, `/X:letters` leaves groups out, `/S:id` leaves out every row up to and including `id`, `/A` appends. `cpuedge_decode.py` (and `--compare`, `--expect`, `--selftest`) gives each row's answer against z486's (`docs/probes/core/CPUEDGE-Z486-EXPECT.txt`); the run steps are below | - |
| `keyscr` | not a probe: a resident key script that drives a game through a recorded run. `KEYSCR file.bin` hooks INT 18h; at each AH=02h or AH=04h call it sets the script's active keys in the BIOS key-state table at 0000:052A (and ORs them into 04h's answer), and clears them when each press ends. Times count the ARTIC from the load. `KEYSCR /D` prints the call counts and table writes. `mkgamekit.py --hdi IMAGE --keys FILE --out DIR` builds a dosrun folder of the image's game (ASCII aliases renamed back by its `RUNTEST.BAT`) and a copy of the image that loads the script from AUTOEXEC.BAT, for the core; neither may be committed. `th05_music.key` drives th05's Music Room through three track changes (`todo/audio/pcm86-lost-event-wedge.md`). Never evidence for keyboard behaviour | - |
## The Xe10 kit

`tools/hwprobe/xe10kit1/mkkit1.py --base <earlier kit image> --out <new image> [--xe10t <XE10T.COM>]` builds the 2026-11 kit 1 (its batches, MENU and owner README are in the script; the image holds NEC's DOS and is never committed).

`tools/hwprobe/xe10kit2/mkkit2.py --base <kit 1 image> --out <new image> --xe10u <XE10U.COM> --games <dir> [--xe10t <XE10T.COM>]` builds kit 2: the SPEED reference, XE10U `/OPNA4` and `/AUDIT2`, `TXTMODE /D` and three games filmed in one video, then the RISKY writers, each followed by a power-cycle prompt. Its state machine is kit 1's plus a CONFIG.SYS per step (a game runs under its own image's drivers: `SETCFG` copies the step's CONFIG and reboots before the step's flag is written). `<dir>` holds the game folders the user extracts from their own library images (the script's header names them); the image holds NEC's DOS and the games, so it is never committed. `gtimer` (`GTIMER n`, not a probe) ends a game step: it stays resident with its own tick (PIT channel 0 on INT 08h, IR0 unmasked) and also wraps INT 0Ah/15h/18h/1Bh/21h/33h, and after n seconds of ARTIC time, at a call made while DOS and the disk BIOS are idle, makes RBOOT's software reboot.

`tools/hwprobe/xe10kit3/mkkit3.py --base <earlier kit image> --out <new image>` builds kit 3 (2026-11): one boot, no keys, about 12 minutes on the core, results in `A:\KIT3`: `XE10Y /SELFTEST`, `/K3M`, `/PKAB`, `/CELLS`, `/MISAL2 /RDLAT /REP 2`, `XE10CG3 /CG` (`xe10cfg` built with `--defsym CG3=1`: the kit-3 CGX rows; `xe10cfg.com` is unchanged), then the XE10W `/MISAL2` and XE10X `/RDLAT` kit binaries again in the same boot (with `/PKAB` they tell the binary from the boot). `--quick` adds `/QUICK` to the XE10Y steps. The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/pcm86ovf/mkpcmkit.py --base <earlier kit image> --out <new image>` builds the PCMKIT (2026-11): one boot to `A:\PCMKIT`; `RUN` runs PICROT, IDE640, PCMOVF stage 1, OPNAX /G, SHBANK and last OPNAX /J (the one step that asks for input: no pad button, then one held), each to its own `.TXT`; `RUNJ` is the last step alone (after a hang in SHBANK); `RUNA` is PCMOVF stage 2 for the line-out recording, whose settings (stereo, 44.1/48 kHz, no AGC, peaks near -6 dB, `PCMAUD-XE10.WAV`) are in the kit's `README.TXT` (the script holds it). The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10kit7/mkkit7.py --base <earlier kit image> --out <new image> [--pcmvol <PCMVOL.COM>]` builds kit 7: one boot to plain DOS at `A:\KIT7`, where the owner starts the line-out recorder and types `RUNPCMV` (the recording settings are in the kit's `README.TXT`, which the script holds). The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10kit8/mkkit8.py --base <earlier kit image> --out <new image> [--pcmvol2 <PCMVOL2.COM>]` builds kit 8: one boot to plain DOS at `A:\KIT8`, where the owner types `RUNPCMV2` with the line-out recorder running, once with each -86 board (`README.TXT` in the kit). The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10kit9/mkkit9.py --base <earlier kit image> --out <new image> [--pcmvol3 <PCMVOL3.COM>]` builds kit 9: one boot to plain DOS at `A:\KIT9`, where the owner types `RUNPCMV3` with the line-out recorder running, once, with the installed -86 board. The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10kit10/mkkit10.py --base <earlier kit image> --out <new image> [--rhyen <RHYEN.COM>]` builds kit 10: one boot to plain DOS at `A:\KIT10`, where the owner types `RUNRHYEN` with the line-out recorder running, once, with the installed -86 board. `--folder <dir>` writes only the `KIT10` folder (`RHYEN.COM`, `RUNRHYEN.BAT`, `README.TXT`), the files a run on the core needs. The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10kit11/mkkit11.py --base <earlier kit image> --out <new image> [--adpcmb <ADPCMB.COM>]` builds kit 11: one boot to plain DOS at `A:\KIT11`, where the owner types `RUNADPB` with the line-out recorder running, once, with the installed -86 board. `--folder <dir>` writes only the `KIT11` folder (`ADPCMB.COM`, `RUNADPB.BAT`, `README.TXT`), the files a run on the core needs. The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10kit12/mkkit12.py --base <earlier kit image> --out <new image> [--adpcmb2 <ADPCMB2.COM>]` builds kit 12: one boot to plain DOS at `A:\KIT12`, where the owner types `RUNADPB2` with the line-out recorder running, once, with the installed -86 board. `--folder <dir>` writes only the `KIT12` folder (`ADPCMB2.COM`, `RUNADPB2.BAT`, `README.TXT`). The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10kit13/mkkit13.py --base <earlier kit image> --out <new image>` builds kit 13: 29 steps, one per boot, no keys and no media, about 50 minutes, results in `A:\KIT13`; XAUTO's state machine, `--dry` simulates the boots, `--report` and `--import` take the returned folder. The run sheet and the table of every open Xe10 item is [`xe10kit13/README.md`](xe10kit13/README.md). The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10kit14/mkkit14.py --base <earlier kit image> --out <new image>` builds kit 14 on kit 13's machinery: 43 steps, one per boot, no keys and no media, about an hour, results in `A:\KIT14`; the risky steps and `/EGCH` (the 0x04A2 hang isolate) come last. The run sheet is [`xe10kit14/README.md`](xe10kit14/README.md). The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10kit15/mkkit15.py --base <earlier kit image> --out <new image>` builds kit 15 on kit 13's machinery: 22 steps, one per boot, no keys and no media, about 30 minutes, results in `A:\KIT15`; `/VECTI` and `/EGCH` come last. `A:\ATT` holds the attended tests, one `RUN*.BAT` each. The run sheet is [`xe10kit15/README.md`](xe10kit15/README.md). The image holds NEC's DOS, so it is never committed.

`tools/hwprobe/xe10auto/mkauto.py --base <earlier kit image> --out <new image>` builds XAUTO, the unattended kit: every step that is safe without a person, one step per boot in `A:\XAUTO`, kit 1's state machine (a step's flag is written before it runs, so a step that hangs is skipped after a power cycle and `RUNLOG.TXT` records it), `STAMP` and `RBOOT /Y` between steps, `DONE.FLG` at the end. The steps are one list in the script; a step that needs the scratch floppy in drive 1 or the line-out recorder says so. `--folder DIR` writes only the `XAUTO` folder. The image holds NEC's DOS, so it is never committed. `--audio` builds XAUD instead, the line-out session (`XE10B.COM`): eight steps on one recording, the first two the first touch after a power-on and after a software reboot, one prompt (lower the recorder gain) before the last; the run sheet is `tools/hwprobe/xe10t/README.md` "XE10B.COM: the line-out session". `--xport` builds XPORT, the undecoded-port session (`XE10P.COM`): seven read-mostly steps, one port family per boot, no prompt; the run sheet is `tools/hwprobe/xe10t/README.md` "XE10P.COM: the undecoded-port session". `--unified` builds XUNI, the unified session: the boot-sector probe (`bootprb/`, a 2HD floppy's boot sector that reads the -86 and IDE registers before the BIOS sound init and stashes them for `XE10F /BOOTRD`), the typematic rows with a key held, a second line-out session (`XE10E.COM`) and silent re-measures; the run sheet is `tools/hwprobe/xe10t/README.md` "The unified session (XUNI)".

`make -C tools/hwprobe kit KIT_DIR=<dir>` assembles one session's worth of probes for the real
machine: `A/` (the DOS session: XE10CFG, RBOOT, FDMODE, PROBE2, MPUTEST, SNDTEST and the
`xe10kit/A/RUN*.BAT` batches, one per step), `W95/` (the files for the 720 KB disk of the
Windows 95 floppy checks) and `RUNLIST.TXT` (`xe10kit/RUNLIST.TXT`: what to copy and connect,
the SETUP change before each boot, the batch to run after it, what to listen for, and the files
to bring back). The kit is build output and is not committed. `xe10kit/mkimg.sh` turns it into a bootable
hard-disk image (8 heads x 17 sectors, the Xe10 IDE BIOS's layout) from a disk the user's NEC
MS-DOS 6.20 FORMAT has partitioned and made bootable (the steps are in the script's header):
it boots into `A:\KIT` and prints `xe10kit/IMG/MENU.TXT`. The image holds NEC's DOS, so it is
never committed.

## Running a probe

1. **Run a new or changed probe on the core first.** It must finish and restore what it
   touches; only then is it fit for the real machine.
2. Boot the machine fresh to a plain DOS prompt (no EMM386 unless the probe says otherwise),
   copy the `.COM` and its `RUN*.BAT` to the disk, and run the batch; it redirects stdout to a
   `.TXT`. DOS filenames are 8.3 and `.BAT` files must be CRLF (`unix2dos`).
3. Copy the capture off before the next step, and run the SAME binary on the core so the two
   captures are comparable. A probe that wraps another program (`pegcwatch`) must be run from
   that program's own directory.
4. Commit raw captures under `docs/probes/` unmodified (CRLF and all) and decode them with the
   tool's `_decode.py`.

Write DOS files as bytes. Audio comparisons need a recording discipline: set levels before the
run, keep AGC/limiters off, and compare within-recording ratios (`tools/debug/sndtest_balance.py`).

### CPUSUITE on the real machine

`CPUSUITE [/P:n] [/A] [/FROM:name] [/SKIP:name ...] [name]` (the usage comment at the top of
`cpusuite/cpusuite.asm` is the full reference). Copy `CPUSUITE.COM` and `CPUSUITE.BIN` to the
disk and boot without EMM386 (HIMEM only). Each row of `CPUSUITE.TXT` is committed before its
program starts, so a program that locks the machine leaves its name as the last row with no
verdict. To run the rest of the pack after that, reboot and resume from it and skip it:

```
CPUSUITE /FROM:debug_task_ibp /SKIP:debug_task_ibp
```

`/FROM`, `/SKIP` and `/A` APPEND to the existing `CPUSUITE.TXT` (a new `BEGIN ... FROM=name`
row), so the first run's rows stay in the file; a plain `CPUSUITE` replaces it. Every program
named in a `/SKIP` gets the row `<name> SKIP` and the END row ends ` SKIP=s`. Up to 16 `/SKIP`s;
a value follows `:`, `=` or a blank; an unknown name stops CPUSUITE before it writes anything.
Copy `CPUSUITE.TXT` off the machine between runs anyway.

A FAIL row reads `<name> FAIL verdict=FF data=xxxxxxxx eax=xxxxxxxx`: `data` is the whole EAX
at the program's last write to the bench's data port 0xE4 (`none`: it wrote none; an 8- or
16-bit write is its low byte or word), `eax` the EAX the verdict write was made with (absent
when the program reset without a verdict). Both travel through DMA channels 0/1's address and
count registers, which the harness restores (`cpusuite/prelude.inc`, "THE DETAIL REGISTERS").
The `CPUSUITE CPU` row after BEGIN gives `ac` (EFLAGS.AC toggles: a 486), `cpuid`
(`none`, or the vendor and leaf-1 signature), `bda486` (the firmware's boot-time copy of the
reset DX at 0000:0486), `detail` (`dma`, or `none` when the DMA registers do not read back)
and `resetdx` (EDX after a CPU reset: the component ID); a row ends ` resetdx=` only when a
program's reset gave a different EDX.

`cpusuite/triage/` holds the sources of the `tri_*` programs that
`docs/probes/CPUSUITE-XE10-triage.TXT` names: variants of suite programs and new probes, each
made to end FAIL so its row carries `data=`/`eax=` (the first comment line of each says what
they hold). The 26-program pack of that capture was built by copying them into the
`tests/programs/` of a z486 checkout at the fork commit 6833250, pointing `SUITE` in
`gen_cpusuite.py` at that checkout's `tests/`, and running
`gen_cpusuite.py --only <the 20 tri_* names>,ac_v86_iret,bswap_486,callgate_newstack_ss,cpl3_priv_gp,debug_bn_noenable,debug_bn_noenable_dr123`
(the six suite programs as they were at that commit). The capture's `out dx, al` rows predate
the prelude's whole-EAX fix (`docs/probes/README.md`).

### CPUEDGE on the real machine

`todo/capture-pending/cpuedge-core-recapture.md`: run it once on the Xe10 and bring back one file. Steps for the session:

1. Build it: `make -C tools/hwprobe cpuedge/cpuedge.com`. Copy the built `cpuedge.com`
   to the Xe10's DOS disk (any of the kit CF cards, or a floppy) as `\CPUEDGE\CPUEDGE.COM`, with
   `tools/hwprobe/cpuedge/RUNCE.BAT` beside it (CRLF, as committed). The core ran the binary with
   sha256 `65e8d6348c79e15904461b4be3cf85d819092aa4584245807b4d8cd1621f0e85` (16818 bytes); bring
   that one, so the two captures compare byte for byte.
2. Boot the Xe10 to plain DOS: no EMM386 (CPUEDGE refuses to run in virtual 8086 mode and says so),
   HIMEM and DOS=HIGH are fine, no TSR that hooks the timer. 384 KiB of free conventional memory.
3. `CD \CPUEDGE`, then `RUNCE`. It takes a few seconds; the screen fills with the rows and ends
   `CPUEDGE END rows=0058` and `CPUEDGE finished: bring back CPUEDGE.TXT`. Some cases shut the
   CPU down on purpose (D-INT40-L007 always does): the machine does NOT reboot, the CPU alone is
   reset and CPUEDGE carries on (the screen keeps its text). The very last case, P-PF-IDTPF, may
   hang the machine (a CPU that retries the page-fault delivery without end): that is a result,
   not a failure. Power-cycle and bring the file back; nothing runs after it.
4. If the machine hangs or reboots instead: power-cycle, boot to DOS, and `TYPE CPUEDGE.TXT`: the
   last line is the id of the case that hung, with nothing after it. Resume after it with
   `CPUEDGE /S:<that id> /A` (for example `CPUEDGE /S:J-0F07 /A`), which appends the remaining rows
   to the same file; repeat if another case hangs (P-PF-IDTPF is the last row, so nothing is left
   to resume after it). Note each id that hung.
5. Bring back `CPUEDGE.TXT` (and a photo of the screen if anything hung). It is committed as
   `docs/probes/CPUEDGE-XE10.TXT`, unmodified, and decoded with
   `python3 tools/hwprobe/cpuedge/cpuedge_decode.py --compare docs/probes/core/CPUEDGE-CORE-r6-c3ef0e7b-s5.TXT docs/probes/CPUEDGE-XE10.TXT`.

The run changes nothing that outlives it: both 8259 masks, DOS's IDTR and CR0, port C (SHUT0) and
0000:0404 are put back after every case, and A20 after a reset (the GDTR is left as the last case
loaded it, as `cpusuite` leaves it).

#### Group S: the segment edges

`todo/cpu/cpu-segment-edges.md`. The same binary with `/C:S`, 36 rows, a few seconds:

1. `make -C tools/hwprobe cpuedge/cpuedge.com`; copy `cpuedge.com` and
   `tools/hwprobe/cpuedge/RUNSEG.BAT` into one directory of the machine's DOS disk. Run it on the
   core first, then take the same file to the Xe10.
2. Boot plain DOS as above (no EMM386), and run `RUNSEG`. It ends `CPUEDGE END rows=0024`. A row
   may reset the CPU (`o=RESET`): CPUEDGE carries on by itself.
3. If the machine hangs: power-cycle, `TYPE CPUEDGE.TXT`, note the last id, and run
   `CPUEDGE /C:S /S:<that id> /A` for the rest; then `COPY CPUEDGE.TXT CPUSEGS.TXT`.
4. Bring back `CPUSEGS.TXT`. `cpuedge_decode.py CPUSEGS.TXT` names each answer, and `--compare`
   sets it beside the core's.

Writing sections are opt-in, run under `cli`, save every as-found byte and print the
restore proof. A section that hangs is identified by a `BEGIN:` line with no matching `END:`.

### RHYEN on the real machine (the -86 extension enable and the rhythm)

With 0xA460 bit 0 clear the Xe10's -86 rhythm is silent and base-bank reads of 0x10-0x1F, 0x22, 0x29 and 0xB4-0xB7 return FF; with it set the rhythm plays (`todo/audio/adpcmb-cpu-fed.md`). RHYEN (`rhyen/rhyen.s`, `make -C tools/hwprobe rhyen/rhyen.com`) asks what the closed state does to writes, to a sounding drum and to a key. Each segment is a script (`scr_*`) of writes and waits from the slot start, run from `seg_list`: the 2756 Hz PCM marker (alignment), a silence, two passes of the tests below with their references, an FM reference and a silence. Every script but the marker and the floor opens the extension and silences every source first, and again at 1.4 s. CLOSE writes SSG register 0x0B before 0xA460 <- 00, so a data byte whose select a closed board ignored lands on a silent register.

| script | what it does (ms from the slot start) | what it answers |
|---|---|---|
| `sd_both`, `sd_l`, `sd_r`, `sd_tl1f` | the snare (0x19, IL 1F) at TL 3F on L+R, L, R, and at TL 1F; hits at 200, 550, 900 | the references |
| `b_pan` | pan L open; close at 50; 0x19 <- R at 80; open at 120; hits | L: a closed write is lost; R: kept |
| `b_tl` | TL 3F open; close; TL 1F; open; hits | the TL-3F level: lost; the TL-1F level (-24 dB): kept |
| `c_cycle` | TL 1F, pan L; close at 50, open at 120; hits, nothing rewritten | registers kept / TL reset / pan reset (silent) |
| `top_ref` | the top cymbal (0x1A, 0x1740 ROM bytes long) keyed at 100 | the reference for the windows below |
| `c_key` | close at 50; the cymbal keyed at 100 (closed); open at 200; keyed at 750 | its tail after opening: the key was kept and ran ("mute") or lost ("drop") |
| `d_close` | the cymbal keyed at 100; close at 160; open at 360; keyed at 900 | while closed: continues or cut; after reopening: its tail resumes (output muted, the chip ran on) or stays silent (keyed off); a later key sounds |
| `e_l`, `e_r` | FM channel 1 (440.104 Hz) with 0xB4 = 80, 40 | the references |
| `e_closed` | 0xB4 = 80 open; close; played closed | the closed FM: L only (pan honoured) or both (mono) |
| `e_store` | 0xB4 = 80 open; close; 0xB4 <- 40; open; played | L: lost; R: kept |
| `e_cw` | as `e_store`, played closed | the two above together |
| `f_on`, `f_off` | FM channel 4 (extended bank, 0xB4 = C0) with 0x29 = 80, 00, keyed with 0x28 <- F4; channel 1 still holds the `e_` voice (pan L) | whether 0x29 bit 7 changes what the key F4 plays (the sides and level) |
| `f_store` | 0x29 <- 00 open; close; 0x29 <- 80; open; channel 4 played | shaped like `f_on`: kept; like `f_off`: lost (only when the two differ) |

1. Run it on the core first (`RUNRHYEN`, `rhyen/RUNRHYEN.BAT`; the same `KIT10` folder, `mkkit10.py --folder`), record the HDMI or analog audio, then `python3 tools/hwprobe/rhyen/rhyen_decode.py --check RHYEN.TXT` and `rhyen_decode.py RHYEN.TXT <WAV>`.
2. `tools/hwprobe/xe10kit10/mkkit10.py --base <kit-9 image> --out <kit-10 image>` builds kit 10. One run with the installed -86 board, after a cold start, the kit-9 recorder settings; the line out's L and R must reach the recorder unswapped.
3. The decoder band-limits the take to 20 Hz-20 kHz, places every window from the logged write times, judges each test against the references of its own pass and prints the verdicts per pass (`PASSES DISAGREE` when the two differ), then which of its four models the take matches: `drop` (writes to the selects that read FF closed are lost while closed, every drum keyed off when bit 0 drops, the closed FM mono, NP2kai's extendchannel), `mute` (every write kept, only the rhythm output silenced while closed), `reset` (`drop`, and the rhythm registers cleared on the drop) and `gate` (the writes `drop` loses are lost, nothing else changes at the close, and with 0x29 bit 7 clear the key F4 keys channel 1).

**Result (kit 10, board 1; `docs/probes/RHYEN-XE10.TXT`, decoded in `docs/probes/RHYEN-steps-XE10.txt`).** Both passes agree on every test and the `gate` model matches every verdict. While 0xA460 bit 0 is clear the base-bank writes to the rhythm (0x19 pan, 0x11 total level, the 0x10 key), to 0xB4 and to 0x29 are dropped: `b_pan` plays L (-24.10 dBFS, R -83.05), `b_tl` the TL-3F level, `c_key`'s cymbal never sounds, `e_store` and `e_cw` play L, `f_store` plays as `f_off`. Closing keys nothing off and mutes nothing: `d_close` equals `top_ref` in every window to 0.01 dB (key+0-60 ms L -25.56, 80-250 ms -32.06, 280-640 ms -40.76 dBFS), and `c_cycle` keeps the registers. FM channel 1 keeps its pan while closed (`e_closed` L -18.22, R -91.03 dBFS). With 0x29 = 80 the key F4 plays channel 4 on both sides (L -18.21, R -18.51 dBFS); with 0x29 = 00 it plays L only at -18.22 dBFS, channel 1's own level and pan (`e_l` L -18.22): read as channel 1 keyed through the YM2608's 3-channel key alias (the key's channel bit 2 counts only with 0x29 bit 7 set, YM2608-LLE `fmopna_impl.c:940-944`), an inference from the level. Channels 4-6 while closed and a closed 0x22 write are ADPCMB's rows (below). The core's dry run of the same binary on 9bebcb59 (`docs/probes/core/RHYEN-CORE-9bebcb59-s8-steps.txt`) stores those writes, keys the rhythm off at the close, plays the closed FM mono and ignores 0x29 bit 7. The core follows the Xe10 (`tb_pc9821_opna_rhythm_enable`, `tb_pc9821_opna_extend`).

### ADPCMB on the real machine (the CPU-fed ADPCM-B, select 000 on it, channel 4 and 0x22 closed)

RHYEN leaves three things unmeasured: the ADPCM-B under select 000, FM channels 4-6 while 0xA460 bit 0 is clear, and a 0x22 write made then. The -86 board has no ADPCM RAM, so ADPCMB (`adpcmb/adpcmb.s`, `make -C tools/hwprobe adpcmb/adpcmb.com`) feeds the ADPCM-B from the CPU: 0x100 = 80 (START, MEMORY DATA clear), then each byte of the stream written to register 0x08 once a 0x18C read finds BUSY clear and BRDY set, interrupts off for the 1.6 s of the feed (YM2608 Application Manual; ymfm `ymfm_adpcm.cpp` `adpcm_b_channel::request_data`; YM2608-LLE `mode8 ... // cpu->dec`). At delta-N 0x4000 the chip should take 6933.3 bytes a second; the transcript's `ADPCM` line per feed gives the pace it actually took. The scripts run as RHYEN's do: the 2756 Hz PCM marker, a silence, two passes, an FM and an ADPCM-B reference; every script opens the extension and silences every source first and again at its tail.

| script | what it does (ms from the slot start) | what it answers |
|---|---|---|
| `fmref` | FM channel 1 (440.104 Hz, TL 0, 0xB4 = C0) keyed 100-1100 | the FM reference |
| `aref` | the ADPCM-B stream (866.67 Hz, half the decoder's range, 0x10B = FF, L+R) from 100 ms | the ADPCM-B reference: its level against `fmref` |
| `astep` | the same with 0xA466 <- 01..0F (select 000) written at 50 | select 000 on the ADPCM-B, each step against the two nearest `aref` |
| `fm08` | `fmref` at 0xA466 = 08 | the same-run check of the FM's law at 08 |
| `g_on` | channel 4 (0x29 = 80, programmed through 0x18C/0x18E, C0) keyed 100-1100 | the channel-4 reference |
| `g_close` | channel 4 keyed at 100; close at 600; open at 1000; key off at 1500 | while closed: continues or silent; after reopening: sounds or silent |
| `g_keyc` | channel 4 programmed open; close at 50; 0x28 <- F4 at 100 (closed); open at 700 | a closed key: sounds while closed, after opening, or not at all |
| `g_xw` | 0x148 <- 7F open (the extended select parked); close; 0x140 <- 7F (channel 4's operator-1 TL) at 70; open; keyed at 100 | plays: the closed extended-bank write was lost; silent: kept |
| `l_off`, `l_on` | channel 1 with 0xB4 = F7 (AMS 3, PMS 7) and operator 1 AM on, 0x22 = 00 / 0D (LFO on, 9.63 Hz) | the steady and the modulated references |
| `l_store` | 0x22 <- 0D written closed at 70; open; played | modulated: kept; steady: lost |
| `l_closed` | 0x22 = 0D written open; close; played closed | the LFO while closed: present or absent |

1. Run it on the core first (`RUNADPB`, `adpcmb/RUNADPB.BAT`; the `KIT11` folder, `mkkit11.py --folder`), record the HDMI or analog audio, then `python3 tools/hwprobe/adpcmb/adpcmb_decode.py --check ADPCMB.TXT` and `adpcmb_decode.py ADPCMB.TXT <WAV>`.
2. `tools/hwprobe/xe10kit11/mkkit11.py --base <kit-10 image> --out <kit-11 image>` builds kit 11. One run with the installed -86 board, after a cold start, the kit-10 recorder settings.
3. The decoder band-limits the take to 20 Hz-20 kHz, places every window from the logged times, and prints the ADPCM-B's level against the FM's next to what the chip's arithmetic gives (+5.92 dB for this stream), the select-000 table (L, R, model, tol, n and margin, as `pcmvol2_decode.py` prints, beside this board's FM law and the core's), the verdicts per pass and which of its four models the take matches: `core` (this tree: no tone from a CPU-fed ADPCM-B and an unpaced feed, channels 4-6 muted while closed, 0x28 and 0x22 taken closed, 0x18C/0x18E dropped closed), `mute` (the same with a paced, audible ADPCM-B on the FM's select-000 law), `gate` (the board only drops writes: channel 4 plays on closed, 0x22 dropped like 0xB4) and `split` (the ADPCM-B outside select 000, channels 4-6 keyed off at the close and keyless while closed, the extended bank written closed, no LFO while closed).

**Result (kit 11, board 1; `docs/probes/ADPCMB-XE10.TXT`, decoded in `docs/probes/ADPCMB-steps-XE10.txt`).** Both passes agree and the `gate` model matches every FM verdict. With 0xA460 bit 0 clear nothing is muted: channel 4 sounding at the close plays on at +0.0 dB closed and reopened (`g_close`), keyed with 0x28 <- F4 while closed it sounds (`g_keyc`), its TL written through 0x18C/0x18E while closed is lost (`g_xw` plays as `g_on`), a 0x22 <- 0D written closed is dropped (`l_store` steady, AM 0.2 dB) and an LFO set open keeps modulating closed (`l_closed` AM 10.5-10.6 dB, as `l_on`). The core follows (`tb_pc9821_opna_extend`). The ADPCM-B rows are void: BRDY read set after every data write, the feed wrote about 37160 bytes a second and the take played noise (ADPCMB2 below).

### ADPCMB2 on the real machine (the CPU-fed ADPCM-B's BRDY rule, three paced feeds)

Kit 11's feed wrote each byte once a 0x18C read found BUSY clear and BRDY set. On the Xe10 (kit 11's transcript: every feed's `late` = bytes - 1) BRDY was already set at the first such read after every data write, so the feed ran at about 37160 bytes a second against the chip's 6933.3, and the take played noise: its ADPCM-B level and select-000 answers are void. ymfm clears BRDY on a 0x08 write and sets it when the unit fetches (`ymfm_adpcm.cpp` `adpcm_b_channel::write`, `request_data`); NP2kai holds it while its CPU FIFO has room (`sound/adpcmc.c` `adpcm_status`); on the Xe10 a 0x110 <- 80 flag reset clears it (`docs/probes/XE10T-XE10-OPNA2.TXT` `FR_ADB`). ADPCMB2 (`adpcmb2/adpcmb2.s`, `make -C tools/hwprobe adpcmb2/adpcmb2.com`) measures the rule and feeds the same stream three ways, interrupts off:

| script | what it does | what it answers |
|---|---|---|
| `tcal` | Timer A (NA = 0: 1024 FM samples, 128 bytes at delta-N 0x4000; ymfm `ymfm_fm.ipp`) flags timed against the ARTIC, 64 periods | the chip's byte period in ARTIC ticks; TIMED follows it when it is within 0.3 % of 576/13 |
| `b_idle` | 0x18C read and watched (every change logged) idle, after a flag reset, masked (0x110 <- 08) and unmasked, after START, after a flag reset in playback, then 48 flag resets each followed by a read until BRDY, then stopped | whether START sets BRDY, the flag reset clears it, it comes back on its own and after how long, and the mask |
| `b_write` | after START: six data writes, each followed by reads at fixed delays (0-177 ticks, four byte periods); four writes each followed by a flag reset; four flag resets each followed by a write; then 32 writes, 48 write-then-reset and 48 reset-then-write steps, each followed by a read until BRDY | whether a data write clears BRDY; the time from each write or reset to BRDY, so the unit's period |
| `aref`, `astep` per feed | the stream (16 bytes 08, which leave the decoder's start state as it is, then kit 11's 866.67 Hz stream) from 100 ms, 0xA466 <- 01..0F for the steps; the feed is the parameter's bits 7:4: TIMED (each byte at its own ARTIC time on tcal's period, phased half a period after a BRDY that follows a write and a flag reset), RESET-AFTER (wait BRDY, write, flag reset), RESET-BEFORE (wait BRDY, flag reset, write), BRDY (kit 11's, once) | each feed's pace and tone; on a valid feed the level against `fmref` and select 000 |

The run: the marker, a silence, `tcal`, `b_idle`, `b_write`, one pass per paced feed (`fmref`, six `aref`, the fifteen steps in threes between them, `fm08`), a silence after each, `fmref` and the BRDY feed's `aref`, then `b_idle` and `b_write` again: 81 segments.

1. Run it on the core first (`RUNADPB2`, `adpcmb2/RUNADPB2.BAT`; the `KIT12` folder, `mkkit12.py --folder`), record the HDMI or analog audio, then `python3 tools/hwprobe/adpcmb2/adpcmb2_decode.py --check ADPCMB2.TXT` and `adpcmb2_decode.py ADPCMB2.TXT <WAV>`.
2. `tools/hwprobe/xe10kit12/mkkit12.py --base <kit-11 image> --out <kit-12 image>` builds kit 12. One run with the installed -86 board, after a cold start, the kit-11 recorder settings.
3. `--check` prints the BRDY rule from both BRDY passes: `latched` (set at START and by each take, cleared only by the flag reset), `ymfm` (cleared by a data write, set by the take, the flag reset leaves it), `level` (set throughout) or `other`, with the period fitted to the times BRDY came back, and the mask's effect. The full decode judges each feed on its references: the 866.67 Hz tone against the rest of 100 Hz-6 kHz, `valid` at 20 dB or more (the stream decodes to 30.1 dB), `garbled` under 10, `none` when nothing stands over the floor; on a valid feed it prints the level against the arithmetic (+5.92 dB) and the select-000 table beside this board's FM law and the core's, as kit 11's decoder does, and which of its three chips the run matches: `latched`, `ymfm`, `core` (BRDY set throughout, no tone).

**Result (kit 12, board 1; `docs/probes/ADPCMB2-XE10.TXT`, decoded in `docs/probes/ADPCMB2-steps-XE10.txt`).** Both BRDY passes agree. BRDY is set at START and a data write never clears it (tags 11-16). A flag reset clears it only while a written byte waits for the unit's take: a write then a reset reads `20` until the take, every cons step waiting for it, one step per byte period (44.31 ticks, 144.2 us, the take's rate); with nothing waiting the read after a reset finds it set (tags 07, 22, 24, 31-34, cons reset-only), so a reset then a write lets a second byte in before the take (cons reset-then-write: two steps per byte period, every other step waiting a few ticks for the take). The decoder's `level` verdict counts only resets with nothing waiting; tags 21 and 23 and the write-then-reset steps are the clears. The 0x110 bit-3 mask hides BRDY; 0x100 <- 00 in playback reads `0C`, then a reset `08`; PCMBSY reads set from START. TIMED and RESET-AFTER play the 866.67 Hz tone clean (+33.8 dB over the rest of 100 Hz-6 kHz) at 6933 bytes a second; RESET-BEFORE writes 13863 a second and garbles, as does the BRDY feed. The ADPCM-B at level FF reads +5.76 dB over the FM TL-0 carrier (the chip's arithmetic +5.92) and select 000 takes it down on this board's FM law within 0.02 dB (01-0D). The core's dry run on d4f06ba2 (`docs/probes/core/ADPCMB2-CORE-d4f06ba2-s1-steps.txt`) took no CPU byte and held BRDY through every reset in playback. The core follows the Xe10 (`tb_pc9821_opna_adpcmb_cpu`).

### SNDTEST on the real machine (the -86 PCM against the FM)

`todo/audio/adpcmb-cpu-fed.md`: one line-out recording of the whole run, and its transcript. SEG 2D-33 come after
the 45 OPNA segments, which are unchanged:

| seg | plays | length |
|---|---|---|
| 2D | FM reference: SEG 01's 440.104 Hz sine, TL 0 | 1.5 s + 0.5 s silence |
| 2E | 86-PCM 689.0625 Hz sine (44100 Hz / 64), 16-bit stereo, peak 7FFF on L and R, 44100 Hz, 0xA466 = A0 (the maximum) | 1.5 s + 0.5 s |
| 2F, 30, 31 | the same at 0xA466 = A1, A4, A8 (the volume law) | 1.5 s + 0.5 s each |
| 32 | SEG 2D's FM and SEG 2E's PCM together | 1.5 s + 0.5 s |
| 33 | the FM reference again | 1.5 s + 0.5 s |

The PCM is fed by polling (no interrupt is enabled), stopped and its FIFO reset after each
segment, and 0xA46A/0xA468 are put back at the end; 0xA460 is only read. The whole run takes about
1 minute 45 seconds.

1. Build it: `make -C tools/hwprobe sndtest/sndtest.com`. The core ran the binary with sha256
   `426fa0cd1c6b2cad7d8c4635685e3c4a38f120146a9d62d1f44b04671b9deafa` (13923 bytes); bring that
   one. Copy it to the Xe10's DOS disk as `SNDTEST.COM` with `sndtest/RUNSNDT.BAT` (CRLF).
2. Boot the Xe10 in the configuration `docs/probes/SNDTEST-xe10.TXT` was taken in, with the
   PC-9801-86 answering at 0x188 (SETUP's chip-ID line in `SNDTEST.TXT` reads 01;
   `docs/probes/SNDTEST-XE10-SND.TXT` is a setting where it reads FF and nothing plays), to plain
   DOS: no sound driver, no TSR that hooks the timer.
3. Recorder on the board's LINE OUT (not headphones), 48 kHz (or 44.1 kHz) stereo 16-bit WAV, AGC,
   limiter, noise reduction and normalisation off, input gain set so a full-scale signal peaks
   near -6 dBFS (the loudest rows are the PCM at A0 and SEG 32, FM and PCM together; the
   quiet/loud LOUD rows before them are also loud). Do not change any gain during the run.
4. Start the recorder, then `RUNSNDT`; stop the recorder after `SNDTEST DONE`.
5. Bring back `SNDTEST.TXT` and the WAV. The transcript is committed as
   `docs/probes/SNDTEST-XE10-PCM.TXT`, unmodified; check it with
   `python3 tools/debug/sndtest_check.py docs/probes/SNDTEST-XE10-PCM.TXT` (every PCM ledger line
   `full=000000 empty=000000` and a `drain=` other than FFFFFF says the feed kept up) and measure the
   recording with `python3 tools/debug/sndtest_balance.py <the WAV>` (its last three tables: PCM86/FM,
   the 0xA466 steps, the SEG 32 sum). The core's run is
   `docs/probes/core/SNDTEST-CORE-r6-c3ef0e7b-s5.TXT` (PCM86/FM +18.08 dB, the PCM joined at unit
   gain); the Xe10's is `docs/probes/SNDTEST-XE10-PCM.TXT`, measured in
   `docs/probes/SNDTEST-balance-XE10-PCM.txt` (+15.31 dB; `--channel L`/`R` per channel).

### PCMVOL on the real machine (the 0xA466 volume steps)

`todo/audio/adpcmb-cpu-fed.md`: PCMVOL measures every 0xA466 select-101 step (the Xe10's runs with two -86 boards:
`docs/probes/PCMVOL-XE10.TXT`, `docs/probes/PCMVOL-steps-XE10.txt`,
`docs/probes/PCMVOL-steps-XE10-board2.txt`; the core's: `docs/probes/core/PCMVOL-CORE-9bebcb59-s8.TXT`).
It plays 94 segments from a fixed table (`seg_tab` in `pcmvol.s`), each a 1.4 s slot holding
about 1.0 s of tone:

| segments | plays |
|---|---|
| 00 | the start marker: 2756.25 Hz at A0, full scale |
| 01, 5D | zero PCM frames at A0 (the noise floor under each tone frequency) |
| 02, 5C | the FM reference: SNDTEST SEG 2D's 440.104 Hz sine at TL 0 |
| 03-3D | 689.0625 Hz, peak 7FFF on L and R: A1..AF ascending, AF..A1 descending, then a fixed shuffle, an A0 reference after every three or four steps |
| 3E-41 | L only and R only at A0 and A8 (the muted side is the crosstalk) |
| 42-46 | the word at >>2 (-12.04 dB) and >>4 (-24.08 dB) at A0 and A8, then A0 |
| 47-4E, 4F | 172.27 Hz and 2756.25 Hz at A0, A4, A8, AC, then A0 |
| 50-52 | B0 and B8 (bit 4 set), then A0 |
| 53, 5B | the FM reference and the A0 PCM together (the controls) |
| 54-5A | the same after 0xA466 <- 0F, 2F, 4F, 6F, 8F, CF, EF (the other line selects at attenuation F), each written back to attenuation 0 (00, 20, ...) after its segment |

The PCM is fed by polling as SNDTEST's is (no interrupt); playback is stopped and the FIFO reset
after every segment, 0xA46A and 0xA468 are put back as found and 0xA466 is written A0 at the end.
The other seven 0xA466 lines are left at attenuation 0, which may not be how the machine had them:
reboot before using sound software.

1. Build it: `make -C tools/hwprobe pcmvol/pcmvol.com`; run it on the core first (the same
   binary, `RUNPCMV` from `pcmvol/RUNPCMV.BAT`), record the core's HDMI or analog audio and check
   the transcript: `python3 tools/hwprobe/pcmvol/pcmvol_decode.py --check PCMVOL.TXT`.
2. Boot the Xe10 to plain DOS (no sound driver, no TSR that hooks the timer) with the PC-9801-86
   at 0x188; `tools/hwprobe/xe10kit7/mkkit7.py` builds such a CF image with the probe in `A:\KIT7`.
3. The recorder on the board's LINE OUT (not headphones), stereo, 16-bit (or 24-bit), 44.1 or
   48 kHz, uncompressed WAV; AGC, limiter, noise reduction, enhancement and normalisation off;
   input gain set so the loudest rows (full-scale PCM at A0, and the PCM plus the FM in 53-5B)
   peak between -6 and -2 dBFS, never at 0. The gain is not touched during the run.
4. Start the recorder, wait 2 seconds, type `RUNPCMV`; stop the recorder 2 seconds after
   `PCMVOL DONE`.
5. Bring back `PCMVOL.TXT` and the WAV. The transcript is committed unmodified as
   `docs/probes/PCMVOL-XE10.TXT` (the core's as `docs/probes/core/PCMVOL-CORE-<build>.TXT`); the
   WAV is not committed (name it by its sha256 and length). `pcmvol_decode.py PCMVOL.TXT <WAV>`
   checks the transcript, aligns the recording to it by the A0 segments' onsets (it prints the
   recorder's clock error against the ARTIC and the worst onset residual), and prints: PCM86/FM;
   each step's attenuation against the mean of its two nearest A0 references, per channel, as
   mean +- standard deviation of its three repeats, beside its margin over the silence floor;
   one-channel levels and crosstalk; the smaller words; the other frequencies; bit 4; and the
   line selects' effect on the FM and the PCM.

### PCMVOL2 on the real machine (the 0xA466 line selects against each source)

`todo/audio/adpcmb-cpu-fed.md`: in PCMVOL, 0xA466 <- 0F (select 000 at attenuation F) took the FM down 84-90 dB and
left the PCM alone. PCMVOL2 (`pcmvol.s` built with `--defsym V2=1`, `make -C tools/hwprobe
pcmvol/pcmvol2.com`; PCMVOL.COM is unchanged by it) asks which sources each select governs and
how: 153 segments of 1.4 s (`seg_tab2`), about 3 min 35 s. Every segment writes 0xA466 <- `pre`
before its sound and `post` after it; the setup and the end write every line to attenuation 0
(00, 20, ... E0).

| segments | plays |
|---|---|
| 00, 98 | the start marker (2756 Hz PCM at A0); the closing silence |
| 01 | zero PCM frames (the noise floor at every source's frequency, and the rhythm's broadband floor) |
| FM block | the SEG 2D FM tone (440.104 Hz, TL 0) after 01..0F ascending, then 0F..01 descending, then 28, 2F, 48, 4F, ... E8, EF (every other select at 8 and F, each put back to 0 after), a reference (pre 00) after every three or four |
| SSG block | SNDTEST's SSG channel A square (TP 284, 439.4 Hz, volume 15) through the same select-000 sweep once and the same other-select rows |
| RHY block | the snare (IL 1F, TL 3F, pan L+R) keyed every 100 ms, ten times, through the same rows |
| PCM block | the 689 Hz PCM at A0 after 08, 0F, 2F, 4F, 6F, 8F, CF, EF, with references |
| 97 | the FM reference |

1. Build it and run it on the core first (`RUNPCMV2`, `pcmvol/RUNPCMV2.BAT`), record the HDMI or
   analog audio, `python3 tools/hwprobe/pcmvol/pcmvol2_decode.py --check PCMVOL2.TXT`, then
   `pcmvol2_decode.py PCMVOL2.TXT <WAV>`. The core attenuates the whole YM2608 output by select
   000 on the table of `pc9821_snd86_analog.sv` and the PCM by select 101, and nothing by the other
   lines: the select-000 rows read that table for the FM, SSG and rhythm (01 -0.913 ... 0E -63.94
   dB, 0F at the floor), the PCM rows and the other selects 0.000, and the check passes all 153
   segments.
2. `tools/hwprobe/xe10kit8/mkkit8.py --base <kit-7 image> --out <kit-8 image>` builds kit 8 (plain
   DOS at `A:\KIT8`); the image holds NEC's DOS and is never committed.
3. On the Xe10, the recording set-up of PCMVOL (line out, stereo, unprocessed, the kit-7 input
   level): start the recorder, wait 2 s, `RUNPCMV2`, stop 2 s after `PCMVOL2 DONE`. Kit 8 ran once
   on each of the two -86 boards (`docs/probes/PCMVOL2-XE10-B1.TXT`, `-B2.TXT`); a later run uses
   the installed board only.
4. Commit the transcript unmodified, name the WAV by its sha256 and length, and run
   `pcmvol2_decode.py`: the select-000 table (per source, attenuation 1-F, L/R/model, the FM's two
   passes, each row's margin over the floor) and the other selects at 8 and F against every source.
   The rhythm rows are valid only where its references sound (see PCMVOL3).

### PCMVOL3 on the real machine (the -86 rhythm's enable, and select 000 on it)

`todo/audio/adpcmb-cpu-fed.md`: PCMVOL2's rhythm did not sound on the Xe10 from plain DOS (`docs/probes/PCMVOL2-steps-XE10-B1.txt`), so its RHY rows say nothing about the line selects. PCMVOL3 (`pcmvol.s` built with `--defsym V2=1 --defsym V3=1`, `make -C tools/hwprobe pcmvol/pcmvol3.com`; PCMVOL.COM and PCMVOL2.COM are unchanged by it) plays 76 segments of 1.4 s (`seg_tab3`), about 1 min 50 s: the snare as found twice, then after each candidate enable in turn (kind 6: a write to register 0x2D at its reset setting, 0x29 <- 80, 0xA460 <- 01), then select 000 at 1-F up and down and every other select at 8 and F against the snare, with references, an FM tone at 0x08 between references, a PCM reference and silences. At the end 0x29 is written 00, 0xA460 is put back as found (bits 1:0) and every 0xA466 line is at attenuation 0.

1. Run it on the core first (`RUNPCMV3`), then `pcmvol2_decode.py --check PCMVOL3.TXT` and `pcmvol2_decode.py PCMVOL3.TXT <WAV>` (the tool reads PCMVOL3 by its first line). The core keeps the rhythm silent until 0xA460 <- 01 and models select 000 on the whole YM2608 output: the references before that enable at the floor, every later one at one level (within 0.01 dB), and the select-000 rows on the core's table (01 -0.913 ... 0E -63.94 dB, 0F at the floor), the other selects 0.000.
2. `tools/hwprobe/xe10kit9/mkkit9.py --base <kit-8 image> --out <kit-9 image>` builds kit 9 (plain DOS at `A:\KIT9`, never committed). One run with the installed -86 board, after a cold start, the kit-8 recorder settings.
3. The decoder prints the rhythm references in order with each enable between them: the first enable after which they rise off the floor is the machine's; then the select-000 table for the rhythm, with tolerances from this one recording (half the L/R difference and the repeats' spread).
4. Commit the transcript unmodified and the decoder's output beside it. The rhythm's level is its RMS over 20 Hz-20 kHz: when an attenuation switches, the line out shifts below 20 Hz, which a broadband RMS reads as a floor near -34 dB at 0D-0F.

Results (kit 9, board 1, `docs/probes/PCMVOL3-XE10.TXT`, measured in `docs/probes/PCMVOL3-steps-XE10.txt`): 0xA460 reads 40 out of reset; the snare is at the floor (about -85 dBFS) as found and after 0x2D and 0x29 <- 80, and sounds from 0xA460 <- 01 on (L -24.09, R -24.39 dBFS), so the enable is 0xA460 bit 0. Select 000 takes it down on the board's FM and SSG law (01 -0.915, 08 -15.601, 0C -28.695, 0D -37.407 dB, within 0.04 dB of PCMVOL2's FM and SSG on board 1), 0E and 0F at the floor; the other selects at 8 and F within 0.001 dB. The core's run of the same binary on a build that played the rhythm with the extension closed is `docs/probes/core/PCMVOL3-CORE-9bebcb59-s8.TXT`. One question is left (`todo/audio/adpcmb-cpu-fed.md`): whether the closed extension drops the rhythm's register writes (what the core models) or mutes its output.
