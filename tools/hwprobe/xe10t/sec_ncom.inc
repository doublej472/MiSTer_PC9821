/* sec_ncom.inc - the helpers the XE10N sections share (/DMAK /FDW /FDPORT /IDEK): the slave
 * PIC's IRR, a value histogram and a transition log against an ARTIC origin, DMA channel 2
 * with a chosen mode, and the floppy prologue/epilogue for the scratch disk in drive 1 (DA/UA
 * 0x90, unit 0). The FDC and ATA primitives are sec_storage.inc's.
 */
    .equ NX_LMAX,   16
    .equ NX_FDUS,   0                   /* drive 1 = DA/UA 0x90 = unit 0 (fdwrite.s) */
    .equ NX_ROT,    51200               /* one turn at 360 rpm, ARTIC ticks (166.7 ms, XE10T-XE10-FDC.TXT READ1) */

/* nx_sirr: AL = the slave PIC's IRR (bit 1 IR9 IDE, bit 2 IR10, bit 3 IR11 FDC). The OCW3 and
 * the read run under cli: an interrupt handler between them that writes OCW3 0x0B (the BIOS's
 * slave ISR check) turns the read into the ISR. Every OCW3-then-read pair below does the same. */
nx_sirr:
    pushf
    cli
    mov     al, 0x0A
    out     0x08, al
    in      al, 0x08
    popf
    ret

/* nx_sisr: AL = the slave PIC's ISR; the read register is left on the ISR. */
nx_sisr:
    pushf
    cli
    mov     al, 0x0B
    out     0x08, al
    in      al, 0x08
    popf
    ret

/* nx_misr: AL = the master PIC's ISR; the read register is left on the ISR. */
nx_misr:
    pushf
    cli
    mov     al, 0x0B
    out     0x00, al
    in      al, 0x00
    popf
    ret

/* nx_ocw3b: the slave's read register back to the ISR, as /FDC2 leaves it. */
nx_ocw3b:
    push    ax
    mov     al, 0x0B
    out     0x08, al
    pop     ax
    ret

/* nx_wait: EAX ticks by the ARTIC (the watchdog runs). */
nx_wait:
    call    dl_start
1:  call    dl_check
    jnc     1b
    ret

/* nx_now: EAX = ARTIC ticks since [nx_t0]. */
nx_now:
    mov     eax, dword ptr [nx_t0]
    jmp     artic_since

/* nx_t0set: [nx_t0] = now. */
nx_t0set:
    push    eax
    call    artic_read
    mov     dword ptr [nx_t0], eax
    pop     eax
    ret

/* nx_wdre: a new watchdog budget from now (a section of several groups). */
nx_wdre:
    push    eax
    call    artic_read
    mov     dword ptr [wd_t0], eax
    pop     eax
    ret

/* nx_hreset / nx_hadd / nx_hprint: distinct byte values (8 kept), each with its count and the
 * nx_now time of its first sample; printed "vv:count:t,...". */
nx_hreset:
    mov     byte ptr [nx_hn], 0
    ret
nx_hadd:
    pushad
    mov     dl, al
    movzx   ecx, byte ptr [nx_hn]
    xor     ebx, ebx
1:  cmp     ebx, ecx
    jae     2f
    cmp     byte ptr [nx_hv + ebx], dl
    je      3f
    inc     ebx
    jmp     1b
2:  cmp     ecx, 8
    jae     4f
    mov     byte ptr [nx_hv + ebx], dl
    mov     word ptr [nx_hc + ebx*2], 0
    call    nx_now
    mov     dword ptr [nx_ht + ebx*4], eax
    inc     byte ptr [nx_hn]
3:  cmp     word ptr [nx_hc + ebx*2], 0xFFFF
    je      4f
    inc     word ptr [nx_hc + ebx*2]
4:  popad
    ret
nx_hprint:
    pushad
    movzx   ecx, byte ptr [nx_hn]
    xor     ebx, ebx
    test    ecx, ecx
    jnz     1f
    mov     al, '-'
    call    out_c
    jmp     3f
