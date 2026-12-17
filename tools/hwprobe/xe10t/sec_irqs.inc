/* sec_irqs.inc - /IRQS (XE10M.COM): PIT channel 0 reload semantics, interrupt entry latency by
 * source, and the calendar interval tick's phase after a 0x128 write (plan K5.3, K5.4, K5.8).
 *
 * PRL: channel 0 in mode 2 at 0x1000, then the LSB of 0x2080 alone, five reload intervals
 *   (ARTIC ticks, reloads seen by latched reads), the MSB, five more; read-back status (0x77 <-
 *   E2: OUT bit 7, null count bit 6) after each write and at the end.
 * PMODE m=0/1/4/5: the control word, count 0x1000, the latched count and the status at 0, 100,
 *   300 and 600 ticks. PM3_1001 / PM3_1000: mode 3, twelve latched counts back to back.
 * LAT_IRQ2 (VSYNC, 0x64 armed), LAT_IRQ12 (OPNA timer A, 1 count), LAT_IRQ15 (calendar, 0x128
 *   <- 80): IF=0 with the source unmasked, the IRR polled until its bit is up, PIT p0, STI; the
 *   handler latches the PIT first (lat_pit = p0 - entry), EOIs (slave then master) and latches
 *   again (eoi_pit). 16 trials each. IRQ0 is settled (XE10T-XE10.TXT /IRQ). The window opens
 *   after the request is up and holds p0's two 0x71 reads, the STI and the handler's push and
 *   latch OUT as well as the INT: LAT_IRQn_CTL runs the same window 16 times with no
 *   interrupt, the handler entered by pushf/push cs/call, and lat - CTL is the entry path.
 * CALPH: IR7 masked, the slave IRR sampled: 0x128 <- 80, a fall of the line, d = 0..15 ms, then
 *   0x128 <- cfg (k=W) or cfg & 7F then cfg (k=D); w2f = ticks from the write to the next fall,
 *   f2f = that fall to the one after, per d, for cfg 80, 81, 83.
 * Refused when IRQ0 is unmasked as found (a resident timer user), as XE10T /IRQ.
 */
    .equ QS_TRIALS, 16

tc_irqs:    .asciz "W: PIT ch0 (modes 0-5; mode 0 count 0 after), 64, OPNA 24 25 27 (stopped after), 128 (80/81/83/00-03, as found after), IMRs, IVT 0A 14 17, OCW3 IRR"
nm_irqs:    .asciz "IRQS"
qs_irq0use: .asciz "irq0_in_use"
qs_tprl:    .asciz "PRL"
qs_tmode:   .asciz "PMODE"
qs_tm3a:    .asciz "PM3_1001"
qs_tm3b:    .asciz "PM3_1000"
qs_tl2:     .asciz "LAT_IRQ2"
qs_tl12:    .asciz "LAT_IRQ12"
qs_tl15:    .asciz "LAT_IRQ15"
qs_tcal:    .asciz "CALPH"
qs_klsb:    .asciz "lsb"
qs_kmsb:    .asciz "msb"
qs_kst:     .asciz "st"
qs_kc:      .asciz "c"
qs_kw2f:    .asciz "w2f"
qs_kf2f:    .asciz "f2f"
qs_flat:    .asciz "lat_pit"
qs_feoi:    .asciz "eoi_pit"
qs_tn:      .word qs_flat, qs_feoi
qs_noent:   .asciz "no_entry"
qs_v0a:     .asciz "VEC0A"
qs_v14:     .asciz "VEC14"
qs_v17:     .asciz "VEC17"
qs_n128:    .asciz "P128"
qs_nopn:    .asciz "OPNA_27_TIMERS_OFF"
qs_modes:   .byte 0, 1, 4, 5, 0xFF
qs_cfgs:    .byte 0x80, 0x81, 0x83, 0xFF
qs_mt:      .word 0, 100, 300, 600

/* ---------------------------------------------------------------- PIT */
qs_status:                              /* AL = channel 0's read-back status */
    mov     al, 0xE2
    out     0x77, al
    in      al, 0x71
    ret

/* qs_nextrl: EAX = ARTIC at channel 0's next reload (a latched count that went up); CF = 1
 * when none came in 65535 reads. IF = 0 (caller). */
