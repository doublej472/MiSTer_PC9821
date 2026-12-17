/* sec_gdcrun.inc - /GDCRUN (XE10L.COM): the graphics GDC's figures replayed from a generated
 * command stream (sec_gdcrs.inc, tools/hwprobe/gdcfig/gdcfig_gen.py --xe10l) and read back from
 * GVRAM (K3.3, K3.4, K3.6). In 640x400 colour (INT 18h AH=42h CH=C0, AH=40h), the GRCG off,
 * access page 0, every byte through 0xA2/0xA0 after FIFO FULL clears (gdcfig.s's protocol):
 *  ARC<D>_<o>   arcs with D = 5, 20, 63, 127 in the eight octants about (320, 200), plane B
 *               (K3.3: KIT1-XE10-GDCFIG.BIN holds radii 15-95 only)
 *  WDAT_M<m>    MASK 00FF / 0F0F / 5555 after CSRW, then 8 WDAT words FFFF (direction 2)
 *  LINE_M<m>    the same masks on a 128-dot horizontal FIGD line
 *  EAD<a>_D<d>  CSRW to EAD 00001, 10001, 3FFFE, 7FFFE (P3 bits 2:0 = EAD 18:16), MASK FFFF,
 *               4 WDAT words A55A in direction 2 or 6: the address borrow and carry (K3.4).
 *               These rows run in the 16-colour mode (0x6A <- 01, the as-found mode back after
 *               the row) so plane E (0xE0000) is mapped for the corner dump
 *  EADCTL_0FFFE (written here, not generated) one WDAT word A55A at EAD 0FFFE, no carry: the
 *               control for the corner dump, expected at plane G bytes 7FFC-7FFD (G:3FFE;
 *               NP2kai io/gdc_sub.c gdcplaneseg[] = {VRAM_E, VRAM_B, VRAM_R, VRAM_G})
 *  GCH_<w>      gdcfig's last character (GCHRD zoom 2, direction 0, GRCG RMW tile FF FF FF 00)
 *               with the GRCG turned off straight after the command, 104 us after it, 1 ms after
 *               it, and (GCH_IDLE) after the first status read with DRAWING clear, which on the
 *               Xe10 is no end-of-draw wait: D104US read DRAWING set after two such reads
 *               (K3.6: the machine drew the last character on plane B only, KIT1-XE10-GDCFIG.BIN)
 *  GCH_POLL / LINE_POLL (written here) GCH_D0's and LINE_M00FF's streams up to their GCHRD /
 *               FIGD command, then 0xA0 polled without a break for 1 ms: the first status (s0=),
 *               the polls (polls=), the PIT channel 0 count at the command (p0=) and every change
 *               of the DRAWING bit (bit 3) with the PIT count read after it (tr= st@pit, at most
 *               16; each stamp costs about three I/O cycles in which no poll runs)
 * Each row clears its dump regions first; after it: X GDCRUN <tag> st= to= ip= rto= csrr=
 * (ip = the polls of the final idle wait, rto = CSRR bytes read after 1000 polls without DATA
 * READY; CSRR, 0xE0: the EAD and dAD after the figure), then the nonzero words of each region
 * (D<k> off:word), or for the EAD rows the first and last 8 bytes of planes B, R, G, E on access
 * pages 0 and 1 (C<page><plane> lo= hi=).
 * RESTORE: both GVRAM pages (planes B, R, G, E) saved to the 256 KiB buffer and copied back;
 * the GRCG off and its tile 0; ZOOM 00, MASK FFFF and ROP 0 on the slave GDC; access page 0;
 * the graphics display as found.
 */

tc_gdcrun:  .asciz "0xA2/0xA0(the sec_gdcrs.inc streams; ZOOM 00 MASK FFFF ROP 0 after) 0x7C=C0/00 0x7E 0xA6=00/01 0x6A=01/00(EAD rows, 8 colours as found) GVRAM pages 0-1 x4 planes(saved,restored; plane E not readable in 8 colours) INT18h AH=42/40 then AH=41/42/40 as found"
nm_gdcrun:  .asciz "GDCRUN"
tl_gdcrun:  .word 0
rs_grbuf:   .asciz "buffer_under_256k"
n_grgv:     .asciz "GVRAM_P0P1"
n_grgdc:    .asciz "GDC_ZOOM_MASK_ROP"
n_gra6:     .asciz "PA6_PAGE"
gr_fin:     .byte 1, 0x46, 2, 0x00, 1, 0x4A, 2, 0xFF, 2, 0xFF, 1, 0x20, 0, 0