1:  mov     al, byte ptr [nx_hv + ebx]
    call    out_x2
    mov     al, ':'
    call    out_c
    movzx   eax, word ptr [nx_hc + ebx*2]
    call    out_d
    mov     al, ':'
    call    out_c
    mov     eax, dword ptr [nx_ht + ebx*4]
    call    out_d
    inc     ebx
    cmp     ebx, ecx
    jae     3f
    mov     al, ','
    call    out_c
    jmp     1b
3:  popad
    ret

/* nx_lreset / nx_ladd / nx_lprint: a transition log. nx_ladd: AX = sample; a sample that
 * differs from the previous one is kept with its nx_now time (NX_LMAX kept, the rest counted).
 * Printed "sss@t,..." (3 hex digits: AH low nibble, AL) and "+n" for the dropped ones. */
nx_lreset:
    mov     word ptr [nx_ln], 0
    mov     word ptr [nx_ldrop], 0
    mov     word ptr [nx_llast], 0xFFFF
    ret
nx_ladd:
    cmp     ax, word ptr [nx_llast]
    jne     1f
    ret
1:  push    eax
    push    bx
    mov     word ptr [nx_llast], ax
    mov     bx, word ptr [nx_ln]
    cmp     bx, NX_LMAX
    jb      2f
    inc     word ptr [nx_ldrop]
    jmp     3f
2:  shl     bx, 1
    mov     word ptr [nx_lv + bx], ax
    shl     bx, 1
    call    nx_now
    mov     dword ptr [nx_lt + bx], eax
    inc     word ptr [nx_ln]
3:  pop     bx
    pop     eax
    ret
nx_lprint:
    pushad
    mov     cx, word ptr [nx_ln]
    xor     bx, bx
    jcxz    4f
1:  mov     ax, word ptr [nx_lv + bx]
    push    ax
    mov     al, ah
    call    out_nib
    pop     ax
    call    out_x2
    mov     al, '@'
    call    out_c
    push    bx
    shl     bx, 1
    mov     eax, dword ptr [nx_lt + bx]
    pop     bx
    call    out_d
    add     bx, 2
    dec     cx
    jz      2f
    mov     al, ','
    call    out_c
    jmp     1b
2:  cmp     word ptr [nx_ldrop], 0
    je      3f
    mov     al, '+'
    call    out_c
    movzx   eax, word ptr [nx_ldrop]
    call    out_d
3:  popad
    ret
4:  mov     al, '-'
    call    out_c
    jmp     2b

/* nx_kd / nx_kx2 / nx_kx4: SI = key; " key=" + EAX decimal / AL hex / AX hex. */
nx_kd:
    jmp     out_kd
nx_kx2:
    jmp     out_kx2
nx_kx4:
    call    out_sp
    call    out_s
    push    ax
    mov     al, '='
    call    out_c
    pop     ax
    jmp     out_x4

/* nx_dma2: channel 2, AL = mode (0x46 device -> memory, 0x4A memory -> device: single,
 * increment, no autoinitialize; NP2kai io/dmac.c dmac_o0b), [nx_dphys], CX = bytes (CX - 1
 * is programmed: the channel moves count + 1). The bank 0x23 carries bits 23:16. */
nx_dma2:
    push    eax
    push    cx
    mov     byte ptr [nx_dmode], al
    dec     cx
    in      al, 0x11
    mov     al, 0x06
    out     0x15, al
    out     0x5F, al
    out     0x19, al
    out     0x5F, al
    mov     al, byte ptr [nx_dmode]
    out     0x17, al
    out     0x5F, al
    mov     eax, dword ptr [nx_dphys]
    out     0x09, al
    out     0x5F, al
    mov     al, ah
    out     0x09, al
    out     0x5F, al
    mov     al, cl
    out     0x0B, al
    out     0x5F, al
    mov     al, ch
    out     0x0B, al
    out     0x5F, al
    mov     eax, dword ptr [nx_dphys]
    shr     eax, 16
    out     0x23, al
    out     0x5F, al
    mov     byte ptr [fd_dmaon], 1
    mov     al, 0x02
    out     0x15, al
    out     0x5F, al
    pop     cx
    pop     eax
    ret

