/* sec_opnk.inc - /OPNK (XE10M.COM): the YM2608's silent rows (plan K9.6, K9.7, K9.9, K9.11,
 * K9.12). The -86 board at 0x188; IRQ12 masked in the slave IMR for the section; no key-on, no
 * ADPCM START, levels never raised. Run it as the first command after a boot.
 *
 * ST_<state>: 0x188, 0x18A and 0x18C read nine times each at once (s0= s2= s4=): COLD (the
 *   section's first touch of the chip), then after FM 0x30 <- 00, SSG 0x08 <- 00, rhythm 0x11
 *   <- 00, ADPCM-B 0x100 <- 00 (written and read with 0xA460 bit 0 set, then put back: with it
 *   clear 0x18C/0x18E are not decoded, NP2kai cbus/board86.c), timer A started (NA 0, 0x27 <-
 *   15), its flag up (25 ms) and the timers stopped (0x27 <- 30); 0xA460 as found otherwise.
 * R18E: 0x18C <- 0F and 0x18E read twice, eight times, with 0xA460 bit 0 as found, then open.
 * JOY: OPNAX /J's first leg without a pad: SSG 7 <- (r7 & 3F) | 80, then 0x0F <- 80 C0 00 40
 *   with 0x0E read twice after each; 7 and 0x0F put back.
 * ADB_W / ADB_R (extension open): 32 pattern bytes through 0x108 in memory-write mode (0x100 <-
 *   60, 0x101 <- 02, start = stop = 0), BRDY (0x18C bit 3) polled after each (polls, st);
 *   then memory-read mode (0x100 <- 20) and 34 reads of 0x108, BRDY polled before each.
 *   ADB_BR: 0x110 <- 80 with the unit idle, PIT from the write to BRDY up (bounded), 32 trials;
 *   the T row's `first` (the first 0x18C read) sorts status bytes as numbers, so the X row
 *   `ADB_BR first=` gives the 32 bytes in trial order.
 * TA<n> / TB<n>: timer A at 1 2 4 16 64 1023 1024 counts, B at 1 2 4 16 64 128 256: ARTIC and
 *   PIT from the 0x27 start write to the flag at 0x188, 32 trials. pit= is a 16-bit PIT
 *   difference: past 65535 counts (TB128, TB256, about 37 and 74 ms) it wraps and only art=
 *   holds the interval.
 * Q29_<n> / Q110_<n>: n = 0 or 64 FM 0x30 <- 00 pairs written with no BUSY poll, then 0x29 <-
 *   1F (extension open; ymfm ym2608::reset `m_irq_enable = 0x1f`; the data-port read of 0x29
 *   echoes the select on the Xe10, docs/probes/XAUTO2-XE10-OPNA4.TXT RD29_O, and is printed as
 *   STATE r29=) or 0x110 <- 80; the reads of 0x188 until BUSY clears and the PIT time, 8
 *   trials. 0x29 is left at 1F (RESTORE OPNA_29).
 */
    .equ QO_TR, 32

tc_opnk:    .asciz "W: OPNA 30=00 08=00 11=00 24-27 (timers; stopped after) 29=1F 07/0F (as found after) ext 00 01 02-05 08 0C 0D 10 (ADPCM-B reset, 10=80 then 1C after), A460 bit 0 (as found after), IMR_S bit 4"
nm_opnk:    .asciz "OPNK"
qo_tcold:   .asciz "ST_COLD"
qo_tfm:     .asciz "ST_FM30"
qo_tssg:    .asciz "ST_SSG08"
qo_trhy:    .asciz "ST_RHY11"
qo_tadb:    .asciz "ST_ADB00"
qo_tarun:   .asciz "ST_TARUN"
qo_taflg:   .asciz "ST_TAFLAG"
qo_tstop:   .asciz "ST_TSTOP"
qo_t18e:    .asciz "R18E"
qo_tjoy:    .asciz "JOY"
qo_tadbw:   .asciz "ADB_W"
qo_tadbr:   .asciz "ADB_R"
qo_tadbb:   .asciz "ADB_BR"
qo_k0:      .asciz "s0"
qo_k2:      .asciz "s2"
qo_k4:      .asciz "s4"
qo_kv:      .asciz "v"
qo_kpoll:   .asciz "polls"
qo_kst:     .asciz "st"
qo_ka460:   .asciz "a460"
qo_kr7:     .asciz "r7"
qo_kr0f:    .asciz "r0f"
qo_fart:    .asciz "art"
qo_fpit:    .asciz "pit"
qo_frd:     .asciz "reads"
qo_ffst:    .asciz "first"
qo_tnt:     .word qo_fart, qo_fpit
qo_tnq:     .word qo_fpit, qo_frd
qo_tnb:     .word qo_fpit, qo_frd, qo_ffst
qo_nregs:   .asciz "OPNA_REGS"
qo_nadb:    .asciz "OPNA_ADPCMB_RESET_110_1C"
qo_n29:     .asciz "OPNA_29"
qo_n7:      .asciz "SSG07"
qo_n0f:     .asciz "SSG0F"
qo_na460:   .asciz "PA460"
qo_joyv:    .byte 0x80, 0xC0, 0x00, 0x40
/* timer rows: tag, counts (A: NA = 1024 - n; B: NB = 256 - n) */
qo_ta:      .word 1, 2, 4, 16, 64, 1023, 1024, 0
qo_tb:      .word 1, 2, 4, 16, 64, 128, 256, 0

