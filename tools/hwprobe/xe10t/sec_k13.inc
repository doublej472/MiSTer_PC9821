/* sec_k13.inc - XE10S.COM (l_s_tab.inc): kit 13's new rows, each section its own keyword so the
 * unattended kit (tools/hwprobe/xe10kit13/mkkit13.py) runs one per boot and a hang names it.
 * Press no key while /KLAMP runs. Every section restores what it writes and prints RESTORE lines.
 *
 * /EGCF (todo/capture-pending/xe10-io-timing-egc.md (a), (b)): harness R rows of 1024 accesses
 *   with their own control. In each state the even EGC file reads R8_04A0..R8_04AE and the drift
 *   check W8_005F, tag suffix <port><state>, after a STATE line with the 0x9A0 queries 04 07 08:
 *     A  as found (the first touch of the boot: the kit runs /EGCF straight after a reboot)
 *     B  0x6A, 0x7C, 0xA6 <- 00        C  EGC off, GRCG off, page 0 (6A 07 04 06, 7C 00, A6 00)
 *     D  0x6A <- 07                    E  0x6A <- 07, 05, 0x7C <- 00
 *     F  the EGC on (6A 07 05, 7C 80, 6A 06) with its registers 4A0..4AE written (6A 07 .. 06)
 *     G  C again
 *   then, in G: KOOB_3 (`out` 0xA3 then 0xA4, as XE10W's IOOB_3, sec_misal2.inc) and KCGSEL
 *   (0xA1 <- 21, 0xA3 <- 24, as XE10T's CGSEL, sec_gfx.inc), the byte-write pairs of (b); last
 *   W32_0000 (`out dx, eax` = 0A 0A imr imr: OCW3 IRR, the IMR as found, the same bytes if the odd
 *   ports alias the even ones) and W32_005C (00 00 00 00). No 0x4A0/0x4A1 alternation and no word
 *   read at 0x4A0 (sec_io.inc's header: the suspects of the first XE10T /ALL freeze).
 *   RESTORE: the EGC registers (defaults), EGC/GRCG off, page 0, 0x6A bit 0 from query 04,
 *   0xA1/0xA3 as found, 0xA4 <- 00, the IMR as found.
 *
 * /P43B (todo/capture-pending/port-043b-bit3.md steps 1-2): nothing is written. RAW: 65536
 *   back-to-back reads of 0x043B under cli: `clr` reads with bit 3 clear, `chg` value changes,
 *   `run0`/`run1` the longest runs with bit 3 clear / set, `v=` every value read with its count.
 *   VS: 16384 reads, each with 0x60 (bit 5 = the text GDC's VSYNC) and PIT channel 0 latched:
 *   `c0/n0`, `c1/n1` bit-3-clear count per sync state, `oct=` clear/total per eighth of the count.
 *
 * /PITX (closed item pit-mode3-count-1, BCD counting, a count or latch written to a
 *   running counter, todo/capture-pending/irq0-control-word.md): PIT channel 0
 *   only, IF = 0 for each row, master IMR bit 0 set for the section (bit 0 cleared only inside
 *   IRQ0CW). OBS rows (PM3C1 36/01 00, PM3L1 16/01, PM2C1 34/01 00, PM3C2 36/02 00, PBCD 35/00 10):
 *   `cnt=` twelve latched counts, `st=` the E2 read-back status, then for 100 ms of ARTIC the times
 *   (ticks from the start) of the first six OUT changes `oc=` and count reloads `wr=`, `it=` samples.
 *   PRL3: 36 with 1000h running, at an OUT rise 0x71 <- 80 (2080h's low byte): `oc=` six OUT
 *   changes, `st=`; then 0x71 <- 20: the same (PRL3L, PRL3H). PRL0: 30 with 1000h running, 0x71 <- 00
 *   (low byte alone), counts c1, c2 13 ARTIC ticks apart, `st`, then 0x71 <- 10, c3, st2.
 *   PLAT: 30 with 1000h running, latch, 13 ticks, latch again, read (v1); latch and read (v2); E2,
 *   0x77 <- 30, E2, then two 0x71 reads (s1, s2). IRQ0CW: IMR bit 0 clear; 36 with 1000h: wait for
 *   IRR bit 0 (pre); 0x77 <- 30, IRR (a); 0x71 <- 00, 10, IRR (b); 600 ticks later IRR (c); 36 with
 *   1000h again, wait for OUT high and IRR bit 0 (dpre), 0x77 <- 36, IRR (d).
 *   RESTORE: channel 0 in mode 0 at CAL's modulus (mk_pitdef), the master IMR as found.
 *
 * /PECHO (the write echo of 0x0149, 0x0436, 0xA4, 0xA6 and 0x70-0x7A;
 *   the port 0x37 mode word): under cli per port, the as-found read, each value
 *   written and read back, the as-found value written back and read (`back=`): 0x0149 and 0x0436
 *   (00 5A A5 FF), 0xA4 and 0xA6 (00 01 FE FF), 0x70-0x7A even (00 1F 20 3F E0 FF). M37: 0x35 read,
 *   0x37 <- 92 (the 8255 mode word, as RBOOT and WIN.COM write it), 0x35 read, every port C bit
 *   put back through 0x37 bit set/reset, 0x35 read.
 *
 * /KLAMP (the 0x9D lamp bits in the 0x9D 60 query): IRQ1 masked, the 8251 at 17 as /KBDK
 *   (sec_kbdk.inc), then 9D 60 (as found), and for 71 72 74 78 7F: 9D <v>, 9D 60; last 9D with
 *   70 | the as-found lamp bits, 9D 60. RESTORE as /KBDK: 0x43 <- 3A 32 16, drained, IRQ1 as found.
 */
