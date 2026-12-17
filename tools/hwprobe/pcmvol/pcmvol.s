/* pcmvol.s - the PC-9801-86 PCM volume register 0xA466, measured from the line out.
 *
 * One recording settles the 0xA466 attenuation law step by step (docs/probes/PCMVOL-steps-XE10.txt):
 * a 689.0625 Hz 86-PCM sine at every attenuation 0-15 the register accepts with
 * bits 7:5 = 101, each step three times (ascending, descending, a fixed shuffled
 * order) with an A0 reference every few steps to catch drift; the left and right
 * channels alone (the muted side measures crosstalk); the PCM word at -12 and
 * -24 dB at A0 and A8 (the DAC's linearity apart from the volume stage); 172 and
 * 2756 Hz at A0/A4/A8/AC (is the attenuation flat with frequency); bit 4 set
 * (B0, B8); the other seven line selects (bits 7:5 != 101) written at attenuation
 * F while the FM and the PCM both play, each put back to attenuation 0 after;
 * the SEG 2D FM reference (440.104 Hz, TL 0) at the start and the end; and two
 * stretches of zero PCM frames for the noise floor.
 *
 * THE REGISTER. NP2kai cbus/pcm86io.c pcm86_oa466 accepts a write only when
 * `(val & 0xe0) == 0xa0` and keeps `vol5 = (~val) & 15` (a linear law);
 * MAME src/devices/bus/pc98_cbus/pc9801_86.cpp stores `m_vol[data >> 5] =
 * data & 0x0f`, eight 4-bit lines selected by bits 7:5, and applies none of
 * them. Neither uses bit 4.
 *
 * THE RUN: 94 segments in a fixed table (seg_tab), each a 1.4 s slot: about
 * 1.0 s of tone from the playback start, then silence. The whole run takes
 * about 2 minutes 15 seconds. The PCM is fed by polling exactly as SNDTEST's
 * SEG 2E-32 (tools/hwprobe/sndtest/sndtest.s pcm_tone): 16-bit stereo at
 * 44100 Hz, 4096 frames prefilled with playback stopped, frames added as the
 * ARTIC says they are due, each only after 0xA466 bit 7 reads 0, the feed ended
 * at the sine's zero crossing and 256 zero frames, the empty flag awaited, then
 * playback stopped and the FIFO reset. No interrupt is enabled.
 *
 * SAFETY. No disk access (INT 21h AH=02/09/4C only), no DMA. Writes: the
 * base-bank OPNA pair 0x188/0x18A (the FM reference and silencing every
 * source, as SNDTEST), the 8259 slave IMR (IRQ12 masked, replayed at the end),
 * and the -86 PCM ports 0xA466/0xA468/0xA46A/0xA46C. 0xA460 is only read, except in the
 * PCMVOL3 build (--defsym V3=1): its sg_act writes 0xA460 bit 0 (put back to its as-found bits
 * 1:0 at the end) and OPNA register 0x2D (the prescaler at its reset setting; not put back).
 * At the end 0xA46A and 0xA468 are put back as found and 0xA466 is written A0;
 * the other seven 0xA466 lines are left at attenuation 0 (their as-found value
 * cannot be read back).
 *
 * OUTPUT (stdout; PCMVOL > PCMVOL.TXT):
 *   SETUP     the chip ID (0x188 select FF), 0xA460/0xA466/0xA468/0xA46A as found
 *   SEGMENTS  per segment `SEG nn t=TTTTTTTT kind=K vol=VV stride=SS shift=S
 *             ch=C pre=PP post=PP` (t = ARTIC ticks, 307200 Hz, from the first
 *             segment's start, 32 bits), every OPNA write `  W ss dd` and PCM
 *             port write `  P pppp dd`, then `  LED on=... off=... frames=...
 *             full=... empty=... drain=... bound=...` (on/off: the playback
 *             start and the feed's end, or the FM key-on and key-off, in ARTIC
 *             ticks from the segment start; FFFFFF: not seen) and
 *             `  ENDSEG art=XXXXXX bio=XXXX` (bio: the word at 0040:006C, the IBM-PC
 *             BIOS tick count; the PC-98 BIOS keeps none there, so it reads 0000,
 *             docs/probes/PCMVOL-XE10.TXT every ENDSEG, and checks nothing).
 *   RESTORE   what was put back
 * `PCMVOL DONE` is the last line. Decode: tools/hwprobe/pcmvol/pcmvol_decode.py.
 *
 * BUILD: make -C tools/hwprobe pcmvol/pcmvol.com
 */
    .code16
    .intel_syntax noprefix
    .section .text
    .global _start

    .equ T_1S,     307200
    .equ T_1300MS, 399360
    .equ T_1400MS, 430080
    .equ WAIT_OUTER, 128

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
    .equ SEG_BYTES,  8

_start:
    push    cs
    pop     ds
    push    cs
    pop     es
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
 * SETUP: the card as found (reads), IRQ12 masked, every source silent.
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
    /* 16-bit stereo, 44100 Hz: a fixed 30 on every machine. A format copied from
     * this read is not: the Xe10's 0xA46A read sets bit 7 and clears bit 3 whatever
     * was written (docs/probes/XAUTO2-XE10-AUDFMT.TXT: 00 and 08 read 80) */
    mov     al, 0x30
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
.ifdef V2
    call    lines_zero
.endif
    call    all_off
    mov     dx, offset msg_end_setup
    call    puts
    ret

/* ==================================================================
 * SEGMENTS: seg_tab, in order.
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
    shl     si, 3
.ifdef V3
    add     si, offset seg_tab3
    cmp     si, offset seg_tab3_end
.else
.ifdef V2
    add     si, offset seg_tab2
    cmp     si, offset seg_tab2_end
.else
    add     si, offset seg_tab
    cmp     si, offset seg_tab_end
.endif
.endif
    jb      1f
    jmp     sg_done
1:  mov     al, [si]
    mov     [sk_kind], al
    mov     al, [si + 1]
    mov     [pc_vol], al
    mov     al, [si + 2]
    mov     [pc_stride], al
    mov     al, [si + 3]
    mov     [pc_shift], al
    mov     al, [si + 4]
    mov     [pc_ch], al
    mov     al, [si + 5]
    mov     [sk_pre], al
    mov     al, [si + 6]
    mov     [sk_post], al
    call    seg_arm
    call    seg_header
    mov     eax, 0x00FFFFFF
    mov     [pc_play], eax
    mov     [pc_feed], eax
    mov     [pc_drain], eax
    xor     eax, eax
    mov     [pc_wr], eax
    mov     [pc_full], eax
    mov     [pc_empty], eax
    mov     [pc_bound], eax
.ifdef V2
    mov     dx, P_STAT
    mov     al, [sk_pre]
    call    pcm_out
    mov     al, [sk_kind]
    cmp     al, 4
    je      sg_ssg
    cmp     al, 5
    je      sg_rhy
.ifdef V3
    cmp     al, 6
    je      sg_act
.endif
.endif
    mov     al, [sk_kind]
    cmp     al, 1
    je      sg_fm
    cmp     al, 2
    je      sg_fmpcm
    cmp     al, 3
    je      sg_line
    call    pcm_tone
    jmp     sg_close
sg_fm:
    call    fm_ref_prog
    call    fm_on
    call    seg_now
    mov     [pc_play], eax
    mov     edi, T_1S
    call    wait_ticks
    call    seg_now
    mov     [pc_feed], eax
    call    fm_off
    jmp     sg_close
sg_line:
    mov     dx, P_STAT
    mov     al, [sk_pre]
    call    pcm_out
    call    fm_ref_prog
    call    fm_on
    call    pcm_tone
    call    fm_off
    mov     dx, P_STAT
    mov     al, [sk_post]
    call    pcm_out
    jmp     sg_close
sg_fmpcm:
    call    fm_ref_prog
    call    fm_on
    call    pcm_tone
    call    fm_off
sg_close:
.ifdef V2
    call    all_off
    mov     dx, P_STAT
    mov     al, [sk_post]
    call    pcm_out
.endif
    call    all_off
    call    seg_close
    inc     byte ptr [seg_i]
    jmp     sg_loop
sg_done:
    mov     dx, offset msg_end_segments
    call    puts
    ret

/* seg_header: `SEG nn t=TTTTTTTT kind=K vol=VV stride=SS shift=S ch=C pre=PP post=PP` */
seg_header:
    mov     dx, offset msg_seg
    call    puts
    mov     al, [seg_i]
    call    puthex8
    mov     dx, offset msg_seg_t
    call    puts
    mov     eax, [run_t]
    call    puthex32
    mov     dx, offset msg_seg_kind
    call    puts
    mov     al, [sk_kind]
    call    puthexdig
    mov     dx, offset msg_seg_vol
    call    puts
    mov     al, [pc_vol]
    call    puthex8
    mov     dx, offset msg_seg_stride
    call    puts
    mov     al, [pc_stride]
    call    puthex8
    mov     dx, offset msg_seg_shift
    call    puts
    mov     al, [pc_shift]
    call    puthexdig
    mov     dx, offset msg_seg_ch
    call    puts
    mov     al, [pc_ch]
    call    puthexdig
    mov     dx, offset msg_seg_pre
    call    puts
    mov     al, [sk_pre]
    call    puthex8
    mov     dx, offset msg_seg_post
    call    puts
    mov     al, [sk_post]
    call    puthex8
    call    putnl
    ret

