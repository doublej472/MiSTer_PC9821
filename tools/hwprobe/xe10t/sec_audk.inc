/* sec_audk.inc - XE10A.COM: the recorded-audio sections of the unattended Xe10 kit (K9.2, K9.10,
 * K9.13, K9.14) and the step markers. The board's LINE OUT is recorded for the whole session;
 * tools/hwprobe/xe10t/xauto_audio.py finds the markers in that one recording, cuts it per step
 * and measures each segment against the times this capture prints.
 *
 *   XE10A /MARK=nn  /PCMFMT | /ADPB | /ENVF /ENVS | /BEEP     a step bracketed by its markers
 *   XE10A /MARKB=nn   XE10A /MARKE=nn                           a marker alone (around another probe)
 *
 * THE MARKER (MARKB, MARKE). Two FM channels (1 and 2, ALG 7, slot 1 only, a pure sine each) play
 * one tone of a low group and one of a high group together, 120 ms on, 40 ms off: a symbol is the
 * low tone's index * 4 + the high tone's (16 symbols). A message is six symbols, A 5 K D1 D0 C
 * (K = B begin, E end; D1 D0 the decimal id 0-99; C = (K + 3 D1 + 7 D0 + 5) mod 16), then one
 * silent symbol period and the second copy, which starts 5 A: 0.3 s of silence, 2.08 s of tones,
 * 0.5 s of silence. The tones
 * (Hz) and their F-NUM/BLOCK are sec_audkt.inc's mk_tone (f = fnum * 2^block * (7987200/144) /
 * 2^21, the YM2608's phase step as tools/hwprobe/sndtest/sndtest.s derives it).
 * Row: `X MARKB MARK t= id=nn kind=B sym= on= code=` (t: the first key-on).
 *
 * TIME. Every t= is ARTIC ticks (307200 Hz) from this run's first audio section start, folded to
 * 32 bits at every read; on=/off=/end= are ticks from the row's own t=.
 *
 * PCMFMT (K9.2). For every 0xA46A value 0x00-0x7F (0xA468 bit 5 clear, rate index 0): 0xA468 <- 00
 * 08 00, 0xA46A <- v and read back, 0xA466 <- A0, a byte pattern written through 0xA46C (bit 7 of
 * 0xA466 read before EVERY byte, so no byte is written at full), prefill, play 0.5 s, stop. The
 * pattern is 64 frames of 16-bit stereo, high byte first: L = the 256-entry sine at stride 4
 * (689.06 Hz at 44100 Hz) >> 2, R = stride 8 (1378.1 Hz) >> 2. Then two 1.0 s 8-bit segments
 * (0xA46A <- 60, 0xA466 <- A4): SG7F, bytes 7F x32 / 80 x32 (a 689 Hz square if the DAC is signed),
 * and SGFF, FF x32 / 00 x32 (one if it is unsigned).
 * Rows: `X PCMFMT Fvv t= on= off= rb= wr= full= empty=` (rb: the 0xA46A read-back; wr: bytes).
 *
 * ADPB (K9.10). The CPU-fed ADPCM-B (0xA460 bit 0 opened; extension bank 0x18C/0x18E): set-up as
 * tools/hwprobe/adpcmb2/adpcmb2.s (delta-N 0x4000, level FF, START with MEMORY DATA clear), then
 * the RESET-AFTER feed, which played the tone clean on the Xe10 (docs/probes/ADPCMB2-steps-XE10.txt:
 * wait BRDY, the byte to 0x108, 0x110 <- 80), interrupts off while it feeds, of an 866.67 Hz
 * stream (sec_audkt.inc ab_data: a lead-in, then a 40-byte cycle). Then the feed STOPS with START
 * set and 0x18C is read every 50 ms for 1 s; then 0x100 <- 01, 00. Cases: S0 the stream as is,
 * S1 a last byte 08, S2 a last byte 3B, S3 starved 0.6 s and fed again 0.6 s.
 * Rows: `X ADPB Sn t= fe= st= n= tmo= rd=` (fe: the feed's end, st: the stop; tmo: BRDY waits that
 * gave up after 177 ticks; rd: the twenty 0x18C reads) and for S3 `rs= re=`.
 *
 * ENVF, ENVS (K9.13). Scripted segments (ev_* tables below), each from silence: FM channel 1
 * (ALG 7, slot 1 only, 440.1 Hz unless named) at fixed AR/DR/SR/SL/RR, key scaling at two
 * blocks, the LFO 0-7 on AM (AMS 3) and two on PM (PMS 7); the SSG envelope shapes 0-F at
 * EP 0800 and 8-F at EP 0180 on channel A (TP 125), the noise at four periods, each drum alone
 * (0x11 <- 3F, its level 1F, L+R), and the dense clip (FM TL 0, SSG 15, all six drums, the -86
 * PCM 689 Hz full scale at A0, 1 s). Those rows run with 0xA460 bit 0 as found (clear on the
 * Xe10), and while it is clear the Xe10 drops the base-bank writes to 0x10-0x1F, 0x22 and
 * 0xB4-0xB7 (docs/probes/RHYEN-XE10.TXT c_key, e_cw; docs/probes/ADPCMB-XE10.TXT l_store).
 * The O*, G*, H*, L* rows and ODENSE set 0xA460 bit 0 first (OPOPEN; the next segment starts
 * with it as found again):
 *   OAM0-OAM7 AMS 3 at LFO 0-7, OPM3 OPM7 PMS 7, OAS1 OAS2 AMS 1 and 2, OPS3 PMS 3, OAMN AMS 3
 *   with the operator's AM-ON (0x60 bit 7) clear, OAMK the LFO switched on 500 ms after key-on
 *   (m2 = that write); 0x22 and 0xB4 written 10 ms before key-on, slot 1 audible.
 *   G<drum><n> (n = 1-3) each drum alone: 0x11 <- 00 and its level <- 80 (L only, level 0),
 *   20 ms apart, then 0x11 <- 3F (m2), 20 ms, its level <- DF (m3), 60 ms, key-on, 900 ms,
 *   dump. H<drum> the same preset, then 0x11, the level and the key back to back (m2, m3 the
 *   first two writes). LBD17 LBD0F the G bass drum at level 17 and 0F, LBDT37 at total level
 *   37. CBD the G bass drum with 0xA460 as found. ODENSE the dense clip with the drums'
 *   writes 10 ms apart.
 * Rows: `X ENVF <tag> t= on= off= end= [m2= m3=] a460=` (on/off: the key-on and key-off;
 * 4294967295: none; m2/m3 marks where a segment sets them; a460: 0xA460 read at its end).
 *
 * BEEP (K9.14). An FM reference (BREF), then the Q row: the beeper on for 0.7 s at PIT channel
 * 1's 2 kHz count through 0x37 <- 06 and off through 0x37 <- 07 directly (the writes NP2kai
 * bios/bios18.c makes for INT 18h AH=17h/18h), 0x871E as found. Then for bank A (0x8F1F = 80)
 * and bank B (0x8F1F = C0) each low nibble 0-F of 0x871E (bits 7:4 kept as found): the write,
 * its read-back, the beeper on for 0.7 s, off, the as-found byte written back and read. Bits
 * 3:2 are the volume in NP2kai io/dipsw.c (`set = (value >> 2) & 0x03`). These rows switch the
 * beeper through the BIOS (INT 18h AH=17h on, 18h off). Then PIT channel 1 (0x3FDF <- 76,
 * 0x3FDB) divisors 0100-FFFF at the as-found volume, 0.7 s each, and the reference again. Every
 * row reads system port C (0x35; bit 3 the buzzer, 0 = on: NP2kai sound/beepc.c
 * `buz = (sysport.c & 8)?0:1`) after the on and after the off, so a row whose beeper never
 * sounded shows it.
 * Rows: `X BEEP Q|Av|Bv t= on= off= c35on= c35off= [wr= rb= back=]`,
 * `X BEEP Pdddd t= on= off= c35on= c35off= div=`.
 *
 * SAFETY. No disk access but the capture; no prompt, no key. IRQ 12 is masked in the slave IMR
 * for every section and put back from its read-back. Every source is silenced between segments
 * and at the end. Put back: the slave IMR, 0xA460, 0xA468, 0xA46A, SSG register 7 (read-back
 * proven), 0x871E in both banks (read back); to documented values: 0xA466 selects 000 and 101 to
 * attenuation 0 (the as-found select 000 on the Xe10, docs/probes/PCMVOL-steps-XE10.txt), 0x8F1F
 * to 80 (the firmware's resting value, tools/hwprobe/xe10cfg/xe10cfg.s), PIT channel 1 mode 3 at
 * 998 or 1229 (NP2kai io/pit.c `beepcnt = (pccore.cpumode & CPUMODE_8MHZ)?998:1229`), every
 * OPNA register written to its reset value (TL 7F, 0xB4/0xB5 C0, rhythm dumped, 0x110 80 then
 * 1C, the ADPCM-B reset). The watchdog is re-armed at each segment start (WD_10S a segment).
 */
    .equ AU_ST,     0xA466
    .equ AU_CTL,    0xA468
    .equ AU_DAC,    0xA46A
    .equ AU_DATA,   0xA46C
    .equ AU_ID,     0xA460
    .equ AU_GAP,    76800               /* 250 ms between segments */
    .equ AU_PRE,    8192
    .equ MK_SYM,    49152               /* 160 ms */
    .equ MK_ON,     36864               /* 120 ms */
    .equ MK_LEAD,   92160               /* 300 ms */
    .equ MK_TAIL,   153600              /* 500 ms */
    .equ MK_TL,     0x04
    .equ PF_SEG,    153600              /* 500 ms */
    .equ PF_SG,     307200
    .equ PF_GAP,    30720               /* 100 ms */
    .equ AB_TMO,    177
    .equ AB_FEED,   307200
    .equ AB_RD,     15360               /* 50 ms */
    .equ AB_HALF,   184320              /* 600 ms */
    .equ BP_ON,     215040              /* 700 ms */
    .equ BP_GAP,    92160
    .equ BP_NDIV,   10
    .equ OP_END,    0
    .equ OP_W,      1
    .equ OP_AT,     2
    .equ OP_MK,     3
    .equ OP_SUB,    4
    .equ OP_PCM,    5
    .equ OP_OPEN,   6

