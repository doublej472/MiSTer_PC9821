/* bootprb.s - the boot-sector probe: the -86 PCM ports and the IDE bank ports as the BIOS hands
 * the machine to the first boot sector, before DOS and any driver (todo/audio/pcm86-reset-values.md,
 * 0x0430: docs/probes/XUNI-XE10-decode.txt).
 *
 * WHERE IT RUNS. It is C0 H0 R1 (N=3, 1024 bytes) of a 2HD floppy (bootprb/mkbootprb.py builds
 * the FDW for FDWRITE and a D88 for the core). With the floppy in drive 1 the BIOS's IPL loads that
 * sector at 1FC0:0000 and jumps to it before it tries the hard disk; the probe ends with a far
 * return, which the BIOS takes as a failed floppy boot (xe10auto/mkscratch.py, the scratch disk's
 * CB): on the core the Xe10 BIOS loads and runs the sector eight times in all, then boots the CF.
 *
 * WHAT IT READS, before any write, in this order (record bytes 0-11):
 *   0xA460, 0xA466 x2, 0xA468 x2, 0xA46A x2, 0x0430 x2, 0x0435, 0x0432, 0x00F0
 * Then the write rows the todo item asks for (bytes 12-15): 0xA468 <- 00 and 0xA46A read;
 * 0xA46A <- 32 and read back; 0xA468 read. Nothing else is written but the stash and the screen.
 *
 * THE STASH. Graphics VRAM plane B, A800:7F80 (past the 32000 displayed bytes of a 640x400
 * plane): "XBP1", a boot count (incremented when the signature is already there), then 16-byte
 * records at 7F90: slots 1-3 the first three passes, slot 4 the latest. The Xe10 BIOS (on the
 * core) takes the far return as a failed floppy boot and reads the floppy again several times
 * before it boots the hard disk, so a pass after the first reads what the previous pass wrote
 * (0xA46A <- 32) unless the retry resets it: pass 1 is the reset value. DOS does not touch graphics VRAM, so the kit's next DOS
 * step (XE10F /BOOTRD) prints the stash into its file and clears the signature. The same bytes
 * are shown on text row 0 for about 3 seconds as a backup, in hex.
 *
 * Build: make -C tools/hwprobe bootprb/bootprb.bin (1024 bytes; not a .COM)
 */
    .code16
    .intel_syntax noprefix
    .section .text
    .global _start

    .set STASH, 0x7F80
    .set REC,   0x7F90

_start:
    pushf
    pushad
    push    ds
    push    es
    cli
    call    0f                          /* DS = the sector's own paragraph, whatever CS:IP is */
0:  pop     bx
    sub     bx, offset 0b
    shr     bx, 4
    mov     ax, cs
    add     ax, bx
    mov     ds, ax
    mov     di, offset rec
    mov     dx, 0xA460
    call    rd1
    mov     dx, 0xA466
    call    rd2
    mov     dx, 0xA468
    call    rd2
    mov     dx, 0xA46A
    call    rd2
    mov     dx, 0x0430
    call    rd2
    mov     dx, 0x0435
    call    rd1
    mov     dx, 0x0432
    call    rd1
    mov     dx, 0x00F0
    call    rd1
    mov     dx, 0xA468
    xor     al, al
    out     dx, al
    mov     dx, 0xA46A
    call    rd1
    mov     al, 0x32
    out     dx, al
    call    rd1
    mov     dx, 0xA468
    call    rd1
/* the stash */
    mov     ax, 0xA800
    mov     es, ax
    cmp     dword ptr es:[STASH], 0x31504258     /* "XBP1" */
    je      1f
    mov     dword ptr es:[STASH], 0x31504258
    mov     byte ptr es:[STASH+4], 0
1:  inc     byte ptr es:[STASH+4]
    movzx   bx, byte ptr es:[STASH+4]
    cmp     bx, 4
    jbe     11f
    mov     bx, 4
11: dec     bx
    shl     bx, 4
    lea     di, [bx + REC]
    mov     si, offset rec
    mov     cx, 16
    rep     movsb
/* the screen: "XBP n: " then 16 bytes in hex on text row 0 */
    mov     ax, 0xA000
    mov     es, ax
    xor     di, di
    mov     si, offset banner
2:  lodsb
    test    al, al
    jz      3f
    call    putc
    jmp     2b
3:  mov     ax, 0xA800
    push    es
    mov     es, ax
    mov     al, byte ptr es:[STASH+4]
    pop     es
    call    putx
    mov     al, ':'
    call    putc
    mov     si, offset rec
    mov     cx, 16
4:  mov     al, ' '
    call    putc
    lodsb
    call    putx
    loop    4b
/* about 3 s on the first pass, 0.3 s after: 0x5F writes are 0.6 us each on PC-98 */
    mov     ecx, 5000000
    mov     ax, 0xA800
    push    es
    mov     es, ax
    cmp     byte ptr es:[STASH+4], 1
    pop     es
    je      5f
    mov     ecx, 500000
5:  out     0x5F, al
    dec     ecx
    jnz     5b
    pop     es
    pop     ds
    popad
    popf
    retf

rd1:                                    /* DX -> [di++] */
    in      al, dx
    mov     byte ptr [di], al
    inc     di
    ret
rd2:
    call    rd1
    jmp     rd1

putc:                                   /* AL -> text VRAM word at ES:DI, attribute E1 */
    push    ax
    xor     ah, ah
    mov     word ptr es:[di], ax
    mov     byte ptr es:[di + 0x2000], 0xE1
    add     di, 2
    pop     ax
    ret
putx:
    push    ax
    shr     al, 4
    call    hex
    pop     ax
    push    ax
    and     al, 0x0F
    call    hex
    pop     ax
    ret
hex:
    add     al, '0'
    cmp     al, '9'
    jbe     1f
    add     al, 7
1:  jmp     putc

banner:     .asciz "XBP "
rec:        .space 16