/* seg_close: the ledger, the rest of the slot, ENDSEG. */
seg_close:
    mov     dx, offset msg_led
    call    puts
    mov     eax, [pc_play]
    call    puthex24
    mov     dx, offset msg_led_off
    call    puts
    mov     eax, [pc_feed]
    call    puthex24
    mov     dx, offset msg_led_frames
    call    puts
    mov     eax, [pc_wr]
    call    puthex24
    mov     dx, offset msg_led_full
    call    puts
    mov     eax, [pc_full]
    call    puthex24
    mov     dx, offset msg_led_empty
    call    puts
    mov     eax, [pc_empty]
    call    puthex24
    mov     dx, offset msg_led_drain
    call    puts
    mov     eax, [pc_drain]
    call    puthex24
    mov     dx, offset msg_led_bound
    call    puts
    mov     eax, [pc_bound]
    call    puthex24
    call    putnl
    mov     si, offset art_ref
    mov     edi, T_1400MS
    call    wait_rel
    call    seg_end
    ret

/* seg_now: EAX = ARTIC ticks since the segment start. */
seg_now:
    call    artic_read
    sub     eax, [art_ref]
    and     eax, 0x00FFFFFF
    ret

/* fm_ref_prog: SNDTEST SEG 2D's FM program (440.104 Hz, TL 0). */
fm_ref_prog:
    mov     byte ptr [fm_blk], 5
    mov     word ptr [fm_fnum], 520
    mov     byte ptr [fm_multi], 1
    mov     byte ptr [fm_tl], 0x00
    call    fm_prog
    ret

/* ==================================================================
 * the -86 PCM
 * ================================================================== */
/* pcm_out: DX = port, AL = value; the write, logged as `  P pppp dd`. */
pcm_out:
    push    ax
    push    dx
    out     dx, al
    mov     [cur_dat], al
    mov     [pc_port], dx
    mov     dx, offset msg_p
    call    puts
    mov     ax, [pc_port]
    call    puthex16
    mov     dl, ' '
    call    putc
    mov     al, [cur_dat]
    call    puthex8
    call    putnl
    pop     dx
    pop     ax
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
    out     dx, al
    call    artic_read
    mov     [pc_t0], eax
    sub     eax, [art_ref]
    and     eax, 0x00FFFFFF
    mov     [pc_play], eax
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
    call    seg_now
    mov     [pc_feed], eax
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
    mov     dword ptr [pc_drain], 0x00FFFFFF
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

/* pc_past: CF = 1 once EDI ARTIC ticks have passed since the segment start, or
 * once PC_BOUND polls are used up. */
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

/* pcm_try: read 0xA466; with bit 7 (full) set CF = 1 and nothing is written,
 * otherwise one frame is written and CF = 0. Bit 6 (empty) while playing counts
 * an underrun. */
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

/* pcm_frame: one 16-bit stereo frame, high bytes first: sine_tab[pc_ph] >> pc_shift
 * on each channel whose pc_ch bit is set (bit 0 L, bit 1 R), 0 on the other; all
 * zero while [pc_zero] is set. pc_ph steps by pc_stride (mod 256). */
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

.ifdef V2
/* ==================================================================
 * PCMVOL2: the SSG and rhythm segments, and every 0xA466 line at 0
 * ================================================================== */
    .equ T_1MS,      307
    .equ SSG_TP,     284
    .equ RH_PERIOD,  30720
    .equ RH_HITS,    10
    .equ RH_SD,      0x02

/* lines_zero: 0xA466 <- 00, 20, ... E0: every line select at attenuation 0. */
lines_zero:
    mov     dx, P_STAT
    xor     al, al
lz_1:
    call    pcm_out
    add     al, 0x20
    jnz     lz_1
    ret

/* sg_ssg: SNDTEST's SSG channel A square, TP 284 (439.4 Hz), volume 15, for 1.0 s. */
sg_ssg:
    mov     word ptr [sg_tp], SSG_TP
    mov     byte ptr [sg_vol], 15
    call    ssg_prog
    call    ssg_on
    call    seg_now
    mov     [pc_play], eax
    mov     edi, T_1S
    call    wait_ticks
    call    seg_now
    mov     [pc_feed], eax
    call    ssg_off
    jmp     sg_close

/* sg_rhy: the snare (SD) at 0 dB (TL 3F, IL 1F, pan L+R), keyed every RH_PERIOD
 * ticks (100 ms), RH_HITS times, each key-on 1 ms after a key-off; 1.0 s in all. */
sg_rhy:
    call    drum_prog
    call    artic_read
    mov     [rh_t0], eax
    call    seg_now
    mov     [pc_play], eax
    mov     byte ptr [rh_k], 0
rh_loop:
    movzx   edi, byte ptr [rh_k]
    imul    edi, edi, RH_PERIOD
    mov     si, offset rh_t0
    call    wait_rel
    mov     al, 0x10
    call    sel
    mov     al, RH_SD | 0x80
    call    dat
    mov     edi, T_1MS
    call    wait_ticks
    mov     al, 0x10
    call    sel
    mov     al, RH_SD
    call    dat
    inc     byte ptr [rh_k]
    cmp     byte ptr [rh_k], RH_HITS
    jb      rh_loop
    mov     edi, T_1S
    mov     si, offset rh_t0
    call    wait_rel
    call    seg_now
    mov     [pc_feed], eax
    jmp     sg_close

/* ssg_prog: SNDTEST's (tools/hwprobe/sndtest/sndtest.s): channel A at [sg_tp],
 * fixed level [sg_vol], B and C silent, the mixer all off; register 7 bits 7:6 = 10
 * (port B an output, port A an input: NP2kai's seed, not restored at the end). */
