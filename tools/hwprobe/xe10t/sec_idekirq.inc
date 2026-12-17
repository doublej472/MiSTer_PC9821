/* sec_idekirq.inc - /IDEKI (XE10N): the ATA interrupt path of the boot CF, read-only on the
 * media: no write command, no SET MULTIPLE, no INITIALIZE DEVICE PARAMETERS. Runs without the
 * rest of /IDEK (sec_idek.inc's engine is reused only for the bank search and IDENTIFY).
 *
 * Every trial is self-contained: it saves nothing across a DOS call. Under cli it installs an
 * IR9 handler on INT 11h, masks IR9, selects the disk's 0x0432 bank and device, waits not
 * busy, loads the task file, reads 0x064E (INTRQ withdrawn), logs the slave IRR/ISR, master
 * ISR, 0x0433 and the alternate status, takes any IR9 request still in the IRR through the
 * handler (unmasked for at most NKI_DRAIN ticks), writes the command, and samples for NKI_WIN
 * ticks with no 0x064E read (mode M: IR9 masked, IF=0; mode I: IR9 unmasked, IF=1, the handler
 * logs its entry; mode S: the status register 0x064E polled, the old /IDEK rows' method). A
 * sample is IRR bit 1, 0x0433 bits 0-1 and the status byte; it is kept at the NKI_NPT fixed
 * points and at every change. Then nIEN is cleared (when the row set it), the data block is
 * read (DRQ), the status is read, and each step is sampled at once and NKI_HOLD ticks later.
 * Afterwards the device/head byte the bank held as found, a bounded drain, a status read (an
 * ERR status there is replaced by a plain IDENTIFY's, clr= with bit 7 set), the
 * IRR taken by the handler if still set, the vector, the bank and the slave IMR go back before
 * the X line is printed, so every DOS write finds the machine as found.
 *
 * The handler masks IR9 at entry, then EOIs the slave (specific, IR1) and the master
 * (specific, IR7): at most one entry per arming, whatever the trigger mode.
 *
 * 0x0433 is the interrupt-pending port: it reads 01 with the IRR bit 1 set until the status
 * read (docs/probes/KIT1-XE10-IDE1.TXT:18 `pre433/preirr/433/irr/433b/ast/st/433ack/irrack/count/err 00 10 01 12 01 50 50 00 10`).
 * nIEN (0x074C bit 1) is set only after a nIEN=0 row saw INTRQ (it was clear as found) and is
 * cleared by writing 0x00, the value the BIOS leaves after its SRST pair (BANK3@0xF9140
 * `out 0x74C,0x00`); SRST is never written.
 *
 *   ID          IDENTIFY DEVICE (the words the gates use, the word sum the end compares)
 *   <C>_<n><m>  C = EC (IDENTIFY), RD (READ SECTORS 1 at LBA 1000), RNX (READ SECTORS 1 at the
 *               LBA one past the capacity: an abort), EF (SET FEATURES AA, only when word 82
 *               bit 6 says unsupported or word 85 bit 6 says already on), U1 (IDENTIFY to the
 *               absent device 1); n = nIEN; m = M, I or S (S with nIEN=0 only); 3 trials each
 *   FIN         IDENTIFY with nIEN as restored: INTRQ back, the word sum against ID
 */
tc_ideki:   .asciz "0x432(bank,saved,restored) 0x64C(both banks,saved,restored) 0x0A(IMR bit1,restored) 0x08(OCW3 0A/0B,EOI 61,left 0B) 0x00(OCW3 0B,EOI 67,left 0B) IVT[11](handler,restored) 0x074C(02 then 00, only after INTRQ was seen) 0x642-0x64E(task file: EC 20 EF(AA) to device 0, EC to device 1; no write command)"
nm_ideki:   .asciz "IDEKI"

    .equ NKI_WIN,   3072                /* 10 ms of samples after the command */
    .equ NKI_NPT,   12
    .equ NKI_HOLD,  32
    .equ NKI_DRAIN, 64
    .equ NKI_TRI,   3
    .equ NKI_DATA,  SECBUF + 0x400

/* ======================================================================== the trial */
/* nki_trial: one trial of [nki_kind] with [nki_nien] and [nki_mode]; prints its X line. */
nki_trial:
    pushad
    push    es
    push    ds
    pop     es
    mov     di, offset nki_r0
    mov     cx, offset nki_r1
    sub     cx, di
    xor     al, al
    rep     stosb
    mov     di, offset nki_pt
    mov     cx, offset nki_s1e
    sub     cx, di
    shr     cx, 1
    mov     ax, 0xFFFF
    rep     stosw
    mov     dword ptr [nki_tent], 0xFFFFFFFF
    mov     dword ptr [nki_late], 0xFFFFFFFF
    mov     word ptr [nki_sp], 0x074C
    cmp     byte ptr [nki_mode], 2
    jne     1f
    mov     word ptr [nki_sp], 0x064E
