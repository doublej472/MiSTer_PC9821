# XE10T - the unified timing probe

`XE10T.COM` measures, in one run and with one harness, every guest-visible access cost the
core prices (or leaves free): the CPU's own rates, GVRAM/GRCG/EGC/PEGC/TEXT memory, every I/O
port class, IRQ entry, OPNA BUSY, the PCM86 FIFO, the IDE, and opt-in the floppy, the CD and
the palette. `xe10t_decode.py` checks a capture, turns it into tables, compares a core capture
with a machine capture of the SAME binary, and writes the `.expect` file benches cite.

It supersedes the timing probes `gfxbench`, `gfxbenc2`, `egcplane`, `grcgpace` (never run; it
is the `/GRCG` section here), `ioprobe`, `idelat` and the timing sections of `probe2`
(`/WIPE` W1/W5/W6, `/TIMEREF`). They stay until a machine capture of XE10T exists and their
citations have moved to its `.expect` file; their captures stay in `docs/probes/` as history.
One old-probe defect is recorded here rather than fixed: probe2 `/WIPE` W5's 57.115 Hz is a
fencepost (63.2 frames counted as 64; the machine runs 5445 ARTIC ticks per frame, as
`CRT31K.TXT`; `probe2/wipe_decode.py` prints the caveat beside W5), and W5's 434 lines per frame
carries the same fencepost (the line edges over the window give about 440).

## Building

```
make -C tools/hwprobe xe10t/xe10t.com
```

