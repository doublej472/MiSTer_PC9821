/* sec_iok.inc - /IOK (XE10M.COM): I/O and memory-window access cost, the safe subset (plan K11.2
 * to K11.7). Harness rows (R lines, 1024 accesses, their own control). Reads only at ports a
 * machine capture already read (PORTS.TXT, IO.TXT, XE10T-XE10-AUDIT.TXT); an unlatched PIT
 * counter port is read an even number of times per window.
 *
 * K11.2: in al,dx at 0x02 0x0A 0x71 with the nop sweep (the spacer), in ax,dx at the same,
 *   rep insb / rep insw of 1024 at 0x0A.
 * K11.3: in eax,dx at 0x0000 0x0188 0x00A0; misaligned word and dword reads across 0x5C-0x62,
 *   0x70-0x76 and 0xA0-0xA6 (offsets 1, 2, 3).
 * K11.4: writes of their own read-back to 0x02 and 0x0A (0x02 swept), 0x77 <- F0 (a read-back
 *   command that latches nothing), 0x71 <- 00 pairs (channel 0 count 0, mode 0 put back after;
 *   channel 0 is the harness's PIT timebase, so W8_0071 is timed by its art= column alone),
 *   0x128 <- its read, 0xA468 <- its read & EF (stopped), 0xA46C <- 00 (the FIFO reset after).
 * K11.5: word reads at 0xC0000 0xD0000 0xA5000, at 0xE0000 in the digital mode (0x6A <- 00 when
 *   the 0x9A0 query says analogue, 01 after) with stores there too, and (W0P02) at 0x80000 with
 *   0x461 <- 02 (a hole: KIT2-XE10-RISKY-461.TXT reads FFFF) inside the window only, under cli,
 *   refused when the program's segment reaches 0x80000.
 * K11.6: word reads (swept) of the CG window 0xA4000 after 0xA1/0xA3 <- an ANK and a kanji code,
 *   and of 0xCC000 0xD8000 0xE8000 0xF8000 as found. Each window rereads the same 2 KiB and
 *   nothing is flushed between windows: on the Xe10 0xE8000 and 0xF8000 are L1-cacheable (the
 *   first window of ME8000/MF8000 is the slow one, docs/probes/XAUTO2-XE10-IOK.TXT), so their
 *   median is an L1 hit. HV2 adds ME8000L/MF8000L: 1024 words 16 bytes apart (16 KiB, twice
 *   the L1), every read a line fill.
 * K11.7: 512 x `inc ax` and a 256-pass `add ax,bx; loop` called far at 0xA8000 (GRCG off, page 0;
 *   the 1 KiB there saved and put back) and the same bytes in main RAM.
 */
TPL qi_set,     "mov dx, word ptr [cur_port]; mov ax, word ptr [cur_val]"
TPL qi_in8,     "in al, dx"
TPL qi_in16,    "in ax, dx"
TPL qi_in32,    "in eax, dx"
TPL qi_out8,    "out dx, al"
TPL qi_nil,     ""
TPL qi_ssb,     "push cs; pop es; mov di, SECBUF; mov dx, word ptr [cur_port]; mov cx, 1024"
TPL qi_insb,    "rep insb"
TPL qi_insw,    "rep insw"
TPL qi_rd,      "mov ax, es:[di]"
TPL qi_st,      "mov es:[di], ax"
TPL qi_adv2,    "add di, 2"
TPL qi_adv16,   "add di, 16"
TPL qi_mc0,     "mov ax, 0xC000; mov es, ax; xor di, di"
TPL qi_md0,     "mov ax, 0xD000; mov es, ax; xor di, di"
TPL qi_ma5,     "mov ax, 0xA500; mov es, ax; xor di, di"
TPL qi_me0,     "mov ax, 0xE000; mov es, ax; xor di, di"
TPL qi_me0s,    "mov ax, 0xE000; mov es, ax; xor di, di; mov ax, 0xFFFF"
TPL qi_ma4,     "mov ax, 0xA400; mov es, ax; xor di, di"
TPL qi_mcc,     "mov ax, 0xCC00; mov es, ax; xor di, di"
TPL qi_md8,     "mov ax, 0xD800; mov es, ax; xor di, di"
TPL qi_me8,     "mov ax, 0xE800; mov es, ax; xor di, di"
TPL qi_mf8,     "mov ax, 0xF800; mov es, ax; xor di, di"

    .equ QI_R8, 0
    .equ QI_R8S, 1
    .equ QI_R16, 2
    .equ QI_R32, 3
    .equ QI_W8, 4
    .equ QI_W8S, 5
    .equ QI_INSB, 6
    .equ QI_INSW, 7

