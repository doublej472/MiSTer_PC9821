/* rhyen.s - what the PC-9801-86's extension enable (0xA460 bit 0) does to the YM2608 rhythm,
 * and to FM registers 0xB4 and 0x29, measured from the line out.
 *
 * On the Xe10 a drum keyed while 0xA460 bit 0 is clear does not sound, and plays once the bit is
 * set (the kit-9 PCMVOL3 run, todo/audio/adpcmb-cpu-fed.md), and with it clear base-bank reads of 0x10-0x1F, 0x22, 0x29
 * and 0xB4-0xB7 return FF (docs/probes/KIT1-XE10-YM29.TXT, docs/probes/KIT2-XE10-OPNA4.TXT).
 * NP2kai cbus/board86.c extendchannel(0) writes rhythm register 0x10 <- FF (every drum dumped)
 * and switches the FM to three channels, mono, when bit 0 drops. This run asks, with the pan
 * bits as the level-independent discriminator (the YM2608 manual: 0x18-0x1D bit 7 L, bit 6 R,
 * bits 4:0 the instrument level; 0x10 bit 7 dump, bits 5:0 BD SD TOP HH TOM RIM; 0x11 the
 * total level; 0xB4 bit 7 L, bit 6 R; 0x29 bit 7 the channel 4-6 enable):
 *   - are rhythm writes made while closed lost, or stored (only the output muted)?
 *   - does closing cut a sounding drum, and does reopening bring its tail back?
 *   - does a close/open cycle reset a rhythm register?
 *   - does a drum keyed while closed sound (its tail) once the extension opens?
 *   - are 0xB4 and 0x29 written while closed lost or stored; does the closed FM honour pan?
 * The snare (SD, 0x10 bit 1, 0x19) for the pan and level tests, the top cymbal (TOP, 0x10 bit 2,
 * 0x1A) for the timing tests: its ROM sample is 0x1740 bytes long against the snare's 0x280
 * (the start/end table in MAME's ymfm and in src/opna/jt12/hdl/adpcm/jt08_adpcm_cnt.v).
 *
 * THE RUN: the segments in seg_list, each a 1.6 s slot driven by its script (scr_*): writes to
 * the base bank (0x188/0x18A), the extended bank (0x18C/0x18E), 0xA460, and waits until a time
 * from the slot start. Every script but the marker and the floor first opens the extension and
 * silences every source, and at 1.4 s opens it again and silences every source. The 2756 Hz
 * PCM marker starts the run (the decoder's alignment), a silence follows, then two passes of
 * the tests with their references, an FM reference and a silence at the end: 47 segments,
 * about 1 min 20 s. CLOSE first writes SSG register 0x0B (the envelope period, silent with
 * every SSG volume 0), so a data byte whose select the closed board ignored lands there. 0x0B
 * is never read back, so a 'drop' verdict says the target register kept its value: whether the
 * data byte was dropped or landed on 0x0B is not observed.
 *
 * SAFETY. No disk access but stdout (INT 21h AH=02/09/40/4C), no DMA. IRQ12 is masked for the
 * whole run; the other interrupts stay enabled as DOS left them.
 * Writes: 0x188-0x18E (FM channels 1 and 4, the rhythm, 0x29, the SSG silenced), 0xA460
 * (bit 0), the 8259 slave IMR (IRQ12 masked, replayed at the end) and the -86 PCM ports
 * 0xA466-0xA46C. At the end every source is silenced, 0x29 is written 00, the PCM ports are put
 * back as found, every 0xA466 line is left at attenuation 0 and 0xA460 bits 1:0 as found.
 *
 * OUTPUT (stdout; RHYEN > RHYEN.TXT):
 *   SETUP     the chip ID (0x188 select FF), 0xA460/0xA466/0xA468/0xA46A as found
 *   SEGMENTS  per segment `SEG nn t=TTTTTTTT s=SS` (t = ARTIC ticks, 307200 Hz, from the first
 *             segment's start, 32 bits; s = the script's number in seg_list), every write as
 *             `  W ss dd @tttttt` (base bank), `  X ss dd @tttttt` (extended bank) or
 *             `  P pppp dd @tttttt` (a port), @ = ARTIC ticks from the segment start, after
 *             the write; the marker's `  PCM frames=... empty=... drain=...`; then
 *             `  ENDSEG art=XXXXXX bio=XXXX` (bio: the word at 0040:006C, the IBM-PC BIOS tick
 *             count; the PC-98 keeps none there, so it reads 0000 and checks nothing).
 *   RESTORE   what was put back
 * `RHYEN DONE` is the last line. Decode: tools/hwprobe/rhyen/rhyen_decode.py.
 *
 * BUILD: make -C tools/hwprobe rhyen/rhyen.com
 */
    .code16
    .intel_syntax noprefix
    .section .text
    .global _start

    .equ T_SLOT,     491520
    .equ T_1300MS,   399360
    .equ WAIT_OUTER, 128
    .equ LOG_MAX,    320

    .equ P_ID,       0xA460
    .equ P_STAT,     0xA466
    .equ P_CTL,      0xA468
    .equ P_DAC,      0xA46A
    .equ P_DATA,     0xA46C
    .equ PC_PRE,     4096
    .equ PC_ZERO,    256
    /* 1.0 s - the prefill's 28533 ticks - 319 tail frames' 2222 ticks */
    .equ PC_FEED_END, 276445
    .equ PC_BOUND,   0x00800000
    .equ PC_CTL_STOP, 0x00
    .equ PC_CTL_RST,  0x08
    .equ PC_CTL_PLAY, 0x80

    .equ OP_END, 0
    .equ OP_W,   1
    .equ OP_X,   2
    .equ OP_P,   3
    .equ OP_AT,  4
    .equ OP_DLY, 5
    .equ OP_SUB, 6

/* the script ops, four bytes each */
.macro OPEND
    .byte OP_END, 0, 0, 0
.endm
.macro OPW r, v
    .byte OP_W, \r, \v, 0
.endm
.macro OPX r, v
    .byte OP_X, \r, \v, 0
.endm
.macro OPP v
    .byte OP_P, \v, 0, 0
.endm
.macro OPAT ms
    .byte OP_AT, (((\ms) * 3072 / 10) & 0xFF), ((((\ms) * 3072 / 10) >> 8) & 0xFF), ((((\ms) * 3072 / 10) >> 16) & 0xFF)
