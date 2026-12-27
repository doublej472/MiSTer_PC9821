/* sec_vcode.inc - XE10J.COM (l_j_tab.inc): /VCODE, code run from the graphics windows
 * (closed item vram-code). Real mode, IF = 0 inside each leg and timed window. The
 * section works in offsets 0x000-0x7FF of planes B R G E (A800 B000 B800 E000) on both access pages
 * and of PEGC banks 0 and 1, all saved first in the RAM buffer.
 *
 * Code legs, X VCODE <tag> a= b=: a routine is called far, the bytes behind it change, it is
 * called again; a is AL after the first call, b after the second (b = a: the old bytes ran).
 *   SMC   A800:0000 B0 11 CB; a CPU store makes it B0 22 CB
 *   PAGE  A800:0000 page 0 B0 11 CB, page 1 B0 22 CB; 0xA6 <- 0, call, 0xA6 <- 1, call
 *   GDC   A800:0000 B0 33 CB; a GDC WRITE (GRCG 80, tile B 90: VECTW 4C 00, CSRW 49 00 40 08,
 *         WRITE 20 FF FF) paints word 0 of plane B; called with AL = 44
 *   FANR  B000:0010 B0 55 CB; a GRCG TDW store at A800:0010 (tiles R 90, E 90) makes it 90 90 CB;
 *         called with AL = 66
 *   FANE  E000:0010 B0 99 CB, the same store; called with AL = AA (16-colour analogue mode)
 *   PEGC  A800:0020 in the 256-colour mode, bank 0 B0 77 CB, bank 1 B0 88 CB; E0004 <- 0, call,
 *         E0004 <- 1, call
 *   X VCODE GDCW w= the word the GDC painted (plane B, A800:0000)
 * TCR, X VCODE TCR c= r=: planes B = i*11, R = i^5A, G = F0-i at A800:0200+i (i = 0..15), tiles
 *   B 33 R 5A G E0; per byte 0x7C <- 88, read (c), 0x7C <- C8, store NOT c; then each byte re-read
 *   under 88 (r).
 * Timed legs, T VCODE <tag> art= pit= ctl_art= ctl_pit=, 5 trials, the control an empty far call:
 *   K7_<w>   512 x `inc ax` and `retf`, called far at offset 0 of window w
 *   L<k>_<w> `mov cx,256; L: k x nop; add ax,bx; loop L; retf`, k = 0, 16, 48 (4, 20, 52 bytes)
 *   w: RAM, A8 B0 B8 E0 (page 0, GRCG off, 16-colour analogue), P256 (A800, 256 colours, bank 0)
 *   TCRL     the TCR loop above over 256 bytes at A800:0200; its control the loop without the two
 *            VRAM accesses
 *   MOVSW_A8 / MOVSW_RAM  rep movsw of 1024 words from A800:0000 / RAM into RAM
 *   CMPSW_A8 / CMPSW_RAM  repe cmpsw of 1024 equal words, A800:0000 / RAM against RAM
 *   X VCODE STR cx= fl= after CMPSW_A8 (cx 0000: all 1024 words compared equal)
 * RESTORE: the saved bytes written back and compared (one line per plane and page, one per bank),
 * 0x7C <- 00, 0xA6 <- 00, the 256-colour mode off, the PEGC banks 0, 0x6A bit 0 as found (query
 * 04), the graphics GDC's cursor (CSRR before, CSRW after). The GDC's figure registers are left
 * as VECTW 4C 00 wrote them.
 */
tc_vcode:   .asciz "W: A800/B000/B800/E000 0-7FF both pages, PEGC banks 0-1 0-7FF (saved, put back), 7C (80 88 C8, 00 after), 7E (tiles), A6 (00 01, 00 after), 6A (01, 07 21 06, 07 20 06, as found after), E0004 (0 1, 0 after), A2/A0 (GDC VECTW CSRW WRITE, cursor put back)"
nm_vcode:   .asciz "VCODE"

