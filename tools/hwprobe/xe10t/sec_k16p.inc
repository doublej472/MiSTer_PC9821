/* sec_k16p.inc - XE16P.COM (l_k_tab.inc, with K15 and K16): batch D3's interrupt, mouse,
 * keyboard and calendar rows, each section its own keyword. Press no key. Every section puts back
 * what it writes and prints RESTORE lines; every wait is an ARTIC deadline or an iteration count.
 *
 * /MOUSEI (todo/interrupts/mouse-irq13.md): IRQ13 (slave IR5) masked, IF = 0 while sampling. For
 *   each 0xBFDB value 0-3, two trials (R<v>): the interrupt disabled (0x7FDF <- 09, the 8255 bit
 *   set of port C bit 4), 0xBFDB <- v, 20 ms, then enabled (0x7FDF <- 08) and the slave IRR bit 5
 *   recorded for 200 ms from the enable: l0= the level at the start, n= transitions, e= ARTIC
 *   ticks to each of the first 8 (k8_rec). NP2kai io/mouseif.c:164-171 restarts the
 *   (1/120 s) << v timer when bit 4 falls; MAME pc9801.cpp:1558-1560 gates the line by bit 4.
 *   RD (three trials, 0xBFDB = 0): enabled, the IRR bit 5 waited for (30 ms), then a= the IRR,
 *   0x7FD9 read (pa=), b= the IRR at once and c= 1 ms later: a request that a read of 0x7FD9
 *   clears falls at b.
 *   RESTORE: 0x7FDD bit 4 as found (by the bit set/reset), 0xBFDB <- 00 (NP2kai mouseif.c keeps
 *   timing 0 from its reset), IMR_S as found.
 *
 * /KBDI (todo/interrupts/keyboard-fifo-overrun.md): /KBDK's 8251 path (17, the keyboard
 *   reset 3A 32 at the end; sec_kbdk.inc).
 *   OVF: IRQ1 masked, IF = 0: eight 0x9F (identify, three bytes FA A0 80 each on the Xe10:
 *     docs/probes/XAUTO2-XE10-KBDK.TXT:44), 10 ms apart, none read; 30 ms; then every byte while
 *     RxRDY (at most 40): b= the bytes, s= 0x43 before each; n= the count. 0x43 bit 4 is OE.
 *   RPT (three trials): IRQ1 masked, one 0x9F, 20 ms (st= 0x43: RxRDY up, the bytes unread); then
 *     INT 09h on a counting handler that sends EOI 61 and reads nothing, IR1 opened, STI for
 *     50 ms: n= entries, e= ARTIC ticks from the opening to each of the first 8; 64 entries mask
 *     IR1 (storm=1). Then IR1 masked, the bytes drained (dr=). NP2kai io/keyboard.c re-raises
 *     IRQ1 every 781 us while a byte is unread; an edge-triggered 8259 and a line that stays up
 *     give one entry.
 *   RESTORE: 0x43 <- 3A 32 16, drained, INT 09h and IMR_M as found.
 *
 * /CALH (capture: docs/probes/D3-XE10-CALH.TXT): /CALS2's frame (sec_k14i.inc: T0, IR7
 *   masked, the clock set back to T0 + elapsed on exit), then three rows, each recording port
 *   0x33 bit 0 (DATA OUT) for 3 s in REGISTER HOLD (k8_rec: l0= n= e=):
 *   CDS  the BASE TIME SET (qc_set ends in REGISTER HOLD), recorded at once; d= ARTIC ticks from
 *        the end of the set to the start of the record, so e + d is the time from the set.
 *   CDW  the same set, 0.3 s in HOLD, then the record (d= from the set again).
 *   CDN  no set: a seconds change waited for in TIME READ (qc_edge), REGISTER HOLD, the record;
 *        d= ticks from the change seen to the start of the record.
 *   Kit 15 measured a 1 Hz square wave in HOLD (docs/probes/KIT15-XE10-CALS3.TXT:62) and a TIME
 *   SET restarting the second (:38, TICK16).
 *
 * /LATEK, /LATEI, /LATEA, /LATEO (todo/reverification/pic-late-ack-window.md "Kit 16"): /IRACE's
 *   engine (counting handlers on vectors 08-17, own / late / s0f / s17, sec_irace.inc) and
 *   /LATEW's frame (sec_k15c.inc). IF = 0 except the K-nop loop's `sti; nop; nop; cli`.
 *   K list for LK_K and LI*_K: 0 16 32 64 96 128 192 255 (written over ir_ks for the section and
 *   put back). An IDENTIFY's BSY wait is 100 ms of ARTIC; eight timeouts end a variant's trials.
 *   LATEK  LK_K: /LATEW's trial (IDENTIFY DEVICE EC to bank 0 device 0, IR9 and master IR7 open,
 *          the 0x064E read withdraws INTRQ, then K nops; sti; nop; nop; cli), 64 per K.
 *   LATEI  the same withdraw with no INTA (master IMR FF, slave FD): K nops, then one read of the
 *          sample; hi= trials whose sample still shows the request, early= trials where it was
 *          already down before the withdraw. LIS_K the slave IRR bit 1 (OCW3 0A), LID_K 0x0433
 *          bit 0, LIM_K the master IRR bit 7 (the cascade); 64 per K.
 *   LATEA  bank 1 device 0, the ATAPI drive. The detect (after ROW B1SEL) runs with IF = 0, IR9
 *          masked and bank 0 selected again before any output (`I LATEA det= st= sig=`): 64 reads
 *          of 0x074C for a value other than FF with BSY clear, else `SKIP atapi_absent`; DEVICE
 *          RESET (08), BSY clear in 1 s, 0x064E read (st=), the EB14 signature (0x0648/0x064A),
 *          else SKIP. Then the command probe (`I LATEA nien=08 a1=t,st,ir a1b= ec= cmd=`, same
 *          frame): 0x074C <- 08 (nIEN = 0), then IDENTIFY PACKET DEVICE (A1) twice and IDENTIFY
 *          DEVICE (EC, which an ATAPI device aborts with INTRQ), each with BSY and DRQ clear
 *          first and 5 s of ARTIC for BSY: t= ARTIC ticks busy (FFFFFFFF: still busy), st= the
 *          status, ir= the slave IRR bit 1 before the status read. The Sony CDU76E-NE holds the
 *          first A1 after a reset busy for 2073-2080 ms (docs/probes/CDPROBE-XE10.TXT:45). The
 *          trials use the first of A1 (the second run) and EC that cleared BSY within 30 ms with
 *          INTRQ seen (cmd=), else `SKIP atapi_slow`. Then LAW_K (/LATEW's loop, its K list
 *          0 1 2 4 8 16 32 64), LAIS_K and LAID_K (/LATEI's slave IRR and 0x0433 samples); 32 per K.
 *          No command is written while BSY or DRQ is up; the data port is read only while the
 *          alternate status shows DRQ (a 0x0640 read the drive does not answer stops the CPU).
 *          After any timeout the drive is recovered (BSY waited 5 s, else DEVICE RESET and 1 s,
 *          DRQ drained); the section ends (`SKIP atapi_timeouts`) after the first variant with
 *          eight. Bank 1's 0x064C is put back.
 *   LATEO  OPNA timer A on IRQ12 (slave IR4): 0xA460 bit 0 opened, 0x29 <- 01, 0x110 <- 80, 1C
 *          (XE10Q /OPNIRQ's T01 row: docs/probes/KIT14-XE10-OPNIRQ.TXT); per trial 0x27 <- 30,
 *          0x24 <- FF, 0x25 <- 03, 0x27 <- 15, the slave IRR bit 4 waited for (10 ms), IR4 and
 *          master IR7 opened with IF = 0, 0x27 selected, then the 0x18A write of 30 (flags reset)
 *          withdraws the request, then K nops; sti; nop; nop; cli. An entry at 0x14 is own when
 *          0x188 bit 0 (the timer A flag) is set at entry. LO_K: K 0 1 2 4 8 16 32 64, 64 per K.
 *          SKIP when INT 60h is hooked (a sound driver). RESTORE: 0x27 <- 30, 0x110 <- 80, 1C,
 *          0x29 <- 1F, 0xA460 as found (/OPNIRQ's quieting).
 *   RESTORE: /IRACE's (the vectors, IMRs, OCW3 0A, bank 0's 0x064C and 0x0432).
 */
