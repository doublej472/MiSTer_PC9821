/* l_n_tab.inc - XE10N.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files. /IDEKI (bit 6) is not in /ALL: it runs by its own switch. */
    .equ ALL_MASK, 0x0000003C
    .macro SECTAB_L
    .word   nm_idek,   sec_idek,   tc_idek,   tl_none, 2
    .word   nm_fdport, sec_fdport, tc_fdport, tl_none, 3
    .word   nm_dmak,   sec_dmak,   tc_dmak,   tl_none, 4
    .word   nm_fdw,    sec_fdw,    tc_fdw,    tl_none, 5
    .word   nm_ideki,  sec_ideki,  tc_ideki,  tl_none, 6
    .endm
    .macro KWTAB_L
    .word   nm_idek, 0, 2
    .word   nm_fdport, 0, 3
    .word   nm_dmak, 0, 4
    .word   nm_fdw, 0, 5
    .word   nm_ideki, 0, 6
    .endm
    .macro L_INCLUDES
    .include "sec_storage.inc"
    .include "sec_ncom.inc"
    .include "sec_idek.inc"
    .include "sec_idekirq.inc"
    .include "sec_fdport.inc"
    .include "sec_dmak.inc"
    .include "sec_fdw.inc"
    .endm
