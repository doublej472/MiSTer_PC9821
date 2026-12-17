/* sec_xport.inc - XE10P.COM (l_p_tab.inc): port families the Xe10 documentation lists and the
 * core does not decode, read as found. No data register is written; the only writes are index
 * selects (put back as found) and the 0x00F1 flip-flop reset. Sources (undoc98, Terumasa KODAKA
 * and Takeshi KONO, https://www.webtech.co.jp/company/doc/undocumented_mem/):
 *   io_tstmp.txt  0x045F "wait timing": bits 7-1 the OUT 5Fh wait in CPU clocks, bit 0 enables
 *                 it; "an unsuitable value written may make the machine unstable", so it is
 *                 only read here.
 *   io_cpu.txt    0x00F1 (Xe10 listed): "IDE port F/F reset", any byte; after it two reads of
 *                 0x00F0 give the primary then the secondary IDE port's presence in bit 5.
 *                 A WRITE to 0x00F0 is the CPU shutdown: never written here.
 *   io_ide.txt    0x0435 (Xe10 listed) bit 1: 1 = no IDE HDD; 0x0430 the IDE bank.
 *   io_mbcfg.txt  0x0411/0x0413 (Xe10 listed), the motherboard configurator, index then data:
 *                 register 00h reads a sequence in bits 7-3 (00010b, 01010b, 10010b, 11010b on
 *                 the 1st to 4th read); 21h bit 0 the FDD interface, 31h bit 0 the IDE
 *                 controller, 81h-83h and 91h-93h the serial ports, A1h-A2h the parallel port,
 *                 B1h-B2h the hi-res timer; 01h 03h 04h-07h 32h 61h 63h 71h 93h unknown.
 *                 0x0B00 (16-bit index)/0x0B02 (data), "C-bus control on non-PCI machines"
 *                 (Xe10, BX4): 69h bits 5-4 the sound interrupt (INT0/INT2/INT41/INT5), bit 3
 *                 the PC-9821XE-E02 board; 00h 50h 59h 5Ch 68h A0h F0h unknown.
 * Rows:
 *   XP45F RD port=045F v=a,b,c,d        four reads as found
 *   XP63E RD port=063E v=a,b,c,d        four reads as found
 *   XPIDE AUX|AUX2 p430=a,b p435=a,b    before and after the flip-flop rows
 *   XPIDE COLD f0=a,b                   0x00F0 twice before any 0x00F1 write
 *   XPIDE FF t=1|2 f0=a,b               0x00F1 <- 00, then 0x00F0 twice (the documented use)
 *   XPIDE FF4 t=1 f0=a,b,c,d            the same, four reads (does the flip-flop keep toggling)
 *   XPIDE FFEND t=1 f0=a,b              the documented pair again, last
 *   XPMB AF i411=a,b                    0x0411 read twice as found (does the index read back)
 *   XPMB I00 v=8 reads ix=i             0x0411 <- 00, 0x0413 eight times (two whole sequences)
 *   XPMB I<xx> v=a,b ix=i               0x0411 <- xx, 0x0413 twice, 0x0411 once
 *   XPMBS S01 v=15 reads, S10..SF0 v=16 reads   indexes 01-FF, one read each (00 is XPMB's)
 *   XPMBS POST v=...                    XPMB's index list again after the sweep, one read each
 *   XPCB AF i0b00=a,b                   0x0B00 word read twice as found
 *   XPCB I<xxxx> v=a,b ix=i             0x0B00 <- xxxx (word), 0x0B02 twice, 0x0B00 word once
 *   XPCBS S00..SF0 v=16 reads           indexes 0000-00FF, one 0x0B02 read each
 *   XPCBS POST v=...                    XPCB's index list again
 * Every row is read under cli with no DOS call inside; each index section puts the as-found
 * index back and prints a readback RESTORE line. XPCB's list adds 55h, which the ITF writes to
 * 0x0B00 beside the documented ones (tools/hwprobe/probe2/probe2.s msg_xp0br_hdr). */
    .equ XQ_MBN, 22
    .equ XQ_CBN, 9

