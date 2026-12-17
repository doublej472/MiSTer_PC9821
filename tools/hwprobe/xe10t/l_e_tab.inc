/* l_e_tab.inc - XE10E.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files: XE10B's (sec_audkt.inc, sec_audk.inc, sec_audl.inc, assembled with its
 * LGE hooks) plus the unified session's line-out rows (sec_aude.inc). XE10B's sections keep
 * their bits; the new ones are bits 11-15. MARKB is bit 2 and MARKE bit 8 (sec_audk.inc v_mark).
 * /ALL is ONSET, PSTOP, VSTEP, HF1, LF. */
    .equ ALL_MASK, 0x0000F800
    .macro SECTAB_L
    .word   nm_fresh,  sec_fresh,  tc_fresh,  tl_none, 3
    .word   nm_markb,  sec_markb,  tc_mark,   tl_none, 2
    .word   nm_ssglaw, sec_ssglaw, tc_lv,     tl_none, 4
    .word   nm_a460,   sec_a460,   tc_a460,   tl_none, 5
    .word   nm_hf,     sec_hf,     tc_lv,     tl_none, 6
    .word   nm_headrm, sec_headrm, tc_headrm, tl_none, 7
    .word   nm_onset,  sec_onset,  tc_onset,  tl_none, 11
    .word   nm_pstop,  sec_pstop,  tc_pstop,  tl_none, 12
    .word   nm_vstep,  sec_vstep,  tc_vstep,  tl_none, 13
    .word   nm_hf1,    sec_hf1,    tc_lv,     tl_none, 14
    .word   nm_lf,     sec_lf,     tc_lv,     tl_none, 15
    .word   nm_marke,  sec_marke,  tc_mark,   tl_none, 8
    .word   nm_leave,  sec_leave,  tc_leave,  tl_none, 9
    .word   nm_presc,  sec_presc,  tc_presc,  tl_none, 10
    .endm
    .macro KWTAB_L
    .word   nm_fresh, 0, 3
    .word   nm_ssglaw, 0, 4
    .word   nm_a460, 0, 5
    .word   nm_hf, 0, 6
    .word   nm_headrm, 0, 7
    .word   nm_onset, 0, 11
    .word   nm_pstop, 0, 12
    .word   nm_vstep, 0, 13
    .word   nm_hf1, 0, 14
    .word   nm_lf, 0, 15
    .word   nm_leave, 0, 9
    .word   nm_presc, 0, 10
    .word   nm_mark, 3, v_mark
    .word   nm_markb, 3, v_markb
    .word   nm_marke, 3, v_marke
    .endm
    .macro L_INCLUDES
    .include "sec_audkt.inc"
    .include "sec_audk.inc"
    .include "sec_audl.inc"
    .include "sec_aude.inc"
    .endm