tc_mousei:  .asciz "W: 7FDF (08 09: port C bit 4; as found after), BFDB (00-03, 00 after), 0A (IMR_S bit 5); R: 7FD9 7FDD, slave IRR"
tc_kbdi:    .asciz "W: 43 (17, then 3A 32 16), 41 (9F), 00/02 (EOI 61, IMR_M bit 1), IVT[09h] (restored)"
tc_calh:    .asciz "W: 20 (calendar serial: TIME SET 48 bits, TIME READ, REGISTER HOLD), 0A (IMR_S bit 7); the clock set back to T0 (+ elapsed when T0 is valid)"
tc_latek:   .asciz "IVT 08-17 (counting handlers, restored) IMR_M IMR_S (restored) OCW3 0B/0A EOI 6x; 0x432=00, 0x64C=A0, 0x64E <- EC (IDENTIFY, data read and dropped), 0x64C/0x432 restored"
tc_latei:   .asciz "IMR_M (FF) IMR_S (FD), restored; OCW3 0A; 0x432=00, 0x64C=A0, 0x64E <- EC (IDENTIFY, data read and dropped), 0x64C/0x432 restored"
tc_latea:   .asciz "IVT 08-17 (restored) IMR_M IMR_S (restored) OCW3 0B/0A EOI 6x; 0x432=01, 0x64C=A0, 0x74C=08, 0x64E <- 08 (DEVICE RESET), A1 (IDENTIFY PACKET), EC (IDENTIFY, aborted), data read and dropped; bank 1's 0x64C, 0x432 restored"
tc_lateo:   .asciz "IVT 08-17 (restored) IMR_M IMR_S (restored) OCW3 0B/0A EOI 6x; A460 bit 0 (as found after), OPNA 24 25 27 29 (27=30, 29=1F after), ext 10 (80 then 1C)"
nm_mousei:  .asciz "MOUSEI"
nm_kbdi:    .asciz "KBDI"
nm_calh:    .asciz "CALH"
nm_latek:   .asciz "LATEK"
nm_latei:   .asciz "LATEI"
nm_latea:   .asciz "LATEA"
nm_lateo:   .asciz "LATEO"

/* ================================================================ /MOUSEI */
k16_tr:     .asciz "R0"
k16_trd:    .asciz "RD"
k16_n7fdd:  .asciz "P7FDD_BIT4"
k16_nbfdb:  .asciz "PBFDB"

k16_mrow:                               /* AL = 0xBFDB value: one R<v> trial */
    pushad
    mov     byte ptr [k16_mv], al
    add     al, '0'
    mov     byte ptr [k16_tr + 1], al
    call    mk_rearm
    mov     si, offset k16_tr
    mov     ax, 0x7FDD
    call    row_mark
    cli
    mov     dx, 0x7FDF
    mov     al, 0x09
    out     dx, al
    mov     dx, 0xBFDB
    mov     al, byte ptr [k16_mv]
    out     dx, al
    mov     eax, 6144
    call    mk_wait
    call    mk_irrs
    mov     dx, 0x7FDF
    mov     al, 0x08
    out     dx, al
    mov     dx, 0x0008
    mov     bl, 0x20
    mov     eax, 61440
    call    k8_rec
    mov     dx, 0x7FDF
    mov     al, 0x09
    out     dx, al
    sti
    mov     si, offset k16_tr
    mov     ah, 0xFF
    call    k8_prec
    popad
    ret

k16_mrd:                                /* one RD trial */
    pushad
    call    mk_rearm
    mov     si, offset k16_trd
    mov     ax, 0x7FD9
    call    row_mark
    cli
    mov     dx, 0x7FDF
    mov     al, 0x09
    out     dx, al
    mov     dx, 0xBFDB
    xor     al, al
    out     dx, al
    mov     eax, 6144
    call    mk_wait
    mov     dx, 0x7FDF
    mov     al, 0x08
    out     dx, al
    mov     byte ptr [k16_tmo], 0
    mov     eax, 9216
    call    dl_start
1:  call    mk_irrs
    test    al, 0x20
    jnz     2f
    call    dl_check
    jnc     1b
    mov     byte ptr [k16_tmo], 1
2:  mov     byte ptr [k16_ra], al
    mov     dx, 0x7FD9
    in      al, dx
    mov     byte ptr [k16_rp], al
    in      al, 0x08
    mov     byte ptr [k16_rb], al
    mov     eax, T_1MS
    call    mk_wait
    in      al, 0x08
    mov     byte ptr [k16_rc], al
    mov     dx, 0x7FDF
    mov     al, 0x09
    out     dx, al
    sti
    mov     si, offset k16_trd
    call    mk_x
    PS      " a="
    mov     al, byte ptr [k16_ra]
    call    out_x2
    PS      " pa="
    mov     al, byte ptr [k16_rp]
    call    out_x2
    PS      " b="
    mov     al, byte ptr [k16_rb]
    call    out_x2
    PS      " c="
    mov     al, byte ptr [k16_rc]
    call    out_x2
    PS      " to="
    mov     al, byte ptr [k16_tmo]
    call    out_x2
    call    out_nl
    popad
    ret