1:  call    nki_enter
    mov     al, byte ptr [nki_tf+5]
    call    ata_select
    mov     bx, 0x0080
    mov     eax, T_500MS
    call    ata_wait
    jnc     2f
    mov     byte ptr [nki_to], 2
    jmp     nki_fin
2:  cmp     byte ptr [nki_nien], 0
    je      3f
    mov     byte ptr [nki_nienw], 1
    mov     byte ptr [nki_wn], 1
    mov     dx, 0x074C
    mov     al, 0x02
    out     dx, al
    call    io_settle
3:  mov     si, offset nki_tf
    mov     dx, 0x0642
    mov     cx, 5
4:  lodsb
    out     dx, al
    add     dx, 2
    loop    4b
    call    io_settle
    mov     dx, 0x064E
    in      al, dx
    call    io_settle
    call    nx_sirr
    mov     byte ptr [nki_irr0], al
    call    nx_sisr
    mov     byte ptr [nki_isr0], al
    call    nx_misr
    mov     byte ptr [nki_misr], al
    mov     dx, 0x0433
    in      al, dx
    mov     byte ptr [nki_p433], al
    mov     dx, 0x074C
    in      al, dx
    mov     byte ptr [nki_ast0], al
    test    byte ptr [nki_irr0], 0x02
    jz      5f
    call    nki_drain
    mov     byte ptr [nki_dr], al
5:  call    nx_sirr
    mov     byte ptr [nki_irr1], al
    mov     byte ptr [nki_rec], 1
    cmp     byte ptr [nki_mode], 1
    jne     6f
    mov     al, byte ptr [st_imr]
    and     al, 0xFD
    out     0x0A, al
6:  call    nx_lreset
    xor     di, di
    mov     cx, 0xFFFF
    call    nx_t0set
    mov     dx, 0x064E
    mov     al, byte ptr [nki_cmdb]
    out     dx, al
    cmp     byte ptr [nki_mode], 1
    jne     nki_wl
    sti
nki_wl:
    call    nki_sample
    or      byte ptr [nki_any], ah
    call    nx_ladd
    mov     bx, ax
    call    nx_now
7:  cmp     di, NKI_NPT * 2
    jae     8f
    movzx   edx, word ptr [nki_pat + di]
    cmp     eax, edx
    jb      8f
    mov     word ptr [nki_pt + di], bx
    add     di, 2
    jmp     7b
8:  cmp     eax, NKI_WIN
    jae     9f
    loop    nki_wl
    mov     byte ptr [nki_to], 3        /* the iteration cap: the ARTIC did not reach the window */
9:  cli
    mov     word ptr [nki_sp], 0x074C
    mov     dx, 0x0433
    in      al, dx
    mov     byte ptr [nki_w433], al
    cmp     byte ptr [nki_nienw], 0
    je      10f
    mov     dx, 0x074C
    xor     al, al
    out     dx, al
    mov     byte ptr [nki_nienw], 0
10: call    nki_sample
    mov     word ptr [nki_n1], ax
    mov     al, byte ptr [nki_mode]
    cmp     al, 1
    sete    byte ptr [nki_hif]
    call    nki_hold
    mov     byte ptr [nki_hif], 0
    call    nki_sample
    mov     word ptr [nki_n2], ax
    mov     byte ptr [nki_rec], 0
    mov     al, byte ptr [st_imr]
    or      al, 0x02
    out     0x0A, al
    call    nx_now
    mov     ebx, eax
    mov     eax, T_1S
    call    dl_start
    mov     dx, 0x074C
11: in      al, dx
    test    al, 0x80
    jz      12f
    call    dl_check
    jnc     11b
    mov     byte ptr [nki_to], 1
    jmp     13f
12: push    ax
    call    nx_now
    sub     eax, ebx
    mov     dword ptr [nki_late], eax
    pop     ax
    test    al, 0x08
    jz      13f
    mov     dx, 0x0640
    mov     di, NKI_DATA
    mov     cx, 256
    rep     insw
    mov     word ptr [nki_words], 256
    call    nki_sample
    mov     word ptr [nki_x1], ax
    call    nki_hold
    call    nki_sample
    mov     word ptr [nki_x2], ax
13: mov     dx, 0x064E
    in      al, dx
    mov     byte ptr [nki_st], al
    mov     dx, 0x0642
    in      al, dx
    mov     byte ptr [nki_err], al
    call    nki_sample
    mov     word ptr [nki_s1], ax
    call    nki_hold
    call    nki_sample
    mov     word ptr [nki_s2], ax
nki_fin:
    mov     al, byte ptr [nki_p64cf]
    call    ata_select
    mov     byte ptr [nki_st0], al
    call    ata_drain
    mov     dx, 0x064E
    in      al, dx
    mov     byte ptr [nki_clr], al
    test    al, 0x01
    jz      1f
    call    ide_identify
    cli
    mov     dx, 0x064E
    in      al, dx
    or      al, 0x80
    mov     byte ptr [nki_clr], al
