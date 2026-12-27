/* sec_egch.inc - XE10D.COM (l_d_tab.inc): /EGCH, the 0x04A2 hang isolate
 * (docs/dev/pc9821-port-status.md, the EGC file reads). Kit 13 step 28 froze in `ROW EGCF R8_04A2E`: byte reads of
 * 0x04A2 with 0x6A <- 07, 05 (the EGC mode bit) and 0x7C <- 00, no EGC register written. The kit runs this
 * section last, in its own boot, after the same tail as kit 13 (OPNAX /G, /OPNIRQ, RSTDTR).
 *
 * Rows, each 1 048 576 `in al,dx` in 64 chunks of 16 384 under cli. Before each chunk a committed line
 * `ROW EGCH <tag> c=<k> t=<ARTIC>`; inside it the text-VRAM word at A000:009E (row 0, column 79, attribute
 * E1 while the section runs) goes up by one every 64 reads, so a hang shows on the screen as well as on disk:
 *   H8_04A2A  0x04A2 in the as-found state (kit 13 state A, which never hung)
 *   H8_04A2E  0x04A2 in state E (6A <- 07, 05; 7C <- 00): the row that froze
 *   H8_04A8E  0x04A8 in state E, the floor port of todo/capture-pending/xe10-io-timing-egc.md (a)
 *   H16_04A0C `in ax,dx` at 0x04A0 in state C (6A 07 04 06, 7C 00, A6 00: the EGC and the GRCG off, page
 *             0), the word read kit 13 left out of /EGCF as a freeze suspect (sec_io.inc's header)
 * After each row `X EGCH <tag> chunks= art= cmin= cmax= cell= nmi= to=`: ARTIC ticks over the row and the
 * shortest and longest chunk, the counter's value, the NMIs taken (INT 02 on a counting stub for the whole
 * section) and the ARTIC reads that ran out of their bound.
 *
 * Reading a hang: a last line `c=<k>` with the screen counter frozen is a bus cycle that never ended; a
 * counter still moving is a software loop; nmi>0 in an earlier row is an NMI. The ARTIC reads here are
 * bounded (EGCH_SPIN reads; an expiry counts in to= and the value read so far is used), unlike lib.inc's
 * artic_read and artic_lo, which the harness still calls outside the rows.
 *
 * References: NP2kai attaches only write handlers to 0x04A0-0x04AF (`io/egc.c` egc_bind), and MAME maps the
 * range write-only (`src/mame/nec/pc9801.cpp`); neither predicts a stall. Expected on the Xe10 from kit 13:
 * each read about 6.0-7.0 us (docs/probes/KIT13-XE10-EGCF1.TXT), so a row takes about 7 s.
 *
 * RESTORE: the EGC off, the GRCG off, page 0 (6A 07 04 06, 7C 00, A6 00), the text word and attribute, the
 * INT 02 vector.
 */
    .equ EGCH_SPIN,  2000              /* reads per bounded ARTIC loop: far above the few a read takes */
    .equ EGCH_CELL,  0x009E

tc_egch:    .asciz "R: 04A2 04A8 (EGC file, byte reads), 04A0 (word reads). W: 6A (07 05, then 07 04 06), 7C 00, A6 00, A000:009E A200:009E (put back), INT 02 vector (put back)"
nm_egch:    .asciz "EGCH"
eh_ta2a:    .asciz "H8_04A2A"
eh_ta2e:    .asciz "H8_04A2E"
eh_ta8e:    .asciz "H8_04A8E"
eh_tw0c:    .asciz "H16_04A0C"
eh_nv02:    .asciz "INT02_VECTOR"
eh_ncell:   .asciz "TRAM_009E"
eh_natt:    .asciz "TATTR_009E"
eh_nmode:   .asciz "EGC_GRCG_OFF"

    VARS
eh_nmi:     .word 0
eh_to:      .word 0
eh_v02:     .long 0
eh_cell:    .word 0
eh_attr:    .word 0
eh_port:    .word 0
eh_k:       .word 0
eh_t0:      .long 0
eh_tc:      .long 0
eh_cmin:    .long 0
eh_cmax:    .long 0
eh_tag:     .word 0
eh_w:       .byte 0
    ENDVARS

/* eh_stub: the INT 02 handler for the section: counts and returns */
eh_stub:
    inc     word ptr cs:[eh_nmi]
    iret

/* eh_lo: BX = a coherent ARTIC low word, at most EGCH_SPIN tries; clobbers AX, CX, DX */
eh_lo:
    mov     dx, 0x5C
    in      ax, dx
    mov     cx, EGCH_SPIN
1:  mov     bx, ax
    in      ax, dx
    push    ax
    sub     ax, bx
    cmp     ax, 2
    pop     ax
    jbe     2f
    loop    1b
    inc     word ptr [eh_to]
2:  mov     bx, ax
    ret

/* eh_art: EAX = the 24-bit ARTIC count, the high byte read until it holds, at most EGCH_SPIN times */
eh_art:
    push    bx
    push    cx
    push    dx
    push    si
    mov     si, EGCH_SPIN
1:  in      al, 0x5F
    push    ax
    call    eh_lo
    pop     ax
    mov     ah, al
    in      al, 0x5F
    cmp     al, ah
    je      2f
    dec     si
    jnz     1b
    inc     word ptr [eh_to]
2:  movzx   eax, al
    shl     eax, 16
    mov     ax, bx
    pop     si
    pop     dx
    pop     cx
    pop     bx
    ret

