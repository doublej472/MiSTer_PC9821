; pf_pf_df_cr2 - the double fault of a #PF whose gate read page-faults keeps
; CR2 of the first access
;
; i486 PRM 9.9.8 (p. 9-17): a page fault followed by another page fault is a
; double fault.  The CR2 the #DF handler reads is the first access's address
; on the Xe10's CPU, not the gate's: PC-9821 core repository,
; docs/probes/CPUEDGE-XE10-2.TXT, row P-PF-IDTPF (v=08 ec=0,
; cr2=0003C000 = the access).
;
; The IDT straddles into the not-present page A000h: gate 8 lies before it,
; gate 14 on it.
BITS 32
ORG 0

IDT     equ 0x9FA0              ; gate 8 at 9FE0h, gate 14 at A010h
GDT     equ 0x8E00
VARS    equ 0x8F00
ACCESS  equ 0xC124

start:
    mov esp, 0x8000
    mov dword [GDT + 0x00], 0
    mov dword [GDT + 0x04], 0
    mov dword [GDT + 0x08], 0x0000FFFF
    mov dword [GDT + 0x0C], 0x00CF9B01
    mov dword [GDT + 0x10], 0x0000FFFF
    mov dword [GDT + 0x14], 0x00CF9300
    mov word [VARS], 0x17
    mov dword [VARS + 2], GDT
    lgdt [VARS]
    mov eax, isr_df
    mov word [IDT + 8*8], ax
    mov word [IDT + 8*8 + 2], 8
    mov word [IDT + 8*8 + 4], 0x8E00
    shr eax, 16
    mov word [IDT + 8*8 + 6], ax
    mov word [VARS + 8], 17*8 - 1
    mov dword [VARS + 10], IDT
    lidt [VARS + 8]
    jmp 8:reload
reload:
    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov ss, ax
i1: mov eax, [ACCESS]
    mov edx, 1                  ; no exception
    jmp fail

isr_df:
    mov edx, 2                  ; error code
    cmp dword [esp], 0
    jne fail
    inc edx                     ; saved EIP
    cmp dword [esp + 4], i1
    jne fail
    inc edx                     ; CR2
    mov eax, cr2
    cmp eax, ACCESS
    jne fail
    mov al, 1
    out 0xE0, al
    hlt
fail:
    mov eax, edx
    out 0xE4, eax
    mov al, 0xFF
    out 0xE0, al
    hlt
