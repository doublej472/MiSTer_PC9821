; db_data_int_frame - a data breakpoint hit by the frame push of INT n, INT3
; or a taken INTO is reported before the handler's first instruction
;
; i486 PRM (1992) 11.3.1.2 (p. 11-7): "the processor generates an exception
; for a data breakpoint after executing the instruction which accesses the
; breakpointed memory location."  9.4, Table 9-2 (p. 9-5): "Debug Trap
; Exceptions from the last instruction (TF flag set, T bit in TSS set, or
; data breakpoint)" have the highest priority at an instruction boundary,
; and the processor services one by "transferring execution to the first
; instruction of the handler".
;
; DR0 covers the FLAGS slot of the frame (R/W0 01 write, LEN0 01, L0).
; Each case: the #DB comes first, with B0 set and BS clear, and its frame
; names the first instruction of the INT handler; that handler runs next.
; 1. INT 30h   2. INT3   3. INTO with OF=1
; 4. Control: INT 30h with DR0 on another word: no #DB.
;
; Results: port 0xE0 status (0x01 pass / 0xFF fail), port 0xE4 code
; (case << 8 | check).

BITS 16
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
STACK_TOP   equ 0x700

start:
    cli
    xor ax, ax
    mov ds, ax
    mov word [1*4], db_handler
    mov [1*4+2], cs
    mov word [3*4], h_int
    mov [3*4+2], cs
    mov word [4*4], h_int
    mov [4*4+2], cs
    mov word [0x30*4], h_int
    mov [0x30*4+2], cs
    mov ax, cs
    mov ds, ax
    mov ss, ax
    mov sp, STACK_TOP
    movzx eax, ax
    shl eax, 4
    add eax, STACK_TOP - 2          ; linear address of the pushed FLAGS
    mov [flags_lin], eax
    mov dr0, eax
    mov eax, 0x00050001             ; LEN0 01 (2 bytes), R/W0 01 (write), L0
    mov dr7, eax

%macro CLEAR 0
    mov sp, STACK_TOP
    xor eax, eax
    mov dr6, eax
    mov word [seq], 0
    mov word [db_seq], 0
    mov word [int_seq], 0
    mov word [db_ip], 0
    mov dword [db_dr6], 0
%endmacro
; %1 case: #DB first, then the handler
%macro CHECK_DB 1
    mov dx, (%1 << 8) | 1
    cmp word [db_seq], 1
    jne fail
    mov dx, (%1 << 8) | 2
    cmp word [int_seq], 2
    jne fail
    mov dx, (%1 << 8) | 3
    test byte [db_dr6], 1           ; B0
    jz fail
    mov dx, (%1 << 8) | 4
    test word [db_dr6], 0x4000      ; BS
    jnz fail
    mov dx, (%1 << 8) | 5
    cmp word [db_ip], h_int
    jne fail
    mov dx, (%1 << 8) | 6
    mov ax, cs
    cmp word [db_cs], ax
    jne fail
%endmacro

    CLEAR
    int 0x30
    CHECK_DB 1

    CLEAR
    int3
    CHECK_DB 2

    CLEAR
    mov al, 0x7F
    add al, 1                       ; OF = 1
    into
    CHECK_DB 3

    CLEAR
    mov eax, [flags_lin]
    sub eax, 0x10
    mov dr0, eax
    int 0x30
    mov dx, (4 << 8) | 1
    cmp word [db_seq], 0
    jne fail
    mov dx, (4 << 8) | 2
    cmp word [int_seq], 1
    jne fail

    mov al, 0x01
    out STATUS_PORT, al
    hlt

fail:
    movzx eax, dx
    out DATA_PORT, eax
    mov al, 0xFF
    out STATUS_PORT, al
    hlt

db_handler:
    inc word [seq]
    push ax
    mov ax, [seq]
    mov [db_seq], ax
    mov eax, dr6
    mov [db_dr6], eax
    xor eax, eax
    mov dr6, eax
    push bp
    mov bp, sp
    mov ax, [bp + 4]
    mov [db_ip], ax
    mov ax, [bp + 6]
    mov [db_cs], ax
    pop bp
    pop ax
    iret

h_int:
    inc word [seq]
    push ax
    mov ax, [seq]
    mov [int_seq], ax
    pop ax
    iret

align 4
flags_lin:  dd 0
db_dr6:     dd 0
seq:        dw 0
db_seq:     dw 0
int_seq:    dw 0
db_ip:      dw 0
db_cs:      dw 0
