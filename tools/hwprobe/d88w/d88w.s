/* d88w.s - write a D88 floppy image onto a real 2HD disk through the PC-98 DISK BIOS (INT 1Bh):
 * format every track with the image's own sector IDs in the image's physical order, write it,
 * read it back and compare. Unattended: no questions.
 *
 *   D88W image.d88 [daua] [/V] [/L:logfile] [/FORCE] [/CB] [/MARK]
 *     daua  the BIOS device code in hex, 90-93 (default 90: the first drive of the 1 MB
 *           interface). Anything else is refused, so a hard disk can never be named.
 *     /V    verify only: read every track and compare it with the image; nothing is written.
 *     /L:   the log file (default A:\DOSRUN\OUT\D88W.LOG); a log that cannot be created is
 *           reported and the run goes on with the screen only.
 *     /FORCE  write a disk whose C0 H0 R1 lacks the scratch marker (below).
 *     /CB   C0 H0 R1's first byte becomes CB (a far return) on the disk and in the verify.
 *     /MARK C0 H0 R1 starts with the scratch marker (CB first), so the disk stays writable.
 *   ERRORLEVEL: 0 every track verified, 1 a disk error or a mismatch, 2 bad arguments or an
 *   image this tool cannot reproduce exactly, 3 a DA/UA that is not a 1 MB floppy unit,
 *   4 the disk in the unit is not a scratch disk (no /FORCE).
 *
 * THE SCRATCH MARKER (tools/hwprobe/xe10auto/mkscratch.py): C0 H0 R1 starts with CB, its own
 * C, H, R, N, then "XE10NSCRATCH" (17 bytes). Before it writes, D88W reads C0 H0 R1 in MFM with
 * N = 3, 2, 1, 0 and writes only when the first sector it reads carries the marker.
 * CB first: the BIOS loads C0 H0 R1 and jumps to its first byte, and takes a return as "boot
 * the next device" (tools/hwprobe/xe10kit1/mkkit1.py), so the disk can stay in the drive.
 *
 * THE D88 LAYOUT (NP2kai fdd/d88head.h, read by diskimage/fd/fdd_d88.c): a 0x2B0-byte header,
 * media type at 0x1B (0x20 = 2HD), 164 LE32 track offsets at 0x20, track index = C * 2 + H.
 * A track is a run of 16-byte sector headers (c, h, r, n, sectors LE16, mfm_flg, del_flg, stat,
 * reserved[5], size LE16), each followed by its data. mfm_flg 0x40 is FM (single density).
 *
 * THE BIOS (PC-9800 Technical Data Book BIOS-hen, ASCII 1992, ch. 8 DISK BIOS):
 *   p.230  AH bits: D7 MT, D6 MF (1 = MFM), D5 RT (0 = the BIOS retries 8 times), D4 SEEK.
 *   p.231  AL = DA/UA; 9xh = the 1 MB interface, unit in bits 1-0.
 *   p.238  READ DATA AH=06h: BX = DTL (bytes), CL = C, DH = H, DL = R, CH = N, ES:BP = buffer.
 *          The BIOS checks the DMA 64 KiB boundary and returns AH = 20h if it is crossed.
 *   p.242  WRITE DATA AH=05h: the same registers.
 *   p.244  RECALIBRATE AH=07h.  p.251 SENSE AH=04h.
 *   p.245-246 FORMAT TRACK AH=0Dh: BX = DTL (the ID buffer length, at least 4 x SC), CH = N,
 *          CL = C (with SEEK), DH = H, DL = the data fill byte, ES:BP = C,H,R,N per sector in
 *          the order written (sector sequence and interleave are the caller's). SC and GPL come
 *          from the BIOS's table: MFM N=1 SC 1Ah, N=2 0Fh, N=3 08h; FM N=0 1Ah, N=1 0Fh, N=2 08h.
 *   NP2kai bios/bios1b.c models the same: fdd_operate case 0x0d reads fdc.sc = the table entry
 *   (fdfmt_biospara, bios/fdfmt.h fdfmt2hd) IDs from ES:BP; case 0x05 returns 0x20 when
 *   `(addr & 0xffff) > ((addr + size - 1) & 0xffff)`; bios0x1b sets CF when AH >= 20h.
 * AH status codes (ReactOS freeldr pc98disk.c DiskGetErrorCodeString): 20h DMA boundary,
 * 40h bad device, 60h not ready, 70h write protected, A0h/B0h CRC, C0h no sector, E0h no ID.
 */
    .code16
    .intel_syntax noprefix
    .section .text
    .global _start

    .set SLOT0, 0x4000
    .set SLOTSZ, 0x2000
    .set NSLOT, 5
    .set MAXDATA, 0x2000
    .set MAXSEC, 64
    .set D88HDR, 0x2B0
    .set NTRK, 164
    .set LOGBUFSZ, 512

_start:
    mov     ax, cs
    mov     ds, ax
    mov     es, ax
    cld
    call    parse_args
    mov     byte ptr [argbad], 0
    jnc     1f
    mov     byte ptr [argbad], 1
1:  call    log_open
    mov     si, offset msg_banner
    call    puts
    cmp     word ptr [logh], 0
    jne     2f
    mov     si, offset msg_nolog
    call    puts
    mov     si, offset logname
    call    puts
    call    crlf
