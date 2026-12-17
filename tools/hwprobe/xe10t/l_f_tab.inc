/* l_f_tab.inc - XE10F.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: XE10P's port helpers (sec_mcom.inc, sec_xport.inc), XE10N's storage
 * engine and /IDEKI (sec_storage.inc, sec_ncom.inc, sec_idek.inc, sec_idekirq.inc, the DG kind
 * under LGF) the unified session's rows (sec_xuni.inc) and /KBDR, the typematic rows with a person at the
 * keyboard (sec_kbdr.inc). /IDEK is not in the table (its
 * writes stay attended, todo/storage/xe10n-idek.md); each section runs by its own switch, /ALL is
 * XPBANK and BOOTRD. XE10G.COM is XE10F with LGG defined as well: /KBDR paced (sec_kbdr.inc) and
 * /M640 (sec_m640.inc), so xe10f.com stays the binary of the XUNI-XE10 captures. */
    .equ ALL_MASK, 0x0000000C
    .macro SECTAB_L
    .word   nm_xpbank, sec_xpbank, tc_xpbank, tl_none, 2
    .word   nm_bootrd, sec_bootrd, tc_bootrd, tl_none, 3
    .word   nm_ideki,  sec_ideki,  tc_ideki,  tl_none, 4
    .word   nm_kbdr,   sec_kbdr,   tc_kbdr,   tl_none, 5
    .word   nm_xpmbph, sec_xpmbph, tc_xpmbph, tl_none, 6
    .ifdef LGG
    .word   nm_m640,   sec_m640,   tc_m640,   tl_none, 7
    .endif
    .endm
    .macro KWTAB_L
    .word   nm_xpbank, 0, 2
    .word   nm_bootrd, 0, 3
    .word   nm_ideki, 0, 4
    .word   nm_kbdr, 0, 5
    .word   nm_xpmbph, 0, 6
    .ifdef LGG
    .word   nm_m640, 0, 7
    .endif
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_xport.inc"
    .include "sec_storage.inc"
    .include "sec_ncom.inc"
    .include "sec_idek.inc"
    .include "sec_idekirq.inc"
    .include "sec_xuni.inc"
    .include "sec_kbdr.inc"
    .include "sec_mbph.inc"
    .ifdef LGG
    .include "sec_m640.inc"
    .endif
    .endm
