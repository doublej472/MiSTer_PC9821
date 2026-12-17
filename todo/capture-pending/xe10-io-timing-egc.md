# Xe10 I/O timing: the EGC file's even read and the `out` side.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

The OSD's
I/O timing field (Fast, the default, or Xe10) is decided and built. Now: `pc9821_iobus.sv`
`io_access_cycles`, Xe10 arm, prices every port 0x04A0-0x04AF as
`wr ? IO_NS_FAST_W : !portnum[0] ? IO_NS_EGCF_HI : IO_NS_SLOW_R` (5990 / 792 / 318 ns) whatever
the guest wrote to 0x6A, 0x7C or 0xA6; a 16-bit access pays one class; `IO_XE10_CPU_CYC = 16'd8`
clk_sys is taken off every class (the core CPU's own share of an `in al,dx`,
`docs/probes/core/IOT-CORE-XE10-SPEED.TXT`). `tb_pc9821_io_latency_profile` pins
`NS_EGCF_HI = 5990` (line 24, checked at line 205). The table is the net_ns of the XE10T /IO
rows (`docs/probes/XE10T-XE10.TXT`).

(a) **The even read's two answers.** XE10T, EGC off
(`gfx_off`, `tools/hwprobe/xe10t/sec_gfx.inc:178` `gfx_off:`: `0x6A` <- 07, 04, 06, `0x7C` <- 0,
`0xA6` <- 0): `R8_04A0` and `R8_04A2` read 5989.1 ns net
(`XE10T-XE10.TXT:322`, `:326`), `R8_04A1` 791.5. XE10T `/EGC`, EGC on (`egc_on`: `0x6A` <- 07,
05, `0x7C` <- 80, `0x6A` <- 06, registers written, `access=FFF0`): `EGCREGR`, an `in ax,dx` at
0x4A0, reads 5989.1 ns net (`XE10T-XE10.TXT:214`), the same as the byte read: the word read at
0x4A0 is one class in both states (the EGC-off word read returned `FFFF FFFF`, untimed,
`docs/probes/KIT1-XE10-W4A0.TXT`; `todo/capture-pending/xe10t-core-run.md`'s freeze was the 0x4A0/0x4A1 byte alternation, not
the word). The older ioprobe capture reads the even ports at 8.6-9.4 us
(`docs/probes/IO.TXT:90-132`, artic less its control: 4A0 9.24, 4A2 9.35, 4A4 8.74, 4A6 9.35,
4A8 9.1, 4AA 9.35, 4AC 8.61, 4AE 9.37 us; the odd ports 0x12D, the generic class) and its other
rows run 3-5 % above XE10T. Where the two runs differ in state: ioprobe's write rows just
before them (IO.TXT `EGCMODEW`, `GRCGW`, `EGCAPW`) were meant to write 00 but write the PIT
count's low byte (`tools/hwprobe/ioprobe/ioprobe.s` `tm_run`: AL is cleared and then
overwritten by `artic_read`/`pit_read`, which return in AX), 1024 times per row, so the 0x6A
mode2 bits (EGC permit and mode included), 0x7C and 0xA6 were left at unrecorded values;
NP2kai's `0x6A` write changes one mode2 bit per write for any byte 00-07, `bit=(dat>>1)&3`
set to `dat & 1`, so 00 alone would touch only bit 0, the 16-colour analogue
(`io/gdc.c:514-526`; query regs 0x07 and 0x08 read bits 2 and 3, `io/gdc.c:1000-1004`).
XE10T always forces both bits off first. No state line records bit 3 (`STATE` prints q07 q04 q0A
only). That the permit/mode bits (or the display mode, or the machine's CPU-speed setting that
session) set the even-read time is a LEAD, not a fact: nothing here shows the register-file read
depends on them. Software affected: none known (guests write the file; the read-back cost
matters only to code that reads it).

