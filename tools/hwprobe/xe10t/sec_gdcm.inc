/* sec_gdcm.inc - /GDCM (XE10L.COM): GDC and GRCG register reads and the master GDC's timing.
 *
 *  LPEN  (K2.11) the LPEN command (0xC0) on the slave (0xA0/0xA2) and the master (0x60/0x62)
 *        at five places in the frame (ARTIC ticks after the VSYNC fall) and after a CSRR
 *        (0xE0) drained the FIFO: the FIFO first read out until the status shows DATA READY
 *        clear (dr= the reads, 32 = it stayed set), the status before and after the command
 *        and four data reads (X GDCM LPEN). Then per GDC, drained, eight status and data
 *        reads with no command (X GDCM IDLE): what an idle read port answers. One sample so
 *        far: slave 00 00 F0, master FF FF FF with status 05 (docs/probes/RDBACK.TXT:171-173).
 *  TCR   (K4.7) the GRCG compare read with planes disabled (0x7C = 80, 81, 85, 8E) and with
 *        mode bits 5:4 set (B0, F0, 30), byte/word/dword at 0xA8000; then a byte store 0x0F
 *        under C0, F0, 80, B0 and 30, read back per plane with the GRCG off (X GDCM TCR/TWR).
 *        Plane p holds D_p and its tile is D_p with bit p flipped, so bit p of a compare byte
 *        is 0 exactly when plane p took part.
 *  A8    (K4.8) port 0xA8 read (was=), written (w=) and read back, with 0xAA/0xAC/0xAE: AB in
 *        the 16-colour analogue mode, C5 in the 256-colour mode, AB in 16 colours again, C5 in
 *        256 again (X GDCM A8). A16_AFTER's was= tells separate indices (0B) from one shared
 *        index read through four bits (05); A256_AFTER's was= the same for the 256-colour one.
 *  K37   (K3.7) the master GDC: CSRR, CSRW (the as-found cursor), PITCH 0x50, the 16-byte PRAM
 *        burst (one 400-line partition at word 0) and SYNC 0x0F + START with the BIOS's 24 kHz
 *        block, 8 trials each: PIT counts to write the bytes (waiting on FIFO FULL), to drain
 *        (FIFO EMPTY), the FULL polls and the drain polls (T GDCM <cmd>); one status trace per
 *        burst (X GDCM TRACE). SYNC, PITCH and PRAM run only at 24 kHz with 25 text lines
 *        (port 0x09A8 bit 0 = 0, INT 18h AH=0Bh AL bit 0 = 0).
 * The SYNC block is NP2kai's defsyncm24 (io/gdc.c:42; the BIOS's own at BANK7.BIN 0x615E,
 * tools/hwprobe/txtmode/txtmode_d.inc:8 `09 0E 10 4E 07 25 07 07 90 65`) and PITCH 0x50 follows it there; both were written on
 * the machine by TXTMODE /D (docs/probes/KIT2-XE10-TXTMODE.TXT).
 * RESTORE: GVRAM bytes 0-7 of the four planes, the GRCG off and its tile 0, port 0xA8 in the
 * as-found colour mode, the 256-colour mode off; the master as TXTMODE /D leaves it (SYNC 0x0F
 * defsyncm24, START, PITCH 0x50, INT 18h AH=0Ah with the as-found AH=0Bh mode, AH=0Ch, one
 * 400-line partition) and the cursor written back. Reboot after.
 */

gm_sync:    .byte 1, 0x0F, 2, 0x10, 2, 0x4E, 2, 0x07, 2, 0x25, 2, 0x07, 2, 0x07, 2, 0x90, 2, 0x65, 1, 0x0D, 0, 0
gm_pitch:   .byte 1, 0x47, 2, 0x50, 0, 0
gm_pram:    .byte 1, 0x70, 2, 0x00, 2, 0x00, 2, 0x00, 2, 0x19
            .byte 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 2, 0, 0, 0