/* ---------------------------------------------------------------- helpers */
qo_put:                                 /* AL = reg, AH = data, base bank */
    push    dx
    mov     dx, 0x188
    call    mk_oput
    pop     dx
    ret
qo_putx:                                /* extended bank */
    push    dx
    mov     dx, 0x18C
    call    mk_oput
    pop     dx
    ret

qo_a460:                                /* AL -> 0xA460 */
    push    dx
    mov     dx, 0xA460
    out     dx, al
    pop     dx
    ret

qo_open:
    mov     al, byte ptr [qo_v460]
    or      al, 1
    jmp     qo_a460

/* qo_reads9: DI = 27 bytes <- nine reads each of 0x188, 0x18A, 0x18C */
qo_reads9:
    push    ax
    push    cx
    push    dx
    push    di
    pushf
    cli
    mov     dx, 0x188
1:  mov     cx, 9
2:  in      al, dx
    mov     byte ptr [di], al
    inc     di
    loop    2b
    add     dx, 2
    cmp     dx, 0x18E
    jb      1b
    popf
    pop     di
    pop     dx
    pop     cx
    pop     ax
    ret

/* qo_st: SI = tag: the reads, then `X OPNK <tag> s0= s2= s4=` */
qo_st:
    mov     di, offset qo_buf
    call    qo_reads9
    call    mk_x
    mov     cx, 9
    mov     bx, offset qo_buf
    mov     si, offset qo_k0
    call    mk_hexs
    add     bx, 9
    mov     si, offset qo_k2
    call    mk_hexs
    add     bx, 9
    mov     si, offset qo_k4
    call    mk_hexs
    jmp     out_nl

/* qo_tag: SI = prefix, AX = n -> qo_tg = prefix + decimal n */
qo_tag:
    pusha
    mov     word ptr [qo_tn], ax
    push    cs
    pop     es
    mov     di, offset qo_tg
1:  lodsb
    test    al, al
    jz      2f
    stosb
    jmp     1b
2:  mov     ax, word ptr [qo_tn]
    mov     bx, 10
    xor     cx, cx
3:  xor     dx, dx
    div     bx
    push    dx
    inc     cx
    test    ax, ax
    jnz     3b
4:  pop     ax
    add     al, '0'
    stosb
    loop    4b
    xor     al, al
    stosb
    popa
    ret

/* ---------------------------------------------------------------- K9.7 */
qo_r18e:
    mov     si, offset qo_t18e
    mov     ax, 0x018C
    call    row_mark
    cli
    mov     di, offset qo_buf
    mov     cx, 8
1:  call    mk_owait
    mov     dx, 0x18C
    mov     al, 0x0F
    out     dx, al
    call    mk_owait
    add     dx, 2
    in      al, dx
    mov     byte ptr [di], al
    in      al, dx
    mov     byte ptr [di+1], al
    add     di, 2
    loop    1b
    sti
    mov     si, offset qo_t18e
    call    mk_x
    mov     dx, 0xA460
    in      al, dx
    mov     si, offset qo_ka460
    call    mk_kx
    mov     si, offset qo_kv
    mov     bx, offset qo_buf
    mov     cx, 16
    call    mk_hexs
    jmp     out_nl

