; tri2_idiv16r - triage probe (not a contract test): the WHOLE remainder of tri_idiv1632's r16
; cases A and B (that run kept DL only). US 5,689,721's non-restoring loop completes both with
; AX=8000h and DX = (dividend + 8000h * divisor) mod 10000h.
;   A: DX:AX = 7FFF8001h / 8001h   model AX=8000h DX=0001h
;   B: DX:AX = BFCBFFE2h / 0068h   model AX=8000h DX=FFE2h
; data (E4) = DX after A << 16 | DX after B   (model 0001FFE2h)
; trap EAX[31:24] = bit 0: A raised #DE, bit 1: B raised #DE, bit 4: A's AX = 8000h,
;   bit 5: B's AX = 8000h   (model 30h)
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
    xor esi, esi
    mov byte [bit], 0x01        ; A
    mov word [resume], .a_done
    mov dx, 0x7FFF
    mov ax, 0x8001
    mov cx, 0x8001
    idiv cx
.a_done:
    cmp ax, 0x8000
    jne .a_q
    or bl, 0x10
.a_q:
    mov si, dx
    shl esi, 16
    mov byte [bit], 0x02        ; B
    mov word [resume], .b_done
    mov dx, 0xBFCB
    mov ax, 0xFFE2
    mov cx, 0x0068
    idiv cx
.b_done:
    cmp ax, 0x8000
    jne .b_q
    or bl, 0x20
.b_q:
    mov si, dx
    mov eax, esi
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