ssg_prog:
    mov     al, 0x07
    call    sel
    mov     al, 0xBF
    call    dat
    mov     al, 0x00
    call    sel
    mov     al, [sg_tp]
    call    dat
    mov     al, 0x01
    call    sel
    mov     al, [sg_tp + 1]
    and     al, 0x0F
    call    dat
    mov     al, 0x02
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x03
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x04
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x05
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x06
    call    sel
    mov     al, 0x1F
    call    dat
    mov     al, 0x08
    call    sel
    mov     al, [sg_vol]
    and     al, 0x0F
    call    dat
    mov     al, 0x09
    call    sel
    xor     al, al
    call    dat
    mov     al, 0x0A
    call    sel
    xor     al, al
    call    dat
    ret

/* ssg_on: mixer - tone A on, B/C and all noise off, port B out / port A in (bits 7:6 = 10). */
ssg_on:
    mov     al, 0x07
    call    sel
    mov     al, 0xBE
    call    dat
    ret

/* drum_prog: SNDTEST's at IL 1F: total level 3F, the six instruments at 0xDF
 * (pan L+R, level 1F), then all six keyed off. */
drum_prog:
    mov     al, 0x11
    call    sel
    mov     al, 0x3F
    call    dat
    mov     al, 0x18
dp_1:
    call    sel
    push    ax
    mov     al, 0xDF
    call    dat
    pop     ax
    inc     al
    cmp     al, 0x1E
    jb      dp_1
    mov     al, 0x10
    call    sel
    mov     al, 0xBF
    call    dat
    ret
.endif

.ifdef V3
/* sg_act: one candidate rhythm enable, no sound ([pc_vol] = the action): 1 register 0x29 <- 80
 * (FM channels 4-6, every IRQ enable clear), 2 0xA460 <- 01 (the -86's OPNA mode), 3 a write
 * to register 0x2D (the prescaler at its reset setting, FM master/6 and SSG master/4). */
sg_act:
    mov     al, [pc_vol]
    cmp     al, 1
    jne     1f
    mov     al, 0x29
    call    sel
    mov     al, 0x80
    call    dat
    jmp     sg_close
1:  cmp     al, 2
    jne     2f
    mov     dx, P_ID
    mov     al, 0x01
    call    pcm_out
    jmp     sg_close
2:  mov     al, 0x2D
    call    sel
    xor     al, al
    call    dat
    jmp     sg_close
.endif

/* ==================================================================
 * RESTORE
 * ================================================================== */
sec_restore:
    mov     dx, offset msg_begin_restore
    call    puts
    call    all_off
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
.ifdef V2
    call    lines_zero
.else
    mov     dx, P_STAT
    mov     al, 0xA0
    call    pcm_out
.endif
.ifdef V3
    mov     al, 0x29
    call    sel
    xor     al, al
    call    dat
    mov     dx, P_ID
    mov     al, [pa_a460]
    and     al, 0x03
    call    pcm_out
.endif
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
    mov     dx, offset msg_pcm_back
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
/* opna_ready: wait for the board's write queue to drain - the guest's own
 * WAITREADY, `poll 0x188 bit 7`. The chip's BUSY is 192 master clocks = 24.05 us
 *, which covers one operator scan, so a poll after every
 * write is what lets the FM register file absorb back-to-back writes. Bounded:
 * a chip that never clears it costs the bound, not a hang. */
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

/* sel: AL = the base-bank register select (0x188 <- AL). */
sel:
    mov     [cur_sel], al
    push    ax
    push    dx
    mov     dx, 0x0188
    out     dx, al
    call    opna_ready
    call    io_delay
    pop     dx
    pop     ax
    ret

/* dat: AL = the selected register's data (0x18A <- AL), and the write is
 * LOGGED here - one line per register write, in order, so the transcript is
 * the replay program. */
dat:
    mov     [cur_dat], al
    push    ax
    push    dx
    mov     dx, 0x018A
    out     dx, al
    call    opna_ready
    call    io_delay
    pop     dx
    pop     ax
    /* "  W ss dd" + CRLF */
    push    ax
    mov     dx, offset msg_w
    call    puts
    mov     al, [cur_sel]
    call    puthex8
    mov     dl, ' '
    call    putc
    mov     al, [cur_dat]
    call    puthex8
    call    putnl
    pop     ax
    ret

/* io_delay: reads of the I/O-wait port so a chipset latch settles before the
 * next access (the same helper probe2.s uses). Reading it is harmless. */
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

/* ==================================================================
 * time: ARTIC (307200 Hz) and the BIOS tick cross-check
 * ================================================================== */
/* artic_read: EAX = the free-running counter at 005C (bits 15:0) / 005F
 * (bits 23:16). 005D and 005E both mirror cnt[15:8]. The low word wraps every
 * 213 ms and the 24-bit value every 54.6 s, so it is read again after the high
 * byte and a low-word wrap bumps the high byte. Read-only. */
artic_read:
    /* EAX = the 24-bit ARTIC count; EBX/ECX/DX preserved whole. High byte, low word, high
     * byte again: if the high byte moved, the low word was read at the wrap and its own value
     * says which side (a small low word belongs to the new high byte). */
    push    ebx
    push    ecx
    push    dx
    mov     dx, 0x005F
    in      al, dx
    movzx   ebx, al                     /* H1 */
    mov     dx, 0x005C
    in      ax, dx
    movzx   ecx, ax                     /* L */
    mov     dx, 0x005F
    in      al, dx
    movzx   eax, al                     /* H2 */
    cmp     eax, ebx
    je      ar_same
    cmp     ecx, 0x8000
    jb      ar_same                     /* L read after the wrap: H2 */
    mov     eax, ebx                    /* L read before the wrap: H1 */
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

/* wait_rel: wait until the 24-bit stamp at DS:SI has been passed by EDI ticks.
 * Called with SI = offset gap_ref (from now, via wait_ticks) or offset art_ref
 * (the segment start, for a whole-segment bracket). Bounded
 * (WAIT_OUTER * 65536 polls) so a machine whose counter does not move costs
 * time, not a hang - the segment then runs short and its ENDSEG line shows it. */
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

/* seg_arm: start a segment's clock; run_t accumulates the ARTIC ticks since the
 * first segment (the 24-bit counter wraps every 54.6 s). */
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

/* seg_end: print the measured deltas for the segment just played. */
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
 * the register programs
 * ================================================================== */
/* fm_put: AL = FM register, BL = value. */
fm_put:
    push    ax
    push    bx
    call    sel
    mov     al, bl
    call    dat
    pop     bx
    pop     ax
    ret

/* fm_quad: AL = base register, BL = value; writes base, base+4, base+8,
 * base+12 (the four operators of channel 1: registers 0x30/0x34/0x38/0x3C,
 * 0x40/0x44/0x48/0x4C, ...). */
fm_quad:
    push    ax
    push    bx
    call    fm_put
    pop     bx
    pop     ax
    push    ax
    push    bx
    add     al, 4
    call    fm_put
    pop     bx
    pop     ax
    push    ax
    push    bx
    add     al, 8
    call    fm_put
    pop     bx
    pop     ax
    push    ax
    push    bx
    add     al, 12
    call    fm_put
    pop     bx
    pop     ax
    ret

/* fm_prog: the complete FM channel-1 state from [fm_tl] (the audible slot's
 * TL), [fm_fnum], [fm_blk] and [fm_multi]. Fixed: DT1=0, AR=31, DR=0, SR=0,
 * SL=0, RR=15, SSG-EG off, FB=0, ALG=7, pan L+R, LFO off, timers off. */
