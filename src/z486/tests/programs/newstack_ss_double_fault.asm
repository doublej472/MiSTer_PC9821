; newstack_ss_double_fault - an inner stack that can hold no frame ends in #DF.
; INT 40h in V86 mode (IOPL 0) raises #GP(0); SS0 is too small for the frame, so
; its delivery raises #SS (exc_newstack_ss), whose handler is an interrupt gate
; to the same inner stack.  That second #SS follows a #SS: i486 PRM Table 9-4,
; contributory after contributory, is a double fault, and the #DF task gate
; must run.  Second round: INT n from V86 at IOPL 3, whose own first fault is
; the #SS.
; Fail codes (port E4): 1 a handler ran on the unusable stack, 2 #DF count,
; 3 #DF error code not 0.  Repeating the #SS for ever ends in a timeout.
BITS 16
cpu 386
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
VM86_SEG    equ 0x1000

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
    mov eax, 0x00020002              ; VM, IOPL 0
enter_v86:
    push dword VM86_SEG              ; GS
    push dword VM86_SEG              ; FS
    push dword VM86_SEG              ; DS
    push dword VM86_SEG              ; ES
    push dword VM86_SEG              ; SS
    push dword 0x8000                ; ESP
    push eax
    push dword VM86_SEG              ; CS
    push dword v86_code              ; EIP
    iretd

v86_code:
    int 40h
    jmp $

df_task:
    pop eax                          ; the #DF error code
    mov bl, 3
    test ax, ax
    jnz fail
    inc byte [count]
    cmp byte [count], 2
    je pass
    mov bl, 2
    ja fail
    ; again from V86 at IOPL 3, with TR back on the first TSS
    mov byte [gdt+25h], 89h
    mov byte [gdt+2dh], 89h
    pushfd
    and dword [esp], ~4000h          ; NT
    popfd
    mov ax, 20h
    ltr ax
    mov word [tss2+20h], df_task
    mov word [tss2+38h], 5000h
    mov eax, 0x00023002
    jmp enter_v86
pass:
    mov al, 1
    mov dx, STATUS_PORT
    out dx, al
    hlt

on_bad_stack:
    mov ax, 10h
    mov ds, ax
    mov bl, 1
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
    dq 0x000093040000000F            ; 18: the inner stack, limit 0Fh
    dw 67h, tss                      ; 20: 386 TSS
    db 1, 89h, 0, 0
    dw 67h, tss2                     ; 28: 386 TSS of the #DF task
    db 1, 89h, 0, 0
gdt_end:
gdt_desc:
    dw gdt_end - gdt - 1
    dd gdt + 0x10000

align 8
idt:
    times 8 dq 0
    dw 0, 28h                        ; 8: task gate
    db 0, 85h
    dw 0
    times 3 dq 0
    dw on_bad_stack, 08h             ; 12, 13: 386 interrupt gates
    db 0, 8eh
    dw 0
    dw on_bad_stack, 08h
    db 0, 8eh
    dw 0
    times (40h - 14) dq 0
    dw on_bad_stack, 08h             ; 40h: DPL 3
    db 0, 0eeh
    dw 0
idt_end:
idt_desc:
    dw idt_end - idt - 1
    dd idt + 0x10000

align 4
tss:
    dd 0, 10h, 18h
    times 0x68 - 12 db 0
tss2:
    times 0x20 db 0
    dd df_task, 2                    ; EIP, EFLAGS
    dd 0, 0, 0, 0, 5000h, 0, 0, 0
    dd 10h, 08h, 10h, 10h, 0, 0, 0
    dd 0x680000
count: db 0
