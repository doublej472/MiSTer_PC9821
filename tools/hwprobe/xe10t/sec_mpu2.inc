/* sec_mpu2.inc - /MPU2 (XE10M.COM): the MPU-PC98's tempo law, its DRR busy per byte, and the
 * clock-to-host dither phase over 0xE7/0x95/0xFF repeats (plan K12.8). The card at 0xE0D0/0xE0D2
 * is polled; its IRQ (master IR6, XE10Z's /MPU) is masked. SKIP when 0xE0D2 reads FF ten times
 * over 10 ms (no card). Every row starts with a reset (0xFF: tempo 100, timebase 120).
 *
 * RATE <tag>: the setup commands, 0x95 (clock to host on), 1 s of the data port: n = FD bytes,
 *   oth = any other byte, span = ARTIC from the first FD to the last, d = the first 8 intervals;
 *   0x94 after. T050/T100/T200/T250: E7 08, E0 32/64/C8/FA; TB48/TB192: E7 08, E0 64, C2/C8;
 *   E8/E9: E7 08, E0 64, then E8 40 / E9 40 (acks printed).
 * FIFO: UART mode (0x3F), a 200-byte SysEx to ID 7D (F0 7D 00..7F.. F7) written with DRR (0xE0D2
 *   bit 6) polled before each byte: w = PIT counts of each of the first 32 waits, `T MPU2
 *   WAIT` over bytes 32-94 (63 waits), fb = the first byte that found DRR set, art = the whole
 *   stream; then 0xFF (no ACK expected in UART mode: 100 ms) and 0xFF again.
 * DITH: a reset, E7 05, an idle of 0, 0, 7, 13, 50 ms (i=0-4), 0 after a second reset (i=5),
 *   then 0 twice more (i=6, 7: the i=0 procedure repeated), 0x95, 16 FD intervals, 0x94. The
 *   rotation carries state from row to row, so each row also logs fd_pre (FD bytes read and
 *   dropped while waiting for the 0x95 ack), fd_post (dropped after 0x94: its ack wait and the
 *   drain), first (ARTIC from the 0x95 write to the first FD the row times, - for none) and gap
 *   (ARTIC from the previous row's 0x94 write to this row's 0x95 write; i=0: from FIFO's end).
 */
    .equ QM_DAT, 0xE0D0
    .equ QM_ST,  0xE0D2

tc_mpu2:    .asciz "W: E0D2 (FF 3F 94 95 E0 E7 E8 E9 C2 C8; reset after) E0D0 (E0/E7/E8/E9 data, a 200-byte SysEx to ID 7D in UART mode), IMR_M bit 6"
nm_mpu2:    .asciz "MPU2"
qm_none:    .asciz "no_card"
qm_trate:   .asciz "RATE"
qm_tfifo:   .asciz "FIFO"
qm_twait:   .asciz "WAIT"
qm_tdith:   .asciz "DITH"
qm_trst:    .asciz "RST"
qm_kack:    .asciz "ack"
qm_kd:      .asciz "d"
qm_kw:      .asciz "w"
qm_fw:      .asciz "wait_pit"
qm_tn:      .word qm_fw
qm_nrst:    .asciz "MPU_RESET"
/* rows: tag, then (byte, kind 0 = command / 1 = data) pairs, 0 ends */
qm_t050:    .asciz "T050"
qm_t100:    .asciz "T100"
qm_t200:    .asciz "T200"
qm_t250:    .asciz "T250"
qm_ttb48:   .asciz "TB48"
qm_ttb192:  .asciz "TB192"
qm_te8:     .asciz "E8"
qm_te9:     .asciz "E9"
qm_rows:
    .word qm_t050
    .byte 0xE7, 0, 0x08, 1, 0xE0, 0, 0x32, 1, 0, 0
    .word qm_t100
    .byte 0xE7, 0, 0x08, 1, 0xE0, 0, 0x64, 1, 0, 0
    .word qm_t200
    .byte 0xE7, 0, 0x08, 1, 0xE0, 0, 0xC8, 1, 0, 0
    .word qm_t250
    .byte 0xE7, 0, 0x08, 1, 0xE0, 0, 0xFA, 1, 0, 0
    .word qm_ttb48
    .byte 0xE7, 0, 0x08, 1, 0xE0, 0, 0x64, 1, 0xC2, 0, 0, 0
    .word qm_ttb192
    .byte 0xE7, 0, 0x08, 1, 0xE0, 0, 0x64, 1, 0xC8, 0, 0, 0
    .word qm_te8
    .byte 0xE7, 0, 0x08, 1, 0xE0, 0, 0x64, 1, 0xE8, 0, 0x40, 1, 0, 0
    .word qm_te9
    .byte 0xE7, 0, 0x08, 1, 0xE0, 0, 0x64, 1, 0xE9, 0, 0x40, 1, 0, 0
    .word 0
