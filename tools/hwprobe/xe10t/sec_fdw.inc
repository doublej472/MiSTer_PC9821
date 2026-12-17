/* sec_fdw.inc - /FDW (XE10N): the floppy controller's write side, its timing and the
 * copy-protection layouts, on the prepared scratch disk in drive 1 (DA/UA 0x90, unit 0)
 * only: C0 H0 R1 must carry mkscratch.py's marker, and nothing is written when ST3 reports
 * write protect. Writes and formats go to cylinders 72 and 74 only (outside the prepared
 * cylinders 0-9). Plan items K6.1, K6.2, K6.5, K6.6.
 *
 * K6.5 (reads of the prepared cylinders, whose every sector starts C, H, R, N):
 *   RCL_C0 / RCL_C3   RECALIBRATE, then READ DATA C=0 (C=3) H0 R1: result, the C H R N of the
 *                     data that came back, and a READ ID after it (where the head is)
 *   SK5_C2            SEEK 5, then READ DATA C=2 H0 R1, the same fields
 * K6.2:
 *   SEEK s a b        SPECIFY s 46 (s = C1, AF, DF), RECALIBRATE, SEEK 0->1->0->10->0->40->0,
 *                     each SEEK command to its seek-end status (SENSE INTERRUPT STATUS polled)
 *   SETTLE i          SEEK 0 -> 9 (the last prepared cylinder), then READ ID at once: the seek
 *                     and the READ ID times (x8)
 *   ANGLE k           READ ID until R = 8 comes back, k/8 of a turn later READ DATA R1 (x8)
 *   MOTOR             0x94 <- 0x00 (the motor off) 2 s, 0x94 <- 0x08: READ ID until one
 *                     succeeds; a READ ID with no end in 2 s takes the controller reset
 *                     (0x94 <- 0x98, ten 0x5F, 0x18, sec_fdc2.inc f2_rst), SPECIFY C1 46 and a
 *                     RECALIBRATE before the next try
 * K6.1 (cylinder 74), every write by DMA from a pattern buffer, MSR histograms on the first
 * rows:
 *   FMT74H0/H1        FORMAT TRACK N3 SC8 GPL 0x74 D 0xE5 (NP2kai bios/fdfmt.h fdfmt2hd)
 *   WR1               WRITE DATA R1 EOT8, 1024 bytes (TC at the sector end)
 *   WRTC300           WRITE DATA R2 EOT8, 300 bytes (TC inside the sector)
 *   WRTCEOT           WRITE DATA R3 EOT8, 2048 bytes (TC at R4 < EOT)
 *   WREOT             WRITE DATA R5 EOT6, 3072 bytes (EOT reached with no TC)
 *   WRMT              WRITE DATA MT R7 H0 EOT8, 4096 bytes (R7 R8 H0, R1 R2 H1, TC on side 1)
 *   RB74H0 / RB74H1   READ DATA of the track back: per sector, bytes equal to what was
 *                     written / 0x00 / 0xE5 (the format fill)
 *   RECALMSR / SEEKMSR the MSR histogram for 400 ms after RECALIBRATE / SEEK 74, then SIS
 *                     (sis = ST0 then PCN)
 * K6.6 (cylinder 72, head 0): FORMAT with IDs R1 R2 R1(again) (C80 H1 R4) R5 R6 R7 R8, WRITE
 *   DATA R1, WRITE DATA C80 H1 R4, WRITE DELETED DATA R6, WRITE DATA R7 cut by TC at 300
 *   bytes; then READ DATA R1 at three turn phases, READ DATA C72/C80 R4, READ DATA R6 (SK 0
 *   and 1), READ DELETED DATA R6 and R5, READ DATA R7, READ DATA R9 (absent: the time counts
 *   index pulses), READ TRACK, and ten READ IDs (the ID order).
 * Every row is behind its own ROW line. SPECIFY is left at C1 46 when a row changed it.
 */
tc_fdw:     .asciz "0x0A(IMR bits 2,3,restored) IVT[13](EOI stub,restored) 0x92(SDS/SIS/SPECIFY/RECAL/SEEK/READID/READ/READDEL/READTRACK/WRITE/WRITEDEL/FORMAT, unit 0 only, writes on C72/C74 only) 0x94=00,08,98,18,09,0C(only if 0480.4) BDA0485 DMA-ch2(0x09,0x0B,0x15,0x17,0x19,0x23) RAM-buffer"
nm_fdw:     .asciz "FDW"

    .equ FW_SRC, 0x0000
    .equ FW_RB, 0x4000
    .equ FW_IDL, 0xE000