fm_prog:
    mov     al, 0x22
    call    sel
    xor     al, al                  /* LFO off */
    call    dat
    mov     al, 0x27
    call    sel
    xor     al, al                  /* both timers stopped, both flags cleared */
    call    dat
    mov     al, 0x28
    call    sel
    xor     al, al                  /* key off the channel before programming */
    call    dat
    mov     al, 0x30
    mov     bl, [fm_multi]          /* DT1 = 0, MULTI = [fm_multi] */
    call    fm_quad
    mov     al, 0x40
    mov     bl, [fm_tl]             /* slot 1 audible */
    call    fm_put
    mov     al, 0x44
    mov     bl, 0x7F                /* slots 2-4 silent */
    call    fm_put
    mov     al, 0x48
    mov     bl, 0x7F
    call    fm_put
    mov     al, 0x4C
    mov     bl, 0x7F
    call    fm_put
    mov     al, 0x50
    mov     bl, 0x1F                /* AR = 31, KSR = 0 */
    call    fm_quad
    mov     al, 0x60
    xor     bl, bl                  /* DR = 0, AM = 0 */
    call    fm_quad
    mov     al, 0x70
    xor     bl, bl                  /* SR = 0 */
    call    fm_quad
    mov     al, 0x80
    mov     bl, 0x0F                /* SL = 0, RR = 15 (a fast release) */
    call    fm_quad
    mov     al, 0x90
    xor     bl, bl                  /* SSG-EG off */
    call    fm_quad
    mov     al, 0xB0
    call    sel
    mov     al, 0x07                /* FB = 0, ALG = 7 */
    call    dat
    mov     al, 0xB4
    call    sel
    mov     al, 0xC0                /* both outputs, AMS = PMS = 0 */
    call    dat
    /* F-NUM: low, then high (block + the two high bits), then low again, so
     * the pair is correct whichever write an implementation latches on. */
    mov     al, 0xA0
    call    sel
    mov     al, [fm_fnum]
    call    dat
    mov     al, 0xA4
    call    sel
    mov     al, [fm_blk]
    shl     al, 3
    mov     bl, [fm_fnum + 1]
    and     bl, 0x07
    or      al, bl
    call    dat
    mov     al, 0xA0
    call    sel
    mov     al, [fm_fnum]
    call    dat
    ret

/* fm_on / fm_off: 0x28 = the slot mask | channel. 0xF0 = all four slots of
 * channel 1 (the manual's channel 1 = the chip's channel 0). */
fm_on:
    mov     al, 0x28
    call    sel
    mov     al, 0xF0
    call    dat
    ret
fm_off:
    mov     al, 0x28
    call    sel
    xor     al, al
    call    dat
    ret

/* ssg_off: mixer back to all-off (the reset seed). */
ssg_off:
    mov     al, 0x07
    call    sel
    mov     al, 0xBF
    call    dat
    ret

/* all_off: every source explicitly silent - FM keyed off, SSG mixer off and
 * its three volumes zero, all six drums keyed off, both timers stopped with
 * both flags clear. The gaps between segments are this state. */
all_off:
    call    fm_off
    call    ssg_off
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
    mov     al, 0xFF                /* key off all six drums */
    call    dat
    mov     al, 0x27
    call    sel
    xor     al, al
    call    dat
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


puthex32:                           /* EAX */
    push    eax
    shr     eax, 16
    call    puthex16
    pop     eax
    call    puthex16
    ret

/* ==================================================================
 * data
 * ================================================================== */
cur_sel:    .byte 0
cur_dat:    .byte 0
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
fm_tl:      .byte 0
fm_blk:     .byte 0
fm_multi:   .byte 0
fm_fnum:    .word 0
seg_i:      .byte 0
sk_kind:    .byte 0
sk_pre:     .byte 0
sk_post:    .byte 0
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
pc_port:    .word 0
pc_t0:      .long 0
pc_wr:      .long 0
pc_full:    .long 0
pc_empty:   .long 0
pc_play:    .long 0
pc_feed:    .long 0
pc_drain:   .long 0
pc_bound:   .long 0
.ifdef V2
sg_tp:      .word 0
sg_vol:     .byte 0
rh_t0:      .long 0
rh_k:       .byte 0
.endif

.ifdef V3
msg_banner:          .ascii "PCMVOL3 v1: the PC-9801-86 rhythm's enable, and 0xA466 select 000 on it.\r\n"
                     .ascii "Run from plain DOS with the line-out recorder already rolling:\r\n"
                     .ascii "PCMVOL3 > PCMVOL3.TXT. 76 segments of 1.4 s, about 1 min 50 s.\r\n"
                     .ascii "SEG fields: kind 0 PCM, 1 FM (440.104 Hz TL 0), 5 rhythm SD (IL 1F TL 3F,\r\n"
                     .ascii "every 100 ms), 6 an enable (vol 1: 0x29 <- 80, 2: 0xA460 <- 01, 3: 0x2D);\r\n"
                     .ascii "0xA466 <- pre before the sound, post after. t = ARTIC ticks (307200 Hz).\r\n$"
.else
.ifdef V2
msg_banner:          .ascii "PCMVOL2 v1: the PC-9801-86 0xA466 line selects against each OPNA source.\r\n"
                     .ascii "Run from plain DOS with the line-out recorder already rolling:\r\n"
                     .ascii "PCMVOL2 > PCMVOL2.TXT. 153 segments of 1.4 s, about 3 min 35 s.\r\n"
                     .ascii "SEG fields: kind 0 PCM, 1 FM (440.104 Hz TL 0), 4 SSG A (TP 284,\r\n"
                     .ascii "vol 15), 5 rhythm SD (IL 1F TL 3F, every 100 ms); 0xA466 <- pre before\r\n"
                     .ascii "the sound, post after; vol = the PCM's 0xA466 byte; stride = sine-table\r\n"
                     .ascii "step (01 172.27, 04 689.06, 10 2756.25 Hz); ch bit 0 L, bit 1 R\r\n"
                     .ascii "(0: zero frames). t = ARTIC ticks (307200 Hz).\r\n$"
.else
msg_banner:          .ascii "PCMVOL v1: the PC-9801-86 PCM volume register 0xA466 from the line out.\r\n"
                     .ascii "Run from plain DOS with the line-out recorder already rolling:\r\n"
                     .ascii "PCMVOL > PCMVOL.TXT. 94 segments of 1.4 s, about 2 min 15 s.\r\n"
                     .ascii "SEG fields: kind 0 PCM, 1 FM only (440.104 Hz TL 0), 2 FM + PCM,\r\n"
                     .ascii "3 FM + PCM after 0xA466 <- pre (post written after); vol = the 0xA466\r\n"
                     .ascii "byte of the PCM; stride = sine-table step (256 entries at 44100 Hz:\r\n"
                     .ascii "01 172.27 Hz, 04 689.06 Hz, 10 2756.25 Hz); shift = word >> shift;\r\n"
                     .ascii "ch bit 0 L, bit 1 R (0: zero frames). t = ARTIC ticks (307200 Hz).\r\n$"
.endif
.endif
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
msg_seg_kind:        .ascii " kind=$"
msg_seg_vol:         .ascii " vol=$"
msg_seg_stride:      .ascii " stride=$"
msg_seg_shift:       .ascii " shift=$"
msg_seg_ch:          .ascii " ch=$"
msg_seg_pre:         .ascii " pre=$"
msg_seg_post:        .ascii " post=$"
msg_w:               .ascii "  W $"
msg_p:               .ascii "  P $"
msg_led:             .ascii "  LED on=$"
msg_led_off:         .ascii " off=$"
msg_led_frames:      .ascii " frames=$"
msg_led_full:        .ascii " full=$"
msg_led_empty:       .ascii " empty=$"
msg_led_drain:       .ascii " drain=$"
msg_led_bound:       .ascii " bound=$"
msg_endseg:          .ascii "  ENDSEG art=$"
msg_endseg_bio:      .ascii " bio=$"
msg_begin_restore:   .ascii "BEGIN:RESTORE\r\n$"
msg_restore_imr:     .ascii "RESTORE imr(saved,now)=$"
msg_pcm_back:        .ascii " a468=$"
msg_end_restore:     .ascii "END:RESTORE\r\n$"
.ifdef V3
msg_done:            .ascii "PCMVOL3 DONE\r\n$"
.else
.ifdef V2
msg_done:            .ascii "PCMVOL2 DONE\r\n$"
.else
msg_done:            .ascii "PCMVOL DONE\r\n$"
.endif
.endif