gm_lph:     .long 0, 307, 1536, 3072, 4608, 0xFFFFFFFF
gm_pdat:    .byte 0xF0, 0xCC, 0xAA, 0x96
    .ifdef LGH
/* XE10H: the TCR modes C0 C1 CE D0 E0 40 8D 8B 87 after the captured ones */
gm_tcrm:    .byte 0x80, 0x81, 0x85, 0x8E, 0xB0, 0xF0, 0x30, 0xC0, 0xC1, 0xCE, 0xD0, 0xE0, 0x40, 0x8D, 0x8B, 0x87, 0
    .else
gm_tcrm:    .byte 0x80, 0x81, 0x85, 0x8E, 0xB0, 0xF0, 0x30, 0
    .endif
gm_twrm:    .byte 0xC0, 0xF0, 0x80, 0xB0, 0x30, 0
gm_segs:    .word 0xA800, 0xB000, 0xB800, 0xE000
gm_trn:     .word gm_n0, gm_n1, gm_n2, gm_n3
gm_n0:      .asciz "wr"
gm_n1:      .asciz "drain"
gm_n2:      .asciz "full"
gm_n3:      .asciz "polls"
tg_gcsrr:   .asciz "CSRR"
tg_gcsrw:   .asciz "CSRW"
tg_gpitch:  .asciz "PITCH"
tg_gpram:   .asciz "PRAM16"
tg_gsync:   .asciz "SYNC"
tg_glpen:   .asciz "LPEN"
rs_gm24:    .asciz "not_24k_25line"
n_gmgv:     .asciz "GVRAM_0_7"
n_gma8:     .asciz "PA8"
n_gmcsr:    .asciz "MASTER_EAD"
tl_gdcm:    .word 0
tc_gdcm:    .asciz "0x62/0x60(LPEN C0, CSRR E0, CSRW, PITCH 50, PRAM 70 x16, SYNC 0F defsyncm24 + START; restored) 0xA2(LPEN C0, CSRR E0) 0x7C 0x7E GVRAM 0-7 x4 planes(saved,restored) 0xA8(AB C5, restored) 0x6A=01/07,21,06/07,20,06 INT18h AH=0A/0C"
nm_gdcm:    .asciz "GDCM"

/* gm_rd: DATA READY polled up to 1000 times, then the data port read: AL = data, AH = the
 * last status; [gm_rto] counts the reads that ran out of polls. */
gm_rd:
    push    cx
    mov     cx, 1000
1:  in      al, dx
    test    al, 0x01
    jnz     2f
    loop    1b
    inc     byte ptr [gm_rto]
2:  mov     ah, al
    add     dx, 2
    in      al, dx
    sub     dx, 2
    pop     cx
    ret

/* gm_drain: DX = status port: data reads until the status reads DATA READY (bit 0) clear,
 * at most 32; [gm_dn] = the reads taken (32: it stayed set). */
gm_drain:
    push    eax
    push    cx
    xor     cx, cx
1:  in      al, dx
    test    al, 0x01
    jz      2f
    cmp     cx, 32
    jae     2f
    add     dx, 2
    in      al, dx
    sub     dx, 2
    inc     cx
    jmp     1b
2:  mov     byte ptr [gm_dn], cl
    pop     cx
    pop     eax
    ret

/* gm_pdn: " dr=<gm_dn>" */
gm_pdn:
    PS      " dr="
    movzx   eax, byte ptr [gm_dn]
    jmp     out_d

/* gm_idle: DX = status port: drained, then eight (status, data) reads with no command
 * (X GDCM IDLE S|M dr= s= d=): what the data port answers with nothing to send. */
gm_idle:
    pushad
    cli
    call    gm_drain
    xor     bx, bx
1:  in      al, dx
    mov     byte ptr [gm_b+bx], al
    add     dx, 2
    in      al, dx
    sub     dx, 2
    mov     byte ptr [gm_ib+bx], al
    inc     bx
    cmp     bx, 8
    jb      1b
    sti
    mov     si, offset k_X
    call    row_start
    PS      "IDLE "
    mov     al, 'S'
    cmp     dx, 0xA0
    je      2f
    mov     al, 'M'
