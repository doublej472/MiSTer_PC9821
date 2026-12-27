/* ide640.s - IDE640, what IDE ports 0x0640 and 0x0641 read on each bank (0x0432) with device 0
 * and device 1 selected and no command pending. Read-only except the bank select (0x0432) and the
 * drive/head register (0x064C), both put back. Run on the core first, then on the Xe10.
 *
 *   IDE640 > IDE640.TXT        (no arguments; instant; plain DOS)
 *
 * The bank select is ideprobe's (tools/hwprobe/ideprobe/ideprobe.s pm_bank): 0x0432 read as
 * found, written, put back, all under cli with no BIOS call between. For bank 00 (the as-found
 * idle bank at a DOS prompt, docs/probes/KIT1-XE10-IDEPROBE.TXT `0432=00`) and bank 01 (the
 * live bank, `task file with 0432=01 (live bank)`): the task file read as found, then with
 * 0x064C <- A0 (device 0) and <- B0 (device 1); each row reads 0x0640, 0x0641 (twice), 0x064E
 * (status) and 0x064C. 0x064C goes back to its as-found read before the bank is left; 0x0432
 * last. No command register is ever written.
 *
 * THE MACHINE (docs/probes/XAUTO2-XE10-IDE640.TXT:2-7): 0x0641 reads FF FF on every row, both
 * banks and both devices; 0x0640 reads 06 on bank 00 and A0 (device 0) / 0E (device 1) on bank
 * 01. ide640_decode.py prints a core capture beside it (core first, then the machine).
 *
 * IDE6402.COM (--defsym V2=1, kit 13; ide640.com builds as before) adds, after those rows and on
 * banks 00 and 01 with 0x064C <- A0 (todo/probe-corrections/xauto-split-steps.md (c): a write
 * latch, a read latch or a strap), the steps S1 0x0646 <- 5A, S2 0x0644 <- 3C, S3 0x064C <- A0 then
 * `out 0x5F`, S4 a 0x064E read, S5 a 0x0642 read, each followed by 0x0640 and 0x0641 reads:
 *   `IDE2 bank=bb step=Sn st=ss r640=vv r641=vv`   (st: 0x064E before the step; BSY/DRQ shown)
 * and on each bank with 0x064C <- B0 and <- A0 (todo/storage/ide-absent-readback.md (b)):
 *   `IDETF bank=bb dh=dd tf=642 644 646 648 64A 64C 64E a74C=vv a74E=vv`
 * 0x0644 and 0x0646 are read first on each bank and written back with 0x064C before the bank is
 * left (`RESTORE2 bank=bb 0644 was=.. now=.. 0646 was=.. now=..`). No command register is written.
 *
 * BUILD: make -C tools/hwprobe ide640/ide640.com ide640/ide6402.com
 */
    .code16
    .intel_syntax noprefix
    .section .text
    .global _start

_start:
    push    cs
    pop     ds
    push    cs
    pop     es
    cld
    mov     dx, offset s_hdr
    call    puts
    cli
    mov     dx, 0x0432
    in      al, dx
    mov     [bank_was], al
    mov     di, offset res
    mov     si, offset banks
1:  lodsb
    cmp     al, 0xEE
    je      5f
    mov     dx, 0x0432
    out     dx, al
    call    iodly
    mov     dx, 0x064C
    in      al, dx
    mov     [dh_was], al
    mov     al, 0xFF                /* the as-found row: no 064C write */
    call    one
    mov     al, 0xA0
    call    one
    mov     al, 0xB0
    call    one
    mov     dx, 0x064C
    mov     al, [dh_was]
    out     dx, al
    call    iodly
    jmp     1b
5:  mov     dx, 0x0432
    mov     al, [bank_was]
    out     dx, al
    call    iodly
    in      al, dx
    mov     [bank_now], al
    sti
    /* print */
    mov     si, offset res
    mov     cx, 6
6:  mov     dx, offset s_row
    call    puts
    mov     al, [si]
    call    puthex8
    mov     dx, offset s_dh
    call    puts
    mov     al, [si + 1]
    cmp     al, 0xFF
    jne     7f
    mov     dx, offset s_asf
    call    puts
    jmp     8f
