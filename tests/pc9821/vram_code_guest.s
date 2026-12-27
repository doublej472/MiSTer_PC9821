# The VRAM-code tier's guest (tests/pc9821/tb_pc9821_vram_code.sv). GNU as, 16-bit real mode,
# assembled into the 32 KiB ITF bank by tests/pc9821/diagnostic/build.py --itf-src. The payload is
# copied to 0000:2000 and runs there, from cacheable RAM.
#
# Code legs (results at 0000:0800, one byte each): a routine in a graphics window is called far,
# the bytes behind it are changed by something other than a CPU store to that address, and it is
# called again. The second call must run the new bytes.
#   800/801  A800:0000 under access page 0 (B0 11 CB), then page 1 (B0 22 CB) after `out 0xA6`
#   802/803  A800:0000 (B0 33 CB), then a GDC WRITE paints word 0 of plane B with the GRCG tile 90h
#   804/805  B000:0010 (B0 55 CB), then a GRCG TDW store to A800:0010 fans the tile 90h into plane R
#   806/807  E000:0010 (B0 99 CB), the same store's tile 90h into plane E (16-colour mode)
#   808/809  A800:0020 in 256-colour mode, PEGC bank A 0 (B0 77 CB), then bank 1 (B0 88 CB)
#   870-873  0xF00040, the PEGC linear window (bank 0's VRAM), with 0xE0102 bit 0 set: a byte read
#            and a far call in protected mode (selector 10h, base 0xF00000) of `B0 A1 CB` stored
#            through A800:0040, then the same after A800:0041 <- A2 (NP2kai mem/memvga.c memvgaf_rd8:
#            0xF00000 and the packed bank are one VRAM)
#   874-877  0xF00080: a call of `B0 B1 CB`, 0xE0102 <- 0 (the read returns FF, memvgaf_rd8), A800:0081
#            <- B2, 0xE0102 <- 1, the read and the call again
#   878      A800:00C1 after a store of EE to 0xF000C1 with 0xE0102 bit 0 clear (dropped, memvgaf_wr8)
# The new bytes are `90 90 CB` (two NOPs, RETF) or another `mov al, imm`, so a stale line returns
# the first call's value.
#
# Data legs: 820 the word the GDC painted; 830-83F eight words read alternately from pages 0 and 1;
# 840-84F a GRCG TCR read-compare-write loop's compares, 850-85F the re-read after it; 900-91F and
# 920-93F REP MOVSW from pages 0 and 1; 940 REP CMPSW against the page-1 copy (CX, flags), 944
# against the page-0 copy, 948 REPNE SCASW (CX, DI); 950-95F unaligned and split dword reads.
#
# Timed legs, each three times, a POST code before and after a far call: D0/D1 K7L from RAM, D2/D3
# K7L from A800:0000, D4/D5 K7 from RAM, D6/D7 K7 from A800:0000. K7L is `mov cx,256; add ax,bx;
# loop; retf` and K7 is 512 x `inc ax` and `retf`, as tools/hwprobe/xe10t/sec_iok.inc builds them.
# D8/D9 512 x `mov bx, gs:[esi]` at 0xF00100 and DA/DB 512 x `mov bx, es:[di]` at A800:0100 (the
# RDLAT PKRS row's body, tools/hwprobe/xe10t/sec_gfx.inc g_r16), both from RAM in 256-colour mode.
#
# POST codes on port 0x0EE0: C0 start, CF done, EF the GDC never went idle.

.intel_syntax noprefix
.code16

.set PAYLOAD, 0x2000
.set K7L_RAM, 0x4000
.set K7_RAM,  0x5000
.set RDA_RAM, 0x5400
.set RDF_RAM, 0x6000

.org 0
start:
    cli
    cld
    xor ax, ax
    mov ds, ax
    mov ss, ax
    mov sp, 0x7f00
    push cs
    pop ds
    xor ax, ax
    mov es, ax
    mov si, offset payload
    mov di, PAYLOAD
    mov cx, offset payload_end - payload
    rep movsb
    xor ax, ax
    mov ds, ax
    ljmp 0x0000, PAYLOAD

.macro POST code
    mov al, \code
    mov dx, 0x0ee0
    out dx, al
.endm

.macro PUTCODE seg, off, b0, b1, b2
    mov ax, \seg
    mov es, ax
    mov byte ptr es:[\off], \b0
    mov byte ptr es:[\off + 1], \b1
    mov byte ptr es:[\off + 2], \b2
.endm

.macro PM_ON
    mov eax, cr0
    or al, 1
    mov cr0, eax
.endm

.macro PM_OFF
    mov ebx, cr0
    and bl, 0xfe
    mov cr0, ebx
.endm