qi_cases:
    CASE "R8_",   "io",   1024, 128, 8, qi_set, qi_in8,   qi_nil, qi_nil
    CASE "R8S_",  "io",   1024, 128, 8, qi_set, qi_in8,   qi_nil, qi_nil, CF_SWEEP
    CASE "R16_",  "io",   1024, 128, 8, qi_set, qi_in16,  qi_nil, qi_nil
    CASE "R32_",  "io",   1024, 128, 8, qi_set, qi_in32,  qi_nil, qi_nil
    CASE "W8_",   "io",   1024, 128, 8, qi_set, qi_out8,  qi_nil, qi_nil
    CASE "W8S_",  "io",   1024, 128, 8, qi_set, qi_out8,  qi_nil, qi_nil, CF_SWEEP
    CASE "INSB_", "io",   1024, 1,   1, qi_ssb, qi_insb,  qi_nil, qi_nil
    CASE "INSW_", "io",   1024, 1,   1, qi_ssb, qi_insw,  qi_nil, qi_nil
    ENDTAB
qi_mem:
    CASE "MC0000", "word", 1024, 128, 8, qi_mc0, qi_rd, qi_adv2, qi_nil
    CASE "MD0000", "word", 1024, 128, 8, qi_md0, qi_rd, qi_adv2, qi_nil
    CASE "MA5000", "word", 1024, 128, 8, qi_ma5, qi_rd, qi_adv2, qi_nil
    CASE "MCC000", "word", 1024, 128, 8, qi_mcc, qi_rd, qi_adv2, qi_nil, CF_SWEEP
    CASE "MD8000", "word", 1024, 128, 8, qi_md8, qi_rd, qi_adv2, qi_nil, CF_SWEEP
    CASE "ME8000", "word", 1024, 128, 8, qi_me8, qi_rd, qi_adv2, qi_nil, CF_SWEEP
    CASE "MF8000", "word", 1024, 128, 8, qi_mf8, qi_rd, qi_adv2, qi_nil, CF_SWEEP
    .ifdef HV2
    CASE "ME8000L", "word", 1024, 128, 8, qi_me8, qi_rd, qi_adv16, qi_nil
    CASE "MF8000L", "word", 1024, 128, 8, qi_mf8, qi_rd, qi_adv16, qi_nil
    .endif
    ENDTAB
qi_cg:
    CASE "MA4000", "word", 1024, 128, 8, qi_ma4, qi_rd, qi_adv2, qi_nil, CF_SWEEP
    ENDTAB
qi_e0:
    CASE "ME0000D",  "word", 1024, 128, 8, qi_me0,  qi_rd, qi_adv2, qi_nil
    CASE "ME0000DW", "word", 1024, 128, 8, qi_me0s, qi_st, qi_adv2, qi_nil
    ENDTAB
