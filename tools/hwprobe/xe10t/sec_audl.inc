/* sec_audl.inc - XE10B.COM: the line-out session's sections (todo/audio/pcm86-reset-values.md,
 * retired item 347, todo/audio/pcm86-headroom.md, the SSG register-7 power-up seed,
 * the YM2608 prescaler (docs/dev/opna-vendoring.md), the 0xA460 latch, docs/dev/pc9821-port-status.md "The -86's output"). It
 * is assembled after sec_audk.inc and uses its frame (au_open, au_close, au_put, the markers, the
 * 16-bit PCM feed pf_byte); XE10A.COM is built without this file and stays the binary of the XAUTO
 * audio captures. tools/hwprobe/xe10t/xauto_audio.py measures each section from the recording
 * between the step's markers; tools/hwprobe/xe10t/README.md "XE10B.COM" is the run sheet.
 *
 *   XE10B /FRESH /MARK=nn [/LEAVE]   the as-found PCM attenuation and SSG register 7 (first touch)
 *   XE10B /SSGLAW /MARK=nn           SSG fixed volumes 15..0, channel balance
 *   XE10B /A460 /MARK=nn             0xA460 <- 02, 03 while FM, SSG and PCM play
 *   XE10B /HF /MARK=nn               FM, SSG and PCM above 10 kHz; PCM images at rate indexes 4-7
 *   XE10B /HEADRM /MARK=nn           the analog sum's ceiling: PCM + 1/2/4/6 FM channels (+ SSG)
 *   XE10B /PRESC                     Timer A's period after 0x2D/0x2E/0x2F (silent)
 *
 * THE SCRIPTS. Every row is a script of sec_audk.inc's four-byte ops (OPW, OPAT, OPMK, OPSUB,
 * OPOPEN) plus these: LX (an extension-bank write, 0x18C/0x18E), LPCM (the -86 PCM: a 64-frame
 * 16-bit stereo sine at a stride of the 256-entry table, >> shift, on the channels of a mask, at
 * a rate index of 0xA468 bits 2:0; 0xA466 <- the LATT value unless the row says not to write it),
 * LPSTOP, LOUT (a port write and its read-back, kept for the row's rb=), LATT. While the PCM plays,
 * OPAT keeps feeding it (bit 7 of 0xA466 read before every byte, as sec_audk.inc's feed). Marks:
 * on (0), off (1), m2-m5.
 * Row: `X <SEC> <tag> t= on= off= end= [m2= m3= m4=] [rb=v,v,v] [wr= full= empty= dac=] a460=`.
 * The FM reference REF (channel 1, ALG 7, slot 1 at TL 0, 440.1 Hz, 1.0 s: sec_audk.inc ev_bref,
 * XAUTO AUDBEEP's BREF) runs between the rows of every recorded section, so every level is read
 * against FM in the same take.
 *
 * FRESH (todo/audio/pcm86-reset-values.md, the SSG register-7 power-up seed). Before any write: STATE
 * FRESH (0xA460, 0xA466 status, 0xA468, 0xA46A, SSG registers 00-0F). Then, before au_open:
 * R7 (SSG channel A at TP 284, 439.4 Hz: registers 0, 1 and 8 <- 0F only; no register 7 or 6 write;
 * 1.0 s) and PAF (the PCM, 689 Hz full scale, 0xA46A <- 30, 0xA466 NOT written; 1.0 s). Then
 * au_open (0xA466 <- 00, A0) and PA0, PA8 (0xA466 A0, A8), REF, S7T (register 7 <- 3E: tone A), S7N
 * (register 7 <- 36: tone and noise A, the noise period as found), PA0, REF; RESTORE puts back the
 * STATE FRESH reads. /LEAVE (after MARKE) writes 0xA466 <- A8 and SSG register 7 <- 38 and reads
 * the register back: the next boot's FRESH (after RBOOT /Y, the 0xF0 reset) shows whether either
 * survives a software reboot.
 *
 * SSGLAW (the SSG DAC law the core takes from the die table, `tb_pc9821_opna_ssg_law`). SSG channel A, TP 284, register 7 <- 3E, fixed volume v for 1.0 s: A15..A00,
 * A00..A15, A15 B15 C15 (channels B and C at the same TP) three times, then A08 A02 A12 A01 A04;
 * REF between the blocks.
 *
 * A460 (the 0xA460 latch's bits 1:0). FM channel 1 (TL 0, 440.1 Hz), SSG A (TP 350, 356.6 Hz, volume
 * 15) and the PCM (689 Hz at >> 1, 0xA466 A0) together for 4.0 s; A460W writes 0xA460 <- 02 at 1.0
 * s (m2), 03 at 2.0 s (m3), the as-found byte at 3.0 s (m4), each read back (rb=); A460C the same
 * marks without the writes. 0xA460 is left as found.
 *
 * HF (`docs/dev/pc9821-port-status.md` "The -86's output"). FM channel 1 at TL 0 at 1, 5, 8, 10, 12, 14, 16, 18, 20
 * kHz (FMxxK: MULTI 1-4, block 5/7), SSG A at volume 15 at TP 284 125 25 12 10 9 8 7 6 (STnnn), the
 * PCM at rate index 0 at strides 04 10 40 50 60 68 70 (P0Sxx: 689 Hz .. 19.3 kHz), at rate indexes
 * 4-7 at stride 10 (P4S10-P7S10: fs/16, the images at k fs +- fs/16), up then down.
 *
 * HEADRM (todo/audio/pcm86-headroom.md). The extension opened (0xA460 bit 0) and 0x29 <- 80 (FM
 * channels 4-6); the six FM channels set up alike (ALG 7, slot 1 at TL 0, 440.1 Hz) and keyed on
 * back to back (in phase); SSG A TP 350 volume 15; the PCM 689 Hz full scale at A0. Rows: REF (F1),
 * F2, F4, F6, P, S, PF1, PF2, PF4, PF6, PF6S (the PCM with n FM channels, then with the SSG), up,
 * down, up. At the close 0x29 <- 00 (PCMVOL3's ending) and FM channels 3-6 at TL 7F.
 *
 * PRESC (the YM2608 prescaler, docs/dev/opna-vendoring.md). Silent. Timer A at 256 counts (0x24 <- C0, 0x25 <- 00),
 * eight trials, ARTIC ticks from the 0x27 <- 15 write to status bit 0: AF as found, then after the
 * writes (select and a data byte 00) 2D; 2D 2E; 2D 2F; 2D 2E 2F; 2D 2F 2E; END 2D (the reset
 * setting, the last). Row: `X PRESC <tag> t= n= min= max= sum= tmo=`.
 *
 * SAFETY. As sec_audk.inc: no disk access but the capture, no key; IRQ 12 masked; every source
 * silenced between rows; au_close puts back the slave IMR, 0xA460, 0xA468, 0xA46A, SSG registers
 * 00-0D and writes 0xA466 00, A0 - except /LEAVE, which leaves 0xA466 select 101 at 8 and register
 * 7 at 38 for the next boot (the kit reboots after it).
 */
    .equ OP_X,      7
    .equ OP_LPCM,   8
    .equ OP_PSTOP,  9
    .equ OP_OUT,    10
    .equ OP_ATT,    11
    .ifdef LGE
    .equ OP_UE0,    12                  /* sec_aude.inc's ops from here */
    .endif
    .equ LV_NOATT,  0x80
    .equ PR_NA_HI,  0xC0                /* Timer A 1024 - 256: 0x24 <- C0, 0x25 <- 00 */
    .equ PR_TRIALS, 8
    .equ PR_TMO,    30720               /* 100 ms */

    .macro LX r, v
    .byte OP_X, \r, \v, 0
    .endm
