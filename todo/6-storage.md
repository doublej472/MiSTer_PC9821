# 6. Storage: IDE/ATA, FDC, CD-ROM

27. **IDE bank-select `0x0432`: what the measured rows leave open.** **CAPTURE-PENDING.** The core
    reads 0x0432 back as the two kits measured: 00/01/02/03/2A/80 -> 00/01/00/01/22/00
    (`docs/probes/KIT1-XE10-IDE1.TXT`), 04/06/07/10/20/22/23/40 -> 00/00/01/10/20/22/23/FF
    (`docs/probes/KIT2-XE10-IDE2.TXT:4-18`; bit 6 set reads FF), 0x074E reads `0F` with the slave
    selected (`KIT1-XE10-IDE1.TXT:16`), and with bit 2 set the task file 0x0642-0x064E, 0x074C and
    0x074E read that read-back byte (`pc9821_ata.sv` `tf_b2_echo`; `tb_pc9821_readback_ata`) while
    the data port stays with the selected bank's device, the CD's included
    (`tb_pc9821_atapi_b2_data`). NEC's NECCDD.SYS writes 07 and reads 0x0432 only, then writes 01
    before its first task-file access (its file offsets 0x2007-0x201A; `tb_pc9821_atapi` C10 follows
    it). The references do not model any of this: NP2kai keeps `bank & 0x71` and serves a device
    only when `(bank & 0x7f) < 2` (`cbus/ideio.c:42-44`, `:606-609`), qemu-pc98 selects the bus by
    `val & 1`. Still open: (a) whether a write, the 0x064E acknowledge or the data port
    0x0640/0x0641 and 0x0740-0x074A reach the device in the bit-2 state (they keep the bank-0/1
    window; kit 2's CHECK POWER MODE there did not run, `ran=0`, `KIT2-XE10-IDE2.TXT:20,22`); (b)
    the bank 02/03 task file (only status 00/04 and 0x074E 00/04 are measured,
    `KIT1-XE10-IDE1.TXT:8,10`), not modelled; (c) `23` read bank 0's registers (sector 04, cylinder
    05, drive/head A1, `KIT2-XE10-IDE2.TXT:16`) although bit 0 is set, so whether bit 1 + bit 5
    select bank 0 or that machine's bank 1 answered alike is unknown (a row with 21 and 23 and a
    distinct device on each bank settles it). Affected software: NECCDD.SYS/NECCD.SYS (the 07
    state), Windows 95's ATA driver; none known to use 02/03, 21 or 23.

    **Xe10 test (extend `/IDE2` in `tools/hwprobe/xe10cfg/xe10cfg_ext.inc`, `ide2_mode`; same binary
    on the core first, then the Xe10, raw capture to `docs/probes/`).** Setup: item 167's machine, a
    different ATA disk on each connector (distinguishable by IDENTIFY words 1/3/6 and a marker,
    below). Every row keeps the existing discipline (IF=0, IRQ9 masked, only the rows listed write a
    register, the as-found 0x0432 and 0x064C put back, a ROW line committed first). Step 0: print
    why `IDE2C w=01` gave `ran=0` although `IDEB w=01` read st=50 in kit 1 (`ide2_cpm_row`'s three
    exits: `ide_wait_nbsy` carry, 0xFF, no DRDY); that must be explained before bank 1 rows are
    trusted. Rows, each read back with the IDE2B field set (432/err/cnt/sec/
    cyl/cyh/dh/st/ast/da/433): (b) add 02 and 03 to the IDE2B list (full task file, 0x074C, 0x074E,
    0x0433). (c) with a disk on each bank, write marker M0 to sector number 0x0646 on bank 0 and M1
    on bank 1 (distinct from both disks' as-found values, restored at the end), then read the task
    file at 0x0432 = 00, 01, 20, 21, 22, 23, 03, 02. Result 23 == 01 row: bit 0 selects bank 1 there
    and the kit-2 23 row read bank 0 only because bank 1 was empty (core: already right for a
    populated bank 1; the `mounted1` gate of `bank_has_interface` stays); 23 == 00 row: bit 1/bit 5
    override bit 0 (core: `c432_rd`/`bank_eff_next` need the bit-5 term to override). (a1) write: at
    0x0432 = 07 write marker M2 to 0x0646, then read 0x0646 at 01 and at 00. Landed on bank 1 or
    bank 0 -> writes go through the bank-0/1 window (the core's current model, no change); on
    neither -> writes are dropped in the bit-2 state (core: gate task-file writes on
    `channel_reg[2]`); on both would be a new finding. (a2) data port: issue IDENTIFY DEVICE (0xEC)
    at 01, wait DRQ, set 0x0432 = 07, read 0x0640/0x0641 words 0 and 1, set 01 and read the
    remaining 254 words. If word 2 of the tail equals the disk's IDENTIFY word 2 the data port
    reached the device at 07 (the core's current model); if the tail starts at word 0 the port did
    not advance (the core must hold the FIFO at 07). Reading words from the bit-2 state at
    0x0740-0x074A: record only. (a3) acknowledge: at 01 run CHECK POWER MODE (0xE5) with nIEN clear,
    wait, set 0x0432 = 07, read 0x064E, set 01, read 0x0433 and then status: 0x0433 bit 1 still set
    after the 07 read means the echoed read does not acknowledge (core: matches, `tf_b2_echo`
    returns before the status path); cleared means it does (core: the 07 read must clear the pending
    interrupt). Also repeat with a 0x0640 read at 07.

    **Done when:** the (a), (b) and (c) rows are captured on both sides and the RTL follows them
    (`tb_pc9821_readback_ata` extended with the 02/03 task file, the 21/23 rows and the 07 write,
    data-port and acknowledge rows, each expected value from the new capture and failing on the
    current RTL where the capture disagrees; `tb_pc9821_atapi_b2_data` for the data port), and
    NECCDD.SYS still finds the CD-ROM on a card after this change.

    **`0x0433`: bank 1's interrupt bit.** **CAPTURE-PENDING.** The core answers 0x0433 as the
    per-bank interrupt-pending port: bit 0 bank 0's INTRQ, as `docs/probes/KIT1-XE10-IDE1.TXT`
    measures it (`00` with every bank written, `01` while a CHECK POWER MODE completion pends on
    bank 0, `00` after the status read; `tb_pc9821_readback_ata`), and bit 1 bank 1's whichever bank
    is selected, each gated by its nIEN, which is qemu-pc98's `irq_levels` form. The nIEN half
    matches the machine: with nIEN set on bank 0 the CHECK POWER MODE completion leaves 0x0433 at
    `00` (`docs/probes/KIT2-XE10-IDE2.TXT:26`, `433/433@00` `00 00`, the command ran: count `FF`).
    Bank 1 is still unmeasured: XE10CFG `/IDE2`'s bank-1 row issued no command, because bank 1's
    status read showed no DRDY (`ran=0`, `KIT2-XE10-IDE2.TXT:24`), so the Xe10 as measured has no
    ready device there; item 167's capture with an ATA disk on each connector is the setup that
    can run it. **Done when:** the IRQ433 row runs with a device on bank 1 (0x0433 read with
    0x0432 = 01 and = 00 while it pends) and the RTL follows it; and Windows 95's ATA driver, which
    reads the port, is re-checked on a card.

    **IDE bank placement under Linux's `pc98ide` driver.** **CAPTURE-PENDING.** The driver writes
    `0` to `0x432` and identifies units on bank 0 only; the core's disk is bank 0's master in every
    build (fixed layout; `tb_pc9821_ata_linux_probe`), so it finds the disk. Open is the measured
    Xe10, whose CF card sits on the second connector (`docs/probes/IDE.TXT`). **Done when:** that
    Linux image is booted there - finding the disk would mean the `0x432` bank model is wrong - and
    `ideprobe` is run in the same setup.

59. **FDC: an empty powered drive's status bytes.** **CAPTURE-PENDING.** With both drives powered
    (`docs/probes/XE10T-XE10-FDC2A.TXT`, `-FDC2B.TXT`, `-FDC2C.TXT`, `KIT1-XE10-FDMODE.TXT`,
    `-FDMODE1.TXT`) the core matches `[0x55C] = 03`, 0x94 = 44 and 0xC8/0xCC = FF. The empty drive
    differs, and the core keeps the difference on purpose (`pc9821_fdc.sv` `rec_st0`, the comments
    that cite this item, until the POST's own RECALIBRATE answer is known). **Machine (`XE10T /FDC2`
    UNIT rows, `st3` = SENSE DRIVE STATUS after the motor on and 500 ms, `recal_st0` = RECALIBRATE's
    ST0):** both empty (`FDC2B.TXT:31-32`): unit 0 `st3=18 recal_st0=68`, unit 1
    `st3=59 recal_st0=69`; disk in unit 0 (`FDC2A.TXT:31-32`): unit 0 `38`/`20`, empty unit 1
    `59`/`69`; disk in unit 1 (`FDC2C.TXT:31-32`): empty unit 0 `18`/`68`, unit 1 `39`/`21`. So an
    empty unit answers the same with or without a disk in the other: ST3 = T0|TS|US (|WP on unit 1
    only: `59` = 40|18|01, where the core gives `19`, `tb_pc9821_fdc_conform` st3_drive1), and
    RECALIBRATE ends IC=01|SE|NR (`68|u`). ST3 bit meanings: NP2kai `io/fdc.c:354-384` (RDY :367, WP
    :370-372); a unit with a disk and unprotected reads `38`/`39`, RDY set, WP clear. **Core now:**
    `pc9821_fdc.sv` ST3
    (`res0 <= drive_equipped(din[1:0]) ? (8'h08 | ... | (writeprotect[din[1:0]] ? 8'h40 ...`) takes
    WP only from the mount's `writeprotect`, so an empty unit 1 reads `19`; `rec_st0` ends an
    equipped empty drive `8'h28 | cur_u` (NP2kai `FDC_Recalibrate` `io/fdc.c:613-621`: SE|NR... no
    IC), where the machine gives `68|u`. The 0x28-vs-0x68 choice is trade T25 (the POST's presence
    test, BANK7@0x770E-0x7728, and the `DISK_EQUIP` bit it sets; the boot-model cost of 0x68), not a
    contributor's call. **BIOS per-unit table:** 0x0564 + 8 x unit holds, after a cold boot with
    both drives empty, `C8 E9 CA CB` as first bytes (`docs/probes/KIT2-XE10-FD0.TXT:2`): the last IC
    = 1x status per unit from the IRQ11 handler (BANK7@0x7B10-0x7B58), which the POST's presence
    test has already read and then clears with 0x94 <- 18 (BANK7@0x772A). Which later event leaves
    SE on unit 1 only is not known. The core's run of the same kit
    (`docs/probes/core/KIT2-CORE-KIT-FD0.TXT:2`: E0, E9, F2, F3) was taken on a build without the
    current not-ready answers. Software that reads these bytes: none known (the POST and the BIOS's
    INT 1Bh status paths only). **Capture to take (Xe10, the one open fact):** kit 2's optional
    `OPTFD` step (floppy kit 1 wrote in drive 1, reset, boot the CF, type `OPTFD`;
    `tools/hwprobe/xe10kit2/mkkit2.py` writes `FD1.TXT` from `XE10CFG /FD`:
    `FDBDA 055C=.. 0564..0583=..`). Compare its 0x0564 table with `KIT2-XE10-FD0.TXT:2`: a changed
    unit-0 or unit-1 byte says which unit's IC=1x status the POST leaves for a present disk; an
    unchanged table says the bytes come from the empty-drive path only and RECALIBRATE is not the
    later SE source. Also record the slave IRR and 0x55E at the earliest point software gets (the
    `STATE FDC2` row already reads `irr_s=10 bda055E=00` at DOS, `FDC2B.TXT:25`; a boot-sector probe
    would be the only earlier reading, not built). Then re-run the core's FD0 kit on the current
    tree (`core/KIT2-CORE-KIT-FD0.TXT`) and diff against the machine's. **Done when:** (a) ST3 on an
    equipped unit with no media reads the captured bytes: unit 0 `18`, unit 1 `59` (WP set for the
    empty unit 1 only; with media, `38`/`39` unprotected), expected values from `FDC2B.TXT:31-32`
    and `FDC2C.TXT:32`, a `tb_pc9821_fdc_conform` check that FAILS on the current `19`; (b)
    RECALIBRATE on an empty equipped drive ends `68|u` (`FDC2B.TXT:31-32`), taken only when the
    owner decides T25 (a bench check failing on today's `28|u`); (c) the OPTFD table is committed
    beside `KIT2-XE10-FD0.TXT` and the core's re-run FD0 kit compared, the differences listed here
    or closed.

66. **In-game disk-load latency (Touhou 5 dialogue loads).** **WORK.** A dialogue load waits seconds
    on the core (reported on a card, not measured; the delay itself has no capture), but the FPGA
    path is not the cause as modelled: `tb_pc9821_ata_th5load` prices one 21-sector face change
    (128x128 CDG = 21 sectors in three file reads plus a directory single and a .TX2 slice) at about
    94,500 clk_sys, about 1.9 ms (HPS model lat=4600, 9 clk per word as `io_latency_profile`
    measures), well under the machine's 143 us/sector (`docs/probes/IDELAT-clean.TXT`, the machine
    side, captured). The IDE ROM's standby settle is off: `[0x59A]` reads `00` on the machine
    (`docs/probes/KIT1-XE10-CFG0.TXT:76`, `MEM 059A=00`; `xe10cfg.s` reads it, `memtab`) and on the
    core. The suspects are the HPS round trip per handshake on the real card (the model's lat=4600
    is an assumed figure, not a card measurement) and the guest's CPU/I/O cost per `insw`. What the
    Xe10 does (ARTIC ticks, 307200 Hz = 3.255 us): XE10T `/IDE` READ SECTORS C0/H0/S1,
    `docs/probes/XE10T-XE10.TXT:473-485`: cold read i=0 command -> DRQ 457 ticks, transfer 47; warm
    reads i=1.. DRQ 22-25 ticks (about 75 us), transfer 44-45 ticks (about 145 us per sector). The
    IDEKI first 1-sector READ's busy, command to DRQ, is 298 ticks (0.97 ms) on the Xe10
    (`docs/probes/XAUTO2-XE10-IDEKI.TXT:42,50` RD_0M/RD_0S t=0, `seq=...358@298`) and 1075-1214 on
    build fbd1d1a7 (`docs/probes/core/XAUTO2-CORE-IDEKI-fbd1d1a7-s10.TXT:42,50`); repeated, the Xe10
    takes 15-16 and the core 3-7 (`:43-44`). IDENTIFY, SET FEATURES and the out-of-range READ finish
    at once on the core where the Xe10 is busy 11-389 ticks. The sector and DRQ costs the core adds
    are small; only the first read after idle (HPS fetch) and per-command handshakes are long.
    Affected: Touhou 5 dialogue face loads; any title reading small files per scene is expected to
    show the same. **Done when:** (1) `XE10T /IDE` (same binary as the Xe10 capture,
    `tools/hwprobe/xe10t/`) is run on the core on a card and compared with
    `docs/probes/XE10T-XE10.TXT` rows `IDE R1 i=0..15` and the 8-sector read through
    `xe10t_decode.py` (core vs machine, same binary only), the capture committed under
    `docs/probes/core/`; (2) one dialogue load is split on the core with the `trace` profile
    (`docs/build.md`, `python3 build_profile.py base --trace`): per command, write of 0x64E -> HPS
    `sd_rd` -> first `sd_buff_wr` -> DRQ, and the guest's `insw` loop time, so the seconds are
    assigned to HPS round trips, the cold-read busy or CPU time; (3) the cause is fixed or the
    residual accepted by the owner as a trade (`docs/trade-candidates.md`, T85's rule that a cost
    under the machine's number is fine); the fix ships a fail-first bench: `tb_pc9821_ata_th5load`
    gains an assert that one face change's cost, with the measured card round trip in place of
    lat=4600, stays under the Xe10's own cost for the same 21 sectors (22-25 ticks DRQ + 44-45 ticks
    transfer per sector from the capture rows above), failing on the current tree if the measurement
    shows the model was optimistic. Result mapping: core cold/first-read DRQ far above 457 ticks
    with warm reads near 23 -> prefetch or keep the HPS buffer open (a latency trade, the owner's
    decision); warm reads also far above 23 -> per-handshake HPS cost, burst across sectors; both
    near the machine -> the delay is guest CPU/I/O time (`insw` cost, option I/O timing Fast vs
    Xe10, item 82) and the item closes.

106. **CD-ROM: what is unverified.** **CAPTURE-PENDING.** ATAPI answers follow NP2kai
    `ideio.c`/`atapicmd.c` (`tb_pc9821_atapi`); `NECCD.SYS`, `NECCDD.SYS`, `NECCDM.SYS` + MSCDEX
    read data and play CD-DA on the core (capture card: the played track matches the disc, pitch
    ratio 1.000, speed exact, no clipping; `tools/av_cdda_match.py`). Open: (a) the CD-DA level
    against a real drive on the same capture chain: the OSD Audio page's "CD audio" field
    (`z486_mister.sv` `CONF_STR_CD_VOL`, `status[66:64]` -> `pc9821_osd.sv` `cd_volume_code`) is a
    user control meanwhile, defaulting to 0 dB; NP2kai's davolume 128 of 255 (`sdl/ini.c:704`, -6
    dB; applied in `cbus/ideio.c:1739` as `davolume * vol_master / 100`) stays a reference step, and
    the capture sets which step the default should be; (b) XE10T `/CD` with a known-good drive: the
    Xe10 capture gives UNIT ATTENTION 06/29/00 then 06/28/00 for the first TEST UNIT READYs after
    power-up (`docs/probes/XE10T-XE10-CD.TXT`: `X CD TUR ... st=51 err=64 sense=06/29/00`, then
    `... err=64 sense=06/28/00`, then two GOOD `st=50`), held as a waived divergence in
    `tb_pc9821_atapi_xe10_tur` (its WAIVED lines) because that capture's drive (a CDU76E) is
    suspected faulty: every later row of the same capture times out
    (`TIMEOUT CD atapi elapsed=307237` on READ(10) cold and warm, READ TOC, PLAY AUDIO MSF, STOP;
    `PLAYING audio=00`), so READ(10) data, READ TOC and PLAY have no hardware reference at all yet.
    The core answers the first TUR after a mount with NOT READY / 0x3A (0x28 in NEC mode) and the
    second GOOD (`pc9821_atapi.sv`, `8'h00: // TEST UNIT READY`, `if (changed)`), as NP2kai
    atapicmd.c does. **Test (a) and (b), one session on the Xe10 with a known-good ATAPI drive on
    bank 1 master (a disc in it, the machine just powered up, nothing polled it):** run `XE10T /CD`
    (the existing section, `tools/hwprobe/xe10t/sec_storage.inc`, rows `PROBE`, `TUR` x4,
    `READ10COLD`, `READ10WARM` x4, `READTOC`, `PLAYMSF`, `PLAYING`, `STOP4E`; README table row
    `/CD`) with the disc a mixed or audio-first CD, then the SAME binary on the core and
    `xe10t_decode.py` compare. Record: the TUR rows' st/err/sense. If the first CHECK is again
    06/29/00 and the second 06/28/00 on a drive whose READ(10) and PLAY now succeed, the drive is
    good and the machine's answer is the reference: change the RTL's first-TUR and second-TUR
    answers (a power-up UNIT ATTENTION 06/29 state distinct from the mount-change 06/28 one) and
    turn the WAIVED lines into assertions. If it answers NOT READY or GOOD as NP2kai, the divergence
    is the drive's and the waiver becomes an assertion of the core's NP2kai answer. For (a), with
    the same drive playing a known track (PLAYMSF row, up to 3 s), record the Xe10's LINE OUT as
    `tools/hwprobe/README.md` step 3 describes (stereo, 16-bit, AGC off, gain fixed), then record
    the core's analogue or HDMI audio playing the same track at 0 dB with the same gain chain and
    compare RMS of the matched window (`tools/av_cdda_match.py` gives the track offset and pitch).
    The ratio picks the OSD step (0, -2 ... -12 dB) that becomes the default. **Done when:** (a) is
    captured and the OSD default (and `docs/user/options.md`'s statement) follows the measured step,
    and (b) is captured with a known-good drive and `tb_pc9821_atapi_xe10_tur`'s WAIVED lines become
    assertions of what it reads (or the divergence is confirmed and the waiver removed); the new
    rows for READ(10), READ TOC and PLAY from that capture are added to the bench as asserted
    values.

    **ATAPI READ across a disc change: the sense.** **UNVERIFIED (INFERRED).** A mount during an
    active READ(10) ends the command with CHECK CONDITION, ILLEGAL REQUEST, ASC 0x21 after the
    buffered sector drains (`pc9821_atapi.sv` `rd_medchg`, `tb_pc9821_atapi` C30): NP2kai's answer
    only (`atapicmd.c:586`/`:705`/`:796` set `drv->asc = 0x21` when `sxsi_read` fails). A real MMC
    drive more likely reports UNIT ATTENTION 6/28 (medium may have changed) or NOT READY 2/3A, and a
    driver that decodes the sense takes a different path. Affected software: none known
    (MSCDEX/NECCDD read errors only). No XE10T row does this yet. **Test:** extend `/CD` with a row
    `READSWAP`: READ(10) of 64 sectors from LBA 16, the host reads the first sector's 2048 bytes,
    then waits up to 10 s for the operator (prompt on screen) to press the drive's eject button and
    close a different disc, polling the status (BSY/DRQ/ERR) with the ARTIC deadline; then REQUEST
    SENSE, then TEST UNIT READY x2 with REQUEST SENSE after each CHECK. Record st/err, bytes read,
    and each sense triple. Outcomes: 6/28 or 2/3A with no 0x21 means the RTL's `rd_medchg` sense and
    C30 change to that; 5/21 matches NP2kai and the item is closed after a CD title is checked
    across a swap on a card. A drive that refuses the eject (prevent-removal) or finishes the read
    before the swap is a non-result: lengthen the READ. **Done when:** the capture is on a
    known-good drive, and RTL and C30 follow it, or NP2kai's answer is accepted.

    **ATAPI READ CAPACITY: count or last LBA, and with no medium.** **CAPTURE-PENDING.** The core
    returns the sector count (`pc9821_atapi.sv` `8'h25: t_build(K_CAP, 12'd8, 16'd8)`, bench C6/C7:
    `{0,0,0,ISO_SECS,0,0,8,0}`) and succeeds with no disc, as NP2kai does
    (`atapicmd.c:318`, `atapi_cmd_read_capacity`: `totals` as is, and the not-READY error is skipped
    for `IDETYPE_CDROM`); MMC returns the last LBA (count minus one) and NOT READY 2/3A with an
    empty drive. Affected: a driver that sizes the disc from READ CAPACITY (none known on the PC-98
    set; NECCD/MSCDEX use the TOC). **Test:** add rows to `/CD` (it currently has no READ CAPACITY):
    READ CAPACITY (CDB 25 00 x10) with the disc after the TURs have settled, with the byte count at
    8, then, after the operator ejects the disc (prompted), the same READ CAPACITY and a REQUEST
    SENSE. Record the 8 returned bytes, st/err, sense. Outcomes: LBA field = the disc's sector count
    (the PROBE disc's size, as READ TOC's lead-out gives) confirms the core; count minus one means
    the RTL returns last LBA; CHECK with 2/3A on the empty drive means the RTL must fail it. **Done
    when:** READ CAPACITY with a disc and with the tray empty is captured on the Xe10's CD drive (a
    known-good one) and the RTL follows it with a bench whose values are the capture's.

171. **CD-DA ring depth against slow SD-card reads.** **WORK.** A microSD read can take nearly half
    a second in the worst cases (observed on a card), and the CD-DA ring has to ride that out (so
    trade T79, a smaller ring, is refused). Now: `cdda` (`src/soc/cdda.v`,
    `module cdda #(parameter CLK_AUDIO_RATE, parameter RING_WORDS = 6144)`) holds 6144 stereo words
    (139 ms, 10.4 sectors; ao486's ring was 2048). The drive asks for data from the ring's fill
    level: `CDDA_REQ <= (filled_cnt <= REQ1_MAX)` with `REQ1_MAX = BUFFER_SIZE - SECTOR_SIZE - 8`
    (5548 words), and `CDDA_REQ4` at `REQ4_MAX` (3784). `pc9821_atapi` issues a fetch in `E_IDLE` on
    `AUDIO_EN && daflag == DA_PLAY && ... cdda_req && dalength != 20'd0`
    (`e_nsec <= fetch4 ? 3'd4 : 3'd1`), so in steady state it refills one sector as soon as the ring
    drops under 5548 words: the cover when a fetch starts is at most 5548 words = 126 ms at 44100 Hz
    (about 9.4 sectors), not the full 139 ms, and a fetch that starts late (the engine busy with a
    data read or a header fetch) has less. When the ring is empty at a 44.1 kHz tick the drain sends
    silence (`if(filled_cnt == 0) begin audio_l <= 0; audio_r <= 0;`), and `CDDA_PLAYED` pulses only
    per 588 words really taken out, so the drive's played position (`daplaypos`, the SUB-CHANNEL
    position and the end of the track) stalls while the ring is dry and resumes when data returns: a
    dropout is a gap of silence, not a skip, and time stands still with it. The core has no underrun
    indicator today: the `--dbg-cd` log's PLAYER record (type 11, `decode_cdlog.py`) carries status,
    position, remaining length, engine-idle and `cdda_req`, and nothing says the ring ran dry. Not
    established: how long a stall can reach the ring (the SD request goes out through `sd_rd[4]`,
    and the framework's HPS-side reader, which is not in this tree, may or may not buffer ahead);
    the worst stall is the "nearly half a second" above, which has no capture behind it.
    **Instrument to add (a `--dbg-cd` build option):** in `cdda.v`, count the 44.1 kHz ticks where
    `filled_cnt == 0` while the drive is in `DA_PLAY` with data left (not at the end of the track),
    keep the longest run of consecutive ones (in ticks) and the number of runs, and carry them in a
    new record type of the `--dbg-cd` log (add its length to `LEN` in `tools/decode_cdlog.py` and to
    its `--selftest`, and keep `tools/check_dbglog_contract.py` green); report the time from
    `sd_rd[4]` to the first word of that fetch as well, which separates the card's read latency from
    the ring. **Done when:** (1) the instrument is in with a fail-first bench (a `cdda` bench that
    stops the writer for N sectors' time and expects the run length and count the arithmetic of the
    44100 Hz tick gives, failing on a build without the counter) and its decoder selftest; (2) a
    play of a long CD-DA track on a card with a slow microSD records the worst stall and the
    underrun count, kept with the capture; and (3) either the longest dry run is zero over the whole
    track and the ring is left as is, or a deeper ring is raised as a trade with its fit numbers: a
    ring that covers 0.5 s needs about 22.1k words plus 596 for the refill threshold, so 24576 words
    (12 banks, about 84 M10K at 7 a bank against 21 today, roughly 4x), which also needs
    `RING_WORDS` and `read_bank_q` (2 bits, guard 4096..8192) widened.

190. **FDC VFO timer: the held masked expiry on a card.** **NEEDS RE-VERIFICATION.** The VFO
    one-shot holds an expiry that happens while 0x94 TMSK (bit 2) is clear and shows it when TMSK is
    set again, as the machine does; only a trigger (0x94 bit 0 written 1) clears it. In
    `src/pc9821/storage/pc9821_fdc.sv`: `vfo_trig = dor_wr && din[0]` clears `vfo_out`/`vfo_q` and
    reloads `vfo_cnt`; `vfo_out <= vfo_out || (vfo_run && (vfo_cnt == 0))` latches the expiry; the
    line is `vfo_q <= (...) && (dor_wr ? din[2] : ctrlreg[2])`, so TMSK only gates `vfo_out` onto
    `irq`. The machine: `docs/probes/KIT2-XE10-FD0.TXT:4` (`XE10CFG /FD`, row FDVFO: 0x94 <- 09, 08,
    200 ms, 0C with IR11 masked: `irr200ms/irr0C/irrdrain 90 98 98 rise=00000003 sis=80`, so IRR bit
    3 is clear through the 200 ms, rises within 3 ARTIC ticks of the 0C, and SENSE INTERRUPT STATUS
    (80) does not drop it). Bench: `tb_pc9821_fdc_vfo` V5 (fails without the hold). Only software
    that writes TMSK without a fresh trigger can see the difference. Windows 95's HSFLOP.PDR writes
    0x1C (TMSK set, no trigger bit); in both of its recorded --dbg-fdc runs (236 and 5441 writes to
    0x94, the w95fd lane's captures; these two logs are not under `docs/`) every write that sets
    TMSK without a trigger comes within 1 ms of a trigger write, so no held expiry is shown. The
    BIOS (0x94 <- 0D, 0C) always re-triggers. No other affected software is known. The only core
    capture of FDVFO, `docs/probes/core/KIT2-CORE-KIT-FD0.TXT`, is of a build before the change
    (`rise=00FFFFFF`, never rose), so it is no evidence for the current core. **Done when (card
    test, no Xe10 needed):** (1) on a card with the change, run the kit-2 step `XE10CFG /FD`
    (`tools/hwprobe/xe10cfg`, section `fd_mode`, row FDVFO; `tools/hwprobe/xe10kit2/mkkit2.py` runs
    it as `FD0.TXT`) from a cold boot with both drives empty, decode with `xe10cfg_decode.py`, and
    commit the capture as `docs/probes/core/KIT2-CORE-KIT-FD0-<build>.TXT` (core README row). Pass:
    `irr200ms=90`, `irr0C=98`, `irrdrain=98`, `rise` from 00000001 to 00000003 (the decoder prints
    "item 190 corner"). Fail: `rise=00FFFFFF` or `irr0C=90` means the hold is not in the bitstream
    or the fit; the bench is then wrong about the RTL that ran and the bench and RTL need
    re-checking. (The Xe10's `sis=EE` after the drain on a second read is not a core requirement.)
    (2) Windows 95's B: drive (a 720 KB floppy read and a directory listing in Explorer) and a DOS
    floppy boot (the `change`/`floppy` rows of `docs/game-sample.md`) pass on the same card, by eye
    from screenshots (`docs/mister-testing.md`). If (2) fails and (1) passes, capture HSFLOP.PDR's
    0x94 writes with `--dbg-fdc` and look for a TMSK-only write after an expiry; that is a new fact
    about the driver, so raise it rather than reverting.

194. **Ready change on a floppy insert with the motor stopped.** **CAPTURE-PENDING** for the insert
    with the motor stopped and for the motor-on measurement. At POST the Xe10 BIOS writes 0xBE <- 07
    (EMTON set), so 0x94 bit 3 drives the floppy motor, and its IRQ11 handler counts [0x0485] down
    once per VFO-timer interrupt (0x94 <- 0D, 0C) and stops the motor (0x94 <- 00) when it reaches
    zero, 150 interrupts (13.6 s) after the last INT 1Bh command (the core's trace, sections A and
    C; the probe's `bda0485=6D` there is 150 less the 41 interrupts served since; the Xe10's /FDPORT
    start reads `bda0485=73`, so it runs the same countdown, while the XAUTO captures do not time
    its interrupts). The core follows NP2kai's drive model (`ai_gate` in `pc9821_fdc.sv`, NP2kai
    diskdrv.c): with EMTON set and the motor off, an insert raises no ready-change interrupt until
    the motor bit rises, while an eject still reports C9. In the RTL:
    `wire ai_gate = !chgreg[2] || ctrlreg[3];` gates `ai_ready` into `rdy_ai`, and `dor_ai`
    announces the held ready at the 0x94 bit-3 rise
    (`src/pc9821/storage/pc9821_fdc.sv:248-251,351` `wire ai_gate = !chgreg[2] || ctrlreg[3];`); the
    source is NP2kai `fdd/diskdrv.c:239` (`if ((!(fdc.chgreg & 4)) || (fdc.ctrlreg & 0x08))`) and
    the motor-rise announcement in `io/fdc.c:1106-1115` (`fdc_o94`, `fdc.chgreg & 4`, every
    `fdd_diskready` drive gets AI|drv). NP2kai is the only source for the gate; no capture shows
    what a real drive does with an insert while the motor is stopped (the Xe10's /FDPORT row MC4
    only measures the motor-on rise, and `XE10T-XE10-FDC2A/B.TXT` ran with the drives empty).
    Software affected: a game that polls the BIOS result byte for the insert (Burai Part 2, drive 2:
    `docs/user/compatibility.md` says to mount within about 10 s of the prompt) misses a disk
    mounted after the motor stopped; no other title is known. If the Xe10 does raise IR11 at the
    insert, the core's behaviour is wrong for that game and for any BIOS disk-change poll. The
    motor-on ready interrupt: the Xe10 raises IR11 95-534 us after 0x94 <- 08 with 0x00BE bit 2 set
    (XE10N v1 /FDPORT MC4, two runs: 29 and 164 ARTIC ticks, `irr_on=18`;
    `docs/probes/XAUTO-XE10-FDPORT.TXT`, `XAUTO2-XE10-FDPORT.TXT`). The core raises it in the 10 us
    tick of the 0x94 <- 08 write (`docs/probes/core/FDCT-CORE-e21f550a-FDPORT-dbgfdc.txt`, section
    B: the line stays high, with no record lost, until the probe's SENSE INTERRUPT STATUS a second
    later, C0 then 80; `tb_pc9821_fdc_motor_ready`), 95-534 us sooner than the Xe10. That is the
    maintainer's decision: matching the Xe10 adds guest-visible latency, so `pc9821_fdc.sv` keeps
    the immediate interrupt. The core's v1 MC4 rows (0.71 s, 15 ms, 0.33 s and 0.44 s, the last two
    with two rises) are the probe's IRR sampler: with IR11 masked and its input held high,
    `pc9821_pic.sv` keeps IRR bit 3 set, so v1 read it as 0 only when an interrupt handler wrote
    OCW3 0x0B between `nx_sirr`'s OCW3 0x0A and its read, which turned the read into the ISR. XE10N
    v2 (`tools/hwprobe/xe10t/sec_ncom.inc`) takes every slave and master OCW3-then-read pair under
    cli, so a rise it counts is a real 0-to-1 of the IRR bit, and its motor-on watch counts against
    the IRR sampled just before the write (`tools/hwprobe/xe10t/sec_fdport.inc`), so a rise already
    in place at its first sample counts. On the core v2 reads MC4 `rises_on=1 t_ir11=5` and
    `t_ir11=4` with `irr_on=18` in two runs (`docs/probes/core/XAUTO-CORE-FDPORT-v2.TXT`): the time
    of the watch loop's first sample. **Xe10 test (new attended section `/FDINS` in XE10N, next to
    `/FDPORT`; no such section exists: `sec_fdport.inc` reads no media and `/FDW` needs a scratch
    disk; the harness has no operator prompt, so the section prints a banner and waits a fixed
    window per step):** reuse `fp_mc`'s setup and `fp_watch` (slave IRR bits 3 and 2 with IR11/IR10
    masked, rises counted and the first timed, as `/FDPORT`), with the BIOS owning the motor (0x0480
    bit 4), then for b = 4 (EMTON, the BIOS setting) and then b = 0 (control: NP2kai's ungated
    case): (1) 0x00BE <- 03|b; drive 2 (unit 1) holds a disk; 0x94 <- 08, drain SENSE INTERRUPT
    STATUS to 0x80, 0x94 <- 00, wait 1 s so the motor is off; (2) banner "EJECT drive 2": watch 15
    s, record the IRR rise time, MSR (0x90), SENSE INTERRUPT STATUS until 0x80 (expect C9 as the
    core has), SENSE DEVICE STATUS ST3 of unit 1 (RDY bit), and 0x00CC; (3) banner "INSERT a 2HD
    disk in drive 2": the same 15 s watch and records, and repeat the SIS and ST3 reads at 1 s and 5
    s after the IRR rise or, if none rose, at the window's end; (4) 0x94 <- 08 (motor on) with the
    same watch: record the IR11 rise time and SIS (C0|u/80). Run the SAME binary on the core first
    (the operator mounts through the OSD at the banner), then on the Xe10, raw captures committed
    under `docs/probes/` and decoded in `xe10t_decode.py` (with a selftest row). Results: (a) at
    step 3 with b=4 no IR11 and SIS = 80, then the rise and C0|u at step 4: the Xe10 gates as NP2kai
    and the core is right (the item closes; `docs/user/compatibility.md`'s Burai note states the
    measured behaviour); (b) IR11 and SIS = C0|u (or C8|u first, then C0|u after the drive turns
    ready) at step 3 with b=4: the machine does not gate; the core's `ai_gate`/`dor_ai` go away and
    the ready change raises at insert whatever 0xBE bit 2 and 0x94 bit 3 say, and the Burai note is
    deleted; (c) the insert answers differ in code or timing from the b=0 control: copy both, with
    the delay of the ready after the insert (DISK_DELAY = 20 frames is NP2kai's own value, not
    measured), into the bench. If the Xe10's drive 2 cannot be ejected by the operator (the
    machine's removable-drive arrangement is not documented in the repository), run it on drive 1
    and say so. **Done when:** that capture exists, and `pc9821_fdc.sv` and the compatibility note
    follow the insert answer, with the gate cases of `tests/pc9821/tb_pc9821_fdc_ready_change.sv`
    (the 0xBE bit 2 set, motor off, insert, no interrupt cases) changed to fail on the old gate and
    pass on the new, expected values taken from the capture rows, never from the RTL.

203. **Two floppy titles stay black on the core: a 15x512 2HD and a 16x256 2DD disk.** **NEEDS
    RE-VERIFICATION.** Neither failure has been traced; both D88 dumps mount (headers walked: every
    track present, C/H/R/N and sector sizes consistent) so the fault is in what the IPL does next.
    **Core now.** `pc9821_fdd_media.sv` (`mode_ok`, "wire mode_ok = is_d88[req_u]") serves a D88
    only in its class: a 2DD-class disk (fd_type major 0/1) answers only with the controller in 2DD
    mode and the unit's rpm bit 0; a 2HD class (major 2) only in 2HD mode, a minor-0 one never at
    the rpm bit set. `pc9821_fdc.sv` line 4 (0x00BE bit 2 `fd_auto`) and the **Floppy mode** /
    **Boot order** OSD entries (`docs/user/options.md` lines 47-48) pick the 1M or 640K interface;
    the Xe10 BIOS (real ROM) does the boot and the INT 1Bh work, so the question is which FDC
    answers it gets. **Disk 1, the 2HD title** (`docs/user/compatibility.md` line 58; Solitaire
    Royale, D88 and NFD dumps both black): D88 fd_type 0x20, 15 sectors x N=2 on every track. Its
    IPL (1 sector, N=2) is `mov al,[0584]` -> `[DA]`, `out 68h,8`, INT 18h AH=40h/42h CH=C0h, then
    INT 1Bh AH=46h (MFM read) one sector at a time into 0060:0000 from R=3 on, DA taken from BDA
    0x0584; if DA bit 7 is set (0x90) it reads 15-4 more sectors (R up to 15), else 9-4. So it needs
    the BIOS to boot it as DA 0x90 (1.25 MB mode) and 15-sector MFM N=2 reads on the 1M interface.
    NP2kai (same firmware, simulated BIOS hooks) reaches the title; its boot reads the IPL as 1.25
    MB first, then 1.44 MB (`bios/bios1b.c` `boot_fd1` line 721, `boot_fd` lines 772-813, devtype
    table from line 1056), so whether the real Xe10 BIOS boots this layout is unknown. **Disk 2, the
    2DD title** (`compatibility.md` line 400; Savior, Disk 1 and Disk 2): D88 fd_type 0x10, 80
    cylinders x 2 x 16 x 256 (N=1). Disk 2 sector 1 is all 0x40 bytes (not a boot sector; Disk 1 is
    the boot disk). Disk 1's IPL (4 x 256 B loaded at 1FC0:0000) tests `[0584]`: DA 0x70 takes the
    2DD path (INT 1Bh AH=0Eh AL=5Fh, AH=07h recalibrate on DA `[0584]`, AH=56h reads of N=1 sectors,
    then a 0x70 hand-off); any other DA takes a 2D path (AL=50h, AH=56h reads) whose every read
    failure jumps back to the start (`jc` to offset 0x13), the infinite retry seen. So the title
    works only when the BIOS boots it as DA 0x70 and then reads 16x256 MFM sectors. NP2kai is black
    on it too, so the dump or a check cannot be excluded; the Known issues on floppy copy protection
    and media (`docs/user/troubleshooting.md` lines 64-74: no CRC/deleted marks, READ ID returns the
    track and head registers, 2DD on the 1M interface timed at 360 rpm) are only candidates. The
    Boot order `640K` entry (boots only the floppies in 640K mode and sets that interface) is not
    recorded as tried on this disk; run it first. **Unknown:** the DA the core's BIOS passes
    (`[0584]` at IPL entry) for each disk, the first FDC command that fails, whether the Xe10 boots
    either disk. No capture of a real 2DD or 15x512 boot is in `docs/probes/` (`FDMODE-XE10*.TXT`
    hold only INT 1Bh SENSE on DA 0x90/0x70). **Done when:**
    1. On the core, for each disk: a `--dbg-fdc` capture of the boot
       (`tools/decode_dbglog.py CAPTURE --fdc`, `docs/debug-instruments.md`) plus a `--dbg-cpu`
       sample or `--dbg-trig pc:1FC0:0000` to confirm the IPL runs (for the 2HD one the IPL is at
       0000:0000 after the BIOS's copy, check by CS:EIP), `[0584]` read at the stop, the 2DD disk
       also with Boot order `640K` and Floppy mode `640K`. Record the first READ ID/READ DATA/
       RECALIBRATE whose result differs from NP2kai's for the same D88 (NP2kai `fdd_operate`,
       `bios/bios1b.c`, with TRACEOUT enabled, or its FDC `io/fdc.c`), and the result bytes
       (ST0-ST2, C/H/R/N) the IPL rejects.
    2. If the divergence is in the core's FDC or media path, fix it with a fail-first bench built
       from NP2kai's answer for that command (`tb_pc9821_fdc*`, `tb_pc9821_fdd_media_d88`), and move
       the title's row to works.
    3. If the core matches NP2kai (and the 2HD one still fails only in the core), or both agree on a
       failure: write the 2HD dump to a real 2HD disk with `tools/hwprobe/fdwrite` (MFM N=2 SC=15 is
       in its BIOS format table, `d88tofdw.py` lines 30-35; `FDWRITE image.FDW 1`, verify with `/V`)
       and boot it on the Xe10 with the same boot order; the capture shows the machine boots it
       (then the core is wrong at the step found in 1) or stays black (then the row says so, citing
       the capture). FDWRITE writes only 2HD units 1 and 2 (DA 0x90/0x91), so the 2DD title needs
       either an extension of `fdwrite` to the 640K interface (DA 0x70) or an original disk; until
       one exists, its row stays "not established" with the step-1 trace.

212. **ATAPI MODE SELECT with no data-out phase.** **CAPTURE-PENDING** (the Xe10's CD drive has
    never been sent MODE SELECT; `docs/probes/XE10T-XE10-CD.TXT` holds only A1/00/03/28/43/47/4E
    packets from an empty drive, and its READ(10)/READ TOC/PLAY rows time out). Now:
    `src/pc9821/storage/pc9821_atapi.sv` takes
    `8'h55: begin   // MODE SELECT: accepted without its parameter list (NP2kai workaround)` (line
    995): CDB byte 1 bit 0 (SP) set answers ILLEGAL REQUEST / INVALID FIELD, otherwise `t_cmddone`
    at once - no DRQ, no data-out phase, the list length (CDB bytes 7-8) is not read. MODE SELECT(6)
    (0x15) is not decoded and falls to `default: t_sendabort;` (line 1039). The `S_DATA` state only
    serves data-in (`data_in = (st == S_DATA) && status[3]`, line 637; the only write path into the
    data port is the 12-byte CDB, `pkt_w4`, line 687), and the MODE SENSE pages are ROM constants
    (`rom[]`, line 262; page 0x0E at `ms_pidx`, line 556), so a page 0x0E written by a host is
    neither stored nor read back. Reference: NP2kai is the same: `cbus/atapicmd.c:345-348`
    dispatches 0x55 only, `atapi_cmd_mode_select` (1021-1041) reads `leng` for a trace, answers
    ILLEGAL REQUEST / INVALID_FIELD_IN_CDB for SP, else `cmddone(drv); /* workaround */` (the
    `sendabort` branch is `#else`); 0x15 reaches `default: ... sendabort(drv)` (395-398). MODE SENSE
    page 0x0E returns the constant `defval_pagecode_0e`/`chgval_pagecode_0e` (970, 987, 1156-1160);
    the only use of a volume byte is commented out (`//np2cfg.davolume = drv->buf[11];`, 1169), so
    NP2kai never applies page 0x0E either. MAME (`src/devices/machine/t10mmc.cpp`) enters
    SCSI_PHASE_DATAOUT with the list length for MODE SELECT(6) (152-157, length = CDB byte 4) and
    (10) (496-501, length = CDB bytes 7-8), and consumes the list at 1616-1650 (block descriptor,
    then pages; page 0x0E sets only the SOTC bit, and routing/volume are only logged). So both
    references agree the audio page has no effect on playback; they differ on whether the command
    waits for a list. Unknown: whether the Xe10's drive (the capture's model string is a Sony
    CDU76E-NE; the CD-ROM firmware is the drive's, not NEC's) raises DRQ with CoD=0/IO=0 for a
    non-zero list, what it answers for MODE SELECT(6) (ATAPI drives are not required to implement
    it) and for PF=0 or SP=1, and whether a MODE SENSE(10) of page 0x0E reads the stored values
    back. Software that depends on it: none known; NECCDD.SYS (NEC CD-ROM commands, page 0x0F via
    MODE SENSE) and PATACD.SYS are not shown to send MODE SELECT, which the CD-session capture in
    "Done when" settles. **Xe10 test** (extend `tools/hwprobe/xe10t/sec_storage.inc` `/CD`, whose
    `atapi_cmd` (line 1478) handles data-in only: add a data-out leg; no disc needed, so it also
    runs on an empty drive; run the same XE10T.COM on the core first, `tools/hwprobe/README.md`).
    Per case: select bank 1 (0x432) and the device found by the section's scan, features 0,
    byte-count limit 0x0018, PACKET 0xA0, wait DRQ, write the CDB as 6 words to 0x640, then record
    0x644 (interrupt reason), 0x646/0x64E status, 0x648/0x64A byte count, ERROR, the ARTIC ticks to
    DRQ and to completion (as the existing rows). Cases: (a) MODE SELECT(10)
    `55 10 00 00 00 00 00 00 00 00` (PF=1, length 0): expect GOOD with no DRQ (the core's present
    answer); (b) MODE SENSE(10) `5A 00 0E 00 00 00 00 00 18 00` to read the 24 bytes of page 0x0E as
    found; (c) MODE SELECT(10) `55 10 00 00 00 00 00 00 18 00`: after the CDB, record whether DRQ
    rises with 0x644 = 0x00 (data-out), the byte count, and, if it does, write 12 words (8-byte
    header of zeros, then page 0x0E bytes 0E 0E 04 00 00 00 00 4B 01 FF 02 FF 00 00 00 00 with the
    volume bytes changed to 80) and record the status, interrupt reason and error after the last
    word; (d) MODE SENSE(10) page 0x0E again, current and changeable (CDB byte 2 = 0x0E, 0x4E): does
    it read back the written volumes; (e) MODE SELECT(6) `15 10 00 00 14 00` with a 20-byte list,
    same record; (f) case (c) with SP=1 (`55 11`), and PF=0 (`55 00`). Put the capture in
    `docs/probes/`. Outcomes: DRQ with CoD=0/IO=0 for a non-zero list means the real drive waits for
    the list, so a DATA-OUT phase (consume the words, store page 0x0E, serve it from MODE SENSE) is
    the faithful answer, and (c)-(d) say whether the stored values read back; an immediate GOOD (no
    DRQ) in (c) means NP2kai's completion matches the machine and this item closes with a
    known-issue note; an ILLEGAL REQUEST / INVALID FIELD in (c), (e) or (f) fixes the core's answer
    for that CDB, whatever the list does; an ILLEGAL REQUEST for (e) makes the core's 0x15 abort in
    NP2kai's `default` arm wrong too (the real answer is a sense error, not an abort). **Done
    when:** the capture above is in `docs/probes/`, and the core answers each case as the Xe10 does,
    with a fail-first `tb_pc9821_atapi` case per CDB whose DRQ/IO/CoD, byte count, status and ERROR
    values come from the capture rows (not from the RTL, and not NP2kai where they differ); if a
    data-out phase is needed it consumes the list words written to 0x640 and, if (d) reads them
    back, page 0x0E is served from the stored bytes; if the capture shows an immediate GOOD, the
    limitation is recorded in `docs/user/troubleshooting.md` Known issues and this item closes.