.endm
.macro OPDLY ms
    .byte OP_DLY, (((\ms) * 3072 / 10) & 0xFF), ((((\ms) * 3072 / 10) >> 8) & 0xFF), ((((\ms) * 3072 / 10) >> 16) & 0xFF)
.endm
.macro OPSUB n, a
    .byte OP_SUB, \n, \a, 0
.endm
/* SUB 0 all_off, 1 FM channel 1 (arg = 0xB4), 2 FM channel 4 (arg = extended 0xB4), 3 the PCM marker */
.macro OPEN_EXT
    OPP 0x01
.endm
.macro CLOSE_EXT
    OPW 0x0B, 0x00
    OPP 0x00
.endm
/* one drum hit: dump, 1 ms, key (SNDTEST's and PCMVOL2's sequence) */
.macro HIT b
    OPW 0x10, (0x80 | \b)
    OPDLY 1
    OPW 0x10, \b
.endm
.macro HEAD
    OPEN_EXT
    OPSUB 0, 0
.endm
.macro TAIL
    OPAT 1400
    OPEN_EXT
    OPSUB 0, 0
    OPEND
.endm

_start:
    push    cs
    pop     ds
    push    cs
    pop     es
    cld
    mov     dx, offset msg_banner
    call    puts
    call    sec_setup
    call    sec_segments
    call    sec_restore
    mov     dx, offset msg_done
    call    puts
    mov     ax, 0x4C00
    int     0x21
    hlt

/* ==================================================================
 * SETUP: the card as found (reads), IRQ12 masked, every 0xA466 line at 0, every source silent.
 * ================================================================== */
sec_setup:
    mov     dx, offset msg_begin_setup
    call    puts
    cli
    xor     al, al
    call    sel
    mov     dx, 0x000A
    in      al, dx
    mov     [imr_save], al
    or      al, 0x10
    out     dx, al
    mov     al, 0xFF
    call    sel
    mov     dx, 0x018A
    in      al, dx
    mov     [id_ff], al
    sti
    mov     dx, P_ID
    in      al, dx
    mov     [pa_a460], al
    mov     dx, P_STAT
    in      al, dx
    mov     [pa_a466], al
    mov     dx, P_CTL
    in      al, dx
    mov     [pa_a468], al
    mov     dx, P_DAC
    in      al, dx
    mov     [pa_a46a], al
    /* 16-bit stereo with the as-found bit 7 and low nibble; a low nibble F is one NP2kai
     * refuses (pcm86io.c `(val & 0xf) == 0xf`), so it is cleared */
    and     al, 0x8F
    mov     ah, al
    and     ah, 0x0F
    cmp     ah, 0x0F
    jne     1f
    and     al, 0xF0
1:  or      al, 0x30
    mov     [pc_dac], al
    mov     dx, offset msg_setup_id
    call    puts
    mov     al, [id_ff]
    call    puthex8
    mov     dx, offset msg_pcm_a460
    call    puts
    mov     al, [pa_a460]
    call    puthex8
    mov     dx, offset msg_pcm_a466
    call    puts
    mov     al, [pa_a466]
    call    puthex8
    mov     dx, offset msg_pcm_a468
    call    puts
    mov     al, [pa_a468]
    call    puthex8
    mov     dx, offset msg_pcm_a46a
    call    puts
    mov     al, [pa_a46a]
    call    puthex8
    mov     dx, offset msg_pcm_fmt
    call    puts
    mov     al, [pc_dac]
    call    puthex8
    call    putnl
    call    artic_read
    mov     [art_ref], eax
    call    lines_zero
    call    all_off
    call    log_flush
    mov     dx, offset msg_end_setup
    call    puts
    ret

/* ==================================================================
 * SEGMENTS: seg_list, in order.
 * ================================================================== */
sec_segments:
    mov     dx, offset msg_begin_segments
    call    puts
    call    artic_read
    mov     [last_art], eax
    xor     eax, eax
    mov     [run_t], eax
    mov     byte ptr [seg_i], 0
sg_loop:
    movzx   si, byte ptr [seg_i]
    shl     si, 2
    add     si, offset seg_list
    cmp     si, offset seg_list_end
    jb      1f
    jmp     sg_done
1:  mov     ax, [si]
    mov     [sc_cur], ax
    mov     al, [si + 2]
    mov     [sc_id], al
    call    seg_arm
    call    seg_header
    mov     si, [sc_cur]
    call    run_script
    call    log_flush
    mov     si, offset art_ref
    mov     edi, T_SLOT
    call    wait_rel
    call    seg_end
    inc     byte ptr [seg_i]
    jmp     sg_loop
sg_done:
    mov     dx, offset msg_end_segments
    call    puts
    ret

/* seg_header: `SEG nn t=TTTTTTTT s=SS` */
seg_header:
    mov     dx, offset msg_seg
    call    puts
    mov     al, [seg_i]
    call    puthex8
    mov     dx, offset msg_seg_t
    call    puts
    mov     eax, [run_t]
    call    puthex32
    mov     dx, offset msg_seg_s
    call    puts
    mov     al, [sc_id]
    call    puthex8
    call    putnl
    ret

/* run_script: SI = the script; ops until OP_END. */
run_script:
    mov     [sc_ptr], si
    mov     al, [si]
    cmp     al, OP_END
    jne     1f
    ret
1:  cmp     al, OP_W
    jne     2f
    mov     al, [si + 1]
    call    sel
    mov     al, [si + 2]
    call    dat
    jmp     rs_next
2:  cmp     al, OP_X
    jne     3f
    mov     al, [si + 1]
    call    xsel
    mov     al, [si + 2]
    call    xdat
    jmp     rs_next
3:  cmp     al, OP_P
    jne     4f
    mov     dx, P_ID
    mov     al, [si + 1]
    call    pcm_out
    jmp     rs_next
4:  cmp     al, OP_AT
    jne     5f
    mov     edi, [si]
    shr     edi, 8
    mov     si, offset art_ref
    call    wait_rel
    jmp     rs_next
5:  cmp     al, OP_DLY
    jne     6f
    mov     edi, [si]
    shr     edi, 8
    call    wait_ticks
    jmp     rs_next
6:  cmp     al, OP_SUB
    je      7f
    ret
7:  mov     al, [si + 2]
    mov     [sub_arg], al
    mov     al, [si + 1]
    cmp     al, 0
    jne     8f
    call    all_off
    jmp     rs_next
