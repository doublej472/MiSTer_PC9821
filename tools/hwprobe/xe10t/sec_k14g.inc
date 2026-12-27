/* sec_k14g.inc - XE10O.COM (l_o_tab.inc): kit 14's graphics-GDC rows, each section its own keyword
 * so the unattended kit runs one per boot. Every section runs in 640x400 (INT 18h AH=42h CH=C0,
 * AH=40h), access page 0, with both GVRAM pages (planes B, R, G, E) saved to the 256 KiB buffer
 * and copied back after (/GDCRUN's gr_gv, sec_gdcrun.inc). No EGC-file (0x4A0-0x4AF) read.
 * Plane field of an EAD (bits 15:14): 0 E, 1 B, 2 R, 3 G (NP2kai io/gdc_sub.c gdcplaneseg).
 * The text GDC (0x60/0x62) is only read; /GRST's mode put-back (INT 18h AH=30h) reprograms it.
 *
 * /GGRCG (no todo item): the slave GDC drawing through the GRCG. 16 colours, tile
 *   B=33 R=55 G=0F E=F0, the dump words prefilled A55A on all four planes, plane field B. Rows:
 *   L_<m>   a 64-dot FIGD line (FIGS 0A, DC 63) at y=100, 0x7C = <m> (00 C0 C5 CA 80 85), ROP
 *           REPLACE; L_C0_COMP / _CLR / _SET the other ROPs under C0; L_EGC the line with the EGC
 *           on (6A 07, 05, 7C 80; 4A0 FFF0, 4A2 40FF, 4A4 1400, 4A6 0009, 4A8 FFFF, 4AC 0, 4AE 000F)
 *   W_<m>   a 4-word WDAT (data 3CC3, MASK FFFF) at y=102 under the same modes; W_EGC
 *   LW_T<t> a 64-word WDAT at y=104 under C0, 0x7C <- 80 <t> ARTIC ticks (1, 4, 16) after its
 *           last byte: per plane a checksum (k=, rol 1 then xor per word) and sw= the first word
 *           that differs from word 0 (64: none).
 *   X GGRCG <tag> st= ip= to= B= R= G= E= (4 words each, line row at 0x1F40, WDAT at 0x1FE0).
 *   References: NP2kai draws a figure's dots with the GRCG on into all four planes, whatever
 *   0x7C bits 3:0 (io/gdc_pset.c:51-79 withtdw/withrmw; TDW writes the whole tile word), and with
 *   no ROP (func[0] = _nop); its WDAT ignores the GRCG (io/gdc_sub.c gdcsub_write, plain plane);
 *   with the EGC on a dot goes through egc_writeword (io/gdc_pset.c withegc). MAME routes every
 *   GDC access through upd7220_grcg_w (mame nec/pc9801_v.cpp:623-668): a disabled plane is
 *   left, RMW writes the tile under the data bits, TDW the tile byte. So under C5/CA: NP2kai
 *   writes planes B and G (C5) or R and E (CA) too, MAME leaves them; W_<m>: NP2kai writes A55A's
 *   plane B word only, MAME the tile.
 *
 * /CSRWG (closed item gdc-csrw-wg): 16 colours, GRCG off. EADCTL_0FFFE (sec_gdcrun.inc's
 *   control) first, then pairs <tag>_F (the figure, CSRR) and <tag>_W (figure, then a 1-word
 *   WDAT C3 3C with MASK FFFF, CSRR) as /GDCRUN's rows (X GDCRUN-style st= to= ip= rto= csrr=,
 *   C<page><plane> lo= hi= the first and last 8 bytes of every plane on pages 0 and 1):
 *     W1_00_D2   CSRW 00 00 F8 (byte 2 bit 3 set, dAD 15, EAD 0), a one-dot FIGD in DIR 2
 *     W1_00_D6   CSRW 00 00 08 (dAD 0), DIR 6
 *     W0_7FFFF_D2 CSRW FF FF F7 (bit 3 clear, EAD 18:16 = 7, dAD 15), DIR 2: the walk carries
 *     W0_7FFFF_D6 CSRW FF FF 07, DIR 6
 *     W1_00_N / W0_00_N  CSRW 00 00 08 / 00 00 00, the WDAT alone (controls)
 *   References: NP2kai answers CSRR with CSRW bytes 0-1 and byte 2 & 3, dAD 0 (io/gdc.c:331-335)
 *   and never walks EAD on WDAT (io/gdc_sub.c gdcsub_write steps a copy, adrs & 0x7ffe); MAME's
 *   CSRW keeps EAD bits 17:16 only (upd7220.cpp:1372) and masks EAD to 18 bits. Neither keeps bit
 *   3. A CSRR byte 2 with bit 3 after the _D2 carry, and a WDAT that lands elsewhere with it set,
 *   is the WG/EAD 19 coupling the core models.
 *
 * /FIGST (todo/video/gdc-figure-start.md): GCH_POLL and LINE_POLL (/GDCRUN's gr_poll: 0xA0 polled
 *   1 ms from the command, every DRAWING change PIT-stamped) four times each; then the first dot
 *   placed by turning the GRCG off after n status polls (n = 0 4 16 64 256): GS_<n> on /GDCRUN's
 *   GCH_D0 stream (GCHRD, RMW tile FF FF FF 00, plain plane B), LS_<n> on a 128-dot FIGD line at
 *   y=200 (plane B, same tile). X FIGST <tag> n= dp= (PIT counts from the command to the 0x7C
 *   write) st= ip= r= (dots on plane R: drawn through the GRCG before the switch) b= (plane B dots).
 *   References: neither emulator times a figure (NP2kai draws at the command, io/gdc.c vectdraw;
 *   MAME at FIGD, upd7220.cpp:1509), so both predict every dot through the GRCG at n = 0 (r = b).
 *
 * /RDAT (todo/video/upd7220-dropped-commands.md test 1): 16 colours, GRCG off, ZOOM 00. The first
 *   and the last 1 KiB of every plane hold v(a) = (a & FF) ^ ((a >> 8) * 11) ^ (plane * 40),
 *   a = the byte offset, plane E 0, B 1, R 2, G 3. For EAD plane E and B at word 0x20, DIR 0-7,
 *   DC 0 1 2 5 6 7: FIGS (DIR, DC), then A0 (word), B0 (low byte) or B8 (high byte); bytes read
 *   while DATA READY (bit 0) sets within 4096 polls, at most 32. X RDAT P<p>D<d>C<dc><cmd> n= (bytes)
 *   b= (the bytes) s= (status at each byte) p= (polls) csrr= (CSRR after). TAIL_P<p>: A0 with DC 7,
 *   two bytes read, then CSRR (E0): the bytes that follow.
 *   References: MAME reads DC words from EAD along DIR, low then high byte (A0), low (B0) or high
 *   (B8), and sets DATA READY (upd7220.cpp:483-516 rdat, :1537-1545); NP2kai has no RDAT (io/gdc_cmd.tbl
 *   a0-bf: no data). A byte list that is v() along the walk confirms MAME.
 *
 * /GRST (test 2): 16 colours, GRCG off. After a RESET (00, 01, 09) the eight SYNC parameters are
 *   NP2kai's slave set for the scan rate 0x9A8 bit 0 reads (io/gdc.c:48 defsyncs24 or :52
 *   defsyncs31), then 0x0D (display on). Rows: R00_FIGD / R01_FIGD a 2048-dot FIGD line at y=300
 *   reset after 64 status polls: s1= (status straight after), tr= (DRAWING changes for 1 ms),
 *   ip= (idle polls), csrr=, d= (dots drawn), w= (words touched); R09_IDLE CSRW 23 41 00 and MASK
 *   F00F, 09, CSRR, then a bare WDAT C3 3C (no CSRW, no MASK) and the words at EAD 0 (E) and 4123
 *   (B); R00_FIGSQ CSRW 23 41 00, FIGS with three parameters queued, 00, then CSRW 40 41 00, MASK
 *   FFFF, FIGS 02 00 00, WDAT A5 5A: CSRR and B words 0280-028E; R00_NOMASK the same without
 *   MASK. The display blank after 00 and 09 needs eyes: not measured.
 *   References: MAME's RESET clears EAD and MASK, DRAWING, the FIFO and DMA, and for 00 and 01 the
 *   display enable (upd7220.cpp:1214-1235 "m_ead = 0", "m_mask = 0"), takes the SYNC bytes after
 *   it (:1241-1260); NP2kai treats 00 as a command with no parameters (io/gdc_cmd.tbl 00).
 *   Put back: INT 18h AH=30h with the as-found AH=31h answer, AH=0Ch (vc_mrest, sec_vcom.inc), then
 *   AH=41h/42h/40h as found (vc_grest).
 *
 * /VECTE (test 4): FIGD (VECTE, 6C) with FIGS P1 = 10, 18, 28, 38 (DIR 0), DC 31, D 3FE1,
 *   D2 3FC2, D1 0, DM 3FFF, TEXTW F0 x8, at y=320 x=320 on plane B; /GDCRUN-style row and the
 *   nonzero words of 16 words x 64 lines from y=300.
 *   References: NP2kai draws every set type in turn, T (0x10) as a patterned run (io/gdc.c:211-225
 *   vectdraw); MAME draws figure types 0, 1, 4 and 8 only (upd7220.cpp:1509-1520): P1 10, 18, 28,
 *   38 draw nothing there.
 *   Unsafe on the Xe10 (kit 14 step 29): P1 10 never ended, later rows filled the FIFO, and the
 *   put-back's INT 18h waited for ever. Kit 15 runs /VECTI (sec_k15v.inc) instead.
 * Test 3 (ZOOM's display zoom) needs photographs: not here.
 *
 * RESTORE (every section): the GRCG off and tile 0, the EGC off (6A 07 04 06) and its registers
 * to kit 13's defaults (/GGRCG), 8 colours if it was found so, ZOOM 00 MASK FFFF ROP 0 on the slave
 * GDC, access page 0, the graphics display as found, GVRAM pages 0-1 copied back.
 */
