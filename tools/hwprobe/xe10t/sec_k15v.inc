/* sec_k15v.inc - XE15O.COM (l_o_tab.inc with K15): kit 15's /VECTI, the bounded isolate of kit 14's
 * /VECTE (todo/video/gdc-figd-gc-endless.md). Not in /ALL.
 *
 * Kit 14 step 29 (docs/probes/KIT14-XE10-VECTE.TXT): FIGD with FIGS P1 = 10, DC 31, D 3FE1 kept
 * DRAWING set for every later row (st=0C/08) and its dots ran on along DIR 0 for at least 8192 dots;
 * the machine then stopped in the put-back's INT 18h, whose graphics-GDC helpers wait for FIFO
 * room, FIFO EMPTY and DRAWING clear with no bound (the Xe10 BIOS, F000:792B, :7CDF, :7CD8).
 *
 * Every row: planes B, R and G cleared, TEXTW F0 CC AA 0F 33 55 FF 81 (PRAM 8-15, a different
 * byte per GC line), CSRW 14 72 00 (plane B, y=320, x=320, dAD 0), FIGS P1 DC D D2 D1 DM, the
 * FIFO drained, then the figure command (6C FIGD or 68 GCHRD). 0xA0 is polled until (st & 0C)
 * = 04 for 256 reads in a row (one idle read can fall inside a running GCHRD,
 * todo/video/gdc-figure-start.md) or the row's bound (ARTIC time) runs out; at the bound RESET 00
 * with the SYNC bytes and 0D, as /GRST's R00_FIGD (KIT14-XE10-GRST.TXT: s1=04, the draw ended),
 * then CSRR. Interrupts stay enabled; every wait is bounded. A GDC not idle after the RESET ends
 * the section with no further GDC write and no INT 18h (kz_exit).
 *   X VECTI <tag> s0= (status after the figure command) rst= (1: the bound ran out) ae= (ARTIC
 *   ticks from the command to the end or to the RESET) p0= p1= (PIT at the command and at the
 *   end, raw) np= (polls) s1= (status after) to= (bounded waits that ran out) csrr= dB= wB= dR= wR=
 *   dG= wG= (dots and nonzero words per plane, whole 32 KiB)
 *   X VECTI <tag> D0 ... the nonzero words of 16 words x 64 lines from y=300 (x=192), at most 48;
 *   more= the rest.
 * Rows (DIR 0; K = kit 14's DC 31 D 3FE1 D2 3FC2 D1 0 DM 3FFF):
 *   L08        6C P1 08, K, 20 ms: the control, a 32-dot line (the core and MAME draw it).
 *   T10_S      6C P1 10, DC 3 D 7 D2 7, 50 ms: does a short GC-by-FIGD end, and its shape.
 *   T10_DC0    6C P1 10, DC 0 D 15 D2 15, 50 ms.
 *   T10_D0     6C P1 10, DC 0 D 0 D2 0, 50 ms.
 *   G68_S      68 P1 10, DC 3 D 7 D2 7, 50 ms: the same through GCHRD (MAME draw_char).
 *   T10_K10 / T10_K100 / T10_K2S  6C P1 10, K, RESET at 10, 100, 2000 ms: the run's rate from the
 *              CSRR end address, and whether it ends within 2 s (a 32 x 16354-dot area at the
 *              GDCTIME 1401 ns a dot takes 0.73 s).
 *   T18_K / T28_K / T38_K  6C P1 18, 28, 38, K, 100 ms: kit 14's rows 2-4, which never ran.
 *   G68_K      68 P1 10, K, 2000 ms.
 * References: NP2kai draws P1 10 under FIGD as one patterned run of min(D, 768) dots
 * (io/gdc_sub.c:319-323 "if (sx >= 768)") and then the other set types (io/gdc.c:211-225); MAME
 * draws figure types 0, 1, 4 and 8 only under FIGD (upd7220.cpp:1509-1520) and a GC area under
 * GCHRD (draw_char, :966-995).
 */