1:  mov     al, byte ptr [st_imr]
    or      al, 0x02
    out     0x0A, al
    call    nx_sirr
    mov     byte ptr [nki_irrf], al
    call    nki_restore
    pop     es
    call    nki_print
    popad
    ret

/* nki_sample: AX = sample: AH bit 0 IRR bit 1, bits 1-2 0x0433 bits 0-1; AL = [nki_sp]. */
nki_sample:
    push    dx
    call    nx_sirr
    shr     al, 1
    and     al, 1
    mov     ah, al
    mov     dx, 0x0433
    in      al, dx
    and     al, 3
    shl     al, 1
    or      ah, al
    mov     dx, word ptr [nki_sp]
    in      al, dx
    pop     dx
    ret

/* nki_hold: NKI_HOLD ticks (interrupts in when [nki_hif]); returns under cli. */
nki_hold:
    push    eax
    cmp     byte ptr [nki_hif], 0
    je      1f
    sti
1:  mov     eax, NKI_HOLD
    call    dl_start
2:  call    dl_check
    jnc     2b
    cli
    pop     eax
    ret

/* nki_drain: (cli, IR9 masked, the handler on INT 11h) IR9 unmasked for at most NKI_DRAIN ticks
 * or until an entry; AL = the entries taken. Returns under cli with IR9 masked. */
nki_drain:
    push    bx
    push    eax
    mov     bl, byte ptr [nki_ent]
    mov     al, byte ptr [st_imr]
    and     al, 0xFD
    out     0x0A, al
    sti
    mov     eax, NKI_DRAIN
    call    dl_start
1:  cmp     byte ptr [nki_ent], bl
    jne     2f
    call    dl_check
    jnc     1b
2:  cli
    mov     al, byte ptr [st_imr]
    or      al, 0x02
    out     0x0A, al
    pop     eax
    mov     al, byte ptr [nki_ent]
    sub     al, bl
    pop     bx
    ret

/* nki_isr: INT 11h (IR9) while a trial runs. */
nki_isr:
    push    ds
    push    eax
    push    dx
    push    cs
    pop     ds
    inc     byte ptr [nki_ent]
    cmp     byte ptr [nki_rec], 0
    je      1f
    inc     byte ptr [nki_entw]
    cmp     byte ptr [nki_entw], 1
    jne     1f
    call    nx_now
    mov     dword ptr [nki_tent], eax
    mov     al, 0x0B
    out     0x08, al
    in      al, 0x08
    mov     byte ptr [nki_eisr], al
    mov     dx, 0x0433
    in      al, dx
    mov     byte ptr [nki_e433], al
    mov     dx, 0x074C
    in      al, dx
    mov     byte ptr [nki_east], al
1:  in      al, 0x0A
    or      al, 0x02
    out     0x0A, al
    mov     al, 0x61
    out     0x08, al
    mov     al, 0x67
    out     0x00, al
    mov     al, 0x0A                    /* the slave's read register back to the IRR (the sampler's) */
    out     0x08, al
    pop     dx
    pop     eax
    pop     ds
    iret

/* nki_enter: cli, the handler on INT 11h, IR9 masked, the disk's bank. */
nki_enter:
    cli
    mov     byte ptr [nki_on], 1
    mov     byte ptr [fl_hold], 1       /* no DOS write (a WATCHDOG line) until nki_restore */
    push    es
    xor     ax, ax
    mov     es, ax
    mov     word ptr es:[0x44], offset nki_isr
    mov     word ptr es:[0x46], cs
    pop     es
    mov     al, byte ptr [st_imr]
    or      al, 0x02
    out     0x0A, al
    mov     al, byte ptr [nk_bank]
    jmp     bank_set

/* nki_restore: (any point after nki_enter, also the watchdog path) nIEN clear, the as-found
 * device/head, a bounded drain, a status read, a held IR9 request taken by the handler, then
 * the vector, the bank and the slave IMR as found; the slave's read register at the ISR. */
nki_restore:
    pushad
    cli
    cmp     byte ptr [nki_on], 0
    je      3f
    mov     byte ptr [nki_rec], 0
    cmp     byte ptr [nki_nienw], 0
    je      1f
    mov     dx, 0x074C
    xor     al, al
    out     dx, al
    call    io_settle
    mov     byte ptr [nki_nienw], 0
1:  mov     al, byte ptr [nki_p64cf]
    call    ata_select
    call    ata_drain
    cli
    mov     dx, 0x064E
    in      al, dx
    mov     al, byte ptr [st_imr]
    or      al, 0x02
    out     0x0A, al
    call    nx_sirr
    test    al, 0x02
    jz      2f
    call    nki_drain
    add     byte ptr [nki_pdr], al
