/* sec_pcmk.inc - /PCMK (XE10M.COM): the -86 PCM's rate table and FIFO interrupt, silent (plan
 * K9.1 silent part, K9.4). Every FIFO byte written is 00 (a signed zero sample); IRQ12 is masked
 * in the slave IMR and only its IRR bit is read. Refused when 0xA468 bit 7 (playing) is set.
 *
 * COLD: 0xA466, 0xA468, 0xA46A read twice each, the section's first touch of the PCM ports.
 * LR idx=0..7: 0xA468 <- idx (stopped): 0xA466 bit 0 toggles in 50 ms (n) and the ARTIC span
 *   from the first toggle to the end of the window.
 * DRAIN idx=0..7: 8192 bytes into the reset FIFO (0xA46A as found), 0xA468 <- 80|idx, ARTIC
 *   ticks to 0xA466 bit 6.
 * DACRB: 0xA46A <- 00..FF with 0xA468 bit 5 clear, each read back (four rows of 64).
 * THR: for each threshold t (0xA46A with 0xA468 bit 5 set), (t+1)*128 + 512 bytes (at most
 *   32700) written with bit 5 clear, then 0xA468 <- A0 (idx 0): ARTIC ticks to 0xA468 bit 4
 *   (4294967295 = none in 100 ms; 0 = seen within the first tick), sixteen thresholds a row.
 * IRQDLY: the YM2608 kept off IR12 first (qp_quiet: it shares the line). Per trial: the FIFO
 *   reset, threshold 0 (128 bytes), 0xA46A <- 30 (16-bit stereo), 640 zero bytes, the slave
 *   IRR's bit 4 read (irr_pre 0/1: it must be 0 for the trial to time anything), then 0xA468 <- A0
 *   (play, interrupt enabled) and 0xA468 and the IRR read in turn until IRR bit 4 rises: pit
 *   (the play write to the rise, PIT), polls (the read pair that saw it), flag_polls (the pair
 *   whose 0xA468 read first saw bit 4); 16 trials. ACK: 0xA468 bit 4 and the slave IRR before
 *   the ack, after 0xA468 <- 20 (bit 4 clear, nothing drained), and 100 us later.
 * RESTORE: stopped, the FIFO reset, the threshold at NP2kai's reset 0x80 bytes (sound/pcm86c.c:95
 * `fifosize = 0x80`; cbus/pcm86io.c:126 `(val + 1) << 7`: written 00), 0xA46A and 0xA468 as
 * found (read-back), the slave IMR; 0x29 <- 1F and 0x110 <- 1C (ymfm ym2608::reset
 * `m_irq_enable = 0x1f`, the 0x110 mask 1C), 0xA460 as found.
 */
    .equ QP_FILL, 8192
    .equ QP_IRQFILL, 640                /* 512 bytes above the 128-byte threshold */

tc_pcmk:    .asciz "W: A468 (rates, play with zero samples, IRQ enable, FIFO reset; as found after) A46A (formats 00-FF, thresholds; as found after) A46C (00 only), IMR_S bit 4, OPNA 27=30 29 (00, then 1F) 110 (1F, then 1C), A460 bit 0 (as found after)"
nm_pcmk:    .asciz "PCMK"
qp_play:    .asciz "pcm_playing"
qp_tcold:   .asciz "COLD"
qp_tlr:     .asciz "LR"
qp_tdrain:  .asciz "DRAIN"
qp_tdac:    .asciz "DACRB"
qp_tthr:    .asciz "THR"
qp_tirq:    .asciz "IRQDLY"
qp_tack:    .asciz "ACK"
qp_ka466:   .asciz "a466"
qp_ka468:   .asciz "a468"
qp_ka46a:   .asciz "a46a"
qp_krb:     .asciz "rb"
qp_kart:    .asciz "art"
qp_kv:      .asciz "v"
qp_fpit:    .asciz "pit"
qp_fpoll:   .asciz "polls"
qp_tn:      .word qp_fpit, qp_fpoll, qp_firr, qp_fpre
qp_n468:    .asciz "PA468"
qp_n46a:    .asciz "PA46A_DAC"
qp_nthr:    .asciz "PA46A_THRESHOLD"
qp_n29:     .asciz "OPNA_29"
qp_n110:    .asciz "OPNA_110"
qp_n460:    .asciz "PA460"
qp_firr:    .asciz "flag_polls"
qp_fpre:    .asciz "irr_pre"

