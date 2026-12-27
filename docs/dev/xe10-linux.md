# Probe rows on the reference Xe10 under Linux

The reference Xe10 can boot a small Linux and be reached over SSH. Rows that need only port and VRAM accesses, with
no timing, run there one SSH call at a time, with no DOS kit to build or card to swap.

## What the machine provides

- `pio inb|inw|outb|outw PORT [VAL]`: one IN or OUT instruction, through `iopl(3)`.
- `pio poll PORT MASK VAL US`: IN until `(v & MASK) == VAL`, in one process, bounded by US microseconds.
- `pio peek ADDR [N]`, `pio poke ADDR BYTE...`: byte loads and stores through `/dev/mem`.
- BusyBox `devmem ADDR 16 [VAL]`: one 16-bit load or store, with no read after a store.

Interrupts stay on, so a row's result must not depend on cycle timing. A user CLI or STI does not turn them off:
the kernel emulates `iopl(3)` and treats both as no-ops (`arch/x86/kernel/traps.c` `fixup_iopl_exception`,
"pretending it's a NOP"). Poll a status bit (the graphics GDC's 0xA0
bits 2 and 3, for example) instead of waiting.

## Running a row

```
XE10_SSH=<user@machine> python3 tools/xe10/xe10run.py tools/xe10/rows/<row>.py
```

A new SSH login costs seconds on a 486; a reused connection a fraction of one. Put a ControlMaster, ControlPath
and ControlPersist set in `XE10_SSH_OPTS` to reuse one.

A row file is a list of steps (`.rows`), or a Python file whose `STEPS` builds that list (`.py`). The runner's
docstring lists the steps. It turns them into one shell script and runs it in a single SSH session. The script
goes over stdin in chunks of at most 60,000 bytes: a small loop in the session asks for each chunk (`@@NEXT`),
reads exactly its length and runs it in the same shell. A script of any size then runs, since no argument passes
the kernel's 128 KiB limit on one argument string, and `grab` acknowledgements share stdin with the chunks.

