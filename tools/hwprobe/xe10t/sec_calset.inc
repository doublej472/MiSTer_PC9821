/* sec_calset.inc - /CALSET (XE10M.COM): the uPD4990A TIME SET folds (plan K5.9). It SETS the
 * clock and puts it back at its exit (also after a watchdog abort): the time read at the start
 * (on a seconds edge) advanced by the ARTIC time elapsed, set on a whole-second boundary, the
 * date carried. Run it as the kit's last step. The calendar I/O is the ITF's serial sequence
 * as tools/hwprobe/xe10z/xe10z.s cal_read6/cal_set/cal_send carry it; times are in wire order
 * sec min hour day mon|wday year.
 *
 * T0: the clock as found, read just after a seconds edge. A clock whose seconds do not move in
 *   1.3 s, or that reads all FF or a non-BCD time, is refused (SKIP, nothing written).
 * FOLD set=<pattern>: the BASE (10:00:00 10 Oct 2010, weekday 1) set, then the pattern, read
 *   at once (r0) and 1.1 s later (r1): seconds units B-E, minute tens 7-F, hours 25-3F, month
 *   E-F, weekday 8-F, year tens B-F and units A-F (docs/probes/XE10Z-XE10.TXT:234-247 `CAL
 *   set=` has the rest).
 * TICK: BASE set, the seconds polled: ARTIC ticks from the set to the first change, 6 times.
 * OP op=0..E: BASE set, the serial opcode, 48 clocks read raw (no TIME READ first), the IRQ15
 *   falls in 100 ms at 0x128 = 80 (IR7 masked, sampled), then a TIME READ; TP back to 64 Hz
 *   (opcode 4) and register hold (0) after each. Opcode F (test mode) is left out.
 * PPM: the clock's seconds against the ARTIC over about 300 s, edge to edge.
 * RESTORE: X CALSET RESTORE t0= secs= set= r=, and a RESTORE line (set against the read).
 */
    .equ QC_1100MS, 337920
    .equ QC_PPMS,   300

tc_calset:  .asciz "W: 20 (calendar serial: TIME SET, TIME READ, opcodes 0-E), 128 (80, as found after), IMR_S bit 7; the clock is set back to T0 + elapsed"
nm_calset:  .asciz "CALSET"
qc_dead:    .asciz "cal_dead"
qc_bad:     .asciz "cal_invalid"
qc_tt0:     .asciz "T0"
qc_tfold:   .asciz "FOLD"
qc_ttick:   .asciz "TICK"
qc_top:     .asciz "OP"
qc_tppm:    .asciz "PPM"
qc_trs:     .asciz "RESTORE"
qc_kt:      .asciz "t"
qc_kset:    .asciz "set"
qc_kr0:     .asciz "r0"
qc_kr1:     .asciz "r1"
qc_kr:      .asciz "r"
qc_kraw:    .asciz "raw"
qc_kt0:     .asciz "t0"
qc_kart:    .asciz "art"
qc_ksec:    .asciz "secs"
qc_nclk:    .asciz "CAL_CLOCK"
qc_ntp:     .asciz "CAL_TP64"
qc_n128:    .asciz "P128"
qc_base:    .byte 0x00, 0x00, 0x10, 0x10, 0xA1, 0x10
qc_pat:     .byte 0x1B, 0x30, 0x12, 0x15, 0x63, 0x20
            .byte 0x1C, 0x30, 0x12, 0x15, 0x63, 0x20
            .byte 0x1D, 0x30, 0x12, 0x15, 0x63, 0x20
            .byte 0x1E, 0x30, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0x70, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0x80, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0x90, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0xA0, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0xB0, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0xC0, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0xD0, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0xE0, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0xF0, 0x12, 0x15, 0x63, 0x20
            .byte 0x00, 0x30, 0xE3, 0x15, 0x63, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0xE3, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0xF3, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0x68, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0x69, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0x6A, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0x6B, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0x6C, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0x6D, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0x6E, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0x6F, 0x20
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0xB0
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0xC0
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0xD0
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0xE0
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0xF0
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0x2A
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0x2B
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0x2C
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0x2D
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0x2E
            .byte 0x00, 0x30, 0x12, 0x15, 0x63, 0x2F
            .byte 0xEE
qc_hrs:     .byte 0x25, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E, 0x2F
            .byte 0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B
            .byte 0x3C, 0x3D, 0x3E, 0x3F, 0xEE
qc_dim:     .byte 0x31, 0x28, 0x31, 0x30, 0x31, 0x30, 0x31, 0x31, 0x30, 0x31, 0x30, 0x31