/* ---------------------------------------------------------------- helpers */
qp_o68:                                 /* AL -> 0xA468 */
    push    dx
    mov     dx, 0xA468
    out     dx, al
    pop     dx
    ret
qp_o6a:                                 /* AL -> 0xA46A */
    push    dx
    mov     dx, 0xA46A
    out     dx, al
    pop     dx
    ret
qp_i66:
    push    dx
    mov     dx, 0xA466
    in      al, dx
    pop     dx
    ret
qp_i68:
    push    dx
    mov     dx, 0xA468
    in      al, dx
    pop     dx
    ret

/* qp_reset: AL = rate bits and bit 5 -> stopped, the FIFO reset (bit 3 pulsed) */
qp_reset:
    push    ax
    and     al, 0x27
    or      al, 0x08
    call    qp_o68
    and     al, 0x27
    call    qp_o68
    pop     ax
    ret

/* qp_fill: ECX = bytes of 00 into 0xA46C */
qp_fill:
    push    ax
    push    ecx
    push    dx
    mov     dx, 0xA46C
    xor     al, al
1:  out     dx, al
    dec     ecx
    jnz     1b
    pop     dx
    pop     ecx
    pop     ax
    ret

/* qp_quiet: keep the YM2608 off IR12 (it shares the line with the PCM): with 0xA460 bit 0 set,
 * 0x27 <- 30 (timers stopped, flags reset), 0x29 <- 00, 0x110 <- 1F (every flag masked); then
 * 0xA460 as found. qp_loud puts 0x29 and 0x110 at ymfm ym2608::reset's 1F and 1C. */
qp_quiet:
    mov     bx, offset qp_qlist
    jmp     qp_olist
qp_loud:
    mov     bx, offset qp_llist
qp_olist:
    push    dx
    mov     byte ptr [qp_opw], 1
    mov     dx, 0xA460
    mov     al, byte ptr [qp_v460]
    or      al, 1
    out     dx, al
1:  mov     dx, word ptr [bx]
    test    dx, dx
    jz      2f
    mov     ax, word ptr [bx + 2]
    call    mk_oput
    add     bx, 4
    jmp     1b
2:  mov     dx, 0xA460
    mov     al, byte ptr [qp_v460]
    out     dx, al
    pop     dx
    ret
qp_qlist:   .word 0x188, 0x3027, 0x188, 0x0029, 0x18C, 0x1F10, 0
qp_llist:   .word 0x188, 0x1F29, 0x18C, 0x1C10, 0

/* ---------------------------------------------------------------- K9.1 */
qp_lr:                                  /* BL = idx */
    mov     si, offset qp_tlr
    mov     ax, 0xA466
    call    row_mark
    mov     al, bl
    call    qp_reset
    xor     ecx, ecx
    xor     edi, edi
    cli
    call    qp_i66
    mov     bh, al
    mov     eax, 15360
    call    dl_start
1:  mov     si, 256
2:  call    qp_i66
    xor     bh, al
    test    bh, 1
    mov     bh, al
    jz      3f
    inc     ecx
    cmp     ecx, 1
    jne     3f
    call    artic_read
    mov     edi, eax
3:  dec     si
    jnz     2b
    call    dl_check
    jnc     1b
    mov     eax, edi
    call    artic_since
    mov     edi, eax
    sti
    mov     si, offset qp_tlr
    call    mk_x
    PS      " idx="
    movzx   eax, bl
    call    out_d
    PS      " n="
    mov     eax, ecx
    call    out_d
    PS      " span="
    mov     eax, edi
    test    ecx, ecx
    jnz     4f
    xor     eax, eax
