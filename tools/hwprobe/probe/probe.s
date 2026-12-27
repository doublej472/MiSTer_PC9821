# hwprobe — measure a real PC-9821 for the questions this core has been
# answering from reference emulators.
#
# DOS .COM, loaded at 0x100. Prints labelled hexadecimal to stdout, so
# redirecting it on the machine captures a complete fingerprint:
#
#     A> PROBE > OUT.TXT
#
# The sections correspond to places where NP2kai, QEMU and the hardware
# documentation disagree, or where our RTL was written from a guess:
#
#   CAL   the serial calendar's raw bit stream, then the decoded fields
#   CGP   a checksum per user-CG page -- where the memory switches actually live
#   VRT   the tail of text VRAM, which NP2kai uses for the memory switches
#   PIT   counter latch/readback protocol
#   PIC   IMR / IRR / ISR readback routing
#   GDC   text and graphics GDC status bytes
#   FF    the extended video mode flip-flop at 0x9A0 (the BIOS PEGC probe)
#   ATA   IDE task file, alternate status and drive-address registers
#   PORTS a presence scan of the ports the core decodes
#   BANK  the 0xF8000 window with 0x043D selecting the ITF and the top BIOS
#
# GNU as, 16-bit real mode, .code16; built by build.sh.

.intel_syntax noprefix
.code16

    # A .COM has CS = DS = SS = its own segment.
    push cs
    pop ds
    push cs
    pop es

    mov dx, offset msg_banner
    call puts

# =====================================================================
# CAL — the calendar's raw serial stream.
# =====================================================================
    mov dx, offset msg_cal
    call puts
    mov al, 0xef
    out 0x22, al                # mode latch: uPD4993A extended format

    mov al, 0x0b                # TIMEREAD | STB
    out 0x20, al
    mov al, 0x03                # TIMEREAD
    out 0x20, al

    # 52 bits = four prefix bits then six BCD bytes. A hex digit per four bits,
    # sampling each bit *before* the clock that advances it.
    mov cx, 13
cal_nibble:
    push cx
    xor bl, bl
    mov cx, 4
cal_bit:
    in al, 0x33
    and al, 0x01
    shl bl, 1
    or bl, al
    mov al, 0x13                # TIMEREAD | CLK: the rising edge shifts
    out 0x20, al
    mov al, 0x03
    out 0x20, al
    loop cal_bit
    mov al, bl
    call puthex8
    pop cx
    loop cal_nibble
    call crlf

    # The same stream decoded the way our INT 1Ch reader does: skip four bits,
    # then six bytes, each assembled with shrb/rcrb (first bit -> bit 7).
    mov al, 0x0b
    out 0x20, al
    mov al, 0x03
    out 0x20, al
    mov cx, 4
cal_skip:
    mov al, 0x13
    out 0x20, al
    mov al, 0x03
    out 0x20, al
    loop cal_skip
    mov cx, 6
cal_byte:
    push cx
    mov cx, 8
    xor ah, ah
cal_bytebit:
    in al, 0x33
    shr al, 1
    rcr ah, 1
    mov al, 0x13
    out 0x20, al
    mov al, 0x03
    out 0x20, al
    loop cal_bytebit
    mov al, ah
    call puthex8
    mov al, ' '
    call putc
    pop cx
    loop cal_byte
    call crlf

# =====================================================================
# CGP — checksum every user-CG page through the CG window.
# =====================================================================
    mov dx, offset msg_cgp
    call puts
    xor bp, bp                  # page 0..127
cgp_page:
    mov ax, bp
    out 0xa1, al                # 0xA1 <- page number (code high byte)
    mov al, 0x56
    out 0xa3, al                # 0xA3 <- code low byte: the user area
    xor bl, bl
    mov cx, 16
cgp_row:
    mov al, cl
    dec al
    out 0xa5, al                # row select, bit 5 clear = first half
    in al, 0xa9
    add bl, al
    loop cgp_row
    mov al, bl
    call puthex8
    inc bp
    test bp, 0x0f
    jnz cgp_nolf
    call crlf
cgp_nolf:
    cmp bp, 128
    jb cgp_page
    call crlf

# =====================================================================
# VRT — the tail of text VRAM.
# =====================================================================
    mov dx, offset msg_vrt
    call puts
    mov ax, 0xa000
    mov es, ax
    mov bx, 0x3fe0
    mov cx, 32
vrt_loop:
    mov al, byte ptr es:[bx]
    call puthex8
    mov al, ' '
    call putc
    inc bx
    loop vrt_loop
    call crlf
    push cs
    pop es

# =====================================================================
# PIT — latch and read channel 0 back.
# =====================================================================
    mov dx, offset msg_pit
    call puts
    mov al, 0x34                # channel 0, LSB then MSB, mode 2
    out 0x77, al
    mov al, 0xff
    out 0x71, al
    mov al, 0xff
    out 0x71, al
    mov al, 0x00                # counter latch command
    out 0x77, al
    in al, 0x71
    mov bl, al
    in al, 0x71
    call puthex8
    mov al, bl
    call puthex8
    call crlf