8:  cmp     al, 1
    jne     9f
    mov     byte ptr [fm_bank], 0
    call    fm_prog
    jmp     rs_next
9:  cmp     al, 2
    jne     10f
    mov     byte ptr [fm_bank], 1
    call    fm_prog
    jmp     rs_next
10: call    pcm_mark
rs_next:
    mov     si, [sc_ptr]
    add     si, 4
    jmp     run_script

/* seg_now: EAX = ARTIC ticks since the segment start. */
seg_now:
    call    artic_read
    sub     eax, [art_ref]
    and     eax, 0x00FFFFFF
    ret

/* ==================================================================
 * the write log: entries in RAM while a segment runs, printed after it
 * ================================================================== */
/* log_add: BL = 'W' 'X' or 'P', CX = the register or port, AH = the data; stamps the time. */
log_add:
    push    eax
    push    di
    movzx   di, word ptr [log_n]
    cmp     di, LOG_MAX
    jb      1f
    inc     word ptr [log_lost]
    jmp     2f
1:  shl     di, 3
    add     di, offset log_buf
    mov     [di], bl
    mov     [di + 1], ah
    mov     [di + 2], cx
    call    seg_now
    mov     [di + 4], eax
    inc     word ptr [log_n]
2:  pop     di
    pop     eax
    ret

/* log_flush: every entry as one line, written to stdout in one INT 21h AH=40h call. */
log_flush:
    push    eax
    push    bx
    push    cx
    push    dx
    push    si
    push    di
    mov     di, offset txt_buf
    mov     si, offset log_buf
    mov     cx, [log_n]
lf_1:
    jcxz    lf_2
    mov     al, ' '
    stosb
    stosb
    mov     al, [si]
    stosb
    mov     al, ' '
    stosb
    cmp     byte ptr [si], 'P'
    jne     1f
    mov     al, [si + 3]
    call    bhex8
1:  mov     al, [si + 2]
    call    bhex8
    mov     al, ' '
    stosb
    mov     al, [si + 1]
    call    bhex8
    mov     al, ' '
    stosb
    mov     al, '@'
    stosb
    mov     al, [si + 6]
    call    bhex8
    mov     al, [si + 5]
    call    bhex8
    mov     al, [si + 4]
    call    bhex8
    mov     al, 0x0D
    stosb
    mov     al, 0x0A
    stosb
    add     si, 8
    dec     cx
    jmp     lf_1
lf_2:
    cmp     word ptr [log_lost], 0
    je      lf_3
    mov     si, offset msg_lost
3:  lodsb
    cmp     al, '$'
    je      4f
    stosb
    jmp     3b
4:  mov     ax, [log_lost]
    xchg    al, ah
    call    bhex8
    xchg    al, ah
    call    bhex8
    mov     al, 0x0D
    stosb
    mov     al, 0x0A
    stosb
lf_3:
    mov     cx, di
    sub     cx, offset txt_buf
    jcxz    lf_4
    mov     ah, 0x40
    mov     bx, 1
    mov     dx, offset txt_buf
    int     0x21
lf_4:
    mov     word ptr [log_n], 0
    mov     word ptr [log_lost], 0
    pop     di
    pop     si
    pop     dx
    pop     cx
    pop     bx
    pop     eax
    ret

/* bhex8: AL as two hex digits at ES:DI. */
bhex8:
    push    ax
    push    ax
    shr     al, 4
    call    bhexd
    pop     ax
    and     al, 0x0F
    call    bhexd
    pop     ax
    ret
bhexd:
    cmp     al, 10
    jb      1f
    add     al, 'A' - 10
    stosb
    ret
1:  add     al, '0'
    stosb
    ret

/* ==================================================================
 * the -86 PCM: the 2756 Hz marker (PCMVOL's SEG 00, tools/hwprobe/pcmvol/pcmvol.s pcm_tone)
 * ================================================================== */
/* pcm_out: DX = port, AL = value; the write, logged as `  P pppp dd`. */
pcm_out:
    push    ax
    push    bx
    push    cx
    out     dx, al
    mov     ah, al
    mov     bl, 'P'
    mov     cx, dx
    call    log_add
    pop     cx
    pop     bx
    pop     ax
    ret

/* lines_zero: 0xA466 <- 00, 20, ... E0: every line select at attenuation 0. */
lines_zero:
    mov     dx, P_STAT
    xor     al, al
lz_1:
    call    pcm_out
    add     al, 0x20
    jnz     lz_1
    ret

/* pcm_mark: the marker, then `  PCM frames=... empty=... drain=...`. */
pcm_mark:
    mov     byte ptr [pc_vol], 0xA0
    mov     byte ptr [pc_stride], 16
    mov     byte ptr [pc_shift], 0
    mov     byte ptr [pc_ch], 3
    mov     dword ptr [pc_wr], 0
    mov     dword ptr [pc_full], 0
    mov     dword ptr [pc_empty], 0
    mov     dword ptr [pc_drain], 0x00FFFFFF
    call    pcm_tone
    mov     dx, offset msg_pcm_led
    call    puts
    mov     eax, [pc_wr]
    call    puthex24
    mov     dx, offset msg_led_empty
    call    puts
    mov     eax, [pc_empty]
    call    puthex24
    mov     dx, offset msg_led_drain
    call    puts
    mov     eax, [pc_drain]
    call    puthex24
    call    putnl
    ret

/* pcm_tone: one PCM tone at [pc_vol], [pc_stride], [pc_shift], [pc_ch]. */
pcm_tone:
    mov     byte ptr [pc_ph], 0
    mov     byte ptr [pc_zero], 0
    mov     byte ptr [pc_on], 0
    mov     dword ptr [pc_bound], PC_BOUND
    mov     dx, P_CTL
    mov     al, PC_CTL_STOP
    call    pcm_out
    mov     al, PC_CTL_RST
    call    pcm_out
    mov     al, PC_CTL_STOP
    call    pcm_out
    mov     dx, P_DAC
    mov     al, [pc_dac]
    call    pcm_out
    mov     dx, P_STAT
    mov     al, [pc_vol]
    call    pcm_out
    mov     cx, PC_PRE
pt_pre:
    call    pcm_try
    jc      pt_pre_done
    loop    pt_pre