tc_egcf:    .asciz "W: 6A (00 07 04 05 06, 01 if analogue), 7C (00 80), A6 00, 4A0-4AE (EGC regs, defaults after), A1/A3 (21 24 00, as found after), A4 00, 5F, 00/02 (0A, IMR as found), 5C-5F (00)"
tc_p43b:    .asciz "R: 043B 60, PIT ch0 latch (77 <- 00); nothing else written"
tc_pitx:    .asciz "W: 77 71 (PIT ch0; mode 0 at the CAL modulus after), IMR_M bit 0 (as found after), OCW3 0A"
tc_pecho:   .asciz "W: 0149 0436 (00 5A A5 FF), A4 A6 (00 01 FE FF), 70-7A even (00 1F 20 3F E0 FF), each as found after; 37 (92, port C bits back)"
tc_klamp:   .asciz "W: 43 (17, then 3A 32 16), 41 (9D, 60 71 72 74 78 7F, the as-found lamps), IMR_M bit 1"
nm_egcf:    .asciz "EGCF"
nm_p43b:    .asciz "P43B"
nm_pitx:    .asciz "PITX"
nm_pecho:   .asciz "PECHO"
nm_klamp:   .asciz "KLAMP"

/* ================================================================ /EGCF */
TPL ke_set,   "mov dx, word ptr [cur_port]; mov ax, word ptr [cur_val]"
TPL ke_set32, "mov dx, word ptr [cur_port]; mov eax, dword ptr [ke_v32]"
TPL ke_in8,   "in al, dx"
TPL ke_out8,  "out dx, al"
TPL ke_out32, "out dx, eax"
TPL ke_nil,   ""
TPL ke_ow3,   "mov dx, 0xA3; xor ax, ax"
TPL ke_outb2, "out dx, al; inc dx; out dx, al; dec dx"
TPL ke_cgsel, "mov al, 0x21; out 0xA1, al; mov al, 0x24; out 0xA3, al"
ke_dr8:
    CASE "R8_",    "io",  1024, 128, 8, ke_set,   ke_in8,   ke_nil, ke_nil
ke_dw8:
    CASE "W8_",    "io",  1024, 128, 8, ke_set,   ke_out8,  ke_nil, ke_nil
ke_dw32:
    CASE "W32_",   "io",  1024, 128, 8, ke_set32, ke_out32, ke_nil, ke_nil
ke_doob:
    CASE "KOOB_3", "io",  1024, 128, 8, ke_ow3,   ke_outb2, ke_nil, ke_nil
ke_dcg:
    CASE "KCGSEL", "sel", 1024, 128, 8, ke_nil,   ke_cgsel, ke_nil, ke_nil
ke_regs:    .word 0xFFF0, 0x00FF, 0x3100, 0x0009, 0xFFFF, 0x0000, 0x000F
ke_rports:  .word 0x04A0, 0x04A2, 0x04A4, 0x04A6, 0x04A8, 0x04AC, 0x04AE
ke_negc:    .asciz "EGC_REGS"
ke_nmode:   .asciz "EGC_GRCG_PAGE_OFF"
ke_n6a:     .asciz "P6A_ANALOGUE"
ke_na1:     .asciz "PA1"
ke_na3:     .asciz "PA3"
ke_na4:     .asciz "PA4_PAGE"

/* ke_row: AX = port, BX = descriptor -> ROW line and the R row, tag <tag><port><state> */
ke_row:
    pushad
    mov     word ptr [cur_port], ax
    mov     dword ptr [tmp_name], 0
    xchg    al, ah
    call    hex2_to_tmp
    xchg    al, ah
    call    hex2_to_tmp
    mov     eax, dword ptr [tmp_name]
    mov     dword ptr [ke_sfx], eax
    mov     al, byte ptr [ke_st]
    mov     byte ptr [ke_sfx+4], al
    mov     byte ptr [ke_sfx+5], 0
    mov     word ptr [tag_sfx], offset ke_sfx
    mov     si, word ptr [bx+CD_TAG]
    mov     ax, word ptr [cur_port]
    call    row_mark
    mov     si, bx
    call    run_case
    mov     word ptr [tag_sfx], 0
    popad
    ret

/* ke_one: BX = descriptor -> ROW line and the R row, no suffix */
ke_one:
    pushad
    mov     word ptr [tag_sfx], 0
    mov     si, word ptr [bx+CD_TAG]
    mov     ax, 0xFFFF
    call    row_mark
    mov     si, bx
    call    run_case
    popad
    ret

