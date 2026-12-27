/* l_z_tab.inc - XE10FD.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: the floppy controller's rows for one attended DOS boot. /FDC2 and /FDW
 * carry the rows under `.ifdef LGZ` (sec_fdc2.inc, sec_fdw.inc, the DTL byte in sec_ncom.inc), so
 * XE10T.COM and XE10N.COM build byte for byte as before; /FDC is sec_storage.inc's. Each section
 * runs by its own switch; /ALL runs none. */
    .equ ALL_MASK, 0x00000000
    .macro SECTAB_L
    .word   nm_fdc2,   sec_fdc2,   tc_fdc2,   tl_none, 2
    .word   nm_fdw,    sec_fdw,    tc_fdw,    tl_none, 3
    .word   nm_fdc,    sec_fdc,    tc_fdc,    tl_none, 4
    .word   nm_fdport, sec_fdport, tc_fdport, tl_none, 5
    .endm
    .macro KWTAB_L
    .word   nm_fdc2, 0, 2
    .word   nm_fdw, 0, 3
    .word   nm_fdc, 0, 4
    .word   nm_fdport, 0, 5
    .word   kw_m640, 2, m_m640
    .endm
    .macro L_INCLUDES
    .include "sec_storage.inc"
    .include "sec_ncom.inc"
    .include "sec_fdport.inc"
    .include "sec_fdc2.inc"
    .include "sec_fdw.inc"
    .endm
