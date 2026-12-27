/* sec_irace.inc - /IRACE (XE10R.COM): what the 8259A pair and the CPU do when a request goes away
 * just as the CPU is about to take it, with interrupts enabled (IF = 1). Every earlier row that
 * touched this (docs/probes/XE10T-XE10-AUDIT.TXT CASC, CASC_DEV; IRQWD.TXT) ran with IF = 0.
 * The 8259A data sheet: a request gone before the first INTA is answered as IR7 with no ISR bit
 * (the master's vector 0x0F; through the cascade the slave's 0x17).
 *
 * For one variant (family, K) the sixteen vectors 0x08-0x17 point at counting handlers, every IMR
 * bit but the line under test is set, and n trials run, each one device event (or one keyboard
 * command's bytes) against a poll loop with IF = 1. K nops sit in the loop body; the event's time
 * is asynchronous to the loop (the CF's and the keyboard's own clocks), so every phase of the loop
 * is hit and K changes the loop's period. Every handler entry is classified:
 *   own   the line's own vector, the device still requesting at entry (0x0433 bit 0 for the IDE,
 *         docs/probes/KIT1-XE10-IDE1.TXT:18 `00 10 01 12 01 50 50 00 10`; 0x43 bit 1 RxRDY for the
 *         keyboard): the handler services it (0x064E read / 0x41 read)
 *   late  the line's own vector with the request already gone (the poll took it): double handling
 *   s0f   vector 0x0F with master ISR bit 7 clear; s17 vector 0x17 with slave ISR bit 7 clear
 *   f0f / f17  the same vectors with that ISR bit set; oth  any other vector (ovec= the first)
 * and its return address is kept as an offset into the loop (ipo/ipl/ips: off:count; 127 = outside
 * the loop). Each handler EOIs only the ISR bits it reads set (specific EOI), masks everything
 * after IR_STORM entries in one trial (storm=). OCW3 is left at 0A.
 *
 * The families (tag <F>_K<k>, K = 0 1 2 4 8 16 32 64):
 *   WDS  slave IRQ9 (INT 11h), withdrawn by the poll: IDENTIFY DEVICE (0xEC) to device 0 of the
 *        boot CF's bank (0x0432 = 00, docs/probes/XUNI-XE10-IDEKI.TXT `X IDEKI ID bank=00`), then
 *        `in al,dx (0x064E); test al,80; K nops; loopnz`: the status read that sees BSY clear
 *        withdraws INTRQ (IRQWD.TXT `IRQ9 ... latch_irr=12 postack_irr=10`). Master IMR 7F,
 *        slave FD.
 *   CTS  the control: the same with the alternate status 0x074C, which withdraws nothing.
 *   MKS  the mask race, slave: the same command, the loop `out 0Ah,FD; K nops; out 0Ah,FF` until
 *        the handler has serviced the request; master IMR 7F.
 *   WDM  master IR1 (INT 09h), withdrawn by the poll: keyboard commands 0x9F (answer FA A0 80) and
 *        0x96 (answer FC) alternate (docs/probes/XAUTO2-XE10-KBDK.TXT CMD9F, CMD96), the 8251 in
 *        mode 17 (TxEN), the loop `in al,41h; and al,FF; cmp al,last; K nops; loope`: each byte is
 *        an event (ev=), seen as a change of the data port; a 0x41 read withdraws the request
 *        (IRQWD.TXT `IRQ1 ... postack_irr=01`). bad= counts bytes other than the expected answer.
 *        Master IMR FD, slave FF.
 *   CTM  the control: the loop reads 0x43 and stops at RxRDY; the request is never withdrawn.
 *   MKM  the mask race, master: the loop `out 02h,FD; K nops; out 02h,FF` until serviced.
 *   NIL_S NIL_MS NIL_M NIL_MM  nothing raised: the WDS, MKS, WDM and MKM loops (K = 0) for 100 ms.
 * After each event IF stays 1 for IR_SETTLE ticks (a late entry lands there, offset 127), with the
 * line unmasked; then left= counts a request still pending (0x0433 bit 0, RxRDY) and to= an event
 * that never came, early= an IDENTIFY whose BSY the alternate status never showed (64 reads),
 * pre= a request found pending before the trial. multi= counts trials with more entries than events.
 * Timing: tp= PIT counts over ti= loop iterations (WDS, CTS: summed over the nt= trials whose loop
 * saw no entry, the IDENTIFY's busy time; the others: a 4096-iteration pass with IF = 0 and no event).
 * The poll-only count of a WD row is ev - own - late - s0f - s17.
 *
 * Loop layouts (the offset after each instruction is the return address of an entry taken there):
 *   WDS/CTS  +0 in al,dx  +1 test al,80  +3 K x nop  +3+K loopnz  +5+K ret
 *   WDM/CTM  +0 in al,dx  +1 and al,bh  +3 cmp al,bl  +5 K x nop  +5+K loope  +7+K ret
 *   MKS/MKM  +0 mov al,bl  +2 out dx,al  +3 K x nop  +3+K mov al,bh  +5+K out dx,al
 *            +6+K cmp byte ptr [ir_rem],0  +11+K loopne  +13+K ret
 * RESTORE: the 16 vectors, both IMRs, OCW3 0A, 0x0432 and bank 0's 0x064C as found, the 8251
 * reset 3A 32 16 (NP2kai bios/bios09.c:12-14 `// keyboard reset-high`) and its bytes drained
 * (sec_kbdk.inc's restore).
 */
