/* sec_k17s.inc - XE17S.COM (l_k_tab.inc with K15, K16 and K17): kit 17's slave-hold rows
 * (todo/reverification/pic-late-ack-window.md "Kit 17"), each section its own keyword. Press
 * no key. /IRACE's engine (sec_irace.inc) and /LATEO's frame (sec_k16p.inc); IF = 0 except the
 * chain's `sti; nop; nop; cli` and the IR_SETTLE wait after it. Every wait is an ARTIC deadline
 * or an iteration count; no BIOS call.
 *
 * K: 0 64 128 192 256 384 512 768 1024 2048 one-byte nops (k17_kv). Each K is an entry into
 *   one straight chain of 2048 nops (no loop, no call), so a step is /LATEW's nop, 10.5 ns on
 *   the Xe10 (docs/probes/KIT13-XE10-IRACE1.TXT:27, :41: WDS K64 against K0). Two chains: the
 *   INTA chain ends `sti; nop; nop; cli; ret`, the sample chain `in al, dx; ret`.
 *   Rows are <tag><K> with K in nops; ipl= offsets count from the INTA chain's `sti` (an entry
 *   after `sti; nop` is offset 2 at every K).
 * cal (each section first): IF = 0, every IMR bit set, K17_CALN calls of each K's INTA chain
 *   timed by ARTIC: `I <SEC> cal n=256 k=<the K list> t=<ticks per K>`. The ns per nop is
 *   (t(K) - t(0)) * 3255.2 / 256 / K.
 * Trials: 64 per K. A variant with K17_TOMAX timeouts ends the section (`SKIP <SEC>
 *   reason=timeouts`).
 *
 * /LATEX  /LATEO at long K: OPNA timer A on IRQ12 (slave IR4), the trial k16_lotrial (0x27 <-
 *         30, 0x24 <- FF, 0x25 <- 03, 0x27 <- 15, slave IRR bit 4 waited 10 ms, IR4 and master
 *         IR7 opened with IF = 0, the 0x18A write of 30 withdraws, then the chain). Own when
 *         0x188 bit 0 is set at entry. LXO_K.
 * /LATEY  the same withdraw with no INTA (master IMR FF, slave EF): the sample chain then one
 *         read; hi= trials whose sample still shows the request, early= trials whose sample was
 *         down before the withdraw. LYS_K the slave IRR bit 4 (OCW3 0A), LYM_K the master IRR bit
 *         7 (the cascade), LYF_K 0x188 bit 0 (the YM2608's timer A flag).
 * /LATEP  the 86-PCM FIFO interrupt, the second source on IR4. The YM2608 kept off the line
 *         (sec_pcmk.inc qp_quiet: 0x27 <- 30, 0x29 <- 00, 0x110 <- 1F). Per trial, IF = 0, as
 *         PCMST THR (tools/xe10/snd86/scripts/pcmst.py; bit 4 set at the start write,
 *         docs/probes/LNX-XE10-SND-PCMST-decode.txt:29-36): 0xA468 <- 07 0F 07 (stop, FIFO
 *         reset), 27, 0xA46A <- 00 (threshold 128 bytes), 0xA468 <- 07, 0xA46A <- E0 (8-bit
 *         left), 127 bytes of 00 (a zero sample) to 0xA46C; IR4 still up 1 ms later skips the
 *         trial (pre=); 0xA468 <- A7 (play, interrupt enabled, rate 7) and the slave IRR bit 4
 *         waited 10 ms. The withdraw is the acknowledge, 0xA468 <- A7 again with play on (bit 4
 *         clear: tools/xe10/snd86/scripts/pcmtrk.py THR_Rr); then the chain; 0xA468 <- 07 0F 07.
 *         Own when 0xA468 bit 4 is set at entry. LPW_K (INTA), LPS_K the slave IRR bit 4, LPF_K
 *         0xA468 bit 4 (no INTA). SKIP when INT 60h is hooked or 0xA468 bit 7 (playing) is set.
 * RESTORE: /IRACE's (the vectors, IMRs, OCW3 0A, bank 0's 0x064C and 0x0432); /LATEO's OPNA
 *   defaults (0x27 <- 30, 0x110 <- 80, 1C, 0x29 <- 1F, 0xA460 as found); /LATEP: stopped, the
 *   FIFO reset, the threshold at NP2kai's reset 0x80 bytes (written 00), 0xA46A and 0xA468 as
 *   found (sec_pcmk.inc's restore).
 */
    .ifndef K16
    .error "sec_k17s.inc needs K16 (ir_hi and the 0x188 own test)"
    .endif
    .equ K17_NK,     10                 /* K values */
    .equ K17_CALN,   256                /* calls per K in the cal line */
    .equ K17_TOMAX,  8                  /* timeouts in one variant that end the section */
    .equ K17_R,      7                  /* 86-PCM rate index (4.13 kHz) */
    .equ K17_ACK,    0xA7               /* 0xA468: play, interrupt enabled, bit 4 clear, rate */

