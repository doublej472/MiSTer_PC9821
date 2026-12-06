/* sec_opnirq.inc - /OPNIRQ (XE10Q.COM): what drives the built-in -86 board's interrupt line
 * (base 0x188, INT5 = IRQ12, the slave 8259's IR4, INT 14h). Silent: no key-on, the ADPCM-B
 * only in memory-write mode.
 *
 * Every row is a list of steps run with IF = 0 and IR12 masked (IMR_S bit 4), except the two
 * interrupt windows. The slave IRR is the line: the 8259A latches IRR whatever the IMR (Intel
 * 8259A datasheet, "Interrupt Mask Register") and, edge-triggered, an IRR bit needs a rise and
 * falls with the line, so after BASE has dropped the line an IRR sample is the line's level
 * until an entry (K, V): after the acknowledge the IR input "can remain high without generating
 * another interrupt" (the same datasheet, "Edge and Level Triggered Modes"), so a later sample's
 * IRR bit is 0 with the line still high.
 *   BASE  open (0xA460 bit 0 set), 0x29 <- 00, 0x27 <- 30, 0x110 <- 80, 0x110 <- 1F, 1 ms.
 *   O / C the extension opened / closed (0xA460 bit 0, the other bits as found).
 *   S     a sample: the extension, the last 0x29, 0x27 and 0x110 written (0x110: the last
 *         write without bit 7), then 0x188, 0x18C (FF when closed), slave IRR, slave ISR.
 *   TS    XE10M /IRQS LAT_IRQ12's start: 0x27 <- 30, 0x24 <- FF, 0x25 <- 03, 0x27 <- 15.
 *   TF    0x188 bit 0 polled (2 ms): tf = ticks from the last 0x27 write.
 *   P     slave IRR bit 4 polled (5 ms): rise = ticks from the last 0x27 write.
 *   K     IR12 unmasked, STI, 2 ms: the handler only EOIs (LAT_IRQ12's); n0 entries, hk = the
 *         first entry's 0x188 and 0x18C.
 *   V     the same for 5 ms, the handler also resetting 0x110 <- 80 and 0x27 <- 30; n, hv.
 *         Both handlers mask IR12 after 32 entries (a storm).
 *   ADE   OPNAX /G gate_row's setup (0x110 <- 80, 0x110 <- 00, ADPCM-B reset, 0x100 <- 60,
 *         0x101 <- 02, start = stop = 0, limit FFFF) and 32 bytes 80 through 0x108, BRDY
 *         polled after each (4096 reads; bto counts the misses; EOS after the 32nd on the
 *         Xe10, XE10T-XE10-OPNA2.TXT ADB_W i=32 st=0C), then 0x100 <- 00.
 *   WT    (COLD) 0x188 polled 50 ms: wa / wb = ticks to status bit 0 / bit 1.
 * Each row runs three times (COLD once, first); after each the board is quieted (open, 0x27 <-
 * 30, 0x110 <- 80, 0x110 <- 1C, 0x29 <- 1F, the extension as found).
 *
 * The rows (tag: what it separates):
 *   COLD  the board as the boot leaves it: closed, open, after a flag reset, the timers' run,
 *         then the LAT_IRQ12 sequence closed.
 *   RN29  0x29 = 29 and 0x110 = 00 with the ADPCM-B not used in this run.
 *   T<v>  0x29 = v (00 01 02 03 08 1C 1F) written open, 0x110 = 1C, a one-count timer A:
 *         does 0x29 bit 0 gate timer A's request (YM2608-LLE fmopna_impl.c reg_irq, ymfm
 *         ymfm_opn.cpp m_irq_enable, qemu-pc98 fmopn.c irqmask: yes; NP2kai
 *         sound/opntimer.c fmport_a: no).
 *   TM1D TM1F  0x110 = 1D / 1F with 0x29 = 1F: does the flag control mask timer A (T1F is 1C).
 *   CA CB CC CD CO  0x29 written closed (dropped on the Xe10 for the sound,
 *         docs/probes/RHYEN-steps-XE10.txt Q4 "0x29 bit 7 written while closed: drop"):
 *         CA 1F open then 00 closed, CB 00 open then 1F closed, CC 00 open then closed, CD as
 *         CA reopened before the start, CO 1F open then closed; the timer started closed.
 *   SE0 SE4  timer A's flag up (0x27 <- 05), then 0x27 <- 00 / 04: does the enable bit or only
 *         the flag hold the line.
 *   SG    the flag up with 0x29 = 00, the timer stopped (0x27 <- 04), then 0x29 <- 01.
 *   SR    the flag up, stopped, then 0x110 <- 80: does the flag-control reset clear timer A.
 *   R29 R08 R1F R03  OPNAX /G's ending (0x29 = 1F, ADPCM-B 0x100 <- 01, 00, 0x110 <- 80, 00,
 *         0x29 <- v), the extension closed, one EOI-only entry (the latch a boot's ICW1 clears),
 *         then LAT_IRQ12's start and the IRR polled: the IRQS LAT_IRQ12 timeout (the core: the idle unit's
 *         BRDY holds the line through the close and no edge comes).
 *   RO29  the same with the extension left open. RM08 RM1C  0x110 = 08 / 1C instead of 00.
 *   RV08  the ending with 0x29 = 08, open, then V: one entry if a flag reset clears an idle
 *         unit's BRDY until the next transfer (ymfm ymfm_adpcm.cpp sets BRDY only at a
 *         transfer), a storm if it comes straight back.
 *   RE29 RE1F  ADE (the EOS write) instead of the reset, no flag reset after.
 *   HRE   R29 with one EOI-only entry first, then close and reopen: an IRR rise at the reopen
 *         is the close dropping the line.
 */
    .equ OQ_TR,   3
    .equ OQ_CAP,  32
    .equ OQ_NS,   8
    .equ OQ_SB,   9                     /* bytes per sample */
    .equ OQ_END,  0
    .equ OQ_O,    1
    .equ OQ_C,    2
    .equ OQ_S,    3
    .equ OQ_D,    4
    .equ OQ_TS,   5
    .equ OQ_TF,   6
    .equ OQ_P,    7
    .equ OQ_K,    8
    .equ OQ_V,    9
    .equ OQ_ADE,  10
    .equ OQ_BASE, 11
    .equ OQ_WT,   12
    .equ OQ_WB,   16                    /* reg, data: base bank */
    .equ OQ_WX,   17                    /* reg, data: extended bank */

