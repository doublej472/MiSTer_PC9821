; esc_all_em_nm - every ESC encoding raises #NM under CR0.EM or CR0.TS
;
; i486 PRM 9.9.7 (Interrupt 7, Device Not Available): "The processor executes
; an ESC instruction, and the EM bit of the CR0 register is set" / "... and the
; TS bit of the CR0 register is set".  ESC is the opcode range D8h-DFh; the
; rule does not depend on the ModR/M byte, so the encodings the FPU table
; leaves undefined (D9 /1, DD /1, DD /5, DF /1 with a memory operand, ...) are
; included.
;
; Runs D8h-DFh with every register-form ModR/M byte and one memory form per reg
; field (mod 00, rm 111), once with EM and once with TS.
; Port E4 on failure: (CR0 bit << 24) | (vector << 16) | (ModR/M << 8) | opcode;
; vector 0 = the instruction raised nothing.

BITS 16
org 0

start:
    cli
    cld
    mov ax, cs
    mov ds, ax
    xor ax, ax
    mov es, ax
    mov word [es:6*4], isr6
    mov [es:6*4+2], cs
    mov word [es:7*4], isr7
    mov [es:7*4+2], cs
    mov word [es:13*4], isr13
    mov [es:13*4+2], cs

    mov dl, 4                   ; CR0.EM
phase:
    mov eax, cr0
    and al, 0F1h
    or al, dl
    mov cr0, eax
    mov cx, 07D8h               ; CH = ModR/M, CL = opcode
next:
    mov [site], cx
    mov byte [vec], 0
    mov [spsave], sp
    xor bx, bx
    xor si, si
    xor di, di
    xor bp, bp
    jmp short site
align 16, db 90h
site:
    db 0D8h, 0
    times 4 nop
resume:
    mov sp, [spsave]
    cmp byte [vec], 7
    jne fail
    inc cl
    cmp cl, 0E0h
    jne next
    mov cl, 0D8h
    cmp ch, 0C0h
    jae .regform
    add ch, 8
    cmp ch, 40h
    jb next
    mov ch, 0C0h
    jmp next
.regform:
    inc ch
    jnz next
    shl dl, 1                   ; then CR0.TS
    cmp dl, 8
    je phase

    mov eax, cr0
    and al, 0F1h
    mov cr0, eax
    mov al, 1
    out 0E0h, al
    hlt

fail:
    mov ah, dl
    mov al, [vec]
    shl eax, 16
    mov ax, cx
    out 0E4h, eax
    mov al, 0FFh
    out 0E0h, al
    hlt

isr6:
    mov byte [cs:vec], 6
    jmp short isrx
isr13:
    mov byte [cs:vec], 13
    jmp short isrx
isr7:
    mov byte [cs:vec], 7
isrx:
    push bp
    mov bp, sp
    mov word [bp+2], resume
    pop bp
    iret

align 4
vec:    db 0
align 2
spsave: dw 0