gr_gv:
    push    ax
    push    bx
    push    cx
    push    si
    push    di
    push    ds
    push    es
    mov     byte ptr cs:[gr_op], al
    xor     edx, edx
    xor     bx, bx
1:  mov     al, bl
    shr     al, 2
    out     0xA6, al
    mov     di, bx
    and     di, 3
    shl     di, 1
    mov     cx, word ptr cs:[gs_segs + di]
    mov     ax, bx
    shl     ax, 11
    add     ax, word ptr cs:[buf_seg]
    cld
    xor     si, si
    xor     di, di
    cmp     byte ptr cs:[gr_op], 0
    jne     2f
    mov     ds, cx
    mov     es, ax
    push    cx
    mov     cx, 0x4000
    rep     movsw
    pop     cx
    jmp     4f
2:  mov     ds, ax
    mov     es, cx
    mov     cx, 0x4000
    rep     movsw
    xor     si, si
    xor     di, di
    mov     cx, 0x4000
3:  mov     ax, word ptr [si]
    cmp     ax, word ptr es:[di]
    je      31f
    inc     edx
31: add     si, 2
    add     di, 2
    loop    3b
4:  inc     bx
    cmp     bx, 8
    jb      1b
    mov     al, 0
    out     0xA6, al
    pop     es
    pop     ds
    pop     di
    pop     si
    pop     cx
    pop     bx
    pop     ax
    ret

gr_reg:
    pushad
    push    es
    mov     byte ptr [gr_op], al
    mov     es, word ptr [si]
    mov     di, word ptr [si+2]
    mov     dx, word ptr [si+6]
    mov     word ptr [gr_cnt], 0
1:  push    di
    mov     cx, word ptr [si+4]
2:  cmp     byte ptr [gr_op], 0
    jne     3f
    mov     word ptr es:[di], 0
    jmp     5f
3:  mov     ax, word ptr es:[di]
    test    ax, ax
    jz      5f
    mov     ax, word ptr [gr_cnt]
    push    dx
    xor     dx, dx
    mov     bx, 12
    div     bx
    test    dx, dx
    pop     dx
    jnz     4f
    cmp     word ptr [gr_cnt], 0
    je      31f
    call    out_nl
31: call    gr_dhead
4:  call    out_sp
    mov     ax, di
    call    out_x4
    mov     al, ':'
    call    out_c
    mov     ax, word ptr es:[di]
    call    out_x4
    inc     word ptr [gr_cnt]
5:  add     di, 2
    loop    2b
    pop     di
    add     di, 80
    dec     dx
    jnz     1b
    cmp     byte ptr [gr_op], 0
    je      6f
    cmp     word ptr [gr_cnt], 0
    jne     7f
    call    gr_dhead
7:  PS      " n="
    movzx   eax, word ptr [gr_cnt]
    call    out_d
    call    out_nl
6:  pop     es
    popad
    ret
gr_dhead:
    push    si
    mov     si, offset k_X
    call    row_start
    mov     si, word ptr [gr_tag]
    call    out_s
    PS      " D"
    mov     al, byte ptr [gr_k]
    call    out_nib
    pop     si
    ret

gr_corner:
    pushad
    push    es
    mov     byte ptr [gr_op], al
    xor     bx, bx
1:  mov     al, bl
    shr     al, 2
    out     0xA6, al
    mov     di, bx
    and     di, 3
    shl     di, 1
    mov     es, word ptr [gs_segs + di]
    cmp     byte ptr [gr_op], 0
    jne     2f
    xor     eax, eax
    mov     dword ptr es:[0], eax
    mov     dword ptr es:[4], eax
    mov     dword ptr es:[0x7FF8], eax
    mov     dword ptr es:[0x7FFC], eax
    jmp     3f
