/* l_k_tab.inc - XE16P.COM (l_tab.inc, with K15 and K16): ALL_MASK, the section table and keywords
 * (bits from 2), and the section files: batch D3's rows (sec_k16p.inc), each its own keyword, run
 * least risky first by RUNTEST.BAT. /CALH runs in /CALS2's frame (sec_k14i.inc); the /LATE*
 * sections in /IRACE's engine (sec_irace.inc). /ALL runs none. With K17 (XE17S.COM) kit 17's
 * /LATEX /LATEY /LATEP (sec_k17s.inc) as well. */
    .equ ALL_MASK, 0x00000000
    .macro SECTAB_L
    .word   nm_mousei, sec_mousei, tc_mousei, tl_none, 2
    .word   nm_kbdi, sec_kbdi, tc_kbdi, tl_none, 3
    .word   nm_calh, sec_calh, tc_calh, tl_none, 4
    .word   nm_latek, sec_latek, tc_latek, tl_none, 5
    .word   nm_latei, sec_latei, tc_latei, tl_none, 6
    .word   nm_latea, sec_latea, tc_latea, tl_none, 7
    .word   nm_lateo, sec_lateo, tc_lateo, tl_none, 8
    .ifdef K17
    .word   nm_latex, sec_latex, tc_latex, tl_none, 9
    .word   nm_latey, sec_latey, tc_latey, tl_none, 10
    .word   nm_latep, sec_latep, tc_latep, tl_none, 11
    .endif
    .endm
    .macro KWTAB_L
    .word   nm_mousei, 0, 2
    .word   nm_kbdi, 0, 3
    .word   nm_calh, 0, 4
    .word   nm_latek, 0, 5
    .word   nm_latei, 0, 6
    .word   nm_latea, 0, 7
    .word   nm_lateo, 0, 8
    .ifdef K17
    .word   nm_latex, 0, 9
    .word   nm_latey, 0, 10
    .word   nm_latep, 0, 11
    .endif
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_irace.inc"
    .include "sec_kbdk.inc"
    .include "sec_calset.inc"
    .include "sec_k14i.inc"
    .include "sec_k15i.inc"
    .include "sec_k16p.inc"
    .ifdef K17
    .include "sec_k17s.inc"
    .endif
    .endm