tc_opnirq:  .asciz "W: OPNA 24 25 27 29 (00 after; 27=30, 29=1F) ext 00-05 08 0C 0D 10 (ADPCM-B reset and stopped, 10=80 then 1C after; 32 bytes of ADPCM RAM at 0), A460 bit 0, IMRs, IVT 14, OCW3"
nm_opnirq:  .asciz "OPNIRQ"
oq_irq12:   .asciz "irq12_unmasked"
oq_v14:     .asciz "VEC14"
oq_na460:   .asciz "PA460"
oq_nregs:   .asciz "OPNA_24_25_27_30_29_1F"
oq_nadb:    .asciz "OPNA_ADPCMB_RESET_110_1C"

/* ---------------------------------------------------------------- the rows */
    .macro OQB
    .byte   OQ_BASE, OQ_S
    .endm
    .macro OQT v
    OQB
    .byte   OQ_WX, 0x10, 0x1C, OQ_WB, 0x29, \v, OQ_TS, OQ_TF, OQ_S, OQ_V, OQ_S, OQ_END
    .endm
    .macro OQR v, m
    OQB
    .byte   OQ_WB, 0x29, 0x1F, OQ_WX, 0x00, 0x01, OQ_WX, 0x00, 0x00, OQ_WX, 0x10, 0x80
    .byte   OQ_WX, 0x10, \m, OQ_WB, 0x29, \v, OQ_D, OQ_S
    .endm
    .macro OQLAT
    .byte   OQ_K, OQ_S, OQ_TS, OQ_P, OQ_S, OQ_V, OQ_END
    .endm
    .macro OQSF v
    OQB
    .byte   OQ_WX, 0x10, 0x1C, OQ_WB, 0x29, \v, OQ_WB, 0x24, 0xFF, OQ_WB, 0x25, 0x03
    .byte   OQ_WB, 0x27, 0x05, OQ_TF
    .endm

