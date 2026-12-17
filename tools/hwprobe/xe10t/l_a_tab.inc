/* l_a_tab.inc - XE10A.COM (l_tab.inc): ALL_MASK, the section table and keywords (bits from 2),
 * and the section files. MARKB (bit 2) and MARKE (bit 8) are selected by the value keys /MARK=nn
 * (both), /MARKB=nn and /MARKE=nn; /ALL is the five item sections (PCMFMT ADPB ENVF ENVS BEEP). */
    .equ ALL_MASK, 0x000000F8
    .macro SECTAB_L
    .word   nm_markb,  sec_markb,  tc_mark,   tl_none, 2
    .word   nm_pcmfmt, sec_pcmfmt, tc_pcmfmt, tl_none, 3
    .word   nm_adpb,   sec_adpb,   tc_adpb,   tl_none, 4
    .word   nm_envf,   sec_envf,   tc_env,    tl_none, 5
    .word   nm_envs,   sec_envs,   tc_env,    tl_none, 6
    .word   nm_beep,   sec_beep,   tc_beep,   tl_none, 7
    .word   nm_marke,  sec_marke,  tc_mark,   tl_none, 8
    .endm
    .macro KWTAB_L
    .word   nm_pcmfmt, 0, 3
    .word   nm_adpb, 0, 4
    .word   nm_envf, 0, 5
    .word   nm_envs, 0, 6
    .word   nm_beep, 0, 7
    .word   nm_mark, 3, v_mark
    .word   nm_markb, 3, v_markb
    .word   nm_marke, 3, v_marke
    .endm
    .macro L_INCLUDES
    .include "sec_audkt.inc"
    .include "sec_audk.inc"
    .endm