/* the script ops, four bytes each; AT/PCM take ms from the segment start */
    .macro OPW r, v
    .byte OP_W, \r, \v, 0
    .endm
    .macro OPAT ms
    .byte OP_AT, ((\ms) & 0xFF), (((\ms) >> 8) & 0xFF), 0
    .endm
    .macro OPMK k
    .byte OP_MK, \k, 0, 0
    .endm
    .macro OPSUB s
    .byte OP_SUB
    .word \s
    .byte 0
    .endm
    .macro OPPCM ms
    .byte OP_PCM, ((\ms) & 0xFF), (((\ms) >> 8) & 0xFF), 0
    .endm
    .macro OPEND
    .byte OP_END, 0, 0, 0
    .endm
/* 0xA460 <- as found | 1 (the 86 board's OPNA extension open) */
    .macro OPOPEN
    .byte OP_OPEN, 0, 0, 0
    .endm
/* FM channel 1 slot 1: KS/AR, DR, SR, SL/RR, TL; F-NUM 1040 at block b */
    .macro FMSLOT ksar, dr, sr, slrr, tl, blk=4
    OPSUB ev_fmbase
    OPW 0x50, \ksar
    OPW 0x60, \dr
    OPW 0x70, \sr
    OPW 0x80, \slrr
    OPW 0x40, \tl
    OPW 0xA4, ((\blk) << 3) | 4
    OPW 0xA0, 0x10
    .endm
    .macro KON
    OPW 0x28, 0xF0
    OPMK 0
    .endm
    .macro KOFF
    OPW 0x28, 0x00
    OPMK 1
    .endm
    .macro EVSEG tag, scr
    .word \scr
    .word 901f
    .pushsection .text, 1
901: .asciz "\tag"
    .popsection
    .endm

nm_markb:   .asciz "MARKB"
nm_marke:   .asciz "MARKE"
nm_mark:    .asciz "MARK"
nm_pcmfmt:  .asciz "PCMFMT"
nm_adpb:    .asciz "ADPB"
nm_envf:    .asciz "ENVF"
nm_envs:    .asciz "ENVS"
nm_beep:    .asciz "BEEP"
tc_mark:    .asciz "OPNA 0x188/0x18A FM ch1-2 (key-on 120 ms per symbol); 0xA466 <- 00 A0; IMR_S bit 4"
tc_pcmfmt:  .asciz "0xA466 0xA468 0xA46A (00-7F, 60) 0xA46C; OPNA silenced; IMR_S bit 4"
tc_adpb:    .asciz "0xA460 bit 0; OPNA ext 0x100-0x10D 0x110 (CPU-fed ADPCM-B, cli <= 1 s a feed); IMR_S bit 4"
tc_env:     .asciz "0xA460 bit 0; OPNA 0x188/0x18A FM ch1, SSG A, rhythm; OPNA ext reset at the close; -86 PCM (dense clip); IMR_S bit 4"
tc_beep:    .asciz "0x8F1F 80/C0, 0x871E low nibble (restored), INT 18h AH=17h/18h, PIT ch1 0x3FDB/0x3FDF; FM ch1"
au_s_absent: .asciz "absent"
au_s_dead:  .asciz "artic_dead"
au_s_time:  .asciz "artic_stuck"
au_n_imrs:  .asciz "IMR_S"
au_n_a460:  .asciz "PA460"
au_n_a468:  .asciz "PA468"
au_n_a46a:  .asciz "PA46A"
au_n_opna:  .asciz "OPNA_REGS"
au_n_a466:  .asciz "PA466_SEL0_SEL5"
bp_n_871a:  .asciz "P871E_A"
bp_n_871b:  .asciz "P871E_B"
bp_n_8f1f:  .asciz "P8F1F"
bp_n_pit1:  .asciz "PIT1"

/* ======================================================================== value keys */
v_mark:
    call    pa_num
    call    mk_setid
    or      dword ptr [sel_mask], 0x00000104
    ret
v_markb:
    call    pa_num
    call    mk_setid
    or      dword ptr [sel_mask], 0x00000004
    ret
v_marke:
    call    pa_num
    call    mk_setid
    or      dword ptr [sel_mask], 0x00000100
    ret
mk_setid:
    cmp     ax, 99
    jbe     1f
    mov     byte ptr [bad_arg], 1
    mov     ax, 99
1:  mov     byte ptr [mk_id], al
    ret

/* ======================================================================== time */
/* au_init: the run's time origin, once */
au_init:
    cmp     byte ptr [au_ton], 0
    jne     1f
    push    eax
    call    artic_read
    mov     dword ptr [au_last], eax
    mov     dword ptr [au_acc], 0
    mov     byte ptr [au_ton], 1
    pop     eax
1:  ret

/* au_now: EAX = ticks since the origin */
au_now:
    push    ebx
    call    artic_read
    mov     ebx, eax
    sub     eax, dword ptr [au_last]
    and     eax, 0x00FFFFFF
    add     dword ptr [au_acc], eax
    mov     dword ptr [au_last], ebx
    mov     eax, dword ptr [au_acc]
    pop     ebx
    ret

/* au_until: wait until au time EAX (watchdog checked; 2^22 polls at most) */
au_until:
    push    ebx
    push    ecx
    mov     ebx, eax
    mov     ecx, 0x00400000
1:  call    wd_check
    call    au_now
    cmp     eax, ebx
    jae     2f
    dec     ecx
    jnz     1b
    mov     byte ptr [au_stuck], 1
2:  pop     ecx
    pop     ebx
    ret

/* au_kick: the watchdog's budget starts again */
au_kick:
    push    eax
    call    artic_read
    mov     dword ptr [wd_t0], eax
    pop     eax
    ret

/* ======================================================================== the OPNA */
au_busy:
    push    ax
    push    cx
    push    dx
    mov     dx, 0x188
    mov     cx, 0x2000
1:  in      al, dx
    test    al, 0x80
    jz      2f
    loop    1b
2:  pop     dx
    pop     cx
    pop     ax
    ret

/* au_put: AL = base-bank register, AH = data. Register 7 keeps the as-found bits 7:6. */
au_put:
    push    ax
    push    dx
    cmp     al, 0x07
    jne     1f
    push    bx
    mov     bl, byte ptr [au_r7]
    and     bl, 0xC0
    and     ah, 0x3F
    or      ah, bl
    pop     bx
1:  mov     dx, 0x188
2:  call    au_busy
    out     dx, al
    call    au_busy
    add     dx, 2
    mov     al, ah
    out     dx, al
    call    au_busy
    pop     dx
    pop     ax
    ret
/* au_putx: the extension bank (0x18C/0x18E) */
au_putx:
    push    ax
    push    dx
    mov     dx, 0x18C
    jmp     2b

/* au_get: AL = base-bank register -> AL = 0x18A */
au_get:
    push    dx
    mov     dx, 0x188
    call    au_busy
    out     dx, al
    call    au_busy
    add     dx, 2
    in      al, dx
    pop     dx
    ret

/* au_list: SI = (data << 8 | register) words, FFFF ends */
au_list:
    push    ax
    push    si
1:  lodsw
    cmp     ax, 0xFFFF
    je      2f
    call    au_put
    jmp     1b
2:  pop     si
    pop     ax
    ret
au_listx:
    push    ax
    push    si
1:  lodsw
    cmp     ax, 0xFFFF
    je      2f
    call    au_putx
    jmp     1b
2:  pop     si
    pop     ax
    ret

/* au_pcmstop: 0xA468 <- 00 08 00 */
au_pcmstop:
    push    ax
    push    dx
    mov     dx, AU_CTL
    xor     al, al
    out     dx, al
    mov     al, 0x08
    out     dx, al
    xor     al, al
    out     dx, al
    pop     dx
    pop     ax
    ret

/* au_off: every source silent */
au_off:
    push    si
    call    au_pcmstop
    mov     si, offset au_offl
    call    au_list
    pop     si
    ret
au_offl:    .word 0x0028, 0x0128, 0x0228, 0x7F40, 0x7F44, 0x7F48, 0x7F4C, 0x7F41, 0x7F45, 0x7F49
            .word 0x7F4D, 0x3F07, 0x0008, 0x0009, 0x000A, 0xBF10, 0x0022, 0x3027, 0xFFFF

/* au_rsopna: the FM registers of channels 1-2, the rhythm, 0x22 and 0x27 to their reset values
 * (TL 7F, 0xB4/0xB5 C0; 0x18-0x1D DF: ymfm adpcm_a_registers::reset "initialize the pans to on
 * by default, and max instrument volume" `= 0xdf`) */
au_rsopna:
    push    ax
    push    bx
    push    si
    call    au_off
    mov     bl, 0x30
1:  xor     si, si
2:  mov     al, bl
    add     al, byte ptr [au_offs + si]
    mov     ah, 0
    cmp     bl, 0x40
    jne     3f
    mov     ah, 0x7F
3:  call    au_put
    inc     si
    cmp     si, 8
    jb      2b
    add     bl, 0x10
    cmp     bl, 0xA0
    jb      1b
    mov     si, offset au_rsl
    call    au_list
    pop     si
    pop     bx
    pop     ax
    ret