pt_pre_done:
    mov     dx, P_CTL
    mov     al, PC_CTL_PLAY
    call    pcm_out
    call    artic_read
    mov     [pc_t0], eax
    mov     byte ptr [pc_on], 1
    mov     edi, PC_FEED_END
pt_feed:
    call    pc_past
    jc      pt_feed_done
    call    artic_read
    sub     eax, [pc_t0]
    and     eax, 0x00FFFFFF
    imul    eax, eax, 147
    shr     eax, 10
    add     eax, PC_PRE
    cmp     eax, [pc_wr]
    jbe     pt_feed
    call    pcm_try
    jmp     pt_feed
pt_feed_done:
    mov     edi, T_1300MS
pt_tail:
    cmp     byte ptr [pc_ph], 0
    je      pt_zero
    call    pc_past
    jc      pt_drain
    call    pcm_try
    jmp     pt_tail
pt_zero:
    mov     byte ptr [pc_zero], 1
    mov     cx, PC_ZERO
pt_z1:
    call    pc_past
    jc      pt_drain
    call    pcm_try
    jc      pt_z1
    loop    pt_z1
pt_drain:
    mov     byte ptr [pc_zero], 0
pt_d1:
    call    pc_past
    jc      pt_stop
    mov     dx, P_STAT
    in      al, dx
    test    al, 0x40
    jz      pt_d1
    call    seg_now
    mov     [pc_drain], eax
pt_stop:
    mov     byte ptr [pc_on], 0
    mov     dx, P_CTL
    mov     al, PC_CTL_STOP
    call    pcm_out
    mov     al, PC_CTL_RST
    call    pcm_out
    mov     al, PC_CTL_STOP
    call    pcm_out
    ret

/* pc_past: CF = 1 once EDI ARTIC ticks have passed since the segment start, or once PC_BOUND
 * polls are used up. */
pc_past:
    push    eax
    cmp     dword ptr [pc_bound], 0
    je      pp_yes
    dec     dword ptr [pc_bound]
    jz      pp_yes
    call    artic_read
    sub     eax, [art_ref]
    and     eax, 0x00FFFFFF
    cmp     eax, edi
    jae     pp_yes
    pop     eax
    clc
    ret
pp_yes:
    pop     eax
    stc
    ret

/* pcm_try: read 0xA466; with bit 7 (full) set CF = 1 and nothing is written, otherwise one
 * frame is written and CF = 0. Bit 6 (empty) while playing counts an underrun. */
pcm_try:
    push    ax
    push    dx
    mov     dx, P_STAT
    in      al, dx
    cmp     byte ptr [pc_on], 0
    je      ptr_nf
    test    al, 0x40
    jz      ptr_nf
    inc     dword ptr [pc_empty]
ptr_nf:
    test    al, 0x80
    jz      ptr_w
    inc     dword ptr [pc_full]
    pop     dx
    pop     ax
    stc
    ret
ptr_w:
    call    pcm_frame
    pop     dx
    pop     ax
    clc
    ret

/* pcm_frame: one 16-bit stereo frame, high bytes first: sine_tab[pc_ph] >> pc_shift on each
 * channel whose pc_ch bit is set (bit 0 L, bit 1 R), 0 on the other; all zero while [pc_zero]
 * is set. pc_ph steps by pc_stride (mod 256). */
pcm_frame:
    push    ax
    push    bx
    push    cx
    push    dx
    mov     dx, P_DATA
    xor     ax, ax
    cmp     byte ptr [pc_zero], 0
    jne     pf_w
    movzx   bx, byte ptr [pc_ph]
    shl     bx, 1
    add     bx, offset sine_tab
    mov     ax, [bx]
    mov     cl, [pc_shift]
    sar     ax, cl
    mov     cl, [pc_stride]
    add     [pc_ph], cl
pf_w:
    mov     bx, ax
    xor     ax, ax
    test    byte ptr [pc_ch], 1
    jz      1f
    mov     ax, bx
1:  xchg    al, ah
    out     dx, al
    mov     al, ah
    out     dx, al
    xor     ax, ax
    test    byte ptr [pc_ch], 2
    jz      2f
    mov     ax, bx
2:  xchg    al, ah
    out     dx, al
    mov     al, ah
    out     dx, al
    inc     dword ptr [pc_wr]
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

/* ==================================================================
 * RESTORE
 * ================================================================== */
sec_restore:
    mov     dx, offset msg_begin_restore
    call    puts
    call    artic_read
    mov     [art_ref], eax
    mov     dx, P_ID
    mov     al, 0x01
    call    pcm_out
    call    all_off
    mov     al, 0x29
    call    sel
    xor     al, al
    call    dat
    mov     dx, P_CTL
    mov     al, PC_CTL_STOP
    call    pcm_out
    mov     al, PC_CTL_RST
    call    pcm_out
    mov     al, PC_CTL_STOP
    call    pcm_out
    mov     dx, P_DAC
    mov     al, [pa_a46a]
    call    pcm_out
    mov     dx, P_CTL
    mov     al, [pa_a468]
    call    pcm_out
    call    lines_zero
    mov     dx, P_ID
    mov     al, [pa_a460]
    and     al, 0x03
    call    pcm_out
    call    log_flush
    cli
    mov     dx, 0x000A
    mov     al, [imr_save]
    out     dx, al
    in      al, dx
    mov     [imr_now], al
    sti
    mov     dx, offset msg_restore_imr
    call    puts
    mov     al, [imr_save]
    call    puthex8
    mov     dl, ' '
    call    putc
    mov     al, [imr_now]
    call    puthex8
    mov     dx, offset msg_pcm_a460
    call    puts
    mov     dx, P_ID
    in      al, dx
    call    puthex8
    mov     dx, offset msg_pcm_a468
    call    puts
    mov     dx, P_CTL
    in      al, dx
    call    puthex8
    mov     dx, offset msg_pcm_a46a
    call    puts
    mov     dx, P_DAC
    in      al, dx
    call    puthex8
    call    putnl
    mov     dx, offset msg_end_restore
    call    puts
    ret

/* ==================================================================
 * the OPNA host-port helpers
 * ================================================================== */
/* opna_ready: wait for the chip's BUSY (0x188 bit 7) to clear, bounded. */
opna_ready:
    push    ax
    push    cx
    push    dx
    mov     cx, 0x2000
ordl:
    mov     dx, 0x0188
    in      al, dx
    test    al, 0x80
    jz      ordd
    loop    ordl
