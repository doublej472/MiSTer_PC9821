; hw_dbg_pf_err - the debug tap's sel 0x19 holds the last page fault's error
; code. A supervisor write to a not-present page pushes error code 2 (P=0,
; W/R=1, U/S=0: Intel486 PRM 9.9.14); the handler checks the pushed code and
; halts, and the bench (+expect_pf_err=2) reads sel 0x19 at the HLT.

BITS 32
org 0

STATUS_PORT equ 0xE0
FAULT_OFF   equ 0x00001000

align 8
gdt:
    dq 0
    dq 0x00cf9b010000ffff
    dq 0x20cf93000000ffff
    dq 0x30cf93000000ffff
gdt_end:

gdt_desc:
    dw gdt_end - gdt - 1
    dd 0x00010000 + gdt

pf_handler:
    cmp dword [ss:esp], 2
    jne fail
    mov al, 1
    out STATUS_PORT, al
    hlt

align 8
idt:
    times 14 dq 0
    dw pf_handler
    dw 0x0008
    db 0
    db 0x8e
    dw 0
idt_end:

idt_desc:
    dw idt_end - idt - 1
    dd 0x00010000 + idt

times 0x200 - ($ - $$) db 0x90
start:
    cli
    lgdt [cs:gdt_desc]
    lidt [cs:idt_desc]
    mov esp, 0x8000
    mov dword [FAULT_OFF], 1

fail:
    mov al, 0xff
    out STATUS_PORT, al
    hlt

times 0x400 - ($ - $$) db 0
