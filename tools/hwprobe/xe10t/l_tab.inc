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
 *   --defsym XE10L=1 --defsym LGF=1 --defsym LGG=1   XE10G.COM  XE10F, /KBDR paced, plus /M640 (sec_m640.inc)
 *   --defsym XE10L=1 --defsym LGV=1 --defsym LGH=1   XE10H.COM  XE10L, kit 13's PPRS_*, G11B and TCR rows
 *   --defsym XE10L=1 --defsym LGR=1   XE10R.COM  a request withdrawn or masked as the CPU takes it (sec_irace.inc)
 *   --defsym XE10L=1 --defsym LGS=1   XE10S.COM  kit 13's new rows (sec_k13.inc)
 *   --defsym XE10L=1 --defsym LGJ=1   XE10J.COM  code run from the graphics windows (sec_vcode.inc)
 *   --defsym XE10L=1 --defsym LGC=1   XE10C.COM  kit 14's interrupt and timer rows (sec_k14c.inc)
 *   --defsym XE10L=1 --defsym LGI=1   XE10I.COM  kit 14's I/O, storage, calendar and CPU rows (sec_k14i.inc)
 *   --defsym XE10L=1 --defsym LGD=1   XE10D.COM  kit 14's EGC rows and the 0x04A2 hang isolate (sec_k14d.inc, sec_egch.inc)
 *   --defsym XE10L=1 --defsym LGO=1   XE10O.COM  kit 14's GDC, GRCG and text rows (sec_k14g.inc, sec_k14r.inc)
 *   --defsym XE10L=1 --defsym LGO=1 --defsym K15=1   XE15O.COM  XE10O plus kit 15's /VECTI (sec_k15v.inc)
 *   --defsym XE10L=1 --defsym LGZ=1   XE10FD.COM the floppy controller's rows: /FDC2, /FDW, /FDC, /FDPORT
 *   --defsym XE10L=1 --defsym LGK=1 --defsym K15=1 --defsym K16=1   XE16P.COM  batch D3's interrupt,
 *                                     mouse, keyboard and calendar rows (sec_k16p.inc)
 *   --defsym XE10L=1 --defsym LGK=1 --defsym K15=1 --defsym K16=1 --defsym K17=1   XE17S.COM
 *                                     XE16P plus kit 17's slave-hold rows (sec_k17s.inc) */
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
    .ifdef LGR
    .include "l_r_tab.inc"
    .endif
    .ifdef LGS
    .include "l_s_tab.inc"
    .endif
    .ifdef LGJ
    .include "l_j_tab.inc"
    .endif
    .ifdef LGC
    .include "l_c_tab.inc"
    .endif
    .ifdef LGD
    .include "l_d_tab.inc"
    .endif
    .ifdef LGI
    .include "l_i_tab.inc"
    .endif
    .ifdef LGO
    .include "l_o_tab.inc"
    .endif
    .ifdef LGZ
    .include "l_z_tab.inc"
    .endif
    .ifdef LGK
    .include "l_k_tab.inc"
    .endif