ordd:
    pop     dx
    pop     cx
    pop     ax
    ret

/* sel / xsel: AL = the base-bank (0x188) or extended-bank (0x18C) register select. */
sel:
    push    dx
    mov     dx, 0x0188
    jmp     sel_c
xsel:
    push    dx
    mov     dx, 0x018C
sel_c:
    mov     [cur_sel], al
    push    ax
    out     dx, al
    call    opna_ready
    call    io_delay
    pop     ax
    pop     dx
    ret

/* dat / xdat: AL = the selected register's data (0x18A / 0x18E), logged `W`/`X`. */
dat:
    push    bx
    push    dx
    mov     bl, 'W'
    mov     dx, 0x018A
    jmp     dat_c
xdat:
    push    bx
    push    dx
    mov     bl, 'X'
    mov     dx, 0x018E
dat_c:
    push    ax
    push    cx
    out     dx, al
    mov     ah, al
    movzx   cx, byte ptr [cur_sel]
    call    log_add
    call    opna_ready
    call    io_delay
    pop     cx
    pop     ax
    pop     dx
    pop     bx
    ret

/* io_delay: reads of the I/O-wait port (probe2.s's helper). */
io_delay:
    push    ax
    push    cx
    push    dx
    mov     dx, 0x005F
    mov     cx, 8
idl:
    in      al, dx
    loop    idl
    pop     dx
    pop     cx
    pop     ax
    ret

/* fput: AL = FM register, BL = value, in the bank [fm_bank] names (0 base, 1 extended). */
fput:
    push    ax
    cmp     byte ptr [fm_bank], 0
    jne     1f
    call    sel
    mov     al, bl
    call    dat
    pop     ax
    ret
1:  call    xsel
    mov     al, bl
    call    xdat
    pop     ax
    ret

/* fquad: AL = base register, BL = value; base, base+4, base+8, base+12 (the four operators). */
fquad:
    push    ax
    call    fput
    add     al, 4
    call    fput
    add     al, 4
    call    fput
    add     al, 4
    call    fput
    pop     ax
    ret

/* fm_prog: SNDTEST SEG 2D's FM channel (440.104 Hz, TL 0: slot 1 audible, DT1 0, MULTI 1, AR 31,
 * DR 0, SR 0, SL 0, RR 15, SSG-EG off, FB 0, ALG 7, LFO off, timers off) on channel 1 of the
 * bank [fm_bank] (channel 1 or channel 4), its 0xB4 = [sub_arg], keyed off first. */
fm_prog:
    mov     al, 0x22
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x27
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x28
    call    sel
    mov     al, [fm_bank]
    shl     al, 2
    call    dat
    mov     al, 0x30
    mov     bl, 0x01
    call    fquad
    mov     al, 0x40
    mov     bl, 0x00
    call    fput
    mov     al, 0x44
    mov     bl, 0x7F
    call    fput
    mov     al, 0x48
    call    fput
    mov     al, 0x4C
    call    fput
    mov     al, 0x50
    mov     bl, 0x1F
    call    fquad
    mov     al, 0x60
    xor     bl, bl
    call    fquad
    mov     al, 0x70
    call    fquad
    mov     al, 0x80
    mov     bl, 0x0F
    call    fquad
    mov     al, 0x90
    xor     bl, bl
    call    fquad
    mov     al, 0xB0
    mov     bl, 0x07
    call    fput
    mov     al, 0xB4
    mov     bl, [sub_arg]
    call    fput
    /* F-NUM 520, block 5: low, high, low again */
    mov     al, 0xA0
    mov     bl, 0x08
    call    fput
    mov     al, 0xA4
    mov     bl, 0x2A
    call    fput
    mov     al, 0xA0
    mov     bl, 0x08
    call    fput
    ret

/* all_off: FM channels 1 and 4 keyed off, the SSG mixer off and its volumes 0, every drum
 * dumped, both timers stopped with both flags clear. */
all_off:
    mov     al, 0x28
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x28
    call    sel
    mov     al, 0x04
    call    dat
    mov     al, 0x07
    call    sel
    mov     al, 0xBF
    call    dat
    mov     al, 0x08
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x09
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x0A
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x10
    call    sel
    mov     al, 0xFF
    call    dat
    mov     al, 0x27
    call    sel
    xor     al, al
    call    dat
    ret

/* ==================================================================
 * time: ARTIC (307200 Hz) and the BIOS tick cross-check
 * ================================================================== */
/* artic_read: EAX = the 24-bit counter at 005C (bits 15:0) / 005F (bits 23:16): high byte, low
 * word, high byte again; if the high byte moved, a small low word belongs to the new one. */
artic_read:
    push    ebx
    push    ecx
    push    dx
    mov     dx, 0x005F
    in      al, dx
    movzx   ebx, al
    mov     dx, 0x005C
    in      ax, dx
    movzx   ecx, ax
    mov     dx, 0x005F
    in      al, dx
    movzx   eax, al
    cmp     eax, ebx
    je      ar_same
    cmp     ecx, 0x8000
    jb      ar_same
    mov     eax, ebx
ar_same:
    shl     eax, 16
    or      eax, ecx
    pop     dx
    pop     ecx
    pop     ebx
    ret

/* bios_tick: AX = the word at 0040:006C (the IBM-PC tick count; constant on a PC-98). */
bios_tick:
    push    es
    push    bx
    mov     bx, 0x0040
    mov     es, bx
    mov     ax, es:[0x006C]
    pop     bx
    pop     es
    ret

/* wait_ticks: EDI = how many ARTIC ticks to wait from now. */
wait_ticks:
    call    artic_read
    mov     [gap_ref], eax
    mov     si, offset gap_ref
    call    wait_rel
    ret

/* wait_rel: wait until the 24-bit stamp at DS:SI has been passed by EDI ticks; bounded
 * (WAIT_OUTER * 65536 polls), so a counter that does not move costs time, not a hang. */
wait_rel:
    push    eax
    push    cx
    push    dx
    mov     word ptr [aw_outer], WAIT_OUTER
wr_outer:
    mov     cx, 0
wr_inner:
    call    artic_read
    sub     eax, [si]
    and     eax, 0x00FFFFFF
    cmp     eax, edi
    jae     wr_done
    loop    wr_inner
    dec     word ptr [aw_outer]
    jnz     wr_outer
wr_done:
    pop     dx
    pop     cx
    pop     eax
    ret