tc_irace:   .asciz "IVT 08-17 (counting handlers, restored) IMR_M IMR_S (one line open, restored) OCW3 0B/0A EOI 6x; 0x432=00, 0x64C=A0, 0x64E <- EC (IDENTIFY, data read and dropped), 0x64C/0x432 restored; 0x43 (17, then 3A 32 16), 0x41 <- 9F 96"
nm_irace:   .asciz "IRACE"

    .equ IR_NIDE,   512                 /* trials per IDE variant */
    .equ IR_NKBD,   160                 /* keyboard commands per variant (240 bytes) */
    .equ IR_HB,     128                 /* return-offset buckets; the last is outside the loop */
    .equ IR_STORM,  64
    .equ IR_SETTLE, 31                  /* ARTIC ticks (101 us) with IF = 1 after an event */
    .equ IR_IDETO,  6144                /* 20 ms: BSY after IDENTIFY */
    .equ IR_KBDTO,  4608                /* 15 ms per keyboard command */
    .equ IR_NILT,   30720               /* 100 ms */
    .equ IR_CHUNK,  256
    .equ IR_TIMN,   4096

ir_ks:      .byte 0, 1, 2, 4, 8, 16, 32, 64
ir_e9f:     .byte 0xFA, 0xA0, 0x80
ir_e96:     .byte 0xFC

    .macro IRL_P k
irl_p_\k:
1:  in      al, dx
    test    al, 0x80
    .rept   \k
    nop
    .endr
    loopnz  1b
    ret
irl_p_\k\()_e:
    .endm
    .macro IRL_K k
irl_k_\k:
1:  in      al, dx
    and     al, bh
    cmp     al, bl
    .rept   \k
    nop
    .endr
    loope   1b
    ret
irl_k_\k\()_e:
    .endm
    .macro IRL_M k
irl_m_\k:
1:  mov     al, bl
    out     dx, al
    .rept   \k
    nop
    .endr
    mov     al, bh
    out     dx, al
    cmp     byte ptr [ir_rem], 0
    loopne  1b
    ret
irl_m_\k\()_e:
    .endm

    .irp k, 0, 1, 2, 4, 8, 16, 32, 64
    IRL_P \k
    IRL_K \k
    IRL_M \k
    .endr

irt_p:  .word irl_p_0, irl_p_0_e, irl_p_1, irl_p_1_e, irl_p_2, irl_p_2_e, irl_p_4, irl_p_4_e
        .word irl_p_8, irl_p_8_e, irl_p_16, irl_p_16_e, irl_p_32, irl_p_32_e, irl_p_64, irl_p_64_e
irt_k:  .word irl_k_0, irl_k_0_e, irl_k_1, irl_k_1_e, irl_k_2, irl_k_2_e, irl_k_4, irl_k_4_e
        .word irl_k_8, irl_k_8_e, irl_k_16, irl_k_16_e, irl_k_32, irl_k_32_e, irl_k_64, irl_k_64_e
irt_m:  .word irl_m_0, irl_m_0_e, irl_m_1, irl_m_1_e, irl_m_2, irl_m_2_e, irl_m_4, irl_m_4_e
        .word irl_m_8, irl_m_8_e, irl_m_16, irl_m_16_e, irl_m_32, irl_m_32_e, irl_m_64, irl_m_64_e

/* family descriptors: tag, loop table, trial routine, trials, own vector, device (1 IDE, 2 kbd),
 * mode (0 withdraw, 1 control, 2 mask), timing pass (0: in-trial sums) */
    .equ IRF_TAG, 0
    .equ IRF_TAB, 2
    .equ IRF_TRI, 4
    .equ IRF_N,   6
    .equ IRF_VEC, 8
    .equ IRF_DEV, 9
    .equ IRF_MOD, 10
    .equ IRF_TIM, 11
    .equ IRF_SZ,  12
irf_tab:
    .word   ir_n_wds, irt_p, ir_ide_trial, IR_NIDE
    .byte   0x11, 1, 0, 0
    .word   ir_n_cts, irt_p, ir_ide_trial, IR_NIDE
    .byte   0x11, 1, 1, 0
    .word   ir_n_mks, irt_m, ir_ide_trial, IR_NIDE
    .byte   0x11, 1, 2, 1
    .word   ir_n_wdm, irt_k, ir_kbd_trial, IR_NKBD
    .byte   0x09, 2, 0, 1
    .word   ir_n_ctm, irt_k, ir_kbd_trial, IR_NKBD
    .byte   0x09, 2, 1, 1
    .word   ir_n_mkm, irt_m, ir_kbd_trial, IR_NKBD
    .byte   0x09, 2, 2, 1
    .word   0
irf_nil:
    .word   ir_n_nils, irt_p, ir_nil_trial, 1
    .byte   0x11, 1, 0, 0
    .word   ir_n_nilms, irt_m, ir_nil_trial, 1
    .byte   0x11, 1, 2, 0
    .word   ir_n_nilm, irt_k, ir_nil_trial, 1
    .byte   0x09, 2, 0, 0
    .word   ir_n_nilmm, irt_m, ir_nil_trial, 1
    .byte   0x09, 2, 2, 0
    .word   0

ir_n_wds:   .asciz "WDS_K"
ir_n_cts:   .asciz "CTS_K"
ir_n_mks:   .asciz "MKS_K"
ir_n_wdm:   .asciz "WDM_K"
ir_n_ctm:   .asciz "CTM_K"
ir_n_mkm:   .asciz "MKM_K"
ir_n_nils:  .asciz "NIL_S"
ir_n_nilms: .asciz "NIL_MS"
ir_n_nilm:  .asciz "NIL_M"
ir_n_nilmm: .asciz "NIL_MM"
ir_s_ide:   .asciz "ide_not_ready"
ir_s_kbd:   .asciz "kbd_no_answer"
ir_r_bank:  .asciz "P432"
ir_r_64c:   .asciz "P64C_B0"
ir_r_43:    .asciz "KBD_8251_CMD"
ir_k_ipo:   .asciz "ipo"
ir_k_ipl:   .asciz "ipl"
ir_k_ips:   .asciz "ips"

