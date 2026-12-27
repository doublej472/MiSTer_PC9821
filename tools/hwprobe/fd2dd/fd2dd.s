/* fd2dd.s - a 2DD format, write and read on 2HD media in floppy drive 1, through the DISK BIOS.
 * DESTROYS the disk in drive 1: run it only on a scratch 2HD disk. Attended (FD session).
 *
 * THE QUESTION (the answer: docs/probes/FD2DD-XE10.TXT). Does the Xe10's drive take a 2DD format
 * on 2HD media, at which physical cylinders does it land (the same ones, or every other one), and does it
 * read back in 2DD mode and in 2HD mode?
 *
 * THE MODES. DA/UA 0x90 is the 1 MB interface in 2HD mode, DA/UA 0x10 the same interface in 2DD mode
 * (NP2kai bios/bios1b.c `case 0x10: ret_ah = fdd_operate(1, 0, FALSE);`, and setfdcmode stores the type
 * in port 0xBE: bit 1 set for 2HD, clear for 2DD). The NP2kai BIOS steps twice per cylinder in that mode
 * when 0x0493 bit (4 + unit) is clear (`if (!(mem[fmode] & (0x10 << fdc.us))) { ndensity = TRUE;`,
 * biosfd_seek `track <<= 1;`). The format's SC comes from the BIOS's table for N (NP2kai
 * fdfmt_biospara; bios/fdfmt.h fdfmt2dd: MFM N=2 SC 9); BX, the ID list's length, may or may not count.
 *
 * THE STEPS (every line goes to stdout; the prompt to stderr):
 *   1. The operator confirms the scratch disk with Y; any other key stops before the disk is touched.
 *   2. STATE: ports 0x90, 0x94, 0xBE, 0x4BE and the BIOS bytes 0x493, 0x494, 0x5CA, 0x5CB.
 *   3. SENSE (INT 1Bh AH=04h and 84h) on DA/UA 0x90, 0x10, 0x30, 0x70.
 *   4. PREP in 2HD mode: cylinders 8-27 head 0 formatted 8 x 1024 with C = the cylinder, each READ ID.
 *   5. 2DD mode: cylinders 10 and 13 formatted with 8 IDs, 11 and 12 with 9 IDs (N2, C = the cylinder);
 *      every sector written with a pattern and read back; 12 READ IDs per cylinder; READ ID on 9, 14, 20.
 *   6. 2HD mode again: READ ID on cylinders 8-27. LOST lists the cylinders whose 2HD format the 2DD pass
 *      overwrote: 0A-0D for the same cylinders, 14 16 18 1A for every other one.
 *   7. SENSE DA/UA 0x90, so DOS finds the 2HD mode, and STATE.
 * Every wait is a DISK BIOS call, which ends on its own (no disk, no index, no ID); the program has no
 * loop without a count. An answer of 0x40 to the 2DD recalibrate prints SUP2DD=N and skips step 5.
 *
 * Build: make -C tools/hwprobe fd2dd/fd2dd.com
 * Run:   FD2DD > FD2DD.TXT     (the prompt still shows; RUNFD2DD.BAT)
 */
    .code16
    .intel_syntax noprefix
    .section .text
    .global _start

    .set CYL_LO, 8
    .set CYL_HI, 27
    .set DA2HD, 0x90
    .set DA2DD, 0x10

_start:
    mov     ax, cs
    mov     ds, ax
    mov     es, ax
    cld
    mov     dx, offset s_banner
    call    puts
    /* buffers at 0x4000 or 0x5000 of this segment, the one that crosses no 64 KiB DMA boundary */
    mov     ax, cs
    shl     ax, 4
    add     ax, 0x4000
    add     ax, 0x0800
    mov     bx, 0x4000
    jnc     1f
    mov     bx, 0x5000
1:  mov     [ids], bx
    lea     ax, [bx + 0x100]
    mov     [wbuf], ax
    lea     ax, [bx + 0x400]
    mov     [rbuf], ax

    mov     dx, offset s_warn
    call    eputs
    mov     ah, 0x08
    int     0x21
    or      al, 0x20
    cmp     al, 'y'
    je      2f
    mov     dx, offset s_cancel
    call    puts
    mov     ax, 0x4C03
    int     0x21
2:  mov     dx, offset s_boot
    call    state

    /* SENSE rows */
    mov     si, offset sensetab
3:  lodsw
    cmp     ax, 0xFFFF
    je      4f
    push    si
    call    sense_row
    pop     si
    jmp     3b
