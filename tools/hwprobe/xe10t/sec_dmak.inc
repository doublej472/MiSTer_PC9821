/* sec_dmak.inc - /DMAK (XE10N): the uPD71071 with the floppy controller as the DMA source,
 * READ DATA only, on the prepared scratch disk in drive 1 (DA/UA 0x90; C0 H0 R1 is
 * mkscratch.py's marker sector, refused otherwise). Plan items K5.5, K5.6, K5.7.
 *
 *   PORTS    0x29 (bank-boundary mode), the bank ports 0x21/0x23/0x25/0x27 and the extended
 *            bank window 0x0E05/0x0E07/0x0E09/0x0E0B as found (reads), 0x11 (TC bits)
 *   BANK23   0x23 <- 0x5A, read; 0x23 <- 0xFF, read (channel 2 masked; every DMA row below
 *            programs it again)
 *   REF      READ DATA C0 H0 R1 (1024 bytes) into a plain buffer: the reference
 *   WRAP m k 0x29 <- 0x02 | m << 2 (channel 2's mode field m), then READ DATA R1 with the
 *            buffer at 0x200 before the k-th 64 KiB boundary of the RAM buffer: where the
 *            second half lands (a_ok: the first half in place; carry_ok: after the boundary,
 *            the bank incremented; wrap_ok: at the start of the same bank), the channel's
 *            address and count after the terminal count, 0x23 and 0x11 read after
 *   E0004    the as-found display mode is the digital 8-colour one (0x9A0 query 04 = 0, else
 *            0x6A <- 00 for the row and 01 after): READ DATA R1 with a 4-byte count at
 *            physical 0xE0004; the CPU view of 0xE0000-0xE000F before and after (WBINVD)
 *   STALLx   K5.7: a CPU loop (L0: registers only; L1: one byte read per 32 bytes over 64 KiB
 *            of the RAM buffer) runs while an 8-sector READ DATA moves 8 KiB by DMA, and idle
 *            for 300 ms: iterations and ticks split by whether the channel's count moved
 *            since the previous sample, the first move and the terminal count's times
 * 0x29 is left at 0x06 for channel 2 (the firmware's own write, BANK4@0x6238-0x623F, as
 * xe10z.s /D29 records). The floppy frame (IMR, vector 0x13, the motor, channel 2 masked) is
 * sec_ncom.inc's nx_fdopen / nx_fdclose.
 */
tc_dmak:    .asciz "0x0A(IMR bits 2,3,restored) IVT[13](EOI stub,restored) 0x92(SDS/SIS/RECAL/READID/READDATA unit 0 only) 0x94=08,09,0C(only if 0480.4) BDA0485 DMA-ch2(0x09,0x0B,0x15,0x17,0x19,0x23=5A,FF) 0x29=02,06,0A,0E(ch2; left 06) 0x6A=00/01(only if 16-colour) phys E0004(4 bytes) RAM-buffer"
nm_dmak:    .asciz "DMAK"

    .equ DK_REF, 0x8000

/* dk_seg: EBX = physical -> ES = its segment, DI = its offset (0..15). */
dk_seg:
    push    eax
    mov     eax, ebx
    shr     eax, 4
    mov     es, ax
    mov     di, bx
    and     di, 15
    pop     eax
    ret

/* dk_fill: EBX = physical, CX = bytes, AL = byte. */
dk_fill:
    pushad
    push    es
    call    dk_seg
    rep     stosb
    pop     es
    popad
    ret

/* dk_cmp: EBX, ESI = physical, CX = bytes -> EAX = equal bytes. */
dk_cmp:
    push    ebx
    push    ecx
    push    edx
    push    esi
    push    edi
    push    ds
    push    es
    call    dk_seg
    mov     ebx, esi
    mov     eax, ebx
    shr     eax, 4
    mov     ds, ax
    mov     si, bx
    and     si, 15
    xor     edx, edx
1:  mov     al, byte ptr [si]
    cmp     al, byte ptr es:[di]
    jne     2f
    inc     edx