2:  call    out_c
    call    gm_pdn
    PS      " s="
    xor     bx, bx
3:  mov     al, byte ptr [gm_b+bx]
    call    vc_x2s
    inc     bx
    cmp     bx, 8
    jb      3b
    PS      "d="
    xor     bx, bx
4:  mov     al, byte ptr [gm_ib+bx]
    call    vc_x2s
    inc     bx
    cmp     bx, 8
    jb      4b
    call    out_nl
    popad
    ret

gm_lpen1:
    pushad
    mov     dword ptr [gm_t], eax
    cli
    call    gm_drain
    cmp     eax, 0xFFFFFFFF
    jne     1f
    mov     al, 0xE0
    call    vc_gcmd
    mov     cx, 8
2:  call    gm_rd
    test    ah, 0x01
    jz      3f
    loop    2b
3:  jmp     4f
1:  call    vc_fall
    call    vc_wait
4:  in      al, dx
    mov     byte ptr [gm_b], al
    mov     al, 0xC0
    add     dx, 2
    out     dx, al
    sub     dx, 2
    in      al, dx
    mov     byte ptr [gm_b+1], al
    xor     bx, bx
5:  call    gm_rd
    mov     byte ptr [gm_b+2+bx], al
    mov     byte ptr [gm_b+6+bx], ah
    inc     bx
    cmp     bx, 4
    jb      5b
    sti
    mov     si, offset k_X
    call    row_start
    PS      "LPEN "
    mov     al, 'S'
    cmp     dx, 0xA0
    je      6f
    mov     al, 'M'
6:  call    out_c
    PS      " ph="
    mov     eax, dword ptr [gm_t]
    call    out_x8
    call    gm_pdn
    PS      " st0="
    mov     al, byte ptr [gm_b]
    call    out_x2
    PS      " st1="
    mov     al, byte ptr [gm_b+1]
    call    out_x2
    PS      " d="
    xor     bx, bx
7:  mov     al, byte ptr [gm_b+2+bx]
    call    vc_x2s
    inc     bx
    cmp     bx, 4
    jb      7b
    PS      "s="
    xor     bx, bx
8:  mov     al, byte ptr [gm_b+6+bx]
    call    vc_x2s
    inc     bx
    cmp     bx, 4
    jb      8b
    call    out_nl
    popad
    ret

gm_lpen:
    mov     si, offset tg_glpen
    mov     ax, 0xA2
    call    row_mark
    mov     si, offset gm_lph
1:  mov     eax, dword ptr [si]
    mov     dx, 0xA0
    call    gm_lpen1
    mov     dx, 0x60
    call    gm_lpen1
    add     si, 4
    cmp     eax, 0xFFFFFFFF
    jne     1b
    mov     dx, 0xA0
    call    gm_idle
    mov     dx, 0x60
    jmp     gm_idle

gm_planes:
    pushad
    push    es
    mov     byte ptr [gm_op], al
    cmp     al, 3
    jne     1f
    push    si
    mov     si, offset k_X
    call    row_start
    pop     si
    call    out_s
1:  xor     bx, bx
2:  mov     di, bx
    shr     di, 2
    and     di, 0xFFFE
    mov     es, word ptr [gm_segs + di]
    mov     di, bx
    and     di, 7
    jnz     3f
    cmp     byte ptr [gm_op], 3
    jne     3f
    PS      " p"
    mov     ax, bx
    shr     ax, 3
    call    out_nib
    mov     al, '='
    call    out_c
3:  mov     al, byte ptr es:[di]
    cmp     byte ptr [gm_op], 0
    jne     4f
    mov     byte ptr [gm_sv + bx], al
    jmp     7f
