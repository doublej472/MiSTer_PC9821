/* sec_m640.inc - /M640 (XE10G.COM): port 0xCC in SETUP's 640K floppy mode (0x00BE bit 0 = 0; the
 * FDC at 0xC8/0xCA/0xCC, IRQ10), todo/capture-pending/port-0cc-rdy.md. XE10T /FDC2 /M640 never
 * completed a SENSE DRIVE STATUS on the Xe10 (docs/probes/XUNI-XE10-FDC2M.TXT, st3=FF every row)
 * while its RST640 row, which resets through 0xCC <- 98 then 18, did get SENSE INTERRUPT STATUS
 * answers. So this section resets first the same way, keeps IR10 and IR11 masked throughout (a
 * drive's ready change interrupts the 765, and the BIOS's IRQ10 handler would take the result
 * phase), drains SENSE INTERRUPT STATUS after every 0xCC write, and records where a failed
 * command stopped and the MSR there.
 *
 * Rows:
 *   RST           0xCC <- 98, ten 0x5F writes, 18; 50 ms; SIS drained; SPECIFY 03 C1 46
 *                 (HSFLOP.PDR's bytes, as XE10T /FDC2).
 *   S<ww>U<u>     for 0xCC <- 18, 10, 08, 00 (bit 3 the motor, bit 4 as the reset row leaves it,
 *                 then cleared, which is XE10T's 08/00): 500 ms, then per unit 0 and 1 SIS
 *                 drained and SENSE DRIVE STATUS; ST3, then 0xCC read at once and on each change
 *                 for 20 ms (6 kept, ARTIC ticks from the ST3 byte).
 *   `X M640 <tag> w=HH sis=<st0[pcn],..> st3=HH stage=d msr=HH cc=v:t,..`; stage 0 = done,
 *   1 = the opcode not taken, 2 = the unit byte not taken, 3 = no result byte (msr = the MSR
 *   last read). The 765's command, result and SIS formats: uPD765A data sheet.
 * At the end the reset again and the BIOS's own hand-back (BDA 0x05D7 <- 96, 0xCC <- 09, 0C,
 * BANK7@0x77B3, as XE10T's fdc2_exit), IMR_S restored. Reboot after /M640.
 */
tc_m640:    .asciz "W: 0xCA (SIS/SPECIFY 03 C1 46/SDS), 0xCC=98,18,10,08,00,09,0C, 0x0A (IMR bits 2,3, restored), BDA 05D7"
nm_m640:    .asciz "M640"
m6_k_w:     .asciz "w"
m6_k_sis:   .asciz "sis"
m6_k_st3:   .asciz "st3"
m6_k_stage: .asciz "stage"
m6_k_msr:   .asciz "msr"
m6_k_cc:    .asciz "cc"
m6_n_imr:   .asciz "IMR_S"
m6_n_hand:  .asciz "PCC_HANDBACK_0CC"
m6_not640:  .asciz "1mb_mode_set_SETUP_640K"
m6_tg_rst:  .asciz "RST"
m6_st:      .asciz "imr_s="
m6_st_be:   .asciz " p00BE="
m6_st_c8:   .asciz " p00C8="
m6_st_cc:   .asciz " p00CC="
m6_ws:      .byte 0x18, 0x10, 0x08, 0x00, 0xFF
m6_tag:     .space 6
m6_imr:     .byte 0
m6_kw:      .byte 0
m6_i:       .byte 0
m6_w:       .byte 0
m6_u:       .byte 0
m6_b:       .byte 0
m6_st3:     .byte 0
m6_stage:   .byte 0
m6_msr:     .byte 0
m6_ccn:     .byte 0
m6_ccv:     .space 6
m6_cct:     .space 6*4
m6_t0:      .long 0
m6_sisn:    .byte 0
m6_sis:     .space 16

m6_settle:                              /* ten writes to the 0x5F wait port */
    push    ax
    push    cx
    mov     cx, 10
1:  out     0x5F, al
    loop    1b
    pop     cx
    pop     ax
    ret

/* m6_out: AL -> 0xCA once MSR (0xC8) reads RQM=1 DIO=0, 500 ms; CF = timeout ([m6_msr] the last MSR) */
m6_out:
    push    eax
    mov     byte ptr [m6_b], al
    mov     eax, T_500MS
    call    dl_start
1:  in      al, 0xC8
    mov     byte ptr [m6_msr], al
    and     al, 0xC0
    cmp     al, 0x80
    je      2f
    call    dl_check
    jnc     1b
    pop     eax
    stc
    ret
2:  mov     al, byte ptr [m6_b]
    out     0xCA, al
    call    m6_settle
    pop     eax
    clc
    ret

