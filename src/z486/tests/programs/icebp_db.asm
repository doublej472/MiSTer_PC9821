; icebp_db.asm - opcode F1 raises #DB as a trap and leaves DR6 alone
;
; The i486 PRM lists F1 only as reserved, "does not generate interrupt 6"
; (9.9.6, Table 9-3 note).  The Xe10's CPU takes vector 1 with the saved IP
; after the one-byte instruction and DR6 unchanged: PC-9821 core repository,
; docs/probes/CPUEDGE-XE10.TXT and CPUEDGE-XE10-2.TXT, row J-ICEBP
; (t=01, DR6 = FFFF0FF0).

BITS 16
org 0

start:
    cli
    mov ax, cs
    mov ds, ax
    xor ax, ax
    mov es, ax
    mov word [es:1*4], isr1
    mov [es:1*4+2], cs
    mov word [es:6*4], isr6
    mov [es:6*4+2], cs
    xor eax, eax
    mov dr6, eax
    mov eax, dr6
    mov [dr6_0], eax
    mov sp, 8000h

    db 0F1h
next:
    mov dl, 1
    cmp byte [vec], 1
    jne fail
    inc dx
    cmp word [ip], next
    jne fail
    inc dx
    mov eax, dr6
    cmp eax, [dr6_0]
    jne fail
    inc dx
    cmp sp, 8000h
    jne fail
    mov al, 1
    out 0E0h, al
    hlt
fail:
    movzx eax, dl
    out 0E4h, eax
    mov al, 0FFh
    out 0E0h, al
    hlt

isr6:
    mov byte [cs:vec], 6
    push bp
    mov bp, sp
    mov word [bp+2], next
    pop bp
    iret
isr1:
    mov byte [cs:vec], 1
    push bp
    mov bp, sp
    push ax
    mov ax, [bp+2]
    mov [cs:ip], ax
    pop ax
    pop bp
    iret

align 4
dr6_0:  dd 0
ip:     dw 0
vec:    db 0
