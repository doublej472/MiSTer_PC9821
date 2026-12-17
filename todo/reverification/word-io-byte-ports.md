# 16-bit word I/O at byte ports: what XE10T `/AUDIT` and `/AUDIT2` leave open.

- Status: **VERIFIED (HW)**
- Theme: reverification

**VERIFIED (HW)** for the terminated set, **CAPTURE-PENDING** for the points below. Word `IN` is measured
(`docs/probes/XE10T-XE10-AUDIT.TXT`) and `pc9821_iobus.sv` follows it (`xe10_term_class`: PLUS
0x30-0x36/0x40-0x46 even and 0x7C answer P with high byte FF, MINUS 0x20/0x22/0x26, 0x60-0x6C,
0x70-0x76 even, 0x7A, 0xA0-0xA8 even, 0xAC answer high byte 00; P+1 never fetched; applied only
when port bits 11:10 are clear; `tb_pc9821_iobus_word_term`). Kit 2's `/AUDIT2`
(`docs/probes/KIT2-XE10-AUDIT2.TXT`; core: `docs/probes/core/KIT2-CORE-AUDIT2.TXT`) settled word
`OUT` (both bytes written) and the other word-read classes. Open: (c) whether
`in ax,20h`/`22h`/`7Ch` fetch P+1. The captured rows cannot tell: P+1 reads the same value as
the terminated fill (`W0020 b0=FF b1=00 w1=00FF`, `W0022 b0=EF b1=00 w1=00EF`,
`W007C b1=FF w1=FFFF`), and the timing rows do not discriminate either (even the split control
0x0A costs the same as a byte read, `T000A n=1024 b=2027 w=2027`; 0x7C/0x20/0x22
`b=2026/2027 w=2027`), so the timing route is closed. 0x7D is open bus, so 0x7C cannot be told
apart by value and its answer is the same either way (no guest-visible difference; leave as is).
0x21/0x23 are writable DMA bank latches that read back the low nibble
(`docs/probes/RDBACK.TXT:153-154`, `port=0021 before=00 wrote=A5 after=05 back=00`), so a
sentinel in P+1 does tell: with 0x21/0x23 = 05, a split word at 0x20/0x22 reads 05FF/05EF, a
terminated one 00FF/00EF. If the machine splits, the core's MINUS entries 0x20 and 0x22 are
wrong (they would read 0x21/0x23's latch). (d) whether the termination's qualifier is NP2kai's
`!(port & 0x0c00)` (`io/iocore.c:725`, `:798`; tables `io/iocore16.tbl`). Measured: bit 10 alone
suppresses it (`W0422 b0=FF b1=FF w1=FFFF`, low byte 0x22 is MINUS and would read 00FF;
`WA460 b0=40 b1=FF w1=FF40`, low byte 0x60 MINUS). Bit 11 alone and bits 11+10 are unmeasured.
`W0C24` (`b0=5C b1=FF w1=FF5C`) cannot show it: low byte 0x24 splits on the machine anyway
(`W0024 b1=0E w1=0EFF`) and 0x0C25 reads FF, and the built-in sound need not be enabled (0x0C24
is live as 5C, 0x0C2B 40, 0x0C2D 0F with Sound "not used",
`docs/probes/XE10CFG-XE10-CFG0.TXT:37-39`). Dead ports with a MINUS low byte answer it: a
terminated word reads 00xx, a split one FFxx. (e) bytes the rows read that the core answers
differently. 0x35 reads `B8` on the machine in every capture (24 `0035=B8` rows, `PORT 0035=B8`
in 11 more) and `BF` on the core in the kit runs
(`core/KIT2-CORE-AUDIT2.TXT:58` `W0034 b0=FF b1=BF`, `core/KIT1-CORE-rc-e6db0f05-s3-CFG0.TXT`
`PORT 0035=BF`), while the older core `/AUDIT` captures read `B8`; the core's latch
`system_port_c` resets to B8 and bits 0-2 (RS-232C interrupt enables) change only by a 0x35
write or a 0x37 bit-set (`pc9821_iobus.sv`, `hit[HX_0035]: system_port_c <= lane_wdata;`,
`hit[HX_0037]`), so it is not known what sets them on the core's kit boot, nor whether the
machine's bits 0-2 hold a write at all. 0xD0 reads 0x21 on the machine (`W00D0 b0=21`), FF on
the core and in four core runs; nothing models it and no device owning it is known. 0xA46C reads
EE (`BA46C`), the core already answers EE (`pc9821_pcm86.sv`, `P_DATA ... 8'hEE`); the other
machine captures read 00/FF there (`XE10CFG-XE10-CFG0.TXT:35` FF, `KIT1-XE10-CFG0.TXT:35` 00),
so it is a state-dependent record-side read, `todo/audio/pcm86-record-mute.md`. The IDE data port read with no transfer
(0x0640 06, 0x0641 FF) is `todo/probe-corrections/xauto-split-steps.md` (c). **Affected software:** none known (the terminated set is
what a word `IN` in a driver or a `rep insw`-style probe sees; 0x20/0x22 words and the
0x08xx-0x0Cxx ports are not read as words by any known title). **Xe10 test** (extend
`tools/hwprobe/xe10t/sec_audit2.inc`, run through `XE10U.COM /AUDIT2` as before, the same binary
on the core): under `cli`, with EAX preloaded A55AC33C as `/AUDIT`'s W rows do, (1) row
`WS0020`: read 0x21 and 0x23 (as-found a, b), write 0x21 <- 05 and 0x23 <- 05, read b0 = 0x20,
b1 = 0x21, `in ax,20h` (w1), `in eax,20h` (d), b0/b1/w for 0x22/0x23, write a and b back, read
them again (RESTORE line); (2) rows `W0860`, `W0870`, `W0C60`, `W0C22` (reuse `au_words_l`, list
`a2_wlist`): b0 b1 w1 w2 d; pick another port if b0 or b1 is not FF. Record the raw values.
Results: (1) w1 `05FF`/`05EF` and d `05EF05FF` = split, drop 0x20 and 0x22 from the MINUS list;
`00FF`/`00EF` = termination confirmed, nothing changes. (2) w1 `00xx` on a row = terminated with
that bit set, so the qualifier is narrower than bits 11:10 (use only the bits that suppressed
it); `FFxx` on all four = bits 11:10 either suppress, as the core does. For 0x35: add a row that
reads 0x35, writes 0x37 <- 01, 03, 05 one at a time (bit-sets of bits 0-2 only; never 06/07, the
buzzer mute) reading 0x35 after each, then 0x37 <- 00, 02, 04 and reads again; the same row on
the core. A machine that never leaves B8 = bits 0-2 do not hold on the Xe10 (the core's latch
must not either); a machine that holds them but reads B8 at the DOS prompt = the core's kit boot
sets them where the machine's does not (find the writer with the debug UART's port log). Read
0xD0 once at the DOS prompt on a cold boot and again after a software reboot to see if it is
state.
Two limits of the `/AUDIT2` method itself: the T rows are not a fetch test (8-bit devices sit on
alternate byte lanes, so a word IN at an even port can return P and P+1 in one 16-bit cycle, and
0x0A is "split" only in NP2kai's table), and `xe10t_decode.py`'s word-OUT shapes fall through to
"dropped" without checking that nothing landed (WO000A cannot report both bytes at P). The
current Xe10 rows classify correctly; the decoder requires `x1 x2 = 3C C3` and an unchanged IMR
for "dropped" and reports "other" otherwise before any new run is decoded.
Part (c), the T route, stays closed because the Xe10 shows w = b at every port, the control
included.
**Done when:** (c) and (d) have their rows in `docs/probes/` (machine and core), and
`tb_pc9821_iobus_word_term` asserts the measured high bytes: for (c) `in ax,20h` and `in ax,22h`
with 0x21/0x23 = 05 answer the machine's high byte (fails before a fix if the machine splits, as
the core would answer 00FF); for (d) the 0x0860/0x0C60/0x0C22 words answer their rows. (e) 0x35
has a model (what sets bits 0-2) or a reason to leave it, and 0xD0 is modelled or recorded as
unexplained.
