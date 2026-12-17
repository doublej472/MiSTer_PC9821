; expand_down_v86_fault - a virtual-8086 task's #GP is delivered onto an
; expand-down ring-0 stack (the display loader of a PC-9821 game does this:
; its TSS SS0 is type 6, B=1, limit 0).  INT n at IOPL 0 in V86 mode raises
; #GP(0); the frame goes to SS0:ESP0, a protected-mode segment checked by its
; own descriptor (i486 PRM, Limit Checking: type 6 is valid above its limit),
; although EFLAGS.VM is still set while the frame is pushed.
; Fail codes (port E4): 1 wrong saved EIP, 2 wrong saved CS, 3 VM clear in the
; saved EFLAGS, 4 wrong error code, 5 wrong ESP, 6 the B=0 stack's frame.
BITS 16
cpu 386
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
VM86_SEG    equ 0x1000
STACK32     equ 0x68000
STACK16     equ 0x7000

start:
    cli
    cld
    xor ax, ax
    mov ss, ax
    mov sp, 9000h
    mov ax, cs
    mov ds, ax
    lgdt [gdt_desc]
    lidt [idt_desc]
    mov eax, cr0
    or al, 1
    mov cr0, eax
    jmp 08h:protected

protected:
    mov ax, 10h
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 6000h
    mov ax, 20h
    ltr ax
enter_v86:
    push dword VM86_SEG              ; GS
    push dword VM86_SEG              ; FS
    push dword VM86_SEG              ; DS
    push dword VM86_SEG              ; ES
    push dword VM86_SEG              ; SS
    push dword 0x8000                ; ESP
    push dword 0x00020002            ; EFLAGS: VM, IOPL=0
    push dword VM86_SEG              ; CS
    push dword v86_code              ; EIP
    iretd

v86_code:
    int 40h                          ; IOPL < 3: #GP(0)
    jmp $

gp_handler:
    mov ax, 10h
    mov ds, ax
    mov bl, 4
    cmp word [ss:esp], 0             ; the error code's low word
    jne fail
    mov bl, 1
    cmp dword [ss:esp+4], v86_code
    jne fail
    mov bl, 2
    cmp word [ss:esp+8], VM86_SEG
    jne fail
    mov bl, 3
    test byte [ss:esp+14], 2         ; EFLAGS.VM
    jz fail
    cmp byte [pass], 0
    jne second
    mov bl, 5
    cmp esp, STACK32 - 40
    jne fail
    ; the same again on a 16-bit expand-down stack (B=0, limit 0FFFh)
    inc byte [pass]
    mov word [tss+8], 30h
    mov dword [tss+4], STACK16
    mov ax, 10h
    mov ss, ax
    mov sp, 6000h
    jmp enter_v86
second:
    mov bl, 6
    cmp sp, STACK16 - 40
    jne fail
    mov al, 1
    mov dx, STATUS_PORT
    out dx, al
    hlt
fail:
    movzx eax, bl
    mov dx, DATA_PORT
    out dx, eax
    mov al, 0xFF
    mov dx, STATUS_PORT
    out dx, al
    hlt

align 8
gdt:
    dq 0
    dq 0x00009B010000FFFF            ; 08: code 16, base 0x10000
    dq 0x000093010000FFFF            ; 10: data 16, base 0x10000
    dq 0
    dw 67h, tss                      ; 20: 386 TSS, base 0x10000 + tss
    db 1, 89h, 0, 0
    dq 0x0040960000000000            ; 28: expand-down, B=1, base 0, limit 0
    dq 0x0000960400000FFF            ; 30: expand-down, B=0, base 0x40000, limit 0FFFh
gdt_end:
gdt_desc:
    dw gdt_end - gdt - 1
    dd gdt + 0x10000

align 8
idt:
    times 13 dq 0
    dw gp_handler, 08h               ; 13: 386 interrupt gate, selector 08
    db 0, 8eh
    dw 0
idt_end:
idt_desc:
    dw idt_end - idt - 1
    dd idt + 0x10000

align 4
tss:
    dd 0, STACK32, 28h
    times 0x68 - 12 db 0
pass: db 0