vk_tsmc:    .asciz "SMC"
vk_tpage:   .asciz "PAGE"
vk_tgdc:    .asciz "GDC"
vk_tfanr:   .asciz "FANR"
vk_tfane:   .asciz "FANE"
vk_tpegc:   .asciz "PEGC"
vk_tgdcw:   .asciz "GDCW"
vk_ttcr:    .asciz "TCR"
vk_tstr:    .asciz "STR"
vk_ttcrl:   .asciz "TCRL"
vk_tmva:    .asciz "MOVSW_A8"
vk_tmvr:    .asciz "MOVSW_RAM"
vk_tcpa:    .asciz "CMPSW_A8"
vk_tcpr:    .asciz "CMPSW_RAM"
vk_tbuf:    .asciz "no_ram_buffer"
vk_tgto:    .asciz "gdc_busy"
vk_ka:      .asciz "a"
vk_kb:      .asciz "b"
vk_kw:      .asciz "w"
vk_kc:      .asciz "c"
vk_kr:      .asciz "r"
vk_kcx:     .asciz "cx"
vk_kfl:     .asciz "fl"
vk_nram:    .asciz "RAM"
vk_na8:     .asciz "A8"
vk_nb0:     .asciz "B0"
vk_nb8:     .asciz "B8"
vk_ne0:     .asciz "E0"
vk_np256:   .asciz "P256"
vk_nk7:     .asciz "K7_"
vk_nl0:     .asciz "L0_"
vk_nl16:    .asciz "L16_"
vk_nl48:    .asciz "L48_"
vk_n7c:     .asciz "GRCG_7C_A6"
vk_nbank:   .asciz "PEGC_BANKS"
vk_ncsr:    .asciz "GDC_CURSOR"
vk_n6a:     .asciz "Q9A0_04_MODE"
vk_nsv:     .asciz "VRAM_0_7FF_"
vk_fa:      .asciz "art"
vk_fp:      .asciz "pit"
vk_fca:     .asciz "ctl_art"
vk_fcp:     .asciz "ctl_pit"
vk_tn:      .word vk_fa, vk_fp, vk_fca, vk_fcp
/* window segments in save order (page 0 then page 1, then the PEGC banks) */
vk_segs:    .word 0xA800, 0xB000, 0xB800, 0xE000
vk_wseg:    .word 0, 0xA800, 0xB000, 0xB800, 0xE000, 0xA800
vk_wnm:     .word vk_nram, vk_na8, vk_nb0, vk_nb8, vk_ne0, vk_np256
vk_lk:      .byte 0, 16, 48
vk_lnm:     .word vk_nl0, vk_nl16, vk_nl48

    .equ VK_SAVE, 0x0000                /* buf_seg: 10 x 2 KiB saved bytes */
    .equ VK_CODE, 0x6000                /* buf_seg: the RAM copy of a timed routine */
    .equ VK_CPY,  0x8000                /* buf_seg: the string legs' destination */
    .equ VK_SRC,  0xA000                /* buf_seg: the RAM string source */

/* ---------------------------------------------------------------- helpers */
vk_far:                                 /* call far [vk_fptr] */
    .byte   0xFF, 0x1E
    .word   vk_fptr
    ret
vk_nul:
    ret
vk_ret:
    .byte   0xCB

/* vk_time: SI = tag, BX = body, BP = control (near, in CS) -> 5 pairs under cli, a T row */
vk_time:
    push    si
    call    tr_reset
    mov     cx, 5
1:  call    wd_check
    cli
    push    bx
    call    time_call
    pop     bx
    push    eax
    push    edx
    push    bx
    mov     bx, bp
    call    time_call
    pop     bx
    sti
    push    bx
    mov     bx, 2
    call    tr_put
    mov     eax, edx
    inc     bx
    call    tr_put
    pop     bx
    pop     edx
    pop     eax
    push    bx
    xor     bx, bx
    call    tr_put
    mov     eax, edx
    inc     bx
    call    tr_put
    call    tr_next
    pop     bx
    loop    1b
    pop     si
    mov     word ptr [tr_names], offset vk_tn
    mov     cx, 4
    jmp     tr_print

/* vk_tag: SI = prefix, DI = suffix -> SI = the joined tag in vk_tagb */
vk_tag:
    push    ax
    push    di
    mov     bx, offset vk_tagb
