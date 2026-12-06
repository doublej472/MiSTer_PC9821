/* l_q_tab.inc - XE10Q.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: /OPNIRQ, the -86 board's interrupt line (the IRQS LAT_IRQ12 timeout). */
    .equ ALL_MASK, 0x00000004
    .macro SECTAB_L
    .word   nm_opnirq, sec_opnirq, tc_opnirq, tl_none, 2
    .endm
    .macro KWTAB_L
    .word   nm_opnirq, 0, 2
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_opnirq.inc"
    .endm
