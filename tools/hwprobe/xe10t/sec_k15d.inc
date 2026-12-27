/* sec_k15d.inc - XE15D.COM (l_d_tab.inc with K15): kit 15's EGC rows, each section its own keyword
 * so the unattended kit runs one per boot. Kit 14's row engine (sec_k14d.inc: fill, EGC on, the GOP
 * sequence, EGC off, `X <SEC> cfg=<tag> c16= p0..p3=`), with each row's tag committed to disk before
 * the row runs (k4_list under K15). No section reads the EGC file (0x04A0-0x04AF).
 *
 * /PPRS3 (todo/probe-corrections/xauto-split-steps.md (b), "Kit 15"): kit 14 saw a BG write after a
 *   pattern load store the BG value in one pattern plane, a different plane per row, a run of four
 *   rows and then nothing (docs/probes/KIT14-XE10-PPRSB.TXT:29-31, KIT14-XE10-PCLR.TXT:30-53).
 *   Rows, each from KFB and a pattern load from 0x0F08 (ope 1200 word store: 0809/4849/8889/C8C9):
 *     B<k>   4A4 <- 1200, BG <- k * 1111 (k = 1..8): eight rows with distinct values, so the plane
 *            each one lands in, and where a run starts and stops, can be read off the dump;
 *     TWO    two BG writes (1111 then 2222) after one load;
 *     RDB    a pattern read between the load and the BG write: GDUMP at 0x0F0C, BG <- 3333, then
 *            GDUMP at 0x0F04 (the first dump in bytes 0C-0F, the second in 04-07);
 *     B<k>R  B1..B4 again after RDB.
 *   Both passes (as found, then 16 colours).
 * /PPRSF: the row B1 alone with no pattern read before it (no AF row), first in the boot; the
 *   pattern register is left as the row leaves it (no put-back: it was never read).
 *   References: NP2kai io/egc.c egc_o4a0 stores 0x4AA in egc.bg only; MAME pc9801.cpp egc_w stores
 *   the word: neither writes the pattern from 0x4AA, so every plane keeps 0809/4849/8889/C8C9.
 *
 * /SHRA2 (todo/video/egc-shifter-np2kai.md, "Kit 15"): kit 14's /SHRA frame (ope 0CF0, 4AC 0004,
 *   4AE 003F; 1234 5678 at 0x0F00/02, one register write, 9ABC DEF0 at 0x0F04/06). Kit 14: a 4AC
 *   write of the value it holds does not re-arm (docs/probes/KIT14-XE10-SHRA.TXT:33, :39). Rows:
 *   NONE and W4AC (the kit 14 controls), W4AC5 (4AC <- 0005, a new value), W4AE (4AE <- 003F, the
 *   same), W4AEN (4AE <- 002F, a new length), W4AD (byte 0x4AD <- 00, the high byte of 4AC alone),
 *   W4AF (byte 0x4AF <- 00). NP2kai re-arms on any write to 0x0C-0x0F (io/egc.c, egcshift());
 *   MAME on 4AC and 4AE (pc9801.cpp egc_w cases 6, 7).
 *
 * /EBYTE (the same item, "Kit 15": the byte unit's length count): /ESHFT's byte rows (ope 0CF0, CPU
 *   source, destination 0x0E80-0x0E8B prefilled A55A) with ten byte stores 96 C3 5A 3C E1 87 1E 78
 *   69 A5 from 0x0E80 (E) or 0x0E81 (O), 4AE = 000F, 001F or 003F, sft (d << 4 | s) for s/d =
 *   0/0, 0/7, 0/9, 2/0, 2/8. Tag B<E|O><s>_<d>_L<len>. 16 colours only. References as /ESHFT
 *   (sec_k14d.inc): NP2kai stores nothing at dstbit 9-15; the Xe10 stored there in kit 14.
 *
 * /BS11 (docs/dev/pc9821-port-status.md: a word store under the reserved selector 11 takes the
 *   foreground colour, docs/probes/XAUTO2-XE10-GVST.TXT): FG 9, BG 6, 4A2 bits 14:13 = 11, ope
 *   1400, then W (word F00F at 0x0F04), BL (byte F0 at 0x0F04), BH (byte 0F at 0x0F05); the
 *   same three under selector 10 (FG) as controls (F10_W, F10_BL, F10_BH). NP2kai mem/memegc.c
 *   egc_opeb and MAME egc_blit_w pick the source by bits 14:13 and have no selector 11 case.
 *
 * /PLNTOG (todo/video/gvram-store-period.md, "Kit 15"): /PLNORD's PLN_W1 row (n = 1024, DI 1,
 *   step 4, plane B, the graphics display stopped) in sequences: W8 (eight rows with nothing
 *   between but the harness's own I and R lines), then a row between each of: S (one plain word
 *   store at A800:1FF0), R (one word read there), C (one console line), F (one file commit,
 *   INT 21h AH=68h and 0Dh). Two passes. Kit 14 saw the row alternate between about 200 and 282
 *   ns a store, row by row (KIT14-XE10-PLNW1.TXT); the event that flips it names the cause.
 *
 * RESTORE: as kit 14's row sections (the pattern register's planes 0-2 to AF, except /PPRSF; the
 * EGC registers to NP2kai's reset values and the EGC off; the GRCG off; 0x6A bit 0 as found; GVRAM
 * 0x0000-0x0FFF of the four planes) and /PLNORD's (the GRCG off, the graphics display as found).
 */