tc_ggrcg:   .asciz "0xA2/0xA0(TEXTW CSRW MASK FIGS FIGD WDAT) 0x7C=00/C0/C5/CA/80/85 0x7E(33 55 0F F0) 0x6A=01/07/05/04/06 0x4A0-0x4AE(written only; defaults after) GVRAM(saved, restored) INT18h AH=42/40/41"
nm_ggrcg:   .asciz "GGRCG"
tc_csrwg:   .asciz "0xA2/0xA0(CSRW TEXTW FIGS FIGD MASK WDAT CSRR) 0x6A=01/00 GVRAM(saved, restored) INT18h AH=42/40/41"
nm_csrwg:   .asciz "CSRWG"
tc_figst:   .asciz "0xA2/0xA0(the GCH_D0 stream, a FIGD line) 0x7C=C0/00 0x7E GVRAM(saved, restored) INT18h AH=42/40/41"
nm_figst:   .asciz "FIGST"
tc_rdat:    .asciz "0xA2/0xA0(ZOOM CSRW FIGS RDAT A0/B0/B8 CSRR) 0x6A=01/00 GVRAM(saved, restored) INT18h AH=42/40/41"
nm_rdat:    .asciz "RDAT"
tc_grst:    .asciz "0xA2/0xA0(RESET 00/01/09 + SYNC, 0D, CSRW MASK FIGS FIGD WDAT CSRR) 0x6A=01/00 GVRAM(saved, restored) INT18h AH=30/0C/42/40/41"
nm_grst:    .asciz "GRST"
tc_vecte:   .asciz "0xA2/0xA0(TEXTW CSRW FIGS 10/18/28/38 FIGD CSRR) GVRAM(saved, restored) INT18h AH=42/40/41"
nm_vecte:   .asciz "VECTE"
n_kgegc:    .asciz "EGC_OFF_REGS"
kg_eregs:   .word 0xFFF0, 0x00FF, 0x3100, 0x0009, 0xFFFF, 0x0000, 0x000F
kg_eon:     .word 0xFFF0, 0x40FF, 0x1400, 0x0009, 0xFFFF, 0x0000, 0x000F
kg_eports:  .word 0x04A0, 0x04A2, 0x04A4, 0x04A6, 0x04A8, 0x04AC, 0x04AE
kg_tiles:   .byte 0x33, 0x55, 0x0F, 0xF0

/* ================================================================ common frame */
/* kg_enter: the /GDCRUN set-up: CF = 1 (SKIP printed) without the 256 KiB buffer */
kg_enter:
    mov     byte ptr [gr_sv], 0
    mov     byte ptr [gr_m16], 0
    mov     byte ptr [vc_gdisp], 0
    mov     byte ptr [kg_egc], 0
    cmp     word ptr [buf_paras], 0x4000
    jae     1f
    mov     si, offset rs_grbuf
    call    skip_line
    stc
    ret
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
    clc
    ret

/* kg_exit: every section's exit (normal or watchdog: SP is the section's own) */
kg_exit:
    call    sec_disarm
    cmp     byte ptr [gr_sv], 0
    je      3f
    mov     byte ptr [gr_sv], 0
    cmp     byte ptr [kg_egc], 0
    je      1f
    mov     byte ptr [kg_egc], 0
    call    kg_eoff
    mov     si, offset kg_eregs
    call    kg_eset
    mov     si, offset n_kgegc
    xor     eax, eax
    call    rs_default
1:  call    gr_m8
    call    vc_grcg0
    mov     dx, 0xA0
    call    gm_drain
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
    call    vc_mrest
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

kg_16:                                  /* 16 colours (plane E at 0xE0000), as gr_row */
    push    ax
    mov     al, 0x01
    out     0x6A, al
    test    byte ptr [gr_q04], 0x01
    jnz     1f
    mov     byte ptr [gr_m16], 1
1:  pop     ax
    ret

kg_eoff:                                /* EGC off, GRCG off (sec_k13.inc ke_off) */
    push    ax
    mov     al, 0
    out     0x7C, al
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x04
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    pop     ax
    ret

