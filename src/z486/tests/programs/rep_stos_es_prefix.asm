; rep_stos_es_prefix - REP STOS that also carries an ES: override (26 F3 AB).
; The prefix is redundant: STOS always stores to ES:(E)DI.  A store to another page (DS) precedes
; it, so a run that reused that store's translation would land in the DS page.
; Failure data = DS:0100h << 16 | ES:0100h.
BITS 16
org 0
start:
    cli
    cld
    mov ax,3000h
    mov ds,ax
    mov ax,4000h
    mov es,ax
    xor bx,bx
    xor si,si
    xor bp,bp
    xor ax,ax
    mov [0100h],ax
    mov [es:0100h],ax
    mov di,0100h
    mov cx,4
    mov word [0200h],5555h      ; a store to DS page 30000h
    mov ax,1234h
    es rep stosw                ; 26 F3 AB
    mov ax,[es:0100h]
    cmp ax,1234h
    jne bad
    mov al,1
    out 0E0h,al
    hlt
bad:
    mov ax,[0100h]              ; what DS:0100h holds now
    shl eax,16
    mov ax,[es:0100h]
    out 0E4h,eax
    mov al,0FFh
    out 0E0h,al
    hlt
