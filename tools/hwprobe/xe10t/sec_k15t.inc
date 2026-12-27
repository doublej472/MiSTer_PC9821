/* sec_k15t.inc - XE15O.COM's attended sections (kit 15 \ATT): each state is announced on the screen,
 * held until a key, and logged as `X <SEC> <state> key=<HH>` (the owner's answer: Y, N, or any
 * other key for unsure; ESC ends the section). /GSCR's states are for the photographs only (SHOW). Keys come from INT 18h AH=00h. Photographs of each
 * state go with the TXT.
 *
 * /KAC (closed item mode-ff1-ank-kac, "Xe10 test (attended)"): text VRAM rows 18-23 (saved, put
 *   back) hold ANK 0x20-0xFF (the simple-graphics codes 0x80-0x9F and 0xE0-0xFF included), kanji
 *   (JIS 3441 3B7A 2422 2522) and the JIS row 0x29 codes 2921-2925 (white, attribute E1). States:
 *   PLAIN; F06 (0x68 <- 06), then 07; F0B (0x68 <- 0B), then 0A. Kanji kept under 0B is MAME's
 *   reading (pc9801.cpp:319); pairs of ANK cells NP2kai's (io/gdc.c:447, vram/maketext.c:259).
 *
 * /GSCR (closed item gdc-scroll-partitions, the Xe10 test): kit 14's graphics frame
 *   (sec_k14g.inc kg_enter / kg_exit: GVRAM saved and put back, the BIOS's mode set again). Plane B
 *   line L holds L mod 7 + 1, plane R a bar at x = L mod 64. Then CSRFORM 4B 00 and SCROLL 70 with
 *   start words 0 4000 8000 12000 (each length word (lines << 4) | (im << 14), im = 0000:054D
 *   bit 2), START 0D. S1: four lengths of 50; S2: four of 100; S3: partitions 1 and 2 only (50
 *   each, 8 parameter bytes); S4: all lengths 0. NP2kai vram/makegrph.c:368-385 walks 1-2-3-4 and
 *   repeats; MAME upd7220.cpp:1876-1883 stops at area 3.
 *
 * /GBLANK (todo/video/upd7220-dropped-commands.md (b): the display after RESET): the same
 *   frame and fill, then for c = 00 and 09: RESET c with the BIOS's eight SYNC bytes (24 or 31 kHz
 *   by 0x09A8 bit 0, NP2kai's defsyncs), the state held (R<c>: is the graphics display blank?),
 *   then START 0D (S<c>: is it back?). kg_exit sets the GDC up again through the guarded BIOS.
 *
 * /MOUSEK (todo/capture-pending/mouse-counter-read.md, "Xe10 test (attended)"): IRQ13 masked
 *   (slave IMR bit 5), the 8255 at 0x7FD9-0x7FDF, port C 0x7FDD (bit 7 HC, bits 6-5 the nibble,
 *   bit 4 INT off). Each state is announced, then a 3 s countdown on the screen, then MOVE NOW (or
 *   HANDS OFF) for the whole window. IDLE (no touch): latch, X and Y 20 times 100 ms apart. NOLATCH
 *   (a slow move right): one latch, then HC clear, the four nibbles 64 times 50 ms apart. SAT (fast
 *   flicks): a latch 500 ms apart, 8 times. SATR and SATL (one long fast stroke right, then left):
 *   a latch, the live X byte every 1 ms for 1.5 s summed as signed byte steps, then a latch; the sum
 *   against the latched X shows a clamp or a wrap. GUARD (in motion): one latch, then X 8 times.
 *   A moving state whose rows saw no count (mv=0) is announced and run again, up to 3 tries (try=).
 *   0x7FDD put back as found, the slave IMR as found. NP2kai io/mouseif.c latches on HC rising;
 *   MAME pc9801.cpp ppi_mouse_portc_w.
 */
