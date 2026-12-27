/* sec_k14c.inc - XE10C.COM (l_c_tab.inc): kit 14's interrupt and timer rows, each section its own
 * keyword so the unattended kit runs one per boot and a hang names it. Press no key while they run.
 * Every section restores what it writes and prints RESTORE lines.
 *
 * /IRACE5 (todo/interrupts/intr-fall-delay.md, "Kit 14"): /IRACE (sec_irace.inc, the same row
 *   grammar, printed as section IRACE so its decoder reads the rows) without the WDS and CTS
 *   families: MKS_K* with 64 trials per K (kit 13's 512 did not fit: a mask loop the race never
 *   hits runs its 65535 passes, about 0.1 s a trial), NIL_S, NIL_MS, then WDM_K*, CTM_K*, MKM_K*,
 *   NIL_M, NIL_MM as /IRACE. The watchdog restarts at every variant (ir_variant). The decoder's
 *   CTS control is absent here, so its WDS/CTS verdicts do not apply; the MKS/MKM ones do.
 *   References: the 8259A data sheet answers a request gone before the first INTA as IR7 with no ISR
 *   bit (0x0F; 0x17 through the cascade): `s0f`/`s17` entries. NP2kai applies the IMR at once
 *   (`io/pic.c` pic_o02/pic_o0a), so it predicts no entry at all inside a mask loop (`own` only
 *   in the settle after it). MAME's pic8259 re-evaluates INT at the IMR write (set_timer in
 *   `pic8259.cpp` write), the same prediction.
 *
 * /PITY (closed item pit-mode3-count-1, "Xe10 test (kit 14)"): PIT channels 0 (0x71)
 *   and 2 (0x75, the RS-232C clock), control 0x77 (NP2kai `io/pit.c` itimer_bind, MAME
 *   `pc9801.cpp`). Rows PM3C1_<ch> (mode 3, LSB/MSB 01 00) and PM3L1_<ch> (mode 3, LSB only 01):
 *   `sc=` the read-back status (0x77 <- E2 ch 0 / E8 ch 2) right after the control word, `sl=`
 *   after the LSB, `sm=` after the MSB; `cnt=` twelve latched counts; `st=`; then for 100 ms
 *   of ARTIC the first six OUT changes `oc=` and count reloads `wr=` (ticks), `it=` samples; on
 *   channel 0, with the master IMR bit 0 clear and IF = 0, the IRR bit 0 in the same samples:
 *   `i0=` its first level, `ir=`/`if=` rises/falls, `it0=` the first change. PM2C1_0 (mode 2,
 *   01 00): 256 pairs by the read-back command C2 (count and status latched together; 8254 data
 *   sheet: the status byte is read first): `nOC=` the pairs per OUT level O and count C (0 or 1),
 *   `nx=` other counts, `p=` the first 32 as SS:CCCC.
 *   References: MAME `pit8253.cpp` adjusted_count() runs a count of 1 in mode 3 as given (OUT
 *   toggles at every count, a square wave of 2 clocks); mode 2 (phases 2-3) holds OUT low for
 *   one clock per period, with a value of 1 then. NP2kai `io/pit.c` runs count 1 as 65536 in
 *   mode 3. Kit 13 on the Xe10: OUT stays low in mode 3 at count 1 (KIT13-XE10-PITX.TXT).
 *   Channel 2's count cannot be read back: its status and the largest of 16384 latched counts
 *   (a mode-3 counter shows its initial count for one clock per half period) are taken first,
 *   and that count is written back with the as-found control (RESTORE PIT_CH2, the same
 *   measure after). Channel 2 is skipped unless it was found in mode 3, LSB/MSB. The reboot
 *   that ends the kit step re-runs the BIOS's POST, which programs channel 2 again.
 *
 * /CALC (closed item irq15-line-masked): IR7 masked, the slave IRR
 *   sampled (OCW3 0A). Row C (the k=C leg): 0x128 <- 80, a fall of the line, d = 0 or 8 ms, then
 *   0x128 <- cfg & 7F for cfg 80, 81, 83, 82; `l0=` the IRR bit 7 level at once, then 100 ms:
 *   `nr=`/`nf=` rises/falls, `e=` the first twelve edges as ARTIC ticks after the clearing write
 *   (a rise +t, a fall printed as 1000000 + t); then 0x128 <- cfg and `w2f=` the ticks to the
 *   next fall (as k=W). Then the d = 0..15 k=D rows of /IRQS again (qs_calrow, CALPH rows) for
 *   cfg 80, 81, 83. References: NP2kai and MAME model no line for the uPD4990A interval output
 *   (none of the three outcomes in the todo is predicted); the uPD4990A data sheet gives TP as a
 *   50 % square wave.
 *
 * /VSYNC3 (closed item vsync-irq2): INT 0Ah on a counting handler (specific EOI
 *   62, no re-arm), VSYNC from 0xA0 bit 5, every wait bounded by 60 ms of ARTIC (to=).
 *   VE (8 trials, IF = 0, IR2 masked): 0x64 <- 00 at a VSYNC fall, then at the next rise the
 *   master IRR (a), 0x64 <- 00, the IRR at once (b) and 20 us later (c); IR2 unmasked with IF = 1:
 *   deliveries over 1 ms (n1) and up to 0.2 ms after the next rise (n2). `a=`..`c=` IRR bit 2
 *   per trial.
 *   VG (8 trials, masked, IF = 0): armed at a fall; the IRR at the rise (r), at the following
 *   fall (f), 8 ms later (h) and at the next rise (n); 0x64 <- 00 at the end of the phase.
 *   VH (arm at a known line): per delay, 3 trials: IR2 masked, a VSYNC rise and fall timed; at
 *   fall + d (d = 0, 1, 4, 8, 12, 15 ms; `d=-1`: 0.1 ms after the rise, inside VSYNC) the IRR
 *   (`pre=`), IR2 unmasked, 0x64 <- 00, IF = 1; then the next two rises (r1, r2) and the first
 *   delivery (del), ticks after the arm, mod 65536 (65535: none).
 *   References: NP2kai `io/gdc.c` gdc_o64 only arms (vsyncint = 1); `pccore.c` screenvsync
 *   raises IR2 at the VSYNC start when armed, and screendisp (the display start) clears a
 *   still-pending IRR bit 2 and re-arms. So NP2kai: VE b = c = a (no withdraw), VG f = h = 0
 *   with n = 1, VH del = r1. MAME `pc9801.cpp` vrtc_clear_w drops IR2 (pic ir2_w(0)) and
 *   vrtc_irq raises it at every VSYNC rise with no arm; its `pic8259.cpp` set_irq_line clears
 *   IRR when the line drops: VE b = c = 0, VG r = f = h = 1, VH del = r1.
 *
 * /MPU3 (docs/dev/known-differences.md, the MIDI card): the MPU-PC98 at 0xE0D0/0xE0D2 (sec_mpu2.inc's
 *   path, IR6 masked; SKIP no_card as /MPU2). Row SWP per idle 0, 2, .. 60 ms (31 rows) with E7
 *   05, then NOD per idle 0, 10, 20, 30, 40, 60 ms with E7 04: a reset (0xFF), `rst=` its ack
 *   byte and `ra=` ticks from its write to its ack, E7 <n>, the idle, 0x95: `r95=` ticks from
 *   the reset's ack to the 0x95 write, `a95=` from the 0x95 write to its ack, `fd_pre=` FD bytes
 *   dropped before that ack, `first=` the first FD after the 0x95 write, then n/oth/span and 16
 *   intervals (qm_pfd), 0x94. References: NP2kai `cbus/mpu98ii.c` (the core's dither source)
 *   restarts nothing at 0x95; no reference models the start
 *   delay. The MPU is left reset (UART off).
 */