oq_rows:
    .word   oqt_cold, oqo_cold, 1
    .word   oqt_rn29, oqo_rn29, OQ_TR
    .word   oqt_t00, oqo_t00, OQ_TR
    .word   oqt_t01, oqo_t01, OQ_TR
    .word   oqt_t02, oqo_t02, OQ_TR
    .word   oqt_t03, oqo_t03, OQ_TR
    .word   oqt_t08, oqo_t08, OQ_TR
    .word   oqt_t1c, oqo_t1c, OQ_TR
    .word   oqt_t1f, oqo_t1f, OQ_TR
    .word   oqt_tm1d, oqo_tm1d, OQ_TR
    .word   oqt_tm1f, oqo_tm1f, OQ_TR
    .word   oqt_ca, oqo_ca, OQ_TR
    .word   oqt_cb, oqo_cb, OQ_TR
    .word   oqt_cc, oqo_cc, OQ_TR
    .word   oqt_cd, oqo_cd, OQ_TR
    .word   oqt_co, oqo_co, OQ_TR
    .word   oqt_se0, oqo_se0, OQ_TR
    .word   oqt_se4, oqo_se4, OQ_TR
    .word   oqt_sg, oqo_sg, OQ_TR
    .word   oqt_sr, oqo_sr, OQ_TR
    .word   oqt_r29, oqo_r29, OQ_TR
    .word   oqt_r08, oqo_r08, OQ_TR
    .word   oqt_r1f, oqo_r1f, OQ_TR
    .word   oqt_r03, oqo_r03, OQ_TR
    .word   oqt_ro29, oqo_ro29, OQ_TR
    .word   oqt_rv08, oqo_rv08, OQ_TR
    .word   oqt_rm08, oqo_rm08, OQ_TR
    .word   oqt_rm1c, oqo_rm1c, OQ_TR
    .word   oqt_re29, oqo_re29, OQ_TR
    .word   oqt_re1f, oqo_re1f, OQ_TR
    .word   oqt_hre, oqo_hre, OQ_TR
    .word   0

oqt_cold:   .asciz "COLD"
oqt_rn29:   .asciz "RN29"
oqt_t00:    .asciz "T00"
oqt_t01:    .asciz "T01"
oqt_t02:    .asciz "T02"
oqt_t03:    .asciz "T03"
oqt_t08:    .asciz "T08"
oqt_t1c:    .asciz "T1C"
oqt_t1f:    .asciz "T1F"
oqt_tm1d:   .asciz "TM1D"
oqt_tm1f:   .asciz "TM1F"
oqt_ca:     .asciz "CA"
oqt_cb:     .asciz "CB"
oqt_cc:     .asciz "CC"
oqt_cd:     .asciz "CD"
oqt_co:     .asciz "CO"
oqt_se0:    .asciz "SE0"
oqt_se4:    .asciz "SE4"
oqt_sg:     .asciz "SG"
oqt_sr:     .asciz "SR"
oqt_r29:    .asciz "R29"
oqt_r08:    .asciz "R08"
oqt_r1f:    .asciz "R1F"
oqt_r03:    .asciz "R03"
oqt_ro29:   .asciz "RO29"
oqt_rv08:   .asciz "RV08"
oqt_rm08:   .asciz "RM08"
oqt_rm1c:   .asciz "RM1C"
oqt_re29:   .asciz "RE29"
oqt_re1f:   .asciz "RE1F"
oqt_hre:    .asciz "HRE"

oqo_cold:   .byte   OQ_S, OQ_O, OQ_S, OQ_WX, 0x10, 0x80, OQ_S, OQ_WT, OQ_C, OQ_D, OQ_S
            .byte   OQ_TS, OQ_P, OQ_S, OQ_K, OQ_WB, 0x27, 0x30, OQ_S, OQ_END
oqo_rn29:   OQB
            .byte   OQ_WX, 0x10, 0x80, OQ_WX, 0x10, 0x00, OQ_WB, 0x29, 0x29, OQ_D, OQ_S
            .byte   OQ_C, OQ_D, OQ_S
            OQLAT
oqo_t00:    OQT 0x00
oqo_t01:    OQT 0x01
oqo_t02:    OQT 0x02
oqo_t03:    OQT 0x03
oqo_t08:    OQT 0x08
oqo_t1c:    OQT 0x1C
oqo_t1f:    OQT 0x1F
oqo_tm1d:   OQB
            .byte   OQ_WX, 0x10, 0x1D, OQ_WB, 0x29, 0x1F, OQ_TS, OQ_TF, OQ_S, OQ_V, OQ_S, OQ_END
oqo_tm1f:   OQB
            .byte   OQ_WX, 0x10, 0x1F, OQ_WB, 0x29, 0x1F, OQ_TS, OQ_TF, OQ_S, OQ_V, OQ_S, OQ_END
oqo_ca:     OQB
            .byte   OQ_WX, 0x10, 0x1C, OQ_WB, 0x29, 0x1F, OQ_C, OQ_WB, 0x29, 0x00, OQ_D, OQ_S
            .byte   OQ_TS, OQ_TF, OQ_S, OQ_V, OQ_END
oqo_cb:     OQB
            .byte   OQ_WX, 0x10, 0x1C, OQ_WB, 0x29, 0x00, OQ_C, OQ_WB, 0x29, 0x1F, OQ_D, OQ_S
            .byte   OQ_TS, OQ_TF, OQ_S, OQ_V, OQ_END