2:  mov     eax, dword ptr es:[0]
    mov     dword ptr [gr_c], eax
    mov     eax, dword ptr es:[4]
    mov     dword ptr [gr_c+4], eax
    mov     eax, dword ptr es:[0x7FF8]
    mov     dword ptr [gr_c+8], eax
    mov     eax, dword ptr es:[0x7FFC]
    mov     dword ptr [gr_c+12], eax
    mov     si, offset k_X
    call    row_start
    mov     si, word ptr [gr_tag]
    call    out_s
    PS      " C"
    mov     al, bl
    shr     al, 2
    call    out_nib
    mov     al, bl
    and     al, 3
    call    out_nib
    PS      " lo="
    xor     si, si
4:  mov     al, byte ptr [gr_c + si]
    call    out_x2
    inc     si
    cmp     si, 8
    jb      4b
    PS      " hi="
5:  mov     al, byte ptr [gr_c + si]
    call    out_x2
    inc     si
    cmp     si, 16
    jb      5b
    call    out_nl
3:  inc     bx
    cmp     bx, 8
    jb      1b
    mov     al, 0
    out     0xA6, al
    pop     es
    popad
    ret

gr_run:
    push    ax
    push    dx
    push    si
    mov     dx, 0xA0
1:  lodsw
    cmp     al, 0
    je      9f
    cmp     al, 1
    jne     2f
    mov     al, ah
    call    vc_gcmd
    jmp     1b
2:  cmp     al, 2
    jne     3f
    mov     al, ah
    call    vc_gpar
    jmp     1b
3:  cmp     al, 3
    jne     4f
    call    vc_gidle
    jmp     1b
4:  cmp     al, 4
    jne     5f
    mov     al, ah
    out     0x7C, al
    jmp     1b
5:  cmp     al, 5
    jne     6f
    mov     al, ah
    out     0x7E, al
    jmp     1b
6:  movzx   eax, ah
    shl     eax, 2
    call    vc_wait
    jmp     1b
9:  pop     si
    pop     dx
    pop     ax
    ret

gr_row:
    pushad
    mov     si, word ptr [bx]
    mov     word ptr [gr_tag], si
    mov     ax, 0xA2
    call    row_mark
    mov     al, 0
    out     0x7C, al
    mov     si, word ptr [bx+4]
1:  cmp     word ptr [si], 0
    je      2f
    mov     al, 0
    call    gr_reg
    add     si, 8
    jmp     1b
2:  test    byte ptr [bx+6], 2
    jz      3f
    mov     al, 0x01                    /* 16 colours: plane E mapped at 0xE0000 */
    out     0x6A, al
    test    byte ptr [gr_q04], 0x01
    jnz     27f
    mov     byte ptr [gr_m16], 1
27: mov     al, 0
    call    gr_corner
3:  mov     word ptr [vc_gto], 0
    mov     byte ptr [gm_rto], 0
    mov     si, word ptr [bx+2]
    cli
    call    gr_run
    sti
    mov     dx, 0xA0
    call    gr_gidle
    in      al, 0xA0
    mov     byte ptr [gr_st], al
    mov     al, 0
    out     0x7C, al
    mov     dword ptr [gr_c], 0xFFFFFFFF
    mov     byte ptr [gr_c+4], 0xFF
    test    byte ptr [bx+6], 1
    jz      5f
    mov     al, 0xE0
    call    vc_gcmd
    xor     di, di
4:  call    gm_rd
    mov     byte ptr [gr_c + di], al
    inc     di
    cmp     di, 5
    jb      4b
5:  mov     si, offset k_X
    call    row_start
    mov     si, word ptr [gr_tag]
    call    out_s
    PS      " st="
    mov     al, byte ptr [gr_st]
    call    out_x2
    PS      " to="
    movzx   eax, word ptr [vc_gto]
    call    out_d
    PS      " ip="
    mov     eax, dword ptr [gr_ip]
    call    out_d
    PS      " rto="
    movzx   eax, byte ptr [gm_rto]
    call    out_d
    PS      " csrr="
    xor     di, di
6:  mov     al, byte ptr [gr_c + di]
    call    vc_x2s
    inc     di
    cmp     di, 5
    jb      6b
    call    out_nl
    mov     si, word ptr [bx+4]
    mov     byte ptr [gr_k], 0
7:  cmp     word ptr [si], 0
    je      8f
    mov     al, 1
    call    gr_reg
    add     si, 8
    inc     byte ptr [gr_k]
    jmp     7b
