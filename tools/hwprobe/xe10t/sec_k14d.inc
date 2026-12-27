/* sec_k14d.inc - XE10D.COM (l_d_tab.inc): kit 14's EGC rows, each section its own keyword so the
 * unattended kit runs one per boot. No section reads the EGC file (0x04A0-0x04AF): registers are
 * only written (word OUT, byte OUT where named), and every result is read back from GVRAM with
 * the EGC off. Helpers from sec_gvst.inc: gs_fill (planes B R G E bytes 0x0F00-0x0F0F <- p*40+i),
 * gs_ops (GOP sequences), gs_prog, gs_egcon/gs_egcoff, gs_xdmp (the 16 bytes of each plane),
 * gs_gv (GVRAM 0x0000-0x0FFF of the four planes saved and put back), gs_prest.
 *
 * THE ROW ENGINE (/PCLR /PPRSB /SHRA /EROUT /PWD): fill, the EGC on (6A 07 05, 7C 80, 6A 06), the
 * row's GOP sequence (it programs every register it needs), the EGC off, then
 * `X <SEC> cfg=<tag> c16=<0|1> p0=.. p1=.. p2=.. p3=..`. Each list runs twice: as found (c16=0;
 * in 8 colours plane E is unmapped and p3 reads FF) and with 0x6A <- 01 (c16=1, 16 colours, so
 * plane E and the pattern register's plane 3 are seen). AF is the as-found pattern register
 * (GDUMP only), kept for the put-back.
 *
 * /PCLR (todo/probe-corrections/xauto-split-steps.md (b)). FG 9 and
 *   BG 6 set (KFB), the pattern loaded from 0x0F08 (ope 1200 word store: 0809/4849/8889/C8C9),
 *   one write group, then GDUMP (ope 1000, fgbg 00FF: a word store at 0x0F04 writes the pattern).
 *   Groups: NONE; BGW_<v>: 0x4AA <- v (word, 4A2 = 00FF) for v = 0000 0001 0003 0100 00FF FF00
 *   FFFF 5AA5; BGB_LO: byte 0x4AA <- 00; BGB_HI: byte 0x4AB <- 00; BGW_NK: 4AA <- 0000 without
 *   KFB. The Xe10 cleared plane 0's word with BG = 0000 under 14:13 = 00 and ope 1200 or 0000
 *   (docs/probes/KIT13-XE10-GVSTH.TXT:53 `cfg=PPRS_BG0 p0=000102030000`) and kept planes 1-2.
 * /PPRSB (xauto-split-steps (b), "Test (kit 14)"): KFB, the load, then 4A4 <- 1200 and BG <- v
 *   as PPRS_BG0: v = 0001 0002 0100 FFFE under 4A2 = 00FF (BGv), and v = 0000 under 4A2 = 20FF,
 *   40FF, 60FF (S01 S10 S11); BG0 repeats PPRS_BG0.
 *   References for both: NP2kai io/egc.c egc_o4a0/egc_w16 store 0x4AA in egc.bg and its colour
 *   expansion only, and MAME src/mame/nec/pc9801.cpp egc_w stores the word: neither touches the
 *   pattern, so every row reads p0..p2 = 0809 4849 8889 (p3 C8C9 at c16=1). A plane cleared by
 *   value names the clearing rule: BG bit 0 (BGW_0001 keeps, BGW_0100 clears), the whole word,
 *   or one byte lane (BGB_LO / BGB_HI).
 *
 * /SHRA (does a 0x4A4 write re-arm the shifter). ope 0CF0 (CPU data
 *   through the shifter, ROP F0), 4AC = 0004 (srcbit 4, dstbit 0), 4AE = 003F; words 1234, 5678
 *   stored at 0x0F00/0x0F02, then one register written with the value it holds, then 9ABC, DEF0
 *   at 0x0F04/0x0F06. NONE writes nothing (6A 07/06 only), W4A4 4A4 <- 0CF0, W4A2 4A2 <- 00FF,
 *   W4A0 4A0 <- FFF0 (the controls), W4AC 4AC <- 0004 (re-arms in every reference).
 *   NP2kai re-arms only on 4AC/4AE (io/egc.c: egcshift() is called for 0x0C-0x0F only):
 *   W4A4 = NONE. MAME re-arms on 4A4, 4AC, 4AE (pc9801.cpp egc_w cases 2, 6, 7: leftover
 *   cleared, count reloaded, first = true): W4A4 = W4AC. W4A2 and W4A0 = NONE in both.
 *
 * /EROUT (EGC routing against 0x7C and the 0x6A protect order).
 *   R7C_<m>: the FG feed of /GVST EGCW (fgbg 40FF, FG 9, ope 1400, MASK FFFF), then 0x7C <- m
 *   for m = 00 40 80 C0 8F CF, a word store F00F at 0x0F04. NP2kai i386c/cpumem.c vacctbl and
 *   io/crtc.c crtc_o7c route a store through the EGC when 7C bit 7 is set and the EGC is on,
 *   whatever bits 6 and 3:0 (MAME pc9801_v.cpp upd7220_grcg_w: bit 7, then the EGC flag):
 *   00 and 40 store plainly (plane 0 bytes 4-5 = 0F F0), 80 C0 8F CF store FG 9 (planes 0 and 3
 *   FFFF, 1-2 0000). REGOFF: the FG feed with the EGC on, the EGC off, FG <- 6 written (the
 *   same program with FG 6), the EGC on, the store. NP2kai drops a register write while the EGC
 *   is off (io/egc.c egc_o4a0 returns unless VOPBIT_EGC): FG 9. MAME's egc_w has no such gate:
 *   FG 6 (planes 1-2). P6A: the FG feed, the EGC off, then 6A 06, 05, 07, 05, 06, 7C 80 and
 *   the tile 11 22 33 44, the store. NP2kai io/gdc.c gdc_o6a applies bit 2 only while mode2
 *   bit 3 is set and the later 05 changes nothing: the EGC stays off and the GRCG's TDW stores
 *   the tile (bytes 4-5 of planes 0-3 = 1111 2222 3333 4444). MAME pc9801rs_video_ff_w sets the
 *   flag on any 05: FG 9. P6AC: 6A 07, 05, 06 (the normal order), then the same, the control. G01 and G11B repeat /GVST's
 *   rows (docs/probes/KIT13-XE10-GVSTH.TXT:75 `G11B k=0 p0=00010203FFFF`), at c16=1 with plane 3.
 *
 * /PWD (EGC byte stores under ope 1200). PWD: the pattern word 0A0B loaded from
 *   0x0F0A (ope 1200 word store), then a byte 3C stored at 0x0F05 (holding 05) under ope 1200.
 *   PWD0: the same, but 4A4 <- 1000 (no load) before the byte. PWDW: the word control, 3C3C at
 *   0x0F04 under ope 1000. PWB: /GVST's PWB again (docs/probes/XAUTO2-XE10-GVST.TXT:31
 *   `cfg=PWB p0=000102030A0B`). NP2kai mem/memegc.c egc_writebyte loads the byte lane from the
 *   destination under ope 1200, and egc_opeb writes the shifter for fgbg 00 (the pattern only
 *   in the word path, egc_opew): PWD and PWD0 store shifter output. MAME pc9801_v.cpp
 *   egc_blit_w writes the pattern for a byte as for a word, the pattern reloaded from the whole
 *   destination word under 1200: PWD 05, PWD0 0B. 0B: the pattern byte; 05: nothing (PWD) or
 *   the reloaded pattern; anything else: the shifter. Timed (R rows, display as found, the
 *   same address back to back): PWB12 (byte at 0x0F0B, ope 1200), PWW12 (word at 0x0F0A, ope
 *   1200), PWW14 (word, the FG feed, ope 1400: the plain EGC store). No reference times them.
 *
 * /ESHFT (todo/video/egc-shifter-np2kai.md step 2), at c16=1 only. Source rows at 0x0E00-0x0E0B
 *   (byte i of plane p = k4_src[i] ^ p*55), destination 0x0E80-0x0E8B prefilled A55A, 4A0 FFF0,
 *   4A2 00FF, 4A8 FFFF; `X ESHFT <tag> c16=1 p0..p3=` the 12 destination bytes of each plane.
 *   WA<s>_<d>: ope 28F0 (VRAM source, ROP F0), 4AE = 003F, sft = d<<4 | s, five pairs of a word
 *   read at 0x0E00+2i and a word store at 0x0E80+2i, for s = 8 9 12 15, d = 0 3 8. WD<s>_<d>:
 *   sft bit 12 set, the pairs from the row's last word (i = 4..0), s = 0 2 8 10, d = 0 2 8.
 *   B<E|O><s>_<d>: ope 0CF0 (CPU source), 4AE = 001F, five byte stores 96 C3 5A 3C E1 from
 *   0x0E80 (E) or 0x0E81 (O), d = 0 7 8 9 12 15, s = 0 2. NP2kai mem/memegc.c: a word feed at
 *   srcbit 8-15 moves the window one byte (shiftinput_incw, outptr++), a byte feed at dstbit
 *   9-15 never stores (egc.stack < 8 - dstbit wraps, the egcsftb_* subs). MAME egc_shift
 *   shifts each 16-bit unit by d - s with a carried leftover and has no byte rule.
 *
 * /PLNORD (todo/video/gvram-store-period.md (b)): the plain plane-B store rows of /MISAL with the
 *   graphics display stopped (INT 18h AH=41h): PLN_W1 (`mov word es:[di], ax` at DI = 1, DI += 4,
 *   n = 1024), PLN_D0 (dword at DI = 0, n = 512); PLN_W9/PLN_D8 the same from DI = 9/8; TDW_D0
 *   (7C 80) and RMW_D0 (7C C0, tile FF 00 FF 00) the dword row under the GRCG. Six passes, each
 *   at DI = 0 then 8, of the orders WD, DW, WW, DD, W60 (60 VSYNC rises, then W, D), TWD (TDW,
 *   W, D), RWD (RMW, W, D). Before each R row `I PLNORD at pass= seq= k= di= t= dos=`: t = ARTIC
 *   ticks since the section start (accumulated, no wrap), dos = INT 21h AH=2Ch CH CL DH DL as hex
 *   bytes. /W1ONLY or /D0ONLY: each pass runs that one row at DI = 0 and 8 only. The Xe10's two
 *   states are about 200 and 282 ns a store; no reference models either.
 * /W2M: 120 s idle, a `X W2M t=<s> dos=` line every 10 s, so the next command of the kit step
 *   runs about 2 minutes after the boot (gvram-store-period, "Kit 14").
 *
 * RESTORE (the row sections): the pattern register's planes 0-2 to AF (gs_prest: EGC_PAT0-2),
 * the EGC registers to NP2kai's reset values and the EGC off (EGC_REGS), the GRCG off, 0x6A bit 0
 * as found (Q9A04_16C), GVRAM 0x0000-0x0FFF of the four planes (saved and put back in 16
 * colours, so plane E too: GVRAM_0000_0FFF). /PLNORD: the GRCG off, the graphics display as found
 * (BDA054C_BIT7, BDA054D_BIT2); plane B 0x0000-0x1FFF and, under TDW/RMW, every plane scribbled.
 */
