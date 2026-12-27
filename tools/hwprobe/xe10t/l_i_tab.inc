/* l_i_tab.inc - XE10I.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: kit 14's I/O, storage, calendar and CPU rows, each its own keyword so the kit runs one per boot;
 * with K15 (XE15I.COM) also kit 15's sections (not in /ALL), so XE10I.COM builds byte for byte as before. */
    .equ ALL_MASK, 0x000001FC
    .macro SECTAB_L
    .word   nm_cals2, sec_cals2, tc_cals2, tl_none, 2
    .word   nm_wio, sec_wio, tc_wio, tl_none, 3
    .word   nm_dmabk, sec_dmabk, tc_dmabk, tl_none, 4
    .word   nm_pegcb, sec_pegcb, tc_pegcb, tl_none, 5
    .word   nm_idedg, sec_idedg, tc_idedg, tl_none, 6
    .word   nm_tfrep, sec_tfrep, tc_tfrep, tl_none, 7
    .word   nm_dmams, sec_dmams, tc_dmams, tl_none, 8
    .ifdef K15
    .word   nm_cals3, sec_cals3, tc_cals3, tl_none, 9
    .word   nm_idedg2, sec_idedg2, tc_idedg2, tl_none, 10
    .word   nm_ioprb2, sec_ioprb2, tc_ioprb2, tl_none, 11
    .word   nm_dmams2, sec_dmams2, tc_dmams2, tl_none, 12
    .endif
    .endm
    .macro KWTAB_L
    .word   nm_cals2, 0, 2
    .word   nm_wio, 0, 3
    .word   nm_dmabk, 0, 4
    .word   nm_pegcb, 0, 5
    .word   nm_idedg, 0, 6
    .word   nm_tfrep, 0, 7
    .word   nm_dmams, 0, 8
    .ifdef K15
    .word   nm_cals3, 0, 9
    .word   nm_idedg2, 0, 10
    .word   nm_ioprb2, 0, 11
    .word   nm_dmams2, 0, 12
    .endif
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_calset.inc"
    .include "sec_k14i.inc"
    .ifdef K15
    .include "sec_k15i.inc"
    .endif
    .endm