qm_idle:    .word 0, 0, 2150, 3994, 15360, 0, 0, 0, 0xFFFF

/* ---------------------------------------------------------------- the card */
/* qm_since: EAX = ARTIC ticks since [qm_t] */
qm_since:
    mov     eax, dword ptr [qm_t]
    jmp     artic_since

qm_mark:
    push    eax
    call    artic_read
    mov     dword ptr [qm_t], eax
    pop     eax
    ret

/* qm_drr: DRR (bit 6) clear within 100 ms; CF = 1 on the timeout */
qm_drr:
    push    eax
    push    dx
    call    qm_mark
    mov     dx, QM_ST
1:  in      al, dx
    test    al, 0x40
    jz      2f
    call    wd_check
    call    qm_since
    cmp     eax, T_100MS
    jb      1b
    pop     dx
    pop     eax
    stc
    ret
2:  pop     dx
    pop     eax
    clc
    ret

/* qm_cmd: AL = command -> AL = FE when acked within 100 ms (FD skipped), else 00 */
qm_cmd:
    push    dx
    push    ax
    call    qm_drr
    pop     ax
    mov     dx, QM_ST
    out     dx, al
    call    qm_mark
1:  in      al, dx
    test    al, 0x80
    jnz     2f
    mov     dx, QM_DAT
    in      al, dx
    mov     dx, QM_ST
    cmp     al, 0xFE
    je      3f
    cmp     al, 0xFD
    jne     2f
    inc     word ptr [qm_fdc]           /* an FD read and dropped before the ack */
2:  call    wd_check
    push    eax
    call    qm_since
    cmp     eax, T_100MS
    pop     eax
    jb      1b
    xor     al, al
3:  pop     dx
    ret

qm_data:                                /* AL -> the data port when DRR allows */
    push    dx
    call    qm_drr
    mov     dx, QM_DAT
    out     dx, al
    pop     dx
    ret

qm_drain:                               /* waiting bytes read and dropped, at most 64 */
    push    ax
    push    cx
    push    dx
    mov     cx, 64
1:  mov     dx, QM_ST
    in      al, dx
    test    al, 0x80
    jnz     2f
    mov     dx, QM_DAT
    in      al, dx
    cmp     al, 0xFD
    jne     3f
    inc     word ptr [qm_fdc]
3:  loop    1b
2:  pop     dx
    pop     cx
    pop     ax
    ret

qm_reset:                               /* AL = the reset's ack */
    call    qm_drain
    mov     al, 0xFF
    call    qm_cmd
    call    qm_drain
    ret

/* qm_fd: the data port for [qm_lim] ticks or until [qm_max] FD bytes -> qm_n FD bytes, qm_oth
 * others, qm_d the first 16 intervals, qm_span the first FD to the last */
qm_fd:
    pushad
    xor     ax, ax
    mov     word ptr [qm_n], ax
    mov     word ptr [qm_oth], ax
    mov     dword ptr [qm_span], 0
    call    artic_read
    mov     ebx, eax
1:  call    wd_check
    mov     eax, ebx
    call    artic_since
    cmp     eax, dword ptr [qm_lim]
    jae     5f
    mov     dx, QM_ST
    in      al, dx
    test    al, 0x80
    jnz     1b
    call    artic_read
    mov     esi, eax
    mov     dx, QM_DAT
    in      al, dx
    cmp     al, 0xFD
    je      2f
    inc     word ptr [qm_oth]
    jmp     1b
2:  mov     di, word ptr [qm_n]
    test    di, di
    jnz     3f
    mov     dword ptr [qm_t1], esi
    jmp     4f
3:  cmp     di, 16
    ja      4f
    mov     eax, esi
    sub     eax, dword ptr [qm_tl]
    and     eax, 0x00FFFFFF
    shl     di, 2
    mov     dword ptr [qm_d + di - 4], eax
4:  mov     dword ptr [qm_tl], esi
    inc     word ptr [qm_n]
    mov     ax, word ptr [qm_n]
    cmp     ax, word ptr [qm_max]
    jb      1b
5:  mov     eax, dword ptr [qm_tl]
    sub     eax, dword ptr [qm_t1]
    and     eax, 0x00FFFFFF
    cmp     word ptr [qm_n], 0
    jne     6f
    xor     eax, eax
6:  mov     dword ptr [qm_span], eax
    popad
    ret

/* ---------------------------------------------------------------- rows */
/* qm_rate: SI = a row of qm_rows -> SI past it */
qm_rate:
    call    mk_rearm
    push    si
    mov     si, word ptr [si]
    mov     ax, QM_ST
    call    row_mark
    pop     si
    call    qm_reset
    mov     byte ptr [qm_ack], al
    mov     word ptr [qm_s], si
    add     si, 2
    xor     bx, bx
1:  lodsw
    test    ax, ax
    jz      3f
    test    ah, ah
    jnz     2f
    call    qm_cmd
    mov     byte ptr [qm_ab + bx], al
    inc     bx
    jmp     1b
2:  call    qm_data
    jmp     1b
3:  push    si
    push    bx
    mov     al, 0x95
    call    qm_cmd
    mov     dword ptr [qm_lim], T_1S
    mov     word ptr [qm_max], 0xFFFF
    call    qm_fd
    mov     al, 0x94
    call    qm_cmd
    call    qm_drain
    mov     si, word ptr [qm_s]
    mov     si, word ptr [si]
    push    si
    mov     si, offset qm_trate
    call    mk_x
    call    out_sp
    pop     si
    call    out_s
    pop     cx
    mov     si, offset qm_kack
    mov     bx, offset qm_ab
    call    mk_hexs
    PS      " rst="
    mov     al, byte ptr [qm_ack]
    call    out_x2
    call    qm_pfd
    pop     si
    ret

qm_pfd:                                 /* " n= oth= span= d=" (up to 16 intervals) */
    PS      " n="
    movzx   eax, word ptr [qm_n]
    call    out_d
    PS      " oth="
    movzx   eax, word ptr [qm_oth]
    call    out_d
    PS      " span="
    mov     eax, dword ptr [qm_span]
    call    out_d
    movzx   cx, byte ptr [qm_nd]
    mov     ax, word ptr [qm_n]
    dec     ax
    jns     1f
    xor     ax, ax
1:  cmp     ax, cx
    jae     2f
    mov     cx, ax
2:  mov     si, offset qm_kd
    mov     bx, offset qm_d
    call    mk_decs
    jmp     out_nl

qm_fifo:
    call    mk_rearm
    mov     si, offset qm_tfifo
    mov     ax, QM_DAT
    call    row_mark
    call    qm_reset
    mov     al, 0x3F
    call    qm_cmd
    mov     byte ptr [qm_ack], al
    mov     byte ptr [qm_uart], 1
    mov     word ptr [qm_fb], 0xFFFF
    call    tr_reset
    call    artic_read
    mov     dword ptr [qm_t1], eax
    xor     bx, bx
1:  call    wd_check
    mov     al, 0xF0
    test    bx, bx
    jz      2f
    mov     al, 0x7D
    cmp     bx, 1
    je      2f
    mov     al, 0xF7
    cmp     bx, 199
    je      2f
    lea     ax, [bx - 2]
    and     al, 0x7F
2:  mov     byte ptr [qm_byte], al
    cli
    call    pit_read
    mov     si, ax
    mov     dx, QM_ST
    xor     cx, cx
3:  in      al, dx
    inc     cx
    test    al, 0x40
    jz      4f
    cmp     cx, 0xFFFF
    jb      3b
4:  call    pit_read
    mov     dx, QM_DAT
    push    ax
    mov     al, byte ptr [qm_byte]
    out     dx, al
    pop     ax
    sti
    cmp     cx, 1
    jbe     5f
    cmp     word ptr [qm_fb], 0xFFFF
    jne     5f
    mov     word ptr [qm_fb], bx
5:  movzx   edx, ax
    movzx   eax, si
    call    pit_sub
    cmp     bx, 32
    jae     6f
    push    bx
    shl     bx, 2
    mov     dword ptr [qm_w + bx], eax
    pop     bx
    jmp     7f
6:  cmp     bx, 95
    jae     7f
    push    bx
    xor     bx, bx
    call    tr_put
    call    tr_next
    pop     bx
7:  inc     bx
    cmp     bx, 200
    jb      1b
    mov     eax, dword ptr [qm_t1]
    call    artic_since
    mov     dword ptr [qm_span], eax
    call    qm_drr
    mov     al, 0xFF
    call    qm_cmd
    mov     byte ptr [qm_ab], al
    mov     byte ptr [qm_uart], 0
    call    qm_reset
    mov     byte ptr [qm_ab+1], al
    mov     si, offset qm_tfifo
    call    mk_x
    mov     al, byte ptr [qm_ack]
    mov     si, offset qm_kack
    call    mk_kx
    PS      " n=200 fb="
    mov     ax, word ptr [qm_fb]
    call    out_x4
    PS      " art="
    mov     eax, dword ptr [qm_span]
    call    out_d
    PS      " exit="
    mov     al, byte ptr [qm_ab]
    call    out_x2
    mov     al, byte ptr [qm_ab+1]
    call    out_x2
    mov     si, offset qm_kw
    mov     bx, offset qm_w
    mov     cx, 32
    call    mk_decs
    call    out_nl
    mov     word ptr [tr_names], offset qm_tn
    mov     si, offset qm_twait
    mov     cx, 1
    jmp     tr_print

qm_dith:
    mov     si, offset qm_idle
    xor     di, di
1:  lodsw
    cmp     ax, 0xFFFF
    je      9f
    push    si
    push    di
    mov     word ptr [qm_s], ax
    call    mk_rearm
    mov     si, offset qm_tdith
    mov     ax, QM_ST
    call    row_mark
    call    qm_reset
    mov     byte ptr [qm_ack], al
    pop     di
    push    di
    cmp     di, 5
    jne     2f
    call    qm_reset
2:  mov     al, 0xE7
    call    qm_cmd
    mov     al, 0x05
    call    qm_data
    movzx   eax, word ptr [qm_s]
    test    eax, eax
    jz      3f
    call    mk_wait
3:  mov     word ptr [qm_fdc], 0
    mov     al, 0x95
    call    qm_cmd
    mov     eax, dword ptr [qm_t]
    mov     dword ptr [qm_t95], eax     /* the 0x95 write */
    mov     ax, word ptr [qm_fdc]
    mov     word ptr [qm_fdp], ax
    mov     dword ptr [qm_lim], T_500MS
    mov     word ptr [qm_max], 17
    call    qm_fd
    mov     word ptr [qm_fdc], 0
    mov     al, 0x94
    call    qm_cmd
    call    qm_drain
    mov     si, offset qm_tdith
    call    mk_x
    PS      " i="
    pop     di
    push    di
    movzx   eax, di
    call    out_d
    PS      " idle="
    movzx   eax, word ptr [qm_s]
    call    out_d
    PS      " fd_pre="
    movzx   eax, word ptr [qm_fdp]
    call    out_d
    PS      " fd_post="
    movzx   eax, word ptr [qm_fdc]
    call    out_d
    PS      " first="
    cmp     word ptr [qm_n], 0
    jne     81f
    PS      "-"
    jmp     82f
81: mov     eax, dword ptr [qm_t1]
    sub     eax, dword ptr [qm_t95]
    and     eax, 0x00FFFFFF
    call    out_d
82:
    PS      " gap="
    mov     eax, dword ptr [qm_t95]
    sub     eax, dword ptr [qm_t94]
    and     eax, 0x00FFFFFF
    call    out_d
    mov     eax, dword ptr [qm_t]
    mov     dword ptr [qm_t94], eax     /* this row's 0x94 write */
    mov     byte ptr [qm_nd], 16
    call    qm_pfd
    mov     byte ptr [qm_nd], 8
    pop     di
    pop     si
    inc     di
    jmp     1b
9:  ret

/* ---------------------------------------------------------------- the section */
sec_mpu2:
    mov     si, offset nm_mpu2
    mov     eax, WD_20S
    mov     bx, offset qm_exit
    call    sec_begin
    xor     al, al
    mov     byte ptr [qm_ran], al
    mov     byte ptr [qm_uart], al
    mov     byte ptr [qm_nd], 8
    mov     si, offset qm_trst
    mov     ax, QM_ST
    call    row_mark
    mov     dx, QM_ST
    in      al, dx
    mov     byte ptr [qm_st0], al
    mov     cx, 10
1:  in      al, dx
    cmp     al, 0xFF
    jne     2f
    mov     eax, T_1MS
    call    mk_wait
    loop    1b
    mov     si, offset qm_none
    call    skip_line
    jmp     qm_end
2:  mov     byte ptr [qm_ran], 1
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x40
    out     0x02, al
    sti
    call    qm_reset
    mov     si, offset qm_trst
    call    mk_x
    mov     si, offset qm_kack
    call    mk_kx
    PS      " st0="
    mov     al, byte ptr [qm_st0]
    call    out_x2
    call    out_nl
    mov     si, offset qm_rows
3:  cmp     word ptr [si], 0
    je      4f
    call    qm_rate
    jmp     3b
4:  call    qm_fifo
    call    artic_read
    mov     dword ptr [qm_t94], eax
    call    qm_dith
qm_exit:
    call    sec_disarm
    cmp     byte ptr [qm_ran], 0
    je      qm_end
    cmp     byte ptr [qm_uart], 0
    je      1f
    mov     al, 0xFF
    call    qm_cmd
1:  mov     al, 0x94
    call    qm_cmd
    call    qm_reset
    cli
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    mov     si, offset qm_nrst
    mov     eax, 0xFF
    call    rs_default
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
qm_end:
    call    sec_end
    ret

    VARS
    .p2align 2
qm_t:       .long 0
qm_t1:      .long 0
qm_tl:      .long 0
qm_lim:     .long 0
qm_span:    .long 0
qm_t95:     .long 0
qm_t94:     .long 0
qm_d:       .space 64
qm_w:       .space 128
qm_n:       .word 0
qm_oth:     .word 0
qm_max:     .word 0
qm_s:       .word 0
qm_fb:      .word 0
qm_fdc:     .word 0
qm_fdp:     .word 0
qm_ab:      .space 4
qm_ack:     .byte 0
qm_st0:     .byte 0
qm_byte:    .byte 0
qm_nd:      .byte 0
qm_ran:     .byte 0
qm_uart:    .byte 0
    ENDVARS
