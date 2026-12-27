/* sec_k14i.inc - XE10I.COM (l_i_tab.inc): kit 14's I/O, storage, calendar and CPU rows, each
 * section its own keyword so the unattended kit runs one per boot and a hang names it. Press no
 * key. Every section puts back what it writes and prints RESTORE lines.
 *
 * /CALS2 (docs/dev/calendar.md: the TIMESET folds and the first second): /CALSET's rows
 *   (sec_calset.inc: FOLD over qc_pat and the hours 25-3F, TICK, OP 0-E; PPM is left out, 300 s)
 *   with qc_valid NOT gating: T0 is read (after a seconds edge if the clock ticks) and printed
 *   with valid= and tick=, and every row runs whatever it holds. Then the FOLD2 rows (kc_pat):
 *   minute and hour units B-E; day units B-E, month B C D, month 0, day 00 and 32-39, all from
 *   23:59:59 so r1 (1.1 s later) shows how the value counts on; day 00 and month 0 read once
 *   more (r2, 2.2 s); seconds 60 65 70 79; and a 40-bit set (b40=1: SHIFT, 40 bits, TIME SET).
 *   References: NP2kai `io/upd4990.c` upd4990_o20 case 0x02 only clears regsft (a TIME SET is
 *   ignored: every r0/r1 reads the host clock). MAME `devices/machine/upd1990a.cpp` stb_w
 *   MODE_TIME_SET loads the six shifted bytes as they are (no fold) and counts BCD on; for the
 *   40-bit set its clk_w shifts the whole 48-bit register, so the 40 bits land one byte up
 *   (minutes = the seconds sent, year = the month byte) and the seconds take the previous
 *   register's year byte (the BASE set's 10). A clock that keeps the set's 40 bits in the low
 *   five bytes ignored the missing 8 clocks.
 *   RESTORE: a valid T0 goes back as /CALSET does (T0 + elapsed, on a whole second); an invalid
 *   T0 (the dead battery) is set back as read, with no time added, and its CAL_CLOCK line is
 *   kind=self (a FAIL there means the chip folded the as-found date).
 *
 * /WIO (closed item word-io-byte-ports, Xe10 test 1-4), under cli, EAX = A55AC33C
 *   before every word or dword IN (a terminated read keeps AH as it was: NP2kai `io/iocore.c`
 *   iocore_inp16 TERM_ACTIVE returns `(CPU_AX & 0xff00) + ret`):
 *   D0: 0xD0 read twice, first in the section (the kit runs it after a software reboot).
 *   WS0020: 0x21 and 0x23 read (as found), both <- 05, then bytes 0x20-0x23, `in ax,20h`,
 *     `in ax,22h`, `in eax,20h`; 0x21/0x23 <- their as-found reads. A word that fetches P+1
 *     reads 05FF / 05EF (the 0x21/0x23 byte high); one terminated after the low byte reads
 *     00FF / 00EF (PLUS/MINUS) or C3FF (ACTIVE).
 *   W0860 W0870 W0C60 W0C22: b0 = P, b1 = P+1, w = `in ax`, d = `in eax`. NP2kai terminates only
 *     `!(port & 0x0c00)` (iocore_inp16), so bit 11 alone (0860, 0870) is terminated there and
 *     bit 10 (0C60, 0C22) is split. FFxx split, 00xx/C3xx terminated.
 *   P35: 0x35 read, then 0x37 <- 01 03 05 (bits 0-2 set), 00 02 04 (cleared), 0x35 read after
 *     each; never 06 or 07 (the buzzer bit 3). NP2kai `io/sysport.c` sysp_o37/sysp_i35: the bits
 *     hold and read back. The Xe10 read B8 at every earlier prompt. RESTORE: bits 0-2 as found.
 *
 * /DMABK (todo/capture-pending/dma-bank-ports.md step 1), under cli, no DMA running: each of
 *   0x21 0x23 0x25 0x27 read (af), then <- 5A F0 10 80 FF 0F, each read back. A nibble read
 *   gives 0A 00 00 00 0F 0F. NP2kai `io/dmac.c` dmac_o21 stores the byte and has no read
 *   handler (FF); MAME has no such register. RESTORE: the as-found read written back; the
 *   upper nibble's as-found value cannot be read, so that RESTORE covers what the port reads.
 *
 * /PEGCB (closed item pegc-bank-b-bit5): 256-colour mode on (0x6A <- 01 07 21 06,
 *   as XE10L's PEGC rows), bank A 0xE0004 and bank B 0xE0006 read as found, then for 20 21 3F
 *   FF 80 01: B <- v, read B (byte and word) and A; A <- v, read A and B. Predictions: MAME
 *   `nec/pc9821.cpp` pegc_mmio_map stores `data & 0xf` and reads it back (bits 7-4 read 0);
 *   NP2kai `mem/memvga.c` memvgaio_wr8 stores the whole byte (mio1) and reads it back. The
 *   Xe10 kept bank A's bit 5 and B's bit 7 (docs/probes/KIT1-XE10-DMAROUTE.TXT:163-165).
 *   RESTORE: both banks as read, 256 colours off (6A 07 20 06), the as-found 8/16-colour bit,
 *   the 0x9A0 query 04 against its as-found answer.
 *
 * /IDEDG (todo/capture-pending/ata-execute-diagnostic.md): EXECUTE DEVICE DIAGNOSTIC (0x90).
 *   The CF's bank is the first of 0x0432 = 0, 1 whose master answers IDENTIFY DEVICE (the
 *   Xe10's is bank 00: docs/probes/XAUTO2-XE10-IDEKI.TXT); the other bank is the ATAPI drive's.
 *   Rows DG_<b><d><n><m>: b = the bank, d = A (device byte A0) or B (B0), n = nIEN (0x074C <-
 *   00 or 02), m = M (alternate status 0x074C sampled, no status read: INTRQ stays visible) or
 *   S (status 0x064E polled, the BIOS's way); IR9 masked, IF = 0; rows on the CF's bank with
 *   B0, on the ATAPI bank with A0. Three trials: t=1 first, t=2 straight after, t=3 after
 *   500 ms idle. Fields: tb (ARTIC ticks to BSY clear), nb (samples before it), ti (to slave
 *   IRR bit 1), t4 (to 0x0433 bit 0), ast/irr1/p1 at the end of the 10 ms after BSY cleared,
 *   err, sc sn, sig (cylinder high/low: EB14 is ATAPI), dh, st (status read), irr2 p2 after it.
 *   Mode I (a handler) is left out: M shows INTRQ in the IRR. Predictions: ATA-3 (EXECUTE
 *   DEVICE DIAGNOSTIC: device 0 asserts INTRQ when done, DEV is ignored, err 01 with device 1
 *   absent; https://www.pjrc.com/docs/specs/disk/ata3r6_8.html); NP2kai `cbus/ideio.c`
 *   ideio_o64e resets both drives and raises no interrupt (err 81 with device 1 absent). The
 *   Xe10's device-0 row: st=50 err=01 (docs/probes/XAUTO-XE10-IDEK.TXT:48).
 *   IR9 is masked only from the trial's first port write to its safe point (kd_safe), and no
 *   DOS write happens in between (fl_hold): the BIOS's disk path takes IR9, so a file write
 *   with IR9 masked never ends. At the safe point, after every trial and before any output:
 *   0x074C <- 00 on both banks, the CF's device 0 ready (8 s), its IDENTIFY words 54-56 against
 *   the ones read first, INITIALIZE DEVICE PARAMETERS (0x91) with the earlier heads and sectors
 *   when they differ (as XE10F's /IDEKI does), each bank's 0x064C and 0x0432 as found, any IR9
 *   request taken by an EOI-only handler, the slave IMR as found. If the geometry cannot be
 *   read back equal, the section prints a line on the screen and halts before any DOS write
 *   (a power cycle sets the geometry again). Each trial's X line is written and committed
 *   before the next diagnostic; X IDEDG GEO gives the count of 0x91 fixes. Nothing is written
 *   to a disk by the probe itself.
 *   RESTORE: 0x074C <- 00 on both banks (the BIOS's value; write-only), each bank's 0x064C and
 *   0x0432 as found, the CF's device 0 ready, any IR9 request taken by an EOI-only handler
 *   (INT 11h, restored), the slave IMR as found, OCW3 0A.
 *
 * /TFREP (closed item tf-step-rep): IF = 0, an INT 1 stub logs IP and CX of every
 *   #DB entry from the NOP after the POPF that sets TF to the instruction after the string
 *   instruction, and clears TF there (or at any IP outside that range). Rows: MOVSB3 (REP
 *   MOVSB, CX = 3), STOSB3 (REP STOSB, CX = 3), CMPSB3 (REPE CMPSB, CX = 3, the 2nd bytes
 *   differ), MOVSB0 (REP MOVSB, CX = 0). Fields n (entries), rep, end (offsets), e=ip/cx,...
 *   Predictions: the Intel486 PRM and MAME `devices/cpu/i386/i386ops.hxx:1283` ("single-step
 *   trap after each iteration, return to the string instruction"): MOVSB3/STOSB3 e = nop entry,
 *   rep/2, rep/1, end/0 (4 entries); CMPSB3 nop, rep/2, end/1; MOVSB0 nop, end/0. NP2kai
 *   `i386c/ia32/cpu.c` exec_1step runs the whole REP in one step: nop, end/0 (2 entries; an
 *   end of the time slice can split it). The z486 fork's rep_tf_step follows the PRM.
 *   RESTORE: the INT 1 vector.
 *
 * /DMAMS (todo/capture-pending/osd-machine-settings.md step 1): 0xF4 and 0x7FDB read four times
 *   each; nothing written. Every Xe10 capture: F4 = FC, 7FDB = FF
 *   (docs/probes/XE10CFG-XE10-CFG0.TXT). NP2kai `io/mouseif.c` returns 40 at 0x7FDB with port B
 *   an input; MAME `nec/pc9801.cpp` returns the DIP bit there.
 */
