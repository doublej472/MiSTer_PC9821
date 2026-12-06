; task_switch_cs_accessed - a task switch sets the new CS descriptor's
; Accessed bit, also when the TSS selector's value exceeds the new CS limit
;
; i486 PRM (1992) 5.1.3 (p. 5-13): "If the Type field then is set to a value
; for a segment which has not been accessed, the processor restores the value
; if the segment is accessed."  Table 7-1 (p. 7-11), "Checks Made during a
; Task Switch", has no check of the new EIP against the new CS limit.
;
; Each new task's code segment has A clear and limit 3Fh, below the value of
; its TSS selector (48h, 50h).
; 1. JMP to TSS 48h: in the new task, its CS descriptor has A set.
; 2. INT 40h through a task gate to TSS 50h: likewise.
;
; Results: port 0xE0 status (0x01 pass / 0xFF fail), port 0xE4 the case.

BITS 16
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4

SEL_CODE    equ 0x08
SEL_DATA    equ 0x10
SEL_TSS0    equ 0x40
SEL_TSS1    equ 0x48
SEL_TSS2    equ 0x50
SEL_CS1     equ 0x58
SEL_CS2     equ 0x60
BASE        equ 0x00010000

start:
    cli
    lgdt [cs:gdt_desc]
    lidt [cs:idt_desc]
    mov eax, cr0
    or eax, 1
    mov cr0, eax
    jmp dword SEL_CODE:pm_entry

BITS 32
pm_entry:
    mov ax, SEL_DATA
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov esp, 0x3000
    mov ax, SEL_TSS0
    ltr ax
    jmp SEL_TSS1:0
    mov eax, 0x0101                 ; came back
    jmp fail

fail:
    out DATA_PORT, eax
    mov al, 0xFF
    out STATUS_PORT, al
    hlt
pass:
    mov al, 0x01
    out STATUS_PORT, al
    hlt

; code of task 1 (CS base = task1 + BASE, limit 3Fh), runs at EIP 0
task1:
    test byte [gdt + SEL_CS1 + 5], 1
    jnz .ok
    mov eax, 1
    jmp dword SEL_CODE:fail
.ok:
    int 0x40
    mov eax, 0x0102
    jmp dword SEL_CODE:fail
task1_end:

task2:
    test byte [gdt + SEL_CS2 + 5], 1
    jnz .ok
    mov eax, 2
    jmp dword SEL_CODE:fail
.ok:
    jmp dword SEL_CODE:pass
task2_end:

%if task1_end - task1 > 0x40 || task2_end - task2 > 0x40
%error task code beyond its limit
%endif

align 8
gdt:
    dq 0
    dq 0x00CF9B010000FFFF       ; 08 code
    dq 0x00CF93010000FFFF       ; 10 data
    dq 0, 0, 0, 0, 0            ; 18-38
%macro TSSD 1
    dw 0x67
    dw %1
    db 0x01
    db 0x89
    db 0
    db 0
%endmacro
    TSSD tss0                   ; 40
    TSSD tss1                   ; 48
    TSSD tss2                   ; 50
%macro CODE3F 1                 ; code, limit 3Fh, byte granular, A clear
    dw 0x003F
    dw %1
    db 0x01
    db 0x9A
    db 0x40
    db 0
%endmacro
    CODE3F task1                ; 58
    CODE3F task2                ; 60
gdt_end:

gdt_desc:
    dw gdt_end - gdt - 1
    dd gdt + BASE

align 8
idt:
    times 0x40 dq 0
    dw 0                        ; 40: task gate -> TSS 50h
    dw SEL_TSS2
    db 0
    db 0x85
    dw 0
idt_end:
idt_desc:
    dw idt_end - idt - 1
    dd idt + BASE

%macro TSS 3                    ; CS, ESP
    dd 0                        ; link
    dd 0, 0, 0, 0, 0, 0         ; ESP0..SS2
    dd 0                        ; CR3
    dd 0                        ; EIP
    dd 2                        ; EFLAGS
    dd 0, 0, 0, 0               ; EAX ECX EDX EBX
    dd %2                       ; ESP
    dd 0, 0, 0                  ; EBP ESI EDI
    dd SEL_DATA, %1, SEL_DATA, SEL_DATA, SEL_DATA, SEL_DATA  ; ES CS SS DS FS GS
    dd 0                        ; LDT
    dd 0x00680000 | %3          ; T=0, I/O map base beyond the limit
%endmacro
align 4
tss0: times 0x68 db 0
tss1: TSS SEL_CS1, 0x2800, 0
tss2: TSS SEL_CS2, 0x2400, 0
