/* cdprobe.s - CDPROBE.COM: talk to the PC-9821's ATAPI CD-ROM drive directly, no CD driver.
 * SPDX-License-Identifier: Apache-2.0
 *
 * Usage:  CDPROBE [/T] [/N] [/P] [/A] [logfile]   default log A:\DOSRUN\OUT\CDPROBE.LOG
 *   /T  tray test: PREVENT ALLOW (allow), START STOP UNIT eject, then load, then TEST UNIT READY
 *   /N  no CD audio (skip PLAY AUDIO MSF)
 *   /P  play the whole first audio track, polling each second while the drive reports playing
 *       (up to 400 s), then exit with no PAUSE or STOP
 *   /A  the audio-CD rows (do_aux): READ CAPACITY x10 against the TOC lead-out; READ SUB-CHANNEL
 *       formats 02h/03h stopped and playing; PLAY AUDIO MSF with binary minutes 229 and 234;
 *       PLAY AUDIO(10) at LBA n and 2^20 + n; MODE SENSE/MODE SELECT page 0Eh with a data-out
 *       list; eject, READ CAPACITY and REQUEST SENSE with the tray open, load, TEST UNIT READY
 *       and READ TOC. Each row prints the status, error, 0644, the byte count and the reply bytes.
 *
 * Ports (NP2kai cbus/ideio.c ideio_bind; docs/probes/IDE.TXT):
 *   0432      bank select, 0 or 1. NP2kai ideio_o430 latches "dat & 0x71" only when bit 7 is clear.
 *   0640      data, 16-bit          0642  error (r) / features (w)
 *   0644      sector count / ATAPI interrupt reason   0646  sector number
 *   0648/064A cylinder low/high = ATAPI byte count and the signature (14h/EBh)
 *   064C      device select (A0h device 0, B0h device 1)   064E  status (r) / command (w)
 *   074C      alternate status (r) / device control (w): bit 1 nIEN, bit 2 SRST
 *   005C-005F the ARTIC counter, 307200 Hz, 24 bits (docs/probes/IDE.TXT; NP2kai io/artic.c)
 *   005F (w)  the 600 ns wait port, used as the settle delay
 *
 * Safety:
 *   - Bank 0 device 0, the boot disk (the CF card), gets no command at all when it shows DRDY
 *     without the EBh/14h signature. Any other device without the signature gets a DEVICE RESET
 *     (08h), which an ATA disk aborts; with neither DRDY nor the signature, only on a bank whose
 *     device 0 is not ATA. SRST is used only on a
 *     bank with no ATA or unknown device, and only when DEVICE RESET leaves BSY set.
 *   - No write command is ever sent. The only data-out phases are the 12-byte packet and, with /A,
 *     MODE SELECT's parameter list: page 0Eh (audio control) with SP = 0, except one MODE SELECT
 *     with SP = 1 that sends the page the drive reports as current, and only when that equals the
 *     page as found. The page as found is written back (SP = 0) at the end of the MODE rows.
 *   - Each command runs with nIEN set and IR9 masked (slave 8259 IMR, port 0Ah, bit 1); after it,
 *     device control 00h, the bank's 064C byte, the bank select and the IMR are put back before
 *     anything is written to the log file. Device control 00h is the value xe10t's kd_safe
 *     (tools/hwprobe/xe10t/sec_k14i.inc) writes before every DOS write on the Xe10.
 *   - It refuses to run with SMARTDRV loaded (delayed writes could fire while the bank is switched).
 *   - The screen uses INT 29h, which is not redirected to a file.
 *
 * Built by tools/hwprobe/Makefile: GNU as --32, linked at 0x100, .text only.
 */
    .code16
    .intel_syntax noprefix
    .section .text
    .global _start

    .equ DATABUF,   0x8000          /* 8 KiB of packet data */
    .equ DATAMAX,   0x2000
    .equ LOGBUF,    0xA000          /* the log, flushed after each command */
    .equ LOGMAX,    0x4F00
    .equ T_1S,      307200          /* ARTIC ticks */
    .equ T_100MS,   30720
    .equ BCLIM,     0x0800          /* ATAPI byte count limit per DRQ block */

    .equ C_ABSENT,  0
    .equ C_ATA,     1
    .equ C_ATAPI,   2
    .equ C_UNKNOWN, 3

    .macro PS str
    call    out_inline
    .asciz  "\str"
    .endm

/* ================================================================== main */
_start:
    cld
    push    cs
    pop     ds
    push    cs
    pop     es
    mov     ax, 0x2523                  /* Ctrl-C does nothing while we hold the bus */
    mov     dx, offset iret_stub
    int     0x21
    call    parse_args

    mov     ax, 0x4A10                  /* SMARTDRV installation check */
    xor     bx, bx
    int     0x2F
    cmp     ax, 0xBABE
    jne     1f
    mov     byte ptr [log_ok], 0
    PS      "CDPROBE: SMARTDRV is loaded. Its delayed writes could reach the disk while the IDE bank is switched. Not run.\n"
    mov     ax, 0x4C02
    int     0x21

1:  call    log_open
    call    clk_init
    jnc     2f
    PS      "CDPROBE: the ARTIC counter (005Ch) does not move; no time base. Not run.\n"
    call    log_flush
    mov     ax, 0x4C03
    int     0x21

2:  PS      "CDPROBE 1 - direct ATAPI probe, PC-98 IDE (0432 bank, 0640-064E, 074C)\n"
    PS      "args:"
    cmp     byte ptr [f_tray], 0
    je      3f
    PS      " /T"
3:  cmp     byte ptr [f_noaud], 0
    je      4f
    PS      " /N"
4:  cmp     byte ptr [f_play], 0
    je      12f
    PS      " /P"
12: cmp     byte ptr [f_aux], 0
    je      5f
    PS      " /A"
5:  PS      " log="
    mov     si, offset fname
    call    puts
    call    nl

    /* as found */
    mov     dx, 0x0432
    in      al, dx
    mov     byte ptr [bank_af], al
    mov     dx, 0x0430
    in      al, dx
    mov     byte ptr [p430_af], al
    in      al, 0xF0
    mov     byte ptr [f0_af], al
    in      al, 0x0A
    mov     byte ptr [imr_af], al
    PS      "as found: 0432="
    mov     al, byte ptr [bank_af]
    call    hex2
    PS      " 0430="
    mov     al, byte ptr [p430_af]
    call    hex2
    PS      " 00F0="
    mov     al, byte ptr [f0_af]
    call    hex2
    PS      " (bit5/bit6 low = an IDE drive present) imr_s="
    mov     al, byte ptr [imr_af]
    call    hex2
    call    nl
    call    log_flush

    /* step 1: classify every bank and device */
    mov     byte ptr [cur_bank], 0
    call    scan_bank
    mov     byte ptr [cur_bank], 1
    call    scan_bank

    /* step 1b-3: every ATAPI candidate */
    xor     cx, cx
5:  mov     bx, cx
    cmp     byte ptr [class+bx], C_ATAPI
    jne     6f
    mov     al, cl
    shr     al, 1
    mov     byte ptr [cur_bank], al
    mov     al, cl
    and     al, 1
    shl     al, 4
    or      al, 0xA0
    mov     byte ptr [cur_dev], al
    push    cx
    call    probe_device
    pop     cx
6:  inc     cx
    cmp     cx, 4
    jb      5b

    call    final_restore
    call    summary
    PS      "CDPROBE done\n"
    call    log_flush
    mov     ax, 0x4C00
    int     0x21

iret_stub:
    iret

/* ================================================================== bus state */

/* settle: ten writes to the 0x5F wait port (600 ns each, docs/probes/IDE.TXT WAIT5F) */
settle:
    push    cx
    mov     cx, 10
1:  out     0x5F, al
    loop    1b
    pop     cx
    ret

/* bus_enter: IR9 masked, bank [cur_bank], nIEN, device [cur_dev] selected */
bus_enter:
    pusha
    mov     byte ptr [in_bus], 1
    in      al, 0x0A
    mov     byte ptr [imr_s], al
    or      al, 0x02
    out     0x0A, al
    mov     al, byte ptr [cur_bank]
    mov     dx, 0x0432
    out     dx, al
    call    settle
    mov     dx, 0x074C
    mov     al, 0x02
    out     dx, al
    call    settle
    in      al, dx
    call    busy_real
    jnc     1f
    PS      "  (BSY set before select: ast="
    call    hex2
    PS      ", 064C not written)\n"
    jmp     2f
1:  mov     al, byte ptr [cur_dev]
    mov     dx, 0x064C
    out     dx, al
    call    settle
2:  popa
    ret

/* busy_real: AL = status; CF = BSY set on a device that is there (FF and 7F are an absent
 * device's floating bus, where the select write must still be made) */
busy_real:
    test    al, 0x80
    jz      1f
    cmp     al, 0xFF
    je      1f
    cmp     al, 0x7F
    je      1f
    stc
    ret
1:  clc
    ret

/* bus_leave: device control 00, 064C as found, bank as found, IMR as found */
bus_leave:
    pusha
    mov     dx, 0x074C
    xor     al, al
    out     dx, al
    call    settle
    in      al, dx
    call    busy_real
    jc      1f
    movzx   bx, byte ptr [cur_bank]
    mov     al, byte ptr [dh_af+bx]
    mov     dx, 0x064C
    out     dx, al
    call    settle
1:  mov     al, byte ptr [bank_af]
    and     al, 0x7F
    mov     dx, 0x0432
    out     dx, al
    call    settle
    mov     al, byte ptr [imr_s]
    out     0x0A, al
    mov     byte ptr [in_bus], 0
    popa
    ret

final_restore:
    PS      "restore: (074C<-00 and 064C were put back after each command) 0432<-"
    mov     al, byte ptr [bank_af]
    and     al, 0x7F
    call    hex2
    PS      " imr_s<-"
    mov     al, byte ptr [imr_af]
    call    hex2
    call    nl
    mov     dx, 0x0432
    mov     al, byte ptr [bank_af]
    and     al, 0x7F
    out     dx, al
    call    settle
    in      al, dx
    mov     ah, al
    in      al, 0x0A
    PS      "restore: 0432 reads "
    xchg    al, ah
    call    hex2
    PS      " imr_s reads "
    mov     al, ah
    call    hex2
    call    nl
    ret

/* ================================================================== step 1: scan */