1:  lodsb
    mov     byte ptr [bx], al
    inc     bx
    test    al, al
    jnz     1b
    dec     bx
    mov     si, di
2:  lodsb
    mov     byte ptr [bx], al
    inc     bx
    test    al, al
    jnz     2b
    mov     si, offset vk_tagb
    pop     di
    pop     ax
    ret

/* vk_put3: ES:DI = where, AL = the mov al immediate -> B0 imm CB */
vk_put3:
    mov     byte ptr es:[di], 0xB0
    mov     byte ptr es:[di+1], al
    mov     byte ptr es:[di+2], 0xCB
    ret

/* vk_mk: ES:DI = where, AL = 0xFF linear (K7), else the nop count of the loop */
vk_mk:
    push    ax
    push    cx
    cld
    cmp     al, 0xFF
    jne     1f
    mov     cx, 512
    mov     al, 0x40
    rep     stosb
    mov     al, 0xCB
    stosb
    jmp     2f
1:  mov     ah, al
    mov     al, 0xB9
    stosb
    mov     al, 0x00
    stosb
    mov     al, 0x01
    stosb
    movzx   cx, ah
    mov     al, 0x90
    rep     stosb
    mov     al, 0x01
    stosb
    mov     al, 0xD8
    stosb
    mov     al, 0xE2
    stosb
    mov     al, ah
    add     al, 4
    neg     al
    stosb
    mov     al, 0xCB
    stosb
2:  pop     cx
    pop     ax
    ret

/* vk_callf: DX:AX = seg:off, BL = AL to pass -> AL after the far call (IF = 0) */
vk_callf:
    mov     word ptr [vk_fptr], ax
    mov     word ptr [vk_fptr+2], dx
    mov     al, bl
    cli
    call    vk_far
    sti
    ret

/* vk_es: AX = segment -> ES */
vk_es:
    mov     es, ax
    ret

/* vk_xab: SI = tag, AL = a, AH = b -> X VCODE <tag> a=.. b=.. */
vk_xab:
    mov     word ptr [vk_ab], ax
    call    mk_x
    mov     al, byte ptr [vk_ab]
    mov     si, offset vk_ka
    call    mk_kx
    mov     al, byte ptr [vk_ab+1]
    mov     si, offset vk_kb
    call    mk_kx
    jmp     out_nl

/* vk_grcg: AL = mode, the four tiles at [SI] */
vk_grcg:
    push    cx
    out     0x7C, al
    mov     cx, 4
1:  lodsb
    out     0x7E, al
    loop    1b
    pop     cx
    ret

vk_gst:     .byte 0x90, 0x00, 0x00, 0x00    /* GDC leg: tile B */
vk_fst:     .byte 0x00, 0x90, 0x00, 0x90    /* fan-out leg: tiles R, E */
vk_tst:     .byte 0x33, 0x5A, 0xE0, 0x00    /* TCR tiles */

/* vk_gdcw: AL = byte to 0xA0 after the FIFO has room; CF = 1 on a timeout */
vk_gwait:
    push    ax
    push    cx
    xor     cx, cx
1:  in      al, 0xA0
    test    al, 0x02                    /* FIFO full */
    jz      2f
    loop    1b
    pop     cx
    pop     ax
    stc
    ret
2:  pop     cx
    pop     ax
    clc
    ret
vk_gcmd:
    call    vk_gwait
    out     0xA2, al
    ret
vk_gpar:
    call    vk_gwait
    out     0xA0, al
    ret
/* vk_gidle: CF = 1 when the GDC is still drawing or its FIFO never empties */
vk_gidle:
    push    ax
    push    cx
    xor     cx, cx
1:  in      al, 0xA0
    and     al, 0x0C
    cmp     al, 0x04
    je      2f
    loop    1b
    pop     cx
    pop     ax
    stc
    ret
2:  pop     cx
    pop     ax
    clc
    ret

/* vk_copy: DS:SI -> ES:DI, 0x800 bytes; segments in AX (source), DX (destination) */
vk_copy:
    push    ds
    push    es
    push    cx
    mov     es, dx
    mov     ds, ax
    mov     cx, 0x400
    cld
    rep     movsw
    pop     cx
    pop     es
    pop     ds
    ret