2:  inc     si
    inc     di
    loop    1b
    mov     eax, edx
    pop     es
    pop     ds
    pop     edi
    pop     esi
    pop     edx
    pop     ecx
    pop     ebx
    ret

/* dk_view: print " <SI key>=" and 16 bytes of physical 0xE0000 (the CPU's view). */
dk_view:
    push    ax
    push    bx
    push    es
    call    out_sp
    call    out_s
    mov     al, '='
    call    out_c
    mov     ax, 0xE000
    mov     es, ax
    xor     bx, bx
1:  mov     al, byte ptr es:[bx]
    call    out_x2
    inc     bx
    cmp     bx, 16
    jb      1b
    pop     es
    pop     bx
    pop     ax
    ret

/* dk_pport: DX = port -> " pXXXX=VV" */
dk_pport:
    PS      " p"
    mov     ax, dx
    call    out_x4
    mov     al, '='
    call    out_c
    in      al, dx
    jmp     out_x2

/* ---- the stall hook (K5.7): one unit of work, then the channel's count and the ARTIC ---- */
dk_work:
    cmp     byte ptr [dk_kind], 0
    jne     2f
    mov     cx, 64
1:  dec     cx
    jnz     1b
    jmp     3f
2:  mov     cx, 64
    mov     bx, word ptr [dk_ptr]
21: mov     al, byte ptr fs:[bx]
    add     bx, 32
    dec     cx
    jnz     21b
    mov     word ptr [dk_ptr], bx
3:  inc     dword ptr [dk_n]
    call    nx_dmard
    call    artic_read
    mov     ebx, eax
    sub     eax, dword ptr [dk_tl]
    and     eax, 0x00FFFFFF
    mov     dword ptr [dk_tl], ebx
    cmp     dx, word ptr [dk_cl]
    je      4f
    mov     word ptr [dk_cl], dx
    add     dword ptr [dk_tka], eax
    inc     dword ptr [dk_ita]
    cmp     dword ptr [dk_tf], 0xFFFFFFFF
    jne     31f
    push    eax
    call    nx_now
    mov     dword ptr [dk_tf], eax
    pop     eax
31: cmp     dx, 0xFFFF
    jne     5f
    cmp     dword ptr [dk_ttc], 0xFFFFFFFF
    jne     5f
    call    nx_now
    mov     dword ptr [dk_ttc], eax
    jmp     5f
4:  add     dword ptr [dk_tkg], eax
    inc     dword ptr [dk_itg]
5:  ret

dk_sreset:
    xor     eax, eax
    mov     dword ptr [dk_n], eax
    mov     dword ptr [dk_ita], eax
    mov     dword ptr [dk_tka], eax
    mov     dword ptr [dk_itg], eax
    mov     dword ptr [dk_tkg], eax
    dec     eax
    mov     dword ptr [dk_tf], eax
    mov     dword ptr [dk_ttc], eax
    mov     word ptr [dk_ptr], 0
    call    nx_dmard
    mov     word ptr [dk_cl], dx
    call    artic_read
    mov     dword ptr [dk_tl], eax
    ret

/* dk_spr: " it_mv= tk_mv= it_st= tk_st= t_first= t_tc=" */
dk_spr:
    mov     eax, dword ptr [dk_ita]
    mov     si, offset dk_k_itm
    call    out_kd
    mov     eax, dword ptr [dk_tka]
    mov     si, offset dk_k_tkm
    call    out_kd
    mov     eax, dword ptr [dk_itg]
    mov     si, offset dk_k_its
    call    out_kd
    mov     eax, dword ptr [dk_tkg]
    mov     si, offset dk_k_tks
    call    out_kd
    PS      " t_first="
    mov     eax, dword ptr [dk_tf]
    call    nx_pt
    PS      " t_tc="
    mov     eax, dword ptr [dk_ttc]
    jmp     nx_pt

