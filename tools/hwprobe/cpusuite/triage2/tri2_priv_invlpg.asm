; tri2_priv_invlpg - triage probe (not a contract test): does INVLPG at CPL3 take effect?
; tri_priv_mask (data=00000007) showed only that INVLPG, WBINVD and INVD raise no #GP(0) at CPL3;
; with paging off a NOP looks the same. Here paging is on (the first 4 MiB identity-mapped, user,
; writable) and CPL3 code: reads X (linear 40000h -> physical 40000h, AAAAAAAAh) so its TLB entry
; is loaded, points X's PTE at physical 41000h (BBBBBBBBh), reads X again (the TLB entry is not
; re-read: AAh), runs INVLPG [X], and reads X a third time: BBh when INVLPG invalidated the entry,
; AAh when it did nothing. A #GP(0) is counted and the next instruction resumed.
; data (E4) = #GP count << 16 | the second read's low byte << 8 | the third read's low byte
;   (INVLPG executes, no #GP: 0000AABBh; ignored, no #GP: 0000AAAAh; #GP: 0001AAAAh)
BITS 16
org 0

SEL_CODE0   equ 0x08
SEL_DATA0   equ 0x10
SEL_CODE3   equ 0x18
SEL_DATA3   equ 0x20
SEL_TSS     equ 0x28
R3_STACK    equ 0x00003000
R0_STACK    equ 0x00014000
PD          equ 0x00020000
PT          equ 0x00021000
X           equ 0x00040000

start:
    cli
    cld
    mov ax, cs
    mov ds, ax
    lgdt [gdt_desc]
    lidt [idt_desc]
    mov eax, cr0
    or  al, 1
    mov cr0, eax
    jmp SEL_CODE0:pm

BITS 32
pm:
    mov ax, SEL_DATA0
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov esp, R0_STACK
    mov ax, SEL_TSS
    ltr ax
    ; the page directory and one table: 0-3FFFFFh identity, present, writable, user
    mov edi, PD
    xor eax, eax
    mov ecx, 1024
    rep stosd
    mov dword [PD], PT | 7
    mov edi, PT
    mov eax, 7
    mov ecx, 1024
.pt:
    stosd
    add eax, 0x1000
    loop .pt
    mov dword [X], 0xAAAAAAAA
    mov dword [X + 0x1000], 0xBBBBBBBB
    xor ebp, ebp                ; #GP count
    mov eax, PD
    mov cr3, eax
    mov eax, cr0
    or eax, 0x80000000
    mov cr0, eax
    jmp .pg
.pg:
    push dword SEL_DATA3 | 3
    push dword R3_STACK
    push dword 0x002
    push dword SEL_CODE3 | 3
    push dword ring3_entry
    iretd

ring3_entry:
    mov ax, SEL_DATA3 | 3
    mov ds, ax
    mov es, ax
    mov eax, [X]                ; the TLB entry for X
    mov dword [PT + (X >> 12) * 4], (X + 0x1000) | 7
    mov ebx, [X]                ; through the old entry
    mov edi, .after
    invlpg [X]
.after:
    mov ecx, [X]
    int 0x21

gp_handler:
    cmp dword [esp], 0
    jne bad0
    inc ebp
    mov [esp+4], edi
    add esp, 4
    iretd
bad0:
    mov eax, 0x66000000
    jmp report

pass_handler:
    mov eax, ebp
    shl eax, 8
    mov al, bl
    shl eax, 8
    mov al, cl
report:
    out 0xE4, eax
    mov al, 0xff
    out 0xE0, al
    hlt

align 8
gdt:
    dq 0
    dq 0x00cf9b010000ffff
    dq 0x00cf93000000ffff
    dq 0x00cffb010000ffff
    dq 0x00cff3000000ffff
tss_desc:
    dw 0x0067
    dw tss
    db 0x01
    db 0x89
    db 0x00
    db 0x00
gdt_end:
gdt_desc:
    dw gdt_end - gdt - 1
    dd gdt + 0x10000

%macro GATE 2
    dw %1
    dw SEL_CODE0
    db 0, %2
    dw 0
%endmacro
align 8
idt:
    times 13 dq 0
    GATE gp_handler, 0x8e
    times (0x21 - 14) dq 0
    GATE pass_handler, 0xee
idt_end:
idt_desc:
    dw idt_end - idt - 1
    dd idt + 0x10000

align 4
tss:
    dd 0, R0_STACK, SEL_DATA0, 0, 0, 0, 0, 0
    dd 0, 0, 0, 0, 0, 0, 0, 0
    dd 0, 0, 0, 0, 0, 0, 0, 0
    dw 0, 104