/* ---------------------------------------------------------------- the serial calendar */
qc_wt:                                  /* the ITF's bit delay: three writes to 0x5F */
    push    ax
    xor     al, al
    out     0x5F, al
    out     0x5F, al
    out     0x5F, al
    pop     ax
    ret

qc_bit:                                 /* AL = 0x07 / 0x27 (data): out, wait, clock, wait */
    out     0x20, al
    call    qc_wt
    or      al, 0x10
    out     0x20, al
    jmp     qc_wt

/* qc_send: AH = 4-bit opcode, LSB first, then STB */
qc_send:
    push    ax
    push    cx
    mov     cx, 4
1:  shr     ah, 1
    mov     al, 0x07
    jae     2f
    mov     al, 0x27
2:  call    qc_bit
    loop    1b
    mov     al, 0x07
    out     0x20, al
    call    qc_wt
    mov     al, 0x0F
    out     0x20, al
    call    qc_wt
    mov     al, 0x07
    out     0x20, al
    call    qc_wt
    pop     cx
    pop     ax
    ret

/* qc_clk: DI = CX bytes <- DATA OUT (0x33 bit 0) over CX*8 clocks, LSB first */
qc_clk:
    push    ax
    push    bx
    push    cx
1:  mov     bx, 8
    xor     ah, ah
2:  in      al, 0x33
    shr     al, 1
    rcr     ah, 1
    mov     al, 0x17
    out     0x20, al
    call    qc_wt
    mov     al, 0x07
    out     0x20, al
    call    qc_wt
    dec     bx
    jnz     2b
    mov     byte ptr [di], ah
    inc     di
    loop    1b
    pop     cx
    pop     bx
    pop     ax
    ret

/* qc_read: DI = CX bytes <- TIME READ, SHIFT, the ITF's settle (36 writes to 0x5F), clocks */
qc_read:
    push    ax
    push    cx
    push    di
    pushf
    cli
    mov     ah, 3
    call    qc_send
    mov     ah, 1
    call    qc_send
    push    cx
    mov     cx, 0x24
    xor     al, al
1:  out     0x5F, al
    loop    1b
    pop     cx
    call    qc_clk
    popf
    pop     di
    pop     cx
    pop     ax
    ret

qc_read6:                               /* DI = 6 bytes */
    push    cx
    mov     cx, 6
    call    qc_read
    pop     cx
    ret

qc_rsec:                                /* AL = the seconds byte */
    push    cx
    push    di
    mov     di, offset qc_tmp
    mov     cx, 1
    call    qc_read
    mov     al, byte ptr [qc_tmp]
    pop     di
    pop     cx
    ret

/* qc_set: SI = 6 bytes: SHIFT, 48 bits LSB first, TIME SET, REGISTER HOLD */
qc_set:
    push    ax
    push    bx
    push    cx
    push    si
    pushf
    cli
    mov     byte ptr [qc_wrote], 1
    mov     ah, 1
    call    qc_send
    mov     bx, 6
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

/* ---------------------------------------------------------------- elapsed time */
qc_tick:                                /* qc_el += ARTIC ticks since the last call */
    push    eax
    push    ebx
    call    artic_read
    mov     ebx, eax
    sub     eax, dword ptr [qc_last]
    and     eax, 0x00FFFFFF
    add     dword ptr [qc_el], eax
    mov     dword ptr [qc_last], ebx
    pop     ebx
    pop     eax
    ret

/* qc_wait: ECX = ticks (< 50 s); the elapsed count and the watchdog kept */
qc_wait:
    push    eax
    push    ebx
    call    qc_tick
    mov     ebx, dword ptr [qc_last]
1:  call    wd_check
    call    artic_read
    sub     eax, ebx
    and     eax, 0x00FFFFFF
    cmp     eax, ecx
    jb      1b
    call    qc_tick
    pop     ebx
    pop     eax
    ret

/* qc_edge: wait for the seconds byte to change (bounded 1.3 s); CF = 1 when it did not.
 * EAX = ARTIC just after the change was seen. */
qc_edge:
    push    bx
    call    qc_tick
    call    qc_rsec
    mov     bl, al
    mov     eax, 399360
    call    dl_start
1:  call    qc_rsec
    cmp     al, bl
    jne     2f
    call    dl_check
    jnc     1b
    pop     bx
    stc
    ret
2:  call    artic_read
    call    qc_tick
    pop     bx
    clc
    ret