8:  test    byte ptr [bx+6], 2
    jz      9f
    mov     al, 1
    call    gr_corner
    call    gr_m8
9:  popad
    ret

/* gr_m8: the as-found 8-colour mode back (0x6A <- 00) when a row set 16 colours */
gr_m8:
    cmp     byte ptr [gr_m16], 0
    je      1f
    mov     byte ptr [gr_m16], 0
    push    ax
    mov     al, 0x00
    out     0x6A, al
    pop     ax
1:  ret

/* gr_gidle: vc_gidle's wait (DX = 0xA0) with its polls counted: [gr_ip] = polls until the
 * status read (st & 0C) = 04 (VC_GSPIN: none did; vc_gto counts it). */
gr_gidle:
    push    ecx
    push    ax
    xor     ecx, ecx
1:  in      al, dx
    inc     ecx
    and     al, 0x0C
    cmp     al, 0x04
    je      2f
    cmp     ecx, VC_GSPIN
    jb      1b
    inc     word ptr [vc_gto]
2:  mov     dword ptr [gr_ip], ecx
    pop     ax
    pop     ecx
    ret

/* gr_runto: SI = a gr_run stream, [gr_stopc] = a command byte: the stream run up to and
 * including the first op-1 pair carrying that command. DX = 0xA0. */
gr_runto:
1:  lodsw
    cmp     al, 0
    je      9f
    cmp     al, 1
    jne     2f
    mov     al, ah
    call    vc_gcmd
    cmp     al, byte ptr [gr_stopc]
    je      9f
    jmp     1b
2:  cmp     al, 2
    jne     3f
    mov     al, ah
    call    vc_gpar
    jmp     1b
3:  cmp     al, 4
    jne     4f
    mov     al, ah
    out     0x7C, al
    jmp     1b
4:  cmp     al, 5
    jne     1b
    mov     al, ah
    out     0x7E, al
    jmp     1b
9:  ret

/* gr_poll: SI = tag, DI = stream, AL = its figure command: X GDCRUN <tag> s0= p0= polls=
 * end= tr=: the status polled from the command for 1 ms, every DRAWING change PIT-stamped. */
gr_poll:
    pushad
    mov     word ptr [gr_tag], si
    mov     byte ptr [gr_stopc], al
    mov     ax, 0xA2
    call    row_mark
    mov     dx, 0xA0
    call    vc_gidle
    mov     si, di
    cli
    call    gr_runto
    call    pit_read
    mov     word ptr [gr_p0], ax
    in      al, 0xA0
    mov     byte ptr [gr_st0], al
    mov     bl, al
    mov     dword ptr [gr_ip], 1
    mov     byte ptr [gr_ntr], 0
    mov     eax, T_1MS
    call    dl_start
1:  mov     cx, 64
2:  in      al, 0xA0
    inc     dword ptr [gr_ip]
    mov     ah, al
    xor     ah, bl
    test    ah, 0x08
    jz      3f
    mov     bl, al
    movzx   di, byte ptr [gr_ntr]
    cmp     di, 16
    jae     3f
    mov     byte ptr [gr_trs + di], al
    shl     di, 1
    call    pit_read
    mov     word ptr [gr_trp + di], ax
    inc     byte ptr [gr_ntr]
    mov     al, bl
3:  loop    2b
    call    dl_check
    jnc     1b
    mov     byte ptr [gr_st], bl
    call    gr_gidle
    sti
    mov     al, 0
    out     0x7C, al
    mov     si, offset k_X
    call    row_start
    mov     si, word ptr [gr_tag]
    call    out_s
    PS      " s0="
    mov     al, byte ptr [gr_st0]
    call    out_x2
    PS      " p0="
    mov     ax, word ptr [gr_p0]
    call    out_x4
    PS      " polls="
    mov     eax, dword ptr [gr_ip]
    call    out_d
    PS      " end="
    mov     al, byte ptr [gr_st]
    call    out_x2
    PS      " tr="
    movzx   cx, byte ptr [gr_ntr]
    xor     di, di
    test    cx, cx
    jnz     4f
    mov     al, '-'
    call    out_c
    jmp     6f
