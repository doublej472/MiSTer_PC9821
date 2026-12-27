/* line200.s - what a 200-line graphics picture shows on its odd rasters.
 *
 * THE QUESTION. On the 24 kHz raster a 200-line mode draws each VRAM row on two rasters. With
 * MODE FF1 bit 4 set (OUT 68h,09h) the second raster is black; with it clear (08h) it repeats the
 * first, because the graphics GDC's CSRFORM LR shows each row twice (undoc98 io_disp.txt 0068h,
 * NP2kai vram/makegrph.c:155). The GDC's ZOOM command has a display factor too (MAME
 * upd7220.cpp `zoom = m_disp + 1`). This probe shows one picture under each setting and waits
 * for a key, so the owner can note black lines or doubled lines in each. It measures one thing
 * itself: the odd-raster mask as port 0x09A0 reads it back after `OUT 9A0h,02h` (undoc98
 * io_disp.txt 09A0h, 02h).
 *
 * THE PICTURE. All 400 VRAM rows: even rows blue, odd rows green (dpal), so a black raster, a repeated
 * raster and a raster of the next row each look different. Text row 0 names the state.
 *
 * THE STATES (a key advances):
 *   A  68h=09h  LR 1  ZOOM 0    the BIOS 200-line mode: expect blue, black, green, black
 *   B  68h=08h  LR 1  ZOOM 0    expect blue, blue, green, green
 *   C  68h=09h  LR 0  ZOOM 0    rows 0..399 once each: expect blue, black, blue, black
 *   D  68h=08h  LR 0  ZOOM 0    expect blue, green, blue, green
 *   E  68h=09h  LR 0  ZOOM 10h  the GDC's display zoom 2
 *   F  68h=08h  LR 0  ZOOM 10h
 * Then it restores 400-line graphics with LR 0 and ZOOM 0, stops the graphics display, clears
 * VRAM and prints one line per state.
 *
 * Build: make -C tools/hwprobe line200/line200.com
 * Run:   LINE200 > LINE200.TXT   (press a key per state; note what each state shows)
 *        LINE200 /T              (each state held 450 VSYNCs, for unattended screenshots)
 */
    .code16
    .intel_syntax noprefix
    .section .text
    .global _start

_start:
    mov     ax, cs
    mov     ds, ax
    mov     es, ax
    cld
    mov     si, 0x81
    xor     ch, ch
    mov     cl, [0x80]
    jcxz    0f
1:  lodsb
    cmp     al, '/'
    jne     2f
    mov     al, [si]
    and     al, 0xDF
    cmp     al, 'T'
    jne     2f
    mov     byte ptr [timed], 1
2:  loop    1b
0:
    mov     ah, 0x42                    /* INT 18h AH=42h: 640x200 lower, colour, bank 0 */
    mov     ch, 0x80
    int     0x18
    mov     al, 0x00
    out     0x6A, al                    /* 8 colours, the digital palette dpal */
    mov     si, offset dpal
    mov     dx, 0xA8
    mov     cx, 4
3:  lodsb
    out     dx, al
    add     dx, 2
    loop    3b
    call    fill_vram
    mov     ah, 0x40                    /* INT 18h AH=40h: graphics display on */
    int     0x18

    mov     si, offset states
    xor     bx, bx
4:  push    si
    mov     al, [si]                    /* port 0x68 value */
    out     0x68, al
    mov     al, 0x4B                    /* CSRFORM, first parameter only: LR - 1 */
    call    gdc_cmd
    mov     al, [si + 1]
    call    gdc_par
    mov     al, 0x46                    /* ZOOM: display factor in the high nibble */
    call    gdc_cmd
    mov     al, [si + 2]
    call    gdc_par
    mov     dx, 0x09A0
    mov     al, 0x02
    out     dx, al
    in      al, dx
    mov     [readback + bx], al
    add     si, 3                       /* the 19-character title */
    call    title
    call    waitkey
    pop     si
    add     si, 3 + 19
    inc     bx
    cmp     bx, 6
    jb      4b

    mov     al, 0x08
    out     0x68, al
    mov     al, 0x4B
    call    gdc_cmd
    xor     al, al
    call    gdc_par
    mov     al, 0x46
    call    gdc_cmd
    xor     al, al
    call    gdc_par
    mov     ah, 0x42                    /* 640x400 */
    mov     ch, 0xC0
    int     0x18
    mov     ah, 0x41                    /* graphics display off */
    int     0x18
    call    clear_vram
    call    clear_title

    mov     dx, offset s_banner
    call    puts
    mov     si, offset states
    xor     bx, bx
5:  mov     dx, offset s_state
    call    puts
    mov     dl, bl
    add     dl, 'A'
    call    putc
    mov     dx, offset s_68
    call    puts
    mov     al, [si]
    call    puthex8
    mov     dx, offset s_lr
    call    puts
    mov     al, [si + 1]
    inc     al
    call    puthex8
    mov     dx, offset s_zoom
    call    puts
    mov     al, [si + 2]
    call    puthex8
    mov     dx, offset s_rb
    call    puts
    mov     al, [readback + bx]
    call    puthex8
    call    putnl
    add     si, 3 + 19
    inc     bx
    cmp     bx, 6
    jb      5b
    mov     ax, 0x4C00
    int     0x21

