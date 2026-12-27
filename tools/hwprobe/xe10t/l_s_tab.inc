/* l_s_tab.inc - XE10S.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: kit 13's new rows (sec_k13.inc), each its own keyword so the kit runs one
 * per boot; /KLAMP uses /KBDK's keyboard path (sec_kbdk.inc, whose /KBDK is not in this table). */
    .equ ALL_MASK, 0x0000007C
    .macro SECTAB_L
    .word   nm_egcf,  sec_egcf,  tc_egcf,  tl_none, 2
    .word   nm_p43b,  sec_p43b,  tc_p43b,  tl_none, 3
    .word   nm_pitx,  sec_pitx,  tc_pitx,  tl_none, 4
    .word   nm_pecho, sec_pecho, tc_pecho, tl_none, 5
    .word   nm_klamp, sec_klamp, tc_klamp, tl_none, 6
    .endm
    .macro KWTAB_L
    .word   nm_egcf, 0, 2
    .word   nm_p43b, 0, 3
    .word   nm_pitx, 0, 4
    .word   nm_pecho, 0, 5
    .word   nm_klamp, 0, 6
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_kbdk.inc"
    .include "sec_k13.inc"
    .endm