/* vk_save: BL = 0 save, 1 restore (and compare, RESTORE lines), 16-colour mode, GRCG off */
vk_save:
    xor     al, al
    out     0x7C, al
    xor     bp, bp                      /* the save slot */
    xor     bh, bh                      /* the page */
1:  mov     al, bh
    out     0xA6, al
    xor     cx, cx
2:  push    cx
    mov     si, cx
    shl     si, 1
    mov     ax, word ptr [vk_segs+si]
    call    vk_one
    pop     cx
    inc     bp
    inc     cx
    cmp     cx, 4
    jb      2b
    inc     bh
    cmp     bh, 2
    jb      1b
    xor     al, al
    out     0xA6, al
    ret

/* vk_one: AX = window segment, BP = slot, BL = 0 save / 1 restore */
vk_one:
    push    bx
    mov     dx, word ptr [buf_seg]
    mov     di, bp
    shl     di, 11
    xor     si, si
    test    bl, bl
    jnz     1f
    call    vk_copy                     /* window -> buffer */
    pop     bx
    ret
1:  push    ax
    xchg    si, di
    xchg    ax, dx
    call    vk_copy                     /* buffer -> window */
    pop     ax
    mov     dx, word ptr [buf_seg]
    push    ds
    push    es
    mov     es, ax
    mov     ds, dx
    mov     si, bp
    shl     si, 11
    xor     di, di
    mov     cx, 0x400
    cld
    repe    cmpsw
    pop     es
    pop     ds
    setne   dl
    movzx   edx, dl
    mov     word ptr [vk_snm+0], 0
    mov     ax, bp
    add     al, '0'
    mov     byte ptr [vk_snm], al
    mov     si, offset vk_nsv
    mov     di, offset vk_snm
    call    vk_tag
    xor     eax, eax
    call    mk_rsv
    pop     bx
    ret

/* vk_banks: BL = 0 save, 1 restore, in the 256-colour mode (slots 8, 9) */
vk_banks:
    push    fs
    mov     ax, 0xE000
    mov     fs, ax
    mov     bp, 8
    mov     word ptr fs:[0x0004], 0
    mov     ax, 0xA800
    call    vk_one
    mov     bp, 9
    mov     word ptr fs:[0x0004], 1
    mov     ax, 0xA800
    call    vk_one
    mov     word ptr fs:[0x0004], 0
    pop     fs
    ret

vk_256on:
    mov     byte ptr [vk_256], 1
    mov     al, 0x01
    out     0x6A, al
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x21
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    ret
vk_256off:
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
    mov     byte ptr [vk_256], 0
    ret

/* ---------------------------------------------------------------- timed bodies */
vk_tcrb:                                /* 256 bytes: 88, read, C8, store NOT the read */
    push    es
    mov     ax, 0xA800
    mov     es, ax
    mov     bx, 0x200
    mov     cx, 256
1:  mov     al, 0x88
    out     0x7C, al
    mov     al, es:[bx]
    not     al
    mov     ah, al
    mov     al, 0xC8
    out     0x7C, al
    mov     es:[bx], ah
    inc     bx
    loop    1b
    pop     es
    ret
vk_tcrc:
    push    es
    mov     ax, 0xA800
    mov     es, ax
    mov     bx, 0x200
    mov     cx, 256
1:  mov     al, 0x88
    out     0x7C, al
    not     al
    mov     ah, al
    mov     al, 0xC8
    out     0x7C, al
    inc     bx
    loop    1b
    pop     es
    ret
vk_mvb:                                 /* SI-segment in [vk_srcs], offset [vk_srco] */
    push    ds
    push    es
    mov     es, word ptr [buf_seg]
    mov     di, VK_CPY
    mov     si, word ptr [vk_srco]
    mov     ds, word ptr [vk_srcs]
    mov     cx, 1024
    cld
    rep     movsw
    pop     es
    pop     ds
    ret