/* scan_bank: [cur_bank]. Reads only, plus the 064C select writes (restored after). */
scan_bank:
    pusha
    PS      "\n== bank "
    mov     al, byte ptr [cur_bank]
    call    hex2
    call    nl
    mov     byte ptr [in_bus], 1
    in      al, 0x0A
    mov     byte ptr [imr_s], al
    or      al, 0x02
    out     0x0A, al
    mov     dx, 0x0432
    mov     al, byte ptr [cur_bank]
    out     dx, al
    call    settle
    in      al, dx
    PS      "0432<-"
    push    ax
    mov     al, byte ptr [cur_bank]
    call    hex2
    pop     ax
    PS      " reads "
    call    hex2
    mov     dx, 0x064C
    in      al, dx
    movzx   bx, byte ptr [cur_bank]
    mov     byte ptr [dh_af+bx], al
    PS      " 064C as found="
    call    hex2
    call    nl

    mov     byte ptr [cur_dev], 0xA0
    call    scan_dev
    mov     byte ptr [cur_dev], 0xB0
    call    scan_dev

    mov     dx, 0x074C
    in      al, dx
    call    busy_real
    jc      1f
    movzx   bx, byte ptr [cur_bank]
    mov     al, byte ptr [dh_af+bx]
    mov     dx, 0x064C
    out     dx, al
    call    settle
1:  mov     al, byte ptr [bank_af]
    and     al, 0x7F
    mov     dx, 0x0432
    out     dx, al
    call    settle
    mov     al, byte ptr [imr_s]
    out     0x0A, al
    mov     byte ptr [in_bus], 0
    call    log_flush
    popa
    ret

/* slot index of [cur_bank]/[cur_dev] -> BX */
slot:
    movzx   bx, byte ptr [cur_bank]
    shl     bx, 1
    test    byte ptr [cur_dev], 0x10
    jz      1f
    inc     bx
1:  ret

scan_dev:
    pusha
    PS      "-- bank "
    mov     al, byte ptr [cur_bank]
    call    hex2
    PS      " dev "
    mov     al, byte ptr [cur_dev]
    shr     al, 4
    and     al, 1
    call    hex2
    PS      ": "
    mov     dx, 0x074C
    in      al, dx
    call    busy_real
    jnc     1f
    PS      "ast="
    call    hex2
    PS      " BSY, 064C not written; "
    jmp     2f
1:  mov     al, byte ptr [cur_dev]
    mov     dx, 0x064C
    out     dx, al
    call    settle
    PS      "064C<-"
    call    hex2
    PS      " "
2:  call    regdump
    call    slot
    /* floating: ast FF or 7F, or err..dh all equal (docs/probes/IDE.TXT: an empty bank reads 0E) */
    mov     al, byte ptr [r_ast]
    cmp     al, 0xFF
    je      3f
    cmp     al, 0x7F
    je      3f
    mov     si, offset r_err
    mov     al, byte ptr [si]
    mov     cx, 5
4:  inc     si
    cmp     al, byte ptr [si]
    jne     5f
    loop    4b
3:  mov     byte ptr [class+bx], C_ABSENT
    PS      "   -> no device (floating bus)\n"
    jmp     9f
5:  cmp     word ptr [r_cl], 0xEB14
    jne     6f
    mov     byte ptr [class+bx], C_ATAPI
    PS      "   -> signature EB14: ATAPI\n"
    jmp     9f
6:  test    byte ptr [r_ast], 0x40
    jz      7f
    test    bx, bx                      /* bank 0 device 0 is the boot disk: hands off */
    jnz     10f
    mov     byte ptr [class+bx], C_ATA
    PS      "   -> DRDY set, no ATAPI signature: ATA disk (the CF?), SKIPPED - no command sent\n"
    jmp     9f
    /* ATA-6 8.10: DEVICE RESET is in the PACKET feature set; a device without it aborts the command */
10: mov     byte ptr [class+bx], C_UNKNOWN
    PS      "   -> DRDY set, no ATAPI signature, not bank 0 device 0: sending DEVICE RESET (08h) (an ATA disk aborts it)\n"
    jmp     11f
7:  mov     byte ptr [class+bx], C_UNKNOWN
    test    bx, 1                       /* device 1 on a bank whose device 0 is ATA: hands off */
    jz      8f
    cmp     byte ptr [class+bx-1], C_ATA
    jne     8f
    PS      "   -> no signature, no DRDY; device 0 is ATA, so no reset: SKIPPED\n"
    jmp     9f
8:  PS      "   -> no signature, no DRDY: sending DEVICE RESET (08h) to this device only\n"
11: mov     byte ptr [in_bus], 1
    mov     dx, 0x074C
    mov     al, 0x02
    out     dx, al
    call    settle
    call    dev_reset
    mov     dx, 0x074C
    xor     al, al
    out     dx, al
    call    settle
    cmp     word ptr [r_cl], 0xEB14
    jne     9f
    mov     byte ptr [class+bx], C_ATAPI
    PS      "   -> signature EB14 after DEVICE RESET: ATAPI\n"
9:  popa
    ret

/* regdump: read and print 0642 0644 0646 0648 064A 064C and 074C (no status read: no side effect) */
regdump:
    pusha
    mov     dx, 0x0642
    in      al, dx
    mov     byte ptr [r_err], al
    mov     dx, 0x0644
    in      al, dx
    mov     byte ptr [r_sc], al
    mov     dx, 0x0646
    in      al, dx
    mov     byte ptr [r_sn], al
    mov     dx, 0x0648
    in      al, dx
    mov     byte ptr [r_cl], al
    mov     dx, 0x064A
    in      al, dx
    mov     byte ptr [r_ch], al
    mov     dx, 0x064C
    in      al, dx
    mov     byte ptr [r_dh], al
    mov     dx, 0x074C
    in      al, dx
    mov     byte ptr [r_ast], al
    PS      "err="
    mov     al, byte ptr [r_err]
    call    hex2
    PS      " sc="
    mov     al, byte ptr [r_sc]
    call    hex2
    PS      " sn="
    mov     al, byte ptr [r_sn]
    call    hex2
    PS      " cl="
    mov     al, byte ptr [r_cl]
    call    hex2
    PS      " ch="
    mov     al, byte ptr [r_ch]
    call    hex2
    PS      " dh="
    mov     al, byte ptr [r_dh]
    call    hex2
    PS      " ast="
    mov     al, byte ptr [r_ast]
    call    hex2
    call    stbits
    call    nl
    popa
    ret

/* stbits: AL = status -> " [BSY DRDY ... ]" */
stbits:
    pusha
    mov     ah, al
    PS      " ["
    mov     si, offset st_names
    mov     cl, 0x80
1:  test    ah, cl
    jz      2f
    call    puts
    PS      " "
2:  push    ax
3:  lodsb
    or      al, al
    jnz     3b
    pop     ax
    shr     cl, 1
    jnz     1b
    PS      "]"
    popa
    ret

/* dev_reset: DEVICE RESET 08h to the selected device (bus entered), wait BSY clear up to 10 s,
 * print the registers. CF = BSY stayed set. */
dev_reset:
    pusha
    PS      "  > DEVICE RESET 064E<-08\n"
    mov     dx, 0x064E
    mov     al, 0x08
    out     dx, al
    mov     dx, 0x074C
    in      al, dx
    mov     bx, 0x0080
    mov     eax, 10*T_1S
    call    wait_st
    pushf
    jnc     1f
    PS      "  ! BSY still set after 10 s\n"
1:  PS      "  < "
    call    regdump
    PS      "  signature cl/ch="
    mov     ax, word ptr [r_cl]
    call    hex4
    cmp     ax, 0xEB14
    jne     2f
    PS      " (EB14 = ATAPI)"
2:  call    nl
    popf
    popa
    ret

/* srst: soft reset of the whole bank: 074C <- 06, 100 us, 02, 2 ms, wait BSY clear up to 10 s */
srst:
    pusha
    PS      "  > SRST 074C<-06, 02\n"
    mov     dx, 0x074C
    mov     al, 0x06
    out     dx, al
    mov     eax, 31
    call    delay
    mov     al, 0x02
    out     dx, al
    mov     eax, 615
    call    delay
    mov     bx, 0x0080
    mov     eax, 10*T_1S
    call    wait_st
    pushf
    PS      "  < "
    call    regdump
    popf
    popa
    ret

/* ================================================================== timing */

/* artic_read: EAX = the 24-bit ARTIC count (tools/hwprobe/xe10t/lib.inc artic_read) */
artic_read:
    push    bx
    push    cx
    push    dx
1:  in      al, 0x5F
    mov     cl, al
    mov     dx, 0x5C
    in      ax, dx
2:  mov     bx, ax
    in      ax, dx
    push    ax
    sub     ax, bx
    cmp     ax, 2
    pop     ax
    ja      2b
    mov     bx, ax
    in      al, 0x5F
    cmp     al, cl
    jne     1b
    movzx   eax, cl
    shl     eax, 16
    mov     ax, bx
    pop     dx
    pop     cx
    pop     bx
    ret

/* clk_now: EAX = ticks since clk_init (32-bit; call at least every 25 s). A read below the
 * last one (seen in NP2kai) counts as no time, so it cannot wrap the 24-bit delta. */
clk_now:
    push    ebx
    call    artic_read
    mov     ebx, eax
    sub     eax, dword ptr [clk_last]
    and     eax, 0x00FFFFFF
    test    eax, 0x00800000
    jnz     1f
    add     dword ptr [clk_acc], eax
    mov     dword ptr [clk_last], ebx
1:  mov     eax, dword ptr [clk_acc]
    pop     ebx
    ret

/* clk_init: CF = the counter does not move */
clk_init:
    call    artic_read
    mov     dword ptr [clk_last], eax
    mov     dword ptr [clk_acc], 0
    mov     ebx, eax
    mov     ecx, 200000
1:  call    artic_read
    cmp     eax, ebx
    jne     2f
    dec     ecx
    jnz     1b
    stc
    ret
2:  clc
    ret

/* delay: EAX ticks */
delay:
    pushad
    mov     ebx, eax
    call    clk_now
    mov     ecx, eax
1:  call    clk_now
    sub     eax, ecx
    cmp     eax, ebx
    jb      1b
    popad
    ret

/* ticks2ms: EAX ticks -> EAX ms */
ticks2ms:
    push    ebx
    push    edx
    mov     ebx, 5
    mul     ebx
    mov     ebx, 1536
    div     ebx
    pop     edx
    pop     ebx
    ret

/* wait_st: poll 074C until (st & BL) == BH. EAX = timeout ticks. Every change of the status is
 * printed with its time (up to 24 per wait). AL = status, CF = timeout. */
wait_st:
    push    ecx
    push    edx
    push    esi
    push    edi
    mov     edi, eax
    call    clk_now
    mov     esi, eax
    mov     byte ptr [wl_n], 0
    mov     dx, 0x074C
    in      al, dx
    mov     byte ptr [wl_last], al
    call    wl_print
1:  in      al, dx
    cmp     al, byte ptr [wl_last]
    je      2f
    mov     byte ptr [wl_last], al
    call    wl_print