tc_cals2:   .asciz "W: 20 (calendar serial: TIME SET 48 and 40 bits, TIME READ, opcodes 0-E), 128 (80, as found after), IMR_S bit 7; the clock set back to T0 (+ elapsed when T0 is valid)"
tc_wio:     .asciz "W: 21 23 (05, as found after), 37 (01 03 05 00 02 04, port C bits 0-2 as found after); R: D0 20-23 0860 0870 0C60 0C22 35 (byte, word, dword)"
tc_dmabk:   .asciz "W: 21 23 25 27 (5A F0 10 80 FF 0F, the as-found read after)"
tc_pegcb:   .asciz "W: 6A (01 07 21 06 / 07 20 06, as found after), E0004 E0006 (20 21 3F FF 80 01, as read after)"
tc_idedg:   .asciz "W: 432 (bank, as found after), 64C (A0 B0, as found after), 74C (00 02, 00 after), 64E (90, EC, 91 only to restore the CF's geometry), 0A (IMR_S bit 1), 08/00 (OCW3 0A, EOI 61/67), IVT[11h] (restored)"
tc_tfrep:   .asciz "W: IVT[1] (restored); TF in FLAGS"
tc_dmams:   .asciz "R: F4 7FDB; nothing written"
nm_cals2:   .asciz "CALS2"
nm_wio:     .asciz "WIO"
nm_dmabk:   .asciz "DMABK"
nm_pegcb:   .asciz "PEGCB"
nm_idedg:   .asciz "IDEDG"
nm_tfrep:   .asciz "TFREP"
nm_dmams:   .asciz "DMAMS"

/* ================================================================ /CALS2 */
kc_tfold:   .asciz "FOLD2"
kc_kr2:     .asciz "r2"
kc_kok:     .asciz "valid"
kc_ktick:   .asciz "tick"
/* sec min hour day mon|wday year, flags (bit 0: r2; bit 1: a 40-bit set) */
kc_pat:     .byte 0x00, 0x1B, 0x12, 0x15, 0x63, 0x20, 0
            .byte 0x00, 0x1C, 0x12, 0x15, 0x63, 0x20, 0
            .byte 0x00, 0x1D, 0x12, 0x15, 0x63, 0x20, 0
            .byte 0x00, 0x1E, 0x12, 0x15, 0x63, 0x20, 0
            .byte 0x00, 0x30, 0x1B, 0x15, 0x63, 0x20, 0
            .byte 0x00, 0x30, 0x1C, 0x15, 0x63, 0x20, 0
            .byte 0x00, 0x30, 0x1D, 0x15, 0x63, 0x20, 0
            .byte 0x00, 0x30, 0x1E, 0x15, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x1B, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x1C, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x1D, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x1E, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x30, 0xB3, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x31, 0xC3, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x31, 0xD3, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x15, 0x03, 0x20, 1
            .byte 0x59, 0x59, 0x23, 0x31, 0x03, 0x20, 1
            .byte 0x59, 0x59, 0x23, 0x00, 0x63, 0x20, 1
            .byte 0x59, 0x59, 0x23, 0x32, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x33, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x34, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x35, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x36, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x37, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x38, 0x63, 0x20, 0
            .byte 0x59, 0x59, 0x23, 0x39, 0x63, 0x20, 0
            .byte 0x60, 0x30, 0x12, 0x15, 0x63, 0x20, 0
            .byte 0x65, 0x30, 0x12, 0x15, 0x63, 0x20, 0
            .byte 0x70, 0x30, 0x12, 0x15, 0x63, 0x20, 0
            .byte 0x79, 0x30, 0x12, 0x15, 0x63, 0x20, 0
            .byte 0x30, 0x45, 0x12, 0x15, 0x63, 0x20, 2
            .byte 0xEE

/* kc_set40: SI = 5 bytes: SHIFT, 40 bits LSB first, TIME SET, REGISTER HOLD (qc_set's sequence) */
kc_set40:
    push    ax
    push    bx
    push    cx
    push    si
    pushf
    cli
    mov     byte ptr [qc_wrote], 1
    mov     ah, 1
    call    qc_send
    mov     bx, 5
1:  mov     ah, byte ptr [si]
    inc     si
    mov     cx, 8
2:  shr     ah, 1
    mov     al, 0x07
    jae     3f
    mov     al, 0x27
3:  call    qc_bit
    loop    2b
    dec     bx
    jnz     1b
    mov     al, 0x07
    out     0x20, al
    call    qc_wt
    mov     ah, 2
    call    qc_send
    mov     ah, 0
    call    qc_send
    popf
    pop     si
    pop     cx
    pop     bx
    pop     ax
    ret

/* kc_fold: SI = a kc_pat row: BASE set, the row set (48 or 40 bits), r0, r1 1.1 s later, r2 */
kc_fold:
    call    mk_rearm
    push    si
    mov     si, offset kc_tfold
    mov     ax, 0x0020
    call    row_mark
    mov     si, offset qc_base
    call    qc_set
    pop     si
    test    byte ptr [si+6], 2
    jnz     1f
    call    qc_set
    jmp     2f
1:  call    kc_set40
2:  mov     di, offset qc_r0
    call    qc_read6
    mov     ecx, QC_1100MS
    call    qc_wait
    mov     di, offset qc_r1
    call    qc_read6
    test    byte ptr [si+6], 1
    jz      3f
    mov     ecx, QC_1100MS
    call    qc_wait
    mov     di, offset kc_r2
    call    qc_read6
3:  push    si
    mov     si, offset kc_tfold
    call    mk_x
    pop     bx
    push    bx
    mov     cx, 6
    test    byte ptr [bx+6], 2
    jz      4f
    mov     cx, 5
4:  mov     si, offset qc_kset
    call    mk_hexs
    mov     cx, 6
    mov     si, offset qc_kr0
    mov     bx, offset qc_r0
    call    mk_hexs
    mov     si, offset qc_kr1
    mov     bx, offset qc_r1
    call    mk_hexs
    pop     si
    test    byte ptr [si+6], 1
    jz      5f
    push    si
    mov     si, offset kc_kr2
    mov     bx, offset kc_r2
    call    mk_hexs
    pop     si
5:  test    byte ptr [si+6], 2
    jz      6f
    PS      " b40=1"
6:  jmp     out_nl

/* kc_old: /CALSET's FOLD rows (qc_pat, the E3 row expanded over qc_hrs) */
kc_old:
    mov     si, offset qc_pat
3:  cmp     byte ptr [si], 0xEE
    je      5f
    cmp     byte ptr [si+2], 0xE3
    jne     4f
    push    si
    mov     di, offset qc_hrs
31: mov     al, byte ptr [di]
    cmp     al, 0xEE
    je      32f
    push    si
    push    di
    push    cs
    pop     es
    mov     di, offset qc_hp
    mov     cx, 6
    rep     movsb
    pop     di
    mov     al, byte ptr [di]
    mov     byte ptr [qc_hp+2], al
    push    di
    mov     si, offset qc_hp
    call    qc_fold
    pop     di
    pop     si
    inc     di
    jmp     31b
