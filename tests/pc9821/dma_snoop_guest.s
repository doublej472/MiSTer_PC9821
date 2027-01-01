# The DMA-snoop throttle tier's guest (tests/pc9821/tb_pc9821_dma_snoop_throttle.sv).
# GNU as, 16-bit real mode, assembled into the 32 KiB ITF bank by
# tests/pc9821/diagnostic/build.py --itf-src.
#
# It reproduces the held-snoop counterexample end to end through the real HPS floppy
# media path (2HD raw 1,261,568-byte image, N=3 1024-byte sectors, DMA channel 2, FDC
# ports 0x90/0x92): the CPU caches a dword, a single uPD71071 byte (count-0 channel-2
# transfer) is DMA'd into the SAME line by the real FDC, and the CPU re-reads it. Phase 1
# runs two consecutive 1-byte FDC trials (0x2000 and 0x2040) whose HPS ack delays differ by
# 1 clk_sys; at 1 MHz on 90 MHz clk_sys (89 disabled cycles per 1 enabled cycle), at least
# one trial is guaranteed to land in a cpu_ce=0 cycle without forcing RTL internals.
#
# Phase 2 reproduces the back-pressure counterexample: a TWO-byte software-request transfer
# on channel 0 (port-to-memory, no device, so the uPD71071 engine moves both bytes at bus
# rate - ~8-10 clk_sys each) walks BACKWARDS from 0x2020, so its two bytes land in two
# DIFFERENT 16-byte lines (0x2020 and 0x201F, sets 2 and 1 of the 16-set D$). At the 1 MHz
# setting the disabled run is 89 clk_sys, so back-pressure must hold the second accept across
# the disabled run and BOTH cached lines must be coherent afterwards.
#
# Phase 3 runs at the bench's phase-3 CPU Speed (8 MHz by default): a 1024-byte FDC READ
# DATA on channel 2, unpaced through the real HPS floppy responder, while the program loops a
# store, a DMAC status read and a marker OUT until terminal count. The bench times the
# longest gap between two passes inside the burst.
#
# POST codes on port 0x0EE0 (the bench keys on them):
#   B0 the buffer lines are cached (0x2000 and 0x2040 = 0xA5A51234 written then read back)
#   B1 trial 1a DMAC/FDC armed (0x2000) - bench releases HPS floppy read (+2 clk)
#   B6 trial 1b DMAC/FDC armed (0x2040) - bench releases HPS floppy read (+3 clk)
#   B2 phase-1 DMA terminal count was seen
#   5A both phase-1 re-reads saw the FDC's byte (0xA5A51201) - phase 1 PASS
#   E7 a phase-1 re-read saw the stale cached dword (0xA5A51234) - the F1 under-invalidation
#   E9 the phase-1 FDC DMA never reached terminal count
#   B3 the two phase-2 lines are cached (0x201C = 0xA5A5BEEF, 0x2020 = 0xA5A55678)
#   B4 the two-byte channel-0 transfer reached terminal count
#   5B both phase-2 lines are coherent (0x2020 = 0xA5A556FF, 0x201C = 0xFFA5BEEF) - PASS
#   EB the 0x2020 line is stale (the FIRST write's invalidate was lost) - the G1 defect
#   EC the 0x201C line is stale (the second write's invalidate was lost)
#   E8 the two-byte transfer never reached terminal count (phase 2)
#   B5 the FDC result phase is drained - the bench's cue to set the phase-3 CPU Speed
#   B8 one pass of the phase-3 program (a store, a DMAC status read, this OUT)
#   5C the 1024-byte channel-2 burst reached terminal count - phase 3 done
#   E6 the 1024-byte burst never reached terminal count
#   E5 the FDC never left its phase-1 result phase

.intel_syntax noprefix
.code16

.org 0
start:
    cli
    cld
    xor ax, ax
    mov ds, ax
    mov ss, ax
    mov sp, 0x7f00

    # 2HD window (strap bit 0 = 1): IRQ11, DMA channel 2, ports 0x90/0x92.
    mov dx, 0x00be
    mov al, 0x03
    out dx, al

    # Wait until pc9821_fdd_media finishes its mount header walk (SENSE DRIVE STATUS bit 5 READY).
wait_fdd:
    mov dx, 0x0090
1:  in  al, dx
    and al, 0xc0
    cmp al, 0x80
    jne 1b
    mov dx, 0x0092
    mov al, 0x04                    # SENSE DRIVE STATUS
    out dx, al
    xor al, al                      # drive 0, head 0
    out dx, al
    mov dx, 0x0090
