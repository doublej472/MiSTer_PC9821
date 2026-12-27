/* flippro.s - the 0xA4 display-page flip latch-timing probe for the PC-9821.
 *
 * WHAT QUESTION THIS ANSWERS. The core latches the graphics GDC's display page (port
 * 0xA4) at the frame boundary: v_page <= display_page at frame_end (vline 439), so the
 * value a 0xA4 write puts in shows up at vline 0 of the NEXT frame (see pc9821_gdc2). A mid-active
 * 0xA4 write is therefore held until the frame boundary, and in the core that hold is what
 * makes the guest's double-buffer flip window (0xA6 access page -> 0xA4 display page ->
 * frame boundary) cover visible raster lines under load. The owner's open question is
 * whether the real uPD7220 holds it the same way, or applies it at a different point (at
 * the start of the active display, or immediately at the write). This probe measures that
 * on the real machine, and the same program measures the core, so the two can be diffed.
 *
 * THE MECHANISM IT EXPLOITS. Page 0 is filled one solid colour and page 1 a different one,
 * so "which page is on the scanout, and at which raster line did it change" is directly
 * visible. Then, once per frame, the probe:
 *
 *   1. waits for the graphics GDC's VSYNC status pulse (0xA0 bit 5 rising edge), and
 *   2. writes 0xA4 = 0 there, and
 *   3. waits a trial's offset (measured on the ARTIC counter, 0x5C, 307200 Hz), then
 *   4. writes 0xA4 = 1.
 *
 * The two writes are re-issued every frame at the SAME points, so the result is a STABLE
 * picture that says which of the candidate latch models the chip implements:
 *
 *   - FLIP APPLIED IMMEDIATELY AT THE WRITE (a tear): the raster above the offset-D write
 *     is page 0 (white) and below it page 1 (dark blue), because the display page changes
 *     under the beam. A trial whose write lands in the active region shows a persistent
 *     white/blue split, and the split line's screen row IS the write's raster line; as the
 *     sweep's offset grows the split glides down the screen and vanishes once the write is
 *     back in the blank. This is the one signature the core's model cannot produce.
 *
 *   - FLIP LATCHED AT/NEAR THE FRAME BOUNDARY (the core's model, and the datasheet's "the
 *     SAD is read at the start of the display scanning process"): the last 0xA4 write before
 *     the frame boundary is what the next frame shows, so the screen is UNIFORM at every
 *     offset and NEVER tears. For offsets before the boundary the last write is the =1 one
 *     and the screen is blue; for offsets after the boundary the boundary has already
 *     sampled the vsync-edge =0 write and the screen is white. The crossover between blue
 *     and white marks the latch point in frame time.
 *
 * The crossover is the measurement that separates "latched at the frame boundary" from
 * "latched at the start of the active display" (they differ by about one raster line, near
 * the boundary; the blank is only ~33 lines wide) and from any genuinely deferred/hold
 * behaviour (a crossover far from the boundary, or a lag). The split/no-split answer is the
 * decisive one and is visible on the first heavy trial.
 *
 * GEOMETRY. The raster is fixed at 848x440, 640x400 active, 56.42 Hz on both machines, so
 * the ARTIC-derived frame period is ~5445 ticks and one raster line is ~12.4 ticks. The
 * VSYNC status pulse is 12 lines starting at vline 407, the vertical back porch is vline
 * 419-439 and frame_end is the last dot of vline 439, so the frame boundary is about 396
 * ARTIC ticks after the VSYNC rising edge and the active region begins about 12 ticks later
 * (vline 0, ~408 ticks). `V=` in each row is that estimate, `V = (407 + offset*440/period)
 * mod 440`, printed so the operator and the analyst can tell a blank-region trial from an
 * active-region one.
 *
 * OUTPUT. Redirect stdout; the report is a file, the measurement is on the graphics screen:
 *
 *   FLIPPRO > FLIP.TXT
 *
 * One line per trial: `T<n> OFF=<artic ticks since the vsync edge> V=<estimated vline>
 * ST=<0xA0 byte read right after the write>`. `ST<hex>` bit5 is the VSYNC pulse and bit6 the
 * blanking flag, so a row's own status byte corroborates the region. Also prints the measured
 * `PERIOD=<ticks>`. The run is ~25 seconds of steady trial patterns; watch the screen.
 *
 * WHAT TO RECORD. On each trial the operator answers one thing: split or not, and if split,
 * at roughly which screen row. The report's offset column, the split row, and the `ST` byte
 * together are the whole result.
 *
 * SAFETY. Only INT 18h (CRT BIOS), INT 21h (DOS AH=02/4C) and port I/O. The disk is never
 * touched. The graphics display is enabled for the run and switched off at the end (INT 18h
 * AH=41h + AH=0Ch), the GRCG/EGC are left off and 0xA4/0xA6 at 0. It does scribble both
 * GVRAM pages, by design.
 *
 * BUILD: ./build_flippro.sh  (as/ld/objcopy, a .COM linked at 0x100, like build_bench.sh)
 */
    .code16
    .intel_syntax noprefix

    .section .text
    .global _start