/* nx_dmard: AX = channel 2's current address, DX = its current count (flip-flop cleared). */
nx_dmard:
    out     0x19, al
    in      al, 0x09
    mov     dl, al
    in      al, 0x09
    mov     dh, al
    push    dx
    in      al, 0x0B
    mov     dl, al
    in      al, 0x0B
    mov     dh, al
    pop     ax
    ret

/* nx_seg: AX = the real-mode segment of [fd_phys] + BX. */
nx_seg:
    push    ebx
    movzx   ebx, bx
    add     ebx, dword ptr [fd_phys]
    shr     ebx, 4
    mov     ax, bx
    pop     ebx
    ret

/* nx_fillp: the pattern of seed DL into [fd_phys] + BX, CX bytes: byte i = i ^ DL ^ (i >> 8). */
nx_fillp:
    pushad
    push    es
    call    nx_seg
    mov     es, ax
    and     bx, 15
    mov     di, bx
    xor     si, si
1:  mov     ax, si
    xor     al, ah
    xor     al, dl
    stosb
    inc     si
    loop    1b
    pop     es
    popad
    ret

/* nx_fillb: AL into [fd_phys] + BX, CX bytes. */
nx_fillb:
    pushad
    push    es
    push    ax
    call    nx_seg
    mov     es, ax
    pop     ax
    and     bx, 15
    mov     di, bx
    rep     stosb
    pop     es
    popad
    ret

/* nx_class: [fd_phys] + BX, CX bytes against seed DL's pattern -> nx_cls[0..3] = bytes equal
 * to the pattern, 0x00, 0xE5 (the format fill), other. */
nx_class:
    pushad
    push    ds
    push    es
    mov     dword ptr [nx_cls], 0
    mov     dword ptr [nx_cls+4], 0
    call    nx_seg
    and     bx, 15
    mov     si, bx
    xor     di, di
    push    cs
    pop     es
    mov     ds, ax
1:  mov     ax, di
    xor     al, ah
    xor     al, dl
    mov     ah, byte ptr [si]
    mov     bx, offset nx_cls
    cmp     ah, al
    je      2f
    add     bx, 2
    test    ah, ah
    jz      2f
    add     bx, 2
    cmp     ah, 0xE5
    je      2f
    add     bx, 2
2:  inc     word ptr es:[bx]
    inc     si
    inc     di
    loop    1b
    pop     es
    pop     ds
    popad
    ret
/* nx_pcls: " cls=pat/00/E5/oth" */
nx_pcls:
    push    eax
    PS      " cls="
    movzx   eax, word ptr [nx_cls]
    call    out_d
    mov     al, '/'
    call    out_c
    movzx   eax, word ptr [nx_cls+2]
    call    out_d
    mov     al, '/'
    call    out_c
    movzx   eax, word ptr [nx_cls+4]
    call    out_d
    mov     al, '/'
    call    out_c
    movzx   eax, word ptr [nx_cls+6]
    call    out_d
    pop     eax
    ret

/* nx_cmpm: [fd_phys] + BX against [fd_phys] + SI, CX bytes -> EAX = equal bytes. */
nx_cmpm:
    push    ebx
    push    ecx
    push    edx
    push    esi
    push    edi
    push    ds
    push    es
    movzx   ebx, bx
    add     ebx, dword ptr [fd_phys]
    movzx   esi, si
    add     esi, dword ptr [fd_phys]
    mov     edi, ebx
    shr     edi, 4
    mov     es, di
    and     bx, 15
    mov     edi, esi
    shr     edi, 4
    mov     ds, di
    and     si, 15
    xor     edx, edx
1:  mov     al, byte ptr [si]
    cmp     al, byte ptr es:[bx]
    jne     2f
    inc     edx
2:  inc     si
    inc     bx
    loop    1b
    mov     eax, edx
    pop     es
    pop     ds
    pop     edi
    pop     esi
    pop     edx
    pop     ecx
    pop     ebx
    ret

/* ======================================================================== floppy frame */
/* nx_fdsave: the as-found IMR, vector 0x13 and BDA 0x0480/0x0485 saved and printed (STATE),
 * the 1 MB interface checked (0x00BE bit 0), the DMA page from the RAM buffer, IR10 and IR11
 * masked. CF = 1 with [nx_why] set when unusable. */
