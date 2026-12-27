/* sec_vcom.inc - XE10L.COM (l_v_tab.inc): the helpers the video sections share: the raster
 * edges and phases, a frame timer against the ARTIC and the PIT, a case runner whose windows
 * start at a raster phase, the uPD7220 FIFO protocol, the graphics display, the INT 18h
 * AH=30h/31h display modes and the PEGC 256-colour mode, each with its put-back. */
    .equ VC_SPIN,   0x00400000
    .equ VC_ADELAY, 614
    .equ VC_GSPIN,  0x00100000

TPL v_nil,      ""

vc_rearm:
    push    eax
    call    artic_read
    mov     dword ptr [wd_t0], eax
    pop     eax
    ret

vc_rise:
    push    ecx
    push    ax
    mov     ecx, VC_SPIN
1:  in      al, 0x60
    test    al, 0x20
    jz      2f
    dec     ecx
    jnz     1b
    jmp     8f
2:  in      al, 0x60
    test    al, 0x20
    jnz     9f
    dec     ecx
    jnz     2b
8:  pop     ax
    pop     ecx
    stc
    ret
9:  pop     ax
    pop     ecx
    clc
    ret
vc_fall:
    push    ecx
    push    ax
    mov     ecx, VC_SPIN
1:  in      al, 0x60
    test    al, 0x20
    jnz     2f
    dec     ecx
    jnz     1b
    jmp     8f
2:  in      al, 0x60
    test    al, 0x20
    jz      9f
    dec     ecx
    jnz     2b
8:  pop     ax
    pop     ecx
    stc
    ret
9:  pop     ax
    pop     ecx
    clc
    ret

vc_wait:
    push    eax
    push    ebx
    push    ecx
    mov     ebx, eax
    call    artic_read
    mov     ecx, eax
1:  mov     eax, ecx
    call    artic_since
    cmp     eax, ebx
    jb      1b
    pop     ecx
    pop     ebx
    pop     eax
    ret

vc_sync:
    cmp     byte ptr [vc_ph], 0
    je      9f
    push    eax
    call    vc_rise
    jc      8f
    cmp     byte ptr [vc_ph], 2
    je      7f
    call    vc_fall
    jc      8f
    mov     eax, VC_ADELAY
    call    vc_wait
    jmp     7f
8:  inc     word ptr [vc_to]
7:  pop     eax
9:  ret

vc_case:
    pushad
    call    vc_rearm
    mov     word ptr [cur_case], si
    mov     ax, word ptr [si+CD_FLAGS]
    mov     word ptr [cur_flags], ax
    test    ax, CF_BUF | CF_TRAM
    jz      1f
    cmp     word ptr [buf_seg], 0
    jne     1f
    mov     si, offset rs_nobuf
    call    skip_line
    jmp     9f
1:  push    si
    mov     ax, 0xFFFF
    mov     si, word ptr [si+CD_TAG]
    call    row_mark
    pop     si
    mov     word ptr [k_ptr], offset sweep_ks
2:  mov     bx, word ptr [k_ptr]
    movzx   ax, byte ptr [bx]
    cmp     al, 0xFF
    je      9f
    mov     word ptr [cur_k], ax
    mov     si, word ptr [cur_case]
    mov     di, GEN_CTL
    mov     al, 0
    call    gen_code
    jc      8f
    mov     word ptr [shell_c], ax
    mov     di, GEN_BODY
    mov     al, 1
    call    gen_code
    jc      8f
    mov     word ptr [shell_b], ax
    mov     word ptr [poll_to], 0
    xor     cx, cx
3:  call    wd_check
    cli
    call    vc_sync
    mov     bx, GEN_CTL
    call    time_call
    mov     di, cx
    shl     di, 2
    mov     dword ptr [A_CART + di], eax
    mov     dword ptr [A_CPIT + di], edx
    call    vc_sync
    mov     bx, GEN_BODY
    call    time_call
    mov     dword ptr [A_ART + di], eax
    mov     dword ptr [A_PIT + di], edx
    sti
    inc     cx
    cmp     cx, word ptr [reps]
    jb      3b
    call    vc_sync
    mov     bx, GEN_BODY
    call    time_call
    mov     dword ptr [if1_art], eax
    call    print_row
    test    word ptr [cur_flags], CF_SWEEP
    jz      9f
    inc     word ptr [k_ptr]
    jmp     2b