/* eh_row: SI = tag, DX = port. The 64 chunks, then the X line. */
eh_row:
    mov     word ptr [eh_tag], si
    mov     word ptr [eh_port], dx
    mov     dword ptr [eh_cmin], 0x00FFFFFF
    mov     dword ptr [eh_cmax], 0
    mov     ax, 0xA000
    mov     es, ax
    mov     word ptr es:[EGCH_CELL], 0
    call    eh_art
    mov     dword ptr [eh_t0], eax
    mov     word ptr [eh_k], 0
1:  call    mk_rearm
    mov     si, offset k_ROW            /* ROW EGCH <tag> c=<k> t=<ARTIC>, committed */
    call    info_start
    mov     si, word ptr [eh_tag]
    call    out_s
    PS      " c="
    movzx   eax, word ptr [eh_k]
    call    out_d
    PS      " t="
    call    eh_art
    mov     dword ptr [eh_tc], eax
    call    out_x8
    call    out_nl
    call    out_flush
    mov     ax, 0xA000
    mov     es, ax
    mov     dx, word ptr [eh_port]
    mov     bx, 256
    cli
2:  mov     cx, 64
    cmp     byte ptr [eh_w], 0
    jne     6f
3:  in      al, dx
    loop    3b
    jmp     7f
6:  in      ax, dx
    loop    6b
7:  inc     word ptr es:[EGCH_CELL]
    dec     bx
    jnz     2b
    call    eh_art
    sti
    sub     eax, dword ptr [eh_tc]
    and     eax, 0x00FFFFFF
    cmp     eax, dword ptr [eh_cmin]
    jae     4f
    mov     dword ptr [eh_cmin], eax
4:  cmp     eax, dword ptr [eh_cmax]
    jbe     5f
    mov     dword ptr [eh_cmax], eax
5:  inc     word ptr [eh_k]
    cmp     word ptr [eh_k], 64
    jb      1b
    call    eh_art
    sub     eax, dword ptr [eh_t0]
    and     eax, 0x00FFFFFF
    push    eax
    mov     si, word ptr [eh_tag]
    call    mk_x
    PS      " chunks=64 art="
    pop     eax
    call    out_d
    PS      " cmin="
    mov     eax, dword ptr [eh_cmin]
    call    out_d
    PS      " cmax="
    mov     eax, dword ptr [eh_cmax]
    call    out_d
    PS      " cell="
    mov     ax, 0xA000
    mov     es, ax
    mov     ax, word ptr es:[EGCH_CELL]
    call    out_x4
    PS      " nmi="
    movzx   eax, word ptr [eh_nmi]
    call    out_d
    PS      " to="
    movzx   eax, word ptr [eh_to]
    call    out_d
    call    out_nl
    jmp     out_flush

eh_off:                                 /* the EGC and the GRCG off, page 0, as sec_k13.inc ke_off */
    mov     al, 0x00
    out     0x7C, al
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x04
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    mov     al, 0x00
    out     0xA6, al
    ret

sec_egch:
    mov     si, offset nm_egch
    mov     eax, WD_60S
    mov     bx, offset eh_exit
    call    sec_begin
    mov     word ptr [eh_nmi], 0
    mov     word ptr [eh_to], 0
    mov     byte ptr [eh_w], 0
    push    ds                          /* the text cell and its attribute, saved */
    mov     ax, 0xA000
    mov     ds, ax
    mov     ax, word ptr ds:[EGCH_CELL]
    mov     bx, word ptr ds:[EGCH_CELL+0x2000]
    mov     word ptr ds:[EGCH_CELL+0x2000], 0x00E1
    pop     ds
    mov     word ptr [eh_cell], ax
    mov     word ptr [eh_attr], bx
    cli                                 /* INT 02 on the counting stub */
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr es:[0x0008]
    mov     dword ptr [eh_v02], eax
    mov     word ptr es:[0x0008], offset eh_stub
    mov     word ptr es:[0x000A], cs
    pop     es
    sti
    mov     si, offset eh_ta2a
    mov     dx, 0x04A2
    call    eh_row
    mov     al, 0x07                    /* state E, as /EGCF (sec_k13.inc ke_state 'E') */
    out     0x6A, al
    mov     al, 0x05
    out     0x6A, al
    mov     al, 0x00
    out     0x7C, al
    mov     si, offset eh_ta2e
    mov     dx, 0x04A2
    call    eh_row
    mov     si, offset eh_ta8e
    mov     dx, 0x04A8
    call    eh_row
    call    eh_off                      /* state C */
    mov     byte ptr [eh_w], 1
    mov     si, offset eh_tw0c
    mov     dx, 0x04A0
    call    eh_row
eh_exit:
    call    sec_disarm
    push    cs
    pop     ds
    call    eh_off
    mov     si, offset eh_nmode
    xor     eax, eax
    xor     edx, edx
    mov     cx, 0x0102
    mov     bl, 0
    call    rs_line
    cli
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr [eh_v02]
    mov     dword ptr es:[0x0008], eax
    mov     edx, dword ptr es:[0x0008]
    sti
    mov     si, offset eh_nv02
    mov     cx, 0x0008
    mov     bl, 3
    call    rs_line
    mov     ax, 0xA000
    mov     es, ax
    mov     ax, word ptr [eh_cell]
    mov     word ptr es:[EGCH_CELL], ax
    mov     ax, word ptr [eh_attr]
    mov     word ptr es:[EGCH_CELL+0x2000], ax
    movzx   eax, word ptr [eh_cell]
    movzx   edx, word ptr es:[EGCH_CELL]
    mov     si, offset eh_ncell
    mov     cx, 0x0004
    mov     bl, 3
    call    rs_line
    movzx   eax, word ptr [eh_attr]
    movzx   edx, word ptr es:[EGCH_CELL+0x2000]
    mov     si, offset eh_natt
    mov     cx, 0x0004
    mov     bl, 3
    call    rs_line
    push    cs
    pop     es
    call    sec_end
    ret
