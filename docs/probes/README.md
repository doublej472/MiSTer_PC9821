# Machine probe captures

Raw output from a real NEC PC-9821Xe10, the primary evidence the benches assert. Use this page to find
the capture for a subject and the limits on its numbers.

- Captures are byte for byte what the probe printed (DOS text, CRLF). Never edit or normalise them.
- [`core/`](core/README.md) holds the same probes run on this core: evidence of what the core did, never
  of what the hardware does.
- What each probe measures, and how to run it, is in
  [`tools/hwprobe/README.md`](../../tools/hwprobe/README.md); the XE10T family's sections are in
  [`tools/hwprobe/xe10t/README.md`](../../tools/hwprobe/xe10t/README.md).
- Decode a capture with `<probe>_decode.py` in the probe's folder. Files named `XE10?-*`, and `XAUTO`,
  `XAUD`, `XPORT` and `XUNI` files whose first line starts `XE10T v`, use
  `tools/hwprobe/xe10t/xe10t_decode.py`.
- In the tables `*` and `{A,B}` stand for several files. `XAUTO*-XE10-X.TXT` is both runs of the automated
  kit: `XAUTO-` is the first, `XAUTO2-` the second.

**Contents:** [limits](#limits-that-cover-many-captures) ·
[configuration and CG RAM](#configuration-stores-setup-and-cg-ram) · [CPU](#cpu-and-cache) ·
[memory windows and DMA](#memory-windows-and-dma) · [ports](#io-ports-and-io-timing) ·
[interrupts, timers, reset](#interrupts-timers-calendar-and-reset) ·
[video memory timing](#video-memory-timing) · [GDC and raster](#gdc-raster-and-text) ·
[EGC and PEGC](#egc-and-pegc) · [input and MIDI](#keyboard-midi-game-port-serial-and-printer) ·
[floppy](#floppy) · [IDE](#ide) · [YM2608](#ym2608-on-the--86-board) ·
[-86 PCM](#-86-pcm-and-line-out) · [sessions and binaries](#sessions-and-binaries)

## Limits that cover many captures

- **`TIME.TXT`, `TRS.TXT`:** every `exc_ns` is printed at half its real value, so double it. ARTIC deltas
  are about 257 times too large, and ARTIC-bounded windows about 257 times shorter than labelled.
- **`ioprobe`, `idelat`, `gfxbenc2`:** times are absolute and need no correction, except a row whose ARTIC
  delta is 65536 ticks off its neighbours. The probe counted one low-word wrap twice there.
- **PIT and ARTIC** divide one oscillator. Their agreement is a consistency check, not an absolute reference.
- **Two-state rates:** some 24 kHz stores run at one of two rates, which can change between runs and between
  rows. They are marked below; see `todo/video/gvram-store-period.md`.
- **Dead backup battery:** in kits 1 and 2 and both XAUTO runs the calendar counted from zero at power-on.
  Absolute dates mean nothing, battery-backed CG RAM may have been lost, and in kit 1 the calendar
  interrupt (IRQ15) may not behave normally. Within one powered session the calendar ran at 1 s/s.
- **Filtered files** (`*-USERCG.TXT`): the machine's font bytes are removed. See
  [below](#what-was-removed-from-the-cg-files).
- **Port 0xF0** reads A9 in `PORTS.TXT` and 89 in the XE10T family's `port_f0=`. These agree: bit 5 is low while a
  drive answers on the first IDE connector (`pc9821_iobus`, `ide_unit0_present`).
- **Line-out recordings are not committed.** The `-decode`, `-steps`, `-ring` and `-balance` files are the
  analysis of a recording.

## Configuration stores, SETUP and CG RAM

| Capture | What it measures |
|---|---|
| `XE10CFG-XE10-CFG0.TXT` | `XE10CFG` dump after a power-on: SETUP as found |
| `XE10CFG-XE10-CFGWR.TXT` | `/WR` write and read-back of 0x31, 0x851E, 0x871E, 0x881E, 0x8B1E, 0x9A8, 0x68 and a 0xDC000 marker |
| `XE10CFG-XE10-CFG0B.TXT`, `XE10CFG-XE10-CFGRB.TXT` | the dump after `/WR`, then after the 0x534 reboot |
| `XE10CFG-XE10-P6INIT.TXT`, `XE10CFG-XE10-P6INITR.TXT` | memory switch 5 written A1, then read as 01 after the reboot (SETUP: initialise) |
| `XE10CFG-XE10-CFGS1B.TXT`, `MEMSW-XE10-P6KEPT.TXT` | after the RESET button, with SETUP memory switch = keep, GDC 5 MHz, text lines 20 |
| `XE10CFG-XE10-P6REST.TXT` | memory switch 5 put back to 01 |
| `XE10CFG-XE10-{CFGF3,CFGF1,CFGF0}.TXT` | SETUP floppy mode auto (1M), auto (640K), 640K |
| `XE10CFG-XE10-{CFGSND,CFGSNX}.TXT` | SETUP sound = used, with the -86 board fitted and removed |
| `XE10CFG-XE10-CFGEND.TXT` | every SETUP item back as found |
| `KIT1-XE10-{CFG0,CFGWR}.TXT` | the dump with the CPU line and `[0x59A]`; `/WR` with 0x68 (display off) and 0x6C |
| `XAUTO*-XE10-CFG0.TXT` | the dump at each XAUTO run's first boot |
| `LNX-XE10-BEEPSTRAP.TXT` | 0x7FDD, 0x31, 0x00BE, 0x871E and 0x8F1E with the software-DIP bank select 0x8F1F at 80 and C0 |
| `LNX-XE10-CGJIS.TXT` | port 0xA9, lines 0-15 of both halves, for 0xA3 = 00, 80, 01, 81 with 0xA1 = 21, 01, 2F, 7E |
| `MEMSW.TXT`, `MEMSW-XE10-MEMSW0.TXT` | memory switches: 0x530/0x531, the text-RAM switch cells, the CG rows the ITF reads |
| `XUNI-XE10-MEMRW.TXT` | 0x0530/0x0531 read at 23 indexes |
| `KIT1-XE10-{CG0,CGR1,CGR2,CGR3,CGSW,CGCHK}-USERCG.TXT` | CG RAM after a cold start, three RESETs, a software reboot and `/CGWR` |
| `KIT1-XE10-CGWR.TXT` | `/CGWR`: CG RAM writes |
| `KIT2-XE10-CG2-USERCG.TXT` | CG RAM with the extended rows (`CGX`) at A3 = 0x09, 0x0C and 0x58 |
| `XAUTO*-XE10-CG0-USERCG.TXT` | CG RAM at each XAUTO run's first boot |
| `XE10CG3-XE10-CG-USERCG.TXT`, `XAUTO*-XE10-{CG3A,CG3B}-USERCG.TXT` | the CG window's even page for rows 0x0A, 0x0B, 0x0D-0x0F, 0x59-0x5B, 0x5D-0x5F |

**Limits and findings**

- The CFG0 stores of the XAUTO runs match kit 1's except 0x7FD9 and 0xA46C. The configuration records at
  codes 0x2056 and 0x2156 read all zero.
- The CG record reads do not show the record the ITF validates through the 0xA4000 window:
  `todo/capture-pending/software-dip-store.md`, `todo/capture-pending/bios-setup-items.md`.
- `CFG0B` and `MEMSW0` read port 0x31 as 12 because the 0x851E round trip moved it until the reboot. That
  round trip flips bit 4 only, so the other bits' storage is untested.
- `CFGWR`'s 0x68 row writes 0C, which flip-flop 6 already holds, so it cannot show a read-back change. The
  binary that made its 0xDC000 rows has no recorded hash, and the current `/WR` has no such test.
- After the "keep" RESET, 0x31 reads 6B and 0x871E reads 9E. The step's `CFGS1`, `FDMS1` and `P6SET` files
  were not kept, so whether A1 was written before the RESET is unknown.
- 0x861E reads F7, 75 and F4 in the three floppy modes, and 0x00BE reads FB, F0 and F4.
- With sound = used the codec answers at 0x0F40-0x0F48 and 0xA460 reads 73. 0x188/0x18A read FF with the -86
  fitted or not.
- 0x0530/0x0531 is a table of 20 cells. Index 0x79 reads 10 and 0xF9 reads 1E.
- CG rows 0x5D-0x5F are mostly zero blocks, with different non-zero columns in each boot: `docs/dev/cg.md`,
  "Rows past FONT.ROM's grid". The user CG rows differ between kit 1 and the XAUTO runs.
- **XAUTO:** the backup battery was dead in both runs (the calendar reads day 00, month 00, year 00).

### What was removed from the CG files

Every `*-USERCG.TXT` file lacks the machine's font. Removed are the `CGW`, `CGP`, `CGS`, `CGXRAW`, `CGREP` and
`CGWORD` lines of codes outside the user CG (low byte not 0x56 or 0x57). In the `CG3A`, `CG3B` and
`XE10CG3-XE10` files the `CGREP` rows are as captured and the removed codes are `CGWORD`/`CGW` 2110 and 0041,
and `CGXRAW` 0010, 0110, 1F10, 2010 and 2110; a `#` line marks each gap.

Glyph rows of user cells other than the probe's own codes (0x0156, 0x0157, 0x1056, 0x2056, 0x2156) are also
removed, with a `#` line in place of each: other software had drawn them. The `CGX` checksum table is always
complete.

## CPU and cache

| Capture | What it measures |
|---|---|
| `CPUSUITE-XE10-run{1,2,3,4,5}.TXT` | z486's own test programs on the machine's CPU (reset signature 0x0432, no CPUID) |
| `CPUSUITE-XE10-triage.TXT` | 26 follow-up programs: variants of the failing ones (`tri_*`) |
| `CPUEDGE-XE10.TXT` | CPU behaviour the Intel manuals leave open, on the Am486DX4: 90 lines |
| `CPUEDGE-XE10-SEGS.TXT`, `CPUEDGE-XE10-2.TXT` | a later `CPUEDGE` binary: group S (segment edges), then the default groups |
| `XAUTO*-XE10-{K1I,K1S,K1C}.TXT` | instruction timing, string instructions, cache size and miss cost |
| `KIT1-XE10-SM.TXT`, `KIT2-XE10-SM2.TXT` | `SELFMOD`: how soon a store into the prefetch window is seen |
| `KIT2-XE10-SPEED.TXT` | Dhrystone and timing loops: the machine's reference for the core's speed |
| `XE10Z-XE10.TXT` | kit Z: SAL encoding /6, DIP and MPU ports, calendar and other edge cases |

**Limits and findings**

- **CPUSUITE:** the captures name no pack commit or CRC, and run 1 used an earlier binary (no CPU row, no
  `data=`). Read a `data=` code against the program source of its own pack. The triage pack's fork commit is
  in [`tools/hwprobe/README.md`](../../tools/hwprobe/README.md).
- **CPUSUITE harness fault:** in rows whose verdict was written with `out dx, al`, `eax=` byte 1 holds the
  program's CH. In the triage run these are `tri_div_edges`, `tri_cr3_race` and `tri_tss286_esp`. `data=` and
  the verdict are intact.
- `tri_opsweep`'s `eax=` holds the mismatch count in bits 31:24, then 0x20, with AL = FF.
- **CPUEDGE:** the machine's CR0 reads 32h (MP set) and the core's 30h. The BEGIN row, the `M-SREG-CRMOD`
  MOV r32,CR0 trials and the PF pushed after `or al, 1` differ for that reason alone. `A-RM-JMPN`'s pushed FLAGS
  hold IOPL/NT bits DOS left set. Results: `todo/capture-pending/cpuedge-core-recapture.md`,
  `todo/cpu/cpu-segment-edges.md`.
- **K1:** one clock is 10 ns; take it from NOP, because `K1I`'s ADD and MOV rows carry a 0x66 prefix and take
  two. The cache is 8 KiB with 16-byte lines. A chase hop takes 75 ns on a hit and 418 ns on a miss, so a miss
  costs about 343 ns. The store period is 98.7 ns. The 503 ns uncached hop includes uncached code fetches.
  The two runs agree within 10 %.
- **XE10Z** is recovered, see [sessions](#recovered-files). Every SDIP row reads back its as-found value.

## Memory windows and DMA

| Capture | What it measures |
|---|---|
| `WIN.TXT` | 0x461/0x463 across their range, and the first reads of the window registers |
| `KIT2-XE10-RISKY-461.TXT`, `XUNI-XE10-R461.TXT` | the 0x0461 window: write, read-back and what appears |
| `SHADOW.TXT`, `SHADOWW.TXT` | shadow RAM: the 0xF8E90 drive byte, the 0xC0000-0xD7FFF ROM area, `SOUND.ROM` at 0xCC000, the read/write rule |
| `D8BANK-XE10.TXT` | the 0xD8000 window for each 0x063C bank |
| `A20MAP-XE10.TXT` | how the A20 mask treats physical addresses |
| `EMS.TXT` | the EMS page window and 0x043F |
| `KIT2-XE10-RISKY-43F.TXT`, `KIT2-XE10-RISKY-43B.TXT` | writes to 0x043F and to 0x043B |
| `DMAROUTE-XE10.TXT`, `KIT1-XE10-DMAROUTE.TXT` | where a DMA byte lands in each memory window |
| `XAUTO*-XE10-DMAK.TXT` | DMA bank ports, wrap modes, DMA to 0xE0004, and CPU speed during DMA |
| `LNX-XE10-DMAHI.TXT` | 0x0E05-0x0E0B and 0x23 read after 0x0E09 <- 01 and 81, 0x0E05 <- FF, and 0x23 bank writes |
| `LNX-XE10-DMAMC.TXT` | the master clear (0x1B): 0x1F, 0x11, the byte flip-flop, addresses and counts, software requests |
| `LNX-XE10-DMAMC2.TXT` | 0x11 after a master clear and with the command at 00 and 40; a verify on each channel unmasked alone |
| `LNX-XE10-SYSRD.TXT` | 0x0439, the four bank ports, 0x9892 and 0x9894 as Linux leaves them |
| `LNX-XE10-D8RAM.TXT` | 0xD8000 and 0xD9FF0 read, stored and read back with 0x053D bit 4 as found and clear |
| `R10.TXT` | a general pass: snapshots plus `MODE`, `INT1B`, `WIN` and `D8` |
| `PROBE.TXT`, `T.TXT` | one small early capture, kept under both cited names |

**Limits and findings**

- 0x0461 reads back its value with bit 0 set.
- **RISKY /43F:** the machine froze at the write of 0x23, and at 0x26 when the sweep resumed. The file has no END
  line.
- **DMAROUTE:** in every window tried, the DMA byte lands where the CPU's byte lands: plain RAM, the EMS page, the
  PEGC banks, 0xB8000, the 0xE0004 bank registers, window 0 at 0x0A and 0x10, and the CG window.
- **DMAK:** 0x0E05, 0x0E07, 0x0E09 and 0x0E0B read 70, and the bank ports read their low nibble. Channel 2 wraps
  inside 64 KiB with 0x29 mode 0 or 2, and carries with mode 1 or 3. `PORTS` is read after the probe's own DMA,
  so it is not the as-found state.
- **DMAK `E0004`** cannot tell a dropped DMA from a write to the plane: digital mode reads FF either way.
- **DMAK `STALL`:** the moving passes are about 12 % slower than the same row's still passes. The idle row is no
  control, because the DMA row adds port I/O to each pass.

## I/O ports and I/O timing

| Capture | What it measures |
|---|---|
| `PORTS.TXT` | the port sweep, the 0xA4000 CG window across the text-RAM boundary, the software-DIP ports |
| `RDBACK.TXT`, `KIT13-XE10-RDBACK.TXT` | write, read back, restore: each port's read-back value |
| `KIT2-XE10-RISKY-989.TXT` | write and read-back of port 0x989 |
| `LNX-XE10-{P63F,P43B}.TXT` | each bit of 0x063F and 0x043B polled for a change from its usual value for 131 ms |
| `XPORT-XE10-{XP45F,XP63E,XPIDE,XPMB,XPCB}.TXT` | ports the core did not decode, read as found |
| `XPORT-XE10-{XPMBS,XPCBS}.TXT` | index sweeps of 0x0411/0x0413 and 0x0B00/0x0B02 |
| `XPORT-XE10-decode.txt` | the decoded XPORT session |
| `XUNI-XE10-{XPIDE,XPBANK,XPMBPH}.TXT` | repeats: 0x00F1, 0x0430/0x0435 against the IDE bank, and 0x0413's sequence |
| `IO.TXT` | access cost for each class of I/O port, each with a paired control row |
| `XAUTO*-XE10-IOK.TXT` | I/O cost at 8, 16 and 32 bits, misaligned and `rep ins`; memory-window reads; code run from GVRAM |
| `XE10T-XE10.TXT` | the full XE10T run: CPU, video memory, I/O, IRQ, sound, IDE and BIOS timing |
| `XE10T-XE10-run1-partial.TXT` | an earlier full run, complete through TEXT |
| `XE10T-XE10-AUDIT.TXT`, `KIT2-XE10-AUDIT2.TXT` | word and dword IN against byte reads, their side effects, open ports, IRQ0 and calendar requests |
| `KIT1-XE10-W4A0.TXT` | byte and word reads of 0x4A0; they did not freeze the machine |
| `TIME.TXT`, `TRS.TXT` | early timing ladder and calendar stream; read the limits first |

**Limits and findings**

- **PORTS:** its snapshot comes from a different `probe2` build than `GDC.TXT`, `ATA.TXT` and `VRAM.TXT`. The binary
  and what ran before it in that boot are not recorded, and its RESTORE line covers its own run only.
- **XPORT:** 0x045F reads 6F and 0x063E reads FE. 0x0430 reads 40 and 0x0435 reads 00 at either IDE bank. 0x00F0
  reads 89 before and after 0x00F1 writes.
- 0x0411 reads back its index, 63 as found. 0x0413 index 00 repeats 13 53 93 D3, and any 0x0411 write restarts it;
  21 of 255 indexes read other than FF.
- 0x0B00 reads back its index word, 0069 as found. 0x0B02 index 69h reads FD; 19 of 256 indexes read other than FF.
  The decode file's `VSYNC-PIT-INVALID` flag is the decoder's known CAL note.
- **IO.TXT** is `ioprobe` as of commit 97a74b8bf; the current source is a different probe. The base control does
  not cancel the loop shell: each result carries about 2 (read) or 4 (write) extra 486 clocks. See also
  `todo/capture-pending/xe10-io-timing-egc.md`.
- **IOK window reads:** 0xC0000 and 0xD0000 747 ns, 0xCC000 744, the CG window 814, 0xA5000 and digital-mode
  0xE0000 429 (stores 362), 0xD8000 210. The 57-65 ns at 0xE8000 and 0xF8000 are cache hits: those windows are
  cacheable, and this is no bus cost.
- **IOK code in GVRAM** runs about 10 (`K7_A8`) to 31 (`K7L_A8`) times slower than in RAM, or about 18 and 37 net
  of the control.
- **XE10T CAL:** the VSYNC row's `pit=` is not a measurement; use `art=` and `edges=`. The PIT:ARTIC ratio is in
  the `CAL PITWIN` rows.
- **XE10T `CHASE64` in v1 binaries** (`XE10T-XE10.TXT`) times one load that hits the cache. The v2 row chases
  64 KiB: 321.1 ns a load on the Xe10, 210.2 on the core (`KIT13-XE10-KCPU.TXT:71`,
  `core/KIT13-CORE-9511e55a0-s3-KCPU.TXT:71`).
- **XE10T run 1** hung at the 0x4A0/0x4A1 alternation, a row since removed.
- **AUDIT:** `RESTORE AUDIT P128_TICK ... FAIL` is not a fault. Reading 0x128 clears the tick bit 4 found set.
- **TRS:** the `/TIMEREF` window was about 8 ms, not 2 s, so its "did NOT move" verdict says nothing about the
  calendar. Use the calendar bit-stream and TIMESET read-back rows.
- **TIME:** the ladder's ns are not comparable between runs. The duty sentence after its raster row is help text
  quoting `GDC.TXT`, not a measurement.

## Interrupts, timers, calendar and reset

| Capture | What it measures |
|---|---|
| `IRQWD.TXT` | whether a masked 8259 request is withdrawn or held after the device is acknowledged |
| `XAUTO*-XE10-PICROT.TXT` | OCW2 80h and the master 8259's priority pointer |
| `XAUTO*-XE10-IRQS.TXT` | interrupt latency (IRQ2, 12, 15) and PIT reprogramming |
| `PITPH.TXT`, `PIT-fixed.TXT` | `probe2 /PIT`: the first attempt rejected itself; the second has the phase fixed |
| `KIT1-XE10-PIT.TXT` | `probe2 /PIT` in kit 1 |
| `VSYNC.TXT` | how long the VSYNC interrupt is held |
| `XAUTO*-XE10-CALSET.TXT` | calendar set and restore: skipped, the calendar was invalid |
| `LNX-XE10-CAL40.TXT` | a 40-bit TIME SET after 48-bit sets with top bytes 00, 01, 10, 98, 99; 1-bit sets after BASE |
| `LNX-XE10-CALSET.TXT` | the calendar set to the host's time after CAL40 |
| `RBOOT-XE10.TXT` | 0x063C, 0x1E8E and 0xF8E90 before and after the 0x534 software reboot |
| `KIT2-XE10-RSTDTR.TXT` | IDTR, GDTR, EDX and CR0 after the CPU-only reset |
| `XAUTO*-XE10-RSTV.TXT` | 20 CPU-only resets across a frame: does the raster keep running |
| `D3-XE10-PICP.TXT`, `D3-XE10-PIR1.TXT` to `PIR5` | the master 8259's poll, special mask, AEOI, ICW1 ISR clear and LTIM (`PICROT2`) |
| `D3-XE10-CALH.TXT` | the calendar's DATA OUT in REGISTER HOLD against a TIME SET |
| `D3-XE10-MOUI.TXT` | IRQ13 from the bus mouse: rate, level and phase, and a 0x7FD9 read |
| `D3C-XE10-LTA.TXT` | the reworked `/LATEA` on the CDU76E-NE: A1, A1 and EC busy times, `/LATEW` and the slave IRR after a withdraw |
| `D3-XE10-{LTK,LTI,LTO}.TXT` | the late-acknowledge window: `/LATEW` at large K, the IRR after a withdraw, OPNA timer A |
| `D4-XE10-{LTX,LTY,LTP}.TXT` | IR4 after a withdraw to K = 2048: OPNA timer A with an INTA, the slave and master IRR and the YM2608 flag without one, the 86-PCM acknowledge |

**Limits and findings**

- **PICROT:** OCW2 80h with a level in service leaves the priority pointer alone: IR0 first, 3 of 3.
- **PIT-fixed:** only the byte-phase rows (lines 146-148) are results. The divisor scan read a mode-0 wrap, and the
  run skipped experiments 2-4 and ended `RUN FAILED`. It holds no PIT:ARTIC ratio.
- **IRQWD:** "The PIT was never reprogrammed" is untrue. The IRQ0 section wrote mode 3, then restored the mode with
  the latched live count. PITCH0's "before" state is therefore the probe's own.
- **RSTV:** the reset returns in 6-8 ARTIC ticks and leaves the raster running: phase, return and first VSYNC add
  up to 5450-5453 ticks. The runs agree within 2 ticks.
- **RBOOT:** the machine came back to DOS by itself.
- **D3 PIC:** a poll answers 80 plus the level and acknowledges it, 07 with nothing pending; ICW1 clears the ISR;
  LTIM gives level-triggered requests (PIR5 `LT`, a storm).
- **D3 MOUI:** IRQ13 is a level that dips for 2 ARTIC ticks at each tick of a free-running timer.
- **D3 LTI/LTO:** the slave IRR keeps a withdrawn IDE request for under 96 nops (about 1 us) while 0x0433 reads it low, and
  OPNA timer A's IRQ12 is held the same way.

## Video memory timing

| Capture | What it measures |
|---|---|
| `GFXB.TXT` | plain fill and read bandwidth over three 32 KiB spans |
| `GFX2.TXT`, `GFX2-rerun.TXT` | time per GVRAM drawing operation: GRCG RMW, plane writes, copies |
| `XE10V-XE10-{MISAL1,MISAL2,SELF}.TXT` | GVRAM stores at every dword offset in GRCG RMW, TDW and plain modes |
| `XE10W-XE10-{MIS2RUN1,MIS2RUN2,SELF}.TXT`, `XE10W-XE10-KIT3-MIS2.TXT` | loads, stores and string moves at every offset: RAM, GVRAM, TCR, text RAM, PEGC, odd ports |
| `XE10X-XE10-{RDLAT1,RDLAT2,SELF}.TXT`, `XE10X-XE10-KIT3-RDLAT.TXT` | GVRAM, TCR, text and PEGC loads with 0-64 nops between, in three display modes |
| `XE10Y-XE10-{PKAB_AB,PKAB_D,PKAB_N}.TXT` | the PEGC packed store's two rates, against drain and cache-off controls |
| `XE10Y-XE10-{CELLS,REP}.TXT`, `XAUTO*-XE10-CELLS3.TXT` | the remaining cells of the store and load table, and repeatability |
| `XE10Y-XE10-{APER,RUN3-APER2}.TXT` | the PEGC linear aperture at 0xF00000 |
| `WIPE-rerun.TXT`, `WIPE-XE10-RWIPEKIT-{S01,S11}.TXT`, `KIT13-XE10-WIPE.TXT` | a game's GRCG wipe step replayed by `probe2 /WIPE` |
| `RWIPE-XE10.TXT` | the real game program's 99 wipe steps, stamped in nine arms |

In these files `_O`, `_A` and `_V` mean graphics display stopped, on its active lines, and in its vertical blank.

**Limits and findings**

- **GFXB:** the `TRAM(A0000)` and `ATTR(A2000)` rows cross text, attributes, the CG window and, from A2000, GVRAM.
  They are mixed spans, not window rates.
- **MISAL:** the GRCG rows repeat within about 2 %. The plain two-word rows (W1, D0, odd-DI strings) have two
  states: about 200 or 282 ns a store, 228 or 322 on the active lines.
- **MISAL2** repeats within 1.1 % and **RDLAT** within 1.6 %.
- **PKAB:** the packed store takes 145 or 180-183 ns, and can change within one sweep. `/MISAL2`'s sequence reads 145
  and `/RDLAT`'s 182. Neither the cache nor cached reads explain it. The write buffer is untested, because the
  window's own port reads empty it first. PKAB prints a STATE line, with register reads, before every row, so its
  sequences are not exact copies of the other two.
- **APER** does not answer the aperture: its rows set 0x043B bit 2, which puts plain RAM at 0xF00000. **APER2**
  does: 0xF00000 is the packed bank 0. Loads take 731.2 ns (active) and 591.3 ns (blank) at 24 kHz with 256
  colours, and 657.3 and 544.4 at 640x480. Stores take 98-127 ns per word.
- **0x043B restore** rows that read F3 for FB show the unstable bit 3, `todo/capture-pending/port-043b-bit3.md`.
- **CELLS:** 0xB8000 is no plane with 256 colours on. `XCWM_48V` reads 229 ns in all six CELLS3 passes but 139 in
  `XE10Y-XE10-CELLS.TXT`. CELLS3 repeats within 2.1 %, REP within 3 %.
- `XAUTO-XE10-CELLS3.TXT` has one sector overwritten by a directory sector, so its section checksum is bad:
  `todo/storage/xe10n-idek.md`.
- **WIPE-rerun:** the W3 `disp-blank` arm is void, because its 0x68 write left the display on. `007C=FF -> FF` is
  no proof of a restore: the port is write-only, and the program exits with the GRCG on and every plane disabled.
- **KIT13 WIPE** (`KIT13-XE10-WIPE.TXT` and `core/KIT13-CORE-9511e55a0-s3-WIPE.TXT`, one binary, `wipe_decode.py`):
  W3 stops the graphics GDC through the BIOS. The display costs 219.0 us a step (+7.1 %) on the Xe10 and 226.4
  (+8.3 %) on the core. W4C: an IRQ2 delivery costs less than the IF=0 spread on the Xe10; no delivery fell inside
  a core step. W6's calls are single samples, so each depends on the VSYNC phase it starts in.
- **WIPE ALU rate:** W1 `MIX=alu` reads 29001 ticks in the kit and 25780 in `WIPE-rerun.TXT`, while `MIX=rowbody`
  agrees within 2. The ALU rate is not a repeatable constant. No capture records the binary's hash.
- **RWIPE:** the kit's `/WIPE` steps ran first, so the logo arms start with the GRCG on until the program writes
  0x7C. The core runs share that state. There are no OP.COM (`/P`) rows.

## GDC, raster and text

| Capture | What it measures |
|---|---|
| `GDC.TXT`, `KIT1-XE10-{GDC1,GDC2,GDC3}.TXT` | GDC status histograms and register reads |
| `VRAM.TXT`, `VRAM2.TXT` | VRAM and CG-window reads, two runs |
| `FLIP.TXT` | when a write to 0xA4 changes the displayed page |
| `CRT31K.TXT` | the 31 kHz frame rate, with 24 kHz rows as calibration |
| `XAUTO*-XE10-CRT24K.TXT` | the 24 kHz frame rate against the ARTIC and the PIT |
| `XAUTO*-XE10-RAST2.TXT` | frame rates, GDC status run lengths, and the toggling of status bit 0 |
| `XE10T-XE10-RASTER.TXT` | palette writes at fixed lines: the timing only, the picture is not committed |
| `XAUTO*-XE10-GDCM.TXT`, `XUNI-XE10-GDCM.TXT` | LPEN, TCR plane subsets, 0xA8 read-back, command timing |
| `XAUTO*-XE10-GDCRUN.TXT` | 32 arcs, masked writes, the EAD's width, and characters with the GRCG turned off mid-way |
| `KIT1-XE10-GDCFIG.BIN` | a `GVDUMP` of the GDCFIG picture: lines, arcs, fills, characters |
| [`gdc-conformance/`](gdc-conformance/README.md) | the GDC conformance suite at 2.5 MHz, on the Xe10 and the core |
| `KIT1-XE10-TXTMODE.TXT`, `KIT2-XE10-TXTMODE.TXT` | logs of the text row-geometry states; the films are not committed |
| `KIT2-XE10-P6C.TXT` | log of `XE10CFG /6C`, a filmed step |
| `KTDEMO-XE10.jpg` | photograph of a text-mode demo: the reference for a CRTC attribute case |
| `LNX-XE10-GDCWCMD.TXT` | RDAT between a WDAT mode select and FIGD: the mode the next line draws in |
| `LNX-XE10-GDCGRCG.TXT` | GRCG TDW and RMW, with plane enables, on a 4-dot GDC line in each mode, and on CPU byte stores |
| `LNX-XE10-GDCPITCH.TXT` | a 2-dot vertical FIGD line at PITCH 0x50, DGD 0 and 1, at 2.5 and 5 MHz |
| `LNX-XE10-GDCGC.TXT` | FIGD and GCHRD areas with D1, D2 and DM outside the datasheet forms, FIGD with GC alone, a draw after a bare SYNC |
| `LNX-XE10-GDCRAW.TXT` | the `RAW_*` rows of the conformance suite's GDCDRAW (rectangles and arcs from raw D, D2, D1, DM), and two arcs with D1 = -1, D2 = 2D |
| `LNX-XE10-{CONF5_GDCADDR,CONF5_GDPIT}.TXT` | the suite's GDCADDR and GDPIT rows at a 5 MHz GDC clock: every case equals the 2.5 MHz capture |
| `LNX-XE10-RGBDAC.TXT`, `-decode.txt` | the analog output's level per 4-bit palette step on each gun, and digital and text white, from grabs (not committed) |

**Limits and findings**

- **`FLIP.TXT` may not be from an Xe10.** The file names no machine. `tb_pc9821_gdc_text` and
  `todo/video/display-latch-frame.md` attribute it to a 33 MHz PC-9821Xe, the commit that added it to the Xe10.
  Do not use it alone as Xe10 evidence. The screen showed white above blue, so the flip applies at the write.
- **GDC1-GDC3:** each histogram counter starts at a stale 0x003B0000, which a never-set bit's count shows. The
  `PORT 0060=` label prints the selector index, not a port read.
- **CRT24K:** 56.4191 Hz, 326698 ticks per 60 frames. That is -71.9 ppm from a 21 052 600 Hz nominal and -73.4 ppm
  from 400/19 MHz, but the offset cannot be told from the counters' own oscillator.
- **RAST2:** the text GDC's status bit 0 toggles once per IN 0x60. A second IN 0x60 between the reads makes it
  constant. GDC writes do not toggle it (`GDCM`). 0x9A0 index 0x0A reads 01 in the 640x480 256-colour mode and
  00 in 31 kHz 640x400.
- **GDCRUN:** all 32 arcs match NP2kai's `arc_s`. The EAD is 20 bits with bit 19 visible.
- **GDCRUN and the GRCG:** the GRCG route is taken per write. The DRAWING bit can read clear while a character is
  still being drawn, so one idle read means neither "not started" nor "done".
- **GDCWCMD:** RDAT sets the drawing mode: after WDAT SET (2B), RDAT A2 makes the next line CLEAR, with DC 0 (no
  data) and DC 1; after 2A, RDAT A3 makes it SET. RDAT's data bytes are printed but not checked.
- **GDCGRCG:** under RMW each drawn dot takes its plane's tile bit and a disabled plane is left alone; CLEAR under
  RMW paints nothing; under TDW every mode writes the whole tile word.
- **GDCPITCH:** at 5 MHz (0x9A0 index 9 reads 03) the y step is still PITCH, and DGD halves it, as at 2.5 MHz
  (CSRR `c0 40` with DGD 0, `70 40` with DGD 1).
- **RGBDAC:** each step n reads 17n scaled to the path's full scale (251) within one code, on every gun; digital
  and text white read analog 15. The 256-colour path is not in the row.

## EGC and PEGC

| Capture | What it measures |
|---|---|
| `EGCP.TXT` | EGC fill, ROP and copy time with 1-4 planes enabled |
| `XAUTO*-XE10-EGC.TXT` | EGC access cost again |
| `XAUTO*-XE10-GVST.TXT`, `XAUTO2-XE10-{GVSTS,GVSTS2}.TXT` | GVRAM and EGC stores, and the EGC pattern register; `GVSTS` seeds it, `GVST` follows a reboot |
| [`egc-conformance/`](egc-conformance/README.md) | the EGC conformance suite, on the Xe10 and the core |
| `PEGC.TXT` | PEGC registers read once while a 256-colour game ran |
| `PEGCRD-XE10.TXT`, `KIT1-XE10-PEGCRD.TXT` | 256-colour palette read-back; the kit-1 file adds the `ALIAS16` rows |
| `XAUTO*-XE10-PEGCR.TXT` | the 0xE0100-0xE019F registers and the 0xF00000 gate |
| `LNX-XE10-SHRA2R.TXT` | XE15D `/SHRA2` rows NONE, W4AC5 and W4AE replayed under Linux: the runner's check against the DOS kit |
| `LNX-XE10-EGC4AE.TXT` | the length's high byte changed by one word OUT 0x4AE (W) or by byte OUTs 0x4AE, 0x4AF (B), then eight CPU word stores |
| `LNX-XE10-SFTCPU.TXT` | 0x4AC written after 0x4AE and before a CPU-fed run's first store; 0x4AC 0000 alone after a run |
| `LNX-XE10-SHRA3.TXT` | the Brah draw-back copy (ope 29F0, MOVSW) with the shift written before or after 0x4AE: rows C8, A8, A5, AS8, E8 |
| `LNX-XE10-EGCRD.TXT` | four word loads from 0x0E00 under ope 2000-0000 with shift 00, 08, 80, 1000 and read plane 0 or 1 |
| `LNX-XE10-EGCBYTE.TXT` | sixteen byte stores at sft 0070 from 0x0E80 and 0x0E81, 4AE 0007-001F, with and without a word first |
| `LNX-XE10-EGCPPRS.TXT` | the pattern after each of twenty 0x4AA writes under selector 00, with ope 0000, byte and 4A4 variants |

**Limits and findings**

- **EGC cost** does not depend on the number of planes: writes about 0.7 ns net, same-page read and write about
  677 ns net. Plane stores take 168 ns, a compare read 698, read and write 909, a register write 337.
- **GVST pattern rows:** a byte store or compare read at 0x0F0B under the load selector loads the whole word; a
  normal read loads only the selected plane. The seed survives a software reboot.
- **GVST plane E is unmeasured:** the rows run in 8-colour mode, where 0xE0000 is not GVRAM, so plane E and
  pattern plane 3 read FF.
- **EGC `G11`** takes the foreground colour for word data. The dword store `GD_24A` has two states: 228, 321 and
  230 ns in the second run's three files.
- The first XAUTO run's `GVST` holds only the store and EGC G rows.
- **PEGC.TXT** shows neither the bank-register addresses, nor a round trip, nor who wrote the value. Use the P4
  case of `DMAROUTE-XE10.TXT` for the round trip and masking.
- **PEGCR:** 0xE0100-0xE019F reads FF in 8-colour mode and 00 in 16- and 256-colour modes. 0xE0102 returns bit 0
  only, and that bit alone opens the 0xF00000 aperture. The rest of the block keeps nothing.
- **SHRA2R** stores every byte of the DOS kit's c16=1 rows (`KIT15-XE10-SHRA2.TXT:45-51`).
- **EGC4AE, SFTCPU, SHRA3:** a 0x4AC write after 0x4AE and before the first unit re-arms with the new shift, for
  srcbit and dstbit; a word OUT 0x4AE takes all sixteen length bits; byte OUT 0x4AE 3F then 0x4AF 01 gives a 64-dot
  run, so the 0x4AF byte re-arms nothing (row B breaks at 0x0F08 with `1a a5`).
- **SHRA3's MOVSW lines** print the word each EGC read returned to the CPU. It differed between two runs with the
  same dumps; the stores under ope 29F0 do not use it.

## Keyboard, MIDI, game port, serial and printer

| Capture | What it measures |
|---|---|
| `XAUTO*-XE10-KBDK.TXT` | keyboard command answers and timing; serial and printer ports as found |
| `XUNI-XE10-KBDR.TXT` | keyboard repeat: inconclusive, the answers were erratic |
| `MPUTEST-XE10.TXT`, `MPUTEST-XE10-BYTES.TXT` | the MIDI card: `/RAW` and `/BYTES` |
| `XAUTO*-XE10-MPU2.TXT` | MIDI card timing: clock-to-host, SysEx writes, waits |
| `JOY.TXT` | the sound board's game port (0x188/0x18A) and its work area |
| `D3-XE10-KBDI.TXT` | eight unread 0x9F answers (one byte comes back, no OE) and IRQ1 with one byte unread |
| `D3-XE10-MPUU.TXT` | `MPUTEST /IRQU`: no MIDI card was fitted (`NOTFOUND`) |

**Limits and findings**

- **The MIDI card is an MPU-PC98**, not the MPU-PC98II the core models. MPUTEST drove an SC-88 Pro; no MIDI wire
  capture exists.
- **KBDK:** after a 0x41 command TxRDY returns 80-159 PIT counts later. The first answer comes after 1.89-2.01 ms,
  the next ones 750-781 us apart. 0x95, 0x96, 0x9E and 0xA0 answer FC; 0x9C FA; 0x99 FA FB; 0x9F FA A0 80; 0x9D
  then 60 FA 04.
- **KBDK `PRN`:** with no printer, 0x42 reads 94 after each of seven DC1 writes, so no write sets BUSY.
- **MPU2:** clock-to-host is 9.956 ms at tempo 100, timebase 120, and inverse in both. The 234 us per SysEx byte is
  the host's write pace, not the card's MIDI rate. DRR waits are 67 or 140 us.
- **MPU2 `DITH`:** the rotation carries over from the row before. It is not a function of the idle time.

## Floppy

| Capture | What it measures |
|---|---|
| `FDMODE-XE10.TXT`, `KIT1-XE10-FDMODE.TXT` | interface ports, PIC masks, BIOS disk bytes and SENSE, with the drives empty |
| `KIT1-XE10-FDMODE1.TXT` | the same with a floppy in drive 1 |
| `FDMODE-XE10-{FDM0,FDMRB}.TXT` | the same before and after a software reboot, a disk in the 1 MB drive |
| `FDMODE-XE10-{FDMF3,FDMF1,FDMF0}.TXT` | SETUP floppy mode auto (1M), auto (640K), 640K |
| `FDMODE-XE10-{FDMSND,FDMSNX,FDMEND}.TXT` | beside the `CFGSND`, `CFGSNX` and `CFGEND` dumps |
| `KIT2-XE10-FD0.TXT` | BIOS floppy bytes after a cold start, drives empty, and the 0x94 VFO corner |
| `XAUTO*-XE10-FDPORT.TXT` | port reads and the ready interrupt after motor-on |
| `XE10T-XE10-FDC.TXT` | the XE10T floppy section on DA/UA 91 |
| `XE10T-XE10-{FDC2A,FDC2B,FDC2C}.TXT` | controller answers: floppy in drive 1, both empty, floppy in drive 2 |
| `XE10FD-XE10-{F2A,FDW,FDC,F2B,FC26}.TXT` | `XE10FD.COM`'s rows: `/FDC2` and `/FDC` on the scratch disk with drive 2 empty (`F2A`, `FDC`) and on a 26 x 256 disk in drive 2 (`F2B`, `FC26`); `/FDW` on the scratch disk; `FDWPREP`, `RESULT`, `STATUS` are the batch's logs |
| `XUNI-XE10-FDC2M.TXT` | the 640K mode: inconclusive, no command completed |
| `XAUTO*-XE10-FDW.TXT` | the controller's write side: format, write, deleted data |
| `KIT1-XE10-{FDW,FDWV}.TXT`, `XAUTO2-XE10-FDWPREP.TXT`, `XUNI-XE10-BPPREP.TXT` | `FDWRITE` logs: format, write and verify through the BIOS |

**Limits and findings**

- **FDMODE-XE10:** 0x00BE and 0x00BF read FF. `FDM0`'s SENSE differs from it because a disk was in the drive.
- **FDPORT:** with 0x00BE bit 2 set, motor-on raises IR11 29 and 164 ARTIC ticks after 0x94 <- 08 (95-534 us). With
  bit 2 clear there is none. The probe's v1, used here, can miss the request: `todo/storage/fdc-ready-insert.md`.
- **FDW:** FORMAT TRACK with N 3, SC 8 takes the whole 32-byte ID list. It answers C = the cylinder, H = R = 08 and
  N = 03 about two turns later. In the `RECALMSR` and `SEEKMSR` rows, `sis=` prints PCN then ST0, the reverse of
  the other rows.
- **XE10FD:** `NOIDRID76` (an MFM READ ID on a track formatted in FM) gets no answer within the probe's 3 s. The
  controller then refuses the command bytes of `NOIDRD76` and `FMRID76` (`end=C`, `sec_ncom.inc` `nx_end`). The
  disk's earlier format shows in `NOIDRID76A`.
- The first XAUTO run's `FDW` agrees in every result byte, and within 1 % in timing except `XR_R1 k=2`.

## IDE

| Capture | What it measures |
|---|---|
| `ATA.TXT` | the ATA task file as found |
| `IDE.TXT`, `KIT1-XE10-IDEPROBE.TXT` | the full `ideprobe` run: bank select, task file, IDENTIFY, DIAG, the interrupt |
| `KIT1-XE10-IDE1.TXT`, `KIT2-XE10-IDE2.TXT` | IDE bank and interface registers, read back after writes |
| `XAUTO*-XE10-IDE640.TXT` | 0x0640, 0x0641, 0x064E and 0x064C for each bank and device |
| `IDELAT-clean.TXT`, `IDELAT.TXT` | read latency, per-sector PIO and throughput; use the clean run |
| `XAUTO-XE10-IDEK.TXT` | a command written while another runs, device 1, SET MULTIPLE, data-port widths |
| `XAUTO2-XE10-IDEKI.TXT`, `XUNI-XE10-IDEKI.TXT` | status and INTRQ for each command; the XUNI file adds EXECUTE DEVICE DIAGNOSTIC |
| `XE10Y-XE10-{K3M,K3M2,RUN3-KATA}.TXT` | IDENTIFY and IDENTIFY PACKET on the CF card, with other kit-3 rows |
| `XE10Y-XE10-{SELF,RUN3-SELF3}.TXT` | self-tests; `SELF3` loading shows the card works after KATA |
| `XE10T-XE10-CD.TXT` | the CD section: a faulty drive, only the failures hold |
| `D3-XE10-LTA.TXT` | `XE16P /LATEA` on the CDU76E-NE: hung in LAW_K2; the first IDENTIFY PACKET after a reset holds BSY about 2 s |
| `D3C-XE10-LTA.TXT` | the reworked row: IDENTIFY PACKET 13.4 and 3.9 ms, IDENTIFY DEVICE (aborted) 2.09 s |

**Limits and findings**

- **ATA.TXT** lines 163-228 (IDENTIFY and the LBA 0 READ) read the floating bank 0. They are not drive data.
- **IDE.TXT:** the IRQ9 vector `0000:0000` (line 346) and `count = 0` (line 349) are probe faults.
  `KIT1-XE10-IDEPROBE.TXT:98` reads the vector as D800:19BC.
- **CD:** every command after `READ10COLD` is timed from a stale start, and `PLAYING art=` copies it. Each `TIMEOUT
  ... elapsed=` is the last drain wait's. `PLAYING audio=00` is a stale buffer byte.
- **IDE640:** 0x0641 reads FF on every row. 0x0640 reads 06 on bank 0, and on bank 1 A0, or 0E with device 1.
- **IDEK:** one sector of the file is damaged. `ID` to `UNIT1`, `ABT_E4` and the `MULT` rows are whole:
  `todo/storage/xe10n-idek.md`.
- **IDEK commands:** one written during a busy READ SECTORS replaces that read. That `C2B_EC` and `C2D_EC` returned the
  IDENTIFY page is inferred from block count and timing. SET MULTIPLE 2-255 aborts with status 0x51, error 0x04.
- **IDEKI:** status reads 0xD0 while busy. A read one LBA past the end gives 0x51, error 0x10, with INTRQ. SET
  FEATURES AA aborts with 0x51, error 0x04. With the absent device 1 selected, status reads 0x00, 0x0642 reads
  0x0E and no INTRQ rises. EXECUTE DEVICE DIAGNOSTIC raises INTRQ.
- **K3M and KATA:** IDENTIFY DEVICE leaves Sector Count 00 at DRQ and FF after the block. IDENTIFY PACKET aborts with
  status 51, error 04 and Sector Count/Number 01/01.
- **K3M and KATA, the geometry:** after IDENTIFY PACKET the card falls back to 16 heads x 63 sectors, while the
  BIOS uses 8 heads x 17 sectors. DOS then writes to the wrong sectors, which froze kit 3's first image. INITIALIZE DEVICE PARAMETERS with words
  55/56 restores it.
- **K3M, other rows:** a one-byte PIT write zeroes the other byte. IDIV B0F8h/1Eh gives AX = F880. 0xE0000 is a
  plane in 16-colour mode. The GDC blank is 0.24 of a line and rises at the VSYNC fall.

## YM2608 on the -86 board

| Capture | What it measures |
|---|---|
| `OPNA.TXT`, `KIT1-XE10-OPNA.TXT` | register read-back; the kit-1 binary adds `STATUS3` |
| `XE10T-XE10-OPNA2.TXT` | which sources raise the interrupt, and flag timing |
| `KIT2-XE10-OPNA4.TXT`, `XAUTO*-XE10-OPNA4.TXT` | timer start-to-flag after bursts of writes; the read map |
| `XAUTO*-XE10-OPNK.TXT` | status and read-back, ADPCM-B memory access, timers, the write queue |
| `XAUTO2-XE10-{OPNIRQ1,OPNIRQ2}.TXT` | what drives the board's IRQ12 line, two boots |
| `XAUTO*-XE10-OPNAXG.TXT`, `XAUTO2-XE10-OPNAXG2.TXT` | IRQ12 count during an ADPCM-B memory write, against register 0x29 |
| `YM29-XE10.TXT`, `YM29B-XE10.TXT`, `KIT1-XE10-YM29.TXT` | does register 0x29 gate the timer interrupts; v1 and v2 do not answer it |
| `XE10T-XE10-{OPNA3,OPNA3-LISTEN}.TXT` | BUSY after a rhythm level write, and back-to-back writes |
| `XE10T-XE10-{OPNA3-SWEEP,OPNA3-SWEEP2}.TXT` | the gap between two level writes, by ear: invalid as a gap measurement |
| `XAUTO*-XE10-SWEEP.TXT`, `XAUTO2-XE10-{SWEEPN.TXT,SWEEPN-decode.txt}` | the same gap with the BUSY wait, and without it |
| `LNX-XE10-SND-DACADC.TXT`, `-decode.txt` | 0x18C after writes to 0x10E and 0x10F, and the two read back through 0x18E |
| `LNX-XE10-YM18AE.TXT` | 0x18A/0x18E read twice after select and data, selects 30, 22, B4, both banks, 0xA460 bit 0 clear and set |
| `RHYEN-XE10.TXT`, `RHYEN-steps-XE10.txt` | what closing 0xA460 bit 0 does to the rhythm, 0xB4 and 0x29 |
| `ADPCMB-XE10.TXT`, `ADPCMB-steps-XE10.txt` | FM channel 4 and the LFO with the extension closed |
| `ADPCMB2-XE10.TXT`, `ADPCMB2-steps-XE10.txt` | the CPU-fed ADPCM-B: the BRDY rule, paced feeds, level |
| `XAUTO*-XE10-{AUDADB.TXT,AUDADB-decode.txt}` | what a starved ADPCM-B plays |
| `XAUTO*-XE10-{AUDENV.TXT,AUDENV-decode.txt,AUDENV-ssgsteps.txt}` | FM envelopes, the LFO, SSG envelope steps, rhythm |

**Limits and findings**

- **YM29, YM29B:** their `NO-GATE` verdicts do not measure the gate. The extension was closed, and a closed 0x29
  write is dropped. Data reads of 0x0E, 0x0F and 0x29 return FF in v1.
- **OPNIRQ:** 0x29 bit 0 gates timer A as a level. A closed 0x29 write is dropped. Timer A's flag holds the line
  after 0x27 <- 00, and an idle ADPCM-B's BRDY holds it through the extension's close.
- **OPNAXG:** row 1F is not an ADPCM count, because timers left running by the boot are gated in. Rows 08 and 1F
  each include one request latched while masked. With the timers stopped first (`KIT14-XE10-OPNAXT.TXT`) rows 08,
  1C and 1F count the same 200 ADPCM requests as the core.
- **OPNA4:** no delay from a burst is visible; the rows' spreads overlap the control's, and the control itself
  exceeds the decoder's idle bound. With the extension open a data read of 0x29 returns the select, 29. 0x188
  bits 6:2 keep the last data byte read from the chip.
- **OPNK:** with the ADPCM-B idle, BRDY returns by the second read after 0x110 <- 80. `Q29_0` has two states, 1 or 24
  reads.
- **OPNA3:** the first status read after a data write often comes before BUSY rises, so `polls=1` does not mean
  "not busy". In the `B2B_*` rows about three writes in four select inside the previous write's BUSY, which is not
  MDRV2's sequence.
- **OPNA3, heard on `/LISTEN`:** phase 1 (slow) loud; phase 2 (back to back, bass drum first) quiet; phase 3 (bass
  drum last) loud.
- **OPNA3 SWEEP, heard:** all 20 steps quiet. On the rerun step 1 was loud and steps 2-10 quiet. Select and data
  were one I/O access apart, so the chip could take the data as the select. The steps do not measure the gap.
- **SWEEP:** with the BUSY wait every one of 80 drum hits is equally loud; gaps run from 28 to 101 us.
  **SWEEPN:** without it, 53 of 54 trials keep both writes, and one at 10.6 us loses the first.
- **RHYEN:** writes to the rhythm, 0xB4 and 0x29 made while closed are dropped. Closing mutes nothing and keys
  nothing off. With 0x29 = 00, key F4 plays channel 1; with 80 it plays channel 4.
- **ADPCMB:** the ADPCM-B rows, levels and select-000 table are void, because the feed overran and played noise. The
  FM rows hold: channel 4 plays on through a close and can be keyed while closed. A closed 0x22 write is dropped,
  and an LFO set open keeps modulating. The take cannot say how a closed TL write was lost.
- **ADPCMB2:** BRDY is set at START, and a data write does not clear it. A flag reset clears it until the unit takes
  the waiting byte, 44.31 ARTIC ticks (144.2 us) later. The timed and reset-after feeds play clean at 6933 bytes/s;
  the reset-before and BRDY feeds garble. Level FF is +5.76 dB over the FM TL-0 carrier.
- **AUDADB:** the starved decoder replays the last byte: `todo/audio/adpcmb-cpu-fed.md`. Every 0x18C read in the gap
  is 28 (BRDY set, EOS clear).
- **AUDENV:** the LFO runs at 4.04, 5.63, 6.12, 6.48, 6.97, 9.79, 54.20 and 86.62 Hz, each +-0.06 Hz. The
  `lfo_hz` column is the manual's table. The attack shapes' `first` value and the floor-level rows are not
  repeatable.
- **AUDENV SSG steps,** dB below level 31: L30 -1.19, L20 -15.5, L9 -31.2, L4 -39.9, L2 -46.9, L1 and L0 at the
  floor. Runs and shapes agree within 0.33 dB from L2 up.

## -86 PCM and line out

| Capture | What it measures |
|---|---|
| `XAUTO*-XE10-PCMK.TXT` | sample rates, 0xA46A read-back, the FIFO flag threshold |
| `XAUTO*-XE10-PCMOVF.TXT`, `XUNI-XE10-{PCMOVF1,PCMOVF2}.TXT` | the FIFO written past full, and its flags |
| `XUNI-XE10-PCMST.TXT` | how long 0xA466 lags a write, and what clears bit 5 |
| `XAUTO*-XE10-PCMAUD.TXT`, `XAUTO2-XE10-PCMAUD-ring.txt` | which bytes play after an overflow |
| `XAUTO*-XE10-{AUDFMT.TXT,AUDFMT-decode.txt}` | the format each 0xA46A value 00-7F plays |
| `XAUTO*-XE10-{AUDBEEP.TXT,AUDBEEP-decode.txt}` | is the beeper on the line out: unanswered |
| `XAUD-XE10-{FRESH1,FRESH2,SSGLAW,A460,HF,HEADRM1,PRESC}.TXT`, `XAUD-XE10-decode.txt` | power-on state, SSG levels, the 0xA460 latch, frequency response, headroom, prescaler |
| `XAUD-XE10-HF-wide.txt` | the PCM images up to 8 fs, from a 192 kHz recording |
| `XUNI-XE10-{BOOTC,BOOTW}.TXT` | -86 registers before DOS, cold and after a software reset |
| `XUNI-XE10-{ONSET,PSTOP,VSTEP,HF1,LF}.TXT` | PCM start delay, stop and under-run, volume steps, high and low frequency response |
| `SNDTEST-xe10.TXT`, `SNDTEST-XE10-SND.TXT` | the audio calibration transcript; `-SND` found no YM2608 and was silent |
| `SNDTEST-XE10-PCM.TXT`, `SNDTEST-balance-XE10-PCM.txt` | the PCM level against the FM |
| `SNDTEST-balance-2026-09-25.txt` | the SSG:FM balance, from paired recordings |
| `PCMVOL-XE10.TXT`, `PCMVOL-steps-XE10.txt`, `PCMVOL-steps-XE10-board2.txt` | the 16 volume steps of 0xA466, on two -86 boards |
| `PCMVOL2-XE10-{B1,B2}.TXT`, `PCMVOL2-steps-XE10-{B1,B2}.txt` | the other 0xA466 selects against each source, on two boards |
| `PCMVOL3-XE10.TXT`, `PCMVOL3-steps-XE10.txt` | what enables the rhythm, and select 000 on it |
| `LNX-XE10-SND-PCMTRK.TXT`, `-decode.txt` | the FIFO and its flag at a driver's edges: threshold refills, stop, reset with play on, writes after empty, a track change |
| `LNX-XE10-SND-PCMODD.TXT`, `-decode.txt` | the odd byte and the bytes past full, against a stale square wave |
| `LNX-XE10-SND-ONSET.TXT`, `-decode.txt` | the PCM's start against an FM key-on at rates 0-7, and the drain time at rate 7 |

**Limits and findings**

- **PCMK:** rate index 6 is 44100/8 Hz. 0xA46A reads back `(v | 80) & F7`. The FIFO flag comes on the 129th 16-bit
  stereo frame past a fill of threshold + 512 bytes; writes made while stopped raise none.
- **PCMOVF:** the count wraps modulo 65536 over the 32 KiB RAM, and no write waits. 0xA466 bit 7 reads 1 at exactly
  32768, bit 5 from the next byte on. 0xA468 bit 4 is a latch, set while playing as the count passes threshold-1.
  That rule was read from the rows by hand.
- The first XAUTO run used the probe's v1: its `PCMAUD` skipped 17 of 18 cases.
- **PCMST:** the status settles within 0-600 ns, and only a FIFO reset clears bit 5. Open rows:
  `todo/audio/pcm86-status.md`.
- **PCMAUD:** bytes past full overwrite the oldest. A trailing odd byte seems not to be stored, and two leftover bytes
  play as one frame completed from the ring (the `+X` models fit d = 2 and 3 best).
- **AUDFMT:** bits 6:4 follow NP2kai's format table, and 8-bit samples are signed. Bit 0 silences both channels while
  the FIFO drains at the same rate. Bits 2:1 do nothing.
- **AUDBEEP:** nothing was heard, but the probe never checked that the beeper sounded. It cannot tell "not on the
  line out" from "never on".
- **XAUD:** after a power-on SSG channel A sounds without a register-7 write, and PCM is muted until 0xA466 is
  written. Images at rate indexes 4-7 are below -88 dB.
- **XAUD timer period** by prescaler: 2D 1422 ARTIC ticks, 2D 2E 714, 2D 2F 476, 2D 2E 2F 476.
  2D 2F 2E, and the 2D after it, time out. HEADRM2 was not run.
- **XUNI:** 0xA468/0xA46A reset to 08/B0, cold and after a software reset. An under-run holds the last sample. A
  0xA46A write while playing is ignored. PCM starts about 14-24 frames after an FM key-on written with it.
- **SNDTEST, PCMVOL and bit 7:** every PCM segment ran with 0xA46A written B0, because the probes build it from the
  read-back; the core runs wrote 32. No capture characterises a written bit 7, so PCM levels need a take at 30 and
  B0.
- **SNDTEST-PCM:** PCM at A0 is +15.31 dB over the FM; steps A1, A4 and A8 are -0.93, -5.44 and -15.54 dB; SSG:FM is
  -8.79 dB.
- **PCMVOL:** the steps are flat across frequency, the DAC is linear, and bit 4 is ignored. Board 2 is less steep
  (A8 -14.912 against -15.558 dB). The core follows the mean of the two boards.
- **Board 2 has no PCMVOL transcript.** Its recording is measured against the first board's, aligned to 16.3 ms.
- **PCMVOL2:** select 000 attenuates FM and SSG alike on select 101's law through step 0E, and leaves PCM unchanged.
  The other selects change nothing. The RHY rows are invalid: the rhythm never sounded.
- **PCMVOL3:** the rhythm is silent until 0xA460 <- 01. Writing 0x2D, or 0x29 <- 80, does not enable it.
- `pcmvol2_decode.py --check` checks less than `pcmvol_decode.py --check`: not the DAC format, frame count or start.
- **PCMTRK:** the threshold flag sets again as a refill's writes cross the threshold, and an acknowledge clears it;
  no gap in 24 refills at rates 2 and 4. 4 of 5 drains, every FIFO left empty with play on, and a FIFO reset
  written with play on, wrapped (bit 5).
- **PCMODD:** in 16-bit stereo 0xA466 counts words: a lone byte past full keeps bit 7 and leaves bit 5 clear, and a
  partial frame (2 or 3 bytes) drains to empty. The E0 rows decode flat, so they do not show where the odd byte
  goes.
- **ONSET:** with the FIFO prefilled, the PCM starts with an FM key-on written with it at every rate index 0-7,
  -0.47 to +0.07 ms, 8 trials each (the core -0.48 to +0.04 ms). The rate-7 drain is 4134.375 Hz within 0.03 %. XUNI's
  ONSET rows (1.29 ms at rate 0, 11.4 ms at rate 7) used another FM voice (440 Hz, TL 0) and PCM signal, and their
  decoder put the core at 0.94 and 5.73 ms. Since the core's behaviour is the same in both runs, those delays come
  from the method, not from the board.

## Sessions and binaries

A file from the XE10T family prints its binary's `sha=` on its first line. The table adds the hashes the files
do not print, as the first eight digits of the sha256 unless it says md5.

| Files | Session, kit builder and binaries |
|---|---|
| `FDMODE-XE10.TXT`, `DMAROUTE-XE10.TXT`, `XE10T-XE10*` | single runs, 2026-11; `fdmode` f0394f9b |
| `XE10CFG-*`, `FDMODE-XE10-*`, `MEMSW-XE10-*` | `tools/hwprobe/xe10kit/RUNLIST.TXT`, 2026-11-03 and 2026-11-04 |
| `YM29-XE10.TXT`, `YM29B-XE10.TXT` | 2026-11-06; b642f585, 6d0cdaa2 |
| `KIT1-XE10-*`, `XE10T-XE10-FDC2*`, `XE10T-XE10-RASTER.TXT` | `xe10kit1/mkkit1.py`, 2026-11-07; XE10CFG 0cfc8bf1, SELFMOD e67c71df, YM29 980aef0a, OPNAPRO 3098bde8, PEGCRD 8f7cabaa |
| `KIT2-XE10-*` | `xe10kit2/mkkit2.py`, 2026-11-08, image 939d3a10; SELFMOD 6cddeb0b, SPEED 812555b0, XE10U eae9fa39, RISKY f888e000, TXTMODE 90a92828 |
| `XE10V-*`, `XE10W-*`, `XE10X-*` without `KIT3` | `xe10t/mkmisal.py`, one boot each |
| `XE10Y-*`, `XE10?-XE10-KIT3-*`, `XE10CG3-*` | `xe10kit3/mkkit3.py`, images 51bc2b8e, 42d59eb6, 0fbc0c7a |
| `XE10Z-XE10.TXT` | `xe10z/mkxe10z.py`, 2026-11-14; image 17fc93d4, binary bf45714c |
| `RWIPE-XE10.TXT`, `WIPE-XE10-RWIPEKIT-*` | `rwipe/mkrwipe.py`, one boot |
| `XAUTO*`, `XAUD*`, `XPORT*` | `xe10auto/mkauto.py`; md5: CRT24K d8590db6, IDE640 56250842, OPNAX 3ebd944e, PICROT f9a2bac6, XE10CFG 90ee41c4, XE10CG3 ac58092f |
| `XUNI-XE10-*` | `mkauto.py --unified`, image 574c6955; first -86 board |
| `LNX-XE10-*` | `tools/xe10/xe10run.py` under Linux over SSH, 2026-12; the header names the row file and the runner's, row file's and script's hashes. From runner v2, a step inside a `case` is marked (`R`) only when it prints. Text with LF line ends |
| `CPUEDGE-XE10.TXT`; `-SEGS`, `-2` | 65e8d634; 3f0259e3 |
| `SNDTEST-XE10-PCM.TXT` | 426fa0cd |
| `PCMVOL*` | kits 7, 8, 9; PCMVOL 23eb8186, PCMVOL2 1f904486, PCMVOL3 4309587c |
| `RHYEN-*`, `ADPCMB-*`, `ADPCMB2-*` | kits 10, 11, 12; ac9a3b1e, 339ff01a, f2f4d120; recordings ea903efe, df992863, a3588bc9 |
| `KIT13-XE10-*` | `xe10kit13/mkkit13.py`, one unattended session of 29 steps; every binary's sha in `KIT13-XE10-MANIFEST.TXT`. Step 28 (`EGCF2`) froze (`docs/dev/pc9821-port-status.md`, the EGC file reads), and a power cycle came before step 29 |
| `D3-XE10-*`, `D3C-XE10-*` | batches D3, D3b and D3c, 2026-12-21, `RUNTEST.BAT` under DOS; each file's `#` header names the binary's md5 and the drive state |
| `D4-XE10-*` | batch D4, 2026-12-22, `XE17S` (md5 daa878dd) from `RUNTEST.BAT` under DOS; the `#` header as D3's |

Build the older XE10T binaries from these commits: OPNA3 7d3ce947 at dbe7b059, the first sweeps 1c721ef1 at
db5cc563, AUDIT cfc2bece at bedb0811.

Session logs, which hold no measurement except the boot times:

| Capture | What it holds |
|---|---|
| `KIT1-XE10-{RUNLOG,BOOTLOG}.TXT`, `KIT2-XE10-{RUNLOG,BOOTLOG}.TXT` | steps run, and `STAMP`'s boot times |
| `XAUTO*-XE10-BOOTLOG.TXT`, `XUNI-XE10-{RUNLOG,BOOTLOG}.TXT`, `KIT13-XE10-{RUNLOG,BOOTLOG}.TXT` | the same for the later sessions |
| `XUNI-XE10-decode.txt` | every XUNI step compared with the core |
| [`itf-paired-7287bed6/`](itf-paired-7287bed6/README.md) | conventional memory after cold and warm boots, on the Xe10 and the core |
| [`GALF-SPEED.md`](GALF-SPEED.md) | one title's intro against CPU speed |

- A software reboot reaches the next AUTOEXEC after 21.1 s with a floppy in drive 1, 13.1 s without one, and
  restarts the ARTIC.
- In kit 2's `BOOTLOG` the `PC*` stamps are power cycles and the `W` stamps precede a 150 s game run. Neither gives
  a boot time.

### Recovered files

Three captures were rebuilt from unlinked sectors of the card image, because DOS had not recorded their full length:

| File | What was rebuilt |
|---|---|
| `XE10Y-XE10-K3M.TXT` | sectors 1658-1662, 12173-12175 and 12222; every CRC checks |
| `XE10Y-XE10-K3M2.TXT` | sectors 3610-3615, then 26471-26474 without the first 4 bytes; every CRC checks |
| `XE10Z-XE10.TXT` | sectors 1242-1269, 9210-9215 and 9262; it has no CRC, but its length equals the core capture's |

### Captures with no core run

Core runs of the same binary are still owed for many probes: `todo/capture-pending/core-probe-runs.md`. None is committed
for `ATA.TXT`, `IO.TXT`, `PEGC.TXT`, either CPUSUITE pack or `ADPCMB-XE10.TXT` either.