qo_joy:
    mov     si, offset qo_tjoy
    mov     ax, 0x018A
    call    row_mark
    cli
    mov     dx, 0x188
    mov     al, 0x07
    call    mk_oget
    mov     byte ptr [qo_r7], al
    mov     al, 0x0F
    call    mk_oget
    mov     byte ptr [qo_r0f], al
    mov     byte ptr [qo_joyw], 1
    mov     ah, byte ptr [qo_r7]
    and     ah, 0x3F
    or      ah, 0x80
    mov     al, 0x07
    call    mk_oput
    mov     di, offset qo_buf
    xor     bx, bx
1:  mov     ah, byte ptr [qo_joyv + bx]
    mov     al, 0x0F
    call    mk_oput
    mov     al, 0x0E
    call    mk_oget
    mov     byte ptr [di], al
    add     dx, 2
    in      al, dx
    sub     dx, 2
    mov     byte ptr [di+1], al
    add     di, 2
    inc     bx
    cmp     bx, 4
    jb      1b
    call    qo_joyback
    sti
    mov     si, offset qo_tjoy
    call    mk_x
    mov     al, byte ptr [qo_r7]
    mov     si, offset qo_kr7
    call    mk_kx
    mov     al, byte ptr [qo_r0f]
    mov     si, offset qo_kr0f
    call    mk_kx
    mov     si, offset qo_kv
    mov     bx, offset qo_buf
    mov     cx, 8
    call    mk_hexs
    jmp     out_nl

qo_joyback:
    cmp     byte ptr [qo_joyw], 0
    je      1f
    mov     al, 0x0F
    mov     ah, byte ptr [qo_r0f]
    call    qo_put
    mov     al, 0x07
    mov     ah, byte ptr [qo_r7]
    call    qo_put
1:  ret

/* ---------------------------------------------------------------- K9.9 */
qo_brdy:                                /* CX = polls of 0x18C until bit 3 (bound 4096); AL = st */
    push    dx
    mov     dx, 0x18C
    xor     cx, cx
1:  in      al, dx
    inc     cx
    test    al, 0x08
    jnz     2f
    cmp     cx, 4096
    jb      1b
2:  pop     dx
    ret

qo_adbreset:
    mov     ax, 0x0100
    call    qo_putx
    mov     ax, 0x0000
    call    qo_putx
    mov     ax, 0x8010
    call    qo_putx
    mov     ax, 0x0010
    jmp     qo_putx

qo_adb:
    mov     si, offset qo_tadbw
    mov     ax, 0x0108
    call    row_mark
    mov     byte ptr [qo_adbw], 1
    cli
    call    qo_adbreset
    mov     ax, 0x6000
    call    qo_putx
    mov     ax, 0x0201
    call    qo_putx
    mov     ax, 0x0002
    call    qo_putx
    mov     ax, 0x0003
    call    qo_putx
    mov     ax, 0x0004
    call    qo_putx
    mov     ax, 0x0005
    call    qo_putx
    mov     ax, 0xFF0C
    call    qo_putx
    mov     ax, 0xFF0D
    call    qo_putx
    xor     bx, bx
1:  movzx   ax, bl
    imul    ax, ax, 0x1D
    xor     al, 0xA5
    mov     ah, al
    mov     al, 0x08
    call    qo_putx
    call    qo_brdy
    mov     byte ptr [qo_buf + bx], cl
    cmp     cx, 255
    jbe     2f
    mov     byte ptr [qo_buf + bx], 0xFF
2:  mov     byte ptr [qo_buf + 32 + bx], al
    inc     bx
    cmp     bx, 32
    jb      1b
    sti
    mov     si, offset qo_tadbw
    call    mk_x
    mov     si, offset qo_kpoll
    mov     bx, offset qo_buf
    mov     cx, 32
    call    mk_hexs
    mov     si, offset qo_kst
    add     bx, 32
    call    mk_hexs
    call    out_nl
    /* the read side */
    mov     si, offset qo_tadbr
    mov     ax, 0x0108
    call    row_mark
    cli
    call    qo_adbreset
    mov     ax, 0x2000
    call    qo_putx
    mov     ax, 0x0201
    call    qo_putx
    mov     ax, 0x0002
    call    qo_putx
    mov     ax, 0x0003
    call    qo_putx
    mov     ax, 0x0004
    call    qo_putx
    mov     ax, 0x0005
    call    qo_putx
    call    mk_owait
    mov     dx, 0x18C
    mov     al, 0x08
    out     dx, al
    xor     bx, bx
3:  call    qo_brdy
    cmp     cx, 255
    jbe     4f
    mov     cl, 0xFF
