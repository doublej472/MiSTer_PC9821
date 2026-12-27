/* sec_k14r.inc - XE10O.COM (l_o_tab.inc): kit 14's GRCG plane, tile and timing rows, the 0x09A0
 * query at 31 kHz and the CG reads under mode flip-flop 1 bits 3 and 5. Each section is its own
 * keyword, so the unattended kit runs one per boot and a hang names it. No EGC-file read anywhere.
 *
 * /PLNE (the GRCG compare and TDW store with plane E in 8 colours). Bytes 0-15 of planes B R G E
 *   hold D = F0 CC AA 96 (written in 16 colours), the tile is D with bit p flipped for plane p
 *   (F1 CE AE 9E), so a compare byte has bit p clear exactly when plane p took part.
 *   C16  16 colours (0x6A <- 01): compare byte at A800:0000 under 0x7C = 80, 87, 8E.
 *   C8   0x6A <- 00 (8 colours), the same three modes. E8RD: E000:0000 read with the GRCG off.
 *   TDW8 8 colours, tile E = C3, a TDW byte store at A800:0004, then the four planes dumped in
 *        16 colours (bytes 0-15). E8GR: 8 colours, tile E = C3, a compare byte read at E000:0000
 *        and a TDW byte store at E000:0008, dumped in 16 colours.
 *   NP2kai: the compare and TDW paths take plane E by mode bit 3 alone, whatever the colour mode
 *   (mem/memvram.c TCRRD8, TDWWR8), and 0xE0000 is not connected in 8 colours (i386c/cpumem.c,
 *   "digital": memnc_*): C16 F0 F7 FE, C8 F0 F7 FE, TDW8 E byte 4 = C3, E8RD FF, E8GR b=FF with
 *   byte 8 unchanged in every plane. MAME maps 0xE0000 to the GRCG path in every mode
 *   (nec/pc9821.cpp grcg_gvram0_r, nec/pc9801_v.cpp upd7220_grcg_r): C8 as C16, E8GR b=A8 and
 *   byte 8 = F1 CE AE C3. C8 60 61 would mean plane E reads as 00 in 8 colours and still
 *   compares; TDW8 E = 96 that plane E is not written in 8 colours.
 *
 * /TILES (the 0x7E tile index). 16 colours, bytes 0-15 of the planes zeroed, then a sequence, a
 *   TDW byte store of 0F at A800:0004, the GRCG off and byte 4 of each plane printed:
 *   A  7C <- 80, 7E 11 22, 7C <- 80, 7E 33 44 55 66;   B  7C <- 80, 7E 11 22 33 44 55;
 *   C  7C <- 80, 7E 11 22 33 44, 7C <- 00, 7C <- 80 (no 7E).
 *   NP2kai (io/crtc.c crtc_o7c: grcg.counter = 0; crtc_o7e: counter + 1 & 3) and MAME
 *   (nec/pc9801.cpp grcg_w: tile_index = 0 on a mode write, ++ & 3 on a tile write): A b=33
 *   r=44 g=55 e=66, B b=55 r=22 g=33 e=44, C b=11 r=22 g=33 e=44 (a mode write keeps the tiles).
 *
 * /RMWT (the GRCG RMW store time by data and mask). Harness R rows, word store, DI += 2, n = 512
 *   in offsets 0000-0FFF, tile FF 00 FF 00: RMW0000 RMWFFFF RMW55AA (0x7C = C0, AX = the data),
 *   RMWC7 (0x7C = C7, plane E only, AX = 55AA) and TDW55AA (0x7C = 80) as the TDW control; each
 *   at _24A and _24V (sec_gvst.inc's phases: 640x400 at 24 kHz, the window 2 ms after the VSYNC
 *   fall or at its rise). NP2kai charges every GRCG store one MEMWAIT_GRCG whatever its data
 *   (mem/memvram.c RMWWR16, TDWWR16); MAME charges none. A data-dependent time on the Xe10 is
 *   the answer.
 *
 * /TCRC0 (the compare read under 0x7C = C0, timed). TCRC0 (0x7C = C0) and TCRW (0x7C = 80, the
 *   /GVST row) word loads, DI += 4, n = 512, tile FF 00 FF 00, at _24A and _31A (31 kHz: INT 18h
 *   AH=30h AL=0C BH=2x as /GVST). NP2kai reads plain VRAM under C0 (i386c/cpumem.c, the c0 row:
 *   memvram0_rd16) and the compare under 80 (memtcr0_rd16); MAME returns 0 under C0
 *   (upd7220_grcg_r compares only with mode bit 6 clear).
 *
 * /Q9A0 (todo/video/query-09a0-31khz.md). RAW: one 0x09A0 read with no index written here (the
 *   harness wrote 04 07 08 0A at start-up). Then q00 q04 q07 q08 q09 q0A q0B q0D in the as-found
 *   state (AF), at 31 kHz (M31: INT 18h AH=30h AL=0C BH=2x) and after each GDC clock setting there
 *   by 0x6A writes: C11 (83, 85), C10 (82, 85), C01 (83, 84), C00 (82, 84); BACK after the
 *   as-found mode is set again. NP2kai io/gdc.c gdc_i9a0: `ret |= (gdc.clock & 2)` at every
 *   index, q09 bit 0 = clock bit 0, q00 = FF, q0B = 01; 0x6A 82/83/84/85 clear or set clock bits 0
 *   and 1 (gdc_o6a). If 02 never appears, the OR is not the machine's; at some indices only, a
 *   per-index mask; q09 00 at C11, the machine does not hold clock bit 0.
 *
 * /FF1C (closed item mode-ff1-ank-kac (c)). Rows AF (as found), then after 0x68 <- 06 (bit 3
 *   clear), 07, 0B (bit 5 set), 0A: 0x68 read (p68), 0xA9 for code 0041 (A1 = 00, A3 = 41, A5 = row
 *   0-15), the CG window A400:0000-001F for that code, and 0xA9 for code 2056 (A1 = 20, A3 = 56)
 *   with A5 bit 5 set (k20) and clear (k00). Only CRC-32s are printed: a9 (16 rows), a9lo and
 *   a9hi (rows 0-7, 8-15), a9rep (rows 8-15 equal rows 0-7), win/wev (the window's odd/even
 *   bytes), winrep, k20, k00, and eq= (a9, win, wev, k20, k00 equal to AF's: 1). NP2kai ignores
 *   both bits on these paths (io/cgrom.c cgrom_ia9, cgwindowset): eq=11111 everywhere. MAME
 *   (nec/pc9801_v.cpp, the 0xA9 read) moves every 0xA9 read by KAC (pcg_offset bit 12) and
 *   ignores bit 3; its window follows bit 3 for a one-byte code (nec/pc9801.cpp
 *   pc9801rs_knjram_r, char_size) and KAC for rows 56/57.
 *
 * RESTORE: /PLNE /TILES bytes 0-15 of the four planes, the GRCG off and tile 0, 0x6A bit 0 from
 * query 04; /RMWT /TCRC0 GVRAM 0000-0FFF of the four planes (the buffer), the EGC and GRCG off,
 * AH=30h and the graphics display as found; /Q9A0 AH=30h as found (the BIOS sets the clock with
 * the mode), every query against its as-found answer; /FF1C 0x68 bits 3 and 5 from the as-found
 * read, 0xA1 0xA3 0xA5 as found. GVRAM plane E is put back only where it is mapped: in 8 colours
 * 0xE0000 reads nothing back, so a /RMWT or /TCRC0 store there stays (scribbled, as /GVST's).
 */