tc_xpnone:  .asciz "W: none (reads only)"
tc_xpide:   .asciz "W: 00F1 (any byte, the IDE port flip-flop reset); 00F0 is never written"
tc_xpmb:    .asciz "W: 0411 (index; put back as found)"
tc_xpcb:    .asciz "W: 0B00 (index word; put back as found)"
nm_xp45f:   .asciz "XP45F"
nm_xp63e:   .asciz "XP63E"
nm_xpide:   .asciz "XPIDE"
nm_xpmb:    .asciz "XPMB"
nm_xpcb:    .asciz "XPCB"
nm_xpmbs:   .asciz "XPMBS"
nm_xpcbs:   .asciz "XPCBS"
xq_t_rd:    .asciz "RD"
xq_t_aux:   .asciz "AUX"
xq_t_aux2:  .asciz "AUX2"
xq_t_cold:  .asciz "COLD"
xq_t_ff:    .asciz "FF"
xq_t_ff4:   .asciz "FF4"
xq_t_ffend: .asciz "FFEND"
xq_t_af:    .asciz "AF"
xq_t_post:  .asciz "POST"
xq_k_v:     .asciz "v"
xq_k_ix:    .asciz "ix"
xq_k_f0:    .asciz "f0"
xq_k_p430:  .asciz "p430"
xq_k_p435:  .asciz "p435"
xq_k_i411:  .asciz "i411"
xq_k_i0b00: .asciz "i0b00"
xq_r411:    .asciz "IDX_0411"
xq_r0b00:   .asciz "IDX_0B00"
xq_rff:     .asciz "F1_THEN_F0_PAIR"
xq_mbidx:   .byte 0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x21, 0x31, 0x32, 0x61, 0x63
            .byte 0x71, 0x81, 0x82, 0x83, 0x91, 0x92, 0x93, 0xA1, 0xA2, 0xB1, 0xB2
xq_cbidx:   .word 0x0000, 0x0050, 0x0055, 0x0059, 0x005C, 0x0068, 0x0069, 0x00A0, 0x00F0

/* ---------------------------------------------------------------- helpers */
xq_rd:                                  /* DX = port, CX = n, DI = buffer (IF = 0) */
    push    cx
    push    di
1:  in      al, dx
    mov     byte ptr [di], al
    inc     di
    loop    1b
    pop     di
    pop     cx
    ret

xq_pr:                                  /* SI = key, BX = buffer, CX = n -> " key=HH,HH" */
    push    ax
    push    bx
    push    cx
    call    mk_key
1:  mov     al, byte ptr [bx]
    call    out_x2
    inc     bx
    dec     cx
    jz      2f
    mov     al, ','
    call    out_c
    jmp     1b
2:  pop     cx
    pop     bx
    pop     ax
    ret

xq_hex:                                 /* AL -> two hex digits at DI, DI += 2 */
    push    ax
    shr     al, 4
    call    xq_nib
    pop     ax
    push    ax
    call    xq_nib
    pop     ax
    ret
xq_nib:
    and     al, 15
    add     al, '0'
    cmp     al, '9'
    jbe     1f
    add     al, 7
1:  mov     byte ptr [di], al
    inc     di
    ret

xq_tagb:                                /* AH = letter, AL = byte -> SI = "<letter>HH" */
    push    di
    mov     di, offset xq_tag
    mov     byte ptr [di], ah
    inc     di
    call    xq_hex
    mov     byte ptr [di], 0
    pop     di
    mov     si, offset xq_tag
    ret

xq_tagw:                                /* AX -> SI = "IHHHH" */
    push    di
    push    ax
    mov     di, offset xq_tag
    mov     byte ptr [di], 'I'
    inc     di
    xchg    al, ah
    call    xq_hex
    xchg    al, ah
    call    xq_hex
    mov     byte ptr [di], 0
    pop     ax
    pop     di
    mov     si, offset xq_tag
    ret

xq_mark:                                /* SI = tag, AX = port: row_mark keeping CX and SI */
    push    cx
    push    si
    call    row_mark
    pop     si
    pop     cx
    ret

xq_rself:                               /* SI = name: a RESTORE line of kind self */
    push    eax
    push    bx
    push    cx
    push    edx
    xor     eax, eax
    xor     edx, edx
    mov     cx, 0x0202
    xor     bl, bl
    call    rs_line
    pop     edx
    pop     cx
    pop     bx
    pop     eax
    ret

/* ---------------------------------------------------------------- XP45F, XP63E */
sec_xp45f:
    mov     si, offset nm_xp45f
    mov     eax, WD_10S
    mov     bx, offset xq_end
    call    sec_begin
    mov     dx, 0x045F
    jmp     xq_plain