tc_irace5:  .asciz "IVT 08-17 (counting handlers, restored) IMR_M IMR_S OCW3; 0x432 0x64C 0x64E <- EC (IDENTIFY); 0x43 (17, then 3A 32 16), 0x41 <- 9F 96"
tc_pity:    .asciz "W: 77 71 75 (PIT ch0 mode 0 at the CAL modulus after; ch2 as found after), IMR_M bit 0 (as found after), OCW3 0A"
tc_calc:    .asciz "W: 128 (80 81 82 83 00-03, as found after), IMR_S bit 7 (as found after), OCW3 0A"
tc_vsync3:  .asciz "W: 64, IMR_M bit 2 (as found after), IVT 0A (restored), EOI 62, OCW3 0A"
tc_mpu3:    .asciz "W: E0D2 (FF 94 95 E7; reset after) E0D0 (04 05), IMR_M bit 6 (as found after)"
nm_irace5:  .asciz "IRACE5"
nm_pity:    .asciz "PITY"
nm_calc:    .asciz "CALC"
nm_vsync3:  .asciz "VSYNC3"
nm_mpu3:    .asciz "MPU3"

/* ================================================================ /IRACE5 */
    .equ C1_NMKS, 64
c1_mks:
    .word   ir_n_mks, irt_m, ir_ide_trial, C1_NMKS
    .byte   0x11, 1, 2, 1

sec_irace5:
    mov     si, offset nm_irace         /* the rows read as /IRACE's (xe10t_decode.py) */
    mov     eax, WD_20S
    mov     bx, offset ir_exit          /* sec_irace.inc's restore, then sec_end */
    call    sec_begin
    xor     al, al
    mov     byte ptr [ir_ran], al
    mov     byte ptr [ir_hooked], al
    mov     byte ptr [ir_kw], al
    mov     byte ptr [ir_idew], al
    mov     byte ptr [ir_kdead], al
    cli
    push    es
    xor     ax, ax
    mov     es, ax
    xor     bx, bx
1:  mov     eax, dword ptr es:[0x20 + bx]
    mov     dword ptr [ir_vsave + bx], eax
    add     bx, 4
    cmp     bx, 64
    jb      1b
    pop     es
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [ir_bank], al
    xor     al, al
    out     dx, al
    call    ir_settle
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [ir_64c], al
    mov     dx, 0x0432
    mov     al, byte ptr [ir_bank]
    out     dx, al
    call    ir_settle
    sti
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_m="
    mov     al, byte ptr [imr_m_save]
    call    out_x2
    PS      " imr_s="
    mov     al, byte ptr [imr_s_save]
    call    out_x2
    PS      " bank432="
    mov     al, byte ptr [ir_bank]
    call    out_x2
    PS      " p64c_b0="
    mov     al, byte ptr [ir_64c]
    call    out_x2
    PS      " fams=MKS,NIL_S,NIL_MS,WDM,CTM,MKM,NIL_M,NIL_MM"
    call    out_nl
    mov     byte ptr [ir_ran], 1
    mov     byte ptr [ir_idew], 1
    cli
    call    ir_ide_sel
    pushf
    call    ir_ide_restore
    popf
    sti
    jnc     2f
    mov     si, offset ir_s_ide
    call    skip_line
    jmp     4f
2:  mov     bx, offset c1_mks
    call    ir_family
    mov     bx, offset irf_nil
    xor     al, al
    call    ir_variant
    mov     bx, offset irf_nil + IRF_SZ
    xor     al, al
    call    ir_variant
4:  mov     byte ptr [ir_kw], 1
    cli
    mov     al, 0xFF
    out     0x02, al
    call    ir_kdrain
    mov     al, 0x17
    out     0x43, al
    call    ir_kprime
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    jnc     5f
    mov     si, offset ir_s_kbd
    call    skip_line
    jmp     ir_exit
5:  mov     bx, offset irf_tab + 3*IRF_SZ
    call    ir_family
    mov     bx, offset irf_tab + 4*IRF_SZ
    call    ir_family
    mov     bx, offset irf_tab + 5*IRF_SZ
    call    ir_family
    mov     bx, offset irf_nil + 2*IRF_SZ
    xor     al, al
    call    ir_variant
    mov     bx, offset irf_nil + 3*IRF_SZ
    xor     al, al
    call    ir_variant
    jmp     ir_exit

/* ================================================================ /PITY */
/* rows: tag, channel (0/2), control, LSB, MSB (FF: none) */
c2_rows:
    .word   c2_n1
    .byte   0, 0x36, 0x01, 0x00
    .word   c2_n2
    .byte   0, 0x16, 0x01, 0xFF
    .word   c2_n3
    .byte   2, 0xB6, 0x01, 0x00
    .word   c2_n4
    .byte   2, 0x96, 0x01, 0xFF
    .word   0
