/* sec_rast2.inc - /RAST2 and /RSTV (XE10L.COM): raster rates, and the raster across a CPU reset.
 *
 *  F24   (K2.3) the as-found 24 kHz frame: 3 x 100 frames from a VSYNC rise, against the ARTIC
 *        and the PIT (unwrapped poll by poll): P RAST2 F24 (skipped when 0x09A8 bit 0 is set).
 *  H60, HA0 (K2.3) 128 windows of 16384 reads of 0x60 and of 0xA0: the run lengths of status
 *        bit 0 in reads (bins 1-63, 63 = 63 or more; a window's first run is not counted), and
 *        the windows' PIT counts (P RAST2 H60 reads= pit=; X RAST2 H60_1 / H60_0 bin:count).
 *  DRS   the period of status bit 0: 3 windows of 4096 status reads, each read stored (in al,
 *        dx; stosb) then a fixed spacing, interrupts off: 0-16 nops (cfg=N00-N16), an out to
 *        the I/O wait port 0x5F (F00), a second, unrecorded read of the same port (D00), a read
 *        of the slave's 0xA0 (S00), a read of the master PIC's IMR at 0x02 (I00), and 0xA0
 *        itself with no spacing (port=00A0). Per window: ARTIC and PIT counts, the bit-0
 *        transitions, the first 16 status bytes and the run histograms (X RAST2 DRS cfg= w=
 *        port= ph= ... h1= h0=); ph=1 repeats N00 and D00 after CSRR. The Xe10's 0x60 bit 0
 *        was set in exactly half of 0x200000 reads
 *        (docs/probes/GDC.TXT:136 "bit00 count=00100000").
 *  CSRR  (K2.3) the master's CSRR (0xE0): 8 status/data read pairs straight after the command,
 *        16 status reads after them, then the same with DATA READY polled before each read
 *        (X RAST2 CSRR_RAW / CSRR_POLL). Five bytes read 00 00 00 FF FF on the machine
 *        (docs/probes/KIT2-XE10-TXTMODE.TXT:8).
 *  F48   (K2.5) INT 18h AH=30h AL=0C BH=31 (the 640x480 block the Windows 95 PC-9821 driver
 *        sets, sec_rdlat.inc) with the 256-colour mode on: 3 x 100 frames (P RAST2 F48); then
 *        the 31 kHz 640x400 block (BH=2x) once as a control (P RAST2 F31). NP2kai bios/bios18.c
 *        gives the 640x480 block 525 lines.
 * /RSTV (K2.12): 20 CPU-only resets (SHUT0 cleared through 0x37 <- 0E, then out 0xF0) returning
 *        through the SS:SP at 0000:0404, as RSTDTR (tools/hwprobe/rstdtr/rstdtr.s, run on the
 *        machine: docs/probes/KIT2-XE10-RSTDTR.TXT), each started trial x 271 ARTIC ticks after
 *        a VSYNC rise: the ticks from that rise to the reset (ph), from the reset to the landing
 *        (land) and to the first VSYNC rise after it (first): X RSTV RST. The POST path (the
 *        0x0534 reboot) is not timed.
 * RESTORE: /RAST2 AH=30h with the as-found AL/BH and AH=0Ch, the 256-colour mode off; /RSTV
 * IDTR, GDTR, CR0, both 8259 masks, port 0x35 (written only when it changed) and A20 after each
 * reset, the dword at 0000:0404 after the last.
 */

tg_rf24:    .asciz "F24"
tg_rf48:    .asciz "F48"
tg_rf31:    .asciz "F31"
tg_rh60:    .asciz "H60"
tg_rha0:    .asciz "HA0"
tg_rcsrr:   .asciz "CSRR"
tg_rrst:    .asciz "RST"
md_r48:     .asciz "48"
md_r31:     .asciz "31"
rs_r24:     .asciz "not_24k"
rs_rm48:    .asciz "mode48"
rs_rm31:    .asciz "mode31"
n_r404:     .asciz "BDA0404"
tl_rast2:   .word 0
tc_rast2:   .asciz "0x5F(wait port, DRS F00) 0x62(CSRR E0) INT18h AH=30/31/0C then as found 0x6A=01/07,21,06/07,20,06 E0004/E0006=0"
nm_rast2:   .asciz "RAST2"
tl_rstv:    .word 0
tc_rstv:    .asciz "0x37=0E(SHUT0) 0xF0(CPU reset) x20 0000:0404(restored) IDTR GDTR CR0 IMR 0x35(if changed) A20(restored)"
nm_rstv:    .asciz "RSTV"