sec_xp63e:
    mov     si, offset nm_xp63e
    mov     eax, WD_10S
    mov     bx, offset xq_end
    call    sec_begin
    mov     dx, 0x063E
xq_plain:
    mov     word ptr [xq_port], dx
    mov     si, offset xq_t_rd
    mov     ax, dx
    call    xq_mark
    cli
    mov     dx, word ptr [xq_port]
    mov     cx, 4
    mov     di, offset xq_buf
    call    xq_rd
    sti
    mov     si, offset xq_t_rd
    call    mk_x
    PS      " port="
    mov     ax, word ptr [xq_port]
    call    out_x4
    mov     si, offset xq_k_v
    mov     bx, offset xq_buf
    mov     cx, 4
    call    xq_pr
    call    out_nl
xq_end:
    call    sec_disarm
    call    sec_end
    ret

/* ---------------------------------------------------------------- XPIDE */
xi_aux:                                 /* SI = tag */
    mov     ax, 0x0430
    call    xq_mark
    push    si
    cli
    mov     cx, 2
    mov     dx, 0x0430
    mov     di, offset xq_buf
    call    xq_rd
    mov     dx, 0x0435
    mov     di, offset xq_buf+2
    call    xq_rd
    sti
    pop     si
    call    mk_x
    mov     cx, 2
    mov     si, offset xq_k_p430
    mov     bx, offset xq_buf
    call    xq_pr
    mov     si, offset xq_k_p435
    mov     bx, offset xq_buf+2
    call    xq_pr
    jmp     out_nl

xi_ff:                                  /* SI = tag, CX = 0x00F0 reads after the 0x00F1 write */
    mov     ax, 0x00F1
    call    xq_mark
    push    si
    cli
    mov     byte ptr [xq_wr], 1
    xor     al, al
    out     0xF1, al
    mov     dx, 0x00F0
    mov     di, offset xq_buf
    call    xq_rd
    sti
    pop     si
    call    mk_x
    PS      " t="
    movzx   eax, word ptr [xq_trial]
    call    out_d
    mov     si, offset xq_k_f0
    mov     bx, offset xq_buf
    call    xq_pr
    jmp     out_nl

sec_xpide:
    mov     si, offset nm_xpide
    mov     eax, WD_10S
    mov     bx, offset xi_exit
    call    sec_begin
    mov     byte ptr [xq_wr], 0
    mov     si, offset xq_t_aux
    call    xi_aux
    mov     si, offset xq_t_cold
    mov     ax, 0x00F0
    call    xq_mark
    cli
    mov     dx, 0x00F0
    mov     cx, 2
    mov     di, offset xq_buf
    call    xq_rd
    sti
    mov     si, offset xq_t_cold
    call    mk_x
    mov     si, offset xq_k_f0
    mov     bx, offset xq_buf
    call    xq_pr
    call    out_nl
    mov     word ptr [xq_trial], 1
1:  mov     cx, 2
    mov     si, offset xq_t_ff
    call    xi_ff
    inc     word ptr [xq_trial]
    cmp     word ptr [xq_trial], 2
    jbe     1b
    mov     word ptr [xq_trial], 1
    mov     cx, 4
    mov     si, offset xq_t_ff4
    call    xi_ff
    mov     cx, 2
    mov     si, offset xq_t_ffend
    call    xi_ff
    mov     si, offset xq_t_aux2
    call    xi_aux
xi_exit:
    call    sec_disarm
    cmp     byte ptr [xq_wr], 0
    je      1f
    mov     si, offset xq_rff
    call    xq_rself
1:  call    sec_end
    ret

/* ---------------------------------------------------------------- XPMB, XPMBS */
xm_af:                                  /* the as-found index, read twice */
    mov     byte ptr [xq_wr], 0
    mov     si, offset xq_t_af
    mov     ax, 0x0411
    call    xq_mark
    cli
    mov     dx, 0x0411
    mov     cx, 2
    mov     di, offset xq_buf
    call    xq_rd
    mov     al, byte ptr [xq_buf]
    mov     byte ptr [xq_a411], al
    sti
    mov     si, offset xq_t_af
    call    mk_x
    mov     si, offset xq_k_i411
    mov     bx, offset xq_buf
    call    xq_pr
    jmp     out_nl