/* seg_arm: start a segment's clock; run_t accumulates the ARTIC ticks since the first segment. */
seg_arm:
    push    eax
    call    artic_read
    mov     [art_ref], eax
    sub     eax, [last_art]
    and     eax, 0x00FFFFFF
    add     [run_t], eax
    mov     eax, [art_ref]
    mov     [last_art], eax
    call    bios_tick
    mov     [bio_ref], ax
    pop     eax
    ret

/* seg_end: `  ENDSEG art=XXXXXX bio=XXXX`. */
seg_end:
    call    artic_read
    sub     eax, [art_ref]
    and     eax, 0x00FFFFFF
    mov     [d_art], eax
    call    bios_tick
    sub     ax, [bio_ref]
    mov     [d_bio], ax
    mov     dx, offset msg_endseg
    call    puts
    mov     eax, [d_art]
    call    puthex24
    mov     dx, offset msg_endseg_bio
    call    puts
    mov     ax, [d_bio]
    call    puthex16
    call    putnl
    ret

/* ==================================================================
 * output helpers
 * ================================================================== */
putc:                               /* DL = character */
    push    ax
    push    bx
    push    cx
    push    dx
    mov     ah, 0x02
    int     0x21
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

puts:                               /* DX = '$'-terminated string */
    push    ax
    push    dx
    mov     ah, 0x09
    int     0x21
    pop     dx
    pop     ax
    ret

putnl:
    push    dx
    mov     dl, 0x0D
    call    putc
    mov     dl, 0x0A
    call    putc
    pop     dx
    ret

puthex8:                            /* AL */
    push    ax
    push    cx
    mov     cl, al
    shr     al, 4
    call    puthexdig
    mov     al, cl
    and     al, 0x0F
    call    puthexdig
    pop     cx
    pop     ax
    ret

puthex16:                           /* AX */
    push    ax
    xchg    al, ah
    call    puthex8
    xchg    al, ah
    call    puthex8
    pop     ax
    ret

puthex24:                           /* EAX (bits 23:0) */
    push    eax
    shr     eax, 16
    call    puthex8
    pop     eax
    push    eax
    shr     eax, 8
    call    puthex8
    pop     eax
    call    puthex8
    ret

puthex32:                           /* EAX */
    push    eax
    shr     eax, 16
    call    puthex16
    pop     eax
    call    puthex16
    ret

puthexdig:                          /* AL = 0..15 -> one ASCII hex digit */
    push    ax
    push    dx
    and     al, 0x0F
    cmp     al, 10
    jb      phd_lo
    add     al, 'A' - 10
    jmp     phd_out
phd_lo:
    add     al, '0'
phd_out:
    mov     dl, al
    call    putc
    pop     dx
    pop     ax
    ret

/* ==================================================================
 * data
 * ================================================================== */
cur_sel:    .byte 0
art_ref:    .long 0
gap_ref:    .long 0
last_art:   .long 0
run_t:      .long 0
bio_ref:    .word 0
d_art:      .long 0
d_bio:      .word 0
aw_outer:   .word 0
id_ff:      .byte 0
imr_save:   .byte 0
imr_now:    .byte 0
seg_i:      .byte 0
sc_cur:     .word 0
sc_ptr:     .word 0
sc_id:      .byte 0
sub_arg:    .byte 0
fm_bank:    .byte 0
log_n:      .word 0
log_lost:   .word 0
pa_a460:    .byte 0
pa_a466:    .byte 0
pa_a468:    .byte 0
pa_a46a:    .byte 0
pc_dac:     .byte 0
pc_vol:     .byte 0
pc_stride:  .byte 0
pc_shift:   .byte 0
pc_ch:      .byte 0
pc_ph:      .byte 0
pc_zero:    .byte 0
pc_on:      .byte 0
pc_t0:      .long 0
pc_wr:      .long 0
pc_full:    .long 0
pc_empty:   .long 0
pc_drain:   .long 0
pc_bound:   .long 0

msg_banner:          .ascii "RHYEN v1: the -86 extension enable (0xA460 bit 0) and the YM2608 rhythm,\r\n"
                     .ascii "0xB4 and 0x29. Run from plain DOS with the line-out recorder rolling:\r\n"
                     .ascii "RHYEN > RHYEN.TXT. 47 segments of 1.6 s, about 1 min 20 s.\r\n"
                     .ascii "W base-bank write, X extended-bank write, P port write; @ = ARTIC ticks\r\n"
                     .ascii "(307200 Hz) from the segment start; s = the script (seg_list).\r\n$"
msg_begin_setup:     .ascii "BEGIN:SETUP\r\n$"
msg_setup_id:        .ascii "SETUP chip-id(sel FF)=$"
msg_pcm_a460:        .ascii " a460=$"
msg_pcm_a466:        .ascii " a466=$"
msg_pcm_a468:        .ascii " a468=$"
msg_pcm_a46a:        .ascii " a46a=$"
msg_pcm_fmt:         .ascii " fmt=$"
msg_end_setup:       .ascii "END:SETUP\r\n$"
msg_begin_segments:  .ascii "BEGIN:SEGMENTS\r\n$"
msg_end_segments:    .ascii "END:SEGMENTS\r\n$"
msg_seg:             .ascii "SEG $"
msg_seg_t:           .ascii " t=$"
msg_seg_s:           .ascii " s=$"
msg_pcm_led:         .ascii "  PCM frames=$"
msg_led_empty:       .ascii " empty=$"
msg_led_drain:       .ascii " drain=$"
msg_lost:            .ascii "  LOGLOST $"
msg_endseg:          .ascii "  ENDSEG art=$"
msg_endseg_bio:      .ascii " bio=$"
msg_begin_restore:   .ascii "BEGIN:RESTORE\r\n$"
msg_restore_imr:     .ascii "RESTORE imr(saved,now)=$"
msg_end_restore:     .ascii "END:RESTORE\r\n$"
msg_done:            .ascii "RHYEN DONE\r\n$"

/* ==================================================================
 * the scripts (times in ms from the slot start)
 * ================================================================== */
scripts:
scr_mark:       /* the 2756 Hz PCM marker, full scale, both channels */
    OPSUB 3, 0
    OPEND
scr_floor:      /* nothing: the noise floor */
    OPAT 1400
    OPEND