The build assembles `xe10t.s` (which includes `lib.inc`, `selftest.inc` and the `sec_*.inc`
files), refuses a forward `.equ` (`xe10t_decode.py --check-source`: GAS reads a not-yet-defined
symbol in an Intel-syntax operand as a memory reference), refuses an image over 48,896 bytes
(the buffers live at 0xC000-0xFFFF of the program's segment), and stamps the identity block
(`--stamp`: SHA-256 prefix of the image and CRC-32 of its constant part). The build is
reproducible; the header line of every capture carries the stamp and the CRC the program
computed over itself at run time, and the decoder refuses to compare captures of different
binaries.

### XE10U.COM: the kit-2 sections

```
make -C tools/hwprobe xe10t/xe10u.com
```

`XE10U.COM` is the same source assembled with `XE10U` defined (`as --defsym XE10U=1`): the
harness, CAL, the media-free sections, `/OPNA2`, `/OPNA3` and `/AUDIT`, WITHOUT `/IDE`, `/FDC`,
`/CD`, `/RASTER` and `/FDC2` (`sec_storage.inc`, `sec_fdc2.inc`, `sec_raster.inc`), and WITH
`/OPNA4` (`sec_opna4.inc`) and `/AUDIT2` (`sec_audit2.inc`). XE10T.COM is at its size limit and
its `/FDC2` captures compare only against the same binary, so the new sections went into a
second binary and `xe10t.com` builds byte for byte as before. The header reads `build=gas-xe10u`
and the default output is `XE10U.TXT`; the decoder handles both binaries (and, as for XE10T,
compares only two captures of one binary).

| Command | What |
|---|---|
| `XE10U /OPNA4 /O OPNA4.TXT` | `todo/audio/opna-busy-write-loss.md`: a timer A / timer B 1-count start written straight after 0, 8, 32, 64 and 128 BUSY-polled FM data writes (silent registers, no key-on), 8 trials each; then the opna-xe10 lane's rows: the 0x18A read map of 0x00-0xFF with the extension closed and open, 0x29 read around its writes (open), and STATUS3 with timer A; silent, about 6 s; plain DOS, no sound driver; reboot after (0x29 left at 1F) |
| `XE10U /AUDIT2 /O AUDIT2.TXT` | the closed items `irq15-line-masked` and `word-io-byte-ports`: the calendar's IRQ15 line sampled masked for 100 ms per 0x128 setting with and without a 0x128 read at each rise; word `OUT` to 0x09 (word_term), 0x0A (no term) and 0x6C (minus_term) read back on P and P+1; word `IN` shapes of the ports `/AUDIT` did not take; `in ax,P` against `in al,P` timing (does a word read fetch P + 1); about 3 s; press no key |

Reboot after each (both restore what they write; the kit reboots between steps anyway).

### XE10V.COM: `/MISAL`

```
make -C tools/hwprobe xe10t/xe10v.com
```

`XE10V.COM` is XE10U assembled with `XE10V` defined as well (`--defsym XE10U=1 --defsym
XE10V=1`): every XE10U section plus `/MISAL` (`sec_misal.inc`), so `xe10u.com` builds byte for
byte as the binary of the kit-2 `/OPNA4` and `/AUDIT2` machine captures. The header reads
`build=gas-xe10v`, the default output is `XE10V.TXT`, and only in this binary does `time_call`
(lib.inc) call the section's raster sync before a window.

| Command | What |
|---|---|
| `XE10V /MISAL /O MISAL1.TXT` | the GVRAM store cost by alignment (the core's Xe10 table charges a misaligned word one period inside a dword and two across one, unmeasured) and with the graphics display on (`todo/video/gvram-store-period.md`); about 2 minutes, no keys; plain DOS |

`/MISAL` runs the same rows in three store modes (`RMW`: 0x7C <- C0; `TDW`: 0x7C <- 80; `PLN`:
the GRCG off) and three phases (the tag's last part): `_O` the graphics display stopped (INT 18h
AH=41h, the prompt state of every `/GVRAM` and `/GRCG` row); `_A` with INT 18h AH=42h CH=C0
(640x400) and AH=40h, each window started 614 ARTIC ticks (2 ms) after the VSYNC fall, on the
active lines; `_V` the same display, each window started at the VSYNC rise, inside the 33-line
vertical blank. Every window is at most about 0.7 ms. The rows (n = 1024 stores, 512 dwords,
50 blit rows):

| Shape | Store | Settles |
|---|---|---|
| `W0` `W1` `W2` `W3` | `mov word es:[di],ax`, DI = 0/1/2/3, DI += 4 (swept) | every store at one dword offset: W1 a misaligned word inside a dword, W3 one across a dword boundary, W2 the aligned upper-half control |
| `WA` | the same, DI = 1, DI += 2 (swept) | offsets 1, 3, 1, 3: the `/GVRAM` W16ODD shape (the existing capture's link) |
| `B0`, `D0` | byte, DI += 1; dword, DI += 4 (swept) | the byte control; the aligned dword (TDW, RMW and plain dword with graphics on: `todo/video/gvram-store-period.md`) |
| `SW0` `SW1` `SW3` | `rep stosw` of 1024 words from DI = 0/1/3 | a word string from an odd DI (offsets alternate 1, 3) |
| `MW0` `MW1` `MW3` | `rep movsw` of 1024 words from RAM | the same as a copy from main memory |
| `BL0` `BL1` (RMW, PLN) | 50 x `mov cx,20; rep movsw`, DI += 80 a row, from DI = 0 / 1 | Rusty's C-Lab logo wipe row (`docs/probes/RWIPE-XE10.TXT`) |

Also `P MISAL RASTER_O` / `RASTER_G` (8 frames and the VSYNC pulse, before the `_O` rows and
after the display is on), a STATE line with the as-found BDA 0x054C/0x054D and port 0x31, and
`I MISAL sync_to=` (polls of the raster sync that expired; those windows started unsynced). The
decoder prints per mode and phase each shape's ns per store (PIT median at nop=0), W1/W0 and
W3/W0 beside the core table's 1 and 2 periods, the odd-DI string rows against the W1/W3 mean,
Rusty's row per word, graphics on against off per shape, and flags a `_V` window longer than the
blank (`PAST-BLANK`) or an `_A` one past the active lines (`PAST-ACTIVE`). `mkmisal.py --base
<kit image> --out <image>` builds the one-boot CF kit (two `/MISAL` runs; the image holds NEC's
DOS and is never committed).

### XE10W.COM: `/MISAL2`

```
make -C tools/hwprobe xe10t/xe10w.com
```

`XE10W.COM` is XE10V with `XE10W` defined as well (`--defsym XE10U=1 --defsym XE10V=1 --defsym
XE10W=1`): every XE10V section plus `/MISAL2` (`sec_misal2.inc`), so `xe10v.com` stays the binary
of the `XE10V-XE10-MISAL*` machine captures. Header `build=gas-xe10w`, default output `XE10W.TXT`.

`XE10W /MISAL2 /O MIS2RUN1.TXT` (about 2 minutes, no keys, plain DOS) times the other paths a
misaligned access takes, each family at byte offsets 0, 1 and 3 (2 where it matters) with byte
and dword controls; tags are `<FAMILY>_<K>[_<PHASE>]`:

| Families | Accesses | Phases |
|---|---|---|
| `RLWH RLWM RLDH RLDM RSWH RSWM RSDH RSDM RLBH RSBH` | main-memory word/dword/byte loads and stores; `H` repeat over 1 KiB (L1-warm), `M` walk 64 KiB at a 16-byte stride (every access a new line); K = 15 and 13 cross a 16-byte line | none |
| `RMSW RMSS RMSD` | `rep movsw` to dst +K, from src +K, `rep movsd` to dst +K, in main memory | none |
| `GRW GRD GRB GLSW GLSD GMVR GMVV` | GVRAM plain loads, `rep lodsw/lodsd`, `rep movsw` GVRAM->RAM and GVRAM->GVRAM | `_O _A _V` |
| `TCRW TCRB` | the GRCG TCR (0x7C = 80) word and byte compare reads | `_O _A _V` |
| `BLSS` | the logo wipe's row under the GRCG RMW from a main-RAM source at SI = 1 to DI = 0 / 1; `BLSS_9` = SI 0 to DI 1 (`/MISAL` BL1) | `_O _A _V` |
| `XCW XCB XCR XAW XAR` | text RAM code/attribute word stores (swept), byte store, word loads, in the saved off-screen 0x1000-0x1FFF | `_O _A _V` |
| `PKW PKD PKR` | PEGC 256-colour packed bank 0 word/dword stores (swept), word loads | `_O _A _V` |
| `IOIW IOIB IOOW IOOB` | `in ax` at 0x30-0x33 (0x33 reads 0x33/0x34, a word across a dword) and the two-byte control; `out ax` (AX = 0) at 0xA4, 0xA5 and 0xA3 (across a dword) and the two-byte control | none |

The EGC is not included (its pace is trade T101 in `docs/dev/trade-candidates.md`, and its odd-address rows
would need the copy shape's own setup). The decoder prints each family's ns per unit at every
offset and its ratio to the base offset (K = 0; `IOOW`: K = 4); comparing a machine capture with a
core capture of this binary prints both, so the core's current charge stands beside the machine's.
`mkmisal.py --kit misal2` builds the one-boot CF kit (results in `A:\MISAL2`).

### XE10X.COM: `/RDLAT`

```
make -C tools/hwprobe xe10t/xe10x.com
```

`XE10X.COM` is XE10W with `XE10X` defined as well (`--defsym XE10U=1 --defsym XE10V=1 --defsym
XE10W=1 --defsym XE10X=1`): every XE10W section plus `/RDLAT` (`sec_rdlat.inc`), so `xe10w.com`
stays the binary of the `XE10W-XE10-MIS2RUN*` machine captures. Header `build=gas-xe10x`, default
output `XE10X.TXT`. Only in this binary does `run_case` (lib.inc) take its nop list from
`ks_ptr0`, which `/RDLAT` points at `rd_ks` (0, 2, 4, 8, 16, 32, 64) and every other section
leaves at the shared `sweep_ks`.

`XE10X /RDLAT /O RDLAT1.TXT` (about 3 minutes, no keys, plain DOS) answers two questions:

1. **Are GVRAM, GRCG-TCR and text-RAM reads a latency or a rate?** Every earlier read row was a
   tight loop (nop 0), which reads the same under both. Here every read row is a nop sweep: if
   the CPU waits for each read, the nops add to the time (latency); if the next read only waits
   out a period, the nops hide in it until the knee (rate). The store rows of the same classes
   are the rate-shaped control.
2. **The raster penalty in other display modes**: the same rows in 640x400 at 24 kHz (the `/MISAL`
   display), 640x400 at 31 kHz (INT 18h AH=30h AL=0C BH=2x, then AH=42h CH=C0) and the 640x480
   256-colour mode (AH=30h AL=0C BH=31, the Windows 95 PC-9821 driver's call, with the PEGC's
   packed mode on), and a text-RAM pass on the displayed cells (offset 0) beside the off-screen
   0x1000 rows of `/MISAL2`.

Tags are `<FAMILY>_<MODE><PHASE>`, MODE 24/31/48, PHASE as `/MISAL` (`O` display stopped, 24 only;
`A` 2 ms after the VSYNC fall; `V` from the VSYNC rise). n = 512 per window, DI += 4:

| Families | Accesses | Modes |
|---|---|---|
| `GRW GRD GW` | plain GVRAM word load, dword load, word store (plane B) | 24, 31 |
| `GLSW GMVR` | `rep lodsw`, `rep movsw` GVRAM -> RAM (nop 0 only) | 24, 31 |
| `TCRW TDW` | GRCG 0x7C = 80: the TCR word read, the TDW word store | 24, 31 |
| `RMW` | GRCG 0x7C = C0 word store | 24, 31 |
| `XCR XCW` | text code word load/store at 0xA1000 (off screen) | all |
| `XCRS XCWS XARS XAWS` | text code / attribute word load/store at 0xA0000 / 0xA2000 (on screen) | all |
| `PKR PKW` | PEGC packed bank 0 word load/store | all |

Each mode is read back with AH=31h (AL bit 2 and BH bits 5:4 must be the ones asked, else
`SKIP RDLAT reason=mode31|mode48`) and timed by `P RDLAT RASTER_<M>` (8 frames). The whole text
RAM 0xA0000-0xA3FFF is saved to the buffer and compared after the copy back (`RESTORE RDLAT
TRAM_0000_1FFF`); AH=30h with the as-found AL/BH and AH=0Ch put the display back, with readback
RESTORE lines for AH=31h's AL and BH and port 0x09A8 bit 0. The decoder prints per family, mode
and phase the ns per access at nop 0 and at the last nop, the work the nops added, the part of it
the access hid (`hidden_ns`, its largest h(k) = (c(k) - c(0)) - (g(k) - g(0)), g the row's and c
the control's ns per access) and that over the access's own cost (`hidden_frac`): LATENCY at or
below 0.2, RATE at or above 0.5, MIXED between. It prints the active-over-blank ratio per mode,
flags a raster row whose frame is not the mode's (`MODE-NOT-SET`), and `PAST-BLANK` /
`PAST-ACTIVE` with each mode's own geometry (`RD_GEOM`). `mkmisal.py --kit rdlat` builds the
one-boot CF kit (results in `A:\RDLAT`).

### XE10Y.COM: the kit-3 sections and `/REP`

```
make -C tools/hwprobe xe10t/xe10y.com
```

`XE10Y.COM` is XE10X with `XE10Y` defined as well, WITHOUT `/OPNA2`, `/OPNA3`, `/AUDIT`, `/OPNA4` and
`/AUDIT2` (their binaries keep them; this one needs the room) and WITH `sec_kit3.inc`. Header
`build=gas-xe10y`, default output `XE10Y.TXT`. Only in this binary does `run_case` print a STATE
line before every row while `/PKAB` asks for it, and `time_call` make a drain read before a window
while `/PKAB`'s drain pass runs (lib.inc, `[k3_rowst]`, `[k3_drain]`).

| Command | What |
|---|---|
| `XE10Y /PKAB /O PKAB.TXT` | the PEGC store A/B (the same store reads 182.8 ns in XE10X `/RDLAT` and 145.4 ns in XE10W `/MISAL2`): three rounds, each `/MISAL2`'s phase sequence (tags `_M<r>`), `/RDLAT`'s 24 kHz sequence (`_R<r>`), factor rows (`_FA<r>`, `_FV<r>`: PKW straight after the 256-colour mode is turned on, after a PKR row, 60 frames later, at DI = 1, at DI = 0x4000, the dword), the cache as found (`_C<r>`), the L1 cache off (`_N<r>`: CR0.CD/NW and WBINVD, put back) and a drain read before every window (`_D<r>`: it cannot test the write buffer, which time_call's ARTIC and PIT reads already empty); a STATE line before every row (none with `/NOSTATE`, XE10K v2) (the 0x9A0 queries, BDA, 0x09A8, CR0, the PEGC registers, ticks since the 256-colour mode went on, the row's destination as its own setup leaves it); about 3 minutes |
| `XE10Y /CELLS /O CELLS.TXT` | `todo/video/gvram-store-period.md`'s cells by the `/RDLAT` method: the 31 kHz two-word rows (TCRWM TCRD GWM GD TDWM TDD RMWM RMD XCRM XCWM), 24 kHz with the 256-colour mode on (`2P`: text, PEGC and the 0xB8000 rows), 31 kHz 640x400 with it on (`3P`), 640x480 (`48`), and the 0xF00000 aperture (PAW PAR PAD in `2P` and `48`, with `X APER` proving the window); about 4 minutes |
| `XE10Y /K3M /O K3M.TXT` | PIT one-byte count writes, IDIV B0F8h/1Eh (`todo/cpu/cpusuite-silicon.md`), 0xE0000 in the 16-colour mode (`todo/capture-pending/e0000-dma-write.md`), the GDC blank's place in the line (`todo/video/gdc-sync-raster.md`), IDENTIFY DEVICE / PACKET task-file read-back (the review's IDE finding); a few seconds |
| `XE10Y /MISAL2 /RDLAT /REP 2 /O REP.TXT` | `/REP n` (1-9): every selected section n times in one boot, in table order each pass. The decoder analyses the first pass as before and prints every R row's spread across the passes (`REP-SPREAD` past 3 %) |

### The XE10L family: the unattended kit's sections

`xe10t.s` with `XE10L` defined is the harness alone (ID, CAL, SELFTEST, RESTORE, the decoder's
line grammar) without any XE10T-K section, plus one group of new sections chosen by a second
symbol (`l_tab.inc`; each group's table is `l_<g>_tab.inc`). The other XE10 binaries build byte
for byte as before.

| Binary (`make -C tools/hwprobe xe10t/<name>.com`) | Sections |
|---|---|
| `XE10L.COM` (`LGV`, video) | `/GDCM` (LPEN, GRCG TCR plane subsets, 0xA8 read-back, GDC command timing), `/PEGCR` (0xE0100-0xE019F and the 0xF00000 gate), `/RAST2` (24 kHz and 640x480 frame rates, GDC status run lengths, and `DRS`: the master status bit 0 read under 0-16 nops, an 0x5F wait, a second read, a 0xA0 read and a 0x02 read between reads, three windows each, raw run histograms), `/GVST` (GVRAM/EGC store variants, and `PAT`: the EGC pattern register as found and after each load source and register write, dumped through a pattern-feed store; `/PSEED` leaves it at a known seed so the next boot's as-found row shows whether a reboot clears it), `/GDCRUN` (generated GDC figures: arcs, partial MASK, EAD carry, GCHRD), `/RSTV` (CPU-only reset to the first VSYNC, RSTDTR's method; not in `/ALL`) |
| `XE10M.COM` (`LGM`, system and silent sound) | `/OPNK`, `/PCMK`, `/IRQS`, `/IOK`, `/KBDK`, `/MPU2`, `/CALSET` (sets the calendar and puts it back; not in `/ALL`) |
| `XE10N.COM` (`LGN`, storage) | `/IDEK` (the boot CF; writes only to its last 64 sectors past every partition and 64 MiB, re-writing what it read; attended only: on the Xe10 the DOS writes after its SHAPE rows went to the wrong sectors, `todo/storage/xe10n-idek.md`), `/IDEKI` (the ATA interrupt path of the boot CF, read-only on the media, unattended; not in `/ALL`; below), `/FDPORT`, `/DMAK`, `/FDW` (only the scratch disk in drive 1 that `xe10auto/mkscratch.py` lays out, checked by its marker sector; writes only cylinders 72 and 74) |
| `XE10A.COM` (`LGA`, recorded audio) | `/MARKB=nn` `/MARKE=nn` `/MARK=nn` (the step markers: two-tone YM2608 chords coding begin/end and the id), `/PCMFMT`, `/ADPB`, `/ENVF`, `/ENVS`, `/BEEP`; `xauto_audio.py` finds the markers in a long recording, splits it per step and analyses each (`--scan`, `--split`, `--compare`, `--sweepn`, `--ssgsteps` (the level of each SSG envelope step of `/ENVS` E9S, E0S and EBS), `--selftest`). `/ENVF` and `/ENVS` run their first rows with 0xA460 bit 0 as found (on the Xe10 clear, which drops the writes to 0x10-0x1F, 0x22 and 0xB4-0xB7: docs/probes/RHYEN-XE10.TXT, docs/probes/ADPCMB-XE10.TXT), then the same LFO and drum questions with it set: `OAM0-7` `OPM3` `OPM7` `OAS1` `OAS2` `OPS3` `OAMN` `OAMK` (LFO), `G<drum>1-3` (each drum, its writes 20 and 60 ms apart), `H<drum>` (back to back), `LBD17` `LBD0F` `LBDT37` (the level steps), `CBD` (the G bass drum closed) and `ODENSE` (`sec_audk.inc`'s header has the scripts) |
| `XE10Q.COM` (`LGQ`, the -86 board's interrupt line) | `/OPNIRQ`: what holds or gates IRQ12 (0x29 by bit and by the extension's state, 0x110, the 0x27 enable bit, an idle ADPCM-B's BRDY across the extension's close, OPNAX /G's ending followed by XE10M /IRQS `LAT_IRQ12`); silent, about 3 s; see below |
| `XE10B.COM` (`LGB`, the line-out session) | XE10A's sections (unchanged; XE10A.COM is built without `sec_audl.inc` and stays the binary of the XAUTO audio captures) plus `/FRESH`, `/LEAVE`, `/SSGLAW`, `/A460`, `/HF`, `/HEADRM` and `/PRESC` (`sec_audl.inc`); the run sheet is below |
| `XE10P.COM` (`LGP`, port families the core does not decode) | `/XP45F`, `/XP63E`, `/XPIDE`, `/XPMB`, `/XPCB` (in `/ALL`), `/XPMBS`, `/XPCBS` (the index sweeps, not in `/ALL`): read as found, no data register written (`sec_xport.inc`); the run sheet is below |
| `XE10E.COM` (`LGE`, the second line-out session) | XE10B's sections (XE10B.COM builds byte for byte as before) plus `/ONSET`, `/PSTOP`, `/VSTEP`, `/HF1`, `/LF` (`sec_aude.inc`); the run sheet is "The unified session (XUNI)" below |
| `XE10F.COM` (`LGF`, the unified session's silent and attended rows) | `/XPBANK` (0x0430/0x0435 against the IDE bank select 0x0432, written 00 01 00 01 and put back), `/BOOTRD` (the boot-sector probe's stash, `tools/hwprobe/bootprb/`), `/IDEKI` (XE10N's rows plus `DG`, EXECUTE DEVICE DIAGNOSTIC on device 0, and a geometry guard), `/KBDR` (0x9C typematic parameters with a person holding a key; not in `/ALL`), `/XPMBPH` (0x0413's index-00 sequence across 0x0411 writes; not in `/ALL`) (`sec_xuni.inc`, `sec_kbdr.inc`, `sec_mbph.inc`) |
| `XE10G.COM` (`LGF` and `LGG`, the XUNI follow-up) | XE10F's sections (XE10F.COM builds byte for byte as before) with `/KBDR` paced: every 0x41 read waits 16 ARTIC ticks (52 us) after RxRDY (the keyboard's 37 us minimum from RxRDY to the read) and a 0x9C or parameter answered FC or not at all is sent again, 3 sends at most (`try=` on the row); plus `/M640` (`sec_m640.inc`, not in `/ALL`): in SETUP's 640K floppy mode, the reset through 0xCC (98, 18) and SPECIFY, then for 0xCC <- 18, 10, 08, 00 and units 0 and 1, SENSE INTERRUPT STATUS drained and SENSE DRIVE STATUS through 0xC8/0xCA with 0xCC read straight after and over 20 ms, IR10 and IR11 masked throughout; a failed command names the byte it stopped at (`stage=`) and the MSR there. The run sheet is "XUNI2" below |
| `XE10R.COM` (`LGR`, the interrupt race) | `/IRACE`: a request withdrawn by a poll, or masked, as the CPU takes it, with IF = 1 (`sec_irace.inc`); no keys, about 1 minute; the run sheet is "IRACE" below |
| `XE10S.COM` (`LGS`, kit 13's new rows) | `sec_k13.inc`, one section per boot in kit 13: `/EGCF` (the even EGC file read cost in seven 0x6A/0x7C/0xA6 states, the IOOB_3 and CGSEL byte-write pairs, two dword writes), `/P43B` (0x043B read 65536 times, then by VSYNC and PIT phase; read-only), `/PITX` (PIT channel 0 at count 1 and 2, BCD, a count rewritten while running, two latches, a control word with IRQ0 pending), `/PECHO` (0x0149, 0x0436, 0xA4/0xA6, 0x70-0x7A read back after writes; the 8255 mode word), `/KLAMP` (the 0x9D 60 answer after each lamp setting); every write put back with RESTORE lines; the run sheet is `tools/hwprobe/xe10kit13/README.md` |
| `XE10J.COM` (`LGJ`, code run from the graphics windows) | `sec_vcode.inc`: `/VCODE`, a routine in A800, B000, E000 or a PEGC bank called again after an access-page write, a GDC draw, a GRCG fan-out store or a bank change (`a=`, `b=`); a GRCG compare read-compare-write loop's results; K7 and loops of 4, 20 and 52 bytes timed in RAM, A800, B000, B800, E000 and a PEGC bank; REP MOVSW and REPE CMPSW on plane B; every byte and register put back with RESTORE lines; the closed item `vram-code` |
| `XE10H.COM` (`LGV` and `LGH`) | XE10L's sections (XE10L.COM builds byte for byte as before) with `/GVST` adding the PPRS split rows (`PPRS_FB`, `PPRS_OPE`, `PPRS_FG0`, `PPRS_BG0`, `PPRS_OFG0`, `PPRS_OBG0`, `PPRS_SFT`) and `G11B` (BG written under fgbg 14:13 = 11), and `/GDCM` the TCR modes C0 C1 CE D0 E0 40 8D 8B 87 |
| `XE10C.COM` (`LGC`, kit 14's interrupt and timer rows) | `sec_k14c.inc`: `/IRACE5` (`/IRACE`'s MKS, WDM, CTM, MKM and NIL families, the watchdog restarted per variant), `/PITY` (PIT count 1 on channels 0 and 2 with read-back status, PM2C1 by read-back C2), `/CALC` (IRQ15 with 0x128 bit 7 clear), `/VSYNC3` (IR2 masked: phases VE, VG and the arm time), `/MPU3` (the MPU's start delay and idle sweep); the run sheet is `tools/hwprobe/xe10kit14/README.md` |
| `XE10I.COM` (`LGI`, kit 14's I/O, storage, calendar and CPU rows) | `sec_k14i.inc`: `/CALS2` (TIME SET folds from a fixed valid time), `/WIO` (word I/O at byte ports), `/DMABK` (the DMA bank read-back), `/PEGCB` (PEGC bank bits), `/IDEDG` (EXECUTE DEVICE DIAGNOSTIC on device 1 and the ATAPI bank), `/TFREP` (TF across REP), `/DMAMS` (0xF4 and 0x7FDB, read-only) |
| `XE10D.COM` (`LGD`, kit 14's EGC rows) | `sec_k14d.inc`: `/PCLR`, `/PPRSB`, `/SHRA`, `/EROUT`, `/PWD`, `/ESHFT` (each read back through VRAM with the EGC off; no EGC-file read), `/PLNORD` (`/W1ONLY`, `/D0ONLY`), `/W2M` (a two-minute wait); `sec_egch.inc`: `/EGCH`, the 0x04A2 hang isolate (64 committed chunks per row, a text-VRAM counter, an NMI count, bounded ARTIC reads) |
| `XE10O.COM` (`LGO`, kit 14's GDC, GRCG and text rows) | `sec_k14g.inc`: `/GGRCG`, `/CSRWG`, `/FIGST`, `/RDAT`, `/GRST`, `/VECTE`; `sec_k14r.inc`: `/PLNE`, `/TILES`, `/RMWT`, `/TCRC0`, `/Q9A0`, `/FF1C` (CRC-32s of the CG reads, no glyph bytes) |
| `XE15C.COM`, `XE15D.COM`, `XE15I.COM`, `XE15O.COM` (`LGC`, `LGD`, `LGI`, `LGO` with `K15`, kit 15) | XE10C/D/I/O's sections (those binaries build byte for byte as before) plus kit 15's, none in `/ALL`: `sec_k15c.inc` `/VSYNC4` `/IRACE6` `/LATEW` `/CALC2` `/MPU4`; `sec_k15i.inc` `/CALS3` `/IDEDG2` `/IOPRB2` `/DMAMS2`; `sec_k15d.inc` `/PPRS3` `/PPRSF` `/SHRA2` `/EBYTE` `/BS11` `/PLNTOG`; `sec_k15v.inc` `/VECTI`, `sec_k15o.inc` `/GGRCG2` `/CSRWG2`, and the attended `sec_k15t.inc` `/KAC` `/GSCR` `/GBLANK` `/MOUSEK` (each state held until a key and logged). Under `K15` every INT 18h waits for the graphics GDC to be idle, resetting it once, and is skipped when it stays busy (`sec_k15g.inc`); every EGC row commits its tag before it runs; every flush also commits the directory (INT 21h AH=0Dh). The run sheet is `tools/hwprobe/xe10kit15/README.md` |
| `XE10FD.COM` (`LGZ`, the floppy controller's rows) | `/FDC2`, `/FDW`, `/FDC`, `/FDPORT` (none in `/ALL`); `/FDC2` and `/FDW` add the rows under `.ifdef LGZ` in `sec_fdc2.inc` and `sec_fdw.inc` (each file's LGZ header lists them; XE10T.COM and XE10N.COM build byte for byte as before), the SCAN rows' STP and the FM rows' DTL come from `nx_dtl` (`sec_ncom.inc`). `/FDW`'s writes go to cylinders 72, 74 and 76 of the `mkscratch.py` disk; the run sheet is the dosrun batch `RUNTEST.BAT` (scratch disk in drive 1, drive 2 empty, then a 26 x 256 disk in drive 2 for `/FDC2 DA91` and `/FDC DA91`) |
| `XE16P.COM` (`LGK` with `K15` and `K16`, batch D3) | `sec_k16p.inc`, none in `/ALL`: `/MOUSEI` (IRQ13: the slave IRR per 0xBFDB rate, and a 0x7FD9 read with a request pending), `/KBDI` (eight unread 0x9F answers and the 8251's OE; an unread byte with IR1 opened and the interrupts counted), `/CALH` (port 0x33 bit 0 in REGISTER HOLD after a TIME SET, in `/CALS2`'s frame), `/LATEK` `/LATEI` `/LATEA` `/LATEO` (`/IRACE`'s engine: `/LATEW` at large K, the IRR after the withdraw with no INTA, the ATAPI drive with a command probe that picks a fast command, OPNA timer A on IRQ12). Batch D3 ran md5 b7ad124f; the LATEA rework (batch D3c) is md5 f3cee862. `K16` adds the 0x188 own test and the `hi=` counter to `sec_irace.inc` and the CALH branch to `sec_k14i.inc`; every other binary builds byte for byte as before. Each section's header in `sec_k16p.inc` names its rows |
| `XE17S.COM` (`LGK` with `K15`, `K16` and `K17`, batch D4) | XE16P's sections plus `sec_k17s.inc`'s, none in `/ALL`: `/LATEX` (`/LATEO` at K up to 2048 nops, one straight nop chain entered at its K), `/LATEY` (the same withdraw with no INTA: the slave IRR bit 4, the master IRR bit 7 and 0x188 bit 0 after K nops), `/LATEP` (the 86-PCM FIFO interrupt on IR4, withdrawn by the 0xA468 acknowledge: `/LATEX`'s and `/LATEY`'s rows); each section starts with a `cal` line timing the chain. `K17` adds the 0xA468 own test, the word K table and its row label to `sec_irace.inc`; every other binary builds byte for byte as before. The section header in `sec_k17s.inc` names its rows |
| `XE15Y.COM` (XE10Y with `APERC`) | `/CELLS` with the rows `PARS` and `PKRS` in its 0xF00000 aperture phase |

### XE10B.COM: the line-out session (run sheet)

One recording of the -86 board's LINE OUT, made by the unattended kit XAUD
(`tools/hwprobe/xe10auto/mkauto.py --audio`), answers the audio rows of `todo/audio/pcm86-reset-values.md`, retired item 347,
`todo/audio/pcm86-headroom.md`, the SSG register-7 power-up seed, the YM2608 prescaler (`docs/dev/opna-vendoring.md`), the 0xA460 latch (`docs/probes/XAUD-XE10-A460.TXT`) and `docs/dev/pc9821-port-status.md` "The -86's output". Each recorded step is bracketed by the XAUTO step markers (ids 30-36) and
every recorded section plays the FM reference (`REF`: channel 1, ALG 7, slot 1 at TL 0, 440.1 Hz,
1.0 s) between its rows, so every level is read against FM in the same take. `sec_audl.inc`'s
header has every script. What AUDENV, AUDFMT and AUDBEEP settled is not measured again: the
-86 formats (AUDFMT matched NP2kai with 0xA46A bit 0 clear), the beeper (AUDBEEP heard nothing on the -86 LINE OUT; whether the BIOS call sounded it was not checked)
and the 32 SSG envelope steps (AUDENV), which SSGLAW reads its fixed volumes against.

| Step (marker) | Section | Rows | Settles |
|---|---|---|---|
| 1 FRESH1 (30) | `/FRESH /LEAVE` | the as-found reads; `R7` (SSG A, registers 0, 1, 8 <- 0F only), `PAF` (the PCM with no 0xA466 write), both before the begin marker and before any other write; then `PA0` `PA8` `REF` `S7T` `S7N` `PA0` `REF`; `/LEAVE` leaves 0xA466 at A8 and register 7 at 38 | the SSG register-7 power-up seed (does the chip's register 7 start at 00: tone and noise on; it does, `tb_pc9821_opna_ssg_powon`), `todo/audio/pcm86-reset-values.md` (the select-101 attenuation after a power-on) |
| 2 FRESH2 (31) | `/FRESH` | the same after the kit's software reboot (`RBOOT /Y`, the 0xF0 reset) | `todo/audio/pcm86-reset-values.md` after a reboot: `PAF` at A8 means the attenuation survives, at A0 that it is reset (or the BIOS writes it), at the floor that it resets to F; register 7 read 38 or 00 the same for the SSG |
| 3 SSGLAW (32) | `/SSGLAW` | channel A at volumes 15..0, 0..15, then 08 02 12 01 04 (n = 3 for 12, 8, 4, 2, 1), `A15 B15 C15` three times | a confirmation of the fixed-volume law the core uses (`tb_pc9821_opna_ssg_law`), against AUDENV's envelope level 2v+1 (`--env`), and the channel balance |
| 4 A460 (33) | `/A460` | FM + SSG + PCM for 4 s; `A460W`: 0xA460 <- 02 at 1 s, 03 at 2 s, as found at 3 s, read back; `A460C` the same without the writes; three each | the 0xA460 latch's bits 1:0 and MAME's bit 1 cutting the OPNA (`docs/probes/XAUD-XE10-A460.TXT`) |
| 5 HF (34) | `/HF` | FM 1-20 kHz, SSG TP 284..6 (0.44-20.8 kHz), the PCM at 0.69-19.3 kHz, the PCM at rate indexes 4-7 at fs/16 with its images; up, then down | `docs/dev/pc9821-port-status.md` "The -86's output" |
| 6 PRESC | `/PRESC` | silent: Timer A at 256 counts as found and after 0x2D; 2D 2E; 2D 2F; 2D 2E 2F; 2D 2F 2E; then 0x2D | `docs/dev/opna-vendoring.md` (ratio 1, 1/2, 1/3: the divider follows the writes; `tb_pc9821_opna_presc`) |
| 7 HEADRM1 (35) | `/HEADRM` | the extension open, 0x29 <- 80: `REF`(=F1) `F2` `F4` `F6` (FM channels keyed in phase), `P` (PCM full scale), `S` (SSG 15), `PF1` `PF2` `PF4` `PF6` `PF6S`; up, down, up | `todo/audio/pcm86-headroom.md` at the session's gain (the loudest rows may clip the recorder; the decoder marks them `RECCLIP`) |
| 8 HEADRM2 (36) | `/HEADRM` | the same after the one prompt (the recorder's gain lowered by about 12 dB) | `todo/audio/pcm86-headroom.md`: the board's ceiling, or its absence up to PCM + 6 FM + SSG (about 6.4 dB over the PCM alone) |

Not in the session: 8-bit and mono PCM (AUDFMT left no gap), the beeper (AUDBEEP heard nothing on this output),
CD-DA (below).

**Build.** `make -C tools/hwprobe xe10t/xe10b.com` (the build stamps it: `sha=ad69ebe3fe148250
crc=F6BA8B25 size=29516` for the tree it was written in; XE10A stays `sha=48b0c19d38287e45`).
The CF image: `python3 tools/hwprobe/xe10auto/mkauto.py --audio --base <an earlier kit image>
--out <xaud.img>` (the image holds NEC's DOS, never committed; it boots straight into
`A:\XAUD`'s state machine). `--folder DIR` writes only the `XAUD` folder.

**The core first (the same binary).** Build the same image (`--audio --base <the core's copy of
the kit image> --out .build/xaud/xaud-core.img`), load the core cold with it
(`MISTER_IMG=.build/xaud/xaud-core.img tools/mister/mister_load.sh`; a fresh core load is the power-on
the FRESH1 step needs), record the core's analog or HDMI audio from before the load to the end,
answer the HEADRM2 prompt with a key (`tools/mister/ztype.py '\n'` on the card, or the keyboard)
without changing the capture gain, and bring back the `XAUD` folder and the recording. The core's
captures go to `docs/probes/core/XAUD-CORE-<build>-*.TXT`.

**The Xe10.** By hand:

1. Install the -86 board to be measured (note which: B1 or B2; the board spread is about 0.25 dB,
   `docs/probes/PCMVOL2-steps-XE10-B2.txt` against `-B1.txt`). The CF card with `xaud.img` as the
   boot drive; no other change.
2. The recorder on that board's LINE OUT (not headphones): stereo WAV, 48 kHz (96 kHz if
   offered; at 44.1 kHz the top HF rows fall into the recorder's own filter), 24-bit (16-bit
   is fine), no AGC, limiter, noise reduction or normalisation, the PCMVOL input gain (a
   full-scale PCM tone peaks between -6 and -2 dBFS).
3. Start the recorder, THEN switch the machine on (step 1 must be the first thing after a
   power-on). The kit runs by itself; every step reboots the machine.
4. About 7 minutes in, the screen asks to turn the input gain DOWN by about 12 dB (keep
   recording; the PCM-alone tone of the next step then peaks near -16 dBFS) and press a key.
5. About 1 minute later the screen says `XAUD FINISHED`: stop the recorder, power off, bring back
   the whole `A:\XAUD` folder and the WAV (named with the board, never committed; record its
   sha256 and length). A step that froze the machine: power-cycle it; the kit skips that step
   (`RUNLOG.TXT`).

The session takes about 8-9 minutes: about 5.5 minutes of sound (FRESH 2 x 20 s, SSGLAW 75 s,
A460 35 s, HF 90 s, HEADRM 2 x 50 s) and nine boots.

**Decode.**

```
python3 tools/hwprobe/xe10t/xauto_audio.py --scan XAUD.wav          # the markers 30-36, in order
python3 tools/hwprobe/xe10t/xauto_audio.py --env docs/probes/XAUTO2-XE10-AUDENV-ssgsteps.txt \
    XAUD.wav FRESH1.TXT FRESH2.TXT SSGLAW.TXT A460.TXT HF.TXT HEADRM1.TXT HEADRM2.TXT
python3 tools/hwprobe/xe10t/xauto_audio.py --text PRESC.TXT FRESH1.TXT
python3 tools/hwprobe/xe10t/xe10t_decode.py <each .TXT>             # integrity, RESTORE, TIMEOUT
python3 tools/hwprobe/xe10t/xauto_audio.py --compare <core report> <Xe10 report>
```

What each prints: `FRESH STATE` (the reads before any write), `FRESH R7 ... class=tone|tone+noise|silent`
(against `S7T` and `S7N` of the same boot), `FRESH PAF db= class=A0|A8|mute` (against `PA0`
and `PA8`), `LEAVE`; `SSGLAW LAWvv n= db= sd= margin= env= dev=` (dB re A15; `env`: AUDENV's
level 2v+1) and `SSGLAW ENVLAW verdict=match|DIFF` (0.3 dB), `SSGLAW BALB/BALC`; `A460 FM|SSG|PCM
verdict=02:..,03:..,AF:..` (cut, kept or the change, each write against the `A460C` rows);
`HF <tag> f= db= sd=` (re FM01K, ST125, P0S04; the low-rate rows add `fs=` and each image
`imgk-|+=dB@Hz` re their fundamental); `HEADRM <row> peak_dbfs= pred_re_p= pcm= fm= ssg= imd3=
verdict=linear|COMPRESSED|RECCLIP` and `HEADRM CEILING last_linear= first_compressed=
ceiling_re_p=`; `PRESC <row> period= ratio= div=`. Commit the transcripts unmodified as
`docs/probes/XAUD-XE10-<STEP>.TXT` and each decode beside them.

**The CD-DA session (not in XAUD).** It needs a known-good ATAPI drive on bank 1 master with an
audio (or mixed) CD of a known track, the machine just powered up; the same disc as an image for
the core. Rows: `XE10T /CD` (TUR x4, READ10 cold/warm, READTOC, PLAYMSF, STOP), then a new
recorded section that plays a track by PLAY AUDIO MSF with `REF` rows between and writes 0xA466
selects 001-111 at attenuations 0, 8 and F while it plays, then READSWAP, READ CAPACITY, MODE
SELECT data-out, MCN/ISRC and READ(10) under byte-count limits; it serves `todo/storage/cdrom-unverified.md` (a), (b),
READSWAP and readcap, `todo/storage/atapi-mode-select.md` and `todo/storage/atapi-subchannel.md`, and the review's A13 and S11.

### XE10P.COM: the undecoded-port session (run sheet)

XPORT (`tools/hwprobe/xe10auto/mkauto.py --xport`) reads the port families undoc98 lists for the
Xe10 and the core does not decode, one family per boot, so a family that hangs the machine is the
one its step names (the captures are `docs/probes/XPORT-XE10-*.TXT` and
`docs/probes/core/XPORT-CORE-batch2-*.TXT`; `docs/dev/pc9821-port-status.md` says what the core answers). `sec_xport.inc`'s header has every row. Nothing writes a data register: the only
writes are the index selects of 0x0411 and 0x0B00 (each put back as found, with a readback
`RESTORE` line) and the documented 0x00F1 flip-flop reset. 0x00F0 is never written (a write is the
CPU shutdown, undoc98 `io_cpu.txt`), and 0x045F only read (`io_tstmp.txt`: a bad value can make
the machine unstable).

| Step | Section | Rows | Settles |
|---|---|---|---|
| 1 XP45F | `/XP45F` | `RD`: 0x045F four times | the OUT 5Fh wait setting (bits 7-1 the clocks, bit 0 on) |
| 2 XP63E | `/XP63E` | `RD`: 0x063E four times | 0x063E, the one 0x063C-0x063F port with no Xe10 read |
| 3 XPIDE | `/XPIDE` | `AUX` 0x0430/0x0435 twice; `COLD` 0x00F0 twice; `FF` t=1,2 (0x00F1 <- 00, 0x00F0 twice); `FF4` (four reads); `FFEND` (the pair again); `AUX2` | the IDE port flip-flop: primary then secondary presence in bit 5; 0x0435 bit 1 |
| 4 XPMB | `/XPMB` | `AF` 0x0411 twice; `I00` eight reads (two whole sequences of register 00h); `I<xx>` for 01 03-07 21 31 32 61 63 71 81-83 91-93 A1 A2 B1 B2: two reads and the index read back | the motherboard configurator: FDD and IDE enables, serial/parallel/timer addresses |
| 5 XPCB | `/XPCB` | `AF` 0x0B00 word twice; `I<xxxx>` for 0000 0050 0055 0059 005C 0068 0069 00A0 00F0: 0x0B02 twice and the index word read back | 69h: the sound interrupt and the XE-E02 bit |
| 6 XPMBS | `/XPMBS` | `S01` (01-0F), `S10`..`SF0`: one read per index; `POST` the XPMB list again | every configurator index (00h is XPMB's: its reads step a sequence) |
| 7 XPCBS | `/XPCBS` | `S00`..`SF0`: one 0x0B02 read per index 0000-00FF; `POST` the XPCB list again | every C-bus control index |

The sweeps come last: the documented indexes are captured before an unknown index is read, and
`POST` shows whether the sweep changed any of them. `xe10t_decode.py` decodes each section
(the flip-flop verdict `FLIPFLOP`/`SAME`/`UNSTABLE`, register 00h's phase in the documented
sequence, the index read-back, 69h's fields, the sweep's non-FF indexes).

The run, for the owner: write the image to a CF card, put it in the Xe10 with drive 1 empty, and
switch the machine on from cold. Touch nothing: each step boots, runs and reboots by itself; the
whole run takes about five minutes. When the screen says `XPORT FINISHED`, switch off and bring
back the whole `A:\XPORT` folder. If the machine freezes, switch it off, wait five seconds and
switch it on: the kit skips the step that froze (`RUNLOG.TXT` records it).

### The unified session (XUNI): run sheet

XUNI (`tools/hwprobe/xe10auto/mkauto.py --unified`) gathers into one boot-per-step session the
captures still owed by `todo/capture-pending/`, `todo/audio/pcm86-reset-values.md` and the rows where a
source disagrees with an earlier capture (re-measured several times so a single bad read cannot
decide it). It reuses XE10P, XE10L, PROBE2, RISKY and PCMOVF unchanged except PROBE2's `/MEMRW`
read list (23 indexes: 0x79, 0xF9, 0x00-0x09, 0x80-0x89, 0xFF) and PCMOVF's `/S` mode (LATG and
B5; stage 1 and stage 2 run as before); the new rows are in XE10E, XE10F, PCMOVF `/S` and the
boot-sector probe.

| Step | Program | Rows | Settles |
|---|---|---|---|
| 1 BPPREP | `FDWRITE BOOTPRB.FDW 1 /Y` | writes the boot-sector probe (`bootprb/mkbootprb.py`) to a 2HD floppy, then asks for a power cycle with it in | - |
| (boot) | `bootprb.bin` | before DOS and before any BIOS sound call: 0xA460, 0xA466 x2, 0xA468 x2, 0xA46A x2, 0x0430 x2, 0x0435, 0x0432, 0x00F0; then 0xA468 <- 00, 0xA46A read, 0xA46A <- 32 and read back, 0xA468 read; shown on text row 0 (`XBP nn:`) for about 3 s on the first pass and stashed in GVRAM plane B; the BIOS runs it eight times (nn counts up, each later pass 0.3 s) before it boots the CF | `todo/audio/pcm86-reset-values.md` (the FIFO control and DAC registers as reset, not as the BIOS leaves them) |
| 2 BPCOLD | `XE10F /BOOTRD` | the stash after the power-on: `X BOOTRD R1` | as above, cold |
| 3 BPWARM | `XE10F /BOOTRD` | the stash after `RBOOT /Y` (the probe runs again); then the floppy comes out | as above, after a software reset |
| 4 KBDR | `XE10F /KBDR` | P = none, 00 20 40 60 70 21 3F 7F: keyboard reset, 9C, P, then the A key held 3 s; every byte with its ARTIC time | `todo/capture-pending/keyboard-typematic.md` (0x70: inhibit or 1000 ms delay; the delay and interval codes) |
| 5 ONSET (40) | `XE10E /ONSET` | FM key-on and PCM start in the same script at 44.1 and 4.13 kHz, three each | the PCM onset against an FM note |
| 6 PSTOP (41) | `XE10E /PSTOP` | a 0x4000 DC PCM stream; at 3 s: 0xA468 <- 00 (bit 7 off), 0xA46A <- 31 (mute), or the feed stopped (under-run); three each | hold or zero, step or decay, for stop, mute and under-run |
| 7 VSTEP (42) | `XE10E /VSTEP` | PCM, then FM, under 0xA466 select 101 and 000 stepped A4/A8/A0 (04/08/00) at 1 s intervals | step or ramp at each attenuation change |
| 8 HF1 (43) | `XE10E /HF1` | the PCM at rate index 1 (33.075 kHz), 1-14 kHz; FM, SSG and PCM at 2-8 kHz | the 33 kHz images; the 2nd harmonic of each source |
| 9 LF (44) | `XE10E /LF` | FM at about 2, 5, 10, 20, 50 and 100 Hz; SSG and PCM DC steps (volume 15 for 3 s, DC 0x4000 for 4 s) | the low-frequency corner (the coupling capacitors) for each source, below 100 Hz |
| 10 XPIDE | `XE10P /XPIDE` | XPORT's step 3 again | 0x00F1 two-read flip-flop, 0x0435 bit 1 (`docs/probes/XUNI-XE10-decode.txt`) |
| 11 XPBANK | `XE10F /XPBANK` | 0x0432 <- 00 01 00 01 (cli), 0x0430 and 0x0435 read twice after each; put back | 0x0430 bit 0 against the bank select |
| 12 XPMBPH | `XE10F /XPMBPH` | 0x0413 under index 00 read 1-3 times, 0x0411 <- 63 then 00 (or 00 twice, the control), 0x0413 four times; three trials each | `docs/probes/XUNI-XE10-decode.txt` (any 0x0411 write restarts the 13,53,93,D3 sequence) |
| 13 IDEKI | `XE10F /IDEKI` | XE10N's rows plus `DG`: EXECUTE DEVICE DIAGNOSTIC on device 0, INTRQ, status and error; `GEO`: IDENTIFY words 54-56 before and after (INITIALIZE DEVICE PARAMETERS sent back only if they moved) | `todo/capture-pending/ata-execute-diagnostic.md` (INTRQ after EXECUTE DEVICE DIAGNOSTIC: the ATA text against the earlier capture) |
| 14 MEMRW | `PROBE2 /MEMRW` | 0x0531 at the 23 indexes, read-only, 0x0530 put back | `todo/capture-pending/memsw-0x79-ram-size.md` (the per-socket base/limit table); 0x0530 bits 6-4 read-back |
| 15 R461 | `RISKY /461` | the 0x0461 window write and read-back | `todo/capture-pending/port-0461-window.md` (reads value or 1 against value and FE) |
| 16 GDCM | `XE10L /GDCM` | GRCG TCR plane subsets, LPEN, 0xA8 read-back, command timing | the GRCG read-modify-write compare (F0; C0-CE in `docs/probes/KIT13-XE10-GDCMH.TXT`) |
| 17-18 PCMOVF1/2 | `PCMOVF` | the FIFO past full; IRQX, the IRQ re-edge without ack and the first tick after a FIFO reset; twice | more empty-start trials |
| 19 PCMST | `PCMOVF /S` | `LATG`: the n-th byte (n = 1, 32767, 32768, 32769 in E0; 32768 in B0 and at rate index 6), then a delay g = 0-4.0 us in 0.2 us steps (a loop calibrated against ARTIC) and ONE 0xA466 read, 8 trials each, with the settled read 1 ms later; `B5`: 32770 bytes, then one of NONE, STOP, START, FLAGCLR, FMT, FMTB0, VOL, A460 and 0xA466 at 1 and 100 ms; a 34000-byte drain with every change of bits 7:5 timed | `todo/audio/pcm86-status.md` (a), the status read lag's length (the core's 1.2 us `STAT_LAG` is chosen), and (d), what clears bit 5 |
| 20-21 OPT640, FDC2M | `XE10T /FDC2 /M640` | optional: port 0xCC bit 4 with the motor on and off in SETUP's 640K floppy mode | `todo/capture-pending/port-0cc-rdy.md` |

Not in XUNI: GDC SCROLL with an all-zero length (`closed item gdc-scroll-partitions`:
the GDC reads back no partition and no line count, so only the screen shows the result and it
needs a photographed program), and `todo/audio/pcm86-status.md`'s `FILLF`, `ODD` and `ES`. A second
`/MEMRW` run at another RAM size is the owner's choice (it needs a SIMM changed).

**Build.** `make -C tools/hwprobe xe10t/xe10e.com xe10t/xe10f.com bootprb/bootprb.bin`; the
image: `python3 tools/hwprobe/xe10auto/mkauto.py --unified --base <an earlier kit image> --out
<xuni.img>` (NEC's DOS: never committed). `--core` changes only step 1 to `FDWRITE ... /NF`, for
the core, whose FDD1 holds `BOOTPRB.D88` (`bootprb/mkbootprb.py OUT.FDW --d88 BOOTPRB.D88`); a
core reload stands for the power cycle and `ztype.py --hold 3000 a` for the held key.

**The Xe10.** Write the image to a CF card; drive 1 empty; switch on. Steps 1-9 need a person
(about 10 minutes, including the floppy, one power cycle, nine held keys and the recorder); steps
10-19 run by themselves (about 9 minutes); 20-21 are optional (power off to skip them). The
recorder: the -86 board's LINE OUT, stereo WAV, 48 kHz (96 kHz if offered), 24-bit (16-bit is
fine), no AGC, limiter, noise reduction or normalisation, XAUD's input gain; started at step 5's
prompt and stopped at step 9's. Bring back the whole `A:\XUNI` folder, the WAV (sha256 and
length recorded, never committed) and, if taken, a photo of the `XBP` line.

**Decode.** `xe10t_decode.py` on each XE10E/XE10F/XE10P/XE10L transcript; `pcm86ovf_decode.py` on
PCMOVF1/2 and PCMST;
`xauto_audio.py --scan` finds the markers 40-44 in the WAV and `--split` cuts the rows; the
re-measured rows are compared against the earlier captures they repeat. Commit the transcripts
unmodified as `docs/probes/XUNI-XE10-<STEP>.TXT` and the core's as
`docs/probes/core/XUNI-CORE-<build>-<STEP>.TXT`.

### IRACE: a request that goes away as the CPU takes it (run sheet)

Every earlier row on this question ran with IF = 0 (`XE10T-XE10-AUDIT.TXT` CASC, CASC_DEV;
`IRQWD.TXT`). `XE10R /IRACE` (`sec_irace.inc`, whose header gives every loop's layout) runs, per
family and K = 0 1 2 4 8 16 32 64 nops in the loop, device events against a poll loop with
interrupts on and every vector 0x08-0x17 on a counting handler:

| Family | Event | Loop | Settles |
|---|---|---|---|
| `WDS` | IDENTIFY DEVICE's INTRQ (slave IRQ9), 512 trials | `in al,dx` at 0x064E until BSY clears | a slave request withdrawn by the poll |
| `WDM` | keyboard answers to 0x9F and 0x96 (master IR1), 240 bytes | `in al,dx` at 0x41 until the byte changes | a master request withdrawn by the poll |
| `MKS`, `MKM` | the same events | `out 0Ah,FD / out 0Ah,FF` and `out 02h,FD / out 02h,FF` | a request rising as its line is masked |
| `CTS`, `CTM` | the same events | 0x074C, and 0x43 until RxRDY: nothing withdrawn | control: every event at its own vector |
| `NIL_*` | none, 100 ms | the WDS, MKS, WDM and MKM loops | control: no entry |

Row: `X IRACE <F>_K<k> n= ev= own= late= s0f= s17= f0f= f17= oth= multi= to= left= pre= bad= early= storm=
tp= ti= nt= ovec= kdead= fl= fs= ipo= ipl= ips=`. `own`: the line's own vector with the request
still there; `late`: the own vector after the poll took it (double handling); `s0f`/`s17`: 0x0F
with master ISR7 clear, 0x17 with slave ISR7 clear (the 8259A's spurious IR7); `ipo`/`ipl`/`ips`:
where in the loop each was taken (`off:count`, 127 outside the loop). The poll alone ended
`ev - own - late - s0f - s17` events. `tp`/`ti`: PIT counts over loop iterations. The decoder
prints the race window, race events / events x the loop period, and per line:

| `IRACE.verdict.<F>` | Meaning for `pc9821_pic` (`todo/interrupts/intr-fall-delay.md`) |
|---|---|
| `OWN-VECTOR` | the 8259A answers the withdrawn line: `late_oh` stays |
| `SPURIOUS` | 0x0F / 0x17 with no ISR bit: `late_oh` goes, the INTA answers level 7 |
| `NO-RACE` | INTR falls before the boundary: neither answer is seen, INTR must fall with the request |
| `MIXED` | both seen: the window per answer decides |
| `CONTROL-FAILED` | a CT or NIL row is not clean: the harness, not the 8259A, is in question |

`IRACE.control.CTS`, `.CTM`, `.NIL` must read `OK`; `kdead=1` or `bad=` on WDM means the keyboard did
not answer as in `docs/probes/XAUTO2-XE10-KBDK.TXT`.

**Build.** `make -C tools/hwprobe xe10t/xe10r.com`; the image: `python3 tools/hwprobe/xe10auto/mkauto.py
--irace --base <an earlier kit image> --out <irace.img>` (NEC's DOS: never committed). Boot it from
power-off, press no key; two steps, one boot each, about three minutes; results in `A:\IRACE\IRACE1.TXT`
and `IRACE2.TXT`. On the core: `--folder <dir>` puts the same `IRACE` folder beside a DOS, or the image
itself is loaded as the core's IDE disk. **Decode.** `xe10t_decode.py` on each file; commit them as
`docs/probes/IRACE-XE10-RUN<n>.TXT` and the core's as `docs/probes/core/IRACE-CORE-<build>-RUN<n>.TXT`.

### XUNI2: the XUNI follow-up (run sheet)

XUNI left two rows inconclusive (`docs/probes/XUNI-XE10-decode.txt`): `/KBDR` (the Xe10 answered
0x9C and its parameter FA, FC and FF erratically and repeated a held key once, as the probe read
each byte as soon as RxRDY rose) and `/FDC2 /M640` (SENSE DRIVE STATUS never completed through
0xC8/0xCA, `st3=FF` on every row, while the same run's reset through 0xCC did get SENSE INTERRUPT
STATUS answers). XUNI2 (`tools/hwprobe/xe10auto/mkauto.py --xuni2`) re-runs both with XE10G:

| Step | Program | Rows | Settles |
|---|---|---|---|
| 1 KBDR | `XE10G /KBDR` | as XUNI's step 4, the reads paced and the commands resent | `todo/capture-pending/keyboard-typematic.md` |
| 2 OPT640 | - | optional: SETUP's floppy mode to 640K, a floppy in drive 1 | - |
| 3 M640 | `XE10G /M640` | 0xCC reset, SPECIFY, then SENSE DRIVE STATUS of units 0 and 1 at 0xCC = 18, 10, 08, 00 with 0xCC over 20 ms | `todo/capture-pending/port-0cc-rdy.md` |

**Build.** `make -C tools/hwprobe xe10t/xe10g.com`; the image: `python3
tools/hwprobe/xe10auto/mkauto.py --xuni2 --base <an earlier kit image> --out <xuni2.img>` (NEC's
DOS: never committed). On the core: `--only KBDR,M640`, the core's Floppy mode at 640K and a D88
in FDD1, `ztype.py --hold 3000 a` for the held key. **Decode.** `xe10t_decode.py` on `KBDR.TXT`
(the answers, `try=`, the repeat delay and interval) and `M640.TXT` (ST3 with RDY, T0 and TS, the
stage a failed command stopped at, 0xCC's samples); commit them as `docs/probes/XUNI2-XE10-<STEP>.TXT`
and the core's as `docs/probes/core/XUNI2-CORE-<build>-<STEP>.TXT`.

### XE10K.COM: the K1 CPU timing sections

```
make -C tools/hwprobe xe10t/xe10k.com
```

`XE10K.COM` is XE10Y with `XE10K` defined as well (`sec_k1.inc`), so `xe10y.com` builds byte for byte
as the binary of the kit-3 captures. The header reads `build=gas-xe10k`, default output `XE10K.TXT`.
Every row touches only the program's own memory and the RAM buffer; no port is written.

XE10K (header `v2`) and XE10M (`v2`) carry the v2 harness (`HV2`, xe10t.s): CAL adds `R CAL WINDOW`,
an empty case whose window is the harness's fixed part O (the decoder's window O), and prints its
VSYNC PIT sum (every binary without HV2, XE10N's `v2` header included, prints the sum's high word with the address of the string `P ` in its
low word: the decoder flags `VSYNC-PIT-INVALID`); `/CPU` runs CHASE64 before the rows that write
the buffer (v1 zeroes the chain first, so its CHASE64 reads one L1-resident word: the decoder
flags `CHAIN-OVERWRITTEN`; the v2 row, `docs/probes/KIT13-XE10-KCPU.TXT:71` `R CPU CHASE64`, chases
64 KiB at 321.1 ns a load) and skips STOSD256K on the 128 KiB fallback buffer; `/FROM <SEC>` clears
the sections before it in the section table's order (v1 clears the lower bits, which misses
K1C, bit 17, after K1I/K1S); `/RDLAT` prints `STATE RDLAT pk` (queries 0A and 04) once the
256-colour mode is on for its 24 and 31 kHz PEGC rows; `/PKAB /NOSTATE` runs `/PKAB` without
the per-row STATE register reads; `/IOK` adds ME8000L/MF8000L, the 0xE8000/0xF8000 words 16
bytes apart over 16 KiB (a line fill each), beside ME8000/MF8000 (the same 2 KiB every window:
L1 hits after the first window, which is the slow one).

| Command | What |
|---|---|
| `XE10K /K1I /O K1I.TXT` | the clock (NOP; the dependent ADD and the register MOV carry a 0x66 prefix in this 16-bit code and take two clocks) and the instruction groups `/CPU` does not time: MUL/IMUL/DIV by width with a small and a large operand, shifts and rotates by immediate and CL, SHLD/SHRD, BSF/BSR at bit 0 and bit 31, BT/BTS, SETcc, MOVZX/MOVSX, XCHG/XADD/CMPXCHG, BSWAP, LEA with and without SIB, PUSHA(D)/POPA(D), ENTER/LEAVE, BOUND, Jcc taken and not, JMP short, CDQ, NEG, INC/ADD to memory, STD/CLD, LAHF, XLAT, LDS, CR0 read and rewrite, DR7 read, LIDT/LGDT of the current table, WBINVD |
| `XE10K /K1S /O K1S.TXT` | REP MOVS/STOS/LODS byte and dword at counts 1, 2, 4, 8, 16, 64 and 256, the word forms, REPE CMPSB and REPNE SCASB at 16 and 256, MOVSD/MOVSB to an odd destination and MOVSD with DF=1 |
| `XE10K /K1C /O K1C.TXT` | a dependent far-pointer chase (`les di, es:[di]`) over rings of 1-256 KiB at stride 16 (cache size), strides 4-64 over 64 KiB (line size), 1-8 entries 4 KiB and 8 KiB apart (ways); a dword store sweep (`/CPU`'s nop knee: the write-buffer drain period) and store-then-load; the 1 KiB ring with CR0.CD set and the cache flushed (an uncached read; CR0.CD also leaves the body's code fetches uncached, which the control does not remove), CR0 put back (`K1CR0` line). A chase figure is one `les` hop, the instruction with its load |

`xe10t_decode.py` decodes all three (`pkab`, `cells`, `k3m`, `rep_spread`); `/PKAB`'s VERDICT lines
name the factor that moves the PKW figure. `tools/check/check_xe10_table.py` accepts `CELLS` and `PKAB`
rows as citations (`2P` has no table column yet).

## Running

Boot plain DOS (no EMM386, no sound driver: the probe refuses V86 mode unless `/FORCE`, and
`/OPNA` refuses a resident INT 60h driver), copy `XE10T.COM` and `RUNXE.BAT`, and run:

| Command | What |
|---|---|
| `RUNXE` (`XE10T /ALL`) | every media-free section: ID, CAL, CPU, GVRAM, GRCG, EGC, PEGC, TEXT, IO, IRQ, OPNA, PCM86, IDE, BIOS |
| `XE10T /FDC DA 91 /CD` | the opt-in media sections (a readable 2HD disk in the named drive; a CD for `/CD`) |
| `XE10T /PAL` | the opt-in palette write rows (digital palette written with its defaults) |
| `XE10T /OPNA2` | the opt-in sound-chip section: which chip answers at 0x188/0x288/0x088, BUSY per write class over 128 write phases, flag-reset and IRQ12 latency, timer start latency, ADPCM-B (writes 40 bytes of the board's ADPCM RAM) |
| `XE10T /OPNA3` | the opt-in rhythm section, silent: BUSY after one rhythm level write (0x18) over 128 write phases, and after each of six level writes 0x18-0x1D and six key writes 0x10 written back to back the way MDRV2 3.4F (Touhou 1's music driver) writes them |
| `XE10T /OPNA3 /LISTEN` | the same, then about 14 s of bass-drum hits in three labelled phases: whether the first of six back-to-back level writes takes effect (by ear; see below) |
| `XE10T /OPNA3 /SWEEP` | the gap sweep instead (about 45 s): 20 numbered steps, each 0x18 <- DF, a measured gap, 0x19 <- C0 and 4 bass-drum hits; the shortest gap at which the first level write survives (by ear; see below). `/STEP n` and `/TO n` run steps n..m only |
| `XE10T /OPNA3 /SWEEP /NOBUSY` | the gap sweep with no BUSY wait before the 0x19 select (about 45 s): 6 reference trials, then 18 gaps x 3 trials, each a bass-drum and a snare hit whose pan and level tell which of the two writes the chip kept (see below; `xauto_audio.py --sweepn` reads it from the recording) |
| `CLS`, then `XE10T /RASTER` | the opt-in VISUAL palette-timing picture (15 s; photograph or capture the screen, see below) |
| `XE10T /AUDIT /O AUDIT.TXT` | the opt-in read-side and interrupt-line audit: word/dword IN on 8-bit ports, open-port bytes, IRQ0 withdraw while unmasked, the calendar IRQ15 per tick, the master IR7 after a slave mask (about 20 s, silent; see below) |
| `XE10T /FDC2 /O FDC2A.TXT` | the opt-in floppy-controller rows (`todo/storage/fdc-empty-drive.md`, and the answers the core now follows): the controller's result after a terminal count, what holds IRQ11, the reset's interrupt, a command on an empty drive, MSR and 0x92 during a DMA data phase (about 30 s; see below) |
| `XE10T /FDC2 /M640 /O FDC2M.TXT` | the same section's 640K-mode rows (`todo/capture-pending/port-0cc-rdy.md`), with SETUP's floppy disk mode at 640K: port 0xCC bit 4 after SENSE DRIVE STATUS, and the reset through 0xCC |
| `XE10T /SELFTEST` | the internal checks and the harness against a synthetic device |
| `XE10T /DRY` | the plan: every section, the ports it writes, every case; nothing runs |

Flags: any section name (`/CPU /GVRAM /GRCG /EGC /PEGC /TEXT /IO /PAL /IRQ /OPNA /PCM86 /IDE
/FDC /CD /OPNA2 /BIOS /RASTER /OPNA3 /AUDIT /FDC2`; `/OPNA4 /AUDIT2` in XE10U to XE10X, `/MISAL`, `/MISAL2`, `/RDLAT` in the binaries above, `/PKAB /CELLS /K3M` and `/REP n` in XE10Y), `/M640` (`/FDC2`'s 640K rows), `/LISTEN` (`/OPNA3`'s audible phases), `/SWEEP` (`/OPNA3`'s gap sweep; it selects `/OPNA3`), `/NOBUSY` (with `/SWEEP`: the sweep without the BUSY wait), `/STEP n` and `/TO n` (the sweep's first and last step, 1-20), `/REPS=n` (3-15, default 5), `/QUICK` (3 repeats, for the core), `/TAG=text`
(the build ID of a core run, e.g. its OSD build string), `/O=file` (default `XE10T.TXT`; a `/O` or `/TAG` value longer
than 79 characters is refused with exit code 2),
`DA=xx`, `/FORCE`, `/SKIP <SEC>` (leave a section out; repeatable) and `/FROM <SEC>` (leave
out every section before it in table order, to resume past one that hung: `XE10T /ALL /FROM
IRQ`; v1 binaries clear the sections with a lower bit, which is the table order except in XE10K,
where K1C, bit 17, follows K1I and K1S). COMMAND.COM splits batch arguments at `=`, so `/TAG xe10`, `DA 91`, `DA91` and `/SKIP
IO` work too. ID and CAL always run, RESTORE always runs last.

The capture is written by the program to `XE10T.TXT` (no redirection) and committed to disk
after every section, so a hang loses nothing already measured. Before every row that touches a
device (each `/IO` port, each `/OPNA`, `/PCM86`, `/BIOS` case, the `/IRQ` trials, each `/IDE`
and `/CD` bank and the command phase, each `/FDC` drive and phase) it also writes and commits a
`ROW <SEC> <tag> [port=xxxx]` line: a bus cycle that never completes stops the CPU, so no
software watchdog can report it, and the last `ROW` line on disk names the row that hung (the
decoder prints it with the truncation). `/IDE` and `/CD` write those lines with the as-found
IDE bank selected and hold the rest of their output until the bank is back. The screen shows progress
(section names and case tags). There are no prompts and no keyboard reads. Expected run time:
`/ALL` about a minute on the machine (the PIT/VSYNC calibration takes about 2 s, each section a
few seconds); `/FDC` up to a minute.

`/OPNA2` is not part of `/ALL`; run it on its own (`RUNXE /OPNA2`) from plain DOS with no sound
driver. The Xe10 has two sound chips: the PC-9801-86 board (YM2608) and the built-in YM2203,
which the BIOS setup can enable or disable. No port the probe knows exposes that setting
(NP2kai models no PC-9821 built-in sound control), so **record the BIOS setup's built-in sound
setting in the run notes with every `/OPNA2` capture**, together with the 86 board's base and
IRQ jumpers if known. The section reads 0x088 and 0x288, which no earlier capture had read;
each base's first access is a status read behind a flushed `ROW` line, and a base whose status
reads FF gets no write.

Order (the hwprobe rule): `/SELFTEST` and `/ALL` on the core first (all END lines, every RESTORE
OK, CAL OK), then `/ALL` on the Xe10 with the same binary, then the core again only if the
binary changed. Captures go to `docs/probes/` unmodified (`XE10T-XE10.TXT`), with
`xe10t_decode.py XE10T-XE10.TXT --emit-expect docs/probes/XE10T-XE10.expect`.

## The method (the design rules)

- **One harness.** A case is a set of code templates (setup, access, address step, post). The
  harness assembles at run time the body `setup; L: {access; step; k x nop} x unroll; loop L;
  post` and the control: the same bytes with every access left out, so the control is
  byte-identical except the access by construction; both CRCs print (`shell=`/`bshell=`) and
  the decoder refuses a row where they differ.
- **Windows** run under `cli`, start on an ARTIC edge, and are timed by the ARTIC (307200 Hz)
  and by PIT channel 0 (latched; byte order, rate and modulus measured by CAL). Control and
  body alternate, `rep` times each; rows print min/median/max of raw counts only.
- **Posted accesses are swept**: k = 0, 2, 4, 8, 16, 32 nops after each access. While the
  device is the bottleneck the gross time stays at the device period; once the shell plus the
  nops is longer, it follows the control plus the access's own issue cost (the control leaves
  the access instruction out). The decoder takes the issue cost from the two largest k, the
  period from the points above that line, and the knee where they end: a period, never a
  shell-subtracted net. Every window also holds a fixed part O outside its n units (the latch
  reads, pushad/call/popad, setup and post: about 12 PIT counts, 5 us, on the Xe10), which a
  gross per unit keeps as O / n: the same word store reads 142.6 ns at n = 8192
  (docs/probes/XE10T-XE10.TXT:56) and 151.0 ns at n = 512 (XE10X-XE10-RDLAT1.TXT:244). The
  decoder's `pit_o_ns` takes O out ((pit - O) / n: 142.1 and 141.5 ns), O from `R CAL WINDOW`
  (v2) or the median control of the single-instruction cases (`rep` rows, whose control is O
  plus setup, one loop pass and post). The ARTIC column carries its own share of O (the start
  value is sampled a few I/O cycles after the edge, the end one after the closing PIT read):
  on a window of a few dozen ticks, the PIT column with O taken out is the per-unit figure. `NO-PLATEAU` (no point above the line: a blocking or free access),
  `KNEE-NOT-FOUND` (still on the plateau at the largest k) and `PLATEAU-NOT-FLAT` (the points
  above the line climb with k) are reported, not trust failures. Blocking accesses (reads,
  `in`, string moves) get net = body - control. No figure is derived by subtracting one
  shape from another (pairs are cross-checks only).
- **Calibration** (CAL): the PIT byte order, its rate in eight windows started just after a
  reload edge, the reload period over 0.5 s (so the modulus is measured, never assumed), the
  0x0501 strap, VSYNC over 60 edge-to-edge frames against the ARTIC, the PIT (the HV2 binaries
  XE10K and XE10M; the others' printed PIT sum is not the count) and the TSC, and the TSC rate. `verdict=OK` needs 8.000 PIT counts per ARTIC tick within 0.1 % and 5445 +- 2
  ticks per frame; a FAIL marks every timed row untrusted, the run continues.
- **Deadlines and the watchdog.** Every poll has an ARTIC deadline and prints `TIMEOUT`; a
  timed body that must poll a device (the GDC FIFO rows) bounds the poll by 65535 reads and
  reports expiries as `to=`. A section that runs past its budget (10-60 s) prints `WATCHDOG`,
  unwinds to its exit code (which restores) and the run continues with the next section.
- **Restore.** Every register a section writes is restored: read-back-proven ones from their
  read (`kind=readback`, checked), write-only ones to a documented default (`kind=default`),
  memory the probe saved itself (`kind=self`, verified). A failed restore prints `RESTORE ...
  FAIL` and the following sections print `FAULT`. RESTORE at the end checks the interrupt
  vectors, both PIC masks and the 0x9A0 mode bits against their as-found values.

## Sections

| Flag | Measures | Writes (restored) |
|---|---|---|
| `/ID` | CPUID (if EFLAGS.ID toggles), MSW/CR0 and V86, F000:FFF0-FFFF and the BIOS date, port 0xF0 (read only), BDA bytes, DOS version, as-found IMRs and mode bits | - |
| `/CAL` | the trust gate above | - |
| `/CPU` | dependent/independent ALU (WIPE W1's body), imul/idiv 16/32, rcl/rcr, load/store, segment load, push/pop, near/far call, loop vs dec/jnz, int/iret, pushf/popf, cli, sti+cli, a mixed group, main-RAM `rep stosd`/`movsd` 4 KiB, 32 KiB, 256 KiB, a stride-64 pointer chase over 64 KiB (v2, `docs/probes/KIT13-XE10-KCPU.TXT:71` `R CPU CHASE64`; in v1 the earlier rows zero the chain and CHASE64 reads one word, an L1 hit) | IVT 0xF5 (hooked to an IRET) |
| `/GVRAM` | plane-B word/byte/dword/odd/stride-80/three-plane writes (swept), word/byte/dword reads, write-read and read-write pairs (swept), `rep lodsw/lodsd/stosw/stosd/stosb`, `rep movsw` RAM->VRAM, VRAM->RAM, within a plane and across planes | GVRAM (scribbled) |
| `/GRCG` | RMW and TDW 8/16/32-bit stores (swept), `rep stosw/stosd`, TCR reads, the four-`out 7Eh`-plus-store tile reload | 0x7C, 0x7E |
| `/EGC` | the write shape at 1-4 planes (swept), the copy shape's read and read+write (swept), `out A6h` alone and before a read or a write, register-file write and even read | 0x6A, 0x7C, 0x4A0-0x4AE, 0xA6 |
| `/PEGC` | 256-colour packed bank 0: byte/word/dword writes (swept), reads, `rep stosd`, `rep movsd` from RAM (the DOOM blit). The 0xF00000 aperture is not reachable from real mode | 0x6A, E0004/E0006/E0100 |
| `/TEXT` | TRAM code and attribute writes (swept) and reads, the CG window read, `out A5h`+`in A9h` per glyph row, the A1/A3 code select | TRAM (saved, restored, verified), 0xA1/0xA3/0xA5 |
| `/IO` | byte reads of only the ports a machine capture already read (`IO.TXT`, `FDMODE-XE10.TXT`, `R10.TXT`; the list and the reason for each, and for each port left out, is in `sec_io.inc`), word reads at 0x5C and 0x188, the writes no capture has, both GDCs' MASK command FIFO-gated | listed by `/DRY` |
| `/IRQ` | PIT ch0 one-shot -> IRQ0 -> a stub ISR that latches ch0 (48 trials); the stub by `int 08h` (no PIC/INTA); a request held in the IRR while masked, delivered at the unmask (counter read unlatched there: NP2kai clears IRR bit 0 on any ch0 write to 0x77, the latch included) | PIT ch0, IVT 08h, IMR bit 0 |
| `/OPNA` | BUSY after an address write and after FM (0x30/0x40/0xA0/0xB0), SSG (0x08), rhythm (0x11) and ADPCM-B (ext 0x00) data writes: busy time in PIT counts and the poll count | those registers, silent values |
| `/PCM86` | FIFO data write with playback stopped, status/control reads, the FIFO-full point | 0xA468, 0xA46C |
| `/IDE` | READ SECTORS C0/H0/S1 on the first ATA disk (one that answers IDENTIFY DEVICE; an ATAPI unit aborts it) of bank 1, then bank 0 (the Xe10's CF card is on the second connector): 16 single-sector trials (command -> DRQ, the 256-word transfer; trial 0 is the cold read) and one 8-sector read | 0x432, IMR bit 1 (read-only on disk) |
| `/BIOS` | INT 18h AH=01/02/0Ch, INT 1Bh SENSE (DA 0x80), INT 21h AH=30h | - |
| `/PAL` (opt-in) | digital palette writes | 0xA8-0xAE (defaults) |
| `/FDC` (opt-in) | `DA=` (0x90-0x93) or 0x90 then 0x91: the motor on only as the BIOS does it (0x0480 bit 4), an ARTIC-timed spin-up, RECALIBRATE, then SEEK 0-40-0, 20 READ IDs (spacing), 20 single-sector and one 8-sector READ DATA by DMA channel 2 (issued straight after a READ ID that returned R = 8, so R1 comes next); ST0-ST3 on every failure. Rows are in ARTIC ticks (longer than a PIT period) | IMR bit 3, IVT 13h (EOI stub), DMA ch2 (masked after), the motor handed back to the BIOS timeout; 0x00BE/0x04BE never written |
| `/FDC2` (opt-in) | the rows in "`/FDC2`: the floppy controller's answers" below | IMR bits 3 (and 2 under `/M640`), IVT 13h (EOI-counting stub), the slave PIC's read register (left at ISR), DMA ch2 (masked after), 0x94 (08 motor on, 09/0C the BIOS hand-back, 98/18 and 90/10 resets) or 0xCC under `/M640` (08, 00, 98/18, then the BIOS's 09/0C and 0x05D7), SPECIFY 03 C1 46 and RECALIBRATE of units 0/1 after a reset; 0x00BE/0x04BE never written |
| `/CD` (opt-in) | an ATAPI drive on bank 1 master/slave or bank 0 slave: TEST UNIT READY, READ(10) of LBA 16 cold and warm, READ TOC, PLAY AUDIO MSF of the first audio track (00:02:00 when READ TOC did not complete or holds none: `toc=0`) -> playing, STOP; REQUEST SENSE on any error. A timed-out command prints `TIMEOUT CD atapi phase= st= elapsed=` (the wait that expired) and `to=` on its row, and is no sample in the warm summary. The play is audible for up to 3 s | 0x432, IMR bit 1 |
| `/OPNA2` (opt-in) | 1. identity on every candidate base (the 86 board at 0x188 or 0x288, a 26K-style OPN at 0x188 or 0x088): the as-found status/data reads, then for a base that answers (status not FF) register 0xFF (the ID), 0x0E/0x0F, 0x10/0x20, an SSG write/read-back, the status at +0/+4/+6 and the extended data port, with 0xA460 bit 0 cleared and set; a reduced BUSY and timer trial on a second answering base. 2. on 0x188, extension open: BUSY after an address write and after FM 0x30/0x40/0xA0/0xB0/0x28, SSG 0x08, rhythm 0x10/0x11, ADPCM-B 0x100 and extended FM 0x130 data writes, 128 trials each, trial i delayed by (i x 37) mod 128 `out 5Fh` so the writes land at many chip phases: a T row, a histogram and the first 32 raw trials; back-to-back writes with no BUSY poll (an SSG pair read back, timer A's two load bytes timed to the flag). 3. flag reset: timer A and B flags reset through 0x27 with the timer kept running, the status polled until the flag clears and the slave PIC IRR (bit 4 = IRQ12) read before, right after and until it drops, 32 trials each. 4. timer A at 1/4/16/64 counts and timer B at 1/4, PIT time from the 0x27 start write to the flag (8 trials each). 5. ADPCM-B: reset, a timed 0x110 flag reset, a memory-write setup and 40 data bytes with a BRDY poll each, 8 timed EOS/BRDY resets | FM 24-28 30 40 A0 B0, SSG 08 0B 0C, rhythm 10 11, extended 00-05 08 0C 0D 10 30 (silent values; timers stopped, all keys off, rhythm dumped, ADPCM-B reset, flag mask 0x110 <- 1C), 40 bytes of ADPCM RAM, 0xA460 (read-back), IMR bit 4 (read-back), the slave PIC's OCW3 (left at ISR); 0x29 never written |
| `/OPNA3` (opt-in) | the rhythm writes MDRV2 3.4F makes at song start (`0x18..0x1D <- DF DE DF DA DF DD`), each behind one BUSY poll (poll, select, data, next): not MDRV2's own spacing (28 `out 5Fh` select to data and one after the data), and the poll often reads before BUSY rises, so the next select can land in the previous write's BUSY, on 0x188 with the extension open, the rhythm dumped and its total level 0. 1. `BUSY_RHY18`: one level write (0x18 <- 00, pan off), 128 trials at the (i x 37) mod 128 phases, the `/OPNA2` format. 2. `B2B_RHYLVL`: the six level writes back to back, 32 trials (each after (i x 37) mod 128 `out 5Fh`): per write the polls and PIT time of the BUSY wait after its data write and `dd`, the PIT time since the previous data write; a histogram per write position (`i=H w=0..5 reg=`), one over all writes (`w=all`), a T row. 3. `B2B_RHYKEY`: the same for six key writes 0x10 <- BF 01 BF 08 BF 3F with every drum's pan off (silent). 4. `/LISTEN` only: 0x11 <- 36, then PHASE 1 SLOW (0x18 <- DF, 0x19-0x1D <- C0, each write then 200 us), PHASE 2 B2B (all six <- C0 slowly, then the same list back to back), PHASE 3 B2B-REV (all six <- C0 slowly, then 0x1D..0x19 <- C0 and 0x18 <- DF last back to back); each phase keys the bass drum alone 8 times (250 ms apart, the first 50 ms after its level writes) and logs a `LISTEN_*` row with its writes' polls. 5. `/SWEEP` only, instead of 1-4: 0x11 <- 36, then per step the gap sweep below, a `SWEEP` row per step | rhythm 10 11 18-1D (dumped, 0x11 <- 00, the levels <- DF: ymfm's reset value), 0xA460 (read-back) |
| `/AUDIT` (opt-in) | the rows in "`/AUDIT`: what each row settles" below: word/dword IN at about 40 ports and the PIT-latch and DMA flip-flop side effects, 16 open-port bytes, the IRQ0 request with OUT0 falling (IF=0, masked and unmasked; a slow handler), the calendar IRQ15 per tick with and without the 0x128 read, the master IR7 after a slave mask | IVT 08/0F/14/17 (self), both IMRs (readback), PIT ch0 (mode 0 with CAL's modulus: default), 0x128 (readback), the uPD4993A TP = 64 Hz command (the power-on default), OPNA 0x26 <- FF and 0x27 <- 30 (default), OCW3 IRR on both PICs, the 8237 flip-flop cleared and DMA channel 2 masked (default), its address written back (readback) |
| `/RASTER` (opt-in, visual) | when a palette write reaches the screen (the Xe10's run: docs/probes/XE10T-XE10-RASTER.TXT, both palettes take a write at once): three 5 s phases, each frame cli + the master GDC's VSYNC edge + timed writes to palette entry 0 over a cleared GVRAM (all graphics dots are entry 0). SPLIT: red, then green half a frame later (G, R, B written in turn); TOGGLE: grey, then a 1024-write burst toggling the blue channel; DTOGGLE: the same burst on the 8-colour digital palette (0xAE 0x14/0x04). Logs, per phase, the write offset after the edge and the burst time; the decoder turns them into the display line and the length of one `out` in dots | GVRAM pages 0/1 (cleared), 0xA2 START, 0x6A, entry 0 (ITF 000 after), the digital bytes (37/15/26/04 after), the colour mode (readback) |

Safety: nothing writes a disk (`/IDE` issues only IDENTIFY DEVICE and READ SECTORS; `/CD` only TEST UNIT READY,
READ(10), READ SUB-CHANNEL, REQUEST SENSE, PLAY AUDIO MSF and STOP; `/FDC` only SENSE,
RECALIBRATE, SEEK, READ ID and READ DATA). Port 0xF0 is only read (a write resets the CPU).
The keyboard data port is never read. `/IO` reads no data or command port (IDE/ATAPI 0x640,
FDC 0x92, keyboard 0x41, DMA status 0x11) and nothing a machine capture has not read: the first
Xe10 run of `/ALL` (binary 678d4070) froze hard in `/IO` at the EGC file's even/odd byte
alternation (0x4A0/0x4A1), a row no capture had, and that row is gone. GVRAM and PEGC memory are overwritten; reboot or clear
the screen afterwards if the picture matters.

In NP2kai the FDC timings are not rotation-accurate (its READ ID steps through sectors, its
READ DATA is not timed by the disk), so only the core and the machine give usable `/FDC`
numbers; and the sweeps are flat: its `NOP` costs no cycles (`i386c/ia32/instructions/misc_inst.c`
`_NOP` has no `CPU_WORKCLOCK`), so an emulator capture shows no knee. That is the emulator,
not the probe.

## `/OPNA3 /LISTEN`: what to listen for

The rhythm registers have no read-back, so whether a back-to-back level write took effect is
heard, not read. Run `XE10T /OPNA3 /LISTEN` with the sound audible (the screen labels each
phase as it starts) and write what each phase sounded like into the run notes:

| PHASE | writes | if the chip keeps every level write | if it holds one pending level word (as the vendored jt12) |
|---|---|---|---|
| 1 SLOW | 0x18 <- DF first, 200 us between writes | 8 loud bass-drum hits (the reference) | the same |
| 2 B2B | 0x18 <- DF first, back to back | as loud as PHASE 1 | quiet (the drum left at level 0, about 23 dB down) |
| 3 B2B-REV | 0x18 <- DF last, back to back | as loud as PHASE 1 | as loud as PHASE 1 |

PHASE 2 and 3 first set all six levels to C0 one at a time, so a lost 0x18 write leaves the
drum quiet rather than at an earlier loud value. The `LISTEN_*` rows record whether any of the
writes met BUSY (`polls` above 1). The first status read after a data write often comes before
BUSY rises, so `polls` = 1 does not show that a write was not busy, and a phase whose writes all
read clear at the first poll may still have written inside BUSY.

## `/OPNA3 /SWEEP`: finding the gap

The `/LISTEN` run on the Xe10 had PHASE 1 loud, PHASE 2 quiet and PHASE 3 loud. PHASE 2's burst
put the 0x19 select and data inside 0x18's BUSY (`LISTEN_B2B polls=1,19,29,1,17,1`,
`docs/probes/XE10T-XE10-OPNA3-LISTEN.TXT:146`), so it shows that a write made during BUSY can lose
the pending 0x18 level, not what a sequence that waits out BUSY does. `XE10T /OPNA3 /SWEEP` finds the gap at which it stops
being lost. It clears the screen, prints "Listen for the step where the drum turns LOUD", and
runs 20 steps (about 45 s), each:

1. all six levels 0x18-0x1D <- C0 (L+R, level 0), 200 us apart;
2. 0x18 <- DF (the bass drum at level 1F), the gap, 0x19 <- C0;
3. the screen line, in reverse video, `STEP 07  GAP  16 us (actual  16.3 us)`, then 50 ms
   later 4 bass-drum hits 250 ms apart, then a 1 s pause.

Targets: MIN (the smallest gap the program makes), 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 27,
30, 35, 40, 50, 60, 80, 100 us. The gap is measured from the 0x18 data write to the 0x19 data
write: each data write is followed by the same two instructions, `mov al, 0` and `out 77h`
(latch PIT ch0), so the two latched counts are one gap apart, to one PIT count (0.41 us). The
gap holds the first count's two reads, N `out 5Fh`, the BUSY poll, the 0x19 select and its
select-to-data spacing (below); N is
found per step by measuring silent attempts (level writes make no sound without a key) and
keeping the fewest N whose gap reaches the target, so the target is a minimum and the
actual gap is what was measured. An attempt the BUSY poll lengthened is repeated, and kept after
four (the line then ends `BUSY`); `NO-FIT` means 32 attempts did not settle. Targets below MIN
run at MIN. At the end the screen lists every step with its actual gap.

Write down the first step whose hits were LOUD (as PHASE 1), and any quiet step after it. If
the steps turn loud and quiet again, the outcome depends on the write's phase: repeat the steps
around it, e.g. `XE10T /OPNA3 /SWEEP /STEP 7 /TO 10 /O OPNA3S2.TXT`.

**Select-to-data spacing.** Every `/OPNA3` select is followed by `O3_SD5F` (1) `out 5Fh`
before its data write (`sec_opna3.inc`), and the STATE line prints it as `sd5f=`. The YM2608
takes a select through a synchronizer on its internal clock (1-2 clocks of 0.75 us;
YM2608-LLE `fmopna_impl.c` `write0_en`) and latches the address from the last byte on its bus
input, so a data write that follows its select by one I/O access (0.84 us on the Xe10) can
become the address; Yamaha's wait after an address write is 17 master clocks (2.1 us). One
posted `out 5Fh` holds the next access 1744 ns, so the data follows by about 2.6 us. The first
`/SWEEP` binary had no spacing in its pair (no `sd5f=`; the decoder names such a capture
PRE-FIX): on the Xe10 every step was quiet whatever its gap, because the 0x18 select itself was
lost (`docs/probes/XE10T-XE10-OPNA3-SWEEP.TXT`). The B2B and `/LISTEN` writes already had a PIT
read (about 2.5 us) there. With the spacing, what the sweep measures is the chip's pending
level word, which the next register select of any kind drops if the rhythm unit's 9 us turn
has not taken it yet.

## `/OPNA3 /SWEEP /NOBUSY`: the gap below the BUSY wait

On the Xe10 the `/SWEEP` poll before the 0x19 select read BUSY on every attempt (`p19` 21-27
polls, about 25 us), so no gap was shorter than about 29 us and every step was loud.
`/NOBUSY` replaces that poll with one status read (logged as `b19`; bit 7 set = the 0x19
select went in during BUSY), so the gap runs down to the program's floor (MIN, the latch reads,
the status read, the select and its spacing). Each select is followed by the same spacing and
its data, so the select-to-select gap equals the measured data-to-data gap.

Per trial: 0x18 <- 80 (L only, level 0) and 0x19 <- 00 (off), 200 us apart; then 0x18 <- DF
(L+R, level 1F), the gap, 0x19 <- 5F (R only, level 1F); 50 ms later the bass drum (200 ms)
and the snare (200 ms). The pan separates the outcomes:

| bass drum | snare | the chip |
|---|---|---|
| L+R, loud | R | kept both writes |
| L only, about 23 dB down | R | lost the 0x18 write (replaced before the rhythm unit took it) |
| L+R, loud | silent | lost the 0x19 write |
| R only, loud | silent | lost the 0x19 select: its data went to 0x18 |
| L only, about 23 dB down | L+R | the 0x18 data went to 0x19 and the 0x19 data was lost |

Step 0 holds the references, three trials each: `ref=1` the pair written 200 us apart with
BUSY polls (both kept), `ref=2` the preset alone (both lost). Then the targets MIN, 7, 8, 9, 10,
11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 35, 40 us, three trials each (the write's phase
against the rhythm unit's turn varies between trials). In the kit the run is bracketed by
`XE10A /MARKB=nn` and `/MARKE=nn`; `xauto_audio.py --sweepn REC.wav SWEEPN.TXT nn` fits the
rows' `t=` (ARTIC ticks from the sweep's start) to the hits in the recording and prints per
trial each hit's level per channel against the references and the outcome (`bd=LR|Lq|R|?`,
`sd=kept|LR|silent|?`).

## `/RASTER`: reading the picture

The palette is not read back, so `/RASTER`'s evidence is the screen: run `CLS` then `XE10T
/RASTER`, and photograph or capture each 5 s phase (the console shows the phase name as it
starts). `xe10t_decode.py` prints, per phase, the display line its writes land on and, for the
toggle phases, the length of one `out` in dots. What each phase shows under each model:

| Phase | dot-immediate DAC | latched at a line boundary | latched per frame (the core's analogue table until it took writes at once; its digital bytes still) |
|---|---|---|---|
| SPLIT | red above, green below; a short yellow dash on the split line (G=F lands one `out` before R=0) | red above, green below, a clean edge | one colour, whole screen |
| TOGGLE | a grey screen with a band of light-blue/olive dashes, each about one `out` long, staggered from line to line | the band made of whole light-blue or olive lines | plain grey |
| DTOGGLE | a black screen with a band of blue/black dashes | the band made of whole blue or black lines | plain black |

Run it on the core first (the same binary), then on the Xe10 with an analog capture or a
photograph of each phase; commit the capture `.TXT` and the images under `docs/probes/`.

## `/AUDIT`: what each row settles

`/AUDIT` is opt-in (it hooks INT 08h/0Fh/14h/17h and reprograms PIT channel 0, the 0x128 tick
rate and the OPNA's timer B); run it from plain DOS with no sound driver and no resident
timer user, and press no key while it runs (it reads the keyboard data port as a word). It
is refused piecewise: the IRQ0 rows when IRQ0 is unmasked as found, the cascade rows when the
OPNA is absent or INT 60h is hooked. Every value is raw; `xe10t_decode.py` prints the verdict
beside it and NP2kai's prediction where NP2kai has one (`sec_audit.inc` has the references).

| Row | Settles | How to read it |
|---|---|---|
| `W<port>` | what `in ax,P` (and `in eax,P` where `d` is not `-`) returns on an 8-bit port, one port per class of NP2kai's word-read table (`io/iocore16.tbl`) plus the ports guests read as words (0x41/0x43, 0x90, 0x188, 0x642, 0x7FD9, 0xA460, 0x640 last) | `b0`/`b1` = byte reads of P and P+1, `w1`/`w2` = the word, `b2` = P again. EAX holds A55AC33C before each wide read, so an untouched AH reads C3. The decoder lists the shapes the bytes allow (`split` = P then P+1, `AH=FF/00/08`, `AH=old`, `2588`) and marks a row where NP2kai's shape is not among them |
| `P0070`, `P0071` | whether `in ax,70h` / `in ax,71h` consumes a latched PIT count byte | ch0 is loaded in mode 0 with 0x80F0 (so the latch reads 80xx with two different bytes), latched, word-read, then 0x71 read twice; a control word then resets the read sequence. `latch` = `untouched` (x1 is the LSB) or `consumed` (x1 is the MSB 80: AH or AL took the LSB). Refused with the IRQ0 rows |
| `D0001`, `D0000` | whether `in ax,01h` / `in ax,00h` toggles the 8237 byte flip-flop | DMA channel 2 masked and its address loaded with C33C, the flip-flop cleared, the word read, then 0x09 read twice: `ff` = `untouched` (x1 = 3C) / `toggled` (x1 = C3). The address is written back (`was=`, checked by a RESTORE line); the channel stays masked, as the BIOS leaves it |
| `B<port>` | the byte the port reads: 0x1480-0x1487 (the -118 game port), 0x0534, 0xA462/A464/A46C/A46E, 0x043B (after the BIOS's writes), 0x0EE0, 0xE0D2 (MPU-PC98II status: FF = no card) | `v`, `v2` = two reads |
| `IRQ0WD_M`, `IRQ0WD_U` | is a timer request withdrawn when OUT0 falls, masked (IRQWD's case) and UNMASKED with IF=0 | ch0 in mode 3 (8192 counts, about 30 periods in the 100 ms): `withdrawn` = IRR bit 0 rises and falls once a period, `held` = it rises once and stays |
| `IRQ0OUT` | the control: OUT0 itself toggles | rises/falls of the read-back status bit 7 |
| `IRQ0SLOW` | the same seen as lost ticks: deliveries in 0.5 s with a handler that keeps IF=0 for 0, 0.6, 1.2, 1.6, 1.8 periods after its EOI | `held` delivers one per handler period, periods/1.2 at 1.2 and /1.6 (/1.8) at the long delays; `withdrawn` misses the rises that fall inside the handler: 3 in 4 periods at 1.2 (the Xe10's `IRQ0SLOW dly=1229 n=113` of 150), periods/2 at the long delays; 0 and 0.6 are the controls |
| `CALBDA`, `CAL128` | whether the BIOS's 1/32 s counter (0:04F1, INT 17h) runs as found; the as-found 0x128 byte | `d` counts in 0.25 s (8 = 32 Hz) |
| `CAL` | the calendar interval interrupt (IRQ15): deliveries in 0.5 s per 0x128 setting (`AF` as found, 81 80 83 82 00 01, `TP` = the BIOS's power-on TP = 64 Hz command then 81), with a handler that reads 0x128 (`R`) and one that does not (`N`) | the decoder's per-setting line: `one-request-per-tick` (N as many as R: NP2kai), `held-until-0x128-read` (N = 1: the line stays up until the read) or `stopped` (none in either mode, e.g. 82). All zero = the tick never reached the PIC on this machine (IRQWD's IRQ15 row never triggered either) |
| `CASC_CTL`, `CASC`, `CASC_DEV` | does the master withdraw IR7 when the slave's INT drops | `m_on` = master IRR with IRQ12 open (bit 7 set), `m_off`/`m_off2` = after the slave IMR closes it (CASC) or the OPNA flag is reset at the chip (CASC_DEV); after STI, `n17` with `isr_s` bit 7 clear = the slave's spurious IR7 (INT 17h), `n0f` = the master's (INT 0Fh). CASC_CTL is the control: the request delivered as INT 14h; it reads no `m_off`, `m_off2` or `s_irr1` (printed `-`) |

## `/OPNA4` and `/AUDIT2` (XE10U.COM): what each row settles

| Row | Settles | How to read it |
|---|---|---|
| `OPNA4 BA_nnn`, `BB_nnn` | 155: a timer start written right after nnn BUSY-polled data writes (PMD's opnset44 shape) acts within the machine's idle bound | `pit` = PIT counts from the 0x27 start write to the flag, `bpit` = the burst's duration; the decoder converts to us and holds the start against `/OPNA2`'s TMRA_3FF (70..101 PIT) and TMRB_FF (101..751) on the Xe10: `within`, `partly-above`, `above`. Those 8-trial bounds are not the idle range: the n = 0 control rows exceed them on the Xe10 (`BB_000` 764), so a burst row is read against its own run's n = 0 control; `bpit/nnn` is the machine's per-write BUSY cost |
| `OPNA4 RMAP_C`, `RMAP_O` | 187: what the base data port 0x18A answers for every register 0x00-0xFF, extension closed (0xA460 bit 0 clear) and open | `r<h>0=` 16 bytes per row; the decoder groups the registers into `00`, `FF`, `sel` (the select echoed) and `val` |
| `OPNA4 RD29_O` | 187: 0x29 read before and after each write (1F 03 02 01 00 1F) with the extension open | `pre`/`post`; 0x29 is left at 1F (reboot after) |
| `OPNA4 S3A_A0`..`S3A_C1` | 18 (c) for timer A: `opnapro` STATUS3's rows with timer A running (NA 0, 0x27 <- 15) and 0x110 <- 00 / 1F / 00 | `st188`/`st18C` at once and 100 ms later; bit 0 = the timer A flag; `seen` = the flag rose before A0 |
| `AUDIT2 CALIRR cfg mode` | 114: how long an unread calendar request stays high, and whether the 0x128 read lowers it | `ones/samples` = duty, `e` = the first 12 edges (ARTIC ticks, + rise, - fall), `r128` the 0x128 byte read at the rise (mode R). The decoder's verdict per setting: `held-until-read` (N stays up, R short), `read-lowers` (R highs shorter), `falls-by-itself` (the same in both), `no-request`. The edges are timed after the sampler saw them and the sampler has blind gaps, so these rows give no pulse width and can miss a pulse |
| `AUDIT2 CALW cfg` | 114: the width of the calendar's low pulse | 131072 samples of the masked IRR bit 7 by a loop with no call between samples; `art` = the window, `first` = bit 7 at the first sample (0: that low run is open and not counted), `pulses` = low runs that started and ended inside it, `min`/`max`/`runs` = run lengths in samples; width = run x `art` / `samples` |
| `AUDIT2 WO0009`, `WO000A`, `WO006C` | 42 (a): where a word OUT's two bytes land | `i0/i1` = the slave IMR before/after, `x1 x2` = the DMA ch2 register read back; shapes `dropped` (NP2kai's word_term), `low-only`, `split` (P then P+1, the core), `both-at-P`. `WO006C`: `a0` = 70 when the low byte reached 0x6C |
| `AUDIT2 W<port>` | 42 (b), (d): as `/AUDIT`'s W rows, for 0x24 0x26 0x34 0x36 0x44 0x46 0x72 0x74 0x75 0x76 0x79 0xA2 0xAF 0x0C24 0x0422 | as `/AUDIT` |
| `AUDIT2 T<port>` | 42 (c): does `in ax,P` fetch P + 1 | `b`/`w` = PIT counts for 1024 byte / word reads (best of 3). On the PC-98's byte lanes a word IN at an even port can return P and P+1 in one 16-bit cycle, and 0x0A is a split port only in NP2kai's table, so the time cannot show whether P + 1 is fetched: the Xe10 reads `w` = `b` at every port, the 0x0A control included (`T000A b=2027 w=2027`, `docs/probes/KIT2-XE10-AUDIT2.TXT:90`) |

## `/OPNIRQ` (XE10Q.COM): what each row settles

`XE10Q /OPNIRQ /O OPNIRQ.TXT` (plain DOS, no sound driver; about 3 s, silent) answers why
XE10M /IRQS `LAT_IRQ12` timed out on the core after OPNAX /G's ending (the Xe10 enters 16/16: within
one boot both hold IRQ12 on the idle BRDY; the Xe10's reboot resets the chip, `docs/probes/XAUTO2-XE10-IRQS.TXT`) and the OPNAXG
divergence (no interrupt from timer A's flag with 0x29 bit 0 clear on the Xe10, 1-2 on the core).
Every step list, the sample layout and the hypotheses are in `sec_opnirq.inc`'s header. The line
is read as the slave IRR bit 4 with IR12 masked (the 8259A latches IRR whatever the IMR); BASE
drops the line first, so a sample's IRR bit is the line's level up to the row's first
interrupt entry; after an entry the IRR bit stays 0 while the line stays high (the 8259A's edge
mode), which is what the samples after `K` and `V` show. Each row runs three times (COLD once,
first).

Row: `X OPNIRQ <tag> t=<trial> s=<sample>,... tf= rise= n0= hk= n= hv= bto= wa= wb=`, a sample
`<ext>.<29>.<27>.<110>:<0x188>.<0x18C>.<slave IRR>.<slave ISR>` (the extension bit, then the
last 0x29, 0x27 and 0x110 written, `--` before the first write; 0x110 is the last write without
bit 7). `tf` / `rise`: ARTIC ticks from the last 0x27 write to timer A's flag at 0x188 / to the
IRR bit (`-`: none in 2 / 5 ms). `n0` / `n`: entries in the EOI-only window (2 ms) and in the
window whose handler resets 0x110 <- 80 and 0x27 <- 30 (5 ms; 32 = a storm, IR12 then masked);
`hk` / `hv`: the first entry's 0x188.0x18C. `bto`: BRDY polls that ran out in the ADPCM-B write.
`wa` / `wb` (COLD): ticks from a 0x110 <- 80 to timer A's / B's flag coming back.

The decoder's verdicts (`OPNIRQ.verdict.<key>` in the `.expect` file):

| key | rows | values |
|---|---|---|
| `tagate` | T00-T1F | `GATE` (0x29 bit 0 gates timer A: YM2608-LLE, ymfm, qemu-pc98), `NO-GATE` (NP2kai) |
| `closed29` | CA CB CC CO | `DROPPED` (a 0x29 write with the extension closed does not reach the chip, as RHYEN Q4 found for bit 7), `TAKEN`, `NO-GATE`, `CLOSED-BLOCKS` |
| `reopen29` | CD | `NOT-REPLAYED` / `REPLAYED`: the dropped write after the reopen |
| `tm110` | TM1D | `MASKS` / `NO-MASK`: 0x110 bit 0 and timer A |
| `enable27` | SE0 SE4 | `FLAG-HOLDS` (the flag holds the line with 0x27's enable bit cleared: ymfm) / `ENABLE-GATES` (NP2kai: `opna_settimer` drops the request on a 0x27 write with both load bits clear or a reset bit set) |
| `gatelate` | SG | `LEVEL` (0x29 <- 01 with the flag already up raises the line) / `NO-RISE` / `NO-GATE` |
| `reset110` | SR | `RESETS-TA` / `KEEPS-TA`: 0x110 <- 80 and timer A's flag |
| `brdy.<tag>` | RN29 R29 R08 R1F RE29 RE1F (R03 RM08 RM1C are controls: `LOW` when the line stays low and the timer's edge comes, else `HELD`; R08 leaves 0x29 bit 0 clear, so under `tagate` `GATE` it is read on its open and closed line samples alone) | `HOLD` (the core: the line high open and closed, no edge from the timer, no entry), `H1` (the close drops the line, the timer's edge comes), `H2` (BRDY not set after the reset and stop), `NOT-ON-LINE` (BRDY set, the line low: H3 when R08 holds and R29 does not), `H4` (a timer edge although the line stayed high) |
| `brdy.RO29` | RO29 | `HOLD` / `EDGE` with the extension open throughout |
| `closedrop` | HRE | `CLOSE-DROPS` (the line rises again at the reopen) / `CLOSE-KEEPS` |
| `brdyidle` | RV08 | `CLEARED` (one entry: a flag reset clears an idle unit's BRDY) / `RETURNS` (a storm) |

Run it after a boot that ran OPNAX /G (the state the IRQS `LAT_IRQ12` timeout was about) and after a cold boot; the
COLD row (first, before any write) records the state the boot left.

## `/IDEKI` (XE10N.COM): the ATA interrupt rows

`XE10N /IDEKI /O IDEKI.TXT` (a few seconds, no keys, plain DOS) asks whether a command's INTRQ
reaches 0x0433 and the slave IRR, separately from how the old `/IDEK` rows looked for it: they
polled the status register 0x064E, whose read withdraws INTRQ, and read the IRR before it in each
poll, so "no INTRQ", "INTRQ withdrawn by the poll before the IRR read" and "the IRR already high"
read alike. It writes no sector and changes no device setting (no SET MULTIPLE, no INITIALIZE
DEVICE PARAMETERS): the commands are IDENTIFY DEVICE, READ SECTORS 1 at LBA 1000, READ SECTORS 1
at the LBA one past the capacity (an abort), SET FEATURES AA only when word 83 marks words 82-87
valid and word 82 bit 6 says unsupported or word 85 bit 6 says already on, and IDENTIFY to the
absent device 1. Each runs with
nIEN clear (as found) in three modes and with nIEN set (0x074C <- 02, then 00, only after a
nIEN-clear row saw INTRQ) in two, three trials each:

| Mode | During the 10 ms after the command | Separates |
|---|---|---|
| `M` | IR9 masked, interrupts off, only the alternate status 0x074C read | INTRQ at all, and when against BSY's fall, with nothing withdrawing it |
| `I` | IR9 unmasked on an INT 11h handler that logs its entry (time, slave ISR, 0x0433, alternate status), masks IR9 and EOIs | whether the request is delivered as an interrupt |
| `S` | the status register 0x064E polled, the old rows' method | with `M`: whether polling 0x064E hides the IRR rise |

Before each command the trial reads 0x064E, logs the slave IRR/ISR, the master ISR, 0x0433 and
the alternate status (`pre=`), and takes any IR9 request still in the IRR through the handler
(`dr=`, `irr1=`). A sample is three hex digits: bit 0 of the first the IRR bit 1, bits 1-2 0x0433
bits 0-1, then the status byte. `pts=` holds the samples at 2, 4, 8 ... 2048 and 3072 ARTIC ticks
(the `I IDEKI pts_at=` line), `seq=` every change with its time. After the window: `n1`/`n2` at
once and 32 ticks after nIEN is cleared (no write when the row left nIEN alone), `x1`/`x2` around
the data block, `s1`/`s2` around the status read, `st0` the device 0 status after the as-found
device/head byte is written back, `clr` the status DOS's next command finds (bit 7 set: the
trial ended with ERR, RNX and EF do, and a plain IDENTIFY replaced it), `late` the ticks from the
window's end to not busy (`-` when not reached). `FIN` is one more IDENTIFY with nIEN as restored. The RESTORE
lines read back 0x0432, the 0x064C byte of both banks, the slave IMR, INT 11h, nIEN (FIN's INTRQ)
and the IDENTIFY word sum against the first one. `xe10t_decode.py` prints per row
`intrq=yes|no|mixed|undecided|line-high` from a rise inside the window (undecided: the IRR was
still high before the command and did not rise again; line-high: so with nIEN set, a released
INTRQ read as 1), the times, the INT entry in the window and after it (`tent` against 3072),
the IRR after the status read, `pend_at_nien_clear` (`n1` or `n2`), and `VERDICT <cmd>
status-poll: HIDES|WITHDRAWN|SEES|NO-INTRQ|UNDECIDED`: with `M` showing INTRQ, `S` never shows the
IRR rise (HIDES), shows it but never held to the window's end (WITHDRAWN: the IRR follows INTRQ,
which the status read drops, so a poll catches it only by where its IRR read falls), or holds it
to the end through the status reads in every trial (SEES: a latched IRR).

## `/FDC2`: the floppy controller's answers

`/FDC2` measures what `pc9821_fdc.sv` infers about the uPD765A behind the 1 MB and 640 KB windows
(`todo/storage/fdc-empty-drive.md` and `todo/capture-pending/port-0cc-rdy.md`; its 1 MB rows also settled what the core now answers for a terminal
count, an EOT with none, the reset's interrupt, a command on an empty drive, the DMA-mode MSR and the VFO timer).
Nothing writes a disk: the only commands are SENSE
DRIVE STATUS, SENSE INTERRUPT STATUS, SPECIFY (after a reset only), RECALIBRATE, READ ID and READ
DATA. It first asks the BIOS (INT 1Bh AH=04h SENSE on DA/UA 0x90 and 0x91, with its own IRQ11
handler) which drive holds a diskette (`cls=D`, CF=0) and which is empty (`cls=E`), then masks
IR11 and puts an EOI-counting stub on vector 0x13. `DA 90` / `DA 91` names the disk drive instead.
The disk is any PC-98 1.2 MB 2HD diskette (8 sectors of 1024 bytes); insert it at the DOS prompt
(a disk in the drive at power-on would be booted). Every row is behind its own ROW line; times are
ARTIC ticks from the named write; reboot after a run (the reset rows leave HSFLOP.PDR's SPECIFY).

| Row | Settles | How to read it |
|---|---|---|
| `STATE` | 59: `bda055C` (the BIOS's drive-present bits), both windows' ports in the active mode | 0x055C = 03: both drives present |
| `SENSE`, `UNIT` | 59: an equipped, powered, empty drive | `recal_st0` 28/29 = SE\|NR (NP2kai, the core); 20/21 = the 1 MB interface's RDY pulled up (undoc98) |
| `GEOM` | the disk's N and sectors per track (EOT of the rows below) | `n=03 spt=08` for a 1.2 MB disk |
| `TC_R3`, `TC_MT0`, `TC_MT1` | the result when the DMA's terminal count ends a READ DATA before EOT (R3, a 1-sector count), at side 0's EOT under MT, at side 1's EOT under MT | `c h r`: NP2kai 00 00 01 / the datasheet and the core 00 00 04 for `TC_R3` |
| `EOT_NT`, `EOT_MT` | a count larger than the track: EOT reached with no terminal count | `st0 st1`: 00 00 (NP2kai, the core) or 40 80 (IC=01 EN, the datasheet); `dmacnt=03FF` = one sector left |
| `IRQHOLD` | after a READ DATA's result is read with no SENSE INTERRUPT STATUS, is IRQ11 still requested | `irr_res`/`irr_10ms` bit 3, `irq_unmask` = deliveries in 10 ms unmasked: 1 = held (NP2kai's latched IRR), 0 = withdrawn (the core) |
| `VFO` | the BIOS's hand-back 0x94 <- 09, 0C alone (TTRG then TMSK) | `rises`/`t_irq_art` in 400 ms: undoc98's VFO timer interrupt 100 ms later would read ~30720; `sis` says whether the FDC had a status; then 0x94 <- 08 (TMSK clear) and `irr_clr` = the slave IRR 1 ms later (bit 3 clear: the rows after it see their own interrupt edge) |
| `DMA_REF`, `DMA_MSR`, `DMA_92` | MSR and the data port during a DMA-mode data phase | `msr=vv:count:first_t,...` every distinct MSR value; `diff`/`first` = bytes differing from `DMA_REF`; `rd92=value@count` the four 0x92 reads; `dmacnt` FFFF = every byte reached the DMA |
| `NRID`, `NRRD`, `NRID_U2` | READ ID / READ DATA on the empty drive, READ ID on unit 2 | `end` I (IRQ11) / D (a result phase) / T (2 s, neither: then an `NRREC` reset row); `nres` result bytes, `sis` the SENSE INTERRUPT STATUS answers |
| `RST_M`, `RST_NM` | 0x94 <- 98, ten 0x5F, 18 (HSFLOP.PDR's reset) and 90/10 (motor bit clear) | `t_irq_art` from the 18/10 write (315 = the datasheet's 1.024 ms poll, ~33000 = NP2kai's 6 frames), `sis` until 80 (C0..C3 = every unit polled ready), `rises` within 500 ms |
| `M640` (`/M640`) | 180: port 0xCC bit 4 after SENSE DRIVE STATUS, per unit, motor on (0xCC <- 08) and off (00) | `cc=value:t,...` 0xCC at once and at each change for 20 ms (74 = bit 4 set) |
| `RST640` (`/M640`) | the reset's interrupt on the 640 KB window (IRQ10) | as `RST_M` |

The decoder prints each row's fields beside NP2kai's, the core RTL's and the datasheet's value
(`=` match, `x` differs), and in a machine-vs-core comparison a `FDC2` table with NP2kai's value
beside both captures. The core's captures of the same binary are in `docs/probes/core/`
(`XE10T-FDC2-CORE-*.TXT`).

## The capture grammar

```
XE10T v1 sha=<16 hex> crc=<8 hex> imgcrc=<8 hex> size=<n> build=<text> args=<tail> tag=<text|->
BEGIN:<SEC>
R <SEC> <TAG> unit=<u> n=<units> nop=<k> rep=<r> art=<min>/<med>/<max> pit=<...> ctl_art=<...> ctl_pit=<...> shell=<4 hex> bshell=<4 hex> if1=<ticks> [to=<n>]
P <SEC> <TAG> key=value ...        period / edge measurements (CAL)
T <SEC> <TAG> trials=<n> <field>=<min>/<med>/<max> ...
X <SEC> <TAG> i=<k> key=value ...  a raw trial
I / STATE / SKIP <SEC> reason=.. / TIMEOUT <SEC> <what> elapsed=<ticks> / WATCHDOG <SEC> elapsed=..
ROW <SEC> <tag> [port=<4 hex>]     written and committed before the row runs (not counted in rows=)
RESTORE <SEC> <what> was=<hex|-> now=<hex|-> kind=<readback|default|self> <OK|FAIL>
FAULT <SEC> after=<SEC> / SELF <name> <OK|FAIL> / PLAN <SEC> ...
END:<SEC> rows=<n> sum=<4 hex>
XE10T DONE sections=<n> sum=<8 hex>
```

- `art` = ARTIC ticks (3255.208 ns), `pit` = PIT ch0 counts reduced modulo CAL's `pit_mod`
  (the decoder unwraps a longer window with the ARTIC). `n` = accesses per window; gross
  ns/unit = art x 3255.208 / n. `if1` = one more body window with interrupts ON (R18): the
  decoder flags IF1-NOISE when it differs from the `cli` median by more than 2 %.
- In P rows `edges=<n>` is the number of whole periods between the first and the last edge.
- `/OPNA2` rows are X/T rows with raw hex bytes (`st=`, `id=`, `irr0=` ...) and counts. A BUSY
  class prints `X OPNA2 <tag> i=H polls_h=<9 counts> pit_h=<16 counts>`: the poll bins are 1, 2,
  3, 4, 5-8, 9-16, 17-32, 33-64, 65+ (a timed-out trial, 65535, falls in the last), the
  `busy_pit` bins are 8 PIT counts wide with the last one 120+. A second base's rows carry the
  base as a tag suffix (`BUSY_FM30_288`, `TMRA_3F0_088`). The decoder prints a verdict per base
  (YM2608 / YMF288 / YM2203-like / absent, the 0xA460 gate, stray status bits), the per-class
  histograms, the flag-reset and IRQ12 times in us, the timer fit (us per count against the
  nominal 18.029 / 288.46 us, intercept = start latency plus one poll) and the ADPCM-B response,
  and emits them as `.expect` lines.
- `/OPNA3` rows: `BUSY_RHY18` in the `/OPNA2` BUSY format; `X OPNA3 B2B_RHYLVL i=<k> dly=<d>
  polls=<6> pit=<6> dd=<6>` per trial (comma lists in write order; `dd` of the first write is
  0), `i=H w=<0-5> reg=<xx>` and `i=H w=all` histograms in `/OPNA2`'s bins, `T ... trials=32
  writes=192 busy_pit= polls=`; `X OPNA3 LISTEN_<phase> regs=<6> slow=<0|1> polls= pit= dd=
  [pre_polls=] keys=8`; with `/SWEEP`, `I OPNA3 SWEEP_PLAN ratio_x1000= from= to= gaps_us=<20>`
  and per step `X OPNA3 SWEEP step= gap_us= tgt= pit= n5f= tries= busy_tries= fit= p18= p19=
  pa= pa_pit= keys=4`; with `/SWEEP /NOBUSY`, `I OPNA3 SWEEPN_PLAN ratio_x1000= from= to=
  trials=3 gaps_us=<18>`, `X OPNA3 SWEEPN step=0 trial= ref=<1|2> t= sd= keys=2` and per trial
  `X OPNA3 SWEEPN step= trial= gap_us= tgt= pit= n5f= tries= fit= p18= b19=<xx> pa= pa_pit= t=
  sd= keys=2` (`t` the bass drum's key-on in ARTIC ticks from the sweep's start, `sd` the snare's
  after it; `.expect` lines `OPNA3.SWEEPN.stepNN.gap_us` (the median) and `busy19`) (`pit` the measured gap and `tgt` its target in PIT counts, `n5f` the
  `out 5Fh` in the gap, `fit` 1 = the fewest reaching the target, 2 = kept after four
  BUSY-lengthened attempts, 0 = out of attempts; `p18`/`p19` the polls before each select, `pa`
  and `pa_pit` the BUSY wait after the 0x19 data write). The decoder prints the BUSY share per write position, the write
  spacing and, per `/LISTEN` phase, what each sound means, and the `/SWEEP` steps as a table
  (target, actual gap in us and counts, attempts, BUSY); `.expect` lines carry
  `OPNA3.<tag>.busy_writes`, `first_clear_pct`, `busy_max_us`, `spacing_us` and
  `OPNA3.SWEEP.stepNN.gap_us`.
- `sum` of a section = CRC-16/CCITT-FALSE over its body lines (after the BEGIN line, before
  `END:`), CRLFs included; `rows` counts the R/P/T/X lines. The DONE `sum` = CRC-32 (zlib) over
  every byte before `XE10T DONE`.
- The stamp block in the image: `XE10T-STAMP-V1:#`, 16 sha digits, 8 crc digits (ASCII `0` in
  the assembled image), then a little-endian word L. sha = SHA-256 of the image with the 24
  digits as `0`; crc = CRC-32 of the first L bytes of that image (the constant part; the
  program's variables follow it, so its run-time `imgcrc` covers the same bytes).

## The decoder

```
python3 tools/hwprobe/xe10t/xe10t_decode.py XE10T.TXT                 # check + tables
python3 tools/hwprobe/xe10t/xe10t_decode.py MACHINE.TXT CORE.TXT      # side by side (--band 10)
python3 tools/hwprobe/xe10t/xe10t_decode.py XE10T.TXT --emit-expect XE10T-XE10.expect
python3 tools/hwprobe/xe10t/xe10t_decode.py XE10T.TXT --binary XE10T.COM
python3 tools/hwprobe/xe10t/xe10t_decode.py --selftest
```

It never parses RTL; benches cite the `.expect` file (`name value unit source=<capture>:<line>
method=<...>`). Exit 0 = clean, 1 = an integrity or trust flag (truncation, a bad checksum, a
control mismatch, a failed restore, a watchdog, CAL FAIL, a failed `/SELFTEST` check), 2 = usage
or a refused comparison.

The XE10L/M/N sections with an analyser print their answers under the section: `/GDCRUN` (each
arc against NP2kai's `arc_s`, the masked WDAT and line words, CSRR byte 2 after the EAD walks with
the EAD-width verdict, the GCH rows' word counts per plane), `/PEGCR` (the block's read-back per
write and mode, the 0xF00000 gate per 0xE0102 value), `/KBDK` (each command's answer bytes and
status, TxRDY's return, the first-byte latency and the gap between answer bytes), `/DMAK` (the
port reads, the 0x29 mode's wrap or carry, the CPU loop's slowdown while the count moves against
the same loop while it stands, and that hook loop's own cost against the idle loop) and `/MPU2` (the clock-to-host interval
per row, the bytes' DRR waits, each `DITH` row's phase against the first).