4:
    /* PREP: 2HD format 8 x 1024 on CYL_LO..CYL_HI, C = the cylinder */
    mov     al, DA2HD
    mov     dx, offset s_rec2hd
    call    recal
    mov     byte ptr [cyl], CYL_LO
5:  mov     al, [cyl]
    mov     ah, 3
    mov     cx, 8
    call    mkids
    mov     dx, offset s_prep
    call    puts
    mov     al, [cyl]
    call    puthex8
    mov     dx, offset s_fmt
    call    puts
    mov     ax, 0x5D00 | DA2HD
    mov     bx, 32
    mov     ch, 3
    call    format
    call    p_ahcf
    mov     al, DA2HD
    call    readid
    call    p_rid
    movzx   bx, byte ptr [cyl]
    call    isok
    mov     [prepok + bx], al
    call    putnl
    inc     byte ptr [cyl]
    cmp     byte ptr [cyl], CYL_HI
    jbe     5b

    /* 2DD */
    mov     al, DA2DD
    mov     dx, offset s_rec2dd
    call    recal
    cmp     byte ptr [r_ah], 0x40
    jne     6f
    mov     dx, offset s_sup_n
    call    puts
    jmp     back
6:  mov     dx, offset s_in2dd
    call    state
    mov     si, offset fmttab
7:  lodsw
    cmp     ax, 0xFFFF
    je      9f
    push    si
    mov     [cyl], al
    mov     [nids], ah
    call    dd_cyl
    pop     si
    jmp     7b
9:  mov     si, offset nbtab
10: lodsb
    cmp     al, 0xFF
    je      11f
    push    si
    mov     [cyl], al
    mov     byte ptr [nrid], 1
    call    dd_rids
    pop     si
    jmp     10b
11: mov     dx, offset s_sup_y
    call    puts

back:
    /* 2HD again: READ ID on CYL_LO..CYL_HI */
    mov     al, DA2HD
    mov     dx, offset s_rec2hd
    call    recal
    mov     dx, offset s_in2hd
    call    state
    mov     byte ptr [cyl], CYL_LO
12: mov     dx, offset s_hdrid
    call    puts
    mov     al, [cyl]
    call    puthex8
    mov     al, DA2HD
    call    readid
    call    p_rid
    call    putnl
    movzx   bx, byte ptr [cyl]
    call    isok
    cmp     byte ptr [prepok + bx], 1
    jne     13f
    test    al, al
    jnz     13f
    mov     byte ptr [lost + bx], 1
13: inc     byte ptr [cyl]
    cmp     byte ptr [cyl], CYL_HI
    jbe     12b
    mov     dx, offset s_lost
    call    puts
    mov     bx, CYL_LO
14: cmp     byte ptr [lost + bx], 1
    jne     15f
    mov     dl, ' '
    call    putc
    mov     al, bl
    call    puthex8
15: inc     bx
    cmp     bx, CYL_HI
    jbe     14b
    call    putnl

    mov     ax, 0x0400 | DA2HD
    call    sense_row
    mov     dx, offset s_end
    call    state
    mov     dx, offset s_done
    call    puts
    mov     ax, 0x4C00
    int     0x21

/* dd_cyl: 2DD format of [cyl] with [nids] IDs (N2), each sector written and read, then 12 READ IDs */
dd_cyl:
    mov     al, [cyl]
    mov     ah, 2
    mov     cx, 9
    call    mkids
    mov     dx, offset s_ddfmt
    call    puts
    mov     al, [cyl]
    call    puthex8
    mov     dx, offset s_idsn
    call    puts
    mov     al, [nids]
    call    puthex8
    movzx   bx, byte ptr [nids]
    shl     bx, 2
    mov     ax, 0x5D00 | DA2DD
    mov     ch, 2
    call    format
    call    p_ahcf
    call    putnl
    mov     byte ptr [rr], 1
1:  call    wfill
    mov     dx, offset s_ddwr
    call    puts
    mov     al, [cyl]
    call    puthex8
    mov     dx, offset s_r
    call    puts
    mov     al, [rr]
    call    puthex8
    mov     ah, 0x55
    mov     bp, [wbuf]
    call    rw
    call    p_ahcf
    /* the read buffer is cleared, then read */
    mov     di, [rbuf]
    mov     cx, 512
    xor     al, al
    rep     stosb
    mov     dx, offset s_rd
    call    puts
    mov     ah, 0x56
    mov     bp, [rbuf]
    call    rw
    call    p_ahcf
    mov     si, [wbuf]
    mov     di, [rbuf]
    mov     cx, 512
    repe    cmpsb
    mov     dx, offset s_eqy
    je      2f
    mov     dx, offset s_eqn