32: pop     si
    add     si, 6
    jmp     3b
4:  call    qc_fold
    add     si, 6
    jmp     3b
5:  ret

sec_cals2:
    mov     si, offset nm_cals2
    .ifdef K15
    mov     al, 0                       /* kit 15 /CALS3: this frame, then its own rows */
    xchg    al, byte ptr [k8_on]
    mov     byte ptr [k8_cur], al
    test    al, al
    jz      0f
    mov     si, offset nm_cals3
0:
    .endif
    .ifdef K16
    mov     al, 0                       /* XE16P /CALH: this frame, then its own rows */
    xchg    al, byte ptr [k16_con]
    mov     byte ptr [k16_ccur], al
    test    al, al
    jz      8f
    mov     si, offset nm_calh
8:
    .endif
    mov     eax, WD_20S
    mov     bx, offset kc_exit
    call    sec_begin
    xor     al, al
    mov     byte ptr [qc_wrote], al
    mov     byte ptr [qc_armd], al
    mov     byte ptr [kc_ok], al
    mov     byte ptr [kc_tick], al
    mov     dword ptr [qc_el], 0
    call    artic_read
    mov     dword ptr [qc_last], eax
    mov     dx, 0x0128
    in      al, dx
    mov     byte ptr [qc_v128], al
    mov     si, offset qc_tt0
    mov     ax, 0x0020
    call    row_mark
    call    qc_edge
    jc      1f
    mov     byte ptr [kc_tick], 1
1:  mov     dword ptr [qc_el], 0
    mov     di, offset qc_t0
    call    qc_read6
    call    qc_valid
    jc      2f
    mov     byte ptr [kc_ok], 1
2:  mov     byte ptr [qc_armd], 1
    mov     si, offset qc_tt0
    call    mk_x
    mov     si, offset qc_kt0
    mov     bx, offset qc_t0
    mov     cx, 6
    call    mk_hexs
    PS      " p128="
    mov     al, byte ptr [qc_v128]
    call    out_x2
    mov     si, offset kc_kok
    mov     al, byte ptr [kc_ok]
    call    mk_kx
    mov     si, offset kc_ktick
    mov     al, byte ptr [kc_tick]
    call    mk_kx
    call    out_nl
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x80
    out     0x0A, al
    sti
    .ifdef K15
    cmp     byte ptr [k8_cur], 0
    jne     k8_rows
    .endif
    .ifdef K16
    cmp     byte ptr [k16_ccur], 0
    jne     k16_crows
    .endif
    call    kc_old
    mov     si, offset kc_pat
3:  cmp     byte ptr [si], 0xEE
    je      4f
    call    kc_fold
    add     si, 7
    jmp     3b
4:  call    qc_ticks
    call    qc_ops
kc_exit:
    call    sec_disarm
    cmp     byte ptr [qc_armd], 0
    je      qc_exit
    cmp     byte ptr [kc_ok], 0
    jne     qc_exit
    cmp     byte ptr [qc_wrote], 0
    je      qc_exit
    /* an invalid T0: set back as read, nothing added */
    mov     si, offset qc_t0
    call    qc_set
    mov     ah, 4                       /* TP = 64 Hz, as /CALSET's restore */
    call    qc_send
    xor     ah, ah
    call    qc_send
    mov     di, offset qc_r0
    call    qc_read6
    mov     si, offset qc_trs
    call    mk_x
    mov     cx, 6
    mov     si, offset qc_kt0
    mov     bx, offset qc_t0
    call    mk_hexs
    mov     si, offset qc_kr
    mov     bx, offset qc_r0
    call    mk_hexs
    call    out_nl
    mov     eax, dword ptr [qc_t0]
    mov     edx, dword ptr [qc_r0]
    mov     si, offset qc_nclk
    mov     cx, 0x0208
    mov     bl, 3
    call    rs_line
    mov     si, offset qc_ntp
    mov     eax, 4
    call    rs_default
    mov     byte ptr [qc_wrote], 0
    jmp     qc_exit                     /* 0x128 and the slave IMR, then END (sec_calset.inc) */

/* ================================================================ /WIO */
kw_tws:     .asciz "WS0020"
kw_td0:     .asciz "D0"
kw_t35:     .asciz "P35"
kw_wl:      .word 0x0860, 0x0870, 0x0C60, 0x0C22, 0xFFFF
kw_v37:     .byte 0x01, 0x03, 0x05, 0x00, 0x02, 0x04
kw_n21:     .asciz "DMA_BANK_21"
kw_n23:     .asciz "DMA_BANK_23"
kw_n35:     .asciz "P35_BITS_0_2"
kw_tw:      .asciz "W"

/* kw_word: DX = port -> X WIO W<port> b0 b1 w d (under cli) */
kw_word:
    push    si
    mov     si, offset kw_tw
    mov     ax, dx
    call    row_mark
    pop     si
    cli
    in      al, dx
    mov     byte ptr [kw_b], al
    inc     dx
    in      al, dx
    mov     byte ptr [kw_b+1], al
    dec     dx
    mov     eax, 0xA55AC33C
    in      ax, dx
    mov     word ptr [kw_w], ax
    mov     eax, 0xA55AC33C
    in      eax, dx
    mov     dword ptr [kw_d], eax
    sti
    mov     si, offset k_X
    call    row_start
    PS      "W"
    mov     ax, dx
    call    out_x4
    PS      " b0="
    mov     al, byte ptr [kw_b]
    call    out_x2
    PS      " b1="
    mov     al, byte ptr [kw_b+1]
    call    out_x2
    PS      " w="
    mov     ax, word ptr [kw_w]
    call    out_x4
    PS      " d="
    mov     eax, dword ptr [kw_d]
    call    out_x8
    jmp     out_nl

sec_wio:
    mov     si, offset nm_wio
    mov     eax, WD_10S
    mov     bx, offset kw_exit
    call    sec_begin
    mov     byte ptr [kw_arm], 0
    in      al, 0xD0                    /* first: the value a software reboot leaves */
    mov     byte ptr [kw_b], al
    in      al, 0xD0
    mov     byte ptr [kw_b+1], al
    mov     si, offset kw_td0
    call    mk_x
    PS      " d0="
    mov     al, byte ptr [kw_b]
    call    out_x2
    PS      " d0b="
    mov     al, byte ptr [kw_b+1]
    call    out_x2
    call    out_nl
    /* WS0020 */
    mov     si, offset kw_tws
    mov     ax, 0x0021
    call    row_mark
    cli
    in      al, 0x21
    mov     byte ptr [kw_af], al
    in      al, 0x23
    mov     byte ptr [kw_af+1], al
    mov     byte ptr [kw_arm], 1
    mov     al, 0x05
    out     0x21, al
    out     0x23, al
    in      al, 0x20
    mov     byte ptr [kw_r], al
    in      al, 0x21
    mov     byte ptr [kw_r+1], al
    in      al, 0x22
    mov     byte ptr [kw_r+2], al
    in      al, 0x23
    mov     byte ptr [kw_r+3], al
    mov     eax, 0xA55AC33C
    in      ax, 0x20
    mov     word ptr [kw_w], ax
    mov     eax, 0xA55AC33C
    in      ax, 0x22
    mov     word ptr [kw_w+2], ax
    mov     eax, 0xA55AC33C
    in      eax, 0x20
    mov     dword ptr [kw_d], eax
    mov     al, byte ptr [kw_af]
    out     0x21, al
    mov     al, byte ptr [kw_af+1]
    out     0x23, al
    mov     byte ptr [kw_arm], 0
    sti
    mov     si, offset kw_tws
    call    mk_x
    PS      " af21="
    mov     al, byte ptr [kw_af]
    call    out_x2
    PS      " af23="
    mov     al, byte ptr [kw_af+1]
    call    out_x2
    PS      " b20_23="
    mov     cx, 4
    mov     bx, offset kw_r
1:  mov     al, byte ptr [bx]
    call    out_x2
    inc     bx
    loop    1b
    PS      " w20="
    mov     ax, word ptr [kw_w]
    call    out_x4
    PS      " w22="
    mov     ax, word ptr [kw_w+2]
    call    out_x4
    PS      " d20="
    mov     eax, dword ptr [kw_d]
    call    out_x8
    call    out_nl
    mov     dx, 0x21
    mov     al, byte ptr [kw_af]
    mov     si, offset kw_n21
    call    rs_port8
    mov     dx, 0x23
    mov     al, byte ptr [kw_af+1]
    mov     si, offset kw_n23
    call    rs_port8
    /* the address-bit rows */
    mov     si, offset kw_wl