tc_kac:     .asciz "W: 68 (06 07 0B 0A); text VRAM rows 18-23 (saved, put back)"
tc_gscr:    .asciz "0xA2/0xA0 (CSRFORM SCROLL START) GVRAM(saved, restored) INT18h AH=42/40/41"
tc_gblank:  .asciz "0xA2/0xA0 (RESET 00 09, SYNC, START) GVRAM(saved, restored) INT18h AH=42/40/41"
tc_mousek:  .asciz "W: 7FDD (port C; as found after), 0A (IMR_S bit 5; as found after); R: 7FD9"
nm_kac:     .asciz "KAC"
nm_gscr:    .asciz "GSCR"
nm_gblank:  .asciz "GBLANK"
nm_mousek:  .asciz "MOUSEK"

/* k12_ask: SI = the prompt (console), DI = the state tag -> waits for a key, logs it. CF = ESC. */
k12_ask:
    pusha
    call    con_s
    xor     ah, ah
    int     0x18                        /* keyboard BIOS: wait for a key (attended) */
    mov     byte ptr [k12_k], al
    call    mk_rearm
    mov     si, di
    call    mk_x
    PS      " key="
    mov     al, byte ptr [k12_k]
    call    out_x2
    call    out_nl
    call    out_flush
    popa
    cmp     byte ptr [k12_k], 0x1B
    je      1f
    clc
    ret
1:  stc
    ret

    .macro ASK tag, text
    .pushsection .text, 1
901: .asciz "\tag"
902: .ascii "\r\n\text"
     .asciz " [Y/N, other=unsure, ESC=stop] "
    .popsection
    mov     di, offset 901b
    mov     si, offset 902b
    call    k12_ask
    .endm

    /* SHOW: a state for the photograph only; the key is logged but is not an answer */
    .macro SHOW tag, text
    .pushsection .text, 1
901: .asciz "\tag"
902: .ascii "\r\n\text"
     .asciz " Photograph the whole screen, then any key (ESC=stop). "
    .popsection
    mov     di, offset 901b
    mov     si, offset 902b
    call    k12_ask
    .endm

/* ================================================================ /KAC */
k12_kan:    .word 0x4114, 0x4194, 0x7A1B, 0x7A9B, 0x2204, 0x2284, 0x2205, 0x2285
            .word 0x2109, 0x2209, 0x2309, 0x2409, 0x2509
    .equ K12_NK, 13

/* k12_tx: ES = A000 -> rows 18-23 written (codes and E1 attributes) */
k12_tx:
    pusha
    cld
    mov     di, 18 * 160
    mov     cx, 6 * 80
    mov     ax, 0x0020
    rep     stosw
    mov     di, 18 * 160
    mov     ax, 0x0020
1:  stosw
    inc     al
    cmp     al, 0x80
    jne     1b
    mov     di, 20 * 160
2:  stosw
    inc     al
    jnz     2b
    mov     di, 22 * 160
    mov     si, offset k12_kan
    mov     cx, K12_NK
    rep     movsw
    mov     di, 0x2000 + 18 * 160
    mov     cx, 6 * 80
    mov     ax, 0x00E1
    rep     stosw
    popa
    ret

/* k12_tsave: AL = 0 save rows 18-23 (codes and attributes) to k12_buf, 1 put them back */
k12_tsave:
    pusha
    push    ds
    push    es
    cld
    mov     bx, 0
    mov     cx, 6 * 80
    test    al, al
    jnz     2f
1:  push    ds
    pop     es
    mov     dx, 0xA000
    mov     ds, dx
    mov     si, 18 * 160
    add     si, bx
    mov     di, offset k12_buf
    add     di, bx
    rep     movsw
    jmp     3f
2:  mov     dx, 0xA000
    mov     es, dx
    mov     si, offset k12_buf
    mov     di, 18 * 160
    rep     movsw
3:  pop     es
    pop     ds
    popa
    pusha
    push    ds
    push    es
    cld
    mov     cx, 6 * 80
    test    al, al
    jnz     5f
    push    ds
    pop     es
    mov     dx, 0xA000
    mov     ds, dx
    mov     si, 0x2000 + 18 * 160
    mov     di, offset k12_buf + 960
    rep     movsw
    jmp     6f