r2_f3:
1:  push    cx
    mov     cx, 100
    call    vc_frames
    pop     cx
    loop    1b
    ret

r2_hist:
    pushad
    mov     word ptr [r2_tag], si
    mov     word ptr [r2_port], dx
    mov     ax, 0xFFFF
    call    row_mark
    push    es
    push    cs
    pop     es
    mov     di, SECBUF
    xor     eax, eax
    mov     cx, 128
    rep     stosd
    pop     es
    mov     dword ptr [r2_pit], 0
    mov     word ptr [r2_w], 128
1:  cli
    call    pit_read
    mov     word ptr [r2_p0], ax
    mov     dx, word ptr [r2_port]
    mov     byte ptr [r2_first], 1
    in      al, dx
    and     al, 1
    mov     ah, al
    xor     edi, edi
    mov     ecx, 16384
2:  in      al, dx
    and     al, 1
    cmp     al, ah
    jne     3f
    inc     edi
    dec     ecx
    jnz     2b
    jmp     5f
3:  cmp     byte ptr [r2_first], 0
    jne     4f
    mov     ebx, edi
    inc     ebx
    cmp     ebx, 63
    jbe     31f
    mov     ebx, 63
31: test    ah, ah
    jz      32f
    add     bx, 64
32: shl     bx, 2
    inc     dword ptr [SECBUF + bx]
4:  mov     byte ptr [r2_first], 0
    mov     ah, al
    xor     edi, edi
    dec     ecx
    jnz     2b
5:  call    pit_read
    movzx   edx, ax
    movzx   eax, word ptr [r2_p0]
    call    pit_sub
    add     dword ptr [r2_pit], eax
    sti
    dec     word ptr [r2_w]
    jnz     1b
    mov     si, offset k_P
    call    row_start
    mov     si, word ptr [r2_tag]
    call    out_s
    PS      " reads=2097152 pit="
    mov     eax, dword ptr [r2_pit]
    call    out_d
    call    out_nl
    mov     cx, 1
6:  mov     si, offset k_X
    call    row_start
    mov     si, word ptr [r2_tag]
    call    out_s
    mov     al, '_'
    call    out_c
    mov     al, cl
    call    out_nib
    mov     bx, cx
    shl     bx, 8
    add     bx, SECBUF
    xor     di, di
7:  mov     eax, dword ptr [bx]
    test    eax, eax
    jz      8f
    call    out_sp
    push    eax
    movzx   eax, di
    call    out_d
    mov     al, ':'
    call    out_c
    pop     eax
    call    out_d
8:  add     bx, 4
    inc     di
    cmp     di, 64
    jb      7b
    call    out_nl
    dec     cx
    jns     6b
    popad
    ret

/* DRS: the status-read spacing stubs; each ends at r2_cont. */
r2_s5f: out     0x5F, al
        jmp     r2_cont
r2_sdd: in      al, dx
        jmp     r2_cont
r2_sa0: in      al, 0xA0
        jmp     r2_cont
r2_si2: in      al, 0x02
        jmp     r2_cont
r2_sled:
    .rept 16
        nop
    .endr
r2_sle: jmp     r2_cont

/* r2_dwin: one window of R2_N reads of [r2_port] into buf_seg:0, [r2_stub] after each */
    .equ R2_N, 4096
r2_dwin:
    pushad
    push    es
    mov     es, word ptr [buf_seg]
    cli
    call    artic_read
    mov     dword ptr [r2_tv], eax
    call    pit_read
    mov     word ptr [r2_p0], ax
    mov     dx, word ptr [r2_port]
    mov     si, word ptr [r2_stub]
    xor     di, di
    mov     cx, R2_N
    cld
    jmp     r2_dl
    .p2align 4
r2_dl:  in      al, dx
    stosb
    jmp     si
r2_cont:
    dec     cx
    jnz     r2_dl
    call    pit_read
    mov     bx, ax
    call    artic_read
    sti
    sub     eax, dword ptr [r2_tv]
    and     eax, 0x00FFFFFF
    mov     dword ptr [r2_tr], eax
    movzx   edx, bx
    movzx   eax, word ptr [r2_p0]
    call    pit_sub
    mov     dword ptr [r2_pit], eax
    pop     es
    popad
    ret