/* Frames to hold each trial's offset. ~36 frames = ~0.64 s, long enough to read the split
   (if any) and to register the blue->white crossover, short enough that 35 trials finish in
   about 22 seconds. */
    .equ HOLD_FRAMES, 36

_start:
    mov     si, offset msg_banner
    call    puts

    call    gfx_setup

    /* ---- measure the frame period in ARTIC ticks (307200 Hz) ---- */
    call    wait_vsync_edge
    mov     [t0], ax
    call    wait_vsync_edge
    mov     [t1], ax
    mov     ax, [t1]
    sub     ax, [t0]
    mov     [period], ax
    mov     si, offset msg_period
    call    puts
    mov     ax, [period]
    call    putdec16
    mov     si, offset msg_crlf
    call    puts

    mov     si, offset msg_begin
    call    puts

    xor     di, di                  /* DI walks off_table (puts/putdec leave DI alone) */
    mov     word ptr [trial], 0
trial_loop:
    mov     ax, [di + offset off_table]
    cmp     ax, 0xFFFF
    je      trial_done
    mov     [off], ax

    mov     cx, HOLD_FRAMES
hold_loop:
    call    wait_vsync_edge         /* -> AX = ARTIC at the VSYNC rising edge */
    mov     [base], ax

    mov     dx, 0x00A4              /* 0xA4 = 0 at the frame's start */
    xor     al, al
    out     dx, al

    push    cx
    mov     bx, [off]               /* wait the trial's offset, then flip to page 1 */
    call    delay_ticks
    pop     cx

    mov     dx, 0x00A4
    mov     al, 1
    out     dx, al

    mov     dx, 0x00A0              /* 0xA0 read right after the write: bit5 VSYNC, bit6 blank */
    in      al, dx
    mov     [status], al

    loop    hold_loop

    /* `T<n> OFF=<ticks> V=<vline> ST=<hex>` */
    mov     si, offset msg_t
    call    puts
    mov     ax, [trial]
    call    putdec16
    mov     si, offset msg_off
    call    puts
    mov     ax, [off]
    call    putdec16
    mov     si, offset msg_v
    call    puts
    mov     ax, [off]               /* V = (407 + off*440/period) mod 440 */
    mov     bx, 440
    mul     bx                      /* DX:AX = off * 440 (DX = 0 for every offset here) */
    mov     cx, [period]
    div     cx                      /* AX = raster lines since the vsync edge */
    add     ax, 407                 /* vline = 407 + lines, wrapped at 440 */
    cmp     ax, 440
    jb      v_ok
    sub     ax, 440
v_ok:
    call    putdec16
    mov     si, offset msg_st
    call    puts
    mov     al, [status]
    call    puthex8
    mov     si, offset msg_crlf
    call    puts

    inc     word ptr [trial]
    add     di, 2
    jmp     trial_loop

trial_done:
    mov     si, offset msg_end
    call    puts

    call    gfx_teardown
    mov     ax, 0x4C00
    int     0x21

/* ==================================================================== */
/* graphics setup / teardown                                            */
/* ==================================================================== */

/* gfx_setup: enter 640x400 16-colour, fill page 0 solid colour 15 (white) and page 1 solid
   colour 0 (dark blue), then show the graphics layer. Follows ReC98 graph_show_16color_400line
   (graph.cpp): INT 18h AH=42h CH=0xC0, FF2 num 0 on (0x6A=0x01, analog 16-colour), then
   INT 18h AH=40h. The EGC/GRCG are forced off first so the fills are plain CPU stores. */
gfx_setup:
    push    ax
    push    dx
    mov     ax, 0x4100              /* graphics display off while the mode is set up */
    int     0x18
    mov     ah, 0x42                /* 640x400 colour, first page */
    mov     ch, 0xC0
    int     0x18
    call    egc_off
    mov     dx, 0x006A              /* FF2 num 0 on: analog 16-colour mode */
    mov     al, 1
    out     dx, al
    call    pal_init
    /* page 0 = colour 15 (all four planes set), page 1 = colour 0 (no planes set) */
    mov     dx, 0x00A6
    xor     al, al
    out     dx, al
    mov     ax, 0xFFFF
    call    fill_planes
    mov     dx, 0x00A6
    mov     al, 1
    out     dx, al
    xor     ax, ax
    call    fill_planes
    mov     dx, 0x00A4              /* display page 0 */
    xor     al, al
    out     dx, al
    mov     ax, 0x4000              /* graphics display on */
    int     0x18
    pop     dx
    pop     ax
    ret

