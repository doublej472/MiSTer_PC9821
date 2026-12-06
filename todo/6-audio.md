# 6. Audio: OPNA/SSG/ADPCM

78. **PC-9801-86 PCM: the `0xA46A` and `0xA468` reset values.** **CAPTURE-PENDING.** The core resets
    the DAC control to NP2kai's `0x32` (`src/pcm86/pc9821_pcm86.sv`, `dactrl <= 7'h32`; NP2kai
    `sound/pcm86c.c:97` `pcm86->dactrl = 0x32`) and `0xA468` to `0x00` (NP2kai memsets the block;
    MAME `pc9801_86.cpp:221` `m_pcm_ctrl = m_pcm_mode = 0` resets the mode to 0, so the two
    references disagree). `0xA46A` reads through the Xe10's `(v | 80) & F7`
    (`docs/probes/XAUTO2-XE10-PCMK.TXT` DACRB, `tb_pc9821_pcm86` "0xA46A reset dactrl"), so the core
    reads `B2`. Every Xe10 capture reads `0xA46A = B0` and `0xA468 = 08` (PCMK COLD
    `a466=4141 a468=0808 a46a=B0B0`; `docs/probes/KIT1-XE10-CFG0.TXT:34` and the ten
    `XE10CFG-XE10-CFG*.TXT` rows except CFGSNX, where Sound "used" makes the ports read `FF`), so
    the machine differs from the core in `0xA468` (bit 3 set) and in `0xA46A` bit 1 (`B0` is a
    stored `0x30` or `0x38`; the read-back hides bits 7 and 3). `B0` is the format field 3 with bits
    2:0 = 0; the core's 0x32 has bit 1 set. But every one of those reads is at a DOS prompt, after
    the ITF/BIOS or a driver may have written the ports (the ITF's sound code, `docs/bios-setup.md`
    "The built-in sound", writes `0xA460` only on the codec path; whether it writes
    `0xA468`/`0xA46A` is not established). The `0xA468 = 08` is a bit-3 write by something before
    DOS or the power-up state; NP2kai `cbus/pcm86io.c:91` treats a 0->1 edge of bit 3 as the buffer
    reset. Affected software: none known (the DAC format is written by every driver before use; only
    a program that plays without writing `0xA46A` would show the reset format). The effect on the
    core: the format of a first play with no `0xA46A` write (format 3 vs 3 with bit 1 set) and a
    `0xA468` read before any write. **Xe10 test (capture needed).** A boot-sector program (no DOS,
    no driver, run straight from the boot floppy or hard-disk boot record; the repo's probes are DOS
    `.COM` files, so a boot-sector variant of `tools/hwprobe/xe10t/sec_pcmk.inc` COLD is new work)
    that, on the first instructions after the BIOS hands over, reads `0xA466`, `0xA468`, `0xA46A`
    twice each (as COLD does, `sec_pcmk.inc` "COLD: 0xA466, 0xA468, 0xA46A read twice each") plus
    `0xA460`, before any write, and prints the six bytes in hex on the text screen (read by eye)
    after a power cycle (cold start, not a reboot; repeat after `RBOOT` to compare a software
    reset). Sound "not used" (the machine as found). Then, still in the same boot sector, write
    `0xA468 = 00`, read `0xA46A`, and write `0xA46A = 32` and read it back, to show what the
    read-back does with the core's value. Meaning: `A468=08 A46A=B0` straight after the BIOS means
    the BIOS (or the power-up state) holds them: set the core's reset to `0x08` / `0x30` (and decide
    whether that reset value counts as the bit-3 0->1 edge NP2kai treats as the buffer reset; check
    `tb_pc9821_pcm86_bufrst`); `A468=00` and `A46A=B2`-reading (`0x32`/`0x3A`) means a DOS-side
    driver wrote `08`/`30` and the core stays; `FF`/other means the BIOS reads a different board
    state and the item needs another capture. A reboot differing from a power cycle separates the
    BIOS's write from the hardware reset. **Done when:** the cold-start `0xA466`, `0xA468` and
    `0xA46A` reads are captured as above and committed under `docs/probes/`, and the reset values
    follow them; `tb_pc9821_pcm86` and `tb_pc9821_pcm86_fifo` (the reset-value asserts "0xA46A reset
    dactrl" and `rb !== 8'hB2`) are changed first to the captured values and fail before the RTL
    change; the same binary on the core produces the same bytes.