kg_eset:                                /* SI = 7 words -> 4A0..4AE (not 4AA) under 6A <- 07 */
    pusha
    mov     al, 0x07
    out     0x6A, al
    mov     di, offset kg_eports
    mov     cx, 7
1:  mov     dx, word ptr [di]
    lodsw
    out     dx, ax
    add     di, 2
    loop    1b
    mov     al, 0x06
    out     0x6A, al
    popa
    ret

/* kg_fill: DI = byte offset, CX = words, AX = value -> all four planes, page 0 */
kg_fill:
    pusha
    push    es
    mov     bx, 0
1:  mov     es, word ptr [gs_segs + bx]
    push    di
    push    cx
    cld
    rep     stosw
    pop     cx
    pop     di
    add     bx, 2
    cmp     bx, 8
    jb      1b
    pop     es
    popa
    ret

kg_pnames:  .ascii "BRGE"
/* kg_dump: DI = byte offset, CX = words -> " B=w.w.. R=.. G=.. E=.." */
kg_dump:
    pusha
    push    es
    xor     bx, bx
1:  call    out_sp
    mov     al, byte ptr [kg_pnames + bx]
    call    out_c
    mov     al, '='
    call    out_c
    push    bx
    shl     bx, 1
    mov     es, word ptr [gs_segs + bx]
    pop     bx
    push    di
    push    cx
2:  mov     ax, word ptr es:[di]
    call    out_x4
    add     di, 2
    dec     cx
    jz      3f
    mov     al, '.'
    call    out_c
    jmp     2b
3:  pop     cx
    pop     di
    inc     bx
    cmp     bx, 4
    jb      1b
    pop     es
    popa
    ret

/* kg_sum: DI = byte offset, CX = words -> " B=kkkk/ss .." (checksum: rol 1 then xor per word;
 * the index of the first word that differs from word 0, CX when none) */
kg_sum:
    pusha
    push    es
    xor     bx, bx
1:  call    out_sp
    mov     al, byte ptr [kg_pnames + bx]
    call    out_c
    mov     al, '='
    call    out_c
    push    bx
    shl     bx, 1
    mov     es, word ptr [gs_segs + bx]
    pop     bx
    push    di
    xor     dx, dx
    xor     si, si
    mov     word ptr [kg_sw], cx
    mov     bp, word ptr es:[di]
2:  rol     dx, 1
    mov     ax, word ptr es:[di]
    xor     dx, ax
    cmp     ax, bp
    je      21f
    cmp     word ptr [kg_sw], cx
    jne     21f
    mov     word ptr [kg_sw], si
21: add     di, 2
    inc     si
    cmp     si, cx
    jb      2b
    mov     ax, dx
    call    out_x4
    mov     al, '/'
    call    out_c
    movzx   eax, word ptr [kg_sw]
    call    out_d
    pop     di
    inc     bx
    cmp     bx, 4
    jb      1b
    pop     es
    popa
    ret

/* kg_bits: ES:DI, CX words -> EAX = set bits, EDX = nonzero words */
kg_bits:
    push    bx
    push    cx
    push    di
    xor     eax, eax
    xor     edx, edx
1:  mov     bx, word ptr es:[di]
    test    bx, bx
    jz      3f
    inc     edx
2:  test    bx, bx
    jz      3f
    shr     bx, 1
    adc     eax, 0
    jmp     2b
3:  add     di, 2
    loop    1b
    pop     di
    pop     cx
    pop     bx
    ret

/* kg_csrr: DX = 0xA0: E0 and five bytes -> [gr_c] (FF where DATA READY never came) */
kg_csrr:
    push    ax
    push    di
    mov     dword ptr [gr_c], 0xFFFFFFFF
    mov     byte ptr [gr_c+4], 0xFF
    call    kg_idle
    mov     al, 0xE0
    call    vc_gcmd
    xor     di, di
1:  call    gm_rd
    mov     byte ptr [gr_c + di], al
    inc     di
    cmp     di, 5
    jb      1b
    pop     di
    pop     ax
    ret

/* kg_idle: DX = 0xA0: (status & 0C) = 04 within 65536 polls, else vc_gto + 1 */
kg_idle:
    push    ax
    push    ecx
    mov     ecx, 0x10000
1:  in      al, dx
    and     al, 0x0C
    cmp     al, 0x04
    je      2f
    dec     ecx
    jnz     1b
    inc     word ptr [vc_gto]
2:  pop     ecx
    pop     ax
    ret

kg_pcsrr:                               /* " csrr=b b b b b" */
    push    ax
    push    di
    PS      " csrr="
    xor     di, di
1:  mov     al, byte ptr [gr_c + di]
    call    out_x2
    inc     di
    cmp     di, 5
    jae     2f
    call    out_sp
    jmp     1b
2:  pop     di
    pop     ax
    ret

kg_pst:                                 /* " st= ip= to=" from gr_st, gr_ip, vc_gto */
    PS      " st="
    mov     al, byte ptr [gr_st]
    call    out_x2
    PS      " ip="
    mov     eax, dword ptr [gr_ip]
    call    out_d
    PS      " to="
    movzx   eax, word ptr [vc_gto]
    jmp     out_d

/* kg_bytes: SI = {count, bytes...}, DX = 0xA0: each byte through 0xA2/0xA0 (1 command, rest
 * parameters), FIFO FULL waited */
kg_bytes:
    push    ax
    push    cx
    push    si
    lodsb
    movzx   cx, al
    lodsb
    call    vc_gcmd
    dec     cx
    jz      2f
1:  lodsb
    call    vc_gpar
    loop    1b
2:  pop     si
    pop     cx
    pop     ax
    ret