2:  cmp     byte ptr [argbad], 0
    je      3f
    mov     si, offset msg_usage
    call    puts
    mov     al, 2
    jmp     exit
3:  /* the floppy-only guard */
    mov     al, [da]
    and     al, 0xFC
    cmp     al, 0x90
    je      4f
    mov     si, offset msg_notfd
    call    puts
    mov     al, [da]
    call    puthex8
    mov     si, offset msg_notfd2
    call    puts
    mov     al, 3
    jmp     exit
4:  call    pick_slots
    jnc     5f
    mov     si, offset msg_badslots
    call    puts
    mov     al, 2
    jmp     exit
5:  call    open_image
    jnc     6f
    jmp     image_bad
6:
    /* pass 1: every track is checked before the disk is touched */
    mov     word ptr [trk], 0
7:  mov     ax, [trk]
    cmp     ax, [ntracks]
    jae     8f
    call    load_track
    jnc     9f
    jmp     track_bad
9:  cmp     word ptr [trk], 0
    jne     10f
    call    print_order
10: inc     word ptr [trk]
    jmp     7b
8:  mov     si, offset msg_img
    call    puts
    mov     si, offset fname
    call    puts
    mov     si, offset msg_imgok
    call    puts
    mov     ax, [ntracks]
    call    putdec
    mov     si, offset msg_drive
    call    puts
    mov     al, [da]
    call    puthex8
    mov     si, offset msg_mode_fwv
    cmp     byte ptr [opt_v], 0
    je      11f
    mov     si, offset msg_mode_v
11: call    puts

    /* SENSE, then RECALIBRATE */
    mov     ah, 0x04
    mov     al, [da]
    call    int1b
    pushf
    mov     [bios_ah], ah
    mov     si, offset msg_sense
    call    puts
    mov     al, [bios_ah]
    call    puthex8
    call    ah_name
    call    crlf
    popf
    jnc     12f
    mov     al, [bios_ah]
    and     al, 0xF0
    cmp     al, 0x60
    je      13f
    cmp     al, 0x40
    jne     12f
13: mov     si, offset msg_notready
    call    puts
    mov     al, 1
    jmp     exit
12: mov     ah, 0x07
    mov     al, [da]
    call    int1b
    mov     [bios_ah], ah
    mov     si, offset msg_recal
    call    puts
    mov     al, [bios_ah]
    call    puthex8
    call    crlf
    call    log_sync
    cmp     byte ptr [opt_v], 0
    jne     14f
    call    check_scratch
    jnc     14f
    cmp     byte ptr [opt_force], 0
    jne     15f
    mov     si, offset msg_noscr
    call    puts
    mov     al, 4
    jmp     exit
15: mov     si, offset msg_forced
    call    puts
14:

    /* pass 2: the track loop */
    mov     word ptr [trk], 0
trk_loop:
    mov     ax, [trk]
    cmp     ax, [ntracks]
    jb      1f
    jmp     all_done
1:  call    load_track
    jnc     2f
    jmp     track_bad
2:  cmp     word ptr [trk], 0
    jne     22f
    call    patch_r1
22: mov     dl, 'T'
    call    putc
    mov     ax, [trk]
    call    putdec3
    mov     si, offset msg_c
    call    puts
    mov     al, [t_c]
    xor     ah, ah
    call    putdec2
    mov     si, offset msg_h
    call    puts
    mov     dl, [t_h]
    add     dl, '0'
    call    putc
    mov     si, offset msg_mfm
    cmp     byte ptr [t_mfbit], 0
    jne     3f
    mov     si, offset msg_fm
3:  call    puts
    mov     al, [t_ns]
    xor     ah, ah
    call    putdec
    mov     dl, 'x'
    call    putc
    mov     ax, [t_secsz]
    call    putdec
    mov     dl, ' '
    call    putc
    mov     byte ptr [tries], 0
attempt:
    inc     byte ptr [tries]
    cmp     byte ptr [opt_v], 0
    jne     do_read
    /* FORMAT: the ID list in physical order, copied into a DMA-safe slot */
    mov     si, offset idlist
    mov     di, [bufr]
    mov     cl, [t_ns]
    xor     ch, ch
    shl     cx, 2
    mov     [t_idlen], cx
    rep     movsb
    mov     ah, 0x0D | 0x10
    or      ah, [t_mfbit]
    mov     al, [da]
    mov     bx, [t_idlen]
    mov     ch, [t_n]
    mov     cl, [t_c]
    mov     dh, [t_h]
    mov     dl, 0xE5
    mov     bp, [bufr]
    call    int1b
    mov     byte ptr [op], 'F'
    call    bios_ok
    jc      failed
    /* WRITE DATA, R = 1..nsec in one call */
    mov     ah, 0x05 | 0x10
    or      ah, [t_mfbit]
    mov     al, [da]
    mov     bx, [t_len]
    mov     ch, [t_n]
    mov     cl, [t_c]
    mov     dh, [t_h]
    mov     dl, 1
    mov     bp, [bufw]
    call    int1b
    mov     byte ptr [op], 'W'
    call    bios_ok
    jc      failed