sec_mousei:
    mov     si, offset nm_mousei
    mov     eax, WD_20S
    mov     bx, offset k16_mexit
    call    sec_begin
    mov     byte ptr [k16_mw], 0
    mov     dx, 0x7FDD
    in      al, dx
    mov     byte ptr [k16_pc], al
    mov     si, offset k_STATE
    call    info_start
    PS      "p7fdd="
    call    out_x2
    PS      " imr_s="
    mov     al, byte ptr [imr_s_save]
    call    out_x2
    cli
    call    mk_irrs
    sti
    PS      " irr_s="
    call    out_x2
    call    out_nl
    mov     byte ptr [k16_mw], 1
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x20
    out     0x0A, al
    sti
    xor     cl, cl
1:  mov     al, cl
    call    k16_mrow
    mov     al, cl
    call    k16_mrow
    inc     cl
    cmp     cl, 4
    jb      1b
    call    k16_mrd
    call    k16_mrd
    call    k16_mrd
k16_mexit:
    call    sec_disarm
    cmp     byte ptr [k16_mw], 0
    je      2f
    cli
    mov     dx, 0x7FDF
    mov     al, byte ptr [k16_pc]
    shr     al, 4
    and     al, 1
    or      al, 0x08                    /* bit set/reset of port C bit 4 to its as-found value */
    out     dx, al
    mov     dx, 0xBFDB
    xor     al, al
    out     dx, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    mov     al, 0x0A
    out     0x08, al
    sti
    mov     dx, 0x7FDD
    in      al, dx
    mov     ah, al
    and     ah, 0x10
    mov     al, byte ptr [k16_pc]
    and     al, 0x10
    mov     si, offset k16_n7fdd
    call    mk_rs8
    mov     si, offset k16_nbfdb
    xor     eax, eax
    call    rs_default
    mov     dx, 0x0A
    mov     al, byte ptr [imr_s_save]
    mov     si, offset mk_imrs
    call    rs_port8
2:  call    sec_end
    ret

/* ================================================================ /KBDI */
k16_tovf:   .asciz "OVF"
k16_trpt:   .asciz "RPT"
k16_n09:    .asciz "VEC09"

k16_txrdy:                              /* TxRDY (0x43 bit 0), bounded 10 ms; IF unchanged */
    push    eax
    mov     eax, T_10MS
    call    dl_start
1:  in      al, 0x43
    test    al, 0x01
    jnz     2f
    call    dl_check
    jnc     1b
2:  pop     eax
    ret

/* k16_kdrain: every byte while RxRDY, at most 40 -> k16_kb/k16_ks, k16_kn */
k16_kdrain:
    push    bx
    xor     bx, bx
1:  in      al, 0x43
    test    al, 0x02
    jz      2f
    mov     byte ptr [k16_kss + bx], al
    in      al, 0x41
    mov     byte ptr [k16_kb + bx], al
    inc     bx
    cmp     bx, 40
    jb      1b
2:  mov     word ptr [k16_kn], bx
    pop     bx
    ret

k16_kovf:
    pushad
    call    mk_rearm
    mov     si, offset k16_tovf
    mov     ax, 0x0041
    call    row_mark
    cli
    call    qk_drain
    mov     cx, 8
1:  call    k16_txrdy
    mov     al, 0x9F
    out     0x41, al
    mov     eax, T_10MS
    call    mk_wait
    loop    1b
    mov     eax, 9216
    call    mk_wait
    call    k16_kdrain
    mov     al, 0x17                    /* error reset (bit 4) with TxEN */
    out     0x43, al
    sti
    mov     si, offset k16_tovf
    call    mk_x
    PS      " n="
    movzx   eax, word ptr [k16_kn]
    call    out_d
    mov     cx, word ptr [k16_kn]
    mov     si, offset qk_kb
    mov     bx, offset k16_kb
    call    mk_hexs
    mov     si, offset qk_ks
    mov     bx, offset k16_kss
    call    mk_hexs
    call    out_nl
    popad
    ret

/* k16_kh: INT 09h during RPT: count, the ARTIC time of the first 8 entries, EOI 61, nothing read */
k16_kh:
    push    eax
    push    bx
    push    ds
    push    cs
    pop     ds
    movzx   bx, byte ptr [k16_kcnt]
    cmp     bx, 8
    jae     1f
    call    artic_read
    sub     eax, dword ptr [k16_t]
    and     eax, 0x00FFFFFF
    shl     bx, 2
    mov     dword ptr [k16_ke + bx], eax
1:  inc     byte ptr [k16_kcnt]
    cmp     byte ptr [k16_kcnt], 64
    jb      2f
    in      al, 0x02
    or      al, 0x02
    out     0x02, al
    mov     byte ptr [k16_kst], 1
2:  mov     al, 0x61
    out     0x00, al
    pop     ds
    pop     bx
    pop     eax
    iret

k16_krpt:
    pushad
    call    mk_rearm
    mov     si, offset k16_trpt
    mov     ax, 0x0041
    call    row_mark
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x02
    out     0x02, al
    call    qk_drain
    call    k16_txrdy
    mov     al, 0x9F
    out     0x41, al
    mov     eax, 6144
    call    mk_wait
    in      al, 0x43
    mov     byte ptr [k16_kst0], al
    mov     byte ptr [k16_kcnt], 0
    mov     byte ptr [k16_kst], 0
    mov     dword ptr [k16_ke], 0
    mov     bx, 0x09*4
    mov     ax, offset k16_kh
    call    mk_vset
    mov     byte ptr [k16_kv], 1
    call    artic_read
    mov     dword ptr [k16_t], eax
    mov     al, byte ptr [imr_m_save]
    and     al, 0xFD
    out     0x02, al
    sti
    mov     eax, 15360
    call    mk_wait
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x02
    out     0x02, al
    mov     bx, 0x09*4
    mov     eax, dword ptr [k16_v09]
    call    mk_vput
    mov     byte ptr [k16_kv], 0
    call    k16_kdrain
    mov     al, 0x17
    out     0x43, al
    sti
    mov     si, offset k16_trpt
    call    mk_x
    PS      " st="
    mov     al, byte ptr [k16_kst0]
    call    out_x2
    PS      " n="
    movzx   eax, byte ptr [k16_kcnt]
    call    out_d
    PS      " storm="
    movzx   eax, byte ptr [k16_kst]
    call    out_d
    movzx   cx, byte ptr [k16_kcnt]
    cmp     cx, 8
    jbe     1f
    mov     cx, 8
1:  mov     si, offset k8_ke
    mov     bx, offset k16_ke
    call    mk_decs
    PS      " dr="
    mov     cx, word ptr [k16_kn]
    jcxz    3f
    xor     bx, bx
2:  mov     al, byte ptr [k16_kb + bx]
    call    out_x2
    inc     bx
    loop    2b
    jmp     4f
3:  mov     al, '-'
    call    out_c