5:  mov     dx, 0xA000
    mov     es, dx
    mov     si, offset k12_buf + 960
    mov     di, 0x2000 + 18 * 160
    rep     movsw
6:  pop     es
    pop     ds
    popa
    ret

sec_kac:
    mov     si, offset nm_kac
    mov     eax, WD_20S
    mov     bx, offset k12_kexit
    call    sec_begin
    mov     byte ptr [k12_w], 0
    mov     si, offset nm_kac
    mov     ax, 0x0068
    call    row_mark
    xor     al, al
    call    k12_tsave
    mov     byte ptr [k12_w], 1
    push    es
    mov     ax, 0xA000
    mov     es, ax
    call    k12_tx
    pop     es
    ASK     PLAIN, "KAC 1/3 as found. Photo. Y = rows 18-23 show ANK, graphics codes and kanji clearly"
    jc      k12_kexit
    mov     al, 0x06
    out     0x68, al
    ASK     F06, "KAC 2/3 (68<-06). Photo. Y = the font changed, N = the text looks as in 1/3"
    mov     al, 0x07
    out     0x68, al
    jc      k12_kexit
    mov     al, 0x0B
    out     0x68, al
    ASK     F0B, "KAC 3/3 (68<-0B). Photo. Y = the kanji look as in 1/3, N = they changed"
    mov     al, 0x0A
    out     0x68, al
k12_kexit:
    call    sec_disarm
    cmp     byte ptr [k12_w], 0
    je      1f
    mov     al, 0x07
    out     0x68, al
    mov     al, 0x0A
    out     0x68, al
    mov     al, 1
    call    k12_tsave
    mov     si, offset n_k12_68
    mov     eax, 0x0A
    call    rs_default
1:  call    sec_end
    ret
n_k12_68:   .asciz "P68_FF1_3_5"

/* ================================================================ /GSCR, /GBLANK */
/* k12_fill: plane B line L = L mod 7 + 1, plane R a bar at x = L mod 64 (400 lines) */
k12_fill:
    pusha
    push    es
    cld
    xor     bx, bx                      /* L */
1:  mov     ax, bx
    xor     dx, dx
    mov     cx, 7
    div     cx
    inc     dl
    mov     al, dl
    mov     cx, 0xA800
    mov     es, cx
    mov     di, bx
    imul    di, di, 80
    mov     cx, 80
    push    di
    rep     stosb
    pop     di
    mov     cx, 0xB000
    mov     es, cx
    mov     cx, 40
    xor     ax, ax
    push    di
    rep     stosw
    pop     di
    mov     ax, bx
    and     ax, 63
    mov     cx, ax
    shr     ax, 3
    add     di, ax
    and     cl, 7
    mov     al, 0x80
    shr     al, cl
    mov     byte ptr es:[di], al
    inc     bx
    cmp     bx, 400
    jb      1b
    pop     es
    popa
    ret

/* k12_scroll: SI = 4 line counts (words), CX = partitions (2 or 4): CSRFORM, SCROLL, START */
k12_scroll:
    pusha
    push    es
    xor     ax, ax
    mov     es, ax
    xor     bx, bx
    test    byte ptr es:[0x054D], 0x04
    jz      1f
    mov     bx, 0x4000
1:  pop     es
    mov     dx, 0xA0
    mov     word ptr [vc_gto], 0
    call    vc_gidle
    mov     al, 0x4B
    call    vc_gcmd
    xor     al, al
    call    vc_gpar
    mov     al, 0x70
    call    vc_gcmd
    xor     di, di                      /* start word */
2:  mov     ax, di
    call    vc_gpar
    mov     al, ah
    call    vc_gpar
    lodsw
    shl     ax, 4
    or      ax, bx
    call    vc_gpar
    mov     al, ah
    call    vc_gpar
    add     di, 4000
    loop    2b
    mov     al, 0x0D
    call    vc_gcmd
    call    vc_gidle
    popa
    ret