vk_cpb:
    push    ds
    push    es
    mov     es, word ptr [buf_seg]
    mov     di, VK_CPY
    mov     si, word ptr [vk_srco]
    mov     ds, word ptr [vk_srcs]
    mov     cx, 1024
    cld
    repe    cmpsw
    pushf
    pop     ax
    pop     es
    pop     ds
    mov     word ptr [vk_scx], cx
    mov     word ptr [vk_sfl], ax
    ret

/* vk_wtime: AL = window index (0 RAM .. 5 P256), DI = window name: K7 and the three loops */
vk_wtime:
    push    ax
    movzx   bx, al
    shl     bx, 1
    mov     ax, word ptr [vk_wseg+bx]
    test    ax, ax
    jnz     1f
    mov     ax, word ptr [buf_seg]
    mov     word ptr [vk_fptr], VK_CODE
    jmp     2f
1:  mov     word ptr [vk_fptr], 0
2:  mov     word ptr [vk_fptr+2], ax
    mov     word ptr [vk_wnmp], di
    /* K7 */
    mov     es, ax
    mov     di, word ptr [vk_fptr]
    mov     al, 0xFF
    call    vk_mk
    push    ds
    pop     es
    mov     si, offset vk_nk7
    mov     di, word ptr [vk_wnmp]
    call    vk_tag
    mov     ax, 0xFFFF
    call    row_mark
    mov     bx, offset vk_far
    mov     bp, offset vk_nulf
    call    vk_time
    xor     cx, cx
3:  push    cx
    mov     bx, cx
    mov     al, byte ptr [vk_lk+bx]
    mov     es, word ptr [vk_fptr+2]
    mov     di, word ptr [vk_fptr]
    call    vk_mk
    push    ds
    pop     es
    shl     bx, 1
    mov     si, word ptr [vk_lnm+bx]
    mov     di, word ptr [vk_wnmp]
    call    vk_tag
    mov     ax, 0xFFFF
    call    row_mark
    mov     bx, offset vk_far
    mov     bp, offset vk_nulf
    call    vk_time
    call    mk_rearm
    pop     cx
    inc     cx
    cmp     cx, 3
    jb      3b
    pop     ax
    ret
vk_nulf:                                /* the control: a far call of a lone retf */
    .byte   0xFF, 0x1E
    .word   vk_rptr
    ret

/* ---------------------------------------------------------------- the section */
sec_vcode:
    mov     si, offset nm_vcode
    mov     eax, WD_20S
    mov     bx, offset vk_exit
    call    sec_begin
    mov     word ptr [tag_sfx], 0
    mov     byte ptr [vk_sv], 0
    mov     byte ptr [vk_256], 0
    mov     byte ptr [vk_csv], 0
    mov     word ptr [vk_rptr], offset vk_ret
    mov     word ptr [vk_rptr+2], cs
    mov     al, 0x04
    call    query9a0
    mov     byte ptr [vk_q04], al
    cmp     word ptr [buf_seg], 0
    jne     1f
    mov     si, offset vk_tbuf
    call    skip_line
    jmp     vk_exit
1:  mov     al, 0x01                    /* 16-colour analogue: the E plane window */
    out     0x6A, al
    xor     bl, bl
    call    vk_save
    call    vk_256on
    xor     bl, bl
    call    vk_banks
    call    vk_256off
    mov     al, 0x01
    out     0x6A, al
    mov     byte ptr [vk_sv], 1
    /* the GDC cursor: CSRR */
    cli
    call    vk_gidle
    jc      2f
    mov     al, 0xE0
    call    vk_gcmd
    mov     bx, offset vk_csr
    mov     cx, 5
3:  push    cx
    xor     cx, cx
4:  in      al, 0xA0
    test    al, 0x01                    /* DATA READY */
    jnz     5f
    loop    4b
5:  in      al, 0xA2
    mov     byte ptr [bx], al
    inc     bx
    pop     cx
    loop    3b
    mov     byte ptr [vk_csv], 1