/* fw_x: start `X FDW <SI>` */
fw_x:
    push    si
    mov     si, offset k_X
    call    row_start
    pop     si
    jmp     out_s

/* fw_mark: SI = tag, a ROW line (port 0x92). */
fw_mark:
    push    ax
    mov     ax, 0x0092
    call    row_mark
    pop     ax
    ret

/* fw_data: " data=CCHHRRNN" from the first 4 bytes at page offset BX. */
fw_data:
    push    es
    push    di
    push    ax
    call    nx_seg
    mov     es, ax
    and     bx, 15
    PS      " data="
    xor     di, di
1:  mov     al, byte ptr es:[bx+di]
    call    out_x2
    inc     di
    cmp     di, 4
    jb      1b
    pop     ax
    pop     di
    pop     es
    ret

/* fw_ridp: READ ID now, " rid=st0/C H R N" */
fw_ridp:
    call    fd_readid
    PS      " rid="
    mov     al, byte ptr [fd_res]
    call    out_x2
    mov     al, '/'
    call    out_c
    push    bx
    mov     bx, 3
1:  mov     al, byte ptr [fd_res+bx]
    call    out_x2
    inc     bx
    cmp     bx, 7
    jb      1b
    pop     bx
    ret

/* fw_cnt: page offset BX, CX bytes, AL -> EAX = bytes equal to AL */
fw_cnt:
    push    bx
    push    cx
    push    edx
    push    es
    push    ax
    call    nx_seg
    mov     es, ax
    pop     ax
    and     bx, 15
    xor     edx, edx
1:  cmp     byte ptr es:[bx], al
    jne     2f
    inc     edx
2:  inc     bx
    loop    1b
    mov     eax, edx
    pop     es
    pop     edx
    pop     cx
    pop     bx
    ret

/* fw_eq: page offset BX (read back) against SI (written), CX bytes: "eq.z.e" (equal, 0x00,
 * 0xE5). */
fw_eq:
    push    eax
    call    nx_cmpm
    call    out_d
    mov     al, '.'
    call    out_c
    mov     al, 0
    call    fw_cnt
    call    out_d
    mov     al, '.'
    call    out_c
    mov     al, 0xE5
    call    fw_cnt
    call    out_d
    pop     eax
    ret

/* fw_rb: SI = list of (read-back offset, source offset) word pairs, 1024 bytes each, ended by
 * 0xFFFF: " sec=eq.z.e,..." */
fw_rb:
    PS      " sec="
1:  lodsw
    cmp     ax, 0xFFFF
    je      3f
    mov     bx, ax
    lodsw
    push    si
    mov     si, ax
    mov     cx, 1024
    call    fw_eq
    pop     si
    cmp     word ptr [si], 0xFFFF
    je      3f
    mov     al, ','
    call    out_c
    jmp     1b
3:  ret

/* fw_row1: SI = descriptor: ROW, run, `X FDW <tag> ...tail` (no newline). */
fw_row1:
    push    si
    mov     si, word ptr [si]
    call    fw_mark
    pop     si
    call    nx_fdrun
    mov     si, word ptr [nx_row]
    mov     si, word ptr [si]
    call    fw_x
    jmp     nx_fdtail

/* fw_seekrow: AL = target: one SEEK row of the current SPECIFY. */
fw_seekrow:
    mov     byte ptr [fw_to], al
    call    nx_seek
    pushf
    mov     word ptr [fw_st], ax
    mov     si, offset fw_t_seek
    call    fw_x
    mov     si, offset fw_k_s
    mov     al, byte ptr [nx_specb]
    call    nx_kx2
    movzx   eax, byte ptr [fw_from]
    mov     si, offset fw_k_from
    call    out_kd
    movzx   eax, byte ptr [fw_to]
    mov     si, offset fw_k_to
    call    out_kd
    popf
    mov     eax, dword ptr [fd_dt]
    jnc     1f
    mov     eax, 0xFFFFFFFF
1:  PS      " art="
    call    nx_pt
    mov     si, offset kk_st0
    mov     al, byte ptr [fw_st]
    call    nx_kx2
    mov     si, offset kk_pcn
    mov     al, byte ptr [fw_st+1]
    call    nx_kx2
    call    out_nl
    mov     al, byte ptr [fw_to]
    mov     byte ptr [fw_from], al
    ret

/* fw_reset: the controller reset that frees a READ ID with no end (sec_fdc2.inc f2_rst's
 * writes, HSFLOP.PDR's), then SPECIFY C1 46 and RECALIBRATE. */
fw_reset:
    cli
    mov     al, 0x98
    out     0x94, al
    call    io_settle
    mov     al, 0x18
    out     0x94, al
    sti
    mov     eax, T_100MS
    call    nx_wait
    call    fdc_drain_sis
    mov     byte ptr [nx_spec], 1
    call    nx_spec_c1
    call    nx_recal
    inc     byte ptr [fw_nrst]
    ret

/* fw_sync: READ ID until R = 8 returns (24 tries); CF = never. */
fw_sync:
    mov     cx, 24
1:  push    cx
    call    nx_rid
    pop     cx
    jc      2f
    cmp     byte ptr [fd_res+5], 8
    je      3f
2:  loop    1b
    stc
    ret
3:  clc
    ret

/* ======================================================================== /FDW */
sec_fdw:
    mov     si, offset nm_fdw
    mov     eax, WD_60S
    mov     bx, offset fdw_exit
    call    sec_begin
    mov     word ptr [nx_hook], 0
    call    nx_fdopen
    jc      fw_skip
    call    nx_marker
    jc      fw_skip
    mov     si, offset fw_rd_c0
    mov     di, 0
    call    fw_k65
    mov     si, offset fw_rd_c3
    mov     di, 0
    call    fw_k65
    mov     si, offset fw_rd_c2
    mov     di, 5
    call    fw_k65
    call    nx_wdre
    xor     bx, bx
1:  mov     ax, word ptr [fw_specs + bx]
    test    ax, ax
    jz      3f
    push    bx
    mov     word ptr [nx_specb], ax
    mov     si, offset fw_t_spec
    call    fw_mark
    mov     byte ptr [nx_spec], 1
    call    fdc_drain_sis
    call    nx_specify
    call    nx_recal
    mov     byte ptr [fw_from], 0
    mov     si, offset fw_seeks
2:  lodsb
    cmp     al, 0xFF
    je      21f
    push    si
    call    fw_seekrow
    pop     si
    jmp     2b
21: pop     bx
    add     bx, 2
    jmp     1b
3:  call    nx_spec_c1
    mov     si, offset fw_t_settle
    call    fw_mark
    mov     word ptr [fw_i], 0
4:  mov     al, 0
    call    nx_seek
    mov     al, 9                       /* the last prepared cylinder (mkscratch.py CYLS) */
    call    nx_seek
    mov     eax, dword ptr [fd_dt]
    mov     dword ptr [fw_t1], eax
    call    nx_t0set
    call    nx_rid
    pushf
    call    nx_now
    mov     dword ptr [fw_t2], eax
    popf
    jnc     41f
    mov     dword ptr [fw_t2], 0xFFFFFFFF
41: mov     si, offset fw_t_settle
    call    fw_x
    movzx   eax, word ptr [fw_i]
    mov     si, offset fw_k_i
    call    out_kd
    PS      " seek_art="
    mov     eax, dword ptr [fw_t1]
    call    out_d
    PS      " rid_art="
    mov     eax, dword ptr [fw_t2]
    call    nx_pt
    call    fd_xres
    call    out_nl
    inc     word ptr [fw_i]
    cmp     word ptr [fw_i], 8
    jb      4b
    call    nx_wdre
    mov     al, 0
    call    nx_seek
    mov     si, offset fw_t_angle
    call    fw_mark
    mov     word ptr [fw_i], 0
5:  call    fw_sync
    jc      51f
    movzx   eax, word ptr [fw_i]
    imul    eax, eax, NX_ROT / 8
    call    nx_wait
    mov     si, offset fw_rd_angle
    call    nx_fdrun
    mov     si, offset fw_t_angle
    call    fw_x
    movzx   eax, word ptr [fw_i]
    mov     si, offset fw_k_k
    call    out_kd
    call    nx_fdtail
    call    out_nl
    jmp     52f
51: mov     si, offset fw_w_sync
    call    skip_line