# A far call of 0010:off in protected mode (selector 10h: 16-bit code, base 0xF00000); AL is its result.
.macro PMCALL off
    PM_ON
    ljmp 0x08, PAYLOAD + (pmc_in\@ - payload)
pmc_in\@:
    lcall 0x10, \off
    PM_OFF
    ljmp 0x0000, PAYLOAD + (pmc_out\@ - payload)
pmc_out\@:
.endm

.macro GRCG mode, tb, tr, tg, te
    mov al, \mode
    out 0x7c, al
    mov al, \tb
    out 0x7e, al
    mov al, \tr
    out 0x7e, al
    mov al, \tg
    out 0x7e, al
    mov al, \te
    out 0x7e, al
.endm

payload:
    POST 0xc0
    mov al, 0x01                # 0x6A num 0 = 1: 16 colours (the E plane window)
    out 0x6a, al
    xor al, al
    out 0xa6, al
    out 0x7c, al

    # ---- 800/801: the access page --------------------------------------------------
    PUTCODE 0xa800, 0, 0xb0, 0x11, 0xcb
    mov al, 1
    out 0xa6, al
    PUTCODE 0xa800, 0, 0xb0, 0x22, 0xcb
    xor al, al
    out 0xa6, al
    xor al, al
    lcall 0xa800, 0x0000
    mov [0x0800], al
    mov al, 1
    out 0xa6, al
    xor al, al
    lcall 0xa800, 0x0000
    mov [0x0801], al
    xor al, al
    out 0xa6, al

    # ---- 802/803: a GDC WRITE (the ITF's own VECTW, CSRW 00 40 08, WRITE FF FF) -----
    PUTCODE 0xa800, 0, 0xb0, 0x33, 0xcb
    xor al, al
    lcall 0xa800, 0x0000
    mov [0x0802], al
    GRCG 0x80, 0x90, 0x00, 0x00, 0x00
    mov al, 0x4c
    out 0xa2, al
    xor al, al
    out 0xa0, al
    mov al, 0x49
    out 0xa2, al
    mov al, 0x00
    out 0xa0, al
    mov al, 0x40
    out 0xa0, al
    mov al, 0x08
    out 0xa0, al
    mov al, 0x20
    out 0xa2, al
    mov al, 0xff
    out 0xa0, al
    out 0xa0, al
    mov cx, 0
1:  in al, 0xa0                 # status: FIFO empty (bit 2) and not drawing (bit 3)
    and al, 0x0c
    cmp al, 0x04
    je 2f
    loop 1b
    POST 0xef
3:  jmp 3b
2:  xor al, al
    out 0x7c, al
    mov al, 0x44
    lcall 0xa800, 0x0000
    mov [0x0803], al
    mov ax, 0xa800
    mov es, ax
    mov ax, es:[0]
    mov [0x0820], ax

    # ---- 804-807: a GRCG TDW store fans its tiles into planes R and E ---------------
    PUTCODE 0xb000, 0x10, 0xb0, 0x55, 0xcb
    PUTCODE 0xe000, 0x10, 0xb0, 0x99, 0xcb
    xor al, al
    lcall 0xb000, 0x0010
    mov [0x0804], al
    xor al, al
    lcall 0xe000, 0x0010
    mov [0x0806], al
    GRCG 0x80, 0x00, 0x90, 0x00, 0x90
    mov ax, 0xa800
    mov es, ax
    mov word ptr es:[0x10], ax
    xor al, al
    out 0x7c, al
    mov al, 0x66
    lcall 0xb000, 0x0010
    mov [0x0805], al
    mov al, 0xaa
    lcall 0xe000, 0x0010
    mov [0x0807], al

    # ---- 808/809: the PEGC bank in 256-colour mode ---------------------------------
    mov al, 0x07
    out 0x6a, al
    mov al, 0x21
    out 0x6a, al
    mov al, 0x06
    out 0x6a, al
    mov ax, 0xe000
    mov fs, ax
    mov word ptr fs:[4], 0
    PUTCODE 0xa800, 0x20, 0xb0, 0x77, 0xcb
    mov word ptr fs:[4], 1
    PUTCODE 0xa800, 0x20, 0xb0, 0x88, 0xcb
    mov word ptr fs:[4], 0
    xor al, al
    lcall 0xa800, 0x0020
    mov [0x0808], al
    mov word ptr fs:[4], 1
    xor al, al
    lcall 0xa800, 0x0020
    mov [0x0809], al
    mov word ptr fs:[4], 0

    # ---- 870-878: the PEGC linear window at 0xF00000 -------------------------------
    lgdt [PAYLOAD + (gdtr - payload)]
    PM_ON                           # GS: base 0, limit 4 GiB, kept back in real mode
    ljmp 0x08, PAYLOAD + (ur_in - payload)