do_read:
    mov     di, [bufr]
    mov     cx, [t_len]
    mov     al, 0x5A
    rep     stosb
    mov     ah, 0x06 | 0x10
    or      ah, [t_mfbit]
    mov     al, [da]
    mov     bx, [t_len]
    mov     ch, [t_n]
    mov     cl, [t_c]
    mov     dh, [t_h]
    mov     dl, 1
    mov     bp, [bufr]
    call    int1b
    mov     byte ptr [op], 'R'
    call    bios_ok
    jc      failed
    mov     si, [bufw]
    mov     di, [bufr]
    mov     cx, [t_len]
    repe    cmpsb
    je      track_ok
    dec     si
    sub     si, [bufw]
    mov     [diffoff], si
    mov     byte ptr [op], 'V'
    mov     byte ptr [bios_ah], 0
    jmp     failed
track_ok:
    mov     si, offset msg_ok
    call    puts
    cmp     byte ptr [tries], 1
    je      1f
    mov     si, offset msg_aftertry
    call    puts
    mov     al, [tries]
    xor     ah, ah
    call    putdec
    mov     dl, ')'
    call    putc
1:  call    crlf
    call    log_sync
    inc     word ptr [trk]
    jmp     trk_loop

failed:
    mov     dl, '['
    call    putc
    mov     si, offset msg_opF
    cmp     byte ptr [op], 'F'
    je      1f
    mov     si, offset msg_opW
    cmp     byte ptr [op], 'W'
    je      1f
    mov     si, offset msg_opR
    cmp     byte ptr [op], 'R'
    je      1f
    mov     si, offset msg_opV
1:  call    puts
    cmp     byte ptr [op], 'V'
    jne     2f
    mov     ax, [diffoff]
    call    puthex16
    mov     si, offset msg_sector
    call    puts
    mov     ax, [diffoff]
    xor     dx, dx
    div     word ptr [t_secsz]
    inc     ax
    call    putdec
    jmp     3f
2:  mov     si, offset msg_ah
    call    puts
    mov     al, [bios_ah]
    call    puthex8
    call    ah_name
3:  mov     si, offset msg_rb
    call    puts
    /* no retry helps a protected disk, a missing disk or a bad device */
    mov     al, [bios_ah]
    and     al, 0xF0
    cmp     byte ptr [op], 'V'
    je      4f
    cmp     al, 0x70
    je      give_up
    cmp     al, 0x60
    je      give_up
    cmp     al, 0x40
    je      give_up
4:  cmp     byte ptr [tries], 3
    jae     give_up
    mov     ah, 0x07
    mov     al, [da]
    call    int1b
    jmp     attempt
give_up:
    call    crlf
    mov     si, offset msg_stop
    call    puts
    mov     ax, [trk]
    call    putdec
    mov     si, offset msg_c
    call    puts
    mov     al, [t_c]
    xor     ah, ah
    call    putdec
    mov     si, offset msg_h
    call    puts
    mov     dl, [t_h]
    add     dl, '0'
    call    putc
    mov     si, offset msg_stop2
    call    puts
    mov     al, 1
    jmp     exit

all_done:
    mov     si, offset msg_done
    cmp     byte ptr [opt_v], 0
    je      1f
    mov     si, offset msg_done_v
1:  call    puts
    mov     ax, [ntracks]
    call    putdec
    mov     si, offset msg_done2
    call    puts
    mov     al, 0
    jmp     exit

image_bad:
    /* SI = the reason */
    push    si
    mov     si, offset msg_rejimg
    call    puts
    pop     si
    call    puts
    call    crlf
    mov     al, 2
    jmp     exit

track_bad:
    /* SI = the reason, [secidx] = the sector's position in the track */
    push    si
    mov     si, offset msg_rejimg
    call    puts
    mov     si, offset msg_track
    call    puts
    mov     ax, [trk]
    call    putdec
    mov     si, offset msg_c
    call    puts
    mov     ax, [trk]
    shr     ax, 1
    call    putdec
    mov     si, offset msg_h
    call    puts
    mov     dl, byte ptr [trk]
    and     dl, 1
    add     dl, '0'
    call    putc
    mov     si, offset msg_secpos
    call    puts
    mov     ax, [secidx]
    inc     ax
    call    putdec
    mov     si, offset msg_colon
    call    puts
    pop     si
    call    puts
    call    crlf
    mov     al, 2
    jmp     exit

/* exit with code AL: the END line, the log closed, the image closed */
exit:
    mov     [rc], al
    mov     si, offset msg_end
    call    puts
    mov     al, [rc]
    xor     ah, ah
    call    putdec
    call    crlf
    call    log_flush
    mov     bx, [logh]
    test    bx, bx
    jz      1f
    mov     ah, 0x3E
    int     0x21
1:  mov     bx, [fh]
    test    bx, bx
    jz      2f
    mov     ah, 0x3E
    int     0x21
2:  mov     al, [rc]
    mov     ah, 0x4C
    int     0x21

/* ---- the image ---- */

/* open_image: open fname, read the header and the track table, set ntracks.
 * CF with SI = the reason. */
open_image:
    mov     ax, 0x3D00
    mov     dx, offset fname
    int     0x21
    mov     si, offset e_open
    jc      9f
    mov     [fh], ax
    mov     cx, 0x20
    mov     dx, offset hdr
    call    fread
    mov     si, offset e_short
    jc      9f
    mov     si, offset e_media
    cmp     byte ptr [hdr + 0x1B], 0x20
    jne     9f
    mov     cx, NTRK * 4
    mov     dx, offset trackp
    call    fread
    mov     si, offset e_short
    jc      9f
    /* ntracks = the last present track + 1 */
    mov     cx, NTRK