qs_nextrl:
    push    bx
    push    cx
    call    pit_read
    mov     bx, ax
    mov     cx, 0xFFFF
1:  call    pit_read
    cmp     ax, bx
    mov     bx, ax
    ja      2f
    loop    1b
    pop     cx
    pop     bx
    stc
    ret
2:  call    artic_read
    pop     cx
    pop     bx
    clc
    ret

/* qs_rl5: five reload intervals into qs_d[DI..], from the reload at EAX; EAX = the last */
qs_rl5:
    push    cx
    mov     cx, 5
1:  mov     edx, eax
    call    qs_nextrl
    jc      2f
    push    eax
    sub     eax, edx
    and     eax, 0x00FFFFFF
    mov     dword ptr [di], eax
    pop     eax
2:  add     di, 4
    loop    1b
    pop     cx
    ret

qs_prl:
    mov     si, offset qs_tprl
    mov     ax, 0x0071
    call    row_mark
    push    cs
    pop     es
    mov     di, offset qs_d
    mov     cx, 10
    xor     eax, eax
    rep     stosd
    cli
    mov     al, 0x34
    out     0x77, al
    xor     al, al
    out     0x71, al
    mov     al, 0x10
    out     0x71, al
    mov     byte ptr [qs_pitw], 1
    call    qs_nextrl
    call    qs_nextrl
    jc      1f
    mov     dx, 0x71
    mov     bl, al
    mov     al, 0x80
    out     dx, al
    call    qs_status
    mov     byte ptr [qs_st], al
    mov     al, bl
    mov     di, offset qs_d
    call    qs_rl5
    push    eax
    mov     al, 0x20
    out     0x71, al
    call    qs_status
    mov     byte ptr [qs_st+1], al
    pop     eax
    call    qs_rl5
    call    qs_status
    mov     byte ptr [qs_st+2], al
1:  sti
    mov     si, offset qs_tprl
    call    mk_x
    mov     si, offset qs_klsb
    mov     bx, offset qs_d
    mov     cx, 5
    call    mk_decs
    mov     si, offset qs_kmsb
    add     bx, 20
    call    mk_decs
    mov     si, offset qs_kst
    mov     bx, offset qs_st
    mov     cx, 3
    call    mk_hexs
    jmp     out_nl

/* qs_pmode: AL = mode (0/1/4/5) */
qs_pmode:
    mov     byte ptr [qs_m], al
    mov     si, offset qs_tmode
    mov     ax, 0x0071
    call    row_mark
    cli
    mov     al, byte ptr [qs_m]
    shl     al, 1
    or      al, 0x30
    out     0x77, al
    xor     al, al
    out     0x71, al
    mov     al, 0x10
    out     0x71, al
    call    artic_read
    mov     dword ptr [qs_t0], eax
    xor     bx, bx
1:  movzx   eax, word ptr [qs_mt + bx]
2:  push    eax
    mov     eax, dword ptr [qs_t0]
    call    artic_since
    pop     edx
    cmp     eax, edx
    mov     eax, edx
    jb      2b
    call    pit_read
    mov     word ptr [qs_c + bx], ax
    call    qs_status
    shr     bx, 1
    mov     byte ptr [qs_st + bx], al
    shl     bx, 1
    add     bx, 2
    cmp     bx, 8
    jb      1b
    sti
    mov     si, offset qs_tmode
    call    mk_x
    PS      " m="
    movzx   eax, byte ptr [qs_m]
    call    out_d
    mov     si, offset qs_kc
    call    mk_key
    xor     bx, bx
3:  test    bx, bx
    jz      4f
    mov     al, ','
    call    out_c
4:  mov     ax, word ptr [qs_c + bx]
    call    out_x4
    add     bx, 2
    cmp     bx, 8
    jb      3b
    mov     si, offset qs_kst
    mov     bx, offset qs_st
    mov     cx, 4
    call    mk_hexs
    jmp     out_nl

