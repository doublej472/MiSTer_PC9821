; hz_out_bank_jmp - a jump after an OUT that remaps memory runs the new code
;
; Intel486 DX Microprocessor Data Book (I/O ordering): an OUT is complete on
; the bus before the next instruction starts, and a jump fetches its target
; when it executes.  So once an OUT has switched the bank under a jump's
; target, the jump runs the new bank's code, also when the old bank's line
; was in the instruction cache.
;
; The bench banks CS:8000 (linear 18000h, 256 bytes; OUT 0xBC selects the
; bank) and holds the OUT until the L1 flush it starts is done.  Bank 0
; holds `mov bl,10h; ret`, bank 1 `mov bl,1; ret`.  Each pass runs the
; current bank's code first (so its line is cached), then switches and jumps:
;   0 OUT imm8, AL; JMP near      1 OUT DX, AL; JMP near
; Failure data = bitmask of failing cases (bit 0/1: OUT imm8/DX to bank 1,
; bit 2/3: the same to bank 0).
BITS 16
ORG 0

BANK equ 0x8000

start:
    cli
    cld
    mov ax, cs
    mov ds, ax
    mov es, ax
    xor ax, ax
    mov ss, ax
    mov sp, 0x7000
    xor edi, edi
    ; bank 1, then bank 0: mov bl, imm8; ret
    mov al, 1
    out 0xbc, al
    mov word [BANK], 0x01b3
    mov byte [BANK+2], 0xc3
    mov al, 0
    out 0xbc, al
    mov word [BANK], 0x10b3
    mov byte [BANK+2], 0xc3
    mov bp, 12

%macro case 4                         ; bank, form (0 imm8, 1 DX), value, bit
    mov bl, 0
    call BANK                         ; warm the old bank's line
    mov bl, 0
    push word %%back
%if %2 == 0
    mov al, %1
    out 0xbc, al
%else
    mov dx, 0xbc
    mov al, %1
    out dx, al
%endif
    jmp BANK
%%back:
    cmp bl, %3
    je %%ok
    or di, 1 << (%4)
%%ok:
%endmacro

again:
    case 1, 0, 0x01, 0
    case 0, 0, 0x10, 2
    case 1, 1, 0x01, 1
    case 0, 1, 0x10, 3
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