52: inc     word ptr [fw_i]
    cmp     word ptr [fw_i], 8
    jb      5b
    call    nx_wdre
    call    fw_motor
    cmp     byte ptr [nx_wp], 0
    je      6f
    mov     si, offset fw_w_wp
    call    skip_line
    jmp     fdw_exit
6:  call    nx_wdre
    mov     al, 74
    call    nx_seek
    mov     ax, 74
    mov     bx, FW_IDL
    call    nx_idlist
    mov     si, offset fw_fmt74h0
    call    fw_row1
    call    out_nl
    mov     ax, 0x0100 + 74
    mov     bx, FW_IDL
    call    nx_idlist
    mov     si, offset fw_fmt74h1
    call    fw_row1
    call    out_nl
    mov     si, offset fw_wlist
7:  lodsw
    test    ax, ax
    jz      8f
    push    si
    mov     si, ax
    call    fw_row1
    call    out_nl
    pop     si
    jmp     7b
8:  mov     si, offset fw_rb74h0
    call    fw_row1
    mov     si, offset fw_rbl0
    call    fw_rb
    call    out_nl
    mov     si, offset fw_rb74h1
    call    fw_row1
    mov     si, offset fw_rbl1
    call    fw_rb
    call    out_nl
    mov     al, 0x07
    call    fw_msrrow
    mov     al, 0x0F
    call    fw_msrrow
    call    nx_wdre
    mov     al, 72
    call    nx_seek
    mov     si, offset fw_xids
    mov     bx, FW_IDL
    mov     cx, 32
    call    nx_cplist
    mov     si, offset fw_xlist
9:  lodsw
    test    ax, ax
    jz      10f
    push    si
    mov     si, ax
    call    fw_row1
    call    out_nl
    pop     si
    jmp     9b
10:
    mov     word ptr [fw_i], 0
11: call    fw_sync
    movzx   eax, word ptr [fw_i]
    imul    eax, eax, NX_ROT / 3
    call    nx_wait
    mov     si, offset fw_xr1
    call    fw_row1
    movzx   eax, word ptr [fw_i]
    mov     si, offset fw_k_k
    call    out_kd
    PS      " sec="
    mov     bx, FW_RB
    mov     si, FW_SRC
    mov     cx, 1024
    call    fw_eq
    call    out_nl
    inc     word ptr [fw_i]
    cmp     word ptr [fw_i], 3
    jb      11b
    call    nx_wdre
    mov     si, offset fw_xrlist
12: lodsw
    test    ax, ax
    jz      13f
    mov     bx, ax
    lodsw
    push    si
    push    ax
    mov     si, bx
    call    fw_row1
    pop     si
    cmp     si, 0xFFFF
    je      121f
    PS      " sec="
    mov     bx, FW_RB
    mov     cx, 1024
    call    fw_eq
121: call   out_nl
    pop     si
    jmp     12b
13:
    mov     si, offset fw_t_rids
    call    fw_mark
    mov     si, offset fw_t_rids
    call    fw_x
    PS      " ids="
    mov     cx, 10
14: push    cx
    call    fd_readid
    mov     al, byte ptr [fd_res]
    call    out_x2
    mov     al, '/'
    call    out_c
    mov     al, byte ptr [fd_res+3]
    call    out_x2
    mov     al, byte ptr [fd_res+4]
    call    out_x2
    mov     al, byte ptr [fd_res+5]
    call    out_x2
    pop     cx
    cmp     cx, 1
    je      15f
    mov     al, ','
    call    out_c
15: loop    14b
    call    out_nl
    jmp     fdw_exit
fw_skip:
    mov     si, word ptr [nx_why]
    call    skip_line
fdw_exit:
    call    sec_disarm
    mov     word ptr [nx_hook], 0
    call    nx_fdclose
    call    sec_end
    ret

/* fw_k65: SI = READ descriptor, DI = 0 (RECALIBRATE first) or the cylinder to SEEK to. */
fw_k65:
    push    si
    mov     si, word ptr [si]
    call    fw_mark
    pop     si
    push    si
    test    di, di
    jnz     1f
    call    nx_recal
    jmp     2f
1:  mov     ax, di
    call    nx_seek