oqo_cc:     OQB
            .byte   OQ_WX, 0x10, 0x1C, OQ_WB, 0x29, 0x00, OQ_C, OQ_D, OQ_S
            .byte   OQ_TS, OQ_TF, OQ_S, OQ_V, OQ_END
oqo_cd:     OQB
            .byte   OQ_WX, 0x10, 0x1C, OQ_WB, 0x29, 0x1F, OQ_C, OQ_WB, 0x29, 0x00, OQ_O, OQ_D
            .byte   OQ_S, OQ_TS, OQ_TF, OQ_S, OQ_V, OQ_END
oqo_co:     OQB
            .byte   OQ_WX, 0x10, 0x1C, OQ_WB, 0x29, 0x1F, OQ_C, OQ_D, OQ_S
            .byte   OQ_TS, OQ_TF, OQ_S, OQ_V, OQ_END
oqo_se0:    OQSF 0x1F
            .byte   OQ_S, OQ_WB, 0x27, 0x00, OQ_D, OQ_S, OQ_V, OQ_END
oqo_se4:    OQSF 0x1F
            .byte   OQ_S, OQ_WB, 0x27, 0x04, OQ_D, OQ_S, OQ_V, OQ_END
oqo_sg:     OQSF 0x00
            .byte   OQ_WB, 0x27, 0x04, OQ_S, OQ_WB, 0x29, 0x01, OQ_D, OQ_S, OQ_V, OQ_END
oqo_sr:     OQSF 0x1F
            .byte   OQ_WB, 0x27, 0x04, OQ_S, OQ_WX, 0x10, 0x80, OQ_D, OQ_S, OQ_V, OQ_END
oqo_r29:    OQR 0x29, 0x00
            .byte   OQ_C, OQ_D, OQ_S
            OQLAT
oqo_r08:    OQR 0x08, 0x00
            .byte   OQ_C, OQ_D, OQ_S
            OQLAT
oqo_r1f:    OQR 0x1F, 0x00
            .byte   OQ_C, OQ_D, OQ_S
            OQLAT
oqo_r03:    OQR 0x03, 0x00
            .byte   OQ_C, OQ_D, OQ_S
            OQLAT
oqo_ro29:   OQR 0x29, 0x00
            OQLAT
oqo_rv08:   OQR 0x08, 0x00
            .byte   OQ_V, OQ_S, OQ_END
oqo_rm08:   OQR 0x29, 0x08
            .byte   OQ_C, OQ_D, OQ_S
            OQLAT
oqo_rm1c:   OQR 0x29, 0x1C
            .byte   OQ_C, OQ_D, OQ_S
            OQLAT
oqo_re29:   OQB
            .byte   OQ_ADE, OQ_WB, 0x29, 0x29, OQ_WX, 0x10, 0x00, OQ_D, OQ_S
            .byte   OQ_C, OQ_D, OQ_S
            OQLAT
oqo_re1f:   OQB
            .byte   OQ_ADE, OQ_WB, 0x29, 0x1F, OQ_WX, 0x10, 0x00, OQ_D, OQ_S
            .byte   OQ_C, OQ_D, OQ_S
            OQLAT
oqo_hre:    OQR 0x29, 0x00
            .byte   OQ_K, OQ_S, OQ_C, OQ_D, OQ_S, OQ_O, OQ_D, OQ_S, OQ_V, OQ_END

/* the ADE register list (extended bank): OPNAX /G gate_row's setup, 0x110 unmasked first */
oq_adeseq:  .word   0x8010, 0x0010, 0x0100, 0x6000, 0x0201, 0x0002, 0x0003, 0x0004, 0x0005, 0xFF0C, 0xFF0D, 0

/* ---------------------------------------------------------------- the board */
oq_a460:                                /* AL -> 0xA460, the shadow follows bit 0 */
    push    dx
    mov     dx, 0xA460
    out     dx, al
    and     al, 1
    mov     byte ptr [oq_sh], al
    pop     dx
    ret
oq_open:
    mov     al, byte ptr [oq_v460]
    or      al, 1
    jmp     oq_a460
oq_close:
    mov     al, byte ptr [oq_v460]
    and     al, 0xFE
    jmp     oq_a460

/* oq_wb / oq_wx: AL = register, AH = data; the shadows of 0x29, 0x27 (base) and 0x110 (a write
 * without bit 7) follow, and a 0x27 write restarts the tf/rise clock */
oq_wb:
    push    dx
    mov     dx, 0x188
    call    mk_oput
    pop     dx
    cmp     al, 0x29
    jne     1f
    mov     byte ptr [oq_sh+1], ah
    or      byte ptr [oq_shk], 1
    ret
1:  cmp     al, 0x27
    jne     2f
    mov     byte ptr [oq_sh+2], ah
    or      byte ptr [oq_shk], 2
    push    eax
    call    artic_read
    mov     dword ptr [oq_tt], eax
    pop     eax