1:  mov     bx, cx
    dec     bx
    shl     bx, 2
    mov     ax, [trackp + bx]
    or      ax, [trackp + bx + 2]
    jnz     2f
    loop    1b
    mov     si, offset e_empty
    jmp     9f
2:  mov     [ntracks], cx
    clc
    ret
9:  stc
    ret

/* load_track: track [trk] into t_*, idlist (physical order) and [bufw] (data in R order).
 * CF with SI = the reason and [secidx] = the sector's position. */
load_track:
    mov     word ptr [secidx], 0
    mov     bx, [trk]
    shl     bx, 2
    mov     dx, [trackp + bx]
    mov     cx, [trackp + bx + 2]
    mov     si, offset e_gap
    mov     ax, dx
    or      ax, cx
    jnz     1f
    jmp     lt_fail
1:  mov     si, offset e_off
    test    cx, cx
    jnz     2f
    cmp     dx, D88HDR
    jae     2f
    jmp     lt_fail
2:  mov     ax, 0x4200
    mov     bx, [fh]
    int     0x21
    jnc     3f
    jmp     lt_fail
3:  mov     ax, [trk]
    mov     ah, al
    and     ah, 1
    mov     [t_h], ah
    mov     ax, [trk]
    shr     ax, 1
    mov     [t_c], al
    mov     di, offset seen
    mov     cx, MAXSEC + 1
    xor     al, al
    rep     stosb
lt_sec:
    mov     cx, 16
    mov     dx, offset shdr
    call    fread
    mov     si, offset e_trunc
    jnc     1f
    jmp     lt_fail
1:  cmp     word ptr [secidx], 0
    je      2f
    jmp     lt_chk
2:  /* the first sector gives the track's geometry */
    mov     ax, [shdr + 4]
    mov     si, offset e_nsec
    test    ax, ax
    jnz     3f
    jmp     lt_fail
3:  cmp     ax, MAXSEC
    jbe     4f
    jmp     lt_fail
4:  mov     [t_ns], al
    mov     al, [shdr + 3]
    mov     si, offset e_n
    cmp     al, 3
    jbe     5f
    jmp     lt_fail
5:  mov     [t_n], al
    mov     al, [shdr + 6]
    mov     [t_mf], al
    mov     ah, 0x40
    test    al, al
    jz      6f
    mov     ah, 0
    mov     si, offset e_dens
    cmp     al, 0x40
    je      6f
    jmp     lt_fail
6:  mov     [t_mfbit], ah
    mov     cl, [t_n]
    mov     ax, 128
    shl     ax, cl
    mov     [t_secsz], ax
    mov     cl, [t_ns]
    xor     ch, ch
    mul     cx
    mov     si, offset e_big
    test    dx, dx
    jz      7f
    jmp     lt_fail
7:  cmp     ax, MAXDATA
    jbe     8f
    jmp     lt_fail
8:  mov     [t_len], ax
    call    bios_sc
    mov     si, offset e_sc
    cmp     al, [t_ns]
    je      lt_chk
    jmp     lt_fail
lt_chk:
    mov     si, offset e_cnt
    mov     al, [t_ns]
    xor     ah, ah
    cmp     ax, [shdr + 4]
    jne     lt_fail
    mov     si, offset e_c
    mov     al, [shdr + 0]
    cmp     al, [t_c]
    jne     lt_fail
    mov     si, offset e_h
    mov     al, [shdr + 1]
    cmp     al, [t_h]
    jne     lt_fail
    mov     si, offset e_nmix
    mov     al, [shdr + 3]
    cmp     al, [t_n]
    jne     lt_fail
    mov     si, offset e_dmix
    mov     al, [shdr + 6]
    cmp     al, [t_mf]
    jne     lt_fail
    mov     si, offset e_del
    cmp     byte ptr [shdr + 7], 0
    jne     lt_fail
    mov     si, offset e_stat
    cmp     byte ptr [shdr + 8], 0
    jne     lt_fail
    mov     si, offset e_size
    mov     ax, [shdr + 14]
    cmp     ax, [t_secsz]
    jne     lt_fail
    mov     si, offset e_r
    mov     al, [shdr + 2]
    test    al, al
    jz      lt_fail
    cmp     al, [t_ns]
    ja      lt_fail
    mov     bl, al
    xor     bh, bh
    mov     si, offset e_dup
    cmp     byte ptr [seen + bx], 0
    jne     lt_fail
    mov     byte ptr [seen + bx], 1
    /* the ID, in file (physical) order */
    mov     di, [secidx]
    shl     di, 2
    add     di, offset idlist
    mov     ax, [shdr + 0]
    mov     [di], ax
    mov     ax, [shdr + 2]
    mov     [di + 2], ax
    /* the data, at (R - 1) * size */
    mov     ax, bx
    dec     ax
    mul     word ptr [t_secsz]
    add     ax, [bufw]
    mov     dx, ax
    mov     cx, [t_secsz]
    call    fread
    mov     si, offset e_trunc
    jc      lt_fail
    inc     word ptr [secidx]
    mov     al, [t_ns]
    xor     ah, ah
    cmp     [secidx], ax
    jae     1f
    jmp     lt_sec
