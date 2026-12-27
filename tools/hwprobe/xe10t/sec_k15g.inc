/* sec_k15g.inc - the kit 15 binaries with graphics sections (XE15D, XE15O; --defsym K15=1): the
 * guard in front of every INT 18h call that drives the graphics GDC (AH = 30h, 40h, 41h, 42h).
 * The Xe10 BIOS writes the graphics GDC after `in al,A0 / test al,02 / jnz` (F000:792B) and waits
 * for DRAWING clear and FIFO EMPTY (F000:7CD8, F000:7CDF) with no bound, so a GDC left drawing
 * stops the machine inside the call (kit 14 step 29, docs/probes/KIT14-XE10-VECTE.TXT; the
 * analysis in todo/video/gdc-figd-gc-endless.md).
 *
 * k15_gsafe: CF = 0 when 0xA0 reads (status & 0C) = 04 (FIFO empty, not drawing) 256 times in a
 * row within 262144 reads. Otherwise RESET 00 with NP2kai's SYNC bytes for the scan rate 0x09A8
 * bit 0 reads (io/gdc.c defsyncs24 / defsyncs31) and 0D, as /GRST's R00_FIGD, which ended a draw
 * on the Xe10 (docs/probes/KIT14-XE10-GRST.TXT), then the test again. CF = 1 when the GDC still
 * reads busy: [k15_gdead] is set, one `RESTORE GRAPHICS_GDC_IDLE` line names it, and every later
 * guarded call is skipped (the step's RBOOT and the POST set the GDC up again).
 * k15_int18: the guarded INT 18h (AH as for INT 18h); a skipped call returns with AX unchanged.
 */
n_k15gdc:   .asciz "GRAPHICS_GDC_IDLE"
k15_sy24:   .byte 0x06, 0x26, 0x03, 0x11, 0x83, 0x07, 0x90, 0x65   /* NP2kai io/gdc.c defsyncs24 */
k15_sy31:   .byte 0x06, 0x26, 0x41, 0x0C, 0x83, 0x0D, 0x90, 0x89   /* NP2kai io/gdc.c defsyncs31 */

/* k15_gst: DX = 0xA0 -> CF = 0 when idle 256 times in a row */
k15_gst:
    push    ax
    push    ecx
    push    si
    mov     ecx, 0x40000
    xor     si, si
1:  in      al, dx
    and     al, 0x0C
    cmp     al, 0x04
    je      2f
    xor     si, si
    jmp     3f
2:  inc     si
    cmp     si, 256
    jae     4f
3:  dec     ecx
    jnz     1b
    pop     si
    pop     ecx
    pop     ax
    stc
    ret
4:  pop     si
    pop     ecx
    pop     ax
    clc
    ret

k15_gsafe:
    cmp     byte ptr [k15_gdead], 0
    jne     9f
    pushad
    mov     dx, 0xA0
    call    k15_gst
    jnc     8f
    inc     byte ptr [k15_gfix]
    mov     al, 0x00
    call    vc_gcmd
    mov     si, offset k15_sy24
    push    dx
    mov     dx, 0x09A8
    in      al, dx
    pop     dx
    test    al, 1
    jz      1f
    mov     si, offset k15_sy31
1:  mov     cx, 8
2:  lodsb
    call    vc_gpar
    loop    2b
    mov     al, 0x0D
    call    vc_gcmd
    call    k15_gst
    jnc     8f
    mov     byte ptr [k15_gdead], 1
    in      al, dx
    movzx   edx, al
    mov     eax, 0x04
    mov     si, offset n_k15gdc
    mov     cx, 0x0102
    mov     bl, 3
    call    rs_line
    popad
9:  stc
    ret
8:  popad
    clc
    ret

k15_int18:
    call    k15_gsafe
    jc      1f
    int     0x18
1:  ret

    VARS
k15_gdead:  .byte 0
k15_gfix:   .byte 0
    ENDVARS
