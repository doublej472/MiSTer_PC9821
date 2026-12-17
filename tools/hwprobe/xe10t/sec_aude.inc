/* sec_aude.inc - XE10E.COM: the second line-out session's sections (the unified Xe10 session,
 * tools/hwprobe/xe10t/README.md "XE10E.COM"; todo/audio/pcm86-headroom.md,
 * todo/audio/pcm86-status.md). It is assembled after
 * sec_audl.inc and runs on its script engine (lv_run, lv_script, lv_sec), with the three ops
 * below added under LGE (sec_audl.inc's `.ifdef LGE` hooks; XE10B.COM is assembled without
 * them and stays the binary of the XAUD captures).
 *
 *   XE10E /ONSET /MARK=nn   the PCM started and an FM key-on written back to back, rate 0 and 7
 *   XE10E /PSTOP /MARK=nn   a DC PCM stream (+0x4000, both sides) stopped (0xA468 bit 7), muted
 *                           (0xA46A bit 0) and starved (the feed stopped: an under-run)
 *   XE10E /VSTEP /MARK=nn   0xA466 select 101 and select 000 stepped under a sustained tone
 *   XE10E /HF1 /MARK=nn     the PCM at rate index 1 (33.075 kHz); FM, SSG and PCM at 2-8 kHz
 *   XE10E /LF /MARK=nn      FM at 2-100 Hz; SSG and PCM DC steps (the coupling corners)
 *
 * THE OPS (four bytes, as sec_audl.inc's): LPDC (the PCM as a DC stream: 64 frames of one 16-bit
 * value on the channels of a mask, at a rate index; 0xA466 <- the LATT value), LNOFEED (the feed
 * stops while playback runs: the FIFO drains and under-runs; the row's end stops playback).
 * A row's other ops are sec_audl.inc's (LOUT writes a port and keeps its read-back for rb=).
 *
 * ONSET. FM channel 1 (TL 0, 440.1 Hz) set up, the PCM (stride 10, >> 1) prefilled and started,
 * then the key-on at once: the recording gives the PCM's onset against FM's (ON0 at rate index
 * 0, 44.1 kHz; ON7 at 7, 4.13 kHz), twice each.
 *
 * PSTOP. The DC stream starts at the row start (the step's own onset), then at 3.0 s (m2):
 * PDCST stops playback (0xA468 <- 00, the feed stopped first), PDCMU writes 0xA46A <- 31 (the DAC
 * mute bit, the feed running), PDCUN stops the feed (the FIFO empties in about 0.19 s); each
 * row ends at 6.0 s. Hold or zero, a step or a decay, is read from the recording after m2.
 *
 * VSTEP. VS101: the PCM (689 Hz, >> 1, 0xA466 A0) with 0xA466 <- A4 at 1.0 s (m2), A8 at 2.0 s
 * (m3), A0 at 3.0 s (m4). VS000: FM channel 1 with 0xA466 <- 04, 08, 00 at the same marks.
 * Whether a step is instant or a ramp is read at the marks.
 *
 * HF1. The PCM at rate index 1 at strides 04 10 40 50 60 68 70 (P1Sxx; the XAUD HF set covers
 * indexes 0 and 4-7). FM at 2, 3, 4, 6 kHz (FM02K-FM06K, with HF's FM08K), SSG A at TP 62 42 31
 * 21 16 (about 2.0-7.8 kHz), the PCM at rate index 0 at strides 0C 10 18 24 30 (2.1-8.3 kHz):
 * the second harmonic below 10 kHz.
 *
 * LF. FM channel 1 at block 0/1: 2, 5, 10, 20, 50, 100 Hz (FL002-FL100; 4 s at 2 Hz, 3 s
 * otherwise); SDC: SSG A with register 7 <- 3F (tone and noise off: the channel's DC level) at
 * volume 15 from 0.5 s (m2) to 3.5 s (m3); PDCON: the DC PCM stream for 4 s, stopped normally.
 * The decay after each step is the high-pass corner of that source's path.
 */
    .equ OP_PDC,    12
    .equ OP_NOFEED, 13

    .macro LPDC chm, rate, v
    .byte OP_PDC, ((\chm) << 4) | (\rate)
    .word \v
    .endm
    .macro LNOFEED
    .byte OP_NOFEED, 0, 0, 0
    .endm

nm_onset:   .asciz "ONSET"
nm_pstop:   .asciz "PSTOP"
nm_vstep:   .asciz "VSTEP"
nm_hf1:     .asciz "HF1"
nm_lf:      .asciz "LF"
tc_onset:   .asciz "OPNA FM ch1; -86 PCM 0xA466 0xA468 0xA46A 0xA46C; IMR_S bit 4"
tc_pstop:   .asciz "-86 PCM 0xA466 0xA468 (stop) 0xA46A (31: mute) 0xA46C; IMR_S bit 4"
tc_vstep:   .asciz "0xA466 A0 A4 A8 (select 101), 00 04 08 (select 000); OPNA FM ch1; -86 PCM; IMR_S bit 4"