4:  call    out_nl
    popad
    ret

sec_kbdi:
    mov     si, offset nm_kbdi
    mov     eax, WD_20S
    mov     bx, offset k16_kexit
    call    sec_begin
    mov     byte ptr [k16_kw], 0
    mov     byte ptr [k16_kv], 0
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_m="
    in      al, 0x02
    call    out_x2
    PS      " st43="
    in      al, 0x43
    call    out_x2
    call    out_nl
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr es:[0x09*4]
    pop     es
    mov     dword ptr [k16_v09], eax
    mov     byte ptr [k16_kw], 1
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x02
    out     0x02, al
    call    qk_drain
    mov     al, 0x17
    out     0x43, al
    sti
    call    k16_kovf
    call    k16_krpt
    call    k16_krpt
    call    k16_krpt
k16_kexit:
    call    sec_disarm
    cmp     byte ptr [k16_kv], 0
    je      1f
    cli
    mov     bx, 0x09*4
    mov     eax, dword ptr [k16_v09]
    call    mk_vput
    mov     byte ptr [k16_kv], 0
    sti
1:  cmp     byte ptr [k16_kw], 0
    je      2f
    cli
    mov     al, byte ptr [imr_m_save]
    or      al, 0x02
    out     0x02, al
    mov     al, 0x3A
    out     0x43, al
    mov     al, 0x32
    out     0x43, al
    mov     al, 0x16
    out     0x43, al
    sti
    mov     eax, 15360
    call    mk_wait
    cli
    call    qk_drain
    mov     al, byte ptr [imr_m_save]
    out     0x02, al
    sti
    mov     si, offset qk_n43
    mov     eax, 0x16
    call    rs_default
    push    es
    xor     ax, ax
    mov     es, ax
    mov     edx, dword ptr es:[0x09*4]
    pop     es
    mov     eax, dword ptr [k16_v09]
    mov     si, offset k16_n09
    call    mk_rsv
    mov     dx, 0x02
    mov     al, byte ptr [imr_m_save]
    mov     si, offset mk_imrm
    call    rs_port8
2:  call    sec_end
    ret

/* ================================================================ /CALH */
k16_tcds:   .asciz "CDS"
k16_tcdw:   .asciz "CDW"
k16_tcdn:   .asciz "CDN"

/* k16_crec: SI = tag; [k16_t] = the reference time -> REGISTER HOLD, then 3 s of 0x33 bit 0 */
k16_crec:
    push    si
    pushf
    cli
    xor     ah, ah
    call    qc_send
    popf
    call    artic_read
    sub     eax, dword ptr [k16_t]
    and     eax, 0x00FFFFFF
    mov     dword ptr [k16_d], eax
    mov     dx, 0x0033
    mov     bl, 0x01
    mov     eax, 921600
    call    k8_rec
    pop     si
    call    mk_x
    PS      " d="
    mov     eax, dword ptr [k16_d]
    call    out_d
    PS      " l0="
    mov     al, byte ptr [k8_l0]
    call    out_x2
    PS      " n="
    mov     eax, dword ptr [k8_n]
    call    out_d
    mov     cx, word ptr [k8_ne]
    shr     cx, 2
    mov     si, offset k8_ke
    mov     bx, offset k8_e
    call    mk_decs
    jmp     out_nl

k16_crows:
    call    mk_rearm
    mov     si, offset k16_tcds
    mov     ax, 0x0033
    call    row_mark
    mov     si, offset qc_base
    call    qc_set
    call    artic_read
    mov     dword ptr [k16_t], eax
    mov     si, offset k16_tcds
    call    k16_crec
    call    mk_rearm
    mov     si, offset k16_tcdw
    mov     ax, 0x0033
    call    row_mark
    mov     si, offset qc_base
    call    qc_set
    call    artic_read
    mov     dword ptr [k16_t], eax
    mov     ecx, 92160
    call    qc_wait
    mov     si, offset k16_tcdw
    call    k16_crec
    call    mk_rearm
    mov     si, offset k16_tcdn
    mov     ax, 0x0033
    call    row_mark
    call    qc_edge
    mov     dword ptr [k16_t], eax
    jnc     1f
    call    artic_read                  /* no change seen: d= from the end of the wait */
    mov     dword ptr [k16_t], eax
1:  mov     si, offset k16_tcdn
    call    k16_crec
    jmp     kc_exit

sec_calh:
    mov     byte ptr [k16_con], 1
    jmp     sec_cals2

/* ================================================================ /LATEK /LATEI /LATEA /LATEO */
k16_ks:     .byte 0, 16, 32, 64, 96, 128, 192, 255
    .macro IRL_X k
irl_lk_\k:
    .rept   \k
    nop
    .endr
    sti
    nop
    nop
    cli
    ret
irl_lk_\k\()_e:
irl_li_\k:
    .rept   \k
    nop
    .endr
    in      al, dx
    ret
irl_li_\k\()_e:
    .endm
    .irp k, 0, 16, 32, 64, 96, 128, 192, 255
    IRL_X \k
    .endr
irt_lk: .word irl_lk_0, irl_lk_0_e, irl_lk_16, irl_lk_16_e, irl_lk_32, irl_lk_32_e, irl_lk_64, irl_lk_64_e
        .word irl_lk_96, irl_lk_96_e, irl_lk_128, irl_lk_128_e, irl_lk_192, irl_lk_192_e, irl_lk_255, irl_lk_255_e
irt_li: .word irl_li_0, irl_li_0_e, irl_li_16, irl_li_16_e, irl_li_32, irl_li_32_e, irl_li_64, irl_li_64_e
        .word irl_li_96, irl_li_96_e, irl_li_128, irl_li_128_e, irl_li_192, irl_li_192_e, irl_li_255, irl_li_255_e
/* /LATEW's loop (sec_k15c.inc irl_l_*): K nops; sti; nop; nop; cli, K = ir_ks's list */
    .macro IRL_W k
irl_lw_\k:
    .rept   \k
    nop
    .endr
    sti
    nop
    nop
    cli
    ret
irl_lw_\k\()_e:
    .endm
    .irp k, 0, 1, 2, 4, 8, 16, 32, 64
    IRL_W \k
    .endr
irt_lw: .word irl_lw_0, irl_lw_0_e, irl_lw_1, irl_lw_1_e, irl_lw_2, irl_lw_2_e, irl_lw_4, irl_lw_4_e
        .word irl_lw_8, irl_lw_8_e, irl_lw_16, irl_lw_16_e, irl_lw_32, irl_lw_32_e, irl_lw_64, irl_lw_64_e

/* k16_irs: /LATEW's frame (sec_k15c.inc k7_irs): the vectors saved, bank 0's 0x064C read */
k16_irs:
    xor     al, al
    mov     byte ptr [ir_ran], al
    mov     byte ptr [ir_hooked], al
    mov     byte ptr [ir_kw], al
    mov     byte ptr [ir_idew], al
    mov     byte ptr [ir_kdead], al
    cli
    push    es
    xor     ax, ax
    mov     es, ax
    xor     bx, bx