4:  mov     al, byte ptr [gr_trs + di]
    call    out_x2
    mov     al, '@'
    call    out_c
    push    di
    shl     di, 1
    mov     ax, word ptr [gr_trp + di]
    pop     di
    call    out_x4
    inc     di
    cmp     di, cx
    jae     6f
    mov     al, ','
    call    out_c
    jmp     4b
6:  call    out_nl
    popad
    ret

/* the hand-written control row (gr_row's table layout) */
gr_ctl:     .word   gr_tc0, gr_sc0, gr_dc0, 3
gr_tc0:     .asciz "EADCTL_0FFFE"
gr_sc0:
    .byte 1, 0x20, 1, 0x49, 2, 0xFE, 2, 0xFF, 2, 0x00, 1, 0x4A, 2, 0xFF, 2, 0xFF
    .byte 1, 0x4C, 2, 0x02, 2, 0x00, 2, 0x00, 2, 0x08, 2, 0x00, 2, 0x08, 2, 0x00
    .byte 2, 0xFF, 2, 0x3F, 2, 0xFF, 2, 0x3F, 1, 0x20, 2, 0x5A, 2, 0xA5, 3, 0x00
    .byte 0, 0
gr_dc0:     .word 0
gr_tgp:     .asciz "GCH_POLL"
gr_tlp:     .asciz "LINE_POLL"

sec_gdcrun:
    mov     si, offset nm_gdcrun
    mov     eax, WD_20S
    mov     bx, offset gdcrun_exit
    call    sec_begin
    mov     byte ptr [gr_sv], 0
    mov     byte ptr [gr_m16], 0
    mov     byte ptr [vc_gdisp], 0
    cmp     word ptr [buf_paras], 0x4000
    jae     1f
    mov     si, offset rs_grbuf
    call    skip_line
    jmp     gdcrun_exit
1:  mov     al, 0
    out     0x7C, al
    call    gr_gv
    mov     byte ptr [gr_sv], 1
    call    vc_gsave
    call    vc_g400
    mov     al, 0
    out     0xA6, al
    mov     si, offset k_STATE
    call    info_start
    PS      "a0="
    in      al, 0xA0
    call    out_x2
    PS      " q04="
    mov     al, 0x04
    call    query9a0
    mov     byte ptr [gr_q04], al
    call    out_x2
    call    vc_mstate
    call    out_nl
    mov     bx, offset gr_rows
2:  cmp     word ptr [bx], 0
    je      21f
    call    gr_row
    call    vc_rearm
    add     bx, 8
    jmp     2b
21: mov     bx, offset gr_ctl
    call    gr_row
    call    vc_rearm
    mov     si, offset gr_tgp
    mov     di, offset gr_s44
    mov     al, 0x68
    call    gr_poll
    call    vc_rearm
    mov     si, offset gr_tlp
    mov     di, offset gr_s33
    mov     al, 0x6C
    call    gr_poll
gdcrun_exit:
    call    sec_disarm
    cmp     byte ptr [gr_sv], 0
    je      3f
    mov     byte ptr [gr_sv], 0
    call    gr_m8
    call    vc_grcg0
    mov     dx, 0xA0
    call    vc_gidle
    mov     si, offset gr_fin
    call    vc_gstream
    call    vc_gidle
    mov     si, offset n_grgdc
    xor     eax, eax
    call    rs_default
    mov     al, 0
    out     0xA6, al
    mov     si, offset n_gra6
    xor     eax, eax
    call    rs_default
    call    vc_grest
    mov     al, 1
    call    gr_gv
    mov     si, offset n_grgv
    xor     eax, eax
    mov     cx, 0x0204
    mov     bl, 3
    call    rs_line
3:  call    sec_end
    ret

    VARS
    .p2align 2
gr_c:       .space 16
gr_ip:      .long 0
gr_trp:     .space 32
gr_trs:     .space 16
gr_p0:      .word 0
gr_tag:     .word 0
gr_cnt:     .word 0
gr_st:      .byte 0
gr_op:      .byte 0
gr_k:       .byte 0
gr_sv:      .byte 0
gr_q04:     .byte 0
gr_m16:     .byte 0
gr_stopc:   .byte 0
gr_st0:     .byte 0
gr_ntr:     .byte 0
    ENDVARS