/* ---- the graphics GDC: wait while its FIFO is full (status bit 1), then write ---- */
gdc_wait:
    push    ax
6:  in      al, 0xA0
    test    al, 0x02
    jnz     6b
    pop     ax
    ret
gdc_cmd:
    call    gdc_wait
    out     0xA2, al
    ret
gdc_par:
    call    gdc_wait
    out     0xA0, al
    ret

/* ---- every VRAM row: even rows plane B000 (entry 2, blue under dpal), odd rows plane B800 (entry 4, green) ---- */
fill_vram:
    push    es
    mov     ax, 0xA800
    mov     es, ax
    xor     di, di
    mov     cx, 16000
    xor     ax, ax
    rep     stosw
    xor     dx, dx                      /* row */
7:  mov     ax, dx
    mov     cx, 80
    push    dx
    mul     cx
    pop     dx
    mov     di, ax
    mov     ax, 0xB000
    test    dl, 1
    jz      8f
    mov     ax, 0xB800
8:  mov     es, ax
    mov     cx, 40
    mov     ax, 0xFFFF
    rep     stosw
    xor     bx, bx                      /* the other plane of this row cleared */
    mov     ax, 0xB800
    test    dl, 1
    jz      9f
    mov     ax, 0xB000
9:  mov     es, ax
    sub     di, 80
    mov     cx, 40
    xor     ax, ax
    rep     stosw
    inc     dx
    cmp     dx, 400
    jb      7b
    pop     es
    ret
clear_vram:
    push    es
    mov     bx, offset planes
    mov     dx, 3
10: mov     ax, [bx]
    mov     es, ax
    xor     di, di
    mov     cx, 16000
    xor     ax, ax
    rep     stosw
    add     bx, 2
    dec     dx
    jnz     10b
    pop     es
    ret

/* ---- SI = 19 characters, at text row 0 columns 0-18, white ---- */
title:
    push    es
    push    di
    xor     di, di
    mov     cx, 19
11: lodsb
    xor     ah, ah
    push    ax
    mov     ax, 0xA000
    mov     es, ax
    pop     ax
    mov     es:[di], ax
    mov     ax, 0xA200
    mov     es, ax
    mov     byte ptr es:[di], 0xE1
    add     di, 2
    loop    11b
    pop     di
    pop     es
    ret
clear_title:
    mov     si, offset blanks
    jmp     title

waitvsync:
    push    ax
12: in      al, 0x60
    test    al, 0x20
    jnz     12b
13: in      al, 0x60
    test    al, 0x20
    jz      13b
    pop     ax
    ret
waitkey:
    cmp     byte ptr [timed], 0
    jne     14f
    mov     ah, 0x00
    int     0x18
    ret
14: push    cx
    mov     cx, 450
15: call    waitvsync
    loop    15b
    pop     cx
    ret

putc:
    push    ax
    mov     ah, 0x02
    int     0x21
    pop     ax
    ret
puts:
    push    ax
    mov     ah, 0x09
    int     0x21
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
    jbe     16f
    add     al, 7
16: mov     dl, al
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

s_banner:   .ascii "LINE200 200-line odd rasters, states A-F (tools/hwprobe/line200)\r\n$"
s_state:    .ascii "LINE200 STATE $"
s_68:       .ascii " 68=$"
s_lr:       .ascii " LR=$"
s_zoom:     .ascii " ZOOM=$"
s_rb:       .ascii " 9A0.02=$"
/* {port 0x68 value, CSRFORM LR - 1, ZOOM parameter, 19-character title} */
states:
    .byte 0x09, 0x01, 0x00
    .ascii "A 09 LR2 BLACK/DBL?"
    .byte 0x08, 0x01, 0x00
    .ascii "B 08 LR2 BLACK/DBL?"
    .byte 0x09, 0x00, 0x00
    .ascii "C 09 LR1 BLACK/DBL?"
    .byte 0x08, 0x00, 0x00
    .ascii "D 08 LR1 BLACK/DBL?"
    .byte 0x09, 0x00, 0x10
    .ascii "E 09 ZOOM BLACK/DBL"
    .byte 0x08, 0x00, 0x10
    .ascii "F 08 ZOOM BLACK/DBL"
blanks:     .ascii "                   "
/* digital palette ports A8, AA, AC, AE: AA and AC swapped against the power-on 15 and 26 (NP2kai
 * io/gdc.c defdegpal), so entry 2 shows blue (docs/probes/LINE200-XE10.TXT) */
dpal:       .byte 0x37, 0x26, 0x15, 0x04
planes:     .word 0xA800, 0xB000, 0xB800
readback:   .byte 0, 0, 0, 0, 0, 0
timed:      .byte 0
