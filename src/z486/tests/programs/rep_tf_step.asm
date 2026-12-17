; REP MOVSB/STOSB/CMPSB/LODSB with TF set: one #DB per iteration
BITS 16
org 0
start:
    cli
    cld
    xor ax,ax
    mov es,ax
    mov ss,ax
    mov sp,0x7000
    mov ax,cs
    mov ds,ax
    mov word [es:4], hdb
    mov word [es:6], 0x1000
    mov word [cnt],0
    mov si,src
    mov di,0x6000
    mov cx,5
    pushf
    pop ax
    or ax,0x100
    push ax
    popf
    nop
    rep movsb
    mov cx,4
    mov al,0x55
    rep stosb
    mov si,src
    mov di,0x6000
    mov cx,3
    repe cmpsb
    mov cx,2
    rep lodsb
    pushf
    pop ax
    and ax,0xfeff
    push ax
    popf
    mov ax,[cnt]
    out 0xe4,ax
    cmp ax, 26
    jne fail
    cmp byte [es:0x6004],5
    jne fail
    cmp byte [es:0x6008],0x55
    jne fail
    cmp si,src+5
    jne fail
    mov al,1
    out 0xe0,al
    hlt
fail:
    mov al,0xff
    out 0xe0,al
    hlt
hdb:
    inc word [cs:cnt]
    iret
cnt: dw 0
src: db 1,2,3,4,5,6,7,8