The runner writes `docs/probes/LNX-XE10-<ROW>.TXT`: a header with the row file's, runner's and script's hashes,
the steps, then the run: `I prov` (the machine's kernel, uptime and how the boot began, from `xe10boot prov`),
`I poll`, and each step (`R`) with what it printed (`O`). The capture is written however the session ends; an
incomplete run ends without the `END` line, and never replaces a complete capture: it goes to
`LNX-XE10-<ROW>-INCOMPLETE.TXT`. A `pio` or `devmem` that fails prints `O PIOFAIL <op> <args> rc=N` and the run
goes on. `--dry-run` prints the script. `--local SHELL` runs the session with a local shell instead of SSH, for
testing with a stub `pio`; the machine's BusyBox, a static i386 binary, runs on the workstation. `--selftest` runs
the runner's own checks that way. Memory steps outside the windows 0xA0000-0xA4FFF, 0xA8000-0xBFFFF,
0xD8000-0xD9FFF and 0xE0000-0xE7FFF are refused. The kernel's `STRICT_DEVMEM` passes the first 1 MiB that is not
System RAM (`arch/x86/mm/init.c` `devmem_is_allowed`).

## Cases, timeouts and recovery

`case NAME` starts a case: its steps, up to the next `case` or `endcase`, run as one shell function, and only
its steps that print are marked in the capture. `wait PORT MASK VAL MAX` is a bounded poll inside a case. By default each read is one `pio inb`, so MAX counts
reads; `--poll-time US` runs each `poll`, `wait` and `check` as one `pio poll` bounded by MAX x US microseconds. On a
timeout it prints `TIMEOUT`, runs the recovery and abandons the rest of the case, so the next case starts. The
recovery is the row file's `recover STEP` lines. In it, `check` is a bounded poll that, when it times out, prints
`DEAD` and skips every later case (`SKIP dead`). `save NAME PORT` and `ifsave NAME MASK VAL STEP` keep a value read
at the start and act on it at the end; `ifbit PORT MASK VAL STEP` acts on a value read live; `drain` reads a
data port while a status bit is set. `--skip CASE,...` leaves cases out (`SKIP --skip`).

`grab NAME` saves one frame of the capture input to `.build/xe10/<ROW>/NAME.png`. Set `XE10_GRAB_CMD` to a shell
command that writes one frame to `{out}`. Take the frame from the running recorder with its own `snap`, never by
opening the capture device beside it (a second reader halves both rates and drops frames), for example
`ssh -n <capture-host> 'qmctl snap <N> /tmp/f.ppm && cat /tmp/f.ppm' > {out}.ppm && ffmpeg -loglevel error -y -i {out}.ppm {out}`,
with `<N>` the machine's input. The frame passes through a scaler, so it is for qualitative checks only and is
not committed.

## Rules for a row

- Touch only I/O ports and the VRAM windows. Never system RAM or the BIOS.
- The kernel's text console writes text VRAM and the master GDC when it prints: keep it quiet, and leave the master
  GDC alone.
- Set every register the row depends on: the boot loader leaves the graphics GDC, palette and planes in its own
  state. `tools/xe10/rows/state.py` records the 0x9A0 mode bits a session starts from.
- Put the display state back at the end: the GRCG off (0x7C = 00), the EGC mode off (0x6A = 07, 04, 06), the
  planes the row wrote cleared.
- A word store through the EGC must be `pokew` (one 16-bit store). `poke` and `fill` store bytes, at most 1024
  to a `pio` call; `/dev/mem` takes writes only through an mmap, not a `dd` to the device.

## Sound-board rows (`snd86`)

`tools/xe10/snd86/` drives the PC-9801-86 from Linux. `snd86.c` is one static i386 program (built with the image's
musl cross compiler, `SND86_CC`) that runs a script of port operations in one process under `iopl(3)`: OPNA writes
paced by BUSY, polled waits with bounded timeouts, timestamps from `clock_gettime` and the 307.2 kHz ARTIC counter
(0x5C, 0x5F), traces, and a feed that streams samples into the 86-PCM FIFO by polling 0xA466 (no interrupts). Its
`cli`/`sti` ops are no-ops under this kernel (above), so traces run with interrupts on; the log's header says
`cli=nop`. It runs under SCHED_FIFO unless `-R`, and logs an `underrun` (0xA466 empty) or `midwrap` (bit 5 set)
seen while the PCM plays with source data left, and the longest gap between feeds (`feedgap_us`). It refuses a script if IRQ12 is unmasked at the slave PIC, refuses a 0x2E prescaler
select unless 0x2D came last (the 2F-2E order stops the chip), and caps the PCM volume (`-a`, from the script's
`MIN_ATT`). On exit or a signal it stops the PCM, keys everything off, sets every TL to 7F and puts back 0xA460,
0xA46A and the SSG registers as found.

Each script in `scripts/` builds its op list in Python (`snd86lib.py`) and decodes its own capture. Before each
case the PCM plays a marker: 1000 Hz for 100 ms, then the case ID in eight 20 ms bits of 2000 Hz. The decoder
(`snd86_audio.py`) finds the markers, fits the log's clock to the recording's, and reads every row from its own
case's marker.

On the Xe10 a FIFO that runs empty while playing can wrap and replay its RAM (`todo/audio/pcm86-status.md`).
`pcmdrain` and the marker stop the PCM at a wrap and log `wrap` in place of `empty`. A bit 5 already set when the
watch starts hides the wrap, so they also stop on time (the FIFO's 32 KiB at the selected byte rate, plus 1/8 and
50 ms) and log `time`. The decoder cuts a wrapped or time-stopped row at the end of its own data and lists it as
`WRAP`.

```
XE10_SSH=<user@machine> XE10_REC_START="ssh -n <capture-host> qmctl record <N> {dir}" \
  XE10_REC_STOP="ssh -n <capture-host> qmctl stop <N>" XE10_REC_STATUS="ssh -n <capture-host> qmctl status" \
  XE10_REC_INPUT=<N> XE10_REC_ROOT=<local view of the recording root> XE10_WAV_DIR=<wav-dir> \
  python3 tools/xe10/snd86/snd86run.py <script>
```

The runner builds and copies the tool, starts the recorder and waits until its status names the file, runs the
script in one SSH session, stops the recorder (in a `finally`, so an error or an interrupt stops it as well) and
waits until its status says the input no longer records. It never reads a recording the recorder may still be
writing: when the status does not settle the run keeps no audio. It extracts the audio, at the recording's rate in
24 bits, to `XE10_WAV_DIR` (never committed) and writes `docs/probes/LNX-XE10-SND-<ROW>.TXT`: the script, the
recorder's status lines at the start and the end (with its audio drop count), the run's log, the WAV's hash, then
the decode. A run that did not end with `E rc=0` or whose recording did not settle never replaces a complete
capture: it goes to `LNX-XE10-SND-<ROW>-INCOMPLETE.TXT`. `--list` shows the scripts, `--dry-run` runs one against
a model of the ports on this machine, `--no-record` runs without the recorder, `--selftest` checks the recorder
protocol, the capture guard and the tool's time stop and underrun log, and `snd86_audio.py CAPTURE --wav F` decodes
again. Run `asfound` first after a power-on (it touches the YM2608 first), then `cal`: the capture path's
clip, from `cal`, bounds every level row.

The same scripts run on the core in simulation:

```
PC98_PACK=<pack with the rhythm ROM> python3 tools/xe10/snd86/snd86core.py <script> [--diff LNX-XE10-SND-<ROW>.TXT]
```

`tb_pc9821_snd86_script` compiles `snd86.c` against the core's -86 (`tb_pc9821_snd86_script.cpp`): each port
access is a guest I/O access through `pc9821_iobus`, and the tool's clock counts the YM2608's 7.9872 MHz enables.
The run writes `LNX-CORE-SND-<ROW>.TXT`, the 48 kHz line out and the decode to `.build/snd86core/`, never to
`docs/probes/`. `--diff` compares the two captures case by case: register reads exactly, decoded levels, pitches,
ratios and times within the tolerances it prints. The simulation runs about 65 times slower than the machine, so
every script is a manual run.

## DOS runs

A row that needs DOS or the BIOS runs under MS-DOS on the same card, one boot at a time, with the image's
`dosboot` tools (they live with the image build, not in this repo): `dosrun [-t S] DIR` copies a test folder to
the DOS partition, sets a boot-DOS-once flag and reboots; DOS runs `RUNTEST.BAT` under the `WDOG.COM` watchdog and
resets back to Linux; `dosres -c DIR` fetches `A:\DOSRUN\OUT`. dosrun copies the last run's OUT to
`/root/dosrun-archive/<seq>/` before it clears it, and stops if that copy fails. Each warm reset first leaves the
IDE idle (bank 0, BSY and DRQ clear, FLUSH CACHE, a software reset): Linux in its shutdown script, DOS in
`WDOG R` and the watchdog's reset. `A:\DOSRUN\RESETS.TXT` lists each run's two reset times and
`A:\DOSRUN\FAILS.TXT` counts the runs whose return took over 300 s or never reached `RUN.BAT`. `WDOG P` and
`WDOG C` pause and continue the watchdog, so a timing row runs without its 100 Hz tick (a hang while paused is not
caught).

**Game runs.** `tools/hwprobe/keyscr/mkgamekit.py` turns the user's hard-disk image into a dosrun folder for the
Xe10 and a patched copy of the image for the core, both driven by the same KEYSCR key script. With `--tree` the game
runs where the image keeps it, under the CONFIG.SYS the run needs: the kit's `kit.sh install` adds the image's files
to the DOS partition (16 KiB clusters, about 36 MiB free) and swaps in the kit's CONFIG.SYS, and `kit.sh remove`
undoes both. A CONFIG.SYS that stops DOS before `WDOG` is armed, or a game that takes INT 08h and hangs, needs a
power cycle; the next boot is Linux, and `remove` then puts CONFIG.SYS back. A floppy title is written to a disk in
the machine's drive from Linux with the image's `pc98fd` (`writed88`, which refuses a disk without the scratch
marker of `tools/hwprobe/xe10auto/mkscratch.py` unless `--force`); the BIOS boots a floppy left in drive 1, so the
disk is taken out before the reset that returns to Linux.

## The conformance suites

`tools/xe10/rows/gdcconf.py` and `egcconf.py` turn the DOS conformance suites
([`gdc-conformance`](../probes/gdc-conformance/README.md), [`egc-conformance`](../probes/egc-conformance/README.md))
into row files, one per CSV group (`tools/xe10/rows/conf_*.py`). The suites are binaries only: each case's
stimulus is rebuilt from its CSV columns, as the module docstrings describe, and keeps the suite's case name.
`python3 tools/xe10/xe10conf.py --list` prints the cases per row file and every case left out, with the reason.

Left out of the GDC suite: `GDCFIFO`, `GDCRESET`, `GDCTIME` and the status-burst rows of `GDCRDAT`, which time
the GDC and need interrupts off; and the cases whose command sequence the CSV does not record (`GDCSTATE`'s
parser rows, `CHAIN`, `REPLACE_MIXED`, two `WG_STATE` rows, `RDAT_ABORT`). No case uses the master GDC. Of the EGC suite only
the families `tools/gen/gen_egc_compare_vectors.py` rebuilds are run: the compare reads, the colour-key writes,
`RD02_PAT` and the `W00`/`W01` colour gate.

A GDC case sets everything it depends on (ZOOM, PITCH, TEXTW, the drawing mode, CSRW, MASK, FIGS), draws, waits
for FIFO empty and not drawing (`wait`, 2000 polls), reads the CSRR, dumps each word its CSV row lists with a word
either side, then clears them.

**Recovery** (the `recover` lines of every GDC row file):

1. Read 0xA2 while 0xA0 bit 0 (DATA READY) is set, at most 64 times: an RDAT left unread holds the FIFO.
2. RESET 00, the eight SYNC bytes for the scan rate 0x9A8 bit 0 reads (NP2kai `io/gdc.c` `defsyncs24` or
   `defsyncs31`), then START 0D. RESET acts ahead of the FIFO and ends a draw (`docs/dev/gdc.md`, RESET); this
   sequence ended the endless figures of kits 14 and 15 on the Xe10 (`todo/video/gdc-figd-gc-endless.md`).
3. PITCH 28, ZOOM 00, MASK FFFF and TEXTW FF: SYNC also loads the pitch (MAME `upd7220.cpp` `m_pitch = m_aw`).
4. `check` for FIFO empty and not drawing; on a timeout the GDC is dead and every later case is skipped.
5. Clear the four planes of page 0 with the GDC: per plane, CSRW, MASK FFFF and a 16384-unit WDAT REPLACE 0000
   along DIR 2. The RDAT row files then write their seeded block again.

Every GDC row file runs the same sequence before its first case, so the SYNC and display enable are known whether
or not a recovery runs. Around the cases it saves 0x9A0 indexes 4 (16 colours), 7 (EGC) and 9 (GDC clock) and
puts them back at the end, sets the GDC clock to 2.5 MHz (the clock of the DOS capture) and 16 colours, and at
the end clears GVRAM page 0 and sets the GRCG off, the EGC registers to their reset values, PITCH 28, ZOOM 00,
MASK FFFF and the mode REPLACE. The graphics display is left on (START 0D).

**Running it on the Xe10:**

```
XE10_SSH=<user@machine> XE10_SSH_OPTS="-o ServerAliveInterval=5 -o ServerAliveCountMax=6" \
  python3 tools/xe10/xe10conf.py
```

It runs each row file in turn, one SSH session each, and skips a row file whose capture is already complete, so
the same command resumes after a stop. A case that stops the machine goes in `--skip`.

**The core side.** `python3 tools/xe10/xe10conf.py --core` runs the same row files on the core
(`tools/xe10/xe10core.py`, bench `tb_pc9821_xe10_lnx_core`) and writes `.build/xe10/core/LNX-CORE-<ROW>.TXT`.
`xe10core.py ROW` runs any one row file. Behind `pc9821_iobus` the bench also has the uPD4990A, the YM2608 and the
CG, and it serves memory outside the VRAM windows through `pc9821_memory_map` over RAM and the firmware pack
(`--pack`, default `$PC98_PACK`, else `build/pc98pack.bin`), which also gives the CG its font.
`--diff` then compares the Xe10 with the core case by case: dumped bytes, word loads, the bytes read at 0xA2 and
whether the case timed out. `--vs-csv core|xe10` compares a side with the DOS suite's own `changes` and `curd`
columns, which checks the rebuilt stimulus.

## Benches

`tb_pc9821_gdc2_xe10_lnx` replays the graphics-GDC captures (`tools/gen/gen_xe10_lnx_vectors.py`), and
`tb_pc9821_gdc2_raw_xe10` the GDCGC and GDCRAW figures (`tools/gen/gen_gdc_raw_vectors.py`); the EGC rows are
pinned in `tb_pc9821_egc_regs`. `tb_pc9821_xe10_lnx_core` interprets any row file's steps; its own run replays the
committed captures, and the conformance cases `SELFTEST_CASES` names, and checks every dumped byte, CSRR byte,
`peekw` load and byte a `drain` reads (`tools/xe10/xe10core.py --selftest`). It holds each 0xA0/0xA2 access for 639 ns,
as `pc9821_iobus` does.
