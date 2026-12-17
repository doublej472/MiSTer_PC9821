; hz_walk_ad_load - a load or RMW of a page-table entry right after the access whose
; page walk sets that entry's Accessed / Dirty bit. The walk belongs to the older
; instruction, so the younger one sees the bit, and a younger RMW must keep it (a
; lost Dirty bit is a page the OS throws away unwritten).
;
; Every trial runs with 0..3 NOPs between the two instructions and with the entry
; cached. Failure data (port 0xe4) = bitmask, bit = trial * 4 + pad:
;   0 load, then load of the PTE (A)         1 store, then load of the PTE (D)
;   2 store, then AND [PTE], ~A (D kept)     3 store, then XCHG with the PTE (D)
;   4 PUSH to a clean page, then load (D)    5 load, then load of the PDE (A)
;   6 store split into a clean page (D)      7 ADD [mem], then BTR of the PTE's A (D)
BITS 32
ORG 0
PT0    equ 0x1000
PT1    equ 0x2000
L_PG   equ 0x40000                  ; the page under test (page table 0)
PTE    equ PT0 + (L_PG >> 12) * 4
L_PG4  equ 0x400000                 ; its own page table (PDE 1)
PDE4   equ 4

start:
    mov esp, 0x8000
    xor edi, edi

%macro prep 1                       ; PTE flags; the entry stays in the D-cache
    mov dword [PTE], L_PG | %1
    invlpg [L_PG]
    mov eax, [PTE]
    xor edx, edx
    settle
%endmacro
%macro settle 0            ; drain the pipeline
    jmp short %%n
%%n:
%endmacro
%macro check 3                      ; register, expected, bit
    cmp %1, %2
    je %%ok
    or edi, 1 << (%3)
%%ok:
%endmacro

%assign p 0
%rep 4
    ; 0: a load sets A
    prep 0x03
    mov eax, [L_PG]
    times p nop
    mov ebx, [PTE]
    check ebx, L_PG | 0x23, 0 + p

    ; 1: a store sets D
    prep 0x23
    mov eax, [L_PG]
    mov dword [L_PG + 4], 1
    times p nop
    mov ebx, [PTE]
    check ebx, L_PG | 0x63, 4 + p

    ; 2: an RMW that clears A keeps D
    prep 0x23
    mov eax, [L_PG]
    mov dword [L_PG + 4], 1
    times p nop
    and dword [PTE], ~0x20
    check dword [PTE], L_PG | 0x43, 8 + p

    ; 3: XCHG returns D
    prep 0x23
    mov ebx, L_PG | 0x03
    mov dword [L_PG + 4], 1
    times p nop
    xchg ebx, [PTE]
    check ebx, L_PG | 0x63, 12 + p

    ; 4: PUSH
    prep 0x23
    mov ecx, esp
    mov esp, L_PG + 0x800
    push eax
    times p nop
    mov ebx, [PTE]
    mov esp, ecx
    check ebx, L_PG | 0x63, 16 + p

    ; 5: the PDE
    mov dword [PDE4], PT1 | 0x07
    invlpg [L_PG4]
    mov eax, [PDE4]
    settle
    mov eax, [L_PG4]
    times p nop
    mov ebx, [PDE4]
    check ebx, PT1 | 0x27, 20 + p

    ; 6: a store crossing into the page
    prep 0x23
    mov dword [L_PG - 2], 0x12345678
    times p nop
    mov ebx, [PTE]
    check ebx, L_PG | 0x63, 24 + p

    ; 7: RMW, then RMW
    prep 0x23
    mov ecx, 1
    add [L_PG + 8], ecx
    times p nop
    btr dword [PTE], 5
    check dword [PTE], L_PG | 0x43, 28 + p
%assign p p + 1
%endrep

    test edi, edi
    jnz fail
    mov al, 1
    out 0xe0, al
    hlt
fail:
    mov eax, edi
    out 0xe4, eax
    mov al, 0xff
    out 0xe0, al
    hlt