k12_l50:    .word 50, 50, 50, 50
k12_l100:   .word 100, 100, 100, 100
k12_l0:     .word 0, 0, 0, 0

sec_gscr:
    mov     si, offset nm_gscr
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    kg_enter
    jc      kg_exit
    call    k12_fill
    SHOW    S0, "GSCR 1/5: the BIOS scroll."
    jc      kg_exit
    mov     si, offset k12_l50
    mov     cx, 4
    call    k12_scroll
    SHOW    S1, "GSCR 2/5: 4 x 50 lines."
    jc      kg_exit
    mov     si, offset k12_l100
    mov     cx, 4
    call    k12_scroll
    SHOW    S2, "GSCR 3/5: 4 x 100 lines."
    jc      kg_exit
    mov     si, offset k12_l50
    mov     cx, 2
    call    k12_scroll
    SHOW    S3, "GSCR 4/5: 2 x 50 lines."
    jc      kg_exit
    mov     si, offset k12_l0
    mov     cx, 4
    call    k12_scroll
    SHOW    S4, "GSCR 5/5: lengths 0."
    jmp     kg_exit

/* k12_reset: AL = the RESET command (00 or 09): RESET, the eight SYNC bytes (no START) */
k12_reset:
    pusha
    mov     dx, 0xA0
    mov     word ptr [vc_gto], 0
    call    vc_gidle
    call    vc_gcmd
    mov     si, offset k15_sy24
    mov     dx, 0x09A8
    in      al, dx
    test    al, 0x01
    jz      1f
    mov     si, offset k15_sy31
1:  mov     dx, 0xA0
    mov     cx, 8
2:  lodsb
    call    vc_gpar
    loop    2b
    popa
    ret

k12_start:
    push    dx
    mov     dx, 0xA0
    mov     al, 0x0D
    call    vc_gcmd
    pop     dx
    ret

sec_gblank:
    mov     si, offset nm_gblank
    mov     eax, WD_20S
    mov     bx, offset kg_exit
    call    sec_begin
    call    kg_enter
    jc      kg_exit
    call    k12_fill
    ASK     S0, "GBLANK 1/5. Photo. Y = blue stripes and red diagonals on screen"
    jc      kg_exit
    xor     al, al
    call    k12_reset
    ASK     R00, "GBLANK 2/5 RESET 00. Photo. Y = no stripes (text only), N = stripes shown"
    pushf
    call    k12_start
    popf
    jc      kg_exit
    ASK     S00, "GBLANK 3/5 START. Photo. Y = stripes as in 1/5, N = none or different"
    jc      kg_exit
    mov     al, 0x09
    call    k12_reset
    ASK     R09, "GBLANK 4/5 RESET 09. Photo. Y = no stripes (text only), N = stripes shown"
    pushf
    call    k12_start
    popf
    jc      kg_exit
    ASK     S09, "GBLANK 5/5 START. Photo. Y = stripes as in 1/5, N = none or different"
    jmp     kg_exit

/* ================================================================ /MOUSEK */
/* k12_nib: AL = port C value (HC, nibble, INT off) -> AL = 0x7FD9 low nibble */
k12_nib:
    push    dx
    mov     dx, 0x7FDD
    out     dx, al
    out     0x5F, al
    out     0x5F, al
    mov     dx, 0x7FD9
    in      al, dx
    and     al, 0x0F
    pop     dx
    ret

/* k12_xy: AH = HC (0x80 or 0) -> k12_v[di..di+3] = XL XH YL YH */
k12_xy:
    push    ax
    push    cx
    xor     cx, cx
1:  mov     al, cl
    shl     al, 5
    or      al, ah
    or      al, 0x10
    call    k12_nib
    mov     byte ptr [k12_v + di], al
    inc     di
    inc     cx
    cmp     cx, 4
    jb      1b
    mov     al, 0x10                    /* HC low, INT off */
    mov     dx, 0x7FDD
    out     dx, al
    pop     cx
    pop     ax
    ret