/* The run, one 8-byte entry per segment: kind, the 0xA466 byte, the sine-table
 * stride, the word's right shift, the channel mask, the pre and post 0xA466
 * bytes (kind 3), 0. */
seg_tab:
    /*      kind  vol   strd  shft  ch    pre   post  0       label */
    .byte   0,    0xA0, 16,   0,    3,    0x00, 0x00, 0   /* 00 MARK 2756Hz */
    .byte   0,    0xA0, 4,    0,    0,    0x00, 0x00, 0   /* 01 SILENCE (zero frames) */
    .byte   1,    0x00, 0,    0,    0,    0x00, 0x00, 0   /* 02 FM ref 440Hz TL0 */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 03 A0 */
    .byte   0,    0xA1, 4,    0,    3,    0x00, 0x00, 0   /* 04 up A1 */
    .byte   0,    0xA2, 4,    0,    3,    0x00, 0x00, 0   /* 05 up A2 */
    .byte   0,    0xA3, 4,    0,    3,    0x00, 0x00, 0   /* 06 up A3 */
    .byte   0,    0xA4, 4,    0,    3,    0x00, 0x00, 0   /* 07 up A4 */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 08 up A0 ref */
    .byte   0,    0xA5, 4,    0,    3,    0x00, 0x00, 0   /* 09 up A5 */
    .byte   0,    0xA6, 4,    0,    3,    0x00, 0x00, 0   /* 0A up A6 */
    .byte   0,    0xA7, 4,    0,    3,    0x00, 0x00, 0   /* 0B up A7 */
    .byte   0,    0xA8, 4,    0,    3,    0x00, 0x00, 0   /* 0C up A8 */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 0D up A0 ref */
    .byte   0,    0xA9, 4,    0,    3,    0x00, 0x00, 0   /* 0E up A9 */
    .byte   0,    0xAA, 4,    0,    3,    0x00, 0x00, 0   /* 0F up AA */
    .byte   0,    0xAB, 4,    0,    3,    0x00, 0x00, 0   /* 10 up AB */
    .byte   0,    0xAC, 4,    0,    3,    0x00, 0x00, 0   /* 11 up AC */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 12 up A0 ref */
    .byte   0,    0xAD, 4,    0,    3,    0x00, 0x00, 0   /* 13 up AD */
    .byte   0,    0xAE, 4,    0,    3,    0x00, 0x00, 0   /* 14 up AE */
    .byte   0,    0xAF, 4,    0,    3,    0x00, 0x00, 0   /* 15 up AF */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 16 up A0 ref */
    .byte   0,    0xAF, 4,    0,    3,    0x00, 0x00, 0   /* 17 down AF */
    .byte   0,    0xAE, 4,    0,    3,    0x00, 0x00, 0   /* 18 down AE */
    .byte   0,    0xAD, 4,    0,    3,    0x00, 0x00, 0   /* 19 down AD */
    .byte   0,    0xAC, 4,    0,    3,    0x00, 0x00, 0   /* 1A down AC */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 1B down A0 ref */
    .byte   0,    0xAB, 4,    0,    3,    0x00, 0x00, 0   /* 1C down AB */
    .byte   0,    0xAA, 4,    0,    3,    0x00, 0x00, 0   /* 1D down AA */
    .byte   0,    0xA9, 4,    0,    3,    0x00, 0x00, 0   /* 1E down A9 */
    .byte   0,    0xA8, 4,    0,    3,    0x00, 0x00, 0   /* 1F down A8 */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 20 down A0 ref */
    .byte   0,    0xA7, 4,    0,    3,    0x00, 0x00, 0   /* 21 down A7 */
    .byte   0,    0xA6, 4,    0,    3,    0x00, 0x00, 0   /* 22 down A6 */
    .byte   0,    0xA5, 4,    0,    3,    0x00, 0x00, 0   /* 23 down A5 */
    .byte   0,    0xA4, 4,    0,    3,    0x00, 0x00, 0   /* 24 down A4 */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 25 down A0 ref */
    .byte   0,    0xA3, 4,    0,    3,    0x00, 0x00, 0   /* 26 down A3 */
    .byte   0,    0xA2, 4,    0,    3,    0x00, 0x00, 0   /* 27 down A2 */
    .byte   0,    0xA1, 4,    0,    3,    0x00, 0x00, 0   /* 28 down A1 */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 29 down A0 ref */
    .byte   0,    0xA7, 4,    0,    3,    0x00, 0x00, 0   /* 2A mix A7 */
    .byte   0,    0xAC, 4,    0,    3,    0x00, 0x00, 0   /* 2B mix AC */
    .byte   0,    0xA3, 4,    0,    3,    0x00, 0x00, 0   /* 2C mix A3 */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 2D mix A0 ref */
    .byte   0,    0xA9, 4,    0,    3,    0x00, 0x00, 0   /* 2E mix A9 */
    .byte   0,    0xAE, 4,    0,    3,    0x00, 0x00, 0   /* 2F mix AE */
    .byte   0,    0xA1, 4,    0,    3,    0x00, 0x00, 0   /* 30 mix A1 */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 31 mix A0 ref */
    .byte   0,    0xAA, 4,    0,    3,    0x00, 0x00, 0   /* 32 mix AA */
    .byte   0,    0xA5, 4,    0,    3,    0x00, 0x00, 0   /* 33 mix A5 */
    .byte   0,    0xAF, 4,    0,    3,    0x00, 0x00, 0   /* 34 mix AF */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 35 mix A0 ref */
    .byte   0,    0xA2, 4,    0,    3,    0x00, 0x00, 0   /* 36 mix A2 */
    .byte   0,    0xA8, 4,    0,    3,    0x00, 0x00, 0   /* 37 mix A8 */
    .byte   0,    0xAD, 4,    0,    3,    0x00, 0x00, 0   /* 38 mix AD */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 39 mix A0 ref */
    .byte   0,    0xA4, 4,    0,    3,    0x00, 0x00, 0   /* 3A mix A4 */
    .byte   0,    0xAB, 4,    0,    3,    0x00, 0x00, 0   /* 3B mix AB */
    .byte   0,    0xA6, 4,    0,    3,    0x00, 0x00, 0   /* 3C mix A6 */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 3D mix A0 ref */
    .byte   0,    0xA0, 4,    0,    1,    0x00, 0x00, 0   /* 3E L only A0 */
    .byte   0,    0xA0, 4,    0,    2,    0x00, 0x00, 0   /* 3F R only A0 */
    .byte   0,    0xA8, 4,    0,    1,    0x00, 0x00, 0   /* 40 L only A8 */
    .byte   0,    0xA8, 4,    0,    2,    0x00, 0x00, 0   /* 41 R only A8 */
    .byte   0,    0xA0, 4,    2,    3,    0x00, 0x00, 0   /* 42 A0 -12dB */
    .byte   0,    0xA0, 4,    4,    3,    0x00, 0x00, 0   /* 43 A0 -24dB */
    .byte   0,    0xA8, 4,    2,    3,    0x00, 0x00, 0   /* 44 A8 -12dB */
    .byte   0,    0xA8, 4,    4,    3,    0x00, 0x00, 0   /* 45 A8 -24dB */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 46 A0 ref */
    .byte   0,    0xA0, 1,    0,    3,    0x00, 0x00, 0   /* 47 172Hz A0 */
    .byte   0,    0xA4, 1,    0,    3,    0x00, 0x00, 0   /* 48 172Hz A4 */
    .byte   0,    0xA8, 1,    0,    3,    0x00, 0x00, 0   /* 49 172Hz A8 */
    .byte   0,    0xAC, 1,    0,    3,    0x00, 0x00, 0   /* 4A 172Hz AC */
    .byte   0,    0xA0, 16,   0,    3,    0x00, 0x00, 0   /* 4B 2756Hz A0 */
    .byte   0,    0xA4, 16,   0,    3,    0x00, 0x00, 0   /* 4C 2756Hz A4 */
    .byte   0,    0xA8, 16,   0,    3,    0x00, 0x00, 0   /* 4D 2756Hz A8 */
    .byte   0,    0xAC, 16,   0,    3,    0x00, 0x00, 0   /* 4E 2756Hz AC */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 4F A0 ref */
    .byte   0,    0xB0, 4,    0,    3,    0x00, 0x00, 0   /* 50 B0 (bit 4) */
    .byte   0,    0xB8, 4,    0,    3,    0x00, 0x00, 0   /* 51 B8 (bit 4) */
    .byte   0,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 52 A0 ref */
    .byte   2,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 53 FM+PCM control */
    .byte   3,    0xA0, 4,    0,    3,    0x0F, 0x00, 0   /* 54 select 0 atten F */
    .byte   3,    0xA0, 4,    0,    3,    0x2F, 0x20, 0   /* 55 select 1 atten F */
    .byte   3,    0xA0, 4,    0,    3,    0x4F, 0x40, 0   /* 56 select 2 atten F */
    .byte   3,    0xA0, 4,    0,    3,    0x6F, 0x60, 0   /* 57 select 3 atten F */
    .byte   3,    0xA0, 4,    0,    3,    0x8F, 0x80, 0   /* 58 select 4 atten F */
    .byte   3,    0xA0, 4,    0,    3,    0xCF, 0xC0, 0   /* 59 select 6 atten F */
    .byte   3,    0xA0, 4,    0,    3,    0xEF, 0xE0, 0   /* 5A select 7 atten F */
    .byte   2,    0xA0, 4,    0,    3,    0x00, 0x00, 0   /* 5B FM+PCM control */
    .byte   1,    0x00, 0,    0,    0,    0x00, 0x00, 0   /* 5C FM ref 440Hz TL0 */
    .byte   0,    0xA0, 4,    0,    0,    0x00, 0x00, 0   /* 5D SILENCE (zero frames) */
