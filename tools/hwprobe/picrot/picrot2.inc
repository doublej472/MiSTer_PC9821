/* picrot2.inc - PICROT2.COM (picrot.s built with --defsym PIC2=1): the master 8259's poll
 * command, special mask mode, automatic EOI, ICW1's effect on the in-service register and
 * ICW1's LTIM bit (captures: docs/probes/D3-XE10-PICP.TXT and PIR1 to PIR5). picrot.com
 * stays the binary of its captures.
 *
 *   PICROT2    > PICP.TXT    the rows that write OCW2/OCW3 only: PL1 PL2 PL3 SM SM0
 *   PICROT2 /R > PICR.TXT    the rows that re-initialise the master (ICW1-ICW4): IC AE0 AE LT0 LT
 *
 * The frame is PICROT's: the master IMR saved and put back, INT 08h and INT 0Ah on the row's
 * handlers only for each trial and its clean-up (the output is written on the vectors as found);
 * IR0 is PIT
 * channel 0 (a one-shot armed as PICROT does unless the channel is periodic) and IR2 the VSYNC
 * request (0x64 arms it). Every wait is an ARTIC deadline. IF = 0 except the windows named.
 * p2_icw sets the slave IMR to FF before ICW1: after ICW1 an input needs a new low-to-high edge
 * (8259A data sheet, ICW1 sequence), so a slave INT held high across it would never reach the
 * master again. After every row (p2_clean): IMR FF, OCW3 0B, non-specific EOIs (20h) until the
 * ISR reads 00 (at most 8, counted as eoi=), OCW3 0A, the slave IMR and then the master IMR as
 * found. Rows of /R end by writing the firmware's ICW1-ICW4, 11 08 80 1D (NP2kai io/pic.c:48-49 `def_master` {0x11, 0x08, 0x80,
 * 0x1d}), with IF = 0 and the IMR set to FF at once, before p2_clean.
 *
 * ROWS (three trials each; the handlers count entries, read the ISR on entry (OCW3 0B) and send a
 * specific EOI unless the row says not to; 64 entries in one window mask the line):
 *   PL1  IMR FF, IRR 05 (IR0 and IR2 latched): OCW3 0C, two reads of 0x00 (b=). MAME
 *        pic8259.cpp:190-212 answers 80|level of the highest UNMASKED request: 00 here.
 *   PL2  IRR 05, IMR FA: OCW3 0C read; OCW3 0A read (IRR); OCW3 0B read (ISR); a plain read;
 *        OCW3 0C read; EOI 20; OCW3 0C read; EOI 20 (b= the six bytes). MAME: 80 04 01 01 00 82
 *        with IR0 and then IR2 acknowledged; NP2kai io/pic.c:313-324 ignores P: the IRR or ISR.
 *   PL3  IRR 05: OCW3 0C then OCW3 0A before any read, then two reads.
 *        Every PL row then reads irr= and isr= (OCW3 0A, 0B) before p2_clean.
 *   SM   IR0 in service (IMR FE, STI: the handler sends no EOI, pre= the ISR after), then OCW3 68
 *        (special mask mode on), IR2 armed and seen in the IRR, IMR FB (IR0 masked, IR2 open),
 *        STI for 50 ms: n2= IR2 entries, i2= the ISR at IR2's entry; then OCW3 48 (off) and EOI 60.
 *   SM0  the control: the same with OCW3 48 (special mask mode off): IR2 blocked by IR0 in service.
 *   IC   IR0 in service as SM, then ICW1-ICW4 11 08 80 1D and IMR FF: isr= irr= after the ICWs.
 *        NP2kai keeps the ISR (pic.c:328-332, the clear under `#if 0`); QEMU pic_reset_common clears it.
 *   AE0  ICW4 1D (the control), IMR FE, STI until IR0 enters (no EOI): i0= the ISR in the
 *        handler, isr= after. AE: the same with ICW4 1F (AEOI): the 8259A data sheet clears the
 *        ISR bit at the end of the second INTA pulse in AEOI mode.
 *   LT0  ICW1 11 (edge), the handler EOIs every entry, IMR FE, STI for 30 ms: n0= entries.
 *        LT: ICW1 19 (LTIM). Only with PIT channel 0 periodic (mode 3, a square wave held high
 *        for half the period): level-triggered, the handler re-enters while the line is high
 *        (64 entries mask it, storm=1); edge-triggered, once per period. Else the row reads tmo=08.
 * Output: `ROW <name> tr= irr0= b= irr= isr= pre= n0= n2= i0= i2= storm= eoi= tmo=` (fields a row does
 * not fill read --), RESTORE as PICROT, `PICROT2 DONE`. picrot_decode.py --v2 tabulates it.
 */
    .equ P2_DL30,   9216            /* 30 ms of ARTIC ticks */
    .equ P2_DL50,   15360           /* 50 ms */
    .equ P2_STORM,  64
    .equ SPIC_IMR,  0x000A

