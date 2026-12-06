; rep_string_into_salc - INTO and SALC right after a REP string instruction
; test the flags that instruction leaves (or, for STOS/LODS, the flags it
; leaves untouched)
;
; i486 PRM (1992) INTO: "IF OF = 1 THEN Interrupt(4)".  STOS and LODS
; affect no flags; CMPS and SCAS set them by the last comparison made.
; SALC (D6) appears only in the PRM opcode map (A-4), so its result is
; compared with SALC after a CMP that leaves the same CF, not with a value.
;
; 1. SUB (OF=1), REP STOSB CX=1, INTO: trap
; 2. SUB (OF=1), REP LODSB CX=1, INTO: trap
; 3. SUB (OF=1), REP STOSB CX=0, INTO: trap
; 4. REPE CMPSB CX=1, 80h - 01h (OF=1), INTO: trap
; 5. SUB (OF=1), REP STOSD CX=2, INTO: trap
; 6. SUB (OF=1), ADD (OF=0), REP STOSB, INTO: no trap
; 7. REPNE SCASB AL=80h over 7Fh 01h (last OF=1), INTO: trap
; 8. REPNE SCASB AL=40h over 50 30 .. 50 (last CF=1, the one before CF=0),
;    SALC: the same AL as SALC after CMP AL,50h
;
; Results: port 0xE0 status (0x01 pass / 0xFF fail), port 0xE4 the case.
BITS 16
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4

start:
    cli
    xor ax, ax
    mov ss, ax
    mov sp, 0x8000
    mov ds, ax
    mov word [4*4], int4
    mov [4*4+2], cs
    mov ax, 0x3000
    mov ds, ax
    mov es, ax
    cld
    mov word [0x10], 0x8080
    mov word [0x20], 0x0101
    mov word [0x30], 0x017F
    mov dword [0x40], 0x30503050
    mov dword [0x44], 0x30503050
    mov word [0x48], 0x5030

    mov dx, 1
    xor bx, bx
    mov di, 0x100
    mov cx, 1
    mov al, 0x80
    sub al, 1
    rep stosb
    into
    cmp bx, 1
    jne fail

    inc dx
    xor bx, bx
    mov si, 0x10
    mov cx, 1
    mov al, 0x80
    sub al, 1
    rep lodsb
    into
    cmp bx, 1
    jne fail

    inc dx
    xor bx, bx
    xor cx, cx
    mov al, 0x80
    sub al, 1
    rep stosb
    into
    cmp bx, 1
    jne fail

    inc dx
    xor bx, bx
    mov si, 0x10
    mov di, 0x20
    mov cx, 1
    repe cmpsb
    into
    cmp bx, 1
    jne fail

    inc dx
    xor bx, bx
    mov di, 0x100
    mov cx, 2
    mov al, 0x80
    sub al, 1
    rep stosd
    into
    cmp bx, 1
    jne fail

    inc dx
    xor bx, bx
    mov di, 0x100
    mov cx, 1
    mov al, 0x80
    sub al, 1
    add al, 0
    rep stosb
    into
    cmp bx, 0
    jne fail

    inc dx
    xor bx, bx
    mov di, 0x30
    mov cx, 2
    mov al, 0x80
    repne scasb
    into
    cmp bx, 1
    jne fail

    inc dx
    mov al, 0x40
    cmp al, 0x50
    db 0xD6                     ; SALC
    mov bl, al
    mov di, 0x40
    mov cx, 10
    mov al, 0x40
    clc
    repne scasb
    db 0xD6                     ; SALC
    cmp al, bl
    jne fail

    mov al, 0x01
    out STATUS_PORT, al
    hlt

fail:
    movzx eax, dx
    out DATA_PORT, eax
    mov al, 0xFF
    out STATUS_PORT, al
    hlt

int4:
    inc bx
    iret