4:  mov     byte ptr [qo_buf + 34 + bx], cl
    mov     dx, 0x18E
    in      al, dx
    mov     byte ptr [qo_buf + bx], al
    inc     bx
    cmp     bx, 34
    jb      3b
    call    qo_adbreset
    sti
    mov     si, offset qo_tadbr
    call    mk_x
    mov     si, offset qo_kv
    mov     bx, offset qo_buf
    mov     cx, 34
    call    mk_hexs
    mov     si, offset qo_kpoll
    add     bx, 34
    call    mk_hexs
    call    out_nl
    /* BRDY after a flag reset, idle */
    mov     si, offset qo_tadbb
    mov     ax, 0x018C
    call    row_mark
    call    tr_reset
    mov     byte ptr [qo_bri], 0
    mov     cx, QO_TR
5:  push    cx
    call    wd_check
    cli
    call    mk_owait
    mov     dx, 0x18C
    mov     al, 0x10
    out     dx, al
    call    mk_owait
    call    pit_read
    mov     si, ax
    mov     dx, 0x18E
    mov     al, 0x80
    out     dx, al
    mov     dx, 0x18C
    in      al, dx
    movzx   edi, al
    movzx   bx, byte ptr [qo_bri]
    mov     byte ptr [qo_buf + bx], al  /* the raw first byte of trial bx */
    inc     byte ptr [qo_bri]
    xor     cx, cx
6:  in      al, dx
    inc     cx
    test    al, 0x08
    jnz     7f
    cmp     cx, 2048
    jb      6b
7:  call    pit_read
    sti
    movzx   edx, ax
    movzx   eax, si
    call    pit_sub
    xor     bx, bx
    call    tr_put
    movzx   eax, cx
    inc     bx
    call    tr_put
    mov     eax, edi
    inc     bx
    call    tr_put
    call    tr_next
    pop     cx
    dec     cx
    jnz     5b
    mov     word ptr [tr_names], offset qo_tnb
    mov     si, offset qo_tadbb
    mov     cx, 3
    call    tr_print
    mov     si, offset qo_tadbb         /* `first` sorted is no count: the 32 bytes in order */
    call    mk_x
    mov     si, offset qo_ffst
    mov     bx, offset qo_buf
    mov     cx, QO_TR
    call    mk_hexs
    jmp     out_nl

/* ---------------------------------------------------------------- K9.11 */
/* qo_tmr: [qo_tk] 0 = A / 1 = B, AX = counts */
qo_tmr:
    push    ax
    mov     si, offset qo_pfa
    cmp     byte ptr [qo_tk], 0
    je      1f
    mov     si, offset qo_pfb
1:  call    qo_tag
    mov     si, offset qo_tg
    mov     ax, 0x0188
    call    row_mark
    call    tr_reset
    pop     ax
    mov     word ptr [qo_cnt], ax
    mov     cx, QO_TR
2:  push    cx
    call    wd_check
    cli
    mov     ax, 0x3027
    call    qo_put
    cmp     byte ptr [qo_tk], 0
    jne     3f
    mov     dx, 1024
    sub     dx, word ptr [qo_cnt]
    mov     ah, dl
    and     ah, 3
    mov     al, 0x25
    call    qo_put
    shr     dx, 2
    mov     ah, dl
    mov     al, 0x24
    call    qo_put
    mov     bl, 0x15
    mov     bh, 0x01
    jmp     4f
3:  mov     dx, 256
    sub     dx, word ptr [qo_cnt]
    mov     ah, dl
    mov     al, 0x26
    call    qo_put
    mov     bl, 0x2A
    mov     bh, 0x02
4:  call    mk_owait
    mov     dx, 0x188
    mov     al, 0x27
    out     dx, al
    call    mk_owait
    call    pit_read
    mov     si, ax
    call    artic_read
    mov     edi, eax
    mov     al, bl
    add     dx, 2
    out     dx, al
    sub     dx, 2
    mov     eax, 30720 * 3
    call    dl_start
5:  mov     cx, 256
6:  in      al, dx
    test    al, bh
    jnz     7f
    loop    6b
    call    dl_check
    jnc     5b
7:  call    pit_read
    movzx   edx, ax
    call    artic_read
    sub     eax, edi
    and     eax, 0x00FFFFFF
    push    eax
    mov     ax, 0x3027
    call    qo_put
    sti
    pop     eax
    xor     bx, bx
    call    tr_put
    movzx   eax, si
    call    pit_sub
    inc     bx
    call    tr_put
    call    tr_next
    pop     cx
    dec     cx
    jnz     2b
    mov     word ptr [tr_names], offset qo_tnt
    mov     si, offset qo_tg
    mov     cx, 2
    jmp     tr_print