/* the PCM: stride, shift, channel mask (1 L, 2 R), rate index (+ LV_NOATT: no 0xA466 write) */
    .macro LPCM stride, shift, chm, rate
    .byte OP_LPCM, \stride, ((\chm) << 4) | (\shift), \rate
    .endm
    .macro LPSTOP
    .byte OP_PSTOP, 0, 0, 0
    .endm
/* a port write and its read-back; value FF to 0xA460 writes the as-found byte */
    .macro LOUT port, v
    .byte OP_OUT, \v
    .word \port
    .endm
    .macro LATT v
    .byte OP_ATT, \v, 0, 0
    .endm
/* one FM channel (base bank op OP_W, extension bank OP_X; o = 0-2): ALG 7, slot 1 at TL tl,
 * AR 31, RR 15, MULTI mul, slots 2-4 at TL 7F, L+R */
    .macro FMCH op, o, blk=4, fn=1040, tl=0, mul=1
    .byte \op, 0x30 + \o, \mul, 0
    .byte \op, 0x34 + \o, 0x01, 0
    .byte \op, 0x38 + \o, 0x01, 0
    .byte \op, 0x3C + \o, 0x01, 0
    .byte \op, 0x40 + \o, \tl, 0
    .byte \op, 0x44 + \o, 0x7F, 0
    .byte \op, 0x48 + \o, 0x7F, 0
    .byte \op, 0x4C + \o, 0x7F, 0
    .byte \op, 0x50 + \o, 0x1F, 0
    .byte \op, 0x60 + \o, 0x00, 0
    .byte \op, 0x70 + \o, 0x00, 0
    .byte \op, 0x80 + \o, 0x0F, 0
    .byte \op, 0x90 + \o, 0x00, 0
    .byte \op, 0xB0 + \o, 0x07, 0
    .byte \op, 0xB4 + \o, 0xC0, 0
    .byte \op, 0xA4 + \o, ((\blk) << 3) | ((\fn) >> 8), 0
    .byte \op, 0xA0 + \o, (\fn) & 0xFF, 0
    .endm

nm_fresh:   .asciz "FRESH"
nm_leave:   .asciz "LEAVE"
nm_ssglaw:  .asciz "SSGLAW"
nm_a460:    .asciz "A460"
nm_hf:      .asciz "HF"
nm_headrm:  .asciz "HEADRM"
nm_presc:   .asciz "PRESC"
tc_fresh:   .asciz "before any write: OPNA 00 01 08 (SSG A), 0xA468 0xA46A 0xA46C (no 0xA466); then as /SSGLAW, 0xA466 A0 A8; IMR_S bit 4"
tc_leave:   .asciz "0xA466 <- A8, SSG 07 <- 38 (left for the next boot)"
tc_lv:      .asciz "OPNA 0x188/0x18A FM ch1, SSG A-C; -86 PCM 0xA466 0xA468 0xA46A 0xA46C; IMR_S bit 4"
tc_a460:    .asciz "0xA460 <- 02 03 as found (read back); OPNA FM ch1, SSG A; -86 PCM; IMR_S bit 4"
tc_headrm:  .asciz "0xA460 bit 0; OPNA 0x29 <- 80 then 00, FM ch1-6, SSG A; -86 PCM; IMR_S bit 4"
tc_presc:   .asciz "OPNA 0x2D 0x2E 0x2F (left at 0x2D), timer A 0x24 0x25 0x27; IMR_S bit 4"
lv_k_rb:    .asciz "rb"
lv_k_dac:   .asciz "dac"
lv_k_m4:    .asciz "m4"
lv_k_m5:    .asciz "m5"
pr_k_n:     .asciz "n"
pr_k_min:   .asciz "min"
pr_k_max:   .asciz "max"
pr_k_sum:   .asciz "sum"

/* ======================================================================== the script engine */
/* lv_wait: until au time EAX, feeding the PCM while it plays */
lv_wait:
    cmp     byte ptr [lv_pon], 0
    jne     1f
    jmp     au_until
1:  mov     dword ptr [lv_tgt], eax
    push    cx
2:  call    wd_check
    call    au_now
    cmp     eax, dword ptr [lv_tgt]
    jae     4f
    mov     cx, 64
3:  call    pf_byte
    loop    3b
    jmp     2b
4:  pop     cx
    ret

