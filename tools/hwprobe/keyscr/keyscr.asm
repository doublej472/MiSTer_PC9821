; KEYSCR - a resident key script for unattended game runs (NASM, a DOS .COM).
;
;   KEYSCR file.bin    load the compiled script (mkgamekit.py), stay resident, hook INT 18h
;   KEYSCR /D          print the resident copy's counters (call counts per key group, injections, times)
;
; The resident copy is found by walking the DOS memory arena for a block that holds the signature 'KSCR' just
; before the handler, so no unknown BIOS function is ever called.
;
; It acts on INT 18h AH=04h, the keyboard BIOS's key-group sense (AL = group, AH = the group's key bits on return;
; undoc98 `bios.txt`, INT 18h function 04h), and AH=02h, the shift-key sense. On both it first sets, in the BIOS
; key-state table at 0000:052A (one byte per group, the bits 04h returns), the bits of every script entry active at
; the current time, and clears the bits it set earlier whose entries have ended. A program that reads the table
; directly sees them at its next read: th05 reads 052A-0530 and then calls 02h once per input poll. On 04h the
; active bits are also ORed into AH after the original handler. Every other call goes straight to the original
; handler. A program that uses only the key buffer (functions 00h and 01h) sees no injected key: the /D counters
; show which calls it made.
; It drives a game for a capture; it is never evidence for keyboard behaviour.
;
; Time is the 307.2 kHz ARTIC counter (port 0x5C word, 0x5F high byte; docs/dev/pc9821-port-status.md), extended to
; 32 bits at each call, from the moment KEYSCR goes resident. A gap of more than 54 s between two 04h calls loses
; whole laps of the 24-bit counter.
;
; Script file: 'KS01', a word count N (at most MAXENT), then N entries of 12 bytes: dword start and dword end in
; ARTIC ticks after the load, byte group, byte mask, word 0.

        org     0x100
        cpu     386

MAXENT  equ     128

start:  jmp     main

; ---- resident part ----
old18:      dd      0
t_last:     dd      0                   ; the last 24-bit ARTIC reading
t_ext:      dd      0                   ; the extended count since the load
calls:      times 16 dd 0               ; 04h calls per group (AL & 15)
inj:        dd      0                   ; calls whose AH was changed
first_t:    dd      0xFFFFFFFF          ; time of the first 04h call
last_t:     dd      0                   ; time of the last 04h call
inj_first:  dd      0xFFFFFFFF          ; time of the first injection
inj_last:   dd      0
c02:        dd      0                   ; 02h calls
tinj:       dd      0                   ; changes written to the key-state table
prev:       times 16 db 0               ; the bits set in the table, per group
newb:       times 16 db 0
nent:       dw      0
ents:       times MAXENT*12 db 0
res_end:

; artic: EAX = the extended ARTIC count (updates t_last, t_ext). Uses EDX.
artic:
.again: in      al, 0x5F
        mov     dl, al
        in      ax, 0x5C
        push    ax
        in      al, 0x5F
        cmp     al, dl
        pop     ax
        jne     .again
        movzx   eax, ax
        movzx   edx, dl
        shl     edx, 16
        or      eax, edx                ; the 24-bit reading
        mov     edx, eax
        sub     eax, [cs:t_last]
        and     eax, 0x00FFFFFF
        add     [cs:t_ext], eax
        mov     [cs:t_last], edx
        mov     eax, [cs:t_ext]
        ret

sig:        db  'KSCR'
int18:  cmp     ah, 0x04
        je      .sense
        cmp     ah, 0x02
        je      .shift
        jmp     far [cs:old18]
.shift: push    eax
        push    edx
        push    si
        push    cx
        push    bx
        inc     dword [cs:c02]
        call    artic
        call    table
        pop     bx
        pop     cx
        pop     si
        pop     edx
        pop     eax
        jmp     far [cs:old18]
.sense: push    eax
        push    edx
        push    si
        push    cx
        push    bx
        mov     bl, al
        and     bx, 0x0F
        call    artic                   ; EAX = now
        push    bx
        call    table
        pop     bx
        shl     bx, 2
        inc     dword [cs:calls+bx]
        shr     bx, 2
        cmp     dword [cs:first_t], 0xFFFFFFFF
        jne     .nf
        mov     [cs:first_t], eax
.nf:    mov     [cs:last_t], eax
        mov     si, ents
        mov     cx, [cs:nent]
        xor     dh, dh                  ; DH = the bits to add
.ent:   jcxz    .done
        cmp     [cs:si+8], bl
        jne     .next
        cmp     eax, [cs:si]
        jb      .next
        cmp     eax, [cs:si+4]
        jae     .next
        or      dh, [cs:si+9]