au_offs:    .byte 0, 1, 4, 5, 8, 9, 12, 13
au_rsl:     .word 0x00A0, 0x00A1, 0x00A4, 0x00A5, 0x00B0, 0x00B1, 0xC0B4, 0xC0B5
            .word 0xBF10, 0x0011, 0xDF18, 0xDF19, 0xDF1A, 0xDF1B, 0xDF1C, 0xDF1D
            .word 0x0022, 0x3027, 0xFFFF

/* ======================================================================== the section frame */
/* au_open: CF = 1 (and a SKIP line) when the section cannot run */
au_open:
    mov     byte ptr [au_opn], 0
    mov     byte ptr [au_x460], 0
    cmp     byte ptr [artic_dead], 0
    je      1f
    mov     si, offset au_s_dead
    call    skip_line
    stc
    ret
1:  cli
    in      al, 0x0A
    mov     byte ptr [au_imrs], al
    or      al, 0x10
    out     0x0A, al
    sti
    mov     dx, 0x188
    in      al, dx
    mov     byte ptr [au_st], al
    cmp     al, 0xFF
    jne     2f
    mov     si, offset au_s_absent
    call    skip_line
    cli
    mov     al, byte ptr [au_imrs]
    out     0x0A, al
    sti
    stc
    ret
2:  mov     byte ptr [au_opn], 1
    mov     dx, AU_ID
    in      al, dx
    mov     byte ptr [au_a460], al
    mov     dx, AU_CTL
    in      al, dx
    mov     byte ptr [au_a468], al
    mov     dx, AU_DAC
    in      al, dx
    mov     byte ptr [au_a46a], al
    xor     bx, bx
3:  mov     al, bl
    call    au_get
    mov     byte ptr [au_ssg + bx], al
    inc     bx
    cmp     bx, 14
    jb      3b
    mov     al, byte ptr [au_ssg + 7]
    mov     byte ptr [au_r7], al
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_s="
    mov     al, byte ptr [au_imrs]
    call    out_x2
    PS      " st188="
    mov     al, byte ptr [au_st]
    call    out_x2
    PS      " a460="
    mov     al, byte ptr [au_a460]
    call    out_x2
    PS      " a468="
    mov     al, byte ptr [au_a468]
    call    out_x2
    PS      " a46a="
    mov     al, byte ptr [au_a46a]
    call    out_x2
    PS      " r07="
    mov     al, byte ptr [au_r7]
    call    out_x2
    PS      " id="
    movzx   eax, byte ptr [mk_id]
    call    out_d
    call    out_nl
    call    out_flush
    call    au_off
    mov     dx, AU_ST
    mov     al, 0x00
    out     dx, al
    mov     al, 0xA0
    out     dx, al
    call    au_init
    clc
    ret

/* au_close: the exit path of every section (normal or watchdog) */
au_close:
    cmp     byte ptr [au_opn], 0
    jne     1f
    ret
1:  mov     byte ptr [au_opn], 0
    sti
    cmp     byte ptr [au_x460], 0
    je      2f
    mov     al, byte ptr [au_a460]
    or      al, 1
    mov     dx, AU_ID
    out     dx, al
    mov     si, offset ab_rsl
    call    au_listx
    call    au_rsopna                   /* open: its 0x10-0x1D, 0x22 and 0xB4 writes land */
    mov     dx, AU_ID
    mov     al, byte ptr [au_a460]
    out     dx, al
    mov     byte ptr [au_x460], 0
    mov     si, offset au_n_a460
    call    rs_port8
    jmp     20f
2:  call    au_rsopna
20: xor     bx, bx
21: mov     al, bl
    mov     ah, byte ptr [au_ssg + bx]
    call    au_put
    inc     bx
    cmp     bx, 14
    jb      21b
    xor     di, di
22: mov     ax, di
    call    au_get
    movzx   edx, al
    movzx   eax, byte ptr [au_ssg + di]
    mov     dword ptr [tmp_name], 0x5F475353    /* "SSG_" */
    mov     dword ptr [tmp_name+4], 0x00000052  /* "R" */
    push    eax
    mov     ax, di
    call    hex2_to_tmp
    pop     eax
    mov     si, offset tmp_name
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    inc     di
    cmp     di, 14
    jb      22b
    mov     si, offset au_n_opna
    xor     eax, eax
    call    rs_default
    call    au_pcmstop
    mov     dx, AU_DAC
    mov     al, byte ptr [au_a46a]
    out     dx, al
    mov     dx, AU_CTL
    mov     al, byte ptr [au_a468]
    out     dx, al
    mov     dx, AU_ST
    mov     al, 0x00
    out     dx, al
    mov     al, 0xA0
    out     dx, al
    mov     si, offset au_n_a466
    mov     eax, 0x00A0
    call    rs_default
    mov     dx, AU_DAC
    mov     al, byte ptr [au_a46a]
    mov     si, offset au_n_a46a
    call    rs_port8
    mov     dx, AU_CTL
    mov     al, byte ptr [au_a468]
    mov     si, offset au_n_a468
    call    rs_port8
    cli
    mov     al, byte ptr [au_imrs]
    out     0x0A, al
    sti
    mov     dx, 0x0A
    mov     si, offset au_n_imrs
    call    rs_port8
    cmp     byte ptr [au_stuck], 0
    je      3f
    mov     byte ptr [au_stuck], 0
    mov     si, offset au_s_time
    call    timeout_line
3:  ret

/* au_row: SI = tag -> `X <SEC> <tag> t=<EAX>` */
au_row:
    push    eax
    push    si
    mov     si, offset k_X
    call    row_start
    pop     si
    call    out_s
    pop     eax
    PS      " t="
    jmp     out_d

/* au_rel: SI = key, EAX = an au time, EBX = the row's t: ` key=<EAX - EBX>` or FFFFFFFF */
au_rel:
    cmp     eax, 0xFFFFFFFF
    je      1f
    sub     eax, ebx
1:  jmp     out_kd

/* ======================================================================== MARKB, MARKE */
sec_markb:
    mov     byte ptr [mk_kind], 0x0B
    mov     si, offset nm_markb
    jmp     mk_sec
sec_marke:
    mov     byte ptr [mk_kind], 0x0E
    mov     si, offset nm_marke
mk_sec:
    mov     eax, WD_10S
    mov     bx, offset mk_exit
    call    sec_begin
    call    au_open
    jc      mk_exit
    /* the message: A 5 K D1 D0 C */
    movzx   ax, byte ptr [mk_id]
    mov     bl, 10
    div     bl
    mov     byte ptr [mk_msg], 0x0A
    mov     byte ptr [mk_msg+1], 0x05
    mov     bh, byte ptr [mk_kind]
    mov     byte ptr [mk_msg+2], bh
    mov     byte ptr [mk_msg+3], al
    mov     byte ptr [mk_msg+4], ah
    movzx   cx, al
    imul    cx, cx, 3
    add     cl, bh
    movzx   dx, ah
    imul    dx, dx, 7
    add     cl, dl
    add     cl, 5
    and     cl, 15
    mov     byte ptr [mk_msg+5], cl
    call    au_kick
    mov     si, offset mk_patch
    call    au_list
    call    au_now
    add     eax, MK_LEAD
    mov     dword ptr [mk_t], eax
    mov     dword ptr [mk_t0], 0xFFFFFFFF
    xor     di, di
1:  cmp     di, 13
    jae     4f
    cmp     di, 6
    je      3f
    mov     bx, di
    cmp     bx, 6
    jb      2f
    sub     bx, 7
    cmp     bx, 2
    jae     2f
    xor     bx, 1
2:  movzx   bx, byte ptr [mk_msg + bx]
    mov     eax, dword ptr [mk_t]
    call    au_until
    mov     si, bx
    shr     si, 2
    mov     ah, byte ptr [mk_hi + si]
    mov     al, 0xA4
    call    au_put
    mov     ah, byte ptr [mk_lo + si]
    mov     al, 0xA0
    call    au_put
    mov     si, bx
    and     si, 3
    mov     ah, byte ptr [mk_hi + 4 + si]
    mov     al, 0xA5
    call    au_put
    mov     ah, byte ptr [mk_lo + 4 + si]
    mov     al, 0xA1
    call    au_put
    mov     ax, 0xF028
    call    au_put
    mov     ax, 0xF128
    call    au_put
    cmp     dword ptr [mk_t0], 0xFFFFFFFF
    jne     21f
    call    au_now
    mov     dword ptr [mk_t0], eax
21: mov     eax, dword ptr [mk_t]
    add     eax, MK_ON
    call    au_until
    mov     ax, 0x0028
    call    au_put
    mov     ax, 0x0128
    call    au_put
3:  add     dword ptr [mk_t], MK_SYM
    inc     di
    jmp     1b
4:  mov     eax, dword ptr [mk_t]
    add     eax, MK_TAIL
    call    au_until
    call    au_off
    mov     si, offset nm_mark
    mov     eax, dword ptr [mk_t0]
    call    au_row
    PS      " id="
    movzx   eax, byte ptr [mk_id]
    call    out_d
    PS      " kind="
    mov     al, byte ptr [mk_kind]
    call    nib_out
    PS      " sym="
    mov     eax, MK_SYM
    call    out_d
    PS      " on="
    mov     eax, MK_ON
    call    out_d
    PS      " code="
    xor     bx, bx
5:  mov     al, byte ptr [mk_msg + bx]
    call    nib_out
    inc     bx
    cmp     bx, 6
    jb      5b
    call    out_nl
mk_exit:
    call    sec_disarm
    call    au_close
    call    sec_end
    ret