tc_plne:    .asciz "GVRAM 0-15 x4 planes(saved,restored) 0x6A=01/00(as found after) 0x7C=80,87,8E 0x7E E000:0008"
tc_tiles:   .asciz "GVRAM 0-15 x4 planes(saved,restored) 0x6A=01(as found after) 0x7C=80,00 0x7E"
tc_rmwt:    .asciz "GVRAM 0x0000-0x0FFF x4 planes(saved,restored) 0x7C=C0,C7,80 0x7E 0x6A=07,04,06 0xA6=00 INT18h AH=42/40/41"
tc_tcrc0:   .asciz "GVRAM 0x0000-0x0FFF x4 planes(saved,restored) 0x7C=C0,80 0x7E 0x6A=07,04,06 0xA6=00 INT18h AH=42/40/41, AH=30/31/0C then as found"
tc_q9a0:    .asciz "0x09A0 (index 00 04 07 08 09 0A 0B 0D) 0x6A=82/83/84/85 at 31 kHz INT18h AH=30/31/0C then as found"
tc_ff1c:    .asciz "0x68=06,07,0B,0A(bits 3 and 5 as found after) 0xA1 0xA3 0xA5(as found after)"
nm_plne:    .asciz "PLNE"
nm_tiles:   .asciz "TILES"
nm_rmwt:    .asciz "RMWT"
nm_tcrc0:   .asciz "TCRC0"
nm_q9a0:    .asciz "Q9A0"
nm_ff1c:    .asciz "FF1C"

/* ================================================================ timed rows (/RMWT /TCRC0) */
TPL kr_s0,  "mov ax, 0xA800; mov es, ax; xor di, di; mov eax, 0x00000000; xor bx, bx"
TPL kr_sf,  "mov ax, 0xA800; mov es, ax; xor di, di; mov eax, 0xFFFFFFFF; xor bx, bx"
TPL kr_s5,  "mov ax, 0xA800; mov es, ax; xor di, di; mov eax, 0x55AA55AA; xor bx, bx"
TPL kr_w16, "mov word ptr es:[di], ax"
TPL kr_r16, "mov bx, word ptr es:[di]"
TPL kr_a2,  "add di, 2; and di, 0x0FFF"
TPL kr_a4,  "add di, 4; and di, 0x0FFF"
kt_r0:
    CASE "RMW0000", "w", 512, 64, 8, kr_s0, kr_w16, kr_a2, v_nil, CF_BUF
    ENDTAB
kt_rf:
    CASE "RMWFFFF", "w", 512, 64, 8, kr_sf, kr_w16, kr_a2, v_nil, CF_BUF
    ENDTAB
kt_r5:
    CASE "RMW55AA", "w", 512, 64, 8, kr_s5, kr_w16, kr_a2, v_nil, CF_BUF
    ENDTAB
kt_rc7:
    CASE "RMWC7",   "w", 512, 64, 8, kr_s5, kr_w16, kr_a2, v_nil, CF_BUF
    ENDTAB
