; tri2_cr3_all - triage probe (not a contract test): tri_cr3_race with every trial run, twice.
; tri_cr3_race halted at the first #PF, so its row is one trial (trial 0, code lines just copied).
; Here the #PF handler records the trial and resumes at its cont_j; the 8 trials run once (pass 0,
; straight after the set-up) and again (pass 1, every line warmed by pass 0).
; data (E4) = pass 1 T-stub mask << 24 | pass 0 T-stub mask << 16 | pass 1 #PF mask << 8 |
;   pass 0 #PF mask   (bit j: trial j took A's #PF / ran B's stub T_j; every trial faulting in
;   both passes reads 0000FFFFh, every stub running FFFF0000h)
; trap EAX[31:24] = #PFs whose CR2 is not N_j or whose pushed EIP is not N_j's first byte,
;   EAX[23:16] = the pushed EIP[7:0] of the first #PF, EAX[15:8] = its CR2[15:8]
; cr3_walk_race_fault.asm - a prefetch walk that starts under A (where the next
; page N_j is absent) and finishes after MOV CR3 to B (where N_j is present)
; must not deliver the fault computed from A's tables.
;
; Each trial runs "mov cr3,eax" in the last bytes of P_j and falls through into
; N_j, which B maps to T_j. T_j's stub records a marker and returns.
BITS 32
ORG 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
CSBASE      equ 0x10000
NTRIALS     equ 8
PFLAGS      equ 0x23

%define P(j)  (0x11000 + (j)*0x2000)
%define N(j)  (P(j) + 0x1000)
%define T(j)  (0x21000 + (j)*0x1000)

PD_B   equ 0x2000
PT_B   equ 0x3000
V_PASS equ 0x5F00                 ; 0 or 8: the bit offset of the current pass
V_MASK equ 0x5F04                 ; the four masks (data)
V_BAD  equ 0x5F08
V_FIRST equ 0x5F0C                ; 0: no #PF yet
V_FEIP equ 0x5F10
V_FCR2 equ 0x5F14

start:
    cli
    mov esp, 0x0003FF00
    lgdt [cs:gdt_desc]
    lidt [cs:idt_desc]

    ; Address space B (PD_B) is a copy of A's page table (PT_A at 0x1000) with
    ; each N_j redirected to T_j.  A keeps N_j absent.
    cld
    mov esi, 0x1000
    mov edi, PT_B
    mov ecx, 1024
    rep movsd
    mov edi, PD_B
    xor eax, eax
    mov ecx, 1024
    rep stosd
    mov dword [PD_B], PT_B | PFLAGS
%assign j 0
%rep NTRIALS
    mov dword [PT_B + (N(j) >> 12)*4], T(j) | PFLAGS
%assign j j+1
%endrep

    xor eax, eax
    mov [V_PASS], eax
    mov [V_MASK], eax
    mov [V_BAD], eax
    mov [V_FIRST], eax
pass:
    ; Each trial: jump to the end of P_j, switch A -> B, fall into N_j (B maps
    ; it to T_j), the stub records the marker and returns to cont_j.
%assign j 0
%rep NTRIALS
    mov eax, PD_B
    jmp p_end_ %+ j
cont_ %+ j:
    xor eax, eax
    mov cr3, eax               ; back to A for the next trial
%assign j j+1
%endrep
    cmp dword [V_PASS], 0
    jne .done
    mov dword [V_PASS], 8
    jmp pass
.done:
    mov eax, [V_MASK]
    mov dx, DATA_PORT
    out dx, eax
    mov eax, [V_BAD]
    shl eax, 8
    mov al, [V_FEIP]
    shl eax, 8
    mov al, [V_FCR2 + 1]
    shl eax, 8
    mov al, 0xFF
    mov dx, STATUS_PORT
    out dx, al
    hlt

fail:
    mov dx, DATA_PORT
    out dx, eax
    mov al, 0xFF
    mov dx, STATUS_PORT
    out dx, al
    hlt

pf_handler:                     ; [esp] error code, [esp+4] EIP
    push ebx
    push ecx
    mov eax, cr2
    mov ebx, [esp+12]
    cmp dword [V_FIRST], 0
    jne .nf
    mov [V_FIRST], eax
    mov [V_FCR2], eax
    mov [V_FEIP], ebx
.nf:
    mov ecx, eax
    sub ecx, N(0)
    shr ecx, 13                 ; j = (CR2 - N_0) / 2000h
    and ecx, NTRIALS - 1
    mov edx, ecx
    shl edx, 13
    add edx, N(0)
    cmp eax, edx                ; CR2 = N_j
    jne .bad
    sub edx, CSBASE
    cmp ebx, edx                ; pushed EIP = N_j's first byte
    je .ok
.bad:
    inc dword [V_BAD]
.ok:
    mov eax, [cont_tab + CSBASE + ecx*4]
    mov [esp+12], eax
    add ecx, [V_PASS]
    bts [V_MASK], ecx
    pop ecx
    pop ebx
    add esp, 4
    iretd

align 4
cont_tab:
%assign j 0
%rep NTRIALS
    dd cont_ %+ j
%assign j j+1
%endrep

align 8
gdt:
    dq 0
    dq 0x00cf9b010000ffff     ; flat 32-bit code, base 0x10000
    dq 0x00cf93010000ffff     ; flat 32-bit data, base 0x10000
gdt_end:

gdt_desc:
    dw gdt_end - gdt - 1
    dd CSBASE + gdt

align 8
idt:
    times 14 dq 0
    dw pf_handler
    dw 0x0008
    db 0
    db 0x8e                    ; present DPL0 386 interrupt gate
    dw 0
idt_end:

idt_desc:
    dw idt_end - idt - 1
    dd CSBASE + idt

; Pad so "mov cr3,eax" occupies the last 3 bytes of each P_j and execution
; falls through into N_j.
%assign j 0
%rep NTRIALS
    times (P(j) + 0x1000 - CSBASE) - ($ - $$) - 3 db 0x90
p_end_ %+ j:
    mov cr3, eax
%assign j j+1
%endrep

; T_j stubs: only reachable through B's mapping of N_j.
%assign j 0
%rep NTRIALS
    times (T(j) - CSBASE) - ($ - $$) db 0
t_stub_ %+ j:
    mov eax, [V_PASS]
    add eax, 16 + j
    bts [V_MASK], eax
    mov edx, cont_ %+ j
    jmp edx
%assign j j+1
%endrep
