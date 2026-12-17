/* sec_pegcr.inc - /PEGCR (XE10L.COM): the PEGC register block 0xE0100-0xE019F and the 0xF00000
 * aperture gate (K4.9, C2).
 *
 *  AF, A16   the block read byte-wise in the as-found colour mode and in the 16-colour analogue
 *            mode (before the 256-colour mode is turned on): X PEGCR DUMP <tag>.
 *  PWR       with the 256-colour mode just turned on and nothing written: 0xE0100 and 0xE0102
 *            as byte, word and dword (the power-up values), then the block (DUMP P256).
 *  WR        0xE0100 and 0xE0102 each written 00, 01, FF, 80 (byte) and read back as byte,
 *            word and dword; the as-found byte put back after each register.
 *  APER      0xE0102 written 01, 00, FF, FE, 80, 81: a word written at 0xA8000 (packed bank 0)
 *            and read at 0xF00000; with bit 0 set also a word written at 0xF00002 and read at
 *            0xA8002. 0xF00000 is written only with bit 0 set: the aperture there is proven
 *            with 0x043B as found (docs/probes/XE10Y-XE10-RUN3-APER2.TXT:30), and with 0x043B
 *            as found and 0xE0102 not recorded it read FFFFFFFF
 *            (docs/probes/KIT2-XE10-RISKY-43B.TXT:5 `R43B AS rb=FB FB F00000=FFFFFFFF`).
 *  PAT       0xE0104-0xE019F written byte-wise 5A, A5 and the offset's low byte, word-wise
 *            1234^offset and dword-wise 89ABCDEF^offset, the block read back byte-wise after each
 *            pass (DUMP B5A, BA5, BIX, W, D).
 * Reads of 0xE0100/0xE0102 are where NP2kai (mem/memvga.c memvgaio_rd8: the stored byte) and
 * MAME (write-only) disagree; NP2kai's writes there only latch registers (memvgaio_wr8).
 * The engine copy/fill is not run (it belongs to the attended batch).
 * RESTORE: the block's as-found bytes written back (0xE0104 up, then 0xE0102, then 0xE0100) and
 * compared, the packed bank 0 word 0-3 put back, the bank registers 0, A20 as found, the
 * 256-colour mode off and the as-found colour mode. Needs real mode (unreal FS for 0xF00000).
 */

pr_e02v:    .byte 0x01, 0x00, 0xFF, 0xFE, 0x80, 0x81
pr_wv:      .byte 0x00, 0x01, 0xFF, 0x80
tg_praf:    .asciz "AF"
tg_pra16:   .asciz "A16"
tg_pr256:   .asciz "P256"
tg_prb5a:   .asciz "B5A"
tg_prba5:   .asciz "BA5"
tg_prbix:   .asciz "BIX"
tg_prw:     .asciz "W"
tg_prd:     .asciz "D"
tg_prrow:   .asciz "E0100"
n_prblk:    .asciz "E0100_E019F"
n_prpk:     .asciz "PK_BANK0_0_3"
n_pra20:    .asciz "A20_WRAP"
tl_pegcr:   .word 0
tc_pegcr:   .asciz "0x6A=01/07,21,06/07,20,06 E0100-E019F(patterns; as-found bytes written back) E0004/E0006=0 E0102 00-FF F00000(read; written only with E0102 bit0) PEGC bank0 0-3(restored) 0xF6(A20, as found) FS 4GiB limit"
nm_pegcr:   .asciz "PEGCR"

pr_dump:
    pushad
    push    es
    mov     ax, 0xE000
    mov     es, ax
    mov     bx, 0x0100
1:  test    bl, 0x1F
    jnz     2f
    push    si
    mov     si, offset k_X
    call    row_start
    PS      "DUMP "
    pop     si
    call    out_s
    call    out_sp
    mov     ax, bx
    call    out_x4
2:  call    out_sp
    mov     al, byte ptr es:[bx]
    call    out_x2
    inc     bx
    test    bl, 0x1F
    jnz     3f
    call    out_nl