8:  mov     si, offset rs_codebig
    call    skip_line
9:  popad
    ret

vc_list:
    push    si
1:  cmp     word ptr [si], 0
    je      2f
    call    vc_case
    add     si, CD_SIZE
    jmp     1b
2:  pop     si
    ret

vc_pacc:
    call    pit_read
    movzx   edx, ax
    mov     eax, ebx
    call    pit_sub
    add     ebp, eax
    mov     ebx, edx
    ret

vc_frames:
    pushad
    push    si
    mov     word ptr [vc_nfr], cx
    cli
    xor     edi, edi
    call    vc_rise
    adc     edi, 0
    call    artic_read
    mov     dword ptr [vc_t0], eax
    mov     dword ptr [vc_tr], eax
    mov     dword ptr [vc_hi], 0
    call    pit_read
    movzx   ebx, ax
    xor     ebp, ebp
    mov     cx, word ptr [vc_nfr]
1:  mov     esi, VC_SPIN
2:  in      al, 0x60
    test    al, 0x20
    jz      3f
    call    vc_pacc
    dec     esi
    jnz     2b
    inc     edi
3:  call    artic_read
    sub     eax, dword ptr [vc_tr]
    and     eax, 0x00FFFFFF
    add     dword ptr [vc_hi], eax
    mov     esi, VC_SPIN
4:  in      al, 0x60
    test    al, 0x20
    jnz     5f
    call    vc_pacc
    dec     esi
    jnz     4b
    inc     edi
5:  call    artic_read
    mov     dword ptr [vc_tr], eax
    call    vc_pacc
    dec     cx
    jnz     1b
    sti
    mov     eax, dword ptr [vc_tr]
    sub     eax, dword ptr [vc_t0]
    and     eax, 0x00FFFFFF
    mov     dword ptr [vc_t0], eax
    mov     si, offset k_P
    call    row_start
    pop     si
    call    out_s
    movzx   eax, word ptr [vc_nfr]
    mov     si, offset k_vfr
    call    out_kd
    mov     eax, dword ptr [vc_t0]
    mov     si, offset k_vart
    call    out_kd
    mov     eax, ebp
    mov     si, offset k_vpit
    call    out_kd
    mov     eax, dword ptr [vc_hi]
    mov     si, offset k_vhi
    call    out_kd
    mov     eax, edi
    mov     si, offset k_to
    call    out_kd
    call    out_nl
    popad
    ret

/* uPD7220 status (NEC uPD7220 datasheet): bit 0 DATA READY, 1 FIFO FULL, 2 FIFO EMPTY,
 * 3 DRAWING, 5 VSYNC. */
vc_gnf:
    push    ecx
    push    ax
    mov     ecx, VC_GSPIN
1:  in      al, dx
    test    al, 0x02
    jz      9f
    dec     ecx
    jnz     1b
    inc     word ptr [vc_gto]
    pop     ax
    pop     ecx
    stc
    ret
9:  pop     ax
    pop     ecx
    clc
    ret
vc_gidle:
    push    ecx
    push    ax
    mov     ecx, VC_GSPIN
1:  in      al, dx
    and     al, 0x0C
    cmp     al, 0x04
    je      9f
    dec     ecx
    jnz     1b
    inc     word ptr [vc_gto]
    pop     ax
    pop     ecx
    stc
    ret
9:  pop     ax
    pop     ecx
    clc
    ret
vc_gcmd:
    call    vc_gnf
    add     dx, 2
    out     dx, al
    sub     dx, 2
    ret
vc_gpar:
    call    vc_gnf
    out     dx, al
    ret
vc_gstream:
    push    ax
    push    si
1:  lodsw
    cmp     al, 1
    je      2f
    cmp     al, 2
    jne     3f
    mov     al, ah
    call    vc_gpar
    jmp     1b
2:  mov     al, ah
    call    vc_gcmd
    jmp     1b