245. **ATAPI READ CD (0xBE) and READ CD MSF (0xB9).** **WORK.** NP2kai implements both
    (`cbus/atapicmd.c` dispatch 0xBE at l.330, 0xB9 at l.336; `atapi_cmd_read_cd` l.811,
    `atapi_cmd_read_cd_msf` l.917); the core aborts them: `pc9821_atapi.sv` opcode `case` ends in
    `default: t_sendabort;` after the comment "0xBE READ CD / 0xB9 READ CD MSF are implemented by
    NP2kai ... and not here", a divergence from the primary reference. NP2kai's behaviour, to be
    matched (the sector-type field `cdb[1]` is ignored; the RTL has no READ CD path):
    - 0xBE: LBA = cdb[2..5], count = cdb[6..8] (24 bits), data selection = cdb[9]. Count 0 completes
      (`cmddone`, no data); an LBA beyond `totals` or an unreadable sector ends
      `atapi_dataread_errorend`: CHECK, ILLEGAL REQUEST, ASC 0x21 (the core's existing read-error
      answer).
    - Track type comes from the sector's track (`trk[i].adr_ctl == TRACKTYPE_AUDIO`; a sector in no
      track counts as audio): an audio sector returns all 2352 bytes whatever cdb[9] says. The PCD
      header's table already holds each track's control nibble (`cue2pcd.py header()`:
      `ctrl | (lba << 8)` at 16 + 4 * i; the core keeps only `ctrl0` and `tracks` and reads the rest
      for READ TOC from the header buffer).
    - A data sector is built from the raw 2352 bytes: bits 7/6:5 select sync (bit 7, only with a
      header), header (cdb[9] bits 6:5 = 01 or 11), subheader (10 or 11), user data (bit 4) and
      EDC/ECC (bit 3). Sync = raw[0..11] (12), header = raw[12..15] (4), a subheader without user
      data = 8 zero bytes, user data = raw[24..2071] (2048, `rawdata + 12 + 4 + 8`: right for MODE2
      form 1, shifted 8 bytes for MODE1), EDC/ECC = raw[2064..2351] (288,
      `rawdata + 12 + 4 + 2048`). Bytes are concatenated in that order; the count is their sum (0 if
      nothing is selected: DRQ with 0 bytes). With sync+header+data+EDC/ECC (0xF8) the reply is 2352
      bytes, user data only (0x10) 2048 bytes copied from raw+24.
    - The reply's byte count is `drv->cy = bufsize` (up to 2352), so `atapi_dataread_end`'s 2048 is
      overwritten; interrupt reason IO, DRQ, interrupt as READ(10). The next sectors of a
      multi-sector count are served by ideio.c's `IDETC_ATAPIREAD` arm (l.1639) which calls plain
      `atapi_dataread`: plain 2048-byte cooked reads of the following LBAs, not READ CD answers.
      Match this or raise it.
    - `sxsicd_readraw` (`fdd/sxsicd.c` l.76) FAILS when the track's sector size is 2048
      (`secsize == 2048 && !isPhysicalCD`): READ CD on a plain ISO answers ILLEGAL REQUEST / 0x21
      (NP2kai's intent: its `atapi_cmd_read_cd` passes a null drive to `atapi_dataread_errorend`
      there, so that path is untested in NP2kai); it works on a PCD and on the raw 2352-byte image
      the core mounts (`tb_pc9821_atapi` C28).
    - 0xB9: start = cdb[3..5] (M,S,F), end = cdb[6..8]; BCD when NEC mode (`damsfbcd`, set by MODE
      SENSE page 0x0F, already in the RTL) else binary; pos = (M*60+S)*75+F; count = end - pos (0 if
      end <= pos); pos - 150 (0 if below 150); then `atapi_cmd_read_cd(pos, count)` with cdb[9] as
      the data selection (a plain MSF CDB has no such byte at cdb[9]; NP2kai reads it regardless).
      Needed in RTL: a 1176-word reply buffer (the current one is 1024 words,
      `dp_words <= 11'd1024`), a per-reply byte count in place of the fixed `cy <= 16'd2048`, the
      track-type lookup from the PCD header buffer, the sync/header/user/EDC offsets in the block
      fetch (`e_off_add`, `e_n`), and the MSF decode; roughly 300-500 RTL lines plus benches. GET
      CONFIGURATION (0x46) keeps NP2kai's little-endian feature header and 512-byte reply, and READ
      SUB-CHANNEL its 0x12 length, both MMC deviations NP2kai has. Software: none known; no PC-98
      driver or title in the tree issues 0x46, 0xBE or 0xB9 (the CD-ROM players read with READ(10)).
      Open points for the owner: NP2kai's MODE1 user-data offset (+24) contradicts MMC (+16) and
      MAME's `t10mmc.cpp` READ CD (l.612-700, which also rejects illegal field combinations); follow
      NP2kai unless a title needs MMC. **Done when:** a bench (extend `tb_pc9821_atapi`, fail-first
      against the current abort) issues 0xBE on the PCD and raw 2352 images of C28 for cdb[9] =
      0xF8, 0x10, 0x00, 0x90, 0xA0, 0xE0, 0x08, a sector in an audio track (2352 bytes) and an
      out-of-range LBA, and 0xB9 in binary and BCD MSF (with count <= 0 and pos < 150), and checks
      the byte count in 0x644/0x648/0x64A and the bytes against the image offsets above, the
      expected values taken from NP2kai's code as quoted (never from the RTL); a plain ISO answers
      0x21; and a multi-sector 0xBE continues with 2048-byte reads. Optional Xe10 test (the drive is
      a Sony CDU76E-class unit, so its answers show what the real drive does, but NP2kai stays the
      reference): add a READ CD row beside `READ10WARM` in `tools/hwprobe/xe10t/sec_storage.inc`'s
      `/CD` section (a MODE1 data disc inserted; the existing capture
      `docs/probes/XE10T-XE10-CD.TXT` had no disc, so it holds no READ CD answer): packet 0xBE with
      LBA 16, count 1, cdb[9] = 0xF8 then 0x10, record status, error, byte count (0x648/0x64A) and
      the first 32 bytes. A 2352/2048 count means the drive matches NP2kai; an abort or a shifted
      user-data offset is a real divergence to report here before building.