1:  clc
    ret
lt_fail:
    stc
    ret

/* bios_sc: AL = the BIOS FORMAT table's sectors per track for t_n and t_mfbit (0 = none) */
bios_sc:
    mov     bl, [t_n]
    xor     bh, bh
    cmp     byte ptr [t_mfbit], 0
    je      1f
    mov     al, [sc_mfm + bx]
    ret
1:  mov     al, [sc_fm + bx]
    ret

/* print_order: "order: R,R,..." of the loaded track's idlist */
print_order:
    mov     si, offset msg_order
    call    puts
    xor     bx, bx
1:  mov     al, [t_ns]
    xor     ah, ah
    cmp     bx, ax
    jae     3f
    test    bx, bx
    jz      2f
    mov     dl, ','
    call    putc
2:  mov     di, bx
    shl     di, 2
    mov     al, [idlist + di + 2]
    xor     ah, ah
    call    putdec
    inc     bx
    jmp     1b
3:  call    crlf
    ret

/* fread: CX bytes from [fh] into DS:DX; CF unless exactly CX were read. */
fread:
    push    bx
    push    cx
    mov     bx, [fh]
    mov     ah, 0x3F
    int     0x21
    pop     cx
    pop     bx
    jc      1f
    cmp     ax, cx
    jne     1f
    clc
    ret
1:  stc
    ret

/* pick_slots: [bufw], [bufr] = the first two 8 KiB slots whose physical span does not cross
 * a 64 KiB boundary. CF if the program's memory is too small. */
pick_slots:
    mov     ax, offset code_end
    cmp     ax, SLOT0
    ja      4f
    mov     ax, [0x02]
    mov     bx, cs
    sub     ax, bx
    cmp     ax, 0x1000
    jb      4f
    mov     word ptr [bufw], 0
    mov     word ptr [bufr], 0
    mov     di, SLOT0
    mov     cx, NSLOT
1:  mov     ax, cs
    shl     ax, 4
    add     ax, di
    add     ax, SLOTSZ - 1
    jc      3f
    cmp     word ptr [bufw], 0
    jne     2f
    mov     [bufw], di
    jmp     3f
2:  cmp     word ptr [bufr], 0
    jne     3f
    mov     [bufr], di
3:  add     di, SLOTSZ
    loop    1b
    cmp     word ptr [bufr], 0
    je      4f
    clc
    ret
4:  stc
    ret

/* patch_r1: /CB or /MARK on C0 H0 R1, which load_track put at [bufw] */
patch_r1:
    mov     di, [bufw]
    cmp     byte ptr [opt_mark], 0
    je      1f
    mov     byte ptr [di + 1], 0
    mov     byte ptr [di + 2], 0
    mov     byte ptr [di + 3], 1
    mov     al, [t_n]
    mov     [di + 4], al
    push    di
    add     di, 5
    mov     si, offset scr_mark
    mov     cx, 12
    rep     movsb
    pop     di
    jmp     2f
1:  cmp     byte ptr [opt_cb], 0
    je      3f
2:  mov     byte ptr [di], 0xCB
3:  ret

/* check_scratch: read C0 H0 R1 (MFM, N = 3..0, the first that reads) and print what it holds.
 * CF unless it starts with CB, 00 00 01 N and "XE10NSCRATCH". */
check_scratch:
    mov     si, offset msg_scr
    call    puts
    mov     byte ptr [scr_n], 3
1:  mov     di, [bufr]
    mov     cx, 1024
    xor     al, al
    rep     stosb
    mov     cl, [scr_n]
    mov     bx, 128
    shl     bx, cl
    mov     ah, 0x06 | 0x10 | 0x40
    mov     al, [da]
    mov     ch, [scr_n]
    xor     cl, cl
    xor     dh, dh
    mov     dl, 1
    mov     bp, [bufr]
    call    int1b
    call    bios_ok
    jnc     3f
    cmp     byte ptr [scr_n], 0
    je      2f
    dec     byte ptr [scr_n]
    jmp     1b
2:  mov     si, offset msg_scr_unread
    call    puts
    mov     al, [bios_ah]
    call    puthex8
    call    ah_name
    call    crlf
    stc
    ret
3:  mov     si, offset msg_scr_n
    call    puts
    mov     al, [scr_n]
    add     al, '0'
    mov     dl, al
    call    putc
    mov     si, [bufr]
    cmp     byte ptr [si], 0xCB
    jne     5f
    cmp     word ptr [si + 1], 0
    jne     5f
    cmp     byte ptr [si + 3], 1
    jne     5f
    mov     al, [scr_n]
    cmp     [si + 4], al
    jne     5f
    add     si, 5
    mov     di, offset scr_mark
    mov     cx, 12
    repe    cmpsb
    jne     5f
    mov     si, offset msg_scr_ok
    call    puts
    clc
    ret
5:  mov     si, offset msg_scr_no
    call    puts
    stc
    ret

/* opt_word: DI = an upper-case keyword; ZF and SI past it when [SI+1..] spells it, case ignored,
 * up to a blank, '/' or the end */
opt_word:
    push    si
    inc     si
1:  mov     al, [di]
    test    al, al
    jz      2f
    mov     ah, [si]
    cmp     ah, 'a'
    jb      11f
    cmp     ah, 'z'
    ja      11f
    sub     ah, 0x20