/* ke_state: AL = the state letter -> STATE line, the eight even reads and W8_005F */
ke_state:
    mov     byte ptr [ke_st], al
    call    mk_rearm
    mov     si, offset k_STATE
    call    info_start
    PS      "state="
    mov     al, byte ptr [ke_st]
    call    out_c
    PS      " q04="
    mov     al, 0x04
    call    query9a0
    call    out_x2
    PS      " q07="
    mov     al, 0x07
    call    query9a0
    call    out_x2
    PS      " q08="
    mov     al, 0x08
    call    query9a0
    call    out_x2
    call    out_nl
    mov     cx, 8
    mov     ax, 0x04A0
1:  mov     bx, offset ke_dr8
    call    ke_row
    add     ax, 2
    loop    1b
    mov     word ptr [cur_val], 0
    mov     ax, 0x005F
    mov     bx, offset ke_dw8
    jmp     ke_row

ke_off:                                 /* EGC off, GRCG off, access page 0 (sec_gfx.inc gfx_off) */
    mov     al, 0
    out     0x7C, al
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x04
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    mov     al, 0
    out     0xA6, al
    ret

ke_egcregs:                             /* 4A0..4AE (but 4AA) <- ke_regs under the write enable */
    push    si
    push    di
    mov     al, 0x07
    out     0x6A, al
    mov     si, offset ke_regs
    mov     di, offset ke_rports
    mov     cx, 7
1:  mov     dx, word ptr [di]
    mov     ax, word ptr [si]
    out     dx, ax
    add     si, 2
    add     di, 2
    loop    1b
    mov     al, 0x06
    out     0x6A, al
    pop     di
    pop     si
    ret

ke_egcon:                               /* the EGC on (master.lib's sequence, sec_gfx.inc egc_on) */
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x05
    out     0x6A, al
    mov     al, 0x80
    out     0x7C, al
    mov     al, 0x06
    out     0x6A, al
    jmp     ke_egcregs

sec_egcf:
    mov     si, offset nm_egcf
    mov     eax, WD_60S
    mov     bx, offset ke_exit
    call    sec_begin
    mov     byte ptr [ke_w], 1
    in      al, 0xA1
    mov     byte ptr [ke_a1], al
    in      al, 0xA3
    mov     byte ptr [ke_a3], al
    mov     al, 'A'
    call    ke_state
    cli
    xor     al, al
    out     0x6A, al
    out     0x7C, al
    out     0xA6, al
    sti
    mov     al, 'B'
    call    ke_state
    call    ke_off
    mov     al, 'C'
    call    ke_state
    mov     al, 0x07
    out     0x6A, al
    mov     al, 'D'
    call    ke_state
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x05
    out     0x6A, al
    xor     al, al
    out     0x7C, al
    mov     al, 'E'
    call    ke_state
    call    ke_egcon
    mov     al, 'F'
    call    ke_state
    call    ke_off
    mov     al, 'G'
    call    ke_state
    call    mk_rearm
    mov     bx, offset ke_doob
    call    ke_one
    mov     bx, offset ke_dcg
    call    ke_one
    in      al, 0x02
    movzx   eax, al
    mov     ah, al
    shl     eax, 16
    mov     ax, 0x0A0A
    mov     dword ptr [ke_v32], eax
    mov     ax, 0x0000
    mov     bx, offset ke_dw32
    call    ke_row
    mov     dword ptr [ke_v32], 0
    mov     ax, 0x005C
    mov     bx, offset ke_dw32
    call    ke_row
ke_exit:
    call    sec_disarm
    mov     word ptr [tag_sfx], 0
    cmp     byte ptr [ke_w], 0
    je      9f
    cli
    call    ke_egcon
    call    ke_off
    mov     al, byte ptr [q_save]       /* query 04 bit 0: the analogue (16-colour) mode */
    and     al, 0x01
    out     0x6A, al
    mov     al, byte ptr [ke_a1]
    out     0xA1, al
    mov     al, byte ptr [ke_a3]
    out     0xA3, al
    xor     al, al
    out     0xA4, al
    mov     al, 0x0A
    out     0x00, al
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    mov     si, offset ke_negc
    mov     eax, 0xFFF0
    call    rs_default
    mov     si, offset ke_nmode
    xor     eax, eax
    call    rs_default
    mov     si, offset ke_n6a
    movzx   eax, byte ptr [q_save]
    and     al, 0x01
    call    rs_default
    mov     dx, 0xA1
    mov     al, byte ptr [ke_a1]
    mov     si, offset ke_na1
    call    rs_port8
    mov     dx, 0xA3
    mov     al, byte ptr [ke_a3]
    mov     si, offset ke_na3
    call    rs_port8
    mov     si, offset ke_na4
    xor     eax, eax
    call    rs_default
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
9:  call    sec_end
    ret

/* ================================================================ /P43B */
k4_traw:    .asciz "RAW"
k4_tvs:     .asciz "VS"

sec_p43b:
    mov     si, offset nm_p43b
    mov     eax, WD_20S
    mov     bx, offset k4_exit
    call    sec_begin
    /* RAW: the histogram (256 dwords at SECBUF), changes, runs */
    push    es
    push    cs
    pop     es
    mov     di, SECBUF
    mov     cx, 512
    xor     ax, ax
    rep     stosw
    pop     es
    mov     si, offset k4_traw
    mov     ax, 0x043B
    call    row_mark
    xor     ebx, ebx                    /* clr */
    xor     ebp, ebp                    /* chg */
    mov     dword ptr [k4_run0], 0
    mov     dword ptr [k4_run1], 0
    mov     dword ptr [k4_cur], 0
    mov     dx, 0x043B
    cli
    in      al, dx
    mov     byte ptr [k4_first], al
    mov     byte ptr [k4_prev], al
    mov     ecx, 65536