7:  call    puthex8
8:  mov     dx, offset s_640
    call    puts
    mov     al, [si + 2]
    call    puthex8
    mov     dx, offset s_641
    call    puts
    mov     al, [si + 3]
    call    puthex8
    call    putsp
    mov     al, [si + 4]
    call    puthex8
    mov     dx, offset s_64e
    call    puts
    mov     al, [si + 5]
    call    puthex8
    mov     dx, offset s_64c
    call    puts
    mov     al, [si + 6]
    call    puthex8
    call    putnl
    add     si, 8
    loop    6b
    mov     dx, offset s_rest
    call    puts
    mov     al, [bank_was]
    call    puthex8
    mov     dx, offset s_now
    call    puts
    mov     al, [bank_now]
    call    puthex8
    call    putnl
    .ifdef V2
    call    v2_rows
    .endif
    mov     dx, offset s_done
    call    puts
    mov     ax, 0x4C00
    int     0x21

/* one: AL = the 0x064C value (FF = none); stores {bank, dh, 640, 641, 641, 64E, 64C, 0} at DI */
one:
    push    ax
    mov     dx, 0x0432
    in      al, dx
    stosb
    pop     ax
    stosb
    cmp     al, 0xFF
    je      1f
    mov     dx, 0x064C
    out     dx, al
    call    iodly
1:  mov     dx, 0x0640
    in      al, dx
    stosb
    mov     dx, 0x0641
    in      al, dx
    stosb
    in      al, dx
    stosb
    mov     dx, 0x064E
    in      al, dx
    stosb
    mov     dx, 0x064C
    in      al, dx
    stosb
    xor     al, al
    stosb
    ret

    .ifdef V2
/* v2_rows: per bank in v2_banks, under cli: the S1-S5 steps and the IDETF rows into v2_res, then
 * the registers put back; printed after sti */
v2_rows:
    mov     si, offset banks
    mov     di, offset v2_res
1:  lodsb
    cmp     al, 0xEE
    je      9f
    push    si
    mov     [v2_bank], al
    cli
    mov     dx, 0x0432
    in      al, dx
    mov     [bank_was], al
    mov     al, [v2_bank]
    out     dx, al
    call    iodly
    mov     dx, 0x064C
    in      al, dx
    mov     [dh_was], al
    mov     dx, 0x0644
    in      al, dx
    mov     [v2_644], al
    mov     dx, 0x0646
    in      al, dx
    mov     [v2_646], al
    mov     dx, 0x064C
    mov     al, 0xA0
    out     dx, al
    call    iodly
    mov     bl, 1                   /* S1..S5: {step, st, 640, 641} */
2:  mov     al, bl
    stosb
    mov     dx, 0x064E
    in      al, dx
    stosb
    cmp     bl, 1
    jne     3f
    mov     dx, 0x0646
    mov     al, 0x5A
    out     dx, al
    jmp     7f
3:  cmp     bl, 2
    jne     4f
    mov     dx, 0x0644
    mov     al, 0x3C
    out     dx, al
    jmp     7f
4:  cmp     bl, 3
    jne     5f
    mov     dx, 0x064C
    mov     al, 0xA0
    out     dx, al
    out     0x5F, al
    jmp     7f
5:  cmp     bl, 4
    jne     6f
    mov     dx, 0x064E
    in      al, dx
    jmp     7f
6:  mov     dx, 0x0642
    in      al, dx
7:  mov     dx, 0x0640
    in      al, dx
    stosb
    mov     dx, 0x0641
    in      al, dx
    stosb
    inc     bl
    cmp     bl, 5
    jbe     2b
    mov     al, 0xB0                /* IDETF: B0, then A0: {dh, 642..64E (7), 74C, 74E} */
    call    v2_tf
    mov     al, 0xA0
    call    v2_tf
    mov     dx, 0x0644
    mov     al, [v2_644]
    out     dx, al
    mov     dx, 0x0646
    mov     al, [v2_646]
    out     dx, al
    mov     dx, 0x064C
    mov     al, [dh_was]
    out     dx, al
    call    iodly
    mov     dx, 0x0644
    in      al, dx
    stosb
    mov     dx, 0x0646
    in      al, dx
    stosb
    mov     dx, 0x0432
    mov     al, [bank_was]
    out     dx, al
    call    iodly
    sti
    /* print this bank */
    push    di
    mov     si, di
    sub     si, 5 * 4 + 2 * 10 + 2
    mov     cx, 5
8:  mov     dx, offset s2_row
    call    puts
    mov     al, [v2_bank]
    call    puthex8
    mov     dx, offset s2_step
    call    puts
    lodsb
    call    puthex8
    mov     dx, offset s2_st
    call    puts
    lodsb
    call    puthex8
    mov     dx, offset s_640
    call    puts
    lodsb
    call    puthex8
    mov     dx, offset s_641
    call    puts
    lodsb
    call    puthex8
    call    putnl
    loop    8b
    mov     cx, 2
