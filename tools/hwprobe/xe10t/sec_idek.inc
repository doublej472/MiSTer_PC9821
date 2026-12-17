/* sec_idek.inc - /IDEK (XE10N): ATA behaviour of the boot CF: the master of the 0x0432 bank
 * that answers IDENTIFY DEVICE as an ATA device (bank 1 first, as XE10T /IDE scans), selected for
 * the section; the as-found bank is put back around every DOS write and at the end, also after
 * a watchdog abort. Plan items K8.1-K8.5 and C5.
 *
 * THE DISK HOLDS DOS AND THE KIT. Reads go anywhere. Writes go only to the last 64 sectors of
 * the device and only when, at run time, that region starts past the end of every partition
 * in the PC-98 partition table (sector 1; end cylinder + 1 times the current heads x sectors
 * of IDENTIFY words 55/56) AND past NK_FLOOR (64 MiB: the XAUTO kit image is 40 MiB,
 * tools/hwprobe/xe10auto/mkauto.py); the region is read first and the same bytes are written
 * back. Commands that change the device's settings (INITIALIZE DEVICE PARAMETERS 0x91, SET
 * MULTIPLE 0xC6, EXECUTE DEVICE DIAGNOSTIC 0x90, a command written over another) run with the
 * capture held in memory (no DOS write reaches the disk) and are followed by the as-found
 * geometry and multiple count written back and checked by IDENTIFY (RESTORE lines), also on
 * the watchdog path. IRQ9 is masked (slave IMR bit 1) and its IRR bit polled; the as-found
 * IMR is put back only after a status read has withdrawn INTRQ. The device control register
 * (0x074C write: nIEN, SRST) is never written: IRQ9's vector reads 0000:0000 as found
 * (docs/probes/IDE.TXT BEGIN:IRQ), so the IRQ fields see INTRQ only as the BIOS leaves nIEN.
 *
 *   ID           IDENTIFY DEVICE: the bank found (bank=) and the words the rows depend on
 *   WREGION      the partition ends, the capacity, the write region and its verdict
 * K8.1:
 *   BSYn_PPP     READ SECTORS n (1, 8) at the middle LBA, the status port PPP (064E, 074C) and
 *                IRR bit 1 logged at every change with its ARTIC time ("ISS@t": I = IRR)
 * The irq/irqs fields are sampled, not timed: IRR is read before each status read and never
 * during a block's transfer, so irq= is the first sample that saw the rise (after the block,
 * when INTRQ rose during it); a 0x064E status read clears INTRQ, so on a 0x064E-polled row a
 * rise between the IRR sample and the deciding status read is never seen (most FLUSH/ND_*
 * trials print none); on 0x074C nothing acknowledges INTRQ between blocks, so irqs counts at
 * most one rise per command. The T rows' irq column is min/median/max with "none" sorted in.
 * INTRQ timing questions are /IDEKI's (sec_idekirq.inc).
 *   C2B_cc/C2D_cc  READ SECTORS spt (CHS: the last head, sector 1, count = sectors per track,
 *                so a taken 0x91 sets the as-found geometry) with a second command cc (20, EC,
 *                91) written at the first status poll / at the first DRQ; b0w0/b0ck = word 0
 *                and CRC-16 of the first block kept (EEEE / the CRC of EE bytes: none landed),
 *                against the `I IDEK C2REF` line: the IDENTIFY page (idck, idw0) and that
 *                READ's first sector read alone (sck, sw0)
 * K8.2:
 *   DIAG         EXECUTE DEVICE DIAGNOSTIC, the alternate status and IRR logged for 50 ms with
 *                no status read, then the error register (the diagnostic code) and signature
 *   UNIT1        device 1 selected (none on the bank): the task file, IDENTIFY DEVICE to it
 *   ABT_cc       commands the device need not support: E4 (READ BUFFER), B0 (SMART, no key),
 *                00 (NOP): status, error, the words a DRQ offered
 *   F8SN         READ NATIVE MAX ADDRESS with the LBA registers preloaded 5A/A5/3C
 *   REF          (an I line) the reference sector: the first of LBA 1000, 136-263 that is not
 *                one byte value throughout, its words 0, 1, 255 and CRC-16 (ok=0: none was)
 * K8.4 (T rows, 8 trials): READ SECTORS 1 at LBA 0, 1000, 20000 and the last; at the reference
 *   sector the data read by `rep insw`, by 256 `in ax,dx` and by 512 `in al,dx` (CRC-16 and
 *   words 0, 1, 255 against the `rep insw` read, and the status after); READ MULTIPLE of 1, 8,
 *   63 and 128 sectors at the largest accepted count
 * K8.5: SET MULTIPLE 1 2 3 4 8 16 32 64 128 255 (status, error, word 59 after); READ MULTIPLE
 *   of 16 sectors at each accepted count of 1 2 4 8 16: blocks, words, IRQ9 rises
 * K8.3: WRITE SECTORS 1/8/63 and WRITE MULTIPLE 8 into the write region (command -> DRQ,
 *   the block fill, last word -> not busy), FLUSH CACHE, and 16 trials of IDENTIFY, SET
 *   FEATURES AA (only when word 82/85 bit 6 say look-ahead is supported and on), INITIALIZE
 *   DEVICE PARAMETERS and SET MULTIPLE with the as-found values, CHECK POWER MODE, IDLE
 *   IMMEDIATE, READ VERIFY 8: command -> not busy, command -> IRQ9 rise
 * C5: INITIALIZE DEVICE PARAMETERS (8,17) (4,17) (16,63) (15,63): IDENTIFY words 1 3 6 53-58,
 *   the reference sector read by CHS in that geometry against its LBA read (CRC-16, words 0,
 *   1, 255)
 * ck/ck_ref are CRC-16s (nk_sum). WVERIFY reads back the write region, which holds the bytes
 * read there first, so its check is only as strong as that content.
 */
tc_idek:    .asciz "0x0A(IMR bit1,restored) 0x08(OCW3 0A,left 0B) 0x642-0x64E(task file: EC 20 C4 40 90 91 C6 E4 B0 00 F8 E5 E1 E7 EF(AA) to device 0, EC to device 1; 30 C5 only into the last 64 sectors past every partition and 64 MiB, the bytes read there first) 0x64C(restored)"
nm_idek:    .asciz "IDEK"

    .equ NK_FLOOR, 131072
    .equ NK_WN, 64
    .equ NK_BMAX, 16

/* ======================================================================== the engine */
/* nk_cmd: one ATA command from nk_tf (features, count, sector, cyl lo, cyl hi, device,
 * command). [nk_dir] 0 none / 1 in / 2 out, [nk_nsec] sectors, [nk_bs] per DRQ block,
 * [nk_sp] the status port polled, [nk_shape] 0 rep insw / 1 in ax x256 / 2 in al x512,
 * [nk_dseg] the data's segment, [nk_dl] the deadline, [nk_log] the transition log and IRR,
 * [nk_c2]/[nk_c2at] a second command at the first poll (1) or the first DRQ (2), [nk_noack]
 * no final 0x064E read. Results: [nk_st] [nk_err] [nk_blk] [nk_words] [nk_tdrq0] [nk_txf]
 * [nk_tlast] [nk_tend] [nk_tirq] [nk_irqr] [nk_to] [nk_c2st], nk_bd/nk_bx per block. */
nk_cmd:
    pushad
    push    es
    pushf
    xor     eax, eax
    mov     dword ptr [nk_tdrq0], eax
    mov     dword ptr [nk_txf], eax
    mov     dword ptr [nk_tlast], eax
    mov     dword ptr [nk_tprev], eax
    mov     dword ptr [nk_words], eax
    mov     word ptr [nk_blk], ax
    mov     word ptr [nk_irqr], ax
    mov     word ptr [nk_extra], ax
    mov     byte ptr [nk_to], al
    mov     byte ptr [nk_c2done], al
    mov     byte ptr [nk_c2st], 0xFF
    dec     eax
    mov     dword ptr [nk_tend], eax
    mov     dword ptr [nk_tirq], eax
    call    nx_lreset
    cli
    mov     bx, 0x0080
    mov     eax, T_1S
    call    ata_wait
    jnc     1f
    mov     byte ptr [nk_to], 2
    jmp     nk_fail
1:  mov     dx, 0x064C
    mov     al, byte ptr [nk_tf+5]
    out     dx, al
    call    io_settle
    mov     si, offset nk_tf
    mov     dx, 0x0642
    mov     cx, 5