1:  in      al, dx
    movzx   si, al
    shl     si, 2
    inc     dword ptr [si + SECBUF]
    cmp     al, byte ptr [k4_prev]
    je      2f
    inc     ebp
2:  mov     ah, byte ptr [k4_prev]
    mov     byte ptr [k4_prev], al
    xor     ah, al
    test    ah, 0x08                    /* bit 3 changed: a run ends */
    jz      3f
    mov     dword ptr [k4_cur], 0
3:  inc     dword ptr [k4_cur]
    mov     esi, dword ptr [k4_cur]
    test    al, 0x08
    jnz     4f
    inc     ebx
    cmp     esi, dword ptr [k4_run0]
    jbe     5f
    mov     dword ptr [k4_run0], esi
    jmp     5f
4:  cmp     esi, dword ptr [k4_run1]
    jbe     5f
    mov     dword ptr [k4_run1], esi
5:  dec     ecx
    jnz     1b
    sti
    mov     si, offset k4_traw
    call    mk_x
    PS      " n=65536 first="
    mov     al, byte ptr [k4_first]
    call    out_x2
    PS      " clr="
    mov     eax, ebx
    call    out_d
    PS      " chg="
    mov     eax, ebp
    call    out_d
    PS      " run0="
    mov     eax, dword ptr [k4_run0]
    call    out_d
    PS      " run1="
    mov     eax, dword ptr [k4_run1]
    call    out_d
    PS      " v="
    xor     bx, bx
    mov     byte ptr [k4_sep], 0
6:  mov     si, bx
    shl     si, 2
    mov     eax, dword ptr [si + SECBUF]
    test    eax, eax
    jz      7f
    cmp     byte ptr [k4_sep], 0
    je      8f
    push    ax
    mov     al, ','
    call    out_c
    pop     ax
8:  mov     byte ptr [k4_sep], 1
    push    eax
    mov     al, bl
    call    out_x2
    mov     al, ':'
    call    out_c
    pop     eax
    call    out_d
7:  inc     bx
    cmp     bx, 256
    jb      6b
    call    out_nl
    call    mk_rearm
    /* VS: 0x60 bit 5 and the PIT eighth beside each read; counters at SECBUF (2 x 2 + 8 x 2 dwords) */
    push    es
    push    cs
    pop     es
    mov     di, SECBUF
    mov     cx, 40
    xor     ax, ax
    rep     stosw
    pop     es
    mov     si, offset k4_tvs
    mov     ax, 0x043B
    call    row_mark
    cli
    mov     cx, 16384
10: mov     dx, 0x043B
    in      al, dx
    mov     bl, al                      /* bit 3 */
    in      al, 0x60
    mov     bh, al                      /* bit 5 */
    call    pit_read
    shr     ax, 13                      /* the eighth of a 65536 count */
    and     ax, 7
    mov     si, ax
    shl     si, 3                       /* oct entries: clear, total */
    add     si, SECBUF + 16
    inc     dword ptr [si + 4]
    xor     di, di
    test    bh, 0x20
    jz      11f
    mov     di, 8
11: inc     dword ptr [di + SECBUF + 4]
    test    bl, 0x08
    jnz     12f
    inc     dword ptr [si]
    inc     dword ptr [di + SECBUF]
12: loop    10b
    sti
    mov     si, offset k4_tvs
    call    mk_x
    PS      " n=16384 c0="
    mov     eax, dword ptr [SECBUF]
    call    out_d
    PS      " n0="
    mov     eax, dword ptr [SECBUF + 4]
    call    out_d
    PS      " c1="
    mov     eax, dword ptr [SECBUF + 8]
    call    out_d
    PS      " n1="
    mov     eax, dword ptr [SECBUF + 12]
    call    out_d
    PS      " oct="
    mov     si, SECBUF + 16
    mov     cx, 8
13: mov     eax, dword ptr [si]
    call    out_d
    mov     al, '/'
    call    out_c
    mov     eax, dword ptr [si + 4]
    call    out_d
    add     si, 8
    cmp     cx, 1
    je      14f
    mov     al, ','
    call    out_c
14: loop    13b
    call    out_nl
k4_exit:
    call    sec_disarm
    call    sec_end
    ret

/* ================================================================ /PITX */
/* the OBS rows: tag, control, low byte, high byte (FF: none), bytes per count read */
k5_rows:
    .word   k5_n1
    .byte   0x36, 0x01, 0x00, 2
    .word   k5_n2
    .byte   0x16, 0x01, 0xFF, 1
    .word   k5_n3
    .byte   0x34, 0x01, 0x00, 2
    .word   k5_n4
    .byte   0x36, 0x02, 0x00, 2
    .word   k5_n5
    .byte   0x35, 0x00, 0x10, 2
    .word   0