2:  mov     dx, word ptr [si]
    cmp     dx, 0xFFFF
    je      3f
    push    si
    call    kw_word
    pop     si
    add     si, 2
    jmp     2b
    /* P35 */
3:  mov     si, offset kw_t35
    mov     ax, 0x0037
    call    row_mark
    cli
    in      al, 0x35
    mov     byte ptr [kw_c35], al
    mov     byte ptr [kw_arm], 2
    xor     bx, bx
4:  mov     al, byte ptr [kw_v37 + bx]
    out     0x37, al
    in      al, 0x35
    mov     byte ptr [kw_r + bx], al
    inc     bx
    cmp     bx, 6
    jb      4b
    call    kw_put35
    sti
    mov     si, offset kw_t35
    call    mk_x
    PS      " af="
    mov     al, byte ptr [kw_c35]
    call    out_x2
    PS      " s01="
    mov     al, byte ptr [kw_r]
    call    out_x2
    PS      " s03="
    mov     al, byte ptr [kw_r+1]
    call    out_x2
    PS      " s05="
    mov     al, byte ptr [kw_r+2]
    call    out_x2
    PS      " c00="
    mov     al, byte ptr [kw_r+3]
    call    out_x2
    PS      " c02="
    mov     al, byte ptr [kw_r+4]
    call    out_x2
    PS      " c04="
    mov     al, byte ptr [kw_r+5]
    call    out_x2
    call    out_nl
    in      al, 0x35
    mov     ah, al
    and     ah, 0x07
    mov     al, byte ptr [kw_c35]
    and     al, 0x07
    mov     si, offset kw_n35
    call    mk_rs8
kw_exit:
    call    sec_disarm
    cmp     byte ptr [kw_arm], 1
    jne     1f
    cli
    mov     al, byte ptr [kw_af]
    out     0x21, al
    mov     al, byte ptr [kw_af+1]
    out     0x23, al
    sti
1:  cmp     byte ptr [kw_arm], 2
    jne     2f
    cli
    call    kw_put35
    sti
2:  call    sec_end
    ret

/* kw_put35: port C bits 0-2 back to the as-found [kw_c35] through 0x37 bit set/reset */
kw_put35:
    push    ax
    push    bx
    push    cx
    mov     bl, byte ptr [kw_c35]
    xor     cx, cx
1:  mov     al, cl
    shl     al, 1
    shr     bl, 1
    adc     al, 0
    out     0x37, al
    inc     cx
    cmp     cx, 3
    jb      1b
    mov     byte ptr [kw_arm], 0
    pop     cx
    pop     bx
    pop     ax
    ret

/* ================================================================ /DMABK */
kb_ports:   .byte 0x21, 0x23, 0x25, 0x27
kb_marks:   .byte 0x5A, 0xF0, 0x10, 0x80, 0xFF, 0x0F
kb_tag:     .asciz "BANK"
kb_n21:     .asciz "DMA_BANK_21"
kb_n23:     .asciz "DMA_BANK_23"
kb_n25:     .asciz "DMA_BANK_25"
kb_n27:     .asciz "DMA_BANK_27"
kb_names:   .word kb_n21, kb_n23, kb_n25, kb_n27

sec_dmabk:
    mov     si, offset nm_dmabk
    mov     eax, WD_10S
    mov     bx, offset kb_exit
    call    sec_begin
    mov     byte ptr [kb_arm], 0
    mov     si, offset kb_tag
    mov     ax, 0x0021
    call    row_mark
    cli
    xor     bx, bx
1:  movzx   dx, byte ptr [kb_ports + bx]
    in      al, dx
    mov     byte ptr [kb_af + bx], al
    inc     bx
    cmp     bx, 4
    jb      1b
    mov     byte ptr [kb_arm], 1
    xor     bx, bx                      /* bx = port index */
    xor     di, di                      /* di = result index */
2:  movzx   dx, byte ptr [kb_ports + bx]
    xor     si, si
3:  mov     al, byte ptr [kb_marks + si]
    out     dx, al
    out     0x5F, al
    in      al, dx
    mov     byte ptr [kb_r + di], al
    inc     di
    inc     si
    cmp     si, 6
    jb      3b
    mov     al, byte ptr [kb_af + bx]
    out     dx, al
    inc     bx
    cmp     bx, 4
    jb      2b
    mov     byte ptr [kb_arm], 0
    sti
    xor     bx, bx
4:  mov     si, offset k_X
    call    row_start
    PS      "P00"
    mov     al, byte ptr [kb_ports + bx]
    call    out_x2
    PS      " af="
    mov     al, byte ptr [kb_af + bx]
    call    out_x2
    mov     di, bx
    imul    di, di, 6
    xor     si, si
5:  call    out_sp
    mov     al, byte ptr [kb_marks + si]
    call    out_x2
    mov     al, ':'
    call    out_c
    mov     al, byte ptr [kb_r + di]
    call    out_x2
    inc     di
    inc     si
    cmp     si, 6
    jb      5b
    call    out_nl
    inc     bx
    cmp     bx, 4
    jb      4b
    xor     bx, bx
6:  movzx   dx, byte ptr [kb_ports + bx]
    mov     al, byte ptr [kb_af + bx]
    push    bx
    shl     bx, 1
    mov     si, word ptr [kb_names + bx]
    pop     bx
    call    rs_port8
    inc     bx
    cmp     bx, 4
    jb      6b
kb_exit:
    call    sec_disarm
    cmp     byte ptr [kb_arm], 0
    je      1f
    cli
    mov     al, byte ptr [kb_af]
    out     0x21, al
    mov     al, byte ptr [kb_af+1]
    out     0x23, al
    mov     al, byte ptr [kb_af+2]
    out     0x25, al
    mov     al, byte ptr [kb_af+3]
    out     0x27, al
    sti
1:  call    sec_end
    ret

/* ================================================================ /PEGCB */
kp_vals:    .byte 0x20, 0x21, 0x3F, 0xFF, 0x80, 0x01
kp_tag:     .asciz "BANKS"
kp_taf:     .asciz "AF"
kp_na:      .asciz "PEGC_BANK_A"
kp_nb:      .asciz "PEGC_BANK_B"
kp_nq04:    .asciz "Q9A0_04"

kp_on:                                  /* 256 colours on (XE10L's sequence) */
    mov     byte ptr [kp_arm], 1
    mov     al, 0x01
    out     0x6A, al
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x21
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    ret

kp_off:                                 /* 256 colours off, the as-found 8/16-colour bit */
    mov     byte ptr [kp_arm], 0
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x20
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    mov     al, byte ptr [q_save+0]
    and     al, 1
    out     0x6A, al
    ret

sec_pegcb:
    mov     si, offset nm_pegcb
    mov     eax, WD_10S
    mov     bx, offset kp_exit
    call    sec_begin
    mov     byte ptr [kp_arm], 0
    mov     si, offset kp_tag
    mov     ax, 0xFFFF
    call    row_mark
    push    es
    mov     ax, 0xE000
    mov     es, ax
    cli
    call    kp_on
    mov     al, byte ptr es:[0x0004]
    mov     byte ptr [kp_a0], al
    mov     al, byte ptr es:[0x0006]
    mov     byte ptr [kp_b0], al
    mov     eax, dword ptr es:[0x0004]
    mov     dword ptr [kp_d0], eax
    xor     bx, bx
    xor     di, di
1:  mov     al, byte ptr [kp_vals + bx]
    mov     byte ptr es:[0x0006], al
    mov     al, byte ptr es:[0x0006]
    mov     byte ptr [kp_r + di], al
    mov     ax, word ptr es:[0x0006]
    mov     word ptr [kp_r + di + 1], ax
    mov     al, byte ptr es:[0x0004]
    mov     byte ptr [kp_r + di + 3], al
    mov     al, byte ptr [kp_b0]
    mov     byte ptr es:[0x0006], al
    mov     al, byte ptr [kp_vals + bx]
    mov     byte ptr es:[0x0004], al
    mov     al, byte ptr es:[0x0004]
    mov     byte ptr [kp_r + di + 4], al
    mov     al, byte ptr es:[0x0006]
    mov     byte ptr [kp_r + di + 5], al
    mov     al, byte ptr [kp_a0]
    mov     byte ptr es:[0x0004], al
    add     di, 6
    inc     bx
    cmp     bx, 6
    jb      1b
    mov     al, byte ptr [kp_a0]
    mov     byte ptr es:[0x0004], al
    mov     al, byte ptr [kp_b0]
    mov     byte ptr es:[0x0006], al
    mov     al, byte ptr es:[0x0004]
    mov     byte ptr [kp_a1], al
    mov     al, byte ptr es:[0x0006]
    mov     byte ptr [kp_b1], al
    call    kp_off
    sti
    pop     es
    mov     si, offset kp_taf
    call    mk_x
    PS      " a="
    mov     al, byte ptr [kp_a0]
    call    out_x2
    PS      " b="
    mov     al, byte ptr [kp_b0]
    call    out_x2
    PS      " d4="
    mov     eax, dword ptr [kp_d0]
    call    out_x8
    call    out_nl
    xor     bx, bx
    xor     di, di