253. **ATA status answers: the READ NATIVE MAX rewrite, SET MULTIPLE 1, the spec-derived readings
    and SRST.** **CAPTURE-PENDING** / **UNVERIFIED (INFERRED)**. The busy status, the out-of-range
    READ SECTORS, SET FEATURES AA, the generic abort's 0x51, the absent device 1's task file and a
    command written while a READ is busy follow the Xe10 (`tb_pc9821_ata_ideki`). Open parts: (a)
    READ NATIVE MAX (0xF8). `pc9821_ata.sv` answers `8'hF8: abort_measured(4'd9);` (ERROR 04, STATUS
    51, Sector Count and Number forced to 01/01, cylinder and drive/head kept). The capture
    `docs/probes/XE10Z-XE10.TXT:218-219` (`NMX F8 dh=E0 ... sc_sn_cl_ch_dh= 01 01 09 00 E0 st=51`)
    measures SC=01; `xe10z.s` `nmx_one` writes no SC/SN/CL before F8 (the registers hold what the
    preceding IDENTIFY left), so SN 01 may be the BIOS's value and the SN rewrite is inferred from
    the A1 row (`XE10Y-XE10-K3M.TXT:43`). NP2kai loads the count instead
    (`cbus/ideio.c:1162-1173`, `sn = totals & 0xff`), so it cannot settle it. The `F8SN` row
    (`tools/hwprobe/xe10t/sec_idek.inc:943-957` `mov si, offset nk_t_f8`, SC=5A SN=A5 CL=3C
    preloaded, then `regs=` 0x0642-0x064C) is in the binary, but the archived run's copy of it was
    lost in the damaged sector (item 300; `docs/probes/XAUTO-XE10-IDEK.TXT` ends before it). SC/SN
    after the other aborts (E4, B0, 00, EF AA, C6) are unlogged. Software: none known (no PC-98
    driver issues 0xF8). (b) SET MULTIPLE (0xC6). The capture `XAUTO-XE10-IDEK.TXT:59-68` (SETMULT)
    shows the Xe10's CF accepting n=1 (`st=50 err=00 w59=0101`) and aborting
    n=2,3,4,8,16,32,64,128,255 (`st=51 err=04 w59=0100`); its IDENTIFY word 47 is 0x0001. The core
    accepts exactly 2/4/8/16/32/64/128 (NP2kai's list, `ideio.c` case 0xC6; `pc9821_ata.sv` `8'hC6`)
    and aborts n=1, which the machine accepts; its word 47 is 0 and word 59 is 0. n=0 was not
    probed. Software: a driver that sets 1 sector per block would see an abort (none known). (c)
    DEVICE RESET (0x08) on the CD's bank. The Xe10 capture
    `docs/probes/KIT1-XE10-IDEPROBE.TXT:94-95` (bank 1, the ATAPI drive: IDENTIFY row
    `0648=14 064A=EB`) reads after EXECUTE DEVICE DIAGNOSTIC `status = 00, ERROR = 01` (as the core:
    `tb_pc9821_atapi`) and after 0x08 `status = 80 ; ERROR(0642) = 80`: the probe polls `loop` x
    65535 for BSY clear
    (`tools/hwprobe/ideprobe/ideprobe.s:826-840` `mov al, 0x08 /* DEVICE RESET */`), so BSY was
    still set when the poll gave up (about 0.1 s, inferred) and the ERROR read was taken under BSY.
    The core (`pc9821_atapi.sv` `8'h08`) answers 00/01 at once (`tb_pc9821_atapi` C2: `ERROR 0x01`,
    `STATUS 0x00`), NP2kai ORs 0x80 into ERROR when device 1 is absent (`ideio.c:845-858`, 0x81).
    The HDD bank's 0x08 is the CF's `51/04` (`IDE.TXT:343`, kept). No capture holds the CD's status
    and ERROR once BSY clears, nor the task file or the interrupt after it. (d) Taken from a spec or
    a reading, not the machine: IDENTIFY word 1 and word 54 clamp at 0xFFFF (`pc9821_ata.sv`
    `default_cylinders <= (|div_quotient_next[31:16]) ? 16'hFFFF : ...`, `tb_pc9821_ata_idcyl`).
    NP2kai clamps word 54 at 0xFFFF (`ideio.c:159`) and copies word 1 from the image (`ideio.c:92`).
    The Xe10's CF reports word 54 = 0xE259 = 57945 (> 16383, = capacity/136) and word 1 = 0x1E8A
    (7818 = capacity/1008): the machine does not cap word 54 at 16383 and no capture reaches a word
    1 above it, so ATA/ATAPI-6's 16383 cap for word 1 (not fetched; cite the clause before relying
    on it) is untested. On an image of 2^28 sectors or more a command reaching LBA 0x0FFFFFFF is
    refused (`tb_pc9821_ata_range`): an inference from IDENTIFY words 60/61 that NP2kai does not
    make; the out-of-range READ MULTIPLE and write commands keep ERROR 04 (only READ SECTORS was
    probed); the task file after an IDNF, the data port 0x0640 and a command written during a
    write's or an IDENTIFY's busy are unmeasured. (e) SRST held after a drained block.
    `pc9821_ata.sv` (the 0x074C write) sets `status_reg <= ATA_ST_BSY; xfer_state <= X_DRAIN;` when
    a block is in flight and `status_reg <= 8'd0;` when not; the drain's completion
    (`if (xfer_state == X_DRAIN && block_done)`) ends with
    `status_reg <= device_present ? ATA_READY : 8'd0;` without testing `soft_reset`, so a driver
    still holding SRST reads 0x50 where the no-block path reads 0x00. NP2kai: while SRST is held
    both drives' status and error are 0, nothing changes until the clear edge, which runs drvreset
    and sets DRDY|DSC, ERROR 01 (`ideio.c:1275-1296`, `ideio.c:356-374`). The Xe10 has never been
    probed with SRST (the BIOS writes the pair, `BANK3@0xF9135-0xF9140`; XE10N `/IDEKI` never writes
    it, `sec_idekirq.inc:26-27` `cleared by writing 0x00, the value the BIOS`). ATA reads BSY during
    SRST (spec, not fetched). Software: the BIOS's SRST pair after an interrupted transfer; a driver
    that polls between the two writes. **Xe10 test (attended on a scratch CF; no media writes).**
    (1) Run `XE10N /IDEK` (K8.2) for the existing `F8SN` row: with 0x0642-0x064C preloaded SC=5A
    SN=A5 CL=3C and drive/head 0xE0, F8 gives `regs=` as ERR SC SN CL CH DH ST. SN=01 means the
    rewrite is measured; SN=A5 means the Xe10 leaves SN and the core's SN rewrite goes (SC then
    needs the same read); SC=5A means neither is rewritten. Item 300 limits the run (the SHAPE rows
    damaged a DOS write): run it attended with the file on a scratch CF, or photograph the screen.
    (2) Extend `ideprobe` section DIAG
    (`ideprobe.s:783` `section: DIAG - EXECUTE DEVICE DIAGNOSTIC 0x90`): after 0x08 on bank 1, poll
    0x074C (not 0x064E, which acks) with ARTIC timestamps until BSY clears, cap about 31 s; record
    the time to clear, then 0x064E, 0x0642, 0x0644-0x064C, 0x0433 and whether IRQ9/IR bit 1 rose
    (IRQ9 masked). Results: ERROR 01 at STATUS 00 or 50 settles `tb_pc9821_atapi` C2 up to a BSY
    delay; 81 follows NP2kai; the ERROR read under BSY of `80` becomes noise and the core keeps its
    answer; a time over 1 ms means the core adds a BSY window. Repeat on bank 0 (the CF) with 0x08
    to confirm `51/04`. (3) A new `SRST` row beside `F8SN` in `sec_idek.inc` (K8.2, IRQ9 masked, the
    BIOS's own pair): (i) idle: `out 0x74C,0x06`, read 0x074C/0x064E and 0x0642-0x064C on ARTIC
    ticks for 5 ms, then `out 0x74C,0x00` (assert with 0x06, deassert with 0x00, the BIOS's own
    pair) (`BANK3@0xF9135`, `0xF9140`), poll to non-BSY and read the task file (core:
    01/01/01/00/00, ERROR 01); (ii) in flight: READ SECTORS 8 (CHS or LBA as `BSYn_PPP`),
    `out 0x74C,0x06` at the first 0xD0/0x58, the same reads through the drain, then deassert and
    read; abandon the DRQ without reading data. Results: held STATUS 0x80 on both means BSY is the
    machine's answer and both of the core's paths change; 0x00 on both is NP2kai's and the drain
    completion changes; 0x00 idle vs 0x50 after the drain is the core's state and is then a machine
    fact. **Done when:** (a) the F8SN capture lands in `docs/probes/` and the F8 benches and their
    comments (`tb_pc9821_ata_conform`) cite it (SN/SC rewrite measured, or changed to the measured
    answer with a fail-first bench; until then they call it inferred); (b) SET MULTIPLE 1 is
    accepted (STATUS 0x50, ERROR 0) with a fail-first case in `tb_pc9821_ata_ideki` from
    `XAUTO-XE10-IDEK.TXT:59`, n=0 probed or listed unmeasured, and the READ/WRITE MULTIPLE default
    (`set_multiple <= 8'd128` at reset) checked against word 59 = 0x0101; (c) the CD's DEVICE RESET
    answer follows the ideprobe capture of step 2 with `tb_pc9821_atapi` C2 changed first
    (fail-first), or the core keeps 00/01 with the capture cited; (d) the word 1 clamp and 2^28
    refusal each carry a cited source in `tb_pc9821_ata_idcyl`/`tb_pc9821_ata_range` or are removed,
    and an out-of-range READ MULTIPLE and write command are probed or listed unmeasured; (e) the
    status during a held SRST follows the step 3 capture (NP2kai's 0 if the machine is not probed)
    in both the no-block and the drain-completion path, with a fail-first case in
    `tb_pc9821_ata_srst_race` that holds SRST through the drain and reads 0x064E, or the difference
    is shown unreachable.

283. **ATA: a mount-state change of the active drive while a transfer is in flight.** **WORK.**
    `src/pc9821/storage/pc9821_ata.sv`'s mount latch
    (`if (!swap_now) begin mounted_seen <= mounted; if (mounted != mounted_seen) begin if (!act_bank) begin if (xfer_state == X_IDLE) begin status_reg <= mounted ? ATA_READY : 8'd0; error_reg <= mounted ? 8'h01 : 8'd0;`,
    and its `mounted1_seen` twin just below) advances `mounted_seen` unconditionally, so an eject
    that lands while the engine is busy (`xfer_state != X_IDLE`) is never applied. STATUS and ERROR
    keep the transfer's end state (an abort's 0x51/ERROR, or the PIO phase's DRQ status until the
    last word) instead of reading 0/0 as after an idle eject. A 0->1 edge cannot land mid-transfer
    with the drive absent, but an eject followed by a remount inside the engine's wait for a block
    (`X_WAIT_BLOCK`) skips the reload `READY`/`01` the same way. **What a guest sees.** Reads of
    0x0640-0x064E return 0xFF whenever the live drive is unmounted
    (`!device_present && io_addr >= 16'h0640 && io_addr <= 16'h064E`), so STATUS at 0x064E and ERROR
    at 0x0642 hide the stale value. It shows only through the alternate status 0x074C
    (`16'h074C: io_dout = slave_sel ? 8'h00 : status_reg`), which is outside that mask, and through
    the task file after a remount. The disk-change reset (`pc9821_disk_change_reset`, an
    `img_mounted` strobe of slot 0, or of slot 1 with `ide_bank1_hdd`; `ata_mounted1` is 0 without
    it) restarts the machine within about a frame of either edge and reloads
    `mounted_seen <= mounted`, so the window is the guest's reads of 0x074C between the eject and
    that reset. No title is known to depend on it. **Expected value.** No capture covers a disk
    removed mid-transfer and NP2kai has no live HDD eject (its drive type is fixed at attach); the
    rule is the core's idle-eject one (STATUS and ERROR 0/0). NP2kai answers 0xFF at 0x074C for an
    absent drive (`ideio_i74c`, `cbus/ideio.c:1444-1457`, via `getidedrv()` returning NULL,
    `cbus/ideio.c:50-62`), the same as the 0xFF the core gives 0x0640-0x064E; whether an
    idle-ejected live drive should read 0xFF rather than 0x00 at 0x074C is a separate question this
    item does not decide. **Fix.** Hold the edge: a pending flag (set on the edge while
    `xfer_state != X_IDLE`, one clear-on-use register, the single-cycle event discipline of
    `docs/CONTRIBUTING.md`) applied on the engine's return to `X_IDLE`, for both banks, with the
    idle-bank branch unchanged. A pending eject followed by a pending remount applies the last state
    only. **Done when:** a fail-first bench on the real `pc9821_ata` (the
    `tb_pc9821_ata_eject_abort` host model, or a direct `mounted` drive as in
    `tb_pc9821_ata_conform`) drops `mounted` during a PIO READ SECTORS (DRQ high, before the last
    word) and reads 0x074C = 0x00 and ERROR 0x00 after the transfer ends (bank 1 likewise), and a
    second case drops and raises `mounted` during `X_WAIT_BLOCK` and expects STATUS 0x50 and ERROR
    0x01 at the end; the expected values are the idle-eject rule above (stated in the bench as a
    design rule, not a hardware fact). Or the window is shown unreachable (the reset's latency
    against the guest's first 0x074C read).

296. **A hard-disk card with its own option ROM (design B).** **WORK**, its INT 1Bh answers
    **CAPTURE-PENDING** on a real SCSI card. Nothing is built: the core has no SCSI path (the OSD
    **Boot order** `SCSI` entry boots nothing, `docs/user/options.md:48` `tries every drive`), the
    D-segment scan range 0xD0000-0xD7FFF reads FF (`docs/probes/SHADOW.TXT:199` `ffblocks=0028`) and
    `HPS_VDNUM` is 5 (`z486_mister.sv:159` `localparam HPS_VDNUM = 5;`). The spec is
    `docs/scsi-bios-card.md`: our own option ROM (8 KiB at 0xD0000, its own `boot1.rom` file,
    download index 0x40) answering the PC-98 SCSI BIOS interface (INT 1Bh on DA 20h-27h/A0h-A7h, the
    0:0482 and 0:0460-047F work area, boot on device code 0x0C), found by the Xe10 BIOS's 4 KiB-slot
    scan of 0xD0000-0xDFFFF (`BANK7@0x7F24-0x7FDA`; header shape `docs/probes/D8BANK-XE10.TXT:4-5`)
    and hooked through the 0:04B0 table its INT 1Bh entry indexes (`BANK7@0x7282-0x72AB`; the SCSI
    nibbles read 00 on the machine, `docs/probes/PORTS.TXT:15-16`); a 4 KiB register page at 0xD2000
    (32-bit LBA, one-sector PIO buffer, arm-then-go commands) on a third requester of
    `pc9821_block_share` with its own `hps_io` slot S5. Until the capture, NP2kai's SCSI BIOS model
    is the reference (`bios/sxsibios.c:589-605` function table, `:40-66` address forms, `:354-359`
    status 0x40; `cbus/scsibios.res`, the stand-in ROM). **Storage correction to the spec (section
    2).** `boot1.rom` must NOT be stored at pack offset 0xD0000: the pack download writes all
    `PACK_BYTES` = 1 MiB (`pc9821_rom_loader.sv:39` `ioctl_addr < PACK_BYTES`,
    `pc9821_memory_subsystem.sv:7` `parameter [26:0] PACK_BYTES = 27'h010_0000,`), so an OSD reload
    of the pack (index 0) overwrites it with FF. It goes in a post-pack SDRAM region of its own, as
    `ems_page_base` (`+0x48000`), `fw_shadow_base` (`+0x58000`) and `peg_base` (`+0x80000`) do
    (`pc9821_memory_subsystem.sv:283-289` `wire [31:0] ems_page_base = pack_base +`; offset to pick
    against those three), served in the memory map at 0xD0000-0xD1FFF. Main_MiSTer's `boot1.rom`
    load (index 0x40) is cited from the spec and not checked against a local source; confirm before
    relying on it. **The capture** is on a PC-9821Ra43 with a real SCSI card, not on the Xe10, so it
    settles the card's INT 1Bh semantics only; the Xe10's scan and call path comes from its BIOS
    code. A `tools/hwprobe/scsirom` probe does not exist: write it per `tools/hwprobe/README.md`,
    run it first on the core with our ROM (same binary), then on the Ra43, raw captures under
    `docs/probes/`. Record, per spec section 4: the work area (0:0460-048F, 0:04B0-04BF,
    0:04D0-04DF, 0:055C-055D, 0:0584, the INT 1Bh vector); the ROM dump (size, SHA-256, not
    committed); INT 1Bh with every register and CF in and out for AH = 03, 04 (also 24/44/84), 01,
    06 (sector 0, 1, last, last+1, both address forms, BX = 0/512/513, buffer across 64 KiB), 07,
    0F, 0A per BH, 0C, undefined AH, the AH bit-7 and bit-4-6 variants; writes only on a scratch
    sector behind `/WR`, read back and restored; format (0D) never; DA Cx only read-only behind an
    opt-in; the boot code the +0x15 entry accepts and 0:0584 after a SCSI boot; the geometry
    reported for the attached disk; whether DX is honoured in the relative form (this decides the 8
    GiB ceiling); 1- and 64-sector times. Reading of the results: where the capture and NP2kai
    disagree the capture wins, a card maker's own extension is recorded and left out, and the Xe10's
    scan code wins over the Ra43's. Unknown today, and kept out of the ROM as fact: what `F560:001E`
    passes in CX/DX (`BIOS.ROM@0xD946-0xD980`), the +0x0B header byte and the slot-byte bits other
    than 6. **Done when:** that capture is in `docs/probes/`; the ROM (NASM source, committed byte
    array, `--check`), the page and the requester are built, with fail-first benches: (a) the memory
    map serves the ROM at 0xD0000 (word at +9 = 0xAA55, ROM bytes from `boot1.rom`) and FF without
    it, and the page at 0xD2000 (`Z98D` ID) with the arm-then-go command and a stray store not
    starting a transfer; (b) the requester shares the block engine with IDE/CD/FDC without starving
    or corrupting any (remount withdrawal as item 283); (c) a real-mode harness runs the ROM's +0x0C
    entry (slot bytes C2 82 82 at 0x4D0, 0x4B2/0x4BA set) and INT 1Bh AH = 04/84/06/05/01 with
    expected statuses, registers and 0:0482/0:0460 contents taken from the capture (NP2kai where the
    capture is silent, marked), including the boundary sectors and the address forms; (d) the +0x15
    boot with AL = 0x0C reads sector 0 to 1FC0:0000 and writes 0:0584; a fit clears the timing gates
    (`docs/fitting.md`); on a card, NEC MS-DOS partitions, formats and boots a disk on the card,
    Windows 95 runs it in MS-DOS compatibility mode, EMM386/VEM486 leave 0xD0000-0xD2FFF alone (or
    the exclusion switch is documented), and a disk over 4.25 GiB is used to its end (8 GiB per disk
    unless the capture shows a wider address); and the user guides (`docs/user/options.md` **Boot
    order** `SCSI`, `images.md`, `hardware.md`) describe it.

    **The game-library disk and its boot menu.** **WORK**, after the card above. One image on the
    card holds our IPL, a menu (Japanese and English titles through the text RAM) and every game
    image of an MGL set stored verbatim; a window register in the card's page (BASE, SIZE, TARGET,
    APPLY) makes IDE unit 0 read and write that game's range and restarts the machine, so the game
    boots from its own unchanged image as under its MGL (the spec's section 5). The window survives
    the guest's resets and is cleared by the OSD reset, a core load or a remount, which brings the
    menu back; saves stay in the game's range. A new `pc98_library.py` in `tools/` builds, lists,
    extracts and resets the container from an MGL set. Floppy titles take the same window on floppy
    drive 0 (option F1, RTL), until then their own MGLs. **Done when:** the window (IDE, then
    floppy) is built with fail-first benches, the tool passes its `--selftest`, and on a card a
    container of the full set boots a sample of hard-disk and floppy titles from the menu, a game's
    save survives a return to the menu, and the OSD reset returns to the menu.

300. **XE10N /IDEK misdirected DOS writes on the Xe10's boot CF.** **CAPTURE-PENDING.** In the
    archived XAUTO run the DOS writes of `IDEK.TXT` after `/IDEK`'s SHAPE rows (the data port read
    as `rep insw`, `in ax` x256 and `in al` x512, 8 trials each; `sec_idek.inc` `nk_shape_row`) went
    astray. Measured on the archived files (`docs/probes/XAUTO-XE10-IDEK.TXT` is that `IDEK.TXT`,
    10,092 bytes): bytes 3,820-4,095 are byte-identical to bytes 2,796-3,071 (1,024 apart), bytes
    4,096-5,119 are NUL, and from 5,120 the text is whole again. The volume (the kit's base image:
    NEC DOS 6.2, FAT12, 1,024-byte DOS sectors, 16 sectors per cluster, 2 FATs, 3,072 root entries,
    data area from LBA 346 in 512-byte units, CHS 8x17) makes those two DOS sectors of the file. In
    the archived `CELLS3.TXT`, bytes 206,848-207,871 (one DOS sector) hold 22 directory entries
    `S17.FLG` ... `S27.FLG`, `IDEK.TXT` (cluster 196, 5,210 bytes): the XAUTO directory sector as
    written at the commit after `ROW IDEK MULT port=064E` (that text ends at byte 5,210). The lost
    rows (ABT_B0's result, ABT_00, `F8SN`, `RLAT_*`, `SHAPE_INSW`/`INW`, most of `SHAPE_INB`) are in
    no other archived file. The filesystem checks clean (the owner's check; the later `IDEK.TXT`
    writes and every later step wrote correctly), and the core run of the same binary damaged
    nothing. **Probe side:** every `nk_mark` while the device is as found (`nk_dirty` 0) restores
    IRQ 9, reselects the as-found 0x0432 bank (`nk_bankoff`), writes and commits the buffer
    (`row_mark`, `out_flush`: INT 21h AH=40h, then 68h) and goes back (`nk_bankon`, `irq9_mask`);
    between the `ABT_B0` mark (file offset 3,793) and the `MULT` mark that is about ten flushes, so
    the lost data was in several of them, not one; `OUTBUF_HARD` (0xFF0 bytes) would also flush with
    the bank switched, but this buffer never reached it. What the capture does NOT show: which
    access leaves the card in the state, where the data sectors went (the end-of-run image of the CF
    was not kept), or whether the BIOS or the card is at fault. Candidate causes, none established:
    the `in al` x512 reads of 0x0640 (the row is whole on the Xe10:
    `st=50 err=00 blk=1 drq0=14 xfer=92 end=108 irq=- irqs=0`, no `to=`, so 512 byte reads complete
    a sector; the `ck`/`ck_ref` fields that say what they returned are in the lost bytes), the read
    at the last LBA, the `F8` and `B0`/`00` aborts, or the sector-buffer state left by any of them;
    a changed CHS translation (IDENTIFY words 54-58) or multiple count (word 59) under the BIOS's
    CHS writes; the probe's own bank/IRQ switching. **Core now:** `pc9821_ata.sv` advances the
    sector buffer only on a read of 0x0641 (`if (io_rd && io_addr == 16'h0641 && status_reg[3] ...`)
    and answers 0x0640 with the current low byte (`16'h0640: io_dout = ...pio_word[7:0]`), so 512
    `in al` reads of 0x0640 never finish the sector and SHAPE_INB times out, where the Xe10
    completes it; NP2kai maps only 16-bit reads of 0x0640 (`io/iocore.c:758-762`, `ideio_r16`,
    `cbus/ideio.c:1584`). Software: none known (BIOS and drivers use word transfers; nothing in the
    tree reads the data port bytewise). **Test (Xe10, attended, a scratch CF that is a copy of the
    boot CF, `CHKDSK` clean first):** add `/IDEKW` to XE10N beside `/IDEK` (same engine, `nk_*`):
    (1) snapshot the DOS area, LBA 0 to the partition end (79,696 in the capture), as a CRC-16 per
    32 sectors read by READ SECTORS, re-reading a changed group per sector; (2) per case run the
    access with the bank and IRQ switching `/IDEK` uses, then with the device as found append a
    2,600-byte pattern file (a distinct tag per 512 bytes) in four 650-byte pieces, each followed by
    AH=68h, the cadence of the lost rows; (3) snapshot again; expected changes are only the
    directory sector, the FAT sectors and the file's clusters (from the FAT chain); every other
    changed sector is a stray, recorded with its LBA, first 16 bytes and CRC and matched against the
    pattern, the directory and the FAT to name what landed there; read the file back through DOS and
    by LBA; (4) also record, before and after each flush, IDENTIFY words 54-58 and 59,
    0x0642-0x064E, 0x0432, 0x064C, 0x074C, 0x0433 and the slave IMR. Cases, each 3 times, the CF
    re-copied after any stray: C0 no access (control); C1 8 READ SECTORS at LBA 1000 by `rep insw`;
    C2 by `in ax` x256; C3 by `in al` x512 with `ck`/`ck_ref` kept; C4 C1, C2, C3 in order; C5 the
    four `RLAT_*` rows; C6 `ABT_E4`, `ABT_B0`, `ABT_00` and `F8SN`; C7 the whole replay from the
    `ABT_B0` mark to the `MULT` mark with each original flush; C8 full `/IDEK` on the scratch CF
    (the original run). Meaning: strays in C3 or C4 only: byte reads at 0x0640 leave the card's
    sector pointer wrong, and the core's bytewise 0x0640 read is also wrong (fix per `ck`, bench in
    `tb_pc9821_ata_datapath`: 512 `in al` reads end the sector with the captured bytes, FAIL first
    on the unmodified RTL); strays after C1/C2 or every read: any PIO read leaves it, compare the
    word-54-59 and task-file columns; strays in C0: the cadence or DOS, not the card, so `/IDEK`
    stays attended and no core change; strays only in C6/C7/C8: find the command by halving C6/C7;
    none in C0-C8 over 3 runs each: not reproducible, so the item closes with `/IDEK` attended.
    **Done when:** the C0-C8 table is in `docs/probes/` (raw, with the stray LBAs), the access (or
    its absence) is named, `/IDEK` is either changed to avoid it and returned to XAUTO or documented
    as attended, the lost `F8SN`, `RLAT_*` and `SHAPE_*` rows exist in a capture (item 253 (c) needs
    `F8SN`), and, if the byte-read answer differs from the core's, the bench above exists.

317. **FDC SCAN EQUAL, SCAN LOW OR EQUAL, SCAN HIGH OR EQUAL (0x11, 0x19, 0x1D).** **WORK.**
    `src/pc9821/storage/pc9821_fdc.sv`'s
    `cmd_params` (:208-224 `function automatic [3:0] cmd_params(input [4:0]`) lists 0x02, 0x03,
    0x04, 0x05, 0x06, 0x07, 0x09, 0x0A, 0x0C, 0x0D, 0x0F and ends `default: cmd_params = 4'd0;`, so
    the three opcodes are answered at once as invalid (0x80) and the eight parameter bytes a program
    sends next are decoded as commands: the controller desyncs. NP2kai's
    `FDCCMD_TABLE` (`io/fdc.c:30-32`, entries 0x11, 0x19, 0x1D = 8) takes the eight bytes, so its
    protocol stays in step; its shipped build (no `SUPPORT_KAI_IMAGES`) then dispatches
    `FDC_Invalid` (`io/fdc.c:886-908`, "// FDC_ScanEqual") and answers invalid after the parameters;
    the `SUPPORT_KAI_IMAGES` build latches CHRN/EOT/GPL/STP in `FDC_ScanEqual` (`io/fdc.c:864-876`)
    and never completes. MAME takes nine command bytes (`upd765.cpp:1478-1484`, `command_pos == 9`),
    calls `scan_start` (:1909, :1550-1553), reads the sector, and per byte
    (`SCAN_SECTOR_DATA_BYTE`, :1163-1190) compares the host byte with the disk byte: ST2 SH (0x08)
    when all equal, SN (0x04) when not; low (0x19) clears SN when host < disk, high (0x1D) when host
    > disk; STP is not honoured (TODO in the source). The command is not a data transfer to the
    host: the host supplies the bytes by DMA. `tb_pc9821_fdc_conform` prints the three as WAIVED
    (`ref_unimplemented`, :144-152; `waive_dispatch`); no Known issue lists them. Software: none
    known (disk utilities and copy-protection checks are the likely users). Unknown: the real Xe10's
    answer (no probe measures SCAN; the datasheet text was not consulted). **Done when:** (1)
    `cmd_params` returns 8 for 0x11/0x19/0x1D, and `tb_pc9821_fdc_conform`'s WAIVED dispatch rows
    for the three become `check_dispatch` asserts (expected 8 parameters from
    `FDCCMD_TABLE`, `io/fdc.c:30-32`), fail-first on the current `default` arm; the result after the
    eight bytes follows NP2kai's shipped build (invalid, 0x80) for an empty drive, with a following
    command (e.g. SENSE INTERRUPT STATUS) decoding in step, asserted in the same bench. (2) The
    compare and result phase on a mounted medium either follow MAME (`upd765.cpp:1163-1190` for
    SH/SN in ST2, with a bench whose disk bytes and host bytes give the three expected ST2 values:
    equal SH, unequal SN, and the low/high sense) or are listed under Known issues in
    `docs/user/troubleshooting.md` beside the other floppy limits; with no known software, the Known
    issue is the cheaper close and the owner picks.

318. **ATAPI READ SUB-CHANNEL formats 02h and 03h (MCN, ISRC).** **CAPTURE-PENDING.**
    `pc9821_atapi.sv` answers READ SUB-CHANNEL (0x42) with SubQ set only for format 01h
    (`else if (cdb[3] != 8'h01) t_senderror(4'd0, 16'd0, 1'b0);`, the `8'h42` case; the 16-byte
    reply is `K_SUBCH`), and ends 02h/03h with CHECK CONDITION and no sense change. SubQ clear
    (`cdb[2][6]` = 0) returns the 4-byte header for any format, as NP2kai does. NP2kai does the same
    for 02h/03h (`atapi_cmd_readsubch`, `cbus/atapicmd.c:1259-1327`: `case 0x01` at
    :1291, `default: senderror(drv)` at :1322), and its images carry no MCN/ISRC. MAME answers
    format 01h only; any other format returns an all-zero reply of the allocation length with no
    error (`src/devices/machine/t10mmc.cpp:1250-1252`, `std::fill_n(data, dataLength, 0)`), so two
    references disagree and neither is hardware. **Reply per SFF-8020i / MMC (spec only, no
    capture):** 24 bytes (allocation 0x18). Byte 1 audio status, bytes 2-3 data length 0x0014, byte
    4 format code 02h/03h. Format 02h (MCN): byte 8 bit 7 = MCVal, bytes 9-21 the 13 ASCII digits,
    22-23 zero. Format 03h (ISRC): byte 5 ADR/Control, byte 6 track number (from CDB byte 6), byte 8
    bit 7 = TCVal, bytes 9-23 the ISRC. A disc without the code reads with MCVal/TCVal clear and
    zeroed digits. Whether an Xe10-class drive (the probed unit is a CDU76E) errors, zero-fills, or
    sets the status byte like format 01h is NOT established. A disc image in the core's formats
    (ISO, PCD, raw 2352) has no MCN/ISRC source, so the only question is the no-code answer.
    **Affected:** PATACD.SYS builds `42 <MSF> 40 <format>` with the IOCTL's subcode as the format
    and an allocation of 0x18 for formats 2 and 3 (file offsets 0x7AC-0x7EA of the driver, read from
    a user-supplied copy; none is in the tree), so any MSCDEX UPC IOCTL (0x0E) through PATACD.SYS
    reaches it. The Known issues line "rejects some direct driver calls" names no IOCTL; a card
    trace has not tied it to this. Other software: none known. **Xe10 test:** extend
    `tools/hwprobe/xe10t/sec_storage.inc`'s `/CD` section (`cdb_subq` at
    :1978 `cdb_subq: .byte 0x42, 0x02, 0x40, 0x01, 0, 0, 0,` is the format-01h poll; the existing
    capture `docs/probes/XE10T-XE10-CD.TXT` holds no format 02h/03h row and its drive had no disc:
    every media command timed out). With a pressed audio CD in the first ATAPI unit, after the READ
    TOC, issue through `atapi_cmd` (byte-count limit 24): `42 02 40 02 00 00 00 00 18 00 00 00`
    (MCN), `42 02 40 03 00 00 01 00 18 00 00 00` (ISRC, track 1), the same with the audio playing
    (after PLAY AUDIO MSF) and stopped, and one CD-ROM data disc. Record per call: status/error,
    sense key/ASC (REQUEST SENSE after a CHECK), byte count, and all 24 bytes. Meaning: GOOD with a
    24-byte reply and MCVal/TCVal clear = the core returns that block (header, audio status as
    format 01h, zero digits); GOOD with zeros = MAME's answer; CHECK with ILLEGAL REQUEST/0x24 =
    keep NP2kai's CHECK (set the sense to match); a set MCVal on a disc with a code = the digits are
    real and the core still cannot supply them (list under Known issues). Decode with
    `xe10t_decode.py` (add the two rows to its selftest). **Done when:** the Xe10 capture is
    committed under `docs/probes/`, `tb_pc9821_atapi` asserts the reply (a new `K_SUBCH` variant,
    format code in byte 4, length 0x0014, MCVal/TCVal clear) or the CHECK/sense the capture shows,
    with expected bytes from the capture row; the bench fails on the current code (it answers CHECK
    with unchanged sense, or a 16-byte format-01h block if no format guard); and the Known issues
    sentence names what still fails or is removed.

