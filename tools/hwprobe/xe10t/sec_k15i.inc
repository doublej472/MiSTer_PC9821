/* sec_k15i.inc - XE15I.COM (l_i_tab.inc with K15): kit 15's calendar, IDE and port rows, each
 * section its own keyword. Press no key. Every section puts back what it writes and prints
 * RESTORE lines; every wait has a deadline.
 *
 * /CALS3 (docs/dev/calendar.md, todo/interrupts/upd4990a-tp-opcodes.md):
 *   /CALS2's frame (sec_k14i.inc: T0, IR7 masked, the clock set back on exit), then:
 *   SET rows: S40_B (BASE set, then SHIFT + 40 bits of 30 45 12 15 63 + TIME SET: kit 14's b40
 *     row), S40_P (a 48-bit set of 37 26 15 14 52 98 first, so the register's previous top byte
 *     is 98), S40_R (BASE, 1.1 s, TIME READ (opcode 3, nothing shifted out), then the 40 bits),
 *     S1_1 and S1_0 (BASE, then SHIFT, one bit, TIME SET). r0 at once, r1 1.1 s later.
 *     MAME devices/machine/upd1990a.cpp clk_w shifts the 48-bit register on each clock and
 *     stb_w TIME SET loads it whole: S40_P reads 98 in the seconds, S40_R the time read's year.
 *   TICK16: sixteen BASE sets, each 1/16 s later after a seconds change than the one before
 *     (off= ARTIC ticks from the change to the set), tk= ticks from the set to the first change.
 *     The data sheet's 1 Hz divider is not reset by TIME SET, so tk follows 307200 - off.
 *   TP rows: opcodes 4-7 with 0x128 = 80, 81, 83: falls of IRQ15 (slave IRR bit 7, IR7 masked)
 *     in 100 ms (kit 14's OP rows: 6, 26, 197, 396 at 80).
 *   IV rows: opcodes 8-B (interval 1, 10, 30, 60 s), 0x128 = 80: IRR bit 7 for 2.5 s, l0= its
 *     level at the start, n= transitions, e= ARTIC ticks to each of the first 8.
 *   IR rows: opcode 8 running 1.3 s, then C, D or E, then the same 2.5 s record.
 *   CDAT: REGISTER HOLD (opcode 0), port 0x33 bit 0 (the chip's DATA OUT) for 3 s, recorded the
 *     same way: the data sheet gives DATA OUT a 1 Hz square wave in REGISTER HOLD.
 *   RESTORE: /CALS2's (the clock to T0 + elapsed, TP 64 Hz, 0x128 and IMR_S as found).
 *
 * /IDEDG2 (todo/capture-pending/ata-execute-diagnostic.md "Kit 15"): /IDEDG's ATAPI-bank rows
 *   (DG_<b>A0M, DG_<b>A0S) with a phase before each diagnostic: R (DEVICE RESET 0x08 to A0, BSY
 *   clear within 1 s) or T (SRST: 0x074C <- 04, 25 us, 00), then err sc sn cl ch dh and the
 *   alternate status read as pre= (no status read: INTRQ is left as the reset leaves it), then
 *   EXECUTE DEVICE DIAGNOSTIC as /IDEDG. Rows with no phase (N) as the control. Kit 14 read sc
 *   03 and sn 00 02 on the ATAPI bank (docs/probes/KIT14-XE10-IDEDG.TXT); ATA-3 sets sc sn 01 01
 *   after the diagnostic and after a reset. All of /IDEDG's safety holds (kd_safe after every
 *   trial, no DOS write between a trial's first port write and its safe point).
 *
 * /IOPRB2 (todo/capture-pending/xe10-io-timing-egc.md, "Kit 15"): ARTIC ticks per 1024 byte reads,
 *   four runs each, under cli, of 0x005C (the default class, R8_005C), 0x0188, 0x018A, 0x0640,
 *   0x0641, then 0x005C again; each row prints 0x0188 (bit 7: the OPNA busy flag) and 0x0432 (the
 *   IDE bank) read before the runs. Kit 14's IOPRB read 919/925 and 461/458 where earlier captures
 *   read the default class.
 *
 * /DMAMS2 (todo/capture-pending/osd-machine-settings.md, steps 2 and 4 without SETUP): 0x861E and
 *   0xF4 read; 0xF4 <- 04, then 05, reading 0xF4 0xF6 0xF0 after each; 0xF4 <- 04 when 0x861E bit
 *   4 is set (compatible), else 05 (BANK4@0x4B54's write). Then under cli: 0x7FDD read, mode
 *   words 92, 82, 9B to 0x7FDF, 0x7FDB read after each; 0x7FDF <- 93 and 0x7FDD <- its as-found
 *   read. NP2kai io/mouseif.c returns 40 at 0x7FDB with port B an input; MAME pc9801.cpp the DIP
 *   bit; every Xe10 capture reads FF with the BIOS's 93.
 */