2:  ret
oq_wx:
    push    dx
    mov     dx, 0x18C
    call    mk_oput
    pop     dx
    cmp     al, 0x10
    jne     1f
    test    ah, 0x80
    jnz     1f
    mov     byte ptr [oq_sh+3], ah
    or      byte ptr [oq_shk], 4
1:  ret

/* oq_quiet: IF = 0. Open, 0x27 <- 30, 0x110 <- 80 then 1C, 0x29 <- 1F, closed as found */
oq_quiet:
    call    oq_open
    mov     ax, 0x3027
    call    oq_wb
    mov     ax, 0x8010
    call    oq_wx
    mov     ax, 0x1C10
    call    oq_wx
    mov     ax, 0x1F29
    call    oq_wb
    mov     al, byte ptr [oq_v460]
    jmp     oq_a460

/* oq_spin: EAX = ARTIC ticks from now; IF as the caller's; bounded by the ARTIC and a count */
oq_spin:
    push    eax
    push    ecx
    push    edx
    mov     edx, eax
    call    artic_read
    mov     dword ptr [oq_t0], eax
    mov     ecx, 0x00400000
1:  mov     eax, dword ptr [oq_t0]
    call    artic_since
    cmp     eax, edx
    jae     2f
    dec     ecx
    jnz     1b
2:  pop     edx
    pop     ecx
    pop     eax
    ret

/* oq_since: EAX = ticks since the last 0x27 write */
oq_since:
    mov     eax, dword ptr [oq_tt]
    jmp     artic_since

/* ---------------------------------------------------------------- the handler */
oq_isr:
    push    ax
    push    dx
    push    ds
    push    cs
    pop     ds
    inc     word ptr [oq_cnt]
    cmp     word ptr [oq_cnt], 1
    jne     1f
    mov     dx, 0x188
    in      al, dx
    mov     byte ptr [oq_h], al
    mov     dx, 0x18C
    in      al, dx
    mov     byte ptr [oq_h+1], al
1:  cmp     byte ptr [oq_mode], 0
    je      2f
    mov     dx, 0x18C
    mov     ax, 0x8010
    call    mk_oput
    mov     dx, 0x188
    mov     ax, 0x3027
    call    mk_oput
2:  cmp     word ptr [oq_cnt], OQ_CAP
    jb      3f
    in      al, 0x0A
    or      al, 0x10
    out     0x0A, al
3:  mov     al, 0x20
    out     0x08, al
    mov     al, 0x0B
    out     0x08, al
    in      al, 0x08
    test    al, al
    jnz     4f
    mov     al, 0x20
    out     0x00, al
4:  mov     al, 0x0A
    out     0x08, al
    pop     ds
    pop     dx
    pop     ax
    iret

/* oq_win: AL = handler mode, EAX bits 31..8 unused, ECX = ticks. IF = 0 on entry and exit;
 * IR12 and the cascade open for the window, then the IMRs as the row runs them.
 * -> AX = entries, the first entry's 0x188/0x18C in oq_h */
oq_win:
    mov     byte ptr [oq_mode], al
    mov     word ptr [oq_cnt], 0
    mov     word ptr [oq_h], 0xFFFF
    mov     al, byte ptr [imr_s_save]
    and     al, 0xEF
    out     0x0A, al
    mov     al, byte ptr [imr_m_save]
    and     al, 0x7F
    out     0x02, al
    mov     eax, ecx
    sti
    call    oq_spin
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x10
    out     0x0A, al
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    mov     ax, word ptr [oq_cnt]
    ret

/* ---------------------------------------------------------------- the steps */
oq_samp:
    movzx   bx, byte ptr [oq_ns]
    cmp     bx, OQ_NS
    jae     1f
    imul    bx, bx, OQ_SB
    add     bx, offset oq_smp
    mov     eax, dword ptr [oq_sh]
    mov     dword ptr [bx], eax
    mov     al, byte ptr [oq_shk]
    mov     byte ptr [bx+4], al
    mov     dx, 0x188
    in      al, dx
    mov     byte ptr [bx+5], al
    mov     dx, 0x18C
    in      al, dx
    mov     byte ptr [bx+6], al
    call    mk_irrs
    mov     byte ptr [bx+7], al
    mov     al, 0x0B
    out     0x08, al
    in      al, 0x08
    mov     byte ptr [bx+8], al
    mov     al, 0x0A
    out     0x08, al
    inc     byte ptr [oq_ns]
1:  ret

oq_ade:
    mov     si, offset oq_adeseq