2:  in  al, dx
    and al, 0xc0
    cmp al, 0xc0
    jne 2b
    mov dx, 0x0092
    in  al, dx                      # ST3
    test al, 0x20                   # READY
    jz  wait_fdd

    # Cache both phase-1 buffer lines: store a distinctive dword, drain store buffer, then read back.
    mov dword ptr [0x2000], 0xa5a51234
    mov dword ptr [0x2040], 0xa5a51234
    out 0x5f, al
    mov eax, dword ptr [0x2000]
    mov eax, dword ptr [0x2040]
    mov al, 0xb0
    mov dx, 0x0ee0
    out dx, al

    # ---- PHASE 1a: 1-byte FDC DMA to 0x2000 ----
    mov dx, 0x001b
    xor al, al
    out dx, al                      # master clear
    mov dx, 0x0011
    mov al, 0x40                    # active-low DREQ sense
    out dx, al
    mov dx, 0x0019
    xor al, al
    out dx, al                      # clear byte-pointer flip-flop
    mov dx, 0x0009
    xor al, al
    out dx, al                      # ch2 address low = 0x00
    mov al, 0x20
    out dx, al                      # ch2 address high = 0x20
    mov dx, 0x0023
    xor al, al
    out dx, al                      # ch2 bank = 0x00
    mov dx, 0x000b
    xor al, al
    out dx, al                      # ch2 count low = 0 (ONE byte)
    out dx, al                      # ch2 count high = 0
    mov dx, 0x0017
    mov al, 0x06                    # din[3:2]=01 port->memory, channel 2
    out dx, al
    mov dx, 0x0015
    mov al, 0x02                    # unmask channel 2
    out dx, al

    # 2HD MFM READ DATA (0x46): unit/head 0, C 0, H 0, R 1, N 3, EOT 1, GPL 1Bh, DTL FFh.
    mov dx, 0x0092
    mov al, 0x46
    out dx, al
    xor al, al
    out dx, al                      # unit/head
    out dx, al                      # C
    out dx, al                      # H
    mov al, 0x01
    out dx, al                      # R
    mov al, 0x03
    out dx, al                      # N
    mov al, 0x01
    out dx, al                      # EOT
    mov al, 0x1b
    out dx, al                      # GPL
    mov al, 0xff
    out dx, al                      # DTL

    mov al, 0xb1
    mov dx, 0x0ee0
    out dx, al

    # Poll DMAC status: bit 2 is channel 2's terminal count.
    mov cx, 0
poll1a:
    mov dx, 0x0011
    in  al, dx
    test al, 0x04
    jnz done1a
    inc cx
    jnz poll1a
    mov al, 0xe9
    mov dx, 0x0ee0
    out dx, al
    hlt

done1a:
    mov eax, dword ptr [0x2000]
    cmp eax, 0xa5a51201
    jne stale

    # Drain trial 1a result phase before trial 1b.
    mov bx, 0
drain1a:
    dec bx
    jz  no_drain
    mov dx, 0x0090
    in  al, dx
    and al, 0xd0
    cmp al, 0xd0
    jne drained1a
    mov dx, 0x0092
    in  al, dx
    jmp drain1a
drained1a:
    cmp al, 0x80
    jne drain1a

    # ---- PHASE 1b: 1-byte FDC DMA to 0x2040 (+1 clk HPS phase shift) ----
    mov dx, 0x001b
    xor al, al
    out dx, al
    mov dx, 0x0011
    mov al, 0x40
    out dx, al
    mov dx, 0x0019
    xor al, al
    out dx, al
    mov dx, 0x0009
    mov al, 0x40
    out dx, al                      # ch2 address low = 0x40
    mov al, 0x20
    out dx, al                      # ch2 address high = 0x20
    mov dx, 0x0023
    xor al, al
    out dx, al
    mov dx, 0x000b
    xor al, al
    out dx, al
    out dx, al
    mov dx, 0x0017
    mov al, 0x06
    out dx, al
    mov dx, 0x0015
    mov al, 0x02
    out dx, al

    mov dx, 0x0092
    mov al, 0x46
    out dx, al
    xor al, al
    out dx, al
    out dx, al
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0x03
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0x1b
    out dx, al
    mov al, 0xff
    out dx, al

    mov al, 0xb6
    mov dx, 0x0ee0
    out dx, al

    mov cx, 0
poll1b:
    mov dx, 0x0011
    in  al, dx
    test al, 0x04
    jnz done1b
    inc cx
    jnz poll1b
    mov al, 0xe9
    mov dx, 0x0ee0
    out dx, al
    hlt

