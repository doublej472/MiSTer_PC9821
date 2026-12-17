; hz_in_status_load - the load after an IN sees the data its status announces
;
; Intel486 DX Microprocessor Data Book (I/O ordering): an IN is complete before
; the next instruction starts, so a driver may poll a device's status port and
; then read the buffer.  The load must not take its data while the IN is still
; on the bus, also when it hits the D-cache.
;
; The bench's device (OUT 0xC4 address, OUT 0xD8 delay, OUT 0xCC data = go)
; writes memory and snoops it <delay> clocks later, then sets bit 0 of IN 0xC0.
; Each case is run at delays 0-127, so the write lands on every clock of the
; IN; a poll that reads bit 0 set must have loaded the new data.
;   0 IN AL,DX; load        1 IN AL,imm8; load     2 load; IN AL,DX; load
;   3 load; load; IN AL,DX; load
; Failure data = first failing {EBX's high 16 bits, case, delay}.
BITS 16
ORG 0

BUF  equ 0x2040
SIDE equ 0x3080

start:
    cli
    cld
    xor ax, ax
    mov ds, ax
    mov ss, ax
    mov sp, 0x8000
    mov eax, BUF
    out 0xc4, eax
    mov eax, [SIDE]

%macro polls 2                       ; case, poll kind
    xor si, si
%%delay:
    movzx eax, si
    out 0xd8, eax
    mov dword [BUF], 0x0BAD0000
    in al, 0xc0                      ; the store has drained
    mov eax, [BUF]
    mov eax, [BUF]
    mov ecx, [SIDE]
    mov dx, 0xc0
    mov eax, 0x600D0000
    mov ax, si
    out 0xcc, eax
%%poll:
%rep 4
%if %2 == 2
    mov ecx, [SIDE]
%elif %2 == 3
    mov ecx, [SIDE]
    mov edi, [SIDE+4]
%endif
%if %2 == 1
    in al, 0xc0
%else
    in al, dx
%endif
    mov ebx, [BUF]
    test al, 1
    jnz %%done
%endrep
    jmp %%poll
%%done:
    mov eax, 0x600D0000
    mov ax, si
    cmp ebx, eax
    je %%ok
    mov eax, ebx
    and eax, 0xffff0000
    or eax, (%1) << 8
    or ax, si
    jmp fail
%%ok:
    inc si
    cmp si, 128
    jne %%delay
%endmacro

    polls 0, 0
    polls 1, 1
    polls 2, 2
    polls 3, 3

    mov al, 1
    out 0xe0, al
    hlt
fail:
    out 0xe4, eax
    mov al, 0xff
    out 0xe0, al
    hlt
