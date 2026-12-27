; tf_trap_after_esc.asm - TF traps after an ESC instruction that does nothing
; (no FPU, CR0.EM = CR0.TS = 0), as after any other instruction: Intel486 PRM
; 11.3.1.4 (single-step trap: after the instruction, with the saved CS:IP on
; the next one).

BITS 16
org 0

start:
    cli
    cld
    mov ax, cs
    mov ds, ax
    xor ax, ax
    mov es, ax
    mov word [es:1*4], isr_db
    mov [es:1*4+2], cs
    mov word [cnt], 0

    pushf
    pop ax
    or ax, 0x0100
    push ax
    push cs
    push word .s0
    iret
.s0:
    nop
.s1:
    fninit
.s2:
    fild word [cnt]
.s3:
    nop
.s4:
    nop
.s5:
    push ax
    pushf
    pop ax
    and ax, 0xFEFF
    push ax
    popf
.off:
    mov dx, 1
    cmp word [ips+0], .s1
    jne fail
    inc dx
    cmp word [ips+2], .s2
    jne fail
    inc dx
    cmp word [ips+4], .s3
    jne fail
    inc dx
    cmp word [ips+6], .s4
    jne fail
    mov al, 1
    out 0xE0, al
    hlt
fail:
    mov ax, dx
    out 0xE4, ax
    mov al, 0xFF
    out 0xE0, al
    hlt

isr_db:
    push bp
    mov bp, sp
    push ax
    push bx
    mov bx, [cs:cnt]
    cmp bx, 8
    jae .x
    mov ax, [bp+2]
    add bx, bx
    mov [cs:ips+bx], ax
    inc word [cs:cnt]
.x:
    pop bx
    pop ax
    pop bp
    iret

align 4
cnt: dw 0
ips: times 8 dw 0