2:  mov     ah, al
    and     ah, bl
    cmp     ah, bh
    je      3f
    push    ax
    call    clk_now
    sub     eax, esi
    cmp     eax, edi
    pop     ax
    jb      1b
    push    ax
    call    clk_now
    sub     eax, esi
    mov     dword ptr [wl_dt], eax
    pop     ax
    stc
    jmp     4f
3:  push    ax
    call    clk_now
    sub     eax, esi
    mov     dword ptr [wl_dt], eax
    pop     ax
    clc
4:  pop     edi
    pop     esi
    pop     edx
    pop     ecx
    ret

wl_print:                               /* AL = status, ESI = start */
    pushad
    cmp     byte ptr [wl_n], 24
    jae     9f
    inc     byte ptr [wl_n]
    mov     bl, al
    PS      "    ast="
    mov     al, bl
    call    hex2
    PS      " at +"
    call    clk_now
    sub     eax, esi
    call    ticks2ms
    call    dec32
    PS      " ms"
    mov     al, bl
    call    stbits
    call    nl
9:  popad
    ret

/* ================================================================== packets */

/* pkt_run: send [pkt] (12 bytes) to the selected device (bus entered).
 * CX = bytes to keep in DATABUF, EAX = timeout for the command phase (ticks).
 * Out: [p_fail] 0 good, 1 CHECK CONDITION (ERR), 2 timeout or protocol; [p_got] bytes kept,
 * [p_tot] bytes sent by the device; CF = p_fail != 0. */
pkt_run:
    pushad
    mov     dword ptr [p_to], eax
    mov     word ptr [p_max], cx
    mov     word ptr [p_got], 0
    mov     word ptr [p_tot], 0
    mov     word ptr [p_osent], 0
    mov     byte ptr [p_fail], 2
    mov     byte ptr [p_blk], 0
    mov     byte ptr [p_proto], 0
    PS      "  > packet"
    mov     si, offset pkt
    mov     cx, 12
1:  lodsb
    call    sp_hex2
    loop    1b
    call    nl
    mov     bx, 0x0088                  /* BSY and DRQ clear */
    mov     eax, 2*T_1S
    call    wait_st
    jnc     2f
    PS      "  ! BSY/DRQ set before the command\n"
    jmp     pk_out
2:  mov     dx, 0x0642
    xor     al, al
    out     dx, al                      /* features 00: PIO, no overlap */
    mov     dx, 0x0644
    out     dx, al
    mov     dx, 0x0648
    mov     al, BCLIM & 0xFF
    out     dx, al
    mov     dx, 0x064A
    mov     al, BCLIM >> 8
    out     dx, al
    mov     dx, 0x064E
    mov     al, 0xA0
    out     dx, al
    PS      "    064E<-A0 (PACKET), byte count limit "
    mov     ax, BCLIM
    call    hex4
    call    nl
    mov     dx, 0x074C
    in      al, dx
    mov     bx, 0x0080
    mov     eax, 2*T_1S
    call    wait_st
    jnc     3f
    PS      "  ! no packet request within 2 s\n"
    jmp     pk_out
3:  test    al, 0x01
    jnz     pk_done
    test    al, 0x08
    jnz     4f
    PS      "  ! BSY clear without DRQ: the device took no packet\n"
    mov     byte ptr [p_proto], 1
    jmp     pk_done
4:  mov     dx, 0x0644
    in      al, dx
    PS      "    packet phase ir(0644)="
    call    hex2
    PS      " (01 = CoD)\n"
    mov     si, offset pkt
    mov     cx, 6
    mov     dx, 0x0640
5:  lodsw
    out     dx, ax
    loop    5b
    mov     dx, 0x074C
    in      al, dx
pk_loop:
    mov     bx, 0x0080
    mov     eax, dword ptr [p_to]
    call    wait_st
    jnc     1f
    PS      "  ! TIMEOUT: BSY still set after "
    mov     eax, dword ptr [wl_dt]
    call    ticks2ms
    call    dec32
    PS      " ms\n"
    jmp     pk_out
1:  test    al, 0x08
    jz      pk_done
    inc     byte ptr [p_blk]
    cmp     byte ptr [p_blk], 64
    jbe     2f
    PS      "  ! more than 64 data blocks: stopped\n"
    jmp     pk_out
2:  mov     dx, 0x0644
    in      al, dx
    mov     byte ptr [p_ir], al
    mov     dx, 0x0648
    in      al, dx
    mov     cl, al
    mov     dx, 0x064A
    in      al, dx
    mov     ch, al
    PS      "    DRQ ir="
    mov     al, byte ptr [p_ir]
    call    hex2
    PS      " bytes="
    mov     ax, cx
    call    hex4
    call    nl
    test    byte ptr [p_ir], 0x02
    jnz     3f
    cmp     word ptr [p_olen], 0
    jne     10f
    PS      "  ! the device asks for data out: not supported here\n"
    jmp     pk_out
10: call    pk_dout
    jmp     pk_loop
3:  add     word ptr [p_tot], cx
    inc     cx
    shr     cx, 1
    jz      pk_loop
    mov     dx, 0x0640
4:  in      ax, dx
    mov     bx, word ptr [p_got]
    cmp     bx, word ptr [p_max]
    jae     5f
    mov     word ptr [DATABUF+bx], ax
    add     word ptr [p_got], 2
5:  loop    4b
    mov     dx, 0x074C
    in      al, dx
    jmp     pk_loop
pk_done:
    mov     dx, 0x064E                  /* the status register: clears INTRQ */
    in      al, dx
    mov     byte ptr [p_st], al
    mov     dx, 0x0642
    in      al, dx
    mov     byte ptr [p_err], al
    mov     dx, 0x0644
    in      al, dx
    mov     byte ptr [p_ir], al
    PS      "  < st="
    mov     al, byte ptr [p_st]
    call    hex2
    PS      " err="
    mov     al, byte ptr [p_err]
    call    hex2
    PS      " ir="
    mov     al, byte ptr [p_ir]
    call    hex2
    PS      " bytes="
    movzx   eax, word ptr [p_tot]
    call    dec32
    cmp     byte ptr [f_aux], 0
    je      11f
    PS      " bc(0648/064A)="
    mov     dx, 0x064A
    in      al, dx
    mov     ah, al
    mov     dx, 0x0648
    in      al, dx
    call    hex4
    PS      " out="
    movzx   eax, word ptr [p_osent]
    call    dec32
11: mov     byte ptr [p_fail], 0
    test    byte ptr [p_st], 0x01
    jz      6f
    mov     byte ptr [p_fail], 1
    PS      " CHECK CONDITION, sense key "
    mov     al, byte ptr [p_err]
    shr     al, 4
    call    hex2
    jmp     7f
6:  cmp     byte ptr [p_proto], 0
    jne     8f
    PS      " good"
    jmp     7f
8:  mov     byte ptr [p_fail], 2
    PS      " NO TRANSFER"
7:  call    nl
pk_out:
    popad
    cmp     byte ptr [p_fail], 0
    je      1f
    stc
    ret
1:  clc
    ret

/* do_cmd: SI = 12-byte template, DI = name, CX = bytes to keep, EAX = timeout.
 * Enters the bus, runs it; on CHECK CONDITION runs REQUEST SENSE and decodes it; on a timeout
 * sends DEVICE RESET. Leaves the bus and flushes the log. CF and [p_fail] as pkt_run. */
do_cmd:
    pushad
    push    di
    push    cx
    push    eax
    mov     di, offset pkt
    mov     cx, 12
    rep     movsb
    pop     eax
    pop     cx
    pop     si
    call    nl
    PS      "CMD "
    call    puts
    call    nl
    call    bus_enter
    call    pkt_run
    mov     al, byte ptr [p_fail]
    mov     byte ptr [c_fail], al
    mov     byte ptr [s_key], 0xFF
    cmp     al, 1
    jne     1f
    call    req_sense
    jmp     2f
1:  cmp     al, 2
    jne     2f
    call    dev_reset
2:  call    bus_leave
    call    log_flush
    popad
    mov     al, byte ptr [c_fail]
    mov     byte ptr [p_fail], al
    cmp     al, 0
    je      3f
    stc
    ret
3:  clc
    ret

/* req_sense: REQUEST SENSE (bus entered) -> [s_key] [s_asc] [s_ascq], printed and decoded */
req_sense:
    pushad
    mov     si, offset k_sense
    mov     di, offset pkt
    mov     cx, 12
    rep     movsb
    PS      "  REQUEST SENSE\n"
    mov     cx, 18
    mov     eax, 5*T_1S
    call    pkt_run
    jc      9f
    cmp     word ptr [p_got], 14
    jb      9f
    PS      "  sense data"
    mov     si, DATABUF
    mov     cx, 18
1:  lodsb
    call    sp_hex2
    loop    1b
    call    nl
    mov     al, byte ptr [DATABUF+2]
    and     al, 0x0F
    mov     byte ptr [s_key], al
    mov     al, byte ptr [DATABUF+12]
    mov     byte ptr [s_asc], al
    mov     al, byte ptr [DATABUF+13]
    mov     byte ptr [s_ascq], al
    PS      "  SENSE SK/ASC/ASCQ="
    mov     al, byte ptr [s_key]
    call    hex2
    PS      "/"
    mov     al, byte ptr [s_asc]
    call    hex2
    PS      "/"
    mov     al, byte ptr [s_ascq]
    call    hex2
    PS      " "
    call    sense_words
    call    nl
    popad
    ret
9:  PS      "  REQUEST SENSE failed\n"
    popad
    ret

/* sense_words: the decode of [s_key]/[s_asc]/[s_ascq]: the first table row that matches
 * (FF = any) */
sense_words:
    pusha
    mov     si, offset sense_tab
1:  mov     al, byte ptr [si]
    cmp     al, 0xEE
    je      9f
    cmp     al, 0xFF
    je      6f
    cmp     al, byte ptr [s_key]
    jne     2f
6:
    mov     al, byte ptr [si+1]
    cmp     al, 0xFF
    je      3f
    cmp     al, byte ptr [s_asc]
    jne     2f
3:  mov     al, byte ptr [si+2]
    cmp     al, 0xFF
    je      4f
    cmp     al, byte ptr [s_ascq]
    jne     2f
4:  add     si, 3
    call    puts
    jmp     9f
2:  add     si, 3
5:  lodsb
    or      al, al
    jnz     5b
    jmp     1b
9:  popa
    ret

/* ================================================================== step 1b-3: one device */

probe_device:
    pusha
    call    nl
    PS      "==== ATAPI candidate: bank "
    mov     al, byte ptr [cur_bank]
    call    hex2
    PS      " dev "
    mov     al, byte ptr [cur_dev]
    shr     al, 4
    and     al, 1
    call    hex2
    call    nl

    /* reset, then the signature */
    call    bus_enter
    call    dev_reset
    jnc     1f
    call    bank_srst_ok
    jc      2f
    call    srst
    jmp     1f