/* lv_ms: AX = ms from the row start -> EAX = au time */
lv_ms:
    movzx   eax, ax
    imul    eax, eax, 3072
    push    edx
    push    ecx
    xor     edx, edx
    mov     ecx, 10
    div     ecx
    pop     ecx
    pop     edx
    add     eax, dword ptr [lv_t]
    ret

/* lv_build: pf_buf <- 64 frames: the sine at stride [lv_str], >> [lv_sh], on the [lv_chm] sides */
lv_build:
    pushad
    xor     di, di
    xor     bl, bl
    mov     cl, byte ptr [lv_sh]
1:  movzx   si, bl
    shl     si, 1
    mov     ax, word ptr [au_sine + si]
    sar     ax, cl
    xor     dx, dx
    test    byte ptr [lv_chm], 1
    jz      2f
    mov     dx, ax
2:  mov     byte ptr [pf_buf + di], dh
    mov     byte ptr [pf_buf + di + 1], dl
    xor     dx, dx
    test    byte ptr [lv_chm], 2
    jz      3f
    mov     dx, ax
3:  mov     byte ptr [pf_buf + di + 2], dh
    mov     byte ptr [pf_buf + di + 3], dl
    add     bl, byte ptr [lv_str]
    add     di, 4
    cmp     di, 256
    jb      1b
    popad
    ret

/* lv_pstart: stop and reset at the rate index, 0xA46A <- 30 (read back), 0xA466 <- [lv_att]
 * unless [lv_rate] bit 7, prefill, play */
lv_pstart:
    pushad
    call    lv_build
    .ifdef LGE
    call    ue_dcfill
    .endif
    mov     bl, byte ptr [lv_rate]
    and     bl, 7
    mov     dx, AU_CTL
    mov     al, bl
    out     dx, al
    or      al, 0x08
    out     dx, al
    mov     al, bl
    out     dx, al
    xor     eax, eax
    mov     dword ptr [pf_wr], eax
    mov     dword ptr [pf_full], eax
    mov     dword ptr [pf_emp], eax
    mov     byte ptr [pf_idx], al
    mov     byte ptr [pf_on], al
    mov     dx, AU_DAC
    mov     al, 0x30
    out     dx, al
    in      al, dx
    mov     byte ptr [pf_rb], al
    test    byte ptr [lv_rate], LV_NOATT
    jnz     1f
    mov     dx, AU_ST
    mov     al, byte ptr [lv_att]
    out     dx, al
1:  mov     cx, AU_PRE
2:  call    pf_byte
    jc      3f
    loop    2b
3:  mov     dx, AU_CTL
    mov     al, bl
    or      al, 0x80
    out     dx, al
    mov     byte ptr [pf_on], 1
    mov     byte ptr [lv_pon], 1
    mov     byte ptr [lv_pcm], 1
    popad
    ret

lv_pstop:
    mov     byte ptr [pf_on], 0
    mov     byte ptr [lv_pon], 0
    jmp     au_pcmstop

/* lv_script: SI = script, [lv_t] = the row start */
lv_script:
1:  mov     al, byte ptr [si]
    .ifdef LGE
    cmp     al, OP_UE0
    jb      19f
    call    ue_op
    jmp     8f
19:
    .endif
    cmp     al, OP_END
    jne     2f
    ret
2:  cmp     al, OP_W
    jne     3f
    mov     ax, word ptr [si+1]
    call    au_put
    jmp     8f
3:  cmp     al, OP_AT
    jne     4f
    mov     ax, word ptr [si+1]
    call    lv_ms
    call    lv_wait
    jmp     8f
4:  cmp     al, OP_MK
    jne     5f
    movzx   bx, byte ptr [si+1]
    shl     bx, 2
    call    au_now
    mov     dword ptr [lv_mk + bx], eax
    jmp     8f
5:  cmp     al, OP_SUB
    jne     6f
    push    si
    mov     si, word ptr [si+1]
    call    lv_script
    pop     si
    jmp     8f
6:  cmp     al, OP_OPEN
    jne     7f
    mov     byte ptr [au_x460], 1
    mov     al, byte ptr [au_a460]
    or      al, 1
    mov     dx, AU_ID
    out     dx, al
    jmp     8f
7:  cmp     al, OP_X
    jne     71f
    mov     ax, word ptr [si+1]
    call    au_putx
    jmp     8f
71: cmp     al, OP_LPCM
    jne     72f
    mov     al, byte ptr [si+1]
    mov     byte ptr [lv_str], al
    mov     al, byte ptr [si+2]
    mov     ah, al
    and     al, 0x0F
    mov     byte ptr [lv_sh], al
    shr     ah, 4
    mov     byte ptr [lv_chm], ah
    mov     al, byte ptr [si+3]
    mov     byte ptr [lv_rate], al
    call    lv_pstart
    jmp     8f
72: cmp     al, OP_PSTOP
    jne     73f
    call    lv_pstop
    jmp     8f
73: cmp     al, OP_OUT
    jne     74f
    mov     dx, word ptr [si+2]
    mov     al, byte ptr [si+1]
    cmp     dx, AU_ID
    jne     731f
    cmp     al, 0xFF
    jne     731f
    mov     al, byte ptr [au_a460]
731: out    dx, al
    in      al, dx
    movzx   bx, byte ptr [lv_nrb]
    cmp     bx, 4
    jae     8f
    mov     byte ptr [lv_rb + bx], al
    inc     byte ptr [lv_nrb]
    jmp     8f
74: cmp     al, OP_ATT
    jne     8f
    mov     al, byte ptr [si+1]
    mov     byte ptr [lv_att], al
8:  add     si, 4
    jmp     1b

/* lv_off: every source silent, FM channels 3-6 included */
lv_off:
    push    si
    call    au_off
    mov     si, offset lv_offl
    call    au_list
    mov     si, offset lv_offx
    call    au_listx
    pop     si
    ret
lv_offl:    .word 0x0428, 0x0528, 0x0628, 0x7F42, 0x7F46, 0x7F4A, 0x7F4E, 0xFFFF
lv_offx:    .word 0x7F40, 0x7F44, 0x7F48, 0x7F4C, 0x7F41, 0x7F45, 0x7F49, 0x7F4D
            .word 0x7F42, 0x7F46, 0x7F4A, 0x7F4E, 0xFFFF