tc_cals3:   .asciz "W: 20 (calendar serial: TIME SET 48, 40 and 1 bits, TIME READ, opcodes 0-E), 128 (80 81 83, as found after), IMR_S bit 7; the clock set back to T0 (+ elapsed when T0 is valid)"
tc_idedg2:  .asciz "W: 432 (bank, as found after), 64C (A0 B0, as found after), 74C (04 00 02, 00 after), 64E (08 90, EC, 91 only to restore the CF's geometry), 0A (IMR_S bit 1), 08/00 (OCW3 0A, EOI 61/67), IVT[11h] (restored)"
tc_ioprb2:  .asciz "R: 5C 188 18A 640 641 432; nothing written"
tc_dmams2:  .asciz "W: F4 (04 05, the 861E bit 4 value after), 7FDF (92 82 9B, 93 after), 7FDD (as found after); R: 861E F4 F6 F0 7FDB 7FDD"
nm_cals3:   .asciz "CALS3"
nm_idedg2:  .asciz "IDEDG2"
nm_ioprb2:  .asciz "IOPRB2"
nm_dmams2:  .asciz "DMAMS2"

/* ================================================================ /CALS3 */
k8_pa:      .byte 0x30, 0x45, 0x12, 0x15, 0x63, 0x20
k8_pp:      .byte 0x37, 0x26, 0x15, 0x14, 0x52, 0x98
k8_p1:      .byte 0x01
k8_p0:      .byte 0x00
k8_ts40b:   .asciz "S40_B"
k8_ts40p:   .asciz "S40_P"
k8_ts40r:   .asciz "S40_R"
k8_ts11:    .asciz "S1_1"
k8_ts10:    .asciz "S1_0"
k8_ttick:   .asciz "TICK16"
k8_ttp:     .asciz "TP"
k8_tiv:     .asciz "IV"
k8_tir:     .asciz "IR"
k8_tcdat:   .asciz "CDAT"
k8_krd:     .asciz "rd"
k8_kpre:    .asciz "pre"
k8_koff:    .asciz "off"
k8_ktk:     .asciz "tk"
k8_ke:      .asciz "e"
/* tag, pattern, bits, before (0 BASE, 1 BASE + 1.1 s + TIME READ, 2 the k8_pp set) */
k8_srows:
    .word k8_ts40b, k8_pa, 40, 0
    .word k8_ts40p, k8_pa, 40, 2
    .word k8_ts40r, k8_pa, 40, 1
    .word k8_ts11, k8_p1, 1, 0
    .word k8_ts10, k8_p0, 1, 0
    .word 0

/* k8_setn: SI = bytes, CX = bits (LSB first): SHIFT, the bits, TIME SET, REGISTER HOLD */
k8_setn:
    pushad
    pushf
    cli
    mov     byte ptr [qc_wrote], 1
    mov     ah, 1
    call    qc_send
    mov     dx, cx
    xor     bx, bx
1:  test    bx, 7
    jnz     2f
    mov     ah, byte ptr [si]
    inc     si
2:  shr     ah, 1
    mov     al, 0x07
    jae     3f
    mov     al, 0x27
3:  call    qc_bit
    inc     bx
    cmp     bx, dx
    jb      1b
    mov     al, 0x07
    out     0x20, al
    call    qc_wt
    mov     ah, 2
    call    qc_send
    mov     ah, 0
    call    qc_send
    popf
    popad
    ret

/* k8_srow: BX = a k8_srows entry */
k8_srow:
    pushad
    call    mk_rearm
    mov     si, word ptr [bx]
    mov     ax, 0x0020
    call    row_mark
    cmp     word ptr [bx+6], 2
    jne     1f
    mov     si, offset k8_pp
    call    qc_set
    jmp     3f
1:  mov     si, offset qc_base
    call    qc_set
    cmp     word ptr [bx+6], 1
    jne     3f
    mov     ecx, QC_1100MS
    call    qc_wait
    pushf
    cli
    mov     ah, 3
    call    qc_send
    popf