qo_pfa:     .asciz "TA"
qo_pfb:     .asciz "TB"
qo_pq29:    .asciz "Q29_"
qo_pq110:   .asciz "Q110_"

/* ---------------------------------------------------------------- K9.12 */
/* qo_q: [qo_qk] 0 = 0x29 / 1 = 0x110, AX = queued pairs */
qo_q:
    push    ax
    mov     si, offset qo_pq29
    cmp     byte ptr [qo_qk], 0
    je      1f
    mov     si, offset qo_pq110
1:  call    qo_tag
    mov     si, offset qo_tg
    mov     ax, 0x0188
    call    row_mark
    call    tr_reset
    pop     ax
    mov     word ptr [qo_cnt], ax
    mov     cx, 8
2:  push    cx
    call    wd_check
    cli
    call    mk_owait
    mov     dx, 0x188
    mov     al, 0x30
    out     dx, al
    call    mk_owait
    mov     cx, word ptr [qo_cnt]
    jcxz    4f
3:  mov     al, 0x30
    out     dx, al
    add     dx, 2
    xor     al, al
    out     dx, al
    sub     dx, 2
    loop    3b
4:  call    pit_read
    mov     si, ax
    cmp     byte ptr [qo_qk], 0
    jne     5f
    mov     al, 0x29
    out     dx, al
    add     dx, 2
    mov     al, byte ptr [qo_v29]
    out     dx, al
    sub     dx, 2
    jmp     6f
5:  mov     dx, 0x18C
    mov     al, 0x10
    out     dx, al
    add     dx, 2
    mov     al, 0x80
    out     dx, al
    mov     dx, 0x188
6:  xor     cx, cx
7:  in      al, dx
    inc     cx
    test    al, 0x80
    jz      8f
    cmp     cx, 0xFFFF
    jb      7b
8:  call    pit_read
    sti
    movzx   edx, ax
    movzx   eax, si
    call    pit_sub
    xor     bx, bx
    call    tr_put
    movzx   eax, cx
    inc     bx
    call    tr_put
    call    tr_next
    pop     cx
    dec     cx
    jnz     2b
    mov     word ptr [tr_names], offset qo_tnq
    mov     si, offset qo_tg
    mov     cx, 2
    jmp     tr_print

/* ---------------------------------------------------------------- the section */
sec_opnk:
    mov     si, offset nm_opnk
    mov     eax, WD_20S
    mov     bx, offset qo_exit
    call    sec_begin
    xor     al, al
    mov     byte ptr [qo_ran], al
    mov     byte ptr [qo_joyw], al
    mov     byte ptr [qo_adbw], al
    mov     word ptr [tag_sfx], 0
    mov     si, offset qo_tcold
    mov     ax, 0x0188
    call    row_mark
    mov     si, offset qo_tcold
    call    qo_st
    cmp     byte ptr [qo_buf], 0xFF
    jne     1f
    mov     si, offset mk_absent
    call    skip_line
    jmp     qo_end
1:  call    mk_drv60
    jnc     2f
    mov     si, offset mk_tsr
    call    skip_line
    jmp     qo_end
2:  in      al, 0x0A
    mov     byte ptr [qo_imrs], al
    mov     dx, 0xA460
    in      al, dx
    mov     byte ptr [qo_v460], al
    mov     byte ptr [qo_ran], 1
    cli
    mov     al, byte ptr [qo_imrs]
    or      al, 0x10
    out     0x0A, al
    sti
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_s="
    mov     al, byte ptr [qo_imrs]
    call    out_x2
    PS      " a460="
    mov     al, byte ptr [qo_v460]
    call    out_x2
    call    out_nl
    /* status at known states */
    mov     si, offset qo_tfm
    mov     ax, 0x0188
    call    row_mark
    mov     ax, 0x0030
    call    qo_put
    call    qo_st
    mov     si, offset qo_tssg
    mov     ax, 0x0008
    call    qo_put
    call    qo_st
    mov     si, offset qo_trhy
    mov     ax, 0x0011
    call    qo_put
    call    qo_st
    call    qo_open
    mov     si, offset qo_tadb
    mov     ax, 0x0000
    call    qo_putx
    call    qo_st
    mov     al, byte ptr [qo_v460]
    call    qo_a460
    mov     si, offset qo_tarun
    mov     ax, 0x3027
    call    qo_put
    mov     ax, 0x0024
    call    qo_put
    mov     ax, 0x0025
    call    qo_put
    mov     ax, 0x1527
    call    qo_put
    call    qo_st
    mov     eax, 7680
    call    mk_wait
    mov     si, offset qo_taflg
    call    qo_st
    mov     si, offset qo_tstop
    mov     ax, 0x3027
    call    qo_put
    call    qo_st
    /* K9.7 */
    call    qo_r18e
    test    byte ptr [qo_v460], 1
    jnz     3f
    call    qo_open
    call    qo_r18e
    mov     al, byte ptr [qo_v460]
    call    qo_a460