tc_latex:   .asciz "IVT 08-17 (restored) IMR_M IMR_S (restored) OCW3 0B/0A EOI 6x; A460 bit 0 (as found after), OPNA 24 25 27 29 (27=30, 29=1F after), ext 10 (80 then 1C)"
tc_latey:   .asciz "IMR_M (FF) IMR_S (EF), restored; OCW3 0A; A460 bit 0 (as found after), OPNA 24 25 27 29 (27=30, 29=1F after), ext 10 (80 then 1C)"
tc_latep:   .asciz "IVT 08-17 (restored) IMR_M IMR_S (restored) OCW3 0B/0A EOI 6x; A468 (07 0F 27 A7, as found after) A46A (00 threshold, E0 format, as found after) A46C (00 only); A460 bit 0 (as found after), OPNA 27=30 29=00 ext 10=1F (27=30, 29=1F, 10=80 1C after)"
nm_latex:   .asciz "LATEX"
nm_latey:   .asciz "LATEY"
nm_latep:   .asciz "LATEP"

k17_kv:     .word 0, 64, 128, 192, 256, 384, 512, 768, 1024, 2048

/* the chains: an entry at k17_c?_t - K runs K nops, then the tail */
k17_cw:
    .rept   2048
    nop
    .endr
k17_cw_t:
    sti
    nop
    nop
    cli
    ret
k17_cw_e:
k17_cs:
    .rept   2048
    nop
    .endr
k17_cs_t:
    in      al, dx
    ret
k17_cs_e:
irt_xw:
    .irp k, 0, 64, 128, 192, 256, 384, 512, 768, 1024, 2048
    .word   k17_cw_t - \k, k17_cw_e
    .endr
irt_xs:
    .irp k, 0, 64, 128, 192, 256, 384, 512, 768, 1024, 2048
    .word   k17_cs_t - \k, k17_cs_e
    .endr

k17_t_lxo:  .asciz "LXO_K"
k17_t_lys:  .asciz "LYS_K"
k17_t_lym:  .asciz "LYM_K"
k17_t_lyf:  .asciz "LYF_K"
k17_t_lpw:  .asciz "LPW_K"
k17_t_lps:  .asciz "LPS_K"
k17_t_lpf:  .asciz "LPF_K"
k17_s_tmo:  .asciz "timeouts"
k17_s_play: .asciz "pcm_playing"
k17_k_t:    .asciz "t"
k17_n468:   .asciz "PA468"
k17_n46a:   .asciz "PA46A_FORMAT"
k17_nthr:   .asciz "PA46A_THRESHOLD"
k17_flx:
    .word   k17_t_lxo, irt_xw, k17_otrial, 64
    .byte   0x14, 4, 3, 0
k17_fly:
    .word   k17_t_lys, irt_xs, k17_ostrial, 64
    .byte   0x14, 4, 3, 0
    .word   k17_t_lym, irt_xs, k17_ostrial, 64
    .byte   0x14, 4, 3, 0
    .word   k17_t_lyf, irt_xs, k17_ostrial, 64
    .byte   0x14, 4, 3, 0
k17_flp:
    .word   k17_t_lpw, irt_xw, k17_ptrial, 64
    .byte   0x14, 5, 3, 0
    .word   k17_t_lps, irt_xs, k17_pstrial, 64
    .byte   0x14, 5, 3, 0
    .word   k17_t_lpf, irt_xs, k17_pstrial, 64
    .byte   0x14, 5, 3, 0