/* ---------------------------------------------------------------- the handlers */
    .pushsection .text, 1
    .p2align 1
ir_stubs:                               /* the 16 handler addresses, vectors 0x08-0x17 */
    .popsection
    .irp v, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17
    .pushsection .text, 1
    .word   9f
    .popsection
9:  push    ax
    mov     al, \v
    jmp     ir_common
    .endr

/* ir_common: AL = vector; IF = 0 (interrupt gate). Everything is preserved. */
ir_common:
    push    bx
    push    cx
    push    dx
    push    ds
    push    bp
    mov     bp, sp
    push    cs
    pop     ds
    mov     ah, al
    inc     word ptr [ir_tn]
    cmp     word ptr [ir_tn], IR_STORM
    jb      1f
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    inc     dword ptr [ir_storm]
1:  mov     al, 0x0B
    out     0x00, al
    in      al, 0x00
    mov     byte ptr [ir_im], al
    mov     al, 0x0B
    out     0x08, al
    in      al, 0x08
    mov     byte ptr [ir_is], al
    mov     bx, word ptr [bp+12]        /* the return IP: bp ds dx cx bx ax, then IP */
    sub     bx, word ptr [ir_lo]
    cmp     bx, word ptr [ir_len]
    jb      2f
    mov     bx, IR_HB-1
2:  cmp     bx, IR_HB-1
    jbe     3f
    mov     bx, IR_HB-1
3:  mov     byte ptr [ir_off], bl
    mov     byte ptr [ir_dst], 0
    cmp     ah, byte ptr [ir_vec]
    jne     ir_c_nt
    cmp     byte ptr [ir_dev], 1
    jne     4f
    mov     dx, 0x0433
    in      al, dx
    mov     byte ptr [ir_dst], al
    mov     dx, 0x064E
    in      al, dx                      /* services INTRQ */
    test    byte ptr [ir_dst], 0x01
    jmp     5f
4:
    .ifdef K15
    cmp     byte ptr [ir_dev], 3        /* kit 15: VSYNC IR2, own when the master ISR bit 2 is set */
    jne     41f
    mov     al, byte ptr [ir_im]
    mov     byte ptr [ir_dst], al
    test    al, 0x04
    jmp     5f
41:
    .endif
    .ifdef K16
    cmp     byte ptr [ir_dev], 4        /* XE16P /LATEO: the OPNA's timer A flag (0x188 bit 0) */
    jne     42f
    mov     dx, 0x0188
    in      al, dx
    mov     byte ptr [ir_dst], al
    test    al, 0x01
    jmp     5f
42:
    .endif
    .ifdef K17
    cmp     byte ptr [ir_dev], 5        /* XE17S /LATEP: the 86-PCM's FIFO flag (0xA468 bit 4) */
    jne     43f
    mov     dx, 0xA468
    in      al, dx
    mov     byte ptr [ir_dst], al
    test    al, 0x10
    jmp     5f
43:
    .endif
    in      al, 0x43
    mov     byte ptr [ir_dst], al
    test    al, 0x02
    jz      5f
    in      al, 0x41                    /* services RxRDY */
    test    byte ptr [ir_dst], 0x02
5:  pushf
    cmp     byte ptr [ir_rem], 0        /* an entry at the own vector ends a mask trial */
    je      51f
    dec     byte ptr [ir_rem]
51: popf
    jz      6f
    inc     dword ptr [ir_own]
    mov     bx, offset ir_h_own
    jmp     ir_c_hist
6:  inc     dword ptr [ir_late]
    mov     bx, offset ir_fl
    call    ir_first
    mov     bx, offset ir_h_late
    jmp     ir_c_hist
ir_c_nt:
    cmp     ah, 0x0F
    jne     1f
    test    byte ptr [ir_im], 0x80
    jnz     2f
    inc     dword ptr [ir_s0f]
    jmp     ir_c_spur
2:  inc     dword ptr [ir_f0f]
    jmp     ir_eoi
1:  cmp     ah, 0x17
    jne     3f
    test    byte ptr [ir_is], 0x80
    jnz     4f
    inc     dword ptr [ir_s17]
    jmp     ir_c_spur
4:  inc     dword ptr [ir_f17]
    jmp     ir_eoi
3:  inc     dword ptr [ir_oth]
    cmp     byte ptr [ir_ovec], 0
    jne     ir_eoi
    mov     byte ptr [ir_ovec], ah
    jmp     ir_eoi
ir_c_spur:
    mov     bx, offset ir_fs
    call    ir_first
    mov     bx, offset ir_h_spur
ir_c_hist:
    movzx   cx, byte ptr [ir_off]
    shl     cx, 1
    add     bx, cx
    inc     word ptr [bx]
ir_eoi:
    mov     bl, ah
    and     bl, 7
    mov     cl, bl
    mov     al, 1
    shl     al, cl
    cmp     ah, 0x10
    jb      2f
    test    byte ptr [ir_is], al
    jz      1f
    mov     al, 0x60
    or      al, bl
    out     0x08, al
1:  test    byte ptr [ir_im], 0x80
    jz      3f
    mov     al, 0x67
    out     0x00, al
    jmp     3f
2:  test    byte ptr [ir_im], al
    jz      3f
    mov     al, 0x60
    or      al, bl
    out     0x00, al
3:  pop     bp
    pop     ds
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    iret

/* ir_first: BX = a 6-byte record (set, vector, offset, ISR_M, ISR_S, device status): kept once */
ir_first:
    cmp     byte ptr [bx], 0
    jne     1f
    mov     byte ptr [bx], 1
    mov     byte ptr [bx+1], ah
    mov     al, byte ptr [ir_off]
    mov     byte ptr [bx+2], al
    mov     al, byte ptr [ir_im]
    mov     byte ptr [bx+3], al
    mov     al, byte ptr [ir_is]
    mov     byte ptr [bx+4], al
    mov     al, byte ptr [ir_dst]
    mov     byte ptr [bx+5], al
1:  ret

/* ---------------------------------------------------------------- hooking */
ir_hook:                                /* IF = 0 on return; every IMR bit set */
    cli
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    push    es
    xor     ax, ax
    mov     es, ax
    xor     bx, bx
1:  mov     ax, word ptr [ir_stubs + bx]
    mov     di, bx
    shl     di, 1
    mov     word ptr es:[0x20 + di], ax
    mov     word ptr es:[0x22 + di], cs
    add     bx, 2
    cmp     bx, 32
    jb      1b
    pop     es
    mov     byte ptr [ir_hooked], 1
    ret

ir_unhook:                              /* the vectors and IMRs as found, OCW3 0A; IF = 1 */
    cli
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    cmp     byte ptr [ir_hooked], 0
    je      2f
    push    es
    xor     ax, ax
    mov     es, ax
    xor     bx, bx
1:  mov     eax, dword ptr [ir_vsave + bx]
    mov     dword ptr es:[0x20 + bx], eax
    add     bx, 4
    cmp     bx, 64
    jb      1b
    pop     es
    mov     byte ptr [ir_hooked], 0
2:  mov     al, 0x0A
    out     0x00, al
    out     0x08, al
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    sti
    ret

/* ---------------------------------------------------------------- devices */
ir_settle:                              /* ten writes to the 0x5F wait port */
    push    cx
    mov     cx, 10
1:  out     0x5F, al
    loop    1b
    pop     cx
    ret

/* ir_ide_sel: bank 0, device 0, BSY clear (bounded); AL = the alternate status; CF = not ready */
ir_ide_sel:
    push    cx
    push    dx
    mov     dx, 0x0432
    xor     al, al
    out     dx, al
    call    ir_settle
    mov     dx, 0x064C
    mov     al, 0xA0
    out     dx, al
    call    ir_settle
    mov     dx, 0x074C
    mov     cx, 0xFFFF
1:  in      al, dx
    test    al, 0x80
    jz      2f
    loop    1b
    pop     dx
    pop     cx
    stc
    ret
2:  pop     dx
    pop     cx
    clc
    ret

/* ir_ide_end: IF = 0. INTRQ cleared, a DRQ block read and dropped (bounded), BSY waited (bounded) */
ir_ide_end:
    push    cx
    push    dx
    push    di
    mov     dx, 0x074C
    mov     cx, 0xFFFF
1:  in      al, dx
    test    al, 0x80
    jz      2f
    loop    1b
2:  mov     dx, 0x064E
    in      al, dx
    test    al, 0x08
    jz      4f
    mov     dx, 0x0640
    mov     cx, 256
    mov     di, SECBUF
3:  in      ax, dx
    mov     word ptr [di], ax
    add     di, 2
    loop    3b
    mov     dx, 0x064E
    in      al, dx
4:  pop     di
    pop     dx
    pop     cx
    ret

ir_ide_restore:                         /* bank 0's 0x064C and 0x0432 as found */
    push    dx
    mov     dx, 0x0432
    xor     al, al
    out     dx, al
    call    ir_settle
    mov     dx, 0x064C
    mov     al, byte ptr [ir_64c]
    out     dx, al
    call    ir_settle
    mov     dx, 0x0432
    mov     al, byte ptr [ir_bank]
    out     dx, al
    call    ir_settle
    pop     dx
    ret

ir_kdrain:                              /* IF = 0: 0x41 read while RxRDY, at most 16; AL = count */
    push    cx
    xor     cx, cx
1:  in      al, 0x43
    test    al, 0x02
    jz      2f
    in      al, 0x41
    inc     cx
    cmp     cx, 16
    jb      1b
2:  mov     al, cl
    pop     cx
    ret

/* ir_kcmd: AL = command -> 0x41 once TxRDY (bounded); IF unchanged */
ir_kcmd:
    push    cx
    push    ax
    mov     cx, 0xFFFF
1:  in      al, 0x43
    test    al, 0x01
    jnz     2f
    loop    1b
2:  pop     ax
    out     0x41, al
    pop     cx
    ret

/* ir_kprime: IF = 0, IR1 masked: 0x96, its byte read by polling (bounded 15 ms) into ir_last;
 * CF = no byte came */
ir_kprime:
    call    ir_kdrain
    mov     al, 0x96
    call    ir_kcmd
    mov     eax, IR_KBDTO
    call    dl_start
1:  in      al, 0x43
    test    al, 0x02
    jnz     2f
    call    dl_check
    jnc     1b
    stc
    ret
2:  in      al, 0x41
    mov     byte ptr [ir_last], al
    clc
    ret

/* ir_wait: EAX = ticks, IF = 1 throughout (the watchdog runs) */
ir_wait:
    sti
    jmp     mk_wait

/* ---------------------------------------------------------------- the trials */
/* ir_ide_trial: one IDENTIFY against the family's loop ([ir_mode] 0 0x064E poll, 1 0x074C poll,
 * 2 slave IMR toggle). IF = 0 on entry and exit. */
ir_ide_trial:
    cli
    mov     al, 0xFF
    out     0x0A, al
    mov     al, 0x7F
    out     0x02, al
    call    ir_ide_sel
    jnc     1f
    inc     dword ptr [ir_to]
    ret
1:  mov     dx, 0x064E
    in      al, dx                      /* any INTRQ left is withdrawn */
    call    mk_irrs
    test    al, 0x02
    jz      2f
    inc     dword ptr [ir_pre]
2:  mov     word ptr [ir_tn], 0
    mov     byte ptr [ir_rem], 1
    mov     al, 0xFD
    cmp     byte ptr [ir_mode], 2
    jne     3f
    mov     al, 0xFF