kt_t5:
    CASE "TDW55AA", "w", 512, 64, 8, kr_s5, kr_w16, kr_a2, v_nil, CF_BUF
    ENDTAB
kt_tc0:
    CASE "TCRC0",   "w", 512, 64, 8, kr_s0, kr_r16, kr_a4, v_nil, CF_BUF
    ENDTAB
kt_tcw:
    CASE "TCRW",    "w", 512, 64, 8, kr_s0, kr_r16, kr_a4, v_nil, CF_BUF
    ENDTAB
    .p2align 1
kr_rmwtab:  .word 0xC0, kt_r0, 0xC0, kt_rf, 0xC0, kt_r5, 0xC7, kt_rc7, 0x80, kt_t5, 0
kr_tcrtab:  .word 0xC0, kt_tc0, 0x80, kt_tcw, 0
kr_tff:     .byte 0xFF, 0x00, 0xFF, 0x00
kr_tpl:     .byte 0xF1, 0xCE, 0xAE, 0x9E
kr_tpl3:    .byte 0xF1, 0xCE, 0xAE, 0xC3
kr_pd:      .byte 0xF0, 0xCC, 0xAA, 0x96
kr_m3:      .byte 0x80, 0x87, 0x8E, 0
kr_sqa:     .byte 0x7C, 0x80, 0x7E, 0x11, 0x7E, 0x22, 0x7C, 0x80, 0x7E, 0x33, 0x7E, 0x44, 0x7E, 0x55, 0x7E, 0x66, 0
kr_sqb:     .byte 0x7C, 0x80, 0x7E, 0x11, 0x7E, 0x22, 0x7E, 0x33, 0x7E, 0x44, 0x7E, 0x55, 0
kr_sqc:     .byte 0x7C, 0x80, 0x7E, 0x11, 0x7E, 0x22, 0x7E, 0x33, 0x7E, 0x44, 0x7C, 0x00, 0x7C, 0x80, 0
kr_qi:      .byte 0x00, 0x04, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0D
kr_clk:     .byte 0x83, 0x85, 0x82, 0x85, 0x83, 0x84, 0x82, 0x84
kr_68w:     .byte 0x06, 0x07, 0x0B, 0x0A, 0
tg_kc16:    .asciz "C16"
tg_kc8:     .asciz "C8"
tg_ke8rd:   .asciz "E8RD"
tg_ktdw8:   .asciz "TDW8"
tg_ke8gr:   .asciz "E8GR"
tg_ka:      .asciz "A"
tg_kb:      .asciz "B"
tg_kc:      .asciz "C"
tg_kraw:    .asciz "RAW"
tg_kaf:     .asciz "AF"
tg_km31:    .asciz "M31"
tg_kback:   .asciz "BACK"
tg_kc11:    .asciz "C11"
tg_kc10:    .asciz "C10"
tg_kc01:    .asciz "C01"
tg_kc00:    .asciz "C00"
    .p2align 1
kr_ctg:     .word tg_kc11, tg_kc10, tg_kc01, tg_kc00
kr_sqs:     .word kr_sqa, tg_ka, kr_sqb, tg_kb, kr_sqc, tg_kc, 0
n_kpl:      .asciz "GVRAM_0_15"
n_kegc:     .asciz "EGC_OFF"
n_k68:      .asciz "P68"
n_ka1:      .asciz "PA1"
n_ka3:      .asciz "PA3"
n_ka5:      .asciz "PA5"
n_kq:       .asciz "Q9A0_"

/* kr_c16 / kr_c8: 0x6A <- 01 (16 colours, plane E mapped at 0xE0000) / 00 (8 colours) */
kr_c16:
    push    ax
    mov     al, 0x01
    out     0x6A, al
    pop     ax
    ret
kr_c8:
    push    ax
    mov     al, 0x00
    out     0x6A, al
    pop     ax
    ret

/* kr_c6a: 0x6A bit 0 back from query 04 as found (the harness's q_save) */
kr_c6a:
    push    ax
    mov     al, byte ptr [q_save+0]
    and     al, 1
    out     0x6A, al
    pop     ax
    ret

/* kr_tile: AL = mode -> 0x7C <- AL, then 0x7E <- the four bytes at SI */
kr_tile:
    push    ax
    push    cx
    push    si
    out     0x7C, al
    mov     cx, 4
1:  lodsb
    out     0x7E, al
    loop    1b
    pop     si
    pop     cx
    pop     ax
    ret

/* kq_pl: AL = op on bytes 0-15 of planes B R G E (GRCG off, 16 colours): 0 save to kr_sv,
 * 1 restore from it (EDX = the bytes that then differ), 2 fill with kr_pd, 3 dump, 4 zero. */
kq_pl:
    push    eax
    push    bx
    push    cx
    push    si
    push    di
    push    es
    mov     byte ptr [kr_op], al
    cmp     al, 1
    jne     1f
    xor     edx, edx
1:  xor     bx, bx
2:  mov     di, bx
    shr     di, 3
    and     di, 0xFFFE
    mov     es, word ptr [gm_segs + di]
    mov     di, bx
    and     di, 15
    jnz     3f
    cmp     byte ptr [kr_op], 3
    jne     3f
    call    out_sp
    push    bx
    shr     bx, 4
    mov     al, byte ptr [kr_pn + bx]
    pop     bx
    call    out_c
    mov     al, '='
    call    out_c
