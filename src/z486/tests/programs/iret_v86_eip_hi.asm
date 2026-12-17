; iret_v86_eip_hi.asm - a CPL-0 IRETD to V86 ignores the high word of the
; popped EIP: IP = EIP[15:0], no #GP.
;
; NP2kai i386c/ia32/ctrlxfer.c IRET_pm_return_to_vm86: "CPU_EIP = new_ip & 0xffff;"
; MAME src/devices/cpu/i386/i386segs.hxx i386_protected_mode_iret:
; "m_eip = POP32() & 0xffff;  // high 16 bits are ignored".
; EMM386 hands such frames back: z486 pushes EIP=00010000h for a V86 fault on
; the instruction fetch past IP=FFFFh, and a monitor that steps IP with a
; 32-bit add makes one from IP=FFFFh.  A #GP(0) on its IRETD is raised in ring
; 0, where a PC-98 EMM386 takes vector 0Dh as IRQ 5 and loops until its stack
; overflows (Star Cruiser 2).
;
; Case 1: IRETD with EIP = 0001xxxxh, case 2: EIP = FFFFxxxxh.  The V86 code
; at IP=xxxx runs INT 30h (DPL-3 gate); the handler checks the saved IP.
; Failure data: 0D00xxxxh = #GP in ring 0 (low word = error code), with the
; case number in bits 23:20; 3000xxxxh = wrong saved IP.

BITS 16
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
STATUS_PASS equ 0x01
STATUS_FAIL equ 0xFF

SEL_CODE0   equ 0x08
SEL_DATA0   equ 0x10
SEL_STACK0  equ 0x18
SEL_TSS     equ 0x20

STACK0_TOP  equ 0x0FD8
VM86_SEG    equ 0x1000
VM86_SP     equ 0xE100

start:
    cli
    cld
    mov ax, cs
    mov ds, ax
    lgdt [gdt_desc]
    lidt [idt_desc]
    mov eax, cr0
    or  eax, 1
    mov cr0, eax
    jmp SEL_CODE0:pm16_entry

pm16_entry:
    mov ax, SEL_DATA0
    mov ds, ax
    mov es, ax
    mov ax, SEL_STACK0
    mov ss, ax
    mov sp, STACK0_TOP
    mov ax, SEL_TSS
    ltr ax

    mov word [case_no], 1
    mov dword [eip_hi], 0x00010000
    jmp enter_v86

next_case:
    mov ax, SEL_DATA0
    mov ds, ax
    mov ax, SEL_STACK0
    mov ss, ax
    mov sp, STACK0_TOP
    cmp word [case_no], 2
    je pass
    mov word [case_no], 2
    mov dword [eip_hi], 0xFFFF0000

enter_v86:
    push dword VM86_SEG          ; GS
    push dword VM86_SEG          ; FS
    push dword VM86_SEG          ; DS
    push dword VM86_SEG          ; ES
    push dword VM86_SEG          ; SS
    push dword VM86_SP           ; ESP
    push dword 0x00023202        ; EFLAGS: VM=1, IOPL=3, IF=1
    push dword VM86_SEG          ; CS
    mov eax, [eip_hi]
    mov ax, vm86_entry
    push eax                     ; EIP: high word set
    iretd

vm86_entry:
    int 0x30
vm86_after:
    hlt
    jmp $

; INT 30h from V86: [SP+0] = EIP, [SP+4] = CS, [SP+8] = EFLAGS
int30_handler:
    mov bp, sp
    mov ax, SEL_DATA0
    mov ds, ax
    cmp dword [ss:bp + 0x00], vm86_after
    jne fail_ip
    cmp dword [ss:bp + 0x04], VM86_SEG
    jne fail_ip
    jmp next_case

gp_handler:
    mov bp, sp
    mov ax, SEL_DATA0
    mov ds, ax
    movzx eax, word [ss:bp + 0x00]
    or eax, 0x0D000000
    movzx ebx, word [case_no]
    shl ebx, 20
    or eax, ebx
    jmp fail

fail_ip:
    mov eax, [ss:bp + 0x00]
    and eax, 0x0000FFFF
    or eax, 0x30000000
    jmp fail

pass:
    mov al, STATUS_PASS
    mov dx, STATUS_PORT
    out dx, al
    hlt
    jmp $

fail:
    mov dx, DATA_PORT
    out dx, eax
    mov al, STATUS_FAIL
    mov dx, STATUS_PORT
    out dx, al
    hlt
    jmp $

align 4
case_no: dw 0
align 4
eip_hi:  dd 0

align 8
gdt:
    dq 0x0000000000000000
    ; 08: ring-0 USE16 code, base 0x10000, limit 0xffff
    dw 0xffff, 0x0000
    db 0x01, 10011011b, 00000000b, 0x00
    ; 10: ring-0 USE16 data, base 0x10000, limit 0xffff
    dw 0xffff, 0x0000
    db 0x01, 10010011b, 00000000b, 0x00
    ; 18: ring-0 USE16 stack, base 0x12000, limit 0x0fff
    dw 0x0fff, 0x2000
    db 0x01, 10010011b, 00000000b, 0x00
    ; 20: 32-bit TSS
    dw 0x0067, tss
    db 0x01, 10001001b, 00000000b, 0x00
gdt_end:

gdt_desc:
    dw gdt_end - gdt - 1
    dd gdt + 0x00010000

align 8
idt:
    times 0x0D dq 0
    ; 0Dh: #GP, 386 interrupt gate, DPL 0
    dw gp_handler, SEL_CODE0
    db 0, 10001110b
    dw 0
    times (0x30 - 0x0D - 1) dq 0
    ; 30h: 386 interrupt gate, DPL 3
    dw int30_handler, SEL_CODE0
    db 0, 11101110b
    dw 0
idt_end:

idt_desc:
    dw idt_end - idt - 1
    dd idt + 0x00010000

align 4
tss:
    dd 0                    ; +00 backlink
    dd STACK0_TOP           ; +04 ESP0
    dd SEL_STACK0           ; +08 SS0
    times 22 dd 0
    dw 0                    ; +64 debug trap
    dw 104                  ; +66 IOPB offset