2:  call    puts
    inc     byte ptr [rr]
    mov     al, [rr]
    cmp     al, [nids]
    jbe     1b
    mov     byte ptr [nrid], 12
    /* fall through */
/* dd_rids: [nrid] READ IDs on [cyl] in 2DD mode, one line */
dd_rids:
    mov     dx, offset s_ddrid
    call    puts
    mov     al, [cyl]
    call    puthex8
    mov     dl, ':'
    call    putc
1:  mov     al, DA2DD
    call    readid
    call    p_rid
    dec     byte ptr [nrid]
    jnz     1b
    call    putnl
    ret

/* rw: AH = READ/WRITE command, BP = buffer: one 512-byte sector [rr] of [cyl] head 0 in 2DD mode */
rw:
    mov     al, DA2DD
    mov     bx, 512
    mov     ch, 2
    mov     cl, [cyl]
    xor     dh, dh
    mov     dl, [rr]
    jmp     bios

/* wfill: the write buffer's byte i = cyl * 31 + R * 7 + i */
wfill:
    mov     di, [wbuf]
    mov     al, [cyl]
    mov     ah, 31
    mul     ah
    mov     bl, [rr]
    shl     bl, 3
    sub     bl, [rr]
    add     al, bl
    mov     cx, 512
1:  stosb
    inc     al
    loop    1b
    ret

/* mkids: 9 entries max: CX IDs C = AL, H = 0, R = 1.., N = AH at [ids] */
mkids:
    mov     di, [ids]
    mov     bl, 1
1:  stosb
    push    ax
    xor     al, al
    stosb
    mov     al, bl
    stosb
    pop     ax
    xchg    al, ah
    stosb
    xchg    al, ah
    inc     bl
    loop    1b
    ret

/* format: AX = 0x5D00 | DA, BX = list bytes, CH = N; C = [cyl], H 0, fill 0xE5 */
format:
    mov     cl, [cyl]
    xor     dh, dh
    mov     dl, 0xE5
    mov     bp, [ids]
    jmp     bios

/* readid: AL = DA: READ ID (seek to [cyl] first), head 0 */
readid:
    mov     ah, 0x5A
    mov     cl, [cyl]
    xor     dh, dh
    jmp     bios

/* recal: AL = DA, DX = label: RECALIBRATE, "label AH=xx CF=n" */
recal:
    push    ax
    call    puts
    pop     ax
    mov     ah, 0x07
    call    bios
    call    p_ahcf
    call    putnl
    ret

/* sense_row: AL = DA, AH = 04 or 84 */
sense_row:
    push    ax
    mov     dx, offset s_sense
    call    puts
    call    puthex8
    mov     dx, offset s_cmd
    call    puts
    mov     al, ah
    call    puthex8
    pop     ax
    call    bios
    call    p_ahcf
    call    putnl
    ret

/* bios: INT 1Bh with ES = CS; the answer in r_ah, r_cf and the returned C H R N */
bios:
    push    es
    push    cs
    pop     es
    int     0x1B
    pop     es
    pushf
    push    cs
    pop     ds
    mov     [r_ah], ah
    mov     [r_c], cl
    mov     [r_h], dh
    mov     [r_r], dl
    mov     [r_n], ch
    pop     ax
    and     al, 1
    mov     [r_cf], al
    ret

/* isok: AL = 1 when CF was clear and AH's high nibble is 0 */
isok:
    xor     al, al
    cmp     byte ptr [r_cf], 0
    jne     1f
    test    byte ptr [r_ah], 0xF0
    jnz     1f
    inc     al
1:  ret

p_ahcf:
    mov     dx, offset s_ah
    call    puts
    mov     al, [r_ah]
    call    puthex8
    mov     dx, offset s_cf
    call    puts
    mov     al, [r_cf]
    call    puthexdig
    ret

/* p_rid: " xx/CCHHRRNN" (AH, then the ID) or " xx/-" when the READ ID failed */
p_rid:
    mov     dl, ' '
    call    putc
    mov     al, [r_ah]
    call    puthex8
    mov     dl, '/'
    call    putc
    call    isok
    test    al, al
    jnz     1f
    mov     dl, '-'
    jmp     putc
1:  mov     al, [r_c]
    call    puthex8
    mov     al, [r_h]
    call    puthex8
    mov     al, [r_r]
    call    puthex8
    mov     al, [r_n]
    jmp     puthex8

/* state: DX = label; the ports and BIOS bytes on one line */
state:
    call    puts
    mov     si, offset porttab
1:  lodsw
    cmp     ax, 0xFFFF
    je      2f
    push    ax
    mov     dl, ' '
    call    putc
    call    puthex16
    mov     dl, '='
    call    putc
    pop     dx
    in      al, dx
    call    puthex8
    jmp     1b