/* r2_dhist: the window's bit-0 runs into SECBUF (as r2_hist), transitions to [r2_dtr] */
r2_dhist:
    pushad
    push    ds
    push    es
    push    fs
    push    cs
    pop     es
    mov     di, SECBUF
    xor     eax, eax
    mov     cx, 128
    cld
    rep     stosd
    mov     dword ptr [r2_dtr], 0
    mov     fs, word ptr [buf_seg]
    xor     si, si
    mov     al, byte ptr fs:[si]
    and     al, 1
    mov     ah, al
    mov     byte ptr [r2_first], 1
    xor     edi, edi
    mov     cx, R2_N - 1
2:  inc     si
    mov     al, byte ptr fs:[si]
    and     al, 1
    cmp     al, ah
    jne     3f
    inc     edi
    dec     cx
    jnz     2b
    jmp     5f
3:  inc     dword ptr [r2_dtr]
    cmp     byte ptr [r2_first], 0
    jne     4f
    mov     ebx, edi
    inc     ebx
    cmp     ebx, 63
    jbe     31f
    mov     ebx, 63
31: test    ah, ah
    jz      32f
    add     bx, 64
32: shl     bx, 2
    inc     dword ptr [SECBUF + bx]
4:  mov     byte ptr [r2_first], 0
    mov     ah, al
    xor     edi, edi
    dec     cx
    jnz     2b
5:  pop     fs
    pop     es
    pop     ds
    popad
    ret

/* r2_dbins: CX = 1 (bit-0 high runs) or 0 -> ` h<cx>=len:count,...` */
r2_dbins:
    pushad
    PS      " h"
    mov     al, cl
    call    out_nib
    mov     al, '='
    call    out_c
    mov     bx, cx
    shl     bx, 8
    add     bx, SECBUF
    xor     di, di
    xor     dx, dx
7:  mov     eax, dword ptr [bx]
    test    eax, eax
    jz      8f
    test    dx, dx
    jz      71f
    push    ax
    mov     al, ','
    call    out_c
    pop     ax
71: inc     dx
    push    eax
    movzx   eax, di
    call    out_d
    mov     al, ':'
    call    out_c
    pop     eax
    call    out_d
8:  add     bx, 4
    inc     di
    cmp     di, 64
    jb      7b
    test    dx, dx
    jnz     9f
    mov     al, '-'
    call    out_c
9:  popad
    ret

/* r2_drs: SI = a config list (kind, n, port; kind 0 nops, 1 0x5F, 2 a second read, 3 0xA0, 4 0x02;
 * 0xFFFF ends), AL = ph */
r2_drs:
    mov     byte ptr [r2_ph], al
1:  cmp     word ptr [si], 0xFFFF
    jne     2f
    ret
2:  mov     al, byte ptr [si]
    mov     byte ptr [r2_dk], al
    mov     al, byte ptr [si+1]
    mov     byte ptr [r2_dn], al
    mov     ax, word ptr [si+2]
    mov     word ptr [r2_port], ax
    movzx   bx, byte ptr [r2_dk]
    shl     bx, 1
    mov     ax, word ptr [r2_dstub + bx]
    cmp     byte ptr [r2_dk], 0
    jne     3f
    movzx   bx, byte ptr [r2_dn]
    sub     ax, bx
3:  mov     word ptr [r2_stub], ax
    push    si
    call    vc_rearm
    mov     si, offset tg_rdrs
    mov     ax, word ptr [r2_port]
    call    row_mark
    mov     word ptr [r2_wi], 0
4:  call    r2_dwin
    call    r2_dhist
    mov     si, offset k_X
    call    row_start
    PS      "DRS cfg="
    movzx   bx, byte ptr [r2_dk]
    mov     al, byte ptr [r2_dlet + bx]
    call    out_c
    movzx   ax, byte ptr [r2_dn]
    mov     bl, 10
    div     bl
    push    ax
    call    out_nib
    pop     ax
    mov     al, ah
    call    out_nib
    PS      " w="
    mov     ax, word ptr [r2_wi]
    call    out_nib
    PS      " port="
    mov     ax, word ptr [r2_port]
    call    out_x4
    PS      " ph="
    mov     al, byte ptr [r2_ph]
    call    out_nib
    PS      " reads=4096 art="
    mov     eax, dword ptr [r2_tr]
    call    out_d
    PS      " pit="
    mov     eax, dword ptr [r2_pit]
    call    out_d
    PS      " tr="
    mov     eax, dword ptr [r2_dtr]
    call    out_d
    PS      " raw="
    push    es
    mov     es, word ptr [buf_seg]
    xor     bx, bx
