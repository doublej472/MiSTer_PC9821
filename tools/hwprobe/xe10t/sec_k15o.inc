/* sec_k15o.inc - XE15O.COM (l_o_tab.inc with K15): kit 15's graphics-GDC rows beside /VECTI
 * (sec_k15v.inc). Each section its own keyword; the frame is kit 14's (sec_k14g.inc kg_enter and
 * kg_exit: 640x400, GVRAM pages saved and copied back), and every INT 18h of the put-back is guarded
 * (sec_k15g.inc).
 *
 * /GGRCG2 (closed item gdc-draw-through-egc, "Xe10 test (kit 15)"): /GGRCG's rows (kg_grow:
 *   tile B=33 R=55 G=0F E=F0, a FIGD line at y=100 or a WDAT at y=102, the four words of each plane
 *   dumped), with kit 15's byte [bx+7]: bits 1:0 the prefill (0 A55A, 1 0000, 2 FFFF), bit 3 a CPU
 *   word read through the EGC (EGC on) of A800:1F00, which holds 1234 on every plane, just before
 *   the line, bits 5:4 the line's length (0 64 dots, 1 2, 2 16, 3 17).
 *   Kit 14's L_EGC changed only each word's last dot (docs/probes/KIT14-XE10-GGRCG.TXT, L_EGC
 *   R=A45A): rows L_EGC, L_EGC_P0, L_EGC_PF (prefill 0000, FFFF: is the rest of the word the
 *   prefill or a constant), L_EGC_RD (the read loads the EGC's source latch: does 1234 appear),
 *   L_EGC_2, L_EGC_16, L_EGC_17 (where the dot-per-word rule starts and ends); then the CLEAR
 *   rows kit 14 did not draw: L_80_CLR, L_85_CLR (TDW), W_C0_CLR, W_80_CLR, W_C0_COMP (WDAT),
 *   with L_C0_CLR and W_C0 again as controls.
 *   References: NP2kai io/gdc_pset.c withegc writes each dot through egc_writeword (all 16 dots
 *   of the line paint); MAME routes the GDC's writes through upd7220_grcg_w (nec/pc9801_v.cpp)
 *   and has no EGC path for them.
 *
 * /CSRWG2 (closed item gdc-csrw-wg, "Xe10 test (kit 15, unattended)"): /CSRWG's gr_row frame
 *   (CSRR and the first and last 8 bytes of every plane on pages 0 and 1), CSRW EAD 0 with WG set
 *   (byte 2 bit 3) and dAD d:
 *     G1_<d>_D2 / G1_<d>_D6   a one-dot FIGD (FIGS 02 / 06, DC 0) for d = 0 1 7 8 15
 *     L1_4_D2 / L1_4_D6       a 3-dot FIGD line (FIGS 0A / 0E, DC 2, D -2, D2 -4) at dAD 4
 *     M1_D2 / M1_D6           MASK 00F0 (4A F0 00) after the CSRW (dAD 0), then the one dot
 *     ML1_D2 / ML1_D6         the same with the 3-dot line
 *     G0_0_D6 / G0_15_D2      WG clear: kit 14's matching controls
 *   Kit 14: with WG set the dot landed on mask bit 0 whatever dAD said
 *   (docs/probes/KIT14-XE10-CSRWG.TXT W1_00_D2_F). Neither NP2kai (io/gdc.c:331-335) nor MAME
 *   (upd7220.cpp:1372) keeps WG for figures.
 */
tc_ggrcg2:  .asciz "0xA2/0xA0(TEXTW CSRW MASK FIGS FIGD WDAT) 0x7C=C0/80/85 0x7E(33 55 0F F0) 0x6A=01/07/05/04/06 0x4A0-0x4AE(written only; defaults after) GVRAM(saved, restored) INT18h AH=42/40/41"
nm_ggrcg2:  .asciz "GGRCG2"
tc_csrwg2:  .asciz "0xA2/0xA0(CSRW TEXTW FIGS FIGD MASK CSRR) 0x6A=01/00 GVRAM(saved, restored) INT18h AH=42/40/41"
nm_csrwg2:  .asciz "CSRWG2"

/* ================================================================ /GGRCG2 */
k6_tl0:     .asciz "L_EGC"
k6_tl1:     .asciz "L_EGC_P0"
k6_tl2:     .asciz "L_EGC_PF"
k6_tl3:     .asciz "L_EGC_RD"
k6_tl4:     .asciz "L_EGC_2"
k6_tl5:     .asciz "L_EGC_16"
k6_tl6:     .asciz "L_EGC_17"
k6_tl7:     .asciz "L_80_CLR"
k6_tl8:     .asciz "L_85_CLR"
k6_tl9:     .asciz "L_C0_CLR"
k6_tw0:     .asciz "W_C0_CLR"
k6_tw1:     .asciz "W_80_CLR"
k6_tw2:     .asciz "W_C0_COMP"
k6_tw3:     .asciz "W_C0"
/* kg_grows' layout: tag, 0x7C, ROP, kind, EGC, delay, kit 15's byte */
k6_grows:
    .word k6_tl0
    .byte 0x80, 0x20, 0, 1, 0, 0x00
    .word k6_tl1
    .byte 0x80, 0x20, 0, 1, 0, 0x01
    .word k6_tl2
    .byte 0x80, 0x20, 0, 1, 0, 0x02
    .word k6_tl3
    .byte 0x80, 0x20, 0, 1, 0, 0x08
    .word k6_tl4
    .byte 0x80, 0x20, 0, 1, 0, 0x10
    .word k6_tl5
    .byte 0x80, 0x20, 0, 1, 0, 0x20
    .word k6_tl6
    .byte 0x80, 0x20, 0, 1, 0, 0x30
    .word k6_tl7
    .byte 0x80, 0x22, 0, 0, 0, 0
    .word k6_tl8
    .byte 0x85, 0x22, 0, 0, 0, 0
    .word k6_tl9
    .byte 0xC0, 0x22, 0, 0, 0, 0
    .word k6_tw0
    .byte 0xC0, 0x22, 1, 0, 0, 0
    .word k6_tw1
    .byte 0x80, 0x22, 1, 0, 0, 0
    .word k6_tw2
    .byte 0xC0, 0x21, 1, 0, 0, 0
    .word k6_tw3
    .byte 0xC0, 0x20, 1, 0, 0, 0
    .word 0