/* dk_stall: AL = loop kind (0, 1): the idle run (300 ms) then the run under an 8-sector READ. */
dk_stall:
    mov     byte ptr [dk_kind], al
    mov     ax, word ptr [dk_p1seg]
    mov     fs, ax
    mov     si, offset dk_t_idle0
    cmp     byte ptr [dk_kind], 0
    je      1f
    mov     si, offset dk_t_idle1
1:  mov     word ptr [dk_tag], si
    mov     ax, 0xFFFF
    call    row_mark
    cli
    call    dk_sreset
    call    nx_t0set
    mov     eax, T_100MS * 3
    call    dl_start
2:  call    dk_work
    call    dl_check
    jnc     2b
    sti
    mov     si, offset k_X
    call    row_start
    mov     si, word ptr [dk_tag]
    call    out_s
    call    dk_spr
    call    out_nl
    mov     si, offset dk_rd_stall0
    cmp     byte ptr [dk_kind], 0
    je      3f
    mov     si, offset dk_rd_stall1
3:  push    si
    mov     si, word ptr [si]
    mov     ax, 0x0092
    call    row_mark
    pop     si
    call    dk_sreset
    mov     word ptr [nx_hook], offset dk_hook
    call    nx_fdrun
    mov     word ptr [nx_hook], 0
    mov     si, offset k_X
    call    row_start
    mov     si, word ptr [nx_row]
    mov     si, word ptr [si]
    call    out_s
    call    dk_spr
    call    nx_fdtail
    jmp     out_nl
dk_hook:
    cmp     dword ptr [dk_n], 0
    jne     dk_work
    push    dx
    call    nx_dmard
    mov     word ptr [dk_cl], dx
    pop     dx
    push    eax
    call    artic_read
    mov     dword ptr [dk_tl], eax
    pop     eax
    jmp     dk_work

/* dk_wrap: AL = 0x29 mode field m, AH = boundary k (1, 2). */
dk_wrap:
    mov     word ptr [dk_mk], ax
    mov     si, offset dk_t_wrap
    mov     ax, 0x0029
    call    row_mark
    mov     al, byte ptr [dk_mk]
    shl     al, 2
    or      al, 0x02
    out     0x29, al
    out     0x5F, al
    mov     byte ptr [dk_29w], 1
    movzx   ebx, byte ptr [dk_mk+1]
    shl     ebx, 16
    add     ebx, dword ptr [dk_p0]
    mov     dword ptr [dk_b], ebx
    sub     ebx, 0x200
    mov     cx, 0x400
    mov     al, 0xA5
    call    dk_fill
    mov     ebx, dword ptr [dk_b]
    sub     ebx, 0x10000
    mov     cx, 0x200
    call    dk_fill
    mov     ebx, dword ptr [dk_b]
    sub     ebx, 0x200
    mov     dword ptr [nx_abs], ebx
    mov     si, offset dk_rd_wrap
    call    nx_fdrun
    in      al, 0x23
    mov     byte ptr [dk_p23], al
    in      al, 0x11
    mov     byte ptr [dk_s11], al
    mov     si, offset k_X
    call    row_start
    PS      "WRAP m="
    movzx   eax, byte ptr [dk_mk]
    call    out_d
    PS      " k="
    movzx   eax, byte ptr [dk_mk+1]
    call    out_d
    PS      " bank="
    mov     eax, dword ptr [dk_b]
    shr     eax, 16
    dec     ax
    call    out_x2
    mov     ebx, dword ptr [dk_b]
    sub     ebx, 0x200
    mov     esi, dword ptr [dk_p0]
    add     esi, DK_REF
    mov     cx, 0x200
    call    dk_cmp
    mov     si, offset dk_k_a
    call    out_kd
    mov     ebx, dword ptr [dk_b]
    mov     esi, dword ptr [dk_p0]
    add     esi, DK_REF + 0x200
    call    dk_cmp
    mov     si, offset dk_k_c
    call    out_kd
    mov     ebx, dword ptr [dk_b]
    sub     ebx, 0x10000
    mov     esi, dword ptr [dk_p0]
    add     esi, DK_REF + 0x200
    call    dk_cmp
    mov     si, offset dk_k_w
    call    out_kd
    mov     si, offset dk_k_adr
    mov     ax, word ptr [nx_dadr]
    call    nx_kx4
    mov     si, offset dk_k_p23
    mov     al, byte ptr [dk_p23]
    call    nx_kx2
    mov     si, offset dk_k_s11
    mov     al, byte ptr [dk_s11]
    call    nx_kx2
    call    nx_fdtail
    jmp     out_nl

