/* l_c_tab.inc - XE10C.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: kit 14's interrupt and timer rows, each its own keyword so the kit runs one per boot;
 * with K15 (XE15C.COM) also kit 15's sections (not in /ALL), so XE10C.COM builds byte for byte as before. */
    .equ ALL_MASK, 0x0000007C
    .macro SECTAB_L
    .word   nm_irace5, sec_irace5, tc_irace5, tl_none, 2
    .word   nm_pity, sec_pity, tc_pity, tl_none, 3
    .word   nm_calc, sec_calc, tc_calc, tl_none, 4
    .word   nm_vsync3, sec_vsync3, tc_vsync3, tl_none, 5
    .word   nm_mpu3, sec_mpu3, tc_mpu3, tl_none, 6
    .ifdef K15
    .word   nm_vsync4, sec_vsync4, tc_vsync4, tl_none, 7
    .word   nm_irace6, sec_irace6, tc_irace6, tl_none, 8
    .word   nm_latew, sec_latew, tc_latew, tl_none, 9
    .word   nm_calc2, sec_calc2, tc_calc2, tl_none, 10
    .word   nm_mpu4, sec_mpu4, tc_mpu4, tl_none, 11
    .endif
    .endm
    .macro KWTAB_L
    .word   nm_irace5, 0, 2
    .word   nm_pity, 0, 3
    .word   nm_calc, 0, 4
    .word   nm_vsync3, 0, 5
    .word   nm_mpu3, 0, 6
    .ifdef K15
    .word   nm_vsync4, 0, 7
    .word   nm_irace6, 0, 8
    .word   nm_latew, 0, 9
    .word   nm_calc2, 0, 10
    .word   nm_mpu4, 0, 11
    .endif
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_irace.inc"
    .include "sec_irqs.inc"
    .include "sec_mpu2.inc"
    .include "sec_kbdk.inc"
    .include "sec_k13.inc"
    .include "sec_k14c.inc"
    .ifdef K15
    .include "sec_k15c.inc"
    .endif
    .endm