k6_fills:   .word 0xA55A, 0x0000, 0xFFFF, 0xA55A
/* FIGS for a DIR 2 line of n dots: DC n-1, D -(n-1), D2 -2(n-1), D1 0, DM 3FFF */
k6_lf2:     .byte 12, 0x4C, 0x0A, 0x01, 0x00, 0xFF, 0x3F, 0xFE, 0x3F, 0x00, 0x00, 0xFF, 0x3F
k6_lf16:    .byte 12, 0x4C, 0x0A, 0x0F, 0x00, 0xF1, 0x3F, 0xE2, 0x3F, 0x00, 0x00, 0xFF, 0x3F
k6_lf17:    .byte 12, 0x4C, 0x0A, 0x10, 0x00, 0xF0, 0x3F, 0xE0, 0x3F, 0x00, 0x00, 0xFF, 0x3F
k6_lfs:     .word kg_lfigs, k6_lf2, k6_lf16, k6_lf17

/* k6_pre: (kg_grow, BX = the row) AX = the prefill; with bit 3, A800:1F00 of every plane <- 1234 */
k6_pre:
    push    bx
    movzx   bx, byte ptr [bx+7]
    test    bl, 0x08
    jz      1f
    pusha
    push    es
    xor     bx, bx
2:  mov     es, word ptr [gs_segs + bx]
    mov     word ptr es:[0x1F00], 0x1234
    add     bx, 2
    cmp     bx, 8
    jb      2b
    pop     es
    popa
1:  and     bx, 3
    shl     bx, 1
    mov     ax, word ptr [k6_fills + bx]
    pop     bx
    ret

/* k6_rd: (kg_grow, the EGC just set on) with bit 3, one word read of A800:1F00 through the EGC */
k6_rd:
    test    byte ptr [bx+7], 0x08
    jz      1f
    push    es
    push    ax
    mov     ax, 0xA800
    mov     es, ax
    mov     ax, word ptr es:[0x1F00]
    pop     ax
    pop     es
1:  ret

/* k6_figs: (kg_grow) SI = the line's FIGS stream for the length in bits 5:4 */
k6_figs:
    push    bx
    movzx   bx, byte ptr [bx+7]
    shr     bx, 3
    and     bx, 6
    mov     si, word ptr [k6_lfs + bx]
    pop     bx
    ret

sec_ggrcg2:
    mov     si, offset nm_ggrcg2
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    kg_enter
    jc      kg_exit
    mov     bx, offset k6_grows
1:  cmp     word ptr [bx], 0
    je      kg_exit
    call    kg_grow
    call    vc_rearm
    add     bx, 8
    jmp     1b

/* ================================================================ /CSRWG2 */
    .macro K6_LINE dir
    .byte 1, 0x4C, 2, 0x08 | \dir, 2, 0x02, 2, 0x00, 2, 0xFE, 2, 0x3F, 2, 0xFC, 2, 0x3F
    .byte 2, 0x00, 2, 0x00, 2, 0xFF, 2, 0x3F, 1, 0x6C, 3, 0
    .endm
    .macro K6_M00F0
    .byte 1, 0x4A, 2, 0xF0, 2, 0x00
    .endm
    .macro K6R tag, p3, dir, kind
    .pushsection .text, 1
901: .asciz "\tag"
902: KC_HEAD 0x00, 0x00, \p3
    .if \kind == 1
    K6_LINE \dir
    .elseif \kind == 2
    K6_M00F0
    KC_DOT  \dir
    .elseif \kind == 3
    K6_M00F0
    K6_LINE \dir
    .else
    KC_DOT  \dir
    .endif
    .byte 0, 0
    .popsection
    .word 901b, 902b, kc_none, 3
    .endm
k6_crows:
    .irp d, 0, 1, 7, 8, 15
    K6R "G1_\d\()_D2", (\d << 4) | 0x08, 0x02, 0
    K6R "G1_\d\()_D6", (\d << 4) | 0x08, 0x06, 0
    .endr
    K6R "L1_4_D2", 0x48, 0x02, 1
    K6R "L1_4_D6", 0x48, 0x06, 1
    K6R "M1_D2", 0x08, 0x02, 2
    K6R "M1_D6", 0x08, 0x06, 2
    K6R "ML1_D2", 0x08, 0x02, 3
    K6R "ML1_D6", 0x08, 0x06, 3
    K6R "G0_0_D6", 0x00, 0x06, 0
    K6R "G0_15_D2", 0xF0, 0x02, 0
    .word 0

sec_csrwg2:
    mov     si, offset nm_csrwg2
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    kg_enter
    jc      kg_exit
    mov     bx, offset gr_ctl
    call    gr_row
    mov     bx, offset k6_crows
1:  cmp     word ptr [bx], 0
    je      kg_exit
    call    gr_row
    call    vc_rearm
    add     bx, 8
    jmp     1b