2:  push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr [nki_v11]
    mov     dword ptr es:[0x44], eax
    pop     es
    mov     al, byte ptr [st_bank]
    call    bank_set
    mov     al, byte ptr [st_imr]
    out     0x0A, al
    call    nx_ocw3b
    mov     byte ptr [nki_on], 0
    mov     byte ptr [fl_hold], 0
3:  sti
    popad
    ret

/* nki_setup: AL = kind -> nki_tf, nki_cmdb, the tag's stem in SI; CF = the kind does not apply. */
nki_setup:
    movzx   bx, al
    mov     dword ptr [nki_tf], 0x00000100
    mov     word ptr [nki_tf+4], 0xA000   /* cylinder high 00, device A0 */
    mov     byte ptr [nki_cmdb], 0xEC
    mov     cl, bl
    mov     al, 1
    shl     al, cl
    test    byte ptr [nki_ok], al
    jz      9f
    shl     bx, 1
    mov     si, word ptr [nki_stems + bx]
    cmp     bl, 2
    jne     1f
    mov     dword ptr [nki_tf+2], 0x000003E8 /* LBA 1000 */
    mov     byte ptr [nki_tf+5], 0xE0
    mov     byte ptr [nki_cmdb], 0x20
    jmp     8f
1:  cmp     bl, 4
    jne     2f
    mov     eax, dword ptr [nk_cap]
    mov     dword ptr [nki_tf+2], eax
    shr     eax, 24
    and     al, 0x0F
    or      al, 0xE0
    mov     byte ptr [nki_tf+5], al
    mov     byte ptr [nki_cmdb], 0x20
    jmp     8f
2:  cmp     bl, 6
    jne     3f
    mov     word ptr [nki_tf], 0x00AA
    mov     byte ptr [nki_cmdb], 0xEF
    jmp     8f
3:  cmp     bl, 8
    .ifdef LGF
    jne     31f
    .else
    jne     8f
    .endif
    mov     byte ptr [nki_tf+5], 0xB0
    .ifdef LGF
    jmp     8f
31: cmp     bl, 10
    jne     8f
    mov     byte ptr [nki_cmdb], 0x90   /* EXECUTE DEVICE DIAGNOSTIC, device 0 selected */
    .endif
8:  clc
    ret
9:  stc
    ret

/* nki_config: AL = kind, [nki_nien], [nki_mode]: a ROW line (as found), NKI_TRI trials. */
nki_config:
    pushad
    call    nki_setup
    jc      9f
    mov     di, offset nki_tagb
    push    ds
    pop     es
1:  lodsb
    stosb
    test    al, al
    jnz     1b
    dec     di
    mov     al, '_'
    stosb
    mov     al, byte ptr [nki_nien]
    add     al, '0'
    stosb
    movzx   bx, byte ptr [nki_mode]
    mov     al, byte ptr [nki_mch + bx]
    stosb
    xor     al, al
    stosb
    call    nx_wdre
    mov     si, offset nki_tagb
    mov     ax, 0x064E
    call    row_mark
    mov     byte ptr [nki_trn], 0
2:  call    nki_trial
    inc     byte ptr [nki_trn]
    cmp     byte ptr [nki_trn], NKI_TRI
    jb      2b
9:  popad
    ret

/* nki_pass: every applicable kind with [nki_nien], modes 0..[nki_mmax]. */
nki_pass:
    xor     al, al
1:  mov     byte ptr [nki_mode], 0
2:  call    nki_config
    inc     byte ptr [nki_mode]
    mov     ah, byte ptr [nki_mode]
    cmp     ah, byte ptr [nki_mmax]
    jbe     2b
    inc     al
    .ifdef LGF
    cmp     al, 6
    .else
    cmp     al, 5
    .endif
    jb      1b
    ret

/* nki_sum: AX = the word sum of the 256 words at SI. */
nki_sum:
    push    cx
    push    si
    push    bx
    xor     bx, bx
    mov     cx, 256
1:  lodsw
    add     bx, ax
    loop    1b
    mov     ax, bx
    pop     bx
    pop     si
    pop     cx
    ret