/* qs_pm3: AX = count, SI = tag: mode 3, twelve latched counts, then the status */
qs_pm3:
    push    ax
    mov     ax, 0x0071
    call    row_mark
    pop     ax
    cli
    push    ax
    mov     al, 0x36
    out     0x77, al
    pop     ax
    out     0x71, al
    xchg    al, ah
    out     0x71, al
    xor     bx, bx
1:  call    pit_read
    mov     word ptr [qs_c + bx], ax
    add     bx, 2
    cmp     bx, 24
    jb      1b
    call    qs_status
    mov     byte ptr [qs_st], al
    sti
    call    mk_x
    mov     si, offset qs_kc
    call    mk_key
    xor     bx, bx
3:  test    bx, bx
    jz      4f
    mov     al, ','
    call    out_c
4:  mov     ax, word ptr [qs_c + bx]
    call    out_x4
    add     bx, 2
    cmp     bx, 24
    jb      3b
    mov     si, offset qs_kst
    mov     al, byte ptr [qs_st]
    call    mk_kx
    jmp     out_nl

/* ---------------------------------------------------------------- entry latency */
qs_isr:
    push    ax
    xor     al, al
    out     0x77, al
    in      al, 0x71
    mov     byte ptr cs:[qs_b], al
    in      al, 0x71
    mov     byte ptr cs:[qs_b+1], al
    mov     al, 0x20
    cmp     byte ptr cs:[qs_slv], 0
    je      1f
    out     0x08, al
1:  out     0x00, al
    xor     al, al
    out     0x77, al
    in      al, 0x71
    mov     byte ptr cs:[qs_e], al
    in      al, 0x71
    mov     byte ptr cs:[qs_e+1], al
    mov     byte ptr cs:[qs_flag], 1
    pop     ax
    iret

qs_w:                                   /* BX = two latched bytes -> AX in the measured order */
    mov     ax, word ptr [bx]
    cmp     byte ptr [pit_swap], 0
    je      1f
    xchg    al, ah
1:  ret

/* qs_irr: AL = the IRR holding the source (slave for a slave source) */
qs_irr:
    cmp     byte ptr [qs_slv], 0
    jne     mk_irrs
    jmp     mk_irrm

/* qs_cal_edge: IF = 0; the slave IRR bit 7 low, then high (a fresh rise of IRQ15); CF on none */
qs_cal_edge:
    push    ecx
    mov     ecx, 400000
1:  in      al, 0x08
    test    al, 0x80
    jz      2f
    dec     ecx
    jnz     1b
    jmp     4f
2:  in      al, 0x08
    test    al, 0x80
    jnz     3f
    dec     ecx
    jnz     2b
4:  pop     ecx
    stc
    ret
3:  pop     ecx
    clc
    ret

/* qs_lat: SI = tag, [qs_kind] 0 VSYNC / 1 OPNA / 2 calendar, [qs_slv], [qs_bit] (IRR bit),
 * BX = vector * 4. 16 trials -> a T row. */
qs_lat:
    push    si
    mov     ax, word ptr [qs_vec]
    call    row_mark
    call    tr_reset
    cli
    mov     ax, offset qs_isr
    call    mk_vset
    mov     byte ptr [qs_hook], 1
    mov     dword ptr [qs_vold], edx
    in      al, 0x02
    mov     ah, byte ptr [qs_bit]
    cmp     byte ptr [qs_slv], 0
    je      1f
    and     al, 0x7F
    out     0x02, al
    in      al, 0x0A
1:  not     ah
    and     al, ah
    cmp     byte ptr [qs_slv], 0
    je      2f
    out     0x0A, al
    jmp     3f
2:  out     0x02, al
3:  mov     cx, QS_TRIALS
4:  push    cx
    call    wd_check
    cli
    cmp     byte ptr [qs_kind], 1
    jb      5f
    je      6f
    call    mk_irrs
    call    qs_cal_edge
    jc      9f
    jmp     7f
5:  xor     al, al                      /* VSYNC: the interrupt armed */
    out     0x64, al
    jmp     7f
6:  mov     dx, 0x188                   /* timer A, NA 3FF: one count */
    mov     ax, 0x3027
    call    mk_oput
    mov     ax, 0xFF24
    call    mk_oput
    mov     ax, 0x0325
    call    mk_oput
    mov     ax, 0x1527
    call    mk_oput
