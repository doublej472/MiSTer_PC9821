; hz_out_a20_load - the access after an OUT sees what the OUT changed
;
; Intel486 DX Microprocessor Data Book (I/O ordering): an OUT is complete on
; the bus before the next instruction starts, and A20M# is applied before the
; cache lookup.  So once an OUT has moved the A20 gate, the next load, RMW or
; store must use the new address, also when the old one hits the D-cache.
;
; FFFF:0050 is linear 0x100040: its own cell with A20 open (bench port 0xF4),
; 0x000040 with A20 masked (port 0xF0).  Both lines are kept cached.
; Each case runs in both directions, four times:
;   0 OUT imm8; load       1 OUT DX; load        2 load; OUT DX; load
;   3 OUTSB; load          4 OUT DX; RMW         5 OUT DX; store
;   6 load; load; OUT DX; load
; Needs bench memory above 1 MiB (make test-bigmem).
; Failure data = bitmask of failing cases (+16: the A20 open direction).
BITS 16
ORG 0

HI  equ 0x11111111
LO  equ 0x22222222

start:
    cli
    cld
    xor ax, ax
    mov ds, ax
    mov ss, ax
    mov sp, 0x8000
    mov ax, 0xffff
    mov es, ax
    xor edi, edi
    mov bp, 4

%macro setup 1                       ; %1 = port that sets the gate BEFORE
    out 0xf4, al
    mov dword [es:0x50], HI
    mov dword [0x40], LO
    mov eax, [es:0x50]
    mov eax, [0x40]
    mov eax, [es:0x50]
    mov eax, [0x40]
    mov dword [0x60], 0
    mov eax, [0x60]
    out %1, al
    mov si, 0x60
    nop
    nop
%endmacro

%macro expect 2                      ; failure bit, value EBX must hold
    out 0xf4, al
    cmp ebx, %2
    je %%ok
    or edi, 1 << (%1)
%%ok:
%endmacro

%macro direction 4                   ; port before, port after, value after, bit
    setup %1
    out %2, al
    mov ebx, [es:0x50]
    expect %4 + 0, %3

    setup %1
    mov dx, %2
    out dx, al
    mov ebx, [es:0x50]
    expect %4 + 1, %3

    setup %1
    mov dx, %2
    mov ecx, [0x60]
    out dx, al
    mov ebx, [es:0x50]
    expect %4 + 2, %3

    setup %1
    mov dx, %2
    outsb
    mov ebx, [es:0x50]
    expect %4 + 3, %3

    setup %1
    mov dx, %2
    out dx, al
    add dword [es:0x50], 0x01010101
    out 0xf4, al
%if %2 == 0xf4
    mov ebx, [es:0x50]
%else
    mov ebx, [0x40]
%endif
    expect %4 + 4, %3 + 0x01010101

    setup %1
    mov dx, %2
    out dx, al
    mov dword [es:0x50], 0x33333333
    out 0xf4, al
%if %2 == 0xf4
    mov ebx, [es:0x50]
%else
    mov ebx, [0x40]
%endif
    expect %4 + 5, 0x33333333

    setup %1
    mov dx, %2
    mov ecx, [0x60]
    mov eax, [0x64]
    out dx, al
    mov ebx, [es:0x50]
    expect %4 + 6, %3
%endmacro

again:
    direction 0xf4, 0xf0, LO, 0
    direction 0xf0, 0xf4, HI, 16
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