/* ======================================================================== /IDEKI */
sec_ideki:
    mov     si, offset nm_ideki
    mov     eax, WD_20S
    mov     bx, offset ideki_exit
    call    sec_begin
    xor     eax, eax
    mov     dword ptr [nki_on], eax     /* nki_on nki_nienw nki_wn nki_seen */
    mov     byte ptr [nki_ok], al
    mov     byte ptr [nki_sumk], al
    mov     byte ptr [nki_finr], al
    mov     byte ptr [nki_any0], al
    mov     byte ptr [nki_anyf], al
    in      al, 0x0A
    mov     byte ptr [st_imr], al
    in      al, 0x02
    mov     byte ptr [nki_imrm], al
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [st_bank], al
    cli
    xor     al, al
    call    bank_set
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [nki_p64c], al
    mov     al, 1
    call    bank_set
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [nki_p64c+1], al
    mov     al, byte ptr [st_bank]
    call    bank_set
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr es:[0x44]
    mov     dword ptr [nki_v11], eax
    pop     es
    sti
    mov     si, offset k_STATE
    call    info_start
    PS      "bank432="
    mov     al, byte ptr [st_bank]
    call    out_x2
    PS      " imr_s="
    mov     al, byte ptr [st_imr]
    call    out_x2
    PS      " imr_m="
    mov     al, byte ptr [nki_imrm]
    call    out_x2
    PS      " p433="
    mov     dx, 0x0433
    in      al, dx
    call    out_x2
    PS      " irr_s="
    call    nx_sirr
    call    out_x2
    PS      " isr_s="
    call    nx_sisr
    call    out_x2
    PS      " p64c_b0="
    mov     al, byte ptr [nki_p64c]
    call    out_x2
    PS      " p64c_b1="
    mov     al, byte ptr [nki_p64c+1]
    call    out_x2
    PS      " ast="
    mov     dx, 0x074C
    in      al, dx
    call    out_x2
    PS      " vec11="
    mov     eax, dword ptr [nki_v11]
    call    out_x8
    call    out_nl
    mov     si, offset nki_t_id
    mov     ax, 0x064E
    call    row_mark
    mov     byte ptr [fl_hold], 1
    call    nk_findbank
    jc      1f
    movzx   bx, byte ptr [nk_bank]
    and     bl, 1
    mov     al, byte ptr [nki_p64c + bx]
    mov     byte ptr [nki_p64cf], al
    call    nki_enter
    mov     al, 0xA0
    call    nk_ident
    pushf
    call    nki_restore
    popf
    sti
    jnc     2f
1:  mov     byte ptr [fl_hold], 0
    mov     si, offset nk_w_noid
    call    skip_line
    jmp     ideki_exit
2:  mov     byte ptr [fl_hold], 0
    test    byte ptr [SECBUF + 1], 0x80
    jz      3f
    mov     si, offset nk_w_noata
    call    skip_line
    jmp     ideki_exit
3:  mov     si, SECBUF
    call    nki_sum
    mov     word ptr [nki_sum0], ax
    or      byte ptr [nki_sumk], 1
    mov     eax, dword ptr [SECBUF + 60*2]
    mov     dword ptr [nk_cap], eax
    mov     byte ptr [nki_ok], 0x13     /* EC, RD, U1 */
    test    byte ptr [SECBUF + 49*2 + 1], 0x02
    jnz     4f
    and     byte ptr [nki_ok], 0x11     /* no LBA: no RD */
    jmp     5f
4:  cmp     eax, 1000
    ja      41f
    and     byte ptr [nki_ok], 0x11
41: cmp     eax, 0x0FFFFFFF
    jae     5f
    or      byte ptr [nki_ok], 0x04     /* RNX */
5:  mov     al, byte ptr [SECBUF + 83*2 + 1]
    and     al, 0xC0
    cmp     al, 0x40                    /* word 83 bits 15:14 = 01: words 82-87 valid (ATA-4) */
    jne     7f
    test    byte ptr [SECBUF + 82*2], 0x40
    jz      6f
    test    byte ptr [SECBUF + 85*2], 0x40
    jz      7f
6:  or      byte ptr [nki_ok], 0x08     /* EF: unsupported (an abort) or already on (no change) */
7:
    .ifdef LGF
    or      byte ptr [nki_ok], 0x20     /* DG */
    mov     ax, word ptr [SECBUF + 54*2]
    mov     word ptr [nki_geo], ax
    mov     ax, word ptr [SECBUF + 55*2]
    mov     word ptr [nki_geo+2], ax
    mov     ax, word ptr [SECBUF + 56*2]
    mov     word ptr [nki_geo+4], ax
    .endif
    mov     si, offset nki_t_id
    call    nk_row
    PS      " bank="
    mov     al, byte ptr [nk_bank]
    call    out_x2
    mov     si, offset nki_idw
    call    nk_pwords
    PS      " sum="
    mov     ax, word ptr [nki_sum0]
    call    out_x4
    PS      " ok="
    mov     al, byte ptr [nki_ok]
    call    out_x2
    call    out_nl
    mov     si, offset k_I
    call    info_start
    PS      "pts_at="
    xor     bx, bx
8:  movzx   eax, word ptr [nki_pat + bx]
    call    out_d
    add     bx, 2
    cmp     bx, NKI_NPT * 2
    jae     81f
    mov     al, ','
    call    out_c
    jmp     8b