155. **OPNA BUSY, write loss and the 0x188 read details.** **CAPTURE-PENDING** (the read details).
    The real Xe10's XE10T `/OPNA2` run (`docs/probes/XE10T-XE10-OPNA2.TXT`; the same binary on the
    core: `docs/probes/core/XE10T-CORE-rc6-s3-OPNA2.TXT`, `XE10T-CORE-opnasafe-OPNA2.TXT` and
    `-run2.TXT`) measures the BUSY rule over 128 write phases per class. An ADDRESS write is never
    busy (first poll clear 128/128). Every DATA class is bimodal: FM 0x30/0x40/0xA0/0xB0, key 0x28,
    SSG 0x08, rhythm 0x10/0x11, ADPCM-B 0x100 and extended FM 0x130 read clear at the first poll in
    72.7-82.0% of trials (about 75%), and otherwise stay busy for 28-29 polls, 28.5-30.1 us from the
    write (about 25 us of BUSY, the YM2608's 192-master-clock busy; ymfm ym2608::write_data
    `ymfm_set_busy_end(32 * m_fm.clock_prescale())`). A write made DURING BUSY is lost on the
    machine: B2B_TMR/B2B_TMR3 (timer A loads 0x24/0x25, and on B2B_TMR3 the 0x27 start, with no BUSY
    poll) lost one or both loads in 7/8 and 8/8 trials and the start in 6/8. The core shows BUSY
    only once its 128-word write queue is half full (`pc9821_opna.sv` `wrq_busy`,
    `tb_pc9821_opna_busy`), so it is never busy in these rows (first poll clear 100%, faster than
    the machine's 25% tail) and never loses a write (the queue): more lenient by design, so a guest
    that writes during BUSY works on the core and can lose writes on the machine. The flags stay
    coherent with the queue's lag: the timer flag reset acts at the guest's write (`host_clr_tmr`),
    as do the 0x29 IRQ enables (`irq_en`, `tb_pc9821_opna_irq29_write`, T100), and a status read
    waits while a queued ADPCM-B control/flag write has not reached the chip (`io_rd_hold`,
    `tb_pc9821_opna_flagsync`; the stall is `docs/trade-candidates.md` T77, accepted). The machine
    needs 2-3 status reads (6.51 us median) after a 0x27 reset before the flag reads clear
    (FR_TMRA/FR_TMRB `reads=2/3/3`); the core's first read is clear (2.03 us): faster, left. IRQ12
    leaves the slave IRR when the flag reset lowers the line (`tb_pc9821_opna_xe10_rows`). The
    probe's TMRB_FF start-to-flag (42.7 us on the machine, 89.9 us on opnasafe) is the free-running
    /16 timer-B prescaler's phase, which the probe's own loop locks (the machine's i=2..7 sit at
    101-105 PIT): the core's loop is shorter because it never waits on BUSY, so the next step is
    farther away; the start itself acts within the machine's slowest trial
    (`tb_pc9821_opna_xe10_rows` TMRA_3FF/TMRB_FF). Timer A's rate: the decoder's 1-64-count fit
    reads 17.941 us/count on the machine against 18.03-18.08 on the core, but the machine's
    1024-count B2B trials take 18.48-18.52 ms (18.05 us/count, nominal 18.029), so no rate
    difference is shown. In the core: (a) the 25% BUSY tail is NOT modelled: the core keeps the
    common case and stays faster, never slower (`docs/policies.md` "Fixed design decisions"); (b)
    the timer registers act at the guest's write, not behind the write queue: 0x24, 0x25, 0x26 and
    0x27 bits 3-0 (loads and enables) are latched by the glue on the accepted write and drive jt12's
    timers through the flag-reset seam (`pc9821_opna.sv` `host_tmr`, `src/opna/LICENSE-SCOPE.md`),
    as the flag resets do, while 0x27 bits 7-6 (the CH3 mode) stay in the queued copy, ordered with
    the FM writes ahead of them. A 1-count start behind a polling driver's loaded queue reaches its
    flag 14.2 us (A) and 283.8 us (B) after the write, inside the machine's slowest TMRA_3FF/TMRB_FF
    trials (`tb_pc9821_opna_xe10_rows` TMRQ; TMRQ_RUN keeps the chip's reload-at-overflow rule for a
    load written while running, TMRQ_MODE the CH3-mode order). The timer-at-write rule is the
    references' (ymfm `engine_mode_write`, NP2kai `opna_settimer`), and kit 2's `/OPNA4` confirms
    (b) on hardware (`docs/probes/KIT2-XE10-OPNA4.TXT`, `docs/probes/core/KIT2-CORE-OPNA4.TXT`): a
    1-count Timer A start after 0, 8, 32, 64 and 128 BUSY-polled FM writes reaches its flag
    30.5-35.4 us (median) after the write on the machine at every burst length and 11.8-18.3 us on
    the core, likewise flat, about 20 us earlier (the decoder's "within" verdict for the core only
    checks the upper bound). Each BUSY-polled data write in a burst takes 31.6-32.2 us on the
    machine and 2.1 us on the core at n = 8 rising to 25.4 us at n = 128 as the queue fills: the
    documented leniency. The +0 status bits 3:2 are the EOS and BRDY bits of the last 0x18C read
    made with the extension open, a closed 0x18C read leaving them
    (`docs/probes/XAUTO2-XE10-OPNIRQ1.TXT` and `-OPNIRQ2.TXT`, 242 of 248 sample pairs, the rest the
    RE rows that read 0x18C between samples; `pc9821_opna.sv` `xs_eb` (`xs_eb_q <= op_dout[3:2]`),
    `tb_pc9821_opna_opnirq`, `tb_pc9821_opna_kit1` STATUS3). **Open, for lack of a rule:** the +0
    status bits 6-4 and the as-found +2 read; the core's +0 read is
    `{wrq_busy, op_dout[6:4], op_dout[3:2] | xs_eb, op_dout[1:0]}` (`pc9821_opna.sv`
    `2'b00: io_dout = ...`), so its bits 6-4 are jt12's, and `docs/user/troubleshooting.md` lists
    the three read-back details under Known issues meanwhile.
    - Machine facts. Bit 5 reads set at +0 in `X IDC st=27` (`XE10T-XE10-OPNA2.TXT:28-29`, ext
      closed and open alike, after the SSG 0x0B writes; the as-found `ID st=03` just before has it
      clear), B2B_SSG `st=A3/A7/A5/A9` (`:421-422`), B2B_TMR i=0,1 `st=29` (`:429-430`; i=2.. read
      `01`, so it is transient) and kit 2's `S3A_A0 st188=29` (`KIT2-XE10-OPNA4.TXT:168`) beside
      `st18C=09` read in the same step (bit 5 at +0 only); the core reads `st=03` in
      `IDC` (`XE10T-CORE-opnasafe-OPNA2.TXT:28`). Bit 6 is never set in any capture; bit 4 never.
      Nothing records which write or select turns bit 5 on at +0.
    - References. The YM2608 die (YM2608-LLE `fmopna_impl.c:5656-5704`) answers the +0 read
      (`read0`) with only BUSY, timer B, timer A, and the +4 read (`read2`) with those plus EOS (bit
      2), BRDY (bit 3), ZERO (bit 4) and `ad_start_l[0]` (bit 5, ADPCM-B started/playing); bit 6 is
      never driven. ymfm names them `STATUS_ADPCM_B_EOS/BRDY/ZERO/PLAYING` = 0x04/0x08/0x10/0x20
      (`ymfm_opn.h:493-496`) and returns only A/B/BUSY from
      `ym2608::read_status` (`ymfm_opn.cpp:1040-1046`). NP2kai returns `s.status` at +0
      (`board86.c:54-58`). So +0 bits 5:2 on the machine come from the -86 board's merge of the +4
      status, not from the chip's +0 read.
    - Evidence for bit 5 as ADPCM-B "playing": the machine's `0x18C` reads in `ADPCMB2-XE10.TXT`
      (`R` rows) carry 0x20 while a feed plays (`R 21..24`, `31..34`, `41..44`, 28 rows each). A
      hypothesis the test below decides: +0 bits 5:2 are the last open +4 read's bits 5:2 (the
      existing bits 3:2 rule extended to ZERO and PLAYING); a +4 read's own bit 5 would then be the
      value the NEXT +0 read shows.
    - As-found +2. The machine reads 00 on a fresh boot (`docs/probes/KIT1-XE10-OPNA.TXT:8`, two
      reads, and `XE10T-XE10-OPNA2.TXT:27` `d=00`); the core reads 0F (`opnasafe` `d=0F`) because
      the boot path's select/data writes are in its shadow. SSG register 7 as found reads 00 on the
      machine (`KIT1-XE10-OPNA.TXT:16`), against the references' reset seed BF. Also not modelled,
      by choice: the die's select synchronizer (a data write under about 1.5 us after its select
      becomes the address) and its pending level/key word, dropped by ANY select within one 9 us
      turn (XE10T `/OPNA3`, YM2608-LLE; `docs/pc9821-port-status.md` "Write timing at the YM2608"):
      the queue's 27 us rhythm drain keeps every write a BUSY-honouring driver makes, and only
      out-of-spec sequences differ. The LLE-predicted `/OPNA3` follow-ups (a timer-B select race
      read on the PIT; the 0x18-data to 0x19-select gap swept 1-16 us) would pin it. **Affected
      software:** none known (a driver that reads +0 for anything but BUSY and the timer flags, or
      that depends on the as-found +2, has not been found; the sound is unaffected). **Xe10 test
      (new opt-in section `STAT` in XE10T, modelled on `tools/hwprobe/xe10t/sec_opna2.inc`, with a
      `ROW`/`X` format; no `/OPNA2` section exists for this yet):** run from a freshly booted DOS
      prompt, 86 board at 0x188, the built-in YM2203 off, noting the BIOS setting in the run notes.
      (1) Cold reads before any write, every access `in` only, each twice with a PIT stamp: +2, +0,
      +4, +6 with 0xA460 bit 0 clear (as `KIT1` OPNA), then the same with it set; this repeats the
      as-found +2 and adds +4/+6 on a fresh boot. (2) Echo pairs, extension open: for each state S
      below, read +4 then +0, +0 then +4, and +4,+4,+0 (three orders), 8 repeats: S0 after a 0x100
      <- 01 reset and 0x110 <- 1C; S1 timer A running (0x24/0x25 <- 3FF, 0x27 <- 15) with its flag
      set; S2 ADPCM-B playing (the `adpcmb2` TIMED feed: 0x100 <- A0 after the level and limit
      setup); S3 the same after playback ended (EOS set); S4 after 0x110 <- 80 (EOS reset) and 0x29
      <- 1F then 00. (3) A select sweep: writing selects 0x00, 0x07, 0x0B, 0x10, 0x20, 0xFF to +0
      and reading +0 (bit-5 trigger: `IDC` showed it after those selects/writes), recording the
      reads 0, 1, 2 us and 100 us after. Record per read the byte, the PIT stamp and the preceding
      access. Outcomes: +0 bit 5 equals the prior +4 bit 5 in every pair, any order -> the echo rule
      extends to bits 5:2 (the core latches `op_dout[5:2]`, or the ZERO flag's bit 4 if S-states
      show it); +0 bit 5 set with no prior +4 read -> it is the chip's own ADPCM-B started state
      merged at +0 (the core drives `{wrq_busy, 1'b0, playing, ...}` from the ADPCM-B core instead);
      bit 6 or bit 4 ever set -> a rule of its own, named by the state that sets it; +2 at power-up
      00 on repeat cold boots -> the core's shadow reset must seed 00 (and SSG 7 as found 00) rather
      than the boot path's 0F. **Done when:** the STAT capture is in `docs/probes/` (and the core's
      run of the same binary in `docs/probes/core/`), the rule it shows is implemented with
      fail-first rows in `tb_pc9821_opna_opnirq` / `tb_pc9821_opna_kit1` whose expected bytes are
      the capture's, the first +2 read after power-up is 00 where the capture says so, and the Known
      issues line in `docs/user/troubleshooting.md` is trimmed to what remains; or the owner accepts
      the Known issues line as final.

