/* l_d_tab.inc - XE10D.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: kit 14's EGC rows and the 0x04A2 hang isolate, each its own keyword so the kit runs one per boot.
 * /ALL leaves out /W2M (120 s idle) and /EGCH (the hang isolate). /W1ONLY and /D0ONLY: /PLNORD with one row.
 * With K15 (XE15D.COM) also kit 15's sections (bits 11-16, not in /ALL) and the GDC guard. */
    .equ ALL_MASK, 0x000001FC
    .macro SECTAB_L
    .word   nm_pprsb, sec_pprsb, tc_pprsb, tl_none, 2
    .word   nm_pclr, sec_pclr, tc_pclr, tl_none, 3
    .word   nm_shra, sec_shra, tc_shra, tl_none, 4
    .word   nm_erout, sec_erout, tc_erout, tl_none, 5
    .word   nm_pwd, sec_pwd, tc_pwd, tl_none, 6
    .word   nm_eshft, sec_eshft, tc_eshft, tl_none, 7
    .word   nm_plnord, sec_plnord, tc_plnord, tl_none, 8
    .word   nm_w2m, sec_w2m, tc_w2m, tl_none, 9
    .word   nm_egch, sec_egch, tc_egch, tl_none, 10
    .ifdef K15
    .word   nm_pprs3, sec_pprs3, tc_pprs3, tl_none, 11
    .word   nm_pprsf, sec_pprsf, tc_pprsf, tl_none, 12
    .word   nm_shra2, sec_shra2, tc_shra2, tl_none, 13
    .word   nm_ebyte, sec_ebyte, tc_ebyte, tl_none, 14
    .word   nm_bs11, sec_bs11, tc_bs11, tl_none, 15
    .word   nm_plntog, sec_plntog, tc_plntog, tl_none, 16
    .endif
    .endm
    .macro KWTAB_L
    .word   nm_pprsb, 0, 2
    .word   nm_pclr, 0, 3
    .word   nm_shra, 0, 4
    .word   nm_erout, 0, 5
    .word   nm_pwd, 0, 6
    .word   nm_eshft, 0, 7
    .word   nm_plnord, 0, 8
    .word   nm_w2m, 0, 9
    .word   nm_egch, 0, 10
    .word   kw_w1only, 2, m_w1only
    .word   kw_d0only, 2, m_d0only
    .ifdef K15
    .word   nm_pprs3, 0, 11
    .word   nm_pprsf, 0, 12
    .word   nm_shra2, 0, 13
    .word   nm_ebyte, 0, 14
    .word   nm_bs11, 0, 15
    .word   nm_plntog, 0, 16
    .endif
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_vcom.inc"
    .include "sec_gvst.inc"
    .include "sec_k14d.inc"
    .include "sec_egch.inc"
    .ifdef K15
    .include "sec_k15g.inc"
    .include "sec_k15d.inc"
    .endif
    .endm
