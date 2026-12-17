; hz_snoop_reprobe - a cached load behind an uncached read sees a DMA write
; that the uncached read saw
;
; Intel486 DX Microprocessor Data Book (bus snooping, EADS#): an external
; master's write invalidates the internal cache line, and a later read of it
; is a miss.  A load after an uncached read whose answer says the write has
; happened must return the new data, also when the load (or its retry behind
; the uncached read) reads the D-cache tags on the clock the snoop arrives or
; the clock after.
;
; The bench's device (OUT 0xC4 address, OUT 0xD8 delay, OUT 0xD4 data = arm)
; starts on the next read of A0F00h (uncached) and <delay> clocks later writes
; the data at BUF with a snoop; with delay bit 16 it first writes BUF+400h
; (another set) with a snoop, so a load waiting behind the uncached read
; retries on the clock of BUF's snoop.  That read returns bit 0 set when the
; write to BUF came no later.  Each case is run at delays 0-255, so the snoops
; land on every clock around the loads and their retries.
;   shape 0 uncached read; load        1 uncached read; load SIDE; load
;         2 uncached read; test; jz; load      3 uncached read; load; load
;   pass  0 one write   1 two writes   2, 3 the same with every load on the
;         D-cache's request port (DR7 R/W0 = write turns the early probe off)
; Failure data = first failing {EBX's high 16 bits, pass * 4 + shape, delay}.
BITS 16
ORG 0

BUF  equ 0x2040
SIDE equ 0x3080
DEV  equ 0x0F00                      ; ES = A000h

start:
    cli
    cld
    xor ax, ax
    mov ds, ax
    mov ss, ax
    mov sp, 0x8000
    mov ax, 0xa000
    mov es, ax
    mov eax, BUF
    out 0xc4, eax
    mov eax, [SIDE]
    jmp passes

%macro cases 3                       ; case, shape, two writes
    xor si, si
%%delay:
    movzx eax, si
%if %3
    or eax, 0x10000
%endif
    out 0xd8, eax
    mov dword [BUF], 0x0BAD0000
    mov eax, [BUF]
    mov eax, [BUF]
    mov edi, [SIDE]
    xor ebx, ebx
    mov eax, 0x600D0000
    mov ax, si
    out 0xd4, eax
    mov ecx, [es:DEV]
%if %2 == 0
    mov ebx, [BUF]
%elif %2 == 1
    mov edi, [SIDE]
    mov ebx, [BUF]
%elif %2 == 2
    test cl, 1
    jz %%wait
    mov ebx, [BUF]
%else
    mov edx, [BUF]
    mov ebx, [BUF]
    xor edx, ebx                     ; the two loads differ: EBX is not the data
    or ebx, edx
%endif
    test cl, 1
    jz %%wait
    mov eax, 0x600D0000
    mov ax, si
    cmp ebx, eax
    je %%wait
    mov eax, ebx
    and eax, 0xffff0000
    or eax, (%1) << 8
    or ax, si
    jmp fail
%%wait:
    in al, 0xc0                      ; the write is done before the next case
    test al, 1
    jz %%wait
    inc si
    cmp si, 256
    jne %%delay
%endmacro

%macro pass 2                        ; pass, two writes
    cases (%1) * 4 + 0, 0, %2
    cases (%1) * 4 + 1, 1, %2
    cases (%1) * 4 + 2, 2, %2
    cases (%1) * 4 + 3, 3, %2
%endmacro

passes:
    pass 0, 0
    pass 1, 1
    mov eax, 0x00010000
    mov dr7, eax
    pass 2, 0
    pass 3, 1
    xor eax, eax
    mov dr7, eax

    mov al, 1
    out 0xe0, al
    hlt
fail:
    out 0xe4, eax
    mov al, 0xff
    out 0xe0, al
    hlt
