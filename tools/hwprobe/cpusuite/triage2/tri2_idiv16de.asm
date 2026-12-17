; tri2_idiv16de - triage probe (not a contract test): the registers tri_idiv1632's cases E and F
; leave after their #DE (that run recorded only that #DE fired). The Intel486 PRM's fault rule
; leaves the dividend in DX:AX.
;   E: DX:AX = BFCC0000h / 0068h   F: DX:AX = 40340068h / FF98h
; data (E4) = DX:AX after E's #DE   (model BFCC0000h)
; trap EAX[31:16] = DX after F's #DE, EAX[15:8] = bit 0: E raised #DE, bit 1: F raised #DE,
;   bits 4-7: AX after F's #DE, low nibble   (model 403483FFh: DX 4034h, #DE both, AX 0068h)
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
    mov byte [bit], 0x01        ; E
    mov word [resume], .e_done
    mov dx, 0xBFCC
    xor ax, ax
    mov cx, 0x0068
    idiv cx
.e_done:
    mov si, dx
    shl esi, 16
    mov si, ax
    mov byte [bit], 0x02        ; F
    mov word [resume], .f_done
    mov dx, 0x4034
    mov ax, 0x0068
    mov cx, 0xFF98
    idiv cx
.f_done:
    mov cx, ax
    mov eax, esi
    out 0xE4, eax
    xor eax, eax
    mov ax, dx
    shl eax, 16
    and cl, 0x0F
    shl cl, 4
    or bl, cl
    mov ah, bl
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