done1b:
    mov al, 0xb2
    mov dx, 0x0ee0
    out dx, al
    mov eax, dword ptr [0x2040]
    cmp eax, 0xa5a51201
    jne stale
    mov al, 0x5a
    mov dx, 0x0ee0
    out dx, al

    # ---- PHASE 2: TWO accepted DMA writes inside one disabled run ----
    mov dword ptr [0x201c], 0xa5a5beef
    mov dword ptr [0x2020], 0xa5a55678
    out 0x5f, al
    mov eax, dword ptr [0x201c]
    mov eax, dword ptr [0x2020]
    mov al, 0xb3
    mov dx, 0x0ee0
    out dx, al

    # uPD71071 channel 0 (ports 0x01/0x03, bank 0x27): 2 bytes decrementing 0x2020 -> 0x201F.
    mov dx, 0x001b
    xor al, al
    out dx, al
    mov dx, 0x0011
    mov al, 0x40
    out dx, al
    mov dx, 0x0019
    xor al, al
    out dx, al
    mov dx, 0x0001
    mov al, 0x20
    out dx, al
    mov al, 0x20
    out dx, al
    mov dx, 0x0027
    xor al, al
    out dx, al
    mov dx, 0x0003
    mov al, 0x01
    out dx, al
    xor al, al
    out dx, al
    mov dx, 0x0017
    mov al, 0x24                    # port->memory, channel 0, decrement
    out dx, al
    mov dx, 0x0015
    xor al, al
    out dx, al
    mov dx, 0x0013
    mov al, 0x04                    # software request, channel 0
    out dx, al

    mov cx, 0
poll0:
    mov dx, 0x0011
    in  al, dx
    test al, 0x01
    jnz done0
    inc cx
    jnz poll0
    mov al, 0xe8
    mov dx, 0x0ee0
    out dx, al
    hlt

done0:
    mov al, 0xb4
    mov dx, 0x0ee0
    out dx, al
    mov cx, 16
delay0:
    loop delay0
    mov eax, dword ptr [0x2020]
    cmp eax, 0xa5a556ff
    jne bad_first
    mov eax, dword ptr [0x201c]
    cmp eax, 0xffa5beef
    jne bad_second
    mov al, 0x5b
    mov dx, 0x0ee0
    out dx, al

    # ---- PHASE 3: the CPU keeps running through an unpaced 1024-byte FDC DMA burst ----
    mov bx, 0
drain:
    dec bx
    jz  no_drain
    mov dx, 0x0090
    in  al, dx
    and al, 0xd0
    cmp al, 0xd0
    jne drained
    mov dx, 0x0092
    in  al, dx
    jmp drain
drained:
    cmp al, 0x80
    jne drain
    mov al, 0xb5
    mov dx, 0x0ee0
    out dx, al
    mov cx, 16
settle3:
    loop settle3

    # uPD71071 channel 2 -> physical 0x004000, count 0x03FF (1024 bytes), port->memory.
    mov dx, 0x001b
    xor al, al
    out dx, al
    mov dx, 0x0011
    mov al, 0x40
    out dx, al
    xor al, al
    mov dx, 0x0019
    out dx, al
    mov dx, 0x0009
    out dx, al                      # ch2 address low = 0x00
    mov al, 0x40
    out dx, al                      # ch2 address high = 0x40
    mov dx, 0x0023
    xor al, al
    out dx, al                      # ch2 bank = 0x00
    mov dx, 0x000b
    mov al, 0xff
    out dx, al                      # ch2 count low = 0xFF
    mov al, 0x03
    out dx, al                      # ch2 count high = 0x03
    mov dx, 0x0017
    mov al, 0x06                    # port->memory, channel 2
    out dx, al
    mov dx, 0x0015
    mov al, 0x02                    # unmask channel 2
    out dx, al

    # 2HD MFM READ DATA (0x46): C 0, H 0, R 1, N 3 (1024 bytes), EOT 1, GPL 1Bh, DTL FFh.
    mov dx, 0x0092
    mov al, 0x46
    out dx, al
    xor al, al
    out dx, al
    out dx, al
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0x03
    out dx, al
    mov al, 0x01
    out dx, al
    mov al, 0x1b
    out dx, al
    mov al, 0xff
    out dx, al

    # The ordinary program: a store, a DMAC status read and a marker OUT per pass, until
    # channel 2's terminal count. The bench times the gaps between B8 markers.
    mov ecx, 0
prog3:
    inc ecx
    mov dword ptr [0x3000], ecx
    mov dx, 0x0011
    in  al, dx
    test al, 0x04
    jnz done3
    mov al, 0xb8
    mov dx, 0x0ee0
    out dx, al
    cmp ecx, 0x100000
    jb  prog3
    mov al, 0xe6
    mov dx, 0x0ee0
    out dx, al
    hlt

done3:
    mov al, 0x5c
    mov dx, 0x0ee0
    out dx, al
    hlt

no_drain:
    mov al, 0xe5
    mov dx, 0x0ee0
    out dx, al
    hlt

bad_first:
    mov al, 0xeb
    mov dx, 0x0ee0
    out dx, al
    hlt

bad_second:
    mov al, 0xec
    mov dx, 0x0ee0
    out dx, al
    hlt

stale:
    mov al, 0xe7
    mov dx, 0x0ee0
    out dx, al
    hlt

# x86 reset starts at FFFFFFF0, mapped to ITF offset 7FF0.
.org 0x7ff0
    ljmp 0xf800, start

.org 0x8000
