; xfer_limit_real - a real-mode JMP / CALL to an offset beyond the CS limit
; faults at the transfer: #GP with the transfer's CS:IP pushed, nothing
; pushed by a CALL, the target never fetched
;
; Intel SDM vol. 2, JMP and CALL Operation (every mode): "IF tempEIP is not
; within code segment limit THEN #GP(0)" before EIP or the stack change.  A
; real Am486DX4 (the Xe10's) faults at the transfer for near and far JMP and
; CALL with a 32-bit offset 1F800h in real mode (PC-9821 core
; docs/probes/CPUEDGE-XE10.TXT, rows A-RM-JMPN, A-RM-CALLN, A-RM-JMPF,
; A-RM-CALLF: at=INSN, the pushed IP the transfer's, SP+6 the SP before it).
;
; Each case runs one transfer with SP = STK; the #GP handler records the
; pushed IP and CS, the SP its frame sits on, and resumes at the case's
; continuation.  Fail (port E4): (case << 8) | check, then the value seen:
;   1 pushed IP, 2 pushed CS, 3 SP before the frame (STK), 4 #GP count 1.
BITS 16
ORG 0
STK     equ 0x7000
TARGET  equ 0x0001F800
NCASE   equ 4

start:
    cli
    cld
    xor ax, ax
    mov ss, ax
    mov sp, STK
    mov es, ax
    mov word [es:13*4], gp_handler
    mov [es:13*4+2], cs
    mov ax, cs
    mov ds, ax
    ; a failure stub at offset F800h of this segment: a core that truncates
    ; the target to 16 bits runs it
    mov ax, cs
    mov es, ax
    mov di, 0xF800
    mov si, stub
    mov cx, stub_len
    rep movsb
    mov ax, cs
    mov [x_cs], ax
    mov [jf_seg], ax
    mov [cf_seg], ax

    mov word [cur], 0
    mov sp, STK
    mov eax, TARGET
i0: jmp eax
c0:
    mov word [cur], 1
    mov sp, STK
    mov eax, TARGET
i1: call eax
c1:
    mov word [cur], 2
    mov sp, STK
i2: db 0x66, 0xEA
    dd TARGET
jf_seg: dw 0
c2:
    mov word [cur], 3
    mov sp, STK
i3: db 0x66, 0x9A
    dd TARGET
cf_seg: dw 0
c3:

    ; ---- check ----
    xor bx, bx
    xor si, si
.loop:
    mov di, si
    add di, di
    mov ax, [r_ip + di]
    cmp ax, [x_ip + di]
    je .e1
    mov dl, 1
    call report
.e1:
    mov ax, [r_cs + di]
    cmp ax, [x_cs]
    je .e2
    mov dl, 2
    call report
.e2:
    mov ax, [r_sp + di]
    cmp ax, STK
    je .e3
    mov dl, 3
    call report
.e3:
    movzx ax, byte [r_cnt + si]
    cmp ax, 1
    je .e4
    mov dl, 4
    call report
.e4:
    inc si
    cmp si, NCASE
    jb .loop
    test bx, bx
    jnz bad
    mov al, 1
    out 0xe0, al
    hlt
bad:
    mov al, 0xff
    out 0xe0, al
    hlt

report:                         ; si = case, dl = check, ax = the value seen
    inc bx
    push eax
    push ax
    mov ax, si
    mov ah, al
    mov al, dl
    movzx eax, ax
    out 0xe4, eax
    pop ax
    movzx eax, ax
    out 0xe4, eax
    pop eax
    ret

gp_handler:
    push bp
    mov bp, sp
    push si
    push ax
    mov si, [cs:cur]
    inc byte [cs:r_cnt + si]
    add si, si
    mov ax, [bp + 2]            ; pushed IP
    mov [cs:r_ip + si], ax
    mov ax, [bp + 4]            ; pushed CS
    mov [cs:r_cs + si], ax
    lea ax, [bp + 8]            ; SP before the frame
    mov [cs:r_sp + si], ax
    mov ax, [cs:conts + si]
    mov [bp + 2], ax
    mov [bp + 4], cs
    pop ax
    pop si
    pop bp
    iret

stub:
    mov al, 0xff
    out 0xe0, al
    hlt
stub_len equ $ - stub

align 4
cur:    dw 0
conts:  dw c0, c1, c2, c3
x_ip:   dw i0, i1, i2, i3
x_cs:   dw 0
r_ip:   times NCASE dw 0xeeee
r_cs:   times NCASE dw 0xeeee
r_sp:   times NCASE dw 0xeeee
r_cnt:  times NCASE db 0