/* k12_mrow: SI = tag, CX = samples, EAX = ticks between, [k12_hc] = HC -> an X line of nibbles */
k12_mrow:
    pushad
    mov     dword ptr [k12_dt], eax
    mov     word ptr [k12_n], cx
    xor     di, di
1:  cli
    mov     ah, byte ptr [k12_hc]
    call    k12_xy
    sti
    push    cx
    mov     eax, dword ptr [k12_dt]
    call    mk_wait
    pop     cx
    loop    1b
    call    k12_moved
    call    mk_x
    call    k12_tryf
    PS      " hc="
    mov     al, byte ptr [k12_hc]
    call    out_x2
    PS      " v="
    xor     bx, bx
2:  mov     al, byte ptr [k12_v + bx]
    call    out_nib
    inc     bx
    test    bx, 3
    jnz     3f
    mov     al, ','
    call    out_c
3:  cmp     bx, di
    jb      2b
    call    out_nl
    call    out_flush
    popad
    ret

/* k12_moved: DI = bytes in k12_v -> [k12_mv] = 1 when a count was seen: with HC set any nonzero
 * nibble (each sample is a latch), with HC clear any nibble unlike the first sample's */
k12_moved:
    push    ax
    push    bx
    mov     byte ptr [k12_mv], 0
    xor     bx, bx
1:  cmp     bx, di
    jae     4f
    mov     al, byte ptr [k12_v + bx]
    cmp     byte ptr [k12_hc], 0
    je      2f
    test    al, al
    jmp     3f
2:  push    bx
    and     bx, 3
    cmp     al, byte ptr [k12_v + bx]
    pop     bx
3:  jne     5f
    inc     bx
    jmp     1b
5:  mov     byte ptr [k12_mv], 1
4:  pop     bx
    pop     ax
    ret

/* k12_tryf: " try=N mv=M" */
k12_tryf:
    push    ax
    PS      " try="
    mov     al, byte ptr [k12_try]
    call    out_nib
    PS      " mv="
    mov     al, byte ptr [k12_mv]
    call    out_nib
    pop     ax
    ret

/* k12_cd: SI = the instruction, DI = the "now" line -> the instruction, a 3 s countdown, the "now"
 * line, all on the console; the watchdog budget restarts */
k12_cd:
    pushad
    call    con_s
    mov     cx, 3
1:  mov     al, cl
    add     al, '0'
    mov     byte ptr [k12_cds], al
    mov     si, offset k12_cds
    call    con_s
    push    cx
    mov     eax, T_1S
    call    mk_wait
    pop     cx
    loop    1b
    mov     si, di
    call    con_s
    call    mk_rearm
    popad
    ret

/* k12_again: CF = 1 (run the state again) when [k12_mv] = 0 and fewer than 3 tries were made */
k12_again:
    cmp     byte ptr [k12_mv], 0
    jne     1f
    cmp     byte ptr [k12_try], 3
    jae     1f
    push    si
    mov     si, offset k12_nomv
    call    con_s
    pop     si
    stc
    ret
1:  push    si
    mov     si, offset k12_done
    call    con_s
    pop     si
    clc
    ret

/* k12_lx: AL = the live X byte (HC clear: XL then XH) */
k12_lx:
    push    cx
    mov     al, 0x10
    call    k12_nib
    mov     cl, al
    mov     al, 0x30
    call    k12_nib
    shl     al, 4
    or      al, cl
    pop     cx
    ret

/* k12_stroke: SI = tag -> a latch, 1500 live X bytes 1 ms apart summed as signed byte steps, a
 * latch: `X MOUSEK <tag> try= mv= sum=HHHH v=XLXHYLYH` (mv = |sum| >= 16) */
k12_stroke:
    pushad
    xor     di, di
    mov     ah, 0x80
    call    k12_xy                      /* the latch: the count from 0 */
    call    k12_lx
    mov     byte ptr [k12_prev], al
    mov     word ptr [k12_sum], 0
    mov     cx, 1500