nib_out:
    and     al, 15
    add     al, '0'
    cmp     al, '9'
    jbe     1f
    add     al, 7
1:  jmp     out_c

/* channels 1 and 2: ALG 7, slot 1 at MK_TL, slots 2-4 silent, AR 31, RR 15, L+R */
mk_patch:   .word 0x3027, 0x0022, 0x0028, 0x0128
            .word 0x0130, 0x0131, 0x0134, 0x0135, 0x0138, 0x0139, 0x013C, 0x013D
            .word (MK_TL << 8) | 0x40, (MK_TL << 8) | 0x41, 0x7F44, 0x7F45, 0x7F48, 0x7F49
            .word 0x7F4C, 0x7F4D, 0x1F50, 0x1F51, 0x0060, 0x0061, 0x0070, 0x0071
            .word 0x0F80, 0x0F81, 0x0090, 0x0091, 0x07B0, 0x07B1, 0xC0B4, 0xC0B5, 0xFFFF

/* ======================================================================== the -86 PCM feed */
/* pf_build: AL = kind (0 the K9.2 pattern, 1 full-scale 689 Hz both channels, 2 7F/80, 3 FF/00) */
pf_build:
    pushad
    cmp     al, 2
    jb      3f
    mov     bx, 0x807F
    je      1f
    mov     bx, 0x00FF
1:  xor     di, di
2:  mov     al, bl
    test    di, 32
    jz      21f
    mov     al, bh
21: mov     byte ptr [pf_buf + di], al
    inc     di
    cmp     di, 256
    jb      2b
    popad
    ret
3:  mov     cl, 2
    mov     dl, 8
    test    al, al
    jz      4f
    mov     cl, 0
    mov     dl, 4
4:  xor     di, di
    xor     bx, bx                      /* bl: L phase, bh: R phase */
5:  movzx   si, bl
    shl     si, 1
    mov     ax, word ptr [au_sine + si]
    sar     ax, cl
    mov     byte ptr [pf_buf + di], ah
    mov     byte ptr [pf_buf + di + 1], al
    movzx   si, bh
    shl     si, 1
    mov     ax, word ptr [au_sine + si]
    sar     ax, cl
    mov     byte ptr [pf_buf + di + 2], ah
    mov     byte ptr [pf_buf + di + 3], al
    add     bl, 4
    add     bh, dl
    add     di, 4
    cmp     di, 256
    jb      5b
    popad
    ret

/* pf_byte: one pattern byte to 0xA46C if 0xA466 bit 7 reads 0: CF = 1 when full.
 * Bit 6 while playing counts in pf_emp. DX is kept. */
pf_byte:
    push    ax
    push    bx
    push    dx
    mov     dx, AU_ST
    in      al, dx
    cmp     byte ptr [pf_on], 0
    je      1f
    test    al, 0x40
    jz      1f
    inc     dword ptr [pf_emp]
1:  test    al, 0x80
    jz      2f
    inc     dword ptr [pf_full]
    pop     dx
    pop     bx
    pop     ax
    stc
    ret
2:  movzx   bx, byte ptr [pf_idx]
    mov     al, byte ptr [pf_buf + bx]
    inc     byte ptr [pf_idx]
    mov     dx, AU_DATA
    out     dx, al
    inc     dword ptr [pf_wr]
    pop     dx
    pop     bx
    pop     ax
    clc
    ret

/* pf_play: AL = 0xA46A value, AH = 0xA466 value, EAX bits 31:16 unused; [pf_end] = the au
 * time the feed stops. Stop, reset, the format, prefill, play, feed, stop. */
pf_play:
    push    eax
    push    cx
    push    dx
    call    au_pcmstop
    xor     ecx, ecx
    mov     dword ptr [pf_wr], ecx
    mov     dword ptr [pf_full], ecx
    mov     dword ptr [pf_emp], ecx
    mov     byte ptr [pf_idx], cl
    mov     byte ptr [pf_on], cl
    mov     dx, AU_DAC
    out     dx, al
    in      al, dx
    mov     byte ptr [pf_rb], al
    mov     dx, AU_ST
    mov     al, ah
    out     dx, al
    mov     cx, AU_PRE
1:  call    pf_byte
    jc      2f
    loop    1b
2:  mov     dx, AU_CTL
    mov     al, 0x80
    out     dx, al
    mov     byte ptr [pf_on], 1
    call    au_now
    mov     dword ptr [pf_ton], eax
3:  call    wd_check
    call    au_now
    cmp     eax, dword ptr [pf_end]
    jae     5f
    mov     cx, 64
4:  call    pf_byte
    loop    4b
    jmp     3b
5:  mov     byte ptr [pf_on], 0
    call    au_pcmstop
    call    au_now
    mov     dword ptr [pf_toff], eax
    pop     dx
    pop     cx
    pop     eax
    ret

/* ======================================================================== PCMFMT */
sec_pcmfmt:
    mov     si, offset nm_pcmfmt
    mov     eax, WD_10S
    mov     bx, offset pm_exit
    call    sec_begin
    call    au_open
    jc      pm_exit
    xor     al, al
    call    pf_build
    mov     byte ptr [pm_v], 0
1:  call    au_kick
    call    au_now
    mov     dword ptr [pm_t], eax
    add     eax, PF_SEG
    mov     dword ptr [pf_end], eax
    mov     al, byte ptr [pm_v]
    mov     ah, 0xA0
    call    pf_play
    mov     al, byte ptr [pm_v]
    mov     di, offset pm_tag
    call    pm_hex
    call    pm_rowout
    mov     eax, dword ptr [pf_toff]
    add     eax, PF_GAP
    call    au_until
    inc     byte ptr [pm_v]
    cmp     byte ptr [pm_v], 0x80
    jb      1b
    /* 8-bit L only, signed or unsigned */
    mov     al, 2
    mov     word ptr [pm_tag], 0x4753     /* "SG" */
    mov     word ptr [pm_tag+2], 0x4637   /* "7F" */
    mov     byte ptr [pm_tag+4], 0
    call    pm_sign
    mov     al, 3
    mov     word ptr [pm_tag+2], 0x4646   /* "FF" */
    call    pm_sign
pm_exit:
    call    sec_disarm
    call    au_close
    call    sec_end
    ret

pm_sign:
    call    pf_build
    call    au_kick
    call    au_now
    mov     dword ptr [pm_t], eax
    add     eax, PF_SG
    mov     dword ptr [pf_end], eax
    mov     ax, 0xA460
    call    pf_play
    call    pm_rowout
    mov     eax, dword ptr [pf_toff]
    add     eax, AU_GAP
    jmp     au_until

/* pm_hex: AL -> "Fvv" at DI */
pm_hex:
    mov     byte ptr [di], 'F'
    push    ax
    shr     al, 4
    call    nib_ch
    mov     byte ptr [di+1], al
    pop     ax
    call    nib_ch
    mov     byte ptr [di+2], al
    mov     byte ptr [di+3], 0
    ret

pm_rowout:
    mov     si, offset pm_tag
    mov     eax, dword ptr [pm_t]
    call    au_row
    mov     ebx, dword ptr [pm_t]
    mov     eax, dword ptr [pf_ton]
    mov     si, offset au_k_on
    call    au_rel
    mov     eax, dword ptr [pf_toff]
    mov     si, offset au_k_off
    call    au_rel
    PS      " rb="
    mov     al, byte ptr [pf_rb]
    call    out_x2
    mov     eax, dword ptr [pf_wr]
    mov     si, offset au_k_wr
    call    out_kd
    mov     eax, dword ptr [pf_full]
    mov     si, offset au_k_full
    call    out_kd
    mov     eax, dword ptr [pf_emp]
    mov     si, offset au_k_emp
    call    out_kd
    jmp     out_nl

au_k_on:    .asciz "on"
au_k_off:   .asciz "off"
au_k_end:   .asciz "end"
ev_k_m2:    .asciz "m2"
ev_k_m3:    .asciz "m3"
au_k_wr:    .asciz "wr"
au_k_full:  .asciz "full"
au_k_emp:   .asciz "empty"
au_k_fe:    .asciz "fe"
au_k_st:    .asciz "st"
au_k_n:     .asciz "n"
au_k_tmo:   .asciz "tmo"
au_k_rs:    .asciz "rs"
au_k_re:    .asciz "re"
au_k_div:   .asciz "div"

/* ======================================================================== ADPB */
/* ab_feed: bytes from ab_data until au time [ab_end]; interrupts off; select 0x08 held */
ab_feed:
    pushad
    cli
    mov     ax, 0x08
    mov     dx, 0x18C
    call    au_busy
    out     dx, al
    call    au_busy
1:  call    au_now
    cmp     eax, dword ptr [ab_end]
    jae     5f
    call    ab_one
    jmp     1b
5:  sti
    popad
    ret

/* ab_one: wait BRDY (AB_TMO ticks at most), the next stream byte (or [ab_last] when set), then
 * 0x110 <- 80; select 0x08 again */
ab_one:
    call    wd_check
    call    au_now
    mov     ebx, eax
    mov     dx, 0x18C
1:  in      al, dx
    test    al, 0x80
    jnz     2f
    test    al, 0x08
    jnz     3f
2:  call    au_now
    sub     eax, ebx
    cmp     eax, AB_TMO
    jb      1b
    inc     word ptr [ab_tmo]
3:  mov     al, byte ptr [ab_last]
    cmp     byte ptr [ab_uselast], 0
    jne     4f
    movzx   bx, byte ptr [ab_i]
    mov     al, byte ptr [ab_data + bx]
    inc     bx
    cmp     bx, AB_LEN
    jb      31f
    mov     bx, AB_LOOP