/* m6_in: a result byte from 0xCA once MSR reads RQM=1 DIO=1, 500 ms -> AL (FF, CF: timeout) */
m6_in:
    push    ebx
    mov     eax, T_500MS
    call    dl_start
1:  in      al, 0xC8
    mov     byte ptr [m6_msr], al
    and     al, 0xC0
    cmp     al, 0xC0
    je      2f
    call    dl_check
    jnc     1b
    mov     al, 0xFF
    pop     ebx
    stc
    ret
2:  in      al, 0xCA
    call    m6_settle
    pop     ebx
    clc
    ret

/* m6_sis1: SENSE INTERRUPT STATUS -> AL = ST0 (80 none, FF failed), AH = PCN */
m6_sis1:
    push    bx
    mov     al, 0x08
    call    m6_out
    jc      9f
    call    m6_in
    jc      9f
    mov     bl, al
    mov     bh, 0
    cmp     al, 0x80
    je      8f
    call    m6_in
    mov     bh, al
8:  mov     ax, bx
    pop     bx
    ret
9:  mov     ax, 0x00FF
    pop     bx
    ret

/* m6_drain: SIS until 80, a failure, or 8 answers, into m6_sis/m6_sisn */
m6_drain:
    push    ax
    push    bx
    mov     byte ptr [m6_sisn], 0
    xor     bx, bx
1:  call    m6_sis1
    mov     word ptr [m6_sis + bx], ax
    inc     byte ptr [m6_sisn]
    add     bx, 2
    cmp     al, 0x80
    je      2f
    cmp     al, 0xFF
    je      2f
    cmp     bx, 16
    jb      1b
2:  pop     bx
    pop     ax
    ret

/* m6_psis: " sis=C000,C101,80" */
m6_psis:
    push    ax
    push    bx
    push    cx
    mov     si, offset m6_k_sis
    call    mk_key
    movzx   cx, byte ptr [m6_sisn]
    xor     bx, bx
1:  mov     ax, word ptr [m6_sis + bx]
    call    out_x2
    cmp     al, 0x80
    je      2f
    cmp     al, 0xFF
    je      2f
    mov     al, ah
    call    out_x2
2:  add     bx, 2
    dec     cx
    jz      3f
    mov     al, ','
    call    out_c
    jmp     1b
3:  pop     cx
    pop     bx
    pop     ax
    ret

/* m6_sds: SENSE DRIVE STATUS of unit [m6_u] -> [m6_st3], [m6_stage], the 0xCC samples */
m6_sds:
    mov     byte ptr [m6_ccn], 0
    mov     byte ptr [m6_st3], 0xFF
    mov     byte ptr [m6_stage], 1
    mov     al, 0x04
    call    m6_out
    jc      9f
    mov     byte ptr [m6_stage], 2
    mov     al, byte ptr [m6_u]
    call    m6_out
    jc      9f
    mov     byte ptr [m6_stage], 3
    call    m6_in
    jc      9f
    mov     byte ptr [m6_st3], al
    mov     byte ptr [m6_stage], 0
    call    artic_read
    mov     dword ptr [m6_t0], eax
    in      al, 0xCC
    mov     byte ptr [m6_ccv], al
    mov     dword ptr [m6_cct], 0
    mov     byte ptr [m6_ccn], 1
    mov     eax, 20 * T_1MS
    call    dl_start
1:  in      al, 0xCC
    movzx   ebx, byte ptr [m6_ccn]
    cmp     al, byte ptr [m6_ccv + ebx - 1]
    je      2f
    cmp     bl, 6
    jae     2f
    mov     byte ptr [m6_ccv + ebx], al
    push    eax
    mov     eax, dword ptr [m6_t0]
    call    artic_since
    mov     dword ptr [m6_cct + ebx*4], eax
    pop     eax
    inc     byte ptr [m6_ccn]
2:  call    dl_check
    jnc     1b
    in      al, 0xC8
    mov     byte ptr [m6_msr], al
9:  ret

/* m6_reset: 0xCC <- 98, ten 0x5F writes, 18; 50 ms; SIS drained (BIOS motor timer stopped first) */
m6_reset:
    push    es
    xor     ax, ax
    mov     es, ax
    cli
    mov     byte ptr es:[0x5D7], 0
    mov     al, 0x98
    out     0xCC, al
    call    m6_settle
    mov     al, 0x18
    out     0xCC, al
    sti
    pop     es
    mov     eax, 50 * T_1MS
    call    mk_wait
    jmp     m6_drain