2:  pop     si
    mov     bx, FW_RB
    mov     cx, 4
    mov     al, 0xFF
    call    nx_fillb
    call    nx_fdrun
    mov     si, word ptr [nx_row]
    mov     si, word ptr [si]
    call    fw_x
    call    nx_fdtail
    mov     bx, FW_RB
    call    fw_data
    call    fw_ridp
    jmp     out_nl

/* fw_msrrow: AL = 0x07 (RECALIBRATE) or 0x0F (SEEK 74): the MSR for 400 ms, then SIS. */
fw_msrrow:
    mov     byte ptr [fd_cmdb], al
    mov     byte ptr [fd_cmdb+1], NX_FDUS
    mov     byte ptr [fd_cmdb+2], 74
    mov     si, offset fw_t_rmsr
    mov     cx, 2
    cmp     al, 0x07
    je      1f
    mov     si, offset fw_t_smsr
    mov     cx, 3
1:  push    si
    call    fw_mark
    call    fdc_drain_sis
    call    nx_hreset
    mov     si, offset fd_cmdb
    cli
    call    fdc_cmd
    call    nx_t0set
    mov     eax, T_100MS * 4
    call    dl_start
2:  in      al, 0x90
    call    nx_hadd
    call    dl_check
    jnc     2b
    sti
    call    fdc_sis
    mov     word ptr [fw_st], ax
    pop     si
    call    fw_x
    PS      " msr="
    call    nx_hprint
    PS      " sis="                     /* ST0 then PCN, as sec_fdport.inc and FDC2 print it */
    mov     ax, word ptr [fw_st]
    xchg    al, ah
    call    out_x4
    jmp     out_nl

/* fw_motor: the motor off for 2 s, on, READ ID until one succeeds (5 s). */
fw_motor:
    mov     si, offset fw_t_motor
    mov     ax, 0x0094
    call    row_mark
    test    byte ptr [fd_b480], 0x10
    jnz     1f
    mov     si, offset fp_w_mot
    jmp     skip_line
1:  mov     byte ptr [fw_nrst], 0
    mov     word ptr [fw_i], 0
    mov     byte ptr [fd_mwr], 1
    cli
    mov     al, 0x00
    out     0x94, al
    out     0x5F, al
    sti
    mov     eax, 2 * T_1S
    call    nx_wait
    call    fdc_sds
    mov     byte ptr [fw_st3], al
    cli
    mov     al, 0x08
    out     0x94, al
    out     0x5F, al
    sti
    call    nx_t0set
    mov     dword ptr [fw_t1], 0xFFFFFFFF
2:  inc     word ptr [fw_i]
    call    fd_readid
    jnc     3f
    push    dword ptr [nx_t0]
    call    fw_reset
    pop     dword ptr [nx_t0]
    jmp     4f
3:  test    byte ptr [fd_res], 0xC0
    jnz     4f
    call    nx_now
    mov     dword ptr [fw_t1], eax
    jmp     5f
4:  call    nx_now
    cmp     eax, 5 * T_1S
    jb      2b
5:  mov     si, offset fw_t_motor
    call    fw_x
    mov     si, offset fw_k_st3
    mov     al, byte ptr [fw_st3]
    call    nx_kx2
    PS      " t_first_id="
    mov     eax, dword ptr [fw_t1]
    call    nx_pt
    movzx   eax, word ptr [fw_i]
    mov     si, offset fw_k_tries
    call    out_kd
    movzx   eax, byte ptr [fw_nrst]
    mov     si, offset fw_k_rst
    call    out_kd
    call    fd_xres
    jmp     out_nl