/* the samples: port, mask (in the order of the descriptors above) */
k17_smo:    .word 0x0008, 0x10, 0x0000, 0x80, 0x0188, 0x01
k17_smp:    .word 0x0008, 0x10, 0xA468, 0x10

/* k17_kset (from ir_variant): SI = K index, AL = ir_ks's byte -> k17_kcur, from k17_kvt when set */
k17_kset:
    push    ax
    push    si
    movzx   ax, al
    cmp     word ptr [k17_kvt], 0
    je      1f
    shl     si, 1
    add     si, word ptr [k17_kvt]
    mov     ax, word ptr [si]
1:  mov     word ptr [k17_kcur], ax
    pop     si
    pop     ax
    ret

/* k17_fam: BX = descriptor, SI = sample pair (port, mask) or 0 -> one X row per K; CF = 1 when
 * a variant reached K17_TOMAX timeouts (the later K and families are not run) */
k17_fam:
    test    si, si
    jz      1f
    mov     ax, word ptr [si]
    mov     word ptr [k17_sport], ax
    mov     al, byte ptr [si+2]
    mov     byte ptr [k17_smask], al
1:  mov     word ptr [k17_kvt], offset k17_kv
    xor     al, al
2:  push    ax
    push    bx
    call    ir_variant
    pop     bx
    pop     ax
    cmp     dword ptr [ir_to], K17_TOMAX
    jae     3f
    inc     al
    cmp     al, K17_NK
    jb      2b
    mov     word ptr [k17_kvt], 0
    clc
    ret
3:  mov     word ptr [k17_kvt], 0
    stc
    ret

/* k17_lo: ir_lo and ir_len at the INTA chain's tail, so ipl= counts from the `sti` */
k17_lo:
    push    ax
    mov     word ptr [ir_lo], offset k17_cw_t
    mov     ax, offset k17_cw_e
    sub     ax, offset k17_cw_t
    mov     word ptr [ir_len], ax
    pop     ax
    ret

/* k17_cal: the cal line (IF = 0 while timing; the IMRs as found again before the output) */
k17_cal:
    call    mk_rearm
    cli
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    xor     di, di
1:  mov     bx, di
    shl     bx, 2
    mov     ax, word ptr [irt_xw + bx]
    mov     word ptr [k17_fn], ax
    call    artic_read
    mov     dword ptr [k17_t0], eax
    mov     cx, K17_CALN
2:  call    word ptr [k17_fn]
    loop    2b
    mov     eax, dword ptr [k17_t0]
    call    artic_since
    mov     bx, di
    shl     bx, 2
    mov     dword ptr [k17_ct + bx], eax
    inc     di
    cmp     di, K17_NK
    jb      1b
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    sti
    mov     si, offset k_I
    call    info_start
    PS      "cal n=256 k=0,64,128,192,256,384,512,768,1024,2048"
    mov     si, offset k17_k_t
    mov     bx, offset k17_ct
    mov     cx, K17_NK
    call    mk_decs
    jmp     out_nl

/* k17_irq4: the slave IRR bit 4 within 10 ms of ARTIC; CF = 1 on a timeout. EAX is changed. */
k17_irq4:
    call    artic_read
    mov     dword ptr [k17_ta], eax
1:  call    mk_irrs
    test    al, 0x10
    jnz     2f
    mov     eax, dword ptr [k17_ta]
    call    artic_since
    cmp     eax, T_10MS
    jb      1b
    stc
    ret
2:  clc
    ret

/* k17_otrial: /LATEO's trial (k16_lotrial) on the long-K chain */
k17_otrial:
    call    k17_lo
    jmp     k16_lotrial

/* k17_ostrial: OPNA timer A's request withdrawn by the flag reset with no INTA, then the sample
 * chain and one read of [k17_sport] & [k17_smask] */
k17_ostrial:
    cmp     dword ptr [ir_to], K17_TOMAX
    jae     9f
    cli
    mov     al, 0xFF
    out     0x02, al
    mov     al, 0xEF                    /* IR4 open at the slave: its INT reaches master IR7 */
    out     0x0A, al
    mov     dx, 0x0188
    mov     ax, 0x3027
    call    mk_oput
    call    mk_irrs
    test    al, 0x10
    jz      1f
    inc     dword ptr [ir_pre]