1:  mov     eax, dword ptr es:[0x20 + bx]
    mov     dword ptr [ir_vsave + bx], eax
    add     bx, 4
    cmp     bx, 64
    jb      1b
    pop     es
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [ir_bank], al
    xor     al, al
    out     dx, al
    call    ir_settle
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [ir_64c], al
    mov     dx, 0x0432
    mov     al, byte ptr [ir_bank]
    out     dx, al
    call    ir_settle
    sti
    mov     si, offset k_STATE
    call    info_start
    PS      "imr_m="
    mov     al, byte ptr [imr_m_save]
    call    out_x2
    PS      " imr_s="
    mov     al, byte ptr [imr_s_save]
    call    out_x2
    PS      " bank432="
    mov     al, byte ptr [ir_bank]
    call    out_x2
    PS      " p64c_b0="
    mov     al, byte ptr [ir_64c]
    call    out_x2
    call    out_nl
    mov     byte ptr [ir_ran], 1
    ret
k16_t_lk:   .asciz "LK_K"
k16_t_lis:  .asciz "LIS_K"
k16_t_lid:  .asciz "LID_K"
k16_t_lim:  .asciz "LIM_K"
k16_t_law:  .asciz "LAW_K"
k16_t_lais: .asciz "LAIS_K"
k16_t_laid: .asciz "LAID_K"
k16_t_lo:   .asciz "LO_K"
k16_m_sel:  .asciz "B1SEL"
k16_m_end:  .asciz "B1END"
k16_s_ata:  .asciz "atapi_absent"
k16_s_sig:  .asciz "atapi_no_signature"
k16_s_slow: .asciz "atapi_slow"
k16_s_tmo:  .asciz "atapi_timeouts"
k16_s_drv:  .asciz "sound_driver"
k16_n64c1:  .asciz "P64C_B1"
k16_nopn:   .asciz "OPNA_27_30_110_1C_29_1F"
k16_na460:  .asciz "PA460"
k16_flk:
    .word   k16_t_lk, irt_lk, k16_lwtrial, 64
    .byte   0x11, 1, 3, 1
k16_fli:
    .word   k16_t_lis, irt_li, k16_litrial, 64
    .byte   0x11, 1, 3, 0
    .word   k16_t_lid, irt_li, k16_litrial, 64
    .byte   0x11, 1, 3, 0
    .word   k16_t_lim, irt_li, k16_litrial, 64
    .byte   0x11, 1, 3, 0
k16_fla:
    .word   k16_t_law, irt_lw, k16_lwtrial, 32
    .byte   0x11, 1, 3, 1
    .word   k16_t_lais, irt_li, k16_litrial, 32
    .byte   0x11, 1, 3, 0
    .word   k16_t_laid, irt_li, k16_litrial, 32
    .byte   0x11, 1, 3, 0
k16_flo:
    .word   k16_t_lo, irt_lw, k16_lotrial, 64
    .byte   0x14, 4, 3, 1
/* the LI samples: port, mask (in the order of the LI and LAI descriptors) */
k16_smp:    .word 0x0008, 0x02, 0x0433, 0x01, 0x0000, 0x80

k16_kswap:                              /* exchange ir_ks and k16_ks (8 bytes) */
    push    eax
    mov     eax, dword ptr [ir_ks]
    xchg    eax, dword ptr [k16_ks]
    mov     dword ptr [ir_ks], eax
    mov     eax, dword ptr [ir_ks + 4]
    xchg    eax, dword ptr [k16_ks + 4]
    mov     dword ptr [ir_ks + 4], eax
    xor     byte ptr [k16_sw], 1
    pop     eax
    ret

/* k16_bsy: BSY (0x074C bit 7) clear within 100 ms; CF = 1 on a timeout. DX is changed. */
k16_bsy:
    push    eax
    call    artic_read
    mov     dword ptr [k16_tb], eax
1:  mov     dx, 0x074C
    in      al, dx
    test    al, 0x80
    jz      2f
    mov     eax, dword ptr [k16_tb]
    call    artic_since
    cmp     eax, T_100MS
    jb      1b
    pop     eax
    stc
    ret
2:  pop     eax
    clc
    ret

/* k16_irq9: the slave IRR bit 1 within 10 ms of ARTIC; CF = 1 on a timeout. AL is changed. */
k16_irq9:
    push    eax
    call    artic_read
    mov     dword ptr [k16_ta], eax
1:  call    mk_irrs
    test    al, 0x02
    jnz     2f
    mov     eax, dword ptr [k16_ta]
    call    artic_since
    cmp     eax, T_10MS
    jb      1b
    pop     eax
    stc
    ret
2:  pop     eax
    clc
    ret

/* k16_tout: a trial's timeout: ir_to counted; on bank 1 the drive is recovered, and the eighth
 * timeout ends the section (k16_abt) */
k16_tout:
    inc     dword ptr [ir_to]
    cmp     byte ptr [k16_bank], 1
    jne     1f
    call    k16_aend
    cmp     dword ptr [ir_to], 8
    jb      1f
    mov     byte ptr [k16_abt], 1
1:  ret

/* k16_end: the trial's end on the selected bank */
k16_end:
    cmp     byte ptr [k16_bank], 1
    je      k16_aend
    jmp     ir_ide_end

/* k16_await: BSY (0x074C bit 7) clear within EAX ARTIC ticks (the watchdog runs); CF = 1 on a
 * timeout. AL = the last alternate status. */
k16_await:
    push    dx
    call    dl_start
    mov     dx, 0x074C
1:  in      al, dx
    test    al, 0x80
    jz      2f
    call    dl_check
    jnc     1b
    pop     dx
    stc
    ret
2:  pop     dx
    clc
    ret

/* k16_adrain: while the alternate status shows DRQ with BSY clear, one word of 0x0640 (at most
 * 2048 words); then the status read (0x064E). AL = that status. */
k16_adrain:
    push    cx
    push    dx
    mov     cx, 2048
1:  mov     dx, 0x074C
    in      al, dx
    and     al, 0x88
    cmp     al, 0x08
    jne     2f
    mov     dx, 0x0640
    in      ax, dx
    loop    1b
2:  mov     dx, 0x064E
    in      al, dx
    pop     dx
    pop     cx
    ret

/* k16_aend: IF = 0, bank 1 selected: BSY clear within 5 s, else DEVICE RESET (08) and 1 s; DRQ
 * drained; INTRQ cleared by the status read. AL = that status; EAX is changed. */
