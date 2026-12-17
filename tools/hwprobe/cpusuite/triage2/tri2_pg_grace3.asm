; tri2_pg_grace3 - triage probe (not a contract test): tri_pg_grace{0,8,13} under the sled at line offset 3 (MOV CR0 in bytes 0-2 of the sled's own line).
; Linear 10000h (this code page) maps to physical 30000h once paging is on; 30000h holds a copy of
; this page whose 64-byte sled after MOV CR0 is INC ECX (41h) instead of NOP (90h).
; data (E4) = ECX = sled bytes executed from the TRANSLATED copy. The sled starts 3 bytes into a
; 16-byte line. trap EAX[31:8] = 3h.
BITS 32
ORG 0
SLED equ 64
start:
    cli
    mov esp, 0x8000
    cld
    mov esi, 0x10000
    mov edi, 0x30000
    mov ecx, 0x1000 / 4
    rep movsd
    mov edi, 0x30000 + sled
    mov ecx, SLED
    mov al, 0x41
    rep stosb
    xor ecx, ecx
    mov eax, cr0
    or eax, 0x80000000
    jmp pre
    align 16
    times 16 + 3 - 3 db 0x90
pre:
    mov cr0, eax                 ; 3 bytes: the sled starts 3 bytes into a line
sled:
    times SLED db 0x90
    mov eax, ecx
    out 0xe4, eax
    mov eax, 0x3 << 8
    mov al, 0xff
    out 0xe0, al
    hlt