3:  cmp     bx, 0x01A0
    jb      1b
    pop     es
    popad
    ret

pr_rd3:
    push    eax
    push    es
    mov     ax, 0xE000
    mov     es, ax
    mov     al, byte ptr es:[bx]
    mov     byte ptr [pr_b], al
    mov     ax, word ptr es:[bx]
    mov     word ptr [pr_w], ax
    mov     eax, dword ptr es:[bx]
    mov     dword ptr [pr_d], eax
    pop     es
    PS      " b="
    mov     al, byte ptr [pr_b]
    call    out_x2
    PS      " w="
    mov     ax, word ptr [pr_w]
    call    out_x4
    PS      " d="
    mov     eax, dword ptr [pr_d]
    call    out_x8
    pop     eax
    ret

pr_wr:
    push    si
    push    es
    mov     si, offset pr_wv
1:  mov     al, byte ptr [si]
    mov     dx, 0xE000
    mov     es, dx
    mov     byte ptr es:[bx], al
    push    ax
    push    si
    mov     si, offset k_X
    call    row_start
    PS      "WR "
    mov     ax, bx
    call    out_x4
    PS      " v="
    pop     si
    pop     ax
    call    out_x2
    call    pr_rd3
    call    out_nl
    inc     si
    cmp     si, offset pr_wv + 4
    jb      1b
    mov     al, byte ptr [pr_sv + bx - 0x100]
    mov     byte ptr es:[bx], al
    pop     es
    pop     si
    ret

pr_unreal:
    xor     eax, eax
    mov     ax, cs
    shl     eax, 4
    add     eax, offset pr_gdt
    mov     dword ptr [pr_gdtr+2], eax
    pushf
    cli
    .byte 0x66
    lgdt    [pr_gdtr]
    mov     eax, cr0
    or      al, 1
    mov     cr0, eax
    jmp     1f
1:  mov     bx, 8
    mov     fs, bx
    and     al, 0xFE
    mov     cr0, eax
    jmp     2f
2:  xor     ax, ax
    mov     fs, ax
    popf
    ret

pr_a20:
    push    eax
    push    ebx
    xor     ebx, ebx
    mov     bx, cs
    shl     ebx, 4
    add     ebx, offset pr_a20v
    mov     dword ptr [pr_a20v], 0x5AA5C33C
    mov     eax, dword ptr fs:[ebx + 0x100000]
    cmp     eax, 0x5AA5C33C
    jne     1f
    not     dword ptr [pr_a20v]
    mov     eax, dword ptr fs:[ebx + 0x100000]
    cmp     eax, dword ptr [pr_a20v]
    jne     1f
    stc
    jmp     2f
1:  clc
2:  pop     ebx
    pop     eax
    ret

pr_aper:
    mov     si, offset tg_prrow
    mov     ax, 0xFFFF
    call    row_mark
    call    pr_unreal
    call    pr_a20
    setc    byte ptr [pr_a20m]
    mov     byte ptr [pr_ap], 1
    cmp     byte ptr [pr_a20m], 0
    je      1f
    mov     al, 0x02
    out     0xF6, al
1:  mov     si, offset pr_e02v
2:  push    es
    mov     ax, 0xE000
    mov     es, ax
    mov     al, byte ptr [si]
    mov     byte ptr es:[0x0102], al
    mov     ax, 0xA800
    mov     es, ax
    mov     ax, si
    sub     ax, offset pr_e02v
    imul    ax, ax, 0x0101
    xor     ax, 0x1357
    mov     word ptr [pr_w], ax
    mov     word ptr es:[0], ax
    wbinvd
    mov     eax, 0x00F00000
    mov     bx, word ptr fs:[eax]
    mov     word ptr [pr_w + 2], bx
    mov     word ptr [pr_w + 4], 0xFFFF
    mov     word ptr [pr_w + 6], 0xFFFF
    test    byte ptr [si], 1
    jz      3f
    mov     word ptr fs:[eax + 2], 0x2468
    wbinvd
    mov     bx, word ptr es:[2]
    mov     word ptr [pr_w + 4], bx
    mov     word ptr [pr_w + 6], 0x2468
