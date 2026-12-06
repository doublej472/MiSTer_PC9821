# 4. Re-verification items

Claims that rest on a single sample, or a divergence whose cause is still unknown.

42. **16-bit word I/O at byte ports: what XE10T `/AUDIT` and `/AUDIT2` leave open.** **VERIFIED
    (HW)** for the terminated set, **CAPTURE-PENDING** for the points below. Word `IN` is measured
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
    so it is a state-dependent record-side read, item 315. The IDE data port read with no transfer
    (0x0640 06, 0x0641 FF) is item 307 (c). **Affected software:** none known (the terminated set is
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
    state. **Done when:** (c) and (d) have their rows in `docs/probes/` (machine and core), and
    `tb_pc9821_iobus_word_term` asserts the measured high bytes: for (c) `in ax,20h` and `in ax,22h`
    with 0x21/0x23 = 05 answer the machine's high byte (fails before a fix if the machine splits, as
    the core would answer 00FF); for (d) the 0x0860/0x0C60/0x0C22 words answer their rows. (e) 0x35
    has a model (what sets bits 0-2) or a reason to leave it, and 0xD0 is modelled or recorded as
    unexplained.

43. **DMA bank ports `0x21/0x23/0x25/0x27`: low-nibble width.** **NEEDS RE-VERIFICATION.** Core:
    `pc9821_dmac.sv` stores the whole written byte as address bits 23:16
    (`cpu_bank ? {7'd0000000, din, addr_base[15:0]}`), so a DMA run uses all 8 bank bits, and the
    read returns only the low nibble (`dout <= {4'b0000, ch_addr[idx[1:0] + 2'd1][19:16]}`, cited to
    `docs/probes/RDBACK.TXT:153-156`). The port-to-channel map is `((port>>1)+1)&3` (NP2kai
    `io/dmac.c:232-237`). The only measurement is one marker: `0xA5` written reads `05` on all four
    ports (`RDBACK.TXT:153-156`; `0x25` held `0E` before, `0x21/0x23/0x27` held `00`; each `back=`
    equals `before`). One marker cannot tell what is stored from what is read: (a) a 4-bit latch,
    with bits 7:4 discarded on write (a DMA bank above 0x0F would then wrap); (b) an 8-bit latch
    with a read that masks to the low nibble (the current core); (c) a different mapping for the
    upper bits. NP2kai's IA32 build stores the byte unmasked (`dmac_o21`:
    `dmach->adrs.b[DMA32_HIGH + DMA16_LOW] = dat`, `io/dmac.c:238-239`; the non-IA32 build masks
    `& 0x0f`, `:241`) and has no read handler (`io/dmac.c:337`). MAME's PC-98 drivers have no DMA
    bank register, and no qemu-pc98 checkout is available here to cite. Affected software: none
    known. A guest that DMAs above 1 MB (a floppy or IDE transfer with bank >= 0x10) would see the
    difference between (a) and (b), and so would a program that reads the bank back. **Xe10 test:**
    extend `/RDBACK` in `tools/hwprobe/probe2/probe2.s` (`rdback_round`, DMA block at the "DMA bank
    registers" comment; DX = port, BL = marker; it does cli, read before, write, read after,
    restore, read back). Add rounds for each of `0x21/0x23/0x25/0x27` with markers `5A`, `F0`, `10`,
    `80`, `FF`, `0F`. Do not run a DMA while it runs. Record `before/after/back` per marker.
    Expected if the read masks the nibble: after = marker & 0x0F. Meaning: `5A->0A`, `F0->00`,
    `10->00`, `80->00`, `FF->0F` confirm a low-nibble read (the core's read is right). Any marker
    that gives a bit above 3 (e.g. `F0->F0`, `10->10`) means the width is wider than 4 and the
    core's read mask is wrong. An after that is not marker & 0x0F (e.g. `5A->05`) means the bits are
    mapped differently. This settles the READ side only. To settle the STORE side, run a second
    step: a dmaroute-style floppy READ DATA (`tools/hwprobe/dmaroute/dmaroute.s`, channel 2, bank
    `0x23`) with the bank set to `0x10` and address 0x0000, 32 bytes. Compare the bytes at physical
    0x100000 with those at 0x000000 via the CPU. Bytes landing at 0x100000 mean an 8-bit store (the
    core's behaviour); bytes landing at 0x000000 mean the bank is 4 bits wide on write. Run it only
    after the read-side result, and restore the bank to its found value. **Done when:** the capture
    row(s) are committed under `docs/probes/` and `tb_pc9821_dma_regs.sv` (the
    `rd_is(16'h0021, ...)` checks after `wr(16'h0021, 8'hA5)`) gains a write/read-back for each new
    marker, with expected values from the capture rows, never from the RTL. The DMAC is then changed
    only if the capture disagrees (the new rows must FAIL on the current RTL first). If it agrees,
    the bench rows lock the nibble in, the NEEDS RE-VERIFICATION tag is dropped and this item
    closes.

98. **`0x043B` bit 3 with no write.** **CAPTURE-PENDING.** Bit 3 reads 1 after a write (F3 -> FB, F7
    -> FF, `docs/probes/KIT2-XE10-RISKY-43B.TXT` rows `F3`/`F7`), but with no write it is not always
    1. Reads that returned bit 3 = 0: `MEMSW-XE10-MEMSW0.TXT:111` `043B=F3`,
    `MEMSW-XE10-P6KEPT.TXT:111` `F3`, `SHADOWW.TXT:111` `F3`, `XE10CFG-XE10-CFGF1.TXT:17` `F3 F3`,
    `-CFGSND.TXT:17` `F3 F3`, `-CFGRB.TXT:17` `F3 F3`, `-CFGEND.TXT:17` `FB F3`,
    `XE10Y-XE10-RUN3-APER2.TXT:80` (`RESTORE CELLS P043B was=FB now=F3`); `-CFGSNX.TXT:17` reads
    `F1 FB` (bit 1 also 0, bit 3 set on the second read). Every `PORT` row is two reads in a row and
    several differ (`F3 FB` in CFG0/CFGF0/CFGF3/CFGS1B, `FB F3` in CFGEND), so within one run the
    bit moves between two consecutive reads: it is not a boot-time or write-time state. Reads that
    returned FB throughout: the `:111` line of most PROBE2 dumps (R10, RDBACK, TIME, TRS, VSYNC,
    ...), `KIT1-XE10-CFG0.TXT:17` `FB FB`, `-CFG0B.TXT:17` `FB FB`,
    `KIT2-XE10-RISKY-43B.TXT:3` `ASFOUND 043B=FB FB`, `XE10T-XE10-AUDIT.TXT:53` `v=FB v2=FB`,
    `XE10Y-XE10-APER.TXT:80/139` `FB`. Writes are not what clears it: the three write rows that read
    back FB after 0xF3 and 0x00 writes show bit 3 set. The core always reads FB (bit 2 clear) or FF
    (`pc9821_iobus.sv`: `hit[HX_043B]: lane_rdata = sys16m_en ? 8'hFB : 8'hFF;`). References model
    no bit 3: NP2kai stores `dat & 0x04` and returns it (`io/necio.c:15-23`, so reads 00/04); MAME
    maps 0x0438-0x043B only as a commented-out `access_ctrl` stub (`src/mame/nec/pc9821.cpp:739`);
    neither says what bit 3 follows. The decode and memory map do not depend on it (bit 2 alone
    selects the 15-16 MiB space,
    `pc9821_memory_subsystem.sv:230` `The 15-16 MiB system window is on while port`), so no software
    is known to be affected. **Test (Xe10):** extend `tools/hwprobe/risky` with a `/B3` section (the
    `/43B` section's as-found read is the model, `risky.s` `item_43b`; no write to 0x043B anywhere
    in the run, so the as-found state is kept): (1) 65536 back-to-back `in al,dx` reads of 0x043B
    into a buffer, then print the count of reads with bit 3 clear, the number of transitions and the
    longest run of each value; (2) the same loop with the PIT channel 0 count (port 0x71, latched by
    0x43) and the GDC vertical-sync bit (0x60 bit 5) sampled at each read, and print the bit-3 rate
    per vsync/non-vsync and per PIT phase (8 bins); (3) repeat (1) after a WBINVD with the L1 off
    (CR0 CD) and on, and (4) after a cold power-on and after 10 minutes warm, since the clearing
    captures are sparse across sessions. Record counts, not single reads; decode in
    `risky_decode.py`. Meaning: bit 3 clear on a stable fraction that follows vsync or a PIT phase =
    a live signal (name it from the phase; model it from the device that drives it); a random
    flicker that rises with warm-up = an undriven or marginal line (leave the core at 1; add a line
    to `docs/user/troubleshooting.md` known issues if any title checks it); never clear in 4 x 65536
    reads = the earlier F3s came from the other probes' state (find what ran before them: the F3
    files are the PROBE2 `/MEMSW`, kit-1/kit-2 `XE10CFG` runs and the `/CELLS` restore). **Done
    when:** the `/B3` capture is in `docs/probes/` and either (a) the bit follows a named signal and
    the core drives it from the matching core signal, with a bench in
    `tb_pc9821_readback_sysports.sv` whose expected 0x043B values are the capture's (fail-first
    against the constant FB/FF), or (b) the bit is shown to be noise and this item is closed, the
    capture cited from the 0x043B comment in `pc9821_iobus.sv`.