3:  pop     si
    pop     ax
    ret

vc_bda:
    push    es
    xor     ax, ax
    mov     es, ax
    mov     ax, word ptr es:[0x054C]
    pop     es
    ret
vc_gsave:
    push    ax
    call    vc_bda
    mov     word ptr [vc_bda0], ax
    mov     byte ptr [vc_gdisp], 1
    pop     ax
    ret
vc_g400:
    push    ax
    push    cx
    mov     ah, 0x42
    mov     ch, 0xC0
    .ifdef K15
    call    k15_int18
    .else
    int     0x18
    .endif
    mov     ah, 0x40
    .ifdef K15
    call    k15_int18
    .else
    int     0x18
    .endif
    pop     cx
    pop     ax
    ret
vc_grest:
    cmp     byte ptr [vc_gdisp], 0
    je      9f
    mov     byte ptr [vc_gdisp], 0
    mov     ah, 0x41
    .ifdef K15
    call    k15_int18
    .else
    int     0x18
    .endif
    mov     ch, 0x80
    test    byte ptr [vc_bda0 + 1], 0x04
    jz      1f
    mov     ch, 0xC0
1:  mov     ah, 0x42
    .ifdef K15
    call    k15_int18
    .else
    int     0x18
    .endif
    test    byte ptr [vc_bda0], 0x80
    jz      2f
    mov     ah, 0x40
    .ifdef K15
    call    k15_int18
    .else
    int     0x18
    .endif
2:  call    vc_bda
    and     al, 0x80
    movzx   edx, al
    movzx   eax, byte ptr [vc_bda0]
    and     al, 0x80
    mov     si, offset n_vb54c
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    call    vc_bda
    and     ah, 0x04
    movzx   edx, ah
    movzx   eax, byte ptr [vc_bda0 + 1]
    and     al, 0x04
    mov     si, offset n_vb54d
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
9:  ret

vc_q31:
    pushad
    mov     ax, 0x31FF
    mov     bx, 0xFFFF
    int     0x18
    mov     byte ptr [vc_al], al
    mov     byte ptr [vc_bh], bh
    popad
    ret
vc_msave:
    push    ax
    push    dx
    call    vc_q31
    mov     ax, word ptr [vc_al]
    mov     word ptr [vc_al0], ax
    mov     dx, 0x09A8
    in      al, dx
    mov     byte ptr [vc_p9a8], al
    pop     dx
    pop     ax
    ret
vc_mstate:
    push    ax
    push    dx
    call    vc_q31
    PS      " al="
    mov     al, byte ptr [vc_al]
    call    out_x2
    PS      " bh="
    mov     al, byte ptr [vc_bh]
    call    out_x2
    PS      " p9a8="
    mov     dx, 0x09A8
    in      al, dx
    call    out_x2
    PS      " q0A="
    mov     al, 0x0A
    call    query9a0
    call    out_x2
    PS      " bda054C="
    call    vc_bda
    call    out_x2
    PS      " bda054D="
    call    vc_bda
    mov     al, ah
    call    out_x2
    pop     dx
    pop     ax
    ret
vc_mset:
    mov     byte ptr [vc_msw], 1
    mov     byte ptr [vc_wal], al
    mov     byte ptr [vc_wbh], bh
    push    si
    mov     ah, 0x30
    .ifdef K15
    call    k15_int18
    .else
    int     0x18
    .endif
    mov     byte ptr [vc_ret], ah
    mov     ah, 0x0C
    int     0x18
    mov     si, offset k_STATE
    call    info_start
    PS      "mode="
    pop     si
    call    out_s
    PS      " ah30="
    mov     al, byte ptr [vc_ret]
    call    out_x2
    call    vc_mstate
    call    out_nl
    mov     al, byte ptr [vc_al]
    xor     al, byte ptr [vc_wal]
    test    al, 0x04
    jnz     9f
    mov     al, byte ptr [vc_bh]
    xor     al, byte ptr [vc_wbh]
    test    al, 0x30
    jnz     9f
    clc
    ret
9:  stc
    ret