4:  call    out_d
    jmp     out_nl

qp_drain:                               /* BL = idx */
    mov     si, offset qp_tdrain
    mov     ax, 0xA468
    call    row_mark
    mov     al, bl
    call    qp_reset
    mov     ecx, QP_FILL
    call    qp_fill
    cli
    mov     al, bl
    or      al, 0x80
    call    qp_o68
    call    artic_read
    mov     edi, eax
    mov     eax, T_1S
    call    dl_start
1:  call    qp_i66
    test    al, 0x40
    jnz     2f
    call    dl_check
    jnc     1b
2:  mov     dl, al
    mov     eax, edi
    call    artic_since
    mov     edi, eax
    mov     al, bl
    call    qp_reset
    sti
    mov     si, offset qp_tdrain
    call    mk_x
    PS      " idx="
    movzx   eax, bl
    call    out_d
    PS      " bytes=8192 dac="
    mov     al, byte ptr [qp_v6a]
    call    out_x2
    mov     eax, edi
    mov     si, offset qp_kart
    call    out_kd
    mov     al, dl
    mov     si, offset qp_ka466
    call    mk_kx
    jmp     out_nl

/* ---------------------------------------------------------------- K9.4 */
qp_dac:
    mov     si, offset qp_tdac
    mov     ax, 0xA46A
    call    row_mark
    xor     al, al
    call    qp_reset
    xor     bx, bx
1:  mov     al, bl
    call    qp_o6a
    push    dx
    mov     dx, 0xA46A
    in      al, dx
    pop     dx
    mov     byte ptr [qp_buf + bx], al
    inc     bl
    jnz     1b
    mov     al, byte ptr [qp_v6a]
    call    qp_o6a
    xor     bx, bx
2:  mov     si, offset qp_tdac
    call    mk_x
    PS      " v="
    mov     al, bl
    call    out_x2
    mov     si, offset qp_krb
    push    bx
    add     bx, offset qp_buf
    mov     cx, 64
    call    mk_hexs
    pop     bx
    call    out_nl
    add     bx, 64
    cmp     bx, 256
    jb      2b
    ret

/* qp_thr: AL = threshold -> EAX = ticks from the play write to 0xA468 bit 4 (0: none) */
qp_thr1:
    push    bx
    push    ecx
    mov     bl, al
    mov     al, 0x20
    call    qp_reset
    mov     al, bl
    call    qp_o6a
    xor     al, al
    call    qp_o68
    movzx   ecx, bl
    inc     ecx
    shl     ecx, 7
    add     ecx, 512
    cmp     ecx, 32700
    jbe     1f
    mov     ecx, 32700
1:  call    qp_fill
    cli
    mov     al, 0xA0
    call    qp_o68
    call    artic_read
    mov     ecx, eax
    mov     eax, T_100MS
    call    dl_start
2:  call    qp_i68
    test    al, 0x10
    jnz     3f
    call    dl_check
    jnc     2b
    or      eax, -1                     /* none in 100 ms: 4294967295 (a hit may read 0) */
    jmp     4f
3:  mov     eax, ecx
    call    artic_since
4:  push    eax
    xor     al, al
    call    qp_reset
    sti
    pop     eax
    pop     ecx
    pop     bx
    ret

qp_thr:
    xor     bx, bx
1:  call    mk_rearm
    mov     si, offset qp_tthr
    mov     ax, 0xA46A
    call    row_mark
    xor     di, di
2:  mov     ax, di
    add     al, bl
    call    qp_thr1
    push    di
    shl     di, 2
    mov     dword ptr [qp_d + di], eax
    pop     di
    inc     di
    cmp     di, 16
    jb      2b
    mov     si, offset qp_tthr
    call    mk_x
    PS      " t="
    mov     al, bl
    call    out_x2
    mov     si, offset qp_kart
    push    bx
    mov     bx, offset qp_d
    mov     cx, 16
    call    mk_decs
    pop     bx
    call    out_nl
    add     bx, 16
    cmp     bx, 256
    jb      1b
    ret