tl_iok:     .word qi_cases, qi_mem, qi_cg, qi_e0, 0
tc_iok:     .asciz "R: 02 0A 71 (8/16 bit, insb/insw), 0000 0188 00A0 (32 bit), 5D-62 71-76 A1-A6 (misaligned), memory C0000 D0000 A5000 A4000(CG) CC000 D8000 E8000 F8000 E0000(digital) 80000(0x461=02); W: 02 0A (own read) 77=F0 71=00 (ch0 mode 0 after) 128 A468 (own read) A46C=00 (FIFO reset after) A1/A3/A5 (CG code, 00 after) 6A (00, 01 after if analogue) 461 (02 in the window only) 7C=00 A6=00 A8000 (1 KiB saved and put back)"
nm_iok:     .asciz "IOK"
qi_tw0:     .asciz "W0P02"
qi_tk7a:    .asciz "K7_RAM"
qi_tk7b:    .asciz "K7_A8"
qi_tk7c:    .asciz "K7L_RAM"
qi_tk7d:    .asciz "K7L_A8"
qi_tcga:    .asciz "_ANK"
qi_tcgk:    .asciz "_KANJI"
qi_seg8:    .asciz "seg_above_80000"
qi_play:    .asciz "pcm_playing"
qi_fa:      .asciz "art"
qi_fp:      .asciz "pit"
qi_fca:     .asciz "ctl_art"
qi_fcp:     .asciz "ctl_pit"
qi_tn:      .word qi_fa, qi_fp, qi_fca, qi_fcp
qi_ncg:     .asciz "CG_CODE_A1_A3_A5"
qi_n6a:     .asciz "Q9A0_04_MODE"
qi_n461:    .asciz "P461"
qi_na8:     .asciz "A8000_1K"
qi_niow:    .asciz "IOK_DEFAULTS_7C_A6"
qi_n128:    .asciz "P128"
qi_n468:    .asciz "PA468"

/* port, case, kind (0 = the value, 1 = the port's own read AND the value), value */
    .macro QIE port, case, kind=0, val=0
    .word \port
    .byte \case, \kind
    .word \val
    .endm
qi_list:
    QIE 0x0002, QI_R8S
    QIE 0x000A, QI_R8S
    QIE 0x0071, QI_R8S
    QIE 0x0002, QI_R16
    QIE 0x000A, QI_R16
    QIE 0x0071, QI_R16
    QIE 0x000A, QI_INSB
    QIE 0x000A, QI_INSW
    QIE 0x0000, QI_R32
    QIE 0x0188, QI_R32
    QIE 0x00A0, QI_R32
    QIE 0x005D, QI_R16
    QIE 0x005F, QI_R16
    QIE 0x005D, QI_R32
    QIE 0x005E, QI_R32
    QIE 0x005F, QI_R32
    QIE 0x0071, QI_R32
    QIE 0x0072, QI_R32
    QIE 0x0073, QI_R16
    QIE 0x0073, QI_R32
    QIE 0x00A1, QI_R16
    QIE 0x00A3, QI_R16
    QIE 0x00A1, QI_R32
    QIE 0x00A2, QI_R32
    QIE 0x00A3, QI_R32
    QIE 0x0002, QI_W8S, 1, 0xFF
    QIE 0x000A, QI_W8, 1, 0xFF
    QIE 0x0077, QI_W8, 0, 0xF0
    QIE 0x0071, QI_W8, 0, 0x00
    QIE 0x0128, QI_W8, 1, 0xEF
    QIE 0xA468, QI_W8, 1, 0xEF
    QIE 0xA46C, QI_W8, 0, 0x00
    .word 0xFFFF

/* qi_run: SI = list -> one harness row per entry, the port as the tag suffix */
qi_run:
1:  mov     ax, word ptr [si]
    cmp     ax, 0xFFFF
    je      9f
    mov     word ptr [cur_port], ax
    mov     dx, ax
    mov     ax, word ptr [si+4]
    cmp     byte ptr [si+3], 0
    je      2f
    in      al, dx
    and     al, byte ptr [si+4]
    xor     ah, ah
2:  mov     word ptr [cur_val], ax
    cmp     dx, 0xA468
    je      21f
    cmp     dx, 0xA46C
    jne     22f
21: cmp     byte ptr [qi_pcmok], 0
    je      8f
22: push    si
    mov     dword ptr [tmp_name], 0
    mov     ax, dx
    xchg    al, ah
    call    hex2_to_tmp
    xchg    al, ah
    call    hex2_to_tmp
    mov     eax, dword ptr [tmp_name]
    mov     dword ptr [qi_sfx], eax
    mov     byte ptr [qi_sfx+4], 0
    mov     word ptr [tag_sfx], offset qi_sfx
    movzx   bx, byte ptr [si+2]
    shl     bx, 5
    add     bx, offset qi_cases
    mov     si, word ptr [bx+CD_TAG]
    mov     ax, dx
    call    row_mark
    mov     si, bx
    call    run_case
    pop     si
    cmp     word ptr [cur_port], 0xA46C
    jne     8f
    mov     al, byte ptr [qi_v68]
    and     al, 0x47
    or      al, 0x08
    mov     dx, 0xA468
    out     dx, al
    and     al, 0x47
    out     dx, al
8:  add     si, 6
    jmp     1b
9:  mov     word ptr [tag_sfx], 0
    ret

/* ---------------------------------------------------------------- custom timed bodies */
/* qi_time: SI = tag, BX = body, BP = control (near, in CS) -> 5 pairs under cli, a T row */
qi_time:
    push    si
    call    tr_reset
    mov     cx, 5
1:  call    wd_check
    cli
    push    bx
    call    time_call
    pop     bx
    push    eax
    push    edx
    push    bx
    mov     bx, bp
    call    time_call
    pop     bx
    sti
    push    bx
    mov     bx, 2
    call    tr_put
    mov     eax, edx
    inc     bx
    call    tr_put
    pop     bx
    pop     edx
    pop     eax
    push    bx
    xor     bx, bx
    call    tr_put
    mov     eax, edx
    inc     bx
    call    tr_put
    call    tr_next
    pop     bx
    loop    1b
    pop     si
    mov     word ptr [tr_names], offset qi_tn
    mov     cx, 4
    jmp     tr_print

qi_w0b:                                 /* 1024 word reads at 0x80000, 0x461 <- 02 meanwhile */
    mov     dx, 0x0461
    mov     al, 0x02
    out     dx, al
    mov     ax, 0x8000
    mov     es, ax
    xor     di, di
    mov     cx, 1024
1:  mov     ax, es:[di]
    add     di, 2
    loop    1b
    mov     al, byte ptr cs:[qi_v461]
    and     al, 0xFE
    out     dx, al
    ret
qi_w0c:
    mov     dx, 0x0461
    mov     al, 0x02
    out     dx, al
    mov     ax, 0x8000
    mov     es, ax
    xor     di, di
    mov     cx, 1024
1:  add     di, 2
    loop    1b
    mov     al, byte ptr cs:[qi_v461]
    and     al, 0xFE
    out     dx, al
    ret

qi_far:                                 /* call far [qi_fptr] */
    .byte   0xFF, 0x1E
    .word   qi_fptr
    ret
qi_nul:
    ret
qi_k7loop:  .byte 0xB9, 0x00, 0x01, 0x01, 0xD8, 0xE2, 0xFC, 0xCB   /* mov cx,256; add ax,bx; loop; retf */
qi_k7loop_e:

/* qi_k7mk: AL = 0 linear / 1 loop -> the code at CS:SECBUF and A800:0000 */
qi_k7mk:
    push    cs
    pop     es
    mov     di, SECBUF
    call    qi_k7put
    mov     bx, 0xA800
    mov     es, bx
    xor     di, di
    call    qi_k7put
    push    cs
    pop     es
    ret
qi_k7put:
    push    ax
    test    al, al
    jnz     1f
    mov     cx, 512
    mov     al, 0x40
    rep     stosb
    mov     al, 0xCB
    stosb
    pop     ax
    ret
1:  mov     si, offset qi_k7loop
    mov     cx, qi_k7loop_e - qi_k7loop
    rep     movsb
    pop     ax
    ret

/* qi_k7: AL = kind, SI = RAM tag, DI = A8 tag */
qi_k7:
    push    di
    push    si
    call    qi_k7mk
    pop     si
    mov     ax, 0xA800
    call    row_mark
    mov     word ptr [qi_fptr], SECBUF
    mov     word ptr [qi_fptr+2], cs
    mov     bx, offset qi_far
    mov     bp, offset qi_nul
    call    qi_time
    pop     si
    mov     ax, 0xA800
    call    row_mark
    mov     word ptr [qi_fptr], 0
    mov     word ptr [qi_fptr+2], 0xA800
    mov     bx, offset qi_far
    mov     bp, offset qi_nul
    jmp     qi_time

/* qi_cgset: AH = 0xA1 code, AL = 0xA3 code; line 0 */
qi_cgset:
    xchg    al, ah
    out     0xA1, al
    xchg    al, ah
    out     0xA3, al
    xor     al, al
    out     0xA5, al
    mov     byte ptr [qi_cgw], 1
    ret

/* ---------------------------------------------------------------- the section */
sec_iok:
    mov     si, offset nm_iok
    mov     eax, WD_20S
    mov     bx, offset qi_exit
    call    sec_begin
    xor     al, al
    mov     byte ptr [qi_cgw], al
    mov     byte ptr [qi_6aw], al
    mov     byte ptr [qi_a8w], al
    mov     byte ptr [qi_pcmok], al
    mov     word ptr [tag_sfx], 0
    mov     dx, 0x0128
    in      al, dx
    mov     byte ptr [qi_v128], al
    mov     dx, 0x0461
    in      al, dx
    mov     byte ptr [qi_v461], al
    mov     dx, 0xA460
    in      al, dx
    cmp     al, 0xFF
    je      1f
    mov     dx, 0xA468
    in      al, dx
    mov     byte ptr [qi_v68], al
    test    al, 0x80
    jnz     1f
    mov     byte ptr [qi_pcmok], 1
1:  mov     al, 0x04
    call    query9a0
    mov     byte ptr [qi_q04], al
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_m="
    in      al, 0x02
    call    out_x2
    PS      " imr_s="
    in      al, 0x0A
    call    out_x2
    PS      " p128="
    mov     al, byte ptr [qi_v128]
    call    out_x2
    PS      " p461="
    mov     al, byte ptr [qi_v461]
    call    out_x2
    PS      " a468="
    mov     al, byte ptr [qi_v68]
    call    out_x2
    PS      " q04="
    mov     al, byte ptr [qi_q04]
    call    out_x2
    PS      " cs="
    mov     ax, cs
    call    out_x4
    call    out_nl
    /* ports */
    mov     si, offset qi_list
    call    qi_run
    cli
    mov     eax, dword ptr [pit_mod]
    call    mk_pit0
    sti
    /* memory */
    call    mk_rearm
    mov     byte ptr [rm_on], 1
    mov     si, offset qi_mem
    call    run_list
    mov     ax, 0x4100                  /* ANK 41 (NP2kai io/cgrom.c: code = A1 << 8 | A3) */
    call    qi_cgset
    mov     word ptr [tag_sfx], offset qi_tcga
    mov     si, offset qi_cg
    call    run_list
    mov     ax, 0x2110
    call    qi_cgset
    mov     word ptr [tag_sfx], offset qi_tcgk
    mov     si, offset qi_cg
    call    run_list
    mov     word ptr [tag_sfx], 0
    call    mk_rearm
    test    byte ptr [qi_q04], 1
    jz      2f
    mov     byte ptr [qi_6aw], 1
    xor     al, al
    out     0x6A, al
2:  mov     si, offset qi_e0
    call    run_list
    cmp     byte ptr [qi_6aw], 0
    je      3f
    mov     al, 0x01
    out     0x6A, al
    mov     byte ptr [qi_6aw], 0
3:  mov     byte ptr [rm_on], 0
    /* window 0 page 02 */
    mov     ax, cs
    cmp     ax, 0x7000
    jbe     4f
    mov     si, offset qi_seg8
    call    skip_line
    jmp     5f
4:  mov     si, offset qi_tw0
    mov     ax, 0x0461
    call    row_mark
    mov     bx, offset qi_w0b
    mov     bp, offset qi_w0c
    call    qi_time
5:
    call    mk_rearm
    xor     al, al
    out     0x7C, al
    out     0xA6, al
    push    ds
    push    cs
    pop     es
    mov     di, SECBUF + 0x400
    mov     si, 0xA800
    mov     ds, si
    xor     si, si
    mov     cx, 0x400
    rep     movsb
    pop     ds
    mov     byte ptr [qi_a8w], 1
    xor     al, al
    mov     si, offset qi_tk7a
    mov     di, offset qi_tk7b
    call    qi_k7
    mov     al, 1
    mov     si, offset qi_tk7c
    mov     di, offset qi_tk7d
    call    qi_k7
qi_exit:
    call    sec_disarm
    mov     byte ptr [rm_on], 0
    mov     word ptr [tag_sfx], 0
    cli
    mov     eax, dword ptr [pit_mod]
    call    mk_pit0
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    mov     dx, 0x0461
    mov     al, byte ptr [qi_v461]
    and     al, 0xFE
    out     dx, al
    mov     dx, 0x0128
    mov     al, byte ptr [qi_v128]
    and     al, 0xEF
    out     dx, al
    in      al, dx
    cmp     byte ptr [qi_pcmok], 0
    je      1f
    mov     al, byte ptr [qi_v68]
    and     al, 0x47
    or      al, 0x08
    mov     dx, 0xA468
    out     dx, al
    mov     al, byte ptr [qi_v68]
    and     al, 0xEF
    out     dx, al
1:  cmp     byte ptr [qi_6aw], 0
    je      2f
    mov     al, 0x01
    out     0x6A, al
2:  sti
    cmp     byte ptr [qi_a8w], 0
    je      3f
    push    es
    mov     ax, 0xA800
    mov     es, ax
    xor     di, di
    mov     si, SECBUF + 0x400
    mov     cx, 0x400
    rep     movsb
    xor     di, di
    mov     si, SECBUF + 0x400
    mov     cx, 0x200
    repe    cmpsw
    pop     es
    setne   al
    movzx   edx, al
    mov     si, offset qi_na8
    xor     eax, eax
    call    mk_rsv
3:  xor     al, al
    out     0x7C, al
    out     0xA6, al
    mov     si, offset qi_niow
    xor     eax, eax
    call    rs_default
    cmp     byte ptr [qi_cgw], 0
    je      4f
    xor     al, al
    out     0xA1, al
    out     0xA3, al
    out     0xA5, al
    mov     si, offset qi_ncg
    xor     eax, eax
    call    rs_default
4:  mov     al, 0x04
    call    query9a0
    mov     ah, al
    mov     al, byte ptr [qi_q04]
    mov     si, offset qi_n6a
    call    mk_rs8
    mov     si, offset mk_pitch0
    call    mk_pitdef
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
    mov     dx, 0x0A
    mov     al, byte ptr [imr_s_save]
    mov     si, offset mk_imrs
    call    rs_port8
    mov     dx, 0x0461
    mov     al, byte ptr [qi_v461]
    mov     si, offset qi_n461
    call    rs_port8
    mov     dx, 0x0128
    in      al, dx
    mov     ah, al
    and     ah, 0xEF
    mov     al, byte ptr [qi_v128]
    and     al, 0xEF
    mov     si, offset qi_n128
    call    mk_rs8
    cmp     byte ptr [qi_pcmok], 0
    je      5f
    mov     dx, 0xA468
    in      al, dx
    mov     ah, al
    and     ah, 0xEF
    mov     al, byte ptr [qi_v68]
    and     al, 0xEF
    mov     si, offset qi_n468
    call    mk_rs8
5:  call    sec_end
    ret

    VARS
    .p2align 2
qi_fptr:    .long 0
qi_sfx:     .space 8
qi_v128:    .byte 0
qi_v461:    .byte 0
qi_v68:     .byte 0
qi_q04:     .byte 0
qi_cgw:     .byte 0
qi_6aw:     .byte 0
qi_a8w:     .byte 0
qi_pcmok:   .byte 0
    ENDVARS
