/* sec_mcom.inc - helpers the XE10M sections share (l_m_tab.inc): output fields, waits, the PIC
 * request registers, the OPNA register path and PIT channel 0. Registers are preserved unless
 * named as outputs. */

mk_rearm:                               /* the watchdog budget restarts (a long section's step) */
    push    eax
    call    artic_read
    mov     dword ptr [wd_t0], eax
    pop     eax
    ret

/* mk_x: SI = tag -> `X <SEC> <tag>` (a counted row; the caller ends the line) */
mk_x:
    push    si
    mov     si, offset k_X
    call    row_start
    pop     si
    jmp     out_s

mk_key:                                 /* SI = key -> " key=" */
    call    out_sp
    call    out_s
    push    ax
    mov     al, '='
    call    out_c
    pop     ax
    ret

mk_kx:                                  /* SI = key, AL -> " key=HH" */
    call    mk_key
    jmp     out_x2

mk_kx4:                                 /* SI = key, AX -> " key=HHHH" */
    call    mk_key
    jmp     out_x4

/* mk_hexs: SI = key, BX = bytes, CX = count -> " key=HHHH.." */
mk_hexs:
    push    ax
    push    bx
    push    cx
    call    mk_key
    jcxz    2f
1:  mov     al, byte ptr [bx]
    call    out_x2
    inc     bx
    loop    1b
2:  pop     cx
    pop     bx
    pop     ax
    ret

/* mk_decs: SI = key, BX = dwords, CX = count -> " key=d,d,d" */
mk_decs:
    push    eax
    push    bx
    push    cx
    call    mk_key
    jcxz    3f
    jmp     2f
1:  mov     al, ','
    call    out_c
2:  mov     eax, dword ptr [bx]
    call    out_d
    add     bx, 4
    loop    1b
3:  pop     cx
    pop     bx
    pop     eax
    ret

/* mk_wait: EAX = ARTIC ticks (the watchdog runs) */
mk_wait:
    call    dl_start
1:  call    dl_check
    jnc     1b
    ret

/* mk_irrm / mk_irrs: AL = the master / slave PIC's IRR (OCW3 0Ah, then a read) */
mk_irrm:
    mov     al, 0x0A
    out     0x00, al
    in      al, 0x00
    ret
mk_irrs:
    mov     al, 0x0A
    out     0x08, al
    in      al, 0x08
    ret

/* mk_pit0: AX = count -> PIT channel 0 in mode 0, LSB then MSB */
mk_pit0:
    push    ax
    mov     al, 0x30
    out     0x77, al
    pop     ax
    out     0x71, al
    xchg    al, ah
    out     0x71, al
    xchg    al, ah
    ret

/* mk_pitdef: channel 0 back to mode 0 at the modulus CAL measured (XE10T /IRQ's restore) and
 * the RESTORE line; SI = name */
mk_pitdef:
    push    eax
    pushf
    cli
    mov     eax, dword ptr [pit_mod]
    call    mk_pit0
    popf
    call    rs_default
    pop     eax
    ret

/* mk_owait: BUSY (0x188 bit 7) clear, bounded by 65535 reads; CF = 1 when it never cleared */
mk_owait:
    push    ax
    push    cx
    push    dx
    mov     dx, 0x188
    mov     cx, 0xFFFF
1:  in      al, dx
    test    al, 0x80
    jz      2f
    loop    1b
    pop     dx
    pop     cx
    pop     ax
    stc
    ret
2:  pop     dx
    pop     cx
    pop     ax
    clc
    ret

/* mk_oput: DX = select port (0x188 base bank, 0x18C extended), AL = register, AH = data */
mk_oput:
    call    mk_owait
    out     dx, al
    call    mk_owait
    xchg    al, ah
    add     dx, 2
    out     dx, al
    sub     dx, 2
    xchg    al, ah
    ret

/* mk_oget: DX = select port, AL = register -> AL = the data port's read */
mk_oget:
    call    mk_owait
    out     dx, al
    call    mk_owait
    add     dx, 2
    in      al, dx
    sub     dx, 2
    ret

/* mk_drv60: CF = 1 when INT 60h is hooked by a resident sound driver: a RAM vector that is
 * neither DOS's shared dummy (the vector of the unused INT F5h) nor an IRET (XE10T /OPNA's
 * opna_drvchk rule) */
mk_drv60:
    push    ax
    push    bx
    push    es
    xor     ax, ax
    mov     es, ax
    mov     bx, word ptr es:[0x60*4]
    mov     ax, word ptr es:[0x60*4+2]
    test    ax, ax
    jz      2f
    cmp     ax, 0xC000
    jae     2f
    cmp     bx, word ptr es:[0xF5*4]
    jne     1f
    cmp     ax, word ptr es:[0xF5*4+2]
    je      2f
1:  mov     es, ax
    cmp     byte ptr es:[bx], 0xCF
    je      2f
    pop     es
    pop     bx
    pop     ax
    stc
    ret
2:  pop     es
    pop     bx
    pop     ax
    clc
    ret

/* mk_vset: BX = vector number * 4, AX = handler (in CS) -> EDX = the old vector. IF is the
 * caller's. */
mk_vset:
    push    es
    push    cx
    xor     cx, cx
    mov     es, cx
    mov     edx, dword ptr es:[bx]
    mov     word ptr es:[bx], ax
    mov     word ptr es:[bx+2], cs
    pop     cx
    pop     es
    ret

/* mk_vput: BX = vector number * 4, EAX = the vector to write back; EDX = its read-back */
mk_vput:
    push    es
    push    cx
    xor     cx, cx
    mov     es, cx
    mov     dword ptr es:[bx], eax
    mov     edx, dword ptr es:[bx]
    pop     cx
    pop     es
    ret

/* mk_rsv: SI = name, EAX = saved, EDX = read back: a readback RESTORE line, 8 digits */
mk_rsv:
    push    bx
    push    cx
    mov     cx, 0x0008
    mov     bl, 3
    call    rs_line
    pop     cx
    pop     bx
    ret

/* mk_rs8: SI = name, AL = saved, AH = read back (masked by the caller) */
mk_rs8:
    push    eax
    push    bx
    push    cx
    push    edx
    movzx   edx, ah
    movzx   eax, al
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    pop     edx
    pop     cx
    pop     bx
    pop     eax
    ret

mk_absent:  .asciz "absent"
mk_tsr:     .asciz "tsr_int60"
mk_imrm:    .asciz "IMR_M"
mk_imrs:    .asciz "IMR_S"
mk_ocw3:    .asciz "OCW3_IRR"
mk_pitch0:  .asciz "PIT_CH0_MODE0"
