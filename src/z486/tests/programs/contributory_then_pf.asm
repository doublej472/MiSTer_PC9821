; contributory_then_pf - a page fault raised while delivering a benign or
; contributory exception is handled serially, not as a double fault
;
; i486 PRM (1992) 9.9.8 (p. 9-17): "If a benign or contributory exception is
; followed by a page fault, the two events can be handled in succession. ...
; However if a page fault is followed by a contributory exception or another
; page fault, a double-fault abort is generated."  Intel486 DX data sheet
; (Oct 92) 2.7.8 agrees for a segment exception followed by a page fault
; ("detects an exception other than a Page Fault"), and for a page fault
; followed by anything but a second page fault.
;
; The gate under test names selector 28h, whose descriptor lies on the
; not-present page A000h, so its delivery's descriptor read raises #PF.  The
; #PF handler repoints the gate at 08h and returns; the faulting instruction
; then runs again and its first exception is delivered.
;
; 1. #GP(0) (read through a null FS)   -> #PF, then #GP(0)
; 2. #DE (DIV by zero)                 -> #PF, then #DE
; 3. #NP(20h) (MOV FS of a P=0 data)   -> #PF, then #NP(20h)
; 4. #UD (benign)                      -> #PF, then #UD
; 5. #PF, its gate -> P=0 code (18h)   -> #DF(0)
;
; Results: port 0xE0 status (0x01 pass / 0xFF fail), port 0xE4 code
; (case << 8 | check).
BITS 32
ORG 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4

IDT         equ 0x9000
GDT         equ 0x9FD8          ; selector 28h is on the not-present page A000h
NP_PAGE     equ 0xA000
VARS        equ 0x8F00
GDTR        equ VARS + 0x00
IDTR        equ VARS + 0x08
RESUME      equ VARS + 0x10
FIXGATE     equ VARS + 0x14     ; address of the gate selector the #PF handler repairs
PF_COUNT    equ VARS + 0x18
PF_CR2      equ VARS + 0x1C
PF_ERR      equ VARS + 0x20
PF_EIP      equ VARS + 0x24
GOT_VEC     equ VARS + 0x28
GOT_ERR     equ VARS + 0x2C
GOT_EIP     equ VARS + 0x30
STACK_TOP   equ 0x8000

SEL_CODE0   equ 0x08
SEL_DATA0   equ 0x10
SEL_NPCODE  equ 0x18
SEL_NPDATA  equ 0x20
SEL_PFDESC  equ 0x28

%macro GATE 2                   ; vector, handler
    mov eax, %2
    mov word [IDT + %1*8 + 0], ax
    mov word [IDT + %1*8 + 2], SEL_CODE0
    mov word [IDT + %1*8 + 4], 0x8E00
    shr eax, 16
    mov word [IDT + %1*8 + 6], ax
%endmacro

; %1 case, %2 vector whose gate is pointed at the #PF descriptor
%macro ARM 2
    mov esp, STACK_TOP
    mov dword [RESUME], done%1
    mov word [IDT + %2*8 + 2], SEL_PFDESC
    mov dword [FIXGATE], IDT + %2*8 + 2
    mov dword [PF_COUNT], 0
    mov dword [PF_CR2], 0
    mov dword [PF_ERR], 0xFFFF
    mov dword [PF_EIP], 0
    mov dword [GOT_VEC], 0xFF
    mov dword [GOT_ERR], 0xFFFF
    mov dword [GOT_EIP], 0
%endmacro

; %1 case, %2 the faulting instruction, %3 vector, %4 error code
%macro CHECK_SERIAL 4
    mov eax, (%1 << 8) | 1          ; no exception
    jmp fail
done%1:
    mov esp, STACK_TOP
    mov eax, (%1 << 8) | 2          ; #PF not delivered exactly once
    cmp dword [PF_COUNT], 1
    jne fail
    mov eax, [PF_CR2]
    and eax, 0xFFFFFFF8
    cmp eax, NP_PAGE
    mov eax, (%1 << 8) | 3          ; CR2 is not the descriptor
    jne fail
    cmp dword [PF_ERR], 0
    mov eax, (%1 << 8) | 4          ; #PF error code (supervisor read, not present)
    jne fail
    cmp dword [PF_EIP], %2
    mov eax, (%1 << 8) | 5          ; #PF frame does not name the instruction
    jne fail
    cmp dword [GOT_VEC], %3
    mov eax, (%1 << 8) | 6          ; first exception not delivered after the #PF
    jne fail
    cmp dword [GOT_ERR], %4
    mov eax, (%1 << 8) | 7
    jne fail
    cmp dword [GOT_EIP], %2
    mov eax, (%1 << 8) | 8
    jne fail
