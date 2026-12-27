/* l_o_tab.inc - XE10O.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: kit 14's GDC, GRCG and text rows, each its own keyword so the kit runs one per boot; with K15 (XE15O.COM) also
 * kit 15's /VECTI, /GGRCG2, /CSRWG2 (bits 14-16) and the attended /KAC, /GSCR, /GBLANK, /MOUSEK (bits 17-20), none in /ALL, so XE10O.COM builds byte for byte as before. */
    .equ ALL_MASK, 0x00003FFC
    .macro SECTAB_L
    .word   nm_ggrcg, sec_ggrcg, tc_ggrcg, tl_none, 2
    .word   nm_csrwg, sec_csrwg, tc_csrwg, tl_none, 3
    .word   nm_figst, sec_figst, tc_figst, tl_none, 4
    .word   nm_rdat, sec_rdat, tc_rdat, tl_none, 5
    .word   nm_grst, sec_grst, tc_grst, tl_none, 6
    .word   nm_vecte, sec_vecte, tc_vecte, tl_none, 7
    .word   nm_plne, sec_plne, tc_plne, tl_none, 8
    .word   nm_tiles, sec_tiles, tc_tiles, tl_none, 9
    .word   nm_rmwt, sec_rmwt, tc_rmwt, tl_none, 10
    .word   nm_tcrc0, sec_tcrc0, tc_tcrc0, tl_none, 11
    .word   nm_q9a0, sec_q9a0, tc_q9a0, tl_none, 12
    .word   nm_ff1c, sec_ff1c, tc_ff1c, tl_none, 13
    .ifdef K15
    .word   nm_vecti, sec_vecti, tc_vecti, tl_none, 14
    .word   nm_ggrcg2, sec_ggrcg2, tc_ggrcg2, tl_none, 15
    .word   nm_csrwg2, sec_csrwg2, tc_csrwg2, tl_none, 16
    .word   nm_kac, sec_kac, tc_kac, tl_none, 17
    .word   nm_gscr, sec_gscr, tc_gscr, tl_none, 18
    .word   nm_gblank, sec_gblank, tc_gblank, tl_none, 19
    .word   nm_mousek, sec_mousek, tc_mousek, tl_none, 20
    .endif
    .endm
    .macro KWTAB_L
    .word   nm_ggrcg, 0, 2
    .word   nm_csrwg, 0, 3
    .word   nm_figst, 0, 4
    .word   nm_rdat, 0, 5
    .word   nm_grst, 0, 6
    .word   nm_vecte, 0, 7
    .word   nm_plne, 0, 8
    .word   nm_tiles, 0, 9
    .word   nm_rmwt, 0, 10
    .word   nm_tcrc0, 0, 11
    .word   nm_q9a0, 0, 12
    .word   nm_ff1c, 0, 13
    .ifdef K15
    .word   nm_vecti, 0, 14
    .word   nm_ggrcg2, 0, 15
    .word   nm_csrwg2, 0, 16
    .word   nm_kac, 0, 17
    .word   nm_gscr, 0, 18
    .word   nm_gblank, 0, 19
    .word   nm_mousek, 0, 20
    .endif
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_vcom.inc"
    .include "sec_gdcm.inc"
    .include "sec_rast2.inc"
    .include "sec_gvst.inc"
    .include "sec_gdcrun.inc"
    .include "sec_gdcrs.inc"
    .include "sec_k14g.inc"
    .include "sec_k14r.inc"
    .ifdef K15
    .include "sec_k15g.inc"
    .include "sec_k15v.inc"
    .include "sec_k15o.inc"
    .include "sec_k15t.inc"
    .endif
    .endm