3:  pop     es
    push    si
    mov     si, offset k_X
    call    row_start
    PS      "APER e0102="
    pop     si
    mov     al, byte ptr [si]
    call    out_x2
    PS      " a8_wr="
    mov     ax, word ptr [pr_w]
    call    out_x4
    PS      " f0_rb="
    mov     ax, word ptr [pr_w + 2]
    call    out_x4
    PS      " f0_wr="
    mov     ax, word ptr [pr_w + 6]
    call    out_x4
    PS      " a8_rb="
    mov     ax, word ptr [pr_w + 4]
    call    out_x4
    call    out_nl
    inc     si
    cmp     si, offset pr_e02v + 6
    jb      2b
    push    es
    mov     ax, 0xE000
    mov     es, ax
    mov     al, byte ptr [pr_sv + 2]
    mov     byte ptr es:[0x0102], al
    pop     es
    ret

pr_pat:
    pushad
    push    es
    mov     dx, 0xE000
    mov     es, dx
    mov     bx, 0x0104
1:  cmp     al, 3
    jae     3f
    mov     ah, 0x5A
    cmp     al, 0
    je      2f
    mov     ah, 0xA5
    cmp     al, 1
    je      2f
    mov     ah, bl
2:  mov     byte ptr es:[bx], ah
    inc     bx
    jmp     6f
3:  test    bl, 1
    jz      31f
    mov     byte ptr es:[bx], 0x5A
    inc     bx
    jmp     6f
31: cmp     al, 4
    je      4f
    mov     dx, bx
    xor     dx, 0x1234
    mov     word ptr es:[bx], dx
    add     bx, 2
    jmp     6f
4:  test    bl, 3
    jz      5f
    mov     dx, bx
    xor     dx, 0x1234
    mov     word ptr es:[bx], dx
    add     bx, 2
    jmp     6f
5:  movzx   edx, bx
    xor     edx, 0x89ABCDEF
    mov     dword ptr es:[bx], edx
    add     bx, 4
6:  cmp     bx, 0x01A0
    jb      1b
    pop     es
    call    pr_dump
    popad
    ret

sec_pegcr:
    mov     si, offset nm_pegcr
    mov     eax, WD_20S
    mov     bx, offset pegcr_exit
    call    sec_begin
    mov     byte ptr [pr_svd], 0
    mov     byte ptr [pr_ap], 0
    mov     byte ptr [pr_pk], 0
    mov     byte ptr [vc_pg], 0
    mov     si, offset k_STATE
    call    info_start
    PS      "q04="
    mov     al, 0x04
    call    query9a0
    call    out_x2
    PS      " q0A="
    mov     al, 0x0A
    call    query9a0
    call    out_x2
    call    out_nl
    mov     si, offset tg_prrow
    mov     ax, 0xFFFF
    call    row_mark
    mov     si, offset tg_praf
    call    pr_dump
    mov     al, 0x01
    out     0x6A, al
    mov     si, offset tg_pra16
    call    pr_dump
    call    vc_pgon
    mov     si, offset k_X
    call    row_start
    PS      "PWR e0100"
    mov     bx, 0x0100
    call    pr_rd3
    PS      " e0102"
    mov     bx, 0x0102
    call    pr_rd3
    call    out_nl
    mov     si, offset tg_pr256
    call    pr_dump
    push    es
    mov     ax, 0xE000
    mov     es, ax
    xor     bx, bx