2:  mov     si, offset k_X
    call    row_start
    PS      "W"
    mov     al, byte ptr [kp_vals + bx]
    call    out_x2
    PS      " b_b="
    mov     al, byte ptr [kp_r + di]
    call    out_x2
    PS      " b_w="
    mov     ax, word ptr [kp_r + di + 1]
    call    out_x4
    PS      " b_a="
    mov     al, byte ptr [kp_r + di + 3]
    call    out_x2
    PS      " a_a="
    mov     al, byte ptr [kp_r + di + 4]
    call    out_x2
    PS      " a_b="
    mov     al, byte ptr [kp_r + di + 5]
    call    out_x2
    call    out_nl
    add     di, 6
    inc     bx
    cmp     bx, 6
    jb      2b
    mov     al, byte ptr [kp_a0]
    mov     ah, byte ptr [kp_a1]
    mov     si, offset kp_na
    call    mk_rs8
    mov     al, byte ptr [kp_b0]
    mov     ah, byte ptr [kp_b1]
    mov     si, offset kp_nb
    call    mk_rs8
kp_exit:
    call    sec_disarm
    cmp     byte ptr [kp_arm], 0
    je      1f
    push    es
    mov     ax, 0xE000
    mov     es, ax
    cli
    mov     al, byte ptr [kp_a0]
    mov     byte ptr es:[0x0004], al
    mov     al, byte ptr [kp_b0]
    mov     byte ptr es:[0x0006], al
    call    kp_off
    sti
    pop     es
1:  mov     al, 0x04
    call    query9a0
    mov     ah, al
    mov     al, byte ptr [q_save+0]
    mov     si, offset kp_nq04
    call    mk_rs8
    call    sec_end
    ret

/* ================================================================ /IDEDG */
    .equ KD_WIN,   614400               /* 2 s: a diagnostic's sample bound */
    .equ KD_TAIL,  T_10MS               /* sampled on after BSY clears */
kd_tid:     .asciz "ID"
kd_tgeo:    .asciz "GEO"
kd_tdg:     .asciz "DG"
kd_none:    .asciz "no_ata_bank"
kd_n74c:    .asciz "P74C_NIEN"
kd_n64c0:   .asciz "P64C_B0"
kd_n64c1:   .asciz "P64C_B1"
kd_n432:    .asciz "P432_BANK"
kd_nvec:    .asciz "IVT_11"
kd_trdy:    .asciz "cf_ready"
kd_mch:     .ascii "MS"

kd_set:                                 /* ten writes to the 0x5F wait port */
    push    ax
    push    cx
    mov     cx, 10
1:  out     0x5F, al
    loop    1b
    pop     cx
    pop     ax
    ret

kd_bank:                                /* AL = bank -> 0x0432 */
    push    dx
    mov     dx, 0x0432
    out     dx, al
    call    kd_set
    pop     dx
    ret

kd_sel:                                 /* AL = device byte -> 0x064C; AL = the status after */
    push    dx
    mov     dx, 0x064C
    out     dx, al
    call    kd_set
    call    kd_set
    mov     dx, 0x064E
    in      al, dx
    pop     dx
    ret

/* kd_wait: (status & BL) == BH, polled at 0x064E, EAX = deadline; AL = status, CF = timeout */
kd_wait:
    push    cx
    push    dx
    call    dl_start
    mov     dx, 0x064E
1:  mov     cx, 32
2:  in      al, dx
    mov     ah, al
    and     ah, bl
    cmp     ah, bh
    je      3f
    loop    2b
    call    dl_check
    jnc     1b
    stc
    jmp     4f
3:  clc
4:  pop     dx
    pop     cx
    ret

/* kd_ident: IDENTIFY DEVICE to the selected bank's master into SECBUF. CF = no ATA answer. */
kd_ident:
    push    eax
    push    bx
    push    cx
    push    dx
    push    di
    mov     al, 0xA0
    call    kd_sel
    mov     bx, 0x0080
    mov     eax, T_1S
    call    kd_wait
    jc      8f
    mov     dx, 0x064E
    mov     al, 0xEC
    out     dx, al
    call    kd_set
    mov     bx, 0x0080
    mov     eax, T_1S
    call    kd_wait
    jc      8f
    test    al, 0x01
    jnz     7f
    test    al, 0x08
    jz      7f
    mov     dx, 0x0640
    mov     di, SECBUF
    mov     cx, 256
1:  in      ax, dx
    mov     word ptr [di], ax
    add     di, 2
    loop    1b
    mov     dx, 0x064E
    in      al, dx
    test    byte ptr [SECBUF + 1], 0x80 /* word 0 bit 15: an ATAPI device */
    jnz     8f
    clc
    jmp     9f
7:  mov     dx, 0x064E
    in      al, dx
8:  stc
9:  pop     di
    pop     dx
    pop     cx
    pop     bx
    pop     eax
    ret

/* kd_isr: IR9 (INT 11h), EOI only: masks IR9, specific EOI to the slave (IR1) and master (IR7) */
kd_isr:
    push    ax
    in      al, 0x0A
    or      al, 0x02
    out     0x0A, al
    mov     al, 0x61
    out     0x08, al
    mov     al, 0x67
    out     0x00, al
    inc     byte ptr cs:[kd_ent]
    pop     ax
    iret

/* kd_drain: an IR9 request still in the slave IRR goes through kd_isr (at most 64 ticks with
 * IF = 1, IR9 and the master's IR7 unmasked), then the IMRs and the vector go back. Under cli on
 * entry and exit. AL = handler entries. */
kd_drain:
    push    bx
    push    edx
    push    ecx
    mov     byte ptr [kd_ent], 0
    call    mk_irrs
    test    al, 0x02
    jz      9f
    mov     bx, 0x11 * 4
    mov     ax, offset kd_isr
    call    mk_vset
    mov     dword ptr [kd_vsav], edx
    in      al, 0x02
    mov     cl, al
    and     al, 0x7F
    out     0x02, al
    in      al, 0x0A
    mov     ch, al
    and     al, 0xFD
    out     0x0A, al
    call    artic_read
    mov     edx, eax
    sti
1:  cmp     byte ptr [kd_ent], 0
    jne     2f
    mov     eax, edx
    call    artic_since
    cmp     eax, 64
    jb      1b
2:  cli
    mov     al, ch
    or      al, 0x02
    out     0x0A, al
    mov     al, cl
    out     0x02, al
    mov     bx, 0x11 * 4
    mov     eax, dword ptr [kd_vsav]
    call    mk_vput
9:  mov     al, byte ptr [kd_ent]
    pop     ecx
    pop     edx
    pop     bx
    ret

/* kd_trial: one diagnostic: [kd_b] bank, [kd_d] device byte, [kd_n] nIEN, [kd_m] mode, [kd_t]
 * trial number; prints its X line. */
kd_trial:
    pushad
    call    mk_rearm
    call    kd_enter
    mov     al, byte ptr [kd_b]
    call    kd_bank
    mov     al, 0xA0
    call    kd_sel
    mov     bx, 0x0080
    mov     eax, T_500MS
    call    kd_wait
    setc    byte ptr [kd_to]
    mov     al, byte ptr [kd_n]
    shl     al, 1
    mov     dx, 0x074C
    out     dx, al
    call    kd_set
    mov     al, byte ptr [kd_d]
    call    kd_sel
    .ifdef K15
    call    k9_pre
    .endif
    call    mk_irrs
    mov     byte ptr [kd_irr0], al
    mov     dx, 0x0433
    in      al, dx
    mov     byte ptr [kd_p0], al
    mov     dword ptr [kd_tb], 0xFFFFFFFF
    mov     dword ptr [kd_ti], 0xFFFFFFFF
    mov     dword ptr [kd_t4], 0xFFFFFFFF
    mov     dword ptr [kd_nb], 0
    mov     word ptr [kd_sp], 0x074C
    cmp     byte ptr [kd_m], 0
    je      1f
    mov     word ptr [kd_sp], 0x064E