170. **What a software reboot resets on the Xe10.** **NEEDS RE-VERIFICATION** (the core side; the
    Xe10 side needs one more capture for the latches below). The machine's answer is captured
    (`docs/probes/RBOOT-XE10.TXT`, `RBOOT /S` then `/R`): with 0x063C, 0x1E8E and a 0xF8E90 marker
    moved, the 0x534 reboot came back to DOS by itself and every field read as cold
    (`063C=FC 1E8E=FE F8E8F=00 05 B8`); memory switch 5 written A1 before it read 01 after it
    (memory switch = initialise, `XE10CFG-XE10-P6INIT/P6INITR.TXT`); port 0x31, moved to 12 by a
    0x851E write, read F3 again (`XE10CFG-XE10-CFGRB.TXT`). POST rewrites all of these, so the
    capture cannot tell a reset from a rewrite. The core's 0x534 write arm
    (`pc9821_iobus.sv:1762-1773` `hit[HX_0534]: if (lane_wdata[0]) begin`,
    `hit[HX_0534]: if (lane_wdata[0]) begin cpu_reset_req <= 1'b1; a20_enable <= 1'b0; top_bank <= BANK_ITF; ... pci_d8_select <= 8'hFC; win0_sel <= 8'h08; ... top_shadow_en <= 1'b0; soft_reboot <= 1'b1;`)
    resets only A20, the top bank, the ROM and RAM gates, the D8 select, the windows and the top
    shadow. By that RTL the core gives the same AFTER line, but the core's own `RBOOT /S` -> `/R`
    run has not reached `/R`. The ARTIC counter restarts too: after each `RBOOT /Y` (out 0xF0, then
    the ITF's 0x534 reboot) it reads 13.0 s at the next boot's first AUTOEXEC command, the boot's
    own length (`docs/probes/KIT1-XE10-BOOTLOG.TXT`, `stamp_decode.py`), where the core's counter
    runs on through the reboot (`docs/probes/core/KIT1-CORE-rc-e6db0f05-s3-BOOTLOG.TXT`: 15.05 s
    boots, ARTIC 12-52 s at arrival). Left to POST in the core and unmeasured on the Xe10 across a
    reboot: `ems_state` (`pc9821_iobus.sv:1447` `ems_state <= 2'd0;` resets it only at power-up;
    written through 0x043F), `sys16m_en_q` (:1485 `sys16m_en_q <= 1'b1;`), `sdip_ctrl` (0x8F1F,
    :1481 `sdip_ctrl <= 8'd0;`), `system_port_c` (port 0x35, :1459 `system_port_c <= 8'hB8;`,
    written :1619 `hit[HX_0035]: system_port_c <= lane_wdata;`), the 0x436/0x439/0x63F configuration
    latches, the 0x6C border (`border_6c`) and the 0x9A8 select and 0x989x latch; no bench reads
    them across a 0x534 write. **Xe10 test (extend `tools/hwprobe/rboot/rboot.s`, whose `/S` set
    today is 053D 043F 0461 0463 063C 1E8E 0432 0642 074C 0534 and 0xF8E8F-0xF8E91):** add to the
    set the reads of 0x0035, 0x8F1F and 0x006C, and in `/S` (under cli, before the WIN.COM stub,
    after BEFORE is saved and with SET read back and restored like the other latches) move 0x0035 (a
    write whose read-back differs from BEFORE), the 0x043F EMS nibble (the same write XE10CFG uses)
    and 0x006C (border), write 0x8F1F 0xC0 and leave it so across the reboot; `/R` appends the same
    reads as AFTER. Run on the core first, then on the Xe10, same binary. A field AFTER = BEFORE on
    the Xe10 means reset or rewritten by POST, to be matched; a field AFTER = SET means the 0x534
    path and POST both leave it alone, and the core's 0x534 arm must leave it too. Where the core's
    AFTER differs from the Xe10's, reset that latch in the 0x534 arm (or stop resetting it), with a
    fail-first bench. The ARTIC restart needs no new capture; model it or raise it as a decision.
    **Done when:** a userdisk-tier run at Boot order Auto prints an AFTER line equal to BEFORE
    (expected values: the `RB BEFORE` and `RB AFTER` lines of `docs/probes/RBOOT-XE10.TXT`, not the
    core), the ARTIC's restart at a reboot is modelled or raised, and a core run of the extended
    RBOOT that moves `ems_state`, the 0x8F1F control and port 0x35 before the reboot reads them back
    after it, compared with the Xe10 capture (a latch the machine shows cold is reset in the 0x534
    arm with a fail-first bench).

193. **Metajo SP from its own FreeDOS(98) hard-disk image stops after the R-FORCE logo.** **WORK.**
    Booted from the image it ships on (Anex86 `.hdi`, 4096-byte header, 17 sectors x 4 heads,
    CONFIG.SYS
    `files=20 / fcbs=1 / buffers=10 / lastdrive=c / stacks=0 / device=txmsd.sys / shell=run.exe / dos=high`;
    the image's readme asks for more than 640 KB of memory), the game shows the R-FORCE logo and
    then a black screen with a text cursor; NP2kai reaches the title menu with the same image. A
    `--dbg-cpu` capture puts the CPU from about 80 s in the vendor shell's stop loop (`jmp $` after
    a call with 0x7F, 0); NP2kai loads the menu program and streams PC-9801-86 PCM data at that
    point, where the core takes IRQ0 at about 14 kHz. The same game's files run from an NEC MS-DOS
    6.20 boot (`docs/user/compatibility.md`, "Metajo SP"). **What the stop loop is** (disassembly of
    the files on the image; no capture holds it yet): the shell `RUN.EXE` (MS C run-time, 5708
    bytes) does `chdir("\metajo")`, spawns the TSRs `macache.com`, `rfmouse.com`, `pcp.com`,
    `pcml.com` each with the argument `/s`, then `spawnl(P_WAIT, "load.exe", "load.exe", NULL)` and
    ignores the result: the `jmp $` is the tail after `LOAD.EXE` has RETURNED, so the stop is not a
    hang inside the shell. `LOAD.EXE` (a small assembly launcher) does, in order: open/close its
    marker file; INT 21h AH=4Ah shrink to itself, then AH=48h of BX=0x8530 paragraphs (about 532 KB;
    on failure it prints "not enough memory", CF set); hook INT 24h/41h/42h; then a loop of
    AH=4Bh/4Dh that runs `MAIN.EXE`, `MENU.EXE`, `OPENING.EXE`, `ENDING.EXE`, `CONFIG.EXE`,
    `MUSICLIB.EXE` (ES:BX of the 4B00 call = the 0x8530-paragraph block, offset 0) and picks the
    next program from the returned code. It leaves the loop when AH from 4Dh is non-zero (not a
    normal termination), when AL is 0xFF, or when the 4B00 call fails (prints "cannot execute");
    every exit does INT 18h AH=0Ch (text on) and AH=11h (cursor on), flushes the keyboard and ends
    with INT 21h AH=4Ch. The black screen with a cursor is that exit. Which of the three exits runs
    on the core, and which DOS call gives the reason, is unknown; the messages are printed with
    AH=09h and may be invisible because the game had left the text plane off. **Affected:** only
    this image's FreeDOS(98) boot; the MS-DOS 6.20 boot of the same files runs to the title menu. No
    other title is known to use FreeDOS(98). **Test (core first, on copies of the image, never the
    library file):** strip the 4096-byte header to a raw image (or `tools/pc98_hdd_convert.py`),
    edit the copy's `CONFIG.SYS` to `shell=command.com` (FreeCOM(98) is on the image), boot it on
    the core and run by hand from the prompt in `\METAJO`: (a) the four TSRs with `/s`, (b)
    `LOAD.EXE`, watching for a message at once; (c) the memory the shell reports before `LOAD.EXE`
    against the 0x8530 paragraphs it asks for; (d) `OPENING.EXE`/`MENU.EXE` singly. A `--dbg-cpu`
    capture on the failing boot gives `LOAD.EXE`'s segment (a real-mode CS), then
    `--dbg-trig pc:<CS>:021F` (`docs/debug-instruments.md`, `--dbg-trig`) freezes the trace at the
    shared exit and shows the path into it (offsets are the file's, org 0x100 plus the 0x102 entry,
    as in the disassembly). The same steps run under NP2kai give the reference answers.
    **Outcomes:** the 4Ah/48h allocation fails on the core and not in NP2kai -> compare the memory
    size the core's BIOS data publishes (the BIOS work-area memory-size bits FreeDOS(98) reads) with
    NP2kai's `bios` for the same machine and fix the core's value or the pack's; a spawned program
    ends with AH != 0 or AL = 0xFF -> that program faulted: read its last instructions from the
    trace, decide CPU (z486 fork, fork-first), device or timing; the 4B00 call fails -> FreeDOS's
    exec path, find the faulting INT 21h with the trace. If the core matches NP2kai in every step
    but the full boot still stops, the difference is timing (the IRQ0 rate above is the first
    suspect: the PCM TSRs program the 86 board's timer path). A real Xe10 booting the same image
    from a CF copy would show whether it is an emulator-only image (the readme names Anex86,
    T98-Next and np2qn, not hardware); that capture is optional and the owner decides it (the real
    machine already ran the MS-DOS boot, `docs/probes/KIT2-XE10-RUNLOG.TXT`). **Done when:** the
    exit path and the DOS call that sends `LOAD.EXE` there are found and compared with NP2kai's, and
    either the core is fixed with a fail-first bench (expected values from NP2kai's run of the same
    call, or from a real Xe10 capture if one is taken) so the image reaches the title menu, or the
    difference is shown to be the image's own (an emulator-only dependency), recorded in
    `docs/user/troubleshooting.md` and this item deleted.

210. **XE10Z on the current core.** **WORK.** The Xe10's XE10Z capture
    (`docs/probes/XE10Z-XE10.TXT`) was compared only with a core run that predates the fixes it led
    to (`docs/probes/core/XE10Z-CORE-rs-8b71a248-s6.TXT`): the 0x841E store (`f184dcc80`), READ
    NATIVE MAX (`af56bb2d6`, `8d51d8740`), the MPU clock-to-host dither (`d40b39a08`), the calendar
    TIME SET folds (`25cdb2382`), the port 0x29 DMA bounds (`5181cc8cd`) and the z486 SAL re-vendor
    were each checked only by a bench. `xe10z_decode.py` states each row against the STEP-Z0 core
    model (its docstring), so a correct current core reads DIFFERS on D29, SDIP bit 1, NMX, the
    dithered MPU rows and the CAL rows the fixes moved: "no difference" cannot be read from it
    today. **Run.** `tools/hwprobe/xe10z/xe10z.com` (sha256 bf45714c,
    `make -C tools/hwprobe xe10z/xe10z.com`) on a zreg-named copy of a plain-DOS image (the kit
    `mkxe10z.py` builds, or any plain-DOS disk; no drivers, the MPU-PC98II fitted: UART mode `MIDI`
    or MT32-pi `On`, as the STEP-Z0 run), loaded through `tools/mister_load.sh` with
    `MISTER_CORE=PC9821Z486-zreg` (`docs/mister-testing.md`, rules for testing on a MiSTer), then
    `XE10Z > XE10Z.TXT` (about 40 s; `RUNZ.BAT`), the file read back from the image copy; it must
    end `XE10Z DONE` and the CAL section puts the clock back. Keep the build id in the name
    (`XE10Z-CORE-<build>.TXT`). **Expected on the current core** (the Xe10's rows,
    `XE10Z-XE10.TXT`): SAL 200 rows, 200 SAME-AS-SHL (the fork's /6 OF fix; `:3-202`); D29
    `00 0C 0C 8C 8E 86 86 50` (`:204-206` packed bounds); SDIP every `got == wrote` in both banks,
    bit 1 included (`:208-214`); NMX `F8 ... err=04 st=51 sc_sn 01 01` for dh E0 and A0
    (`:219-220`), the capacity words being the drive's own; MPU the 4-phase intervals (v=05 one
    extra in four, `:224-230`); CAL r0/r1/r2 of each of the 14 patterns equal to the Xe10's, byte
    for byte (`:233-247`, the folds of `docs/calendar.md`). Not expected to match: the SDIP
    `was=`/`back=` values, NMX capacity words and the ID row, the ARTIC counts of the MPU interval
    (the Xe10's internal clock is 1524 ticks against the core's 1536; the sequence of extras, not
    the length, is compared), `CAL live` and `CAL restore`. Item 174 holds the MIDI wire and the
    dither's origin (the Xe10's rotations 0, 1|3, 3, 3, 0|2, 2 per row), item 201 the folds XE10Z
    does not set; those rows may differ. **Done when:** (1) `xe10z_decode.py` gains a compare mode
    (two captures, core then machine) that prints, per section and row, whether the core's verdict,
    or for CAL/SDIP/D29/NMX the decoded fields listed above, equal the machine's, exits non-zero on
    any difference, and has `--selftest` rows planted from the step-Z0 capture (differences found)
    and from a copy of the Xe10 capture (none); (2) the capture of a build of the current tree is
    committed as `docs/probes/core/XE10Z-CORE-<build>.TXT` with its row in `docs/probes/README.md`
    (the STEP-Z0 capture stays as the before); (3) the compare reports no difference except the
    excused rows above; any other differing row becomes its own item, and a row only a bench covered
    is added to the owning bench's cited rows. A capture that differs on a fix's own row (for
    instance `err=04` absent) means the integrated core does not follow the bench-tested unit: fix
    with a bench that fails on that capture's value.

220. **Partial titles whose cause is not established.** **NEEDS RE-VERIFICATION.** The hard-disk
    smoke run left three partial titles that `docs/user/compatibility.md` does not list: A Ressha de
    Ikou III HD, The Atlas HD and Big Honour (Artdink; images
    `A Ressha de Ikou III HD - Hard Disk Only.hdi`, `The Atlas HD - Hard Disk Only.hdi`,
    `Big Honour.hdi` beside their `.hdm` disks). Each shows a garbled first line, then 'not enough
    memory' or a return to the prompt; the retry with HIMEM and DOS=HIGH has no recorded result.
    (The fourth smoke-run title, Atelier OZ, is the Riql image
    `Atelier OZ (Riql with FPD Powerup Kit).hdi`: its empty menu box is the Riql row's "lace-framed
    box stays empty, the same on a real PC-9821Xe10 (2026-11-08)", so no separate check.) The Atlas
    II and A Ressha de Ikou IV (same publisher, HDD images) work, so the first suspects are the
    HD-only editions' memory need (EMS or HIMEM, as Sangokushi V's row, which needs VEM486 +
    VEMEMM.SYS) and a CONFIG.SYS the image does not ship. No cause is known; no NP2kai run is
    recorded. **Done when:** each of the three is run, from a copy of the image, (a) as shipped, (b)
    with `DEVICE=A:\DOS\HIMEM.SYS` and `DOS=HIGH` (the CONFIG.SYS shape in
    `docs/user/dos-windows.md`), (c) with VEM486 + VEMEMM.SYS (EMS), on a card and in NP2kai with
    the same image and firmware, and screenshots are kept. Each gets a compatibility row (works /
    works with notes naming the setup / partial with the NP2kai result). A title that passes in
    NP2kai and fails on the core gets a `--dbg-cpu` capture at the stop (what the text line and the
    memory check read; compare the memory size the BIOS reports, `docs/probes/`) and its own item; a
    title that fails in NP2kai too is recorded as not a core bug.

    **A CD title freezes on its first intro text.** **NEEDS RE-VERIFICATION.** Star Cruiser 2 (boot
    floppy + CD, `docs/user/compatibility.md`; images under `Arsys Software/Star Cruiser II`) stops
    on its first intro text with no CD audio and no response to keys or clicks; the fade-in is
    caught at a different point each run, unchanged across builds and at 25 MHz, so the wait is more
    likely an interrupt, CD command or timer than CPU speed. The runs do not record whether the
    MPU-PC98II was fitted (the MiSTer system page's UART mode `MIDI`, or MT32-pi `On`;
    `docs/user/options.md`), and with the card present the game's Arsys MIDI driver sends FF, C2/E0,
    EC, 8F, B8 and 0A and then waits for track requests, which the core's card now sends after NP2kai `cbus/mpu98ii.c`
    (item 319). Whether NP2kai passes the same point with the same images
    is not recorded. **Done when:** (1) a card run with UART mode not `MIDI` and MT32-pi `Off` (the
    card absent) says whether the stop follows the card: if the game passes the first text with the card absent
    and plays its MIDI with the card present, this paragraph is deleted; (2) if it still stops, a `--dbg-cpu` capture (CS:EIP
    sampler, INTA counts per vector, PIC IMR/IRR/ISR; `docs/debug-instruments.md`) taken a few
    seconds after the stop names the loop and what it waits for (a vector with no INTA count, a CD
    command with `--dbg-cd`, a timer tick), the same images run in NP2kai, and the cause is fixed
    with a reference-backed bench whose expected values come from NP2kai (or the Xe10 if probed), or
    the row is reclassified with the NP2kai result.

    **Three titles take no input at their first menu.** **NEEDS RE-VERIFICATION.** Three partial
    rows in `docs/user/compatibility.md` report no game start from the first menu, each with its own
    detail: Mega lo Mania (the Player Select pointer moves and changes over the names but no pick
    registers: left, long and right clicks, Space, Enter, a click on a portrait), Olivia's Mystery
    (needs a mouse driver, `VEM486 /U` and `QMOUSE`; its attract loops with no input starting a
    game, and the attract itself matches the real machine, 2026-11-08), and Might and Magic V
    Darkside of Xeen 256-color (starts no game with S, and its pointer jumps across the screen under
    `QMOUSE`). A button or key edge that never reaches the game could be one mouse-button or
    keyboard read-back defect, but the rows do not establish it and none was run in NP2kai with the
    same image and input (the Super Battle Skin Panic row is the one such comparison on file: NP2kai
    stops at the same screen, so it is not a core bug). **Done when:** each runs in NP2kai with the
    same image and input and the result is in its row; a title that passes there gets a port trace
    of the mouse (bus-mouse ports) or keyboard (0x41/0x43) read-back at the stuck point and a
    fail-first bench whose expected values come from NP2kai, otherwise its row says it is not a core
    bug.

221. **31 kHz on an analog VGA monitor.** **NEEDS RE-VERIFICATION.** `docs/user/troubleshooting.md`
    ("Not implemented", last sentence) says the 31 kHz mode has not been checked on an analog VGA
    monitor; the regression and capture checks use HDMI only. Pinned: the analog path runs on
    `CLK_VIDEO` (`pc9821_vpll_ctl` moves the video PLL to 2 x 25 168 031 Hz when port `0x09A8` bit 0
    is set) and `pc9821_video_out` sends a 31 kHz raster undoubled whatever **Analog video** says
    (`docs/pc9821-port-status.md` "Pixel clock"). Expected analog signal, from the BIOS 31 kHz
    master SYNC block (NP2kai `bios/bios18.c:54` `gdcmastersync[2]`; the sequence HSB.EXE `IGDC:31`
    and the crt31k probe send) and the Xe10 capture (`docs/probes/CRT31K.TXT`:
    `MODE 31K htotal_dots=800 vtotal=449`, `RUN frames=70 ticks=306930`):
    | mode | line | frame | active | HFP/HS, VFP/VS |
    |---|---|---|---|---|
    | 24 kHz native | 848 dots, 24.83 kHz | 440 lines, 56.4 Hz | 640x400 | 80/64, 7/8 |
    | 24 kHz doubled | 49.66 kHz | 880 lines | 640x800 | VS 3 doubled lines (`pc9821_video_out.sv:123` `Doubled VSYNC is 3 doubled lines, not the GDC's`) |
    | 31 kHz (never doubled) | 800 dots, 31.46 kHz | 449 lines, 70.07 Hz | 640x400 | 32/64, 13/2 |
    The 31 kHz rates are asserted in simulation only (`tb_pc9821_crt31k_video`: 1600 video clocks a
    line, 449 lines, 2-line VSYNC, within 3 ppm of the capture); nothing has measured them at the
    VGA connector. Both syncs leave the core active-low (`pc9821_video_out` idles `hs`/`vs` at 1;
    the bench uses the same polarity); whether `sys_top` changes that on the VGA pins is not
    established here. Possible failure to look for: a 449-line, 31.5 kHz, 640x400 picture with
    negative H and negative V sync may be taken by a monitor that sizes by sync polarity as a
    480-line mode (the VGA convention is negative H with positive V for 400 lines; recalled, not
    checked against a source here), so the picture is mis-sized or off-centre while the rates are
    right. Software that reaches 31 kHz: `HSB.EXE IGDC:31` (stays in the mode,
    `docs/user/compatibility.md` HSB row), `tools/hwprobe/crt31k`
    (`tools/mister_regress.py --items crt31k`; it holds 31 kHz only for the timing and then restores
    24 kHz, so for a held picture use HSB or INT 18h AH=30h BH=0x31, the 640x480 256-colour mode,
    whose raster NP2kai gives as `gdcmastersync[3..5]`, 31-480). **Done when:** on a card with a VGA
    monitor (or a scan converter or meter that reports the sync rates), with a screenshot or photo
    kept for each: (a) **Native 24kHz** at 24.8 kHz / 56.4 Hz, (b) **Doubled 49kHz** at 49.7 kHz,
    (c) the 31 kHz picture (HSB `IGDC:31`, text screen) at 31.46 kHz / 70.07 Hz stable and centred,
    in both OSD settings, and (d) the switch 24 -> 31 -> 24 kHz regains sync (the PLL relock is the
    risk). The measured rates are written in the row; a failing mode is split into its own item with
    the monitor's reported timing (polarity, line total) and, if the polarity is the cause, a
    fail-first bench on the sync polarity of the 31 kHz raster with the expected value taken from
    the VGA standard's 400-line convention; the Known issues sentence is then removed or narrowed to
    what failed. Not an Xe10 test: no real-machine capture is needed, the Xe10 timing is already in
    `CRT31K.TXT`.

222. **The Japanese-keyboard Known issue and the Main_MiSTer release.** **NEEDS RE-VERIFICATION.**
    `docs/user/troubleshooting.md` ("Known issues") says the Japanese keyboard's ろ key arrives as カナ
    in MiSTer release 20261010 and is fixed in the next Main_MiSTer release. The core takes ろ as
    PS/2 set-2 0x51 (`tools/gen_keymap_table.py`, row "JIS `ろ`"; the policy is in
    `docs/policies.md`, "The keyboard translation follows only the key codes of the latest
    Main_MiSTer release") and カタカナ/ひらがな as 0x13; a release that sends ろ as 0x13 toggles kana.
    Main_MiSTer commit 3967553 ("input: map KEY_RO to PS/2 set 2 code 51h", #1364, committed
    2026-10-18) is the fix; `Release 20261203.` (5aed6c8, 2026-12-03) is 94 commits after it (GitHub
    compare API 3967553...5aed6c8: status "ahead"), so it carries the fix. Whether a release between
    2026-10-18 and 2026-12-03 was the first to carry it is not established (the commit listing read
    was truncated). No card check of the key on a newer release is recorded. **Test (card, no Xe10
    capture needed):** update a card with the update script to 20261203 or newer, load the core,
    boot DOS, and with a Japanese keyboard (or `tools/mister/ztype.py` on the card, which sends
    Linux KEY_RO=89 through uinput; `docs/mister-testing.md`) press ろ at a prompt: the guest must
    show `_` (the key's PC-98 code) and not toggle kana input. A toggle means the release still
    sends 0x13. **Done when:** that check passes on the card and the Known issues line names the
    first fixed release (or is deleted), with `README.md`, `docs/user/setup.md` and the
    `tools/mister/ztype.py` KEY_RO comment (which says 0x13 before 3967553) kept consistent; if a
    card cannot be updated, the line narrows to "releases before 20261203" and this item stays open
    for the release in between.

239. **The throttle tiers' runtime runs in the gates.** **WORK.** `tests/pc9821/run_throttle.sh`
    (the OSD CPU Speed throttle through the real z486 at Full, 8 MHz and 1 MHz; passes on the strict
    `TB_PC9821_THROTTLE: PASS` line) and `tests/pc9821/run_dma_snoop_throttle.sh` (DMA writes
    accepted inside a gated CPU run still invalidate cached lines; passes on
    `TB_PC9821_DMA_SNOOP_THROTTLE: PASS`) are outside `tools/bench.py --all` (the `INTEGRATED` list
    in `tools/gen_bench_sources.py`), and AGENTS.md's gate block lists only
    `run_integrated_build.sh`, which calls each with `--compile-only` (elaborate, no run). Neither
    runtime run is named in AGENTS.md or `docs/testing.md` (`docs/testing.md` documents only the
    userdisk instrument and the real-controller runs). So a change to `cpu_clk`/`cpu_throttle`
    (`src/z486/cpu_throttle.sv` `rate_khz()`), `src/pc9821/core/pc9821_cpu_bus_bridge.sv` (the
    one-deep hold `snoop_pend`, cleared only `else if (snoop_pend && cpu_ce)`, and its
    `p_snoop_busy` back-pressure), the DMAC or the iobus can pass every gate and break CPU Speed or
    leave a stale L1 line. Both benches carry their manifest claim in `tools/check_tests.py` (the
    `throttle` and `dma_snoop_throttle` entries) and `$fatal(1, ...)` on failure. Known costs: the
    throttle tier is one build plus about 130 s of simulation (the hand-proof note in
    `tb_pc9821_throttle.sv`); the snoop tier's runtime is not recorded (measure it when the gate is
    added). Both runs use their own object directories (`obj_throttle`, `obj_dma_snoop_throttle`)
    and share the `tests/pc9821/build/` symlinks to `src/z486/*.hex`. Proof that the throttle tier
    can fail already exists (a copy of the tree with `4'd11: rate_khz = 1000;` changed to 1250 fails
    with three errors; recorded in the bench header, outside `tools/mutate_bench.py`, which cannot
    run integrated tiers). No such proof is recorded for the snoop tier. **Done when:** (a)
    AGENTS.md's gate block adds `bash tests/pc9821/run_throttle.sh` and
    `bash tests/pc9821/run_dma_snoop_throttle.sh` (each exits zero only on its PASS line), marked as
    required for a change to `cpu_clk`/`cpu_throttle`, the bus bridge, the DMAC or the iobus, and
    `docs/testing.md` documents both (what each proves, runtime, and the rules: sequential, heavy
    job inside `systemd-run --user --scope -p MemoryMax=<8-16>G -p MemorySwapMax=0`, never
    overlapped with `run_boot.sh`, `run_integrated_build.sh`, `run_boot_real.sh` or a Quartus fit);
    (b) the snoop tier is shown to fail on a planted defect, in a `git archive HEAD` copy under
    `.build/` (never the tree), as the throttle header describes: for example change the bridge's
    `else if (snoop_pend && cpu_ce)` to `else if (snoop_pend)` (the hold drops before the CPU's next
    enabled edge) and/or remove the `p_snoop_busy` back-pressure so the second DMA accept replaces
    the first address; `run_dma_snoop_throttle.sh` must then fail on the STALE or "accepted while
    the bridge still held a snoop" `$fatal` (the planted line and the failing message are recorded
    in the bench header like the throttle one; expected values already come from the guest's own
    memory contents, not from the RTL); (c) a release-candidate run of both on the exact release
    tree is recorded with the release's gate results.

267. **CRTC state when cpu_run falls and rises within one frame.** **NEEDS RE-VERIFICATION.** Now:
    `src/pc9821/core/pc9821_raster_reseed.sv` holds the CRTC with
    `assign cpu_run_crtc = run_r || crtc_hold;` (line 40) and
    `rst_n_sys_crtc = !(rst_q[R_CRTC] || !cpu_run_crtc)` (`pc9821_system.sv:1301` `wire rst_n_sys_crtc = !(rst_q[R_CRTC] ||`),
    so the CRTC's configuration is cleared only when `cpu_run_crtc` is low.
    `run_r <= cpu_run_ld && (run_r || fe_first)` (line 33) rises only on a frame end;
    `crtc_hold <= run_r || (crtc_hold && !fe_first)` (line 36) falls on that same frame end. If
    cpu_run_ld falls and rises again before the frame in progress ends, then at that frame end
    `run_r` becomes 1 on the edge where `crtc_hold` becomes 0: `cpu_run_crtc` stays high,
    `crtc_fall` never fires, no CRTC clear and no `reseed_dot` happen, and the previous guest's sync
    block, mode and pitch registers carry into the new run (while every other block, reset by
    `!cpu_run`, restarts). `tb_pc9821_raster_run_fall` only raises cpu_run_ld again a third of a
    frame after the second frame end, so it never covers this. Reachability: a pack download through
    the reset path cannot hit it. Main_MiSTer sets status[0] across the boot0.rom transfer
    (`z486_mister.sv:248` `wire reset_req = buttons[1] | status[0] |`,
    `tb_pc9821_boot0_load.sv:2` `TB_PC9821_BOOT0_LOAD: the firmware pack sent as`, release 20261010
    user_io.cpp:1613/1684/1774), and the held reset clears the CRTC through `rst_q[R_CRTC]`
    independently of cpu_run_crtc. The open path is the OSD load of a second pack with status[0] low
    (menu.cpp:2752, exercised by `tb_pc9821_boot0_load`): cpu_run falls at the download's start
    (`pc9821_rom_loader.sv:108` `cpu_run <= rom_ready_nx`; `:84` `rom_ready_nx  = sel_edge ? 1'b0`
    clears it) and rises two cycles after its end. The rise lands inside the frame cpu_run fell in
    only if the 1 MiB download (524288 words, each a loader write handshake) finishes in under one
    frame (1.53-1.60 M clk_sys, 17.7 ms at the power-on raster). The download rate on a card is not
    measured here, so reachability is open (see below). No title is known to be affected: a guest
    restarted by a second OSD load re-programs the CRTC itself. Correct behaviour: a restarted guest
    sees the same CRTC state the fall-then-wait case gives it, the power-on geometry (the frame
    after the fall ends on 439/847, 1 595 088 clk; asserted by `tb_pc9821_raster_run_fall`), the
    same state a machine reset gives (NP2kai pccore_reset restarts the frame events,
    nevent_allreset, as the module header cites). No hardware capture bears on this; the reference
    is that every other block restarts on cpu_run's fall. **Done when:** `tb_pc9821_raster_run_fall`
    gains a case in which a guest raster (the 550-line block {10 4e 47 25 07 14 e0 a1}) is running,
    cpu_run_ld pulses low for about 10 clk at line 100 and rises again before that frame ends, and
    the checks are: the frame cpu_run fell in completes on the guest's 549/847, and the frame after
    the rise ends on the power-on 439/847, 1 595 088 clk +-10, with the counter never leaving 848 x
    440 after it (expected values are the existing case's, not RTL output). The case FAILS on
    today's RTL (the guest's 550-line geometry carries on) and passes after a dedicated clear:
    `cpu_run_crtc` must drop for one clock at the frame end where hold ends while a new run starts
    (for example a registered fall flag), without delaying the rise by a frame (a latency trade the
    maintainer decides). Mutation-check the case with `tools/mutate_bench.py`. If the owner prefers,
    the item closes instead once a card measurement shows the download cannot finish inside one
    frame; then record the measured time in `docs/timing.md` and delete the item.

268. **IRQ12: back-to-back bubbles against WD_FILTER.** **NEEDS RE-VERIFICATION.** The slave's
    `WD_FILTER` (`pc9821_interrupts.sv:77`, `.WD_FILTER(8'h10)`) withdraws a latched IRQ12 once the
    line has been low for two cycles
    (`pc9821_pic.sv:83` `ir_fall_held = ~ir_in & ~ir_prev & ir_prev2`), and the line is IRQ12 =
    `pc9821_irq_share`'s `irq = (irq_a | irq_b) & ~bubble` (OPNA on `irq_a`, pcm86 on `irq_b`;
    `pc9821_system.sv:1018` `pc9821_irq_share int5_share (`). A share bubble is one cycle
    (`bubble <= hidden`), so one bubble never withdraws (`tb_pc9821_irq_share_race` BOUNDARY d=1
    passes, d=2 withdraws). Two bubbles in consecutive cycles do. Reachable: pcm86 drops its own
    `irq` for one cycle when a new event meets a held line
    (`pc9821_pcm86.sv:252` `irq_bubble <= irq_set && irq_line_q`). If the OPNA line rises in exactly
    that cycle t (pcm86 high at t-1, low at t, high at t+1; OPNA high from t): `a_event(t)` with
    `b_q(t)=1` gives `hidden(t)` and `bubble(t+1)`; at t+1 pcm86's rise is `b_event` with `a_q=1`,
    so `hidden(t+1)` and `bubble(t+2)`. The line is low in t+1 and t+2, the filter withdraws the
    pending IRQ12 and the next rise re-sets it, so an INTA in the gap reads the slave's spurious
    0x17 (master 0x0F), the window `tb_pc9821_irq_share_race` closed for one bubble. Any other
    adjacency needs a producer low for one cycle with no bubble of its own; the OPNA line is
    `~op_irq_n` (`pc9821_opna.sv:1352` `assign irq = ~op_irq_n;`), a level with no deliberate dip,
    and its flag-clear/re-set spacing is not shown to be at least two cycles (open). The reference
    has no such gap: a second event only sets the IRR bit (NP2kai
    `io/pic.c:262` `pi[1].irr |= bit;`; events come from `sound/opntimer.c:99,138` and
    `sound/pcm86c.c:157` `pic_setirq`). Affected: any title that runs 86-PCM buffer interrupts
    (IRQ12 paced) with an OPNA timer interrupt while a pcm86 request is unserved; none known by
    title, and the coincidence is a single-cycle window, so rare. No hardware capture bears on this
    (a cycle-level artefact of our bubble scheme, not a measured behaviour), so no Xe10 test. **Done
    when:** `tb_pc9821_irq_share_race` gains a case: ub high and the request latched and acked as in
    the existing loop, then `ub` low for one cycle with `ua` rising in that same cycle (also the two
    neighbouring offsets), then the INTA at every offset 0..23: it fails first (vector 0x17 or 0x0F,
    or `dbg_irr[7]` dropping) and passes with the share changed so a hidden event while `bubble` is
    already set adds no second low cycle (`bubble <= hidden & ~bubble`: the single low's rise serves
    both events; re-run `check_seq_equiv`/lint, and the existing d=1/d=2 boundary and withdraw cases
    stay). Expected values: every INTA answers 0x14, a lasting fall still withdraws (the same
    sources as the existing bench: NP2kai `io/pic.c:262`, `docs/probes/XE10T-XE10-AUDIT.TXT`
    CASC_DEV). A guard assertion in the share's `translate_off` block may state that the shared line
    is never low for two cycles in a row unless both inputs fell.