fw_specs:   .word 0x46C1, 0x46AF, 0x46DF, 0
fw_seeks:   .byte 1, 0, 10, 0, 40, 0, 0xFF
/* K6.5 */
fw_rd_c0:   NXROW fw_t_rclc0, 0x46, 0, 0, 1, 3, 1, 0x35, 0, NXF_DIN, 0, 1024, FW_RB
fw_rd_c3:   NXROW fw_t_rclc3, 0x46, 3, 0, 1, 3, 1, 0x35, 0, NXF_DIN, 0, 1024, FW_RB
fw_rd_c2:   NXROW fw_t_sk5c2, 0x46, 2, 0, 1, 3, 1, 0x35, 0, NXF_DIN, 0, 1024, FW_RB
fw_rd_angle: NXROW fw_t_angle, 0x46, 0, 0, 1, 3, 1, 0x35, 0, NXF_DIN, 0, 1024, FW_RB
/* K6.1, cylinder 74 */
fw_fmt74h0: NXROW fw_t_fmt0, 0x4D, 0, 0, 0xE5, 3, 8, 0x74, 0, NXF_DOUT | NXF_FMT | NXF_HIST, 0, 32, FW_IDL
fw_fmt74h1: NXROW fw_t_fmt1, 0x4D, 0, 0, 0xE5, 3, 8, 0x74, 1, NXF_DOUT | NXF_FMT | NXF_HIST, 0, 32, FW_IDL
fw_wr1:     NXROW fw_t_wr1, 0x45, 74, 0, 1, 3, 8, 0x35, 0, NXF_DOUT | NXF_HIST, 0x21, 1024, 0x0000
fw_wrtc:    NXROW fw_t_wrtc, 0x45, 74, 0, 2, 3, 8, 0x35, 0, NXF_DOUT, 0x22, 300, 0x0400
fw_wrte:    NXROW fw_t_wrte, 0x45, 74, 0, 3, 3, 8, 0x35, 0, NXF_DOUT, 0x23, 2048, 0x0800
fw_wreot:   NXROW fw_t_wreot, 0x45, 74, 0, 5, 3, 6, 0x35, 0, NXF_DOUT, 0x25, 3072, 0x1000
fw_wrmt:    NXROW fw_t_wrmt, 0xC5, 74, 0, 7, 3, 8, 0x35, 0, NXF_DOUT, 0x27, 4096, 0x2000
fw_rb74h0:  NXROW fw_t_rb0, 0x46, 74, 0, 1, 3, 8, 0x35, 0, NXF_DIN | NXF_PRE, 0, 8192, FW_RB
fw_rb74h1:  NXROW fw_t_rb1, 0x46, 74, 1, 1, 3, 3, 0x35, 1, NXF_DIN | NXF_PRE, 0, 3072, 0x6000
fw_wlist:   .word fw_wr1, fw_wrtc, fw_wrte, fw_wreot, fw_wrmt, 0
/* read-back offset, written offset: H0 R1..R8, H1 R1..R3 (R3 never written: the fill) */
fw_rbl0:    .word 0x4000, 0x0000, 0x4400, 0x0400, 0x4800, 0x0800, 0x4C00, 0x0C00
            .word 0x5000, 0x1000, 0x5400, 0x1400, 0x5800, 0x2000, 0x5C00, 0x2400, 0xFFFF
fw_rbl1:    .word 0x6000, 0x2800, 0x6400, 0x2C00, 0x6800, 0x3000, 0xFFFF
/* K6.6, cylinder 72 head 0 */
fw_xids:    .byte 72, 0, 1, 3,  72, 0, 2, 3,  72, 0, 1, 3,  80, 1, 4, 3
            .byte 72, 0, 5, 3,  72, 0, 6, 3,  72, 0, 7, 3,  72, 0, 8, 3
fw_xfmt:    NXROW fw_t_xfmt, 0x4D, 0, 0, 0xE5, 3, 8, 0x74, 0, NXF_DOUT | NXF_FMT, 0, 32, FW_IDL
fw_xw1:     NXROW fw_t_xw1, 0x45, 72, 0, 1, 3, 1, 0x35, 0, NXF_DOUT, 0x31, 1024, 0x0000
fw_xw4:     NXROW fw_t_xw4, 0x45, 80, 1, 4, 3, 4, 0x35, 0, NXF_DOUT, 0x34, 1024, 0x0400
fw_xwd6:    NXROW fw_t_xwd6, 0x49, 72, 0, 6, 3, 6, 0x35, 0, NXF_DOUT, 0x36, 1024, 0x0800
fw_xw7:     NXROW fw_t_xw7, 0x45, 72, 0, 7, 3, 7, 0x35, 0, NXF_DOUT, 0x37, 300, 0x0C00
fw_xlist:   .word fw_xfmt, fw_xw1, fw_xw4, fw_xwd6, fw_xw7, 0
fw_xr1:     NXROW fw_t_xr1, 0x46, 72, 0, 1, 3, 1, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, FW_RB
fw_xr4a:    NXROW fw_t_xr4a, 0x46, 72, 0, 4, 3, 4, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, FW_RB
fw_xr4b:    NXROW fw_t_xr4b, 0x46, 80, 1, 4, 3, 4, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, FW_RB
fw_xr6:     NXROW fw_t_xr6, 0x46, 72, 0, 6, 3, 6, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, FW_RB
fw_xr6s:    NXROW fw_t_xr6s, 0x66, 72, 0, 6, 3, 6, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, FW_RB
fw_xrd6:    NXROW fw_t_xrd6, 0x4C, 72, 0, 6, 3, 6, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, FW_RB
fw_xrd5:    NXROW fw_t_xrd5, 0x4C, 72, 0, 5, 3, 5, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, FW_RB
fw_xr7:     NXROW fw_t_xr7, 0x46, 72, 0, 7, 3, 7, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, FW_RB
fw_xr9:     NXROW fw_t_xr9, 0x46, 72, 0, 9, 3, 9, 0x35, 0, NXF_DIN | NXF_PRE, 0, 1024, FW_RB
fw_xrtk:    NXROW fw_t_xrtk, 0x42, 72, 0, 1, 3, 8, 0x35, 0, NXF_DIN | NXF_PRE, 0, 8192, FW_RB
/* the crafted reads: descriptor, the written offset to compare the first sector with (0xFFFF
 * none) */
