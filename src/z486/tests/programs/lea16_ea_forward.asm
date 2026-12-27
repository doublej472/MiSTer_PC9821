; lea16_ea_forward - a 16-bit LEA replaces only bits 15:0 of its register
; (i486 PRM, LEA; 3.1 general registers).  The instruction before it loads the
; whole register and the one after it uses the register in an address, so the
; address needs the upper half of the first and the lower half of the second.
; Fail codes (port E4): 1 MOV r32,m32 first, 2 LEA r32 first, 3 the register as
; index, 4 a store address, 5 MOV r8 first.
BITS 32
cpu 386
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
ptr_ok      equ 30300h

start:
    mov esp, 9000h
    mov dword [30100h], 11111111h    ; the right address
    mov dword [40100h], 22222222h    ; the stale upper half
    mov dword [ptr_ok], 30000h
    mov edi, 30000h
    mov ebx, 100h
    mov ebp, 8                       ; later rounds run from warm caches
again:
    mov dl, 1
    mov eax, 40000h
    nop
    nop
    nop
    nop
    mov eax, [ptr_ok]
    lea ax, [ebx]
    mov ecx, [eax]
    cmp ecx, 11111111h
    jne near fail

    mov dl, 2
    mov eax, 40000h
    nop
    nop
    nop
    nop
    lea eax, [edi+4]
    lea ax, [ebx]
    mov ecx, [eax]
    cmp ecx, 11111111h
    jne near fail

    mov dl, 3
    mov eax, 40000h
    nop
    nop
    nop
    nop
    mov eax, [ptr_ok]
    lea ax, [ebx]
    mov ecx, [eax*1+0]
    cmp ecx, 11111111h
    jne near fail

    mov dl, 4
    mov eax, 40000h
    mov dword [30200h], 0
    nop
    nop
    nop
    nop
    mov eax, [ptr_ok]
    lea ax, [ebx+100h]
    mov [eax], ebp
    cmp [30200h], ebp
    jne near fail

    mov dl, 5
    mov eax, 30000h
    nop
    nop
    nop
    nop
    mov al, [ptr_ok]
    lea ax, [ebx]
    mov ecx, [eax]
    cmp ecx, 11111111h
    jne near fail

    dec ebp
    jnz near again
    mov al, 1
    mov dx, STATUS_PORT
    out dx, al
    hlt
fail:
    movzx eax, dl
    mov dx, DATA_PORT
    out dx, eax
    mov al, 0xFF
    mov dx, STATUS_PORT
    out dx, al
    hlt
