; rep_prefix_first - CMPS/SCAS with both F2 and F3: the first of the two
; prefixes chooses the repeat condition
;
; The manuals do not say which wins.  A real Am486DX4 (the Xe10's) repeats
; F3 F2 CMPSB / SCASB as REPE and F2 F3 as REPNE: over four equal bytes F3 F2
; ends with ECX 0 and F2 F3 stops after the first element with ECX 3, for
; CMPSB and SCASB alike (PC-9821 core docs/probes/CPUEDGE-XE10.TXT, row
; K-REP-BOTH).  LOCK keeps its #UD whichever position it takes (Intel486
; PRM, LOCK).
;
; Each case runs one doubly prefixed string instruction over four equal
; bytes with ECX 4 and checks ECX.  Fail (port E4): (case << 8), then ECX.
BITS 16
ORG 0

start:
    cli
    cld
    xor ax, ax
    mov ss, ax
    mov sp, 0x7000
    mov ax, cs
    mov ds, ax
    mov es, ax
    xor bx, bx

    ; 1: F3 F2 CMPSB -> REPE: ECX 0
    mov ecx, 4
    mov si, sa
    mov di, sb
    db 0xf3, 0xf2, 0xa6
    mov dx, 0x0100
    mov eax, 0
    call check
    ; 2: F2 F3 CMPSB -> REPNE: ECX 3
    mov ecx, 4
    mov si, sa
    mov di, sb
    db 0xf2, 0xf3, 0xa6
    mov dx, 0x0200
    mov eax, 3
    call check
    ; 3: F3 F2 SCASB, AL = 'A' -> REPE: ECX 0
    mov ecx, 4
    mov al, 'A'
    mov di, sb
    db 0xf3, 0xf2, 0xae
    mov dx, 0x0300
    mov eax, 0
    call check
    ; 4: F2 F3 SCASB -> REPNE: ECX 3
    mov ecx, 4
    mov al, 'A'
    mov di, sb
    db 0xf2, 0xf3, 0xae
    mov dx, 0x0400
    mov eax, 3
    call check

    test bx, bx
    jnz bad
    mov al, 1
    out 0xe0, al
    hlt
bad:
    mov al, 0xff
    out 0xe0, al
    hlt

check:                          ; dx = case << 8, eax = the expected ECX
    cmp ecx, eax
    je .ok
    inc bx
    movzx eax, dx
    out 0xe4, eax
    mov eax, ecx
    out 0xe4, eax
.ok:
    ret

sa:     db 'AAAA'
sb:     db 'AAAA'
