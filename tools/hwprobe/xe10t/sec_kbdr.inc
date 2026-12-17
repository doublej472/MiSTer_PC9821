/* sec_kbdr.inc - /KBDR (XE10F.COM): the keyboard's typematic parameter 0x9C, with a person holding a
 * key (todo/capture-pending/keyboard-typematic.md). IRQ1 is masked for the section and the 8251
 * polled; only command words go to 0x43 (17 with TxEN, the keyboard reset 3A 32 17 before each
 * parameter, sec_kbdk.inc's KRST; 3A 32 16 at the end, NP2kai bios/bios09.c:12-14).
 *
 * For P = none (the power-up setting: no 0x9C), then 00 20 40 60 70 21 3F 7F: the keyboard reset
 * and 50 ms drained; unless none, 0x41 <- 9C and the answer (30 ms), 0x41 <- P and the answer;
 * then the console asks for a plain letter key to be held about 3 seconds. From the first byte
 * (at most 14 s of waiting) every byte that arrives in 4.0 s is kept (at most 48) with its ARTIC
 * time from the first; the console then asks for the key to be let go, and 1 s is drained.
 *
 * Row: `X KBDR P<xx> a9c= ap= n= b=hh,... t=d,...` (P-- for none; a9c/ap = the answers, -- for
 * none; t in ARTIC ticks, 307200 per second). Delay = t of the first repeated make; interval =
 * the spacing of later pairs. A row with n=0 means no key arrived in 14 s.
 *
 * XE10G.COM (LGG): every 0x41 read waits 16 ARTIC ticks (52 us) after RxRDY, since the keyboard
 * needs RxRDY to DATA read of at least 37 us (PC-9800 technical data book, keyboard interface), and
 * a 0x9C or P answered FC (NAK) or not at all is sent again, at most 3 times in all; the row
 * gains `try=<9C tries><P tries>` (XE10F's XUNI-XE10-KBDR.TXT read FA/FC/FF erratically).
 */
tc_kbdr:    .asciz "W: 43 (3A 32 17 per parameter, 3A 32 16 at the end), 41 (9C, P), IMR_M bit 1; a person holds a key"
nm_kbdr:    .asciz "KBDR"
kr_k_a9c:   .asciz "a9c"
kr_k_ap:    .asciz "ap"
kr_k_n:     .asciz "n"
kr_k_b:     .asciz "b"
kr_k_t:     .asciz "t"
kr_ps:      .byte 0xFF, 0x00, 0x20, 0x40, 0x60, 0x70, 0x21, 0x3F, 0x7F, 0xFE
kr_hold:    .asciz "\r\nKBDR: PRESS AND HOLD the A key now (about 3 seconds) ... "
kr_go:      .asciz "LET GO.\r\n"
kr_none:    .asciz "no key seen.\r\n"
kr_tag:     .asciz "Pxx"
kr_imr:     .byte 0
kr_kw:      .byte 0
kr_i:       .byte 0
kr_p:       .byte 0
kr_a9c:     .byte 0
kr_ap:      .byte 0
kr_n:       .byte 0
kr_b:       .space 48
kr_t:       .space 48*4
kr_t0:      .long 0
    .ifdef LGG
kr_k_try:   .asciz "try"
kr_try:     .byte 0, 0
kr_c:       .byte 0

/* kr_pace: 16 ARTIC ticks (52 us), the keyboard's RxRDY-to-read minimum is 37 us */
kr_pace:
    push    eax
    mov     eax, 16
    call    mk_wait
    pop     eax
    ret

/* kr_txr: AL -> kr_tx, again while the answer is FC or none, 3 sends at most; [kr_c] = sends */
kr_txr:
    push    bx
    mov     bl, al
    mov     byte ptr [kr_c], 0
1:  inc     byte ptr [kr_c]
    mov     al, bl
    call    kr_tx
    cmp     al, 0xFC
    je      2f
    cmp     al, 0xFF
    jne     3f
2:  cmp     byte ptr [kr_c], 3
    jae     3f
    push    eax
    mov     eax, 3072
    call    mk_wait
    call    kr_drain
    pop     eax
    jmp     1b
3:  pop     bx
    ret
    .endif

/* kr_tx: AL -> 0x41 after TxRDY (at most 10 ms); then the first byte in 30 ms -> AL (FF: none,
 * CF set) */
kr_tx:
    push    ebx
    mov     bl, al
    mov     eax, 3072
    call    dl_start
1:  in      al, 0x43
    test    al, 0x01
    jnz     2f
    call    dl_check
    jnc     1b
2:  mov     al, bl
    out     0x41, al
    mov     eax, 9216
    call    dl_start
3:  in      al, 0x43
    test    al, 0x02
    jnz     4f
    call    dl_check
    jnc     3b
    mov     al, 0xFF
    stc
    pop     ebx
    ret
4:
    .ifdef LGG
    call    kr_pace
    .endif
    in      al, 0x41
    clc
    pop     ebx
    ret

kr_drain:
    push    cx
    mov     cx, 64