31: mov     byte ptr [ab_i], bl
4:  mov     dx, 0x18E
    out     dx, al
    inc     word ptr [ab_n]
    call    au_busy
    mov     dx, 0x18C
    mov     al, 0x10
    out     dx, al
    call    au_busy
    mov     dx, 0x18E
    mov     al, 0x80
    out     dx, al
    call    au_busy
    mov     dx, 0x18C
    mov     al, 0x08
    out     dx, al
    call    au_busy
    ret

/* ab_reads: twenty 0x18C reads AB_RD apart from now, into ab_rd */
ab_reads:
    pushad
    call    au_now
    mov     ebx, eax
    xor     di, di
1:  add     ebx, AB_RD
    mov     eax, ebx
    call    au_until
    mov     dx, 0x18C
    in      al, dx
    mov     byte ptr [ab_rd + di], al
    inc     di
    cmp     di, 20
    jb      1b
    popad
    ret

sec_adpb:
    mov     si, offset nm_adpb
    mov     eax, WD_10S
    mov     bx, offset ab_exit
    call    sec_begin
    call    au_open
    jc      ab_exit
    mov     byte ptr [au_x460], 1
    mov     dx, AU_ID
    mov     al, byte ptr [au_a460]
    or      al, 1
    out     dx, al
    mov     byte ptr [ab_c], 0
1:  call    au_kick
    call    au_off
    mov     word ptr [ab_n], 0
    mov     word ptr [ab_tmo], 0
    mov     byte ptr [ab_i], 0
    mov     byte ptr [ab_uselast], 0
    mov     dword ptr [ab_rs], 0xFFFFFFFF
    mov     dword ptr [ab_re], 0xFFFFFFFF
    mov     si, offset ab_setup
    call    au_listx
    call    au_now
    mov     dword ptr [ab_t], eax
    mov     ebx, AB_FEED
    cmp     byte ptr [ab_c], 3
    jne     2f
    mov     ebx, AB_HALF
2:  add     eax, ebx
    mov     dword ptr [ab_end], eax
    call    ab_feed
    cmp     byte ptr [ab_c], 1
    jb      4f
    cmp     byte ptr [ab_c], 2
    ja      4f
    mov     al, 0x3B
    je      3f
    mov     al, 0x08
3:  mov     byte ptr [ab_last], al
    mov     byte ptr [ab_uselast], 1
    cli
    call    ab_one
    sti
    mov     byte ptr [ab_uselast], 0
4:  call    au_now
    mov     dword ptr [ab_fe], eax
    cmp     byte ptr [ab_c], 3
    jne     5f
    add     eax, AB_HALF
    call    au_until
    call    au_now
    mov     dword ptr [ab_rs], eax
    add     eax, AB_HALF
    mov     dword ptr [ab_end], eax
    call    ab_feed
    call    au_now
    mov     dword ptr [ab_re], eax
5:  call    ab_reads
    mov     ax, 0x0100
    call    au_putx
    mov     ax, 0x0000
    call    au_putx
    mov     ax, 0x8010
    call    au_putx
    mov     ax, 0x0010
    call    au_putx
    call    au_now
    mov     dword ptr [ab_st], eax
    /* the row */
    mov     al, byte ptr [ab_c]
    add     al, '0'
    mov     byte ptr [ab_tag+1], al
    mov     si, offset ab_tag
    mov     eax, dword ptr [ab_t]
    call    au_row
    mov     ebx, dword ptr [ab_t]
    mov     eax, dword ptr [ab_fe]
    mov     si, offset au_k_fe
    call    au_rel
    mov     eax, dword ptr [ab_st]
    mov     si, offset au_k_st
    call    au_rel
    mov     eax, dword ptr [ab_rs]
    mov     si, offset au_k_rs
    call    au_rel
    mov     eax, dword ptr [ab_re]
    mov     si, offset au_k_re
    call    au_rel
    movzx   eax, word ptr [ab_n]
    mov     si, offset au_k_n
    call    out_kd
    movzx   eax, word ptr [ab_tmo]
    mov     si, offset au_k_tmo
    call    out_kd
    PS      " rd="
    xor     bx, bx
6:  mov     al, byte ptr [ab_rd + bx]
    call    out_x2
    inc     bx
    cmp     bx, 20
    jb      6b
    call    out_nl
    mov     eax, dword ptr [ab_st]
    add     eax, AU_GAP
    call    au_until
    inc     byte ptr [ab_c]
    cmp     byte ptr [ab_c], 4
    jb      1b
ab_exit:
    call    sec_disarm
    call    au_close
    call    sec_end
    ret

/* tools/hwprobe/adpcmb/adpcmb_decode.py AD_SETUP: reset, flags, L+R, the addresses, the limit,
 * delta-N 0x4000, level FF, START */
ab_setup:   .word 0x0100, 0x0000, 0x8010, 0x0010, 0xC001, 0x0002, 0x0003, 0xFF04, 0xFF05
            .word 0xFF0C, 0xFF0D, 0x0009, 0x400A, 0xFF0B, 0x8000, 0xFFFF
ab_rsl:     .word 0x0100, 0x0000, 0x8010, 0x1C10, 0x0001, 0x0002, 0x0003, 0x0004, 0x0005
            .word 0x0009, 0x000A, 0x000B, 0x000C, 0x000D, 0xFFFF

/* ======================================================================== ENVF, ENVS */
/* ev_script: SI = script, [ev_t] = the segment start */
ev_script:
1:  mov     al, byte ptr [si]
    cmp     al, OP_END
    je      9f
    cmp     al, OP_W
    jne     2f
    mov     ax, word ptr [si+1]
    call    au_put
    jmp     8f
2:  cmp     al, OP_AT
    jne     3f
    movzx   eax, word ptr [si+1]
    imul    eax, eax, 3072
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    add     eax, dword ptr [ev_t]
    call    au_until
    jmp     8f
3:  cmp     al, OP_MK
    jne     4f
    movzx   bx, byte ptr [si+1]
    shl     bx, 2
    call    au_now
    mov     dword ptr [ev_mk + bx], eax
    jmp     8f
4:  cmp     al, OP_SUB
    jne     5f
    push    si
    mov     si, word ptr [si+1]
    call    ev_script
    pop     si
    jmp     8f
5:  cmp     al, OP_PCM
    jne     6f
    movzx   eax, word ptr [si+1]
    imul    eax, eax, 3072
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    add     eax, dword ptr [ev_t]
    mov     dword ptr [pf_end], eax
    push    si
    mov     al, 1
    call    pf_build
    mov     ax, 0xA032
    call    pf_play
    pop     si
    jmp     8f
6:  cmp     al, OP_OPEN
    jne     8f
    mov     byte ptr [au_x460], 1
    mov     al, byte ptr [au_a460]
    or      al, 1
    mov     dx, AU_ID
    out     dx, al
8:  add     si, 4
    jmp     1b
9:  ret

/* ev_run: SI = segment table (script, tag; 0 ends) */
ev_run:
1:  mov     ax, word ptr [si]
    test    ax, ax
    jz      9f
    push    si
    call    au_kick
    call    au_off
    call    au_now
    mov     dword ptr [ev_t], eax
    mov     dword ptr [ev_mk], 0xFFFFFFFF
    mov     dword ptr [ev_mk+4], 0xFFFFFFFF
    mov     dword ptr [ev_mk+8], 0xFFFFFFFF
    mov     dword ptr [ev_mk+12], 0xFFFFFFFF
    mov     si, word ptr [si]
    call    ev_script
    mov     dx, AU_ID
    in      al, dx
    mov     byte ptr [ev_x], al
    call    au_off
    cmp     byte ptr [au_x460], 0       /* au_off's writes land open; then as found */
    je      2f
    mov     al, byte ptr [au_a460]
    out     dx, al
2:  call    au_now
    mov     dword ptr [ev_e], eax
    pop     si
    push    si
    mov     si, word ptr [si+2]
    mov     eax, dword ptr [ev_t]
    call    au_row
    mov     ebx, dword ptr [ev_t]
    mov     eax, dword ptr [ev_mk]
    mov     si, offset au_k_on
    call    au_rel
    mov     eax, dword ptr [ev_mk+4]
    mov     si, offset au_k_off
    call    au_rel
    mov     eax, dword ptr [ev_e]
    mov     si, offset au_k_end
    call    au_rel
    mov     di, 8
3:  mov     eax, dword ptr [ev_mk + di]
    cmp     eax, 0xFFFFFFFF
    je      4f
    mov     si, offset ev_k_m2
    cmp     di, 8
    je      5f
    mov     si, offset ev_k_m3
5:  call    au_rel
4:  add     di, 4
    cmp     di, 16
    jb      3b
    PS      " a460="
    mov     al, byte ptr [ev_x]
    call    out_x2
    call    out_nl
    mov     eax, dword ptr [ev_e]
    add     eax, AU_GAP
    call    au_until
    pop     si
    add     si, 4
    jmp     1b
9:  ret

sec_envf:
    mov     si, offset nm_envf
    mov     bx, offset ev_tabf
    jmp     ev_sec
sec_envs:
    mov     si, offset nm_envs
    mov     bx, offset ev_tabs
ev_sec:
    mov     word ptr [ev_tab], bx
    mov     eax, WD_10S
    mov     bx, offset ev_exit
    call    sec_begin
    call    au_open
    jc      ev_exit
    mov     si, word ptr [ev_tab]
    call    ev_run
ev_exit:
    call    sec_disarm
    call    au_close
    call    sec_end
    ret