/* ================================================================ /GGRCG */
kg_tl0:     .asciz "L_00"
kg_tl1:     .asciz "L_C0"
kg_tl2:     .asciz "L_C5"
kg_tl3:     .asciz "L_CA"
kg_tl4:     .asciz "L_80"
kg_tl5:     .asciz "L_85"
kg_tl6:     .asciz "L_C0_COMP"
kg_tl7:     .asciz "L_C0_CLR"
kg_tl8:     .asciz "L_C0_SET"
kg_tl9:     .asciz "L_EGC"
kg_tw0:     .asciz "W_00"
kg_tw1:     .asciz "W_C0"
kg_tw2:     .asciz "W_C5"
kg_tw3:     .asciz "W_CA"
kg_tw4:     .asciz "W_80"
kg_tw5:     .asciz "W_85"
kg_tw9:     .asciz "W_EGC"
kg_tlw1:    .asciz "LW_T1"
kg_tlw4:    .asciz "LW_T4"
kg_tlw16:   .asciz "LW_T16"
/* tag, 0x7C, ROP command, kind (0 line, 1 WDAT, 2 long WDAT), EGC, delay (ARTIC ticks), pad */
kg_grows:
    .word kg_tl0
    .byte 0x00, 0x20, 0, 0, 0, 0
    .word kg_tl1
    .byte 0xC0, 0x20, 0, 0, 0, 0
    .word kg_tl2
    .byte 0xC5, 0x20, 0, 0, 0, 0
    .word kg_tl3
    .byte 0xCA, 0x20, 0, 0, 0, 0
    .word kg_tl4
    .byte 0x80, 0x20, 0, 0, 0, 0
    .word kg_tl5
    .byte 0x85, 0x20, 0, 0, 0, 0
    .word kg_tl6
    .byte 0xC0, 0x21, 0, 0, 0, 0
    .word kg_tl7
    .byte 0xC0, 0x22, 0, 0, 0, 0
    .word kg_tl8
    .byte 0xC0, 0x23, 0, 0, 0, 0
    .word kg_tl9
    .byte 0x80, 0x20, 0, 1, 0, 0
    .word kg_tw0
    .byte 0x00, 0x20, 1, 0, 0, 0
    .word kg_tw1
    .byte 0xC0, 0x20, 1, 0, 0, 0
    .word kg_tw2
    .byte 0xC5, 0x20, 1, 0, 0, 0
    .word kg_tw3
    .byte 0xCA, 0x20, 1, 0, 0, 0
    .word kg_tw4
    .byte 0x80, 0x20, 1, 0, 0, 0
    .word kg_tw5
    .byte 0x85, 0x20, 1, 0, 0, 0
    .word kg_tw9
    .byte 0x80, 0x20, 1, 1, 0, 0
    .word kg_tlw1
    .byte 0xC0, 0x20, 2, 0, 1, 0
    .word kg_tlw4
    .byte 0xC0, 0x20, 2, 0, 4, 0
    .word kg_tlw16
    .byte 0xC0, 0x20, 2, 0, 16, 0
    .word 0
/* {count, command, parameters} */
kg_textw:   .byte 9, 0x78, 0xFF, 0xFF, 0, 0, 0, 0, 0, 0
kg_lcsrw:   .byte 4, 0x49, 0xA0, 0x4F, 0x00         /* EAD 4FA0: plane B, y=100 */
kg_lfigs:   .byte 12, 0x4C, 0x0A, 0x3F, 0x00, 0xC1, 0x3F, 0x82, 0x3F, 0x00, 0x00, 0xFF, 0x3F
kg_mask:    .byte 3, 0x4A, 0xFF, 0xFF
kg_wcsrw:   .byte 4, 0x49, 0xF0, 0x4F, 0x00         /* EAD 4FF0: y=102 */
kg_wfigs:   .byte 12, 0x4C, 0x02, 0x03, 0x00, 0x08, 0x00, 0x08, 0x00, 0xFF, 0x3F, 0xFF, 0x3F
kg_lwcsrw:  .byte 4, 0x49, 0x40, 0x50, 0x00         /* EAD 5040: y=104 */
kg_lwfigs:  .byte 12, 0x4C, 0x02, 0x3F, 0x00, 0x08, 0x00, 0x08, 0x00, 0xFF, 0x3F, 0xFF, 0x3F
kg_figd:    .byte 1, 0x6C

kg_grow:
    pushad
    mov     si, word ptr [bx]
    mov     ax, 0x00A2
    call    row_mark
    call    kg_eoff
    call    kg_16
    mov     di, 0x1F40
    mov     cx, 4
    cmp     byte ptr [bx+4], 0
    je      1f
    mov     di, 0x1FE0
    cmp     byte ptr [bx+4], 1
    je      1f
    mov     di, 0x2080
    mov     cx, 64
1:  mov     word ptr [kg_off], di
    mov     word ptr [kg_n], cx
    mov     ax, 0xA55A
    .ifdef K15
    call    k6_pre                      /* kit 15: [bx+7] picks the prefill, a read word, a length */
    .endif
    call    kg_fill
    mov     al, byte ptr [bx+2]
    out     0x7C, al
    mov     si, offset kg_tiles
    mov     cx, 4
2:  lodsb
    out     0x7E, al
    loop    2b
    cmp     byte ptr [bx+5], 0
    je      3f
    mov     byte ptr [kg_egc], 1
    mov     al, 0x07                    /* master.lib's EGC on (sec_k13.inc ke_egcon) */
    out     0x6A, al
    mov     al, 0x05
    out     0x6A, al
    mov     al, 0x80
    out     0x7C, al
    mov     al, 0x06
    out     0x6A, al
    mov     si, offset kg_eon
    call    kg_eset
    .ifdef K15
    call    k6_rd
    .endif
3:  mov     word ptr [vc_gto], 0
    mov     dx, 0xA0
    call    vc_gidle
    cli
    mov     si, offset kg_textw
    call    kg_bytes
    cmp     byte ptr [bx+4], 0
    jne     4f
    mov     al, byte ptr [bx+3]         /* the line: ROP, CSRW, FIGS, FIGD */
    call    vc_gcmd
    mov     si, offset kg_lcsrw
    call    kg_bytes
    mov     si, offset kg_lfigs
    .ifdef K15
    call    k6_figs
    .endif
    call    kg_bytes
    mov     si, offset kg_figd
    call    kg_bytes
    jmp     6f
4:  mov     si, offset kg_wcsrw
    cmp     byte ptr [bx+4], 1
    je      41f
    mov     si, offset kg_lwcsrw
41: call    kg_bytes
    mov     si, offset kg_mask
    call    kg_bytes
    mov     si, offset kg_wfigs
    cmp     byte ptr [bx+4], 1
    je      42f
    mov     si, offset kg_lwfigs
42: call    kg_bytes
    mov     al, byte ptr [bx+3]
    call    vc_gcmd
    mov     al, 0xC3
    call    vc_gpar
    mov     al, 0x3C
    call    vc_gpar
    cmp     byte ptr [bx+4], 2
    jne     6f
    movzx   eax, byte ptr [bx+6]
    call    vc_wait
    mov     al, 0x80
    out     0x7C, al
6:  call    gr_gidle
    sti
    in      al, 0xA0
    mov     byte ptr [gr_st], al
    cmp     byte ptr [bx+5], 0
    je      7f
    call    kg_eoff
7:  mov     al, 0
    out     0x7C, al
    mov     si, word ptr [bx]
    call    mk_x
    call    kg_pst
    mov     di, word ptr [kg_off]
    mov     cx, word ptr [kg_n]
    cmp     byte ptr [bx+4], 2
    je      8f
    call    kg_dump
    jmp     9f
8:  call    kg_sum
9:  call    out_nl
    popad
    ret

sec_ggrcg:
    mov     si, offset nm_ggrcg
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    kg_enter
    jc      kg_exit
    mov     bx, offset kg_grows
1:  cmp     word ptr [bx], 0
    je      kg_exit
    call    kg_grow
    call    vc_rearm
    add     bx, 8
    jmp     1b