vc_mrest:
    cmp     byte ptr [vc_msw], 0
    je      9f
    mov     byte ptr [vc_msw], 0
    mov     al, byte ptr [vc_al0]
    mov     bh, byte ptr [vc_bh0]
    mov     ah, 0x30
    .ifdef K15
    call    k15_int18
    .else
    int     0x18
    .endif
    mov     ah, 0x0C
    int     0x18
    call    vc_q31
    movzx   eax, byte ptr [vc_al0]
    movzx   edx, byte ptr [vc_al]
    mov     si, offset n_vah31al
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    movzx   eax, byte ptr [vc_bh0]
    movzx   edx, byte ptr [vc_bh]
    mov     si, offset n_vah31bh
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    mov     dx, 0x09A8
    in      al, dx
    and     al, 1
    movzx   edx, al
    movzx   eax, byte ptr [vc_p9a8]
    and     al, 1
    mov     si, offset n_v9a8
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
9:  ret

vc_pgon:
    push    ax
    mov     byte ptr [vc_pg], 1
    mov     al, 0x01
    out     0x6A, al
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x21
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    pop     ax
    ret
vc_pgoff:
    cmp     byte ptr [vc_pg], 0
    je      1f
    mov     byte ptr [vc_pg], 0
    push    es
    mov     ax, 0xE000
    mov     es, ax
    mov     word ptr es:[0x0004], 0
    mov     word ptr es:[0x0006], 0
    pop     es
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x20
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    mov     al, byte ptr [q_save+0]
    and     al, 1
    out     0x6A, al
    mov     si, offset n_vbank
    xor     eax, eax
    call    rs_default
1:  cmp     byte ptr [vc_q9late], 0     /* the caller checks after its own mode restore */
    je      vc_q9chk
    ret
vc_q9chk:
    mov     al, 0x0A
    call    query9a0
    movzx   edx, al
    movzx   eax, byte ptr [q_save+3]
    mov     si, offset n_vq0a
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    mov     al, 0x04
    call    query9a0
    movzx   edx, al
    movzx   eax, byte ptr [q_save+0]
    mov     si, offset n_vq04
    mov     cx, 0x0002
    mov     bl, 3
    jmp     rs_line

vc_grcg0:
    push    ax
    push    cx
    mov     al, 0
    out     0x7C, al
    mov     cx, 4
1:  out     0x7E, al
    loop    1b
    out     0x7C, al
    mov     si, offset n_v7c
    xor     eax, eax
    call    rs_default
    mov     si, offset n_v7e
    call    rs_default
    pop     cx
    pop     ax
    ret

vc_x2s:
    call    out_x2
    jmp     out_sp

n_vb54c:    .asciz "BDA054C_BIT7"
n_vb54d:    .asciz "BDA054D_BIT2"
n_vah31al:  .asciz "AH31_AL"
n_vah31bh:  .asciz "AH31_BH"
n_v9a8:     .asciz "P9A8_BIT0"
n_vbank:    .asciz "E0004_BANK"
n_vq0a:     .asciz "Q9A0A_256"
    VARS
vc_q9late:  .byte 0
    ENDVARS
n_vq04:     .asciz "Q9A04_16C"
n_v7c:      .asciz "P7C_GRCG"
n_v7e:      .asciz "P7E_TILE"
k_vfr:      .asciz "frames"
k_vart:     .asciz "art"
k_vpit:     .asciz "pit"
k_vhi:      .asciz "hi"
rs_vnoah31: .asciz "ah31_none"

    VARS
    .p2align 2
vc_t0:      .long 0
vc_tr:      .long 0
vc_hi:      .long 0
vc_nfr:     .word 0
vc_to:      .word 0
vc_gto:     .word 0
vc_bda0:    .word 0
vc_al:      .byte 0
vc_bh:      .byte 0
vc_al0:     .byte 0
vc_bh0:     .byte 0
vc_wal:     .byte 0
vc_wbh:     .byte 0
vc_ret:     .byte 0
vc_p9a8:    .byte 0
vc_msw:     .byte 0
vc_pg:      .byte 0
vc_ph:      .byte 0
vc_gdisp:   .byte 0
    ENDVARS