2:  sti

    /* SMC */
    mov     si, offset vk_tsmc
    mov     ax, 0xA800
    call    row_mark
    call    vk_es
    xor     di, di
    mov     al, 0x11
    call    vk_put3
    mov     dx, 0xA800
    xor     ax, ax
    xor     bl, bl
    call    vk_callf
    mov     byte ptr [vk_r], al
    mov     byte ptr es:[1], 0x22
    mov     dx, 0xA800
    xor     ax, ax
    xor     bl, bl
    call    vk_callf
    mov     ah, al
    mov     al, byte ptr [vk_r]
    mov     si, offset vk_tsmc
    call    vk_xab

    /* PAGE */
    mov     si, offset vk_tpage
    mov     ax, 0x00A6
    call    row_mark
    mov     ax, 0xA800
    call    vk_es
    xor     di, di
    xor     al, al
    out     0xA6, al
    mov     al, 0x11
    call    vk_put3
    mov     al, 1
    out     0xA6, al
    mov     al, 0x22
    call    vk_put3
    xor     al, al
    out     0xA6, al
    mov     dx, 0xA800
    xor     ax, ax
    xor     bl, bl
    call    vk_callf
    mov     byte ptr [vk_r], al
    mov     al, 1
    out     0xA6, al
    mov     dx, 0xA800
    xor     ax, ax
    xor     bl, bl
    call    vk_callf
    mov     ah, al
    xor     al, al
    out     0xA6, al
    mov     al, byte ptr [vk_r]
    mov     si, offset vk_tpage
    call    vk_xab

    /* GDC */
    mov     si, offset vk_tgdc
    mov     ax, 0x00A2
    call    row_mark
    mov     ax, 0xA800
    call    vk_es
    xor     di, di
    mov     al, 0x33
    call    vk_put3
    mov     dx, 0xA800
    xor     ax, ax
    xor     bl, bl
    call    vk_callf
    mov     byte ptr [vk_r], al
    cli
    mov     al, 0x80
    mov     si, offset vk_gst
    call    vk_grcg
    call    vk_gidle
    jc      6f
    mov     al, 0x4C
    call    vk_gcmd
    xor     al, al
    call    vk_gpar
    mov     al, 0x49
    call    vk_gcmd
    xor     al, al
    call    vk_gpar
    mov     al, 0x40
    call    vk_gpar
    mov     al, 0x08
    call    vk_gpar
    mov     al, 0x20
    call    vk_gcmd
    mov     al, 0xFF
    call    vk_gpar
    call    vk_gpar
    call    vk_gidle
    jnc     7f
6:  sti
    xor     al, al
    out     0x7C, al
    mov     si, offset vk_tgto
    call    skip_line
    jmp     8f
7:  sti
    xor     al, al
    out     0x7C, al
    mov     dx, 0xA800
    xor     ax, ax
    mov     bl, 0x44
    call    vk_callf
    mov     ah, al
    mov     al, byte ptr [vk_r]
    mov     si, offset vk_tgdc
    call    vk_xab
    mov     si, offset vk_tgdcw
    call    mk_x
    mov     ax, 0xA800
    call    vk_es
    mov     ax, word ptr es:[0]
    mov     si, offset vk_kw
    call    mk_kx4
    call    out_nl