/* lv_run: SI = row table (script, tag; 0 ends); [lv_raw] set: no silencing around the rows
 * (the first-touch rows of FRESH) */
lv_run:
1:  mov     ax, word ptr [si]
    test    ax, ax
    jnz     11f
    ret
11: push    si
    call    au_kick
    cmp     byte ptr [lv_raw], 0
    jne     12f
    call    lv_off
12: call    au_now
    mov     dword ptr [lv_t], eax
    mov     di, offset lv_mk
    mov     cx, 6
    mov     eax, 0xFFFFFFFF
13: mov     dword ptr [di], eax
    add     di, 4
    loop    13b
    mov     byte ptr [lv_nrb], 0
    mov     byte ptr [lv_pcm], 0
    mov     si, word ptr [si]
    call    lv_script
    .ifdef LGE
    call    ue_rowend
    .endif
    cmp     byte ptr [lv_pon], 0
    je      14f
    call    lv_pstop
14: mov     dx, AU_ID
    in      al, dx
    mov     byte ptr [ev_x], al
    cmp     byte ptr [lv_raw], 0
    jne     2f
    call    lv_off
    cmp     byte ptr [au_x460], 0
    je      2f
    mov     dx, AU_ID
    mov     al, byte ptr [au_a460]
    out     dx, al
2:  call    au_now
    mov     dword ptr [lv_e], eax
    pop     si
    push    si
    mov     si, word ptr [si+2]
    mov     eax, dword ptr [lv_t]
    call    au_row
    mov     ebx, dword ptr [lv_t]
    mov     eax, dword ptr [lv_mk]
    mov     si, offset au_k_on
    call    au_rel
    mov     eax, dword ptr [lv_mk+4]
    mov     si, offset au_k_off
    call    au_rel
    mov     eax, dword ptr [lv_e]
    mov     si, offset au_k_end
    call    au_rel
    mov     di, 8
3:  mov     eax, dword ptr [lv_mk + di]
    cmp     eax, 0xFFFFFFFF
    je      4f
    mov     si, word ptr [lv_mkn + di - 8]
    call    au_rel
4:  add     di, 4
    cmp     di, 24
    jb      3b
    cmp     byte ptr [lv_nrb], 0
    je      6f
    PS      " rb="
    xor     bx, bx
5:  test    bx, bx
    jz      51f
    mov     al, ','
    call    out_c
51: mov     al, byte ptr [lv_rb + bx]
    call    out_x2
    inc     bx
    cmp     bl, byte ptr [lv_nrb]
    jb      5b
6:  cmp     byte ptr [lv_pcm], 0
    je      7f
    mov     eax, dword ptr [pf_wr]
    mov     si, offset au_k_wr
    call    out_kd
    mov     eax, dword ptr [pf_full]
    mov     si, offset au_k_full
    call    out_kd
    mov     eax, dword ptr [pf_emp]
    mov     si, offset au_k_emp
    call    out_kd
    PS      " dac="
    mov     al, byte ptr [pf_rb]
    call    out_x2
7:  PS      " a460="
    mov     al, byte ptr [ev_x]
    call    out_x2
    call    out_nl
    mov     eax, dword ptr [lv_e]
    add     eax, AU_GAP
    call    au_until
    pop     si
    add     si, 4
    jmp     1b
lv_mkn:     .word ev_k_m2, 0, ev_k_m3, 0, lv_k_m4, 0, lv_k_m5, 0

/* lv_sec: SI = name, BX = row table: a recorded section of rows */
lv_sec:
    mov     word ptr [lv_tab], bx
    mov     eax, WD_10S
    mov     bx, offset lv_exit
    call    sec_begin
    mov     byte ptr [lv_raw], 0
    call    au_open
    jc      lv_exit
    mov     si, word ptr [lv_tab]
    call    lv_run
lv_exit:
    call    sec_disarm
    call    lv_close
    call    sec_end
    ret

/* lv_close: the PCM stopped, FM channels 3-6 silent, 0x29 <- 00 when HEADRM set it, au_close */
lv_close:
    cmp     byte ptr [au_opn], 0
    je      2f
    call    lv_pstop
    cmp     byte ptr [lv_29], 0
    je      1f
    mov     byte ptr [lv_29], 0
    mov     al, byte ptr [au_a460]
    or      al, 1
    mov     dx, AU_ID
    out     dx, al
    call    lv_off
    mov     ax, 0x0029
    call    au_put
    mov     dx, AU_ID
    mov     al, byte ptr [au_a460]
    out     dx, al
1:  call    au_close
2:  mov     byte ptr [lv_29], 0
    ret

sec_ssglaw:
    mov     si, offset nm_ssglaw
    mov     bx, offset lv_tabs
    jmp     lv_sec
sec_a460:
    mov     si, offset nm_a460
    mov     bx, offset lv_taba
    jmp     lv_sec
sec_hf:
    mov     si, offset nm_hf
    mov     bx, offset lv_tabh
    jmp     lv_sec
sec_headrm:
    mov     byte ptr [lv_29], 1
    mov     si, offset nm_headrm
    mov     bx, offset lv_tabr
    jmp     lv_sec

/* ======================================================================== FRESH, LEAVE */
sec_fresh:
    mov     si, offset nm_fresh
    mov     eax, WD_10S
    mov     bx, offset fr_exit
    call    sec_begin
    mov     byte ptr [fr_dirty], 0
    cmp     byte ptr [artic_dead], 0
    je      1f
    mov     si, offset au_s_dead
    call    skip_line
    jmp     fr_exit
1:  mov     dx, 0x188
    in      al, dx
    cmp     al, 0xFF
    jne     2f
    mov     si, offset au_s_absent
    call    skip_line
    jmp     fr_exit