7:  mov     eax, 15360                  /* 50 ms */
    call    dl_start
8:  call    qs_irr
    test    al, byte ptr [qs_bit]
    jnz     10f
    call    dl_check
    jnc     8b
9:  sti
    pop     cx
    mov     si, offset qs_noent
    call    timeout_line
    jmp     14f
10: call    pit_read
    mov     word ptr [qs_p0], ax
    mov     byte ptr [qs_flag], 0
    sti
    mov     cx, 0xFFFF
11: cmp     byte ptr [qs_flag], 0
    jne     12f
    loop    11b
    jmp     9b
12: cli
    cmp     byte ptr [qs_kind], 1
    jne     13f
    mov     dx, 0x188
    mov     ax, 0x3027
    call    mk_oput
13: sti
    mov     bx, offset qs_b
    call    qs_w
    mov     dx, ax
    movzx   eax, word ptr [qs_p0]
    call    pit_sub
    xor     bx, bx
    call    tr_put
    push    dx
    mov     bx, offset qs_e
    call    qs_w
    pop     dx
    xchg    ax, dx
    movzx   eax, ax
    call    pit_sub
    mov     bx, 1
    call    tr_put
    call    tr_next
    pop     cx
    dec     cx
    jnz     4b
    call    qs_unhook
    pop     si
    mov     word ptr [tr_names], offset qs_tn
    mov     cx, 2
    call    tr_print
    jmp     qs_latctl
14: call    qs_unhook
    pop     si
    mov     word ptr [tr_names], offset qs_tn
    mov     cx, 2
    jmp     tr_print

/* qs_latctl: SI = tag: the same window with no interrupt (T IRQS <tag>_CTL): PIT p0, STI,
 * then qs_isr entered by pushf/push cs/call (the frame an INT pushes), so lat_pit holds the
 * two 0x71 reads after p0's latch, the instructions and the handler's latch OUT, and lat - CTL
 * is what the request-to-entry path adds. The EOIs it writes find no request in service. */
qs_latctl:
    push    si
    call    tr_reset
    mov     cx, QS_TRIALS
1:  push    cx
    cli
    call    pit_read
    mov     word ptr [qs_p0], ax
    mov     byte ptr [qs_flag], 0
    sti
    pushf
    push    cs
    call    qs_isr
    mov     bx, offset qs_b
    call    qs_w
    mov     dx, ax
    movzx   eax, word ptr [qs_p0]
    call    pit_sub
    xor     bx, bx
    call    tr_put
    push    dx
    mov     bx, offset qs_e
    call    qs_w
    pop     dx
    xchg    ax, dx
    movzx   eax, ax
    call    pit_sub
    mov     bx, 1
    call    tr_put
    call    tr_next
    pop     cx
    loop    1b
    pop     si
    mov     word ptr [tag_sfx], offset qs_sctl
    mov     word ptr [tr_names], offset qs_tn
    mov     cx, 2
    call    tr_print
    mov     word ptr [tag_sfx], 0
    ret
qs_sctl:    .asciz "_CTL"

/* qs_unhook: the source masked again, the IMRs as found, the vector put back */
qs_unhook:
    cli
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    cmp     byte ptr [qs_hook], 0
    je      1f
    mov     bx, word ptr [qs_vecn]
    mov     eax, dword ptr [qs_vold]
    call    mk_vput
    mov     byte ptr [qs_hook], 0
    sti
    mov     si, word ptr [qs_vname]
    call    mk_rsv
1:  sti
    ret

/* ---------------------------------------------------------------- calendar phase */
/* qs_fall: IF = 0; EAX = ARTIC at the next 1 -> 0 of the slave IRR bit 7; 0 when none came */
qs_fall:
    push    ecx
    push    bx
    mov     ecx, 300000
1:  in      al, 0x08
    test    al, 0x80
    jnz     2f
    dec     ecx
    jnz     1b
    jmp     4f
2:  in      al, 0x08
    test    al, 0x80
    jz      3f
    dec     ecx
    jnz     2b
4:  xor     eax, eax
    pop     bx
    pop     ecx
    ret
3:  call    artic_read
    pop     bx
    pop     ecx
    ret