8:
    /* FANR, FANE */
    mov     si, offset vk_tfanr
    mov     ax, 0x007C
    call    row_mark
    mov     ax, 0xB000
    call    vk_es
    mov     di, 0x10
    mov     al, 0x55
    call    vk_put3
    mov     ax, 0xE000
    call    vk_es
    mov     al, 0x99
    call    vk_put3
    mov     dx, 0xB000
    mov     ax, 0x10
    xor     bl, bl
    call    vk_callf
    mov     byte ptr [vk_r], al
    mov     dx, 0xE000
    mov     ax, 0x10
    xor     bl, bl
    call    vk_callf
    mov     byte ptr [vk_r+1], al
    mov     al, 0x80
    mov     si, offset vk_fst
    call    vk_grcg
    mov     ax, 0xA800
    call    vk_es
    mov     word ptr es:[0x10], ax
    xor     al, al
    out     0x7C, al
    mov     dx, 0xB000
    mov     ax, 0x10
    mov     bl, 0x66
    call    vk_callf
    mov     ah, al
    mov     al, byte ptr [vk_r]
    mov     si, offset vk_tfanr
    call    vk_xab
    mov     dx, 0xE000
    mov     ax, 0x10
    mov     bl, 0xAA
    call    vk_callf
    mov     ah, al
    mov     al, byte ptr [vk_r+1]
    mov     si, offset vk_tfane
    call    vk_xab

    /* PEGC */
    mov     si, offset vk_tpegc
    mov     ax, 0x006A
    call    row_mark
    call    vk_256on
    mov     ax, 0xE000
    mov     fs, ax
    mov     ax, 0xA800
    call    vk_es
    mov     di, 0x20
    mov     word ptr fs:[4], 0
    mov     al, 0x77
    call    vk_put3
    mov     word ptr fs:[4], 1
    mov     al, 0x88
    call    vk_put3
    mov     word ptr fs:[4], 0
    mov     dx, 0xA800
    mov     ax, 0x20
    xor     bl, bl
    call    vk_callf
    mov     byte ptr [vk_r], al
    mov     word ptr fs:[4], 1
    mov     dx, 0xA800
    mov     ax, 0x20
    xor     bl, bl
    call    vk_callf
    mov     word ptr fs:[4], 0
    mov     ah, al
    mov     al, byte ptr [vk_r]
    mov     si, offset vk_tpegc
    call    vk_xab
    mov     al, 5
    mov     di, offset vk_np256
    call    vk_wtime                    /* P256: bank 0 at A800:0000 */
    call    vk_256off
    mov     al, 0x01
    out     0x6A, al

    /* TCR */
    mov     si, offset vk_ttcr
    mov     ax, 0x007C
    call    row_mark
    call    vk_tseed
    mov     al, 0x88
    mov     si, offset vk_tst
    call    vk_grcg
    mov     ax, 0xA800
    call    vk_es
    xor     bx, bx
9:  mov     al, 0x88
    out     0x7C, al
    mov     al, es:[0x200+bx]
    mov     byte ptr [vk_tc+bx], al
    not     al
    mov     ah, al
    mov     al, 0xC8
    out     0x7C, al
    mov     es:[0x200+bx], ah
    inc     bx
    cmp     bx, 16
    jb      9b
    mov     al, 0x88
    out     0x7C, al
    xor     bx, bx
10: mov     al, es:[0x200+bx]
    mov     byte ptr [vk_tr+bx], al
    inc     bx
    cmp     bx, 16
    jb      10b
    xor     al, al
    out     0x7C, al
    mov     si, offset vk_ttcr
    call    mk_x
    mov     si, offset vk_kc
    mov     bx, offset vk_tc
    mov     cx, 16
    call    mk_hexs
    mov     si, offset vk_kr
    mov     bx, offset vk_tr
    mov     cx, 16
    call    mk_hexs
    call    out_nl
    mov     al, 0x88
    mov     si, offset vk_tst
    call    vk_grcg
    mov     si, offset vk_ttcrl
    mov     ax, 0x007C
    call    row_mark
    mov     bx, offset vk_tcrb
    mov     bp, offset vk_tcrc
    call    vk_time
    xor     al, al
    out     0x7C, al
    call    mk_rearm

    /* the windows */
    xor     al, al
    out     0xA6, al
    mov     al, 0
    mov     di, offset vk_nram
    call    vk_wtime
    mov     al, 1
    mov     di, offset vk_na8
    call    vk_wtime
    mov     al, 2
    mov     di, offset vk_nb0
    call    vk_wtime
    mov     al, 3
    mov     di, offset vk_nb8
    call    vk_wtime
    mov     al, 4
    mov     di, offset vk_ne0
    call    vk_wtime

    /* the strings: A800:0000 holds the A8 leg's last routine; RAM gets a copy */
    mov     word ptr [vk_srcs], 0xA800
    mov     word ptr [vk_srco], 0
    mov     si, offset vk_tmva
    mov     ax, 0xFFFF
    call    row_mark
    mov     bx, offset vk_mvb
    mov     bp, offset vk_nul
    call    vk_time
    push    ds
    push    es
    mov     ax, word ptr [buf_seg]
    mov     ds, ax
    mov     es, ax
    mov     si, VK_CPY
    mov     di, VK_SRC
    mov     cx, 1024
    cld
    rep     movsw
    pop     es
    pop     ds
    mov     si, offset vk_tcpa
    mov     ax, 0xFFFF
    call    row_mark
    mov     bx, offset vk_cpb
    mov     bp, offset vk_nul
    call    vk_time
    mov     si, offset vk_tstr
    call    mk_x
    mov     ax, word ptr [vk_scx]
    mov     si, offset vk_kcx
    call    mk_kx4
    mov     ax, word ptr [vk_sfl]
    and     ax, 0x08D5
    mov     si, offset vk_kfl
    call    mk_kx4
    call    out_nl
    mov     ax, word ptr [buf_seg]
    mov     word ptr [vk_srcs], ax
    mov     word ptr [vk_srco], VK_SRC
    mov     si, offset vk_tmvr
    mov     ax, 0xFFFF
    call    row_mark
    mov     bx, offset vk_mvb
    mov     bp, offset vk_nul
    call    vk_time
    mov     si, offset vk_tcpr
    mov     ax, 0xFFFF
    call    row_mark
    mov     bx, offset vk_cpb
    mov     bp, offset vk_nul
    call    vk_time