11: cmp     ah, al
    jne     3f
    inc     si
    inc     di
    jmp     1b
2:  mov     al, [si]
    cmp     al, ' '
    jbe     4f
    cmp     al, '/'
    jne     3f
4:  add     sp, 2
    cmp     al, al
    ret
3:  pop     si
    or      al, 1                       /* ZF = 0 (AL's value is not used) */
    ret

/* ---- the command line ---- */

parse_args:
    mov     si, 0x81
    mov     cl, [0x80]
    xor     ch, ch
    mov     bx, si
    add     bx, cx
    mov     byte ptr [bx], 0
    xor     dx, dx                  /* DL = positional arguments seen */
pa_next:
    call    skip_blanks
    mov     al, [si]
    test    al, al
    jz      pa_end
    cmp     al, 0x0D
    je      pa_end
    cmp     al, '/'
    je      pa_opt
    cmp     dl, 0
    je      pa_file
    cmp     dl, 1
    jne     pa_bad
    /* the DA/UA: one or two hex digits, an optional H */
    xor     bx, bx
    mov     cx, 2
1:  mov     al, [si]
    call    hexdig
    jc      2f
    shl     bl, 4
    or      bl, al
    inc     bh
    inc     si
    loop    1b
2:  test    bh, bh
    jz      pa_bad
    mov     al, [si]
    and     al, 0xDF
    cmp     al, 'H'
    jne     3f
    inc     si
3:  mov     al, [si]
    cmp     al, ' '
    jbe     4f
    cmp     al, '/'
    jne     pa_bad
4:  mov     [da], bl
    inc     dl
    jmp     pa_next
pa_file:
    mov     di, offset fname
    mov     cx, 79
5:  mov     al, [si]
    cmp     al, ' '
    jbe     6f
    cmp     al, '/'
    je      6f
    mov     [di], al
    inc     di
    inc     si
    loop    5b
    jmp     pa_bad
6:  mov     byte ptr [di], 0
    inc     dl
    jmp     pa_next
pa_opt:
    mov     di, offset kw_force
    call    opt_word
    jne     71f
    mov     byte ptr [opt_force], 1
    jmp     pa_next
71: mov     di, offset kw_mark
    call    opt_word
    jne     72f
    mov     byte ptr [opt_mark], 1
    jmp     pa_next
72: mov     di, offset kw_cb
    call    opt_word
    jne     73f
    mov     byte ptr [opt_cb], 1
    jmp     pa_next
73: mov     al, [si + 1]
    and     al, 0xDF
    cmp     al, 'V'
    jne     7f
    mov     byte ptr [opt_v], 1
    add     si, 2
    jmp     pa_optend
7:  cmp     al, 'L'
    jne     pa_bad
    cmp     byte ptr [si + 2], ':'
    jne     pa_bad
    add     si, 3
    mov     di, offset logname
    mov     cx, 79
8:  mov     al, [si]
    cmp     al, ' '
    jbe     9f
    mov     [di], al
    inc     di
    inc     si
    loop    8b
    jmp     pa_bad
9:  mov     byte ptr [di], 0
pa_optend:
    mov     al, [si]
    cmp     al, ' '
    jbe     pa_next
    cmp     al, '/'
    je      pa_next
    jmp     pa_bad
pa_end:
    cmp     dl, 1
    jb      pa_bad
    clc
    ret
pa_bad:
    stc
    ret

/* hexdig: AL '0'-'9'/'A'-'F'/'a'-'f' -> AL 0-15; CF otherwise */
hexdig:
    cmp     al, '0'
    jb      2f
    cmp     al, '9'
    ja      1f
    sub     al, '0'
    clc
    ret
1:  and     al, 0xDF
    cmp     al, 'A'
    jb      2f
    cmp     al, 'F'
    ja      2f
    sub     al, 'A' - 10
    clc
    ret
2:  stc
    ret

skip_blanks:
1:  mov     al, [si]
    cmp     al, ' '
    je      2f
    cmp     al, 0x09
    jne     3f
2:  inc     si
    jmp     1b
3:  ret

/* ---- the BIOS ---- */

/* int1b: INT 1Bh with ES = CS; DS/SI/DI/BP preserved. Refuses (AH = 40h, CF) any AL that is
 * not a 1 MB-interface floppy DA/UA, whatever the caller passes. */
int1b:
    push    ax
    and     al, 0xFC
    cmp     al, 0x90
    pop     ax
    je      1f
    mov     ah, 0x40
    stc
    ret
1:  push    ds
    push    es
    push    si
    push    di
    push    bp
    push    cs
    pop     es
    cld
    sti
    int     0x1B
    pop     bp
    pop     di
    pop     si
    pop     es
    pop     ds
    ret

/* bios_ok: [bios_ah] = AH; CF if CF was set or AH's high nibble is not 0 */
bios_ok:
    mov     [bios_ah], ah
    jc      1f
    test    ah, 0xF0
    jnz     1f
    clc
    ret
1:  stc
    ret

/* ah_name: " (name)" for [bios_ah]'s high nibble (ahtab: code, name offset; FFh ends) */
ah_name:
    push    ax
    push    si
    mov     al, [bios_ah]
    and     al, 0xF0
    mov     si, offset ahtab
