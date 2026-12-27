/* l_r_tab.inc - XE10R.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: /IRACE, a request withdrawn or masked as the CPU takes it, with IF = 1
 * (sec_irace.inc). */
    .equ ALL_MASK, 0x00000004
    .macro SECTAB_L
    .word   nm_irace, sec_irace, tc_irace, tl_none, 2
    .endm
    .macro KWTAB_L
    .word   nm_irace, 0, 2
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_irace.inc"
    .endm