tc_pprs3:   .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT; reset values after) EGC pattern (planes 0-2 as found)"
tc_pprsf:   .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT; reset values after) EGC pattern (left as the row leaves it)"
tc_shra2:   .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT, byte OUT 4AD/4AF; reset values after) EGC pattern (planes 0-2 as found)"
tc_ebyte:   .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT; reset values after) EGC pattern (planes 0-2 as found)"
tc_bs11:    .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT; reset values after) EGC pattern (planes 0-2 as found)"
tc_plntog:  .asciz "GVRAM 0x0000-0x1FFF (scribbled) 0x7C=00 INT18h AH=41h then the display as found"
nm_pprs3:   .asciz "PPRS3"
nm_pprsf:   .asciz "PPRSF"
nm_shra2:   .asciz "SHRA2"
nm_ebyte:   .asciz "EBYTE"
nm_bs11:    .asciz "BS11"
nm_plntog:  .asciz "PLNTOG"

/* ================================================================ /PPRS3, /PPRSF */
    .irp v, 0x1111, 0x2222, 0x3333, 0x4444, 0x5555, 0x6666, 0x7777, 0x8888
k5_pb\v: .word 0x4A4, 0x1200, 0x4AA, \v, 0
    .endr
k5_bg2222:  .word 0x4AA, 0x2222, 0
    .irp v, 0x1111, 0x2222, 0x3333, 0x4444, 0x5555, 0x6666, 0x7777, 0x8888
    K4BG k5_q_pb\v, k5_pb\v
    .endr
k5_q_two:   GOP 1, k4_kfb
            GPL8
            GOP 1, k5_pb0x1111
            GOP 1, k5_bg2222
            GDUMP
k5_q_rdb:   GOP 1, k4_kfb
            GPL8
            GOP 1, gs_pd
            GOP 2, 0x0F0C, 0x0FF0
            GOP 1, k5_pb0x3333
            GDUMP
k5_t_pprs3:
    .irp k, 1, 2, 3, 4, 5, 6, 7, 8
    GSP "B\k", k5_q_pb0x\k\k\k\k
    .endr
    GSP "TWO", k5_q_two
    GSP "RDB", k5_q_rdb
    .irp k, 1, 2, 3, 4
    GSP "B\k\()R", k5_q_pb0x\k\k\k\k
    .endr
    .word   0
k5_t_pprsf:
    GSP "B1", k5_q_pb0x1111
    .word   0

/* ================================================================ /SHRA2 */
k5_w4ac5:   .word 0x4AC, 0x0005, 0
k5_w4ae:    .word 0x4AE, 0x003F, 0
k5_w4aen:   .word 0x4AE, 0x002F, 0
    .macro K5SHB lab, port
\lab:   GOP 1, k4_shp
        GOP 2, 0x0F00, 0x1234
        GOP 2, 0x0F02, 0x5678
        GOP 6, 0x6A, 0x07
        GOP 6, \port, 0x00
        GOP 6, 0x6A, 0x06
        GOP 2, 0x0F04, 0x9ABC
        GOP 2, 0x0F06, 0xDEF0
        GOP 0
    .endm
    K4SH k5_q_sh5, k5_w4ac5
    K4SH k5_q_she, k5_w4ae
    K4SH k5_q_shn, k5_w4aen
    K5SHB k5_q_shd, 0x4AD
    K5SHB k5_q_shf, 0x4AF
k5_t_shra2:
    GSP "NONE", k4_q_shn
    GSP "W4AC", k4_q_shc
    GSP "W4AC5", k5_q_sh5
    GSP "W4AE", k5_q_she
    GSP "W4AEN", k5_q_shn
    GSP "W4AD", k5_q_shd
    GSP "W4AF", k5_q_shf
    .word   0

/* ================================================================ /EBYTE */
    .macro K5BF e, o, s, d, len
k5_pb\e\s\()_\d\()_\len: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0xFFFF, 0x4A4, 0x0CF0, 0x4AC, (\d << 4) | \s, 0x4AE, 0x\len, 0
k5_qb\e\s\()_\d\()_\len: GOP 1, k5_pb\e\s\()_\d\()_\len
        GOP 7, 0x0E80 + \o + 0, 0x96
        GOP 7, 0x0E80 + \o + 1, 0xC3
        GOP 7, 0x0E80 + \o + 2, 0x5A
        GOP 7, 0x0E80 + \o + 3, 0x3C
        GOP 7, 0x0E80 + \o + 4, 0xE1
        GOP 7, 0x0E80 + \o + 5, 0x87
        GOP 7, 0x0E80 + \o + 6, 0x1E
        GOP 7, 0x0E80 + \o + 7, 0x78
        GOP 7, 0x0E80 + \o + 8, 0x69
        GOP 7, 0x0E80 + \o + 9, 0xA5
        GOP 0
    .endm
    .irp len, 000F, 001F, 003F
    K5BF E, 0, 0, 0, \len
    K5BF O, 1, 0, 0, \len
    K5BF E, 0, 0, 7, \len
    K5BF O, 1, 0, 7, \len
    K5BF E, 0, 0, 9, \len
    K5BF O, 1, 0, 9, \len
    K5BF E, 0, 2, 0, \len
    K5BF O, 1, 2, 0, \len
    K5BF E, 0, 2, 8, \len
    K5BF O, 1, 2, 8, \len
    .endr
k5_t_ebyte:
    .irp len, 000F, 001F, 003F
    GSP "BE0_0_L\len", k5_qbE0_0_\len
    GSP "BO0_0_L\len", k5_qbO0_0_\len
    GSP "BE0_7_L\len", k5_qbE0_7_\len
    GSP "BO0_7_L\len", k5_qbO0_7_\len
    GSP "BE0_9_L\len", k5_qbE0_9_\len
    GSP "BO0_9_L\len", k5_qbO0_9_\len
    GSP "BE2_0_L\len", k5_qbE2_0_\len
    GSP "BO2_0_L\len", k5_qbO2_0_\len
    GSP "BE2_8_L\len", k5_qbE2_8_\len
    GSP "BO2_8_L\len", k5_qbO2_8_\len
    .endr
    .word   0

/* ================================================================ /BS11 */
k5_p11: .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4A2, 0x20FF, 0x4AA, 0x0006, 0x4A2, 0x60FF, 0x4A4, 0x1400, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
k5_p10: .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4A2, 0x20FF, 0x4AA, 0x0006, 0x4A2, 0x40FF, 0x4A4, 0x1400, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
    .irp p, 11, 10
k5_q\p\()w:  GOP 1, k5_p\p
             GOP 2, 0x0F04, 0xF00F
             GOP 0
k5_q\p\()bl: GOP 1, k5_p\p
             GOP 7, 0x0F04, 0xF0
             GOP 0
k5_q\p\()bh: GOP 1, k5_p\p
             GOP 7, 0x0F05, 0x0F
             GOP 0
    .endr
k5_t_bs11:
    GSP "F11_W", k5_q11w
    GSP "F11_BL", k5_q11bl
    GSP "F11_BH", k5_q11bh
    GSP "F10_W", k5_q10w
    GSP "F10_BL", k5_q10bl
    GSP "F10_BH", k5_q10bh
    .word   0

sec_pprs3:
    mov     byte ptr [k5_afl], 0
    K4LSEC  nm_pprs3, k5_t_pprs3, 0, 1, 0
sec_pprsf:
    mov     byte ptr [k5_afl], 1
    K4LSEC  nm_pprsf, k5_t_pprsf, 0, 1, 0
sec_shra2:
    mov     byte ptr [k5_afl], 0
    K4LSEC  nm_shra2, k5_t_shra2, 0, 1, 0
sec_ebyte:
    mov     byte ptr [k5_afl], 0
    K4LSEC  nm_ebyte, k5_t_ebyte, 1, 0, 0
sec_bs11:
    mov     byte ptr [k5_afl], 0
    K4LSEC  nm_bs11, k5_t_bs11, 0, 1, 0

/* ================================================================ /PLNTOG */
/* codes: 1 the PLN_W1 row; 6 a store, 7 a read, 8 a console line, 9 a file commit (k5_event) */
k5_o_w8:    .byte 1, 1, 1, 1, 1, 1, 1, 1, 0
k5_o_s:     .byte 1, 6, 1, 6, 1, 6, 1, 6, 1, 0
k5_o_r:     .byte 1, 7, 1, 7, 1, 7, 1, 7, 1, 0
k5_o_c:     .byte 1, 8, 1, 8, 1, 8, 1, 8, 1, 0
k5_o_f:     .byte 1, 9, 1, 9, 1, 9, 1, 9, 1, 0
k5_n_w8:    .asciz "W8"
k5_n_s:     .asciz "S"
k5_n_r:     .asciz "R"
k5_n_c:     .asciz "C"
k5_n_f:     .asciz "F"
k5_con:     .asciz "."
    .p2align 1
k5_ords:    .word k5_n_w8, k5_o_w8, k5_n_s, k5_o_s, k5_n_r, k5_o_r, k5_n_c, k5_o_c, k5_n_f, k5_o_f, 0

/* k5_event: AL = 6..9, between two rows (k4_oseq) */
k5_event:
    pushad
    push    es
    mov     bx, 0xA800
    mov     es, bx
    cmp     al, 6
    jne     1f
    mov     word ptr es:[0x1FF0], 0x55AA
    jmp     9f
1:  cmp     al, 7
    jne     2f
    mov     ax, word ptr es:[0x1FF0]
    jmp     9f
2:  cmp     al, 8
    jne     3f
    mov     si, offset k5_con
    call    con_s
    jmp     9f
3:  call    out_flush
9:  pop     es
    popad
    ret

sec_plntog:
    mov     si, offset nm_plntog
    mov     eax, WD_20S
    mov     bx, offset k4_plexit
    call    sec_begin
    mov     byte ptr [vc_ph], 0
    mov     byte ptr [vc_msw], 0
    mov     word ptr [vc_to], 0
    mov     word ptr [tag_sfx], offset sfx_k4o
    call    gs_egcoff
    call    vc_gsave
    mov     ah, 0x41
    call    k15_int18
    call    artic_read
    mov     dword ptr [k4_tlast], eax
    mov     dword ptr [k4_tacc], 0
    mov     si, offset k_STATE
    call    info_start
    PS      "plntog"
    call    vc_mstate
    call    k4_dos
    call    out_nl
    mov     byte ptr [k4_pass], 1
1:  mov     byte ptr [k4_di], 0
    mov     bx, offset k4_cdi0
    mov     si, offset k5_ords
2:  cmp     word ptr [si], 0
    je      3f
    call    vc_rearm
    call    k4_oseq
    add     si, 4
    jmp     2b
3:  inc     byte ptr [k4_pass]
    cmp     byte ptr [k4_pass], 2
    jbe     1b
    jmp     k4_plexit

    VARS
k5_afl:     .byte 0
    ENDVARS
