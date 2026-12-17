/* l_p_tab.inc - XE10P.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: the read-mostly port families the core does not decode
 * (sec_xport.inc). Each is its own keyword so the unattended kit runs one family per boot and a
 * hang names it. /ALL is the five documented-register sections; the two index sweeps are not in
 * it. */
    .equ ALL_MASK, 0x0000007C
    .macro SECTAB_L
    .word   nm_xp45f,  sec_xp45f,  tc_xpnone, tl_none, 2
    .word   nm_xp63e,  sec_xp63e,  tc_xpnone, tl_none, 3
    .word   nm_xpide,  sec_xpide,  tc_xpide,  tl_none, 4
    .word   nm_xpmb,   sec_xpmb,   tc_xpmb,   tl_none, 5
    .word   nm_xpcb,   sec_xpcb,   tc_xpcb,   tl_none, 6
    .word   nm_xpmbs,  sec_xpmbs,  tc_xpmb,   tl_none, 7
    .word   nm_xpcbs,  sec_xpcbs,  tc_xpcb,   tl_none, 8
    .endm
    .macro KWTAB_L
    .word   nm_xp45f, 0, 2
    .word   nm_xp63e, 0, 3
    .word   nm_xpide, 0, 4
    .word   nm_xpmb, 0, 5
    .word   nm_xpcb, 0, 6
    .word   nm_xpmbs, 0, 7
    .word   nm_xpcbs, 0, 8
    .endm
    .macro L_INCLUDES
    .include "sec_mcom.inc"
    .include "sec_xport.inc"
    .endm