seg_tab_end:
.ifdef V2
/* PCMVOL2's run (built with --defsym V2=1): the same 8-byte entries; pre and post are
 * written for every segment. */
seg_tab2:
    /*      kind  vol   strd  shft  ch    pre   post  0       label */
    .byte   0,    0xA0, 16 , 0,    3,    0x00, 0x00, 0   /* 00 MARK 2756Hz */
    .byte   0,    0xA0, 4  , 0,    0,    0x00, 0x00, 0   /* 01 SILENCE (zero frames) */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 02 FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x01, 0x00, 0   /* 03 FM sel0 1 */
    .byte   1,    0x00, 0  , 0,    0,    0x02, 0x00, 0   /* 04 FM sel0 2 */
    .byte   1,    0x00, 0  , 0,    0,    0x03, 0x00, 0   /* 05 FM sel0 3 */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 06 FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x04, 0x00, 0   /* 07 FM sel0 4 */
    .byte   1,    0x00, 0  , 0,    0,    0x05, 0x00, 0   /* 08 FM sel0 5 */
    .byte   1,    0x00, 0  , 0,    0,    0x06, 0x00, 0   /* 09 FM sel0 6 */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 0A FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x07, 0x00, 0   /* 0B FM sel0 7 */
    .byte   1,    0x00, 0  , 0,    0,    0x08, 0x00, 0   /* 0C FM sel0 8 */
    .byte   1,    0x00, 0  , 0,    0,    0x09, 0x00, 0   /* 0D FM sel0 9 */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 0E FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x0A, 0x00, 0   /* 0F FM sel0 A */
    .byte   1,    0x00, 0  , 0,    0,    0x0B, 0x00, 0   /* 10 FM sel0 B */
    .byte   1,    0x00, 0  , 0,    0,    0x0C, 0x00, 0   /* 11 FM sel0 C */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 12 FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x0D, 0x00, 0   /* 13 FM sel0 D */
    .byte   1,    0x00, 0  , 0,    0,    0x0E, 0x00, 0   /* 14 FM sel0 E */
    .byte   1,    0x00, 0  , 0,    0,    0x0F, 0x00, 0   /* 15 FM sel0 F */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 16 FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x0F, 0x00, 0   /* 17 FM sel0 F down */
    .byte   1,    0x00, 0  , 0,    0,    0x0E, 0x00, 0   /* 18 FM sel0 E down */
    .byte   1,    0x00, 0  , 0,    0,    0x0D, 0x00, 0   /* 19 FM sel0 D down */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 1A FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x0C, 0x00, 0   /* 1B FM sel0 C down */
    .byte   1,    0x00, 0  , 0,    0,    0x0B, 0x00, 0   /* 1C FM sel0 B down */
    .byte   1,    0x00, 0  , 0,    0,    0x0A, 0x00, 0   /* 1D FM sel0 A down */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 1E FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x09, 0x00, 0   /* 1F FM sel0 9 down */
    .byte   1,    0x00, 0  , 0,    0,    0x08, 0x00, 0   /* 20 FM sel0 8 down */
    .byte   1,    0x00, 0  , 0,    0,    0x07, 0x00, 0   /* 21 FM sel0 7 down */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 22 FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x06, 0x00, 0   /* 23 FM sel0 6 down */
    .byte   1,    0x00, 0  , 0,    0,    0x05, 0x00, 0   /* 24 FM sel0 5 down */
    .byte   1,    0x00, 0  , 0,    0,    0x04, 0x00, 0   /* 25 FM sel0 4 down */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 26 FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x03, 0x00, 0   /* 27 FM sel0 3 down */
    .byte   1,    0x00, 0  , 0,    0,    0x02, 0x00, 0   /* 28 FM sel0 2 down */
    .byte   1,    0x00, 0  , 0,    0,    0x01, 0x00, 0   /* 29 FM sel0 1 down */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 2A FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x28, 0x20, 0   /* 2B FM sel1 8 */
    .byte   1,    0x00, 0  , 0,    0,    0x2F, 0x20, 0   /* 2C FM sel1 F */
    .byte   1,    0x00, 0  , 0,    0,    0x48, 0x40, 0   /* 2D FM sel2 8 */
    .byte   1,    0x00, 0  , 0,    0,    0x4F, 0x40, 0   /* 2E FM sel2 F */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 2F FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x68, 0x60, 0   /* 30 FM sel3 8 */
    .byte   1,    0x00, 0  , 0,    0,    0x6F, 0x60, 0   /* 31 FM sel3 F */
    .byte   1,    0x00, 0  , 0,    0,    0x88, 0x80, 0   /* 32 FM sel4 8 */
    .byte   1,    0x00, 0  , 0,    0,    0x8F, 0x80, 0   /* 33 FM sel4 F */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 34 FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0xA8, 0xA0, 0   /* 35 FM sel5 8 */
    .byte   1,    0x00, 0  , 0,    0,    0xAF, 0xA0, 0   /* 36 FM sel5 F */
    .byte   1,    0x00, 0  , 0,    0,    0xC8, 0xC0, 0   /* 37 FM sel6 8 */
    .byte   1,    0x00, 0  , 0,    0,    0xCF, 0xC0, 0   /* 38 FM sel6 F */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 39 FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0xE8, 0xE0, 0   /* 3A FM sel7 8 */
    .byte   1,    0x00, 0  , 0,    0,    0xEF, 0xE0, 0   /* 3B FM sel7 F */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 3C FM ref */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 3D SSG ref */
    .byte   4,    0x00, 0  , 0,    0,    0x01, 0x00, 0   /* 3E SSG sel0 1 */
    .byte   4,    0x00, 0  , 0,    0,    0x02, 0x00, 0   /* 3F SSG sel0 2 */
    .byte   4,    0x00, 0  , 0,    0,    0x03, 0x00, 0   /* 40 SSG sel0 3 */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 41 SSG ref */
    .byte   4,    0x00, 0  , 0,    0,    0x04, 0x00, 0   /* 42 SSG sel0 4 */
    .byte   4,    0x00, 0  , 0,    0,    0x05, 0x00, 0   /* 43 SSG sel0 5 */
    .byte   4,    0x00, 0  , 0,    0,    0x06, 0x00, 0   /* 44 SSG sel0 6 */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 45 SSG ref */
    .byte   4,    0x00, 0  , 0,    0,    0x07, 0x00, 0   /* 46 SSG sel0 7 */
    .byte   4,    0x00, 0  , 0,    0,    0x08, 0x00, 0   /* 47 SSG sel0 8 */
    .byte   4,    0x00, 0  , 0,    0,    0x09, 0x00, 0   /* 48 SSG sel0 9 */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 49 SSG ref */
    .byte   4,    0x00, 0  , 0,    0,    0x0A, 0x00, 0   /* 4A SSG sel0 A */
    .byte   4,    0x00, 0  , 0,    0,    0x0B, 0x00, 0   /* 4B SSG sel0 B */
    .byte   4,    0x00, 0  , 0,    0,    0x0C, 0x00, 0   /* 4C SSG sel0 C */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 4D SSG ref */
    .byte   4,    0x00, 0  , 0,    0,    0x0D, 0x00, 0   /* 4E SSG sel0 D */
    .byte   4,    0x00, 0  , 0,    0,    0x0E, 0x00, 0   /* 4F SSG sel0 E */
    .byte   4,    0x00, 0  , 0,    0,    0x0F, 0x00, 0   /* 50 SSG sel0 F */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 51 SSG ref */
    .byte   4,    0x00, 0  , 0,    0,    0x28, 0x20, 0   /* 52 SSG sel1 8 */
    .byte   4,    0x00, 0  , 0,    0,    0x2F, 0x20, 0   /* 53 SSG sel1 F */
    .byte   4,    0x00, 0  , 0,    0,    0x48, 0x40, 0   /* 54 SSG sel2 8 */
    .byte   4,    0x00, 0  , 0,    0,    0x4F, 0x40, 0   /* 55 SSG sel2 F */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 56 SSG ref */
    .byte   4,    0x00, 0  , 0,    0,    0x68, 0x60, 0   /* 57 SSG sel3 8 */
    .byte   4,    0x00, 0  , 0,    0,    0x6F, 0x60, 0   /* 58 SSG sel3 F */
    .byte   4,    0x00, 0  , 0,    0,    0x88, 0x80, 0   /* 59 SSG sel4 8 */
    .byte   4,    0x00, 0  , 0,    0,    0x8F, 0x80, 0   /* 5A SSG sel4 F */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 5B SSG ref */
    .byte   4,    0x00, 0  , 0,    0,    0xA8, 0xA0, 0   /* 5C SSG sel5 8 */
    .byte   4,    0x00, 0  , 0,    0,    0xAF, 0xA0, 0   /* 5D SSG sel5 F */
    .byte   4,    0x00, 0  , 0,    0,    0xC8, 0xC0, 0   /* 5E SSG sel6 8 */
    .byte   4,    0x00, 0  , 0,    0,    0xCF, 0xC0, 0   /* 5F SSG sel6 F */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 60 SSG ref */
    .byte   4,    0x00, 0  , 0,    0,    0xE8, 0xE0, 0   /* 61 SSG sel7 8 */
    .byte   4,    0x00, 0  , 0,    0,    0xEF, 0xE0, 0   /* 62 SSG sel7 F */
    .byte   4,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 63 SSG ref */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 64 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x01, 0x00, 0   /* 65 RHY sel0 1 */
    .byte   5,    0x00, 0  , 0,    0,    0x02, 0x00, 0   /* 66 RHY sel0 2 */
    .byte   5,    0x00, 0  , 0,    0,    0x03, 0x00, 0   /* 67 RHY sel0 3 */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 68 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x04, 0x00, 0   /* 69 RHY sel0 4 */
    .byte   5,    0x00, 0  , 0,    0,    0x05, 0x00, 0   /* 6A RHY sel0 5 */
    .byte   5,    0x00, 0  , 0,    0,    0x06, 0x00, 0   /* 6B RHY sel0 6 */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 6C RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x07, 0x00, 0   /* 6D RHY sel0 7 */
    .byte   5,    0x00, 0  , 0,    0,    0x08, 0x00, 0   /* 6E RHY sel0 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x09, 0x00, 0   /* 6F RHY sel0 9 */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 70 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x0A, 0x00, 0   /* 71 RHY sel0 A */
    .byte   5,    0x00, 0  , 0,    0,    0x0B, 0x00, 0   /* 72 RHY sel0 B */
    .byte   5,    0x00, 0  , 0,    0,    0x0C, 0x00, 0   /* 73 RHY sel0 C */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 74 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x0D, 0x00, 0   /* 75 RHY sel0 D */
    .byte   5,    0x00, 0  , 0,    0,    0x0E, 0x00, 0   /* 76 RHY sel0 E */
    .byte   5,    0x00, 0  , 0,    0,    0x0F, 0x00, 0   /* 77 RHY sel0 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 78 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x28, 0x20, 0   /* 79 RHY sel1 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x2F, 0x20, 0   /* 7A RHY sel1 F */
    .byte   5,    0x00, 0  , 0,    0,    0x48, 0x40, 0   /* 7B RHY sel2 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x4F, 0x40, 0   /* 7C RHY sel2 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 7D RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x68, 0x60, 0   /* 7E RHY sel3 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x6F, 0x60, 0   /* 7F RHY sel3 F */
    .byte   5,    0x00, 0  , 0,    0,    0x88, 0x80, 0   /* 80 RHY sel4 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x8F, 0x80, 0   /* 81 RHY sel4 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 82 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0xA8, 0xA0, 0   /* 83 RHY sel5 8 */
    .byte   5,    0x00, 0  , 0,    0,    0xAF, 0xA0, 0   /* 84 RHY sel5 F */
    .byte   5,    0x00, 0  , 0,    0,    0xC8, 0xC0, 0   /* 85 RHY sel6 8 */
    .byte   5,    0x00, 0  , 0,    0,    0xCF, 0xC0, 0   /* 86 RHY sel6 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 87 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0xE8, 0xE0, 0   /* 88 RHY sel7 8 */
    .byte   5,    0x00, 0  , 0,    0,    0xEF, 0xE0, 0   /* 89 RHY sel7 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 8A RHY ref */
    .byte   0,    0xA0, 4  , 0,    3,    0x00, 0x00, 0   /* 8B PCM ref */
    .byte   0,    0xA0, 4  , 0,    3,    0x08, 0x00, 0   /* 8C PCM sel0 8 */
    .byte   0,    0xA0, 4  , 0,    3,    0x0F, 0x00, 0   /* 8D PCM sel0 F */
    .byte   0,    0xA0, 4  , 0,    3,    0x2F, 0x20, 0   /* 8E PCM sel1 F */
    .byte   0,    0xA0, 4  , 0,    3,    0x00, 0x00, 0   /* 8F PCM ref */
    .byte   0,    0xA0, 4  , 0,    3,    0x4F, 0x40, 0   /* 90 PCM sel2 F */
    .byte   0,    0xA0, 4  , 0,    3,    0x6F, 0x60, 0   /* 91 PCM sel3 F */
    .byte   0,    0xA0, 4  , 0,    3,    0x8F, 0x80, 0   /* 92 PCM sel4 F */
    .byte   0,    0xA0, 4  , 0,    3,    0x00, 0x00, 0   /* 93 PCM ref */
    .byte   0,    0xA0, 4  , 0,    3,    0xCF, 0xC0, 0   /* 94 PCM sel6 F */
    .byte   0,    0xA0, 4  , 0,    3,    0xEF, 0xE0, 0   /* 95 PCM sel7 F */
    .byte   0,    0xA0, 4  , 0,    3,    0x00, 0x00, 0   /* 96 PCM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 97 FM ref */
    .byte   0,    0xA0, 4  , 0,    0,    0x00, 0x00, 0   /* 98 SILENCE (zero frames) */