/* m6_row: SI = tag -> `X M640 <tag> w=HH sis=..` (the caller adds the rest and the newline) */
m6_row:
    call    mk_x
    mov     al, byte ptr [m6_w]
    mov     si, offset m6_k_w
    call    mk_kx
    jmp     m6_psis

sec_m640:
    mov     si, offset nm_m640
    mov     eax, WD_20S
    mov     bx, offset m6_exit
    call    sec_begin
    in      al, 0x0A
    mov     byte ptr [m6_imr], al
    mov     si, offset k_STATE
    call    info_start
    mov     si, offset m6_st
    call    out_s
    call    out_x2
    mov     si, offset m6_st_be
    call    out_s
    in      al, 0xBE
    call    out_x2
    mov     si, offset m6_st_c8
    call    out_s
    in      al, 0xC8
    call    out_x2
    mov     si, offset m6_st_cc
    call    out_s
    in      al, 0xCC
    call    out_x2
    call    out_nl
    in      al, 0xBE
    test    al, 0x01
    jz      1f
    mov     si, offset m6_not640
    call    skip_line
    jmp     m6_exit
1:  cli
    mov     al, byte ptr [m6_imr]
    or      al, 0x0C
    out     0x0A, al
    sti
    mov     byte ptr [m6_kw], 1
    mov     byte ptr [m6_w], 0x98
    mov     si, offset m6_tg_rst
    mov     ax, 0x00CC
    call    row_mark
    call    m6_reset
    mov     al, 0x03
    call    m6_out
    mov     al, 0xC1
    call    m6_out
    mov     al, 0x46
    call    m6_out
    mov     si, offset m6_tg_rst
    call    m6_row
    mov     si, offset m6_k_msr
    in      al, 0xC8
    call    mk_kx
    call    out_nl
    mov     byte ptr [m6_i], 0
2:  call    mk_rearm
    movzx   bx, byte ptr [m6_i]
    mov     al, byte ptr [m6_ws + bx]
    cmp     al, 0xFF
    je      7f
    mov     byte ptr [m6_w], al
    out     0xCC, al
    mov     eax, T_500MS
    call    mk_wait
    mov     byte ptr [m6_u], 0
3:  mov     al, byte ptr [m6_w]
    mov     ah, 'S'
    call    xq_tagb
    mov     di, offset m6_tag
    push    ds
    pop     es
    mov     cx, 3
    rep     movsb
    mov     byte ptr [m6_tag + 3], 'U'
    mov     al, byte ptr [m6_u]
    add     al, '0'
    mov     byte ptr [m6_tag + 4], al
    mov     byte ptr [m6_tag + 5], 0
    mov     si, offset m6_tag
    mov     ax, 0x00CA
    call    row_mark
    call    m6_drain
    call    m6_sds
    mov     si, offset m6_tag
    call    m6_row
    mov     al, byte ptr [m6_st3]
    mov     si, offset m6_k_st3
    call    mk_kx
    mov     si, offset m6_k_stage
    call    mk_key
    movzx   eax, byte ptr [m6_stage]
    call    out_d
    mov     al, byte ptr [m6_msr]
    mov     si, offset m6_k_msr
    call    mk_kx
    mov     si, offset m6_k_cc
    call    mk_key
    movzx   cx, byte ptr [m6_ccn]
    xor     ebx, ebx
    test    cx, cx
    jnz     4f
    mov     al, '-'
    call    out_c
    jmp     6f
4:  mov     al, byte ptr [m6_ccv + ebx]
    call    out_x2
    mov     al, ':'
    call    out_c
    mov     eax, dword ptr [m6_cct + ebx*4]
    call    out_d
    inc     ebx
    dec     cx
    jz      6f
    mov     al, ','
    call    out_c
    jmp     4b
6:  call    out_nl
    inc     byte ptr [m6_u]
    cmp     byte ptr [m6_u], 2
    jb      3b
    inc     byte ptr [m6_i]
    jmp     2b
7:  call    m6_reset
m6_exit:
    call    sec_disarm
    cmp     byte ptr [m6_kw], 0
    je      1f
    mov     byte ptr [m6_kw], 0
    push    es
    xor     ax, ax
    mov     es, ax
    cli
    mov     byte ptr es:[0x5D7], 0x96
    mov     al, 0x09
    out     0xCC, al
    out     0x5F, al
    mov     al, 0x0C
    out     0xCC, al
    sti
    pop     es
    mov     si, offset m6_n_hand
    mov     eax, 0x0C
    call    rs_default
    cli
    mov     al, byte ptr [m6_imr]
    out     0x0A, al
    sti
    mov     dx, 0x0A
    mov     al, byte ptr [m6_imr]
    mov     si, offset m6_n_imr
    call    rs_port8
1:  call    sec_end
    ret