3:  mov     al, byte ptr [kr_op]
    cmp     al, 0
    jne     4f
    mov     al, byte ptr es:[di]
    mov     byte ptr [kr_sv + bx], al
    jmp     8f
4:  cmp     al, 1
    jne     5f
    mov     al, byte ptr [kr_sv + bx]
    mov     byte ptr es:[di], al
    cmp     al, byte ptr es:[di]
    je      8f
    inc     edx
    jmp     8f
5:  cmp     al, 2
    jne     6f
    push    bx
    shr     bx, 4
    mov     al, byte ptr [kr_pd + bx]
    pop     bx
    mov     byte ptr es:[di], al
    jmp     8f
6:  cmp     al, 4
    jne     7f
    mov     byte ptr es:[di], 0
    jmp     8f
7:  mov     al, byte ptr es:[di]
    call    out_x2
8:  inc     bx
    cmp     bx, 64
    jb      2b
    pop     es
    pop     di
    pop     si
    pop     cx
    pop     bx
    cmp     byte ptr [kr_op], 1
    jne     9f
    add     sp, 4                       /* EDX is the result: drop the saved EAX's slot only */
    mov     eax, edx
    ret
9:  pop     eax
    ret
kr_pn:      .ascii "BRGE"

/* kr_plrest: the planes' bytes 0-15 put back in 16 colours, a RESTORE line, 0x6A bit 0 as found */
kr_plrest:
    cmp     byte ptr [kr_psv], 0
    je      1f
    mov     byte ptr [kr_psv], 0
    mov     al, 0
    out     0x7C, al
    call    kr_c16
    mov     al, 1
    call    kq_pl
    mov     edx, eax
    xor     eax, eax
    mov     si, offset n_kpl
    mov     cx, 0x0204
    mov     bl, 3
    call    rs_line
1:  call    kr_c6a
    jmp     vc_q9chk

/* kr_cmp: AL = mode, SI = tag: the compare byte at A800:0000 -> X <SEC> <tag> m= b= */
kr_cmp:
    push    ax
    push    es
    cli
    push    si
    mov     si, offset kr_tl
    call    kr_tile
    pop     si
    mov     bx, 0xA800
    mov     es, bx
    mov     ah, byte ptr es:[0]
    mov     bl, al
    mov     al, 0
    out     0x7C, al
    sti
    call    mk_x
    PS      " m="
    mov     al, bl
    call    out_x2
    PS      " b="
    mov     al, ah
    call    out_x2
    call    out_nl
    pop     es
    pop     ax
    ret

/* kr_m3row: SI = tag: kr_cmp under 80, 87, 8E (row_mark first) */
kr_m3row:
    push    si
    mov     ax, 0x007C
    call    row_mark
    pop     si
    mov     di, offset kr_m3
1:  mov     al, byte ptr [di]
    test    al, al
    jz      2f
    call    kr_cmp
    inc     di
    jmp     1b
2:  ret

/* kr_settl: SI = four tile bytes -> kr_tl */
kr_settl:
    push    eax
    mov     eax, dword ptr [si]
    mov     dword ptr [kr_tl], eax
    pop     eax
    ret

/* ================================================================ /PLNE */
sec_plne:
    mov     si, offset nm_plne
    mov     eax, WD_10S
    mov     bx, offset kr1_exit
    call    sec_begin
    mov     byte ptr [kr_psv], 0
    mov     si, offset k_STATE
    call    info_start
    PS      "plne d=F0,CC,AA,96 tile=F1,CE,AE,9E q04="
    mov     al, 0x04
    call    query9a0
    call    out_x2
    call    out_nl
    mov     al, 0
    out     0x7C, al
    call    kr_c16
    mov     al, 0
    call    kq_pl
    mov     byte ptr [kr_psv], 1
    mov     al, 2
    call    kq_pl
    mov     si, offset kr_tpl
    call    kr_settl
    mov     si, offset tg_kc16
    call    kr_m3row
    call    kr_c8
    mov     si, offset tg_kc8
    call    kr_m3row
    /* E8RD: E000:0000 read with the GRCG off, 8 colours */
    mov     si, offset tg_ke8rd
    mov     ax, 0xFFFF
    call    row_mark
    push    es
    mov     ax, 0xE000
    mov     es, ax
    mov     ah, byte ptr es:[0]
    pop     es
    mov     si, offset tg_ke8rd
    call    mk_x
    PS      " b="
    mov     al, ah
    call    out_x2
    call    out_nl
    /* TDW8: tile E = C3 in 8 colours, a TDW byte store at A800:0004 */
    mov     si, offset tg_ktdw8
    mov     ax, 0x007C
    call    row_mark
    push    es
    cli
    mov     al, 0x80
    mov     si, offset kr_tpl3
    call    kr_tile
    mov     ax, 0xA800
    mov     es, ax
    mov     byte ptr es:[4], 0x0F
    mov     al, 0
    out     0x7C, al
    sti
    pop     es
    call    kr_c16
    mov     si, offset tg_ktdw8
    call    mk_x
    mov     al, 3
    call    kq_pl
    call    out_nl
    /* E8GR: 8 colours, the GRCG through 0xE0000: a compare read at 0000, a TDW store at 0008 */
    mov     al, 2
    call    kq_pl
    call    kr_c8
    mov     si, offset tg_ke8gr
    mov     ax, 0x007C
    call    row_mark
    push    es
    cli
    mov     al, 0x80
    mov     si, offset kr_tpl3
    call    kr_tile
    mov     ax, 0xE000
    mov     es, ax
    mov     ah, byte ptr es:[0]
    mov     byte ptr es:[8], 0x0F
    mov     al, 0
    out     0x7C, al
    sti
    pop     es
    call    kr_c16
    mov     si, offset tg_ke8gr
    call    mk_x
    PS      " b="
    mov     al, ah
    call    out_x2
    mov     al, 3
    call    kq_pl
    call    out_nl