1:  in      al, 0x43
    test    al, 0x02
    jz      2f
    .ifdef LGG
    call    kr_pace
    .endif
    in      al, 0x41
    loop    1b
2:  pop     cx
    ret

kr_krst:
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
    jmp     kr_drain

/* kr_one: [kr_p] -> one row */
kr_one:
    call    mk_rearm
    mov     al, byte ptr [kr_p]
    mov     ah, 'P'
    call    xq_tagb
    mov     di, offset kr_tag
    push    ds
    pop     es
    mov     cx, 4
    rep     movsb
    cmp     byte ptr [kr_p], 0xFF
    jne     1f
    mov     word ptr [kr_tag+1], 0x2D2D     /* "--" */
1:  mov     si, offset kr_tag
    mov     ax, 0x0041
    call    row_mark
    call    kr_krst
    mov     byte ptr [kr_a9c], 0xFF
    mov     byte ptr [kr_ap], 0xFF
    .ifdef LGG
    mov     word ptr [kr_try], 0
    .endif
    cmp     byte ptr [kr_p], 0xFF
    je      2f
    mov     al, 0x9C
    .ifdef LGG
    call    kr_txr
    mov     ah, byte ptr [kr_c]
    mov     byte ptr [kr_try], ah
    .else
    call    kr_tx
    .endif
    mov     byte ptr [kr_a9c], al
    mov     al, byte ptr [kr_p]
    .ifdef LGG
    call    kr_txr
    mov     ah, byte ptr [kr_c]
    mov     byte ptr [kr_try+1], ah
    .else
    call    kr_tx
    .endif
    mov     byte ptr [kr_ap], al
2:  call    kr_drain
    mov     si, offset kr_hold
    call    con_s
    mov     byte ptr [kr_n], 0
    mov     eax, 14 * 307200
    call    dl_start
3:  call    mk_rearm
    in      al, 0x43
    test    al, 0x02
    jnz     4f
    call    dl_check
    jnc     3b
    mov     si, offset kr_none
    call    con_s
    jmp     7f
4:  call    artic_read
    mov     dword ptr [kr_t0], eax
    call    mk_rearm
5:  in      al, 0x43
    test    al, 0x02
    jz      6f
    .ifdef LGG
    call    kr_pace
    .endif
    in      al, 0x41
    movzx   bx, byte ptr [kr_n]
    mov     byte ptr [kr_b + bx], al
    mov     eax, dword ptr [kr_t0]
    call    artic_since
    shl     bx, 2
    mov     dword ptr [kr_t + bx], eax
    inc     byte ptr [kr_n]
    cmp     byte ptr [kr_n], 48
    jae     61f
6:  mov     eax, dword ptr [kr_t0]
    call    artic_since
    cmp     eax, 4 * 307200
    jb      5b
61: mov     si, offset kr_go
    call    con_s
    mov     eax, 307200
    call    mk_wait
    call    kr_drain
7:  mov     si, offset kr_tag
    call    mk_x
    mov     al, byte ptr [kr_a9c]
    mov     si, offset kr_k_a9c
    call    mk_kx
    mov     al, byte ptr [kr_ap]
    mov     si, offset kr_k_ap
    call    mk_kx
    .ifdef LGG
    mov     si, offset kr_k_try
    call    mk_key
    mov     al, byte ptr [kr_try]
    call    out_nib
    mov     al, byte ptr [kr_try+1]
    call    out_nib
    .endif
    movzx   eax, byte ptr [kr_n]
    mov     si, offset kr_k_n
    call    mk_key
    call    out_d
    movzx   cx, byte ptr [kr_n]
    jcxz    9f
    mov     si, offset kr_k_b
    mov     bx, offset kr_b
    call    xq_pr
    mov     si, offset kr_k_t
    call    mk_key
    xor     bx, bx
8:  test    bx, bx
    jz      81f
    mov     al, ','
    call    out_c
81: push    bx
    shl     bx, 2
    mov     eax, dword ptr [kr_t + bx]
    pop     bx
    call    out_d
    inc     bx
    cmp     bx, cx
    jb      8b
9:  jmp     out_nl

sec_kbdr:
    mov     si, offset nm_kbdr
    mov     eax, WD_20S
    mov     bx, offset kr_exit
    call    sec_begin
    in      al, 0x02
    mov     byte ptr [kr_imr], al
    mov     byte ptr [kr_kw], 1
    cli
    or      al, 0x02
    out     0x02, al
    call    kr_drain
    mov     al, 0x17
    out     0x43, al
    sti
    mov     byte ptr [kr_i], 0
1:  movzx   bx, byte ptr [kr_i]
    mov     al, byte ptr [kr_ps + bx]
    cmp     al, 0xFE
    je      kr_exit
    mov     byte ptr [kr_p], al
    call    kr_one
    inc     byte ptr [kr_i]
    jmp     1b
kr_exit:
    call    sec_disarm
    cmp     byte ptr [kr_kw], 0
    je      1f
    mov     byte ptr [kr_kw], 0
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
    call    kr_drain
    mov     al, byte ptr [kr_imr]
    out     0x02, al
1:  call    sec_end
    ret