2:  lodsb
    out     dx, al
    add     dx, 2
    loop    2b
    call    io_settle
    call    nx_sirr
    and     al, 0x02
    mov     byte ptr [nk_irrp], al
    mov     ax, word ptr [nk_nsec]
    mov     word ptr [nk_rem], ax
    mov     es, word ptr [nk_dseg]
    call    nx_t0set
    mov     dx, 0x064E
    mov     al, byte ptr [nk_tf+6]
    out     dx, al
    out     0x5F, al                    /* 600 ns (IDE.TXT WAIT5F) before the first status */
    mov     eax, dword ptr [nk_dl]
    call    dl_start
    xor     bp, bp
nk_lp:
    cmp     byte ptr [nk_log], 0
    je      1f
    call    nx_sirr
    and     al, 0x02
    mov     ah, byte ptr [nk_irrp]
    mov     byte ptr [nk_irrp], al
    mov     bh, al
    not     ah
    and     ah, al
    jz      1f
    inc     word ptr [nk_irqr]
    cmp     dword ptr [nk_tirq], 0xFFFFFFFF
    jne     1f
    call    nx_now
    mov     dword ptr [nk_tirq], eax
1:  mov     dx, word ptr [nk_sp]
    in      al, dx
    mov     bl, al
    cmp     byte ptr [nk_log], 0
    je      2f
    mov     al, bh
    shr     al, 1
    mov     ah, al
    mov     al, bl
    call    nx_ladd
2:  cmp     byte ptr [nk_c2at], 1
    jne     3f
    cmp     byte ptr [nk_c2done], 0
    jne     3f
    call    nk_inject
    jmp     nk_chk
3:  test    bl, 0x80
    jnz     nk_chk
    test    bl, 0x08
    jz      nk_nodrq
    cmp     byte ptr [nk_c2at], 2
    jne     4f
    cmp     byte ptr [nk_c2done], 0
    jne     4f
    call    nk_inject
    jmp     nk_chk
4:  call    nk_block
    cmp     word ptr [nk_extra], 8
    jae     nk_tmo
    jmp     nk_chk
nk_nodrq:
    test    bl, 0x01
    jnz     nk_done
    cmp     byte ptr [nk_dir], 0
    je      nk_done
    cmp     word ptr [nk_rem], 0
    je      nk_done
nk_chk:
    inc     bp
    test    bp, 63
    jnz     nk_lp
    call    dl_check
    jnc     nk_lp
nk_tmo:
    mov     byte ptr [nk_to], 1
nk_fail:
    call    ata_drain
nk_done:
    call    nx_now
    cmp     byte ptr [nk_to], 0
    jne     1f
    mov     dword ptr [nk_tend], eax
1:  mov     dx, 0x0642
    in      al, dx
    mov     byte ptr [nk_err], al
    mov     dx, 0x074C
    in      al, dx
    cmp     byte ptr [nk_noack], 0
    jne     2f
    mov     dx, 0x064E
    in      al, dx
2:  mov     byte ptr [nk_st], al
    popf
    pop     es
    popad
    ret

/* nk_inject: the second command now; [nk_c2st] = the status it was written over. */
nk_inject:
    mov     byte ptr [nk_c2st], bl
    mov     byte ptr [nk_c2done], 1
    mov     dx, 0x064E
    mov     al, byte ptr [nk_c2]
    out     dx, al
    ret

/* nk_block: one DRQ block (min(bs, remaining) sectors; one sector when nothing was expected). */
nk_block:
    call    nx_now
    mov     dword ptr [nk_tb], eax
    mov     cx, word ptr [nk_rem]
    test    cx, cx
    jnz     1f
    inc     word ptr [nk_extra]
    mov     cx, 1
    jmp     2f
1:  cmp     cx, word ptr [nk_bs]
    jbe     2f
    mov     cx, word ptr [nk_bs]
2:  mov     word ptr [nk_n], cx
    mov     dx, 0x0640
    cmp     byte ptr [nk_dir], 2
    jne     3f
    shl     cx, 8
    push    ds
    push    es
    pop     ds
    xor     si, si
    rep     outsw
    pop     ds
    jmp     6f
3:  xor     di, di
    cmp     byte ptr [nk_shape], 1
    je      4f
    ja      5f
    shl     cx, 8
    rep     insw
    jmp     6f
4:  shl     cx, 8
41: in      ax, dx
    stosw
    loop    41b
    jmp     6f
5:  shl     cx, 9
51: in      al, dx
    stosb
    loop    51b
6:  call    nx_now
    mov     ebx, eax
    sub     eax, dword ptr [nk_tb]
    mov     ecx, dword ptr [nk_tb]
    sub     ecx, dword ptr [nk_tprev]
    mov     dword ptr [nk_tprev], ebx
    mov     dword ptr [nk_tlast], ebx
    add     dword ptr [nk_txf], eax
    movzx   edi, word ptr [nk_blk]
    test    di, di
    jnz     7f
    mov     dword ptr [nk_tdrq0], ecx
7:  cmp     di, NK_BMAX
    jae     8f
    mov     dword ptr [nk_bd + edi*4], ecx
    mov     dword ptr [nk_bx + edi*4], eax
8:  inc     word ptr [nk_blk]
    movzx   eax, word ptr [nk_n]
    shl     eax, 8
    add     dword ptr [nk_words], eax
    mov     ax, word ptr [nk_n]
    cmp     word ptr [nk_rem], 0
    je      9f
    sub     word ptr [nk_rem], ax
9:  shl     ax, 5
    mov     bx, es
    add     bx, ax
    mov     es, bx
    ret

/* nk_lba: EAX = LBA, CX = count, DL = command -> nk_tf (LBA addressing, device 0). */
nk_lba:
    mov     byte ptr [nk_tf], 0
    mov     byte ptr [nk_tf+1], cl
    mov     byte ptr [nk_tf+2], al
    mov     byte ptr [nk_tf+3], ah
    push    eax
    shr     eax, 16
    mov     byte ptr [nk_tf+4], al
    and     ah, 0x0F
    or      ah, 0xE0
    mov     byte ptr [nk_tf+5], ah
    pop     eax
    mov     byte ptr [nk_tf+6], dl
    mov     word ptr [nk_nsec], cx
    ret

/* nk_nd: DL = command, CL = count, CH = device: a non-data command. */
nk_nd:
    mov     dword ptr [nk_tf], 0
    mov     byte ptr [nk_tf+1], cl
    mov     byte ptr [nk_tf+5], ch
    mov     byte ptr [nk_tf+6], dl
    mov     byte ptr [nk_dir], 0
    mov     word ptr [nk_nsec], 0
    ret

/* nk_defaults: in, 1 sector per block, 0x064E, rep insw, the buffer, 2 s, no log, no
 * second command. Registers preserved. */
nk_defaults:
    mov     byte ptr [nk_dir], 1
    mov     word ptr [nk_bs], 1
    mov     word ptr [nk_sp], 0x064E
    mov     byte ptr [nk_shape], 0
    push    ax
    mov     ax, word ptr [buf_seg]
    mov     word ptr [nk_dseg], ax
    pop     ax
    mov     dword ptr [nk_dl], 2 * T_1S
    mov     byte ptr [nk_log], 0
    mov     byte ptr [nk_c2at], 0
    mov     byte ptr [nk_noack], 0
    ret

/* nk_findbank: [nk_bank] = the 0x0432 bank whose master answers IDENTIFY DEVICE as an ATA device,
 * bank 1 first, then bank 0 (the Xe10's CF card answers on bank 00:
 * docs/probes/XAUTO2-XE10-IDEKI.TXT `X IDEKI ID bank=00`); the ID row prints the bank found.
 * The as-found bank is back before it returns, under cli throughout. CF = none found. */
nk_findbank:
    pushf
    cli
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [nk_bsav], al
    mov     byte ptr [nk_bank], 1
1:  mov     al, byte ptr [nk_bank]
    call    bank_set
    mov     al, 0xA0
    call    ata_select
    mov     byte ptr [id_ata], 0
    call    ide_identify
    cli
    cmp     byte ptr [id_ata], 0
    jne     2f
    cmp     byte ptr [nk_bank], 0
    je      3f
    mov     byte ptr [nk_bank], 0
    jmp     1b
2:  mov     al, byte ptr [nk_bsav]
    call    bank_set
    popf
    clc
    ret
3:  mov     al, byte ptr [nk_bsav]
    call    bank_set
    popf
    stc
    ret

/* nk_bankoff / nk_bankon: the as-found 0x0432 bank around a DOS write (the BIOS disk driver
 * must find the bank DOS left), the disk's bank again after it; nothing when not selected. */
nk_bankoff:
    cmp     byte ptr [nk_bsel], 0
    je      1f
    push    ax
    mov     al, byte ptr [st_bank]
    call    bank_set
    pop     ax