1:  mov     dx, 0x0188
    mov     ax, 0xFF24
    call    mk_oput
    mov     ax, 0x0325
    call    mk_oput
    mov     ax, 0x1527
    call    mk_oput
    call    k17_irq4
    jnc     3f
    inc     dword ptr [ir_to]
    jmp     7f
3:  mov     word ptr [ir_tn], 0
    call    mk_owait
    mov     dx, 0x0188
    mov     al, 0x27
    out     dx, al
    call    mk_owait
    call    mk_irrm                     /* OCW3 0A at the master (the slave's: mk_irrs) */
    mov     dx, word ptr [k17_sport]
    in      al, dx
    test    al, byte ptr [k17_smask]
    jnz     4f
    inc     dword ptr [ir_early]
4:  mov     bx, word ptr [k17_sport]
    mov     dx, 0x018A
    mov     al, 0x30
    out     dx, al                      /* the withdraw: the flags reset */
    mov     dx, bx
    call    word ptr [ir_fn]            /* K nops; in al, dx */
    test    al, byte ptr [k17_smask]
    jz      5f
    inc     dword ptr [ir_hi]
5:  inc     dword ptr [ir_ev]
7:  mov     al, 0xFF
    out     0x0A, al
    mov     dx, 0x0188
    mov     ax, 0x3027
    call    mk_oput
    call    mk_irrs
    test    al, 0x10
    jz      9f
    inc     dword ptr [ir_left]
9:  ret

/* k17_o68: AL -> 0xA468 */
k17_o68:
    push    dx
    mov     dx, 0xA468
    out     dx, al
    pop     dx
    ret
/* k17_o6a: AL -> 0xA46A */
k17_o6a:
    push    dx
    mov     dx, 0xA46A
    out     dx, al
    pop     dx
    ret

/* k17_pstop: 0xA468 <- 07 0F 07 (stop, the FIFO reset; snd86lib.py pcm_stop) */
k17_pstop:
    mov     al, K17_R
    call    k17_o68
    or      al, 0x08
    call    k17_o68
    and     al, 0x07
    jmp     k17_o68

/* k17_praise: IF = 0, IR4 masked. PCMST THR's start (the header); CF = 1 with [k17_pv] = 1 when
 * IR4 was already up (nothing started), with [k17_pv] = 0 when IR4 did not rise in 10 ms. */
k17_praise:
    push    cx
    push    dx
    call    k17_pstop
    mov     al, 0x20 | K17_R
    call    k17_o68
    xor     al, al
    call    k17_o6a                     /* threshold 0: 128 bytes */
    mov     al, K17_R
    call    k17_o68
    mov     al, 0xE0
    call    k17_o6a                     /* 8-bit, left */
    mov     dx, 0xA46C
    mov     cx, 127
    xor     al, al
1:  out     dx, al
    loop    1b
    mov     byte ptr [k17_pv], 1
    call    artic_read                  /* IR4 down within 1 ms, else pre= */
    mov     dword ptr [k17_ta], eax
2:  call    mk_irrs
    test    al, 0x10
    jz      3f
    mov     eax, dword ptr [k17_ta]
    call    artic_since
    cmp     eax, T_1MS
    jb      2b
    jmp     8f
3:  mov     byte ptr [k17_pv], 0
    mov     al, 0xA0 | K17_R            /* play, interrupt enabled */
    call    k17_o68
    call    k17_irq4
    jmp     9f
8:  stc
9:  pop     dx
    pop     cx
    ret

/* k17_pfail: after k17_praise's CF: pre= or to= counted */
k17_pfail:
    cmp     byte ptr [k17_pv], 0
    je      1f
    inc     dword ptr [ir_pre]
    ret
1:  inc     dword ptr [ir_to]
    ret

/* k17_ptrial: the 86-PCM request withdrawn by the acknowledge, then the INTA chain */
k17_ptrial:
    call    k17_lo
    cmp     dword ptr [ir_to], K17_TOMAX
    jae     9f
    cli
    mov     al, 0xFF
    out     0x0A, al
    mov     al, 0x7F
    out     0x02, al
    call    k17_praise
    jnc     3f
    call    k17_pfail
    jmp     7f