/* P2_TR c: the step character c into the last cell of the text screen's top line (text VRAM
 * A000:009E), so a screenshot of a hung row names its last step. */
    .macro P2_TR c
    push    es
    push    ax
    mov     ax, 0xA000
    mov     es, ax
    mov     word ptr es:[0x9E], \c
    pop     ax
    pop     es
    .endm

p2_main:
    mov     dx, offset s2_hdr
    call    puts
    /* the command tail: /R selects the re-initialising rows */
    mov     si, 0x81
    movzx   cx, byte ptr [0x80]
1:  jcxz    3f
    lodsb
    dec     cx
    cmp     al, '/'
    jne     1b
    jcxz    3f
    lodsb
    dec     cx
    and     al, 0xDF
    cmp     al, 'R'
    jne     1b
    mov     byte ptr [p2_reinit], 1
    jcxz    3f
    mov     al, [si]
    sub     al, '1'
    cmp     al, 5
    jae     1b
    inc     al
    mov     [p2_only], al               /* /Rn: re-initialising row n alone */
    jmp     1b
3:  mov     dx, offset s2_safe
    cmp     byte ptr [p2_reinit], 0
    je      4f
    mov     dx, offset s2_reinit
4:  call    puts
    cli
    in      al, MPIC_IMR
    mov     [imr_was], al
    in      al, SPIC_IMR
    mov     [p2_simr], al
    mov     al, 0x0A
    out     MPIC_CMD, al
    in      al, MPIC_CMD
    mov     [irr_was], al
    mov     al, 0x0B
    out     MPIC_CMD, al
    in      al, MPIC_CMD
    mov     [isr_was], al
    mov     al, 0x0A
    out     MPIC_CMD, al
    mov     al, 0xE2
    out     PITC, al
    call    iodly
    in      al, PIT0
    mov     [pit_st], al
    sti
    mov     al, [pit_st]
    shr     al, 1
    and     al, 3
    cmp     al, 2
    jb      5f
    mov     byte ptr [periodic], 1
5:  mov     dx, offset s_state
    call    puts
    mov     al, [imr_was]
    call    puthex8
    mov     dx, offset s_isr
    call    puts
    mov     al, [isr_was]
    call    puthex8
    mov     dx, offset s_irr
    call    puts
    mov     al, [irr_was]
    call    puthex8
    mov     dx, offset s_pit
    call    puts
    mov     al, [pit_st]
    call    puthex8
    mov     dx, offset s_per
    call    puts
    mov     al, [periodic]
    call    puthex8
    call    putnl
    call    commit
    cmp     byte ptr [isr_was], 0
    je      6f
    mov     dx, offset s2_busy
    call    puts
    jmp     99f
6:  mov     ax, 0x3508
    int     0x21
    mov     [v08], bx
    mov     [v08 + 2], es
    mov     ax, 0x350A
    int     0x21
    mov     [v0a], bx
    mov     [v0a + 2], es
    push    cs
    pop     es
    mov     si, offset p2_safe_rows
    cmp     byte ptr [p2_reinit], 0
    je      7f
    mov     si, offset p2_re_rows
    movzx   bx, byte ptr [p2_only]
    test    bx, bx
    jz      7f
    shl     bx, 2
    mov     eax, dword ptr [p2_re_rows - 4 + bx]
    mov     dword ptr [p2_one], eax
    mov     si, offset p2_one