3:  mov     si, word ptr [bx+2]
    mov     cx, word ptr [bx+4]
    call    k8_setn
    mov     di, offset qc_r0
    call    qc_read6
    mov     ecx, QC_1100MS
    call    qc_wait
    mov     di, offset qc_r1
    call    qc_read6
    mov     si, word ptr [bx]
    call    mk_x
    PS      " bits="
    movzx   eax, word ptr [bx+4]
    call    out_d
    mov     si, offset k8_kpre
    mov     al, byte ptr [bx+6]
    call    mk_kx
    mov     cx, 6
    mov     si, offset qc_kr0
    mov     bx, offset qc_r0
    call    mk_hexs
    mov     si, offset qc_kr1
    mov     bx, offset qc_r1
    call    mk_hexs
    call    out_nl
    popad
    ret

/* k8_tick: TICK16 */
k8_tick:
    mov     si, offset k8_ttick
    mov     ax, 0x0020
    call    row_mark
    xor     di, di
1:  call    mk_rearm
    call    qc_edge
    call    artic_read
    mov     dword ptr [k8_t0], eax
    movzx   ecx, di
    imul    ecx, ecx, 19200 / 4         /* DI steps 4: (i / 16) s */
2:  mov     eax, dword ptr [k8_t0]
    call    artic_since
    cmp     eax, ecx
    jb      2b
    mov     si, offset qc_base
    call    qc_set
    call    artic_read
    mov     dword ptr [k8_t1], eax
    sub     eax, dword ptr [k8_t0]
    and     eax, 0x00FFFFFF
    mov     dword ptr [k8_off + di], eax
    mov     eax, 399360
    call    dl_start
    xor     edx, edx
3:  call    qc_rsec
    test    al, al
    jnz     4f
    call    dl_check
    jnc     3b
    jmp     5f
4:  mov     eax, dword ptr [k8_t1]
    call    artic_since
    mov     edx, eax
5:  mov     dword ptr [k8_tk + di], edx
    call    qc_tick
    add     di, 4
    cmp     di, 64
    jb      1b
    mov     si, offset k8_ttick
    call    mk_x
    mov     cx, 16
    mov     si, offset k8_koff
    mov     bx, offset k8_off
    call    mk_decs
    mov     si, offset k8_ktk
    mov     bx, offset k8_tk
    call    mk_decs
    jmp     out_nl

/* k8_falls: AL = 0x128 value -> EAX = falls of the slave IRR bit 7 in 100 ms (qc_falls's loop) */
k8_falls:
    push    bx
    push    ecx
    push    dx
    pushf
    cli
    mov     dx, 0x0128
    out     dx, al
    call    mk_irrs
    mov     bl, al
    xor     ecx, ecx
    mov     eax, T_100MS
    call    dl_start
1:  mov     dx, 256
2:  in      al, 0x08
    xor     bl, al
    test    bl, 0x80
    jz      3f
    test    al, 0x80
    jnz     3f
    inc     ecx
3:  mov     bl, al
    dec     dx
    jnz     2b
    call    dl_check
    jnc     1b
    popf
    mov     eax, ecx
    pop     dx
    pop     ecx
    pop     bx
    ret

k8_cfgs:    .byte 0x80, 0x81, 0x83
k8_tp:
    mov     ah, 4
1:  push    ax
    call    mk_rearm
    mov     si, offset k8_ttp
    mov     ax, 0x0020
    call    row_mark
    mov     si, offset qc_base
    call    qc_set
    pop     ax
    push    ax
    pushf
    cli
    call    qc_send
    popf
    xor     bx, bx
2:  mov     al, byte ptr [k8_cfgs + bx]
    call    k8_falls
    shl     bx, 2
    mov     dword ptr [k8_tk + bx], eax
    shr     bx, 2
    inc     bx
    cmp     bx, 3
    jb      2b
    call    qc_tick
    mov     si, offset k8_ttp
    call    mk_x
    PS      " op="
    pop     ax
    push    ax
    mov     al, ah
    call    out_x2
    PS      " f80="
    mov     eax, dword ptr [k8_tk]
    call    out_d
    PS      " f81="
    mov     eax, dword ptr [k8_tk+4]
    call    out_d
    PS      " f83="
    mov     eax, dword ptr [k8_tk+8]
    call    out_d
    call    out_nl
    pop     ax
    inc     ah
    cmp     ah, 8
    jb      1b
    mov     dx, 0x0128
    mov     al, 0x80
    out     dx, al
    ret