3:  mov     word ptr [ir_tn], 0
    mov     byte ptr [ir_rem], 1
    mov     al, 0xEF
    out     0x0A, al
    mov     dx, 0xA468
    mov     al, K17_ACK
    out     dx, al                      /* the withdraw: the acknowledge */
    call    word ptr [ir_fn]            /* K nops; sti; nop; nop; cli */
    mov     eax, IR_SETTLE
    call    ir_wait
    cli
    inc     dword ptr [ir_ev]
7:  mov     al, 0xFF
    out     0x0A, al
    call    k17_pstop
    call    mk_irrs
    test    al, 0x10
    jz      8f
    inc     dword ptr [ir_left]
8:  cmp     word ptr [ir_tn], 1
    jbe     9f
    inc     dword ptr [ir_multi]
9:  ret

/* k17_pstrial: the same withdraw with no INTA, then the sample chain and one read */
k17_pstrial:
    cmp     dword ptr [ir_to], K17_TOMAX
    jae     9f
    cli
    mov     al, 0xFF
    out     0x02, al
    out     0x0A, al
    call    k17_praise
    jnc     3f
    call    k17_pfail
    jmp     7f
3:  mov     word ptr [ir_tn], 0
    mov     al, 0xEF                    /* IR4 open at the slave: its INT reaches master IR7 */
    out     0x0A, al
    call    mk_irrm
    call    mk_irrs
    mov     dx, word ptr [k17_sport]
    in      al, dx
    test    al, byte ptr [k17_smask]
    jnz     4f
    inc     dword ptr [ir_early]
4:  mov     bx, word ptr [k17_sport]
    mov     dx, 0xA468
    mov     al, K17_ACK
    out     dx, al                      /* the withdraw: the acknowledge */
    mov     dx, bx
    call    word ptr [ir_fn]            /* K nops; in al, dx */
    test    al, byte ptr [k17_smask]
    jz      5f
    inc     dword ptr [ir_hi]
5:  inc     dword ptr [ir_ev]
7:  mov     al, 0xFF
    out     0x0A, al
    call    k17_pstop
    call    mk_irrs
    test    al, 0x10
    jz      9f
    inc     dword ptr [ir_left]
9:  ret

/* k17_oopen: IF = 0. 0xA460 bit 0 opened (as found kept in k16_a460), then AX pairs from BX to
 * 0x188 / 0x18C (port, data|reg), ending at port 0 */
k17_oopen:
    mov     dx, 0xA460
    in      al, dx
    mov     byte ptr [k16_a460], al
    mov     byte ptr [k16_ow], 1
    or      al, 0x01
    out     dx, al
1:  mov     dx, word ptr [bx]
    test    dx, dx
    jz      2f
    mov     ax, word ptr [bx+2]
    call    mk_oput
    add     bx, 4
    jmp     1b
2:  ret
/* /LATEO's setup (sec_k16p.inc sec_lateo); qp_quiet's (sec_pcmk.inc) */
k17_olo:    .word 0x188, 0x3027, 0x188, 0x0129, 0x18C, 0x8010, 0x18C, 0x1C10, 0
k17_oqp:    .word 0x188, 0x3027, 0x188, 0x0029, 0x18C, 0x1F10, 0

/* k17_obegin: SI = name, BX = OPNA list -> CF = skipped (SKIP printed). The frame as /LATEO. */
k17_obegin:
    mov     word ptr [k17_ol], bx
    mov     byte ptr [k17_pw], 0
    mov     bx, offset k17_oexit
    call    k16_lbegin
    pushf
    add     word ptr [wd_sp], 2         /* the unwind point is this routine's caller's frame */
    popf
    jc      8f
    mov     byte ptr [ir_idew], 0       /* the IDE is not used here */
    mov     bx, word ptr [k17_ol]
    call    mk_drv60
    jnc     1f
    mov     si, offset k16_s_drv
    call    skip_line
    stc
    ret
1:  cli
    call    k17_oopen
    sti
    clc
8:  ret

sec_latex:
    mov     si, offset nm_latex
    mov     bx, offset k17_olo
    call    k17_obegin
    jc      k17_oexit
    call    k17_cal
    mov     bx, offset k17_flx
    xor     si, si
    call    k17_fam
    jmp     k17_xend