5:  mov     al, byte ptr es:[bx]
    call    out_x2
    inc     bx
    cmp     bx, 16
    jb      5b
    pop     es
    mov     cx, 1
    call    r2_dbins
    xor     cx, cx
    call    r2_dbins
    call    out_nl
    inc     word ptr [r2_wi]
    cmp     word ptr [r2_wi], 3
    jb      4b
    pop     si
    add     si, 4
    jmp     1b

r2_dlet:    .ascii "NFDSI"
    .p2align 1
r2_dstub:   .word r2_sle, r2_s5f, r2_sdd, r2_sa0, r2_si2
r2_dpre:
    .irp n, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16
    .byte   0, \n
    .word   0x60
    .endr
    .byte   1, 0
    .word   0x60
    .byte   2, 0
    .word   0x60
    .byte   3, 0
    .word   0x60
    .byte   4, 0
    .word   0x60
    .byte   0, 0
    .word   0xA0
    .word   0xFFFF
r2_dpost:
    .byte   0, 0
    .word   0x60
    .byte   2, 0
    .word   0x60
    .word   0xFFFF
tg_rdrs:    .asciz "DRS"
rs_rbuf:    .asciz "nobuffer"

r2_csrr:
    mov     si, offset tg_rcsrr
    mov     ax, 0x62
    call    row_mark
    cli
    mov     dx, 0x60
    call    vc_gidle
    mov     al, 0xE0
    out     0x62, al
    xor     bx, bx
1:  in      al, 0x60
    mov     byte ptr [r2_b + bx], al
    in      al, 0x62
    mov     byte ptr [r2_b + 8 + bx], al
    inc     bx
    cmp     bx, 8
    jb      1b
    xor     bx, bx
2:  in      al, 0x60
    mov     byte ptr [r2_b + 16 + bx], al
    inc     bx
    cmp     bx, 16
    jb      2b
    sti
    mov     si, offset k_X
    call    row_start
    PS      "CSRR_RAW st="
    xor     bx, bx
3:  mov     al, byte ptr [r2_b + bx]
    call    vc_x2s
    inc     bx
    cmp     bx, 8
    jb      3b
    PS      "d="
4:  mov     al, byte ptr [r2_b + bx]
    call    vc_x2s
    inc     bx
    cmp     bx, 16
    jb      4b
    PS      "post="
5:  mov     al, byte ptr [r2_b + bx]
    call    vc_x2s
    inc     bx
    cmp     bx, 32
    jb      5b
    call    out_nl
    cli
    mov     dx, 0x60
    call    vc_gidle
    mov     al, 0xE0
    out     0x62, al
    xor     bx, bx
6:  xor     cx, cx
7:  in      al, 0x60
    test    al, 0x01
    jnz     8f
    inc     cx
    cmp     cx, 1000
    jb      7b
8:  mov     byte ptr [r2_b + bx], al
    mov     di, bx
    shl     di, 1
    mov     word ptr [r2_n + di], cx
    in      al, 0x62
    mov     byte ptr [r2_b + 8 + bx], al
    inc     bx
    cmp     bx, 7
    jb      6b
    sti
    mov     si, offset k_X
    call    row_start
    PS      "CSRR_POLL"
    xor     bx, bx
9:  PS      " "
    mov     al, byte ptr [r2_b + 8 + bx]
    call    out_x2
    mov     al, '/'
    call    out_c
    mov     al, byte ptr [r2_b + bx]
    call    out_x2
    mov     al, '/'
    call    out_c
    mov     di, bx
    shl     di, 1
    movzx   eax, word ptr [r2_n + di]
    call    out_d
    inc     bx
    cmp     bx, 7
    jb      9b
    jmp     out_nl