10: mov     dx, offset s2_tf
    call    puts
    mov     al, [v2_bank]
    call    puthex8
    mov     dx, offset s_dh
    call    puts
    lodsb
    call    puthex8
    mov     dx, offset s2_tf2
    call    puts
    push    cx
    mov     cx, 7
11: lodsb
    call    puthex8
    cmp     cx, 1
    je      12f
    call    putsp
12: loop    11b
    pop     cx
    mov     dx, offset s2_74c
    call    puts
    lodsb
    call    puthex8
    mov     dx, offset s2_74e
    call    puts
    lodsb
    call    puthex8
    call    putnl
    loop    10b
    mov     dx, offset s2_rest
    call    puts
    mov     al, [v2_bank]
    call    puthex8
    mov     dx, offset s2_r644
    call    puts
    mov     al, [v2_644]
    call    puthex8
    mov     dx, offset s_now
    call    puts
    lodsb
    call    puthex8
    mov     dx, offset s2_r646
    call    puts
    mov     al, [v2_646]
    call    puthex8
    mov     dx, offset s_now
    call    puts
    lodsb
    call    puthex8
    call    putnl
    pop     di
    pop     si
    jmp     1b
9:  ret

/* v2_tf: AL = the 0x064C value -> {dh, 642 644 646 648 64A 64C 64E, 74C, 74E} at DI */
v2_tf:
    stosb
    mov     dx, 0x064C
    out     dx, al
    call    iodly
    mov     dx, 0x0642
1:  in      al, dx
    stosb
    add     dx, 2
    cmp     dx, 0x0650
    jb      1b
    mov     dx, 0x074C
    in      al, dx
    stosb
    mov     dx, 0x074E
    in      al, dx
    stosb
    ret
    .endif

iodly:
    push    ax
    push    cx
    mov     cx, 8
1:  out     0x5F, al
    loop    1b
    pop     cx
    pop     ax
    ret

puthex8:
    push    ax
    push    dx
    push    ax
    shr     al, 4
    call    1f
    pop     ax
    and     al, 0x0F
    call    1f
    pop     dx
    pop     ax
    ret
1:  add     al, '0'
    cmp     al, '9'
    jbe     2f
    add     al, 7
2:  mov     dl, al
    push    ax
    mov     ah, 0x02
    int     0x21
    pop     ax
    ret
putsp:
    push    ax
    push    dx
    mov     dl, ' '
    mov     ah, 0x02
    int     0x21
    pop     dx
    pop     ax
    ret
putnl:
    push    dx
    mov     dx, offset s_nl
    call    puts
    pop     dx
    ret
puts:
    push    ax
    mov     ah, 0x09
    int     0x21
    pop     ax
    ret

s_hdr:      .ascii "IDE640 v1: 0x0640/0x0641 per bank (0x0432) and device (0x064C), no command\r\n$"
s_row:      .ascii "IDE bank=$"
s_dh:       .ascii " dh=$"
s_asf:      .ascii "--$"
s_640:      .ascii " r640=$"
s_641:      .ascii " r641=$"
s_64e:      .ascii " r64E=$"
s_64c:      .ascii " r64C=$"
s_rest:     .ascii "RESTORE 0432 was=$"
s_now:      .ascii " now=$"
s_done:     .ascii "IDE640 DONE\r\n$"
s_nl:       .ascii "\r\n$"
banks:      .byte 0x00, 0x01, 0xEE
bank_was:   .byte 0
bank_now:   .byte 0
dh_was:     .byte 0
res:        .fill 48, 1, 0
    .ifdef V2
s2_row:     .ascii "IDE2 bank=$"
s2_step:    .ascii " step=S$"
s2_st:      .ascii " st=$"
s2_tf:      .ascii "IDETF bank=$"
s2_tf2:     .ascii " tf=$"
s2_74c:     .ascii " a74C=$"
s2_74e:     .ascii " a74E=$"
s2_rest:    .ascii "RESTORE2 bank=$"
s2_r644:    .ascii " 0644 was=$"
s2_r646:    .ascii " 0646 was=$"
v2_bank:    .byte 0
v2_644:     .byte 0
v2_646:     .byte 0
v2_res:     .fill 128, 1, 0
    .endif
