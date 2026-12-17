# Debug-UART instruments (`--dbg-*`)

Compile-time instruments that log the core's inner state over the debug UART. Every preset has them
off. To use one:

1. Build with its option on any profile, for example `python3 build_profile.py base --dbg-fdc`.
2. Capture the UART on the card ([the debug UART](mister-testing.md#the-debug-uart)).
3. Decode it with `tools/debug/decode_dbglog.py CAPTURE`.

The instruments cannot be built with `--trace` or `--perf-log`, whose telemetry uses the same UART:
`build_profile.py` refuses the pair. `--dbg-cd` also needs the CD drive in the build.

| option | what it logs |
|---|---|
| `--dbg-cpu` | every N ms (`--dbg-sample-ms N`, default 10): CS:EIP, mode bits, interrupt counts, PIC registers, VSYNC and port events |
| `--dbg-snoop LO:HI` | every CPU write and read response at physical addresses `[LO,HI)`, in hex |
| `--dbg-trig SPEC` | an instruction trace frozen at a trigger ([below](#the-instruction-trace)) |
| `--dbg-gdc` (or `--gdc-log`) | the display programming log: both GDCs, the mode registers, text-attribute runs |
| `--dbg-cd` (or `--cdrom-log`) | the CD drive's command log; `tools/debug/decode_cdlog.py` reads it too |
| `--dbg-fdc` | the floppy controller's log ([below](#the-floppy-log)) |

## The instruction trace

`--dbg-trig` records `{CS, EIP, SP, EFLAGS}` for each instruction issued, and freezes after a trigger:

| SPEC | fires on |
|---|---|
| `pc:CS:EIP` | an instruction address; CS is the selector, so a V86 address uses its segment (`pc:FD80:1A82`) |
| `wr:ADDR` | a CPU write to the address |
| `reload:ADDR` | a CPU write of a non-zero word to the address, after a zero was written there |
| `io:PORT[:VAL]` | a CPU OUT of VAL to the port, or of any byte without VAL; the floppy ports count too |

| option | effect |
|---|---|
| `--dbg-trig2 LO:HI` | a second stage: freeze on the first CPU write into `[LO,HI)` after the trigger |
| `--dbg-arm-s N` | ignore triggers for the first N seconds of uptime |
| `--dbg-post N` | record N more issues after the final trigger (default 32) |
| `--dbg-trace-aw N` | keep 2^N issues, N from 4 to 12 (default 9, 512 issues) |
| `--dbg-last-ms N` | capture the last match instead of the first, and dump it after N ms with no further match |

`--dbg-last-ms` works with `pc`, `wr` and `io`, without a second stage. It keeps two trace banks, so
it needs twice the block RAM (2 x 4096 x 80 bits at N = 12). Its dump holds only the issues since its
bank was started, so it can be shorter than the ring.

`decode_dbglog.py CAPTURE --trace` prints the trace and its trigger. For an `io:` trigger it adds the
port, the byte and the number of matches since `--dbg-arm-s`.

## The floppy log

`--dbg-fdc` logs, on a 10 us clock:

- every data-port byte both ways, with the controller state;
- status-register changes, with the count of identical polls between them;
- the interrupt line's edges;
- accesses to ports 0x94, 0xCC, 0xBE, 0xBF and 0x4BE;
- DMA channel 2's programming.

Read it with `decode_dbglog.py CAPTURE --fdc`.

## Changing a record

Every instrument sends whole records through `pc9821_dbg_mux`, which grants the UART round-robin. The
record lengths live in three places: `dbg_rec_len` in `pc9821_dbg_mux.sv`, `LEN` in
`decode_dbglog.py`, and the emitters. `tools/check/check_dbglog_contract.py` holds them equal, and
`bash tests/pc9821/run_dbglog_e2e.sh` runs RTL bytes through the decoder.

A guest reset does not reset the instruments, so the core's reset banner can land inside a record. The
decoder removes it.