81: PS      " win="
    mov     eax, NKI_WIN
    call    out_d
    PS      " hold="
    mov     eax, NKI_HOLD
    call    out_d
    call    out_nl
    mov     byte ptr [nki_nien], 0
    mov     byte ptr [nki_mmax], 2
    mov     byte ptr [nki_seen], 0
    call    nki_pass
    mov     al, byte ptr [nki_any0]
    test    al, al
    jnz     10f
    mov     si, offset nki_w_nointrq
    call    skip_line
    jmp     11f
10: mov     byte ptr [nki_seen], 1
    mov     byte ptr [nki_nien], 1
    mov     byte ptr [nki_mmax], 1
    call    nki_pass
11:
    .ifdef LGF
    call    nki_geofix
    .endif
    mov     byte ptr [nki_nien], 0
    mov     byte ptr [nki_mode], 0
    mov     byte ptr [nki_ok], 0x01
    mov     byte ptr [nki_any], 0
    mov     al, 0
    call    nki_setup
    mov     si, offset nki_t_fin
    mov     di, offset nki_tagb
    push    ds
    pop     es
    mov     cx, 4
    rep     movsb
    call    nx_wdre
    mov     si, offset nki_tagb
    mov     ax, 0x064E
    call    row_mark
    mov     byte ptr [nki_trn], 0
    call    nki_trial
    mov     byte ptr [nki_finr], 1
    mov     al, byte ptr [nki_any]
    mov     byte ptr [nki_anyf], al
    cmp     word ptr [nki_words], 256
    jne     ideki_exit
    mov     si, NKI_DATA
    call    nki_sum
    mov     word ptr [nki_sum1], ax
    or      byte ptr [nki_sumk], 2
ideki_exit:
    call    sec_disarm
    call    nki_restore
    mov     byte ptr [fl_hold], 1
    cli
    xor     bx, bx
1:  mov     al, bl
    call    bank_set
    mov     dx, 0x064C
    mov     al, byte ptr [nki_p64c + bx]
    out     dx, al
    call    io_settle
    in      al, dx
    mov     byte ptr [nki_p64cn + bx], al
    inc     bx
    cmp     bx, 2
    jb      1b
    mov     al, byte ptr [st_bank]
    call    bank_set
    sti
    mov     byte ptr [fl_hold], 0
    mov     cx, 0x0002
    mov     bl, 3
    movzx   eax, byte ptr [nki_p64c]
    movzx   edx, byte ptr [nki_p64cn]
    mov     si, offset nki_n_64c0
    call    rs_line
    movzx   eax, byte ptr [nki_p64c+1]
    movzx   edx, byte ptr [nki_p64cn+1]
    mov     si, offset nki_n_64c1
    call    rs_line
    cmp     byte ptr [nki_wn], 0
    je      3f
    xor     eax, eax
    xor     edx, edx
    mov     bl, 1
    cmp     byte ptr [nki_anyf], 0
    jne     21f
    inc     edx
21: cmp     byte ptr [nki_finr], 0
    je      22f
    mov     bl, 3                       /* FIN ran: whether its INTRQ came is the read-back */
22: mov     cx, 0x0002
    mov     si, offset nki_n_nien
    call    rs_line
3:  mov     dx, 0x0432
    mov     al, byte ptr [st_bank]
    mov     si, offset n_bank
    call    rs_port8
    mov     dx, 0x0A
    mov     al, byte ptr [st_imr]
    mov     si, offset n_imrs
    call    rs_port8
    push    es
    xor     ax, ax
    mov     es, ax
    mov     edx, dword ptr es:[0x44]
    pop     es
    mov     eax, dword ptr [nki_v11]
    mov     si, offset nki_n_v11
    mov     cx, 0x0008
    mov     bl, 3
    call    rs_line
    cmp     byte ptr [nki_sumk], 0
    je      4f
    movzx   eax, word ptr [nki_sum0]
    movzx   edx, word ptr [nki_sum1]
    mov     bl, byte ptr [nki_sumk]
    mov     cx, 0x0004
    mov     si, offset nki_n_sum
    call    rs_line
4:  call    sec_end
    ret

/* nki_print: the trial's X line. */
nki_print:
    mov     si, offset nki_tagb
    call    nk_row
    movzx   eax, byte ptr [nki_trn]
    mov     si, offset nki_k_t
    call    out_kd
    mov     si, offset nki_k_dev
    mov     al, byte ptr [nki_tf+5]
    call    out_kx2
    PS      " pre="
    mov     si, offset nki_irr0
    mov     cx, 5
    call    nki_pdots
    movzx   eax, byte ptr [nki_dr]
    mov     si, offset nki_k_dr
    call    out_kd
    mov     si, offset nki_k_irr1
    mov     al, byte ptr [nki_irr1]
    call    out_kx2
    PS      " pts="
    xor     bx, bx
1:  mov     ax, word ptr [nki_pt + bx]
    call    nki_ps
    add     bx, 2
    cmp     bx, NKI_NPT * 2
    jae     2f
    mov     al, ','
    call    out_c
    jmp     1b