7:  cmp     word ptr [si], 0
    je      90f
    mov     byte ptr [trial], 1
8:  push    si
    P2_TR   'a'
    call    p2_hook
    call    p2_zero
    call    word ptr [si + 2]
    P2_TR   'k'
    call    p2_clean
    call    p2_unhook
    P2_TR   'p'
    pop     si
    push    si
    call    p2_print
    P2_TR   'c'
    call    commit
    P2_TR   'd'
    pop     si
    inc     byte ptr [trial]
    cmp     byte ptr [trial], NTRIAL
    jbe     8b
    add     si, 4
    jmp     7b
90: cli
    mov     al, 0xFF
    out     MPIC_IMR, al
    mov     al, 0x0A
    out     MPIC_CMD, al
    mov     al, [imr_was]
    out     MPIC_IMR, al
    sti
    mov     dx, offset s_rest
    call    puts
    mov     al, [imr_was]
    call    puthex8
    mov     dx, offset s_now
    call    puts
    in      al, MPIC_IMR
    call    puthex8
    mov     dx, offset s2_isr
    call    puts
    cli
    mov     al, 0x0B
    out     MPIC_CMD, al
    in      al, MPIC_CMD
    mov     ah, al
    mov     al, 0x0A
    out     MPIC_CMD, al
    sti
    mov     al, ah
    call    puthex8
    mov     dx, offset s2_simr
    call    puts
    mov     al, [p2_simr]
    call    puthex8
    mov     dx, offset s_now
    call    puts
    in      al, SPIC_IMR
    call    puthex8
    mov     ax, 0x3508
    int     0x21
    mov     dx, offset s_vok
    cmp     bx, [v08]
    jne     91f
    mov     ax, es
    cmp     ax, [v08 + 2]
    jne     91f
    mov     ax, 0x350A
    int     0x21
    cmp     bx, [v0a]
    jne     91f
    mov     ax, es
    cmp     ax, [v0a + 2]
    je      92f
91: mov     dx, offset s_vbad
92: push    cs
    pop     es
    call    puts
99: mov     dx, offset s2_done
    call    puts
    call    commit
    mov     ax, 0x4C00
    int     0x21

/* p2_hook, p2_unhook: INT 08h and 0Ah on the row's handlers for the row and its clean-up only;
 * the output and its commit (DOS, the disk BIOS) run on the vectors as found. IF = 1 after. */
p2_hook:
    mov     ax, 0x2508
    mov     dx, offset h2_ir0
    int     0x21
    mov     ax, 0x250A
    mov     dx, offset h2_ir2
    int     0x21
    ret

p2_unhook:
    cli
    push    ds
    lds     dx, [v08]
    mov     ax, 0x2508
    int     0x21
    pop     ds
    push    ds
    lds     dx, [v0a]
    mov     ax, 0x250A
    int     0x21
    pop     ds
    sti
    ret

/* p2_zero: every field unset (FF = printed as --), the handler modes reset */
p2_zero:
    push    di
    push    cx
    mov     di, offset p2_f0
    mov     cx, offset p2_f1
    sub     cx, di
    mov     al, 0xFF
    rep     stosb
    mov     byte ptr [p2_nb], 0
    mov     byte ptr [p2_tmo], 0
    mov     byte ptr [h0_eoi], 1
    mov     byte ptr [h2_eoi], 1
    mov     byte ptr [h0_n], 0
    mov     byte ptr [h2_n], 0
    mov     byte ptr [p2_storm], 0
    mov     byte ptr [p2_live], 1
    pop     cx
    pop     di
    ret

/* p2_b: AL -> the next b= byte */
p2_b:
    push    bx
    movzx   bx, byte ptr [p2_nb]
    cmp     bx, 8
    jae     1f
    mov     [p2_bytes + bx], al
    inc     byte ptr [p2_nb]