**Xe10 test (a new binary of the XE10T family, same binary on the core first, then the Xe10).**
XE10T.COM is at its size limit and must keep building byte for byte for its `/FDC2` compares
(`tools/hwprobe/xe10t/README.md:41-43` `XE10T.COM is at its size limit`), so `/EGCF` goes into
a new `--defsym` variant that also carries `/IO` (as XE10U carries `/OPNA4`). Add the opt-in
`/EGCF` section beside `tools/hwprobe/xe10t/sec_io.inc` (the `/PAL` pattern: opt-in flag, `IOE`
rows, a flushed `ROW` line before every row, `/FROM` resume). Each state prints a `STATE` line
that adds q08 (permit) to q04/q07. In each state read, as `IO_R8` rows of 1024, ports 0x4A0,
4A2, 4A4, 4A6, 4A8, 4AA, 4AC, 4AE in ascending order, each with its control row, plus `W8_005F`
as a drift check. States, safest first: A = as found (touch nothing first; run `/EGCF` as the
first section of a fresh DOS boot); B = `0x6A` <- 00, `0x7C` <- 00, `0xA6` <- 00
written explicitly; C = `gfx_off` (reproduces `XE10T-XE10.TXT:322`); D = `0x6A` <- 07 only (permit set, mode
clear); E = `0x6A` <- 07, 05 (both set), `0x7C` <- 00; F = `egc_on` with `egc_prog` registers
(reproduces `:214`), then the word row at 0x4A0 in state C; then A again (drift). E and F last:
no capture has read bytes 4A4-4AE with the EGC on. No 0x4A0/0x4A1 alternation, no row not
already named. Also run `tools/hwprobe/ioprobe/ioprobe.com` in the same session: the 97a74b8bf binary that wrote IO.TXT (its write rows leave the PIT-byte state
above, which is what the run reproduces), and state B stands for a fixed `tm_run` that loads
AL = 0 after the `pit_read`. Record net_ns per state and port (`xe10t_decode.py`, `--emit-expect`) and the
per-port spread within a state. Meaning: (i) A and B near 9 us, C at 6.0: the time follows the
0x6A bits; D, E and F say which; the core then needs the 0x6A bits as an input to the class (a
new class per state, values from the new rows), and the spread across 4A4/4AC shows whether one
class per state suffices or the table goes per port. (ii) A, B, C all 6.0 and the same-session
ioprobe now also 6.0: IO.TXT's 9 us came from that session (machine setting, e.g. CPU speed; its
other rows are also 3-5 % high), XE10T stays the table; state it in `docs/dev/pc9821-port-status.md`
and close (a). (iii) Same-session ioprobe still 9 us while A, B, C are 6.0: a probe artefact
(its cli window or shell); XE10T stays the table, the cause stays open but the core is
unaffected. (iv) E or F differ from C only: the state matters only with the EGC on, the cost
then is the EGC mode bit alone.

(b) **The CPU share.** SPEED reads 800.01 / 655.58 ns at 0x02 / 0xA0 on the core against the
machine's 802.30 / 650.77 (`IOT-CORE-XE10-SPEED.TXT`, `KIT2-XE10-SPEED.TXT`); XE10T's write rows
land within 0-1 %, its read rows 1.6-7 % (13-28 ns) above the machine (`xe10t_decode.py` against
`docs/probes/core/IOT-CORE-XE10-XE10T-IO.TXT`; XE10W `/MISAL2`'s aligned word reads show +28.7
ns). That comparison is NOT same-binary: the machine capture is `sha=bb80c006ddfe967e` (size
25982, `shell=97AF`) and the core's is `sha=5c94f34129e02155` (size 45520, `shell=5AF1`); the
decoder refuses it without `--force`, and no machine capture of the 5c94 binary exists. So the
read gap is not yet attributable to the core's `in` pricing. The same-binary run in (a) settles
it. (c) **A 32-bit access** is priced as two classes, unmeasured; no row in XE10T reads or
writes a dword. Add `IO_R32`/`IO_W32` rows only at ports a capture already read at byte width
and that answer all four lanes harmlessly (0x0000, PIC, and 0x005C, ARTIC, are the candidates;
which of their odd lanes the machine answers is unknown), run last, `ROW` first.

The ioprobe rows carry more than the state question: `docs/probes/IO.TXT` came from ioprobe at
97a74b8bf (no FDC rows, no `val=` read), not the in-tree source, and no core run of it exists;
its base arm does not run the access arms' loop shell, so every excess carries about 2 (read) or
4 (write) extra 486 clocks (`tm_run`'s dispatch); and the in-tree source's `val=` read after the
timed window flips PIT channel 0's byte flip-flop on the PITD0 row, byte-swapping every later
row's pit column (fix before the next run). probe2 `/TIME`'s BASE likewise skips the class
dispatch it calibrates. XE10T `/IO` stays the table; its own header's "two 8-bit bus cycles" for
R16_0188 is contradicted by its capture (`R16_0188` and `R8_0188` both 255 ARTIC ticks per
1024). The same-session ioprobe run builds that binary from
`git show 97a74b8bf:tools/hwprobe/ioprobe/ioprobe.s` and runs it on the core too.
Every committed IO.TXT write row wrote the PIT low byte, not 00 (the probe clobbered AL);
ioprobe is fixed, and the write rows are re-captured before a write cost is cited.
**Done when:** the new binary (`/IO` plus `/EGCF`) has run on the Xe10 and, as the same
binary (identical `sha=`), on the core in Xe10 mode, the machine capture is in `docs/probes/`,
the explanation of the 6.0 vs 9 us split is written in `docs/dev/pc9821-port-status.md` (or the
table carries the state-dependent classes with a `tb_pc9821_io_latency_profile` case per state
that FAILS on the single 5990 ns class and whose expected values are the new capture's net_ns),
and `xe10t_decode.py MACHINE CORE` (no `--force`) lands every `IO.*` row within one clk_sys
(11.1 ns at 90 MHz) of the machine, or the remaining read offset is attributed.

**Public sources** (ranked below the captures and NP2kai; a claim here changes nothing until a capture or bench backs it):

- reference book, https://vtda.org/docs/computing/NEC/PC-9800TechnicalDataBookHARDWARE+OCR_1993.pdf: The databook states that GRCG operation holds the CPU in WAIT and monopolises the bus ('GRCG動作中は、CPUにWAITがかかり…パスが占有されるためDMA転送レートが低下する';