c2_n1:      .asciz "PM3C1_0"
c2_n2:      .asciz "PM3L1_0"
c2_n3:      .asciz "PM3C1_2"
c2_n4:      .asciz "PM3L1_2"
c2_n5:      .asciz "PM2C1_0"
c2_tch2:    .asciz "CH2"
c2_nch2:    .asciz "PIT_CH2"
c2_sk2:     .asciz "ch2_not_mode3"
c2_kcnt:    .asciz "cnt"
c2_koc:     .asciz "oc"
c2_kwr:     .asciz "wr"

/* c2_chan: AL = channel (0 or 2) -> the data port, the status and latch commands */
c2_chan:
    mov     byte ptr [c2_ch], al
    mov     word ptr [c2_dp], 0x71
    mov     byte ptr [c2_sc], 0xE2
    mov     byte ptr [c2_lc], 0x00
    cmp     al, 2
    jne     1f
    mov     word ptr [c2_dp], 0x75
    mov     byte ptr [c2_sc], 0xE8
    mov     byte ptr [c2_lc], 0x80
1:  ret

/* c2_cnt: AX = the channel's count, latched, [c2_rw] bytes in pit_swap's order */
c2_cnt:
    push    dx
    push    bx
    mov     al, byte ptr [c2_lc]
    out     0x77, al
    mov     dx, word ptr [c2_dp]
    in      al, dx
    mov     bl, al
    xor     bh, bh
    cmp     byte ptr [c2_rw], 1
    je      1f
    in      al, dx
    mov     bh, al
    cmp     byte ptr [pit_swap], 0
    je      1f
    xchg    bl, bh
1:  mov     ax, bx
    pop     bx
    pop     dx
    ret

c2_st:                                  /* AL = the read-back status of the channel */
    push    dx
    mov     al, byte ptr [c2_sc]
    out     0x77, al
    mov     dx, word ptr [c2_dp]
    in      al, dx
    pop     dx
    ret

c2_tick:                                /* EAX = ARTIC ticks since [c2_t0] */
    call    artic_read
    sub     eax, dword ptr [c2_t0]
    and     eax, 0x00FFFFFF
    ret

/* c2_edges: IF = 0. 100 ms of OUT changes (6), count reloads (6) and, on channel 0, IRR bit 0 */
c2_edges:
    pushad
    call    artic_read
    mov     dword ptr [c2_t0], eax
    xor     eax, eax
    mov     byte ptr [c2_noc], al
    mov     byte ptr [c2_nwr], al
    mov     dword ptr [c2_it], eax
    mov     dword ptr [c2_ir], eax
    mov     dword ptr [c2_if], eax
    mov     dword ptr [c2_it0], 0xFFFFFFFF
    call    c2_st
    mov     byte ptr [c2_lst], al
    call    c2_cnt
    mov     word ptr [c2_lcnt], ax
    call    mk_irrm
    and     al, 0x01
    mov     byte ptr [c2_i0], al
    mov     byte ptr [c2_li], al
1:  call    c2_st
    mov     ah, al
    xor     ah, byte ptr [c2_lst]
    mov     byte ptr [c2_lst], al
    test    ah, 0x80
    jz      2f
    movzx   bx, byte ptr [c2_noc]
    cmp     bx, 6
    jae     2f
    call    c2_tick
    shl     bx, 2
    mov     dword ptr [c2_oc + bx], eax
    inc     byte ptr [c2_noc]
2:  call    c2_cnt
    cmp     ax, word ptr [c2_lcnt]
    mov     word ptr [c2_lcnt], ax
    jbe     3f
    movzx   bx, byte ptr [c2_nwr]
    cmp     bx, 6
    jae     3f
    call    c2_tick
    shl     bx, 2
    mov     dword ptr [c2_wr + bx], eax
    inc     byte ptr [c2_nwr]
3:  cmp     byte ptr [c2_ch], 0
    jne     6f
    call    mk_irrm
    and     al, 0x01
    cmp     al, byte ptr [c2_li]
    je      6f
    mov     byte ptr [c2_li], al
    test    al, al
    jz      4f
    inc     dword ptr [c2_ir]
    jmp     5f
4:  inc     dword ptr [c2_if]
5:  cmp     dword ptr [c2_it0], 0xFFFFFFFF
    jne     6f
    call    c2_tick
    mov     dword ptr [c2_it0], eax
6:  inc     dword ptr [c2_it]
    call    c2_tick
    cmp     eax, T_100MS
    jb      1b
    popad
    ret

/* c2_row: SI = a row of c2_rows; IF = 0 inside, the row printed after */
c2_row:
    pushad
    mov     word ptr [c2_s], si
    mov     al, byte ptr [si+2]
    call    c2_chan
    mov     byte ptr [c2_rw], 2
    cmp     byte ptr [si+5], 0xFF
    jne     1f
    mov     byte ptr [c2_rw], 1
1:  push    si
    mov     si, word ptr [si]
    mov     ax, 0x0077
    call    row_mark
    pop     si
    cli
    mov     al, byte ptr [imr_m_save]
    and     al, 0xFE                    /* IRQ0 open in the IMR, IF = 0: the IRR is only sampled */
    out     0x02, al
    mov     al, byte ptr [si+3]
    out     0x77, al
    call    c2_st
    mov     byte ptr [c2_sx], al
    mov     dx, word ptr [c2_dp]
    mov     al, byte ptr [si+4]
    out     dx, al
    call    c2_st
    mov     byte ptr [c2_sx+1], al
    mov     byte ptr [c2_sx+2], 0xEE
    mov     al, byte ptr [si+5]
    cmp     al, 0xFF
    je      2f
    out     dx, al
    call    c2_st
    mov     byte ptr [c2_sx+2], al
2:  mov     cx, 12
    mov     di, offset c2_cnts
3:  call    c2_cnt
    mov     word ptr [di], ax
    add     di, 2
    loop    3b
    call    c2_st
    mov     byte ptr [c2_st0], al
    call    c2_edges
    mov     al, byte ptr [imr_m_save]
    or      al, 0x01
    out     0x02, al
    sti
    mov     si, word ptr [c2_s]
    mov     si, word ptr [si]
    call    mk_x
    PS      " sc="
    mov     al, byte ptr [c2_sx]
    call    out_x2
    PS      " sl="
    mov     al, byte ptr [c2_sx+1]
    call    out_x2
    PS      " sm="
    mov     al, byte ptr [c2_sx+2]
    call    out_x2
    mov     si, offset c2_kcnt
    mov     bx, offset c2_cnts
    mov     cx, 12
    call    k5_hex16s
    PS      " st="
    mov     al, byte ptr [c2_st0]
    call    out_x2
    mov     si, offset c2_koc
    mov     bx, offset c2_oc
    movzx   cx, byte ptr [c2_noc]
    call    mk_decs
    mov     si, offset c2_kwr
    mov     bx, offset c2_wr
    movzx   cx, byte ptr [c2_nwr]
    call    mk_decs
    PS      " it="
    mov     eax, dword ptr [c2_it]
    call    out_d
    cmp     byte ptr [c2_ch], 0
    jne     4f
    PS      " i0="
    movzx   eax, byte ptr [c2_i0]
    call    out_d
    PS      " ir="
    mov     eax, dword ptr [c2_ir]
    call    out_d
    PS      " if="
    mov     eax, dword ptr [c2_if]
    call    out_d
    PS      " it0="
    mov     eax, dword ptr [c2_it0]
    cmp     eax, 0xFFFFFFFF
    jne     5f
    PS      "-"
    jmp     4f
5:  call    out_d
4:  call    out_nl
    call    mk_rearm
    popad
    ret

/* c2_max2: channel 2's status -> [c2_s2] and the largest of 16384 latched counts -> [c2_m2]
 * (IF = 0 inside) */
c2_max2:
    pushad
    mov     al, 2
    call    c2_chan
    mov     byte ptr [c2_rw], 2
    cli
    call    c2_st
    mov     byte ptr [c2_s2], al
    xor     dx, dx
    mov     cx, 16384
1:  call    c2_cnt
    cmp     ax, dx
    jbe     2f
    mov     dx, ax
2:  loop    1b
    sti
    mov     word ptr [c2_m2], dx
    popad
    ret

/* c2_pm2: PM2C1_0: mode 2 count 1, 256 read-back pairs (C2: count and status latched) */
c2_pm2:
    mov     si, offset c2_n5
    mov     ax, 0x0077
    call    row_mark
    xor     ax, ax
    mov     di, offset c2_h
    mov     cx, 5
    rep     stosw
    cli
    mov     al, 0x34
    out     0x77, al
    mov     al, 0x01
    out     0x71, al
    xor     al, al
    out     0x71, al
    mov     di, offset c2_pp
    mov     cx, 256
1:  mov     al, 0xC2
    out     0x77, al
    in      al, 0x71
    mov     byte ptr [di], al
    in      al, 0x71
    mov     bl, al
    in      al, 0x71
    mov     bh, al
    cmp     byte ptr [pit_swap], 0
    je      2f
    xchg    bl, bh
2:  mov     word ptr [di+1], bx
    add     di, 3
    loop    1b
    sti
    mov     si, offset c2_pp            /* the histogram */
    mov     cx, 256
3:  mov     bx, word ptr [si+1]
    mov     di, 8                       /* nx */
    cmp     bx, 1
    ja      4f
    mov     di, bx
    shl     di, 1
    test    byte ptr [si], 0x80
    jz      4f
    add     di, 4
4:  inc     word ptr [c2_h + di]
    add     si, 3
    loop    3b
    mov     si, offset c2_n5
    call    mk_x
    PS      " n00="
    movzx   eax, word ptr [c2_h]
    call    out_d
    PS      " n01="
    movzx   eax, word ptr [c2_h+2]
    call    out_d
    PS      " n10="
    movzx   eax, word ptr [c2_h+4]
    call    out_d
    PS      " n11="
    movzx   eax, word ptr [c2_h+6]
    call    out_d
    PS      " nx="
    movzx   eax, word ptr [c2_h+8]
    call    out_d
    PS      " p="
    mov     si, offset c2_pp
    mov     cx, 32
5:  mov     al, byte ptr [si]
    call    out_x2
    mov     al, ':'
    call    out_c
    mov     ax, word ptr [si+1]
    call    out_x4
    add     si, 3
    cmp     cx, 1
    je      6f
    mov     al, ','
    call    out_c
6:  loop    5b
    jmp     out_nl

sec_pity:
    mov     si, offset nm_pity
    mov     eax, WD_20S
    mov     bx, offset c2_exit
    call    sec_begin
    mov     byte ptr [c2_w], 1
    mov     byte ptr [c2_w2], 0
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x01
    out     0x02, al
    sti
    /* channel 2 as found */
    mov     si, offset c2_tch2
    mov     ax, 0x0075
    call    row_mark
    call    c2_max2
    mov     al, byte ptr [c2_s2]
    mov     byte ptr [c2_s2a], al
    mov     ax, word ptr [c2_m2]
    mov     word ptr [c2_m2a], ax
    mov     si, offset c2_tch2
    call    mk_x
    PS      " st="
    mov     al, byte ptr [c2_s2a]
    call    out_x2
    PS      " max="
    mov     ax, word ptr [c2_m2a]
    call    out_x4
    call    out_nl
    /* channel 0 rows */
    mov     si, offset c2_rows
    call    c2_row
    add     si, 6
    call    c2_row
    call    c2_pm2
    call    mk_rearm
    /* channel 2 rows: only from mode 3, LSB/MSB, binary (status bits 5:1 = 1 1 x 1 1, bit 0 = 0) */
    mov     al, byte ptr [c2_s2a]
    and     al, 0x37
    cmp     al, 0x36
    je      1f
    mov     si, offset c2_sk2
    call    skip_line
    jmp     c2_exit
1:  mov     byte ptr [c2_w2], 1
    mov     si, offset c2_rows + 12
    call    c2_row
    add     si, 6
    call    c2_row
c2_exit:
    call    sec_disarm
    cmp     byte ptr [c2_w], 0
    je      9f
    cmp     byte ptr [c2_w2], 0
    je      1f
    cli
    mov     al, byte ptr [c2_s2a]       /* the as-found control: channel 2, RW, mode, BCD */
    and     al, 0x3F
    or      al, 0x80
    out     0x77, al
    mov     ax, word ptr [c2_m2a]
    out     0x75, al
    mov     al, ah
    out     0x75, al
    sti
    call    c2_max2
    mov     si, offset c2_nch2
    movzx   eax, word ptr [c2_m2a]
    movzx   edx, word ptr [c2_m2]
    mov     cx, 0x0004
    mov     bl, 3
    call    rs_line
1:  mov     si, offset mk_pitch0
    call    mk_pitdef
    cli
    mov     al, 0x0A
    out     0x00, al
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
9:  call    sec_end
    ret

/* ================================================================ /CALC */
c3_cfgs:    .byte 0x80, 0x81, 0x83, 0x82, 0xFF
c3_dcfgs:   .byte 0x80, 0x81, 0x83, 0xFF
c3_tc:      .asciz "C"
c3_ke:      .asciz "e"

/* c3_row: AL = cfg, BX = d (ms) -> one row C */
c3_row:
    pushad
    mov     byte ptr [c3_cfg], al
    mov     word ptr [c3_d], bx
    call    mk_rearm
    mov     si, offset c3_tc
    mov     ax, 0x0128
    call    row_mark
    xor     eax, eax
    mov     dword ptr [c3_nr], eax
    mov     dword ptr [c3_nf], eax
    mov     dword ptr [c3_w2f], eax
    mov     byte ptr [c3_ne], al
    mov     byte ptr [c3_ok], al
    cli
    mov     dx, 0x0128
    mov     al, 0x80
    out     dx, al
    call    mk_irrs
    call    qs_fall
    test    eax, eax
    jz      5f
    movzx   ecx, word ptr [c3_d]
    imul    ecx, ecx, T_1MS
    mov     ebx, eax
1:  mov     eax, ebx
    call    artic_since
    cmp     eax, ecx
    jb      1b
    mov     dx, 0x0128
    mov     al, byte ptr [c3_cfg]
    and     al, 0x7F
    out     dx, al
    call    artic_read
    mov     dword ptr [c3_t0], eax
    in      al, 0x08
    and     al, 0x80
    mov     byte ptr [c3_l0], al
    mov     byte ptr [c3_li], al
2:  in      al, 0x08
    and     al, 0x80
    cmp     al, byte ptr [c3_li]
    je      4f
    mov     byte ptr [c3_li], al
    mov     ebx, 1000000
    test    al, al
    jz      21f
    inc     dword ptr [c3_nr]
    xor     ebx, ebx
    jmp     22f
21: inc     dword ptr [c3_nf]
22: movzx   di, byte ptr [c3_ne]
    cmp     di, 12
    jae     4f
    mov     eax, dword ptr [c3_t0]
    call    artic_since
    add     eax, ebx
    shl     di, 2
    mov     dword ptr [c3_e + di], eax
    inc     byte ptr [c3_ne]
4:  mov     eax, dword ptr [c3_t0]
    call    artic_since
    cmp     eax, T_100MS
    jb      2b
    mov     dx, 0x0128
    mov     al, byte ptr [c3_cfg]
    out     dx, al
    call    artic_read
    mov     ebx, eax
    call    qs_fall
    test    eax, eax
    jz      5f
    sub     eax, ebx
    and     eax, 0x00FFFFFF
    mov     dword ptr [c3_w2f], eax
    mov     byte ptr [c3_ok], 1
5:  sti
    mov     si, offset c3_tc
    call    mk_x
    PS      " cfg="
    mov     al, byte ptr [c3_cfg]
    call    out_x2
    PS      " d="
    movzx   eax, word ptr [c3_d]
    call    out_d
    cmp     byte ptr [c3_ok], 0
    jne     6f
    PS      " to=1"
6:  PS      " l0="
    movzx   eax, byte ptr [c3_l0]
    shr     eax, 7
    call    out_d
    PS      " nr="
    mov     eax, dword ptr [c3_nr]
    call    out_d
    PS      " nf="
    mov     eax, dword ptr [c3_nf]
    call    out_d
    mov     si, offset c3_ke
    mov     bx, offset c3_e
    movzx   cx, byte ptr [c3_ne]
    call    mk_decs
    PS      " w2f="
    mov     eax, dword ptr [c3_w2f]
    call    out_d
    call    out_nl
    popad
    ret

sec_calc:
    mov     si, offset nm_calc
    mov     eax, WD_20S
    mov     bx, offset c3_exit
    call    sec_begin
    mov     dx, 0x0128
    in      al, dx
    mov     byte ptr [c3_v128], al
    mov     byte ptr [c3_w], 1
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_s="
    mov     al, byte ptr [imr_s_save]
    call    out_x2
    PS      " p128="
    mov     al, byte ptr [c3_v128]
    call    out_x2
    call    out_nl
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x80
    out     0x0A, al
    sti
    mov     si, offset c3_cfgs
1:  lodsb
    cmp     al, 0xFF
    je      2f
    xor     bx, bx
    call    c3_row
    mov     bx, 8
    call    c3_row
    jmp     1b
2:  mov     si, offset c3_dcfgs
3:  lodsb
    cmp     al, 0xFF
    je      c3_exit
    push    si
    mov     ah, 1
    call    qs_calrow
    pop     si
    jmp     3b
c3_exit:
    call    sec_disarm
    cmp     byte ptr [c3_w], 0
    je      9f
    cli
    mov     dx, 0x0128
    mov     al, byte ptr [c3_v128]
    and     al, 0xEF
    out     dx, al
    mov     al, 0x0A
    out     0x08, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    sti
    mov     dx, 0x0A
    mov     al, byte ptr [imr_s_save]
    mov     si, offset mk_imrs
    call    rs_port8
    mov     dx, 0x0128
    in      al, dx
    mov     ah, al
    and     ah, 0xEF
    mov     al, byte ptr [c3_v128]
    and     al, 0xEF
    mov     si, offset qs_n128
    call    mk_rs8
    mov     si, offset mk_ocw3
    mov     eax, 0x0A
    call    rs_default
9:  call    sec_end
    ret

/* ================================================================ /VSYNC3 */
    .equ C4_TO, 18432                   /* 60 ms of ARTIC per wait */
c4_tve:     .asciz "VE"
c4_tvg:     .asciz "VG"
c4_tvh:     .asciz "VH"
c4_nvec:    .asciz "VEC0A"
c4_ds:      .word 0xFFFF, 0, 307, 1228, 2457, 3686, 4608, 0xFFFE   /* fall + d ticks; FFFF: in VSYNC */
c4_dms:     .byte 0xFF, 0, 1, 4, 8, 12, 15

c4_isr:
    push    ax
    push    bx
    push    dx
    push    ds
    push    cs
    pop     ds
    inc     word ptr [c4_n]
    cmp     word ptr [c4_n], 1
    jne     1f
    call    artic_lo
    mov     word ptr [c4_td], bx
1:  mov     al, 0x62                    /* specific EOI, master level 2 */
    out     0x00, al
    pop     ds
    pop     dx
    pop     bx
    pop     ax
    iret

/* c4_lvl: AL = 0x20 (high) or 0 (low): wait until 0xA0 bit 5 equals it; BX = artic_lo there;
 * CF = 1 after C4_TO ticks (counted in c4_to). Clobbers AX, DX. */
c4_lvl:
    push    cx
    mov     cl, al
    call    artic_lo
    mov     word ptr [c4_tw], bx
1:  in      al, 0xA0
    and     al, 0x20
    cmp     al, cl
    je      2f
    call    artic_lo
    sub     bx, word ptr [c4_tw]
    cmp     bx, C4_TO
    jb      1b
    inc     word ptr [c4_to]
    pop     cx
    stc
    ret
2:  call    artic_lo
    pop     cx
    clc
    ret

c4_rise:                                /* low, then high: BX = the rise */
    xor     al, al
    call    c4_lvl
    jc      1f
    mov     al, 0x20
    call    c4_lvl
1:  ret

c4_fall:                                /* high, then low: BX = the fall */
    mov     al, 0x20
    call    c4_lvl
    jc      1f
    xor     al, al
    call    c4_lvl
1:  ret

c4_until:                               /* AX = artic_lo target: spin until reached (signed 16) */
    push    bx
    push    dx
    mov     dx, ax
1:  push    dx
    call    artic_lo
    pop     dx
    mov     ax, bx
    sub     ax, dx
    js      1b
    pop     dx
    pop     bx
    ret

c4_irr2:                                /* AL = master IRR bit 2 as 0/1 */
    call    mk_irrm
    shr     al, 2
    and     al, 1
    ret

c4_mask:                                /* AL = 1: IR2 masked, 0: open */
    push    ax
    mov     ah, byte ptr [imr_m_save]
    and     ah, 0xFB
    test    al, al
    jz      1f
    or      ah, 0x04
1:  mov     al, ah
    out     0x02, al
    pop     ax
    ret

c4_arm:
    xor     al, al
    out     0x64, al
    ret

/* c4_digit: AL = 0..9 at [di], di++ */
c4_digit:
    add     al, '0'
    mov     byte ptr [di], al
    inc     di
    ret

/* c4_ve: phase VE */
c4_ve:
    call    mk_rearm
    mov     si, offset c4_tve
    mov     ax, 0x0064
    call    row_mark
    xor     bp, bp
1:  cli
    mov     al, 1
    call    c4_mask
    call    c4_fall
    call    c4_arm
    call    c4_rise
    call    c4_irr2
    mov     byte ptr [c4_sa + bp], al
    call    c4_arm
    call    c4_irr2
    mov     byte ptr [c4_sb + bp], al
    call    artic_lo
    lea     ax, [bx+7]
    call    c4_until
    call    c4_irr2
    mov     byte ptr [c4_sc + bp], al
    mov     word ptr [c4_n], 0
    xor     al, al
    call    c4_mask
    call    artic_lo
    sti
    lea     ax, [bx+307]
    call    c4_until
    mov     ax, word ptr [c4_n]
    mov     byte ptr [c4_s1 + bp], al
    call    c4_rise
    lea     ax, [bx+61]
    call    c4_until
    cli
    mov     ax, word ptr [c4_n]
    sub     al, byte ptr [c4_s1 + bp]
    mov     byte ptr [c4_s2 + bp], al
    mov     al, 1
    call    c4_mask
    sti
    inc     bp
    cmp     bp, 8
    jb      1b
    mov     si, offset c4_tve
    call    mk_x
    PS      " a="
    mov     si, offset c4_sa
    call    c4_p8
    PS      " b="
    mov     si, offset c4_sb
    call    c4_p8
    PS      " c="
    mov     si, offset c4_sc
    call    c4_p8
    PS      " n1="
    mov     si, offset c4_s1
    call    c4_p8
    PS      " n2="
    mov     si, offset c4_s2
    call    c4_p8
    jmp     c4_pto

/* c4_p8: SI = 8 bytes 0..9 (larger: 9) -> eight digits */
c4_p8:
    push    cx
    mov     cx, 8
1:  lodsb
    cmp     al, 9
    jbe     2f
    mov     al, 9
2:  add     al, '0'
    call    out_c
    loop    1b
    pop     cx
    ret

c4_pto:                                 /* " to=n" and the line end */
    PS      " to="
    movzx   eax, word ptr [c4_to]
    call    out_d
    mov     word ptr [c4_to], 0
    jmp     out_nl

/* c4_vg: phase VG */
c4_vg:
    call    mk_rearm
    mov     si, offset c4_tvg
    mov     ax, 0x0064
    call    row_mark
    xor     bp, bp
1:  cli
    mov     al, 1
    call    c4_mask
    call    c4_fall
    call    c4_arm
    call    c4_rise
    call    c4_irr2
    mov     byte ptr [c4_sa + bp], al
    xor     al, al
    call    c4_lvl
    push    bx
    call    c4_irr2
    mov     byte ptr [c4_sb + bp], al
    pop     bx
    lea     ax, [bx+2457]
    call    c4_until
    call    c4_irr2
    mov     byte ptr [c4_sc + bp], al
    call    c4_rise
    call    c4_irr2
    mov     byte ptr [c4_s1 + bp], al
    sti
    inc     bp
    cmp     bp, 8
    jb      1b
    cli
    call    c4_arm
    sti
    mov     si, offset c4_tvg
    call    mk_x
    PS      " r="
    mov     si, offset c4_sa
    call    c4_p8
    PS      " f="
    mov     si, offset c4_sb
    call    c4_p8
    PS      " h="
    mov     si, offset c4_sc
    call    c4_p8
    PS      " n="
    mov     si, offset c4_s1
    call    c4_p8
    jmp     c4_pto

/* c4_vh: phase VH, one row per delay */
c4_vh:
    xor     di, di
1:  cmp     word ptr [c4_ds + di], 0xFFFE
    je      9f
    push    di
    call    mk_rearm
    mov     si, offset c4_tvh
    mov     ax, 0x0064
    call    row_mark
    pop     di
    xor     bp, bp
2:  cli
    mov     al, 1
    call    c4_mask
    call    c4_rise
    mov     ax, word ptr [c4_ds + di]
    cmp     ax, 0xFFFF
    jne     3f
    lea     ax, [bx+31]                 /* 0.1 ms after the rise */
    jmp     4f
3:  push    ax
    call    c4_fall
    pop     ax
    add     ax, bx
4:  call    c4_until
    call    c4_irr2
    mov     byte ptr [c4_sa + bp], al
    mov     word ptr [c4_n], 0
    xor     al, al
    call    c4_mask
    call    c4_arm
    call    artic_lo
    mov     word ptr [c4_ta], bx
    sti
    call    c4_rise
    sub     bx, word ptr [c4_ta]
    mov     word ptr [c4_r1 + bp], bx
    call    c4_rise
    sub     bx, word ptr [c4_ta]
    mov     word ptr [c4_r2 + bp], bx
    lea     ax, [bx+61]
    add     ax, word ptr [c4_ta]
    call    c4_until
    cli
    mov     al, 1
    call    c4_mask
    mov     ax, 0xFFFF
    cmp     word ptr [c4_n], 0
    je      5f
    mov     ax, word ptr [c4_td]
    sub     ax, word ptr [c4_ta]
5:  mov     word ptr [c4_dl + bp], ax
    mov     ax, word ptr [c4_n]
    mov     byte ptr [c4_sb + bp], al
    sti
    add     bp, 2
    cmp     bp, 6
    jb      2b
    push    di
    mov     si, offset c4_tvh
    call    mk_x
    PS      " d="
    mov     ax, di
    shr     ax, 1
    mov     si, ax
    movsx   eax, byte ptr [c4_dms + si]
    cmp     eax, -1
    jne     6f
    PS      "-1"
    jmp     7f
6:  call    out_d
7:  PS      " pre="
    mov     al, byte ptr [c4_sa]
    call    out_x2
    mov     al, byte ptr [c4_sa+2]
    call    out_x2
    mov     al, byte ptr [c4_sa+4]
    call    out_x2
    PS      " n="
    mov     al, byte ptr [c4_sb]
    call    out_x2
    mov     al, byte ptr [c4_sb+2]
    call    out_x2
    mov     al, byte ptr [c4_sb+4]
    call    out_x2
    mov     si, offset c4_dl
    PS      " del="
    call    c4_p3
    mov     si, offset c4_r1
    PS      " r1="
    call    c4_p3
    mov     si, offset c4_r2
    PS      " r2="
    call    c4_p3
    call    c4_pto
    pop     di
    add     di, 2
    jmp     1b
9:  ret

c4_p3:                                  /* SI = words at +0, +2, +4 -> "a,b,c" */
    movzx   eax, word ptr [si]
    call    out_d
    mov     al, ','
    call    out_c
    movzx   eax, word ptr [si+2]
    call    out_d
    mov     al, ','
    call    out_c
    movzx   eax, word ptr [si+4]
    jmp     out_d

sec_vsync3:
    mov     si, offset nm_vsync3
    mov     eax, WD_10S
    mov     bx, offset c4_exit
    call    sec_begin
    mov     byte ptr [c4_hk], 0
    mov     word ptr [c4_to], 0
    push    es
    xor     ax, ax
    mov     es, ax
    cli
    mov     eax, dword ptr es:[0x28]
    mov     dword ptr [c4_vold], eax
    mov     word ptr es:[0x28], offset c4_isr
    mov     word ptr es:[0x2A], cs
    mov     byte ptr [c4_hk], 1
    mov     al, 1
    call    c4_mask
    sti
    pop     es
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_m="
    mov     al, byte ptr [imr_m_save]
    call    out_x2
    PS      " vec0a="
    mov     eax, dword ptr [c4_vold]
    call    out_x8
    PS      " irr_m="
    cli
    call    mk_irrm
    sti
    call    out_x2
    call    out_nl
    call    c4_ve
    call    c4_vg
    call    c4_vh
c4_exit:
    call    sec_disarm
    cmp     byte ptr [c4_hk], 0
    je      9f
    cli
    mov     al, 0x0A
    out     0x00, al
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr [c4_vold]
    mov     dword ptr es:[0x28], eax
    mov     edx, dword ptr es:[0x28]
    pop     es
    sti
    mov     si, offset c4_nvec
    call    mk_rsv
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
    mov     si, offset mk_ocw3
    mov     eax, 0x0A
    call    rs_default
9:  call    sec_end
    ret

/* ================================================================ /MPU3 */
c5_tswp:    .asciz "SWP"
c5_tnod:    .asciz "NOD"
c5_idle:    .word 0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30
            .word 32, 34, 36, 38, 40, 42, 44, 46, 48, 50, 52, 54, 56, 58, 60, 0xFFFF
c5_idle4:   .word 0, 10, 20, 30, 40, 60, 0xFFFF

/* c5_row: AX = idle (ms), BL = the E7 operand, SI = tag */
c5_row:
    pushad
    mov     word ptr [c5_ms], ax
    mov     byte ptr [c5_op], bl
    mov     word ptr [c5_tag], si
    call    mk_rearm
    mov     ax, QM_ST
    call    row_mark
    call    qm_drain
    mov     al, 0xFF
    call    qm_cmd
    mov     byte ptr [qm_ack], al
    call    qm_since
    mov     dword ptr [c5_ra], eax
    call    artic_read
    mov     dword ptr [c5_tr], eax
    .ifdef K15
    call    k7_reset2                   /* kit 15 /MPU4 DBL: a second reset 5 ms later */
    .endif
    call    qm_drain
    mov     al, 0xE7
    call    qm_cmd
    mov     al, byte ptr [c5_op]
    call    qm_data
    movzx   eax, word ptr [c5_ms]
    imul    eax, eax, T_1MS
    test    eax, eax
    jz      1f
    call    mk_wait
1:  mov     word ptr [qm_fdc], 0
    mov     al, 0x95
    call    qm_cmd
    mov     byte ptr [c5_a], al
    call    qm_since
    mov     dword ptr [c5_a95], eax
    mov     eax, dword ptr [qm_t]
    mov     dword ptr [qm_t95], eax
    sub     eax, dword ptr [c5_tr]
    and     eax, 0x00FFFFFF
    mov     dword ptr [c5_r95], eax
    mov     ax, word ptr [qm_fdc]
    mov     word ptr [qm_fdp], ax
    mov     dword ptr [qm_lim], T_500MS
    mov     word ptr [qm_max], 17
    call    qm_fd
    mov     word ptr [qm_fdc], 0
    mov     al, 0x94
    call    qm_cmd
    call    qm_drain
    mov     si, word ptr [c5_tag]
    call    mk_x
    PS      " op="
    mov     al, byte ptr [c5_op]
    call    out_x2
    PS      " idle="
    movzx   eax, word ptr [c5_ms]
    call    out_d
    PS      " rst="
    mov     al, byte ptr [qm_ack]
    call    out_x2
    PS      " ra="
    mov     eax, dword ptr [c5_ra]
    call    out_d
    PS      " r95="
    mov     eax, dword ptr [c5_r95]
    call    out_d
    PS      " ack95="
    mov     al, byte ptr [c5_a]
    call    out_x2
    PS      " a95="
    mov     eax, dword ptr [c5_a95]
    call    out_d
    PS      " fd_pre="
    movzx   eax, word ptr [qm_fdp]
    call    out_d
    PS      " fd_post="
    movzx   eax, word ptr [qm_fdc]
    call    out_d
    PS      " first="
    cmp     word ptr [qm_n], 0
    jne     2f
    PS      "-"
    jmp     3f
2:  mov     eax, dword ptr [qm_t1]
    sub     eax, dword ptr [qm_t95]
    and     eax, 0x00FFFFFF
    call    out_d
3:
    .ifdef K15
    call    k7_pt2
    .endif
    mov     byte ptr [qm_nd], 16
    call    qm_pfd
    popad
    ret

sec_mpu3:
    mov     si, offset nm_mpu3
    mov     eax, WD_20S
    mov     bx, offset c5_exit
    call    sec_begin
    mov     byte ptr [qm_ran], 0
    mov     byte ptr [qm_nd], 16
    mov     si, offset qm_trst
    mov     ax, QM_ST
    call    row_mark
    mov     dx, QM_ST
    in      al, dx
    mov     byte ptr [qm_st0], al
    mov     cx, 10
1:  in      al, dx
    cmp     al, 0xFF
    jne     2f
    mov     eax, T_1MS
    call    mk_wait
    loop    1b
    mov     si, offset qm_none
    call    skip_line
    jmp     c5_end
2:  mov     byte ptr [qm_ran], 1
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x40
    out     0x02, al
    sti
    mov     si, offset c5_idle
3:  lodsw
    cmp     ax, 0xFFFF
    je      4f
    push    si
    mov     bl, 0x05
    mov     si, offset c5_tswp
    call    c5_row
    pop     si
    jmp     3b
4:  mov     si, offset c5_idle4
5:  lodsw
    cmp     ax, 0xFFFF
    je      c5_exit
    push    si
    mov     bl, 0x04
    mov     si, offset c5_tnod
    call    c5_row
    pop     si
    jmp     5b
c5_exit:
    call    sec_disarm
    cmp     byte ptr [qm_ran], 0
    je      c5_end
    mov     al, 0x94
    call    qm_cmd
    call    qm_reset
    cli
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    mov     si, offset qm_nrst
    mov     eax, 0xFF
    call    rs_default
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
c5_end:
    call    sec_end
    ret

    VARS
    .p2align 2
c2_t0:      .long 0
c2_it:      .long 0
c2_ir:      .long 0
c2_if:      .long 0
c2_it0:     .long 0
c2_oc:      .space 24
c2_wr:      .space 24
c2_cnts:    .space 24
c2_h:       .space 10
c2_pp:      .space 768
c2_s:       .word 0
c2_dp:      .word 0
c2_lcnt:    .word 0
c2_m2:      .word 0
c2_m2a:     .word 0
c2_sx:      .space 3
c2_ch:      .byte 0
c2_sc:      .byte 0
c2_lc:      .byte 0
c2_rw:      .byte 0
c2_st0:     .byte 0
c2_lst:     .byte 0
c2_noc:     .byte 0
c2_nwr:     .byte 0
c2_i0:      .byte 0
c2_li:      .byte 0
c2_s2:      .byte 0
c2_s2a:     .byte 0
c2_w:       .byte 0
c2_w2:      .byte 0
    .p2align 2
c3_t0:      .long 0
c3_nr:      .long 0
c3_nf:      .long 0
c3_w2f:     .long 0
c3_e:       .space 48
c3_d:       .word 0
c3_cfg:     .byte 0
c3_l0:      .byte 0
c3_li:      .byte 0
c3_ne:      .byte 0
c3_ok:      .byte 0
c3_v128:    .byte 0
c3_w:       .byte 0
    .p2align 2
c4_vold:    .long 0
c4_n:       .word 0
c4_td:      .word 0
c4_ta:      .word 0
c4_tw:      .word 0
c4_to:      .word 0
c4_dl:      .space 6
c4_r1:      .space 6
c4_r2:      .space 6
c4_sa:      .space 8
c4_sb:      .space 8
c4_sc:      .space 8
c4_s1:      .space 8
c4_s2:      .space 8
c4_hk:      .byte 0
    .p2align 2
c5_ra:      .long 0
c5_tr:      .long 0
c5_a95:     .long 0
c5_r95:     .long 0
c5_ms:      .word 0
c5_tag:     .word 0
c5_op:      .byte 0
c5_a:       .byte 0
    ENDVARS