k5_n1:      .asciz "PM3C1"
k5_n2:      .asciz "PM3L1"
k5_n3:      .asciz "PM2C1"
k5_n4:      .asciz "PM3C2"
k5_n5:      .asciz "PBCD"
k5_tl:      .asciz "PRL3L"
k5_th:      .asciz "PRL3H"
k5_tp0:     .asciz "PRL0"
k5_tlat:    .asciz "PLAT"
k5_tirq:    .asciz "IRQ0CW"
k5_kcnt:    .asciz "cnt"
k5_koc:     .asciz "oc"
k5_kwr:     .asciz "wr"

/* k5_cnt: AX = channel 0 latched, [k5_rw] bytes in pit_swap's order */
k5_cnt:
    push    dx
    mov     al, 0x00
    out     0x77, al
    in      al, 0x71
    mov     dl, al
    xor     dh, dh
    cmp     byte ptr [k5_rw], 1
    je      1f
    in      al, 0x71
    mov     dh, al
    cmp     byte ptr [pit_swap], 0
    je      1f
    xchg    dl, dh
1:  mov     ax, dx
    pop     dx
    ret

k5_st:                                  /* AL = the E2 read-back status of channel 0 */
    mov     al, 0xE2
    out     0x77, al
    in      al, 0x71
    ret

k5_tick:                                /* EAX = ARTIC ticks since [k5_t0] */
    call    artic_read
    sub     eax, dword ptr [k5_t0]
    and     eax, 0x00FFFFFF
    ret

/* k5_obs: IF = 0. Twelve counts, the status, then 100 ms of OUT changes and count reloads */
k5_obs:
    pushad
    mov     cx, 12
    mov     di, offset k5_cnts
1:  call    k5_cnt
    mov     word ptr [di], ax
    add     di, 2
    loop    1b
    call    k5_st
    mov     byte ptr [k5_st0], al
    call    k5_edges
    popad
    ret

/* k5_edges: IF = 0. From now, for 100 ms: OUT changes -> k5_oc (6), count reloads -> k5_wr (6) */
k5_edges:
    pushad
    call    artic_read
    mov     dword ptr [k5_t0], eax
    mov     byte ptr [k5_noc], 0
    mov     byte ptr [k5_nwr], 0
    mov     dword ptr [k5_it], 0
    call    k5_st
    mov     byte ptr [k5_lst], al
    call    k5_cnt
    mov     word ptr [k5_lcnt], ax
1:  call    k5_st
    mov     ah, al
    xor     ah, byte ptr [k5_lst]
    mov     byte ptr [k5_lst], al
    test    ah, 0x80
    jz      2f
    movzx   bx, byte ptr [k5_noc]
    cmp     bx, 6
    jae     2f
    call    k5_tick
    shl     bx, 2
    mov     dword ptr [k5_oc + bx], eax
    inc     byte ptr [k5_noc]
2:  call    k5_cnt
    cmp     ax, word ptr [k5_lcnt]
    mov     word ptr [k5_lcnt], ax
    jbe     3f
    movzx   bx, byte ptr [k5_nwr]
    cmp     bx, 6
    jae     3f
    call    k5_tick
    shl     bx, 2
    mov     dword ptr [k5_wr + bx], eax
    inc     byte ptr [k5_nwr]
3:  inc     dword ptr [k5_it]
    call    k5_tick
    cmp     eax, T_100MS
    jb      1b
    popad
    ret

k5_poc:                                 /* " st=SS oc=... wr=... it=n" */
    PS      " st="
    mov     al, byte ptr [k5_st0]
    call    out_x2
    mov     si, offset k5_koc
    mov     bx, offset k5_oc
    movzx   cx, byte ptr [k5_noc]
    call    mk_decs
    mov     si, offset k5_kwr
    mov     bx, offset k5_wr
    movzx   cx, byte ptr [k5_nwr]
    call    mk_decs
    PS      " it="
    mov     eax, dword ptr [k5_it]
    jmp     out_d

k5_run1000:                             /* AL = control; 0x71 <- 00, 10 (1000h) */
    out     0x77, al
    xor     al, al
    out     0x71, al
    mov     al, 0x10
    out     0x71, al
    ret

k5_wait:                                /* EAX = ARTIC ticks, IF as the caller's (no watchdog) */
    push    eax
    push    ebx
    mov     ebx, eax
    call    artic_read
    mov     dword ptr [k5_w0], eax
1:  call    artic_read
    sub     eax, dword ptr [k5_w0]
    and     eax, 0x00FFFFFF
    cmp     eax, ebx
    jb      1b
    pop     ebx
    pop     eax
    ret

k5_irr:                                 /* AL = master IRR bit 0 (OCW3 0A) */
    call    mk_irrm
    and     al, 0x01
    ret

/* k5_until: wait (bounded 10 ms) until the status's OUT bit and IRR bit 0 are both set (AH = 1:
 * test OUT as well) -> AL = IRR bit 0 */
k5_until:
    push    ebx
    push    cx
    mov     cl, ah
    call    artic_read
    mov     ebx, eax
1:  call    k5_irr
    test    al, al
    jz      2f
    test    cl, cl
    jz      3f
    call    k5_st
    test    al, 0x80
    mov     al, 1
    jnz     3f