seg_tab2_end:
.endif
.ifdef V3
/* PCMVOL3's run (--defsym V2=1 --defsym V3=1): the rhythm as found, after each candidate enable,
 * then select 000 and the other selects against it. */
seg_tab3:
    /*      kind  vol   strd  shft  ch    pre   post  0       label */
    .byte   0,    0xA0, 16 , 0,    3,    0x00, 0x00, 0   /* 00 MARK 2756Hz */
    .byte   0,    0xA0, 4  , 0,    0,    0x00, 0x00, 0   /* 01 SILENCE (zero frames) */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 02 FM ref */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 03 RHY ref as found */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 04 RHY ref as found */
    .byte   6,    0x03, 0  , 0,    0,    0x00, 0x00, 0   /* 05 ACT 0x2D (prescaler, its reset setting) */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 06 RHY ref after 2D */
    .byte   6,    0x01, 0  , 0,    0,    0x00, 0x00, 0   /* 07 ACT 0x29 <- 80 */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 08 RHY ref after 29 */
    .byte   6,    0x02, 0  , 0,    0,    0x00, 0x00, 0   /* 09 ACT 0xA460 <- 01 (OPNA mode) */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 0A RHY ref after A460 */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 0B RHY ref */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 0C FM ref */
    .byte   5,    0x00, 0  , 0,    0,    0x01, 0x00, 0   /* 0D RHY sel0 1 */
    .byte   5,    0x00, 0  , 0,    0,    0x02, 0x00, 0   /* 0E RHY sel0 2 */
    .byte   5,    0x00, 0  , 0,    0,    0x03, 0x00, 0   /* 0F RHY sel0 3 */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 10 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x04, 0x00, 0   /* 11 RHY sel0 4 */
    .byte   5,    0x00, 0  , 0,    0,    0x05, 0x00, 0   /* 12 RHY sel0 5 */
    .byte   5,    0x00, 0  , 0,    0,    0x06, 0x00, 0   /* 13 RHY sel0 6 */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 14 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x07, 0x00, 0   /* 15 RHY sel0 7 */
    .byte   5,    0x00, 0  , 0,    0,    0x08, 0x00, 0   /* 16 RHY sel0 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x09, 0x00, 0   /* 17 RHY sel0 9 */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 18 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x0A, 0x00, 0   /* 19 RHY sel0 A */
    .byte   5,    0x00, 0  , 0,    0,    0x0B, 0x00, 0   /* 1A RHY sel0 B */
    .byte   5,    0x00, 0  , 0,    0,    0x0C, 0x00, 0   /* 1B RHY sel0 C */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 1C RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x0D, 0x00, 0   /* 1D RHY sel0 D */
    .byte   5,    0x00, 0  , 0,    0,    0x0E, 0x00, 0   /* 1E RHY sel0 E */
    .byte   5,    0x00, 0  , 0,    0,    0x0F, 0x00, 0   /* 1F RHY sel0 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 20 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x0F, 0x00, 0   /* 21 RHY sel0 F down */
    .byte   5,    0x00, 0  , 0,    0,    0x0E, 0x00, 0   /* 22 RHY sel0 E down */
    .byte   5,    0x00, 0  , 0,    0,    0x0D, 0x00, 0   /* 23 RHY sel0 D down */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 24 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x0C, 0x00, 0   /* 25 RHY sel0 C down */
    .byte   5,    0x00, 0  , 0,    0,    0x0B, 0x00, 0   /* 26 RHY sel0 B down */
    .byte   5,    0x00, 0  , 0,    0,    0x0A, 0x00, 0   /* 27 RHY sel0 A down */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 28 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x09, 0x00, 0   /* 29 RHY sel0 9 down */
    .byte   5,    0x00, 0  , 0,    0,    0x08, 0x00, 0   /* 2A RHY sel0 8 down */
    .byte   5,    0x00, 0  , 0,    0,    0x07, 0x00, 0   /* 2B RHY sel0 7 down */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 2C RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x06, 0x00, 0   /* 2D RHY sel0 6 down */
    .byte   5,    0x00, 0  , 0,    0,    0x05, 0x00, 0   /* 2E RHY sel0 5 down */
    .byte   5,    0x00, 0  , 0,    0,    0x04, 0x00, 0   /* 2F RHY sel0 4 down */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 30 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x03, 0x00, 0   /* 31 RHY sel0 3 down */
    .byte   5,    0x00, 0  , 0,    0,    0x02, 0x00, 0   /* 32 RHY sel0 2 down */
    .byte   5,    0x00, 0  , 0,    0,    0x01, 0x00, 0   /* 33 RHY sel0 1 down */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 34 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x28, 0x20, 0   /* 35 RHY sel1 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x2F, 0x20, 0   /* 36 RHY sel1 F */
    .byte   5,    0x00, 0  , 0,    0,    0x48, 0x40, 0   /* 37 RHY sel2 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x4F, 0x40, 0   /* 38 RHY sel2 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 39 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0x68, 0x60, 0   /* 3A RHY sel3 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x6F, 0x60, 0   /* 3B RHY sel3 F */
    .byte   5,    0x00, 0  , 0,    0,    0x88, 0x80, 0   /* 3C RHY sel4 8 */
    .byte   5,    0x00, 0  , 0,    0,    0x8F, 0x80, 0   /* 3D RHY sel4 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 3E RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0xA8, 0xA0, 0   /* 3F RHY sel5 8 */
    .byte   5,    0x00, 0  , 0,    0,    0xAF, 0xA0, 0   /* 40 RHY sel5 F */
    .byte   5,    0x00, 0  , 0,    0,    0xC8, 0xC0, 0   /* 41 RHY sel6 8 */
    .byte   5,    0x00, 0  , 0,    0,    0xCF, 0xC0, 0   /* 42 RHY sel6 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 43 RHY ref */
    .byte   5,    0x00, 0  , 0,    0,    0xE8, 0xE0, 0   /* 44 RHY sel7 8 */
    .byte   5,    0x00, 0  , 0,    0,    0xEF, 0xE0, 0   /* 45 RHY sel7 F */
    .byte   5,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 46 RHY ref */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 47 FM ref */
    .byte   1,    0x00, 0  , 0,    0,    0x08, 0x00, 0   /* 48 FM sel0 8 */
    .byte   1,    0x00, 0  , 0,    0,    0x00, 0x00, 0   /* 49 FM ref */
    .byte   0,    0xA0, 4  , 0,    3,    0x00, 0x00, 0   /* 4A PCM ref */
    .byte   0,    0xA0, 4  , 0,    0,    0x00, 0x00, 0   /* 4B SILENCE (zero frames) */
seg_tab3_end:
.endif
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
