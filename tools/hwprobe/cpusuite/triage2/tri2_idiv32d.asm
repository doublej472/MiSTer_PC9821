; tri2_idiv32d - triage probe (not a contract test): the WHOLE remainder of tri_idiv1632's r32
; case D (that run kept DL only): EDX:EAX = BFFFFFCBFFFFFFE2h / 00000068h. US 5,689,721's
; non-restoring loop completes it with EAX=80000000h, EDX = (dividend + 80000000h * divisor) mod 2^32.
; data (E4) = EDX after the IDIV   (model FFFFFFE2h)
; trap EAX[31:24] = bit 0: #DE raised, bit 4: EAX = 80000000h   (model 10h)
BITS 16
org 0
start:
    cli
    xor ax, ax
    mov ss, ax
    mov sp, 0x8000
    mov es, ax
    mov word [es:0], de_handler
    mov [es:2], cs
    mov ax, cs
    mov ds, ax
    xor ebx, ebx                ; bl: #DE bits
    mov byte [bit], 0x01
    mov word [resume], .done
    mov edx, 0xBFFFFFCB
    mov eax, 0xFFFFFFE2
    mov ecx, 0x00000068
    idiv ecx
.done:
    cmp eax, 0x80000000
    jne .q
    or bl, 0x10
.q:
    mov eax, edx
    out 0xE4, eax
    movzx eax, bl
    shl eax, 24
    mov al, 0xFF
    out 0xE0, al
    hlt
de_handler:
    push bp
    mov bp, sp
    push ax
    mov al, [cs:bit]
    or bl, al
    mov ax, [cs:resume]
    mov [bp+2], ax
    pop ax
    pop bp
    iret
resume: dw 0
bit:    db 0