.next:  add     si, 12
        dec     cx
        jmp     .ent
.done:  mov     [cs:inj_bits], dh
        test    dh, dh
        jz      .call
        inc     dword [cs:inj]
        cmp     dword [cs:inj_first], 0xFFFFFFFF
        jne     .ni
        mov     [cs:inj_first], eax
.ni:    mov     [cs:inj_last], eax
.call:  pop     bx
        pop     cx
        pop     si
        pop     edx
        pop     eax
        pushf
        call    far [cs:old18]          ; the original 04h: AH = the group's bits
        pushf
        or      ah, [cs:inj_bits]
        popf
        retf    2                       ; keep the flags the original handler returned
inj_bits:   db  0

; table: bring the key-state table at 0000:052A to the script's bits at time EAX. Keeps EAX; uses BX, CX, DX, SI.
table:  push    es
        xor     bx, bx
.z:     mov     byte [cs:newb+bx], 0
        inc     bx
        cmp     bx, 16
        jb      .z
        mov     si, ents
        mov     cx, [cs:nent]
.e:     jcxz    .ap
        cmp     eax, [cs:si]
        jb      .n
        cmp     eax, [cs:si+4]
        jae     .n
        movzx   bx, byte [cs:si+8]
        and     bx, 0x0F
        mov     dl, [cs:si+9]
        or      [cs:newb+bx], dl
.n:     add     si, 12
        dec     cx
        jmp     .e
.ap:    xor     bx, bx
        mov     es, bx
        pushf
        cli
.g:     mov     dl, [cs:prev+bx]
        mov     dh, [cs:newb+bx]
        cmp     dl, dh
        je      .s
        mov     [cs:prev+bx], dh
        not     dl
        and     dl, [es:0x52A+bx]
        or      dl, dh
        mov     [es:0x52A+bx], dl
        inc     dword [cs:tinj]
.s:     inc     bx
        cmp     bx, 16
        jb      .g
        popf
        pop     es
        ret
res_tail:

; ---- transient part ----
main:   cld
        mov     [psp_self], cs
        mov     si, 0x81
.sp:    lodsb
        cmp     al, ' '
        je      .sp
        cmp     al, 0x0D
        je      usage
        cmp     al, '/'
        je      dump
        dec     si
        mov     dx, si
.name:  lodsb
        cmp     al, ' '
        je      .end
        cmp     al, 0x0D
        jne     .name
.end:   mov     byte [si-1], 0
        mov     ax, 0x3D00              ; open for reading
        int     0x21
        jc      e_open
        mov     bx, ax
        mov     ah, 0x3F
        mov     cx, 6
        mov     dx, hdr
        int     0x21
        jc      e_read
        cmp     ax, 6
        jne     e_read
        cmp     dword [hdr], 'KS01'
        jne     e_fmt
        mov     cx, [hdr+4]
        cmp     cx, MAXENT
        ja      e_fmt
        mov     [nent], cx
        imul    cx, cx, 12
        mov     ah, 0x3F
        mov     dx, ents
        push    cx
        int     0x21
        pop     cx
        jc      e_read
        cmp     ax, cx
        jne     e_read
        mov     ah, 0x3E
        int     0x21
        call    find                    ; already resident?
        jnc     e_twice
        call    artic                   ; t_last from now; the count starts at 0
        mov     dword [t_ext], 0
        mov     ax, 0x3518
        int     0x21
        mov     [old18], bx
        mov     [old18+2], es
        mov     ax, 0x2518
        mov     dx, int18
        int     0x21
        mov     dx, m_ok
        mov     ah, 0x09
        int     0x21
        mov     ax, [nent]
        call    pdec
        mov     dx, m_crlf
        mov     ah, 0x09
        int     0x21
        mov     dx, res_tail + 15
        shr     dx, 4
        mov     ax, 0x3100
        int     0x21

usage:  mov     dx, m_use
        jmp     fail
e_open: mov     dx, m_open
        jmp     fail
e_read: mov     dx, m_read
        jmp     fail
e_fmt:  mov     dx, m_fmt
        jmp     fail
e_twice:
        mov     dx, m_twice
fail:   mov     ah, 0x09
        int     0x21
        mov     ax, 0x4C01
        int     0x21

; /D: the resident copy's counters
dump:   call    find
        jnc     .found
        mov     dx, m_none
        jmp     fail
.found: mov     si, old18               ; ES:SI = the resident old18
        mov     dx, m_calls
        mov     ah, 0x09
        int     0x21
        xor     cx, cx
