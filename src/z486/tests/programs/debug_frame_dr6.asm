; debug_frame_dr6 - a data-breakpoint #DB whose delivery push matches another
; data breakpoint: the second #DB's DR6.B0-B3 name only the breakpoint the
; push matched
;
; A real Am486DX4 (the Xe10's): a write matching DR1 traps, the #DB
; delivery's FLAGS push matches DR0 (LEN 2, write) and a second #DB is taken
; before the handler's first instruction; DR6 then reads FFFF0FF1h, B1 of the
; first #DB gone (PC-9821 core docs/probes/CPUEDGE-XE10.TXT, row R-DB-FRAME
; d6=FFFF0FF1).  Intel SDM vol. 3, DR6: "Certain debug exceptions may clear
; bits 0-3".
;
; Real mode, SS:SP = 0:STK.  DR0 = the FLAGS slot of the frame (STK-2), DR1 =
; var, both write, LEN 2, L0 L1.  The handler's first run records DR6 and
; clears DR7; its second run (the frame that names the handler) returns.
; Fail (port E4): (check << 8), then the value seen: 1 DR6 & F00Fh, 2 the
; #DB count, 3 the first frame's IP (the handler's start).
BITS 16
ORG 0
STK     equ 0x7000

start:
    cli
    xor ax, ax
    mov ss, ax
    mov sp, STK
    mov es, ax
    mov word [es:1*4], db_handler
    mov [es:1*4+2], cs
    mov ax, cs
    mov ds, ax
    xor bx, bx
    xor eax, eax
    mov dr6, eax
    mov eax, STK - 2
    mov dr0, eax
    mov ax, cs
    movzx eax, ax
    shl eax, 4
    add eax, var
    mov dr1, eax
    mov eax, 0x00550305         ; RW0/RW1 = write, LEN0/LEN1 = 2, LE GE, L0 L1
    mov dr7, eax
    mov ax, 0x1234
    mov [var], ax
    nop
    nop
    xor eax, eax
    mov dr7, eax

    mov eax, [r_dr6]
    and eax, 0xF00F
    cmp eax, 0x0001
    je .c1
    mov dx, 0x0100
    call report
.c1:
    movzx eax, byte [count]
    cmp eax, 2
    je .c2
    mov dx, 0x0200
    call report
.c2:
    movzx eax, word [r_ip]
    cmp ax, db_handler
    je .c3
    mov dx, 0x0300
    call report
.c3:
    test bx, bx
    jnz bad
    mov al, 1
    out 0xe0, al
    hlt
bad:
    mov al, 0xff
    out 0xe0, al
    hlt

report:                         ; dx = check << 8, eax = the value seen
    inc bx
    push eax
    movzx eax, dx
    out 0xe4, eax
    pop eax
    out 0xe4, eax
    ret

db_handler:
    inc byte [cs:count]
    cmp byte [cs:count], 1
    jne .ret
    push eax
    push bp
    mov bp, sp
    mov ax, [bp + 6]            ; the frame's IP
    mov [cs:r_ip], ax
    mov eax, dr6
    mov [cs:r_dr6], eax
    xor eax, eax
    mov dr7, eax
    pop bp
    pop eax
.ret:
    iret

align 4
var:    dw 0
count:  db 0
        db 0
r_ip:   dw 0
        dw 0
r_dr6:  dd 0
