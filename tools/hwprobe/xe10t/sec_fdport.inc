/* sec_fdport.inc - /FDPORT (XE10N): the floppy interface's port decode and the ready
 * interrupt a motor-bit rise raises. Plan items K6.8 and C6 (and K11.8's FDC part).
 *
 *   RD pppp   each of 0x00BE, 0x00BF, 0x00C8, 0x00CA, 0x00CC and their ^0x20 and ^0x100
 *             partners, 0x04BE and 0x05BE: read twice, then the 1 MB MSR (0x90). The 0xCA
 *             family (a data-port window) only while the MSR reads idle (0x80).
 *   MCb       the 1 MB interface only, with the BIOS owning the motor (0x0480 bit 4): 0x00BE <-
 *             0x03 | b (b = 0, then 4: bit 2 gates the ready interrupt in NP2kai io/fdc.c
 *             fdc_o94 `if (fdc.chgreg & 4)`, bits 1-0 as read), 0x94 <- 0x00 (the motor off,
 *             the BIOS's own timeout write, dmaroute.s THE MOTOR) for 1 s, 0x94 <- 0x08 (on):
 *             the slave IRR bits 3 (IR11) and 2 (IR10) sampled for 1 s with both masked (rises
 *             counted, the first rise timed), then SENSE INTERRUPT STATUS until 0x80.
 * Nothing reads or writes a disk. 0x00BE is left at 0x03 (NP2kai io/fdc.c fdc_reset
 * `fdc.chgreg = 3`); the motor is handed back as the BIOS does after a read; IMR, vector
 * 0x13 and the held IR11 request as /DMAK (sec_ncom.inc nx_fdclose).
 */
tc_fdport:  .asciz "reads 0x00BE,0x00BF,0x00C8,0x00CA,0x00CC (^0x20,^0x100) 0x04BE,0x05BE 0x90; 0x00BE=03,07(left 03) 0x94=00,08,09,0C(only if 0480.4) 0x92(SIS) 0x0A(IMR bits 2,3,restored) IVT[13](EOI stub,restored) BDA0485"
nm_fdport:  .asciz "FDPORT"

/* fp_mc: AL = 0x00BE bit 2 (0 or 4). */
fp_mc:
    mov     byte ptr [fp_b], al
    mov     si, offset fp_t_mc0
    test    al, al
    jz      1f
    mov     si, offset fp_t_mc4
1:  mov     word ptr [fp_tag], si
    mov     ax, 0x0094
    call    row_mark
    call    fdc_drain_sis
    mov     al, byte ptr [nx_pbe]
    and     al, 0x03
    or      al, byte ptr [fp_b]
    mov     byte ptr [fp_bew], al
    cli
    out     0xBE, al
    out     0x5F, al
    mov     byte ptr [fp_bed], 1
    mov     byte ptr [fd_mwr], 1
    mov     al, 0x00
    out     0x94, al
    out     0x5F, al
    sti
    call    nx_sirr
    mov     byte ptr [fp_irr0], al
    mov     al, 0
    call    fp_watch
    mov     ax, word ptr [fp_rises]
    mov     word ptr [fp_roff], ax
    cli
    call    nx_sirr
    and     al, 0x0C
    mov     byte ptr [fp_base], al
    mov     al, 0x08
    out     0x94, al
    out     0x5F, al
    sti
    mov     al, 1
    call    fp_watch
    call    nx_sirr
    mov     byte ptr [fp_irr1], al
    mov     byte ptr [fp_nsis], 0
    xor     bx, bx
2:  call    fdc_sis
    xchg    al, ah
    mov     word ptr [fp_sis + bx], ax
    xchg    al, ah
    inc     byte ptr [fp_nsis]
    cmp     al, 0x80
    je      3f
    cmp     al, 0xFF
    je      3f
    add     bx, 2
    cmp     bx, 12
    jb      2b
3:  call    nx_sirr
    mov     byte ptr [fp_irr2], al
    mov     si, offset k_X
    call    row_start
    mov     si, word ptr [fp_tag]
    call    out_s
    mov     si, offset fp_k_be
    mov     al, byte ptr [fp_bew]
    call    nx_kx2
    mov     si, offset fp_k_irr0
    mov     al, byte ptr [fp_irr0]
    call    nx_kx2
    movzx   eax, word ptr [fp_roff]
    mov     si, offset fp_k_roff
    call    out_kd
    movzx   eax, word ptr [fp_rises]
    mov     si, offset fp_k_ron
    call    out_kd
    PS      " t_ir11="
    mov     eax, dword ptr [fp_t11]
    call    nx_pt
    PS      " t_ir10="
    mov     eax, dword ptr [fp_t10]
    call    nx_pt
    mov     si, offset fp_k_irr1
    mov     al, byte ptr [fp_irr1]
    call    nx_kx2
    PS      " sis="
    movzx   cx, byte ptr [fp_nsis]
    xor     bx, bx
4:  mov     ax, word ptr [fp_sis + bx]
    call    out_x4
    add     bx, 2
    dec     cx
    jz      5f
    mov     al, ','
    call    out_c
    jmp     4b
5:  mov     si, offset fp_k_irr2
    mov     al, byte ptr [fp_irr2]
    call    nx_kx2
    jmp     out_nl

/* fp_watch: 1 s of the slave IRR: [fp_rises] = rises of bit 3 or bit 2; on the motor-on pass
 * (AL = 1) the first rise of each is timed from the start ([fp_t11], [fp_t10]), against the IRR
 * sampled just before the motor-on write ([fp_base]), so a rise already in place at the first
 * sample counts at t = 0. */