1:  push    cx
    mov     eax, T_1MS
    call    mk_wait
    call    k12_lx
    mov     ah, al
    sub     al, byte ptr [k12_prev]
    mov     byte ptr [k12_prev], ah
    cbw
    add     word ptr [k12_sum], ax
    pop     cx
    loop    1b
    xor     di, di
    mov     ah, 0x80
    call    k12_xy                      /* the latch: v = XL XH YL YH */
    mov     ax, word ptr [k12_sum]
    test    ax, ax
    jns     2f
    neg     ax
2:  cmp     ax, 16
    setae   byte ptr [k12_mv]
    call    mk_x
    call    k12_tryf
    PS      " sum="
    mov     ax, word ptr [k12_sum]
    call    out_x4
    PS      " v="
    xor     bx, bx
3:  mov     al, byte ptr [k12_v + bx]
    call    out_nib
    inc     bx
    cmp     bx, 4
    jb      3b
    call    out_nl
    call    out_flush
    popad
    ret

k12_tidle:  .asciz "IDLE"
k12_tnl:    .asciz "NOLATCH"
k12_tsat:   .asciz "SAT"
k12_tsatr:  .asciz "SATR"
k12_tsatl:  .asciz "SATL"
k12_tgrd:   .asciz "GUARD"
k12_nomv:   .asciz "\r\nNo mouse movement was seen. This state runs again.\r\n"
k12_done:   .asciz "\r\nDone. Stop moving.\r\n"
k12_noff:   .asciz "HANDS OFF (2 s)"
k12_nmov:   .asciz "MOVE NOW"
k12_pidle:  .asciz "\r\nTake your hand off the mouse. Measuring starts in "
k12_pnl:    .asciz "\r\nMove the mouse SLOWLY to the RIGHT for 3 s, from the word MOVE. Starts in "
k12_psat:   .asciz "\r\nFlick the mouse FAST, back and forth, for 4 s, from the word MOVE. Starts in "
k12_psatr:  .asciz "\r\nOne long FAST stroke to the RIGHT, within 1.5 s of the word MOVE. Starts in "
k12_psatl:  .asciz "\r\nOne long FAST stroke to the LEFT, within 1.5 s of the word MOVE. Starts in "
k12_pgrd:   .asciz "\r\nKeep the mouse moving for 2 s, from the word MOVE. Starts in "

/* KGO: k12_ask with a start prompt, not a question (the logged key only starts the state) */
    .macro KGO tag, text
    .pushsection .text, 1
901: .asciz "\tag"
902: .ascii "\r\n\text"
     .asciz " [any key: start, ESC: stop] "
    .popsection
    mov     di, offset 901b
    mov     si, offset 902b
    call    k12_ask
    .endm

sec_mousek:
    mov     si, offset nm_mousek
    mov     eax, WD_20S
    mov     bx, offset k12_mexit
    call    sec_begin
    mov     byte ptr [k12_w], 0
    mov     si, offset nm_mousek
    mov     ax, 0x7FDD
    call    row_mark
    mov     dx, 0x7FDD
    in      al, dx
    mov     byte ptr [k12_pc], al
    cli
    mov     al, byte ptr [imr_s_save]
    or      al, 0x20
    out     0x0A, al
    sti
    mov     byte ptr [k12_w], 1
    KGO     IDLE_GO, "MOUSEK 1/6 IDLE: the mouse must stay still."
    jc      k12_mexit
    mov     byte ptr [k12_try], 1
    mov     si, offset k12_pidle
    mov     di, offset k12_noff
    call    k12_cd
    mov     byte ptr [k12_hc], 0x80
    mov     si, offset k12_tidle
    mov     cx, 20
    mov     eax, 100 * T_1MS
    call    k12_mrow
    mov     si, offset k12_done
    call    con_s

    KGO     NL_GO, "MOUSEK 2/6 NOLATCH: a slow move right."
    jc      k12_mexit
    mov     byte ptr [k12_try], 0