kr1_exit:
    call    sec_disarm
    call    vc_grcg0
    call    kr_plrest
    call    sec_end
    ret

/* ================================================================ /TILES */
sec_tiles:
    mov     si, offset nm_tiles
    mov     eax, WD_10S
    mov     bx, offset kr2_exit
    call    sec_begin
    mov     byte ptr [kr_psv], 0
    mov     si, offset k_STATE
    call    info_start
    PS      "tiles store=0F@4 q04="
    mov     al, 0x04
    call    query9a0
    call    out_x2
    call    out_nl
    mov     al, 0
    out     0x7C, al
    call    kr_c16
    mov     al, 0
    call    kq_pl
    mov     byte ptr [kr_psv], 1
    mov     bx, offset kr_sqs
1:  mov     si, word ptr [bx]
    test    si, si
    jz      kr2_exit
    mov     al, 4
    call    kq_pl
    push    bx
    push    si
    mov     si, word ptr [bx+2]
    mov     ax, 0x007E
    call    row_mark
    pop     si
    push    es
    cli
2:  lodsb
    test    al, al
    jz      3f
    movzx   dx, al
    lodsb
    out     dx, al
    jmp     2b
3:  mov     ax, 0xA800
    mov     es, ax
    mov     byte ptr es:[4], 0x0F
    mov     al, 0
    out     0x7C, al
    sti
    pop     es
    pop     bx
    mov     si, word ptr [bx+2]
    call    mk_x
    push    es
    xor     di, di
4:  mov     es, word ptr [gm_segs + di]
    call    out_sp
    mov     si, di
    shr     si, 1
    mov     al, byte ptr [kr_pn + si]
    or      al, 0x20                    /* b= r= g= e= */
    call    out_c
    mov     al, '='
    call    out_c
    mov     al, byte ptr es:[4]
    call    out_x2
    add     di, 2
    cmp     di, 8
    jb      4b
    pop     es
    call    out_nl
    add     bx, 4
    jmp     1b
kr2_exit:
    call    sec_disarm
    call    vc_grcg0
    call    kr_plrest
    call    sec_end
    ret

/* ================================================================ /RMWT and /TCRC0 */
/* kr_tlist: SI = {mode, case table} pairs: each table under its mode, tile FF 00 FF 00 */
kr_tlist:
    push    si
1:  mov     ax, word ptr [si]
    test    ax, ax
    jz      2f
    push    si
    mov     si, offset kr_tff
    call    kr_tile
    pop     si
    push    si
    mov     si, word ptr [si+2]
    call    vc_list
    pop     si
    call    vc_rearm
    add     si, 4
    jmp     1b
2:  mov     al, 0
    out     0x7C, al
    pop     si
    ret

/* kr_tbeg: the timed sections' start: CF = no buffer (skipped). GVRAM 0000-0FFF saved, EGC and
 * GRCG off, page 0, mode and display saved, STATE, 640x400 on. */
kr_tbeg:
    mov     byte ptr [kr_gsv], 0
    mov     byte ptr [vc_msw], 0
    mov     byte ptr [vc_gdisp], 0
    mov     byte ptr [vc_ph], 0
    mov     word ptr [vc_to], 0
    mov     word ptr [tag_sfx], 0
    cmp     word ptr [buf_seg], 0
    jne     1f
    mov     si, offset rs_gbuf
    call    skip_line
    stc
    ret
1:  mov     al, 0
    call    gs_gv
    mov     byte ptr [kr_gsv], 1
    call    gs_egcoff
    mov     al, 0
    out     0xA6, al
    call    vc_msave
    call    vc_gsave
    mov     si, offset k_STATE
    call    info_start
    PS      "as_found q04="
    mov     al, 0x04
    call    query9a0
    call    out_x2
    call    vc_mstate
    call    out_nl
    call    vc_g400
    clc
    ret

/* kr_tend: the timed sections' put-back */
kr_tend:
    mov     byte ptr [vc_ph], 0
    mov     word ptr [tag_sfx], 0
    call    vc_grcg0
    call    gs_egcoff
    mov     si, offset n_kegc
    xor     eax, eax
    call    rs_default
    call    vc_mrest
    call    vc_grest
    cmp     byte ptr [kr_gsv], 0
    je      1f
    mov     byte ptr [kr_gsv], 0
    mov     al, 1
    call    gs_gv
    mov     si, offset n_ggv
    xor     eax, eax
    mov     cx, 0x0204
    mov     bl, 3
    call    rs_line