/* FM channel 1: ALG 7, slot 1 audible, slots 2-4 silent, LFO off, L+R, AMS = PMS = 0 */
ev_fmbase:
    OPW 0x22, 0x00
    OPW 0x30, 0x01
    OPW 0x34, 0x01
    OPW 0x38, 0x01
    OPW 0x3C, 0x01
    OPW 0x44, 0x7F
    OPW 0x48, 0x7F
    OPW 0x4C, 0x7F
    OPW 0x90, 0x00
    OPW 0xB0, 0x07
    OPW 0xB4, 0xC0
    OPEND
/* SSG channel A at TP 125 (998.4 Hz), envelope mode */
ev_ssgbase:
    OPW 0x00, 125
    OPW 0x01, 0x00
    OPW 0x07, 0x3E
    OPW 0x08, 0x10
    OPEND

    .macro FMSEG name, ksar, dr, sr, slrr, hold, total, tl=0x08, blk=4
ev_\name:
    FMSLOT \ksar, \dr, \sr, \slrr, \tl, \blk
    KON
    OPAT \hold
    KOFF
    OPAT \total
    OPEND
    .endm
    .macro LFOSEG name, r22, rb4, r60, hold
ev_\name:
    FMSLOT 0x1F, \r60, 0x00, 0x0F, 0x08
    OPW 0x22, \r22
    OPW 0xB4, \rb4
    KON
    OPAT \hold
    KOFF
    OPAT (\hold) + 300
    OPEND
    .endm
    .macro SSGSEG name, shape, eph, epl, hold
ev_\name:
    OPSUB ev_ssgbase
    OPW 0x0B, \epl
    OPW 0x0C, \eph
    OPW 0x0D, \shape
    OPMK 0
    OPAT \hold
    OPW 0x08, 0x00
    OPMK 1
    OPAT (\hold) + 50
    OPEND
    .endm
    .macro NOISEG name, np
ev_\name:
    OPW 0x06, \np
    OPW 0x07, 0x37
    OPW 0x08, 0x0C
    OPMK 0
    OPAT 800
    OPW 0x08, 0x00
    OPMK 1
    OPAT 850
    OPEND
    .endm
    .macro DRUMSEG name, bit, lreg
ev_\name:
    OPW 0x11, 0x3F
    OPW \lreg, 0xDF
    OPW 0x10, \bit
    OPMK 0
    OPAT 1200
    OPW 0x10, 0x80 | \bit
    OPMK 1
    OPAT 1250
    OPEND
    .endm

/* the extension-open LFO segment: 0x22 and 0xB4 written open, key-on 10 ms later */
    .macro LFOSEGO name, r22, rb4, r60, hold
ev_\name:
    FMSLOT 0x1F, \r60, 0x00, 0x0F, 0x08
    OPOPEN
    OPAT 10
    OPW 0x22, \r22
    OPW 0xB4, \rb4
    OPAT 20
    KON
    OPAT (\hold) + 20
    KOFF
    OPAT (\hold) + 320
    OPW 0xB4, 0xC0
    OPEND
    .endm
/* the preset both open drum segments start with: 0x11 <- 00, the level <- 80 (L only, level 0) */
    .macro DRUMPRE lreg
    OPOPEN
    OPAT 10
    OPW 0x11, 0x00
    OPAT 30
    OPW \lreg, 0x80
    .endm
/* G: the writes 20 and 60 ms apart (open unless op=0) */
    .macro DRUMG name, bit, lreg, lev=0xDF, tl=0x3F, op=1
ev_\name:
    .if \op
    DRUMPRE \lreg
    .endif
    OPAT 50
    OPW 0x11, \tl
    OPMK 2
    OPAT 70
    OPW \lreg, \lev
    OPMK 3
    OPAT 130
    OPW 0x10, \bit
    OPMK 0
    OPAT 1030
    OPW 0x10, 0x80 | \bit
    OPMK 1
    OPAT 1080
    OPEND
    .endm
/* H: the same writes back to back */
    .macro DRUMH name, bit, lreg
ev_\name:
    DRUMPRE \lreg
    OPAT 90
    OPW 0x11, 0x3F
    OPMK 2
    OPW \lreg, 0xDF
    OPMK 3
    OPW 0x10, \bit
    OPMK 0
    OPAT 990
    OPW 0x10, 0x80 | \bit
    OPMK 1
    OPAT 1040
    OPEND
    .endm

    FMSEG fref, 0x1F, 0x00, 0x00, 0x0F, 500, 800
    FMSEG ar08, 0x08, 0x00, 0x00, 0x0F, 1500, 1800
    FMSEG ar12, 0x0C, 0x00, 0x00, 0x0F, 1000, 1300
    FMSEG ar16, 0x10, 0x00, 0x00, 0x0F, 800, 1100
    FMSEG dr06, 0x1F, 0x06, 0x00, 0xFF, 1500, 1800
    FMSEG dr10, 0x1F, 0x0A, 0x00, 0xFF, 1000, 1300
    FMSEG sl04, 0x1F, 0x0C, 0x00, 0x4F, 1200, 1500
    FMSEG sr08, 0x1F, 0x0C, 0x08, 0x4F, 1500, 1800
    FMSEG rr03, 0x1F, 0x00, 0x00, 0x03, 300, 1800
    FMSEG rr07, 0x1F, 0x00, 0x00, 0x07, 300, 1300
    FMSEG rr11, 0x1F, 0x00, 0x00, 0x0B, 300, 900
    FMSEG ks0l, 0x1F, 0x08, 0x00, 0xFF, 1200, 1500, 0x08, 2
    FMSEG ks0h, 0x1F, 0x08, 0x00, 0xFF, 1200, 1500, 0x08, 6
    FMSEG ks3l, 0xDF, 0x08, 0x00, 0xFF, 1200, 1500, 0x08, 2
    FMSEG ks3h, 0xDF, 0x08, 0x00, 0xFF, 1200, 1500, 0x08, 6
    LFOSEG am0, 0x08, 0xF0, 0x80, 1800
    LFOSEG am1, 0x09, 0xF0, 0x80, 1500
    LFOSEG am2, 0x0A, 0xF0, 0x80, 1500
    LFOSEG am3, 0x0B, 0xF0, 0x80, 1500
    LFOSEG am4, 0x0C, 0xF0, 0x80, 1500
    LFOSEG am5, 0x0D, 0xF0, 0x80, 1500
    LFOSEG am6, 0x0E, 0xF0, 0x80, 1000
    LFOSEG am7, 0x0F, 0xF0, 0x80, 1000
    LFOSEG pm3, 0x0B, 0xC7, 0x00, 1500
    LFOSEG pm7, 0x0F, 0xC7, 0x00, 1000
    SSGSEG e0s, 0x00, 0x08, 0x00, 1200
    SSGSEG e1s, 0x01, 0x08, 0x00, 1200
    SSGSEG e2s, 0x02, 0x08, 0x00, 1200
    SSGSEG e3s, 0x03, 0x08, 0x00, 1200
    SSGSEG e4s, 0x04, 0x08, 0x00, 1200
    SSGSEG e5s, 0x05, 0x08, 0x00, 1200
    SSGSEG e6s, 0x06, 0x08, 0x00, 1200
    SSGSEG e7s, 0x07, 0x08, 0x00, 1200
    SSGSEG e8s, 0x08, 0x08, 0x00, 1200
    SSGSEG e9s, 0x09, 0x08, 0x00, 1200
    SSGSEG eas, 0x0A, 0x08, 0x00, 1200
    SSGSEG ebs, 0x0B, 0x08, 0x00, 1200
    SSGSEG ecs, 0x0C, 0x08, 0x00, 1200
    SSGSEG eds, 0x0D, 0x08, 0x00, 1200
    SSGSEG ees, 0x0E, 0x08, 0x00, 1200
    SSGSEG efs, 0x0F, 0x08, 0x00, 1200
    SSGSEG e8f, 0x08, 0x01, 0x80, 600
    SSGSEG e9f, 0x09, 0x01, 0x80, 600
    SSGSEG eaf, 0x0A, 0x01, 0x80, 600
    SSGSEG ebf, 0x0B, 0x01, 0x80, 600
    SSGSEG ecf, 0x0C, 0x01, 0x80, 600
    SSGSEG edf, 0x0D, 0x01, 0x80, 600
    SSGSEG eef, 0x0E, 0x01, 0x80, 600
    SSGSEG eff, 0x0F, 0x01, 0x80, 600
    NOISEG n01, 0x01
    NOISEG n04, 0x04
    NOISEG n10, 0x10
    NOISEG n1f, 0x1F
    DRUMSEG dbd, 0x01, 0x18
    DRUMSEG dsd, 0x02, 0x19
    DRUMSEG dtop, 0x04, 0x1A
    DRUMSEG dhh, 0x08, 0x1B
    DRUMSEG dtom, 0x10, 0x1C
    DRUMSEG drim, 0x20, 0x1D
    LFOSEGO oam0, 0x08, 0xF0, 0x80, 1000
    LFOSEGO oam1, 0x09, 0xF0, 0x80, 1000
    LFOSEGO oam2, 0x0A, 0xF0, 0x80, 1000
    LFOSEGO oam3, 0x0B, 0xF0, 0x80, 1000
    LFOSEGO oam4, 0x0C, 0xF0, 0x80, 1000
    LFOSEGO oam5, 0x0D, 0xF0, 0x80, 1000
    LFOSEGO oam6, 0x0E, 0xF0, 0x80, 1000
    LFOSEGO oam7, 0x0F, 0xF0, 0x80, 1000
    LFOSEGO opm3, 0x0B, 0xC7, 0x00, 1000
    LFOSEGO opm7, 0x0F, 0xC7, 0x00, 1000
    LFOSEGO oas1, 0x0B, 0xD0, 0x80, 1000
    LFOSEGO oas2, 0x0B, 0xE0, 0x80, 1000
    LFOSEGO ops3, 0x0B, 0xC3, 0x00, 1000
    LFOSEGO oamn, 0x0B, 0xF0, 0x00, 1000