sec_latey:
    mov     si, offset nm_latey
    mov     bx, offset k17_olo
    call    k17_obegin
    jc      k17_oexit
    call    k17_cal
    mov     bx, offset k17_fly
    mov     si, offset k17_smo
    call    k17_fam
    jc      k17_xend
    mov     bx, offset k17_fly + IRF_SZ
    mov     si, offset k17_smo + 4
    call    k17_fam
    jc      k17_xend
    mov     bx, offset k17_fly + 2*IRF_SZ
    mov     si, offset k17_smo + 8
    call    k17_fam
    jmp     k17_xend

sec_latep:
    mov     si, offset nm_latep
    mov     bx, offset k17_oqp
    call    k17_obegin
    jc      k17_oexit
    mov     dx, 0xA468
    in      al, dx
    mov     byte ptr [k17_v68], al
    test    al, 0x80
    jz      1f
    mov     si, offset k17_s_play
    call    skip_line
    jmp     k17_oexit
1:  mov     dx, 0xA46A
    in      al, dx
    mov     byte ptr [k17_v6a], al
    mov     byte ptr [k17_pw], 1
    call    k17_cal
    mov     bx, offset k17_flp
    xor     si, si
    call    k17_fam
    jc      k17_xend
    mov     bx, offset k17_flp + IRF_SZ
    mov     si, offset k17_smp
    call    k17_fam
    jc      k17_xend
    mov     bx, offset k17_flp + 2*IRF_SZ
    mov     si, offset k17_smp + 4
    call    k17_fam
k17_xend:
    jnc     k17_oexit
    mov     si, offset k17_s_tmo
    call    skip_line
k17_oexit:
    call    sec_disarm
    cmp     byte ptr [k17_pw], 0
    je      1f
    cli                                 /* sec_pcmk.inc qp_exit's order */
    mov     al, byte ptr [k17_v68]
    and     al, 0x07
    or      al, 0x20
    call    k17_o68
    or      al, 0x08
    call    k17_o68
    and     al, 0x27
    call    k17_o68
    xor     al, al
    call    k17_o6a                     /* the threshold: NP2kai's reset 0x80 bytes */
    mov     al, byte ptr [k17_v68]
    and     al, 0x07
    call    k17_o68
    or      al, 0x08
    call    k17_o68
    and     al, 0x07
    call    k17_o68
    mov     al, byte ptr [k17_v6a]
    call    k17_o6a
    mov     al, byte ptr [k17_v68]
    and     al, 0x6F
    call    k17_o68
    mov     byte ptr [k17_pw], 0
    sti
    mov     si, offset k17_nthr
    xor     eax, eax
    call    rs_default
    mov     dx, 0xA46A
    mov     al, byte ptr [k17_v6a]
    mov     si, offset k17_n46a
    call    rs_port8
    mov     dx, 0xA468
    in      al, dx
    mov     ah, al
    and     ah, 0xEF
    mov     al, byte ptr [k17_v68]
    and     al, 0x6F
    mov     si, offset k17_n468
    call    mk_rs8
1:  cmp     byte ptr [k16_ow], 0
    je      2f
    cli                                 /* sec_k16p.inc k16_oexit's defaults */
    mov     dx, 0x0188
    mov     ax, 0x3027
    call    mk_oput
    mov     dx, 0x018C
    mov     ax, 0x8010
    call    mk_oput
    mov     ax, 0x1C10
    call    mk_oput
    mov     dx, 0x0188
    mov     ax, 0x1F29
    call    mk_oput
    mov     dx, 0xA460
    mov     al, byte ptr [k16_a460]
    out     dx, al
    mov     byte ptr [k16_ow], 0
    sti
    mov     si, offset k16_nopn
    mov     eax, 0x30
    call    rs_default
    mov     dx, 0xA460
    mov     al, byte ptr [k16_a460]
    mov     si, offset k16_na460
    call    rs_port8
2:  mov     word ptr [k17_kvt], 0
    jmp     k16_irx

    VARS
    .p2align 2
k17_t0:     .long 0
k17_ta:     .long 0
k17_ct:     .space 4*K17_NK
k17_kvt:    .word 0
k17_kcur:   .word 0
k17_fn:     .word 0
k17_sport:  .word 0
k17_ol:     .word 0
k17_smask:  .byte 0
k17_pv:     .byte 0
k17_pw:     .byte 0
k17_v68:    .byte 0
k17_v6a:    .byte 0
    ENDVARS