/* qs_calrow: AL = cfg, AH = 0 (W) / 1 (D) */
qs_calrow:
    mov     word ptr [qs_ck], ax
    call    mk_rearm
    mov     si, offset qs_tcal
    mov     ax, 0x0128
    call    row_mark
    xor     ebx, ebx
1:  call    wd_check
    cli
    mov     dx, 0x0128
    mov     al, 0x80
    out     dx, al
    call    mk_irrs
    call    qs_fall
    test    eax, eax
    jz      5f
    mov     dword ptr [qs_t0], eax
    movzx   ecx, bx
    imul    ecx, ecx, T_1MS
2:  mov     eax, dword ptr [qs_t0]
    call    artic_since
    cmp     eax, ecx
    jb      2b
    mov     dx, 0x0128
    mov     al, byte ptr [qs_ck]
    cmp     byte ptr [qs_ck+1], 0
    je      3f
    and     al, 0x7F
    out     dx, al
    mov     al, byte ptr [qs_ck]
3:  out     dx, al
    call    artic_read
    mov     dword ptr [qs_t0], eax
    call    qs_fall
    test    eax, eax
    jz      5f
    mov     ecx, eax
    sub     eax, dword ptr [qs_t0]
    and     eax, 0x00FFFFFF
    mov     dword ptr [qs_w2f + ebx*4], eax
    call    qs_fall
    test    eax, eax
    jz      5f
    sub     eax, ecx
    and     eax, 0x00FFFFFF
    mov     dword ptr [qs_f2f + ebx*4], eax
    jmp     6f
5:  mov     dword ptr [qs_w2f + ebx*4], 0
    mov     dword ptr [qs_f2f + ebx*4], 0
6:  sti
    inc     bx
    cmp     bx, 16
    jb      1b
    mov     si, offset qs_tcal
    call    mk_x
    PS      " cfg="
    mov     al, byte ptr [qs_ck]
    call    out_x2
    PS      " k="
    mov     al, 'W'
    cmp     byte ptr [qs_ck+1], 0
    je      7f
    mov     al, 'D'
7:  call    out_c
    mov     si, offset qs_kw2f
    mov     bx, offset qs_w2f
    mov     cx, 16
    call    mk_decs
    mov     si, offset qs_kf2f
    mov     bx, offset qs_f2f
    call    mk_decs
    jmp     out_nl

/* ---------------------------------------------------------------- the section */
sec_irqs:
    mov     si, offset nm_irqs
    mov     eax, WD_20S
    mov     bx, offset qs_exit
    call    sec_begin
    xor     ax, ax
    mov     byte ptr [qs_pitw], al
    mov     byte ptr [qs_hook], al
    mov     byte ptr [qs_calw], al
    mov     byte ptr [qs_opnw], al
    test    byte ptr [imr_m_save], 1
    jnz     1f
    mov     si, offset qs_irq0use
    call    skip_line
    jmp     qs_end
1:  mov     dx, 0x0128
    in      al, dx
    mov     byte ptr [qs_v128], al
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_m="
    in      al, 0x02
    call    out_x2
    PS      " imr_s="
    in      al, 0x0A
    call    out_x2
    PS      " p128="
    mov     al, byte ptr [qs_v128]
    call    out_x2
    PS      " pit_order="
    movzx   eax, byte ptr [pit_swap]
    call    out_d
    call    out_nl
    /* PIT */
    call    qs_prl
    mov     si, offset qs_modes
2:  lodsb
    cmp     al, 0xFF
    je      3f
    push    si
    call    qs_pmode
    pop     si
    jmp     2b