2:  PS      "  SRST not used: this bank holds an ATA or unknown device\n"
1:  call    bus_leave
    call    log_flush

    /* IDENTIFY PACKET DEVICE */
    call    bus_enter
    call    identify
    pushf
    call    bus_leave
    call    log_flush
    popf
    jnc     3f
    PS      "  no IDENTIFY PACKET DEVICE answer: this device is not probed further\n"
    call    log_flush
    jmp     pd_out
3:  call    id_print
    call    log_flush
    call    mirror_check
    jnc     4f
    jmp     pd_out
4:  call    slot
    mov     byte ptr [tested+bx], 1

    call    tur_loop
    call    do_inquiry
    call    do_capacity
    call    do_toc
    call    do_read16
    cmp     byte ptr [f_noaud], 0
    jne     5f
    call    do_audio
5:  cmp     byte ptr [f_aux], 0
    je      12f
    call    do_aux
12: cmp     byte ptr [f_tray], 0
    je      pd_out
    call    do_tray
pd_out:
    popa
    ret

/* bank_srst_ok: CF = the bank holds an ATA or unknown device (no SRST there) */
bank_srst_ok:
    push    bx
    movzx   bx, byte ptr [cur_bank]
    shl     bx, 1
    mov     al, byte ptr [class+bx]
    cmp     al, C_ATA
    je      1f
    cmp     al, C_UNKNOWN
    je      1f
    mov     al, byte ptr [class+bx+1]
    cmp     al, C_ATA
    je      1f
    cmp     al, C_UNKNOWN
    je      1f
    pop     bx
    clc
    ret
1:  pop     bx
    stc
    ret

/* identify: IDENTIFY PACKET DEVICE A1h into DATABUF (bus entered). CF = no data. */
identify:
    pushad
    call    nl
    PS      "CMD IDENTIFY PACKET DEVICE\n"
    mov     bx, 0x0088
    mov     eax, 2*T_1S
    call    wait_st
    jc      8f
    mov     dx, 0x064E
    mov     al, 0xA1
    out     dx, al
    PS      "    064E<-A1\n"
    mov     dx, 0x074C
    in      al, dx
    mov     bx, 0x0080
    mov     eax, 5*T_1S
    call    wait_st
    jc      8f
    test    al, 0x01
    jnz     7f
    test    al, 0x08
    jz      6f
    mov     dx, 0x0640
    mov     di, DATABUF
    mov     cx, 256
    rep     insw
    mov     dx, 0x074C
    in      al, dx
    mov     bx, 0x0080
    mov     eax, T_1S
    call    wait_st
    mov     dx, 0x064E
    in      al, dx
    PS      "  < st="
    call    hex2
    PS      " 512 bytes\n"
    popad
    clc
    ret
6:  PS      "  ! BSY clear without DRQ\n"
    jmp     9f
7:  PS      "  ! aborted: "
    call    regdump
    jmp     9f
8:  PS      "  ! timeout\n"
9:  mov     dx, 0x064E
    in      al, dx
    popad
    stc
    ret

/* id_print: the IDENTIFY words in DATABUF */
id_print:
    pusha
    PS      "  model    \""
    mov     si, DATABUF + 27*2
    mov     cx, 20
    call    id_str
    PS      "\"\n  firmware \""
    mov     si, DATABUF + 23*2
    mov     cx, 4
    call    id_str
    PS      "\"\n  serial   \""
    mov     si, DATABUF + 10*2
    mov     cx, 10
    call    id_str
    PS      "\"\n  w0="
    mov     ax, word ptr [DATABUF]
    call    hex4
    mov     bx, ax
    PS      " ("
    mov     ax, bx
    shr     ax, 14
    cmp     al, 2
    jne     1f
    PS      "ATAPI"
    jmp     2f
1:  PS      "not ATAPI"
2:  PS      ", type "
    mov     al, bh
    and     al, 0x1F
    call    hex2
    cmp     al, 5
    jne     3f
    PS      "=CD-ROM"
3:  test    bl, 0x80
    jz      4f
    PS      ", removable"
4:  PS      ", DRQ "
    mov     al, bl
    shr     al, 5
    and     al, 3
    mov     si, offset drq_names
    call    pick
    PS      ", packet "
    mov     al, bl
    and     al, 3
    mov     si, offset pkt_names
    call    pick
    PS      ")\n  w49="
    mov     ax, word ptr [DATABUF+49*2]
    call    hex4
    PS      " ("
    test    ax, 0x0100
    jz      5f
    PS      "DMA "
5:  test    ax, 0x0200
    jz      6f
    PS      "LBA "
6:  test    ax, 0x0800
    jz      7f
    PS      "IORDY "
7:  test    ax, 0x0400
    jz      8f
    PS      "IORDY-disable "
8:  PS      ") w53="
    mov     ax, word ptr [DATABUF+53*2]
    call    hex4
    PS      " w62="
    mov     ax, word ptr [DATABUF+62*2]
    call    hex4
    PS      " w63="
    mov     ax, word ptr [DATABUF+63*2]
    call    hex4
    PS      " w64(PIO)="
    mov     ax, word ptr [DATABUF+64*2]
    call    hex4
    PS      " w80(ver)="
    mov     ax, word ptr [DATABUF+80*2]
    call    hex4
    PS      " w82="
    mov     ax, word ptr [DATABUF+82*2]
    call    hex4
    PS      " w88="
    mov     ax, word ptr [DATABUF+88*2]
    call    hex4
    call    nl
    PS      "  raw words:\n"
    mov     si, DATABUF
    xor     dx, dx
9:  test    dx, 15
    jnz     10f
    PS      "   "
    mov     ax, dx
    call    hex2
    PS      ":"
10: lodsw
    call    sp_hex4
    inc     dx
    test    dx, 15
    jnz     11f
    call    nl
11: cmp     dx, 256
    jb      9b
    popa
    ret

/* pick: AL = index into a list of asciz names at SI, print it */
pick:
    push    ax
    push    si
1:  or      al, al
    jz      3f
2:  cmp     byte ptr [si], 0
    lea     si, [si+1]
    jne     2b
    dec     al
    jmp     1b
3:  call    puts
    pop     si
    pop     ax
    ret

/* id_str: CX words at SI, high byte first, trailing spaces trimmed */
id_str:
    pusha
    mov     di, offset strbuf
1:  lodsw
    xchg    al, ah
    stosw
    loop    1b
2:  cmp     di, offset strbuf
    je      3f
    cmp     byte ptr [di-1], ' '
    je      4f
    cmp     byte ptr [di-1], 0
    jne     3f
4:  dec     di
    jmp     2b
3:  mov     byte ptr [di], 0
    mov     si, offset strbuf
5:  lodsb
    or      al, al
    jz      6f
    cmp     al, 0x20
    jb      7f
    cmp     al, 0x7E
    jbe     8f
7:  mov     al, '.'
8:  call    putc
    jmp     5b
6:  popa
    ret

/* mirror_check: CF = the IDENTIFY serial+model equal one already probed (a device answering for
 * an absent device 1); else it is recorded. */
mirror_check:
    pusha
    xor     bx, bx
1:  cmp     bl, byte ptr [n_ids]
    jae     3f
    mov     ax, 60
    mul     bl
    mov     di, ax
    add     di, offset ids
    mov     si, DATABUF + 10*2
    mov     cx, 20
    repe    cmpsb
    jne     2f
    mov     di, ax
    add     di, offset ids + 20
    mov     si, DATABUF + 27*2
    mov     cx, 40
    repe    cmpsb
    jne     2f
    PS      "  same serial and model as a device already probed: a mirror of it, not probed again\n"
    call    log_flush
    popa
    stc
    ret
2:  inc     bl
    jmp     1b
3:  cmp     bl, 4
    jae     4f
    mov     ax, 60
    mul     bl
    mov     di, ax
    add     di, offset ids
    mov     si, DATABUF + 10*2
    mov     cx, 20
    rep     movsb
    mov     si, DATABUF + 27*2
    mov     cx, 40
    rep     movsb
    inc     byte ptr [n_ids]
4:  popa
    clc
    ret

/* tur_loop: TEST UNIT READY until good or 30 s, REQUEST SENSE after each failure */
tur_loop:
    pushad
    call    nl
    PS      "TEST UNIT READY loop (up to 30 s)\n"
    call    clk_now
    mov     dword ptr [t_start], eax
    mov     word ptr [t_n], 0
1:  inc     word ptr [t_n]
    mov     si, offset k_tur
    mov     di, offset n_tur
    xor     cx, cx
    mov     eax, 5*T_1S
    call    do_cmd
    jnc     3f
    PS      "TUR #"
    movzx   eax, word ptr [t_n]
    call    dec32
    PS      " not ready"
    cmp     byte ptr [s_key], 0xFF
    je      2f
    PS      ": "
    call    sense_words
2:  call    nl
    call    clk_now
    sub     eax, dword ptr [t_start]
    cmp     eax, 30*T_1S
    jae     4f
    mov     eax, T_1S / 2
    call    delay
    jmp     1b
3:  PS      "TUR #"
    movzx   eax, word ptr [t_n]
    call    dec32
    PS      " READY after "
    call    clk_now
    sub     eax, dword ptr [t_start]
    call    ticks2ms
    call    dec32
    PS      " ms\n"
    mov     byte ptr [ready], 1
    jmp     5f
4:  PS      "TUR: not ready after 30 s ("
    movzx   eax, word ptr [t_n]
    call    dec32
    PS      " tries)\n"
    mov     byte ptr [ready], 0
5:  call    log_flush
    popad
    ret

do_inquiry:
    pusha
    mov     si, offset k_inq
    mov     di, offset n_inq
    mov     cx, 36
    mov     eax, 5*T_1S
    call    do_cmd
    jc      9f
    mov     cx, word ptr [p_got]
    call    dump
    PS      "  type="
    mov     al, byte ptr [DATABUF]
    and     al, 0x1F
    call    hex2
    PS      " rmb="
    mov     al, byte ptr [DATABUF+1]
    shr     al, 7
    call    hex2
    PS      " version="
    mov     al, byte ptr [DATABUF+2]
    call    hex2
    PS      " format="
    mov     al, byte ptr [DATABUF+3]
    and     al, 0x0F
    call    hex2
    PS      " vendor \""
    mov     si, DATABUF + 8
    mov     cx, 8
    call    pstr
    PS      "\" product \""
    mov     si, DATABUF + 16
    mov     cx, 16
    call    pstr
    PS      "\" rev \""
    mov     si, DATABUF + 32
    mov     cx, 4
    call    pstr
    PS      "\"\n"
    call    log_flush