2:  PS      " seq="
    call    nx_lprint
    movzx   eax, byte ptr [nki_entw]
    mov     si, offset nki_k_ent
    call    out_kd
    PS      " tent="
    mov     eax, dword ptr [nki_tent]
    call    nx_pt
    PS      " eat="
    mov     si, offset nki_eisr
    mov     cx, 3
    call    nki_pdots
    mov     si, offset nki_k_w433
    mov     al, byte ptr [nki_w433]
    call    out_kx2
    mov     si, offset nki_s0
    mov     bx, offset nki_ks
3:  mov     di, word ptr [bx]
    test    di, di
    jz      4f
    call    out_sp
    push    si
    mov     si, di
    call    out_s
    pop     si
    mov     al, '='
    call    out_c
    lodsw
    call    nki_ps
    add     bx, 2
    jmp     3b
4:  PS      " late="
    mov     eax, dword ptr [nki_late]
    call    nx_pt
    movzx   eax, word ptr [nki_words]
    mov     si, offset nk_k_words
    call    out_kd
    mov     si, offset kk_st
    mov     al, byte ptr [nki_st]
    call    out_kx2
    mov     si, offset kk_err
    mov     al, byte ptr [nki_err]
    call    out_kx2
    mov     si, offset nki_k_st0
    mov     al, byte ptr [nki_st0]
    call    out_kx2
    mov     si, offset nki_k_irrf
    mov     al, byte ptr [nki_irrf]
    call    out_kx2
    mov     si, offset nki_k_clr
    mov     al, byte ptr [nki_clr]
    call    out_kx2
    movzx   eax, byte ptr [nki_pdr]
    mov     si, offset nki_k_pdr
    call    out_kd
    movzx   eax, byte ptr [nki_to]
    mov     si, offset k_to
    call    out_kd
    call    out_nl
    cmp     byte ptr [nki_nien], 0
    jne     5f
    test    byte ptr [nki_irr1], 0x02
    jnz     5f
    mov     al, byte ptr [nki_any]
    and     al, 0x07
    or      byte ptr [nki_any0], al
5:  ret

/* nki_ps: AX = a sample -> 3 hex digits, or "-" for 0xFFFF. */
nki_ps:
    cmp     ax, 0xFFFF
    jne     1f
    mov     al, '-'
    jmp     out_c
1:  push    ax
    mov     al, ah
    call    out_nib
    pop     ax
    jmp     out_x2

/* nki_pdots: CX bytes from SI as "hh.hh.hh". */
nki_pdots:
1:  lodsb
    call    out_x2
    dec     cx
    jz      2f
    mov     al, '.'
    call    out_c
    jmp     1b
2:  ret

nki_pat:    .word 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048, NKI_WIN
nki_stems:  .word nki_t_ec, nki_t_rd, nki_t_rnx, nki_t_ef, nki_t_u1
    .ifdef LGF
            .word nki_t_dg
    .endif
nki_mch:    .ascii "MIS"
nki_idw:    .byte 0, 47, 49, 59, 60, 61, 82, 83, 85, 0xFF
/* the sample keys, in nki_s0's order */
nki_ks:     .word nki_k_n1, nki_k_n2, nki_k_x1, nki_k_x2, nki_k_s1, nki_k_s2, 0
nki_t_id:   .asciz "ID"
nki_t_fin:  .asciz "FIN"
nki_t_ec:   .asciz "EC"
nki_t_rd:   .asciz "RD"
nki_t_rnx:  .asciz "RNX"
nki_t_ef:   .asciz "EF"
nki_t_u1:   .asciz "U1"
    .ifdef LGF
nki_t_dg:   .asciz "DG"
nki_k_geo:  .asciz "GEO"
nki_geo:    .word 0, 0, 0
nki_geo2:   .word 0, 0, 0
nki_geofx:  .byte 0

/* nki_geofix (XE10F, after the DG rows): IDENTIFY words 54-56 (the current cylinders, heads,
 * sectors) against the ID row's; if EXECUTE DEVICE DIAGNOSTIC changed them, INITIALIZE DEVICE
 * PARAMETERS (0x91) with the ID row's heads and sectors puts the BIOS's translation back before
 * any DOS write. An `X IDEKI GEO` line logs both triples and whether 0x91 was sent. */