xm_one:                                 /* AL = index, CX = reads -> xq_buf, xq_ix (IF = 0) */
    mov     byte ptr [xq_wr], 1
    mov     dx, 0x0411
    out     dx, al
    mov     dx, 0x0413
    mov     di, offset xq_buf
    call    xq_rd
    mov     dx, 0x0411
    in      al, dx
    mov     byte ptr [xq_ix], al
    ret

xm_row:                                 /* AL = index, CX = reads: the marked, printed row */
    mov     byte ptr [xq_cur], al
    mov     ah, 'I'
    call    xq_tagb
    mov     ax, 0x0413
    call    xq_mark
    cli
    mov     al, byte ptr [xq_cur]
    call    xm_one
    sti
    mov     si, offset xq_tag
    call    mk_x
    mov     si, offset xq_k_v
    mov     bx, offset xq_buf
    call    xq_pr
    mov     si, offset xq_k_ix
    call    mk_key
    mov     al, byte ptr [xq_ix]
    call    out_x2
    jmp     out_nl

sec_xpmb:
    mov     si, offset nm_xpmb
    mov     eax, WD_10S
    mov     bx, offset xm_exit
    call    sec_begin
    call    xm_af
    xor     al, al
    mov     cx, 8
    call    xm_row
    mov     si, offset xq_mbidx
1:  push    si
    mov     al, byte ptr [si]
    mov     cx, 2
    call    xm_row
    pop     si
    inc     si
    cmp     si, offset xq_mbidx + XQ_MBN
    jb      1b
xm_exit:
    call    sec_disarm
    cmp     byte ptr [xq_wr], 0
    je      1f
    cli
    mov     dx, 0x0411
    mov     al, byte ptr [xq_a411]
    out     dx, al
    sti
    mov     si, offset xq_r411
    call    rs_port8
1:  call    sec_end
    ret

sec_xpmbs:
    mov     si, offset nm_xpmbs
    mov     eax, WD_20S
    mov     bx, offset xm_exit
    call    sec_begin
    call    xm_af
    mov     byte ptr [xq_cur], 0
1:  mov     bl, byte ptr [xq_cur]
    mov     cx, 16
    test    bl, bl
    jnz     2f
    inc     bl                          /* index 00 is XPMB's: its reads step a sequence */
    dec     cx
2:  mov     byte ptr [xq_first], bl
    mov     word ptr [xq_n], cx
    mov     al, bl
    mov     ah, 'S'
    call    xq_tagb
    mov     ax, 0x0413
    call    xq_mark
    mov     bl, byte ptr [xq_first]
    mov     di, offset xq_buf
    cli
    mov     byte ptr [xq_wr], 1
3:  mov     al, bl
    mov     dx, 0x0411
    out     dx, al
    mov     dx, 0x0413
    in      al, dx
    mov     byte ptr [di], al
    inc     di
    inc     bl
    loop    3b
    sti
    mov     si, offset xq_tag
    call    mk_x
    mov     si, offset xq_k_v
    mov     bx, offset xq_buf
    mov     cx, word ptr [xq_n]
    call    xq_pr
    call    out_nl
    add     byte ptr [xq_cur], 16
    jnz     1b
    mov     si, offset xq_t_post
    mov     ax, 0x0413
    call    xq_mark
    mov     si, offset xq_mbidx
    mov     di, offset xq_buf
    cli
4:  lodsb
    mov     dx, 0x0411
    out     dx, al
    mov     dx, 0x0413
    in      al, dx
    mov     byte ptr [di], al
    inc     di
    cmp     si, offset xq_mbidx + XQ_MBN
    jb      4b
    sti
    mov     si, offset xq_t_post
    call    mk_x
    mov     si, offset xq_k_v
    mov     bx, offset xq_buf
    mov     cx, XQ_MBN
    call    xq_pr
    call    out_nl
    jmp     xm_exit

/* ---------------------------------------------------------------- XPCB, XPCBS */
xc_af:                                  /* the as-found index word, read twice */
    mov     byte ptr [xq_wr], 0
    mov     si, offset xq_t_af
    mov     ax, 0x0B00
    call    xq_mark
    cli
    mov     dx, 0x0B00
    in      ax, dx
    mov     word ptr [xq_a0b00], ax
    in      ax, dx
    mov     word ptr [xq_w2], ax
    sti
    mov     si, offset xq_t_af
    call    mk_x
    mov     si, offset xq_k_i0b00
    call    mk_key
    mov     ax, word ptr [xq_a0b00]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [xq_w2]
    call    out_x4
    jmp     out_nl