/* ======================================================================== the ops */
/* ue_op: AL = op (>= OP_UE0), SI = the op */
ue_op:
    cmp     al, OP_PDC
    jne     1f
    mov     al, byte ptr [si+1]
    mov     ah, al
    and     al, 7
    mov     byte ptr [lv_rate], al
    shr     ah, 4
    mov     byte ptr [lv_chm], ah
    mov     ax, word ptr [si+2]
    mov     word ptr [ue_dcv], ax
    mov     byte ptr [lv_str], 0
    mov     byte ptr [lv_sh], 0
    mov     byte ptr [ue_dc], 1
    call    lv_pstart
    ret
1:  cmp     al, OP_NOFEED
    jne     2f
    mov     byte ptr [lv_pon], 0
    mov     byte ptr [ue_nf], 1
2:  ret

/* ue_dcfill: (lv_pstart, after lv_build) a DC row: pf_buf <- 64 frames of [ue_dcv] on [lv_chm] */
ue_dcfill:
    cmp     byte ptr [ue_dc], 0
    je      9f
    pushad
    xor     di, di
1:  xor     dx, dx
    test    byte ptr [lv_chm], 1
    jz      2f
    mov     dx, word ptr [ue_dcv]
2:  mov     byte ptr [pf_buf + di], dh
    mov     byte ptr [pf_buf + di + 1], dl
    xor     dx, dx
    test    byte ptr [lv_chm], 2
    jz      3f
    mov     dx, word ptr [ue_dcv]
3:  mov     byte ptr [pf_buf + di + 2], dh
    mov     byte ptr [pf_buf + di + 3], dl
    add     di, 4
    cmp     di, 256
    jb      1b
    popad
9:  ret

/* ue_rowend: (lv_run, after the row's script) a starved row's playback stopped; DC mode off */
ue_rowend:
    mov     byte ptr [ue_dc], 0
    cmp     byte ptr [ue_nf], 0
    je      1f
    mov     byte ptr [ue_nf], 0
    call    lv_pstop
1:  ret

sec_onset:
    mov     si, offset nm_onset
    mov     bx, offset ue_tabo
    jmp     lv_sec
sec_pstop:
    mov     si, offset nm_pstop
    mov     bx, offset ue_tabp
    jmp     lv_sec
sec_vstep:
    mov     si, offset nm_vstep
    mov     bx, offset ue_tabv
    jmp     lv_sec
sec_hf1:
    mov     si, offset nm_hf1
    mov     bx, offset ue_tabh
    jmp     lv_sec
sec_lf:
    mov     si, offset nm_lf
    mov     bx, offset ue_tabl
    jmp     lv_sec

/* ======================================================================== the scripts */
    .macro ONS name, rate
ue_\name:
    OPSUB ev_fmbase
    FMCH OP_W, 0
    LATT 0xA0
    LPCM 0x10, 1, 3, \rate
    KON
    OPMK 0
    OPAT 1000
    KOFF
    LPSTOP
    OPMK 1
    OPAT 1050
    OPEND
    .endm
    ONS on0, 0
    ONS on7, 7

/* the DC stream, then at 3.0 s: k = 0 stop, 1 mute, 2 starve */
    .macro PDCS name, k
ue_\name:
    LATT 0xA0
    LPDC 3, 0, 0x4000
    OPMK 0
    OPAT 3000
    .if \k == 0
    LNOFEED
    LOUT AU_CTL, 0x00
    .endif
    .if \k == 1
    LOUT AU_DAC, 0x31
    .endif
    .if \k == 2
    LNOFEED
    .endif
    OPMK 2
    OPAT 6000
    LPSTOP
    OPMK 1
    OPAT 6050
    OPEND
    .endm
    PDCS pdcst, 0
    PDCS pdcmu, 1
    PDCS pdcun, 2

ue_vs101:
    LATT 0xA0
    LPCM 4, 1, 3, 0
    OPMK 0
    OPAT 1000
    LOUT AU_ST, 0xA4
    OPMK 2
    OPAT 2000
    LOUT AU_ST, 0xA8
    OPMK 3
    OPAT 3000
    LOUT AU_ST, 0xA0
    OPMK 4
    OPAT 4000
    LPSTOP
    OPMK 1
    OPAT 4050
    OPEND
ue_vs000:
    OPSUB ev_fmbase
    FMCH OP_W, 0
    KON
    OPMK 0
    OPAT 1000
    LOUT AU_ST, 0x04
    OPMK 2
    OPAT 2000
    LOUT AU_ST, 0x08
    OPMK 3
    OPAT 3000
    LOUT AU_ST, 0x00
    OPMK 4
    OPAT 4000
    KOFF
    OPMK 1
    OPAT 4050
    OPEND

/* HF1: the PCM at a stride and rate (sec_audl.inc's PCMH shape), FM and SSG tones */
    .macro PCMU name, str, rate
