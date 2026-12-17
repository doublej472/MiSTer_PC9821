# YM2608 register read map: the lost-interrupt state of the kit-1 YM29 run.

- Status: **CAPTURE-PENDING**
- Theme: audio

The read map both kits measured is implemented (`src/opna/pc9821_opna.sv`
`reads_ff_closed`: with 0xA460 bit 0 clear 0x10-0x1F, 0x22, 0x29 and 0xB4-0xB7 read FF and every
other select from 0x20 to 0xFE echoes, 0x00-0x0D 00, 0x0E/0x0F FF, 0xFF 01; with it open every
select 0x10-0xFE echoes; `docs/probes/KIT1-XE10-YM29.TXT` READMAP/RD29,
`docs/probes/KIT2-XE10-OPNA4.TXT:126-166`; `tb_pc9821_opna_kit1`). Still open: in the kit-1 YM29
run (`docs/probes/KIT1-XE10-YM29.TXT`, boot order OPNAPRO, PEGCRD, YM29:
`tools/hwprobe/xe10kit1/mkkit1.py` step "sound") the first Timer A window took ONE interrupt
whose handler read status 7C (`IRQ v29=1F n=1 st_end=01 st_isr=7C`, bit 0 clear: not the timer
flag), then every later window took none (`n=0`) while the polled flag kept rising
(`POLL flags=21`) and the slave IRR bit 4 was never seen set (`ir4=0`, `irr_or=88`). The
fresh-boot v2 run (`docs/probes/YM29B-XE10.TXT`) took 21 per window (`n=21`, `ir4=19..21`), the
machine's v3 read map is the same. None of these runs measures the 0x29 gate (their closed 0x29
writes were dropped, `XAUTO2-XE10-OPNIRQ1.TXT` CB); only the lost-interrupt state is in question
here. The core's committed kit-1 run takes 21 per window at every 0x29 value, 1F included
(`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-YM29.TXT`): the core does not reproduce the loss.
The handler's `st_isr=7C` is also `todo/audio/opna-busy-write-loss.md`'s open +0 status bits 6-4. **Best-supported
cause (hypothesis, not measured):** the Xe10's IRQ12 is a level OR of the timer flags and the
ADPCM-B BRDY/EOS flags and the slave 8259 is edge triggered, so a flag that holds the line high
lets one entry through and no later edge (`XAUTO2-XE10-OPNIRQ1.TXT` RN29/RO29: 0x188 bit 3
(BRDY) set, slave IRR 10 then 00 with the line still high; `tools/hwprobe/xe10t/README.md`
"/OPNIRQ": "after an entry the IRR bit stays 0 while the line stays high (the 8259A's edge
mode)"; the core's `brdy.* HOLD` is that behaviour). OPNAPRO's last open 0x18C read leaves bit 3
set (`KIT1-XE10-OPNA.TXT` STATUS3 `C1 0188=0A 018C=0A`) and the 0x188 bits 3:2 echo that read
(`pc9821_opna.sv`, comment at "THE 0x188 READ'S BITS 3:2"), so an ADPCM-B flag left by OPNAPRO
is the candidate holder; the 7C in `st_isr` is an unexplained status with bits 6:2 set. Unknown:
which program leaves it (OPNAPRO or PEGCRD), why `BASE st=00` shows no held flag, and why the
core's run of the same kit does not hold. NP2kai/MAME/ymfm give no help (none models the level
hold across an edge-triggered PIC with the extension closed). **Xe10 test (extend
`tools/hwprobe/ym29`, v4; no existing section covers it; `XE10Q /OPNIRQ` RO29/RN29 measure the
hold but not after OPNAPRO/PEGCRD):** (a) add a PRE block before the windows: with IR12 masked
at the slave and 0xA460 bit 0 temporarily set (restored after), read 0x188, 0x18C and the slave
IRR (OCW3 0A) 8 times over about 10 ms, and report the IRR bit 4 level, 0x188/0x18C bits 3:2,
then write 0x110 <- 80 (IRQ reset) open and read the same again; (b) run on fresh boots, ONE
program per boot then YM29 v4: no earlier program (control), OPNAPRO, PEGCRD, and OPNAPRO then
PEGCRD (the kit-1 order); record per window `n`, `st_isr`, `ir4`. Meaning: the loss reproduces
after OPNAPRO with PRE showing 0x188/0x18C bit 3 set (the line level comes from the OPNA
flags, not from IRR: an edge-triggered IRR reads 0 for a line that rose, was acknowledged and
stayed high, so `ym29.s`'s MASKED histogram and `ir4` show edges since the last ack, not the
level, and its comment is corrected; PRE then resets every flag, 0x27 <- 30 and 0x110 <- 80, and
checks that a newly started timer sets IRR bit 4), and 0x110 <- 80
restores the entries: an ADPCM-B flag held the level, the core must hold it likewise after
OPNAPRO's sequence (it currently does not); the loss reproduces with PRE clean (line low): the
hold is elsewhere (0x110 residue or PEGCRD), so bisect with the PRE block across the other kit
steps; no loss in any order: the kit-1 state needs the earlier kit steps, run the whole kit-1
step list and compare. The IRR bits are edge-latched (slave IRR bit 4 shows only a rise the PIC
latched), so `ir4=0` with the line already high says nothing about the level: the re-run forces
a fresh edge before it reads the IRR.
**Done when:** the probe names the program and the flag that left the
line held, and the core reproduces that state after the same port sequence; the fail-first bench
replays that sequence (the OPNAPRO ext writes, or what the capture names) and expects, from the
capture, one entry then none with the timer flag rising and slave IRR bit 4 clear, failing on
the current core's 21 entries.