2:  lodsw
    cmp     ax, 0xFFFF
    je      3f
    push    ax
    mov     dl, ' '
    call    putc
    call    puthex16
    mov     dl, '='
    call    putc
    pop     bx
    push    ds
    xor     ax, ax
    mov     ds, ax
    mov     al, [bx]
    pop     ds
    call    puthex8
    jmp     2b
3:  call    putnl
    ret

putc:                           /* DL */
    push    ax
    mov     ah, 0x02
    int     0x21
    pop     ax
    ret
puts:                           /* DX = '$'-terminated */
    push    ax
    mov     ah, 0x09
    int     0x21
    pop     ax
    ret
eputs:                          /* DX = '$'-terminated, to stderr */
    push    ax
    push    bx
    push    cx
    push    di
    mov     di, dx
    xor     cx, cx
1:  cmp     byte ptr [di], '$'
    je      2f
    inc     di
    inc     cx
    jmp     1b
2:  mov     bx, 2
    mov     ah, 0x40
    int     0x21
    pop     di
    pop     cx
    pop     bx
    pop     ax
    ret
putnl:
    push    dx
    mov     dl, 13
    call    putc
    mov     dl, 10
    call    putc
    pop     dx
    ret
puthexdig:
    push    ax
    push    dx
    and     al, 0x0F
    add     al, '0'
    cmp     al, '9'
    jbe     1f
    add     al, 7
1:  mov     dl, al
    call    putc
    pop     dx
    pop     ax
    ret
puthex8:
    push    ax
    push    ax
    shr     al, 4
    call    puthexdig
    pop     ax
    call    puthexdig
    pop     ax
    ret
puthex16:
    push    ax
    mov     al, ah
    call    puthex8
    pop     ax
    call    puthex8
    ret

s_banner:   .ascii "FD2DD 2DD format on 2HD media, drive 1 (tools/hwprobe/fd2dd)\r\n$"
s_warn:     .ascii "FD2DD ERASES THE DISK IN FLOPPY DRIVE 1. Insert a scratch 2HD disk, then press Y\r\n(any other key stops with nothing written): $"
s_cancel:   .ascii "CANCELLED: nothing written\r\n$"
s_boot:     .ascii "STATE start$"
s_in2dd:    .ascii "STATE 2dd$"
s_in2hd:    .ascii "STATE 2hd-again$"
s_end:      .ascii "STATE end$"
s_sense:    .ascii "SENSE DA=$"
s_cmd:      .ascii " CMD=$"
s_ah:       .ascii " AH=$"
s_cf:       .ascii " CF=$"
s_rec2hd:   .ascii "RECAL DA=90$"
s_rec2dd:   .ascii "RECAL DA=10$"
s_prep:     .ascii "PREP C=$"
s_fmt:      .ascii " FMT$"
s_ddfmt:    .ascii "2DD FMT C=$"
s_idsn:     .ascii " IDS=$"
s_ddwr:     .ascii "2DD WR C=$"
s_r:        .ascii " R=$"
s_rd:       .ascii " RD$"
s_eqy:      .ascii " EQ=Y\r\n$"
s_eqn:      .ascii " EQ=N\r\n$"
s_ddrid:    .ascii "2DD RID C=$"
s_hdrid:    .ascii "2HD RID C=$"
s_lost:     .ascii "LOST$"
s_sup_n:    .ascii "SUP2DD=N\r\n$"
s_sup_y:    .ascii "SUP2DD=Y\r\n$"
s_done:     .ascii "END\r\n$"
porttab:    .word 0x0090, 0x0094, 0x00BE, 0x04BE, 0xFFFF
memtab:     .word 0x0493, 0x0494, 0x05CA, 0x05CB, 0xFFFF
sensetab:   .word 0x0490, 0x8490, 0x0410, 0x8410, 0x0430, 0x8430, 0x0470, 0x8470, 0xFFFF
fmttab:     .byte 10, 8, 11, 9, 12, 9, 13, 8
            .word 0xFFFF
nbtab:      .byte 9, 14, 20, 0xFF
ids:        .word 0
wbuf:       .word 0
rbuf:       .word 0
cyl:        .byte 0
nids:       .byte 0
rr:         .byte 0
nrid:       .byte 0
r_ah:       .byte 0
r_cf:       .byte 0
r_c:        .byte 0
r_h:        .byte 0
r_r:        .byte 0
r_n:        .byte 0
prepok:     .fill 32, 1, 0
lost:       .fill 32, 1, 0