ur_in:
    mov ax, 0x18
    mov gs, ax
    PM_OFF
    ljmp 0x0000, PAYLOAD + (ur_out - payload)
ur_out:
    out 0xf2, al                    # A20 open
    mov byte ptr fs:[0x102], 1      # 0xE0102 bit 0: the linear window on
    PUTCODE 0xa800, 0x40, 0xb0, 0xa1, 0xcb
    mov esi, 0x00f00040
    mov al, gs:[esi + 1]
    mov [0x0870], al
    xor al, al
    PMCALL 0x0040
    mov [0x0871], al
    mov ax, 0xa800
    mov es, ax
    mov byte ptr es:[0x41], 0xa2
    mov esi, 0x00f00040
    mov al, gs:[esi + 1]
    mov [0x0872], al
    xor al, al
    PMCALL 0x0040
    mov [0x0873], al
    PUTCODE 0xa800, 0x80, 0xb0, 0xb1, 0xcb
    xor al, al
    PMCALL 0x0080
    mov [0x0874], al
    mov byte ptr fs:[0x102], 0
    mov esi, 0x00f00080
    mov al, gs:[esi + 1]
    mov [0x0875], al
    mov ax, 0xa800
    mov es, ax
    mov byte ptr es:[0x81], 0xb2
    mov byte ptr fs:[0x102], 1
    mov esi, 0x00f00080
    mov al, gs:[esi + 1]
    mov [0x0876], al
    xor al, al
    PMCALL 0x0080
    mov [0x0877], al
    mov ax, 0xa800
    mov es, ax
    mov byte ptr es:[0xc1], 0x5c
    mov byte ptr fs:[0x102], 0
    mov esi, 0x00f000c1
    mov byte ptr gs:[esi], 0xee
    mov byte ptr fs:[0x102], 1
    mov al, es:[0xc1]
    mov [0x0878], al

    # ---- D8-DB: 512 word reads at 0xF00100 and at A800:0100 --------------------------
    xor ax, ax
    mov es, ax
    mov di, RDF_RAM
    mov eax, 0x1e8b6765             # 65 67 8B 1E: mov bx, gs:[esi]
    mov cx, 512
    rep stosd
    mov al, 0xcb
    stosb
    mov di, RDA_RAM
    mov cx, 512
13: mov al, 0x26                    # 26 8B 1D: mov bx, es:[di]
    stosb
    mov ax, 0x1d8b
    stosw
    loop 13b
    mov al, 0xcb
    stosb
    mov cx, 3
14: push cx
    mov esi, 0x00f00100
    POST 0xd8
    lcall 0x0000, RDF_RAM
    POST 0xd9
    mov ax, 0xa800
    mov es, ax
    mov di, 0x0100
    POST 0xda
    lcall 0x0000, RDA_RAM
    POST 0xdb
    pop cx
    loop 14b
    mov byte ptr fs:[0x102], 0

    mov al, 0x07
    out 0x6a, al
    mov al, 0x20
    out 0x6a, al
    mov al, 0x06
    out 0x6a, al

    # ---- 830-83F: reads alternating between the pages -------------------------------
    mov ax, 0xa800
    mov es, ax
    xor al, al
    out 0xa6, al
    mov word ptr es:[0x100], 0x1111
    mov al, 1
    out 0xa6, al
    mov word ptr es:[0x100], 0x2222
    mov si, 0x0830
    xor bx, bx
4:  mov al, bl
    and al, 1
    out 0xa6, al
    mov ax, es:[0x100]
    mov [si], ax
    add si, 2
    inc bx
    cmp bx, 8
    jne 4b
    xor al, al
    out 0xa6, al

    # ---- 840-85F: a GRCG TCR read-compare-write loop at A800:0200 ------------------
    # plane bytes: B = i*0x11, R = i^0x5A, G = 0xF0 - i (i = 0..15); tiles B=33 R=5A G=E0, E off
    xor bx, bx
5:  mov al, bl
    mov ah, 0x11
    mul ah
    mov es:[0x200 + bx], al
    mov ax, 0xb000
    mov es, ax
    mov al, bl
    xor al, 0x5a
    mov es:[0x200 + bx], al
    mov ax, 0xb800
    mov es, ax
    mov al, 0xf0
    sub al, bl
    mov es:[0x200 + bx], al
    mov ax, 0xa800
    mov es, ax
    inc bx
    cmp bx, 16
    jne 5b
    GRCG 0x88, 0x33, 0x5a, 0xe0, 0x00
    xor bx, bx
6:  mov al, 0x88                # TCR: read the compare
    out 0x7c, al
    mov al, es:[0x200 + bx]
    mov [0x0840 + bx], al
    not al
    mov ah, al
    mov al, 0xc8                # RMW: the tiles into the bits that differ
    out 0x7c, al
    mov es:[0x200 + bx], ah
    inc bx
    cmp bx, 16
    jne 6b
    mov al, 0x88
    out 0x7c, al
    xor bx, bx