/* ================================================================ /CSRWG */
/* gr_row descriptors: tag, stream, regions (none), flags 3 (CSRR, 16 colours + plane-end dump) */
kc_rows:
    .word kc_t0, kc_s0, kc_none, 3
    .word kc_t1, kc_s1, kc_none, 3
    .word kc_t2, kc_s2, kc_none, 3
    .word kc_t3, kc_s3, kc_none, 3
    .word kc_t4, kc_s4, kc_none, 3
    .word kc_t5, kc_s5, kc_none, 3
    .word kc_t6, kc_s6, kc_none, 3
    .word kc_t7, kc_s7, kc_none, 3
    .word kc_t8, kc_s8, kc_none, 3
    .word kc_t9, kc_s9, kc_none, 3
    .word 0
kc_none:    .word 0
kc_t0:      .asciz "W1_00_D2_F"
kc_t1:      .asciz "W1_00_D2_W"
kc_t2:      .asciz "W1_00_D6_F"
kc_t3:      .asciz "W1_00_D6_W"
kc_t4:      .asciz "W0_7FFFF_D2_F"
kc_t5:      .asciz "W0_7FFFF_D2_W"
kc_t6:      .asciz "W0_7FFFF_D6_F"
kc_t7:      .asciz "W0_7FFFF_D6_W"
kc_t8:      .asciz "W1_00_N_W"
kc_t9:      .asciz "W0_00_N_W"
/* gr_run streams: {1 command, 2 parameter, 3 idle wait, 0 end} pairs */
    .macro KC_HEAD p1, p2, p3
    .byte 1, 0x20, 1, 0x78, 2, 0xFF, 2, 0xFF, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0
    .byte 1, 0x49, 2, \p1, 2, \p2, 2, \p3
    .endm
    .macro KC_DOT dir
    .byte 1, 0x4C, 2, \dir, 2, 0x00, 2, 0x00, 1, 0x6C, 3, 0
    .endm
    .macro KC_WDAT
    .byte 1, 0x4A, 2, 0xFF, 2, 0xFF, 1, 0x4C, 2, 0x02, 2, 0x00, 2, 0x00
    .byte 1, 0x20, 2, 0xC3, 2, 0x3C, 3, 0
    .endm
kc_s0:
    KC_HEAD 0x00, 0x00, 0xF8
    KC_DOT  0x02
    .byte 0, 0
kc_s1:
    KC_HEAD 0x00, 0x00, 0xF8
    KC_DOT  0x02
    KC_WDAT
    .byte 0, 0
kc_s2:
    KC_HEAD 0x00, 0x00, 0x08
    KC_DOT  0x06
    .byte 0, 0
kc_s3:
    KC_HEAD 0x00, 0x00, 0x08
    KC_DOT  0x06
    KC_WDAT
    .byte 0, 0
kc_s4:
    KC_HEAD 0xFF, 0xFF, 0xF7
    KC_DOT  0x02
    .byte 0, 0
kc_s5:
    KC_HEAD 0xFF, 0xFF, 0xF7
    KC_DOT  0x02
    KC_WDAT
    .byte 0, 0
kc_s6:
    KC_HEAD 0xFF, 0xFF, 0x07
    KC_DOT  0x06
    .byte 0, 0
kc_s7:
    KC_HEAD 0xFF, 0xFF, 0x07
    KC_DOT  0x06
    KC_WDAT
    .byte 0, 0
kc_s8:
    KC_HEAD 0x00, 0x00, 0x08
    KC_WDAT
    .byte 0, 0
kc_s9:
    KC_HEAD 0x00, 0x00, 0x00
    KC_WDAT
    .byte 0, 0

sec_csrwg:
    mov     si, offset nm_csrwg
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    kg_enter
    jc      kg_exit
    mov     bx, offset gr_ctl
    call    gr_row
    mov     bx, offset kc_rows
1:  cmp     word ptr [bx], 0
    je      kg_exit
    call    gr_row
    call    vc_rearm
    add     bx, 8
    jmp     1b

/* ================================================================ /FIGST */
kf_ns:      .word 0, 4, 16, 64, 256, 0xFFFF
kf_tgs:     .asciz "GS_"
kf_tls:     .asciz "LS_"
/* the line: TEXTW FFFF, GRCG RMW tile FF FF FF 00, CSRW 5F40 (plane B, y=200), 128 dots */
kf_line:
    .byte 1, 0x46, 2, 0x00, 1, 0x20, 1, 0x78, 2, 0xFF, 2, 0xFF, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0
    .byte 4, 0xC0, 5, 0xFF, 5, 0xFF, 5, 0xFF, 5, 0x00
    .byte 1, 0x49, 2, 0x40, 2, 0x5F, 2, 0x00
    .byte 1, 0x4C, 2, 0x0A, 2, 0x7F, 2, 0x00, 2, 0x81, 2, 0x3F, 2, 0x02, 2, 0x3F
    .byte 2, 0x00, 2, 0x00, 2, 0xFF, 2, 0x3F, 1, 0x6C, 0, 0

/* kf_sweep: SI = stream, AL = its figure command, DI = tag prefix, [kf_n] = polls,
 * [kf_r] = {R seg, off, words per line, lines}, [kf_b] = B the same */
kf_sweep:
    pushad
    mov     byte ptr [gr_stopc], al
    mov     word ptr [kf_pfx], di
    push    si
    mov     si, di
    mov     ax, 0xA2
    call    row_mark
    mov     al, 0
    out     0x7C, al
    mov     si, word ptr [kf_r]
    call    gr_reg
    mov     si, word ptr [kf_b]
    call    gr_reg
    pop     si
    mov     word ptr [vc_gto], 0
    mov     dx, 0xA0
    call    vc_gidle
    cli
    call    gr_runto
    call    pit_read
    mov     word ptr [gr_p0], ax
    mov     cx, word ptr [kf_n]
    jcxz    2f
1:  in      al, 0xA0
    loop    1b
2:  mov     al, 0
    out     0x7C, al
    call    pit_read
    mov     word ptr [kf_p1], ax
    call    gr_gidle
    sti
    in      al, 0xA0
    mov     byte ptr [gr_st], al
    mov     si, word ptr [kf_pfx]
    call    mk_x
    movzx   eax, word ptr [kf_n]
    call    out_d
    PS      " n="
    call    out_d
    PS      " dp="
    movzx   eax, word ptr [gr_p0]
    movzx   edx, word ptr [kf_p1]
    call    pit_sub
    call    out_d
    call    kg_pst
    PS      " r="
    mov     si, word ptr [kf_r]
    call    kf_count
    call    out_d
    PS      " b="
    mov     si, word ptr [kf_b]
    call    kf_count
    call    out_d
    call    out_nl
    popad
    ret

kf_count:                               /* SI = region -> EAX = set bits */
    push    es
    push    ebx
    push    cx
    push    di
    push    dx
    mov     es, word ptr [si]
    mov     di, word ptr [si+2]
    mov     dx, word ptr [si+6]
    xor     ebx, ebx
1:  mov     cx, word ptr [si+4]
    push    edx
    call    kg_bits
    pop     edx
    add     ebx, eax
    add     di, 80
    dec     dx
    jnz     1b
    mov     eax, ebx
    pop     dx
    pop     di
    pop     cx
    pop     ebx
    pop     es
    ret

