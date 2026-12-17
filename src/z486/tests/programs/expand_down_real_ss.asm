; expand_down_real_ss - an expand-down SS loaded in protected mode stays
; expand-down after PE is cleared (a PC-9821 game's DOS calls from protected
; mode do this).  Clearing CR0.PE leaves the segment caches alone and a
; real-mode MOV SS replaces only the selector and base, so a type 6 segment with limit 0 still admits offsets 1-FFFFh:
; MOV, PUSH/POP and INT n/IRET must all work on it.
; Fail codes (port E4): 1 MOV, 2 PUSH/POP, 3 INT count, 4 SP after INT,
; 5 PUSH/POP back in protected mode.  A fault ends in a triple fault (no IDT).
BITS 16
cpu 386
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
SEL_ED32    equ 18h
SEL_ED16    equ 20h

start:
    cli
    cld
    xor ax, ax
    mov es, ax
    mov ax, cs
    mov ds, ax
    mov word [es:40h*4], int_handler
    mov word [es:40h*4+2], cs
    lgdt [gdt_desc]
    mov bp, SEL_ED32
call_round:
    mov eax, cr0
    or al, 1
    mov cr0, eax
    jmp 08h:protected
protected:
    mov ss, bp
    mov eax, cr0
    and al, 0feh
    mov cr0, eax
    jmp 1000h:real
real:
    mov ax, 3000h
    mov ss, ax                       ; base 30000h; limit and type stay
    mov esp, 7000h
    mov bx, sp
    mov bl, 1
    mov si, bp
    mov bp, sp
    mov word [bp-20h], 5aa5h
    cmp word [bp-20h], 5aa5h
    jne fail
    mov bl, 2
    push word 0beefh
    pop dx
    cmp dx, 0beefh
    jne fail
    push dword 0cafef00dh
    pop edx
    cmp edx, 0cafef00dh
    jne fail
    mov bl, 3
    mov word [ints], 0
    int 40h
    cmp word [ints], 1
    jne fail
    mov bl, 4
    cmp esp, 7000h
    jne fail
    cmp si, SEL_ED16
    je back
    mov bp, SEL_ED16
    jmp call_round

    ; the loader's way back: PE set, real-mode SS base still in use
back:
    mov eax, cr0
    or al, 1
    mov cr0, eax
    jmp 08h:protected2
protected2:
    mov bl, 5
    push word 1234h
    pop dx
    cmp dx, 1234h
    jne fail
    mov al, 1
    mov dx, STATUS_PORT
    out dx, al
    hlt

int_handler:
    inc word [cs:ints]
    iret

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
    dq 0x0040960000000000            ; 18: expand-down, B=1, base 0, limit 0
    dq 0x0000960000000000            ; 20: expand-down, B=0, base 0, limit 0
gdt_end:
gdt_desc:
    dw gdt_end - gdt - 1
    dd gdt + 0x10000
ints: dw 0