k16_aend:
    mov     eax, T_1S * 5
    call    k16_await
    jnc     1f
    push    dx
    mov     dx, 0x064E
    mov     al, 0x08
    out     dx, al
    pop     dx
    call    ir_settle
    mov     eax, T_1S
    call    k16_await
1:  jmp     k16_adrain

/* k16_acmd: IF = 0, bank 1 device 0 selected. AL = command, written only with BSY and DRQ clear
 * (5 s, then the drain); BSY waited 5 s of ARTIC. -> EAX = ARTIC ticks busy (FFFFFFFF: BSY still
 * up, or the drive never went idle), BL = the status, BH = the slave IRR bit 1 before it. */
k16_acmd:
    push    cx
    push    dx
    mov     cl, al
    call    mk_rearm
    call    k16_aend
    mov     bl, al
    mov     bh, 0
    test    al, 0x88
    jnz     8f
    call    mk_rearm
    mov     dx, 0x064E
    mov     al, cl
    out     dx, al
    call    artic_read
    mov     dword ptr [k16_ta], eax
    call    ir_settle
    mov     eax, T_1S * 5
    call    k16_await
    jc      8f
    mov     eax, dword ptr [k16_ta]
    call    artic_since
    push    eax
    call    mk_irrs
    and     al, 0x02
    shr     al, 1
    mov     bh, al
    call    k16_adrain
    mov     bl, al
    pop     eax
    jmp     9f
8:  mov     eax, 0xFFFFFFFF
9:  pop     dx
    pop     cx
    ret

/* k16_aprobe: IF = 0, IR9 masked, bank 1 selected: nIEN cleared, A1, A1, EC (k16_ares: t, st, ir
 * each); k16_cmd = the trials' command, or 0 */
k16_aprobe:
    push    si
    mov     dx, 0x074C
    mov     al, 0x08
    out     dx, al
    call    ir_settle
    mov     si, offset k16_ares
    mov     al, 0xA1
    call    k16_ap1
    mov     al, 0xA1
    call    k16_ap1
    mov     al, 0xEC
    call    k16_ap1
    mov     byte ptr [k16_cmd], 0
    mov     si, offset k16_ares + 6
    mov     ah, 0xA1
    call    k16_apick
    jnc     1f
    mov     si, offset k16_ares + 12
    mov     ah, 0xEC
    call    k16_apick
    jc      2f
1:  mov     byte ptr [k16_cmd], ah
2:  pop     si
    ret
k16_ap1:
    call    k16_acmd
    mov     dword ptr [si], eax
    mov     word ptr [si+4], bx
    add     si, 6
    ret
k16_apick:                              /* SI = a result: CF = 0 when fast and INTRQ seen */
    cmp     dword ptr [si], T_10MS * 3
    jae     1f
    cmp     byte ptr [si+5], 1
    jne     1f
    clc
    ret
1:  stc
    ret

/* k16_aline: the command probe's line */
k16_aline:
    push    si
    mov     si, offset k_I
    call    info_start
    PS      "nien=08"
    mov     si, offset k16_ares
    mov     cx, 3
    mov     di, offset k16_akeys
1:  push    cx
    push    si
    mov     si, word ptr [di]
    call    mk_key
    pop     si
    mov     eax, dword ptr [si]
    call    out_x8
    mov     al, ','
    call    out_c
    mov     al, byte ptr [si+4]
    call    out_x2
    mov     al, ','
    call    out_c
    mov     al, byte ptr [si+5]
    call    out_x2
    add     si, 6
    add     di, 2
    pop     cx
    loop    1b
    PS      " cmd="
    mov     al, byte ptr [k16_cmd]
    call    out_x2
    call    out_nl
    pop     si
    ret
k16_k_a1:   .asciz "a1"
k16_k_a1b:  .asciz "a1b"
k16_k_ec:   .asciz "ec"
k16_akeys:  .word k16_k_a1, k16_k_a1b, k16_k_ec

/* k16_afam: BX = descriptor, SI = sample pair or 0 -> ir_family's eight variants, ending after
 * the variant that set k16_abt; CF = 1 then */
k16_afam:
    test    si, si
    jz      1f
    mov     ax, word ptr [si]
    mov     word ptr [k16_sport], ax
    mov     al, byte ptr [si+2]
    mov     byte ptr [k16_smask], al
1:  xor     al, al
2:  push    ax
    push    bx
    call    ir_variant
    pop     bx
    pop     ax
    cmp     byte ptr [k16_abt], 0
    jne     3f
    inc     al
    cmp     al, 8
    jb      2b
    clc
    ret
3:  stc
    ret

/* k16_sel: bank [k16_bank], device 0 (0x064C <- A0), BSY clear; CF = not ready */
k16_sel:
    push    dx
    mov     dx, 0x0432
    mov     al, byte ptr [k16_bank]
    out     dx, al
    call    ir_settle
    mov     dx, 0x064C
    mov     al, 0xA0
    out     dx, al
    call    ir_settle
    call    k16_bsy
    jc      1f
    cmp     byte ptr [k16_bank], 1
    jne     1f
    call    k16_adrain                  /* the status read; DRQ drained */
    test    al, 0x88
    jz      1f
    stc
1:  pop     dx
    ret

/* k16_lwtrial: /LATEW's trial on [k16_bank] with [k16_cmd]. IF = 0 on entry and exit. */
k16_lwtrial:
    cmp     byte ptr [k16_abt], 0
    jne     9f
    cmp     dword ptr [ir_to], 8
    jae     9f
    cli
    mov     al, 0xFF
    out     0x0A, al
    mov     al, 0x7F
    out     0x02, al
    call    k16_sel
    jnc     1f
    jmp     k16_tout
1:  mov     dx, 0x064E
    in      al, dx
    call    mk_irrs
    test    al, 0x02
    jz      2f
    inc     dword ptr [ir_pre]
2:  mov     word ptr [ir_tn], 0
    mov     byte ptr [ir_rem], 1
    mov     al, 0xFD
    out     0x0A, al
    mov     dx, 0x064E
    mov     al, byte ptr [k16_cmd]
    out     dx, al
    call    k16_bsy
    jc      6f
    call    k16_irq9
    jnc     5f
6:  call    k16_tout
    jmp     7f
5:  mov     dx, 0x064E
    in      al, dx                      /* the withdraw */
    call    word ptr [ir_fn]            /* K nops; sti; nop; nop; cli */
    mov     eax, IR_SETTLE
    call    ir_wait
    cli
    inc     dword ptr [ir_ev]
7:  mov     dx, 0x0433
    in      al, dx
    test    al, 0x01
    jz      8f
    inc     dword ptr [ir_left]
8:  call    k16_end
    mov     al, 0xFF
    out     0x0A, al
    cmp     word ptr [ir_tn], 1
    jbe     9f
    inc     dword ptr [ir_multi]
9:  ret