nx_fdsave:
    mov     byte ptr [fd_mwr], 0
    mov     byte ptr [fd_hooked], 0
    mov     byte ptr [fd_dmaon], 0
    mov     byte ptr [nx_spec], 0
    mov     byte ptr [nx_ok], 0
    in      al, 0x0A
    mov     byte ptr [st_imr], al
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr es:[0x4C]
    mov     dword ptr [fd_vsave], eax
    mov     al, byte ptr es:[0x480]
    mov     byte ptr [fd_b480], al
    mov     al, byte ptr es:[0x485]
    mov     byte ptr [fd_b485], al
    pop     es
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_s="
    mov     al, byte ptr [st_imr]
    call    out_x2
    PS      " bda0480="
    mov     al, byte ptr [fd_b480]
    call    out_x2
    PS      " bda0485="
    mov     al, byte ptr [fd_b485]
    call    out_x2
    in      al, 0x90
    PS      " msr="
    call    out_x2
    in      al, 0xBE
    mov     byte ptr [nx_pbe], al
    PS      " p00be="
    call    out_x2
    PS      " bufparas="
    mov     ax, word ptr [buf_paras]
    call    out_x4
    call    out_nl
    mov     word ptr [nx_why], offset nx_w_640
    test    byte ptr [nx_pbe], 0x01
    jz      9f
    mov     word ptr [nx_why], offset rs_nobuf
    cmp     word ptr [buf_seg], 0
    je      9f
    movzx   eax, word ptr [buf_seg]
    shl     eax, 4
    add     eax, 0xFFFF
    and     eax, 0xFFFF0000
    mov     dword ptr [fd_phys], eax
    mov     byte ptr [fd_us], NX_FDUS
    mov     al, byte ptr [st_imr]
    or      al, 0x0C
    out     0x0A, al
    mov     byte ptr [fd_hooked], 1
    clc
    ret
9:  stc
    ret

/* nx_fdopen: the as-found state saved, IR11 (and IR10) masked, the 1 MB interface checked
 * (0x00BE bit 0: docs/probes/FDMODE-XE10.TXT `PORT 00BE=FF`), the 64 KiB DMA pages from the
 * RAM buffer, then unit 0: SENSE DRIVE STATUS, the motor on as the BIOS does it, 500 ms,
 * SENSE DRIVE STATUS, RECALIBRATE, READ ID. CF = 1 with [nx_why] set when unusable. */
nx_fdopen:
    call    nx_fdsave
    jnc     11f
    ret
11: mov     si, offset nx_t_open
    mov     ax, 0x0092
    call    row_mark
    mov     word ptr [nx_why], offset why_idle
    call    fdc_idle
    jc      9f
    call    fdc_drain_sis
    call    fdc_sds
    mov     byte ptr [fd_st3a], al
    call    fd_motor_on
    mov     eax, T_500MS
    call    nx_wait
    call    fdc_sds
    mov     byte ptr [fd_st3b], al
    and     al, 0x40
    mov     byte ptr [nx_wp], al
    mov     word ptr [fd_rst0], 0xFFFF
    mov     byte ptr [fd_cmdb], 0x07
    mov     byte ptr [fd_cmdb+1], NX_FDUS
    mov     si, offset fd_cmdb
    mov     cx, 2
    call    fdc_cmd
    mov     word ptr [nx_why], offset why_recal
    jc      8f
    call    fdc_seekend
    jc      8f
    mov     word ptr [fd_rst0], ax
    test    al, 0xD8
    jnz     8f
    call    fd_readid
    mov     word ptr [nx_why], offset why_rid
    jc      8f
    test    byte ptr [fd_res], 0xC0
    jnz     8f
    cmp     byte ptr [fd_res+6], 3
    jne     8f
    mov     byte ptr [nx_ok], 1
    mov     word ptr [nx_why], 0
8:  mov     si, offset k_X
    call    row_start
    PS      "DRIVE da=90"
    mov     si, offset kk_st3a
    mov     al, byte ptr [fd_st3a]
    call    out_kx2
    mov     si, offset kk_st3b
    mov     al, byte ptr [fd_st3b]
    call    out_kx2
    mov     si, offset kk_rst0
    mov     al, byte ptr [fd_rst0]
    call    out_kx2
    call    fd_xres
    call    out_nl
    cmp     byte ptr [nx_ok], 0
    jne     10f