1:  mov     si, offset k_I
    call    info_start
    PS      "sync_to="
    movzx   eax, word ptr [vc_to]
    call    out_d
    jmp     out_nl

sec_rmwt:
    mov     si, offset nm_rmwt
    mov     eax, WD_20S
    mov     bx, offset kr3_exit
    call    sec_begin
    call    kr_tbeg
    jc      kr3_exit
    mov     byte ptr [vc_ph], 1
    mov     word ptr [tag_sfx], offset sfx_g24a
    mov     si, offset kr_rmwtab
    call    kr_tlist
    mov     byte ptr [vc_ph], 2
    mov     word ptr [tag_sfx], offset sfx_g24v
    mov     si, offset kr_rmwtab
    call    kr_tlist
kr3_exit:
    call    sec_disarm
    call    kr_tend
    call    sec_end
    ret

sec_tcrc0:
    mov     si, offset nm_tcrc0
    mov     eax, WD_20S
    mov     bx, offset kr4_exit
    call    sec_begin
    call    kr_tbeg
    jc      kr4_exit
    mov     byte ptr [vc_ph], 1
    mov     word ptr [tag_sfx], offset sfx_g24a
    mov     si, offset kr_tcrtab
    call    kr_tlist
    mov     byte ptr [vc_ph], 0
    mov     word ptr [tag_sfx], 0
    cmp     word ptr [vc_al], 0xFFFF
    jne     1f
    mov     si, offset rs_vnoah31
    call    skip_line
    jmp     kr4_exit
1:  mov     al, 0x0C
    mov     bh, byte ptr [vc_bh0]
    and     bh, 0x01
    or      bh, 0x20
    mov     si, offset md_g31
    call    vc_mset
    jnc     2f
    mov     si, offset rs_gm31
    call    skip_line
    jmp     kr4_exit
2:  call    vc_g400
    mov     byte ptr [vc_ph], 1
    mov     word ptr [tag_sfx], offset sfx_g31a
    mov     si, offset kr_tcrtab
    call    kr_tlist
kr4_exit:
    call    sec_disarm
    call    kr_tend
    call    sec_end
    ret

/* ================================================================ /Q9A0 */
/* kr_q8: SI = tag -> X Q9A0 <tag> q00= .. q0D=; the answers to kr_qv */
kr_q8:
    push    si
    mov     ax, 0x09A0
    call    row_mark
    pop     si
    call    mk_x
    xor     bx, bx
1:  PS      " q"
    mov     al, byte ptr [kr_qi + bx]
    call    out_x2
    mov     al, '='
    call    out_c
    mov     al, byte ptr [kr_qi + bx]
    call    query9a0
    mov     byte ptr [kr_qv + bx], al
    call    out_x2
    inc     bx
    cmp     bx, 8
    jb      1b
    jmp     out_nl

sec_q9a0:
    mov     si, offset nm_q9a0
    mov     eax, WD_20S
    mov     bx, offset kr5_exit
    call    sec_begin
    mov     byte ptr [vc_msw], 0
    mov     byte ptr [kr_qsv], 0
    mov     si, offset tg_kraw
    mov     ax, 0x09A0
    call    row_mark
    mov     dx, 0x09A0
    in      al, dx
    mov     si, offset tg_kraw
    call    mk_x
    PS      " r="
    call    out_x2
    call    out_nl
    call    vc_msave
    mov     si, offset k_STATE
    call    info_start
    PS      "as_found"
    call    vc_mstate
    call    out_nl
    mov     si, offset tg_kaf
    call    kr_q8
    mov     eax, dword ptr [kr_qv]
    mov     dword ptr [kr_qa], eax
    mov     eax, dword ptr [kr_qv+4]
    mov     dword ptr [kr_qa+4], eax
    mov     byte ptr [kr_qsv], 1
    cmp     word ptr [vc_al], 0xFFFF
    jne     1f
    mov     si, offset rs_vnoah31
    call    skip_line
    jmp     kr5_exit
1:  mov     al, 0x0C
    mov     bh, byte ptr [vc_bh0]
    and     bh, 0x01
    or      bh, 0x20
    mov     si, offset md_g31
    call    vc_mset
    jnc     2f
    mov     si, offset rs_gm31
    call    skip_line
    jmp     kr5_exit
2:  mov     si, offset tg_km31
    call    kr_q8
    xor     bx, bx
3:  mov     si, word ptr [kr_ctg + bx]
    mov     ax, 0x006A
    call    row_mark
    mov     al, byte ptr [kr_clk + bx]
    out     0x6A, al
    mov     al, byte ptr [kr_clk + bx + 1]
    out     0x6A, al
    mov     eax, T_10MS
    call    vc_wait
    mov     si, word ptr [kr_ctg + bx]
    push    bx
    call    kr_q8
    pop     bx
    call    vc_rearm
    add     bx, 2
    cmp     bx, 8
    jb      3b
kr5_exit:
    call    sec_disarm
    call    vc_mrest
    cmp     byte ptr [kr_qsv], 0
    je      5f
    mov     byte ptr [kr_qsv], 0
    mov     si, offset tg_kback
    call    kr_q8
    xor     bx, bx