9:  popa
    ret

do_capacity:
    pusha
    mov     si, offset k_cap
    mov     di, offset n_cap
    mov     cx, 8
    mov     eax, 10*T_1S
    call    do_cmd
    jc      9f
    mov     cx, word ptr [p_got]
    call    dump
    PS      "  last LBA="
    mov     eax, dword ptr [DATABUF]
    bswap   eax
    push    eax
    call    dec32
    PS      " block="
    mov     eax, dword ptr [DATABUF+4]
    bswap   eax
    call    dec32
    PS      " -> "
    pop     eax
    inc     eax
    xor     edx, edx
    mov     ebx, 75
    div     ebx
    call    dec32
    PS      " s at 75 blocks/s\n"
    call    log_flush
9:  popa
    ret

/* do_toc: READ TOC format 0, MSF; keeps [aud_s] [aud_e] (frames) of the first audio track */
do_toc:
    pushad
    mov     byte ptr [aud_ok], 0
    mov     si, offset k_toc
    mov     di, offset n_toc
    mov     cx, 804
    mov     eax, 10*T_1S
    call    do_cmd
    jc      9f
    mov     cx, word ptr [p_got]
    call    dump
    mov     ax, word ptr [DATABUF]
    xchg    al, ah
    add     ax, 2
    cmp     ax, word ptr [p_got]
    jbe     1f
    mov     ax, word ptr [p_got]
1:  mov     word ptr [toc_end], ax
    PS      "  first track "
    mov     al, byte ptr [DATABUF+2]
    call    hex2
    PS      " last track "
    mov     al, byte ptr [DATABUF+3]
    call    hex2
    call    nl
    mov     si, DATABUF + 4
2:  lea     ax, [si+8]
    sub     ax, DATABUF
    cmp     ax, word ptr [toc_end]
    ja      8f
    PS      "  track "
    mov     al, byte ptr [si+2]
    call    hex2
    PS      " adr/ctl="
    mov     al, byte ptr [si+1]
    call    hex2
    PS      " start "
    call    pmsf_si4
    mov     al, byte ptr [si+1]
    cmp     byte ptr [si+2], 0xAA
    jne     3f
    PS      " lead-out"
    call    msf_si4
    mov     dword ptr [lo_fr], eax
    jmp     6f
3:  test    al, 0x04
    jz      4f
    PS      " data"
    jmp     6f
4:  PS      " AUDIO"
    cmp     byte ptr [aud_ok], 0
    jne     6f
    call    msf_si4                     /* EAX = frames */
    mov     dword ptr [aud_s], eax
    mov     byte ptr [aud_ok], 1
    mov     al, byte ptr [si+2]
    mov     byte ptr [aud_trk], al
    lea     ax, [si+16]                 /* the next entry's start ends the track */
    sub     ax, DATABUF
    cmp     ax, word ptr [toc_end]
    ja      5f
    push    si
    add     si, 8
    call    msf_si4
    pop     si
    mov     dword ptr [aud_e], eax
    jmp     6f
5:  mov     eax, dword ptr [aud_s]
    add     eax, 20*75
    mov     dword ptr [aud_e], eax
6:  call    nl
    add     si, 8
    jmp     2b
8:  call    log_flush
9:  popad
    ret

/* msf_si4: EAX = frames of the MSF at [si+5..7] */
msf_si4:
    push    ebx
    movzx   eax, byte ptr [si+5]
    imul    eax, eax, 60
    movzx   ebx, byte ptr [si+6]
    add     eax, ebx
    imul    eax, eax, 75
    movzx   ebx, byte ptr [si+7]
    add     eax, ebx
    pop     ebx
    ret

pmsf_si4:
    push    ax
    mov     al, byte ptr [si+5]
    call    dec2
    PS      ":"
    mov     al, byte ptr [si+6]
    call    dec2
    PS      ":"
    mov     al, byte ptr [si+7]
    call    dec2
    pop     ax
    ret

/* frames2msf: EAX frames -> AL=M AH=S BL=F */
frames2msf:
    push    ecx
    push    edx
    xor     edx, edx
    mov     ecx, 75
    div     ecx
    mov     bl, dl
    xor     edx, edx
    mov     ecx, 60
    div     ecx
    mov     ah, dl
    pop     edx
    pop     ecx
    ret

do_read16:
    pusha
    mov     byte ptr [k_rd+5], 16
    mov     si, offset k_rd
    mov     di, offset n_rd16
    mov     cx, 2048
    mov     eax, 20*T_1S
    call    do_cmd
    jc      1f
    mov     cx, 128
    call    dump
    call    pvd_check
1:  mov     byte ptr [k_rd+5], 17
    mov     si, offset k_rd
    mov     di, offset n_rd17
    mov     cx, 2048
    mov     eax, 20*T_1S
    call    do_cmd
    jc      2f
    mov     cx, 64
    call    dump
    call    pvd_check
2:  call    log_flush
    popa
    ret

/* pvd_check: the volume descriptor at DATABUF: type, "CD001", and a PVD's volume id */
pvd_check:
    pusha
    PS      "  descriptor type "
    mov     al, byte ptr [DATABUF]
    call    hex2
    mov     si, DATABUF + 1
    mov     di, offset s_cd001
    mov     cx, 5
    repe    cmpsb
    je      1f
    PS      ": no CD001 (not ISO 9660 here)\n"
    jmp     9f
1:  PS      " CD001"
    cmp     byte ptr [DATABUF], 1
    jne     2f
    PS      " primary, volume \""
    mov     si, DATABUF + 40
    mov     cx, 32
    call    pstr
    PS      "\""
    jmp     3f
2:  cmp     byte ptr [DATABUF], 0xFF
    jne     3f
    PS      " set terminator"
3:  call    nl
9:  popa
    ret

/* do_audio: PLAY AUDIO MSF, 20 s of the first audio track, READ SUB-CHANNEL each second,
 * then PAUSE and STOP PLAY/SCAN (START STOP UNIT stop if 4Eh is refused). */
do_audio:
    pushad
    cmp     byte ptr [aud_ok], 0
    jne     1f
    PS      "\nno audio track in the TOC: no PLAY AUDIO\n"
    jmp     9f
1:  cmp     byte ptr [f_play], 0       /* /P: the whole track */
    jne     2f
    mov     eax, dword ptr [aud_e]
    sub     eax, dword ptr [aud_s]
    cmp     eax, 20*75
    jbe     2f
    mov     eax, dword ptr [aud_s]
    add     eax, 20*75
    mov     dword ptr [aud_e], eax
2:  mov     eax, dword ptr [aud_s]
    call    frames2msf
    mov     byte ptr [k_play+3], al
    mov     byte ptr [k_play+4], ah
    mov     byte ptr [k_play+5], bl
    mov     eax, dword ptr [aud_e]
    call    frames2msf
    mov     byte ptr [k_play+6], al
    mov     byte ptr [k_play+7], ah
    mov     byte ptr [k_play+8], bl
    call    nl
    PS      "PLAY track "
    mov     al, byte ptr [aud_trk]
    call    hex2
    call    nl
    mov     si, offset k_play
    mov     di, offset n_play
    xor     cx, cx
    mov     eax, 10*T_1S
    call    do_cmd
    jc      9f
8:  call    clk_now
    mov     dword ptr [t_start], eax
    mov     word ptr [t_n], 0
3:  call    subch
    inc     word ptr [t_n]
    cmp     byte ptr [f_play], 0
    je      1f
    cmp     word ptr [t_n], 400         /* /P: up to 400 s, while the drive says playing */
    jae     4f
    jmp     2f
1:  cmp     word ptr [t_n], 23
    jae     4f
2:
    cmp     byte ptr [sc_stat], 0x11
    je      5f
    cmp     word ptr [t_n], 3           /* not playing three seconds in: stop polling */
    jae     4f
5:  mov     eax, dword ptr [t_start]
    movzx   ecx, word ptr [t_n]
    imul    ecx, ecx, T_1S
    add     eax, ecx
    mov     ecx, eax
6:  call    clk_now
    cmp     eax, ecx
    jb      6b
    jmp     3b
4:  cmp     byte ptr [f_play], 0
    je      8f
    PS      "/P: play ended or 400 s passed; no PAUSE or STOP\n"
    jmp     9f
8:  mov     si, offset k_pause
    mov     di, offset n_pause
    xor     cx, cx
    mov     eax, 10*T_1S
    call    do_cmd
    call    subch
    mov     si, offset k_stop
    mov     di, offset n_stop
    xor     cx, cx
    mov     eax, 10*T_1S
    call    do_cmd
    jnc     7f
    mov     byte ptr [k_ssu+4], 0x00
    mov     si, offset k_ssu
    mov     di, offset n_ssu_stop
    xor     cx, cx
    mov     eax, 20*T_1S
    call    do_cmd
7:  call    subch
9:  call    log_flush
    popad
    ret

/* subch: READ SUB-CHANNEL, current position, MSF -> printed; [sc_stat] = audio status */
subch:
    pusha
    mov     byte ptr [sc_stat], 0
    mov     si, offset k_sub
    mov     di, offset n_sub
    mov     cx, 16
    mov     eax, 5*T_1S
    call    do_cmd
    jc      9f
    cmp     byte ptr [f_aux], 0
    je      10f
    mov     cx, word ptr [p_got]
    call    dump
10: mov     al, byte ptr [DATABUF+1]
    mov     byte ptr [sc_stat], al
    PS      "  audio status "
    call    hex2
    PS      " "
    sub     al, 0x11
    cmp     al, 4
    jbe     1f
    mov     al, 5
1:  mov     si, offset aud_names
    call    pick
    cmp     word ptr [p_got], 16
    jb      8f
    PS      " track "
    mov     al, byte ptr [DATABUF+6]
    call    hex2
    PS      " index "
    mov     al, byte ptr [DATABUF+7]
    call    hex2
    PS      " abs "
    mov     si, DATABUF + 4
    call    pmsf_si4
    PS      " rel "
    mov     si, DATABUF + 8
    call    pmsf_si4
8:  call    nl
9:  call    log_flush
    popa
    ret

/* do_tray: PREVENT ALLOW (allow), eject, 3 s, load, then the TUR loop again */
do_tray:
    pusha
    call    nl
    PS      "TRAY TEST (/T)\n"
    mov     si, offset k_pam
    mov     di, offset n_pam
    xor     cx, cx
    mov     eax, 5*T_1S
    call    do_cmd
    mov     byte ptr [k_ssu+4], 0x02
    mov     si, offset k_ssu
    mov     di, offset n_eject
    xor     cx, cx
    mov     eax, 20*T_1S
    call    do_cmd
    mov     eax, 3*T_1S
    call    delay
    mov     byte ptr [k_ssu+4], 0x03
    mov     si, offset k_ssu
    mov     di, offset n_load
    xor     cx, cx
    mov     eax, 20*T_1S
    call    do_cmd
    call    tur_loop
    popa
    ret


