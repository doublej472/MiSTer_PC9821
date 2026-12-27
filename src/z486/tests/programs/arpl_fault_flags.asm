; arpl_fault_flags - an ARPL whose write takes #PF leaves ZF as it was.
; i486 PRM chapter 9: a fault is reported before the faulting instruction, so
; the frame's EFLAGS image is the one from before it.  The restarted ARPL then
; sets ZF and the RPL.
; Fail codes (port E4): 1 ZF in the frame, 2 #PF count, 3 the result.
BITS 32
ORG 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
CB          equ 0x00010000
RO_PTE      equ 0x1000 + 8 * 4

align 8
gdt:
    dq 0
    dq 0x00cf9b010000ffff     ; 0x08: code, base 0x00010000
    dq 0x00cf93000000ffff     ; 0x10: data, base 0
gdt_end:
gdt_desc:
    dw gdt_end - gdt - 1
    dd CB + gdt
align 8
idt:
    times 14 dq 0
    dw pf_handler, 0x0008
    db 0, 0x8e
    dw 0
idt_desc:
    dw $ - idt - 1
    dd CB + idt

pf_handler:
    push eax
    mov eax, [esp + 16]                 ; EFLAGS image
    mov esi, eax
    inc edi
    or dword [RO_PTE], 2
    mov eax, cr2
    invlpg [eax]
    pop eax
    add esp, 4
    iretd

times 0x200 - ($ - $$) db 0
start:
    lgdt [CB + gdt_desc]
    lidt [CB + idt_desc]
    mov esp, 0x7000
    mov word [0x8000], 0x10

    and dword [RO_PTE], ~2
    invlpg [0x8000]
    xor edi, edi
    mov ecx, 3
    push dword 2                        ; ZF clear, the ARPL sets it
    popfd
    arpl [0x8000], cx
    setz dl
    mov bl, 1
    test esi, 0x40
    jnz fail
    inc ebx
    cmp edi, 1
    jne fail
    inc ebx
    cmp word [0x8000], 0x13
    jne fail
    cmp dl, 1
    jne fail

    mov al, 1
    out STATUS_PORT, al
    hlt
fail:
    movzx eax, bl
    out DATA_PORT, eax
    mov al, 0xff
    out STATUS_PORT, al
    hlt