1:  call    artic_read
    mov     dword ptr [kd_t0], eax
    mov     dx, 0x064E
    mov     al, 0x90
    out     dx, al
2:  mov     dx, word ptr [kd_sp]
    in      al, dx
    mov     byte ptr [kd_ast], al
    cmp     dword ptr [kd_tb], 0xFFFFFFFF
    jne     3f
    inc     dword ptr [kd_nb]
    test    al, 0x80
    jnz     3f
    mov     eax, dword ptr [kd_t0]
    call    artic_since
    mov     dword ptr [kd_tb], eax
3:  call    mk_irrs
    test    al, 0x02
    jz      4f
    cmp     dword ptr [kd_ti], 0xFFFFFFFF
    jne     4f
    mov     eax, dword ptr [kd_t0]
    call    artic_since
    mov     dword ptr [kd_ti], eax
4:  mov     dx, 0x0433
    in      al, dx
    test    al, 0x01
    jz      5f
    cmp     dword ptr [kd_t4], 0xFFFFFFFF
    jne     5f
    mov     eax, dword ptr [kd_t0]
    call    artic_since
    mov     dword ptr [kd_t4], eax
5:  mov     eax, dword ptr [kd_t0]
    call    artic_since
    mov     ebx, dword ptr [kd_tb]
    cmp     ebx, 0xFFFFFFFF
    je      6f
    add     ebx, KD_TAIL
    cmp     eax, ebx
    jae     7f
6:  cmp     eax, KD_WIN
    jb      2b
    or      byte ptr [kd_to], 2
7:  mov     dx, 0x074C
    in      al, dx
    mov     byte ptr [kd_ast], al
    call    mk_irrs
    mov     byte ptr [kd_irr1], al
    mov     dx, 0x0433
    in      al, dx
    mov     byte ptr [kd_p1], al
    mov     dx, 0x0642
    mov     di, offset kd_regs
8:  in      al, dx
    mov     byte ptr [di], al
    inc     di
    add     dx, 2
    cmp     dx, 0x064E
    jbe     8b                          /* err sc sn cl ch dh st: the status read last */
    call    mk_irrs
    mov     byte ptr [kd_irr2], al
    mov     dx, 0x0433
    in      al, dx
    mov     byte ptr [kd_p2], al
    /* device 0 again: ready, its status read (INTRQ withdrawn), any IR9 request taken */
    mov     al, 0xA0
    call    kd_sel
    mov     bx, 0x0080
    mov     eax, T_1S
    call    kd_wait
    jnc     9f
    or      byte ptr [kd_to], 4
9:  call    kd_drain
    mov     byte ptr [kd_dr], al
    call    kd_safe
    sti
    mov     si, offset k_X
    call    row_start
    mov     si, offset kd_tag
    call    out_s
    PS      " t="
    mov     al, byte ptr [kd_t]
    call    out_x2
    PS      " irr0="
    mov     al, byte ptr [kd_irr0]
    call    out_x2
    PS      " p0="
    mov     al, byte ptr [kd_p0]
    call    out_x2
    PS      " tb="
    mov     eax, dword ptr [kd_tb]
    call    out_x8
    PS      " nb="
    mov     eax, dword ptr [kd_nb]
    call    out_d
    PS      " ti="
    mov     eax, dword ptr [kd_ti]
    call    out_x8
    PS      " t4="
    mov     eax, dword ptr [kd_t4]
    call    out_x8
    PS      " ast="
    mov     al, byte ptr [kd_ast]
    call    out_x2
    PS      " irr1="
    mov     al, byte ptr [kd_irr1]
    call    out_x2
    PS      " p1="
    mov     al, byte ptr [kd_p1]
    call    out_x2
    PS      " err="
    mov     al, byte ptr [kd_regs]
    call    out_x2
    PS      " sc="
    mov     al, byte ptr [kd_regs+1]
    call    out_x2
    PS      " sn="
    mov     al, byte ptr [kd_regs+2]
    call    out_x2
    PS      " sig="
    mov     al, byte ptr [kd_regs+4]
    call    out_x2
    mov     al, byte ptr [kd_regs+3]
    call    out_x2
    PS      " dh="
    mov     al, byte ptr [kd_regs+5]
    call    out_x2
    PS      " st="
    mov     al, byte ptr [kd_regs+6]
    call    out_x2
    PS      " irr2="
    mov     al, byte ptr [kd_irr2]
    call    out_x2
    PS      " p2="
    mov     al, byte ptr [kd_p2]
    call    out_x2
    PS      " dr="
    mov     al, byte ptr [kd_dr]
    call    out_x2
    PS      " to="
    mov     al, byte ptr [kd_to]
    call    out_x2
    .ifdef K15
    call    k9_ppre
    .endif
    call    out_nl
    call    out_flush                   /* on disk before the next diagnostic */
    popad
    ret

/* kd_row: [kd_b] [kd_d] [kd_n] [kd_m]: the tag DG_<b><A|B><n><M|S>, a ROW line, three trials */
kd_row:
    mov     di, offset kd_tag
    mov     dword ptr [di], 0x5F4744    /* "DG_" */
    mov     al, byte ptr [kd_b]
    add     al, '0'
    mov     byte ptr [di+3], al
    mov     al, 'A'
    cmp     byte ptr [kd_d], 0xA0
    je      1f
    mov     al, 'B'
1:  mov     byte ptr [di+4], al
    mov     al, byte ptr [kd_n]
    add     al, '0'
    mov     byte ptr [di+5], al
    movzx   bx, byte ptr [kd_m]
    mov     al, byte ptr [kd_mch + bx]
    mov     byte ptr [di+6], al
    mov     byte ptr [di+7], 0
    .ifdef K15
    cmp     byte ptr [k9_on2], 0
    je      2f
    movzx   bx, byte ptr [k9_ph]
    mov     al, byte ptr [k9_pch + bx]
    mov     byte ptr [di+7], al
    mov     byte ptr [di+8], 0
2:
    .endif
    mov     si, offset kd_tag
    mov     ax, 0x064E
    call    row_mark
    mov     byte ptr [kd_t], 1
    call    kd_trial
    mov     byte ptr [kd_t], 2
    call    kd_trial
    call    mk_rearm
    mov     eax, T_500MS
    call    mk_wait
    mov     byte ptr [kd_t], 3
    jmp     kd_trial

/* kd_geo: IDENTIFY the CF's master (bank [kd_cf]) -> EAX:DX = words 54-56 (DX = 56). CF = none. */
kd_geo:
    push    ax
    mov     al, byte ptr [kd_cf]
    call    kd_bank
    pop     ax
    call    kd_ident
    jc      1f
    mov     eax, dword ptr [SECBUF + 54*2]
    mov     dx, word ptr [SECBUF + 56*2]
1:  ret

/* kd_enter: cli, IR9 masked, no DOS write until kd_safe (fl_hold) */
kd_enter:
    cli
    push    ax
    mov     byte ptr [fl_hold], 1
    mov     al, byte ptr [kd_imr]
    or      al, 0x02
    out     0x0A, al
    pop     ax
    ret

/* kd_safe: (cli) the state the BIOS's disk path needs, before any DOS write: nIEN 00 on both
 * banks, the CF ready, its geometry checked and put back (0x91), both banks' 0x064C and the
 * bank as found, IR9 requests drained, the slave IMR as found, OCW3 0A. A geometry that does not
 * read back equal halts the machine here (kd_halt). Returns with IF = 0, fl_hold clear. */
kd_safe:
    pushad
    mov     al, 1
    call    kd_bank
    mov     dx, 0x074C
    xor     al, al
    out     dx, al
    call    kd_set
    xor     al, al
    call    kd_bank
    mov     dx, 0x074C
    xor     al, al
    out     dx, al
    call    kd_set
    cmp     byte ptr [kd_geok], 0
    je      3f
    mov     al, byte ptr [kd_cf]
    call    kd_bank
    mov     al, 0xA0
    call    kd_sel
    mov     bx, 0x0080
    mov     eax, 2457600                /* 8 s: a diagnostic may hold device 0 busy for 6 s */
    call    kd_wait
    setc    byte ptr [kd_rto]
    mov     byte ptr [kd_fix], 0