/* gfx_teardown: graphics off, text screen shown, GRCG/EGC off, 0xA4/0xA6 at 0. */
gfx_teardown:
    push    ax
    push    dx
    mov     dx, 0x00A4
    xor     al, al
    out     dx, al
    mov     dx, 0x00A6
    xor     al, al
    out     dx, al
    call    egc_off
    mov     ax, 0x4100              /* graphics display off */
    int     0x18
    mov     ax, 0x0C00              /* show text screen */
    int     0x18
    pop     dx
    pop     ax
    ret

/* egc_off: master.lib EGC_OFF / the gfxbenc2 helper - GRCG off, FF2 num 2 off, FF2 num 3 off. */
egc_off:
    push    ax
    push    dx
    mov     dx, 0x007C
    xor     al, al
    out     dx, al
    mov     dx, 0x006A
    mov     al, 0x07                /* FF2 num 3 on (register-write enable) */
    out     dx, al
    mov     al, 0x04                /* FF2 num 2 off (leave EGC mode) */
    out     dx, al
    mov     al, 0x06                /* FF2 num 3 off */
    out     dx, al
    pop     dx
    pop     ax
    ret

/* pal_init: entry 0 = dark blue, entry 15 = white. Analog 16-colour: 0xA8 index, 0xAA G,
   0xAC R, 0xAE B (ReC98 z_palette_show_single). */
pal_init:
    push    ax
    push    dx
    mov     dx, 0x00A8
    xor     al, al
    out     dx, al                  /* entry 0 */
    mov     dx, 0x00AA
    xor     al, al
    out     dx, al                  /* G = 0 */
    mov     dx, 0x00AC
    xor     al, al
    out     dx, al                  /* R = 0 */
    mov     dx, 0x00AE
    mov     al, 0x0F
    out     dx, al                  /* B = 15 -> dark blue */
    mov     dx, 0x00A8
    mov     al, 15
    out     dx, al                  /* entry 15 */
    mov     dx, 0x00AA
    mov     al, 0x0F
    out     dx, al
    mov     dx, 0x00AC
    mov     al, 0x0F
    out     dx, al
    mov     dx, 0x00AE
    mov     al, 0x0F
    out     dx, al                  /* R=G=B=15 -> white */
    pop     dx
    pop     ax
    ret

/* fill_planes: AX = fill word. Fills all four 32 KiB plane windows of the CURRENT access
   page (0xA6) with it: B at 0xA8000, R at 0xB0000, G at 0xB8000, I at 0xE0000. */
fill_planes:
    push    ax
    push    bx
    push    cx
    push    di
    push    es
    mov     bx, offset plane_segs
    mov     cx, 4
fp_plane:
    mov     es, [bx]
    xor     di, di
    push    cx
    mov     cx, 0x4000              /* 16384 words = 32 KiB, one plane page */
    cld
    rep     stosw                   /* AX is not read back by rep stosw; it stays the fill word */
    pop     cx
    add     bx, 2
    loop    fp_plane
    pop     es
    pop     di
    pop     cx
    pop     bx
    pop     ax
    ret

/* ==================================================================== */
/* frame timing                                                         */
/* ==================================================================== */

/* wait_vsync_edge: poll the graphics GDC status (0xA0) for the VSYNC pulse and return the
   ARTIC counter at its rising edge. master.lib's vsync_wait does the same two-phase poll. */
wait_vsync_edge:
    push    dx
    mov     dx, 0x00A0
wve_low:
    in      al, dx
    test    al, 0x20
    jnz     wve_low                 /* wait for the pulse to end ... */
wve_high:
    in      al, dx
    test    al, 0x20
    jz      wve_high                /* ... then for the next one to begin */
    pop     dx
    /* fall through: return the ARTIC counter read at the edge */

/* artic16: AX = the low 16 bits of the ARTIC counter (0x5C is cnt[7:0], 0x5D cnt[15:8],
   so `in ax, 0x5C` is one word = cnt[15:0]). 16 bits is enough for one frame: 307200 Hz /
   56.42 Hz = 5445 ticks, so it cannot wrap inside a frame's delay window. */
artic16:
    push    dx
    mov     dx, 0x005C
    in      ax, dx
    pop     dx
    ret