tc_pprsb:   .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT; reset values after) EGC pattern (planes 0-2 as found)"
tc_pclr:    .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT, byte OUT 4AA/4AB; reset values after) EGC pattern (planes 0-2 as found)"
tc_shra:    .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT; reset values after) EGC pattern (planes 0-2 as found)"
tc_erout:   .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06,04,01 (as found after) 0x7C=00/40/80/C0/8F/CF (00 after) 0x7E (11 22 33 44; 00 after) 0x4A0-0x4AE (word OUT; reset values after) EGC pattern (planes 0-2 as found)"
tc_pwd:     .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT; reset values after) EGC pattern (planes 0-2 as found)"
tc_eshft:   .asciz "GVRAM 0x0000-0x0FFF x4 (saved, restored) 0x6A=07,05,06/07,04,06/01 (as found after) 0x7C=80/00 0x4A0-0x4AE (word OUT; reset values after) EGC pattern (planes 0-2 as found)"
tc_plnord:  .asciz "GVRAM 0x0000-0x1FFF (scribbled) 0x7C=00/80/C0 (00 after) 0x7E (FF 00 FF 00; 00 after) INT18h AH=41h then the display as found"
tc_w2m:     .asciz "nothing (120 s idle)"
nm_pprsb:   .asciz "PPRSB"
nm_pclr:    .asciz "PCLR"
nm_shra:    .asciz "SHRA"
nm_erout:   .asciz "EROUT"
nm_pwd:     .asciz "PWD"
nm_eshft:   .asciz "ESHFT"
nm_plnord:  .asciz "PLNORD"
nm_w2m:     .asciz "W2M"
kw_w1only:  .asciz "W1ONLY"
kw_d0only:  .asciz "D0ONLY"
k4_tpass0:  .asciz "PASS_C8"
k4_tpass1:  .asciz "PASS_C16"
k4_taf:     .asciz "AF"

/* ================================================================ the register programs */
/* KFB: FG 9 under 14:13 = 10, BG 6 under 01, 14:13 back to 00 (sec_gvst.inc's LGH gs_kfb) */
k4_kfb:  .word 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4A2, 0x20FF, 0x4AA, 0x0006, 0x4A2, 0x00FF, 0
k4_none: .word 0
    .irp v, 0x0000, 0x0001, 0x0002, 0x0003, 0x0100, 0x00FF, 0xFF00, 0xFFFF, 0x5AA5, 0xFFFE
k4_bg\v: .word 0x4AA, \v, 0
k4_pb\v: .word 0x4A4, 0x1200, 0x4AA, \v, 0
    .endr
k4_s01:  .word 0x4A2, 0x20FF, 0x4A4, 0x1200, 0x4AA, 0x0000, 0
k4_s10:  .word 0x4A2, 0x40FF, 0x4A4, 0x1200, 0x4AA, 0x0000, 0
k4_s11:  .word 0x4A2, 0x60FF, 0x4A4, 0x1200, 0x4AA, 0x0000, 0
k4_shp:  .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0xFFFF, 0x4A4, 0x0CF0, 0x4AC, 0x0004, 0x4AE, 0x003F, 0
k4_w4a4: .word 0x4A4, 0x0CF0, 0
k4_w4a2: .word 0x4A2, 0x00FF, 0
k4_w4a0: .word 0x4A0, 0xFFF0, 0
k4_w4ac: .word 0x4AC, 0x0004, 0
k4_pw6:  .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x40FF, 0x4A6, 0x0006, 0x4AA, 0x0006, 0x4A4, 0x1400, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
k4_xgb:  .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x20FF, 0x4AA, 0x0006, 0x4A2, 0x60FF, 0x4AA, 0x0003, 0x4A2, 0x20FF, 0x4A4, 0x1000, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
k4_o10:  .word 0x4A4, 0x1000, 0

/* ================================================================ the sequences */
    .macro K4BG lab, prog
\lab:   GOP 1, k4_kfb
        GPL8
        GOP 1, \prog
        GDUMP
    .endm
k4_q_none:  GOP 1, k4_kfb
            GPL8
            GDUMP
    .irp v, 0x0000, 0x0001, 0x0003, 0x0100, 0x00FF, 0xFF00, 0xFFFF, 0x5AA5
    K4BG k4_q_bg\v, k4_bg\v
    .endr
k4_q_blo:   GOP 1, k4_kfb
            GPL8
            GOP 6, 0x6A, 0x07
            GOP 6, 0x4AA, 0x00
            GOP 6, 0x6A, 0x06
            GDUMP
k4_q_bhi:   GOP 1, k4_kfb
            GPL8
            GOP 6, 0x6A, 0x07
            GOP 6, 0x4AB, 0x00
            GOP 6, 0x6A, 0x06
            GDUMP
k4_q_bnk:   GPL8
            GOP 1, k4_bg0x0000
            GDUMP
    .irp v, 0x0000, 0x0001, 0x0002, 0x0100, 0xFFFE
    K4BG k4_q_pb\v, k4_pb\v
    .endr
    K4BG k4_q_s01, k4_s01
    K4BG k4_q_s10, k4_s10
    K4BG k4_q_s11, k4_s11

    .macro K4SH lab, prog
\lab:   GOP 1, k4_shp
        GOP 2, 0x0F00, 0x1234
        GOP 2, 0x0F02, 0x5678
        GOP 1, \prog
        GOP 2, 0x0F04, 0x9ABC
        GOP 2, 0x0F06, 0xDEF0
        GOP 0
    .endm
    K4SH k4_q_shn, k4_none
    K4SH k4_q_sh4, k4_w4a4
    K4SH k4_q_sh2, k4_w4a2
    K4SH k4_q_sh0, k4_w4a0
    K4SH k4_q_shc, k4_w4ac

    .irp m, 0x00, 0x40, 0x80, 0xC0, 0x8F, 0xCF
k4_q_r7c\m: GOP 1, gs_pw
            GOP 6, 0x7C, \m
            GOP 2, 0x0F04, 0xF00F
            GOP 0
    .endr
k4_q_roff:  GOP 1, gs_pw
            GOP 4
            GOP 1, k4_pw6
            GOP 5
            GOP 2, 0x0F04, 0xF00F
            GOP 0
    .macro K4TILE
            GOP 6, 0x7C, 0x80
            GOP 6, 0x7E, 0x11
            GOP 6, 0x7E, 0x22
            GOP 6, 0x7E, 0x33
            GOP 6, 0x7E, 0x44
    .endm
k4_q_p6a:   GOP 1, gs_pw
            GOP 4
            GOP 6, 0x6A, 0x06
            GOP 6, 0x6A, 0x05
            GOP 6, 0x6A, 0x07
            GOP 6, 0x6A, 0x05
            GOP 6, 0x6A, 0x06
            K4TILE
            GOP 2, 0x0F04, 0xF00F
            GOP 0
k4_q_p6c:   GOP 1, gs_pw
            GOP 4
            GOP 6, 0x6A, 0x07
            GOP 6, 0x6A, 0x05
            GOP 6, 0x6A, 0x06
            K4TILE
            GOP 2, 0x0F04, 0xF00F
            GOP 0
k4_q_g01:   GOP 1, gs_xg1
            GOP 2, 0x0F04, 0xF00F
            GOP 0
k4_q_g11b:  GOP 1, k4_xgb
            GOP 2, 0x0F04, 0xF00F
            GOP 0

k4_q_pwd:   GOP 1, gs_plw
            GOP 2, 0x0F0A, 0x0FF0
            GOP 7, 0x0F05, 0x3C
            GOP 0
k4_q_pwd0:  GOP 1, gs_plw
            GOP 2, 0x0F0A, 0x0FF0
            GOP 1, k4_o10
            GOP 7, 0x0F05, 0x3C
            GOP 0
k4_q_pwdw:  GOP 1, gs_plw
            GOP 2, 0x0F0A, 0x0FF0
            GOP 1, k4_o10
            GOP 2, 0x0F04, 0x3C3C
            GOP 0
k4_q_pwb:   GPL8
            GOP 1, gs_plw
            GOP 7, 0x0F0B, 0x3C
            GDUMP

/* ESHFT: WA (ascending word feed), WD (descending), B (byte feed) */
    .macro K4WA s, d
k4_pwa\s\()_\d: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0xFFFF, 0x4A4, 0x28F0, 0x4AC, (\d << 4) | \s, 0x4AE, 0x003F, 0
k4_qwa\s\()_\d: GOP 1, k4_pwa\s\()_\d
    .irp i, 0, 2, 4, 6, 8
        GOP 3, 0x0E00 + \i
        GOP 2, 0x0E80 + \i, 0
    .endr
        GOP 0
    .endm
    .macro K4WD s, d
k4_pwd\s\()_\d: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0xFFFF, 0x4A4, 0x28F0, 0x4AC, 0x1000 | (\d << 4) | \s, 0x4AE, 0x003F, 0
k4_qwd\s\()_\d: GOP 1, k4_pwd\s\()_\d
    .irp i, 8, 6, 4, 2, 0
        GOP 3, 0x0E00 + \i
        GOP 2, 0x0E80 + \i, 0
    .endr
        GOP 0
    .endm
    .macro K4BF e, o, s, d
k4_pb\e\s\()_\d: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0xFFFF, 0x4A4, 0x0CF0, 0x4AC, (\d << 4) | \s, 0x4AE, 0x001F, 0
k4_qb\e\s\()_\d: GOP 1, k4_pb\e\s\()_\d
        GOP 7, 0x0E80 + \o, 0x96
        GOP 7, 0x0E81 + \o, 0xC3
        GOP 7, 0x0E82 + \o, 0x5A
        GOP 7, 0x0E83 + \o, 0x3C
        GOP 7, 0x0E84 + \o, 0xE1
        GOP 0
    .endm
    .irp s, 8, 9, 12, 15
    .irp d, 0, 3, 8
    K4WA \s, \d
    .endr
    .endr
    .irp s, 0, 2, 8, 10
    .irp d, 0, 2, 8
    K4WD \s, \d
    .endr
    .endr
    .irp s, 0, 2
    .irp d, 0, 7, 8, 9, 12, 15
    K4BF E, 0, \s, \d
    K4BF O, 1, \s, \d
    .endr
    .endr

/* ================================================================ the row tables (GSP: tag, seq) */
k4_t_pclr:
    GSP "NONE", k4_q_none
    .irp v, 0x0000, 0x0001, 0x0003, 0x0100, 0x00FF, 0xFF00, 0xFFFF, 0x5AA5
    GSP "BGW_\v", k4_q_bg\v
    .endr
    GSP "BGB_LO", k4_q_blo
    GSP "BGB_HI", k4_q_bhi
    GSP "BGW_NK", k4_q_bnk
    .word   0
k4_t_pprsb:
    GSP "BG0", k4_q_pb0x0000
    GSP "BG0001", k4_q_pb0x0001
    GSP "BG0002", k4_q_pb0x0002
    GSP "BG0100", k4_q_pb0x0100
    GSP "BGFFFE", k4_q_pb0xFFFE
    GSP "S01", k4_q_s01
    GSP "S10", k4_q_s10
    GSP "S11", k4_q_s11
    .word   0
k4_t_shra:
    GSP "NONE", k4_q_shn
    GSP "W4A4", k4_q_sh4
    GSP "W4A2", k4_q_sh2
    GSP "W4A0", k4_q_sh0
    GSP "W4AC", k4_q_shc
    .word   0
k4_t_erout:
    .irp m, 0x00, 0x40, 0x80, 0xC0, 0x8F, 0xCF
    GSP "R7C_\m", k4_q_r7c\m
    .endr
    GSP "REGOFF", k4_q_roff
    GSP "P6A", k4_q_p6a
    GSP "P6AC", k4_q_p6c
    GSP "G01", k4_q_g01
    GSP "G11B", k4_q_g11b
    .word   0
k4_t_pwd:
    GSP "PWD", k4_q_pwd
    GSP "PWD0", k4_q_pwd0
    GSP "PWDW", k4_q_pwdw
    GSP "PWB", k4_q_pwb
    .word   0
k4_t_eshft:
    .irp s, 8, 9, 12, 15
    .irp d, 0, 3, 8
    GSP "WA\s\()_\d", k4_qwa\s\()_\d
    .endr
    .endr
    .irp s, 0, 2, 8, 10
    .irp d, 0, 2, 8
    GSP "WD\s\()_\d", k4_qwd\s\()_\d
    .endr
    .endr
    .irp s, 0, 2
    .irp d, 0, 7, 8, 9, 12, 15
    GSP "BE\s\()_\d", k4_qbE\s\()_\d
    GSP "BO\s\()_\d", k4_qbO\s\()_\d
    .endr
    .endr
    .word   0
k4_af_seq:  GDUMP
k4_af_ent:  GSP "AF", k4_af_seq

/* the source row bytes and the per-plane XOR */
k4_src:     .byte 0x96, 0xC3, 0x5A, 0x3C, 0xE1, 0x87, 0x1E, 0x78, 0x69, 0xA5, 0xD2, 0x4B
k4_px:      .byte 0x00, 0x55, 0xAA, 0xFF

/* PWD timed rows: the same address back to back */
TPL k4_sb,  "mov ax, 0xA800; mov es, ax; mov di, 0x0F0B; mov eax, 0x3C3C3C3C"
TPL k4_sw,  "mov ax, 0xA800; mov es, ax; mov di, 0x0F0A; mov eax, 0x3C3C3C3C"
TPL k4_w8,  "mov byte ptr es:[di], al"
tab_k4_p12:
    CASE "PWB12", "b", 512, 64, 8, k4_sb, k4_w8,  v_nil, v_nil, CF_SWEEP
    CASE "PWW12", "w", 512, 64, 8, k4_sw, gs_w16, v_nil, v_nil, CF_SWEEP
    ENDTAB
tab_k4_p14:
    CASE "PWW14", "w", 512, 64, 8, k4_sw, gs_w16, v_nil, v_nil, CF_SWEEP
    ENDTAB

/* ================================================================ the row engine */
/* k4_c16: AL = 1 -> 0x6A <- 01 (16 colours); AL = 0 -> 0x6A bit 0 as found */
k4_c16:
    push    ax
    mov     byte ptr [k4_c16f], al
    test    al, al
    jz      1f
    mov     byte ptr [k4_c16w], 1
    mov     al, 0x01
    jmp     2f
1:  mov     al, byte ptr [q_save+0]
    and     al, 1
2:  out     0x6A, al
    pop     ax
    ret

/* k4_row: SI = a GSP entry -> fill, EGC on, the sequence, EGC off, the X line and the dump */
k4_row:
    pushad
    call    gs_fill
    call    gs_egcon
    mov     si, word ptr [si+2]
    call    gs_ops
    call    gs_egcoff
    popad
    push    si
    mov     si, offset k_X
    call    row_start
    PS      "cfg="
    pop     si
    push    si
    mov     si, word ptr [si]
    call    out_s
    PS      " c16="
    mov     al, byte ptr [k4_c16f]
    call    out_nib
    pop     si
    jmp     gs_xdmp

/* k4_efill: (EGC and GRCG off) plane p bytes 0x0E00+i <- k4_src[i] ^ k4_px[p], 0x0E80+i <- 5A A5.. */
k4_efill:
    pushad
    push    es
    mov     al, 0
    out     0x7C, al
    xor     bx, bx
1:  mov     es, word ptr [gs_segs + bx]
    mov     ax, bx
    shr     ax, 1
    mov     si, ax
    mov     ah, byte ptr [k4_px + si]
    xor     si, si
2:  mov     al, byte ptr [k4_src + si]
    xor     al, ah
    mov     byte ptr es:[0x0E00 + si], al
    mov     al, 0x5A
    test    si, 1
    jz      3f
    mov     al, 0xA5
3:  mov     byte ptr es:[0x0E80 + si], al
    inc     si
    cmp     si, 12
    jb      2b
    add     bx, 2
    cmp     bx, 8
    jb      1b
    pop     es
    popad
    ret

/* k4_erow: SI = a GSP entry -> the ESHFT row: fill, EGC on, sequence, EGC off, 12 bytes a plane */
k4_erow:
    pushad
    call    k4_efill
    call    gs_egcon
    mov     si, word ptr [si+2]
    call    gs_ops
    call    gs_egcoff
    popad
    push    si
    mov     si, offset k_X
    call    row_start
    pop     si
    push    si
    mov     si, word ptr [si]
    call    out_s
    PS      " c16="
    mov     al, byte ptr [k4_c16f]
    call    out_nib
    pop     si
    push    es
    xor     bx, bx
6:  PS      " p"
    mov     ax, bx
    shr     ax, 1
    call    out_nib
    mov     al, '='
    call    out_c
    mov     es, word ptr [gs_segs + bx]
    mov     di, 0x0E80
7:  mov     al, byte ptr es:[di]
    call    out_x2
    inc     di
    cmp     di, 0x0E8C
    jb      7b
    add     bx, 2
    cmp     bx, 8
    jb      6b
    pop     es
    jmp     out_nl

/* k4_list: SI = a GSP table, [k4_eng] 0 = k4_row, 1 = k4_erow */
k4_list:
    push    si
1:  cmp     word ptr [si], 0
    je      2f
    push    si
    .ifdef K15
    mov     si, word ptr [si]           /* kit 15: each row's tag on disk before the row runs */
    mov     ax, 0x04A0
    call    row_mark
    pop     si
    push    si
    .endif
    cmp     byte ptr [k4_eng], 0
    jne     3f
    call    k4_row
    jmp     4f
3:  call    k4_erow
4:  pop     si
    call    vc_rearm
    add     si, 4
    jmp     1b
2:  pop     si
    ret

/* k4_gvx: AL = 0 save, 1 put back (EDX = differing words) GVRAM 0x0000-0x0FFF in 16 colours */
k4_gvx:
    push    ax
    mov     al, 1
    call    k4_c16
    pop     ax
    call    gs_gv
    push    ax
    mov     al, 0
    call    k4_c16
    pop     ax
    ret

/* k4_lsec: SI = name, [k4_tab] = the row table, [k4_eng], [k4_p0] (1: the as-found pass too),
 * [k4_tim] (1: /PWD's timed rows after the passes). Jumped to from sec_<kw>. */
k4_lsec:
    mov     eax, WD_20S
    mov     bx, offset k4_lexit
    call    sec_begin
    mov     byte ptr [k4_gsv], 0
    mov     byte ptr [k4_egc], 0
    mov     byte ptr [k4_c16f], 0
    mov     byte ptr [k4_c16w], 0
    mov     byte ptr [gs_pv], 0
    mov     byte ptr [vc_ph], 0
    mov     byte ptr [vc_msw], 0
    mov     byte ptr [vc_gdisp], 0
    mov     word ptr [vc_to], 0
    mov     word ptr [tag_sfx], 0
    cmp     word ptr [buf_seg], 0
    jne     1f
    mov     si, offset rs_gbuf
    call    skip_line
    jmp     k4_lexit
1:  call    gs_egcoff
    mov     al, 0
    call    k4_gvx
    mov     byte ptr [k4_gsv], 1
    mov     si, offset k_STATE
    call    info_start
    PS      "as_found q04="
    mov     al, 0x04
    call    query9a0
    call    out_x2
    PS      " q07="
    mov     al, 0x07
    call    query9a0
    call    out_x2
    call    vc_mstate
    call    out_nl
    mov     byte ptr [k4_egc], 1
    .ifdef K15
    cmp     byte ptr [k5_afl], 0        /* kit 15 /PPRSF: the first row before any pattern read */
    jne     29f
    .endif
    /* AF: the as-found pattern register, kept for the put-back */
    mov     si, offset k4_taf
    mov     ax, 0x04A0
    call    row_mark
    mov     si, offset k4_af_ent
    call    k4_row
    xor     bx, bx
2:  call    gs_pword
    mov     word ptr [gs_paf + bx], ax
    add     bx, 2
    cmp     bx, 6
    jb      2b
    mov     byte ptr [gs_pv], 1
    .ifdef K15
29:
    .endif
    cmp     byte ptr [k4_p0], 0
    je      3f
    mov     si, offset k4_tpass0
    mov     ax, 0x04A0
    call    row_mark
    mov     si, word ptr [k4_tab]
    call    k4_list
3:  mov     al, 1
    call    k4_c16
    mov     si, offset k4_tpass1
    mov     ax, 0x04A0
    call    row_mark
    mov     si, word ptr [k4_tab]
    call    k4_list
    mov     al, 0
    call    k4_c16
    cmp     byte ptr [k4_tim], 0
    je      k4_lexit
    call    gs_egcon
    mov     si, offset gs_plw
    call    gs_prog
    mov     si, offset tab_k4_p12
    call    vc_list
    mov     si, offset gs_pw
    call    gs_prog
    mov     si, offset tab_k4_p14
    call    vc_list
    call    gs_egcoff
k4_lexit:
    call    sec_disarm
    mov     word ptr [tag_sfx], 0
    mov     al, 0
    call    k4_c16
    cmp     byte ptr [k4_egc], 0
    je      1f
    mov     byte ptr [k4_egc], 0
    call    gs_egcon
    mov     si, offset gs_prs
    call    gs_prog
    cmp     byte ptr [gs_pv], 0
    je      11f
    mov     byte ptr [gs_pv], 0
    call    gs_prest
11: call    gs_egcoff
    mov     si, offset n_gegc
    xor     eax, eax
    call    rs_default
1:  call    vc_grcg0
    cmp     byte ptr [k4_gsv], 0
    je      2f
    mov     byte ptr [k4_gsv], 0
    mov     al, 1
    call    k4_gvx
    mov     si, offset n_ggv
    xor     eax, eax
    mov     cx, 0x0204
    mov     bl, 3
    call    rs_line
2:  cmp     byte ptr [k4_c16w], 0
    je      3f
    call    vc_q9chk
3:  call    sec_end
    ret

    .macro K4LSEC name, tab, eng, p0, tim
    mov     word ptr [k4_tab], offset \tab
    mov     byte ptr [k4_eng], \eng
    mov     byte ptr [k4_p0], \p0
    mov     byte ptr [k4_tim], \tim
    mov     si, offset \name
    jmp     k4_lsec
    .endm

sec_pprsb:
    K4LSEC  nm_pprsb, k4_t_pprsb, 0, 1, 0
sec_pclr:
    K4LSEC  nm_pclr, k4_t_pclr, 0, 1, 0
sec_shra:
    K4LSEC  nm_shra, k4_t_shra, 0, 1, 0
sec_erout:
    K4LSEC  nm_erout, k4_t_erout, 0, 1, 0
sec_pwd:
    K4LSEC  nm_pwd, k4_t_pwd, 0, 1, 1
sec_eshft:
    K4LSEC  nm_eshft, k4_t_eshft, 1, 0, 0

/* ================================================================ /PLNORD */
TPL k4_s0,  "mov ax, 0xA800; mov es, ax; xor di, di; mov eax, 0x55AA55AA"
TPL k4_s1,  "mov ax, 0xA800; mov es, ax; mov di, 1; mov eax, 0x55AA55AA"
TPL k4_s8,  "mov ax, 0xA800; mov es, ax; mov di, 8; mov eax, 0x55AA55AA"
TPL k4_s9,  "mov ax, 0xA800; mov es, ax; mov di, 9; mov eax, 0x55AA55AA"
TPL k4_a4,  "add di, 4"
k4_cw1: CASE "PLN_W1", "w", 1024, 128, 8, k4_s1, gs_w16, k4_a4, v_nil
k4_cd0: CASE "PLN_D0", "d", 512,  64,  8, k4_s0, gs_w32, k4_a4, v_nil
k4_ct0: CASE "TDW_D0", "d", 512,  64,  8, k4_s0, gs_w32, k4_a4, v_nil
k4_cr0: CASE "RMW_D0", "d", 512,  64,  8, k4_s0, gs_w32, k4_a4, v_nil
k4_cw9: CASE "PLN_W9", "w", 1024, 128, 8, k4_s9, gs_w16, k4_a4, v_nil
k4_cd8: CASE "PLN_D8", "d", 512,  64,  8, k4_s8, gs_w32, k4_a4, v_nil
k4_ct8: CASE "TDW_D8", "d", 512,  64,  8, k4_s8, gs_w32, k4_a4, v_nil
k4_cr8: CASE "RMW_D8", "d", 512,  64,  8, k4_s8, gs_w32, k4_a4, v_nil
/* codes: 1 W, 2 D, 3 TDW, 4 RMW, 5 60 VSYNC rises; per DI base 0 / 8 */
k4_cdi0:    .word k4_cw1, k4_cd0, k4_ct0, k4_cr0
k4_cdi8:    .word k4_cw9, k4_cd8, k4_ct8, k4_cr8
k4_o_wd:    .byte 1, 2, 0
k4_o_dw:    .byte 2, 1, 0
k4_o_ww:    .byte 1, 1, 0
k4_o_dd:    .byte 2, 2, 0
k4_o_w60:   .byte 5, 1, 2, 0
k4_o_twd:   .byte 3, 1, 2, 0
k4_o_rwd:   .byte 4, 1, 2, 0
k4_o_w:     .byte 1, 0
k4_o_d:     .byte 2, 0
k4_n_wd:    .asciz "WD"
k4_n_dw:    .asciz "DW"
k4_n_ww:    .asciz "WW"
k4_n_dd:    .asciz "DD"
k4_n_w60:   .asciz "W60"
k4_n_twd:   .asciz "TWD"
k4_n_rwd:   .asciz "RWD"
k4_n_w:     .asciz "W"
k4_n_d:     .asciz "D"
    .p2align 1
k4_ords:    .word k4_n_wd, k4_o_wd, k4_n_dw, k4_o_dw, k4_n_ww, k4_o_ww, k4_n_dd, k4_o_dd
            .word k4_n_w60, k4_o_w60, k4_n_twd, k4_o_twd, k4_n_rwd, k4_o_rwd, 0
k4_ordw:    .word k4_n_w, k4_o_w, 0
k4_ordd:    .word k4_n_d, k4_o_d, 0
k4_n_at:    .asciz "at"

/* k4_tnow: [k4_tacc] += ARTIC ticks since [k4_tlast] (24-bit wrap); call at least every 50 s */
k4_tnow:
    push    eax
    push    ecx
    call    artic_read
    mov     ecx, eax
    sub     eax, dword ptr [k4_tlast]
    and     eax, 0x00FFFFFF
    add     dword ptr [k4_tacc], eax
    mov     dword ptr [k4_tlast], ecx
    pop     ecx
    pop     eax
    ret

/* k4_dos: ` dos=HHMMSSCC` (INT 21h AH=2Ch, each byte hex) */
k4_dos:
    pushad
    mov     ah, 0x2C
    int     0x21
    push    dx
    push    cx
    PS      " dos="
    pop     cx
    mov     al, ch
    call    out_x2
    mov     al, cl
    call    out_x2
    pop     dx
    mov     al, dh
    call    out_x2
    mov     al, dl
    call    out_x2
    popad
    ret

/* k4_grcg: AL = 7C mode, the tile FF 00 FF 00 */
k4_grcg:
    out     0x7C, al
    mov     al, 0xFF
    out     0x7E, al
    mov     al, 0x00
    out     0x7E, al
    mov     al, 0xFF
    out     0x7E, al
    mov     al, 0x00
    out     0x7E, al
    ret

/* k4_pcase: AL = code (1-4), BX = the DI table -> the I line and the R row */
k4_pcase:
    pushad
    movzx   si, al
    dec     si
    shl     si, 1
    mov     si, word ptr [bx + si]
    push    si
    push    ax
    call    k4_tnow
    mov     si, offset k_I
    call    info_start
    PS      "at pass="
    movzx   eax, byte ptr [k4_pass]
    call    out_d
    PS      " seq="
    mov     si, word ptr [k4_oname]
    call    out_s
    PS      " k="
    movzx   eax, byte ptr [k4_k]
    call    out_d
    PS      " di="
    movzx   eax, byte ptr [k4_di]
    call    out_d
    PS      " t="
    mov     eax, dword ptr [k4_tacc]
    call    out_d
    call    k4_dos
    call    out_nl
    pop     ax
    pop     si
    cmp     al, 3
    jne     1f
    mov     al, 0x80
    call    k4_grcg
    jmp     2f
1:  cmp     al, 4
    jne     2f
    mov     al, 0xC0
    call    k4_grcg
2:  call    vc_case
    mov     al, 0
    out     0x7C, al
    popad
    ret

/* k4_w60: 60 VSYNC rises (each poll bounded; an expiry counts in vc_to) */
k4_w60:
    push    cx
    mov     cx, 60
1:  call    vc_rise
    jnc     2f
    inc     word ptr [vc_to]
2:  loop    1b
    pop     cx
    ret

/* k4_oseq: SI = an order entry (name, codes), BX = the DI table */
k4_oseq:
    pushad
    mov     ax, word ptr [si]
    mov     word ptr [k4_oname], ax
    mov     si, word ptr [si+2]
    mov     byte ptr [k4_k], 0
1:  lodsb
    test    al, al
    jz      9f
    cmp     al, 5
    jne     2f
    call    k4_w60
    jmp     1b
2:
    .ifdef K15
    cmp     al, 6                       /* kit 15 /PLNTOG: an event between two rows */
    jb      21f
    call    k5_event
    jmp     1b
21:
    .endif
    inc     byte ptr [k4_k]
    call    k4_pcase
    call    vc_rearm
    jmp     1b
9:  popad
    ret

sec_plnord:
    mov     si, offset nm_plnord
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
    .ifdef K15
    call    k15_int18
    .else
    int     0x18
    .endif
    call    artic_read
    mov     dword ptr [k4_tlast], eax
    mov     dword ptr [k4_tacc], 0
    mov     si, offset k_STATE
    call    info_start
    PS      "w1only="
    mov     al, byte ptr [m_w1only]
    call    out_nib
    PS      " d0only="
    mov     al, byte ptr [m_d0only]
    call    out_nib
    call    vc_mstate
    call    k4_dos
    call    out_nl
    mov     di, offset k4_ords
    cmp     byte ptr [m_w1only], 0
    je      1f
    mov     di, offset k4_ordw
1:  cmp     byte ptr [m_d0only], 0
    je      2f
    mov     di, offset k4_ordd
2:  mov     byte ptr [k4_pass], 1
3:  mov     byte ptr [k4_di], 0
    mov     bx, offset k4_cdi0
4:  mov     si, di
5:  cmp     word ptr [si], 0
    je      6f
    call    k4_oseq
    add     si, 4
    jmp     5b
6:  cmp     byte ptr [k4_di], 0
    jne     7f
    mov     byte ptr [k4_di], 8
    mov     bx, offset k4_cdi8
    jmp     4b
7:  inc     byte ptr [k4_pass]
    cmp     byte ptr [k4_pass], 6
    jbe     3b
k4_plexit:
    call    sec_disarm
    mov     word ptr [tag_sfx], 0
    call    vc_grcg0
    call    vc_grest
    mov     si, offset k_I
    call    info_start
    PS      "sync_to="
    movzx   eax, word ptr [vc_to]
    call    out_d
    call    out_nl
    call    sec_end
    ret

/* ================================================================ /W2M */
sec_w2m:
    mov     si, offset nm_w2m
    mov     eax, WD_20S
    mov     bx, offset k4_w2exit
    call    sec_begin
    mov     byte ptr [k4_k], 0
1:  mov     eax, T_1S * 10
    call    vc_wait
    call    vc_rearm
    add     byte ptr [k4_k], 10
    mov     si, offset k_X
    call    row_start
    PS      "t="
    movzx   eax, byte ptr [k4_k]
    call    out_d
    call    k4_dos
    call    out_nl
    call    out_flush
    cmp     byte ptr [k4_k], 120
    jb      1b
k4_w2exit:
    call    sec_disarm
    call    sec_end
    ret

sfx_k4o:    .asciz "_O"

    VARS
k4_gsv:     .byte 0
k4_egc:     .byte 0
k4_c16f:    .byte 0
k4_c16w:    .byte 0
k4_eng:     .byte 0
k4_p0:      .byte 0
k4_tim:     .byte 0
k4_pass:    .byte 0
k4_di:      .byte 0
k4_k:       .byte 0
m_w1only:   .byte 0
m_d0only:   .byte 0
    .p2align 1
k4_tab:     .word 0
k4_oname:   .word 0
    .p2align 2
k4_tacc:    .long 0
k4_tlast:   .long 0
    ENDVARS