2:  call    artic_read
    sub     eax, ebx
    and     eax, 0x00FFFFFF
    cmp     eax, T_10MS
    jb      1b
    call    k5_irr
3:  pop     cx
    pop     ebx
    ret

sec_pitx:
    mov     si, offset nm_pitx
    mov     eax, WD_20S
    mov     bx, offset k5_exit
    call    sec_begin
    mov     byte ptr [k5_w], 1
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x01
    out     0x02, al
    sti
    /* the OBS rows */
    mov     si, offset k5_rows
1:  mov     bx, word ptr [si]
    test    bx, bx
    jz      5f
    push    si
    mov     al, byte ptr [si+5]
    mov     byte ptr [k5_rw], al
    push    si
    mov     si, bx
    mov     ax, 0x0077
    call    row_mark
    pop     si
    cli
    mov     al, byte ptr [si+2]
    out     0x77, al
    mov     al, byte ptr [si+3]
    out     0x71, al
    mov     al, byte ptr [si+4]
    cmp     al, 0xFF
    je      2f
    out     0x71, al
2:  call    k5_obs
    sti
    mov     si, bx
    call    mk_x
    mov     si, offset k5_kcnt
    mov     bx, offset k5_cnts
    mov     cx, 12
    call    k5_hex16s
    call    k5_poc
    call    out_nl
    call    mk_rearm
    pop     si
    add     si, 6
    jmp     1b
5:  mov     byte ptr [k5_rw], 2
    /* PRL3: 36 with 1000h running, the new count's bytes at an OUT rise */
    mov     si, offset k5_tl
    mov     ax, 0x0071
    call    row_mark
    cli
    mov     al, 0x36
    call    k5_run1000
    mov     eax, 600
    call    k5_wait
    mov     cx, 0xFFFF
6:  call    k5_st                       /* OUT low, then the rise */
    test    al, 0x80
    jz      7f
    loop    6b
7:  call    k5_st
    test    al, 0x80
    jnz     8f
    loop    7b
8:  mov     al, 0x80
    out     0x71, al
    call    k5_edges
    call    k5_st
    mov     byte ptr [k5_st0], al
    sti
    mov     si, offset k5_tl
    call    mk_x
    call    k5_poc
    call    out_nl
    mov     si, offset k5_th
    mov     ax, 0x0071
    call    row_mark
    cli
    mov     al, 0x20
    out     0x71, al
    call    k5_edges
    call    k5_st
    mov     byte ptr [k5_st0], al
    sti
    mov     si, offset k5_th
    call    mk_x
    call    k5_poc
    call    out_nl
    call    mk_rearm
    /* PRL0: 30 with 1000h running, the low byte alone */
    mov     si, offset k5_tp0
    mov     ax, 0x0071
    call    row_mark
    cli
    mov     al, 0x30
    call    k5_run1000
    mov     eax, 100
    call    k5_wait
    xor     al, al
    out     0x71, al
    call    k5_cnt
    mov     word ptr [k5_c], ax
    mov     eax, 13
    call    k5_wait
    call    k5_cnt
    mov     word ptr [k5_c+2], ax
    call    k5_st
    mov     byte ptr [k5_s], al
    mov     al, 0x10
    out     0x71, al
    call    k5_cnt
    mov     word ptr [k5_c+4], ax
    call    k5_st
    mov     byte ptr [k5_s+1], al
    sti
    mov     si, offset k5_tp0
    call    mk_x
    PS      " c1="
    mov     ax, word ptr [k5_c]
    call    out_x4
    PS      " c2="
    mov     ax, word ptr [k5_c+2]
    call    out_x4
    PS      " st="
    mov     al, byte ptr [k5_s]
    call    out_x2
    PS      " c3="
    mov     ax, word ptr [k5_c+4]
    call    out_x4
    PS      " st2="
    mov     al, byte ptr [k5_s+1]
    call    out_x2
    call    out_nl
    /* PLAT: two latch commands before one read */
    mov     si, offset k5_tlat
    mov     ax, 0x0077
    call    row_mark
    cli
    mov     al, 0x30
    call    k5_run1000
    mov     eax, 100
    call    k5_wait
    mov     al, 0x00
    out     0x77, al
    mov     eax, 13
    call    k5_wait
    mov     al, 0x00
    out     0x77, al
    in      al, 0x71
    mov     byte ptr [k5_s], al
    in      al, 0x71
    mov     byte ptr [k5_s+1], al
    call    k5_cnt
    mov     word ptr [k5_c], ax
    mov     al, 0xE2
    out     0x77, al
    mov     al, 0x30
    out     0x77, al
    mov     al, 0xE2
    out     0x77, al
    in      al, 0x71
    mov     byte ptr [k5_s+2], al
    in      al, 0x71
    mov     byte ptr [k5_s+3], al
    sti
    mov     si, offset k5_tlat
    call    mk_x
    PS      " v1="
    mov     al, byte ptr [k5_s]
    call    out_x2
    mov     al, byte ptr [k5_s+1]
    call    out_x2
    PS      " v2="
    mov     ax, word ptr [k5_c]
    call    out_x4
    PS      " s1="
    mov     al, byte ptr [k5_s+2]
    call    out_x2
    PS      " s2="
    mov     al, byte ptr [k5_s+3]
    call    out_x2
    call    out_nl
    call    mk_rearm
    /* IRQ0CW: a control word with IRQ0 pending (IMR bit 0 clear, IF = 0) */
    mov     si, offset k5_tirq
    mov     ax, 0x0077
    call    row_mark
    cli
    mov     al, byte ptr [imr_m_save]
    and     al, 0xFE
    out     0x02, al
    mov     al, 0x36
    call    k5_run1000
    xor     ah, ah
    call    k5_until
    mov     byte ptr [k5_s], al
    mov     al, 0x30
    out     0x77, al
    call    k5_irr
    mov     byte ptr [k5_s+1], al
    xor     al, al
    out     0x71, al
    mov     al, 0x10
    out     0x71, al
    call    k5_irr
    mov     byte ptr [k5_s+2], al
    mov     eax, 600
    call    k5_wait
    call    k5_irr
    mov     byte ptr [k5_s+3], al
    mov     al, 0x36
    call    k5_run1000
    mov     ah, 1
    call    k5_until
    mov     byte ptr [k5_s+4], al
    mov     al, 0x36
    out     0x77, al
    call    k5_irr
    mov     byte ptr [k5_s+5], al
    mov     al, byte ptr [imr_m_save]
    or      al, 0x01
    out     0x02, al
    sti
    mov     si, offset k5_tirq
    call    mk_x
    PS      " pre="
    mov     al, byte ptr [k5_s]
    call    out_x2
    PS      " a="
    mov     al, byte ptr [k5_s+1]
    call    out_x2
    PS      " b="
    mov     al, byte ptr [k5_s+2]
    call    out_x2
    PS      " c="
    mov     al, byte ptr [k5_s+3]
    call    out_x2
    PS      " dpre="
    mov     al, byte ptr [k5_s+4]
    call    out_x2
    PS      " d="
    mov     al, byte ptr [k5_s+5]
    call    out_x2
    call    out_nl