qp_irq:
    mov     si, offset qp_tirq
    mov     ax, 0xA46C
    call    row_mark
    call    tr_reset
    call    qp_quiet
    mov     cx, 16
1:  push    cx
    call    wd_check
    mov     al, 0x20                    /* the FIFO reset, threshold 0 (128 bytes) */
    call    qp_reset
    xor     al, al
    call    qp_o6a
    xor     al, al
    call    qp_o68
    mov     al, 0x30                    /* 16-bit stereo: 4 bytes a frame */
    call    qp_o6a
    mov     ecx, QP_IRQFILL
    call    qp_fill
    cli
    call    mk_irrs
    shr     al, 4
    and     al, 1
    movzx   edi, al                     /* IRR bit 4 before the play write */
    call    pit_read
    mov     si, ax
    mov     al, 0xA0                    /* play, interrupt enabled, rate index 0 */
    call    qp_o68
    xor     bx, bx
    xor     cx, cx
2:  inc     cx
    call    qp_i68
    test    al, 0x10
    jz      21f
    test    bx, bx
    jnz     21f
    mov     bx, cx                      /* the read that first saw 0xA468 bit 4 */
21: in      al, 0x08
    test    al, 0x10
    jnz     3f
    cmp     cx, 0xFFFF
    jb      2b
    xor     cx, cx
3:  push    cx
    call    pit_read
    push    ax
    xor     al, al
    call    qp_reset
    sti
    pop     dx
    movzx   edx, dx
    movzx   eax, si
    call    pit_sub
    pop     cx
    push    bx
    xor     bx, bx
    call    tr_put
    movzx   eax, cx
    inc     bx
    call    tr_put
    pop     ax
    movzx   eax, ax
    inc     bx
    call    tr_put
    mov     eax, edi
    inc     bx
    call    tr_put
    call    tr_next
    pop     cx
    dec     cx
    jnz     1b
    mov     word ptr [tr_names], offset qp_tn
    mov     si, offset qp_tirq
    mov     cx, 4
    call    tr_print
    /* the ack with nothing drained */
    mov     si, offset qp_tack
    mov     ax, 0xA468
    call    row_mark
    cli
    call    qp_i68
    mov     byte ptr [qp_buf], al
    call    mk_irrs
    mov     byte ptr [qp_buf+1], al
    mov     al, 0x20
    call    qp_o68
    call    qp_i68
    mov     byte ptr [qp_buf+2], al
    call    mk_irrs
    mov     byte ptr [qp_buf+3], al
    mov     ecx, 31
    call    artic_read
    mov     edi, eax
4:  mov     eax, edi
    call    artic_since
    cmp     eax, ecx
    jb      4b
    call    qp_i68
    mov     byte ptr [qp_buf+4], al
    call    mk_irrs
    mov     byte ptr [qp_buf+5], al
    mov     al, 0x20
    call    qp_reset
    sti
    mov     si, offset qp_tack
    call    mk_x
    mov     si, offset qp_kv
    mov     bx, offset qp_buf
    mov     cx, 6
    call    mk_hexs
    jmp     out_nl

/* ---------------------------------------------------------------- the section */
sec_pcmk:
    mov     si, offset nm_pcmk
    mov     eax, WD_20S
    mov     bx, offset qp_exit
    call    sec_begin
    mov     byte ptr [qp_ran], 0
    mov     si, offset qp_tcold
    mov     ax, 0xA466
    call    row_mark
    push    cs
    pop     es
    mov     di, offset qp_buf
    mov     dx, 0xA466