4:  cmp     byte ptr [gm_op], 1
    jne     5f
    mov     al, byte ptr [gm_sv + bx]
    mov     byte ptr es:[di], al
    jmp     7f
5:  cmp     byte ptr [gm_op], 2
    jne     6f
    push    bx
    shr     bx, 3
    mov     al, byte ptr [gm_pdat + bx]
    pop     bx
    mov     byte ptr es:[di], al
    jmp     7f
6:  call    out_x2
7:  inc     bx
    cmp     bx, 32
    jb      2b
    cmp     byte ptr [gm_op], 3
    jne     8f
    call    out_nl
8:  pop     es
    popad
    ret

gm_gmode:
    push    ax
    push    bx
    push    cx
    out     0x7C, al
    xor     bx, bx
1:  mov     al, 1
    mov     cl, bl
    shl     al, cl
    xor     al, byte ptr [gm_pdat + bx]
    out     0x7E, al
    inc     bx
    cmp     bx, 4
    jb      1b
    pop     cx
    pop     bx
    pop     ax
    ret

gm_tcr:
    mov     si, offset k_STATE
    call    info_start
    PS      "tcr d=F0,CC,AA,96 tile=F1,CE,AE,9E q04="
    mov     al, 0x04
    call    query9a0
    call    out_x2
    call    out_nl
    mov     al, 0
    call    gm_planes
    mov     byte ptr [gm_gv], 1
    mov     al, 2
    call    gm_planes
    mov     si, offset gm_tcrm
1:  mov     al, byte ptr [si]
    test    al, al
    jz      2f
    mov     byte ptr [gm_b], al
    call    gm_gmode
    push    es
    mov     ax, 0xA800
    mov     es, ax
    mov     al, byte ptr es:[0]
    mov     byte ptr [gm_b+1], al
    mov     ax, word ptr es:[0]
    mov     word ptr [gm_b+2], ax
    mov     eax, dword ptr es:[0]
    mov     dword ptr [gm_b+4], eax
    pop     es
    mov     al, 0
    out     0x7C, al
    push    si
    mov     si, offset k_X
    call    row_start
    PS      "TCR m="
    mov     al, byte ptr [gm_b]
    call    out_x2
    PS      " b="
    mov     al, byte ptr [gm_b+1]
    call    out_x2
    PS      " w="
    mov     ax, word ptr [gm_b+2]
    call    out_x4
    PS      " d="
    mov     eax, dword ptr [gm_b+4]
    call    out_x8
    call    out_nl
    pop     si
    inc     si
    jmp     1b
2:  mov     si, offset gm_twrm
3:  mov     al, byte ptr [si]
    test    al, al
    jz      4f
    push    ax
    mov     al, 2
    call    gm_planes
    pop     ax
    call    gm_gmode
    push    es
    mov     bx, 0xA800
    mov     es, bx
    mov     byte ptr es:[4], 0x0F
    pop     es
    mov     byte ptr [gm_tag+4], 0
    mov     dword ptr [gm_tag], 0x3D525754
    push    ax
    mov     al, 0
    out     0x7C, al
    pop     ax
    push    si
    mov     si, offset gm_tag + 4
    call    gm_hex2
    mov     si, offset gm_tag
    mov     al, 3
    call    gm_planes
    pop     si
    inc     si
    jmp     3b
4:  ret

gm_hex2:
    push    ax
    push    ax
    shr     al, 4
    call    nib_ch
    mov     byte ptr [si], al
    pop     ax
    call    nib_ch
    mov     byte ptr [si+1], al
    mov     byte ptr [si+2], 0
    pop     ax
    ret