k5_exit:
    call    sec_disarm
    cmp     byte ptr [k5_w], 0
    je      9f
    mov     si, offset mk_pitch0
    call    mk_pitdef
    cli
    mov     al, 0x0A
    out     0x00, al
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
9:  call    sec_end
    ret

/* k5_hex16s: SI = key, BX = words, CX = count -> " key=hhhh,hhhh" */
k5_hex16s:
    push    ax
    push    bx
    push    cx
    call    mk_key
    jcxz    3f
    jmp     2f
1:  mov     al, ','
    call    out_c
2:  mov     ax, word ptr [bx]
    call    out_x4
    add     bx, 2
    loop    1b
3:  pop     cx
    pop     bx
    pop     ax
    ret

/* ================================================================ /PECHO */
k6_p1:      .word 0x0149, 0x0436, 0xFFFF
k6_v1:      .byte 0x00, 0x5A, 0xA5, 0xFF
k6_p2:      .word 0x00A4, 0x00A6, 0xFFFF
k6_v2:      .byte 0x00, 0x01, 0xFE, 0xFF
k6_p3:      .word 0x0070, 0x0072, 0x0074, 0x0076, 0x0078, 0x007A, 0xFFFF
k6_v3:      .byte 0x00, 0x1F, 0x20, 0x3F, 0xE0, 0xFF
k6_tm37:    .asciz "M37"
k6_n35:     .asciz "P35_PORTC"

/* k6_port: DX = port, SI = values, CX = count -> `X PECHO P<port> af= w<v>=<r> ... back=` and a
 * RESTORE line (readback) */
k6_port:
    pushad
    mov     word ptr [k6_cur], dx
    mov     dword ptr [tmp_name], 0x00000050  /* "P" */
    mov     ax, dx
    xchg    al, ah
    call    hex2_to_tmp
    xchg    al, ah
    call    hex2_to_tmp
    push    si
    mov     si, offset tmp_name
    mov     ax, dx
    call    row_mark
    pop     si
    mov     di, offset k6_res
    push    cx
    cli
    in      al, dx
    mov     byte ptr [k6_af], al
1:  mov     al, byte ptr [si]
    out     dx, al
    in      al, dx
    mov     byte ptr [di], al
    inc     si
    inc     di
    loop    1b
    mov     al, byte ptr [k6_af]
    out     dx, al
    in      al, dx
    mov     byte ptr [k6_back], al
    sti
    pop     cx
    sub     si, cx
    push    si
    mov     si, offset tmp_name
    call    mk_x
    pop     si
    PS      " af="
    mov     al, byte ptr [k6_af]
    call    out_x2
    mov     bx, offset k6_res
2:  PS      " w"
    mov     al, byte ptr [si]
    call    out_x2
    mov     al, '='
    call    out_c
    mov     al, byte ptr [bx]
    call    out_x2
    inc     si
    inc     bx
    loop    2b
    PS      " back="
    mov     al, byte ptr [k6_back]
    call    out_x2
    call    out_nl
    mov     dx, word ptr [k6_cur]
    mov     al, byte ptr [k6_af]
    mov     si, offset tmp_name
    call    rs_port8
    popad
    ret