kf_gr:      .word 0xB000, 0x6748, 8, 70     /* GCH_D0's dump region, plane R and B */
kf_gb:      .word 0xA800, 0x6748, 8, 70
kf_lr:      .word 0xB000, 0x3E80, 8, 1
kf_lb:      .word 0xA800, 0x3E80, 8, 1

sec_figst:
    mov     si, offset nm_figst
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    kg_enter
    jc      kg_exit
    mov     cx, 4
1:  push    cx
    mov     si, offset gr_tgp
    mov     di, offset gr_s44
    mov     al, 0x68
    call    gr_poll
    mov     si, offset gr_tlp
    mov     di, offset gr_s33
    mov     al, 0x6C
    call    gr_poll
    call    vc_rearm
    pop     cx
    loop    1b
    mov     bx, offset kf_ns
2:  mov     ax, word ptr [bx]
    cmp     ax, 0xFFFF
    je      kg_exit
    mov     word ptr [kf_n], ax
    mov     word ptr [kf_r], offset kf_gr
    mov     word ptr [kf_b], offset kf_gb
    mov     si, offset gr_s44
    mov     di, offset kf_tgs
    mov     al, 0x68
    call    kf_sweep
    mov     word ptr [kf_r], offset kf_lr
    mov     word ptr [kf_b], offset kf_lb
    mov     si, offset kf_line
    mov     di, offset kf_tls
    mov     al, 0x6C
    call    kf_sweep
    call    vc_rearm
    add     bx, 2
    jmp     2b

/* ================================================================ /RDAT */
kr_dcs:     .byte 0, 1, 2, 5, 6, 7, 0xFF
kr_cmds:    .byte 0xA0, 0xB0, 0xB8, 0
kr_ttail:   .asciz "TAIL_P"
    .equ KR_SPIN, 4096
    .equ KR_MAX,  32

/* kr_fill: the first and last 1 KiB of planes E, B, R, G (page 0) hold v(a) */
kr_fill:
    pusha
    push    es
    xor     bx, bx                      /* plane index: E 0, B 1, R 2, G 3 */
1:  mov     si, bx
    dec     si
    and     si, 3                       /* gs_segs order B R G E: plane p is at (p - 1) & 3 */
    shl     si, 1
    mov     es, word ptr [gs_segs + si]
    xor     di, di
2:  call    kr_v
    mov     byte ptr es:[di], al
    inc     di
    cmp     di, 0x0400
    jne     3f
    mov     di, 0x7C00
3:  cmp     di, 0x8000
    jb      2b
    inc     bx
    cmp     bx, 4
    jb      1b
    pop     es
    popa
    ret
kr_v:                                   /* DI = a, BX = plane -> AL = v(a) */
    push    dx
    mov     ax, di
    mov     dl, ah
    mov     dh, 0x11
    xchg    ax, dx
    mul     ah                          /* AX = (a >> 8) * 0x11 */
    xor     al, dl
    mov     dl, bl
    shl     dl, 6
    xor     al, dl
    pop     dx
    ret

/* kr_rd: read bytes while DATA READY sets (KR_SPIN polls), at most KR_MAX -> kr_b/kr_s, kr_nb,
 * kr_p (polls). DX = 0xA0. */
kr_rd:
    push    ax
    push    ecx
    push    di
    xor     di, di
1:  mov     ecx, KR_SPIN
2:  in      al, 0xA0
    inc     dword ptr [kr_p]
    test    al, 0x01
    jnz     3f
    dec     ecx
    jnz     2b
    jmp     9f
3:  mov     byte ptr [kr_s + di], al
    in      al, 0xA2
    mov     byte ptr [kr_b + di], al
    inc     di
    cmp     di, word ptr [kr_lim]
    jb      1b
9:  mov     word ptr [kr_nb], di
    pop     di
    pop     ecx
    pop     ax
    ret

kr_pb:                                  /* " n= b= s= p=" */
    pusha
    PS      " n="
    movzx   eax, word ptr [kr_nb]
    call    out_d
    PS      " b="
    mov     bx, offset kr_b
    call    kr_hex
    PS      " s="
    mov     bx, offset kr_s
    call    kr_hex
    PS      " p="
    mov     eax, dword ptr [kr_p]
    call    out_d
    popa
    ret
kr_hex:
    mov     cx, word ptr [kr_nb]
    jcxz    2f
1:  mov     al, byte ptr [bx]
    call    out_x2
    inc     bx
    loop    1b
    ret
2:  mov     al, '-'
    jmp     out_c

/* kr_start: [kr_pl] plane, [kr_dir], [kr_dc]: drained, ZOOM 00, CSRW, FIGS (3 parameters) */
kr_start:
    push    ax
    mov     dx, 0xA0
    call    gm_drain
    call    vc_gidle
    mov     al, 0x46
    call    vc_gcmd
    mov     al, 0
    call    vc_gpar
    mov     al, 0x49
    call    vc_gcmd
    mov     al, 0x20
    call    vc_gpar
    mov     al, byte ptr [kr_pl]
    shl     al, 6
    call    vc_gpar
    mov     al, 0
    call    vc_gpar
    mov     al, 0x4C
    call    vc_gcmd
    mov     al, byte ptr [kr_dir]
    call    vc_gpar
    mov     al, byte ptr [kr_dc]
    call    vc_gpar
    mov     al, 0
    call    vc_gpar
    mov     dword ptr [kr_p], 0
    mov     word ptr [kr_lim], KR_MAX
    pop     ax
    ret

kr_tag:                                 /* X RDAT P<p>D<d>C<dc><cmd> */
    mov     si, offset k_X
    call    row_start
    PS      "P"
    mov     al, byte ptr [kr_pl]
    call    out_nib
    PS      "D"
    mov     al, byte ptr [kr_dir]
    call    out_nib
    PS      "C"
    mov     al, byte ptr [kr_dc]
    call    out_nib
    mov     al, byte ptr [kr_cmd]
    jmp     out_x2

kr_rtag:    .asciz "P0D0"
sec_rdat:
    mov     si, offset nm_rdat
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    kg_enter
    jc      kg_exit
    call    kg_16
    call    kr_fill
    mov     byte ptr [kr_pl], 0
1:  mov     byte ptr [kr_dir], 0
2:  mov     al, byte ptr [kr_pl]
    add     al, '0'
    mov     byte ptr [kr_rtag+1], al
    mov     al, byte ptr [kr_dir]
    add     al, '0'
    mov     byte ptr [kr_rtag+3], al
    mov     si, offset kr_rtag
    mov     ax, 0x00A2
    call    row_mark
    call    vc_rearm
    mov     bx, offset kr_dcs
3:  mov     al, byte ptr [bx]
    cmp     al, 0xFF
    je      6f
    mov     byte ptr [kr_dc], al
    mov     si, offset kr_cmds
4:  lodsb
    test    al, al
    jz      5f
    mov     byte ptr [kr_cmd], al
    push    si
    push    bx
    cli
    call    kr_start
    mov     al, byte ptr [kr_cmd]
    call    vc_gcmd
    call    kr_rd
    sti
    call    kr_csrr
    call    kr_tag
    call    kr_pb
    call    kg_pcsrr
    call    out_nl
    pop     bx
    pop     si
    jmp     4b