1:  mov     ah, [si]
    cmp     ah, 0xFF
    je      3f
    cmp     ah, al
    je      2f
    add     si, 3
    jmp     1b
2:  mov     si, [si + 1]
    call    puts
3:  pop     si
    pop     ax
    ret

/* ---- the log ---- */

log_open:
    mov     ah, 0x3C
    xor     cx, cx
    mov     dx, offset logname
    int     0x21
    jc      1f
    mov     [logh], ax
1:  ret

/* log_flush: write the buffered bytes */
log_flush:
    push    ax
    push    bx
    push    cx
    push    dx
    mov     bx, [logh]
    test    bx, bx
    jz      1f
    mov     cx, [logpos]
    jcxz    1f
    mov     dx, offset logbuf
    mov     ah, 0x40
    int     0x21
    mov     word ptr [logpos], 0
1:  pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

/* log_sync: flush, then commit the file (INT 21h AH=68h, DOS 3.3+) so a reset keeps it */
log_sync:
    call    log_flush
    push    ax
    push    bx
    mov     bx, [logh]
    test    bx, bx
    jz      1f
    mov     ah, 0x68
    int     0x21
1:  pop     bx
    pop     ax
    ret

/* ---- output: the screen and the log ---- */

putc:                                   /* DL */
    push    ax
    push    bx
    mov     ah, 0x02
    int     0x21
    cmp     word ptr [logh], 0
    je      1f
    mov     bx, [logpos]
    mov     [logbuf + bx], dl
    inc     bx
    mov     [logpos], bx
    cmp     bx, LOGBUFSZ
    jb      1f
    call    log_flush
1:  pop     bx
    pop     ax
    ret

crlf:
    push    si
    mov     si, offset msg_crlf
    call    puts
    pop     si
    ret

puts:                                   /* DS:SI, NUL terminated */
    push    ax
    push    dx
    push    si
1:  mov     al, [si]
    test    al, al
    jz      2f
    mov     dl, al
    call    putc
    inc     si
    jmp     1b
2:  pop     si
    pop     dx
    pop     ax
    ret

puthex8:                                /* AL */
    push    ax
    push    dx
    push    ax
    shr     al, 4
    call    ph_nib
    pop     ax
    and     al, 0x0F
    call    ph_nib
    pop     dx
    pop     ax
    ret
ph_nib:
    add     al, '0'
    cmp     al, '9'
    jbe     1f
    add     al, 'A' - '9' - 1
1:  mov     dl, al
    call    putc
    ret

puthex16:                               /* AX */
    push    ax
    xchg    al, ah
    call    puthex8
    xchg    al, ah
    call    puthex8
    pop     ax
    ret

putdec3:                                /* AX < 1000, three digits */
    push    ax
    push    dx
    cmp     ax, 100
    jae     1f
    mov     dl, '0'
    call    putc
1:  call    putdec2
    pop     dx
    pop     ax
    ret

putdec2:                                /* AX < 100, two digits */
    push    ax
    push    dx
    cmp     ax, 10
    jae     1f
    mov     dl, '0'
    call    putc
1:  call    putdec
    pop     dx
    pop     ax
    ret

putdec:                                 /* AX, unsigned */
    push    ax
    push    bx
    push    cx
    push    dx
    mov     bx, 10
    xor     cx, cx
1:  xor     dx, dx
    div     bx
    push    dx
    inc     cx
    test    ax, ax
    jnz     1b
2:  pop     dx
    add     dl, '0'
    call    putc
    loop    2b
    pop     dx
    pop     cx
    pop     bx
    pop     ax
    ret

/* ---- data ---- */
msg_banner:     .asciz "D88W v2 - write a D88 image to a 2HD floppy through the DISK BIOS\r\n"
msg_usage:      .ascii "usage: D88W image.d88 [daua] [/V] [/L:logfile] [/FORCE] [/CB] [/MARK]\r\n"
                .ascii "  daua 90-93 (hex, default 90; floppy units only)\r\n"
                .ascii "  /V verify only  /L: log file (default A:\\DOSRUN\\OUT\\D88W.LOG)\r\n"
                .ascii "  /FORCE write a disk without the scratch marker in C0 H0 R1\r\n"
                .asciz "  /CB R1 starts with CB (far return)  /MARK R1 starts with the scratch marker\r\n"