323. **IRQ9 is withdrawn on the IDE status read only while masked.** **CAPTURE-PENDING.** The
    slave PIC withdraws IRQ9 only masked (`WD_MASK` bit 1, `WD_UNMASKED` bit 1 clear), the case
    `docs/probes/IRQWD.TXT` measured (`IRQ9  IDE 0x64E ack trig=01 latch_irr=12 postack_irr=10`).
    NP2kai clears the IRR on every 0x064E read with nIEN clear, whatever the IMR
    (`cbus/ideio.c` `ideio_i64e`, `io/pic.c:267-275`), as item 310 does for IR6. A driver that polls
    the disk with IF = 0 and IRQ9 unmasked gets a stale INT 11h after STI. **Xe10 test:** IRQWD's
    IRQ9 row run again with the slave IMR bit 1 clear and IF = 0: IRR after the status read.
    **Done when:** the capture is committed and `WD_UNMASKED` bit 1 follows it, with a fail-first
    row.

324. **A status read with the absent device 1 selected clears device 0's request.** **WORK.**
    `pc9821_ata.sv`'s 0x064E read clears `irq_pend` on `live_if && !irq_disable` without looking at
    the drive select. NP2kai resets the IRQ only when the selected drive exists (`cbus/ideio.c`
    `getidedrv`, `ideio_i64e`), and MAME only `if (device_selected())` (`atahle.cpp:628-631`), so
    device 0's request comes back when it is reselected. Reached by a slave probe (DEV=1, read
    status) while a device-0 command is pending. **Done when:** the clear needs device 0 selected,
    with a fail-first row in `tb_pc9821_ata`.