vk_exit:
    call    sec_disarm
    push    ds
    pop     es
    xor     al, al
    out     0x7C, al
    out     0xA6, al
    cmp     byte ptr [vk_256], 0
    je      1f
    call    vk_256off
1:  cmp     byte ptr [vk_sv], 0
    je      2f
    call    vk_256on
    mov     bl, 1
    call    vk_banks
    call    vk_256off
    mov     si, offset vk_nbank
    xor     eax, eax
    call    rs_default
    mov     al, 0x01
    out     0x6A, al
    mov     bl, 1
    call    vk_save
2:  push    ds
    pop     es
    xor     al, al
    out     0x7C, al
    out     0xA6, al
    mov     si, offset vk_n7c
    xor     eax, eax
    call    rs_default
    cmp     byte ptr [vk_csv], 0
    je      3f
    cli
    call    vk_gidle
    mov     al, 0x49
    call    vk_gcmd
    mov     al, byte ptr [vk_csr]
    call    vk_gpar
    mov     al, byte ptr [vk_csr+1]
    call    vk_gpar
    mov     al, byte ptr [vk_csr+2]
    call    vk_gpar
    sti
    mov     si, offset vk_ncsr
    mov     eax, dword ptr [vk_csr]
    and     eax, 0x00FFFFFF
    call    rs_default
3:  mov     al, byte ptr [vk_q04]
    and     al, 1
    out     0x6A, al
    mov     al, 0x04
    call    query9a0
    mov     ah, al
    and     ah, 1
    mov     al, byte ptr [vk_q04]
    and     al, 1
    mov     si, offset vk_n6a
    call    mk_rs8
    call    sec_end
    ret

/* vk_tseed: planes B R G at A800:0200 + i, i = 0..15; GRCG off, page 0 */
vk_tseed:
    xor     al, al
    out     0x7C, al
    xor     bx, bx
1:  mov     ax, 0xA800
    mov     es, ax
    mov     al, bl
    mov     ah, 0x11
    mul     ah
    mov     es:[0x200+bx], al
    mov     ax, 0xB000
    mov     es, ax
    mov     al, bl
    xor     al, 0x5A
    mov     es:[0x200+bx], al
    mov     ax, 0xB800
    mov     es, ax
    mov     al, 0xF0
    sub     al, bl
    mov     es:[0x200+bx], al
    inc     bx
    cmp     bx, 16
    jb      1b
    mov     ax, 0xA800
    mov     es, ax
    ret

    VARS
    .p2align 2
vk_fptr:    .long 0
vk_rptr:    .long 0
vk_csr:     .long 0, 0
vk_tagb:    .space 24
vk_snm:     .word 0
vk_wnmp:    .word 0
vk_srcs:    .word 0
vk_srco:    .word 0
vk_scx:     .word 0
vk_sfl:     .word 0
vk_tc:      .space 16
vk_tr:      .space 16
vk_r:       .byte 0, 0
vk_ab:      .word 0
vk_q04:     .byte 0
vk_sv:      .byte 0
vk_256:     .byte 0
vk_csv:     .byte 0
    ENDVARS
