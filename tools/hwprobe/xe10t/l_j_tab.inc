/* l_j_tab.inc - XE10J.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: /VCODE, code run from the graphics windows (sec_vcode.inc). */
    .equ ALL_MASK, 0x00000004
    .macro SECTAB_L
    .word   nm_vcode, sec_vcode, tc_vcode, tl_none, 2
    .endm
    .macro KWTAB_L
    .word   nm_vcode, 0, 2
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_vcode.inc"
    .endm
