/* l_tab.inc - the section table, keywords and /ALL mask of the XE10L-family binaries: the XE10
 * harness (ID, CAL, SELFTEST, RESTORE) without the XE10T-K sections, one group of the unattended
 * kit's sections per binary. xe10t.s includes this before any use. Each group's l_<g>_tab.inc
 * defines ALL_MASK, the SECTAB_L and KWTAB_L macros (section bits from 2) and its sec_*.inc list
 * (L_INCLUDES); sec_l.inc includes that list.
 *   --defsym XE10L=1 --defsym LGV=1   XE10L.COM  video
 *   --defsym XE10L=1 --defsym LGM=1   XE10M.COM  system and silent sound
 *   --defsym XE10L=1 --defsym LGN=1   XE10N.COM  storage (the scratch floppy, the boot CF)
 *   --defsym XE10L=1 --defsym LGA=1   XE10A.COM  recorded audio
 *   --defsym XE10L=1 --defsym LGQ=1   XE10Q.COM  the -86 board's interrupt line
 *   --defsym XE10L=1 --defsym LGB=1   XE10B.COM  the line-out session (XE10A's sections plus sec_audl.inc)
 *   --defsym XE10L=1 --defsym LGP=1   XE10P.COM  port families the core does not decode (sec_xport.inc)
 *   --defsym XE10L=1 --defsym LGE=1   XE10E.COM  the second line-out session (XE10B's sections plus sec_aude.inc)
 *   --defsym XE10L=1 --defsym LGF=1   XE10F.COM  re-measures and port rows of the unified session (sec_xuni.inc)
 *   --defsym XE10L=1 --defsym LGF=1 --defsym LGG=1   XE10G.COM  XE10F, /KBDR paced, plus /M640 (sec_m640.inc) */
    .ifdef LGV
    .include "l_v_tab.inc"
    .endif
    .ifdef LGM
    .include "l_m_tab.inc"
    .endif
    .ifdef LGN
    .include "l_n_tab.inc"
    .endif
    .ifdef LGA
    .include "l_a_tab.inc"
    .endif
    .ifdef LGQ
    .include "l_q_tab.inc"
    .endif
    .ifdef LGB
    .include "l_b_tab.inc"
    .endif
    .ifdef LGP
    .include "l_p_tab.inc"
    .endif
    .ifdef LGE
    .include "l_e_tab.inc"
    .endif
    .ifdef LGF
    .include "l_f_tab.inc"
    .endif