r2_trial:
    pushad
    push    ds
    push    es
    push    fs
    push    gs
    cli
    .byte   0x66
    sidt    [r2_idt]
    .byte   0x66
    sgdt    [r2_gdt]
    mov     eax, cr0
    mov     dword ptr [r2_cr0], eax
    in      al, 0x02
    mov     byte ptr [r2_imrm], al
    in      al, 0x0A
    mov     byte ptr [r2_imrs], al
    in      al, 0x35
    mov     byte ptr [r2_pc], al
    call    r2_a20t
    mov     byte ptr [r2_a20], al
    mov     word ptr [r2_ss], ss
    mov     word ptr [r2_sp], sp
    mov     word ptr [r2_lstk], offset r2_land
    mov     word ptr [r2_lstk + 2], cs
    push    ds
    xor     ax, ax
    mov     ds, ax
    mov     word ptr [0x0404], offset r2_lstk
    mov     ax, cs
    mov     word ptr [0x0406], ax
    pop     ds
    call    vc_rise
    call    artic_read
    mov     dword ptr [r2_tv], eax
    mov     eax, dword ptr [r2_dly]
    call    vc_wait
    call    artic_read
    mov     dword ptr [r2_tr], eax
    mov     al, 0x0E
    out     0x37, al
    out     0xF0, al
1:  jmp     1b
r2_land:
    call    artic_read
    mov     dword ptr cs:[r2_tl], eax
    mov     ax, cs
    mov     ds, ax
    mov     es, ax
    mov     ss, word ptr [r2_ss]
    mov     sp, word ptr [r2_sp]
    .byte   0x66
    lidt    [r2_idt]
    .byte   0x66
    lgdt    [r2_gdt]
    mov     eax, dword ptr [r2_cr0]
    mov     cr0, eax
    mov     al, byte ptr [r2_imrm]
    out     0x02, al
    mov     al, byte ptr [r2_imrs]
    out     0x0A, al
    in      al, 0x35
    mov     byte ptr [r2_pcn], al
    cmp     al, byte ptr [r2_pc]
    je      2f
    mov     al, byte ptr [r2_pc]
    out     0x35, al
2:  cmp     byte ptr [r2_a20], 0
    je      3f
    call    r2_a20t
    test    al, al
    jnz     3f
    out     0xF2, al
3:  call    vc_rise
    call    artic_read
    mov     dword ptr [r2_t1], eax
    sti
    pop     gs
    pop     fs
    pop     es
    pop     ds
    popad
    ret

r2_a20t:
    push    bx
    push    ds
    push    es
    xor     ax, ax
    mov     ds, ax
    mov     bl, byte ptr [0x0500]
    mov     ax, 0xFFFF
    mov     es, ax
    mov     al, bl
    not     al
    mov     byte ptr [0x0500], al
    cmp     al, byte ptr es:[0x0510]
    mov     byte ptr [0x0500], bl
    setne   al
    pop     es
    pop     ds
    pop     bx
    ret

r2_rst:
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr es:[0x0404]
    mov     dword ptr [r2_b404], eax
    pop     es
    mov     byte ptr [r2_rs], 1
    xor     cx, cx
1:  mov     si, offset tg_rrst
    mov     ax, 0xF0
    call    row_mark
    movzx   eax, cx
    imul    eax, eax, 271
    mov     dword ptr [r2_dly], eax
    call    r2_trial
    mov     si, offset k_X
    call    row_start
    PS      "RST i="
    movzx   eax, cx
    call    out_d
    PS      " dly="
    mov     eax, dword ptr [r2_dly]
    call    out_d
    PS      " ph="
    mov     eax, dword ptr [r2_tr]
    sub     eax, dword ptr [r2_tv]
    and     eax, 0x00FFFFFF
    call    out_d
    PS      " land="
    mov     eax, dword ptr [r2_tl]
    sub     eax, dword ptr [r2_tr]
    and     eax, 0x00FFFFFF
    call    out_d
    PS      " first="
    mov     eax, dword ptr [r2_t1]
    sub     eax, dword ptr [r2_tr]
    and     eax, 0x00FFFFFF
    call    out_d
    PS      " p35="
    mov     al, byte ptr [r2_pc]
    call    out_x2
    mov     al, '/'
    call    out_c
    mov     al, byte ptr [r2_pcn]
    call    out_x2
    call    out_nl
    call    vc_rearm
    inc     cx
    cmp     cx, 20
    jb      1b
    ret

sec_rstv:
    mov     si, offset nm_rstv
    mov     eax, WD_20S
    mov     bx, offset rstv_exit
    call    sec_begin
    mov     byte ptr [r2_rs], 0
    cmp     byte ptr [v86], 0
    jne     rstv_exit
    call    r2_rst
rstv_exit:
    call    sec_disarm
    call    r2_b404rs
    call    sec_end
    ret