tc_vecti:   .asciz "0xA2/0xA0(TEXTW CSRW FIGS FIGD/GCHRD, RESET 00 + SYNC + 0D at a bound, CSRR) GVRAM(saved, restored) INT18h AH=31/42/40/41(only with the GDC idle)/30"
nm_vecti:   .asciz "VECTI"
n_ktgdc:    .asciz "GDC_IDLE"
    .equ KZ_RUN, 256
kz_tw:      .byte 0xF0, 0xCC, 0xAA, 0x0F, 0x33, 0x55, 0xFF, 0x81
kz_segs:    .word 0xA800, 0xB000, 0xB800
kz_pn:      .ascii "BRG"
kz_d:       .word 0xA800, 0x5DD8, 16, 64

    .macro KT tag, cmd, p1, dc, d, d2, d1, dm, ms
    .word \tag
    .byte \cmd, \p1
    .word \dc, \d, \d2, \d1, \dm, \ms
    .endm
kz_rows:
    KT kz_t0,  0x6C, 0x08, 31, 0x3FE1, 0x3FC2, 0, 0x3FFF, 20
    KT kz_t1,  0x6C, 0x10, 3, 7, 7, 0, 0, 50
    KT kz_t2,  0x6C, 0x10, 0, 15, 15, 0, 0, 50
    KT kz_t3,  0x6C, 0x10, 0, 0, 0, 0, 0, 50
    KT kz_t4,  0x68, 0x10, 3, 7, 7, 0, 0, 50
    KT kz_t5,  0x6C, 0x10, 31, 0x3FE1, 0x3FC2, 0, 0x3FFF, 10
    KT kz_t6,  0x6C, 0x10, 31, 0x3FE1, 0x3FC2, 0, 0x3FFF, 100
    KT kz_t7,  0x6C, 0x10, 31, 0x3FE1, 0x3FC2, 0, 0x3FFF, 2000
    KT kz_t8,  0x6C, 0x18, 31, 0x3FE1, 0x3FC2, 0, 0x3FFF, 100
    KT kz_t9,  0x6C, 0x28, 31, 0x3FE1, 0x3FC2, 0, 0x3FFF, 100
    KT kz_t10, 0x6C, 0x38, 31, 0x3FE1, 0x3FC2, 0, 0x3FFF, 100
    KT kz_t11, 0x68, 0x10, 31, 0x3FE1, 0x3FC2, 0, 0x3FFF, 2000
    .word 0
kz_t0:      .asciz "L08"
kz_t1:      .asciz "T10_S"
kz_t2:      .asciz "T10_DC0"
kz_t3:      .asciz "T10_D0"
kz_t4:      .asciz "G68_S"
kz_t5:      .asciz "T10_K10"
kz_t6:      .asciz "T10_K100"
kz_t7:      .asciz "T10_K2S"
kz_t8:      .asciz "T18_K"
kz_t9:      .asciz "T28_K"
kz_t10:     .asciz "T38_K"
kz_t11:     .asciz "G68_K"

/* kz_clr: planes B, R and G zeroed (the whole 32 KiB each) */
kz_clr:
    pusha
    push    es
    xor     bx, bx
1:  mov     es, word ptr [kz_segs + bx]
    xor     di, di
    mov     cx, 0x4000
    xor     ax, ax
    cld
    rep     stosw
    add     bx, 2
    cmp     bx, 6
    jb      1b
    pop     es
    popa
    ret

/* kz_dump: the nonzero words of kz_d's window, at most 48 printed, " more=" the rest */
kz_dump:
    pushad
    push    es
    mov     es, word ptr [kz_d]
    mov     di, word ptr [kz_d+2]
    mov     dx, word ptr [kz_d+6]
    xor     bp, bp
    mov     byte ptr [gr_k], 0
1:  push    di
    mov     cx, word ptr [kz_d+4]
2:  mov     ax, word ptr es:[di]
    test    ax, ax
    jz      5f
    inc     bp
    cmp     bp, 48
    ja      5f
    mov     ax, bp
    dec     ax
    push    dx
    xor     dx, dx
    mov     bx, 12
    div     bx
    test    dx, dx
    pop     dx
    jnz     4f
    cmp     bp, 1
    je      3f
    call    out_nl