ue_\name:
    LATT 0xA0
    LPCM \str, 0, 3, \rate
    OPMK 0
    OPAT 1000
    LPSTOP
    OPMK 1
    OPAT 1050
    OPEND
    .endm
    PCMU p1s04, 0x04, 1
    PCMU p1s10, 0x10, 1
    PCMU p1s40, 0x40, 1
    PCMU p1s50, 0x50, 1
    PCMU p1s60, 0x60, 1
    PCMU p1s68, 0x68, 1
    PCMU p1s70, 0x70, 1
    PCMU p0s0c, 0x0C, 0
    PCMU p0s18, 0x18, 0
    PCMU p0s24, 0x24, 0
    PCMU p0s30, 0x30, 0
    .macro FMU name, mul, blk, fn, ms=1000
ue_\name:
    OPSUB ev_fmbase
    FMCH OP_W, 0, \blk, \fn, 0, \mul
    KON
    OPMK 0
    OPAT \ms
    KOFF
    OPMK 1
    OPAT (\ms) + 50
    OPEND
    .endm
    FMU fm02k, 1, 6, 1182
    FMU fm03k, 1, 6, 1772
    FMU fm04k, 1, 7, 1182
    FMU fm06k, 1, 7, 1772
/* LF: block 0 F-NUM n is n x 0.02645 Hz (FMCH's 440.1 Hz at block 4 F-NUM 1040) */
    FMU fl002, 1, 0, 76, 4000
    FMU fl005, 1, 0, 189, 3000
    FMU fl010, 1, 0, 378, 3000
    FMU fl020, 1, 0, 756, 3000
    FMU fl050, 1, 0, 1890, 3000
    FMU fl100, 1, 1, 1890, 3000
    .macro SSGU name, tp
ue_\name:
    OPW 0x00, (\tp)&0xFF
    OPW 0x01, (\tp)>>8
    OPW 0x07, 0x3E
    OPW 0x08, 15
    OPMK 0
    OPAT 1000
    OPW 0x08, 0x00
    OPMK 1
    OPAT 1050
    OPEND
    .endm
    SSGU st062, 62
    SSGU st042, 42
    SSGU st031, 31
    SSGU st021, 21
    SSGU st016, 16
ue_sdc:
    OPW 0x07, 0x3F
    OPW 0x08, 0x00
    OPMK 0
    OPAT 500
    OPW 0x08, 15
    OPMK 2
    OPAT 3500
    OPW 0x08, 0x00
    OPMK 3
    OPAT 6500
    OPMK 1
    OPAT 6550
    OPEND
ue_pdcon:
    LATT 0xA0
    LPDC 3, 0, 0x4000
    OPMK 0
    OPAT 4000
    LPSTOP
    OPMK 1
    OPAT 7000
    OPEND

/* ======================================================================== the row tables */
ue_tabo:
    EVSEG REF, lv_ref
    EVSEG ON0, ue_on0
    EVSEG ON7, ue_on7
    EVSEG REF, lv_ref
    EVSEG ON0, ue_on0
    EVSEG ON7, ue_on7
    .word 0
ue_tabp:
    EVSEG REF, lv_ref
    EVSEG PDCST, ue_pdcst
    EVSEG PDCMU, ue_pdcmu
    EVSEG PDCUN, ue_pdcun
    EVSEG REF, lv_ref
    .word 0
ue_tabv:
    EVSEG REF, lv_ref
    EVSEG VS101, ue_vs101
    EVSEG VS000, ue_vs000
    EVSEG REF, lv_ref
    .word 0
ue_tabh:
    EVSEG REF, lv_ref
    EVSEG P1S04, ue_p1s04
    EVSEG P1S10, ue_p1s10
    EVSEG P1S40, ue_p1s40
    EVSEG P1S50, ue_p1s50
    EVSEG P1S60, ue_p1s60
    EVSEG P1S68, ue_p1s68
    EVSEG P1S70, ue_p1s70
    EVSEG REF, lv_ref
    EVSEG FM02K, ue_fm02k
    EVSEG FM03K, ue_fm03k
    EVSEG FM04K, ue_fm04k
    EVSEG FM06K, ue_fm06k
    EVSEG FM08K, lv_fm08k
    EVSEG REF, lv_ref
    EVSEG ST062, ue_st062
    EVSEG ST042, ue_st042
    EVSEG ST031, ue_st031
    EVSEG ST021, ue_st021
    EVSEG ST016, ue_st016
    EVSEG REF, lv_ref
    EVSEG P0S0C, ue_p0s0c
    EVSEG P0S10, lv_p0s10
    EVSEG P0S18, ue_p0s18
    EVSEG P0S24, ue_p0s24
    EVSEG P0S30, ue_p0s30
    EVSEG REF, lv_ref
    .word 0
ue_tabl:
    EVSEG REF, lv_ref
    EVSEG FL002, ue_fl002
    EVSEG FL005, ue_fl005
    EVSEG FL010, ue_fl010
    EVSEG FL020, ue_fl020
    EVSEG FL050, ue_fl050
    EVSEG FL100, ue_fl100
    EVSEG REF, lv_ref
    EVSEG SDC, ue_sdc
    EVSEG PDCON, ue_pdcon
    EVSEG REF, lv_ref
    .word 0

ue_dcv:     .word 0
ue_dc:      .byte 0
ue_nf:      .byte 0