scr_fmref:      /* FM channel 1, pan L+R, 1.0 s */
    HEAD
    OPSUB 1, 0xC0
    OPAT 100
    OPW 0x28, 0xF0
    OPAT 1100
    OPW 0x28, 0x00
    TAIL
scr_sd_both:    /* SD reference: TL 3F, pan L+R, IL 1F, three hits */
    HEAD
    OPW 0x11, 0x3F
    OPW 0x19, 0xDF
    OPAT 200
    HIT 0x02
    OPAT 550
    HIT 0x02
    OPAT 900
    HIT 0x02
    TAIL
scr_sd_l:       /* SD reference, L only */
    HEAD
    OPW 0x11, 0x3F
    OPW 0x19, 0x9F
    OPAT 200
    HIT 0x02
    OPAT 550
    HIT 0x02
    OPAT 900
    HIT 0x02
    TAIL
scr_sd_r:       /* SD reference, R only */
    HEAD
    OPW 0x11, 0x3F
    OPW 0x19, 0x5F
    OPAT 200
    HIT 0x02
    OPAT 550
    HIT 0x02
    OPAT 900
    HIT 0x02
    TAIL
scr_sd_tl1f:    /* SD reference at TL 1F (32 steps of 0.75 dB below 3F), L+R */
    HEAD
    OPW 0x11, 0x1F
    OPW 0x19, 0xDF
    OPAT 200
    HIT 0x02
    OPAT 550
    HIT 0x02
    OPAT 900
    HIT 0x02
    TAIL
scr_b_pan:      /* SD pan L written open, R written closed, hits after reopening */
    HEAD
    OPW 0x11, 0x3F
    OPW 0x19, 0x9F
    OPAT 50
    CLOSE_EXT
    OPAT 80
    OPW 0x19, 0x5F
    OPAT 120
    OPEN_EXT
    OPAT 200
    HIT 0x02
    OPAT 550
    HIT 0x02
    OPAT 900
    HIT 0x02
    TAIL
scr_b_tl:       /* TL 3F written open, 1F written closed, L+R, hits after reopening */
    HEAD
    OPW 0x11, 0x3F
    OPW 0x19, 0xDF
    OPAT 50
    CLOSE_EXT
    OPAT 80
    OPW 0x11, 0x1F
    OPAT 120
    OPEN_EXT
    OPAT 200
    HIT 0x02
    OPAT 550
    HIT 0x02
    OPAT 900
    HIT 0x02
    TAIL
scr_c_cycle:    /* TL 1F, SD pan L, a close/open cycle, hits without rewriting */
    HEAD
    OPW 0x11, 0x1F
    OPW 0x19, 0x9F
    OPAT 50
    CLOSE_EXT
    OPAT 120
    OPEN_EXT
    OPAT 200
    HIT 0x02
    OPAT 550
    HIT 0x02
    OPAT 900
    HIT 0x02
    TAIL
scr_top_ref:    /* TOP reference: TL 3F, pan L+R, IL 1F, one hit at 100 ms */
    HEAD
    OPW 0x11, 0x3F
    OPW 0x1A, 0xDF
    OPAT 100
    HIT 0x04
    TAIL
scr_c_key:      /* TOP keyed while closed, the extension opened 100 ms later, a hit at 750 ms */
    HEAD
    OPW 0x11, 0x3F
    OPW 0x1A, 0xDF
    OPAT 50
    CLOSE_EXT
    OPAT 100
    HIT 0x04
    OPAT 200
    OPEN_EXT
    OPAT 750
    HIT 0x04
    TAIL
scr_d_close:    /* TOP keyed open, closed 60 ms into it, opened 200 ms later, a hit at 900 ms */
    HEAD
    OPW 0x11, 0x3F
    OPW 0x1A, 0xDF
    OPAT 100
    HIT 0x04
    OPAT 160
    CLOSE_EXT
    OPAT 360
    OPEN_EXT
    OPAT 900
    HIT 0x04
    TAIL
scr_e_l:        /* FM channel 1, pan L */
    HEAD
    OPSUB 1, 0x80
    OPAT 100
    OPW 0x28, 0xF0
    OPAT 1100
    OPW 0x28, 0x00
    TAIL
scr_e_r:        /* FM channel 1, pan R */
    HEAD
    OPSUB 1, 0x40
    OPAT 100
    OPW 0x28, 0xF0
    OPAT 1100
    OPW 0x28, 0x00
    TAIL
scr_e_closed:   /* FM channel 1, pan L written open, played closed */
    HEAD
    OPSUB 1, 0x80
    OPAT 50
    CLOSE_EXT
    OPAT 100
    OPW 0x28, 0xF0
    OPAT 1100
    OPW 0x28, 0x00
    TAIL
scr_e_store:    /* pan L written open, R written closed, played after reopening */
    HEAD
    OPSUB 1, 0x80
    OPAT 50
    CLOSE_EXT
    OPAT 70
    OPW 0xB4, 0x40
    OPAT 90
    OPEN_EXT
    OPAT 100
    OPW 0x28, 0xF0
    OPAT 1100
    OPW 0x28, 0x00
    TAIL
scr_e_cw:       /* pan L written open, R written closed, played closed */
    HEAD
    OPSUB 1, 0x80
    OPAT 50
    CLOSE_EXT
    OPAT 70
    OPW 0xB4, 0x40
    OPAT 100
    OPW 0x28, 0xF0
    OPAT 1100
    OPW 0x28, 0x00
    TAIL
scr_f_on:       /* FM channel 4 with 0x29 <- 80 */
    HEAD
    OPW 0x29, 0x80
    OPSUB 2, 0xC0
    OPAT 100
    OPW 0x28, 0xF4
    OPAT 1100
    OPW 0x28, 0x04
    TAIL
scr_f_off:      /* FM channel 4 with 0x29 <- 00 */
    HEAD
    OPW 0x29, 0x00
    OPSUB 2, 0xC0
    OPAT 100
    OPW 0x28, 0xF4
    OPAT 1100
    OPW 0x28, 0x04
    TAIL
scr_f_store:    /* 0x29 <- 00 open, 80 closed, channel 4 played after reopening */
    HEAD
    OPW 0x29, 0x00
    OPSUB 2, 0xC0
    OPAT 50
    CLOSE_EXT
    OPAT 70
    OPW 0x29, 0x80
    OPAT 90
    OPEN_EXT
    OPAT 100
    OPW 0x28, 0xF4
    OPAT 1100
    OPW 0x28, 0x04
    TAIL