/* ================================================================== /A: the audio-CD rows */

/* pk_dout: the device asks for data out, CX = its byte count: send it from outbuf, zeros past
 * [p_olen] (bus entered, inside pkt_run) */
pk_dout:
    pusha
    PS      "    data out "
    mov     ax, cx
    call    hex4
    PS      " bytes:"
    inc     cx
    shr     cx, 1
    jz      3f
    mov     dx, 0x0640
1:  mov     bx, word ptr [p_osent]
    xor     ax, ax
    cmp     bx, word ptr [p_olen]
    jae     2f
    mov     ax, word ptr [outbuf+bx]
2:  out     dx, ax
    push    ax
    call    sp_hex2
    mov     al, ah
    call    sp_hex2
    pop     ax
    add     word ptr [p_osent], 2
    loop    1b
3:  call    nl
    mov     dx, 0x074C
    in      al, dx
    popa
    ret

/* acmd: do_cmd (SI template, DI name, CX keep, EAX timeout), then the reply bytes it kept.
 * CF as do_cmd. */
acmd:
    call    do_cmd
    pushf
    jc      1f
    push    cx
    mov     cx, word ptr [p_got]
    call    dump
    call    log_flush
    pop     cx
1:  popf
    ret

/* acmd_out: acmd with the data-out list in outbuf, [p_olen] bytes (set by the caller) */
acmd_out:
    call    acmd
    pushf
    mov     word ptr [p_olen], 0
    popf
    ret

ahead:                                  /* SI = row title */
    call    nl
    PS      "=== "
    call    puts
    call    nl
    jmp     log_flush

/* kx_set: copy the 12-byte template at SI to kx */
kx_set:
    pusha
    mov     di, offset kx
    mov     cx, 12
    rep     movsb
    popa
    ret

/* play_msf: PLAY AUDIO MSF from EAX to EDX frames (binary M:S:F), DI = name; then 2 s, READ
 * SUB-CHANNEL, STOP PLAY/SCAN, READ SUB-CHANNEL */
play_msf:
    pushad
    push    edx
    call    frames2msf
    mov     byte ptr [k_play+3], al
    mov     byte ptr [k_play+4], ah
    mov     byte ptr [k_play+5], bl
    pop     eax
    call    frames2msf
    mov     byte ptr [k_play+6], al
    mov     byte ptr [k_play+7], ah
    mov     byte ptr [k_play+8], bl
    mov     si, offset k_play
    xor     cx, cx
    mov     eax, 10*T_1S
    call    acmd
    call    play_after
    popad
    ret

play_after:
    mov     eax, 2*T_1S
    call    delay
    call    subch
    call    astop
    jmp     subch

/* astop: STOP PLAY/SCAN; START STOP UNIT (stop) when 4Eh is refused, as do_audio */
astop:
    pusha
    mov     si, offset k_stop
    mov     di, offset n_stop
    xor     cx, cx
    mov     eax, 10*T_1S
    call    acmd
    jnc     1f
    mov     byte ptr [k_ssu+4], 0x00
    mov     si, offset k_ssu
    mov     di, offset n_ssu_stop
    xor     cx, cx
    mov     eax, 20*T_1S
    call    acmd
1:  popa
    ret

/* play10: PLAY AUDIO(10) from LBA EAX, 750 blocks, DI = name; then as play_msf */
play10:
    pushad
    mov     si, offset k_p10
    call    kx_set
    bswap   eax
    mov     dword ptr [kx+2], eax
    mov     si, offset kx
    xor     cx, cx
    mov     eax, 10*T_1S
    call    acmd
    call    play_after
    popad
    ret

/* sense_cur: MODE SENSE(10) page 0Eh current -> cur_page (16 bytes); CF = no page 0Eh there */
sense_cur:
    pusha
    mov     si, offset k_msn
    mov     di, offset n_msn
    mov     cx, 24
    mov     eax, 5*T_1S
    call    acmd
    jc      9f
    call    page_at
    jc      9f
    mov     di, offset cur_page
    mov     cx, 16
    rep     movsb
    popa
    clc
    ret
9:  popa
    stc
    ret

/* page_at: SI = page 0Eh in a MODE SENSE(10) reply in DATABUF; CF = none */
page_at:
    cmp     word ptr [p_got], 24
    jb      9f
    cmp     word ptr [DATABUF+6], 0     /* no block descriptor */
    jne     9f
    mov     al, byte ptr [DATABUF+8]
    and     al, 0x3F
    cmp     al, 0x0E
    jne     9f
    mov     si, DATABUF + 8
    clc
    ret
9:  stc
    ret

/* list_page: outbuf = AX zero header bytes, then the page at SI (PS bit cleared); DL != 0 sets
 * both port volumes (page bytes 9 and 11) to DL. AX = list length. */
list_page:
    push    cx
    push    di
    push    si
    mov     di, offset outbuf
    mov     cx, ax
    push    ax
    xor     al, al
    rep     stosb
    mov     cx, 16
    rep     movsb
    pop     ax
    mov     di, offset outbuf
    add     di, ax
    and     byte ptr [di], 0x3F
    or      dl, dl
    jz      1f
    mov     byte ptr [di+9], dl
    mov     byte ptr [di+11], dl
1:  add     ax, 16
    pop     si
    pop     di
    pop     cx
    ret

/* sel10: MODE SELECT(10), CDB byte 1 = BL, the page at SI with volumes DL, DI = name */
sel10:
    pusha
    push    si
    mov     si, offset k_ms10
    call    kx_set
    pop     si
    mov     byte ptr [kx+1], bl
    mov     ax, 8
    call    list_page
    mov     word ptr [p_olen], ax
    mov     si, offset kx
    xor     cx, cx
    mov     eax, 10*T_1S
    call    acmd_out
    popa
    ret

do_aux:
    pushad
    call    nl
    PS      "AUDIO-CD ROWS (/A)\n"
    call    log_flush

    /* cdrom-unverified (e): READ CAPACITY x10 against the TOC's lead-out */
    mov     si, offset h_cap
    call    ahead
    PS      "  TOC lead-out frames="
    mov     eax, dword ptr [lo_fr]
    call    dec32
    PS      " -> LBA "
    sub     eax, 150
    call    dec32
    call    nl
    mov     cx, 10
1:  call    do_capacity
    loop    1b

    cmp     byte ptr [aud_ok], 0
    jne     2f
    PS      "\nno audio track in the TOC: no sub-channel or PLAY rows\n"
    jmp     ax_mode

    /* atapi-subchannel: formats 02h and 03h, stopped and playing */
2:  mov     si, offset h_sub
    call    ahead
    call    astop
    call    sub23
    mov     eax, dword ptr [aud_s]
    call    frames2msf
    mov     byte ptr [k_play+3], al
    mov     byte ptr [k_play+4], ah
    mov     byte ptr [k_play+5], bl
    mov     eax, dword ptr [aud_s]
    add     eax, 20*75
    call    frames2msf
    mov     byte ptr [k_play+6], al
    mov     byte ptr [k_play+7], ah
    mov     byte ptr [k_play+8], bl
    mov     si, offset k_play
    mov     di, offset n_play
    xor     cx, cx
    mov     eax, 10*T_1S
    call    acmd
    mov     eax, 2*T_1S
    call    delay
    call    subch
    call    sub23
    call    play_after

    /* atapi-msf-binary-wrap: binary minutes 229 (no wrap past 2^20 frames) and 234 (wraps) */
    mov     si, offset h_msf
    call    ahead
    mov     eax, 229*4500
    mov     edx, 229*4500 + 10*75
    mov     di, offset n_m229
    call    play_msf
    mov     eax, 234*4500
    mov     edx, 234*4500 + 30*75
    mov     di, offset n_m234
    call    play_msf
    mov     eax, dword ptr [aud_s]
    mov     edx, 234*4500
    mov     di, offset n_mto234
    call    play_msf

    /* atapi-play-audio-lba-alias: PLAY AUDIO(10) at n (10 s into the first audio track), then
     * at 2^20 + n */
    mov     si, offset h_p10
    call    ahead
    mov     eax, dword ptr [aud_s]
    add     eax, 10*75 - 150
    mov     di, offset n_p10n
    call    play10
    add     eax, 0x100000
    mov     di, offset n_p10a
    call    play10

    /* atapi-mode-select, legs a-f */
ax_mode:
    mov     si, offset h_mode
    call    ahead
    mov     si, offset k_ms0                /* (a) no list */
    mov     di, offset n_msa
    xor     cx, cx
    mov     eax, 10*T_1S
    call    acmd
    mov     byte ptr [af_ok], 0             /* (b) page 0Eh as found */
    call    sense_cur
    jc      3f
    mov     si, offset cur_page
    mov     di, offset af_page
    mov     cx, 16
    rep     movsb
    mov     byte ptr [af_ok], 1
    PS      "  page 0E as found kept\n"
    jmp     4f
3:  PS      "  no page 0E as found: no MODE SELECT with a list is sent\n"
    call    log_flush
    jmp     ax_tray
4:  mov     si, offset af_page              /* (c) volumes 80 */
    mov     bl, 0x10
    mov     dl, 0x80
    mov     di, offset n_msc
    call    sel10
    call    sense_cur                       /* (d) current and changeable */
    mov     si, offset k_msch
    mov     di, offset n_msch
    mov     cx, 24
    mov     eax, 5*T_1S
    call    acmd
    mov     si, offset af_page              /* (e) MODE SELECT(6), volumes 40 */
    mov     ax, 4
    mov     dl, 0x40
    call    list_page
    mov     word ptr [p_olen], ax
    mov     si, offset k_ms6
    mov     di, offset n_mse
    xor     cx, cx
    mov     eax, 10*T_1S
    call    acmd_out
    call    sense_cur
    mov     si, offset af_page              /* (f) put the page as found back, SP = 0 */
    mov     bl, 0x10
    xor     dl, dl
    mov     di, offset n_msr
    call    sel10
    call    sense_cur
    jc      5f
    call    page_same
    jnc     6f
5:  PS      "  current page differs from the page as found (or unread): no SP = 1 row\n"
    call    log_flush
    jmp     7f
6:  mov     si, offset cur_page             /* (f) SP = 1 with the current page */
    mov     bl, 0x11
    xor     dl, dl
    mov     di, offset n_msf1
    call    sel10
