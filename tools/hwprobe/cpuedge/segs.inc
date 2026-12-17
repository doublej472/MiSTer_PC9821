; segs.inc - CPUEDGE group S (todo/capture-pending/cpu-segment-edges.md): which segment rules hold
; outside plain protected mode. Not in the default list: CPUEDGE /C:S runs it.
;
; A row's test descriptor is GDT 70h, base = PSP + 2000h paragraphs (offsets up to 1FFFFh are the
; COM's own memory), or the PSP for the S-TSW rows.
;  S-W-*    SS = 70h, then CR0.PE is cleared; K keeps SS, R reloads it in real mode (MOV SS, the same
;           base). ESP = s0 of the row: PUSH AX, PUSH EAX, CALL, RET, INT 40h, IRET, POP EAX, POP AX;
;           s= ESP after the two pushes, in the CALL, after it, in INT 40h's handler, after the IRET,
;           then the two values popped. wa/wb= 32 bytes below base+SP and below base+ESP (filled with
;           EE): where the pushes went. v= a vector taken instead (FF none).
;  S-L-*    ES = 70h the same way: t= per offset of s_offs the read / write / read-modify-write
;           verdict (-- no fault, else the vector).
;  S-V-*    INT 40h in virtual 8086 mode with SS0:ESP0 = 70h:<ESP0>. IOPL 0 (#GP first), or IOPL 3
;           and a DPL 3 gate (S-V-DF-INT). tr=0038: the vector arrived through a task gate, and f= is
;           its error code, then the V86 task's EIP, CS, EFLAGS, ESP and SS. Otherwise it came through
;           an interrupt gate onto SS0 and f= is the frame.
;           -DF rows: #DF is the task gate and #SS an interrupt gate. The others: #SS is the task gate.
;  S-T-*    JMP to a 386 TSS whose SS (DPL 3) or DS (not present) is 70h; its other data selectors are
;           10h, the old task's are 28h. -TG: the fault's gate is a task gate, s= what the fault saved
;           in the new task's TSS (EIP ESP ES CS SS DS FS GS). -IG: an interrupt gate, s= ES FS GS in
;           the handler (ss= and ds are the handler's SS and lost).

SEL_X           equ 0x70
S_PARAS         equ 0x2000
S_REL           equ 0x20000

        bits 16
; ---- set-up. SROW label, descriptor access (low byte) and G/DB nibble (bits 12-15), raw limit, ...
s_setup:                                ; CX = setdesc's CX, EBX = raw limit
        push    cx
        push    ebx
        call    env_init
        pop     ebx
        pop     cx
        mov     di, BUF_GDT + SEL_X
        mov     eax, [lin]
        add     eax, [s_rel]
        call    setdesc
        mov     word [gdtr], SEL_X + 7
        mov     ax, [psp]
        mov     [s_farseg], ax
        add     ax, S_PARAS
        mov     [s_rseg], ax
        mov     byte [s_on], 1
        mov     byte [h_vecb], 0xFF
        mov     word [row_extra], s_extra
        mov     di, s_res
        mov     cx, 8
        xor     eax, eax
        rep     stosd
        mov     word [s_n], 0
        mov     word [s_tn], 0
        mov     byte [s_win], 0
        ret

; AX = window offset 0/10000h selector: ES:DI = the 32 bytes below base + EAX
s_winptr:
        sub     eax, 0x20
        add     eax, [lin]
        add     eax, S_REL
        jmp     lin2es
s_winfill:
        push    es
        movzx   eax, word [s_esp]
        call    s_winptr
        call    .f
        mov     eax, [s_esp]
        call    s_winptr
        call    .f
        pop     es
        ret
.f:     mov     cx, 32
        mov     al, 0xEE
        rep     stosb
        ret

%macro SWROW 5  ; label, access|flags, limit, ESP, reload
%1:     mov     dword [s_rel], S_REL
        mov     cx, %2
        mov     ebx, %3
        call    s_setup
        mov     dword [s_esp], %4
        mov     byte [s_reload], %5
        mov     byte [s_win], 1
        mov     word [s_n], 8
        call    s_winfill
        mov     word [s_case], s_stack
        mov     word [s_resume], s_leave
        mov     dword [pm_body], s_go_ss
        jmp     pm_enter
%endmacro
SWROW r_s_w32k, 0xC093, 0xFFFFF, 0x10020, 0
SWROW r_s_w32r, 0xC093, 0xFFFFF, 0x10020, 1
SWROW r_s_w16k, 0x8093, 0xFFFFF, 0x10020, 0
SWROW r_s_w16r, 0x8093, 0xFFFFF, 0x10020, 1
SWROW r_s_wd32k, 0x4097, 0, 0x1000, 0
SWROW r_s_wd32r, 0x4097, 0, 0x1000, 1
SWROW r_s_wd16k, 0x0097, 0, 0x1000, 0
SWROW r_s_wd16r, 0x0097, 0, 0x1000, 1

%macro SLROW 4  ; label, access|flags, limit, reload
%1:     mov     dword [s_rel], S_REL
        mov     cx, %2
        mov     ebx, %3
        call    s_setup
        mov     byte [s_reload], %4
        mov     word [s_case], s_limits
        mov     dword [pm_body], s_go_es
        jmp     pm_enter
%endmacro
SLROW r_s_ld32k, 0x4097, 0xFFF, 0
SLROW r_s_ld32r, 0x4097, 0xFFF, 1
SLROW r_s_ld16k, 0x0097, 0xFFF, 0
SLROW r_s_ld16r, 0x0097, 0xFFF, 1
SLROW r_s_lu16k, 0x0093, 0xFFF, 0
SLROW r_s_lu16r, 0x0093, 0xFFF, 1
SLROW r_s_lu4gk, 0xC093, 0xFFFFF, 0
SLROW r_s_lu4gr, 0xC093, 0xFFFFF, 1
SLROW r_s_lrok, 0x0091, 0xFFFF, 0
SLROW r_s_lror, 0x0091, 0xFFFF, 1

%macro SVROW 7  ; label, access|flags, limit, ESP0, SP mask, task-gate vector, EFLAGS
%1:     mov     dword [s_rel], S_REL
        mov     cx, %2
        mov     ebx, %3
        call    s_setup
        mov     byte [row_mode], 1
        mov     dword [TSS_H + 4], %4
        mov     dword [TSS_H + 8], SEL_X
        mov     dword [s_mask], %5
        mov     dword [s_tg], %6
        mov     dword [s_efl], %7
        call    s_idt
        mov     di, BUF_IDT + (%6) * 8
        mov     ax, SEL_TSSA
        call    settgate
        mov     dword [TSS_A + 0x20], s_task
        mov     word [row_body], s_int40
        mov     dword [row_insn], s_int40
        mov     dword [row_exit], s_int40x
        mov     dword [pm_body], s_go_v86
        jmp     pm_enter
%endmacro
S_V0            equ 0x00020002
S_V3            equ 0x00023002
; an expand-down SS0, and the expand-up control
SVROW r_s_vd32, 0x4097, 0,      0x8000, 0xFFFFFFFF, 12, S_V0
SVROW r_s_vd16, 0x0097, 0xFFF,  0x8000, 0xFFFF, 12, S_V0
SVROW r_s_vu32, 0x4093, 0xFFFF, 0x8000, 0xFFFFFFFF, 12, S_V0
; the frame's top byte at, and 1-4 bytes beyond, an expand-up limit
SVROW r_s_vl0,  0x4093, 0x7FFF, 0x8000, 0xFFFFFFFF, 12, S_V0
SVROW r_s_vl1,  0x4093, 0x7FFE, 0x8000, 0xFFFFFFFF, 12, S_V0
SVROW r_s_vl2,  0x4093, 0x7FFD, 0x8000, 0xFFFFFFFF, 12, S_V0
SVROW r_s_vl3,  0x4093, 0x7FFC, 0x8000, 0xFFFFFFFF, 12, S_V0
SVROW r_s_vl4,  0x4093, 0x7FFB, 0x8000, 0xFFFFFFFF, 12, S_V0
; the first push at ESP0 - 4 = -2: across the top of the segment
SVROW r_s_vwd32, 0x4097, 0xFFF, 2, 0xFFFFFFFF, 12, S_V0
SVROW r_s_vwd16, 0x0097, 0xFFF, 2, 0xFFFF, 12, S_V0
SVROW r_s_vwu32, 0xC093, 0xFFFFF, 2, 0xFFFFFFFF, 12, S_V0
SVROW r_s_vwu16, 0x0093, 0xFFFF, 2, 0xFFFF, 12, S_V0
; a stack that can hold no frame, #SS itself an interrupt gate to it
SVROW r_s_vdf,  0x4093, 0xF, 0x8000, 0xFFFFFFFF, 8, S_V0
SVROW r_s_vdfi, 0x4093, 0xF, 0x8000, 0xFFFFFFFF, 8, S_V3

%macro STROW 5  ; label, access|flags, TSS slot of the bad selector, vector, task gate?
%1:     mov     dword [s_rel], 0
        mov     cx, %2
        mov     ebx, 0xFFFFF
        call    s_setup
        mov     byte [row_mode], 1
        mov     dword [s_mask], 0xFFFFFFFF
        mov     dword [s_tg], %4
        call    s_idt
        mov     word [BUF_GDT + SEL_TSSS], 0x67         ; a second valid task
        mov     dword [TSS_S + 0x20], s_task2
        mov     dword [TSS_A + 0x20], s_tsw_ok
        mov     dword [TSS_A + 0x48], SEL_FLAT
        mov     dword [TSS_A + 0x54], SEL_FLAT
        mov     dword [TSS_A + 0x58], SEL_FLAT
        mov     dword [TSS_A + 0x5C], SEL_FLAT
        mov     dword [TSS_A + %3], SEL_X
%if %5
        mov     di, BUF_IDT + (%4) * 8
        mov     ax, SEL_TSSS
        call    settgate
        mov     word [s_n], 8
%else
        mov     word [s_n], 3
%endif
        mov     dword [row_insn], s_tsw_i
        mov     dword [row_exit], s_tsw_ok
        mov     dword [pm_body], s_go_tsw
        jmp     pm_enter
%endmacro
STROW r_s_tsst, 0xC0F3, 0x50, 10, 1
STROW r_s_tssi, 0xC0F3, 0x50, 10, 0
STROW r_s_tdst, 0xC013, 0x54, 11, 1
STROW r_s_tdsi, 0xC013, 0x54, 11, 0

; the IDT's gates to stubs that push nothing (the stack under test may have no room)
s_idt:  mov     di, BUF_IDT
        mov     bx, s_stubs
        mov     cx, 18
.l:     mov     [di], bx
        add     bx, S_STUB_SIZE
        add     di, 8
        loop    .l
        mov     word [BUF_IDT + 0x40 * 8], s_stub40
        cmp     dword [s_efl], S_V3
        jne     .d
        mov     word [BUF_IDT + 0x40 * 8 + 4], 0xEE00
.d:     ret

; the V86 body
s_int40:        int     0x40
s_int40x:       ud2

; ---- protected mode
        bits 32
s_go_ss:
        mov     ax, SEL_X
        mov     ss, ax
        mov     esp, [s_esp]
        jmp     SEL_C16:s_drop
s_go_es:
        mov     ax, SEL_D16             ; an ordinary stack for the faults
        mov     ss, ax
        mov     ax, SEL_X
        mov     es, ax
        jmp     SEL_C16:s_drop
s_go_v86:
        movzx   eax, word [psp]
        push    eax
        push    eax
        push    eax
        push    eax
        push    eax
        push    dword TEST_SP
        push    dword [s_efl]
        push    eax
        movzx   eax, word [row_body]
        push    eax
        iretd
s_go_tsw:
s_tsw_i:
        jmp     SEL_TSSA:0
s_tsw_ok:
        mov     ax, SEL_D32
        mov     ds, ax
        mov     byte [ta_hit], 1
        jmp     s_pend

S_STUB_SIZE     equ 10
s_stubs:
%assign v 0
%rep 18
        mov     edx, (v << 16) | SEL_D32
        jmp     near s_pcommon
%assign v v+1
%endrep
s_stub40:
        mov     edx, (0x40 << 16) | SEL_D32
s_pcommon:
        mov     ds, dx
        shr     edx, 16
        mov     [h_vec], edx
        mov     [h_sp], esp
        mov     [h_ss], ss
        mov     [s_res], es
        mov     [s_res + 4], fs
        mov     [s_res + 8], gs
        mov     esi, esp
        mov     ax, ss
        cmp     ax, SEL_D32
        je      .own
        and     esi, [s_mask]
        add     esi, [s_rel]
.own:   xor     ecx, ecx
.fr:    mov     eax, [esi + ecx * 4]
        mov     [h_frame + ecx * 4], eax
        inc     ecx
        cmp     ecx, 10
        jb      .fr
        jmp     s_phit

; #SS or #DF through a task gate: the error code, then what the V86 task's TSS was given
s_task:
        pop     dword [h_frame]
        mov     eax, [TSS_H + 0x20]
        mov     [h_frame + 4], eax
        mov     eax, [TSS_H + 0x4C]
        mov     [h_frame + 8], eax
        mov     eax, [TSS_H + 0x24]
        mov     [h_frame + 12], eax
        mov     eax, [TSS_H + 0x38]
        mov     [h_frame + 16], eax
        mov     [h_sp], eax
        mov     eax, [TSS_H + 0x50]
        mov     [h_frame + 20], eax
        mov     [h_ss], ax
        jmp     s_tvec

; a failed task switch's fault through a task gate: what it saved as the new task's state
s_task2:
        pop     dword [h_frame]
        mov     eax, [TSS_A + 0x20]
        mov     [s_res], eax
        mov     [h_frame + 4], eax
        mov     eax, [TSS_A + 0x38]
        mov     [s_res + 4], eax
        mov     [h_sp], eax
        mov     eax, [TSS_A + 0x4C]
        mov     [h_frame + 8], eax
        mov     eax, [TSS_A + 0x24]
        mov     [h_frame + 12], eax
        xor     ecx, ecx
.l:     movzx   eax, word [TSS_A + 0x48 + ecx * 4]
        mov     [s_res + 8 + ecx * 4], eax
        inc     ecx
        cmp     ecx, 6
        jb      .l
        mov     ax, [TSS_A + 0x50]
        mov     [h_ss], ax
s_tvec: mov     eax, [s_tg]
        mov     [h_vec], eax
s_phit: str     ax
        mov     [h_tr], ax
        mov     byte [h_hit], 1
s_pend: mov     ax, SEL_D32
        mov     ds, ax
        mov     ss, ax
        mov     esp, [pm_esp]
        jmp     pm_back

; ---- real mode with the segment caches of protected mode
        bits 16
s_drop: o32 lidt [rm_idtr]
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        db      0xEA
        dw      s_rmc
s_farseg: dw    0
s_rmc:  mov     ax, cs
        mov     ds, ax
        mov     ax, [s_rseg]
        cmp     byte [s_reload], 0
        je      .go
        cmp     word [s_case], s_stack
        jne     .es
        mov     ss, ax
        jmp     .go
.es:    mov     es, ax
.go:    jmp     word [s_case]

; rm_common comes here for every vector of a group S row
s_trap: add     sp, 6
        jmp     word [cs:s_resume]

s_stack:
        mov     eax, 0x22221111
        push    ax
        mov     [s_res], esp
        mov     eax, 0x44443333
        push    eax
        mov     [s_res + 4], esp
        call    .sub
        mov     [s_res + 12], esp
        mov     word [BUF_IVT + 0x40 * 4], .int
        int     0x40
        mov     [s_res + 20], esp
        xor     eax, eax
        pop     eax
        mov     [s_res + 24], eax
        xor     eax, eax
        pop     ax
        mov     [s_res + 28], eax
        jmp     s_leave
.sub:   mov     [s_res + 8], esp
        ret
.int:   mov     [cs:s_res + 16], esp
        iret

s_offs: dd      0x10, 0xFFD, 0xFFF, 0x1000, 0x8000, 0xFFFC, 0xFFFE, 0x10000, 0x18000
S_NOFF          equ ($ - s_offs) / 4
s_limits:
        mov     word [s_tn], S_NOFF * 3
        mov     si, s_offs
        mov     di, s_tres
.o:     mov     ebx, [si]
        mov     byte [h_vecb], 0xFF
        mov     word [s_resume], .a
        mov     eax, [es:ebx]
.a:     call    .rec
        mov     word [s_resume], .b
        mov     [es:ebx], eax
.b:     call    .rec
        mov     word [s_resume], .c
        not     dword [es:ebx]
.c:     call    .rec
        add     si, 4
        cmp     si, s_offs + S_NOFF * 4
        jb      .o
        mov     byte [h_vecb], 0xFF
        jmp     s_leave
.rec:   mov     al, [h_vecb]
        mov     [di], al
        inc     di
        mov     byte [h_vecb], 0xFF
        ret

; back to the harness, without a push on the stack under test
s_leave:
        mov     ax, cs
        mov     ds, ax
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        jmp     dword SEL_C32:s_pend

; ---- the fields
s_extra:
        mov     cx, [s_n]
        jcxz    .ns
        mov     si, s_s
        call    puts
        mov     si, s_res
        call    hexlist
.ns:    cmp     byte [s_win], 0
        je      .nw
        mov     si, s_v
        call    puts
        mov     al, [h_vecb]
        call    hex2
        mov     si, s_wa
        call    puts
        movzx   eax, word [s_esp]
        call    .w
        mov     si, s_wb
        call    puts
        mov     eax, [s_esp]
        call    .w
.nw:    mov     cx, [s_tn]
        jcxz    .d
        push    cx
        mov     si, s_t
        call    puts
        pop     cx
        mov     si, s_tres
.t:     lodsb
        cmp     al, 0xFF
        jne     .h
        mov     ax, '--'
        stosw
        jmp     .n
.h:     call    hex2
.n:     loop    .t
.d:     ret
.w:     push    di
        push    es
        call    s_winptr
        mov     si, di
        mov     ax, es
        pop     es
        pop     di
        push    ds
        mov     ds, ax
        mov     cx, 32
.wl:    lodsb
        call    hex2
        loop    .wl
        pop     ds
        ret

%macro SNAME 2
n_%1    db %2, 0
%endmacro
SNAME s_w32k, "S-W-32-K"
SNAME s_w32r, "S-W-32-R"
SNAME s_w16k, "S-W-16-K"
SNAME s_w16r, "S-W-16-R"
SNAME s_wd32k, "S-W-DN32-K"
SNAME s_wd32r, "S-W-DN32-R"
SNAME s_wd16k, "S-W-DN16-K"
SNAME s_wd16r, "S-W-DN16-R"
SNAME s_ld32k, "S-L-DN32-K"
SNAME s_ld32r, "S-L-DN32-R"
SNAME s_ld16k, "S-L-DN16-K"
SNAME s_ld16r, "S-L-DN16-R"
SNAME s_lu16k, "S-L-UP4K-K"
SNAME s_lu16r, "S-L-UP4K-R"
SNAME s_lu4gk, "S-L-UP4G-K"
SNAME s_lu4gr, "S-L-UP4G-R"
SNAME s_lrok, "S-L-RO-K"
SNAME s_lror, "S-L-RO-R"
SNAME s_vu32, "S-V-UP"
SNAME s_vd32, "S-V-DN32"
SNAME s_vd16, "S-V-DN16"
SNAME s_vl0, "S-V-LIM-0"
SNAME s_vl1, "S-V-LIM-1"
SNAME s_vl2, "S-V-LIM-2"
SNAME s_vl3, "S-V-LIM-3"
SNAME s_vl4, "S-V-LIM-4"
SNAME s_vwd32, "S-V-WRAP-DN32"
SNAME s_vwd16, "S-V-WRAP-DN16"
SNAME s_vwu32, "S-V-WRAP-UP32"
SNAME s_vwu16, "S-V-WRAP-UP16"
SNAME s_vdf, "S-V-DF"
SNAME s_vdfi, "S-V-DF-INT"
SNAME s_tsst, "S-T-SS-TG"
SNAME s_tssi, "S-T-SS-IG"
SNAME s_tdst, "S-T-DS-TG"
SNAME s_tdsi, "S-T-DS-IG"
%macro SROWS 0-*
%rep %0
        dw n_s_%1, r_s_%1
%rotate 1
%endrep
%endmacro

s_s     db " s=", 0
s_v     db " v=", 0
s_wa    db " wa=", 0
s_wb    db " wb=", 0
        align 4
s_rel   dd 0
s_esp   dd 0
s_mask  dd 0
s_tg    dd 0
s_efl   dd 0
s_res   times 8 dd 0
s_tres  times S_NOFF * 3 db 0
        align 2
s_n     dw 0
s_tn    dw 0
s_case  dw 0
s_resume dw 0
s_rseg  dw 0
s_on    db 0
s_win   db 0
s_reload db 0