9:  stc
    ret
10: clc
    ret

/* nx_marker: READ DATA C0 H0 R1 (N=3) into page offset 0xF000 and compare its first 17 bytes
 * with the prepared disk's (tools/hwprobe/xe10auto/mkscratch.py). CF = 1 when they differ. */
nx_marker:
    mov     si, offset nx_t_mark
    mov     ax, 0x0092
    call    row_mark
    mov     bx, 0xF000
    mov     cx, 17
    mov     al, 0
    call    nx_fillb
    mov     si, offset nx_rd_mark
    call    nx_fdrow
    push    ds
    push    es
    mov     bx, 0xF000
    call    nx_seg
    mov     ds, ax
    push    cs
    pop     es
    xor     si, si
    mov     di, offset nx_mark
    mov     cx, 17
    repe    cmpsb
    pop     es
    pop     ds
    je      1f
    mov     word ptr [nx_why], offset nx_w_mark
    stc
    ret
1:  clc
    ret

/* nx_fdclose: DMA masked, the controller's SPECIFY back when a row changed it (HSFLOP.PDR's
 * C1 46, as /FDC2 leaves it), pending statuses drained, the held IR11 taken by the EOI stub,
 * the IMR and vector back, the motor handed back as the BIOS does; RESTORE lines. */
nx_fdclose:
    cmp     byte ptr [fd_dmaon], 0
    je      1f
    mov     byte ptr [fd_dmaon], 0
    call    dma_ch2_off
    mov     si, offset n_dma2
    mov     eax, 0x06
    call    rs_default
1:  cmp     byte ptr [fd_hooked], 0
    je      3f
    call    fdc_drain_sis
    in      al, 0x90
    test    al, 0x10
    jz      11f
    mov     byte ptr [fd_mwr], 1        /* a command never ended: sec_fdc2.inc's NRREC reset */
    cli
    mov     al, 0x98
    out     0x94, al
    call    io_settle
    mov     al, 0x18
    out     0x94, al
    sti
    mov     eax, T_100MS
    call    nx_wait
    mov     byte ptr [nx_spec], 1
    mov     si, offset n_fdrst
    mov     eax, 0x1898
    call    rs_default
11: cmp     byte ptr [nx_spec], 0
    je      2f
    mov     byte ptr [nx_spec], 0
    call    fdc_drain_sis
    call    nx_spec_c1
    mov     si, offset n_spec_n
    mov     eax, 0xC146
    call    rs_default
2:  mov     byte ptr [fd_hooked], 0
    call    fdc_drain_sis
    call    fd_irq_drain
    cli
    call    fd_motor_back
    sti
    mov     si, offset k_I
    call    info_start
    PS      "irq11_taken="
    movzx   eax, word ptr [fd_irqn]
    call    out_d
    call    out_nl
3:  call    nx_ocw3b
    push    es
    xor     ax, ax
    mov     es, ax
    movzx   eax, byte ptr es:[0x485]
    mov     edx, dword ptr es:[0x4C]
    pop     es
    mov     si, offset n_motor
    cmp     byte ptr [fd_mwr], 0
    jne     4f
    mov     si, offset n_motor0
4:  call    rs_default
    mov     eax, dword ptr [fd_vsave]
    mov     si, offset n_vec13
    mov     cx, 0x0008
    mov     bl, 3
    call    rs_line
    mov     dx, 0x0A
    mov     al, byte ptr [st_imr]
    mov     si, offset n_imrs
    jmp     rs_port8

/* nx_spec_c1: SPECIFY C1 46 (HSFLOP.PDR's bytes, sec_fdc2.inc f2_spec). */
nx_spec_c1:
    mov     word ptr [nx_specb], 0x46C1
/* nx_specify: SPECIFY [nx_specb], [nx_specb+1]. */
nx_specify:
    mov     al, 0x03
    call    fdc_out
    mov     al, byte ptr [nx_specb]
    call    fdc_out
    mov     al, byte ptr [nx_specb+1]
    jmp     fdc_out

/* nx_seek: SEEK unit 0 to AL; [fd_dt] = ticks to its SE, AL = ST0, AH = PCN, CF = timeout. */
nx_seek:
    cli
    call    fd_seek
    sti
    ret