7:  mov     si, offset af_page              /* (f) PF = 0 */
    mov     bl, 0x00
    xor     dl, dl
    mov     di, offset n_msf0
    call    sel10
    mov     si, offset af_page              /* restore, SP = 0 */
    mov     bl, 0x10
    xor     dl, dl
    mov     di, offset n_msr
    call    sel10
    call    sense_cur
    jc      8f
    call    page_same
    jc      8f
    PS      "  page 0E restored: equals the page as found\n"
    jmp     9f
8:  PS      "  ! page 0E after the restore differs from the page as found\n"
9:  call    log_flush

    /* cdrom-unverified (e): eject, the empty tray, load */
ax_tray:
    mov     si, offset h_tray
    call    ahead
    call    astop
    mov     si, offset k_pam
    mov     di, offset n_pam
    xor     cx, cx
    mov     eax, 5*T_1S
    call    acmd
    mov     byte ptr [k_ssu+4], 0x02
    mov     si, offset k_ssu
    mov     di, offset n_eject
    xor     cx, cx
    mov     eax, 20*T_1S
    call    acmd
    mov     eax, 3*T_1S
    call    delay
    call    do_capacity
    mov     si, offset k_sense
    mov     di, offset n_sense
    mov     cx, 18
    mov     eax, 5*T_1S
    call    acmd
    mov     si, offset k_tur
    mov     di, offset n_tur
    xor     cx, cx
    mov     eax, 5*T_1S
    call    acmd
    mov     cx, 2                           /* load, then TEST UNIT READY (30 s); twice at most */
10: mov     byte ptr [k_ssu+4], 0x03
    mov     si, offset k_ssu
    mov     di, offset n_load
    push    cx
    xor     cx, cx
    mov     eax, 20*T_1S
    call    acmd
    pop     cx
    call    tur_loop
    cmp     byte ptr [ready], 0
    jne     11f
    loop    10b
    PS      "  ! not ready after two loads: the tray may be open\n"
11: call    do_toc
    call    astop                           /* audio left stopped */
    call    subch
    PS      "AUDIO-CD ROWS done\n"
    call    log_flush
    popad
    ret

/* sub23: READ SUB-CHANNEL formats 02h (MCN) and 03h (ISRC, track 1), 24 bytes each */
sub23:
    pusha
    mov     si, offset k_sub2
    mov     di, offset n_sub2
    mov     cx, 24
    mov     eax, 5*T_1S
    call    acmd
    mov     si, offset k_sub3
    mov     di, offset n_sub3
    mov     cx, 24
    mov     eax, 5*T_1S
    call    acmd
    popa
    ret

/* page_same: CF = cur_page differs from af_page (PS bits ignored) */
page_same:
    pusha
    mov     al, byte ptr [cur_page]
    xor     al, byte ptr [af_page]
    and     al, 0x3F
    jnz     1f
    mov     si, offset cur_page + 1
    mov     di, offset af_page + 1
    mov     cx, 15
    repe    cmpsb
    jne     1f
    popa
    clc
    ret
1:  popa
    stc
    ret

/* summary: one line per bank/device */
summary:
    pusha
    call    nl
    PS      "SUMMARY\n"
    cmp     byte ptr [log_lost], 0
    je      3f
    PS      "  (the log buffer filled during a command: some lines reached the screen only)\n"
3:
    xor     bx, bx
1:  PS      "  bank "
    mov     al, bl
    shr     al, 1
    call    hex2
    PS      " dev "
    mov     al, bl
    and     al, 1
    call    hex2
    PS      ": "
    mov     al, byte ptr [class+bx]
    mov     si, offset class_names
    call    pick
    cmp     byte ptr [tested+bx], 0
    je      2f
    PS      ", probed"
2:  call    nl
    inc     bx
    cmp     bx, 4
    jb      1b
    popa
    ret

/* ================================================================== output */

/* dump: CX bytes of DATABUF (at most p_got), hex and ASCII */
dump:
    pusha
    cmp     cx, word ptr [p_got]
    jbe     1f
    mov     cx, word ptr [p_got]
1:  mov     si, DATABUF
    xor     dx, dx
2:  cmp     dx, cx
    jae     9f
    PS      "   "
    mov     ax, dx
    call    hex4
    PS      ":"
    mov     di, cx                      /* DI = bytes on this line */
    sub     di, dx
    cmp     di, 16
    jbe     7f
    mov     di, 16
7:  push    si
    xor     bx, bx
3:  lodsb
    call    sp_hex2
    inc     bx
    cmp     bx, di
    jb      3b
    pop     si
    PS      "  "
    xor     bx, bx
4:  lodsb
    cmp     al, 0x20
    jb      5f
    cmp     al, 0x7E
    jbe     6f
5:  mov     al, '.'
6:  call    putc
    inc     bx
    cmp     bx, di
    jb      4b
    call    nl
    add     dx, 16
    jmp     2b
9:  popa
    ret

/* pstr: CX bytes at SI, printable only */
pstr:
    pusha
1:  lodsb
    cmp     al, 0x20
    jb      2f
    cmp     al, 0x7E
    jbe     3f
2:  mov     al, '.'
3:  call    putc
    loop    1b
    popa
    ret

out_inline:
    push    bp
    mov     bp, sp
    push    si
    push    ax
    mov     si, word ptr [bp+2]
1:  lodsb
    or      al, al
    jz      2f
    call    putc
    jmp     1b
2:  mov     word ptr [bp+2], si
    pop     ax
    pop     si
    pop     bp
    ret

puts:
    push    si
    push    ax
1:  lodsb
    or      al, al
    jz      2f
    call    putc
    jmp     1b
2:  pop     ax
    pop     si
    ret

nl:
    push    ax
    mov     al, 10
    call    putc
    pop     ax
    ret

/* putc: AL. A line starts with [seconds.ms]. LF -> CR LF. */
putc:
    pusha
    cmp     al, 10
    jne     1f
    mov     al, 13
    call    emit
    mov     al, 10
    call    emit
    mov     byte ptr [bol], 1
    jmp     9f
1:  cmp     byte ptr [bol], 0
    je      2f
    mov     byte ptr [bol], 0
    push    ax
    call    tstamp
    pop     ax
2:  call    emit
9:  popa
    ret

tstamp:
    pushad
    call    clk_now
    call    ticks2ms
    xor     edx, edx
    mov     ebx, 1000
    div     ebx
    push    edx
    mov     ecx, eax
    mov     al, '['
    call    emit
    mov     eax, ecx
    call    dec32
    mov     al, '.'
    call    emit
    pop     eax
    mov     bl, 100
    div     bl
    add     al, '0'
    call    emit
    mov     al, ah
    xor     ah, ah
    mov     bl, 10
    div     bl
    add     ax, 0x3030
    push    ax
    call    emit
    pop     ax
    mov     al, ah
    call    emit
    mov     al, ']'
    call    emit
    mov     al, ' '
    call    emit
    popad
    ret

/* emit: AL to the screen (INT 29h) and the log buffer. pushad: the BIOS behind INT 29h may
 * change the upper halves of the 32-bit registers. */
emit:
    pushad
    push    ax
    int     0x29
    pop     ax
    mov     bx, word ptr [log_len]
    cmp     bx, LOGMAX
    jae     1f
    mov     byte ptr [bx+LOGBUF], al
    inc     word ptr [log_len]
    jmp     2f
1:  mov     byte ptr [log_lost], 1
2:  popad
    ret

hex2:
    push    ax
    push    ax
    shr     al, 4
    call    hexn
    pop     ax
    call    hexn
    pop     ax
    ret
hexn:
    push    ax
    and     al, 0x0F
    add     al, '0'
    cmp     al, '9'
    jbe     1f
    add     al, 7
1:  call    putc
    pop     ax
    ret
hex4:
    push    ax
    xchg    al, ah
    call    hex2
    xchg    al, ah
    call    hex2
    pop     ax
    ret
hex8:
    push    eax
    ror     eax, 16
    call    hex4
    ror     eax, 16
    call    hex4
    pop     eax
    ret
sp_hex2:
    push    ax
    mov     al, ' '
    call    putc
    pop     ax
    jmp     hex2
sp_hex4:
    push    ax
    mov     al, ' '
    call    putc
    pop     ax
    jmp     hex4

/* dec2: AL as two decimal digits */
dec2:
    push    ax
    xor     ah, ah
    push    bx
    mov     bl, 10
    div     bl
    add     ax, 0x3030
    call    putc
    mov     al, ah
    call    putc
    pop     bx
    pop     ax
    ret

dec32:
    pushad
    mov     ebx, 10
    xor     cx, cx
1:  xor     edx, edx
    div     ebx
    push    dx
    inc     cx
    or      eax, eax
    jnz     1b
2:  pop     ax
    add     al, '0'
    call    putc
    loop    2b
    popad
    ret

/* ================================================================== log file */

log_open:
    pusha
    mov     ah, 0x3C
    xor     cx, cx
    mov     dx, offset fname
    int     0x21
    jnc     2f
    cmp     byte ptr [f_path], 0
    jne     1f
    mov     ah, 0x39
    mov     dx, offset d_dosrun
    int     0x21
    mov     ah, 0x39
    mov     dx, offset d_out
    int     0x21
    mov     ah, 0x3C
    xor     cx, cx
    mov     dx, offset fname
    int     0x21
    jnc     2f
1:  mov     byte ptr [log_ok], 0
    PS      "CDPROBE: cannot create the log file; screen only\n"
    popa
    ret
2:  mov     bx, ax
    mov     ah, 0x3E
    int     0x21
    mov     byte ptr [log_ok], 1
    popa
    ret

/* log_flush: append the buffer to the file. Only outside bus_enter/bus_leave. */
log_flush:
    pushad
    cmp     byte ptr [in_bus], 0
    jne     9f
    cmp     word ptr [log_len], 0
    je      9f
    cmp     byte ptr [log_ok], 0
    je      8f
    mov     ax, 0x3D01
    mov     dx, offset fname
    int     0x21
    jc      7f
    mov     bx, ax
    mov     ax, 0x4202
    xor     cx, cx
    xor     dx, dx
    int     0x21
    mov     ah, 0x40
    mov     cx, word ptr [log_len]
    mov     dx, LOGBUF
    int     0x21
    mov     ah, 0x3E
    int     0x21
    jmp     8f
7:  mov     byte ptr [log_ok], 0
8:  mov     word ptr [log_len], 0
9:  popad
    ret

/* parse_args: /T /N, and an optional log path */
parse_args:
    pusha
    mov     si, 0x81
    movzx   cx, byte ptr [0x80]
1:  jcxz    9f
    lodsb
    dec     cx
    cmp     al, ' '
    je      1b
    cmp     al, 9
    je      1b
    cmp     al, 13
    je      9f
    cmp     al, '/'
    jne     4f
    jcxz    9f
    lodsb
    dec     cx
    and     al, 0xDF
    cmp     al, 'T'
    jne     2f
    mov     byte ptr [f_tray], 1
