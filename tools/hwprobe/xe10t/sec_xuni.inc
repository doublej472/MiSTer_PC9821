/* sec_xuni.inc - XE10F.COM: the unified session's port rows (l_f_tab.inc). It is assembled after
 * sec_xport.inc (its helpers xq_mark, xq_rd, xq_pr, xi_aux) and sec_idekirq.inc (whose /IDEKI
 * gains the DG kind under LGF: EXECUTE DEVICE DIAGNOSTIC, todo/capture-pending/ata-execute-diagnostic.md).
 *
 *   XE10F /XPBANK   0x0430/0x0435 against the IDE bank select 0x0432 (docs/probes/XUNI-XE10-decode.txt):
 *                   as found, then 0x0432 <- 00, 01, 00, 01, then the as-found byte, each followed by
 *                   two reads of 0x0430 and of 0x0435 (xi_aux's AUX row); IF = 0 from the write to the
 *                   reads, so no interrupt runs with a bank DOS did not leave.
 *   XE10F /BOOTRD   the boot-sector probe's stash (tools/hwprobe/bootprb/bootprb.s): graphics VRAM
 *                   plane B A800:7F80 "XBP1", the boot count, four 16-byte records (R1-R3 the first
 *                   three passes, R4 the latest); one X line per record written, then the signature cleared (a later boot without the floppy
 *                   then reads NONE).
 *
 * Row: `X XPBANK <tag> p430=a,b p435=a,b` (tags AF0, B00, B01, B02, B03, REST; a B line's w432=
 * is the byte written), `X BOOTRD R<n> a460= a466=a,b a468=a,b a46a=a,b p430=a,b p435= p432= f0=
 * a46a_w=, a46a_rb=, a468_rb=` (bootprb.s's record order).
 */
    .equ BP_SIG, 0x31504258             /* "XBP1" */
    .equ BP_STASH, 0x7F80
    .equ BP_REC, 0x7F90

tc_xpbank:  .asciz "W: 0432 (00, 01, 00, 01, then as found; IF = 0 until put back)"
tc_bootrd:  .asciz "W: A800:7F80 (the stash signature, cleared after the read)"
nm_xpbank:  .asciz "XPBANK"
nm_bootrd:  .asciz "BOOTRD"
xu_t_af0:   .asciz "AF0"
xu_t_rest:  .asciz "REST"
xu_t_none:  .asciz "NONE"
xu_t_cnt:   .asciz "STASH"
xu_k_w432:  .asciz "w432"
xu_k_n:     .asciz "n"
xu_k_vals:  .word xu_k_a460, 1, xu_k_a466, 2, xu_k_a468, 2, xu_k_a46a, 2, xu_k_p430, 2
            .word xu_k_p435, 1, xu_k_p432, 1, xu_k_f0, 1, xu_k_aw, 1, xu_k_arb, 1, xu_k_a8rb, 1, 0
xu_k_a460:  .asciz "a460"
xu_k_a466:  .asciz "a466"
xu_k_a468:  .asciz "a468"
xu_k_a46a:  .asciz "a46a"
xu_k_p430:  .asciz "p430"
xu_k_p435:  .asciz "p435"
xu_k_p432:  .asciz "p432"
xu_k_f0:    .asciz "f0"
xu_k_aw:    .asciz "a46a_w"
xu_k_arb:   .asciz "a46a_rb"
xu_k_a8rb:  .asciz "a468_rb"
xu_btag:    .asciz "B0x"
xu_rtag:    .asciz "Rx"
xu_seq:     .byte 0x00, 0x01, 0x00, 0x01
xu_432:     .byte 0
xu_i:       .byte 0
xu_buf:     .space 16

/* ---------------------------------------------------------------- XPBANK */
sec_xpbank:
    mov     si, offset nm_xpbank
    mov     eax, WD_10S
    mov     bx, offset xu_bexit
    call    sec_begin
    mov     byte ptr [xq_wr], 0
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [xu_432], al
    mov     si, offset xu_t_af0
    call    xi_aux
    mov     byte ptr [xu_i], 0