1:  ret
nk_bankon:
    cmp     byte ptr [nk_bsel], 0
    je      1f
    push    ax
    mov     al, byte ptr [nk_bank]
    call    bank_set
    pop     ax
1:  ret

/* nk_ident: IDENTIFY DEVICE (device byte AL) into SECBUF. CF = failed (ERR, timeout, none). */
nk_ident:
    call    nk_defaults
    mov     cl, 1
    mov     ch, al
    mov     dl, 0xEC
    call    nk_nd
    mov     byte ptr [nk_dir], 1
    mov     word ptr [nk_nsec], 1
    mov     ax, cs
    add     ax, SECBUF >> 4
    mov     word ptr [nk_dseg], ax
    call    nk_cmd
    cmp     byte ptr [nk_to], 0
    jne     1f
    test    byte ptr [nk_st], 0x01
    jnz     1f
    cmp     word ptr [nk_blk], 0
    je      1f
    clc
    ret
1:  stc
    ret

/* nk_sum: AX = the CRC-16 (lib.inc crc16_step_bl, from 0xFFFF) of CX sectors from segment BX,
 * in byte order: a wrong sector, a byte swap or a shifted read changes it. */
nk_sum:
    push    bx
    push    cx
    push    dx
    push    si
    push    es
    mov     ax, 0xFFFF
1:  mov     es, bx
    xor     si, si
    mov     dx, 512
2:  push    bx
    mov     bl, byte ptr es:[si]
    call    crc16_step_bl
    pop     bx
    inc     si
    dec     dx
    jnz     2b
    add     bx, 0x20
    loop    1b
    pop     es
    pop     si
    pop     dx
    pop     cx
    pop     bx
    ret

/* nk_findref: [nk_ref] = the reference sector of the SHAPE and GEOM rows: the first of LBA
 * 1000, then LBA 136-263, whose 512 bytes are not all one value (a blank sector reads the same
 * through a wrong sector, a byte order or a shift); LBA 1000 with ok=0 when none is. Prints
 * `I IDEK ref lba= ok= w0= w1= w255= ck=` from a read of it. */
nk_findref:
    mov     dword ptr [nk_ref], 1000
    mov     byte ptr [nk_refok], 0
    mov     eax, 1000
1:  mov     dword ptr [nk_lbav], eax
    mov     byte ptr [nk_shv], 0
    call    nk_s_rd
    call    nk_cmd
    cmp     byte ptr [nk_to], 0
    jne     3f
    test    byte ptr [nk_st], 0x01
    jnz     3f
    push    es
    mov     es, word ptr [buf_seg]
    mov     al, byte ptr es:[0]
    xor     di, di
    mov     cx, 512
    cld
    repe    scasb
    pop     es
    jne     4f
3:  mov     eax, dword ptr [nk_lbav]
    cmp     eax, 1000
    jne     31f
    mov     eax, 135
31: inc     eax
    cmp     eax, 264
    jb      1b
    jmp     5f
4:  mov     eax, dword ptr [nk_lbav]
    mov     dword ptr [nk_ref], eax
    mov     byte ptr [nk_refok], 1
5:  mov     eax, dword ptr [nk_ref]
    mov     dword ptr [nk_lbav], eax
    mov     byte ptr [nk_shv], 0
    call    nk_s_rd
    call    nk_cmd
    mov     si, offset k_I
    call    info_start
    PS      "IDEK ref lba="
    mov     eax, dword ptr [nk_ref]
    call    out_d
    PS      " ok="
    movzx   eax, byte ptr [nk_refok]
    call    out_d
    call    nk_w3
    mov     bx, word ptr [buf_seg]
    mov     cx, 1
    call    nk_sum
    mov     si, offset nk_k_ck1
    call    nx_kx4
    jmp     out_nl

/* nk_w3: " w0= w1= w255=" of the sector at buf_seg. */
nk_w3:
    push    es
    mov     es, word ptr [buf_seg]
    mov     si, offset nk_k_w0
    mov     ax, word ptr es:[0]
    call    nx_kx4
    mov     si, offset nk_k_w1
    mov     ax, word ptr es:[2]
    call    nx_kx4
    mov     si, offset nk_k_w255
    mov     ax, word ptr es:[510]
    call    nx_kx4
    pop     es
    ret

/* nk_pr: " st= err= blk= words= drq0= xfer= post= end= irq= irqs= [to=]" */
nk_pr:
    push    eax
    push    si
    mov     si, offset kk_st
    mov     al, byte ptr [nk_st]
    call    nx_kx2
    mov     si, offset kk_err
    mov     al, byte ptr [nk_err]
    call    nx_kx2
    movzx   eax, word ptr [nk_blk]
    mov     si, offset nk_k_blk
    call    out_kd
    mov     eax, dword ptr [nk_words]
    mov     si, offset nk_k_words
    call    out_kd
    mov     eax, dword ptr [nk_tdrq0]
    mov     si, offset nk_k_drq0
    call    out_kd
    mov     eax, dword ptr [nk_txf]
    mov     si, offset nk_k_xf
    call    out_kd
    PS      " post="
    call    nk_post
    call    nx_pt
    PS      " end="
    mov     eax, dword ptr [nk_tend]
    call    nx_pt
    PS      " irq="
    mov     eax, dword ptr [nk_tirq]
    call    nx_pt
    movzx   eax, word ptr [nk_irqr]
    mov     si, offset nk_k_irqs
    call    out_kd
    cmp     byte ptr [nk_to], 0
    je      1f
    movzx   eax, byte ptr [nk_to]
    mov     si, offset k_to
    call    out_kd
1:  pop     si
    pop     eax
    ret

/* nk_post: EAX = ticks from the last block's end to not busy (0xFFFFFFFF when unknown). */
nk_post:
    mov     eax, dword ptr [nk_tend]
    cmp     eax, 0xFFFFFFFF
    je      1f
    cmp     word ptr [nk_blk], 0
    je      1f
    sub     eax, dword ptr [nk_tlast]
    ret
1:  mov     eax, 0xFFFFFFFF
    ret

/* nk_row: SI = tag: `X IDEK <tag>` */
nk_row:
    push    si
    mov     si, offset k_X
    call    row_start
    pop     si
    jmp     out_s

/* nk_mark: SI = tag: a ROW line written to the disk now (only while the device is as found). */
nk_mark:
    cmp     byte ptr [nk_dirty], 0
    jne     nk_hmark
    push    ax
    push    dx
    mov     dx, 0x064E
    in      al, dx
    call    irq9_restore
    mov     byte ptr [fl_hold], 0
    call    nk_bankoff
    mov     ax, 0x064E
    call    row_mark
    call    nk_bankon
    mov     byte ptr [fl_hold], 1
    call    irq9_mask
    pop     dx
    pop     ax
    ret
nk_hmark:
    push    ax
    mov     ax, 0x064E
    call    row_mark
    pop     ax
    ret

/* nk_fix: the as-found geometry and multiple count written back and checked (RESTORE). */
nk_fix:
    cmp     byte ptr [nk_dirty], 0
    jne     1f
    ret
1:  pushad
    call    ata_drain
    call    nk_defaults
    cmp     byte ptr [nk_geov], 0
    je      2f
    mov     cl, byte ptr [nk_w56]
    mov     ch, byte ptr [nk_w55]
    dec     ch
    and     ch, 0x0F
    or      ch, 0xA0
    mov     dl, 0x91
    call    nk_nd
    call    nk_cmd
2:  call    nk_defaults
    mov     cl, byte ptr [nk_w59]
    test    byte ptr [nk_w59+1], 0x01
    jnz     3f
    xor     cl, cl
3:  mov     ch, 0xA0
    mov     dl, 0xC6
    call    nk_nd
    call    nk_cmd
    mov     al, 0xA0
    call    nk_ident
    mov     bl, 0
    jc      4f
    mov     bl, 3
4:  movzx   eax, byte ptr [nk_w55]
    shl     eax, 8
    mov     al, byte ptr [nk_w56]
    mov     dh, byte ptr [SECBUF + 55*2]
    mov     dl, byte ptr [SECBUF + 56*2]
    movzx   edx, dx
    mov     cx, 0x0004
    mov     si, offset nk_n_geo
    push    bx
    call    rs_line
    pop     bx
    movzx   eax, word ptr [nk_w59]
    movzx   edx, word ptr [SECBUF + 59*2]
    and     eax, 0x01FF
    and     edx, 0x01FF
    mov     si, offset nk_n_mul
    call    rs_line
    mov     byte ptr [nk_dirty], 0
    popad
    ret

/* nk_ttrials: CX trials of the command in nk_tf (nk_* set by the caller, re-applied by BX =
 * a setup routine before each), T row SI with drq0/xfer/post/end, or with irq when [nk_log]. */