3:  call    gr_dhead
4:  call    out_sp
    mov     ax, di
    call    out_x4
    mov     al, ':'
    call    out_c
    mov     ax, word ptr es:[di]
    call    out_x4
5:  add     di, 2
    loop    2b
    pop     di
    add     di, 80
    dec     dx
    jnz     1b
    test    bp, bp
    jnz     6f
    call    gr_dhead
6:  PS      " n="
    movzx   eax, bp
    call    out_d
    PS      " more="
    xor     eax, eax
    cmp     bp, 48
    jbe     7f
    lea     ax, [bp - 48]
7:  call    out_d
    call    out_nl
    pop     es
    popad
    ret

/* kz_pname: BX = 0/2/4 -> "B=", "R=" or "G=" */
kz_pname:
    push    ax
    push    bx
    shr     bx, 1
    mov     al, byte ptr [kz_pn + bx]
    call    out_c
    mov     al, '='
    call    out_c
    pop     bx
    pop     ax
    ret

/* kz_row: BX = a kz_rows entry */
kz_row:
    pushad
    mov     si, word ptr [bx]
    mov     word ptr [gr_tag], si
    mov     ax, 0x00A2
    call    row_mark
    call    kz_clr
    mov     dx, 0xA0
    mov     word ptr [vc_gto], 0
    call    kg_idle
    mov     al, 0x78
    call    vc_gcmd
    mov     si, offset kz_tw
    mov     cx, 8
1:  lodsb
    call    vc_gpar
    loop    1b
    mov     al, 0x49
    call    vc_gcmd
    mov     al, 0x14
    call    vc_gpar
    mov     al, 0x72
    call    vc_gpar
    mov     al, 0x00
    call    vc_gpar
    mov     al, 0x4C
    call    vc_gcmd
    mov     al, byte ptr [bx+3]
    call    vc_gpar
    lea     si, [bx+4]
    mov     cx, 10
2:  lodsb
    call    vc_gpar
    loop    2b
    call    kg_idle
    movzx   eax, word ptr [bx+14]
    imul    eax, eax, T_1MS
    mov     dword ptr [kz_lim], eax
    call    pit_read
    mov     word ptr [kz_p0], ax
    mov     word ptr [kz_p1], ax
    call    artic_read
    mov     dword ptr [kz_a0], eax
    mov     al, byte ptr [bx+2]
    call    vc_gcmd
    in      al, dx
    mov     byte ptr [kz_s0], al
    mov     byte ptr [kz_rst], 0
    xor     ecx, ecx
    xor     si, si                      /* consecutive idle reads */
3:  in      al, dx
    inc     ecx
    and     al, 0x0C
    cmp     al, 0x04
    jne     31f
    test    si, si
    jnz     32f
    call    pit_read                    /* the first idle read of a run: the end if the run holds */
    mov     word ptr [kz_p1], ax
    mov     eax, dword ptr [kz_a0]
    call    artic_since
    mov     dword ptr [kz_ae], eax
32: inc     si
    cmp     si, KZ_RUN
    jae     4f
    jmp     33f
31: xor     si, si
33: test    cl, 0x3F
    jnz     3b
    mov     eax, dword ptr [kz_a0]
    call    artic_since
    cmp     eax, dword ptr [kz_lim]
    jb      3b
    mov     byte ptr [kz_rst], 1
    mov     word ptr [kz_p1], 0xFFFF
    mov     dword ptr [kz_ae], eax
4:  mov     dword ptr [kz_np], ecx
    cmp     byte ptr [kz_rst], 0
    je      6f
    mov     byte ptr [vc_msw], 1        /* vc_mrest (kg_exit) puts the mode back by AH=30h */
    mov     al, 0x00
    call    ks_reset
    call    ks_on
6:  in      al, dx
    mov     byte ptr [kz_s1], al
    call    kz_stable
    jnc     7f
    mov     byte ptr [kz_stuck], 1
    mov     dword ptr [gr_c], 0xFFFFFFFF
    mov     byte ptr [gr_c+4], 0xFF
    jmp     71f
