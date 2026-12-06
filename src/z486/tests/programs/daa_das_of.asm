; daa_das_of - DAA and DAS set OF to the signed overflow of AL plus / minus
; their correction (06h, 60h or 66h)
;
; The Intel486 PRM leaves OF undefined after DAA and DAS.  A real Am486DX4
; (the Xe10's) sets it to the overflow of the correcting add or subtract:
; DAA 79h with CF=1 -> D9h OF=1, 3Ch with CF=1 -> A2h OF=1; DAS 9Ah -> 34h
; OF=1, A0h -> 40h OF=1, 99h with CF=1 -> 39h OF=1; DAA 99h with CF=1 ->
; F9h OF=0 (PC-9821 core docs/probes/CPUEDGE-XE10.TXT, rows I-DAA and
; I-DAS: every trial, of 64, fits the rule).
;
; Each case loads AL and FLAGS, runs the adjust and checks AL and OF.
; Fail (port E4): (case << 8) | check (1 AL, 2 OF), then the value seen.
BITS 16
ORG 0

%macro CASE 5   ; case, AL, FLAGS in, 27h DAA / 2Fh DAS, expected AL | OF << 8
    mov ax, %3
    push ax
    popf
    mov al, %2
    db %4
    pushf
    pop cx
    mov dx, (%1 << 8)
    mov di, %5
    call check
%endmacro

start:
    cli
    xor ax, ax
    mov ss, ax
    mov sp, 0x7000
    mov ax, cs
    mov ds, ax
    xor bx, bx
    CASE 1, 0x79, 0x0003, 0x27, 0x1D9
    CASE 2, 0x3C, 0x0003, 0x27, 0x1A2
    CASE 3, 0x3C, 0x0002, 0x27, 0x042
    CASE 4, 0x99, 0x0803, 0x27, 0x0F9
    CASE 5, 0x9A, 0x0002, 0x2F, 0x134
    CASE 6, 0xA0, 0x0002, 0x2F, 0x140
    CASE 7, 0x99, 0x0003, 0x2F, 0x139
    CASE 8, 0x66, 0x0803, 0x2F, 0x006
    test bx, bx
    jnz bad
    mov al, 1
    out 0xe0, al
    hlt
bad:
    mov al, 0xff
    out 0xe0, al
    hlt

check:                          ; al = AL, cx = FLAGS, di = expected, dx = case << 8
    mov si, di
    and si, 0xFF
    movzx ax, al
    cmp ax, si
    je .of
    push dx
    or dl, 1
    call report
    pop dx
.of:
    mov ax, cx
    shr ax, 11
    and ax, 1
    mov si, di
    shr si, 8
    cmp ax, si
    je .ok
    or dl, 2
    mov ax, cx
    call report
.ok:
    ret

report:                         ; dx = (case << 8) | check, ax = the value seen
    inc bx
    push eax
    movzx eax, dx
    out 0xe4, eax
    pop eax
    movzx eax, ax
    out 0xe4, eax
    ret