xc_row:                                 /* AX = index word: 0x0B02 twice, 0x0B00 once */
    mov     word ptr [xq_widx], ax
    call    xq_tagw
    mov     ax, 0x0B02
    call    xq_mark
    cli
    mov     byte ptr [xq_wr], 1
    mov     dx, 0x0B00
    mov     ax, word ptr [xq_widx]
    out     dx, ax
    mov     dx, 0x0B02
    mov     cx, 2
    mov     di, offset xq_buf
    call    xq_rd
    mov     dx, 0x0B00
    in      ax, dx
    mov     word ptr [xq_w2], ax
    sti
    mov     si, offset xq_tag
    call    mk_x
    mov     si, offset xq_k_v
    mov     bx, offset xq_buf
    call    xq_pr
    mov     si, offset xq_k_ix
    call    mk_key
    mov     ax, word ptr [xq_w2]
    call    out_x4
    jmp     out_nl

sec_xpcb:
    mov     si, offset nm_xpcb
    mov     eax, WD_10S
    mov     bx, offset xc_exit
    call    sec_begin
    call    xc_af
    mov     si, offset xq_cbidx
1:  push    si
    mov     ax, word ptr [si]
    call    xc_row
    pop     si
    add     si, 2
    cmp     si, offset xq_cbidx + 2 * XQ_CBN
    jb      1b
xc_exit:
    call    sec_disarm
    cmp     byte ptr [xq_wr], 0
    je      1f
    cli
    mov     dx, 0x0B00
    mov     ax, word ptr [xq_a0b00]
    out     dx, ax
    in      ax, dx
    sti
    movzx   edx, ax
    movzx   eax, word ptr [xq_a0b00]
    mov     si, offset xq_r0b00
    mov     cx, 0x0004
    mov     bl, 3
    call    rs_line
1:  call    sec_end
    ret

sec_xpcbs:
    mov     si, offset nm_xpcbs
    mov     eax, WD_20S
    mov     bx, offset xc_exit
    call    sec_begin
    call    xc_af
    mov     byte ptr [xq_cur], 0
1:  mov     al, byte ptr [xq_cur]
    mov     ah, 'S'
    call    xq_tagb
    mov     ax, 0x0B02
    call    xq_mark
    movzx   bx, byte ptr [xq_cur]
    mov     di, offset xq_buf
    mov     cx, 16
    cli
    mov     byte ptr [xq_wr], 1
2:  mov     ax, bx
    mov     dx, 0x0B00
    out     dx, ax
    mov     dx, 0x0B02
    in      al, dx
    mov     byte ptr [di], al
    inc     di
    inc     bx
    loop    2b
    sti
    mov     si, offset xq_tag
    call    mk_x
    mov     si, offset xq_k_v
    mov     bx, offset xq_buf
    mov     cx, 16
    call    xq_pr
    call    out_nl
    add     byte ptr [xq_cur], 16
    jnz     1b
    mov     si, offset xq_t_post
    mov     ax, 0x0B02
    call    xq_mark
    mov     si, offset xq_cbidx
    mov     di, offset xq_buf
    cli
3:  lodsw
    mov     dx, 0x0B00
    out     dx, ax
    mov     dx, 0x0B02
    in      al, dx
    mov     byte ptr [di], al
    inc     di
    cmp     si, offset xq_cbidx + 2 * XQ_CBN
    jb      3b
    sti
    mov     si, offset xq_t_post
    call    mk_x
    mov     si, offset xq_k_v
    mov     bx, offset xq_buf
    mov     cx, XQ_CBN
    call    xq_pr
    call    out_nl
    jmp     xc_exit

    VARS
xq_port:    .word 0
xq_trial:   .word 0
xq_n:       .word 0
xq_a0b00:   .word 0
xq_w2:      .word 0
xq_widx:    .word 0
xq_a411:    .byte 0
xq_ix:      .byte 0
xq_cur:     .byte 0
xq_first:   .byte 0
xq_wr:      .byte 0
xq_tag:     .space 8
xq_buf:     .space 32
    ENDVARS