1:  pop     bx
    ret

/* p2_ocw3r: AL = OCW3 -> AL = the master's read after it */
p2_ocw3r:
    out     MPIC_CMD, al
    in      al, MPIC_CMD
    ret

/* p2_irr05: IF = 0, IMR FF; IR0 and IR2 made to request, the IRR waited for (200 ms) -> irr0= */
p2_irr05:
    mov     al, 0xFF
    out     MPIC_IMR, al
    call    arm_ir0
    out     0x64, al
    call    artic_read
    mov     [t0], eax
1:  mov     al, 0x0A
    call    p2_ocw3r
    mov     [p2_irr0], al
    and     al, 0x05
    cmp     al, 0x05
    je      2f
    call    artic_read
    sub     eax, [t0]
    and     eax, 0xFFFFFF
    cmp     eax, DL_200MS
    jb      1b
    or      byte ptr [p2_tmo], 2
2:  ret

/* p2_after: irr= isr= (OCW3 0A, 0B), OCW3 0A left */
p2_after:
    mov     al, 0x0A
    call    p2_ocw3r
    mov     [p2_irr], al
    mov     al, 0x0B
    call    p2_ocw3r
    mov     [p2_isr], al
    mov     al, 0x0A
    out     MPIC_CMD, al
    ret

/* p2_sti_until: AL = IMR to open, EDX = ARTIC ticks, BX = an entry count, CL = its target; STI
 * until [BX] >= CL or the time is up (CL = 0: the whole time, no timeout); IF = 0 and IMR FF on
 * return */
p2_sti_until:
    out     MPIC_IMR, al
    call    artic_read
    mov     [t0], eax
    sti
1:  test    cl, cl
    jz      2f
    cmp     byte ptr [bx], cl
    jae     3f
2:  call    artic_read
    sub     eax, [t0]
    and     eax, 0xFFFFFF
    cmp     eax, edx
    jb      1b
    test    cl, cl
    jz      3f
    or      byte ptr [p2_tmo], 4
3:  cli
    mov     al, 0xFF
    out     MPIC_IMR, al
    ret

/* p2_ir0_isr: IR0 let in alone (IMR FE) to a handler that sends no EOI; pre= the ISR after */
p2_ir0_isr:
    mov     byte ptr [h0_eoi], 0
    call    arm_ir0
    mov     edx, DL_200MS
    mov     al, 0xFE
    mov     bx, offset h0_n
    mov     cl, 1
    call    p2_sti_until
    mov     byte ptr [h0_eoi], 1
    mov     al, 0x0B
    call    p2_ocw3r
    mov     [p2_pre], al
    mov     al, 0x0A
    out     MPIC_CMD, al
    ret

/* p2_icw: AL = ICW1, AH = ICW4: the master re-initialised (ICW2 08, ICW3 80), IMR FF at once */
p2_icw:
    push    ax
    mov     al, 0xFF                    /* the slave's INT low before ICW1 (p2_clean opens it) */
    out     SPIC_IMR, al
    call    iodly
    pop     ax
    out     MPIC_CMD, al
    call    iodly
    mov     al, 0x08
    out     MPIC_IMR, al
    call    iodly
    mov     al, 0x80
    out     MPIC_IMR, al
    call    iodly
    mov     al, ah
    out     MPIC_IMR, al
    call    iodly
    mov     al, 0xFF
    out     MPIC_IMR, al
    ret

/* p2_bios_icw: the firmware's ICW1-ICW4 (11 08 80 1D), IMR FF, OCW3 0A */
p2_bios_icw:
    mov     ax, 0x1D11
    call    p2_icw
    mov     al, 0x0A
    out     MPIC_CMD, al
    ret

/* ---------------------------------------------------------------- the rows (IF = 0 on entry) */
r_pl1:
    cli
    call    p2_irr05
    mov     al, 0x0C
    out     MPIC_CMD, al
    in      al, MPIC_CMD
    call    p2_b
    in      al, MPIC_CMD
    call    p2_b
    jmp     p2_after

r_pl2:
    cli
    call    p2_irr05
    mov     al, 0xFA
    out     MPIC_IMR, al
    mov     al, 0x0C
    call    p2_ocw3r
    call    p2_b
    mov     al, 0x0A
    call    p2_ocw3r
    call    p2_b
    mov     al, 0x0B
    call    p2_ocw3r
    call    p2_b
    in      al, MPIC_CMD
    call    p2_b
    mov     al, 0x0C
    call    p2_ocw3r
    call    p2_b
    mov     al, 0x20
    out     MPIC_CMD, al
    mov     al, 0x0C
    call    p2_ocw3r
    call    p2_b
    mov     al, 0x20
    out     MPIC_CMD, al
    mov     al, 0xFF
    out     MPIC_IMR, al
    jmp     p2_after

r_pl3:
    cli
    call    p2_irr05
    mov     al, 0x0C
    out     MPIC_CMD, al
    mov     al, 0x0A
    out     MPIC_CMD, al
    in      al, MPIC_CMD
    call    p2_b
    in      al, MPIC_CMD
    call    p2_b
    jmp     p2_after

r_sm:
    mov     byte ptr [p2_smm], 0x68
    jmp     1f
r_sm0:
    mov     byte ptr [p2_smm], 0x48
1:  cli
    mov     al, 0xFF
    out     MPIC_IMR, al
    call    p2_ir0_isr
    test    byte ptr [p2_tmo], 4
    jnz     3f
    mov     al, [p2_smm]
    out     MPIC_CMD, al
    out     0x64, al
    call    artic_read
    mov     [t0], eax
2:  mov     al, 0x0A
    call    p2_ocw3r
    mov     [p2_irr0], al
    test    al, 0x04
    jnz     4f
    call    artic_read
    sub     eax, [t0]
    and     eax, 0xFFFFFF
    cmp     eax, DL_200MS
    jb      2b
    or      byte ptr [p2_tmo], 2
4:  mov     edx, P2_DL50
    mov     al, 0xFB
    mov     bx, offset h2_n
    mov     cl, 1
    call    p2_sti_until
    and     byte ptr [p2_tmo], 0xFB     /* no IR2 entry is a result here, not a timeout */
    mov     al, [h2_n]
    mov     [p2_n2], al
    mov     al, 0x48
    out     MPIC_CMD, al
    mov     al, 0x60
    out     MPIC_CMD, al
3:  jmp     p2_after

r_ic:
    cli
    mov     al, 0xFF
    out     MPIC_IMR, al
    P2_TR   'b'
    call    p2_ir0_isr
    P2_TR   'e'
    test    byte ptr [p2_tmo], 4
    jnz     1f
    mov     ax, 0x1D11
    call    p2_icw
    P2_TR   'f'
1:  jmp     p2_after

r_ae0:
    mov     ah, 0x1D
    jmp     1f
r_ae:
    mov     ah, 0x1F
1:  cli
    mov     al, 0x11
    call    p2_icw
    mov     byte ptr [h0_eoi], 0
    call    arm_ir0
    mov     edx, DL_200MS
    mov     al, 0xFE
    mov     bx, offset h0_n
    mov     cl, 1
    call    p2_sti_until
    mov     byte ptr [h0_eoi], 1
    mov     al, [h0_n]
    mov     [p2_n0], al
    call    p2_after
    jmp     p2_bios_icw

r_lt0:
    mov     al, 0x11
    jmp     1f
r_lt:
    mov     al, 0x19
1:  cmp     byte ptr [periodic], 0
    jne     2f
    mov     byte ptr [p2_tmo], 8        /* SKIP: PIT channel 0 is not periodic */
    ret
2:  cli
    mov     ah, 0x1D
    call    p2_icw
    mov     edx, P2_DL30
    mov     al, 0xFE
    mov     bx, offset h0_n
    xor     cl, cl
    call    p2_sti_until
    mov     al, [h0_n]
    mov     [p2_n0], al
    call    p2_after
    jmp     p2_bios_icw

/* p2_clean: IMR FF; EOIs until the ISR reads 00 (at most 8); OCW3 0A; the IMR as found; STI */
p2_clean:
    cli
    mov     byte ptr [p2_live], 0       /* entries from here on are the clean-up's, not the row's */
    mov     al, 0xFF
    out     MPIC_IMR, al
    mov     al, 0x0A
    out     MPIC_CMD, al
    mov     al, 0x48
    out     MPIC_CMD, al
    P2_TR   'l'
    xor     cl, cl
1:  mov     al, 0x0B
    call    p2_ocw3r
    test    al, al
    jz      2f
    cmp     cl, 8
    jae     2f
    mov     al, 0x20
    out     MPIC_CMD, al
    inc     cl
    jmp     1b
2:  mov     [p2_eoi], cl
    mov     al, 0x0A
    out     MPIC_CMD, al
    mov     al, [p2_simr]
    out     SPIC_IMR, al
    mov     al, [imr_was]
    out     MPIC_IMR, al
    sti
    ret

/* the handlers: count, the ISR on entry (OCW3 0B, then 0A), a specific EOI unless told not to;
 * P2_STORM entries mask the line */
h2_ir0:
    push    ax
    push    ds
    push    cs
    pop     ds
    mov     al, 0x0B
    out     MPIC_CMD, al
    in      al, MPIC_CMD
    cmp     byte ptr [h0_n], 0
    jne     1f
    cmp     byte ptr [p2_live], 0
    je      1f
    mov     [p2_i0], al
1:  mov     al, 0x0A
    out     MPIC_CMD, al
    inc     byte ptr [h0_n]
    cmp     byte ptr [h0_n], P2_STORM
    jb      2f
    in      al, MPIC_IMR
    or      al, 0x01
    out     MPIC_IMR, al
    mov     byte ptr [p2_storm], 1
2:  cmp     byte ptr [h0_eoi], 0
    je      3f
    mov     al, 0x60
    out     MPIC_CMD, al
3:  pop     ds
    pop     ax
    iret

h2_ir2:
    push    ax
    push    ds
    push    cs
    pop     ds
    mov     al, 0x0B
    out     MPIC_CMD, al
    in      al, MPIC_CMD
    cmp     byte ptr [h2_n], 0
    jne     1f
    cmp     byte ptr [p2_live], 0
    je      1f
    mov     [p2_i2], al
1:  mov     al, 0x0A
    out     MPIC_CMD, al
    inc     byte ptr [h2_n]
    cmp     byte ptr [h2_n], P2_STORM
    jb      2f
    in      al, MPIC_IMR
    or      al, 0x04
    out     MPIC_IMR, al
2:  cmp     byte ptr [h2_eoi], 0
    je      3f
    mov     al, 0x62
    out     MPIC_CMD, al
3:  pop     ds
    pop     ax
    iret

/* p2_print: SI = the row -> one ROW line */
p2_kx:                                  /* DX = key, AL = the field (FF: --) */
    call    puts
    cmp     al, 0xFF
    jne     puthex8
    push    dx
    mov     dx, offset s2_dash
    call    puts
    pop     dx
    ret
p2_print:
    mov     dx, offset s_row
    call    puts
    mov     dx, [si]
    call    puts
    mov     dx, offset s_tr
    call    puts
    mov     al, [trial]
    call    puthex8
    cmp     byte ptr [p2_tmo], 8
    jne     1f
    mov     dx, offset s2_skip
    jmp     puts
1:  mov     dx, offset s2_irr0
    mov     al, [p2_irr0]
    call    p2_kx
    mov     dx, offset s2_b
    call    puts
    movzx   cx, byte ptr [p2_nb]
    xor     bx, bx
    jcxz    3f
2:  mov     al, [p2_bytes + bx]
    call    puthex8
    inc     bx
    loop    2b
    jmp     4f
3:  mov     dx, offset s2_dash
    call    puts
4:  mov     dx, offset s2_irr
    mov     al, [p2_irr]
    call    p2_kx
    mov     dx, offset s2_isr
    mov     al, [p2_isr]
    call    p2_kx
    mov     dx, offset s2_pre
    mov     al, [p2_pre]
    call    p2_kx
    mov     dx, offset s2_n0
    mov     al, [p2_n0]
    call    p2_kx
    mov     dx, offset s2_n2
    mov     al, [p2_n2]
    call    p2_kx
    mov     dx, offset s2_i0
    mov     al, [p2_i0]
    call    p2_kx
    mov     dx, offset s2_i2
    mov     al, [p2_i2]
    call    p2_kx
    mov     dx, offset s2_storm
    mov     al, [p2_storm]
    call    p2_kx
    mov     dx, offset s2_eoi
    mov     al, [p2_eoi]
    call    p2_kx
    mov     dx, offset s_tmo
    call    puts
    mov     al, [p2_tmo]
    call    puthex8
    jmp     putnl

s2_hdr:     .ascii "PICROT2 v1: the master 8259's poll, special mask, AEOI, ICW1 ISR and LTIM rows\r\n$"
s2_safe:    .ascii "MODE rows=PL1,PL2,PL3,SM,SM0 (OCW2/OCW3 only)\r\n$"
s2_reinit:  .ascii "MODE rows=IC,AE0,AE,LT0,LT (ICW1-ICW4; the firmware's 11 08 80 1D written back)\r\n$"
s2_busy:    .ascii "PICROT2 SKIP: a master ISR bit is set at entry\r\n$"
s2_simr:    .ascii " simr was=$"
s2_done:    .ascii "PICROT2 DONE\r\n$"
s2_skip:    .ascii " SKIP not_periodic\r\n$"
s2_dash:    .ascii "--$"
s2_irr0:    .ascii " irr0=$"
s2_b:       .ascii " b=$"
s2_irr:     .ascii " irr=$"
s2_isr:     .ascii " isr=$"
s2_pre:     .ascii " pre=$"
s2_n0:      .ascii " n0=$"
s2_n2:      .ascii " n2=$"
s2_i0:      .ascii " i0=$"
s2_i2:      .ascii " i2=$"
s2_storm:   .ascii " storm=$"
s2_eoi:     .ascii " eoi=$"
n2_pl1:     .ascii "PL1$"
n2_pl2:     .ascii "PL2$"
n2_pl3:     .ascii "PL3$"
n2_sm:      .ascii "SM $"
n2_sm0:     .ascii "SM0$"
n2_ic:      .ascii "IC $"
n2_ae0:     .ascii "AE0$"
n2_ae:      .ascii "AE $"
n2_lt0:     .ascii "LT0$"
n2_lt:      .ascii "LT $"
p2_safe_rows:
    .word   n2_pl1, r_pl1, n2_pl2, r_pl2, n2_pl3, r_pl3, n2_sm, r_sm, n2_sm0, r_sm0, 0
p2_re_rows:
    .word   n2_ic, r_ic, n2_ae0, r_ae0, n2_ae, r_ae, n2_lt0, r_lt0, n2_lt, r_lt, 0

p2_one:     .word 0, 0, 0
p2_reinit:  .byte 0
p2_simr:    .byte 0
p2_only:    .byte 0
p2_smm:     .byte 0
p2_live:    .byte 0
p2_nb:      .byte 0
p2_tmo:     .byte 0
h0_eoi:     .byte 1
h2_eoi:     .byte 1
h0_n:       .byte 0
h2_n:       .byte 0
p2_f0:
p2_irr0:    .byte 0
p2_irr:     .byte 0
p2_isr:     .byte 0
p2_pre:     .byte 0
p2_n0:      .byte 0
p2_n2:      .byte 0
p2_i0:      .byte 0
p2_i2:      .byte 0
p2_storm:   .byte 0
p2_eoi:     .byte 0
p2_bytes:   .space 8
p2_f1:
