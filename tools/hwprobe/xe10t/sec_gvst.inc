/* sec_gvst.inc - /GVST (XE10L.COM): GVRAM and EGC store variants (K4.1, K4.3, K4.5, K4.6).
 *
 * Timed rows (R rows, the harness's control and body), each window started 2 ms after the
 * VSYNC fall (_A, on the active lines) or at the VSYNC rise (_V, in the vertical blank), in
 * 640x400 at 24 kHz (INT 18h AH=42h CH=C0, AH=40h: _24A, _24V) and at 31 kHz (AH=30h AL=0C
 * BH=2x, then AH=42h/40h: _31A, _31V). n = 512 per window, every row inside offsets
 * 0x0000-0x0FFF of the planes (DI masked):
 *  GRCG off  GRW (word load: the TCR read's matched control), GW, GD (word, dword store),
 *            GW3 (word store at DI = 3, across a dword), SWD2 (word store, DI += 2); the dword
 *            store after a GVRAM load (SDR), an I/O read of 0x60 (SDI), a RAM store (SDM), with
 *            1-3 nops more in the step (SDP1-SDP3, the store's place in the 16-byte line moves
 *            for units 2-8), and DI += 8 / 80 (SDD8, SDD80) (K4.3: XE10V-XE10-MISAL1.TXT:135)
 *  0x7C = 80 TCRW (the compare read), TDE2 (TDW word, DI = 0, += 2), TDO2 / TDO4 (DI = 1,
 *            += 2 / += 4: the odd-DI order, XE10V-XE10-MISAL2.TXT:135)
 *  EGC       EGCW / EGCD (word / dword store, FG feed: fgbg 40FF, ope 1400, the gfxbenc2 EGC1400
 *            shape of /EGC), EGCWB (BG feed, fgbg 20FF), EGCRW (read + write, ope 3100, the
 *            /EGC copy shape), EGCCP / EGCCS (read + write, ope 28F0, sft 0 / 5: the shifted
 *            copy); the machine's same-page read + write is 677 ns (docs/probes/EGCP.TXT)
 * Write-side rows (X GVST EGC, K4.6), with the display as found: planes B, R, G, E bytes
 * 0x0F00-0x0F0F set to p*40+i, one store under the EGC, the 16 bytes of each plane read back
 * with the EGC off. Only planes B, R, G (0-2) are measured when the as-found mode is 8 colours
 * (STATE q04=00): plane E (0xE0000) is then unmapped and reads FF (p3=FF..FF), so neither the
 * fill, the store nor the pattern register's plane 3 is seen there. ROP F0 with the CPU feeding the shifter (ope 0CF0): word at +4 and +5,
 * dword at +4..+7, byte at +5; the same word stores with sft bit 12 (descending); the pattern
 * feed (ope 1000) with fgbg bits 14:13 = 00, 01, 10, 11 (FG 9, BG 6); FG 0C and MASK 00FF
 * written while 14:13 = 11 (G11M) and FG 0C while 00 (G00F), then a store with 10. NP2kai
 * (io/egc.c egc_w16) takes MASK only while 14:13 = 00 and FG/BG always. G00 is preceded by a
 * pattern load (ope 1200, a word store at 0x0F08), so it does not depend on earlier sections.
 * Pattern register rows (X GVST PAT cfg=..., first in the section): the same fill, then a
 * sequence, then the dump: ope 1000, fgbg 00FF, MASK FFFF, a word store at 0x0F04 writes the
 * pattern register to bytes 4-5 of every plane (the fill makes each offset's bytes unique, so a
 * dump names the offset the register was loaded from). AF1 is the as-found register (dump
 * only), G00A the as-found register under the old G00 setup (FG/BG written first). Then a load
 * from 0x0F08 by a write with ope[9:8] = 10 (PW8, PWC at 0x0F0C, PWB a byte at 0x0F0B), by a
 * compare read (ope 3100: PRC word 0x0F0A, PRB byte 0x0F0B), by a normal read of plane 1 (PRN1,
 * ope 1100 fgbg 01FF), with ope[9:8] = 00 and 11 (PR00, PW11, PR11), and the PW8 load followed
 * by: the EGC off and on (PEM), 0x6A 04/05 only (P6A), 0x7C 00/80 only (P7C), FG 0C or BG 03
 * written while 14:13 = 00 (PFG0, PBG0), a load by write at 0x0F0C under MASK 00FF (PWM),
 * FG 9 while 10 only (PFG1), BG 6 while 01 only (PBG1), the old G00 FG/BG setup (PFG2), MASK
 * while 11 (PMK), 0x4A0/0x4AC/0x4AE (PAC), NP2kai's reset values (PPRS). NP2kai mem/memegc.c loads the
 * register on a read when ope & 0x0300 = 0x0100 (all planes, egc_readword) and on a write
 * when 0x0200, before the operation (egc_writeword); the Xe10 loads only the selected plane
 * on a normal read (docs/probes/egc-conformance/xe10/EGCREAD.CSV RD02_PAT_S*). /PSEED leaves
 * the register at 5AA5/3CC3/9669 (planes 0-2) instead of as found, so the next boot's AF1
 * shows whether it survives a reboot.
 * The 0x4A0-0x4AE registers are only written (word OUT), never read.
 * RESTORE: GVRAM offsets 0x0000-0x0FFF of the four planes saved to the buffer and copied
 * back; the EGC registers to NP2kai's reset values (egc_reset), the EGC and the GRCG off;
 * the pattern register's planes 0-2 to AF1 (loaded from 0x0F08 and dumped again: EGC_PAT0-2;
 * with /PSEED the seed, EGC_PSEED0-2); AH=30h as found; the graphics display as found.
 */

TPL gs_s0,  "mov ax, 0xA800; mov es, ax; xor di, di; mov eax, 0x55AA55AA; xor bx, bx"
TPL gs_s1,  "mov ax, 0xA800; mov es, ax; mov di, 1; mov eax, 0x55AA55AA; xor bx, bx"
TPL gs_s3,  "mov ax, 0xA800; mov es, ax; mov di, 3; mov eax, 0x55AA55AA; xor bx, bx"
TPL gs_r16, "mov bx, word ptr es:[di]"
TPL gs_w16, "mov word ptr es:[di], ax"
TPL gs_w32, "mov dword ptr es:[di], eax"
TPL gs_rw,  "mov bx, word ptr es:[di]; mov word ptr es:[di], bx"
TPL gs_a2,  "add di, 2; and di, 0x0FFF"
TPL gs_a4,  "add di, 4; and di, 0x0FFF"
TPL gs_a8,  "add di, 8; and di, 0x0FFF"
TPL gs_a80, "add di, 80; and di, 0x0FFF"
TPL gs_ar,  "mov cx, word ptr es:[di+0x800]; add di, 4; and di, 0x07FF"
TPL gs_ai,  "in al, 0x60; add di, 4; and di, 0x0FFF"
TPL gs_am,  "mov dword ptr [scratch], eax; add di, 4; and di, 0x0FFF"
TPL gs_ap1, "add di, 4; and di, 0x0FFF; nop"
TPL gs_ap2, "add di, 4; and di, 0x0FFF; nop; nop"
TPL gs_ap3, "add di, 4; and di, 0x0FFF; nop; nop; nop"

tab_gs_pl:
    CASE "GRW",   "w", 512, 64, 8, gs_s0, gs_r16, gs_a4,  v_nil, CF_BUF
    CASE "GW",    "w", 512, 64, 8, gs_s0, gs_w16, gs_a4,  v_nil, CF_BUF | CF_SWEEP
    CASE "GD",    "d", 512, 64, 8, gs_s0, gs_w32, gs_a4,  v_nil, CF_BUF | CF_SWEEP
    CASE "GW3",   "w", 512, 64, 8, gs_s3, gs_w16, gs_a4,  v_nil, CF_BUF | CF_SWEEP
    CASE "SWD2",  "w", 512, 64, 8, gs_s0, gs_w16, gs_a2,  v_nil, CF_BUF
    CASE "SDR",   "d", 512, 64, 8, gs_s0, gs_w32, gs_ar,  v_nil, CF_BUF
    CASE "SDI",   "d", 512, 64, 8, gs_s0, gs_w32, gs_ai,  v_nil, CF_BUF
    CASE "SDM",   "d", 512, 64, 8, gs_s0, gs_w32, gs_am,  v_nil, CF_BUF
    CASE "SDP1",  "d", 512, 64, 8, gs_s0, gs_w32, gs_ap1, v_nil, CF_BUF
    CASE "SDP2",  "d", 512, 64, 8, gs_s0, gs_w32, gs_ap2, v_nil, CF_BUF
    CASE "SDP3",  "d", 512, 64, 8, gs_s0, gs_w32, gs_ap3, v_nil, CF_BUF
    CASE "SDD8",  "d", 512, 64, 8, gs_s0, gs_w32, gs_a8,  v_nil, CF_BUF
    CASE "SDD80", "d", 512, 64, 8, gs_s0, gs_w32, gs_a80, v_nil, CF_BUF
    ENDTAB
tab_gs_tcr:
    CASE "TCRW",  "w", 512, 64, 8, gs_s0, gs_r16, gs_a4,  v_nil, CF_BUF
    CASE "TDE2",  "w", 512, 64, 8, gs_s0, gs_w16, gs_a2,  v_nil, CF_BUF | CF_SWEEP
    CASE "TDO2",  "w", 512, 64, 8, gs_s1, gs_w16, gs_a2,  v_nil, CF_BUF | CF_SWEEP
    CASE "TDO4",  "w", 512, 64, 8, gs_s1, gs_w16, gs_a4,  v_nil, CF_BUF | CF_SWEEP
    ENDTAB
tab_gs_ew:
    CASE "EGCW",  "w", 512, 64, 8, gs_s0, gs_w16, gs_a2,  v_nil, CF_BUF | CF_SWEEP
    CASE "EGCD",  "d", 512, 64, 8, gs_s0, gs_w32, gs_a4,  v_nil, CF_BUF | CF_SWEEP
    ENDTAB
tab_gs_eb:
    CASE "EGCWB", "w", 512, 64, 8, gs_s0, gs_w16, gs_a2,  v_nil, CF_BUF | CF_SWEEP
    ENDTAB
tab_gs_ec:
    CASE "EGCRW", "pair", 512, 64, 8, gs_s0, gs_rw, gs_a2, v_nil, CF_BUF
    ENDTAB
tab_gs_ep:
    CASE "EGCCP", "pair", 512, 64, 8, gs_s0, gs_rw, gs_a2, v_nil, CF_BUF
    ENDTAB
tab_gs_es:
    CASE "EGCCS", "pair", 512, 64, 8, gs_s0, gs_rw, gs_a2, v_nil, CF_BUF
    ENDTAB
tl_gvst:    .word tab_gs_pl, tab_gs_tcr, tab_gs_ew, tab_gs_eb, tab_gs_ec, tab_gs_ep, tab_gs_es, 0

gs_pw:  .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4AA, 0x0006, 0x4A4, 0x1400, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_pb:  .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x20FF, 0x4A6, 0x0009, 0x4AA, 0x0006, 0x4A4, 0x1400, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_pc:  .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x00FF, 0x4A6, 0x0009, 0x4A4, 0x3100, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_pp:  .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x00FF, 0x4A4, 0x28F0, 0x4AC, 0x0000, 0x4AE, 0x0FFF, 0
gs_ps:  .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x00FF, 0x4A4, 0x28F0, 0x4AC, 0x0005, 0x4AE, 0x0FFF, 0
gs_prs: .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x00FF, 0x4A4, 0x0000, 0x4A6, 0x0000, 0x4AA, 0x0000, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_xr:  .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x00FF, 0x4A4, 0x0CF0, 0x4AC, 0x0000, 0x4AE, 0x00FF, 0
gs_xd:  .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x00FF, 0x4A4, 0x0CF0, 0x4AC, 0x1000, 0x4AE, 0x00FF, 0
    .irp g, 0, 1, 2, 3
gs_xg\g: .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4A2, 0x20FF, 0x4AA, 0x0006, 0x4A2, (\g << 13) | 0x00FF, 0x4A4, 0x1000, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
    .endr
gs_xgm: .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4A2, 0x60FF, 0x4A8, 0x00FF, 0x4A6, 0x000C, 0x4A2, 0x40FF, 0x4A4, 0x1000, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_xgf: .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4A2, 0x00FF, 0x4A6, 0x000C, 0x4A8, 0xFFFF, 0x4A2, 0x40FF, 0x4A4, 0x1000, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_pd:  .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0xFFFF, 0x4A4, 0x1000, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_plw: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0xFFFF, 0x4A4, 0x1200, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_plc: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0xFFFF, 0x4A4, 0x3100, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_pn1: .word 0x4A0, 0xFFF0, 0x4A2, 0x01FF, 0x4A8, 0xFFFF, 0x4A4, 0x1100, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_p11: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0xFFFF, 0x4A4, 0x1300, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_pfg: .word 0x4A2, 0x00FF, 0x4A6, 0x000C, 0
gs_pbg: .word 0x4A2, 0x00FF, 0x4AA, 0x0003, 0
gs_pf2: .word 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4A2, 0x20FF, 0x4AA, 0x0006, 0x4A2, 0x00FF, 0
gs_pmk: .word 0x4A2, 0x60FF, 0x4A8, 0x00FF, 0x4A2, 0x00FF, 0
gs_pac: .word 0x4A0, 0xFFF0, 0x4AC, 0x0005, 0x4AE, 0x0007, 0
gs_po0: .word 0x4A4, 0x0000, 0
gs_plm: .word 0x4A0, 0xFFF0, 0x4A2, 0x00FF, 0x4A8, 0x00FF, 0x4A4, 0x1200, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
gs_pf1: .word 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4A2, 0x00FF, 0
gs_pb1: .word 0x4A2, 0x20FF, 0x4AA, 0x0006, 0x4A2, 0x00FF, 0

/* the pattern-row sequences: op, a, b (1 program a, 2 word store a <- b, 3 word load a,
 * 4 EGC off, 5 EGC on, 6 out a <- b, 7 byte store a <- b, 8 byte load a, 0 end) */
    .macro GOP op, a=0, b=0
    .word   \op, \a, \b
    .endm
    .macro GPL8
    GOP     1, gs_plw
    GOP     2, 0x0F08, 0x0FF0
    .endm
    .macro GDUMP
    GOP     1, gs_pd
    GOP     2, 0x0F04, 0x0FF0
    GOP     0
    .endm
gs_q_af1:  GDUMP
gs_q_g0a:  GOP 1, gs_xg0
           GOP 2, 0x0F04, 0x0FF0
           GOP 0
gs_q_pw8:  GPL8
           GDUMP
gs_q_pwc:  GOP 1, gs_plw
           GOP 2, 0x0F0C, 0x0FF0
           GDUMP
gs_q_pwb:  GPL8
           GOP 1, gs_plw
           GOP 7, 0x0F0B, 0x3C
           GDUMP
gs_q_prc:  GOP 1, gs_plc
           GOP 3, 0x0F0A
           GDUMP
gs_q_prb:  GPL8
           GOP 1, gs_plc
           GOP 8, 0x0F0B
           GDUMP
gs_q_pn1:  GPL8
           GOP 1, gs_pn1
           GOP 3, 0x0F0C
           GDUMP
gs_q_pr0:  GPL8
           GOP 1, gs_pd
           GOP 3, 0x0F0A
           GDUMP
gs_q_pw11: GPL8
           GOP 1, gs_p11
           GOP 2, 0x0F0C, 0x0FF0
           GDUMP
gs_q_pr11: GPL8
           GOP 1, gs_p11
           GOP 3, 0x0F0C
           GDUMP
gs_q_pem:  GPL8
           GOP 4
           GOP 5
           GDUMP
gs_q_p6a:  GPL8
           GOP 6, 0x6A, 0x07
           GOP 6, 0x6A, 0x04
           GOP 6, 0x6A, 0x05
           GOP 6, 0x6A, 0x06
           GDUMP
gs_q_p7c:  GPL8
           GOP 6, 0x7C, 0x00
           GOP 6, 0x7C, 0x80
           GDUMP
gs_q_pfg:  GPL8
           GOP 1, gs_pfg
           GDUMP
gs_q_pbg:  GPL8
           GOP 1, gs_pbg
           GDUMP
gs_q_pwm:  GPL8
           GOP 1, gs_plm
           GOP 2, 0x0F0C, 0x0FF0
           GDUMP
gs_q_pf1:  GPL8
           GOP 1, gs_pf1
           GDUMP
gs_q_pb1:  GPL8
           GOP 1, gs_pb1
           GDUMP
gs_q_pf2:  GPL8
           GOP 1, gs_pf2
           GDUMP
gs_q_pmk:  GPL8
           GOP 1, gs_pmk
           GDUMP
gs_q_pac:  GPL8
           GOP 1, gs_pac
           GDUMP
gs_q_prs:  GPL8
           GOP 1, gs_prs
           GDUMP
    .ifdef LGH
/* XE10H (todo/probe-corrections/xauto-split-steps.md (b)): PPRS split, FG 0009 and BG 0006 set
 * before the pattern load, then one write group, then the dump */
gs_kfb: .word 0x4A2, 0x40FF, 0x4A6, 0x0009, 0x4A2, 0x20FF, 0x4AA, 0x0006, 0x4A2, 0x00FF, 0
gs_kf1: .word 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x00FF, 0
gs_kf2: .word 0x4A4, 0x0000, 0
gs_kf3: .word 0x4A4, 0x1200, 0x4A6, 0x0000, 0
gs_kf4: .word 0x4A4, 0x1200, 0x4AA, 0x0000, 0
gs_kf5: .word 0x4A4, 0x0000, 0x4A6, 0x0000, 0
gs_kf6: .word 0x4A4, 0x0000, 0x4AA, 0x0000, 0
gs_kf7: .word 0x4AC, 0x0000, 0x4AE, 0x000F, 0
    .irp n, 1, 2, 3, 4, 5, 6, 7
gs_q_kf\n: GOP 1, gs_kfb
           GPL8
           GOP 1, gs_kf\n
           GDUMP
    .endr
/* G11B: BG 6, then BG 3 written under 14:13 = 11, a BG-fed store; the Xe10 takes BG 3
 * (docs/probes/KIT13-XE10-GVSTH.TXT:75 `G11B k=0 p0=00010203FFFF`) */
gs_xgb: .word 0x4A0, 0xFFF0, 0x4A2, 0x0000, 0x4A8, 0xFFFF, 0x4A2, 0x20FF, 0x4AA, 0x0006, 0x4A2, 0x60FF, 0x4AA, 0x0003, 0x4A2, 0x20FF, 0x4A4, 0x1000, 0x4AC, 0x0000, 0x4AE, 0x000F, 0
    .endif
gs_q_pl8:  GPL8
           GOP 0
gs_q_rest: GPL8
           GDUMP

    .macro GSP tag, seq
    .word   901f, \seq
    .pushsection .text, 1
901: .asciz "\tag"
    .popsection
    .endm
gs_ptab:
    GSP "AF1", gs_q_af1
    GSP "G00A", gs_q_g0a
    GSP "PW8", gs_q_pw8
    GSP "PWC", gs_q_pwc
    GSP "PWB", gs_q_pwb
    GSP "PRC", gs_q_prc
    GSP "PRB", gs_q_prb
    GSP "PRN1", gs_q_pn1
    GSP "PR00", gs_q_pr0
    GSP "PW11", gs_q_pw11
    GSP "PR11", gs_q_pr11
    GSP "PEM", gs_q_pem
    GSP "P6A", gs_q_p6a
    GSP "P7C", gs_q_p7c
    GSP "PFG0", gs_q_pfg
    GSP "PBG0", gs_q_pbg
    GSP "PWM", gs_q_pwm
    GSP "PFG1", gs_q_pf1
    GSP "PBG1", gs_q_pb1
    GSP "PFG2", gs_q_pf2
    GSP "PMK", gs_q_pmk
    GSP "PAC", gs_q_pac
    GSP "PPRS", gs_q_prs
    .ifdef LGH
    GSP "PPRS_FB", gs_q_kf1
    GSP "PPRS_OPE", gs_q_kf2
    GSP "PPRS_FG0", gs_q_kf3
    GSP "PPRS_BG0", gs_q_kf4
    GSP "PPRS_OFG0", gs_q_kf5
    GSP "PPRS_OBG0", gs_q_kf6
    GSP "PPRS_SFT", gs_q_kf7
    .endif
    GSP "AF2", gs_q_af1
    .word   0
gs_seed:    .word 0x5AA5, 0x3CC3, 0x9669

    .macro GSX tag, regs, kind
    .word   901f, \regs, \kind
    .pushsection .text, 1
901: .asciz "\tag"
    .popsection
    .endm
gs_xtab:
    GSX "R_W4", gs_xr, 0
    GSX "R_W5", gs_xr, 1
    GSX "R_D4", gs_xr, 2
    GSX "R_D5", gs_xr, 3
    GSX "R_D6", gs_xr, 4
    GSX "R_D7", gs_xr, 5
    GSX "R_B5", gs_xr, 6
    GSX "DSC_W4", gs_xd, 0
    GSX "DSC_W5", gs_xd, 1
    GSX "G00", gs_xg0, 0x10
    GSX "G01", gs_xg1, 0
    GSX "G10", gs_xg2, 0
    GSX "G11", gs_xg3, 0
    GSX "G11M", gs_xgm, 0
    GSX "G00F", gs_xgf, 0
    .ifdef LGH
    GSX "G11B", gs_xgb, 0
    .endif
    .word   0

gs_segs:    .word 0xA800, 0xB000, 0xB800, 0xE000
tc_gvst:    .asciz "GVRAM 0x0000-0x0FFF x4 planes(saved,restored) 0x7C=80/00 0x7E 0x6A=07,05,06/07,04,06 0x4A0-0x4AE(word OUT only; NP2kai reset values after) EGC pattern register(planes 0-2 as found, /PSEED: 5AA5/3CC3/9669) INT18h AH=42/40/41, AH=30/31/0C then as found"
nm_gvst:    .asciz "GVST"
sfx_g24a:   .asciz "_24A"
sfx_g24v:   .asciz "_24V"
sfx_g31a:   .asciz "_31A"
sfx_g31v:   .asciz "_31V"
md_g31:     .asciz "31"
rs_gbuf:    .asciz "nobuffer"
rs_gm31:    .asciz "mode31"
n_ggv:      .asciz "GVRAM_0000_0FFF"
n_gegc:     .asciz "EGC_REGS"
n_gq07:     .asciz "Q9A07_EGC"
tg_gx:      .asciz "EGCX"
tg_gp:      .asciz "EGCPAT"
n_gpat0:    .asciz "EGC_PAT0"
n_gpat1:    .asciz "EGC_PAT1"
n_gpat2:    .asciz "EGC_PAT2"
n_gpsd0:    .asciz "EGC_PSEED0"
n_gpsd1:    .asciz "EGC_PSEED1"
n_gpsd2:    .asciz "EGC_PSEED2"
    .p2align 1
gs_npat:    .word n_gpat0, n_gpat1, n_gpat2
gs_npsd:    .word n_gpsd0, n_gpsd1, n_gpsd2
kw_pseed:   .asciz "PSEED"

gs_egcon:
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x05
    out     0x6A, al
    mov     al, 0x80
    out     0x7C, al
    mov     al, 0x06
    out     0x6A, al
    ret
gs_egcoff:
    mov     al, 0x07
    out     0x6A, al
    mov     al, 0x04
    out     0x6A, al
    mov     al, 0x06
    out     0x6A, al
    mov     al, 0
    out     0x7C, al
    ret

gs_prog:
    push    ax
    push    dx
    push    si
    mov     al, 0x07
    out     0x6A, al
1:  lodsw
    test    ax, ax
    jz      2f
    mov     dx, ax
    lodsw
    out     dx, ax
    jmp     1b
2:  mov     al, 0x06
    out     0x6A, al
    pop     si
    pop     dx
    pop     ax
    ret

gs_gv:
    push    ax
    push    bx
    push    cx
    push    si
    push    di
    push    ds
    push    es
    xor     edx, edx
    xor     bx, bx
1:  mov     cx, word ptr cs:[gs_segs + bx]
    mov     di, bx
    shl     di, 11
    push    ax
    test    al, al
    jnz     2f
    mov     ds, cx
    mov     es, word ptr cs:[buf_seg]
    xor     si, si
    jmp     3f
2:  mov     es, cx
    mov     ds, word ptr cs:[buf_seg]
    mov     si, di
    mov     di, 0
3:  push    si
    push    di
    mov     cx, 0x0800
    cld
    rep     movsw
    pop     di
    pop     si
    pop     ax
    test    al, al
    jz      5f
    mov     cx, 0x0800
4:  push    ax
    mov     ax, word ptr [si]
    cmp     ax, word ptr es:[di]
    pop     ax
    je      41f
    inc     edx
41: add     si, 2
    add     di, 2
    loop    4b
5:  add     bx, 2
    cmp     bx, 8
    jb      1b
    pop     es
    pop     ds
    pop     di
    pop     si
    pop     cx
    pop     bx
    pop     ax
    ret

gs_phase:
    call    vc_rearm
    mov     al, 0
    out     0x7C, al
    mov     si, offset tab_gs_pl
    call    vc_list
    mov     al, 0x80
    out     0x7C, al
    mov     al, 0xFF
    out     0x7E, al
    mov     al, 0x00
    out     0x7E, al
    mov     al, 0xFF
    out     0x7E, al
    mov     al, 0x00
    out     0x7E, al
    mov     si, offset tab_gs_tcr
    call    vc_list
    mov     al, 0
    out     0x7C, al
    call    vc_rearm
    mov     byte ptr [gs_egc], 1
    call    gs_egcon
    mov     si, offset gs_pw
    call    gs_prog
    mov     si, offset tab_gs_ew
    call    vc_list
    mov     si, offset gs_pb
    call    gs_prog
    mov     si, offset tab_gs_eb
    call    vc_list
    mov     si, offset gs_pc
    call    gs_prog
    mov     si, offset tab_gs_ec
    call    vc_list
    mov     si, offset gs_pp
    call    gs_prog
    mov     si, offset tab_gs_ep
    call    vc_list
    mov     si, offset gs_ps
    call    gs_prog
    mov     si, offset tab_gs_es
    call    vc_list
    mov     si, offset gs_prs
    call    gs_prog
    call    gs_egcoff
    ret

gs_av:
    mov     byte ptr [vc_ph], 1
    mov     word ptr [tag_sfx], ax
    push    bx
    call    gs_phase
    pop     bx
    mov     byte ptr [vc_ph], 2
    mov     word ptr [tag_sfx], bx
    call    gs_phase
    mov     byte ptr [vc_ph], 0
    mov     word ptr [tag_sfx], 0
    ret

/* gs_fill: planes B, R, G, E bytes 0x0F00-0x0F0F <- p*40+i (EGC and GRCG off) */
gs_fill:
    pushad
    push    es
    mov     al, 0
    out     0x7C, al
    xor     bx, bx
1:  mov     es, word ptr [gs_segs + bx]
    mov     di, 0x0F00
    mov     al, bl
    shl     al, 5
2:  mov     byte ptr es:[di], al
    inc     al
    inc     di
    cmp     di, 0x0F10
    jb      2b
    add     bx, 2
    cmp     bx, 8
    jb      1b
    pop     es
    popad
    ret

/* gs_ops: SI = a pattern-row sequence (GOP triples), run with the EGC on, ES = 0xA800 */
gs_ops:
    pushad
    push    es
    mov     ax, 0xA800
    mov     es, ax
1:  lodsw
    test    ax, ax
    jz      9f
    mov     bx, ax
    lodsw
    mov     cx, ax
    lodsw
    mov     dx, ax
    mov     di, cx
    cmp     bx, 1
    jne     2f
    push    si
    mov     si, cx
    call    gs_prog
    pop     si
    jmp     1b
2:  cmp     bx, 2
    jne     3f
    mov     word ptr es:[di], dx
    jmp     1b
3:  cmp     bx, 3
    jne     4f
    mov     ax, word ptr es:[di]
    jmp     1b
4:  cmp     bx, 4
    jne     5f
    call    gs_egcoff
    jmp     1b
5:  cmp     bx, 5
    jne     6f
    call    gs_egcon
    jmp     1b
6:  cmp     bx, 6
    jne     7f
    mov     al, dl
    mov     dx, cx
    out     dx, al
    jmp     1b
7:  cmp     bx, 7
    jne     8f
    mov     byte ptr es:[di], dl
    jmp     1b
8:  mov     al, byte ptr es:[di]
    jmp     1b
9:  pop     es
    popad
    ret

/* gs_xdmp: ` p0=.. p1=.. p2=.. p3=..` (bytes 0x0F00-0x0F0F of each plane, EGC off), newline */
gs_xdmp:
    push    es
    xor     bx, bx
6:  PS      " p"
    mov     ax, bx
    shr     ax, 1
    call    out_nib
    mov     al, '='
    call    out_c
    mov     es, word ptr [gs_segs + bx]
    mov     di, 0x0F00
7:  mov     al, byte ptr es:[di]
    call    out_x2
    inc     di
    cmp     di, 0x0F10
    jb      7b
    add     bx, 2
    cmp     bx, 8
    jb      6b
    pop     es
    jmp     out_nl

gs_x1:
    pushad
    push    es
    call    gs_fill
    call    gs_egcon
    test    word ptr [si+4], 0x10
    jz      1f
    push    si
    mov     si, offset gs_q_pl8
    call    gs_ops
    pop     si
1:  push    si
    mov     si, word ptr [si+2]
    call    gs_prog
    pop     si
    mov     ax, 0xA800
    mov     es, ax
    mov     cx, word ptr [si+4]
    and     cx, 0x0F
    mov     eax, 0x0FF0F00F
    cmp     cx, 0
    jne     3f
    mov     word ptr es:[0x0F04], ax
    jmp     9f
3:  cmp     cx, 1
    jne     4f
    mov     word ptr es:[0x0F05], ax
    jmp     9f
4:  cmp     cx, 6
    jne     5f
    mov     byte ptr es:[0x0F05], 0x3C
    jmp     9f
5:  mov     bx, cx
    add     bx, 0x0F04 - 2
    mov     dword ptr es:[bx], eax
9:  mov     si, offset gs_prs
    call    gs_prog
    call    gs_egcoff
    pop     es
    popad
    push    si
    mov     si, offset k_X
    call    row_start
    PS      "EGC "
    pop     si
    push    si
    mov     si, word ptr [si]
    call    out_s
    pop     si
    PS      " k="
    mov     ax, word ptr [si+4]
    call    out_nib
    jmp     gs_xdmp

/* gs_p1: SI = a gs_ptab entry: fill, the EGC on, the sequence (it ends with the dump store),
 * the EGC off, `X GVST PAT cfg=<tag>` and the 16 bytes of each plane. No register reset
 * between the rows: every row after AF1/G00A loads the register itself. */
gs_p1:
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
    PS      "PAT cfg="
    pop     si
    push    si
    mov     si, word ptr [si]
    call    out_s
    pop     si
    jmp     gs_xdmp

/* gs_pword: BX = plane*2 -> AX = the word at 0x0F04 of that plane (EGC off) */
gs_pword:
    push    es
    mov     es, word ptr [gs_segs + bx]
    mov     ax, word ptr es:[0x0F04]
    pop     es
    ret

/* gs_prest: the pattern register's planes 0-2 back to AF1 (/PSEED: the seed): the value at
 * 0x0F08, its complement at 0x0F04, a load by write and the dump; three RESTORE lines. The
 * caller has the EGC on with NP2kai's reset values written; ope is left at 0000 after. */
gs_prest:
    pushad
    push    es
    call    gs_egcoff
    mov     si, offset gs_paf
    cmp     byte ptr [m_pseed], 0
    je      1f
    mov     si, offset gs_seed
1:  xor     bx, bx
2:  mov     es, word ptr [gs_segs + bx]
    mov     ax, word ptr [si + bx]
    mov     word ptr es:[0x0F08], ax
    not     ax
    mov     word ptr es:[0x0F04], ax
    add     bx, 2
    cmp     bx, 6
    jb      2b
    call    gs_egcon
    push    si
    mov     si, offset gs_q_rest
    call    gs_ops
    mov     si, offset gs_po0
    call    gs_prog
    pop     si
    call    gs_egcoff
    xor     bx, bx
3:  call    gs_pword
    movzx   edx, ax
    movzx   eax, word ptr [si + bx]
    push    si
    push    bx
    mov     cx, 0x0004
    mov     di, offset gs_npat
    cmp     byte ptr [m_pseed], 0
    je      4f
    mov     cx, 0x0104
    mov     di, offset gs_npsd
4:  mov     si, word ptr [di + bx]
    mov     bl, 3
    call    rs_line
    pop     bx
    pop     si
    add     bx, 2
    cmp     bx, 6
    jb      3b
    pop     es
    popad
    ret

gs_pat:
    mov     si, offset tg_gp
    mov     ax, 0x4A0
    call    row_mark
    mov     byte ptr [gs_egc], 1
    mov     si, offset gs_ptab
1:  cmp     word ptr [si], 0
    je      3f
    call    gs_p1
    cmp     si, offset gs_ptab
    jne     2f
    push    bx
    xor     bx, bx
21: call    gs_pword
    mov     word ptr [gs_paf + bx], ax
    add     bx, 2
    cmp     bx, 6
    jb      21b
    pop     bx
    mov     byte ptr [gs_pv], 1
2:  add     si, 4
    jmp     1b
3:  mov     si, offset k_I
    call    info_start
    PS      "pat_asfound="
    mov     ax, word ptr [gs_paf]
    call    out_x4
    mov     al, '/'
    call    out_c
    mov     ax, word ptr [gs_paf + 2]
    call    out_x4
    mov     al, '/'
    call    out_c
    mov     ax, word ptr [gs_paf + 4]
    call    out_x4
    PS      " pseed="
    mov     al, byte ptr [m_pseed]
    call    out_nib
    jmp     out_nl

gs_x:
    mov     si, offset tg_gx
    mov     ax, 0x4A0
    call    row_mark
    mov     byte ptr [gs_egc], 1
    mov     si, offset gs_xtab
1:  cmp     word ptr [si], 0
    je      2f
    call    gs_x1
    add     si, 6
    jmp     1b
2:  ret

sec_gvst:
    mov     si, offset nm_gvst
    mov     eax, WD_20S
    mov     bx, offset gvst_exit
    call    sec_begin
    mov     byte ptr [gs_sv], 0
    mov     byte ptr [gs_egc], 0
    mov     byte ptr [gs_pv], 0
    mov     byte ptr [vc_msw], 0
    mov     byte ptr [vc_gdisp], 0
    mov     byte ptr [vc_ph], 0
    mov     word ptr [vc_to], 0
    mov     word ptr [tag_sfx], 0
    cmp     word ptr [buf_seg], 0
    jne     1f
    mov     si, offset rs_gbuf
    call    skip_line
    jmp     gvst_exit
1:  mov     al, 0
    call    gs_gv
    mov     byte ptr [gs_sv], 1
    call    gs_egcoff
    mov     al, 0
    out     0xA6, al
    call    vc_msave
    call    vc_gsave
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
    call    gs_pat
    call    gs_x
    call    vc_g400
    mov     ax, offset sfx_g24a
    mov     bx, offset sfx_g24v
    call    gs_av
    cmp     word ptr [vc_al], 0xFFFF
    jne     2f
    mov     si, offset rs_vnoah31
    call    skip_line
    jmp     gvst_exit
2:  mov     al, 0x0C
    mov     bh, byte ptr [vc_bh0]
    and     bh, 0x01
    or      bh, 0x20
    mov     si, offset md_g31
    call    vc_mset
    jnc     3f
    mov     si, offset rs_gm31
    call    skip_line
    jmp     gvst_exit
3:  call    vc_g400
    mov     ax, offset sfx_g31a
    mov     bx, offset sfx_g31v
    call    gs_av
gvst_exit:
    call    sec_disarm
    mov     byte ptr [vc_ph], 0
    mov     word ptr [tag_sfx], 0
    cmp     byte ptr [gs_egc], 0
    je      1f
    mov     byte ptr [gs_egc], 0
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
    mov     al, 0x07
    call    query9a0
    movzx   edx, al
    movzx   eax, byte ptr [q_save+1]
    mov     si, offset n_gq07
    mov     cx, 0x0002
    mov     bl, 3
    call    rs_line
    call    vc_mrest
    call    vc_grest
    cmp     byte ptr [gs_sv], 0
    je      2f
    mov     byte ptr [gs_sv], 0
    mov     al, 1
    call    gs_gv
    mov     si, offset n_ggv
    xor     eax, eax
    mov     cx, 0x0204
    mov     bl, 3
    call    rs_line
2:  mov     si, offset k_I
    call    info_start
    PS      "sync_to="
    movzx   eax, word ptr [vc_to]
    call    out_d
    call    out_nl
    call    sec_end
    ret

    VARS
gs_sv:      .byte 0
gs_egc:     .byte 0
gs_pv:      .byte 0
m_pseed:    .byte 0
    .p2align 1
gs_paf:     .word 0, 0, 0
    ENDVARS