scripts_end:

/* the run: the script and its number per segment */
.macro PASS
    .word scr_fmref
    .byte 2, 0
    .word scr_sd_both
    .byte 3, 0
    .word scr_sd_l
    .byte 4, 0
    .word scr_sd_r
    .byte 5, 0
    .word scr_sd_tl1f
    .byte 6, 0
    .word scr_b_pan
    .byte 7, 0
    .word scr_b_tl
    .byte 8, 0
    .word scr_c_cycle
    .byte 9, 0
    .word scr_sd_both
    .byte 3, 0
    .word scr_top_ref
    .byte 10, 0
    .word scr_c_key
    .byte 11, 0
    .word scr_d_close
    .byte 12, 0
    .word scr_top_ref
    .byte 10, 0
    .word scr_e_l
    .byte 13, 0
    .word scr_e_r
    .byte 14, 0
    .word scr_e_closed
    .byte 15, 0
    .word scr_e_store
    .byte 16, 0
    .word scr_e_cw
    .byte 17, 0
    .word scr_f_on
    .byte 18, 0
    .word scr_f_off
    .byte 19, 0
    .word scr_f_store
    .byte 20, 0
    .word scr_floor
    .byte 1, 0
.endm
seg_list:
    .word scr_mark
    .byte 0, 0
    .word scr_floor
    .byte 1, 0
    PASS
    PASS
    .word scr_fmref
    .byte 2, 0
seg_list_end:

/* round(32767 * sin(2 pi k / 256)), k = 0..255 */
sine_tab:
    .word   0x0000, 0x0324, 0x0648, 0x096a, 0x0c8c, 0x0fab, 0x12c8, 0x15e2
    .word   0x18f9, 0x1c0b, 0x1f1a, 0x2223, 0x2528, 0x2826, 0x2b1f, 0x2e11
    .word   0x30fb, 0x33df, 0x36ba, 0x398c, 0x3c56, 0x3f17, 0x41ce, 0x447a
    .word   0x471c, 0x49b4, 0x4c3f, 0x4ebf, 0x5133, 0x539b, 0x55f5, 0x5842
    .word   0x5a82, 0x5cb3, 0x5ed7, 0x60eb, 0x62f1, 0x64e8, 0x66cf, 0x68a6
    .word   0x6a6d, 0x6c23, 0x6dc9, 0x6f5e, 0x70e2, 0x7254, 0x73b5, 0x7504
    .word   0x7641, 0x776b, 0x7884, 0x7989, 0x7a7c, 0x7b5c, 0x7c29, 0x7ce3
    .word   0x7d89, 0x7e1d, 0x7e9c, 0x7f09, 0x7f61, 0x7fa6, 0x7fd8, 0x7ff5
    .word   0x7fff, 0x7ff5, 0x7fd8, 0x7fa6, 0x7f61, 0x7f09, 0x7e9c, 0x7e1d
    .word   0x7d89, 0x7ce3, 0x7c29, 0x7b5c, 0x7a7c, 0x7989, 0x7884, 0x776b
    .word   0x7641, 0x7504, 0x73b5, 0x7254, 0x70e2, 0x6f5e, 0x6dc9, 0x6c23
    .word   0x6a6d, 0x68a6, 0x66cf, 0x64e8, 0x62f1, 0x60eb, 0x5ed7, 0x5cb3
    .word   0x5a82, 0x5842, 0x55f5, 0x539b, 0x5133, 0x4ebf, 0x4c3f, 0x49b4
    .word   0x471c, 0x447a, 0x41ce, 0x3f17, 0x3c56, 0x398c, 0x36ba, 0x33df
    .word   0x30fb, 0x2e11, 0x2b1f, 0x2826, 0x2528, 0x2223, 0x1f1a, 0x1c0b
    .word   0x18f9, 0x15e2, 0x12c8, 0x0fab, 0x0c8c, 0x096a, 0x0648, 0x0324
    .word   0x0000, 0xfcdc, 0xf9b8, 0xf696, 0xf374, 0xf055, 0xed38, 0xea1e
    .word   0xe707, 0xe3f5, 0xe0e6, 0xdddd, 0xdad8, 0xd7da, 0xd4e1, 0xd1ef
    .word   0xcf05, 0xcc21, 0xc946, 0xc674, 0xc3aa, 0xc0e9, 0xbe32, 0xbb86
    .word   0xb8e4, 0xb64c, 0xb3c1, 0xb141, 0xaecd, 0xac65, 0xaa0b, 0xa7be
    .word   0xa57e, 0xa34d, 0xa129, 0x9f15, 0x9d0f, 0x9b18, 0x9931, 0x975a
    .word   0x9593, 0x93dd, 0x9237, 0x90a2, 0x8f1e, 0x8dac, 0x8c4b, 0x8afc
    .word   0x89bf, 0x8895, 0x877c, 0x8677, 0x8584, 0x84a4, 0x83d7, 0x831d
    .word   0x8277, 0x81e3, 0x8164, 0x80f7, 0x809f, 0x805a, 0x8028, 0x800b
    .word   0x8001, 0x800b, 0x8028, 0x805a, 0x809f, 0x80f7, 0x8164, 0x81e3
    .word   0x8277, 0x831d, 0x83d7, 0x84a4, 0x8584, 0x8677, 0x877c, 0x8895
    .word   0x89bf, 0x8afc, 0x8c4b, 0x8dac, 0x8f1e, 0x90a2, 0x9237, 0x93dd
    .word   0x9593, 0x975a, 0x9931, 0x9b18, 0x9d0f, 0x9f15, 0xa129, 0xa34d
    .word   0xa57e, 0xa7be, 0xaa0b, 0xac65, 0xaecd, 0xb141, 0xb3c1, 0xb64c
    .word   0xb8e4, 0xbb86, 0xbe32, 0xc0e9, 0xc3aa, 0xc674, 0xc946, 0xcc21
    .word   0xcf05, 0xd1ef, 0xd4e1, 0xd7da, 0xdad8, 0xdddd, 0xe0e6, 0xe3f5
    .word   0xe707, 0xea1e, 0xed38, 0xf055, 0xf374, 0xf696, 0xf9b8, 0xfcdc

/* the write log (8 bytes an entry: type, data, register/port, time) and its text */
log_buf:
    .skip   LOG_MAX * 8
txt_buf:
    .skip   LOG_MAX * 21 + 32