nk_ttrials:
    push    si
    call    tr_reset
    mov     word ptr [tr_names], offset nk_tn_lat
1:  push    cx
    push    bx
    call    bx
    call    nk_cmd
    pop     bx
    push    bx
    mov     eax, dword ptr [nk_tdrq0]
    cmp     byte ptr [nk_log], 0
    je      2f
    mov     word ptr [tr_names], offset nk_tn_nd
    mov     eax, dword ptr [nk_tirq]
2:  xor     bx, bx
    call    tr_put
    inc     bx
    mov     eax, dword ptr [nk_txf]
    call    tr_put
    inc     bx
    call    nk_post
    call    tr_put
    inc     bx
    mov     eax, dword ptr [nk_tend]
    call    tr_put
    call    tr_next
    pop     bx
    pop     cx
    loop    1b
    pop     si
    mov     cx, 4
    jmp     tr_print

/* ---- the trial setups (nk_ttrials BX) ---- */
nk_s_rd:
    call    nk_defaults
    mov     al, byte ptr [nk_shv]
    mov     byte ptr [nk_shape], al
    mov     eax, dword ptr [nk_lbav]
    mov     cx, 1
    mov     dl, 0x20
    jmp     nk_lba
nk_s_rm:
    call    nk_defaults
    mov     ax, word ptr [nk_mv]
    mov     word ptr [nk_bs], ax
    mov     eax, 1000
    mov     cx, word ptr [nk_cnt]
    mov     dl, 0xC4
    jmp     nk_lba
nk_s_wr:
    call    nk_defaults
    mov     byte ptr [nk_dir], 2
    mov     dword ptr [nk_dl], 5 * T_1S
    mov     ax, word ptr [nk_mv]
    mov     word ptr [nk_bs], ax
    mov     ax, word ptr [buf_seg]
    add     ax, 0x1000
    mov     word ptr [nk_dseg], ax
    mov     eax, dword ptr [nk_wlba]
    mov     cx, word ptr [nk_cnt]
    mov     dl, byte ptr [nk_wcmd]
    jmp     nk_lba
nk_s_nd:
    call    nk_defaults
    mov     byte ptr [nk_log], 1
    mov     dl, byte ptr [nk_ndv]
    mov     cl, byte ptr [nk_ndv+1]
    mov     ch, byte ptr [nk_ndv+2]
    call    nk_nd
    mov     al, byte ptr [nk_ndv+3]
    mov     byte ptr [nk_tf], al
    cmp     dl, 0xEC
    jne     1f
    mov     byte ptr [nk_dir], 1
    mov     word ptr [nk_nsec], 1
1:  cmp     dl, 0x40
    jne     2f
    mov     eax, dword ptr [nk_midv]
    mov     cx, 8
    call    nk_lba
    mov     byte ptr [nk_dir], 0
    mov     word ptr [nk_nsec], 0
2:  ret

/* ======================================================================== /IDEK */
sec_idek:
    mov     si, offset nm_idek
    mov     eax, WD_60S
    mov     bx, offset idek_exit
    call    sec_begin
    mov     byte ptr [nk_dirty], 0
    mov     byte ptr [nk_bsel], 0
    mov     byte ptr [nk_geov], 0
    mov     byte ptr [nk_on], 0
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr es:[0x90]
    mov     dword ptr [nk_v24], eax
    cli
    mov     word ptr es:[0x90], offset nk_i24
    mov     word ptr es:[0x92], cs
    sti
    pop     es
    in      al, 0x0A
    mov     byte ptr [st_imr], al
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [st_bank], al
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [nk_p64c], al
    mov     si, offset k_STATE
    call    info_start
    PS      "bank432="
    mov     al, byte ptr [st_bank]
    call    out_x2
    PS      " imr_s="
    mov     al, byte ptr [st_imr]
    call    out_x2
    PS      " p64c="
    mov     al, byte ptr [nk_p64c]
    call    out_x2
    mov     dx, 0x074C
    in      al, dx
    PS      " ast="
    call    out_x2
    PS      " vec11="
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr es:[0x44]
    pop     es
    call    out_x8
    call    out_nl
    cmp     word ptr [buf_seg], 0
    jne     1f
    mov     si, offset rs_nobuf
    call    skip_line
    jmp     idek_exit
1:  mov     byte ptr [nk_on], 1
    call    irq9_mask
    mov     byte ptr [fl_hold], 1
    mov     si, offset nk_t_id
    call    nk_mark
    call    nk_findbank
    jc      7f
    mov     byte ptr [nk_bsel], 1
    mov     al, byte ptr [nk_bank]
    call    bank_set
    mov     al, 0xA0
    call    nk_ident
    jnc     2f
7:
    mov     si, offset nk_w_noid
    call    skip_line
    jmp     idek_exit
2:  test    byte ptr [SECBUF + 1], 0x80
    jz      3f
    mov     si, offset nk_w_noata
    call    skip_line
    jmp     idek_exit
3:  mov     si, offset nk_t_id
    call    nk_row
    PS      " bank="
    mov     al, byte ptr [nk_bank]
    call    out_x2
    mov     si, offset nk_idw
    call    nk_pwords
    call    nk_pr
    call    out_nl
    mov     ax, word ptr [SECBUF + 47*2]
    mov     word ptr [nk_w47], ax
    mov     ax, word ptr [SECBUF + 55*2]
    mov     word ptr [nk_w55], ax
    mov     ax, word ptr [SECBUF + 56*2]
    mov     word ptr [nk_w56], ax
    mov     ax, word ptr [SECBUF + 59*2]
    mov     word ptr [nk_w59], ax
    mov     ax, word ptr [SECBUF + 82*2]
    mov     word ptr [nk_w82], ax
    mov     ax, word ptr [SECBUF + 85*2]
    mov     word ptr [nk_w85], ax
    mov     ax, word ptr [SECBUF + 49*2]
    mov     word ptr [nk_w49], ax
    mov     eax, dword ptr [SECBUF + 60*2]
    mov     dword ptr [nk_cap], eax
    shr     eax, 1
    mov     dword ptr [nk_midv], eax
    test    byte ptr [SECBUF + 53*2], 0x01
    jz      4f
    cmp     word ptr [nk_w55], 0
    je      4f
    cmp     word ptr [nk_w55], 16
    ja      4f
    cmp     word ptr [nk_w56], 0
    je      4f
    cmp     word ptr [nk_w56], 255
    ja      4f
    mov     byte ptr [nk_geov], 1
4:  call    nk_region
    call    nk_findref
    call    nx_wdre
    mov     si, offset nk_bsyl
5:  lodsw
    test    ax, ax
    jz      6f
    push    si
    mov     word ptr [nk_tag], ax
    mov     cx, word ptr [si]
    mov     dx, word ptr [si+2]
    push    cx
    push    dx
    mov     si, ax
    call    nk_mark
    call    nk_defaults
    pop     dx
    pop     cx
    mov     word ptr [nk_sp], dx
    mov     byte ptr [nk_log], 1
    mov     eax, dword ptr [nk_midv]
    mov     dl, 0x20
    call    nk_lba
    call    nk_cmd
    mov     si, word ptr [nk_tag]
    call    nk_row
    call    nk_pr
    PS      " seq="
    call    nx_lprint
    call    out_nl
    pop     si
    add     si, 4
    jmp     5b
6:
    cmp     byte ptr [nk_geov], 0
    jne     61f
    mov     si, offset nk_w_nogeo
    call    skip_line
    jmp     7f
61: mov     si, offset nk_t_c2
    call    nk_mark
    /* what a C2 block can be: the IDENTIFY page (idck/idw0, as found) or the READ's first
     * sector (sck/sw0, read here alone) */
    mov     al, 0xA0
    call    nk_ident
    mov     bx, cs
    add     bx, SECBUF >> 4
    mov     cx, 1
    call    nk_sum
    mov     word ptr [nk_idck], ax
    call    nk_defaults
    call    nk_s_chs
    mov     byte ptr [nk_tf+1], 1
    mov     word ptr [nk_nsec], 1
    call    nk_cmd
    mov     bx, word ptr [buf_seg]
    mov     cx, 1
    call    nk_sum
    mov     si, offset k_I
    call    info_start
    PS      "IDEK C2REF"
    mov     si, offset nk_k_idck
    push    ax
    mov     ax, word ptr [nk_idck]
    call    nx_kx4
    mov     si, offset nk_k_idw0
    mov     ax, word ptr [SECBUF]
    call    nx_kx4
    pop     ax
    mov     si, offset nk_k_sck
    call    nx_kx4
    push    es
    mov     es, word ptr [buf_seg]
    mov     ax, word ptr es:[0]
    pop     es
    mov     si, offset nk_k_sw0
    call    nx_kx4
    mov     si, offset kk_st
    mov     al, byte ptr [nk_st]
    call    nx_kx2
    call    out_nl
    mov     byte ptr [nk_dirty], 1
    mov     si, offset nk_c2l