5:  inc     bx
    jmp     3b
6:  inc     byte ptr [kr_dir]
    cmp     byte ptr [kr_dir], 8
    jb      2b
    inc     byte ptr [kr_pl]
    cmp     byte ptr [kr_pl], 2
    jb      1b
    /* TAIL_P<p>: A0 with DC 7, two bytes read, then CSRR and whatever follows */
    mov     byte ptr [kr_pl], 0
7:  mov     si, offset kr_ttail
    mov     ax, 0x00A2
    call    row_mark
    mov     byte ptr [kr_dir], 2
    mov     byte ptr [kr_dc], 7
    cli
    call    kr_start
    mov     word ptr [kr_lim], 2
    mov     al, 0xA0
    call    vc_gcmd
    call    kr_rd
    mov     ax, word ptr [kr_nb]
    mov     word ptr [kr_nb0], ax
    mov     ax, word ptr [kr_b]
    mov     word ptr [kr_b0], ax
    call    vc_gnf
    mov     al, 0xE0
    add     dx, 2
    out     dx, al
    sub     dx, 2
    mov     word ptr [kr_lim], KR_MAX
    call    kr_rd
    sti
    mov     si, offset kr_ttail
    call    mk_x
    mov     al, byte ptr [kr_pl]
    call    out_nib
    PS      " n0="
    movzx   eax, word ptr [kr_nb0]
    call    out_d
    PS      " b0="
    mov     ax, word ptr [kr_b0]
    call    out_x2
    mov     al, ah
    call    out_x2
    call    kr_pb
    call    out_nl
    inc     byte ptr [kr_pl]
    cmp     byte ptr [kr_pl], 2
    jb      7b
    jmp     kg_exit

kr_csrr:                                /* CSRR after a row, its leftovers drained first */
    push    dx
    mov     dx, 0xA0
    call    gm_drain
    call    kg_csrr
    pop     dx
    ret

/* ================================================================ /GRST */
ks_sync24:  .byte 0x06, 0x26, 0x03, 0x11, 0x83, 0x07, 0x90, 0x65   /* NP2kai io/gdc.c defsyncs24 */
ks_sync31:  .byte 0x06, 0x26, 0x41, 0x0C, 0x83, 0x0D, 0x90, 0x89   /* NP2kai io/gdc.c defsyncs31 */
ks_t00:     .asciz "R00_FIGD"
ks_t01:     .asciz "R01_FIGD"
ks_t09:     .asciz "R09_IDLE"
ks_tq:      .asciz "R00_FIGSQ"
ks_tn:      .asciz "R00_NOMASK"
/* the long line: TEXTW FFFF, ROP 0, CSRW 6EE0 (plane B, y=300), FIGS 0A DC 7FF D 3801
 * D2 3002 D1 0 DM 3FFF, FIGD */
ks_line:
    .byte 1, 0x20, 1, 0x78, 2, 0xFF, 2, 0xFF, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0
    .byte 1, 0x49, 2, 0xE0, 2, 0x6E, 2, 0x00
    .byte 1, 0x4C, 2, 0x0A, 2, 0xFF, 2, 0x07, 2, 0x01, 2, 0x38, 2, 0x02, 2, 0x30
    .byte 2, 0x00, 2, 0x00, 2, 0xFF, 2, 0x3F, 1, 0x6C, 0, 0
ks_c4123:   .byte 4, 0x49, 0x23, 0x41, 0x00
ks_mf00f:   .byte 3, 0x4A, 0x0F, 0xF0
ks_fq:      .byte 4, 0x4C, 0x02, 0x05, 0x00
ks_c4140:   .byte 4, 0x49, 0x40, 0x41, 0x00
ks_f1:      .byte 4, 0x4C, 0x02, 0x00, 0x00
ks_w1:      .byte 3, 0x20, 0xA5, 0x5A
ks_wc3:     .byte 3, 0x20, 0xC3, 0x3C

/* ks_reset: AL = 00/01/09 -> RESET with the eight SYNC bytes, PIT at the command in gr_p0 */
ks_reset:
    pusha
    mov     dx, 0xA0
    push    ax
    call    pit_read
    mov     word ptr [gr_p0], ax
    pop     ax
    call    vc_gcmd
    mov     si, offset ks_sync24
    test    byte ptr [ks_31], 1
    jz      1f
    mov     si, offset ks_sync31
1:  mov     cx, 8
2:  lodsb
    call    vc_gpar
    loop    2b
    popa
    ret

ks_on:                                  /* 0x0D (BCTRL: display on), the FIFO drained */
    push    ax
    mov     dx, 0xA0
    mov     al, 0x0D
    call    vc_gcmd
    call    vc_gidle
    pop     ax
    ret

/* ks_watch: 0xA0 polled for 1 ms, every DRAWING change and its PIT count (at most 8) */
ks_watch:
    pushad
    in      al, 0xA0
    mov     byte ptr [ks_s1], al
    mov     bl, al
    mov     byte ptr [gr_ntr], 0
    mov     eax, T_1MS
    call    dl_start
1:  mov     cx, 64
2:  in      al, 0xA0
    mov     ah, al
    xor     ah, bl
    test    ah, 0x08
    jz      3f
    mov     bl, al
    movzx   di, byte ptr [gr_ntr]
    cmp     di, 8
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
    popad
    ret

ks_ptr:                                 /* " s1= tr=st@pit,.." */
    pusha
    PS      " s1="
    mov     al, byte ptr [ks_s1]
    call    out_x2
    PS      " p0="
    mov     ax, word ptr [gr_p0]
    call    out_x4
    PS      " tr="
    movzx   cx, byte ptr [gr_ntr]
    xor     di, di
    jcxz    3f
1:  mov     al, byte ptr [gr_trs + di]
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
    jae     4f
    mov     al, ','
    call    out_c
    jmp     1b
3:  mov     al, '-'
    call    out_c
4:  popa
    ret

/* ks_words: ES = segment, DI = offset, CX = words -> " <name>=w.w.." */
ks_words:
    pusha
2:  mov     ax, word ptr es:[di]
    call    out_x4
    add     di, 2
    dec     cx
    jz      3f
    mov     al, '.'
    call    out_c
    jmp     2b
3:  popa
    ret

ks_figd:                                /* AL = 00 or 01 */
    pushad
    mov     byte ptr [ks_cmd], al
    mov     si, offset ks_t00
    test    al, al
    jz      1f
    mov     si, offset ks_t01
1:  mov     word ptr [gr_tag], si
    mov     ax, 0x00A2
    call    row_mark
    mov     di, 0x5DC0
    mov     cx, 160
    xor     ax, ax
    call    kg_fill
    mov     dx, 0xA0
    call    vc_gidle
    mov     word ptr [vc_gto], 0
    cli
    mov     si, offset ks_line
    call    gr_run
    mov     cx, 64