/* k16_litrial: the withdraw with no INTA, then K nops and one read of [k16_sport] & [k16_smask] */
k16_litrial:
    cmp     byte ptr [k16_abt], 0
    jne     9f
    cmp     dword ptr [ir_to], 8
    jae     9f
    cli
    mov     al, 0xFF
    out     0x02, al
    mov     al, 0xFD                    /* IR9 open at the slave: its INT reaches master IR7 */
    out     0x0A, al
    call    k16_sel
    jnc     1f
    jmp     k16_tout
1:  mov     dx, 0x064E
    in      al, dx
    mov     word ptr [ir_tn], 0
    mov     al, byte ptr [k16_cmd]
    out     dx, al
    call    k16_bsy
    jc      6f
    call    k16_irq9
    jnc     5f
6:  call    k16_tout
    jmp     7f
5:  call    mk_irrm
    mov     dx, word ptr [k16_sport]
    in      al, dx
    test    al, byte ptr [k16_smask]
    jnz     51f
    inc     dword ptr [ir_early]
51: mov     bx, word ptr [k16_sport]
    mov     dx, 0x064E
    in      al, dx                      /* the withdraw */
    mov     dx, bx
    call    word ptr [ir_fn]            /* K nops; in al, dx */
    test    al, byte ptr [k16_smask]
    jz      52f
    inc     dword ptr [ir_hi]
52: inc     dword ptr [ir_ev]
7:  mov     dx, 0x0433
    in      al, dx
    test    al, 0x01
    jz      8f
    inc     dword ptr [ir_left]
8:  call    k16_end
    mov     al, 0xFF
    out     0x0A, al
9:  ret

/* k16_lotrial: OPNA timer A's request withdrawn by the flag reset, then the K-nop loop */
k16_lotrial:
    cmp     dword ptr [ir_to], 8
    jae     9f
    cli
    mov     al, 0xFF
    out     0x0A, al
    mov     al, 0x7F
    out     0x02, al
    mov     dx, 0x0188
    mov     ax, 0x3027
    call    mk_oput
    call    mk_irrs
    test    al, 0x10
    jz      1f
    inc     dword ptr [ir_pre]
1:  mov     dx, 0x0188
    mov     ax, 0xFF24
    call    mk_oput
    mov     ax, 0x0325
    call    mk_oput
    mov     ax, 0x1527
    call    mk_oput
    call    artic_read
    mov     dword ptr [k16_tb], eax
2:  call    mk_irrs
    test    al, 0x10
    jnz     3f
    mov     eax, dword ptr [k16_tb]
    call    artic_since
    cmp     eax, T_10MS
    jb      2b
    inc     dword ptr [ir_to]
    jmp     7f
3:  mov     word ptr [ir_tn], 0
    mov     byte ptr [ir_rem], 1
    call    mk_owait
    mov     dx, 0x0188
    mov     al, 0x27
    out     dx, al
    call    mk_owait
    mov     al, 0xEF
    out     0x0A, al
    mov     dx, 0x018A
    mov     al, 0x30
    out     dx, al                      /* the withdraw: the flags reset */
    call    word ptr [ir_fn]            /* K nops; sti; nop; nop; cli */
    mov     eax, IR_SETTLE
    call    ir_wait
    cli
    inc     dword ptr [ir_ev]
7:  mov     al, 0xFF
    out     0x0A, al
    mov     dx, 0x0188
    mov     ax, 0x3027
    call    mk_oput
    call    mk_irrs
    test    al, 0x10
    jz      8f
    inc     dword ptr [ir_left]
8:  cmp     word ptr [ir_tn], 1
    jbe     9f
    inc     dword ptr [ir_multi]
9:  ret

/* k16_lfam: BX = descriptor, SI = sample pair (port, mask) or 0 -> ir_family */
k16_lfam:
    test    si, si
    jz      1f
    mov     ax, word ptr [si]
    mov     word ptr [k16_sport], ax
    mov     al, byte ptr [si+2]
    mov     byte ptr [k16_smask], al
1:  jmp     ir_family

/* the frame: /LATEW's (k16_irs, bank 0 checked), ir_ks swapped back on every exit */
k16_lbegin:                             /* SI = name, BX = exit -> CF = bank 0 not ready (SKIP printed) */
    mov     eax, WD_20S
    call    sec_begin
    add     word ptr [wd_sp], 2         /* the unwind point is this routine's caller's frame */
    mov     byte ptr [k16_aw], 0
    mov     byte ptr [k16_ow], 0
    mov     byte ptr [k16_bank], 0
    mov     byte ptr [k16_abt], 0
    mov     byte ptr [k16_cmd], 0xEC
    call    k16_irs
    mov     byte ptr [ir_idew], 1
    cli
    call    ir_ide_sel
    pushf
    call    ir_ide_restore
    popf
    sti
    jnc     1f
    mov     si, offset ir_s_ide
    call    skip_line
    stc
1:  ret

k16_irx:
    cmp     byte ptr [k16_sw], 0
    je      1f
    call    k16_kswap
1:  jmp     ir_exit

sec_latek:
    mov     si, offset nm_latek
    mov     bx, offset k16_irx
    call    k16_lbegin
    jc      k16_irx
    call    k16_kswap
    mov     bx, offset k16_flk
    xor     si, si
    call    k16_lfam
    jmp     k16_irx

sec_latei:
    mov     si, offset nm_latei
    mov     bx, offset k16_irx
    call    k16_lbegin
    jc      k16_irx
    call    k16_kswap
    mov     bx, offset k16_fli
    mov     si, offset k16_smp
    call    k16_lfam
    mov     bx, offset k16_fli + IRF_SZ
    mov     si, offset k16_smp + 4
    call    k16_lfam
    mov     bx, offset k16_fli + 2*IRF_SZ
    mov     si, offset k16_smp + 8
    call    k16_lfam
    jmp     k16_irx

sec_latea:
    mov     si, offset nm_latea
    mov     bx, offset k16_aexit
    call    k16_lbegin
    jc      k16_aexit
    mov     si, offset k16_m_sel
    mov     ax, 0x0432
    call    row_mark
    /* the detect: IF = 0, IR9 masked, no output until bank 0 and the slave IMR are back */
    mov     byte ptr [k16_det], 0
    mov     word ptr [k16_sig], 0
    mov     byte ptr [k16_st1], 0xFF
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x02
    out     0x0A, al
    mov     dx, 0x0432
    mov     al, 0x01
    out     dx, al
    call    ir_settle
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [k16_64c1], al
    mov     byte ptr [k16_aw], 1
    mov     al, 0xA0
    out     dx, al
    call    ir_settle
    mov     dx, 0x074C
    mov     cx, 64
1:  in      al, dx
    cmp     al, 0xFF
    je      2f
    test    al, 0x80
    jz      3f
2:  loop    1b
    jmp     7f