/* ======================================================================== /DMAK */
sec_dmak:
    mov     si, offset nm_dmak
    mov     eax, WD_60S
    mov     bx, offset dmak_exit
    call    sec_begin
    mov     byte ptr [dk_29w], 0
    mov     byte ptr [dk_6aw], 0
    mov     word ptr [nx_hook], 0
    call    nx_fdopen
    jc      dk_skip
    call    nx_marker
    jc      dk_skip
    mov     eax, dword ptr [fd_phys]
    mov     dword ptr [dk_p0], eax
    add     eax, 0x10000
    shr     eax, 4
    mov     word ptr [dk_p1seg], ax
    mov     si, offset dk_t_ports
    mov     ax, 0xFFFF
    call    row_mark
    mov     si, offset k_X
    call    row_start
    PS      "PORTS"
    mov     si, offset dk_plist
1:  lodsw
    test    ax, ax
    jz      2f
    mov     dx, ax
    call    dk_pport
    jmp     1b
2:  call    out_nl
    mov     si, offset dk_rd_ref
    call    nx_fdrow
    mov     si, offset dk_t_bank
    mov     ax, 0x0023
    call    row_mark
    mov     si, offset k_X
    call    row_start
    PS      "BANK23"
    mov     al, 0x06
    out     0x15, al
    mov     al, 0x5A
    out     0x23, al
    out     0x5F, al
    in      al, 0x23
    mov     si, offset dk_k_w5a
    call    nx_kx2
    mov     al, 0xFF
    out     0x23, al
    out     0x5F, al
    in      al, 0x23
    mov     si, offset dk_k_wff
    call    nx_kx2
    call    out_nl
    call    nx_wdre
    xor     bx, bx
3:  mov     ax, word ptr [dk_wlist + bx]
    test    ax, ax
    jz      4f
    cmp     ah, 2
    jne     31f
    movzx   eax, word ptr [buf_seg]
    movzx   ecx, word ptr [buf_paras]
    add     eax, ecx
    shl     eax, 4
    mov     ecx, dword ptr [dk_p0]
    add     ecx, 0x30000
    cmp     ecx, eax
    ja      32f
    mov     ax, word ptr [dk_wlist + bx]
31: push    bx
    call    dk_wrap
    pop     bx
32: add     bx, 2
    jmp     3b
4:  mov     al, 0x06                    /* xe10z.s D29: the firmware's channel-2 write */
    out     0x29, al
    out     0x5F, al
    call    nx_wdre
    mov     si, offset dk_t_e4
    mov     ax, 0x006A
    call    row_mark
    mov     al, 0x04
    call    query9a0
    mov     byte ptr [dk_q04], al
    test    al, 1
    jz      5f
    mov     al, 0x00
    out     0x6A, al
    mov     byte ptr [dk_6aw], 1
5:  mov     si, offset k_X
    call    row_start
    PS      "E0004 q04="
    mov     al, byte ptr [dk_q04]
    call    out_x2
    mov     si, offset dk_k_pre
    call    dk_view
    mov     dword ptr [nx_abs], 0xE0004
    mov     si, offset dk_rd_e4
    call    nx_fdrun
    wbinvd
    mov     si, offset dk_k_post
    call    dk_view
    call    nx_fdtail
    call    out_nl
    cmp     byte ptr [dk_6aw], 0
    je      6f
    mov     byte ptr [dk_6aw], 0
    mov     al, 0x01
    out     0x6A, al