# =====================================================================
# PIC — mask, then IRR and ISR through OCW3.
# =====================================================================
    mov dx, offset msg_pic
    call puts
    in al, 0x02
    call puthex8
    mov al, ' '
    call putc
    mov al, 0x0a
    out 0x00, al
    in al, 0x00
    call puthex8
    mov al, ' '
    call putc
    mov al, 0x0b
    out 0x00, al
    in al, 0x00
    call puthex8
    call crlf

# =====================================================================
# GDC — status bytes.
# =====================================================================
    mov dx, offset msg_gdc
    call puts
    in al, 0x60
    call puthex8
    mov al, ' '
    call putc
    in al, 0xa0
    call puthex8
    mov al, ' '
    call putc
    in al, 0xa2
    call puthex8
    call crlf

# =====================================================================
# FF — extended video mode flip-flop.
# =====================================================================
    mov dx, offset msg_ff
    call puts
    mov al, 0x0a
    mov dx, 0x09a0              # out imm8 only encodes an 8-bit port
    out dx, al
    in al, dx
    call puthex8
    call crlf

# =====================================================================
# ATA — task file and secondary registers.
# =====================================================================
    mov dx, offset msg_ata
    call puts
    mov dx, 0x64e
    in al, dx
    call puthex8
    mov al, ' '
    call putc
    mov dx, 0x642
    in al, dx
    call puthex8
    mov al, ' '
    call putc
    mov dx, 0x74c
    in al, dx
    call puthex8
    mov al, ' '
    call putc
    mov dx, 0x74e
    in al, dx
    call puthex8
    mov al, ' '
    call putc
    mov dx, 0x432
    in al, dx
    call puthex8
    call crlf

# =====================================================================
# PORTS — presence scan, four per line.
# =====================================================================
    mov dx, offset msg_ports
    call puts
    mov si, offset port_list
    xor cx, cx
ports_loop:
    lodsw
    test ax, ax
    jz ports_done
    mov dx, ax
    in al, dx
    mov bl, al
    mov al, dh
    call puthex8
    mov al, dl
    call puthex8
    mov al, '='
    call putc
    mov al, bl
    call puthex8
    mov al, ' '
    call putc
    inc cx
    test cx, 3
    jnz ports_nolf
    call crlf
ports_nolf:
    jmp ports_loop
ports_done:
    call crlf

# =====================================================================
# BANK — the 0xF8000 window in both its states.
# =====================================================================
    mov dx, offset msg_bank
    call puts
    mov al, 0x00
    mov dx, 0x043d              # out imm8 only encodes an 8-bit port
    out dx, al
    mov ax, 0xf800
    mov es, ax
    mov al, byte ptr es:[0x0000]
    call puthex8
    mov al, ' '
    call putc
    mov al, 0x02
    mov dx, 0x043d
    out dx, al
    mov al, byte ptr es:[0x0000]
    call puthex8
    call crlf
    push cs
    pop es

    mov dx, offset msg_done
    call puts
    mov ax, 0x4c00
    int 0x21

# =====================================================================
# Helpers
# =====================================================================
crlf:
    mov al, 0x0d
    call putc
    mov al, 0x0a
    call putc
    ret

putc:                           # AL = character
    push ax
    push bx
    push cx
    push dx
    mov dl, al
    mov ah, 0x02
    int 0x21
    pop dx
    pop cx
    pop bx
    pop ax
    ret

puts:                           # DX = '$'-terminated string
    push ax
    mov ah, 0x09
    int 0x21
    pop ax
    ret

puthex8:                        # AL = byte
    push ax
    push bx
    mov bl, al
    shr al, 4
    call putnibble
    mov al, bl
    call putnibble
    pop bx
    pop ax
    ret

putnibble:
    and al, 0x0f
    cmp al, 10
    jb putnibble_digit
    add al, 'a' - 10
    jmp putc
putnibble_digit:
    add al, '0'
    jmp putc

# =====================================================================
# Data
# =====================================================================
msg_banner: .ascii "PC-9821 HARDWARE PROBE\r\n$"
msg_cal:    .ascii "CAL raw then decoded (sec min hour day mon wday year): $"
msg_cgp:    .ascii "CGP user-CG page checksums, pages 0-127:\r\n$"
msg_vrt:    .ascii "VRT text-VRAM tail A3FE0-A3FFF: $"
msg_pit:    .ascii "PIT ch0 latch readback (MSB LSB): $"
msg_pic:    .ascii "PIC IMR IRR ISR: $"
msg_gdc:    .ascii "GDC status 60 A0 A2: $"
msg_ff:     .ascii "FF 9A0 after writing 0x0A: $"
msg_ata:    .ascii "ATA status error altstat driveaddr bank: $"
msg_ports:  .ascii "PORTS presence scan:\r\n$"
msg_bank:   .ascii "BANK F8000:0000 with 043D=00 then 02: $"
msg_done:   .ascii "PROBE DONE\r\n$"

port_list:
    .word 0x0020, 0x0022, 0x0031, 0x0033, 0x0035, 0x0037
    .word 0x0041, 0x0043, 0x0060, 0x0062, 0x0064, 0x0070
    .word 0x0071, 0x0077, 0x0090, 0x0092, 0x0094, 0x0128
    .word 0x0430, 0x0432, 0x0433, 0x0435, 0x043b, 0x043d
    .word 0x0640, 0x064e, 0x074c, 0x074e, 0x09a0, 0x0ee0
    .word 0x1e8e
    .word 0x0000
