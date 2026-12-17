/* sec_kbdk.inc - /KBDK (XE10M.COM): keyboard command answers and byte time, the RS-232C and FIFO
 * UART reads, the printer port (plan K12.1, K12.2, K12.9, K12.10). Press no key. IRQ1 is masked
 * for the section and the 8251 polled; only command words (bit 6 clear) are written to 0x43:
 * 17, the BIOS's resting 16 (NP2kai bios/bios09.c:14 `iocore_out8(0x43, 0x16);`) with TxEN,
 * which a command byte needs (io/serial.c:45 `if (keybrd.cmd & 1) {`), and the keyboard reset
 * 3A, 32 (bios09.c:12-13 `// keyboard reset-high`, `// keyboard reset-low`).
 *
 * CMD<op>: 0x41 <- op; st0 = 0x43 at once, tx = PIT counts to TxRDY (0x43 bit 0), then every byte
 *   in 30 ms: b= the bytes, s= 0x43 before each, t= PIT counts from the write. 0x96 eight times
 *   (then `T KBDK GAP96 first= gap1= gap2=` from the trials that answered three bytes or more;
 *   the Xe10 answers 0x96 with one byte, FC, so there it prints no GAP96 row and the byte gaps
 *   are the t= of the 0x9F, 0x99 and P60 rows), 0x9F, 0x99, 0x9D then its parameter 60 (P60), and
 *   0x95, 0x9C, 0x9E, 0xA0 each followed by the keyboard reset (KRST: 3A, 32, 17 and what the
 *   keyboard sends in 50 ms), so a parameter they wait for is never sent.
 * SER: 0x30 twice, 0x32 four times, 0x130-0x135 twice each, as found (nothing written).
 * PRN: 0x40 0x42 0x44 as found, then seven times 0x40 <- 11 (DC1) with a PSTB pulse (0x46 <- 0E,
 *   0F: NP2kai bios/bios1a.c:33-34 `iocore_out8(0x46, 0x0e);`) and 0x42 read at once and 1 ms
 *   later.
 * RESTORE: 0x43 <- 3A 32 16 (bios09.c:12-14), the bytes then drained, IRQ1 as found; 0x46 <- 0F
 * (bios1a.c:66 `// PSTB inactive`), 0x40 <- its read.
 */
tc_kbdk:    .asciz "W: 43 (17, 3A 32 17, then 3A 32 16), 41 (96 9F 99 9D 60 95 9C 9E A0), 40 (11, as read after) 46 (0E/0F), IMR_M bit 1; R: 41 43 30 32 130-135 40 42 44"
nm_kbdk:    .asciz "KBDK"
qk_tser:    .asciz "SER"
qk_tprn:    .asciz "PRN"
qk_trst:    .asciz "KRST"
qk_tp60:    .asciz "P60"
qk_tgap:    .asciz "GAP96"
qk_pcmd:    .asciz "CMD"
qk_kb:      .asciz "b"
qk_ks:      .asciz "s"
qk_kt:      .asciz "t"
qk_kv:      .asciz "v"
qk_ff:      .asciz "first"
qk_fg1:     .asciz "gap1"
qk_fg2:     .asciz "gap2"
qk_tn:      .word qk_ff, qk_fg1, qk_fg2
qk_n43:     .asciz "KBD_8251_CMD"
qk_n46:     .asciz "PRN_PSTB"
qk_n40:     .asciz "P40"
qk_ops:     .byte 0x9F, 0x99, 0xFF
qk_opr:     .byte 0x95, 0x9C, 0x9E, 0xA0, 0xFF

/* ---------------------------------------------------------------- keyboard */
qk_drain:                               /* read 0x41 while RxRDY, at most 16; AL = the count */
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

/* qk_xfer: AL = byte to 0x41 -> qk_n bytes in qk_b/qk_s/qk_t, qk_st0, qk_tx */
qk_xfer:
    pushad
    mov     bl, al
    mov     byte ptr [qk_n], 0
    mov     word ptr [qk_tx], 0xFFFF
    cli
    call    pit_read
    mov     si, ax
    mov     al, bl
    out     0x41, al
    in      al, 0x43
    mov     byte ptr [qk_st0], al
    mov     bh, al
    mov     eax, 9216
    call    dl_start