msg_scr:        .asciz "SCRATCH CHECK C0 H0 R1: "
msg_scr_unread: .asciz "unreadable at N=3..0 AH="
msg_scr_n:      .asciz "MFM N="
msg_scr_ok:     .asciz " marker ok\r\n"
msg_scr_no:     .asciz " no scratch marker\r\n"
msg_noscr:      .asciz "REFUSED: not a scratch disk (tools/hwprobe/xe10auto/mkscratch.py marker); /FORCE writes it anyway\r\n"
msg_forced:     .asciz "/FORCE: writing anyway\r\n"
kw_force:       .asciz "FORCE"
kw_mark:        .asciz "MARK"
kw_cb:          .asciz "CB"
scr_mark:       .ascii "XE10NSCRATCH"
msg_nolog:      .asciz "WARNING: cannot create the log "
msg_notfd:      .asciz "REFUSED: DA/UA "
msg_notfd2:     .asciz "h is not a 1 MB-interface floppy unit (90h-93h)\r\n"
msg_badslots:   .asciz "STOP: no DMA-safe buffer (too little memory)\r\n"
msg_rejimg:     .asciz "IMAGE REJECTED: "
msg_track:      .asciz "track "
msg_secpos:     .asciz ", sector #"
msg_colon:      .asciz " in the track: "
msg_img:        .asciz "image "
msg_imgok:      .asciz " checked: "
msg_drive:      .asciz " tracks -> DA/UA "
msg_mode_fwv:   .asciz ", format + write + verify\r\n"
msg_mode_v:     .asciz ", verify only\r\n"
msg_order:      .asciz "track 0 physical order: "
msg_sense:      .asciz "SENSE AH="
msg_recal:      .asciz "RECALIBRATE AH="
msg_notready:   .asciz "STOP: the drive is not ready (no disk in it, or no such drive)\r\n"
msg_c:          .asciz " C"
msg_h:          .asciz " H"
msg_mfm:        .asciz " MFM "
msg_fm:         .asciz " FM  "
msg_ok:         .asciz "ok"
msg_aftertry:   .asciz " (attempt "
msg_opF:        .asciz "format"
msg_opW:        .asciz "write"
msg_opR:        .asciz "read"
msg_opV:        .asciz "MISMATCH at +"
msg_sector:     .asciz " R="
msg_ah:         .asciz " AH="
msg_rb:         .asciz "] "
msg_stop:       .asciz "STOP: track "
msg_stop2:      .asciz " failed; the disk is incomplete. Try another disk; note the AH code.\r\n"
msg_done:       .asciz "DONE: every track written and verified ("
msg_done_v:     .asciz "DONE: every track verified ("
msg_done2:      .asciz " tracks)\r\n"
msg_end:        .asciz "END:D88W rc="
msg_crlf:       .asciz "\r\n"
e_open:         .asciz "cannot open the image file"
e_short:        .asciz "file shorter than a D88 header"
e_media:        .asciz "media type (byte 1Bh) is not 20h (2HD)"
e_empty:        .asciz "no track in the image"
e_gap:          .asciz "unformatted track before the last track (cannot be reproduced)"
e_off:          .asciz "track offset inside the header or seek failed"
e_trunc:        .asciz "file truncated inside the track"
e_nsec:         .asciz "sector count 0 or over 64"
e_n:            .asciz "sector length code N over 3"
e_dens:         .asciz "density byte is neither 00h (MFM) nor 40h (FM)"
e_big:          .asciz "track data over 8 KiB"
e_sc:           .asciz "sector count differs from the BIOS FORMAT table for this N and density"
e_cnt:          .asciz "sectors field differs between sectors"
e_c:            .asciz "ID C differs from the physical cylinder"
e_h:            .asciz "ID H differs from the physical head"
e_nmix:         .asciz "mixed sector lengths in one track"
e_dmix:         .asciz "mixed densities in one track"
e_del:          .asciz "deleted-data mark"
e_stat:         .asciz "recorded error status"
e_size:         .asciz "stored data size differs from 128 << N"
e_r:            .asciz "ID R outside 1..sector count"
e_dup:          .asciz "ID R repeated"
n20:            .asciz " (DMA boundary)"
n40:            .asciz " (bad device/mode)"
n60:            .asciz " (not ready: no disk?)"
n70:            .asciz " (write protected)"
nA0:            .asciz " (ID CRC error)"
nB0:            .asciz " (data CRC error)"
nC0:            .asciz " (sector not found)"
nE0:            .asciz " (no ID address mark)"
nF0:            .asciz " (no data address mark)"
ahtab:          .byte 0x20
                .word n20
                .byte 0x40
                .word n40
                .byte 0x60
                .word n60
                .byte 0x70
                .word n70
                .byte 0xA0
                .word nA0
                .byte 0xB0
                .word nB0
                .byte 0xC0
                .word nC0
                .byte 0xE0
                .word nE0
                .byte 0xF0
                .word nF0
                .byte 0xFF
/* FORMAT table SC by N (Technical Data Book p.246; NP2kai bios/fdfmt.h fdfmt2hd) */
sc_mfm:         .byte 0x00, 0x1A, 0x0F, 0x08
sc_fm:          .byte 0x1A, 0x0F, 0x08, 0x00
logname:        .ascii "A:\\DOSRUN\\OUT\\D88W.LOG"
                .space 80 - 22
fh:             .word 0
logh:           .word 0
logpos:         .word 0
ntracks:        .word 0
trk:            .word 0
secidx:         .word 0
bufw:           .word 0
bufr:           .word 0
diffoff:        .word 0
t_secsz:        .word 0
t_len:          .word 0
t_idlen:        .word 0
da:             .byte 0x90
opt_v:          .byte 0
opt_force:      .byte 0
opt_cb:         .byte 0
opt_mark:       .byte 0
scr_n:          .byte 0
argbad:         .byte 0
rc:             .byte 0
tries:          .byte 0
op:             .byte 0
bios_ah:        .byte 0
t_c:            .byte 0
t_h:            .byte 0
t_ns:           .byte 0
t_n:            .byte 0
t_mf:           .byte 0
t_mfbit:        .byte 0
hdr:            .space 0x20
shdr:           .space 16
seen:           .space MAXSEC + 1
fname:          .space 80
idlist:         .space MAXSEC * 4
trackp:         .space NTRK * 4
logbuf:         .space LOGBUFSZ
code_end:
