/* sec_k15c.inc - XE15C.COM (l_c_tab.inc with K15): kit 15's interrupt, calendar-line and MPU rows,
 * each section its own keyword so the unattended kit runs one per boot. Press no key. Every
 * section restores what it writes and prints RESTORE lines; every wait is bounded (ARTIC deadlines,
 * the C4_TO VSYNC waits of sec_k14c.inc, iteration counts).
 *
 * /VSYNC4 (closed item vsync-irq2): /VSYNC3's frame (INT 0Ah on c4_isr, specific
 *   EOI 62). Does a 0x64 write withdraw a request latched while IR2 is masked? Per trial (8, IF =
 *   0, IR2 masked): armed at a VSYNC fall, the next rise and fall (the request rises at the end of
 *   the pulse, KIT14-XE10-VSYNC3.TXT VH), then at fall + D ticks a= (the IRR bit 2), 0x64 <- 00
 *   (rows VW), b= at once, c= 7 ticks (23 us) later, then IR2 unmasked with IF = 0 and d= the IRR,
 *   then IF = 1 for 1 ms: n1= deliveries. Rows VW200 (D = 200), VW2000 (D = 2000, 6.5 ms), VN200
 *   (no 0x64 write: the control, the request stays). `X VSYNC4 <tag> a= b= c= d= n1= to=`.
 *   References: an 8259A IRR follows its input in edge mode until the first INTA (the data sheet:
 *   the IR input must stay high until then), so a withdrawn line reads b = c = d = 0 and n1 = 0;
 *   MAME pc9801.cpp vrtc_clear_w drops IR2 (pic ir2_w(0)): b = 0; NP2kai io/gdc.c gdc_o64 only
 *   arms (vsyncint = 1): b = c = d = 1, n1 = 1.
 *
 * /IRACE6 (todo/interrupts/intr-fall-delay.md, "Kit 15": the master mask and withdraw on a line
 *   that needs no keyboard): /IRACE's engine (sec_irace.inc: counting handlers on vectors
 *   08-17, the entry classes own / late / s0f / f0f, the return-offset histograms, the timing
 *   pass) with VSYNC IR2 (INT 0Ah) as the device (ir_dev 3). An entry at 0x0A is `own` when the
 *   master ISR bit 2 is set at entry and `late` when it is not; each trial starts at a pulse end
 *   with 0x64 written, IR2 masked. 64 trials per K, K = 0 1 2 4 8 16
 *   32 64:
 *     WDV  withdraw: IR2 open, the loop `out 64h,al; K nops; loop` (2048 passes) started at a
 *          VSYNC rise, so the 0x64 write that withdraws the request follows the pulse end's rise
 *          by one loop period (MAME withdraws on the write; NP2kai does not, and then every
 *          event is `own`);
 *     CTV  the control: the same loop writing the 0x5F wait port, nothing withdrawn;
 *     MKV  the mask race: the request latched while masked (armed, the pulse end + 200 ticks),
 *          then `out 02h,FB; K nops; out 02h,FF` until the handler has taken it (irl_m).
 *   /IRACE's NIL_M row is the mask loop's control with nothing raised.
 *   The 8259A data sheet answers a request gone before the first INTA as IR7 with no ISR bit
 *   (0x0F: s0f); NP2kai (io/pic.c pic_o02) and MAME (pic8259.cpp) apply the mask at once.
 *
 * /LATEW (todo/reverification/pic-late-ack-window.md): the length of the late-acknowledge window,
 *   measured directly. IDENTIFY DEVICE to the boot CF (bank 0, device 0) with IF = 0, IR9 and
 *   the master's IR7 open; once the slave IRR bit 1 is up (BSY seen clear on 0x074C), the 0x064E
 *   status read withdraws INTRQ and the loop `K nops; sti; nop; nop; cli` runs: an entry at the
 *   own vector after the withdraw is `late`, a 0x0F / 0x17 with no ISR bit s0f / s17, and
 *   nothing is the window closed. 64 trials per K (the K list above); the timing pass gives the
 *   loop's PIT time, so the K where `late` stops bounds the window in CPU time. Kit 13's WDS
 *   rows land late entries up to nine one-byte instructions after the `in`
 *   (docs/probes/KIT13-XE10-IRACE1.TXT). The core holds the window for 63 clk_sys
 *   (pc9821_pic.sv late_n): our own model, not a reference.
 *
 * /CALC2 (closed item irq15-line-masked): IR7 masked, the slave IRR
 *   sampled. For cfg 81 and 83, two passes of sixteen offsets: 0x128 <- 80, a fall of the line,
 *   then at fall + o (o = 0, 154, .. 2310 ticks: 0 to 7.5 ms in 0.5 ms steps) the k=D pair
 *   0x128 <- cfg & 7F, cfg (as /IRQS's CALPH rows), then the next fall. `X CALC2 D cfg= off=` the
 *   ticks from the fall to the write, `w2f=` from the write to the next fall, `f2f=` the fall
 *   after it. The uPD4990A data sheet gives TP as a 50 % square wave; NP2kai and MAME model no
 *   line.
 *
 * /MPU4 (docs/dev/known-differences.md, the MIDI card): /MPU3's row (c5_row: reset, E7, idle, 0x95,
 *   the FD stream; SKIP no_card as /MPU2). SWL: idles 100 150 200 300 500 ms (E7 05), the time
 *   from the reset to 0x95 above 100 ms. DBL: idles 0 10 20 40 ms with a second reset 5 ms after
 *   the first one's ACK (t2= ticks between the two ACKs; r95= from the first ACK): is the FD
 *   grid anchored to the first or the second reset? SWP 10 and 20 again as controls.
 *   References as /MPU3: NP2kai cbus/mpu98ii.c restarts nothing at 0x95.
 */
tc_vsync4:  .asciz "W: 64, IMR_M bit 2 (as found after), IVT 0A (restored), EOI 62, OCW3 0A"
tc_irace6:  .asciz "IVT 08-17 (counting handlers, restored) IMR_M IMR_S (one line open, restored) OCW3 0B/0A EOI 6x; 0x64 (arm), 0x5F"
tc_latew:   .asciz "IVT 08-17 (counting handlers, restored) IMR_M IMR_S (restored) OCW3 0B/0A EOI 6x; 0x432=00, 0x64C=A0, 0x64E <- EC (IDENTIFY, data read and dropped), 0x64C/0x432 restored"
tc_calc2:   .asciz "W: 128 (80 81 83 01 03, as found after), IMR_S bit 7 (as found after), OCW3 0A"
tc_mpu4:    .asciz "W: E0D2 (FF 94 95 E7; reset after) E0D0 (05), IMR_M bit 6 (as found after)"
nm_vsync4:  .asciz "VSYNC4"
nm_irace6:  .asciz "IRACE6"
nm_latew:   .asciz "LATEW"
nm_calc2:   .asciz "CALC2"
nm_mpu4:    .asciz "MPU4"

/* ================================================================ /VSYNC4 */
k7_tvw2:    .asciz "VW200"
k7_tvw20:   .asciz "VW2000"
k7_tvn:     .asciz "VN200"

/* k7_vrow: SI = tag, AX = D (ticks after the pulse end), CL = 1: the 0x64 write, 0: none */
k7_vrow:
    pushad
    mov     word ptr [k7_d], ax
    mov     byte ptr [k7_vw], cl
    mov     word ptr [k7_tag], si
    call    mk_rearm
    mov     ax, 0x0064
    call    row_mark
    xor     bp, bp
1:  cli
    mov     al, 1
    call    c4_mask
    call    c4_fall
    call    c4_arm
    call    c4_rise
    call    c4_fall                     /* the pulse end: BX = its artic_lo */
    mov     ax, word ptr [k7_d]
    add     ax, bx
    call    c4_until
    call    c4_irr2
    mov     byte ptr [c4_sa + bp], al
    cmp     byte ptr [k7_vw], 0
    je      2f
    call    c4_arm
2:  call    c4_irr2
    mov     byte ptr [c4_sb + bp], al
    call    artic_lo
    lea     ax, [bx+7]
    call    c4_until
    call    c4_irr2
    mov     byte ptr [c4_sc + bp], al
    xor     al, al
    call    c4_mask                     /* unmasked, IF = 0 */
    call    c4_irr2
    mov     byte ptr [c4_s2 + bp], al
    mov     word ptr [c4_n], 0
    call    artic_lo
    sti
    lea     ax, [bx+307]
    call    c4_until
    cli
    mov     ax, word ptr [c4_n]
    mov     byte ptr [c4_s1 + bp], al
    mov     al, 1
    call    c4_mask
    call    c4_arm                      /* no request left for the next trial */
    sti
    inc     bp
    cmp     bp, 8
    jb      1b
    mov     si, word ptr [k7_tag]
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
    PS      " d="
    mov     si, offset c4_s2
    call    c4_p8
    PS      " n1="
    mov     si, offset c4_s1
    call    c4_p8
    call    c4_pto
    popad
    ret

sec_vsync4:
    mov     si, offset nm_vsync4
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
    call    out_nl
    mov     si, offset k7_tvw2
    mov     ax, 200
    mov     cl, 1
    call    k7_vrow
    mov     si, offset k7_tvw20
    mov     ax, 2000
    mov     cl, 1
    call    k7_vrow
    mov     si, offset k7_tvn
    mov     ax, 200
    mov     cl, 0
    call    k7_vrow
    jmp     c4_exit

/* ================================================================ /IRACE6, /LATEW */
    .equ K7_VSN, 2048                   /* WDV/CTV loop passes from the VSYNC rise */
    .macro IRL_V k
irl_v_\k:
1:  out     0x64, al
    .rept   \k
    nop
    .endr
    loop    1b
    ret
irl_v_\k\()_e:
irl_w_\k:
1:  out     0x5F, al
    .rept   \k
    nop
    .endr
    loop    1b
    ret
irl_w_\k\()_e:
irl_l_\k:
    .rept   \k
    nop
    .endr
    sti
    nop
    nop
    cli
    ret
irl_l_\k\()_e:
    .endm
    .irp k, 0, 1, 2, 4, 8, 16, 32, 64
    IRL_V \k
    .endr
irt_v:  .word irl_v_0, irl_v_0_e, irl_v_1, irl_v_1_e, irl_v_2, irl_v_2_e, irl_v_4, irl_v_4_e
        .word irl_v_8, irl_v_8_e, irl_v_16, irl_v_16_e, irl_v_32, irl_v_32_e, irl_v_64, irl_v_64_e
irt_w:  .word irl_w_0, irl_w_0_e, irl_w_1, irl_w_1_e, irl_w_2, irl_w_2_e, irl_w_4, irl_w_4_e
        .word irl_w_8, irl_w_8_e, irl_w_16, irl_w_16_e, irl_w_32, irl_w_32_e, irl_w_64, irl_w_64_e
irt_l:  .word irl_l_0, irl_l_0_e, irl_l_1, irl_l_1_e, irl_l_2, irl_l_2_e, irl_l_4, irl_l_4_e
        .word irl_l_8, irl_l_8_e, irl_l_16, irl_l_16_e, irl_l_32, irl_l_32_e, irl_l_64, irl_l_64_e
k7_n_wdv:   .asciz "WDV_K"
k7_n_ctv:   .asciz "CTV_K"
k7_n_mkv:   .asciz "MKV_K"
k7_n_lw:    .asciz "LW_K"
    .equ K7_NV, 64
k7_fv:
    .word   k7_n_wdv, irt_v, k7_vtrial, K7_NV
    .byte   0x0A, 3, 0, 1
    .word   k7_n_ctv, irt_w, k7_vtrial, K7_NV
    .byte   0x0A, 3, 1, 1
    .word   k7_n_mkv, irt_m, k7_vtrial, K7_NV
    .byte   0x0A, 3, 2, 1
k7_flw:
    .word   k7_n_lw, irt_l, k7_lwtrial, K7_NV
    .byte   0x11, 1, 3, 1

/* k7_vtrial: one VSYNC event against the family's loop ([ir_mode] 0 the 0x64 loop, 1 the 0x5F
 * loop, 2 the master IMR toggle). IF = 0 on entry and exit. */
k7_vtrial:
    cli
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    mov     word ptr [ir_tn], 0
    mov     byte ptr [ir_rem], 1
    call    c4_fall
    jc      8f
    call    c4_arm                      /* a pending request cleared (MAME), the next one armed */
    call    c4_irr2
    test    al, al
    jz      1f
    inc     dword ptr [ir_pre]
1:  cmp     byte ptr [ir_mode], 2
    jne     3f
    call    c4_rise
    jc      8f
    call    c4_fall
    jc      8f
    lea     ax, [bx+200]
    call    c4_until                    /* the request up, masked */
    mov     dx, 0x0002
    mov     bx, 0xFFFB
    mov     cx, 0xFFFF
    sti
    call    word ptr [ir_fn]
    cli
    mov     al, 0xFB                    /* the settle with the line open */
    out     0x02, al
    jmp     4f
3:  mov     al, 0xFB
    out     0x02, al
    call    c4_rise
    jc      8f
    mov     cx, K7_VSN
    sti
    call    word ptr [ir_fn]
4:  mov     eax, T_1MS
    call    ir_wait
    cli
    mov     al, 0xFF
    out     0x02, al
    call    c4_irr2
    test    al, al
    jz      5f
    inc     dword ptr [ir_left]
5:  cmp     byte ptr [ir_mode], 2
    jne     6f
    cmp     byte ptr [ir_rem], 0
    jne     8f
6:  inc     dword ptr [ir_ev]
    jmp     9f
8:  cli
    mov     al, 0xFF
    out     0x02, al
    inc     dword ptr [ir_to]
9:  cmp     word ptr [ir_tn], 1
    jbe     10f
    inc     dword ptr [ir_multi]
10: ret

/* k7_lwtrial: one IDENTIFY; the withdraw by the 0x064E read with IF = 0, then the K-nop loop
 * that opens IF. IF = 0 on entry and exit. */
k7_lwtrial:
    cli
    mov     al, 0xFF
    out     0x0A, al
    mov     al, 0x7F
    out     0x02, al
    call    ir_ide_sel
    jnc     1f
    inc     dword ptr [ir_to]
    ret
1:  mov     dx, 0x064E
    in      al, dx                      /* any INTRQ left is withdrawn */
    call    mk_irrs
    test    al, 0x02
    jz      2f
    inc     dword ptr [ir_pre]
2:  mov     word ptr [ir_tn], 0
    mov     byte ptr [ir_rem], 1
    mov     al, 0xFD
    out     0x0A, al
    mov     dx, 0x064E
    mov     al, 0xEC
    out     dx, al
    mov     dx, 0x074C
    mov     cx, 0xFFFF
3:  in      al, dx
    test    al, 0x80
    loopnz  3b
    mov     cx, 0x1000
4:  call    mk_irrs
    test    al, 0x02
    jnz     5f
    loop    4b
    inc     dword ptr [ir_to]
    jmp     7f
5:  mov     dx, 0x064E
    in      al, dx                      /* the withdraw */
    call    word ptr [ir_fn]            /* K nops; sti; nop; nop; cli */
    mov     eax, IR_SETTLE
    call    ir_wait
    cli
    inc     dword ptr [ir_ev]
7:  mov     dx, 0x0433
    in      al, dx
    test    al, 0x01
    jz      8f
    inc     dword ptr [ir_left]
8:  call    ir_ide_end
    mov     al, 0xFF
    out     0x0A, al
    cmp     word ptr [ir_tn], 1
    jbe     9f
    inc     dword ptr [ir_multi]
9:  ret

/* k7_irs: the /IRACE frame without the keyboard: the vectors saved, the IDE bank state read */
k7_irs:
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
    call    out_nl
    mov     byte ptr [ir_ran], 1
    ret

sec_irace6:
    mov     si, offset nm_irace6
    mov     eax, WD_20S
    mov     bx, offset ir_exit
    call    sec_begin
    call    k7_irs
    mov     bx, offset k7_fv
    call    ir_family
    mov     bx, offset k7_fv + IRF_SZ
    call    ir_family
    mov     bx, offset k7_fv + 2*IRF_SZ
    call    ir_family
    jmp     ir_exit

sec_latew:
    mov     si, offset nm_latew
    mov     eax, WD_20S
    mov     bx, offset ir_exit
    call    sec_begin
    call    k7_irs
    mov     byte ptr [ir_idew], 1
    cli
    call    ir_ide_sel
    pushf
    call    ir_ide_restore
    popf
    sti
    jnc     1f
    mov     si, offset ir_s_ide
    call    skip_line
    jmp     ir_exit
1:  mov     bx, offset k7_flw
    call    ir_family
    jmp     ir_exit

/* ================================================================ /CALC2 */
k7_tcd:     .asciz "D"
k7_kof:     .asciz "off"
k7_kw2f:    .asciz "w2f"
k7_kf2f:    .asciz "f2f"
k7_cfgs:    .byte 0x81, 0x83, 0xFF

/* k7_crow: AL = cfg -> one row of 32 trials (two passes of sixteen offsets) */
k7_crow:
    pushad
    mov     byte ptr [k7_cfg], al
    call    mk_rearm
    mov     si, offset k7_tcd
    mov     ax, 0x0128
    call    row_mark
    xor     edi, edi                    /* trial 0..31 */
1:  call    wd_check
    cli
    mov     dx, 0x0128
    mov     al, 0x80
    out     dx, al
    call    mk_irrs
    call    qs_fall
    test    eax, eax
    jz      5f
    mov     dword ptr [k7_t0], eax
    mov     cx, di
    and     cx, 15
    movzx   ecx, cx
    imul    ecx, ecx, 154
2:  mov     eax, dword ptr [k7_t0]
    call    artic_since
    cmp     eax, ecx
    jb      2b
    mov     dx, 0x0128
    mov     al, byte ptr [k7_cfg]
    and     al, 0x7F
    out     dx, al
    mov     al, byte ptr [k7_cfg]
    out     dx, al
    call    artic_read
    mov     ebx, eax
    sub     eax, dword ptr [k7_t0]
    and     eax, 0x00FFFFFF
    mov     dword ptr [k7_off + edi*4], eax
    mov     dword ptr [k7_t0], ebx
    call    qs_fall
    test    eax, eax
    jz      5f
    mov     ecx, eax
    sub     eax, dword ptr [k7_t0]
    and     eax, 0x00FFFFFF
    mov     dword ptr [k7_w2f + edi*4], eax
    call    qs_fall
    test    eax, eax
    jz      5f
    sub     eax, ecx
    and     eax, 0x00FFFFFF
    mov     dword ptr [k7_f2f + edi*4], eax
    jmp     6f
5:  mov     dword ptr [k7_w2f + edi*4], 0
    mov     dword ptr [k7_f2f + edi*4], 0
6:  sti
    inc     di
    cmp     di, 32
    jb      1b
    mov     si, offset k7_tcd
    call    mk_x
    PS      " cfg="
    mov     al, byte ptr [k7_cfg]
    call    out_x2
    mov     cx, 32
    mov     si, offset k7_kof
    mov     bx, offset k7_off
    call    mk_decs
    mov     si, offset k7_kw2f
    mov     bx, offset k7_w2f
    call    mk_decs
    mov     si, offset k7_kf2f
    mov     bx, offset k7_f2f
    call    mk_decs
    call    out_nl
    popad
    ret

sec_calc2:
    mov     si, offset nm_calc2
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
    mov     si, offset k7_cfgs
1:  lodsb
    cmp     al, 0xFF
    je      c3_exit
    call    k7_crow
    jmp     1b

/* ================================================================ /MPU4 */
k7_tswl:    .asciz "SWL"
k7_tdbl:    .asciz "DBL"
k7_tswp:    .asciz "SWP"
k7_iswl:    .word 100, 150, 200, 300, 500, 0xFFFF
k7_idbl:    .word 0, 10, 20, 40, 0xFFFF
k7_iswp:    .word 10, 20, 0xFFFF

/* k7_mlist: SI = idle list, DI = tag, CL = the second reset (k7_dbl) */
k7_mlist:
    mov     byte ptr [k7_dbl], cl
1:  lodsw
    cmp     ax, 0xFFFF
    je      2f
    push    si
    mov     bl, 0x05
    mov     si, di
    call    c5_row
    pop     si
    jmp     1b
2:  mov     byte ptr [k7_dbl], 0
    ret

/* k7_reset2: (c5_row, after the first reset's ACK) 5 ms, a second reset, t2= */
k7_reset2:
    cmp     byte ptr [k7_dbl], 0
    je      1f
    pushad
    mov     eax, 5 * T_1MS
    call    mk_wait
    call    qm_drain
    mov     al, 0xFF
    call    qm_cmd
    mov     byte ptr [k7_ack2], al
    call    artic_read
    sub     eax, dword ptr [c5_tr]
    and     eax, 0x00FFFFFF
    mov     dword ptr [k7_t2], eax
    popad
1:  ret

/* k7_pt2: (c5_row's X line) " t2= ack2=" for a DBL row */
k7_pt2:
    cmp     byte ptr [k7_dbl], 0
    je      1f
    PS      " t2="
    mov     eax, dword ptr [k7_t2]
    call    out_d
    PS      " ack2="
    mov     al, byte ptr [k7_ack2]
    call    out_x2
1:  ret

sec_mpu4:
    mov     si, offset nm_mpu4
    mov     eax, WD_20S
    mov     bx, offset c5_exit
    call    sec_begin
    mov     byte ptr [qm_ran], 0
    mov     byte ptr [qm_nd], 16
    mov     byte ptr [k7_dbl], 0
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
    mov     si, offset k7_iswl
    mov     di, offset k7_tswl
    mov     cl, 0
    call    k7_mlist
    mov     si, offset k7_idbl
    mov     di, offset k7_tdbl
    mov     cl, 1
    call    k7_mlist
    mov     si, offset k7_iswp
    mov     di, offset k7_tswp
    mov     cl, 0
    call    k7_mlist
    jmp     c5_exit

    VARS
    .p2align 2
k7_t0:      .long 0
k7_t2:      .long 0
k7_off:     .space 128
k7_w2f:     .space 128
k7_f2f:     .space 128
k7_d:       .word 0
k7_tag:     .word 0
k7_vw:       .byte 0
k7_cfg:     .byte 0
k7_dbl:     .byte 0
k7_ack2:    .byte 0
    ENDVARS