1:  test    bh, 0x01
    jz      2f
    cmp     word ptr [qk_tx], 0xFFFF
    jne     2f
    call    pit_read
    mov     dx, ax
    mov     ax, si
    sub     ax, dx
    mov     word ptr [qk_tx], ax
2:  test    bh, 0x02
    jz      3f
    call    pit_read
    mov     dx, ax
    movzx   di, byte ptr [qk_n]
    in      al, 0x41
    mov     byte ptr [qk_b + di], al
    mov     byte ptr [qk_s + di], bh
    shl     di, 1
    mov     ax, si
    sub     ax, dx
    mov     word ptr [qk_t + di], ax
    inc     byte ptr [qk_n]
    cmp     byte ptr [qk_n], 4
    jae     4f
3:  call    dl_check
    jc      4f
    in      al, 0x43
    mov     bh, al
    jmp     1b
4:  sti
    popad
    ret

/* qk_row: SI = tag, AL = the byte suffix (0: none) -> `X KBDK <tag><op> st0= tx= b= s= t=` */
qk_row:
    call    mk_x
    test    al, al
    jz      1f
    call    out_x2
1:  mov     al, byte ptr [qk_st0]
    PS      " st0="
    call    out_x2
    PS      " tx="
    movzx   eax, word ptr [qk_tx]
    call    out_d
    movzx   cx, byte ptr [qk_n]
    mov     si, offset qk_kb
    mov     bx, offset qk_b
    call    mk_hexs
    mov     si, offset qk_ks
    mov     bx, offset qk_s
    call    mk_hexs
    mov     si, offset qk_kt
    call    mk_key
    xor     bx, bx
2:  cmp     bx, cx
    jae     4f
    test    bx, bx
    jz      3f
    mov     al, ','
    call    out_c
3:  push    bx
    shl     bx, 1
    movzx   eax, word ptr [qk_t + bx]
    pop     bx
    call    out_d
    inc     bx
    jmp     2b
4:  jmp     out_nl

/* qk_cmd: AL = op: the ROW line, the transfer, the X row */
qk_cmd:
    push    ax
    mov     si, offset qk_pcmd
    mov     ax, 0x0041
    call    row_mark
    pop     ax
    push    ax
    call    qk_xfer
    pop     ax
    mov     si, offset qk_pcmd
    jmp     qk_row

/* qk_krst: the keyboard reset with TxEN kept, then 50 ms of whatever arrives */
qk_krst:
    mov     si, offset qk_trst
    mov     ax, 0x0043
    call    row_mark
    cli
    mov     al, 0x3A
    out     0x43, al
    mov     al, 0x32
    out     0x43, al
    mov     al, 0x17
    out     0x43, al
    sti
    mov     eax, 15360
    call    mk_wait
    call    qk_drain
    mov     si, offset qk_trst
    call    mk_x
    PS      " drained="
    movzx   eax, al
    call    out_d
    jmp     out_nl

/* ---------------------------------------------------------------- serial, printer */
qk_ser:
    mov     si, offset qk_tser
    mov     ax, 0x0030
    call    row_mark
    push    cs
    pop     es
    mov     di, offset qk_buf
    in      al, 0x30
    stosb
    in      al, 0x30
    stosb
    mov     cx, 4
1:  in      al, 0x32
    stosb
    loop    1b
    mov     dx, 0x0130
2:  in      al, dx
    stosb
    in      al, dx
    stosb
    inc     dx
    cmp     dx, 0x0136
    jb      2b
    mov     si, offset qk_tser
    call    mk_x
    mov     si, offset qk_kv
    mov     bx, offset qk_buf
    mov     cx, 18
    call    mk_hexs
    jmp     out_nl

qk_prn:
    mov     si, offset qk_tprn
    mov     ax, 0x0040
    call    row_mark
    in      al, 0x40
    mov     byte ptr [qk_v40], al
    mov     byte ptr [qk_buf], al
    in      al, 0x42
    mov     byte ptr [qk_buf+1], al
    in      al, 0x44
    mov     byte ptr [qk_buf+2], al
    mov     byte ptr [qk_prw], 1
    mov     di, offset qk_buf + 3
    mov     cx, 7
1:  cli
    mov     al, 0x11
    out     0x40, al
    mov     al, 0x0E
    out     0x46, al
    xor     al, al
    out     0x5F, al
    out     0x5F, al
    mov     al, 0x0F
    out     0x46, al
    in      al, 0x42
    mov     byte ptr [di], al
    sti
    mov     eax, T_1MS
    call    mk_wait
    in      al, 0x42
    mov     byte ptr [di+1], al
    add     di, 2
    loop    1b
    mov     si, offset qk_tprn
    call    mk_x
    mov     si, offset qk_kv
    mov     bx, offset qk_buf
    mov     cx, 17
    call    mk_hexs
    jmp     out_nl

/* ---------------------------------------------------------------- the section */
sec_kbdk:
    mov     si, offset nm_kbdk
    mov     eax, WD_20S
    mov     bx, offset qk_exit
    call    sec_begin
    xor     al, al
    mov     byte ptr [qk_kw], al
    mov     byte ptr [qk_prw], al
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_m="
    in      al, 0x02
    call    out_x2
    PS      " st43="
    in      al, 0x43
    call    out_x2
    call    out_nl
    /* the keyboard */
    mov     byte ptr [qk_kw], 1
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x02
    out     0x02, al
    call    qk_drain
    mov     byte ptr [qk_dr0], al
    mov     al, 0x17
    out     0x43, al
    sti
    mov     si, offset k_I
    call    info_start
    PS      "drained="
    movzx   eax, byte ptr [qk_dr0]
    call    out_d
    call    out_nl
    call    tr_reset
    mov     cx, 8
1:  push    cx
    mov     al, 0x96
    call    qk_cmd
    cmp     byte ptr [qk_n], 3
    jb      2f
    movzx   eax, word ptr [qk_t]
    xor     bx, bx
    call    tr_put
    mov     ax, word ptr [qk_t+2]
    sub     ax, word ptr [qk_t]
    movzx   eax, ax
    inc     bx
    call    tr_put
    mov     ax, word ptr [qk_t+4]
    sub     ax, word ptr [qk_t+2]
    movzx   eax, ax
    inc     bx
    call    tr_put
    call    tr_next
2:  mov     eax, 3072
    call    mk_wait
    pop     cx
    loop    1b
    mov     word ptr [tr_names], offset qk_tn
    mov     si, offset qk_tgap
    mov     cx, 3
    call    tr_print
    mov     si, offset qk_ops
3:  lodsb
    cmp     al, 0xFF
    je      4f
    push    si
    call    qk_cmd
    pop     si
    jmp     3b
4:  mov     al, 0x9D
    call    qk_cmd
    mov     si, offset qk_tp60
    mov     ax, 0x0041
    call    row_mark
    mov     al, 0x60
    call    qk_xfer
    mov     si, offset qk_tp60
    xor     al, al
    call    qk_row
    mov     si, offset qk_opr
5:  lodsb
    cmp     al, 0xFF
    je      6f
    push    si
    call    qk_cmd
    call    qk_krst
    pop     si
    jmp     5b
6:  call    mk_rearm
    call    qk_ser
    call    qk_prn
qk_exit:
    call    sec_disarm
    cmp     byte ptr [qk_kw], 0
    je      1f
    cli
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
    call    qk_drain
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    mov     si, offset qk_n43
    mov     eax, 0x16
    call    rs_default
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
1:  cmp     byte ptr [qk_prw], 0
    je      2f
    mov     al, 0x0F
    out     0x46, al
    mov     al, byte ptr [qk_v40]
    out     0x40, al
    mov     si, offset qk_n46
    mov     eax, 0x0F
    call    rs_default
    mov     dx, 0x40
    mov     al, byte ptr [qk_v40]
    mov     si, offset qk_n40
    call    rs_port8
2:  call    sec_end
    ret

    VARS
qk_b:       .space 4
qk_s:       .space 4
qk_t:       .space 8
qk_buf:     .space 20
qk_tx:      .word 0
qk_n:       .byte 0
qk_st0:     .byte 0
qk_dr0:     .byte 0
qk_v40:     .byte 0
qk_kw:      .byte 0
qk_prw:     .byte 0
    ENDVARS