gm_a8row:
    in      al, 0xA8
    mov     byte ptr [gm_b], al
    mov     al, byte ptr [gm_a8v]
    out     0xA8, al
    in      al, 0xA8
    mov     byte ptr [gm_b+1], al
    in      al, 0xAA
    mov     byte ptr [gm_b+2], al
    in      al, 0xAC
    mov     byte ptr [gm_b+3], al
    in      al, 0xAE
    mov     byte ptr [gm_b+4], al
    push    si
    mov     si, offset k_X
    call    row_start
    PS      "A8 "
    pop     si
    call    out_s
    PS      " was="
    mov     al, byte ptr [gm_b]
    call    out_x2
    PS      " w="
    mov     al, byte ptr [gm_a8v]
    call    out_x2
    PS      " a8="
    mov     al, byte ptr [gm_b+1]
    call    out_x2
    PS      " aa="
    mov     al, byte ptr [gm_b+2]
    call    out_x2
    PS      " ac="
    mov     al, byte ptr [gm_b+3]
    call    out_x2
    PS      " ae="
    mov     al, byte ptr [gm_b+4]
    call    out_x2
    jmp     out_nl

gm_a8:
    mov     si, offset n_gma8
    mov     ax, 0xA8
    call    row_mark
    in      al, 0xA8
    mov     byte ptr [gm_a8f], al
    mov     byte ptr [gm_a8w], 1
    mov     al, 0x01
    out     0x6A, al
    mov     byte ptr [gm_a8v], 0xAB
    mov     si, offset gm_ta16
    call    gm_a8row
    mov     al, byte ptr [gm_b]
    mov     byte ptr [gm_a8a], al
    call    vc_pgon
    mov     byte ptr [gm_a8v], 0xC5     /* low nibble 5, not the 16-colour write's B */
    mov     si, offset gm_ta256
    call    gm_a8row
    call    gm_a8off
    mov     byte ptr [gm_a8v], 0xAB
    mov     si, offset gm_ta16b
    call    gm_a8row
    call    vc_pgon
    mov     byte ptr [gm_a8v], 0xC5
    mov     si, offset gm_ta256b
    call    gm_a8row
gm_a8off:
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x20
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    ret
gm_ta16:    .asciz "A16"
gm_ta256:   .asciz "A256"
gm_ta16b:   .asciz "A16_AFTER"
gm_ta256b:  .asciz "A256_AFTER"

gm_trial:
    pushad
    cli
    mov     dx, 0x60
    call    vc_gidle
    call    pit_read
    movzx   eax, ax
    mov     dword ptr [gm_t], eax
    xor     edi, edi
    xor     bx, bx
1:  lodsw
    test    al, al
    jz      5f
    mov     cx, 0xFFFF
2:  in      al, 0x60
    test    al, 0x02
    jz      3f
    inc     edi
    loop    2b
3:  mov     al, ah
    cmp     byte ptr [si-2], 1
    jne     31f
    out     0x62, al
    jmp     32f
31: out     0x60, al
32: cmp     byte ptr [gm_tron], 0
    je      4f
    cmp     bx, 24
    jae     4f
    in      al, 0x60
    mov     byte ptr [gm_tr + bx], al
4:  inc     bx
    jmp     1b
5:  mov     word ptr [gm_trn_n], bx
    call    pit_read
    movzx   edx, ax
    mov     dword ptr [gm_t1], edx
    xor     ebp, ebp
    mov     byte ptr [gm_or], 0
    mov     ecx, VC_GSPIN
6:  in      al, 0x60
    or      byte ptr [gm_or], al
    inc     ebp
    test    al, 0x04
    jnz     7f
    dec     ecx
    jnz     6b
7:  call    pit_read
    movzx   esi, ax
    sti
    mov     eax, dword ptr [gm_t]
    mov     edx, dword ptr [gm_t1]
    call    pit_sub
    xor     bx, bx
    call    tr_put
    mov     eax, dword ptr [gm_t1]
    mov     edx, esi
    call    pit_sub
    inc     bx
    call    tr_put
    mov     eax, edi
    inc     bx
    call    tr_put
    mov     eax, ebp
    inc     bx
    call    tr_put
    call    tr_next
    popad
    ret