62: lodsw
    test    ax, ax
    jz      63f
    mov     word ptr [nk_tag], ax
    lodsw
    push    si
    mov     word ptr [nk_c2v], ax
    call    nk_defaults
    call    nk_s_chs
    mov     ax, word ptr [nk_c2v]
    mov     byte ptr [nk_c2], al
    mov     byte ptr [nk_c2at], ah
    mov     byte ptr [nk_log], 1
    mov     word ptr [nk_sp], 0x074C
    push    es                          /* the first block's place: EE bytes until one lands */
    mov     es, word ptr [buf_seg]
    xor     di, di
    mov     cx, 256
    mov     ax, 0xEEEE
    cld
    rep     stosw
    pop     es
    call    nk_cmd
    call    ata_drain
    mov     si, word ptr [nk_tag]
    call    nk_row
    call    nk_pr
    mov     si, offset nk_k_c2st
    mov     al, byte ptr [nk_c2st]
    call    nx_kx2
    push    es
    mov     es, word ptr [buf_seg]
    mov     ax, word ptr es:[0]
    pop     es
    mov     si, offset nk_k_b0w0
    call    nx_kx4
    mov     bx, word ptr [buf_seg]
    mov     cx, 1
    call    nk_sum
    mov     si, offset nk_k_b0ck
    call    nx_kx4
    PS      " seq="
    call    nx_lprint
    call    out_nl
    pop     si
    jmp     62b
63: call    nk_fix
7:
    call    nx_wdre
    mov     si, offset nk_t_diag
    call    nk_mark
    mov     byte ptr [nk_dirty], 1
    call    nk_defaults
    mov     dl, 0x90
    mov     cl, 0
    mov     ch, 0xA0
    call    nk_nd
    mov     dword ptr [nk_dl], 7 * T_1S /* ATA/ATAPI-4 EXECUTE DEVICE DIAGNOSTIC: device 0 waits up to 6 s for device 1 */
    mov     byte ptr [nk_log], 1
    mov     byte ptr [nk_noack], 1
    mov     word ptr [nk_sp], 0x074C
    call    nk_cmd
    mov     eax, T_10MS * 5
    call    dl_start
8:  call    nx_sirr
    and     al, 0x02
    shr     al, 1
    mov     ah, al
    mov     dx, 0x074C
    in      al, dx
    call    nx_ladd
    call    dl_check
    jnc     8b
    mov     si, offset nk_t_diag
    call    nk_row
    call    nk_pr
    PS      " regs="
    mov     dx, 0x0642
9:  in      al, dx
    call    out_x2
    add     dx, 2
    cmp     dx, 0x064E
    jbe     9b
    PS      " seq="
    call    nx_lprint
    call    out_nl
    mov     al, 0xB0
    call    ata_select
    mov     si, offset nk_t_u1
    call    nk_row
    PS      " regs="
    mov     dx, 0x0642
10: in      al, dx
    call    out_x2
    add     dx, 2
    cmp     dx, 0x064E
    jbe     10b
    mov     dx, 0x074C
    in      al, dx
    mov     si, offset nk_k_ast
    call    nx_kx2
    call    nk_defaults
    mov     dword ptr [nk_dl], T_100MS * 3
    mov     byte ptr [nk_log], 1
    mov     word ptr [nk_sp], 0x074C
    mov     dl, 0xEC
    mov     cl, 1
    mov     ch, 0xB0
    call    nk_nd
    mov     byte ptr [nk_dir], 1
    mov     word ptr [nk_nsec], 1
    mov     ax, cs
    add     ax, (SECBUF + 0x200) >> 4
    mov     word ptr [nk_dseg], ax
    call    nk_cmd
    call    ata_drain
    call    nk_pr
    PS      " seq="
    call    nx_lprint
    mov     al, 0xA0
    call    ata_select
    mov     si, offset nk_k_st0
    call    nx_kx2
    call    out_nl
    call    nk_fix
    mov     si, offset nk_abl
11: lodsw
    test    ax, ax
    jz      12f
    mov     word ptr [nk_tag], ax
    lodsw
    push    si
    mov     word ptr [nk_c2v], ax
    mov     si, word ptr [nk_tag]
    call    nk_mark
    call    nk_defaults
    mov     dl, byte ptr [nk_c2v]
    mov     cl, 0
    mov     ch, 0xA0
    call    nk_nd
    mov     al, byte ptr [nk_c2v+1]
    mov     byte ptr [nk_tf], al
    mov     byte ptr [nk_log], 1
    call    nk_cmd
    mov     si, word ptr [nk_tag]
    call    nk_row
    call    nk_pr
    PS      " seq="
    call    nx_lprint
    call    out_nl
    pop     si
    jmp     11b
12:
    mov     si, offset nk_t_f8
    call    nk_mark
    call    nk_defaults
    mov     dl, 0xF8
    mov     cl, 0
    mov     ch, 0xE0
    call    nk_nd
    mov     word ptr [nk_tf+2], 0xA55A
    mov     byte ptr [nk_tf+4], 0x3C
    call    nk_cmd
    mov     si, offset nk_t_f8
    call    nk_row
    call    nk_pr
    PS      " regs="
    mov     dx, 0x0642
13: in      al, dx
    call    out_x2
    add     dx, 2
    cmp     dx, 0x064E
    jbe     13b
    call    out_nl
    call    nx_wdre
    mov     si, offset nk_latl
14: lodsw
    test    ax, ax
    jz      15f
    push    si
    mov     word ptr [nk_tag], ax
    mov     eax, dword ptr [si]
    cmp     eax, 0xFFFFFFFF
    jne     141f
    mov     eax, dword ptr [nk_cap]
    dec     eax
141: mov    dword ptr [nk_lbav], eax
    mov     byte ptr [nk_shv], 0
    mov     si, word ptr [nk_tag]
    call    nk_mark
    mov     bx, offset nk_s_rd
    mov     cx, 8
    call    nk_ttrials
    pop     si
    add     si, 4
    jmp     14b
15: mov     eax, dword ptr [nk_ref]
    mov     dword ptr [nk_lbav], eax
    mov     byte ptr [nk_shv], 0
    mov     si, offset nk_t_sh0
    call    nk_mark
    mov     bx, offset nk_s_rd
    mov     cx, 8
    call    nk_ttrials
    mov     bx, word ptr [buf_seg]
    mov     cx, 1
    call    nk_sum
    mov     word ptr [nk_ck0], ax
    mov     byte ptr [nk_shv], 1
    mov     si, offset nk_t_sh1
    call    nk_shape_row
    mov     byte ptr [nk_shv], 2
    mov     si, offset nk_t_sh2
    call    nk_shape_row
    call    nx_wdre
    mov     si, offset nk_t_mult
    call    nk_mark
    mov     byte ptr [nk_dirty], 1
    mov     word ptr [nk_macc], 0
    mov     si, offset nk_mlist
16: lodsb
    test    al, al
    jz      17f
    push    si
    mov     byte ptr [nk_mcur], al
    call    nk_defaults
    mov     cl, byte ptr [nk_mcur]
    mov     ch, 0xA0
    mov     dl, 0xC6
    call    nk_nd
    call    nk_cmd
    mov     ax, word ptr [nk_st]
    mov     word ptr [nk_sv], ax
    test    al, 0x01
    jnz     161f
    movzx   ax, byte ptr [nk_mcur]
    bsf     cx, ax
    mov     dx, 1
    shl     dx, cl
    cmp     dx, ax
    jne     161f
    or      word ptr [nk_macc], dx
161: mov    al, 0xA0
    call    nk_ident
    mov     si, offset nk_t_sm
    call    nk_row
    movzx   eax, byte ptr [nk_mcur]
    mov     si, offset k_n
    call    out_kd
    mov     si, offset kk_st
    mov     al, byte ptr [nk_sv]
    call    nx_kx2
    mov     si, offset kk_err
    mov     al, byte ptr [nk_sv+1]
    call    nx_kx2
    mov     si, offset nk_k_w59
    mov     ax, word ptr [SECBUF + 59*2]
    call    nx_kx4
    call    out_nl
    pop     si
    jmp     16b
17:
    mov     word ptr [nk_mv], 1