174. **MIDI wire capture of the MPU card.** **CAPTURE-PENDING.** The MPUTEST runs on the Xe10's
    original MPU-PC98 played correctly into an SC-88 Pro (a listening check, every labelled section
    as described), but what reached MIDI OUT was not recorded. Open: whether 0xFF and 0x3F send the
    all-notes-off bursts NP2kai's MPU-PC98II model sends (the capture's long wait after a UART-mode
    0xFF is the unACKed exit's ACK-poll timeout (the UART-mode exit below), not a busy period, so
    nothing in it shows a burst), how many of the 200 blind `/RAW` bytes reach MIDI OUT, and whether
    the running-status 0xD0 stream is byte-exact. Evidence about the older card only (the UART-mode
    exit below). *Core now:* `pc9821_mpu.sv` pushes 16 x `Bn 7B 00` through the TX queue
    (`tx_push_burst`, `tx_push_byte`: `(8'hB0 + {4'd0, burst_ch}) / 8'h7B / 8'h00`) for 0xFF and for
    0x3F, and none for the UART-mode 0xFF. *Sources:* NP2kai `cbus/mpu98ii.c`
    `sendmpureset` (:247-258) is called by `mpucmd_3f` (:471-477) and `mpucmd_ff` (:627-634);
    DOSBox-X `mpu401.cpp` sends none; the Roland MPU-401 Technical Reference Manual names no MIDI
    OUT bytes for either command. So the burst is NP2kai's behaviour only, and no hardware source
    settles it, nor the `/RAW` loss count (the capture holds
    `RAWW n=00C8 t=00004C st=FF`, `docs/probes/MPUTEST-XE10.TXT:69`: the 200 writes took 76 ticks of
    3.255 us, so the card's DRR and queue, not the line, paced them; the survivors show only on the
    wire). Software affected: none known; the burst only silences stuck notes after a reset, and a
    card that sends none leaves a synth's held notes sounding. *Xe10 test (no new probe; MPUTEST
    already has the sections).* Cable the MPU-PC98's MIDI OUT to a USB-MIDI interface on a Linux
    host (or any raw MIDI capture; the SC-88 Pro may stay on the thru). Run 1: on the host
    `amidi -p hw:N,0,0 -a -c -r WIRE1.BIN` (`-a -c` keep 0xFE/0xF8), then on the Xe10 in plain DOS
    with no MIDI driver `RUNMPU BYTES` (= `MPUTEST /BYTES /O:MPUBYTES.TXT`); stop amidi after
    `MPUTEST /BYTES DONE`. Run 2, a fresh capture: `RUNMPU` (= `MPUTEST /RAW /O:MPUTEST.TXT`, about
    75 s, the default flow) into `WIRE2.BIN`. Record both `.TXT` files and both `.BIN` files under
    `docs/probes/`, then
    `python3 tools/hwprobe/mputest/mputest_decode.py MPUBYTES.TXT --wire WIRE1.BIN` (and
    `MPUTEST.TXT --wire WIRE2.BIN`). Reading: the verdict `matches model manual` (byte-exact or
    message-level) means the card sends the bursts at 0xFF and 0x3F, as the core does: close the
    burst question; `matches model quiet` means 0xFF/0x3F send nothing: the burst is NP2kai's
    invention and the core drops it (a fail-first `tb_pc9821_mpu` row, expected values from the
    capture); `matches no model` means read the first-difference lines (a burst on 0xFF only, a
    different length, a lost or altered byte) and add a model to `wire()`. Message-level `messages`
    with a byte difference only means running status was re-inserted by the capture path (USB-MIDI),
    so judge the 0xD0 stream by messages. For `/RAW` the decoder lists the 7D SysEx lengths that
    survived; fewer than 200 bytes or an `(unterminated)` SysEx gives the loss count and place (the
    card's finite UART loss pattern). A card whose capture shows a burst also repeats the question
    for the MPU-PC98II (below), since this card is the older one. **Done when:**
    `amidi -p hw:N,0,0 -a -c -r` captures `mputest /BYTES` and `/RAW` on the card's MIDI OUT and
    `mputest_decode.py --wire` reads it, the captures are in `docs/probes/`, and the core's burst on
    0xFF/0x3F and the `/RAW` expectation follow the verdict with a fail-first `tb_pc9821_mpu` row
    (expected bytes from the capture).

    **The UART-mode exit (0xFF) is not ACKed: confirm it on an MPU-PC98II.** **UNVERIFIED
    (INFERRED).** The 0xFF that leaves UART mode returns the card to intelligent mode, but queues no
    ACK byte and raises no IRQ6 (`pc9821_mpu.sv` `cmd_ack`; `tb_pc9821_mpu` section 10a,
    `tb_pc9821_mpu_probe` through the `manual` model of `mputest_decode.py`). Every other command's
    ACK, the intelligent-mode 0xFF's included, is unchanged, and so is the all-notes-off burst
    question (above). Evidence: the Roland MPU-401 Technical Reference Manual (section 5.3, "The
    MPU-401 will not return an ACK ($FE) in this one case."; section 4.1), DOSBox-X (`mpu401.cpp`,
    `return; //do not send ack in UART mode`), and the Xe10's older MPU-PC98 (0 ACKs in 4 of 4,
    `docs/probes/MPUTEST-XE10.TXT`, `MPUTEST-XE10-BYTES.TXT`). NP2kai ACKs it. Programs still work:
    the UART-mode drivers checked all bound or skip the wait (DOOM's DMX code polls at most 0x10000
    and 0x7D00 status reads, FMP3 3.05 reads the data port once without waiting, MMD's install-time
    0xFF waits a bounded time and ignores the result). The card the core models, the MPU-PC98II, has
    not been measured. **Done when:** an MPU-PC98II (or MPU-401) MPUTEST capture shows the exit row
    as `ack=--` (or, if it ACKs, the decision goes back to the owner), and DOOM's and Farland
    Story's MIDI music, played on a card in the MiSTer game check with the MIDI UART output
    captured, decodes with 0 errors through `mputest_decode.py --wire`.

    **MPU-PC98 clock-to-host: where the 4-phase dither stands at each 0xE7 row.** **NEEDS
    RE-VERIFICATION** (the core's run). The dither is 4-phase on the card (the probe XE10Z's MPU
    section: every dithered row of `docs/probes/XE10Z-XE10.TXT:224-230` is a rotation of NP2kai's
    hclk_step1 row) and `pc9821_mpu.sv` runs it (`tb_pc9821_mpu_hclk`). Its ORIGIN is open: the six
    dithered rows start at rotations 0, 1|3, 3, 3, 0|2, 2, so neither 0xE7 nor 0x95 restarts it, and
    the core keeps NP2kai's counter (one phase per interval, reset only at power-on, kept across
    0xE7/0x95/0xFF), whose rotation from row to row (with the core's immediate 0x95 tick) is not the
    card's. XE10M `/MPU2`'s DITH rows (`tools/hwprobe/xe10t/sec_mpu2.inc`: E7 05, 0x95 after an
    idle, 16 FD intervals) ran on the Xe10 in the xe10-auto-2 run (its capture not yet in
    `docs/probes/`): the machine's rotation after a reset is 0, then -1, 0, 0, -1 for idles of
    0/7/13/50 ms and 0 after a second reset, identical in both runs. The core's run was SKIP
    `no_card` (the MPU was not enabled in the OSD). **Done when:** XE10M `/MPU2` is run on the core
    with the MPU on, both captures are in `docs/probes/`, and the core's phase rule follows the
    machine's rotations with a fail-first bench.

    **MPU status port: the idle byte by card model.** **CAPTURE-PENDING.** `pc9821_mpu.sv` and
    `tb_pc9821_mpu`, `tb_pc9821_mpu_system` and the `mputest_decode.py` selftest read the status
    port as NP2kai's MPU-PC98II (`ret = mpu98.status`: idle 0x80, bits 5-0 clear). The Xe10's own
    card, the older MPU-PC98, reads 0xBF idle and 0xFF while busy
    (`docs/probes/MPUTEST-XE10-BYTES.TXT:24` `PORT base=E0D0 st=BF dat=FE`, and its FIFOST rows), as
    the Roland MPU-401 sets bits 5-0. The core models the MPU-PC98II, which has not been measured
    (the UART-mode exit and the wire capture above). **Done when:** an MPUTEST run on an MPU-PC98II
    (or MPU-401) records the idle and busy status bytes, and the RTL and benches follow it (or the
    benches mask the status to bits 7-6 and the claim says the low six bits are NP2kai's).

187. **YM2608 register read map: the lost-interrupt state of the kit-1 YM29 run.**
    **CAPTURE-PENDING.** The read map both kits measured is implemented (`src/opna/pc9821_opna.sv`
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
    (`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-YM29.TXT`), so the earlier statement that the core
    lost them at 1F does not match that capture: re-check which build said it. **Best-supported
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
    after OPNAPRO with PRE showing IRR bit 4 high and 0x188/0x18C bit 3 set, and 0x110 <- 80
    restores the entries: an ADPCM-B flag held the level, the core must hold it likewise after
    OPNAPRO's sequence (it currently does not); the loss reproduces with PRE clean (line low): the
    hold is elsewhere (0x110 residue or PEGCRD), so bisect with the PRE block across the other kit
    steps; no loss in any order: the kit-1 state needs the earlier kit steps, run the whole kit-1
    step list and compare. **Done when:** the probe names the program and the flag that left the
    line held, and the core reproduces that state after the same port sequence; the fail-first bench
    replays that sequence (the OPNAPRO ext writes, or what the capture names) and expects, from the
    capture, one entry then none with the timer flag rising and slave IRR bit 4 clear, failing on
    the current core's 21 entries.

243. **Speak Board (Idol Japan) as a selectable sound board.** **UNVERIFIED (INFERRED)**. Built from
    NP2kai `cbus/boardspb.c` (no real board has been run), MAME
    `src/devices/bus/pc98_cbus/speakboard.cpp` supporting: the OSD's Sound board field (PC-9801-86
    default, or Speak Board, latched at reset) selects behaviour muxes on the one YM2608 block at
    0x188-0x18E / INT5 - 0x188 reads the merged status, 0x18A and 0x18E read back the base-bank
    register file (`spb_i18a`, `spb_i18e`), the extended bank is open from reset, 0xA460-0xA46E read
    0xFF with the 86-PCM held in reset, the 0xCC000 window serves the pack's optional Speak Board
    region (`build_pack.py --speak-rom`; without one, the -86's SOUND.ROM, as NP2kai
    `sound/soundrom.c` does), and 256 KiB of ADPCM-B RAM (`src/pc9821/audio/pc9821_adpcmb_ram.sv`)
    on the 86-PCM's SDRAM port and region (`tb_pc9821_spb_system`). The pan reaches the chip as the
    guest wrote it, so a pan-left write sounds on the left: NP2kai's `OPNA_HAS_VR` register swap is
    undone by its default output reverse (`sound/fmboard.c` `cross ^= pConfig->spb_x;`, `spb_x` = 1
    in `pccore.c`), and MAME swaps nothing (`tb_pc9821_spb_status_pan`). The board sits at its
    factory jumpers, which are NP2kai's default too: `spbopt` = 0xd1 (`pccore.c`) puts it at 0x188
    (bit 4, `boardspb.c` `s.base = ((pConfig->spbopt & 0x10) ? 0x000 : 0x100)`), on INT5 (bits 7-6 =
    3) with the ROM at 0xCC000 (bits 2-0 = 1), as MAME does. The RAM answers every chip read from
    resident words (one M10K) inside the unit's fixed read window, at every allowed clk_sys (the
    derivation in `docs/pc9821-port-status.md` "Sound", `tb_pc9821_spb_ram_stress`); the vendored
    RAM-ready wait is a safety net the adapter's assertion says is never used
    (`tb_pc9821_spb_ram_wait` observes it with the assertion lifted). The decoder's first nibble
    after a key-on or repeat comes from the start address
    (`LOCAL FIX (PC-98 core, ADPCM-B fetch after the address moves)`, `tb_pc9821_spb_adpcmb_play`),
    the limit resets wide open and the unit reloads its address at every 0x100 write (ymfm; marked
    LOCAL FIXes, `tb_pc9821_spb_adpcmb_ram`). On a card, Metal Force's MDZS and Gaogao! 1st's
    PMDB2/PMDPCM detect the board and play their ADPCM-B samples, run with the 0xCC000 window all FF
    (no Speak Board ROM and no SOUND.ROM in it). Open: (a) Hyper Play's PMD on a card, and the two
    titles above again with the pack's SOUND.ROM in the window; (b) a capture from the reproduction
    board, once what it reproduces is confirmed: the read-back's two dummy reads and lag; 8-bit-mode
    read-back (NP2kai's planar read is defective, `sound/adpcmg.c:51`, returning 0 in x8 mode, so
    MDZS's RAM test fails there) and the RAM's organisation (NP2kai stores x8 data bit-planar,
    `sound/adpcmg.c:93-130`, the core one linear byte layout for x1 and x8, so data written in one
    mode and read in the other differs between the two); whether the board itself reverses the pan
    (NP2kai labels its option "Reversed channel (SPB default)"); its analog mix (the -86's is used);
    the merged 0x188 status (ymfm and MAME show the ADPCM flags only at 0x18C, the Xe10's -86 shows
    BRDY at 0x188 too, `docs/probes/KIT1-XE10-OPNA.TXT` STATUS3); the register read-back (NP2kai's
    register file, which the core follows, against ymfm's 0 and the -86's select echo); BRDY during
    memory playback (the vendored unit sets it at every idle enable, `jt08_adpcm_drvB`
    `acmd_on_b ? ~ram_busy`, so with BRDY unmasked a 0x110 = 80 reset cannot clear it, where ymfm's
    memory fetch leaves BRDY alone, `ymfm_adpcm.cpp` `request_data`); EOS at a memory-mode 0x100 <-
    00 stop (the -86 measures a stop in CPU-mode playback only, `b_idle` tag 0A `0C`, and the core
    sets EOS there alone, where ymfm sets it only at a 0x100 reset bit with the unit playing,
    `adpcm_b_channel::write`); and channels 4-6 with 0x29 bit 7 clear (the core plays six FM
    channels from reset as NP2kai does, `boardspb.c` `s.extend = 1;`, where ymfm gates channels 4-6
    on that bit, `ymfm_opn.cpp` `fmmask`); (c) two vendored-decoder differences from NP2kai and
    ymfm, printed as DIVERGE rows by `tb_pc9821_spb_adpcmb_play`: a delta past 32767 is cut
    (`jt10_adpcmb` `d3 <= d2l[18] ? limpos`) where the references clamp only the sum, and the
    block's last nibble is taken on the advance at which the channel ends, so its sample is never
    output (both are separate from the fetch fix and would change the -86's audio-path files); (d)
    the -86 path keeps its old drain spacing for 0x108 writes, which can fire inside the unit's
    six-enable write cycle; (e) below about 55 MHz (custom builds only) a guest 0x108 read can be
    held for the next word's fill, and below about 40 MHz a sustained 0x108 write stream can make
    the drain wait for room (the chip never waits); (f) the board's analog mix of the ADPCM-B: the
    chip's own level is settled on the -86's YM2608 (level FF over an FM TL-0 carrier +5.76 dB, the
    arithmetic +5.92 and the core +5.94, `docs/probes/ADPCMB2-steps-XE10.txt`,
    `tb_pc9821_opna_adpcmb_cpu`), where NP2kai plays it 4-6 dB lower (Metal Force's opening, stem
    fit, 250-4500 Hz), so only the reproduction board's own mix stays open; (g) with the sample RAM
    an ADPCM-B term can take the die's 18-bit junction past its wrap (YM2608-LLE `fmopna_impl.c`
    `ac_fm_accm1[0] &= 0x3ffff`, ADPCM-B `ad_output << 2`), where the core clamps once
    (`jt08_acc.v`; `tb_pc9821_opna_junction_range` covers the -86's range); (h) the YM2608's DAC/ADC
    data registers 0x10E/0x10F are not modelled on either board, and no user list names them: NP2kai
    sets EOS at a 0x10E write (`sound/adpcmc.c:143-145`, `case 0x0e:`), where the core's
    `flag[F_EOS]` (`jt08_adpcm_drvB.v`) has no 0x0E term, so a driver that feeds the DAC through
    0x10E and paces on EOS or IRQ12 would stall; no title is known to, and following NP2kai is a
    marked LOCAL CHANGE with a fail-first row in `tb_pc9821_opna_adpcmb_cpu` (write 0x10E, read
    0x18C bit 2). (h) is a chip register, so the Xe10's -86 YM2608 answers it without a Speak Board.
    Xe10 test (not yet run; no existing probe section or `docs/probes` capture covers 0x10E): add a
    short section to `tools/hwprobe/adpcmb2/adpcmb2.s` (same safety rules: interrupts off, 0x29 bits
    4:0 clear, IRQ12 masked at the slave IMR, 0xA460 bit 0 set, no ADPCM-B START). Sequence: write
    0x10 <- 80 (flag reset) through 0x18C/0x18E and log 0x18C (expect EOS clear); write 0x0E <- 00,
    then 0x0E <- FF, through 0x18C/0x18E (select 0x0E, then data) and log 0x18C reads at 0, 2, 10
    and 100 us after each; flag-reset again and re-read; repeat with 0x0F <- FF (ADC) and with the
    0x10 mask bit 2 set (mask byte written to 0x10 bit 2 after the reset) to see whether the mask
    hides it; run it twice and also read back 0x0E/0x0F through 0x18E. Record the raw 0x18C bytes.
    Results: EOS (bit 2) sets after a 0x0E write and clears at a flag reset, as NP2kai does - the
    core gets the 0x0E term (LOCAL CHANGE, fail-first row with those bytes as expected values); no
    change in 0x18C - the register is inert on the die and NP2kai's behaviour is a guess, so (h)
    goes to Known issues as unmodelled with no effect; a value that depends on the data written (00
    against FF) - report it, the model needs that term. Not modelled, with no title known to need
    them (the user's list is `docs/user/troubleshooting.md` "Known issues"): the jumper alternatives
    (ports 0x088, INT0/4/6, ROM at 0xC8000/0xD0000/0xD4000 or none: NP2kai `spbopt`, the board page
    j02.nobody.jp/jto98/n_desk_sound/msb.htm) and the -86 with a Speak Board beside it (NP2kai
    `SOUNDID_86_SPEAKBOARD`, the board at 0x088), which needs a second YM2608 and is an area trade
    for the owner; and the board's EMS, stereo line-in and Surround VR (MAME `speakboard.cpp` TODO).
    **Done when:** the reproduction-board capture holds the read-back rows, the memory-mode stop's
    EOS and the ADPCM-B level with fail-first benches, and (c) and (h) are each fixed or listed
    under Known issues; (h) closes on the Xe10 test above alone, its bench rows taking their
    expected 0x18C bytes from that capture.

298. **The CPU-fed ADPCM-B: a take with no byte written.** **CAPTURE-PENDING.** The -86's 0xA460 bit
    0, the 0xA466 lines and the CPU-fed ADPCM-B are measured and modelled
    (`docs/probes/RHYEN-steps-XE10.txt`, `docs/probes/ADPCMB-steps-XE10.txt`,
    `docs/probes/ADPCMB2-steps-XE10.txt`; `src/opna/pc9821_opna.sv` `drops_closed`,
    `src/opna/jt12/hdl/adpcm/jt08_adpcm_drvB.v` LOCAL CHANGE (PC-98 core, CPU-fed ADPCM-B),
    `src/pc9821/audio/pc9821_snd86_join.sv`; `tb_pc9821_opna_extend`, `tb_pc9821_opna_adpcmb_cpu`).
    One thing the captures leave open, a guest-visible difference only for software that does it:
    what the unit decodes at a byte slot no write has filled since the last take. **Now:**
    `jt08_adpcm_drvB.v` keeps `cpu_data` (the last 0x08 byte written with MEMORY DATA clear) and
    `cpu_pend` (a byte written since the last take); `cpu_take` does `cpu_byte <= cpu_data` and the
    nibbles come from `din <= nibble_sel ? cpu_byte[3:0] : cpu_data[7:4]`. `cpu_pend` is not a
    condition of the take, so a slot with no write plays the byte 0x08 still holds again (BRDY stays
    set: `cpu_brdy = cpu_take || !cpu_pend || up_rise`). Every kit-12 feed wrote a byte per slot, so
    no capture shows this case. **References disagree:** ymfm appends nothing at a take with BRDY
    still set, so the decoder runs dry (`ymfm_adpcm.cpp` `adpcm_b_channel::request_data`,
    `if ((m_status & STATUS_BRDY) == 0) append_buffer_byte(m_regs.cpudata())`); NP2kai clears
    `out0`, `out1` and `fb` and outputs zero once its CPU FIFO is empty (`sound/adpcmg.c`
    `adpcm_cpugetnibble` returns 0, the caller zeroes the output). Software affected: none known
    (the -86 has no ADPCM RAM and the tree holds no title that streams the ADPCM-B from the CPU); a
    driver that falls behind its feed would hear it. (EOS at a memory-mode stop needs a board with
    ADPCM RAM: item 243 (b).) **Xe10 test (extend ADPCMB2, the -86 installed, the kit-12 recorder
    settings, interrupts off):** add a feed mode GAP beside TIMED in
    `tools/hwprobe/adpcmb2/adpcmb2.s` (`feed_timed`: the byte times `ad_base` + n x the tcal period;
    GAP stops writing partway). Sequence: 0x110 <- 80 and the dummy-08 lock as `feed_timed` does;
    0xA466 at 00; TIMED-feed 64 bytes of 0x7F (nibbles 7 then F drive the decoder's step to its
    limit, a square wave at the nibble rate, about 13.9 kHz, loud on the line out); then NO write
    for 200 ms with START set; during the gap read 0x18C every 50 ticks (log value and ARTIC time)
    and log one 0x110 <- 80 reset plus read; then resume TIMED with the 866.67 Hz stream. Variant 2:
    the same gap after a last byte 0x08 (decoder quiet) so the resume transient is clean. Record the
    line-out WAV and the transcript. Decode: energy at 13.9 kHz inside the gap against the feed's 7F
    window and the silent reference. (a) The tone continues at the feed's level: the unit replays
    the held byte, the core is right. (b) Silence in the gap: no replay. Then the resume separates
    ymfm (the accumulator holds, the stream resumes continuous) from NP2kai (out0/out1/fb cleared,
    the resumed stream restarts from zero, a step at the join); with an AC-coupled line out a hold
    and a zero are alike inside the gap, so judge the join. (c) Anything else (a decaying tone,
    noise): record it and capture the first ms. The 0x18C reads show whether BRDY, PCMBSY or EOS
    change during a starved gap. **Done when:** the Xe10 take answers (a), (b) or (c) and the core
    follows it: for (b) a take with `cpu_pend` clear holds or zeroes the decoder (`cpu_take` gated
    by `cpu_pend`, or the output zeroed), with `tb_pc9821_opna_adpcmb_cpu` gaining a feed that stops
    writing and failing on the current replay (expected: the take's `pcm55` output from the
    capture's gap window and the BRDY reads from its transcript, not from this RTL); for (a) the
    same bench gains the gap as a regression row.

    **OPNA ADPCM-B over the data bus: the read-back and BRDY timing.** **CAPTURE-PENDING.** The
    write half is modelled from XE10T `/OPNA2` (`docs/probes/XE10T-XE10-OPNA2.TXT`): bytes written
    through 0x108 in memory-write mode move the unit's address, EOS sets at the stop address (`i=32
    ... st=0C`), the +6 read answers the byte written (`s6=80`), and a `0x110 = 80` flag reset
    leaves BRDY clear for the next read. BRDY returns 1 us later with the unit idle, as XAUTO2 OPNK
    `ADB_BR` measures (`docs/probes/XAUTO2-XE10-OPNK.TXT`: the second read after the reset finds it
    set in 32/32 trials; ADPCMB2's first read after an idle reset is already 08,
    `docs/probes/ADPCMB2-steps-XE10.txt`, its 8-9 ticks being the probe's own overhead) (a marked
    LOCAL FIX, `src/opna/LICENSE-SCOPE.md`; `tb_pc9821_opna_adpcmb_mem`,
    `tb_pc9821_opna_brdy_return`; trade row T99). Open: what a read returns after a pattern is
    written (whether RAM is behind ADPCM-B on the machine), and the BRDY the machine kept through
    three resets right after EOS (FR_ADB i=0..2, which time out at 4096 reads), which no reference
    explains. **Done when:** a probe writes a pattern through `0x108` and reads it back through
    `0x108`/BRDY, and polls 0x18C with PIT timestamps for about 1 ms after a reset right after EOS,
    on the machine and the core, and the RTL follows it with fail-first benches.

299. **Speak Board RAM: wr_room's `!wt_v` term.** **WORK.** `src/pc9821/audio/pc9821_adpcmb_ram.sv`
    keeps `!wt_v` in `assign wr_room = !miss && !wt_v && (!cw_last || held[1]);`. `wr_room` has one
    consumer: the glue's `wire ramw_ok = !spb || (mem_quiet && ram_wr_room);`
    (`src/opna/pc9821_opna.sv`, via `spb_ram_wr_room` in `pc9821_system.sv`). A chip write's byte is
    owed (`wt_v <= w_set || (wt_v && f_resp)`) only within two clk of its strobe, and the glue's
    `mem_hold` (`mem_hold <= 2'd2` on every memory strobe or fire,
    `mem_quiet = (mem_hold == 0) && !op_adpcm_roe && !op_adpcm_wr`) is never quiet in those two clk,
    so the term cannot change `ramw_ok`: `tools/check_spb_ram_inv.py` proves `!(mem_quiet && wt_v)`
    by induction, and its `--selftest` plant `mem_hold <= 2'd1` (quiet time one enable short) makes
    it reachable. The contract is already stated on the RAM side twice: the simulation-only R8 check
    `if (wr_rise && wt_v) $fatal(1, "... a write strobe with the previous byte still owed")`
    (`pc9821_adpcmb_ram.sv`, in the `synthesis translate_off` block, not under
    `SPB_RAM_ALLOW_MISS`), and `tb_pc9821_spb_ram_stress`
    (`if (ram_wr && !wr_q && !ram_wr_room) fail("a memory write with no room")`), which fires chip
    writes through the real glue and reads `wr_room` as the room term, so that bench keeps `!miss`
    and `!cw_last` meaningful. No title or driver depends on the term; it is a hardware-unobservable
    guard (no Xe10 capture applies: the term is a core-internal ordering between the glue and the
    RAM). Proposal: the owner of the contract is the RAM (its R8 `$fatal`, and the proof beside it),
    and the term is removed, giving `assign wr_room = !miss && (!cw_last || held[1]);`, one flop
    input fewer on the AND beside `held[1]`. **Done when:** (1) after the edit,
    `python3 tools/check_spb_ram_inv.py` still reports PROVEN (its `!(mem_quiet && wt_v)` assertion
    is what shows the removal is value-identical against today's glue) and `--selftest` still fails
    every plant; (2) a comment next to `wr_room` states the dependence on the glue's quiet time (two
    enables after a strobe) in one line, citing `mem_hold`; (3) the R8 `$fatal` is the fail-first
    check for a future glue change: prove it by hand once by planting `mem_hold <= 2'd1` in the glue
    and running `python3 tools/bench.py tb_pc9821_spb_ram_stress` and `tb_pc9821_spb_adpcmb_ram`,
    which must abort with the "previous byte still owed" message (the unmutated tree passes;
    expected values come from the proof's reachability, not from the RTL's own outputs); (4) the
    Quartus compile has zero `^Error` lines and the gates that touch the Speak Board RAM (the
    stress, ram, wait and play benches, `run_integrated_build.sh`) pass. If the owner wants the
    guard kept as defence in depth for the glue, close the item instead by writing that choice into
    the comment at `wr_room` and keeping the proof as the check; item 270's cleanup lane then
    decides whether `check_spb_ram_inv.py` stays.

302. **86-PCM: the status read lag, the odd byte past full, and a start on an empty FIFO.**
    **CAPTURE-PENDING.** The FIFO past full, the 0xA466 bits and the 0xA468 bit-4 latch follow the
    Xe10 (`docs/probes/XAUTO2-XE10-PCMOVF.TXT`, `docs/probes/XAUTO2-XE10-PCMAUD-ring.txt`;
    `tb_pc9821_pcm86_ovf_ring`, `tb_pc9821_pcm86_overflow_align`). Three details are not modelled,
    each seen only by software that ignores the FIFO's status (`docs/user/troubleshooting.md` lists
    them under Known issues meanwhile). Software affected: none known. NP2kai
    (`cbus/pcm86io.c:155-218`, `pcm86_ia466` :220-271) and MAME (`pc9801_86.cpp:262-272`) model none
    of the three: their 0xA466 is immediate, their count saturates or never wraps. (a) **Status read
    lag.** The core's 0xA466 is combinational on the count (`src/pcm86/pc9821_pcm86.sv`:
    `io_dout = {buf_full, buf_empty, ovf_seen, 4'b0000, phase_bit}`, `io_rd_wait = 1'b0`). On the
    Xe10 a read right after a 0xA46C write shows the state before it: LAT (8-bit mono, E0, 8 reads
    back to back after the n-th byte; a read is 0.81 us, a write 0.84 us, `XE10T-XE10.TXT` PCM86
    STATR art=255 and FIFOW art=265 per 1024 at 307200 Hz) reads `n=32768 st=00 80 80 ...`,
    `n=32769 st=81 21 21 ...` (or `80 20 ...`), always exactly one stale read in 12 of 12 trials
    (n=32767..32770 show it where a flag changes), the later reads and the d5/d100/d1ms reads
    settled; FILL (a write, then a read, per byte, 8-bit mono) first_full=32769 and first_notempty=2
    where the core gives 32768 and 1 (`docs/probes/core/XAUTO2-CORE-PCMOVF-fbd1d1a7-s10.TXT` line
    8). In 16-bit stereo with a read after every write (`XAUTO2-XE10-PCMAUD.TXT`, B0) the first read
    past full is stale for d=1 and d=2 (`80`; `81 21`) and the first two for d=3..1024 (`81 81 21`,
    `80 80 20`), so the window is a time (between about 0.8 and 1.7 us after the write in the
    back-to-back rows, longer or jittery in the stereo loop), not a read count; it covers bit 7, bit
    6 and bit 5 alike where they changed. Bit 0 (the sample clock) and 0xA468 are not involved. What
    no capture gives: the window's length, whether it depends on the format or the rate, and the
    empty bit's threshold with a settled read in the 16-bit formats (the core: count below the frame
    size, `buf_empty = (count < {13'd0, nbytes})`; the Xe10 FILL ran only in E0). (b) **Odd byte
    past full.** The core stores every byte (`wr_take` advances `wrptr` and `count`,
    `pc9821_pcm86_buf` writes each). In 16-bit stereo a trailing odd byte past full is counted but
    does not reach the RAM at the start of playback: `pcm86ovf_audio.py --ring` on
    `XAUTO2-XE10-PCMAUD-ring.txt` d=1, 3, 5 fits RING32K-PAIR (`M[0:e] + S[e:] + M[0:d]`, e = 2
    floor(d/2)) at the floor (3.32, 3.61, 3.34) where RING32K, which the core plays, is 4.06, 4.41,
    3.46; the odd byte is in the last pass, so it reaches the RAM later (the RAM looks written in
    2-byte pairs). Even d fits RING32K (d = 2, 4, 8, 64, 1024). Not captured: whether a pending odd
    byte plays stale RAM in normal playback (no overflow), how long it stays pending and what
    flushes it (the next byte, time, the read), and the 8-bit formats. (c) **Start on an empty
    FIFO.** The core never underflows: the DAC takes a frame only at `count >= nbytes` (`D_IDLE`),
    otherwise outputs silence. The Xe10 (IRQX S n=0, 8-bit mono E0, playback started on an empty
    FIFO) took 3 ticks to report empty in trials 1 and 2 (`st0=40`) and in trial 3 (`st0=41`, the
    sample-clock bit set before the start) played 65536 bytes (`empty=456631` = 65536 x 6.97 ticks;
    `irq=171242` = 24576 bytes, the threshold-1 compare on count[14:0] after the count went to
    65535): the count underflowed once. The one-in-three and the coincidence with bit 0 = 1 are a
    single sample; the same start with data (n=4096..12288) never does it. Also open: what besides a
    FIFO reset (0xA468 bit 3 0->1) clears 0xA466 bit 5 (the core: `ovf_seen` cleared only by
    `buf_rst`; the Xe10 shows it set at count 0 after the wrap, DEEP d=32768 `st0=60`, and RUNL
    d=40960 `tl=35915:60 35916:20`, but no capture reads it during or after a drain, a stop, or a
    format/rate write). **Xe10 test** (extend `tools/hwprobe/pcm86ovf/pcm86ovf.s`; the sections list
    is in `tools/hwprobe/README.md` `pcm86ovf`; run first on the core, then the Xe10, the same
    binary, raw captures under `docs/probes/`; `pcm86ovf_decode.py` gets a row per new line).
    1. `LATG` (after LAT, stage 1, silent, dac8): `pcm_reset`, `fastfill` n-1 bytes, `out 0xA46C`
       the n-th, then g calibrated nops (g sweeping 0 to about 4 us in 0.2 us steps; calibrate the
       nop loop against PIT channel 0 as XE10T's sweeps do, `tools/hwprobe/xe10t/README.md`), ONE
       read of 0xA466; n = 1 (bit 6), 32767, 32768 and 32769 (bits 7 and 5); 8 trials per (n, g),
       interrupts off; repeat the n = 32768 row in B0 (16-bit stereo) and at rate index 0 and 6.
       Record the smallest g at which the read is settled and whether a stale read ever returns
       after it.
    2. `FILLF`: for each format 0xA46A = 00..F0 (bits 6:4) the first n (1..8) whose 0xA466 bit 6
       reads 0 with a settled read (g above the window), 3 trials.
    3. `ODD` (stage 2, audio; line-out recording as PCMAUD, 8-bit mono left, index 0): reset, write
       4096 bytes of 0x40 and play to empty (stale RAM), reset, write k bytes of 0xC0 (k = 1, 2, 3,
       4, 5, 7), wait w (0, 1 ms, 100 ms, 1 s), start playback; the recording shows for each
       position whether it played 0xC0 (stored) or 0x40 (stale). Repeat in 16-bit stereo (B0) with k
       a multiple of 4 plus 1 and 3. Also a running variant: start playback with 8 bytes in, write
       single bytes 1 ms apart (above the frame period) and see which play.
    4. `ES` (after IRQX): the IRQX S n=0 start, 32 trials per rate index 0 and 6 and per format E0
       and B0 (and n = 1, 2, 3 bytes in B0), logging 0xA466 just before the start (bit 0), the ticks
       to empty (3 or 456631) and whether the count wrapped; then the start with a PIT-timed delay
       after the 0xA468 write that sweeps the sample-clock phase.
    5. `B5`: write 32770 bytes (bit 5 set), then read 0xA466 after each of: nothing (1 s), a 0xA468
       write with bit 7 clear/set (playback stop/start), a 0xA468 write with bit 4 clear, a 0xA46A
       write of the same and another format, a 0xA466 volume write, a 0xA460 write, an OPNA reset
       through 0x188/0x18C; then a 34000-byte fill played to empty (E0, 6.97 ticks a byte) with
       0xA466 read every ARTIC tick pair, logging each change of bits 7:5 with its time. Meaning:
       (1) a flat window w us long, the same in every format = a fixed 2-state delay on the flags
       (the core: a snapshot of the three flags taken w after the last write, w from LATG, a device
       time not a `clk_sys` count); a format- or rate-dependent window = tied to the sample clock,
       and bit 0's phase would predict it. (3) k odd plays 0x40 at k-1 = the board writes RAM in
       pairs and holds the odd byte (the core: hold it until the next byte or the flush the delay
       column finds, and the DAC reads RAM, not the holding register); all 0xC0 = the odd byte is
       stored and only the overflow wrap differs (the core then narrows (b) to the ring's second
       pass). (4) wrap on a start with bit 0 = 1 only = a race the core reproduces by letting the
       DAC decrement a zero count at the sample tick that follows the start within that phase; no
       correlation in 32 trials = random, accepted as final or modelled with the observed rate. (5)
       bit 5 clearing at a drain below 32768 or at empty = the core's `ovf_seen` follows that; only
       a reset clears it = unchanged. **Done when:** the probe sections above are captured on the
       Xe10 and the core; the core follows each with a fail-first row whose expected values are the
       capture's: (a) in `tb_pc9821_pcm86_ovf_ring` the LAT rows read the settled value only after
       the measured window and the pre-write value inside it (n=32768 first read `00` then `80`,
       n=32769 `81`/`80` then `21`/`20`), FILL first_full 32769 and first_notempty 2 in E0; (b)
       `tb_pc9821_pcm86_ overflow_align` plays RING32K-PAIR for d = 1, 3, 5 (the 2-byte-pair stream
       above); (c) a new bench starts an empty FIFO as the ES capture shows and reaches empty after
       65536 bytes (or stays silent in the cases it does not); and bit 5 follows B5. The
       Known-issues line drops what is fixed; any part the owner accepts as unmodelled stays in
       Known issues and this item closes.

310. **The MPU's IR6 withdrawn while unmasked.** **CAPTURE-PENDING.** The master PIC withdraws
    IR6's request on the card's line fall whether IR6 is masked or not
    (`.WD_UNMASKED(8'hC3)`, `src/pc9821/interrupts/pc9821_interrupts.sv:65` `.WD_UNMASKED(8'hC3), .WD_FILTER(8'h42)) master (`),
    following NP2kai: `mpu98ii_i0` calls `pic_resetirq(mpu98.irqnum)` whenever a read leaves
    nothing queued (`cbus/mpu98ii.c:1101-1106`), and `pic_resetirq` clears the IRR bit with no look
    at the IMR (`io/pic.c:267-275`). Star Cruiser 2's NMD.COM needs it: it polls each command's ACK
    with interrupts off (0x14F1) while IR6 is unmasked, and its IR6 handler (0xB59) waits with
    IF = 0 for a byte, so a request left latched hangs the game on its "LA音源の初期化データを転送中です"
    screen (`tests/pc9821/tb_pc9821_mpu_irq_unmasked.sv`). Measured only masked:
    `docs/probes/MPUTEST-XE10.TXT` `IRQ imr=757D before=1001 pend=9841 after=9801 ack=FE` (IRR bit 6
    set with the ACK pending, clear after the ACK read; the probe sets both IMRs to FF first,
    `tools/hwprobe/mputest/mputest.s` `irq_check`). MAME only forwards the card's line level
    (`bus/pc98_cbus/mpu_pc98.cpp:33-36`, `int_w(2, state)`). **Xe10 test:** extend `mputest` (the
    `irq_check` of `tools/hwprobe/mputest/mputest.s`, run with `/NOPLAY`, `README` row "IRQ") with a
    second pass, an `IRQU` row of the same fields: master IMR = 0xBF (only IR6 open), slave 0xFF,
    IF = 0; IRR read (before); write 0x94 to base+2; wait DSR; IRR read (pend); read the ACK from
    base; IRR read at once (after) and again after about 100 us (after2); drain; if IRR bit 6 is
    still set, a stub handler on vector 0Eh that sends a non-specific EOI (0x20 to port 0x00) and a
    short STI window removes it before the as-found masks are restored (no stale request may be
    left for DOS). Run it on the Xe10 and on the core with the same binary. Reading: `after` bit 6
    = 0 confirms the RTL; `after` bit 6 = 1 (and the stub fires once) means the machine holds the
    request when unmasked, NP2kai and the core diverge from it, and the choice between the machine
    and Star Cruiser 2 is the owner's. **Done when:** the `IRQU` capture is committed under
    `docs/probes/` (Xe10) and `docs/probes/core/` (core), `tools/hwprobe/mputest/mputest_decode.py`
    decodes the row (`--selftest`), and `docs/interrupts.md`'s IR6 row and
    `tb_pc9821_mpu_irq_unmasked`'s expected value quote its `after` field.

315. **PC-9801-86: PCM recording mode (0xA468 bit 6) and the 0xA66E output mute.**
    **CAPTURE-PENDING.** `src/pcm86/pc9821_pcm86.sv` ignores 0xA468 bit 6 (FIFO to CPU, recording):
    with bit 7 set it plays the FIFO whatever the direction (`D_IDLE: if (sample_tick && fifo[7])`;
    `assign snd_l = fifo[7] ? hold_l : 16'sd0`), 0xA46C reads a constant
    (`P_DATA[3:1]: io_dout = 8'hEE`), and nothing is recorded or raises the FIFO interrupt
    (`irq_set` has drain, write and start terms only). 0xA66E is not decoded (writes dropped, reads
    FF via `default:`). undoc98 (`undoc98vol2/io_sound.txt`, entries A466h, A468h, A46Ch, A66Eh)
    gives the layout: A468h bit 6 "1 = FIFO -> CPU (recording), 0 = CPU -> FIFO (playback)", A466h
    bit 5 "FIFO overflow (recording only)", A46Ch "FIFO in/out", A66Eh bit 0 mute flag ("0 = not
    muted, 1 = sound output muted"; bits 7-1 unused; the volume takes a while to return to normal
    after unmuting). No reference models recording: NP2kai never tests bit 6 (`cbus/pcm86io.c`,
    `sound/pcm86g.c`), reads 0xA46C as `pcm86_inpdummy` and attaches nothing at 0xA66E
    (`cbus/pcm86io.c:345-358`); MAME stops playback in record mode
    (`src/devices/bus/pc98_cbus/pc9801_86.cpp:471`, `if((m_pcm_ctrl & 0x40)
    || !(m_pcm_ctrl & 0x80)) return;`) with `TODO: recording mode` at the 0xA46C read (:314, returns
    0), and models 0xA66E as a read-back register whose bit 0 mutes the PCM DACs only (:339-346).
    Existing Xe10 evidence is only the idle read 0xA46C = EE (`docs/probes/XE10T-XE10-AUDIT.TXT`
    `BA46C v=EE`; direction unknown, FIFO stopped); no capture holds a bit-6 write or any 0xA66E
    access. Software: none known; a recorder (Windows 95's -86 wave-in, AVSDRV's record functions)
    would wait for an interrupt or data that never comes. Unknown: what the unconnected ADC records,
    the record-side interrupt rule, 0xA466 bit 5 at a record overflow, what 0xA46C reads in each
    mode, whether the Xe10's -86 decodes 0xA66E, what bits 7-1 read back, and what bit 0 mutes (the
    PCM alone, as MAME, or the FM too). **Xe10 test** (no existing section covers it:
    `tools/hwprobe/pcm86ovf` and `pcmvol` only play; add a stage `PCMREC` to `pcm86ovf.s` so it
    reuses its ARTIC deadlines, IRQX flag/IRR reads and the PCMKIT; line-out recording as for
    `RUNA`, stereo, no AGC). Each step is a deadline-bounded poll, logged as ARTIC ticks plus the
    raw bytes; no step may hang, and 0xA466/0xA468/0xA46A are restored at the end. Sections: (R1)
    idle: write 0xA468 = 00, then 0x08 then 0x00 (reset), read 0xA466/0xA468/0xA46C x8. (R2) per
    rate 7 (4.13 kHz), 2 and 0: write 0xA468 = C7|20 (run, record, IRQ enable, bit 4 = 1), 0xA46A =
    3F (threshold), then for 1 s read 0xA466 and 0xA468 and the slave IRR (bit 4) every 1 ms; at the
    end read 0xA46C 64 times back to back; record the first tick bit 4 of 0xA468 / IRR set, the
    0xA466 empty/full/bit-5 flags over time, and the 64 bytes (constant, EE, 00, FF, or a changing
    noise). Repeat with a line-in tone and silence (if the board has a wired source) so "unconnected
    ADC" and "ADC records the line" are told apart. (R3) overflow: never read 0xA46C for 2 x 32768
    bytes' time at rate 7 with bit 6 set; record when 0xA466 bit 5 and bit 7 first read 1, and
    whether a later 0xA46C read still returns bytes. (R4) mode crossing: with playback running write
    0xA468 bit 6 = 1 and 0 mid-play and look at the line-out recording and 0xA466 for a stop or a
    glitch (confirms MAME's stop-in-record vs ours). (R5) 0xA66E: read it at power-up state, write
    00, 01, 02, FF, 00 each followed by 4 reads, with the PCM tone (as `pcmvol` SEG: 689 Hz sine)
    and the FM reference both playing across the writes and the line-out recorded: read-back values
    (FF, last write, bit 0 only), and which source goes silent (PCM only = MAME; FM too; neither =
    port not decoded) and the unmute ramp time. Meaning: R2 interrupt/bytes give the record model to
    implement (FIFO fills at the rate from a constant or the line, flag per the threshold rule of
    the play side); constant EE with no interrupt and no flags means the unconnected ADC records
    nothing and the core only needs bit 6 to stop playback and keep reading EE; R5 FF read-back and
    no mute means 0xA66E stays open bus and the item closes for that port. **Done when:** the
    probe's captures are committed under `docs/probes/` and the core follows them with fail-first
    rows in `tb_pc9821_pcm86` (expected bytes, flag times and 0xA66E read-back values taken from the
    capture, not from the RTL): bit 6 stops playback (`snd_l/r` stay 0), 0xA46C returns the captured
    bytes, the record interrupt and 0xA466 bit 5 match R2/R3, and 0xA66E read-back and the muted
    source match R5 (or the rows assert FF/no effect if the capture shows the port is not decoded).

316. **MPU-PC98II: MIDI IN.** **WORK** (UART-mode input) / **UNVERIFIED (INFERRED)**
    (intelligent-mode input). Separate from the play sequencer (item 319): this is the
    receive path. Now: `UART_RXD` is an input port of `z486_mister.sv` (`input         UART_RXD,`)
    read nowhere. `src/pc9821/core/pc9821_mpu.sv` has `output wire uart_tx` and no receive pin; its
    receive queue `rq` (`RQ_DEPTH = 16`) takes only the ACK and clock-to-host bytes
    (`rq_push = (cmd_ack || hclk_fire) && !rq_full`, `rq_push_byte = cmd_ack ? 8'hFE : 8'hFD`).
    Status is `{rq_empty, tx_busy_level, 6'b0}` and `irq = !rq_empty && !rq_repoke`, so bit 7 can
    only report ACK/0xFD bytes and no MIDI byte from MidiLink or an MT32-Pi reaches the guest.
    `pc9821_system.sv` instantiates `u_mpu` with `.uart_tx` and `.irq` only; `z486_mister.sv` routes
    the line out as `UART_TXD = ... uart_midi_mode ? mt32_uart_tx : ...` (uart_mode 3 = MIDI).
    Reference: NP2kai queues every byte its MIDI-in device delivers, in any mode, with no framing:
    `mpu98ii_callback` (`cbus/mpu98ii.c:1228-1260`) loops
    `while (r.cnt < MPU98_RECVBUFS && cm_mpu98->read(...))`, calls `mpu98ii_int()` when the queue
    was empty, then `setrecvdata` (:198-206, drops when full; the queue is 128 bytes,
    `cbus/mpu98ii.h:6`). Status bit 7 (`MIDIIN_AVAIL`, :35) is set only while
    `r.cnt == 0 && intreq == 0` (:1129-1131). A data read pops one byte and re-raises the IRQ while
    a byte remains, else `pic_resetirq` (:1078-1112). The core's existing queue/IRQ rules already
    match these (comments at `pc9821_mpu.sv:508` `raises the IRQ on every enqueue`), so input only
    adds a push source. NP2kai does not model intelligent-mode recording (Rec under
    `#if 0`, :461-466). MAME's `mpu401_device` runs the MCU firmware and only wires `midi_rx_w` to a
    port bit (`src/devices/machine/mpu401.cpp:91, :233-241`), so it is no byte-level reference.
    Unknown: what the real MPU-PC98II delivers in intelligent mode (timing bytes, 0xF8/0xFC marks,
    which commands enable it). The Roland MPU-401 Technical Reference Manual covers it (the scan at
    https://www.shot.org/mirrors/misc/mindcandydvd.com/pub/drivers/Roland/MPU-401%20technical%20reference%20manual.pdf
    has no text layer; read it by OCR) and the facts stay unwritten here until read. Also
    unverified: whether MidiLink sends MIDI-in data back on the user-port UART, and at what baud
    (its README names only `MIDI_BAUD = 38400` for ao486,
    https://github.com/bbond007/MiSTer_MidiLink); with an MT32-Pi the Pi has no MIDI source, so the
    RX is unused there (`pc9821_mt32pi_link` owns the user port). Software: none known; sequencers
    that record or echo, and setup programs that identify a Roland module with a SysEx data request
    and wait for the reply, are the likely users. `docs/user/hardware.md` (MIDI section) does not
    say input is absent. Implement: a 31250-baud 8N1 receiver on `clk_sys` (mirror of
    `src/common/uart_tx_V2.v`: 2FF synchronizer on `UART_RXD`, mid-bit sampling, start-bit edge
    detect, no cross-domain use of the raw pin), gated by `uart_midi_mode` and an MT32-Pi absent/Off
    (otherwise the line is idle or ignored), pushed into `rq` as a third source beside
    `cmd_ack`/`hclk_fire` (resolve same-cycle collisions as R4 at
    `pc9821_mpu.sv:486` `R4: an ACK and a tick in one cycle each get a` does: one byte per cycle,
    the other owed); the receiver is reset with the MPU (`reset` includes `!mpu_present_r`). Add the
    new pin crossing to `docs/clock-domains.md` (next to row A12) and
    `tools/timing/cdc_baseline.json`, and the receiver's one-cycle strobe under
    `docs/single-cycle-event-discipline.md`. Whether `rq` grows from 16 toward NP2kai's 128 (area)
    is a trade for the maintainer, not a contributor. **Done when:** a new section of
    `tests/pc9821/tb_pc9821_mpu.sv` (fail-first: the pin is absent and the read returns the latch
    today) drives 31250-baud frames on a new `midi_rx` input and expects, per NP2kai above and not
    from our RTL: status 0x00 bit 7 clear after the first byte, bytes read back from 0xE0D0 in
    order, the IRQ raised on the first and re-raised while bytes remain, bit 7 set and the IRQ
    dropped after the last read, a full queue dropping the extra byte, and (with `uart_mode` set by
    0x3F) the same; framing-error and glitch (< half bit) frames are discarded; two clocks (50 and
    100 MHz) see the same bit time as the existing `tb_mpu_rate_probe`; `docs/user/hardware.md` says
    what input works (UART mode and what MidiLink returns, once measured); intelligent-mode input
    framing is implemented from the manual with its own rows, or listed under Known issues in
    `docs/user/troubleshooting.md`.

319. **MPU-PC98II play mode: the points where NP2kai and the Roland firmware disagree.**
    **CAPTURE-PENDING.** `src/pc9821/core/pc9821_mpu.sv` models the intelligent-mode sequencer
    after NP2kai `cbus/mpu98ii.c` (tempo and timebase, the request commands' data byte, track and
    conductor requests 0xF0-0xF7/0xF9, all end 0xFC), with benches `tb_pc9821_mpu_tempo`,
    `tb_pc9821_mpu_request`, `tb_pc9821_mpu_seq` (NP2kai traces) and `tb_pc9821_mpu_nmd` (the
    protocol of Star Cruiser 2's Arsys driver NMD.COM 1.27b). Where the genuine Roland MPU-401
    firmware v1.5A (run in MAME, `src/devices/machine/mpu401.cpp`) and NP2kai disagree, the core
    follows NP2kai except where NP2kai stops the search at a conductor timing overflow (0xF8): the
    firmware lets the tracks play on with the next conductor request 240 ticks later, and so does
    the core. A track's data end (0xFC) follows NP2kai: the host reads 0xFC at once and the search
    stops (v1.5A plays the other tracks on and gives one 0xFC when every active track has ended,
    none while the conductor is on). Star Cruiser 2 needs NP2kai's: NMD.COM stops its intro song on
    track 0's 0xFC with the conductor on, and waits for it. Open, because the MPU-PC98II's firmware
    is not v1.5A (NMD's stop sequence, the conductor's 0xFC answered to the host, works under NP2kai
    and not on v1.5A): (a) those two places; (b) the request order on one
    tick (v1.5A scans tracks from 7 down to 0, NP2kai from 0 up); (c) whether 0xA0-0xA7, 0xAC, 0xAD
    and 0xAF answer a data byte (v1.5A gave none except 0xAB's 00); (d) whether marks and the 0xFC
    reach MIDI OUT (v1.5A sends running status, no marks, note-offs and `Bn 7B 00` at all end, and
    0xFA/0xF8/0xFC MIDI clock). Untested on any reference: 0xEC changing the active tracks
    mid-pass, 0xA0-0xA7 read mid-pass, a host 0xD0 message inside an unfinished conductor message.
    **Xe10 test:** the Xe10's card is the older MPU-PC98, so this needs an MPU-PC98II (or the
    Xe10's card, if its firmware answers play mode the same way): an `mputest` section that plays
    two tracks and the conductor with known data and records every byte read from 0xE0D0 with its
    tick, plus the card's MIDI OUT on a USB-MIDI host (`mputest_decode.py --wire`, item 174), for
    (a)-(d). **Done when:** the capture is committed under `docs/probes/`, the four points follow
    it with fail-first rows in `tb_pc9821_mpu_seq`/`tb_pc9821_mpu_request`, and the benches cite
    the capture instead of NP2kai or v1.5A.

322. **The INT5 share can lower IRQ12 for two cycles.** **WORK.**
    `src/pc9821/interrupts/pc9821_irq_share.sv` computes `hidden` from the raw source registers,
    ungated by `bubble`. When one source rises in the cycle the other makes its one-cycle re-poke
    dip, the share bubbles at t+1, the re-poking source's return counts as a second hidden event, and
    it bubbles again at t+2: the line reads 1,0,0,1, and the slave's two-cycle IRQ12 filter withdraws
    the latched request for a cycle (a cascade INTA there reads 0x17). NP2kai ORs each event into the
    IRR and never clears it while a source requests (`io/pic.c` `pi[1].irr |= bit;`). Needs an exact
    one-cycle coincidence of a PCM re-poke and an OPNA event with the request unacknowledged.
    **Done when:** a bubble never follows a bubble, with a fail-first row in
    `tb_pc9821_irq_share_race`.