fw_xrlist:  .word fw_xr4a, 0x0400, fw_xr4b, 0x0400, fw_xr6, 0x0800, fw_xr6s, 0x0800
            .word fw_xrd6, 0x0800, fw_xrd5, 0xFFFF, fw_xr7, 0x0C00, fw_xr9, 0xFFFF
            .word fw_xrtk, 0x0000, 0
fw_t_rclc0: .asciz "RCL_C0"
fw_t_rclc3: .asciz "RCL_C3"
fw_t_sk5c2: .asciz "SK5_C2"
fw_t_spec:  .asciz "SPECIFY"
fw_t_seek:  .asciz "SEEK"
fw_t_settle: .asciz "SETTLE"
fw_t_angle: .asciz "ANGLE"
fw_t_motor: .asciz "MOTOR"
fw_t_fmt0:  .asciz "FMT74H0"
fw_t_fmt1:  .asciz "FMT74H1"
fw_t_wr1:   .asciz "WR1"
fw_t_wrtc:  .asciz "WRTC300"
fw_t_wrte:  .asciz "WRTCEOT"
fw_t_wreot: .asciz "WREOT"
fw_t_wrmt:  .asciz "WRMT"
fw_t_rb0:   .asciz "RB74H0"
fw_t_rb1:   .asciz "RB74H1"
fw_t_rmsr:  .asciz "RECALMSR"
fw_t_smsr:  .asciz "SEEKMSR"
fw_t_xfmt:  .asciz "XFMT72"
fw_t_xw1:   .asciz "XW_R1"
fw_t_xw4:   .asciz "XW_C80H1R4"
fw_t_xwd6:  .asciz "XWDEL_R6"
fw_t_xw7:   .asciz "XWTC300_R7"
fw_t_xr1:   .asciz "XR_R1"
fw_t_xr4a:  .asciz "XR_C72R4"
fw_t_xr4b:  .asciz "XR_C80H1R4"
fw_t_xr6:   .asciz "XR_R6"
fw_t_xr6s:  .asciz "XRSK_R6"
fw_t_xrd6:  .asciz "XRDEL_R6"
fw_t_xrd5:  .asciz "XRDEL_R5"
fw_t_xr7:   .asciz "XR_R7"
fw_t_xr9:   .asciz "XR_R9"
fw_t_xrtk:  .asciz "XRTRACK"
fw_t_rids:  .asciz "XRIDS"
fw_k_s:     .asciz "s"
fw_k_from:  .asciz "from"
fw_k_to:    .asciz "to"
fw_k_i:     .asciz "i"
fw_k_k:     .asciz "k"
fw_k_st3:   .asciz "st3_off"
fw_k_tries: .asciz "tries"
fw_k_rst:   .asciz "resets"
fw_w_wp:    .asciz "write_protected"
fw_w_sync:  .asciz "no_r8"

    VARS
    .p2align 2
fw_t1:      .long 0
fw_t2:      .long 0
fw_i:       .word 0
fw_st:      .word 0
fw_from:    .byte 0
fw_to:      .byte 0
fw_st3:     .byte 0
fw_nrst:    .byte 0
    ENDVARS