1:  mov     al, byte ptr es:[bx + 0x100]
    mov     byte ptr [pr_sv + bx], al
    inc     bx
    cmp     bx, 0xA0
    jb      1b
    mov     byte ptr [pr_svd], 1
    mov     word ptr es:[0x0004], 0
    mov     word ptr es:[0x0006], 0
    mov     ax, 0xA800
    mov     es, ax
    mov     eax, dword ptr es:[0]
    mov     dword ptr [pr_pkv], eax
    mov     byte ptr [pr_pk], 1
    pop     es
    mov     bx, 0x0100
    call    pr_wr
    mov     bx, 0x0102
    call    pr_wr
    call    vc_rearm
    cmp     byte ptr [v86], 0
    jne     2f
    call    pr_aper
2:  call    vc_rearm
    mov     al, 0
    mov     si, offset tg_prb5a
    call    pr_pat
    mov     al, 1
    mov     si, offset tg_prba5
    call    pr_pat
    mov     al, 2
    mov     si, offset tg_prbix
    call    pr_pat
    mov     al, 3
    mov     si, offset tg_prw
    call    pr_pat
    mov     al, 4
    mov     si, offset tg_prd
    call    pr_pat
pegcr_exit:
    call    sec_disarm
    cmp     byte ptr [pr_svd], 0
    je      3f
    mov     byte ptr [pr_svd], 0
    push    es
    mov     ax, 0xE000
    mov     es, ax
    mov     bx, 4
4:  mov     al, byte ptr [pr_sv + bx]
    mov     byte ptr es:[bx + 0x100], al
    inc     bx
    cmp     bx, 0xA0
    jb      4b
    mov     al, byte ptr [pr_sv + 2]
    mov     byte ptr es:[0x0102], al
    mov     al, byte ptr [pr_sv + 3]
    mov     byte ptr es:[0x0103], al
    mov     al, byte ptr [pr_sv + 0]
    mov     byte ptr es:[0x0100], al
    mov     al, byte ptr [pr_sv + 1]
    mov     byte ptr es:[0x0101], al
    xor     edx, edx
    xor     bx, bx
5:  mov     al, byte ptr es:[bx + 0x100]
    cmp     al, byte ptr [pr_sv + bx]
    je      6f
    inc     edx
6:  inc     bx
    cmp     bx, 0xA0
    jb      5b
    cmp     byte ptr [pr_pk], 0
    je      7f
    mov     byte ptr [pr_pk], 0
    mov     ax, 0xA800
    mov     es, ax
    mov     eax, dword ptr [pr_pkv]
    mov     dword ptr es:[0], eax
    mov     ebx, dword ptr es:[0]
    push    edx
    mov     edx, ebx
    mov     si, offset n_prpk
    mov     cx, 0x0008
    mov     bl, 3
    call    rs_line
    pop     edx
7:  pop     es
    mov     si, offset n_prblk
    xor     eax, eax
    mov     cx, 0x0204
    mov     bl, 3
    call    rs_line
3:  cmp     byte ptr [pr_ap], 0
    je      8f
    mov     byte ptr [pr_ap], 0
    cmp     byte ptr [pr_a20m], 0
    je      9f
    mov     al, 0x03
    out     0xF6, al
9:  call    pr_a20
    setc    dl
    movzx   edx, dl
    movzx   eax, byte ptr [pr_a20m]
    mov     si, offset n_pra20
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
8:  cmp     byte ptr [vc_pg], 0
    jne     10f
    mov     al, byte ptr [q_save+0]
    and     al, 1
    out     0x6A, al
10: call    vc_pgoff
    call    sec_end
    ret

    VARS
    .p2align 2
pr_gdtr:    .word 15
            .long 0
    .p2align 3
pr_gdt:     .quad 0
            .quad 0x00CF92000000FFFF
pr_a20v:    .long 0
pr_pkv:     .long 0
pr_d:       .long 0
pr_w:       .word 0, 0, 0, 0
pr_sv:      .space 0xA0
pr_b:       .byte 0
pr_svd:     .byte 0
pr_ap:      .byte 0
pr_a20m:    .byte 0
pr_pk:      .byte 0
    ENDVARS