fp_watch:
    mov     byte ptr [fp_pass], al
    mov     word ptr [fp_rises], 0
    mov     dword ptr [fp_t11], 0xFFFFFFFF
    mov     dword ptr [fp_t10], 0xFFFFFFFF
    call    nx_t0set
    call    nx_sirr
    and     al, 0x0C
    cmp     byte ptr [fp_pass], 0
    je      5f
    mov     al, byte ptr [fp_base]
5:  mov     byte ptr [fp_prev], al
    mov     eax, T_1S
    call    dl_start
1:  call    nx_sirr
    and     al, 0x0C
    mov     ah, byte ptr [fp_prev]
    mov     byte ptr [fp_prev], al
    not     ah
    and     ah, al
    jz      4f
    inc     word ptr [fp_rises]
    cmp     byte ptr [fp_pass], 0
    je      4f
    test    ah, 0x08
    jz      2f
    cmp     dword ptr [fp_t11], 0xFFFFFFFF
    jne     2f
    push    eax
    call    nx_now
    mov     dword ptr [fp_t11], eax
    pop     eax
2:  test    ah, 0x04
    jz      4f
    cmp     dword ptr [fp_t10], 0xFFFFFFFF
    jne     4f
    call    nx_now
    mov     dword ptr [fp_t10], eax
4:  call    dl_check
    jnc     1b
    ret

/* ======================================================================== /FDPORT */
sec_fdport:
    mov     si, offset nm_fdport
    mov     eax, WD_60S
    mov     bx, offset fdport_exit
    call    sec_begin
    mov     byte ptr [fp_bed], 0
    call    nx_fdsave
    pushf
    mov     si, offset fp_plist
1:  lodsw
    test    ax, ax
    jz      5f
    mov     word ptr [fp_port], ax
    push    si
    and     al, 0xDF
    cmp     al, 0xCA
    jne     2f
    in      al, 0x90
    cmp     al, 0x80
    je      2f
    mov     si, offset fp_w_busy
    call    skip_line
    jmp     4f
2:  mov     dword ptr [tmp_name], 0x00204452
    mov     ax, word ptr [fp_port]
    xchg    al, ah
    call    hex2_to_tmp
    xchg    al, ah
    call    hex2_to_tmp
    mov     si, offset tmp_name
    mov     ax, word ptr [fp_port]
    call    row_mark
    mov     dx, word ptr [fp_port]
    in      al, dx
    mov     bl, al
    out     0x5F, al
    in      al, dx
    mov     bh, al
    in      al, 0x90
    mov     cl, al
    mov     si, offset k_X
    call    row_start
    PS      "RD port="
    mov     ax, dx
    call    out_x4
    PS      " v="
    mov     al, bl
    call    out_x2
    mov     al, ','
    call    out_c
    mov     al, bh
    call    out_x2
    mov     si, offset fp_k_msr
    mov     al, cl
    call    nx_kx2
    call    out_nl
4:  pop     si
    jmp     1b
5:  popf
    jnc     6f
    mov     si, word ptr [nx_why]
    call    skip_line
    jmp     fdport_exit
6:  test    byte ptr [fd_b480], 0x10
    jnz     7f
    mov     si, offset fp_w_mot
    call    skip_line
    jmp     fdport_exit
7:  call    nx_wdre
    mov     al, 0
    call    fp_mc
    call    nx_wdre
    mov     al, 4
    call    fp_mc
fdport_exit:
    call    sec_disarm
    cmp     byte ptr [fp_bed], 0
    je      1f
    mov     byte ptr [fp_bed], 0
    mov     al, 0x03
    out     0xBE, al
    mov     si, offset fp_n_be
    mov     eax, 0x03
    call    rs_default
1:  call    nx_fdclose
    call    sec_end
    ret

fp_plist:   .word 0x00BE, 0x009E, 0x01BE, 0x00BF, 0x009F, 0x01BF, 0x00C8, 0x00E8, 0x01C8
            .word 0x00CA, 0x00EA, 0x01CA, 0x00CC, 0x00EC, 0x01CC, 0x04BE, 0x05BE, 0
fp_t_mc0:   .asciz "MC0"
fp_t_mc4:   .asciz "MC4"
fp_k_be:    .asciz "be"
fp_k_irr0:  .asciz "irr_pre"
fp_k_roff:  .asciz "rises_off"
fp_k_ron:   .asciz "rises_on"
fp_k_irr1:  .asciz "irr_on"
fp_k_irr2:  .asciz "irr_end"
fp_k_msr:   .asciz "msr"
fp_w_busy:  .asciz "msr_not_idle"
fp_w_mot:   .asciz "bda0480_bit4_clear"
fp_n_be:    .asciz "P00BE"

    VARS
    .p2align 2
fp_t11:     .long 0
fp_t10:     .long 0
fp_tag:     .word 0
fp_port:    .word 0
fp_rises:   .word 0
fp_roff:    .word 0
fp_sis:     .space 12
fp_b:       .byte 0
fp_bew:     .byte 0
fp_bed:     .byte 0
fp_irr0:    .byte 0
fp_irr1:    .byte 0
fp_irr2:    .byte 0
fp_nsis:    .byte 0
fp_prev:    .byte 0
fp_pass:    .byte 0
fp_base:    .byte 0
    ENDVARS
