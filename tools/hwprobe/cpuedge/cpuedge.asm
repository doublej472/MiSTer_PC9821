; cpuedge.asm - CPUEDGE.COM: the CPU behaviours of todo/capture-pending/cpuedge-core-recapture.md
; that the Intel manuals do not settle, measured on the machine's own CPU (the Xe10's Am486DX4) and
; on the core, the same binary.
;
; USAGE    CPUEDGE [/C:letters] [/X:letters] [/S:id] [/A]
;   /C:letters run only these groups (default: all but S, in the order A E F G B H-O Q R D P)
;   /X:d       leave these groups out
;   /S:id      leave out every row up to and including the row named id (a resume after a hang)
;   /A         append to CPUEDGE.TXT instead of replacing it
; Writes CPUEDGE.TXT in the current directory (and the same lines to the screen). Plain DOS, real
; mode: no EMM386 (it refuses to run in virtual 8086 mode); HIMEM is not needed. Needs 256 KiB of
; free conventional memory from its PSP (its own 64 KiB segment included). About one second.
;
; ONE ROW PER CASE. "<id> " is written and committed to the disk before the case runs, so a case
; that hangs the machine leaves its id as the last line with nothing after it. Then:
;   o=EXC v=<vector> ec=<error code|-> ip=<pushed (E)IP> cs=<pushed CS> fl=<pushed (E)FLAGS>
;         at=INSN|EXIT|PAD1..PAD4|OTHER sp=<SP at handler entry> ss=<SS there>
;         f=<10 stack words (real mode) or dwords from the frame's first slot>
;         r=<EAX,ECX,EDX,EBX,ESP,EBP,ESI,EDI at the handler> cr2=<CR2> tr=<TR>
;   o=NONE   the case ran to its end without an exception
;   o=RESET edx=<EDX>  the CPU was reset (a shutdown: the PC-98 resets the CPU on a shutdown
;         cycle, and the firmware's CPU-reset entry returns through 0000:0404 with SHUT0 clear)
; followed by the group's own fields (below). at= names the pushed IP: INSN the instruction
; under test, EXIT the case's closing UD2 (the instruction completed without a fault), PADn a
; landing pad (code ran at an address the case never names as code), OTHER anything else.
;
; THE GROUPS (todo/capture-pending/cpuedge-core-recapture.md, cases a-r):
;  A  a transfer to an offset beyond the CS limit (FFFFh) in real and virtual 8086 mode: near
;     JMP/CALL EAX and o32 far JMP/CALL to 1F800h. A fault at the transfer pushes the
;     instruction's IP (at=INSN) and CALL pushes nothing; a fault at the fetch pushes the target
;     (ip=F800 in real mode, 0001F800 in V86) with CS the target's. Pads at the truncated target
;     (xxxx:F800, PAD1 near / PAD3 far) and at the linear address beyond the limit (PAD2/PAD4)
;     catch an executed target.
;  E  o32 PUSH DS/FS (and the controls PUSH EAX, and PUSH DS at SP=4) with SP=2 on a 16-bit
;     stack, real and V86 mode. m= is SS:FFF8..SS:0007 afterwards (filled with EE before); in
;     real mode a fault's own frame overwrites SS:FFFC..0001.
;  F  a task switch (JMP) from a 386 TSS to a 286 TSS, the outgoing upper halves 1357h (F-U1357)
;     or 0000h (F-U0000): t= the 286 task's EAX,ECX,EDX,EBX,ESP,EBP,ESI,EDI,EFLAGS as it found
;     them (its 16-bit images are 1001h-1008h, FLAGS 0002h).
;  G  REPNE SCASB / REPNE SCASW (DF=1) / REPE CMPSB / REPNE CMPSB whose first element completes
;     and whose second element is on a not-present page (#PF). pre= the flags before; the frame's
;     fl= against pre= and against the first element's flags, r= the counts and indexes.
;  B  task switches to a TSS below the minimum limit (386: 20h < 67h, 286: 2Ah < 2Bh): JMP/CALL
;     to the TSS, JMP/CALL through a task gate, INT through an IDT task gate, IRET with NT set
;     and a busy short back link; and the controls (a valid TSS by JMP and by IRET). This is also
;     group C (todo/capture-pending/cpuedge-core-recapture.md (c)): h= the outgoing TSS's EIP..GS
;     slots (0x20-0x5C), filled with A5A5A5A5 before the case, shows whether the outgoing state was
;     stored before the fault; bl= its back link, ty= the access bytes of GDT 30/38/40/48/58/60, ta=
;     whether the valid task's entry ran (and its TR).
;  D  an IDT gate beyond the IDT limit (LAST: the Intel manual's 9.4 answer is a shutdown): INT 40h
;     with limit FFh, #PF (vector 14) with limit 6Fh, INT 20h with limit 103h (the gate's first
;     four bytes inside the limit), and the control INT 40h with limit 07h (#GP and #DF also
;     beyond the limit: a triple fault on every model, which proves the reset return works).
;  H-O  the trial tables (the trial engine below): registers and FLAGS in, one snippet, then
;     t=<vv|-->,EAX,EBX,ECX,EDX,<FLAGS|pushed IP>;... per trial. H BSWAP with a 16-bit operand
;     size (and H-BSWAP-PM32: 66 0F C8 in 32-bit code); I the undefined flags of MUL/IMUL,
;     DIV/IDIV, AAM/AAD, AAA/AAS, DAA/DAS; J the reserved encodings of Table 9-3 and others (an
;     #UD is vector 06; ICEBP's DR6 in ECX; 0F 07 runs last before D; J-SHIFT4-6-AF: D0-D3 /4
;     beside /6 over several results and counts, two incoming FLAGS); K F2 and F3 together on
;     CMPS/SCAS; L real-mode stack accesses across FFFFh (POPA, PUSHA, POP, PUSH, RETF, IRET;
;     the ones whose fault frame may itself cross run one per row); M MOV r32,Sreg and MOV CR/DR
;     with mod != 11; N CR4, CPUID and the AC/ID toggles; O SGDT/SIDT with a 16-bit operand size.
;     A trial row's records before a reset are printed after o=RESET.
;  Q  is #DE contributory: DIV by zero whose gate names a not-present code segment (#NP(71h))
;     or an offset beyond the CS limit (#GP(0)): #DF, or the second exception delivered; the
;     controls #GP then #NP (#DF) and #UD then #NP (#NP(71h)).
;  R  a data breakpoint (DR0, write, 2 bytes) on the FLAGS slot of the frame an event pushes in
;     real mode: #UD, #GP, INT 30h, and the #DB of a data breakpoint (DR1) on a MOV; the control
;     #UD with DR0 elsewhere. R-DR6-STALE: DR6 B2|B3 set before one ordinary DR1 match on a MOV
;     (do stale bits survive a data #DB?); R-DB-TWO: one MOV matches DR0 and DR1 at once.
;     d6= DR6 after the case, hs= the handler stubs (9 bytes per vector:
;     a pushed IP of hs+9v is the handler's first instruction, hs+9v+6 its second).
;  P  (LAST, after D) a #PF whose own IDT gate lies on a not-present page (a #PF during the #PF
;     delivery: #DF, or a second #PF; CR2 tells the two faults apart, gl= the page N0 the first
;     one reads, the gate is at N0+2000h; vector 40h: the gate was read from N1's physical
;     memory, untranslated); P-GP-CTL is a #GP through the same IDT. If the CPU retries the #PF
;     delivery without end, P-PF-IDTPF does not come back (the id alone).
;  S  (only when named, /C:S) the segment rules outside plain protected mode: segs.inc.
; cpuedge_decode.py decodes a capture and names each row's answer against z486 and the references.
;
; MEMORY (offsets from the PSP; the COM owns its 64 KiB segment and the 192 KiB after it):
;   0100-  code and data        8000-  GDT, IDT, the real-mode vector table, the TSSs, the line
;   A000-CFFF  the page directory and table (4 KiB aligned inside)     D000-DFFF  ring-0 stack
;   E000-EFFF  the COM's own stack   F000-F6FF  the test stack (SP F700)   F800  PAD1
;   10800 PAD3   1F800 PAD2   20800 PAD4   22000-25FFF  the group-G pages   30000-3FFFF  group E's SS
;
; SAFETY / RESTORE. Both 8259s masked and IF=0 for each case; DOS's IDTR, CR0 (TS, PG cleared),
; the 8259 masks, port C (SHUT0) and 0000:0404 are put back after every case, A20 after a reset.
; GDTR and TR are left as the last protected-mode case loaded them (as cpusuite leaves them).
;
; BUILD: make -C tools/hwprobe cpuedge/cpuedge.com   (NASM)

        cpu 486
        org 0x100
        bits 16

SEL_C32         equ 0x08                ; code, base = the PSP, 64 KiB, D=1
SEL_FLAT        equ 0x10                ; data, base 0, 4 GiB
SEL_C16         equ 0x18                ; code, base = the PSP, 64 KiB, D=0
SEL_D16         equ 0x20                ; data, base = the PSP, 64 KiB, B=0
SEL_D32         equ 0x28                ; data, base = the PSP, 4 GiB, B=1
SEL_TSSH        equ 0x30                ; the harness task (386 TSS)
SEL_TSSA        equ 0x38                ; a valid 386 TSS
SEL_TSSS        equ 0x40                ; 386 TSS, limit 20h, available
SEL_TSSSB       equ 0x48                ; 386 TSS, limit 20h, busy
SEL_GATES       equ 0x50                ; task gate -> 40
SEL_T286        equ 0x58                ; 286 TSS, limit 2Bh
SEL_T286S       equ 0x60                ; 286 TSS, limit 2Ah
SEL_GATE286S    equ 0x68                ; task gate -> 60
GDT_LIM         equ 0x6F

NVEC            equ 0x41                ; vectors 0..40h
IDT_FULL        equ NVEC * 8 - 1

BUF_GDT         equ 0x8000
BUF_IDT         equ 0x8100
BUF_IVT         equ 0x8400
TSS_H           equ 0x8600
TSS_A           equ 0x8680
TSS_S           equ 0x8700
TSS_SB          equ 0x8780
TSS_286         equ 0x8800
TSS_286S        equ 0x8840
LINEBUF         equ 0x8900                ; to 97FF
RESBUF          equ 0x9800                ; group H-O trial records, to 9FFF
PGAREA          equ 0xA000
PM_STACK_TOP    equ 0xE000
TA_STACK        equ 0xDC00
T286_SP         equ 0xD800
MAIN_SP         equ 0xF000
TEST_SP         equ 0xF700
RM_HSTACK       equ 0xE800                ; the real-mode handler's own stack
PAD_OFF         equ 0xF800
A_TARGET        equ 0x0001F800
GOFF            equ 0x22000             ; group G's three pages (aligned up)
ESEG_PARAS      equ 0x3000              ; group E's SS = PSP + 3000h
NEED_PARAS      equ 0x4000

PAT             equ 0xA5A5A5A5

; ---------------------------------------------------------------- start
start:
        cld
        mov     sp, MAIN_SP
        mov     ax, cs
        mov     [psp], ax
        mov     [rmseg], ax
        movzx   eax, ax
        shl     eax, 4
        mov     [lin], eax
        ; virtual 8086 mode (EMM386) cannot run this
        smsw    ax
        test    al, 1
        jz      .rm_ok
        mov     dx, s_v86
        jmp     die
.rm_ok:
        mov     ax, [2]                 ; the PSP's top-of-memory segment
        sub     ax, [psp]
        cmp     ax, NEED_PARAS
        jae     .mem_ok
        mov     dx, s_mem
        jmp     die
.mem_ok:
        call    parse_args
        ; DOS's state
        mov     eax, cr0
        mov     [dos_cr0], eax
        o32 sidt [dos_idtr]
        in      al, 0x35
        mov     [portc], al
        in      al, 0x02
        mov     [imr_m], al
        in      al, 0x0A
        mov     [imr_s], al
        xor     ax, ax
        mov     es, ax
        mov     eax, [es:0x404]
        mov     [save404], eax
        push    cs
        pop     es
        call    a20_test
        ; the target segment of the far forms, the pads, the page tables, group G's pages
        mov     ax, [psp]
        add     ax, 0x100
        mov     [a_jf_seg], ax
        mov     [a_cf_seg], ax
        call    pads_init
        call    pg_init_fl
        ; the result file
        call    file_open
        mov     di, LINEBUF
        mov     si, s_begin
        call    puts
        mov     si, groups
        call    puts
        mov     si, s_psp
        call    puts
        mov     ax, [psp]
        call    hex4
        mov     si, s_top
        call    puts
        mov     ax, [2]
        call    hex4
        mov     si, s_a20
        call    puts
        mov     al, [a20_on]
        add     al, '0'
        stosb
        mov     si, s_cr0
        call    puts
        mov     eax, [dos_cr0]
        call    hex8
        mov     si, s_g
        call    puts
        mov     eax, [g_lin]
        call    hex8
        mov     si, s_pd
        call    puts
        mov     eax, [pd_lin]
        call    hex8
        call    line_end
        ; ---- the rows, in order; D (a shutdown on the Intel manual's reading) last
        mov     si, rows
.next:
        lodsw
        test    ax, ax
        jz      .done
        mov     bx, ax                  ; the row's name
        lodsw                           ; its function
        push    si
        mov     si, bx
        mov     bx, ax
        call    run_row
        pop     si
        jmp     .next
.done:
        mov     di, LINEBUF
        mov     si, s_end
        call    puts
        mov     ax, [nrows]
        call    hex4
        call    line_end
        mov     bx, [fh]
        mov     ah, 0x3E
        int     0x21
        mov     ax, 0x4C00
        int     0x21

die:    mov     ah, 0x09
        int     0x21
        mov     ax, 0x4C01
        int     0x21

; ---------------------------------------------------------------- arguments
; /C:letters  /X:letters  /S:id  /A  (a value after ':', '=' or nothing)
parse_args:
        mov     si, 0x81
        movzx   cx, byte [0x80]
        add     cx, si
.lp:    cmp     si, cx
        jae     .done
        lodsb
        cmp     al, '/'
        jne     .lp
        cmp     si, cx
        jae     .done
        lodsb
        or      al, 0x20
        cmp     al, 'a'
        jne     .nota
        mov     byte [append], 1
        jmp     .lp
.nota:  mov     bl, al
        cmp     bl, 's'
        je      .sname
        cmp     bl, 'c'
        je      .sel
        cmp     bl, 'x'
        jne     .lp
.sel:   cmp     si, cx
        jae     .done
        mov     al, [si]
        cmp     al, ':'
        je      .skip1
        cmp     al, '='
        jne     .val
.skip1: inc     si
.val:   cmp     bl, 'c'
        jne     .xval
        mov     di, groups              ; /C: replaces the list
        mov     byte [di], 0
.cval:  cmp     si, cx
        jae     .done
        lodsb
        or      al, 0x20
        cmp     al, 'a'
        jb      .lp
        cmp     al, 'z'
        ja      .lp
        mov     [di], al
        mov     byte [di+1], 0
        inc     di
        jmp     .cval
.xval:  cmp     si, cx
        jae     .done
        lodsb
        or      al, 0x20
        cmp     al, 'a'
        jb      .lp
        cmp     al, 'z'
        ja      .lp
        push    si
        mov     si, groups
.xs:    mov     ah, [si]
        test    ah, ah
        jz      .xe
        cmp     ah, al
        jne     .xn
        mov     byte [si], '-'
.xn:    inc     si
        jmp     .xs
.xe:    pop     si
        jmp     .xval
.done:  ret
.sname: cmp     si, cx
        jae     .done
        mov     al, [si]
        cmp     al, ':'
        je      .s1
        cmp     al, '='
        jne     .s2
.s1:    inc     si
.s2:    mov     di, after_name
        mov     byte [skip_on], 1
.s3:    cmp     si, cx
        jae     .s4
        lodsb
        cmp     al, ' '
        jbe     .s4
        cmp     al, '/'
        je      .s5
        cmp     al, 'a'
        jb      .s6
        cmp     al, 'z'
        ja      .s6
        sub     al, 0x20
.s6:    cmp     di, after_name + 31
        jae     .s3
        stosb
        jmp     .s3
.s5:    dec     si
.s4:    mov     byte [di], 0
        jmp     .lp

; ZF=1 when the strings at SI and DI are equal
streq:  push    si
        push    di
.l:     mov     al, [si]
        cmp     al, [di]
        jne     .x
        inc     si
        inc     di
        test    al, al
        jnz     .l
.x:     pop     di
        pop     si
        ret

; AL = a group letter (lower case); ZF=1 when it runs
group_on:
        push    si
        mov     si, groups
.l:     mov     ah, [si]
        test    ah, ah
        jz      .no
        inc     si
        cmp     ah, al
        jne     .l
        pop     si
        cmp     al, al
        ret
.no:    pop     si
        or      al, 1                   ; ZF=0 (AL is a letter, never 0)
        ret

; ---------------------------------------------------------------- one row
; SI = name, BX = the row's function. The name is committed first; the function sets the
; row variables and runs the case; the reset return comes back to .after as well.
run_row:
        cmp     byte [skip_on], 0       ; /S:id: every row up to and including id is left out
        je      .noskip
        mov     di, after_name
        call    streq
        jne     .skipped
        mov     byte [skip_on], 0
.skipped:
        ret
.noskip:
        mov     al, [si]
        or      al, 0x20
        call    group_on
        jz      .on
        ret
.on:    inc     word [nrows]
        mov     [row_fn], bx
        mov     di, LINEBUF
        call    puts
        call    line_commit             ; "<id>" on the disk before the case runs
        ; the row's state
        xor     ax, ax
        mov     [h_hit], al
        mov     [r_reset], al
        mov     [ta_hit], al
        mov     [f_hit], al
        mov     [row_extra], ax
        mov     [row_mode], al
        mov     dword [row_insn], 0xFFFFFFFF
        mov     dword [row_exit], 0xFFFFFFFF
        mov     dword [h_cr2], 0
        cli
        mov     al, 0xFF
        out     0x02, al
        out     0x0A, al
        ; THE RESET RETURN: SS:SP at 0000:0404 holds a far return to landing; SHUT0 = 0
        push    cs
        push    word landing
        xor     ax, ax
        mov     es, ax
        mov     [es:0x404], sp
        mov     [es:0x406], ss
        push    cs
        pop     es
        mov     al, 0x0E
        out     0x37, al
        call    word [row_fn]
        add     sp, 4
.after:
        cli
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        push    dword 2
        popfd
        xor     ax, ax
        mov     es, ax
        mov     eax, [save404]
        mov     [es:0x404], eax
        push    cs
        pop     es
        mov     al, [portc]
        out     0x35, al
        mov     al, [imr_m]
        out     0x02, al
        mov     al, [imr_s]
        out     0x0A, al
        sti
        ; the row's result
        mov     di, LINEBUF
        call    print_generic
        mov     bx, [row_extra]
        test    bx, bx
        jz      .noext
        cmp     byte [r_reset], 0
        je      .ext
        cmp     bx, t_extra             ; a trial row: the records before the reset
        je      .ext
        cmp     bx, s_extra
        jne     .noext
.ext:   call    bx
.noext: call    line_end
        ret

; The firmware's CPU-reset entry RETFs here with SS:SP as run_row armed them (+4).
landing:
        mov     [cs:r_edx], edx
        cli
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     byte [r_reset], 1
        cmp     byte [a20_on], 0
        je      .a20
        out     0xF2, al                ; the reset masked A20
.a20:   mov     eax, [dos_cr0]
        mov     cr0, eax
        o32 lidt [dos_idtr]
        jmp     run_row.after

; ---------------------------------------------------------------- the generic result fields
print_generic:
        cmp     byte [r_reset], 0
        je      .nr
        mov     si, s_oreset
        call    puts
        mov     eax, [r_edx]
        call    hex8
        ret
.nr:    cmp     byte [h_hit], 0
        jne     .exc
        mov     si, s_onone
        call    puts
        ret
.exc:   mov     si, s_oexc
        call    puts
        mov     eax, [h_vec]
        call    hex2
        ; the frame: real mode IP CS FLAGS; otherwise [ec] EIP CS EFLAGS
        mov     bx, h_frame
        mov     si, s_ec
        call    puts
        cmp     byte [row_mode], 0
        je      .noec
        mov     eax, [h_vec]
        cmp     eax, 31
        ja      .noec
        mov     ecx, (1 << 8) | (1 << 10) | (1 << 11) | (1 << 12) | (1 << 13) | (1 << 14) | (1 << 17)
        bt      ecx, eax
        jnc     .noec
        mov     eax, [bx]
        call    hex8
        add     bx, 4
        jmp     .ip
.noec:  mov     al, '-'
        stosb
.ip:    mov     si, s_ip
        call    puts
        mov     eax, [bx]
        mov     [h_ip], eax
        call    hex8
        mov     si, s_cs
        call    puts
        mov     eax, [bx+4]
        call    hex4
        mov     si, s_fl
        call    puts
        mov     eax, [bx+8]
        call    hex8
        ; at=
        mov     si, s_at
        call    puts
        mov     eax, [h_ip]
        mov     si, s_insn
        cmp     eax, [row_insn]
        je      .atp
        mov     si, s_exit
        cmp     eax, [row_exit]
        je      .atp
        mov     si, s_other
        cmp     dword [h_vec], 6
        jne     .atp
        mov     ax, [h_regs]            ; AX: the pad's marker
        cmp     ah, al
        jne     .atp
        sub     al, 0xA1
        cmp     al, 3
        ja      .atp
        mov     si, s_pad
        call    puts
        add     al, '1'
        stosb
        jmp     .atd
.atp:   call    puts
.atd:   mov     si, s_sp
        call    puts
        mov     eax, [h_sp]
        call    hex8
        mov     si, s_ss
        call    puts
        mov     ax, [h_ss]
        call    hex4
        mov     si, s_f
        call    puts
        mov     si, h_frame
        mov     cx, 10
        call    hexlist
        mov     si, s_r
        call    puts
        mov     si, h_regs
        mov     cx, 8
        call    hexlist
        mov     si, s_cr2
        call    puts
        mov     eax, [h_cr2]
        call    hex8
        mov     si, s_tr
        call    puts
        mov     ax, [h_tr]
        call    hex4
        ret

; SI = dwords, CX = count: "x,x,x"
hexlist:
.l:     lodsd
        call    hex8
        dec     cx
        jz      .d
        mov     al, ','
        stosb
        jmp     .l
.d:     ret

; ---------------------------------------------------------------- environment set-up
; The GDT, both TSS images, the IDT and the real-mode vector table, fresh for every case.
env_init:
        mov     byte [s_on], 0
        mov     dword [s_efl], 0
        push    es
        push    cs
        pop     es
        mov     di, BUF_GDT
        mov     cx, 0x80
        xor     al, al
        rep     stosb
        mov     ebp, [lin]
        mov     di, BUF_GDT + SEL_C32
        mov     eax, ebp
        mov     ebx, 0xFFFF
        mov     cx, 0x409B
        call    setdesc
        mov     di, BUF_GDT + SEL_FLAT
        xor     eax, eax
        mov     ebx, 0xFFFFF
        mov     cx, 0xC093
        call    setdesc
        mov     di, BUF_GDT + SEL_C16
        mov     eax, ebp
        mov     ebx, 0xFFFF
        mov     cx, 0x009B
        call    setdesc
        mov     di, BUF_GDT + SEL_D16
        mov     eax, ebp
        mov     ebx, 0xFFFF
        mov     cx, 0x0093
        call    setdesc
        mov     di, BUF_GDT + SEL_D32
        mov     eax, ebp
        mov     ebx, 0xFFFFF
        mov     cx, 0xC093
        call    setdesc
        mov     di, BUF_GDT + SEL_TSSH
        lea     eax, [ebp + TSS_H]
        mov     ebx, 0x67
        mov     cx, 0x0089
        call    setdesc
        mov     di, BUF_GDT + SEL_TSSA
        lea     eax, [ebp + TSS_A]
        mov     ebx, 0x67
        mov     cx, 0x0089
        call    setdesc
        mov     di, BUF_GDT + SEL_TSSS
        lea     eax, [ebp + TSS_S]
        mov     ebx, 0x20
        mov     cx, 0x0089
        call    setdesc
        mov     di, BUF_GDT + SEL_TSSSB
        lea     eax, [ebp + TSS_SB]
        mov     ebx, 0x20
        mov     cx, 0x008B
        call    setdesc
        mov     di, BUF_GDT + SEL_GATES
        mov     ax, SEL_TSSS
        call    settgate
        mov     di, BUF_GDT + SEL_T286
        lea     eax, [ebp + TSS_286]
        mov     ebx, 0x2B
        mov     cx, 0x0081
        call    setdesc
        mov     di, BUF_GDT + SEL_T286S
        lea     eax, [ebp + TSS_286S]
        mov     ebx, 0x2A
        mov     cx, 0x0081
        call    setdesc
        mov     di, BUF_GDT + SEL_GATE286S
        mov     ax, SEL_T286S
        call    settgate
        mov     word [gdtr], GDT_LIM
        lea     eax, [ebp + BUF_GDT]
        mov     [gdtr + 2], eax
        ; the harness TSS: ring-0 stack, the EIP..GS slots filled with the pattern
        mov     di, TSS_H
        mov     cx, 0x80
        xor     al, al
        rep     stosb
        mov     dword [TSS_H + 4], PM_STACK_TOP
        mov     dword [TSS_H + 8], SEL_D32
        mov     di, TSS_H + 0x20
        mov     eax, PAT
        mov     cx, 16
        rep     stosd
        mov     word [TSS_H + 0x66], 0x68
        ; the valid 386 task, and its copies behind the short descriptors
        mov     di, TSS_A
        mov     cx, 0x80
        xor     al, al
        rep     stosb
        mov     dword [TSS_A + 0x20], ta_entry
        mov     dword [TSS_A + 0x24], 2
        mov     dword [TSS_A + 0x38], TA_STACK
        mov     dword [TSS_A + 0x48], SEL_D32
        mov     dword [TSS_A + 0x4C], SEL_C32
        mov     dword [TSS_A + 0x50], SEL_D32
        mov     dword [TSS_A + 0x54], SEL_D32
        mov     dword [TSS_A + 0x58], SEL_D32
        mov     dword [TSS_A + 0x5C], SEL_D32
        mov     word [TSS_A + 0x66], 0x68
        mov     si, TSS_A
        mov     di, TSS_S
        mov     cx, 0x80
        rep     movsb
        mov     si, TSS_A
        mov     di, TSS_SB
        mov     cx, 0x80
        rep     movsb
        ; the 286 task (and its copy behind the short descriptor)
        mov     di, TSS_286
        mov     cx, 0x40
        xor     al, al
        rep     stosb
        mov     word [TSS_286 + 0x0E], t286_entry
        mov     word [TSS_286 + 0x10], 0x0002
        mov     word [TSS_286 + 0x12], 0x1001
        mov     word [TSS_286 + 0x14], 0x1002
        mov     word [TSS_286 + 0x16], 0x1003
        mov     word [TSS_286 + 0x18], 0x1004
        mov     word [TSS_286 + 0x1A], T286_SP
        mov     word [TSS_286 + 0x1C], 0x1006
        mov     word [TSS_286 + 0x1E], 0x1007
        mov     word [TSS_286 + 0x20], 0x1008
        mov     word [TSS_286 + 0x22], SEL_D16
        mov     word [TSS_286 + 0x24], SEL_C16
        mov     word [TSS_286 + 0x26], SEL_D16
        mov     word [TSS_286 + 0x28], SEL_D16
        mov     si, TSS_286
        mov     di, TSS_286S
        mov     cx, 0x40
        rep     movsb
        ; the IDT: interrupt gates to the stubs; 30h/31h task gates to the short TSSs
        mov     di, BUF_IDT
        mov     bx, pm_stubs
        mov     cx, NVEC
.idt:   mov     [di], bx
        mov     word [di + 2], SEL_C32
        mov     word [di + 4], 0x8E00
        mov     word [di + 6], 0
        add     bx, PM_STUB_SIZE
        add     di, 8
        loop    .idt
        mov     di, BUF_IDT + 0x30 * 8
        mov     ax, SEL_TSSS
        call    settgate
        mov     di, BUF_IDT + 0x31 * 8
        mov     ax, SEL_T286S
        call    settgate
        mov     word [pm_idtr], IDT_FULL
        lea     eax, [ebp + BUF_IDT]
        mov     [pm_idtr + 2], eax
        ; the real-mode vector table
        mov     di, BUF_IVT
        mov     bx, rm_stubs
        mov     cx, NVEC
        mov     dx, [psp]
.ivt:   mov     [di], bx
        mov     [di + 2], dx
        add     bx, RM_STUB_SIZE
        add     di, 4
        loop    .ivt
        mov     word [rm_idtr], NVEC * 4 - 1
        lea     eax, [ebp + BUF_IVT]
        mov     [rm_idtr + 2], eax
        pop     es
        ret

; DI = descriptor, EAX = base, EBX = raw limit (20 bits), CL = access byte, CH = G/DB nibble
setdesc:
        mov     [di], bx
        mov     [di + 2], ax
        shr     eax, 16
        mov     [di + 4], al
        mov     [di + 7], ah
        mov     [di + 5], cl
        shr     ebx, 16
        and     bl, 0x0F
        or      bl, ch
        mov     [di + 6], bl
        ret

; DI = descriptor, AX = the TSS selector: a task gate, DPL 0
settgate:
        mov     word [di], 0
        mov     [di + 2], ax
        mov     word [di + 4], 0x8500
        mov     word [di + 6], 0
        ret

; ---------------------------------------------------------------- A20 (as cpusuite.asm does)
a20_test:
        push    ds
        push    es
        xor     ax, ax
        mov     ds, ax
        dec     ax
        mov     es, ax
        mov     si, 0x0080
        mov     di, 0x0090
        mov     cx, 8
        repe    cmpsw
        pop     es
        pop     ds
        setne   byte [a20_on]
        ret

; ---------------------------------------------------------------- the pads (group A)
; PAD1 PSP:F800, PAD3 (PSP+100h):F800 = PSP linear +10800h, PAD2 PSP linear + 1F800h, PAD4 +20800h:
; mov ax, 0xAnAn / ud2
pads_init:
        push    es
        mov     bx, [psp]
        mov     es, bx
        mov     di, PAD_OFF
        mov     ax, 0xA1A1
        call    .one
        lea     ax, [bx + 0x100]
        mov     es, ax
        mov     ax, 0xA3A3
        call    .one
        lea     ax, [bx + 0x1000]
        mov     es, ax
        mov     ax, 0xA2A2
        call    .one
        lea     ax, [bx + 0x1100]
        mov     es, ax
        mov     ax, 0xA4A4
        call    .one
        pop     es
        ret
.one:   mov     byte [es:di], 0xB8
        mov     [es:di + 1], ax
        mov     word [es:di + 3], 0x0B0F
        mov     word [es:di + 5], 0x0B0F
        ret

; ---------------------------------------------------------------- paging (groups G and D)
; The first 4 MiB identity-mapped, supervisor, writable; group G's pages N0 and N1 not present.
pg_init:
        mov     eax, [lin]
        add     eax, PGAREA + 0xFFF
        and     eax, ~0xFFF
        mov     [pd_lin], eax
        mov     ebx, eax
        sub     ebx, [lin]              ; its offset in the segment
        mov     di, bx
        mov     cx, 0x400
        xor     eax, eax
        rep     stosd                   ; the directory
        mov     eax, [pd_lin]
        add     eax, 0x1000
        or      eax, 3
        mov     [bx], eax               ; PDE 0
        add     bx, 0x1000
        mov     di, bx                  ; the table
        mov     eax, 3
        mov     cx, 0x400
.pt:    stosd
        add     eax, 0x1000
        loop    .pt
        mov     eax, [lin]
        add     eax, GOFF + 0xFFF
        and     eax, ~0xFFF
        mov     [g_lin], eax            ; N0; P = +1000h; N1 = +2000h
        shr     eax, 12
        shl     ax, 2
        mov     si, bx
        add     si, ax
        mov     dword [si], 0
        mov     dword [si + 8], 0
        ret

; EAX = linear address < 1 MiB -> ES:DI
lin2es:
        mov     edi, eax
        shr     eax, 4
        mov     es, ax
        and     di, 0x0F
        ret

; ---------------------------------------------------------------- real mode / V86 runners
; rm_run: the 16-bit body [row_body] in real mode on PSP:TEST_SP with the COM's vector table;
; any vector returns through rm_common to rm_run's caller.
rm_run:
        mov     [rm_sp2], sp
        o32 lidt [rm_idtr]
        mov     ax, cs
        mov     ss, ax
        mov     sp, TEST_SP
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        jmp     word [cs:row_body]

; real-mode stubs: push byte v / jmp rm_common
; real-mode stubs: the vector into h_vecb, then rm_common. Nothing is pushed on the faulting
; stack beyond the CPU's own frame: rm_common moves to its own stack before it saves anything,
; and reads the frame bytewise (a frame at an odd SP may end across FFFFh).
RM_STUB_SIZE    equ 9
rm_stubs:
%assign v 0
%rep NVEC
        mov     byte [cs:h_vecb], v
        jmp     near rm_common
%assign v v+1
%endrep

rm_common:
        mov     [cs:h_ss], ss
        mov     [cs:h_sp16], sp
        cmp     byte [cs:s_on], 0       ; group S: the stack may be the one under test
        jne     s_trap
        mov     ss, [cs:psp]
        mov     sp, RM_HSTACK
        pushad
        mov     bp, sp
        push    cs
        pop     ds
        movzx   eax, byte [h_vecb]
        mov     [h_vec], eax
        mov     es, [h_ss]
        mov     si, [h_sp16]
        mov     bx, h_frame
        mov     cx, 10
.fr:    movzx   eax, byte [es:si]
        inc     si
        mov     ah, [es:si]
        inc     si
        mov     [bx], eax
        add     bx, 4
        loop    .fr
        mov     bx, h_regs
        mov     si, 28
.rg:    mov     eax, [ss:bp + si]
        mov     [bx], eax
        add     bx, 4
        sub     si, 4
        jns     .rg
        movzx   eax, word [h_sp16]
        mov     [h_sp], eax
        mov     word [h_tr], 0
        mov     byte [h_hit], 1
        cli
        mov     ax, cs
        mov     ss, ax
        mov     sp, [rm_sp2]
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        o32 lidt [dos_idtr]
        push    dword 2
        popfd
        ret

; v86_run: the same 16-bit body in virtual 8086 mode (IOPL 0), CS=DS=ES=FS=GS=SS=PSP, SP=TEST_SP
v86_run:
        mov     byte [row_mode], 1
        mov     dword [pm_body], v86_go
        jmp     pm_enter

; ---------------------------------------------------------------- protected mode
; pm_enter: GDT, IDT ([pm_idtr], its limit set by the row), PE, LTR 30h, then [pm_body] (32-bit,
; ring 0, SS:ESP = 28h:PM_STACK_TOP). Every exit goes through pm_back to pm_enter's caller.
pm_enter:
        mov     [rm_sp], sp
        cli
        o32 lgdt [gdtr]
        o32 lidt [pm_idtr]
        mov     eax, cr0
        or      al, 1
        mov     cr0, eax
        jmp     dword SEL_C32:pm32
        bits 32
pm32:
        mov     ax, SEL_D32
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        mov     esp, PM_STACK_TOP
        mov     [pm_esp], esp
        mov     ax, SEL_TSSH
        ltr     ax
        jmp     dword [pm_body]

pm_back:
        mov     eax, cr0
        and     eax, 0x7FFFFFFF         ; paging off
        mov     cr0, eax
        clts
        mov     ax, SEL_D16
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        jmp     SEL_C16:back16
        bits 16
back16:
        mov     eax, cr0
        and     al, 0xFE
        mov     cr0, eax
        db      0xEA
        dw      rm_back
rmseg:  dw      0
rm_back:
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        mov     ss, ax
        mov     sp, [rm_sp]
        mov     eax, [dos_cr0]
        mov     cr0, eax
        xor     eax, eax
        mov     cr3, eax
        o32 lidt [dos_idtr]
        push    dword 2
        popfd
        ret

        bits 32
; protected-mode stubs: push byte v / jmp pm_common
PM_STUB_SIZE    equ 7
pm_stubs:
%assign v 0
%rep NVEC
        push    byte v
        jmp     near pm_common
%assign v v+1
%endrep

pm_common:
        pushad
        mov     ebp, esp
        mov     bx, ss
        movzx   ebx, bx
        lar     eax, ebx
        bt      eax, 22
        jc      .big
        movzx   ebp, bp                 ; a 16-bit stack
.big:   mov     ax, SEL_D32
        mov     ds, ax
        mov     es, ax
        mov     eax, [ss:ebp + 32]
        mov     [h_vec], eax
        xor     esi, esi
.fr:    mov     eax, [ss:ebp + esi * 4 + 36]
        mov     [h_frame + esi * 4], eax
        inc     esi
        cmp     esi, 10
        jb      .fr
        xor     esi, esi
.rg:    mov     eax, [ss:ebp + 28]
        mov     [h_regs + esi * 4], eax
        sub     ebp, 4
        inc     esi
        cmp     esi, 8
        jb      .rg
        add     ebp, 32 + 36
        mov     [h_sp], ebp
        mov     [h_ss], ss
        mov     eax, cr2
        mov     [h_cr2], eax
        str     ax
        mov     [h_tr], ax
        mov     byte [h_hit], 1
        mov     ax, SEL_D32
        mov     ss, ax
        mov     esp, [pm_esp]
        jmp     pm_back

; the V86 entry: IRETD to PSP:[row_body] with VM=1, IOPL=0
v86_go:
        movzx   eax, word [psp]
        push    eax                     ; GS
        push    eax                     ; FS
        push    eax                     ; DS
        push    eax                     ; ES
        push    eax                     ; SS
        push    dword TEST_SP
        push    dword 0x00020002
        push    eax                     ; CS
        movzx   eax, word [row_body]
        push    eax
        iretd

; the valid 386 task's entry (groups B): records that it ran and its TR
ta_entry:
        mov     ax, SEL_D32
        mov     ds, ax
        mov     byte [ta_hit], 1
        str     ax
        mov     [ta_tr], ax
        mov     ss, [cs:ta_ss]
        mov     esp, [pm_esp]
        jmp     pm_back
ta_ss:  dw      SEL_D32

        bits 16
; the 286 task's entry (group F): what it found in the 32-bit registers, then back to TSS_H
t286_entry:
        mov     [f_regs + 0], eax
        mov     [f_regs + 4], ecx
        mov     [f_regs + 8], edx
        mov     [f_regs + 12], ebx
        mov     [f_regs + 16], esp
        mov     [f_regs + 20], ebp
        mov     [f_regs + 24], esi
        mov     [f_regs + 28], edi
        pushfd
        pop     eax
        mov     [f_regs + 32], eax
        mov     byte [f_hit], 1
        jmp     SEL_TSSH:0
        bits 32

; ---------------------------------------------------------------- group bodies (protected mode)
; B: the registers named, then the transfer at [row_op]
b_go:
        mov     eax, 0x0C0C0C01
        mov     ecx, 0x0C0C0C02
        mov     edx, 0x0C0C0C03
        mov     ebx, 0x0C0C0C04
        mov     ebp, 0x0C0C0C05
        mov     esi, 0x0C0C0C06
        mov     edi, 0x0C0C0C07
        jmp     dword [row_op]
b_jmp_tss:      jmp     SEL_TSSS:0
                jmp     pm_back
b_jmp_gate:     jmp     SEL_GATES:0
                jmp     pm_back
b_call_tss:     call    SEL_TSSS:0
                jmp     pm_back
b_call_gate:    call    SEL_GATES:0
                jmp     pm_back
b_int_gate:     int     0x30
                jmp     pm_back
b_jmp_286:      jmp     SEL_T286S:0
                jmp     pm_back
b_jmp_286g:     jmp     SEL_GATE286S:0
                jmp     pm_back
b_int_286g:     int     0x31
                jmp     pm_back
b_jmp_tssa:     jmp     SEL_TSSA:0
                jmp     pm_back
b_iret_nt:      pushfd
                or      dword [esp], 0x4000
                popfd
b_iret_nt_i:    iretd
                jmp     pm_back

; F: upper halves [f_upper], then JMP to the 286 TSS; the 286 task JMPs back to f_ret
f_go:
        mov     eax, [f_upper]
        mov     ebx, eax
        mov     ecx, eax
        mov     edx, eax
        mov     esi, eax
        mov     edi, eax
        mov     ebp, eax
        mov     ax, 0xAA01
        mov     cx, 0xAA02
        mov     dx, 0xAA03
        mov     bx, 0xAA04
        mov     bp, 0xAA05
        mov     si, 0xAA06
        mov     di, 0xAA07
f_jmp:  jmp     SEL_T286:0
        mov     ax, SEL_D32
        mov     ds, ax
        mov     ss, ax
        mov     esp, [pm_esp]
        jmp     pm_back

; G: paging on, the registers and flags of the row, the string instruction at [row_op]
g_go:
        mov     eax, [pd_lin]
        mov     cr3, eax
        mov     eax, cr0
        or      eax, 0x80000000
        mov     cr0, eax
        jmp     .pg
.pg:    mov     ax, SEL_FLAT
        mov     es, ax
        mov     ecx, [g_ecx]
        mov     esi, [g_esi]
        mov     edi, [g_edi]
        mov     ebx, [row_op]
        push    dword [g_pre]
        mov     eax, [g_eax]
        mov     dx, SEL_FLAT
        mov     ds, dx
        popfd
        jmp     ebx
g_scasb:        repne   scasb
                jmp     g_end
g_scasw:        repne   scasw
                jmp     g_end
g_repe_cmpsb:   repe    cmpsb
                jmp     g_end
g_repne_cmpsb:  repne   cmpsb
                jmp     g_end
g_end:  cld
        mov     ax, SEL_D32
        mov     ds, ax
        jmp     pm_back

; D: the IDT limit is the row's; the event at [row_op]
d_go:
        jmp     dword [row_op]
d_int40:        int     0x40
                jmp     pm_back
d_int20:        int     0x20
                jmp     pm_back
d_pf:           mov     eax, [pd_lin]
                mov     cr3, eax
                mov     eax, cr0
                or      eax, 0x80000000
                mov     cr0, eax
                jmp     .pg
.pg:            mov     ebx, [g_lin]
                add     ebx, 0x2000
                mov     ax, SEL_FLAT
                mov     es, ax
d_pf_i:         mov     eax, [es:ebx]
                jmp     pm_back

        bits 16
; ---------------------------------------------------------------- group bodies (real / V86)
; A: the transfer; each ends in UD2 (EXIT) should the transfer fall through
a_jn:   mov     eax, A_TARGET
a_jn_i: jmp     eax
a_jn_x: ud2
a_cn:   mov     eax, A_TARGET
a_cn_i: call    eax
a_cn_x: ud2
a_jf:
a_jf_i: db      0x66, 0xEA
        dd      A_TARGET
a_jf_seg: dw    0
a_jf_x: ud2
a_cf:
a_cf_i: db      0x66, 0x9A
        dd      A_TARGET
a_cf_seg: dw    0
a_cf_x: ud2

; E: SS = PSP + 3000h, the SP and segment values of the row, then the push
e_pre:  mov     ax, [cs:e_ss]
        mov     ss, ax
        mov     sp, [cs:e_sp]
        mov     ax, 0x4321
        mov     ds, ax
        mov     ax, 0x8765
        mov     fs, ax
        mov     eax, 0x11223344
        jmp     word [cs:row_op]
e_ds:   o32 push ds
e_ds_x: ud2
e_fs:   o32 push fs
e_fs_x: ud2
e_eax:  push    eax
e_eax_x: ud2

; ---------------------------------------------------------------- the row functions
; each: env_init, the row's variables, the runner; extras printed by [row_extra]

r_a_rm_jn:      call    env_init
                mov     bx, a_jn
                mov     cx, a_jn_i
                mov     dx, a_jn_x
                jmp     a_rm
r_a_rm_cn:      call    env_init
                mov     bx, a_cn
                mov     cx, a_cn_i
                mov     dx, a_cn_x
                jmp     a_rm
r_a_rm_jf:      call    env_init
                mov     bx, a_jf
                mov     cx, a_jf_i
                mov     dx, a_jf_x
                jmp     a_rm
r_a_rm_cf:      call    env_init
                mov     bx, a_cf
                mov     cx, a_cf_i
                mov     dx, a_cf_x
                jmp     a_rm
r_a_v_jn:       call    env_init
                mov     bx, a_jn
                mov     cx, a_jn_i
                mov     dx, a_jn_x
                jmp     a_v86
r_a_v_cn:       call    env_init
                mov     bx, a_cn
                mov     cx, a_cn_i
                mov     dx, a_cn_x
                jmp     a_v86
r_a_v_jf:       call    env_init
                mov     bx, a_jf
                mov     cx, a_jf_i
                mov     dx, a_jf_x
                jmp     a_v86
r_a_v_cf:       call    env_init
                mov     bx, a_cf
                mov     cx, a_cf_i
                mov     dx, a_cf_x
                jmp     a_v86
a_rm:   call    a_vars
        jmp     rm_run
a_v86:  call    a_vars
        jmp     v86_run
a_vars: mov     [row_body], bx
        movzx   ecx, cx
        mov     [row_insn], ecx
        movzx   edx, dx
        mov     [row_exit], edx
        ret

; E rows: CX = the push, DX = its exit, AX = SP
%macro EROW 5   ; label, push, exit, sp, runner
%1:     call    env_init
        mov     word [row_op], %2
        mov     dword [row_insn], %2
        mov     dword [row_exit], %3
        mov     word [e_sp], %4
        call    e_fill
        mov     word [row_body], e_pre
        mov     word [row_extra], e_extra
        jmp     %5
%endmacro
EROW r_e_rm_ds2, e_ds, e_ds_x, 2, rm_run
EROW r_e_rm_fs2, e_fs, e_fs_x, 2, rm_run
EROW r_e_rm_eax2, e_eax, e_eax_x, 2, rm_run
EROW r_e_rm_ds4, e_ds, e_ds_x, 4, rm_run
EROW r_e_v_ds2, e_ds, e_ds_x, 2, v86_run
EROW r_e_v_fs2, e_fs, e_fs_x, 2, v86_run
EROW r_e_v_eax2, e_eax, e_eax_x, 2, v86_run
EROW r_e_v_ds4, e_ds, e_ds_x, 4, v86_run

; SS:FFF0..SS:000F <- EE
e_fill:
        mov     ax, [psp]
        add     ax, ESEG_PARAS
        mov     [e_ss], ax
        push    es
        mov     es, ax
        mov     di, 0xFFF0
        mov     cx, 8
        mov     ax, 0xEEEE
        rep     stosw
        xor     di, di
        mov     cx, 8
        rep     stosw
        pop     es
        ret
e_extra:
        mov     si, s_m
        call    puts
        push    ds
        mov     ds, [e_ss]
        mov     si, 0xFFF8
        mov     cx, 16
.l:     lodsb
        call    hex2
        loop    .l
        pop     ds
        ret

; F rows
%macro FROW 2
%1:     call    env_init
        mov     dword [f_upper], %2
        mov     dword [row_insn], f_jmp
        mov     word [row_extra], f_extra
        mov     byte [row_mode], 1
        mov     dword [pm_body], f_go
        jmp     pm_enter
%endmacro
FROW r_f_1357, 0x13570000
FROW r_f_0000, 0x00000000
f_extra:
        mov     si, s_t
        call    puts
        cmp     byte [f_hit], 0
        jne     .r
        mov     al, '-'
        stosb
        ret
.r:     mov     si, f_regs
        mov     cx, 9
        jmp     hexlist

; G rows: op, ECX, ESI offset, EDI offset (from the present page P), EAX, flags before,
; and the bytes planted: (offset, value) x2
%macro GROW 10
%1:     call    env_init
        mov     dword [row_op], %2
        mov     dword [row_insn], %2
        mov     dword [g_ecx], %3
        mov     eax, [g_lin]
        add     eax, 0x1000 + %4
        mov     [g_esi], eax
        mov     eax, [g_lin]
        add     eax, 0x1000 + %5
        mov     [g_edi], eax
        mov     dword [g_eax], %6
        mov     dword [g_pre], %7
        mov     bx, %8
        mov     ax, (%9) & 0xFFFF
        call    g_plant
        mov     bx, %10
        mov     ax, (%9) >> 16
        call    g_plant
        mov     word [row_extra], g_extra
        mov     byte [row_mode], 1
        mov     dword [pm_body], g_go
        jmp     pm_enter
%endmacro
; REPNE SCASB, DF=0: [P+FFF] = 80h vs AL 00h (not equal), then [P+1000h] = N1
GROW r_g_scasb, g_scasb, 5, 0, 0xFFF, 0x00, 0x46, 0xFFF, 0x00800080, 0xFFF
; REPNE SCASW, DF=1: [P] = 8000h vs AX 0000h, then [P-2] = N0 (the lockstep B13 shape)
GROW r_g_scasw, g_scasw, 9, 0, 0, 0x0000, 0x446, 0x000, 0x00800000, 0x001
; REPE CMPSB: [P+FFF] = 33h, [P+100h] = 33h (equal), then ESI = P+1000h = N1
GROW r_g_repecmps, g_repe_cmpsb, 5, 0xFFF, 0x100, 0, 0x893, 0xFFF, 0x00330033, 0x100
; REPNE CMPSB: [P+200h] = 10h, [P+FFF] = 90h (not equal), then EDI = P+1000h = N1
GROW r_g_repnecmps, g_repne_cmpsb, 5, 0x200, 0xFFF, 0, 0x46, 0x200, 0x00900010, 0xFFF
; BX = offset from P, AL = the byte
g_plant:
        push    es
        push    ax
        mov     eax, [g_lin]
        add     eax, 0x1000
        movzx   ebx, bx
        add     eax, ebx
        call    lin2es
        pop     ax
        mov     [es:di], al
        pop     es
        ret
g_extra:
        mov     si, s_pre
        call    puts
        mov     eax, [g_pre]
        call    hex8
        mov     si, s_gp
        call    puts
        mov     eax, [g_lin]
        add     eax, 0x1000
        jmp     hex8

; B rows: op, insn, back link (0 none), 38h made busy (1)
%macro BROW 5
%1:     call    env_init
        mov     dword [row_op], %2
        mov     dword [row_insn], %3
        mov     word [TSS_H], %4
%if %5
        mov     byte [BUF_GDT + SEL_TSSA + 5], 0x8B
%endif
        mov     word [row_extra], b_extra
        mov     byte [row_mode], 1
        mov     dword [pm_body], b_go
        jmp     pm_enter
%endmacro
BROW r_b_jmp_tssa, b_jmp_tssa, b_jmp_tssa, 0, 0
BROW r_b_jmp_tss, b_jmp_tss, b_jmp_tss, 0, 0
BROW r_b_jmp_gate, b_jmp_gate, b_jmp_gate, 0, 0
BROW r_b_call_tss, b_call_tss, b_call_tss, 0, 0
BROW r_b_call_gate, b_call_gate, b_call_gate, 0, 0
BROW r_b_int_gate, b_int_gate, b_int_gate, 0, 0
BROW r_b_iret_nt, b_iret_nt, b_iret_nt_i, SEL_TSSSB, 0
BROW r_b_iret_nta, b_iret_nt, b_iret_nt_i, SEL_TSSA, 1
BROW r_b_jmp_286, b_jmp_286, b_jmp_286, 0, 0
BROW r_b_jmp_286g, b_jmp_286g, b_jmp_286g, 0, 0
BROW r_b_int_286g, b_int_286g, b_int_286g, 0, 0
b_extra:
        mov     si, s_h
        call    puts
        mov     si, TSS_H + 0x20
        mov     cx, 16
        call    hexlist
        mov     si, s_bl
        call    puts
        mov     ax, [TSS_H]
        call    hex4
        mov     si, s_ty
        call    puts
        mov     bx, ty_list
.t:     mov     si, [bx]
        test    si, si
        jz      .td
        mov     al, [BUF_GDT + si + 5]
        call    hex2
        add     bx, 2
        cmp     word [bx], 0
        je      .td
        mov     al, ','
        stosb
        jmp     .t
.td:    mov     si, s_ta
        call    puts
        mov     al, [ta_hit]
        add     al, '0'
        stosb
        mov     al, ':'
        stosb
        mov     ax, [ta_tr]
        jmp     hex4
ty_list: dw SEL_TSSH, SEL_TSSA, SEL_TSSS, SEL_TSSSB, SEL_T286, SEL_T286S, 0

; D rows: op, insn, IDT limit
%macro DROW 4
%1:     call    env_init
        mov     dword [row_op], %2
        mov     dword [row_insn], %3
        mov     word [pm_idtr], %4
        mov     byte [row_mode], 1
        mov     dword [pm_body], d_go
        jmp     pm_enter
%endmacro
DROW r_d_int40, d_int40, d_int40, 0x00FF
DROW r_d_pf, d_pf, d_pf_i, 0x006F
DROW r_d_int20, d_int20, d_int20, 0x0103
DROW r_d_ctl, d_int40, d_int40, 0x0007

; ---------------------------------------------------------------- groups H-O: the trial engine
; A table row runs each entry {snippet, EAX, EBX, ECX, EDX} once per FLAGS value of its list, in
; real mode with the COM's vector table: the registers and FLAGS are loaded, the snippet is
; CALLed (it ends in RET with SS:SP as it found them), and EAX EBX ECX EDX and FLAGS are recorded;
; if a vector is taken instead, its number, the registers at the handler and the pushed IP are.
; Printed as t=<vv|-->,EAX,EBX,ECX,EDX,FLAGS-or-IP;... (outer loop FLAGS, inner loop entries).
T_SIZE          equ 18
REC_T           equ 21

%macro TE 5
        dw      %1
        dd      %2, %3, %4, %5
%endmacro
%macro TROW 5   ; label, table, flags list, want DR6 (in ECX), -
%1:     call    env_init
        mov     word [t_tab], %2
        mov     word [t_cnt], (%2_end - %2) / T_SIZE
        mov     word [t_flist], %3
        mov     byte [t_wdr6], %4
        mov     word [row_extra], t_extra
        jmp     trials
%endmacro

trials:
        mov     ax, [psp]
        add     ax, ESEG_PARAS
        mov     [l_ss], ax
        mov     word [t_wp], RESBUF
        mov     bx, [t_flist]
.fl:    mov     ax, [bx]
        test    ax, ax
        jz      .done
        mov     [t_fin], ax
        mov     si, [t_tab]
        mov     cx, [t_cnt]
.e:     push    bx
        push    cx
        push    si
        call    trial_one
        pop     si
        pop     cx
        pop     bx
        add     si, T_SIZE
        loop    .e
        add     bx, 2
        jmp     .fl
.done:  mov     byte [h_hit], 0
        ret

trial_one:
        cmp     byte [t_wdr6], 0
        je      .nd
        xor     eax, eax
        mov     dr6, eax
.nd:    o32 lidt [rm_idtr]
        push    word .faulted
        mov     [rm_sp2], sp
        mov     ax, [si]
        mov     [t_code], ax
        mov     eax, [si + 2]
        mov     ebx, [si + 6]
        mov     ecx, [si + 10]
        mov     edx, [si + 14]
        push    word [t_fin]
        popf
        call    word [cs:t_code]
        pushfd
        pop     dword [cs:t_fl]
        mov     [cs:t_eax], eax
        mov     [cs:t_ebx], ebx
        mov     [cs:t_ecx], ecx
        mov     [cs:t_edx], edx
        mov     byte [cs:t_vec], 0xFF
        add     sp, 2
        jmp     .rec
.faulted:
        mov     al, [h_vec]
        mov     [t_vec], al
        mov     eax, [h_regs]
        mov     [t_eax], eax
        mov     eax, [h_regs + 12]
        mov     [t_ebx], eax
        mov     eax, [h_regs + 4]
        mov     [t_ecx], eax
        mov     eax, [h_regs + 8]
        mov     [t_edx], eax
        mov     eax, [h_frame]
        mov     [t_fl], eax
.rec:   cli
        cld
        mov     ax, cs
        mov     ds, ax
        mov     es, ax
        mov     fs, ax
        mov     gs, ax
        cmp     byte [t_wdr6], 0
        je      .nr
        mov     eax, dr6
        mov     [t_ecx], eax
.nr:    o32 lidt [dos_idtr]
        mov     di, [t_wp]
        mov     al, [t_vec]
        stosb
        mov     si, t_eax
        mov     cx, 20
        rep     movsb
        mov     [t_wp], di
        ret

t_extra:
        mov     si, s_t
        call    puts
        mov     si, RESBUF
.r:     cmp     si, [t_wp]
        jae     .d
        lodsb
        cmp     al, 0xFF
        jne     .v
        mov     ax, '--'
        stosw
        jmp     .w
.v:     call    hex2
.w:     mov     cx, 5
.x:     mov     al, ','
        stosb
        lodsd
        call    hex8
        loop    .x
        mov     al, ';'
        stosb
        jmp     .r
.d:     ret

; ---- H: BSWAP with a 16-bit operand size
h_bsw16:        db      0x0F, 0xC8              ; bswap (e)ax, no 66h in 16-bit code
                ret
h_bsw32:        db      0x66, 0x0F, 0xC8        ; bswap eax
                ret
h_bsw16b:       db      0x0F, 0xCB              ; bswap (e)bx
                ret
th_bswap:
        TE h_bsw16, 0x11223344, 0x55667788, 0, 0
        TE h_bsw32, 0x11223344, 0x55667788, 0, 0
        TE h_bsw16b, 0x11223344, 0x55667788, 0, 0
th_bswap_end:
; in 32-bit code: 66 0F C8 (16-bit operand size) and 0F C8
        bits 32
h_pm_go:
        mov     eax, 0x11223344
        db      0x66, 0x0F, 0xC8
        mov     [t_eax], eax
        mov     eax, 0x11223344
        db      0x0F, 0xC8
        mov     [t_ebx], eax
        jmp     pm_back
        bits 16
r_h_pm: call    env_init
        mov     word [row_extra], h_extra
        mov     byte [row_mode], 1
        mov     dword [pm_body], h_pm_go
        jmp     pm_enter
h_extra:
        mov     si, s_o16
        call    puts
        mov     eax, [t_eax]
        call    hex8
        mov     si, s_o32
        call    puts
        mov     eax, [t_ebx]
        jmp     hex8

; ---- I: the undefined flags (each entry runs under every FLAGS value of the row's list)
i_mul8:         mul     bl
                ret
i_mul16:        mul     bx
                ret
i_mul32:        mul     ebx
                ret
i_imul8:        imul    bl
                ret
i_imul16:       imul    bx
                ret
i_imul32:       imul    ebx
                ret
i_imul2w:       imul    ax, bx
                ret
i_imul2d:       imul    eax, ebx
                ret
i_imul3b:       imul    ax, bx, byte 7
                ret
i_imul3w:       imul    ax, bx, word 0x1234
                ret
i_div8:         div     bl
                ret
i_div16:        div     bx
                ret
i_div32:        div     ebx
                ret
i_idiv8:        idiv    bl
                ret
i_idiv16:       idiv    bx
                ret
i_idiv32:       idiv    ebx
                ret
i_aam:          aam
                ret
i_aad:          aad
                ret
i_aaa:          aaa
                ret
i_aas:          aas
                ret
i_daa:          daa
                ret
i_das:          das
                ret

ti_mul8:
        TE i_mul8, 0x00, 0x00, 0, 0
        TE i_mul8, 0x01, 0x01, 0, 0
        TE i_mul8, 0x10, 0x10, 0, 0
        TE i_mul8, 0x80, 0x02, 0, 0
        TE i_mul8, 0xFF, 0xFF, 0, 0
        TE i_mul8, 0x7F, 0x7F, 0, 0
        TE i_mul8, 0x03, 0x05, 0, 0
        TE i_mul8, 0x40, 0x04, 0, 0
ti_mul8_end:
ti_mul16:
        TE i_mul16, 0x0000, 0x0000, 0, 0
        TE i_mul16, 0x0001, 0x0001, 0, 0
        TE i_mul16, 0x0100, 0x0100, 0, 0
        TE i_mul16, 0x8000, 0x0002, 0, 0
        TE i_mul16, 0xFFFF, 0xFFFF, 0, 0
        TE i_mul16, 0x7FFF, 0x7FFF, 0, 0
        TE i_mul16, 0x0003, 0x0005, 0, 0
        TE i_mul16, 0x4000, 0x0004, 0, 0
ti_mul16_end:
ti_mul32:
        TE i_mul32, 0x00000000, 0x00000000, 0, 0
        TE i_mul32, 0x00000001, 0x00000001, 0, 0
        TE i_mul32, 0x00010000, 0x00010000, 0, 0
        TE i_mul32, 0x80000000, 0x00000002, 0, 0
        TE i_mul32, 0xFFFFFFFF, 0xFFFFFFFF, 0, 0
        TE i_mul32, 0x7FFFFFFF, 0x7FFFFFFF, 0, 0
        TE i_mul32, 0x00000003, 0x00000005, 0, 0
        TE i_mul32, 0x40000000, 0x00000004, 0, 0
ti_mul32_end:
ti_imul8:
        TE i_imul8, 0x00, 0x00, 0, 0
        TE i_imul8, 0x01, 0x01, 0, 0
        TE i_imul8, 0x10, 0x10, 0, 0
        TE i_imul8, 0x80, 0xFF, 0, 0
        TE i_imul8, 0xFF, 0x01, 0, 0
        TE i_imul8, 0x7F, 0x7F, 0, 0
        TE i_imul8, 0x03, 0xFB, 0, 0
        TE i_imul8, 0x40, 0x02, 0, 0
ti_imul8_end:
ti_imul16:
        TE i_imul16, 0x0000, 0x0000, 0, 0
        TE i_imul16, 0x0001, 0x0001, 0, 0
        TE i_imul16, 0x0100, 0x0100, 0, 0
        TE i_imul16, 0x8000, 0xFFFF, 0, 0
        TE i_imul16, 0xFFFF, 0x0001, 0, 0
        TE i_imul16, 0x7FFF, 0x7FFF, 0, 0
        TE i_imul16, 0x0003, 0xFFFB, 0, 0
        TE i_imul16, 0x4000, 0x0002, 0, 0
ti_imul16_end:
ti_imul32:
        TE i_imul32, 0x00000000, 0x00000000, 0, 0
        TE i_imul32, 0x00000001, 0x00000001, 0, 0
        TE i_imul32, 0x00010000, 0x00010000, 0, 0
        TE i_imul32, 0x80000000, 0xFFFFFFFF, 0, 0
        TE i_imul32, 0xFFFFFFFF, 0x00000001, 0, 0
        TE i_imul32, 0x7FFFFFFF, 0x7FFFFFFF, 0, 0
        TE i_imul32, 0x00000003, 0xFFFFFFFB, 0, 0
        TE i_imul32, 0x40000000, 0x00000002, 0, 0
ti_imul32_end:
ti_imul2:
        TE i_imul2w, 0x0000, 0x0000, 0, 0
        TE i_imul2w, 0x0003, 0xFFFB, 0, 0
        TE i_imul2w, 0x0100, 0x0100, 0, 0
        TE i_imul2w, 0x8000, 0xFFFF, 0, 0
        TE i_imul2d, 0x00000000, 0x00000000, 0, 0
        TE i_imul2d, 0x00000003, 0xFFFFFFFB, 0, 0
        TE i_imul2d, 0x00010000, 0x00010000, 0, 0
        TE i_imul2d, 0x80000000, 0xFFFFFFFF, 0, 0
ti_imul2_end:
ti_imul3:
        TE i_imul3b, 0, 0x0000, 0, 0
        TE i_imul3b, 0, 0x0003, 0, 0
        TE i_imul3b, 0, 0x2000, 0, 0
        TE i_imul3b, 0, 0xFFFF, 0, 0
        TE i_imul3w, 0, 0x0000, 0, 0
        TE i_imul3w, 0, 0x0001, 0, 0
        TE i_imul3w, 0, 0x0010, 0, 0
        TE i_imul3w, 0, 0xFFFF, 0, 0
ti_imul3_end:
ti_div8:
        TE i_div8, 0x0000, 0x01, 0, 0
        TE i_div8, 0x0001, 0x01, 0, 0
        TE i_div8, 0x00FF, 0x10, 0, 0
        TE i_div8, 0x1234, 0x56, 0, 0
        TE i_div8, 0x7FFF, 0x80, 0, 0
        TE i_div8, 0x00FF, 0xFF, 0, 0
        TE i_div8, 0x0100, 0x02, 0, 0
        TE i_div8, 0x03E8, 0x07, 0, 0
ti_div8_end:
ti_div16:
        TE i_div16, 0x0000, 0x0001, 0, 0x0000
        TE i_div16, 0x0001, 0x0001, 0, 0x0000
        TE i_div16, 0xFFFF, 0x0010, 0, 0x0000
        TE i_div16, 0x3456, 0x0078, 0, 0x0012
        TE i_div16, 0xFFFF, 0x0080, 0, 0x007F
        TE i_div16, 0xFFFF, 0xFFFF, 0, 0x0000
        TE i_div16, 0x0000, 0x0002, 0, 0x0001
        TE i_div16, 0x03E8, 0x0007, 0, 0x0000
ti_div16_end:
ti_div32:
        TE i_div32, 0x00000000, 0x00000001, 0, 0x00000000
        TE i_div32, 0x00000001, 0x00000001, 0, 0x00000000
        TE i_div32, 0xFFFFFFFF, 0x00000010, 0, 0x00000000
        TE i_div32, 0x3456789A, 0x00078000, 0, 0x00001234
        TE i_div32, 0xFFFFFFFF, 0x80000000, 0, 0x7FFFFFFF
        TE i_div32, 0xFFFFFFFF, 0xFFFFFFFF, 0, 0x00000000
        TE i_div32, 0x00000000, 0x00000002, 0, 0x00000001
        TE i_div32, 0x000003E8, 0x00000007, 0, 0x00000000
ti_div32_end:
ti_idiv8:
        TE i_idiv8, 0x0000, 0x01, 0, 0
        TE i_idiv8, 0x007F, 0x01, 0, 0
        TE i_idiv8, 0xFF80, 0x01, 0, 0
        TE i_idiv8, 0xFF00, 0x02, 0, 0
        TE i_idiv8, 0xFFF9, 0x02, 0, 0
        TE i_idiv8, 0x0007, 0xFE, 0, 0
        TE i_idiv8, 0x0064, 0x07, 0, 0
        TE i_idiv8, 0xFF9C, 0xF9, 0, 0
ti_idiv8_end:
ti_idiv16:
        TE i_idiv16, 0x0000, 0x0001, 0, 0x0000
        TE i_idiv16, 0x7FFF, 0x0001, 0, 0x0000
        TE i_idiv16, 0x8000, 0x0001, 0, 0xFFFF
        TE i_idiv16, 0x0000, 0x0002, 0, 0xFFFF
        TE i_idiv16, 0xFFF9, 0x0002, 0, 0xFFFF
        TE i_idiv16, 0x0007, 0xFFFE, 0, 0x0000
        TE i_idiv16, 0x0064, 0x0007, 0, 0x0000
        TE i_idiv16, 0xFF9C, 0xFFF9, 0, 0xFFFF
ti_idiv16_end:
ti_idiv32:
        TE i_idiv32, 0x00000000, 0x00000001, 0, 0x00000000
        TE i_idiv32, 0x7FFFFFFF, 0x00000001, 0, 0x00000000
        TE i_idiv32, 0x80000000, 0x00000001, 0, 0xFFFFFFFF
        TE i_idiv32, 0x00000000, 0x00000002, 0, 0xFFFFFFFF
        TE i_idiv32, 0xFFFFFFF9, 0x00000002, 0, 0xFFFFFFFF
        TE i_idiv32, 0x00000007, 0xFFFFFFFE, 0, 0x00000000
        TE i_idiv32, 0x00000064, 0x00000007, 0, 0x00000000
        TE i_idiv32, 0xFFFFFF9C, 0xFFFFFFF9, 0, 0xFFFFFFFF
ti_idiv32_end:
ti_aam:
        TE i_aam, 0x0000, 0, 0, 0
        TE i_aam, 0x0009, 0, 0, 0
        TE i_aam, 0x000A, 0, 0, 0
        TE i_aam, 0x0063, 0, 0, 0
        TE i_aam, 0x0080, 0, 0, 0
        TE i_aam, 0x00FF, 0, 0, 0
        TE i_aam, 0x1250, 0, 0, 0
        TE i_aam, 0x000F, 0, 0, 0
ti_aam_end:
ti_aad:
        TE i_aad, 0x0000, 0, 0, 0
        TE i_aad, 0x0109, 0, 0, 0
        TE i_aad, 0x0909, 0, 0, 0
        TE i_aad, 0x0A0A, 0, 0, 0
        TE i_aad, 0xFF00, 0, 0, 0
        TE i_aad, 0x00FF, 0, 0, 0
        TE i_aad, 0x1999, 0, 0, 0
        TE i_aad, 0x0F0F, 0, 0, 0
ti_aad_end:
ti_aaa:
        TE i_aaa, 0x00FA, 0, 0, 0
        TE i_aaa, 0x0009, 0, 0, 0
        TE i_aaa, 0x000A, 0, 0, 0
        TE i_aaa, 0x00F9, 0, 0, 0
        TE i_aaa, 0x0103, 0, 0, 0
        TE i_aaa, 0x00FF, 0, 0, 0
        TE i_aaa, 0x0005, 0, 0, 0
        TE i_aaa, 0x0099, 0, 0, 0
ti_aaa_end:
ti_aas:
        TE i_aas, 0x0103, 0, 0, 0
        TE i_aas, 0x0009, 0, 0, 0
        TE i_aas, 0x000A, 0, 0, 0
        TE i_aas, 0x0200, 0, 0, 0
        TE i_aas, 0x00FA, 0, 0, 0
        TE i_aas, 0x00FF, 0, 0, 0
        TE i_aas, 0x0005, 0, 0, 0
        TE i_aas, 0x0099, 0, 0, 0
ti_aas_end:
ti_daa:
        TE i_daa, 0x009A, 0, 0, 0
        TE i_daa, 0x0099, 0, 0, 0
        TE i_daa, 0x00A0, 0, 0, 0
        TE i_daa, 0x000F, 0, 0, 0
        TE i_daa, 0x00FA, 0, 0, 0
        TE i_daa, 0x0000, 0, 0, 0
        TE i_daa, 0x0079, 0, 0, 0
        TE i_daa, 0x003C, 0, 0, 0
ti_daa_end:
ti_das:
        TE i_das, 0x0003, 0, 0, 0
        TE i_das, 0x0000, 0, 0, 0
        TE i_das, 0x009A, 0, 0, 0
        TE i_das, 0x00A0, 0, 0, 0
        TE i_das, 0x000F, 0, 0, 0
        TE i_das, 0x00FA, 0, 0, 0
        TE i_das, 0x0066, 0, 0, 0
        TE i_das, 0x0099, 0, 0, 0
ti_das_end:

; ---- J: reserved and undocumented encodings. Immediates are 90h (NOP), so any length the CPU
; takes runs on into NOPs and the RET; a transfer through a zero register lands on the PSP's
; INT 20h at PSP:0000 (vector 20h, IP 0002).
j_0f10:         db      0x0F, 0x10, 0xC8, 0x90, 0x90    ; (UMOV r/m8, r8): AL <- CL?
                ret
j_0f11:         db      0x0F, 0x11, 0xC8, 0x90, 0x90    ; AX <- CX?
                ret
j_0f12:         db      0x0F, 0x12, 0xC1, 0x90, 0x90    ; AL <- CL?
                ret
j_0f13:         db      0x0F, 0x13, 0xC1, 0x90, 0x90    ; AX <- CX?
                ret
tj_umov:
        TE j_0f10, 0x11111111, 0, 0x22223344, 0
        TE j_0f11, 0x11111111, 0, 0x22223344, 0
        TE j_0f12, 0x11111111, 0, 0x22223344, 0
        TE j_0f13, 0x11111111, 0, 0x22223344, 0
tj_umov_end:
j_82c0:         db      0x82, 0xC0, 0x05, 0x90          ; add al,5 (the 80 alias)
                ret
j_82f8:         db      0x82, 0xF8, 0x05, 0x90          ; cmp al,5
                ret
j_f6c8:         db      0xF6, 0xC8, 0x90, 0x90          ; F6 /1 (TEST alias?)
                ret
j_f7c8:         db      0xF7, 0xC8, 0x90, 0x90, 0x90    ; F7 /1
                ret
j_salc:         db      0xD6, 0x90                      ; SALC
                ret
tj_alias:
        TE j_82c0, 0x0000007E, 0, 0, 0
        TE j_82f8, 0x00000005, 0, 0, 0
        TE j_f6c8, 0x0000000F, 0, 0, 0
        TE j_f7c8, 0x00006F0F, 0, 0, 0
        TE j_salc, 0x12345678, 0, 0, 0
tj_alias_end:
%macro JOP3 3   ; label, opcode, modrm: op modrm 90 90 90 ret
%1:     db      %2, %3, 0x90, 0x90, 0x90
        ret
%endmacro
JOP3 j_c6_1, 0xC6, 0xC8
JOP3 j_c6_2, 0xC6, 0xD0
JOP3 j_c6_3, 0xC6, 0xD8
JOP3 j_c6_4, 0xC6, 0xE0
JOP3 j_c6_5, 0xC6, 0xE8
JOP3 j_c6_6, 0xC6, 0xF0
JOP3 j_c6_7, 0xC6, 0xF8
JOP3 j_c7_1, 0xC7, 0xC8
JOP3 j_c7_7, 0xC7, 0xF8
tj_c6c7:
        TE j_c6_1, 0x11111111, 0, 0, 0
        TE j_c6_2, 0x11111111, 0, 0, 0
        TE j_c6_3, 0x11111111, 0, 0, 0
        TE j_c6_4, 0x11111111, 0, 0, 0
        TE j_c6_5, 0x11111111, 0, 0, 0
        TE j_c6_6, 0x11111111, 0, 0, 0
        TE j_c6_7, 0x11111111, 0, 0, 0
        TE j_c7_1, 0x11111111, 0, 0, 0
        TE j_c7_7, 0x11111111, 0, 0, 0
tj_c6c7_end:
JOP3 j_fe_2, 0xFE, 0xD0
JOP3 j_fe_3, 0xFE, 0xD8
JOP3 j_fe_4, 0xFE, 0xE0
JOP3 j_fe_5, 0xFE, 0xE8
JOP3 j_fe_6, 0xFE, 0xF0
JOP3 j_fe_7, 0xFE, 0xF8
tj_fe:
        TE j_fe_2, 0, 0, 0, 0
        TE j_fe_3, 0, 0, 0, 0
        TE j_fe_4, 0, 0, 0, 0
        TE j_fe_5, 0, 0, 0, 0
        TE j_fe_6, 0, 0, 0, 0
        TE j_fe_7, 0, 0, 0, 0
tj_fe_end:
j_8c6:          db      0x66, 0x8C, 0xF0, 0x90          ; mov eax, sreg 6
                ret
j_8c7:          db      0x66, 0x8C, 0xF8, 0x90          ; mov eax, sreg 7
                ret
JOP3 j_d0_6, 0xD0, 0xF0
JOP3 j_d1_6, 0xD1, 0xF0
JOP3 j_d2_6, 0xD2, 0xF0
JOP3 j_d3_6, 0xD3, 0xF0
tj_8cshift:
        TE j_8c6, 0xFFFFFFFF, 0, 0, 0
        TE j_8c7, 0xFFFFFFFF, 0, 0, 0
        TE j_d0_6, 0x00000081, 0, 1, 0
        TE j_d1_6, 0x00008001, 0, 1, 0
        TE j_d2_6, 0x00000081, 0, 1, 0
        TE j_d3_6, 0x00008001, 0, 1, 0
tj_8cshift_end:
j_icebp:        db      0xF1, 0x90
                ret
tj_icebp:
        TE j_icebp, 0, 0, 0, 0
tj_icebp_end:
j_0f07:         db      0x0F, 0x07, 0x90, 0x90
                ret
tj_0f07:
        TE j_0f07, 0, 0, 0, 0
tj_0f07_end:

; ---- K: CMPS/SCAS with both F2 and F3 (equal strings, ECX 4): ECX, and SI/DI in EBX/EDX
%macro KOP 3    ; label, prefix bytes (2), string opcode
%1:     mov     si, k_a
        mov     di, k_b
        db      %2, %3
        movzx   ebx, si
        movzx   edx, di
        ret
%endmacro
KOP k_f3f2_a6, {0xF3, 0xF2}, 0xA6
KOP k_f2f3_a6, {0xF2, 0xF3}, 0xA6
KOP k_f3f2_ae, {0xF3, 0xF2}, 0xAE
KOP k_f2f3_ae, {0xF2, 0xF3}, 0xAE
tk:
        TE k_f3f2_a6, 0x00000041, 0, 4, 0
        TE k_f2f3_a6, 0x00000041, 0, 4, 0
        TE k_f3f2_ae, 0x00000041, 0, 4, 0
        TE k_f2f3_ae, 0x00000041, 0, 4, 0
        TE k_f3f2_ae, 0x00000042, 0, 4, 0
        TE k_f2f3_ae, 0x00000042, 0, 4, 0
tk_end:
k_a     db      "AAAAAAAA"
k_b     db      "AAAAAAAA"

; ---- L: 16-bit stack accesses across FFFFh in real mode (SS = PSP + 3000h, SP from EBX). The
; stack words FFE0..001F hold C000h | (offset AND 0FFFh) before each trial.
l_fill: push    es
        mov     es, [cs:l_ss]
        mov     di, 0xFFE0
.a:     mov     ax, di
        and     ax, 0x0FFF
        or      ax, 0xC000
        mov     [es:di], ax
        add     di, 2
        cmp     di, 0x0020
        jne     .a
        pop     es
        ret
l_enter:                                ; SS:SP <- l_ss:BX (the caller's SP kept)
        pop     word [cs:l_ret]
        mov     [cs:l_sv], sp
        mov     ss, [cs:l_ss]
        mov     sp, bx
        jmp     word [cs:l_ret]
%macro LLEAVE 0                         ; SP after -> l_r2, AX -> l_r0, SS:SP back (no stack use)
        mov     [cs:l_r2], sp
        mov     [cs:l_r0], ax
        mov     ax, cs
        mov     ss, ax
        mov     sp, [cs:l_sv]
%endmacro
; POPA: EAX = AX popped (last), EBX = SP after, ECX = DI popped (first)
l_popa: call    l_fill
        call    l_enter
        popa
        mov     [cs:l_r1], di
        LLEAVE
        movzx   eax, word [cs:l_r0]
        movzx   ebx, word [cs:l_r2]
        movzx   ecx, word [cs:l_r1]
        xor     edx, edx
        ret
; PUSHA: EAX = SP after, EBX = [FFFE], ECX = [0000], EDX = [0006]
l_pusha:
        call    l_fill
        mov     ax, 0xAAAA
        mov     cx, 0xCCCC
        mov     dx, 0xDDDD
        mov     bp, 0xB0B0
        mov     si, 0x5151
        mov     di, 0xD1D1
        call    l_enter
        pusha
        LLEAVE
l_words:
        push    es
        mov     es, [cs:l_ss]
        movzx   eax, word [cs:l_r2]
        movzx   ebx, word [es:0xFFFE]
        movzx   ecx, word [es:0x0000]
        movzx   edx, word [es:0x0006]
        pop     es
        ret
; POP AX: EAX = the value, EBX = SP after
l_pop:  call    l_fill
        call    l_enter
        pop     ax
        LLEAVE
        movzx   eax, word [cs:l_r0]
        movzx   ebx, word [cs:l_r2]
        xor     ecx, ecx
        xor     edx, edx
        ret
; PUSH AX (AX = 5A5Ah): as PUSHA's record
l_push: call    l_fill
        mov     ax, 0x5A5A
        call    l_enter
        push    ax
        LLEAVE
        jmp     l_words
; RETF / IRET from SP: the words at SP, SP+2, SP+4 are l_land, the PSP, 0002h; landing gives
; EAX = 1A1A1A1Ah and EBX = SP after
l_frame:
        jmp     near l_frame_b
        times   36 - ($ - l_frame) db 0x90      ; the later code keeps its offsets
l_retf: call    l_frame
        call    l_enter
        retf
l_iret: call    l_frame
        call    l_enter
        iret
l_land: LLEAVE
        mov     eax, 0x1A1A1A1A
        movzx   ebx, word [cs:l_r2]
        xor     ecx, ecx
        xor     edx, edx
        ret
tl_popa:
        TE l_popa, 0, 0xFFF0, 0, 0
        TE l_popa, 0, 0xFFF2, 0, 0
        TE l_popa, 0, 0xFFF4, 0, 0
        TE l_popa, 0, 0xFFF6, 0, 0
        TE l_popa, 0, 0xFFF8, 0, 0
        TE l_popa, 0, 0xFFFA, 0, 0
        TE l_popa, 0, 0xFFFC, 0, 0
        TE l_popa, 0, 0xFFFE, 0, 0
        TE l_popa, 0, 0xFFFF, 0, 0
tl_popa_end:
tl_push:
        TE l_pusha, 0, 0x0010, 0, 0
        TE l_pusha, 0, 0x0008, 0, 0
        TE l_pusha, 0, 0x0000, 0, 0
        TE l_pop, 0, 0xFFFE, 0, 0
        TE l_push, 0, 0x0002, 0, 0
tl_push_end:
; the crossing ones, one per row: a fault whose own frame crosses FFFFh can shut the CPU down
tl_pusha9:
        TE l_pusha, 0, 0x0009, 0, 0
tl_pusha9_end:
tl_pop_ffff:
        TE l_pop, 0, 0xFFFF, 0, 0
tl_pop_ffff_end:
tl_push1:
        TE l_push, 0, 0x0001, 0, 0
tl_push1_end:
tl_pusha1:
        TE l_pusha, 0, 0x0001, 0, 0
tl_pusha1_end:
tl_ret:
        TE l_retf, 0, 0xFFFC, 0, 0
        TE l_retf, 0, 0xFFFE, 0, 0
        TE l_retf, 0, 0xFFFF, 0, 0
        TE l_iret, 0, 0xFFFA, 0, 0
        TE l_iret, 0, 0xFFFC, 0, 0
        TE l_iret, 0, 0xFFFE, 0, 0
tl_ret_end:

; ---- M: MOV r32,Sreg (DS = 1234h), and MOV CR/DR with mod != 11 (length: AL = 12h/90h if the
; bytes after a 3-byte form ran as XOR AL,imm8; EBX = ESI, the register the form names)
m_sreg: mov     bx, 0x1234
        mov     ds, bx
        db      0x66, 0x8C, 0xD8                ; mov eax, ds
        mov     bx, cs
        mov     ds, bx
        xor     ebx, ebx
        ret
m_sreg16:
        mov     bx, 0x1234
        mov     ds, bx
        db      0x8C, 0xD8                      ; mov ax, ds
        mov     bx, cs
        mov     ds, bx
        xor     ebx, ebx
        ret
m_sregm:
        mov     dword [cs:m_buf], 0xEEEEEEEE
        mov     bx, 0x1234
        mov     ds, bx
        db      0x2E, 0x66, 0x8C, 0x1E          ; mov [cs:m_buf], ds (o32)
        dw      m_buf
        mov     bx, cs
        mov     ds, bx
        mov     ebx, [m_buf]
        ret
%macro MCR 2    ; label, bytes
%1:     xor     eax, eax
        mov     esi, 0x5A5A5A5A
        db      %2
        mov     ebx, esi
        ret
%endmacro
MCR m_cr06, {0x0F, 0x20, 0x06, 0x34, 0x12, 0x90, 0x90}
MCR m_cr46, {0x0F, 0x20, 0x46, 0x34, 0x90, 0x90}
MCR m_cr86, {0x0F, 0x20, 0x86, 0x34, 0x12, 0x90, 0x90}
MCR m_dr06, {0x0F, 0x21, 0x06, 0x34, 0x12, 0x90, 0x90}
MCR m_crc6, {0x0F, 0x20, 0xC6, 0x90, 0x90}
tm:
        TE m_sreg, 0xFFFFFFFF, 0, 0, 0
        TE m_sreg16, 0xFFFFFFFF, 0, 0, 0
        TE m_sregm, 0xFFFFFFFF, 0, 0, 0
        TE m_crc6, 0, 0, 0, 0
        TE m_cr06, 0, 0, 0, 0
        TE m_cr46, 0, 0, 0, 0
        TE m_cr86, 0, 0, 0, 0
        TE m_dr06, 0, 0, 0, 0
tm_end:

; ---- N: CR4, CPUID, and which EFLAGS bits toggle (AC 18, ID 21; EAX = the bits that changed)
n_cr4:          db      0x0F, 0x20, 0xE0                ; mov eax, cr4
                ret
n_cpuid:        db      0x0F, 0xA2
                ret
n_toggle:       pushfd
                pop     eax
                mov     ecx, eax
                xor     eax, 0x00240000
                push    eax
                popfd
                pushfd
                pop     eax
                push    ecx
                popfd
                xor     eax, ecx
                ret
tn:
        TE n_toggle, 0, 0, 0, 0
        TE n_cr4, 0xDEADBEEF, 0, 0, 0
        TE n_cpuid, 0, 0x11111111, 0x22222222, 0x33333333
        TE n_cpuid, 1, 0x11111111, 0x22222222, 0x33333333
tn_end:

; ---- O: SGDT/SIDT with a 16-bit operand size: the register is loaded with limit 1234h, base
; AB123456h, stored over EE bytes; EAX = bytes 0-3, EDX = bytes 4-7; the register put back
%macro OOP 3    ; label, store (o16 or o32 form), table register
%1:     mov     dword [o_buf], 0xEEEEEEEE
        mov     dword [o_buf + 4], 0xEEEEEEEE
        o32 s%3 [o_save]
        o32 l%3 [o_val]
        %2 s%3 [o_buf]
        o32 l%3 [o_save]
        mov     eax, [o_buf]
        mov     edx, [o_buf + 4]
        ret
%endmacro
OOP o_sgdt16, o16, gdt
OOP o_sgdt32, o32, gdt
OOP o_sidt16, o16, idt
OOP o_sidt32, o32, idt
tobl:
        TE o_sgdt16, 0, 0, 0, 0
        TE o_sgdt32, 0, 0, 0, 0
        TE o_sidt16, 0, 0, 0, 0
        TE o_sidt32, 0, 0, 0, 0
tobl_end:
o_val   dw      0x1234
        dd      0xAB123456
o_save  dw      0
        dd      0
o_buf   dd      0, 0
m_buf   dd      0

fl_1    dw      0x0002, 0
fl_2    dw      0x0002, 0x08D7, 0
fl_4    dw      0x0002, 0x0012, 0x0003, 0x08D7, 0
fl_cf   dw      0x0002, 0x0003, 0

TROW r_h_bswap, th_bswap, fl_1, 0, 0
TROW r_i_mul8, ti_mul8, fl_2, 0, 0
TROW r_i_mul16, ti_mul16, fl_2, 0, 0
TROW r_i_mul32, ti_mul32, fl_2, 0, 0
TROW r_i_imul8, ti_imul8, fl_2, 0, 0
TROW r_i_imul16, ti_imul16, fl_2, 0, 0
TROW r_i_imul32, ti_imul32, fl_2, 0, 0
TROW r_i_imul2, ti_imul2, fl_2, 0, 0
TROW r_i_imul3, ti_imul3, fl_2, 0, 0
TROW r_i_div8, ti_div8, fl_2, 0, 0
TROW r_i_div16, ti_div16, fl_2, 0, 0
TROW r_i_div32, ti_div32, fl_2, 0, 0
TROW r_i_idiv8, ti_idiv8, fl_2, 0, 0
TROW r_i_idiv16, ti_idiv16, fl_2, 0, 0
TROW r_i_idiv32, ti_idiv32, fl_2, 0, 0
TROW r_i_aam, ti_aam, fl_2, 0, 0
TROW r_i_aad, ti_aad, fl_2, 0, 0
TROW r_i_aaa, ti_aaa, fl_4, 0, 0
TROW r_i_aas, ti_aas, fl_4, 0, 0
TROW r_i_daa, ti_daa, fl_4, 0, 0
TROW r_i_das, ti_das, fl_4, 0, 0
TROW r_j_umov, tj_umov, fl_1, 0, 0
TROW r_j_alias, tj_alias, fl_cf, 0, 0
TROW r_j_c6c7, tj_c6c7, fl_1, 0, 0
TROW r_j_fe, tj_fe, fl_1, 0, 0
TROW r_j_8cshift, tj_8cshift, fl_1, 0, 0
TROW r_j_icebp, tj_icebp, fl_1, 1, 0
TROW r_j_0f07, tj_0f07, fl_1, 0, 0
TROW r_k, tk, fl_1, 0, 0
TROW r_l_popa, tl_popa, fl_1, 0, 0
TROW r_l_push, tl_push, fl_1, 0, 0
TROW r_l_pusha9, tl_pusha9, fl_1, 0, 0
TROW r_l_pop_ffff, tl_pop_ffff, fl_1, 0, 0
TROW r_l_push1, tl_push1, fl_1, 0, 0
TROW r_l_pusha1, tl_pusha1, fl_1, 0, 0
TROW r_l_ret, tl_ret, fl_1, 0, 0
TROW r_m, tm, fl_1, 0, 0
TROW r_n, tn, fl_1, 0, 0
TROW r_o, tobl, fl_1, 0, 0

; ---------------------------------------------------------------- groups P, Q, R (after every
; earlier group's code, so that code keeps its offsets)
        bits 32
; P: paging on, the IDT at P+F90h = N1 - 70h (gates 0-13 at the end of page P, gates 14 and up on
; the not-present page N1); the event at [row_op]
p_go:           mov     eax, [pd_lin]
                mov     cr3, eax
                mov     eax, cr0
                or      eax, 0x80000000
                mov     cr0, eax
                jmp     .pg
.pg:            mov     ebx, [g_lin]            ; N0: a #PF whose CR2 is not the gate's
                mov     ax, SEL_FLAT
                mov     es, ax
                jmp     dword [row_op]
p_pf:
p_pf_i:         mov     eax, [es:ebx]
                jmp     pm_back
p_gp:           mov     ax, 0x07F8
p_gp_i:         mov     ds, ax
                jmp     pm_back

; Q: the gate of the row's vector names the not-present code segment 70h, or an offset beyond
; the CS limit; the event at [row_op]
q_go:           jmp     dword [row_op]
q_de:           xor     eax, eax
                xor     edx, edx
                xor     ecx, ecx
q_de_i:         div     ecx
                jmp     pm_back
q_gp:           mov     ax, 0x07F8
q_gp_i:         mov     ds, ax
                jmp     pm_back
q_ud:
q_ud_i:         ud2
                jmp     pm_back

        bits 16
; R: SS:SP = PSP:TEST_SP, DR0 on a word of the frame the event pushes (or the control's word)
r_ud:   ud2
r_gp:   mov     ax, [0xFFFF]
r_gp_x: ud2
r_int:  int     0x30
r_int_x: ud2
r_db:   mov     [r_data], ax
r_db_x: ud2


; P rows: op, insn. Gates 0-13 copied to the last 70h bytes of page P; IDTR base P+F90h; at
; N1's physical address (untranslated) a gate 14 to vector 40h's stub
%macro PROW 2
%1:     call    env_init
        mov     dword [row_op], %1_op
        mov     dword [row_insn], %2
        push    es
        mov     eax, [g_lin]
        add     eax, 0x2000 - 0x70
        mov     [pm_idtr + 2], eax
        call    lin2es
        mov     si, BUF_IDT
        mov     cx, 0x70
        rep     movsb
        mov     ax, pm_stubs + 0x40 * PM_STUB_SIZE
        stosw
        mov     ax, SEL_C32
        stosw
        mov     ax, 0x8E00
        stosw
        xor     ax, ax
        stosw
        pop     es
        mov     word [row_extra], p_extra
        mov     byte [row_mode], 1
        mov     dword [pm_body], p_go
        jmp     pm_enter
%endmacro
r_p_gp_op       equ p_gp
r_p_pf_op       equ p_pf
PROW r_p_gp, p_gp_i
PROW r_p_pf, p_pf_i
p_extra:
        mov     si, s_gl
        call    puts
        mov     eax, [g_lin]
        jmp     hex8

; Q rows: op, insn, vector, 0 = its gate names the not-present code segment 70h, 1 = its gate's
; offset is 100000h (beyond the 64 KiB CS limit)
SEL_NP          equ 0x70
%macro QROW 5
%1:     call    env_init
        mov     di, BUF_GDT + SEL_NP
        mov     eax, [lin]
        mov     ebx, 0xFFFF
        mov     cx, 0x401B
        call    setdesc
        mov     word [gdtr], SEL_NP + 7
        mov     dword [row_op], %2
        mov     dword [row_insn], %3
%if %5
        mov     word [BUF_IDT + %4 * 8 + 6], 0x0010
%else
        mov     word [BUF_IDT + %4 * 8 + 2], SEL_NP
%endif
        mov     byte [row_mode], 1
        mov     dword [pm_body], q_go
        jmp     pm_enter
%endmacro
QROW r_q_de_np, q_de, q_de_i, 0, 0
QROW r_q_de_gp, q_de, q_de_i, 0, 1
QROW r_q_gp_np, q_gp, q_gp_i, 13, 0
QROW r_q_ud_np, q_ud, q_ud_i, 6, 0

; R rows: body, insn, exit, DR0 (offset of the word in the PSP segment). DR0 write, 2 bytes;
; DR1 write, 2 bytes, on r_data; L0 L1 LE GE. DR6 read and DR7 cleared after the case.
%macro RROW 4
%1:     call    env_init
        mov     word [row_body], %2
        mov     dword [row_insn], %2
        mov     dword [row_exit], %3
        mov     eax, [lin]
        add     eax, %4
        mov     dr0, eax
        mov     eax, [lin]
        add     eax, r_data
        mov     dr1, eax
        xor     eax, eax
        mov     dr6, eax
        mov     word [row_extra], r_extra
        mov     eax, 0x00550305
        mov     dr7, eax
        call    rm_run
        mov     eax, dr6
        mov     [r_dr6], eax
        xor     eax, eax
        mov     dr7, eax
        mov     dr6, eax
        ret
%endmacro
RROW r_r_ud, r_ud, r_ud, TEST_SP - 2
RROW r_r_gp, r_gp, r_gp_x, TEST_SP - 2
RROW r_r_int, r_int, r_int_x, TEST_SP - 2
RROW r_r_db, r_db, r_db_x, TEST_SP - 2
RROW r_r_ctl, r_ud, r_ud, TEST_SP - 0x40
r_extra:
        mov     si, s_d6
        call    puts
        mov     eax, [r_dr6]
        call    hex8
        mov     si, s_hs
        call    puts
        mov     ax, rm_stubs
        jmp     hex4

; R rows whose DR6 is preloaded: body, insn, exit, DR0 (offset in the PSP segment), DR6 before
; the case. R-DR6-STALE: B2|B3 set beforehand (DR2/DR3 disabled), one ordinary DR1 write match
; on a MOV (DR0 off the frame): do the stale bits survive the #DB? R-DB-TWO: one MOV matches
; DR0 and DR1 at once.
%macro RROWS 5
%1:     call    env_init
        mov     word [row_body], %2
        mov     dword [row_insn], %2
        mov     dword [row_exit], %3
        mov     eax, [lin]
        add     eax, %4
        mov     dr0, eax
        mov     eax, [lin]
        add     eax, r_data
        mov     dr1, eax
        mov     eax, %5
        mov     dr6, eax
        mov     word [row_extra], r_extra
        mov     eax, 0x00550305
        mov     dr7, eax
        call    rm_run
        mov     eax, dr6
        mov     [r_dr6], eax
        xor     eax, eax
        mov     dr7, eax
        mov     dr6, eax
        ret
%endmacro
RROWS r_r_stale, r_db, r_db_x, TEST_SP - 0x40, 0x0000000C
RROWS r_r_two, r_db, r_db_x, r_data, 0

; ---- J-SHIFT4-6-AF: D0-D3 /4 (SHL) beside /6 over results with bit 4 and bit 3 set and clear,
; a zero result, CL = 0 (FLAGS unchanged) and CL > 1, each under FLAGS 0002h and 08D7h
JOP3 j_d0_4, 0xD0, 0xE0
JOP3 j_d1_4, 0xD1, 0xE0
JOP3 j_d2_4, 0xD2, 0xE0
JOP3 j_d3_4, 0xD3, 0xE0
tj_shaf:
        TE j_d0_4, 0x00000081, 0, 0, 0
        TE j_d0_6, 0x00000081, 0, 0, 0
        TE j_d0_4, 0x00000008, 0, 0, 0
        TE j_d0_6, 0x00000008, 0, 0, 0
        TE j_d0_4, 0x00000004, 0, 0, 0
        TE j_d0_6, 0x00000004, 0, 0, 0
        TE j_d0_4, 0x00000080, 0, 0, 0
        TE j_d0_6, 0x00000080, 0, 0, 0
        TE j_d0_4, 0x00000088, 0, 0, 0
        TE j_d0_6, 0x00000088, 0, 0, 0
        TE j_d1_4, 0x00008001, 0, 0, 0
        TE j_d1_6, 0x00008001, 0, 0, 0
        TE j_d1_4, 0x00000008, 0, 0, 0
        TE j_d1_6, 0x00000008, 0, 0, 0
        TE j_d2_4, 0x00000081, 0, 0, 0
        TE j_d2_6, 0x00000081, 0, 0, 0
        TE j_d2_4, 0x00000081, 0, 3, 0
        TE j_d2_6, 0x00000081, 0, 3, 0
        TE j_d2_4, 0x00000011, 0, 4, 0
        TE j_d2_6, 0x00000011, 0, 4, 0
        TE j_d2_4, 0x000000FF, 0, 9, 0
        TE j_d2_6, 0x000000FF, 0, 9, 0
        TE j_d3_4, 0x00008001, 0, 1, 0
        TE j_d3_6, 0x00008001, 0, 1, 0
        TE j_d3_4, 0x00000808, 0, 4, 0
        TE j_d3_6, 0x00000808, 0, 4, 0
        TE j_d3_4, 0x00000001, 0, 0, 0
        TE j_d3_6, 0x00000001, 0, 0, 0
tj_shaf_end:
TROW r_j_shaf, tj_shaf, fl_2, 0, 0

; L-RETF-IRET-WRAP's frame (l_frame), a byte at a time so DI wraps from FFFF to 0000 between
; bytes: a word store at offset FFFF faults in real mode before the RETF runs
l_frame_b:
        call    l_fill
        push    es
        mov     es, [cs:l_ss]
        mov     di, bx
        mov     ax, l_land
        call    .w
        mov     ax, [cs:psp]
        call    .w
        mov     ax, 0x0002
        call    .w
        pop     es
        ret
.w:     mov     [es:di], al
        inc     di
        mov     [es:di], ah
        inc     di
        ret

; every row starts from the same EFLAGS: DOS's own (IOPL, NT) are not carried into the first one
pg_init_fl:
        push    dword 0x0202
        popfd
        jmp     pg_init


%include "cpuedge/segs.inc"

; ---------------------------------------------------------------- the row table (name, function)
rows:
        dw n_a1, r_a_rm_jn, n_a2, r_a_rm_cn, n_a3, r_a_rm_jf, n_a4, r_a_rm_cf
        dw n_a5, r_a_v_jn, n_a6, r_a_v_cn, n_a7, r_a_v_jf, n_a8, r_a_v_cf
        dw n_e1, r_e_rm_ds2, n_e2, r_e_rm_fs2, n_e3, r_e_rm_eax2, n_e4, r_e_rm_ds4
        dw n_e5, r_e_v_ds2, n_e6, r_e_v_fs2, n_e7, r_e_v_eax2, n_e8, r_e_v_ds4
        dw n_f1, r_f_1357, n_f2, r_f_0000
        dw n_g1, r_g_scasb, n_g2, r_g_scasw, n_g3, r_g_repecmps, n_g4, r_g_repnecmps
        dw n_b0, r_b_jmp_tssa, n_b1, r_b_jmp_tss, n_b2, r_b_jmp_gate, n_b3, r_b_call_tss
        dw n_b4, r_b_call_gate, n_b5, r_b_int_gate, n_b6, r_b_iret_nt, n_b7, r_b_iret_nta
        dw n_b8, r_b_jmp_286, n_b9, r_b_jmp_286g, n_b10, r_b_int_286g
        dw n_h1, r_h_bswap, n_h2, r_h_pm
        dw n_i1, r_i_mul8, n_i2, r_i_mul16, n_i3, r_i_mul32, n_i4, r_i_imul8, n_i5, r_i_imul16
        dw n_i6, r_i_imul32, n_i7, r_i_imul2, n_i8, r_i_imul3, n_i9, r_i_div8, n_i10, r_i_div16
        dw n_i11, r_i_div32, n_i12, r_i_idiv8, n_i13, r_i_idiv16, n_i14, r_i_idiv32
        dw n_i15, r_i_aam, n_i16, r_i_aad, n_i17, r_i_aaa, n_i18, r_i_aas, n_i19, r_i_daa, n_i20, r_i_das
        dw n_j1, r_j_umov, n_j2, r_j_alias, n_j3, r_j_c6c7, n_j4, r_j_fe, n_j5, r_j_8cshift, n_j6, r_j_icebp
        dw n_j8, r_j_shaf
        dw n_k1, r_k, n_l1, r_l_popa, n_l2, r_l_push, n_l3, r_l_ret
        dw n_l4, r_l_pusha9, n_l5, r_l_pop_ffff, n_l6, r_l_push1, n_l7, r_l_pusha1
        dw n_m1, r_m, n_n1, r_n, n_o1, r_o
        dw n_q1, r_q_de_np, n_q2, r_q_de_gp, n_q3, r_q_gp_np, n_q4, r_q_ud_np
        dw n_r1, r_r_ud, n_r2, r_r_gp, n_r3, r_r_int, n_r4, r_r_db, n_r5, r_r_ctl
        dw n_r6, r_r_stale, n_r7, r_r_two
        dw n_j7, r_j_0f07                       ; 0F 07 (the 386's LOADALL) last before D
        dw n_d1, r_d_int40, n_d2, r_d_pf, n_d3, r_d_int20, n_d4, r_d_ctl
        SROWS w32k, w32r, w16k, w16r, wd32k, wd32r, wd16k, wd16r
        SROWS ld32k, ld32r, ld16k, ld16r, lu16k, lu16r, lu4gk, lu4gr, lrok, lror
        SROWS vu32, vd32, vd16, vl0, vl1, vl2, vl3, vl4, vwd32, vwd16, vwu32, vwu16, vdf, vdfi
        SROWS tsst, tssi, tdst, tdsi
        dw n_p1, r_p_gp, n_p2, r_p_pf           ; P-PF-IDTPF may never come back: the very last
        dw 0

n_a1    db "A-RM-JMPN", 0
n_a2    db "A-RM-CALLN", 0
n_a3    db "A-RM-JMPF", 0
n_a4    db "A-RM-CALLF", 0
n_a5    db "A-V86-JMPN", 0
n_a6    db "A-V86-CALLN", 0
n_a7    db "A-V86-JMPF", 0
n_a8    db "A-V86-CALLF", 0
n_e1    db "E-RM-DS-SP2", 0
n_e2    db "E-RM-FS-SP2", 0
n_e3    db "E-RM-EAX-SP2", 0
n_e4    db "E-RM-DS-SP4", 0
n_e5    db "E-V86-DS-SP2", 0
n_e6    db "E-V86-FS-SP2", 0
n_e7    db "E-V86-EAX-SP2", 0
n_e8    db "E-V86-DS-SP4", 0
n_f1    db "F-286-U1357", 0
n_f2    db "F-286-U0000", 0
n_g1    db "G-REPNE-SCASB", 0
n_g2    db "G-REPNE-SCASW-DF1", 0
n_g3    db "G-REPE-CMPSB", 0
n_g4    db "G-REPNE-CMPSB", 0
n_b0    db "B-JMP-TSS-OK", 0
n_b1    db "B-JMP-TSS", 0
n_b2    db "B-JMP-GATE", 0
n_b3    db "B-CALL-TSS", 0
n_b4    db "B-CALL-GATE", 0
n_b5    db "B-INT-GATE", 0
n_b6    db "B-IRET-NT", 0
n_b7    db "B-IRET-NT-OK", 0
n_b8    db "B-JMP-TSS286", 0
n_b9    db "B-JMP-GATE286", 0
n_b10   db "B-INT-GATE286", 0
n_h1    db "H-BSWAP-RM", 0
n_h2    db "H-BSWAP-PM32", 0
n_i1    db "I-MUL8", 0
n_i2    db "I-MUL16", 0
n_i3    db "I-MUL32", 0
n_i4    db "I-IMUL8", 0
n_i5    db "I-IMUL16", 0
n_i6    db "I-IMUL32", 0
n_i7    db "I-IMUL-RR", 0
n_i8    db "I-IMUL-RRI", 0
n_i9    db "I-DIV8", 0
n_i10   db "I-DIV16", 0
n_i11   db "I-DIV32", 0
n_i12   db "I-IDIV8", 0
n_i13   db "I-IDIV16", 0
n_i14   db "I-IDIV32", 0
n_i15   db "I-AAM", 0
n_i16   db "I-AAD", 0
n_i17   db "I-AAA", 0
n_i18   db "I-AAS", 0
n_i19   db "I-DAA", 0
n_i20   db "I-DAS", 0
n_j1    db "J-0F10-13", 0
n_j2    db "J-82-F6F7-SALC", 0
n_j3    db "J-C6C7", 0
n_j4    db "J-FE", 0
n_j5    db "J-8C-SHIFT6", 0
n_j6    db "J-ICEBP", 0
n_j7    db "J-0F07", 0
n_j8    db "J-SHIFT4-6-AF", 0
n_k1    db "K-REP-BOTH", 0
n_l1    db "L-POPA-WRAP", 0
n_l2    db "L-PUSH-POP-WRAP", 0
n_l4    db "L-PUSHA-SP9", 0
n_l5    db "L-POP-SPFFFF", 0
n_l6    db "L-PUSH-SP1", 0
n_l7    db "L-PUSHA-SP1", 0
n_l3    db "L-RETF-IRET-WRAP", 0
n_m1    db "M-SREG-CRMOD", 0
n_n1    db "N-CR4-CPUID", 0
n_o1    db "O-SGDT-SIDT", 0
n_d1    db "D-INT40-L0FF", 0
n_d2    db "D-PF-L06F", 0
n_d3    db "D-INT20-L103", 0
n_d4    db "D-INT40-L007", 0
n_q1    db "Q-DE-NP", 0
n_q2    db "Q-DE-GP", 0
n_q3    db "Q-GP-NP", 0
n_q4    db "Q-UD-NP", 0
n_r1    db "R-UD-FRAME", 0
n_r2    db "R-GP-FRAME", 0
n_r3    db "R-INT-FRAME", 0
n_r4    db "R-DB-FRAME", 0
n_r5    db "R-UD-CTL", 0
n_r6    db "R-DR6-STALE", 0
n_r7    db "R-DB-TWO", 0
n_p1    db "P-GP-CTL", 0
n_p2    db "P-PF-IDTPF", 0

; ---------------------------------------------------------------- output
file_open:
        cmp     byte [append], 0
        je      .create
        mov     ax, 0x3D01
        mov     dx, s_file
        int     0x21
        jc      .create
        mov     [fh], ax
        mov     bx, ax
        mov     ax, 0x4202
        xor     cx, cx
        xor     dx, dx
        int     0x21
        ret
.create:
        mov     ah, 0x3C
        xor     cx, cx
        mov     dx, s_file
        int     0x21
        jnc     .ok
        mov     dx, s_nofile
        jmp     die
.ok:    mov     [fh], ax
        ret

; the line so far (LINEBUF..DI) to the file (committed) and the screen; DI back to LINEBUF
line_commit:
        mov     cx, di
        sub     cx, LINEBUF
        jcxz    .z
        mov     bx, [fh]
        mov     dx, LINEBUF
        mov     ah, 0x40
        int     0x21
        mov     cx, di
        sub     cx, LINEBUF
        mov     bx, 1
        mov     dx, LINEBUF
        mov     ah, 0x40
        int     0x21
        mov     bx, [fh]
        mov     ah, 0x68
        int     0x21
.z:     mov     di, LINEBUF
        ret
line_end:
        mov     ax, 0x0A0D
        stosw
        jmp     line_commit

puts:   lodsb
        test    al, al
        jz      .d
        stosb
        jmp     puts
.d:     ret
hex8:   push    eax
        shr     eax, 16
        call    hex4
        pop     eax
hex4:   push    ax
        mov     al, ah
        call    hex2
        pop     ax
hex2:   push    ax
        shr     al, 4
        call    .n
        pop     ax
        and     al, 0x0F
.n:     and     al, 0x0F
        add     al, '0'
        cmp     al, '9'
        jbe     .s
        add     al, 7
.s:     stosb
        ret

; ---------------------------------------------------------------- data
s_v86   db "CPUEDGE: the CPU is in virtual 8086 mode (EMM386?): boot plain DOS", 13, 10, "$"
s_mem   db "CPUEDGE: needs 256 KiB of free conventional memory", 13, 10, "$"
s_nofile db "CPUEDGE: cannot create CPUEDGE.TXT", 13, 10, "$"
s_file  db "CPUEDGE.TXT", 0
s_begin db "CPUEDGE V1 BEGIN groups=", 0
s_psp   db " psp=", 0
s_top   db " top=", 0
s_a20   db " a20=", 0
s_cr0   db " cr0=", 0
s_g     db " g=", 0
s_pd    db " pd=", 0
s_end   db "CPUEDGE END rows=", 0
s_oreset db " o=RESET edx=", 0
s_onone db " o=NONE", 0
s_oexc  db " o=EXC v=", 0
s_ec    db " ec=", 0
s_ip    db " ip=", 0
s_cs    db " cs=", 0
s_fl    db " fl=", 0
s_at    db " at=", 0
s_insn  db "INSN", 0
s_exit  db "EXIT", 0
s_other db "OTHER", 0
s_pad   db "PAD", 0
s_sp    db " sp=", 0
s_ss    db " ss=", 0
s_f     db " f=", 0
s_r     db " r=", 0
s_cr2   db " cr2=", 0
s_tr    db " tr=", 0
s_m     db " m=", 0
s_t     db " t=", 0
s_pre   db " pre=", 0
s_gp    db " p=", 0
s_h     db " h=", 0
s_bl    db " bl=", 0
s_ty    db " ty=", 0
s_ta    db " ta=", 0
s_o16   db " o16=", 0
s_o32   db " o32=", 0
s_gl    db " gl=", 0
s_d6    db " d6=", 0
s_hs    db " hs=", 0

groups  db "aefgbhijklmnoqrdp", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
align 4
lin     dd 0
dos_cr0 dd 0
save404 dd 0
pd_lin  dd 0
g_lin   dd 0
r_edx   dd 0
pm_esp  dd 0
pm_body dd 0
row_op  dd 0
row_insn dd 0
row_exit dd 0
f_upper dd 0
g_ecx   dd 0
g_esi   dd 0
g_edi   dd 0
g_eax   dd 0
g_pre   dd 0
h_vec   dd 0
h_ip    dd 0
h_sp    dd 0
h_cr2   dd 0
h_frame times 10 dd 0
h_regs  times 8 dd 0
f_regs  times 9 dd 0
gdtr    dw 0
        dd 0
pm_idtr dw 0
        dd 0
rm_idtr dw 0
        dd 0
dos_idtr dw 0
        dd 0
psp     dw 0
fh      dw 0
nrows   dw 0
rm_sp   dw 0
rm_sp2  dw 0
row_fn  dw 0
row_body dw 0
row_extra dw 0
e_ss    dw 0
e_sp    dw 0
h_ss    dw 0
h_tr    dw 0
h_sp16  dw 0
h_vecb  db 0
ta_tr   dw 0
portc   db 0
imr_m   db 0
imr_s   db 0
a20_on  db 0
append  db 0
skip_on db 0
after_name times 32 db 0
h_hit   db 0
r_reset db 0
ta_hit  db 0
f_hit   db 0
row_mode db 0
t_vec   db 0
t_wdr6  db 0
align 4
t_eax   dd 0                            ; t_eax..t_fl: one record's 20 bytes, in this order
t_ebx   dd 0
t_ecx   dd 0
t_edx   dd 0
t_fl    dd 0
r_dr6   dd 0
        align 2
r_data  dw 0
t_tab   dw 0
t_cnt   dw 0
t_flist dw 0
t_wp    dw 0
t_fin   dw 0
t_code  dw 0
l_ss    dw 0
l_sv    dw 0
l_ret   dw 0
l_r0    dw 0
l_r1    dw 0
l_r2    dw 0

; the image must end below BUF_GDT (the Makefile refuses a larger one)