.g:     mov     bx, cx
        shl     bx, 2
        mov     eax, [es:si + (calls - old18) + bx]
        call    pdec32
        mov     dl, ' '
        mov     ah, 0x02
        int     0x21
        inc     cx
        cmp     cx, 16
        jb      .g
        mov     dx, m_inj
        mov     ah, 0x09
        int     0x21
        mov     eax, [es:si + (inj - old18)]
        call    pdec32
        mov     dx, m_first
        mov     ah, 0x09
        int     0x21
        mov     eax, [es:si + (first_t - old18)]
        call    pdec32
        mov     dx, m_last
        mov     ah, 0x09
        int     0x21
        mov     eax, [es:si + (last_t - old18)]
        call    pdec32
        mov     dx, m_ifirst
        mov     ah, 0x09
        int     0x21
        mov     eax, [es:si + (inj_first - old18)]
        call    pdec32
        mov     dx, m_ilast
        mov     ah, 0x09
        int     0x21
        mov     eax, [es:si + (inj_last - old18)]
        call    pdec32
        mov     dx, m_c02
        mov     ah, 0x09
        int     0x21
        mov     eax, [es:si + (c02 - old18)]
        call    pdec32
        mov     dx, m_tinj
        mov     ah, 0x09
        int     0x21
        mov     eax, [es:si + (tinj - old18)]
        call    pdec32
        mov     dx, m_nent
        mov     ah, 0x09
        int     0x21
        movzx   eax, word [es:si + (nent - old18)]
        call    pdec32
        mov     dx, m_crlf
        mov     ah, 0x09
        int     0x21
        mov     ax, 0x4C00
        int     0x21

; find: CF clear and ES = the resident copy's PSP segment when a memory block other than this program's holds the
; signature at sig; CF set when none does. The arena starts at the segment in the word before the list of lists
; (INT 21h AH=52h) and each block's header is 'M', or 'Z' for the last, with its size in paragraphs at offset 3.
find:   push    ax
        push    bx
        push    cx
        push    si
        push    di
        mov     ah, 0x52
        int     0x21
        mov     ax, [es:bx-2]
.blk:   mov     es, ax
        mov     cl, [es:0]
        cmp     cl, 'M'
        je      .ok
        cmp     cl, 'Z'
        jne     .none
.ok:    mov     bx, ax
        inc     bx                      ; the block's data
        cmp     bx, [cs:psp_self]
        je      .skip
        mov     es, bx
        mov     si, sig
        mov     di, sig
        push    ds
        push    cs
        pop     ds
        mov     cx, 4
        repe    cmpsb
        pop     ds
        je      .hit
.skip:  mov     es, ax
        cmp     byte [es:0], 'Z'
        je      .none
        add     ax, [es:3]
        inc     ax
        jmp     .blk
.hit:   mov     es, bx
        clc
        jmp     .ret
.none:  stc
.ret:   pop     di
        pop     si
        pop     cx
        pop     bx
        pop     ax
        ret

pdec:   movzx   eax, ax
pdec32: push    eax
        push    ebx
        push    ecx
        push    edx
        mov     ebx, 10
        xor     ecx, ecx
.d:     xor     edx, edx
        div     ebx
        push    dx
        inc     cx
        test    eax, eax
        jnz     .d
.p:     pop     dx
        add     dl, '0'
        mov     ah, 0x02
        int     0x21
        loop    .p
        pop     edx
        pop     ecx
        pop     ebx
        pop     eax
        ret

psp_self:   dw  0
hdr:        times 6 db 0
m_use:      db  'KEYSCR file.bin | KEYSCR /D', 13, 10, '$'
m_open:     db  'KEYSCR: cannot open the script', 13, 10, '$'
m_read:     db  'KEYSCR: short read', 13, 10, '$'
m_fmt:      db  'KEYSCR: not a KS01 script, or too many entries', 13, 10, '$'
m_twice:    db  'KEYSCR: already resident', 13, 10, '$'
m_none:     db  'KEYSCR: not resident', 13, 10, '$'
m_ok:       db  'KEYSCR resident, entries $'
m_calls:    db  'KEYSCR calls_per_group $'
m_inj:      db  13, 10, 'KEYSCR injected $'
m_first:    db  ' first_call $'
m_last:     db  ' last_call $'
m_ifirst:   db  ' first_inj $'
m_ilast:    db  ' last_inj $'
m_c02:      db  ' calls_02 $'
m_tinj:     db  ' table_writes $'
m_nent:     db  ' entries $'
m_crlf:     db  13, 10, '$'