%endmacro

start:
    mov esp, STACK_TOP
    mov dword [GDT + 0x00], 0
    mov dword [GDT + 0x04], 0
    mov dword [GDT + 0x08], 0x0000FFFF  ; 08: code DPL 0, base 10000h
    mov dword [GDT + 0x0C], 0x00CF9B01
    mov dword [GDT + 0x10], 0x0000FFFF  ; 10: flat data DPL 0
    mov dword [GDT + 0x14], 0x00CF9300
    mov dword [GDT + 0x18], 0x0000FFFF  ; 18: code, P=0
    mov dword [GDT + 0x1C], 0x00CF1B01
    mov dword [GDT + 0x20], 0x0000FFFF  ; 20: data, P=0
    mov dword [GDT + 0x24], 0x00CF1300
    mov word [GDTR], 0x2F
    mov dword [GDTR + 2], GDT
    lgdt [GDTR]
%assign v 0
%rep 17
    GATE v, unexpected
%assign v v+1
%endrep
    GATE 0, isr_de
    GATE 6, isr_ud
    GATE 8, isr_df
    GATE 11, isr_np
    GATE 13, isr_gp
    GATE 14, isr_pf
    mov word [IDTR], 17*8 - 1
    mov dword [IDTR + 2], IDT
    lidt [IDTR]
    jmp SEL_CODE0:reload
reload:
    mov ax, SEL_DATA0
    mov ds, ax
    mov es, ax
    mov ss, ax

    ARM 1, 13
    xor ax, ax
    mov fs, ax
i1: mov eax, [fs:0]
    CHECK_SERIAL 1, i1, 13, 0

    ARM 2, 0
    xor edx, edx
    xor ecx, ecx
    mov eax, 1
i2: div ecx
    CHECK_SERIAL 2, i2, 0, 0xFFFF

    ARM 3, 11
    mov ax, SEL_NPDATA
i3: mov fs, ax
    CHECK_SERIAL 3, i3, 11, SEL_NPDATA

    ARM 4, 6
i4: ud2
    CHECK_SERIAL 4, i4, 6, 0xFFFF

    ; 5: #PF whose gate names a not-present code segment: #DF(0)
    mov esp, STACK_TOP
    mov dword [RESUME], done5
    mov dword [GOT_VEC], 0xFF
    mov dword [GOT_ERR], 0xFFFF
    mov word [IDT + 14*8 + 2], SEL_NPCODE
i5: mov eax, [NP_PAGE + 0x100]
    mov eax, (5 << 8) | 1
    jmp fail
done5:
    mov esp, STACK_TOP
    cmp dword [GOT_VEC], 8
    mov eax, (5 << 8) | 6
    jne fail
    cmp dword [GOT_ERR], 0
    mov eax, (5 << 8) | 7
    jne fail

    mov al, 0x01
    out STATUS_PORT, al
    hlt

fail:
    out DATA_PORT, eax
    mov al, 0xFF
    out STATUS_PORT, al
    hlt

; #PF: record, repair the gate, return to the faulting instruction
isr_pf:
    inc dword [PF_COUNT]
    push eax
    mov eax, cr2
    mov [PF_CR2], eax
    mov eax, [esp + 4]
    mov [PF_ERR], eax
    mov eax, [esp + 8]
    mov [PF_EIP], eax
    mov eax, [FIXGATE]
    mov word [eax], SEL_CODE0
    pop eax
    add esp, 4
    iretd

; with an error code
isr_gp:
    mov dword [GOT_VEC], 13
    jmp record_err
isr_np:
    mov dword [GOT_VEC], 11
    jmp record_err
isr_df:
    mov dword [GOT_VEC], 8
record_err:
    pop dword [GOT_ERR]
    pop dword [GOT_EIP]
    jmp [RESUME]
; without
isr_de:
    mov dword [GOT_VEC], 0
    jmp record
isr_ud:
    mov dword [GOT_VEC], 6
record:
    pop dword [GOT_EIP]
    jmp [RESUME]

unexpected:
    mov eax, 0xEEEE
    jmp fail