/* nx_recal: RECALIBRATE unit 0 -> AL = ST0, AH = PCN, CF; [fd_dt] = ticks. */
nx_recal:
    mov     byte ptr [fd_cmdb], 0x07
    mov     byte ptr [fd_cmdb+1], NX_FDUS
    mov     di, offset fd_t0
    call    sm_mark
    mov     si, offset fd_cmdb
    mov     cx, 2
    call    fdc_cmd
    jc      1f
    call    fdc_seekend
1:  pushf
    push    ax
    mov     di, offset fd_t1
    call    sm_mark
    mov     si, offset fd_t0
    call    sm_diff
    mov     dword ptr [fd_dt], eax
    pop     ax
    popf
    ret

/* ======================================================================== the FDC row
 * A row descriptor (16 bytes): tag; op (the command byte, MT/MF/SK included); C, H, R, N,
 * EOT, GPL; HD (the physical head, the command's byte 1 bit 2); flags; seed; DMA bytes; DMA
 * offset in the page. A FORMAT row (NXF_FMT) reads N, SC, GPL, D from the N, EOT, GPL, R
 * fields and its ID list from the page at the DMA offset. */
    .equ NXR_OP, 2
    .equ NXR_C, 3
    .equ NXR_H, 4
    .equ NXR_R, 5
    .equ NXR_N, 6
    .equ NXR_EOT, 7
    .equ NXR_GPL, 8
    .equ NXR_HD, 9
    .equ NXR_FL, 10
    .equ NXR_SEED, 11
    .equ NXR_CNT, 12
    .equ NXR_OFF, 14
    .equ NXF_DIN, 1
    .equ NXF_DOUT, 2
    .equ NXF_HIST, 4
    .equ NXF_FMT, 8
    .equ NXF_RID, 16
    .equ NXF_CLS, 32
    .equ NXF_PRE, 64
    .equ NXF_ABS, 128
    .macro NXROW tag, op, c, h, r, n, eot, gpl, hd, fl, seed, cnt, off
    .word   \tag
    .byte   \op, \c, \h, \r, \n, \eot, \gpl, \hd, \fl, \seed
    .word   \cnt, \off
    .endm

/* nx_fdrun: SI = descriptor. Builds and sends the command, the DMA armed per the flags, then
 * waits for IR11 to rise after being seen low (I) or 3 s (T), reads the result. [nx_tend] =
 * ticks from the command's last byte to IR11 (0xFFFFFFFF on T), [nx_nres], [nx_end],
 * [nx_dcnt] = the channel's count after. Leaves the row printed by nx_fdprint. */
nx_fdrun:
    pushad
    mov     word ptr [nx_row], si
    mov     bl, byte ptr [si+NXR_FL]
    mov     byte ptr [nx_fl], bl
    test    bl, NXF_PRE
    jz      1f
    mov     bx, word ptr [si+NXR_OFF]
    mov     cx, word ptr [si+NXR_CNT]
    mov     al, 0
    call    nx_fillb
1:  test    byte ptr [nx_fl], NXF_DOUT
    jz      2f
    test    byte ptr [nx_fl], NXF_FMT
    jnz     2f
    mov     bx, word ptr [si+NXR_OFF]
    mov     cx, word ptr [si+NXR_CNT]
    mov     dl, byte ptr [si+NXR_SEED]
    call    nx_fillp
2:  call    fdc_drain_sis
    mov     al, byte ptr [si+NXR_OP]
    mov     byte ptr [fd_cmdb], al
    mov     al, byte ptr [si+NXR_HD]
    and     al, 1
    shl     al, 2
    or      al, NX_FDUS
    mov     byte ptr [fd_cmdb+1], al
    mov     cx, 2
    test    byte ptr [nx_fl], NXF_RID
    jnz     4f
    test    byte ptr [nx_fl], NXF_FMT
    jz      3f
    mov     al, byte ptr [si+NXR_N]
    mov     byte ptr [fd_cmdb+2], al
    mov     al, byte ptr [si+NXR_EOT]
    mov     byte ptr [fd_cmdb+3], al
    mov     al, byte ptr [si+NXR_GPL]
    mov     byte ptr [fd_cmdb+4], al
    mov     al, byte ptr [si+NXR_R]
    mov     byte ptr [fd_cmdb+5], al
    mov     cx, 6
    jmp     4f