gm_burst:
    push    si
    mov     si, di
    mov     ax, 0x62
    call    row_mark
    pop     si
    call    tr_reset
    mov     byte ptr [gm_tron], 1
    mov     cx, 8
1:  call    gm_trial
    mov     byte ptr [gm_tron], 0
    loop    1b
    mov     word ptr [tr_names], offset gm_trn
    push    si
    mov     si, di
    mov     cx, 4
    call    tr_print
    mov     si, offset k_X
    call    row_start
    PS      "TRACE "
    mov     si, di
    call    out_s
    PS      " or="
    mov     al, byte ptr [gm_or]
    call    out_x2
    PS      " st="
    xor     bx, bx
2:  cmp     bx, word ptr [gm_trn_n]
    jae     3f
    cmp     bx, 24
    jae     3f
    mov     al, byte ptr [gm_tr + bx]
    call    vc_x2s
    inc     bx
    jmp     2b
3:  call    out_nl
    pop     si
    ret

gm_csrr:
    mov     si, offset tg_gcsrr
    mov     ax, 0x62
    call    row_mark
    call    tr_reset
    mov     cx, 8
1:  push    cx
    cli
    mov     dx, 0x60
    call    vc_gidle
    call    pit_read
    movzx   esi, ax
    mov     al, 0xE0
    out     0x62, al
    xor     bx, bx
2:  call    gm_rd
    mov     byte ptr [gm_csr + bx], al
    inc     bx
    cmp     bx, 5
    jb      2b
    call    pit_read
    movzx   edx, ax
    sti
    mov     eax, esi
    call    pit_sub
    xor     bx, bx
    call    tr_put
    xor     eax, eax
    inc     bx
    call    tr_put
    inc     bx
    call    tr_put
    inc     bx
    call    tr_put
    call    tr_next
    pop     cx
    loop    1b
    mov     word ptr [tr_names], offset gm_trn
    mov     si, offset tg_gcsrr
    mov     cx, 4
    call    tr_print
    mov     si, offset k_X
    call    row_start
    PS      "CSRR d="
    xor     bx, bx
3:  mov     al, byte ptr [gm_csr + bx]
    call    vc_x2s
    inc     bx
    cmp     bx, 5
    jb      3b
    jmp     out_nl

gm_k37:
    call    gm_csrr
    mov     al, byte ptr [gm_csr]
    mov     byte ptr [gm_csrw+3], al
    mov     al, byte ptr [gm_csr+1]
    mov     byte ptr [gm_csrw+5], al
    mov     al, byte ptr [gm_csr+2]
    and     al, 0x03
    mov     byte ptr [gm_csrw+7], al
    mov     byte ptr [gm_csw], 1
    mov     si, offset gm_csrw
    mov     di, offset tg_gcsrw
    call    gm_burst
    call    vc_rearm
    mov     ah, 0x0B
    int     0x18
    mov     byte ptr [gm_mode], al
    mov     dx, 0x09A8
    in      al, dx
    test    al, 1
    jnz     1f
    test    byte ptr [gm_mode], 1
    jz      2f
1:  mov     si, offset rs_gm24
    jmp     skip_line
2:  mov     byte ptr [gm_msw], 1
    mov     si, offset gm_pitch
    mov     di, offset tg_gpitch
    call    gm_burst
    mov     si, offset gm_pram
    mov     di, offset tg_gpram
    call    gm_burst
    call    vc_rearm
    mov     si, offset gm_sync
    mov     di, offset tg_gsync
    call    gm_burst
    ret

sec_gdcm:
    mov     si, offset nm_gdcm
    mov     eax, WD_20S
    mov     bx, offset gdcm_exit
    call    sec_begin
    mov     byte ptr [gm_gv], 0
    mov     byte ptr [gm_a8w], 0
    mov     byte ptr [gm_msw], 0
    mov     byte ptr [gm_csw], 0
    mov     byte ptr [vc_pg], 0
    mov     si, offset k_STATE
    call    info_start
    PS      "q04="
    mov     al, 0x04
    call    query9a0
    call    out_x2
    call    vc_mstate
    call    out_nl
    call    gm_lpen
    call    vc_rearm
    call    gm_tcr
    call    vc_rearm
    call    gm_a8
    call    vc_rearm
    call    gm_k37