ev_oamk:
    FMSLOT 0x1F, 0x80, 0x00, 0x0F, 0x08
    OPOPEN
    OPAT 10
    OPW 0x22, 0x00
    OPW 0xB4, 0xF0
    OPAT 20
    KON
    OPAT 520
    OPW 0x22, 0x0B
    OPMK 2
    OPAT 1020
    KOFF
    OPAT 1320
    OPW 0xB4, 0xC0
    OPEND
    DRUMG gbd, 0x01, 0x18
    DRUMG gsd, 0x02, 0x19
    DRUMG gtop, 0x04, 0x1A
    DRUMG ghh, 0x08, 0x1B
    DRUMG gtom, 0x10, 0x1C
    DRUMG grim, 0x20, 0x1D
    DRUMH hbd, 0x01, 0x18
    DRUMH hsd, 0x02, 0x19
    DRUMH htop, 0x04, 0x1A
    DRUMH hhh, 0x08, 0x1B
    DRUMH htom, 0x10, 0x1C
    DRUMH hrim, 0x20, 0x1D
    DRUMG lbd17, 0x01, 0x18, 0xD7
    DRUMG lbd0f, 0x01, 0x18, 0xCF
    DRUMG lbdt37, 0x01, 0x18, 0xDF, 0x37
    DRUMG cbd, 0x01, 0x18, 0xDF, 0x3F, 0
ev_odense:
    OPOPEN
    FMSLOT 0x1F, 0x00, 0x00, 0x0F, 0x00
    OPW 0x00, 0x1C
    OPW 0x01, 0x01
    OPW 0x07, 0x3E
    OPW 0x08, 0x0F
    OPAT 10
    OPW 0x11, 0x3F
    OPAT 20
    OPW 0x18, 0xDF
    OPAT 30
    OPW 0x19, 0xDF
    OPAT 40
    OPW 0x1A, 0xDF
    OPAT 50
    OPW 0x1B, 0xDF
    OPAT 60
    OPW 0x1C, 0xDF
    OPAT 70
    OPW 0x1D, 0xDF
    OPAT 130
    KON
    OPW 0x10, 0x3F
    OPPCM 1130
    KOFF
    OPEND
ev_dense:
    FMSLOT 0x1F, 0x00, 0x00, 0x0F, 0x00
    OPW 0x00, 0x1C
    OPW 0x01, 0x01
    OPW 0x07, 0x3E
    OPW 0x08, 0x0F
    OPW 0x11, 0x3F
    OPW 0x18, 0xDF
    OPW 0x19, 0xDF
    OPW 0x1A, 0xDF
    OPW 0x1B, 0xDF
    OPW 0x1C, 0xDF
    OPW 0x1D, 0xDF
    KON
    OPW 0x10, 0x3F
    OPPCM 1000
    KOFF
    OPEND
ev_bref:
    FMSLOT 0x1F, 0x00, 0x00, 0x0F, 0x00
    KON
    OPAT 1000
    KOFF
    OPAT 1100
    OPEND

ev_tabf:
    EVSEG FREF, ev_fref
    EVSEG AR08, ev_ar08
    EVSEG AR12, ev_ar12
    EVSEG AR16, ev_ar16
    EVSEG DR06, ev_dr06
    EVSEG DR10, ev_dr10
    EVSEG SL04, ev_sl04
    EVSEG SR08, ev_sr08
    EVSEG RR03, ev_rr03
    EVSEG RR07, ev_rr07
    EVSEG RR11, ev_rr11
    EVSEG KS0L, ev_ks0l
    EVSEG KS0H, ev_ks0h
    EVSEG KS3L, ev_ks3l
    EVSEG KS3H, ev_ks3h
    EVSEG AM0, ev_am0
    EVSEG AM1, ev_am1
    EVSEG AM2, ev_am2
    EVSEG AM3, ev_am3
    EVSEG AM4, ev_am4
    EVSEG AM5, ev_am5
    EVSEG AM6, ev_am6
    EVSEG AM7, ev_am7
    EVSEG PM3, ev_pm3
    EVSEG PM7, ev_pm7
    EVSEG OAM0, ev_oam0
    EVSEG OAM1, ev_oam1
    EVSEG OAM2, ev_oam2
    EVSEG OAM3, ev_oam3
    EVSEG OAM4, ev_oam4
    EVSEG OAM5, ev_oam5
    EVSEG OAM6, ev_oam6
    EVSEG OAM7, ev_oam7
    EVSEG OPM3, ev_opm3
    EVSEG OPM7, ev_opm7
    EVSEG OAS1, ev_oas1
    EVSEG OAS2, ev_oas2
    EVSEG OPS3, ev_ops3
    EVSEG OAMN, ev_oamn
    EVSEG OAMK, ev_oamk
    EVSEG FREF, ev_fref
    .word 0
ev_tabs:
    EVSEG E0S, ev_e0s
    EVSEG E1S, ev_e1s
    EVSEG E2S, ev_e2s
    EVSEG E3S, ev_e3s
    EVSEG E4S, ev_e4s
    EVSEG E5S, ev_e5s
    EVSEG E6S, ev_e6s
    EVSEG E7S, ev_e7s
    EVSEG E8S, ev_e8s
    EVSEG E9S, ev_e9s
    EVSEG EAS, ev_eas
    EVSEG EBS, ev_ebs
    EVSEG ECS, ev_ecs
    EVSEG EDS, ev_eds
    EVSEG EES, ev_ees
    EVSEG EFS, ev_efs
    EVSEG E8F, ev_e8f
    EVSEG E9F, ev_e9f
    EVSEG EAF, ev_eaf
    EVSEG EBF, ev_ebf
    EVSEG ECF, ev_ecf
    EVSEG EDF, ev_edf
    EVSEG EEF, ev_eef
    EVSEG EFF, ev_eff
    EVSEG N01, ev_n01
    EVSEG N04, ev_n04
    EVSEG N10, ev_n10
    EVSEG N1F, ev_n1f
    EVSEG DBD, ev_dbd
    EVSEG DSD, ev_dsd
    EVSEG DTOP, ev_dtop
    EVSEG DHH, ev_dhh
    EVSEG DTOM, ev_dtom
    EVSEG DRIM, ev_drim
    EVSEG DENSE, ev_dense
    EVSEG GBD1, ev_gbd
    EVSEG GSD1, ev_gsd
    EVSEG GTOP1, ev_gtop
    EVSEG GHH1, ev_ghh
    EVSEG GTOM1, ev_gtom
    EVSEG GRIM1, ev_grim
    EVSEG GBD2, ev_gbd
    EVSEG GSD2, ev_gsd
    EVSEG GTOP2, ev_gtop
    EVSEG GHH2, ev_ghh
    EVSEG GTOM2, ev_gtom
    EVSEG GRIM2, ev_grim
    EVSEG GBD3, ev_gbd
    EVSEG GSD3, ev_gsd
    EVSEG GTOP3, ev_gtop
    EVSEG GHH3, ev_ghh
    EVSEG GTOM3, ev_gtom
    EVSEG GRIM3, ev_grim
    EVSEG HBD, ev_hbd
    EVSEG HSD, ev_hsd
    EVSEG HTOP, ev_htop
    EVSEG HHH, ev_hhh
    EVSEG HTOM, ev_htom
    EVSEG HRIM, ev_hrim
    EVSEG LBD17, ev_lbd17
    EVSEG LBD0F, ev_lbd0f
    EVSEG LBDT37, ev_lbdt37
    EVSEG CBD, ev_cbd
    EVSEG ODENSE, ev_odense
    .word 0
bp_reft:
    EVSEG BREF, ev_bref
    .word 0

/* ======================================================================== BEEP */
/* bp_pit: AX = PIT channel 1 count, mode 3 */
bp_pit:
    push    ax
    push    dx
    push    ax
    mov     dx, 0x3FDF
    mov     al, 0x76
    out     dx, al
    mov     dx, 0x3FDB
    pop     ax
    out     dx, al
    mov     al, ah
    out     dx, al
    pop     dx
    pop     ax
    ret
/* bp_def: AX = the 2 kHz count of the strap (0x0501 bit 7: the 8 MHz family) */
bp_def:
    mov     ax, 1229
    test    byte ptr [strap0501], 0x80
    jz      1f
    mov     ax, 998
1:  ret

/* bp_tone: the beeper on for BP_ON ticks; [bp_t] = the row start, bp_on/bp_off set; system
 * port C (0x35) read after the on and after the off into bp_c35. [bp_dir] 0: through the BIOS
 * (INT 18h AH=17h/18h), 1: 0x37 <- 06 / 07 directly (the writes NP2kai bios/bios18.c makes). */
bp_tone:
    call    au_kick
    call    au_now
    mov     dword ptr [bp_t], eax
    mov     al, 0x06
    mov     ah, 0x17
    call    bp_sw
    in      al, 0x35
    mov     byte ptr [bp_c35], al
    call    au_now
    mov     dword ptr [bp_on], eax
    add     eax, BP_ON
    call    au_until
    mov     al, 0x07
    mov     ah, 0x18
    call    bp_sw
    in      al, 0x35
    mov     byte ptr [bp_c35 + 1], al
    call    au_now
    mov     dword ptr [bp_off], eax
    ret
/* bp_sw: AH = the INT 18h function, AL = the 0x37 byte; [bp_dir] picks the path */
bp_sw:
    cmp     byte ptr [bp_dir], 0
    jne     1f
    int     0x18
    ret