7:  mov al, es:[0x200 + bx]
    mov [0x0850 + bx], al
    inc bx
    cmp bx, 16
    jne 7b
    xor al, al
    out 0x7c, al

    # ---- 900-95F: string and unaligned reads across a page change --------------------
    # page 0: word k = 0xA000 + k*0x111; page 1: word k = 0x5000 + k*0x0F0F (k = 0..15, at 0x300)
    xor al, al
    out 0xa6, al
    mov di, 0x300
    mov ax, 0xa000
    mov cx, 16
8:  stosw
    add ax, 0x111
    loop 8b
    mov al, 1
    out 0xa6, al
    mov di, 0x300
    mov ax, 0x5000
    mov cx, 16
9:  stosw
    add ax, 0x0f0f
    loop 9b
    push ds
    xor al, al
    out 0xa6, al
    push es
    pop ds                      # DS = A800, ES = 0
    xor ax, ax
    mov es, ax
    mov si, 0x300
    mov di, 0x900
    mov cx, 16
    rep movsw
    mov al, 1
    out 0xa6, al
    mov si, 0x300
    mov di, 0x920
    mov cx, 16
    rep movsw
    mov si, 0x300               # DS:SI = page 1, ES:DI = its copy
    mov di, 0x920
    mov cx, 16
    repe cmpsw
    pushf
    pop ax
    mov es:[0x940], cx
    mov es:[0x942], ax
    mov si, 0x300               # page 1 against the page-0 copy
    mov di, 0x900
    mov cx, 16
    repe cmpsw
    pushf
    pop ax
    mov es:[0x944], cx
    mov es:[0x946], ax
    mov eax, [0x301]            # page 1, unaligned and split
    mov es:[0x950], eax
    mov eax, [0x303]
    mov es:[0x954], eax
    xor al, al
    out 0xa6, al
    mov eax, [0x301]            # page 0, the same operands
    mov es:[0x958], eax
    mov eax, [0x303]
    mov es:[0x95c], eax
    pop ds
    mov al, 1
    out 0xa6, al
    mov ax, 0xa800
    mov es, ax
    mov di, 0x300               # REPNE SCASW for page-1 word 5
    mov ax, 0x5000 + 5 * 0x0f0f
    mov cx, 16
    repne scasw
    mov [0x0948], cx
    mov [0x094a], di
    xor al, al
    out 0xa6, al

    # ---- timed legs ------------------------------------------------------------------
    xor ax, ax
    mov es, ax
    mov di, K7L_RAM
    call k7l_put
    mov di, K7_RAM
    call k7_put
    mov ax, 0xa800
    mov es, ax
    xor di, di
    call k7l_put
    mov cx, 3
10: push cx
    POST 0xd0
    lcall 0x0000, K7L_RAM
    POST 0xd1
    POST 0xd2
    lcall 0xa800, 0x0000
    POST 0xd3
    pop cx
    loop 10b
    mov ax, 0xa800
    mov es, ax
    xor di, di
    call k7_put
    mov cx, 3
11: push cx
    POST 0xd4
    lcall 0x0000, K7_RAM
    POST 0xd5
    POST 0xd6
    lcall 0xa800, 0x0000
    POST 0xd7
    pop cx
    loop 11b

    POST 0xcf
12: jmp 12b

k7l_put:
    mov byte ptr es:[di + 0], 0xb9
    mov byte ptr es:[di + 1], 0x00
    mov byte ptr es:[di + 2], 0x01
    mov byte ptr es:[di + 3], 0x01
    mov byte ptr es:[di + 4], 0xd8
    mov byte ptr es:[di + 5], 0xe2
    mov byte ptr es:[di + 6], 0xfc
    mov byte ptr es:[di + 7], 0xcb
    ret

k7_put:
    mov cx, 512
    mov al, 0x40
    rep stosb
    mov al, 0xcb
    stosb
    ret

# 08h: 16-bit code, base 0; 10h: 16-bit code, base 0xF00000; 18h: data, base 0, limit 4 GiB.
gdt:
    .word 0, 0, 0, 0
    .word 0xffff, 0x0000
    .byte 0x00, 0x9a, 0x00, 0x00
    .word 0xffff, 0x0000
    .byte 0xf0, 0x9a, 0x00, 0x00
    .word 0xffff, 0x0000
    .byte 0x00, 0x92, 0x8f, 0x00
gdtr:
    .word gdtr - gdt - 1
    .long PAYLOAD + (gdt - payload)
payload_end:

.org 0x7ff0
    ljmp 0xf800, start

.org 0x8000
