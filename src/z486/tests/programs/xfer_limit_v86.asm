; xfer_limit_v86 - a V86-mode JMP / CALL to an offset beyond the CS limit
; faults at the transfer: #GP(0) with the transfer's CS:EIP and the guest's
; ESP before it in the frame, nothing pushed by a CALL
;
; Intel SDM vol. 2, JMP and CALL Operation (every mode): "IF tempEIP is not
; within code segment limit THEN #GP(0)".  A real Am486DX4 (the Xe10's)
; faults at the transfer for near and far JMP and CALL with a 32-bit offset
; 1F800h in V86 mode (PC-9821 core docs/probes/CPUEDGE-XE10.TXT, rows
; A-V86-JMPN, A-V86-CALLN, A-V86-JMPF, A-V86-CALLF: at=INSN, error code 0,
; the frame's EIP the transfer's and its ESP the guest's before it).
;
; Each case enters V86 at its transfer with ESP = VM86_SP; the #GP handler
; checks the frame and re-enters V86 at the next case.  Fail (port E4):
; (case << 24) | (check << 16) | the low word seen: check 1 error code, 2
; EIP, 3 CS, 4 ESP.
BITS 16
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
VEC_GP      equ 0x0D
SEL_CODE0   equ 0x08
SEL_DATA0   equ 0x10
SEL_STACK0  equ 0x18
SEL_TSS     equ 0x20
STACK0_TOP  equ 0x0FD8
VM86_SEG    equ 0x1000
VM86_SP     equ 0xE100
TARGET      equ 0x0001F800
NCASE       equ 4

start:
    cli
    cld
    mov ax, cs
    mov ds, ax
    lgdt [gdt_desc]
    lidt [idt_desc]
    mov eax, cr0
    or  eax, 1
    mov cr0, eax
    jmp SEL_CODE0:pm16_entry

pm16_entry:
    mov ax, SEL_DATA0
    mov ds, ax
    mov es, ax
    mov ax, SEL_STACK0
    mov ss, ax
    mov sp, STACK0_TOP
    mov ax, SEL_TSS
    ltr ax
    ; a failure stub at VM86_SEG:F800h, run by a core that truncates the target
    mov di, 0xF800
    mov si, stub
    mov cx, stub_len
    rep movsb
    xor ebx, ebx                 ; case
    push dword VM86_SEG          ; GS
    push dword VM86_SEG          ; FS
    push dword VM86_SEG          ; DS
    push dword VM86_SEG          ; ES
    push dword VM86_SEG          ; SS
    push dword VM86_SP           ; ESP
    push dword 0x00023002        ; EFLAGS: VM=1, IOPL=3
    push dword VM86_SEG          ; CS
    push dword i0                ; EIP
    mov eax, TARGET
    iretd

; the V86 cases: EAX = TARGET is set by the monitor's frame below
i0: jmp eax
    jmp stub
i1: call eax
    jmp stub
i2: db 0x66, 0xEA
    dd TARGET
    dw VM86_SEG
    jmp stub
i3: db 0x66, 0x9A
    dd TARGET
    dw VM86_SEG
    jmp stub

; #GP: [bp] error code, +4 EIP, +8 CS, +0C EFLAGS, +10 ESP, +14 SS
gp_handler:
    mov bp, sp
    mov ax, SEL_DATA0
    mov ds, ax
    mov ecx, ebx
    shl ecx, 24
    mov eax, [ss:bp + 0x00]
    cmp eax, 0
    mov edx, 0x00010000
    jne fail
    mov eax, [ss:bp + 0x04]
    mov di, bx
    add di, di
    movzx esi, word [x_ip + di]
    cmp eax, esi
    mov edx, 0x00020000
    jne fail
    mov eax, [ss:bp + 0x08]
    cmp eax, VM86_SEG
    mov edx, 0x00030000
    jne fail
    mov eax, [ss:bp + 0x10]
    cmp eax, VM86_SP
    mov edx, 0x00040000
    jne fail
    inc bx
    cmp bx, NCASE
    jae pass
    mov di, bx
    add di, di
    movzx eax, word [x_ip + di]
    mov [ss:bp + 0x04], eax
    mov dword [ss:bp + 0x10], VM86_SP
    mov eax, TARGET
    add sp, 4
    iretd

pass:
    mov al, 1
    out STATUS_PORT, al
    hlt
    jmp $

fail:                           ; ecx = case << 24, edx = check << 16, eax = seen
    and eax, 0xFFFF
    or eax, ecx
    or eax, edx
    out DATA_PORT, eax
    mov al, 0xFF
    out STATUS_PORT, al
    hlt
    jmp $

stub:
    mov al, 0xff
    out STATUS_PORT, al
    hlt
stub_len equ $ - stub

x_ip:   dw i0, i1, i2, i3

align 8
gdt:
    dq 0x0000000000000000

    ; Ring-0 USE16 code, base=0x10000, limit=0xffff.
    dw 0xffff
    dw 0x0000
    db 0x01
    db 10011011b
    db 00000000b
    db 0x00

    ; Ring-0 USE16 data, base=0x10000, limit=0xffff.
    dw 0xffff
    dw 0x0000
    db 0x01
    db 10010011b
    db 00000000b
    db 0x00

    ; Ring-0 USE16 stack, base=0x12000, limit=0x0fff.
    dw 0x0fff
    dw 0x2000
    db 0x01
    db 10010011b
    db 00000000b
    db 0x00

    ; 32-bit TSS, base=0x10000+tss, limit=0x67.
tss_desc:
    dw 0x0067
    dw tss
    db 0x01
    db 10001001b
    db 00000000b
    db 0x00
gdt_end:

gdt_desc:
    dw gdt_end - gdt - 1
    dd gdt + 0x00010000

align 8
idt:
    times VEC_GP dq 0

    ; #GP: 386 interrupt gate, DPL=0, target USE16 ring-0 code.
    dw gp_handler
    dw SEL_CODE0
    db 0
    db 10001110b
    dw 0

    times (256 - VEC_GP - 1) dq 0
idt_end:

idt_desc:
    dw idt_end - idt - 1
    dd idt + 0x00010000

align 4
tss:
    dd 0                    ; +00 backlink
    dd STACK0_TOP           ; +04 ESP0
    dd SEL_STACK0           ; +08 SS0
    dd 0                    ; +0C ESP1
    dd 0                    ; +10 SS1
    dd 0                    ; +14 ESP2
    dd 0                    ; +18 SS2
    dd 0                    ; +1C CR3
    dd 0                    ; +20 EIP
    dd 0                    ; +24 EFLAGS
    dd 0                    ; +28 EAX
    dd 0                    ; +2C ECX
    dd 0                    ; +30 EDX
    dd 0                    ; +34 EBX
    dd 0                    ; +38 ESP
    dd 0                    ; +3C EBP
    dd 0                    ; +40 ESI
    dd 0                    ; +44 EDI
    dd 0                    ; +48 ES
    dd 0                    ; +4C CS
    dd 0                    ; +50 SS
    dd 0                    ; +54 DS
    dd 0                    ; +58 FS
    dd 0                    ; +5C GS
    dd 0                    ; +60 LDTR
    dw 0                    ; +64 debug trap
    dw 104                  ; +66 IOPB offset