1:  out     0x37, al
    ret

/* bp_vrow: one 0x871E row: CL = the low nibble, [bp_bank] 0 A / 1 B */
bp_vrow:
    pushad
    mov     dx, 0x8F1F
    mov     al, 0x80
    cmp     byte ptr [bp_bank], 0
    je      1f
    mov     al, 0xC0
1:  mov     byte ptr [bp_ctl], al
    mov     bl, byte ptr [bp_wasa]
    cmp     byte ptr [bp_bank], 0
    je      2f
    mov     bl, byte ptr [bp_wasb]
2:  mov     byte ptr [bp_was], bl
    and     bl, 0xF0
    or      bl, cl
    mov     byte ptr [bp_wr], bl
    cli
    out     dx, al
    mov     byte ptr [bp_dirty], 1
    mov     dx, 0x871E
    mov     al, bl
    out     dx, al
    in      al, dx
    mov     byte ptr [bp_rb], al
    sti
    call    bp_tone
    cli
    mov     dx, 0x871E
    mov     al, byte ptr [bp_was]
    out     dx, al
    in      al, dx
    mov     byte ptr [bp_back], al
    mov     dx, 0x8F1F
    mov     al, 0x80
    out     dx, al
    mov     byte ptr [bp_dirty], 0
    sti
    mov     al, 'A'
    add     al, byte ptr [bp_bank]
    mov     byte ptr [bp_tag], al
    mov     al, cl
    call    nib_ch
    mov     byte ptr [bp_tag+1], al
    mov     byte ptr [bp_tag+2], 0
    call    bp_rowt
    PS      " wr="
    mov     al, byte ptr [bp_wr]
    call    out_x2
    PS      " rb="
    mov     al, byte ptr [bp_rb]
    call    out_x2
    PS      " back="
    mov     al, byte ptr [bp_back]
    call    out_x2
    call    out_nl
    mov     eax, dword ptr [bp_off]
    add     eax, BP_GAP
    call    au_until
    popad
    ret

bp_rowt:
    mov     si, offset bp_tag
    mov     eax, dword ptr [bp_t]
    call    au_row
    mov     ebx, dword ptr [bp_t]
    mov     eax, dword ptr [bp_on]
    mov     si, offset au_k_on
    call    au_rel
    mov     eax, dword ptr [bp_off]
    mov     si, offset au_k_off
    call    au_rel
    PS      " c35on="
    mov     al, byte ptr [bp_c35]
    call    out_x2
    PS      " c35off="
    mov     al, byte ptr [bp_c35 + 1]
    jmp     out_x2

sec_beep:
    mov     si, offset nm_beep
    mov     eax, WD_10S
    mov     bx, offset bp_exit
    call    sec_begin
    mov     byte ptr [bp_dirty], 0
    mov     byte ptr [bp_pitw], 0
    call    au_open
    jc      bp_exit
    mov     dx, 0x871E
    in      al, dx
    mov     byte ptr [bp_wasa], al
    cli
    mov     dx, 0x8F1F
    mov     al, 0xC0
    out     dx, al
    mov     dx, 0x871E
    in      al, dx
    mov     byte ptr [bp_wasb], al
    mov     dx, 0x8F1F
    mov     al, 0x80
    out     dx, al
    mov     dx, 0x871E
    in      al, dx
    mov     byte ptr [bp_chk], al
    sti
    mov     si, offset k_STATE
    call    info_start
    PS      "p871e_a="
    mov     al, byte ptr [bp_wasa]
    call    out_x2
    PS      " p871e_b="
    mov     al, byte ptr [bp_wasb]
    call    out_x2
    PS      " p871e_a2="
    mov     al, byte ptr [bp_chk]
    call    out_x2
    PS      " strap0501="
    mov     al, byte ptr [strap0501]
    call    out_x2
    call    out_nl
    mov     si, offset bp_reft
    call    ev_run
    mov     byte ptr [bp_pitw], 1
    call    bp_def
    call    bp_pit
    /* Q: the beeper through 0x37 directly, 0x871E as found */
    mov     byte ptr [bp_dir], 1
    call    bp_tone
    mov     byte ptr [bp_dir], 0
    mov     word ptr [bp_tag], 'Q'
    call    bp_rowt
    call    out_nl
    mov     eax, dword ptr [bp_off]
    add     eax, BP_GAP
    call    au_until
    mov     byte ptr [bp_bank], 0
1:  xor     cl, cl
2:  call    bp_vrow
    inc     cl
    cmp     cl, 16
    jb      2b
    inc     byte ptr [bp_bank]
    cmp     byte ptr [bp_bank], 2
    jb      1b
    mov     si, offset bp_reft
    call    ev_run
    xor     bx, bx
3:  mov     ax, word ptr [bp_divs + bx]
    test    ax, ax
    jnz     4f
    call    bp_def
4:  push    bx
    call    bp_pit
    mov     word ptr [bp_d], ax
    mov     byte ptr [bp_tag], 'P'
    mov     di, offset bp_tag+1
    mov     bx, 12
5:  mov     ax, word ptr [bp_d]
    mov     cl, bl
    shr     ax, cl
    call    nib_ch
    mov     byte ptr [di], al
    inc     di
    sub     bx, 4
    jns     5b
    mov     byte ptr [di], 0
    call    bp_tone
    call    bp_rowt
    movzx   eax, word ptr [bp_d]
    mov     si, offset au_k_div
    call    out_kd
    call    out_nl
    mov     eax, dword ptr [bp_off]
    add     eax, BP_GAP
    call    au_until
    pop     bx
    add     bx, 2
    cmp     bx, BP_NDIV * 2
    jb      3b
6:  mov     si, offset bp_reft
    call    ev_run
bp_exit:
    call    sec_disarm
    mov     ah, 0x18
    int     0x18
    cmp     byte ptr [bp_dirty], 0
    je      1f
    cli
    mov     dx, 0x8F1F
    mov     al, 0xC0
    out     dx, al
    mov     dx, 0x871E
    mov     al, byte ptr [bp_wasb]
    out     dx, al
    mov     dx, 0x8F1F
    mov     al, 0x80
    out     dx, al
    mov     dx, 0x871E
    mov     al, byte ptr [bp_wasa]
    out     dx, al
    sti
    mov     byte ptr [bp_dirty], 0
1:  cmp     byte ptr [au_opn], 0
    je      3f
    cli
    mov     dx, 0x8F1F
    mov     al, 0xC0
    out     dx, al
    mov     dx, 0x871E
    in      al, dx
    mov     byte ptr [bp_chk], al
    mov     dx, 0x8F1F
    mov     al, 0x80
    out     dx, al
    sti
    movzx   eax, byte ptr [bp_wasb]
    movzx   edx, byte ptr [bp_chk]
    mov     si, offset bp_n_871b
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    mov     dx, 0x871E
    mov     al, byte ptr [bp_wasa]
    mov     si, offset bp_n_871a
    call    rs_port8
    mov     si, offset bp_n_8f1f
    mov     eax, 0x80
    call    rs_default
    cmp     byte ptr [bp_pitw], 0
    je      3f
    call    bp_def
    call    bp_pit
    movzx   eax, ax
    mov     si, offset bp_n_pit1
    call    rs_default
3:  call    au_close
    call    sec_end
    ret

/* the pitch rows: 0 = the 2 kHz count; FFFF last */
bp_divs:    .word 0x0100, 0x0200, 0x0400, 0, 0x0800, 0x1000, 0x2000, 0x4000, 0x8000, 0xFFFF

    VARS
    .p2align 2
au_last:    .long 0
au_acc:     .long 0
mk_t:       .long 0
mk_t0:      .long 0
pf_end:     .long 0
pf_ton:     .long 0
pf_toff:    .long 0
pf_wr:      .long 0
pf_full:    .long 0
pf_emp:     .long 0
pm_t:       .long 0
ab_t:       .long 0
ab_end:     .long 0
ab_fe:      .long 0
ab_st:      .long 0
ab_rs:      .long 0
ab_re:      .long 0
ev_t:       .long 0
ev_e:       .long 0
ev_mk:      .long 0, 0, 0, 0
bp_t:       .long 0
bp_on:      .long 0
bp_off:     .long 0
ev_tab:     .word 0
ab_n:       .word 0
ab_tmo:     .word 0
bp_d:       .word 0
au_ton:     .byte 0
au_opn:     .byte 0
au_x460:    .byte 0
ev_x:       .byte 0
au_stuck:   .byte 0
au_imrs:    .byte 0
au_st:      .byte 0
au_a460:    .byte 0
au_a468:    .byte 0
au_a46a:    .byte 0
au_r7:      .byte 0xBF
au_ssg:     .space 14
mk_id:      .byte 0
mk_kind:    .byte 0
mk_msg:     .space 6
pf_idx:     .byte 0
pf_on:      .byte 0
pf_rb:      .byte 0
pm_v:       .byte 0
pm_tag:     .space 6
ab_c:       .byte 0
ab_i:       .byte 0
ab_last:    .byte 0
ab_uselast: .byte 0
ab_tag:     .ascii "S0"
            .byte 0
ab_rd:      .space 20
bp_bank:    .byte 0
bp_ctl:     .byte 0
bp_was:     .byte 0
bp_wasa:    .byte 0
bp_wasb:    .byte 0
bp_chk:     .byte 0
bp_wr:      .byte 0
bp_rb:      .byte 0
bp_back:    .byte 0
bp_dirty:   .byte 0
bp_pitw:    .byte 0
bp_dir:     .byte 0
bp_c35:     .byte 0, 0
bp_tag:     .space 8
    .p2align 1
pf_buf:     .space 256
    ENDVARS
