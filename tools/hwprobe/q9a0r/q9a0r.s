/* q9a0r.s - the 0x09A0 query as the firmware leaves it, run first from AUTOEXEC.BAT
 * (todo/video/query-09a0-31khz.md, the Xe10 test).
 *
 *   Q9A0R tag          append `Q9A0R tag r1=HH r2=HH i00=HH .. i0F=HH` to Q9A0R.TXT
 *
 * 0x09A0 is read twice before any write, then each index 00-0F is written to 0x09A0 and read
 * back; the last index written is 0F. The Xe10 read 01 at the DOS prompt before any write of a
 * probe (docs/probes/KIT13-XE10-RDBACK.TXT:115 `09A0=01`). No other port is written. The line
 * is written by this program (open/append/close, INT 21h 3Dh/3Ch, 42h, 40h, 3Eh).
 *
 * BUILD: make -C tools/hwprobe q9a0r/q9a0r.com
 */
    .code16
    .intel_syntax noprefix
    .section .text
    .global _start
_start:
    cld
    mov     si, 0x81                /* the tag: the first word of the command tail */
    mov     di, offset tag
    mov     cx, 15
1:  lodsb
    cmp     al, ' '
    je      1b
    cmp     al, 13
    je      3f
2:  stosb
    lodsb
    cmp     al, ' '
    jbe     3f
    loop    2b
3:  mov     [tag_end], di
    mov     dx, 0x09A0
    in      al, dx
    mov     [r1], al
    in      al, dx
    mov     [r2], al
    xor     bx, bx
4:  mov     al, bl
    out     dx, al
    out     0x5F, al
    in      al, dx
    mov     [idx + bx], al
    inc     bx
    cmp     bx, 16
    jb      4b
    /* the line */
    mov     di, offset lbuf
    mov     si, offset s_head
    call    cpy
    mov     si, offset tag
    mov     cx, [tag_end]
    sub     cx, si
    rep     movsb
    mov     si, offset s_r1
    call    cpy
    mov     al, [r1]
    call    hex8
    mov     si, offset s_r2
    call    cpy
    mov     al, [r2]
    call    hex8
    xor     bx, bx
5:  mov     al, ' '
    stosb
    mov     al, 'i'
    stosb
    mov     al, bl
    call    hex8
    mov     al, '='
    stosb
    mov     al, [idx + bx]
    call    hex8
    inc     bx
    cmp     bx, 16
    jb      5b
    mov     al, 13
    stosb
    mov     al, 10
    stosb
    mov     [lend], di
    mov     ax, 0x3D02
    mov     dx, offset fname
    int     0x21
    jnc     6f
    mov     ah, 0x3C
    xor     cx, cx
    mov     dx, offset fname
    int     0x21
    jc      9f
6:  mov     bx, ax
    mov     ax, 0x4202
    xor     cx, cx
    xor     dx, dx
    int     0x21
    mov     ah, 0x40
    mov     cx, [lend]
    mov     dx, offset lbuf
    sub     cx, dx
    int     0x21
    mov     ah, 0x3E
    int     0x21
9:  mov     ax, 0x4C00
    int     0x21

cpy:                            /* NUL string DS:SI -> ES:DI (no NUL) */
    lodsb
    test    al, al
    jz      1f
    stosb
    jmp     cpy
1:  ret
hex8:                           /* AL -> two hex digits at ES:DI */
    push    ax
    shr     al, 4
    call    1f
    pop     ax
    and     al, 0x0F
1:  add     al, '0'
    cmp     al, '9'
    jbe     2f
    add     al, 7
2:  stosb
    ret

fname:      .asciz "Q9A0R.TXT"
s_head:     .asciz "Q9A0R "
s_r1:       .asciz " r1="
s_r2:       .asciz " r2="
r1:         .byte 0
r2:         .byte 0
idx:        .space 16
tag_end:    .word 0
lend:       .word 0
tag:        .space 16
lbuf:       .space 128