/* k6_list: BX = port list, SI = values, CX = count */
k6_list:
1:  mov     dx, word ptr [bx]
    cmp     dx, 0xFFFF
    je      2f
    call    k6_port
    add     bx, 2
    jmp     1b
2:  ret

sec_pecho:
    mov     si, offset nm_pecho
    mov     eax, WD_10S
    mov     bx, offset k6_exit
    call    sec_begin
    mov     bx, offset k6_p1
    mov     si, offset k6_v1
    mov     cx, 4
    call    k6_list
    mov     bx, offset k6_p2
    mov     si, offset k6_v2
    mov     cx, 4
    call    k6_list
    mov     bx, offset k6_p3
    mov     si, offset k6_v3
    mov     cx, 6
    call    k6_list
    /* M37: the 8255 mode word, then every port C bit put back */
    mov     si, offset k6_tm37
    mov     ax, 0x0037
    call    row_mark
    cli
    in      al, 0x35
    mov     byte ptr [k6_c], al
    mov     al, 0x92
    out     0x37, al
    in      al, 0x35
    mov     byte ptr [k6_c+1], al
    mov     bl, byte ptr [k6_c]
    xor     cx, cx
1:  mov     al, cl
    shl     al, 1
    shr     bl, 1
    adc     al, 0
    out     0x37, al
    inc     cx
    cmp     cx, 8
    jb      1b
    in      al, 0x35
    mov     byte ptr [k6_c+2], al
    sti
    mov     si, offset k6_tm37
    call    mk_x
    PS      " c0="
    mov     al, byte ptr [k6_c]
    call    out_x2
    PS      " c1="
    mov     al, byte ptr [k6_c+1]
    call    out_x2
    PS      " c2="
    mov     al, byte ptr [k6_c+2]
    call    out_x2
    call    out_nl
    mov     si, offset k6_n35
    mov     al, byte ptr [k6_c]
    mov     ah, byte ptr [k6_c+2]
    call    mk_rs8
k6_exit:
    call    sec_disarm
    call    sec_end
    ret

/* ================================================================ /KLAMP */
k7_vals:    .byte 0x71, 0x72, 0x74, 0x78, 0x7F, 0xFF
k7_tl:      .asciz "L"

k7_set:                                 /* AL = the 0x9D parameter: 9D, then it, each a row */
    push    ax
    mov     al, 0x9D
    call    qk_cmd
    pop     ax
    push    ax
    mov     si, offset k7_tl
    push    ax
    mov     ax, 0x0041
    call    row_mark
    pop     ax
    call    qk_xfer
    pop     ax
    mov     si, offset k7_tl
    jmp     qk_row

sec_klamp:
    mov     si, offset nm_klamp
    mov     eax, WD_20S
    mov     bx, offset k7_exit
    call    sec_begin
    mov     byte ptr [k7_w], 1
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x02
    out     0x02, al
    call    qk_drain
    mov     al, 0x17
    out     0x43, al
    sti
    mov     al, 0x60
    call    k7_set
    movzx   bx, byte ptr [qk_n]         /* the as-found lamps: the query's second byte */
    mov     byte ptr [k7_af], 0
    cmp     bx, 2
    jb      1f
    mov     al, byte ptr [qk_b+1]
    and     al, 0x0F
    mov     byte ptr [k7_af], al
1:  mov     si, offset k7_vals
2:  lodsb
    cmp     al, 0xFF
    je      3f
    push    si
    call    k7_set
    mov     al, 0x60
    call    k7_set
    call    mk_rearm
    pop     si
    jmp     2b
3:  mov     al, byte ptr [k7_af]
    or      al, 0x70
    call    k7_set
    mov     al, 0x60
    call    k7_set
k7_exit:
    call    sec_disarm
    cmp     byte ptr [k7_w], 0
    je      9f
    cli
    mov     al, 0x3A
    out     0x43, al
    mov     al, 0x32
    out     0x43, al
    mov     al, 0x16
    out     0x43, al
    sti
    mov     eax, 15360
    call    mk_wait
    cli
    call    qk_drain
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    mov     si, offset qk_n43
    mov     eax, 0x16
    call    rs_default
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
9:  call    sec_end
    ret

    VARS
ke_v32:     .long 0
ke_sfx:     .space 8
ke_st:      .byte 0
ke_w:       .byte 0
ke_a1:      .byte 0
ke_a3:      .byte 0
k4_first:   .byte 0
k4_prev:    .byte 0
k4_sep:     .byte 0
    .p2align 2
k4_run0:    .long 0
k4_run1:    .long 0
k4_cur:     .long 0
k5_t0:      .long 0
k5_w0:      .long 0
k5_it:      .long 0
k5_oc:      .space 24
k5_wr:      .space 24
k5_cnts:    .space 24
k5_c:       .space 6
k5_lcnt:    .word 0
k5_s:       .space 6
k5_rw:      .byte 2
k5_st0:     .byte 0
k5_lst:     .byte 0
k5_noc:     .byte 0
k5_nwr:     .byte 0
k5_w:       .byte 0
k6_cur:     .word 0
k6_af:      .byte 0
k6_back:    .byte 0
k6_res:     .space 8
k6_c:       .space 3
k7_w:       .byte 0
k7_af:      .byte 0
    ENDVARS
