; mov_crdr_mod - MOV to/from CR and DR ignore the ModR/M mod field: the
; instruction is three bytes (four with 67h), the r/m field names a register,
; and no displacement or SIB byte is consumed
;
; Intel SDM vol. 2, MOV-Move to/from Control Registers and Debug Registers:
; "The 2 bits in the mod field are ignored"; the Intel486 PRM's MOV page
; says they "are always 11".  A real Am486DX4 (the Xe10's) runs
; 0F 20 06 / 46 / 86 and 0F 21 06 as three-byte register forms: the bytes
; after them run as XOR AL,imm8 (AL = 12h / 90h) and ESI receives the
; register (PC-9821 core docs/probes/CPUEDGE-XE10.TXT, row M-SREG-CRMOD,
; trials m_cr06, m_cr46, m_cr86, m_dr06).
;
; Each case clears EAX, plants 5A5A5A5Ah in the r/m register, runs the bytes
; and checks AL (the XOR AL,imm8 that follows) and the r/m register.
; Fail (port E4): (case << 8) | check (1 AL, 2 the r/m register), then the
; value seen.
BITS 16
ORG 0

start:
    cli
    xor ax, ax
    mov ss, ax
    mov sp, 0x7000
    mov ax, cs
    mov ds, ax
    xor bx, bx
    mov ecx, cr0
    mov [cr0v], ecx
    xor ecx, ecx
    mov dr0, ecx

    ; 1: MOV ESI,CR0 with mod 00, r/m 110 (a disp16 form): 0F 20 06
    xor eax, eax
    mov esi, 0x5a5a5a5a
    db 0x0f, 0x20, 0x06, 0x34, 0x12, 0x90, 0x90
    mov dx, 0x0100
    mov edi, [cr0v]
    call check_esi_12
    ; 2: mod 01 (disp8): 0F 20 46
    xor eax, eax
    mov esi, 0x5a5a5a5a
    db 0x0f, 0x20, 0x46, 0x34, 0x90, 0x90
    mov dx, 0x0200
    cmp al, 0x90
    je .c2
    call fail_al
.c2:
    cmp esi, [cr0v]
    je .c2b
    mov eax, esi
    or dl, 2
    call report
.c2b:
    ; 3: mod 10 (disp16): 0F 20 86
    xor eax, eax
    mov esi, 0x5a5a5a5a
    db 0x0f, 0x20, 0x86, 0x34, 0x12, 0x90, 0x90
    mov dx, 0x0300
    mov edi, [cr0v]
    call check_esi_12
    ; 4: MOV ESI,DR0 with mod 00: 0F 21 06
    xor eax, eax
    mov esi, 0x5a5a5a5a
    db 0x0f, 0x21, 0x06, 0x34, 0x12, 0x90, 0x90
    mov dx, 0x0400
    xor edi, edi
    call check_esi_12
    ; 5: MOV CR0,ESI with mod 00: 0F 22 06 (ESI = CR0 as read)
    xor eax, eax
    mov esi, [cr0v]
    db 0x0f, 0x22, 0x06, 0x34, 0x12, 0x90, 0x90
    mov dx, 0x0500
    mov edi, [cr0v]
    call check_esi_12
    mov ecx, cr0                ; CR0 as the write left it (ET reads 1)
    mov [cr0v], ecx
    ; 6: MOV DR0,ESI with mod 00: 0F 23 06, then DR0 read back
    xor eax, eax
    mov esi, 0x00012340
    db 0x0f, 0x23, 0x06, 0x34, 0x12, 0x90, 0x90
    mov esi, dr0
    mov dx, 0x0600
    mov edi, 0x00012340
    call check_esi_12
    ; 7: 32-bit addressing, mod 00 r/m 101 (a disp32 form): 67 0F 20 05
    xor eax, eax
    mov ebp, 0x5a5a5a5a
    db 0x67, 0x0f, 0x20, 0x05, 0x34, 0x12, 0x90, 0x90, 0x90, 0x90
    mov esi, ebp
    mov dx, 0x0700
    mov edi, [cr0v]
    call check_esi_12
    ; 8: 32-bit addressing, mod 01 r/m 110 (disp8): 67 0F 20 46
    xor eax, eax
    mov esi, 0x5a5a5a5a
    db 0x67, 0x0f, 0x20, 0x46, 0x34, 0x12, 0x90, 0x90, 0x90
    mov dx, 0x0800
    mov edi, [cr0v]
    call check_esi_12

    xor ecx, ecx
    mov dr0, ecx
    test bx, bx
    jnz bad
    mov al, 1
    out 0xe0, al
    hlt
bad:
    mov al, 0xff
    out 0xe0, al
    hlt

check_esi_12:                   ; dx = case << 8, edi = the r/m register's value
    cmp al, 0x12
    je .r
    call fail_al
.r:
    cmp esi, edi
    je .d
    mov eax, esi
    or dl, 2
    call report
.d:
    ret

fail_al:
    push dx
    or dl, 1
    call report
    pop dx
    ret

report:                         ; dx = (case << 8) | check, eax = the value seen
    inc bx
    push eax
    movzx eax, dx
    out 0xe4, eax
    pop eax
    out 0xe4, eax
    ret

align 4
cr0v:   dd 0