1:  lodsw
    test    ax, ax
    jz      2f
    call    oq_wx
    jmp     1b
2:  mov     di, 32
3:  mov     ax, 0x8008
    call    oq_wx
    mov     dx, 0x18C
    mov     cx, 4096
4:  in      al, dx
    test    al, 0x08
    jnz     5f
    loop    4b
    inc     byte ptr [oq_bto]
5:  dec     di
    jnz     3b
    mov     ax, 0x0000
    jmp     oq_wx

oq_base:
    call    oq_open
    mov     ax, 0x0029
    call    oq_wb
    mov     ax, 0x3027
    call    oq_wb
    mov     ax, 0x8010
    call    oq_wx
    mov     ax, 0x1F10
    call    oq_wx
    mov     eax, T_1MS
    jmp     oq_spin

/* oq_wt: 50 ms of 0x188; wa / wb = ticks to bit 0 / bit 1 */
oq_wt:
    call    artic_read
    mov     dword ptr [oq_tt], eax
    mov     ecx, 0x00400000
1:  mov     dx, 0x188
    in      al, dx
    mov     bl, al
    call    oq_since
    test    bl, 1
    jz      2f
    cmp     dword ptr [oq_fwa], -1
    jne     2f
    mov     dword ptr [oq_fwa], eax
2:  test    bl, 2
    jz      3f
    cmp     dword ptr [oq_fwb], -1
    jne     3f
    mov     dword ptr [oq_fwb], eax
3:  cmp     eax, 50*T_1MS
    jae     4f
    dec     ecx
    jnz     1b
4:  ret

/* oq_poll: BX = 0 (0x188 bit 0, 2 ms) / 1 (slave IRR bit 4, 5 ms) -> EAX = ticks from the last
 * 0x27 write when seen, else -1 */
oq_poll:
    mov     ecx, 0x00400000
1:  test    bx, bx
    jnz     2f
    mov     dx, 0x188
    in      al, dx
    test    al, 1
    jmp     3f
2:  call    mk_irrs
    test    al, 0x10
3:  jnz     5f
    call    oq_since
    cmp     eax, 2*T_1MS
    jb      4f
    test    bx, bx
    jz      6f
    cmp     eax, 5*T_1MS
    jae     6f
4:  dec     ecx
    jnz     1b
6:  mov     eax, -1
    ret
5:  jmp     oq_since

/* oq_exec: SI = the step list; IF = 0, IR12 masked */
oq_exec:
    lodsb
    cmp     al, OQ_END
    jne     1f
    ret
1:  push    si
    cmp     al, OQ_WB
    jb      2f
    mov     bl, al
    mov     ax, word ptr [si]
    pop     si
    add     si, 2
    push    si
    cmp     bl, OQ_WB
    jne     11f
    call    oq_wb
    jmp     9f
11: call    oq_wx
    jmp     9f
2:  movzx   bx, al
    shl     bx, 1
    call    word ptr [oq_jt + bx]
9:  pop     si
    jmp     oq_exec

oq_jt:      .word   oq_ret, oq_open, oq_close, oq_samp, oq_d1, oq_ts, oq_tf, oq_p, oq_k, oq_v
            .word   oq_ade, oq_base, oq_wt
oq_ret:     ret
oq_d1:
    mov     eax, T_1MS
    jmp     oq_spin
oq_ts:
    mov     ax, 0x3027
    call    oq_wb
    mov     ax, 0xFF24
    call    oq_wb
    mov     ax, 0x0325
    call    oq_wb
    mov     ax, 0x1527
    jmp     oq_wb
oq_tf:
    xor     bx, bx
    call    oq_poll
    mov     dword ptr [oq_ftf], eax
    ret
oq_p:
    mov     bx, 1
    call    oq_poll
    mov     dword ptr [oq_frise], eax
    ret
oq_k:
    xor     al, al
    mov     ecx, 2*T_1MS
    call    oq_win
    mov     word ptr [oq_n0], ax
    mov     ax, word ptr [oq_h]
    mov     word ptr [oq_hk], ax
    ret
oq_v:
    mov     al, 1
    mov     ecx, 5*T_1MS
    call    oq_win
    mov     word ptr [oq_n], ax
    mov     ax, word ptr [oq_h]
    mov     word ptr [oq_hv], ax
    ret

/* ---------------------------------------------------------------- one row */
oq_k_s:     .asciz "s"
oq_k_tf:    .asciz "tf"
oq_k_rise:  .asciz "rise"
oq_k_n0:    .asciz "n0"
oq_k_hk:    .asciz "hk"
oq_k_n:     .asciz "n"
oq_k_hv:    .asciz "hv"
oq_k_bto:   .asciz "bto"
oq_k_wa:    .asciz "wa"
oq_k_wb:    .asciz "wb"