1:  inc     byte ptr [k12_try]
    mov     si, offset k12_pnl
    mov     di, offset k12_nmov
    call    k12_cd
    xor     di, di
    mov     ah, 0x80
    call    k12_xy                      /* one latch: the live count from 0 */
    mov     byte ptr [k12_hc], 0
    mov     si, offset k12_tnl
    mov     cx, 64
    mov     eax, 50 * T_1MS
    call    k12_mrow
    call    k12_again
    jc      1b

    KGO     SAT_GO, "MOUSEK 3/6 SAT: fast flicks."
    jc      k12_mexit
    mov     byte ptr [k12_try], 0
1:  inc     byte ptr [k12_try]
    mov     si, offset k12_psat
    mov     di, offset k12_nmov
    call    k12_cd
    mov     byte ptr [k12_hc], 0x80
    mov     si, offset k12_tsat
    mov     cx, 8
    mov     eax, T_500MS
    call    k12_mrow
    call    k12_again
    jc      1b

    KGO     SATR_GO, "MOUSEK 4/6 SATR: one long fast stroke right."
    jc      k12_mexit
    mov     byte ptr [k12_try], 0
1:  inc     byte ptr [k12_try]
    mov     si, offset k12_psatr
    mov     di, offset k12_nmov
    call    k12_cd
    mov     si, offset k12_tsatr
    call    k12_stroke
    call    k12_again
    jc      1b

    KGO     SATL_GO, "MOUSEK 5/6 SATL: one long fast stroke left."
    jc      k12_mexit
    mov     byte ptr [k12_try], 0
1:  inc     byte ptr [k12_try]
    mov     si, offset k12_psatl
    mov     di, offset k12_nmov
    call    k12_cd
    mov     si, offset k12_tsatl
    call    k12_stroke
    call    k12_again
    jc      1b

    KGO     GRD_GO, "MOUSEK 6/6 GUARD: keep moving."
    jc      k12_mexit
    mov     byte ptr [k12_try], 0
1:  inc     byte ptr [k12_try]
    mov     si, offset k12_pgrd
    mov     di, offset k12_nmov
    call    k12_cd
    mov     eax, T_1S
    call    mk_wait
    cli
    xor     di, di
    mov     ah, 0x80
    call    k12_xy                      /* one latch */
    mov     cx, 8
2:  mov     al, 0x10                    /* X low nibble, HC low */
    call    k12_nib
    mov     byte ptr [k12_v + di], al
    inc     di
    loop    2b
    sti
    mov     eax, T_1S
    call    mk_wait
    mov     di, 4                       /* moved: the latched X or Y nonzero */
    mov     byte ptr [k12_hc], 0x80
    call    k12_moved
    mov     di, 12
    mov     si, offset k12_tgrd
    call    mk_x
    call    k12_tryf
    PS      " v="
    xor     bx, bx
3:  mov     al, byte ptr [k12_v + bx]
    call    out_nib
    inc     bx
    cmp     bx, di
    jb      3b
    call    out_nl
    call    out_flush
    call    k12_again
    jc      1b
k12_mexit:
    call    sec_disarm
    cmp     byte ptr [k12_w], 0
    je      9f
    cli
    mov     dx, 0x7FDD
    mov     al, byte ptr [k12_pc]
    out     dx, al
    mov     al, byte ptr [imr_s_save]
    out     0x0A, al
    sti
    mov     dx, 0x7FDD
    mov     al, byte ptr [k12_pc]
    mov     si, offset n_k12_pc
    call    rs_port8
    mov     dx, 0x0A
    mov     al, byte ptr [imr_s_save]
    mov     si, offset mk_imrs
    call    rs_port8
9:  call    sec_end
    ret
n_k12_pc:   .asciz "P7FDD_PORTC"

    VARS
    .p2align 2
k12_dt:     .long 0
k12_n:      .word 0
k12_k:      .byte 0
k12_w:      .byte 0
k12_hc:     .byte 0
k12_pc:     .byte 0
k12_try:    .byte 0
k12_mv:     .byte 0
k12_prev:   .byte 0
k12_cds:    .byte '3', ' ', 0
    .p2align 1
k12_sum:    .word 0
k12_v:      .space 260
k12_buf:    .space 1920
    ENDVARS