2:  in      al, 0xA0
    loop    2b
    mov     al, byte ptr [ks_cmd]
    call    ks_reset
    call    ks_watch
    sti
    call    ks_on
    call    gr_gidle
    call    kg_csrr
    mov     si, word ptr [gr_tag]
    call    mk_x
    call    ks_ptr
    PS      " ip="
    mov     eax, dword ptr [gr_ip]
    call    out_d
    call    kg_pcsrr
    push    es
    mov     ax, 0xA800
    mov     es, ax
    mov     di, 0x5DC0
    mov     cx, 160
    call    kg_bits
    pop     es
    push    edx
    PS      " d="
    call    out_d
    PS      " w="
    pop     eax
    call    out_d
    call    out_nl
    popad
    ret

/* ks_clean: SI = tag, AL = 1 with the MASK: FIGS with 3 parameters queued, RESET 00, then
 * CSRW 4140 [MASK FFFF] FIGS 02 00 00 WDAT A5 5A */
ks_clean:
    pushad
    mov     byte ptr [ks_m], al
    mov     word ptr [gr_tag], si
    mov     ax, 0x00A2
    call    row_mark
    mov     di, 0x0280
    mov     cx, 8
    xor     ax, ax
    call    kg_fill
    mov     dx, 0xA0
    call    vc_gidle
    cli
    mov     si, offset ks_c4123
    call    kg_bytes
    mov     si, offset ks_fq
    call    kg_bytes
    mov     al, 0x00
    call    ks_reset
    mov     si, offset ks_c4140
    call    kg_bytes
    cmp     byte ptr [ks_m], 0
    je      1f
    mov     si, offset kg_mask
    call    kg_bytes
1:  mov     si, offset ks_f1
    call    kg_bytes
    mov     si, offset ks_w1
    call    kg_bytes
    call    gr_gidle
    sti
    call    ks_on
    call    kg_csrr
    mov     si, word ptr [gr_tag]
    call    mk_x
    call    kg_pcsrr
    PS      " B0280="
    push    es
    mov     ax, 0xA800
    mov     es, ax
    mov     di, 0x0280
    mov     cx, 8
    call    ks_words
    pop     es
    call    out_nl
    popad
    ret

sec_grst:
    mov     si, offset nm_grst
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    vc_msave
    call    kg_enter
    jc      kg_exit
    mov     byte ptr [vc_msw], 1        /* vc_mrest (kg_exit) puts the mode back by AH=30h */
    call    kg_16
    mov     dx, 0x09A8
    in      al, dx
    mov     byte ptr [ks_31], al
    mov     al, 0x00
    call    ks_figd
    call    vc_rearm
    mov     al, 0x01
    call    ks_figd
    call    vc_rearm
    /* R09_IDLE */
    mov     si, offset ks_t09
    mov     ax, 0x00A2
    call    row_mark
    xor     ax, ax
    xor     di, di
    mov     cx, 4
    call    kg_fill
    mov     di, 0x0246
    call    kg_fill
    mov     dx, 0xA0
    call    vc_gidle
    cli
    mov     si, offset ks_c4123
    call    kg_bytes
    mov     si, offset ks_mf00f
    call    kg_bytes
    mov     al, 0x09
    call    ks_reset
    call    vc_gidle
    call    kg_csrr
    mov     ax, word ptr [gr_c]
    mov     word ptr [ks_c0], ax
    mov     ax, word ptr [gr_c+2]
    mov     word ptr [ks_c0+2], ax
    mov     al, byte ptr [gr_c+4]
    mov     byte ptr [ks_c0+4], al
    mov     si, offset ks_wc3
    call    kg_bytes
    call    gr_gidle
    sti
    call    ks_on
    mov     si, offset ks_t09
    call    mk_x
    PS      " csrr0="
    xor     di, di
1:  mov     al, byte ptr [ks_c0 + di]
    call    out_x2
    inc     di
    cmp     di, 5
    jb      1b
    call    kg_csrr
    call    kg_pcsrr
    PS      " E0000="
    push    es
    mov     ax, 0xE000
    mov     es, ax
    xor     di, di
    mov     cx, 4
    call    ks_words
    PS      " B0246="
    mov     ax, 0xA800
    mov     es, ax
    mov     di, 0x0246
    call    ks_words
    pop     es
    call    out_nl
    call    vc_rearm
    mov     si, offset ks_tq
    mov     al, 1
    call    ks_clean
    mov     si, offset ks_tn
    mov     al, 0
    call    ks_clean
    jmp     kg_exit

/* ================================================================ /VECTE */
kv_rows:
    .word kv_t0, kv_s0, kv_d, 1
    .word kv_t1, kv_s1, kv_d, 1
    .word kv_t2, kv_s2, kv_d, 1
    .word kv_t3, kv_s3, kv_d, 1
    .word 0
kv_t0:      .asciz "VE_P1_10"
kv_t1:      .asciz "VE_P1_18"
kv_t2:      .asciz "VE_P1_28"
kv_t3:      .asciz "VE_P1_38"
kv_d:       .word 0xA800, 0x5DD8, 16, 64
            .word 0
    .macro KV_S p1
    .byte 1, 0x20, 1, 0x78, 2, 0xF0, 2, 0xF0, 2, 0xF0, 2, 0xF0, 2, 0xF0, 2, 0xF0, 2, 0xF0, 2, 0xF0
    .byte 1, 0x49, 2, 0x14, 2, 0x72, 2, 0x00
    .byte 1, 0x4C, 2, \p1, 2, 0x1F, 2, 0x00, 2, 0xE1, 2, 0x3F, 2, 0xC2, 2, 0x3F
    .byte 2, 0x00, 2, 0x00, 2, 0xFF, 2, 0x3F, 1, 0x6C, 3, 0, 0, 0
    .endm
kv_s0:      KV_S 0x10
kv_s1:      KV_S 0x18
kv_s2:      KV_S 0x28
kv_s3:      KV_S 0x38

sec_vecte:
    mov     si, offset nm_vecte
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    kg_enter
    jc      kg_exit
    mov     bx, offset kv_rows
1:  cmp     word ptr [bx], 0
    je      kg_exit
    call    gr_row
    call    vc_rearm
    add     bx, 8
    jmp     1b

    VARS
    .p2align 2
kr_p:       .long 0
kg_off:     .word 0
kg_n:       .word 0
kg_sw:      .word 0
kf_pfx:     .word 0
kf_n:       .word 0
kf_p1:      .word 0
kf_r:       .word 0
kf_b:       .word 0
kr_nb:      .word 0
kr_nb0:     .word 0
kr_b0:      .word 0
kr_lim:     .word 0
kr_b:       .space KR_MAX
kr_s:       .space KR_MAX
ks_c0:      .space 6
kg_egc:     .byte 0
kr_pl:      .byte 0
kr_dir:     .byte 0
kr_dc:      .byte 0
kr_cmd:     .byte 0
ks_31:      .byte 0
ks_s1:      .byte 0
ks_cmd:     .byte 0
ks_m:       .byte 0
    ENDVARS