1:  in      al, dx
    stosb
    in      al, dx
    stosb
    add     dx, 2
    cmp     dx, 0xA46C
    jb      1b
    mov     si, offset qp_tcold
    call    mk_x
    mov     cx, 2
    mov     bx, offset qp_buf
    mov     si, offset qp_ka466
    call    mk_hexs
    add     bx, 2
    mov     si, offset qp_ka468
    call    mk_hexs
    add     bx, 2
    mov     si, offset qp_ka46a
    call    mk_hexs
    PS      " a460="
    mov     dx, 0xA460
    in      al, dx
    call    out_x2
    call    out_nl
    mov     dx, 0xA460
    in      al, dx
    cmp     al, 0xFF
    jne     2f
    mov     si, offset mk_absent
    call    skip_line
    jmp     qp_end
2:  mov     al, byte ptr [qp_buf+2]
    mov     byte ptr [qp_v68], al
    mov     al, byte ptr [qp_buf+4]
    mov     byte ptr [qp_v6a], al
    test    byte ptr [qp_v68], 0x80
    jz      3f
    mov     si, offset qp_play
    call    skip_line
    jmp     qp_end
3:  mov     dx, 0xA460
    in      al, dx
    mov     byte ptr [qp_v460], al
    mov     byte ptr [qp_opw], 0
    in      al, 0x0A
    mov     byte ptr [qp_imrs], al
    mov     byte ptr [qp_ran], 1
    cli
    or      al, 0x10
    out     0x0A, al
    sti
    xor     bl, bl
4:  call    qp_lr
    inc     bl
    cmp     bl, 8
    jb      4b
    call    mk_rearm
    xor     bl, bl
5:  call    qp_drain
    inc     bl
    cmp     bl, 8
    jb      5b
    call    mk_rearm
    call    qp_dac
    call    qp_thr
    call    mk_rearm
    call    qp_irq
qp_exit:
    call    sec_disarm
    cmp     byte ptr [qp_ran], 0
    je      qp_end
    cli
    mov     al, byte ptr [qp_v68]
    and     al, 0x07
    or      al, 0x20
    call    qp_reset
    xor     al, al
    call    qp_o6a                      /* the threshold: NP2kai's reset 0x80 bytes */
    mov     al, byte ptr [qp_v68]
    and     al, 0x07
    call    qp_reset
    mov     al, byte ptr [qp_v6a]
    call    qp_o6a
    mov     al, byte ptr [qp_v68]
    and     al, 0xEF
    call    qp_o68
    cmp     byte ptr [qp_opw], 0
    je      1f
    call    qp_loud
1:  mov     al, 0x0A
    out     0x08, al
    mov     al, byte ptr [qp_imrs]
    out     0x0A, al
    sti
    mov     si, offset qp_nthr
    xor     eax, eax
    call    rs_default
    cmp     byte ptr [qp_opw], 0
    je      1f
    mov     si, offset qp_n29
    mov     eax, 0x1F
    call    rs_default
    mov     si, offset qp_n110
    mov     eax, 0x1C
    call    rs_default
    mov     dx, 0xA460
    mov     al, byte ptr [qp_v460]
    mov     si, offset qp_n460
    call    rs_port8
1:
    mov     dx, 0xA46A
    mov     al, byte ptr [qp_v6a]
    mov     si, offset qp_n46a
    call    rs_port8
    call    qp_i68
    mov     ah, al
    and     ah, 0xEF
    mov     al, byte ptr [qp_v68]
    and     al, 0xEF
    mov     si, offset qp_n468
    call    mk_rs8
    mov     dx, 0x0A
    mov     al, byte ptr [qp_imrs]
    mov     si, offset mk_imrs
    call    rs_port8
qp_end:
    call    sec_end
    ret

    VARS
    .p2align 2
qp_d:       .space 64
qp_buf:     .space 256
qp_v68:     .byte 0
qp_v6a:     .byte 0
qp_imrs:    .byte 0
qp_ran:     .byte 0
qp_opw:     .byte 0
qp_v460:    .byte 0
    ENDVARS