3:  mov     byte ptr [k16_det], 1
    mov     dx, 0x064E
    mov     al, 0x08                    /* DEVICE RESET */
    out     dx, al
    call    ir_settle
    mov     eax, T_1S
    call    dl_start
4:  mov     dx, 0x074C
    in      al, dx
    test    al, 0x80
    jz      5f
    call    dl_check
    jnc     4b
5:  mov     dx, 0x064E
    in      al, dx                      /* the status read: INTRQ cleared */
    mov     byte ptr [k16_st1], al
    mov     dx, 0x0648
    in      al, dx
    mov     ah, al
    mov     dx, 0x064A
    in      al, dx
    mov     word ptr [k16_sig], ax
7:  mov     dx, 0x0432
    mov     al, byte ptr [ir_bank]
    out     dx, al
    call    ir_settle
    mov     al, 0x0A
    out     0x08, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    sti
    mov     si, offset k_I
    call    info_start
    PS      "det="
    mov     al, byte ptr [k16_det]
    call    out_x2
    PS      " st="
    mov     al, byte ptr [k16_st1]
    call    out_x2
    PS      " sig="
    mov     ax, word ptr [k16_sig]
    call    out_x4
    call    out_nl
    cmp     byte ptr [k16_det], 0
    jne     8f
    mov     si, offset k16_s_ata
    call    skip_line
    jmp     k16_aexit
8:  cmp     word ptr [k16_sig], 0x14EB
    je      6f
    mov     si, offset k16_s_sig
    call    skip_line
    jmp     k16_aexit
6:  cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x02
    out     0x0A, al
    mov     dx, 0x0432
    mov     al, 0x01
    out     dx, al
    call    ir_settle
    mov     dx, 0x064C
    mov     al, 0xA0
    out     dx, al
    call    ir_settle
    call    k16_aprobe
    mov     dx, 0x0432
    mov     al, byte ptr [ir_bank]
    out     dx, al
    call    ir_settle
    mov     al, 0x0A
    out     0x08, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    sti
    call    k16_aline
    cmp     byte ptr [k16_cmd], 0
    jne     61f
    mov     si, offset k16_s_slow
    call    skip_line
    jmp     k16_aexit
61: mov     byte ptr [k16_bank], 1
    mov     byte ptr [k16_abt], 0
    mov     bx, offset k16_fla
    xor     si, si
    call    k16_afam
    jc      62f
    call    k16_kswap
    mov     bx, offset k16_fla + IRF_SZ
    mov     si, offset k16_smp
    call    k16_afam
    jc      62f
    mov     bx, offset k16_fla + 2*IRF_SZ
    mov     si, offset k16_smp + 4
    call    k16_afam
    jnc     k16_aexit
62: mov     si, offset k16_s_tmo
    call    skip_line
k16_aexit:
    call    sec_disarm
    cmp     byte ptr [k16_aw], 0
    je      1f
    cli
    mov     dx, 0x0432                  /* bank 0 before the output */
    mov     al, byte ptr [ir_bank]
    out     dx, al
    call    ir_settle
    sti
    mov     si, offset k16_m_end
    mov     ax, 0x0432
    call    row_mark
    cli
    mov     dx, 0x0432
    mov     al, 0x01
    out     dx, al
    call    ir_settle
    call    k16_aend
    mov     dx, 0x064C
    mov     al, byte ptr [k16_64c1]
    out     dx, al
    call    ir_settle
    in      al, dx
    mov     ah, al
    mov     al, byte ptr [k16_64c1]
    mov     byte ptr [k16_aw], 0
    push    ax
    mov     dx, 0x0432
    mov     al, byte ptr [ir_bank]
    out     dx, al
    call    ir_settle
    pop     ax
    sti
    mov     si, offset k16_n64c1
    call    mk_rs8
1:  jmp     k16_irx

sec_lateo:
    mov     si, offset nm_lateo
    mov     bx, offset k16_oexit
    call    k16_lbegin
    jc      k16_oexit
    mov     byte ptr [ir_idew], 0       /* the IDE is not used here */
    call    mk_drv60
    jnc     1f
    mov     si, offset k16_s_drv
    call    skip_line
    jmp     k16_oexit
1:  cli
    mov     dx, 0xA460
    in      al, dx
    mov     byte ptr [k16_a460], al
    mov     byte ptr [k16_ow], 1
    or      al, 0x01
    out     dx, al
    mov     dx, 0x0188
    mov     ax, 0x3027
    call    mk_oput
    mov     ax, 0x0129
    call    mk_oput
    mov     dx, 0x018C
    mov     ax, 0x8010
    call    mk_oput
    mov     ax, 0x1C10
    call    mk_oput
    sti
    mov     bx, offset k16_flo
    xor     si, si
    call    k16_lfam
k16_oexit:
    call    sec_disarm
    cmp     byte ptr [k16_ow], 0
    je      1f
    cli
    mov     dx, 0x0188
    mov     ax, 0x3027
    call    mk_oput
    mov     dx, 0x018C
    mov     ax, 0x8010
    call    mk_oput
    mov     ax, 0x1C10
    call    mk_oput
    mov     dx, 0x0188
    mov     ax, 0x1F29
    call    mk_oput
    mov     dx, 0xA460
    mov     al, byte ptr [k16_a460]
    out     dx, al
    mov     byte ptr [k16_ow], 0
    sti
    mov     si, offset k16_nopn
    mov     eax, 0x30
    call    rs_default
    mov     dx, 0xA460
    mov     al, byte ptr [k16_a460]
    mov     si, offset k16_na460
    call    rs_port8
1:  jmp     k16_irx

    VARS
    .p2align 2
k16_t:      .long 0
k16_tb:     .long 0
k16_ta:     .long 0
k16_ares:   .space 18
k16_d:      .long 0
k16_v09:    .long 0
k16_ke:     .space 32
k16_kn:     .word 0
k16_sport:  .word 0
k16_sig:    .word 0
k16_kb:     .space 40
k16_kss:    .space 40
k16_smask:  .byte 0
k16_bank:   .byte 0
k16_det:    .byte 0
k16_st1:    .byte 0
k16_cmd:    .byte 0
k16_abt:    .byte 0
k16_sw:     .byte 0
k16_aw:     .byte 0
k16_ow:     .byte 0
k16_64c1:   .byte 0
k16_a460:   .byte 0
k16_mv:     .byte 0
k16_mw:     .byte 0
k16_pc:     .byte 0
k16_tmo:    .byte 0
k16_ra:     .byte 0
k16_rp:     .byte 0
k16_rb:     .byte 0
k16_rc:     .byte 0
k16_kw:     .byte 0
k16_kv:     .byte 0
k16_kcnt:   .byte 0
k16_kst:    .byte 0
k16_kst0:   .byte 0
k16_con:    .byte 0
k16_ccur:   .byte 0
    ENDVARS