2:  mov     byte ptr [fr_st], al
    mov     dx, AU_ID
    in      al, dx
    mov     byte ptr [fr_rd], al
    mov     dx, AU_ST
    in      al, dx
    mov     byte ptr [fr_rd+1], al
    mov     dx, AU_CTL
    in      al, dx
    mov     byte ptr [fr_rd+2], al
    mov     dx, AU_DAC
    in      al, dx
    mov     byte ptr [fr_rd+3], al
    xor     bx, bx
3:  mov     al, bl
    call    au_get
    mov     byte ptr [fr_ssg + bx], al
    inc     bx
    cmp     bx, 16
    jb      3b
    mov     si, offset k_STATE
    call    info_start
    PS      "f_st188="
    mov     al, byte ptr [fr_st]
    call    out_x2
    PS      " f_a460="
    mov     al, byte ptr [fr_rd]
    call    out_x2
    PS      " f_a466="
    mov     al, byte ptr [fr_rd+1]
    call    out_x2
    PS      " f_a468="
    mov     al, byte ptr [fr_rd+2]
    call    out_x2
    PS      " f_a46a="
    mov     al, byte ptr [fr_rd+3]
    call    out_x2
    PS      " f_ssg="
    xor     bx, bx
4:  mov     al, byte ptr [fr_ssg + bx]
    call    out_x2
    inc     bx
    cmp     bx, 16
    jb      4b
    call    out_nl
    call    out_flush
    call    au_init
    mov     byte ptr [fr_dirty], 1
    mov     byte ptr [lv_raw], 1
    mov     si, offset fr_tab0
    call    lv_run
    mov     byte ptr [lv_raw], 0
    mov     byte ptr [fr_dirty], 0
    call    au_open
    jc      fr_exit
    /* the restore puts back the first touch, not the state R7/PAF left for au_open to save */
    mov     al, byte ptr [fr_rd]
    mov     byte ptr [au_a460], al
    mov     al, byte ptr [fr_rd+2]
    mov     byte ptr [au_a468], al
    mov     al, byte ptr [fr_rd+3]
    mov     byte ptr [au_a46a], al
    xor     bx, bx
5:  mov     al, byte ptr [fr_ssg + bx]
    mov     byte ptr [au_ssg + bx], al
    inc     bx
    cmp     bx, 14
    jb      5b
    mov     al, byte ptr [fr_ssg + 7]
    mov     byte ptr [au_r7], al
    mov     si, offset fr_tab1
    call    lv_run
fr_exit:
    call    sec_disarm
    cmp     byte ptr [fr_dirty], 0
    je      1f
    call    lv_pstop
    mov     ax, 0x0008
    call    au_put
    mov     byte ptr [fr_dirty], 0
    mov     byte ptr [lv_raw], 0
1:  call    lv_close
    call    sec_end
    ret

sec_leave:
    mov     si, offset nm_leave
    mov     eax, WD_10S
    mov     bx, offset le_exit
    call    sec_begin
    mov     dx, 0x188
    in      al, dx
    cmp     al, 0xFF
    jne     1f
    mov     si, offset au_s_absent
    call    skip_line
    jmp     le_exit
1:  call    au_init
    mov     al, 0x07
    call    au_get
    mov     byte ptr [au_r7], al
    mov     byte ptr [fr_rd], al
    mov     dx, AU_ST
    mov     al, 0xA8
    out     dx, al
    mov     ax, 0x3807
    call    au_put
    mov     al, 0x07
    call    au_get
    mov     byte ptr [fr_rd+1], al
    mov     si, offset nm_leave
    call    au_now
    call    au_row
    PS      " a466=A8 r07was="
    mov     al, byte ptr [fr_rd]
    call    out_x2
    PS      " r07="
    mov     al, byte ptr [fr_rd+1]
    call    out_x2
    call    out_nl
le_exit:
    call    sec_disarm
    call    sec_end
    ret

/* ======================================================================== PRESC */
/* pr_ta: Timer A at 256 counts, PR_TRIALS trials -> pr_min, pr_max, pr_sum, pr_tmo (ARTIC) */
pr_ta:
    pushad
    mov     dword ptr [pr_min], 0xFFFFFFFF
    xor     eax, eax
    mov     dword ptr [pr_max], eax
    mov     dword ptr [pr_sum], eax
    mov     word ptr [pr_tmo], ax
    mov     cx, PR_TRIALS
1:  push    cx
    call    wd_check
    cli
    mov     ax, 0x3027
    call    au_put
    mov     ax, (PR_NA_HI << 8) | 0x24
    call    au_put
    mov     ax, 0x0025
    call    au_put
    mov     dx, 0x188
    mov     al, 0x27
    out     dx, al
    call    au_busy
    call    artic_read
    mov     edi, eax
    mov     dx, 0x18A
    mov     al, 0x15
    out     dx, al
    mov     dx, 0x188
2:  in      al, dx
    test    al, 0x01
    jnz     3f
    call    artic_read
    sub     eax, edi
    and     eax, 0x00FFFFFF
    cmp     eax, PR_TMO
    jb      2b
    inc     word ptr [pr_tmo]
    jmp     4f
3:  call    artic_read
    sub     eax, edi
    and     eax, 0x00FFFFFF
    add     dword ptr [pr_sum], eax
    cmp     eax, dword ptr [pr_min]
    jae     31f
    mov     dword ptr [pr_min], eax
31: cmp     eax, dword ptr [pr_max]
    jbe     4f
    mov     dword ptr [pr_max], eax
4:  mov     ax, 0x3027
    call    au_put
    sti
    pop     cx
    dec     cx
    jnz     1b
    popad
    ret

sec_presc:
    mov     si, offset nm_presc
    mov     eax, WD_10S
    mov     bx, offset pr_exit
    call    sec_begin
    mov     byte ptr [pr_dirty], 0
    call    au_open
    jc      pr_exit
    mov     si, offset pr_tab
1:  mov     ax, word ptr [si]
    test    ax, ax
    jz      pr_exit
    mov     word ptr [pr_tag], ax
    add     si, 2
    call    au_kick
2:  lodsb
    test    al, al
    jz      3f
    mov     byte ptr [pr_dirty], 1
    xor     ah, ah
    call    au_put
    jmp     2b