3:  mov     eax, dword ptr [si+NXR_C]
    mov     dword ptr [fd_cmdb+2], eax
    mov     al, byte ptr [si+NXR_EOT]
    mov     byte ptr [fd_cmdb+6], al
    mov     al, byte ptr [si+NXR_GPL]
    mov     byte ptr [fd_cmdb+7], al
    mov     byte ptr [fd_cmdb+8], 0xFF
    .ifdef LGZ
    mov     al, byte ptr [nx_dtl]       /* DTL, or STP for a SCAN (uPD765A data sheet) */
    mov     byte ptr [fd_cmdb+8], al
    .endif
    mov     cx, 9
4:  mov     word ptr [nx_ncmd], cx
    mov     word ptr [nx_dcnt], 0xFFFF
    test    byte ptr [nx_fl], NXF_DIN | NXF_DOUT
    jz      5f
    movzx   eax, word ptr [si+NXR_OFF]
    add     eax, dword ptr [fd_phys]
    test    byte ptr [nx_fl], NXF_ABS
    jz      40f
    mov     eax, dword ptr [nx_abs]
40: mov     dword ptr [nx_dphys], eax
    mov     cx, word ptr [si+NXR_CNT]
    mov     al, 0x46
    test    byte ptr [nx_fl], NXF_DIN
    jnz     41f
    mov     al, 0x4A
41: cli
    call    nx_dma2
5:  cli
    call    nx_sirr
    mov     byte ptr [nx_irr0], al
    call    nx_hreset
    mov     si, offset fd_cmdb
    mov     cx, word ptr [nx_ncmd]
    call    fdc_cmd
    pushf
    call    nx_t0set
    popf
    jnc     6f
    mov     byte ptr [nx_end], 'C'
    mov     dword ptr [nx_tend], 0xFFFFFFFF
    jmp     8f
6:  mov     byte ptr [nx_low], 0
    test    byte ptr [nx_irr0], 0x08
    jnz     61f
    mov     byte ptr [nx_low], 1
61: mov     eax, 3 * T_1S
    call    dl_start
7:  test    byte ptr [nx_fl], NXF_HIST
    jz      70f
    in      al, 0x90
    call    nx_hadd
70: cmp     word ptr [nx_hook], 0
    je      71f
    pushad
    call    word ptr [nx_hook]
    popad
71: call    nx_sirr
    test    al, 0x08
    jnz     72f
    mov     byte ptr [nx_low], 1
    jmp     73f
72: cmp     byte ptr [nx_low], 0
    je      73f
    call    nx_now
    mov     dword ptr [nx_tend], eax
    mov     byte ptr [nx_end], 'I'
    jmp     8f
73: call    dl_check
    jnc     7b
    mov     byte ptr [nx_end], 'T'
    mov     dword ptr [nx_tend], 0xFFFFFFFF
8:  mov     eax, T_500MS
    call    fdc_result
    mov     word ptr [nx_nres], cx
    cmp     byte ptr [fd_dmaon], 0
    je      9f
    call    nx_dmard
    mov     word ptr [nx_dcnt], dx
    mov     word ptr [nx_dadr], ax
    call    dma_ch2_off
9:  sti
    mov     si, word ptr [nx_row]
    test    byte ptr [nx_fl], NXF_CLS
    jz      10f
    mov     bx, word ptr [si+NXR_OFF]
    mov     cx, word ptr [si+NXR_CNT]
    mov     dl, byte ptr [si+NXR_SEED]
    call    nx_class
10: popad
    ret

/* nx_fdrow: SI = descriptor: run it (nx_fdrun) and print `X <SEC> <tag> ...` (nx_fdprint). */
nx_fdrow:
    call    nx_fdrun
/* nx_fdprint: " end= t_art= nres= st0..n= dmacnt= [msr=] [cls=]" for the row in [nx_row]. */
nx_fdprint:
    push    si
    mov     si, offset k_X
    call    row_start
    mov     si, word ptr [nx_row]
    mov     si, word ptr [si]
    call    out_s
    call    nx_fdtail
    call    out_nl
    pop     si
    ret