nki_geofix:
    pushad
    mov     byte ptr [nki_geofx], 0
    cli
    mov     al, byte ptr [nk_bank]
    call    bank_set
    mov     al, 0xA0
    call    ata_select
    call    ide_identify
    cli
    mov     si, SECBUF + 54*2
    mov     di, offset nki_geo2
    mov     cx, 3
    push    ds
    pop     es
    rep     movsw
    mov     si, offset nki_geo
    mov     di, offset nki_geo2
    mov     cx, 3
    repe    cmpsw
    je      1f
    mov     byte ptr [nki_geofx], 1
    mov     bx, 0x0080
    mov     eax, T_1S
    call    ata_wait
    mov     al, byte ptr [nki_geo+4]
    mov     dx, 0x0644
    out     dx, al
    mov     al, byte ptr [nki_geo+2]
    dec     al
    and     al, 0x0F
    or      al, 0xA0
    mov     dx, 0x064C
    out     dx, al
    mov     dx, 0x064E
    mov     al, 0x91
    out     dx, al
    mov     bx, 0x0080
    mov     eax, T_1S
    call    ata_wait
    call    ide_identify
    cli
    mov     si, SECBUF + 54*2
    mov     di, offset nki_geo2
    mov     cx, 3
    rep     movsw
1:  mov     al, byte ptr [st_bank]
    call    bank_set
    sti
    mov     si, offset nki_k_geo
    call    mk_x
    PS      " id="
    mov     ax, word ptr [nki_geo]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [nki_geo+2]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [nki_geo+4]
    call    out_x4
    PS      " now="
    mov     ax, word ptr [nki_geo2]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [nki_geo2+2]
    call    out_x4
    mov     al, ','
    call    out_c
    mov     ax, word ptr [nki_geo2+4]
    call    out_x4
    PS      " fix91="
    mov     al, byte ptr [nki_geofx]
    call    out_x2
    call    out_nl
    popad
    ret
    .endif
nki_k_t:    .asciz "t"
nki_k_dev:  .asciz "dev"
nki_k_dr:   .asciz "dr"
nki_k_irr1: .asciz "irr1"
nki_k_ent:  .asciz "ent"
nki_k_w433: .asciz "w433"
nki_k_n1:   .asciz "n1"
nki_k_n2:   .asciz "n2"
nki_k_x1:   .asciz "x1"
nki_k_x2:   .asciz "x2"
nki_k_s1:   .asciz "s1"
nki_k_s2:   .asciz "s2"
nki_k_st0:  .asciz "st0"
nki_k_irrf: .asciz "irrf"
nki_k_clr:  .asciz "clr"
nki_k_pdr:  .asciz "pdr"
nki_w_nointrq: .asciz "intrq_not_seen_nien_untouched"
nki_n_64c0: .asciz "P64C_B0"
nki_n_64c1: .asciz "P64C_B1"
nki_n_nien: .asciz "NIEN"
nki_n_v11:  .asciz "VEC11"
nki_n_sum:  .asciz "IDENT_SUM"

    VARS
    .p2align 2
nki_on:     .byte 0                     /* nki_on nki_nienw nki_wn nki_seen: one dword */
nki_nienw:  .byte 0
nki_wn:     .byte 0
nki_seen:   .byte 0
nki_v11:    .long 0
nki_tent:   .long 0
nki_late:   .long 0
nki_tf:     .space 8
/* the per-trial results zeroed by nki_trial: nki_r0..nki_r1 */
nki_r0:
nki_irr0:   .byte 0                     /* nki_irr0 .. nki_ast0: "pre=", in this order */
nki_isr0:   .byte 0
nki_misr:   .byte 0
nki_p433:   .byte 0
nki_ast0:   .byte 0
nki_eisr:   .byte 0                     /* nki_eisr nki_e433 nki_east: "eat=" */
nki_e433:   .byte 0
nki_east:   .byte 0
nki_dr:     .byte 0
nki_irr1:   .byte 0
nki_ent:    .byte 0
nki_entw:   .byte 0
nki_rec:    .byte 0
nki_hif:    .byte 0
nki_any:    .byte 0
nki_w433:   .byte 0
nki_st:     .byte 0
nki_err:    .byte 0
nki_st0:    .byte 0
nki_irrf:   .byte 0
nki_clr:    .byte 0
nki_pdr:    .byte 0
nki_to:     .byte 0
    .p2align 1
nki_words:  .word 0
nki_r1:
/* the samples set to 0xFFFF by nki_trial: nki_pt[], then n1 n2 x1 x2 s1 s2 (nki_ks's order) */
nki_pt:     .space NKI_NPT * 2
nki_s0:
nki_n1:     .word 0
nki_n2:     .word 0
nki_x1:     .word 0
nki_x2:     .word 0
nki_s1:     .word 0
nki_s2:     .word 0
nki_s1e:
nki_sp:     .word 0
nki_sum0:   .word 0
nki_sum1:   .word 0
nki_p64c:   .space 2
nki_p64cn:  .space 2
nki_p64cf:  .byte 0
nki_imrm:   .byte 0
nki_ok:     .byte 0
nki_sumk:   .byte 0
nki_finr:   .byte 0
nki_nien:   .byte 0
nki_mode:   .byte 0
nki_mmax:   .byte 0
nki_trn:    .byte 0
nki_cmdb:   .byte 0
nki_any0:   .byte 0
nki_anyf:   .byte 0
nki_tagb:   .space 8
    ENDVARS