3:  push    si
    call    au_now
    mov     dword ptr [lv_t], eax
    call    pr_ta
    mov     si, word ptr [pr_tag]
    mov     eax, dword ptr [lv_t]
    call    au_row
    mov     eax, PR_TRIALS
    mov     si, offset pr_k_n
    call    out_kd
    mov     eax, dword ptr [pr_min]
    mov     si, offset pr_k_min
    call    out_kd
    mov     eax, dword ptr [pr_max]
    mov     si, offset pr_k_max
    call    out_kd
    mov     eax, dword ptr [pr_sum]
    mov     si, offset pr_k_sum
    call    out_kd
    movzx   eax, word ptr [pr_tmo]
    mov     si, offset au_k_tmo
    call    out_kd
    call    out_nl
    pop     si
    jmp     1b
pr_exit:
    call    sec_disarm
    cmp     byte ptr [pr_dirty], 0
    je      1f
    mov     ax, 0x002D
    call    au_put
    mov     ax, 0x3027
    call    au_put
1:  call    au_close
    call    sec_end
    ret

/* the rows: tag, then the registers written (select, data 00), 0 ends; a 0 tag ends the table */
pr_tab:
    .word   pr_t_af
    .byte   0
    .word   pr_t_2d
    .byte   0x2D, 0
    .word   pr_t_2e
    .byte   0x2D, 0x2E, 0
    .word   pr_t_2f
    .byte   0x2D, 0x2F, 0
    .word   pr_t_2ef
    .byte   0x2D, 0x2E, 0x2F, 0
    .word   pr_t_2fe
    .byte   0x2D, 0x2F, 0x2E, 0
    .word   pr_t_end
    .byte   0x2D, 0
    .word   0
pr_t_af:    .asciz "AF"
pr_t_2d:    .asciz "P2D"
pr_t_2e:    .asciz "P2E"
pr_t_2f:    .asciz "P2F"
pr_t_2ef:   .asciz "P2EF"
pr_t_2fe:   .asciz "P2FE"
pr_t_end:   .asciz "END"

/* ======================================================================== the scripts */
/* REF: the FM reference, channel 1 slot 1 at TL 0, 440.1 Hz, 1.0 s */
lv_ref:
    OPSUB ev_fmbase
    FMCH OP_W, 0
    KON
    OPAT 1000
    KOFF
    OPAT 1050
    OPEND

/* SSG channel ch (0-2) at TP tp, volume v, alone */
    .macro SSGV name, ch, v, tp=284
lv_\name:
    OPW 0x00+2*(\ch), (\tp)&0xFF
    OPW 0x01+2*(\ch), (\tp)>>8
    OPW 0x07, 0x3F&~(1<<(\ch))
    OPW 0x08+(\ch), \v
    OPMK 0
    OPAT 1000
    OPW 0x08+(\ch), 0x00
    OPMK 1
    OPAT 1050
    OPEND
    .endm
    SSGV a15, 0, 15
    SSGV a14, 0, 14
    SSGV a13, 0, 13
    SSGV a12, 0, 12
    SSGV a11, 0, 11
    SSGV a10, 0, 10
    SSGV a09, 0, 9
    SSGV a08, 0, 8
    SSGV a07, 0, 7
    SSGV a06, 0, 6
    SSGV a05, 0, 5
    SSGV a04, 0, 4
    SSGV a03, 0, 3
    SSGV a02, 0, 2
    SSGV a01, 0, 1
    SSGV a00, 0, 0
    SSGV b15, 1, 15
    SSGV c15, 2, 15
    SSGV hs, 0, 15, 350

/* the PCM alone: stride, shift, rate (+ LV_NOATT) */
    .macro PCMR name, str, sh, rate
lv_\name:
    LPCM \str, \sh, 3, \rate
    OPMK 0
    OPAT 1000
    LPSTOP
    OPMK 1
    OPAT 1050
    OPEND
    .endm
    PCMR paf, 4, 0, LV_NOATT
lv_pa0:
    LATT 0xA0
    LPCM 4, 0, 3, 0
    OPMK 0
    OPAT 1000
    LPSTOP
    OPMK 1
    OPAT 1050
    OPEND
lv_pa8:
    LATT 0xA8
    LPCM 4, 0, 3, 0
    OPMK 0
    OPAT 1000
    LPSTOP
    OPMK 1
    OPAT 1050
    LATT 0xA0
    OPEND
/* R7: registers 0, 1, 8 only */
lv_r7:
    OPW 0x00, 284&0xFF
    OPW 0x01, 284>>8
    OPW 0x08, 0x0F
    OPMK 0
    OPAT 1000
    OPW 0x08, 0x00
    OPMK 1
    OPAT 1050
    OPEND
    .macro SSGMIX name, r7
lv_\name:
    OPW 0x00, 284&0xFF
    OPW 0x01, 284>>8
    OPW 0x07, \r7
    OPW 0x08, 0x0F
    OPMK 0
    OPAT 1000
    OPW 0x08, 0x00
    OPMK 1
    OPAT 1050
    OPEND
    .endm
    SSGMIX s7t, 0x3E
    SSGMIX s7n, 0x36

/* A460: FM channel 1, SSG A (TP 350, 15), the PCM at >> 1 together for 4 s; w = 1: the writes */
    .macro A460S name, w
lv_\name:
    OPSUB ev_fmbase
    FMCH OP_W, 0
    OPW 0x00, 350&0xFF
    OPW 0x01, 350>>8
    OPW 0x07, 0x3E
    LATT 0xA0
    LPCM 4, 1, 3, 0
    OPW 0x08, 0x0F
    KON
    OPAT 1000
    .if \w
    LOUT AU_ID, 0x02
    .endif
    OPMK 2
    OPAT 2000
    .if \w
    LOUT AU_ID, 0x03
    .endif
    OPMK 3
    OPAT 3000
    .if \w
    LOUT AU_ID, 0xFF
    .endif
    OPMK 4
    OPAT 4000
    KOFF
    OPW 0x08, 0x00
    LPSTOP
    OPAT 4050
    OPEND
    .endm
    A460S a460w, 1
    A460S a460c, 0

/* HF: FM channel 1 at MULTI mul, block blk, F-NUM fn */
    .macro FMHF name, mul, blk, fn
lv_\name:
    OPSUB ev_fmbase
    FMCH OP_W, 0, \blk, \fn, 0, \mul
    KON
    OPAT 1000
    KOFF
    OPAT 1050
    OPEND
    .endm
    FMHF fm01k, 1, 5, 1182
    FMHF fm05k, 1, 7, 1477
    FMHF fm08k, 2, 7, 1182
    FMHF fm10k, 2, 7, 1477
    FMHF fm12k, 3, 7, 1182
    FMHF fm14k, 3, 7, 1379
    FMHF fm16k, 4, 7, 1182
    FMHF fm18k, 4, 7, 1329
    FMHF fm20k, 4, 7, 1477
    SSGV st284, 0, 15, 284
    SSGV st125, 0, 15, 125
    SSGV st025, 0, 15, 25
    SSGV st012, 0, 15, 12
    SSGV st010, 0, 15, 10
    SSGV st009, 0, 15, 9
    SSGV st008, 0, 15, 8
    SSGV st007, 0, 15, 7
    SSGV st006, 0, 15, 6
    .macro PCMH name, str, rate
lv_\name:
    LATT 0xA0
    LPCM \str, 0, 3, \rate
    OPMK 0
    OPAT 1000
    LPSTOP
    OPMK 1
    OPAT 1050
    OPEND
    .endm
    PCMH p0s04, 0x04, 0
    PCMH p0s10, 0x10, 0
    PCMH p0s40, 0x40, 0
    PCMH p0s50, 0x50, 0
    PCMH p0s60, 0x60, 0
    PCMH p0s68, 0x68, 0
    PCMH p0s70, 0x70, 0
    PCMH p4s10, 0x10, 4
    PCMH p5s10, 0x10, 5
    PCMH p6s10, 0x10, 6
    PCMH p7s10, 0x10, 7

/* HEADRM: the six channels' set-up (extension open, 0x29 <- 80), then the keys of a row */
lv_hr6:
    OPOPEN
    OPW 0x29, 0x80
    OPSUB ev_fmbase
    FMCH OP_W, 0
    FMCH OP_W, 1
    FMCH OP_W, 2
    FMCH OP_X, 0
    FMCH OP_X, 1
    FMCH OP_X, 2
    OPW 0x00, 350&0xFF
    OPW 0x01, 350>>8
    OPW 0x07, 0x3E
    LATT 0xA0
    OPEND
    .macro KEYIF k
    .if \k
    OPW 0x28, \k
    .endif
    .endm
/* a HEADRM row: n FM channels (key bytes k1..k6, 0 = none), the PCM (p), the SSG (s) */
    .macro HRROW name, p, s, k1=0, k2=0, k3=0, k4=0, k5=0, k6=0
lv_\name:
    OPSUB lv_hr6
    .if \p
    LPCM 4, 0, 3, 0
    .endif
    .if \s
    OPW 0x08, 0x0F
    .endif
    KEYIF \k1
    KEYIF \k2
    KEYIF \k3
    KEYIF \k4
    KEYIF \k5
    KEYIF \k6
    OPMK 0
    OPAT 1000
    OPW 0x28, 0x00
    OPW 0x28, 0x01
    OPW 0x28, 0x02
    OPW 0x28, 0x04
    OPW 0x28, 0x05
    OPW 0x28, 0x06
    OPW 0x08, 0x00
    LPSTOP
    OPMK 1
    OPAT 1050
    OPEND
    .endm
    HRROW hf1, 0, 0, 0xF0
    HRROW hf2, 0, 0, 0xF0, 0xF1
    HRROW hf4, 0, 0, 0xF0, 0xF1, 0xF2, 0xF4
    HRROW hf6, 0, 0, 0xF0, 0xF1, 0xF2, 0xF4, 0xF5, 0xF6
    HRROW hp, 1, 0
    HRROW hss, 0, 1
    HRROW hpf1, 1, 0, 0xF0
    HRROW hpf2, 1, 0, 0xF0, 0xF1
    HRROW hpf4, 1, 0, 0xF0, 0xF1, 0xF2, 0xF4
    HRROW hpf6, 1, 0, 0xF0, 0xF1, 0xF2, 0xF4, 0xF5, 0xF6
    HRROW hpf6s, 1, 1, 0xF0, 0xF1, 0xF2, 0xF4, 0xF5, 0xF6

/* ======================================================================== the row tables */
fr_tab0:
    EVSEG R7, lv_r7
    EVSEG PAF, lv_paf
    .word 0
fr_tab1:
    EVSEG PA0, lv_pa0
    EVSEG PA8, lv_pa8
    EVSEG REF, lv_ref
    EVSEG S7T, lv_s7t
    EVSEG S7N, lv_s7n
    EVSEG PA0, lv_pa0
    EVSEG REF, lv_ref
    .word 0
lv_tabs:
    EVSEG REF, lv_ref
    EVSEG A15, lv_a15
    EVSEG A14, lv_a14
    EVSEG A13, lv_a13
    EVSEG A12, lv_a12
    EVSEG A11, lv_a11
    EVSEG A10, lv_a10
    EVSEG A09, lv_a09
    EVSEG A08, lv_a08
    EVSEG A07, lv_a07
    EVSEG A06, lv_a06
    EVSEG A05, lv_a05
    EVSEG A04, lv_a04
    EVSEG A03, lv_a03
    EVSEG A02, lv_a02
    EVSEG A01, lv_a01
    EVSEG A00, lv_a00
    EVSEG REF, lv_ref
    EVSEG A00, lv_a00
    EVSEG A01, lv_a01
    EVSEG A02, lv_a02
    EVSEG A03, lv_a03
    EVSEG A04, lv_a04
    EVSEG A05, lv_a05
    EVSEG A06, lv_a06
    EVSEG A07, lv_a07
    EVSEG A08, lv_a08
    EVSEG A09, lv_a09
    EVSEG A10, lv_a10
    EVSEG A11, lv_a11
    EVSEG A12, lv_a12
    EVSEG A13, lv_a13
    EVSEG A14, lv_a14
    EVSEG A15, lv_a15
    EVSEG REF, lv_ref
    EVSEG A15, lv_a15
    EVSEG B15, lv_b15
    EVSEG C15, lv_c15
    EVSEG A15, lv_a15
    EVSEG B15, lv_b15
    EVSEG C15, lv_c15
    EVSEG A15, lv_a15
    EVSEG B15, lv_b15
    EVSEG C15, lv_c15
    EVSEG A15, lv_a15
    EVSEG REF, lv_ref
    EVSEG A08, lv_a08
    EVSEG A02, lv_a02
    EVSEG A12, lv_a12
    EVSEG A01, lv_a01
    EVSEG A04, lv_a04
    EVSEG REF, lv_ref
    .word 0
lv_taba:
    EVSEG REF, lv_ref
    EVSEG A460C, lv_a460c
    EVSEG A460W, lv_a460w
    EVSEG A460W, lv_a460w
    EVSEG A460C, lv_a460c
    EVSEG A460W, lv_a460w
    EVSEG A460C, lv_a460c
    EVSEG REF, lv_ref
    .word 0
lv_tabh:
    EVSEG REF, lv_ref
    EVSEG FM01K, lv_fm01k
    EVSEG FM05K, lv_fm05k
    EVSEG FM08K, lv_fm08k
    EVSEG FM10K, lv_fm10k
    EVSEG FM12K, lv_fm12k
    EVSEG FM14K, lv_fm14k
    EVSEG FM16K, lv_fm16k
    EVSEG FM18K, lv_fm18k
    EVSEG FM20K, lv_fm20k
    EVSEG REF, lv_ref
    EVSEG ST284, lv_st284
    EVSEG ST125, lv_st125
    EVSEG ST025, lv_st025
    EVSEG ST012, lv_st012
    EVSEG ST010, lv_st010
    EVSEG ST009, lv_st009
    EVSEG ST008, lv_st008
    EVSEG ST007, lv_st007
    EVSEG ST006, lv_st006
    EVSEG REF, lv_ref
    EVSEG P0S04, lv_p0s04
    EVSEG P0S10, lv_p0s10
    EVSEG P0S40, lv_p0s40
    EVSEG P0S50, lv_p0s50
    EVSEG P0S60, lv_p0s60
    EVSEG P0S68, lv_p0s68
    EVSEG P0S70, lv_p0s70
    EVSEG P4S10, lv_p4s10
    EVSEG P5S10, lv_p5s10
    EVSEG P6S10, lv_p6s10
    EVSEG P7S10, lv_p7s10
    EVSEG REF, lv_ref
    EVSEG P7S10, lv_p7s10
    EVSEG P6S10, lv_p6s10
    EVSEG P5S10, lv_p5s10
    EVSEG P4S10, lv_p4s10
    EVSEG P0S70, lv_p0s70
    EVSEG P0S68, lv_p0s68
    EVSEG P0S60, lv_p0s60
    EVSEG P0S50, lv_p0s50
    EVSEG P0S40, lv_p0s40
    EVSEG P0S10, lv_p0s10
    EVSEG P0S04, lv_p0s04
    EVSEG REF, lv_ref
    EVSEG ST006, lv_st006
    EVSEG ST007, lv_st007
    EVSEG ST008, lv_st008
    EVSEG ST009, lv_st009
    EVSEG ST010, lv_st010
    EVSEG ST012, lv_st012
    EVSEG ST025, lv_st025
    EVSEG ST125, lv_st125
    EVSEG ST284, lv_st284
    EVSEG REF, lv_ref
    EVSEG FM20K, lv_fm20k
    EVSEG FM18K, lv_fm18k
    EVSEG FM16K, lv_fm16k
    EVSEG FM14K, lv_fm14k
    EVSEG FM12K, lv_fm12k
    EVSEG FM10K, lv_fm10k
    EVSEG FM08K, lv_fm08k
    EVSEG FM05K, lv_fm05k
    EVSEG FM01K, lv_fm01k
    EVSEG REF, lv_ref
    .word 0
    .macro HRPASS
    EVSEG REF, lv_hf1
    EVSEG F2, lv_hf2
    EVSEG F4, lv_hf4
    EVSEG F6, lv_hf6
    EVSEG P, lv_hp
    EVSEG S, lv_hss
    EVSEG PF1, lv_hpf1
    EVSEG PF2, lv_hpf2
    EVSEG PF4, lv_hpf4
    EVSEG PF6, lv_hpf6
    EVSEG PF6S, lv_hpf6s
    .endm
lv_tabr:
    HRPASS
    EVSEG PF6S, lv_hpf6s
    EVSEG PF6, lv_hpf6
    EVSEG PF4, lv_hpf4
    EVSEG PF2, lv_hpf2
    EVSEG PF1, lv_hpf1
    EVSEG S, lv_hss
    EVSEG P, lv_hp
    EVSEG F6, lv_hf6
    EVSEG F4, lv_hf4
    EVSEG F2, lv_hf2
    EVSEG REF, lv_hf1
    HRPASS
    .word 0

    VARS
    .p2align 2
lv_t:       .long 0
lv_e:       .long 0
lv_tgt:     .long 0
lv_mk:      .long 0, 0, 0, 0, 0, 0
pr_min:     .long 0
pr_max:     .long 0
pr_sum:     .long 0
lv_tab:     .word 0
pr_tag:     .word 0
pr_tmo:     .word 0
lv_raw:     .byte 0
lv_pon:     .byte 0
lv_pcm:     .byte 0
lv_str:     .byte 0
lv_sh:      .byte 0
lv_chm:     .byte 0
lv_rate:    .byte 0
lv_att:     .byte 0xA0
lv_nrb:     .byte 0
lv_rb:      .space 4
lv_29:      .byte 0
fr_dirty:   .byte 0
fr_st:      .byte 0
fr_rd:      .space 4
fr_ssg:     .space 16
pr_dirty:   .byte 0
    ENDVARS
