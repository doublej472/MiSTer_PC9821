; smc_alias_rep_movsd - REP MOVSD rewrites the code at T through a linear alias of the code page,
; then jumps to T at once.  The jump must run the new bytes: the sum is 0+..+19 = 190.
; Failure data = the sum.
BITS 32
ORG 0
CODE_BASE equ 0x10000
ALIAS equ 0x200000 - CODE_BASE
N equ 2
start:
    mov esp, 0x8000
    xor ebx, ebx
    xor ebp, ebp
    mov dword [0x9000],0xB8909090
    mov dword [0x9004],0
    mov dword [0x9008],0x0D74C301     ; add ebx,eax ; (patched below)
    ; copy current T block to buffer
    cld
    mov esi, CODE_BASE+T
    mov edi, 0x9000
    mov ecx, N
    rep movsd
    mov edx, 20
    jmp T
    align 64
body:
    inc ebp
    mov [0x9004], ebp
    mov esi, 0x9000
    mov edi, ALIAS+CODE_BASE+T
    mov ecx, N
    rep movsd
    jmp T
    align 64
    times 64 nop
T: nop
   nop
   nop
   mov eax, 0
   add ebx, eax
   dec edx
   jnz near body
   cmp ebx, 190
   jne near fail
   mov al, 1
   out 0xe0, al
   hlt
   align 64
fail:
    mov eax, ebx
    out 0xe4, eax
    mov al, 0xff
    out 0xe0, al
    hlt