r2_b404rs:
    cmp     byte ptr [r2_rs], 0
    je      1f
    mov     byte ptr [r2_rs], 0
    push    es
    xor     ax, ax
    mov     es, ax
    mov     eax, dword ptr [r2_b404]
    mov     dword ptr es:[0x0404], eax
    mov     edx, dword ptr es:[0x0404]
    pop     es
    mov     si, offset n_r404
    mov     cx, 0x0008
    mov     bl, 3
    call    rs_line
1:  ret

sec_rast2:
    mov     si, offset nm_rast2
    mov     eax, WD_20S
    mov     bx, offset rast2_exit
    call    sec_begin
    mov     byte ptr [r2_pgt], 0
    mov     byte ptr [vc_msw], 0
    mov     byte ptr [vc_pg], 0
    mov     byte ptr [vc_q9late], 1
    call    vc_msave
    mov     si, offset k_STATE
    call    info_start
    PS      "as_found"
    call    vc_mstate
    call    out_nl
    test    byte ptr [vc_p9a8], 1
    jz      1f
    mov     si, offset rs_r24
    call    skip_line
    jmp     2f
1:  mov     si, offset tg_rf24
    mov     cx, 3
    call    r2_f3
2:  call    vc_rearm
    mov     dx, 0x60
    mov     si, offset tg_rh60
    call    r2_hist
    call    vc_rearm
    mov     dx, 0xA0
    mov     si, offset tg_rha0
    call    r2_hist
    cmp     word ptr [buf_seg], 0
    jne     31f
    mov     si, offset rs_rbuf
    call    skip_line
    jmp     32f
31: mov     si, offset r2_dpre
    mov     al, 0
    call    r2_drs
32: call    vc_rearm
    call    r2_csrr
    cmp     word ptr [buf_seg], 0
    je      33f
    mov     si, offset r2_dpost
    mov     al, 1
    call    r2_drs
33: call    vc_rearm
    cmp     word ptr [vc_al], 0xFFFF
    jne     4f
    mov     si, offset rs_vnoah31
    call    skip_line
    jmp     rast2_exit
4:  mov     byte ptr [r2_pgt], 1
    mov     al, 0x0C
    mov     bh, 0x31
    mov     si, offset md_r48
    call    vc_mset
    jnc     5f
    mov     si, offset rs_rm48
    call    skip_line
    jmp     6f
5:  call    vc_pgon
    mov     si, offset tg_rf48
    mov     cx, 3
    call    r2_f3
6:  call    vc_rearm
    call    vc_pgoff
    mov     byte ptr [r2_pgt], 0
    mov     al, 0x0C
    mov     bh, byte ptr [vc_bh0]
    and     bh, 0x01
    or      bh, 0x20
    mov     si, offset md_r31
    call    vc_mset
    jnc     7f
    mov     si, offset rs_rm31
    call    skip_line
    jmp     rast2_exit
7:  mov     si, offset tg_rf31
    mov     cx, 1
    call    r2_f3
rast2_exit:
    call    sec_disarm
    mov     byte ptr [vc_q9late], 1
    call    vc_mrest
    cmp     byte ptr [r2_pgt], 0
    je      2f
    mov     byte ptr [r2_pgt], 0
    call    vc_pgoff
2:  mov     byte ptr [vc_q9late], 0
    call    vc_q9chk
    call    sec_end
    ret

    VARS
    .p2align 2
r2_idt:     .space 8
r2_gdt:     .space 8
r2_cr0:     .long 0
r2_tv:      .long 0
r2_tr:      .long 0
r2_tl:      .long 0
r2_t1:      .long 0
r2_dly:     .long 0
r2_pit:     .long 0
r2_b404:    .long 0
r2_b:       .space 32
r2_n:       .space 16
r2_dtr:     .long 0
r2_tag:     .word 0
r2_port:    .word 0
r2_stub:    .word 0
r2_wi:      .word 0
r2_w:       .word 0
r2_p0:      .word 0
r2_ss:      .word 0
r2_sp:      .word 0
r2_imrm:    .byte 0
r2_imrs:    .byte 0
r2_pc:      .byte 0
r2_pcn:     .byte 0
r2_a20:     .byte 0
r2_first:   .byte 0
r2_dk:      .byte 0
r2_dn:      .byte 0
r2_ph:      .byte 0
r2_rs:      .byte 0
r2_pgt:     .byte 0
    .p2align 1
            .space 64
r2_lstk:    .word 0, 0
            .space 16
    ENDVARS
