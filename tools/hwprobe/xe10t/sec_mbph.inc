/* sec_mbph.inc - XE10F /XPMBPH: does a 0x0411 index write restart index 00's four-read 0x0413
 * sequence (docs/probes/XUNI-XE10-decode.txt; the Xe10 reads 13,53,93,D3 repeated,
 * docs/probes/XPORT-XE10-XPMB.TXT `X XPMB I00 v=13,53,93,D3,13,53,93,D3`).
 *
 * For k = 1, 2, 3 reads before the change, three trials each, IF = 0 per row:
 *   K<k>A<t>  0x0411 <- 00; 0x0413 k times (pre); 0x0411 <- 63, then 00; 0x0413 four times (post)
 *   K<k>S<t>  the same with 0x0411 <- 00 written twice (no other index between): the control
 * Row: `X XPMBPH <tag> pre=.. post=a,b,c,d`. A post starting at 13 after A means the index change
 * restarts the sequence; S tells whether any 0x0411 write does. The as-found index is read first
 * (XPMB's AF row) and written back at the end (RESTORE).
 */
tc_xpmbph:  .asciz "W: 0411 (00, 63, as found at the end)"
nm_xpmbph:  .asciz "XPMBPH"
mp_tag:     .asciz "K1A1"
mp_k_pre:   .asciz "pre"
mp_k_post:  .asciz "post"
mp_k:       .byte 0
mp_t:       .byte 0
mp_mode:    .byte 0                     /* 0x63 for A, 0x00 for S */
mp_pre:     .space 4
mp_post:    .space 4

mp_row:
    mov     al, byte ptr [mp_k]
    add     al, '0'
    mov     byte ptr [mp_tag+1], al
    mov     al, 'A'
    cmp     byte ptr [mp_mode], 0
    jne     1f
    mov     al, 'S'
1:  mov     byte ptr [mp_tag+2], al
    mov     al, byte ptr [mp_t]
    add     al, '0'
    mov     byte ptr [mp_tag+3], al
    mov     si, offset mp_tag
    mov     ax, 0x0413
    call    xq_mark
    cli
    mov     byte ptr [xq_wr], 1
    mov     dx, 0x0411
    xor     al, al
    out     dx, al
    mov     dx, 0x0413
    movzx   cx, byte ptr [mp_k]
    mov     di, offset mp_pre
    call    xq_rd
    mov     dx, 0x0411
    mov     al, byte ptr [mp_mode]
    out     dx, al
    xor     al, al
    out     dx, al
    mov     dx, 0x0413
    mov     cx, 4
    mov     di, offset mp_post
    call    xq_rd
    sti
    mov     si, offset mp_tag
    call    mk_x
    mov     si, offset mp_k_pre
    mov     bx, offset mp_pre
    movzx   cx, byte ptr [mp_k]
    call    xq_pr
    mov     si, offset mp_k_post
    mov     bx, offset mp_post
    mov     cx, 4
    call    xq_pr
    jmp     out_nl

sec_xpmbph:
    mov     si, offset nm_xpmbph
    mov     eax, WD_10S
    mov     bx, offset xm_exit
    call    sec_begin
    call    xm_af
    mov     byte ptr [mp_k], 1
1:  mov     byte ptr [mp_t], 1
2:  mov     byte ptr [mp_mode], 0x63
    call    mp_row
    mov     byte ptr [mp_mode], 0x00
    call    mp_row
    inc     byte ptr [mp_t]
    cmp     byte ptr [mp_t], 3
    jbe     2b
    inc     byte ptr [mp_k]
    cmp     byte ptr [mp_k], 3
    jbe     1b
    jmp     xm_exit