18: mov     ax, word ptr [nk_mv]
    test    word ptr [nk_macc], ax
    jz      181f
    call    nk_defaults
    mov     cl, byte ptr [nk_mv]
    mov     ch, 0xA0
    mov     dl, 0xC6
    call    nk_nd
    call    nk_cmd
    mov     word ptr [nk_cnt], 16
    call    nk_s_rm
    mov     byte ptr [nk_log], 1
    call    nk_cmd
    mov     si, offset nk_t_rm16
    call    nk_row
    movzx   eax, word ptr [nk_mv]
    mov     si, offset k_n
    call    out_kd
    call    nk_pr
    call    nk_pblocks
    call    out_nl
181: shl    word ptr [nk_mv], 1
    cmp     word ptr [nk_mv], 16
    jbe     18b
    mov     ax, word ptr [nk_macc]
    and     ax, 0x00FF
    jz      20f
    bsr     cx, ax
    mov     ax, 1
    shl     ax, cl
    mov     word ptr [nk_mv], ax
    call    nk_defaults
    mov     cl, byte ptr [nk_mv]
    mov     ch, 0xA0
    mov     dl, 0xC6
    call    nk_nd
    call    nk_cmd
    mov     si, offset nk_rml
19: lodsw
    test    ax, ax
    jz      20f
    mov     word ptr [nk_tag], ax
    lodsw
    mov     word ptr [nk_cnt], ax
    push    si
    mov     si, word ptr [nk_tag]
    mov     bx, offset nk_s_rm
    mov     cx, 4
    call    nk_ttrials
    pop     si
    jmp     19b
20: call    nk_fix
    mov     si, offset nk_t_safe
    call    nk_mark
    call    nx_wdre
    cmp     byte ptr [nk_wok], 0
    jne     21f
    mov     si, offset nk_w_wreg
    call    skip_line
    jmp     24f
21: mov     si, offset nk_t_wref
    call    nk_mark
    call    nk_defaults
    mov     ax, word ptr [buf_seg]
    add     ax, 0x1000
    mov     word ptr [nk_dseg], ax
    mov     eax, dword ptr [nk_wlba]
    mov     cx, 63
    mov     dl, 0x20
    call    nk_lba
    call    nk_cmd
    mov     bx, word ptr [nk_dseg]
    mov     cx, 63
    call    nk_sum
    mov     word ptr [nk_ck0], ax
    cmp     word ptr [nk_blk], 63
    jne     23f
    test    byte ptr [nk_st], 0x01
    jnz     23f
    mov     word ptr [nk_mv], 1
    mov     byte ptr [nk_wcmd], 0x30
    mov     si, offset nk_wrl
22: lodsw
    test    ax, ax
    jz      221f
    mov     word ptr [nk_tag], ax
    lodsw
    mov     word ptr [nk_cnt], ax
    lodsw
    push    si
    push    ax
    mov     si, word ptr [nk_tag]
    call    nk_mark
    pop     cx
    mov     bx, offset nk_s_wr
    call    nk_ttrials
    pop     si
    jmp     22b
221:
    test    byte ptr [nk_w59+1], 0x01
    jz      222f
    movzx   ax, byte ptr [nk_w59]
    test    ax, ax
    jz      222f
    mov     word ptr [nk_mv], ax
    mov     byte ptr [nk_wcmd], 0xC5
    mov     word ptr [nk_cnt], 8
    mov     si, offset nk_t_wm8
    call    nk_mark
    mov     bx, offset nk_s_wr
    mov     cx, 4
    call    nk_ttrials
222:
    mov     dword ptr [nk_ndv], 0xA000E7
    mov     si, offset nk_t_flush
    call    nk_mark
    mov     bx, offset nk_s_nd
    mov     cx, 16
    call    nk_ttrials
    mov     si, offset nk_t_wver
    call    nk_mark
    call    nk_defaults
    mov     eax, dword ptr [nk_wlba]
    mov     cx, 63
    mov     dl, 0x20
    call    nk_lba
    call    nk_cmd
    mov     bx, word ptr [buf_seg]
    mov     cx, 63
    call    nk_sum
    mov     si, offset nk_t_wver
    call    nk_row
    mov     si, offset nk_k_ck0
    push    ax
    mov     ax, word ptr [nk_ck0]
    call    nx_kx4
    pop     ax
    mov     si, offset nk_k_ck1
    call    nx_kx4
    call    nk_pr
    call    out_nl
    jmp     24f
23: mov     si, offset nk_w_wref
    call    skip_line
24:
    call    nx_wdre
    mov     si, offset nk_ndl
25: lodsw
    test    ax, ax
    jz      26f
    mov     word ptr [nk_tag], ax
    lodsw
    mov     word ptr [nk_ndv], ax
    lodsw
    mov     word ptr [nk_ndv+2], ax
    push    si
    call    nk_ndfix
    jc      251f
    mov     si, word ptr [nk_tag]
    call    nk_mark
    mov     bx, offset nk_s_nd
    mov     cx, 16
    call    nk_ttrials
251: pop    si
    jmp     25b
26: call    nk_fix
    call    nx_wdre
    cmp     byte ptr [nk_geov], 0
    je      29f
    mov     eax, dword ptr [nk_ref]
    mov     dword ptr [nk_lbav], eax
    mov     byte ptr [nk_shv], 0
    call    nk_s_rd
    call    nk_cmd
    mov     bx, word ptr [buf_seg]
    mov     cx, 1
    call    nk_sum
    mov     word ptr [nk_ck0], ax
    mov     si, offset nk_t_geo
    call    nk_mark
    mov     byte ptr [nk_dirty], 1
    mov     si, offset nk_geol
27: lodsw
    test    ax, ax
    jz      28f
    push    si
    mov     word ptr [nk_gv], ax
    call    nk_defaults
    mov     cl, byte ptr [nk_gv+1]
    mov     ch, byte ptr [nk_gv]
    dec     ch
    or      ch, 0xA0
    mov     dl, 0x91
    call    nk_nd
    call    nk_cmd
    mov     ax, word ptr [nk_st]
    mov     word ptr [nk_sv], ax
    mov     al, 0xA0
    call    nk_ident
    mov     si, offset nk_t_geo
    call    nk_row
    movzx   eax, byte ptr [nk_gv]
    mov     si, offset nk_k_h
    call    out_kd
    movzx   eax, byte ptr [nk_gv+1]
    mov     si, offset nk_k_s
    call    out_kd
    mov     si, offset kk_st
    mov     al, byte ptr [nk_sv]
    call    nx_kx2
    mov     si, offset kk_err
    mov     al, byte ptr [nk_sv+1]
    call    nx_kx2
    mov     si, offset nk_geow
    call    nk_pwords
    call    nk_defaults
    mov     eax, dword ptr [nk_ref]
    movzx   ecx, byte ptr [nk_gv+1]
    xor     edx, edx
    div     ecx
    inc     dl
    mov     byte ptr [nk_tf+2], dl
    movzx   ecx, byte ptr [nk_gv]
    xor     edx, edx
    div     ecx
    mov     byte ptr [nk_tf+3], al
    mov     byte ptr [nk_tf+4], ah
    or      dl, 0xA0
    mov     byte ptr [nk_tf+5], dl
    mov     byte ptr [nk_tf], 0
    mov     byte ptr [nk_tf+1], 1
    mov     byte ptr [nk_tf+6], 0x20
    mov     word ptr [nk_nsec], 1
    call    nk_cmd
    mov     bx, word ptr [buf_seg]
    mov     cx, 1
    call    nk_sum
    mov     si, offset nk_k_ck1
    call    nx_kx4
    mov     si, offset nk_k_ck0
    mov     ax, word ptr [nk_ck0]
    call    nx_kx4
    call    nk_w3
    mov     si, offset kk_st
    mov     al, byte ptr [nk_st]
    call    nx_kx2
    call    out_nl
    pop     si
    jmp     27b
28: call    nk_fix
29:
idek_exit:
    call    sec_disarm
    cmp     byte ptr [nk_on], 0
    je      1f
    call    nk_fix
    mov     byte ptr [nk_on], 0
    call    ata_drain
    mov     al, byte ptr [nk_p64c]
    mov     dx, 0x064C
    out     dx, al
    call    io_settle
    mov     dx, 0x064E
    in      al, dx
    mov     byte ptr [fl_hold], 0
    call    irq9_restore
    call    nx_ocw3b
    mov     dx, 0x064C
    mov     al, byte ptr [nk_p64c]
    mov     si, offset nk_n_64c
    call    rs_port8
1:  cmp     byte ptr [nk_bsel], 0
    je      2f
    call    nk_bankoff
    mov     byte ptr [nk_bsel], 0
    mov     dx, 0x0432
    mov     al, byte ptr [st_bank]
    mov     si, offset n_bank
    call    rs_port8