4:  push    bx
    mov     si, offset n_kq
    call    kr_qname
    movzx   eax, byte ptr [kr_qa + bx]
    movzx   edx, byte ptr [kr_qv + bx]
    mov     si, offset kr_qn
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    pop     bx
    inc     bx
    cmp     bx, 8
    jb      4b
5:  call    vc_q9chk
    call    sec_end
    ret

/* kr_qname: BX = index into kr_qi -> kr_qn = "Q9A0_<hh>" */
kr_qname:
    push    eax
    mov     eax, dword ptr [n_kq]
    mov     dword ptr [kr_qn], eax
    mov     al, byte ptr [n_kq+4]
    mov     byte ptr [kr_qn+4], al
    mov     al, byte ptr [kr_qi + bx]
    push    ax
    shr     al, 4
    call    kr_hexc
    mov     byte ptr [kr_qn+5], al
    pop     ax
    and     al, 15
    call    kr_hexc
    mov     byte ptr [kr_qn+6], al
    mov     byte ptr [kr_qn+7], 0
    pop     eax
    ret
kr_hexc:                                /* AL = nibble -> its hex digit */
    add     al, '0'
    cmp     al, '9'
    jbe     1f
    add     al, 7
1:  ret

/* ================================================================ /FF1C */
/* kr_crc: SI = bytes, CX = count -> EAX = CRC-32 (reflected EDB88320, init and xorout FFFFFFFF) */
kr_crc:
    push    cx
    push    dx
    push    si
    mov     eax, 0xFFFFFFFF
1:  xor     al, byte ptr [si]
    inc     si
    mov     dx, 8
2:  shr     eax, 1
    jnc     3f
    xor     eax, 0xEDB88320
3:  dec     dx
    jnz     2b
    loop    1b
    not     eax
    pop     si
    pop     dx
    pop     cx
    ret

/* kr_cgsel: AL = A1, AH = A3, BL = A5 (A1, A3, A5 in that order) */
kr_cgsel:
    out     0xA1, al
    xchg    al, ah
    out     0xA3, al
    xchg    al, ah
    xchg    al, bl
    out     0xA5, al
    xchg    al, bl
    out     0x5F, al
    ret

/* kr_a9x16: AL = A1, AH = A3, BL = A5 bit 5, DI = 16 bytes <- 0xA9 at rows 0-15 */
kr_a9x16:
    push    cx
    xor     cx, cx
1:  push    bx
    or      bl, cl
    call    kr_cgsel
    pop     bx
    push    ax
    in      al, 0xA9
    mov     byte ptr [di], al
    pop     ax
    inc     di
    inc     cx
    cmp     cx, 16
    jb      1b
    pop     cx
    ret

/* kr_cgread: kq_b[0..15] 0xA9 code 0041, [16..31] window odd bytes, [32..47] even bytes,
 * [48..63] 0xA9 code 2056 A5 bit 5 set, [64..79] clear */
kr_cgread:
    pushad
    push    es
    cli
    mov     di, offset kq_b
    mov     ax, 0x4100
    xor     bl, bl
    call    kr_a9x16
    xor     bx, bx
    call    kr_cgsel
    mov     ax, 0xA400
    mov     es, ax
    xor     si, si
1:  mov     al, byte ptr es:[si+1]
    mov     byte ptr [kq_b + 16 + bx], al
    mov     al, byte ptr es:[si]
    mov     byte ptr [kq_b + 32 + bx], al
    add     si, 2
    inc     bx
    cmp     bx, 16
    jb      1b
    mov     di, offset kq_b + 48
    mov     ax, 0x5620
    mov     bl, 0x20
    call    kr_a9x16
    mov     ax, 0x5620
    xor     bl, bl
    call    kr_a9x16
    sti
    pop     es
    popad
    ret

/* kr_rep: SI = 16 bytes -> AL = 1 when bytes 8-15 equal bytes 0-7 */
kr_rep:
    mov     eax, dword ptr [si]
    cmp     eax, dword ptr [si+8]
    jne     1f
    mov     eax, dword ptr [si+4]
    cmp     eax, dword ptr [si+12]
    jne     1f
    mov     al, 1
    ret
1:  mov     al, 0
    ret

/* kr_pcrc: SI = key, DI = bytes, CX = count -> " key=CRC" */
kr_pcrc:
    call    out_sp
    call    out_s
    mov     al, '='
    call    out_c
    mov     si, di
    call    kr_crc
    jmp     out_x8

/* kr_ffrow: SI = tag: read, X FF1C <tag> p68= a9= ..., eq= against kr_base */
kr_ffrow:
    push    si
    mov     ax, 0x00A9
    call    row_mark
    call    kr_cgread
    pop     si
    call    mk_x
    PS      " p68="
    in      al, 0x68
    call    out_x2
    mov     cx, 16
    mov     di, offset kq_b
    mov     si, offset kr_na9
    call    kr_pcrc
    mov     cx, 8
    mov     si, offset kr_na9l
    call    kr_pcrc
    mov     di, offset kq_b + 8
    mov     si, offset kr_na9h
    call    kr_pcrc
    PS      " a9rep="
    mov     si, offset kq_b
    call    kr_rep
    call    out_nib
    mov     cx, 16
    mov     di, offset kq_b + 16
    mov     si, offset kr_nwin
    call    kr_pcrc
    mov     di, offset kq_b + 32
    mov     si, offset kr_nwev
    call    kr_pcrc
    PS      " winrep="
    mov     si, offset kq_b + 16
    call    kr_rep
    call    out_nib
    mov     di, offset kq_b + 48
    mov     si, offset kr_nk20
    call    kr_pcrc
    mov     di, offset kq_b + 64
    mov     si, offset kr_nk00
    call    kr_pcrc
    PS      " eq="
    xor     bx, bx