/* delay_ticks: spin until (artic16 - [base]) >= BX. [base] is the ARTIC value captured at
   the trial frame's VSYNC edge. The subtraction is modulo 2^16 and BX < 5500, so the wrap
   is harmless. */
delay_ticks:
    push    ax
    push    dx
    mov     dx, 0x005C
dt_spin:
    in      ax, dx
    sub     ax, [base]
    cmp     ax, bx
    jb      dt_spin
    pop     dx
    pop     ax
    ret

/* ==================================================================== */
/* output                                                              */
/* ==================================================================== */
putc:                               /* DL */
    push    ax
    mov     ah, 0x02
    int     0x21
    pop     ax
    ret

puts:                               /* DS:SI, NUL terminated */
    push    ax
    push    si
ps_loop:
    mov     al, [si]
    test    al, al
    jz      ps_done
    mov     dl, al
    call    putc
    inc     si
    jmp     ps_loop
ps_done:
    pop     si
    pop     ax
    ret

/* puthex8: print AL as two upper-case hex digits. BL holds the byte across the first
   hexdig call (hexdig and putc touch AX and DX, not BX). */
puthex8:
    push    ax
    push    bx
    mov     bl, al
    shr     al, 4
    call    hexdig
    mov     al, bl
    and     al, 0x0F
    call    hexdig
    pop     bx
    pop     ax
    ret
hexdig:                             /* AL = 0..15 */
    push    ax
    cmp     al, 10
    jb      hd_num
    add     al, 'A' - 10 - '0'      /* -> 'A'..'F' below, after the '0' add */
hd_num:
    add     al, '0'
    mov     dl, al
    call    putc
    pop     ax
    ret

/* putdec16: print AX as unsigned decimal (zero-extended; putdec32 suppresses leading zeros). */
putdec16:
    movzx   eax, ax
    /* fall through */

/* putdec32: print EAX as unsigned decimal. */
putdec32:
    push    eax
    push    ebx
    push    ecx
    push    edx
    mov     ebx, 10
    xor     ecx, ecx
pd_div:
    xor     edx, edx
    div     ebx
    push    edx
    inc     ecx
    test    eax, eax
    jnz     pd_div
pd_out:
    pop     edx
    add     dl, '0'
    mov     al, dl
    mov     dl, al
    call    putc
    dec     ecx
    jnz     pd_out
    pop     edx
    pop     ecx
    pop     ebx
    pop     eax
    ret

/* ==================================================================== */
/* data                                                                */
/* ==================================================================== */
    .balign 4
plane_segs: .word 0xA800, 0xB000, 0xB800, 0xE000

/* Trial offsets, ARTIC ticks since the VSYNC rising edge, 0xFFFF-terminated. The vsync
   pulse is ~12 lines and the frame boundary ~396 ticks in, the active region ~408..~5358,
   the front porch ~5358..5445; so the run sweeps the blank, crosses the boundary finely,
   then walks the whole active region. As the offset moves the same trial picture is
   re-issued every frame, so the screen is steady for the ~0.6 s of each entry. */
off_table:
    .word 0, 60, 120, 180, 240, 300, 360, 420, 480, 540, 600, 660, 720, 780, 840, 900
    .word 1000, 1250, 1500, 1750, 2000, 2250, 2500, 2750, 3000, 3250, 3500, 3750
    .word 4000, 4250, 4500, 4750, 5000, 5250, 5400
    .word 0xFFFF

t0:         .word 0
t1:         .word 0
period:     .word 0
off:        .word 0
base:       .word 0
status:     .byte 0
trial:      .word 0

msg_banner:
    .asciz "FLIPPRO: 0xA4 display-page flip latch-timing probe (PC-9821)\r\npage 0 = WHITE, page 1 = DARK BLUE. Watch the graphics screen; stdout is the report.\r\nEach frame: 0xA4=0 at the VSYNC edge, then 0xA4=1 at the trial's offset.\r\nSPLIT (white above / blue below) = the flip applied AT the write (a tear).\r\nUNIFORM screen that switches blue->white once = the flip is latched at the frame boundary.\r\nOFF = ARTIC ticks (307200 Hz) since the VSYNC edge; V = estimated vline; ST = 0xA0 byte.\r\n"
msg_period:
    .asciz "PERIOD="
msg_begin:
    .asciz "BEGIN:FLIPPRO\r\n"
msg_t:
    .asciz "T"
msg_off:
    .asciz " OFF="
msg_v:
    .asciz " V="
msg_st:
    .asciz " ST="
msg_crlf:
    .asciz "\r\n"
msg_end:
    .asciz "END:FLIPPRO\r\n"
