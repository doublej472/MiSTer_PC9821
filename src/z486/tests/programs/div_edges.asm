; SPDX-License-Identifier: GPL-3.0-or-later
; Derived from tests/hardware/div_edges.asm of Zet98_486_MiSTer
; (https://github.com/Elrinth/Zet98_486_MiSTer, commit d4a3789), which carries
; that licence. Not covered by this repository's Apache-2.0 grant: see
; LICENSE-SCOPE.md.
;
; div_edges.asm - DIV/IDIV r8/r16/r32 edge cases against the 486's rules.
;
; Generated from the Zet98 reference at d4a3789
; (tests/hardware/div_edges.asm + tests/make_div_edges.py): quotient
; range, truncation toward zero, remainder sign, and #DE on overflow or a zero
; divisor. The expected values are the Zet98 reference's transcription of the
; 486 DIV/IDIV rules -- NOT this core's RTL -- so a divergence is a finding.
;
; Each case sets the dividend and divisor, divides, and compares AX/DX (or
; EAX/EDX) and whether #DE fired with the expected values; the first mismatch
; reports its case number in EBP via DATA_PORT (0xE4). A #DE handler installed
; at IVT[0] records the fault and resumes at the per-case label, the same
; pattern the suite's seg_stack_wrap_rm uses for real-mode #SS/#GP.
;
; Cases 231 (IDIV r8 7F81h / 81h), 569 (r16 7FFF8001h / 8001h) and 927 (r32
; 7FFFFFFF80000001h / 80000001h) follow the silicon instead: the 486 divider
; completes each with the most negative quotient (see the cases).

BITS 16
org 0

STATUS_PORT equ 0xE0
DATA_PORT   equ 0xE4
STATUS_PASS equ 0x01
STATUS_FAIL equ 0xFF

start:
    cli
    cld
    mov ax, cs
    mov ds, ax
    xor ax, ax
    mov ss, ax
    mov sp, 0x8000

    ; IVT[0] = #DE (divide error) handler, in the code's own segment.
    mov es, ax
    mov word [es:0], de_handler
    mov word [es:2], cs

    jmp cases

; --- #DE: record the fault, restore a sane SP, resume at the case label ---
de_handler:
    inc word [cs:faulted]
    mov sp, 0x8000
    mov bx, [cs:resume_ip]
    jmp bx

fail:
    mov dx, DATA_PORT
    mov eax, ebp
    out dx, eax
    mov al, STATUS_FAIL
    mov dx, STATUS_PORT
    out dx, al
    hlt

cases:
; case 0: div r8 0x1 / 0x0 -> #DE
        mov     ebp, 0
        mov     word [resume_ip], .c0
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     cl, 0x0
        div     cl
.c0:
        cmp     word [faulted], 1
        jne     fail
; case 1: div r8 0xffff / 0x0 -> #DE
        mov     ebp, 1
        mov     word [resume_ip], .c1
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     cl, 0x0
        div     cl
.c1:
        cmp     word [faulted], 1
        jne     fail
; case 2: div r8 0x7f / 0x0 -> #DE
        mov     ebp, 2
        mov     word [resume_ip], .c2
        mov     word [faulted], 0
        mov     ax, 0x7f
        mov     cl, 0x0
        div     cl
.c2:
        cmp     word [faulted], 1
        jne     fail
; case 3: div r8 0xff81 / 0x0 -> #DE
        mov     ebp, 3
        mov     word [resume_ip], .c3
        mov     word [faulted], 0
        mov     ax, 0xff81
        mov     cl, 0x0
        div     cl
.c3:
        cmp     word [faulted], 1
        jne     fail
; case 4: div r8 0x80 / 0x0 -> #DE
        mov     ebp, 4
        mov     word [resume_ip], .c4
        mov     word [faulted], 0
        mov     ax, 0x80
        mov     cl, 0x0
        div     cl
.c4:
        cmp     word [faulted], 1
        jne     fail
; case 5: div r8 0xff80 / 0x0 -> #DE
        mov     ebp, 5
        mov     word [resume_ip], .c5
        mov     word [faulted], 0
        mov     ax, 0xff80
        mov     cl, 0x0
        div     cl
.c5:
        cmp     word [faulted], 1
        jne     fail
; case 6: div r8 0xff / 0x0 -> #DE
        mov     ebp, 6
        mov     word [resume_ip], .c6
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0x0
        div     cl
.c6:
        cmp     word [faulted], 1
        jne     fail
; case 7: div r8 0xff01 / 0x0 -> #DE
        mov     ebp, 7
        mov     word [resume_ip], .c7
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0x0
        div     cl
.c7:
        cmp     word [faulted], 1
        jne     fail
; case 8: div r8 0x100 / 0x0 -> #DE
        mov     ebp, 8
        mov     word [resume_ip], .c8
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     cl, 0x0
        div     cl
.c8:
        cmp     word [faulted], 1
        jne     fail
; case 9: div r8 0xff00 / 0x0 -> #DE
        mov     ebp, 9
        mov     word [resume_ip], .c9
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     cl, 0x0
        div     cl
.c9:
        cmp     word [faulted], 1
        jne     fail
; case 10: div r8 0x1 / 0x1 -> q=0x1 r=0x0
        mov     ebp, 10
        mov     word [resume_ip], .c10
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     cl, 0x1
        div     cl
.c10:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 11: div r8 0xffff / 0x1 -> #DE
        mov     ebp, 11
        mov     word [resume_ip], .c11
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     cl, 0x1
        div     cl
.c11:
        cmp     word [faulted], 1
        jne     fail
; case 12: div r8 0x7f / 0x1 -> q=0x7f r=0x0
        mov     ebp, 12
        mov     word [resume_ip], .c12
        mov     word [faulted], 0
        mov     ax, 0x7f
        mov     cl, 0x1
        div     cl
.c12:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 13: div r8 0xff81 / 0x1 -> #DE
        mov     ebp, 13
        mov     word [resume_ip], .c13
        mov     word [faulted], 0
        mov     ax, 0xff81
        mov     cl, 0x1
        div     cl
.c13:
        cmp     word [faulted], 1
        jne     fail
; case 14: div r8 0x80 / 0x1 -> q=0x80 r=0x0
        mov     ebp, 14
        mov     word [resume_ip], .c14
        mov     word [faulted], 0
        mov     ax, 0x80
        mov     cl, 0x1
        div     cl
.c14:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 15: div r8 0xff80 / 0x1 -> #DE
        mov     ebp, 15
        mov     word [resume_ip], .c15
        mov     word [faulted], 0
        mov     ax, 0xff80
        mov     cl, 0x1
        div     cl
.c15:
        cmp     word [faulted], 1
        jne     fail
; case 16: div r8 0xff / 0x1 -> q=0xff r=0x0
        mov     ebp, 16
        mov     word [resume_ip], .c16
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0x1
        div     cl
.c16:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 17: div r8 0xff01 / 0x1 -> #DE
        mov     ebp, 17
        mov     word [resume_ip], .c17
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0x1
        div     cl
.c17:
        cmp     word [faulted], 1
        jne     fail
; case 18: div r8 0x100 / 0x1 -> #DE
        mov     ebp, 18
        mov     word [resume_ip], .c18
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     cl, 0x1
        div     cl
.c18:
        cmp     word [faulted], 1
        jne     fail
; case 19: div r8 0xff00 / 0x1 -> #DE
        mov     ebp, 19
        mov     word [resume_ip], .c19
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     cl, 0x1
        div     cl
.c19:
        cmp     word [faulted], 1
        jne     fail
; case 20: div r8 0x2 / 0x2 -> q=0x1 r=0x0
        mov     ebp, 20
        mov     word [resume_ip], .c20
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     cl, 0x2
        div     cl
.c20:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 21: div r8 0xfffe / 0x2 -> #DE
        mov     ebp, 21
        mov     word [resume_ip], .c21
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     cl, 0x2
        div     cl
.c21:
        cmp     word [faulted], 1
        jne     fail
; case 22: div r8 0x3 / 0x2 -> q=0x1 r=0x1
        mov     ebp, 22
        mov     word [resume_ip], .c22
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     cl, 0x2
        div     cl
.c22:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 23: div r8 0xfffd / 0x2 -> #DE
        mov     ebp, 23
        mov     word [resume_ip], .c23
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     cl, 0x2
        div     cl
.c23:
        cmp     word [faulted], 1
        jne     fail
; case 24: div r8 0xfe / 0x2 -> q=0x7f r=0x0
        mov     ebp, 24
        mov     word [resume_ip], .c24
        mov     word [faulted], 0
        mov     ax, 0xfe
        mov     cl, 0x2
        div     cl
.c24:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 25: div r8 0xff02 / 0x2 -> #DE
        mov     ebp, 25
        mov     word [resume_ip], .c25
        mov     word [faulted], 0
        mov     ax, 0xff02
        mov     cl, 0x2
        div     cl
.c25:
        cmp     word [faulted], 1
        jne     fail
; case 26: div r8 0xff / 0x2 -> q=0x7f r=0x1
        mov     ebp, 26
        mov     word [resume_ip], .c26
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0x2
        div     cl
.c26:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 27: div r8 0xff01 / 0x2 -> #DE
        mov     ebp, 27
        mov     word [resume_ip], .c27
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0x2
        div     cl
.c27:
        cmp     word [faulted], 1
        jne     fail
; case 28: div r8 0x100 / 0x2 -> q=0x80 r=0x0
        mov     ebp, 28
        mov     word [resume_ip], .c28
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     cl, 0x2
        div     cl
.c28:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 29: div r8 0xff00 / 0x2 -> #DE
        mov     ebp, 29
        mov     word [resume_ip], .c29
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     cl, 0x2
        div     cl
.c29:
        cmp     word [faulted], 1
        jne     fail
; case 30: div r8 0x101 / 0x2 -> q=0x80 r=0x1
        mov     ebp, 30
        mov     word [resume_ip], .c30
        mov     word [faulted], 0
        mov     ax, 0x101
        mov     cl, 0x2
        div     cl
.c30:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 31: div r8 0xfeff / 0x2 -> #DE
        mov     ebp, 31
        mov     word [resume_ip], .c31
        mov     word [faulted], 0
        mov     ax, 0xfeff
        mov     cl, 0x2
        div     cl
.c31:
        cmp     word [faulted], 1
        jne     fail
; case 32: div r8 0x1fe / 0x2 -> q=0xff r=0x0
        mov     ebp, 32
        mov     word [resume_ip], .c32
        mov     word [faulted], 0
        mov     ax, 0x1fe
        mov     cl, 0x2
        div     cl
.c32:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 33: div r8 0xfe02 / 0x2 -> #DE
        mov     ebp, 33
        mov     word [resume_ip], .c33
        mov     word [faulted], 0
        mov     ax, 0xfe02
        mov     cl, 0x2
        div     cl
.c33:
        cmp     word [faulted], 1
        jne     fail
; case 34: div r8 0x1ff / 0x2 -> q=0xff r=0x1
        mov     ebp, 34
        mov     word [resume_ip], .c34
        mov     word [faulted], 0
        mov     ax, 0x1ff
        mov     cl, 0x2
        div     cl
.c34:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 35: div r8 0xfe01 / 0x2 -> #DE
        mov     ebp, 35
        mov     word [resume_ip], .c35
        mov     word [faulted], 0
        mov     ax, 0xfe01
        mov     cl, 0x2
        div     cl
.c35:
        cmp     word [faulted], 1
        jne     fail
; case 36: div r8 0x200 / 0x2 -> #DE
        mov     ebp, 36
        mov     word [resume_ip], .c36
        mov     word [faulted], 0
        mov     ax, 0x200
        mov     cl, 0x2
        div     cl
.c36:
        cmp     word [faulted], 1
        jne     fail
; case 37: div r8 0xfe00 / 0x2 -> #DE
        mov     ebp, 37
        mov     word [resume_ip], .c37
        mov     word [faulted], 0
        mov     ax, 0xfe00
        mov     cl, 0x2
        div     cl
.c37:
        cmp     word [faulted], 1
        jne     fail
; case 38: div r8 0x201 / 0x2 -> #DE
        mov     ebp, 38
        mov     word [resume_ip], .c38
        mov     word [faulted], 0
        mov     ax, 0x201
        mov     cl, 0x2
        div     cl
.c38:
        cmp     word [faulted], 1
        jne     fail
; case 39: div r8 0xfdff / 0x2 -> #DE
        mov     ebp, 39
        mov     word [resume_ip], .c39
        mov     word [faulted], 0
        mov     ax, 0xfdff
        mov     cl, 0x2
        div     cl
.c39:
        cmp     word [faulted], 1
        jne     fail
; case 40: div r8 0x7f / 0x7f -> q=0x1 r=0x0
        mov     ebp, 40
        mov     word [resume_ip], .c40
        mov     word [faulted], 0
        mov     ax, 0x7f
        mov     cl, 0x7f
        div     cl
.c40:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 41: div r8 0xff81 / 0x7f -> #DE
        mov     ebp, 41
        mov     word [resume_ip], .c41
        mov     word [faulted], 0
        mov     ax, 0xff81
        mov     cl, 0x7f
        div     cl
.c41:
        cmp     word [faulted], 1
        jne     fail
; case 42: div r8 0xfd / 0x7f -> q=0x1 r=0x7e
        mov     ebp, 42
        mov     word [resume_ip], .c42
        mov     word [faulted], 0
        mov     ax, 0xfd
        mov     cl, 0x7f
        div     cl
.c42:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x7e
        jne     fail
; case 43: div r8 0xff03 / 0x7f -> #DE
        mov     ebp, 43
        mov     word [resume_ip], .c43
        mov     word [faulted], 0
        mov     ax, 0xff03
        mov     cl, 0x7f
        div     cl
.c43:
        cmp     word [faulted], 1
        jne     fail
; case 44: div r8 0x3f01 / 0x7f -> q=0x7f r=0x0
        mov     ebp, 44
        mov     word [resume_ip], .c44
        mov     word [faulted], 0
        mov     ax, 0x3f01
        mov     cl, 0x7f
        div     cl
.c44:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 45: div r8 0xc0ff / 0x7f -> #DE
        mov     ebp, 45
        mov     word [resume_ip], .c45
        mov     word [faulted], 0
        mov     ax, 0xc0ff
        mov     cl, 0x7f
        div     cl
.c45:
        cmp     word [faulted], 1
        jne     fail
; case 46: div r8 0x3f7f / 0x7f -> q=0x7f r=0x7e
        mov     ebp, 46
        mov     word [resume_ip], .c46
        mov     word [faulted], 0
        mov     ax, 0x3f7f
        mov     cl, 0x7f
        div     cl
.c46:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x7e
        jne     fail
; case 47: div r8 0xc081 / 0x7f -> #DE
        mov     ebp, 47
        mov     word [resume_ip], .c47
        mov     word [faulted], 0
        mov     ax, 0xc081
        mov     cl, 0x7f
        div     cl
.c47:
        cmp     word [faulted], 1
        jne     fail
; case 48: div r8 0x3f80 / 0x7f -> q=0x80 r=0x0
        mov     ebp, 48
        mov     word [resume_ip], .c48
        mov     word [faulted], 0
        mov     ax, 0x3f80
        mov     cl, 0x7f
        div     cl
.c48:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 49: div r8 0xc080 / 0x7f -> #DE
        mov     ebp, 49
        mov     word [resume_ip], .c49
        mov     word [faulted], 0
        mov     ax, 0xc080
        mov     cl, 0x7f
        div     cl
.c49:
        cmp     word [faulted], 1
        jne     fail
; case 50: div r8 0x3ffe / 0x7f -> q=0x80 r=0x7e
        mov     ebp, 50
        mov     word [resume_ip], .c50
        mov     word [faulted], 0
        mov     ax, 0x3ffe
        mov     cl, 0x7f
        div     cl
.c50:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x7e
        jne     fail
; case 51: div r8 0xc002 / 0x7f -> #DE
        mov     ebp, 51
        mov     word [resume_ip], .c51
        mov     word [faulted], 0
        mov     ax, 0xc002
        mov     cl, 0x7f
        div     cl
.c51:
        cmp     word [faulted], 1
        jne     fail
; case 52: div r8 0x7e81 / 0x7f -> q=0xff r=0x0
        mov     ebp, 52
        mov     word [resume_ip], .c52
        mov     word [faulted], 0
        mov     ax, 0x7e81
        mov     cl, 0x7f
        div     cl
.c52:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 53: div r8 0x817f / 0x7f -> #DE
        mov     ebp, 53
        mov     word [resume_ip], .c53
        mov     word [faulted], 0
        mov     ax, 0x817f
        mov     cl, 0x7f
        div     cl
.c53:
        cmp     word [faulted], 1
        jne     fail
; case 54: div r8 0x7eff / 0x7f -> q=0xff r=0x7e
        mov     ebp, 54
        mov     word [resume_ip], .c54
        mov     word [faulted], 0
        mov     ax, 0x7eff
        mov     cl, 0x7f
        div     cl
.c54:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x7e
        jne     fail
; case 55: div r8 0x8101 / 0x7f -> #DE
        mov     ebp, 55
        mov     word [resume_ip], .c55
        mov     word [faulted], 0
        mov     ax, 0x8101
        mov     cl, 0x7f
        div     cl
.c55:
        cmp     word [faulted], 1
        jne     fail
; case 56: div r8 0x7f00 / 0x7f -> #DE
        mov     ebp, 56
        mov     word [resume_ip], .c56
        mov     word [faulted], 0
        mov     ax, 0x7f00
        mov     cl, 0x7f
        div     cl
.c56:
        cmp     word [faulted], 1
        jne     fail
; case 57: div r8 0x8100 / 0x7f -> #DE
        mov     ebp, 57
        mov     word [resume_ip], .c57
        mov     word [faulted], 0
        mov     ax, 0x8100
        mov     cl, 0x7f
        div     cl
.c57:
        cmp     word [faulted], 1
        jne     fail
; case 58: div r8 0x7f7e / 0x7f -> #DE
        mov     ebp, 58
        mov     word [resume_ip], .c58
        mov     word [faulted], 0
        mov     ax, 0x7f7e
        mov     cl, 0x7f
        div     cl
.c58:
        cmp     word [faulted], 1
        jne     fail
; case 59: div r8 0x8082 / 0x7f -> #DE
        mov     ebp, 59
        mov     word [resume_ip], .c59
        mov     word [faulted], 0
        mov     ax, 0x8082
        mov     cl, 0x7f
        div     cl
.c59:
        cmp     word [faulted], 1
        jne     fail
; case 60: div r8 0x80 / 0x80 -> q=0x1 r=0x0
        mov     ebp, 60
        mov     word [resume_ip], .c60
        mov     word [faulted], 0
        mov     ax, 0x80
        mov     cl, 0x80
        div     cl
.c60:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 61: div r8 0xff80 / 0x80 -> #DE
        mov     ebp, 61
        mov     word [resume_ip], .c61
        mov     word [faulted], 0
        mov     ax, 0xff80
        mov     cl, 0x80
        div     cl
.c61:
        cmp     word [faulted], 1
        jne     fail
; case 62: div r8 0xff / 0x80 -> q=0x1 r=0x7f
        mov     ebp, 62
        mov     word [resume_ip], .c62
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0x80
        div     cl
.c62:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x7f
        jne     fail
; case 63: div r8 0xff01 / 0x80 -> #DE
        mov     ebp, 63
        mov     word [resume_ip], .c63
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0x80
        div     cl
.c63:
        cmp     word [faulted], 1
        jne     fail
; case 64: div r8 0x3f80 / 0x80 -> q=0x7f r=0x0
        mov     ebp, 64
        mov     word [resume_ip], .c64
        mov     word [faulted], 0
        mov     ax, 0x3f80
        mov     cl, 0x80
        div     cl
.c64:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 65: div r8 0xc080 / 0x80 -> #DE
        mov     ebp, 65
        mov     word [resume_ip], .c65
        mov     word [faulted], 0
        mov     ax, 0xc080
        mov     cl, 0x80
        div     cl
.c65:
        cmp     word [faulted], 1
        jne     fail
; case 66: div r8 0x3fff / 0x80 -> q=0x7f r=0x7f
        mov     ebp, 66
        mov     word [resume_ip], .c66
        mov     word [faulted], 0
        mov     ax, 0x3fff
        mov     cl, 0x80
        div     cl
.c66:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x7f
        jne     fail
; case 67: div r8 0xc001 / 0x80 -> #DE
        mov     ebp, 67
        mov     word [resume_ip], .c67
        mov     word [faulted], 0
        mov     ax, 0xc001
        mov     cl, 0x80
        div     cl
.c67:
        cmp     word [faulted], 1
        jne     fail
; case 68: div r8 0x4000 / 0x80 -> q=0x80 r=0x0
        mov     ebp, 68
        mov     word [resume_ip], .c68
        mov     word [faulted], 0
        mov     ax, 0x4000
        mov     cl, 0x80
        div     cl
.c68:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 69: div r8 0xc000 / 0x80 -> #DE
        mov     ebp, 69
        mov     word [resume_ip], .c69
        mov     word [faulted], 0
        mov     ax, 0xc000
        mov     cl, 0x80
        div     cl
.c69:
        cmp     word [faulted], 1
        jne     fail
; case 70: div r8 0x407f / 0x80 -> q=0x80 r=0x7f
        mov     ebp, 70
        mov     word [resume_ip], .c70
        mov     word [faulted], 0
        mov     ax, 0x407f
        mov     cl, 0x80
        div     cl
.c70:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x7f
        jne     fail
; case 71: div r8 0xbf81 / 0x80 -> #DE
        mov     ebp, 71
        mov     word [resume_ip], .c71
        mov     word [faulted], 0
        mov     ax, 0xbf81
        mov     cl, 0x80
        div     cl
.c71:
        cmp     word [faulted], 1
        jne     fail
; case 72: div r8 0x7f80 / 0x80 -> q=0xff r=0x0
        mov     ebp, 72
        mov     word [resume_ip], .c72
        mov     word [faulted], 0
        mov     ax, 0x7f80
        mov     cl, 0x80
        div     cl
.c72:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 73: div r8 0x8080 / 0x80 -> #DE
        mov     ebp, 73
        mov     word [resume_ip], .c73
        mov     word [faulted], 0
        mov     ax, 0x8080
        mov     cl, 0x80
        div     cl
.c73:
        cmp     word [faulted], 1
        jne     fail
; case 74: div r8 0x7fff / 0x80 -> q=0xff r=0x7f
        mov     ebp, 74
        mov     word [resume_ip], .c74
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     cl, 0x80
        div     cl
.c74:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x7f
        jne     fail
; case 75: div r8 0x8001 / 0x80 -> #DE
        mov     ebp, 75
        mov     word [resume_ip], .c75
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     cl, 0x80
        div     cl
.c75:
        cmp     word [faulted], 1
        jne     fail
; case 76: div r8 0x8000 / 0x80 -> #DE
        mov     ebp, 76
        mov     word [resume_ip], .c76
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     cl, 0x80
        div     cl
.c76:
        cmp     word [faulted], 1
        jne     fail
; case 77: div r8 0x807f / 0x80 -> #DE
        mov     ebp, 77
        mov     word [resume_ip], .c77
        mov     word [faulted], 0
        mov     ax, 0x807f
        mov     cl, 0x80
        div     cl
.c77:
        cmp     word [faulted], 1
        jne     fail
; case 78: div r8 0x7f81 / 0x80 -> q=0xff r=0x1
        mov     ebp, 78
        mov     word [resume_ip], .c78
        mov     word [faulted], 0
        mov     ax, 0x7f81
        mov     cl, 0x80
        div     cl
.c78:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 79: div r8 0x81 / 0x81 -> q=0x1 r=0x0
        mov     ebp, 79
        mov     word [resume_ip], .c79
        mov     word [faulted], 0
        mov     ax, 0x81
        mov     cl, 0x81
        div     cl
.c79:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 80: div r8 0xff7f / 0x81 -> #DE
        mov     ebp, 80
        mov     word [resume_ip], .c80
        mov     word [faulted], 0
        mov     ax, 0xff7f
        mov     cl, 0x81
        div     cl
.c80:
        cmp     word [faulted], 1
        jne     fail
; case 81: div r8 0x101 / 0x81 -> q=0x1 r=0x80
        mov     ebp, 81
        mov     word [resume_ip], .c81
        mov     word [faulted], 0
        mov     ax, 0x101
        mov     cl, 0x81
        div     cl
.c81:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x80
        jne     fail
; case 82: div r8 0xfeff / 0x81 -> #DE
        mov     ebp, 82
        mov     word [resume_ip], .c82
        mov     word [faulted], 0
        mov     ax, 0xfeff
        mov     cl, 0x81
        div     cl
.c82:
        cmp     word [faulted], 1
        jne     fail
; case 83: div r8 0x3fff / 0x81 -> q=0x7f r=0x0
        mov     ebp, 83
        mov     word [resume_ip], .c83
        mov     word [faulted], 0
        mov     ax, 0x3fff
        mov     cl, 0x81
        div     cl
.c83:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 84: div r8 0xc001 / 0x81 -> #DE
        mov     ebp, 84
        mov     word [resume_ip], .c84
        mov     word [faulted], 0
        mov     ax, 0xc001
        mov     cl, 0x81
        div     cl
.c84:
        cmp     word [faulted], 1
        jne     fail
; case 85: div r8 0x407f / 0x81 -> q=0x7f r=0x80
        mov     ebp, 85
        mov     word [resume_ip], .c85
        mov     word [faulted], 0
        mov     ax, 0x407f
        mov     cl, 0x81
        div     cl
.c85:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x80
        jne     fail
; case 86: div r8 0xbf81 / 0x81 -> #DE
        mov     ebp, 86
        mov     word [resume_ip], .c86
        mov     word [faulted], 0
        mov     ax, 0xbf81
        mov     cl, 0x81
        div     cl
.c86:
        cmp     word [faulted], 1
        jne     fail
; case 87: div r8 0x4080 / 0x81 -> q=0x80 r=0x0
        mov     ebp, 87
        mov     word [resume_ip], .c87
        mov     word [faulted], 0
        mov     ax, 0x4080
        mov     cl, 0x81
        div     cl
.c87:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 88: div r8 0xbf80 / 0x81 -> #DE
        mov     ebp, 88
        mov     word [resume_ip], .c88
        mov     word [faulted], 0
        mov     ax, 0xbf80
        mov     cl, 0x81
        div     cl
.c88:
        cmp     word [faulted], 1
        jne     fail
; case 89: div r8 0x4100 / 0x81 -> q=0x80 r=0x80
        mov     ebp, 89
        mov     word [resume_ip], .c89
        mov     word [faulted], 0
        mov     ax, 0x4100
        mov     cl, 0x81
        div     cl
.c89:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x80
        jne     fail
; case 90: div r8 0xbf00 / 0x81 -> #DE
        mov     ebp, 90
        mov     word [resume_ip], .c90
        mov     word [faulted], 0
        mov     ax, 0xbf00
        mov     cl, 0x81
        div     cl
.c90:
        cmp     word [faulted], 1
        jne     fail
; case 91: div r8 0x807f / 0x81 -> q=0xff r=0x0
        mov     ebp, 91
        mov     word [resume_ip], .c91
        mov     word [faulted], 0
        mov     ax, 0x807f
        mov     cl, 0x81
        div     cl
.c91:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 92: div r8 0x7f81 / 0x81 -> q=0xfd r=0x4
        mov     ebp, 92
        mov     word [resume_ip], .c92
        mov     word [faulted], 0
        mov     ax, 0x7f81
        mov     cl, 0x81
        div     cl
.c92:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xfd
        jne     fail
        cmp     ah, 0x4
        jne     fail
; case 93: div r8 0x80ff / 0x81 -> q=0xff r=0x80
        mov     ebp, 93
        mov     word [resume_ip], .c93
        mov     word [faulted], 0
        mov     ax, 0x80ff
        mov     cl, 0x81
        div     cl
.c93:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x80
        jne     fail
; case 94: div r8 0x7f01 / 0x81 -> q=0xfc r=0x5
        mov     ebp, 94
        mov     word [resume_ip], .c94
        mov     word [faulted], 0
        mov     ax, 0x7f01
        mov     cl, 0x81
        div     cl
.c94:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xfc
        jne     fail
        cmp     ah, 0x5
        jne     fail
; case 95: div r8 0x8100 / 0x81 -> #DE
        mov     ebp, 95
        mov     word [resume_ip], .c95
        mov     word [faulted], 0
        mov     ax, 0x8100
        mov     cl, 0x81
        div     cl
.c95:
        cmp     word [faulted], 1
        jne     fail
; case 96: div r8 0x7f00 / 0x81 -> q=0xfc r=0x4
        mov     ebp, 96
        mov     word [resume_ip], .c96
        mov     word [faulted], 0
        mov     ax, 0x7f00
        mov     cl, 0x81
        div     cl
.c96:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xfc
        jne     fail
        cmp     ah, 0x4
        jne     fail
; case 97: div r8 0x8180 / 0x81 -> #DE
        mov     ebp, 97
        mov     word [resume_ip], .c97
        mov     word [faulted], 0
        mov     ax, 0x8180
        mov     cl, 0x81
        div     cl
.c97:
        cmp     word [faulted], 1
        jne     fail
; case 98: div r8 0x7e80 / 0x81 -> q=0xfb r=0x5
        mov     ebp, 98
        mov     word [resume_ip], .c98
        mov     word [faulted], 0
        mov     ax, 0x7e80
        mov     cl, 0x81
        div     cl
.c98:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xfb
        jne     fail
        cmp     ah, 0x5
        jne     fail
; case 99: div r8 0xfe / 0xfe -> q=0x1 r=0x0
        mov     ebp, 99
        mov     word [resume_ip], .c99
        mov     word [faulted], 0
        mov     ax, 0xfe
        mov     cl, 0xfe
        div     cl
.c99:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 100: div r8 0xff02 / 0xfe -> #DE
        mov     ebp, 100
        mov     word [resume_ip], .c100
        mov     word [faulted], 0
        mov     ax, 0xff02
        mov     cl, 0xfe
        div     cl
.c100:
        cmp     word [faulted], 1
        jne     fail
; case 101: div r8 0x1fb / 0xfe -> q=0x1 r=0xfd
        mov     ebp, 101
        mov     word [resume_ip], .c101
        mov     word [faulted], 0
        mov     ax, 0x1fb
        mov     cl, 0xfe
        div     cl
.c101:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0xfd
        jne     fail
; case 102: div r8 0xfe05 / 0xfe -> #DE
        mov     ebp, 102
        mov     word [resume_ip], .c102
        mov     word [faulted], 0
        mov     ax, 0xfe05
        mov     cl, 0xfe
        div     cl
.c102:
        cmp     word [faulted], 1
        jne     fail
; case 103: div r8 0x7e02 / 0xfe -> q=0x7f r=0x0
        mov     ebp, 103
        mov     word [resume_ip], .c103
        mov     word [faulted], 0
        mov     ax, 0x7e02
        mov     cl, 0xfe
        div     cl
.c103:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 104: div r8 0x81fe / 0xfe -> q=0x83 r=0x4
        mov     ebp, 104
        mov     word [resume_ip], .c104
        mov     word [faulted], 0
        mov     ax, 0x81fe
        mov     cl, 0xfe
        div     cl
.c104:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x83
        jne     fail
        cmp     ah, 0x4
        jne     fail
; case 105: div r8 0x7eff / 0xfe -> q=0x7f r=0xfd
        mov     ebp, 105
        mov     word [resume_ip], .c105
        mov     word [faulted], 0
        mov     ax, 0x7eff
        mov     cl, 0xfe
        div     cl
.c105:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0xfd
        jne     fail
; case 106: div r8 0x8101 / 0xfe -> q=0x82 r=0x5
        mov     ebp, 106
        mov     word [resume_ip], .c106
        mov     word [faulted], 0
        mov     ax, 0x8101
        mov     cl, 0xfe
        div     cl
.c106:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x82
        jne     fail
        cmp     ah, 0x5
        jne     fail
; case 107: div r8 0x7f00 / 0xfe -> q=0x80 r=0x0
        mov     ebp, 107
        mov     word [resume_ip], .c107
        mov     word [faulted], 0
        mov     ax, 0x7f00
        mov     cl, 0xfe
        div     cl
.c107:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 108: div r8 0x8100 / 0xfe -> q=0x82 r=0x4
        mov     ebp, 108
        mov     word [resume_ip], .c108
        mov     word [faulted], 0
        mov     ax, 0x8100
        mov     cl, 0xfe
        div     cl
.c108:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x82
        jne     fail
        cmp     ah, 0x4
        jne     fail
; case 109: div r8 0x7ffd / 0xfe -> q=0x80 r=0xfd
        mov     ebp, 109
        mov     word [resume_ip], .c109
        mov     word [faulted], 0
        mov     ax, 0x7ffd
        mov     cl, 0xfe
        div     cl
.c109:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0xfd
        jne     fail
; case 110: div r8 0x8003 / 0xfe -> q=0x81 r=0x5
        mov     ebp, 110
        mov     word [resume_ip], .c110
        mov     word [faulted], 0
        mov     ax, 0x8003
        mov     cl, 0xfe
        div     cl
.c110:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x5
        jne     fail
; case 111: div r8 0xfd02 / 0xfe -> q=0xff r=0x0
        mov     ebp, 111
        mov     word [resume_ip], .c111
        mov     word [faulted], 0
        mov     ax, 0xfd02
        mov     cl, 0xfe
        div     cl
.c111:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 112: div r8 0x2fe / 0xfe -> q=0x3 r=0x4
        mov     ebp, 112
        mov     word [resume_ip], .c112
        mov     word [faulted], 0
        mov     ax, 0x2fe
        mov     cl, 0xfe
        div     cl
.c112:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x3
        jne     fail
        cmp     ah, 0x4
        jne     fail
; case 113: div r8 0xfdff / 0xfe -> q=0xff r=0xfd
        mov     ebp, 113
        mov     word [resume_ip], .c113
        mov     word [faulted], 0
        mov     ax, 0xfdff
        mov     cl, 0xfe
        div     cl
.c113:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0xfd
        jne     fail
; case 114: div r8 0x201 / 0xfe -> q=0x2 r=0x5
        mov     ebp, 114
        mov     word [resume_ip], .c114
        mov     word [faulted], 0
        mov     ax, 0x201
        mov     cl, 0xfe
        div     cl
.c114:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x2
        jne     fail
        cmp     ah, 0x5
        jne     fail
; case 115: div r8 0xfe00 / 0xfe -> #DE
        mov     ebp, 115
        mov     word [resume_ip], .c115
        mov     word [faulted], 0
        mov     ax, 0xfe00
        mov     cl, 0xfe
        div     cl
.c115:
        cmp     word [faulted], 1
        jne     fail
; case 116: div r8 0x200 / 0xfe -> q=0x2 r=0x4
        mov     ebp, 116
        mov     word [resume_ip], .c116
        mov     word [faulted], 0
        mov     ax, 0x200
        mov     cl, 0xfe
        div     cl
.c116:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x2
        jne     fail
        cmp     ah, 0x4
        jne     fail
; case 117: div r8 0xfefd / 0xfe -> #DE
        mov     ebp, 117
        mov     word [resume_ip], .c117
        mov     word [faulted], 0
        mov     ax, 0xfefd
        mov     cl, 0xfe
        div     cl
.c117:
        cmp     word [faulted], 1
        jne     fail
; case 118: div r8 0x103 / 0xfe -> q=0x1 r=0x5
        mov     ebp, 118
        mov     word [resume_ip], .c118
        mov     word [faulted], 0
        mov     ax, 0x103
        mov     cl, 0xfe
        div     cl
.c118:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x5
        jne     fail
; case 119: div r8 0xff / 0xff -> q=0x1 r=0x0
        mov     ebp, 119
        mov     word [resume_ip], .c119
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0xff
        div     cl
.c119:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 120: div r8 0xff01 / 0xff -> #DE
        mov     ebp, 120
        mov     word [resume_ip], .c120
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0xff
        div     cl
.c120:
        cmp     word [faulted], 1
        jne     fail
; case 121: div r8 0x1fd / 0xff -> q=0x1 r=0xfe
        mov     ebp, 121
        mov     word [resume_ip], .c121
        mov     word [faulted], 0
        mov     ax, 0x1fd
        mov     cl, 0xff
        div     cl
.c121:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0xfe
        jne     fail
; case 122: div r8 0xfe03 / 0xff -> q=0xff r=0x2
        mov     ebp, 122
        mov     word [resume_ip], .c122
        mov     word [faulted], 0
        mov     ax, 0xfe03
        mov     cl, 0xff
        div     cl
.c122:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x2
        jne     fail
; case 123: div r8 0x7e81 / 0xff -> q=0x7f r=0x0
        mov     ebp, 123
        mov     word [resume_ip], .c123
        mov     word [faulted], 0
        mov     ax, 0x7e81
        mov     cl, 0xff
        div     cl
.c123:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 124: div r8 0x817f / 0xff -> q=0x82 r=0x1
        mov     ebp, 124
        mov     word [resume_ip], .c124
        mov     word [faulted], 0
        mov     ax, 0x817f
        mov     cl, 0xff
        div     cl
.c124:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x82
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 125: div r8 0x7f7f / 0xff -> q=0x7f r=0xfe
        mov     ebp, 125
        mov     word [resume_ip], .c125
        mov     word [faulted], 0
        mov     ax, 0x7f7f
        mov     cl, 0xff
        div     cl
.c125:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0xfe
        jne     fail
; case 126: div r8 0x8081 / 0xff -> q=0x81 r=0x2
        mov     ebp, 126
        mov     word [resume_ip], .c126
        mov     word [faulted], 0
        mov     ax, 0x8081
        mov     cl, 0xff
        div     cl
.c126:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x2
        jne     fail
; case 127: div r8 0x7f80 / 0xff -> q=0x80 r=0x0
        mov     ebp, 127
        mov     word [resume_ip], .c127
        mov     word [faulted], 0
        mov     ax, 0x7f80
        mov     cl, 0xff
        div     cl
.c127:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 128: div r8 0x8080 / 0xff -> q=0x81 r=0x1
        mov     ebp, 128
        mov     word [resume_ip], .c128
        mov     word [faulted], 0
        mov     ax, 0x8080
        mov     cl, 0xff
        div     cl
.c128:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 129: div r8 0x807e / 0xff -> q=0x80 r=0xfe
        mov     ebp, 129
        mov     word [resume_ip], .c129
        mov     word [faulted], 0
        mov     ax, 0x807e
        mov     cl, 0xff
        div     cl
.c129:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0xfe
        jne     fail
; case 130: div r8 0x7f82 / 0xff -> q=0x80 r=0x2
        mov     ebp, 130
        mov     word [resume_ip], .c130
        mov     word [faulted], 0
        mov     ax, 0x7f82
        mov     cl, 0xff
        div     cl
.c130:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x2
        jne     fail
; case 131: div r8 0xfe01 / 0xff -> q=0xff r=0x0
        mov     ebp, 131
        mov     word [resume_ip], .c131
        mov     word [faulted], 0
        mov     ax, 0xfe01
        mov     cl, 0xff
        div     cl
.c131:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 132: div r8 0x1ff / 0xff -> q=0x2 r=0x1
        mov     ebp, 132
        mov     word [resume_ip], .c132
        mov     word [faulted], 0
        mov     ax, 0x1ff
        mov     cl, 0xff
        div     cl
.c132:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x2
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 133: div r8 0xfeff / 0xff -> q=0xff r=0xfe
        mov     ebp, 133
        mov     word [resume_ip], .c133
        mov     word [faulted], 0
        mov     ax, 0xfeff
        mov     cl, 0xff
        div     cl
.c133:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0xfe
        jne     fail
; case 134: div r8 0x101 / 0xff -> q=0x1 r=0x2
        mov     ebp, 134
        mov     word [resume_ip], .c134
        mov     word [faulted], 0
        mov     ax, 0x101
        mov     cl, 0xff
        div     cl
.c134:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x2
        jne     fail
; case 135: div r8 0xff00 / 0xff -> #DE
        mov     ebp, 135
        mov     word [resume_ip], .c135
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     cl, 0xff
        div     cl
.c135:
        cmp     word [faulted], 1
        jne     fail
; case 136: div r8 0x100 / 0xff -> q=0x1 r=0x1
        mov     ebp, 136
        mov     word [resume_ip], .c136
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     cl, 0xff
        div     cl
.c136:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 137: div r8 0xfffe / 0xff -> #DE
        mov     ebp, 137
        mov     word [resume_ip], .c137
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     cl, 0xff
        div     cl
.c137:
        cmp     word [faulted], 1
        jne     fail
; case 138: div r8 0x2 / 0xff -> q=0x0 r=0x2
        mov     ebp, 138
        mov     word [resume_ip], .c138
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     cl, 0xff
        div     cl
.c138:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x0
        jne     fail
        cmp     ah, 0x2
        jne     fail
; case 139: idiv r8 0x1 / 0x0 -> #DE
        mov     ebp, 139
        mov     word [resume_ip], .c139
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     cl, 0x0
        idiv     cl
.c139:
        cmp     word [faulted], 1
        jne     fail
; case 140: idiv r8 0xffff / 0x0 -> #DE
        mov     ebp, 140
        mov     word [resume_ip], .c140
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     cl, 0x0
        idiv     cl
.c140:
        cmp     word [faulted], 1
        jne     fail
; case 141: idiv r8 0x7f / 0x0 -> #DE
        mov     ebp, 141
        mov     word [resume_ip], .c141
        mov     word [faulted], 0
        mov     ax, 0x7f
        mov     cl, 0x0
        idiv     cl
.c141:
        cmp     word [faulted], 1
        jne     fail
; case 142: idiv r8 0xff81 / 0x0 -> #DE
        mov     ebp, 142
        mov     word [resume_ip], .c142
        mov     word [faulted], 0
        mov     ax, 0xff81
        mov     cl, 0x0
        idiv     cl
.c142:
        cmp     word [faulted], 1
        jne     fail
; case 143: idiv r8 0x80 / 0x0 -> #DE
        mov     ebp, 143
        mov     word [resume_ip], .c143
        mov     word [faulted], 0
        mov     ax, 0x80
        mov     cl, 0x0
        idiv     cl
.c143:
        cmp     word [faulted], 1
        jne     fail
; case 144: idiv r8 0xff80 / 0x0 -> #DE
        mov     ebp, 144
        mov     word [resume_ip], .c144
        mov     word [faulted], 0
        mov     ax, 0xff80
        mov     cl, 0x0
        idiv     cl
.c144:
        cmp     word [faulted], 1
        jne     fail
; case 145: idiv r8 0xff / 0x0 -> #DE
        mov     ebp, 145
        mov     word [resume_ip], .c145
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0x0
        idiv     cl
.c145:
        cmp     word [faulted], 1
        jne     fail
; case 146: idiv r8 0xff01 / 0x0 -> #DE
        mov     ebp, 146
        mov     word [resume_ip], .c146
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0x0
        idiv     cl
.c146:
        cmp     word [faulted], 1
        jne     fail
; case 147: idiv r8 0x100 / 0x0 -> #DE
        mov     ebp, 147
        mov     word [resume_ip], .c147
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     cl, 0x0
        idiv     cl
.c147:
        cmp     word [faulted], 1
        jne     fail
; case 148: idiv r8 0xff00 / 0x0 -> #DE
        mov     ebp, 148
        mov     word [resume_ip], .c148
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     cl, 0x0
        idiv     cl
.c148:
        cmp     word [faulted], 1
        jne     fail
; case 149: idiv r8 0x1 / 0x1 -> q=0x1 r=0x0
        mov     ebp, 149
        mov     word [resume_ip], .c149
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     cl, 0x1
        idiv     cl
.c149:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 150: idiv r8 0xffff / 0x1 -> q=0xff r=0x0
        mov     ebp, 150
        mov     word [resume_ip], .c150
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     cl, 0x1
        idiv     cl
.c150:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 151: idiv r8 0x7f / 0x1 -> q=0x7f r=0x0
        mov     ebp, 151
        mov     word [resume_ip], .c151
        mov     word [faulted], 0
        mov     ax, 0x7f
        mov     cl, 0x1
        idiv     cl
.c151:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 152: idiv r8 0xff81 / 0x1 -> q=0x81 r=0x0
        mov     ebp, 152
        mov     word [resume_ip], .c152
        mov     word [faulted], 0
        mov     ax, 0xff81
        mov     cl, 0x1
        idiv     cl
.c152:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 153: idiv r8 0x80 / 0x1 -> #DE
        mov     ebp, 153
        mov     word [resume_ip], .c153
        mov     word [faulted], 0
        mov     ax, 0x80
        mov     cl, 0x1
        idiv     cl
.c153:
        cmp     word [faulted], 1
        jne     fail
; case 154: idiv r8 0xff80 / 0x1 -> q=0x80 r=0x0
        mov     ebp, 154
        mov     word [resume_ip], .c154
        mov     word [faulted], 0
        mov     ax, 0xff80
        mov     cl, 0x1
        idiv     cl
.c154:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 155: idiv r8 0xff / 0x1 -> #DE
        mov     ebp, 155
        mov     word [resume_ip], .c155
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0x1
        idiv     cl
.c155:
        cmp     word [faulted], 1
        jne     fail
; case 156: idiv r8 0xff01 / 0x1 -> #DE
        mov     ebp, 156
        mov     word [resume_ip], .c156
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0x1
        idiv     cl
.c156:
        cmp     word [faulted], 1
        jne     fail
; case 157: idiv r8 0x100 / 0x1 -> #DE
        mov     ebp, 157
        mov     word [resume_ip], .c157
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     cl, 0x1
        idiv     cl
.c157:
        cmp     word [faulted], 1
        jne     fail
; case 158: idiv r8 0xff00 / 0x1 -> #DE
        mov     ebp, 158
        mov     word [resume_ip], .c158
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     cl, 0x1
        idiv     cl
.c158:
        cmp     word [faulted], 1
        jne     fail
; case 159: idiv r8 0x2 / 0x2 -> q=0x1 r=0x0
        mov     ebp, 159
        mov     word [resume_ip], .c159
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     cl, 0x2
        idiv     cl
.c159:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 160: idiv r8 0xfffe / 0x2 -> q=0xff r=0x0
        mov     ebp, 160
        mov     word [resume_ip], .c160
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     cl, 0x2
        idiv     cl
.c160:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 161: idiv r8 0x3 / 0x2 -> q=0x1 r=0x1
        mov     ebp, 161
        mov     word [resume_ip], .c161
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     cl, 0x2
        idiv     cl
.c161:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 162: idiv r8 0xfffd / 0x2 -> q=0xff r=0xff
        mov     ebp, 162
        mov     word [resume_ip], .c162
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     cl, 0x2
        idiv     cl
.c162:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0xff
        jne     fail
; case 163: idiv r8 0xfe / 0x2 -> q=0x7f r=0x0
        mov     ebp, 163
        mov     word [resume_ip], .c163
        mov     word [faulted], 0
        mov     ax, 0xfe
        mov     cl, 0x2
        idiv     cl
.c163:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 164: idiv r8 0xff02 / 0x2 -> q=0x81 r=0x0
        mov     ebp, 164
        mov     word [resume_ip], .c164
        mov     word [faulted], 0
        mov     ax, 0xff02
        mov     cl, 0x2
        idiv     cl
.c164:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 165: idiv r8 0xff / 0x2 -> q=0x7f r=0x1
        mov     ebp, 165
        mov     word [resume_ip], .c165
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0x2
        idiv     cl
.c165:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 166: idiv r8 0xff01 / 0x2 -> q=0x81 r=0xff
        mov     ebp, 166
        mov     word [resume_ip], .c166
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0x2
        idiv     cl
.c166:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0xff
        jne     fail
; case 167: idiv r8 0x100 / 0x2 -> #DE
        mov     ebp, 167
        mov     word [resume_ip], .c167
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     cl, 0x2
        idiv     cl
.c167:
        cmp     word [faulted], 1
        jne     fail
; case 168: idiv r8 0xff00 / 0x2 -> q=0x80 r=0x0
        mov     ebp, 168
        mov     word [resume_ip], .c168
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     cl, 0x2
        idiv     cl
.c168:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 169: idiv r8 0x101 / 0x2 -> #DE
        mov     ebp, 169
        mov     word [resume_ip], .c169
        mov     word [faulted], 0
        mov     ax, 0x101
        mov     cl, 0x2
        idiv     cl
.c169:
        cmp     word [faulted], 1
        jne     fail
; case 170: idiv r8 0xfeff / 0x2 -> q=0x80 r=0xff
        mov     ebp, 170
        mov     word [resume_ip], .c170
        mov     word [faulted], 0
        mov     ax, 0xfeff
        mov     cl, 0x2
        idiv     cl
.c170:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0xff
        jne     fail
; case 171: idiv r8 0x1fe / 0x2 -> #DE
        mov     ebp, 171
        mov     word [resume_ip], .c171
        mov     word [faulted], 0
        mov     ax, 0x1fe
        mov     cl, 0x2
        idiv     cl
.c171:
        cmp     word [faulted], 1
        jne     fail
; case 172: idiv r8 0xfe02 / 0x2 -> #DE
        mov     ebp, 172
        mov     word [resume_ip], .c172
        mov     word [faulted], 0
        mov     ax, 0xfe02
        mov     cl, 0x2
        idiv     cl
.c172:
        cmp     word [faulted], 1
        jne     fail
; case 173: idiv r8 0x1ff / 0x2 -> #DE
        mov     ebp, 173
        mov     word [resume_ip], .c173
        mov     word [faulted], 0
        mov     ax, 0x1ff
        mov     cl, 0x2
        idiv     cl
.c173:
        cmp     word [faulted], 1
        jne     fail
; case 174: idiv r8 0xfe01 / 0x2 -> #DE
        mov     ebp, 174
        mov     word [resume_ip], .c174
        mov     word [faulted], 0
        mov     ax, 0xfe01
        mov     cl, 0x2
        idiv     cl
.c174:
        cmp     word [faulted], 1
        jne     fail
; case 175: idiv r8 0x200 / 0x2 -> #DE
        mov     ebp, 175
        mov     word [resume_ip], .c175
        mov     word [faulted], 0
        mov     ax, 0x200
        mov     cl, 0x2
        idiv     cl
.c175:
        cmp     word [faulted], 1
        jne     fail
; case 176: idiv r8 0xfe00 / 0x2 -> #DE
        mov     ebp, 176
        mov     word [resume_ip], .c176
        mov     word [faulted], 0
        mov     ax, 0xfe00
        mov     cl, 0x2
        idiv     cl
.c176:
        cmp     word [faulted], 1
        jne     fail
; case 177: idiv r8 0x201 / 0x2 -> #DE
        mov     ebp, 177
        mov     word [resume_ip], .c177
        mov     word [faulted], 0
        mov     ax, 0x201
        mov     cl, 0x2
        idiv     cl
.c177:
        cmp     word [faulted], 1
        jne     fail
; case 178: idiv r8 0xfdff / 0x2 -> #DE
        mov     ebp, 178
        mov     word [resume_ip], .c178
        mov     word [faulted], 0
        mov     ax, 0xfdff
        mov     cl, 0x2
        idiv     cl
.c178:
        cmp     word [faulted], 1
        jne     fail
; case 179: idiv r8 0x7f / 0x7f -> q=0x1 r=0x0
        mov     ebp, 179
        mov     word [resume_ip], .c179
        mov     word [faulted], 0
        mov     ax, 0x7f
        mov     cl, 0x7f
        idiv     cl
.c179:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 180: idiv r8 0xff81 / 0x7f -> q=0xff r=0x0
        mov     ebp, 180
        mov     word [resume_ip], .c180
        mov     word [faulted], 0
        mov     ax, 0xff81
        mov     cl, 0x7f
        idiv     cl
.c180:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 181: idiv r8 0xfd / 0x7f -> q=0x1 r=0x7e
        mov     ebp, 181
        mov     word [resume_ip], .c181
        mov     word [faulted], 0
        mov     ax, 0xfd
        mov     cl, 0x7f
        idiv     cl
.c181:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x7e
        jne     fail
; case 182: idiv r8 0xff03 / 0x7f -> q=0xff r=0x82
        mov     ebp, 182
        mov     word [resume_ip], .c182
        mov     word [faulted], 0
        mov     ax, 0xff03
        mov     cl, 0x7f
        idiv     cl
.c182:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x82
        jne     fail
; case 183: idiv r8 0x3f01 / 0x7f -> q=0x7f r=0x0
        mov     ebp, 183
        mov     word [resume_ip], .c183
        mov     word [faulted], 0
        mov     ax, 0x3f01
        mov     cl, 0x7f
        idiv     cl
.c183:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 184: idiv r8 0xc0ff / 0x7f -> q=0x81 r=0x0
        mov     ebp, 184
        mov     word [resume_ip], .c184
        mov     word [faulted], 0
        mov     ax, 0xc0ff
        mov     cl, 0x7f
        idiv     cl
.c184:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 185: idiv r8 0x3f7f / 0x7f -> q=0x7f r=0x7e
        mov     ebp, 185
        mov     word [resume_ip], .c185
        mov     word [faulted], 0
        mov     ax, 0x3f7f
        mov     cl, 0x7f
        idiv     cl
.c185:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x7e
        jne     fail
; case 186: idiv r8 0xc081 / 0x7f -> q=0x81 r=0x82
        mov     ebp, 186
        mov     word [resume_ip], .c186
        mov     word [faulted], 0
        mov     ax, 0xc081
        mov     cl, 0x7f
        idiv     cl
.c186:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x82
        jne     fail
; case 187: idiv r8 0x3f80 / 0x7f -> #DE
        mov     ebp, 187
        mov     word [resume_ip], .c187
        mov     word [faulted], 0
        mov     ax, 0x3f80
        mov     cl, 0x7f
        idiv     cl
.c187:
        cmp     word [faulted], 1
        jne     fail
; case 188: idiv r8 0xc080 / 0x7f -> q=0x80 r=0x0
        mov     ebp, 188
        mov     word [resume_ip], .c188
        mov     word [faulted], 0
        mov     ax, 0xc080
        mov     cl, 0x7f
        idiv     cl
.c188:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 189: idiv r8 0x3ffe / 0x7f -> #DE
        mov     ebp, 189
        mov     word [resume_ip], .c189
        mov     word [faulted], 0
        mov     ax, 0x3ffe
        mov     cl, 0x7f
        idiv     cl
.c189:
        cmp     word [faulted], 1
        jne     fail
; case 190: idiv r8 0xc002 / 0x7f -> q=0x80 r=0x82
        mov     ebp, 190
        mov     word [resume_ip], .c190
        mov     word [faulted], 0
        mov     ax, 0xc002
        mov     cl, 0x7f
        idiv     cl
.c190:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x82
        jne     fail
; case 191: idiv r8 0x7e81 / 0x7f -> #DE
        mov     ebp, 191
        mov     word [resume_ip], .c191
        mov     word [faulted], 0
        mov     ax, 0x7e81
        mov     cl, 0x7f
        idiv     cl
.c191:
        cmp     word [faulted], 1
        jne     fail
; case 192: idiv r8 0x817f / 0x7f -> #DE
        mov     ebp, 192
        mov     word [resume_ip], .c192
        mov     word [faulted], 0
        mov     ax, 0x817f
        mov     cl, 0x7f
        idiv     cl
.c192:
        cmp     word [faulted], 1
        jne     fail
; case 193: idiv r8 0x7eff / 0x7f -> #DE
        mov     ebp, 193
        mov     word [resume_ip], .c193
        mov     word [faulted], 0
        mov     ax, 0x7eff
        mov     cl, 0x7f
        idiv     cl
.c193:
        cmp     word [faulted], 1
        jne     fail
; case 194: idiv r8 0x8101 / 0x7f -> #DE
        mov     ebp, 194
        mov     word [resume_ip], .c194
        mov     word [faulted], 0
        mov     ax, 0x8101
        mov     cl, 0x7f
        idiv     cl
.c194:
        cmp     word [faulted], 1
        jne     fail
; case 195: idiv r8 0x7f00 / 0x7f -> #DE
        mov     ebp, 195
        mov     word [resume_ip], .c195
        mov     word [faulted], 0
        mov     ax, 0x7f00
        mov     cl, 0x7f
        idiv     cl
.c195:
        cmp     word [faulted], 1
        jne     fail
; case 196: idiv r8 0x8100 / 0x7f -> #DE
        mov     ebp, 196
        mov     word [resume_ip], .c196
        mov     word [faulted], 0
        mov     ax, 0x8100
        mov     cl, 0x7f
        idiv     cl
.c196:
        cmp     word [faulted], 1
        jne     fail
; case 197: idiv r8 0x7f7e / 0x7f -> #DE
        mov     ebp, 197
        mov     word [resume_ip], .c197
        mov     word [faulted], 0
        mov     ax, 0x7f7e
        mov     cl, 0x7f
        idiv     cl
.c197:
        cmp     word [faulted], 1
        jne     fail
; case 198: idiv r8 0x8082 / 0x7f -> #DE
        mov     ebp, 198
        mov     word [resume_ip], .c198
        mov     word [faulted], 0
        mov     ax, 0x8082
        mov     cl, 0x7f
        idiv     cl
.c198:
        cmp     word [faulted], 1
        jne     fail
; case 199: idiv r8 0x80 / 0x80 -> q=0xff r=0x0
        mov     ebp, 199
        mov     word [resume_ip], .c199
        mov     word [faulted], 0
        mov     ax, 0x80
        mov     cl, 0x80
        idiv     cl
.c199:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 200: idiv r8 0xff80 / 0x80 -> q=0x1 r=0x0
        mov     ebp, 200
        mov     word [resume_ip], .c200
        mov     word [faulted], 0
        mov     ax, 0xff80
        mov     cl, 0x80
        idiv     cl
.c200:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 201: idiv r8 0xff / 0x80 -> q=0xff r=0x7f
        mov     ebp, 201
        mov     word [resume_ip], .c201
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0x80
        idiv     cl
.c201:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x7f
        jne     fail
; case 202: idiv r8 0xff01 / 0x80 -> q=0x1 r=0x81
        mov     ebp, 202
        mov     word [resume_ip], .c202
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0x80
        idiv     cl
.c202:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0x81
        jne     fail
; case 203: idiv r8 0x3f80 / 0x80 -> q=0x81 r=0x0
        mov     ebp, 203
        mov     word [resume_ip], .c203
        mov     word [faulted], 0
        mov     ax, 0x3f80
        mov     cl, 0x80
        idiv     cl
.c203:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 204: idiv r8 0xc080 / 0x80 -> q=0x7f r=0x0
        mov     ebp, 204
        mov     word [resume_ip], .c204
        mov     word [faulted], 0
        mov     ax, 0xc080
        mov     cl, 0x80
        idiv     cl
.c204:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 205: idiv r8 0x3fff / 0x80 -> q=0x81 r=0x7f
        mov     ebp, 205
        mov     word [resume_ip], .c205
        mov     word [faulted], 0
        mov     ax, 0x3fff
        mov     cl, 0x80
        idiv     cl
.c205:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x7f
        jne     fail
; case 206: idiv r8 0xc001 / 0x80 -> q=0x7f r=0x81
        mov     ebp, 206
        mov     word [resume_ip], .c206
        mov     word [faulted], 0
        mov     ax, 0xc001
        mov     cl, 0x80
        idiv     cl
.c206:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x81
        jne     fail
; case 207: idiv r8 0x4000 / 0x80 -> q=0x80 r=0x0
        mov     ebp, 207
        mov     word [resume_ip], .c207
        mov     word [faulted], 0
        mov     ax, 0x4000
        mov     cl, 0x80
        idiv     cl
.c207:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 208: idiv r8 0xc000 / 0x80 -> #DE
        mov     ebp, 208
        mov     word [resume_ip], .c208
        mov     word [faulted], 0
        mov     ax, 0xc000
        mov     cl, 0x80
        idiv     cl
.c208:
        cmp     word [faulted], 1
        jne     fail
; case 209: idiv r8 0x407f / 0x80 -> q=0x80 r=0x7f
        mov     ebp, 209
        mov     word [resume_ip], .c209
        mov     word [faulted], 0
        mov     ax, 0x407f
        mov     cl, 0x80
        idiv     cl
.c209:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x7f
        jne     fail
; case 210: idiv r8 0xbf81 / 0x80 -> #DE
        mov     ebp, 210
        mov     word [resume_ip], .c210
        mov     word [faulted], 0
        mov     ax, 0xbf81
        mov     cl, 0x80
        idiv     cl
.c210:
        cmp     word [faulted], 1
        jne     fail
; case 211: idiv r8 0x7f80 / 0x80 -> #DE
        mov     ebp, 211
        mov     word [resume_ip], .c211
        mov     word [faulted], 0
        mov     ax, 0x7f80
        mov     cl, 0x80
        idiv     cl
.c211:
        cmp     word [faulted], 1
        jne     fail
; case 212: idiv r8 0x8080 / 0x80 -> #DE
        mov     ebp, 212
        mov     word [resume_ip], .c212
        mov     word [faulted], 0
        mov     ax, 0x8080
        mov     cl, 0x80
        idiv     cl
.c212:
        cmp     word [faulted], 1
        jne     fail
; case 213: idiv r8 0x7fff / 0x80 -> #DE
        mov     ebp, 213
        mov     word [resume_ip], .c213
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     cl, 0x80
        idiv     cl
.c213:
        cmp     word [faulted], 1
        jne     fail
; case 214: idiv r8 0x8001 / 0x80 -> #DE
        mov     ebp, 214
        mov     word [resume_ip], .c214
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     cl, 0x80
        idiv     cl
.c214:
        cmp     word [faulted], 1
        jne     fail
; case 215: idiv r8 0x8000 / 0x80 -> #DE
        mov     ebp, 215
        mov     word [resume_ip], .c215
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     cl, 0x80
        idiv     cl
.c215:
        cmp     word [faulted], 1
        jne     fail
; case 216: idiv r8 0x807f / 0x80 -> #DE
        mov     ebp, 216
        mov     word [resume_ip], .c216
        mov     word [faulted], 0
        mov     ax, 0x807f
        mov     cl, 0x80
        idiv     cl
.c216:
        cmp     word [faulted], 1
        jne     fail
; case 217: idiv r8 0x7f81 / 0x80 -> #DE
        mov     ebp, 217
        mov     word [resume_ip], .c217
        mov     word [faulted], 0
        mov     ax, 0x7f81
        mov     cl, 0x80
        idiv     cl
.c217:
        cmp     word [faulted], 1
        jne     fail
; case 218: idiv r8 0x81 / 0x81 -> q=0xff r=0x2
        mov     ebp, 218
        mov     word [resume_ip], .c218
        mov     word [faulted], 0
        mov     ax, 0x81
        mov     cl, 0x81
        idiv     cl
.c218:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xff
        jne     fail
        cmp     ah, 0x2
        jne     fail
; case 219: idiv r8 0xff7f / 0x81 -> q=0x1 r=0xfe
        mov     ebp, 219
        mov     word [resume_ip], .c219
        mov     word [faulted], 0
        mov     ax, 0xff7f
        mov     cl, 0x81
        idiv     cl
.c219:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x1
        jne     fail
        cmp     ah, 0xfe
        jne     fail
; case 220: idiv r8 0x101 / 0x81 -> q=0xfe r=0x3
        mov     ebp, 220
        mov     word [resume_ip], .c220
        mov     word [faulted], 0
        mov     ax, 0x101
        mov     cl, 0x81
        idiv     cl
.c220:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xfe
        jne     fail
        cmp     ah, 0x3
        jne     fail
; case 221: idiv r8 0xfeff / 0x81 -> q=0x2 r=0xfd
        mov     ebp, 221
        mov     word [resume_ip], .c221
        mov     word [faulted], 0
        mov     ax, 0xfeff
        mov     cl, 0x81
        idiv     cl
.c221:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x2
        jne     fail
        cmp     ah, 0xfd
        jne     fail
; case 222: idiv r8 0x3fff / 0x81 -> #DE
        mov     ebp, 222
        mov     word [resume_ip], .c222
        mov     word [faulted], 0
        mov     ax, 0x3fff
        mov     cl, 0x81
        idiv     cl
.c222:
        cmp     word [faulted], 1
        jne     fail
; case 223: idiv r8 0xc001 / 0x81 -> #DE
        mov     ebp, 223
        mov     word [resume_ip], .c223
        mov     word [faulted], 0
        mov     ax, 0xc001
        mov     cl, 0x81
        idiv     cl
.c223:
        cmp     word [faulted], 1
        jne     fail
; case 224: idiv r8 0x407f / 0x81 -> #DE
        mov     ebp, 224
        mov     word [resume_ip], .c224
        mov     word [faulted], 0
        mov     ax, 0x407f
        mov     cl, 0x81
        idiv     cl
.c224:
        cmp     word [faulted], 1
        jne     fail
; case 225: idiv r8 0xbf81 / 0x81 -> #DE
        mov     ebp, 225
        mov     word [resume_ip], .c225
        mov     word [faulted], 0
        mov     ax, 0xbf81
        mov     cl, 0x81
        idiv     cl
.c225:
        cmp     word [faulted], 1
        jne     fail
; case 226: idiv r8 0x4080 / 0x81 -> #DE
        mov     ebp, 226
        mov     word [resume_ip], .c226
        mov     word [faulted], 0
        mov     ax, 0x4080
        mov     cl, 0x81
        idiv     cl
.c226:
        cmp     word [faulted], 1
        jne     fail
; case 227: idiv r8 0xbf80 / 0x81 -> #DE
        mov     ebp, 227
        mov     word [resume_ip], .c227
        mov     word [faulted], 0
        mov     ax, 0xbf80
        mov     cl, 0x81
        idiv     cl
.c227:
        cmp     word [faulted], 1
        jne     fail
; case 228: idiv r8 0x4100 / 0x81 -> #DE
        mov     ebp, 228
        mov     word [resume_ip], .c228
        mov     word [faulted], 0
        mov     ax, 0x4100
        mov     cl, 0x81
        idiv     cl
.c228:
        cmp     word [faulted], 1
        jne     fail
; case 229: idiv r8 0xbf00 / 0x81 -> #DE
        mov     ebp, 229
        mov     word [resume_ip], .c229
        mov     word [faulted], 0
        mov     ax, 0xbf00
        mov     cl, 0x81
        idiv     cl
.c229:
        cmp     word [faulted], 1
        jne     fail
; case 230: idiv r8 0x807f / 0x81 -> #DE
        mov     ebp, 230
        mov     word [resume_ip], .c230
        mov     word [faulted], 0
        mov     ax, 0x807f
        mov     cl, 0x81
        idiv     cl
.c230:
        cmp     word [faulted], 1
        jne     fail
; case 231: idiv r8 0x7f81 / 0x81 -> q=0x80 r=0x1
;   The real Am486DX4 (CPUSUITE-XE10 run, div_edges FAIL data=000000E7: cases
;   0-230 matched, 231 completed without #DE) misses this overflow (true
;   quotient -257): the 386/486 non-restoring divider's 7Fh quotient ripples to
;   80h (US 5,689,721).  The remainder is the one SingleStepTests 386 captures
;   give every such case: (dividend + 80h * divisor) mod 100h.
        mov     ebp, 231
        mov     word [resume_ip], .c231
        mov     word [faulted], 0
        mov     ax, 0x7f81
        mov     cl, 0x81
        idiv     cl
.c231:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x80
        jne     fail
        cmp     ah, 0x1
        jne     fail
; case 232: idiv r8 0x80ff / 0x81 -> #DE
        mov     ebp, 232
        mov     word [resume_ip], .c232
        mov     word [faulted], 0
        mov     ax, 0x80ff
        mov     cl, 0x81
        idiv     cl
.c232:
        cmp     word [faulted], 1
        jne     fail
; case 233: idiv r8 0x7f01 / 0x81 -> #DE
        mov     ebp, 233
        mov     word [resume_ip], .c233
        mov     word [faulted], 0
        mov     ax, 0x7f01
        mov     cl, 0x81
        idiv     cl
.c233:
        cmp     word [faulted], 1
        jne     fail
; case 234: idiv r8 0x8100 / 0x81 -> #DE
        mov     ebp, 234
        mov     word [resume_ip], .c234
        mov     word [faulted], 0
        mov     ax, 0x8100
        mov     cl, 0x81
        idiv     cl
.c234:
        cmp     word [faulted], 1
        jne     fail
; case 235: idiv r8 0x7f00 / 0x81 -> #DE
        mov     ebp, 235
        mov     word [resume_ip], .c235
        mov     word [faulted], 0
        mov     ax, 0x7f00
        mov     cl, 0x81
        idiv     cl
.c235:
        cmp     word [faulted], 1
        jne     fail
; case 236: idiv r8 0x8180 / 0x81 -> #DE
        mov     ebp, 236
        mov     word [resume_ip], .c236
        mov     word [faulted], 0
        mov     ax, 0x8180
        mov     cl, 0x81
        idiv     cl
.c236:
        cmp     word [faulted], 1
        jne     fail
; case 237: idiv r8 0x7e80 / 0x81 -> #DE
        mov     ebp, 237
        mov     word [resume_ip], .c237
        mov     word [faulted], 0
        mov     ax, 0x7e80
        mov     cl, 0x81
        idiv     cl
.c237:
        cmp     word [faulted], 1
        jne     fail
; case 238: idiv r8 0xfe / 0xfe -> q=0x81 r=0x0
        mov     ebp, 238
        mov     word [resume_ip], .c238
        mov     word [faulted], 0
        mov     ax, 0xfe
        mov     cl, 0xfe
        idiv     cl
.c238:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x81
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 239: idiv r8 0xff02 / 0xfe -> q=0x7f r=0x0
        mov     ebp, 239
        mov     word [resume_ip], .c239
        mov     word [faulted], 0
        mov     ax, 0xff02
        mov     cl, 0xfe
        idiv     cl
.c239:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x7f
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 240: idiv r8 0x1fb / 0xfe -> #DE
        mov     ebp, 240
        mov     word [resume_ip], .c240
        mov     word [faulted], 0
        mov     ax, 0x1fb
        mov     cl, 0xfe
        idiv     cl
.c240:
        cmp     word [faulted], 1
        jne     fail
; case 241: idiv r8 0xfe05 / 0xfe -> #DE
        mov     ebp, 241
        mov     word [resume_ip], .c241
        mov     word [faulted], 0
        mov     ax, 0xfe05
        mov     cl, 0xfe
        idiv     cl
.c241:
        cmp     word [faulted], 1
        jne     fail
; case 242: idiv r8 0x7e02 / 0xfe -> #DE
        mov     ebp, 242
        mov     word [resume_ip], .c242
        mov     word [faulted], 0
        mov     ax, 0x7e02
        mov     cl, 0xfe
        idiv     cl
.c242:
        cmp     word [faulted], 1
        jne     fail
; case 243: idiv r8 0x81fe / 0xfe -> #DE
        mov     ebp, 243
        mov     word [resume_ip], .c243
        mov     word [faulted], 0
        mov     ax, 0x81fe
        mov     cl, 0xfe
        idiv     cl
.c243:
        cmp     word [faulted], 1
        jne     fail
; case 244: idiv r8 0x7eff / 0xfe -> #DE
        mov     ebp, 244
        mov     word [resume_ip], .c244
        mov     word [faulted], 0
        mov     ax, 0x7eff
        mov     cl, 0xfe
        idiv     cl
.c244:
        cmp     word [faulted], 1
        jne     fail
; case 245: idiv r8 0x8101 / 0xfe -> #DE
        mov     ebp, 245
        mov     word [resume_ip], .c245
        mov     word [faulted], 0
        mov     ax, 0x8101
        mov     cl, 0xfe
        idiv     cl
.c245:
        cmp     word [faulted], 1
        jne     fail
; case 246: idiv r8 0x7f00 / 0xfe -> #DE
        mov     ebp, 246
        mov     word [resume_ip], .c246
        mov     word [faulted], 0
        mov     ax, 0x7f00
        mov     cl, 0xfe
        idiv     cl
.c246:
        cmp     word [faulted], 1
        jne     fail
; case 247: idiv r8 0x8100 / 0xfe -> #DE
        mov     ebp, 247
        mov     word [resume_ip], .c247
        mov     word [faulted], 0
        mov     ax, 0x8100
        mov     cl, 0xfe
        idiv     cl
.c247:
        cmp     word [faulted], 1
        jne     fail
; case 248: idiv r8 0x7ffd / 0xfe -> #DE
        mov     ebp, 248
        mov     word [resume_ip], .c248
        mov     word [faulted], 0
        mov     ax, 0x7ffd
        mov     cl, 0xfe
        idiv     cl
.c248:
        cmp     word [faulted], 1
        jne     fail
; case 249: idiv r8 0x8003 / 0xfe -> #DE
        mov     ebp, 249
        mov     word [resume_ip], .c249
        mov     word [faulted], 0
        mov     ax, 0x8003
        mov     cl, 0xfe
        idiv     cl
.c249:
        cmp     word [faulted], 1
        jne     fail
; case 250: idiv r8 0xfd02 / 0xfe -> #DE
        mov     ebp, 250
        mov     word [resume_ip], .c250
        mov     word [faulted], 0
        mov     ax, 0xfd02
        mov     cl, 0xfe
        idiv     cl
.c250:
        cmp     word [faulted], 1
        jne     fail
; case 251: idiv r8 0x2fe / 0xfe -> #DE
        mov     ebp, 251
        mov     word [resume_ip], .c251
        mov     word [faulted], 0
        mov     ax, 0x2fe
        mov     cl, 0xfe
        idiv     cl
.c251:
        cmp     word [faulted], 1
        jne     fail
; case 252: idiv r8 0xfdff / 0xfe -> #DE
        mov     ebp, 252
        mov     word [resume_ip], .c252
        mov     word [faulted], 0
        mov     ax, 0xfdff
        mov     cl, 0xfe
        idiv     cl
.c252:
        cmp     word [faulted], 1
        jne     fail
; case 253: idiv r8 0x201 / 0xfe -> #DE
        mov     ebp, 253
        mov     word [resume_ip], .c253
        mov     word [faulted], 0
        mov     ax, 0x201
        mov     cl, 0xfe
        idiv     cl
.c253:
        cmp     word [faulted], 1
        jne     fail
; case 254: idiv r8 0xfe00 / 0xfe -> #DE
        mov     ebp, 254
        mov     word [resume_ip], .c254
        mov     word [faulted], 0
        mov     ax, 0xfe00
        mov     cl, 0xfe
        idiv     cl
.c254:
        cmp     word [faulted], 1
        jne     fail
; case 255: idiv r8 0x200 / 0xfe -> #DE
        mov     ebp, 255
        mov     word [resume_ip], .c255
        mov     word [faulted], 0
        mov     ax, 0x200
        mov     cl, 0xfe
        idiv     cl
.c255:
        cmp     word [faulted], 1
        jne     fail
; case 256: idiv r8 0xfefd / 0xfe -> #DE
        mov     ebp, 256
        mov     word [resume_ip], .c256
        mov     word [faulted], 0
        mov     ax, 0xfefd
        mov     cl, 0xfe
        idiv     cl
.c256:
        cmp     word [faulted], 1
        jne     fail
; case 257: idiv r8 0x103 / 0xfe -> #DE
        mov     ebp, 257
        mov     word [resume_ip], .c257
        mov     word [faulted], 0
        mov     ax, 0x103
        mov     cl, 0xfe
        idiv     cl
.c257:
        cmp     word [faulted], 1
        jne     fail
; case 258: idiv r8 0xff / 0xff -> #DE
        mov     ebp, 258
        mov     word [resume_ip], .c258
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     cl, 0xff
        idiv     cl
.c258:
        cmp     word [faulted], 1
        jne     fail
; case 259: idiv r8 0xff01 / 0xff -> #DE
        mov     ebp, 259
        mov     word [resume_ip], .c259
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     cl, 0xff
        idiv     cl
.c259:
        cmp     word [faulted], 1
        jne     fail
; case 260: idiv r8 0x1fd / 0xff -> #DE
        mov     ebp, 260
        mov     word [resume_ip], .c260
        mov     word [faulted], 0
        mov     ax, 0x1fd
        mov     cl, 0xff
        idiv     cl
.c260:
        cmp     word [faulted], 1
        jne     fail
; case 261: idiv r8 0xfe03 / 0xff -> #DE
        mov     ebp, 261
        mov     word [resume_ip], .c261
        mov     word [faulted], 0
        mov     ax, 0xfe03
        mov     cl, 0xff
        idiv     cl
.c261:
        cmp     word [faulted], 1
        jne     fail
; case 262: idiv r8 0x7e81 / 0xff -> #DE
        mov     ebp, 262
        mov     word [resume_ip], .c262
        mov     word [faulted], 0
        mov     ax, 0x7e81
        mov     cl, 0xff
        idiv     cl
.c262:
        cmp     word [faulted], 1
        jne     fail
; case 263: idiv r8 0x817f / 0xff -> #DE
        mov     ebp, 263
        mov     word [resume_ip], .c263
        mov     word [faulted], 0
        mov     ax, 0x817f
        mov     cl, 0xff
        idiv     cl
.c263:
        cmp     word [faulted], 1
        jne     fail
; case 264: idiv r8 0x7f7f / 0xff -> #DE
        mov     ebp, 264
        mov     word [resume_ip], .c264
        mov     word [faulted], 0
        mov     ax, 0x7f7f
        mov     cl, 0xff
        idiv     cl
.c264:
        cmp     word [faulted], 1
        jne     fail
; case 265: idiv r8 0x8081 / 0xff -> #DE
        mov     ebp, 265
        mov     word [resume_ip], .c265
        mov     word [faulted], 0
        mov     ax, 0x8081
        mov     cl, 0xff
        idiv     cl
.c265:
        cmp     word [faulted], 1
        jne     fail
; case 266: idiv r8 0x7f80 / 0xff -> #DE
        mov     ebp, 266
        mov     word [resume_ip], .c266
        mov     word [faulted], 0
        mov     ax, 0x7f80
        mov     cl, 0xff
        idiv     cl
.c266:
        cmp     word [faulted], 1
        jne     fail
; case 267: idiv r8 0x8080 / 0xff -> #DE
        mov     ebp, 267
        mov     word [resume_ip], .c267
        mov     word [faulted], 0
        mov     ax, 0x8080
        mov     cl, 0xff
        idiv     cl
.c267:
        cmp     word [faulted], 1
        jne     fail
; case 268: idiv r8 0x807e / 0xff -> #DE
        mov     ebp, 268
        mov     word [resume_ip], .c268
        mov     word [faulted], 0
        mov     ax, 0x807e
        mov     cl, 0xff
        idiv     cl
.c268:
        cmp     word [faulted], 1
        jne     fail
; case 269: idiv r8 0x7f82 / 0xff -> #DE
        mov     ebp, 269
        mov     word [resume_ip], .c269
        mov     word [faulted], 0
        mov     ax, 0x7f82
        mov     cl, 0xff
        idiv     cl
.c269:
        cmp     word [faulted], 1
        jne     fail
; case 270: idiv r8 0xfe01 / 0xff -> #DE
        mov     ebp, 270
        mov     word [resume_ip], .c270
        mov     word [faulted], 0
        mov     ax, 0xfe01
        mov     cl, 0xff
        idiv     cl
.c270:
        cmp     word [faulted], 1
        jne     fail
; case 271: idiv r8 0x1ff / 0xff -> #DE
        mov     ebp, 271
        mov     word [resume_ip], .c271
        mov     word [faulted], 0
        mov     ax, 0x1ff
        mov     cl, 0xff
        idiv     cl
.c271:
        cmp     word [faulted], 1
        jne     fail
; case 272: idiv r8 0xfeff / 0xff -> #DE
        mov     ebp, 272
        mov     word [resume_ip], .c272
        mov     word [faulted], 0
        mov     ax, 0xfeff
        mov     cl, 0xff
        idiv     cl
.c272:
        cmp     word [faulted], 1
        jne     fail
; case 273: idiv r8 0x101 / 0xff -> #DE
        mov     ebp, 273
        mov     word [resume_ip], .c273
        mov     word [faulted], 0
        mov     ax, 0x101
        mov     cl, 0xff
        idiv     cl
.c273:
        cmp     word [faulted], 1
        jne     fail
; case 274: idiv r8 0xff00 / 0xff -> #DE
        mov     ebp, 274
        mov     word [resume_ip], .c274
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     cl, 0xff
        idiv     cl
.c274:
        cmp     word [faulted], 1
        jne     fail
; case 275: idiv r8 0x100 / 0xff -> #DE
        mov     ebp, 275
        mov     word [resume_ip], .c275
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     cl, 0xff
        idiv     cl
.c275:
        cmp     word [faulted], 1
        jne     fail
; case 276: idiv r8 0xfffe / 0xff -> q=0x2 r=0x0
        mov     ebp, 276
        mov     word [resume_ip], .c276
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     cl, 0xff
        idiv     cl
.c276:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0x2
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 277: idiv r8 0x2 / 0xff -> q=0xfe r=0x0
        mov     ebp, 277
        mov     word [resume_ip], .c277
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     cl, 0xff
        idiv     cl
.c277:
        cmp     word [faulted], 0
        jne     fail
        cmp     al, 0xfe
        jne     fail
        cmp     ah, 0x0
        jne     fail
; case 278: div r16 0x1 / 0x0 -> #DE
        mov     ebp, 278
        mov     word [resume_ip], .c278
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x0
        mov     cx, 0x0
        div     cx
.c278:
        cmp     word [faulted], 1
        jne     fail
; case 279: div r16 0xffffffff / 0x0 -> #DE
        mov     ebp, 279
        mov     word [resume_ip], .c279
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xffff
        mov     cx, 0x0
        div     cx
.c279:
        cmp     word [faulted], 1
        jne     fail
; case 280: div r16 0x7fff / 0x0 -> #DE
        mov     ebp, 280
        mov     word [resume_ip], .c280
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x0
        mov     cx, 0x0
        div     cx
.c280:
        cmp     word [faulted], 1
        jne     fail
; case 281: div r16 0xffff8001 / 0x0 -> #DE
        mov     ebp, 281
        mov     word [resume_ip], .c281
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xffff
        mov     cx, 0x0
        div     cx
.c281:
        cmp     word [faulted], 1
        jne     fail
; case 282: div r16 0x8000 / 0x0 -> #DE
        mov     ebp, 282
        mov     word [resume_ip], .c282
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x0
        mov     cx, 0x0
        div     cx
.c282:
        cmp     word [faulted], 1
        jne     fail
; case 283: div r16 0xffff8000 / 0x0 -> #DE
        mov     ebp, 283
        mov     word [resume_ip], .c283
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xffff
        mov     cx, 0x0
        div     cx
.c283:
        cmp     word [faulted], 1
        jne     fail
; case 284: div r16 0xffff / 0x0 -> #DE
        mov     ebp, 284
        mov     word [resume_ip], .c284
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0x0
        div     cx
.c284:
        cmp     word [faulted], 1
        jne     fail
; case 285: div r16 0xffff0001 / 0x0 -> #DE
        mov     ebp, 285
        mov     word [resume_ip], .c285
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0x0
        div     cx
.c285:
        cmp     word [faulted], 1
        jne     fail
; case 286: div r16 0x10000 / 0x0 -> #DE
        mov     ebp, 286
        mov     word [resume_ip], .c286
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x1
        mov     cx, 0x0
        div     cx
.c286:
        cmp     word [faulted], 1
        jne     fail
; case 287: div r16 0xffff0000 / 0x0 -> #DE
        mov     ebp, 287
        mov     word [resume_ip], .c287
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xffff
        mov     cx, 0x0
        div     cx
.c287:
        cmp     word [faulted], 1
        jne     fail
; case 288: div r16 0x1 / 0x1 -> q=0x1 r=0x0
        mov     ebp, 288
        mov     word [resume_ip], .c288
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x0
        mov     cx, 0x1
        div     cx
.c288:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 289: div r16 0xffffffff / 0x1 -> #DE
        mov     ebp, 289
        mov     word [resume_ip], .c289
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xffff
        mov     cx, 0x1
        div     cx
.c289:
        cmp     word [faulted], 1
        jne     fail
; case 290: div r16 0x7fff / 0x1 -> q=0x7fff r=0x0
        mov     ebp, 290
        mov     word [resume_ip], .c290
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x0
        mov     cx, 0x1
        div     cx
.c290:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 291: div r16 0xffff8001 / 0x1 -> #DE
        mov     ebp, 291
        mov     word [resume_ip], .c291
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xffff
        mov     cx, 0x1
        div     cx
.c291:
        cmp     word [faulted], 1
        jne     fail
; case 292: div r16 0x8000 / 0x1 -> q=0x8000 r=0x0
        mov     ebp, 292
        mov     word [resume_ip], .c292
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x0
        mov     cx, 0x1
        div     cx
.c292:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 293: div r16 0xffff8000 / 0x1 -> #DE
        mov     ebp, 293
        mov     word [resume_ip], .c293
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xffff
        mov     cx, 0x1
        div     cx
.c293:
        cmp     word [faulted], 1
        jne     fail
; case 294: div r16 0xffff / 0x1 -> q=0xffff r=0x0
        mov     ebp, 294
        mov     word [resume_ip], .c294
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0x1
        div     cx
.c294:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 295: div r16 0xffff0001 / 0x1 -> #DE
        mov     ebp, 295
        mov     word [resume_ip], .c295
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0x1
        div     cx
.c295:
        cmp     word [faulted], 1
        jne     fail
; case 296: div r16 0x10000 / 0x1 -> #DE
        mov     ebp, 296
        mov     word [resume_ip], .c296
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x1
        mov     cx, 0x1
        div     cx
.c296:
        cmp     word [faulted], 1
        jne     fail
; case 297: div r16 0xffff0000 / 0x1 -> #DE
        mov     ebp, 297
        mov     word [resume_ip], .c297
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xffff
        mov     cx, 0x1
        div     cx
.c297:
        cmp     word [faulted], 1
        jne     fail
; case 298: div r16 0x2 / 0x2 -> q=0x1 r=0x0
        mov     ebp, 298
        mov     word [resume_ip], .c298
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0x0
        mov     cx, 0x2
        div     cx
.c298:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 299: div r16 0xfffffffe / 0x2 -> #DE
        mov     ebp, 299
        mov     word [resume_ip], .c299
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0xffff
        mov     cx, 0x2
        div     cx
.c299:
        cmp     word [faulted], 1
        jne     fail
; case 300: div r16 0x3 / 0x2 -> q=0x1 r=0x1
        mov     ebp, 300
        mov     word [resume_ip], .c300
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0x0
        mov     cx, 0x2
        div     cx
.c300:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 301: div r16 0xfffffffd / 0x2 -> #DE
        mov     ebp, 301
        mov     word [resume_ip], .c301
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0xffff
        mov     cx, 0x2
        div     cx
.c301:
        cmp     word [faulted], 1
        jne     fail
; case 302: div r16 0xfffe / 0x2 -> q=0x7fff r=0x0
        mov     ebp, 302
        mov     word [resume_ip], .c302
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x0
        mov     cx, 0x2
        div     cx
.c302:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 303: div r16 0xffff0002 / 0x2 -> #DE
        mov     ebp, 303
        mov     word [resume_ip], .c303
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xffff
        mov     cx, 0x2
        div     cx
.c303:
        cmp     word [faulted], 1
        jne     fail
; case 304: div r16 0xffff / 0x2 -> q=0x7fff r=0x1
        mov     ebp, 304
        mov     word [resume_ip], .c304
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0x2
        div     cx
.c304:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 305: div r16 0xffff0001 / 0x2 -> #DE
        mov     ebp, 305
        mov     word [resume_ip], .c305
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0x2
        div     cx
.c305:
        cmp     word [faulted], 1
        jne     fail
; case 306: div r16 0x10000 / 0x2 -> q=0x8000 r=0x0
        mov     ebp, 306
        mov     word [resume_ip], .c306
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x1
        mov     cx, 0x2
        div     cx
.c306:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 307: div r16 0xffff0000 / 0x2 -> #DE
        mov     ebp, 307
        mov     word [resume_ip], .c307
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xffff
        mov     cx, 0x2
        div     cx
.c307:
        cmp     word [faulted], 1
        jne     fail
; case 308: div r16 0x10001 / 0x2 -> q=0x8000 r=0x1
        mov     ebp, 308
        mov     word [resume_ip], .c308
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x1
        mov     cx, 0x2
        div     cx
.c308:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 309: div r16 0xfffeffff / 0x2 -> #DE
        mov     ebp, 309
        mov     word [resume_ip], .c309
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffe
        mov     cx, 0x2
        div     cx
.c309:
        cmp     word [faulted], 1
        jne     fail
; case 310: div r16 0x1fffe / 0x2 -> q=0xffff r=0x0
        mov     ebp, 310
        mov     word [resume_ip], .c310
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x1
        mov     cx, 0x2
        div     cx
.c310:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 311: div r16 0xfffe0002 / 0x2 -> #DE
        mov     ebp, 311
        mov     word [resume_ip], .c311
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xfffe
        mov     cx, 0x2
        div     cx
.c311:
        cmp     word [faulted], 1
        jne     fail
; case 312: div r16 0x1ffff / 0x2 -> q=0xffff r=0x1
        mov     ebp, 312
        mov     word [resume_ip], .c312
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x1
        mov     cx, 0x2
        div     cx
.c312:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 313: div r16 0xfffe0001 / 0x2 -> #DE
        mov     ebp, 313
        mov     word [resume_ip], .c313
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xfffe
        mov     cx, 0x2
        div     cx
.c313:
        cmp     word [faulted], 1
        jne     fail
; case 314: div r16 0x20000 / 0x2 -> #DE
        mov     ebp, 314
        mov     word [resume_ip], .c314
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x2
        mov     cx, 0x2
        div     cx
.c314:
        cmp     word [faulted], 1
        jne     fail
; case 315: div r16 0xfffe0000 / 0x2 -> #DE
        mov     ebp, 315
        mov     word [resume_ip], .c315
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xfffe
        mov     cx, 0x2
        div     cx
.c315:
        cmp     word [faulted], 1
        jne     fail
; case 316: div r16 0x20001 / 0x2 -> #DE
        mov     ebp, 316
        mov     word [resume_ip], .c316
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x2
        mov     cx, 0x2
        div     cx
.c316:
        cmp     word [faulted], 1
        jne     fail
; case 317: div r16 0xfffdffff / 0x2 -> #DE
        mov     ebp, 317
        mov     word [resume_ip], .c317
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffd
        mov     cx, 0x2
        div     cx
.c317:
        cmp     word [faulted], 1
        jne     fail
; case 318: div r16 0x3 / 0x3 -> q=0x1 r=0x0
        mov     ebp, 318
        mov     word [resume_ip], .c318
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0x0
        mov     cx, 0x3
        div     cx
.c318:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 319: div r16 0xfffffffd / 0x3 -> #DE
        mov     ebp, 319
        mov     word [resume_ip], .c319
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0xffff
        mov     cx, 0x3
        div     cx
.c319:
        cmp     word [faulted], 1
        jne     fail
; case 320: div r16 0x5 / 0x3 -> q=0x1 r=0x2
        mov     ebp, 320
        mov     word [resume_ip], .c320
        mov     word [faulted], 0
        mov     ax, 0x5
        mov     dx, 0x0
        mov     cx, 0x3
        div     cx
.c320:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 321: div r16 0xfffffffb / 0x3 -> #DE
        mov     ebp, 321
        mov     word [resume_ip], .c321
        mov     word [faulted], 0
        mov     ax, 0xfffb
        mov     dx, 0xffff
        mov     cx, 0x3
        div     cx
.c321:
        cmp     word [faulted], 1
        jne     fail
; case 322: div r16 0x17ffd / 0x3 -> q=0x7fff r=0x0
        mov     ebp, 322
        mov     word [resume_ip], .c322
        mov     word [faulted], 0
        mov     ax, 0x7ffd
        mov     dx, 0x1
        mov     cx, 0x3
        div     cx
.c322:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 323: div r16 0xfffe8003 / 0x3 -> #DE
        mov     ebp, 323
        mov     word [resume_ip], .c323
        mov     word [faulted], 0
        mov     ax, 0x8003
        mov     dx, 0xfffe
        mov     cx, 0x3
        div     cx
.c323:
        cmp     word [faulted], 1
        jne     fail
; case 324: div r16 0x17fff / 0x3 -> q=0x7fff r=0x2
        mov     ebp, 324
        mov     word [resume_ip], .c324
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x1
        mov     cx, 0x3
        div     cx
.c324:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 325: div r16 0xfffe8001 / 0x3 -> #DE
        mov     ebp, 325
        mov     word [resume_ip], .c325
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xfffe
        mov     cx, 0x3
        div     cx
.c325:
        cmp     word [faulted], 1
        jne     fail
; case 326: div r16 0x18000 / 0x3 -> q=0x8000 r=0x0
        mov     ebp, 326
        mov     word [resume_ip], .c326
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x1
        mov     cx, 0x3
        div     cx
.c326:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 327: div r16 0xfffe8000 / 0x3 -> #DE
        mov     ebp, 327
        mov     word [resume_ip], .c327
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xfffe
        mov     cx, 0x3
        div     cx
.c327:
        cmp     word [faulted], 1
        jne     fail
; case 328: div r16 0x18002 / 0x3 -> q=0x8000 r=0x2
        mov     ebp, 328
        mov     word [resume_ip], .c328
        mov     word [faulted], 0
        mov     ax, 0x8002
        mov     dx, 0x1
        mov     cx, 0x3
        div     cx
.c328:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 329: div r16 0xfffe7ffe / 0x3 -> #DE
        mov     ebp, 329
        mov     word [resume_ip], .c329
        mov     word [faulted], 0
        mov     ax, 0x7ffe
        mov     dx, 0xfffe
        mov     cx, 0x3
        div     cx
.c329:
        cmp     word [faulted], 1
        jne     fail
; case 330: div r16 0x2fffd / 0x3 -> q=0xffff r=0x0
        mov     ebp, 330
        mov     word [resume_ip], .c330
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0x2
        mov     cx, 0x3
        div     cx
.c330:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 331: div r16 0xfffd0003 / 0x3 -> #DE
        mov     ebp, 331
        mov     word [resume_ip], .c331
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0xfffd
        mov     cx, 0x3
        div     cx
.c331:
        cmp     word [faulted], 1
        jne     fail
; case 332: div r16 0x2ffff / 0x3 -> q=0xffff r=0x2
        mov     ebp, 332
        mov     word [resume_ip], .c332
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x2
        mov     cx, 0x3
        div     cx
.c332:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 333: div r16 0xfffd0001 / 0x3 -> #DE
        mov     ebp, 333
        mov     word [resume_ip], .c333
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xfffd
        mov     cx, 0x3
        div     cx
.c333:
        cmp     word [faulted], 1
        jne     fail
; case 334: div r16 0x30000 / 0x3 -> #DE
        mov     ebp, 334
        mov     word [resume_ip], .c334
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x3
        mov     cx, 0x3
        div     cx
.c334:
        cmp     word [faulted], 1
        jne     fail
; case 335: div r16 0xfffd0000 / 0x3 -> #DE
        mov     ebp, 335
        mov     word [resume_ip], .c335
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xfffd
        mov     cx, 0x3
        div     cx
.c335:
        cmp     word [faulted], 1
        jne     fail
; case 336: div r16 0x30002 / 0x3 -> #DE
        mov     ebp, 336
        mov     word [resume_ip], .c336
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0x3
        mov     cx, 0x3
        div     cx
.c336:
        cmp     word [faulted], 1
        jne     fail
; case 337: div r16 0xfffcfffe / 0x3 -> #DE
        mov     ebp, 337
        mov     word [resume_ip], .c337
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0xfffc
        mov     cx, 0x3
        div     cx
.c337:
        cmp     word [faulted], 1
        jne     fail
; case 338: div r16 0x7fff / 0x7fff -> q=0x1 r=0x0
        mov     ebp, 338
        mov     word [resume_ip], .c338
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x0
        mov     cx, 0x7fff
        div     cx
.c338:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 339: div r16 0xffff8001 / 0x7fff -> #DE
        mov     ebp, 339
        mov     word [resume_ip], .c339
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xffff
        mov     cx, 0x7fff
        div     cx
.c339:
        cmp     word [faulted], 1
        jne     fail
; case 340: div r16 0xfffd / 0x7fff -> q=0x1 r=0x7ffe
        mov     ebp, 340
        mov     word [resume_ip], .c340
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0x0
        mov     cx, 0x7fff
        div     cx
.c340:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x7ffe
        jne     fail
; case 341: div r16 0xffff0003 / 0x7fff -> #DE
        mov     ebp, 341
        mov     word [resume_ip], .c341
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0xffff
        mov     cx, 0x7fff
        div     cx
.c341:
        cmp     word [faulted], 1
        jne     fail
; case 342: div r16 0x3fff0001 / 0x7fff -> q=0x7fff r=0x0
        mov     ebp, 342
        mov     word [resume_ip], .c342
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x3fff
        mov     cx, 0x7fff
        div     cx
.c342:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 343: div r16 0xc000ffff / 0x7fff -> #DE
        mov     ebp, 343
        mov     word [resume_ip], .c343
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xc000
        mov     cx, 0x7fff
        div     cx
.c343:
        cmp     word [faulted], 1
        jne     fail
; case 344: div r16 0x3fff7fff / 0x7fff -> q=0x7fff r=0x7ffe
        mov     ebp, 344
        mov     word [resume_ip], .c344
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x3fff
        mov     cx, 0x7fff
        div     cx
.c344:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x7ffe
        jne     fail
; case 345: div r16 0xc0008001 / 0x7fff -> #DE
        mov     ebp, 345
        mov     word [resume_ip], .c345
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xc000
        mov     cx, 0x7fff
        div     cx
.c345:
        cmp     word [faulted], 1
        jne     fail
; case 346: div r16 0x3fff8000 / 0x7fff -> q=0x8000 r=0x0
        mov     ebp, 346
        mov     word [resume_ip], .c346
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x3fff
        mov     cx, 0x7fff
        div     cx
.c346:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 347: div r16 0xc0008000 / 0x7fff -> #DE
        mov     ebp, 347
        mov     word [resume_ip], .c347
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xc000
        mov     cx, 0x7fff
        div     cx
.c347:
        cmp     word [faulted], 1
        jne     fail
; case 348: div r16 0x3ffffffe / 0x7fff -> q=0x8000 r=0x7ffe
        mov     ebp, 348
        mov     word [resume_ip], .c348
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x3fff
        mov     cx, 0x7fff
        div     cx
.c348:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x7ffe
        jne     fail
; case 349: div r16 0xc0000002 / 0x7fff -> #DE
        mov     ebp, 349
        mov     word [resume_ip], .c349
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xc000
        mov     cx, 0x7fff
        div     cx
.c349:
        cmp     word [faulted], 1
        jne     fail
; case 350: div r16 0x7ffe8001 / 0x7fff -> q=0xffff r=0x0
        mov     ebp, 350
        mov     word [resume_ip], .c350
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x7ffe
        mov     cx, 0x7fff
        div     cx
.c350:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 351: div r16 0x80017fff / 0x7fff -> #DE
        mov     ebp, 351
        mov     word [resume_ip], .c351
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x8001
        mov     cx, 0x7fff
        div     cx
.c351:
        cmp     word [faulted], 1
        jne     fail
; case 352: div r16 0x7ffeffff / 0x7fff -> q=0xffff r=0x7ffe
        mov     ebp, 352
        mov     word [resume_ip], .c352
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x7ffe
        mov     cx, 0x7fff
        div     cx
.c352:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x7ffe
        jne     fail
; case 353: div r16 0x80010001 / 0x7fff -> #DE
        mov     ebp, 353
        mov     word [resume_ip], .c353
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x8001
        mov     cx, 0x7fff
        div     cx
.c353:
        cmp     word [faulted], 1
        jne     fail
; case 354: div r16 0x7fff0000 / 0x7fff -> #DE
        mov     ebp, 354
        mov     word [resume_ip], .c354
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x7fff
        mov     cx, 0x7fff
        div     cx
.c354:
        cmp     word [faulted], 1
        jne     fail
; case 355: div r16 0x80010000 / 0x7fff -> #DE
        mov     ebp, 355
        mov     word [resume_ip], .c355
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x8001
        mov     cx, 0x7fff
        div     cx
.c355:
        cmp     word [faulted], 1
        jne     fail
; case 356: div r16 0x7fff7ffe / 0x7fff -> #DE
        mov     ebp, 356
        mov     word [resume_ip], .c356
        mov     word [faulted], 0
        mov     ax, 0x7ffe
        mov     dx, 0x7fff
        mov     cx, 0x7fff
        div     cx
.c356:
        cmp     word [faulted], 1
        jne     fail
; case 357: div r16 0x80008002 / 0x7fff -> #DE
        mov     ebp, 357
        mov     word [resume_ip], .c357
        mov     word [faulted], 0
        mov     ax, 0x8002
        mov     dx, 0x8000
        mov     cx, 0x7fff
        div     cx
.c357:
        cmp     word [faulted], 1
        jne     fail
; case 358: div r16 0x8000 / 0x8000 -> q=0x1 r=0x0
        mov     ebp, 358
        mov     word [resume_ip], .c358
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x0
        mov     cx, 0x8000
        div     cx
.c358:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 359: div r16 0xffff8000 / 0x8000 -> #DE
        mov     ebp, 359
        mov     word [resume_ip], .c359
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xffff
        mov     cx, 0x8000
        div     cx
.c359:
        cmp     word [faulted], 1
        jne     fail
; case 360: div r16 0xffff / 0x8000 -> q=0x1 r=0x7fff
        mov     ebp, 360
        mov     word [resume_ip], .c360
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0x8000
        div     cx
.c360:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x7fff
        jne     fail
; case 361: div r16 0xffff0001 / 0x8000 -> #DE
        mov     ebp, 361
        mov     word [resume_ip], .c361
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0x8000
        div     cx
.c361:
        cmp     word [faulted], 1
        jne     fail
; case 362: div r16 0x3fff8000 / 0x8000 -> q=0x7fff r=0x0
        mov     ebp, 362
        mov     word [resume_ip], .c362
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x3fff
        mov     cx, 0x8000
        div     cx
.c362:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 363: div r16 0xc0008000 / 0x8000 -> #DE
        mov     ebp, 363
        mov     word [resume_ip], .c363
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xc000
        mov     cx, 0x8000
        div     cx
.c363:
        cmp     word [faulted], 1
        jne     fail
; case 364: div r16 0x3fffffff / 0x8000 -> q=0x7fff r=0x7fff
        mov     ebp, 364
        mov     word [resume_ip], .c364
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x3fff
        mov     cx, 0x8000
        div     cx
.c364:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x7fff
        jne     fail
; case 365: div r16 0xc0000001 / 0x8000 -> #DE
        mov     ebp, 365
        mov     word [resume_ip], .c365
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xc000
        mov     cx, 0x8000
        div     cx
.c365:
        cmp     word [faulted], 1
        jne     fail
; case 366: div r16 0x40000000 / 0x8000 -> q=0x8000 r=0x0
        mov     ebp, 366
        mov     word [resume_ip], .c366
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x4000
        mov     cx, 0x8000
        div     cx
.c366:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 367: div r16 0xc0000000 / 0x8000 -> #DE
        mov     ebp, 367
        mov     word [resume_ip], .c367
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xc000
        mov     cx, 0x8000
        div     cx
.c367:
        cmp     word [faulted], 1
        jne     fail
; case 368: div r16 0x40007fff / 0x8000 -> q=0x8000 r=0x7fff
        mov     ebp, 368
        mov     word [resume_ip], .c368
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x4000
        mov     cx, 0x8000
        div     cx
.c368:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x7fff
        jne     fail
; case 369: div r16 0xbfff8001 / 0x8000 -> #DE
        mov     ebp, 369
        mov     word [resume_ip], .c369
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xbfff
        mov     cx, 0x8000
        div     cx
.c369:
        cmp     word [faulted], 1
        jne     fail
; case 370: div r16 0x7fff8000 / 0x8000 -> q=0xffff r=0x0
        mov     ebp, 370
        mov     word [resume_ip], .c370
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x7fff
        mov     cx, 0x8000
        div     cx
.c370:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 371: div r16 0x80008000 / 0x8000 -> #DE
        mov     ebp, 371
        mov     word [resume_ip], .c371
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x8000
        mov     cx, 0x8000
        div     cx
.c371:
        cmp     word [faulted], 1
        jne     fail
; case 372: div r16 0x7fffffff / 0x8000 -> q=0xffff r=0x7fff
        mov     ebp, 372
        mov     word [resume_ip], .c372
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x7fff
        mov     cx, 0x8000
        div     cx
.c372:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x7fff
        jne     fail
; case 373: div r16 0x80000001 / 0x8000 -> #DE
        mov     ebp, 373
        mov     word [resume_ip], .c373
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x8000
        mov     cx, 0x8000
        div     cx
.c373:
        cmp     word [faulted], 1
        jne     fail
; case 374: div r16 0x80000000 / 0x8000 -> #DE
        mov     ebp, 374
        mov     word [resume_ip], .c374
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x8000
        mov     cx, 0x8000
        div     cx
.c374:
        cmp     word [faulted], 1
        jne     fail
; case 375: div r16 0x80007fff / 0x8000 -> #DE
        mov     ebp, 375
        mov     word [resume_ip], .c375
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x8000
        mov     cx, 0x8000
        div     cx
.c375:
        cmp     word [faulted], 1
        jne     fail
; case 376: div r16 0x7fff8001 / 0x8000 -> q=0xffff r=0x1
        mov     ebp, 376
        mov     word [resume_ip], .c376
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x7fff
        mov     cx, 0x8000
        div     cx
.c376:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 377: div r16 0x8001 / 0x8001 -> q=0x1 r=0x0
        mov     ebp, 377
        mov     word [resume_ip], .c377
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x0
        mov     cx, 0x8001
        div     cx
.c377:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 378: div r16 0xffff7fff / 0x8001 -> #DE
        mov     ebp, 378
        mov     word [resume_ip], .c378
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0xffff
        mov     cx, 0x8001
        div     cx
.c378:
        cmp     word [faulted], 1
        jne     fail
; case 379: div r16 0x10001 / 0x8001 -> q=0x1 r=0x8000
        mov     ebp, 379
        mov     word [resume_ip], .c379
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x1
        mov     cx, 0x8001
        div     cx
.c379:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x8000
        jne     fail
; case 380: div r16 0xfffeffff / 0x8001 -> #DE
        mov     ebp, 380
        mov     word [resume_ip], .c380
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffe
        mov     cx, 0x8001
        div     cx
.c380:
        cmp     word [faulted], 1
        jne     fail
; case 381: div r16 0x3fffffff / 0x8001 -> q=0x7fff r=0x0
        mov     ebp, 381
        mov     word [resume_ip], .c381
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x3fff
        mov     cx, 0x8001
        div     cx
.c381:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 382: div r16 0xc0000001 / 0x8001 -> #DE
        mov     ebp, 382
        mov     word [resume_ip], .c382
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xc000
        mov     cx, 0x8001
        div     cx
.c382:
        cmp     word [faulted], 1
        jne     fail
; case 383: div r16 0x40007fff / 0x8001 -> q=0x7fff r=0x8000
        mov     ebp, 383
        mov     word [resume_ip], .c383
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x4000
        mov     cx, 0x8001
        div     cx
.c383:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x8000
        jne     fail
; case 384: div r16 0xbfff8001 / 0x8001 -> #DE
        mov     ebp, 384
        mov     word [resume_ip], .c384
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xbfff
        mov     cx, 0x8001
        div     cx
.c384:
        cmp     word [faulted], 1
        jne     fail
; case 385: div r16 0x40008000 / 0x8001 -> q=0x8000 r=0x0
        mov     ebp, 385
        mov     word [resume_ip], .c385
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x4000
        mov     cx, 0x8001
        div     cx
.c385:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 386: div r16 0xbfff8000 / 0x8001 -> #DE
        mov     ebp, 386
        mov     word [resume_ip], .c386
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xbfff
        mov     cx, 0x8001
        div     cx
.c386:
        cmp     word [faulted], 1
        jne     fail
; case 387: div r16 0x40010000 / 0x8001 -> q=0x8000 r=0x8000
        mov     ebp, 387
        mov     word [resume_ip], .c387
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x4001
        mov     cx, 0x8001
        div     cx
.c387:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x8000
        jne     fail
; case 388: div r16 0xbfff0000 / 0x8001 -> #DE
        mov     ebp, 388
        mov     word [resume_ip], .c388
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xbfff
        mov     cx, 0x8001
        div     cx
.c388:
        cmp     word [faulted], 1
        jne     fail
; case 389: div r16 0x80007fff / 0x8001 -> q=0xffff r=0x0
        mov     ebp, 389
        mov     word [resume_ip], .c389
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x8000
        mov     cx, 0x8001
        div     cx
.c389:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 390: div r16 0x7fff8001 / 0x8001 -> q=0xfffd r=0x4
        mov     ebp, 390
        mov     word [resume_ip], .c390
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x7fff
        mov     cx, 0x8001
        div     cx
.c390:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xfffd
        jne     fail
        cmp     dx, 0x4
        jne     fail
; case 391: div r16 0x8000ffff / 0x8001 -> q=0xffff r=0x8000
        mov     ebp, 391
        mov     word [resume_ip], .c391
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x8000
        mov     cx, 0x8001
        div     cx
.c391:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x8000
        jne     fail
; case 392: div r16 0x7fff0001 / 0x8001 -> q=0xfffc r=0x5
        mov     ebp, 392
        mov     word [resume_ip], .c392
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x7fff
        mov     cx, 0x8001
        div     cx
.c392:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xfffc
        jne     fail
        cmp     dx, 0x5
        jne     fail
; case 393: div r16 0x80010000 / 0x8001 -> #DE
        mov     ebp, 393
        mov     word [resume_ip], .c393
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x8001
        mov     cx, 0x8001
        div     cx
.c393:
        cmp     word [faulted], 1
        jne     fail
; case 394: div r16 0x7fff0000 / 0x8001 -> q=0xfffc r=0x4
        mov     ebp, 394
        mov     word [resume_ip], .c394
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x7fff
        mov     cx, 0x8001
        div     cx
.c394:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xfffc
        jne     fail
        cmp     dx, 0x4
        jne     fail
; case 395: div r16 0x80018000 / 0x8001 -> #DE
        mov     ebp, 395
        mov     word [resume_ip], .c395
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x8001
        mov     cx, 0x8001
        div     cx
.c395:
        cmp     word [faulted], 1
        jne     fail
; case 396: div r16 0x7ffe8000 / 0x8001 -> q=0xfffb r=0x5
        mov     ebp, 396
        mov     word [resume_ip], .c396
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x7ffe
        mov     cx, 0x8001
        div     cx
.c396:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xfffb
        jne     fail
        cmp     dx, 0x5
        jne     fail
; case 397: div r16 0xfffe / 0xfffe -> q=0x1 r=0x0
        mov     ebp, 397
        mov     word [resume_ip], .c397
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x0
        mov     cx, 0xfffe
        div     cx
.c397:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 398: div r16 0xffff0002 / 0xfffe -> #DE
        mov     ebp, 398
        mov     word [resume_ip], .c398
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xffff
        mov     cx, 0xfffe
        div     cx
.c398:
        cmp     word [faulted], 1
        jne     fail
; case 399: div r16 0x1fffb / 0xfffe -> q=0x1 r=0xfffd
        mov     ebp, 399
        mov     word [resume_ip], .c399
        mov     word [faulted], 0
        mov     ax, 0xfffb
        mov     dx, 0x1
        mov     cx, 0xfffe
        div     cx
.c399:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0xfffd
        jne     fail
; case 400: div r16 0xfffe0005 / 0xfffe -> #DE
        mov     ebp, 400
        mov     word [resume_ip], .c400
        mov     word [faulted], 0
        mov     ax, 0x5
        mov     dx, 0xfffe
        mov     cx, 0xfffe
        div     cx
.c400:
        cmp     word [faulted], 1
        jne     fail
; case 401: div r16 0x7ffe0002 / 0xfffe -> q=0x7fff r=0x0
        mov     ebp, 401
        mov     word [resume_ip], .c401
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0x7ffe
        mov     cx, 0xfffe
        div     cx
.c401:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 402: div r16 0x8001fffe / 0xfffe -> q=0x8003 r=0x4
        mov     ebp, 402
        mov     word [resume_ip], .c402
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x8001
        mov     cx, 0xfffe
        div     cx
.c402:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8003
        jne     fail
        cmp     dx, 0x4
        jne     fail
; case 403: div r16 0x7ffeffff / 0xfffe -> q=0x7fff r=0xfffd
        mov     ebp, 403
        mov     word [resume_ip], .c403
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x7ffe
        mov     cx, 0xfffe
        div     cx
.c403:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0xfffd
        jne     fail
; case 404: div r16 0x80010001 / 0xfffe -> q=0x8002 r=0x5
        mov     ebp, 404
        mov     word [resume_ip], .c404
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x8001
        mov     cx, 0xfffe
        div     cx
.c404:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8002
        jne     fail
        cmp     dx, 0x5
        jne     fail
; case 405: div r16 0x7fff0000 / 0xfffe -> q=0x8000 r=0x0
        mov     ebp, 405
        mov     word [resume_ip], .c405
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x7fff
        mov     cx, 0xfffe
        div     cx
.c405:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 406: div r16 0x80010000 / 0xfffe -> q=0x8002 r=0x4
        mov     ebp, 406
        mov     word [resume_ip], .c406
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x8001
        mov     cx, 0xfffe
        div     cx
.c406:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8002
        jne     fail
        cmp     dx, 0x4
        jne     fail
; case 407: div r16 0x7ffffffd / 0xfffe -> q=0x8000 r=0xfffd
        mov     ebp, 407
        mov     word [resume_ip], .c407
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0x7fff
        mov     cx, 0xfffe
        div     cx
.c407:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0xfffd
        jne     fail
; case 408: div r16 0x80000003 / 0xfffe -> q=0x8001 r=0x5
        mov     ebp, 408
        mov     word [resume_ip], .c408
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0x8000
        mov     cx, 0xfffe
        div     cx
.c408:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x5
        jne     fail
; case 409: div r16 0xfffd0002 / 0xfffe -> q=0xffff r=0x0
        mov     ebp, 409
        mov     word [resume_ip], .c409
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xfffd
        mov     cx, 0xfffe
        div     cx
.c409:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 410: div r16 0x2fffe / 0xfffe -> q=0x3 r=0x4
        mov     ebp, 410
        mov     word [resume_ip], .c410
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x2
        mov     cx, 0xfffe
        div     cx
.c410:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x3
        jne     fail
        cmp     dx, 0x4
        jne     fail
; case 411: div r16 0xfffdffff / 0xfffe -> q=0xffff r=0xfffd
        mov     ebp, 411
        mov     word [resume_ip], .c411
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffd
        mov     cx, 0xfffe
        div     cx
.c411:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0xfffd
        jne     fail
; case 412: div r16 0x20001 / 0xfffe -> q=0x2 r=0x5
        mov     ebp, 412
        mov     word [resume_ip], .c412
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x2
        mov     cx, 0xfffe
        div     cx
.c412:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x2
        jne     fail
        cmp     dx, 0x5
        jne     fail
; case 413: div r16 0xfffe0000 / 0xfffe -> #DE
        mov     ebp, 413
        mov     word [resume_ip], .c413
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xfffe
        mov     cx, 0xfffe
        div     cx
.c413:
        cmp     word [faulted], 1
        jne     fail
; case 414: div r16 0x20000 / 0xfffe -> q=0x2 r=0x4
        mov     ebp, 414
        mov     word [resume_ip], .c414
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x2
        mov     cx, 0xfffe
        div     cx
.c414:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x2
        jne     fail
        cmp     dx, 0x4
        jne     fail
; case 415: div r16 0xfffefffd / 0xfffe -> #DE
        mov     ebp, 415
        mov     word [resume_ip], .c415
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0xfffe
        mov     cx, 0xfffe
        div     cx
.c415:
        cmp     word [faulted], 1
        jne     fail
; case 416: div r16 0x10003 / 0xfffe -> q=0x1 r=0x5
        mov     ebp, 416
        mov     word [resume_ip], .c416
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0x1
        mov     cx, 0xfffe
        div     cx
.c416:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x5
        jne     fail
; case 417: div r16 0xffff / 0xffff -> q=0x1 r=0x0
        mov     ebp, 417
        mov     word [resume_ip], .c417
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0xffff
        div     cx
.c417:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 418: div r16 0xffff0001 / 0xffff -> #DE
        mov     ebp, 418
        mov     word [resume_ip], .c418
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0xffff
        div     cx
.c418:
        cmp     word [faulted], 1
        jne     fail
; case 419: div r16 0x1fffd / 0xffff -> q=0x1 r=0xfffe
        mov     ebp, 419
        mov     word [resume_ip], .c419
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0x1
        mov     cx, 0xffff
        div     cx
.c419:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0xfffe
        jne     fail
; case 420: div r16 0xfffe0003 / 0xffff -> q=0xffff r=0x2
        mov     ebp, 420
        mov     word [resume_ip], .c420
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0xfffe
        mov     cx, 0xffff
        div     cx
.c420:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 421: div r16 0x7ffe8001 / 0xffff -> q=0x7fff r=0x0
        mov     ebp, 421
        mov     word [resume_ip], .c421
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x7ffe
        mov     cx, 0xffff
        div     cx
.c421:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 422: div r16 0x80017fff / 0xffff -> q=0x8002 r=0x1
        mov     ebp, 422
        mov     word [resume_ip], .c422
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x8001
        mov     cx, 0xffff
        div     cx
.c422:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8002
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 423: div r16 0x7fff7fff / 0xffff -> q=0x7fff r=0xfffe
        mov     ebp, 423
        mov     word [resume_ip], .c423
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x7fff
        mov     cx, 0xffff
        div     cx
.c423:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0xfffe
        jne     fail
; case 424: div r16 0x80008001 / 0xffff -> q=0x8001 r=0x2
        mov     ebp, 424
        mov     word [resume_ip], .c424
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x8000
        mov     cx, 0xffff
        div     cx
.c424:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 425: div r16 0x7fff8000 / 0xffff -> q=0x8000 r=0x0
        mov     ebp, 425
        mov     word [resume_ip], .c425
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x7fff
        mov     cx, 0xffff
        div     cx
.c425:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 426: div r16 0x80008000 / 0xffff -> q=0x8001 r=0x1
        mov     ebp, 426
        mov     word [resume_ip], .c426
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x8000
        mov     cx, 0xffff
        div     cx
.c426:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 427: div r16 0x80007ffe / 0xffff -> q=0x8000 r=0xfffe
        mov     ebp, 427
        mov     word [resume_ip], .c427
        mov     word [faulted], 0
        mov     ax, 0x7ffe
        mov     dx, 0x8000
        mov     cx, 0xffff
        div     cx
.c427:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0xfffe
        jne     fail
; case 428: div r16 0x7fff8002 / 0xffff -> q=0x8000 r=0x2
        mov     ebp, 428
        mov     word [resume_ip], .c428
        mov     word [faulted], 0
        mov     ax, 0x8002
        mov     dx, 0x7fff
        mov     cx, 0xffff
        div     cx
.c428:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 429: div r16 0xfffe0001 / 0xffff -> q=0xffff r=0x0
        mov     ebp, 429
        mov     word [resume_ip], .c429
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xfffe
        mov     cx, 0xffff
        div     cx
.c429:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 430: div r16 0x1ffff / 0xffff -> q=0x2 r=0x1
        mov     ebp, 430
        mov     word [resume_ip], .c430
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x1
        mov     cx, 0xffff
        div     cx
.c430:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x2
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 431: div r16 0xfffeffff / 0xffff -> q=0xffff r=0xfffe
        mov     ebp, 431
        mov     word [resume_ip], .c431
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffe
        mov     cx, 0xffff
        div     cx
.c431:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0xfffe
        jne     fail
; case 432: div r16 0x10001 / 0xffff -> q=0x1 r=0x2
        mov     ebp, 432
        mov     word [resume_ip], .c432
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x1
        mov     cx, 0xffff
        div     cx
.c432:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 433: div r16 0xffff0000 / 0xffff -> #DE
        mov     ebp, 433
        mov     word [resume_ip], .c433
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xffff
        mov     cx, 0xffff
        div     cx
.c433:
        cmp     word [faulted], 1
        jne     fail
; case 434: div r16 0x10000 / 0xffff -> q=0x1 r=0x1
        mov     ebp, 434
        mov     word [resume_ip], .c434
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x1
        mov     cx, 0xffff
        div     cx
.c434:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 435: div r16 0xfffffffe / 0xffff -> #DE
        mov     ebp, 435
        mov     word [resume_ip], .c435
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0xffff
        mov     cx, 0xffff
        div     cx
.c435:
        cmp     word [faulted], 1
        jne     fail
; case 436: div r16 0x2 / 0xffff -> q=0x0 r=0x2
        mov     ebp, 436
        mov     word [resume_ip], .c436
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0x0
        mov     cx, 0xffff
        div     cx
.c436:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x0
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 437: div r16 0x100 / 0x100 -> q=0x1 r=0x0
        mov     ebp, 437
        mov     word [resume_ip], .c437
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     dx, 0x0
        mov     cx, 0x100
        div     cx
.c437:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 438: div r16 0xffffff00 / 0x100 -> #DE
        mov     ebp, 438
        mov     word [resume_ip], .c438
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     dx, 0xffff
        mov     cx, 0x100
        div     cx
.c438:
        cmp     word [faulted], 1
        jne     fail
; case 439: div r16 0x1ff / 0x100 -> q=0x1 r=0xff
        mov     ebp, 439
        mov     word [resume_ip], .c439
        mov     word [faulted], 0
        mov     ax, 0x1ff
        mov     dx, 0x0
        mov     cx, 0x100
        div     cx
.c439:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0xff
        jne     fail
; case 440: div r16 0xfffffe01 / 0x100 -> #DE
        mov     ebp, 440
        mov     word [resume_ip], .c440
        mov     word [faulted], 0
        mov     ax, 0xfe01
        mov     dx, 0xffff
        mov     cx, 0x100
        div     cx
.c440:
        cmp     word [faulted], 1
        jne     fail
; case 441: div r16 0x7fff00 / 0x100 -> q=0x7fff r=0x0
        mov     ebp, 441
        mov     word [resume_ip], .c441
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     dx, 0x7f
        mov     cx, 0x100
        div     cx
.c441:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 442: div r16 0xff800100 / 0x100 -> #DE
        mov     ebp, 442
        mov     word [resume_ip], .c442
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     dx, 0xff80
        mov     cx, 0x100
        div     cx
.c442:
        cmp     word [faulted], 1
        jne     fail
; case 443: div r16 0x7fffff / 0x100 -> q=0x7fff r=0xff
        mov     ebp, 443
        mov     word [resume_ip], .c443
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x7f
        mov     cx, 0x100
        div     cx
.c443:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0xff
        jne     fail
; case 444: div r16 0xff800001 / 0x100 -> #DE
        mov     ebp, 444
        mov     word [resume_ip], .c444
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xff80
        mov     cx, 0x100
        div     cx
.c444:
        cmp     word [faulted], 1
        jne     fail
; case 445: div r16 0x800000 / 0x100 -> q=0x8000 r=0x0
        mov     ebp, 445
        mov     word [resume_ip], .c445
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x80
        mov     cx, 0x100
        div     cx
.c445:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 446: div r16 0xff800000 / 0x100 -> #DE
        mov     ebp, 446
        mov     word [resume_ip], .c446
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xff80
        mov     cx, 0x100
        div     cx
.c446:
        cmp     word [faulted], 1
        jne     fail
; case 447: div r16 0x8000ff / 0x100 -> q=0x8000 r=0xff
        mov     ebp, 447
        mov     word [resume_ip], .c447
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     dx, 0x80
        mov     cx, 0x100
        div     cx
.c447:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0xff
        jne     fail
; case 448: div r16 0xff7fff01 / 0x100 -> #DE
        mov     ebp, 448
        mov     word [resume_ip], .c448
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     dx, 0xff7f
        mov     cx, 0x100
        div     cx
.c448:
        cmp     word [faulted], 1
        jne     fail
; case 449: div r16 0xffff00 / 0x100 -> q=0xffff r=0x0
        mov     ebp, 449
        mov     word [resume_ip], .c449
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     dx, 0xff
        mov     cx, 0x100
        div     cx
.c449:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 450: div r16 0xff000100 / 0x100 -> #DE
        mov     ebp, 450
        mov     word [resume_ip], .c450
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     dx, 0xff00
        mov     cx, 0x100
        div     cx
.c450:
        cmp     word [faulted], 1
        jne     fail
; case 451: div r16 0xffffff / 0x100 -> q=0xffff r=0xff
        mov     ebp, 451
        mov     word [resume_ip], .c451
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xff
        mov     cx, 0x100
        div     cx
.c451:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0xff
        jne     fail
; case 452: div r16 0xff000001 / 0x100 -> #DE
        mov     ebp, 452
        mov     word [resume_ip], .c452
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xff00
        mov     cx, 0x100
        div     cx
.c452:
        cmp     word [faulted], 1
        jne     fail
; case 453: div r16 0x1000000 / 0x100 -> #DE
        mov     ebp, 453
        mov     word [resume_ip], .c453
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x100
        mov     cx, 0x100
        div     cx
.c453:
        cmp     word [faulted], 1
        jne     fail
; case 454: div r16 0xff000000 / 0x100 -> #DE
        mov     ebp, 454
        mov     word [resume_ip], .c454
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xff00
        mov     cx, 0x100
        div     cx
.c454:
        cmp     word [faulted], 1
        jne     fail
; case 455: div r16 0x10000ff / 0x100 -> #DE
        mov     ebp, 455
        mov     word [resume_ip], .c455
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     dx, 0x100
        mov     cx, 0x100
        div     cx
.c455:
        cmp     word [faulted], 1
        jne     fail
; case 456: div r16 0xfeffff01 / 0x100 -> #DE
        mov     ebp, 456
        mov     word [resume_ip], .c456
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     dx, 0xfeff
        mov     cx, 0x100
        div     cx
.c456:
        cmp     word [faulted], 1
        jne     fail
; case 457: idiv r16 0x1 / 0x0 -> #DE
        mov     ebp, 457
        mov     word [resume_ip], .c457
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x0
        mov     cx, 0x0
        idiv     cx
.c457:
        cmp     word [faulted], 1
        jne     fail
; case 458: idiv r16 0xffffffff / 0x0 -> #DE
        mov     ebp, 458
        mov     word [resume_ip], .c458
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xffff
        mov     cx, 0x0
        idiv     cx
.c458:
        cmp     word [faulted], 1
        jne     fail
; case 459: idiv r16 0x7fff / 0x0 -> #DE
        mov     ebp, 459
        mov     word [resume_ip], .c459
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x0
        mov     cx, 0x0
        idiv     cx
.c459:
        cmp     word [faulted], 1
        jne     fail
; case 460: idiv r16 0xffff8001 / 0x0 -> #DE
        mov     ebp, 460
        mov     word [resume_ip], .c460
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xffff
        mov     cx, 0x0
        idiv     cx
.c460:
        cmp     word [faulted], 1
        jne     fail
; case 461: idiv r16 0x8000 / 0x0 -> #DE
        mov     ebp, 461
        mov     word [resume_ip], .c461
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x0
        mov     cx, 0x0
        idiv     cx
.c461:
        cmp     word [faulted], 1
        jne     fail
; case 462: idiv r16 0xffff8000 / 0x0 -> #DE
        mov     ebp, 462
        mov     word [resume_ip], .c462
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xffff
        mov     cx, 0x0
        idiv     cx
.c462:
        cmp     word [faulted], 1
        jne     fail
; case 463: idiv r16 0xffff / 0x0 -> #DE
        mov     ebp, 463
        mov     word [resume_ip], .c463
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0x0
        idiv     cx
.c463:
        cmp     word [faulted], 1
        jne     fail
; case 464: idiv r16 0xffff0001 / 0x0 -> #DE
        mov     ebp, 464
        mov     word [resume_ip], .c464
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0x0
        idiv     cx
.c464:
        cmp     word [faulted], 1
        jne     fail
; case 465: idiv r16 0x10000 / 0x0 -> #DE
        mov     ebp, 465
        mov     word [resume_ip], .c465
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x1
        mov     cx, 0x0
        idiv     cx
.c465:
        cmp     word [faulted], 1
        jne     fail
; case 466: idiv r16 0xffff0000 / 0x0 -> #DE
        mov     ebp, 466
        mov     word [resume_ip], .c466
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xffff
        mov     cx, 0x0
        idiv     cx
.c466:
        cmp     word [faulted], 1
        jne     fail
; case 467: idiv r16 0x1 / 0x1 -> q=0x1 r=0x0
        mov     ebp, 467
        mov     word [resume_ip], .c467
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x0
        mov     cx, 0x1
        idiv     cx
.c467:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 468: idiv r16 0xffffffff / 0x1 -> q=0xffff r=0x0
        mov     ebp, 468
        mov     word [resume_ip], .c468
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xffff
        mov     cx, 0x1
        idiv     cx
.c468:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 469: idiv r16 0x7fff / 0x1 -> q=0x7fff r=0x0
        mov     ebp, 469
        mov     word [resume_ip], .c469
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x0
        mov     cx, 0x1
        idiv     cx
.c469:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 470: idiv r16 0xffff8001 / 0x1 -> q=0x8001 r=0x0
        mov     ebp, 470
        mov     word [resume_ip], .c470
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xffff
        mov     cx, 0x1
        idiv     cx
.c470:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 471: idiv r16 0x8000 / 0x1 -> #DE
        mov     ebp, 471
        mov     word [resume_ip], .c471
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x0
        mov     cx, 0x1
        idiv     cx
.c471:
        cmp     word [faulted], 1
        jne     fail
; case 472: idiv r16 0xffff8000 / 0x1 -> q=0x8000 r=0x0
        mov     ebp, 472
        mov     word [resume_ip], .c472
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xffff
        mov     cx, 0x1
        idiv     cx
.c472:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 473: idiv r16 0xffff / 0x1 -> #DE
        mov     ebp, 473
        mov     word [resume_ip], .c473
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0x1
        idiv     cx
.c473:
        cmp     word [faulted], 1
        jne     fail
; case 474: idiv r16 0xffff0001 / 0x1 -> #DE
        mov     ebp, 474
        mov     word [resume_ip], .c474
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0x1
        idiv     cx
.c474:
        cmp     word [faulted], 1
        jne     fail
; case 475: idiv r16 0x10000 / 0x1 -> #DE
        mov     ebp, 475
        mov     word [resume_ip], .c475
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x1
        mov     cx, 0x1
        idiv     cx
.c475:
        cmp     word [faulted], 1
        jne     fail
; case 476: idiv r16 0xffff0000 / 0x1 -> #DE
        mov     ebp, 476
        mov     word [resume_ip], .c476
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xffff
        mov     cx, 0x1
        idiv     cx
.c476:
        cmp     word [faulted], 1
        jne     fail
; case 477: idiv r16 0x2 / 0x2 -> q=0x1 r=0x0
        mov     ebp, 477
        mov     word [resume_ip], .c477
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0x0
        mov     cx, 0x2
        idiv     cx
.c477:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 478: idiv r16 0xfffffffe / 0x2 -> q=0xffff r=0x0
        mov     ebp, 478
        mov     word [resume_ip], .c478
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0xffff
        mov     cx, 0x2
        idiv     cx
.c478:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 479: idiv r16 0x3 / 0x2 -> q=0x1 r=0x1
        mov     ebp, 479
        mov     word [resume_ip], .c479
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0x0
        mov     cx, 0x2
        idiv     cx
.c479:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 480: idiv r16 0xfffffffd / 0x2 -> q=0xffff r=0xffff
        mov     ebp, 480
        mov     word [resume_ip], .c480
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0xffff
        mov     cx, 0x2
        idiv     cx
.c480:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0xffff
        jne     fail
; case 481: idiv r16 0xfffe / 0x2 -> q=0x7fff r=0x0
        mov     ebp, 481
        mov     word [resume_ip], .c481
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x0
        mov     cx, 0x2
        idiv     cx
.c481:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 482: idiv r16 0xffff0002 / 0x2 -> q=0x8001 r=0x0
        mov     ebp, 482
        mov     word [resume_ip], .c482
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xffff
        mov     cx, 0x2
        idiv     cx
.c482:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 483: idiv r16 0xffff / 0x2 -> q=0x7fff r=0x1
        mov     ebp, 483
        mov     word [resume_ip], .c483
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0x2
        idiv     cx
.c483:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 484: idiv r16 0xffff0001 / 0x2 -> q=0x8001 r=0xffff
        mov     ebp, 484
        mov     word [resume_ip], .c484
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0x2
        idiv     cx
.c484:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0xffff
        jne     fail
; case 485: idiv r16 0x10000 / 0x2 -> #DE
        mov     ebp, 485
        mov     word [resume_ip], .c485
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x1
        mov     cx, 0x2
        idiv     cx
.c485:
        cmp     word [faulted], 1
        jne     fail
; case 486: idiv r16 0xffff0000 / 0x2 -> q=0x8000 r=0x0
        mov     ebp, 486
        mov     word [resume_ip], .c486
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xffff
        mov     cx, 0x2
        idiv     cx
.c486:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 487: idiv r16 0x10001 / 0x2 -> #DE
        mov     ebp, 487
        mov     word [resume_ip], .c487
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x1
        mov     cx, 0x2
        idiv     cx
.c487:
        cmp     word [faulted], 1
        jne     fail
; case 488: idiv r16 0xfffeffff / 0x2 -> q=0x8000 r=0xffff
        mov     ebp, 488
        mov     word [resume_ip], .c488
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffe
        mov     cx, 0x2
        idiv     cx
.c488:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0xffff
        jne     fail
; case 489: idiv r16 0x1fffe / 0x2 -> #DE
        mov     ebp, 489
        mov     word [resume_ip], .c489
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x1
        mov     cx, 0x2
        idiv     cx
.c489:
        cmp     word [faulted], 1
        jne     fail
; case 490: idiv r16 0xfffe0002 / 0x2 -> #DE
        mov     ebp, 490
        mov     word [resume_ip], .c490
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xfffe
        mov     cx, 0x2
        idiv     cx
.c490:
        cmp     word [faulted], 1
        jne     fail
; case 491: idiv r16 0x1ffff / 0x2 -> #DE
        mov     ebp, 491
        mov     word [resume_ip], .c491
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x1
        mov     cx, 0x2
        idiv     cx
.c491:
        cmp     word [faulted], 1
        jne     fail
; case 492: idiv r16 0xfffe0001 / 0x2 -> #DE
        mov     ebp, 492
        mov     word [resume_ip], .c492
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xfffe
        mov     cx, 0x2
        idiv     cx
.c492:
        cmp     word [faulted], 1
        jne     fail
; case 493: idiv r16 0x20000 / 0x2 -> #DE
        mov     ebp, 493
        mov     word [resume_ip], .c493
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x2
        mov     cx, 0x2
        idiv     cx
.c493:
        cmp     word [faulted], 1
        jne     fail
; case 494: idiv r16 0xfffe0000 / 0x2 -> #DE
        mov     ebp, 494
        mov     word [resume_ip], .c494
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xfffe
        mov     cx, 0x2
        idiv     cx
.c494:
        cmp     word [faulted], 1
        jne     fail
; case 495: idiv r16 0x20001 / 0x2 -> #DE
        mov     ebp, 495
        mov     word [resume_ip], .c495
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x2
        mov     cx, 0x2
        idiv     cx
.c495:
        cmp     word [faulted], 1
        jne     fail
; case 496: idiv r16 0xfffdffff / 0x2 -> #DE
        mov     ebp, 496
        mov     word [resume_ip], .c496
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffd
        mov     cx, 0x2
        idiv     cx
.c496:
        cmp     word [faulted], 1
        jne     fail
; case 497: idiv r16 0x3 / 0x3 -> q=0x1 r=0x0
        mov     ebp, 497
        mov     word [resume_ip], .c497
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0x0
        mov     cx, 0x3
        idiv     cx
.c497:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 498: idiv r16 0xfffffffd / 0x3 -> q=0xffff r=0x0
        mov     ebp, 498
        mov     word [resume_ip], .c498
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0xffff
        mov     cx, 0x3
        idiv     cx
.c498:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 499: idiv r16 0x5 / 0x3 -> q=0x1 r=0x2
        mov     ebp, 499
        mov     word [resume_ip], .c499
        mov     word [faulted], 0
        mov     ax, 0x5
        mov     dx, 0x0
        mov     cx, 0x3
        idiv     cx
.c499:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 500: idiv r16 0xfffffffb / 0x3 -> q=0xffff r=0xfffe
        mov     ebp, 500
        mov     word [resume_ip], .c500
        mov     word [faulted], 0
        mov     ax, 0xfffb
        mov     dx, 0xffff
        mov     cx, 0x3
        idiv     cx
.c500:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0xfffe
        jne     fail
; case 501: idiv r16 0x17ffd / 0x3 -> q=0x7fff r=0x0
        mov     ebp, 501
        mov     word [resume_ip], .c501
        mov     word [faulted], 0
        mov     ax, 0x7ffd
        mov     dx, 0x1
        mov     cx, 0x3
        idiv     cx
.c501:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 502: idiv r16 0xfffe8003 / 0x3 -> q=0x8001 r=0x0
        mov     ebp, 502
        mov     word [resume_ip], .c502
        mov     word [faulted], 0
        mov     ax, 0x8003
        mov     dx, 0xfffe
        mov     cx, 0x3
        idiv     cx
.c502:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 503: idiv r16 0x17fff / 0x3 -> q=0x7fff r=0x2
        mov     ebp, 503
        mov     word [resume_ip], .c503
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x1
        mov     cx, 0x3
        idiv     cx
.c503:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 504: idiv r16 0xfffe8001 / 0x3 -> q=0x8001 r=0xfffe
        mov     ebp, 504
        mov     word [resume_ip], .c504
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xfffe
        mov     cx, 0x3
        idiv     cx
.c504:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0xfffe
        jne     fail
; case 505: idiv r16 0x18000 / 0x3 -> #DE
        mov     ebp, 505
        mov     word [resume_ip], .c505
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x1
        mov     cx, 0x3
        idiv     cx
.c505:
        cmp     word [faulted], 1
        jne     fail
; case 506: idiv r16 0xfffe8000 / 0x3 -> q=0x8000 r=0x0
        mov     ebp, 506
        mov     word [resume_ip], .c506
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xfffe
        mov     cx, 0x3
        idiv     cx
.c506:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 507: idiv r16 0x18002 / 0x3 -> #DE
        mov     ebp, 507
        mov     word [resume_ip], .c507
        mov     word [faulted], 0
        mov     ax, 0x8002
        mov     dx, 0x1
        mov     cx, 0x3
        idiv     cx
.c507:
        cmp     word [faulted], 1
        jne     fail
; case 508: idiv r16 0xfffe7ffe / 0x3 -> q=0x8000 r=0xfffe
        mov     ebp, 508
        mov     word [resume_ip], .c508
        mov     word [faulted], 0
        mov     ax, 0x7ffe
        mov     dx, 0xfffe
        mov     cx, 0x3
        idiv     cx
.c508:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0xfffe
        jne     fail
; case 509: idiv r16 0x2fffd / 0x3 -> #DE
        mov     ebp, 509
        mov     word [resume_ip], .c509
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0x2
        mov     cx, 0x3
        idiv     cx
.c509:
        cmp     word [faulted], 1
        jne     fail
; case 510: idiv r16 0xfffd0003 / 0x3 -> #DE
        mov     ebp, 510
        mov     word [resume_ip], .c510
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0xfffd
        mov     cx, 0x3
        idiv     cx
.c510:
        cmp     word [faulted], 1
        jne     fail
; case 511: idiv r16 0x2ffff / 0x3 -> #DE
        mov     ebp, 511
        mov     word [resume_ip], .c511
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x2
        mov     cx, 0x3
        idiv     cx
.c511:
        cmp     word [faulted], 1
        jne     fail
; case 512: idiv r16 0xfffd0001 / 0x3 -> #DE
        mov     ebp, 512
        mov     word [resume_ip], .c512
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xfffd
        mov     cx, 0x3
        idiv     cx
.c512:
        cmp     word [faulted], 1
        jne     fail
; case 513: idiv r16 0x30000 / 0x3 -> #DE
        mov     ebp, 513
        mov     word [resume_ip], .c513
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x3
        mov     cx, 0x3
        idiv     cx
.c513:
        cmp     word [faulted], 1
        jne     fail
; case 514: idiv r16 0xfffd0000 / 0x3 -> #DE
        mov     ebp, 514
        mov     word [resume_ip], .c514
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xfffd
        mov     cx, 0x3
        idiv     cx
.c514:
        cmp     word [faulted], 1
        jne     fail
; case 515: idiv r16 0x30002 / 0x3 -> #DE
        mov     ebp, 515
        mov     word [resume_ip], .c515
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0x3
        mov     cx, 0x3
        idiv     cx
.c515:
        cmp     word [faulted], 1
        jne     fail
; case 516: idiv r16 0xfffcfffe / 0x3 -> #DE
        mov     ebp, 516
        mov     word [resume_ip], .c516
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0xfffc
        mov     cx, 0x3
        idiv     cx
.c516:
        cmp     word [faulted], 1
        jne     fail
; case 517: idiv r16 0x7fff / 0x7fff -> q=0x1 r=0x0
        mov     ebp, 517
        mov     word [resume_ip], .c517
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x0
        mov     cx, 0x7fff
        idiv     cx
.c517:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 518: idiv r16 0xffff8001 / 0x7fff -> q=0xffff r=0x0
        mov     ebp, 518
        mov     word [resume_ip], .c518
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xffff
        mov     cx, 0x7fff
        idiv     cx
.c518:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 519: idiv r16 0xfffd / 0x7fff -> q=0x1 r=0x7ffe
        mov     ebp, 519
        mov     word [resume_ip], .c519
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0x0
        mov     cx, 0x7fff
        idiv     cx
.c519:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x7ffe
        jne     fail
; case 520: idiv r16 0xffff0003 / 0x7fff -> q=0xffff r=0x8002
        mov     ebp, 520
        mov     word [resume_ip], .c520
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0xffff
        mov     cx, 0x7fff
        idiv     cx
.c520:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x8002
        jne     fail
; case 521: idiv r16 0x3fff0001 / 0x7fff -> q=0x7fff r=0x0
        mov     ebp, 521
        mov     word [resume_ip], .c521
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x3fff
        mov     cx, 0x7fff
        idiv     cx
.c521:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 522: idiv r16 0xc000ffff / 0x7fff -> q=0x8001 r=0x0
        mov     ebp, 522
        mov     word [resume_ip], .c522
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xc000
        mov     cx, 0x7fff
        idiv     cx
.c522:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 523: idiv r16 0x3fff7fff / 0x7fff -> q=0x7fff r=0x7ffe
        mov     ebp, 523
        mov     word [resume_ip], .c523
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x3fff
        mov     cx, 0x7fff
        idiv     cx
.c523:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x7ffe
        jne     fail
; case 524: idiv r16 0xc0008001 / 0x7fff -> q=0x8001 r=0x8002
        mov     ebp, 524
        mov     word [resume_ip], .c524
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xc000
        mov     cx, 0x7fff
        idiv     cx
.c524:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x8002
        jne     fail
; case 525: idiv r16 0x3fff8000 / 0x7fff -> #DE
        mov     ebp, 525
        mov     word [resume_ip], .c525
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x3fff
        mov     cx, 0x7fff
        idiv     cx
.c525:
        cmp     word [faulted], 1
        jne     fail
; case 526: idiv r16 0xc0008000 / 0x7fff -> q=0x8000 r=0x0
        mov     ebp, 526
        mov     word [resume_ip], .c526
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xc000
        mov     cx, 0x7fff
        idiv     cx
.c526:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 527: idiv r16 0x3ffffffe / 0x7fff -> #DE
        mov     ebp, 527
        mov     word [resume_ip], .c527
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x3fff
        mov     cx, 0x7fff
        idiv     cx
.c527:
        cmp     word [faulted], 1
        jne     fail
; case 528: idiv r16 0xc0000002 / 0x7fff -> q=0x8000 r=0x8002
        mov     ebp, 528
        mov     word [resume_ip], .c528
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xc000
        mov     cx, 0x7fff
        idiv     cx
.c528:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x8002
        jne     fail
; case 529: idiv r16 0x7ffe8001 / 0x7fff -> #DE
        mov     ebp, 529
        mov     word [resume_ip], .c529
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x7ffe
        mov     cx, 0x7fff
        idiv     cx
.c529:
        cmp     word [faulted], 1
        jne     fail
; case 530: idiv r16 0x80017fff / 0x7fff -> #DE
        mov     ebp, 530
        mov     word [resume_ip], .c530
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x8001
        mov     cx, 0x7fff
        idiv     cx
.c530:
        cmp     word [faulted], 1
        jne     fail
; case 531: idiv r16 0x7ffeffff / 0x7fff -> #DE
        mov     ebp, 531
        mov     word [resume_ip], .c531
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x7ffe
        mov     cx, 0x7fff
        idiv     cx
.c531:
        cmp     word [faulted], 1
        jne     fail
; case 532: idiv r16 0x80010001 / 0x7fff -> #DE
        mov     ebp, 532
        mov     word [resume_ip], .c532
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x8001
        mov     cx, 0x7fff
        idiv     cx
.c532:
        cmp     word [faulted], 1
        jne     fail
; case 533: idiv r16 0x7fff0000 / 0x7fff -> #DE
        mov     ebp, 533
        mov     word [resume_ip], .c533
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x7fff
        mov     cx, 0x7fff
        idiv     cx
.c533:
        cmp     word [faulted], 1
        jne     fail
; case 534: idiv r16 0x80010000 / 0x7fff -> #DE
        mov     ebp, 534
        mov     word [resume_ip], .c534
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x8001
        mov     cx, 0x7fff
        idiv     cx
.c534:
        cmp     word [faulted], 1
        jne     fail
; case 535: idiv r16 0x7fff7ffe / 0x7fff -> #DE
        mov     ebp, 535
        mov     word [resume_ip], .c535
        mov     word [faulted], 0
        mov     ax, 0x7ffe
        mov     dx, 0x7fff
        mov     cx, 0x7fff
        idiv     cx
.c535:
        cmp     word [faulted], 1
        jne     fail
; case 536: idiv r16 0x80008002 / 0x7fff -> #DE
        mov     ebp, 536
        mov     word [resume_ip], .c536
        mov     word [faulted], 0
        mov     ax, 0x8002
        mov     dx, 0x8000
        mov     cx, 0x7fff
        idiv     cx
.c536:
        cmp     word [faulted], 1
        jne     fail
; case 537: idiv r16 0x8000 / 0x8000 -> q=0xffff r=0x0
        mov     ebp, 537
        mov     word [resume_ip], .c537
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x0
        mov     cx, 0x8000
        idiv     cx
.c537:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 538: idiv r16 0xffff8000 / 0x8000 -> q=0x1 r=0x0
        mov     ebp, 538
        mov     word [resume_ip], .c538
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xffff
        mov     cx, 0x8000
        idiv     cx
.c538:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 539: idiv r16 0xffff / 0x8000 -> q=0xffff r=0x7fff
        mov     ebp, 539
        mov     word [resume_ip], .c539
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0x8000
        idiv     cx
.c539:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x7fff
        jne     fail
; case 540: idiv r16 0xffff0001 / 0x8000 -> q=0x1 r=0x8001
        mov     ebp, 540
        mov     word [resume_ip], .c540
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0x8000
        idiv     cx
.c540:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x8001
        jne     fail
; case 541: idiv r16 0x3fff8000 / 0x8000 -> q=0x8001 r=0x0
        mov     ebp, 541
        mov     word [resume_ip], .c541
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x3fff
        mov     cx, 0x8000
        idiv     cx
.c541:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 542: idiv r16 0xc0008000 / 0x8000 -> q=0x7fff r=0x0
        mov     ebp, 542
        mov     word [resume_ip], .c542
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xc000
        mov     cx, 0x8000
        idiv     cx
.c542:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 543: idiv r16 0x3fffffff / 0x8000 -> q=0x8001 r=0x7fff
        mov     ebp, 543
        mov     word [resume_ip], .c543
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x3fff
        mov     cx, 0x8000
        idiv     cx
.c543:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x7fff
        jne     fail
; case 544: idiv r16 0xc0000001 / 0x8000 -> q=0x7fff r=0x8001
        mov     ebp, 544
        mov     word [resume_ip], .c544
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xc000
        mov     cx, 0x8000
        idiv     cx
.c544:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x8001
        jne     fail
; case 545: idiv r16 0x40000000 / 0x8000 -> q=0x8000 r=0x0
        mov     ebp, 545
        mov     word [resume_ip], .c545
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x4000
        mov     cx, 0x8000
        idiv     cx
.c545:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 546: idiv r16 0xc0000000 / 0x8000 -> #DE
        mov     ebp, 546
        mov     word [resume_ip], .c546
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xc000
        mov     cx, 0x8000
        idiv     cx
.c546:
        cmp     word [faulted], 1
        jne     fail
; case 547: idiv r16 0x40007fff / 0x8000 -> q=0x8000 r=0x7fff
        mov     ebp, 547
        mov     word [resume_ip], .c547
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x4000
        mov     cx, 0x8000
        idiv     cx
.c547:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x7fff
        jne     fail
; case 548: idiv r16 0xbfff8001 / 0x8000 -> #DE
        mov     ebp, 548
        mov     word [resume_ip], .c548
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xbfff
        mov     cx, 0x8000
        idiv     cx
.c548:
        cmp     word [faulted], 1
        jne     fail
; case 549: idiv r16 0x7fff8000 / 0x8000 -> #DE
        mov     ebp, 549
        mov     word [resume_ip], .c549
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x7fff
        mov     cx, 0x8000
        idiv     cx
.c549:
        cmp     word [faulted], 1
        jne     fail
; case 550: idiv r16 0x80008000 / 0x8000 -> #DE
        mov     ebp, 550
        mov     word [resume_ip], .c550
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x8000
        mov     cx, 0x8000
        idiv     cx
.c550:
        cmp     word [faulted], 1
        jne     fail
; case 551: idiv r16 0x7fffffff / 0x8000 -> #DE
        mov     ebp, 551
        mov     word [resume_ip], .c551
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x7fff
        mov     cx, 0x8000
        idiv     cx
.c551:
        cmp     word [faulted], 1
        jne     fail
; case 552: idiv r16 0x80000001 / 0x8000 -> #DE
        mov     ebp, 552
        mov     word [resume_ip], .c552
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x8000
        mov     cx, 0x8000
        idiv     cx
.c552:
        cmp     word [faulted], 1
        jne     fail
; case 553: idiv r16 0x80000000 / 0x8000 -> #DE
        mov     ebp, 553
        mov     word [resume_ip], .c553
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x8000
        mov     cx, 0x8000
        idiv     cx
.c553:
        cmp     word [faulted], 1
        jne     fail
; case 554: idiv r16 0x80007fff / 0x8000 -> #DE
        mov     ebp, 554
        mov     word [resume_ip], .c554
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x8000
        mov     cx, 0x8000
        idiv     cx
.c554:
        cmp     word [faulted], 1
        jne     fail
; case 555: idiv r16 0x7fff8001 / 0x8000 -> #DE
        mov     ebp, 555
        mov     word [resume_ip], .c555
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x7fff
        mov     cx, 0x8000
        idiv     cx
.c555:
        cmp     word [faulted], 1
        jne     fail
; case 556: idiv r16 0x8001 / 0x8001 -> q=0xffff r=0x2
        mov     ebp, 556
        mov     word [resume_ip], .c556
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x0
        mov     cx, 0x8001
        idiv     cx
.c556:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x2
        jne     fail
; case 557: idiv r16 0xffff7fff / 0x8001 -> q=0x1 r=0xfffe
        mov     ebp, 557
        mov     word [resume_ip], .c557
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0xffff
        mov     cx, 0x8001
        idiv     cx
.c557:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0xfffe
        jne     fail
; case 558: idiv r16 0x10001 / 0x8001 -> q=0xfffe r=0x3
        mov     ebp, 558
        mov     word [resume_ip], .c558
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x1
        mov     cx, 0x8001
        idiv     cx
.c558:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xfffe
        jne     fail
        cmp     dx, 0x3
        jne     fail
; case 559: idiv r16 0xfffeffff / 0x8001 -> q=0x2 r=0xfffd
        mov     ebp, 559
        mov     word [resume_ip], .c559
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffe
        mov     cx, 0x8001
        idiv     cx
.c559:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x2
        jne     fail
        cmp     dx, 0xfffd
        jne     fail
; case 560: idiv r16 0x3fffffff / 0x8001 -> #DE
        mov     ebp, 560
        mov     word [resume_ip], .c560
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x3fff
        mov     cx, 0x8001
        idiv     cx
.c560:
        cmp     word [faulted], 1
        jne     fail
; case 561: idiv r16 0xc0000001 / 0x8001 -> #DE
        mov     ebp, 561
        mov     word [resume_ip], .c561
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xc000
        mov     cx, 0x8001
        idiv     cx
.c561:
        cmp     word [faulted], 1
        jne     fail
; case 562: idiv r16 0x40007fff / 0x8001 -> #DE
        mov     ebp, 562
        mov     word [resume_ip], .c562
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x4000
        mov     cx, 0x8001
        idiv     cx
.c562:
        cmp     word [faulted], 1
        jne     fail
; case 563: idiv r16 0xbfff8001 / 0x8001 -> #DE
        mov     ebp, 563
        mov     word [resume_ip], .c563
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0xbfff
        mov     cx, 0x8001
        idiv     cx
.c563:
        cmp     word [faulted], 1
        jne     fail
; case 564: idiv r16 0x40008000 / 0x8001 -> #DE
        mov     ebp, 564
        mov     word [resume_ip], .c564
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x4000
        mov     cx, 0x8001
        idiv     cx
.c564:
        cmp     word [faulted], 1
        jne     fail
; case 565: idiv r16 0xbfff8000 / 0x8001 -> #DE
        mov     ebp, 565
        mov     word [resume_ip], .c565
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0xbfff
        mov     cx, 0x8001
        idiv     cx
.c565:
        cmp     word [faulted], 1
        jne     fail
; case 566: idiv r16 0x40010000 / 0x8001 -> #DE
        mov     ebp, 566
        mov     word [resume_ip], .c566
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x4001
        mov     cx, 0x8001
        idiv     cx
.c566:
        cmp     word [faulted], 1
        jne     fail
; case 567: idiv r16 0xbfff0000 / 0x8001 -> #DE
        mov     ebp, 567
        mov     word [resume_ip], .c567
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xbfff
        mov     cx, 0x8001
        idiv     cx
.c567:
        cmp     word [faulted], 1
        jne     fail
; case 568: idiv r16 0x80007fff / 0x8001 -> #DE
        mov     ebp, 568
        mov     word [resume_ip], .c568
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x8000
        mov     cx, 0x8001
        idiv     cx
.c568:
        cmp     word [faulted], 1
        jne     fail
; case 569: idiv r16 0x7fff8001 / 0x8001 -> q=0x8000 r=0x1
;   The r16 form of case 231: the real Am486DX4 (CPUSUITE-XE10 triage run,
;   tri_div_edges data=000300E7: three failing cases, the first 231; and
;   tri_idiv1632 case A, these operands: no #DE, AX=8000h, DL=01h) completes
;   it, the non-restoring divider's 7FFFh quotient rippling to 8000h
;   (US 5,689,721).  Remainder (dividend + 8000h * divisor) mod 10000h.
        mov     ebp, 569
        mov     word [resume_ip], .c569
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x7fff
        mov     cx, 0x8001
        idiv     cx
.c569:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x1
        jne     fail
; case 570: idiv r16 0x8000ffff / 0x8001 -> #DE
        mov     ebp, 570
        mov     word [resume_ip], .c570
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x8000
        mov     cx, 0x8001
        idiv     cx
.c570:
        cmp     word [faulted], 1
        jne     fail
; case 571: idiv r16 0x7fff0001 / 0x8001 -> #DE
        mov     ebp, 571
        mov     word [resume_ip], .c571
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x7fff
        mov     cx, 0x8001
        idiv     cx
.c571:
        cmp     word [faulted], 1
        jne     fail
; case 572: idiv r16 0x80010000 / 0x8001 -> #DE
        mov     ebp, 572
        mov     word [resume_ip], .c572
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x8001
        mov     cx, 0x8001
        idiv     cx
.c572:
        cmp     word [faulted], 1
        jne     fail
; case 573: idiv r16 0x7fff0000 / 0x8001 -> #DE
        mov     ebp, 573
        mov     word [resume_ip], .c573
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x7fff
        mov     cx, 0x8001
        idiv     cx
.c573:
        cmp     word [faulted], 1
        jne     fail
; case 574: idiv r16 0x80018000 / 0x8001 -> #DE
        mov     ebp, 574
        mov     word [resume_ip], .c574
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x8001
        mov     cx, 0x8001
        idiv     cx
.c574:
        cmp     word [faulted], 1
        jne     fail
; case 575: idiv r16 0x7ffe8000 / 0x8001 -> #DE
        mov     ebp, 575
        mov     word [resume_ip], .c575
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x7ffe
        mov     cx, 0x8001
        idiv     cx
.c575:
        cmp     word [faulted], 1
        jne     fail
; case 576: idiv r16 0xfffe / 0xfffe -> q=0x8001 r=0x0
        mov     ebp, 576
        mov     word [resume_ip], .c576
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x0
        mov     cx, 0xfffe
        idiv     cx
.c576:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 577: idiv r16 0xffff0002 / 0xfffe -> q=0x7fff r=0x0
        mov     ebp, 577
        mov     word [resume_ip], .c577
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xffff
        mov     cx, 0xfffe
        idiv     cx
.c577:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 578: idiv r16 0x1fffb / 0xfffe -> #DE
        mov     ebp, 578
        mov     word [resume_ip], .c578
        mov     word [faulted], 0
        mov     ax, 0xfffb
        mov     dx, 0x1
        mov     cx, 0xfffe
        idiv     cx
.c578:
        cmp     word [faulted], 1
        jne     fail
; case 579: idiv r16 0xfffe0005 / 0xfffe -> #DE
        mov     ebp, 579
        mov     word [resume_ip], .c579
        mov     word [faulted], 0
        mov     ax, 0x5
        mov     dx, 0xfffe
        mov     cx, 0xfffe
        idiv     cx
.c579:
        cmp     word [faulted], 1
        jne     fail
; case 580: idiv r16 0x7ffe0002 / 0xfffe -> #DE
        mov     ebp, 580
        mov     word [resume_ip], .c580
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0x7ffe
        mov     cx, 0xfffe
        idiv     cx
.c580:
        cmp     word [faulted], 1
        jne     fail
; case 581: idiv r16 0x8001fffe / 0xfffe -> #DE
        mov     ebp, 581
        mov     word [resume_ip], .c581
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x8001
        mov     cx, 0xfffe
        idiv     cx
.c581:
        cmp     word [faulted], 1
        jne     fail
; case 582: idiv r16 0x7ffeffff / 0xfffe -> #DE
        mov     ebp, 582
        mov     word [resume_ip], .c582
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x7ffe
        mov     cx, 0xfffe
        idiv     cx
.c582:
        cmp     word [faulted], 1
        jne     fail
; case 583: idiv r16 0x80010001 / 0xfffe -> #DE
        mov     ebp, 583
        mov     word [resume_ip], .c583
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x8001
        mov     cx, 0xfffe
        idiv     cx
.c583:
        cmp     word [faulted], 1
        jne     fail
; case 584: idiv r16 0x7fff0000 / 0xfffe -> #DE
        mov     ebp, 584
        mov     word [resume_ip], .c584
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x7fff
        mov     cx, 0xfffe
        idiv     cx
.c584:
        cmp     word [faulted], 1
        jne     fail
; case 585: idiv r16 0x80010000 / 0xfffe -> #DE
        mov     ebp, 585
        mov     word [resume_ip], .c585
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x8001
        mov     cx, 0xfffe
        idiv     cx
.c585:
        cmp     word [faulted], 1
        jne     fail
; case 586: idiv r16 0x7ffffffd / 0xfffe -> #DE
        mov     ebp, 586
        mov     word [resume_ip], .c586
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0x7fff
        mov     cx, 0xfffe
        idiv     cx
.c586:
        cmp     word [faulted], 1
        jne     fail
; case 587: idiv r16 0x80000003 / 0xfffe -> #DE
        mov     ebp, 587
        mov     word [resume_ip], .c587
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0x8000
        mov     cx, 0xfffe
        idiv     cx
.c587:
        cmp     word [faulted], 1
        jne     fail
; case 588: idiv r16 0xfffd0002 / 0xfffe -> #DE
        mov     ebp, 588
        mov     word [resume_ip], .c588
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0xfffd
        mov     cx, 0xfffe
        idiv     cx
.c588:
        cmp     word [faulted], 1
        jne     fail
; case 589: idiv r16 0x2fffe / 0xfffe -> #DE
        mov     ebp, 589
        mov     word [resume_ip], .c589
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0x2
        mov     cx, 0xfffe
        idiv     cx
.c589:
        cmp     word [faulted], 1
        jne     fail
; case 590: idiv r16 0xfffdffff / 0xfffe -> #DE
        mov     ebp, 590
        mov     word [resume_ip], .c590
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffd
        mov     cx, 0xfffe
        idiv     cx
.c590:
        cmp     word [faulted], 1
        jne     fail
; case 591: idiv r16 0x20001 / 0xfffe -> #DE
        mov     ebp, 591
        mov     word [resume_ip], .c591
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x2
        mov     cx, 0xfffe
        idiv     cx
.c591:
        cmp     word [faulted], 1
        jne     fail
; case 592: idiv r16 0xfffe0000 / 0xfffe -> #DE
        mov     ebp, 592
        mov     word [resume_ip], .c592
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xfffe
        mov     cx, 0xfffe
        idiv     cx
.c592:
        cmp     word [faulted], 1
        jne     fail
; case 593: idiv r16 0x20000 / 0xfffe -> #DE
        mov     ebp, 593
        mov     word [resume_ip], .c593
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x2
        mov     cx, 0xfffe
        idiv     cx
.c593:
        cmp     word [faulted], 1
        jne     fail
; case 594: idiv r16 0xfffefffd / 0xfffe -> #DE
        mov     ebp, 594
        mov     word [resume_ip], .c594
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0xfffe
        mov     cx, 0xfffe
        idiv     cx
.c594:
        cmp     word [faulted], 1
        jne     fail
; case 595: idiv r16 0x10003 / 0xfffe -> #DE
        mov     ebp, 595
        mov     word [resume_ip], .c595
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0x1
        mov     cx, 0xfffe
        idiv     cx
.c595:
        cmp     word [faulted], 1
        jne     fail
; case 596: idiv r16 0xffff / 0xffff -> #DE
        mov     ebp, 596
        mov     word [resume_ip], .c596
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x0
        mov     cx, 0xffff
        idiv     cx
.c596:
        cmp     word [faulted], 1
        jne     fail
; case 597: idiv r16 0xffff0001 / 0xffff -> #DE
        mov     ebp, 597
        mov     word [resume_ip], .c597
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xffff
        mov     cx, 0xffff
        idiv     cx
.c597:
        cmp     word [faulted], 1
        jne     fail
; case 598: idiv r16 0x1fffd / 0xffff -> #DE
        mov     ebp, 598
        mov     word [resume_ip], .c598
        mov     word [faulted], 0
        mov     ax, 0xfffd
        mov     dx, 0x1
        mov     cx, 0xffff
        idiv     cx
.c598:
        cmp     word [faulted], 1
        jne     fail
; case 599: idiv r16 0xfffe0003 / 0xffff -> #DE
        mov     ebp, 599
        mov     word [resume_ip], .c599
        mov     word [faulted], 0
        mov     ax, 0x3
        mov     dx, 0xfffe
        mov     cx, 0xffff
        idiv     cx
.c599:
        cmp     word [faulted], 1
        jne     fail
; case 600: idiv r16 0x7ffe8001 / 0xffff -> #DE
        mov     ebp, 600
        mov     word [resume_ip], .c600
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x7ffe
        mov     cx, 0xffff
        idiv     cx
.c600:
        cmp     word [faulted], 1
        jne     fail
; case 601: idiv r16 0x80017fff / 0xffff -> #DE
        mov     ebp, 601
        mov     word [resume_ip], .c601
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x8001
        mov     cx, 0xffff
        idiv     cx
.c601:
        cmp     word [faulted], 1
        jne     fail
; case 602: idiv r16 0x7fff7fff / 0xffff -> #DE
        mov     ebp, 602
        mov     word [resume_ip], .c602
        mov     word [faulted], 0
        mov     ax, 0x7fff
        mov     dx, 0x7fff
        mov     cx, 0xffff
        idiv     cx
.c602:
        cmp     word [faulted], 1
        jne     fail
; case 603: idiv r16 0x80008001 / 0xffff -> #DE
        mov     ebp, 603
        mov     word [resume_ip], .c603
        mov     word [faulted], 0
        mov     ax, 0x8001
        mov     dx, 0x8000
        mov     cx, 0xffff
        idiv     cx
.c603:
        cmp     word [faulted], 1
        jne     fail
; case 604: idiv r16 0x7fff8000 / 0xffff -> #DE
        mov     ebp, 604
        mov     word [resume_ip], .c604
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x7fff
        mov     cx, 0xffff
        idiv     cx
.c604:
        cmp     word [faulted], 1
        jne     fail
; case 605: idiv r16 0x80008000 / 0xffff -> #DE
        mov     ebp, 605
        mov     word [resume_ip], .c605
        mov     word [faulted], 0
        mov     ax, 0x8000
        mov     dx, 0x8000
        mov     cx, 0xffff
        idiv     cx
.c605:
        cmp     word [faulted], 1
        jne     fail
; case 606: idiv r16 0x80007ffe / 0xffff -> #DE
        mov     ebp, 606
        mov     word [resume_ip], .c606
        mov     word [faulted], 0
        mov     ax, 0x7ffe
        mov     dx, 0x8000
        mov     cx, 0xffff
        idiv     cx
.c606:
        cmp     word [faulted], 1
        jne     fail
; case 607: idiv r16 0x7fff8002 / 0xffff -> #DE
        mov     ebp, 607
        mov     word [resume_ip], .c607
        mov     word [faulted], 0
        mov     ax, 0x8002
        mov     dx, 0x7fff
        mov     cx, 0xffff
        idiv     cx
.c607:
        cmp     word [faulted], 1
        jne     fail
; case 608: idiv r16 0xfffe0001 / 0xffff -> #DE
        mov     ebp, 608
        mov     word [resume_ip], .c608
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xfffe
        mov     cx, 0xffff
        idiv     cx
.c608:
        cmp     word [faulted], 1
        jne     fail
; case 609: idiv r16 0x1ffff / 0xffff -> #DE
        mov     ebp, 609
        mov     word [resume_ip], .c609
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x1
        mov     cx, 0xffff
        idiv     cx
.c609:
        cmp     word [faulted], 1
        jne     fail
; case 610: idiv r16 0xfffeffff / 0xffff -> #DE
        mov     ebp, 610
        mov     word [resume_ip], .c610
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xfffe
        mov     cx, 0xffff
        idiv     cx
.c610:
        cmp     word [faulted], 1
        jne     fail
; case 611: idiv r16 0x10001 / 0xffff -> #DE
        mov     ebp, 611
        mov     word [resume_ip], .c611
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0x1
        mov     cx, 0xffff
        idiv     cx
.c611:
        cmp     word [faulted], 1
        jne     fail
; case 612: idiv r16 0xffff0000 / 0xffff -> #DE
        mov     ebp, 612
        mov     word [resume_ip], .c612
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xffff
        mov     cx, 0xffff
        idiv     cx
.c612:
        cmp     word [faulted], 1
        jne     fail
; case 613: idiv r16 0x10000 / 0xffff -> #DE
        mov     ebp, 613
        mov     word [resume_ip], .c613
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x1
        mov     cx, 0xffff
        idiv     cx
.c613:
        cmp     word [faulted], 1
        jne     fail
; case 614: idiv r16 0xfffffffe / 0xffff -> q=0x2 r=0x0
        mov     ebp, 614
        mov     word [resume_ip], .c614
        mov     word [faulted], 0
        mov     ax, 0xfffe
        mov     dx, 0xffff
        mov     cx, 0xffff
        idiv     cx
.c614:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x2
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 615: idiv r16 0x2 / 0xffff -> q=0xfffe r=0x0
        mov     ebp, 615
        mov     word [resume_ip], .c615
        mov     word [faulted], 0
        mov     ax, 0x2
        mov     dx, 0x0
        mov     cx, 0xffff
        idiv     cx
.c615:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xfffe
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 616: idiv r16 0x100 / 0x100 -> q=0x1 r=0x0
        mov     ebp, 616
        mov     word [resume_ip], .c616
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     dx, 0x0
        mov     cx, 0x100
        idiv     cx
.c616:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 617: idiv r16 0xffffff00 / 0x100 -> q=0xffff r=0x0
        mov     ebp, 617
        mov     word [resume_ip], .c617
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     dx, 0xffff
        mov     cx, 0x100
        idiv     cx
.c617:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 618: idiv r16 0x1ff / 0x100 -> q=0x1 r=0xff
        mov     ebp, 618
        mov     word [resume_ip], .c618
        mov     word [faulted], 0
        mov     ax, 0x1ff
        mov     dx, 0x0
        mov     cx, 0x100
        idiv     cx
.c618:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x1
        jne     fail
        cmp     dx, 0xff
        jne     fail
; case 619: idiv r16 0xfffffe01 / 0x100 -> q=0xffff r=0xff01
        mov     ebp, 619
        mov     word [resume_ip], .c619
        mov     word [faulted], 0
        mov     ax, 0xfe01
        mov     dx, 0xffff
        mov     cx, 0x100
        idiv     cx
.c619:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0xffff
        jne     fail
        cmp     dx, 0xff01
        jne     fail
; case 620: idiv r16 0x7fff00 / 0x100 -> q=0x7fff r=0x0
        mov     ebp, 620
        mov     word [resume_ip], .c620
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     dx, 0x7f
        mov     cx, 0x100
        idiv     cx
.c620:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 621: idiv r16 0xff800100 / 0x100 -> q=0x8001 r=0x0
        mov     ebp, 621
        mov     word [resume_ip], .c621
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     dx, 0xff80
        mov     cx, 0x100
        idiv     cx
.c621:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 622: idiv r16 0x7fffff / 0x100 -> q=0x7fff r=0xff
        mov     ebp, 622
        mov     word [resume_ip], .c622
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0x7f
        mov     cx, 0x100
        idiv     cx
.c622:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x7fff
        jne     fail
        cmp     dx, 0xff
        jne     fail
; case 623: idiv r16 0xff800001 / 0x100 -> q=0x8001 r=0xff01
        mov     ebp, 623
        mov     word [resume_ip], .c623
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xff80
        mov     cx, 0x100
        idiv     cx
.c623:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8001
        jne     fail
        cmp     dx, 0xff01
        jne     fail
; case 624: idiv r16 0x800000 / 0x100 -> #DE
        mov     ebp, 624
        mov     word [resume_ip], .c624
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x80
        mov     cx, 0x100
        idiv     cx
.c624:
        cmp     word [faulted], 1
        jne     fail
; case 625: idiv r16 0xff800000 / 0x100 -> q=0x8000 r=0x0
        mov     ebp, 625
        mov     word [resume_ip], .c625
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xff80
        mov     cx, 0x100
        idiv     cx
.c625:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0x0
        jne     fail
; case 626: idiv r16 0x8000ff / 0x100 -> #DE
        mov     ebp, 626
        mov     word [resume_ip], .c626
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     dx, 0x80
        mov     cx, 0x100
        idiv     cx
.c626:
        cmp     word [faulted], 1
        jne     fail
; case 627: idiv r16 0xff7fff01 / 0x100 -> q=0x8000 r=0xff01
        mov     ebp, 627
        mov     word [resume_ip], .c627
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     dx, 0xff7f
        mov     cx, 0x100
        idiv     cx
.c627:
        cmp     word [faulted], 0
        jne     fail
        cmp     ax, 0x8000
        jne     fail
        cmp     dx, 0xff01
        jne     fail
; case 628: idiv r16 0xffff00 / 0x100 -> #DE
        mov     ebp, 628
        mov     word [resume_ip], .c628
        mov     word [faulted], 0
        mov     ax, 0xff00
        mov     dx, 0xff
        mov     cx, 0x100
        idiv     cx
.c628:
        cmp     word [faulted], 1
        jne     fail
; case 629: idiv r16 0xff000100 / 0x100 -> #DE
        mov     ebp, 629
        mov     word [resume_ip], .c629
        mov     word [faulted], 0
        mov     ax, 0x100
        mov     dx, 0xff00
        mov     cx, 0x100
        idiv     cx
.c629:
        cmp     word [faulted], 1
        jne     fail
; case 630: idiv r16 0xffffff / 0x100 -> #DE
        mov     ebp, 630
        mov     word [resume_ip], .c630
        mov     word [faulted], 0
        mov     ax, 0xffff
        mov     dx, 0xff
        mov     cx, 0x100
        idiv     cx
.c630:
        cmp     word [faulted], 1
        jne     fail
; case 631: idiv r16 0xff000001 / 0x100 -> #DE
        mov     ebp, 631
        mov     word [resume_ip], .c631
        mov     word [faulted], 0
        mov     ax, 0x1
        mov     dx, 0xff00
        mov     cx, 0x100
        idiv     cx
.c631:
        cmp     word [faulted], 1
        jne     fail
; case 632: idiv r16 0x1000000 / 0x100 -> #DE
        mov     ebp, 632
        mov     word [resume_ip], .c632
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0x100
        mov     cx, 0x100
        idiv     cx
.c632:
        cmp     word [faulted], 1
        jne     fail
; case 633: idiv r16 0xff000000 / 0x100 -> #DE
        mov     ebp, 633
        mov     word [resume_ip], .c633
        mov     word [faulted], 0
        mov     ax, 0x0
        mov     dx, 0xff00
        mov     cx, 0x100
        idiv     cx
.c633:
        cmp     word [faulted], 1
        jne     fail
; case 634: idiv r16 0x10000ff / 0x100 -> #DE
        mov     ebp, 634
        mov     word [resume_ip], .c634
        mov     word [faulted], 0
        mov     ax, 0xff
        mov     dx, 0x100
        mov     cx, 0x100
        idiv     cx
.c634:
        cmp     word [faulted], 1
        jne     fail
; case 635: idiv r16 0xfeffff01 / 0x100 -> #DE
        mov     ebp, 635
        mov     word [resume_ip], .c635
        mov     word [faulted], 0
        mov     ax, 0xff01
        mov     dx, 0xfeff
        mov     cx, 0x100
        idiv     cx
.c635:
        cmp     word [faulted], 1
        jne     fail
; case 636: div r32 0x1 / 0x0 -> #DE
        mov     ebp, 636
        mov     word [resume_ip], .c636
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x0
        mov     ecx, 0x0
        div     ecx
.c636:
        cmp     word [faulted], 1
        jne     fail
; case 637: div r32 0xffffffffffffffff / 0x0 -> #DE
        mov     ebp, 637
        mov     word [resume_ip], .c637
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        div     ecx
.c637:
        cmp     word [faulted], 1
        jne     fail
; case 638: div r32 0x7fffffff / 0x0 -> #DE
        mov     ebp, 638
        mov     word [resume_ip], .c638
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x0
        mov     ecx, 0x0
        div     ecx
.c638:
        cmp     word [faulted], 1
        jne     fail
; case 639: div r32 0xffffffff80000001 / 0x0 -> #DE
        mov     ebp, 639
        mov     word [resume_ip], .c639
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        div     ecx
.c639:
        cmp     word [faulted], 1
        jne     fail
; case 640: div r32 0x80000000 / 0x0 -> #DE
        mov     ebp, 640
        mov     word [resume_ip], .c640
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x0
        mov     ecx, 0x0
        div     ecx
.c640:
        cmp     word [faulted], 1
        jne     fail
; case 641: div r32 0xffffffff80000000 / 0x0 -> #DE
        mov     ebp, 641
        mov     word [resume_ip], .c641
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        div     ecx
.c641:
        cmp     word [faulted], 1
        jne     fail
; case 642: div r32 0xffffffff / 0x0 -> #DE
        mov     ebp, 642
        mov     word [resume_ip], .c642
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0x0
        div     ecx
.c642:
        cmp     word [faulted], 1
        jne     fail
; case 643: div r32 0xffffffff00000001 / 0x0 -> #DE
        mov     ebp, 643
        mov     word [resume_ip], .c643
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        div     ecx
.c643:
        cmp     word [faulted], 1
        jne     fail
; case 644: div r32 0x100000000 / 0x0 -> #DE
        mov     ebp, 644
        mov     word [resume_ip], .c644
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x1
        mov     ecx, 0x0
        div     ecx
.c644:
        cmp     word [faulted], 1
        jne     fail
; case 645: div r32 0xffffffff00000000 / 0x0 -> #DE
        mov     ebp, 645
        mov     word [resume_ip], .c645
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        div     ecx
.c645:
        cmp     word [faulted], 1
        jne     fail
; case 646: div r32 0x1 / 0x1 -> q=0x1 r=0x0
        mov     ebp, 646
        mov     word [resume_ip], .c646
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x0
        mov     ecx, 0x1
        div     ecx
.c646:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 647: div r32 0xffffffffffffffff / 0x1 -> #DE
        mov     ebp, 647
        mov     word [resume_ip], .c647
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        div     ecx
.c647:
        cmp     word [faulted], 1
        jne     fail
; case 648: div r32 0x7fffffff / 0x1 -> q=0x7fffffff r=0x0
        mov     ebp, 648
        mov     word [resume_ip], .c648
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x0
        mov     ecx, 0x1
        div     ecx
.c648:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 649: div r32 0xffffffff80000001 / 0x1 -> #DE
        mov     ebp, 649
        mov     word [resume_ip], .c649
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        div     ecx
.c649:
        cmp     word [faulted], 1
        jne     fail
; case 650: div r32 0x80000000 / 0x1 -> q=0x80000000 r=0x0
        mov     ebp, 650
        mov     word [resume_ip], .c650
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x0
        mov     ecx, 0x1
        div     ecx
.c650:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 651: div r32 0xffffffff80000000 / 0x1 -> #DE
        mov     ebp, 651
        mov     word [resume_ip], .c651
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        div     ecx
.c651:
        cmp     word [faulted], 1
        jne     fail
; case 652: div r32 0xffffffff / 0x1 -> q=0xffffffff r=0x0
        mov     ebp, 652
        mov     word [resume_ip], .c652
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0x1
        div     ecx
.c652:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 653: div r32 0xffffffff00000001 / 0x1 -> #DE
        mov     ebp, 653
        mov     word [resume_ip], .c653
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        div     ecx
.c653:
        cmp     word [faulted], 1
        jne     fail
; case 654: div r32 0x100000000 / 0x1 -> #DE
        mov     ebp, 654
        mov     word [resume_ip], .c654
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x1
        mov     ecx, 0x1
        div     ecx
.c654:
        cmp     word [faulted], 1
        jne     fail
; case 655: div r32 0xffffffff00000000 / 0x1 -> #DE
        mov     ebp, 655
        mov     word [resume_ip], .c655
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        div     ecx
.c655:
        cmp     word [faulted], 1
        jne     fail
; case 656: div r32 0x2 / 0x2 -> q=0x1 r=0x0
        mov     ebp, 656
        mov     word [resume_ip], .c656
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0x0
        mov     ecx, 0x2
        div     ecx
.c656:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 657: div r32 0xfffffffffffffffe / 0x2 -> #DE
        mov     ebp, 657
        mov     word [resume_ip], .c657
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        div     ecx
.c657:
        cmp     word [faulted], 1
        jne     fail
; case 658: div r32 0x3 / 0x2 -> q=0x1 r=0x1
        mov     ebp, 658
        mov     word [resume_ip], .c658
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0x0
        mov     ecx, 0x2
        div     ecx
.c658:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 659: div r32 0xfffffffffffffffd / 0x2 -> #DE
        mov     ebp, 659
        mov     word [resume_ip], .c659
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        div     ecx
.c659:
        cmp     word [faulted], 1
        jne     fail
; case 660: div r32 0xfffffffe / 0x2 -> q=0x7fffffff r=0x0
        mov     ebp, 660
        mov     word [resume_ip], .c660
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x0
        mov     ecx, 0x2
        div     ecx
.c660:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 661: div r32 0xffffffff00000002 / 0x2 -> #DE
        mov     ebp, 661
        mov     word [resume_ip], .c661
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        div     ecx
.c661:
        cmp     word [faulted], 1
        jne     fail
; case 662: div r32 0xffffffff / 0x2 -> q=0x7fffffff r=0x1
        mov     ebp, 662
        mov     word [resume_ip], .c662
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0x2
        div     ecx
.c662:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 663: div r32 0xffffffff00000001 / 0x2 -> #DE
        mov     ebp, 663
        mov     word [resume_ip], .c663
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        div     ecx
.c663:
        cmp     word [faulted], 1
        jne     fail
; case 664: div r32 0x100000000 / 0x2 -> q=0x80000000 r=0x0
        mov     ebp, 664
        mov     word [resume_ip], .c664
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x1
        mov     ecx, 0x2
        div     ecx
.c664:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 665: div r32 0xffffffff00000000 / 0x2 -> #DE
        mov     ebp, 665
        mov     word [resume_ip], .c665
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        div     ecx
.c665:
        cmp     word [faulted], 1
        jne     fail
; case 666: div r32 0x100000001 / 0x2 -> q=0x80000000 r=0x1
        mov     ebp, 666
        mov     word [resume_ip], .c666
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x1
        mov     ecx, 0x2
        div     ecx
.c666:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 667: div r32 0xfffffffeffffffff / 0x2 -> #DE
        mov     ebp, 667
        mov     word [resume_ip], .c667
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffe
        mov     ecx, 0x2
        div     ecx
.c667:
        cmp     word [faulted], 1
        jne     fail
; case 668: div r32 0x1fffffffe / 0x2 -> q=0xffffffff r=0x0
        mov     ebp, 668
        mov     word [resume_ip], .c668
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x1
        mov     ecx, 0x2
        div     ecx
.c668:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 669: div r32 0xfffffffe00000002 / 0x2 -> #DE
        mov     ebp, 669
        mov     word [resume_ip], .c669
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xfffffffe
        mov     ecx, 0x2
        div     ecx
.c669:
        cmp     word [faulted], 1
        jne     fail
; case 670: div r32 0x1ffffffff / 0x2 -> q=0xffffffff r=0x1
        mov     ebp, 670
        mov     word [resume_ip], .c670
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x1
        mov     ecx, 0x2
        div     ecx
.c670:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 671: div r32 0xfffffffe00000001 / 0x2 -> #DE
        mov     ebp, 671
        mov     word [resume_ip], .c671
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xfffffffe
        mov     ecx, 0x2
        div     ecx
.c671:
        cmp     word [faulted], 1
        jne     fail
; case 672: div r32 0x200000000 / 0x2 -> #DE
        mov     ebp, 672
        mov     word [resume_ip], .c672
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x2
        mov     ecx, 0x2
        div     ecx
.c672:
        cmp     word [faulted], 1
        jne     fail
; case 673: div r32 0xfffffffe00000000 / 0x2 -> #DE
        mov     ebp, 673
        mov     word [resume_ip], .c673
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xfffffffe
        mov     ecx, 0x2
        div     ecx
.c673:
        cmp     word [faulted], 1
        jne     fail
; case 674: div r32 0x200000001 / 0x2 -> #DE
        mov     ebp, 674
        mov     word [resume_ip], .c674
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x2
        mov     ecx, 0x2
        div     ecx
.c674:
        cmp     word [faulted], 1
        jne     fail
; case 675: div r32 0xfffffffdffffffff / 0x2 -> #DE
        mov     ebp, 675
        mov     word [resume_ip], .c675
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffd
        mov     ecx, 0x2
        div     ecx
.c675:
        cmp     word [faulted], 1
        jne     fail
; case 676: div r32 0x3 / 0x3 -> q=0x1 r=0x0
        mov     ebp, 676
        mov     word [resume_ip], .c676
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0x0
        mov     ecx, 0x3
        div     ecx
.c676:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 677: div r32 0xfffffffffffffffd / 0x3 -> #DE
        mov     ebp, 677
        mov     word [resume_ip], .c677
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0xffffffff
        mov     ecx, 0x3
        div     ecx
.c677:
        cmp     word [faulted], 1
        jne     fail
; case 678: div r32 0x5 / 0x3 -> q=0x1 r=0x2
        mov     ebp, 678
        mov     word [resume_ip], .c678
        mov     word [faulted], 0
        mov     eax, 0x5
        mov     edx, 0x0
        mov     ecx, 0x3
        div     ecx
.c678:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 679: div r32 0xfffffffffffffffb / 0x3 -> #DE
        mov     ebp, 679
        mov     word [resume_ip], .c679
        mov     word [faulted], 0
        mov     eax, 0xfffffffb
        mov     edx, 0xffffffff
        mov     ecx, 0x3
        div     ecx
.c679:
        cmp     word [faulted], 1
        jne     fail
; case 680: div r32 0x17ffffffd / 0x3 -> q=0x7fffffff r=0x0
        mov     ebp, 680
        mov     word [resume_ip], .c680
        mov     word [faulted], 0
        mov     eax, 0x7ffffffd
        mov     edx, 0x1
        mov     ecx, 0x3
        div     ecx
.c680:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 681: div r32 0xfffffffe80000003 / 0x3 -> #DE
        mov     ebp, 681
        mov     word [resume_ip], .c681
        mov     word [faulted], 0
        mov     eax, 0x80000003
        mov     edx, 0xfffffffe
        mov     ecx, 0x3
        div     ecx
.c681:
        cmp     word [faulted], 1
        jne     fail
; case 682: div r32 0x17fffffff / 0x3 -> q=0x7fffffff r=0x2
        mov     ebp, 682
        mov     word [resume_ip], .c682
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x1
        mov     ecx, 0x3
        div     ecx
.c682:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 683: div r32 0xfffffffe80000001 / 0x3 -> #DE
        mov     ebp, 683
        mov     word [resume_ip], .c683
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xfffffffe
        mov     ecx, 0x3
        div     ecx
.c683:
        cmp     word [faulted], 1
        jne     fail
; case 684: div r32 0x180000000 / 0x3 -> q=0x80000000 r=0x0
        mov     ebp, 684
        mov     word [resume_ip], .c684
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x1
        mov     ecx, 0x3
        div     ecx
.c684:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 685: div r32 0xfffffffe80000000 / 0x3 -> #DE
        mov     ebp, 685
        mov     word [resume_ip], .c685
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xfffffffe
        mov     ecx, 0x3
        div     ecx
.c685:
        cmp     word [faulted], 1
        jne     fail
; case 686: div r32 0x180000002 / 0x3 -> q=0x80000000 r=0x2
        mov     ebp, 686
        mov     word [resume_ip], .c686
        mov     word [faulted], 0
        mov     eax, 0x80000002
        mov     edx, 0x1
        mov     ecx, 0x3
        div     ecx
.c686:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 687: div r32 0xfffffffe7ffffffe / 0x3 -> #DE
        mov     ebp, 687
        mov     word [resume_ip], .c687
        mov     word [faulted], 0
        mov     eax, 0x7ffffffe
        mov     edx, 0xfffffffe
        mov     ecx, 0x3
        div     ecx
.c687:
        cmp     word [faulted], 1
        jne     fail
; case 688: div r32 0x2fffffffd / 0x3 -> q=0xffffffff r=0x0
        mov     ebp, 688
        mov     word [resume_ip], .c688
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0x2
        mov     ecx, 0x3
        div     ecx
.c688:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 689: div r32 0xfffffffd00000003 / 0x3 -> #DE
        mov     ebp, 689
        mov     word [resume_ip], .c689
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0xfffffffd
        mov     ecx, 0x3
        div     ecx
.c689:
        cmp     word [faulted], 1
        jne     fail
; case 690: div r32 0x2ffffffff / 0x3 -> q=0xffffffff r=0x2
        mov     ebp, 690
        mov     word [resume_ip], .c690
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x2
        mov     ecx, 0x3
        div     ecx
.c690:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 691: div r32 0xfffffffd00000001 / 0x3 -> #DE
        mov     ebp, 691
        mov     word [resume_ip], .c691
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xfffffffd
        mov     ecx, 0x3
        div     ecx
.c691:
        cmp     word [faulted], 1
        jne     fail
; case 692: div r32 0x300000000 / 0x3 -> #DE
        mov     ebp, 692
        mov     word [resume_ip], .c692
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x3
        mov     ecx, 0x3
        div     ecx
.c692:
        cmp     word [faulted], 1
        jne     fail
; case 693: div r32 0xfffffffd00000000 / 0x3 -> #DE
        mov     ebp, 693
        mov     word [resume_ip], .c693
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xfffffffd
        mov     ecx, 0x3
        div     ecx
.c693:
        cmp     word [faulted], 1
        jne     fail
; case 694: div r32 0x300000002 / 0x3 -> #DE
        mov     ebp, 694
        mov     word [resume_ip], .c694
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0x3
        mov     ecx, 0x3
        div     ecx
.c694:
        cmp     word [faulted], 1
        jne     fail
; case 695: div r32 0xfffffffcfffffffe / 0x3 -> #DE
        mov     ebp, 695
        mov     word [resume_ip], .c695
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0xfffffffc
        mov     ecx, 0x3
        div     ecx
.c695:
        cmp     word [faulted], 1
        jne     fail
; case 696: div r32 0x7fffffff / 0x7fffffff -> q=0x1 r=0x0
        mov     ebp, 696
        mov     word [resume_ip], .c696
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x0
        mov     ecx, 0x7fffffff
        div     ecx
.c696:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 697: div r32 0xffffffff80000001 / 0x7fffffff -> #DE
        mov     ebp, 697
        mov     word [resume_ip], .c697
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xffffffff
        mov     ecx, 0x7fffffff
        div     ecx
.c697:
        cmp     word [faulted], 1
        jne     fail
; case 698: div r32 0xfffffffd / 0x7fffffff -> q=0x1 r=0x7ffffffe
        mov     ebp, 698
        mov     word [resume_ip], .c698
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0x0
        mov     ecx, 0x7fffffff
        div     ecx
.c698:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x7ffffffe
        jne     fail
; case 699: div r32 0xffffffff00000003 / 0x7fffffff -> #DE
        mov     ebp, 699
        mov     word [resume_ip], .c699
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0xffffffff
        mov     ecx, 0x7fffffff
        div     ecx
.c699:
        cmp     word [faulted], 1
        jne     fail
; case 700: div r32 0x3fffffff00000001 / 0x7fffffff -> q=0x7fffffff r=0x0
        mov     ebp, 700
        mov     word [resume_ip], .c700
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x3fffffff
        mov     ecx, 0x7fffffff
        div     ecx
.c700:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 701: div r32 0xc0000000ffffffff / 0x7fffffff -> #DE
        mov     ebp, 701
        mov     word [resume_ip], .c701
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xc0000000
        mov     ecx, 0x7fffffff
        div     ecx
.c701:
        cmp     word [faulted], 1
        jne     fail
; case 702: div r32 0x3fffffff7fffffff / 0x7fffffff -> q=0x7fffffff r=0x7ffffffe
        mov     ebp, 702
        mov     word [resume_ip], .c702
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x3fffffff
        mov     ecx, 0x7fffffff
        div     ecx
.c702:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x7ffffffe
        jne     fail
; case 703: div r32 0xc000000080000001 / 0x7fffffff -> #DE
        mov     ebp, 703
        mov     word [resume_ip], .c703
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xc0000000
        mov     ecx, 0x7fffffff
        div     ecx
.c703:
        cmp     word [faulted], 1
        jne     fail
; case 704: div r32 0x3fffffff80000000 / 0x7fffffff -> q=0x80000000 r=0x0
        mov     ebp, 704
        mov     word [resume_ip], .c704
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x3fffffff
        mov     ecx, 0x7fffffff
        div     ecx
.c704:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 705: div r32 0xc000000080000000 / 0x7fffffff -> #DE
        mov     ebp, 705
        mov     word [resume_ip], .c705
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xc0000000
        mov     ecx, 0x7fffffff
        div     ecx
.c705:
        cmp     word [faulted], 1
        jne     fail
; case 706: div r32 0x3ffffffffffffffe / 0x7fffffff -> q=0x80000000 r=0x7ffffffe
        mov     ebp, 706
        mov     word [resume_ip], .c706
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x3fffffff
        mov     ecx, 0x7fffffff
        div     ecx
.c706:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x7ffffffe
        jne     fail
; case 707: div r32 0xc000000000000002 / 0x7fffffff -> #DE
        mov     ebp, 707
        mov     word [resume_ip], .c707
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xc0000000
        mov     ecx, 0x7fffffff
        div     ecx
.c707:
        cmp     word [faulted], 1
        jne     fail
; case 708: div r32 0x7ffffffe80000001 / 0x7fffffff -> q=0xffffffff r=0x0
        mov     ebp, 708
        mov     word [resume_ip], .c708
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x7ffffffe
        mov     ecx, 0x7fffffff
        div     ecx
.c708:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 709: div r32 0x800000017fffffff / 0x7fffffff -> #DE
        mov     ebp, 709
        mov     word [resume_ip], .c709
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x80000001
        mov     ecx, 0x7fffffff
        div     ecx
.c709:
        cmp     word [faulted], 1
        jne     fail
; case 710: div r32 0x7ffffffeffffffff / 0x7fffffff -> q=0xffffffff r=0x7ffffffe
        mov     ebp, 710
        mov     word [resume_ip], .c710
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x7ffffffe
        mov     ecx, 0x7fffffff
        div     ecx
.c710:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x7ffffffe
        jne     fail
; case 711: div r32 0x8000000100000001 / 0x7fffffff -> #DE
        mov     ebp, 711
        mov     word [resume_ip], .c711
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x80000001
        mov     ecx, 0x7fffffff
        div     ecx
.c711:
        cmp     word [faulted], 1
        jne     fail
; case 712: div r32 0x7fffffff00000000 / 0x7fffffff -> #DE
        mov     ebp, 712
        mov     word [resume_ip], .c712
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x7fffffff
        mov     ecx, 0x7fffffff
        div     ecx
.c712:
        cmp     word [faulted], 1
        jne     fail
; case 713: div r32 0x8000000100000000 / 0x7fffffff -> #DE
        mov     ebp, 713
        mov     word [resume_ip], .c713
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x80000001
        mov     ecx, 0x7fffffff
        div     ecx
.c713:
        cmp     word [faulted], 1
        jne     fail
; case 714: div r32 0x7fffffff7ffffffe / 0x7fffffff -> #DE
        mov     ebp, 714
        mov     word [resume_ip], .c714
        mov     word [faulted], 0
        mov     eax, 0x7ffffffe
        mov     edx, 0x7fffffff
        mov     ecx, 0x7fffffff
        div     ecx
.c714:
        cmp     word [faulted], 1
        jne     fail
; case 715: div r32 0x8000000080000002 / 0x7fffffff -> #DE
        mov     ebp, 715
        mov     word [resume_ip], .c715
        mov     word [faulted], 0
        mov     eax, 0x80000002
        mov     edx, 0x80000000
        mov     ecx, 0x7fffffff
        div     ecx
.c715:
        cmp     word [faulted], 1
        jne     fail
; case 716: div r32 0x80000000 / 0x80000000 -> q=0x1 r=0x0
        mov     ebp, 716
        mov     word [resume_ip], .c716
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x0
        mov     ecx, 0x80000000
        div     ecx
.c716:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 717: div r32 0xffffffff80000000 / 0x80000000 -> #DE
        mov     ebp, 717
        mov     word [resume_ip], .c717
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xffffffff
        mov     ecx, 0x80000000
        div     ecx
.c717:
        cmp     word [faulted], 1
        jne     fail
; case 718: div r32 0xffffffff / 0x80000000 -> q=0x1 r=0x7fffffff
        mov     ebp, 718
        mov     word [resume_ip], .c718
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0x80000000
        div     ecx
.c718:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x7fffffff
        jne     fail
; case 719: div r32 0xffffffff00000001 / 0x80000000 -> #DE
        mov     ebp, 719
        mov     word [resume_ip], .c719
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0x80000000
        div     ecx
.c719:
        cmp     word [faulted], 1
        jne     fail
; case 720: div r32 0x3fffffff80000000 / 0x80000000 -> q=0x7fffffff r=0x0
        mov     ebp, 720
        mov     word [resume_ip], .c720
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x3fffffff
        mov     ecx, 0x80000000
        div     ecx
.c720:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 721: div r32 0xc000000080000000 / 0x80000000 -> #DE
        mov     ebp, 721
        mov     word [resume_ip], .c721
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xc0000000
        mov     ecx, 0x80000000
        div     ecx
.c721:
        cmp     word [faulted], 1
        jne     fail
; case 722: div r32 0x3fffffffffffffff / 0x80000000 -> q=0x7fffffff r=0x7fffffff
        mov     ebp, 722
        mov     word [resume_ip], .c722
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x3fffffff
        mov     ecx, 0x80000000
        div     ecx
.c722:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x7fffffff
        jne     fail
; case 723: div r32 0xc000000000000001 / 0x80000000 -> #DE
        mov     ebp, 723
        mov     word [resume_ip], .c723
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xc0000000
        mov     ecx, 0x80000000
        div     ecx
.c723:
        cmp     word [faulted], 1
        jne     fail
; case 724: div r32 0x4000000000000000 / 0x80000000 -> q=0x80000000 r=0x0
        mov     ebp, 724
        mov     word [resume_ip], .c724
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x40000000
        mov     ecx, 0x80000000
        div     ecx
.c724:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 725: div r32 0xc000000000000000 / 0x80000000 -> #DE
        mov     ebp, 725
        mov     word [resume_ip], .c725
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xc0000000
        mov     ecx, 0x80000000
        div     ecx
.c725:
        cmp     word [faulted], 1
        jne     fail
; case 726: div r32 0x400000007fffffff / 0x80000000 -> q=0x80000000 r=0x7fffffff
        mov     ebp, 726
        mov     word [resume_ip], .c726
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x40000000
        mov     ecx, 0x80000000
        div     ecx
.c726:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x7fffffff
        jne     fail
; case 727: div r32 0xbfffffff80000001 / 0x80000000 -> #DE
        mov     ebp, 727
        mov     word [resume_ip], .c727
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xbfffffff
        mov     ecx, 0x80000000
        div     ecx
.c727:
        cmp     word [faulted], 1
        jne     fail
; case 728: div r32 0x7fffffff80000000 / 0x80000000 -> q=0xffffffff r=0x0
        mov     ebp, 728
        mov     word [resume_ip], .c728
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000000
        div     ecx
.c728:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 729: div r32 0x8000000080000000 / 0x80000000 -> #DE
        mov     ebp, 729
        mov     word [resume_ip], .c729
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x80000000
        mov     ecx, 0x80000000
        div     ecx
.c729:
        cmp     word [faulted], 1
        jne     fail
; case 730: div r32 0x7fffffffffffffff / 0x80000000 -> q=0xffffffff r=0x7fffffff
        mov     ebp, 730
        mov     word [resume_ip], .c730
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000000
        div     ecx
.c730:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x7fffffff
        jne     fail
; case 731: div r32 0x8000000000000001 / 0x80000000 -> #DE
        mov     ebp, 731
        mov     word [resume_ip], .c731
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x80000000
        mov     ecx, 0x80000000
        div     ecx
.c731:
        cmp     word [faulted], 1
        jne     fail
; case 732: div r32 0x8000000000000000 / 0x80000000 -> #DE
        mov     ebp, 732
        mov     word [resume_ip], .c732
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x80000000
        mov     ecx, 0x80000000
        div     ecx
.c732:
        cmp     word [faulted], 1
        jne     fail
; case 733: div r32 0x800000007fffffff / 0x80000000 -> #DE
        mov     ebp, 733
        mov     word [resume_ip], .c733
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x80000000
        mov     ecx, 0x80000000
        div     ecx
.c733:
        cmp     word [faulted], 1
        jne     fail
; case 734: div r32 0x7fffffff80000001 / 0x80000000 -> q=0xffffffff r=0x1
        mov     ebp, 734
        mov     word [resume_ip], .c734
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000000
        div     ecx
.c734:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 735: div r32 0x80000001 / 0x80000001 -> q=0x1 r=0x0
        mov     ebp, 735
        mov     word [resume_ip], .c735
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x0
        mov     ecx, 0x80000001
        div     ecx
.c735:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 736: div r32 0xffffffff7fffffff / 0x80000001 -> #DE
        mov     ebp, 736
        mov     word [resume_ip], .c736
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0xffffffff
        mov     ecx, 0x80000001
        div     ecx
.c736:
        cmp     word [faulted], 1
        jne     fail
; case 737: div r32 0x100000001 / 0x80000001 -> q=0x1 r=0x80000000
        mov     ebp, 737
        mov     word [resume_ip], .c737
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x1
        mov     ecx, 0x80000001
        div     ecx
.c737:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x80000000
        jne     fail
; case 738: div r32 0xfffffffeffffffff / 0x80000001 -> #DE
        mov     ebp, 738
        mov     word [resume_ip], .c738
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffe
        mov     ecx, 0x80000001
        div     ecx
.c738:
        cmp     word [faulted], 1
        jne     fail
; case 739: div r32 0x3fffffffffffffff / 0x80000001 -> q=0x7fffffff r=0x0
        mov     ebp, 739
        mov     word [resume_ip], .c739
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x3fffffff
        mov     ecx, 0x80000001
        div     ecx
.c739:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 740: div r32 0xc000000000000001 / 0x80000001 -> #DE
        mov     ebp, 740
        mov     word [resume_ip], .c740
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xc0000000
        mov     ecx, 0x80000001
        div     ecx
.c740:
        cmp     word [faulted], 1
        jne     fail
; case 741: div r32 0x400000007fffffff / 0x80000001 -> q=0x7fffffff r=0x80000000
        mov     ebp, 741
        mov     word [resume_ip], .c741
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x40000000
        mov     ecx, 0x80000001
        div     ecx
.c741:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x80000000
        jne     fail
; case 742: div r32 0xbfffffff80000001 / 0x80000001 -> #DE
        mov     ebp, 742
        mov     word [resume_ip], .c742
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xbfffffff
        mov     ecx, 0x80000001
        div     ecx
.c742:
        cmp     word [faulted], 1
        jne     fail
; case 743: div r32 0x4000000080000000 / 0x80000001 -> q=0x80000000 r=0x0
        mov     ebp, 743
        mov     word [resume_ip], .c743
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x40000000
        mov     ecx, 0x80000001
        div     ecx
.c743:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 744: div r32 0xbfffffff80000000 / 0x80000001 -> #DE
        mov     ebp, 744
        mov     word [resume_ip], .c744
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xbfffffff
        mov     ecx, 0x80000001
        div     ecx
.c744:
        cmp     word [faulted], 1
        jne     fail
; case 745: div r32 0x4000000100000000 / 0x80000001 -> q=0x80000000 r=0x80000000
        mov     ebp, 745
        mov     word [resume_ip], .c745
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x40000001
        mov     ecx, 0x80000001
        div     ecx
.c745:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x80000000
        jne     fail
; case 746: div r32 0xbfffffff00000000 / 0x80000001 -> #DE
        mov     ebp, 746
        mov     word [resume_ip], .c746
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xbfffffff
        mov     ecx, 0x80000001
        div     ecx
.c746:
        cmp     word [faulted], 1
        jne     fail
; case 747: div r32 0x800000007fffffff / 0x80000001 -> q=0xffffffff r=0x0
        mov     ebp, 747
        mov     word [resume_ip], .c747
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x80000000
        mov     ecx, 0x80000001
        div     ecx
.c747:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 748: div r32 0x7fffffff80000001 / 0x80000001 -> q=0xfffffffd r=0x4
        mov     ebp, 748
        mov     word [resume_ip], .c748
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000001
        div     ecx
.c748:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xfffffffd
        jne     fail
        cmp     edx, 0x4
        jne     fail
; case 749: div r32 0x80000000ffffffff / 0x80000001 -> q=0xffffffff r=0x80000000
        mov     ebp, 749
        mov     word [resume_ip], .c749
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x80000000
        mov     ecx, 0x80000001
        div     ecx
.c749:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x80000000
        jne     fail
; case 750: div r32 0x7fffffff00000001 / 0x80000001 -> q=0xfffffffc r=0x5
        mov     ebp, 750
        mov     word [resume_ip], .c750
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000001
        div     ecx
.c750:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xfffffffc
        jne     fail
        cmp     edx, 0x5
        jne     fail
; case 751: div r32 0x8000000100000000 / 0x80000001 -> #DE
        mov     ebp, 751
        mov     word [resume_ip], .c751
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x80000001
        mov     ecx, 0x80000001
        div     ecx
.c751:
        cmp     word [faulted], 1
        jne     fail
; case 752: div r32 0x7fffffff00000000 / 0x80000001 -> q=0xfffffffc r=0x4
        mov     ebp, 752
        mov     word [resume_ip], .c752
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000001
        div     ecx
.c752:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xfffffffc
        jne     fail
        cmp     edx, 0x4
        jne     fail
; case 753: div r32 0x8000000180000000 / 0x80000001 -> #DE
        mov     ebp, 753
        mov     word [resume_ip], .c753
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x80000001
        mov     ecx, 0x80000001
        div     ecx
.c753:
        cmp     word [faulted], 1
        jne     fail
; case 754: div r32 0x7ffffffe80000000 / 0x80000001 -> q=0xfffffffb r=0x5
        mov     ebp, 754
        mov     word [resume_ip], .c754
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x7ffffffe
        mov     ecx, 0x80000001
        div     ecx
.c754:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xfffffffb
        jne     fail
        cmp     edx, 0x5
        jne     fail
; case 755: div r32 0xfffffffe / 0xfffffffe -> q=0x1 r=0x0
        mov     ebp, 755
        mov     word [resume_ip], .c755
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x0
        mov     ecx, 0xfffffffe
        div     ecx
.c755:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 756: div r32 0xffffffff00000002 / 0xfffffffe -> #DE
        mov     ebp, 756
        mov     word [resume_ip], .c756
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xffffffff
        mov     ecx, 0xfffffffe
        div     ecx
.c756:
        cmp     word [faulted], 1
        jne     fail
; case 757: div r32 0x1fffffffb / 0xfffffffe -> q=0x1 r=0xfffffffd
        mov     ebp, 757
        mov     word [resume_ip], .c757
        mov     word [faulted], 0
        mov     eax, 0xfffffffb
        mov     edx, 0x1
        mov     ecx, 0xfffffffe
        div     ecx
.c757:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0xfffffffd
        jne     fail
; case 758: div r32 0xfffffffe00000005 / 0xfffffffe -> #DE
        mov     ebp, 758
        mov     word [resume_ip], .c758
        mov     word [faulted], 0
        mov     eax, 0x5
        mov     edx, 0xfffffffe
        mov     ecx, 0xfffffffe
        div     ecx
.c758:
        cmp     word [faulted], 1
        jne     fail
; case 759: div r32 0x7ffffffe00000002 / 0xfffffffe -> q=0x7fffffff r=0x0
        mov     ebp, 759
        mov     word [resume_ip], .c759
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0x7ffffffe
        mov     ecx, 0xfffffffe
        div     ecx
.c759:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 760: div r32 0x80000001fffffffe / 0xfffffffe -> q=0x80000003 r=0x4
        mov     ebp, 760
        mov     word [resume_ip], .c760
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x80000001
        mov     ecx, 0xfffffffe
        div     ecx
.c760:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000003
        jne     fail
        cmp     edx, 0x4
        jne     fail
; case 761: div r32 0x7ffffffeffffffff / 0xfffffffe -> q=0x7fffffff r=0xfffffffd
        mov     ebp, 761
        mov     word [resume_ip], .c761
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x7ffffffe
        mov     ecx, 0xfffffffe
        div     ecx
.c761:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0xfffffffd
        jne     fail
; case 762: div r32 0x8000000100000001 / 0xfffffffe -> q=0x80000002 r=0x5
        mov     ebp, 762
        mov     word [resume_ip], .c762
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x80000001
        mov     ecx, 0xfffffffe
        div     ecx
.c762:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000002
        jne     fail
        cmp     edx, 0x5
        jne     fail
; case 763: div r32 0x7fffffff00000000 / 0xfffffffe -> q=0x80000000 r=0x0
        mov     ebp, 763
        mov     word [resume_ip], .c763
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x7fffffff
        mov     ecx, 0xfffffffe
        div     ecx
.c763:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 764: div r32 0x8000000100000000 / 0xfffffffe -> q=0x80000002 r=0x4
        mov     ebp, 764
        mov     word [resume_ip], .c764
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x80000001
        mov     ecx, 0xfffffffe
        div     ecx
.c764:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000002
        jne     fail
        cmp     edx, 0x4
        jne     fail
; case 765: div r32 0x7ffffffffffffffd / 0xfffffffe -> q=0x80000000 r=0xfffffffd
        mov     ebp, 765
        mov     word [resume_ip], .c765
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0x7fffffff
        mov     ecx, 0xfffffffe
        div     ecx
.c765:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0xfffffffd
        jne     fail
; case 766: div r32 0x8000000000000003 / 0xfffffffe -> q=0x80000001 r=0x5
        mov     ebp, 766
        mov     word [resume_ip], .c766
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0x80000000
        mov     ecx, 0xfffffffe
        div     ecx
.c766:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x5
        jne     fail
; case 767: div r32 0xfffffffd00000002 / 0xfffffffe -> q=0xffffffff r=0x0
        mov     ebp, 767
        mov     word [resume_ip], .c767
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xfffffffd
        mov     ecx, 0xfffffffe
        div     ecx
.c767:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 768: div r32 0x2fffffffe / 0xfffffffe -> q=0x3 r=0x4
        mov     ebp, 768
        mov     word [resume_ip], .c768
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x2
        mov     ecx, 0xfffffffe
        div     ecx
.c768:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x3
        jne     fail
        cmp     edx, 0x4
        jne     fail
; case 769: div r32 0xfffffffdffffffff / 0xfffffffe -> q=0xffffffff r=0xfffffffd
        mov     ebp, 769
        mov     word [resume_ip], .c769
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffd
        mov     ecx, 0xfffffffe
        div     ecx
.c769:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0xfffffffd
        jne     fail
; case 770: div r32 0x200000001 / 0xfffffffe -> q=0x2 r=0x5
        mov     ebp, 770
        mov     word [resume_ip], .c770
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x2
        mov     ecx, 0xfffffffe
        div     ecx
.c770:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x2
        jne     fail
        cmp     edx, 0x5
        jne     fail
; case 771: div r32 0xfffffffe00000000 / 0xfffffffe -> #DE
        mov     ebp, 771
        mov     word [resume_ip], .c771
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xfffffffe
        mov     ecx, 0xfffffffe
        div     ecx
.c771:
        cmp     word [faulted], 1
        jne     fail
; case 772: div r32 0x200000000 / 0xfffffffe -> q=0x2 r=0x4
        mov     ebp, 772
        mov     word [resume_ip], .c772
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x2
        mov     ecx, 0xfffffffe
        div     ecx
.c772:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x2
        jne     fail
        cmp     edx, 0x4
        jne     fail
; case 773: div r32 0xfffffffefffffffd / 0xfffffffe -> #DE
        mov     ebp, 773
        mov     word [resume_ip], .c773
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0xfffffffe
        mov     ecx, 0xfffffffe
        div     ecx
.c773:
        cmp     word [faulted], 1
        jne     fail
; case 774: div r32 0x100000003 / 0xfffffffe -> q=0x1 r=0x5
        mov     ebp, 774
        mov     word [resume_ip], .c774
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0x1
        mov     ecx, 0xfffffffe
        div     ecx
.c774:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x5
        jne     fail
; case 775: div r32 0xffffffff / 0xffffffff -> q=0x1 r=0x0
        mov     ebp, 775
        mov     word [resume_ip], .c775
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0xffffffff
        div     ecx
.c775:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 776: div r32 0xffffffff00000001 / 0xffffffff -> #DE
        mov     ebp, 776
        mov     word [resume_ip], .c776
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0xffffffff
        div     ecx
.c776:
        cmp     word [faulted], 1
        jne     fail
; case 777: div r32 0x1fffffffd / 0xffffffff -> q=0x1 r=0xfffffffe
        mov     ebp, 777
        mov     word [resume_ip], .c777
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0x1
        mov     ecx, 0xffffffff
        div     ecx
.c777:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0xfffffffe
        jne     fail
; case 778: div r32 0xfffffffe00000003 / 0xffffffff -> q=0xffffffff r=0x2
        mov     ebp, 778
        mov     word [resume_ip], .c778
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0xfffffffe
        mov     ecx, 0xffffffff
        div     ecx
.c778:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 779: div r32 0x7ffffffe80000001 / 0xffffffff -> q=0x7fffffff r=0x0
        mov     ebp, 779
        mov     word [resume_ip], .c779
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x7ffffffe
        mov     ecx, 0xffffffff
        div     ecx
.c779:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 780: div r32 0x800000017fffffff / 0xffffffff -> q=0x80000002 r=0x1
        mov     ebp, 780
        mov     word [resume_ip], .c780
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x80000001
        mov     ecx, 0xffffffff
        div     ecx
.c780:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000002
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 781: div r32 0x7fffffff7fffffff / 0xffffffff -> q=0x7fffffff r=0xfffffffe
        mov     ebp, 781
        mov     word [resume_ip], .c781
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x7fffffff
        mov     ecx, 0xffffffff
        div     ecx
.c781:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0xfffffffe
        jne     fail
; case 782: div r32 0x8000000080000001 / 0xffffffff -> q=0x80000001 r=0x2
        mov     ebp, 782
        mov     word [resume_ip], .c782
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x80000000
        mov     ecx, 0xffffffff
        div     ecx
.c782:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 783: div r32 0x7fffffff80000000 / 0xffffffff -> q=0x80000000 r=0x0
        mov     ebp, 783
        mov     word [resume_ip], .c783
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x7fffffff
        mov     ecx, 0xffffffff
        div     ecx
.c783:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 784: div r32 0x8000000080000000 / 0xffffffff -> q=0x80000001 r=0x1
        mov     ebp, 784
        mov     word [resume_ip], .c784
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x80000000
        mov     ecx, 0xffffffff
        div     ecx
.c784:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 785: div r32 0x800000007ffffffe / 0xffffffff -> q=0x80000000 r=0xfffffffe
        mov     ebp, 785
        mov     word [resume_ip], .c785
        mov     word [faulted], 0
        mov     eax, 0x7ffffffe
        mov     edx, 0x80000000
        mov     ecx, 0xffffffff
        div     ecx
.c785:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0xfffffffe
        jne     fail
; case 786: div r32 0x7fffffff80000002 / 0xffffffff -> q=0x80000000 r=0x2
        mov     ebp, 786
        mov     word [resume_ip], .c786
        mov     word [faulted], 0
        mov     eax, 0x80000002
        mov     edx, 0x7fffffff
        mov     ecx, 0xffffffff
        div     ecx
.c786:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 787: div r32 0xfffffffe00000001 / 0xffffffff -> q=0xffffffff r=0x0
        mov     ebp, 787
        mov     word [resume_ip], .c787
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xfffffffe
        mov     ecx, 0xffffffff
        div     ecx
.c787:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 788: div r32 0x1ffffffff / 0xffffffff -> q=0x2 r=0x1
        mov     ebp, 788
        mov     word [resume_ip], .c788
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x1
        mov     ecx, 0xffffffff
        div     ecx
.c788:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x2
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 789: div r32 0xfffffffeffffffff / 0xffffffff -> q=0xffffffff r=0xfffffffe
        mov     ebp, 789
        mov     word [resume_ip], .c789
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffe
        mov     ecx, 0xffffffff
        div     ecx
.c789:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0xfffffffe
        jne     fail
; case 790: div r32 0x100000001 / 0xffffffff -> q=0x1 r=0x2
        mov     ebp, 790
        mov     word [resume_ip], .c790
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x1
        mov     ecx, 0xffffffff
        div     ecx
.c790:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 791: div r32 0xffffffff00000000 / 0xffffffff -> #DE
        mov     ebp, 791
        mov     word [resume_ip], .c791
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffffffff
        mov     ecx, 0xffffffff
        div     ecx
.c791:
        cmp     word [faulted], 1
        jne     fail
; case 792: div r32 0x100000000 / 0xffffffff -> q=0x1 r=0x1
        mov     ebp, 792
        mov     word [resume_ip], .c792
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x1
        mov     ecx, 0xffffffff
        div     ecx
.c792:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 793: div r32 0xfffffffffffffffe / 0xffffffff -> #DE
        mov     ebp, 793
        mov     word [resume_ip], .c793
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0xffffffff
        mov     ecx, 0xffffffff
        div     ecx
.c793:
        cmp     word [faulted], 1
        jne     fail
; case 794: div r32 0x2 / 0xffffffff -> q=0x0 r=0x2
        mov     ebp, 794
        mov     word [resume_ip], .c794
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0x0
        mov     ecx, 0xffffffff
        div     ecx
.c794:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x0
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 795: div r32 0x10000 / 0x10000 -> q=0x1 r=0x0
        mov     ebp, 795
        mov     word [resume_ip], .c795
        mov     word [faulted], 0
        mov     eax, 0x10000
        mov     edx, 0x0
        mov     ecx, 0x10000
        div     ecx
.c795:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 796: div r32 0xffffffffffff0000 / 0x10000 -> #DE
        mov     ebp, 796
        mov     word [resume_ip], .c796
        mov     word [faulted], 0
        mov     eax, 0xffff0000
        mov     edx, 0xffffffff
        mov     ecx, 0x10000
        div     ecx
.c796:
        cmp     word [faulted], 1
        jne     fail
; case 797: div r32 0x1ffff / 0x10000 -> q=0x1 r=0xffff
        mov     ebp, 797
        mov     word [resume_ip], .c797
        mov     word [faulted], 0
        mov     eax, 0x1ffff
        mov     edx, 0x0
        mov     ecx, 0x10000
        div     ecx
.c797:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0xffff
        jne     fail
; case 798: div r32 0xfffffffffffe0001 / 0x10000 -> #DE
        mov     ebp, 798
        mov     word [resume_ip], .c798
        mov     word [faulted], 0
        mov     eax, 0xfffe0001
        mov     edx, 0xffffffff
        mov     ecx, 0x10000
        div     ecx
.c798:
        cmp     word [faulted], 1
        jne     fail
; case 799: div r32 0x7fffffff0000 / 0x10000 -> q=0x7fffffff r=0x0
        mov     ebp, 799
        mov     word [resume_ip], .c799
        mov     word [faulted], 0
        mov     eax, 0xffff0000
        mov     edx, 0x7fff
        mov     ecx, 0x10000
        div     ecx
.c799:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 800: div r32 0xffff800000010000 / 0x10000 -> #DE
        mov     ebp, 800
        mov     word [resume_ip], .c800
        mov     word [faulted], 0
        mov     eax, 0x10000
        mov     edx, 0xffff8000
        mov     ecx, 0x10000
        div     ecx
.c800:
        cmp     word [faulted], 1
        jne     fail
; case 801: div r32 0x7fffffffffff / 0x10000 -> q=0x7fffffff r=0xffff
        mov     ebp, 801
        mov     word [resume_ip], .c801
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x7fff
        mov     ecx, 0x10000
        div     ecx
.c801:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0xffff
        jne     fail
; case 802: div r32 0xffff800000000001 / 0x10000 -> #DE
        mov     ebp, 802
        mov     word [resume_ip], .c802
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffff8000
        mov     ecx, 0x10000
        div     ecx
.c802:
        cmp     word [faulted], 1
        jne     fail
; case 803: div r32 0x800000000000 / 0x10000 -> q=0x80000000 r=0x0
        mov     ebp, 803
        mov     word [resume_ip], .c803
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x8000
        mov     ecx, 0x10000
        div     ecx
.c803:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 804: div r32 0xffff800000000000 / 0x10000 -> #DE
        mov     ebp, 804
        mov     word [resume_ip], .c804
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffff8000
        mov     ecx, 0x10000
        div     ecx
.c804:
        cmp     word [faulted], 1
        jne     fail
; case 805: div r32 0x80000000ffff / 0x10000 -> q=0x80000000 r=0xffff
        mov     ebp, 805
        mov     word [resume_ip], .c805
        mov     word [faulted], 0
        mov     eax, 0xffff
        mov     edx, 0x8000
        mov     ecx, 0x10000
        div     ecx
.c805:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0xffff
        jne     fail
; case 806: div r32 0xffff7fffffff0001 / 0x10000 -> #DE
        mov     ebp, 806
        mov     word [resume_ip], .c806
        mov     word [faulted], 0
        mov     eax, 0xffff0001
        mov     edx, 0xffff7fff
        mov     ecx, 0x10000
        div     ecx
.c806:
        cmp     word [faulted], 1
        jne     fail
; case 807: div r32 0xffffffff0000 / 0x10000 -> q=0xffffffff r=0x0
        mov     ebp, 807
        mov     word [resume_ip], .c807
        mov     word [faulted], 0
        mov     eax, 0xffff0000
        mov     edx, 0xffff
        mov     ecx, 0x10000
        div     ecx
.c807:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 808: div r32 0xffff000000010000 / 0x10000 -> #DE
        mov     ebp, 808
        mov     word [resume_ip], .c808
        mov     word [faulted], 0
        mov     eax, 0x10000
        mov     edx, 0xffff0000
        mov     ecx, 0x10000
        div     ecx
.c808:
        cmp     word [faulted], 1
        jne     fail
; case 809: div r32 0xffffffffffff / 0x10000 -> q=0xffffffff r=0xffff
        mov     ebp, 809
        mov     word [resume_ip], .c809
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xffff
        mov     ecx, 0x10000
        div     ecx
.c809:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0xffff
        jne     fail
; case 810: div r32 0xffff000000000001 / 0x10000 -> #DE
        mov     ebp, 810
        mov     word [resume_ip], .c810
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffff0000
        mov     ecx, 0x10000
        div     ecx
.c810:
        cmp     word [faulted], 1
        jne     fail
; case 811: div r32 0x1000000000000 / 0x10000 -> #DE
        mov     ebp, 811
        mov     word [resume_ip], .c811
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x10000
        mov     ecx, 0x10000
        div     ecx
.c811:
        cmp     word [faulted], 1
        jne     fail
; case 812: div r32 0xffff000000000000 / 0x10000 -> #DE
        mov     ebp, 812
        mov     word [resume_ip], .c812
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffff0000
        mov     ecx, 0x10000
        div     ecx
.c812:
        cmp     word [faulted], 1
        jne     fail
; case 813: div r32 0x100000000ffff / 0x10000 -> #DE
        mov     ebp, 813
        mov     word [resume_ip], .c813
        mov     word [faulted], 0
        mov     eax, 0xffff
        mov     edx, 0x10000
        mov     ecx, 0x10000
        div     ecx
.c813:
        cmp     word [faulted], 1
        jne     fail
; case 814: div r32 0xfffeffffffff0001 / 0x10000 -> #DE
        mov     ebp, 814
        mov     word [resume_ip], .c814
        mov     word [faulted], 0
        mov     eax, 0xffff0001
        mov     edx, 0xfffeffff
        mov     ecx, 0x10000
        div     ecx
.c814:
        cmp     word [faulted], 1
        jne     fail
; case 815: idiv r32 0x1 / 0x0 -> #DE
        mov     ebp, 815
        mov     word [resume_ip], .c815
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x0
        mov     ecx, 0x0
        idiv     ecx
.c815:
        cmp     word [faulted], 1
        jne     fail
; case 816: idiv r32 0xffffffffffffffff / 0x0 -> #DE
        mov     ebp, 816
        mov     word [resume_ip], .c816
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        idiv     ecx
.c816:
        cmp     word [faulted], 1
        jne     fail
; case 817: idiv r32 0x7fffffff / 0x0 -> #DE
        mov     ebp, 817
        mov     word [resume_ip], .c817
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x0
        mov     ecx, 0x0
        idiv     ecx
.c817:
        cmp     word [faulted], 1
        jne     fail
; case 818: idiv r32 0xffffffff80000001 / 0x0 -> #DE
        mov     ebp, 818
        mov     word [resume_ip], .c818
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        idiv     ecx
.c818:
        cmp     word [faulted], 1
        jne     fail
; case 819: idiv r32 0x80000000 / 0x0 -> #DE
        mov     ebp, 819
        mov     word [resume_ip], .c819
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x0
        mov     ecx, 0x0
        idiv     ecx
.c819:
        cmp     word [faulted], 1
        jne     fail
; case 820: idiv r32 0xffffffff80000000 / 0x0 -> #DE
        mov     ebp, 820
        mov     word [resume_ip], .c820
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        idiv     ecx
.c820:
        cmp     word [faulted], 1
        jne     fail
; case 821: idiv r32 0xffffffff / 0x0 -> #DE
        mov     ebp, 821
        mov     word [resume_ip], .c821
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0x0
        idiv     ecx
.c821:
        cmp     word [faulted], 1
        jne     fail
; case 822: idiv r32 0xffffffff00000001 / 0x0 -> #DE
        mov     ebp, 822
        mov     word [resume_ip], .c822
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        idiv     ecx
.c822:
        cmp     word [faulted], 1
        jne     fail
; case 823: idiv r32 0x100000000 / 0x0 -> #DE
        mov     ebp, 823
        mov     word [resume_ip], .c823
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x1
        mov     ecx, 0x0
        idiv     ecx
.c823:
        cmp     word [faulted], 1
        jne     fail
; case 824: idiv r32 0xffffffff00000000 / 0x0 -> #DE
        mov     ebp, 824
        mov     word [resume_ip], .c824
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffffffff
        mov     ecx, 0x0
        idiv     ecx
.c824:
        cmp     word [faulted], 1
        jne     fail
; case 825: idiv r32 0x1 / 0x1 -> q=0x1 r=0x0
        mov     ebp, 825
        mov     word [resume_ip], .c825
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x0
        mov     ecx, 0x1
        idiv     ecx
.c825:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 826: idiv r32 0xffffffffffffffff / 0x1 -> q=0xffffffff r=0x0
        mov     ebp, 826
        mov     word [resume_ip], .c826
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        idiv     ecx
.c826:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 827: idiv r32 0x7fffffff / 0x1 -> q=0x7fffffff r=0x0
        mov     ebp, 827
        mov     word [resume_ip], .c827
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x0
        mov     ecx, 0x1
        idiv     ecx
.c827:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 828: idiv r32 0xffffffff80000001 / 0x1 -> q=0x80000001 r=0x0
        mov     ebp, 828
        mov     word [resume_ip], .c828
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        idiv     ecx
.c828:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 829: idiv r32 0x80000000 / 0x1 -> #DE
        mov     ebp, 829
        mov     word [resume_ip], .c829
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x0
        mov     ecx, 0x1
        idiv     ecx
.c829:
        cmp     word [faulted], 1
        jne     fail
; case 830: idiv r32 0xffffffff80000000 / 0x1 -> q=0x80000000 r=0x0
        mov     ebp, 830
        mov     word [resume_ip], .c830
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        idiv     ecx
.c830:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 831: idiv r32 0xffffffff / 0x1 -> #DE
        mov     ebp, 831
        mov     word [resume_ip], .c831
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0x1
        idiv     ecx
.c831:
        cmp     word [faulted], 1
        jne     fail
; case 832: idiv r32 0xffffffff00000001 / 0x1 -> #DE
        mov     ebp, 832
        mov     word [resume_ip], .c832
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        idiv     ecx
.c832:
        cmp     word [faulted], 1
        jne     fail
; case 833: idiv r32 0x100000000 / 0x1 -> #DE
        mov     ebp, 833
        mov     word [resume_ip], .c833
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x1
        mov     ecx, 0x1
        idiv     ecx
.c833:
        cmp     word [faulted], 1
        jne     fail
; case 834: idiv r32 0xffffffff00000000 / 0x1 -> #DE
        mov     ebp, 834
        mov     word [resume_ip], .c834
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffffffff
        mov     ecx, 0x1
        idiv     ecx
.c834:
        cmp     word [faulted], 1
        jne     fail
; case 835: idiv r32 0x2 / 0x2 -> q=0x1 r=0x0
        mov     ebp, 835
        mov     word [resume_ip], .c835
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0x0
        mov     ecx, 0x2
        idiv     ecx
.c835:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 836: idiv r32 0xfffffffffffffffe / 0x2 -> q=0xffffffff r=0x0
        mov     ebp, 836
        mov     word [resume_ip], .c836
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        idiv     ecx
.c836:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 837: idiv r32 0x3 / 0x2 -> q=0x1 r=0x1
        mov     ebp, 837
        mov     word [resume_ip], .c837
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0x0
        mov     ecx, 0x2
        idiv     ecx
.c837:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 838: idiv r32 0xfffffffffffffffd / 0x2 -> q=0xffffffff r=0xffffffff
        mov     ebp, 838
        mov     word [resume_ip], .c838
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        idiv     ecx
.c838:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0xffffffff
        jne     fail
; case 839: idiv r32 0xfffffffe / 0x2 -> q=0x7fffffff r=0x0
        mov     ebp, 839
        mov     word [resume_ip], .c839
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x0
        mov     ecx, 0x2
        idiv     ecx
.c839:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 840: idiv r32 0xffffffff00000002 / 0x2 -> q=0x80000001 r=0x0
        mov     ebp, 840
        mov     word [resume_ip], .c840
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        idiv     ecx
.c840:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 841: idiv r32 0xffffffff / 0x2 -> q=0x7fffffff r=0x1
        mov     ebp, 841
        mov     word [resume_ip], .c841
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0x2
        idiv     ecx
.c841:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 842: idiv r32 0xffffffff00000001 / 0x2 -> q=0x80000001 r=0xffffffff
        mov     ebp, 842
        mov     word [resume_ip], .c842
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        idiv     ecx
.c842:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0xffffffff
        jne     fail
; case 843: idiv r32 0x100000000 / 0x2 -> #DE
        mov     ebp, 843
        mov     word [resume_ip], .c843
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x1
        mov     ecx, 0x2
        idiv     ecx
.c843:
        cmp     word [faulted], 1
        jne     fail
; case 844: idiv r32 0xffffffff00000000 / 0x2 -> q=0x80000000 r=0x0
        mov     ebp, 844
        mov     word [resume_ip], .c844
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffffffff
        mov     ecx, 0x2
        idiv     ecx
.c844:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 845: idiv r32 0x100000001 / 0x2 -> #DE
        mov     ebp, 845
        mov     word [resume_ip], .c845
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x1
        mov     ecx, 0x2
        idiv     ecx
.c845:
        cmp     word [faulted], 1
        jne     fail
; case 846: idiv r32 0xfffffffeffffffff / 0x2 -> q=0x80000000 r=0xffffffff
        mov     ebp, 846
        mov     word [resume_ip], .c846
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffe
        mov     ecx, 0x2
        idiv     ecx
.c846:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0xffffffff
        jne     fail
; case 847: idiv r32 0x1fffffffe / 0x2 -> #DE
        mov     ebp, 847
        mov     word [resume_ip], .c847
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x1
        mov     ecx, 0x2
        idiv     ecx
.c847:
        cmp     word [faulted], 1
        jne     fail
; case 848: idiv r32 0xfffffffe00000002 / 0x2 -> #DE
        mov     ebp, 848
        mov     word [resume_ip], .c848
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xfffffffe
        mov     ecx, 0x2
        idiv     ecx
.c848:
        cmp     word [faulted], 1
        jne     fail
; case 849: idiv r32 0x1ffffffff / 0x2 -> #DE
        mov     ebp, 849
        mov     word [resume_ip], .c849
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x1
        mov     ecx, 0x2
        idiv     ecx
.c849:
        cmp     word [faulted], 1
        jne     fail
; case 850: idiv r32 0xfffffffe00000001 / 0x2 -> #DE
        mov     ebp, 850
        mov     word [resume_ip], .c850
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xfffffffe
        mov     ecx, 0x2
        idiv     ecx
.c850:
        cmp     word [faulted], 1
        jne     fail
; case 851: idiv r32 0x200000000 / 0x2 -> #DE
        mov     ebp, 851
        mov     word [resume_ip], .c851
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x2
        mov     ecx, 0x2
        idiv     ecx
.c851:
        cmp     word [faulted], 1
        jne     fail
; case 852: idiv r32 0xfffffffe00000000 / 0x2 -> #DE
        mov     ebp, 852
        mov     word [resume_ip], .c852
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xfffffffe
        mov     ecx, 0x2
        idiv     ecx
.c852:
        cmp     word [faulted], 1
        jne     fail
; case 853: idiv r32 0x200000001 / 0x2 -> #DE
        mov     ebp, 853
        mov     word [resume_ip], .c853
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x2
        mov     ecx, 0x2
        idiv     ecx
.c853:
        cmp     word [faulted], 1
        jne     fail
; case 854: idiv r32 0xfffffffdffffffff / 0x2 -> #DE
        mov     ebp, 854
        mov     word [resume_ip], .c854
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffd
        mov     ecx, 0x2
        idiv     ecx
.c854:
        cmp     word [faulted], 1
        jne     fail
; case 855: idiv r32 0x3 / 0x3 -> q=0x1 r=0x0
        mov     ebp, 855
        mov     word [resume_ip], .c855
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0x0
        mov     ecx, 0x3
        idiv     ecx
.c855:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 856: idiv r32 0xfffffffffffffffd / 0x3 -> q=0xffffffff r=0x0
        mov     ebp, 856
        mov     word [resume_ip], .c856
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0xffffffff
        mov     ecx, 0x3
        idiv     ecx
.c856:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 857: idiv r32 0x5 / 0x3 -> q=0x1 r=0x2
        mov     ebp, 857
        mov     word [resume_ip], .c857
        mov     word [faulted], 0
        mov     eax, 0x5
        mov     edx, 0x0
        mov     ecx, 0x3
        idiv     ecx
.c857:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 858: idiv r32 0xfffffffffffffffb / 0x3 -> q=0xffffffff r=0xfffffffe
        mov     ebp, 858
        mov     word [resume_ip], .c858
        mov     word [faulted], 0
        mov     eax, 0xfffffffb
        mov     edx, 0xffffffff
        mov     ecx, 0x3
        idiv     ecx
.c858:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0xfffffffe
        jne     fail
; case 859: idiv r32 0x17ffffffd / 0x3 -> q=0x7fffffff r=0x0
        mov     ebp, 859
        mov     word [resume_ip], .c859
        mov     word [faulted], 0
        mov     eax, 0x7ffffffd
        mov     edx, 0x1
        mov     ecx, 0x3
        idiv     ecx
.c859:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 860: idiv r32 0xfffffffe80000003 / 0x3 -> q=0x80000001 r=0x0
        mov     ebp, 860
        mov     word [resume_ip], .c860
        mov     word [faulted], 0
        mov     eax, 0x80000003
        mov     edx, 0xfffffffe
        mov     ecx, 0x3
        idiv     ecx
.c860:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 861: idiv r32 0x17fffffff / 0x3 -> q=0x7fffffff r=0x2
        mov     ebp, 861
        mov     word [resume_ip], .c861
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x1
        mov     ecx, 0x3
        idiv     ecx
.c861:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 862: idiv r32 0xfffffffe80000001 / 0x3 -> q=0x80000001 r=0xfffffffe
        mov     ebp, 862
        mov     word [resume_ip], .c862
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xfffffffe
        mov     ecx, 0x3
        idiv     ecx
.c862:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0xfffffffe
        jne     fail
; case 863: idiv r32 0x180000000 / 0x3 -> #DE
        mov     ebp, 863
        mov     word [resume_ip], .c863
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x1
        mov     ecx, 0x3
        idiv     ecx
.c863:
        cmp     word [faulted], 1
        jne     fail
; case 864: idiv r32 0xfffffffe80000000 / 0x3 -> q=0x80000000 r=0x0
        mov     ebp, 864
        mov     word [resume_ip], .c864
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xfffffffe
        mov     ecx, 0x3
        idiv     ecx
.c864:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 865: idiv r32 0x180000002 / 0x3 -> #DE
        mov     ebp, 865
        mov     word [resume_ip], .c865
        mov     word [faulted], 0
        mov     eax, 0x80000002
        mov     edx, 0x1
        mov     ecx, 0x3
        idiv     ecx
.c865:
        cmp     word [faulted], 1
        jne     fail
; case 866: idiv r32 0xfffffffe7ffffffe / 0x3 -> q=0x80000000 r=0xfffffffe
        mov     ebp, 866
        mov     word [resume_ip], .c866
        mov     word [faulted], 0
        mov     eax, 0x7ffffffe
        mov     edx, 0xfffffffe
        mov     ecx, 0x3
        idiv     ecx
.c866:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0xfffffffe
        jne     fail
; case 867: idiv r32 0x2fffffffd / 0x3 -> #DE
        mov     ebp, 867
        mov     word [resume_ip], .c867
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0x2
        mov     ecx, 0x3
        idiv     ecx
.c867:
        cmp     word [faulted], 1
        jne     fail
; case 868: idiv r32 0xfffffffd00000003 / 0x3 -> #DE
        mov     ebp, 868
        mov     word [resume_ip], .c868
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0xfffffffd
        mov     ecx, 0x3
        idiv     ecx
.c868:
        cmp     word [faulted], 1
        jne     fail
; case 869: idiv r32 0x2ffffffff / 0x3 -> #DE
        mov     ebp, 869
        mov     word [resume_ip], .c869
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x2
        mov     ecx, 0x3
        idiv     ecx
.c869:
        cmp     word [faulted], 1
        jne     fail
; case 870: idiv r32 0xfffffffd00000001 / 0x3 -> #DE
        mov     ebp, 870
        mov     word [resume_ip], .c870
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xfffffffd
        mov     ecx, 0x3
        idiv     ecx
.c870:
        cmp     word [faulted], 1
        jne     fail
; case 871: idiv r32 0x300000000 / 0x3 -> #DE
        mov     ebp, 871
        mov     word [resume_ip], .c871
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x3
        mov     ecx, 0x3
        idiv     ecx
.c871:
        cmp     word [faulted], 1
        jne     fail
; case 872: idiv r32 0xfffffffd00000000 / 0x3 -> #DE
        mov     ebp, 872
        mov     word [resume_ip], .c872
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xfffffffd
        mov     ecx, 0x3
        idiv     ecx
.c872:
        cmp     word [faulted], 1
        jne     fail
; case 873: idiv r32 0x300000002 / 0x3 -> #DE
        mov     ebp, 873
        mov     word [resume_ip], .c873
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0x3
        mov     ecx, 0x3
        idiv     ecx
.c873:
        cmp     word [faulted], 1
        jne     fail
; case 874: idiv r32 0xfffffffcfffffffe / 0x3 -> #DE
        mov     ebp, 874
        mov     word [resume_ip], .c874
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0xfffffffc
        mov     ecx, 0x3
        idiv     ecx
.c874:
        cmp     word [faulted], 1
        jne     fail
; case 875: idiv r32 0x7fffffff / 0x7fffffff -> q=0x1 r=0x0
        mov     ebp, 875
        mov     word [resume_ip], .c875
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x0
        mov     ecx, 0x7fffffff
        idiv     ecx
.c875:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 876: idiv r32 0xffffffff80000001 / 0x7fffffff -> q=0xffffffff r=0x0
        mov     ebp, 876
        mov     word [resume_ip], .c876
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xffffffff
        mov     ecx, 0x7fffffff
        idiv     ecx
.c876:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 877: idiv r32 0xfffffffd / 0x7fffffff -> q=0x1 r=0x7ffffffe
        mov     ebp, 877
        mov     word [resume_ip], .c877
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0x0
        mov     ecx, 0x7fffffff
        idiv     ecx
.c877:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x7ffffffe
        jne     fail
; case 878: idiv r32 0xffffffff00000003 / 0x7fffffff -> q=0xffffffff r=0x80000002
        mov     ebp, 878
        mov     word [resume_ip], .c878
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0xffffffff
        mov     ecx, 0x7fffffff
        idiv     ecx
.c878:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x80000002
        jne     fail
; case 879: idiv r32 0x3fffffff00000001 / 0x7fffffff -> q=0x7fffffff r=0x0
        mov     ebp, 879
        mov     word [resume_ip], .c879
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x3fffffff
        mov     ecx, 0x7fffffff
        idiv     ecx
.c879:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 880: idiv r32 0xc0000000ffffffff / 0x7fffffff -> q=0x80000001 r=0x0
        mov     ebp, 880
        mov     word [resume_ip], .c880
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xc0000000
        mov     ecx, 0x7fffffff
        idiv     ecx
.c880:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 881: idiv r32 0x3fffffff7fffffff / 0x7fffffff -> q=0x7fffffff r=0x7ffffffe
        mov     ebp, 881
        mov     word [resume_ip], .c881
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x3fffffff
        mov     ecx, 0x7fffffff
        idiv     ecx
.c881:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x7ffffffe
        jne     fail
; case 882: idiv r32 0xc000000080000001 / 0x7fffffff -> q=0x80000001 r=0x80000002
        mov     ebp, 882
        mov     word [resume_ip], .c882
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xc0000000
        mov     ecx, 0x7fffffff
        idiv     ecx
.c882:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x80000002
        jne     fail
; case 883: idiv r32 0x3fffffff80000000 / 0x7fffffff -> #DE
        mov     ebp, 883
        mov     word [resume_ip], .c883
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x3fffffff
        mov     ecx, 0x7fffffff
        idiv     ecx
.c883:
        cmp     word [faulted], 1
        jne     fail
; case 884: idiv r32 0xc000000080000000 / 0x7fffffff -> q=0x80000000 r=0x0
        mov     ebp, 884
        mov     word [resume_ip], .c884
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xc0000000
        mov     ecx, 0x7fffffff
        idiv     ecx
.c884:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 885: idiv r32 0x3ffffffffffffffe / 0x7fffffff -> #DE
        mov     ebp, 885
        mov     word [resume_ip], .c885
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x3fffffff
        mov     ecx, 0x7fffffff
        idiv     ecx
.c885:
        cmp     word [faulted], 1
        jne     fail
; case 886: idiv r32 0xc000000000000002 / 0x7fffffff -> q=0x80000000 r=0x80000002
        mov     ebp, 886
        mov     word [resume_ip], .c886
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xc0000000
        mov     ecx, 0x7fffffff
        idiv     ecx
.c886:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x80000002
        jne     fail
; case 887: idiv r32 0x7ffffffe80000001 / 0x7fffffff -> #DE
        mov     ebp, 887
        mov     word [resume_ip], .c887
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x7ffffffe
        mov     ecx, 0x7fffffff
        idiv     ecx
.c887:
        cmp     word [faulted], 1
        jne     fail
; case 888: idiv r32 0x800000017fffffff / 0x7fffffff -> #DE
        mov     ebp, 888
        mov     word [resume_ip], .c888
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x80000001
        mov     ecx, 0x7fffffff
        idiv     ecx
.c888:
        cmp     word [faulted], 1
        jne     fail
; case 889: idiv r32 0x7ffffffeffffffff / 0x7fffffff -> #DE
        mov     ebp, 889
        mov     word [resume_ip], .c889
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x7ffffffe
        mov     ecx, 0x7fffffff
        idiv     ecx
.c889:
        cmp     word [faulted], 1
        jne     fail
; case 890: idiv r32 0x8000000100000001 / 0x7fffffff -> #DE
        mov     ebp, 890
        mov     word [resume_ip], .c890
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x80000001
        mov     ecx, 0x7fffffff
        idiv     ecx
.c890:
        cmp     word [faulted], 1
        jne     fail
; case 891: idiv r32 0x7fffffff00000000 / 0x7fffffff -> #DE
        mov     ebp, 891
        mov     word [resume_ip], .c891
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x7fffffff
        mov     ecx, 0x7fffffff
        idiv     ecx
.c891:
        cmp     word [faulted], 1
        jne     fail
; case 892: idiv r32 0x8000000100000000 / 0x7fffffff -> #DE
        mov     ebp, 892
        mov     word [resume_ip], .c892
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x80000001
        mov     ecx, 0x7fffffff
        idiv     ecx
.c892:
        cmp     word [faulted], 1
        jne     fail
; case 893: idiv r32 0x7fffffff7ffffffe / 0x7fffffff -> #DE
        mov     ebp, 893
        mov     word [resume_ip], .c893
        mov     word [faulted], 0
        mov     eax, 0x7ffffffe
        mov     edx, 0x7fffffff
        mov     ecx, 0x7fffffff
        idiv     ecx
.c893:
        cmp     word [faulted], 1
        jne     fail
; case 894: idiv r32 0x8000000080000002 / 0x7fffffff -> #DE
        mov     ebp, 894
        mov     word [resume_ip], .c894
        mov     word [faulted], 0
        mov     eax, 0x80000002
        mov     edx, 0x80000000
        mov     ecx, 0x7fffffff
        idiv     ecx
.c894:
        cmp     word [faulted], 1
        jne     fail
; case 895: idiv r32 0x80000000 / 0x80000000 -> q=0xffffffff r=0x0
        mov     ebp, 895
        mov     word [resume_ip], .c895
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x0
        mov     ecx, 0x80000000
        idiv     ecx
.c895:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 896: idiv r32 0xffffffff80000000 / 0x80000000 -> q=0x1 r=0x0
        mov     ebp, 896
        mov     word [resume_ip], .c896
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xffffffff
        mov     ecx, 0x80000000
        idiv     ecx
.c896:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 897: idiv r32 0xffffffff / 0x80000000 -> q=0xffffffff r=0x7fffffff
        mov     ebp, 897
        mov     word [resume_ip], .c897
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0x80000000
        idiv     ecx
.c897:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x7fffffff
        jne     fail
; case 898: idiv r32 0xffffffff00000001 / 0x80000000 -> q=0x1 r=0x80000001
        mov     ebp, 898
        mov     word [resume_ip], .c898
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0x80000000
        idiv     ecx
.c898:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x80000001
        jne     fail
; case 899: idiv r32 0x3fffffff80000000 / 0x80000000 -> q=0x80000001 r=0x0
        mov     ebp, 899
        mov     word [resume_ip], .c899
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x3fffffff
        mov     ecx, 0x80000000
        idiv     ecx
.c899:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 900: idiv r32 0xc000000080000000 / 0x80000000 -> q=0x7fffffff r=0x0
        mov     ebp, 900
        mov     word [resume_ip], .c900
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xc0000000
        mov     ecx, 0x80000000
        idiv     ecx
.c900:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 901: idiv r32 0x3fffffffffffffff / 0x80000000 -> q=0x80000001 r=0x7fffffff
        mov     ebp, 901
        mov     word [resume_ip], .c901
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x3fffffff
        mov     ecx, 0x80000000
        idiv     ecx
.c901:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x7fffffff
        jne     fail
; case 902: idiv r32 0xc000000000000001 / 0x80000000 -> q=0x7fffffff r=0x80000001
        mov     ebp, 902
        mov     word [resume_ip], .c902
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xc0000000
        mov     ecx, 0x80000000
        idiv     ecx
.c902:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x80000001
        jne     fail
; case 903: idiv r32 0x4000000000000000 / 0x80000000 -> q=0x80000000 r=0x0
        mov     ebp, 903
        mov     word [resume_ip], .c903
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x40000000
        mov     ecx, 0x80000000
        idiv     ecx
.c903:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 904: idiv r32 0xc000000000000000 / 0x80000000 -> #DE
        mov     ebp, 904
        mov     word [resume_ip], .c904
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xc0000000
        mov     ecx, 0x80000000
        idiv     ecx
.c904:
        cmp     word [faulted], 1
        jne     fail
; case 905: idiv r32 0x400000007fffffff / 0x80000000 -> q=0x80000000 r=0x7fffffff
        mov     ebp, 905
        mov     word [resume_ip], .c905
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x40000000
        mov     ecx, 0x80000000
        idiv     ecx
.c905:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x7fffffff
        jne     fail
; case 906: idiv r32 0xbfffffff80000001 / 0x80000000 -> #DE
        mov     ebp, 906
        mov     word [resume_ip], .c906
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xbfffffff
        mov     ecx, 0x80000000
        idiv     ecx
.c906:
        cmp     word [faulted], 1
        jne     fail
; case 907: idiv r32 0x7fffffff80000000 / 0x80000000 -> #DE
        mov     ebp, 907
        mov     word [resume_ip], .c907
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000000
        idiv     ecx
.c907:
        cmp     word [faulted], 1
        jne     fail
; case 908: idiv r32 0x8000000080000000 / 0x80000000 -> #DE
        mov     ebp, 908
        mov     word [resume_ip], .c908
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x80000000
        mov     ecx, 0x80000000
        idiv     ecx
.c908:
        cmp     word [faulted], 1
        jne     fail
; case 909: idiv r32 0x7fffffffffffffff / 0x80000000 -> #DE
        mov     ebp, 909
        mov     word [resume_ip], .c909
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000000
        idiv     ecx
.c909:
        cmp     word [faulted], 1
        jne     fail
; case 910: idiv r32 0x8000000000000001 / 0x80000000 -> #DE
        mov     ebp, 910
        mov     word [resume_ip], .c910
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x80000000
        mov     ecx, 0x80000000
        idiv     ecx
.c910:
        cmp     word [faulted], 1
        jne     fail
; case 911: idiv r32 0x8000000000000000 / 0x80000000 -> #DE
        mov     ebp, 911
        mov     word [resume_ip], .c911
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x80000000
        mov     ecx, 0x80000000
        idiv     ecx
.c911:
        cmp     word [faulted], 1
        jne     fail
; case 912: idiv r32 0x800000007fffffff / 0x80000000 -> #DE
        mov     ebp, 912
        mov     word [resume_ip], .c912
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x80000000
        mov     ecx, 0x80000000
        idiv     ecx
.c912:
        cmp     word [faulted], 1
        jne     fail
; case 913: idiv r32 0x7fffffff80000001 / 0x80000000 -> #DE
        mov     ebp, 913
        mov     word [resume_ip], .c913
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000000
        idiv     ecx
.c913:
        cmp     word [faulted], 1
        jne     fail
; case 914: idiv r32 0x80000001 / 0x80000001 -> q=0xffffffff r=0x2
        mov     ebp, 914
        mov     word [resume_ip], .c914
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x0
        mov     ecx, 0x80000001
        idiv     ecx
.c914:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x2
        jne     fail
; case 915: idiv r32 0xffffffff7fffffff / 0x80000001 -> q=0x1 r=0xfffffffe
        mov     ebp, 915
        mov     word [resume_ip], .c915
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0xffffffff
        mov     ecx, 0x80000001
        idiv     ecx
.c915:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0xfffffffe
        jne     fail
; case 916: idiv r32 0x100000001 / 0x80000001 -> q=0xfffffffe r=0x3
        mov     ebp, 916
        mov     word [resume_ip], .c916
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x1
        mov     ecx, 0x80000001
        idiv     ecx
.c916:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xfffffffe
        jne     fail
        cmp     edx, 0x3
        jne     fail
; case 917: idiv r32 0xfffffffeffffffff / 0x80000001 -> q=0x2 r=0xfffffffd
        mov     ebp, 917
        mov     word [resume_ip], .c917
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffe
        mov     ecx, 0x80000001
        idiv     ecx
.c917:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x2
        jne     fail
        cmp     edx, 0xfffffffd
        jne     fail
; case 918: idiv r32 0x3fffffffffffffff / 0x80000001 -> #DE
        mov     ebp, 918
        mov     word [resume_ip], .c918
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x3fffffff
        mov     ecx, 0x80000001
        idiv     ecx
.c918:
        cmp     word [faulted], 1
        jne     fail
; case 919: idiv r32 0xc000000000000001 / 0x80000001 -> #DE
        mov     ebp, 919
        mov     word [resume_ip], .c919
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xc0000000
        mov     ecx, 0x80000001
        idiv     ecx
.c919:
        cmp     word [faulted], 1
        jne     fail
; case 920: idiv r32 0x400000007fffffff / 0x80000001 -> #DE
        mov     ebp, 920
        mov     word [resume_ip], .c920
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x40000000
        mov     ecx, 0x80000001
        idiv     ecx
.c920:
        cmp     word [faulted], 1
        jne     fail
; case 921: idiv r32 0xbfffffff80000001 / 0x80000001 -> #DE
        mov     ebp, 921
        mov     word [resume_ip], .c921
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0xbfffffff
        mov     ecx, 0x80000001
        idiv     ecx
.c921:
        cmp     word [faulted], 1
        jne     fail
; case 922: idiv r32 0x4000000080000000 / 0x80000001 -> #DE
        mov     ebp, 922
        mov     word [resume_ip], .c922
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x40000000
        mov     ecx, 0x80000001
        idiv     ecx
.c922:
        cmp     word [faulted], 1
        jne     fail
; case 923: idiv r32 0xbfffffff80000000 / 0x80000001 -> #DE
        mov     ebp, 923
        mov     word [resume_ip], .c923
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0xbfffffff
        mov     ecx, 0x80000001
        idiv     ecx
.c923:
        cmp     word [faulted], 1
        jne     fail
; case 924: idiv r32 0x4000000100000000 / 0x80000001 -> #DE
        mov     ebp, 924
        mov     word [resume_ip], .c924
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x40000001
        mov     ecx, 0x80000001
        idiv     ecx
.c924:
        cmp     word [faulted], 1
        jne     fail
; case 925: idiv r32 0xbfffffff00000000 / 0x80000001 -> #DE
        mov     ebp, 925
        mov     word [resume_ip], .c925
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xbfffffff
        mov     ecx, 0x80000001
        idiv     ecx
.c925:
        cmp     word [faulted], 1
        jne     fail
; case 926: idiv r32 0x800000007fffffff / 0x80000001 -> #DE
        mov     ebp, 926
        mov     word [resume_ip], .c926
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x80000000
        mov     ecx, 0x80000001
        idiv     ecx
.c926:
        cmp     word [faulted], 1
        jne     fail
; case 927: idiv r32 0x7fffffff80000001 / 0x80000001 -> q=0x80000000 r=0x1
;   The r32 form of case 231 (CPUSUITE-XE10 triage run: tri_idiv1632 case C,
;   these operands: no #DE, EAX=80000000h, DL=01h; tri_div_edges: three
;   failing cases, the last one 300h-3FFh, i.e. 231, 569 and this one).
        mov     ebp, 927
        mov     word [resume_ip], .c927
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000001
        idiv     ecx
.c927:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x1
        jne     fail
; case 928: idiv r32 0x80000000ffffffff / 0x80000001 -> #DE
        mov     ebp, 928
        mov     word [resume_ip], .c928
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x80000000
        mov     ecx, 0x80000001
        idiv     ecx
.c928:
        cmp     word [faulted], 1
        jne     fail
; case 929: idiv r32 0x7fffffff00000001 / 0x80000001 -> #DE
        mov     ebp, 929
        mov     word [resume_ip], .c929
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000001
        idiv     ecx
.c929:
        cmp     word [faulted], 1
        jne     fail
; case 930: idiv r32 0x8000000100000000 / 0x80000001 -> #DE
        mov     ebp, 930
        mov     word [resume_ip], .c930
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x80000001
        mov     ecx, 0x80000001
        idiv     ecx
.c930:
        cmp     word [faulted], 1
        jne     fail
; case 931: idiv r32 0x7fffffff00000000 / 0x80000001 -> #DE
        mov     ebp, 931
        mov     word [resume_ip], .c931
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x7fffffff
        mov     ecx, 0x80000001
        idiv     ecx
.c931:
        cmp     word [faulted], 1
        jne     fail
; case 932: idiv r32 0x8000000180000000 / 0x80000001 -> #DE
        mov     ebp, 932
        mov     word [resume_ip], .c932
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x80000001
        mov     ecx, 0x80000001
        idiv     ecx
.c932:
        cmp     word [faulted], 1
        jne     fail
; case 933: idiv r32 0x7ffffffe80000000 / 0x80000001 -> #DE
        mov     ebp, 933
        mov     word [resume_ip], .c933
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x7ffffffe
        mov     ecx, 0x80000001
        idiv     ecx
.c933:
        cmp     word [faulted], 1
        jne     fail
; case 934: idiv r32 0xfffffffe / 0xfffffffe -> q=0x80000001 r=0x0
        mov     ebp, 934
        mov     word [resume_ip], .c934
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x0
        mov     ecx, 0xfffffffe
        idiv     ecx
.c934:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 935: idiv r32 0xffffffff00000002 / 0xfffffffe -> q=0x7fffffff r=0x0
        mov     ebp, 935
        mov     word [resume_ip], .c935
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xffffffff
        mov     ecx, 0xfffffffe
        idiv     ecx
.c935:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 936: idiv r32 0x1fffffffb / 0xfffffffe -> #DE
        mov     ebp, 936
        mov     word [resume_ip], .c936
        mov     word [faulted], 0
        mov     eax, 0xfffffffb
        mov     edx, 0x1
        mov     ecx, 0xfffffffe
        idiv     ecx
.c936:
        cmp     word [faulted], 1
        jne     fail
; case 937: idiv r32 0xfffffffe00000005 / 0xfffffffe -> #DE
        mov     ebp, 937
        mov     word [resume_ip], .c937
        mov     word [faulted], 0
        mov     eax, 0x5
        mov     edx, 0xfffffffe
        mov     ecx, 0xfffffffe
        idiv     ecx
.c937:
        cmp     word [faulted], 1
        jne     fail
; case 938: idiv r32 0x7ffffffe00000002 / 0xfffffffe -> #DE
        mov     ebp, 938
        mov     word [resume_ip], .c938
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0x7ffffffe
        mov     ecx, 0xfffffffe
        idiv     ecx
.c938:
        cmp     word [faulted], 1
        jne     fail
; case 939: idiv r32 0x80000001fffffffe / 0xfffffffe -> #DE
        mov     ebp, 939
        mov     word [resume_ip], .c939
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x80000001
        mov     ecx, 0xfffffffe
        idiv     ecx
.c939:
        cmp     word [faulted], 1
        jne     fail
; case 940: idiv r32 0x7ffffffeffffffff / 0xfffffffe -> #DE
        mov     ebp, 940
        mov     word [resume_ip], .c940
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x7ffffffe
        mov     ecx, 0xfffffffe
        idiv     ecx
.c940:
        cmp     word [faulted], 1
        jne     fail
; case 941: idiv r32 0x8000000100000001 / 0xfffffffe -> #DE
        mov     ebp, 941
        mov     word [resume_ip], .c941
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x80000001
        mov     ecx, 0xfffffffe
        idiv     ecx
.c941:
        cmp     word [faulted], 1
        jne     fail
; case 942: idiv r32 0x7fffffff00000000 / 0xfffffffe -> #DE
        mov     ebp, 942
        mov     word [resume_ip], .c942
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x7fffffff
        mov     ecx, 0xfffffffe
        idiv     ecx
.c942:
        cmp     word [faulted], 1
        jne     fail
; case 943: idiv r32 0x8000000100000000 / 0xfffffffe -> #DE
        mov     ebp, 943
        mov     word [resume_ip], .c943
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x80000001
        mov     ecx, 0xfffffffe
        idiv     ecx
.c943:
        cmp     word [faulted], 1
        jne     fail
; case 944: idiv r32 0x7ffffffffffffffd / 0xfffffffe -> #DE
        mov     ebp, 944
        mov     word [resume_ip], .c944
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0x7fffffff
        mov     ecx, 0xfffffffe
        idiv     ecx
.c944:
        cmp     word [faulted], 1
        jne     fail
; case 945: idiv r32 0x8000000000000003 / 0xfffffffe -> #DE
        mov     ebp, 945
        mov     word [resume_ip], .c945
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0x80000000
        mov     ecx, 0xfffffffe
        idiv     ecx
.c945:
        cmp     word [faulted], 1
        jne     fail
; case 946: idiv r32 0xfffffffd00000002 / 0xfffffffe -> #DE
        mov     ebp, 946
        mov     word [resume_ip], .c946
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0xfffffffd
        mov     ecx, 0xfffffffe
        idiv     ecx
.c946:
        cmp     word [faulted], 1
        jne     fail
; case 947: idiv r32 0x2fffffffe / 0xfffffffe -> #DE
        mov     ebp, 947
        mov     word [resume_ip], .c947
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0x2
        mov     ecx, 0xfffffffe
        idiv     ecx
.c947:
        cmp     word [faulted], 1
        jne     fail
; case 948: idiv r32 0xfffffffdffffffff / 0xfffffffe -> #DE
        mov     ebp, 948
        mov     word [resume_ip], .c948
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffd
        mov     ecx, 0xfffffffe
        idiv     ecx
.c948:
        cmp     word [faulted], 1
        jne     fail
; case 949: idiv r32 0x200000001 / 0xfffffffe -> #DE
        mov     ebp, 949
        mov     word [resume_ip], .c949
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x2
        mov     ecx, 0xfffffffe
        idiv     ecx
.c949:
        cmp     word [faulted], 1
        jne     fail
; case 950: idiv r32 0xfffffffe00000000 / 0xfffffffe -> #DE
        mov     ebp, 950
        mov     word [resume_ip], .c950
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xfffffffe
        mov     ecx, 0xfffffffe
        idiv     ecx
.c950:
        cmp     word [faulted], 1
        jne     fail
; case 951: idiv r32 0x200000000 / 0xfffffffe -> #DE
        mov     ebp, 951
        mov     word [resume_ip], .c951
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x2
        mov     ecx, 0xfffffffe
        idiv     ecx
.c951:
        cmp     word [faulted], 1
        jne     fail
; case 952: idiv r32 0xfffffffefffffffd / 0xfffffffe -> #DE
        mov     ebp, 952
        mov     word [resume_ip], .c952
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0xfffffffe
        mov     ecx, 0xfffffffe
        idiv     ecx
.c952:
        cmp     word [faulted], 1
        jne     fail
; case 953: idiv r32 0x100000003 / 0xfffffffe -> #DE
        mov     ebp, 953
        mov     word [resume_ip], .c953
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0x1
        mov     ecx, 0xfffffffe
        idiv     ecx
.c953:
        cmp     word [faulted], 1
        jne     fail
; case 954: idiv r32 0xffffffff / 0xffffffff -> #DE
        mov     ebp, 954
        mov     word [resume_ip], .c954
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x0
        mov     ecx, 0xffffffff
        idiv     ecx
.c954:
        cmp     word [faulted], 1
        jne     fail
; case 955: idiv r32 0xffffffff00000001 / 0xffffffff -> #DE
        mov     ebp, 955
        mov     word [resume_ip], .c955
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffffffff
        mov     ecx, 0xffffffff
        idiv     ecx
.c955:
        cmp     word [faulted], 1
        jne     fail
; case 956: idiv r32 0x1fffffffd / 0xffffffff -> #DE
        mov     ebp, 956
        mov     word [resume_ip], .c956
        mov     word [faulted], 0
        mov     eax, 0xfffffffd
        mov     edx, 0x1
        mov     ecx, 0xffffffff
        idiv     ecx
.c956:
        cmp     word [faulted], 1
        jne     fail
; case 957: idiv r32 0xfffffffe00000003 / 0xffffffff -> #DE
        mov     ebp, 957
        mov     word [resume_ip], .c957
        mov     word [faulted], 0
        mov     eax, 0x3
        mov     edx, 0xfffffffe
        mov     ecx, 0xffffffff
        idiv     ecx
.c957:
        cmp     word [faulted], 1
        jne     fail
; case 958: idiv r32 0x7ffffffe80000001 / 0xffffffff -> #DE
        mov     ebp, 958
        mov     word [resume_ip], .c958
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x7ffffffe
        mov     ecx, 0xffffffff
        idiv     ecx
.c958:
        cmp     word [faulted], 1
        jne     fail
; case 959: idiv r32 0x800000017fffffff / 0xffffffff -> #DE
        mov     ebp, 959
        mov     word [resume_ip], .c959
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x80000001
        mov     ecx, 0xffffffff
        idiv     ecx
.c959:
        cmp     word [faulted], 1
        jne     fail
; case 960: idiv r32 0x7fffffff7fffffff / 0xffffffff -> #DE
        mov     ebp, 960
        mov     word [resume_ip], .c960
        mov     word [faulted], 0
        mov     eax, 0x7fffffff
        mov     edx, 0x7fffffff
        mov     ecx, 0xffffffff
        idiv     ecx
.c960:
        cmp     word [faulted], 1
        jne     fail
; case 961: idiv r32 0x8000000080000001 / 0xffffffff -> #DE
        mov     ebp, 961
        mov     word [resume_ip], .c961
        mov     word [faulted], 0
        mov     eax, 0x80000001
        mov     edx, 0x80000000
        mov     ecx, 0xffffffff
        idiv     ecx
.c961:
        cmp     word [faulted], 1
        jne     fail
; case 962: idiv r32 0x7fffffff80000000 / 0xffffffff -> #DE
        mov     ebp, 962
        mov     word [resume_ip], .c962
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x7fffffff
        mov     ecx, 0xffffffff
        idiv     ecx
.c962:
        cmp     word [faulted], 1
        jne     fail
; case 963: idiv r32 0x8000000080000000 / 0xffffffff -> #DE
        mov     ebp, 963
        mov     word [resume_ip], .c963
        mov     word [faulted], 0
        mov     eax, 0x80000000
        mov     edx, 0x80000000
        mov     ecx, 0xffffffff
        idiv     ecx
.c963:
        cmp     word [faulted], 1
        jne     fail
; case 964: idiv r32 0x800000007ffffffe / 0xffffffff -> #DE
        mov     ebp, 964
        mov     word [resume_ip], .c964
        mov     word [faulted], 0
        mov     eax, 0x7ffffffe
        mov     edx, 0x80000000
        mov     ecx, 0xffffffff
        idiv     ecx
.c964:
        cmp     word [faulted], 1
        jne     fail
; case 965: idiv r32 0x7fffffff80000002 / 0xffffffff -> #DE
        mov     ebp, 965
        mov     word [resume_ip], .c965
        mov     word [faulted], 0
        mov     eax, 0x80000002
        mov     edx, 0x7fffffff
        mov     ecx, 0xffffffff
        idiv     ecx
.c965:
        cmp     word [faulted], 1
        jne     fail
; case 966: idiv r32 0xfffffffe00000001 / 0xffffffff -> #DE
        mov     ebp, 966
        mov     word [resume_ip], .c966
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xfffffffe
        mov     ecx, 0xffffffff
        idiv     ecx
.c966:
        cmp     word [faulted], 1
        jne     fail
; case 967: idiv r32 0x1ffffffff / 0xffffffff -> #DE
        mov     ebp, 967
        mov     word [resume_ip], .c967
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x1
        mov     ecx, 0xffffffff
        idiv     ecx
.c967:
        cmp     word [faulted], 1
        jne     fail
; case 968: idiv r32 0xfffffffeffffffff / 0xffffffff -> #DE
        mov     ebp, 968
        mov     word [resume_ip], .c968
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xfffffffe
        mov     ecx, 0xffffffff
        idiv     ecx
.c968:
        cmp     word [faulted], 1
        jne     fail
; case 969: idiv r32 0x100000001 / 0xffffffff -> #DE
        mov     ebp, 969
        mov     word [resume_ip], .c969
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0x1
        mov     ecx, 0xffffffff
        idiv     ecx
.c969:
        cmp     word [faulted], 1
        jne     fail
; case 970: idiv r32 0xffffffff00000000 / 0xffffffff -> #DE
        mov     ebp, 970
        mov     word [resume_ip], .c970
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffffffff
        mov     ecx, 0xffffffff
        idiv     ecx
.c970:
        cmp     word [faulted], 1
        jne     fail
; case 971: idiv r32 0x100000000 / 0xffffffff -> #DE
        mov     ebp, 971
        mov     word [resume_ip], .c971
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x1
        mov     ecx, 0xffffffff
        idiv     ecx
.c971:
        cmp     word [faulted], 1
        jne     fail
; case 972: idiv r32 0xfffffffffffffffe / 0xffffffff -> q=0x2 r=0x0
        mov     ebp, 972
        mov     word [resume_ip], .c972
        mov     word [faulted], 0
        mov     eax, 0xfffffffe
        mov     edx, 0xffffffff
        mov     ecx, 0xffffffff
        idiv     ecx
.c972:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x2
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 973: idiv r32 0x2 / 0xffffffff -> q=0xfffffffe r=0x0
        mov     ebp, 973
        mov     word [resume_ip], .c973
        mov     word [faulted], 0
        mov     eax, 0x2
        mov     edx, 0x0
        mov     ecx, 0xffffffff
        idiv     ecx
.c973:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xfffffffe
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 974: idiv r32 0x10000 / 0x10000 -> q=0x1 r=0x0
        mov     ebp, 974
        mov     word [resume_ip], .c974
        mov     word [faulted], 0
        mov     eax, 0x10000
        mov     edx, 0x0
        mov     ecx, 0x10000
        idiv     ecx
.c974:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 975: idiv r32 0xffffffffffff0000 / 0x10000 -> q=0xffffffff r=0x0
        mov     ebp, 975
        mov     word [resume_ip], .c975
        mov     word [faulted], 0
        mov     eax, 0xffff0000
        mov     edx, 0xffffffff
        mov     ecx, 0x10000
        idiv     ecx
.c975:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 976: idiv r32 0x1ffff / 0x10000 -> q=0x1 r=0xffff
        mov     ebp, 976
        mov     word [resume_ip], .c976
        mov     word [faulted], 0
        mov     eax, 0x1ffff
        mov     edx, 0x0
        mov     ecx, 0x10000
        idiv     ecx
.c976:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x1
        jne     fail
        cmp     edx, 0xffff
        jne     fail
; case 977: idiv r32 0xfffffffffffe0001 / 0x10000 -> q=0xffffffff r=0xffff0001
        mov     ebp, 977
        mov     word [resume_ip], .c977
        mov     word [faulted], 0
        mov     eax, 0xfffe0001
        mov     edx, 0xffffffff
        mov     ecx, 0x10000
        idiv     ecx
.c977:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0xffffffff
        jne     fail
        cmp     edx, 0xffff0001
        jne     fail
; case 978: idiv r32 0x7fffffff0000 / 0x10000 -> q=0x7fffffff r=0x0
        mov     ebp, 978
        mov     word [resume_ip], .c978
        mov     word [faulted], 0
        mov     eax, 0xffff0000
        mov     edx, 0x7fff
        mov     ecx, 0x10000
        idiv     ecx
.c978:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 979: idiv r32 0xffff800000010000 / 0x10000 -> q=0x80000001 r=0x0
        mov     ebp, 979
        mov     word [resume_ip], .c979
        mov     word [faulted], 0
        mov     eax, 0x10000
        mov     edx, 0xffff8000
        mov     ecx, 0x10000
        idiv     ecx
.c979:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 980: idiv r32 0x7fffffffffff / 0x10000 -> q=0x7fffffff r=0xffff
        mov     ebp, 980
        mov     word [resume_ip], .c980
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0x7fff
        mov     ecx, 0x10000
        idiv     ecx
.c980:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x7fffffff
        jne     fail
        cmp     edx, 0xffff
        jne     fail
; case 981: idiv r32 0xffff800000000001 / 0x10000 -> q=0x80000001 r=0xffff0001
        mov     ebp, 981
        mov     word [resume_ip], .c981
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffff8000
        mov     ecx, 0x10000
        idiv     ecx
.c981:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000001
        jne     fail
        cmp     edx, 0xffff0001
        jne     fail
; case 982: idiv r32 0x800000000000 / 0x10000 -> #DE
        mov     ebp, 982
        mov     word [resume_ip], .c982
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x8000
        mov     ecx, 0x10000
        idiv     ecx
.c982:
        cmp     word [faulted], 1
        jne     fail
; case 983: idiv r32 0xffff800000000000 / 0x10000 -> q=0x80000000 r=0x0
        mov     ebp, 983
        mov     word [resume_ip], .c983
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffff8000
        mov     ecx, 0x10000
        idiv     ecx
.c983:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0x0
        jne     fail
; case 984: idiv r32 0x80000000ffff / 0x10000 -> #DE
        mov     ebp, 984
        mov     word [resume_ip], .c984
        mov     word [faulted], 0
        mov     eax, 0xffff
        mov     edx, 0x8000
        mov     ecx, 0x10000
        idiv     ecx
.c984:
        cmp     word [faulted], 1
        jne     fail
; case 985: idiv r32 0xffff7fffffff0001 / 0x10000 -> q=0x80000000 r=0xffff0001
        mov     ebp, 985
        mov     word [resume_ip], .c985
        mov     word [faulted], 0
        mov     eax, 0xffff0001
        mov     edx, 0xffff7fff
        mov     ecx, 0x10000
        idiv     ecx
.c985:
        cmp     word [faulted], 0
        jne     fail
        cmp     eax, 0x80000000
        jne     fail
        cmp     edx, 0xffff0001
        jne     fail
; case 986: idiv r32 0xffffffff0000 / 0x10000 -> #DE
        mov     ebp, 986
        mov     word [resume_ip], .c986
        mov     word [faulted], 0
        mov     eax, 0xffff0000
        mov     edx, 0xffff
        mov     ecx, 0x10000
        idiv     ecx
.c986:
        cmp     word [faulted], 1
        jne     fail
; case 987: idiv r32 0xffff000000010000 / 0x10000 -> #DE
        mov     ebp, 987
        mov     word [resume_ip], .c987
        mov     word [faulted], 0
        mov     eax, 0x10000
        mov     edx, 0xffff0000
        mov     ecx, 0x10000
        idiv     ecx
.c987:
        cmp     word [faulted], 1
        jne     fail
; case 988: idiv r32 0xffffffffffff / 0x10000 -> #DE
        mov     ebp, 988
        mov     word [resume_ip], .c988
        mov     word [faulted], 0
        mov     eax, 0xffffffff
        mov     edx, 0xffff
        mov     ecx, 0x10000
        idiv     ecx
.c988:
        cmp     word [faulted], 1
        jne     fail
; case 989: idiv r32 0xffff000000000001 / 0x10000 -> #DE
        mov     ebp, 989
        mov     word [resume_ip], .c989
        mov     word [faulted], 0
        mov     eax, 0x1
        mov     edx, 0xffff0000
        mov     ecx, 0x10000
        idiv     ecx
.c989:
        cmp     word [faulted], 1
        jne     fail
; case 990: idiv r32 0x1000000000000 / 0x10000 -> #DE
        mov     ebp, 990
        mov     word [resume_ip], .c990
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0x10000
        mov     ecx, 0x10000
        idiv     ecx
.c990:
        cmp     word [faulted], 1
        jne     fail
; case 991: idiv r32 0xffff000000000000 / 0x10000 -> #DE
        mov     ebp, 991
        mov     word [resume_ip], .c991
        mov     word [faulted], 0
        mov     eax, 0x0
        mov     edx, 0xffff0000
        mov     ecx, 0x10000
        idiv     ecx
.c991:
        cmp     word [faulted], 1
        jne     fail
; case 992: idiv r32 0x100000000ffff / 0x10000 -> #DE
        mov     ebp, 992
        mov     word [resume_ip], .c992
        mov     word [faulted], 0
        mov     eax, 0xffff
        mov     edx, 0x10000
        mov     ecx, 0x10000
        idiv     ecx
.c992:
        cmp     word [faulted], 1
        jne     fail
; case 993: idiv r32 0xfffeffffffff0001 / 0x10000 -> #DE
        mov     ebp, 993
        mov     word [resume_ip], .c993
        mov     word [faulted], 0
        mov     eax, 0xffff0001
        mov     edx, 0xfffeffff
        mov     ecx, 0x10000
        idiv     ecx
.c993:
        cmp     word [faulted], 1
        jne     fail
        mov     al, STATUS_PASS
        mov     dx, STATUS_PORT
        out     dx, al
        hlt

faulted:  dw 0
resume_ip: dw 0