1:  movzx   bx, byte ptr [xu_i]
    mov     al, byte ptr [xu_seq + bx]
    mov     byte ptr [xq_wr], 1
    mov     si, offset xu_btag
    mov     ah, byte ptr [xu_i]
    add     ah, '0'
    mov     byte ptr [xu_btag + 2], ah
    call    xu_bank
    inc     byte ptr [xu_i]
    cmp     byte ptr [xu_i], 4
    jb      1b
    mov     al, byte ptr [xu_432]
    mov     si, offset xu_t_rest
    call    xu_bank
    mov     byte ptr [xq_wr], 0
xu_bexit:
    call    sec_disarm
    cmp     byte ptr [xq_wr], 0
    je      1f
    mov     dx, 0x0432
    mov     al, byte ptr [xu_432]
    out     dx, al
1:  call    sec_end
    ret

/* xu_bank: AL = 0x0432 byte, SI = tag: the row mark (as-found bank selected), then under cli the
 * write and the reads, the as-found bank back before the line is printed */
xu_bank:
    push    ax
    mov     ax, 0x0432
    call    xq_mark
    pop     ax
    cli
    mov     dx, 0x0432
    out     dx, al
    mov     byte ptr [xu_buf+4], al
    mov     cx, 2
    mov     dx, 0x0430
    mov     di, offset xu_buf
    call    xq_rd
    mov     dx, 0x0435
    mov     di, offset xu_buf+2
    call    xq_rd
    mov     dx, 0x0432
    mov     al, byte ptr [xu_432]
    out     dx, al
    sti
    call    mk_x
    mov     al, byte ptr [xu_buf+4]
    mov     si, offset xu_k_w432
    call    mk_kx
    mov     cx, 2
    mov     si, offset xq_k_p430
    mov     bx, offset xu_buf
    call    xq_pr
    mov     si, offset xq_k_p435
    mov     bx, offset xu_buf+2
    call    xq_pr
    jmp     out_nl

/* ---------------------------------------------------------------- BOOTRD */
sec_bootrd:
    mov     si, offset nm_bootrd
    mov     eax, WD_10S
    mov     bx, offset xu_rexit
    call    sec_begin
    push    es
    mov     ax, 0xA800
    mov     es, ax
    cmp     dword ptr es:[BP_STASH], BP_SIG
    je      1f
    pop     es
    mov     si, offset xu_t_none
    call    mk_x
    call    out_nl
    jmp     xu_rexit
1:  movzx   ax, byte ptr es:[BP_STASH+4]
    pop     es
    mov     word ptr [xu_n], ax
    mov     si, offset xu_t_cnt
    call    mk_x
    mov     al, byte ptr [xu_n]
    mov     si, offset xu_k_n
    call    mk_kx
    call    out_nl
    mov     byte ptr [xu_i], 0
2:  movzx   ax, byte ptr [xu_i]
    cmp     ax, word ptr [xu_n]
    jae     5f
    cmp     al, 4
    jae     5f
    push    ds
    push    es
    push    ds
    pop     es
    mov     si, ax
    shl     si, 4
    add     si, BP_REC
    mov     di, offset xu_buf
    mov     ax, 0xA800
    mov     ds, ax
    mov     cx, 16
    rep     movsb
    pop     es
    pop     ds
    mov     al, byte ptr [xu_i]
    add     al, '1'
    mov     byte ptr [xu_rtag + 1], al
    mov     si, offset xu_rtag
    call    mk_x
    mov     bx, offset xu_k_vals
    mov     di, offset xu_buf
3:  mov     si, word ptr [bx]
    test    si, si
    jz      4f
    mov     cx, word ptr [bx+2]
    push    bx
    mov     bx, di
    call    xq_pr
    pop     bx
    add     di, cx
    add     bx, 4
    jmp     3b
4:  call    out_nl
    inc     byte ptr [xu_i]
    jmp     2b
5:  push    es
    mov     ax, 0xA800
    mov     es, ax
    mov     dword ptr es:[BP_STASH], 0
    pop     es
xu_rexit:
    call    sec_disarm
    call    sec_end
    ret
xu_n:       .word 0
