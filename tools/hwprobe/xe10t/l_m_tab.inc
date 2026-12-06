/* l_m_tab.inc - XE10M.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files. The table order is the run order: OPNK and PCMK first (their COLD rows
 * read the chips before anything else touches them); /CALSET sets the clock and is outside /ALL. */
    .equ ALL_MASK, 0x000000FC
    .macro SECTAB_L
    .word   nm_opnk,  sec_opnk,  tc_opnk,  tl_none,  2
    .word   nm_pcmk,  sec_pcmk,  tc_pcmk,  tl_none,  3
    .word   nm_irqs,  sec_irqs,  tc_irqs,  tl_none,  4
    .word   nm_iok,   sec_iok,   tc_iok,   tl_iok,   5
    .word   nm_kbdk,  sec_kbdk,  tc_kbdk,  tl_none,  6
    .word   nm_mpu2,  sec_mpu2,  tc_mpu2,  tl_none,  7
    .word   nm_calset, sec_calset, tc_calset, tl_none, 8
    .endm
    .macro KWTAB_L
    .word   nm_opnk, 0, 2
    .word   nm_pcmk, 0, 3
    .word   nm_irqs, 0, 4
    .word   nm_iok, 0, 5
    .word   nm_kbdk, 0, 6
    .word   nm_mpu2, 0, 7
    .word   nm_calset, 0, 8
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_opnk.inc"
    .include "sec_pcmk.inc"
    .include "sec_irqs.inc"
    .include "sec_iok.inc"
    .include "sec_kbdk.inc"
    .include "sec_mpu2.inc"
    .include "sec_calset.inc"
    .endm