5:  call    kd_geo
    jc      kd_halt
    mov     dword ptr [kd_g1], eax
    mov     word ptr [kd_g1+4], dx
    cmp     eax, dword ptr [kd_g0]
    jne     11f
    cmp     dx, word ptr [kd_g0+4]
    je      1f
11: cmp     byte ptr [kd_fix], 0        /* one INITIALIZE DEVICE PARAMETERS, then read again */
    jne     kd_halt
    mov     byte ptr [kd_fix], 1
    inc     byte ptr [kd_nfix]
    mov     al, byte ptr [kd_g0+4]
    mov     dx, 0x0644
    out     dx, al
    mov     al, byte ptr [kd_g0+2]
    dec     al
    and     al, 0x0F
    or      al, 0xA0
    mov     dx, 0x064C
    out     dx, al
    call    kd_set
    mov     dx, 0x064E
    mov     al, 0x91
    out     dx, al
    call    kd_set
    mov     bx, 0x0080
    mov     eax, T_1S
    call    kd_wait
    jc      kd_halt
    jmp     5b
1:  mov     al, 0xA0
    call    kd_sel
    call    kd_drain
3:  mov     al, 0
    call    kd_bank
    mov     al, byte ptr [kd_dh]
    mov     dx, 0x064C
    out     dx, al
    call    kd_set
    mov     al, 1
    call    kd_bank
    mov     al, byte ptr [kd_dh+1]
    mov     dx, 0x064C
    out     dx, al
    call    kd_set
    mov     al, byte ptr [kd_baf]
    call    kd_bank
    call    kd_drain
    mov     al, byte ptr [kd_imr]
    out     0x0A, al
    mov     al, 0x0A
    out     0x08, al
    out     0x00, al
    mov     byte ptr [fl_hold], 0
    popad
    ret

/* kd_halt: the CF's geometry is not the one DOS uses, so no file may be written (stdout may be
 * a file too): a line straight into text VRAM row 0 (A000h, attributes A200h), then the machine
 * stops. The owner's power cycle lets the BIOS set the geometry again; the kit logs the step as
 * hung and goes on. */
kd_halt:
    cli
    mov     ax, 0xA000
    mov     es, ax
    mov     si, offset kd_hmsg
    xor     di, di
1:  mov     al, byte ptr cs:[si]
    test    al, al
    jz      2f
    xor     ah, ah
    mov     word ptr es:[di], ax
    mov     word ptr es:[di + 0x2000], 0x00E1
    inc     si
    add     di, 2
    jmp     1b
2:  hlt
    jmp     2b
kd_hmsg:    .asciz "IDEDG: CF GEOMETRY NOT RESTORED - SWITCH OFF"

sec_idedg:
    mov     si, offset nm_idedg
    .ifdef K15
    mov     al, 0                       /* kit 15 /IDEDG2: this frame, then its own rows */
    xchg    al, byte ptr [k9_on]
    mov     byte ptr [k9_on2], al
    mov     byte ptr [k9_ph], 0
    test    al, al
    jz      0f
    mov     si, offset nm_idedg2
0:
    .endif
    mov     eax, WD_20S
    mov     bx, offset kd_exit
    call    sec_begin
    mov     byte ptr [kd_arm], 0
    mov     byte ptr [kd_geok], 0
    mov     byte ptr [kd_nfix], 0
    mov     si, offset kd_tid
    mov     ax, 0x0432
    call    row_mark
    cli
    in      al, 0x0A
    mov     byte ptr [kd_imr], al
    call    kd_enter
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [kd_baf], al
    mov     byte ptr [kd_arm], 1
    xor     al, al
    call    kd_bank
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [kd_dh], al
    mov     al, 1
    call    kd_bank
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [kd_dh+1], al
    mov     byte ptr [kd_cf], 0
1:  mov     al, byte ptr [kd_cf]
    call    kd_bank
    call    kd_ident
    jnc     2f
    cmp     byte ptr [kd_cf], 1
    je      3f
    mov     byte ptr [kd_cf], 1
    jmp     1b
3:  call    kd_safe
    sti
    mov     si, offset kd_none
    call    skip_line
    jmp     kd_exit
2:  mov     eax, dword ptr [SECBUF + 54*2]
    mov     dword ptr [kd_g0], eax
    mov     ax, word ptr [SECBUF + 56*2]
    mov     word ptr [kd_g0+4], ax
    mov     byte ptr [kd_geok], 1
    call    kd_safe
    sti
    mov     si, offset kd_tid
    call    mk_x
    PS      " cf_bank="
    mov     al, byte ptr [kd_cf]
    call    out_x2
    PS      " bank_af="
    mov     al, byte ptr [kd_baf]
    call    out_x2
    PS      " dh0="
    mov     al, byte ptr [kd_dh]
    call    out_x2
    PS      " dh1="
    mov     al, byte ptr [kd_dh+1]
    call    out_x2
    PS      " imr_s="
    mov     al, byte ptr [kd_imr]
    call    out_x2
    PS      " geo="
    mov     ax, word ptr [kd_g0]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [kd_g0+2]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [kd_g0+4]
    call    out_x4
    call    out_nl
    call    out_flush
    /* the rows: the CF's bank with B0, then the other bank with A0 */
    .ifdef K15
    cmp     byte ptr [k9_on2], 0
    jne     k9_rows
    .endif
    xor     cx, cx                      /* CL = bank pass, CH = nIEN, then the mode */
4:  mov     al, byte ptr [kd_cf]
    mov     byte ptr [kd_d], 0xB0
    test    cl, cl
    jz      5f
    xor     al, 1
    mov     byte ptr [kd_d], 0xA0
5:  mov     byte ptr [kd_b], al
    mov     byte ptr [kd_n], 0
6:  mov     byte ptr [kd_m], 0
7:  push    cx
    call    kd_row
    pop     cx
    inc     byte ptr [kd_m]
    cmp     byte ptr [kd_m], 2
    jb      7b
    inc     byte ptr [kd_n]
    cmp     byte ptr [kd_n], 2
    jb      6b
    inc     cl
    cmp     cl, 2
    jb      4b
kd_exit:
    call    sec_disarm
    cmp     byte ptr [kd_arm], 0
    je      kd_end
    cli
    call    kd_safe
    sti
    cmp     byte ptr [kd_geok], 0
    je      4f
    mov     si, offset kd_tgeo
    call    mk_x
    PS      " id="
    mov     ax, word ptr [kd_g0]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [kd_g0+2]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [kd_g0+4]
    call    out_x4
    PS      " now="
    mov     ax, word ptr [kd_g1]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [kd_g1+2]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [kd_g1+4]
    call    out_x4
    PS      " fix91="
    mov     al, byte ptr [kd_nfix]
    call    out_x2
    PS      " rdy_to="
    mov     al, byte ptr [kd_rto]
    call    out_x2
    call    out_nl
4:  mov     si, offset kd_n74c
    xor     eax, eax
    call    rs_default
    cli
    xor     al, al
    call    kd_bank
    mov     dx, 0x064C
    in      al, dx
    mov     ah, al
    mov     al, 1
    call    kd_bank
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [kd_dh1r], al
    mov     al, byte ptr [kd_baf]
    call    kd_bank
    sti
    mov     al, byte ptr [kd_dh]
    mov     si, offset kd_n64c0
    call    mk_rs8
    mov     al, byte ptr [kd_dh+1]
    mov     ah, byte ptr [kd_dh1r]
    mov     si, offset kd_n64c1
    call    mk_rs8
    mov     dx, 0x0432
    mov     al, byte ptr [kd_baf]
    mov     si, offset kd_n432
    call    rs_port8
    mov     dx, 0x0A
    mov     al, byte ptr [kd_imr]
    mov     si, offset mk_imrs
    call    rs_port8
    mov     si, offset mk_ocw3
    mov     eax, 0x0A
    call    rs_default
kd_end:
    call    sec_end
    ret

/* ================================================================ /TFREP */
kt_tm:      .asciz "MOVSB3"
kt_ts:      .asciz "STOSB3"
kt_tc:      .asciz "CMPSB3"
kt_t0:      .asciz "MOVSB0"
kt_nvec:    .asciz "IVT_01"
kt_cmpa:    .ascii "abc"
kt_cmpb:    .ascii "axc"

/* kt_isr: INT 1. Logs IP and CX of an entry inside [kt_lo, kt_hi] (eight at most); at kt_hi
 * or outside the range it clears TF in the stacked FLAGS. */