2:  mov     byte ptr [fl_hold], 0
    mov     dx, 0x0A
    mov     al, byte ptr [st_imr]
    mov     si, offset n_imrs
    call    rs_port8
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr [nk_v24]
    cli
    mov     dword ptr es:[0x90], eax
    sti
    mov     edx, dword ptr es:[0x90]
    pop     es
    mov     si, offset nk_n_v24
    mov     cx, 0x0008
    mov     bl, 3
    call    rs_line
    call    sec_end
    ret

/* nk_i24: the critical-error handler while /IDEK runs: AL = 3, fail the call (MS-DOS 3.3+). */
nk_i24:
    mov     al, 3
    iret

/* nk_s_chs: the CHS READ the second command is written over (count = sectors per track,
 * device head = heads - 1, sector 1, the middle cylinder). */
nk_s_chs:
    mov     eax, dword ptr [nk_cap]
    movzx   ecx, byte ptr [nk_w55]
    movzx   edx, byte ptr [nk_w56]
    imul    ecx, edx
    xor     edx, edx
    div     ecx
    shr     eax, 1
    mov     byte ptr [nk_tf+3], al
    mov     byte ptr [nk_tf+4], ah
    mov     al, byte ptr [nk_w56]
    mov     byte ptr [nk_tf+1], al
    movzx   cx, al
    mov     word ptr [nk_nsec], cx
    mov     byte ptr [nk_tf+2], 1
    mov     al, byte ptr [nk_w55]
    dec     al
    and     al, 0x0F
    or      al, 0xA0
    mov     byte ptr [nk_tf+5], al
    mov     byte ptr [nk_tf], 0
    mov     byte ptr [nk_tf+6], 0x20
    ret

/* nk_shape_row: SI = tag: 8 trials of READ SECTORS 1 at the reference sector in shape
 * [nk_shv], then one more for the CRC-16, words 0, 1, 255 and the status after. */
nk_shape_row:
    push    si
    call    nk_mark
    mov     bx, offset nk_s_rd
    mov     cx, 8
    call    nk_ttrials
    pop     si
    call    nk_row
    mov     bx, word ptr [buf_seg]
    mov     cx, 1
    call    nk_sum
    mov     si, offset nk_k_ck1
    call    nx_kx4
    mov     si, offset nk_k_ck0
    mov     ax, word ptr [nk_ck0]
    call    nx_kx4
    call    nk_w3
    call    nk_pr
    jmp     out_nl

/* nk_ndfix: the as-found values for the 0xFF placeholders; CF = the row does not apply. */
nk_ndfix:
    cmp     byte ptr [nk_ndv], 0x91
    jne     1f
    cmp     byte ptr [nk_geov], 0
    je      8f
    mov     al, byte ptr [nk_w56]
    mov     byte ptr [nk_ndv+1], al
    mov     al, byte ptr [nk_w55]
    dec     al
    or      al, 0xA0
    mov     byte ptr [nk_ndv+2], al
    mov     byte ptr [nk_dirty], 1
    jmp     9f
1:  cmp     byte ptr [nk_ndv], 0xC6
    jne     2f
    test    byte ptr [nk_w59+1], 0x01
    jz      8f
    mov     al, byte ptr [nk_w59]
    test    al, al
    jz      8f
    mov     byte ptr [nk_ndv+1], al
    mov     byte ptr [nk_dirty], 1
    jmp     9f
2:  cmp     byte ptr [nk_ndv], 0xEF
    jne     9f
    test    byte ptr [nk_w82], 0x40
    jz      8f
    test    byte ptr [nk_w85], 0x40
    jz      8f
9:  clc
    ret
8:  stc
    ret

/* nk_region: the partition table (sector 1), the capacity and the write region's verdict. */
nk_region:
    mov     byte ptr [nk_wok], 0
    mov     dword ptr [nk_pend], 0
    mov     si, offset nk_t_part
    call    nk_mark
    call    nk_defaults
    mov     ax, cs
    add     ax, (SECBUF + 0x200) >> 4
    mov     word ptr [nk_dseg], ax
    mov     eax, 1
    mov     cx, 1
    mov     dl, 0x20
    call    nk_lba
    call    nk_cmd
    mov     word ptr [nk_npart], 0
    mov     byte ptr [nk_pbad], 1
    cmp     word ptr [nk_blk], 1
    jne     3f
    test    byte ptr [nk_st], 0x01
    jnz     3f
    cmp     byte ptr [nk_geov], 0
    je      3f
    mov     byte ptr [nk_pbad], 0
    movzx   ebx, byte ptr [nk_w55]
    movzx   eax, byte ptr [nk_w56]
    imul    ebx, eax
    mov     si, SECBUF + 0x200
    mov     cx, 16
1:  mov     ax, word ptr [si]
    test    ax, ax
    jz      2f
    inc     word ptr [nk_npart]
    movzx   eax, word ptr [si+14]
    inc     eax
    imul    eax, ebx
    cmp     eax, dword ptr [nk_pend]
    jbe     2f
    mov     dword ptr [nk_pend], eax
2:  add     si, 32
    loop    1b
3:  mov     eax, dword ptr [nk_cap]
    sub     eax, NK_WN
    mov     dword ptr [nk_wlba], eax
    cmp     byte ptr [nk_pbad], 0
    jne     4f
    cmp     dword ptr [nk_cap], 0x0FFFFFFF
    ja      4f
    test    byte ptr [nk_w49+1], 0x02
    jz      4f
    cmp     eax, NK_FLOOR
    jb      4f
    cmp     eax, dword ptr [nk_pend]
    jb      4f
    cmp     dword ptr [nk_pend], 0
    je      4f
    mov     byte ptr [nk_wok], 1
4:  mov     si, offset nk_t_part
    call    nk_row
    movzx   eax, word ptr [nk_npart]
    mov     si, offset nk_k_np
    call    out_kd
    mov     eax, dword ptr [nk_pend]
    mov     si, offset nk_k_pend
    call    out_kd
    mov     eax, dword ptr [nk_cap]
    mov     si, offset nk_k_cap
    call    out_kd
    mov     eax, NK_FLOOR
    mov     si, offset nk_k_floor
    call    out_kd
    mov     eax, dword ptr [nk_wlba]
    mov     si, offset nk_k_wlba
    call    out_kd
    movzx   eax, byte ptr [nk_wok]
    mov     si, offset nk_k_ok
    call    out_kd
    call    nk_pr
    jmp     out_nl

/* nk_pwords: SI = byte list of IDENTIFY word indices (0xFF ends): " wN=XXXX ..." */
nk_pwords:
    push    ax
    push    bx
1:  lodsb
    cmp     al, 0xFF
    je      2f
    PS      " w"
    movzx   bx, al
    push    ax
    movzx   eax, al
    call    out_d
    mov     al, '='
    call    out_c
    shl     bx, 1
    mov     ax, word ptr [SECBUF + bx]
    call    out_x4
    pop     ax
    jmp     1b
2:  pop     bx
    pop     ax
    ret

/* nk_pblocks: " blocks=drq/xfer,..." of the kept blocks */
nk_pblocks:
    PS      " blocks="
    movzx   ecx, word ptr [nk_blk]
    cmp     cx, NK_BMAX
    jbe     1f
    mov     cx, NK_BMAX
1:  xor     ebx, ebx
    jcxz    3f
2:  mov     eax, dword ptr [nk_bd + ebx*4]
    call    out_d
    mov     al, '/'
    call    out_c
    mov     eax, dword ptr [nk_bx + ebx*4]
    call    out_d
    inc     bx
    cmp     bx, cx
    jae     3f
    mov     al, ','
    call    out_c
    jmp     2b
3:  ret

nk_idw:     .byte 0, 1, 3, 6, 47, 49, 53, 54, 55, 56, 57, 58, 59, 60, 61, 80, 82, 83, 85, 86, 0xFF
nk_geow:    .byte 1, 3, 6, 53, 54, 55, 56, 57, 58, 0xFF
/* K8.1: tag, sectors, status port */
nk_bsyl:    .word nk_t_b1a, 1, 0x064E, nk_t_b8a, 8, 0x064E, nk_t_b1b, 1, 0x074C, nk_t_b8b, 8, 0x074C, 0
/* the second command: tag, command | (1 at the first poll, 2 at the first DRQ) << 8 */
nk_c2l:     .word nk_t_c2b20, 0x0120, nk_t_c2bec, 0x01EC, nk_t_c2b91, 0x0191
            .word nk_t_c2d20, 0x0220, nk_t_c2dec, 0x02EC, nk_t_c2d91, 0x0291, 0