gdcm_exit:
    call    sec_disarm
    cmp     byte ptr [gm_gv], 0
    je      1f
    mov     byte ptr [gm_gv], 0
    call    vc_grcg0
    mov     al, 1
    call    gm_planes
    xor     edx, edx
    push    es
    xor     bx, bx
2:  mov     di, bx
    shr     di, 3
    shl     di, 1
    mov     es, word ptr [gm_segs + di]
    mov     di, bx
    and     di, 7
    mov     al, byte ptr es:[di]
    cmp     al, byte ptr [gm_sv + bx]
    je      3f
    inc     edx
3:  inc     bx
    cmp     bx, 32
    jb      2b
    pop     es
    mov     si, offset n_gmgv
    xor     eax, eax
    mov     cx, 0x0204
    mov     bl, 3
    call    rs_line
1:  cmp     byte ptr [gm_a8w], 0
    je      4f
    mov     byte ptr [gm_a8w], 0
    cmp     byte ptr [vc_pg], 0
    je      5f
    mov     byte ptr [vc_pg], 0
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x20
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
5:  mov     al, 0x01
    out     0x6A, al
    mov     al, byte ptr [gm_a8a]
    out     0xA8, al
    mov     al, byte ptr [q_save+0]
    and     al, 1
    out     0x6A, al
    mov     al, byte ptr [gm_a8f]
    out     0xA8, al
    mov     dx, 0xA8
    mov     si, offset n_gma8
    call    rs_port8
    call    vc_pgoff
4:  cmp     byte ptr [gm_msw], 0
    je      6f
    mov     byte ptr [gm_msw], 0
    mov     dx, 0x60
    mov     si, offset gm_sync
    call    vc_gstream
    mov     si, offset gm_pitch
    call    vc_gstream
    call    vc_gidle
    mov     al, byte ptr [gm_mode]
    mov     ah, 0x0A
    int     0x18
    mov     ah, 0x0C
    int     0x18
    mov     dx, 0x60
    mov     si, offset gm_pram
    call    vc_gstream
    call    vc_gidle
6:  cmp     byte ptr [gm_csw], 0
    je      7f
    mov     byte ptr [gm_csw], 0
    mov     dx, 0x60
    mov     si, offset gm_csrw
    call    vc_gstream
    call    vc_gidle
    cli
    mov     al, 0xE0
    out     0x62, al
    xor     bx, bx
8:  call    gm_rd
    mov     byte ptr [gm_b + bx], al
    inc     bx
    cmp     bx, 5
    jb      8b
    sti
    movzx   eax, word ptr [gm_csr]
    movzx   edx, word ptr [gm_b]
    mov     si, offset n_gmcsr
    mov     cx, 0x0004
    mov     bl, 3
    call    rs_line
7:  call    sec_end
    ret

    VARS
    .p2align 2
gm_t:       .long 0
gm_t1:      .long 0
gm_csrw:    .byte 1, 0x49, 2, 0, 2, 0, 2, 0, 0, 0
gm_tag:     .space 8
gm_b:       .space 12
gm_ib:      .space 8
gm_dn:      .byte 0
gm_rto:     .byte 0
gm_a8v:     .byte 0
gm_sv:      .space 32
gm_tr:      .space 24
gm_csr:     .space 6
gm_trn_n:   .word 0
gm_or:      .byte 0
gm_tron:    .byte 0
gm_gv:      .byte 0
gm_a8w:     .byte 0
gm_a8f:     .byte 0
gm_msw:     .byte 0
gm_csw:     .byte 0
gm_mode:    .byte 0
gm_op:      .byte 0
gm_a8a:     .byte 0
    ENDVARS
