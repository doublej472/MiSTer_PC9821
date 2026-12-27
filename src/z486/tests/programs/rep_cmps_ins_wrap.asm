; rep_cmps_ins_wrap - REPE/REPNE CMPSB and REP INSB with a 16-bit address size:
; the offsets wrap at 64K, the upper halves of ESI, EDI and ECX are ignored and
; kept, and DF = 1 walks down through 0
;
; Intel486 PRM, REP and CMPS/INS: with a 16-bit address size SI, DI and CX are
; used, and wrap.  The loops walk a private copy of the source (CMPS) or the
; destination (INS) offset, which must wrap and ignore the upper half as the
; register does.  An `in al,dx` of the same port gives INS's expected byte.
;
; Fail (port E4): (case << 8) | check, then the value seen.
BITS 16
ORG 0

PORT    equ 0x300

start:
    cli
    cld
    xor ax, ax
    mov ss, ax
    mov sp, 0x7000
    mov ax, 0x2000
    mov ds, ax
    mov ax, 0x3000
    mov es, ax
    xor bx, bx

    ; the two 8-byte strings sit across each segment's end: FFFC..0003
    mov cx, 8
    mov di, 0xFFFC
    mov al, 0x10
.fill:
    mov [di], al
    mov [es:di], al
    inc al
    inc di
    loop .fill

    ; 1: REPE CMPSB up across the wrap, dirty upper halves, all equal
    mov esi, 0xABCDFFFC
    mov edi, 0x1234FFFC
    mov ecx, 0x77770008
    repe cmpsb
    mov dx, 0x0100
    mov ebp, 0x77770000
    call check_ecx
    mov ebp, 0xABCD0004
    call check_esi
    mov ebp, 0x12340004
    call check_edi

    ; 2: a difference after the wrap stops it there
    mov byte [es:0x0001], 0xEE
    mov esi, 0xABCDFFFC
    mov edi, 0x1234FFFC
    mov ecx, 0x77770008
    repe cmpsb
    mov dx, 0x0200
    mov ebp, 0x77770002
    call check_ecx
    mov ebp, 0xABCD0002
    call check_esi
    mov ebp, 0x12340002
    call check_edi

    ; 3: DF = 1, from 0003 down through 0: stops at 0001
    std
    mov esi, 0xABCD0003
    mov edi, 0x12340003
    mov ecx, 0x77770008
    repe cmpsb
    mov dx, 0x0300
    mov ebp, 0x77770005
    call check_ecx
    mov ebp, 0xABCD0000
    call check_esi
    mov ebp, 0x12340000
    call check_edi

    ; 4: DF = 1, REPNE words down across the wrap: none equal, CX runs out
    mov dword [0xFFFC], 0x11112222
    mov dword [0x0000], 0x33334444
    mov dword [es:0xFFFC], 0x55556666
    mov dword [es:0x0000], 0x77778888
    mov esi, 0xABCD0002
    mov edi, 0x12340002
    mov ecx, 0x77770004
    repne cmpsw
    mov dx, 0x0400
    mov ebp, 0x77770000
    call check_ecx
    mov ebp, 0xABCDFFFA
    call check_esi
    mov ebp, 0x1234FFFA
    call check_edi
    cld

    ; 5: REP INSB up across the wrap: eight bytes, the neighbours kept
    mov dx, PORT
    in al, dx
    mov ah, al
    not ah                          ; AH = a byte the port does not give
    mov cx, 12
    mov di, 0xFFFA
.plant:
    mov [es:di], ah
    inc di
    loop .plant
    mov edi, 0x1234FFFC
    mov ecx, 0x77770008
    rep insb
    push ax
    mov dx, 0x0500
    mov ebp, 0x77770000
    call check_ecx
    mov ebp, 0x12340004
    call check_edi
    pop ax
    mov cx, 8
    mov di, 0xFFFC
.look:
    cmp [es:di], al
    je .same
    mov dl, 5
    movzx ebp, byte [es:di]
    call fail
.same:
    inc di
    loop .look
    cmp [es:0xFFFB], ah
    jne .spill
    cmp [es:0x0004], ah
    je .done
.spill:
    mov dl, 6
    xor ebp, ebp
    call fail
.done:
    test bx, bx
    jnz bad
    mov al, 1
    out 0xe0, al
    hlt
bad:
    mov al, 0xff
    out 0xe0, al
    hlt

check_ecx:
    mov dl, 1
    cmp ecx, ebp
    je ret_ok
    mov ebp, ecx
    jmp fail
check_esi:
    mov dl, 2
    cmp esi, ebp
    je ret_ok
    mov ebp, esi
    jmp fail
check_edi:
    mov dl, 3
    cmp edi, ebp
    je ret_ok
    mov ebp, edi
fail:                               ; dx = case << 8 | check, ebp = the value
    inc bx
    push eax
    movzx eax, dx
    out 0xe4, eax
    mov eax, ebp
    out 0xe4, eax
    pop eax
ret_ok:
    ret