325. **ATAPI SRST leaves a pending CD interrupt.** **WORK.** `pc9821_atapi.sv`'s 0x074C SRST
    path does not clear `irq_pend`, while `pc9821_ata.sv`'s does and MAME negates INTRQ on the SRST
    edge (`atahle.cpp:855-866`). An unacknowledged CD request survives an `06h, 00h` reset pair and
    holds IRQ9 (`ata_irq | cd_irq`) high, so the next hard-disk completion makes no edge. No guest
    path to an unacknowledged CD request at reset is known. **Done when:** SRST clears the CD's
    `irq_pend`, with a fail-first row in `tb_pc9821_atapi`.

326. **An HDD2 eject with its request pending keeps IRQ9 high until reset.** **WORK.** When bank 1's
    image goes away, `pc9821_ata.sv` swaps its `irq_pend` into `idle_irq`, which only a status read
    on a live interface, a swap back or a reset clears, and a held IRQ9 hides every later IDE
    completion's edge. Today an HDD2 eject with IDE bank 1 = `HDD` restarts the machine
    (`pc9821_disk_change_reset`), and the reset clears `idle_irq`, so no shipped setting reaches it;
    it matters if that restart is ever removed. NP2kai sets the IRR per completion, so a removed
    drive cannot block another (`cbus/ideio.c:216-226`). **Done when:** a swap to an absent
    interface drops its pending request, with a fail-first row in `tb_pc9821_ata`.