nx_fdtail:
    PS      " end="
    mov     al, byte ptr [nx_end]
    call    out_c
    PS      " t_art="
    mov     eax, dword ptr [nx_tend]
    call    nx_pt
    PS      " nres="
    movzx   eax, word ptr [nx_nres]
    call    out_d
    call    fd_xres
    mov     si, offset nx_k_dcnt
    mov     ax, word ptr [nx_dcnt]
    call    nx_kx4
    test    byte ptr [nx_fl], NXF_HIST
    jz      1f
    PS      " msr="
    call    nx_hprint
1:  test    byte ptr [nx_fl], NXF_CLS
    jz      2f
    call    nx_pcls
2:  ret

/* nx_pt: EAX = a time or 0xFFFFFFFF -> decimal or "-" */
nx_pt:
    cmp     eax, 0xFFFFFFFF
    jne     out_d
    push    ax
    mov     al, '-'
    call    out_c
    pop     ax
    ret

/* nx_idlist: the standard ID list of cylinder AL, head AH (R 1..8, N 3) at page offset BX. */
nx_idlist:
    pushad
    push    es
    push    ax
    call    nx_seg
    mov     es, ax
    pop     ax
    and     bx, 15
    mov     di, bx
    mov     cx, 1
1:  stosw
    mov     al, cl
    mov     ah, 3
    stosw
    mov     ax, word ptr es:[di-4]
    inc     cx
    cmp     cx, 8
    jbe     1b
    pop     es
    popad
    ret

/* nx_cplist: CX bytes from DS:SI to page offset BX. */
nx_cplist:
    pushad
    push    es
    call    nx_seg
    mov     es, ax
    and     bx, 15
    mov     di, bx
    rep     movsb
    pop     es
    popad
    ret

/* nx_rid: READ ID (head 0) -> fd_res; CF = failed or abnormal. */
nx_rid:
    call    fd_readid
    jc      1f
    test    byte ptr [fd_res], 0xC0
    jz      2f
1:  stc
2:  ret

    VARS
    .p2align 2
nx_t0:      .long 0
nx_dphys:   .long 0
nx_abs:     .long 0
nx_tend:    .long 0
nx_ht:      .space 8 * 4
nx_lt:      .space NX_LMAX * 4
nx_hc:      .space 8 * 2
nx_lv:      .space NX_LMAX * 2
nx_cls:     .space 8
nx_ln:      .word 0
nx_ldrop:   .word 0
nx_llast:   .word 0
nx_why:     .word 0
nx_hook:    .word 0
nx_row:     .word 0
nx_ncmd:    .word 0
nx_nres:    .word 0
nx_dcnt:    .word 0
nx_dadr:    .word 0
nx_specb:   .word 0
nx_hv:      .space 8
nx_hn:      .byte 0
nx_dmode:   .byte 0
nx_spec:    .byte 0
nx_ok:      .byte 0
nx_wp:      .byte 0
nx_pbe:     .byte 0
nx_fl:      .byte 0
nx_irr0:    .byte 0
nx_low:     .byte 0
nx_end:     .byte 0
    .ifdef LGZ
nx_dtl:     .byte 0xFF
    .endif
    ENDVARS

/* a far return first: the BIOS takes a return from a floppy IPL as "boot the next device"
 * (tools/hwprobe/xe10kit1/mkkit1.py, BLANK12.FDW) */
nx_mark:    .byte 0xCB, 0, 0, 1, 3
            .ascii "XE10NSCRATCH"
nx_rd_mark: NXROW nx_t_mark, 0x46, 0, 0, 1, 3, 1, 0x35, 0, NXF_DIN, 0, 1024, 0xF000
nx_t_open:  .asciz "DRIVE90"
nx_t_mark:  .asciz "MARKER"
nx_w_640:   .asciz "not_1mb_interface"
nx_w_mark:  .asciz "not_the_scratch_disk"
nx_k_dcnt:  .asciz "dmacnt"
n_spec_n:   .asciz "SPECIFY_C146"
n_fdrst:    .asciz "P94_FDC_RESET"