oq_kdm:                                 /* SI = key, EAX = ticks or -1 */
    call    mk_key
    cmp     eax, -1
    jne     out_d
    mov     al, '-'
    jmp     out_c
oq_kwm:                                 /* SI = key, AX = count or FFFF */
    movzx   eax, ax
    cmp     ax, 0xFFFF
    jne     oq_kdm
    or      eax, -1
    jmp     oq_kdm
oq_kh:                                  /* SI = key, AX = st | xs << 8, FFFF none */
    call    mk_key
    cmp     ax, 0xFFFF
    jne     1f
    mov     al, '-'
    jmp     out_c
1:  call    out_x2
    mov     al, '.'
    call    out_c
    mov     al, ah
    jmp     out_x2

/* oq_shb: AL = shadow byte, CL = its known bit, DL = known mask -> "HH" or "--" */
oq_shb:
    test    dl, cl
    jnz     out_x2
    mov     al, '-'
    call    out_c
    jmp     out_c

/* oq_row: BX = the row entry */
oq_row:
    mov     word ptr [oq_rp], bx
    mov     si, word ptr [bx]
    mov     ax, 0x0188
    call    row_mark
    mov     word ptr [oq_trial], 1
1:  call    wd_check
    or      eax, -1
    mov     dword ptr [oq_ftf], eax
    mov     dword ptr [oq_frise], eax
    mov     dword ptr [oq_fwa], eax
    mov     dword ptr [oq_fwb], eax
    mov     word ptr [oq_n0], ax
    mov     word ptr [oq_n], ax
    mov     word ptr [oq_hk], ax
    mov     word ptr [oq_hv], ax
    xor     al, al
    mov     byte ptr [oq_ns], al
    mov     byte ptr [oq_bto], al
    call    artic_read
    mov     dword ptr [oq_tt], eax
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x10
    out     0x0A, al
    mov     bx, word ptr [oq_rp]
    mov     si, word ptr [bx+2]
    call    oq_exec
    call    oq_quiet
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    sti
    /* the row */
    mov     bx, word ptr [oq_rp]
    mov     si, word ptr [bx]
    call    mk_x
    PS      " t="
    movzx   eax, word ptr [oq_trial]
    call    out_d
    mov     si, offset oq_k_s
    call    mk_key
    xor     bx, bx
2:  cmp     bl, byte ptr [oq_ns]
    jae     4f
    test    bx, bx
    jz      3f
    mov     al, ','
    call    out_c
3:  movzx   di, bl
    imul    di, di, OQ_SB
    add     di, offset oq_smp
    mov     dl, byte ptr [di+4]
    mov     al, byte ptr [di]
    add     al, '0'
    call    out_c
    mov     al, '.'
    call    out_c
    mov     al, byte ptr [di+1]
    mov     cl, 1
    call    oq_shb
    mov     al, '.'
    call    out_c
    mov     al, byte ptr [di+2]
    mov     cl, 2
    call    oq_shb
    mov     al, '.'
    call    out_c
    mov     al, byte ptr [di+3]
    mov     cl, 4
    call    oq_shb
    mov     al, ':'
    call    out_c
    mov     cx, 4
    push    bx
    lea     bx, [di+5]
5:  mov     al, byte ptr [bx]
    call    out_x2
    inc     bx
    cmp     cx, 1
    je      6f
    mov     al, '.'
    call    out_c
6:  loop    5b
    pop     bx
    inc     bx
    jmp     2b
4:  mov     si, offset oq_k_tf
    mov     eax, dword ptr [oq_ftf]
    call    oq_kdm
    mov     si, offset oq_k_rise
    mov     eax, dword ptr [oq_frise]
    call    oq_kdm
    mov     si, offset oq_k_n0
    mov     ax, word ptr [oq_n0]
    call    oq_kwm
    mov     si, offset oq_k_hk
    mov     ax, word ptr [oq_hk]
    call    oq_kh
    mov     si, offset oq_k_n
    mov     ax, word ptr [oq_n]
    call    oq_kwm
    mov     si, offset oq_k_hv
    mov     ax, word ptr [oq_hv]
    call    oq_kh
    mov     si, offset oq_k_bto
    movzx   eax, byte ptr [oq_bto]
    call    oq_kdm
    mov     si, offset oq_k_wa
    mov     eax, dword ptr [oq_fwa]
    call    oq_kdm
    mov     si, offset oq_k_wb
    mov     eax, dword ptr [oq_fwb]
    call    oq_kdm
    call    out_nl
    mov     bx, word ptr [oq_rp]
    mov     ax, word ptr [oq_trial]
    inc     ax
    mov     word ptr [oq_trial], ax
    cmp     ax, word ptr [bx+4]
    jbe     1b
    ret