3:  call    qo_joy
    /* the extension open from here */
    call    qo_open
    mov     dx, 0x188
    mov     al, 0x29
    call    mk_oget
    mov     byte ptr [qo_r29], al
    mov     si, offset k_STATE
    call    info_start
    PS      "r29="
    mov     al, byte ptr [qo_r29]
    call    out_x2
    PS      " w29="
    mov     al, byte ptr [qo_v29]
    call    out_x2
    call    out_nl
    call    qo_adb
    /* timers */
    call    mk_rearm
    mov     byte ptr [qo_tk], 0
    mov     si, offset qo_ta
4:  lodsw
    test    ax, ax
    jz      5f
    push    si
    call    qo_tmr
    pop     si
    jmp     4b
5:  call    mk_rearm
    mov     byte ptr [qo_tk], 1
    mov     si, offset qo_tb
6:  lodsw
    test    ax, ax
    jz      7f
    push    si
    call    qo_tmr
    pop     si
    call    mk_rearm
    jmp     6b
7:
    mov     byte ptr [qo_qk], 0
    xor     ax, ax
    call    qo_q
    mov     ax, 64
    call    qo_q
    mov     byte ptr [qo_qk], 1
    xor     ax, ax
    call    qo_q
    mov     ax, 64
    call    qo_q
qo_exit:
    call    sec_disarm
    cmp     byte ptr [qo_ran], 0
    je      qo_end
    cli
    mov     ax, 0x3027
    call    qo_put
    mov     ax, 0x0024
    call    qo_put
    mov     ax, 0x0025
    call    qo_put
    mov     ax, 0x0026
    call    qo_put
    mov     ax, 0x0030
    call    qo_put
    mov     ax, 0x0008
    call    qo_put
    call    qo_joyback
    call    qo_open
    mov     ah, byte ptr [qo_v29]
    mov     al, 0x29
    call    qo_put
    call    qo_adbreset
    mov     ax, 0x1C10
    call    qo_putx
    mov     al, byte ptr [qo_v460]
    call    qo_a460
    mov     al, 0x0A
    out     0x08, al
    mov     al, byte ptr [qo_imrs]
    out     0x0A, al
    sti
    mov     si, offset qo_nregs
    xor     eax, eax
    call    rs_default
    mov     si, offset qo_nadb
    mov     eax, 0x1C
    call    rs_default
    mov     si, offset qo_n29
    movzx   eax, byte ptr [qo_v29]
    call    rs_default
    cmp     byte ptr [qo_joyw], 0
    je      1f
    mov     dx, 0x188
    mov     al, 0x07
    call    mk_oget
    mov     ah, al
    mov     al, byte ptr [qo_r7]
    mov     si, offset qo_n7
    call    mk_rs8
    mov     al, 0x0F
    call    mk_oget
    mov     ah, al
    mov     al, byte ptr [qo_r0f]
    mov     si, offset qo_n0f
    call    mk_rs8
1:  mov     dx, 0xA460
    mov     al, byte ptr [qo_v460]
    mov     si, offset qo_na460
    call    rs_port8
    mov     dx, 0x0A
    mov     al, byte ptr [qo_imrs]
    mov     si, offset mk_imrs
    call    rs_port8
qo_end:
    call    sec_end
    ret

    VARS
qo_buf:     .space 72
qo_tg:      .space 16
qo_cnt:     .word 0
qo_tn:      .word 0
qo_v460:    .byte 0
qo_v29:     .byte 0x1F
qo_r29:     .byte 0
qo_bri:     .byte 0
qo_imrs:    .byte 0
qo_r7:      .byte 0
qo_r0f:     .byte 0
qo_ran:     .byte 0
qo_joyw:    .byte 0
qo_adbw:    .byte 0
qo_tk:      .byte 0
qo_qk:      .byte 0
    ENDVARS