2:  cmp     al, 'N'
    jne     2f
    mov     byte ptr [f_noaud], 1
2:  cmp     al, 'P'
    jne     2f
    mov     byte ptr [f_play], 1
2:  cmp     al, 'A'
    jne     3f
    mov     byte ptr [f_aux], 1
3:  jcxz    9f                          /* the rest of the switch */
    lodsb
    dec     cx
    cmp     al, ' '
    je      1b
    cmp     al, 13
    je      9f
    jmp     3b
4:  mov     di, offset fname            /* a path */
    mov     byte ptr [f_path], 1
    mov     bx, 63
5:  stosb
    dec     bx
    jz      6f
    jcxz    6f
    lodsb
    dec     cx
    cmp     al, ' '
    je      6f
    cmp     al, 13
    je      6f
    jmp     5b
6:  mov     byte ptr [di], 0
    jmp     1b
9:  popa
    ret

/* ================================================================== data */

st_names:   .asciz "BSY", "DRDY", "DF", "DSC", "DRQ", "CORR", "IDX", "ERR"
drq_names:  .asciz "3ms", "INTRQ", "50us", "?"
pkt_names:  .asciz "12 bytes", "16 bytes", "?", "?"
class_names: .asciz "no device", "ATA (skipped, no command)", "ATAPI", "unknown (skipped)"
aud_names:  .asciz "playing", "paused", "completed", "stopped by error", "no status", "not given"

/* SK, ASC, ASCQ (FF = any), words */
sense_tab:
    .byte 0x00, 0xFF, 0xFF
    .asciz "no sense"
    .byte 0x01, 0xFF, 0xFF
    .asciz "recovered error"
    .byte 0x02, 0x3A, 0xFF
    .asciz "NOT READY: no medium"
    .byte 0x02, 0x04, 0x01
    .asciz "NOT READY: becoming ready"
    .byte 0x02, 0x04, 0x02
    .asciz "NOT READY: initializing command required"
    .byte 0x02, 0x04, 0xFF
    .asciz "NOT READY: not ready (04/xx)"
    .byte 0x02, 0x30, 0xFF
    .asciz "NOT READY: incompatible or unreadable medium"
    .byte 0x02, 0xFF, 0xFF
    .asciz "NOT READY"
    .byte 0x03, 0xFF, 0xFF
    .asciz "MEDIUM ERROR"
    .byte 0x04, 0xFF, 0xFF
    .asciz "HARDWARE ERROR"
    .byte 0x05, 0x20, 0xFF
    .asciz "ILLEGAL REQUEST: invalid command"
    .byte 0x05, 0x21, 0xFF
    .asciz "ILLEGAL REQUEST: LBA out of range"
    .byte 0x05, 0x24, 0xFF
    .asciz "ILLEGAL REQUEST: invalid field in packet"
    .byte 0x05, 0x64, 0xFF
    .asciz "ILLEGAL REQUEST: illegal mode for this track"
    .byte 0x05, 0xFF, 0xFF
    .asciz "ILLEGAL REQUEST"
    .byte 0x06, 0x28, 0xFF
    .asciz "UNIT ATTENTION: medium changed"
    .byte 0x06, 0x29, 0xFF
    .asciz "UNIT ATTENTION: power on or reset"
    .byte 0x06, 0xFF, 0xFF
    .asciz "UNIT ATTENTION"
    .byte 0x0B, 0xFF, 0xFF
    .asciz "ABORTED COMMAND"
    .byte 0xFF, 0xFF, 0xFF
    .asciz "(other)"
    .byte 0xEE

/* packet templates (SFF-8020i / MMC) */
k_tur:   .byte 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
k_sense: .byte 0x03, 0, 0, 0, 18, 0, 0, 0, 0, 0, 0, 0
k_inq:   .byte 0x12, 0, 0, 0, 36, 0, 0, 0, 0, 0, 0, 0
k_cap:   .byte 0x25, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
k_rd:    .byte 0x28, 0, 0, 0, 0, 16, 0, 0, 1, 0, 0, 0
k_toc:   .byte 0x43, 0x02, 0, 0, 0, 0, 0, 0x03, 0x24, 0, 0, 0
k_play:  .byte 0x47, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
k_sub:   .byte 0x42, 0x02, 0x40, 0x01, 0, 0, 0, 0, 16, 0, 0, 0
k_pause: .byte 0x4B, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
k_stop:  .byte 0x4E, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
k_ssu:   .byte 0x1B, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
k_pam:   .byte 0x1E, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
k_sub2:  .byte 0x42, 0x02, 0x40, 0x02, 0, 0, 0, 0, 0x18, 0, 0, 0
k_sub3:  .byte 0x42, 0x02, 0x40, 0x03, 0, 0, 0x01, 0, 0x18, 0, 0, 0
k_p10:   .byte 0x45, 0, 0, 0, 0, 0, 0, 0x02, 0xEE, 0, 0, 0
k_ms0:   .byte 0x55, 0x10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
k_ms10:  .byte 0x55, 0x10, 0, 0, 0, 0, 0, 0, 0x18, 0, 0, 0
k_ms6:   .byte 0x15, 0x10, 0, 0, 0x14, 0, 0, 0, 0, 0, 0, 0
k_msn:   .byte 0x5A, 0, 0x0E, 0, 0, 0, 0, 0, 0x18, 0, 0, 0
k_msch:  .byte 0x5A, 0, 0x4E, 0, 0, 0, 0, 0, 0x18, 0, 0, 0

n_tur:      .asciz "TEST UNIT READY"
n_sense:    .asciz "REQUEST SENSE (tray open)"
n_sub2:     .asciz "READ SUB-CHANNEL format 02 (MCN)"
n_sub3:     .asciz "READ SUB-CHANNEL format 03 (ISRC, track 1)"
n_m229:     .asciz "PLAY AUDIO MSF 229:00:00-229:10:00 (binary)"
n_m234:     .asciz "PLAY AUDIO MSF 234:00:00-234:30:00 (binary)"
n_mto234:   .asciz "PLAY AUDIO MSF first audio track-234:00:00 (binary)"
n_p10n:     .asciz "PLAY AUDIO(10) LBA n, 750 blocks"
n_p10a:     .asciz "PLAY AUDIO(10) LBA 2^20 + n, 750 blocks"
n_msa:      .asciz "MODE SELECT(10) PF, no list (a)"
n_msn:      .asciz "MODE SENSE(10) page 0E current"
n_msch:     .asciz "MODE SENSE(10) page 0E changeable (d)"
n_msc:      .asciz "MODE SELECT(10) PF, page 0E volumes 80 (c)"
n_mse:      .asciz "MODE SELECT(6) PF, page 0E volumes 40 (e)"
n_msr:      .asciz "MODE SELECT(10) PF, page 0E as found"
n_msf1:     .asciz "MODE SELECT(10) PF SP, page 0E current (f)"
n_msf0:     .asciz "MODE SELECT(10) no PF, page 0E as found (f)"
h_cap:      .asciz "A-CAP READ CAPACITY x10 (cdrom-unverified e)"
h_sub:      .asciz "A-SUB READ SUB-CHANNEL 02/03 stopped and playing (atapi-subchannel)"
h_msf:      .asciz "A-MSF PLAY AUDIO MSF binary minutes (atapi-msf-binary-wrap)"
h_p10:      .asciz "A-P10 PLAY AUDIO(10) start LBA 2^20 + n (atapi-play-audio-lba-alias)"
h_mode:     .asciz "A-MODE MODE SENSE/SELECT page 0E (atapi-mode-select)"
h_tray:     .asciz "A-TRAY eject, empty tray, load (cdrom-unverified e)"
n_inq:      .asciz "INQUIRY"
n_cap:      .asciz "READ CAPACITY"
n_toc:      .asciz "READ TOC (format 0, MSF)"
n_rd16:     .asciz "READ(10) LBA 16"
n_rd17:     .asciz "READ(10) LBA 17"
n_play:     .asciz "PLAY AUDIO MSF"
n_sub:      .asciz "READ SUB-CHANNEL (current position, MSF)"
n_pause:    .asciz "PAUSE"
n_stop:     .asciz "STOP PLAY/SCAN"
n_ssu_stop: .asciz "START STOP UNIT (stop)"
n_pam:      .asciz "PREVENT ALLOW MEDIUM REMOVAL (allow)"
n_eject:    .asciz "START STOP UNIT (eject)"
n_load:     .asciz "START STOP UNIT (load)"
s_cd001:    .ascii "CD001"
d_dosrun:   .asciz "A:\\DOSRUN"
d_out:      .asciz "A:\\DOSRUN\\OUT"
fname:      .asciz "A:\\DOSRUN\\OUT\\CDPROBE.LOG"
            .space 64 - 26

f_tray:     .byte 0
f_noaud:    .byte 0
f_play:     .byte 0
f_aux:      .byte 0
f_path:     .byte 0
log_ok:     .byte 0
log_lost:   .byte 0
in_bus:     .byte 0
bol:        .byte 1
log_len:    .word 0
bank_af:    .byte 0
p430_af:    .byte 0
f0_af:      .byte 0
imr_af:     .byte 0
imr_s:      .byte 0
cur_bank:   .byte 0
cur_dev:    .byte 0xA0
dh_af:      .byte 0xA0, 0xA0
class:      .byte 0, 0, 0, 0
tested:     .byte 0, 0, 0, 0
r_err:      .byte 0
r_sc:       .byte 0
r_sn:       .byte 0
r_cl:       .byte 0
r_ch:       .byte 0
r_dh:       .byte 0
r_ast:      .byte 0
pkt:        .space 12
p_to:       .long 0
p_max:      .word 0
p_got:      .word 0
p_tot:      .word 0
p_fail:     .byte 0
p_blk:      .byte 0
p_st:       .byte 0
p_err:      .byte 0
p_ir:       .byte 0
p_proto:    .byte 0
c_fail:     .byte 0
s_key:      .byte 0xFF
s_asc:      .byte 0
s_ascq:     .byte 0
wl_n:       .byte 0
wl_last:    .byte 0
wl_dt:      .long 0
clk_last:   .long 0
clk_acc:    .long 0
t_start:    .long 0
t_n:        .word 0
ready:      .byte 0
aud_ok:     .byte 0
aud_trk:    .byte 0
aud_s:      .long 0
aud_e:      .long 0
toc_end:    .word 0
sc_stat:    .byte 0
n_ids:      .byte 0
ids:        .space 4*60
p_olen:     .word 0
p_osent:    .word 0
lo_fr:      .long 0
af_ok:      .byte 0
af_page:    .space 16
cur_page:   .space 16
kx:         .space 12
outbuf:     .space 32
strbuf:     .space 48