/* ---------------------------------------------------------------- BCD arithmetic */
qc_inc:                                 /* AL = BCD + 1 */
    add     al, 1
    daa
    ret

/* qc_add1s: qc_rs += 1 s, carried through the date (the month is mon|wday's high nibble) */
qc_add1s:
    push    ax
    push    bx
    mov     al, byte ptr [qc_rs]
    call    qc_inc
    mov     byte ptr [qc_rs], al
    cmp     al, 0x60
    jb      9f
    mov     byte ptr [qc_rs], 0
    mov     al, byte ptr [qc_rs+1]
    call    qc_inc
    mov     byte ptr [qc_rs+1], al
    cmp     al, 0x60
    jb      9f
    mov     byte ptr [qc_rs+1], 0
    mov     al, byte ptr [qc_rs+2]
    call    qc_inc
    mov     byte ptr [qc_rs+2], al
    cmp     al, 0x24
    jb      9f
    mov     byte ptr [qc_rs+2], 0
    mov     al, byte ptr [qc_rs+4]
    mov     ah, al
    and     ah, 0xF0
    and     al, 0x0F
    inc     al
    cmp     al, 7
    jb      1f
    xor     al, al
1:  or      al, ah
    mov     byte ptr [qc_rs+4], al
    mov     al, byte ptr [qc_rs+3]
    call    qc_inc
    mov     byte ptr [qc_rs+3], al
    movzx   bx, byte ptr [qc_rs+4]
    shr     bx, 4
    dec     bx
    mov     ah, byte ptr [qc_dim + bx]
    cmp     bx, 1
    jne     2f
    mov     bl, byte ptr [qc_rs+5]
    mov     bh, bl
    shr     bh, 4
    and     bl, 0x0F
    mov     al, bh
    shl     al, 1
    add     al, bl
    test    al, 3
    jnz     2f
    mov     ah, 0x29
2:  mov     al, byte ptr [qc_rs+3]
    cmp     al, ah
    jbe     9f
    mov     byte ptr [qc_rs+3], 1
    mov     al, byte ptr [qc_rs+4]
    add     al, 0x10
    cmp     al, 0xD0
    jb      3f
    and     al, 0x0F
    or      al, 0x10
    mov     byte ptr [qc_rs+4], al
    mov     al, byte ptr [qc_rs+5]
    call    qc_inc
    mov     byte ptr [qc_rs+5], al
    jmp     9f
3:  mov     byte ptr [qc_rs+4], al
9:  pop     bx
    pop     ax
    ret

/* qc_valid: CF = 1 unless qc_t0 is a BCD time and date */
qc_valid:
    push    ax
    push    bx
    push    si
    mov     si, offset qc_lim
    xor     bx, bx
1:  mov     al, byte ptr [qc_t0 + bx]
    cmp     bx, 4
    jne     2f
    mov     ah, al
    shr     ah, 4
    jz      8f
    cmp     ah, 12
    ja      8f
    and     al, 0x0F
    cmp     al, 6
    ja      8f
    jmp     3f
2:  mov     ah, al
    and     ah, 0x0F
    cmp     ah, 9
    ja      8f
    cmp     al, byte ptr [si + bx]
    jae     8f
3:  inc     bx
    cmp     bx, 6
    jb      1b
    pop     si
    pop     bx
    pop     ax
    clc
    ret
8:  pop     si
    pop     bx
    pop     ax
    stc
    ret
qc_lim:     .byte 0x60, 0x60, 0x24, 0x32, 0x00, 0xA0

/* ---------------------------------------------------------------- rows */
/* qc_fold: SI = the pattern */
qc_fold:
    call    mk_rearm
    push    si
    mov     si, offset qc_tfold
    mov     ax, 0x0020
    call    row_mark
    mov     si, offset qc_base
    call    qc_set
    pop     si
    call    qc_set
    mov     di, offset qc_r0
    call    qc_read6
    mov     ecx, QC_1100MS
    call    qc_wait
    mov     di, offset qc_r1
    call    qc_read6
    push    si
    mov     si, offset qc_tfold
    call    mk_x
    pop     bx
    push    bx
    mov     cx, 6
    mov     si, offset qc_kset
    call    mk_hexs
    mov     si, offset qc_kr0
    mov     bx, offset qc_r0
    call    mk_hexs
    mov     si, offset qc_kr1
    mov     bx, offset qc_r1
    call    mk_hexs
    call    out_nl
    pop     si
    ret

/* qc_falls: EAX = the IRQ15 falls (slave IRR bit 7, IR7 masked) in 100 ms, sampled at IF=0 */
qc_falls:
    push    bx
    push    ecx
    push    dx
    pushf
    cli
    mov     dx, 0x0128
    mov     al, 0x80
    out     dx, al
    call    mk_irrs
    mov     bl, al
    xor     ecx, ecx
    mov     eax, T_100MS
    call    dl_start
1:  mov     dx, 256
2:  in      al, 0x08
    xor     bl, al
    test    bl, 0x80
    jz      3f
    test    al, 0x80
    jnz     3f
    inc     ecx
3:  mov     bl, al
    dec     dx
    jnz     2b
    call    dl_check
    jnc     1b
    popf
    mov     eax, ecx
    pop     dx
    pop     ecx
    pop     bx
    ret

qc_ops:
    xor     ah, ah
1:  push    ax
    call    mk_rearm
    mov     si, offset qc_top
    mov     ax, 0x0020
    call    row_mark
    mov     si, offset qc_base
    call    qc_set
    pop     ax
    push    ax
    pushf
    cli
    call    qc_send
    mov     di, offset qc_r0
    mov     cx, 6
    call    qc_clk
    popf
    call    qc_falls
    mov     dword ptr [qc_n], eax
    mov     di, offset qc_r1
    call    qc_read6
    mov     ah, 4                       /* TP = 64 Hz: the Xe10 BIOS power-on command (sec_audit.inc CAL) */
    call    qc_send
    xor     ah, ah
    call    qc_send
    mov     si, offset qc_top
    call    mk_x
    PS      " op="
    pop     ax
    push    ax
    mov     al, ah
    call    out_x2
    mov     cx, 6
    mov     si, offset qc_kraw
    mov     bx, offset qc_r0
    call    mk_hexs
    PS      " falls="
    mov     eax, dword ptr [qc_n]
    call    out_d
    mov     si, offset qc_kr
    mov     bx, offset qc_r1
    call    mk_hexs
    call    out_nl
    pop     ax
    inc     ah
    cmp     ah, 0x0F
    jb      1b
    ret

qc_ticks:
    mov     si, offset qc_ttick
    mov     ax, 0x0020
    call    row_mark
    xor     bx, bx
1:  call    mk_rearm
    mov     si, offset qc_base
    call    qc_set
    call    artic_read
    mov     dword ptr [qc_ta], eax
    mov     eax, 399360
    call    dl_start
    xor     edx, edx
2:  call    qc_rsec
    test    al, al
    jnz     3f
    call    dl_check
    jnc     2b
    jmp     4f
3:  mov     eax, dword ptr [qc_ta]
    call    artic_since
    mov     edx, eax
4:  mov     dword ptr [qc_d + bx], edx
    add     bx, 4
    cmp     bx, 24
    jb      1b
    mov     si, offset qc_ttick
    call    mk_x
    mov     si, offset qc_kt
    mov     bx, offset qc_d
    mov     cx, 6
    call    mk_decs
    jmp     out_nl

qc_hms:                                 /* BX = 3 BCD bytes sec min hour -> EAX seconds */
    push    ecx
    push    edx
    xor     eax, eax
    mov     cx, 3
    add     bx, 2
1:  imul    eax, eax, 60
    movzx   edx, byte ptr [bx]
    push    eax
    mov     al, dl
    shr     al, 4
    mov     ah, 10
    mul     ah
    and     dl, 0x0F
    add     al, dl
    movzx   edx, al
    pop     eax
    add     eax, edx
    dec     bx
    loop    1b
    pop     edx
    pop     ecx
    ret

qc_ppm:
    call    mk_rearm
    mov     si, offset qc_tppm
    mov     ax, 0x0020
    call    row_mark
    call    qc_edge
    jc      8f
    mov     ebx, dword ptr [qc_el]
    mov     dword ptr [qc_ppm0], ebx
    mov     di, offset qc_r0
    call    qc_read6
    mov     cx, QC_PPMS / 10
1:  push    cx
    call    mk_rearm
    mov     ecx, 3072000
    call    qc_wait
    pop     cx
    loop    1b
    call    mk_rearm
    call    qc_edge
    jc      8f
    mov     di, offset qc_r1
    call    qc_read6
    mov     eax, dword ptr [qc_el]
    sub     eax, dword ptr [qc_ppm0]
    mov     dword ptr [qc_n], eax
    mov     bx, offset qc_r1
    call    qc_hms
    mov     edx, eax
    mov     bx, offset qc_r0
    call    qc_hms
    sub     edx, eax
    jns     2f
    add     edx, 86400
2:  mov     si, offset qc_tppm
    call    mk_x
    mov     cx, 6
    mov     si, offset qc_kr0
    mov     bx, offset qc_r0
    call    mk_hexs
    mov     si, offset qc_kr1
    mov     bx, offset qc_r1
    call    mk_hexs
    mov     eax, edx
    mov     si, offset qc_ksec
    call    out_kd
    mov     eax, dword ptr [qc_n]
    mov     si, offset qc_kart
    call    out_kd
    jmp     out_nl
8:  mov     si, offset qc_dead
    jmp     skip_line

/* ---------------------------------------------------------------- the section */
sec_calset:
    mov     si, offset nm_calset
    mov     eax, WD_20S
    mov     bx, offset qc_exit
    call    sec_begin
    xor     al, al
    mov     byte ptr [qc_wrote], al
    mov     byte ptr [qc_armd], al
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
    mov     dword ptr [qc_el], 0
    mov     di, offset qc_t0
    call    qc_read6
    call    qc_valid
    jnc     2f
    mov     si, offset qc_tt0
    call    mk_x
    mov     si, offset qc_kt0
    mov     bx, offset qc_t0
    mov     cx, 6
    call    mk_hexs
    call    out_nl
    mov     si, offset qc_bad
    call    skip_line
    jmp     qc_end
1:  mov     si, offset qc_dead
    call    skip_line
    jmp     qc_end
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
    call    out_nl
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x80
    out     0x0A, al
    sti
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
5:  call    qc_ticks
    call    qc_ops
    call    qc_ppm
qc_exit:
    call    sec_disarm
    cmp     byte ptr [qc_armd], 0
    je      qc_end
    cmp     byte ptr [qc_wrote], 0
    je      6f
    /* T0 + elapsed, set on a whole second */
    call    qc_tick
    mov     eax, dword ptr [qc_el]
    xor     edx, edx
    mov     ecx, 307200
    div     ecx
    inc     eax
    mov     dword ptr [qc_n], eax
    mul     ecx
    mov     dword ptr [qc_ta], eax
    push    cs
    pop     es
    mov     si, offset qc_t0
    mov     di, offset qc_rs
    mov     cx, 6
    rep     movsb
    mov     ecx, dword ptr [qc_n]
1:  call    qc_add1s
    dec     ecx
    jnz     1b
2:  call    qc_tick
    mov     eax, dword ptr [qc_el]
    cmp     eax, dword ptr [qc_ta]
    jb      2b
    mov     si, offset qc_rs
    call    qc_set
    mov     ah, 4                       /* TP = 64 Hz: the Xe10 BIOS power-on command (sec_audit.inc CAL) */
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
    mov     eax, dword ptr [qc_n]
    mov     si, offset qc_ksec
    call    out_kd
    mov     si, offset qc_kset
    mov     bx, offset qc_rs
    call    mk_hexs
    mov     si, offset qc_kr
    mov     bx, offset qc_r0
    call    mk_hexs
    call    out_nl
    mov     eax, dword ptr [qc_rs]
    mov     edx, dword ptr [qc_r0]
    mov     si, offset qc_nclk
    push    bx
    push    cx
    mov     cx, 0x0208
    mov     bl, 3
    call    rs_line
    pop     cx
    pop     bx
    mov     si, offset qc_ntp
    mov     eax, 4
    call    rs_default
6:  cli
    mov     dx, 0x0128
    mov     al, byte ptr [qc_v128]
    and     al, 0xEF
    out     dx, al
    in      al, dx
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    mov     al, 0x0A
    out     0x08, al
    sti
    mov     dx, 0x0128
    in      al, dx
    mov     ah, al
    and     ah, 0xEF
    mov     al, byte ptr [qc_v128]
    and     al, 0xEF
    mov     si, offset qc_n128
    call    mk_rs8
    mov     dx, 0x0A
    mov     al, byte ptr [imr_s_save]
    mov     si, offset mk_imrs
    call    rs_port8
qc_end:
    call    sec_end
    ret

    VARS
    .p2align 2
qc_last:    .long 0
qc_el:      .long 0
qc_ppm0:    .long 0
qc_ta:      .long 0
qc_n:       .long 0
qc_d:       .space 24
qc_t0:      .space 8
qc_rs:      .space 8
qc_r0:      .space 8
qc_r1:      .space 8
qc_hp:      .space 8
qc_tmp:     .space 2
qc_wrote:   .byte 0
qc_armd:    .byte 0
qc_v128:    .byte 0
    ENDVARS