/* ---------------------------------------------------------------- the section */
sec_opnirq:
    mov     si, offset nm_opnirq
    mov     eax, WD_20S
    mov     bx, offset oq_exit
    call    sec_begin
    xor     al, al
    mov     byte ptr [oq_ran], al
    mov     byte ptr [oq_hook], al
    mov     dx, 0x188
    in      al, dx
    cmp     al, 0xFF
    jne     1f
    mov     si, offset mk_absent
    call    skip_line
    jmp     oq_end
1:  call    mk_drv60
    jnc     2f
    mov     si, offset mk_tsr
    call    skip_line
    jmp     oq_end
2:  test    byte ptr [imr_s_save], 0x10
    jnz     3f
    mov     si, offset oq_irq12
    call    skip_line
    jmp     oq_end
3:  mov     dx, 0xA460
    in      al, dx
    mov     byte ptr [oq_v460], al
    and     al, 1
    mov     byte ptr [oq_sh], al
    mov     byte ptr [oq_shk], 0
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_m="
    mov     al, byte ptr [imr_m_save]
    call    out_x2
    PS      " imr_s="
    mov     al, byte ptr [imr_s_save]
    call    out_x2
    PS      " a460="
    mov     al, byte ptr [oq_v460]
    call    out_x2
    PS      " a468="
    mov     dx, 0xA468
    in      al, dx
    call    out_x2
    PS      " a46a="
    mov     dx, 0xA46A
    in      al, dx
    call    out_x2
    cli
    call    mk_irrm
    mov     ah, al
    call    mk_irrs
    sti
    PS      " irr_m="
    xchg    al, ah
    call    out_x2
    PS      " irr_s="
    mov     al, ah
    call    out_x2
    call    out_nl
    cli
    mov     bx, 0x14*4
    mov     ax, offset oq_isr
    call    mk_vset
    mov     dword ptr [oq_vold], edx
    mov     byte ptr [oq_hook], 1
    mov     byte ptr [oq_ran], 1
    sti
    mov     bx, offset oq_rows
4:  cmp     word ptr [bx], 0
    je      oq_exit
    push    bx
    call    oq_row
    pop     bx
    add     bx, 6
    jmp     4b
oq_exit:
    call    sec_disarm
    cmp     byte ptr [oq_ran], 0
    je      oq_end
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x10
    out     0x0A, al
    call    oq_open
    mov     ax, 0x0100
    call    oq_wx
    mov     ax, 0x0000
    call    oq_wx
    call    oq_quiet
    mov     ax, 0x0024
    call    oq_wb
    mov     ax, 0x0025
    call    oq_wb
    mov     al, 0x0A
    out     0x00, al
    out     0x08, al
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    cmp     byte ptr [oq_hook], 0
    je      1f
    mov     bx, 0x14*4
    mov     eax, dword ptr [oq_vold]
    call    mk_vput
    mov     byte ptr [oq_hook], 0
    sti
    mov     si, offset oq_v14
    call    mk_rsv
1:  sti
    mov     si, offset oq_nregs
    mov     eax, 0x30
    call    rs_default
    mov     si, offset oq_nadb
    mov     eax, 0x1C
    call    rs_default
    mov     dx, 0xA460
    mov     al, byte ptr [oq_v460]
    mov     si, offset oq_na460
    call    rs_port8
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
    mov     dx, 0x0A
    mov     al, byte ptr [imr_s_save]
    mov     si, offset mk_imrs
    call    rs_port8
    mov     si, offset mk_ocw3
    mov     eax, 0x0A
    call    rs_default
oq_end:
    call    sec_end
    ret

    VARS
    .p2align 2
oq_tt:      .long 0
oq_t0:      .long 0
oq_ftf:     .long 0
oq_frise:   .long 0
oq_fwa:     .long 0
oq_fwb:     .long 0
oq_vold:    .long 0
oq_sh:      .space 4                    /* ext bit, 0x29, 0x27, 0x110 */
oq_smp:     .space OQ_NS*OQ_SB
oq_rp:      .word 0
oq_trial:   .word 0
oq_cnt:     .word 0
oq_h:       .word 0
oq_n0:      .word 0
oq_n:       .word 0
oq_hk:      .word 0
oq_hv:      .word 0
oq_shk:     .byte 0
oq_ns:      .byte 0
oq_bto:     .byte 0
oq_mode:    .byte 0
oq_hook:    .byte 0
oq_ran:     .byte 0
oq_v460:    .byte 0
    ENDVARS
