# Xe10 I/O timing: the EGC file's even read, the CPU share and multi-byte reads.

- Status: **CAPTURE-PENDING**
- Theme: capture-pending

In Xe10 timing the core prices every even read at 0x04A0-0x04AF at 5990 ns, odd reads at 792 and writes at
318, whatever the graphics mode (`pc9821_iobus.sv`, `io_access_cycles`; `tb_pc9821_io_latency_profile`).
Affected: code that reads the EGC file back; none known.

**(a) The even read: settled.** Kit 13 read 4A0-4AE in states A-G of `XE10S /EGCF`, twice in one session
(`docs/probes/KIT13-XE10-EGCF1.TXT`; `KIT13-XE10-EGCF2.TXT`, which hung in state E at `R8_04A2E`). No state moves
the time. Net ns, Xe10 (EGCF1, then EGCF2):

| port | EGCF1 | EGCF2 | | port | EGCF1 | EGCF2 |
|---|---|---|---|---|---|---|
| 4A0 | 6123-6272 | 6069-6132 | | 4A8 | 5951-5961 | 5961-6040 |
| 4A2 | 6800-6975 | 6634-6758 | | 4AA | 6002-6733 | 6393-6501 |
| 4A4 | 5995-6040 | 5983-5989 | | 4AC | 5948-5957 | 5951-5954 |
| 4A6 | 6431-6495 | 6256-6301 | | 4AE | 6015-6701 | 6364-6428 |

The floor, 5951 ns, is at 4A8 and 4AC. Ports with address bit 1 set reach about 7.0 us and vary from session to
session. The core charges 5995-6002 at every port (`docs/probes/core/KIT13-CORE-9511e55a0-s3-EGCF1.TXT`),
within the Xe10's range. The older ioprobe's 8.6-9.4 us (`docs/probes/IO.TXT:90-132`) is not reproduced.

**(b) The CPU share.** Kit 13 ran one binary on both sides (`docs/probes/KIT13-XE10-MISAL2.TXT`,
`docs/probes/core/KIT13-CORE-9511e55a0-s3-MISAL2.TXT`; net ns, Xe10 then core 9511e55a0):

| row | access | Xe10 | core |
|---|---|---|---|
| `IOOW_4` | `out dx,ax` at 0xA4 | 317.9 | 330.6 |
| `IOIW_0` | `in ax,dx` at 0x30 | 791.5 | 810.6 |
| `IOOB_3` | `out` 0xA3; `inc dx`; `out` 0xA4; `dec dx` | 693.0 | 664.4 |
| `IOIB_3` | the same with `in` | 1653.0 | 1624.4 |
| `IOOW_3` | `out dx,ax` at 0xA3, across a dword | 502.3 | 584.9 |
| `IOIW_3` | `in ax,dx` at 0x33, across a dword | 1519.5 | 1541.8 |

- A word costs its byte class on the Xe10. The core charged one clk_sys more, the high lane's walk cycle; the
  Xe10 hold now takes it out (`tb_pc9821_io_latency_profile`, word rows within one clk).
