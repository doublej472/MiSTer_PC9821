; hz_out_a20_jmp - a jump after an OUT that moves the A20 gate runs the code
; at the new address
;
; Intel486 DX Microprocessor Data Book (I/O ordering): an OUT is complete on
; the bus before the next instruction starts, and a jump fetches its target
; when it executes.  So once an OUT has moved the A20 gate, a jump runs the
; code at the address the gate now selects, also when the other copy's line
; was in the instruction cache.
;
; The stub at F800:0000 (linear F8000h, the same with A20 open or masked) is
; `OUT DX, AL; JMP near 8100h` (or the OUT imm8 form at F800:0010).  F800:8100
; is linear 100100h (`mov bl,1; retf`) with A20 open (bench port 0xF4) and
; 000100h (`mov bl,2; retf`) with A20 masked (port 0xF0).  Each pass runs the
; current copy first (so its line is cached), then calls a stub.
; Failure data = bitmask of failing cases (bit 0/1: DX/imm8 to open,
; bit 2/3: the same to masked).
; Needs bench memory above 1 MiB (make test-bigmem).
BITS 16
ORG 0

STUB equ 0xf800

start:
    cli
    cld
    xor ax, ax
    mov ss, ax
    mov sp, 0x7000
    xor edi, edi
    out 0xf4, al
    ; F800:0000  EE E9 FC 80        out dx,al; jmp near 8100h
    ; F800:0010  E6 F4 E9 EB 80     out 0F4h,al; jmp near 8100h
    ; F800:0020  E6 F0 E9 DB 80     out 0F0h,al; jmp near 8100h
    mov ax, STUB
    mov es, ax
    mov dword [es:0x00], 0x80fce9ee
    mov dword [es:0x10], 0xebe9f4e6
    mov byte  [es:0x14], 0x80
    mov dword [es:0x20], 0xdbe9f0e6
    mov byte  [es:0x24], 0x80
    ; 100100h (FFFF:0110) and 000100h: mov bl, imm8; retf
    mov ax, 0xffff
    mov es, ax
    mov dword [es:0x110], 0x00cb01b3
    xor ax, ax
    mov es, ax
    mov dword [es:0x100], 0x00cb02b3
    mov bp, 12

%macro case 4                         ; port, stub offset, value, bit
    mov bl, 0
    call STUB:0x8100                  ; warm the current copy's line
    mov bl, 0
    mov dx, %1
    call STUB:%2
    out 0xf4, al
    cmp bl, %3
    je %%ok
    or di, 1 << (%4)
%%ok:
%endmacro

again:
    out 0xf0, al
    case 0xf4, 0x00, 1, 0
    out 0xf0, al
    case 0xf4, 0x10, 1, 1
    case 0xf0, 0x00, 2, 2
    case 0xf0, 0x20, 2, 3
    dec bp
    jnz again

    test edi, edi
    jnz fail
    mov al, 1
    out 0xe0, al
    hlt
fail:
    mov eax, edi
    out 0xe4, eax
    mov al, 0xff
    out 0xe0, al
    hlt