7:  call    kg_csrr
71:
    mov     si, word ptr [gr_tag]
    call    mk_x
    PS      " s0="
    mov     al, byte ptr [kz_s0]
    call    out_x2
    PS      " rst="
    movzx   eax, byte ptr [kz_rst]
    call    out_d
    PS      " ae="
    mov     eax, dword ptr [kz_ae]
    call    out_d
    PS      " p0="
    mov     ax, word ptr [kz_p0]
    call    out_x4
    PS      " p1="
    mov     ax, word ptr [kz_p1]
    call    out_x4
    PS      " np="
    mov     eax, dword ptr [kz_np]
    call    out_d
    PS      " s1="
    mov     al, byte ptr [kz_s1]
    call    out_x2
    PS      " to="
    movzx   eax, word ptr [vc_gto]
    call    out_d
    call    kg_pcsrr
    push    es
    xor     bx, bx
8:  mov     es, word ptr [kz_segs + bx]
    xor     di, di
    mov     cx, 0x4000
    call    kg_bits
    push    edx
    push    eax
    PS      " d"
    call    kz_pname
    pop     eax
    call    out_d
    PS      " w"
    call    kz_pname
    pop     eax
    call    out_d
    add     bx, 2
    cmp     bx, 6
    jb      8b
    pop     es
    call    out_nl
    call    kz_dump
    popad
    ret

/* kz_stable: DX = 0xA0: CF = 0 when (status & 0C) = 04 reads KZ_RUN times in a row within
 * 262144 polls (a single idle read can fall inside a running GCHRD, todo/video/gdc-figure-start.md) */
kz_stable:
    push    ax
    push    ecx
    push    si
    mov     ecx, 0x40000
    xor     si, si
1:  in      al, dx
    and     al, 0x0C
    cmp     al, 0x04
    je      2f
    xor     si, si
    jmp     3f
2:  inc     si
    cmp     si, KZ_RUN
    jae     4f
3:  dec     ecx
    jnz     1b
    pop     si
    pop     ecx
    pop     ax
    stc
    ret
4:  pop     si
    pop     ecx
    pop     ax
    clc
    ret

/* kz_exit: a GDC that is not stably idle gets RESET 00 once more; one that still is not gets no
 * further command and no INT 18h (the BIOS's helpers would wait for ever); otherwise kg_exit */
kz_exit:
    cmp     byte ptr [kz_stuck], 0
    jne     1f
    mov     dx, 0xA0
    call    kz_stable
    jnc     kg_exit
    mov     byte ptr [vc_msw], 1
    mov     al, 0x00
    call    ks_reset
    call    ks_on
    call    kz_stable
    jnc     kg_exit
    mov     byte ptr [kz_stuck], 1
1:  call    sec_disarm
    in      al, 0xA0
    movzx   edx, al
    mov     si, offset n_ktgdc
    mov     eax, 0x04
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    cmp     byte ptr [gr_sv], 0
    je      2f
    mov     byte ptr [gr_sv], 0
    call    vc_grcg0
    mov     al, 1
    call    gr_gv
2:  call    sec_end
    ret

sec_vecti:
    mov     si, offset nm_vecti
    mov     eax, WD_20S
    mov     bx, offset kz_exit
    call    sec_begin
    mov     byte ptr [kz_stuck], 0
    call    vc_msave
    call    kg_enter
    jc      kz_exit
    mov     dx, 0x09A8
    in      al, dx
    mov     byte ptr [ks_31], al
    mov     bx, offset kz_rows
1:  cmp     word ptr [bx], 0
    je      kz_exit
    call    kz_row
    call    vc_rearm
    cmp     byte ptr [kz_stuck], 0
    jne     kz_exit
    add     bx, 16
    jmp     1b

    VARS
    .p2align 2
kz_lim:     .long 0
kz_a0:      .long 0
kz_ae:      .long 0
kz_np:      .long 0
kz_p0:      .word 0
kz_p1:      .word 0
kz_s0:      .byte 0
kz_s1:      .byte 0
kz_rst:     .byte 0
kz_stuck:   .byte 0
    ENDVARS