kt_isr:
    push    bp
    mov     bp, sp
    push    ax
    push    bx
    mov     ax, word ptr [bp+2]
    cmp     ax, word ptr cs:[kt_lo]
    jb      2f
    cmp     ax, word ptr cs:[kt_hi]
    ja      2f
    movzx   bx, byte ptr cs:[kt_n]
    cmp     bx, 8
    jae     1f
    shl     bx, 2
    mov     word ptr cs:[kt_e + bx], ax
    mov     word ptr cs:[kt_e + bx + 2], cx
1:  inc     byte ptr cs:[kt_n]
    cmp     ax, word ptr cs:[kt_hi]
    jne     3f
2:  and     word ptr [bp+6], 0xFEFF
3:  pop     bx
    pop     ax
    pop     bp
    iret

/* the cases: each sets its registers and range, sets TF by POPF, a NOP, the string
 * instruction, then returns with TF cleared by kt_isr at the instruction after it */
kt_cmovs:
    mov     si, offset kt_cmpa
    mov     di, offset kt_buf
    mov     cx, 3
    mov     word ptr [kt_lo], offset kt_m0
    mov     word ptr [kt_rep], offset kt_m1
    mov     word ptr [kt_hi], offset kt_m2
    pushf
    pop     ax
    or      ax, 0x0100
    push    ax
    popf
kt_m0:
    nop
kt_m1:
    rep     movsb
kt_m2:
    ret
kt_cstos:
    mov     al, 0x5A
    mov     di, offset kt_buf
    mov     cx, 3
    mov     word ptr [kt_lo], offset kt_s0
    mov     word ptr [kt_rep], offset kt_s1
    mov     word ptr [kt_hi], offset kt_s2
    pushf
    pop     bx
    or      bx, 0x0100
    push    bx
    popf
kt_s0:
    nop
kt_s1:
    rep     stosb
kt_s2:
    ret
kt_ccmps:
    mov     si, offset kt_cmpa
    mov     di, offset kt_cmpb
    mov     cx, 3
    mov     word ptr [kt_lo], offset kt_c0
    mov     word ptr [kt_rep], offset kt_c1
    mov     word ptr [kt_hi], offset kt_c2
    pushf
    pop     ax
    or      ax, 0x0100
    push    ax
    popf
kt_c0:
    nop
kt_c1:
    repe    cmpsb
kt_c2:
    ret
kt_czero:
    mov     si, offset kt_cmpa
    mov     di, offset kt_buf
    xor     cx, cx
    mov     word ptr [kt_lo], offset kt_z0
    mov     word ptr [kt_rep], offset kt_z1
    mov     word ptr [kt_hi], offset kt_z2
    pushf
    pop     ax
    or      ax, 0x0100
    push    ax
    popf
kt_z0:
    nop
kt_z1:
    rep     movsb
kt_z2:
    ret

/* kt_case: BX = the case, SI = the tag: a ROW line, the case under cli, the X line */
kt_case:
    push    si
    push    bx
    mov     ax, 0xFFFF
    call    row_mark
    pop     bx
    mov     byte ptr [kt_n], 0
    push    es
    push    ds
    pop     es
    cld
    cli
    call    bx
    pushf
    pop     ax
    mov     word ptr [kt_fl], ax
    mov     word ptr [kt_cx], cx
    sti
    cld
    pop     es
    pop     si
    call    mk_x
    PS      " n="
    movzx   eax, byte ptr [kt_n]
    call    out_d
    PS      " nop="
    mov     ax, word ptr [kt_lo]
    call    out_x4
    PS      " rep="
    mov     ax, word ptr [kt_rep]
    call    out_x4
    PS      " end="
    mov     ax, word ptr [kt_hi]
    call    out_x4
    PS      " cx="
    mov     ax, word ptr [kt_cx]
    call    out_x4
    PS      " tf="
    mov     ax, word ptr [kt_fl]
    shr     ax, 8
    and     al, 1
    call    out_x2
    PS      " e="
    movzx   cx, byte ptr [kt_n]
    cmp     cx, 8
    jbe     1f
    mov     cx, 8
1:  xor     bx, bx
    jcxz    3f
2:  mov     ax, word ptr [kt_e + bx]
    call    out_x4
    mov     al, '/'
    call    out_c
    mov     ax, word ptr [kt_e + bx + 2]
    call    out_x4
    add     bx, 4
    dec     cx
    jz      3f
    mov     al, ','
    call    out_c
    jmp     2b
3:  jmp     out_nl

sec_tfrep:
    mov     si, offset nm_tfrep
    mov     eax, WD_10S
    mov     bx, offset kt_exit
    call    sec_begin
    mov     byte ptr [kt_arm], 0
    cli
    mov     bx, 1 * 4
    mov     ax, offset kt_isr
    call    mk_vset
    mov     dword ptr [kt_vsav], edx
    mov     byte ptr [kt_arm], 1
    sti
    mov     bx, offset kt_cmovs
    mov     si, offset kt_tm
    call    kt_case
    mov     bx, offset kt_cstos
    mov     si, offset kt_ts
    call    kt_case
    mov     bx, offset kt_ccmps
    mov     si, offset kt_tc
    call    kt_case
    mov     bx, offset kt_czero
    mov     si, offset kt_t0
    call    kt_case
kt_exit:
    call    sec_disarm
    cmp     byte ptr [kt_arm], 0
    je      1f
    pushf
    pop     ax
    and     ax, 0xFEFF
    push    ax
    popf
    cli
    mov     bx, 1 * 4
    mov     eax, dword ptr [kt_vsav]
    call    mk_vput
    sti
    mov     eax, dword ptr [kt_vsav]
    mov     si, offset kt_nvec
    call    mk_rsv
1:  call    sec_end
    ret

/* ================================================================ /DMAMS */
km_tag:     .asciz "RD"

sec_dmams:
    mov     si, offset nm_dmams
    mov     eax, WD_10S
    mov     bx, offset km_exit
    call    sec_begin
    mov     si, offset km_tag
    mov     ax, 0x00F4
    call    row_mark
    mov     si, offset km_tag
    call    mk_x
    PS      " f4="
    mov     cx, 4
1:  in      al, 0xF4
    call    out_x2
    loop    1b
    PS      " 7fdb="
    mov     cx, 4
    mov     dx, 0x7FDB
2:  in      al, dx
    call    out_x2
    loop    2b
    call    out_nl
km_exit:
    call    sec_disarm
    call    sec_end
    ret

    VARS
    .p2align 2
kc_r2:      .space 8
kw_d:       .long 0
kw_w:       .word 0, 0
kw_b:       .byte 0, 0
kw_af:      .byte 0, 0
kw_r:       .space 8
kw_c35:     .byte 0
kw_arm:     .byte 0
kc_ok:      .byte 0
kc_tick:    .byte 0
kb_af:      .space 4
kb_r:       .space 24
kb_arm:     .byte 0
    .p2align 2
kp_d0:      .long 0
kp_r:       .space 40
kp_a0:      .byte 0
kp_b0:      .byte 0
kp_a1:      .byte 0
kp_b1:      .byte 0
kp_arm:     .byte 0
    .p2align 2
kd_t0:      .long 0
kd_tb:      .long 0
kd_ti:      .long 0
kd_t4:      .long 0
kd_nb:      .long 0
kd_vsav:    .long 0
kd_g0:      .word 0, 0, 0
kd_g1:      .word 0, 0, 0
kd_sp:      .word 0
kd_tag:     .space 10
kd_regs:    .space 8
kd_dh:      .byte 0, 0
kd_dh1r:    .byte 0
kd_b:       .byte 0
kd_d:       .byte 0
kd_n:       .byte 0
kd_m:       .byte 0
kd_t:       .byte 0
kd_to:      .byte 0
kd_irr0:    .byte 0
kd_irr1:    .byte 0
kd_irr2:    .byte 0
kd_p0:      .byte 0
kd_p1:      .byte 0
kd_p2:      .byte 0
kd_ast:     .byte 0
kd_dr:      .byte 0
kd_ent:     .byte 0
kd_cf:      .byte 0
kd_baf:     .byte 0
kd_imr:     .byte 0
kd_arm:     .byte 0
kd_geok:    .byte 0
kd_fix:     .byte 0
kd_rto:     .byte 0
kd_nfix:    .byte 0
    .p2align 2
kt_vsav:    .long 0
kt_e:       .space 32
kt_lo:      .word 0
kt_hi:      .word 0
kt_rep:     .word 0
kt_fl:      .word 0
kt_cx:      .word 0
kt_buf:     .space 8
kt_n:       .byte 0
kt_arm:     .byte 0
    ENDVARS