269. **The PEGC scan's request cone, which no fit has judged.** **NEEDS RE-VERIFICATION.** The
    packed scan in `pc9821_pegc_scan.sv` computes, combinationally from `line_base_q` and `fetch_w`,
    a 17-bit add (`wire [16:0] off_dw = line_base_q[18:2] + {8'd0, fetch_w};`), a 14-input AND of
    its top bits (`wrap_cut = &off_dw[16:3]`), `to_end = 4'd0 - off_dw[3:0]` and a 4-bit select
    (`burst_len = (split_rest != 4'd0) ? split_rest : wrap_cut ? to_end : BURST_LEN`). Three things
    hang on that result in the same cycle: the port-3 SDRAM request
    (`mem_addr = peg_base + {13'd0, off_dw, 2'b00}`, a second add, and
    `mem_burstcount = {4'd0, burst_len}`; `u_pegc_scan` in `pc9821_memory_subsystem.sv` ->
    `ext_mem3_*` -> `sd3_*` in `pc9821_system.sv`), and the `mem_valid && mem_ready` update of
    `fetch_w <= fetch_w + burst_len`, `beats_left <= burst_len` and
    `split_rest <= wrap_cut ? (BURST_LEN - to_end) : 4'd0`. `mem_ready` comes from the SDRAM
    controller on the same clk_sys. Every build runs past timing closure (`docs/fitting.md`), so
    positive slack is not the bar; the bar is that this cone is not among the clk_sys critical paths
    (the CPU datapath's, `docs/timing.md`). The census does not look at it:
    `tools/timing/census.tcl` writes `ends_sys.rpt` (the worst 4000 clk_sys endpoints) and
    `ends_all_setup.rpt` (slack < 0.5 ns), and `tools/timing/census.py` has a cone name for the
    store buffer (`u_storebuf`, C5) but none for `u_pegc_scan`, so a scan endpoint is classed
    "other" or absent. The comparable judged cone is the iobus one (`iocone_*.rpt`, from
    `census.tcl`'s `report_timing -from` over `iobus` registers): on release seed 4 of
    rc-mt32-rst-f068181b (clk_sys -5.514 ns), its worst path through `device_wr_wait` is -0.355 ns
    (`iocone_selq.rpt`) and -1.424 ns (`iocone_base.rpt`). Affected: the 256-colour packed display
    only (`pegc_256`; the scan is held in reset otherwise); a miss would be a clk_sys path longer
    than the CPU's, lowering the whole core's closure. **Done when:** (1) `census.tcl` gains a block
    like the `iocone_*` one for the scan, `report_timing -setup -to` the registers
    `*pc9821_pegc_scan:u_pegc_scan|{fetch_w,beats_left,split_rest, req_inflight,line_base_q,restart_pend}*`
    (and `-from line_base_q*`/`fetch_w*` into the port-3 request registers in the SDRAM controller),
    written as `pscan_*.rpt`, and `census.py` names the cone; the release seed sweep
    (`docs/fitting.md`) then shows its worst slack against the clk_sys WNS of each seed; (2) if its
    worst path is within 1 ns of the seed's clk_sys WNS or on the `ends_sys.rpt` list, `wrap_cut`,
    `to_end` and `burst_len` are registered at the line restart and after each accepted burst (the
    10-beat response, `BURST_LEN` clk_sys cycles at least, hides the recompute), with no added
    guest-visible latency: the first request of a line issues the same cycle as now. Gates for (2):
    `tb_pc9821_pegc_scan_wrap` (line starts 32, 8, 16, 400, 328 and 624 bytes before the end,
    expected values from NP2kai `vram/makegrex.c` `grphput_all` and MAME
    `pc9821.cpp:104-113`), `tb_pc9821_pegc_scan_dot` and `tb_pc9821_pegc_scanout` pass unchanged,
    the boot golden is unchanged (`CYCLES used=1706091`), and a 6-seed sweep shows the cone off the
    critical list. There is no behavioural change, so no fail-first bench applies; the proof is the
    unchanged benches plus the census. If (1) shows the cone clear of the critical paths, close the
    item.

273. **`tb_pc9821_cg_window`: the reset-persistence check and two unconnected inputs.** **WORK.**
    Now: `tests/pc9821/tb_pc9821_cg_window.sv` ties `.cfg_seed_reload(1'b0)` and leaves
    `cfg_seed_en` and `cfg_ram_mib` of `pc9821_gdc_text_dut` unconnected (so 0 in Verilator;
    `bios_set` is also unconnected, so the non-Xe record rows, with `setup_cfg` fixed at 24'h763EF3
    in the dut). With `cfg_seed_en` 0 the seed overlay in `pc9821_cg.sv`
    (`assign cg_ram_q = (cfg_seed_hit_q && !cfg_wt_hit_q) ? cfg_seed_read_q : cg_ram_read`) never
    answers, so the section "DIP record survives a warm reset" (write 0xAB at window offset 3 =
    store 0x811, reset via `rst_n_sys`, expect 0xAB back and the untouched store 0x81D = 0xFF) only
    tests the plain RAM. The core wires `cfg_seed_en(1'b1)`, `cfg_ram_mib` from the OSD size and
    `cfg_seed_reload(cpu_reset_req)` (`pc9821_system.sv:1474-1475` `.cfg_ram_mib(cfg_ram_mib), .cfg_seed_en(1'b1),`).
    What the re-seed does (RTL, `pc9821_cg.sv` `cfg_seed_dec`/`cfg_wt_written`): the seeded cells
    are store 0x0497, 0x1CA7, 0x1C67, 0x1C6D-0x1C6F and the record rows 0x810-0x81D; each reads the
    seed value until the guest writes it (`cfg_wt_written` bit set by `cg_we && cfg_seed_en`), and
    `rst_n_sys || cfg_seed_reload` clears every bit, so after a reset a guest-written seeded byte
    reads the seed again. Cells outside that set (e.g. store 0x820) are plain RAM and keep a guest
    write. This is the documented design: "re-seeded from the OSD at every reset"
    (`docs/pc9821-port-status.md:727` `and verifies them. The store, its CG mirror and`,
    `docs/bios-setup.md:8` `the configuration" below), and every reset`). With the inputs connected
    the current assertion (0xAB survives) would FAIL; the section must be rewritten, not just
    rewired. Expected values (independent of our RTL): the ITF record
    `c1 8c 81 cd ff 00 00 aa 55 67 ...` (`BANK4@0x4924`, quoted in the bench's own comment,
    qemu-pc98 `memsw.inc`) puts 0xC1 at store 0x811 and the tail row 0x81D = 0xFF; the seed must
    read these after a reset. Which hardware facts are unknown: whether the Xe10 keeps a
    guest-written record byte across a warm reset is not captured here; the core's choice is the
    re-seed, so the bench asserts the core's design, not a hardware measurement. Affected software:
    none known (the ITF re-validates the record at POST). **Done when:** the bench connects
    `cfg_seed_en` (1), `cfg_ram_mib` (the 32 MiB `guest_ram_bytes` gives 7'd32) and
    `cfg_seed_reload` to a reg it pulses without `rst_n_sys` (as `cpu_reset_req` does); and its
    reset section asserts, with the seed on: (a) a guest write of 0xAB to store 0x811 reads back
    0xAB before the reset; (b) after the `cfg_seed_reload` pulse alone and after the `rst_n_sys`
    reset, store 0x811 reads 0xC1 (the seed) and 0x81D reads 0xFF; (c) a guest write to an unseeded
    store cell (0x820) still reads back after both; and the section claim in the bench header and
    `tools/gen_bench_sources.py` (verbatim, one line) says "re-seeded" not "survives". Fail-first:
    the old assertion (0xAB survives) fails against the connected design. Run
    `tools/mutate_bench.py` while writing it with at least these mutants, each killed:
    `--from "if (!rst_n_sys || cfg_seed_reload) begin" --to "if (!rst_n_sys) begin"` in
    `pc9821_cg.sv` (killed only by the reload-alone pulse in (b));
    `--from "cfg_seed_hit_q  <= cfg_seed_en && cfg_seed_rd[5]" --to "cfg_seed_hit_q  <= 1'b0"` (seed
    never answers); and `--from "5'd0: cfg_seed_byte = 8'h01;"` row-0 value changed, or the
    `rec_idx` offset `- 4'd6` changed to `- 4'd5`, which moves store 0x811's seed. The other window
    sections (fresh power-up record, 10-byte sum) must still pass with the seed on, since they now
    read the seed; if the sum check changes under `bios_set` 0, connect `bios_set` explicitly and
    say which model it is.

281. **Comments that state one rule differently.** **WORK.** Four places disagree with the current
    rule or with a capture already in `docs/probes/`: (a)
    `src/pc9821/audio/pc9821_audio_mix.sv:118` `Master scales the wide sum before the single` says
    "Master scales the wide sum before the single clamp", while the only 16-bit saturation there is
    the output clamp at :165-168 `mix_dry_l <= (master_l > 20'sd32767) ? 16'h7FFF`
    (`mix_dry_l <= (master_l > 20'sd32767) ? 16'h7FFF : ...`) over the whole mixed bus, and
    `docs/policies.md` ("One clamp at the authentic junction",
    :47 `One clamp at the authentic junction.`) names `jt08_acc` as the one clamp of the FM+ADPCM
    sum. The comment must say what this clamp is (the 16-bit output saturation of the master-scaled
    mix, with the NP2kai `sound/fmboard.c:103-133` and ymfm clamp16 reference it already cites) and
    not call it "the single clamp". (b)
    `src/pc9821/video/pc9821_crtc.sv:1238` `anareg[16*3 + palnum*4 + c]` ends "MAME reads 0 there
    (pc9821_a0_r `256 color mode [xx] R`); not measured on the machine." It is measured:
    `docs/probes/PEGCRD-XE10.TXT:13-18` holds six 256-colour rows that read back the full bytes
    written (`256 ENTRY=01 WROTE_R=12 G=34 B=56 READ_R=12 G=34 B=56`; ENTRY=02 FF/00/7F reads
    FF/00/7F; entries 5A and A5 do not alias), as NP2kai
    `anareg[16*3 + palnum*4 + c]` (io/gdc.c:922-954) does and MAME (pc9821.cpp:194) does not; the
    comment cites PEGCRD-XE10.TXT:13-18 instead. The rows were taken with `6A=00` and
    `9A0_08=01 9A0_0A=01` (the extended-video index/data query), the 16-colour rows (:3-8) beside
    them read back the low nibble only. (c) `tb_pc9821_readback_gdc`: the comment at
    tests/pc9821/tb_pc9821_readback_gdc.sv:394-396 `for these ports in 256-colour mode` ("the
    RECORDED DIVERGENCE, capture-pending; the hierarchy default is NP2kai") and the manifest claim
    in `tools/gen_bench_sources.py` (the TB_PC9821_READBACK_GDC entry, "MAME returns 0 in 256-colour
    mode - the recorded divergence, capture-pending") become "measured on the machine,
    PEGCRD-XE10.TXT:13-18; MAME diverges". The 256-colour section (:390-433, today writing
    AB/F1/E2/D3, 15/55, 05/66 and asserting the NP2kai model) additionally writes the capture's six
    rows (index 00, 01, 02, 0B, 5A, A5; R at 0xAC, G at 0xAA, B at 0xAE) and asserts each read-back
    equals the written triple; expected values are the capture's, not the RTL's. Keep the claim on
    one line in the generator and regenerate (`gen_bench_sources.py`). (d)
    `src/pc9821/core/pc9821_iobus.sv:789-791` `0x006C: bits 7-4 latch and read back` (`border_6c`,
    also :1492 `border_6c <= 4'h0; // 00 as found`) cites only kit 1
    (`docs/probes/KIT1-XE10-CFGWR.TXT:8-9`: 70 -> 70, 5A -> 50). Kit 2,
    `docs/probes/KIT2-XE10-P6C.TXT:4-10`, adds 80 -> 80, F0 -> F0, FF -> F0, 70 -> 70 and restored
    00 -> 00 (as found 00): the same bits 7-4 latch (the RTL already does this:
    `pc9821_iobus.sv:1760` `border_6c  <= lane_wdata[7:4]`,
    `:1359` `lane_rdata = {border_6c, 4'h0}`), so the comment adds that cite. Nothing on the core
    consumes the latch and no border effect was seen on the machine; the comment says so.
    `tb_pc9821_readback_sysports` (:180-184 write only 70 and 5A) adds writes of 80 (reads 80) and
    FF (reads F0) with the capture as the source in the check names. **Done when:** the four places
    state the above; the bench change in (c) and (d) is proved able to fail (`tools/mutate_bench.py`
    on the 256-colour read-back, e.g. a mutant that masks the 256-colour read to the low nibble, or
    the 6C latch to bit 7 only, is killed), and these are comment/bench-only so
    `python3 tools/bench.py tb_pc9821_readback_gdc`, `tb_pc9821_readback_sysports`, `check_lint.py`,
    `check_tests.py` and `gen_bench_sources.py --check` pass with RTL token-identical.

295. **Branches kept for a look.** **DECISION (OWNER).** Each branch holds work that is neither
    merged nor tracked elsewhere, so it is kept (`docs/lanes.md`, "Clean up old lanes regularly").
    State measured against `pc9821` at `eb2ade9e9` (commits ahead / behind):
    - `lane/th05-audio` (4 / 975): pcm86/opna state machines never wait forever on a lost event;
      iobus lanes walked one step ahead with registered chip selects; the YM2608 clock enable
      registered (touches `src/opna/jt12_div`, which is a marked LOCAL PATCH in the vendored tree).
      Merging needs the `src/opna/LICENSE-SCOPE.md` local-change list and
      `check_opna_vendor_diff.py` updated, the iobus strobe equivalence checks re-run, and a card
      boot.
    - `lane/timing-hygiene` (14 / 956): contains th05-audio's 4 commits, plus registered
      mount/eject, the HDI capacity behind two register stages, an `img_size` false path, a
      `jt12_div` rising-edge enable patch, and two commits that are reverts of its own earlier cuts
      (the iobus strobe registering and the mpu stepclock compares). Take the non-reverted five or
      drop it.
    - `lane/exittrim` (3 / 1106): the SDRAM write exit trim held off because it corrupted guest
      memory on a card; the real-controller goldens move boot 942534 -> 960905 and Dhrystone 271807
      -> 289477, the pc9821 goldens are 1706106 and 271807 (AGENTS.md), so the branch is stale
      against them. `docs/testing.md:231` `clock and the trimmed write exit puts a store's` already
      describes the trimmed exit.
    - `lane/sdram-perf` (10 / 462): SDRAM options off by default (WRITE_CHAIN, REFRESH_TRIM,
      REFRESH_PAIR, PREACT_BANK, SDRAM_STATS) and fixes (DQM high through power-up, registered
      resp_valid strobes, an ADQM=0 gather with no byte enabled closes its row). The fixes are
      guest-visible-safe candidates; the options are latency/performance trades (AGENTS.md: raised,
      not decided by a contributor).
    - `lane/tv480i-revive` (6 / 464): interlaced TV output, VIDEO_TVI_EN, OSD "TV interlaced". Its
      docs name todo item 275 and trade T31, but 275 is now the 0xA8 read-back item and T31 is the
      framework-features row, so a merge renumbers its item and re-adds its trade row.
    - `lane/egc-maskstep` (2 / 391): the two EGC produce steps share one `mask_step`, with its
      `check_seq_equiv` proof; an area trade (needs a trade row).
    - `lane/grcg-timing` (2 / 1418): compile-time `--vram-machine-timing` / `--grcg-rmw-ns` A/B
      periods, off in every preset; a diagnostic option.
    - `lane/plat-dsp-cones` (2 / 1392): registered ATAPI MSF products and HDI geometry products; the
      ATAPI half is superseded by the merged serial walk (trade T95, `lane/cdda-msf-v2`).
    - `lane/cdda-msf` (3 / 462): the first MSF walk, superseded by `lane/cdda-msf-v2` (0 ahead,
      merged); delete.
    - `lane/z486-revendor` (2 / 450): re-vendor of the fork at `9ba8351` (-19 M10K), the parked
      trade T96; parked until the fork's `main` holds it.
    - `lane/hdmi-native` (9 / 270): a marked LOCAL PATCH of `sys/sys_top.v` plus `sys/vga_dbl.v`; it
      breaks the frozen-`sys/` rule (AGENTS.md) unless taken upstream in Template_MiSTer.
    - `release` and `release-next` (the first release branch, never pushed; `release` is one
      squashed commit, 1 ahead of `pc9821`). Merged (0 ahead) but kept for their local Quartus
      outputs: `lane/aspect-square`, `lane/comment-trim`, `lane/path-fixes`, `lane/reset-tree`,
      `lane/review-r1`, `lane/rtl-comment-hygiene`, `lane/vpll-boot`, `lane/xe10-fixes`. Proposed
      dispositions for the owner: delete `cdda-msf`, `plat-dsp-cones` (after one look for the
      HDI-geometry half, which has no replacement), `exittrim`, the `release` branches, and the
      merged eight once `docs/fitting.md` "Keeping fit results" finds no cited or deployed fit among
      their `output_files/`; open a todo item or trade row for each of `th05-audio` (+
      timing-hygiene's five), `sdram-perf`, `tv480i-revive`, `egc-maskstep`, `grcg-timing`,
      `hdmi-native` and `z486-revendor` (T96), or delete as not needed. Costs: a kept branch is
      270-1400 commits behind and conflicts in `pc9821_system.sv`, `pc9821_iobus.sv` and the
      todo/trade files; deleting loses the work except through the reflog/worktree. **Done when:**
      each branch above is merged, tracked by a named todo item or trade row, or deleted, and the
      merged ones' outputs are judged per `docs/fitting.md`;
      `git branch --no-merged pc9821 | grep lane` lists only branches a todo item names.

308. **MT32-Pi on the user port: the rest of the hardware run.** **NEEDS RE-VERIFICATION.** On a
    test card with a Pi on a straight cable (MPUTEST's PLAY, HDMI audio recorded), the Audio page
    shows the MT32-pi entries; with UART mode not `MIDI` the MPU-PC98II is found and its music plays
    on the Pi (Munt sounds channels 2-10, a real MT-32's default; FluidSynth plays the channel-1
    scale too); the level steps measure -12.1 dB at `-12 dB` and silence at `Off`; `MT32-pi` `Off`
    leaves no MPU in that UART mode and no Pi audio. Not yet shown: the ROM entry (the CM-32L run
    measured the same as MT-32 v1, so whether the Pi changed ROM is unknown), the SoundFont entry,
    `Off` handing the MIDI to MidiLink with UART mode `MIDI`, and a crossed cable. *The core now:*
    `pc9821_mt32pi_link` wraps the framework's `sys/mt32pi.sv`; `z486_mister.sv` feeds it
    `.osd_off (status[85])`, `.osd_fluidsynth(status[89])`, `.osd_rom (status[91:90])`,
    `.osd_soundfont (status[94:92])`. The Pi polls I2C 0x45 and reads three bytes: mode
    (`mode_req = reset_r ? 8'hA0 : mt32_mode_req ? 8'hA2 : 8'hA1`, `sys/mt32pi.sv`), ROM
    (`rom_req = {6'd0, mt32_rom_req}`: 0 MT-32 v1, 1 MT-32 v2, 2 CM-32L) and SoundFont index (0-7).
    The values reach the Pi on every poll (a continuous clk_sys-to-CLK_AUDIO crossing), so an OSD
    change needs no reset. `tb_pc9821_mt32pi_link` already asserts those bytes (the CM-32L case: ROM
    byte 02, SoundFont 05, then 01/07 with FluidSynth), the `Off` routing (UART carries the MPU
    line, USER_OUT[1] idle, `mpu_present` back to UART mode) and the straight-cable I2S. What it
    cannot show is that the Pi's firmware acts on the bytes. The Pi's firmware (mt32-pi
    `src/control/mister.cpp`, fetched) compares each polled byte with its own state and queues
    `SwitchSynth`, `SwitchMT32ROMSet` and `SwitchSoundFont` on a difference; it queues no display
    message for them there. The core ignores the bytes the Pi writes back (`mt32_mode`, `mt32_rom`,
    `mt32_sf` are open in the link). The mode byte is unknown to the firmware's source as fetched
    (A0/A1/A2 meaning is the framework's). *Crossed cable:* `sys/mt32pi.sv` measures the periods of
    USER_IN[4] and USER_IN[6] and sets `crossed` when pin 4's count is not above pin 6's; it then
    reads WS/data/BCLK from pins 2/5/4 instead of 5/2/6 and MIDI-in from pin 6 instead of 4. The
    straight case is the only one the bench covers. Software affected: any MPU-PC98II title with a
    Pi (MPUTEST, games with MIDI music). **Test (MiSTer card with the Pi; no Xe10 capture
    applies):** boot DOS, run `MPUTEST` PLAY (`tools/hwprobe/mputest`), HDMI audio recorded, Pi
    display or console log watched. (a) ROM: with synth `Munt` set `MT32-pi ROM` to `MT-32 v1`, then
    `MT-32 v2`, then `CM-32L` during PLAY (and again with a reset between); read the ROM name on the
    Pi's display or log, and compare the recordings of the same passage. A change on the Pi proves
    the byte path; no change with the bench bytes right points to the Pi firmware (a ROM missing on
    its card) or the I2C read, to be checked with a logic analyzer on pins 0 and 3. (b) SoundFont:
    with `FluidSynth` step `MT32-pi SoundFont` 0 to 7 and note the Pi's reported SoundFont and the
    timbre; slots without a file on the Pi's card are not a core fault. (c) `MT32-pi` `Off` with
    UART mode `MIDI` and MidiLink running (a synth reachable through it): PLAY must sound on
    MidiLink's synth, none on the Pi, and the Pi's I2S audio must be absent from the mix. (d)
    Crossed cable: swap to the crossed cable; the entries must appear and audio and music behave as
    in the straight run (level steps included); a Pi that stays silent or reports unavailable means
    `crossed` selection fails, a channel swap or noise means the pin mapping. **Done when:** (a)-(d)
    are each shown on a card (the ROM and SoundFont changes read on the Pi's display or log, the Off
    and crossed runs recorded over HDMI audio), the MT32-Pi line of the next release's notes
    covers what was shown, and any failing part becomes its own item with its bench (fail-first,
    expected bytes from the framework's `sys/mt32pi.sv`).