6:
    call    nx_wdre
    mov     al, 0
    call    dk_stall
    call    nx_wdre
    mov     al, 1
    call    dk_stall
    jmp     dmak_exit
dk_skip:
    mov     si, word ptr [nx_why]
    call    skip_line
dmak_exit:
    call    sec_disarm
    mov     word ptr [nx_hook], 0
    cmp     byte ptr [dk_6aw], 0
    je      1f
    mov     byte ptr [dk_6aw], 0
    mov     al, 0x01
    out     0x6A, al
1:  cmp     byte ptr [dk_29w], 0
    je      2f
    mov     byte ptr [dk_29w], 0
    mov     al, 0x06
    out     0x29, al
    mov     si, offset dk_n_29
    mov     eax, 0x06
    call    rs_default
2:  call    nx_fdclose
    call    sec_end
    ret

dk_plist:   .word 0x0029, 0x0021, 0x0023, 0x0025, 0x0027, 0x0E05, 0x0E07, 0x0E09, 0x0E0B, 0x0011, 0
dk_wlist:   .word 0x0100, 0x0101, 0x0102, 0x0103, 0x0200, 0x0201, 0
dk_rd_ref:  NXROW dk_t_ref, 0x46, 0, 0, 1, 3, 1, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, DK_REF
dk_rd_wrap: NXROW dk_t_wrap, 0x46, 0, 0, 1, 3, 1, 0x35, 0, NXF_DIN | NXF_ABS, 0, 1024, 0
dk_rd_e4:   NXROW dk_t_e4, 0x46, 0, 0, 1, 3, 1, 0x35, 0, NXF_DIN | NXF_ABS, 0, 4, 0
dk_rd_stall0: NXROW dk_t_dma0, 0x46, 0, 0, 1, 3, 8, 0x35, 0, NXF_DIN, 0, 8192, 0
dk_rd_stall1: NXROW dk_t_dma1, 0x46, 0, 0, 1, 3, 8, 0x35, 0, NXF_DIN, 0, 8192, 0
dk_t_ports: .asciz "PORTS"
dk_t_ref:   .asciz "REF"
dk_t_bank:  .asciz "BANK23"
dk_t_wrap:  .asciz "WRAP"
dk_t_e4:    .asciz "E0004"
dk_t_idle0: .asciz "STALL_IDLE_L0"
dk_t_idle1: .asciz "STALL_IDLE_L1"
dk_t_dma0:  .asciz "STALL_DMA_L0"
dk_t_dma1:  .asciz "STALL_DMA_L1"
dk_k_w5a:   .asciz "w5A"
dk_k_wff:   .asciz "wFF"
dk_k_a:     .asciz "a_ok"
dk_k_c:     .asciz "carry_ok"
dk_k_w:     .asciz "wrap_ok"
dk_k_adr:   .asciz "adr"
dk_k_p23:   .asciz "p23"
dk_k_s11:   .asciz "st11"
dk_k_pre:   .asciz "pre"
dk_k_post:  .asciz "post"
dk_k_itm:   .asciz "it_mv"
dk_k_tkm:   .asciz "tk_mv"
dk_k_its:   .asciz "it_st"
dk_k_tks:   .asciz "tk_st"
dk_n_29:    .asciz "P29_CH2"

    VARS
    .p2align 2
dk_p0:      .long 0
dk_b:       .long 0
dk_n:       .long 0
dk_ita:     .long 0
dk_tka:     .long 0
dk_itg:     .long 0
dk_tkg:     .long 0
dk_tf:      .long 0
dk_ttc:     .long 0
dk_tl:      .long 0
dk_mk:      .word 0
dk_cl:      .word 0
dk_ptr:     .word 0
dk_tag:     .word 0
dk_p1seg:   .word 0
dk_kind:    .byte 0
dk_29w:     .byte 0
dk_6aw:     .byte 0
dk_q04:     .byte 0
dk_p23:     .byte 0
dk_s11:     .byte 0
    ENDVARS