1:  mov     si, bx
    mov     cx, 16
    mov     al, 1
2:  mov     ah, byte ptr [kq_b + si]
    cmp     ah, byte ptr [kr_base + si]
    je      3f
    mov     al, 0
3:  inc     si
    loop    2b
    call    out_nib
    add     bx, 16
    cmp     bx, 80
    jb      1b
    jmp     out_nl
kr_na9:     .asciz "a9"
kr_na9l:    .asciz "a9lo"
kr_na9h:    .asciz "a9hi"
kr_nwin:    .asciz "win"
kr_nwev:    .asciz "wev"
kr_nk20:    .asciz "k20"
kr_nk00:    .asciz "k00"

sec_ff1c:
    mov     si, offset nm_ff1c
    mov     eax, WD_10S
    mov     bx, offset kr6_exit
    call    sec_begin
    mov     byte ptr [kr_fsv], 0
    mov     byte ptr [kr_f68], 0
    in      al, 0x68
    mov     byte ptr [kr_68], al
    in      al, 0xA1
    mov     byte ptr [kr_cg], al
    in      al, 0xA3
    mov     byte ptr [kr_cg+1], al
    in      al, 0xA5
    mov     byte ptr [kr_cg+2], al
    mov     byte ptr [kr_fsv], 1
    mov     si, offset k_STATE
    call    info_start
    PS      "ff1c p68="
    mov     al, byte ptr [kr_68]
    call    out_x2
    PS      " a1="
    mov     al, byte ptr [kr_cg]
    call    out_x2
    PS      " a3="
    mov     al, byte ptr [kr_cg+1]
    call    out_x2
    PS      " a5="
    mov     al, byte ptr [kr_cg+2]
    call    out_x2
    call    out_nl
    mov     si, offset tg_kaf
    call    kr_ffrow
    mov     si, offset kq_b
    mov     di, offset kr_base
    mov     cx, 80
1:  lodsb
    mov     byte ptr [di], al
    inc     di
    loop    1b
    mov     byte ptr [kr_f68], 1
    mov     bx, offset kr_68w
2:  mov     al, byte ptr [bx]
    test    al, al
    jz      kr6_exit
    out     0x68, al
    mov     byte ptr [kr_wt], 'W'
    push    ax
    shr     al, 4
    call    kr_hexc
    mov     byte ptr [kr_wt+1], al
    pop     ax
    and     al, 15
    call    kr_hexc
    mov     byte ptr [kr_wt+2], al
    mov     byte ptr [kr_wt+3], 0
    push    bx
    mov     si, offset kr_wt
    call    kr_ffrow
    pop     bx
    inc     bx
    jmp     2b
kr6_exit:
    call    sec_disarm
    cmp     byte ptr [kr_f68], 0
    je      1f
    mov     byte ptr [kr_f68], 0
    mov     al, byte ptr [kr_68]        /* bit 3 and bit 5 as the as-found read shows them */
    shr     al, 3
    and     al, 1
    or      al, 0x06
    out     0x68, al
    mov     al, byte ptr [kr_68]
    shr     al, 5
    and     al, 1
    or      al, 0x0A
    out     0x68, al
    mov     dx, 0x68
    mov     al, byte ptr [kr_68]
    mov     si, offset n_k68
    call    rs_port8
1:  cmp     byte ptr [kr_fsv], 0
    je      2f
    mov     byte ptr [kr_fsv], 0
    mov     al, byte ptr [kr_cg]
    out     0xA1, al
    mov     al, byte ptr [kr_cg+1]
    out     0xA3, al
    mov     al, byte ptr [kr_cg+2]
    out     0xA5, al
    mov     dx, 0xA1
    mov     al, byte ptr [kr_cg]
    mov     si, offset n_ka1
    call    rs_port8
    mov     dx, 0xA3
    mov     al, byte ptr [kr_cg+1]
    mov     si, offset n_ka3
    call    rs_port8
    mov     dx, 0xA5
    mov     al, byte ptr [kr_cg+2]
    mov     si, offset n_ka5
    call    rs_port8
2:  call    sec_end
    ret

    VARS
kr_op:      .byte 0
kr_psv:     .byte 0
kr_gsv:     .byte 0
kr_qsv:     .byte 0
kr_fsv:     .byte 0
kr_f68:     .byte 0
kr_68:      .byte 0
kr_cg:      .byte 0, 0, 0
kr_wt:      .byte 0, 0, 0, 0
kr_qn:      .space 8
    .p2align 2
kr_tl:      .long 0
kr_qv:      .space 8
kr_qa:      .space 8
kr_sv:      .space 64
kq_b:       .space 80
kr_base:    .space 80
    ENDVARS