- The pair rows exceed two back-to-back accesses by 57.2 (`out`) and 70.0 ns (`in`) on the Xe10, and by about
  25 ns on the core. Matching it adds 16-22 ns to each I/O that follows a non-I/O instruction: guest-visible
  latency, raised as [T112](../../docs/dev/trade-candidates.md#t112-io-after-a-non-io-instruction).
- A word split across a dword: its second bus cycle costs about 184 ns on the Xe10 (`IOOW_3` less `IOOW_4`)
  and about 265 ns on the core. The CPU splits it (`src/z486/`), and `pc9821_iobus` cannot tell the second
  cycle from a separate `out` (`IOOB_3` differs only by an `inc dx`). A fix needs a split flag from the fork.

**(c) Reads and writes of several ports at once.** Measured (`docs/probes/XAUTO2-XE10-IOK.TXT`,
`docs/probes/core/XAUTO2-CORE-8b39fce8e-s1-IOK.TXT`; ARTIC ticks per 1024 reads, Xe10 then core). The core adds up
the classes of the bytes, and the machine charges some ports much less for the later ones. Affected software: none
known.

| read | Xe10 | core | | read | Xe10 | core |
|---|---|---|---|---|---|---|
| `R16_0071` | 345 | 474 | | `R32_0071` | 455 | 753 |
| `R16_0073` | 365 | 494 | | `R32_0072` | 245 | 505 |
| `R16_00A1` | 242 | 428 | | `R32_0073` | 395 | 752 |
| `R16_00A3` | 226 | 498 | | `R32_00A0` | 344 | 425 |
| `R32_0000` | 464 | 516 | | `R32_00A1` | 326 | 707 |
| `R32_005F` | 394 | 515 | | `R32_00A2` | 295 | 456 |
| `R32_0188` | 573 | 522 | | `R32_00A3` | 226 | 616 |

A dword write: `W32_0000G` 1497.3 and `W32_005CG` 1496.9 ns per write on the Xe10 (gross, from PIT counts,
`docs/probes/KIT13-XE10-EGCF1.TXT`), 1697.7 and 1782.3 on the core at 9511e55a0
(`docs/probes/core/KIT13-CORE-9511e55a0-s3-EGCF1.TXT`), which charges two default-write classes, 1646 ns. The core's
`W32_005CG` is above the 1744 ns it posts a 0x5F write for; the Xe10's is not.

**Kit 14 step 38, the ioprobe census** (`docs/probes/KIT14-XE10-IOPRB.TXT`, core
`docs/probes/core/KIT14-CORE-beca58581-s1-IOPRB.TXT`; abs ns from `tools/hwprobe/ioprobe/ioprobe_decode.py`, ARTIC
columns). 106 of 116 rows agree within 60 ns. The rest:

| row | Xe10 | core | note |
|---|---|---|---|
| `EGC42` `EGC46` `EGC4A` `EGC4E` (0x4A2/6/A/E read) | 6310, 6628, 6924, 6755 | 5999-6002 | (a): bit 1 set, varies by session |
| `SND188` `SND18A` read | 919, 925 | 811 | |
| `SND188W` `SND18AW` write | 998, 998 | 830 | |
| `IDED0` `IDED1` (0x640/0x641 byte read) | 461, 458 | 801 | |

The last two disagree with earlier captures: `docs/probes/XE10T-XE10.TXT:328` prices R8_0188 at the default class
(art 254-256 per 1024, as R8_005C), and `docs/probes/KIT1-XE10-IDEPROBE.TXT:46` reads 0x640 in the PIT time of
0x64E (`:50`). Nothing in either run records the OPNA's busy flag or the IDE bank (0x432), so the rows are not
modelled. Kit 15: 0x188, 0x18A, 0x640 and 0x641 again, each with 0x188 bit 7 and 0x432 printed, in the same
boot as R8_005C.

**Kit 15 step 19** (`docs/probes/KIT15-XE10-IOPRB2.TXT:26-36`, ARTIC ticks per 1024 reads; about 3.18 ns per
tick per read), with the OPNA busy flag clear (`s188=03`) and the IDE bank 0 (`b432=00`):

| port | Xe10 | ns | core | ns |
|---|---|---|---|---|
| 0x5C | 279 | 887 | 267 | 849 |
| 0x188, 0x18A | 332 | 1055 | 271 | 862 |
| 0x640, 0x641 | 170 | 540 | 267 | 849 |

This confirms kit 14's SND188 and IDED0 under known state: 0x188/0x18A read about 170 ns slower than the default
class and 0x640/0x641 about 350 ns faster.

**The conflict, by session** (gross ARTIC ticks per 1024 byte reads; each figure includes its loop):

| capture | loop | default | 0x188 | 0x640 |
|---|---|---|---|---|
| `docs/probes/IO.TXT:24`, `:138`, `:174` (09-24) | `in`, `jmp`, `dec`, `jnz` and dispatch | 300 | 301 | 301 |
| `docs/probes/XE10T-XE10.TXT:288`, `:328` (11-01) | eight `in` unrolled | 254 | 254 | - |
| `docs/probes/KIT1-XE10-IDEPROBE.TXT:50`, `:46` (11-07) | ideprobe | 291 | - | 290 |
| `docs/probes/KIT14-XE10-IOPRB.TXT:35`, `:149`, `:185` (12-19) | `in`, `dec`, `jnz` | 272 | 310 | 164 |
| `docs/probes/KIT15-XE10-IOPRB2.TXT:26`, `:28`, `:32` (12-20) | `in`, `loop` | 279 | 332 | 170 |

- OPNA BUSY and the IDE bank are ruled out: XE10T's sections record `opna_status=03` and `bank432=00` too.
  The CAL and control rows match, so CPU speed is unlikely. Both clocks agree, so the method is not the cause.
- Kit 14 splits the OPNA block (`docs/probes/KIT14-XE10-IOPRB.TXT:149-158`). 0x188 and 0x18A, which reach
  the YM2608, are slow. 0x18C and 0x18E, closed and answered FF by the board, read at the default. The extra
  cost is the chip's own read cycle in that session.
- The word read at 0x640 is fast in every session: `docs/probes/IDELAT-clean.TXT:31` reads 193 against
  0x064E's 300 (`:28`), and `docs/probes/XE10T-XE10.TXT:475` gives 572 ns a word with DRQ. In kits 14 and 15
  the byte read runs at the word's cost.
- R32_0188 (`docs/probes/XAUTO-XE10-IOK.TXT:60`, 573) decides nothing, since R32_005D at a default port reads
  572 (`:68`).
- No single mechanism fits.
  - An extra per-device cost on an `in` that follows a non-I/O instruction (as T112) fits 0x188, XE10T
    against kits 14 and 15. It does not fit 0x640, where the old shapes have more non-I/O instructions and
    are slower.
  - A change of session state between 11-07 and 12-19 fits both. (The RAM change, `bda0401` 00 to 70, falls
    between 11-02 and 11-07, so it is not this change.)
- References give no per-port timing. NP2kai charges each I/O one `iocore.busclock` (`io/iocore.c:645`) and
  routes only the word read at 0x640 to IDE (`io/iocore.c:758-759`). MAME models only the 0x5F wait
  (`src/mame/nec/pc9801.cpp:759-763`).
- Observable only as speed. OPNA drivers poll 0x188 before each write, so +170 ns a poll is under 0.2 % of a
  frame. IDE PIO reads words, which are already 496 ns (`IO_NS_IDE_W16`), and no known code reads the data
  port a byte at a time.
- **Options.** (A) Price the 0x640/0x641 byte read at `IO_NS_IDE_W16` in Xe10 timing. That is one case arm,
  adds no latency, and is pinned by a fail-first row in `tb_pc9821_io_latency_profile`. (B) Give 0x188/0x18A a
  class 170 ns over the default. That adds guest-visible latency, so it is a trade. (C) Make B a cost only
  after a non-I/O instruction, beside T112. (D) Leave both.
- **Recommended:** D until kit 16. Then A if kit 16 reproduces kits 14 and 15 in every loop shape, and B or C
  raised as a trade.
- **The 0x188 value.** The core's 0x18A reads 0F as found where the Xe10's reads 00
  (`docs/probes/core/KIT14-CORE-beca58581-s1-IOPRB.TXT:152`, `docs/probes/KIT14-XE10-IOPRB.TXT:152`). The 0x188
  bits 6:2 echo then gives `s188=0F` (`docs/probes/core/KIT15-CORE-ef429141d-s10-IOPRB2.TXT:32`). The echo is
  right, but which address the latch held is not known.

**Kit 16 (`XE10T /IOPRB3`, unattended, core first; no BIOS call, no IDE command, no 0x640 word read without
DRQ; each window is 1024 reads under `cli`):**

1. Ports 0x5C, 0x188, 0x18A, 0x18C, 0x640, 0x641, 0x642 and 0x64E, each in five loop shapes:
   - XE10T's eight `in` unrolled;
   - `in`, `loop`;
   - `in`, `dec cx`, `jnz`;
   - the 97a74b8bf ioprobe loop;
   - `in`, K `nop`, `loop` for K = 1, 2, 4 and 8.
2. 0x5C and 0x188 alternated back to back, in both orders, 512 pairs.
3. 0x18A read once as found, then 0x188. Then 0x188 <- 07, 0E and 0F in turn, each followed by one 0x18A
   read and one 0x188 read.
4. 0x063F and 0x043B read, and the ID line, to record the CPU mode.

**Kit 14 step 43** (`XE10D /EGCH`): the state-C word row at 0x04A0.

- **The word read at 0x04A0 costs one floor read.** `H16_04A0C` (`in ax,dx`, state C) takes 34 961 ARTIC ticks
  in its shortest chunk of 16 384 reads, the byte floor `H8_04A8E` 34 979 (`docs/probes/KIT14-XE10-EGCH.TXT`).
  The core charges one even-read class for the word too: 32 907 against 32 625
  (`docs/probes/core/KIT14-CORE-beca58581-s1-EGCH.TXT`), about 6 % under the machine on both rows.

**Kit 15 step 22 and the attended `RUNEGCH 1`-`3`** (`docs/probes/KIT15-XE10-EGCH.TXT:219`,
`H8_04A8E chunks=64 art=2284542 cmin=35052`; `KIT15-XE10-ATT-EGCH1.TXT`-`EGCH3.TXT`): the floor row's shortest
chunk is 34 951-35 052 ticks, `H16_04A0C` 34 965-35 123, and the 0x04A2 rows 35 057-36 998 (state E is the
slowest in EGCH3). The core reads 32 897 and 32 604 (`docs/probes/core/KIT15-CORE-ef429141d-s10-EGCH.TXT:219`,
`:284`): 6-7 % under the machine, as in kit 14. No EGCH row froze (`docs/dev/pc9821-port-status.md`, the EGC
file reads).

**Done when:** the (c) rows have a class per byte position with a fail-first case, and the split-word second
cycle of (b) is priced once the fork reports a split.