/* k8_rec: DX = port, BL = mask, EAX = ticks -> k8_l0, k8_n, k8_e[8] (ARTIC since the start) */
k8_rec:
    pushad
    call    dl_start
    call    artic_read
    mov     dword ptr [k8_t0], eax
    in      al, dx
    and     al, bl
    mov     bh, al
    mov     byte ptr [k8_l0], al
    xor     di, di
    mov     dword ptr [k8_n], 0
1:  mov     cx, 64
2:  in      al, dx
    and     al, bl
    cmp     al, bh
    je      4f
    mov     bh, al
    inc     dword ptr [k8_n]
    cmp     di, 32
    jae     4f
    push    eax
    mov     eax, dword ptr [k8_t0]
    call    artic_since
    mov     dword ptr [k8_e + di], eax
    pop     eax
    add     di, 4
4:  loop    2b
    call    qc_tick
    call    dl_check
    jnc     1b
    mov     word ptr [k8_ne], di
    popad
    ret

/* k8_prec: SI = tag, AH = opcode (FF: none) -> the X line of the last k8_rec */
k8_prec:
    call    mk_x
    cmp     ah, 0xFF
    je      1f
    PS      " op="
    mov     al, ah
    call    out_x2
1:  PS      " l0="
    mov     al, byte ptr [k8_l0]
    call    out_x2
    PS      " n="
    mov     eax, dword ptr [k8_n]
    call    out_d
    mov     cx, word ptr [k8_ne]
    shr     cx, 2
    mov     si, offset k8_ke
    mov     bx, offset k8_e
    call    mk_decs
    jmp     out_nl

/* k8_irow: SI = tag, AH = opcode, AL = 1: opcode 8 runs 1.3 s first */
k8_irow:
    pushad
    call    mk_rearm
    push    ax
    push    si
    mov     ax, 0x0020
    call    row_mark
    mov     si, offset qc_base
    call    qc_set
    mov     dx, 0x0128
    mov     al, 0x80
    out     dx, al
    call    mk_irrs
    pop     si
    pop     ax
    test    al, al
    jz      1f
    push    ax
    pushf
    cli
    mov     ah, 8
    call    qc_send
    popf
    mov     ecx, 399360
    call    qc_wait
    pop     ax
1:  pushf
    cli
    call    qc_send
    popf
    push    ax
    mov     dx, 0x0008
    mov     bl, 0x80
    mov     eax, 768000
    call    k8_rec
    pop     ax
    call    k8_prec
    popad
    ret

k8_rows:
    mov     bx, offset k8_srows
1:  cmp     word ptr [bx], 0
    je      2f
    call    k8_srow
    add     bx, 8
    jmp     1b
2:  call    k8_tick
    call    k8_tp
    mov     ah, 8
3:  mov     si, offset k8_tiv
    xor     al, al
    call    k8_irow
    inc     ah
    cmp     ah, 0x0C
    jb      3b
4:  mov     si, offset k8_tir
    mov     al, 1
    call    k8_irow
    inc     ah
    cmp     ah, 0x0F
    jb      4b
    call    mk_rearm
    mov     si, offset k8_tcdat
    mov     ax, 0x0033
    call    row_mark
    mov     si, offset qc_base
    call    qc_set
    pushf
    cli
    xor     ah, ah
    call    qc_send
    popf
    mov     dx, 0x0033
    mov     bl, 0x01
    mov     eax, 921600
    call    k8_rec
    mov     si, offset k8_tcdat
    mov     ah, 0xFF
    call    k8_prec
    jmp     kc_exit

sec_cals3:
    mov     byte ptr [k8_on], 1
    jmp     sec_cals2

/* ================================================================ /IDEDG2 */
k9_pch:     .ascii "NRT"

/* k9_pre: (kd_trial, IF = 0, the device selected) the phase before the diagnostic */
k9_pre:
    cmp     byte ptr [k9_ph], 0
    je      9f
    pushad
    cmp     byte ptr [k9_ph], 1
    jne     1f
    mov     dx, 0x064E
    mov     al, 0x08                    /* DEVICE RESET */
    out     dx, al
    jmp     2f
1:  mov     dx, 0x074C
    mov     al, 0x04                    /* SRST */
    out     dx, al
    mov     eax, 8
    call    dl_start
11: call    dl_check
    jnc     11b
    mov     al, byte ptr [kd_n]
    shl     al, 1
    out     dx, al
    call    kd_set
2:  mov     eax, T_1S                   /* BSY clear on the alternate status */
    call    dl_start
    mov     dx, 0x074C
3:  in      al, dx
    test    al, 0x80
    jz      4f
    call    dl_check
    jnc     3b
    or      byte ptr [kd_to], 8
4:  mov     dx, 0x0642
    mov     di, offset k9_regs
5:  in      al, dx
    mov     byte ptr [di], al
    inc     di
    add     dx, 2
    cmp     dx, 0x064C
    jbe     5b                          /* err sc sn cl ch dh */
    mov     dx, 0x074C
    in      al, dx
    mov     byte ptr [di], al
    popad
9:  ret

/* k9_ppre: (kd_trial's X line) " ph=<N|R|T> pre=err.sc.sn.cl.ch.dh.ast" */
k9_ppre:
    cmp     byte ptr [k9_on2], 0
    je      3f
    PS      " ph="
    movzx   bx, byte ptr [k9_ph]
    mov     al, byte ptr [k9_pch + bx]
    call    out_c
    cmp     bx, 0
    je      3f
    PS      " pre="
    mov     si, offset k9_regs
    mov     cx, 7
1:  lodsb
    call    out_x2
    cmp     cx, 1
    je      2f
    mov     al, '.'
    call    out_c
2:  loop    1b
3:  ret

/* k9_rows: (sec_idedg's row loop with /IDEDG2) the ATAPI bank, A0, nIEN 0, modes M and S, phases N R T */
k9_rows:
    mov     al, byte ptr [kd_cf]
    xor     al, 1
    mov     byte ptr [kd_b], al
    mov     byte ptr [kd_d], 0xA0
    mov     byte ptr [kd_n], 0
    mov     byte ptr [k9_ph], 0
1:  mov     byte ptr [kd_m], 0
2:  call    kd_row
    inc     byte ptr [kd_m]
    cmp     byte ptr [kd_m], 2
    jb      2b
    inc     byte ptr [k9_ph]
    cmp     byte ptr [k9_ph], 3
    jb      1b
    mov     byte ptr [k9_ph], 0
    jmp     kd_exit

sec_idedg2:
    mov     byte ptr [k9_on], 1
    jmp     sec_idedg

/* ================================================================ /IOPRB2 */
k10_ports:  .word 0x005C, 0x0188, 0x018A, 0x0640, 0x0641, 0x005C, 0
k10_tag:    .asciz "R8_"
k10_ks:     .asciz "s188"
k10_kb:     .asciz "b432"
k10_ka:     .asciz "art"

sec_ioprb2:
    mov     si, offset nm_ioprb2
    mov     eax, WD_10S
    mov     bx, offset k10_exit
    call    sec_begin
    mov     di, offset k10_ports
1:  mov     dx, word ptr [di]
    test    dx, dx
    jz      k10_exit
    call    mk_rearm
    mov     si, offset k10_tag
    mov     ax, dx
    call    row_mark
    mov     dx, 0x0188
    in      al, dx
    mov     byte ptr [k10_s], al
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [k10_b], al
    xor     bx, bx
2:  mov     dx, word ptr [di]
    cli
    call    artic_read
    mov     dword ptr [k8_t0], eax
    mov     cx, 1024
3:  in      al, dx
    loop    3b
    mov     eax, dword ptr [k8_t0]
    call    artic_since
    sti
    mov     dword ptr [k8_e + bx], eax
    add     bx, 4
    cmp     bx, 16
    jb      2b
    mov     si, offset k10_tag
    call    mk_x
    mov     ax, word ptr [di]
    call    out_x4
    mov     si, offset k10_ks
    mov     al, byte ptr [k10_s]
    call    mk_kx
    mov     si, offset k10_kb
    mov     al, byte ptr [k10_b]
    call    mk_kx
    mov     cx, 4
    mov     si, offset k10_ka
    mov     bx, offset k8_e
    call    mk_decs
    call    out_nl
    add     di, 2
    jmp     1b
k10_exit:
    call    sec_disarm
    call    sec_end
    ret

/* ================================================================ /DMAMS2 */
k11_tf4:    .asciz "F4W"
k11_tm:     .asciz "MOUSE"
k11_tst:    .asciz "AF"
k11_nf4:    .asciz "PF4_DMACLK"
k11_nm:     .asciz "P7FDF_MODE"
k11_nc:     .asciz "P7FDD_PORTC"
k11_vals:   .byte 0x04, 0x05
k11_modes:  .byte 0x92, 0x82, 0x9B

sec_dmams2:
    mov     si, offset nm_dmams2
    mov     eax, WD_10S
    mov     bx, offset k11_exit
    call    sec_begin
    mov     byte ptr [k11_w], 0
    mov     si, offset k11_tst
    mov     ax, 0x00F4
    call    row_mark
    mov     dx, 0x861E
    in      al, dx
    mov     byte ptr [k11_dip], al
    mov     dx, 0x7FDD
    in      al, dx
    mov     byte ptr [k11_pc], al
    mov     si, offset k11_tst
    call    mk_x
    PS      " 861e="
    mov     al, byte ptr [k11_dip]
    call    out_x2
    PS      " f4="
    in      al, 0xF4
    call    out_x2
    PS      " 7fdb="
    mov     dx, 0x7FDB
    in      al, dx
    call    out_x2
    PS      " 7fdd="
    mov     al, byte ptr [k11_pc]
    call    out_x2
    call    out_nl
    mov     byte ptr [k11_w], 1
    xor     bx, bx
1:  mov     si, offset k11_tf4
    mov     ax, 0x00F4
    call    row_mark
    mov     al, byte ptr [k11_vals + bx]
    out     0xF4, al
    mov     si, offset k11_tf4
    call    mk_x
    PS      " w="
    mov     al, byte ptr [k11_vals + bx]
    call    out_x2
    PS      " f4="
    in      al, 0xF4
    call    out_x2
    PS      " f6="
    in      al, 0xF6
    call    out_x2
    PS      " f0="
    in      al, 0xF0
    call    out_x2
    call    out_nl
    inc     bx
    cmp     bx, 2
    jb      1b
    call    k11_f4back
    mov     byte ptr [k11_w], 2
    mov     si, offset k11_tm
    mov     ax, 0x7FDF
    call    row_mark
    xor     bx, bx
2:  cli
    mov     dx, 0x7FDF
    mov     al, byte ptr [k11_modes + bx]
    out     dx, al
    call    kd_set
    mov     dx, 0x7FDB
    in      al, dx
    mov     byte ptr [k11_r + bx], al
    inc     bx
    cmp     bx, 3
    jb      2b
    call    k11_mback
    sti
    mov     byte ptr [k11_w], 1
    mov     si, offset k11_tm
    call    mk_x
    PS      " m92="
    mov     al, byte ptr [k11_r]
    call    out_x2
    PS      " m82="
    mov     al, byte ptr [k11_r+1]
    call    out_x2
    PS      " m9b="
    mov     al, byte ptr [k11_r+2]
    call    out_x2
    call    out_nl
k11_exit:
    call    sec_disarm
    cmp     byte ptr [k11_w], 0
    je      9f
    cmp     byte ptr [k11_w], 2
    jne     1f
    cli
    call    k11_mback
    sti
1:  call    k11_f4back
    mov     si, offset k11_nf4
    mov     eax, 0x04
    test    byte ptr [k11_dip], 0x10
    jnz     2f
    mov     al, 0x05
2:  call    rs_default
    mov     si, offset k11_nm
    mov     eax, 0x93
    call    rs_default
    mov     dx, 0x7FDD
    mov     al, byte ptr [k11_pc]
    mov     si, offset k11_nc
    call    rs_port8
9:  call    sec_end
    ret

k11_f4back:
    mov     al, 0x04
    test    byte ptr [k11_dip], 0x10
    jnz     1f
    mov     al, 0x05
1:  out     0xF4, al
    ret

k11_mback:                              /* IF = 0 */
    push    dx
    mov     dx, 0x7FDF
    mov     al, 0x93
    out     dx, al
    call    kd_set
    mov     dx, 0x7FDD
    mov     al, byte ptr [k11_pc]
    out     dx, al
    pop     dx
    ret

    VARS
    .p2align 2
k8_t0:      .long 0
k8_t1:      .long 0
k8_n:       .long 0
k8_off:     .space 64
k8_tk:      .space 64
k8_e:       .space 32
k8_ne:      .word 0
k8_l0:      .byte 0
k8_on:      .byte 0
k8_cur:     .byte 0
k9_on:      .byte 0
k9_on2:     .byte 0
k9_ph:      .byte 0
k9_regs:    .space 8
k10_s:      .byte 0
k10_b:      .byte 0
k11_w:      .byte 0
k11_dip:    .byte 0
k11_pc:     .byte 0
k11_r:      .space 3
    ENDVARS