3:  out     0x0A, al
    call    pit_read
    mov     word ptr [ir_p0], ax
    mov     dx, 0x064E
    mov     al, 0xEC
    out     dx, al
    mov     dx, 0x074C                  /* BSY seen on the alternate status (no withdraw) */
    mov     cx, 64
41: in      al, dx
    test    al, 0x80
    loopz   41b
    jnz     42f
    inc     dword ptr [ir_early]
42: mov     dx, 0x064E
    cmp     byte ptr [ir_mode], 1
    jne     4f
    mov     dx, 0x074C
4:  cmp     byte ptr [ir_mode], 2
    jne     5f
    mov     dx, 0x000A
    mov     bx, 0xFFFD
5:  mov     cx, 0xFFFF
    sti
    call    word ptr [ir_fn]
    mov     ax, word ptr [ir_tn]
    mov     word ptr [ir_tnl], ax
    mov     word ptr [ir_cx], cx
    call    pit_read
    mov     word ptr [ir_p1], ax
    cmp     byte ptr [ir_mode], 2
    jne     6f
    mov     al, 0xFD                    /* the settle with the line open */
    out     0x0A, al
6:  mov     eax, IR_SETTLE
    call    ir_wait
    cli
    mov     dx, 0x0433
    in      al, dx
    test    al, 0x01
    jz      7f
    inc     dword ptr [ir_left]
7:  call    ir_ide_end
    mov     al, 0xFF
    out     0x0A, al
    /* the event: BSY seen clear (modes 0, 1) or the request serviced (mode 2) */
    cmp     byte ptr [ir_mode], 2
    jne     8f
    cmp     byte ptr [ir_rem], 0
    jne     9f
    jmp     10f
8:  cmp     word ptr [ir_cx], 0
    je      9f
    cmp     word ptr [ir_tnl], 0
    jne     10f
    movzx   eax, word ptr [ir_p0]
    movzx   edx, word ptr [ir_p1]
    call    pit_sub
    add     dword ptr [ir_tp], eax
    mov     eax, 0xFFFF
    movzx   edx, word ptr [ir_cx]
    sub     eax, edx
    add     dword ptr [ir_ti], eax
    inc     dword ptr [ir_nt]
    jmp     10f
9:  inc     dword ptr [ir_to]
    jmp     11f
10: inc     dword ptr [ir_ev]
11: cmp     word ptr [ir_tn], 1
    jbe     12f
    inc     dword ptr [ir_multi]
12: ret

/* ir_kbd_trial: one keyboard command (0x9F on even trials, 0x96 on odd) against the family's
 * loop ([ir_mode] 0 0x41 poll, 1 0x43 RxRDY poll, 2 master IMR toggle). IF = 0 on entry/exit. */
ir_kbd_trial:
    cli
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    call    ir_kdrain
    test    al, al
    jz      1f
    inc     dword ptr [ir_pre]
    in      al, 0x41
    mov     byte ptr [ir_last], al
1:  mov     si, offset ir_e9f
    mov     al, 0x9F
    mov     ah, 3
    test    word ptr [ir_i], 1
    jz      2f
    mov     si, offset ir_e96
    mov     al, 0x96
    mov     ah, 1
2:  mov     word ptr [ir_exp], si
    mov     byte ptr [ir_nexp], ah
    mov     byte ptr [ir_rem], ah
    mov     byte ptr [ir_evt], 0
    mov     word ptr [ir_tn], 0
    push    ax
    mov     al, 0xFD
    cmp     byte ptr [ir_mode], 2
    jne     3f
    mov     al, 0xFF
3:  out     0x02, al
    pop     ax
    call    ir_kcmd
    mov     eax, IR_KBDTO
    call    dl_start
    sti
ir_kt_loop:
    mov     cx, IR_CHUNK
    cmp     byte ptr [ir_mode], 0
    jne     2f
    mov     dx, 0x0041
    mov     bh, 0xFF
    mov     bl, byte ptr [ir_last]
    call    word ptr [ir_fn]
    cmp     al, bl
    je      5f
    mov     byte ptr [ir_last], al
    movzx   bx, byte ptr [ir_evt]
    cmp     bl, byte ptr [ir_nexp]
    jae     1f
    add     bx, word ptr [ir_exp]
    cmp     al, byte ptr [bx]
    je      11f
1:  inc     dword ptr [ir_bad]
11: inc     byte ptr [ir_evt]
    mov     al, byte ptr [ir_evt]
    cmp     al, byte ptr [ir_nexp]
    jae     ir_kt_done
    jmp     5f
2:  cmp     byte ptr [ir_mode], 1
    jne     3f
    mov     dx, 0x0043
    mov     bx, 0x0200
    jmp     4f
3:  mov     dx, 0x0002
    mov     bx, 0xFFFD
4:  call    word ptr [ir_fn]
    cmp     byte ptr [ir_rem], 0
    je      ir_kt_done
5:  call    dl_check
    jnc     ir_kt_loop
    inc     dword ptr [ir_to]
ir_kt_done:
    cmp     byte ptr [ir_mode], 2
    jne     1f
    mov     al, 0xFD
    out     0x02, al
1:  mov     eax, IR_SETTLE
    call    ir_wait
    cli
    in      al, 0x43
    test    al, 0x02
    jz      2f
    inc     dword ptr [ir_left]
    in      al, 0x41
    mov     byte ptr [ir_last], al
2:  mov     al, 0xFF
    out     0x02, al
    movzx   eax, byte ptr [ir_evt]
    cmp     byte ptr [ir_mode], 0
    je      3f
    movzx   eax, byte ptr [ir_nexp]
    movzx   edx, byte ptr [ir_rem]
    sub     eax, edx
3:  add     dword ptr [ir_ev], eax
    movzx   ax, byte ptr [ir_nexp]
    cmp     word ptr [ir_tn], ax
    jbe     4f
    inc     dword ptr [ir_multi]
4:  ret

/* ir_nil_trial: the family's loop (K = 0) for 100 ms with nothing raised, the line open */
ir_nil_trial:
    cli
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    mov     byte ptr [ir_rem], 1
    mov     word ptr [ir_tn], 0
    cmp     byte ptr [ir_dev], 1
    jne     1f
    call    ir_ide_sel
    mov     dx, 0x064E
    in      al, dx
    mov     al, 0x7F
    out     0x02, al
    mov     al, 0xFD
    out     0x0A, al
    jmp     2f
1:  call    ir_kdrain
    in      al, 0x41
    mov     byte ptr [ir_last], al
    mov     al, 0xFD
    out     0x02, al
2:  mov     eax, IR_NILT
    call    dl_start
    sti
3:  mov     cx, IR_CHUNK
    cmp     byte ptr [ir_mode], 2
    je      5f
    cmp     byte ptr [ir_dev], 1
    jne     4f
    mov     dx, 0x064E
    jmp     6f
4:  mov     dx, 0x0041
    mov     bh, 0xFF
    mov     bl, byte ptr [ir_last]
    call    word ptr [ir_fn]
    cmp     al, bl
    je      7f
    mov     byte ptr [ir_last], al
    inc     dword ptr [ir_ev]
    jmp     7f
5:  mov     bx, 0xFFFD
    mov     dx, 0x000A
    cmp     byte ptr [ir_dev], 1
    je      6f
    mov     dx, 0x0002
6:  call    word ptr [ir_fn]
7:  call    dl_check
    jnc     3b
    cli
    cmp     byte ptr [ir_dev], 1
    jne     8f
    call    ir_ide_end
8:  mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    ret

/* ir_timing: a 4096-iteration pass of [ir_fn] with IF = 0 and no event -> ir_tp, ir_ti */
ir_timing:
    cli
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    mov     byte ptr [ir_rem], 1
    cmp     byte ptr [ir_mode], 2
    jne     1f
    mov     dx, 0x000A
    cmp     byte ptr [ir_dev], 1
    je      2f
    mov     dx, 0x0002
2:  mov     bx, 0xFFFF
    jmp     4f
1:  mov     dx, 0x0041
    mov     bh, 0xFF
    cmp     byte ptr [ir_mode], 0
    je      3f
    mov     dx, 0x0043
    mov     bx, 0x0200
    jmp     4f
3:  in      al, dx
    mov     bl, al
4:  push    bx
    push    dx
    call    pit_read
    mov     word ptr [ir_p0], ax
    pop     dx
    pop     bx
    mov     cx, IR_TIMN
    call    word ptr [ir_fn]
    mov     word ptr [ir_cx], cx
    call    pit_read
    movzx   edx, ax
    movzx   eax, word ptr [ir_p0]
    call    pit_sub
    mov     dword ptr [ir_tp], eax
    mov     eax, IR_TIMN
    movzx   edx, word ptr [ir_cx]
    sub     eax, edx
    mov     dword ptr [ir_ti], eax
    mov     dword ptr [ir_nt], 0
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    ret

/* ---------------------------------------------------------------- one variant */
/* ir_variant: BX = family descriptor, AL = K index -> one X row */
ir_variant:
    mov     word ptr [ir_fd], bx
    movzx   si, al
    mov     al, byte ptr [ir_ks + si]
    mov     byte ptr [ir_k], al
    .ifdef K17
    call    k17_kset                    /* XE17S: K from a word table (sec_k17s.inc) */
    .endif
    shl     si, 2
    add     si, word ptr [bx+IRF_TAB]
    mov     ax, word ptr [si]
    mov     word ptr [ir_fn], ax
    mov     word ptr [ir_lo], ax
    mov     cx, word ptr [si+2]
    sub     cx, ax
    mov     word ptr [ir_len], cx
    mov     al, byte ptr [bx+IRF_VEC]
    mov     byte ptr [ir_vec], al
    mov     al, byte ptr [bx+IRF_DEV]
    mov     byte ptr [ir_dev], al
    mov     al, byte ptr [bx+IRF_MOD]
    mov     byte ptr [ir_mode], al
    /* the counters */
    mov     di, offset ir_z0
    mov     cx, offset ir_z1
    sub     cx, di
    xor     al, al
    rep     stosb
    mov     si, word ptr [bx+IRF_TAG]
    mov     ax, 0x064E
    cmp     byte ptr [ir_dev], 1
    je      1f
    mov     ax, 0x0041
1:  call    row_mark
    call    mk_rearm
    cmp     byte ptr [bx+IRF_TIM], 0
    je      2f
    call    ir_timing
2:  mov     bx, word ptr [ir_fd]
    cmp     byte ptr [ir_dev], 2
    jne     3f
    cmp     word ptr [bx+IRF_TRI], offset ir_kbd_trial
    jne     3f
    cli
    call    ir_kprime
    jnc     3f
    mov     byte ptr [ir_kdead], 1
3:  call    ir_hook
    mov     word ptr [ir_i], 0
4:  mov     bx, word ptr [ir_fd]
    mov     ax, word ptr [ir_i]
    cmp     ax, word ptr [bx+IRF_N]
    jae     5f
    call    word ptr [bx+IRF_TRI]
    inc     word ptr [ir_i]
    jmp     4b
5:  call    ir_unhook
    cmp     byte ptr [ir_dev], 1
    jne     6f
    call    ir_ide_restore
6:  call    ir_row
    ret

ir_kd:                                  /* SI = key, EAX -> " key=<dec>" */
    jmp     out_kd

/* ir_hist: SI = key, BX = buckets -> " key=off:n,off:n" or "-" */
ir_hist:
    call    mk_key
    xor     cx, cx
    xor     dx, dx
1:  mov     ax, word ptr [bx]
    test    ax, ax
    jz      3f
    test    dx, dx
    jz      2f
    mov     al, ','
    call    out_c
2:  mov     dx, 1
    movzx   eax, cx
    call    out_d
    mov     al, ':'
    call    out_c
    movzx   eax, word ptr [bx]
    call    out_d
3:  add     bx, 2
    inc     cx
    cmp     cx, IR_HB
    jb      1b
    test    dx, dx
    jnz     4f
    mov     al, '-'
    call    out_c
4:  ret

/* ir_rec: SI = key, BX = a 6-byte record -> " key=VV.OO.MM.SS.DD" (OO decimal) or "-" */
ir_rec:
    call    mk_key
    cmp     byte ptr [bx], 0
    jne     1f
    mov     al, '-'
    jmp     out_c
1:  mov     al, byte ptr [bx+1]
    call    out_x2
    mov     al, '.'
    call    out_c
    movzx   eax, byte ptr [bx+2]
    call    out_d
    mov     al, '.'
    call    out_c
    mov     al, byte ptr [bx+3]
    call    out_x2
    mov     al, '.'
    call    out_c
    mov     al, byte ptr [bx+4]
    call    out_x2
    mov     al, '.'
    call    out_c
    mov     al, byte ptr [bx+5]
    jmp     out_x2

    .macro IRKD key, var
    mov     si, offset 901f
    mov     eax, dword ptr [\var]
    call    ir_kd
    .pushsection .text, 1
901: .asciz "\key"
    .popsection
    .endm

ir_row:
    mov     bx, word ptr [ir_fd]
    mov     si, word ptr [bx+IRF_TAG]
    call    mk_x
    mov     bx, word ptr [ir_fd]
    cmp     word ptr [bx+IRF_TRI], offset ir_nil_trial
    je      1f
    .ifdef K17
    movzx   eax, word ptr [k17_kcur]
    .else
    movzx   eax, byte ptr [ir_k]
    .endif
    call    out_d
1:  mov     si, offset 902f
    movzx   eax, word ptr [bx+IRF_N]
    call    ir_kd
    .pushsection .text, 1
902: .asciz "n"
    .popsection
    IRKD    ev, ir_ev
    IRKD    own, ir_own
    IRKD    late, ir_late
    IRKD    s0f, ir_s0f
    IRKD    s17, ir_s17
    IRKD    f0f, ir_f0f
    IRKD    f17, ir_f17
    IRKD    oth, ir_oth
    IRKD    multi, ir_multi
    IRKD    to, ir_to
    IRKD    left, ir_left
    IRKD    pre, ir_pre
    IRKD    bad, ir_bad
    IRKD    early, ir_early
    IRKD    storm, ir_storm
    IRKD    tp, ir_tp
    IRKD    ti, ir_ti
    IRKD    nt, ir_nt
    .ifdef K16
    IRKD    hi, ir_hi
    .endif
    mov     si, offset 903f
    mov     al, byte ptr [ir_ovec]
    call    mk_kx
    .pushsection .text, 1
903: .asciz "ovec"
    .popsection
    mov     si, offset 904f
    movzx   eax, byte ptr [ir_kdead]
    call    ir_kd
    .pushsection .text, 1
904: .asciz "kdead"
    .popsection
    mov     si, offset 905f
    mov     bx, offset ir_fl
    call    ir_rec
    mov     si, offset 906f
    mov     bx, offset ir_fs
    call    ir_rec
    .pushsection .text, 1
905: .asciz "fl"
906: .asciz "fs"
    .popsection
    mov     si, offset ir_k_ipo
    mov     bx, offset ir_h_own
    call    ir_hist
    mov     si, offset ir_k_ipl
    mov     bx, offset ir_h_late
    call    ir_hist
    mov     si, offset ir_k_ips
    mov     bx, offset ir_h_spur
    call    ir_hist
    jmp     out_nl

/* ---------------------------------------------------------------- the section */
sec_irace:
    mov     si, offset nm_irace
    mov     eax, WD_20S
    mov     bx, offset ir_exit
    call    sec_begin
    xor     al, al
    mov     byte ptr [ir_ran], al
    mov     byte ptr [ir_hooked], al
    mov     byte ptr [ir_kw], al
    mov     byte ptr [ir_idew], al
    mov     byte ptr [ir_kdead], al
    /* the as-found state */
    cli
    push    es
    xor     ax, ax
    mov     es, ax
    xor     bx, bx
1:  mov     eax, dword ptr es:[0x20 + bx]
    mov     dword ptr [ir_vsave + bx], eax
    add     bx, 4
    cmp     bx, 64
    jb      1b
    pop     es
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [ir_bank], al
    xor     al, al
    out     dx, al
    call    ir_settle
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [ir_64c], al
    mov     dx, 0x0432
    mov     al, byte ptr [ir_bank]
    out     dx, al
    call    ir_settle
    sti
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_m="
    mov     al, byte ptr [imr_m_save]
    call    out_x2
    PS      " imr_s="
    mov     al, byte ptr [imr_s_save]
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
    PS      " st43="
    in      al, 0x43
    call    out_x2
    PS      " bank432="
    mov     al, byte ptr [ir_bank]
    call    out_x2
    PS      " p64c_b0="
    mov     al, byte ptr [ir_64c]
    call    out_x2
    PS      " p433="
    mov     dx, 0x0433
    in      al, dx
    call    out_x2
    PS      " ast="
    mov     dx, 0x074C
    in      al, dx
    call    out_x2
    PS      " vec09="
    mov     eax, dword ptr [ir_vsave + 4]
    call    out_x8
    PS      " vec11="
    mov     eax, dword ptr [ir_vsave + 0x24]
    call    out_x8
    call    out_nl
    mov     byte ptr [ir_ran], 1
    /* the IDE families: only with a ready device 0 on bank 0 */
    mov     byte ptr [ir_idew], 1
    cli
    call    ir_ide_sel
    pushf
    call    ir_ide_restore
    popf
    sti
    jnc     2f
    mov     si, offset ir_s_ide
    call    skip_line
    mov     bx, offset irf_tab + 3*IRF_SZ
    jmp     4f
2:  mov     bx, offset irf_tab
    call    ir_family
    mov     bx, offset irf_tab + IRF_SZ
    call    ir_family
    mov     bx, offset irf_tab + 2*IRF_SZ
    call    ir_family
    mov     bx, offset irf_nil
    xor     al, al
    call    ir_variant
    mov     bx, offset irf_nil + IRF_SZ
    xor     al, al
    call    ir_variant
    mov     bx, offset irf_tab + 3*IRF_SZ
    /* the keyboard families: the 8251 with TxEN (sec_kbdk.inc) */
4:  push    bx
    mov     byte ptr [ir_kw], 1
    cli
    mov     al, 0xFF
    out     0x02, al
    call    ir_kdrain
    mov     al, 0x17
    out     0x43, al
    call    ir_kprime
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    pop     bx
    jnc     5f
    mov     si, offset ir_s_kbd
    call    skip_line
    jmp     ir_exit
5:  call    ir_family
    mov     bx, offset irf_tab + 4*IRF_SZ
    call    ir_family
    mov     bx, offset irf_tab + 5*IRF_SZ
    call    ir_family
    mov     bx, offset irf_nil + 2*IRF_SZ
    xor     al, al
    call    ir_variant
    mov     bx, offset irf_nil + 3*IRF_SZ
    xor     al, al
    call    ir_variant
ir_exit:
    call    sec_disarm
    cmp     byte ptr [ir_ran], 0
    je      ir_end
    cli
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    cmp     byte ptr [ir_idew], 0
    je      1f
    call    ir_ide_sel
    call    ir_ide_end
    call    ir_ide_restore
1:  call    ir_unhook
    cmp     byte ptr [ir_kw], 0
    je      2f
    cli
    mov     al, 0xFF
    out     0x02, al
    mov     al, 0x3A
    out     0x43, al
    mov     al, 0x32
    out     0x43, al
    mov     al, 0x16
    out     0x43, al
    sti
    mov     eax, 15360
    call    mk_wait
    cli
    call    ir_kdrain
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    mov     si, offset ir_r_43
    mov     eax, 0x16
    call    rs_default
2:  push    es
    xor     ax, ax
    mov     es, ax
    xor     bx, bx
3:  mov     dword ptr [tmp_name], 0x00434556   /* "VEC" */
    mov     ax, bx
    shr     ax, 2
    add     al, 0x08
    call    hex2_to_tmp
    mov     eax, dword ptr [ir_vsave + bx]
    mov     edx, dword ptr es:[0x20 + bx]
    mov     si, offset tmp_name
    call    mk_rsv
    add     bx, 4
    cmp     bx, 64
    jb      3b
    pop     es
    cmp     byte ptr [ir_idew], 0
    je      4f
    mov     dx, 0x0432
    mov     al, byte ptr [ir_bank]
    mov     si, offset ir_r_bank
    call    rs_port8
    mov     si, offset ir_r_64c
    movzx   eax, byte ptr [ir_64c]
    call    rs_default
4:  mov     dx, 0x02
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
ir_end:
    call    sec_end
    ret

/* ir_family: BX = descriptor -> its eight K variants */
ir_family:
    xor     al, al
1:  push    ax
    push    bx
    call    ir_variant
    pop     bx
    pop     ax
    inc     al
    cmp     al, 8
    jb      1b
    ret

    VARS
    .p2align 2
ir_vsave:   .space 64
ir_z0:
ir_ev:      .long 0
ir_own:     .long 0
ir_late:    .long 0
ir_s0f:     .long 0
ir_s17:     .long 0
ir_f0f:     .long 0
ir_f17:     .long 0
ir_oth:     .long 0
ir_multi:   .long 0
ir_to:      .long 0
ir_left:    .long 0
ir_pre:     .long 0
ir_bad:     .long 0
ir_early:   .long 0
ir_storm:   .long 0
ir_tp:      .long 0
ir_ti:      .long 0
ir_nt:      .long 0
    .ifdef K16
ir_hi:      .long 0
    .endif
ir_h_own:   .space IR_HB*2
ir_h_late:  .space IR_HB*2
ir_h_spur:  .space IR_HB*2
ir_fl:      .space 6
ir_fs:      .space 6
ir_ovec:    .byte 0
    .p2align 1
ir_z1:
ir_fd:      .word 0
ir_fn:      .word 0
ir_lo:      .word 0
ir_len:     .word 0
ir_i:       .word 0
ir_tn:      .word 0
ir_tnl:     .word 0
ir_cx:      .word 0
ir_p0:      .word 0
ir_p1:      .word 0
ir_exp:     .word 0
ir_k:       .byte 0
ir_vec:     .byte 0
ir_dev:     .byte 0
ir_mode:    .byte 0
ir_rem:     .byte 0
ir_im:      .byte 0
ir_is:      .byte 0
ir_off:     .byte 0
ir_dst:     .byte 0
ir_last:    .byte 0
ir_nexp:    .byte 0
ir_evt:     .byte 0
ir_bank:    .byte 0
ir_64c:     .byte 0
ir_ran:     .byte 0
ir_hooked:  .byte 0
ir_kw:      .byte 0
ir_idew:    .byte 0
ir_kdead:   .byte 0
    ENDVARS
