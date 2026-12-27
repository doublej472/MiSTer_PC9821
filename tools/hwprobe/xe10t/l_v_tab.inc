/* l_v_tab.inc - XE10L.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files. XE10H.COM is XE10L with LGH defined as well (kit 13): /GVST adds the
 * PPRS_* split rows and G11B, /GDCM the TCR modes C0 C1 CE D0 E0 40 8D 8B 87. */
    .equ ALL_MASK, 0x0000007C
    .macro SECTAB_L
    .word   nm_gdcm,   sec_gdcm,   tc_gdcm,   tl_gdcm,   2
    .word   nm_pegcr,  sec_pegcr,  tc_pegcr,  tl_pegcr,  3
    .word   nm_rast2,  sec_rast2,  tc_rast2,  tl_rast2,  4
    .word   nm_gvst,   sec_gvst,   tc_gvst,   tl_gvst,   5
    .word   nm_gdcrun, sec_gdcrun, tc_gdcrun, tl_gdcrun, 6
    .word   nm_rstv,   sec_rstv,   tc_rstv,   tl_rstv,   7
    .endm
    .macro KWTAB_L
    .word   nm_gdcm, 0, 2
    .word   nm_pegcr, 0, 3
    .word   nm_rast2, 0, 4
    .word   nm_gvst, 0, 5
    .word   nm_gdcrun, 0, 6
    .word   nm_rstv, 0, 7
    .word   kw_pseed, 2, m_pseed
    .endm
    .macro L_INCLUDES
    .include "sec_vcom.inc"
    .include "sec_gdcm.inc"
    .include "sec_pegcr.inc"
    .include "sec_rast2.inc"
    .include "sec_gvst.inc"
    .include "sec_gdcrun.inc"
    .include "sec_gdcrs.inc"
    .endm