3:  mov     si, offset qs_tm3a
    mov     ax, 0x1001
    call    qs_pm3
    mov     si, offset qs_tm3b
    mov     ax, 0x1000
    call    qs_pm3
    cli
    mov     eax, dword ptr [pit_mod]
    call    mk_pit0
    sti
    /* entry latency */
    call    mk_rearm
    mov     word ptr [qs_vecn], 0x0A*4
    mov     word ptr [qs_vname], offset qs_v0a
    mov     word ptr [qs_vec], 0x0064
    mov     byte ptr [qs_kind], 0
    mov     byte ptr [qs_slv], 0
    mov     byte ptr [qs_bit], 0x04
    mov     bx, 0x0A*4
    mov     si, offset qs_tl2
    call    qs_lat
    mov     dx, 0x188
    in      al, dx
    cmp     al, 0xFF
    je      4f
    call    mk_drv60
    jc      41f
    mov     byte ptr [qs_opnw], 1
    mov     word ptr [qs_vecn], 0x14*4
    mov     word ptr [qs_vname], offset qs_v14
    mov     word ptr [qs_vec], 0x0188
    mov     byte ptr [qs_kind], 1
    mov     byte ptr [qs_slv], 1
    mov     byte ptr [qs_bit], 0x10
    mov     bx, 0x14*4
    mov     si, offset qs_tl12
    call    qs_lat
    jmp     5f
4:  mov     si, offset mk_absent
    call    skip_line
    jmp     5f
41: mov     si, offset mk_tsr
    call    skip_line
5:  mov     byte ptr [qs_calw], 1
    mov     dx, 0x0128
    mov     al, 0x80
    out     dx, al
    mov     word ptr [qs_vecn], 0x17*4
    mov     word ptr [qs_vname], offset qs_v17
    mov     word ptr [qs_vec], 0x0128
    mov     byte ptr [qs_kind], 2
    mov     byte ptr [qs_slv], 1
    mov     byte ptr [qs_bit], 0x80
    mov     bx, 0x17*4
    mov     si, offset qs_tl15
    call    qs_lat
    /* calendar phase: IR7 masked, only sampled */
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x80
    out     0x0A, al
    sti
    mov     si, offset qs_cfgs
6:  lodsb
    cmp     al, 0xFF
    je      qs_exit
    push    si
    push    ax
    xor     ah, ah
    call    qs_calrow
    pop     ax
    mov     ah, 1
    call    qs_calrow
    pop     si
    jmp     6b
qs_exit:
    call    sec_disarm
    call    qs_unhook
    cli
    cmp     byte ptr [qs_opnw], 0
    je      1f
    mov     dx, 0x188
    mov     ax, 0x3027
    call    mk_oput
1:  cmp     byte ptr [qs_calw], 0
    je      2f
    mov     dx, 0x0128
    mov     al, byte ptr [qs_v128]
    and     al, 0xEF
    out     dx, al
    in      al, dx
2:  mov     al, 0x0A
    out     0x00, al
    out     0x08, al
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    sti
    cmp     byte ptr [qs_pitw], 0
    je      3f
    mov     si, offset mk_pitch0
    call    mk_pitdef
3:  mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
    mov     dx, 0x0A
    mov     al, byte ptr [imr_s_save]
    mov     si, offset mk_imrs
    call    rs_port8
    cmp     byte ptr [qs_calw], 0
    je      4f
    mov     dx, 0x0128
    in      al, dx
    mov     ah, al
    and     ah, 0xEF
    mov     al, byte ptr [qs_v128]
    and     al, 0xEF
    mov     si, offset qs_n128
    call    mk_rs8
4:  cmp     byte ptr [qs_opnw], 0
    je      5f
    mov     si, offset qs_nopn
    mov     eax, 0x30
    call    rs_default
5:  mov     si, offset mk_ocw3
    mov     eax, 0x0A
    call    rs_default
qs_end:
    call    sec_end
    ret

    VARS
    .p2align 2
qs_t0:      .long 0
qs_vold:    .long 0
qs_d:       .space 40
qs_w2f:     .space 64
qs_f2f:     .space 64
qs_c:       .space 24
qs_vecn:    .word 0
qs_vname:   .word 0
qs_vec:     .word 0
qs_p0:      .word 0
qs_b:       .word 0
qs_e:       .word 0
qs_ck:      .word 0
qs_st:      .space 4
qs_m:       .byte 0
qs_kind:    .byte 0
qs_slv:     .byte 0
qs_bit:     .byte 0
qs_flag:    .byte 0
qs_hook:    .byte 0
qs_pitw:    .byte 0
qs_calw:    .byte 0
qs_opnw:    .byte 0
qs_v128:    .byte 0
    ENDVARS