/* the aborts: tag, command | features << 8 */
nk_abl:     .word nk_t_ae4, 0x00E4, nk_t_ab0, 0x00B0, nk_t_a00, 0x0000, 0
/* K8.4: tag, LBA (0xFFFFFFFF: the last) */
nk_latl:    .word nk_t_l0
            .long 0
            .word nk_t_l1k
            .long 1000
            .word nk_t_l20k
            .long 20000
            .word nk_t_llast
            .long 0xFFFFFFFF
            .word 0
nk_mlist:   .byte 1, 2, 3, 4, 8, 16, 32, 64, 128, 255, 0
nk_rml:     .word nk_t_rmc1, 1, nk_t_rmc8, 8, nk_t_rmc63, 63, nk_t_rmc128, 128, 0
/* K8.3 writes: tag, sectors, trials */
nk_wrl:     .word nk_t_w1, 1, 8, nk_t_w8, 8, 4, nk_t_w63, 63, 2, 0
/* K8.3 non-data: tag, command | count << 8 (0xFF: as found), device | features << 8 */
nk_ndl:     .word nk_t_nec, 0x01EC, 0x00A0, nk_t_nef, 0x00EF, 0xAAA0, nk_t_ne5, 0x00E5, 0x00A0
            .word nk_t_ne1, 0x00E1, 0x00A0, nk_t_n40, 0x0840, 0x00E0, nk_t_n91, 0xFF91, 0x00A0
            .word nk_t_nc6, 0xFFC6, 0x00A0, 0
/* C5: heads | sectors << 8 */
nk_geol:    .word 0x1108, 0x1104, 0x3F10, 0x3F0F, 0
nk_tn_lat:  .word nk_k_drq0, nk_k_xf, nk_k_post, nk_k_end
nk_tn_nd:   .word nk_k_irq, nk_k_xf, nk_k_post, nk_k_end
nk_t_id:    .asciz "ID"
nk_t_part:  .asciz "WREGION"
nk_t_b1a:   .asciz "BSY1_064E"
nk_t_b8a:   .asciz "BSY8_064E"
nk_t_b1b:   .asciz "BSY1_074C"
nk_t_b8b:   .asciz "BSY8_074C"
nk_t_c2:    .asciz "C2"
nk_t_c2b20: .asciz "C2B_20"
nk_t_c2bec: .asciz "C2B_EC"
nk_t_c2b91: .asciz "C2B_91"
nk_t_c2d20: .asciz "C2D_20"
nk_t_c2dec: .asciz "C2D_EC"
nk_t_c2d91: .asciz "C2D_91"
nk_t_diag:  .asciz "DIAG"
nk_t_u1:    .asciz "UNIT1"
nk_t_ae4:   .asciz "ABT_E4"
nk_t_ab0:   .asciz "ABT_B0"
nk_t_a00:   .asciz "ABT_00"
nk_t_f8:    .asciz "F8SN"
nk_t_l0:    .asciz "RLAT_0"
nk_t_l1k:   .asciz "RLAT_1000"
nk_t_l20k:  .asciz "RLAT_20000"
nk_t_llast: .asciz "RLAT_LAST"
nk_t_sh0:   .asciz "SHAPE_INSW"
nk_t_sh1:   .asciz "SHAPE_INW"
nk_t_sh2:   .asciz "SHAPE_INB"
nk_t_mult:  .asciz "MULT"
nk_t_sm:    .asciz "SETMULT"
nk_t_rm16:  .asciz "RMULT16"
nk_t_rmc1:  .asciz "RMULT_C1"
nk_t_rmc8:  .asciz "RMULT_C8"
nk_t_rmc63: .asciz "RMULT_C63"
nk_t_rmc128: .asciz "RMULT_C128"
nk_t_safe:  .asciz "MULT_RESTORED"
nk_t_wref:  .asciz "WREF"
nk_t_w1:    .asciz "WR1"
nk_t_w8:    .asciz "WR8"
nk_t_w63:   .asciz "WR63"
nk_t_wm8:   .asciz "WRMULT8"
nk_t_flush: .asciz "FLUSH"
nk_t_wver:  .asciz "WVERIFY"
nk_t_nec:   .asciz "ND_EC"
nk_t_nef:   .asciz "ND_EF_AA"
nk_t_n91:   .asciz "ND_91"
nk_t_nc6:   .asciz "ND_C6"
nk_t_ne5:   .asciz "ND_E5"
nk_t_ne1:   .asciz "ND_E1"
nk_t_n40:   .asciz "ND_40_8"
nk_t_geo:   .asciz "GEOM"
nk_k_blk:   .asciz "blk"
nk_k_words: .asciz "words"
nk_k_drq0:  .asciz "drq0"
nk_k_xf:    .asciz "xfer"
nk_k_post:  .asciz "post"
nk_k_end:   .asciz "end"
nk_k_irq:   .asciz "irq"
nk_k_irqs:  .asciz "irqs"
nk_k_c2st:  .asciz "c2_over"
nk_k_ast:   .asciz "ast"
nk_k_st0:   .asciz "st_dev0"
nk_k_w59:   .asciz "w59"
nk_k_ck0:   .asciz "ck_ref"
nk_k_ck1:   .asciz "ck"
nk_k_w0:    .asciz "w0"
nk_k_idck:  .asciz "idck"
nk_k_idw0:  .asciz "idw0"
nk_k_sck:   .asciz "sck"
nk_k_sw0:   .asciz "sw0"
nk_k_b0w0:  .asciz "b0w0"
nk_k_b0ck:  .asciz "b0ck"
nk_k_w1:    .asciz "w1"
nk_k_w255:  .asciz "w255"
nk_k_h:     .asciz "h"
nk_k_s:     .asciz "s"
nk_k_np:    .asciz "parts"
nk_k_pend:  .asciz "part_end"
nk_k_cap:   .asciz "cap"
nk_k_floor: .asciz "floor"
nk_k_wlba:  .asciz "wlba"
nk_k_ok:    .asciz "ok"
nk_w_noid:  .asciz "no_identify"
    VARS
nk_bank:    .byte 1
nk_bsav:    .byte 0
nk_bsel:    .byte 0
    ENDVARS
nk_w_noata: .asciz "not_ata"
nk_w_nogeo: .asciz "geometry_words_invalid"
nk_w_wreg:  .asciz "write_region_refused"
nk_w_wref:  .asciz "write_region_unread"
nk_n_geo:   .asciz "GEOM_W55W56"
nk_n_mul:   .asciz "MULT_W59"
nk_n_64c:   .asciz "P64C"
nk_n_v24:   .asciz "VEC24"

    VARS
    .p2align 2
nk_tdrq0:   .long 0
nk_txf:     .long 0
nk_tlast:   .long 0
nk_tprev:   .long 0
nk_tend:    .long 0
nk_tirq:    .long 0
nk_tb:      .long 0
nk_words:   .long 0
nk_dl:      .long 0
nk_cap:     .long 0
nk_midv:    .long 0
nk_pend:    .long 0
nk_wlba:    .long 0
nk_lbav:    .long 0
nk_ref:     .long 0
nk_v24:     .long 0
nk_ndv:     .long 0
nk_bd:      .space NK_BMAX * 4
nk_bx:      .space NK_BMAX * 4
nk_nsec:    .word 0
nk_bs:      .word 0
nk_sp:      .word 0
nk_dseg:    .word 0
nk_rem:     .word 0
nk_n:       .word 0
nk_blk:     .word 0
nk_irqr:    .word 0
nk_extra:   .word 0
nk_tag:     .word 0
nk_c2v:     .word 0
nk_w47:     .word 0
nk_w49:     .word 0
nk_w55:     .word 0
nk_w56:     .word 0
nk_w59:     .word 0
nk_w82:     .word 0
nk_w85:     .word 0
nk_ck0:     .word 0
nk_idck:    .word 0
nk_refok:   .byte 0
nk_macc:    .word 0
nk_mv:      .word 0
nk_cnt:     .word 0
nk_npart:   .word 0
nk_gv:      .word 0
nk_sv:      .word 0
nk_st:      .byte 0                     /* nk_st, nk_err adjacent: read as one word */
nk_err:     .byte 0
nk_c2:      .byte 0                     /* nk_c2, nk_c2at adjacent */
nk_c2at:    .byte 0
nk_tf:      .space 8
nk_dir:     .byte 0
nk_shape:   .byte 0
nk_log:     .byte 0
nk_noack:   .byte 0
nk_to:      .byte 0
nk_c2done:  .byte 0
nk_c2st:    .byte 0
nk_irrp:    .byte 0
nk_dirty:   .byte 0
nk_geov:    .byte 0
nk_on:      .byte 0
nk_p64c:    .byte 0
nk_wok:     .byte 0
nk_pbad:    .byte 0
nk_shv:     .byte 0
nk_mcur:    .byte 0
nk_wcmd:    .byte 0
    ENDVARS
