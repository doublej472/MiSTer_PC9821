; smc_alias_mov - an aligned MOV patches the imm32 at T through a linear alias of the code page,
; then jumps to T at once.  The jump must run the patched bytes: the sum is 0+..+39 = 780.
; Failure data = the sum.
BITS 32
ORG 0
CODE_BASE equ 0x10000
ALIAS equ 0x200000 - CODE_BASE
start:
    mov esp, 0x8000
    xor edi, edi
    xor ebx, ebx
    xor esi, esi
    mov ecx, 40
    mov edi, 0x20000
    jmp T
    align 64
body:
    inc esi
    add edi, 64
    mov [ALIAS + CODE_BASE + T + 4], esi

    jmp T
    align 64
    times 64 nop
T: nop
 nop
 nop
 mov eax, 0
    add ebx, eax
    dec ecx
    jnz body
    cmp ebx, 780
    jne fail
    mov al, 1
    out 0xe0, al
    hlt
fail:
    mov eax, ebx
    out 0xe4, eax
    mov al, 0xff
    out 0xe0, al
    hlt
